#!/bin/bash
# test_xg_userptr_worker.sh [other folder with i915_gem_userptr.c and i915_gem_object.c]: the thread that takes memory or creates a buffer does not
# give memory back for other processes; the worker does, and nobody waits for it without a limit.
set -euo pipefail
cd "$(dirname "$0")/.."; SRC=${1:-xkpi/src/i915}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
python3 -I - "$SRC" > "$T/real.inc" <<'P'
import re, sys
s = open(sys.argv[1] + '/i915_gem_userptr.c', encoding='utf-8').read(); o = open(sys.argv[1] + '/i915_gem_object.c', encoding='utf-8').read()
def fn(n, s=s):
    m = re.search(r'^(?:static )?void ' + n + r'\([^;{]*\)\n\{.*?^\}\n', s, re.S | re.M)
    if not m: sys.exit(f'no function {n}')
    return m.group(0)
print(re.search(r'^static atomic64_t xg_userptr_reclaimed_total;\nstatic atomic64_t xg_userptr_last_shrink_ns;\n', s, re.M).group(0))
print(fn('xg_i915_gem_wait_backlog', o) + fn('i915_gem_flush_free_objects', o) + fn('xg_i915_userptr_reclaim') + fn('__i915_gem_free_work', o))
print(fn('i915_gem_userptr_maybe_reclaim'))
m = re.search(r'\tpinned = 0;\n\twhile \(pinned < num_pages\) \{\n.*?^\t\}\n', s, re.S | re.M)
print('static int pin_all(struct obj *obj, const unsigned long num_pages, struct page **pvec, unsigned gup_flags)\n{\n\tint pinned, ret = 0;\n\tconst long long refused = xg_vm_x_userptr_refused();\n\tbool waited = false;\n' + m.group(0) + '\treturn pinned;\nout:\n\treturn ret;\n}')
P
cat > "$T/t.c" <<'C'
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include "xg_pm_policy.h"
typedef uint64_t u64; typedef int64_t s64;
typedef struct { s64 v; } atomic64_t;
#define atomic64_read(a) ((a)->v)
#define atomic64_set(a, x) ((a)->v = (x))
#define atomic64_add(x, a) ((a)->v += (x))
#define atomic64_cmpxchg(a, o, n) ({ s64 _p = (a)->v; if (_p == (o)) (a)->v = (n); _p; })
struct work_struct { int n; };
struct llist_node { int n; }; struct list { int n; } ;
struct drm_i915_private { int *wq; struct { struct work_struct free_work; struct list free_list; } mm; } dev = { &(int){0}, {{0}, {0}} };
struct page; struct obj { struct { struct drm_i915_private *dev; } base; struct { uint64_t ptr; } userptr; };
#define to_i915(d) (d)
#define container_of(p, t, m) ((void)(p), &dev)
#define PAGE_SIZE 4096
enum { I915_SHRINK_UNBOUND = 1, I915_SHRINK_BOUND = 2 };
static long long live, backlog, refusals; static int tight, priv, tight_reads, queued, freed_by_worker, shrinks, last_flags, worker_speed; static unsigned long last_target;
static u64 now = 1000000000ull; static uint64_t ram = 16ull << 30;
static long long xg_vm_x_userptr_pages(void) { return live; }
static long long xg_vm_x_userptr_refused(void) { return refusals; }
static unsigned long long xg_vm_x_memsize(void) { return ram; }
static int xg_vm_x_memory_tight(void) { tight_reads++; return tight; }
static int xg_vm_x_privileged(void) { return priv; }
static long long xg_i915_gem_free_backlog(void) { return backlog; }
static u64 ktime_get_ns(void) { return now; }
static void queue_work(int *wq, struct work_struct *w) { (void)wq; w->n++; queued++; }
/* while a caller sleeps, the worker on another CPU gives back worker_speed pages per ms */
static void usleep_range(unsigned long a, unsigned long b) { (void)a; now += b * 1000; long long n = (long long)worker_speed * (long long)b / 1000; if (n > backlog) n = backlog; backlog -= n; live -= n; }
static struct llist_node *llist_del_all(struct list *l) { static struct llist_node x; int n = l->n; l->n = 0; return n ? &x : 0; }
static void __i915_gem_free_objects(struct drm_i915_private *i, struct llist_node *f) { (void)i; (void)f; freed_by_worker++; live -= backlog; backlog = 0; }
static unsigned long i915_gem_shrink(void *ww, struct drm_i915_private *i, unsigned long target, unsigned long *s, unsigned flags) { (void)ww; (void)i; (void)s; shrinks++; last_target = target; last_flags = (int)flags; return target; }
static int pins, limit_pages, bad_address;
static int pin_user_pages_fast(uint64_t a, int n, unsigned f, struct page **p) { (void)a; (void)f; (void)p; pins++; if (bad_address) return -14; if (limit_pages && live + n > limit_pages) { refusals++; return -14; } n = n > 64 ? 64 : n; live += n; return n; }
#include "real.inc"
#define CHECK(c, ...) do { if (!(c)) { printf("FAIL line %d: ", __LINE__); printf(__VA_ARGS__); puts(""); exit(1); } } while (0)
static u64 t0; static void clear(void) { queued = freed_by_worker = shrinks = tight_reads = pins = 0; now += 1000000000ull; t0 = now; }
#define MS ((now - t0) / 1000000)
int main(void)
{
	worker_speed = 660; /* pages per ms: 1.5 us each */
	/* the measured case: 331,589 pages in use on 16 GiB, a browser has just closed 36,480 more, WindowServer or an app takes a picture or creates a buffer */
	for (priv = 0; priv < 2; priv++) {
		live = 331589 + 36480; backlog = 36480; dev.mm.free_list.n = 1; clear(); i915_gem_userptr_maybe_reclaim(&dev);
		CHECK(!freed_by_worker && !shrinks && queued == 1 && MS == 0, "taking memory cleaned up itself (freed %d, shrunk %d, queued %d, %d ms)", freed_by_worker, shrinks, queued, (int)MS);
		clear(); i915_gem_flush_free_objects(&dev); CHECK(!freed_by_worker && MS == 0, "creating a buffer cleaned up itself");
		__i915_gem_free_work(&dev.mm.free_work); CHECK(freed_by_worker == 1 && backlog == 0 && dev.mm.free_list.n == 0, "the worker did not clean up");
	}
	/* below every limit nothing happens */
	live = 100000; backlog = 0; priv = 0; clear(); i915_gem_userptr_maybe_reclaim(&dev); xg_i915_userptr_reclaim(&dev); CHECK(!queued && !freed_by_worker && !shrinks && !tight_reads, "work without a reason");
	/* a flood of closed memory: who takes more waits until the worker has caught up, WindowServer only when it is a real flood */
	live = 600000; backlog = 135000; clear(); i915_gem_flush_free_objects(&dev); CHECK(backlog <= 131072 && MS >= 5 && MS <= 8, "nobody holds the flood back (%lld, %d ms)", backlog, (int)MS);
	live = 600000; backlog = 135000; priv = 1; clear(); i915_gem_flush_free_objects(&dev); CHECK(MS == 0, "WindowServer pays for others");
	live = 900000; backlog = 600000; clear(); i915_gem_flush_free_objects(&dev); CHECK(MS == 4, "WindowServer waited %d ms", (int)MS);
	priv = 0; worker_speed = 0; clear(); i915_gem_flush_free_objects(&dev); CHECK(MS == 50, "a worker that does not get on holds a caller for ever (%d ms)", (int)MS); worker_speed = 660;
	/* the worker: memory in use stays while there is enough of it, goes in portions when it gets tight or too much */
	live = 250000; backlog = 0; tight = 0; clear(); xg_i915_userptr_reclaim(&dev); CHECK(!shrinks && tight_reads == 1, "shrunk below the limit");
	clear(); live = 331589; xg_i915_userptr_reclaim(&dev); CHECK(shrinks == 1 && last_flags == I915_SHRINK_UNBOUND, "took memory that is in use away");
	clear(); live = 331589; tight = 1; xg_i915_userptr_reclaim(&dev); CHECK(shrinks == 1 && last_flags == (I915_SHRINK_UNBOUND | I915_SHRINK_BOUND) && last_target == 16384, "did not react to memory pressure");
	clear(); live = 530000; tight = 0; xg_i915_userptr_reclaim(&dev); CHECK(shrinks == 1 && (last_flags & I915_SHRINK_BOUND), "no upper limit");
	shrinks = tight_reads = queued = 0; now += 249000000; xg_i915_userptr_reclaim(&dev); i915_gem_userptr_maybe_reclaim(&dev); CHECK(!shrinks && !tight_reads && !queued, "no pause between two rounds");
	now += 1000000; i915_gem_userptr_maybe_reclaim(&dev); CHECK(queued == 1, "does not go on after the pause");
	/* refused at the limit while closed memory is still held: once more when enough is gone; not for ever, and not for a bad address */
	struct obj o = { { &dev }, { 0x1000 } }; struct page *pv[1];
	limit_pages = 3000000; live = 3000000; backlog = 5000; clear(); int r = pin_all(&o, 200, pv, 0); CHECK(r == 200 && MS <= 2 && backlog > 4000, "refused although memory was about to come free (%d, %d ms, %lld left)", r, (int)MS, backlog);
	worker_speed = 0; live = 3000000; backlog = 5000; clear(); r = pin_all(&o, 200, pv, 0); CHECK(r == -14 && pins == 2 && MS == 500, "waited %d ms, %d attempts", (int)MS, pins); worker_speed = 660;
	live = 3000000; backlog = 0; clear(); r = pin_all(&o, 200, pv, 0); CHECK(r == -14 && pins == 2 && MS == 0, "waited for nothing (%d ms)", (int)MS);
	live = 3000000; backlog = 10; clear(); r = pin_all(&o, 200, pv, 0); CHECK(r == -14 && pins == 2 && MS <= 1, "waited %d ms for 10 pages", (int)MS);
	bad_address = 1; backlog = 100000; clear(); r = pin_all(&o, 200, pv, 0); CHECK(r == -14 && pins == 1 && MS == 0, "a bad address made the caller wait");
	puts("TEST_XG_USERPTR_WORKER_PASSED"); return 0;
}
C
clang -std=gnu11 -O1 -Wall -Wno-unused-function -fsanitize=address,undefined -Ishim/include -I"$T" -o "$T/t" "$T/t.c"; "$T/t"

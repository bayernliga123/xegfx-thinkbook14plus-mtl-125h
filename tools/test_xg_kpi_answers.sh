#!/bin/bash
# Three answers of the LinuxKPI layer that made i915 leave out work without an error: xa_for_each over reserved indices, the first link
# of a fence chain, a drain whose last task is cancelled. An optional argument names another tree to test.
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
T="$(mktemp -d "${TMPDIR:-/tmp}/kpi_answers.XXXXXX")"; trap 'rm -rf "$T"' EXIT
sed -n '/^__xa_next(/,/^}/p' "$ROOT/xkpi/src/lkpi/linux_xarray.c" > "$T/next.inc"
sed -n '/^taskqueue_cancel(/,/^}/p' "$ROOT/shim/src/fbsd/xg_task.c" > "$T/cancel.inc"
sed -n '/^taskqueue_drain_all(/,/^}/p' "$ROOT/shim/src/fbsd/xg_task.c" > "$T/drain.inc"
mkdir -p "$T/first/linux" "$T/second/linux"
[ ! -e "$ROOT/shim/include/linux/dma-fence-chain.h" ] || cp "$ROOT/shim/include/linux/dma-fence-chain.h" "$T/first/linux/"
echo '#define kzalloc(n, f) calloc(1, n)' > "$T/second/linux/slab.h"
cat > "$T/second/linux/dma-fence-chain.h" <<'C'
#include <stdint.h>
struct dma_fence_chain { void *prev; uint64_t prev_seqno; };
#define dma_fence_chain_alloc() ((struct dma_fence_chain *)kmalloc(sizeof(struct dma_fence_chain), GFP_KERNEL))
C
cat > "$T/t.c" <<'C'
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/queue.h>
typedef unsigned u_int;
#define GFP_KERNEL 0
static void *kmalloc(size_t n, int f) { return (memset(malloc(n), 0xff, n)); }
#include <linux/slab.h>
#include <linux/dma-fence-chain.h>
static int bad;
static void is(const char *what, long got, long want) { if (got != want) { printf("FAIL %s: %ld, not %ld\n", what, got, want); bad = 1; } }

#define NULL_VALUE ((void *)1)
#define XA_ASSERT_LOCKED(x)
#define likely(x) (x)
struct radix_tree_iter { unsigned long index; };
struct xarray { void *xa_head[8]; };
static bool radix_tree_iter_find(void *(*h)[8], struct radix_tree_iter *it, void ***slot, int flags) {
	for (; it->index < 8; it->index++) if ((*h)[it->index]) { *slot = &(*h)[it->index]; return (true); }
	return (false);
}
static void *
#include "next.inc"
static long walk(struct xarray *xa) {	/* the indices that xa_for_each visits, as digits */
	unsigned long i = 0; void *e = NULL; long seen = 0;
	while ((e = __xa_next(xa, &i, e != NULL)) != NULL) seen = seen * 10 + (long)i + 1;
	return (seen);
}

struct task { STAILQ_ENTRY(task) ta_link; u_int ta_pending; };
struct cv { int woken; };
struct mtx { int held; };
struct taskqueue { struct mtx tq_mutex; STAILQ_HEAD(, task) tq_queue; struct cv tq_idle; };
static struct task last; static int lost;
static void mtx_lock(struct mtx *m) { is("lock held twice", m->held++, 0); }
static void mtx_unlock(struct mtx *m) { is("unlock", --m->held, 0); }
static void cv_broadcast(struct cv *c) { c->woken++; }
static int xg_tq_running(struct taskqueue *tq, struct task *t) { return (0); }
static int xg_tq_busy(struct taskqueue *tq) { return (!lost && !STAILQ_EMPTY(&tq->tq_queue)); }
static int
#include "cancel.inc"
static void cv_wait(struct cv *c, struct mtx *m) {	/* another thread cancels the task while this one sleeps */
	struct taskqueue *tq = (struct taskqueue *)m; int woken = c->woken; u_int pending = 0;
	mtx_unlock(m); is("cancel", taskqueue_cancel(tq, &last, &pending), 0); is("was queued", pending, 1); mtx_lock(m);
	if (c->woken == woken) lost = 1;	/* nobody ever wakes the drain */
}
static void
#include "drain.inc"
int main(void) {
	struct xarray xa = {{ &xa, NULL_VALUE, NULL, &xa, NULL_VALUE, NULL_VALUE, &xa, NULL_VALUE }}, none = {{ NULL_VALUE, NULL_VALUE }}, first = {{ NULL_VALUE, &xa }};
	struct taskqueue tq = {}; struct dma_fence_chain *chain = dma_fence_chain_alloc();
	is("entries behind reserved ones", walk(&xa), 147); is("only reserved", walk(&none), 0); is("the first reserved", walk(&first), 2);
	is("prev_seqno of a first link", (long)chain->prev_seqno, 0); free(chain);
	STAILQ_INIT(&tq.tq_queue); STAILQ_INSERT_TAIL(&tq.tq_queue, &last, ta_link); last.ta_pending = 1;
	taskqueue_drain_all(&tq); is("the drain sleeps for ever", lost, 0);
	puts(bad ? "FAILED" : "PASS reserved indices, first link, cancelled last task"); return (bad);
}
C
xcrun clang -std=gnu11 -O1 -g -w -fsanitize=address,undefined -I"$T" -I"$T/first" -I"$T/second" -o "$T/t" "$T/t.c"
perl -e 'alarm 20; exec @ARGV' "$T/t"

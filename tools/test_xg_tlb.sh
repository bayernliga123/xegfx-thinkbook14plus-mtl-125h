#!/bin/bash
# test_xg_tlb.sh [other folder with the i915 files]: memory goes back only when no GT can reach it any more (shim/include/xg_tlb.h).
# STALL=<seed> occasionally delays a caller by 20 to 200 real ms.
# Runs the real functions against a model of the GPU: two GTs with a TLB each, a GuC that answers, is silent, late or being reset,
# engines that a reset stops or not, a GT that is parked, a device with one GT, and one without a GuC.
# The model notices every page that is given back while a running GT still has it in its TLB.
set -euo pipefail
cd "$(dirname "$0")/.."; SRC=${1:-xkpi/src/i915}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
python3 -I - "$SRC" > "$T/real.inc" <<'P'
import re, sys
def src(n): return open(f'{sys.argv[1]}/{n}.c', encoding='utf-8').read()
def fn(s, *names, need=True):
    for n in names:
        m = re.search(r'^(?:static |inline )*[a-z][\w ]*[ *\n]+' + n + r'\([^;{]*\)\n\{.*?^\}\n', s, re.S | re.M)
        if m: print(m.group(0))
        elif need: sys.exit(f'no function {n}')
tlb, pages, obj, guc, reset, vma, pt = map(src, ('intel_tlb', 'i915_gem_pages', 'i915_gem_object', 'intel_guc_submission', 'intel_reset', 'i915_vma', 'intel_ppgtt'))
new = 'xg_gt_invalidate_tlb' in tlb
print(f'#define NEW {int(new)}')
fn(vma, 'vma_invalidate_tlb')
for m in re.finditer(r'^static (?:atomic_long_t|unsigned long) xg_tlb_\w+;.*\n', guc, re.M): print(m.group(0), end='')
fn(guc, 'wait_wake_outstanding_tlb_g2h', 'guc_send_invalidate_tlb')
fn(guc, 'xg_guc_tlb_stat', 'xg_guc_invalidate_tlb_engines', need=new)
fn(guc, 'intel_guc_invalidate_tlb_engines', 'intel_guc_invalidate_tlb_guc')
fn(tlb, 'tlb_seqno_passed')
fn(tlb, 'invalidate_full', 'xg_gt_invalidate_tlb') if new else fn(tlb, 'intel_gt_invalidate_tlb_full')
fn(pages, 'flush_tlb_invalidate', '__i915_gem_object_unset_pages', '__i915_gem_object_put_pages')
print(re.search(r'^static atomic64_t xg_gem_free_backlog;.*\n', obj, re.M).group(0))
if new: print(re.search(r'^static struct \{\n[^}]*\} xg_tlb = [^;]*;\n', obj, re.M).group(0))
fn(obj, 'xg_gem_free_pages', '__i915_gem_object_pages_fini')
fn(obj, 'xg_gem_queue_free', 'xg_gem_hold', 'xg_i915_tlb_retry', 'xg_gt_dead', 'xg_i915_shrink_helps', 'xg_i915_shrink_put_pages', 'xg_tlb_round', 'xg_tlb_work', 'xg_i915_tlb_sleep', 'xg_i915_tlb_wake', 'xg_i915_tlb_finish', 'xg_i915_tlb_diag', need=new)
fn(obj, '__i915_gem_free_objects', '__i915_gem_free_work', 'i915_gem_free_object', 'i915_gem_init__objects')
fn(reset, 'reset_finish', '__intel_gt_set_wedged')
fn(pt, 'put_px', 'free_px', 'release_pd_entry', 'i915_vm_free_pt_stash')
P
cat > "$T/t.c" <<'C'
#include <pthread.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef uint64_t u64; typedef uint32_t u32; typedef int32_t s32;
#define ENOMEM 12
#define EIO 5
#define EAGAIN 35
#define EBUSY 16
#define EINVAL 22
#define ENODEV 19
#define ETIME 62
#define ECANCELED 85
#define EINTR 4
#define BITS_PER_LONG 64
#define BIT(n) (1u << (n))
#define PAGE_SHIFT 12
#define READ_ONCE(x) __atomic_load_n(&(x), __ATOMIC_RELAXED)
#define WRITE_ONCE(x, v) __atomic_store_n(&(x), v, __ATOMIC_RELAXED)
#define ARRAY_SIZE(a) (sizeof(a) / sizeof(*(a)))
#define container_of(p, t, m) ((t *)((char *)(p) - __builtin_offsetof(t, m)))
#define GEM_BUG_ON(c) do { if (c) { printf("FAIL %s: %s\n", scenario, #c); fflush(stdout); _exit(1); } } while (0)
#define CHECK(c, ...) do { if (!(c)) { printf("FAIL %s, line %d: ", scenario, __LINE__); printf(__VA_ARGS__); puts(""); fflush(stdout); _exit(1); } } while (0)
static const char *scenario = "";
/* numbers */
typedef struct { int v; } atomic_t; typedef struct { long v; } atomic64_t; typedef atomic64_t atomic_long_t;
#define A_(op, a, x) __atomic_##op(&(a)->v, x, __ATOMIC_SEQ_CST)
#define atomic_read(a) __atomic_load_n(&(a)->v, __ATOMIC_SEQ_CST)
#define atomic_inc(a) A_(add_fetch, a, 1)
#define atomic_dec(a) A_(sub_fetch, a, 1)
#define atomic_set(a, x) __atomic_store_n(&(a)->v, x, __ATOMIC_SEQ_CST)
#define atomic64_read atomic_read
#define atomic64_set atomic_set
#define atomic_long_read atomic_read
#define atomic_long_inc atomic_inc
#define atomic64_add(x, a) A_(add_fetch, a, (long)(x))
#define atomic64_sub(x, a) A_(sub_fetch, a, (long)(x))
#define atomic64_add_return atomic64_add
#define atomic_dec_and_test(a) (atomic_dec(a) == 0)
static int atomic_add_unless(atomic_t *a, int x, int u) { int o = atomic_read(a); while (o != u && !__atomic_compare_exchange_n(&a->v, &o, o + x, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)); return o != u; }
#define test_bit(n, p) ((__atomic_load_n(p, __ATOMIC_SEQ_CST) >> (n)) & 1)
#define set_bit(n, p) ((void)__atomic_fetch_or(p, 1ul << (n), __ATOMIC_SEQ_CST))
#define clear_bit(n, p) ((void)__atomic_fetch_and(p, ~(1ul << (n)), __ATOMIC_SEQ_CST))
#define fetch_and_zero(p) ({ __typeof(*(p)) o_ = *(p); *(p) = 0; o_; })
#define ALIGN(x, a) (((x) + (a) - 1) & ~((__typeof(x))(a) - 1))
#define div_u64(a, b) ((a) / (b))
#define ERR_PTR(e) ((void *)(long)(e))
#define PTR_ERR(p) ((long)(p))
#define IS_ERR(p) ((unsigned long)(p) >= (unsigned long)-4095)
#define IS_ERR_OR_NULL(p) (!(p) || IS_ERR(p))
/* time: 1 jiffy = 1 ms; the queue of the GuC is full for 60 ms at the most, not 2 s */
typedef pthread_mutex_t mutex_t; typedef mutex_t spinlock_t;
struct task {
	pthread_t id;
	void *(*fn)(void *), *arg;
	const char *name, *where;
	pthread_cond_t resume;
	void *waiting;
	u64 due;
	bool done;
};
static struct task tasks[16] = { { .name = "main", .resume = PTHREAD_COND_INITIALIZER } };
static int count = 1;
static __thread struct task *self = tasks;
static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static u64 now;
static bool stalls;
static unsigned seed;
static __thread unsigned rng;
static void stall(void)
{
	if (stalls && rand_r(&rng) % 300 == 0) usleep(20000 + rand_r(&rng) % 180001);
}
#define each_task(t) for (struct task *t = tasks; t < tasks + count; t++)

/* Only the scheduler is invisible. trylock and unlock on model mutexes stay visible. */
#if __has_feature(thread_sanitizer)
void AnnotateIgnoreSyncBegin(const char *, int);
void AnnotateIgnoreSyncEnd(const char *, int);
#define CLOCK_ONLY __attribute__((no_sanitize("thread")))
#define private_sync(op) do { AnnotateIgnoreSyncBegin(__FILE__, __LINE__); op; AnnotateIgnoreSyncEnd(__FILE__, __LINE__); } while (0)
#else
#define CLOCK_ONLY
#define private_sync(op) op
#endif
CLOCK_ONLY static void resume(struct task *t)
{
	t->waiting = NULL;
	t->due = 0;
	private_sync(pthread_cond_signal(&t->resume));
}
CLOCK_ONLY static void notify(void *key, bool all)
{
	each_task(t) if (t->waiting == key) {
		resume(t);
		if (!all) break;
	}
}
CLOCK_ONLY static void advance(void)
{
	u64 next = UINT64_MAX;
	each_task(t) if (!t->done) {
		if (!t->waiting) return;
		if (t->due && t->due < next) next = t->due;
	}
	if (next == UINT64_MAX) {
		fprintf(stderr, "FAIL %s: stuck at %llu ns\n", scenario, (unsigned long long)now);
		each_task(t) if (!t->done)
			fprintf(stderr, "%ld %s: %s %p\n", t - tasks, t->name, t->where, t->waiting);
		_exit(1);
	}
	now = next;
	each_task(t) if (t->due == now) resume(t);
}
CLOCK_ONLY static void park(void *key, u64 due, const char *where)
{
	self->waiting = key;
	self->where = where;
	self->due = due;
	advance();
	while (self->waiting) private_sync(pthread_cond_wait(&self->resume, &gate));
}
CLOCK_ONLY static void *run(void *arg)
{
	self = arg;
	rng = seed + (unsigned)(self - tasks);
	self->fn(self->arg);
	private_sync(pthread_mutex_lock(&gate));
	self->done = true;
	notify(self, true);
	advance();
	private_sync(pthread_mutex_unlock(&gate));
	return NULL;
}
CLOCK_ONLY static struct task *spawn(void *(*fn)(void *), void *arg, const char *name)
{
	private_sync(pthread_mutex_lock(&gate));
	CHECK(count < ARRAY_SIZE(tasks), "too many threads");
	struct task *t = &tasks[count++];
	t->name = name; t->fn = fn; t->arg = arg;
	pthread_cond_init(&t->resume, NULL);
	private_sync(pthread_mutex_unlock(&gate));
	CHECK(!pthread_create(&t->id, NULL, run, t), "cannot start %s", name);
	return t;
}
#define launch(fn, arg) spawn(fn, arg, #fn)
CLOCK_ONLY static void join(struct task *t)
{
	private_sync(pthread_mutex_lock(&gate));
	if (!t->done) park(t, 0, "join");
	private_sync(pthread_mutex_unlock(&gate));
	CHECK(!pthread_join(t->id, NULL), "join %s", t->name);
}
/* Time cannot change while the caller is runnable. */
CLOCK_ONLY static u64 ktime_get_ns(void) { stall(); return now; }
#define jiffies ((unsigned long)(ktime_get_ns() / 1000000))
#define time_before(a, b) ((long)((a) - (b)) < 0)
#define msecs_to_jiffies(m) (m)
#define max_t(t, a, b) ((t)(a) > (t)(b) ? (t)(a) : (t)(b))
CLOCK_ONLY static void delay(u64 ns, const char *where)
{
	stall();
	if (!ns) return;
	private_sync(pthread_mutex_lock(&gate));
	park(&now, now + ns, where);
	private_sync(pthread_mutex_unlock(&gate));
}
#define usleep(us) delay((us) * 1000ull, __func__)
#define sleep(s) delay((s) * 1000000000ull, __func__)
#define pass(ms) delay((ms) * 1000000ull, __func__)
#define usleep_range(a, b) usleep(a)
static long intel_guc_ct_max_queue_time_jiffies(void) { return 60; }
/* Test and park under the same gate as unlock and wake. */
CLOCK_ONLY static void take(mutex_t *m, const char *where)
{
	while (pthread_mutex_trylock(m)) park(m, 0, where);
}
CLOCK_ONLY static void drop(mutex_t *m)
{
	pthread_mutex_unlock(m);
	notify(m, false);
}
CLOCK_ONLY static void lock(mutex_t *m, const char *where)
{
	stall();
	private_sync(pthread_mutex_lock(&gate));
	take(m, where);
	private_sync(pthread_mutex_unlock(&gate));
}
CLOCK_ONLY static void mutex_unlock(mutex_t *m)
{
	stall();
	private_sync(pthread_mutex_lock(&gate));
	drop(m);
	private_sync(pthread_mutex_unlock(&gate));
}
#define mutex_lock(m) lock(m, __func__)
#define spin_lock mutex_lock
#define spin_unlock mutex_unlock
CLOCK_ONLY static void wait_on(pthread_cond_t *c, mutex_t *m, u64 due, const char *where)
{
	stall();
	private_sync(pthread_mutex_lock(&gate));
	drop(m);
	park(c, due, where);
	take(m, where);
	private_sync(pthread_mutex_unlock(&gate));
}
#define timed(c, m, ms) wait_on(c, m, (jiffies + (ms)) * 1000000ull, __func__)
#define wait_on_signal(c, m) wait_on(c, m, 0, __func__)
CLOCK_ONLY static void wake(void *c, bool all)
{
	stall();
	private_sync(pthread_mutex_lock(&gate));
	notify(c, all);
	private_sync(pthread_mutex_unlock(&gate));
}
struct wait_queue_entry { bool woken; pthread_cond_t c; mutex_t *m; struct wait_queue_entry *next; };
struct wait_queue_head { mutex_t m; struct wait_queue_entry *first; };
#define DEFINE_WAIT_FUNC(w, f) struct wait_queue_entry w = { .c = PTHREAD_COND_INITIALIZER }
static void init_waitqueue_head(struct wait_queue_head *h) { pthread_mutex_init(&h->m, 0); h->first = 0; }
static void add_wait_queue(struct wait_queue_head *h, struct wait_queue_entry *w) { mutex_lock(&h->m); w->m = &h->m; w->next = h->first; h->first = w; mutex_unlock(&h->m); }
static void remove_wait_queue(struct wait_queue_head *h, struct wait_queue_entry *w) { mutex_lock(&h->m); for (struct wait_queue_entry **p = &h->first; *p; p = &(*p)->next) if (*p == w) { *p = w->next; break; } mutex_unlock(&h->m); }
static void wake_up(struct wait_queue_head *h) { mutex_lock(&h->m); for (struct wait_queue_entry *w = h->first; w; w = w->next) { w->woken = true; wake(&w->c, false); } mutex_unlock(&h->m); }
static long must_wait_woken(struct wait_queue_entry *w, long timeout) { const long end = (long)jiffies + timeout; long left; mutex_lock(w->m); while (!w->woken && (left = end - (long)jiffies) > 0) timed(&w->c, w->m, left); left = end - (long)jiffies; if (w->woken && left <= 0) left = 1; if (!w->woken) left = 0; w->woken = false; mutex_unlock(w->m); return left; }
#define wait_event_lock_irq(h, cond, l) while (!(cond)) { mutex_unlock(&(l)); usleep(100); mutex_lock(&(l)); }
/* the requests a GuC has not answered */
struct xarray { mutex_t xa_lock; struct { u32 id; void *p; } s[64]; };
#define xa_lock_irq(x) mutex_lock(&(x)->xa_lock)
#define xa_unlock_irq(x) mutex_unlock(&(x)->xa_lock)
#define xa_lock_irqsave(x, f) ((void)(f), xa_lock_irq(x))
#define xa_unlock_irqrestore(x, f) xa_unlock_irq(x)
#define xa_limit_32b 0
#define GFP_ATOMIC 0
#define __GFP_NOWARN 0
static bool no_memory;
static int xa_alloc_cyclic_irq(struct xarray *x, u32 *id, void *p, int lim, u32 *next, int gfp) { if (READ_ONCE(no_memory)) return -ENOMEM; xa_lock_irq(x); *id = ++*next; int i = 1; while (x->s[i].p) i++; x->s[i].id = *id; x->s[i].p = p; xa_unlock_irq(x); return 0; }
static void *xa_load(struct xarray *x, u32 id) { for (int i = 0; i < 64; i++) if (x->s[i].p && x->s[i].id == id) return x->s[i].p; return 0; }
static void xa_erase_irq(struct xarray *x, u32 id) { xa_lock_irq(x); for (int i = 0; i < 64; i++) if (x->s[i].p && x->s[i].id == id) x->s[i].p = 0; xa_unlock_irq(x); }
/* lists */
struct llist_node { struct llist_node *next; }; struct llist_head { struct llist_node *first; };
static bool llist_add(struct llist_node *n, struct llist_head *h) { struct llist_node *f = __atomic_load_n(&h->first, __ATOMIC_ACQUIRE); do n->next = f; while (!__atomic_compare_exchange_n(&h->first, &f, n, 0, __ATOMIC_SEQ_CST, __ATOMIC_ACQUIRE)); return !f; }
static struct llist_node *llist_del_all(struct llist_head *h) { return __atomic_exchange_n(&h->first, 0, __ATOMIC_SEQ_CST); }
#define llist_entry(p, t, m) ((p) ? container_of(p, t, m) : 0)
#define llist_for_each_entry(p, n, m) for (p = llist_entry(n, __typeof(*p), m); p; p = llist_entry(p->m.next, __typeof(*p), m))
#define llist_for_each_entry_safe(p, q, n, m) for (p = llist_entry(n, __typeof(*p), m); p && (q = llist_entry(p->m.next, __typeof(*p), m), 1); p = q)
/* work: a thread for each; as in FreeBSD, cancelling does not undo what the running function queues for itself */
struct work_struct { void (*fn)(struct work_struct *); bool pending, running, again; long due; mutex_t m; pthread_cond_t c; };
struct delayed_work { struct work_struct work; };
static void *work_thread(void *a) { struct work_struct *w = a; mutex_lock(&w->m); for (;;) { long d = w->due - (long)jiffies; if (!w->pending) wait_on_signal(&w->c, &w->m); else if (d > 0) timed(&w->c, &w->m, d); else { w->pending = false; w->running = true; mutex_unlock(&w->m); w->fn(w); mutex_lock(&w->m); w->running = false; wake(&w->c, true); } } return 0; }
static void INIT_WORK(struct work_struct *w, void (*fn)(struct work_struct *)) { w->fn = fn; pthread_mutex_init(&w->m, 0); pthread_cond_init(&w->c, 0); launch(work_thread, w); }
#define INIT_DELAYED_WORK(d, f) INIT_WORK(&(d)->work, f)
static bool queue_at(struct work_struct *w, long delay, bool move) { mutex_lock(&w->m); bool was = w->pending; if (!was || move) { w->pending = true; w->due = (long)jiffies + delay; wake(&w->c, true); } mutex_unlock(&w->m); return !was; }
#define queue_work(q, w) queue_at(w, 0, false)
#define queue_delayed_work(q, d, t) queue_at(&(d)->work, (long)(t), false)
#define mod_delayed_work(q, d, t) queue_at(&(d)->work, (long)(t), true)
static void cancel_delayed_work_sync(struct delayed_work *d)
{
	struct work_struct *w = &d->work;
	mutex_lock(&w->m);
	do {
		/* A running callback can requeue itself while cancellation waits. */
		w->pending = false;
		if (!w->running) break;
		wait_on_signal(&w->c, &w->m);
	} while (true);
	mutex_unlock(&w->m);
}
/* the driver's structures, as far as the functions need them */
enum { I915_ERROR_CAPTURE = 1, I915_MAX_GT = 2, I915_WEDGED = 63, ALL_ENGINES = -1, I915_MADV_WILLNEED = 0 };
enum mode { ANSWERS, SILENT, LATE };
struct intel_gt; struct drm_i915_private;
struct intel_guc_tlb_wait { struct wait_queue_head wq; bool busy; };
struct intel_guc { struct xarray tlb_lookup; u32 serial_slot, next_seqno; struct intel_guc_tlb_wait serial; struct intel_gt *gt; bool ready; enum mode mode; int busy_sends; mutex_t m; pthread_cond_t c; u32 q[4096]; unsigned head, tail; };
struct intel_uc { struct intel_guc guc; };
struct intel_engine_cs { struct { unsigned long preempt_timeout_ms; } props; unsigned mask; void (*submit_request)(void); struct { void (*cancel)(struct intel_engine_cs *); } reset; };
struct intel_gt { struct drm_i915_private *i915; struct intel_engine_cs engine; int id; struct { unsigned long flags; } reset; struct { mutex_t invalidate_lock; u32 seqno; } tlb; struct intel_uc uc; atomic_t wakeref; bool reset_stops, reset_repairs, stopped, mmio_dead; };
struct i915_address_space { struct drm_i915_private *i915; };
struct sg_table { int n; };
struct drm_device { int n; };
struct drm_i915_gem_object; struct i915_vma { struct drm_i915_gem_object *obj; int obj_link; };
struct drm_i915_gem_object_ops { void (*delayed_free)(struct drm_i915_gem_object *); int (*put_pages)(struct drm_i915_gem_object *, struct sg_table *); };
struct drm_gem_object { struct drm_device *dev; unsigned long size; void *import_attach; };
struct drm_i915_gem_object { struct drm_gem_object base; const struct drm_i915_gem_object_ops *ops; struct { int list; spinlock_t lock; } vma; struct { struct sg_table *pages; u32 tlb[I915_MAX_GT]; atomic_t pages_pin_count; int madv; void *mapping; struct { int phys, sg; } page_sizes; } mm; union { struct llist_node freed; int rcu; }; struct i915_address_space *shares_resv_from; struct sg_table sgt; int page; };
struct drm_i915_private { struct drm_device drm; struct intel_gt *gt[I915_MAX_GT]; int *wq, *unordered_wq; struct { struct work_struct free_work; struct llist_head free_list; atomic_t free_count; } mm; };
struct i915_page_table { struct drm_i915_gem_object *base; union { atomic_t used; struct i915_page_table *stash; }; }; struct i915_page_directory { struct i915_page_table pt; spinlock_t lock; void **entry; }; struct i915_vm_pt_stash { struct i915_page_table *pt[2]; };
#define offsetof(t, m) __builtin_offsetof(t, m)
#define BUILD_BUG_ON(x) _Static_assert(!(x), #x)
#define kfree free
static void i915_gem_object_put(struct drm_i915_gem_object *o);
static struct drm_i915_private dev; static bool has_guc = true;
#define to_i915(d) container_of(d, struct drm_i915_private, drm)
#define to_intel_bo(b) container_of(b, struct drm_i915_gem_object, base)
#define for_each_gt(g, i, n) for ((n) = 0; (n) < I915_MAX_GT; (n)++) if (!((g) = (i)->gt[n])) {} else
static void (*at_engines)(void);	/* somebody else gets in between while the worker works out the time that an engine needs */
#define for_each_engine(e, g, n) for (READ_ONCE(at_engines) ? READ_ONCE(at_engines)() : (void)0, (n) = 0, (e) = &(g)->engine; (n) < 1; (n)++)
typedef unsigned intel_engine_mask_t; enum intel_engine_id { RCS0 }; typedef int intel_wakeref_t;
#define guc_to_gt(g) ((g)->gt)
#define gt_to_guc(g) (&(g)->uc.guc)
#define is_mock_gt(g) false
#define GRAPHICS_VER(i) 12
#define HAS_GUC_TLB_INVALIDATION(i) has_guc
#define intel_uc_uses_guc(u) has_guc
#define INTEL_INFO(i) (&(struct { bool gpu_reset_clobbers_display; }){ false })
#define intel_guc_is_ready(g) READ_ONCE((g)->ready)
#define intel_gt_is_wedged(g) test_bit(I915_WEDGED, &(g)->reset.flags)
#define intel_irqs_enabled(i) true
static bool intel_gt_is_enabled(const struct intel_gt *gt) { return !intel_gt_is_wedged(gt); }
static intel_wakeref_t intel_gt_pm_get_if_awake(struct intel_gt *gt) { return atomic_add_unless(&gt->wakeref, 1, 0); }
#define with_intel_gt_pm_if_awake(g, wf) for (wf = intel_gt_pm_get_if_awake(g); wf; atomic_dec(&(g)->wakeref), wf = 0)
#define intel_gt_tlb_seqno(g) __atomic_load_n(&(g)->tlb.seqno, __ATOMIC_SEQ_CST)
#define intel_gt_next_invalidate_tlb_full(g) (intel_gt_tlb_seqno(g) | 1)
#define write_seqcount_invalidate(s) ((void)__atomic_add_fetch(s, 2, __ATOMIC_SEQ_CST))
#define guc_dbg(...) ((void)0)
#define guc_err(...) ((void)0)
#define guc_notice(...) ((void)0)
#define gt_err(...) ((void)0)
#define GT_TRACE(...) ((void)0)
#define drm_err(...) ((void)0)
#define might_sleep() ((void)0)
#define cond_resched() ((void)0)
#define trace_i915_gem_object_destroy(o) ((void)0)
#define assert_object_held_shared(o) ((void)0)
#define lockdep_assert_held(l) ((void)0)
#define list_empty(l) (!*(l))
#define list_first_entry_or_null(l, t, m) ((t *)0)
#define i915_vma_destroy(v) ((void)0)
#define __i915_gem_object_free_mmaps(o) ((void)0)
#define i915_gem_object_release_mmap_offset(o) ((void)0)
#define i915_gem_object_lock(o, w) ((void)0)
#define i915_gem_object_unlock(o) ((void)0)
#define i915_gem_object_is_volatile(o) false
#define i915_gem_object_has_self_managed_shrink_list(o) false
#define i915_gem_object_make_unshrinkable(o) ((void)0)
#define unmap_object(o, p) ((void)0)
#define page_mask_bits(p) (p)
#define __i915_gem_object_reset_page_iter(o) ((void)0)
#define i915_gem_object_has_pinned_pages(o) atomic_read(&(o)->mm.pages_pin_count)
#define i915_gem_object_has_pages(o) (!IS_ERR_OR_NULL(READ_ONCE((o)->mm.pages)))
#define call_rcu(r, f) (free(container_of(r, struct drm_i915_gem_object, rcu)), (void)atomic_dec(&dev.mm.free_count))	/* as __i915_gem_free_object_rcu() */
#define __i915_gem_free_object(o) CHECK(!i915_gem_object_has_pages(o), "an object is freed with its pages")
#define synchronize_rcu_expedited() ((void)0)
#define local_bh_disable() ((void)0)
#define local_bh_enable() ((void)0)
#define intel_uc_cancel_requests(u) ((void)0)
#define reset_finish_engine(e) ((void)0)
#define intel_engine_pm_put(e) ((void)0)
#define nop_submit_request 0
#define xg_i915_userptr_reclaim(i) ((void)0)	/* sources from before r115 */
#define xg_i915_userptr_init(i) ((void)0)
#define i915_gem_object_is_framebuffer(o) false
#define i915_drm_client_remove_object(o) ((void)0)
#define clear_pd_entry(p, i, s) ((void)0)
#define REG_FIELD_PREP(m, v) (v)
#define INTEL_GUC_TLB_INVAL_MODE_HEAVY 0
#define INTEL_GUC_TLB_INVAL_FLUSH_CACHE 0
#define INTEL_GUC_ACTION_TLB_INVALIDATION 0x7000
#define G2H_LEN_DW_INVALIDATE_TLB 1
enum intel_guc_tlb_invalidation_type { INTEL_GUC_TLB_INVAL_ENGINES = 0, INTEL_GUC_TLB_INVAL_GUC = 3 };
static __thread int priv; static unsigned long long ram = 64ull * 16 * 4096;	/* the limit is 64 pages */
static int xg_vm_x_privileged(void) { return priv; }
static unsigned long long xg_vm_x_memsize(void) { return READ_ONCE(ram); }
static int tight; static int xg_vm_x_memory_tight(void) { return READ_ONCE(tight); }
/* the GPU: what it has mapped, what its TLBs hold, what has been given back */
enum { PAGES = 1 << 16 };
static mutex_t gpu = PTHREAD_MUTEX_INITIALIZER; static bool mapped[PAGES], given_back[PAGES], tlb_has[I915_MAX_GT][PAGES]; static int next_page, wrong, reset_takes_ms; static _Atomic int freed_pages, model_resets, no_record, resets_begun;
static bool gt_runs(struct intel_gt *gt) { return atomic_read(&gt->wakeref) && !gt->stopped; }
static void tlb_clear(struct intel_gt *gt) { mutex_lock(&gpu); memset(tlb_has[gt->id], 0, PAGES); mutex_unlock(&gpu); }
static void give_back(int p) { mutex_lock(&gpu); for (int i = 0; i < I915_MAX_GT; i++) if (dev.gt[i] && tlb_has[i][p] && gt_runs(dev.gt[i])) { wrong++; break; } CHECK(!given_back[p], "page %d is given back twice", p); given_back[p] = true; freed_pages++; wake(&freed_pages, true); mutex_unlock(&gpu); }
static int model_put_pages(struct drm_i915_gem_object *o, struct sg_table *s) { give_back(o->page); return 0; }
static const struct drm_i915_gem_object_ops ops = { 0, model_put_pages };
static int intel_guc_send_nb(struct intel_guc *g, const u32 *a, u32 n, u32 r) {
	int err = 0; mutex_lock(&g->m); if (!g->ready) err = -ENODEV; else if (g->busy_sends) { g->busy_sends--; err = -EBUSY; } else { g->q[g->tail++ % 4096] = a[1]; wake(&g->c, false); } mutex_unlock(&g->m); return err; }
static bool signal_waits;
__attribute__((unused)) static int intel_guc_send_busy_loop(struct intel_guc *g, const u32 *a, u32 n, u32 r, bool loop) { int err; while ((err = intel_guc_send_nb(g, a, n, r)) == -EBUSY) { if (READ_ONCE(signal_waits)) return -EINTR; usleep(1000); } return err; }
static void wait_wake_outstanding_tlb_g2h(struct intel_guc *guc, u32 seqno);
static void *guc_thread(void *a) { struct intel_guc *g = a; mutex_lock(&g->m); for (;;) { if (g->head == g->tail || g->mode == LATE) { wait_on_signal(&g->c, &g->m); continue; } u32 s = g->q[g->head++ % 4096]; bool ok = g->mode == ANSWERS && g->ready; mutex_unlock(&g->m); if (ok) { usleep(50); tlb_clear(g->gt); wait_wake_outstanding_tlb_g2h(g, s); } mutex_lock(&g->m); } return 0; }
static void guc_set(int gt, enum mode m) { struct intel_guc *g = &dev.gt[gt]->uc.guc; mutex_lock(&g->m); if (m == SILENT) g->head = g->tail; g->mode = m; wake(&g->c, false); mutex_unlock(&g->m); }
static void guc_ready(struct intel_gt *gt, bool on) { struct intel_guc *g = &gt->uc.guc; mutex_lock(&g->m); if (!on) g->head = g->tail; WRITE_ONCE(g->ready, on); mutex_unlock(&g->m); }
static void wake_up_all_tlb_invalidate(struct intel_guc *g) { xa_lock_irq(&g->tlb_lookup); for (int i = 0; i < 64; i++) if (g->tlb_lookup.s[i].p) wake_up(&((struct intel_guc_tlb_wait *)g->tlb_lookup.s[i].p)->wq); xa_unlock_irq(&g->tlb_lookup); }
#define intel_uc_reset_finish(u) wake_up_all_tlb_invalidate(&(u)->guc)
static intel_engine_mask_t reset_prepare(struct intel_gt *gt) { guc_ready(gt, false); return 0; }
static int intel_gt_reset_all_engines(struct intel_gt *gt) { if (!gt->reset_stops) return -EIO; mutex_lock(&gpu); gt->stopped = true; mutex_unlock(&gpu); return 0; }
static void intel_gt_handle_error(struct intel_gt *gt, int m, unsigned long f, const char *fmt, ...);
static void intel_gt_set_wedged(struct intel_gt *gt);
static void drained(void);
#define i915_gem_drain_freed_objects(i) drained()
#include "xg_tlb.h"
static int invalidate_registers(struct intel_gt *gt) { if (READ_ONCE(gt->mmio_dead)) { usleep(4000); return -ETIME; } tlb_clear(gt); return 0; }
#include "real_head.inc"
#include "real.inc"
#if !NEW
#define xg_i915_tlb_sleep(i) ((void)0)
#define xg_i915_tlb_wake(i) ((void)0)
#define xg_i915_tlb_finish(i) ((void)0)
#define xg_i915_shrink_helps(i) true
#define xg_i915_shrink_put_pages __i915_gem_object_put_pages
#define TLB(f) 0
#else
#define TLB(f) atomic_read(&xg_tlb.f)
#endif
static void intel_gt_handle_error(struct intel_gt *gt, int m, unsigned long f, const char *fmt, ...) { if (!(f & I915_ERROR_CAPTURE)) no_record++; model_resets++; wake(&model_resets, true); reset_prepare(gt); resets_begun++; wake(&resets_begun, true); usleep(2000); pass(reset_takes_ms); tlb_clear(gt); if (gt->reset_repairs) guc_set(gt->id, ANSWERS); guc_ready(gt, true); reset_finish(gt, 0); }
static void intel_gt_set_wedged(struct intel_gt *gt) { __intel_gt_set_wedged(gt); }
static struct i915_address_space vm = { &dev };
static void start(int gts) {
	dev.wq = dev.unordered_wq = &(int){0};
	for (int i = 0; i < gts; i++) { struct intel_gt *g = calloc(1, sizeof *g); g->i915 = &dev; g->id = i; g->reset_stops = g->reset_repairs = true; g->wakeref.v = 1; pthread_mutex_init(&g->tlb.invalidate_lock, 0); struct intel_guc *u = &g->uc.guc; u->gt = g; u->ready = true; pthread_mutex_init(&u->m, 0); pthread_cond_init(&u->c, 0); pthread_mutex_init(&u->tlb_lookup.xa_lock, 0); init_waitqueue_head(&u->serial.wq); u->serial_slot = u->next_seqno = 1; u->tlb_lookup.s[0].id = 1; u->tlb_lookup.s[0].p = &u->serial; launch(guc_thread, u); dev.gt[i] = g; }
	i915_gem_init__objects(&dev);
}
static struct drm_i915_gem_object *obj_new(void) { struct drm_i915_gem_object *o = calloc(1, sizeof *o); o->base.dev = &dev.drm; o->base.size = 4096; o->ops = &ops; pthread_mutex_init(&o->vma.lock, 0); mutex_lock(&gpu); o->page = next_page++; CHECK(next_page < PAGES, "too many pages"); mapped[o->page] = true; for (int i = 0; i < I915_MAX_GT; i++) if (dev.gt[i] && gt_runs(dev.gt[i])) tlb_has[i][o->page] = true; mutex_unlock(&gpu); o->mm.pages = &o->sgt; return o; }
static void obj_unbind(struct drm_i915_gem_object *o) { mutex_lock(&gpu); mapped[o->page] = false; mutex_unlock(&gpu); vma_invalidate_tlb(&vm, o->mm.tlb); }
static void i915_gem_object_put(struct drm_i915_gem_object *o) { i915_gem_free_object(&o->base); }
static struct i915_page_table *table(int used) { struct i915_page_table *pt = calloc(1, sizeof *pt); pt->base = obj_new(); pt->base->shares_resv_from = &vm; if (used) atomic_inc(&pt->used); return pt; }
static void obj_gone(struct drm_i915_gem_object *o) { mutex_lock(&gpu); mapped[o->page] = false; mutex_unlock(&gpu); }
static void tlb_forget(struct drm_i915_gem_object *o) { mutex_lock(&gpu); for (int i = 0; i < I915_MAX_GT; i++) tlb_has[i][o->page] = false; mutex_unlock(&gpu); }
static void close_some(int n) { for (int i = 0; i < n; i++) { struct drm_i915_gem_object *o = obj_new(); obj_unbind(o); i915_gem_free_object(&o->base); } }
static bool in_time(_Atomic int *v, int want, int ms)
{
	u64 end = ktime_get_ns() + ms * 1000000ull;
	private_sync(pthread_mutex_lock(&gate));
	while (*v < want && ktime_get_ns() < end) park(v, end, __func__);
	private_sync(pthread_mutex_unlock(&gate));
	return *v >= want;
}
static void drained(void) { for (long e = (long)jiffies + 8000; atomic_read(&dev.mm.free_count); usleep(500)) CHECK((long)jiffies < e, "i915_gem_drain_freed_objects() would never end"); }
#define FREED() (freed_pages)
#define RIGHT() do { mutex_lock(&gpu); int w = wrong; mutex_unlock(&gpu); CHECK(!w, "%d pages were given back while a GT could still reach them", w); } while (0)
#define ALL_FREED(n) do { CHECK(in_time(&freed_pages, n, 8000), "%d of %d pages came back", FREED(), n); drained(); RIGHT(); CHECK(FREED() == n && !TLB(pages), "%d of %d pages, %ld held", FREED(), n, (long)TLB(pages)); } while (0)
#define KEPT(n, why) do { drained(); RIGHT(); CHECK(FREED() == 0 && TLB(pages) == n, why ": %d given back, %ld held", FREED(), (long)TLB(pages)); } while (0)
static int gts = 2; static struct intel_gt *last; static bool stop_all;
static void *app(void *a) { unsigned r = (unsigned)(long)a; priv = r & 1; while (!READ_ONCE(stop_all)) { struct drm_i915_gem_object *o[8]; for (int i = 0; i < 8; i++) o[i] = obj_new(); usleep(rand_r(&r) % 300); for (int i = 0; i < 8; i++) { obj_unbind(o[i]); if (rand_r(&r) % 4 == 0) { int e = __i915_gem_object_put_pages(o[i]); CHECK(e == 0 || e == -EAGAIN, "put_pages %d", e); CHECK(!e == !i915_gem_object_has_pages(o[i]), "%d, but the pages are %s", e, e ? "gone" : "there"); } i915_gem_free_object(&o[i]->base); } usleep(30000); } return 0; }
static void *trouble(void *a) { unsigned r = 7; while (!READ_ONCE(stop_all)) { struct intel_gt *g = dev.gt[rand_r(&r) % (unsigned)gts]; switch (rand_r(&r) % 6) { case 0: guc_set(g->id, SILENT); break; case 1: guc_set(g->id, LATE); break; case 2: wake_up_all_tlb_invalidate(&g->uc.guc); break; case 3: intel_gt_handle_error(g, ALL_ENGINES, 0, ""); break; case 4: xg_i915_tlb_sleep(&dev); usleep(3000); xg_i915_tlb_wake(&dev); break; default: guc_set(g->id, ANSWERS); } usleep(rand_r(&r) % 20000); } return 0; }
static void hangs(int s) { char b[160]; int n = snprintf(b, sizeof b, "FAIL %s: does not end\n", scenario); write(1, b, (size_t)n); _exit(1); }
static void *serial_request(void *arg) { CHECK(intel_guc_invalidate_tlb_guc(&last->uc.guc) == 0, "no answer"); return NULL; }
static void close_one(void) { close_some(1); drained(); }

int main(int argc, char **argv) {
	const char *value = getenv("STALL");
	if (value) { stalls = true; rng = seed = (unsigned)strtoul(value, NULL, 10); }
	signal(SIGALRM, hangs); alarm(150);
	const int n = atoi(argv[1]); gts = argc > 2 ? atoi(argv[2]) : 2; struct drm_i915_gem_object *o; long t;
	if (n == 15) has_guc = false;
	start(gts); last = dev.gt[gts - 1]; const int L = gts - 1;
	switch (n) {
	case 0: scenario = "the GuC answers"; close_some(300); ALL_FREED(300); CHECK(!TLB(resets), "reset"); break;
	case 1: scenario = "the GuC is silent"; guc_set(L, SILENT); close_some(20); usleep(150000); KEPT(20, "no answer"); guc_set(L, ANSWERS); ALL_FREED(20); CHECK(!TLB(resets), "reset"); break;
	case 2: scenario = "the answers come late"; guc_set(L, LATE); close_some(20); usleep(100000); KEPT(20, "no answer yet"); guc_set(L, ANSWERS); ALL_FREED(20); break;
	case 3: scenario = "the wait is broken off"; guc_set(L, SILENT); close_some(20); for (int i = 0; i < 100; i++) { wake_up_all_tlb_invalidate(&last->uc.guc); usleep(1000); } KEPT(20, "broken off"); guc_set(L, ANSWERS); ALL_FREED(20); break;
	case 4: scenario = "the GT is being reset"; reset_prepare(last); close_some(20); usleep(200000); KEPT(20, "no GuC"); tlb_clear(last); guc_ready(last, true); t = (long)jiffies; reset_finish(last, 0); ALL_FREED(20); break;
	case 5: scenario = "wedged, the engines have stopped"; guc_set(L, SILENT); close_some(20); usleep(50000); KEPT(20, "no answer"); __intel_gt_set_wedged(last); ALL_FREED(20); close_some(20); ALL_FREED(40); break;
	case 6: scenario = "wedged, the engines run on"; guc_set(L, SILENT); last->reset_stops = false; close_some(20); usleep(50000); KEPT(20, "no answer"); __intel_gt_set_wedged(last); usleep(50000); KEPT(20, "engines run"); close_some(200); drained(); t = (long)jiffies + 300; while (NEW && TLB(pages) > 64 && (long)jiffies < t) usleep(1000); drained(); CHECK(TLB(pages) <= 64 && TLB(pages) > 0 && FREED() == 220 - TLB(pages) && TLB(given_up) == FREED(), "%ld held, %d freed, %ld given up", (long)TLB(pages), FREED(), (long)TLB(given_up)); break;
	case 7: scenario = "too much waits, a reset helps"; guc_set(L, SILENT); close_some(100); ALL_FREED(100); CHECK(!no_record, "a reset without a record of the error"); CHECK(TLB(resets) == 1 && model_resets == 1 && !intel_gt_is_wedged(last), "%d resets", model_resets); break;
	case 8: scenario = "too much waits, no reset helps"; guc_set(L, SILENT); last->reset_repairs = false; close_some(100); ALL_FREED(100); CHECK(model_resets == 2 && intel_gt_is_wedged(last) && (gts == 1 || !intel_gt_is_wedged(dev.gt[0])), "%d resets", model_resets); break;
	case 9: scenario = "shrinker and userptr"; guc_set(L, SILENT); o = obj_new(); obj_unbind(o); priv = 1; t = (long)jiffies; int e = __i915_gem_object_put_pages(o); RIGHT(); CHECK(e == -EAGAIN && i915_gem_object_has_pages(o) && FREED() == 0, "%d", e); CHECK((long)jiffies - t <= xg_tlb_wait_ms(1), "WindowServer waited %ld ms", (long)jiffies - t); t = (long)jiffies; for (int i = 0; i < 50; i++) CHECK(__i915_gem_object_put_pages(o) == -EAGAIN, "gone"); CHECK((long)jiffies - t <= 1, "50 more attempts took %ld ms", (long)jiffies - t); guc_set(L, ANSWERS); for (t = (long)jiffies + 80; (e = __i915_gem_object_put_pages(o)) && (long)jiffies < t; usleep(500)); CHECK(e == 0 && FREED() == 1, "%d", e); RIGHT(); i915_gem_free_object(&o->base); drained(); break;
	case 10: scenario = "a page table"; guc_set(L, SILENT); { struct i915_page_table *pt = table(1); struct i915_page_directory pd = { .lock = PTHREAD_MUTEX_INITIALIZER }; CHECK(release_pd_entry(&pd, 0, pt, 0), "still used"); obj_gone(pt->base); free_px(&vm, pt, 0); } usleep(50000); KEPT(1, "no answer"); guc_set(L, ANSWERS); ALL_FREED(1); break;
	case 11: scenario = "sleep"; guc_set(L, SILENT); close_some(20); usleep(20000); t = (long)jiffies; xg_i915_tlb_sleep(&dev); CHECK((long)jiffies - t <= intel_guc_ct_max_queue_time_jiffies(), "going to sleep took %ld ms", (long)jiffies - t); close_some(100); usleep(300000); KEPT(120, "asleep"); CHECK(!model_resets, "a reset during the sleep"); atomic_dec(&last->wakeref); ALL_FREED(120); atomic_inc(&last->wakeref); xg_i915_tlb_wake(&dev); close_some(100); ALL_FREED(220); break;
	case 12: scenario = "unload"; guc_set(L, SILENT); close_some(20); usleep(20000); for (int i = 0; i < gts; i++) __intel_gt_set_wedged(dev.gt[i]); xg_i915_tlb_finish(&dev); drained(); ALL_FREED(20); close_some(5); ALL_FREED(25); break;
	case 13: scenario = "a full queue and a waiting signal"; guc_set(L, LATE); signal_waits = true; last->uc.guc.busy_sends = 5; close_some(20); usleep(50000); KEPT(20, "no answer"); guc_set(L, ANSWERS); ALL_FREED(20); break;
	case 14: scenario = "no memory for the request"; guc_set(L, SILENT); no_memory = true; close_some(20); usleep(300000); KEPT(20, "no memory"); WRITE_ONCE(no_memory, false); guc_set(L, ANSWERS); ALL_FREED(20); break;
	case 15: scenario = "registers instead of a GuC, an engine does not finish"; last->mmio_dead = true; close_some(20); usleep(100000); KEPT(20, "an engine is not done"); WRITE_ONCE(last->mmio_dead, false); ALL_FREED(20); break;
	case 16: scenario = "a parked GT"; { const u32 s = intel_gt_tlb_seqno(last); guc_set(L, SILENT); atomic_dec(&last->wakeref); close_some(20); ALL_FREED(20); CHECK(intel_gt_tlb_seqno(last) == s, "counted without an invalidation"); } break;
	case 17: scenario = "the serial slot"; no_memory = true; { struct task *other = launch(serial_request, NULL); for (int i = 0; i < 3; i++) serial_request(NULL); join(other); } guc_set(L, SILENT); CHECK(intel_guc_invalidate_tlb_guc(&last->uc.guc) == -ETIME, "an answer from nobody"); break;
	case 18: scenario = "everything at once"; { struct task *a[6], *b; for (long i = 0; i < 6; i++) a[i] = launch(app, (void *)i); b = launch(trouble, 0); sleep(4); WRITE_ONCE(stop_all, true); for (int i = 0; i < 6; i++) join(a[i]); join(b); for (int i = 0; i < gts; i++) guc_set(i, ANSWERS); xg_i915_tlb_wake(&dev); mutex_lock(&gpu); int all = next_page; mutex_unlock(&gpu); ALL_FREED(all); CHECK(!TLB(given_up), "given up"); } break;
	case 19: scenario = "silent for seconds, little waits"; guc_set(L, SILENT); close_some(5); pass(3500); KEPT(5, "no answer"); CHECK(!model_resets, "reset too early"); ALL_FREED(5); CHECK(TLB(resets) == 1 && model_resets == 1 && !intel_gt_is_wedged(last), "%d resets", model_resets); break;
	case 20: scenario = "an address space goes with its page tables"; guc_set(L, SILENT); { struct i915_page_table *pt = table(1); struct i915_page_directory *pd = calloc(1, sizeof *pd); pd->pt.base = obj_new(); atomic_inc(&pd->pt.used); pd->entry = calloc(1, sizeof(void *)); pd->entry[0] = pt; obj_gone(pt->base); obj_gone(pd->pt.base); free_px(&vm, pt, 0); free_px(&vm, &pd->pt, 1); } usleep(50000); KEPT(2, "no answer"); guc_set(L, ANSWERS); ALL_FREED(2);
		guc_set(L, SILENT); { struct i915_page_table *a = table(0), *b = table(0); struct i915_vm_pt_stash st = { { a } }; a->stash = b; b->stash = 0; tlb_forget(a->base); tlb_forget(b->base); obj_gone(a->base); obj_gone(b->base); i915_vm_free_pt_stash(&vm, &st); } CHECK(in_time(&freed_pages, 4, 1), "tables that were never used wait"); ALL_FREED(4); break;
	case 21: scenario = "no memory for the request for seconds"; guc_set(L, SILENT); no_memory = true; close_some(5); pass(6500); KEPT(5, "no memory"); CHECK(!model_resets, "a reset does not give memory"); WRITE_ONCE(no_memory, false); guc_set(L, ANSWERS); ALL_FREED(5); break;
	case 22: scenario = "no memory for the request and too much waits"; guc_set(L, SILENT); no_memory = true; close_some(100); pass(1500); KEPT(100, "no memory"); CHECK(!model_resets && !intel_gt_is_wedged(last), "%d resets, wedged %d: a reset does not give memory", model_resets, (int)intel_gt_is_wedged(last)); WRITE_ONCE(no_memory, false); guc_set(L, ANSWERS); ALL_FREED(100); break;
	case 23: scenario = "shrinker, wedged and the engines run on"; guc_set(L, SILENT); last->reset_stops = false; o = obj_new(); obj_unbind(o); __intel_gt_set_wedged(last); for (int i = 0; i < 20; i++) CHECK(!xg_i915_shrink_helps(&dev) && xg_i915_shrink_put_pages(o) == -EAGAIN && !FREED(), "given back without need"); WRITE_ONCE(tight, 1); CHECK(xg_i915_shrink_helps(&dev) && xg_i915_shrink_put_pages(o) == 0 && FREED() == 1 && TLB(given_up) == 1, "macOS is short of memory and never gets the page back"); i915_gem_free_object(&o->base); drained(); break;
	case 24: scenario = "an engine hangs, the GuC needs its time to find it"; last->engine.props.preempt_timeout_ms = 2500; guc_set(L, SILENT); close_some(5); pass(5800); KEPT(5, "no answer"); CHECK(!model_resets, "every program was reset before the GuC had found the one at fault"); guc_set(L, ANSWERS); ALL_FREED(5); CHECK(!TLB(resets), "reset"); break;
	case 25: scenario = "silent before and after a sleep"; guc_set(L, SILENT); close_some(5); pass(1000); xg_i915_tlb_sleep(&dev); pass(4500); xg_i915_tlb_wake(&dev); pass(1500); KEPT(5, "no answer"); CHECK(!model_resets, "a reset right after the wake"); guc_set(L, ANSWERS); ALL_FREED(5); break;
	case 26: scenario = "one GT is dead for good, then the other is silent"; if (gts == 1) break; dev.gt[0]->reset_stops = false; __intel_gt_set_wedged(dev.gt[0]); close_some(5); pass(13500); KEPT(5, "engines run"); guc_set(L, SILENT); close_some(5); pass(7000);
		RIGHT(); CHECK(TLB(resets) == 1 && model_resets == 1 && !intel_gt_is_wedged(last), "%d resets, the GT that works is wedged: %d", model_resets, (int)intel_gt_is_wedged(last)); break;
	case 27: scenario = "both GTs are silent, one much later"; if (gts == 1) break; guc_set(0, SILENT); close_some(5); pass(3000); guc_set(L, SILENT); close_some(5); CHECK(in_time(&model_resets, 1, 3000), "no reset"); pass(300); RIGHT(); CHECK(FREED() <= 5, "%d pages came back without an answer of the second GT", FREED()); CHECK(model_resets == 1, "%d resets: each GT has its own time", model_resets); ALL_FREED(10); CHECK(model_resets == 2, "%d resets", model_resets); break;
	case 28: scenario = "asked all the time while the GuC is silent"; guc_set(L, SILENT); close_some(5); for (t = (long)jiffies + 2000; (long)jiffies < t; usleep(200)) xg_i915_tlb_retry(&dev, false); KEPT(5, "no answer"); CHECK(TLB(silent) < 15, "%d rounds in 2 s: no pause", TLB(silent)); guc_set(L, ANSWERS); ALL_FREED(5); break;
	case 29: scenario = "closed during a sleep, silent"; guc_set(L, SILENT); xg_i915_tlb_sleep(&dev); close_some(5); pass(4500); xg_i915_tlb_wake(&dev); pass(1500); KEPT(5, "no answer"); CHECK(!model_resets, "a reset right after the wake"); ALL_FREED(5); CHECK(model_resets == 1, "%d resets", model_resets); break;
	case 30: scenario = "a dead GT keeps the limit, the other misses a few rounds"; if (gts == 1) break; dev.gt[0]->reset_stops = false; __intel_gt_set_wedged(dev.gt[0]); close_some(200); drained(); for (t = (long)jiffies + 300; TLB(pages) > 64 && (long)jiffies < t; usleep(1000)); CHECK(TLB(pages) == 64, "%ld held", (long)TLB(pages));
		guc_set(L, SILENT); WRITE_ONCE(at_engines, close_one); { const int k = TLB(silent); close_some(5); pass(3000); CHECK(TLB(silent) > k + 3 && !model_resets, "%d resets: what only the dead GT owes counts for the other", model_resets); } break;
	case 31: scenario = "an engine of the other GT needs its time"; if (gts == 1) break; dev.gt[0]->engine.props.preempt_timeout_ms = 2500; guc_set(L, SILENT); close_some(5); pass(5800); KEPT(5, "no answer"); CHECK(!model_resets, "reset too early"); guc_set(L, ANSWERS); ALL_FREED(5); CHECK(!TLB(resets), "reset"); break;
	case 32: scenario = "wedged by the worker, back after seconds"; guc_set(L, SILENT); last->reset_repairs = last->reset_stops = false; close_some(100); for (t = (long)jiffies + 300; !intel_gt_is_wedged(last) && (long)jiffies < t; usleep(500)); CHECK(intel_gt_is_wedged(last) && model_resets == 2, "%d resets", model_resets); WRITE_ONCE(ram, ram * 4); pass(4600);
		guc_ready(last, true); last->reset_repairs = true; clear_bit(I915_WEDGED, &last->reset.flags); pass(2500); RIGHT(); CHECK(model_resets == 2 && !intel_gt_is_wedged(last), "%d resets, wedged %d: the clock of the time before", model_resets, (int)intel_gt_is_wedged(last)); ALL_FREED(100); CHECK(model_resets == 3 && !intel_gt_is_wedged(last), "%d resets, wedged %d: the count of the time before", model_resets, (int)intel_gt_is_wedged(last)); break;
	case 33: scenario = "asleep and awake again in the middle of a round"; guc_set(L, SILENT); close_some(100); for (t = (long)jiffies + 100; (!TLB(rounds) || TLB(pages) <= 64) && (long)jiffies < t; usleep(200)); CHECK(TLB(rounds) && TLB(pages) > 64, "no round under pressure"); xg_i915_tlb_sleep(&dev); CHECK(!model_resets, "a reset on the way to sleep"); close_some(5); usleep(300000); { int k = TLB(rounds); for (t = (long)jiffies + 2100; TLB(rounds) == k && (long)jiffies < t; usleep(200)); CHECK(TLB(rounds) > k, "no round while asleep"); } usleep(5000); guc_set(L, ANSWERS); xg_i915_tlb_wake(&dev); ALL_FREED(105); CHECK(!model_resets, "a question of the time asleep counted"); break;
	case 34: scenario = "silent, and now and then no memory for the question"; guc_set(L, SILENT); close_some(5); pass(3400); WRITE_ONCE(no_memory, true); pass(3500); KEPT(5, "no answer"); CHECK(!model_resets, "a reset does not give memory"); WRITE_ONCE(no_memory, false); CHECK(in_time(&model_resets, 1, 2200), "no reset: the lack of memory restarted the clock"); ALL_FREED(5); break;
	case 35: scenario = "the reset of one GT takes seconds, the other one is silent only for a moment"; if (gts == 1) break; reset_takes_ms = 5000; guc_set(0, SILENT); close_some(5); pass(2000); guc_set(L, SILENT); close_some(5);
		CHECK(in_time(&resets_begun, 1, 4000), "no reset"); guc_set(L, ANSWERS); ALL_FREED(10); CHECK(model_resets == 1, "%d resets: the time of the other GT's reset counts as silence", model_resets); break;
	case 36: scenario = "two slow answers, and no memory for the questions between them"; guc_set(L, SILENT); close_some(5); usleep(400000); WRITE_ONCE(no_memory, true); guc_set(L, ANSWERS); pass(6000); KEPT(5, "no memory");
		guc_set(L, SILENT); WRITE_ONCE(no_memory, false); { const int k = TLB(silent); for (t = (long)jiffies + 2100; TLB(silent) < k + 1 && (long)jiffies < t; usleep(500)); CHECK(TLB(silent) > k, "no slow answer"); } guc_set(L, ANSWERS); ALL_FREED(5); CHECK(!model_resets, "%d resets of a GT that answers", model_resets); break;
	case 37: scenario = "two resets, then a sleep: the count starts anew"; guc_set(L, SILENT); last->reset_repairs = false; close_some(100); CHECK(in_time(&model_resets, 2, 200), "no resets"); xg_i915_tlb_sleep(&dev);
		if (intel_gt_is_wedged(last)) break; last->reset_repairs = true; xg_i915_tlb_wake(&dev); ALL_FREED(100); CHECK(model_resets == 3 && !intel_gt_is_wedged(last), "%d resets, wedged %d", model_resets, (int)intel_gt_is_wedged(last)); break;
	default: return 2;
	}
	fflush(stdout); _exit(0);
}
C
grep -q '#define NEW 1' "$T/real.inc" && HEAD='#define mmio_invalidate_full invalidate_registers' || HEAD='#define mmio_invalidate_full(g) ((void)invalidate_registers(g))
#define xg_i915_tlb_retry(i, n) ((void)0)'
echo "$HEAD" > "$T/real_head.inc"
W="-std=gnu11 -O1 -g -Wall -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable -Wno-undefined-internal -Wno-unused-value -Wno-empty-body -Ishim/include -I$T"
clang $W -fsanitize=address,undefined -fno-sanitize-recover=undefined -o "$T/a" "$T/t.c"; clang $W -fsanitize=thread -o "$T/r" "$T/t.c"
export T TSAN_OPTIONS=halt_on_error=1:exitcode=1
one() { local o; if ! o=$("$T/$1" "$2" "$3" 2>&1); then echo "[$1, $3 GT, case $2] ${o:0:2000}"; return 1; fi; }; export -f one
jobs=$(getconf _NPROCESSORS_ONLN)
(( jobs > 6 )) && jobs=6
{ for s in ${CASES:-$(seq 0 37)}; do echo "a $s 2"; echo "a $s 1"; echo "r $s 2"; done; } | xargs -P "$jobs" -L 1 bash -c 'one "$@"' _ && echo TEST_XG_TLB_PASSED

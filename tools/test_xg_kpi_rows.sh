#!/bin/bash
set -euo pipefail
# Five answers of the LinuxKPI layer that differ from Linux: the error of a fence array, stopping an idle timer, local_clock(), the last
# reference under its lock, the queue of irq_work. An optional argument names another tree to test.
port="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
root="$HOME/src/xe-src"
lkpi="$root/freebsd/sys/compat/linuxkpi/common"
T=$(mktemp -d "${TMPDIR:-/tmp}/kpi_rows.XXXXXX")
trap 'rm -rf "$T"' EXIT
export TMPDIR="$T"
cat > "$T/test.h" <<'C'
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
static int bad;
static void check(const char *what, long got, long want) {
	if (got != want) {
		printf("FAIL %s: %ld, expected %ld\n", what, got, want);
		bad = 1;
	}
}
C
run() {
	clang -std=gnu11 -O1 -I"$T/first" -I"$T/second" -include "$T/test.h" "$T/$1.c" -o "$T/$1"
	if "$T/$1"; then echo "PASS row $1"; else failed=1; fi
}
failed=0

array="$port/xkpi/src/dmabuf/dma-fence-array.c"
if ! grep -q '^dma-fence-array\.c[[:space:]]' "$port/xkpi/exclude.txt"; then
	array="$root/drm-kmod/drivers/dma-buf/dma-fence-array.c"
fi
sed -n '/^irq_dma_fence_array_work(/,/^dma_fence_array_release(/p' "$array" | sed '$d' > "$T/array.inc"
sed -n '/^dma_fence_array_init(/,/^}/p' "$array" >> "$T/array.inc"
cat > "$T/4.c" <<'C'
typedef uint64_t u64;
struct dma_fence { int error, flags, done; };
struct dma_fence_cb { int unused; };
struct dma_fence_array_cb { struct dma_fence_cb cb; struct dma_fence_array *array; };
struct irq_work { int queued; };
struct dma_fence_array {
	struct dma_fence base;
	int num_fences, num_pending;
	struct dma_fence **fences;
	struct irq_work work;
	struct dma_fence_array_cb callbacks[2];
};
#define container_of(p,t,m) ((t *)((char *)(p) - offsetof(t,m)))
#define to_dma_fence_array(p) ((struct dma_fence_array *)(p))
#define atomic_dec_and_test(p) (!--*(p))
#define atomic_read_acquire(p) (*(p))
#define atomic_set(p,v) (*(p) = (v))
#define cmpxchg(p,a,b) __sync_val_compare_and_swap(p,a,b)
#define test_bit(b,p) (*(p))
#define spin_lock_init(...)
#define init_irq_work(...)
#define dma_fence_init(...)
#define dma_fence_get(...)
#define dma_fence_put(...)
#define dma_fence_add_callback(f,c,fn) ((f)->done)
#define dma_fence_is_signaled(f) ((f)->done)
#define dma_fence_signal(f) ((f)->done = 1)
#define irq_work_queue(w) ((w)->queued++)
static void
#include "array.inc"
int main(void) {
	struct dma_fence a = {}, b = {}, *members[] = {&a, &b};
	struct dma_fence_array ar = {};
	dma_fence_array_init(&ar, 2, members, 0, 0, false);
	ar.base.flags = 1;
	check("enable", dma_fence_array_enable_signaling(&ar.base), 1);
	b.error = -5;
	dma_fence_array_cb_func(&b, &ar.callbacks[1].cb);
	check("still pending", ar.work.queued, 0);
	a.error = -7;
	dma_fence_array_cb_func(&a, &ar.callbacks[0].cb);
	check("queued once", ar.work.queued, 1);
	irq_dma_fence_array_work(&ar.work);
	check("first callback error", ar.base.error, -5);
	a.done = b.done = 1;
	ar = (struct dma_fence_array){};
	dma_fence_array_init(&ar, 2, members, 0, 0, false);
	check("already done", dma_fence_array_enable_signaling(&ar.base), 0);
	check("already signalled error", ar.base.error, -7);
	ar = (struct dma_fence_array){};
	dma_fence_array_init(&ar, 2, members, 0, 0, false);
	check("poll", dma_fence_array_signaled(&ar.base), 1);
	check("polled error", ar.base.error, -7);
	ar = (struct dma_fence_array){};
	a.error = 0;
	a.done = b.done = 0;
	dma_fence_array_init(&ar, 2, members, 0, 0, true);
	ar.base.flags = 1;
	dma_fence_array_enable_signaling(&ar.base);
	dma_fence_array_cb_func(&a, &ar.callbacks[0].cb);
	irq_dma_fence_array_work(&ar.work);
	dma_fence_array_cb_func(&b, &ar.callbacks[1].cb);
	check("late error after success", ar.base.error, 0);
	return bad;
}
C
run 4

sed -n '/^_callout_stop_safe(/,/^}/p' "$port/shim/src/fbsd/xg_task.c" > "$T/stop.inc"
compat="$lkpi/src/linux_compat.c"
if grep -q '^linux_compat\.c[[:space:]]' "$port/xkpi/exclude.txt"; then
	compat="$port/xkpi/src/lkpi/linux_compat.c"
fi
sed -n '/^timer_delete(/,/^}/p' "$compat" > "$T/delete.inc"
sed -n '/^timer_delete_sync(/,/^}/p' "$compat" > "$T/sync.inc"
cat > "$T/5.c" <<'C'
struct callout { int c_iflags, c_flags, c_precision; };
struct timer_list { struct callout callout; };
static struct callout *xg_co_dispatching, *xg_co_running;
#define CALLOUT_PENDING 1
#define CALLOUT_ACTIVE 2
#define CS_DRAIN 1
#define TAILQ_REMOVE(...)
#define xg_in_atomic() 0
#define xg_co_acquire(...) 0
#define xg_co_release(en)
#define atomic_load_acq_ptr(p) (*(p))
#define cpu_spinwait()
#define assert_wait(...)
#define thread_block(p) (xg_co_running = NULL)
#define callout_stop(c) _callout_stop_safe(c, 0)
#define callout_drain(c) _callout_stop_safe(c, CS_DRAIN)
int
#include "stop.inc"
int
#include "delete.inc"
int
#include "sync.inc"
int main(void) {
	struct timer_list t = {};
	check("idle stop", callout_stop(&t.callout), -1);
	check("idle delete", timer_delete(&t), 0);
	check("idle sync", timer_delete_sync(&t), 0);
	t.callout.c_iflags = CALLOUT_PENDING;
	check("queued delete", timer_delete(&t), 1);
	check("repeat delete", timer_delete(&t), 0);
	t.callout.c_iflags = CALLOUT_PENDING;
	check("queued sync", timer_delete_sync(&t), 1);
	xg_co_running = &t.callout;
	check("running stop", callout_stop(&t.callout), 0);
	check("running delete", timer_delete(&t), 0);
	check("running sync", timer_delete_sync(&t), 0);
	check("drained", xg_co_running == NULL, 1);
	return bad;
}
C
run 5

mkdir -p "$T/first/linux" "$T/second/linux"
wrapper() {
	if [ -f "$port/shim/include/linux/$1.h" ]; then
		cp "$port/shim/include/linux/$1.h" "$T/first/linux/"
	fi
}
wrapper sched
{
	echo 'static inline uint64_t'
	sed -n '/^local_clock(/,/^}/p' "$lkpi/include/linux/sched.h"
} > "$T/second/linux/sched.h"
sed -n '/^ktime_get_ns(/,/^}/p' "$lkpi/include/linux/ktime.h" > "$T/ktime.inc"
cat > "$T/8.c" <<'C'
#define NSEC_PER_SEC 1000000000ULL
struct timespec { long tv_sec, tv_nsec; };
static struct timespec wall = {21, 0}, uptime = {5, 10};
#define nanotime(ts) (*(ts) = wall)
#define ktime_get_ts(ts) (*(ts) = uptime)
#define timespec_to_ktime(t) ((t).tv_sec * NSEC_PER_SEC + (t).tv_nsec)
#define ktime_to_ns(t) (t)
static inline int64_t
#include "ktime.inc"
#include <linux/sched.h>
int main(void) {
	uint64_t start = local_clock();
	check("uptime ns", start, 5000000010L);
	wall.tv_sec -= 10;
	uptime.tv_nsec += 73;
	check("wall step", (long)local_clock() - (long)start, 73);
	return bad;
}
C
run 8

wrapper refcount
{
	echo 'static inline bool'
	sed -n '/^refcount_dec_and_lock_irqsave(/,/^}/p' "$lkpi/include/linux/refcount.h"
} > "$T/second/linux/refcount.h"
sed -n '/^_atomic_dec_and_lock_irqsave(/,/^}/p' "$port/xkpi/include/linux/spinlock.h" > "$T/lock.inc"
cat > "$T/9.c" <<'C'
typedef int atomic_t, refcount_t, spinlock_t;
static int count, held, racing;
static bool atomic_add_unless(int *p, int delta, int skip) {
	if (*p == skip) return false;
	*p += delta;
	return true;
}
static bool atomic_dec_and_test(int *p) {
	if (--*p) return false;
	check("zero under lock", held, 1);
	return true;
}
static void acquire(void) {
	check("count at lock", count, 1);
	count += racing;
	held = 1;
}
#define spin_lock_irqsave(l,f) do { (f) = 0; acquire(); } while (0)
#define spin_unlock_irqrestore(l,f) (held = 0)
static inline int
#include "lock.inc"
#include <linux/refcount.h>
int main(void) {
	unsigned long flags = 99;
	count = 2;
	check("shared", refcount_dec_and_lock_irqsave(&count, &held, &flags), 0);
	check("fast path", held, 0);
	check("last", refcount_dec_and_lock_irqsave(&count, &held, &flags), 1);
	check("held on success", held, 1);
	check("flags saved", flags, 0);
	held = 0;
	count = racing = 1;
	check("racing increment", refcount_dec_and_lock_irqsave(&count, &held, &flags), 0);
	check("unlocked after race", held, 0);
	check("remaining reference", count, 1);
	return bad;
}
C
run 9

irq="$port/xkpi/include/linux/irq_work.h"
[ -f "$irq" ] || irq="$lkpi/include/linux/irq_work.h"
sed '/^#include/d' "$irq" > "$T/irq.inc"
sed -n '/^taskqueue_enqueue_flags(/,/^}/p' "$port/shim/src/fbsd/xg_task.c" > "$T/enqueue.inc"
init="$port/xkpi/src/lkpi/xg_irq_work.c"
if [ -f "$init" ]; then
	sed '/^#include/d' "$init" > "$T/worker.inc"
else
	echo 'static void xg_irq_init(void *p) {} static void xg_irq_uninit(void *p) {}' > "$T/worker.inc"
fi
cat > "$T/7.c" <<'C'
#include <errno.h>
#include <limits.h>
#include <sys/queue.h>
struct llist_node { void *next; };
struct task { STAILQ_ENTRY(task) ta_link; int ta_pending; };
struct taskqueue { STAILQ_HEAD(, task) tq_queue; int workers; };
static struct taskqueue pool, rcu, worker, *drained, *freed;
struct taskqueue *linux_irq_work_tq = &rcu;
static struct workqueue_struct { struct taskqueue *taskqueue; } system_queue = {&pool}, *system_wq = &system_queue;
#define TASKQUEUE_FAIL_IF_PENDING 1
#define TASKQUEUE_FAIL_IF_CANCELING 2
#define mtx_lock(...)
#define mtx_unlock(...)
#define cv_signal(...)
#define xg_tq_running(...) 0
#define TASK_INIT(...)
#define synchronize_rcu()
#define taskqueue_drain(q,t) (drained = (q))
int
#include "enqueue.inc"
#include "irq.inc"
#define SYSINIT(...)
#define SYSUNINIT(...)
#define current (&worker)
#define panic(...) __builtin_trap()
#define taskqueue_create_fast(...) (&worker)
#define taskqueue_start_threads(q,n,...) ((*(q))->workers = (n), 0)
#define taskqueue_enqueue(q,t) 0
#define taskqueue_drain_all(q) (drained = (q))
#define taskqueue_free(q) (freed = (q))
#include "worker.inc"
int main(void) {
	struct irq_work a = {}, b = {};
	STAILQ_INIT(&pool.tq_queue);
	STAILQ_INIT(&rcu.tq_queue);
	STAILQ_INIT(&worker.tq_queue);
	xg_irq_init(NULL);
	check("one worker", worker.workers, 1);
	bool (*queue)(struct irq_work *) = irq_work_queue;
	check("enqueue", queue(&a), 1);
	check("duplicate", queue(&a), 0);
	check("next", queue(&b), 1);
	check("system queue untouched", STAILQ_EMPTY(&pool.tq_queue), 1);
	check("RCU queue untouched", STAILQ_EMPTY(&rcu.tq_queue), 1);
	check("private FIFO", STAILQ_FIRST(&worker.tq_queue) == &a.irq_task &&
	    STAILQ_NEXT(&a.irq_task, ta_link) == &b.irq_task && !STAILQ_NEXT(&b.irq_task, ta_link), 1);
	irq_work_sync(&a);
	check("sync private queue", drained == &worker, 1);
	drained = NULL;
	xg_irq_uninit(NULL);
	check("drain and free", drained == &worker && freed == &worker, 1);
	return bad;
}
C
run 7
exit "$failed"

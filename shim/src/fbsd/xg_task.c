/*
 * XeGfx: FreeBSD taskqueues and callouts on XNU. A taskqueue is a list run by its own XNU kernel threads; callouts
 * sit on a single sorted queue driven by one kernel thread (zero per-callout allocations, atomic-safe reset/stop,
 * and lock-cancel + drain synchronization as callout(9) promises).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/lock.h>
#include <sys/mutex.h>
#include <sys/condvar.h>
#include <sys/malloc.h>
#include <sys/proc.h>
#include <sys/queue.h>
#include <sys/taskqueue.h>
#include <sys/callout.h>
#include <sys/time.h>
#include <machine/atomic.h>
#include <machine/cpu.h>
#include "xg_xnu.h"
#include "xg_sched.h"

sbintime_t xg_sbinuptime(void);
void xg_lock_acquire(struct lock_object *lo);
void xg_lock_release(struct lock_object *lo);
bool xg_in_atomic(void);

static MALLOC_DEFINE(M_XGTQ, "xgtq", "taskqueues");

#define XG_TQ_THREADS 8
struct taskqueue {
	STAILQ_HEAD(, task) tq_queue;
	struct mtx tq_mutex;
	struct cv tq_cv;		/* work arrived */
	struct cv tq_idle;		/* a task finished */
	const char *tq_name;
	struct task *tq_running[XG_TQ_THREADS];
	struct thread *tq_td[XG_TQ_THREADS];
	int tq_nthreads;
	int tq_alive;
	int tq_exit;
};

struct taskqueue *taskqueue_thread;

static struct taskqueue *
xg_tq_create(const char *name, int mflags)
{
	struct taskqueue *tq = malloc(sizeof(*tq), M_XGTQ, mflags | M_ZERO);

	if (tq == NULL)
		return (NULL);
	STAILQ_INIT(&tq->tq_queue);
	mtx_init(&tq->tq_mutex, name, NULL, MTX_DEF);
	cv_init(&tq->tq_cv, name);
	cv_init(&tq->tq_idle, name);
	tq->tq_name = name;
	return (tq);
}

struct taskqueue *
taskqueue_create(const char *name, int mflags, taskqueue_enqueue_fn enqueue, void *context)
{
	return (xg_tq_create(name, mflags));
}

struct taskqueue *
taskqueue_create_fast(const char *name, int mflags, taskqueue_enqueue_fn enqueue, void *context)
{
	return (xg_tq_create(name, mflags));
}

void
taskqueue_thread_enqueue(void *context)
{
}

struct xg_tq_arg { struct taskqueue *tq; int slot; };

static void
xg_tq_worker(void *arg, int wr)
{
	struct xg_tq_arg a = *(struct xg_tq_arg *)arg;
	struct taskqueue *tq = a.tq;
	struct task *t;
	int pending;

	free(arg, M_XGTQ);
	xg_td_pin_current();
	mtx_lock(&tq->tq_mutex);
	tq->tq_td[a.slot] = curthread;
	for (;;) {
		while (STAILQ_EMPTY(&tq->tq_queue) && !tq->tq_exit)
			cv_wait(&tq->tq_cv, &tq->tq_mutex);
		if (tq->tq_exit)
			break;
		t = STAILQ_FIRST(&tq->tq_queue);
		STAILQ_REMOVE_HEAD(&tq->tq_queue, ta_link);
		pending = t->ta_pending;
		t->ta_pending = 0;
		tq->tq_running[a.slot] = t;
		mtx_unlock(&tq->tq_mutex);
		t->ta_func(t->ta_context, pending);
		mtx_lock(&tq->tq_mutex);
		tq->tq_running[a.slot] = NULL;
		cv_broadcast(&tq->tq_idle);
	}
	tq->tq_td[a.slot] = NULL;
	tq->tq_alive--;
	cv_broadcast(&tq->tq_idle);
	mtx_unlock(&tq->tq_mutex);
	xg_sched_td_cleanup(curthread);
	xg_td_detach_current();
	thread_terminate(current_thread());
}

int
taskqueue_start_threads(struct taskqueue **tqp, int count, int pri, const char *name, ...)
{
	struct taskqueue *tq = *tqp;
	xg_thread_t th;

	for (int i = 0; i < count && tq->tq_nthreads < XG_TQ_THREADS; i++) {
		struct xg_tq_arg *a = malloc(sizeof(*a), M_XGTQ, M_WAITOK);

		a->tq = tq;
		/* counted before the worker first runs, so taskqueue_free cannot free tq under it */
		mtx_lock(&tq->tq_mutex);
		a->slot = tq->tq_nthreads++;
		tq->tq_alive++;
		mtx_unlock(&tq->tq_mutex);
		if (kernel_thread_start(xg_tq_worker, a, &th) != 0) {
			free(a, M_XGTQ);
			mtx_lock(&tq->tq_mutex);
			tq->tq_nthreads--;
			tq->tq_alive--;
			mtx_unlock(&tq->tq_mutex);
			return (ENOMEM);
		}
		thread_deallocate(th);
	}
	return (0);
}

static int
xg_tq_running(struct taskqueue *tq, struct task *t)
{
	for (int i = 0; i < tq->tq_nthreads; i++)
		if (tq->tq_running[i] == t)
			return (1);
	return (0);
}

int
taskqueue_enqueue_flags(struct taskqueue *tq, struct task *t, int flags)
{
	mtx_lock(&tq->tq_mutex);
	if (t->ta_pending != 0) {
		if (flags & TASKQUEUE_FAIL_IF_PENDING) {
			mtx_unlock(&tq->tq_mutex);
			return (EEXIST);
		}
		if (t->ta_pending < USHRT_MAX)
			t->ta_pending++;
		mtx_unlock(&tq->tq_mutex);
		return (0);
	}
	if ((flags & TASKQUEUE_FAIL_IF_CANCELING) && xg_tq_running(tq, t)) {
		/* fine to queue again while running; FreeBSD only refuses while a cancel is in progress */
	}
	STAILQ_INSERT_TAIL(&tq->tq_queue, t, ta_link);
	t->ta_pending = 1;
	cv_signal(&tq->tq_cv);
	mtx_unlock(&tq->tq_mutex);
	return (0);
}

int
taskqueue_enqueue(struct taskqueue *tq, struct task *t)
{
	return (taskqueue_enqueue_flags(tq, t, 0));
}

int
taskqueue_cancel(struct taskqueue *tq, struct task *t, u_int *pendp)
{
	int busy;

	mtx_lock(&tq->tq_mutex);
	if (t->ta_pending != 0) {
		STAILQ_REMOVE(&tq->tq_queue, t, task, ta_link);
		cv_broadcast(&tq->tq_idle);	/* a drain may wait for just this task, and it never ends now */
	}
	if (pendp != NULL)
		*pendp = t->ta_pending;
	t->ta_pending = 0;
	busy = xg_tq_running(tq, t);
	mtx_unlock(&tq->tq_mutex);
	return (busy ? EBUSY : 0);
}

void
taskqueue_drain(struct taskqueue *tq, struct task *t)
{
	mtx_lock(&tq->tq_mutex);
	while (t->ta_pending != 0 || xg_tq_running(tq, t))
		cv_wait(&tq->tq_idle, &tq->tq_mutex);
	mtx_unlock(&tq->tq_mutex);
}

static int
xg_tq_busy(struct taskqueue *tq)
{
	for (int i = 0; i < tq->tq_nthreads; i++)
		if (tq->tq_running[i] != NULL)
			return (1);
	return (!STAILQ_EMPTY(&tq->tq_queue));
}

void
taskqueue_drain_all(struct taskqueue *tq)
{
	mtx_lock(&tq->tq_mutex);
	while (xg_tq_busy(tq))
		cv_wait(&tq->tq_idle, &tq->tq_mutex);
	mtx_unlock(&tq->tq_mutex);
}

int
taskqueue_poll_is_busy(struct taskqueue *tq, struct task *t)
{
	int r;

	mtx_lock(&tq->tq_mutex);
	r = t->ta_pending != 0 || xg_tq_running(tq, t);
	mtx_unlock(&tq->tq_mutex);
	return (r);
}

int
taskqueue_member(struct taskqueue *tq, struct thread *td)
{
	for (int i = 0; i < tq->tq_nthreads; i++)
		if (tq->tq_td[i] == td)
			return (1);
	return (0);
}

void
taskqueue_free(struct taskqueue *tq)
{
	mtx_lock(&tq->tq_mutex);
	tq->tq_exit = 1;
	cv_broadcast(&tq->tq_cv);
	while (tq->tq_alive > 0)
		cv_wait(&tq->tq_idle, &tq->tq_mutex);
	mtx_unlock(&tq->tq_mutex);
	cv_destroy(&tq->tq_cv);
	cv_destroy(&tq->tq_idle);
	mtx_destroy(&tq->tq_mutex);
	free(tq, M_XGTQ);
}

/* ---- callouts ---- */
/*
 * Single sorted TAILQ under an IRQ-off spinlock driven by one kernel thread: callout_init() allocates nothing
 * (FreeBSD has no callout_destroy, so per-callout thread_call_t leaked on ephemeral timers/delayed_work), reset/stop
 * stay atomic-safe under spinlocks or IRQ filters, and xg_co_running is set under xg_co_lock before dropping it so
 * callout_drain() cannot race with dispatch.
 */
static TAILQ_HEAD(, callout) xg_co_q = TAILQ_HEAD_INITIALIZER(xg_co_q);
static struct callout *xg_co_dispatching;
static struct callout *xg_co_running;	/* compared, never dereferenced: a stopped callout may be freed while its firing is skipped */
static volatile u_int xg_co_lock;
static int xg_co_wait;
static int xg_co_drain_wait;
static int xg_co_exit;
static int xg_co_alive;

static int
xg_co_acquire(const char *file, int line)
{
	int en = ml_set_interrupts_enabled(0);
	struct xg_spin s = { 0, 0, 0 };

	while (!atomic_cmpset_acq_int(&xg_co_lock, 0, 1)) {
		while (xg_co_lock != 0) {
			cpu_spinwait();
			xg_spin_note(&s, "callout queue", NULL, file, line, 0);
		}
	}
	return (en);
}

static void
xg_co_release(int en)
{
	atomic_store_rel_int(&xg_co_lock, 0);
	ml_set_interrupts_enabled(en);
}

static void
xg_co_worker(void *arg, int wr)
{
	int en;

	xg_td_pin_current();
	en = xg_co_acquire(__FILE__, __LINE__);
	for (;;) {
		struct callout *c = TAILQ_FIRST(&xg_co_q);
		sbintime_t now;

		if (xg_co_exit && c == NULL)
			break;
		if (c == NULL) {
			assert_wait(&xg_co_wait, XG_THREAD_UNINT);
			xg_co_release(en);
			thread_block(NULL);
			en = xg_co_acquire(__FILE__, __LINE__);
			continue;
		}
		now = xg_sbinuptime();
		if (c->c_time > now) {
			sbintime_t rem = c->c_time - now;
			unsigned long long iv;

			if (rem > 60LL * SBT_1S)
				rem = 60LL * SBT_1S;
			nanoseconds_to_absolutetime((unsigned long long)sbttons(rem), &iv);
			assert_wait_deadline(&xg_co_wait, XG_THREAD_UNINT, mach_absolute_time() + iv);
			xg_co_release(en);
			thread_block(NULL);
			en = xg_co_acquire(__FILE__, __LINE__);
			continue;
		}
		TAILQ_REMOVE(&xg_co_q, c, c_links.tqe);
		c->c_iflags &= ~CALLOUT_PENDING;
		callout_func_t *fn = c->c_func;
		void *carg = c->c_arg;
		struct lock_object *lo = c->c_lock;
		int ret_unlocked = (c->c_flags & CALLOUT_RETURNUNLOCKED) != 0;
		xg_co_running = c;
		if (lo != NULL)		/* without a lock the firing counts as started, as in FreeBSD: stop returns 0 */
			xg_co_dispatching = c;
		xg_co_release(en);

		if (lo != NULL)
			xg_lock_acquire(lo);
		/*
		 * Re-check after acquiring c_lock: if a caller stopped or rescheduled c while we waited on c_lock,
		 * xg_co_dispatching was cleared, so skip this stale firing without reading c.
		 */
		en = xg_co_acquire(__FILE__, __LINE__);
		int run = lo == NULL || xg_co_dispatching == c;
		if (xg_co_dispatching == c)
			xg_co_dispatching = NULL;
		xg_co_release(en);
		if (run) {
			fn(carg);
			if (lo != NULL && !ret_unlocked)
				xg_lock_release(lo);
		} else if (lo != NULL) {
			xg_lock_release(lo);
		}

		en = xg_co_acquire(__FILE__, __LINE__);
		xg_co_running = NULL;
		thread_wakeup_prim(&xg_co_drain_wait, 0, XG_THREAD_AWAKENED);
	}
	xg_co_alive = 0;
	thread_wakeup_prim(&xg_co_drain_wait, 0, XG_THREAD_AWAKENED);
	xg_co_release(en);
	xg_sched_td_cleanup(curthread);
	xg_td_detach_current();
	thread_terminate(current_thread());
}

/* the system "thread" taskqueue and callout worker FreeBSD starts at boot */
void
xg_task_init(void)
{
	xg_thread_t th;
	int en;

	taskqueue_thread = xg_tq_create("thread taskq", M_WAITOK);
	taskqueue_start_threads(&taskqueue_thread, 1, PWAIT, "thread taskq");
	en = xg_co_acquire(__FILE__, __LINE__);
	xg_co_exit = 0;
	xg_co_alive = 1;
	xg_co_release(en);
	if (kernel_thread_start(xg_co_worker, NULL, &th) != 0) {
		en = xg_co_acquire(__FILE__, __LINE__);
		xg_co_alive = 0;
		xg_co_release(en);
		panic("xegfx: no callout worker thread");
	}
	thread_deallocate(th);
}

void
xg_task_callout_stop(void)
{
	int en = xg_co_acquire(__FILE__, __LINE__);

	xg_co_exit = 1;
	thread_wakeup_prim(&xg_co_wait, 1, XG_THREAD_AWAKENED);
	while (xg_co_alive) {
		assert_wait(&xg_co_drain_wait, XG_THREAD_UNINT);
		xg_co_release(en);
		thread_block(NULL);
		en = xg_co_acquire(__FILE__, __LINE__);
	}
	xg_co_release(en);
}

void
callout_init(struct callout *c, int mpsafe)
{
	bzero(c, sizeof(*c));
	if (mpsafe)
		c->c_iflags |= CALLOUT_MPSAFE;
}

void
_callout_init_lock(struct callout *c, struct lock_object *lock, int flags)
{
	callout_init(c, 1);
	c->c_lock = lock;
	c->c_flags |= flags & (CALLOUT_RETURNUNLOCKED | CALLOUT_SHAREDLOCK);
}

int
callout_reset_sbt_on(struct callout *c, sbintime_t sbt, sbintime_t prec, callout_func_t *func, void *arg,
    int cpu, int flags)
{
	sbintime_t when = (flags & C_ABSOLUTE) ? sbt : xg_sbinuptime() + sbt;
	struct callout *it;
	int en, was = 0;

	en = xg_co_acquire(__FILE__, __LINE__);
	if (c->c_iflags & CALLOUT_PENDING) {
		TAILQ_REMOVE(&xg_co_q, c, c_links.tqe);
		was = 1;
	} else if (xg_co_dispatching == c) {
		xg_co_dispatching = NULL;
		was = 1;
	}
	c->c_func = func;
	c->c_arg = arg;
	c->c_time = when;
	c->c_precision++;
	c->c_iflags |= CALLOUT_PENDING;
	c->c_flags |= CALLOUT_ACTIVE;
	TAILQ_FOREACH(it, &xg_co_q, c_links.tqe) {
		if (when < it->c_time) {
			TAILQ_INSERT_BEFORE(it, c, c_links.tqe);
			goto inserted;
		}
	}
	TAILQ_INSERT_TAIL(&xg_co_q, c, c_links.tqe);
inserted:
	if (c == TAILQ_FIRST(&xg_co_q))
		thread_wakeup_prim(&xg_co_wait, 1, XG_THREAD_AWAKENED);
	xg_co_release(en);
	return (was);
}

int
_callout_stop_safe(struct callout *c, int flags)
{
	int en, was = 0, can_sleep = !xg_in_atomic();

	en = xg_co_acquire(__FILE__, __LINE__);
	if (c->c_iflags & CALLOUT_PENDING) {
		TAILQ_REMOVE(&xg_co_q, c, c_links.tqe);
		c->c_iflags &= ~CALLOUT_PENDING;
		was = 1;
	} else if (xg_co_dispatching == c) {
		xg_co_dispatching = NULL;
		was = 1;
	} else if (xg_co_running != c)
		was = -1;
	c->c_flags &= ~CALLOUT_ACTIVE;
	c->c_precision++;
	if (flags & CS_DRAIN) {
		while ((c->c_iflags & CALLOUT_PENDING) || xg_co_running == c) {
			if (c->c_iflags & CALLOUT_PENDING) {
				was = 1;
				TAILQ_REMOVE(&xg_co_q, c, c_links.tqe);
				c->c_iflags &= ~CALLOUT_PENDING;
				c->c_flags &= ~CALLOUT_ACTIVE;
				c->c_precision++;
			} else if (xg_co_dispatching == c) {
				was = 1;
				xg_co_dispatching = NULL;
				c->c_flags &= ~CALLOUT_ACTIVE;
				c->c_precision++;
			}
			if (xg_co_running != c)
				break;
			if (!can_sleep) {	/* an irq_work function runs in an RCU section, which turns preemption off here */
				xg_co_release(en);
				while (atomic_load_acq_ptr((volatile uintptr_t *)&xg_co_running) == (uintptr_t)c)
					cpu_spinwait();
				en = xg_co_acquire(__FILE__, __LINE__);
				continue;
			}
			assert_wait(&xg_co_drain_wait, XG_THREAD_UNINT);
			xg_co_release(en);
			thread_block(NULL);
			en = xg_co_acquire(__FILE__, __LINE__);
		}
	}
	xg_co_release(en);
	return (was);
}

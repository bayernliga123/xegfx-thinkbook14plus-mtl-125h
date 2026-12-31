/*
 * User-space pthread tests for Defects 1, 2 (and xg_td_diag), and 3
 * directly compiling shim/src/fbsd/xg_kern.c and shim/src/fbsd/xg_task.c.
 */
#include "test_stubs.h"
#include "xg_xnu.h"
#include "xg_sched.h"
#include <time.h>
#include <unistd.h>
#include <setjmp.h>

/* Globals referenced by xg_kern.c / xg_task.c */
cpuset_t all_cpus;
struct mtx xg_thread_lock_mtx;
char xg_env[64];
const char *xg_env_default = "";
unsigned int real_ncpus = 4;
int xg_spin_panic = 0;

struct xg_xnu_thread {
	unsigned long long tid;
};

/* Per-pthread simulated XNU thread identity and interrupt state */
static __thread struct xg_xnu_thread tls_default_th;
static __thread xg_thread_t tls_cur_th = NULL;
static __thread int tls_irq_en = 1;
static __thread int tls_intr_arm = 0;
static __thread void (*tls_intr_fn)(void) = NULL;
static unsigned long long g_next_xtid = 1;

static uint64_t
now_ns(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

xg_thread_t
current_thread(void)
{
	if (tls_cur_th == NULL) {
		tls_default_th.tid = __atomic_fetch_add(&g_next_xtid, 1, __ATOMIC_RELAXED);
		tls_cur_th = &tls_default_th;
	}
	return tls_cur_th;
}

unsigned long long
xg_xnu_thread_tid(xg_thread_t th)
{
	return th->tid;
}

int cpu_number(void) { return 0; }
unsigned long long mach_absolute_time(void) { return now_ns(); }
void absolutetime_to_nanoseconds(unsigned long long a, unsigned long long *r) { *r = a; }
void nanoseconds_to_absolutetime(unsigned long long ns, unsigned long long *r) { *r = ns; }
void IODelay(unsigned int us) { usleep(us); }
void IOSleep(unsigned int ms) { usleep(ms * 1000); }
void *IOMalloc(unsigned long sz) { return xg_host_malloc(sz); }
void *IOMallocZero(unsigned long sz) { return xg_host_calloc(1, sz); }
void IOFree(void *p, unsigned long sz __unused) { xg_host_free(p); }
int PE_parse_boot_argn(const char *s __unused, void *p __unused, int m __unused) { return 0; }
int PE_parse_boot_arg_str(const char *s __unused, char *p __unused, int m __unused) { return 0; }
void read_random(void *b, unsigned int n) { memset(b, 0x5a, n); }
void xg_spin_note(struct xg_spin *s __unused, const char *k __unused, const char *n __unused,
    const char *f __unused, int l __unused, unsigned long o __unused) {}

struct xg_lck_grp { int dummy; };
struct xg_lck_spin { int held; };
xg_lck_grp_t *lck_grp_alloc_init(const char *n __unused, void *a __unused) {
	return calloc(1, sizeof(struct xg_lck_grp));
}
xg_lck_spin_t *lck_spin_alloc_init(xg_lck_grp_t *g __unused, void *a __unused) {
	return calloc(1, sizeof(struct xg_lck_spin));
}
void lck_spin_lock(xg_lck_spin_t *l) { l->held++; }
void lck_spin_unlock(xg_lck_spin_t *l) { l->held--; }

int
ml_get_interrupts_enabled(void)
{
	return tls_irq_en;
}

int
ml_set_interrupts_enabled(int enable)
{
	int old = tls_irq_en;
	if (!enable && tls_intr_arm > 0) {
		if (--tls_intr_arm == 0 && tls_intr_fn != NULL) {
			void (*fn)(void) = tls_intr_fn;
			tls_intr_fn = NULL;
			tls_irq_en = 0;
			fn();
			tls_irq_en = old;
		}
	}
	tls_irq_en = enable ? 1 : 0;
	return old;
}

/* Panic hook with optional longjmp */
static __thread int tls_expect_panic = 0;
static __thread jmp_buf tls_panic_jmp;
static char g_last_panic[256];

void
panic(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(g_last_panic, sizeof(g_last_panic), fmt, ap);
	va_end(ap);
	if (tls_expect_panic)
		longjmp(tls_panic_jmp, 1);
	fprintf(stderr, "UNEXPECTED PANIC: %s\n", g_last_panic);
	abort();
}

/* Malloc/Free for xg_task.c */
MALLOC_DEFINE(M_TEMP, "temp", "temp");
MALLOC_DEFINE(M_DEVBUF, "devbuf", "devbuf");
void *xg_test_malloc(size_t sz, struct malloc_type *t __unused, int flags) {
	return (flags & M_ZERO) ? xg_host_calloc(1, sz) : xg_host_malloc(sz);
}
void xg_test_free(void *p, struct malloc_type *t __unused) { xg_host_free(p); }

/* Mutex / CV */
void mtx_init(struct mtx *m, const char *name, const char *type __unused, int opts __unused) {
	memset(m, 0, sizeof(*m));
	m->lock_object.lo_name = name;
	pthread_mutex_init(&m->pm, NULL);
	m->pm_init = 1;
}
void mtx_destroy(struct mtx *m) {
	if (m->pm_init) pthread_mutex_destroy(&m->pm);
	m->pm_init = 0;
}
void mtx_lock(struct mtx *m) {
	if (!m->pm_init) { pthread_mutex_init(&m->pm, NULL); m->pm_init = 1; }
	pthread_mutex_lock(&m->pm);
}
void mtx_unlock(struct mtx *m) { pthread_mutex_unlock(&m->pm); }
void cv_init(struct cv *c, const char *d) { c->cv_description = d; pthread_cond_init(&c->pc, NULL); }
void cv_destroy(struct cv *c) { pthread_cond_destroy(&c->pc); }
void cv_wait(struct cv *c, struct mtx *m) { pthread_cond_wait(&c->pc, &m->pm); }
void cv_signal(struct cv *c) { pthread_cond_signal(&c->pc); }
void cv_broadcast(struct cv *c) { pthread_cond_broadcast(&c->pc); }

/* XNU assert_wait / thread_block / thread_wakeup_prim */
#define MAX_WAITERS 64
struct waiter {
	int used;
	void *ev;
	int woken;
	uint64_t deadline_ns;
	pthread_cond_t cond;
};
static pthread_mutex_t g_wait_mtx = PTHREAD_MUTEX_INITIALIZER;
static struct waiter g_waiters[MAX_WAITERS];
static __thread struct waiter *tls_waiter = NULL;

static struct waiter *
get_waiter(void)
{
	if (tls_waiter != NULL)
		return tls_waiter;
	pthread_mutex_lock(&g_wait_mtx);
	for (int i = 0; i < MAX_WAITERS; i++) {
		if (!g_waiters[i].used) {
			g_waiters[i].used = 1;
			pthread_cond_init(&g_waiters[i].cond, NULL);
			tls_waiter = &g_waiters[i];
			break;
		}
	}
	pthread_mutex_unlock(&g_wait_mtx);
	return tls_waiter;
}

xg_wait_result_t
assert_wait(void *ev, int intr __unused)
{
	struct waiter *w = get_waiter();
	pthread_mutex_lock(&g_wait_mtx);
	w->ev = ev;
	w->woken = 0;
	w->deadline_ns = 0;
	pthread_mutex_unlock(&g_wait_mtx);
	return 0;
}

xg_wait_result_t
assert_wait_deadline(void *ev, int intr __unused, unsigned long long dl)
{
	struct waiter *w = get_waiter();
	pthread_mutex_lock(&g_wait_mtx);
	w->ev = ev;
	w->woken = 0;
	w->deadline_ns = dl;
	pthread_mutex_unlock(&g_wait_mtx);
	return 0;
}

int
thread_wakeup_prim(void *ev, int one, xg_wait_result_t res __unused)
{
	int n = 0;
	pthread_mutex_lock(&g_wait_mtx);
	for (int i = 0; i < MAX_WAITERS; i++) {
		if (g_waiters[i].used && g_waiters[i].ev == ev) {
			g_waiters[i].ev = NULL;
			g_waiters[i].woken = 1;
			pthread_cond_signal(&g_waiters[i].cond);
			n++;
			if (one)
				break;
		}
	}
	pthread_mutex_unlock(&g_wait_mtx);
	return n;
}

static int g_blocked_atomic;	/* XNU panics on a thread that blocks with preemption off */

xg_wait_result_t
thread_block(void *cont __unused)
{
	struct waiter *w = get_waiter();
	if (xg_curthread()->td_critnest != 0)
		__atomic_fetch_add(&g_blocked_atomic, 1, __ATOMIC_SEQ_CST);
	xg_wait_result_t res = XG_THREAD_AWAKENED;
	pthread_mutex_lock(&g_wait_mtx);
	while (!w->woken) {
		if (w->deadline_ns == 0) {
			pthread_cond_wait(&w->cond, &g_wait_mtx);
		} else {
			uint64_t now = now_ns();
			if (now >= w->deadline_ns) {
				res = XG_THREAD_TIMED_OUT;
				break;
			}
			uint64_t rem = w->deadline_ns - now;
			struct timespec ts;
			clock_gettime(CLOCK_REALTIME, &ts);
			ts.tv_sec += (time_t)(rem / 1000000000ULL);
			ts.tv_nsec += (long)(rem % 1000000000ULL);
			if (ts.tv_nsec >= 1000000000L) {
				ts.tv_sec++;
				ts.tv_nsec -= 1000000000L;
			}
			int r = pthread_cond_timedwait(&w->cond, &g_wait_mtx, &ts);
			if (r == ETIMEDOUT) {
				res = XG_THREAD_TIMED_OUT;
				break;
			}
		}
	}
	w->ev = NULL;
	pthread_mutex_unlock(&g_wait_mtx);
	return res;
}

/* kernel_thread_start on pthreads */
struct kthread_tramp {
	void (*fn)(void *, int);
	void *param;
	xg_thread_t th;
};

static void *
kthread_entry(void *arg)
{
	struct kthread_tramp *t = (struct kthread_tramp *)arg;
	void (*fn)(void *, int) = t->fn;
	void *param = t->param;
	tls_cur_th = t->th;
	xg_host_free(t);
	fn(param, 0);
	return NULL;
}

int
kernel_thread_start(void (*cont)(void *, int), void *param, xg_thread_t *out)
{
	struct kthread_tramp *t = calloc(1, sizeof(*t));
	xg_thread_t th = calloc(1, sizeof(*th));
	pthread_t pt;
	th->tid = __atomic_fetch_add(&g_next_xtid, 1, __ATOMIC_RELAXED);
	t->fn = cont;
	t->param = param;
	t->th = th;
	if (out != NULL)
		*out = th;
	if (pthread_create(&pt, NULL, kthread_entry, t) != 0)
		return ENOMEM;
	pthread_detach(pt);
	return 0;
}

void thread_deallocate(xg_thread_t th __unused) {}
int thread_terminate(xg_thread_t th __unused) { pthread_exit(NULL); return 0; }

/* Callout lock hooks with deterministic rendezvous for Test 3 */
static pthread_mutex_t g_co_hook_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_co_hook_cv = PTHREAD_COND_INITIALIZER;
static int g_co_worker_at_lock = 0;

void
xg_lock_acquire(struct lock_object *lo)
{
	struct mtx *m = (struct mtx *)lo;
	pthread_mutex_lock(&g_co_hook_mtx);
	g_co_worker_at_lock = 1;
	pthread_cond_broadcast(&g_co_hook_cv);
	pthread_mutex_unlock(&g_co_hook_mtx);
	mtx_lock(m);
}

void
xg_lock_release(struct lock_object *lo)
{
	struct mtx *m = (struct mtx *)lo;
	mtx_unlock(m);
}

/* ---- Faithful model of xg_sched.c tidhash + put_task_struct + atomic-sleep guard ---- */
#define TEST_TID_BUCKETS 256
static LIST_HEAD(, thread) g_tidhash[TEST_TID_BUCKETS];
static pthread_mutex_t g_reg_mtx = PTHREAD_MUTEX_INITIALIZER;
static int g_sleep_violations = 0;
static int g_put_count = 0;
static void *g_put_log[64];
static int g_recycle_finishes = 0;

#define STALE_MAX 64
static void *g_stale_overflow[STALE_MAX];
static int g_stale_overflow_cnt = 0;

static void
check_may_sleep(const char *where)
{
	if (!ml_get_interrupts_enabled()) {
		fprintf(stderr, "FAIL: %s called with interrupts OFF!\n", where);
		g_sleep_violations++;
	}
}

static void
record_put_task(void *ts)
{
	if (ts == NULL)
		return;
	check_may_sleep("put_task_struct");
	pthread_mutex_lock(&g_reg_mtx);
	if (g_put_count < 64)
		g_put_log[g_put_count] = ts;
	g_put_count++;
	pthread_mutex_unlock(&g_reg_mtx);
}

static struct thread *
test_tdfind(lwpid_t tid)
{
	struct thread *td;
	pthread_mutex_lock(&g_reg_mtx);
	LIST_FOREACH(td, &g_tidhash[(u_int)tid % TEST_TID_BUCKETS], td_hash) {
		if (td->td_tid == tid)
			break;
	}
	pthread_mutex_unlock(&g_reg_mtx);
	return td;
}

void
xg_sched_td_register(struct thread *td)
{
	pthread_mutex_lock(&g_reg_mtx);
	if (td->td_hash.le_prev == NULL)
		LIST_INSERT_HEAD(&g_tidhash[(u_int)td->td_tid % TEST_TID_BUCKETS], td, td_hash);
	pthread_mutex_unlock(&g_reg_mtx);
}

static void
test_unregister(struct thread *td)
{
	pthread_mutex_lock(&g_reg_mtx);
	if (td->td_hash.le_prev != NULL) {
		LIST_REMOVE(td, td_hash);
		td->td_hash.le_prev = NULL;
	}
	pthread_mutex_unlock(&g_reg_mtx);
}

#ifdef TEST_OLD_API
void
xg_sched_td_reset_nosleep(struct thread *td, int new_tid)
{
	td->td_pflags &= ~TDP_KTHREAD;
	td->td_pinned = 0;
	SIGEMPTYSET(td->td_siglist);
	strlcpy(td->td_name, "xnu", sizeof(td->td_name));
	if (new_tid > 0)
		td->td_tid = (lwpid_t)new_tid;
}
#else
void *
xg_sched_td_reset_nosleep(struct thread *td, int new_tid)
{
	void *ts = td->td_lkpi_task;
	td->td_lkpi_task = NULL;
	td->td_emuldata = NULL;
	td->td_pflags &= ~TDP_KTHREAD;
	td->td_pinned = 0;
	td->td_priority = PUSER;
	SIGEMPTYSET(td->td_siglist);
	strlcpy(td->td_name, "xnu", sizeof(td->td_name));
	if (new_tid > 0)
		td->td_tid = (lwpid_t)new_tid;
	return ts;
}

void
xg_sched_td_defer_put(void *ts)
{
	if (ts == NULL)
		return;
	pthread_mutex_lock(&g_reg_mtx);
	if (g_stale_overflow_cnt < STALE_MAX)
		g_stale_overflow[g_stale_overflow_cnt++] = ts;
	pthread_mutex_unlock(&g_reg_mtx);
}

static struct thread *g_intr_cleared;

void
xg_sched_td_clear_intr(struct thread *td)
{
	g_intr_cleared = td;
}

void
xg_sched_td_put_task(void *ts)
{
	record_put_task(ts);
}

void
xg_sched_td_drain_stale(void)
{
	if (g_stale_overflow_cnt > 0)
		check_may_sleep("xg_sched_td_drain_stale");
	for (;;) {
		void *ts = NULL;
		pthread_mutex_lock(&g_reg_mtx);
		if (g_stale_overflow_cnt > 0)
			ts = g_stale_overflow[--g_stale_overflow_cnt];
		pthread_mutex_unlock(&g_reg_mtx);
		if (ts == NULL)
			return;
		record_put_task(ts);
	}
}

static int g_proc_busy;

bool
xg_sched_td_finish_recycle(struct thread *td, void *stale_ts)
{
	xg_sched_td_defer_put(stale_ts);
	if (g_proc_busy)	/* PROC_TRYLOCK lost */
		return (false);
	/* Simulate PROC_LOCK calling curthread recursively to verify no infinite recursion */
	struct thread *self = xg_curthread();
	if (self != td && self->td_critnest != 0)
		g_sleep_violations++;
	test_unregister(td);
	xg_sched_td_register(td);
	g_recycle_finishes++;
	return (true);
}
#endif

void
xg_sched_td_cleanup(struct thread *td)
{
	void *ts;
	check_may_sleep("xg_sched_td_cleanup");
	/* Simulate PROC_LOCK calling curthread */
	(void)xg_curthread();
	ts = td->td_lkpi_task;
	td->td_lkpi_task = NULL;
	test_unregister(td);
	td->td_emuldata = NULL;
	xg_sched_td_reset_nosleep(td, 0);
	record_put_task(ts);
}

void
xg_sched_td_recycle(struct thread *td, int new_tid)
{
	xg_sched_td_cleanup(td);
	if (new_tid > 0)
		td->td_tid = (lwpid_t)new_tid;
	xg_sched_td_register(td);
	g_recycle_finishes++;
}

/* External declarations from xg_task.c / xg_kern.c */
void xg_kern_init(void);
void xg_task_init(void);
void xg_task_callout_stop(void);
struct taskqueue;
extern struct taskqueue *taskqueue_thread;
int taskqueue_enqueue(struct taskqueue *tq, struct task *t);
void taskqueue_drain(struct taskqueue *tq, struct task *t);
void taskqueue_free(struct taskqueue *tq);
#ifndef TEST_OLD_API
void xg_td_diag(char *buf, unsigned long len);
#endif

/* ---- Test 1a: xtid reuse with interrupts off & td_critnest != 0 ---- */
static int
test_defect1_xtid_reuse(void)
{
	struct xg_xnu_thread k1 = { .tid = 1001 };
	void *dead_task = (void *)0xdeadbeef01ULL;
	int fails = 0;

	tls_cur_th = &k1;
	tls_irq_en = 1;
	g_put_count = 0;
	g_sleep_violations = 0;
	g_recycle_finishes = 0;

	struct thread *td = xg_curthread();
	lwpid_t old_tid = td->td_tid;
	td->td_lkpi_task = dead_task;
	if (test_tdfind(old_tid) != td) {
		fprintf(stderr, "  1a: initial tdfind failed\n");
		fails++;
	}

	/* XNU reuses address &k1 with a new xtid; first curthread arrives with IRQs off */
	k1.tid = 1002;
	ml_set_interrupts_enabled(0);
	struct thread *td2 = xg_curthread();
	if (td2 != td) { fprintf(stderr, "  1a: expected same shadow ptr\n"); fails++; }
	lwpid_t new_tid = td2->td_tid;
	if (new_tid == old_tid) { fprintf(stderr, "  1a: td_tid did not change\n"); fails++; }
	if (td2->td_lkpi_task == dead_task) {
		fprintf(stderr, "  1a: FAIL - current (td_lkpi_task) is still dead thread's task!\n");
		fails++;
	}
	if (g_put_count != 0) {
		fprintf(stderr, "  1a: FAIL - put_task_struct called while interrupts off!\n");
		fails++;
	}

	/* Enable IRQs but keep td_critnest != 0: must still defer */
	td2->td_critnest = 1;
	ml_set_interrupts_enabled(1);
	(void)xg_curthread();
	if (g_put_count != 0) {
		fprintf(stderr, "  1a: FAIL - put_task_struct called while td_critnest != 0!\n");
		fails++;
	}

	/* Sleepable but the proc lock is held elsewhere: curthread returns at once and stays pending */
	td2->td_critnest = 0;
	int before_fin = g_recycle_finishes;
	g_proc_busy = 1;
	if (xg_curthread() != td2 || g_recycle_finishes != before_fin || g_put_count != 0) {
		fprintf(stderr, "  1a: FAIL - recycle ran without the proc lock\n");
		fails++;
	}
	g_proc_busy = 0;

	/* Now the deferred full recycle MUST run */
	(void)xg_curthread();
	if (g_put_count != 0) {	/* freeing inside curthread can block with a wait already armed */
		fprintf(stderr, "  curthread freed a task itself\n");
		fails++;
	}
	xg_sched_td_drain_stale();
	if (g_put_count != 1 || g_put_log[0] != dead_task) {
		fprintf(stderr, "  1a: FAIL - deferred put_task_struct not called (count=%d)\n", g_put_count);
		fails++;
	}
	if (test_tdfind(old_tid) != NULL) {
		fprintf(stderr, "  1a: FAIL - old tid still in hash\n");
		fails++;
	}
	if (test_tdfind(new_tid) != td2) {
		fprintf(stderr, "  1a: FAIL - new tid %d not hashed after deferred recycle\n", new_tid);
		fails++;
	}

	/* Hot path: calling curthread again must NOT re-run recycle */
	int after_fin = g_recycle_finishes;
	(void)xg_curthread();
	if (g_recycle_finishes != after_fin || after_fin <= before_fin) {
		fprintf(stderr, "  1a: FAIL - recycle count wrong (before=%d after=%d now=%d)\n",
		    before_fin, after_fin, g_recycle_finishes);
		fails++;
	}
	if (g_sleep_violations != 0) {
		fprintf(stderr, "  1a: FAIL - sleep violations=%d\n", g_sleep_violations);
		fails++;
	}

	xg_sched_td_cleanup(td2);
	xg_td_detach_current();
	printf("[%s] test_defect1_xtid_reuse\n", fails == 0 ? "PASS" : "FAIL");
	return fails;
}

#define POOL (1 << 15)	/* XG_TD_SLOTS of xg_kern.c */

/* ---- Test 2 + Test 1b + Test 1c: a full pool, shim workers pinned, reclaimed victims & line 343 race ---- */
static struct thread *g_tq_worker_td = NULL;
static pthread_mutex_t g_tq_sync = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_tq_cv = PTHREAD_COND_INITIALIZER;
static int g_tq_ran = 0;

static void
tq_probe_fn(void *ctx __unused, int pending __unused)
{
	pthread_mutex_lock(&g_tq_sync);
	g_tq_worker_td = xg_curthread();
	g_tq_ran = 1;
	pthread_cond_broadcast(&g_tq_cv);
	pthread_mutex_unlock(&g_tq_sync);
}

static struct thread *g_co_worker_td = NULL;
static int g_co_probe_ran = 0;
static void
co_probe_fn(void *ctx __unused)
{
	pthread_mutex_lock(&g_tq_sync);
	g_co_worker_td = xg_curthread();
	g_co_probe_ran = 1;
	pthread_cond_broadcast(&g_tq_cv);
	pthread_mutex_unlock(&g_tq_sync);
}

/* Simulated interrupt handler for line 343 race test */
static struct xg_xnu_thread g_race_th;
static void
sim_race_interrupt(void)
{
	/* Interrupt runs on same thread k with IRQs off and installs a slot for k first */
	(void)xg_curthread();
}

static int
test_defect2_and_1bc_reclaim(void)
{
	int fails = 0;
	struct task t;
	struct callout co;

	/* Start real taskqueue worker and callout worker via xg_task_init() */
	xg_task_init();

	memset(&t, 0, sizeof(t));
	t.ta_func = tq_probe_fn;
	taskqueue_enqueue(taskqueue_thread, &t);

	callout_init(&co, 1);
	callout_reset_sbt_on(&co, 0, 0, co_probe_fn, NULL, 0, 0);

	pthread_mutex_lock(&g_tq_sync);
	while (!g_tq_ran || !g_co_probe_ran)
		pthread_cond_wait(&g_tq_cv, &g_tq_sync);
	pthread_mutex_unlock(&g_tq_sync);
	callout_drain(&co);
	taskqueue_drain(taskqueue_thread, &t);

	/* Both workers are now alive and sleeping (td_critnest == 0, fd_depth == 0)! */
	lwpid_t tq_tid = g_tq_worker_td->td_tid;
	lwpid_t co_tid = g_co_worker_td->td_tid;

	/* Fill all POOL slots:
	 *  - 2 user slots with fd_depth == 0 (created AFTER workers, so NEWER last_seq than workers!)
	 *  - 1 pinned shim thread
	 *  - remaining slots up to POOL filled with unpinned non-user slots (all NEWER than workers!).
	 * Because workers started first, workers have the OLDEST last_seq!
	 *  - Reclaim #1..#2 MUST prefer the 2 user slots (fd_depth == 0) despite newer last_seq (Pass 0).
	 *  - Reclaim #3..#5 hit Pass 1: on OLD code, it steals sleeping xg_tq_worker & xg_co_worker
	 *    because they have the oldest last_seq; on NEW code, they are pinned so Pass 1 skips them!
	 */
	static struct xg_xnu_thread fake_threads[POOL + 36];
	struct thread *user_tds[2];
	lwpid_t user_tids[2];
	for (int i = 0; i < 2; i++) {
		fake_threads[i].tid = 10000 + i;
		tls_cur_th = &fake_threads[i];
		xg_td_user_enter();
		user_tds[i] = xg_curthread();
		user_tids[i] = user_tds[i]->td_tid;
		user_tds[i]->td_lkpi_task = (void *)(uintptr_t)(0xbad00000ULL + i);
		xg_td_user_leave();
	}

	/* Pin an extra shim-created thread slot (like gtq_worker / PCI IOWorkLoop) */
	struct xg_xnu_thread pinned_th = { .tid = 50000 };
	tls_cur_th = &pinned_th;
	struct thread *pinned_td = xg_curthread();
#ifndef TEST_OLD_API
	xg_td_pin_current();
#endif
	lwpid_t pinned_tid = pinned_td->td_tid;

	/* Fill remaining slots up to POOL + 6 extra to force 2 Pass-0 + 4 Pass-1 reclaims */
	int next_idx = 2;
	for (; next_idx < POOL + 4; next_idx++) {
		fake_threads[next_idx].tid = 200000 + next_idx;
		tls_cur_th = &fake_threads[next_idx];
		struct thread *ntd = xg_curthread();
		ntd->td_lkpi_task = (void *)(uintptr_t)(0xcafe0000ULL + next_idx);
	}

	/* Verify Pass 0 preferred both fd_depth==0 user slots first */
	if (user_tds[0]->td_tid == user_tids[0] || user_tds[1]->td_tid == user_tids[1]) {
		fprintf(stderr, "  2: FAIL - Pass 0 did not prefer fd_depth==0 user slots!\n");
		fails++;
	}

	/* Verify Pass 1 NEVER reclaimed our sleeping taskqueue worker, callout worker, or pinned thread! */
	if (g_tq_worker_td->td_tid != tq_tid) {
		fprintf(stderr, "  2: FAIL - sleeping taskqueue worker slot was reclaimed! (tid %d -> %d)\n",
		    tq_tid, g_tq_worker_td->td_tid);
		fails++;
	}
	if (g_co_worker_td->td_tid != co_tid) {
		fprintf(stderr, "  2: FAIL - sleeping callout worker slot was reclaimed! (tid %d -> %d)\n",
		    co_tid, g_co_worker_td->td_tid);
		fails++;
	}
	if (pinned_td->td_tid != pinned_tid) {
		fprintf(stderr, "  2: FAIL - pinned shim thread slot was reclaimed!\n");
		fails++;
	}

	/* Now test Defect 1b (line 353): reclaim a victim with interrupts OFF */
	struct xg_xnu_thread atomic_new = { .tid = 900001 };
	tls_cur_th = &atomic_new;
	xg_sched_td_drain_stale();
	g_put_count = 0;
	g_sleep_violations = 0;

	ml_set_interrupts_enabled(0);
	struct thread *vtd = xg_curthread();
	lwpid_t vtid = vtd->td_tid;
	if (vtd->td_lkpi_task != NULL) {
		fprintf(stderr, "  1b: FAIL - reclaimed victim in atomic ctx kept dead td_lkpi_task %p!\n",
		    vtd->td_lkpi_task);
		fails++;
	}
	if (g_put_count != 0) {
		fprintf(stderr, "  1b: FAIL - put_task_struct called while interrupts off!\n");
		fails++;
	}
	ml_set_interrupts_enabled(1);
	(void)xg_curthread();
	if (g_put_count != 0) {	/* freeing inside curthread can block with a wait already armed */
		fprintf(stderr, "  curthread freed a task itself\n");
		fails++;
	}
	xg_sched_td_drain_stale();
	if (g_put_count != 1) {
		fprintf(stderr, "  1b: FAIL - deferred put_task_struct not called on sleepable curthread (count=%d)\n",
		    g_put_count);
		fails++;
	}
	if (test_tdfind(vtid) != vtd) {
		fprintf(stderr, "  1b: FAIL - reclaimed victim not hashed under new tid %d after deferred recycle\n",
		    vtid);
		fails++;
	}

	/* Now test Defect 1c (line 343): race with interrupt while reclaiming victim with IRQs off,
	 * pushing uncleaned victim onto free list, then popping it on the next thread. */
	g_race_th.tid = 900002;
	tls_cur_th = &g_race_th;
	g_put_count = 0;
	g_sleep_violations = 0;

	/* Arm interrupt hook on the 3rd ml_set_interrupts_enabled(0) inside xg_curthread:
	 * 1: fast lookup bk->lock, 2: xg_td_free_pop, 3: xg_td_reclaim_idle bk->lock,
	 * 4: slow-path insert bk->lock! Wait: if free list is empty, calls are:
	 * 1: lookup bk->lock
	 * 2: free_pop pool_lock
	 * 3: alloc pool_lock (allocated == POOL)
	 * 4: reclaim_idle bk->lock
	 * 5: insert bk->lock  <-- trigger interrupt right before this!
	 */
	ml_set_interrupts_enabled(0);
	tls_intr_arm = 5;
	tls_intr_fn = sim_race_interrupt;
	struct thread *rtd = xg_curthread();
	ml_set_interrupts_enabled(1);
	(void)xg_curthread(); /* complete deferred recycle for rtd if any */

	/* Now the free list MUST hold the raced victim cand! Pop it with a brand-new sleepable thread. */
	struct xg_xnu_thread popper = { .tid = 900003 };
	tls_cur_th = &popper;
	int put_before = g_put_count;
	struct thread *ptd = xg_curthread();
	if (ptd->td_lkpi_task != NULL) {
		fprintf(stderr, "  1c: FAIL - popped raced victim kept dead td_lkpi_task %p!\n",
		    ptd->td_lkpi_task);
		fails++;
	}
	if (test_tdfind(ptd->td_tid) != ptd) {
		fprintf(stderr, "  1c: FAIL - popped raced victim not hashed under its new tid %d!\n",
		    ptd->td_tid);
		fails++;
	}
	xg_sched_td_drain_stale();
	if (g_put_count <= put_before) {
		fprintf(stderr, "  1c: FAIL - popped raced victim leaked dead task_struct (puts %d -> %d)!\n",
		    put_before, g_put_count);
		fails++;
	}

	/* Verify sleeping workers STILL untouched even after all those reclaims! */
	if (g_tq_worker_td->td_tid != tq_tid || g_co_worker_td->td_tid != co_tid || pinned_td->td_tid != pinned_tid) {
		fprintf(stderr, "  2: FAIL - shim worker slot reclaimed during stress!\n");
		fails++;
	}
	if (g_sleep_violations != 0) {
		fprintf(stderr, "  1bc: FAIL - sleep violations=%d\n", g_sleep_violations);
		fails++;
	}

#ifndef TEST_OLD_API
	char diag[128];
	xg_td_diag(diag, sizeof(diag));
	unsigned live = 0, alloc = 0, recl = 0;
	if (sscanf(diag, "live %u allocated %u reclaimed %u", &live, &alloc, &recl) != 3 ||
	    alloc != POOL || live == 0 || recl == 0) {
		fprintf(stderr, "  sysctl: FAIL - unexpected xg_td_diag: '%s'\n", diag);
		fails++;
	} else {
		printf("  [INFO] debug.xegfx_td: %s\n", diag);
	}
#endif

	(void)rtd;
	printf("[%s] test_defect2_and_1bc_reclaim\n", fails == 0 ? "PASS" : "FAIL");
	return fails;
}

/* ---- Test 3: callout_stop / callout_reset in pre-c_lock window ---- */
static volatile int g_co_fired = 0;
static pthread_mutex_t g_fn_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_fn_cv = PTHREAD_COND_INITIALIZER;
static int g_fn_entered = 0;
static int g_fn_release = 0;

static void
co_count_fn(void *arg __unused)
{
	__atomic_fetch_add(&g_co_fired, 1, __ATOMIC_SEQ_CST);
}

static void
co_blocking_fn(void *arg __unused)
{
	pthread_mutex_lock(&g_fn_mtx);
	g_fn_entered = 1;
	pthread_cond_broadcast(&g_fn_cv);
	while (!g_fn_release)
		pthread_cond_wait(&g_fn_cv, &g_fn_mtx);
	pthread_mutex_unlock(&g_fn_mtx);
	__atomic_fetch_add(&g_co_fired, 1, __ATOMIC_SEQ_CST);
}

static void *
co_release_later(void *arg __unused)
{
	usleep(5000);
	pthread_mutex_lock(&g_fn_mtx);
	g_fn_release = 1;
	pthread_cond_broadcast(&g_fn_cv);
	pthread_mutex_unlock(&g_fn_mtx);
	return NULL;
}

static int
test_defect3_callout_window(void)
{
	int fails = 0;
	struct mtx lock;
	struct callout c;

	tls_cur_th = NULL;	/* the test before left the identity of a thread of its own */

	mtx_init(&lock, "co_test_lock", NULL, MTX_DEF);

	/* 3a: callout_stop while worker is between clearing CALLOUT_PENDING and taking c_lock */
	_callout_init_lock(&c, &lock.lock_object, 0);
	g_co_fired = 0;

	mtx_lock(&lock);
	pthread_mutex_lock(&g_co_hook_mtx);
	g_co_worker_at_lock = 0;
	pthread_mutex_unlock(&g_co_hook_mtx);

	callout_reset_sbt_on(&c, 0, 0, co_count_fn, NULL, 0, 0);

	/* Wait until xg_co_worker popped c (cleared CALLOUT_PENDING) and reached xg_lock_acquire */
	pthread_mutex_lock(&g_co_hook_mtx);
	while (!g_co_worker_at_lock)
		pthread_cond_wait(&g_co_hook_cv, &g_co_hook_mtx);
	pthread_mutex_unlock(&g_co_hook_mtx);

	int r1 = callout_stop(&c);
	int r2 = callout_stop(&c);
	/* stop returned 1, so the owner may free c while the worker still waits for c_lock */
	struct callout saved = c, poison;
	memset(&poison, 0x5a, sizeof(poison));
	c = poison;
	mtx_unlock(&lock);

	/* one worker: once a later callout has fired, it is done with c */
	struct callout probe;
	callout_init(&probe, 1);
	pthread_mutex_lock(&g_tq_sync);
	g_co_probe_ran = 0;
	callout_reset_sbt_on(&probe, 0, 0, co_probe_fn, NULL, 0, 0);
	while (!g_co_probe_ran)
		pthread_cond_wait(&g_tq_cv, &g_tq_sync);
	pthread_mutex_unlock(&g_tq_sync);
	callout_drain(&probe);
	if (memcmp(&c, &poison, sizeof(c)) != 0) {
		fprintf(stderr, "  3a: FAIL - worker wrote to a stopped callout\n");
		fails++;
	}
	c = saved;
	callout_drain(&c);
	if (g_co_fired != 0) {
		fprintf(stderr, "  3a: FAIL - cancelled callout still fired (%d)\n", g_co_fired);
		fails++;
	}
	if (r1 != 1) {
		fprintf(stderr, "  3a: FAIL - callout_stop returned %d instead of 1 when cancelling pre-c_lock firing!\n", r1);
		fails++;
	}
	if (r2 != 0) {
		fprintf(stderr, "  3a: FAIL - second callout_stop returned %d instead of 0!\n", r2);
		fails++;
	}

	/* 3b: callout_reset while worker is between clearing CALLOUT_PENDING and taking c_lock */
	g_co_fired = 0;
	mtx_lock(&lock);
	pthread_mutex_lock(&g_co_hook_mtx);
	g_co_worker_at_lock = 0;
	pthread_mutex_unlock(&g_co_hook_mtx);

	callout_reset_sbt_on(&c, 0, 0, co_count_fn, NULL, 0, 0);

	pthread_mutex_lock(&g_co_hook_mtx);
	while (!g_co_worker_at_lock)
		pthread_cond_wait(&g_co_hook_cv, &g_co_hook_mtx);
	pthread_mutex_unlock(&g_co_hook_mtx);

	int rr = callout_reset_sbt_on(&c, 30LL * SBT_1S, 0, co_count_fn, NULL, 0, 0);
	mtx_unlock(&lock);

	/* Give worker a moment to observe cancellation and skip the stale firing */
	usleep(20000);
	if (g_co_fired != 0) {
		fprintf(stderr, "  3b: FAIL - rescheduled callout fired stale instance (%d)\n", g_co_fired);
		fails++;
	}
	if (rr != 1) {
		fprintf(stderr, "  3b: FAIL - callout_reset returned %d instead of 1 when cancelling pre-c_lock firing!\n", rr);
		fails++;
	}
	int rs = callout_stop(&c);
	if (rs != 1) {
		fprintf(stderr, "  3b: FAIL - stopping rescheduled callout returned %d instead of 1!\n", rs);
		fails++;
	}
	callout_drain(&c);

	/* 3c: callout_stop while callback is ALREADY running must return 0 */
	callout_init(&c, 1);
	g_co_fired = 0;
	g_fn_entered = 0;
	g_fn_release = 0;
	callout_reset_sbt_on(&c, 0, 0, co_blocking_fn, NULL, 0, 0);

	pthread_mutex_lock(&g_fn_mtx);
	while (!g_fn_entered)
		pthread_cond_wait(&g_fn_cv, &g_fn_mtx);
	pthread_mutex_unlock(&g_fn_mtx);

	int r_running = callout_stop(&c);
	pthread_mutex_lock(&g_fn_mtx);
	g_fn_release = 1;
	pthread_cond_broadcast(&g_fn_cv);
	pthread_mutex_unlock(&g_fn_mtx);
	callout_drain(&c);

	if (r_running != 0 || g_co_fired != 1) {
		fprintf(stderr, "  3c: FAIL - running callout_stop returned %d (want 0), fired=%d (want 1)\n",
		    r_running, g_co_fired);
		fails++;
	}

	/* 3e: a drain with preemption off, as an irq_work function makes it from its RCU section, waits without blocking */
	pthread_t rel;
	callout_init(&c, 1);
	g_co_fired = g_fn_entered = g_fn_release = 0;
	callout_reset_sbt_on(&c, 0, 0, co_blocking_fn, NULL, 0, 0);
	pthread_mutex_lock(&g_fn_mtx);
	while (!g_fn_entered)
		pthread_cond_wait(&g_fn_cv, &g_fn_mtx);
	pthread_mutex_unlock(&g_fn_mtx);
	pthread_create(&rel, NULL, co_release_later, NULL);
	g_blocked_atomic = 0;
	xg_curthread()->td_critnest = 1;
	callout_drain(&c);
	int fired = __atomic_load_n(&g_co_fired, __ATOMIC_SEQ_CST);
	xg_curthread()->td_critnest = 0;
	pthread_join(rel, NULL);
	if (g_blocked_atomic != 0 || fired != 1) {
		fprintf(stderr, "  3e: FAIL - drain with preemption off blocked %d time(s), callback done %d (want 0, 1)\n",
		    g_blocked_atomic, fired);
		fails++;
	}

	/* 3d: race stress — every scheduled firing either runs fn once OR is cancelled (return 1), never 0 or 2 */
	_callout_init_lock(&c, &lock.lock_object, 0);
	g_co_fired = 0;
	int cancelled = 0;
	const int iters = 200;
	for (int i = 0; i < iters; i++) {
		mtx_lock(&lock);
		callout_reset_sbt_on(&c, 0, 0, co_count_fn, NULL, 0, 0);
		if ((i & 3) == 0)
			usleep(50);
		else if ((i & 3) == 1) {
			mtx_unlock(&lock);
			usleep(20);
			mtx_lock(&lock);
		}
		int r = callout_stop(&c);
		cancelled += (r == 1);
		mtx_unlock(&lock);
		callout_drain(&c);
	}
	if (g_co_fired + cancelled != iters) {
		fprintf(stderr, "  3d: FAIL - invariant violated: fired=%d + cancelled=%d != %d\n",
		    g_co_fired, cancelled, iters);
		fails++;
	}

	mtx_destroy(&lock);
	printf("[%s] test_defect3_callout_window\n", fails == 0 ? "PASS" : "FAIL");
	return fails;
}

/* every call from an app forgets an interruption an earlier one left behind, on its first entry and on later ones */
static int
test_enter_clears_intr(void)
{
	int fails = 0;

	for (int i = 0; i < 2; i++) {
		g_intr_cleared = NULL;
		xg_td_user_enter();
		if (g_intr_cleared == NULL || g_intr_cleared != xg_curthread())
			fails++;
		xg_td_user_leave();
	}
	printf("[%s] test_enter_clears_intr\n", fails == 0 ? "PASS" : "FAIL");
	return fails;
}

int
main(void)
{
	int fails = 0;
	xg_kern_init();

	fails += test_enter_clears_intr();
	fails += test_defect1_xtid_reuse();
	fails += test_defect2_and_1bc_reclaim();
	fails += test_defect3_callout_window();

	xg_task_callout_stop();
	taskqueue_free(taskqueue_thread);

	printf("\nTOTAL FAILURES: %d\n", fails);
	return fails == 0 ? 0 : 1;
}

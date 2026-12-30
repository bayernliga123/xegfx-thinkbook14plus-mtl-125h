/*
 * Host multi-thread unit test (ASan+UBSan) linking directly against production
 * shim/src/fbsd/xg_lock.c and shim/src/fbsd/xg_task.c.
 *
 * Covers Round 27 fixes:
 *   XE-2: Condvar cv_waiters lost-wakeup deadlock after interrupted cv_wait_sig
 *   XE-3: _rw_wlock_cookie / __rw_rlock spinning (never blocking) inside td_critnest != 0
 *   XE-4: Zero per-callout thread_call_t allocation, lock-cancel, reschedule-under-lock,
 *         self-rearm + callout_drain + immediate free, and multi-thread stress
 *   XE-7: xg_spin_max_kind / xg_spin_max_name copied safely into static buffers
 *
 * Run:
 *   bash tools/test_xg_lock_callout.sh
 */
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define XG_THREAD_UNINT        0
#define XG_THREAD_ABORTSAFE    2
#define XG_THREAD_AWAKENED     0
#define XG_THREAD_TIMED_OUT    1
#define XG_THREAD_INTERRUPTED  2
#define CS_DRAIN               0x0001
#define SBT_1S                 ((int64_t)1 << 32)
#define SBT_1MS                (SBT_1S / 1000)

/* Layout info exported from FreeBSD headers by test_xg_lock_callout.sh */
extern const size_t xg_test_sz_thread;
extern const size_t xg_test_sz_mtx;
extern const size_t xg_test_sz_rw;
extern const size_t xg_test_sz_cv;
extern const size_t xg_test_sz_callout;
extern int *xg_test_td_critnest(void *td);
extern int *xg_test_td_pinned(void *td);
extern uintptr_t *xg_test_mtx_lockp(void *m);
extern uintptr_t *xg_test_rw_lockp(void *rw);

/* Production symbols from xg_lock.c and xg_task.c */
extern int xg_spin_panic;
extern unsigned long long xg_spin_max_us;
extern unsigned int xg_spin_long;
extern unsigned int xg_spin_crit_over5ms;
extern char xg_spin_max_kind[32];
extern char xg_spin_max_name[48];
extern char xg_spin_max_file[32];
extern int xg_spin_max_line;
extern char xg_spin_crit_last_file[32];
extern int xg_spin_crit_last_line;
extern unsigned long xg_spin_crit_last_owner;
struct xg_spin { unsigned long long t0; unsigned int n, counted; };
extern void xg_spin_note(struct xg_spin *s, const char *kind, const char *name, const char *file, int line, unsigned long owner);
extern const size_t xg_test_sz_ww_mutex;
extern void xg_test_ww_init(void *ww);
extern void xg_test_ww_ctx_init(void *ctx);
extern void xg_test_ww_destroy(void *ww);
extern int xg_test_ww_lock(void *ww, void *ctx, int catch_sig);
extern void xg_test_ww_unlock(void *ww);
extern int xg_test_ww_contended(void *ww);
void (*xg_test_after_release)(void);
extern void xg_test_linux_ww_init(void);

extern void _mtx_init(volatile uintptr_t *c, const char *name, const char *type, int opts);
extern void __mtx_lock_flags(volatile uintptr_t *c, int opts, const char *file, int line);
extern void __mtx_unlock_flags(volatile uintptr_t *c, int opts, const char *file, int line);
extern void xg_lnxspin_lock(volatile uintptr_t *c, int opts, const char *file, int line);
extern int xg_lnxspin_trylock(volatile uintptr_t *c, int opts, const char *file, int line);
extern void xg_lnxspin_unlock(volatile uintptr_t *c, int opts, const char *file, int line);
extern void _rw_init_flags(volatile uintptr_t *c, const char *name, int opts);
extern void _rw_destroy(volatile uintptr_t *c);
extern void _rw_wlock_cookie(volatile uintptr_t *c, const char *file, int line);
extern void _rw_wunlock_cookie(volatile uintptr_t *c, const char *file, int line);
extern void __rw_rlock(volatile uintptr_t *c, const char *file, int line);
extern void _rw_runlock_cookie(volatile uintptr_t *c, const char *file, int line);
extern void cv_init(void *cvp, const char *desc);
extern void cv_destroy(void *cvp);
extern void _cv_wait(void *cvp, void *lock);
extern int _cv_wait_sig(void *cvp, void *lock);
extern int _cv_timedwait_sbt(void *cvp, void *lock, int64_t sbt, int64_t pr, int flags);
extern void cv_signal(void *cvp);
extern void cv_broadcastpri(void *cvp, int pri);

extern void xg_task_init(void);
extern void xg_task_callout_stop(void);
extern void callout_init(void *c, int mpsafe);
extern void _callout_init_lock(void *c, void *lock, int flags);
extern int callout_reset_sbt_on(void *c, int64_t sbt, int64_t prec, void (*func)(void *), void *arg, int cpu, int flags);
extern int _callout_stop_safe(void *c, int flags);

/* ---- Mock XNU scheduler / waitq / clock / thread layer ---- */
struct mock_thread {
    _Alignas(16) uint8_t fbsd_td[4096];
    pthread_cond_t cond;
    void *wait_event;
    int wait_state; /* 0 = none, 1 = asserted, 2 = resolved */
    int wait_result;
    int wait_intr;
    uint64_t wait_deadline_ns;
    int irq_enabled;
    struct mock_thread *next;
};

static pthread_mutex_t g_wq_mtx = PTHREAD_MUTEX_INITIALIZER;
static struct mock_thread *g_threads = NULL;
static pthread_key_t g_tls_key;
static pthread_once_t g_tls_once = PTHREAD_ONCE_INIT;
static atomic_int g_thread_call_allocs = 0;
static atomic_int g_xg_printf_calls = 0;

int xg_printf(const char *fmt, ...) {
    (void)fmt;
    atomic_fetch_add(&g_xg_printf_calls, 1);
    return 0;
}

static uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static void tls_destroy(void *p) {
    struct mock_thread *t = (struct mock_thread *)p;
    if (!t) return;
    pthread_mutex_lock(&g_wq_mtx);
    struct mock_thread **pp = &g_threads;
    while (*pp) {
        if (*pp == t) {
            *pp = t->next;
            break;
        }
        pp = &(*pp)->next;
    }
    pthread_mutex_unlock(&g_wq_mtx);
    pthread_cond_destroy(&t->cond);
    free(t);
}

static void tls_init(void) {
    assert(pthread_key_create(&g_tls_key, tls_destroy) == 0);
}

static struct mock_thread *self_mt(void) {
    pthread_once(&g_tls_once, tls_init);
    struct mock_thread *t = (struct mock_thread *)pthread_getspecific(g_tls_key);
    if (!t) {
        assert(xg_test_sz_thread <= sizeof(t->fbsd_td));
        t = (struct mock_thread *)calloc(1, sizeof(*t));
        assert(t != NULL);
        pthread_cond_init(&t->cond, NULL);
        t->irq_enabled = 1;
        pthread_mutex_lock(&g_wq_mtx);
        t->next = g_threads;
        g_threads = t;
        pthread_mutex_unlock(&g_wq_mtx);
        assert(pthread_setspecific(g_tls_key, t) == 0);
    }
    return t;
}

/* Symbols required by xg_lock.c and xg_task.c */
void *xg_curthread(void) { return self_mt()->fbsd_td; }

bool xg_in_atomic(void) { return *xg_test_td_critnest(xg_curthread()) != 0; }
/* xg_task.c's workers pin and retire their thread's shadow; here a shadow lives as long as its thread */
void xg_td_pin_current(void) {}
void xg_td_detach_current(void) {}
void xg_sched_td_cleanup(void *td) { (void)td; }
void *current_thread(void) { return self_mt(); }
int cpu_number(void) { return 0; }

static volatile uintptr_t *g_watch_mtx_lockp = NULL;
static atomic_int g_preempt_window_violations = 0;

void critical_enter_KBI(void) { (*xg_test_td_critnest(xg_curthread()))++; }
void critical_exit_KBI(void) {
    int *p = xg_test_td_critnest(xg_curthread());
    assert(*p > 0);
    if (*p == 1 && g_watch_mtx_lockp != NULL) {
        /* If td_critnest drops to 0 while curthread still owns the watched lnxspin,
         * XNU's lck_spin_unlock() -> kernel_preempt_check() would preempt us while
         * holding the spinlock (the 15-25 ms lnxspin stall bug). */
        uintptr_t owner = (*g_watch_mtx_lockp) & ~(uintptr_t)0xf;
        if (owner == (uintptr_t)xg_curthread())
            atomic_fetch_add(&g_preempt_window_violations, 1);
    }
    (*p)--;
}
void xg_critical_enter_td(void *td) {
    assert(td == xg_curthread());
    critical_enter_KBI();
}
void xg_critical_exit_td(void *td) {
    assert(td == xg_curthread());
    critical_exit_KBI();
}
void linux_schedule_save_interrupt_value(void *task, int value) {
    (void)task; (void)value;
}
int kdb_active = 0;
bool scheduler_stopped = false;
void *__lkpi_current(void *td) { return td; }
void spinlock_enter(void) { critical_enter_KBI(); }
void spinlock_exit(void) { critical_exit_KBI(); }

int ml_set_interrupts_enabled(int en) {
    struct mock_thread *t = self_mt();
    int old = t->irq_enabled;
    t->irq_enabled = en ? 1 : 0;
    return old;
}
int ml_get_interrupts_enabled(void) { return self_mt()->irq_enabled; }

unsigned long long mach_absolute_time(void) { return now_ns(); }
void absolutetime_to_nanoseconds(unsigned long long a, unsigned long long *r) { *r = a; }
void nanoseconds_to_absolutetime(unsigned long long n, unsigned long long *r) { *r = n; }

int64_t xg_sbinuptime(void) {
    uint64_t ns = now_ns();
    uint64_t sec = ns / 1000000000ULL;
    uint64_t rem = ns % 1000000000ULL;
    return (int64_t)((sec << 32) | ((rem << 32) / 1000000000ULL));
}

int assert_wait(void *event, int intr) {
    struct mock_thread *t = self_mt();
    pthread_mutex_lock(&g_wq_mtx);
    t->wait_event = event;
    t->wait_intr = intr;
    t->wait_deadline_ns = 0;
    t->wait_state = 1;
    pthread_mutex_unlock(&g_wq_mtx);
    return 0;
}

int assert_wait_deadline(void *event, int intr, unsigned long long dl) {
    struct mock_thread *t = self_mt();
    pthread_mutex_lock(&g_wq_mtx);
    t->wait_event = event;
    t->wait_intr = intr;
    t->wait_deadline_ns = dl;
    t->wait_state = 1;
    pthread_mutex_unlock(&g_wq_mtx);
    return 0;
}

int thread_wakeup_prim(void *event, int one_thread, int result) {
    int woken = 0;
    pthread_mutex_lock(&g_wq_mtx);
    for (struct mock_thread *w = g_threads; w != NULL; w = w->next) {
        if (w->wait_state == 1 && w->wait_event == event) {
            w->wait_state = 2;
            w->wait_result = result;
            w->wait_event = NULL;
            pthread_cond_signal(&w->cond);
            woken++;
            if (one_thread)
                break;
        }
    }
    pthread_mutex_unlock(&g_wq_mtx);
    return woken;
}

int thread_block(void *cont) {
    (void)cont;
    struct mock_thread *t = self_mt();
    /* Blocking inside a critical section or with interrupts off panics XNU! */
    assert(*xg_test_td_critnest(t->fbsd_td) == 0);
    assert(t->irq_enabled != 0);

    pthread_mutex_lock(&g_wq_mtx);
    if (t->wait_state == 0) {
        pthread_mutex_unlock(&g_wq_mtx);
        sched_yield();
        return XG_THREAD_AWAKENED;
    }
    while (t->wait_state == 1) {
        if (t->wait_deadline_ns != 0) {
            uint64_t cur = now_ns();
            if (cur >= t->wait_deadline_ns) {
                t->wait_state = 2;
                t->wait_result = XG_THREAD_TIMED_OUT;
                t->wait_event = NULL;
                break;
            }
            uint64_t diff = t->wait_deadline_ns - cur;
            struct timespec rel;
            rel.tv_sec = (time_t)(diff / 1000000000ULL);
            rel.tv_nsec = (long)(diff % 1000000000ULL);
            int rc = pthread_cond_timedwait_relative_np(&t->cond, &g_wq_mtx, &rel);
            if (rc == ETIMEDOUT && t->wait_state == 1) {
                t->wait_state = 2;
                t->wait_result = XG_THREAD_TIMED_OUT;
                t->wait_event = NULL;
            }
        } else {
            pthread_cond_wait(&t->cond, &g_wq_mtx);
        }
    }
    int r = t->wait_result;
    t->wait_state = 0;
    t->wait_event = NULL;
    pthread_mutex_unlock(&g_wq_mtx);
    return r;
}

static atomic_int g_kthread_delay_us = 0;
struct kthread_tramp {
    void (*fn)(void *, int);
    void *arg;
};
static void *kthread_entry(void *p) {
    struct kthread_tramp *tr = (struct kthread_tramp *)p;
    void (*fn)(void *, int) = tr->fn;
    void *arg = tr->arg;
    free(tr);
    if (atomic_load(&g_kthread_delay_us) != 0)
        usleep((useconds_t)atomic_load(&g_kthread_delay_us));
    (void)self_mt();
    fn(arg, 0);
    return NULL;
}

int kernel_thread_start(void (*fn)(void *, int), void *arg, void **out_th) {
    struct kthread_tramp *tr = (struct kthread_tramp *)malloc(sizeof(*tr));
    assert(tr != NULL);
    tr->fn = fn;
    tr->arg = arg;
    pthread_t pt;
    int rc = pthread_create(&pt, NULL, kthread_entry, tr);
    assert(rc == 0);
    pthread_detach(pt);
    if (out_th) *out_th = (void *)pt;
    return 0;
}
void thread_deallocate(void *th) { (void)th; }
int thread_terminate(void *th) { (void)th; pthread_exit(NULL); return 0; }

void *thread_call_allocate_with_options(void (*f)(void *, void *), void *p0, int pri, unsigned int opt) {
    (void)f; (void)p0; (void)pri; (void)opt;
    atomic_fetch_add(&g_thread_call_allocs, 1);
    fprintf(stderr, "ERROR: callout must not allocate thread_call_t!\n");
    abort();
}
int thread_call_enter1_delayed(void *c, void *p1, unsigned long long dl) { (void)c; (void)p1; (void)dl; abort(); }
int thread_call_cancel(void *c) { (void)c; abort(); }

void *xg_fbsd_malloc(size_t size, void *type, int flags) {
    (void)type;
    if (size == 0) size = 1;
    return (flags & 0x0100) ? calloc(1, size) : malloc(size);
}
void xg_fbsd_free(void *p, void *type) { (void)type; free(p); }
void malloc_init(void *d) { (void)d; }
void malloc_uninit(void *d) { (void)d; }

void xg_fbsd_panic(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "PANIC: ");
    vfprintf(stderr, fmt, ap);
    fprintf(stderr, "\n");
    va_end(ap);
    abort();
}

static int mock_waiter_count(void *event) {
    int n = 0;
    pthread_mutex_lock(&g_wq_mtx);
    for (struct mock_thread *w = g_threads; w != NULL; w = w->next)
        if (w->wait_state == 1 && w->wait_event == event)
            n++;
    pthread_mutex_unlock(&g_wq_mtx);
    return n;
}

static int mock_interrupt_one(void *event) {
    int n = 0;
    pthread_mutex_lock(&g_wq_mtx);
    for (struct mock_thread *w = g_threads; w != NULL; w = w->next) {
        if (w->wait_state == 1 && w->wait_event == event && w->wait_intr != 0) {
            w->wait_state = 2;
            w->wait_result = XG_THREAD_INTERRUPTED;
            w->wait_event = NULL;
            pthread_cond_signal(&w->cond);
            n = 1;
            break;
        }
    }
    pthread_mutex_unlock(&g_wq_mtx);
    return n;
}

/* =========================================================================
 * Test 1 (XE-2): Condvar interrupted cv_wait_sig + cv_signal + cv_wait race
 * ========================================================================= */
struct cv_race_ctx {
    _Alignas(16) uint8_t mtx[64];
    _Alignas(16) uint8_t cv[32];
    atomic_int t1_ret;
    atomic_int t3_done;
};

static void *cv_t1_sig_waiter(void *p) {
    struct cv_race_ctx *ctx = (struct cv_race_ctx *)p;
    __mtx_lock_flags(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    int r = _cv_wait_sig(ctx->cv, ctx->mtx);
    __mtx_unlock_flags(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    atomic_store(&ctx->t1_ret, r);
    return NULL;
}

static void *cv_t3_unint_waiter(void *p) {
    struct cv_race_ctx *ctx = (struct cv_race_ctx *)p;
    __mtx_lock_flags(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    _cv_wait(ctx->cv, ctx->mtx);
    __mtx_unlock_flags(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    atomic_store(&ctx->t3_done, 1);
    return NULL;
}

static void test_xe2_condvar_lost_wakeup(void) {
    assert(xg_test_sz_mtx <= 64 && xg_test_sz_cv <= 32);

    /* Repeat the exact T1(interrupt) / T2(signal) / T3(unint wait) / T4(signal) race 100 times */
    for (int iter = 0; iter < 100; iter++) {
        struct cv_race_ctx ctx;
        memset(&ctx, 0, sizeof(ctx));
        _mtx_init(xg_test_mtx_lockp(ctx.mtx), "cv_test", NULL, 0);
        cv_init(ctx.cv, "cv_test");
        atomic_store(&ctx.t1_ret, -1);
        atomic_store(&ctx.t3_done, 0);

        pthread_t pt1, pt3;
        assert(pthread_create(&pt1, NULL, cv_t1_sig_waiter, &ctx) == 0);
        while (mock_waiter_count(ctx.cv) < 1) usleep(100);

        /* T1 interrupted -> immediately T2 signals (wakes nobody), then T3 sleeps uninterruptibly */
        assert(mock_interrupt_one(ctx.cv) == 1);
        cv_signal(ctx.cv);
        assert(pthread_create(&pt3, NULL, cv_t3_unint_waiter, &ctx) == 0);
        while (mock_waiter_count(ctx.cv) < 1) usleep(100);

        /* Ensure T1 has exited _cv_wait_sig (in old code, T1 decremented T3's cv_waiters here!) */
        pthread_join(pt1, NULL);
        assert(atomic_load(&ctx.t1_ret) == EINTR);

        /* T4 signals -> MUST wake T3 (old code saw cv_waiters == 0 and hung T3 forever) */
        cv_signal(ctx.cv);
        uint64_t dl = now_ns() + 2000000000ULL;
        while (!atomic_load(&ctx.t3_done)) {
            assert(now_ns() < dl);
            usleep(100);
        }
        pthread_join(pt3, NULL);
        cv_destroy(ctx.cv);
    }
    printf("  [PASS] XE-2 condvar interrupted-waiter lost-wakeup regression (100/100)\n");
}

/* =========================================================================
 * Test 2 (XE-3 + XE-7): rwlock in critical section spins (never blocks) +
 *                       spin metadata safely copied into static buffers
 * ========================================================================= */
struct rw_crit_ctx {
    _Alignas(16) uint8_t rw[64];
    atomic_int writer_ready;
    atomic_int reader_ready;
    atomic_int acquired;
    int test_wlock;
};

static void *rw_crit_contender(void *p) {
    struct rw_crit_ctx *ctx = (struct rw_crit_ctx *)p;
    critical_enter_KBI(); /* td_critnest = 1: thread_block() would assert-fail! */
    if (ctx->test_wlock) {
        _rw_wlock_cookie(xg_test_rw_lockp(ctx->rw), __FILE__, __LINE__);
        atomic_store(&ctx->acquired, 1);
        _rw_wunlock_cookie(xg_test_rw_lockp(ctx->rw), __FILE__, __LINE__);
    } else {
        __rw_rlock(xg_test_rw_lockp(ctx->rw), __FILE__, __LINE__);
        atomic_store(&ctx->acquired, 1);
        _rw_runlock_cookie(xg_test_rw_lockp(ctx->rw), __FILE__, __LINE__);
    }
    critical_exit_KBI();
    return NULL;
}

static void test_xe3_xe7_rwlock_crit_and_spin_diag(void) {
    assert(xg_test_sz_rw <= 64);
    xg_spin_panic = 0;
    xg_spin_max_us = 0;
    xg_spin_max_kind[0] = '\0';
    xg_spin_max_name[0] = '\0';

    /* 1. Contended __rw_rlock inside critical section (td_critnest != 0) with dynamic lock name */
    char *dyn_name = strdup("r27_dyn_rwlock");
    struct rw_crit_ctx ctx;
    memset(&ctx, 0, sizeof(ctx));
    _rw_init_flags(xg_test_rw_lockp(ctx.rw), dyn_name, 0);
    ctx.test_wlock = 0;
    atomic_store(&ctx.acquired, 0);

    _rw_wlock_cookie(xg_test_rw_lockp(ctx.rw), __FILE__, __LINE__);
    pthread_t pt;
    assert(pthread_create(&pt, NULL, rw_crit_contender, &ctx) == 0);
    usleep(5000); /* hold write lock 5 ms so contender spins in critical section */
    assert(atomic_load(&ctx.acquired) == 0);
    _rw_wunlock_cookie(xg_test_rw_lockp(ctx.rw), __FILE__, __LINE__);
    pthread_join(pt, NULL);
    assert(atomic_load(&ctx.acquired) == 1);

    /* Free dyn_name immediately to prove XE-7 copied into static buffer (ASan catches dangling ptr!) */
    free(dyn_name);
    assert(xg_spin_max_us >= 1000ULL);
    assert(strcmp(xg_spin_max_kind, "rw rlock (critical section)") == 0);
    assert(strcmp(xg_spin_max_name, "r27_dyn_rwlock") == 0);

    /* 2. Contended _rw_wlock_cookie inside critical section (td_critnest != 0) */
    xg_spin_max_us = 0;
    char *dyn_name2 = strdup("r27_dyn_wlock");
    _rw_destroy(xg_test_rw_lockp(ctx.rw));
    memset(&ctx, 0, sizeof(ctx));
    _rw_init_flags(xg_test_rw_lockp(ctx.rw), dyn_name2, 0);
    ctx.test_wlock = 1;
    atomic_store(&ctx.acquired, 0);

    __rw_rlock(xg_test_rw_lockp(ctx.rw), __FILE__, __LINE__);
    assert(pthread_create(&pt, NULL, rw_crit_contender, &ctx) == 0);
    usleep(5000);
    assert(atomic_load(&ctx.acquired) == 0);
    _rw_runlock_cookie(xg_test_rw_lockp(ctx.rw), __FILE__, __LINE__);
    pthread_join(pt, NULL);
    assert(atomic_load(&ctx.acquired) == 1);
    free(dyn_name2);
    assert(xg_spin_max_us >= 1000ULL);
    assert(strcmp(xg_spin_max_kind, "rw wlock (critical section)") == 0);
    assert(strcmp(xg_spin_max_name, "r27_dyn_wlock") == 0);

    _rw_destroy(xg_test_rw_lockp(ctx.rw));
    printf("  [PASS] XE-3 rwlock critical-section spin + XE-7 static spin metadata copy (max_us=%llu, %s / %s)\n",
        xg_spin_max_us, xg_spin_max_kind, xg_spin_max_name);
}

/* =========================================================================
 * Test 3 (XE-4): Callout zero-alloc, lock-cancel, reschedule-under-lock,
 *                self-rearm + drain + free, and multi-thread stress
 * ========================================================================= */
static void co_inc_cb(void *arg) {
    atomic_fetch_add((atomic_int *)arg, 1);
}

struct self_rearm_ctx {
    _Alignas(16) uint8_t co[128];
    atomic_int fires;
    atomic_int active;
};

static void co_self_rearm_cb(void *arg) {
    struct self_rearm_ctx *s = (struct self_rearm_ctx *)arg;
    atomic_fetch_add(&s->fires, 1);
    if (atomic_load(&s->active))
        callout_reset_sbt_on(s->co, SBT_1MS, 0, co_self_rearm_cb, s, -1, 0);
}

struct stress_item {
    _Alignas(16) uint8_t co[128];
    atomic_int fired;
};

static void co_stress_cb(void *arg) {
    struct stress_item *it = (struct stress_item *)arg;
    atomic_fetch_add(&it->fired, 1);
}

static void *co_stress_worker(void *arg) {
    unsigned int seed = (unsigned int)(uintptr_t)arg + 0x12345u;
    for (int i = 0; i < 150; i++) {
        struct stress_item *it = (struct stress_item *)calloc(1, sizeof(*it));
        assert(it != NULL);
        callout_init(it->co, 1);
        int delay_ms = (int)(rand_r(&seed) % 3);
        callout_reset_sbt_on(it->co, (int64_t)delay_ms * SBT_1MS, 0, co_stress_cb, it, -1, 0);
        if ((rand_r(&seed) & 1) != 0)
            callout_reset_sbt_on(it->co, (int64_t)(rand_r(&seed) % 3) * SBT_1MS, 0, co_stress_cb, it, -1, 0);
        if ((rand_r(&seed) & 3) == 0)
            usleep((useconds_t)(rand_r(&seed) % 1500));
        _callout_stop_safe(it->co, CS_DRAIN);
        /* Immediately free under ASan: any UAF by xg_co_worker crashes instantly */
        free(it);
    }
    return NULL;
}

static void test_xe4_callouts(void) {
    assert(xg_test_sz_callout <= 128);
    xg_task_init();

    /* 1. Ephemeral init + arm + drain + free: zero thread_call_t allocations */
    for (int i = 0; i < 1000; i++) {
        uint8_t *c = (uint8_t *)malloc(xg_test_sz_callout);
        atomic_int fired = 0;
        callout_init(c, 1);
        callout_reset_sbt_on(c, 50 * SBT_1MS, 0, co_inc_cb, &fired, -1, 0);
        int was = _callout_stop_safe(c, CS_DRAIN);
        assert(was == 1 && atomic_load(&fired) == 0);
        free(c);
    }
    assert(atomic_load(&g_thread_call_allocs) == 0);

    /* 2. Lock-cancel semantics: hold c_lock past deadline, callout_stop while holding c_lock -> 0 fires */
    _Alignas(16) uint8_t mtx[64];
    _Alignas(16) uint8_t co[128];
    memset(mtx, 0, sizeof(mtx));
    _mtx_init(xg_test_mtx_lockp(mtx), "co_lock", NULL, 0);
    _callout_init_lock(co, mtx, 0);
    atomic_int fired = 0;
    __mtx_lock_flags(xg_test_mtx_lockp(mtx), 0, __FILE__, __LINE__);
    callout_reset_sbt_on(co, 1 * SBT_1MS, 0, co_inc_cb, &fired, -1, 0);
    usleep(8000); /* worker has popped co and is blocked waiting for mtx */
    _callout_stop_safe(co, 0); /* stop while holding mtx */
    __mtx_unlock_flags(xg_test_mtx_lockp(mtx), 0, __FILE__, __LINE__);
    _callout_stop_safe(co, CS_DRAIN);
    assert(atomic_load(&fired) == 0);

    /* 3. Reschedule-under-lock semantics: old firing skipped, new arg fires once */
    atomic_int fired_old = 0, fired_new = 0;
    __mtx_lock_flags(xg_test_mtx_lockp(mtx), 0, __FILE__, __LINE__);
    callout_reset_sbt_on(co, 1 * SBT_1MS, 0, co_inc_cb, &fired_old, -1, 0);
    usleep(8000); /* worker waiting on mtx for fired_old */
    callout_reset_sbt_on(co, 5 * SBT_1MS, 0, co_inc_cb, &fired_new, -1, 0);
    __mtx_unlock_flags(xg_test_mtx_lockp(mtx), 0, __FILE__, __LINE__);
    uint64_t dl = now_ns() + 2000000000ULL;
    while (atomic_load(&fired_new) == 0) {
        assert(now_ns() < dl);
        usleep(1000);
    }
    _callout_stop_safe(co, CS_DRAIN);
    assert(atomic_load(&fired_old) == 0 && atomic_load(&fired_new) == 1);

    /* 4. Self-rearming callback + callout_drain + immediate free under ASan */
    struct self_rearm_ctx *sr = (struct self_rearm_ctx *)calloc(1, sizeof(*sr));
    atomic_store(&sr->fires, 0);
    atomic_store(&sr->active, 1);
    callout_init(sr->co, 1);
    callout_reset_sbt_on(sr->co, 1 * SBT_1MS, 0, co_self_rearm_cb, sr, -1, 0);
    dl = now_ns() + 2000000000ULL;
    while (atomic_load(&sr->fires) < 5) {
        assert(now_ns() < dl);
        usleep(1000);
    }
    /* Drain while active == 1 (callback may still self-rearm during drain!) then free immediately */
    _callout_stop_safe(sr->co, CS_DRAIN);
    int after_drain = atomic_load(&sr->fires);
    assert(after_drain >= 5);
    free(sr);
    usleep(15000); /* if sr stayed queued in xg_co_q, ASan would trap UAF here! */

    /* 5. Atomic/IRQ-off context safety: arm & stop with td_critnest=1 and interrupts disabled */
    {
        uint8_t aco[128];
        atomic_int afired = 0;
        callout_init(aco, 1);
        critical_enter_KBI();
        int prev_irq = ml_set_interrupts_enabled(0);
        callout_reset_sbt_on(aco, 20 * SBT_1MS, 0, co_inc_cb, &afired, -1, 0);
        assert(ml_get_interrupts_enabled() == 0);
        int was_a = _callout_stop_safe(aco, 0);
        assert(was_a == 1 && ml_get_interrupts_enabled() == 0);
        ml_set_interrupts_enabled(prev_irq);
        critical_exit_KBI();
        _callout_stop_safe(aco, CS_DRAIN);
        assert(atomic_load(&afired) == 0);
    }

    /* 6. Multi-thread concurrent reset / stop / drain / immediate free stress */
    pthread_t workers[4];
    for (int i = 0; i < 4; i++)
        assert(pthread_create(&workers[i], NULL, co_stress_worker, (void *)(uintptr_t)i) == 0);
    for (int i = 0; i < 4; i++)
        pthread_join(workers[i], NULL);
    assert(atomic_load(&g_thread_call_allocs) == 0);

    xg_task_callout_stop();
    printf("  [PASS] XE-4 callout zero-alloc + lock-cancel + reschedule + self-rearm drain/free + 4-thread stress\n");
}

/* =========================================================================
 * Test 4 (R53): xg_lnxspin_{lock,trylock,unlock} zero preemption window,
 *               unnested sleep contention, nested critical-section spin,
 *               and 4-thread high-contention stress
 * ========================================================================= */
struct lnxspin_stress_ctx {
    _Alignas(16) uint8_t mtx[64];
    atomic_int shared_counter;
    atomic_int nested_acquired;
    atomic_int unnested_acquired;
};

static void *lnxspin_unnested_waiter(void *p) {
    struct lnxspin_stress_ctx *ctx = (struct lnxspin_stress_ctx *)p;
    assert(*xg_test_td_critnest(xg_curthread()) == 0);
    assert(*xg_test_td_pinned(xg_curthread()) == 0);
    xg_lnxspin_lock(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 1);
    assert(*xg_test_td_pinned(xg_curthread()) == 1);
    atomic_store(&ctx->unnested_acquired, 1);
    xg_lnxspin_unlock(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 0);
    assert(*xg_test_td_pinned(xg_curthread()) == 0);
    return NULL;
}

static void *lnxspin_nested_waiter(void *p) {
    struct lnxspin_stress_ctx *ctx = (struct lnxspin_stress_ctx *)p;
    critical_enter_KBI(); /* simulate outer spinlock / RCU reader */
    xg_lnxspin_lock(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 2);
    assert(*xg_test_td_pinned(xg_curthread()) == 1);
    atomic_store(&ctx->nested_acquired, 1);
    xg_lnxspin_unlock(xg_test_mtx_lockp(ctx->mtx), 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 1);
    assert(*xg_test_td_pinned(xg_curthread()) == 0);
    critical_exit_KBI();
    return NULL;
}

static void *lnxspin_stress_worker(void *p) {
    struct lnxspin_stress_ctx *ctx = (struct lnxspin_stress_ctx *)p;
    volatile uintptr_t *lp = xg_test_mtx_lockp(ctx->mtx);
    for (int i = 0; i < 15000; i++) {
        if ((i & 7) == 0) {
            if (xg_lnxspin_trylock(lp, 0, __FILE__, __LINE__)) {
                assert(*xg_test_td_critnest(xg_curthread()) >= 1);
                atomic_fetch_add(&ctx->shared_counter, 1);
                xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
            } else {
                assert(*xg_test_td_critnest(xg_curthread()) == 0);
                assert(*xg_test_td_pinned(xg_curthread()) == 0);
                xg_lnxspin_lock(lp, 0, __FILE__, __LINE__);
                assert(*xg_test_td_critnest(xg_curthread()) == 1);
                atomic_fetch_add(&ctx->shared_counter, 1);
                xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
            }
        } else {
            xg_lnxspin_lock(lp, 0, __FILE__, __LINE__);
            assert(*xg_test_td_critnest(xg_curthread()) == 1);
            atomic_fetch_add(&ctx->shared_counter, 1);
            xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
        }
        assert(*xg_test_td_critnest(xg_curthread()) == 0);
        assert(*xg_test_td_pinned(xg_curthread()) == 0);
    }
    return NULL;
}

static void test_r53_lnxspin_no_preempt_window(void) {
    struct lnxspin_stress_ctx ctx;
    memset(&ctx, 0, sizeof(ctx));
    volatile uintptr_t *lp = xg_test_mtx_lockp(ctx.mtx);
    _mtx_init(lp, "lnxspin", NULL, 0);
    atomic_store(&g_preempt_window_violations, 0);
    g_watch_mtx_lockp = lp;

    /* 1. Uncontended lock/unlock + trylock balance and zero preemption window */
    xg_lnxspin_lock(lp, 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 1);
    assert(*xg_test_td_pinned(xg_curthread()) == 1);
    xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 0);
    assert(*xg_test_td_pinned(xg_curthread()) == 0);
    assert(xg_lnxspin_trylock(lp, 0, __FILE__, __LINE__) == 1);
    assert(*xg_test_td_critnest(xg_curthread()) == 1);
    assert(*xg_test_td_pinned(xg_curthread()) == 1);
    xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
    assert(atomic_load(&g_preempt_window_violations) == 0);

    /* 2. Unnested contention sleeps cleanly (drops pin before xg_block, re-pins before owning) */
    xg_lnxspin_lock(lp, 0, __FILE__, __LINE__);
    pthread_t pt1;
    assert(pthread_create(&pt1, NULL, lnxspin_unnested_waiter, &ctx) == 0);
    usleep(3000);
    assert(atomic_load(&ctx.unnested_acquired) == 0);
    xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
    pthread_join(pt1, NULL);
    assert(atomic_load(&ctx.unnested_acquired) == 1);

    /* 3. Nested critical-section contention spins safely (never calls thread_block) */
    xg_lnxspin_lock(lp, 0, __FILE__, __LINE__);
    pthread_t pt2;
    assert(pthread_create(&pt2, NULL, lnxspin_nested_waiter, &ctx) == 0);
    usleep(3000);
    assert(atomic_load(&ctx.nested_acquired) == 0);
    xg_lnxspin_unlock(lp, 0, __FILE__, __LINE__);
    pthread_join(pt2, NULL);
    assert(atomic_load(&ctx.nested_acquired) == 1);

    /* 4. 4-thread high-contention stress with unlock-order watchdog active */
    pthread_t workers[4];
    for (int i = 0; i < 4; i++)
        assert(pthread_create(&workers[i], NULL, lnxspin_stress_worker, &ctx) == 0);
    for (int i = 0; i < 4; i++)
        pthread_join(workers[i], NULL);
    assert(atomic_load(&ctx.shared_counter) == 4 * 15000);
    assert(atomic_load(&g_preempt_window_violations) == 0);

    g_watch_mtx_lockp = NULL;
    printf("  [PASS] R53 xg_lnxspin zero-preempt-window + unnested sleep + nested spin + 4-thread stress (60000 ops, 0 violations)\n");
}

/* ---- R56: spin file:line diag, recursive xa_lock, and lock-free ww_mutex fast path ---- */
struct ww_stress_ctx {
    _Alignas(16) uint8_t ww[256];
    atomic_int in_cs;
    atomic_int ops;
};

static void *ww_stress_worker(void *p) {
    struct ww_stress_ctx *ctx = (struct ww_stress_ctx *)p;
    _Alignas(16) uint8_t acq[64];
    for (int i = 0; i < 8000; i++) {
        xg_test_ww_ctx_init(acq);
        int r = xg_test_ww_lock(ctx->ww, acq, 0);
        assert(r == 0);
        int prev = atomic_fetch_add(&ctx->in_cs, 1);
        assert(prev == 0);
        atomic_fetch_add(&ctx->ops, 1);
        prev = atomic_fetch_sub(&ctx->in_cs, 1);
        assert(prev == 1);
        xg_test_ww_unlock(ctx->ww);
    }
    return NULL;
}

struct ww_deadlock_ctx {
    _Alignas(16) uint8_t a[256];
    _Alignas(16) uint8_t b[256];
    atomic_int ready;
    atomic_int deadlocks;
    atomic_int successes;
};

static void *ww_deadlock_t1(void *p) {
    struct ww_deadlock_ctx *ctx = (struct ww_deadlock_ctx *)p;
    _Alignas(16) uint8_t acq[64];
    xg_test_ww_ctx_init(acq);
    assert(xg_test_ww_lock(ctx->a, acq, 0) == 0);
    atomic_fetch_add(&ctx->ready, 1);
    while (atomic_load(&ctx->ready) < 2)
        sched_yield();
    int r = xg_test_ww_lock(ctx->b, acq, 0);
    if (r == -EDEADLK) {
        atomic_fetch_add(&ctx->deadlocks, 1);
        xg_test_ww_unlock(ctx->a);
    } else {
        assert(r == 0);
        atomic_fetch_add(&ctx->successes, 1);
        xg_test_ww_unlock(ctx->b);
        xg_test_ww_unlock(ctx->a);
    }
    return NULL;
}

static void *ww_deadlock_t2(void *p) {
    struct ww_deadlock_ctx *ctx = (struct ww_deadlock_ctx *)p;
    _Alignas(16) uint8_t acq[64];
    xg_test_ww_ctx_init(acq);
    assert(xg_test_ww_lock(ctx->b, acq, 0) == 0);
    atomic_fetch_add(&ctx->ready, 1);
    while (atomic_load(&ctx->ready) < 2)
        sched_yield();
    int r = xg_test_ww_lock(ctx->a, acq, 0);
    if (r == -EDEADLK) {
        atomic_fetch_add(&ctx->deadlocks, 1);
        xg_test_ww_unlock(ctx->b);
    } else {
        assert(r == 0);
        atomic_fetch_add(&ctx->successes, 1);
        xg_test_ww_unlock(ctx->a);
        xg_test_ww_unlock(ctx->b);
    }
    return NULL;
}

struct ww_uaf_ctx {
    uint8_t *ww_heap;
    atomic_int handoff;
};

static void *ww_uaf_freer(void *p) {
    struct ww_uaf_ctx *ctx = (struct ww_uaf_ctx *)p;
    while (atomic_load(&ctx->handoff) == 0)
        sched_yield();
    assert(xg_test_ww_lock(ctx->ww_heap, NULL, 0) == 0);
    xg_test_ww_unlock(ctx->ww_heap);
    xg_test_ww_destroy(ctx->ww_heap);
    free(ctx->ww_heap); /* ASan immediately poisons freed memory to catch any post-unlock read */
    return NULL;
}

static uint8_t *ww_stale_a, *ww_stale_b;

/* Next owner: takes the just released lock on the fast path (no ww_mutex_global), drops it and frees the object. */
static void ww_stale_next_owner(void) {
    xg_test_after_release = NULL;
    assert(xg_test_ww_lock(ww_stale_a, NULL, 0) == 0);
    xg_test_ww_unlock(ww_stale_a);
    xg_test_ww_destroy(ww_stale_a);
    free(ww_stale_a);
}

static void *ww_stale_backoff(void *p) {
    atomic_int *held = (atomic_int *)p;
    _Alignas(16) uint8_t younger[64];
    xg_test_ww_ctx_init(younger);
    assert(xg_test_ww_lock(ww_stale_b, younger, 0) == 0);
    atomic_store(held, 1);
    while (!xg_test_ww_contended(ww_stale_b))
        sched_yield();
    /* The older owner of a waits for b: this must back off, and it leaves the waiters bit on a with nobody waiting. */
    assert(xg_test_ww_lock(ww_stale_a, younger, 0) == -EDEADLK);
    xg_test_ww_unlock(ww_stale_b);
    return NULL;
}

/* Three threads, each holds one lock and wants the next one: the old code saw only circles of two and slept for ever. */
struct ww_ring { _Alignas(16) uint8_t l[3][256]; atomic_int held, backed_off, id; };
static void *ww_ring_worker(void *p) {
    struct ww_ring *g = (struct ww_ring *)p;
    _Alignas(16) uint8_t acq[64];
    int me = atomic_fetch_add(&g->id, 1), next = (me + 1) % 3;
    xg_test_ww_ctx_init(acq);
    assert(xg_test_ww_lock(g->l[me], acq, 0) == 0);
    atomic_fetch_add(&g->held, 1);
    while (atomic_load(&g->held) < 3)
        sched_yield();
    int r = xg_test_ww_lock(g->l[next], acq, 0);
    assert(r == 0 || r == -EDEADLK);
    if (r == 0)
        xg_test_ww_unlock(g->l[next]);
    else
        atomic_fetch_add(&g->backed_off, 1);
    xg_test_ww_unlock(g->l[me]);
    return NULL;
}
static void test_ww_ring_of_three(void) {
    for (int n = 0; n < 200; n++) {
        struct ww_ring g;
        pthread_t t[3];
        memset(&g, 0, sizeof(g));
        for (int i = 0; i < 3; i++)
            xg_test_ww_init(g.l[i]);
        for (int i = 0; i < 3; i++)
            assert(pthread_create(&t[i], NULL, ww_ring_worker, &g) == 0);
        for (int i = 0; i < 3; i++)
            pthread_join(t[i], NULL);
        assert(atomic_load(&g.backed_off) >= 1 && atomic_load(&g.backed_off) <= 2);
        for (int i = 0; i < 3; i++)
            xg_test_ww_destroy(g.l[i]);
    }
    printf("  [PASS] ww_mutex: a circle of three threads ends with a back-off (200 rounds)\n");
}

static void test_ww_unlock_after_backoff(void) {
    atomic_int held = 0;
    pthread_t t;
    ww_stale_a = (uint8_t *)calloc(1, 256);
    ww_stale_b = (uint8_t *)calloc(1, 256);
    assert(ww_stale_a && ww_stale_b);
    xg_test_ww_init(ww_stale_a);
    xg_test_ww_init(ww_stale_b);
    _Alignas(16) uint8_t older[64];
    xg_test_ww_ctx_init(older);
    assert(xg_test_ww_lock(ww_stale_a, older, 0) == 0);
    assert(pthread_create(&t, NULL, ww_stale_backoff, &held) == 0);
    while (!atomic_load(&held))
        sched_yield();
    assert(xg_test_ww_lock(ww_stale_b, older, 0) == 0);
    pthread_join(t, NULL);
    assert(xg_test_ww_contended(ww_stale_a));
    xg_test_after_release = ww_stale_next_owner;
    xg_test_ww_unlock(ww_stale_a);
    assert(xg_test_after_release == NULL);
    xg_test_ww_unlock(ww_stale_b);
    xg_test_ww_destroy(ww_stale_b);
    free(ww_stale_b);
    printf("  [PASS] ww_mutex unlock with a stale waiters bit does not touch the lock after release\n");
}

static void test_r56_spin_diag_xarray_and_ww_mutex(void) {
    /* 1. Verify xg_spin_max_file/line captured basename from nested spin in test_r53 */
    assert(xg_spin_max_file[0] != '\0');
    assert(strchr(xg_spin_max_file, '/') == NULL);
    assert(strcmp(xg_spin_max_file, "test_xg_lock_callout.c") == 0);
    assert(xg_spin_max_line > 0);

    /* 2. Recursive xa_lock (MTX_RECURSE = 0x04) balance via xg_lnxspin_lock/unlock */
    _Alignas(16) uint8_t xa_mtx[256];
    memset(xa_mtx, 0, sizeof(xa_mtx));
    volatile uintptr_t *xlp = xg_test_mtx_lockp(xa_mtx);
    _mtx_init(xlp, "lkpi-xarray", NULL, 0x04 /* MTX_RECURSE */);
    xg_lnxspin_lock(xlp, 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 1);
    assert(*xg_test_td_pinned(xg_curthread()) == 1);
    xg_lnxspin_lock(xlp, 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 2);
    assert(*xg_test_td_pinned(xg_curthread()) == 2);
    xg_lnxspin_unlock(xlp, 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 1);
    assert(*xg_test_td_pinned(xg_curthread()) == 1);
    xg_lnxspin_unlock(xlp, 0, __FILE__, __LINE__);
    assert(*xg_test_td_critnest(xg_curthread()) == 0);
    assert(*xg_test_td_pinned(xg_curthread()) == 0);

    /* 3. Production linux_ww_mutex fast-path, 8-thread contention, AB-BA -EDEADLK, and unlock-then-free UAF check */
    assert(xg_test_sz_ww_mutex <= 256);
    xg_test_linux_ww_init();

    struct ww_stress_ctx sctx;
    memset(&sctx, 0, sizeof(sctx));
    xg_test_ww_init(sctx.ww);
    pthread_t workers[8];
    for (int i = 0; i < 8; i++)
        assert(pthread_create(&workers[i], NULL, ww_stress_worker, &sctx) == 0);
    for (int i = 0; i < 8; i++)
        pthread_join(workers[i], NULL);
    assert(atomic_load(&sctx.ops) == 8 * 8000);
    assert(atomic_load(&sctx.in_cs) == 0);
    xg_test_ww_destroy(sctx.ww);

    for (int iter = 0; iter < 50; iter++) {
        struct ww_deadlock_ctx dctx;
        memset(&dctx, 0, sizeof(dctx));
        xg_test_ww_init(dctx.a);
        xg_test_ww_init(dctx.b);
        pthread_t t1, t2;
        assert(pthread_create(&t1, NULL, ww_deadlock_t1, &dctx) == 0);
        assert(pthread_create(&t2, NULL, ww_deadlock_t2, &dctx) == 0);
        pthread_join(t1, NULL);
        pthread_join(t2, NULL);
        assert(atomic_load(&dctx.deadlocks) + atomic_load(&dctx.successes) == 2);
        assert(atomic_load(&dctx.deadlocks) >= 1);
        xg_test_ww_destroy(dctx.a);
        xg_test_ww_destroy(dctx.b);
    }

    for (int iter = 0; iter < 200; iter++) {
        struct ww_uaf_ctx uctx;
        uctx.ww_heap = (uint8_t *)calloc(1, 256);
        assert(uctx.ww_heap != NULL);
        atomic_store(&uctx.handoff, 0);
        xg_test_ww_init(uctx.ww_heap);
        assert(xg_test_ww_lock(uctx.ww_heap, NULL, 0) == 0);
        pthread_t ft;
        assert(pthread_create(&ft, NULL, ww_uaf_freer, &uctx) == 0);
        atomic_store(&uctx.handoff, 1);
        if ((iter & 1) == 0)
            usleep(50); /* force slow-path contended unlock on half of iterations, fast-path on other half */
        xg_test_ww_unlock(uctx.ww_heap);
        pthread_join(ft, NULL);
    }

    printf("  [PASS] R56 spin file:line (%s:%d) + recursive xa_lock + ww_mutex fast-path/8-thr/50x-EDEADLK/200x-UAF\n",
           xg_spin_max_file, xg_spin_max_line);
}

static void test_r58_crit_spin_over5ms_diag(void) {
    int *critp = xg_test_td_critnest(xg_curthread());
    unsigned int before_over5 = xg_spin_crit_over5ms;
    int before_logs = atomic_load(&g_xg_printf_calls);

    /* Simulate a >5ms critical-section spin on xg_spin_note without blocking or allocating */
    *critp = 1;
    struct xg_spin s = { 0, 0, 0 };
    xg_spin_note(&s, "mtx (critical section)", "lnxspin", "drivers/gpu/drm/i915/i915_active.c", 1056, 0xdeadbeefUL);
    usleep(6000); /* 6 ms > 5000 us threshold */
    s.n = 64; /* sample on next call */
    xg_spin_note(&s, "mtx (critical section)", "lnxspin", "drivers/gpu/drm/i915/i915_active.c", 1056, 0xdeadbeefUL);
    assert(xg_spin_crit_over5ms == before_over5 + 1);
    assert(strcmp(xg_spin_crit_last_file, "i915_active.c") == 0);
    assert(xg_spin_crit_last_line == 1056);
    assert(xg_spin_crit_last_owner == 0xdeadbeefUL);
    /* XE-3 above may have already triggered the first >5ms rate-limited log within the 5s window */
    int after_first_logs = atomic_load(&g_xg_printf_calls);
    assert(after_first_logs >= 1 && after_first_logs <= before_logs + 1);

    /* Same spin instance must NOT double-count or spam logs */
    s.n = 128;
    xg_spin_note(&s, "mtx (critical section)", "lnxspin", "drivers/gpu/drm/i915/i915_active.c", 1056, 0xdeadbeefUL);
    assert(xg_spin_crit_over5ms == before_over5 + 1);
    assert(atomic_load(&g_xg_printf_calls) == after_first_logs);

    /* A second distinct >5ms spin within 5s must count in xg_spin_crit_over5ms but be rate-limited in printf */
    struct xg_spin s2 = { 0, 0, 0 };
    xg_spin_note(&s2, "mtx (critical section)", "lnxspin", "drivers/gpu/drm/i915/i915_active.c", 1056, 0xcafebabeUL);
    usleep(6000);
    s2.n = 64;
    xg_spin_note(&s2, "mtx (critical section)", "lnxspin", "drivers/gpu/drm/i915/i915_active.c", 1056, 0xcafebabeUL);
    assert(xg_spin_crit_over5ms == before_over5 + 2);
    assert(xg_spin_crit_last_owner == 0xcafebabeUL);
    assert(atomic_load(&g_xg_printf_calls) == after_first_logs);
    *critp = 0;

    printf("  [PASS] R58 >5ms crit-spin diagnostic (%s:%d owner=%#lx count=%u total_logs=%d)\n",
           xg_spin_crit_last_file, xg_spin_crit_last_line, xg_spin_crit_last_owner,
           xg_spin_crit_over5ms - before_over5, after_first_logs);
}

/* taskqueue_free before the workers first run (driver probe unwinding) must wait for them; ASan traps a late worker */
extern void *taskqueue_create(const char *name, int mflags, void *enqueue, void *context);
extern int taskqueue_start_threads(void **tqp, int count, int pri, const char *name, ...);
extern void taskqueue_free(void *tq);
static void test_taskqueue_free_before_worker_runs(void) {
    atomic_store(&g_kthread_delay_us, 20000);
    for (int i = 0; i < 10; i++) {
        void *tq = taskqueue_create("early free", 2 /* M_WAITOK */, NULL, NULL);
        assert(tq != NULL && taskqueue_start_threads(&tq, 4, 0, "early free") == 0);
        taskqueue_free(tq);
    }
    usleep(60000);
    atomic_store(&g_kthread_delay_us, 0);
    printf("  [PASS] taskqueue_free waits for workers that have not started yet\n");
}

int main(void) {
    test_taskqueue_free_before_worker_runs();
    test_xe2_condvar_lost_wakeup();
    test_xe3_xe7_rwlock_crit_and_spin_diag();
    test_xe4_callouts();
    test_r53_lnxspin_no_preempt_window();
    test_r56_spin_diag_xarray_and_ww_mutex();
    test_ww_ring_of_three();
    test_ww_unlock_after_backoff();
    test_r58_crit_spin_over5ms_diag();
    printf("TEST_XG_LOCK_CALLOUT_PASSED: XE-2 + XE-3 + XE-4 + XE-7 + R53 + R56 + R58 all OK under ASan+UBSan\n");
    return 0;
}

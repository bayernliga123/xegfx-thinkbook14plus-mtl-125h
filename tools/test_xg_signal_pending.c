/* see test_xg_signal_pending.sh */
#include <assert.h>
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

/* XNU's numbers (kern/kern_types.h), not the shim's: THREAD_INTERRUPTIBLE is 1, and only a fatal signal ends that */
#define ABORTSAFE 2
#define TIMED_OUT 1
#define INTERRUPTED 2
#define ERESTARTSYS 512
#define FOREVER 60000L

extern void t_init(void), t_td_init(void *), t_enter(void), t_fence_signal(void *), t_wake(void *);
extern size_t t_td_size(void);
extern int *t_td_critnest(void *);
extern void *t_fence_new(void), *t_syncobj_new(void *), *t_task(void);
extern int t_fence_refs(void *), t_fence_waiters(void *), t_pending(void), t_mark(void);
extern long t_syncobj_wait(void *, int, long), t_fence_wait(void *, int, long), t_fence_wait_any(void *, int, long);
extern long t_state_loop(volatile int *, int, long);
extern unsigned t_msleep(unsigned);

/* ---- a thread and its waits, after osfmk/kern/sched_prim.c and thread_act.c ---- */
struct thr {
    _Alignas(64) uint8_t td[8192];
    pthread_cond_t cond;
    void *event;
    int waiting, result, intr;
    uint64_t deadline;
    int abort, safely;          /* TH_SFLAG_ABORT, TH_SFLAG_ABORTSAFELY */
    int irq;
    long blocks, refused;
    struct thr *next;
};
static pthread_mutex_t G = PTHREAD_MUTEX_INITIALIZER;
static struct thr *all;
static __thread struct thr *me;
static atomic_int nfail;

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
void *t_calloc(size_t n) { return calloc(1, n); }
static struct thr *self(void) {
    if (!me) {
        assert(t_td_size() <= sizeof(me->td));
        int e = posix_memalign((void **)&me, 64, sizeof(*me));
        assert(e == 0);
        memset(me, 0, sizeof(*me));
        pthread_cond_init(&me->cond, NULL);
        me->irq = 1;
        t_td_init(me->td);
        pthread_mutex_lock(&G); me->next = all; all = me; pthread_mutex_unlock(&G);
    }
    return me;
}
void *xg_curthread(void) { return self()->td; }
void *current_thread(void) { return self(); }

/* thread_mark_wait_locked(): a terminated thread never sleeps interruptibly again, a signalled one is refused once */
static int mark_wait(void *ev, int intr, uint64_t dl) {
    struct thr *t = self();
    pthread_mutex_lock(&G);
    if (intr != 0 && t->abort && (intr == ABORTSAFE || !t->safely)) {
        if (t->safely) t->abort = t->safely = 0;
        /* the old loops never leave: a refused sleep takes less than a jiffy, so even their timeout stands still */
        if (++t->refused == 2000) { printf("FAILED: a killed thread spins, 2000 refused sleeps in a row\n"); fflush(stdout); _exit(1); }
        t->waiting = 0; t->result = INTERRUPTED;
    } else {
        t->event = ev; t->intr = intr; t->deadline = dl; t->waiting = 1; t->result = -1; t->refused = 0;
    }
    pthread_mutex_unlock(&G);
    return 0;
}
int assert_wait(void *ev, int intr) { return mark_wait(ev, intr, 0); }
int assert_wait_deadline(void *ev, int intr, unsigned long long dl) { return mark_wait(ev, intr, dl); }
int thread_block(void *c) {
    struct thr *t = self();
    (void)c;
    assert(*t_td_critnest(t->td) == 0 && t->irq);
    t->blocks++;
    pthread_mutex_lock(&G);
    while (t->waiting) {
        if (t->deadline) {
            uint64_t n = now();
            if (n >= t->deadline) { t->waiting = 0; t->result = TIMED_OUT; break; }
            struct timespec r = { (time_t)((t->deadline - n) / 1000000000), (long)((t->deadline - n) % 1000000000) };
            pthread_cond_timedwait_relative_np(&t->cond, &G, &r);
        } else pthread_cond_wait(&t->cond, &G);
    }
    int r = t->result;
    pthread_mutex_unlock(&G);
    return r;
}
int thread_wakeup_prim(void *ev, int one, int result) {
    pthread_mutex_lock(&G);
    for (struct thr *t = all; t; t = t->next)
        if (t->waiting && t->event == ev) {
            t->waiting = 0; t->result = result; pthread_cond_signal(&t->cond);
            if (one) break;
        }
    pthread_mutex_unlock(&G);
    return 0;
}
/* safely 0: thread_terminate_internal(), thread_abort(); 1: thread_abort_safely(), a signal the app catches */
static void do_abort(struct thr *t, int safely) {
    pthread_mutex_lock(&G);
    int woke = t->waiting && (safely ? t->intr == ABORTSAFE : t->intr != 0);
    if (woke) { t->waiting = 0; t->result = INTERRUPTED; pthread_cond_signal(&t->cond); }
    if (!safely) { t->abort = 1; t->safely = 0; }
    else if (!woke && !t->abort) t->abort = t->safely = 1;
    pthread_mutex_unlock(&G);
}

/* ---- the rest of what the objects call ---- */
void critical_enter_KBI(void) { ++*t_td_critnest(self()->td); }
void critical_exit_KBI(void) { int n = --*t_td_critnest(self()->td); assert(n >= 0); }
void xg_critical_enter_td(void *td) { ++*t_td_critnest(td); }
void xg_critical_exit_td(void *td) { int n = --*t_td_critnest(td); assert(n >= 0); }
void spinlock_enter(void) { critical_enter_KBI(); }
void spinlock_exit(void) { critical_exit_KBI(); }
int cpu_number(void) { return 0; }
int ml_set_interrupts_enabled(int e) { int o = self()->irq; me->irq = e; return o; }
int ml_get_interrupts_enabled(void) { return self()->irq; }
unsigned long long mach_absolute_time(void) { return now(); }
void absolutetime_to_nanoseconds(unsigned long long a, unsigned long long *r) { *r = a; }
void nanoseconds_to_absolutetime(unsigned long long a, unsigned long long *r) { *r = a; }
int64_t xg_sbinuptime(void) {
    uint64_t n = now();
    return (int64_t)(((n / 1000000000) << 32) | (((n % 1000000000) << 32) / 1000000000));
}
int64_t tick_sbt = ((int64_t)1 << 32) / 1000;
unsigned long xg_jiffies(void) { return now() / 1000000; }
void getnanouptime(struct timespec *ts) { clock_gettime(CLOCK_UPTIME_RAW, ts); }
int xg_printf(const char *f, ...) { (void)f; return 0; }
void t_panic(const char *f, ...) { va_list a; va_start(a, f); vprintf(f, a); puts(""); abort(); }
void t_free(void *p, void *type) { (void)type; free(p); }
void *mallocarray(size_t n, size_t s, void *type, int fl) { (void)type; (void)fl; return calloc(n, s); }

/* ---- the checks ---- */
#define CHECK(c, ...) do { if (!(c)) { atomic_fetch_add(&nfail, 1); printf("FAIL line %d: %s: ", __LINE__, #c); printf(__VA_ARGS__); puts(""); } } while (0)
enum { SYNCOBJ, SUBMIT, FENCE, FENCE_ANY, STATE };
static const char *names[] = { "syncobj wait", "syncobj wait for submit", "dma_fence wait", "dma_fence wait any", "request / GuC wait" };
struct job {
    int what, intr;
    void *fence, *sobj, *task;
    volatile int done;
    long timeout, ret, blocks;
    uint64_t ns;
    struct thr *_Atomic t;
    atomic_int returned;
};
static void *waiter(void *v) {
    struct job *j = v;
    self(); j->task = t_task(); atomic_store(&j->t, me);
    long b = me->blocks; uint64_t t0 = now();
    switch (j->what) {
    case SYNCOBJ: j->ret = t_syncobj_wait(j->sobj, 0, j->timeout); break;
    case SUBMIT: j->ret = t_syncobj_wait(j->sobj, 1, j->timeout); break;
    case FENCE: j->ret = t_fence_wait(j->fence, j->intr, j->timeout); break;
    case FENCE_ANY: j->ret = t_fence_wait_any(j->fence, j->intr, j->timeout); break;
    case STATE: j->ret = t_state_loop(&j->done, j->intr, j->timeout); break;
    }
    j->ns = now() - t0; j->blocks = me->blocks - b;
    atomic_store(&j->returned, 1);
    return NULL;
}
static void finish(struct job *j) {
    /* only before the signal: afterwards the list's memory holds the timestamp */
    if (atomic_load(&j->returned)) CHECK(!t_fence_waiters(j->fence), "%s left a callback on the fence", names[j->what]);
    j->done = 1; t_fence_signal(j->fence); if (j->what == STATE) t_wake(j->task);
}
enum { QUIET, KILLED, SIGNALLED };
/* a GPU job of gpu_ms; the waiting thread is aborted after 30 ms */
static struct job run(int what, int intr, int how, int gpu_ms, long timeout) {
    struct job j = { .what = what, .intr = intr, .timeout = timeout };
    j.fence = t_fence_new(); j.sobj = t_syncobj_new(what == SUBMIT ? NULL : j.fence);
    int refs = t_fence_refs(j.fence);
    pthread_t p; pthread_create(&p, NULL, waiter, &j);
    while (!atomic_load(&j.t)) usleep(100);
    usleep(30000);
    if (how != QUIET) do_abort(j.t, how == SIGNALLED);
    usleep((useconds_t)(gpu_ms - 30) * 1000);
    if (what != SUBMIT) finish(&j);
    pthread_join(p, NULL);
    CHECK(t_fence_refs(j.fence) == refs, "%s: %d fence references, not %d", names[what], t_fence_refs(j.fence), refs);
    return j;
}

static void *killed_then_close(void *v) {   /* killed before it waits; the same thread then closes the driver */
    struct job *j = v;
    self(); do_abort(me, 0); atomic_store(&j->t, me);
    CHECK(t_fence_wait(j->fence, 1, FOREVER) == -ERESTARTSYS, "killed before the wait");
    t_enter();
    long b = me->blocks;
    j->ret = t_fence_wait(j->fence, 0, FOREVER); j->blocks = me->blocks - b;
    CHECK(t_syncobj_wait(j->sobj, 0, FOREVER) >= 0, "a finished fence needs no sleep");
    return NULL;
}
static void *restart(void *v) {             /* caught signal: interrupted once, the restarted call waits to the end */
    struct job *j = v;
    self(); atomic_store(&j->t, me);
    t_enter();
    j->ret = t_syncobj_wait(j->sobj, 0, FOREVER);
    CHECK(j->ret == -ERESTARTSYS && t_mark() == 0, "returned %ld, mark %d", j->ret, t_mark());
    t_enter();
    long b = me->blocks;
    j->ret = t_syncobj_wait(j->sobj, 0, FOREVER); j->blocks = me->blocks - b;
    return NULL;
}
static void *swallowed(void *v) {           /* a call that ignored its interrupted sleep must not cut the next one short */
    struct job *j = v;
    self(); atomic_store(&j->t, me);
    do_abort(me, 1);
    CHECK(t_msleep(5) != 0, "msleep_interruptible was not interrupted");
    CHECK(t_pending(), "signal_pending() after an interrupted sleep");
    t_enter();
    CHECK(!t_pending(), "still pending in the next call");
    j->ret = t_syncobj_wait(j->sobj, 0, FOREVER);
    return NULL;
}
static struct job with(void *(*fn)(void *), int signalled, int gpu_ms) {
    struct job j = { .what = SYNCOBJ };
    j.fence = t_fence_new(); j.sobj = t_syncobj_new(j.fence);
    pthread_t p; pthread_create(&p, NULL, fn, &j);
    while (!atomic_load(&j.t)) usleep(100);
    usleep(30000);
    if (signalled) do_abort(j.t, 1);
    usleep((useconds_t)gpu_ms * 1000);
    finish(&j); pthread_join(p, NULL);
    return j;
}
static void race(void) {                    /* abort and completion at the same moment */
    unsigned s = 1;
    for (int i = 0; i < 200; i++) {
        struct job j = { .what = rand_r(&s) & 2 ? FENCE : SYNCOBJ, .intr = 1, .timeout = FOREVER };
        j.fence = t_fence_new(); j.sobj = t_syncobj_new(j.fence);
        pthread_t p; pthread_create(&p, NULL, waiter, &j);
        while (!atomic_load(&j.t)) usleep(50);
        usleep(rand_r(&s) % 1000);
        int first = rand_r(&s) & 1;
        if (first) finish(&j);
        do_abort(j.t, rand_r(&s) & 1);
        if (!first) finish(&j);
        pthread_join(p, NULL);
        CHECK((j.ret > 0 || j.ret == -ERESTARTSYS) && j.blocks <= 4,
            "race %d: returned %ld after %ld sleeps", i, j.ret, j.blocks);
    }
}

int main(void) {
    struct job j;
    t_init(); self();
    for (int w = SYNCOBJ; w <= STATE; w++) {
        j = run(w, 1, KILLED, 200, w == SUBMIT ? 250 : FOREVER);
        printf("%-24s killed at 30 ms of a 200 ms job: returned %5ld after %3llu ms, %ld sleeps\n", names[w], j.ret, j.ns / 1000000, j.blocks);
        CHECK(j.ret == -ERESTARTSYS && j.ns < 120000000 && j.blocks <= 3, "%s of a killed app", names[w]);
        j = run(w, 1, SIGNALLED, 100, w == SUBMIT ? 200 : FOREVER);
        CHECK(j.ret == -ERESTARTSYS && j.blocks <= 3, "%s, caught signal: %ld", names[w], j.ret);
        if (w != SUBMIT) {
            j = run(w, 1, QUIET, 100, FOREVER);
            CHECK(j.ret > 0 && j.ns > 80000000 && j.blocks <= 3, "%s undisturbed: %ld", names[w], j.ret);
        }
        j = run(w, 1, QUIET, 150, 60);      /* a timeout keeps its length */
        CHECK(j.ret <= 0 && j.ret != -ERESTARTSYS && j.ns > 55000000 && j.ns < 145000000, "%s timeout: %ld, %llu ns", names[w], j.ret, j.ns);
    }
    for (int w = FENCE; w <= STATE; w++) {  /* waits that must finish sleep, in a killed thread too */
        j = run(w, 0, KILLED, 150, FOREVER);
        CHECK(j.ret > 0 && j.ns > 130000000 && j.blocks <= 3, "%s uninterruptible: %ld, %ld sleeps", names[w], j.ret, j.blocks);
    }
    j = with(killed_then_close, 0, 100);
    CHECK(j.ret > 0 && j.blocks <= 3, "close after a kill: %ld, %ld sleeps", j.ret, j.blocks);
    j = with(restart, 1, 100);
    CHECK(j.ret > 0 && j.blocks <= 3, "restarted wait: %ld, %ld sleeps", j.ret, j.blocks);
    j = with(swallowed, 0, 60);
    CHECK(j.ret > 0, "after a swallowed interruption: %ld", j.ret);
    CHECK(!t_pending(), "a thread nobody aborted");
    if (getenv("RACE")) race();
    printf("%s (%d failed checks)\n", nfail ? "FAILED" : "PASS", nfail);
    return nfail != 0;
}

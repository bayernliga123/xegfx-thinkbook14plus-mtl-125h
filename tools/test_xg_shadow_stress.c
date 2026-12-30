/* test_xg_shadow_stress.sh: a small XNU (threads whose addresses are reused, waits, preemption, CPUs) and the load */
#include <assert.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#define NCPU 8	/* fewer than the Mac has: a thread that owns one should really run, or all others spin on its locks */
#define ABORTSAFE 2

extern void t_init(void), t_wq_init(void), t_wq_wake(void), t_wq_wait(int, int), t_rcu(void), t_ping(void), t_sync(void), t_lookup(int);
extern void t_rcu_task(void *), t_rq_put(void *), t_rq_signal(void *, int);
extern void *t_curtd(void), *t_curtask(void), *t_task_td(void *), *t_rq_new(void), *t_rq_get(void *);
extern int t_crit(void), t_curpid(void), t_rcu_ptr(int), t_kthread(void);
extern long t_rq_wait(void *, int, int, long);
extern void xg_td_user_enter(void), xg_td_user_leave(void), xg_td_pin_current(void), xg_td_detach_current(void);
extern int xg_spin_panic;
extern void xg_td_diag(char *, unsigned long);

/* ---- threads: a thread's address goes to the next thread as soon as it has ended ---- */
struct thr { pthread_cond_t cond; void *event; int waiting, result, intr, irq, held, cpu; uint64_t deadline, tid; unsigned rnd; struct thr *next, *nfree; };
static pthread_mutex_t G = PTHREAD_MUTEX_INITIALIZER;
static struct thr *all, *freel;
static uint64_t next_tid = 1;
static __thread struct thr *me;
static atomic_int nkt, nfail, stop, ends, calls, lost;
static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static struct thr *self(void) {
    if (!me) {
        pthread_mutex_lock(&G);
        if ((me = freel) != NULL) freel = me->nfree;
        else { me = calloc(1, sizeof(*me)); pthread_cond_init(&me->cond, NULL); me->next = all; all = me; }
        me->tid = next_tid++; me->irq = 1; me->held = me->waiting = 0; me->rnd = (unsigned)me->tid * 2654435761u;
        pthread_mutex_unlock(&G);
    }
    return me;
}
static void gone(void) { struct thr *t = self(); assert(t->held == 0 && t->irq); atomic_fetch_add(&ends, 1); pthread_mutex_lock(&G); t->nfree = freel; freel = t; pthread_mutex_unlock(&G); me = NULL; }
static unsigned rnd(void) { struct thr *t = self(); t->rnd = t->rnd * 1103515245u + 12345u; return t->rnd >> 12; }
void *current_thread(void) { return self(); }
unsigned long long xg_xnu_thread_tid(void *t) { return ((struct thr *)t)->tid; }
void t_delay(int big) { unsigned r = rnd() % 64; if (r < 4) usleep(r * (big ? 200 : 10)); else if (r < 20) for (volatile int i = 0; i < (int)r * 50; i++) { } }

static int mark(void *ev, int intr, uint64_t dl) { struct thr *t = self(); pthread_mutex_lock(&G); t->event = ev; t->intr = intr; t->deadline = dl; t->waiting = 1; t->result = -1; pthread_mutex_unlock(&G); return 0; }
int assert_wait(void *ev, int intr) { return mark(ev, intr, 0); }
int assert_wait_deadline(void *ev, int intr, unsigned long long dl) { return mark(ev, intr, dl); }
int thread_block(void *c) {
    struct thr *t = self(); (void)c;
    if (t->held || !t->irq) { printf("FAIL: a thread blocks with preemption off\n"); abort(); }
    pthread_mutex_lock(&G);
    while (t->waiting) {
        uint64_t n = now(), dl = t->deadline ? t->deadline : n + 5000000000ull;
        if (n >= dl) { t->waiting = 0; t->result = 1; break; }
        struct timespec r = { (time_t)((dl - n) / 1000000000), (long)((dl - n) % 1000000000) };
        if (pthread_cond_timedwait_relative_np(&t->cond, &G, &r) != 0 && !t->deadline && t->waiting) { atomic_fetch_add(&lost, 1); printf("FAIL: no wakeup in 5 s\n"); fflush(stdout); _exit(1); }
    }
    int r = t->result;
    pthread_mutex_unlock(&G);
    return r < 0 ? 0 : r;
}
int thread_wakeup_prim(void *ev, int one, int result) {
    pthread_mutex_lock(&G);
    for (struct thr *t = all; t; t = t->next)
        if (t->waiting && t->event == ev) { t->waiting = 0; t->result = result; pthread_cond_signal(&t->cond); if (one) break; }
    pthread_mutex_unlock(&G);
    return 0;
}
/* a signal for some thread that sleeps interruptibly */
static void poke(void) {
    pthread_mutex_lock(&G);
    for (struct thr *t = all; t; t = t->next) if (t->waiting && t->intr == ABORTSAFE && rnd() % 4 == 0) { t->waiting = 0; t->result = 2; pthread_cond_signal(&t->cond); }
    pthread_mutex_unlock(&G);
}

/* preemption off = the thread owns a CPU, any free one */
static pthread_mutex_t cpus[NCPU];
struct lck { int cpu; };
void *lck_grp_alloc_init(const char *n, void *a) { (void)n; (void)a; return (void *)1; }
struct lck *lck_spin_alloc_init(void *g, void *a) { (void)g; (void)a; return calloc(1, sizeof(struct lck)); }
void lck_spin_lock(struct lck *l) { struct thr *t = self(); unsigned c = rnd() % NCPU, n = 0; while (pthread_mutex_trylock(&cpus[c % NCPU])) { c++; if (++n % NCPU == 0) usleep(5); } t->cpu = l->cpu = (int)(c % NCPU); t->held++; }
void lck_spin_unlock(struct lck *l) { struct thr *t = self(); assert(t->held > 0); int c = l->cpu; t->held--; pthread_mutex_unlock(&cpus[c]); }
int cpu_number(void) { return self()->cpu; }
unsigned real_ncpus = NCPU;
int ml_set_interrupts_enabled(int e) { struct thr *t = self(); int o = t->irq; t->irq = e; return o; }
int ml_get_interrupts_enabled(void) { return self()->irq; }
int ml_at_interrupt_context(void) { return 0; }
unsigned long long mach_absolute_time(void) { return now(); }
void absolutetime_to_nanoseconds(unsigned long long a, unsigned long long *r) { *r = a; }
void nanoseconds_to_absolutetime(unsigned long long a, unsigned long long *r) { *r = a; }
void clock_interval_to_deadline(unsigned i, unsigned s, unsigned long long *r) { *r = now() + (uint64_t)i * s; }
void IODelay(unsigned us) { usleep(us); }
void *IOMallocZero(unsigned long n) { return calloc(1, n); }
void IOFree(void *p, unsigned long n) { (void)n; free(p); }
void read_random(void *b, unsigned n) { arc4random_buf(b, n); }
int PE_parse_boot_argn(const char *s, void *p, int m) { (void)s; (void)p; (void)m; return 0; }
int PE_parse_boot_arg_str(const char *s, char *p, int m) { (void)s; (void)p; (void)m; return 0; }
void *t_malloc(size_t n, void *type, int flags) { (void)type; (void)flags; return calloc(1, n); }
void t_free(void *p, void *type) { (void)type; free(p); }
void t_panic(const char *f, ...) { va_list a; va_start(a, f); printf("FAIL: panic: "); vprintf(f, a); printf("\n"); fflush(stdout); abort(); }
int xg_printf(const char *f, ...) { (void)f; return 0; }
void *lkpi_kmalloc(size_t n, unsigned f) { (void)f; return calloc(1, n); }
void lkpi_kfree(const void *p) { free((void *)p); }
void *mallocarray(size_t n, size_t s, void *t, int f) { (void)t; (void)f; return calloc(n, s); }
void malloc_init(void *d) { (void)d; }
void malloc_uninit(void *d) { (void)d; }
void linux_dump_stack(void) { }
int lkpi_seq_printf(void *m, const char *f, ...) { (void)m; (void)f; return 0; }
void t_nap(void) { struct thr *t = self(); if (t->held || !t->irq) t_panic("a switch with preemption off"); usleep(1); }
void taskqueue_drain(void *q, void *t) { (void)q; (void)t; }
void uma_zdestroy(void *z) { (void)z; }
char sysctl___compat_linuxkpi[256];
char xg_env[512];
const char *xg_env_default = "";
int xg_bsd_sysctl_handle_int(void) { return 0; }
int xg_vsnprintf(char *b, size_t n, const char *f, va_list a) { return vsnprintf(b, n, f, a); }
int xg_snprintf(char *b, size_t n, const char *f, ...) { va_list a; va_start(a, f); int r = vsnprintf(b, n, f, a); va_end(a); return r; }
struct zone { size_t n; };
void *uma_zcreate(const char *n, size_t s, void *a, void *b, void *c, void *d, int e, unsigned f) { (void)n; (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; struct zone *z = malloc(sizeof *z); z->n = s; return z; }
void *uma_zalloc_arg(struct zone *z, void *a, int f) { (void)a; (void)f; return calloc(1, z->n); }
void uma_zfree_arg(struct zone *z, void *p, void *a) { (void)z; (void)a; free(p); }
void uma_zone_reserve(void *z, int n) { (void)z; (void)n; }
void uma_prealloc(void *z, int n) { (void)z; (void)n; }
void *xg_bsd_eventhandler_register(void *l, const char *n, void *f, void *a, int p) { (void)l; (void)n; (void)f; (void)a; (void)p; return NULL; }
struct st { void (*f)(void *, int); void *a; };
static void *start(void *v) { struct st s = *(struct st *)v; free(v); s.f(s.a, 0); return NULL; }
int kernel_thread_start(void (*f)(void *, int), void *a, void **th) { struct st *s = malloc(sizeof *s); s->f = f; s->a = a; pthread_t p; if (pthread_create(&p, NULL, start, s)) return 1; pthread_detach(p); *th = (void *)1; return 0; }
void thread_deallocate(void *t) { (void)t; }
int thread_terminate(void *t) { (void)t; gone(); pthread_exit(NULL); }
void thread_set_thread_name(void *t, const char *n) { (void)t; (void)n; }

/* the queue that runs RCU's callbacks, on a pinned worker as in the shim */
void *linux_irq_work_tq = (void *)1;
static void *tq_task[8]; static int tq_n; static pthread_mutex_t tq_m = PTHREAD_MUTEX_INITIALIZER; static pthread_cond_t tq_c = PTHREAD_COND_INITIALIZER;
int taskqueue_enqueue(void *q, void *t) { (void)q; pthread_mutex_lock(&tq_m); int i; for (i = 0; i < tq_n && tq_task[i] != t; i++) { } if (i == tq_n) { assert(tq_n < 8); tq_task[tq_n++] = t; } pthread_cond_signal(&tq_c); pthread_mutex_unlock(&tq_m); return 0; }
static void *tq_main(void *v) { (void)v; xg_td_pin_current(); for (;;) { pthread_mutex_lock(&tq_m); while (!tq_n) pthread_cond_wait(&tq_c, &tq_m); void *t = tq_task[--tq_n]; pthread_mutex_unlock(&tq_m); t_rcu_task(t); } return NULL; }

/* ---- the load ---- */
#define NSIGNALER 3
static void *sigq[256]; static int sq_h, sq_t; static pthread_mutex_t sq_m = PTHREAD_MUTEX_INITIALIZER; static pthread_cond_t sq_c = PTHREAD_COND_INITIALIZER;
static atomic_int pids[64];
static void give(void *rq) { pthread_mutex_lock(&sq_m); while (sq_t - sq_h == 256) { pthread_mutex_unlock(&sq_m); usleep(50); pthread_mutex_lock(&sq_m); } sigq[sq_t++ & 255] = rq; pthread_cond_signal(&sq_c); pthread_mutex_unlock(&sq_m); }
/* the GPU's interrupt thread: pinned, signals requests and wakes queues */
static void *signaler(void *v) { (void)v; xg_td_pin_current(); for (;;) { pthread_mutex_lock(&sq_m); while (sq_h == sq_t) pthread_cond_wait(&sq_c, &sq_m); void *rq = sigq[sq_h++ & 255]; pthread_mutex_unlock(&sq_m); t_delay(0); t_rq_signal(rq, rnd() & 1); t_rq_put(rq); if (rnd() % 8 == 0) t_wq_wake(); if (rnd() % 64 == 0) t_ping(); } return NULL; }
static void bad(const char *w) { printf("FAIL: %s\n", w); fflush(stdout); atomic_fetch_add(&nfail, 1); }
static void op(int sleeps) {
    void *td = t_curtd(), *ts = t_curtask();
    if (t_task_td(ts) != td) bad("the task belongs to another shadow");
    atomic_store(&pids[rnd() % 64], t_curpid());
    switch (rnd() % (sleeps ? 10 : 4)) {
    case 0: t_rcu(); break;
    case 1: if (!t_rcu_ptr(rnd() % 4 == 0)) bad("an RCU reader saw a freed object"); break;
    case 2: t_lookup(atomic_load(&pids[rnd() % 64])); break;
    case 3: if (rnd() % 8 == 0) t_sync(); else t_ping(); break;
    case 4: t_wq_wait(1 + (int)(rnd() % 3), rnd() & 1); break;
    default: { void *rq = t_rq_new(); give(t_rq_get(rq)); t_delay(0); t_rq_wait(rq, rnd() % 4 == 0 ? 1 + (int)(rnd() & 1) : 0, rnd() & 1, 1 + rnd() % 20); t_rq_put(rq); }
    }
    if (t_crit() || self()->held || !self()->irq) bad("a call left preemption or interrupts off");
    if (t_curtd() != td) bad("a thread's shadow was handed to another thread while it was in the driver");
    if (t_curtask() != ts) bad("a thread's task changed while it was in the driver");
    atomic_fetch_add(&calls, 1);
}
void t_kthread_body(void) { atomic_fetch_add(&nkt, 1); for (int i = 0, n = 1 + (int)(rnd() % 8); i < n; i++) op(1); atomic_fetch_sub(&nkt, 1); }
static int outside_sleeps;
static void *user(void *v) { long life = (long)v; for (long i = 0; i < life && !atomic_load(&stop); i++) { xg_td_user_enter(); if (rnd() % 16 == 0) xg_td_user_enter(), op(1), xg_td_user_leave(); op(1); xg_td_user_leave(); } gone(); return NULL; }
/* reaches the driver from another kext, without the guard of the device file, and ends without a word */
static void *outsider(void *v) { long life = (long)v; for (long i = 0; i < life && !atomic_load(&stop); i++) op(outside_sleeps); gone(); return NULL; }
/* the same, but it lives on: more of these than shadows, so that a shadow must be taken from one that is outside.
 * At most 32 at a time: a caller without the guard can lose its shadow inside the driver once all others are used after it. */
static atomic_int inside;
static void *crowd(void *v) { while (!atomic_load(&stop)) { usleep(100000 + rnd() % 600000); if (atomic_fetch_add(&inside, 1) < 32) op(0); atomic_fetch_sub(&inside, 1); } gone(); return v; }
static void *keeper(void *(*f)(void *), int life) { while (!atomic_load(&stop)) { pthread_t p; if (pthread_create(&p, NULL, f, (void *)(long)(1 + rnd() % life))) break; pthread_join(p, NULL); } gone(); return NULL; }
static void *k_user(void *v) { return keeper(user, (int)(long)v); }
static void *k_out(void *v) { return keeper(outsider, (int)(long)v); }
static void *k_kern(void *v) { (void)v; while (!atomic_load(&stop)) { if (atomic_load(&nkt) < 8 && t_kthread()) break; usleep(300); } gone(); return NULL; }

int main(int argc, char **argv) {
    int secs = argc > 1 ? atoi(argv[1]) : 10; outside_sleeps = argc > 2 ? atoi(argv[2]) : 1;
    int more = argc > 3 ? atoi(argv[3]) : 0; unsigned got = 0; const char *q;
    pthread_t p, t[32], *c = calloc((size_t)more + 1, sizeof(*c)); int n = 0; char d[128];
    for (int i = 0; i < NCPU; i++) pthread_mutex_init(&cpus[i], NULL);
    t_init(); t_wq_init(); xg_spin_panic = 0;	/* a loaded Mac can stop the owner of a lock for longer than the driver allows; the alarm ends a real hang */
    pthread_create(&p, NULL, tq_main, NULL);
    for (int i = 0; i < NSIGNALER; i++) pthread_create(&p, NULL, signaler, NULL);
    for (int i = 0; i < 12; i++) pthread_create(&t[n++], NULL, k_user, (void *)(long)(i < 6 ? 4000 : 20));
    for (int i = 0; i < 3; i++) pthread_create(&t[n++], NULL, k_out, (void *)10L);
    pthread_create(&t[n++], NULL, k_kern, NULL);
    for (int i = 0; i < more; i++) pthread_create(&c[i], NULL, crowd, NULL);
    for (int i = 0; i < secs * 100; i++) { usleep(10000); poke(); }
    atomic_store(&stop, 1);
    for (int i = 0; i < n; i++) pthread_join(t[i], NULL);
    for (int i = 0; i < more; i++) pthread_join(c[i], NULL);
    xg_td_diag(d, sizeof(d));
    if (more && (!(q = strstr(d, "reclaimed ")) || sscanf(q, "reclaimed %u", &got) != 1 || got == 0)) bad("nothing was reclaimed, so this run shows nothing");
    printf("%d calls, %d threads ended, %s\n%s\n", atomic_load(&calls), atomic_load(&ends), d, atomic_load(&nfail) ? "NOT OK" : "ALL OK");
    fflush(stdout); _exit(atomic_load(&nfail) != 0);
}

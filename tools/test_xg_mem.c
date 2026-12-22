/*
 * Host unit & concurrency stress test for shim/src/fbsd/xg_mem.c.
 * Links directly against shim/src/fbsd/xg_mem.c compiled with xg_bsdnames.h and asserts that
 * IOMalloc / IOMallocZero / IOFree are NEVER entered while xg_in_atomic() is true.
 *
 * Run:
 *   bash tools/test_xg_mem.sh
 */
#include <assert.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Declarations matching xg_bsdnames.h-renamed symbols in xg_mem.c */
struct malloc_type { void *pad[4]; const char *ks_shortdesc; };
static struct malloc_type g_mtemp = { .ks_shortdesc = "test" };
#define M_TEMP (&g_mtemp)
#define M_NOWAIT 0x0001
#define M_WAITOK 0x0002
#define M_ZERO   0x0100

extern void *xg_fbsd_malloc(size_t size, struct malloc_type *type, int flags);
extern void xg_fbsd_free(void *addr, struct malloc_type *type);
extern void *xg_fbsd_realloc(void *addr, size_t size, struct malloc_type *type, int flags);
extern size_t xg_fbsd_malloc_usable_size(const void *addr);
extern void xg_mem_diag(char *buf, unsigned long len);

static _Thread_local bool tl_atomic = false;
static _Thread_local int tl_irq_en = 1;
static atomic_long g_live_blocks = 0;
static atomic_size_t g_live_bytes = 0;

int ml_set_interrupts_enabled(int enable) {
    int prev = tl_irq_en;
    tl_irq_en = enable ? 1 : 0;
    return prev;
}

bool xg_in_atomic(void) { return tl_atomic || !tl_irq_en; }

struct io_track { size_t req_size; uint64_t guard; };
#define IO_GUARD 0x494f545241434b21ull

void *IOMalloc(unsigned long size) {
    assert(!xg_in_atomic() && "IOMalloc called while xg_in_atomic() is true!");
    struct io_track *t = malloc(sizeof(*t) + size);
    assert(t != NULL);
    t->req_size = size;
    t->guard = IO_GUARD;
    atomic_fetch_add(&g_live_blocks, 1);
    atomic_fetch_add(&g_live_bytes, size);
    return (void *)(t + 1);
}

void *IOMallocZero(unsigned long size) {
    void *p = IOMalloc(size);
    memset(p, 0, size);
    return p;
}

void IOFree(void *address, unsigned long size) {
    assert(!xg_in_atomic() && "IOFree called while xg_in_atomic() is true!");
    if (!address) return;
    struct io_track *t = ((struct io_track *)address) - 1;
    assert(t->guard == IO_GUARD && "IOFree corrupt/double-free guard");
    assert(t->req_size == size && "IOFree size mismatch");
    t->guard = 0;
    atomic_fetch_sub(&g_live_blocks, 1);
    atomic_fetch_sub(&g_live_bytes, size);
    free(t);
}

void *IOMallocContiguous(unsigned long size, unsigned long align, unsigned long long *pa) {
    (void)align;
    void *p = NULL;
    assert(!xg_in_atomic());
    assert(posix_memalign(&p, 4096, size) == 0);
    if (pa) *pa = 0x100000;
    atomic_fetch_add(&g_live_blocks, 1);
    return p;
}

void IOFreeContiguous(void *address, unsigned long size) {
    (void)size;
    assert(!xg_in_atomic());
    atomic_fetch_sub(&g_live_blocks, 1);
    free(address);
}

struct xg_spin { unsigned long long t0; unsigned int n, counted; };
void xg_spin_note(struct xg_spin *s, const char *k, const char *n, const char *f, int l, unsigned long o) {
    (void)s; (void)k; (void)n; (void)f; (void)l; (void)o;
}

void xg_fbsd_panic(const char *fmt, ...) {
    fprintf(stderr, "PANIC: %s\n", fmt);
    abort();
}

int xg_printf(const char *fmt, ...) { (void)fmt; return 0; }
int xg_snprintf(char *str, size_t sz, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(str, sz, fmt, ap);
    va_end(ap);
    return n;
}
void explicit_bzero(void *b, size_t len) { memset(b, 0, len); }

/* Async thread_call worker simulating XNU kernel thread_call */
struct fake_call {
    void (*fn)(void *, void *);
    void *p0;
    pthread_mutex_t mu;
    pthread_cond_t cv;
    bool armed, stop;
    pthread_t th;
};
static struct fake_call *g_call;

static void *call_loop(void *arg) {
    struct fake_call *c = arg;
    tl_atomic = false;
    pthread_mutex_lock(&c->mu);
    while (!c->stop) {
        while (!c->armed && !c->stop)
            pthread_cond_wait(&c->cv, &c->mu);
        if (c->stop) break;
        c->armed = false;
        pthread_mutex_unlock(&c->mu);
        c->fn(c->p0, NULL);
        pthread_mutex_lock(&c->mu);
    }
    pthread_mutex_unlock(&c->mu);
    return NULL;
}

void *thread_call_allocate_with_options(void (*func)(void *, void *), void *param0, int pri, unsigned int opt) {
    (void)pri; (void)opt;
    struct fake_call *c = calloc(1, sizeof(*c));
    c->fn = func; c->p0 = param0;
    pthread_mutex_init(&c->mu, NULL);
    pthread_cond_init(&c->cv, NULL);
    pthread_create(&c->th, NULL, call_loop, c);
    g_call = c;
    return c;
}

int thread_call_enter1_delayed(void *call, void *param1, unsigned long long deadline) {
    (void)param1; (void)deadline;
    struct fake_call *c = call;
    pthread_mutex_lock(&c->mu);
    c->armed = true;
    pthread_cond_signal(&c->cv);
    pthread_mutex_unlock(&c->mu);
    return 0;
}

static void *stress_worker(void *arg) {
    int id = (int)(intptr_t)arg;
    static const size_t sizes[16] = {
        0, 32, 48, 96, 200, 400, 900, 1800,
        3500, 7000, 12000, 16368, 24000, 48000, 65520, 90000
    };
    for (int i = 0; i < 25000; i++) {
        size_t sz = sizes[(i + id) & 15];
        bool enter_atomic = ((i + id) % 3) != 0;
        tl_atomic = enter_atomic;
        int fl = ((i & 1) ? M_NOWAIT : M_WAITOK) | M_ZERO;
        void *p = xg_fbsd_malloc(sz, M_TEMP, fl);
        if (p) {
            if (sz > 0) {
                assert(((unsigned char *)p)[0] == 0);
                assert(((unsigned char *)p)[sz - 1] == 0);
                ((unsigned char *)p)[0] = 0x5A;
                ((unsigned char *)p)[sz - 1] = 0xA5;
            }
            /* Toggle context across free to exercise both pool return and xg_dfree */
            tl_atomic = ((i & 2) != 0);
            xg_fbsd_free(p, M_TEMP);
        } else {
            /* Must only fail in atomic context (oversize > 65520 or transient depletion) */
            assert(enter_atomic);
        }
        tl_atomic = false;
    }
    return NULL;
}

static void wait_for_blocks(long target, int max_tries) {
    for (int tries = 0; tries < max_tries && atomic_load(&g_live_blocks) != target; tries++)
        usleep(5000);
}

int main(void) {
    enum { EXPECTED_POOL_BLOCKS = 4096 * 6 + 8192 * 2 + 256 + 128 + 64 }; /* 41408 */

    /* 1. Bootstrap reserve pool in sleepable context */
    tl_atomic = false;
    void *boot = xg_fbsd_malloc(64, M_TEMP, M_WAITOK | M_ZERO);
    assert(boot != NULL);
    xg_fbsd_free(boot, M_TEMP);
    assert(atomic_load(&g_live_blocks) == EXPECTED_POOL_BLOCKS);

    /* 2. Exact boundary checks in atomic context across all 11 classes (64B .. 65536B) and >64KB oversize */
    static const size_t ok_sizes[] = {
        0, 1, 48, 49, 112, 113, 240, 241, 496, 497,
        1008, 1009, 2032, 2033, 4080, 4081, 8176, 8177,
        16368, 16369, 32752, 32753, 65520
    };
    tl_atomic = true;
    for (size_t i = 0; i < sizeof(ok_sizes) / sizeof(ok_sizes[0]); i++) {
        size_t sz = ok_sizes[i];
        void *p = xg_fbsd_malloc(sz, M_TEMP, M_NOWAIT | M_ZERO);
        assert(p != NULL && "Sizes <= 65520 (+16B hdr = 64KiB) must succeed from reserve in atomic context");
        assert(xg_fbsd_malloc_usable_size(p) == sz);
        if (sz > 0) {
            assert(((unsigned char *)p)[0] == 0);
            assert(((unsigned char *)p)[sz - 1] == 0);
            memset(p, 0x5A, sz);
        }
        xg_fbsd_free(p, M_TEMP);
    }

    /* Oversize (> 65520 payload => total > 65536) MUST return NULL in atomic context without calling IOMalloc */
    void *oversize1 = xg_fbsd_malloc(65521, M_TEMP, M_NOWAIT);
    assert(oversize1 == NULL && "65521B (+16B hdr > 64KiB) in atomic context must return NULL");
    void *oversize2 = xg_fbsd_malloc(131072, M_TEMP, M_WAITOK);
    assert(oversize2 == NULL && "128KiB M_WAITOK in atomic context must return NULL");
    tl_atomic = false;

    /* Non-atomic oversize M_NOWAIT falls back cleanly to IOMalloc */
    void *big_ok = xg_fbsd_malloc(131072, M_TEMP, M_NOWAIT | M_ZERO);
    assert(big_ok != NULL);
    assert(((unsigned char *)big_ok)[131071] == 0);
    xg_fbsd_free(big_ok, M_TEMP);

    /* 3. Proactive watermark refill test on 16KiB class (cap=256, low=192) */
    enum { N_WM = 80 };
    void *wm_ptrs[N_WM];
    tl_atomic = true;
    for (int i = 0; i < N_WM; i++) {
        wm_ptrs[i] = xg_fbsd_malloc(12000, M_TEMP, M_NOWAIT | M_ZERO);
        assert(wm_ptrs[i] != NULL);
    }
    tl_atomic = false;
    /* Async refill should top class 8 back up by N_WM blocks while wm_ptrs remain live */
    wait_for_blocks(EXPECTED_POOL_BLOCKS + N_WM, 200);
    assert(atomic_load(&g_live_blocks) == EXPECTED_POOL_BLOCKS + N_WM &&
           "Proactive watermark refill must replenish 16KiB bucket before exhaustion");
    /* Freeing them in atomic context overflows full bucket -> xg_dfree -> drained asynchronously */
    tl_atomic = true;
    for (int i = 0; i < N_WM; i++)
        xg_fbsd_free(wm_ptrs[i], M_TEMP);
    tl_atomic = false;
    wait_for_blocks(EXPECTED_POOL_BLOCKS, 200);
    assert(atomic_load(&g_live_blocks) == EXPECTED_POOL_BLOCKS);

    /* 4. Atomic spill-up test: exhaust 16KiB class (256 items) under atomic burst without waiting for refill,
     *    verify extra atomic allocs spill cleanly into 32KiB/64KiB classes and free back cleanly */
    enum { N_SPILL = 270 };
    void *spill_ptrs[N_SPILL];
    tl_atomic = true;
    for (int i = 0; i < N_SPILL; i++) {
        spill_ptrs[i] = xg_fbsd_malloc(12000, M_TEMP, M_NOWAIT | M_ZERO);
        assert(spill_ptrs[i] != NULL && "Atomic burst past 16KiB cap should spill to 32KiB/64KiB");
        assert(((unsigned char *)spill_ptrs[i])[0] == 0);
        assert(((unsigned char *)spill_ptrs[i])[11999] == 0);
    }
    for (int i = 0; i < N_SPILL; i++)
        xg_fbsd_free(spill_ptrs[i], M_TEMP);
    tl_atomic = false;
    wait_for_blocks(EXPECTED_POOL_BLOCKS, 200);
    assert(atomic_load(&g_live_blocks) == EXPECTED_POOL_BLOCKS);

    /* 5. Pool overflow -> deferred IOFree (xg_dfree) -> worker drain on expanded 128B/256B classes */
    enum { N_OVER = 9000 };
    void **ptrs = calloc(N_OVER, sizeof(void *));
    for (int i = 0; i < N_OVER; i++) {
        ptrs[i] = xg_fbsd_malloc(200, M_TEMP, M_WAITOK);
        assert(ptrs[i] != NULL);
    }
    long before_free = atomic_load(&g_live_blocks);
    tl_atomic = true;
    for (int i = 0; i < N_OVER; i++)
        xg_fbsd_free(ptrs[i], M_TEMP);
    tl_atomic = false;
    free(ptrs);

    wait_for_blocks(EXPECTED_POOL_BLOCKS, 200);
    assert(atomic_load(&g_live_blocks) < before_free && "xg_dfree_drain freed overflow blocks asynchronously");
    assert(atomic_load(&g_live_blocks) == EXPECTED_POOL_BLOCKS);

    /* 6. 8-thread concurrent storm across all 11 size classes + oversize */
    pthread_t th[8];
    for (int i = 0; i < 8; i++)
        pthread_create(&th[i], NULL, stress_worker, (void *)(intptr_t)i);
    for (int i = 0; i < 8; i++)
        pthread_join(th[i], NULL);

    /* Final drain trigger */
    if (g_call) {
        thread_call_enter1_delayed(g_call, NULL, 0);
        wait_for_blocks(EXPECTED_POOL_BLOCKS, 200);
        pthread_mutex_lock(&g_call->mu);
        g_call->stop = true;
        pthread_cond_signal(&g_call->cv);
        pthread_mutex_unlock(&g_call->mu);
        pthread_join(g_call->th, NULL);
        free(g_call);
    }

    char diag[256];
    xg_mem_diag(diag, sizeof(diag));
    assert(strstr(diag, "16384:256") != NULL);
    assert(strstr(diag, "32768:128") != NULL);
    assert(strstr(diag, "65536:64") != NULL);
    assert(strstr(diag, "oversize ") != NULL);

    printf("TEST_XG_MEM_PASSED: 200,000 multithreaded ops + 11 classes (64B..64KiB) + watermark + spill + oversize + xg_dfree OK\n");
    printf("  diag: %s\n", diag);
    printf("  live pool blocks=%ld (expected %d), live bytes=%zu\n",
           atomic_load(&g_live_blocks), EXPECTED_POOL_BLOCKS, atomic_load(&g_live_bytes));
    assert(atomic_load(&g_live_blocks) == EXPECTED_POOL_BLOCKS);
    return 0;
}

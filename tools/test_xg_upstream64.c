/* see test_xg_upstream64.sh; the fake XNU comes from test_xg_signal_pending.c */
#define main sp_main
#include "test_xg_signal_pending.c"
#undef main
extern int u_find_fence(void *, unsigned long long, void *, void **), u_refs(void *), u_array(void *, unsigned, int);
extern void *u_resv(void *, void *); extern long u_resv_wait(void *, long);
extern unsigned long u_max_alloc; extern int u_allocs, u_frees;
static void *alloc(size_t n) { u_allocs++; if (n > u_max_alloc) u_max_alloc = n; return n > (64ul << 20) ? NULL : calloc(1, n); }
void *lkpi_kmalloc(size_t n, unsigned f) { (void)f; return alloc(n); }
void *lkpi_kvmalloc(size_t n, unsigned f) { (void)f; return alloc(n); }
void lkpi_kfree(const void *p) { if (p) u_frees++; free((void *)(uintptr_t)p); }
void lkpi_kvfree(const void *p) { lkpi_kfree(p); }
int linux_copyin(const void *u, void *k, size_t n) { memcpy(k, u, n); return 0; }

int kdb_active;
size_t t_malloc_size(size_t n) { return n; }	/* FreeBSD: the size malloc(n) really gives */
static struct { void *a, *b, *r; long ret, blocks; uint64_t ns; long timeout; } W;
static void *resv_waiter(void *v) {
    (void)v; self(); long b = me->blocks; uint64_t t = now();
    W.ret = u_resv_wait(W.r, W.timeout); W.ns = now() - t; W.blocks = me->blocks - b;
    return NULL;
}
static void resv(long timeout) { W.timeout = timeout; pthread_t p; pthread_create(&p, NULL, resv_waiter, NULL); pthread_join(p, NULL); }

int main(void) {
    void *out;
    t_init(); self();
    /* find_fence: a wrong flag, a finished lookup, a kill at the moment of the submit */
    void *f = t_fence_new(), *s = t_syncobj_new(f), *e = t_syncobj_new(NULL), *late = t_fence_new();
    CHECK(u_find_fence(s, 1u << 5, NULL, &out) == -22 && u_refs(s) == 1, "wrong flag: %d syncobj references", u_refs(s));
    CHECK(u_find_fence(s, 0, NULL, &out) == 0 && out == f && u_refs(s) == 1 && t_fence_refs(f) == 3, "lookup, %d references", t_fence_refs(f));
    int r = u_find_fence(e, 2, late, &out);
    CHECK(r == -ERESTARTSYS && u_refs(e) == 1, "%d", r);
    CHECK(t_fence_refs(late) == 2 && !out, "interrupted: %d fence references instead of 2, out %p", t_fence_refs(late), out);
    /* handle arrays */
    for (unsigned n = 1; n <= 64; n += 7) for (int k = 0; k < 2; k++) {
        CHECK(u_array(s, n, k) == 0 && u_refs(s) == 1, "%u handles", n);
    }
    CHECK(u_allocs == u_frees && u_allocs > 0, "%d allocations, %d frees", u_allocs, u_frees);
    u_max_alloc = 0;
    r = u_array(s, 0xffffffffu, 1);
    CHECK(r == -22 && u_max_alloc == 0, "4G handles: %d, asked for %lu bytes", r, u_max_alloc);
    /* reservation: a poll does not sleep, the time limit covers all fences together */
    W.a = t_fence_new(); W.b = t_fence_new(); W.r = u_resv(W.a, W.b);
    CHECK(W.r != NULL, "reservation");
    resv(0); CHECK(W.ret == 0 && W.blocks == 0, "poll: %ld after %ld sleeps", W.ret, W.blocks);
    resv(60); CHECK(W.ret == 0 && W.ns > 55000000 && W.ns < 145000000, "60 ms: %ld, %llu ns", W.ret, W.ns);
    t_fence_signal(W.a);
    resv(0); CHECK(W.ret == 0 && W.blocks == 0, "poll, one of two done: %ld after %ld sleeps", W.ret, W.blocks);
    t_fence_signal(W.b);
    resv(0); CHECK(W.ret == 1, "poll, all done: %ld", W.ret);
    resv(60); CHECK(W.ret == 60, "all done: %ld", W.ret);
    printf("%s syncobj, reservation (%d failed checks)\n", nfail ? "FAILED" : "PASS", nfail);
    return nfail != 0;
}

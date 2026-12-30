/*
 * Host unit test (ASan+UBSan) for XeGfx Round 16 wired GEM ceiling and
 * bounded vm_page_grab_valid / linux_shmem_read_mapping_page_gfp behavior.
 * Links directly against production shim/src/fbsd/xg_vm.c and
 * xkpi/src/lkpi/linux_shmemfs.c.
 *
 * Run:
 *   bash tools/test_xg_vm_cap.sh
 */
#include <assert.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* FreeBSD VM / LinuxKPI constants matching headers */
#define OBJT_SWAP        1
#define VM_PROT_READ     0x01
#define VM_PROT_WRITE    0x02
#define VM_PAGER_OK      0
#define VM_PAGER_FAIL    2
#define VM_ALLOC_NORMAL  0x0000
#define VM_ALLOC_WAITOK  0x0008
#define VM_ALLOC_WIRED   0x0020
#define VM_ALLOC_ZERO    0x0040
#define VM_ALLOC_NOBUSY  0x0200
#define VM_MEMATTR_DEFAULT          0x06
#define VM_MEMATTR_WRITE_COMBINING  0x01
#define XG_VM_CACHE_DEFAULT 0
#define XG_VM_CACHE_WC      2
#define ENOMEM           12
#define EINVAL           22
#define PAGE_SIZE        4096ULL
#define PAGE_MASK        4095ULL

/* Production symbols from xg_vm.c and linux_shmemfs.c */
extern long physmem;
extern long xg_vm_override_max_pages;
extern void xg_vm_init(void);
extern long xg_vm_max_obj_pages(void);
extern void xg_vm_get_stats(uint64_t *out_used_bytes, uint64_t *out_cap_bytes, uint64_t *out_mag_bytes);
extern void xg_vm_get_userptr_diag(unsigned long long *out_holds, unsigned long long *out_overlaps);
extern unsigned int xg_vm_mag_count(void);
extern void xg_vm_mag_drain(void);
extern unsigned int vm_free_count(void);
extern void *vm_pager_allocate(unsigned char type, void *handle, uint64_t size,
    unsigned char prot, uint64_t off, void *cred);
extern void vm_object_deallocate(void *obj);
extern void vm_object_page_remove(void *obj, uint64_t start, uint64_t end, int options);
extern int vm_page_grab_valid(void **mp, void *obj, uint64_t pindex, int allocflags);
extern void *vm_page_alloc_noobj(int req);
extern void *vm_page_alloc_noobj_contig(int req, unsigned long npages, uint64_t low,
    uint64_t high, unsigned long alignment, uint64_t boundary, unsigned char memattr);
extern int vm_page_reclaim_contig(int req, unsigned long npages, uint64_t low,
    uint64_t high, unsigned long alignment, uint64_t boundary);
extern void vm_wait(void *obj);
extern void xg_bsd_vm_page_free(void *m);
extern void xg_bsd_vm_page_unwire(void *m, uint8_t queue);
extern bool vm_page_unwire_noq(void *m);
extern void *xg_bsd_kmem_alloc_contig(size_t size, int flags, uint64_t low, uint64_t high,
    unsigned long alignment, uint64_t boundary, unsigned char memattr);
extern void xg_bsd_kmem_free(void *addr, size_t size);
extern void *xg_vm_phys_to_kva(uint64_t pa);
extern uint64_t xg_vm_kva_to_phys(uintptr_t va);
extern int xg_vm_virt_in_dmap(uintptr_t va);
extern void *PHYS_TO_VM_PAGE(uint64_t pa);
extern int vm_fault_quick_hold_pages(void *map, uintptr_t addr, size_t len, uint8_t prot, void **ma, int max_count);
#define vm_page_free xg_bsd_vm_page_free
#define vm_page_unwire xg_bsd_vm_page_unwire
#define kmem_alloc_contig xg_bsd_kmem_alloc_contig
#define kmem_free xg_bsd_kmem_free
extern void *linux_shmem_read_mapping_page_gfp(void *obj, int pindex, unsigned int gfp);

/* ---- Minimal FreeBSD/XNU stubs required by xg_vm.c + linux_shmemfs.c ---- */
static uint64_t g_fake_thread[16];
int xg_bsd_hz = 1000;
int64_t tick_sbt = 1;

void *xg_curthread(void) { return (void *)g_fake_thread; }
bool xg_in_atomic(void) { return false; }

void xg_fbsd_panic(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "PANIC: ");
    vfprintf(stderr, fmt, ap);
    fprintf(stderr, "\n");
    va_end(ap);
    abort();
}

void xg_unimpl(const char *name) {
    fprintf(stderr, "UNIMPL: %s\n", name);
    abort();
}

int xg_printf(const char *fmt, ...) { (void)fmt; return 0; }
int xg_snprintf(char *b, size_t n, const char *fmt, ...) { va_list ap; int r; va_start(ap, fmt); r = vsnprintf(b, n, fmt, ap); va_end(ap); return r; }

void *xg_fbsd_malloc(size_t size, void *type, int flags) {
    (void)type;
    if (size == 0) size = 1;
    void *p = (flags & 0x0100) ? calloc(1, size) : malloc(size);
    return p;
}

void xg_fbsd_free(void *addr, void *type) {
    (void)type;
    free(addr);
}

void malloc_init(void *arg) { (void)arg; }
void malloc_uninit(void *arg) { (void)arg; }
void *contigmalloc(unsigned long size, void *type, int flags, uint64_t low,
    uint64_t high, unsigned long align, uint64_t boundary) {
    (void)type; (void)low; (void)high; (void)align; (void)boundary;
    return xg_fbsd_malloc(size, NULL, flags);
}
void contigfree(void *addr, unsigned long size, void *type) {
    (void)size; (void)type;
    free(addr);
}
void *lkpi_kmalloc(size_t size, unsigned int flags) {
    return (flags & 0x100) ? calloc(1, size ? size : 1) : malloc(size ? size : 1);
}
void lkpi_kfree(const void *p) { free((void *)p); }
void linux_free_pages(void *page, unsigned int order) { (void)page; (void)order; }
void sglist_free(void *sg) { free(sg); }
int copyin(const void *u, void *k, size_t len) { memcpy(k, u, len); return 0; }
int copyout(const void *k, void *u, size_t len) { memcpy(u, k, len); return 0; }

void _mtx_init(void *c, const char *n, const char *t, int o) { (void)c; (void)n; (void)t; (void)o; }
void __mtx_lock_flags(volatile uintptr_t *c, int o, const char *f, int l) {
    (void)o; (void)f; (void)l; *c = (uintptr_t)xg_curthread();
}
void __mtx_unlock_flags(volatile uintptr_t *c, int o, const char *f, int l) {
    (void)o; (void)f; (void)l; *c = 0;
}
void _rw_init_flags(void *c, const char *n, int o) { (void)c; (void)n; (void)o; }
void _rw_destroy(void *c) { (void)c; }
void _rw_wlock_cookie(volatile uintptr_t *c, const char *f, int l) {
    (void)f; (void)l; *c = (uintptr_t)xg_curthread();
}
void _rw_wunlock_cookie(volatile uintptr_t *c, const char *f, int l) {
    (void)f; (void)l; *c = 1; /* RW_UNLOCKED */
}
void sx_init_flags(void *c, const char *n, int o) { (void)c; (void)n; (void)o; }
void _sx_slock(void *c, const char *f, int l) { (void)c; (void)f; (void)l; }
void _sx_sunlock(void *c, const char *f, int l) { (void)c; (void)f; (void)l; }
void _sx_xlock(void *c, const char *f, int l) { (void)c; (void)f; (void)l; }
void _sx_xunlock(void *c, const char *f, int l) { (void)c; (void)f; (void)l; }
void sleepq_lock(const void *w) { (void)w; }
void sleepq_release(const void *w) { (void)w; }
void sleepq_add(const void *w, void *l, const char *m, int f, int q) {
    (void)w; (void)l; (void)m; (void)f; (void)q;
}
void sleepq_wait(const void *w, int p) { (void)w; (void)p; }
void sleepq_broadcast(const void *w, int f, int p, int q) { (void)w; (void)f; (void)p; (void)q; }
int assert_wait(void *ev, int intr) { (void)ev; (void)intr; return 0; }
int thread_block(void *cont) { (void)cont; return 0; }

static int g_pause_calls = 0;
int pause_sbt(const char *wmesg, int64_t sbt, int64_t pr, int flags) {
    (void)wmesg; (void)sbt; (void)pr; (void)flags;
    g_pause_calls++;
    return 0;
}

/* Mock XNU IOBufferMemoryDescriptor layer */
struct xg_vm_xmem {
    void *buf;
    unsigned long long pa;
    unsigned long long size;
};

static unsigned long long g_next_pa = 0x10000000ULL;
static unsigned long long g_next_lo_pa = 0x01000000ULL;
static int g_x_alloc_calls = 0;
static int g_x_alloc_live = 0;
static int g_x_alloc_fail_next = 0;
static unsigned long long g_last_alloc_size = 0;
static unsigned long long g_last_alloc_physmask = 0;
static unsigned long long g_last_alloc_pa = 0;
static int g_last_alloc_cache = -1;
static long long g_hold_wired_pages = 0;

unsigned long long xg_vm_x_memsize(void) {
    return 16ULL * 1024ULL * 1024ULL * 1024ULL; /* 16 GiB = 4,194,304 pages */
}

struct xg_vm_xmem *xg_vm_x_alloc(unsigned long long size, unsigned long long physmask,
    int cache, void **kva, unsigned long long *pa) {
    g_x_alloc_calls++;
    g_last_alloc_size = size;
    g_last_alloc_physmask = physmask;
    g_last_alloc_cache = cache;
    if (g_x_alloc_fail_next > 0) {
        g_x_alloc_fail_next--;
        return NULL;
    }
    struct xg_vm_xmem *xm = calloc(1, sizeof(*xm));
    assert(xm != NULL);
    assert(posix_memalign(&xm->buf, PAGE_SIZE, size) == 0);
    memset(xm->buf, 0xCC, size); /* non-zero to ensure zeroing path zeroes it */
    unsigned long long align = physmask ? (physmask & -physmask) : PAGE_SIZE;
    if (align < PAGE_SIZE) align = PAGE_SIZE;
    unsigned long long step = (size + PAGE_SIZE - 1) & ~PAGE_MASK;
    if (physmask <= 0xffffffffULL) {
        unsigned long long cand = (g_next_lo_pa + align - 1) & ~(align - 1);
        xm->pa = cand;
        g_next_lo_pa = cand + step;
    } else {
        unsigned long long cand = (g_next_pa + align - 1) & ~(align - 1);
        xm->pa = cand;
        g_next_pa = cand + step;
    }
    xm->size = size;
    g_x_alloc_live++;
    *kva = xm->buf;
    *pa = xm->pa;
    g_last_alloc_pa = xm->pa;
    return xm;
}

void xg_vm_x_release(struct xg_vm_xmem *xm) {
    if (!xm) return;
    g_x_alloc_live--;
    if (xm->buf == NULL && xm->size != 0)
        g_hold_wired_pages -= (long long)xm->size;
    free(xm->buf);
    free(xm);
}

struct xg_vm_xmem *xg_vm_x_map_phys(unsigned long long pa, unsigned long long size, int c, void **kva) {
    (void)pa; (void)size; (void)c; (void)kva; return NULL;
}
struct xg_vm_xmem *xg_vm_x_reserve(unsigned long long size, void **kva) { (void)size; (void)kva; return NULL; }
struct xg_vm_xmem *xg_vm_x_map_at(struct xg_vm_xmem *r, void *va, const unsigned long long *pa, unsigned int n, int c) {
    (void)r; (void)va; (void)pa; (void)n; (void)c; return NULL;
}
int xg_vm_x_unmap_at(struct xg_vm_xmem *r, void *va, unsigned long long s) { (void)r; (void)va; (void)s; return 0; }
static unsigned long long g_hold_pa[512];
static unsigned int g_hold_count = 0;
static unsigned long long g_hold_base_va = 0;

struct xg_vm_xmem *xg_vm_x_hold_user(unsigned long long u, unsigned int n, int w, unsigned long long *pa) {
    (void)w;
    unsigned int idx = 0;
    if (g_hold_base_va != 0 && u >= g_hold_base_va)
        idx = (unsigned int)((u - g_hold_base_va) / PAGE_SIZE);
    if (g_hold_count == 0 || idx + n > g_hold_count) return NULL;
    struct xg_vm_xmem *xm = calloc(1, sizeof(*xm));
    assert(xm != NULL);
    xm->size = n; /* pages held by this userptr descriptor */
    for (unsigned int i = 0; i < n; i++)
        pa[i] = g_hold_pa[idx + i];
    g_x_alloc_live++;
    g_hold_wired_pages += (long long)n;
    return xm;
}
struct xg_vm_xmem *xg_vm_x_map_kernel(const unsigned long long *pa, const unsigned long long *len, unsigned int n, int c, void **kva) {
    (void)pa; (void)len; (void)n; (void)c; (void)kva; return NULL;
}
unsigned long long xg_vm_x_kextract(const void *va) { (void)va; return 0; }
void xg_vm_x_flush(void *va, unsigned long long len) { (void)va; (void)len; }

static bool is_err_ptr(const void *p) {
    return (uintptr_t)p >= (uintptr_t)-4095L;
}
static long ptr_err(const void *p) {
    return (long)(intptr_t)p;
}

int main(void) {
    /* 1. Verify exact 16 GiB RAM ceiling math: 4,194,304 * 3 / 8 = 1,572,864 pages (6.0 GiB) */
    xg_vm_init();
    assert(physmem == 4194304L);
    assert(xg_vm_max_obj_pages() == 1572864L);
    assert(vm_free_count() == 1572864U);

    /* Edge check: tiny physmem falls back to physmem / 2 when (physmem * 3) / 8 == 0 */
    physmem = 6;
    assert(xg_vm_max_obj_pages() == 2L);
    physmem = 2;
    assert(xg_vm_max_obj_pages() == 1L);

    /* 2. Scale physmem to 32 pages => cap = 12 pages so we can exhaust it cleanly under ASan */
    physmem = 32;
    assert(xg_vm_max_obj_pages() == 12L);
    assert(vm_free_count() == 12U);

    void *obj = vm_pager_allocate(OBJT_SWAP, NULL, 64 * PAGE_SIZE,
        VM_PROT_READ | VM_PROT_WRITE, 0, NULL);
    assert(obj != NULL);

    void *pages[24];
    memset(pages, 0, sizeof(pages));

    /* Fill 0..11 via linux_shmem_read_mapping_page_gfp -> must all succeed */
    for (int i = 0; i < 12; i++) {
        void *p = linux_shmem_read_mapping_page_gfp(obj, i, 0);
        assert(!is_err_ptr(p) && p != NULL);
        pages[i] = p;
        assert(vm_free_count() == (unsigned int)(11 - i));
    }
    assert(vm_free_count() == 0U);
    assert(g_x_alloc_live == 12);

    /* 3. At cap: linux_shmem_read_mapping_page_gfp MUST return ERR_PTR(-ENOMEM), 0 waits, 0 extra x_alloc */
    int allocs_before = g_x_alloc_calls;
    int waits_before = g_pause_calls;
    void *over = linux_shmem_read_mapping_page_gfp(obj, 12, 0);
    assert(is_err_ptr(over));
    assert(ptr_err(over) == -ENOMEM && "must return -ENOMEM, NOT -EINVAL");
    assert(ptr_err(over) != -EINVAL);
    assert(g_pause_calls == waits_before && "cap refusal must not spin or sleep in vm_wait");
    assert(g_x_alloc_calls == allocs_before && "cap refusal must not call xg_vm_x_alloc");
    assert(vm_free_count() == 0U);

    /* 4. At cap: even a VM_ALLOC_WAITOK caller of vm_page_grab_valid MUST exit with VM_PAGER_FAIL (no infinite loop!) */
    void *m_waitok = (void *)0xdeadbeef;
    int rv = vm_page_grab_valid(&m_waitok, obj, 12,
        VM_ALLOC_WAITOK | VM_ALLOC_NOBUSY | VM_ALLOC_WIRED);
    assert(rv == VM_PAGER_FAIL);
    assert(m_waitok == NULL);
    assert(g_pause_calls == waits_before);
    assert(g_x_alloc_calls == allocs_before);

    /* 5. Re-reading an ALREADY resident page at cap still succeeds without allocating */
    void *existing = linux_shmem_read_mapping_page_gfp(obj, 0, 0);
    assert(existing == pages[0]);
    vm_page_unwire(existing, 0); /* drop extra wire from re-read */

    /* 6. Simulate i915_gem_shmem shrinker Pass 1: unwire & evict pages 0..3 -> frees 4 pages -> retry succeeds */
    for (int i = 0; i < 4; i++) {
        vm_page_unwire(pages[i], 0);
        pages[i] = NULL;
    }
    vm_object_page_remove(obj, 0, 4, 0);
    assert(vm_free_count() == 4U);
    assert(g_x_alloc_live == 8);

    for (int i = 12; i < 16; i++) {
        void *p = linux_shmem_read_mapping_page_gfp(obj, i, 0);
        assert(!is_err_ptr(p) && p != NULL);
        pages[i] = p;
    }
    assert(vm_free_count() == 0U);

    /* Pass 2: cap reached again with nothing shrinkable -> clean -ENOMEM */
    void *over2 = linux_shmem_read_mapping_page_gfp(obj, 16, 0);
    assert(is_err_ptr(over2) && ptr_err(over2) == -ENOMEM);

    /* 7. Transient xg_vm_x_alloc == NULL BELOW cap: exits cleanly with -ENOMEM (1 vm_wait, no infinite spin) */
    vm_page_unwire(pages[4], 0);
    pages[4] = NULL;
    vm_object_page_remove(obj, 4, 5, 0);
    assert(vm_free_count() == 1U);

    g_x_alloc_fail_next = 1;
    waits_before = g_pause_calls;
    void *transient = linux_shmem_read_mapping_page_gfp(obj, 16, 0);
    assert(is_err_ptr(transient) && ptr_err(transient) == -ENOMEM);
    assert(g_pause_calls == waits_before + 1 && "expected exactly one vm_wait before bounded VM_PAGER_FAIL");

    /* Once XNU transient pressure passes, next attempt below cap succeeds */
    void *recovered = linux_shmem_read_mapping_page_gfp(obj, 16, 0);
    assert(!is_err_ptr(recovered) && recovered != NULL);
    pages[16] = recovered;
    assert(vm_free_count() == 0U);

    /* 8. Full teardown: unwire remaining pages and deallocate object -> 0 leaks, vm_free_count restored */
    for (int i = 0; i < 24; i++) {
        if (pages[i] != NULL) {
            vm_page_unwire(pages[i], 0);
            pages[i] = NULL;
        }
    }
    vm_object_deallocate(obj);
    assert(g_x_alloc_live == 0);
    assert(vm_free_count() == 12U);

    /* ---- Round 17 tests: fast single-page physmask contract & bounded recycle magazine ---- */
    /* Scale physmem to 4096 pages => cap = 1536 pages, mag_cap = min(1536/32, 1024) = 48 pages */
    physmem = 4096;
    assert(xg_vm_max_obj_pages() == 1536L);
    assert(vm_free_count() == 1536U);
    assert(xg_vm_mag_count() == 0U);
    g_next_pa = 0x200000000ULL; /* > 4 GiB so DMA32 isolation is strictly exercised */

    void *obj17 = vm_pager_allocate(OBJT_SWAP, NULL, 2048 * PAGE_SIZE,
        VM_PROT_READ | VM_PROT_WRITE, 0, NULL);
    assert(obj17 != NULL);

    /* 9. Verify unrestricted 4 KiB GEM pages pass exact fast-path tuple (PAGE_SIZE, ~PAGE_MASK, DEFAULT) */
    void *m64[64];
    uint64_t pa64[64];
    uintptr_t kva64[64];
    for (int i = 0; i < 64; i++) {
        m64[i] = linux_shmem_read_mapping_page_gfp(obj17, i, 0);
        assert(!is_err_ptr(m64[i]) && m64[i] != NULL);
        assert(g_last_alloc_size == PAGE_SIZE);
        assert(g_last_alloc_physmask == ~PAGE_MASK);
        assert(g_last_alloc_cache == XG_VM_CACHE_DEFAULT);
        /* Recover PA via struct vm_page: verify page is zeroed and mapped in DMAP */
        /* Read via xg_vm_phys_to_kva using known sequential PA from mock */
        uint64_t expected_pa = 0x200000000ULL + (uint64_t)i * PAGE_SIZE;
        assert(PHYS_TO_VM_PAGE(expected_pa) == m64[i]);
        void *kva = xg_vm_phys_to_kva(expected_pa);
        assert(kva != NULL && xg_vm_virt_in_dmap((uintptr_t)kva) == 1);
        assert(xg_vm_kva_to_phys((uintptr_t)kva) == expected_pa);
        /* Verify page was zeroed directly (not 0xCC) and poison it before freeing */
        for (size_t b = 0; b < PAGE_SIZE; b++)
            assert(((unsigned char *)kva)[b] == 0);
        memset(kva, 0xA5, PAGE_SIZE);
        pa64[i] = expected_pa;
        kva64[i] = (uintptr_t)kva;
    }
    assert(g_x_alloc_live == 64);
    assert(vm_free_count() == 1536U - 64U);

    /* 10. Free 64 pages: bounded magazine retains exactly 48, releases 16 immediately; tries have 0 stale hits */
    for (int i = 0; i < 64; i++) {
        vm_page_unwire(m64[i], 0);
        m64[i] = NULL;
    }
    vm_object_page_remove(obj17, 0, 64, 0);
    assert(xg_vm_mag_count() == 48U);
    assert(g_x_alloc_live == 48);
    assert(vm_free_count() == 1536U);
    for (int i = 0; i < 64; i++) {
        assert(PHYS_TO_VM_PAGE(pa64[i]) == NULL && "cached/freed page must not appear in xg_vm_runs");
        assert(xg_vm_virt_in_dmap(kva64[i]) == 0 && "cached/freed page must not appear in xg_vm_kmaps");
    }

    /* 11. Re-allocate 48 GEM pages -> 100% magazine hits (0 xg_vm_x_alloc calls!) and cleanly zeroed (no 0xA5!) */
    allocs_before = g_x_alloc_calls;
    for (int i = 0; i < 48; i++) {
        m64[i] = linux_shmem_read_mapping_page_gfp(obj17, i, 0);
        assert(!is_err_ptr(m64[i]) && m64[i] != NULL);
    }
    assert(g_x_alloc_calls == allocs_before && "all 48 pages must recycle with 0 xg_vm_x_alloc calls");
    assert(xg_vm_mag_count() == 0U);
    assert(g_x_alloc_live == 48);
    assert(vm_free_count() == 1536U - 48U);
    for (int i = 0; i < 48; i++) {
        /* Every recycled page (LIFO of pa64[0..47]) must be clean zeros, never 0xA5 poison */
        uint64_t pa = pa64[47 - i];
        assert(PHYS_TO_VM_PAGE(pa) == m64[i]);
        unsigned char *kva = (unsigned char *)xg_vm_phys_to_kva(pa);
        assert(kva != NULL && xg_vm_virt_in_dmap((uintptr_t)kva) == 1);
        for (size_t b = 0; b < PAGE_SIZE; b++)
            assert(kva[b] == 0 && "recycled page must be cleanly zeroed");
    }

    /* Free 16 pages back into magazine for DMA/contig/pressure isolation checks */
    for (int i = 0; i < 16; i++) {
        vm_page_unwire(m64[i], 0);
        m64[i] = NULL;
    }
    vm_object_page_remove(obj17, 0, 16, 0);
    assert(xg_vm_mag_count() == 16U);

    /* 12. DMA32, over-aligned, multi-page contig, and WC kmem_alloc_contig MUST bypass magazine & preserve masks */
    allocs_before = g_x_alloc_calls;
    void *dma32 = vm_page_alloc_noobj_contig(VM_ALLOC_WIRED | VM_ALLOC_ZERO, 1, 0, 0xffffffffULL,
        PAGE_SIZE, 0, VM_MEMATTR_DEFAULT);
    assert(dma32 != NULL);
    assert(g_x_alloc_calls == allocs_before + 1);
    assert(g_last_alloc_physmask == 0xfffff000ULL && "DMA32 mask must stay on physical-mask path");
    assert(xg_vm_mag_count() == 16U && "DMA32 must not pop >4GiB page from magazine");

    void *aligned64k = vm_page_alloc_noobj_contig(VM_ALLOC_WIRED, 1, 0, ~0ULL,
        65536UL, 0, VM_MEMATTR_DEFAULT);
    assert(aligned64k != NULL);
    assert(g_x_alloc_calls == allocs_before + 2);
    assert(g_last_alloc_physmask == ~0xffffULL && "64KiB align must stay on physical-mask path");
    assert(xg_vm_mag_count() == 16U);

    void *contig4 = vm_page_alloc_noobj_contig(VM_ALLOC_WIRED | VM_ALLOC_ZERO, 4, 0, ~0ULL,
        PAGE_SIZE, 0, VM_MEMATTR_DEFAULT);
    assert(contig4 != NULL);
    assert(g_x_alloc_calls == allocs_before + 3);
    assert(g_last_alloc_size == 4 * PAGE_SIZE && "multi-page run must stay on contiguous path");
    assert(xg_vm_mag_count() == 16U);
    uint64_t contig4_pa = g_last_alloc_pa;
    for (int i = 0; i < 4; i++) {
        assert(PHYS_TO_VM_PAGE(contig4_pa + (uint64_t)i * PAGE_SIZE) != NULL);
    }

    void *kmem_wc = kmem_alloc_contig(PAGE_SIZE, 0x0100, 0, ~0ULL, PAGE_SIZE, 0, VM_MEMATTR_WRITE_COMBINING);
    assert(kmem_wc != NULL);
    assert(g_x_alloc_calls == allocs_before + 4);
    assert(g_last_alloc_cache == XG_VM_CACHE_WC && "WC kmem must stay on physical-mask path");
    assert(xg_vm_mag_count() == 16U);

    /* Free those non-recycled / special allocations cleanly */
    kmem_free(kmem_wc, PAGE_SIZE);
    assert(vm_page_unwire_noq(dma32)); vm_page_free(dma32);
    assert(vm_page_unwire_noq(aligned64k)); vm_page_free(aligned64k);
    for (int i = 0; i < 4; i++) {
        void *cp = PHYS_TO_VM_PAGE(contig4_pa + (uint64_t)i * PAGE_SIZE);
        assert(cp != NULL);
        assert(vm_page_unwire_noq(cp));
        vm_page_free(cp);
    }
    for (int i = 0; i < 4; i++) {
        assert(PHYS_TO_VM_PAGE(contig4_pa + (uint64_t)i * PAGE_SIZE) == NULL);
    }

    /* 13. OOM retry drain, vm_page_reclaim_contig drain, and vm_wait drain */
    g_x_alloc_fail_next = 1;
    assert(xg_vm_mag_count() > 0U);
    void *oom_retry = kmem_alloc_contig(PAGE_SIZE, 0, 0, ~0ULL, PAGE_SIZE, 0, VM_MEMATTR_DEFAULT);
    assert(oom_retry != NULL && "transient xg_vm_x_alloc NULL with non-empty magazine must drain and retry");
    assert(xg_vm_mag_count() == 0U);
    kmem_free(oom_retry, PAGE_SIZE);

    /* Repopulate magazine with 8 pages and test vm_page_reclaim_contig drain */
    for (int i = 16; i < 24; i++) {
        vm_page_unwire(m64[i], 0);
        m64[i] = NULL;
    }
    vm_object_page_remove(obj17, 16, 24, 0);
    assert(xg_vm_mag_count() == 8U);
    assert(vm_page_reclaim_contig(0, 2, 0, ~0ULL, PAGE_SIZE, 0) == ENOMEM);
    assert(xg_vm_mag_count() == 0U && "vm_page_reclaim_contig must drain magazine");

    /* Repopulate magazine with 8 pages and test vm_wait drain */
    for (int i = 24; i < 32; i++) {
        vm_page_unwire(m64[i], 0);
        m64[i] = NULL;
    }
    vm_object_page_remove(obj17, 24, 32, 0);
    assert(xg_vm_mag_count() == 8U);
    vm_wait(NULL);
    assert(xg_vm_mag_count() == 0U && "vm_wait must drain magazine");

    /* 14. Pressure watermark drain (>= 7/8 of cap = 1344 pages) */
    for (int i = 32; i < 40; i++) {
        vm_page_unwire(m64[i], 0);
        m64[i] = NULL;
    }
    vm_object_page_remove(obj17, 32, 40, 0);
    assert(xg_vm_mag_count() == 8U);

    /* Push total held pages above 7/8 cap (1344) via non-object kmem_alloc_contig */
    void *big_kmem = kmem_alloc_contig(1350 * PAGE_SIZE, 0, 0, ~0ULL, PAGE_SIZE, 0, VM_MEMATTR_DEFAULT);
    assert(big_kmem != NULL);
    /* Freeing 1 GEM page while held >= 7/8 cap must NOT cache AND must drain all 8 cached pages immediately */
    vm_page_unwire(m64[40], 0);
    m64[40] = NULL;
    vm_object_page_remove(obj17, 40, 41, 0);
    assert(xg_vm_mag_count() == 0U && "freeing at >= 7/8 cap must drain magazine immediately");
    kmem_free(big_kmem, 1350 * PAGE_SIZE);

    /* Cleanup remaining pages in obj17 + contig4 */
    for (int i = 41; i < 48; i++) {
        if (m64[i] != NULL) {
            vm_page_unwire(m64[i], 0);
            m64[i] = NULL;
        }
    }
    vm_object_deallocate(obj17);
    xg_vm_mag_drain();
    assert(xg_vm_mag_count() == 0U);
    assert(g_x_alloc_live == 0);
    assert(vm_free_count() == 1536U);

    /* 15. Cap exhaustion while magazine holds cached pages: non-object kmem pushes held == cap -> GEM alloc drains mag & recovers! */
    void *obj17b = vm_pager_allocate(OBJT_SWAP, NULL, 64 * PAGE_SIZE,
        VM_PROT_READ | VM_PROT_WRITE, 0, NULL);
    assert(obj17b != NULL);
    void *mp16[16];
    for (int i = 0; i < 16; i++) {
        mp16[i] = linux_shmem_read_mapping_page_gfp(obj17b, i, 0);
        assert(!is_err_ptr(mp16[i]) && mp16[i] != NULL);
    }
    for (int i = 0; i < 16; i++) {
        vm_page_unwire(mp16[i], 0);
        mp16[i] = NULL;
    }
    vm_object_page_remove(obj17b, 0, 16, 0);
    assert(xg_vm_mag_count() == 16U);

    /* Non-object kmem takes 1520 pages so held == 1536 == cap while mag_cnt == 16 */
    void *cap_kmem = kmem_alloc_contig(1520 * PAGE_SIZE, 0, 0, ~0ULL, PAGE_SIZE, 0, VM_MEMATTR_DEFAULT);
    assert(cap_kmem != NULL);
    assert(xg_vm_mag_count() == 16U);
    assert(vm_free_count() == 16U);

    /* Now GEM alloc hits held >= cap with mag_cnt > 0 -> must drain magazine (dropping held to 1520) and allocate 16 pages cleanly */
    for (int i = 0; i < 16; i++) {
        mp16[i] = linux_shmem_read_mapping_page_gfp(obj17b, i, 0);
        assert(!is_err_ptr(mp16[i]) && mp16[i] != NULL);
    }
    assert(xg_vm_mag_count() == 0U);
    assert(vm_free_count() == 0U);

    /* 17th page at cap (1520 kmem + 16 GEM == 1536) MUST fail with -ENOMEM, 0 waits, 0 mag */
    waits_before = g_pause_calls;
    allocs_before = g_x_alloc_calls;
    void *over17 = linux_shmem_read_mapping_page_gfp(obj17b, 16, 0);
    assert(is_err_ptr(over17) && ptr_err(over17) == -ENOMEM);
    assert(g_pause_calls == waits_before);
    assert(g_x_alloc_calls == allocs_before);
    assert(xg_vm_mag_count() == 0U);

    for (int i = 0; i < 16; i++) {
        vm_page_unwire(mp16[i], 0);
        mp16[i] = NULL;
    }
    vm_object_deallocate(obj17b);
    kmem_free(cap_kmem, 1520 * PAGE_SIZE);
    xg_vm_mag_drain();
    assert(xg_vm_mag_count() == 0U);
    assert(g_x_alloc_live == 0);
    assert(vm_free_count() == 1536U);

    /* ---- Round 19 tests: xg_vm_get_stats() and xegfx_vram_mb override clamping ---- */
    physmem = 4194304L; /* 16 GiB */
    xg_vm_override_max_pages = 0;
    uint64_t st_used = 99, st_cap = 0, st_mag = 99;
    xg_vm_get_stats(&st_used, &st_cap, &st_mag);
    assert(st_used == 0ULL);
    assert(st_cap == 6144ULL << 20);
    assert(st_mag == 0ULL);

    /* Low override (< 1024 MiB) clamps up to 1024 MiB */
    xg_vm_override_max_pages = (long)((256ULL << 20) / PAGE_SIZE);
    assert(xg_vm_max_obj_pages() == (long)((1024ULL << 20) / PAGE_SIZE));
    xg_vm_get_stats(&st_used, &st_cap, &st_mag);
    assert(st_cap == 1024ULL << 20);

    /* Valid mid override (8192 MiB) accepted verbatim */
    xg_vm_override_max_pages = (long)((8192ULL << 20) / PAGE_SIZE);
    assert(xg_vm_max_obj_pages() == (long)((8192ULL << 20) / PAGE_SIZE));
    xg_vm_get_stats(NULL, &st_cap, NULL);
    assert(st_cap == 8192ULL << 20);

    /* Excessive override (> 5/8 physmem = 10240 MiB) clamps down to 10240 MiB */
    xg_vm_override_max_pages = (long)((15000ULL << 20) / PAGE_SIZE);
    assert(xg_vm_max_obj_pages() == (long)((10240ULL << 20) / PAGE_SIZE));

    /* Negative or zero override falls back to multitasking 3/8 default (6144 MiB) */
    xg_vm_override_max_pages = -500;
    assert(xg_vm_max_obj_pages() == (long)((6144ULL << 20) / PAGE_SIZE));
    xg_vm_override_max_pages = 0;
    assert(xg_vm_max_obj_pages() == (long)((6144ULL << 20) / PAGE_SIZE));

    /* Verify live used_bytes excludes recycled magazine pages and reports mag_bytes accurately */
    void *obj19 = vm_pager_allocate(OBJT_SWAP, NULL, 32 * PAGE_SIZE,
        VM_PROT_READ | VM_PROT_WRITE, 0, NULL);
    assert(obj19 != NULL);
    void *m19[10];
    for (int i = 0; i < 10; i++) {
        m19[i] = linux_shmem_read_mapping_page_gfp(obj19, i, 0);
        assert(!is_err_ptr(m19[i]) && m19[i] != NULL);
    }
    xg_vm_get_stats(&st_used, &st_cap, &st_mag);
    assert(st_used == 10ULL * PAGE_SIZE);
    assert(st_cap == 6144ULL << 20);
    assert(st_mag == 0ULL);

    /* Free 4 of 10 pages -> enter magazine: used drops to 6 pages, mag becomes 4 pages */
    for (int i = 0; i < 4; i++) {
        vm_page_unwire(m19[i], 0);
        m19[i] = NULL;
    }
    vm_object_page_remove(obj19, 0, 4, 0);
    xg_vm_get_stats(&st_used, &st_cap, &st_mag);
    assert(st_used == 6ULL * PAGE_SIZE);
    assert(st_mag == 4ULL * PAGE_SIZE);

    for (int i = 4; i < 10; i++) {
        vm_page_unwire(m19[i], 0);
        m19[i] = NULL;
    }
    vm_object_deallocate(obj19);
    xg_vm_mag_drain();
    xg_vm_get_stats(&st_used, &st_cap, &st_mag);
    assert(st_used == 0ULL && st_mag == 0ULL && g_x_alloc_live == 0);

    /* ---- Round 27 (XE-1) tests: userptr hold must reject shim pages (GEM / kmem) without unwiring them ---- */
    void *obj27 = vm_pager_allocate(OBJT_SWAP, NULL, 4 * PAGE_SIZE,
        VM_PROT_READ | VM_PROT_WRITE, 0, NULL);
    assert(obj27 != NULL);
    void *gem0 = linux_shmem_read_mapping_page_gfp(obj27, 0, 0);
    unsigned long long gem0_pa = g_last_alloc_pa;
    assert(!is_err_ptr(gem0) && gem0 != NULL);
    void *gem1 = linux_shmem_read_mapping_page_gfp(obj27, 1, 0);
    unsigned long long gem1_pa = g_last_alloc_pa;
    assert(!is_err_ptr(gem1) && gem1 != NULL);

    /* Multi-page kmem run (XG_RUN_KMEM) */
    void *kmem27 = kmem_alloc_contig(2 * PAGE_SIZE, 0, 0, ~0ULL, PAGE_SIZE, 0, VM_MEMATTR_DEFAULT);
    unsigned long long kmem27_pa = g_last_alloc_pa;
    assert(kmem27 != NULL);

    void *ma27[4];
    int live_before = g_x_alloc_live;

    /* 1. Single GEM page (XG_RUN_PAGES) in userptr must be rejected cleanly */
    g_hold_pa[0] = gem0_pa;
    g_hold_count = 1;
    assert(vm_fault_quick_hold_pages(NULL, 0x10000000ULL, PAGE_SIZE, VM_PROT_READ, ma27, 4) == -1);
    assert(g_x_alloc_live == live_before);

    /* 2. Mixed [valid user page, GEM page] must reject AND unwind the already-wired user page cleanly */
    g_hold_pa[0] = 0x90000000ULL;
    g_hold_pa[1] = gem1_pa;
    g_hold_count = 2;
    assert(vm_fault_quick_hold_pages(NULL, 0x10000000ULL, 2 * PAGE_SIZE, VM_PROT_READ, ma27, 4) == -1);
    assert(g_x_alloc_live == live_before);
    assert(PHYS_TO_VM_PAGE(0x90000000ULL) == NULL);

    /* 3. Non-zero offset inside multi-page XG_RUN_KMEM must also be rejected cleanly */
    g_hold_pa[0] = kmem27_pa + PAGE_SIZE;
    g_hold_count = 1;
    assert(vm_fault_quick_hold_pages(NULL, 0x10000000ULL, PAGE_SIZE, VM_PROT_READ, ma27, 4) == -1);
    assert(g_x_alloc_live == live_before);

    /* 4. Valid userptr hold + overlapping second hold sharing the same XG_RUN_USER runs */
    void *ma27_a[2], *ma27_b[2];
    g_hold_pa[0] = 0x91000000ULL;
    g_hold_pa[1] = 0x91001000ULL;
    g_hold_count = 2;
    assert(vm_fault_quick_hold_pages(NULL, 0x20000000ULL, 2 * PAGE_SIZE, VM_PROT_READ | VM_PROT_WRITE, ma27_a, 2) == 2);
    assert(vm_fault_quick_hold_pages(NULL, 0x20010000ULL, 2 * PAGE_SIZE, VM_PROT_READ, ma27_b, 2) == 2);
    assert(ma27_a[0] == ma27_b[0] && ma27_a[1] == ma27_b[1]);
    vm_page_unwire(ma27_a[0], 0);
    vm_page_unwire(ma27_a[1], 0);
    /* Still pinned by second hold */
    assert(PHYS_TO_VM_PAGE(0x91000000ULL) == ma27_b[0]);
    vm_page_unwire(ma27_b[0], 0);
    vm_page_unwire(ma27_b[1], 0);
    assert(PHYS_TO_VM_PAGE(0x91000000ULL) == NULL);
    assert(PHYS_TO_VM_PAGE(0x91001000ULL) == NULL);
    assert(g_x_alloc_live == live_before);
    g_hold_count = 0;

    /* ---- Round 57 (r57) tests: chunked userptr holds (64-page = 256 KiB chunks) prevent whole-BO pin amplification ---- */
    {
        void *ma_big[256];
        void *ma_tiny[1];
        unsigned long long holds = 0, overlaps0 = 0, overlaps1 = 0;
        const unsigned long long base_va = 0x40000000ULL;

        xg_vm_get_userptr_diag(&holds, &overlaps0);
        assert(holds == 0);
        assert(g_hold_wired_pages == 0);

        /* Wire 256-page (1 MiB) BO A -> must create 4 independent 64-page chunks */
        g_hold_base_va = base_va;
        g_hold_count = 256;
        for (unsigned int i = 0; i < 256; i++)
            g_hold_pa[i] = 0xA0000000ULL + (unsigned long long)i * PAGE_SIZE;
        assert(vm_fault_quick_hold_pages(NULL, base_va, 256 * PAGE_SIZE,
            VM_PROT_READ | VM_PROT_WRITE, ma_big, 256) == 256);
        xg_vm_get_userptr_diag(&holds, &overlaps1);
        assert(holds == 4);
        assert(g_hold_wired_pages == 256);

        /* Wire 1-page BO B overlapping page 0 of BO A -> transient hold immediately drops, overlap counted */
        g_hold_base_va = 0;
        g_hold_pa[0] = 0xA0000000ULL;
        g_hold_count = 1;
        assert(vm_fault_quick_hold_pages(NULL, 0x50000000ULL, PAGE_SIZE,
            VM_PROT_READ, ma_tiny, 1) == 1);
        assert(ma_tiny[0] == ma_big[0]);
        xg_vm_get_userptr_diag(&holds, &overlaps1);
        assert(holds == 4);
        assert(overlaps1 == overlaps0 + 1);
        assert(g_hold_wired_pages == 256);

        /* Close 256-page BO A -> chunks 1..3 (192 pages = 75%) MUST unwire immediately! Only chunk 0 (64 pages) remains! */
        for (int i = 0; i < 256; i++)
            vm_page_unwire(ma_big[i], 0);
        xg_vm_get_userptr_diag(&holds, &overlaps1);
        assert(holds == 1);
        assert(g_hold_wired_pages == 64);
        assert(PHYS_TO_VM_PAGE(0xA0000000ULL) == ma_tiny[0]);
        assert(PHYS_TO_VM_PAGE(0xA0000000ULL + 64ULL * PAGE_SIZE) == NULL);

        /* Close 1-page BO B -> final chunk releases cleanly */
        vm_page_unwire(ma_tiny[0], 0);
        xg_vm_get_userptr_diag(&holds, &overlaps1);
        assert(holds == 0);
        assert(g_hold_wired_pages == 0);
        assert(PHYS_TO_VM_PAGE(0xA0000000ULL) == NULL);

        /* Multi-chunk rollback test: 160-page (3-chunk) hold where page 130 (inside chunk 3) is a shim GEM page */
        void *ma_bad[160];
        g_hold_base_va = base_va;
        g_hold_count = 160;
        for (unsigned int i = 0; i < 160; i++)
            g_hold_pa[i] = 0xB0000000ULL + (unsigned long long)i * PAGE_SIZE;
        g_hold_pa[130] = gem0_pa;
        assert(vm_fault_quick_hold_pages(NULL, base_va, 160 * PAGE_SIZE,
            VM_PROT_READ, ma_bad, 160) == -1);
        xg_vm_get_userptr_diag(&holds, &overlaps1);
        assert(holds == 0);
        assert(g_hold_wired_pages == 0);
        assert(PHYS_TO_VM_PAGE(0xB0000000ULL) == NULL);
        assert(PHYS_TO_VM_PAGE(0xB0000000ULL + 129ULL * PAGE_SIZE) == NULL);
        g_hold_base_va = 0;
        g_hold_count = 0;

        /*
         * Round 58 (r58) P0-2 tests: Partial-overlap 64-page chunk compaction MUST eliminate
         * double-wiring and double-counting in xg_userptr_pages, keeping exact 1 hold per physical page.
         */
        {
            void *ma_a[64], *ma_b[64], *ma_c[64];
            const unsigned long long va_a = 0x60000000ULL;
            const unsigned long long va_b = 0x61000000ULL;
            const unsigned long long va_c = 0x62000000ULL;

            xg_vm_get_userptr_diag(&holds, &overlaps0);
            assert(holds == 0);
            assert(g_hold_wired_pages == 0);

            /* 1. Wire 64-page BO A (pages P0..P63) -> 1 hold, 64 wired pages */
            g_hold_base_va = va_a;
            g_hold_count = 64;
            for (unsigned int i = 0; i < 64; i++)
                g_hold_pa[i] = 0xC0000000ULL + (unsigned long long)i * PAGE_SIZE;
            assert(vm_fault_quick_hold_pages(NULL, va_a, 64 * PAGE_SIZE,
                VM_PROT_READ | VM_PROT_WRITE, ma_a, 64) == 64);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 1);
            assert(g_hold_wired_pages == 64);

            /* 2. Wire 64-page BO B overlapping 63 pages of BO A (P0..P16, P18..P63) + 1 NEW page at j=17 (P100).
             * Old buggy behavior kept a 64-page hold -> g_hold_wired_pages == 128 (+63 double-counted!).
             * Fixed r58 behavior compacts to a 1-page tight hold -> holds == 2, g_hold_wired_pages == 65! */
            g_hold_base_va = va_b;
            g_hold_count = 64;
            for (unsigned int i = 0; i < 64; i++)
                g_hold_pa[i] = 0xC0000000ULL + (unsigned long long)i * PAGE_SIZE;
            g_hold_pa[17] = 0xC1000000ULL; /* single genuinely new physical page */
            assert(vm_fault_quick_hold_pages(NULL, va_b, 64 * PAGE_SIZE,
                VM_PROT_READ, ma_b, 64) == 64);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 2);
            assert(overlaps1 == overlaps0 + 63);
            assert(g_hold_wired_pages == 65); /* EXACT: 64 + 1, ZERO double-counting! */
            assert(ma_b[0] == ma_a[0] && ma_b[16] == ma_a[16] && ma_b[18] == ma_a[18]);
            assert(ma_b[17] != ma_a[17]);

            /* 3. Wire 64-page BO C with TWO disjoint new sub-runs: [0..2] (3 pages) and [60..63] (4 pages),
             * overlapping 57 middle pages [3..59] of BO A/B -> adds 2 tight holds (3 + 4 = 7 pages -> 72 total). */
            g_hold_base_va = va_c;
            g_hold_count = 64;
            for (unsigned int i = 0; i < 64; i++)
                g_hold_pa[i] = 0xC0000000ULL + (unsigned long long)i * PAGE_SIZE;
            for (unsigned int i = 0; i < 3; i++)
                g_hold_pa[i] = 0xC2000000ULL + (unsigned long long)i * PAGE_SIZE;
            for (unsigned int i = 60; i < 64; i++)
                g_hold_pa[i] = 0xC3000000ULL + (unsigned long long)(i - 60) * PAGE_SIZE;
            assert(vm_fault_quick_hold_pages(NULL, va_c, 64 * PAGE_SIZE,
                VM_PROT_READ, ma_c, 64) == 64);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 4); /* BO A (64) + BO B sub (1) + BO C sub1 (3) + BO C sub2 (4) */
            assert(g_hold_wired_pages == 72); /* EXACT: 64 + 1 + 3 + 4, ZERO double-counting! */

            /* Release BO C -> drops BOTH tight sub-runs immediately (-7 pages, -2 holds) */
            for (int i = 0; i < 64; i++)
                vm_page_unwire(ma_c[i], 0);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 2);
            assert(g_hold_wired_pages == 65);
            assert(PHYS_TO_VM_PAGE(0xC2000000ULL) == NULL);
            assert(PHYS_TO_VM_PAGE(0xC3000000ULL) == NULL);

            /* Release BO B -> drops 1-page tight hold immediately (-1 page, -1 hold) */
            for (int i = 0; i < 64; i++)
                vm_page_unwire(ma_b[i], 0);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 1);
            assert(g_hold_wired_pages == 64);
            assert(PHYS_TO_VM_PAGE(0xC1000000ULL) == NULL);

            /* Release BO A -> all holds and pages cleanly hit 0 */
            for (int i = 0; i < 64; i++)
                vm_page_unwire(ma_a[i], 0);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 0);
            assert(g_hold_wired_pages == 0);
            assert(PHYS_TO_VM_PAGE(0xC0000000ULL) == NULL);

            /* 4. Intra-chunk aliasing: same physical page appears at j=0 and j=2, new page at j=1 -> 2 wired pages */
            void *ma_alias[3];
            g_hold_base_va = 0x63000000ULL;
            g_hold_count = 3;
            g_hold_pa[0] = 0xC4000000ULL;
            g_hold_pa[1] = 0xC4001000ULL;
            g_hold_pa[2] = 0xC4000000ULL; /* aliases j=0 within the same chunk */
            assert(vm_fault_quick_hold_pages(NULL, 0x63000000ULL, 3 * PAGE_SIZE,
                VM_PROT_READ, ma_alias, 3) == 3);
            assert(ma_alias[0] == ma_alias[2]);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 1); /* tight sub-run [0..1] (2 pages) replaces 3-page probe hold */
            assert(g_hold_wired_pages == 2);
            for (int i = 0; i < 3; i++)
                vm_page_unwire(ma_alias[i], 0);
            xg_vm_get_userptr_diag(&holds, &overlaps1);
            assert(holds == 0);
            assert(g_hold_wired_pages == 0);
            assert(PHYS_TO_VM_PAGE(0xC4000000ULL) == NULL);
            g_hold_base_va = 0;
            g_hold_count = 0;
        }
    }

    /* GEM pages must still have intact wire counts (no premature unwire or panic) */
    vm_page_unwire(gem0, 0);
    vm_page_unwire(gem1, 0);
    vm_object_deallocate(obj27);
    kmem_free(kmem27, 2 * PAGE_SIZE);
    xg_vm_mag_drain();
    assert(g_x_alloc_live == 0);

    printf("TEST_XG_VM_CAP_PASSED: R16 cap/ENOMEM + R17 fast-path/magazine + R19 xg_vm_get_stats + R27 XE-1 shim rejection + R57 chunked + R58 partial-overlap compaction OK\n");
    return 0;
}

/*
 * Pages and their owners: a model of macOS (page owners, mappings, wiring) around the mapping functions of xg_vm.c.
 * Eight fixed sequences in which the old functions leave a mapping of a page that went back to macOS, and a mixed
 * load from eleven threads. Built by test_xg_vm_owner.sh; ./a.out [cases | load <s> | time]
 */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/queue.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>
#if defined(__SANITIZE_ADDRESS__)
#include <sanitizer/asan_interface.h>
#define POISON(p, n) __asan_poison_memory_region(p, n)
#define UNPOISON(p, n) __asan_unpoison_memory_region(p, n)
#else
#define POISON(p, n) ((void)(p), (void)(n))
#define UNPOISON(p, n) ((void)(p), (void)(n))
#endif

/* ---------------- FreeBSD names ---------------- */
#undef __unused
#define __unused __attribute__((unused))
#undef __aligned
#define __aligned(x) __attribute__((aligned(x)))
#undef PAGE_SIZE
#undef PAGE_MASK
#define PAGE_SIZE 4096UL
#define PAGE_MASK 4095UL
typedef unsigned long vm_paddr_t, vm_offset_t, vm_size_t;
typedef int vm_memattr_t;
#define ptoa(x) ((vm_offset_t)(x) << 12)
#define atop(x) ((vm_offset_t)(x) >> 12)
#define trunc_page(x) ((x) & ~PAGE_MASK)
#define round_page(x) (((x) + PAGE_MASK) & ~PAGE_MASK)
#define atomic_load_acq_int(p) __atomic_load_n(p, __ATOMIC_ACQUIRE)
#define atomic_load_acq_long(p) __atomic_load_n(p, __ATOMIC_ACQUIRE)
#define atomic_load_acq_ptr(p) __atomic_load_n(p, __ATOMIC_ACQUIRE)
#define atomic_store_rel_int(p, v) __atomic_store_n(p, v, __ATOMIC_RELEASE)
#define atomic_fetchadd_int(p, v) __atomic_fetch_add(p, v, __ATOMIC_ACQ_REL)
#define atomic_fetchadd_long(p, v) __atomic_fetch_add(p, v, __ATOMIC_ACQ_REL)
#define atomic_add_int(p, v) ((void)__atomic_fetch_add(p, v, __ATOMIC_ACQ_REL))
#define atomic_add_long(p, v) ((void)__atomic_fetch_add(p, v, __ATOMIC_ACQ_REL))
#define atomic_subtract_int(p, v) ((void)__atomic_fetch_sub(p, v, __ATOMIC_ACQ_REL))
#define atomic_subtract_long(p, v) ((void)__atomic_fetch_sub(p, v, __ATOMIC_ACQ_REL))
#define atomic_cmpset_acq_int(p, o, n) __sync_bool_compare_and_swap(p, o, n)
#define cpu_spinwait() ((void)0)
#define M_NOWAIT 1
#define M_WAITOK 2
#define M_ZERO 4
#define M_XGVM 0

/* ---------------- model: counters, threads, lock, heap ---------------- */
#define NPAGES 256
#define NRAM 224
#define XMAX 16
#define LIVE 0x600dbeefu
static u_long faults, late, panics, lockbad, logs, allocs, calls;
#define INC(v) ((void)__atomic_fetch_add(&(v), 1, __ATOMIC_RELAXED))
#define GET(v) __atomic_load_n(&(v), __ATOMIC_RELAXED)
static __thread int tl_held;
static __thread bool tl_delay;
static __thread uint32_t tl_rng = 12345;
static __thread void (*hook_pre)(void), (*hook_post)(void);
static __thread int alloc_hint = -1;
static __thread struct { int td_critnest; } tl_thread;
#define curthread (&tl_thread)
#define xg_in_atomic() (tl_held != 0)

static uint32_t
rnd(void)
{
	tl_rng ^= tl_rng << 13;
	tl_rng ^= tl_rng >> 17;
	tl_rng ^= tl_rng << 5;
	return (tl_rng);
}

/* promises: a place where the kernel may sleep; the driver lock must not be held here */
static void
sleep_point(void)
{
	if (tl_held != 0)
		INC(lockbad);
	if (tl_delay && rnd() % 4 == 0)
		usleep(rnd() % 50);
}

static void
run_hook(void (**h)(void))
{
	void (*f)(void) = *h;

	*h = NULL;
	if (f != NULL)
		f();
}

static pthread_mutex_t xg_vm_mtx;	/* error checking: recursion is counted */

static void
k_lock(pthread_mutex_t *m)
{
	if (pthread_mutex_lock(m) != 0)
		INC(lockbad);
	tl_held++;
}

static void
k_unlock(pthread_mutex_t *m)
{
	tl_held--;
	if (pthread_mutex_unlock(m) != 0)
		INC(lockbad);
}
#define mtx_lock(m) k_lock(m)
#define mtx_unlock(m) k_unlock(m)

/* heap: a freed block is filled with 0xDB, poisoned, and kept for QN further frees */
#define QN 65536
static void *quar[QN];
static u_int quar_pos;
static pthread_mutex_t quar_mtx = PTHREAD_MUTEX_INITIALIZER;

static void *
k_malloc(size_t n, int flags)
{
	char *b;

	if ((flags & M_WAITOK) != 0)
		sleep_point();
	INC(allocs);
	if ((b = calloc(1, n + 16)) == NULL)
		abort();
	memcpy(b, &n, sizeof(n));
	if ((flags & M_ZERO) == 0)
		memset(b + 16, 0xA5, n);
	return (b + 16);
}

static void
k_free(void *p)
{
	char *b, *o;
	size_t n;

	if (p == NULL)
		return;
	b = (char *)p - 16;
	memcpy(&n, b, sizeof(n));
	memset(p, 0xDB, n);
	POISON(p, n);
	pthread_mutex_lock(&quar_mtx);
	o = quar[quar_pos];
	quar[quar_pos] = b;
	quar_pos = (quar_pos + 1) % QN;
	pthread_mutex_unlock(&quar_mtx);
	if (o == NULL)
		return;
	memcpy(&n, o, sizeof(n));
	UNPOISON(o + 16, n);
	for (size_t i = 0; i < n; i++)
		if ((unsigned char)o[16 + i] != 0xDB) {
			INC(late);
			break;
		}
	free(o);
}

static void
k_printf(const char *f __unused, ...)
{
	INC(logs);
}

static void
k_panic(const char *f, ...)
{
	va_list ap;

	INC(panics);
	va_start(ap, f);
	vfprintf(stderr, f, ap);
	va_end(ap);
	fputc('\n', stderr);
}
#define panic k_panic

/* ---------------- model: pages, kernel addresses, IOKit wrappers ---------------- */
static pthread_mutex_t M = PTHREAD_MUTEX_INITIALIZER;	/* everything in this block */
static int maps[NPAGES], wired[NPAGES];
static bool prog[NPAGES], drv[NPAGES];
#define VA_N 65536
static char *va_base;
static unsigned char va_used[VA_N];
static int va_next;

enum { X_PHYS, X_AT, X_RESV, X_HOLD, X_ALLOC };
typedef struct xg_vm_xmem {
	uint32_t magic;
	int type, n;
	int pg[XMAX];	/* pages mapped (PHYS), page table slots (RESV), page owned (HOLD, ALLOC) */
	char *va;
} *xg_vm_xmem_t;

static bool
xg_vm_is_ram_old(vm_paddr_t pa)
{
	return (atop(pa) < NRAM);
}

/* M held; the page has just lost an owner: is it back at macOS or the program with a mapping left? */
static void
back_check(int p)
{
	if (p < NRAM && wired[p] == 0 && !drv[p] && maps[p] > 0)
		INC(faults);
}

static char *
va_alloc(int n)		/* M held */
{
	for (int tries = 0; tries < 2 * VA_N; tries++) {
		int i;

		if (va_next + n > VA_N)
			va_next = 0;
		for (i = 0; i < n && va_used[va_next + i] == 0; i++)
			;
		if (i == n) {
			char *r = va_base + ptoa(va_next);

			memset(&va_used[va_next], 1, (size_t)n);
			va_next += n;
			return (r);
		}
		va_next += i + 1;
	}
	abort();
}

static xg_vm_xmem_t
xnew(int type, int n)
{
	xg_vm_xmem_t x = k_malloc(sizeof(*x), M_WAITOK | M_ZERO);

	if (n > XMAX)
		abort();
	x->magic = LIVE;
	x->type = type;
	x->n = n;
	for (int i = 0; i < XMAX; i++)
		x->pg[i] = -1;
	return (x);
}

/* promises: physical mapping, does not keep the pages; may sleep before and after the entries exist */
static xg_vm_xmem_t
map_pages(const int *pg, int n, void **kva)
{
	xg_vm_xmem_t x = xnew(X_PHYS, n);

	sleep_point();
	run_hook(&hook_pre);
	pthread_mutex_lock(&M);
	x->va = va_alloc(n);
	for (int i = 0; i < n; i++) {
		x->pg[i] = pg[i];
		maps[pg[i]]++;
	}
	pthread_mutex_unlock(&M);
	run_hook(&hook_post);
	sleep_point();
	*kva = x->va;
	return (x);
}

static xg_vm_xmem_t
xg_vm_x_map_phys(vm_paddr_t pa, vm_size_t size, int cache __unused, void **kva)
{
	int pg[XMAX], n = (int)atop(size);

	*kva = NULL;
	if (n < 1 || n > XMAX || atop(pa) + (u_long)n > NPAGES)
		return (NULL);
	for (int i = 0; i < n; i++)
		pg[i] = (int)atop(pa) + i;
	return (map_pages(pg, n, kva));
}

static xg_vm_xmem_t
xg_vm_x_map_kernel(const unsigned long long *pa, const unsigned long long *len, unsigned int nr,
    int cache __unused, void **kva)
{
	int pg[XMAX], n = 0;

	*kva = NULL;
	for (unsigned int i = 0; i < nr; i++)
		for (unsigned long long o = 0; o < len[i]; o += PAGE_SIZE) {
			if (n == XMAX || atop(pa[i] + o) >= NPAGES)
				return (NULL);
			pg[n++] = (int)atop(pa[i] + o);
		}
	return (map_pages(pg, n, kva));
}

static xg_vm_xmem_t
xg_vm_x_reserve(vm_size_t size, void **kva)
{
	xg_vm_xmem_t x = xnew(X_RESV, (int)atop(size));

	pthread_mutex_lock(&M);
	x->va = va_alloc(x->n);
	pthread_mutex_unlock(&M);
	*kva = x->va;
	return (x);
}

/* M held */
static void
pte_set(xg_vm_xmem_t resv, int slot, int page)
{
	if (resv->pg[slot] >= 0)
		maps[resv->pg[slot]]--;
	resv->pg[slot] = page;
	if (page >= 0)
		maps[page]++;
}

/* promises: overwrites the entries in place; releasing the result leaves the entries behind */
static xg_vm_xmem_t
xg_vm_x_map_at(xg_vm_xmem_t resv, void *va, const unsigned long long *pa, unsigned int n, int cache __unused)
{
	int slot = (int)atop((char *)va - resv->va);
	xg_vm_xmem_t x;

	if (slot + (int)n > resv->n)
		return (NULL);
	x = xnew(X_AT, (int)n);
	sleep_point();
	run_hook(&hook_pre);
	pthread_mutex_lock(&M);
	for (unsigned int i = 0; i < n; i++)
		pte_set(resv, slot + (int)i, (int)atop(pa[i]));
	pthread_mutex_unlock(&M);
	run_hook(&hook_post);
	sleep_point();
	return (x);
}

static int
xg_vm_x_unmap_at(xg_vm_xmem_t resv, void *va, vm_size_t size)
{
	int slot = (int)atop((char *)va - resv->va), n = (int)atop(size);

	if (slot + n > resv->n)
		return (-1);
	sleep_point();
	pthread_mutex_lock(&M);
	for (int i = 0; i < n; i++)
		pte_set(resv, slot + i, -1);
	pthread_mutex_unlock(&M);
	return (0);
}

/* wires a page of a program; NULL when no program owns it */
static xg_vm_xmem_t
x_hold_user(int p)
{
	xg_vm_xmem_t x = xnew(X_HOLD, 1);
	bool ok;

	pthread_mutex_lock(&M);
	if ((ok = prog[p]))
		wired[p]++;
	pthread_mutex_unlock(&M);
	x->pg[0] = p;
	if (!ok) {
		k_free(x);
		return (NULL);
	}
	return (x);
}

/* a free page of RAM for the driver, with the VM system's own mapping (not counted in maps) */
static xg_vm_xmem_t
xg_vm_x_alloc(void **kva, unsigned long long *pa)
{
	xg_vm_xmem_t x = xnew(X_ALLOC, 1);
	int start = alloc_hint >= 0 ? alloc_hint : (int)(rnd() % NRAM), p = -1;
	int lim = alloc_hint >= 0 ? 1 : NRAM;

	pthread_mutex_lock(&M);
	for (int i = 0; i < lim && p < 0; i++) {
		int q = (start + i) % NRAM;

		if (!prog[q] && !drv[q] && wired[q] == 0)
			p = q;
	}
	if (p >= 0) {
		drv[p] = true;
		x->va = va_alloc(1);
		x->pg[0] = p;
	}
	pthread_mutex_unlock(&M);
	if (p < 0) {
		k_free(x);
		return (NULL);
	}
	*kva = x->va;
	*pa = ptoa(p);
	return (x);
}

static void
xg_vm_x_release(xg_vm_xmem_t x)
{
	if (x == NULL)
		return;
	if (x->magic != LIVE) {
		INC(late);
		return;
	}
	sleep_point();
	pthread_mutex_lock(&M);
	if (x->type == X_PHYS || x->type == X_RESV) {
		for (int i = 0; i < x->n; i++)
			if (x->pg[i] >= 0)
				maps[x->pg[i]]--;
	} else if (x->type == X_HOLD) {
		if (--wired[x->pg[0]] == 0)
			back_check(x->pg[0]);
	} else if (x->type == X_ALLOC) {
		drv[x->pg[0]] = false;
		back_check(x->pg[0]);
	}
	if (x->va != NULL)
		memset(&va_used[atop(x->va - va_base)], 0, (size_t)x->n);
	pthread_mutex_unlock(&M);
	k_free(x);
}

static bool
prog_take(int p)
{
	bool ok;

	pthread_mutex_lock(&M);
	if ((ok = !prog[p] && !drv[p] && wired[p] == 0))
		prog[p] = true;
	pthread_mutex_unlock(&M);
	return (ok);
}

static void
prog_exit(int p)
{
	pthread_mutex_lock(&M);
	if (prog[p]) {
		prog[p] = false;
		back_check(p);
	}
	pthread_mutex_unlock(&M);
}

static bool
drv_owns(int p)
{
	bool r;

	pthread_mutex_lock(&M);
	r = drv[p] || wired[p] > 0;
	pthread_mutex_unlock(&M);
	return (r);
}

static int
maps_of(int p)
{
	int r;

	pthread_mutex_lock(&M);
	r = maps[p];
	pthread_mutex_unlock(&M);
	return (r);
}

/* ---------------- driver structures and tables ---------------- */
enum { XG_RUN_PAGES, XG_RUN_KMEM, XG_RUN_FICT, XG_RUN_USER };
enum { XG_KM_PAGES, XG_KM_PMAP, XG_KM_DEV, XG_KM_KVA };
typedef struct vm_page {
	vm_paddr_t phys_addr;
	struct { int pat_mode; } md;
	u_int ref_count;
} *vm_page_t;
#define VM_PAGE_TO_PHYS(m) ((m)->phys_addr)
struct xg_vm_hold {
	volatile u_int refs;
	u_int npages;
	xg_vm_xmem_t xm;
};
struct xg_vm_run {
	vm_paddr_t pa;
	char *kva;
	u_long npages;
	int kind;
	u_int nlive;
	xg_vm_xmem_t xm;
	struct xg_vm_hold *hold;
	struct xg_vm_run *block, *next;
	u_int pins;		/* new */
	bool dying;		/* new */
	struct vm_page pages[];
};
struct xg_vm_sub {
	vm_offset_t va;
	int npages;
	xg_vm_xmem_t xm;
	struct xg_vm_sub *next;
};
struct xg_vm_kmap {
	vm_offset_t kva;
	vm_size_t size;
	int kind;
	vm_paddr_t pa;
	xg_vm_xmem_t xm;
	struct xg_vm_run *run;
	struct xg_vm_sub *subs;
	vm_paddr_t *pas;
	struct xg_vm_run **runs;	/* new */
	struct xg_vm_kmap *hnext;	/* model's table */
};
struct xg_vm_pmap {
	vm_paddr_t pa;
	void *kva;
	xg_vm_xmem_t xm;
	struct xg_vm_kmap *k;		/* new */
	struct xg_vm_pmap *next;	/* new */
	bool unowned;
};
struct xg_vm_vmap {
	void *va;
	xg_vm_xmem_t xm;
	struct xg_vm_run **runs;	/* new */
	unsigned int n;			/* new */
	LIST_ENTRY(xg_vm_vmap) link;
};
struct xg_vm_mag_slot {
	struct xg_vm_run *r;
	struct xg_vm_kmap *pk;
};
#define XG_VM_MAG_MAX 8
#define XG_VM_MAG_BATCH 4
#define KH 1024
static struct xg_vm_run *xg_vm_runs[NPAGES];
static struct xg_vm_pmap *xg_vm_pmaps[NPAGES];
static struct xg_vm_kmap *xg_vm_kmaps[KH];
static LIST_HEAD(, xg_vm_vmap) xg_vm_vmaps = LIST_HEAD_INITIALIZER(xg_vm_vmaps);
static struct xg_vm_mag_slot xg_vm_mag[XG_VM_MAG_MAX];
static volatile u_int xg_vm_mag_cnt, xg_vm_state = 2;
static volatile int xg_vm_pmap_count;
static u_int xg_vm_pmaps_unowned;
static volatile long xg_vm_npages, xg_vm_userptr_holds_live;
#define xg_vm_init() ((void)0)
#define xg_vm_mag_cap() ((u_int)XG_VM_MAG_MAX)
#define xg_vm_max_obj_pages() (1024L)
#define xg_vm_cache(m) ((int)(m))
#define XG_VM_CACHE_DEFAULT 0

static struct xg_vm_run *
run_lookup_le(vm_paddr_t pa)
{
	if (atop(pa) >= NPAGES)
		return (NULL);
	for (int i = (int)atop(pa); i >= 0; i--)
		if (xg_vm_runs[i] != NULL)
			return (xg_vm_runs[i]);
	return (NULL);
}

static int
run_tab_insert(struct xg_vm_run *r)
{
	if (xg_vm_runs[atop(r->pa)] != NULL)
		return (EBUSY);
	xg_vm_runs[atop(r->pa)] = r;
	return (0);
}

static int
pmap_tab_insert(struct xg_vm_pmap *p)
{
	if (xg_vm_pmaps[atop(p->pa)] != NULL)
		return (EBUSY);
	xg_vm_pmaps[atop(p->pa)] = p;
	return (0);
}

static struct xg_vm_kmap *
kmap_lookup(vm_offset_t kva)
{
	struct xg_vm_kmap *k = xg_vm_kmaps[atop(kva) % KH];

	while (k != NULL && k->kva != kva)
		k = k->hnext;
	return (k);
}

static int
kmap_tab_insert(struct xg_vm_kmap *k)
{
	if (kmap_lookup(k->kva) != NULL)
		return (EBUSY);
	k->hnext = xg_vm_kmaps[atop(k->kva) % KH];
	xg_vm_kmaps[atop(k->kva) % KH] = k;
	return (0);
}

static void
kmap_tab_remove(vm_offset_t kva)
{
	struct xg_vm_kmap **pp = &xg_vm_kmaps[atop(kva) % KH];

	while (*pp != NULL && (*pp)->kva != kva)
		pp = &(*pp)->hnext;
	if (*pp != NULL)
		*pp = (*pp)->hnext;
}
#define XG_VM_RUN_PCTRIE_LOOKUP_LE(t, pa) run_lookup_le(pa)
/* The model already has a direct slot per physical page for both kinds. */
#define xg_vm_user_slot(pa) (&xg_vm_runs[atop(pa)])
#define XG_VM_RUN_PCTRIE_LOOKUP(t, pa) (xg_vm_runs[atop(pa)])
#define XG_VM_RUN_PCTRIE_INSERT(t, r) run_tab_insert(r)
#define XG_VM_RUN_PCTRIE_REMOVE(t, pa) (xg_vm_runs[atop(pa)] = NULL)
#define XG_VM_PMAP_PCTRIE_LOOKUP(t, pa) (atop(pa) < NPAGES ? xg_vm_pmaps[atop(pa)] : NULL)
#define XG_VM_PMAP_PCTRIE_INSERT(t, p) pmap_tab_insert(p)
#define XG_VM_PMAP_PCTRIE_REMOVE(t, pa) (xg_vm_pmaps[atop(pa)] = NULL)
#define XG_VM_KMAP_PCTRIE_LOOKUP(t, va) kmap_lookup(va)
#define XG_VM_KMAP_PCTRIE_INSERT(t, k) kmap_tab_insert(k)
#define XG_VM_KMAP_PCTRIE_REMOVE(t, va) kmap_tab_remove(va)

/* from here to the #undef: the kernel's malloc, free and printf */
#define malloc(s, t, f) k_malloc(s, f)
#define free(p, t) k_free(p)
#define printf(...) k_printf(__VA_ARGS__)

/* ---------------- unchanged helpers (run_alloc and the hold condensed to one page) ---------------- */
static int
xg_vm_kmap_insert(struct xg_vm_kmap *k)
{
	int e;

	mtx_lock(&xg_vm_mtx);
	e = XG_VM_KMAP_PCTRIE_INSERT(&xg_vm_kmaps, k);
	mtx_unlock(&xg_vm_mtx);
	return (e);
}

static struct xg_vm_kmap *
xg_vm_kmap_take(vm_offset_t kva, int kind)
{
	struct xg_vm_kmap *k;

	mtx_lock(&xg_vm_mtx);
	k = XG_VM_KMAP_PCTRIE_LOOKUP(&xg_vm_kmaps, kva);
	if (k != NULL && k->kind == kind)
		XG_VM_KMAP_PCTRIE_REMOVE(&xg_vm_kmaps, kva);
	else
		k = NULL;
	mtx_unlock(&xg_vm_mtx);
	return (k);
}

static struct xg_vm_kmap *
xg_vm_kva_range(void *va, int count, const char *who)
{
	struct xg_vm_kmap *k = NULL;
	vm_offset_t a = (vm_offset_t)va;

	mtx_lock(&xg_vm_mtx);
	for (int i = 0; i < XMAX && k == NULL; i++)
		k = XG_VM_KMAP_PCTRIE_LOOKUP(&xg_vm_kmaps, a - ptoa(i));
	mtx_unlock(&xg_vm_mtx);
	if (k == NULL || k->kind != XG_KM_KVA || a + ptoa(count) > k->kva + k->size) {
		panic("%s: bad range %p", who, va);
		abort();
	}
	return (k);
}

static struct xg_vm_run *
xg_vm_run_new(u_long npages, int kind)
{
	struct xg_vm_run *r = malloc(sizeof(*r) + npages * sizeof(r->pages[0]), M_XGVM, M_WAITOK | M_ZERO);

	r->npages = npages;
	r->kind = kind;
	r->nlive = (u_int)npages;
	return (r);
}

static int
xg_vm_run_insert(struct xg_vm_run *r)
{
	int e;

	mtx_lock(&xg_vm_mtx);
	e = XG_VM_RUN_PCTRIE_INSERT(&xg_vm_runs, r);
	mtx_unlock(&xg_vm_mtx);
	return (e);
}

void xg_vm_mag_drain(void);

static void
xg_vm_hold_put(struct xg_vm_hold *h)
{
	if (h != NULL && atomic_fetchadd_int(&h->refs, -1) == 1) {
		atomic_subtract_long(&xg_vm_userptr_holds_live, 1);
		xg_vm_x_release(h->xm);
		free(h, M_XGVM);
	}
}

static struct xg_vm_run *
run_alloc(bool nokva)
{
	struct xg_vm_mag_slot s = { NULL, NULL };
	struct xg_vm_run *r;
	struct xg_vm_kmap *pk = NULL;
	unsigned long long pa = 0;
	void *kva = NULL;

	if (!nokva && atomic_load_acq_int(&xg_vm_mag_cnt) != 0) {
		mtx_lock(&xg_vm_mtx);
		if (xg_vm_mag_cnt > 0) {
			u_int next = xg_vm_mag_cnt - 1;

			s = xg_vm_mag[next];
			atomic_store_rel_int(&xg_vm_mag_cnt, next);
			memset(&s.r->pages[0], 0, sizeof(s.r->pages[0]));
			s.r->nlive = 1;
			s.r->pages[0].phys_addr = s.r->pa;
			if (XG_VM_RUN_PCTRIE_INSERT(&xg_vm_runs, s.r) != 0 ||
			    XG_VM_KMAP_PCTRIE_INSERT(&xg_vm_kmaps, s.pk) != 0)
				panic("magazine page 0x%lx is in a table", s.r->pa);
		}
		mtx_unlock(&xg_vm_mtx);
		if (s.r != NULL)
			return (s.r);
	}
	r = xg_vm_run_new(1, XG_RUN_PAGES);
	if ((r->xm = xg_vm_x_alloc(&kva, &pa)) == NULL) {
		free(r, M_XGVM);
		return (NULL);
	}
	r->pa = pa;
	r->kva = nokva ? NULL : kva;
	r->pages[0].phys_addr = pa;
	if (!nokva) {
		pk = malloc(sizeof(*pk), M_XGVM, M_NOWAIT | M_ZERO);
		pk->kva = (vm_offset_t)kva;
		pk->size = PAGE_SIZE;
		pk->kind = XG_KM_PAGES;
		pk->pa = pa;
		pk->run = r;
	}
	if (xg_vm_run_insert(r) != 0 || (pk != NULL && xg_vm_kmap_insert(pk) != 0))
		panic("new page 0x%llx is in a table", pa);
	atomic_add_long(&xg_vm_npages, 1);
	return (r);
}

static struct xg_vm_run *
run_hold(int p)
{
	struct xg_vm_hold *h = malloc(sizeof(*h), M_XGVM, M_WAITOK | M_ZERO);
	struct xg_vm_run *r;

	if ((h->xm = x_hold_user(p)) == NULL) {
		free(h, M_XGVM);
		return (NULL);
	}
	h->refs = 1;
	h->npages = 1;
	atomic_add_long(&xg_vm_userptr_holds_live, 1);
	r = xg_vm_run_new(1, XG_RUN_USER);
	r->pa = ptoa(p);
	r->hold = h;
	r->block = r;
	r->pages[0].phys_addr = r->pa;
	r->pages[0].ref_count = 1;
	if (xg_vm_run_insert(r) != 0) {
		free(r, M_XGVM);
		xg_vm_hold_put(h);
		return (NULL);
	}
	return (r);
}

static void
pmap_unmapdev(void *va, vm_size_t size __unused)
{
	struct xg_vm_kmap *k = xg_vm_kmap_take(trunc_page((vm_offset_t)va), XG_KM_DEV);

	if (k == NULL) {
		printf("xegfx: vm: pmap_unmapdev(%p) of an unknown mapping\n", va);
		return;
	}
	xg_vm_x_release(k->xm);
	free(k, M_XGVM);
}

static void
xg_vm_subs_drop(struct xg_vm_kmap *k, vm_offset_t va, int n)
{
	struct xg_vm_sub **pp, *s, *dead = NULL;

	mtx_lock(&xg_vm_mtx);
	for (pp = &k->subs; (s = *pp) != NULL;) {
		if (s->va >= va && s->va + ptoa(s->npages) <= va + ptoa(n)) {
			*pp = s->next;
			s->next = dead;
			dead = s;
		} else
			pp = &s->next;
	}
	mtx_unlock(&xg_vm_mtx);
	while ((s = dead) != NULL) {
		dead = s->next;
		xg_vm_x_release(s->xm);
		free(s, M_XGVM);
	}
}

static char xg_vm_zero_page[PAGE_SIZE] __aligned(PAGE_SIZE);
#define xg_vm_zero xg_vm_zero_page
static bool model_prenew;	/* SEQ 1 old only: the code before NEW */

/*OLD-BEGIN*/
static volatile u_long xg_vm_no_owner_count_old;

static void *
xg_vm_no_owner_old(vm_paddr_t pa, void *caller)
{
	if (atomic_fetchadd_long(&xg_vm_no_owner_count_old, 1) < 16)
		printf("xegfx: vm: page 0x%lx has no owner, not mapped (caller %p)\n", (u_long)trunc_page(pa), caller);
	return (xg_vm_zero + (pa & PAGE_MASK));
}

static void
xg_vm_run_destroy_old(struct xg_vm_run *r)
{
	struct xg_vm_kmap *k = NULL;
	struct xg_vm_pmap *pm = NULL;
	bool drain = false;

	mtx_lock(&xg_vm_mtx);
	if (r->kind == XG_RUN_PAGES) {
		k = XG_VM_KMAP_PCTRIE_LOOKUP(&xg_vm_kmaps, (vm_offset_t)r->kva);
		if (k != NULL && k->kind == XG_KM_PAGES)
			XG_VM_KMAP_PCTRIE_REMOVE(&xg_vm_kmaps, (vm_offset_t)r->kva);
		else
			k = NULL;
	} else if (r->kind == XG_RUN_USER) {
		pm = XG_VM_PMAP_PCTRIE_LOOKUP(&xg_vm_pmaps, r->pa);
		if (pm != NULL) {
			XG_VM_PMAP_PCTRIE_REMOVE(&xg_vm_pmaps, r->pa);
			atomic_subtract_int(&xg_vm_pmap_count, 1);
			k = XG_VM_KMAP_PCTRIE_LOOKUP(&xg_vm_kmaps, (vm_offset_t)pm->kva);
			if (k != NULL && k->kind == XG_KM_PMAP)
				XG_VM_KMAP_PCTRIE_REMOVE(&xg_vm_kmaps, (vm_offset_t)pm->kva);
			else
				k = NULL;
		}
	}
	XG_VM_RUN_PCTRIE_REMOVE(&xg_vm_runs, r->pa);
	if (r->kind == XG_RUN_PAGES && r->npages == 1 && k != NULL && r->xm != NULL && r->kva != NULL) {
		u_int mcap = xg_vm_mag_cap();
		long cap = xg_vm_max_obj_pages();
		long held = (long)atomic_load_acq_long(&xg_vm_npages);

		if (mcap > 0 && held < (cap * 7) / 8) {
			if (xg_vm_mag_cnt < mcap) {
				xg_vm_mag[xg_vm_mag_cnt].r = r;
				xg_vm_mag[xg_vm_mag_cnt].pk = k;
				atomic_store_rel_int(&xg_vm_mag_cnt, xg_vm_mag_cnt + 1);
				mtx_unlock(&xg_vm_mtx);
				return;
			}
		} else if (xg_vm_mag_cnt > 0) {
			drain = true;
		}
	}
	mtx_unlock(&xg_vm_mtx);
	if (k != NULL)
		free(k, M_XGVM);
	if (pm != NULL) {
		xg_vm_x_release(pm->xm);
		free(pm, M_XGVM);
	}
	if (r->kind == XG_RUN_USER) {
		struct xg_vm_hold *h = atomic_load_acq_ptr(&r->hold);

		xg_vm_hold_put(h);
		free(r, M_XGVM);
		return;
	}
	xg_vm_x_release(r->xm);
	if (r->kind != XG_RUN_FICT)
		atomic_subtract_long(&xg_vm_npages, (long)r->npages);
	free(r, M_XGVM);
	if (drain)
		xg_vm_mag_drain();
}

static __attribute__((noinline)) void *
xg_vm_phys_to_kva_old(vm_paddr_t pa)
{
	struct xg_vm_run *r;
	struct xg_vm_pmap *p, *n;
	struct xg_vm_kmap *k;
	vm_paddr_t page = trunc_page(pa);
	bool from_user;
	void *kva, *ret = NULL;

	xg_vm_init();
	mtx_lock(&xg_vm_mtx);
	r = XG_VM_RUN_PCTRIE_LOOKUP_LE(&xg_vm_runs, pa);
	if (r != NULL && pa >= r->pa + ptoa(r->npages))
		r = NULL;
	from_user = (r != NULL && r->kind == XG_RUN_USER);
	if (r != NULL && r->kva != NULL)
		ret = r->kva + (pa - r->pa);
	else if ((p = XG_VM_PMAP_PCTRIE_LOOKUP(&xg_vm_pmaps, page)) != NULL)
		ret = (char *)p->kva + (pa & PAGE_MASK);
	mtx_unlock(&xg_vm_mtx);
	if (ret != NULL)
		return (ret);
	if (!model_prenew && r == NULL && xg_vm_is_ram_old(page))
		return (xg_vm_no_owner_old(pa, __builtin_return_address(0)));
	if (curthread->td_critnest != 0 || xg_in_atomic()) {
		static volatile u_int crit_logs;
		if (atomic_fetchadd_int(&crit_logs, 1) < 8)
			printf("xegfx: vm: PHYS_TO_DMAP(0x%lx) skipped new map in critical/atomic context\n",
			    (u_long)pa);
		return (NULL);
	}
	n = malloc(sizeof(*n), M_XGVM, M_WAITOK | M_ZERO);
	k = malloc(sizeof(*k), M_XGVM, M_WAITOK | M_ZERO);
	if (n == NULL || k == NULL) {
		free(n, M_XGVM);
		free(k, M_XGVM);
		return (NULL);
	}
	if ((n->xm = xg_vm_x_map_phys(page, PAGE_SIZE, XG_VM_CACHE_DEFAULT, &kva)) == NULL) {
		free(n, M_XGVM);
		free(k, M_XGVM);
		panic("xegfx: vm: cannot map physical page 0x%lx", (u_long)page);
		return (NULL);	/* the model's panic returns */
	}
	n->pa = page;
	n->kva = kva;
	k->kva = (vm_offset_t)kva;
	k->size = PAGE_SIZE;
	k->kind = XG_KM_PMAP;
	k->pa = page;
	k->xm = NULL;
	mtx_lock(&xg_vm_mtx);
	p = XG_VM_PMAP_PCTRIE_LOOKUP(&xg_vm_pmaps, page);
	if (p == NULL) {
		bool still_alive = !from_user;
		if (from_user) {
			struct xg_vm_run *ur = XG_VM_RUN_PCTRIE_LOOKUP(&xg_vm_runs, page);
			still_alive = (ur != NULL && ur->kind == XG_RUN_USER);
		}
		if (still_alive && XG_VM_PMAP_PCTRIE_INSERT(&xg_vm_pmaps, n) == 0) {
			atomic_add_int(&xg_vm_pmap_count, 1);
			if (XG_VM_KMAP_PCTRIE_INSERT(&xg_vm_kmaps, k) == 0)
				k = NULL;
			p = n;
			n = NULL;
		}
	}
	if (p != NULL)
		ret = (char *)p->kva + (pa & PAGE_MASK);
	mtx_unlock(&xg_vm_mtx);
	free(k, M_XGVM);
	if (n != NULL) {
		xg_vm_x_release(n->xm);
		free(n, M_XGVM);
		if (ret == NULL && !from_user)
			panic("xegfx: vm: no memory to record the mapping of 0x%lx", (u_long)page);
	}
	return (ret);
}

static void *
pmap_mapdev_attr_old(vm_paddr_t pa, vm_size_t size, int mode)
{
	struct xg_vm_kmap *k;
	vm_paddr_t base = trunc_page(pa);
	vm_size_t len = round_page(pa + size) - base;
	void *kva;

	xg_vm_init();
	if ((k = malloc(sizeof(*k), M_XGVM, M_WAITOK | M_ZERO)) == NULL)
		return (NULL);
	k->xm = xg_vm_x_map_phys(base, len, xg_vm_cache((vm_memattr_t)mode), &kva);
	if (k->xm == NULL) {
		free(k, M_XGVM);
		return (NULL);
	}
	k->kva = (vm_offset_t)kva;
	k->size = len;
	k->kind = XG_KM_DEV;
	k->pa = base;
	if (xg_vm_kmap_insert(k) != 0) {
		xg_vm_x_release(k->xm);
		free(k, M_XGVM);
		return (NULL);
	}
	return ((char *)kva + (pa - base));
}

static void *
xg_vm_vmap_pa_old(const unsigned long long *pa, unsigned int n, int memattr)
{
	unsigned long long *rp, *rl;
	struct xg_vm_vmap *v;
	unsigned int i, nr = 0;
	void *va = NULL;

	if (n == 0)
		return (NULL);
	rp = malloc(n * sizeof(*rp), M_XGVM, M_WAITOK);
	rl = malloc(n * sizeof(*rl), M_XGVM, M_WAITOK);
	for (i = 0; i < n; i++) {
		if (nr > 0 && rp[nr - 1] + rl[nr - 1] == pa[i]) {
			rl[nr - 1] += PAGE_SIZE;
			continue;
		}
		rp[nr] = pa[i];
		rl[nr++] = PAGE_SIZE;
	}
	v = malloc(sizeof(*v), M_XGVM, M_WAITOK | M_ZERO);
	v->xm = xg_vm_x_map_kernel(rp, rl, nr, xg_vm_cache((vm_memattr_t)memattr), &va);
	free(rp, M_XGVM);
	free(rl, M_XGVM);
	if (v->xm == NULL) {
		free(v, M_XGVM);
		return (NULL);
	}
	if (nr > 1)
		for (i = 0; i < n; i++)
			(void)*(volatile uint8_t *)((char *)va + ptoa(i));
	v->va = va;
	mtx_lock(&xg_vm_mtx);
	LIST_INSERT_HEAD(&xg_vm_vmaps, v, link);
	mtx_unlock(&xg_vm_mtx);
	return (va);
}

static void
pmap_qenter_old(void *va, vm_page_t *ma, int count)
{
	struct xg_vm_kmap *k;
	struct xg_vm_sub *s;
	unsigned long long *pa;
	vm_offset_t base = (vm_offset_t)va;
	int i, j;

	if (count <= 0)
		return;
	k = xg_vm_kva_range(va, count, "pmap_qenter");
	pa = malloc((size_t)count * sizeof(*pa), M_XGVM, M_WAITOK);
	for (i = 0; i < count; i++)
		pa[i] = VM_PAGE_TO_PHYS(ma[i]);
	xg_vm_subs_drop(k, base, count);
	for (i = 0; i < count; i = j) {
		for (j = i + 1; j < count && ma[j]->md.pat_mode == ma[i]->md.pat_mode; j++)
			;
		s = malloc(sizeof(*s), M_XGVM, M_WAITOK | M_ZERO);
		s->va = base + ptoa(i);
		s->npages = j - i;
		s->xm = xg_vm_x_map_at(k->xm, (void *)s->va, &pa[i], (unsigned int)(j - i),
		    xg_vm_cache((vm_memattr_t)ma[i]->md.pat_mode));
		if (s->xm == NULL)
			panic("xegfx: vm: pmap_qenter could not map %d pages at %p", j - i, (void *)s->va);
		mtx_lock(&xg_vm_mtx);
		memcpy(&k->pas[atop(s->va - k->kva)], &pa[i], (size_t)(j - i) * sizeof(vm_paddr_t));
		s->next = k->subs;
		k->subs = s;
		mtx_unlock(&xg_vm_mtx);
	}
	free(pa, M_XGVM);
}
/*OLD-END*/

/* The functions under test, taken word for word from shim/src/fbsd/xg_vm.c by test_xg_vm_owner.sh */
#include "vm_owner_real.inc"

#undef malloc
#undef free
#undef printf

/* ---------------- tests ---------------- */
struct ops {
	void (*destroy)(struct xg_vm_run *);
	void *(*phys)(vm_paddr_t);
	void (*qenter)(void *, vm_page_t *, int);
	void *(*vmap)(const unsigned long long *, unsigned int, int);
	void *(*mapdev)(vm_paddr_t, vm_size_t, int);
};
static const struct ops ops_old = { xg_vm_run_destroy_old, xg_vm_phys_to_kva_old, pmap_qenter_old,
    xg_vm_vmap_pa_old, pmap_mapdev_attr_old };
static const struct ops ops_fixed = { xg_vm_run_destroy_fixed, xg_vm_phys_to_kva_fixed, pmap_qenter_fixed,
    xg_vm_vmap_pa_fixed, pmap_mapdev_attr_fixed };
static const struct ops *O;
static struct xg_vm_run *hr;
static int hp, bad;

static void
check(bool ok, const char *what)
{
	if (!ok) {
		printf("CHECK FAILED: %s\n", what);
		bad++;
	}
}

static void
h_destroy(void)
{
	O->destroy(hr);
}

static void
h_destroy_exit(void)
{
	O->destroy(hr);
	prog_exit(hp);
}

/* the page is destroyed, allocated again with a kva, and destroyed into the magazine */
static struct xg_vm_run *run_hold(int p);
static void *hook_va;
static struct xg_vm_run *hook_r2;
static void
h_replace_owner(void)
{
	O->destroy(hr);
	hook_r2 = run_hold(hp);	/* same page held again by a second program while still wired */
	hook_va = O->phys(ptoa(hp));
}
static void
h_magazine(void)
{
	O->destroy(hr);
	if ((hr = run_alloc(false)) != NULL)
		O->destroy(hr);
}

static struct xg_vm_run *
user_run(int p)
{
	struct xg_vm_run *r;

	if (!prog_take(p) || (r = run_hold(p)) == NULL) {
		printf("test setup failed for page %d\n", p);
		exit(2);
	}
	return (r);
}

static struct xg_vm_run *
pages_run(int p, bool nokva)
{
	struct xg_vm_run *r;

	alloc_hint = p;
	r = run_alloc(nokva);
	alloc_hint = -1;
	if (r == NULL) {
		printf("test setup failed for page %d\n", p);
		exit(2);
	}
	return (r);
}

static u_long
seq(int n, bool fixed)
{
	int p = n * 8 + (fixed ? 100 : 0), q = p + 1;
	unsigned long long pa = ptoa(p);
	struct xg_vm_run *r, *r2;
	vm_page_t m;
	void *va;

	O = fixed ? &ops_fixed : &ops_old;
	hp = p;
	__atomic_store_n(&faults, 0, __ATOMIC_RELAXED);
	switch (n) {
	case 1:
		check(prog_take(p), "seq 1 setup");
		model_prenew = !fixed;
		va = O->phys(pa);
		model_prenew = false;
		if (fixed)
			check(va == (void *)xg_vm_zero, "seq 1 gives the zero page");
		prog_exit(p);
		break;
	case 2:
		hr = user_run(p);
		hook_post = h_destroy_exit;
		O->phys(pa);
		break;
	case 3:
		hr = pages_run(p, true);
		hook_pre = h_destroy;
		O->phys(pa);
		check(prog_take(p), "seq 3: page is free again");
		prog_exit(p);
		break;
	case 4:
		hr = pages_run(p, true);
		alloc_hint = p;
		hook_pre = h_magazine;
		O->phys(pa);
		alloc_hint = -1;
		if (hr == NULL)
			O->destroy(pages_run(p, false));
		va = O->phys(pa);
		if (fixed)
			check(va == (void *)xg_vm_zero, "seq 4: magazine page is refused");
		xg_vm_mag_drain();
		break;
	case 5:
		r = user_run(p);
		m = &r->pages[0];
		va = kva_alloc(PAGE_SIZE);
		O->qenter(va, &m, 1);
		check(maps_of(p) == 1, "seq 5: qenter maps");
		O->destroy(r);
		prog_exit(p);
		if (fixed)
			check(drv_owns(p), "seq 5: owned while entered");
		pmap_qremove(va, 1);
		kva_free(va, PAGE_SIZE);
		break;
	case 6:
		hr = user_run(p);
		r2 = user_run(q);
		va = kva_alloc(PAGE_SIZE);
		m = &hr->pages[0];
		O->qenter(va, &m, 1);
		m = &r2->pages[0];
		hook_pre = h_destroy_exit;
		O->qenter(va, &m, 1);
		check(maps_of(q) == 1, "seq 6: new page is mapped");
		kva_free(va, PAGE_SIZE);
		O->destroy(r2);
		prog_exit(q);
		break;
	case 7:
		r = user_run(p);
		va = O->vmap(&pa, 1, 0);
		check(va != NULL && maps_of(p) == 1, "seq 7: vmap maps");
		O->destroy(r);
		prog_exit(p);
		if (fixed)
			check(drv_owns(p), "seq 7: owned while mapped");
		check(xg_vm_vunmap(va) == 0, "seq 7: vunmap");
		break;
	default:
		check(prog_take(p), "seq 8 setup");
		va = O->mapdev(pa, PAGE_SIZE, 0);
		prog_exit(p);
		if (va != NULL)
			pmap_unmapdev(va, PAGE_SIZE);
		break;
	}
	if (fixed)
		check(maps_of(p) == 0 && !drv_owns(p), "page is clean and given back at the end");
	return (GET(faults));
}

static void
print_counters(void)
{
	printf("counters:");
	for (int i = 0; i < XG_REF_N; i++)
		printf(" [%s]=%lu", xg_vm_refuse_name[i], atomic_load_acq_long(&xg_vm_refused[i]));
	printf("\n");
}

static void
common_checks(bool fixed)
{
	int d = fixed ? 231 : 230, p = fixed ? 210 : 200;
	struct xg_vm_run *r;
	u_long a;
	void *v;

	O = fixed ? &ops_fixed : &ops_old;
	v = O->phys(ptoa(d) + 5);
	check(v != NULL && O->phys(ptoa(d) + 5) == v, "device page repeats its kva");
	v = O->mapdev(ptoa(d) + 8, 16, 0);
	check(v != NULL && ((uintptr_t)v & PAGE_MASK) == 8, "mapdev of device memory");
	if (v != NULL)
		pmap_unmapdev(v, 16);
	r = pages_run(p, false);
	a = GET(allocs);
	check(O->phys(r->pa + 7) == (void *)(r->kva + 7), "hit gives the run's kva");
	check(GET(allocs) == a, "hit on a run allocates nothing");
	O->destroy(r);
	xg_vm_mag_drain();
	r = user_run(p + 1);
	v = O->phys(r->pa + 9);
	a = GET(allocs);
	check(v != NULL && O->phys(r->pa + 9) == v, "hit gives the lazy kva again");
	check(GET(allocs) == a, "hit on a lazy mapping allocates nothing");
	O->destroy(r);
	prog_exit(p + 1);
	check(maps_of(p + 1) == 0, "destroy removes the lazy mapping");
}

/* three faults that the second reader found: none of the eight sequences above shows them */
static void
reviewed_cases(void)
{
	unsigned long long pa = ptoa(212);
	struct xg_vm_run *r;
	vm_page_t m;
	void *va, *vm;
	u_int n = xg_vm_ndev_ranges;

	O = &ops_fixed;
	__atomic_store_n(&faults, 0, __ATOMIC_RELAXED);
	/* a page is mapped while nobody owns it, then a run with its own mapping gets it and gives it back */
	xg_vm_strict = 0;
	check(O->phys(ptoa(211)) != NULL && maps_of(211) == 1, "without strict a page without an owner is mapped");
	check(xg_vm_pmaps_unowned == 1, "and counted");
	O->destroy(pages_run(211, false));
	check(maps_of(211) == 0 && xg_vm_pmaps_unowned == 0, "the old mapping goes with the new owner");
	/* a page that waits in the magazine for its next owner is mapped, then the magazine is emptied */
	xg_vm_mag_drain();
	O->destroy(pages_run(213, false));
	check(xg_vm_mag_cnt == 1 && drv_owns(213), "a freed page waits in the magazine");
	check(O->phys(ptoa(213)) != NULL && xg_vm_pmaps_unowned == 1, "and is mapped there without an owner");
	xg_vm_mag_drain();
	check(maps_of(213) == 0 && xg_vm_pmaps_unowned == 0 && !drv_owns(213), "the mapping goes before the page");
	check(GET(faults) == 0, "no page went back to macOS while it was mapped");
	xg_vm_strict = 1;
	/* the table of device ranges covers a page that has an owner: the owner counts */
	xg_vm_add_dev_range(pa, PAGE_SIZE);
	r = user_run(212);
	m = &r->pages[0];
	va = kva_alloc(PAGE_SIZE);
	O->qenter(va, &m, 1);
	vm = O->vmap(&pa, 1, 0);
	check(maps_of(212) == 2, "an owned page in a device range is mapped");
	check(O->mapdev(pa, PAGE_SIZE, 0) == NULL, "but not as device memory");
	O->destroy(r);
	prog_exit(212);
	check(drv_owns(212), "and stays owned while it is mapped");
	pmap_qremove(va, 1);
	kva_free(va, PAGE_SIZE);
	check(xg_vm_vunmap(vm) == 0 && maps_of(212) == 0 && !drv_owns(212), "and is given back at the end");
	check(GET(faults) == 0, "no mapping of a page that went back to macOS");
	/* the GPU's own memory: Meteor Lake with 64 MB, then a GPU that does not answer */
	xg_vm_ndev_ranges = 0;
	check(xg_vm_add_stolen(0x8c800001ull, 0x8c000001ull, 0x2c0), "a GPU that answers");
	check(xg_vm_ndev_ranges == 2 && xg_vm_is_ram(0x8bffffff) && !xg_vm_is_ram(0x8c000000) && !xg_vm_is_ram(0x8c7fffff) &&
	    !xg_vm_is_ram(0x907fffff) && xg_vm_is_ram(0x90800000), "GPU memory: 8 MB for the page table, 64 MB behind it");
	check(!xg_vm_add_stolen(~0ull, ~0ull, ~0u), "a GPU that does not answer is asked again later");
	xg_vm_add_stolen(0, 0, 0);
	check(xg_vm_ndev_ranges == 2, "no range from a GPU that does not answer");
	xg_vm_ndev_ranges = 0;
	xg_vm_add_stolen(0x40000000, 0, 0xf1c0);
	check(!xg_vm_is_ram(0x407fffff) && xg_vm_is_ram(0x40800000), "GPU memory in steps of 4 MB");
	xg_vm_dev_ranges[0].start = ptoa(NRAM);
	xg_vm_dev_ranges[0].last = ~0ull;
	xg_vm_dev_ranges[n].start = xg_vm_dev_ranges[n].last = pa;	/* page 212 stays in the table */
	xg_vm_ndev_ranges = n + 1;
}

static int
do_cases(void)
{
	struct vm_page pg = { .phys_addr = ptoa(220) };
	vm_page_t m = &pg;
	unsigned long long pa = ptoa(220);
	void *va;

	for (int n = 1; n <= 8; n++) {
		u_long o = seq(n, false), f = seq(n, true);

		printf("SEQ %d old%s=%lu fixed=%lu\n", n, n == 1 ? "(pre-NEW)" : "", o, f);
		if (o == 0 || f != 0)
			bad++;
	}
	common_checks(false);
	common_checks(true);
	reviewed_cases();
	va = kva_alloc(PAGE_SIZE);
	pmap_qenter_fixed(va, &m, 1);
	check(maps_of(220) == 0, "qenter without owner maps nothing");
	kva_free(va, PAGE_SIZE);
	check(xg_vm_vmap_pa_fixed(&pa, 1, 0) == NULL && maps_of(220) == 0, "vmap without owner is refused");
	for (int i = 0; i < XG_REF_N; i++)
		check(atomic_load_acq_long(&xg_vm_refused[i]) > 0, xg_vm_refuse_name[i]);
	/* reviewer point 1: pinned owner dies, replacement owner records a pm, outer caller must be refused */
	O = &ops_fixed; for (hp = 180; hp < 200 && !prog_take(hp); hp++) ; hr = run_hold(hp); hook_post = h_replace_owner;
	va = xg_vm_phys_to_kva_fixed(ptoa(hp));
	check(va == (void *)xg_vm_zero, "competing insertion: lost owner gets zero page");
	check(hook_va != NULL && hook_va != (void *)xg_vm_zero, "competing insertion: new owner got its mapping");
	xg_vm_run_destroy_fixed(hook_r2); prog_exit(hp);
	check(maps_of(hp) == 0, "competing insertion: clean at end");
	print_counters();
	printf("panic=%lu late=%lu lock=%lu logs=%lu\n", GET(panics), GET(late), GET(lockbad), GET(logs));
	if (GET(panics) + GET(late) + GET(lockbad) != 0)
		bad++;
	printf("%s\n", bad ? "CASES FAILED" : "CASES OK");
	return (bad != 0);
}

/* ---------------- mixed load, repaired code only ---------------- */
#define NRECENT 64
static int stop, recent[NRECENT];
static struct vm_page load_pg[NPAGES];

static int
pick_page(void)		/* mostly a page that has, or just had, an owner */
{
	if (rnd() % 8 == 0)
		return ((int)(rnd() % NPAGES));
	if (rnd() % 4 == 0)
		return ((int)(rnd() % NRAM));
	return (__atomic_load_n(&recent[rnd() % NRECENT], __ATOMIC_RELAXED));
}

static void
thread_init(void *arg)
{
	tl_rng = 2654435769u * (uint32_t)((uintptr_t)arg + 1) | 1u;
	tl_delay = true;
}
#define RUNNING() (!__atomic_load_n(&stop, __ATOMIC_RELAXED))

static void *
t_owner(void *arg)
{
	struct xg_vm_run *run[16] = { NULL };
	int page[16];

	thread_init(arg);
	while (RUNNING()) {
		u_int i = rnd() % 16;

		INC(calls);
		if (run[i] == NULL) {
			page[i] = -1;
			if (rnd() % 2 == 0) {
				int p = (int)(rnd() % NRAM);

				if (!prog_take(p))
					continue;
				if ((run[i] = run_hold(p)) == NULL) {
					INC(panics);
					prog_exit(p);
					continue;
				}
				page[i] = p;
			} else if ((run[i] = run_alloc(rnd() % 2 == 0)) == NULL)
				continue;
			__atomic_store_n(&recent[rnd() % NRECENT], (int)atop(run[i]->pa), __ATOMIC_RELAXED);
		} else if (rnd() % 3 != 0) {
			if (xg_vm_phys_to_kva_fixed(run[i]->pa + 3) == NULL)
				INC(panics);
		} else {
			bool first = rnd() % 2 == 0;

			if (page[i] >= 0 && first)
				prog_exit(page[i]);
			xg_vm_run_destroy_fixed(run[i]);
			if (page[i] >= 0 && !first)
				prog_exit(page[i]);
			run[i] = NULL;
		}
	}
	for (int i = 0; i < 16; i++)
		if (run[i] != NULL) {
			xg_vm_run_destroy_fixed(run[i]);
			if (page[i] >= 0)
				prog_exit(page[i]);
		}
	return (NULL);
}

static void *
t_stale(void *arg)
{
	thread_init(arg);
	while (RUNNING()) {
		int p = pick_page();
		void *v;

		INC(calls);
		if (rnd() % 64 == 0)
			xg_vm_mag_drain();
		if (rnd() % 8 == 0) {
			v = pmap_mapdev_attr_fixed(ptoa(p), PAGE_SIZE, 0);
			if ((v != NULL) != (p >= NRAM))
				INC(panics);
			if (v != NULL)
				pmap_unmapdev(v, PAGE_SIZE);
		} else if (xg_vm_phys_to_kva_fixed(ptoa(p) + 1) == NULL)
			INC(panics);
	}
	return (NULL);
}

static void *
t_qenter(void *arg)
{
	char *va = NULL;

	thread_init(arg);
	while (RUNNING()) {
		int off = (int)(rnd() % 3), n = 1 + (int)(rnd() % 2);
		vm_page_t ma[2];

		INC(calls);
		if (va == NULL)
			va = kva_alloc(4 * PAGE_SIZE);
		for (int i = 0; i < n; i++)
			ma[i] = &load_pg[pick_page()];
		if (rnd() % 4 != 0)
			pmap_qenter_fixed(va + ptoa(off), ma, n);
		else
			pmap_qremove(va + ptoa(off), n);
		if (rnd() % 32 == 0) {
			kva_free(va, 4 * PAGE_SIZE);
			va = NULL;
		}
	}
	kva_free(va, 4 * PAGE_SIZE);
	return (NULL);
}

static void *
t_vmap(void *arg)
{
	void *held[4] = { NULL };

	thread_init(arg);
	while (RUNNING()) {
		u_int i = rnd() % 4, n = 1 + rnd() % 2;
		unsigned long long pa[2];

		INC(calls);
		if (held[i] != NULL) {
			if (xg_vm_vunmap(held[i]) != 0)
				INC(panics);
			held[i] = NULL;
			continue;
		}
		for (u_int j = 0; j < n; j++)
			pa[j] = ptoa(pick_page());
		held[i] = xg_vm_vmap_pa_fixed(pa, n, 0);
	}
	for (int i = 0; i < 4; i++)
		if (held[i] != NULL)
			xg_vm_vunmap(held[i]);
	return (NULL);
}

static int
do_load(int seconds)
{
	void *(*const fn[])(void *) = { t_owner, t_owner, t_owner, t_owner, t_stale, t_stale, t_stale,
	    t_qenter, t_qenter, t_vmap, t_vmap };
	enum { NT = sizeof(fn) / sizeof(fn[0]) };
	pthread_t t[NT];
	u_long stays = 0, before;

	for (int i = 0; i < NPAGES; i++)
		load_pg[i].phys_addr = ptoa(i);
	for (int i = 0; i < NT; i++)
		if (pthread_create(&t[i], NULL, fn[i], (void *)(uintptr_t)i) != 0)
			abort();
	for (int s = 0; s < seconds; s++) {
		before = GET(calls);
		sleep(1);
		if (GET(calls) == before) {
			printf("HANG: no call finished in second %d\n", s);
			fflush(stdout);
			_exit(3);
		}
	}
	__atomic_store_n(&stop, 1, __ATOMIC_RELAXED);
	for (int i = 0; i < NT; i++)
		pthread_join(t[i], NULL);
	xg_vm_mag_drain();
	for (int p = 0; p < NRAM; p++)
		if (maps[p] != 0 || wired[p] != 0 || drv[p] || prog[p] || xg_vm_runs[p] != NULL ||
		    xg_vm_pmaps[p] != NULL)
			stays++;
	if (xg_vm_npages != 0 || xg_vm_userptr_holds_live != 0)
		stays++;
	printf("LOAD calls=%lu faults=%lu stays=%lu panic=%lu late=%lu lock=%lu logs=%lu\n", GET(calls),
	    GET(faults), stays, GET(panics), GET(late), GET(lockbad), GET(logs));
	print_counters();
	return (GET(faults) + stays + GET(panics) + GET(late) + GET(lockbad) != 0);
}

/* ---------------- time of a normal hit ---------------- */
static double
hit_ns(void *(*f)(vm_paddr_t), vm_paddr_t pa)
{
	enum { N = 20000000 };
	struct timespec a, b;
	volatile uintptr_t sink = 0;

	clock_gettime(CLOCK_MONOTONIC, &a);
	for (int i = 0; i < N; i++)
		sink = (uintptr_t)f(pa + ((u_int)i & 63));
	clock_gettime(CLOCK_MONOTONIC, &b);
	(void)sink;
	return (((double)(b.tv_sec - a.tv_sec) * 1e9 + (double)(b.tv_nsec - a.tv_nsec)) / N);
}

static int
do_time(void)
{
	struct xg_vm_run *r = pages_run(10, false), *u = user_run(20);
	u_long a;

	xg_vm_phys_to_kva_fixed(u->pa);
	a = GET(allocs);
	for (int round = 0; round < 2; round++) {
		printf("run hit:  old %.2f ns", hit_ns(xg_vm_phys_to_kva_old, r->pa));
		printf("  fixed %.2f ns\n", hit_ns(xg_vm_phys_to_kva_fixed, r->pa));
		printf("lazy hit: old %.2f ns", hit_ns(xg_vm_phys_to_kva_old, u->pa));
		printf("  fixed %.2f ns\n", hit_ns(xg_vm_phys_to_kva_fixed, u->pa));
	}
	printf("allocations in the hits: %lu\n", GET(allocs) - a);
	return (GET(allocs) != a);
}

int
main(int argc, char **argv)
{
	pthread_mutexattr_t at;

	setvbuf(stdout, NULL, _IOLBF, 0);
	pthread_mutexattr_init(&at);
	pthread_mutexattr_settype(&at, PTHREAD_MUTEX_ERRORCHECK);
	pthread_mutex_init(&xg_vm_mtx, &at);
	xg_vm_add_dev_range(ptoa(NRAM), ~0ull - ptoa(NRAM) + 1);
	xg_vm_strict = 1;
	/* kernel addresses: readable, never written */
	va_base = mmap(NULL, VA_N * PAGE_SIZE, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
	if (va_base == MAP_FAILED) {
		perror("mmap");
		return (2);
	}
	if (argc < 2 || strcmp(argv[1], "cases") == 0)
		return (do_cases());
	if (strcmp(argv[1], "load") == 0)
		return (do_load(argc > 2 ? atoi(argv[2]) : 40));
	if (strcmp(argv[1], "time") == 0)
		return (do_time());
	fprintf(stderr, "usage: %s [cases | load <seconds> | time]\n", argv[0]);
	return (2);
}

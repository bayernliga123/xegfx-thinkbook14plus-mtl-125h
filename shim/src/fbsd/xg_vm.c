/*
 * XeGfx: FreeBSD VM pages, objects, pmap and kernel VA for drm-kmod and LinuxKPI on XNU (design: docs/xg_vm.md).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/malloc.h>
#include <sys/lock.h>
#include <sys/mutex.h>
#include <sys/rwlock.h>
#include <sys/sx.h>
#include <sys/proc.h>
#include <sys/refcount.h>
#include <sys/sleepqueue.h>
#include <sys/sglist.h>
#include <sys/fbio.h>
#include <machine/atomic.h>
#include <machine/cpufunc.h>

/* pctrie's lock-free (SMR) lookups are not used on XNU; the locked API below is FreeBSD's own code */
#define	_SYS_SMR_H_
#include <sys/_smr.h>
#include <sys/smr_types.h>
void xg_unimpl(const char *name) __dead2;
static inline void smr_enter(smr_t smr) { xg_unimpl("smr_enter (lock-free pctrie lookup)"); }
static inline void smr_exit(smr_t smr) { }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wimplicit-int-conversion"
#pragma clang diagnostic ignored "-Wconditional-uninitialized"
#include <kern/subr_pctrie.c>
#pragma clang diagnostic pop

/* machine/pmap.h inlines (invlpg, PCID) read per-CPU fields the shim has no use for; they are never called here */
#define	XG_PCPU_pcid_invlpg_workaround()	0
#define	XG_PCPU_zpcpu_offset()			0
#include <vm/vm.h>
#include <vm/vm_param.h>
#include <vm/pmap.h>
#include <vm/vm_extern.h>
#include <vm/vm_kern.h>
#include <vm/vm_map.h>
#include <vm/vm_object.h>
#include <vm/vm_page.h>
#include <vm/vm_pager.h>
#include <vm/vm_pageout.h>
#include <vm/vm_phys.h>
#include <vm/vm_radix.h>
#include <vm/swap_pager.h>
#include <vm/uma.h>
#include <dev/vt/vt.h>
#include "xg_vm_xnu.h"
#include "xg_pm_policy.h"
#include "xg_vmap.h"
#include "xg_xnu.h"

/* sys/param.h's ptoa keeps its argument's type: an int count of 2 GiB or more overflows (pmap_qremove, kva_free) */
#undef ptoa
#define	ptoa(x)		((unsigned long)(x) << PAGE_SHIFT)

static MALLOC_DEFINE(M_XGVM, "xgvm", "XeGfx VM shim");

/* ---- globals FreeBSD and LinuxKPI read directly ---- */
struct kva_layout_s kva_layout;
long physmem;
struct vm_object kernel_object_store;
struct proc *pageproc;		/* no page daemon: curproc is never pageproc */

static const struct pagerops xg_vm_nullpager;
/* no pager methods: inline helpers such as vm_pager_page_unswapped find NULL and do nothing */
const struct pagerops *pagertab[16] = { [0 ... 15] = &xg_vm_nullpager };

/* no vt(4): an empty console device whose framebuffer drm_os_freebsd may freeze and unfreeze */
static struct fb_info xg_vm_fb;
static struct vt_device xg_vm_vd = { .vd_softc = &xg_vm_fb };
struct vt_device *main_vd = &xg_vm_vd;

/* XNU x86_64 kernel VA and user VA limits */
#define	XG_VM_KM_LOW	0xffffff8000000000ul
#define	XG_VM_KM_HIGH	0xfffffffffffff000ul
#define	XG_VM_MAXUSER	0x00007ffffffff000ul

/*
 * Physical page runs. Every page the shim hands out lives in a run: one IOKit allocation (or a registered fictitious
 * range) with its struct vm_page array, so m + i is the next physical page as FreeBSD callers expect. Single-page USER runs
 * use an exact hash lookup, other runs use the physical range trie.
 */
#define	XG_RUN_PAGES	1	/* vm_page_alloc*: CPU access through the DMAP */
#define	XG_RUN_KMEM	2	/* kmem_alloc_contig: also has a kernel mapping */
#define	XG_RUN_FICT	3	/* vm_phys_fictitious_reg_range: device memory, no backing */
#define	XG_RUN_USER	4	/* one wired page of a process (vm_fault_quick_hold_pages, X5) */

/* one IOKit wiring of a user range; every page run made from it holds a reference, the last one unwires the range */
struct xg_vm_hold {
	volatile u_int	refs;
	u_int		npages;
	xg_vm_xmem_t	xm;
};

struct xg_vm_run {
	uint64_t	pa;		/* trie key */
	u_long		npages;
	volatile u_long	nlive;		/* pages, or USER runs left in the block (first run only) */
	int		kind;
	u_int		pins;
	bool		dying;
	union {
		xg_vm_xmem_t xm;
		struct xg_vm_run *block;	/* USER: independent of the hold after compaction */
	};
	char		*kva;		/* the IOKit allocation's kernel mapping */
	struct xg_vm_hold *hold;	/* USER */
	struct xg_vm_run *next;	/* USER hash chain */
	struct vm_page	pages[];
};

/* kernel VA the shim made: kmem_alloc_contig, pmap_mapdev_attr and kva_alloc ranges, keyed by address */
#define	XG_KM_KMEM	1
#define	XG_KM_DEV	2
#define	XG_KM_KVA	3
#define	XG_KM_PAGES	4	/* a page run's mapping: what PHYS_TO_DMAP returns for its pages */
#define	XG_KM_PMAP	5	/* a kept one-page mapping of a physical page the shim did not allocate */

struct xg_vm_sub {			/* one pmap_qenter mapping inside a kva_alloc range */
	struct xg_vm_sub *next;
	vm_offset_t	va;
	int		npages;
	xg_vm_xmem_t	xm;
};

struct xg_vm_kmap {
	uint64_t	kva;		/* trie key */
	vm_size_t	size;
	int		kind;
	vm_paddr_t	pa;		/* KMEM, DEV */
	xg_vm_xmem_t	xm;		/* allocation, mapping or reservation */
	struct xg_vm_run *run;		/* KMEM */
	vm_paddr_t	*pas;		/* KVA: page entered in each slot, 0 when empty */
	struct xg_vm_run **runs;	/* KVA: pinned run per slot */
	struct xg_vm_sub *subs;		/* KVA */
};

static struct mtx xg_vm_mtx;		/* both tries and the kva sub lists */
static struct pctrie xg_vm_runs;
static struct pctrie xg_vm_kmaps;
static struct sx xg_vm_devsx;		/* device pager objects by handle */
static TAILQ_HEAD(, vm_object) xg_vm_devobjs = TAILQ_HEAD_INITIALIZER(xg_vm_devobjs);
static volatile u_long xg_vm_npages;
static volatile u_long xg_vm_userptr_holds_live;
static volatile u_long xg_vm_userptr_overlaps;	/* pages the shim holds, for vm_free_count */
static volatile u_int xg_vm_state;	/* 0 cold, 1 initialising, 2 up */

/*
 * Bounded single-page recycle magazine for XG_RUN_PAGES runs (npages == 1, default cache).
 * Cached entries have already been removed from xg_vm_runs and xg_vm_kmaps (so no stale
 * PHYS_TO_VM_PAGE or VIRT_IN_DMAP hit is possible), retain their wired r->xm, and remain
 * counted in xg_vm_npages so total XNU-wired pages never exceed xg_vm_max_obj_pages().
 * Any memory pressure (>= 7/8 of cap, cap refusal, xg_vm_x_alloc OOM, vm_wait, or
 * vm_page_reclaim_contig) drains the magazine back to XNU immediately.
 */
#define	XG_VM_MAG_MAX	1024u		/* at most 4 MiB of recycled 4 KiB pages */
#define	XG_VM_MAG_BATCH	32u
struct xg_vm_mag_slot {
	struct xg_vm_run	*r;
	struct xg_vm_kmap	*pk;
};
static struct xg_vm_mag_slot xg_vm_mag[XG_VM_MAG_MAX];
static volatile u_int xg_vm_mag_cnt;

extern long xg_vm_override_max_pages;
long xg_vm_max_obj_pages(void);
void xg_vm_get_stats(uint64_t *out_used_bytes, uint64_t *out_cap_bytes, uint64_t *out_mag_bytes);
u_int xg_vm_mag_count(void);
void xg_vm_mag_drain(void);

static u_int
xg_vm_mag_cap(void)
{
	long cap = xg_vm_max_obj_pages();

	if (cap < 64)
		return (0);
	return ((u_int)MIN(cap / 32, (long)XG_VM_MAG_MAX));
}

u_int
xg_vm_mag_count(void)
{
	return (atomic_load_acq_int(&xg_vm_mag_cnt));
}

static void *
xg_vm_node_alloc(struct pctrie *ptree)
{
	void *n = malloc(pctrie_node_size(), M_XGVM, M_NOWAIT);

	if (n != NULL)
		pctrie_zone_init(n, 0, 0);
	return (n);
}

static void
xg_vm_node_free(struct pctrie *ptree, void *node)
{
	free(node, M_XGVM);
}

PCTRIE_DEFINE(XG_VM_RUN, xg_vm_run, pa, xg_vm_node_alloc, xg_vm_node_free);
PCTRIE_DEFINE(XG_VM_KMAP, xg_vm_kmap, kva, xg_vm_node_alloc, xg_vm_node_free);

/* physical page -> kept kernel mapping, for PHYS_TO_DMAP of pages outside the shim's runs */
struct xg_vm_pmap {
	uint64_t	pa;		/* trie key, page aligned */
	void		*kva;
	xg_vm_xmem_t	xm;
	struct xg_vm_kmap *k;
	struct xg_vm_pmap *next;
	bool		unowned;	/* RAM that no run had when it was mapped */
};
PCTRIE_DEFINE(XG_VM_PMAP, xg_vm_pmap, pa, xg_vm_node_alloc, xg_vm_node_free);
static struct pctrie xg_vm_pmaps;
static volatile u_int xg_vm_pmap_count;
static u_int xg_vm_pmaps_unowned;	/* xg_vm_mtx */

/* takes the lazy mapping of a page out of the tables and puts it on the list; xg_vm_mtx is held */
static struct xg_vm_pmap *
xg_vm_pmap_take(vm_paddr_t pa, struct xg_vm_pmap *dead)
{
	struct xg_vm_pmap *pm = XG_VM_PMAP_PCTRIE_LOOKUP(&xg_vm_pmaps, pa);

	if (pm == NULL)
		return (dead);
	XG_VM_PMAP_PCTRIE_REMOVE(&xg_vm_pmaps, pm->pa);
	atomic_subtract_int(&xg_vm_pmap_count, 1);
	xg_vm_pmaps_unowned -= pm->unowned;
	if (pm->k != NULL)
		XG_VM_KMAP_PCTRIE_REMOVE(&xg_vm_kmaps, (vm_offset_t)pm->kva);
	pm->next = dead;
	return (pm);
}

static void
xg_vm_pmaps_release(struct xg_vm_pmap *pm)
{
	struct xg_vm_pmap *next;

	for (; pm != NULL; pm = next) {
		next = pm->next;
		xg_vm_x_release(pm->xm);
		free(pm->k, M_XGVM);
		free(pm, M_XGVM);
	}
}

void
xg_vm_mag_drain(void)
{
	struct xg_vm_mag_slot batch[XG_VM_MAG_BATCH];

	if (atomic_load_acq_int(&xg_vm_state) != 2 ||
	    atomic_load_acq_int(&xg_vm_mag_cnt) == 0)
		return;
	for (;;) {
		struct xg_vm_pmap *dead = NULL;
		u_int n = 0;

		mtx_lock(&xg_vm_mtx);
		while (n < XG_VM_MAG_BATCH && xg_vm_mag_cnt > 0) {
			u_int next = xg_vm_mag_cnt - 1;

			batch[n] = xg_vm_mag[next];
			atomic_store_rel_int(&xg_vm_mag_cnt, next);
			/* a page in here has no owner, so it can have been mapped without one */
			if (xg_vm_pmaps_unowned != 0)
				dead = xg_vm_pmap_take(batch[n].r->pa, dead);
			n++;
		}
		mtx_unlock(&xg_vm_mtx);
		if (n == 0)
			break;
		xg_vm_pmaps_release(dead);
		for (u_int i = 0; i < n; i++) {
			xg_vm_x_release(batch[i].r->xm);
			free(batch[i].pk, M_XGVM);
			free(batch[i].r, M_XGVM);
		}
		atomic_subtract_long(&xg_vm_npages, n);
	}
}
bool xg_in_atomic(void);
static int xg_vm_kmap_insert(struct xg_vm_kmap *k);
static struct xg_vm_kmap *xg_vm_kmap_find_locked(vm_offset_t va);
static struct xg_vm_kmap *xg_vm_kmap_take(vm_offset_t kva, int kind);
void linux_free_pages(struct vm_page *page, unsigned int order);	/* LinuxKPI's struct page is vm_page */

/* object page tries (vm_radix.h) */
void *
vm_radix_node_alloc(struct pctrie *ptree)
{
	return (xg_vm_node_alloc(ptree));
}

void
vm_radix_node_free(struct pctrie *ptree, void *node)
{
	xg_vm_node_free(ptree, node);
}

static void
xg_vm_object_init(vm_object_t obj, objtype_t type, vm_pindex_t size)
{
	rw_init(&obj->lock, "vmobject");
	vm_radix_init(&obj->rtree);
	LIST_INIT(&obj->shadow_head);
	obj->type = type;
	obj->size = size;
	obj->ref_count = 1;
	obj->memattr = VM_MEMATTR_DEFAULT;
	switch (type) {
	case OBJT_DEVICE:
	case OBJT_SG:
		obj->flags = OBJ_FICTITIOUS | OBJ_UNMANAGED;
		break;
	case OBJT_MGTDEVICE:
		obj->flags = OBJ_FICTITIOUS;
		break;
	case OBJT_PHYS:
		obj->flags = OBJ_UNMANAGED;
		break;
	case OBJT_SWAP:
		obj->flags = OBJ_SWAP;
		break;
	default:
		obj->flags = 0;
		break;
	}
}

/* USER runs are always singletons. Keep them out of the range trie. Both use xg_vm_mtx. */
static struct xg_vm_run *xg_vm_user_none[1], **xg_vm_users = xg_vm_user_none;
static u_int xg_vm_user_shift;

static void
xg_vm_setup(void)
{
	mtx_init(&xg_vm_mtx, "xgvm", NULL, MTX_DEF);
	sx_init(&xg_vm_devsx, "xgvmdev");
	pctrie_init(&xg_vm_runs);
	pctrie_init(&xg_vm_kmaps);
	pctrie_init(&xg_vm_pmaps);
	/* no direct map: PHYS_TO_DMAP and friends are lookups (shim machine/vmparam.h, xg_vm_phys_to_kva) */
	kva_layout.dmap_low = 0;
	kva_layout.dmap_high = 0;
	kva_layout.km_low = XG_VM_KM_LOW;
	kva_layout.km_high = XG_VM_KM_HIGH;
	kva_layout.kva_min = XG_VM_KM_LOW;
	kva_layout.kva_max = XG_VM_KM_HIGH;
	physmem = (long)atop(xg_vm_x_memsize());
	{
		/* One bucket for 16 pages of RAM: neighbouring pages never share one. Without memory for it, one list does. */
		u_int shift = 12;
		struct xg_vm_run **table;

		while ((1l << shift) < physmem / 16)
			shift++;
		if ((table = malloc(sizeof(*table) << shift, M_XGVM, M_WAITOK | M_ZERO)) != NULL) {
			xg_vm_users = table;
			xg_vm_user_shift = shift;
		}
	}
	{
		uint64_t mem = xg_vm_x_memsize();
		uint64_t high = ((mem + ((1ull << 30) - 1)) & ~((1ull << 30) - 1)) + (4ull << 30);

		xg_vm_add_dev_range(high, ~0ull - high + 1);
	}
	xg_vm_object_init(&kernel_object_store, OBJT_PHYS, atop(XG_VM_KM_HIGH - XG_VM_KM_LOW));
}

/* idempotent; the kext start calls it, every entry point below checks it */
void
xg_vm_init(void)
{
	if (atomic_load_acq_int(&xg_vm_state) == 2)
		return;
	if (atomic_cmpset_int(&xg_vm_state, 0, 1)) {
		xg_vm_setup();
		atomic_store_rel_int(&xg_vm_state, 2);
		return;
	}
	while (atomic_load_acq_int(&xg_vm_state) != 2)
		cpu_spinwait();
}

static int
xg_vm_cache(vm_memattr_t ma)
{
	switch (ma) {
	case VM_MEMATTR_WRITE_COMBINING:
		return (XG_VM_CACHE_WC);
	case VM_MEMATTR_UNCACHEABLE:
	case VM_MEMATTR_WEAK_UNCACHEABLE:
		return (XG_VM_CACHE_UC);
	case VM_MEMATTR_WRITE_THROUGH:
		return (XG_VM_CACHE_WT);
	case VM_MEMATTR_WRITE_BACK:
		return (XG_VM_CACHE_WB);
	default:
		return (XG_VM_CACHE_DEFAULT);
	}
}

/* ---- busy lock and wiring (vm_page.c semantics, no page queues: nothing is ever paged out) ---- */
static void
xg_vm_wakeup(void *chan)
{
	sleepq_lock(chan);
	sleepq_broadcast(chan, SLEEPQ_SLEEP, 0, 0);
	sleepq_release(chan);
}

static bool
xg_vm_tryxbusy(vm_page_t m)
{
	return (atomic_cmpset_acq_int(&m->busy_lock, VPB_UNBUSIED, VPB_CURTHREAD_EXCLUSIVE) != 0);
}

static bool
xg_vm_trysbusy(vm_page_t m)
{
	u_int x = atomic_load_int(&m->busy_lock);

	for (;;) {
		if ((x & VPB_BIT_SHARED) == 0)
			return (false);
		if (atomic_fcmpset_acq_int(&m->busy_lock, &x, x + VPB_ONE_SHARER))
			return (true);
	}
}

static bool
xg_vm_trybusy(vm_page_t m, int allocflags)
{
	if ((allocflags & (VM_ALLOC_SBUSY | VM_ALLOC_IGN_SBUSY)) != 0)
		return (xg_vm_trysbusy(m));
	return (xg_vm_tryxbusy(m));
}

static void
xg_vm_sunbusy(vm_page_t m)
{
	u_int x = atomic_load_int(&m->busy_lock);

	for (;;) {
		if (VPB_SHARERS(x) > 1) {
			if (atomic_fcmpset_int(&m->busy_lock, &x, x - VPB_ONE_SHARER))
				return;
			continue;
		}
		if (atomic_fcmpset_rel_int(&m->busy_lock, &x, VPB_UNBUSIED)) {
			if ((x & VPB_BIT_WAITERS) != 0)
				xg_vm_wakeup(m);
			return;
		}
	}
}

static void
xg_vm_busy_release(vm_page_t m)
{
	if ((atomic_load_int(&m->busy_lock) & VPB_BIT_SHARED) != 0)
		xg_vm_sunbusy(m);
	else
		vm_page_xunbusy(m);
}

/* LinuxKPI trylock_page: i915 userptr put_pages takes it before set_page_dirty (N-270 hit the stub) */
int
vm_page_tryxbusy(vm_page_t m)
{
	return (xg_vm_tryxbusy(m));
}

void
vm_page_xunbusy_hard(vm_page_t m)
{
	atomic_store_rel_int(&m->busy_lock, VPB_UNBUSIED);
	xg_vm_wakeup(m);
}

static void
xg_vm_wire(vm_page_t m)
{
	atomic_add_int(&m->ref_count, 1);
}

/* _vm_page_busy_sleep: true when it slept (and dropped the object lock if locked) */
static bool
xg_vm_busy_sleep(vm_object_t obj, vm_page_t m, vm_pindex_t pindex, int allocflags, bool locked)
{
	bool xsleep = (allocflags & (VM_ALLOC_SBUSY | VM_ALLOC_IGN_SBUSY)) != 0;
	u_int x;

	if (atomic_load_int(&m->busy_lock) == VPB_UNBUSIED)
		return (false);
	sleepq_lock(m);
	x = atomic_load_int(&m->busy_lock);
	do {
		if (x == VPB_UNBUSIED || (xsleep && (x & VPB_BIT_SHARED) != 0) ||
		    m->object != obj || m->pindex != pindex) {
			sleepq_release(m);
			return (false);
		}
		if ((x & VPB_BIT_WAITERS) != 0)
			break;
	} while (!atomic_fcmpset_int(&m->busy_lock, &x, x | VPB_BIT_WAITERS));
	/*
	 * As _sleep does: assert the wait, drop the chain lock, then unlock. Releasing the object lock may take its own
	 * chain lock, which can be this one (same hash bucket); FreeBSD's turnstile and sleepqueue chains are separate.
	 */
	assert_wait(m, XG_THREAD_UNINT);
	sleepq_release(m);
	if (locked)
		VM_OBJECT_WUNLOCK(obj);
	thread_block(NULL);
	return (true);
}

bool
vm_page_busy_acquire(vm_page_t m, int allocflags)
{
	vm_object_t obj = atomic_load_ptr(&m->object);
	bool locked;

	for (;;) {
		if (xg_vm_trybusy(m, allocflags)) {
			if ((allocflags & VM_ALLOC_WIRED) != 0)
				xg_vm_wire(m);
			return (true);
		}
		if ((allocflags & VM_ALLOC_NOWAIT) != 0)
			return (false);
		/* VM_OBJECT_WOWNED without _rw_wowned, which the lock shim does not export */
		locked = obj != NULL && !(obj->lock.rw_lock & RW_LOCK_READ) &&
		    RW_OWNER(obj->lock.rw_lock) == (uintptr_t)curthread;
		if (xg_vm_busy_sleep(obj, m, m->pindex, allocflags, locked) && locked)
			VM_OBJECT_WLOCK(obj);
		if ((allocflags & VM_ALLOC_WAITFAIL) != 0)
			return (false);
	}
}

/* ---- page runs ---- */
static void
xg_vm_page_init(vm_page_t m, vm_paddr_t pa, vm_memattr_t ma)
{
	m->phys_addr = pa;
	m->a.queue = PQ_NONE;
	m->oflags = VPO_UNMANAGED;
	m->busy_lock = VPB_UNBUSIED;
	TAILQ_INIT(&m->md.pv_list);
	m->md.pat_mode = ma;
}

static struct xg_vm_run *
xg_vm_run_new(u_long npages, int kind)
{
	struct xg_vm_run *r;

	r = malloc(sizeof(*r) + npages * sizeof(struct vm_page), M_XGVM, M_NOWAIT | M_ZERO);
	if (r != NULL) {
		r->npages = npages;
		r->nlive = npages;
		r->kind = kind;
	}
	return (r);
}


static inline struct xg_vm_run **
xg_vm_user_bucket(vm_paddr_t pa)
{
	u_long pfn = atop(pa);

	return (&xg_vm_users[(pfn ^ (pfn >> xg_vm_user_shift)) & ((1ul << xg_vm_user_shift) - 1)]);
}

static struct xg_vm_run **
xg_vm_user_slot(vm_paddr_t pa)
{
	struct xg_vm_run **slot = xg_vm_user_bucket(pa);

	while (*slot != NULL && (*slot)->pa != pa)
		slot = &(*slot)->next;
	return (slot);
}

static struct xg_vm_run *
xg_vm_lookup(vm_paddr_t pa)
{
	struct xg_vm_run *r = *xg_vm_user_slot(trunc_page(pa));

	if (r != NULL)
		return (r);
	r = XG_VM_RUN_PCTRIE_LOOKUP_LE(&xg_vm_runs, pa);
	return (r != NULL && pa < r->pa + ptoa(r->npages) ? r : NULL);
}

static int
xg_vm_run_insert(struct xg_vm_run *r)
{
	struct xg_vm_run *prev;
	int error;

	mtx_lock(&xg_vm_mtx);
	prev = XG_VM_RUN_PCTRIE_LOOKUP_LE(&xg_vm_runs, r->pa + ptoa(r->npages) - 1);
	if (prev != NULL && prev->pa + ptoa(prev->npages) > r->pa)
		error = EBUSY;
	else
		error = XG_VM_RUN_PCTRIE_INSERT(&xg_vm_runs, r);
	/* From here on a pinner refuses these pages, so one pass finds every older user entry. */
	for (u_long i = 0; error == 0 && i < r->npages; ) {
		if (*xg_vm_user_slot(r->pa + ptoa(i)) != NULL) {
			XG_VM_RUN_PCTRIE_REMOVE(&xg_vm_runs, r->pa);
			error = EBUSY;
		} else if (++i % XG_VM_HOLD_CHUNK_PAGES == 0 && i < r->npages) {
			mtx_unlock(&xg_vm_mtx);
			mtx_lock(&xg_vm_mtx);
		}
	}
	mtx_unlock(&xg_vm_mtx);
	return (error);
}

static struct xg_vm_run *
xg_vm_run_find(vm_paddr_t pa)
{
	struct xg_vm_run *r;

	xg_vm_init();
	mtx_lock(&xg_vm_mtx);
	r = xg_vm_lookup(pa);
	mtx_unlock(&xg_vm_mtx);
	return (r);
}

static void
xg_vm_hold_put(struct xg_vm_hold *h)
{
	if (h != NULL && atomic_fetchadd_int(&h->refs, -1) == 1) {
		atomic_subtract_long(&xg_vm_userptr_holds_live, 1);
		xg_vm_x_release(h->xm);
		free(h, M_XGVM);
	}
}

void
xg_vm_get_userptr_diag(unsigned long long *out_holds, unsigned long long *out_overlaps)
{
	if (out_holds != NULL)
		*out_holds = (unsigned long long)atomic_load_acq_long(&xg_vm_userptr_holds_live);
	if (out_overlaps != NULL)
		*out_overlaps = (unsigned long long)atomic_load_acq_long(&xg_vm_userptr_overlaps);
}

int xg_vm_strict;

#define	XG_VM_DEV_MAX	16
struct xg_vm_dev_range {
	vm_paddr_t	start;
	vm_paddr_t	last;
};
static struct xg_vm_dev_range xg_vm_dev_ranges[XG_VM_DEV_MAX];
static volatile u_int xg_vm_ndev_ranges;
static volatile u_int xg_vm_dev_lock;

void
xg_vm_add_dev_range(unsigned long long pa, unsigned long long size)
{
	vm_paddr_t start, last;
	u_int n;

	if (size == 0)
		return;
	start = trunc_page((vm_paddr_t)pa);
	if ((vm_paddr_t)pa > ~(vm_paddr_t)0 - (vm_paddr_t)(size - 1))
		last = ~(vm_paddr_t)0;
	else
		last = ((vm_paddr_t)pa + (vm_paddr_t)(size - 1)) | (vm_paddr_t)PAGE_MASK;
	while (!atomic_cmpset_acq_int(&xg_vm_dev_lock, 0, 1))
		cpu_spinwait();
	n = xg_vm_ndev_ranges;
	for (u_int i = 0; i < n; i++) {
		if (start >= xg_vm_dev_ranges[i].start && last <= xg_vm_dev_ranges[i].last) {
			atomic_store_rel_int(&xg_vm_dev_lock, 0);
			return;
		}
	}
	if (n < XG_VM_DEV_MAX) {
		xg_vm_dev_ranges[n].start = start;
		xg_vm_dev_ranges[n].last = last;
		atomic_store_rel_int(&xg_vm_ndev_ranges, n + 1);
	}
	atomic_store_rel_int(&xg_vm_dev_lock, 0);
	if (n >= XG_VM_DEV_MAX)
		printf("xegfx: vm: no room for the device range 0x%lx-0x%lx\n", (u_long)start, (u_long)last);
}

/*
 * The part of the RAM that the firmware gave to the GPU: macOS never owns it, and on Meteor Lake i915 maps it by its
 * address (i915_direct_stolen_access). Takes the values of the registers DSMBASE, GSMBASE and GGC.
 */
bool
xg_vm_add_stolen(unsigned long long dsm, unsigned long long gsm, unsigned int ggc)
{
	unsigned int gms = (ggc >> 8) & 0xff, ggms = (ggc >> 6) & 3;

	if ((unsigned int)dsm == ~0u || (unsigned int)gsm == ~0u || ggc == ~0u)
		return (false);		/* the GPU does not answer */
	dsm &= ~0xfffffull;
	gsm &= ~0xfffffull;
	if (dsm != 0)
		xg_vm_add_dev_range(dsm, (unsigned long long)(gms < 0xf0 ? gms * 32 : (gms - 0xf0 + 1) * 4) << 20);
	if (gsm != 0 && ggms != 0)
		xg_vm_add_dev_range(gsm, 1ull << (20 + ggms));
	return (true);
}

void
xg_vm_add_opregion(unsigned long long asls)
{
	unsigned long long base, off, map_len;
	xg_vm_xmem_t xm;
	void *kva = NULL;

	if (asls == 0 || asls == ~0u)
		return;
	xg_vm_add_dev_range(asls, 2 * PAGE_SIZE);
	base = trunc_page((vm_paddr_t)asls);
	off = asls - base;
	map_len = round_page(off + 2 * PAGE_SIZE);
	xm = xg_vm_x_map_phys(base, map_len, XG_VM_CACHE_DEFAULT, &kva);
	if (xm == NULL)
		return;
	if (kva != NULL) {
		const uint8_t *p = (const uint8_t *)kva + off;
		uint32_t kb, mboxes, rvds;
		uint64_t rvda;

		if (memcmp(p, "IntelGraphicsMem", 16) == 0) {
			uint8_t minor = p[0x16], major = p[0x17];

			memcpy(&kb, p + 0x10, sizeof(kb));
			if (kb > 8 && kb <= 1024)
				xg_vm_add_dev_range(asls, (unsigned long long)kb << 10);
			memcpy(&mboxes, p + 0x58, sizeof(mboxes));
			if ((mboxes & (1u << 2)) != 0 && major >= 2) {
				memcpy(&rvda, p + 0x3ba, sizeof(rvda));
				memcpy(&rvds, p + 0x3c2, sizeof(rvds));
				if (rvda != 0 && rvds != 0 && rvds <= (1u << 20)) {
					if (major > 2 || (major == 2 && minor >= 1))
						rvda += asls;
					xg_vm_add_dev_range(rvda, rvds);
				}
			}
		}
	}
	xg_vm_x_release(xm);
}

enum { XG_REF_PHYS, XG_REF_LOST, XG_REF_QENTER, XG_REF_VMAP, XG_REF_MAPDEV, XG_REF_N };
static const char *const xg_vm_refuse_name[XG_REF_N] = {
	"PHYS_TO_DMAP without owner", "PHYS_TO_DMAP lost its owner", "pmap_qenter", "vmap", "pmap_mapdev"
};
static volatile u_long xg_vm_refused[XG_REF_N];
static char xg_vm_zero_page[PAGE_SIZE] __aligned(PAGE_SIZE);

static bool
xg_vm_is_ram(vm_paddr_t pa)
{
	u_int n = atomic_load_acq_int(&xg_vm_ndev_ranges);

	for (u_int i = 0; i < n; i++)
		if (pa >= xg_vm_dev_ranges[i].start && pa <= xg_vm_dev_ranges[i].last)
			return (false);
	return (true);
}

static void
xg_vm_refuse(int why, vm_paddr_t pa, void *caller)
{
	if (atomic_fetchadd_long(&xg_vm_refused[why], 1) < 16)
		printf("xegfx: vm: %s: page 0x%lx not mapped (caller %p)\n", xg_vm_refuse_name[why],
		    (u_long)trunc_page(pa), caller);
}

static void
xg_vm_note_unowned(int why, vm_paddr_t pa, void *caller)
{
	if (atomic_fetchadd_long(&xg_vm_refused[XG_REF_PHYS], 1) < 16)
		printf("xegfx: vm: %s: page 0x%lx mapped without owner (caller %p)\n",
		    why == XG_REF_PHYS ? "PHYS_TO_DMAP" : xg_vm_refuse_name[why], (u_long)trunc_page(pa), caller);
}

void
xg_vm_diag(char *buf, unsigned long len)
{
	snprintf(buf, len, "pmaps %u without_owner %lu lost_owner %lu qenter %lu vmap %lu mapdev %lu",
	    atomic_load_acq_int(&xg_vm_pmap_count),
	    atomic_load_acq_long(&xg_vm_refused[XG_REF_PHYS]),
	    atomic_load_acq_long(&xg_vm_refused[XG_REF_LOST]),
	    atomic_load_acq_long(&xg_vm_refused[XG_REF_QENTER]),
	    atomic_load_acq_long(&xg_vm_refused[XG_REF_VMAP]),
	    atomic_load_acq_long(&xg_vm_refused[XG_REF_MAPDEV]));
}

static void
xg_vm_user_put(struct xg_vm_run *r)
{
	struct xg_vm_run *block = r->block;

	xg_vm_hold_put((struct xg_vm_hold *)atomic_load_acq_ptr((volatile uintptr_t *)&r->hold));
	if (atomic_fetchadd_long(&block->nlive, -1) == 1)
		free(block, M_XGVM);
}

/* Drops one pin; the last one of a destroyed run gives its pages back. May sleep. */
static void
xg_vm_run_unpin(struct xg_vm_run *r)
{
	bool last;

	if (r == NULL)
		return;
	mtx_lock(&xg_vm_mtx);
	last = (--r->pins == 0 && r->dying);
	mtx_unlock(&xg_vm_mtx);
	if (!last)
		return;
	if (r->kind == XG_RUN_USER) {
		xg_vm_user_put(r);
		return;
	}
	xg_vm_x_release(r->xm);
	if (r->kind != XG_RUN_FICT)
		atomic_subtract_long(&xg_vm_npages, (long)r->npages);
	free(r, M_XGVM);
}

/*
 * With xg_vm_mtx held: the run that keeps this page, NULL for device memory and for RAM that no run has (*unowned).
 * A run counts whatever the table of device ranges says about its address.
 */
static struct xg_vm_run *
xg_vm_owner(vm_paddr_t pa, bool *unowned)
{
	struct xg_vm_run *r = xg_vm_lookup(pa);

	*unowned = (r == NULL && xg_vm_is_ram(pa));
	return (r != NULL && r->kind == XG_RUN_FICT ? NULL : r);
}

/* Pins the live run of every RAM page, all or none. Device pages need no owner: runs[i] is NULL. */
static bool
xg_vm_pin_pages(const unsigned long long *pa, int n, struct xg_vm_run **runs, int why, void *caller)
{
	vm_paddr_t unowned_pa = 0;
	bool strict = atomic_load_acq_int((volatile u_int *)&xg_vm_strict) != 0;
	bool none, unowned = false;
	int i;

	mtx_lock(&xg_vm_mtx);
	for (i = 0; i < n; i++) {
		runs[i] = xg_vm_owner(pa[i], &none);
		if (none && strict)
			break;
		if (none && !unowned) {
			unowned = true;
			unowned_pa = pa[i];
		}
		if (runs[i] != NULL)
			runs[i]->pins++;
	}
	mtx_unlock(&xg_vm_mtx);
	if (i == n) {
		if (unowned)
			xg_vm_note_unowned(why, unowned_pa, caller);
		return (true);
	}
	xg_vm_refuse(why, pa[i], caller);
	while (--i >= 0)
		xg_vm_run_unpin(runs[i]);
	return (false);
}

static void
xg_vm_run_destroy(struct xg_vm_run *r)
{
	struct xg_vm_kmap *k = NULL;
	struct xg_vm_pmap *dead = NULL;
	bool drain = false;

	mtx_lock(&xg_vm_mtx);
	if (r->kind == XG_RUN_PAGES) {
		k = XG_VM_KMAP_PCTRIE_LOOKUP(&xg_vm_kmaps, (vm_offset_t)r->kva);
		if (k != NULL && k->kind == XG_KM_PAGES)
			XG_VM_KMAP_PCTRIE_REMOVE(&xg_vm_kmaps, (vm_offset_t)r->kva);
		else
			k = NULL;
	}
	/*
	 * A run without its own mapping can have lazy ones, and any run can have one that was made before the page had
	 * an owner. Those of device memory stay.
	 */
	if (r->kind != XG_RUN_FICT && (r->kva == NULL || xg_vm_pmaps_unowned != 0)) {
		for (u_long i = 0; i < r->npages; i++)
			dead = xg_vm_pmap_take(r->pa + ptoa(i), dead);
	}
	if (r->kind == XG_RUN_USER)
		*xg_vm_user_slot(r->pa) = r->next;
	else
		XG_VM_RUN_PCTRIE_REMOVE(&xg_vm_runs, r->pa);
	if (r->kind == XG_RUN_PAGES && r->npages == 1 && k != NULL && r->xm != NULL && r->kva != NULL &&
	    r->pins == 0 && dead == NULL) {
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
	r->dying = true;
	r->pins++;	/* our own, until the lazy mappings are gone */
	mtx_unlock(&xg_vm_mtx);
	free(k, M_XGVM);
	xg_vm_pmaps_release(dead);
	xg_vm_run_unpin(r);
	if (drain)
		xg_vm_mag_drain();
}

/* physmask for IOBufferMemoryDescriptor: the address bits allowed under high, low bits cleared for alignment */
static uint64_t
xg_vm_physmask(vm_paddr_t high, u_long alignment)
{
	uint64_t mask;

	/* the largest 2^n - 1 not above high; the exact limit is checked after the allocation */
	if (high == ~(vm_paddr_t)0 || ((high + 1) & high) == 0)
		mask = high;
	else
		mask = (1ull << (flsll(high + 1) - 1)) - 1;
	if (alignment > PAGE_SIZE)
		mask &= ~((uint64_t)alignment - 1);
	return (mask & ~(uint64_t)PAGE_MASK);
}

/* one contiguous IOKit allocation, checked against FreeBSD's low/high/boundary limits */
static struct xg_vm_run *
xg_vm_run_alloc(u_long npages, vm_paddr_t low, vm_paddr_t high, u_long alignment, vm_paddr_t boundary,
    vm_memattr_t ma, int kind, void **kvap)
{
	struct xg_vm_run *r;
	struct xg_vm_kmap *pk = NULL;
	unsigned long long pa;
	void *kva;
	vm_size_t size = ptoa(npages);
	u_long i;

	xg_vm_init();
	if (npages == 0 || (alignment & (alignment - 1)) != 0 || (boundary & (boundary - 1)) != 0)
		return (NULL);
	if (npages == 1 && kind == XG_RUN_PAGES && low == 0 && high == ~(vm_paddr_t)0 &&
	    alignment <= PAGE_SIZE && boundary == 0 && atomic_load_acq_int(&xg_vm_mag_cnt) != 0) {
		struct xg_vm_mag_slot s = { NULL, NULL };

		mtx_lock(&xg_vm_mtx);
		if (xg_vm_mag_cnt > 0) {
			u_int next = xg_vm_mag_cnt - 1;

			s = xg_vm_mag[next];
			atomic_store_rel_int(&xg_vm_mag_cnt, next);
			memset(&s.r->pages[0], 0, sizeof(s.r->pages[0]));
			s.r->nlive = 1;
			xg_vm_page_init(&s.r->pages[0], s.r->pa, VM_MEMATTR_DEFAULT);
			if (*xg_vm_user_slot(s.r->pa) != NULL || XG_VM_RUN_PCTRIE_INSERT(&xg_vm_runs, s.r) != 0) {
				xg_vm_mag[xg_vm_mag_cnt] = s;
				atomic_store_rel_int(&xg_vm_mag_cnt, xg_vm_mag_cnt + 1);
				s.r = NULL;
			} else if (XG_VM_KMAP_PCTRIE_INSERT(&xg_vm_kmaps, s.pk) != 0) {
				XG_VM_RUN_PCTRIE_REMOVE(&xg_vm_runs, s.r->pa);
				xg_vm_mag[xg_vm_mag_cnt] = s;
				atomic_store_rel_int(&xg_vm_mag_cnt, xg_vm_mag_cnt + 1);
				s.r = NULL;
			}
		}
		mtx_unlock(&xg_vm_mtx);
		if (s.r != NULL) {
			if (kvap != NULL)
				*kvap = s.r->kva;
			return (s.r);
		}
	}
	if ((r = xg_vm_run_new(npages, kind)) == NULL)
		return (NULL);
	r->xm = xg_vm_x_alloc(size, xg_vm_physmask(high, alignment), kind == XG_RUN_KMEM ? xg_vm_cache(ma) :
	    XG_VM_CACHE_DEFAULT, &kva, &pa);
	if (r->xm == NULL && atomic_load_acq_int(&xg_vm_mag_cnt) != 0) {
		xg_vm_mag_drain();
		r->xm = xg_vm_x_alloc(size, xg_vm_physmask(high, alignment), kind == XG_RUN_KMEM ? xg_vm_cache(ma) :
		    XG_VM_CACHE_DEFAULT, &kva, &pa);
	}
	if (r->xm == NULL)
		goto fail;
	if (pa < low || pa + size - 1 > high || (alignment > 1 && (pa & (alignment - 1)) != 0) ||
	    (boundary != 0 && (pa & ~(boundary - 1)) != ((pa + size - 1) & ~(boundary - 1)))) {
		printf("xegfx: vm: %lu pages at 0x%llx miss [0x%lx, 0x%lx] align 0x%lx boundary 0x%lx\n", npages,
		    pa, (u_long)low, (u_long)high, alignment, (u_long)boundary);
		goto fail;
	}
	r->pa = pa;
	r->kva = kva;
	/* page runs take their attribute after zeroing (pmap_page_set_memattr), kmem runs are mapped with it */
	for (i = 0; i < npages; i++)
		xg_vm_page_init(&r->pages[i], pa + ptoa(i), kind == XG_RUN_KMEM ? ma : VM_MEMATTR_DEFAULT);
	if (kind == XG_RUN_PAGES) {
		/* the run's mapping, so DMAP_TO_PHYS and VIRT_IN_DMAP find its pages' addresses */
		if ((pk = malloc(sizeof(*pk), M_XGVM, M_NOWAIT | M_ZERO)) == NULL)
			goto fail;
		pk->kva = (uint64_t)kva;
		pk->size = size;
		pk->kind = XG_KM_PAGES;
		pk->pa = pa;
		pk->run = r;
	}
	if (xg_vm_run_insert(r) != 0)
		goto fail;
	if (pk != NULL && xg_vm_kmap_insert(pk) != 0) {
		mtx_lock(&xg_vm_mtx);
		XG_VM_RUN_PCTRIE_REMOVE(&xg_vm_runs, r->pa);
		mtx_unlock(&xg_vm_mtx);
		goto fail;
	}
	atomic_add_long(&xg_vm_npages, npages);
	if (kvap != NULL)
		*kvap = kva;
	return (r);
fail:
	free(pk, M_XGVM);
	xg_vm_x_release(r->xm);
	free(r, M_XGVM);
	return (NULL);
}

static void
xg_vm_page_release(vm_page_t m)
{
	struct xg_vm_run *r = xg_vm_run_find(m->phys_addr);

	if (r == NULL)
		panic("xegfx: vm: free of page %p (pa 0x%lx) the shim does not own", m, (u_long)m->phys_addr);
	if (r->kind == XG_RUN_FICT)
		return;
	if (r->kind == XG_RUN_USER || atomic_fetchadd_long(&r->nlive, -1) == 1)
		xg_vm_run_destroy(r);
}

static void
xg_vm_zero(vm_page_t m)
{
	memset(PHYS_TO_DMAP(VM_PAGE_TO_PHYS(m)), 0, PAGE_SIZE);
}

vm_page_t
PHYS_TO_VM_PAGE(vm_paddr_t pa)
{
	struct xg_vm_run *r = xg_vm_run_find(pa);

	return (r == NULL ? NULL : &r->pages[atop(pa - r->pa)]);
}

vm_page_t
vm_page_alloc_noobj_contig_domain(int domain, int req, u_long npages, vm_paddr_t low, vm_paddr_t high,
    u_long alignment, vm_paddr_t boundary, vm_memattr_t memattr)
{
	struct xg_vm_run *r;
	u_long i;

	for (;;) {
		r = xg_vm_run_alloc(npages, low, high, MAX(alignment, PAGE_SIZE), boundary, memattr, XG_RUN_PAGES,
		    NULL);
		if (r != NULL)
			break;
		if ((req & (VM_ALLOC_WAITOK | VM_ALLOC_WAITFAIL)) == 0)
			return (NULL);
		vm_wait(NULL);
		if ((req & VM_ALLOC_WAITFAIL) != 0)
			return (NULL);
	}
	for (i = 0; i < npages; i++) {
		vm_page_t m = &r->pages[i];

		if ((req & VM_ALLOC_WIRED) != 0)
			m->ref_count = 1;
		if ((req & VM_ALLOC_NOFREE) != 0)
			m->flags |= PG_NOFREE;
		if ((req & VM_ALLOC_ZERO) != 0) {
			memset(r->kva + ptoa(i), 0, PAGE_SIZE);
			m->flags |= PG_ZERO;
		}
		if (memattr != VM_MEMATTR_DEFAULT)
			pmap_page_set_memattr(m, memattr);
	}
	return (&r->pages[0]);
}

vm_page_t
vm_page_alloc_noobj_contig(int req, u_long npages, vm_paddr_t low, vm_paddr_t high, u_long alignment,
    vm_paddr_t boundary, vm_memattr_t memattr)
{
	return (vm_page_alloc_noobj_contig_domain(0, req, npages, low, high, alignment, boundary, memattr));
}

vm_page_t
vm_page_alloc_noobj(int req)
{
	return (vm_page_alloc_noobj_contig_domain(0, req, 1, 0, ~(vm_paddr_t)0, PAGE_SIZE, 0,
	    VM_MEMATTR_DEFAULT));
}

/* nothing the shim could evict to make a contiguous run: drain recycle cache and report a shortage */
int
vm_page_reclaim_contig(int req, u_long npages, vm_paddr_t low, vm_paddr_t high, u_long alignment,
    vm_paddr_t boundary)
{
	xg_vm_mag_drain();
	return (ENOMEM);
}

/* XNU frees memory on its own schedule; drain any cached pages first and give it a tick */
void
vm_wait(vm_object_t obj)
{
	xg_vm_mag_drain();
	pause("vmwait", hz / 100 + 1);
}

/*
 * Hard wired-page ceiling for GEM shmem/swap object allocations (3/8 of physical RAM = 6.0 GiB on 16 GiB RAM).
 * Every XeGfx page is wired in XNU plus ~21% IOKit/VM.map.entries/kalloc metadata, so capping GEM object pages at
 * 3/8 of RAM (~7.25 GiB total XeGfx wired) leaves >= 5 GiB of pageable RAM for WindowServer and macOS.
 * Optional xegfx_vram_mb=<MB> boot-arg sets xg_vm_override_max_pages, clamped to [1024 MiB .. 5/8 physmem].
 * Critical non-object allocations (GuC/ring/IRQ kmem_alloc_contig & linux_alloc_pages) are never gated by this cap.
 */
long xg_vm_override_max_pages = 0;

long
xg_vm_max_obj_pages(void)
{
	if (xg_vm_override_max_pages > 0) {
		long min_cap = MIN((long)((1024ULL << 20) / PAGE_SIZE), physmem / 2);
		long max_cap = (physmem * 5) / 8;
		long ovr = xg_vm_override_max_pages;

		if (max_cap < min_cap)
			max_cap = min_cap;
		if (ovr < min_cap)
			ovr = min_cap;
		if (ovr > max_cap)
			ovr = max_cap;
		return (ovr > 0 ? ovr : physmem / 2);
	}
	long cap = (physmem * 3) / 8;

	return (cap > 0 ? cap : physmem / 2);
}

void
xg_vm_get_stats(uint64_t *out_used_bytes, uint64_t *out_cap_bytes, uint64_t *out_mag_bytes)
{
	long cap, held, mag, live;

	xg_vm_init();
	cap = xg_vm_max_obj_pages();
	held = (long)atomic_load_acq_long(&xg_vm_npages);
	mag = (long)atomic_load_acq_int(&xg_vm_mag_cnt);
	live = held > mag ? held - mag : 0;
	if (out_used_bytes != NULL)
		*out_used_bytes = (uint64_t)live * PAGE_SIZE;
	if (out_cap_bytes != NULL)
		*out_cap_bytes = (uint64_t)(cap > 0 ? cap : 0) * PAGE_SIZE;
	if (out_mag_bytes != NULL)
		*out_mag_bytes = (uint64_t)(mag > 0 ? mag : 0) * PAGE_SIZE;
}

/* XNU's free count is not in the KPI: report what the shim does not hold of its wired GEM ceiling */
u_int
vm_free_count(void)
{
	long cap = xg_vm_max_obj_pages();
	long held = (long)atomic_load_acq_long(&xg_vm_npages);
	long mag = (long)atomic_load_acq_int(&xg_vm_mag_cnt);
	long live = held > mag ? held - mag : 0;

	return (live >= cap ? 0 : (u_int)MIN(cap - live, UINT_MAX));
}

void
swap_pager_status(int *total, int *used)
{
	*total = 0;
	*used = 0;
}

/* ---- fictitious pages ---- */
void
vm_page_initfake(vm_page_t m, vm_paddr_t paddr, vm_memattr_t memattr)
{
	if ((m->flags & PG_FICTITIOUS) == 0) {
		m->phys_addr = paddr;
		m->a.queue = PQ_NONE;
		m->flags = PG_FICTITIOUS;
		m->oflags = VPO_UNMANAGED;
		m->busy_lock = VPB_CURTHREAD_EXCLUSIVE;
		m->ref_count = 1;
		TAILQ_INIT(&m->md.pv_list);
	}
	pmap_page_set_memattr(m, memattr);
}

vm_page_t
vm_page_getfake(vm_paddr_t paddr, vm_memattr_t memattr)
{
	vm_page_t m = malloc(sizeof(*m), M_XGVM, M_WAITOK | M_ZERO);

	vm_page_initfake(m, paddr, memattr);
	return (m);
}

void
vm_page_updatefake(vm_page_t m, vm_paddr_t paddr, vm_memattr_t memattr)
{
	m->phys_addr = paddr;
	pmap_page_set_memattr(m, memattr);
}

void
vm_page_putfake(vm_page_t m)
{
	if (m->object != NULL)
		atomic_swap_int(&m->busy_lock, VPB_FREED);
	free(m, M_XGVM);
}

int
vm_phys_fictitious_reg_range(vm_paddr_t start, vm_paddr_t end, vm_memattr_t memattr)
{
	struct xg_vm_run *r;
	u_long i, n;

	xg_vm_init();
	if (start >= end || (start & PAGE_MASK) != 0)
		return (EINVAL);
	n = atop(end - start);
	r = malloc(sizeof(*r) + n * sizeof(struct vm_page), M_XGVM, M_WAITOK | M_ZERO);
	r->pa = start;
	r->npages = n;
	r->nlive = n;
	r->kind = XG_RUN_FICT;
	for (i = 0; i < n; i++) {
		vm_page_initfake(&r->pages[i], start + ptoa(i), memattr);
		r->pages[i].oflags &= ~VPO_UNMANAGED;
		r->pages[i].busy_lock = VPB_UNBUSIED;
	}
	if (xg_vm_run_insert(r) != 0) {
		free(r, M_XGVM);
		return (EBUSY);
	}
	return (0);
}

void
vm_phys_fictitious_unreg_range(vm_paddr_t start, vm_paddr_t end)
{
	struct xg_vm_run *r = xg_vm_run_find(start);

	if (r == NULL || r->kind != XG_RUN_FICT || r->pa != start || r->pa + ptoa(r->npages) != end) {
		printf("xegfx: vm: unregister of unknown fictitious range 0x%lx-0x%lx\n", (u_long)start, (u_long)end);
		return;
	}
	xg_vm_run_destroy(r);
}

/* ---- page state ---- */
void
vm_page_dirty_KBI(vm_page_t m)
{
	m->dirty = VM_PAGE_BITS_ALL;
}

void
vm_page_reference(vm_page_t m)
{
	vm_page_aflag_set(m, PGA_REFERENCED);
}

void
vm_page_valid(vm_page_t m)
{
	if (vm_page_xbusied(m))
		m->valid = VM_PAGE_BITS_ALL;
	else
		atomic_set_8((volatile uint8_t *)&m->valid, VM_PAGE_BITS_ALL);
}

/* ---- pages in objects ---- */
static void
xg_vm_insert_done(vm_page_t m, vm_object_t object)
{
	object->resident_page_count++;
	if ((object->flags & OBJ_UNMANAGED) == 0 && (m->flags & PG_FICTITIOUS) == 0)
		m->oflags &= ~VPO_UNMANAGED;
}

static void
xg_vm_remove_done(vm_page_t m)
{
	m->object->resident_page_count--;
	m->object = NULL;
}

int
vm_page_iter_insert(vm_page_t m, vm_object_t object, vm_pindex_t pindex, struct pctrie_iter *pages)
{
	m->object = object;
	m->pindex = pindex;
	atomic_set_int(&m->ref_count, VPRC_OBJREF);	/* wire and unwire take no object lock */
	if (vm_radix_iter_insert(pages, m) != 0) {
		m->object = NULL;
		m->pindex = 0;
		atomic_clear_int(&m->ref_count, VPRC_OBJREF);
		return (1);
	}
	xg_vm_insert_done(m, object);
	return (0);
}

static int
xg_vm_insert(vm_page_t m, vm_object_t object, vm_pindex_t pindex)
{
	m->object = object;
	m->pindex = pindex;
	atomic_set_int(&m->ref_count, VPRC_OBJREF);
	if (vm_radix_insert(&object->rtree, m) != 0) {
		m->object = NULL;
		m->pindex = 0;
		atomic_clear_int(&m->ref_count, VPRC_OBJREF);
		return (1);
	}
	xg_vm_insert_done(m, object);
	return (0);
}

/*
 * The caller holds the page xbusy; true when the object's reference was the page's last. FreeBSD drops and then
 * unbusies, which is safe because its vm_page array is never freed. Here the last unwire frees the run, so unbusy
 * first: after a drop that returns false the page is no longer the caller's to touch.
 */
static bool
xg_vm_unbusy_drop_objref(vm_page_t m)
{
	vm_page_xunbusy(m);
	return (vm_page_drop(m, VPRC_OBJREF) == VPRC_OBJREF);
}

bool
vm_page_remove(vm_page_t m)
{
	vm_radix_remove(&m->object->rtree, m->pindex);
	xg_vm_remove_done(m);
	return (xg_vm_unbusy_drop_objref(m));
}

bool
vm_page_iter_remove(struct pctrie_iter *pages, vm_page_t m)
{
	vm_radix_iter_remove(pages);
	xg_vm_remove_done(m);
	return (xg_vm_unbusy_drop_objref(m));
}

void
vm_page_replace(vm_page_t mnew, vm_object_t object, vm_pindex_t pindex, vm_page_t mold)
{
	mnew->object = object;
	mnew->pindex = pindex;
	atomic_set_int(&mnew->ref_count, VPRC_OBJREF);
	if (vm_radix_replace(&object->rtree, mnew) != mold)
		panic("xegfx: vm: vm_page_replace: %p was not at index %lu", mold, (u_long)pindex);
	mold->object = NULL;
	if (xg_vm_unbusy_drop_objref(mold))
		vm_page_free(mold);
}

static bool
xg_vm_page_free_prep(vm_page_t m)
{
	m->flags &= ~PG_ZERO;
	if (m->object != NULL) {
		VM_OBJECT_ASSERT_WLOCKED(m->object);
		vm_radix_remove(&m->object->rtree, m->pindex);
		xg_vm_remove_done(m);
		atomic_clear_int(&m->ref_count, VPRC_OBJREF);
	}
	/* fictitious pages are never freed (vm_page_free_prep) */
	if ((m->flags & PG_FICTITIOUS) != 0) {
		if (m->busy_lock != VPB_UNBUSIED)
			vm_page_xunbusy(m);
		return (false);
	}
	if (VPRC_WIRE_COUNT(m->ref_count) != 0)
		panic("xegfx: vm: freeing wired page %p (ref 0x%x)", m, m->ref_count);
	if ((m->flags & PG_NOFREE) != 0)
		panic("xegfx: vm: freeing NOFREE page %p", m);
	if ((atomic_swap_int(&m->busy_lock, VPB_FREED) & VPB_BIT_WAITERS) != 0)
		xg_vm_wakeup(m);
	m->a.flags = 0;
	m->valid = 0;
	m->dirty = 0;
	return (true);
}

void
vm_page_free(vm_page_t m)
{
	if (xg_vm_page_free_prep(m))
		xg_vm_page_release(m);
}

bool
vm_page_unwire_noq(vm_page_t m)
{
	u_int old = vm_page_drop(m, 1);

	if (VPRC_WIRE_COUNT(old) == 0)
		panic("xegfx: vm: unwire of unwired page %p", m);
	return (VPRC_WIRE_COUNT(old) == 1);
}

/* no page queues: the last wiring of an object page leaves it in the object, the last reference frees it */
void
vm_page_unwire(vm_page_t m, uint8_t queue)
{
	u_int old = vm_page_drop(m, 1);

	if (VPRC_WIRE_COUNT(old) == 0)
		panic("xegfx: vm: unwire of unwired page %p", m);
	if ((old & ~VPRC_BLOCKED) == 1)
		vm_page_free(m);
}

/* no memory for the page or for its node in the tree: WAITFAIL drops the lock and waits, and the caller looks the page up again */
static void
xg_vm_alloc_wait(vm_object_t object, int req, struct pctrie_iter *pages)
{
	if ((req & VM_ALLOC_WAITFAIL) == 0)
		return;
	VM_OBJECT_WUNLOCK(object);
	vm_wait(object);
	VM_OBJECT_WLOCK(object);
	if (pages != NULL)
		pctrie_iter_reset(pages);
}

/* a new zero-filled page at pindex; the object is write locked, WAITFAIL may drop it to wait */
static vm_page_t
xg_vm_alloc_obj(vm_object_t object, vm_pindex_t pindex, int req, struct pctrie_iter *pages)
{
	vm_page_t m;

	if ((long)atomic_load_acq_long(&xg_vm_npages) >= xg_vm_max_obj_pages()) {
		if (atomic_load_acq_int(&xg_vm_mag_cnt) == 0)
			return (NULL);
		xg_vm_mag_drain();
		if ((long)atomic_load_acq_long(&xg_vm_npages) >= xg_vm_max_obj_pages())
			return (NULL);
	}
	m = vm_page_alloc_noobj_contig_domain(0, req & (VM_ALLOC_ZERO | VM_ALLOC_NOFREE), 1, 0,
	    ~(vm_paddr_t)0, PAGE_SIZE, 0, object->memattr);
	if (m == NULL) {
		xg_vm_alloc_wait(object, req, pages);
		return (NULL);
	}
	m->busy_lock = VPB_CURTHREAD_EXCLUSIVE;
	if ((pages != NULL ? vm_page_iter_insert(m, object, pindex, pages) : xg_vm_insert(m, object, pindex)) !=
	    0) {
		m->busy_lock = VPB_UNBUSIED;
		vm_page_free(m);
		xg_vm_alloc_wait(object, req, pages);	/* or vm_page_grab_iter tries again at once, for ever, with the lock held */
		return (NULL);
	}
	if ((req & VM_ALLOC_WIRED) != 0)
		xg_vm_wire(m);
	if ((req & VM_ALLOC_SBUSY) != 0)
		m->busy_lock = VPB_SHARERS_WORD(1);
	return (m);
}

static int
xg_vm_grab_pflags(int allocflags)
{
	int pflags = allocflags & ~(VM_ALLOC_NOWAIT | VM_ALLOC_WAITOK | VM_ALLOC_WAITFAIL | VM_ALLOC_NOBUSY |
	    VM_ALLOC_IGN_SBUSY | VM_ALLOC_NOCREAT);

	if ((allocflags & VM_ALLOC_NOWAIT) == 0)
		pflags |= VM_ALLOC_WAITFAIL;
	if ((allocflags & VM_ALLOC_IGN_SBUSY) != 0)
		pflags |= VM_ALLOC_SBUSY;
	return (pflags);
}

/* vm_page_grab_sleep: true when the caller should look the page up again */
static bool
xg_vm_grab_sleep(vm_object_t object, vm_page_t m, vm_pindex_t pindex, int allocflags)
{
	if ((allocflags & VM_ALLOC_NOWAIT) != 0)
		return (false);
	if ((allocflags & VM_ALLOC_NOCREAT) == 0)
		vm_page_reference(m);
	if (xg_vm_busy_sleep(object, m, pindex, allocflags, true))
		VM_OBJECT_WLOCK(object);
	return ((allocflags & VM_ALLOC_WAITFAIL) == 0);
}

vm_page_t
vm_page_grab_iter(vm_object_t object, vm_pindex_t pindex, int allocflags, struct pctrie_iter *pages)
{
	vm_page_t m;

	VM_OBJECT_ASSERT_WLOCKED(object);
	for (;;) {
		m = vm_radix_iter_lookup(pages, pindex);
		if (m != NULL) {
			if (xg_vm_trybusy(m, allocflags)) {
				if ((allocflags & VM_ALLOC_WIRED) != 0)
					xg_vm_wire(m);
				break;
			}
			if (!xg_vm_grab_sleep(object, m, pindex, allocflags))
				return (NULL);
			pctrie_iter_reset(pages);
			continue;
		}
		if ((allocflags & VM_ALLOC_NOCREAT) != 0)
			return (NULL);
		m = xg_vm_alloc_obj(object, pindex, xg_vm_grab_pflags(allocflags), pages);
		if (m != NULL) {
			if ((allocflags & VM_ALLOC_ZERO) != 0 && (m->flags & PG_ZERO) == 0)
				pmap_zero_page(m);
			break;
		}
		if ((allocflags & (VM_ALLOC_NOWAIT | VM_ALLOC_WAITFAIL)) != 0 ||
		    (long)atomic_load_acq_long(&xg_vm_npages) >= xg_vm_max_obj_pages())
			return (NULL);
	}
	if ((allocflags & VM_ALLOC_NOBUSY) != 0) {
		if ((allocflags & VM_ALLOC_IGN_SBUSY) != 0)
			xg_vm_sunbusy(m);
		else
			vm_page_xunbusy(m);
	}
	return (m);
}

/* swap objects have no backing store here, so a missing page is a zero-filled one (vm_page_zero_invalid) */
int
vm_page_grab_valid(vm_page_t *mp, vm_object_t object, vm_pindex_t pindex, int allocflags)
{
	struct pctrie_iter pages;
	vm_page_t m;
	int pflags;

	VM_OBJECT_ASSERT_WLOCKED(object);
	vm_page_iter_init(&pages, object);
	pflags = (allocflags & ~(VM_ALLOC_NOBUSY | VM_ALLOC_SBUSY | VM_ALLOC_WIRED | VM_ALLOC_IGN_SBUSY)) |
	    VM_ALLOC_WAITFAIL | VM_ALLOC_ZERO;
	for (;;) {
		m = vm_radix_iter_lookup(&pages, pindex);
		if (m != NULL) {
			if (!xg_vm_trybusy(m, vm_page_all_valid(m) ? allocflags : 0)) {
				(void)xg_vm_grab_sleep(object, m, pindex, allocflags);
				pctrie_iter_reset(&pages);
				continue;
			}
			if (vm_page_all_valid(m))
				goto out;
			if ((allocflags & VM_ALLOC_NOCREAT) != 0) {
				xg_vm_busy_release(m);
				*mp = NULL;
				return (VM_PAGER_FAIL);
			}
			break;
		}
		if ((allocflags & VM_ALLOC_NOCREAT) != 0) {
			*mp = NULL;
			return (VM_PAGER_FAIL);
		}
		if ((m = xg_vm_alloc_obj(object, pindex, pflags, &pages)) != NULL)
			break;
		if ((allocflags & VM_ALLOC_WAITOK) == 0 ||
		    (long)atomic_load_acq_long(&xg_vm_npages) >= xg_vm_max_obj_pages()) {
			*mp = NULL;
			return (VM_PAGER_FAIL);
		}
	}
	if ((m->flags & PG_ZERO) == 0)
		pmap_zero_page(m);
	m->valid = VM_PAGE_BITS_ALL;
out:
	if ((allocflags & VM_ALLOC_WIRED) != 0)
		xg_vm_wire(m);
	if ((allocflags & VM_ALLOC_SBUSY) != 0 && vm_page_xbusied(m)) {
		/* vm_page_busy_downgrade: the shared word drops the waiters bit, so wake whoever set it */
		if ((atomic_swap_int(&m->busy_lock, VPB_SHARERS_WORD(1)) & VPB_BIT_WAITERS) != 0)
			xg_vm_wakeup(m);
	} else if ((allocflags & VM_ALLOC_NOBUSY) != 0)
		xg_vm_busy_release(m);
	*mp = m;
	return (VM_PAGER_OK);
}

void
vm_page_iter_init(struct pctrie_iter *pages, vm_object_t object)
{
	vm_radix_iter_init(pages, &object->rtree);
}

void
vm_page_iter_limit_init(struct pctrie_iter *pages, vm_object_t object, vm_pindex_t limit)
{
	vm_radix_iter_limit_init(pages, &object->rtree, limit);
}

/* ---- objects ---- */
static vm_object_t
xg_vm_object_new(objtype_t type, vm_pindex_t size, void *handle)
{
	vm_object_t obj = malloc(sizeof(*obj), M_XGVM, M_WAITOK | M_ZERO);

	xg_vm_object_init(obj, type, size);
	obj->handle = handle;
	return (obj);
}

/* drop every page; wired pages lose the object's reference and are freed by their last unwire */
static void
xg_vm_object_free_pages(vm_object_t obj)
{
	struct pctrie_iter pages;
	vm_page_t m;

	VM_OBJECT_WLOCK(obj);
	vm_page_iter_init(&pages, obj);
restart:
	VM_RADIX_FOREACH(m, &pages) {
		if (!vm_page_busy_acquire(m, VM_ALLOC_WAITFAIL)) {
			pctrie_iter_reset(&pages);
			goto restart;
		}
		/* a page someone else wires may be freed as soon as it is removed: read it first */
		bool fake = (m->flags & PG_FICTITIOUS) != 0;
		vm_paddr_t pa = m->phys_addr;

		if (vm_page_iter_remove(&pages, m))
			vm_page_free(m);
		else if (fake && xg_vm_run_find(pa) == NULL)
			vm_page_putfake(m);	/* a vm_page_getfake page (dev_pager_free_page) */
	}
	VM_OBJECT_WUNLOCK(obj);
}

static void
xg_vm_object_destroy(vm_object_t obj)
{
	if ((obj->type == OBJT_DEVICE || obj->type == OBJT_MGTDEVICE) && obj->un_pager.devp.ops != NULL)
		obj->un_pager.devp.ops->cdev_pg_dtor(obj->un_pager.devp.handle);
	xg_vm_object_free_pages(obj);
	if (obj->type == OBJT_SG && obj->handle != NULL)
		sglist_free(obj->handle);
	rw_destroy(&obj->lock);
	free(obj, M_XGVM);
}

void
vm_object_reference(vm_object_t obj)
{
	if (obj != NULL)
		refcount_acquire(&obj->ref_count);
}

void
vm_object_deallocate(vm_object_t obj)
{
	bool dev, last;

	if (obj == NULL || obj == kernel_object)
		return;
	dev = obj->type == OBJT_DEVICE || obj->type == OBJT_MGTDEVICE;
	/* device objects leave the handle list under the same lock lookups take, so none revives at zero */
	if (dev)
		sx_xlock(&xg_vm_devsx);
	last = refcount_release(&obj->ref_count);
	if (dev && last && obj->un_pager.devp.handle != NULL)
		TAILQ_REMOVE(&xg_vm_devobjs, obj, pager_object_list);
	if (dev)
		sx_xunlock(&xg_vm_devsx);
	if (last)
		xg_vm_object_destroy(obj);
}

int
vm_object_set_memattr(vm_object_t object, vm_memattr_t memattr)
{
	VM_OBJECT_ASSERT_WLOCKED(object);
	if (object->type == OBJT_DEAD)
		return (KERN_INVALID_ARGUMENT);
	if (!vm_radix_is_empty(&object->rtree))
		return (KERN_FAILURE);
	object->memattr = memattr;
	return (KERN_SUCCESS);
}

/* vm_object.c semantics: wired pages stay but lose their contents unless CLEANONLY, dirty pages stay with it */
void
vm_object_page_remove(vm_object_t object, vm_pindex_t start, vm_pindex_t end, int options)
{
	struct pctrie_iter pages;
	vm_page_t p;

	VM_OBJECT_ASSERT_WLOCKED(object);
	if (object->resident_page_count == 0)
		return;
	vm_page_iter_limit_init(&pages, object, end);
again:
	pctrie_iter_reset(&pages);
	for (p = vm_radix_iter_lookup_ge(&pages, start); p != NULL; p = vm_radix_iter_step(&pages)) {
		if (!xg_vm_tryxbusy(p)) {
			if (xg_vm_busy_sleep(object, p, p->pindex, 0, true))
				VM_OBJECT_WLOCK(object);
			goto again;
		}
		if ((options & OBJPR_VALIDONLY) != 0 && vm_page_none_valid(p)) {
			vm_page_xunbusy(p);
			continue;
		}
		if (vm_page_wired(p)) {
			if ((options & OBJPR_CLEANONLY) == 0) {
				p->valid = 0;
				p->dirty = 0;
			}
			vm_page_xunbusy(p);
			continue;
		}
		if ((options & OBJPR_CLEANONLY) != 0 && !vm_page_none_valid(p) && p->dirty != 0) {
			vm_page_xunbusy(p);
			continue;
		}
		if (vm_page_iter_remove(&pages, p)) {
			if ((p->flags & PG_FICTITIOUS) != 0 && xg_vm_run_find(p->phys_addr) == NULL)
				vm_page_putfake(p);
			else
				vm_page_free(p);
		}
	}
}

vm_object_t
vm_pager_allocate(objtype_t type, void *handle, vm_ooffset_t size, vm_prot_t prot, vm_ooffset_t off,
    struct ucred *cred)
{
	xg_vm_init();
	switch (type) {
	case OBJT_SWAP:
	case OBJT_PHYS:
	case OBJT_SG:
		/* swap: anonymous, zero-filled on first touch; SG: the sglist is kept as the handle */
		return (xg_vm_object_new(type, OFF_TO_IDX(round_page(off + size)), handle));
	default:
		printf("xegfx: vm: vm_pager_allocate of object type %d is not supported\n", type);
		return (NULL);
	}
}

/* ---- device pager objects (device_pager.c) ---- */
static vm_object_t
xg_vm_dev_find(void *handle)
{
	vm_object_t obj;

	TAILQ_FOREACH(obj, &xg_vm_devobjs, pager_object_list)
		if (obj->handle == handle)
			return (obj);
	return (NULL);
}

vm_object_t
cdev_pager_lookup(void *handle)
{
	vm_object_t obj;

	xg_vm_init();
	sx_slock(&xg_vm_devsx);
	obj = xg_vm_dev_find(handle);
	if (obj != NULL)
		refcount_acquire(&obj->ref_count);
	sx_sunlock(&xg_vm_devsx);
	return (obj);
}

vm_object_t
cdev_pager_allocate(void *handle, enum obj_type tp, const struct cdev_pager_ops *ops, vm_ooffset_t size,
    vm_prot_t prot, vm_ooffset_t foff, struct ucred *cred)
{
	vm_object_t obj;
	vm_pindex_t pindex;
	u_short color;

	xg_vm_init();
	if (handle == NULL || (tp != OBJT_DEVICE && tp != OBJT_MGTDEVICE) || (foff & PAGE_MASK) != 0)
		return (NULL);
	size = round_page(size);
	pindex = OFF_TO_IDX(foff) + OFF_TO_IDX(size);
	if (pindex > OBJ_MAX_SIZE || pindex < OFF_TO_IDX(foff) || pindex < OFF_TO_IDX(size))
		return (NULL);
	/* creation holds the list lock across the constructor, so a racing allocate finds the finished object */
	sx_xlock(&xg_vm_devsx);
	obj = xg_vm_dev_find(handle);
	if (obj != NULL) {
		refcount_acquire(&obj->ref_count);
		if (pindex > obj->size)
			obj->size = pindex;
		sx_xunlock(&xg_vm_devsx);
		return (obj);
	}
	obj = xg_vm_object_new((objtype_t)tp, pindex, handle);
	obj->un_pager.devp.ops = ops;
	if (tp == OBJT_DEVICE)
		obj->flags |= OBJ_PG_DTOR;
	if (ops->cdev_pg_populate != NULL)
		obj->flags |= OBJ_POPULATE;
	if (ops->cdev_pg_ctor(handle, size, prot, foff, cred, &color) != 0) {
		sx_xunlock(&xg_vm_devsx);
		obj->un_pager.devp.ops = NULL;	/* no dtor for a failed ctor */
		obj->type = OBJT_DEAD;
		xg_vm_object_destroy(obj);
		return (NULL);
	}
	obj->flags |= OBJ_COLORED;
	obj->pg_color = color;
	obj->un_pager.devp.handle = handle;
	TAILQ_INSERT_TAIL(&xg_vm_devobjs, obj, pager_object_list);
	sx_xunlock(&xg_vm_devsx);
	return (obj);
}

/* ---- kernel VA ---- */
static int
xg_vm_kmap_insert(struct xg_vm_kmap *k)
{
	int error;

	mtx_lock(&xg_vm_mtx);
	error = XG_VM_KMAP_PCTRIE_INSERT(&xg_vm_kmaps, k);
	mtx_unlock(&xg_vm_mtx);
	return (error);
}

/* the kmap containing va; the caller holds xg_vm_mtx */
static struct xg_vm_kmap *
xg_vm_kmap_find_locked(vm_offset_t va)
{
	struct xg_vm_kmap *k = XG_VM_KMAP_PCTRIE_LOOKUP_LE(&xg_vm_kmaps, va);

	return (k != NULL && va < k->kva + k->size ? k : NULL);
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

void *
kmem_alloc_contig(vm_size_t size, int flags, vm_paddr_t low, vm_paddr_t high, u_long alignment,
    vm_paddr_t boundary, vm_memattr_t memattr)
{
	struct xg_vm_kmap *k;
	struct xg_vm_run *r;
	void *kva;

	size = round_page(size);
	if (size == 0 || (k = malloc(sizeof(*k), M_XGVM, M_NOWAIT | M_ZERO)) == NULL)
		return (NULL);
	r = xg_vm_run_alloc(atop(size), low, high, MAX(alignment, PAGE_SIZE), boundary, memattr, XG_RUN_KMEM,
	    &kva);
	if (r == NULL) {
		free(k, M_XGVM);
		return (NULL);
	}
	for (u_long i = 0; i < r->npages; i++)
		r->pages[i].ref_count = 1;	/* kernel memory is wired */
	k->kva = (uint64_t)kva;
	k->size = size;
	k->kind = XG_KM_KMEM;
	k->pa = r->pa;
	k->run = r;
	if (xg_vm_kmap_insert(k) != 0) {
		r->nlive = 1;
		xg_vm_run_destroy(r);
		free(k, M_XGVM);
		return (NULL);
	}
	if ((flags & M_ZERO) != 0)
		memset(kva, 0, size);
	return (kva);
}

void
kmem_free(void *addr, vm_size_t size)
{
	struct xg_vm_kmap *k;

	if (addr == NULL)
		return;
	if ((k = xg_vm_kmap_take((vm_offset_t)addr, XG_KM_KMEM)) == NULL) {
		/* linux_free_kmem sends page addresses here too: they sit in the kernel map range on XNU */
		if (xg_vm_virt_in_dmap((vm_offset_t)addr)) {
			linux_free_pages(PHYS_TO_VM_PAGE(pmap_kextract((vm_offset_t)addr)),
			    (unsigned int)(flsl((long)atop(round_page(size))) - 1));
			return;
		}
		panic("xegfx: vm: kmem_free(%p, %lu) of memory kmem_alloc_contig did not return", addr, (u_long)size);
	}
	k->run->nlive = 1;
	xg_vm_run_destroy(k->run);
	free(k, M_XGVM);
}

void *
pmap_mapdev_attr(vm_paddr_t pa, vm_size_t size, int mode)
{
	struct xg_vm_kmap *k;
	vm_paddr_t base = trunc_page(pa), unowned_pa = 0;
	vm_size_t len = round_page(pa + size) - base;
	bool strict, unowned = false;
	void *kva;

	xg_vm_init();
	strict = atomic_load_acq_int((volatile u_int *)&xg_vm_strict) != 0;
	for (vm_size_t o = 0; o < len; o += PAGE_SIZE) {
		vm_paddr_t p = base + o;
		struct xg_vm_run *r;
		bool none;

		mtx_lock(&xg_vm_mtx);
		r = xg_vm_owner(p, &none);
		mtx_unlock(&xg_vm_mtx);
		/* never a page of a run: nothing would keep it */
		if (r != NULL || (none && strict)) {
			xg_vm_refuse(XG_REF_MAPDEV, p, __builtin_return_address(0));
			return (NULL);
		}
		if (none && !unowned) {
			unowned = true;
			unowned_pa = p;
		}
	}
	if (unowned)
		xg_vm_note_unowned(XG_REF_MAPDEV, unowned_pa, __builtin_return_address(0));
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

void
pmap_unmapdev(void *va, vm_size_t size)
{
	struct xg_vm_kmap *k = xg_vm_kmap_take(trunc_page((vm_offset_t)va), XG_KM_DEV);

	if (k == NULL) {
		printf("xegfx: vm: pmap_unmapdev(%p) of an unknown mapping\n", va);
		return;
	}
	xg_vm_x_release(k->xm);
	free(k, M_XGVM);
}

void *
kva_alloc(vm_size_t size)
{
	struct xg_vm_kmap *k;
	void *kva;

	xg_vm_init();
	size = round_page(size);
	if (size == 0 || (k = malloc(sizeof(*k), M_XGVM, M_NOWAIT | M_ZERO)) == NULL)
		return (NULL);
	k->pas = malloc(atop(size) * sizeof(vm_paddr_t), M_XGVM, M_NOWAIT | M_ZERO);
	k->runs = malloc(atop(size) * sizeof(*k->runs), M_XGVM, M_NOWAIT | M_ZERO);
	if (k->pas == NULL || k->runs == NULL || (k->xm = xg_vm_x_reserve(size, &kva)) == NULL)
		goto fail;
	k->kva = (vm_offset_t)kva;
	k->size = size;
	k->kind = XG_KM_KVA;
	if (xg_vm_kmap_insert(k) != 0) {
		xg_vm_x_release(k->xm);
		goto fail;
	}
	return (kva);
fail:
	free(k->runs, M_XGVM);
	free(k->pas, M_XGVM);
	free(k, M_XGVM);
	return (NULL);
}

/* release the qenter mappings that lie wholly in [va, va + n pages); overwritten PTEs need no unmapping */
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

void
kva_free(void *addr, vm_size_t size __unused)
{
	struct xg_vm_kmap *k;

	if (addr == NULL)
		return;
	if ((k = xg_vm_kmap_take((vm_offset_t)addr, XG_KM_KVA)) == NULL)
		panic("xegfx: vm: kva_free(%p) of an address kva_alloc did not return", addr);
	xg_vm_subs_drop(k, k->kva, (int)atop(k->size));
	xg_vm_x_release(k->xm);		/* unmaps the whole range, entered pages included */
	for (u_long i = 0; i < atop(k->size); i++)
		xg_vm_run_unpin(k->runs[i]);
	free(k->runs, M_XGVM);
	free(k->pas, M_XGVM);
	free(k, M_XGVM);
}

static struct xg_vm_kmap *
xg_vm_kva_range(void *va, int count, const char *who)
{
	struct xg_vm_kmap *k;

	mtx_lock(&xg_vm_mtx);
	k = xg_vm_kmap_find_locked((vm_offset_t)va);
	mtx_unlock(&xg_vm_mtx);
	if (k == NULL || k->kind != XG_KM_KVA || ptoa(count) > k->kva + k->size - (vm_offset_t)va)
		panic("xegfx: vm: %s(%p, %d) outside any kva_alloc range", who, va, count);
	return (k);
}

/*
 * vmap() without kva_alloc: the pages go to an address IOKit picks. Overlaying a kva_alloc reservation with
 * kIOMapOverwrite fails on Tahoe (N-221: pmap_qenter panicked on i915's first vmap, its scratch page).
 */
struct xg_vm_vmap {
	LIST_ENTRY(xg_vm_vmap)	link;
	void			*va;
	xg_vm_xmem_t		xm;
	struct xg_vm_run	**runs;
	unsigned int		n;
};
static LIST_HEAD(, xg_vm_vmap) xg_vm_vmaps = LIST_HEAD_INITIALIZER(xg_vm_vmaps);

__noinline void *
xg_vm_vmap_pa(const unsigned long long *pa, unsigned int n, int memattr)
{
	unsigned long long *rp, *rl;
	struct xg_vm_run **runs;
	struct xg_vm_vmap *v;
	unsigned int i, nr = 0;
	void *va = NULL;

	if (n == 0)
		return (NULL);
	runs = malloc(n * sizeof(*runs), M_XGVM, M_WAITOK | M_ZERO);
	if (!xg_vm_pin_pages(pa, (int)n, runs, XG_REF_VMAP, __builtin_return_address(0))) {
		free(runs, M_XGVM);
		return (NULL);
	}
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
		for (i = 0; i < n; i++)
			xg_vm_run_unpin(runs[i]);
		free(runs, M_XGVM);
		free(v, M_XGVM);
		return (NULL);
	}
	/* IOKit enters only the first page of each range of a split mapping; touch all where a fault is allowed */
	if (nr > 1)
		for (i = 0; i < n; i++)
			(void)*(volatile uint8_t *)((char *)va + ptoa(i));
	v->va = va;
	v->runs = runs;
	v->n = n;
	mtx_lock(&xg_vm_mtx);
	LIST_INSERT_HEAD(&xg_vm_vmaps, v, link);
	mtx_unlock(&xg_vm_mtx);
	return (va);
}

int
xg_vm_vunmap(void *va)
{
	struct xg_vm_vmap *v;

	mtx_lock(&xg_vm_mtx);
	LIST_FOREACH(v, &xg_vm_vmaps, link)
		if (v->va == va) {
			LIST_REMOVE(v, link);
			break;
		}
	mtx_unlock(&xg_vm_mtx);
	if (v == NULL)
		return (-1);
	xg_vm_x_release(v->xm);
	for (unsigned int i = 0; i < v->n; i++)
		xg_vm_run_unpin(v->runs[i]);
	free(v->runs, M_XGVM);
	free(v, M_XGVM);
	return (0);
}

/* stage 1 runs this before any GPU work: 0, or the negative step that failed (no panic) */
int
xg_vm_vmap_selftest(void)
{
	unsigned long long pa[4];
	volatile uint32_t *a, *b;
	int rc = 0, i;

	a = contigmalloc(4 * PAGE_SIZE, M_XGVM, M_WAITOK | M_ZERO, 0, ~(vm_paddr_t)0, PAGE_SIZE, 0);
	if (a == NULL)
		return (-1);
	/* pages 2 3 0 1: two ranges of two pages */
	for (i = 0; i < 4; i++)
		pa[i ^ 2] = pmap_kextract((vm_offset_t)a + ptoa(i));
	if (pa[0] == 0 || pa[1] == 0 || pa[2] == 0 || pa[3] == 0)
		rc = -2;
	else if ((b = xg_vm_vmap_pa(pa, 4, VM_MEMATTR_WRITE_BACK)) == NULL)
		rc = -3;
	else {
		b[0] = 0x58670001;
		b[3 * PAGE_SIZE / 4 + 5] = 0x58670002;
		if (a[2 * PAGE_SIZE / 4] != 0x58670001 || a[PAGE_SIZE / 4 + 5] != 0x58670002)
			rc = -4;
		if (xg_vm_vunmap((void *)(uintptr_t)b) != 0)
			rc = rc ? rc : -5;
	}
	contigfree((void *)(uintptr_t)a, 4 * PAGE_SIZE, M_XGVM);
	printf("xegfx: vm: vmap selftest %d\n", rc);
	return (rc);
}

void
pmap_qremove(void *va, int count)
{
	struct xg_vm_kmap *k;
	u_long first;

	if (count <= 0)
		return;
	k = xg_vm_kva_range(va, count, "pmap_qremove");
	first = atop((vm_offset_t)va - k->kva);
	if (xg_vm_x_unmap_at(k->xm, va, ptoa(count)) != 0)
		panic("xegfx: vm: pmap_qremove could not unmap %d pages at %p", count, va);
	mtx_lock(&xg_vm_mtx);
	memset(&k->pas[first], 0, (size_t)count * sizeof(vm_paddr_t));
	mtx_unlock(&xg_vm_mtx);
	xg_vm_subs_drop(k, (vm_offset_t)va, count);
	for (int i = 0; i < count; i++) {
		struct xg_vm_run *r;

		mtx_lock(&xg_vm_mtx);
		r = k->runs[first + (u_long)i];
		k->runs[first + (u_long)i] = NULL;
		mtx_unlock(&xg_vm_mtx);
		xg_vm_run_unpin(r);
	}
}

/* maps each group of pages with the same memattr in one IOKit mapping over the reserved VA; may block */
__noinline void
pmap_qenter(void *va, vm_page_t *ma, int count)
{
	struct xg_vm_kmap *k;
	struct xg_vm_sub *s;
	struct xg_vm_run **runs;
	unsigned long long *pa;
	vm_offset_t base = (vm_offset_t)va;
	int i, j;

	if (count <= 0)
		return;
	k = xg_vm_kva_range(va, count, "pmap_qenter");
	pa = malloc((size_t)count * sizeof(*pa), M_XGVM, M_WAITOK);
	runs = malloc((size_t)count * sizeof(*runs), M_XGVM, M_WAITOK | M_ZERO);
	for (i = 0; i < count; i++)
		pa[i] = VM_PAGE_TO_PHYS(ma[i]);
	if (!xg_vm_pin_pages(pa, count, runs, XG_REF_QENTER, __builtin_return_address(0))) {
		free(runs, M_XGVM);
		free(pa, M_XGVM);
		pmap_qremove(va, count);	/* only the reservation's own backing stays */
		return;
	}
	/* the entries of the old subs stay until they are overwritten; k->runs still pins their pages */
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
		for (int n = i; n < j; n++) {
			u_long slot = atop(base - k->kva) + (u_long)n;
			struct xg_vm_run *was = k->runs[slot];

			k->pas[slot] = pa[n];
			k->runs[slot] = runs[n];
			runs[n] = was;
		}
		s->next = k->subs;
		k->subs = s;
		mtx_unlock(&xg_vm_mtx);
	}
	for (i = 0; i < count; i++)
		xg_vm_run_unpin(runs[i]);	/* the replaced pages */
	free(runs, M_XGVM);
	free(pa, M_XGVM);
}

/* the DMAP is arithmetic, the shim's own ranges are looked up, anything else asks IOKit (which may block) */
vm_paddr_t
pmap_kextract(vm_offset_t va)
{
	struct xg_vm_kmap *k;
	vm_paddr_t pa = 0;
	bool found = false;

	xg_vm_init();
	mtx_lock(&xg_vm_mtx);
	if ((k = xg_vm_kmap_find_locked(va)) != NULL) {
		found = true;
		if (k->kind == XG_KM_KVA)
			pa = k->pas[atop(va - k->kva)] != 0 ? k->pas[atop(va - k->kva)] + (va & PAGE_MASK) : 0;
		else
			pa = k->pa + (va - k->kva);
	}
	mtx_unlock(&xg_vm_mtx);
	return (found ? pa : (vm_paddr_t)xg_vm_x_kextract((const void *)va));
}

/* ---- pmap page operations ---- */
void
pmap_zero_page(vm_page_t m)
{
	xg_vm_zero(m);
}

void
pmap_copy_page(vm_page_t src, vm_page_t dst)
{
	void *dva = PHYS_TO_DMAP(VM_PAGE_TO_PHYS(dst));
	void *sva = PHYS_TO_DMAP(VM_PAGE_TO_PHYS(src));

	if (dva != NULL && sva != NULL)
		memcpy(dva, sva, PAGE_SIZE);
}

/*
 * The attribute applies to later mappings (pmap_qenter, user maps). the page's own kernel mapping stays write-back, so moving
 * a RAM page to WC or UC writes its lines back first, as FreeBSD's pmap does when it changes the DMAP.
 */
void
pmap_page_set_memattr(vm_page_t m, vm_memattr_t ma)
{
	m->md.pat_mode = ma;
	if (ma != VM_MEMATTR_WRITE_BACK && (m->flags & PG_FICTITIOUS) == 0) {
		void *kva = PHYS_TO_DMAP(VM_PAGE_TO_PHYS(m));
		if (kva != NULL)
			xg_vm_x_flush(kva, PAGE_SIZE);
	}
}

/* no managed (user) mappings exist until GEM mmap lands (docs/xg_vm.md) */
bool
pmap_page_is_mapped(vm_page_t m)
{
	return (false);
}

void
pmap_remove_all(vm_page_t m)
{
}

/* wbinvd reaches this CPU only; every Xe-era CPU has clflush, so drm takes this path only as a fallback */
void
pmap_invalidate_cache(void)
{
	static int warned;

	if (!warned) {
		warned = 1;
		printf("xegfx: vm: pmap_invalidate_cache flushes the current CPU only\n");
	}
	wbinvd();
}

/* ---- user memory ---- */
bool
vm_map_range_valid_KBI(vm_map_t map, vm_offset_t start, vm_offset_t end)
{
	return (start < end && end <= XG_VM_MAXUSER);
}

/* single-page user lookups are not used by the GPU stack; vm_fault_quick_hold_pages below wires whole ranges */
vm_page_t
pmap_extract_and_hold(pmap_t pmap, vm_offset_t va, vm_prot_t prot)
{
	return (NULL);
}

/* Only for vectors returned by quick_hold: each page is the first and only page of its run. */
void
xg_vm_unpin_user_pages(vm_page_t *ma, unsigned long count)
{
	struct xg_vm_run *runs[XG_VM_HOLD_CHUNK_PAGES];

	while (count != 0) {
		u_int chunk = MIN(count, XG_VM_HOLD_CHUNK_PAGES), n = 0;
		struct xg_vm_pmap *dead = NULL;

		for (u_int i = 0; i < chunk; i++) {
			vm_page_t m = ma[i];

			if (vm_page_unwire_noq(m) && xg_vm_page_free_prep(m)) {
				__builtin_prefetch(xg_vm_user_bucket(m->phys_addr));
				runs[n++] = __containerof(m, struct xg_vm_run, pages[0]);
			}
		}
		if (n != 0) {
			mtx_lock(&xg_vm_mtx);
			for (u_int i = 0; i < n; i++) {
				struct xg_vm_run *r = runs[i];

				dead = xg_vm_pmap_take(r->pa, dead);
				*xg_vm_user_slot(r->pa) = r->next;
				r->dying = true;
				r->pins++;
			}
			mtx_unlock(&xg_vm_mtx);
			xg_vm_pmaps_release(dead);
			mtx_lock(&xg_vm_mtx);
			for (u_int i = 0; i < n; i++)
				if (--runs[i]->pins != 0)
					runs[i] = NULL;
			mtx_unlock(&xg_vm_mtx);
			for (u_int i = 0; i < n; i++)
				if (runs[i] != NULL)
					xg_vm_user_put(runs[i]);
		}
		ma += chunk;
		count -= chunk;
	}
}

/*
 * X5 user page holds for i915 userptr (ANV's VK_EXT_external_memory_host): the range of the calling process is wired
 * through IOKit (the map argument is the shim's proc0 for every process, so the task comes from the thread), and each
 * page gets a one-page USER run so PHYS_TO_VM_PAGE and the vm_page wire counts work as on FreeBSD. LinuxKPI's
 * put_page unwires a page; its last unwire frees the run, and the last run of a hold completes the IOKit wiring.
 *
 * Round 57 (r57): Wire in bounded chunks of XG_VM_HOLD_CHUNK_PAGES (64 pages = 256 KiB) instead of a single
 * IOMemoryDescriptor for the whole BO. If another userptr BO overlaps one physical page, at most one 256 KiB chunk
 * stays wired after the large BO closes instead of pinning the entire multi-megabyte buffer.
 */
int
vm_fault_quick_hold_pages(vm_map_t map, vm_offset_t addr, vm_size_t len, vm_prot_t prot, vm_page_t *ma,
    int max_count)
{
	vm_offset_t start, end;
	size_t n_pages;
	int total, off, wired = 0;
	unsigned long long pa[XG_VM_HOLD_CHUNK_PAGES];

	if (len == 0)
		return (0);
	if (max_count <= 0 || addr > XG_VM_MAXUSER || len > XG_VM_MAXUSER - addr)
		return (-1);
	start = trunc_page(addr);
	end = round_page(addr + len);
	if (end <= start || end > XG_VM_MAXUSER)
		return (-1);
	n_pages = (size_t)atop(end - start);
	if (n_pages == 0 || n_pages > (size_t)max_count || n_pages > (size_t)INT_MAX)
		return (-1);
	total = (int)n_pages;
	xg_vm_init();

	for (off = 0; off < total; ) {
		int chunk = total - off;
		int new_count = 0, overlap_count = 0, nonuser_kind = -1;
		struct xg_vm_hold *h;
		struct xg_vm_run *runs[XG_VM_HOLD_CHUNK_PAGES] = { NULL };

		if (chunk > (int)XG_VM_HOLD_CHUNK_PAGES)
			chunk = (int)XG_VM_HOLD_CHUNK_PAGES;
		if ((h = malloc(sizeof(*h), M_XGVM, M_WAITOK | M_ZERO)) == NULL)
			goto fail;
		h->refs = 1;	/* this chunk's own; dropped at the end of the chunk */
		h->npages = (u_int)chunk;
		h->xm = xg_vm_x_hold_user(start + ptoa((vm_offset_t)off), (unsigned int)chunk,
		    (prot & VM_PROT_WRITE) != 0, pa);
		if (h->xm == NULL) {
			free(h, M_XGVM);
			goto fail;
		}
		atomic_add_long(&xg_vm_userptr_holds_live, 1);

		const size_t stride = sizeof(struct xg_vm_run) + sizeof(struct vm_page);
		struct xg_vm_run *block = NULL;
		int j = 0;

		for (int i = 0; i < chunk; i++)
			__builtin_prefetch(xg_vm_user_bucket(pa[i]));
		mtx_lock(&xg_vm_mtx);
		for (int i = 0; i < chunk; i++)
			__builtin_prefetch(*xg_vm_user_bucket(pa[i]));
		while (j < chunk) {
			struct xg_vm_run **slot = xg_vm_user_slot(pa[j]);
			struct xg_vm_run *r = *slot;
			u_int x;

			if (r == NULL && block == NULL) {
				/* A fully shared chunk needs no page storage. Recheck after sleeping. */
				mtx_unlock(&xg_vm_mtx);
				block = malloc((chunk - j) * stride, M_XGVM, M_WAITOK | M_ZERO);
				mtx_lock(&xg_vm_mtx);
				if (block == NULL)
					break;
				continue;
			}
			if (r == NULL) {
				r = XG_VM_RUN_PCTRIE_LOOKUP_LE(&xg_vm_runs, pa[j]);
				if (r != NULL && pa[j] < r->pa + ptoa(r->npages)) {
					nonuser_kind = r->kind;
					break;
				}
				r = (struct xg_vm_run *)((char *)block + new_count * stride);
				r->pa = pa[j];
				r->kind = XG_RUN_USER;
				r->npages = 1;
				r->block = block;
				r->hold = h;
				xg_vm_page_init(&r->pages[0], pa[j], VM_MEMATTR_DEFAULT);
				r->pages[0].ref_count = 1;
				*slot = r;
				runs[j++] = r;
				ma[wired++] = &r->pages[0];
				new_count++;
				continue;
			}
			x = atomic_load_int(&r->pages[0].ref_count);
			while (VPRC_WIRE_COUNT(x) != 0 &&
			    !atomic_fcmpset_int(&r->pages[0].ref_count, &x, x + 1))
				;
			if (VPRC_WIRE_COUNT(x) == 0) {
				/* Let the last unwire remove the owner. Never resurrect it. */
				mtx_unlock(&xg_vm_mtx);
				pause("xgvmusr", 1);
				mtx_lock(&xg_vm_mtx);
				continue;
			}
			j++;
			ma[wired++] = &r->pages[0];
			overlap_count++;
		}
		mtx_unlock(&xg_vm_mtx);
		/* Our wire on every new run keeps it alive through compaction or rollback. */
		if (new_count != 0) {
			block->nlive = new_count;
			h->refs += new_count;
		} else
			free(block, M_XGVM);
		if (j != chunk) {
			/* a shim page mapped into a process (a GEM buffer's own pages): i915 refuses such userptrs too */
			static volatile u_int logs;
			if (nonuser_kind >= 0 && atomic_fetchadd_int(&logs, 1) < 8)
				printf("xegfx: userptr hold: page %d of 0x%lx (+%d) is a shim page (run kind %d), not user memory\n",
				    off + j, (unsigned long)start, total, nonuser_kind);
			xg_vm_hold_put(h);
			goto fail;
		}
		if (overlap_count != 0)
			atomic_add_long(&xg_vm_userptr_overlaps, overlap_count);

		/*
		 * Round 58 (r58): Partial-overlap compaction. When a 64-page chunk has both
		 * overlapping pages and newly wired pages, retaining the oversized 64-page hold
		 * double-wires and double-counts the overlapping pages in xg_userptr_pages.
		 * Create tight contiguous sub-run holds covering only the newly inserted pages
		 * while h still pins the chunk, rebind r->hold, then release h.
		 */
		if (overlap_count > 0 && new_count > 0) {
			unsigned long long sub_pa[XG_VM_HOLD_CHUNK_PAGES];

			for (int j = 0; j < chunk; ) {
				int sub_start, sub_len;
				struct xg_vm_hold *sh;

				if (runs[j] == NULL) {
					j++;
					continue;
				}
				sub_start = j;
				while (j < chunk && runs[j] != NULL)
					j++;
				sub_len = j - sub_start;
				sh = malloc(sizeof(*sh), M_XGVM, M_WAITOK | M_ZERO);
				if (sh == NULL)
					continue;
				sh->xm = xg_vm_x_hold_user(start + ptoa((vm_offset_t)(off + sub_start)),
				    (unsigned int)sub_len, (prot & VM_PROT_WRITE) != 0, sub_pa);
				if (sh->xm == NULL ||
				    memcmp(sub_pa, &pa[sub_start], (size_t)sub_len * sizeof(pa[0])) != 0) {
					if (sh->xm != NULL)
						xg_vm_x_release(sh->xm);
					free(sh, M_XGVM);
					continue;
				}
				sh->refs = (u_int)sub_len;
				sh->npages = (u_int)sub_len;
				atomic_add_long(&xg_vm_userptr_holds_live, 1);
				for (int k = 0; k < sub_len; k++)
					atomic_store_rel_ptr((volatile uintptr_t *)&runs[sub_start + k]->hold,
					    (uintptr_t)sh);
				atomic_subtract_int(&h->refs, (u_int)sub_len);
			}
		}

		xg_vm_hold_put(h);
		off += chunk;
	}
	return (total);
fail:
	xg_vm_unpin_user_pages(ma, wired);
	return (-1);
}

/* GEM mmap into a process needs IOMemoryDescriptor::createMappingInTask on the object's pages (docs/xg_vm.md) */
int
vm_map_find(vm_map_t map, vm_object_t object, vm_ooffset_t offset, vm_offset_t *addr, vm_size_t length,
    vm_offset_t max_addr, int find_space, vm_prot_t prot, vm_prot_t max, int cow)
{
	printf("xegfx: vm: vm_map_find (legacy GEM mmap) is not implemented yet\n");
	return (KERN_NO_SPACE);
}

int
vm_mmap_object(vm_map_t map, vm_offset_t *addr, vm_size_t size, vm_prot_t prot, vm_prot_t maxprot, int flags,
    vm_object_t object, vm_ooffset_t foff, boolean_t writecounted, struct thread *td)
{
	printf("xegfx: vm: vm_mmap_object (DRM mmap) is not implemented yet\n");
	return (ENODEV);
}

int
vm_mmap_to_errno(int rv)
{
	switch (rv) {
	case KERN_SUCCESS:
		return (0);
	case KERN_INVALID_ADDRESS:
	case KERN_NO_SPACE:
		return (ENOMEM);
	case KERN_PROTECTION_FAILURE:
		return (EACCES);
	default:
		return (EINVAL);
	}
}

int
vm_fault_disable_pagefaults(void)
{
	return (curthread_pflags_set(TDP_NOFAULTING | TDP_RESETSPUR));
}

void
vm_fault_enable_pagefaults(int save)
{
	curthread_pflags_restore(save);
}

/*
 * XNU's copyin resolves faults by sleeping; FreeBSD's _nofault variants may fail instead, so they fail inside a
 * critical section (where sleeping is not allowed) and otherwise copy normally.
 */
int
copyin_nofault(const void * __restrict udaddr, void * _Nonnull __restrict kaddr, size_t len)
{
	if (curthread->td_critnest != 0)
		return (EFAULT);
	return (copyin(udaddr, kaddr, len));
}

int
copyout_nofault(const void * _Nonnull __restrict kaddr, void * __restrict udaddr, size_t len)
{
	if (curthread->td_critnest != 0)
		return (EFAULT);
	return (copyout(kaddr, udaddr, len));
}

/* cache zones need uma_zalloc to call the import function, which xg_mem.c's zones do not do yet */
uma_zone_t
uma_zcache_create(const char *name, int size, uma_ctor ctor, uma_dtor dtor, uma_init zinit, uma_fini zfini,
    uma_import zimport, uma_release zrelease, void *arg, int flags)
{
	xg_unimpl("uma_zcache_create");
}

/* ---- the FreeBSD DMAP as lookups: XNU gives kexts no direct map of RAM ---- */

__noinline void *
xg_vm_phys_to_kva(vm_paddr_t pa)
{
	struct xg_vm_run *r;
	struct xg_vm_pmap *p, *n;
	struct xg_vm_kmap *k;
	vm_paddr_t page = trunc_page(pa);
	bool had_owner, lost, strict, unowned;
	void *kva, *ret = NULL;

	xg_vm_init();
	mtx_lock(&xg_vm_mtx);
	r = xg_vm_lookup(pa);
	had_owner = (r != NULL);
	if (r != NULL && r->kva != NULL)
		ret = r->kva + (pa - r->pa);
	else if ((p = XG_VM_PMAP_PCTRIE_LOOKUP(&xg_vm_pmaps, page)) != NULL)
		ret = (char *)p->kva + (pa & PAGE_MASK);
	mtx_unlock(&xg_vm_mtx);
	if (ret != NULL)
		return (ret);
	strict = atomic_load_acq_int((volatile u_int *)&xg_vm_strict) != 0;
	if (!had_owner && strict && xg_vm_is_ram(page)) {
		xg_vm_refuse(XG_REF_PHYS, pa, __builtin_return_address(0));
		return (xg_vm_zero_page + (pa & PAGE_MASK));
	}
	if (curthread->td_critnest != 0 || xg_in_atomic()) {
		static volatile u_int crit_logs;
		if (atomic_fetchadd_int(&crit_logs, 1) < 8)
			printf("xegfx: vm: PHYS_TO_DMAP(0x%lx) skipped new map in critical/atomic context (caller %p)\n",
			    (u_long)pa, __builtin_return_address(0));
		return (NULL);
	}
	/* the lock was dropped: look the owner up again and keep the page until the mapping is recorded or gone */
	mtx_lock(&xg_vm_mtx);
	r = xg_vm_owner(page, &unowned);
	if (r != NULL)
		r->pins++;
	mtx_unlock(&xg_vm_mtx);
	if (unowned && (had_owner || strict)) {
		xg_vm_refuse(had_owner ? XG_REF_LOST : XG_REF_PHYS, pa, __builtin_return_address(0));
		return (xg_vm_zero_page + (pa & PAGE_MASK));
	}
	if (unowned)
		xg_vm_note_unowned(XG_REF_PHYS, pa, __builtin_return_address(0));
	if (r != NULL && r->kva != NULL) {	/* a new run with its own mapping */
		ret = r->kva + (pa - r->pa);
		xg_vm_run_unpin(r);
		return (ret);
	}
	n = malloc(sizeof(*n), M_XGVM, M_WAITOK | M_ZERO);
	k = malloc(sizeof(*k), M_XGVM, M_WAITOK | M_ZERO);
	if (n == NULL || k == NULL) {
		free(n, M_XGVM);
		free(k, M_XGVM);
		xg_vm_run_unpin(r);
		return (NULL);
	}
	if ((n->xm = xg_vm_x_map_phys(page, PAGE_SIZE, XG_VM_CACHE_DEFAULT, &kva)) == NULL) {
		free(n, M_XGVM);
		free(k, M_XGVM);
		xg_vm_run_unpin(r);
		panic("xegfx: vm: cannot map physical page 0x%lx", (u_long)page);
	}
	n->pa = page;
	n->kva = kva;
	n->unowned = unowned;
	k->kva = (vm_offset_t)kva;
	k->size = PAGE_SIZE;
	k->kind = XG_KM_PMAP;
	k->pa = page;
	k->xm = NULL;		/* owned by the pmap entry */
	mtx_lock(&xg_vm_mtx);
	/* check the pinned owner first: a mapping found now may belong to a replacement owner of the same page */
	lost = (r != NULL && r->dying);
	if (!lost) {
		p = XG_VM_PMAP_PCTRIE_LOOKUP(&xg_vm_pmaps, page);
		if (p == NULL && XG_VM_PMAP_PCTRIE_INSERT(&xg_vm_pmaps, n) == 0) {
			atomic_add_int(&xg_vm_pmap_count, 1);
			xg_vm_pmaps_unowned += n->unowned;
			if (XG_VM_KMAP_PCTRIE_INSERT(&xg_vm_kmaps, k) == 0) {
				n->k = k;
				k = NULL;
			}
			p = n;
			n = NULL;
		}
		if (p != NULL)
			ret = (char *)p->kva + (pa & PAGE_MASK);
	}
	mtx_unlock(&xg_vm_mtx);
	free(k, M_XGVM);
	if (n != NULL) {	/* lost owner, raced with another mapper, or no trie node */
		xg_vm_x_release(n->xm);
		free(n, M_XGVM);
	}
	xg_vm_run_unpin(r);	/* after the mapping is recorded or released: this may give the page back */
	if (lost) {
		xg_vm_refuse(XG_REF_LOST, pa, __builtin_return_address(0));
		return (xg_vm_zero_page + (pa & PAGE_MASK));
	}
	if (ret == NULL)
		panic("xegfx: vm: no memory to record the mapping of 0x%lx", (u_long)page);
	return (ret);
}

vm_paddr_t
xg_vm_kva_to_phys(vm_offset_t va)
{
	return (pmap_kextract(va));
}

int
xg_vm_virt_in_dmap(vm_offset_t va)
{
	struct xg_vm_kmap *k;
	int in;

	mtx_lock(&xg_vm_mtx);
	k = xg_vm_kmap_find_locked(va);
	in = k != NULL && (k->kind == XG_KM_PAGES || k->kind == XG_KM_PMAP);
	mtx_unlock(&xg_vm_mtx);
	return (in);
}

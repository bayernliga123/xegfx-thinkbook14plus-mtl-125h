/*
 * XeGfx: FreeBSD malloc(9), contigmalloc and UMA zones on XNU's IOMalloc family. FreeBSD's free() takes no size and
 * XNU's IOFree needs one, so every block carries a 16-byte header with its size.
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/malloc.h>
#include <vm/vm.h>
#include <vm/uma.h>
#include <machine/atomic.h>
#include <machine/cpu.h>
#include "xg_xnu.h"

MALLOC_DEFINE(M_TEMP, "temp", "misc temporary data buffers");
MALLOC_DEFINE(M_DEVBUF, "devbuf", "device driver memory");

#define XG_HDR		16
#define XG_MAGIC	0x5867414cu	/* "XgAL" */
#define XG_DFREE_CONTIG	((size_t)1 << (sizeof(size_t) * 8 - 1))
/* pool: 0 for an IOMalloc block, else 1 + the reserve class it came from */
struct xg_hdr { size_t size; uint32_t magic; uint32_t pool; };
struct xg_dfree { struct xg_dfree *next; size_t total; };
_Static_assert(sizeof(struct xg_dfree) <= XG_HDR, "xg_dfree fits inside xg_hdr");
size_t malloc_usable_size(const void *addr);
bool xg_in_atomic(void);

static struct xg_dfree *xg_dfree_head;
static volatile u_int xg_dfree_lock;

static int
xg_mem_raw_lock(volatile u_int *l, const char *kind, const char *file, int line)
{
	int en = ml_set_interrupts_enabled(0);
	struct xg_spin s = { 0, 0, 0 };

	while (!atomic_cmpset_acq_int(l, 0, 1)) {
		while (*l != 0) {
			cpu_spinwait();
			xg_spin_note(&s, kind, NULL, file, line, 0);
		}
	}
	return (en);
}

static void
xg_mem_raw_unlock(volatile u_int *l, int en)
{
	atomic_store_rel_int(l, 0);
	ml_set_interrupts_enabled(en);
}

static void
xg_dfree_drain(void)
{
	struct xg_dfree *list, *next;
	int en;

	en = xg_mem_raw_lock(&xg_dfree_lock, "dfree", __FILE__, __LINE__);
	list = xg_dfree_head;
	xg_dfree_head = NULL;
	xg_mem_raw_unlock(&xg_dfree_lock, en);
	while (list != NULL) {
		size_t raw = list->total;
		bool is_contig = (raw & XG_DFREE_CONTIG) != 0;
		size_t total = raw & ~XG_DFREE_CONTIG;

		next = list->next;
		if (is_contig)
			IOFreeContiguous(list, total);
		else
			IOFree(list, total);
		list = next;
	}
}

/*
 * M_NOWAIT reserve. Linux GFP_ATOMIC callers allocate under spinlocks (i915_active_add_request in execbuffer), and
 * IOMalloc may block for a zone refill there: N-237 panicked "blocking while holding a spinlock". So M_NOWAIT takes
 * a preallocated block of its size class under a spin word and never enters the allocator; a thread call tops the
 * classes up from a context that may sleep.
 *
 * Classes cover 64 B through 64 KiB (including the 16-byte header) with per-class bounded capacities sized for
 * Meteor Lake i915/xg_vm bursts (larger 128B/256B pools for active/pctrie/vm_run traffic, plus 16K/32K/64K buckets
 * for scatterlist/kva_alloc/execbuf/GuC buffers). Refill triggers proactively at 75% fill and batches IOMalloc
 * outside the IRQ-off spinlock to keep lock hold times minimal.
 */
#define XG_NW_CLASSES		11		/* 64 .. 65536 bytes including the header */
#define XG_NW_MAX_SIZE		((size_t)64 << (XG_NW_CLASSES - 1))
#define XG_NW_REFILL_BATCH_MAX	32

#define XG_NW_CAP_0		4096u	/*    64 B:  256 KiB */
#define XG_NW_CAP_1		8192u	/*   128 B: 1024 KiB */
#define XG_NW_CAP_2		8192u	/*   256 B: 2048 KiB */
#define XG_NW_CAP_3		4096u	/*   512 B: 2048 KiB */
#define XG_NW_CAP_4		4096u	/*  1024 B: 4096 KiB */
#define XG_NW_CAP_5		4096u	/*  2048 B: 8192 KiB */
#define XG_NW_CAP_6		4096u	/*  4096 B: 16384 KiB */
#define XG_NW_CAP_7		4096u	/*  8192 B: 32768 KiB */
#define XG_NW_CAP_8		256u	/* 16384 B: 4096 KiB */
#define XG_NW_CAP_9		128u	/* 32768 B: 4096 KiB */
#define XG_NW_CAP_10		64u	/* 65536 B: 4096 KiB */
#define XG_NW_TOTAL_SLOTS	(XG_NW_CAP_0 + XG_NW_CAP_1 + XG_NW_CAP_2 + XG_NW_CAP_3 + \
				 XG_NW_CAP_4 + XG_NW_CAP_5 + XG_NW_CAP_6 + XG_NW_CAP_7 + \
				 XG_NW_CAP_8 + XG_NW_CAP_9 + XG_NW_CAP_10)

struct xg_nw_cfg {
	u_int	cap;
	u_int	low;
	u_int	batch;
};

static const struct xg_nw_cfg xg_nw_cfg[XG_NW_CLASSES] = {
	{ XG_NW_CAP_0,  (XG_NW_CAP_0  * 3u) / 4u, 32u },
	{ XG_NW_CAP_1,  (XG_NW_CAP_1  * 3u) / 4u, 32u },
	{ XG_NW_CAP_2,  (XG_NW_CAP_2  * 3u) / 4u, 32u },
	{ XG_NW_CAP_3,  (XG_NW_CAP_3  * 3u) / 4u, 32u },
	{ XG_NW_CAP_4,  (XG_NW_CAP_4  * 3u) / 4u, 32u },
	{ XG_NW_CAP_5,  (XG_NW_CAP_5  * 3u) / 4u, 32u },
	{ XG_NW_CAP_6,  (XG_NW_CAP_6  * 3u) / 4u, 32u },
	{ XG_NW_CAP_7,  (XG_NW_CAP_7  * 3u) / 4u, 16u },
	{ XG_NW_CAP_8,  (XG_NW_CAP_8  * 3u) / 4u,  8u },
	{ XG_NW_CAP_9,  (XG_NW_CAP_9  * 3u) / 4u,  4u },
	{ XG_NW_CAP_10, (XG_NW_CAP_10 * 3u) / 4u,  4u },
};

struct xg_nw_class {
	volatile u_int	lock;
	volatile u_int	count;
	u_int		cap;
	u_int		low;
	u_int		batch;
	void		**items;
} __aligned(CACHE_LINE_SIZE);

static void *xg_nw_storage[XG_NW_TOTAL_SLOTS];
static struct xg_nw_class xg_nw[XG_NW_CLASSES];
static xg_call_t xg_nw_call;
static volatile u_int xg_nw_state;	/* 0 cold, 1 starting, 2 up */
static volatile u_int xg_nw_pending, xg_nw_need_mask, xg_nw_misses, xg_nw_oversize;

_Static_assert(sizeof(size_t) == sizeof(unsigned long), "64-bit size_t expected");
_Static_assert(XG_NW_CLASSES <= 31, "xg_nw_need_mask bitmask fits in u_int");

static inline size_t
xg_nw_size(int c)
{
	return ((size_t)64 << c);
}

static inline int
xg_nw_class_of(size_t total)
{
	if (total <= 64)
		return (0);
	if (total > XG_NW_MAX_SIZE)
		return (-1);
	return ((int)(sizeof(unsigned long) * 8 - 6) - __builtin_clzl((unsigned long)(total - 1)));
}

static int
xg_nw_lock(struct xg_nw_class *k)
{
	return (xg_mem_raw_lock(&k->lock, "nowait reserve", __FILE__, __LINE__));
}

static void
xg_nw_unlock(struct xg_nw_class *k, int en)
{
	xg_mem_raw_unlock(&k->lock, en);
}

static void
xg_nw_kick(void)
{
	if (xg_nw_call != NULL && atomic_cmpset_acq_int(&xg_nw_pending, 0, 1))
		thread_call_enter1_delayed(xg_nw_call, NULL, 0);
}

static void
xg_nw_refill_class(int c)
{
	struct xg_nw_class *k = &xg_nw[c];
	size_t sz = xg_nw_size(c);
	void *batch[XG_NW_REFILL_BATCH_MAX];

	for (;;) {
		u_int have = atomic_load_acq_int(&k->count);
		u_int want, got = 0, pushed = 0;
		int en;

		if (have >= k->cap)
			break;
		want = k->cap - have;
		if (want > k->batch)
			want = k->batch;
		for (; got < want; got++) {
			batch[got] = IOMalloc(sz);
			if (batch[got] == NULL)
				break;
		}
		if (got == 0)
			break;
		en = xg_nw_lock(k);
		while (pushed < got && k->count < k->cap)
			k->items[k->count++] = batch[pushed++];
		xg_nw_unlock(k, en);
		for (u_int i = pushed; i < got; i++)
			IOFree(batch[i], sz);
		if (got < want || pushed < got)
			break;
	}
}

static void
xg_nw_refill(void *p0, void *p1)
{
	for (int pass = 0; pass < 4; pass++) {
		u_int urgent;

		(void)atomic_swap_int(&xg_nw_pending, 0);
		xg_dfree_drain();
		urgent = atomic_swap_int(&xg_nw_need_mask, 0);
		/* Refill classes that crossed their low watermark first */
		for (int c = 0; c < XG_NW_CLASSES; c++)
			if ((urgent & (1u << c)) != 0)
				xg_nw_refill_class(c);
		for (int c = 0; c < XG_NW_CLASSES; c++)
			if ((urgent & (1u << c)) == 0)
				xg_nw_refill_class(c);
		if (atomic_load_acq_ptr((volatile uintptr_t *)&xg_dfree_head) == 0 &&
		    atomic_load_acq_int(&xg_nw_need_mask) == 0)
			return;
	}
	/* More work arrived during 4 passes: re-arm without hogging the thread call */
	xg_nw_kick();
}

/* from the first M_WAITOK allocation: that context may sleep, so the reserve is filled there once */
static void
xg_nw_start(void)
{
	size_t off = 0;

	if (!atomic_cmpset_int(&xg_nw_state, 0, 1))
		return;
	for (int c = 0; c < XG_NW_CLASSES; c++) {
		xg_nw[c].items = &xg_nw_storage[off];
		xg_nw[c].cap = xg_nw_cfg[c].cap;
		xg_nw[c].low = xg_nw_cfg[c].low;
		xg_nw[c].batch = xg_nw_cfg[c].batch;
		off += xg_nw_cfg[c].cap;
	}
	xg_nw_call = thread_call_allocate_with_options(xg_nw_refill, NULL, XG_TC_PRIORITY_KERNEL, 0);
	xg_nw_refill(NULL, NULL);
	atomic_store_rel_int(&xg_nw_state, 2);
}

static struct xg_hdr *
xg_nw_take_one(int c)
{
	struct xg_nw_class *k = &xg_nw[c];
	struct xg_hdr *h = NULL;
	u_int left = 0;
	int en;

	en = xg_nw_lock(k);
	if (k->count > 0) {
		h = k->items[--k->count];
		left = k->count;
	}
	xg_nw_unlock(k, en);
	if (left < k->low) {
		atomic_set_int(&xg_nw_need_mask, 1u << c);
		xg_nw_kick();
	}
	if (h != NULL)
		h->pool = (uint32_t)c + 1;
	return (h);
}

static struct xg_hdr *
xg_nw_spill(int c)
{
	int lim = c + 2 < XG_NW_CLASSES ? c + 2 : XG_NW_CLASSES - 1;

	for (int c2 = c + 1; c2 <= lim; c2++) {
		struct xg_hdr *h = xg_nw_take_one(c2);
		if (h != NULL)
			return (h);
	}
	return (NULL);
}

static struct xg_hdr *
xg_nw_take(size_t total, bool allow_spill)
{
	int c = xg_nw_class_of(total);
	struct xg_hdr *h;

	if (c < 0) {
		atomic_add_int(&xg_nw_oversize, 1);
		return (NULL);
	}
	h = xg_nw_take_one(c);
	if (h != NULL)
		return (h);
	if (allow_spill && (h = xg_nw_spill(c)) != NULL)
		return (h);
	atomic_add_int(&xg_nw_misses, 1);
	return (NULL);
}

/* true when the block went back to its class; a full class leaves it to the caller's IOFree */
static bool
xg_nw_give(struct xg_hdr *h)
{
	uint32_t idx = h->pool - 1;
	struct xg_nw_class *k;
	bool kept = false;
	int en;

	if (idx >= XG_NW_CLASSES)
		panic("xegfx: corrupt pool index %u in xg_nw_give", h->pool);
	k = &xg_nw[idx];
	en = xg_nw_lock(k);
	if (k->count < k->cap) {
		k->items[k->count++] = h;
		kept = true;
	}
	xg_nw_unlock(k, en);
	return (kept);
}

void
malloc_init(void *data)
{
}

void
malloc_uninit(void *data)
{
}

void *
(malloc)(size_t size, struct malloc_type *type, int flags)
{
	struct xg_hdr *h = NULL;
	bool in_atomic = false;
	bool nowait;

	if (size > SIZE_MAX - XG_HDR || size >= XG_DFREE_CONTIG - XG_HDR)
		return (NULL);
	if ((flags & M_NOWAIT) != 0) {
		nowait = true;
		if (atomic_load_acq_int(&xg_nw_state) == 2) {
			int c = xg_nw_class_of(size + XG_HDR);
			if (c >= 0) {
				h = xg_nw_take_one(c);
				if (h == NULL) {
					in_atomic = xg_in_atomic();
					if (in_atomic)
						h = xg_nw_spill(c);
					if (h == NULL)
						atomic_add_int(&xg_nw_misses, 1);
				}
			} else {
				atomic_add_int(&xg_nw_oversize, 1);
				in_atomic = xg_in_atomic();
			}
		} else {
			in_atomic = xg_in_atomic();
		}
	} else {
		in_atomic = xg_in_atomic();
		nowait = in_atomic;
		if (in_atomic && atomic_load_acq_int(&xg_nw_state) == 2)
			h = xg_nw_take(size + XG_HDR, true);
	}
	if (h != NULL) {
		if (flags & M_ZERO)
			memset((char *)h + XG_HDR, 0, size);
	} else {
		if (!nowait && atomic_load_acq_int(&xg_nw_state) == 0)
			xg_nw_start();
		/* never call IOMalloc in atomic/critical context if the reserve missed */
		if (in_atomic)
			return (NULL);
		h = (flags & M_ZERO) ? IOMallocZero(size + XG_HDR) : IOMalloc(size + XG_HDR);
		if (h == NULL) {
			if (flags & M_WAITOK)
				panic("xegfx: malloc(%zu, %s) failed with M_WAITOK", size, type ? type->ks_shortdesc : "?");
			return (NULL);
		}
		h->pool = 0;
	}
	h->size = size;
	h->magic = XG_MAGIC;
	return ((char *)h + XG_HDR);
}

/*
 * contigmalloc blocks are recorded by address: LinuxKPI's kmalloc hands every request above a page to contigmalloc
 * but frees it with plain free(), which FreeBSD resolves through its slab lookup (N-218 panicked in free() on a
 * 13.6 KiB drm device). Contig blocks are page-aligned and header blocks never are, so only aligned pointers look here.
 */
#define XG_CONTIG_BUCKETS 1024
struct xg_contig { void *addr; unsigned long size; struct xg_contig *next; };
static struct xg_contig *xg_contig_tab[XG_CONTIG_BUCKETS];
static volatile u_int xg_contig_lock;

static u_int
xg_contig_bucket(const void *p)
{
	return ((u_int)(((uintptr_t)p >> PAGE_SHIFT) & (XG_CONTIG_BUCKETS - 1)));
}

static int
xg_contig_lock_acquire(void)
{
	return (xg_mem_raw_lock(&xg_contig_lock, "contig table", __FILE__, __LINE__));
}

static void
xg_contig_lock_release(int en)
{
	xg_mem_raw_unlock(&xg_contig_lock, en);
}

static void
xg_iofree_enqueue(void *ptr, size_t total, bool is_contig)
{
	struct xg_dfree *d = (struct xg_dfree *)ptr;
	int en;

	d->total = total | (is_contig ? XG_DFREE_CONTIG : 0);
	en = xg_mem_raw_lock(&xg_dfree_lock, "dfree", __FILE__, __LINE__);
	d->next = xg_dfree_head;
	xg_dfree_head = d;
	xg_mem_raw_unlock(&xg_dfree_lock, en);
	xg_nw_kick();
}

static void
xg_iofree_safe(void *ptr, size_t total)
{
	if (xg_in_atomic() && total >= sizeof(struct xg_dfree)) {
		xg_iofree_enqueue(ptr, total, false);
		return;
	}
	IOFree(ptr, total);
}

static void
xg_iofree_contig_safe(void *ptr, unsigned long csize)
{
	if (xg_in_atomic() && csize >= sizeof(struct xg_dfree)) {
		xg_iofree_enqueue(ptr, (size_t)csize, true);
		return;
	}
	IOFreeContiguous(ptr, csize);
}

/* the block's size, 0 if p is not a contigmalloc block; remove drops the record */
static unsigned long
xg_contig_find(const void *p, bool remove)
{
	struct xg_contig **pp, *c;
	unsigned long size = 0;
	int en;

	if (p == NULL || ((uintptr_t)p & PAGE_MASK) != 0)
		return (0);
	en = xg_contig_lock_acquire();
	for (pp = &xg_contig_tab[xg_contig_bucket(p)]; (c = *pp) != NULL; pp = &c->next) {
		if (c->addr == p) {
			size = c->size;
			if (remove)
				*pp = c->next;
			break;
		}
	}
	xg_contig_lock_release(en);
	if (remove && c != NULL)
		xg_iofree_safe(c, sizeof(*c));
	return (size);
}

static struct xg_hdr *
xg_hdr_of(const void *p)
{
	struct xg_hdr *h = (struct xg_hdr *)((const char *)p - XG_HDR);

	if (h->magic != XG_MAGIC)
		panic("xegfx: free of %p, not a malloc block (magic 0x%x)", p, h->magic);
	return (h);
}

void
free(void *addr, struct malloc_type *type)
{
	struct xg_hdr *h;
	size_t total;
	unsigned long csize;

	if (addr == NULL)
		return;
	if ((csize = xg_contig_find(addr, true)) != 0) {
		xg_iofree_contig_safe(addr, csize);
		return;
	}
	h = xg_hdr_of(addr);
	h->magic = 0;
	if (h->pool != 0) {
		if (xg_nw_give(h))
			return;
		total = xg_nw_size((int)h->pool - 1);
	} else {
		total = h->size + XG_HDR;
	}
	xg_iofree_safe(h, total);
}

/* for debug.xegfx_mem: the reserve's fill per class and how often M_NOWAIT missed or exceeded 64 KiB */
void
xg_mem_diag(char *buf, unsigned long len)
{
	int n = snprintf(buf, len, "nowait reserve");

	for (int c = 0; c < XG_NW_CLASSES && n > 0 && (unsigned long)n < len; c++) {
		int r = snprintf(buf + n, len - (unsigned long)n, " %zu:%u",
		    xg_nw_size(c), atomic_load_acq_int(&xg_nw[c].count));
		if (r < 0)
			return;
		n += r;
	}
	if (n > 0 && (unsigned long)n < len)
		snprintf(buf + n, len - (unsigned long)n, ", misses %u oversize %u",
		    atomic_load_acq_int(&xg_nw_misses), atomic_load_acq_int(&xg_nw_oversize));
}

void
zfree(void *addr, struct malloc_type *type)
{
	if (addr != NULL)
		explicit_bzero(addr, malloc_usable_size(addr));
	free(addr, type);
}

size_t
malloc_usable_size(const void *addr)
{
	unsigned long csize = xg_contig_find(addr, false);

	return (addr == NULL ? 0 : csize != 0 ? csize : xg_hdr_of(addr)->size);
}

size_t
malloc_size(size_t size)
{
	return (size);
}

void *
realloc(void *addr, size_t size, struct malloc_type *type, int flags)
{
	void *n;
	size_t old;

	if (addr == NULL)
		return (malloc(size, type, flags));
	old = malloc_usable_size(addr);
	if (size <= old)
		return (addr);
	if ((n = malloc(size, type, flags)) == NULL)
		return (NULL);
	memcpy(n, addr, old);
	free(addr, type);
	return (n);
}

void *
mallocarray(size_t nmemb, size_t size, struct malloc_type *type, int flags)
{
	if (WOULD_OVERFLOW(nmemb, size))
		panic("xegfx: mallocarray(%zu, %zu) overflows", nmemb, size);
	return (malloc(nmemb * size, type, flags));
}

void *
malloc_domainset(size_t size, struct malloc_type *type, struct domainset *ds, int flags)
{
	return (malloc(size, type, flags));
}

char *
strdup(const char *s, struct malloc_type *type)
{
	size_t n = strlen(s) + 1;
	char *d = malloc(n, type, M_WAITOK);

	memcpy(d, s, n);
	return (d);
}

/* physically contiguous memory: XNU's allocator gives no physical range control, so a block outside
 * [low, high] or across the boundary is refused (logged) rather than handed out */
void *
contigmalloc(unsigned long size, struct malloc_type *type, int flags, vm_paddr_t low, vm_paddr_t high,
    unsigned long alignment, vm_paddr_t boundary)
{
	unsigned long long pa = 0;
	void *p;

	/* IOMallocContiguous and IOMalloc may sleep; refuse safely in non-sleepable context */
	if (xg_in_atomic())
		return (NULL);
	size = round_page(size);
	p = IOMallocContiguous(size, MAX(alignment, PAGE_SIZE), &pa);
	if (p == NULL)
		return (NULL);
	if (pa < low || pa + size - 1 > high ||
	    (boundary != 0 && (pa & ~(boundary - 1)) != ((pa + size - 1) & ~(boundary - 1)))) {
		printf("xegfx: contigmalloc(%lu) got 0x%llx, outside [0x%lx, 0x%lx] or boundary 0x%lx\n",
		    size, pa, (u_long)low, (u_long)high, (u_long)boundary);
		IOFreeContiguous(p, size);
		return (NULL);
	}
	if (flags & M_ZERO)
		memset(p, 0, size);
	{
		struct xg_contig *c = IOMalloc(sizeof(*c));
		u_int b = xg_contig_bucket(p);

		if (c == NULL) {
			IOFreeContiguous(p, size);
			return (NULL);
		}
		c->addr = p;
		c->size = size;
		{
			int en = xg_contig_lock_acquire();
			c->next = xg_contig_tab[b];
			xg_contig_tab[b] = c;
			xg_contig_lock_release(en);
		}
	}
	return (p);
}

void *
contigmalloc_domainset(unsigned long size, struct malloc_type *type, struct domainset *ds, int flags,
    vm_paddr_t low, vm_paddr_t high, unsigned long alignment, vm_paddr_t boundary)
{
	return (contigmalloc(size, type, flags, low, high, alignment, boundary));
}

void
contigfree(void *addr, unsigned long size, struct malloc_type *type)
{
	unsigned long csize = xg_contig_find(addr, true);

	if (addr != NULL)
		xg_iofree_contig_safe(addr, csize != 0 ? csize : round_page(size));
}

/* UMA zones without caching: each item is a malloc block, ctor/dtor and init/fini run on every alloc/free */
struct uma_zone {
	const char *name;
	size_t size;
	uma_ctor ctor;
	uma_dtor dtor;
	uma_init init;
	uma_fini fini;
	uint32_t flags;
};

static MALLOC_DEFINE(M_XGUMA, "xguma", "UMA zone items");

unsigned int
uma_get_cache_align_mask(void)
{
	return (CACHE_LINE_SIZE - 1);
}

uma_zone_t
uma_zcreate(const char *name, size_t size, uma_ctor ctor, uma_dtor dtor, uma_init uminit, uma_fini fini,
    int align, uint32_t flags)
{
	uma_zone_t z = malloc(sizeof(*z), M_XGUMA, M_WAITOK | M_ZERO);

	z->name = name;
	z->size = size;
	z->ctor = ctor;
	z->dtor = dtor;
	z->init = uminit;
	z->fini = fini;
	z->flags = flags;
	return (z);
}

void
uma_zdestroy(uma_zone_t zone)
{
	free(zone, M_XGUMA);
}

void *
uma_zalloc_arg(uma_zone_t zone, void *arg, int flags)
{
	/* UMA_ZONE_ZINIT: every item is fresh memory here, so each one is zeroed (SLAB_TYPESAFE_BY_RCU caches) */
	void *item = malloc(zone->size, M_XGUMA, flags | ((zone->flags & UMA_ZONE_ZINIT) != 0 ? M_ZERO : 0));

	if (item == NULL)
		return (NULL);
	if (zone->init != NULL && zone->init(item, (int)zone->size, flags) != 0)
		goto fail;
	if (zone->ctor != NULL && zone->ctor(item, (int)zone->size, arg, flags) != 0) {
		if (zone->fini != NULL)
			zone->fini(item, (int)zone->size);
		goto fail;
	}
	return (item);
fail:
	free(item, M_XGUMA);
	return (NULL);
}

void
uma_zfree_arg(uma_zone_t zone, void *item, void *arg)
{
	if (item == NULL)
		return;
	if (zone->dtor != NULL)
		zone->dtor(item, (int)zone->size, arg);
	if (zone->fini != NULL)
		zone->fini(item, (int)zone->size);
	free(item, M_XGUMA);
}

void
uma_prealloc(uma_zone_t zone, int itemcnt)
{
}

void
uma_zone_reserve(uma_zone_t zone, int nitems)
{
}

/*
 * XeGfx vm: the IOKit half of the FreeBSD VM shim (shim/src/xnu/xg_vm.cpp), with plain C types so both the FreeBSD
 * side and the XNU side can include it. Every handle owns IOKit objects and is freed with xg_vm_x_release().
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#ifndef _XG_VM_XNU_H_
#define _XG_VM_XNU_H_
#ifdef __cplusplus
extern "C" {
#endif

typedef struct xg_vm_xmem *xg_vm_xmem_t;

/* cache modes, translated from VM_MEMATTR_* on the FreeBSD side */
#define	XG_VM_CACHE_DEFAULT	0	/* IOKit default: WB for RAM, UC for device memory */
#define	XG_VM_CACHE_WB		1
#define	XG_VM_CACHE_WC		2
#define	XG_VM_CACHE_UC		3
#define	XG_VM_CACHE_WT		4

/* wired, physically contiguous RAM below physmask (its low zero bits give the alignment) */
xg_vm_xmem_t xg_vm_x_alloc(unsigned long long size, unsigned long long physmask, int cache, void **kva,
    unsigned long long *pa);
/* kernel mapping of a physical range (device memory or RAM) */
xg_vm_xmem_t xg_vm_x_map_phys(unsigned long long pa, unsigned long long size, int cache, void **kva);
/* kernel VA reserved by a pageable buffer mapping, filled later by xg_vm_x_map_at() */
xg_vm_xmem_t xg_vm_x_reserve(unsigned long long size, void **kva);
/* map n pages (physical addresses pa[]) over va, which lies inside the reservation resv */
xg_vm_xmem_t xg_vm_x_map_at(xg_vm_xmem_t resv, void *va, const unsigned long long *pa, unsigned int n, int cache);
/* put the reservation's own backing back over [va, va + size) */
int xg_vm_x_unmap_at(xg_vm_xmem_t resv, void *va, unsigned long long size);
void xg_vm_x_release(xg_vm_xmem_t xm);
/* wire npages of the calling process from uaddr (page aligned); pa[] gets each page; released by xg_vm_x_release */
xg_vm_xmem_t xg_vm_x_hold_user(unsigned long long uaddr, unsigned int npages, int writable, unsigned long long *pa);
struct vm_page;
void xg_vm_unpin_user_pages(struct vm_page **ma, unsigned long count);
/* map n physical ranges, in order, into the kernel at an address IOKit picks; *kva gets it */
xg_vm_xmem_t xg_vm_x_map_kernel(const unsigned long long *pa, const unsigned long long *len, unsigned int n, int cache,
    void **kva);
/* map n physical ranges, in order, into the calling process (writable or read-only); *uaddr gets the address */
xg_vm_xmem_t xg_vm_x_map_user(const unsigned long long *pa, const unsigned long long *len, unsigned int n, int cache,
    int writable, unsigned long long *uaddr);

/* physical address behind a wired kernel VA, 0 when none; may block (it wires the page for the lookup) */
unsigned long long xg_vm_x_kextract(const void *va);
unsigned long long xg_vm_x_memsize(void);
long long xg_vm_x_userptr_pages(void);
int xg_vm_x_memory_level(void);	/* memory pressure as macOS reports it: 1 normal, 2 warning, 4 critical; 0: cannot be read */
int xg_vm_x_memory_tight(void);	/* does macOS report memory pressure? Also yes when the level cannot be read */
int xg_vm_x_is_surface(unsigned long long uaddr, unsigned long long size);	/* in the calling process: writable IOSurface memory? */
int xg_vm_x_privileged(void);	/* is the caller WindowServer or root? */
void xg_i915_gem_wait_backlog(long long pages, unsigned int ms);
long long xg_i915_gem_free_backlog(void);	/* i915_gem_object.c: pages of closed objects not given back yet */
struct drm_i915_private;
void xg_i915_userptr_init(struct drm_i915_private *i915);	/* i915_gem_userptr.c: idle memory goes back when macOS needs it */
void xg_i915_userptr_watch(int on);
long long xg_vm_x_userptr_refused(void);
/* write back and invalidate CPU caches for a kernel range */
void xg_vm_x_flush(void *va, unsigned long long len);

extern int xg_vm_strict;
void xg_vm_add_dev_range(unsigned long long pa, unsigned long long size);
void xg_vm_add_opregion(unsigned long long asls);
bool xg_vm_add_stolen(unsigned long long dsm, unsigned long long gsm, unsigned int ggc);

#ifdef __cplusplus
}
#endif
#endif

/*
 * XeGfx vm: IOKit memory for the FreeBSD VM shim (physical page runs, kernel mappings with a cache mode, VA
 * reservations that pmap_qenter fills in place).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <IOKit/IOLib.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <mach/vm_param.h>
#include <mach/vm_region.h>
#include <mach/vm_statistics.h>
#include "xg_vm_xnu.h"
#include "xg_i915.h"
IOMemoryDescriptor *xg_seg_descriptor(IOAddressRange *r, unsigned int n);	/* xg_seg.cpp */
#include "xg_caller_policy.h"
#include <libkern/OSAtomic.h>
#include <sys/kauth.h>
#include <sys/proc.h>
#include <sys/sysctl.h>
extern "C" int xg_printf(const char *, ...) __attribute__((__format__(__printf__, 1, 2)));
static SInt32 xg_vm_hold_logs;
static SInt32 xg_vm_cap_logs;
static volatile SInt64 xg_userptr_pages;
static volatile SInt64 xg_userptr_refused;

extern "C" long long
xg_vm_x_userptr_pages(void)
{
	return (long long)xg_userptr_pages;
}

extern "C" long long
xg_vm_x_userptr_refused(void)
{
	return (long long)xg_userptr_refused;
}

struct xg_vm_xmem {
	IOMemoryDescriptor *md;
	IOMemoryMap *map;
	bool prepared;		/* md is wired (a user page hold): complete() before the release */
	unsigned int held_pages;
};

static IOOptionBits
xg_vm_cacheopt(int cache)
{
	switch (cache) {
	case XG_VM_CACHE_WB:
		return kIOMapCopybackCache;
	case XG_VM_CACHE_WC:
		return kIOMapWriteCombineCache;
	case XG_VM_CACHE_UC:
		return kIOMapInhibitCache;
	case XG_VM_CACHE_WT:
		return kIOMapWriteThruCache;
	default:
		return kIOMapDefaultCache;
	}
}

static xg_vm_xmem_t
xg_vm_xnew(IOMemoryDescriptor *md, IOMemoryMap *map)
{
	xg_vm_xmem_t xm = (xg_vm_xmem_t)IOMallocZero(sizeof(*xm));

	if (xm == nullptr) {
		if (map)
			map->release();
		if (md)
			md->release();
		return nullptr;
	}
	xm->md = md;
	xm->map = map;
	return xm;
}

extern "C" xg_vm_xmem_t
xg_vm_x_alloc(unsigned long long size, unsigned long long physmask, int cache, void **kva, unsigned long long *pa)
{
	IOBufferMemoryDescriptor *bmd;
	IOByteCount len = 0;
	addr64_t p;

	/*
	 * Fast path for unrestricted single-page default-cache allocations (GEM shmem / order-0 pages):
	 * a single 4 KiB page is trivially physically contiguous, and on Meteor Lake (46-bit DMA mask ==
	 * 46-bit CPU physical address width) every host RAM page is DMA-addressable. Using inTaskWithOptions
	 * without kIOMemoryPhysicallyContiguous / physicalMask bypasses XNU's IOKernelAllocateWithPhysicalRestrict
	 * -> kmem_alloc_contig -> vm_page_find_contiguous global VM lock scan and per-page vm_map_entry /
	 * cross-CPU TLB shootdown churn. Any multi-page, DMA-restricted (e.g. GFP_DMA32), over-aligned, or
	 * non-default-cache allocation stays on inTaskWithPhysicalMask below.
	 */
	if (size == PAGE_SIZE && physmask == ~(unsigned long long)PAGE_MASK && cache == XG_VM_CACHE_DEFAULT) {
		bmd = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task,
		    kIODirectionInOut | kIOMemoryMapperNone, PAGE_SIZE, PAGE_SIZE);
		if (bmd == nullptr)
			return nullptr;
		p = bmd->getPhysicalSegment(0, &len, kIOMemoryMapperNone);
		void *v = bmd->getBytesNoCopy();
		if (p != 0 && (p & PAGE_MASK) == 0 && len >= PAGE_SIZE &&
		    v != nullptr && ((uintptr_t)v & PAGE_MASK) == 0) {
			*kva = v;
			*pa = p;
			return xg_vm_xnew(bmd, nullptr);
		}
		bmd->release();
		len = 0;
	}

	/* MapperNone: physmask and the returned address are host physical, not VT-d addresses */
	bmd = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task, kIODirectionInOut |
	    kIOMemoryPhysicallyContiguous | kIOMemoryMapperNone | xg_vm_cacheopt(cache), size, physmask);
	if (bmd == nullptr)
		return nullptr;
	p = bmd->getPhysicalSegment(0, &len, kIOMemoryMapperNone);
	if (p == 0 || len < size) {
		IOLog("XeGfx: vm: buffer of %llu bytes is not contiguous (%llu)\n", size, (unsigned long long)len);
		bmd->release();
		return nullptr;
	}
	*kva = bmd->getBytesNoCopy();
	*pa = p;
	return xg_vm_xnew(bmd, nullptr);
}

extern "C" xg_vm_xmem_t
xg_vm_x_map_phys(unsigned long long pa, unsigned long long size, int cache, void **kva)
{
	IOAddressRange r = { pa, size };
	IOMemoryDescriptor *md;
	IOMemoryMap *map;

	md = IOMemoryDescriptor::withAddressRanges(&r, 1, kIODirectionInOut | kIOMemoryTypePhysical64 |
	    kIOMemoryMapperNone, nullptr);
	if (md == nullptr)
		return nullptr;
	map = md->createMappingInTask(kernel_task, 0, kIOMapAnywhere | xg_vm_cacheopt(cache), 0, size);
	if (map == nullptr) {
		md->release();
		return nullptr;
	}
	*kva = (void *)map->getVirtualAddress();
	return xg_vm_xnew(md, map);
}

static xg_vm_xmem_t
xg_vm_map_ranges(task_t task, const unsigned long long *pa, const unsigned long long *len, unsigned int n, int cache,
    int writable, unsigned long long *addr);

extern "C" xg_vm_xmem_t
xg_vm_x_map_user(const unsigned long long *pa, const unsigned long long *len, unsigned int n, int cache, int writable,
    unsigned long long *uaddr)
{
	/* the ioctl runs on the caller's thread, so current_task() is the process that asked */
	return xg_vm_map_ranges(current_task(), pa, len, n, cache, writable, uaddr);
}

/* a kernel mapping at an address IOKit picks; overlaying a reserved range (xg_vm_x_map_at) fails inside the pageable
 * submaps that back kva_alloc (N-221) */
extern "C" xg_vm_xmem_t
xg_vm_x_map_kernel(const unsigned long long *pa, const unsigned long long *len, unsigned int n, int cache, void **kva)
{
	unsigned long long a;
	xg_vm_xmem_t xm = xg_vm_map_ranges(kernel_task, pa, len, n, cache, 1, &a);

	*kva = xm ? (void *)a : nullptr;
	return xm;
}

static xg_vm_xmem_t
xg_vm_map_ranges(task_t task, const unsigned long long *pa, const unsigned long long *len, unsigned int n, int cache,
    int writable, unsigned long long *addr)
{
	IOAddressRange *r;
	IOMemoryDescriptor *md;
	IOMemoryMap *map;
	mach_vm_size_t size = 0;

	if (n == 0 || (r = (IOAddressRange *)IOMallocZero(n * sizeof(*r))) == nullptr)
		return nullptr;
	for (unsigned int i = 0; i < n; i++) {
		r[i].address = pa[i];
		r[i].length = len[i];
		size += len[i];
	}
	/* a short list keeps IOKit's own descriptor */
	md = n > 64 ? xg_seg_descriptor(r, n) : IOMemoryDescriptor::withAddressRanges(r, n, kIODirectionInOut |
	    kIOMemoryTypePhysical64 | kIOMemoryMapperNone, nullptr);
	IOFree(r, n * sizeof(*r));
	if (md == nullptr)
		return nullptr;
	map = md->createMappingInTask(task, 0, kIOMapAnywhere | xg_vm_cacheopt(cache) | (writable ? 0 : kIOMapReadOnly),
	    0, size);
	if (map == nullptr) {
		md->release();
		return nullptr;
	}
	*addr = map->getAddress();
	return xg_vm_xnew(md, map);
}

extern "C" xg_vm_xmem_t
xg_vm_x_reserve(unsigned long long size, void **kva)
{
	IOBufferMemoryDescriptor *bmd;
	IOMemoryMap *map;

	/* pageable backing: it claims the address range, its pages exist only if something touches an empty slot */
	bmd = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIOMemoryPageable | kIODirectionInOut,
	    (vm_size_t)size, PAGE_SIZE);
	if (bmd == nullptr)
		return nullptr;
	map = bmd->createMappingInTask(kernel_task, 0, kIOMapAnywhere, 0, size);
	if (map == nullptr) {
		bmd->release();
		return nullptr;
	}
	*kva = (void *)map->getVirtualAddress();
	return xg_vm_xnew(bmd, map);
}

extern "C" xg_vm_xmem_t
xg_vm_x_map_at(xg_vm_xmem_t resv, void *va, const unsigned long long *pa, unsigned int n, int cache)
{
	IOAddressRange *r;
	IOMemoryDescriptor *md;
	IOMemoryMap *map;
	unsigned int i, nr = 0;
	mach_vm_address_t base = resv->map->getAddress();

	/* by subtraction: va + length can wrap in kernel VA */
	if ((mach_vm_address_t)va < base || (mach_vm_address_t)va - base > resv->map->getLength() ||
	    ptoa_64(n) > resv->map->getLength() - ((mach_vm_address_t)va - base))
		return nullptr;
	r = (IOAddressRange *)IOMalloc(sizeof(*r) * n);
	if (r == nullptr)
		return nullptr;
	for (i = 0; i < n; i++) {
		if (nr > 0 && r[nr - 1].address + r[nr - 1].length == pa[i]) {
			r[nr - 1].length += PAGE_SIZE;
			continue;
		}
		r[nr].address = pa[i];
		r[nr].length = PAGE_SIZE;
		nr++;
	}
	md = IOMemoryDescriptor::withAddressRanges(r, nr, kIODirectionInOut | kIOMemoryTypePhysical64 |
	    kIOMemoryMapperNone, nullptr);
	IOFree(r, sizeof(*r) * n);
	if (md == nullptr)
		return nullptr;
	/* Overwrite replaces the reservation's entries in place; such a map leaves its PTEs behind when released */
	map = md->createMappingInTask(kernel_task, (mach_vm_address_t)va, kIOMapOverwrite | xg_vm_cacheopt(cache), 0,
	    ptoa_64(n));
	if (map == nullptr) {
		md->release();
		return nullptr;
	}
	return xg_vm_xnew(md, map);
}

extern "C" int
xg_vm_x_unmap_at(xg_vm_xmem_t resv, void *va, unsigned long long size)
{
	IOMemoryMap *map;
	mach_vm_address_t base = resv->map->getAddress();

	if ((mach_vm_address_t)va < base || (mach_vm_address_t)va - base > resv->map->getLength() ||
	    size > resv->map->getLength() - ((mach_vm_address_t)va - base))
		return -1;
	/* Unique: a fresh mapping of the reservation's backing, never its own map reused */
	map = resv->md->createMappingInTask(kernel_task, (mach_vm_address_t)va, kIOMapOverwrite | kIOMapUnique,
	    (mach_vm_address_t)va - base, size);
	if (map == nullptr)
		return -1;
	map->release();
	return 0;
}

extern "C" void
xg_vm_x_release(xg_vm_xmem_t xm)
{
	if (xm == nullptr)
		return;
	if (xm->map)
		xm->map->release();
	if (xm->md) {
		if (xm->prepared) {
			xm->md->complete();
			if (xm->held_pages != 0)
				OSAddAtomic64(-(SInt64)xm->held_pages, &xg_userptr_pages);
		}
		xm->md->release();
	}
	IOFree(xm, sizeof(*xm));
}

/* In com.apple.kpi.mach; no kext header declares it. IOAcceleratorFamily2 asks this way too. */
extern "C" kern_return_t mach_vm_pressure_level_monitor(boolean_t wait_for_pressure, unsigned int *pressure_level);

/*
 * Not with sysctlbyname("kern.memorystatus_vm_pressure_level"): that one has no CTLFLAG_KERN, and XNU answers EPERM to
 * every caller in the kernel (tools/test_xg_kernel_sysctl.sh). Here the levels are 0 normal, 1 warning, 2 urgent, 3 critical.
 * With debug.xegfx_reclaim at 2 or 4 that is the level, for everybody who asks.
 */
extern "C" int
xg_vm_x_memory_level(void)
{
	const int asked = __atomic_load_n(&xg_i915_reclaim, __ATOMIC_RELAXED);
	unsigned int level = 0;

	if (asked > 1)
		return asked;
	if (mach_vm_pressure_level_monitor(FALSE, &level) != KERN_SUCCESS)
		return 0;
	return level == 0 ? 1 : level < 3 ? 2 : 4;
}

extern "C" int
xg_vm_x_memory_tight(void)
{
	return xg_vm_x_memory_level() > 1;
}

/* Both are in com.apple.kpi.unsupported; no kext header declares them */
extern "C" vm_map_t get_task_map(task_t task);
extern "C" kern_return_t mach_vm_region(vm_map_t map, mach_vm_address_t *addr, mach_vm_size_t *size,
    vm_region_flavor_t flavor, vm_region_info_t info, mach_msg_type_number_t *count, mach_port_t *object_name);

/* IOKit marks every mapping of an IOSurface in a process with this tag. The query walks the pages: 26 us for 2560x1600. */
extern "C" int
xg_vm_x_is_surface(unsigned long long uaddr, unsigned long long size)
{
	mach_vm_address_t start = uaddr;
	mach_vm_size_t len = 0;
	vm_region_extended_info_data_t info = {};
	mach_msg_type_number_t count = VM_REGION_EXTENDED_INFO_COUNT;
	mach_port_t unused = MACH_PORT_NULL;

	/* it answers with the next region when nothing is mapped at the address */
	return mach_vm_region(get_task_map(current_task()), &start, &len, VM_REGION_EXTENDED_INFO, (vm_region_info_t)&info,
	    &count, &unused) == KERN_SUCCESS && start <= uaddr && uaddr - start <= len && size <= len - (uaddr - start) &&
	    info.user_tag == VM_MEMORY_IOSURFACE && (info.protection & VM_PROT_WRITE) != 0;
}

extern "C" int
xg_vm_x_privileged(void)
{
	return xg_uid_privileged((uint32_t)kauth_getuid());
}

/*
 * X5 user page holds (userptr, get_user_pages): wire npages of the calling process from uaddr and return each page's
 * physical address. The ioctl runs on the caller's thread, so current_task() is the process whose pointer this is;
 * a kernel thread has no user range to wire and gets nothing.
 */
extern "C" xg_vm_xmem_t
xg_vm_x_hold_user(unsigned long long uaddr, unsigned int npages, int writable, unsigned long long *pa)
{
	task_t task = current_task();
	IOMemoryDescriptor *md;
	xg_vm_xmem_t xm;
	IOReturn ret;

	if (task == kernel_task || npages == 0 || (uaddr & PAGE_MASK) != 0)
		return nullptr;
	const SInt64 after = OSAddAtomic64((SInt64)npages, &xg_userptr_pages) + (SInt64)npages;
	const int priv = xg_uid_privileged((uint32_t)kauth_getuid());
	if (after < (SInt64)npages || !xg_userptr_hard_admit((uint64_t)after, max_mem, priv)) {
		OSAddAtomic64(-(SInt64)npages, &xg_userptr_pages);
		OSIncrementAtomic64(&xg_userptr_refused);
		if (OSIncrementAtomic(&xg_vm_cap_logs) < 8)
			xg_printf("xegfx: userptr hold refused: +%u pages exceeds 3/4 RAM hard cap (live %lld, uid %u, pid %d)\n",
			    npages, (long long)xg_userptr_pages, (unsigned)kauth_getuid(), proc_selfpid());
		return nullptr;
	}
	md = IOMemoryDescriptor::withAddressRange(uaddr, (mach_vm_size_t)npages * PAGE_SIZE,
	    writable ? kIODirectionInOut : kIODirectionOut, task);
	if (md == nullptr) {
		OSAddAtomic64(-(SInt64)npages, &xg_userptr_pages);
		return nullptr;
	}
	if ((ret = md->prepare()) != kIOReturnSuccess) {
		/* N-283: WindowServer's execbuffer gets EFAULT; this says whether wiring the range is what fails */
		if (OSIncrementAtomic(&xg_vm_hold_logs) < 8)
			xg_printf("xegfx: userptr hold: prepare 0x%x for 0x%llx + %u pages (pid %d)\n", ret, uaddr, npages,
			    proc_selfpid());
		md->release();
		OSAddAtomic64(-(SInt64)npages, &xg_userptr_pages);
		return nullptr;
	}
	for (unsigned int i = 0; i < npages; ) {
		IOByteCount seg = 0;
		addr64_t base = md->getPhysicalSegment((IOByteCount)i * PAGE_SIZE, &seg, kIOMemoryMapperNone);
		if (base == 0 || (base & PAGE_MASK) != 0 || seg < PAGE_SIZE || (seg & PAGE_MASK) != 0) {
			md->complete();
			md->release();
			OSAddAtomic64(-(SInt64)npages, &xg_userptr_pages);
			return nullptr;
		}
		IOByteCount seg_pages = seg >> PAGE_SHIFT;
		unsigned int run = seg_pages > (IOByteCount)(npages - i) ? (npages - i) : (unsigned int)seg_pages;
		for (unsigned int j = 0; j < run; j++)
			pa[i + j] = base + (unsigned long long)j * PAGE_SIZE;
		i += run;
	}
	if ((xm = (xg_vm_xmem_t)IOMallocZero(sizeof(*xm))) == nullptr) {
		md->complete();
		md->release();
		OSAddAtomic64(-(SInt64)npages, &xg_userptr_pages);
		return nullptr;
	}
	xm->md = md;
	xm->prepared = true;
	xm->held_pages = npages;
	return xm;
}

extern "C" unsigned long long
xg_vm_x_kextract(const void *va)
{
	IOMemoryDescriptor *md;
	IOByteCount len = 0;
	addr64_t pa = 0;
	mach_vm_address_t a = (mach_vm_address_t)va;

	md = IOMemoryDescriptor::withAddressRange(trunc_page_64(a), PAGE_SIZE, kIODirectionInOut, kernel_task);
	if (md == nullptr)
		return 0;
	if (md->prepare() == kIOReturnSuccess) {
		pa = md->getPhysicalSegment(0, &len, kIOMemoryMapperNone);
		md->complete();
	}
	md->release();
	return pa != 0 ? pa + (a & PAGE_MASK) : 0;
}

extern "C" unsigned long long
xg_vm_x_memsize(void)
{
	return max_mem;
}

extern "C" void
xg_vm_x_flush(void *va, unsigned long long len)
{
	IOFlushProcessorCache(kernel_task, (IOVirtualAddress)va, (IOByteCount)len);
}

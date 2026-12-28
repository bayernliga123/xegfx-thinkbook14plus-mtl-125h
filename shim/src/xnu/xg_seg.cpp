/*
 * A descriptor of many physical ranges that answers IOKit's segment questions with a binary search (xg_seg.h).
 *
 * The SDK declares vm_map_t as a port; the kernel's own type is struct _vm_map *. The C++ names of doMap and doUnmap
 * carry it, so with the SDK's type this class would need two symbols no kernel has and the kext would not link.
 */
#define vm_map_t xg_sdk_vm_map_t
#include <mach/mach_types.h>
#undef vm_map_t
typedef struct _vm_map *vm_map_t;
#include <IOKit/IOLib.h>
#include <IOKit/IOMemoryDescriptor.h>
#include "xg_seg.h"

/*
 * IOKit asks for the segment at each offset while it holds its global descriptor lock, and its own answer walks the
 * list from the start: a 1 GB buffer of scattered pages (262144 ranges) froze WindowServer for 40 s (2026-12-27).
 */
class XgSegMemory : public IOGeneralMemoryDescriptor {
	OSDeclareDefaultStructors(XgSegMemory)
	struct xg_seg *fSeg;
	unsigned int fSegCount;
public:
	friend IOMemoryDescriptor *xg_seg_descriptor(IOAddressRange *r, unsigned int n);
	virtual void free() override;
	virtual addr64_t getPhysicalSegment(IOByteCount offset, IOByteCount *length, IOOptionBits options = 0) override;
};
OSDefineMetaClassAndStructors(XgSegMemory, IOGeneralMemoryDescriptor)

IOMemoryDescriptor *
xg_seg_descriptor(IOAddressRange *r, unsigned int n)
{
	XgSegMemory *me = new XgSegMemory;
	unsigned long long end = 0;

	if (me == nullptr)
		return nullptr;
	/* the table first: initWithOptions may already ask for segments */
	if ((me->fSeg = (struct xg_seg *)IOMallocZero(n * sizeof(*me->fSeg))) == nullptr) {
		me->release();
		return nullptr;
	}
	me->fSegCount = n;
	for (unsigned int i = 0; i < n; i++) {
		end += r[i].length;
		me->fSeg[i].pa = r[i].address;
		me->fSeg[i].end = end;
	}
	if (!me->initWithOptions(r, n, 0, nullptr, kIODirectionInOut | kIOMemoryTypePhysical64 | kIOMemoryMapperNone,
	    nullptr)) {
		me->release();
		return nullptr;
	}
	return me;
}

void
XgSegMemory::free()
{
	if (fSeg != nullptr)
		IOFree(fSeg, fSegCount * sizeof(*fSeg));
	fSeg = nullptr;
	IOGeneralMemoryDescriptor::free();
}

addr64_t
XgSegMemory::getPhysicalSegment(IOByteCount offset, IOByteCount *length, IOOptionBits options)
{
	unsigned long long left;
	addr64_t pa = xg_seg_find(fSeg, fSegCount, offset, &left);

	(void)options;	/* made with kIOMemoryMapperNone: always host physical */
	if (length != nullptr)
		*length = left;
	return pa;
}

/*
 * XeGfxAGDC caller pointer-scrub policy (pure C/C++ for kernel + host tests).
 */
#pragma once
#include <stddef.h>
#include <string.h>

enum { kNvAgdcWindowServerUid = 88u };

static inline int nvrmAgdcCallerSeesPointers(unsigned uid)
{
    return uid == 0u || uid == kNvAgdcWindowServerUid;
}

static inline void nvrmAgdcScrubPointersIfUnprivileged(unsigned uid,
                                                       void **pciDevice,
                                                       void **framebuffers,
                                                       unsigned maxSlots)
{
    if (nvrmAgdcCallerSeesPointers(uid))
        return;
    if (pciDevice)
        *pciDevice = NULL;
    if (framebuffers && maxSlots)
        memset(framebuffers, 0, (size_t)maxSlots * sizeof(void *));
}

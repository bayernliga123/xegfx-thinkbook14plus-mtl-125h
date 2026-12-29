/*
 * xevdec_vkdma.h — Direct zero-CPU-copy Vulkan Video AVVkFrame -> IOSurface GPU DMA engine
 * Target: Intel Core Ultra 5 125H (Meteor Lake Xe-LPG / Xe-LPM+, 8086:7d55, macOS Tahoe x86_64).
 *
 * Bypasses av_hwframe_transfer_data() completely on AV_PIX_FMT_VULKAN NV12 / P010LE frames:
 *   - Imports pooled CVPixelBuffer IOSurface backing memory via VK_EXT_external_memory_host
 *     into a bounded thread-safe LRU cache keyed by (IOSurfaceID, baseAddr, allocSize).
 *   - Records a single VkImageMemoryBarrier2 -> 2-region vkCmdCopyImageToBuffer
 *     (VK_IMAGE_ASPECT_PLANE_0_BIT + VK_IMAGE_ASPECT_PLANE_1_BIT) -> host visibility barrier
 *     using a reusable command pool / command buffer / fence.
 *   - Mirrors FFmpeg hwcontext_vulkan.c's exact lock_frame / lock_queue / timeline semaphore /
 *     layout / access / queue_family contract 1:1 so DPB reference frames are never corrupted.
 *
 * Pure math & LRU cache primitives are always exposed for standalone ASan+UBSan unit tests.
 * Define XEVDEC_VKDMA_ENABLE_RUNTIME before including to enable the full Vulkan/FFmpeg/IOSurface path.
 */
#ifndef XEVDEC_VKDMA_H
#define XEVDEC_VKDMA_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifndef VK_NO_PROTOTYPES
#define VK_NO_PROTOTYPES
#endif
#include <vulkan/vulkan.h>

/* ---- Bounded LRU cache capacity for pooled IOSurface VkBuffer/VkDeviceMemory imports ----
 * Default tightened in r61 (cap=24, 192 MiB NV12 / 384 MiB P010) to slash multi-tab wired
 * UMA retention; env overrides XEVDEC_VKDMA_LRU_CAP / XEVDEC_VKDMA_LRU_MAX_MB /
 * XEVDEC_VKDMA_LRU_MAX_10BIT_MB remain supported up to XEVDEC_VKDMA_LRU_MAX_CAP. */
#define XEVDEC_VKDMA_LRU_MAX_CAP         64u
#define XEVDEC_VKDMA_LRU_CAP             48u
#define XEVDEC_VKDMA_LRU_MAX_BYTES       ((size_t)(512u << 20))
#define XEVDEC_VKDMA_LRU_MAX_BYTES_10BIT ((size_t)(960u << 20))
#define XEVDEC_VKDMA_RING_SIZE           4u
#define XEVDEC_VKDMA_IDLE_FLUSH_MS       8000u

typedef enum XeVkDmaPixelFormat {
    XEVDEC_VKDMA_FMT_NV12 = 0, /* 8-bit 4:2:0 biplanar: Y = R8 (1B), UV = R8G8 (2B) */
    XEVDEC_VKDMA_FMT_P010 = 1, /* 10-bit in 16-bit 4:2:0 biplanar: Y = R16 (2B), UV = R16G16 (4B) */
} XeVkDmaPixelFormat;

static inline bool xevdec_vkdma_wait_result_allows_unpin(VkResult waitRes) {
    /* P0-1: On VK_TIMEOUT (hung BCS0 DMA), keep the cache entry pinned so
     * xevdec_vkdma_lru_clear_unpinned never destroys/unwires the IOSurface VkBuffer/userptr
     * while the GPU DMA engine is still targeting it. */
    return waitRes == VK_SUCCESS || waitRes == VK_ERROR_DEVICE_LOST;
}

static inline size_t xevdec_vkdma_parse_env_size(const char *val, size_t defVal, size_t minVal, size_t maxVal) {
    if (!val || !val[0])
        return defVal;
    size_t parsed = 0u;
    for (const char *p = val; *p; p++) {
        if (*p < '0' || *p > '9')
            return defVal;
        size_t d = (size_t)(*p - '0');
        if (parsed > (SIZE_MAX - d) / 10u)
            return maxVal;
        parsed = parsed * 10u + d;
    }
    if (parsed < minVal) return minVal;
    if (parsed > maxVal) return maxVal;
    return parsed;
}

static inline size_t xevdec_vkdma_lru_budget_for_fmt(XeVkDmaPixelFormat fmt) {
    return (fmt == XEVDEC_VKDMA_FMT_P010) ? XEVDEC_VKDMA_LRU_MAX_BYTES_10BIT
                                          : XEVDEC_VKDMA_LRU_MAX_BYTES;
}

typedef struct XeVkDmaPlaneLayout {
    int                width;         /* Active visible frame width in pixels */
    int                height;        /* Active visible frame height in pixels */
    int                codedWidth;    /* Backing VkImage width (hwfc->width) */
    int                codedHeight;   /* Backing VkImage height (hwfc->height) */
    int                cropLeft;      /* Left crop offset in luma pixels (even for 4:2:0) */
    int                cropTop;       /* Top crop offset in luma pixels (even for 4:2:0) */
    XeVkDmaPixelFormat fmt;
    uintptr_t          surfBase;      /* IOSurfaceGetBaseAddress(surf) */
    size_t             surfAllocSize; /* IOSurfaceGetAllocSize(surf) */
    uintptr_t          planeYAddr;    /* CVPixelBufferGetBaseAddressOfPlane(pb, 0) */
    size_t             strideY;       /* CVPixelBufferGetBytesPerRowOfPlane(pb, 0) */
    uintptr_t          planeUVAddr;   /* CVPixelBufferGetBaseAddressOfPlane(pb, 1) */
    size_t             strideUV;      /* CVPixelBufferGetBytesPerRowOfPlane(pb, 1) */
    size_t             minHostAlign;  /* minImportedHostPointerAlignment (4096 on MTL ANV) */
    size_t             pageSize;      /* Host OS VM page size (4096 on x86_64 macOS) */
} XeVkDmaPlaneLayout;

typedef struct XeVkDmaCopyPlan {
    size_t            importSize;     /* Host-alignment-rounded import size for VkBuffer/VkDeviceMemory */
    VkBufferImageCopy regions[2];     /* [0] = PLANE_0 (Y), [1] = PLANE_1 (UV) */
} XeVkDmaCopyPlan;

static inline bool xevdec_vkdma_is_pow2(size_t v) {
    return v != 0u && (v & (v - 1u)) == 0u;
}

/*
 * Validate IOSurface alignment, plane strides/offsets, and bounds, and build the exact
 * 2-region VkBufferImageCopy plan (bufferRowLength in texels, offsets relative to surfBase).
 * Returns false on any misalignment, overflow, overlap, or unsupported layout so the caller
 * falls back cleanly to the AVX2 path.
 */
static inline bool xevdec_vkdma_build_copy_plan(const XeVkDmaPlaneLayout *in, XeVkDmaCopyPlan *out) {
    if (!in || !out)
        return false;

    if (in->width <= 0 || in->height <= 0 || in->codedWidth <= 0 || in->codedHeight <= 0)
        return false;
    if (in->cropLeft < 0 || in->cropTop < 0 || (in->cropLeft & 1) != 0 || (in->cropTop & 1) != 0)
        return false;
    if (in->width > in->codedWidth || in->height > in->codedHeight)
        return false;
    if (in->cropLeft > in->codedWidth - in->width || in->cropTop > in->codedHeight - in->height)
        return false;
    if (in->surfBase == 0u || in->surfAllocSize == 0u)
        return false;
    if (in->planeYAddr == 0u || in->planeUVAddr == 0u)
        return false;
    if (!xevdec_vkdma_is_pow2(in->minHostAlign) || !xevdec_vkdma_is_pow2(in->pageSize))
        return false;

    /* Base pointer must satisfy VK_EXT_external_memory_host minImportedHostPointerAlignment. */
    if ((in->surfBase & (in->minHostAlign - 1u)) != 0u)
        return false;

    /*
     * IOSurface Mach VM mappings occupy whole host pages (ceil(allocSize / pageSize) * pageSize).
     * When minHostAlign <= pageSize (4096 <= 4096 on x86_64 macOS), rounding allocSize up to
     * minHostAlign stays strictly within the IOSurface's mapped VM pages. If minHostAlign ever
     * exceeded pageSize, only accept sizes already a multiple of minHostAlign.
     */
    size_t importSize = 0u;
    if (in->minHostAlign <= in->pageSize) {
        if (in->surfAllocSize > SIZE_MAX - (in->minHostAlign - 1u))
            return false;
        importSize = (in->surfAllocSize + (in->minHostAlign - 1u)) & ~(in->minHostAlign - 1u);
    } else {
        if ((in->surfAllocSize & (in->minHostAlign - 1u)) != 0u)
            return false;
        importSize = in->surfAllocSize;
    }

    /* ANV's anv_device_import_bo_from_host_ptr takes a uint32_t size; reject >= 4 GiB. */
    if (importSize == 0u || importSize > (size_t)UINT32_MAX)
        return false;

    /* Determine per-plane texel block sizes in bytes (Y = bpp, UV = 2 * bpp). */
    size_t yTexelBytes = 0u;
    size_t uvTexelBytes = 0u;
    if (in->fmt == XEVDEC_VKDMA_FMT_NV12) {
        yTexelBytes = 1u;
        uvTexelBytes = 2u;
    } else if (in->fmt == XEVDEC_VKDMA_FMT_P010) {
        yTexelBytes = 2u;
        uvTexelBytes = 4u;
    } else {
        return false;
    }

    /* 4:2:0 multi-planar Vulkan images require even coded dimensions; Plane 1 is coded/2. */
    if ((in->codedWidth & 1) != 0 || (in->codedHeight & 1) != 0)
        return false;
    const int uvCropL = in->cropLeft / 2;
    const int uvCropT = in->cropTop / 2;
    const int uvW = (in->width + 1) / 2;
    const int uvH = (in->height + 1) / 2;
    if (uvW <= 0 || uvH <= 0 ||
        uvW > (in->codedWidth / 2) || uvH > (in->codedHeight / 2) ||
        uvCropL > (in->codedWidth / 2) - uvW || uvCropT > (in->codedHeight / 2) - uvH)
        return false;

    /* Active row byte counts & texel-aligned stride validation. */
    const size_t yRowBytes = (size_t)in->width * yTexelBytes;
    const size_t uvRowBytes = (size_t)uvW * uvTexelBytes;
    if (in->strideY < yRowBytes || (in->strideY % yTexelBytes) != 0u)
        return false;
    if (in->strideUV < uvRowBytes || (in->strideUV % uvTexelBytes) != 0u)
        return false;

    const size_t yRowTexels = in->strideY / yTexelBytes;
    const size_t uvRowTexels = in->strideUV / uvTexelBytes;
    if (yRowTexels > (size_t)UINT32_MAX || uvRowTexels > (size_t)UINT32_MAX)
        return false;

    /* Plane addresses must lie within [surfBase, surfBase + surfAllocSize] and align to texel size. */
    if (in->planeYAddr < in->surfBase || in->planeUVAddr < in->surfBase)
        return false;
    const size_t offY = (size_t)(in->planeYAddr - in->surfBase);
    const size_t offUV = (size_t)(in->planeUVAddr - in->surfBase);
    if ((offY % yTexelBytes) != 0u || (offUV % uvTexelBytes) != 0u)
        return false;

    /* Overflow-safe plane byte spans (exact bytes touched by vkCmdCopyImageToBuffer). */
    const size_t yTailRows = (size_t)(in->height - 1);
    const size_t uvTailRows = (size_t)(uvH - 1);
    if (yTailRows > (SIZE_MAX - yRowBytes) / in->strideY)
        return false;
    if (uvTailRows > (SIZE_MAX - uvRowBytes) / in->strideUV)
        return false;
    const size_t ySpan = yTailRows * in->strideY + yRowBytes;
    const size_t uvSpan = uvTailRows * in->strideUV + uvRowBytes;

    if (offY > in->surfAllocSize || ySpan > in->surfAllocSize - offY)
        return false;
    if (offUV > in->surfAllocSize || uvSpan > in->surfAllocSize - offUV)
        return false;

    /* Planes must not overlap inside the IOSurface buffer. */
    if (!((offY + ySpan <= offUV) || (offUV + uvSpan <= offY)))
        return false;

    memset(out, 0, sizeof(*out));
    out->importSize = importSize;

    out->regions[0] = (VkBufferImageCopy){
        .bufferOffset      = (VkDeviceSize)offY,
        .bufferRowLength   = (uint32_t)yRowTexels,
        .bufferImageHeight = (uint32_t)in->height,
        .imageSubresource  = {
            .aspectMask     = VK_IMAGE_ASPECT_PLANE_0_BIT,
            .mipLevel       = 0u,
            .baseArrayLayer = 0u,
            .layerCount     = 1u,
        },
        .imageOffset       = { (int32_t)in->cropLeft, (int32_t)in->cropTop, 0 },
        .imageExtent       = { (uint32_t)in->width, (uint32_t)in->height, 1u },
    };

    out->regions[1] = (VkBufferImageCopy){
        .bufferOffset      = (VkDeviceSize)offUV,
        .bufferRowLength   = (uint32_t)uvRowTexels,
        .bufferImageHeight = (uint32_t)uvH,
        .imageSubresource  = {
            .aspectMask     = VK_IMAGE_ASPECT_PLANE_1_BIT,
            .mipLevel       = 0u,
            .baseArrayLayer = 0u,
            .layerCount     = 1u,
        },
        .imageOffset       = { (int32_t)uvCropL, (int32_t)uvCropT, 0 },
        .imageExtent       = { (uint32_t)uvW, (uint32_t)uvH, 1u },
    };

    return true;
}

/* ---- Portable Queue-Family & Coherent Host-Memory Type Selection Helpers ---- */

typedef struct XeVkDmaQueueFamilyDesc {
    int             idx;
    int             num;
    VkQueueFlagBits flags;
} XeVkDmaQueueFamilyDesc;

static inline int xevdec_vkdma_popcount32(uint32_t x) {
    int c = 0;
    while (x) {
        x &= (x - 1u);
        c++;
    }
    return c;
}

/*
 * Pick the best transfer-capable queue family: requires VK_QUEUE_TRANSFER_BIT and num > 0,
 * preferring the family with the fewest unrelated capability bits (dedicated transfer queue first).
 */
static inline bool xevdec_vkdma_select_transfer_qf(const XeVkDmaQueueFamilyDesc *qfs, int nbQfs,
                                                   uint32_t *outFamilyIdx) {
    if (!qfs || nbQfs <= 0 || !outFamilyIdx)
        return false;
    int bestIdx = -1;
    int bestScore = 1000;
    for (int i = 0; i < nbQfs; i++) {
        if (qfs[i].idx < 0 || qfs[i].num <= 0)
            continue;
        if (!(qfs[i].flags & VK_QUEUE_TRANSFER_BIT))
            continue;
        int score = xevdec_vkdma_popcount32((uint32_t)qfs[i].flags);
        if (score < bestScore) {
            bestScore = score;
            bestIdx = qfs[i].idx;
        }
    }
    if (bestIdx < 0)
        return false;
    *outFamilyIdx = (uint32_t)bestIdx;
    return true;
}

/*
 * Pick a HOST_COHERENT memory type compatible with both buffer requirements and host pointer import.
 * Prefers DEVICE_LOCAL | HOST_VISIBLE | HOST_COHERENT (memoryType 0 on Meteor Lake ANV).
 * Returns UINT32_MAX if no HOST_COHERENT compatible memory type exists.
 */
static inline uint32_t xevdec_vkdma_select_coherent_mem_type(const VkPhysicalDeviceMemoryProperties *mp,
                                                             uint32_t bufTypeBits,
                                                             uint32_t hostTypeBits) {
    if (!mp)
        return UINT32_MAX;
    const uint32_t valid = bufTypeBits & hostTypeBits;
    const uint32_t cnt = (mp->memoryTypeCount <= VK_MAX_MEMORY_TYPES)
                       ? mp->memoryTypeCount : (uint32_t)VK_MAX_MEMORY_TYPES;
    const VkMemoryPropertyFlags preferred =
        VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT |
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
        VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;

    for (uint32_t i = 0; i < cnt; i++) {
        if ((valid & (1u << i)) && ((mp->memoryTypes[i].propertyFlags & preferred) == preferred))
            return i;
    }
    for (uint32_t i = 0; i < cnt; i++) {
        if ((valid & (1u << i)) && (mp->memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
            return i;
    }
    return UINT32_MAX;
}

/* ---- Bounded LRU Cache Keyed by (IOSurfaceID, baseAddr, allocSize) ---- */

typedef struct XeVkDmaCacheKey {
    uint32_t  surfaceId;
    uintptr_t baseAddr;
    size_t    allocSize;
} XeVkDmaCacheKey;

typedef struct XeVkDmaCacheEntry {
    int             inUse;
    uint32_t        pinCount; /* Non-zero while referenced by an in-flight async DMA slot */
    XeVkDmaCacheKey key;
    size_t          importSize;
    uint64_t        lastUsed;
    VkBuffer        buf;
    VkDeviceMemory  mem;
    void           *surfRef; /* CFRetain'd IOSurfaceRef (destroyed AFTER VkDeviceMemory) */
} XeVkDmaCacheEntry;

typedef void (*XeVkDmaEvictFn)(XeVkDmaCacheEntry *entry, void *userCtx);

typedef struct XeVkDmaLruCache {
    XeVkDmaCacheEntry entries[XEVDEC_VKDMA_LRU_MAX_CAP];
    size_t            capacity;
    size_t            count;
    size_t            maxBytes;   /* 0 = unlimited byte budget (count-bounded only) */
    size_t            totalBytes; /* Sum of importSize across all inUse entries */
    uint64_t          clock;
    uint64_t          hits;
    uint64_t          misses;
    uint64_t          evictions;
} XeVkDmaLruCache;

static inline bool xevdec_vkdma_key_eq(const XeVkDmaCacheKey *a, const XeVkDmaCacheKey *b) {
    return a->surfaceId == b->surfaceId &&
           a->baseAddr == b->baseAddr &&
           a->allocSize == b->allocSize;
}

static inline void xevdec_vkdma_lru_init_budget(XeVkDmaLruCache *c, size_t capacity, size_t maxBytes) {
    if (!c)
        return;
    memset(c, 0, sizeof(*c));
    if (capacity == 0u)
        capacity = XEVDEC_VKDMA_LRU_CAP;
    else if (capacity > XEVDEC_VKDMA_LRU_MAX_CAP)
        capacity = XEVDEC_VKDMA_LRU_MAX_CAP;
    c->capacity = capacity;
    c->maxBytes = maxBytes;
}

static inline void xevdec_vkdma_lru_init(XeVkDmaLruCache *c, size_t capacity) {
    xevdec_vkdma_lru_init_budget(c, capacity, 0u);
}

static inline XeVkDmaCacheEntry *xevdec_vkdma_lru_lookup(XeVkDmaLruCache *c, const XeVkDmaCacheKey *key) {
    if (!c || !key || c->capacity == 0u)
        return NULL;
    for (size_t i = 0; i < c->capacity; i++) {
        XeVkDmaCacheEntry *e = &c->entries[i];
        if (e->inUse && xevdec_vkdma_key_eq(&e->key, key)) {
            e->lastUsed = ++c->clock;
            c->hits++;
            return e;
        }
    }
    c->misses++;
    return NULL;
}

static inline void xevdec_vkdma_lru_evict_slot(XeVkDmaLruCache *c,
                                               size_t idx,
                                               bool countAsEviction,
                                               XeVkDmaEvictFn evictFn,
                                               void *userCtx) {
    XeVkDmaCacheEntry *e = &c->entries[idx];
    const size_t sub = e->importSize;
    if (evictFn)
        evictFn(e, userCtx);
    memset(e, 0, sizeof(*e));
    if (c->count > 0u)
        c->count--;
    c->totalBytes = (c->totalBytes >= sub) ? (c->totalBytes - sub) : 0u;
    if (countAsEviction)
        c->evictions++;
}

static inline size_t xevdec_vkdma_lru_find_oldest(const XeVkDmaLruCache *c) {
    size_t lruSlot = c->capacity;
    uint64_t minTick = UINT64_MAX;
    for (size_t i = 0; i < c->capacity; i++) {
        const XeVkDmaCacheEntry *e = &c->entries[i];
        if (e->inUse && e->pinCount == 0u && e->lastUsed < minTick) {
            minTick = e->lastUsed;
            lruSlot = i;
        }
    }
    return lruSlot;
}

static inline XeVkDmaCacheEntry *xevdec_vkdma_lru_insert(XeVkDmaLruCache *c,
                                                         const XeVkDmaCacheKey *key,
                                                         size_t importSize,
                                                         VkBuffer buf,
                                                         VkDeviceMemory mem,
                                                         void *surfRef,
                                                         XeVkDmaEvictFn evictFn,
                                                         void *userCtx) {
    if (!c || !key || c->capacity == 0u)
        return NULL;

    /* Replace in place if key already present (defensive against duplicate insert).
     * Never evict an entry pinned by an in-flight GPU DMA submission. */
    size_t dupSlot = c->capacity;
    for (size_t i = 0; i < c->capacity; i++) {
        if (c->entries[i].inUse && xevdec_vkdma_key_eq(&c->entries[i].key, key)) {
            if (c->entries[i].pinCount > 0u)
                return NULL;
            dupSlot = i;
            break;
        }
    }
    if (dupSlot < c->capacity) {
        xevdec_vkdma_lru_evict_slot(c, dupSlot, false, evictFn, userCtx);
    }

    /* Enforce optional UMA byte budget, always allowing the incoming entry to fit (floor >= 1),
     * while never evicting entries pinned by in-flight GPU DMA slots. */
    if (c->maxBytes > 0u) {
        while (c->count > 0u &&
               (importSize > c->maxBytes || c->totalBytes > c->maxBytes - importSize)) {
            size_t victim = xevdec_vkdma_lru_find_oldest(c);
            if (victim >= c->capacity)
                break;
            xevdec_vkdma_lru_evict_slot(c, victim, true, evictFn, userCtx);
        }
    }

    size_t target = dupSlot;
    if (target >= c->capacity) {
        for (size_t i = 0; i < c->capacity; i++) {
            if (!c->entries[i].inUse) {
                target = i;
                break;
            }
        }
    }
    if (target >= c->capacity) {
        target = xevdec_vkdma_lru_find_oldest(c);
        if (target >= c->capacity)
            return NULL; /* All slots pinned by in-flight DMA; caller falls back safely */
        xevdec_vkdma_lru_evict_slot(c, target, true, evictFn, userCtx);
    }

    XeVkDmaCacheEntry *slot = &c->entries[target];
    slot->inUse      = 1;
    slot->pinCount   = 0u;
    slot->key        = *key;
    slot->importSize = importSize;
    slot->lastUsed   = ++c->clock;
    slot->buf        = buf;
    slot->mem        = mem;
    slot->surfRef    = surfRef;
    c->count++;
    c->totalBytes   += importSize;
    return slot;
}

static inline void xevdec_vkdma_lru_clear_unpinned(XeVkDmaLruCache *c, XeVkDmaEvictFn evictFn, void *userCtx) {
    if (!c || c->capacity == 0u)
        return;
    for (size_t i = 0; i < c->capacity; i++) {
        XeVkDmaCacheEntry *e = &c->entries[i];
        if (e->inUse && e->pinCount == 0u) {
            xevdec_vkdma_lru_evict_slot(c, i, false, evictFn, userCtx);
        }
    }
}

static inline void xevdec_vkdma_lru_clear(XeVkDmaLruCache *c, XeVkDmaEvictFn evictFn, void *userCtx) {
    if (!c || c->capacity == 0u)
        return;
    for (size_t i = 0; i < c->capacity; i++) {
        XeVkDmaCacheEntry *e = &c->entries[i];
        if (e->inUse) {
            if (evictFn)
                evictFn(e, userCtx);
            memset(e, 0, sizeof(*e));
        }
    }
    c->count = 0u;
    c->totalBytes = 0u;
}

/* ============================================================================================ */
/* Runtime Vulkan Video AVVkFrame -> IOSurface Direct GPU DMA Engine (compiled into xevdec.m)   */
/* ============================================================================================ */
#ifdef XEVDEC_VKDMA_ENABLE_RUNTIME

#include <pthread.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurface.h>
#include <os/log.h>
#ifdef XEV_NATIVE
#include "native/xev_av.h"
#else
#include <libavutil/avutil.h>
#include <libavutil/buffer.h>
#include <libavutil/frame.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_vulkan.h>
#endif

#define XEVDEC_VKDMA_WAIT_TIMEOUT_NS (5ULL * 1000000000ULL)

typedef struct XeVkDmaSlot {
    VkCommandBuffer cmdBuf;
    VkFence         fence;
    int             inFlight;
} XeVkDmaSlot;

typedef struct XeVkDmaJob {
    uint32_t            slotIdx;
    uint32_t            cacheIdx;
    uint64_t            gpuT0;
    VkDevice            dev;
    VkFence             fence;
    PFN_vkWaitForFences pWaitForFences;
} XeVkDmaJob;

typedef struct XeVkDmaContext {
    pthread_mutex_t                  mtx;
    int                              mtxInited;
    int                              state; /* 0 = uninitialized, 1 = ready, -1 = unavailable */
    int                              deviceLost;
    int                              gpuHung;
    VkResult                         lastResult;

    AVBufferRef                     *devRef;
    AVHWDeviceContext               *hwdev;
    AVVulkanDeviceContext           *vkdev;
    VkPhysicalDevice                 physDev;
    VkDevice                         actDev;
    const VkAllocationCallbacks     *alloc;

    uint32_t                         queueFamily;
    uint32_t                         queueIndex;
    VkQueue                          queue;
    VkCommandPool                    cmdPool;
    XeVkDmaSlot                      slots[XEVDEC_VKDMA_RING_SIZE];
    uint32_t                         nextSlot;
    uint32_t                         inFlightCount;

    size_t                           minHostAlign;
    size_t                           pageSize;
    VkPhysicalDeviceMemoryProperties memProps;

    XeVkDmaLruCache                  cache;

    /* Dynamically loaded Vulkan 1.3 + VK_EXT_external_memory_host entry points */
    PFN_vkGetPhysicalDeviceProperties2       pGetPhysicalDeviceProperties2;
    PFN_vkGetPhysicalDeviceMemoryProperties  pGetPhysicalDeviceMemoryProperties;
    PFN_vkGetDeviceProcAddr                  pGetDeviceProcAddr;
    PFN_vkGetMemoryHostPointerPropertiesEXT  pGetMemoryHostPointerPropertiesEXT;
    PFN_vkGetDeviceQueue                     pGetDeviceQueue;
    PFN_vkCreateCommandPool                  pCreateCommandPool;
    PFN_vkDestroyCommandPool                 pDestroyCommandPool;
    PFN_vkAllocateCommandBuffers             pAllocateCommandBuffers;
    PFN_vkBeginCommandBuffer                 pBeginCommandBuffer;
    PFN_vkEndCommandBuffer                   pEndCommandBuffer;
    PFN_vkResetCommandBuffer                 pResetCommandBuffer;
    PFN_vkCmdPipelineBarrier2                pCmdPipelineBarrier2;
    PFN_vkCmdCopyImageToBuffer               pCmdCopyImageToBuffer;
    PFN_vkCreateFence                        pCreateFence;
    PFN_vkDestroyFence                       pDestroyFence;
    PFN_vkResetFences                        pResetFences;
    PFN_vkWaitForFences                      pWaitForFences;
    PFN_vkQueueSubmit2                       pQueueSubmit2;
    PFN_vkCreateBuffer                       pCreateBuffer;
    PFN_vkDestroyBuffer                      pDestroyBuffer;
    PFN_vkGetBufferMemoryRequirements        pGetBufferMemoryRequirements;
    PFN_vkAllocateMemory                     pAllocateMemory;
    PFN_vkFreeMemory                         pFreeMemory;
    PFN_vkBindBufferMemory                   pBindBufferMemory;

    /* Diagnostics (queried via VTSession/CMBaseObject copyProperty, no extra dylib exports) */
    uint64_t                         directDmaFrames;
    uint64_t                         fallbackFrames;
    int                              loggedInit;
    size_t                           cfgLruCap;
    size_t                           cfgMaxBytes8;
    size_t                           cfgMaxBytes10;
} XeVkDmaContext;

static inline size_t xevdec_vkdma_runtime_lru_cap(void) {
    return xevdec_vkdma_parse_env_size(getenv("XEVDEC_VKDMA_LRU_CAP"),
                                       XEVDEC_VKDMA_LRU_CAP, 1u, XEVDEC_VKDMA_LRU_MAX_CAP);
}

static inline size_t xevdec_vkdma_runtime_lru_budget(XeVkDmaPixelFormat fmt) {
    if (fmt == XEVDEC_VKDMA_FMT_P010) {
        size_t mb = xevdec_vkdma_parse_env_size(getenv("XEVDEC_VKDMA_LRU_MAX_10BIT_MB"),
                                                XEVDEC_VKDMA_LRU_MAX_BYTES_10BIT >> 20, 16u, 2048u);
        return mb << 20;
    }
    size_t mb = xevdec_vkdma_parse_env_size(getenv("XEVDEC_VKDMA_LRU_MAX_MB"),
                                            XEVDEC_VKDMA_LRU_MAX_BYTES >> 20, 16u, 2048u);
    return mb << 20;
}

static inline uint64_t xevdec_vkdma_runtime_idle_ns(void) {
    size_t ms = xevdec_vkdma_parse_env_size(getenv("XEVDEC_VKDMA_IDLE_MS"),
                                            XEVDEC_VKDMA_IDLE_FLUSH_MS, 50u, 600000u);
    return (uint64_t)ms * 1000000ULL;
}

static inline void xevdec_vkdma_evict_vk(XeVkDmaCacheEntry *entry, void *userCtx) {
    XeVkDmaContext *dma = (XeVkDmaContext *)userCtx;
    if (!entry)
        return;
    /* CRITICAL ORDER: destroy VkBuffer & VkDeviceMemory (unpins Xe userptr) BEFORE CFRelease(IOSurface)! */
    if (dma && dma->actDev) {
        if (entry->buf != VK_NULL_HANDLE && dma->pDestroyBuffer) {
            dma->pDestroyBuffer(dma->actDev, entry->buf, dma->alloc);
            entry->buf = VK_NULL_HANDLE;
        }
        if (entry->mem != VK_NULL_HANDLE && dma->pFreeMemory) {
            dma->pFreeMemory(dma->actDev, entry->mem, dma->alloc);
            entry->mem = VK_NULL_HANDLE;
        }
    }
    if (entry->surfRef) {
        CFRelease((CFTypeRef)entry->surfRef);
        entry->surfRef = NULL;
    }
}

static inline void xevdec_vkdma_init(XeVkDmaContext *dma) {
    if (!dma)
        return;
    memset(dma, 0, sizeof(*dma));
    if (pthread_mutex_init(&dma->mtx, NULL) == 0)
        dma->mtxInited = 1;
    dma->cfgLruCap     = xevdec_vkdma_runtime_lru_cap();
    dma->cfgMaxBytes8  = xevdec_vkdma_runtime_lru_budget(XEVDEC_VKDMA_FMT_NV12);
    dma->cfgMaxBytes10 = xevdec_vkdma_runtime_lru_budget(XEVDEC_VKDMA_FMT_P010);
    xevdec_vkdma_lru_init_budget(&dma->cache, dma->cfgLruCap, dma->cfgMaxBytes8);
}

static inline void xevdec_vkdma_teardown_locked(XeVkDmaContext *dma) {
    if (!dma)
        return;
    if (dma->actDev && dma->pWaitForFences && !dma->gpuHung) {
        for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++) {
            if (dma->slots[i].inFlight && dma->slots[i].fence != VK_NULL_HANDLE) {
                (void)dma->pWaitForFences(dma->actDev, 1u, &dma->slots[i].fence, VK_TRUE, XEVDEC_VKDMA_WAIT_TIMEOUT_NS);
                dma->slots[i].inFlight = 0;
            }
        }
    }
    dma->inFlightCount = 0u;
    dma->nextSlot = 0u;
    if (dma->gpuHung) {
        /* P0-1: GPU may still be writing to pinned entries; detach actDev and evict only unpinned entries. */
        dma->actDev = VK_NULL_HANDLE;
        xevdec_vkdma_lru_clear_unpinned(&dma->cache, xevdec_vkdma_evict_vk, dma);
        xevdec_vkdma_lru_init_budget(&dma->cache,
                                     dma->cfgLruCap ? dma->cfgLruCap : XEVDEC_VKDMA_LRU_CAP,
                                     dma->cfgMaxBytes8 ? dma->cfgMaxBytes8 : XEVDEC_VKDMA_LRU_MAX_BYTES);
    } else {
        xevdec_vkdma_lru_clear(&dma->cache, xevdec_vkdma_evict_vk, dma);
    }
    if (dma->actDev) {
        for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++) {
            if (dma->slots[i].fence != VK_NULL_HANDLE && dma->pDestroyFence) {
                dma->pDestroyFence(dma->actDev, dma->slots[i].fence, dma->alloc);
            }
            dma->slots[i].fence = VK_NULL_HANDLE;
            dma->slots[i].cmdBuf = VK_NULL_HANDLE;
            dma->slots[i].inFlight = 0;
        }
        if (dma->cmdPool != VK_NULL_HANDLE && dma->pDestroyCommandPool) {
            dma->pDestroyCommandPool(dma->actDev, dma->cmdPool, dma->alloc);
            dma->cmdPool = VK_NULL_HANDLE;
        }
    } else {
        for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++) {
            dma->slots[i].fence = VK_NULL_HANDLE;
            dma->slots[i].cmdBuf = VK_NULL_HANDLE;
            dma->slots[i].inFlight = 0;
        }
        dma->cmdPool = VK_NULL_HANDLE;
    }
    if (dma->devRef)
        av_buffer_unref(&dma->devRef);
    dma->hwdev = NULL;
    dma->vkdev = NULL;
    dma->physDev = VK_NULL_HANDLE;
    dma->actDev = VK_NULL_HANDLE;
    dma->alloc = NULL;
    dma->queue = VK_NULL_HANDLE;
    dma->state = 0;
}

static inline void xevdec_vkdma_teardown(XeVkDmaContext *dma) {
    if (!dma || !dma->mtxInited)
        return;
    pthread_mutex_lock(&dma->mtx);
    xevdec_vkdma_teardown_locked(dma);
    pthread_mutex_unlock(&dma->mtx);
}

static inline void xevdec_vkdma_flush_cache(XeVkDmaContext *dma) {
    if (!dma || !dma->mtxInited)
        return;
    pthread_mutex_lock(&dma->mtx);
    /* Always evict unpinned LRU entries even when state != 1 (e.g. after VK_ERROR_DEVICE_LOST)
     * so retained IOSurfaceRefs are never pinned until finalize. */
    if (!dma->gpuHung) {
        if (dma->inFlightCount == 0u)
            xevdec_vkdma_lru_clear(&dma->cache, xevdec_vkdma_evict_vk, dma);
        else
            xevdec_vkdma_lru_clear_unpinned(&dma->cache, xevdec_vkdma_evict_vk, dma);
    }
    pthread_mutex_unlock(&dma->mtx);
}

static inline bool xevdec_vkdma_take_device_lost(XeVkDmaContext *dma, bool *outWasHung) {
    if (outWasHung) *outWasHung = false;
    if (!dma || !dma->mtxInited)
        return false;
    pthread_mutex_lock(&dma->mtx);
    bool lost = (dma->deviceLost != 0);
    bool hung = (dma->gpuHung != 0);
    dma->deviceLost = 0;
    dma->gpuHung = 0;
    pthread_mutex_unlock(&dma->mtx);
    if (outWasHung) *outWasHung = hung;
    return lost;
}

static inline void xevdec_vkdma_destroy(XeVkDmaContext *dma) {
    if (!dma || !dma->mtxInited)
        return;
    pthread_mutex_lock(&dma->mtx);
    xevdec_vkdma_teardown_locked(dma);
    pthread_mutex_unlock(&dma->mtx);
    pthread_mutex_destroy(&dma->mtx);
    dma->mtxInited = 0;
}

static inline bool xevdec_vkdma_has_dev_ext(const AVVulkanDeviceContext *vkdev, const char *name) {
    if (!vkdev || !vkdev->enabled_dev_extensions || !name)
        return false;
    for (int i = 0; i < vkdev->nb_enabled_dev_extensions; i++) {
        if (vkdev->enabled_dev_extensions[i] && strcmp(vkdev->enabled_dev_extensions[i], name) == 0)
            return true;
    }
    return false;
}

static inline bool xevdec_vkdma_ensure_init_locked(XeVkDmaContext *dma, AVHWFramesContext *hwfc) {
    const char *disableEnv = getenv("XEVDEC_DISABLE_VKDMA");
    if (disableEnv && disableEnv[0] == '1')
        return false;

    if (!hwfc || !hwfc->device_ctx || !hwfc->device_ref)
        return false;
    AVHWDeviceContext *hwdev = hwfc->device_ctx;
    AVVulkanDeviceContext *vkdev = (AVVulkanDeviceContext *)hwdev->hwctx;
    if (!vkdev || !vkdev->inst || !vkdev->phys_dev || !vkdev->act_dev || !vkdev->get_proc_addr)
        return false;

    if (dma->state == 1 && dma->actDev == vkdev->act_dev)
        return true;
    if (dma->state == -1 && dma->actDev == vkdev->act_dev)
        return false;

    if (dma->state != 0)
        xevdec_vkdma_teardown_locked(dma);

    dma->actDev = vkdev->act_dev;

    if (!xevdec_vkdma_has_dev_ext(vkdev, VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME)) {
        if (!dma->loggedInit) {
            dma->loggedInit = 1;
            os_log(OS_LOG_DEFAULT, "XeVDec: ZeroCopyDMA unavailable (VK_EXT_external_memory_host not enabled on VkDevice); using AVX2 fallback");
        }
        dma->state = -1;
        return false;
    }

    if (!vkdev->lock_queue || !vkdev->unlock_queue) {
        dma->state = -1;
        return false;
    }

    PFN_vkGetInstanceProcAddr gipa = vkdev->get_proc_addr;
    dma->pGetPhysicalDeviceProperties2 =
        (PFN_vkGetPhysicalDeviceProperties2)gipa(vkdev->inst, "vkGetPhysicalDeviceProperties2");
    dma->pGetPhysicalDeviceMemoryProperties =
        (PFN_vkGetPhysicalDeviceMemoryProperties)gipa(vkdev->inst, "vkGetPhysicalDeviceMemoryProperties");
    dma->pGetDeviceProcAddr =
        (PFN_vkGetDeviceProcAddr)gipa(vkdev->inst, "vkGetDeviceProcAddr");
    if (!dma->pGetPhysicalDeviceProperties2 ||
        !dma->pGetPhysicalDeviceMemoryProperties ||
        !dma->pGetDeviceProcAddr) {
        dma->state = -1;
        return false;
    }

    PFN_vkGetDeviceProcAddr gdpa = dma->pGetDeviceProcAddr;
    VkDevice dev = vkdev->act_dev;

#define XE_LOAD_DEV_FN(field, name) \
    do { \
        dma->field = (PFN_##name)gdpa(dev, #name); \
        if (!dma->field) { dma->state = -1; return false; } \
    } while (0)

    XE_LOAD_DEV_FN(pGetMemoryHostPointerPropertiesEXT, vkGetMemoryHostPointerPropertiesEXT);
    XE_LOAD_DEV_FN(pGetDeviceQueue,                    vkGetDeviceQueue);
    XE_LOAD_DEV_FN(pCreateCommandPool,                 vkCreateCommandPool);
    XE_LOAD_DEV_FN(pDestroyCommandPool,                vkDestroyCommandPool);
    XE_LOAD_DEV_FN(pAllocateCommandBuffers,            vkAllocateCommandBuffers);
    XE_LOAD_DEV_FN(pBeginCommandBuffer,                vkBeginCommandBuffer);
    XE_LOAD_DEV_FN(pEndCommandBuffer,                  vkEndCommandBuffer);
    XE_LOAD_DEV_FN(pResetCommandBuffer,                vkResetCommandBuffer);
    XE_LOAD_DEV_FN(pCmdPipelineBarrier2,               vkCmdPipelineBarrier2);
    XE_LOAD_DEV_FN(pCmdCopyImageToBuffer,              vkCmdCopyImageToBuffer);
    XE_LOAD_DEV_FN(pCreateFence,                       vkCreateFence);
    XE_LOAD_DEV_FN(pDestroyFence,                      vkDestroyFence);
    XE_LOAD_DEV_FN(pResetFences,                       vkResetFences);
    XE_LOAD_DEV_FN(pWaitForFences,                     vkWaitForFences);
    XE_LOAD_DEV_FN(pQueueSubmit2,                      vkQueueSubmit2);
    XE_LOAD_DEV_FN(pCreateBuffer,                      vkCreateBuffer);
    XE_LOAD_DEV_FN(pDestroyBuffer,                     vkDestroyBuffer);
    XE_LOAD_DEV_FN(pGetBufferMemoryRequirements,       vkGetBufferMemoryRequirements);
    XE_LOAD_DEV_FN(pAllocateMemory,                    vkAllocateMemory);
    XE_LOAD_DEV_FN(pFreeMemory,                        vkFreeMemory);
    XE_LOAD_DEV_FN(pBindBufferMemory,                  vkBindBufferMemory);
#undef XE_LOAD_DEV_FN

    /* Query minImportedHostPointerAlignment and memory properties. */
    VkPhysicalDeviceExternalMemoryHostPropertiesEXT hostProps = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_MEMORY_HOST_PROPERTIES_EXT,
    };
    VkPhysicalDeviceProperties2 props2 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,
        .pNext = &hostProps,
    };
    dma->pGetPhysicalDeviceProperties2(vkdev->phys_dev, &props2);
    if (!xevdec_vkdma_is_pow2((size_t)hostProps.minImportedHostPointerAlignment)) {
        dma->state = -1;
        return false;
    }

    long ps = sysconf(_SC_PAGESIZE);
    size_t pageSize = (ps > 0) ? (size_t)ps : 4096u;
    if (!xevdec_vkdma_is_pow2(pageSize)) {
        dma->state = -1;
        return false;
    }

    dma->pGetPhysicalDeviceMemoryProperties(vkdev->phys_dev, &dma->memProps);

    /* Select transfer-capable queue family from AVVulkanDeviceContext.qf[]. */
    XeVkDmaQueueFamilyDesc qfDescs[64];
    int nbQfs = (vkdev->nb_qf > 64) ? 64 : vkdev->nb_qf;
    for (int i = 0; i < nbQfs; i++) {
        qfDescs[i] = (XeVkDmaQueueFamilyDesc){
            .idx   = vkdev->qf[i].idx,
            .num   = vkdev->qf[i].num,
            .flags = vkdev->qf[i].flags,
        };
    }
    uint32_t qfIdx = 0u;
    if (!xevdec_vkdma_select_transfer_qf(qfDescs, nbQfs, &qfIdx)) {
        dma->state = -1;
        return false;
    }

    AVBufferRef *devRef = av_buffer_ref(hwfc->device_ref);
    if (!devRef) {
        dma->state = -1;
        return false;
    }

    VkCommandPool cmdPool = VK_NULL_HANDLE;
    VkCommandPoolCreateInfo cpInfo = {
        .sType            = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags            = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT |
                            VK_COMMAND_POOL_CREATE_TRANSIENT_BIT,
        .queueFamilyIndex = qfIdx,
    };
    if (dma->pCreateCommandPool(dev, &cpInfo, vkdev->alloc, &cmdPool) != VK_SUCCESS) {
        av_buffer_unref(&devRef);
        dma->state = -1;
        return false;
    }

    VkCommandBuffer cmdBufs[XEVDEC_VKDMA_RING_SIZE];
    memset(cmdBufs, 0, sizeof(cmdBufs));
    VkCommandBufferAllocateInfo cbInfo = {
        .sType              = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool        = cmdPool,
        .level              = VK_COMMAND_BUFFER_LEVEL_PRIMARY,
        .commandBufferCount = XEVDEC_VKDMA_RING_SIZE,
    };
    if (dma->pAllocateCommandBuffers(dev, &cbInfo, cmdBufs) != VK_SUCCESS) {
        dma->pDestroyCommandPool(dev, cmdPool, vkdev->alloc);
        av_buffer_unref(&devRef);
        dma->state = -1;
        return false;
    }

    VkFence fences[XEVDEC_VKDMA_RING_SIZE];
    memset(fences, 0, sizeof(fences));
    VkFenceCreateInfo fenceInfo = {
        .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,
    };
    for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++) {
        if (dma->pCreateFence(dev, &fenceInfo, vkdev->alloc, &fences[i]) != VK_SUCCESS) {
            for (uint32_t j = 0; j < i; j++)
                dma->pDestroyFence(dev, fences[j], vkdev->alloc);
            dma->pDestroyCommandPool(dev, cmdPool, vkdev->alloc);
            av_buffer_unref(&devRef);
            dma->state = -1;
            return false;
        }
    }

    VkQueue queue = VK_NULL_HANDLE;
    dma->pGetDeviceQueue(dev, qfIdx, 0u, &queue);
    if (queue == VK_NULL_HANDLE) {
        for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++)
            dma->pDestroyFence(dev, fences[i], vkdev->alloc);
        dma->pDestroyCommandPool(dev, cmdPool, vkdev->alloc);
        av_buffer_unref(&devRef);
        dma->state = -1;
        return false;
    }

    dma->devRef       = devRef;
    dma->hwdev        = hwdev;
    dma->vkdev        = vkdev;
    dma->physDev      = vkdev->phys_dev;
    dma->actDev       = dev;
    dma->alloc        = vkdev->alloc;
    dma->queueFamily  = qfIdx;
    dma->queueIndex   = 0u;
    dma->queue        = queue;
    dma->cmdPool      = cmdPool;
    for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++) {
        dma->slots[i].cmdBuf   = cmdBufs[i];
        dma->slots[i].fence    = fences[i];
        dma->slots[i].inFlight = 0;
    }
    dma->nextSlot      = 0u;
    dma->inFlightCount = 0u;
    dma->minHostAlign  = (size_t)hostProps.minImportedHostPointerAlignment;
    dma->pageSize      = pageSize;
    dma->cfgLruCap     = xevdec_vkdma_runtime_lru_cap();
    dma->cfgMaxBytes8  = xevdec_vkdma_runtime_lru_budget(XEVDEC_VKDMA_FMT_NV12);
    dma->cfgMaxBytes10 = xevdec_vkdma_runtime_lru_budget(XEVDEC_VKDMA_FMT_P010);
    xevdec_vkdma_lru_init_budget(&dma->cache, dma->cfgLruCap, dma->cfgMaxBytes8);
    dma->state         = 1;

    if (!dma->loggedInit) {
        dma->loggedInit = 1;
        os_log(OS_LOG_DEFAULT,
               "XeVDec: initialized ZeroCopyDMA engine (qf=%u, ring=%u, minHostAlign=%zu, pageSize=%zu, lruCap=%u, lruMaxMB=%zu/%zu)",
               dma->queueFamily, (unsigned)XEVDEC_VKDMA_RING_SIZE, dma->minHostAlign, dma->pageSize,
               (unsigned)dma->cache.capacity, dma->cfgMaxBytes8 >> 20, dma->cfgMaxBytes10 >> 20);
    }
    return true;
}

static inline XeVkDmaCacheEntry *xevdec_vkdma_import_iosurface_locked(XeVkDmaContext *dma,
                                                                      IOSurfaceRef surf,
                                                                      const XeVkDmaCacheKey *key,
                                                                      size_t importSize) {
    VkMemoryHostPointerPropertiesEXT hostProps = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_HOST_POINTER_PROPERTIES_EXT,
    };
    VkResult res = dma->pGetMemoryHostPointerPropertiesEXT(
        dma->actDev,
        VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT,
        (void *)key->baseAddr,
        &hostProps);
    if (res != VK_SUCCESS || hostProps.memoryTypeBits == 0u)
        return NULL;

    VkExternalMemoryBufferCreateInfo extBufInfo = {
        .sType       = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT,
    };
    VkBufferCreateInfo bufInfo = {
        .sType       = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .pNext       = &extBufInfo,
        .size        = (VkDeviceSize)importSize,
        .usage       = VK_BUFFER_USAGE_TRANSFER_DST_BIT,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE,
    };
    VkBuffer buf = VK_NULL_HANDLE;
    if (dma->pCreateBuffer(dma->actDev, &bufInfo, dma->alloc, &buf) != VK_SUCCESS)
        return NULL;

    VkMemoryRequirements memReq;
    dma->pGetBufferMemoryRequirements(dma->actDev, buf, &memReq);

    /* Never import more bytes than the IOSurface's page-aligned VM allocation. */
    if (memReq.size > (VkDeviceSize)importSize) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        return NULL;
    }

    uint32_t memTypeIdx = xevdec_vkdma_select_coherent_mem_type(&dma->memProps,
                                                                memReq.memoryTypeBits,
                                                                hostProps.memoryTypeBits);
    if (memTypeIdx == UINT32_MAX) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        return NULL;
    }

    VkImportMemoryHostPointerInfoEXT importInfo = {
        .sType        = VK_STRUCTURE_TYPE_IMPORT_MEMORY_HOST_POINTER_INFO_EXT,
        .handleType   = VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT,
        .pHostPointer = (void *)key->baseAddr,
    };
    VkMemoryAllocateInfo allocInfo = {
        .sType           = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .pNext           = &importInfo,
        .allocationSize  = (VkDeviceSize)importSize,
        .memoryTypeIndex = memTypeIdx,
    };
    VkDeviceMemory mem = VK_NULL_HANDLE;
    if (dma->pAllocateMemory(dma->actDev, &allocInfo, dma->alloc, &mem) != VK_SUCCESS) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        return NULL;
    }

    if (dma->pBindBufferMemory(dma->actDev, buf, mem, 0u) != VK_SUCCESS) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        dma->pFreeMemory(dma->actDev, mem, dma->alloc);
        return NULL;
    }

    /*
     * Retain IOSurfaceRef (without incrementing IOSurface use count) so its Mach VM mapping
     * stays pinned until the LRU entry is evicted and VkDeviceMemory is freed first.
     */
    void *retainedSurf = (void *)CFRetain(surf);
    XeVkDmaCacheEntry *entry = xevdec_vkdma_lru_insert(&dma->cache, key, importSize,
                                                       buf, mem, retainedSurf,
                                                       xevdec_vkdma_evict_vk, dma);
    if (!entry) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        dma->pFreeMemory(dma->actDev, mem, dma->alloc);
        CFRelease((CFTypeRef)retainedSurf);
        return NULL;
    }
    return entry;
}

/*
 * Stage 1 (Submit): Record & enqueue direct GPU DMA AVVkFrame -> locked IOSurface into a
 * ring slot WITHOUT blocking on vkWaitForFences. Caller MUST hold CVPixelBufferLockBaseAddress(pb, 0)
 * until Stage 2 (xevdec_vkdma_wait_frame) returns!
 */
static inline bool xevdec_vkdma_submit_frame(XeVkDmaContext *dma,
                                             AVFrame *src,
                                             CVPixelBufferRef pb,
                                             enum AVPixelFormat swFmt,
                                             XeVkDmaJob *outJob) {
    if (outJob)
        memset(outJob, 0, sizeof(*outJob));
    if (!dma || !dma->mtxInited || !src || !pb || !outJob)
        return false;
    if (src->format != AV_PIX_FMT_VULKAN || !src->data[0] || !src->hw_frames_ctx)
        return false;

    XeVkDmaPixelFormat dmaFmt;
    VkFormat expectedVkFmt;
    if (swFmt == AV_PIX_FMT_NV12) {
        dmaFmt = XEVDEC_VKDMA_FMT_NV12;
        expectedVkFmt = VK_FORMAT_G8_B8R8_2PLANE_420_UNORM;
    } else if (swFmt == AV_PIX_FMT_P010LE) {
        dmaFmt = XEVDEC_VKDMA_FMT_P010;
        expectedVkFmt = VK_FORMAT_G10X6_B10X6R10X6_2PLANE_420_UNORM_3PACK16;
    } else {
        return false;
    }

    IOSurfaceRef surf = CVPixelBufferGetIOSurface(pb);
    if (!surf)
        return false;

    AVHWFramesContext *hwfc = (AVHWFramesContext *)src->hw_frames_ctx->data;
    if (!hwfc || !hwfc->hwctx)
        return false;
    AVVulkanFramesContext *vkfc = (AVVulkanFramesContext *)hwfc->hwctx;
    AVVkFrame *vkf = (AVVkFrame *)src->data[0];

    /* Require single multi-plane VkImage with TRANSFER_SRC_BIT, matching format, and valid timeline sem. */
    if (vkf->img[0] == VK_NULL_HANDLE || vkf->img[1] != VK_NULL_HANDLE || vkf->sem[0] == VK_NULL_HANDLE)
        return false;
    if (!(vkfc->usage & VK_IMAGE_USAGE_TRANSFER_SRC_BIT))
        return false;
    if (vkfc->format[0] != expectedVkFmt)
        return false;
    if (!vkfc->lock_frame || !vkfc->unlock_frame)
        return false;

    void *surfBase = IOSurfaceGetBaseAddress(surf);
    size_t surfAllocSize = IOSurfaceGetAllocSize(surf);
    void *dstY = CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    void *dstUV = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    if (!surfBase || surfAllocSize == 0u || !dstY || !dstUV)
        return false;

    int cropL = 0, cropT = 0, visW = src->width, visH = src->height;
    if (src->width <= 0 || src->height <= 0)
        return false;
    if (src->crop_left || src->crop_right || src->crop_top || src->crop_bottom) {
        if (src->crop_left >= (size_t)INT_MAX - src->crop_right ||
            src->crop_top  >= (size_t)INT_MAX - src->crop_bottom ||
            (src->crop_left + src->crop_right) >= (size_t)src->width ||
            (src->crop_top  + src->crop_bottom) >= (size_t)src->height)
            return false;
        cropL = (int)(src->crop_left & ~(size_t)1u);
        cropT = (int)(src->crop_top  & ~(size_t)1u);
        visW = src->width  - cropL - (int)src->crop_right;
        visH = src->height - cropT - (int)src->crop_bottom;
        if (visW <= 0 || visH <= 0)
            return false;
    }

    const size_t dstW = CVPixelBufferGetWidth(pb), dstH = CVPixelBufferGetHeight(pb);
    if (dstW == 0 || dstH == 0 || dstW > (size_t)visW || dstH > (size_t)visH)
        return false;

    pthread_mutex_lock(&dma->mtx);

    if (!xevdec_vkdma_ensure_init_locked(dma, hwfc)) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    /* Scale LRU UMA budget automatically for 10-bit P010 ('x420') vs 8-bit NV12 (honoring env overrides). */
    const size_t wantBudget = (dmaFmt == XEVDEC_VKDMA_FMT_P010)
        ? (dma->cfgMaxBytes10 ? dma->cfgMaxBytes10 : XEVDEC_VKDMA_LRU_MAX_BYTES_10BIT)
        : (dma->cfgMaxBytes8  ? dma->cfgMaxBytes8  : XEVDEC_VKDMA_LRU_MAX_BYTES);
    if (dma->cache.maxBytes < wantBudget)
        dma->cache.maxBytes = wantBudget;

    /* Find an idle ring slot (strictly round-robin; caller semaphore guarantees one is free). */
    uint32_t slotIdx = XEVDEC_VKDMA_RING_SIZE;
    for (uint32_t k = 0; k < XEVDEC_VKDMA_RING_SIZE; k++) {
        uint32_t cand = (dma->nextSlot + k) % XEVDEC_VKDMA_RING_SIZE;
        if (!dma->slots[cand].inFlight &&
            dma->slots[cand].cmdBuf != VK_NULL_HANDLE &&
            dma->slots[cand].fence != VK_NULL_HANDLE) {
            slotIdx = cand;
            break;
        }
    }
    if (slotIdx >= XEVDEC_VKDMA_RING_SIZE) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    XeVkDmaPlaneLayout layout = {
        .width         = (int)dstW,
        .height        = (int)dstH,
        .codedWidth    = hwfc->width,
        .codedHeight   = hwfc->height,
        .cropLeft      = cropL,
        .cropTop       = cropT,
        .fmt           = dmaFmt,
        .surfBase      = (uintptr_t)surfBase,
        .surfAllocSize = surfAllocSize,
        .planeYAddr    = (uintptr_t)dstY,
        .strideY       = strideY,
        .planeUVAddr   = (uintptr_t)dstUV,
        .strideUV      = strideUV,
        .minHostAlign  = dma->minHostAlign,
        .pageSize      = dma->pageSize,
    };
    XeVkDmaCopyPlan plan;
    if (!xevdec_vkdma_build_copy_plan(&layout, &plan)) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    XeVkDmaCacheKey key = {
        .surfaceId = (uint32_t)IOSurfaceGetID(surf),
        .baseAddr  = (uintptr_t)surfBase,
        .allocSize = surfAllocSize,
    };
    XeVkDmaCacheEntry *entry = xevdec_vkdma_lru_lookup(&dma->cache, &key);
    if (entry && entry->importSize < plan.importSize)
        entry = NULL;
    if (!entry) {
        entry = xevdec_vkdma_import_iosurface_locked(dma, surf, &key, plan.importSize);
        if (!entry) {
            pthread_mutex_unlock(&dma->mtx);
            return false;
        }
    }
    const uint32_t cacheIdx = (uint32_t)(entry - dma->cache.entries);
    VkBuffer dstBuf = entry->buf;
    VkCommandBuffer cmdBuf = dma->slots[slotIdx].cmdBuf;
    VkFence fence = dma->slots[slotIdx].fence;
    VkDevice actDev = dma->actDev;
    VkQueue queue = dma->queue;
    const uint32_t queueFamily = dma->queueFamily;
    const uint32_t queueIndex = dma->queueIndex;
    AVHWDeviceContext *hwdev = dma->hwdev;
    AVVulkanDeviceContext *vkdev = dma->vkdev;
    PFN_vkResetCommandBuffer pResetCmd = dma->pResetCommandBuffer;
    PFN_vkBeginCommandBuffer pBeginCmd = dma->pBeginCommandBuffer;
    PFN_vkCmdPipelineBarrier2 pBarrier2 = dma->pCmdPipelineBarrier2;
    PFN_vkCmdCopyImageToBuffer pCopyImg = dma->pCmdCopyImageToBuffer;
    PFN_vkEndCommandBuffer pEndCmd = dma->pEndCommandBuffer;
    PFN_vkResetFences pResetFences = dma->pResetFences;
    PFN_vkQueueSubmit2 pQueueSubmit2 = dma->pQueueSubmit2;
    PFN_vkWaitForFences pWaitForFences = dma->pWaitForFences;

    /* Pin LRU cache entry & mark ring slot in-flight BEFORE releasing dma->mtx so neither
     * can be evicted/reused while cmdBuf recording & vkQueueSubmit2 (execbuf ioctl) run
     * outside dma->mtx without blocking dmaWaitQueue / xevdec_vkdma_wait_frame (r55). */
    entry->pinCount++;
    dma->slots[slotIdx].inFlight = 1;
    dma->inFlightCount++;
    dma->nextSlot = (slotIdx + 1u) % XEVDEC_VKDMA_RING_SIZE;
    pthread_mutex_unlock(&dma->mtx);

    /*
     * CRITICAL DPB INTEGRITY CONTRACT (mirrors hwcontext_vulkan.c:4585-4661 + vulkan.c:824-965):
     *   Lock order: vkfc->lock_frame -> vkdev->lock_queue (matches FFmpeg; dma->mtx NOT held!).
     *   Decoded AVVkFrames remain in the H.264/HEVC/VP9/AV1 DPB as reference pictures for
     *   subsequent P/B frames; we must wait on vkf->sem[0]@waitVal, signal vkf->sem[0]@(waitVal+1),
     *   and update vkf->layout[0], vkf->access[0], vkf->queue_family[0] atomically before
     *   unlocking vkfc->unlock_frame.
     */
    vkfc->lock_frame(hwfc, vkf);

    const VkImageLayout oldLayout = vkf->layout[0];
    const VkAccessFlagBits oldAccess = vkf->access[0];
    const uint32_t oldQf = vkf->queue_family[0];
    const uint64_t waitVal = vkf->sem_value[0];
    const uint64_t sigVal = waitVal + 1u;
    VkResult subRes = VK_SUCCESS;
    bool ok = false;

    /* Concurrent images use VK_QUEUE_FAMILY_IGNORED; exclusive images must already match queueFamily. */
    if (oldQf == VK_QUEUE_FAMILY_IGNORED || oldQf == queueFamily) {
        const uint32_t dstQf = (oldQf == VK_QUEUE_FAMILY_IGNORED) ? VK_QUEUE_FAMILY_IGNORED : queueFamily;
        VkCommandBufferBeginInfo beginInfo = {
            .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
        };
        if (pResetCmd(cmdBuf, 0u) == VK_SUCCESS &&
            pBeginCmd(cmdBuf, &beginInfo) == VK_SUCCESS) {
            /*
             * Note: AVVkFrame.access[0] is 32-bit VkAccessFlagBits, so FFmpeg's 64-bit
             * VK_ACCESS_2_VIDEO_DECODE_WRITE_BIT_KHR (bit 36) truncates to 0 in vkf->access[0].
             * Include VK_ACCESS_2_MEMORY_WRITE_BIT when coming from video decode layouts so all
             * prior decode writes are guaranteed available before transfer read.
             */
            VkAccessFlags2 srcAccessMask = (VkAccessFlags2)oldAccess;
            if (oldLayout == VK_IMAGE_LAYOUT_VIDEO_DECODE_DST_KHR ||
                oldLayout == VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR) {
                srcAccessMask |= VK_ACCESS_2_MEMORY_WRITE_BIT;
            }

            VkImageMemoryBarrier2 preBar = {
                .sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
                .srcStageMask        = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
                .srcAccessMask       = srcAccessMask,
                .dstStageMask        = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
                .dstAccessMask       = VK_ACCESS_2_TRANSFER_READ_BIT,
                .oldLayout           = oldLayout,
                .newLayout           = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                .srcQueueFamilyIndex = oldQf,
                .dstQueueFamilyIndex = dstQf,
                .image               = vkf->img[0],
                .subresourceRange    = {
                    .aspectMask     = VK_IMAGE_ASPECT_COLOR_BIT,
                    .baseMipLevel   = 0u,
                    .levelCount     = 1u,
                    .baseArrayLayer = 0u,
                    .layerCount     = 1u,
                },
            };
            VkDependencyInfo preDep = {
                .sType                   = VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
                .imageMemoryBarrierCount = 1u,
                .pImageMemoryBarriers    = &preBar,
            };
            pBarrier2(cmdBuf, &preDep);

            /* Direct 2-plane GPU DMA straight into the host-imported IOSurface VkBuffer. */
            pCopyImg(cmdBuf,
                     vkf->img[0],
                     VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                     dstBuf,
                     2u,
                     plan.regions);

            /* Make GPU transfer writes visible to host / IOSurface consumers. */
            VkMemoryBarrier2 postBar = {
                .sType         = VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
                .srcStageMask  = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
                .srcAccessMask = VK_ACCESS_2_TRANSFER_WRITE_BIT,
                .dstStageMask  = VK_PIPELINE_STAGE_2_HOST_BIT,
                .dstAccessMask = VK_ACCESS_2_HOST_READ_BIT,
            };
            VkDependencyInfo postDep = {
                .sType              = VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
                .memoryBarrierCount = 1u,
                .pMemoryBarriers    = &postBar,
            };
            pBarrier2(cmdBuf, &postDep);

            if (pEndCmd(cmdBuf) == VK_SUCCESS &&
                pResetFences(actDev, 1u, &fence) == VK_SUCCESS) {
                VkSemaphoreSubmitInfo waitSem = {
                    .sType     = VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
                    .semaphore = vkf->sem[0],
                    .value     = waitVal,
                    .stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
                };
                VkSemaphoreSubmitInfo sigSem = {
                    .sType     = VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
                    .semaphore = vkf->sem[0],
                    .value     = sigVal,
                    .stageMask = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
                };
                VkCommandBufferSubmitInfo cmdSubmit = {
                    .sType         = VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO,
                    .commandBuffer = cmdBuf,
                };
                VkSubmitInfo2 submitInfo = {
                    .sType                    = VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
                    .waitSemaphoreInfoCount   = 1u,
                    .pWaitSemaphoreInfos      = &waitSem,
                    .commandBufferInfoCount   = 1u,
                    .pCommandBufferInfos      = &cmdSubmit,
                    .signalSemaphoreInfoCount = 1u,
                    .pSignalSemaphoreInfos    = &sigSem,
                };

                const uint64_t gpuT0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                vkdev->lock_queue(hwdev, queueFamily, queueIndex);
                subRes = pQueueSubmit2(queue, 1u, &submitInfo, fence);
                vkdev->unlock_queue(hwdev, queueFamily, queueIndex);

                if (subRes == VK_SUCCESS) {
                    vkf->sem_value[0]    = sigVal;
                    vkf->layout[0]       = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
                    vkf->access[0]       = VK_ACCESS_TRANSFER_READ_BIT;
                    vkf->queue_family[0] = dstQf;

                    outJob->slotIdx        = slotIdx;
                    outJob->cacheIdx       = cacheIdx;
                    outJob->gpuT0          = gpuT0;
                    outJob->dev            = actDev;
                    outJob->fence          = fence;
                    outJob->pWaitForFences = pWaitForFences;
                    ok = true;
                }
            }
        }
    }

    /* Unlock frame immediately after submit so decodeQueue can queue next DPB users via sem_value. */
    vkfc->unlock_frame(hwfc, vkf);

    if (!ok) {
        pthread_mutex_lock(&dma->mtx);
        if (cacheIdx < dma->cache.capacity && dma->cache.entries[cacheIdx].pinCount > 0u)
            dma->cache.entries[cacheIdx].pinCount--;
        if (dma->slots[slotIdx].inFlight) {
            dma->slots[slotIdx].inFlight = 0;
            if (dma->inFlightCount > 0u)
                dma->inFlightCount--;
        }
        if (subRes != VK_SUCCESS) {
            dma->lastResult = subRes;
            if (subRes == VK_ERROR_DEVICE_LOST) {
                dma->deviceLost = 1;
                dma->state = -1;
                xevdec_vkdma_lru_clear_unpinned(&dma->cache, xevdec_vkdma_evict_vk, dma);
            }
        }
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    return true;
}

/*
 * Stage 2 (Wait/Retire): Wait for an in-flight ZeroCopyDMA job's VkFence WITHOUT holding dma->mtx
 * so Stage 1 can overlap subsequent submissions on the ring. Guarantees GPU DMA completion before
 * caller unlocks CVPixelBuffer or calls VTDecoderSessionEmitDecodedFrame.
 */
static inline bool xevdec_vkdma_wait_frame(XeVkDmaContext *dma,
                                           const XeVkDmaJob *job,
                                           CVPixelBufferRef pb,
                                           uint64_t *outGpuStartNs,
                                           uint64_t *outGpuEndNs) {
    if (outGpuStartNs) *outGpuStartNs = 0;
    if (outGpuEndNs)   *outGpuEndNs = 0;
    if (!dma || !dma->mtxInited || !job || !job->pWaitForFences ||
        job->dev == VK_NULL_HANDLE || job->fence == VK_NULL_HANDLE)
        return false;

    VkResult waitRes = job->pWaitForFences(job->dev, 1u, &job->fence, VK_TRUE, XEVDEC_VKDMA_WAIT_TIMEOUT_NS);
    const uint64_t gpuT1 = (waitRes == VK_SUCCESS) ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0u;

    pthread_mutex_lock(&dma->mtx);
    dma->lastResult = waitRes;
    /* P0-1: Only unpin the IOSurface VkBuffer/userptr when the GPU is guaranteed done
     * (VK_SUCCESS or VK_ERROR_DEVICE_LOST). On VK_TIMEOUT, keep the hung entry pinned so
     * xevdec_vkdma_lru_clear_unpinned never destroys/unwires it while BCS0 DMA is hung! */
    if (xevdec_vkdma_wait_result_allows_unpin(waitRes) &&
        job->cacheIdx < dma->cache.capacity &&
        dma->cache.entries[job->cacheIdx].pinCount > 0u) {
        dma->cache.entries[job->cacheIdx].pinCount--;
    }
    if (job->slotIdx < XEVDEC_VKDMA_RING_SIZE && dma->slots[job->slotIdx].inFlight) {
        dma->slots[job->slotIdx].inFlight = 0;
        if (dma->inFlightCount > 0u)
            dma->inFlightCount--;
    }

    if (waitRes == VK_SUCCESS) {
        if (outGpuStartNs) *outGpuStartNs = job->gpuT0;
        if (outGpuEndNs)   *outGpuEndNs = gpuT1;
        dma->directDmaFrames++;
        if (dma->deviceLost && !dma->gpuHung && dma->inFlightCount == 0u)
            xevdec_vkdma_lru_clear(&dma->cache, xevdec_vkdma_evict_vk, dma);
    } else if (waitRes == VK_ERROR_DEVICE_LOST) {
        os_log_error(OS_LOG_DEFAULT, "XeVDec: ZeroCopyDMA vkWaitForFences VK_ERROR_DEVICE_LOST; evicting cache & retiring device");
        dma->deviceLost = 1;
        dma->state = -1;
        xevdec_vkdma_lru_clear_unpinned(&dma->cache, xevdec_vkdma_evict_vk, dma);
    } else {
        /* VK_TIMEOUT (5s) or unexpected error: GPU may still be writing into pb!
         * Keep pb locked & retained on a utility reaper until the fence signals or device is lost;
         * detach active Vulkan handles so teardown does not destroy in-flight objects early. */
        os_log_error(OS_LOG_DEFAULT, "XeVDec: ZeroCopyDMA vkWaitForFences timed out/failed (%d); retiring device & quarantining buffer",
                     (int)waitRes);
        dma->deviceLost = 1;
        dma->gpuHung = 1;
        dma->state = -1;
        CVPixelBufferRef hungPb = pb ? (CVPixelBufferRef)CFRetain(pb) : NULL;
        AVBufferRef *hungDevRef = dma->devRef ? av_buffer_ref(dma->devRef) : NULL;
        VkDevice hungDev = job->dev;
        VkFence hungFence = job->fence;
        PFN_vkWaitForFences pWait = job->pWaitForFences;
        if (dma->inFlightCount == 0u) {
            if (dma->devRef) {
                av_buffer_unref(&dma->devRef);
            }
            dma->cmdPool = VK_NULL_HANDLE;
            for (uint32_t i = 0; i < XEVDEC_VKDMA_RING_SIZE; i++) {
                dma->slots[i].fence = VK_NULL_HANDLE;
                dma->slots[i].cmdBuf = VK_NULL_HANDLE;
                dma->slots[i].inFlight = 0;
            }
            dma->actDev = VK_NULL_HANDLE;
        } else if (job->slotIdx < XEVDEC_VKDMA_RING_SIZE) {
            dma->slots[job->slotIdx].fence = VK_NULL_HANDLE;
            dma->slots[job->slotIdx].cmdBuf = VK_NULL_HANDLE;
        }
        /* Drop unrelated unpinned cache surface refs without destroying active VkBuffers while GPU is hung. */
        xevdec_vkdma_lru_clear_unpinned(&dma->cache, xevdec_vkdma_evict_vk, dma);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            bool done = false;
            if (hungDev != VK_NULL_HANDLE && hungFence != VK_NULL_HANDLE && pWait) {
                for (int tries = 0; tries < 60 && !done; tries++) {
                    VkResult wr = pWait(hungDev, 1u, &hungFence, VK_TRUE, 1000000000ULL);
                    if (wr == VK_SUCCESS || wr == VK_ERROR_DEVICE_LOST)
                        done = true;
                }
            } else {
                done = true;
            }
            if (done) {
                if (hungPb) {
                    CVPixelBufferUnlockBaseAddress(hungPb, 0);
                    CFRelease(hungPb);
                }
                if (hungDevRef) {
                    AVBufferRef *tmp = hungDevRef;
                    av_buffer_unref(&tmp);
                }
            } else {
                os_log_error(OS_LOG_DEFAULT, "XeVDec: ZeroCopyDMA GPU remained hung >60s; keeping buffer pinned to avoid UAF");
            }
        });
    }

    pthread_mutex_unlock(&dma->mtx);
    return (waitRes == VK_SUCCESS);
}

/*
 * Direct zero-CPU-copy GPU DMA from decoded AVVkFrame (NV12 or P010LE) straight into
 * a locked IOSurface-backed CVPixelBuffer (synchronous submit + wait wrapper).
 */
static inline bool xevdec_vkdma_copy_frame(XeVkDmaContext *dma,
                                           AVFrame *src,
                                           CVPixelBufferRef pb,
                                           enum AVPixelFormat swFmt,
                                           uint64_t *outGpuStartNs,
                                           uint64_t *outGpuEndNs) {
    XeVkDmaJob job;
    if (!xevdec_vkdma_submit_frame(dma, src, pb, swFmt, &job))
        return false;
    return xevdec_vkdma_wait_frame(dma, &job, pb, outGpuStartNs, outGpuEndNs);
}

typedef struct XeVkDmaStats {
    uint64_t directDmaFrames;
    uint64_t cacheHits;
    uint64_t cacheMisses;
    uint64_t cacheEvictions;
    uint64_t cacheCount;
    uint64_t cacheBytes;
} XeVkDmaStats;

static inline void xevdec_vkdma_get_stats(XeVkDmaContext *dma, XeVkDmaStats *out) {
    if (!out)
        return;
    memset(out, 0, sizeof(*out));
    if (!dma || !dma->mtxInited)
        return;
    pthread_mutex_lock(&dma->mtx);
    out->directDmaFrames = dma->directDmaFrames;
    out->cacheHits       = dma->cache.hits;
    out->cacheMisses     = dma->cache.misses;
    out->cacheEvictions  = dma->cache.evictions;
    out->cacheCount      = (uint64_t)dma->cache.count;
    out->cacheBytes      = (uint64_t)dma->cache.totalBytes;
    pthread_mutex_unlock(&dma->mtx);
}

#endif /* XEVDEC_VKDMA_ENABLE_RUNTIME */

#endif /* XEVDEC_VKDMA_H */

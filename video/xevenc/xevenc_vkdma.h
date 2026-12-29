/*
 * xevenc_vkdma.h — FFmpeg-Free Direct Vulkan IOSurface -> Tile4 VkImage GPU DMA Upload Engine
 * Target: Intel Core Ultra 5 125H (Meteor Lake Xe-LPG / Xe-LPM+, 8086:7d55, macOS Tahoe x86_64).
 *
 *   - Validates 4096-byte IOSurface alignment & non-overlapping Y/UV plane spans (NV12 / P010).
 *   - Imports pooled IOSurface backing memory via VK_EXT_external_memory_host into a bounded
 *     thread-safe 24-slot LRU cache keyed by (IOSurfaceID, baseAddr, allocSize).
 *   - Records HOST_WRITE->TRANSFER_READ + VkImageMemoryBarrier2 -> 2-region vkCmdCopyBufferToImage
 *     (PLANE_0 Y + PLANE_1 UV) and chains directly into vkCmdEncodeVideoKHR via timeline semaphore
 *     (zero redundant CPU Fence #1).
 *   - Idempotent context destruction (zeroes all Vulkan handles so double-destroy is safe).
 *
 * Pure layout, LRU cache, and context lifecycle primitives are always exposed for standalone
 * ASan+UBSan unit tests. Define XEVENC_VKDMA_ENABLE_RUNTIME before including to enable the live
 * CoreVideo / IOSurface upload path.
 */
#ifndef XEVENC_VKDMA_H
#define XEVENC_VKDMA_H

#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#ifndef VK_NO_PROTOTYPES
#define VK_NO_PROTOTYPES
#endif
#include <vulkan/vulkan.h>

#ifdef XEVENC_VKDMA_ENABLE_RUNTIME
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurface.h>
#endif

#define XEVENC_VKDMA_LRU_CAP             24u
#define XEVENC_VKDMA_LRU_MAX_BYTES       ((size_t)(192u << 20))
#define XEVENC_VKDMA_LRU_MAX_BYTES_10BIT ((size_t)(384u << 20))

typedef enum XeEncVkDmaPixelFormat {
    XEVENC_VKDMA_FMT_NV12 = 0,
    XEVENC_VKDMA_FMT_P010 = 1,
} XeEncVkDmaPixelFormat;

static inline size_t xevenc_vkdma_lru_budget_for_fmt(XeEncVkDmaPixelFormat fmt) {
    return (fmt == XEVENC_VKDMA_FMT_P010) ? XEVENC_VKDMA_LRU_MAX_BYTES_10BIT
                                          : XEVENC_VKDMA_LRU_MAX_BYTES;
}

typedef struct XeEncVkDmaPlaneLayout {
    int                   width;
    int                   height;
    int                   codedWidth;
    int                   codedHeight;
    XeEncVkDmaPixelFormat fmt;
    uintptr_t             surfBase;
    size_t                surfAllocSize;
    uintptr_t             planeYAddr;
    size_t                strideY;
    uintptr_t             planeUVAddr;
    size_t                strideUV;
    size_t                minHostAlign;
    size_t                pageSize;
} XeEncVkDmaPlaneLayout;

typedef struct XeEncVkDmaUploadPlan {
    size_t            importSize;
    VkBufferImageCopy regions[2];
} XeEncVkDmaUploadPlan;

static inline bool xevenc_vkdma_is_pow2(size_t v) {
    return v != 0u && (v & (v - 1u)) == 0u;
}

static inline bool xevenc_vkdma_build_upload_plan(const XeEncVkDmaPlaneLayout *in,
                                                  XeEncVkDmaUploadPlan *out) {
    if (!in || !out) return false;
    if (in->width <= 0 || in->height <= 0 || in->codedWidth <= 0 || in->codedHeight <= 0)
        return false;
    if (in->width > in->codedWidth || in->height > in->codedHeight)
        return false;
    if (in->surfBase == 0u || in->surfAllocSize == 0u)
        return false;
    if (in->planeYAddr == 0u || in->planeUVAddr == 0u)
        return false;
    if (!xevenc_vkdma_is_pow2(in->minHostAlign) || !xevenc_vkdma_is_pow2(in->pageSize))
        return false;
    if ((in->surfBase & (in->minHostAlign - 1u)) != 0u)
        return false;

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
    if (importSize == 0u || importSize > (size_t)UINT32_MAX)
        return false;

    size_t yTexelBytes = 0u, uvTexelBytes = 0u;
    if (in->fmt == XEVENC_VKDMA_FMT_NV12) {
        yTexelBytes = 1u;
        uvTexelBytes = 2u;
    } else if (in->fmt == XEVENC_VKDMA_FMT_P010) {
        yTexelBytes = 2u;
        uvTexelBytes = 4u;
    } else {
        return false;
    }

    if ((in->codedWidth & 1) != 0 || (in->codedHeight & 1) != 0)
        return false;
    const int uvW = (in->width + 1) / 2;
    const int uvH = (in->height + 1) / 2;
    if (uvW <= 0 || uvH <= 0 || uvW > (in->codedWidth / 2) || uvH > (in->codedHeight / 2))
        return false;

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

    if (in->planeYAddr < in->surfBase || in->planeUVAddr < in->surfBase)
        return false;
    const size_t offY = (size_t)(in->planeYAddr - in->surfBase);
    const size_t offUV = (size_t)(in->planeUVAddr - in->surfBase);
    if ((offY % yTexelBytes) != 0u || (offUV % uvTexelBytes) != 0u)
        return false;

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
        .imageOffset = { 0, 0, 0 },
        .imageExtent = { (uint32_t)in->width, (uint32_t)in->height, 1u },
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
        .imageOffset = { 0, 0, 0 },
        .imageExtent = { (uint32_t)uvW, (uint32_t)uvH, 1u },
    };
    return true;
}

/* ---- Bounded LRU Cache ---- */

typedef struct XeEncVkDmaCacheKey {
    uint32_t  surfaceId;
    uintptr_t baseAddr;
    size_t    allocSize;
} XeEncVkDmaCacheKey;

typedef struct XeEncVkDmaCacheEntry {
    int                inUse;
    XeEncVkDmaCacheKey key;
    size_t             importSize;
    uint64_t           lastUsed;
    VkBuffer           buf;
    VkDeviceMemory     mem;
    void              *surfRef;
} XeEncVkDmaCacheEntry;

typedef void (*XeEncVkDmaEvictFn)(XeEncVkDmaCacheEntry *entry, void *userCtx);

typedef struct XeEncVkDmaLruCache {
    XeEncVkDmaCacheEntry entries[XEVENC_VKDMA_LRU_CAP];
    size_t               capacity;
    size_t               count;
    size_t               maxBytes;   /* 0 = unlimited byte budget (count-bounded only) */
    size_t               totalBytes; /* Sum of importSize across all inUse entries */
    uint64_t             clock;
    uint64_t             hits;
    uint64_t             misses;
    uint64_t             evictions;
} XeEncVkDmaLruCache;

static inline bool xevenc_vkdma_key_eq(const XeEncVkDmaCacheKey *a, const XeEncVkDmaCacheKey *b) {
    return a->surfaceId == b->surfaceId && a->baseAddr == b->baseAddr && a->allocSize == b->allocSize;
}

static inline void xevenc_vkdma_lru_init_budget(XeEncVkDmaLruCache *c, size_t cap, size_t maxBytes) {
    if (!c) return;
    memset(c, 0, sizeof(*c));
    c->capacity = (cap == 0u || cap > XEVENC_VKDMA_LRU_CAP) ? XEVENC_VKDMA_LRU_CAP : cap;
    c->maxBytes = maxBytes;
}

static inline void xevenc_vkdma_lru_init(XeEncVkDmaLruCache *c, size_t cap) {
    xevenc_vkdma_lru_init_budget(c, cap, 0u);
}

static inline XeEncVkDmaCacheEntry *xevenc_vkdma_lru_lookup(XeEncVkDmaLruCache *c,
                                                            const XeEncVkDmaCacheKey *key) {
    if (!c || !key) return NULL;
    for (size_t i = 0u; i < c->capacity; i++) {
        if (c->entries[i].inUse && xevenc_vkdma_key_eq(&c->entries[i].key, key)) {
            c->entries[i].lastUsed = ++c->clock;
            c->hits++;
            return &c->entries[i];
        }
    }
    c->misses++;
    return NULL;
}

static inline void xevenc_vkdma_lru_evict_slot(XeEncVkDmaLruCache *c,
                                               size_t idx,
                                               bool countAsEviction,
                                               XeEncVkDmaEvictFn evictFn,
                                               void *userCtx) {
    XeEncVkDmaCacheEntry *e = &c->entries[idx];
    const size_t sub = e->importSize;
    if (evictFn) evictFn(e, userCtx);
    memset(e, 0, sizeof(*e));
    if (c->count > 0u) c->count--;
    c->totalBytes = (c->totalBytes >= sub) ? (c->totalBytes - sub) : 0u;
    if (countAsEviction) c->evictions++;
}

static inline size_t xevenc_vkdma_lru_find_oldest(const XeEncVkDmaLruCache *c) {
    size_t victim = c->capacity;
    uint64_t oldest = UINT64_MAX;
    for (size_t i = 0u; i < c->capacity; i++) {
        if (c->entries[i].inUse && c->entries[i].lastUsed < oldest) {
            oldest = c->entries[i].lastUsed;
            victim = i;
        }
    }
    return victim;
}

static inline XeEncVkDmaCacheEntry *xevenc_vkdma_lru_insert(XeEncVkDmaLruCache *c,
                                                            const XeEncVkDmaCacheKey *key,
                                                            size_t importSize,
                                                            VkBuffer buf,
                                                            VkDeviceMemory mem,
                                                            void *surfRef,
                                                            XeEncVkDmaEvictFn evictFn,
                                                            void *userCtx) {
    if (!c || !key || c->capacity == 0u) return NULL;

    /* P1-2: Evict any existing entry with matching key OR duplicate non-zero IOSurfaceID
     * (e.g. when entry->importSize < plan.importSize) so duplicate surfaceIds are never pinned. */
    size_t dupSlot = c->capacity;
    for (size_t i = 0u; i < c->capacity; i++) {
        if (c->entries[i].inUse &&
            (xevenc_vkdma_key_eq(&c->entries[i].key, key) ||
             (key->surfaceId != 0u && c->entries[i].key.surfaceId == key->surfaceId))) {
            xevenc_vkdma_lru_evict_slot(c, i, false, evictFn, userCtx);
            if (dupSlot == c->capacity) dupSlot = i;
        }
    }

    /* P1-2: Enforce UMA byte budget, always allowing the incoming entry to fit (floor >= 1). */
    if (c->maxBytes > 0u) {
        while (c->count > 0u &&
               (importSize > c->maxBytes || c->totalBytes > c->maxBytes - importSize)) {
            size_t victim = xevenc_vkdma_lru_find_oldest(c);
            if (victim >= c->capacity) break;
            xevenc_vkdma_lru_evict_slot(c, victim, true, evictFn, userCtx);
        }
    }

    size_t slot = dupSlot;
    if (slot == c->capacity) {
        for (size_t i = 0u; i < c->capacity; i++) {
            if (!c->entries[i].inUse) {
                slot = i;
                break;
            }
        }
    }
    if (slot == c->capacity) {
        size_t victim = xevenc_vkdma_lru_find_oldest(c);
        if (victim >= c->capacity) return NULL;
        xevenc_vkdma_lru_evict_slot(c, victim, true, evictFn, userCtx);
        slot = victim;
    }
    XeEncVkDmaCacheEntry *e = &c->entries[slot];
    e->inUse = 1;
    e->key = *key;
    e->importSize = importSize;
    e->lastUsed = ++c->clock;
    e->buf = buf;
    e->mem = mem;
    e->surfRef = surfRef;
    c->count++;
    c->totalBytes += importSize;
    return e;
}

static inline void xevenc_vkdma_lru_clear(XeEncVkDmaLruCache *c,
                                          XeEncVkDmaEvictFn evictFn,
                                          void *userCtx) {
    if (!c) return;
    for (size_t i = 0u; i < c->capacity; i++) {
        if (c->entries[i].inUse) {
            if (evictFn) evictFn(&c->entries[i], userCtx);
            memset(&c->entries[i], 0, sizeof(c->entries[i]));
        }
    }
    c->count = 0u;
    c->totalBytes = 0u;
}

static inline uint32_t xevenc_vkdma_select_coherent_mem_type(const VkPhysicalDeviceMemoryProperties *mp,
                                                             uint32_t bufTypeBits,
                                                             uint32_t hostTypeBits) {
    if (!mp) return UINT32_MAX;
    const uint32_t valid = bufTypeBits & hostTypeBits;
    const uint32_t cnt = (mp->memoryTypeCount <= VK_MAX_MEMORY_TYPES)
                       ? mp->memoryTypeCount : (uint32_t)VK_MAX_MEMORY_TYPES;
    const VkMemoryPropertyFlags preferred =
        VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT |
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
        VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    for (uint32_t i = 0u; i < cnt; i++) {
        if ((valid & (1u << i)) && ((mp->memoryTypes[i].propertyFlags & preferred) == preferred))
            return i;
    }
    for (uint32_t i = 0u; i < cnt; i++) {
        if ((valid & (1u << i)) && (mp->memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
            return i;
    }
    return UINT32_MAX;
}

/* ---- Direct Vulkan DMA Context (FFmpeg-Free, Idempotent Teardown) ---- */

typedef struct XeEncVkDmaDeviceDesc {
    VkPhysicalDevice                 physDev;
    VkDevice                         actDev;
    const VkAllocationCallbacks     *alloc;
    uint32_t                         queueFamily;
    VkQueue                          queue;
    pthread_mutex_t                 *queueMtx;
    VkPhysicalDeviceMemoryProperties memProps;
    size_t                           minHostAlign;
    size_t                           pageSize;

    PFN_vkCreateCommandPool                 pCreateCommandPool;
    PFN_vkDestroyCommandPool                pDestroyCommandPool;
    PFN_vkAllocateCommandBuffers            pAllocateCommandBuffers;
    PFN_vkResetCommandBuffer                pResetCommandBuffer;
    PFN_vkBeginCommandBuffer                pBeginCommandBuffer;
    PFN_vkEndCommandBuffer                  pEndCommandBuffer;
    PFN_vkQueueSubmit2                      pQueueSubmit2;
    PFN_vkCmdPipelineBarrier2               pCmdPipelineBarrier2;
    PFN_vkCmdCopyBufferToImage              pCmdCopyBufferToImage;
    PFN_vkCreateBuffer                      pCreateBuffer;
    PFN_vkDestroyBuffer                     pDestroyBuffer;
    PFN_vkGetBufferMemoryRequirements       pGetBufferMemoryRequirements;
    PFN_vkAllocateMemory                    pAllocateMemory;
    PFN_vkFreeMemory                        pFreeMemory;
    PFN_vkBindBufferMemory                  pBindBufferMemory;
    PFN_vkGetMemoryHostPointerPropertiesEXT pGetMemoryHostPointerPropertiesEXT;
} XeEncVkDmaDeviceDesc;

typedef struct XeEncVkDmaContext {
    pthread_mutex_t mtx;
    int             mtxInited;
    int             state; /* 0=uninit, 1=ready, -1=disabled */

    VkPhysicalDevice             physDev;
    VkDevice                     actDev;
    const VkAllocationCallbacks *alloc;
    uint32_t                     queueFamily;
    VkQueue                      queue;
    pthread_mutex_t             *queueMtx;

    VkCommandPool   cmdPool;
    VkCommandBuffer cmdBuf;

    VkPhysicalDeviceMemoryProperties memProps;
    size_t          minHostAlign;
    size_t          pageSize;

    PFN_vkCreateCommandPool                 pCreateCommandPool;
    PFN_vkDestroyCommandPool                pDestroyCommandPool;
    PFN_vkAllocateCommandBuffers            pAllocateCommandBuffers;
    PFN_vkResetCommandBuffer                pResetCommandBuffer;
    PFN_vkBeginCommandBuffer                pBeginCommandBuffer;
    PFN_vkEndCommandBuffer                  pEndCommandBuffer;
    PFN_vkQueueSubmit2                      pQueueSubmit2;
    PFN_vkCmdPipelineBarrier2               pCmdPipelineBarrier2;
    PFN_vkCmdCopyBufferToImage              pCmdCopyBufferToImage;
    PFN_vkCreateBuffer                      pCreateBuffer;
    PFN_vkDestroyBuffer                     pDestroyBuffer;
    PFN_vkGetBufferMemoryRequirements       pGetBufferMemoryRequirements;
    PFN_vkAllocateMemory                    pAllocateMemory;
    PFN_vkFreeMemory                        pFreeMemory;
    PFN_vkBindBufferMemory                  pBindBufferMemory;
    PFN_vkGetMemoryHostPointerPropertiesEXT pGetMemoryHostPointerPropertiesEXT;

    XeEncVkDmaLruCache cache;
    uint64_t           directDmaFrames;
    VkResult           lastSubmitResult;
} XeEncVkDmaContext;

static inline void xevenc_vkdma_evict_vk(XeEncVkDmaCacheEntry *e, void *userCtx) {
    XeEncVkDmaContext *dma = (XeEncVkDmaContext *)userCtx;
    if (!e) return;
    if (dma && dma->actDev != VK_NULL_HANDLE) {
        if (e->buf != VK_NULL_HANDLE && dma->pDestroyBuffer)
            dma->pDestroyBuffer(dma->actDev, e->buf, dma->alloc);
        if (e->mem != VK_NULL_HANDLE && dma->pFreeMemory)
            dma->pFreeMemory(dma->actDev, e->mem, dma->alloc);
    }
#ifdef XEVENC_VKDMA_ENABLE_RUNTIME
    if (e->surfRef) CFRelease((CFTypeRef)e->surfRef);
#endif
    e->buf = VK_NULL_HANDLE;
    e->mem = VK_NULL_HANDLE;
    e->surfRef = NULL;
}

static inline void xevenc_vkdma_init_context(XeEncVkDmaContext *dma) {
    if (!dma) return;
    memset(dma, 0, sizeof(*dma));
    xevenc_vkdma_lru_init_budget(&dma->cache, XEVENC_VKDMA_LRU_CAP, XEVENC_VKDMA_LRU_MAX_BYTES);
    if (pthread_mutex_init(&dma->mtx, NULL) == 0)
        dma->mtxInited = 1;
}

static inline bool xevenc_vkdma_setup_context(XeEncVkDmaContext *dma,
                                              const XeEncVkDmaDeviceDesc *desc) {
    if (!dma || !desc || !dma->mtxInited) return false;
    pthread_mutex_lock(&dma->mtx);
    if (dma->state == 1) {
        pthread_mutex_unlock(&dma->mtx);
        return true;
    }
    if (desc->actDev == VK_NULL_HANDLE || desc->physDev == VK_NULL_HANDLE ||
        desc->queue == VK_NULL_HANDLE ||
        !desc->pCreateCommandPool || !desc->pDestroyCommandPool ||
        !desc->pAllocateCommandBuffers || !desc->pResetCommandBuffer ||
        !desc->pBeginCommandBuffer || !desc->pEndCommandBuffer ||
        !desc->pQueueSubmit2 || !desc->pCmdPipelineBarrier2 ||
        !desc->pCmdCopyBufferToImage || !desc->pCreateBuffer ||
        !desc->pDestroyBuffer || !desc->pGetBufferMemoryRequirements ||
        !desc->pAllocateMemory || !desc->pFreeMemory ||
        !desc->pBindBufferMemory || !desc->pGetMemoryHostPointerPropertiesEXT ||
        !xevenc_vkdma_is_pow2(desc->minHostAlign) || !xevenc_vkdma_is_pow2(desc->pageSize)) {
        dma->state = -1;
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    VkCommandPoolCreateInfo poolInfo = {
        .sType            = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags            = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
        .queueFamilyIndex = desc->queueFamily,
    };
    VkCommandPool cmdPool = VK_NULL_HANDLE;
    if (desc->pCreateCommandPool(desc->actDev, &poolInfo, desc->alloc, &cmdPool) != VK_SUCCESS) {
        dma->state = -1;
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    VkCommandBufferAllocateInfo cbInfo = {
        .sType              = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool        = cmdPool,
        .level              = VK_COMMAND_BUFFER_LEVEL_PRIMARY,
        .commandBufferCount = 1u,
    };
    VkCommandBuffer cmdBuf = VK_NULL_HANDLE;
    if (desc->pAllocateCommandBuffers(desc->actDev, &cbInfo, &cmdBuf) != VK_SUCCESS) {
        desc->pDestroyCommandPool(desc->actDev, cmdPool, desc->alloc);
        dma->state = -1;
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    dma->physDev                        = desc->physDev;
    dma->actDev                         = desc->actDev;
    dma->alloc                          = desc->alloc;
    dma->queueFamily                    = desc->queueFamily;
    dma->queue                          = desc->queue;
    dma->queueMtx                       = desc->queueMtx;
    dma->cmdPool                        = cmdPool;
    dma->cmdBuf                         = cmdBuf;
    dma->memProps                       = desc->memProps;
    dma->minHostAlign                   = desc->minHostAlign;
    dma->pageSize                       = desc->pageSize;
    dma->pCreateCommandPool             = desc->pCreateCommandPool;
    dma->pDestroyCommandPool            = desc->pDestroyCommandPool;
    dma->pAllocateCommandBuffers        = desc->pAllocateCommandBuffers;
    dma->pResetCommandBuffer            = desc->pResetCommandBuffer;
    dma->pBeginCommandBuffer            = desc->pBeginCommandBuffer;
    dma->pEndCommandBuffer              = desc->pEndCommandBuffer;
    dma->pQueueSubmit2                  = desc->pQueueSubmit2;
    dma->pCmdPipelineBarrier2           = desc->pCmdPipelineBarrier2;
    dma->pCmdCopyBufferToImage          = desc->pCmdCopyBufferToImage;
    dma->pCreateBuffer                  = desc->pCreateBuffer;
    dma->pDestroyBuffer                 = desc->pDestroyBuffer;
    dma->pGetBufferMemoryRequirements   = desc->pGetBufferMemoryRequirements;
    dma->pAllocateMemory                = desc->pAllocateMemory;
    dma->pFreeMemory                    = desc->pFreeMemory;
    dma->pBindBufferMemory              = desc->pBindBufferMemory;
    dma->pGetMemoryHostPointerPropertiesEXT = desc->pGetMemoryHostPointerPropertiesEXT;
    xevenc_vkdma_lru_init_budget(&dma->cache, XEVENC_VKDMA_LRU_CAP, XEVENC_VKDMA_LRU_MAX_BYTES);
    dma->state                          = 1;
    pthread_mutex_unlock(&dma->mtx);
    return true;
}

/* Flush all cached IOSurface userptr imports when encodeQueue is idle (e.g. CompleteFrames). */
static inline void xevenc_vkdma_flush_cache(XeEncVkDmaContext *dma) {
    if (!dma || !dma->mtxInited) return;
    pthread_mutex_lock(&dma->mtx);
    xevenc_vkdma_lru_clear(&dma->cache, xevenc_vkdma_evict_vk, dma);
    pthread_mutex_unlock(&dma->mtx);
}

/* Abandon Vulkan handles without vkDestroy* when GPU is still hung (reaper owns VkDevice). */
static inline void xevenc_vkdma_abandon_context(XeEncVkDmaContext *dma) {
    if (!dma) return;
    if (dma->mtxInited) pthread_mutex_lock(&dma->mtx);
    dma->actDev   = VK_NULL_HANDLE;
    xevenc_vkdma_lru_clear(&dma->cache, xevenc_vkdma_evict_vk, dma);
    dma->cmdPool  = VK_NULL_HANDLE;
    dma->cmdBuf   = VK_NULL_HANDLE;
    dma->queue    = VK_NULL_HANDLE;
    dma->physDev  = VK_NULL_HANDLE;
    dma->queueMtx = NULL;
    dma->state    = 0;
    if (dma->mtxInited) {
        pthread_mutex_unlock(&dma->mtx);
        pthread_mutex_destroy(&dma->mtx);
        dma->mtxInited = 0;
    }
}

/* Idempotent teardown (#1): zeroes all Vulkan handles so double-destroy is a safe no-op. */
static inline void xevenc_vkdma_destroy_context(XeEncVkDmaContext *dma) {
    if (!dma) return;
    if (!dma->mtxInited && dma->actDev == VK_NULL_HANDLE &&
        dma->cmdPool == VK_NULL_HANDLE && dma->cache.count == 0u) {
        return;
    }
    if (dma->mtxInited) pthread_mutex_lock(&dma->mtx);
    xevenc_vkdma_lru_clear(&dma->cache, xevenc_vkdma_evict_vk, dma);
    if (dma->actDev != VK_NULL_HANDLE) {
        if (dma->cmdPool != VK_NULL_HANDLE && dma->pDestroyCommandPool)
            dma->pDestroyCommandPool(dma->actDev, dma->cmdPool, dma->alloc);
    }
    dma->cmdPool  = VK_NULL_HANDLE;
    dma->cmdBuf   = VK_NULL_HANDLE;
    dma->queue    = VK_NULL_HANDLE;
    dma->actDev   = VK_NULL_HANDLE;
    dma->physDev  = VK_NULL_HANDLE;
    dma->queueMtx = NULL;
    dma->state    = 0;
    if (dma->mtxInited) {
        pthread_mutex_unlock(&dma->mtx);
        pthread_mutex_destroy(&dma->mtx);
        dma->mtxInited = 0;
    }
}

#ifdef XEVENC_VKDMA_ENABLE_RUNTIME

static inline XeEncVkDmaCacheEntry *xevenc_vkdma_import_iosurface_locked(XeEncVkDmaContext *dma,
                                                                         IOSurfaceRef surf,
                                                                         const XeEncVkDmaCacheKey *key,
                                                                         size_t importSize) {
    VkMemoryHostPointerPropertiesEXT hostProps = {
        .sType = VK_STRUCTURE_TYPE_MEMORY_HOST_POINTER_PROPERTIES_EXT,
    };
    if (dma->pGetMemoryHostPointerPropertiesEXT(
            dma->actDev,
            VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT,
            (void *)key->baseAddr,
            &hostProps) != VK_SUCCESS || hostProps.memoryTypeBits == 0u)
        return NULL;

    VkExternalMemoryBufferCreateInfo extBufInfo = {
        .sType       = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT,
    };
    VkBufferCreateInfo bufInfo = {
        .sType       = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .pNext       = &extBufInfo,
        .size        = (VkDeviceSize)importSize,
        .usage       = VK_BUFFER_USAGE_TRANSFER_SRC_BIT,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE,
    };
    VkBuffer buf = VK_NULL_HANDLE;
    if (dma->pCreateBuffer(dma->actDev, &bufInfo, dma->alloc, &buf) != VK_SUCCESS)
        return NULL;

    VkMemoryRequirements memReq;
    dma->pGetBufferMemoryRequirements(dma->actDev, buf, &memReq);
    if (memReq.size > (VkDeviceSize)importSize) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        return NULL;
    }

    uint32_t memTypeIdx = xevenc_vkdma_select_coherent_mem_type(&dma->memProps,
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

    void *retainedSurf = (void *)CFRetain(surf);
    XeEncVkDmaCacheEntry *entry = xevenc_vkdma_lru_insert(&dma->cache, key, importSize,
                                                          buf, mem, retainedSurf,
                                                          xevenc_vkdma_evict_vk, dma);
    if (!entry) {
        dma->pDestroyBuffer(dma->actDev, buf, dma->alloc);
        dma->pFreeMemory(dma->actDev, mem, dma->alloc);
        CFRelease((CFTypeRef)retainedSurf);
        return NULL;
    }
    return entry;
}

/*
 * Direct GPU DMA upload from locked IOSurface-backed CVPixelBuffer (NV12 / P010)
 * into a persistent Tile4 VK_IMAGE_TILING_OPTIMAL encode source image, signaling
 * timelineSem = sigVal on transfer completion (zero CPU Fence #1!).
 *
 * Caller MUST hold CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly)
 * until the downstream encode fence (or timelineSem >= sigVal) completes.
 */
static inline bool xevenc_vkdma_submit_upload(XeEncVkDmaContext *dma,
                                              CVPixelBufferRef pb,
                                              XeEncVkDmaPixelFormat dmaFmt,
                                              int width,
                                              int height,
                                              int imgWidth,
                                              int imgHeight,
                                              VkImage dstImg,
                                              VkImageLayout oldLayout,
                                              VkSemaphore timelineSem,
                                              uint64_t waitVal,
                                              uint64_t sigVal) {
    if (!dma || !dma->mtxInited || !pb || dstImg == VK_NULL_HANDLE || timelineSem == VK_NULL_HANDLE)
        return false;

    IOSurfaceRef surf = CVPixelBufferGetIOSurface(pb);
    if (!surf) return false;

    void *surfBase = IOSurfaceGetBaseAddress(surf);
    size_t surfAllocSize = IOSurfaceGetAllocSize(surf);
    void *srcY = CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    void *srcUV = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    if (!surfBase || surfAllocSize == 0u || !srcY || !srcUV)
        return false;

    pthread_mutex_lock(&dma->mtx);
    if (dma->state != 1) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    const size_t wantBudget = xevenc_vkdma_lru_budget_for_fmt(dmaFmt);
    if (dma->cache.maxBytes < wantBudget)
        dma->cache.maxBytes = wantBudget;

    XeEncVkDmaPlaneLayout layout = {
        .width         = width,
        .height        = height,
        .codedWidth    = imgWidth,
        .codedHeight   = imgHeight,
        .fmt           = dmaFmt,
        .surfBase      = (uintptr_t)surfBase,
        .surfAllocSize = surfAllocSize,
        .planeYAddr    = (uintptr_t)srcY,
        .strideY       = strideY,
        .planeUVAddr   = (uintptr_t)srcUV,
        .strideUV      = strideUV,
        .minHostAlign  = dma->minHostAlign,
        .pageSize      = dma->pageSize,
    };
    XeEncVkDmaUploadPlan plan;
    if (!xevenc_vkdma_build_upload_plan(&layout, &plan)) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    XeEncVkDmaCacheKey key = {
        .surfaceId = (uint32_t)IOSurfaceGetID(surf),
        .baseAddr  = (uintptr_t)surfBase,
        .allocSize = surfAllocSize,
    };
    XeEncVkDmaCacheEntry *entry = xevenc_vkdma_lru_lookup(&dma->cache, &key);
    if (entry && entry->importSize < plan.importSize)
        entry = NULL;
    if (!entry) {
        entry = xevenc_vkdma_import_iosurface_locked(dma, surf, &key, plan.importSize);
        if (!entry) {
            pthread_mutex_unlock(&dma->mtx);
            return false;
        }
    }

    if (dma->pResetCommandBuffer(dma->cmdBuf, 0u) != VK_SUCCESS) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    VkCommandBufferBeginInfo beginInfo = {
        .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
    };
    if (dma->pBeginCommandBuffer(dma->cmdBuf, &beginInfo) != VK_SUCCESS) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    VkMemoryBarrier2 hostBar = {
        .sType         = VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
        .srcStageMask  = VK_PIPELINE_STAGE_2_HOST_BIT,
        .srcAccessMask = VK_ACCESS_2_HOST_WRITE_BIT,
        .dstStageMask  = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
        .dstAccessMask = VK_ACCESS_2_TRANSFER_READ_BIT,
    };
    VkImageMemoryBarrier2 preBar = {
        .sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask        = (oldLayout == VK_IMAGE_LAYOUT_UNDEFINED)
                                   ? VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT
                                   : VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask       = 0u,
        .dstStageMask        = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
        .dstAccessMask       = VK_ACCESS_2_TRANSFER_WRITE_BIT,
        .oldLayout           = oldLayout,
        .newLayout           = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .image               = dstImg,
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
        .memoryBarrierCount      = 1u,
        .pMemoryBarriers         = &hostBar,
        .imageMemoryBarrierCount = 1u,
        .pImageMemoryBarriers    = &preBar,
    };
    dma->pCmdPipelineBarrier2(dma->cmdBuf, &preDep);

    dma->pCmdCopyBufferToImage(dma->cmdBuf,
                               entry->buf,
                               dstImg,
                               VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                               2u,
                               plan.regions);

    if (dma->pEndCommandBuffer(dma->cmdBuf) != VK_SUCCESS) {
        pthread_mutex_unlock(&dma->mtx);
        return false;
    }

    VkSemaphoreSubmitInfo waitSem = {
        .sType     = VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
        .semaphore = timelineSem,
        .value     = waitVal,
        .stageMask = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
    };
    VkSemaphoreSubmitInfo sigSem = {
        .sType     = VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
        .semaphore = timelineSem,
        .value     = sigVal,
        .stageMask = VK_PIPELINE_STAGE_2_TRANSFER_BIT,
    };
    VkCommandBufferSubmitInfo cmdSubmit = {
        .sType         = VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO,
        .commandBuffer = dma->cmdBuf,
    };
    VkSubmitInfo2 submitInfo = {
        .sType                    = VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
        .waitSemaphoreInfoCount   = (waitVal > 0u) ? 1u : 0u,
        .pWaitSemaphoreInfos      = (waitVal > 0u) ? &waitSem : NULL,
        .commandBufferInfoCount   = 1u,
        .pCommandBufferInfos      = &cmdSubmit,
        .signalSemaphoreInfoCount = 1u,
        .pSignalSemaphoreInfos    = &sigSem,
    };

    if (dma->queueMtx) pthread_mutex_lock(dma->queueMtx);
    VkResult subRes = dma->pQueueSubmit2(dma->queue, 1u, &submitInfo, VK_NULL_HANDLE);
    if (dma->queueMtx) pthread_mutex_unlock(dma->queueMtx);

    dma->lastSubmitResult = subRes;
    if (subRes == VK_SUCCESS) {
        dma->directDmaFrames++;
    } else if (subRes == VK_ERROR_DEVICE_LOST) {
        dma->state = -1;
    }
    pthread_mutex_unlock(&dma->mtx);
    return (subRes == VK_SUCCESS);
}

/* Submits an empty command buffer. The caller waits for sigVal before the next upload reuses it. */
static inline bool xevenc_vkdma_submit_nothing(XeEncVkDmaContext *dma, VkSemaphore timelineSem, uint64_t sigVal) {
    const VkCommandBufferBeginInfo beginInfo = {
        .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
    };
    const VkCommandBufferSubmitInfo cmd = {
        .sType         = VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO,
        .commandBuffer = dma->cmdBuf,
    };
    const VkSemaphoreSubmitInfo signal = {
        .sType     = VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
        .semaphore = timelineSem,
        .value     = sigVal,
        .stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
    };
    const VkSubmitInfo2 submit = {
        .sType                    = VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
        .commandBufferInfoCount   = 1u,
        .pCommandBufferInfos      = &cmd,
        .signalSemaphoreInfoCount = 1u,
        .pSignalSemaphoreInfos    = &signal,
    };
    pthread_mutex_lock(&dma->mtx);
    dma->lastSubmitResult = VK_SUCCESS;
    bool ok = dma->state == 1 &&
              dma->pResetCommandBuffer(dma->cmdBuf, 0u) == VK_SUCCESS &&
              dma->pBeginCommandBuffer(dma->cmdBuf, &beginInfo) == VK_SUCCESS &&
              dma->pEndCommandBuffer(dma->cmdBuf) == VK_SUCCESS;
    if (ok) {
        if (dma->queueMtx) pthread_mutex_lock(dma->queueMtx);
        VkResult subRes = dma->pQueueSubmit2(dma->queue, 1u, &submit, VK_NULL_HANDLE);
        if (dma->queueMtx) pthread_mutex_unlock(dma->queueMtx);
        dma->lastSubmitResult = subRes;
        if (subRes == VK_ERROR_DEVICE_LOST) dma->state = -1;
        ok = (subRes == VK_SUCCESS);
    }
    pthread_mutex_unlock(&dma->mtx);
    return ok;
}

#endif /* XEVENC_VKDMA_ENABLE_RUNTIME */

#endif /* XEVENC_VKDMA_H */

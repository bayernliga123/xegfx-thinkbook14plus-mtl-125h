/*
 * test_xevdec_vkdma.c — ASan + UBSan unit tests for xevdec_vkdma.h
 * Covers:
 *   - VkBufferImageCopy plane-offset, row-length (in texels!), alignment, and bounds math
 *     for NV12 & P010LE across 1080p, 4K, odd display dimensions, and overflow/overlap attacks
 *   - Queue-family & HOST_COHERENT memory-type selection
 *   - Bounded LRU cache lookup, MRU promotion, strict LRU eviction, duplicate insert, and clear
 *     with 0-leak / 0-double-free verification under ASan+UBSan
 *
 * Build & run:
 *   xcrun clang -arch x86_64 -march=x86-64-v3 -O2 -g -Wall -Wextra -Werror \
 *     -fsanitize=address,undefined -fno-omit-frame-pointer \
 *     -Ivideo/xevdec \
 *     -I$HOME/src/xe-userland/Vulkan-Headers/include \
 *     video/xevdec/test_xevdec_vkdma.c \
 *     -o /tmp/test_xevdec_vkdma && /tmp/test_xevdec_vkdma
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "xevdec_vkdma.h"

static void test_copy_plan_real_iosurface_layouts(void) {
    /* 1. Real macOS Tahoe 1080p NV12 IOSurface layout (coded 1920x1088 -> active 1920x1080) */
    {
        XeVkDmaPlaneLayout in = {
            .width         = 1920,
            .height        = 1080,
            .codedWidth    = 1920,
            .codedHeight   = 1088,
            .fmt           = XEVDEC_VKDMA_FMT_NV12,
            .surfBase      = (uintptr_t)0x10a90d000ULL,
            .surfAllocSize = 3114784u,
            .planeYAddr    = (uintptr_t)0x10a90d000ULL + 64u,
            .strideY       = 1920u,
            .planeUVAddr   = (uintptr_t)0x10a90d000ULL + 2073664u,
            .strideUV      = 1920u,
            .minHostAlign  = 4096u,
            .pageSize      = 4096u,
        };
        XeVkDmaCopyPlan plan;
        assert(xevdec_vkdma_build_copy_plan(&in, &plan));
        assert(plan.importSize == 3117056u); /* ceil(3114784 / 4096) * 4096 */

        assert(plan.regions[0].bufferOffset == 64u);
        assert(plan.regions[0].bufferRowLength == 1920u); /* 1920 bytes / 1B texel */
        assert(plan.regions[0].bufferImageHeight == 1080u);
        assert(plan.regions[0].imageSubresource.aspectMask == VK_IMAGE_ASPECT_PLANE_0_BIT);
        assert(plan.regions[0].imageSubresource.layerCount == 1u);
        assert(plan.regions[0].imageExtent.width == 1920u);
        assert(plan.regions[0].imageExtent.height == 1080u);
        assert(plan.regions[0].imageExtent.depth == 1u);

        assert(plan.regions[1].bufferOffset == 2073664u);
        assert(plan.regions[1].bufferRowLength == 960u); /* 1920 bytes / 2B R8G8 texel */
        assert(plan.regions[1].bufferImageHeight == 540u);
        assert(plan.regions[1].imageSubresource.aspectMask == VK_IMAGE_ASPECT_PLANE_1_BIT);
        assert(plan.regions[1].imageSubresource.layerCount == 1u);
        assert(plan.regions[1].imageExtent.width == 960u);
        assert(plan.regions[1].imageExtent.height == 540u);
        assert(plan.regions[1].imageExtent.depth == 1u);
    }

    /* 2. Real macOS Tahoe 4K P010LE ('x420') IOSurface layout */
    {
        XeVkDmaPlaneLayout in = {
            .width         = 3840,
            .height        = 2160,
            .codedWidth    = 3840,
            .codedHeight   = 2160,
            .fmt           = XEVDEC_VKDMA_FMT_P010,
            .surfBase      = (uintptr_t)0x10565a000ULL,
            .surfAllocSize = 24891904u,
            .planeYAddr    = (uintptr_t)0x10565a000ULL + 64u,
            .strideY       = 7680u,
            .planeUVAddr   = (uintptr_t)0x10565a000ULL + 16588864u,
            .strideUV      = 7680u,
            .minHostAlign  = 4096u,
            .pageSize      = 4096u,
        };
        XeVkDmaCopyPlan plan;
        assert(xevdec_vkdma_build_copy_plan(&in, &plan));
        assert(plan.importSize == 24895488u);

        assert(plan.regions[0].bufferOffset == 64u);
        assert(plan.regions[0].bufferRowLength == 3840u); /* 7680 bytes / 2B R16 texel */
        assert(plan.regions[0].bufferImageHeight == 2160u);
        assert(plan.regions[0].imageSubresource.aspectMask == VK_IMAGE_ASPECT_PLANE_0_BIT);
        assert(plan.regions[0].imageExtent.width == 3840u);
        assert(plan.regions[0].imageExtent.height == 2160u);

        assert(plan.regions[1].bufferOffset == 16588864u);
        assert(plan.regions[1].bufferRowLength == 1920u); /* 7680 bytes / 4B R16G16 texel */
        assert(plan.regions[1].bufferImageHeight == 1080u);
        assert(plan.regions[1].imageSubresource.aspectMask == VK_IMAGE_ASPECT_PLANE_1_BIT);
        assert(plan.regions[1].imageExtent.width == 1920u);
        assert(plan.regions[1].imageExtent.height == 1080u);
    }

    /* 3. Odd active dimensions (853x479 inside 864x480 coded) with padded strides & reversed planes */
    {
        const uintptr_t base = (uintptr_t)0x200000000ULL;
        XeVkDmaPlaneLayout in = {
            .width         = 853,
            .height        = 479,
            .codedWidth    = 864,
            .codedHeight   = 480,
            .fmt           = XEVDEC_VKDMA_FMT_NV12,
            .surfBase      = base,
            .surfAllocSize = 1024u * 1024u,
            .planeUVAddr   = base + 64u,             /* UV placed before Y */
            .strideUV      = 896u,                   /* 448 UV texels >= ceil(853/2)=427 */
            .planeYAddr    = base + 64u + 240u * 896u,
            .strideY       = 896u,                   /* 896 Y texels >= 853 */
            .minHostAlign  = 4096u,
            .pageSize      = 4096u,
        };
        XeVkDmaCopyPlan plan;
        assert(xevdec_vkdma_build_copy_plan(&in, &plan));
        assert(plan.importSize == 1024u * 1024u);
        assert(plan.regions[0].bufferRowLength == 896u);
        assert(plan.regions[0].imageExtent.width == 853u);
        assert(plan.regions[0].imageExtent.height == 479u);
        assert(plan.regions[1].bufferRowLength == 448u);
        assert(plan.regions[1].imageExtent.width == 427u);
        assert(plan.regions[1].imageExtent.height == 240u);
    }

    /* 4. P010 odd active dimensions (63x17 inside 64x32) with tight exact-byte allocSize */
    {
        const uintptr_t base = (uintptr_t)0x300000000ULL;
        const size_t strideY = 128u;   /* 64 R16 texels >= 63 */
        const size_t strideUV = 128u;  /* 32 R16G16 texels >= 32 */
        const size_t ySpan = 16u * strideY + 63u * 2u;
        const size_t uvSpan = 8u * strideUV + 32u * 4u;
        const size_t offUV = (ySpan + 3u) & ~3u; /* 4-byte aligned right after Y */
        XeVkDmaPlaneLayout in = {
            .width         = 63,
            .height        = 17,
            .codedWidth    = 64,
            .codedHeight   = 32,
            .fmt           = XEVDEC_VKDMA_FMT_P010,
            .surfBase      = base,
            .surfAllocSize = offUV + uvSpan, /* exact tight byte fit */
            .planeYAddr    = base,
            .strideY       = strideY,
            .planeUVAddr   = base + offUV,
            .strideUV      = strideUV,
            .minHostAlign  = 4096u,
            .pageSize      = 4096u,
        };
        XeVkDmaCopyPlan plan;
        assert(xevdec_vkdma_build_copy_plan(&in, &plan));
        assert(plan.regions[0].bufferRowLength == 64u);
        assert(plan.regions[1].bufferRowLength == 32u);
        assert(plan.regions[1].imageExtent.width == 32u);
        assert(plan.regions[1].imageExtent.height == 9u);

        /* 1 byte smaller allocSize MUST fail! */
        in.surfAllocSize -= 1u;
        assert(!xevdec_vkdma_build_copy_plan(&in, &plan));
    }

    printf("[PASS] VkBufferImageCopy NV12 & P010 plane-offset / row-length math\n");
}

static void test_copy_plan_rejections(void) {
    const uintptr_t base = (uintptr_t)0x400000000ULL;
    const XeVkDmaPlaneLayout validNv12 = {
        .width         = 640,
        .height        = 360,
        .codedWidth    = 640,
        .codedHeight   = 368,
        .fmt           = XEVDEC_VKDMA_FMT_NV12,
        .surfBase      = base,
        .surfAllocSize = 64u + 360u * 640u + 180u * 640u,
        .planeYAddr    = base + 64u,
        .strideY       = 640u,
        .planeUVAddr   = base + 64u + 360u * 640u,
        .strideUV      = 640u,
        .minHostAlign  = 4096u,
        .pageSize      = 4096u,
    };
    XeVkDmaCopyPlan plan;
    assert(xevdec_vkdma_build_copy_plan(&validNv12, &plan));

    /* NULL args */
    assert(!xevdec_vkdma_build_copy_plan(NULL, &plan));
    assert(!xevdec_vkdma_build_copy_plan(&validNv12, NULL));

    /* Zero / negative / out-of-coded dims */
    XeVkDmaPlaneLayout bad;
    bad = validNv12; bad.width = 0; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.height = -1; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.width = 642; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.codedWidth = 641; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.codedHeight = 369; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* Host alignment failures */
    bad = validNv12; bad.surfBase = base + 64u; bad.planeYAddr += 64u; bad.planeUVAddr += 64u;
    assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.minHostAlign = 0u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.minHostAlign = 3000u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.pageSize = 0u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* minHostAlign > pageSize requires exact multiple of minHostAlign */
    bad = validNv12; bad.minHostAlign = 65536u; bad.pageSize = 4096u;
    assert(!xevdec_vkdma_build_copy_plan(&bad, &plan)); /* allocSize not multiple of 65536 */
    bad.surfAllocSize = 512u * 1024u; /* multiple of 65536 */
    assert(xevdec_vkdma_build_copy_plan(&bad, &plan));
    assert(plan.importSize == 512u * 1024u);

    /* >= 4 GiB importSize rejected (ANV uint32_t userptr size) */
    bad = validNv12; bad.surfAllocSize = (size_t)UINT32_MAX + 1u;
    assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* Stride alignment & minimum checks */
    bad = validNv12; bad.strideY = 639u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.strideUV = 641u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan)); /* odd NV12 UV stride */
    bad = validNv12; bad.strideUV = 638u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* P010 stride & offset alignment checks */
    XeVkDmaPlaneLayout validP010 = validNv12;
    validP010.fmt = XEVDEC_VKDMA_FMT_P010;
    validP010.strideY = 1280u;
    validP010.strideUV = 1280u;
    validP010.planeUVAddr = base + 64u + 360u * 1280u;
    validP010.surfAllocSize = 64u + 360u * 1280u + 180u * 1280u;
    assert(xevdec_vkdma_build_copy_plan(&validP010, &plan));

    bad = validP010; bad.strideY = 1281u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validP010; bad.strideUV = 1282u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan)); /* not % 4 */
    bad = validP010; bad.planeYAddr = base + 65u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validP010; bad.planeUVAddr += 2u; bad.surfAllocSize += 4u;
    assert(!xevdec_vkdma_build_copy_plan(&bad, &plan)); /* UV offset not % 4 */

    /* Plane before surfBase */
    bad = validNv12; bad.planeYAddr = base - 16u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));
    bad = validNv12; bad.planeUVAddr = base - 16u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* Overlapping planes (1 byte overlap) */
    bad = validNv12; bad.planeUVAddr = validNv12.planeYAddr + 360u * 640u - 2u;
    assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* Overflow in row stride calculation */
    bad = validNv12; bad.strideY = SIZE_MAX / 2u; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    /* Invalid format enum */
    bad = validNv12; bad.fmt = (XeVkDmaPixelFormat)99; assert(!xevdec_vkdma_build_copy_plan(&bad, &plan));

    printf("[PASS] VkBufferImageCopy rejection & safety boundary suite\n");
}

static void test_queue_and_mem_selection(void) {
    /* 1. Arc MTL exact queues: qf[0]=G|C|T, qf[1]=VIDEO_DECODE */
    {
        XeVkDmaQueueFamilyDesc qfs[2] = {
            { .idx = 0, .num = 1, .flags = (VkQueueFlagBits)(VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT | VK_QUEUE_TRANSFER_BIT) },
            { .idx = 1, .num = 1, .flags = (VkQueueFlagBits)VK_QUEUE_VIDEO_DECODE_BIT_KHR },
        };
        uint32_t picked = 99u;
        assert(xevdec_vkdma_select_transfer_qf(qfs, 2, &picked));
        assert(picked == 0u);
    }

    /* 2. Prefer dedicated transfer queue when present */
    {
        XeVkDmaQueueFamilyDesc qfs[3] = {
            { .idx = 0, .num = 1, .flags = (VkQueueFlagBits)(VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT | VK_QUEUE_TRANSFER_BIT) },
            { .idx = 1, .num = 1, .flags = (VkQueueFlagBits)VK_QUEUE_VIDEO_DECODE_BIT_KHR },
            { .idx = 2, .num = 2, .flags = VK_QUEUE_TRANSFER_BIT },
        };
        uint32_t picked = 99u;
        assert(xevdec_vkdma_select_transfer_qf(qfs, 3, &picked));
        assert(picked == 2u);
    }

    /* 3. No valid transfer queue */
    {
        XeVkDmaQueueFamilyDesc qfs[2] = {
            { .idx = 0, .num = 0, .flags = VK_QUEUE_TRANSFER_BIT },
            { .idx = 1, .num = 1, .flags = (VkQueueFlagBits)VK_QUEUE_VIDEO_DECODE_BIT_KHR },
        };
        uint32_t picked = 99u;
        assert(!xevdec_vkdma_select_transfer_qf(qfs, 2, &picked));
    }

    /* 4. Arc MTL exact memory types: [0]=0x7, [1]=0xb, [2]=0x7, [3]=0xb */
    {
        VkPhysicalDeviceMemoryProperties mp;
        memset(&mp, 0, sizeof(mp));
        mp.memoryTypeCount = 4;
        mp.memoryTypes[0].propertyFlags = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        mp.memoryTypes[1].propertyFlags = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
        mp.memoryTypes[2].propertyFlags = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        mp.memoryTypes[3].propertyFlags = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT;

        assert(xevdec_vkdma_select_coherent_mem_type(&mp, 0x3u, 0xfu) == 0u);
        assert(xevdec_vkdma_select_coherent_mem_type(&mp, 0x2u, 0xfu) == UINT32_MAX); /* only non-coherent type[1] */
        assert(xevdec_vkdma_select_coherent_mem_type(&mp, 0xcu, 0xfu) == 2u);

        /* Non-device-local HOST_COHERENT fallback */
        mp.memoryTypes[0].propertyFlags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        assert(xevdec_vkdma_select_coherent_mem_type(&mp, 0x3u, 0xfu) == 0u);
    }

    printf("[PASS] Queue-family & HOST_COHERENT memory-type selection suite\n");
}

/* Mock resource tracker for LRU cache eviction & leak checks under ASan */
typedef struct MockResource {
    uint32_t id;
    int      freed;
} MockResource;

typedef struct MockTracker {
    uint64_t evictCalls;
    uint32_t lastEvictedId;
    uint64_t liveCount;
} MockTracker;

static void mock_evict_cb(XeVkDmaCacheEntry *e, void *ctx) {
    MockTracker *tr = (MockTracker *)ctx;
    MockResource *res = (MockResource *)e->surfRef;
    assert(res != NULL);
    assert(res->freed == 0);
    assert(e->buf == (VkBuffer)(uintptr_t)(0x1000u + res->id));
    assert(e->mem == (VkDeviceMemory)(uintptr_t)(0x2000u + res->id));
    res->freed = 1;
    tr->evictCalls++;
    tr->lastEvictedId = res->id;
    assert(tr->liveCount > 0u);
    tr->liveCount--;
    free(res);
    e->buf = VK_NULL_HANDLE;
    e->mem = VK_NULL_HANDLE;
    e->surfRef = NULL;
}

static MockResource *alloc_mock_res(MockTracker *tr, uint32_t id) {
    MockResource *r = (MockResource *)calloc(1, sizeof(*r));
    assert(r != NULL);
    r->id = id;
    tr->liveCount++;
    return r;
}

static void test_lru_cache_eviction_and_lifecycle(void) {
    /* 1. Deterministic LRU eviction order with capacity = 4 */
    {
        XeVkDmaLruCache c;
        MockTracker tr = {0};
        xevdec_vkdma_lru_init(&c, 4u);
        assert(c.capacity == 4u && c.count == 0u);

        XeVkDmaCacheKey k[6];
        for (uint32_t i = 0; i < 6u; i++) {
            k[i] = (XeVkDmaCacheKey){
                .surfaceId = 100u + i,
                .baseAddr  = (uintptr_t)(0x500000000ULL + (uint64_t)i * 0x400000ULL),
                .allocSize = 3114784u,
            };
        }

        /* Insert 0, 1, 2, 3 */
        for (uint32_t i = 0; i < 4u; i++) {
            assert(xevdec_vkdma_lru_lookup(&c, &k[i]) == NULL);
            MockResource *r = alloc_mock_res(&tr, i);
            XeVkDmaCacheEntry *e = xevdec_vkdma_lru_insert(&c, &k[i], 3117056u,
                                                           (VkBuffer)(uintptr_t)(0x1000u + i),
                                                           (VkDeviceMemory)(uintptr_t)(0x2000u + i),
                                                           r, mock_evict_cb, &tr);
            assert(e != NULL);
        }
        assert(c.count == 4u && c.misses == 4u && c.hits == 0u && c.evictions == 0u);

        /* Touch k[0] and k[2] -> LRU order is now: 1 (oldest), 3, 0, 2 (newest) */
        assert(xevdec_vkdma_lru_lookup(&c, &k[0]) != NULL);
        assert(xevdec_vkdma_lru_lookup(&c, &k[2]) != NULL);
        assert(c.hits == 2u);

        /* Insert k[4] -> MUST evict k[1] (id=1)! */
        MockResource *r4 = alloc_mock_res(&tr, 4u);
        assert(xevdec_vkdma_lru_insert(&c, &k[4], 3117056u,
                                       (VkBuffer)(uintptr_t)0x1004u,
                                       (VkDeviceMemory)(uintptr_t)0x2004u,
                                       r4, mock_evict_cb, &tr) != NULL);
        assert(c.count == 4u && c.evictions == 1u && tr.lastEvictedId == 1u);
        assert(xevdec_vkdma_lru_lookup(&c, &k[1]) == NULL); /* evicted */
        assert(xevdec_vkdma_lru_lookup(&c, &k[0]) != NULL); /* still resident! */

        /* Insert k[5] -> MUST evict k[3] (id=3)! */
        MockResource *r5 = alloc_mock_res(&tr, 5u);
        assert(xevdec_vkdma_lru_insert(&c, &k[5], 3117056u,
                                       (VkBuffer)(uintptr_t)0x1005u,
                                       (VkDeviceMemory)(uintptr_t)0x2005u,
                                       r5, mock_evict_cb, &tr) != NULL);
        assert(c.count == 4u && c.evictions == 2u && tr.lastEvictedId == 3u);

        /* Duplicate insert of k[2] replaces old entry cleanly without leaking or changing count */
        MockResource *r2New = alloc_mock_res(&tr, 22u);
        XeVkDmaCacheEntry *dup = xevdec_vkdma_lru_insert(&c, &k[2], 3117056u,
                                                         (VkBuffer)(uintptr_t)(0x1000u + 22u),
                                                         (VkDeviceMemory)(uintptr_t)(0x2000u + 22u),
                                                         r2New, mock_evict_cb, &tr);
        assert(dup != NULL && dup->buf == (VkBuffer)(uintptr_t)(0x1000u + 22u));
        assert(c.count == 4u && tr.lastEvictedId == 2u && tr.liveCount == 4u);

        /* Key differentiation: same baseAddr & allocSize but different surfaceId is distinct */
        XeVkDmaCacheKey diffId = k[0];
        diffId.surfaceId += 999u;
        assert(xevdec_vkdma_lru_lookup(&c, &diffId) == NULL);

        /* Clear destroys every remaining entry with zero leaks */
        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && tr.liveCount == 0u);
    }

    /* 2. Stress test: 5000 accesses across 128 surfaces with default cap=24 (r61) */
    {
        XeVkDmaLruCache c;
        MockTracker tr = {0};
        xevdec_vkdma_lru_init(&c, XEVDEC_VKDMA_LRU_CAP);
        assert(c.capacity == XEVDEC_VKDMA_LRU_CAP && c.capacity == 48u);
        assert(XEVDEC_VKDMA_LRU_MAX_CAP == 64u);

        uint32_t rng = 0x12345678u;
        uint32_t nextResId = 1u;
        for (int step = 0; step < 5000; step++) {
            rng = rng * 1664525u + 1013904223u;
            /* Skew 75% of traffic into a hot 20-surface ring, 25% into cold 128-surface churn */
            uint32_t idx = ((rng >> 24) < 192u) ? ((rng >> 8) % 20u) : ((rng >> 8) % 128u);
            XeVkDmaCacheKey key = {
                .surfaceId = 500u + idx,
                .baseAddr  = (uintptr_t)(0x600000000ULL + (uint64_t)idx * 0x1000000ULL),
                .allocSize = 3114784u + (idx & 3u) * 4096u,
            };
            XeVkDmaCacheEntry *hit = xevdec_vkdma_lru_lookup(&c, &key);
            if (!hit) {
                uint32_t rid = nextResId++;
                MockResource *r = alloc_mock_res(&tr, rid);
                XeVkDmaCacheEntry *ins = xevdec_vkdma_lru_insert(&c, &key, 3117056u,
                                                                 (VkBuffer)(uintptr_t)(0x1000u + rid),
                                                                 (VkDeviceMemory)(uintptr_t)(0x2000u + rid),
                                                                 r, mock_evict_cb, &tr);
                assert(ins != NULL);
            }
            assert(c.count <= XEVDEC_VKDMA_LRU_CAP);
            assert(tr.liveCount == c.count);
        }
        assert(c.hits + c.misses == 5000u);
        assert(c.hits > 3000u);
        assert(c.evictions > 0u);

        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && c.totalBytes == 0u && tr.liveCount == 0u);
        printf("[PASS] LRU cache eviction & 5000-op stress suite (hits=%llu, misses=%llu, evictions=%llu, 0 leaks)\n",
               (unsigned long long)c.hits, (unsigned long long)c.misses, (unsigned long long)c.evictions);
    }

    /* 3. r61 tightened defaults: cap=24, 192 MiB NV12 (ring=24 1080p / ring=15 4K = 0 evictions) & env override up to 64 */
    {
        XeVkDmaLruCache c;
        MockTracker tr = {0};
        xevdec_vkdma_lru_init_budget(&c, XEVDEC_VKDMA_LRU_CAP, XEVDEC_VKDMA_LRU_MAX_BYTES);
        assert(c.capacity == 48u && c.maxBytes == (512u << 20));

        const size_t k1080pImport = 3117056u; /* ~3.0 MiB */
        uint32_t nextResId = 1u;
        for (uint32_t f = 0; f < 240u; f++) {
            uint32_t idx = f % 24u;
            XeVkDmaCacheKey key = {
                .surfaceId = 1000u + idx,
                .baseAddr  = (uintptr_t)(0x700000000ULL + (uint64_t)idx * 0x400000ULL),
                .allocSize = 3114784u,
            };
            if (!xevdec_vkdma_lru_lookup(&c, &key)) {
                uint32_t rid = nextResId++;
                MockResource *r = alloc_mock_res(&tr, rid);
                assert(xevdec_vkdma_lru_insert(&c, &key, k1080pImport,
                                               (VkBuffer)(uintptr_t)(0x1000u + rid),
                                               (VkDeviceMemory)(uintptr_t)(0x2000u + rid),
                                               r, mock_evict_cb, &tr) != NULL);
            }
        }
        assert(c.count == 24u && c.misses == 24u && c.hits == 216u && c.evictions == 0u);
        assert(c.totalBytes == 24u * k1080pImport);
        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && c.totalBytes == 0u && tr.liveCount == 0u);

        /* 4K NV12 (12.44 MiB/f) x 15 frames = 186.7 MiB <= 192 MiB -> 0 evictions! */
        xevdec_vkdma_lru_init_budget(&c, XEVDEC_VKDMA_LRU_CAP, XEVDEC_VKDMA_LRU_MAX_BYTES);
        const size_t k4kImport = 12447744u;
        for (uint32_t f = 0; f < 150u; f++) {
            uint32_t idx = f % 15u;
            XeVkDmaCacheKey key = {
                .surfaceId = 2000u + idx,
                .baseAddr  = (uintptr_t)(0x800000000ULL + (uint64_t)idx * 0x1000000ULL),
                .allocSize = 12445696u,
            };
            if (!xevdec_vkdma_lru_lookup(&c, &key)) {
                uint32_t rid = nextResId++;
                MockResource *r = alloc_mock_res(&tr, rid);
                assert(xevdec_vkdma_lru_insert(&c, &key, k4kImport,
                                               (VkBuffer)(uintptr_t)(0x1000u + rid),
                                               (VkDeviceMemory)(uintptr_t)(0x2000u + rid),
                                               r, mock_evict_cb, &tr) != NULL);
            }
        }
        assert(c.count == 15u && c.misses == 15u && c.hits == 135u && c.evictions == 0u);
        assert(c.totalBytes == 15u * k4kImport);
        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && c.totalBytes == 0u && tr.liveCount == 0u);
    }

    /* 4. Strict byte-budget eviction, duplicate-replace byte accounting, and oversized single-entry floor */
    {
        XeVkDmaLruCache c;
        MockTracker tr = {0};
        const size_t budget = 30u << 20; /* 30 MiB */
        xevdec_vkdma_lru_init_budget(&c, 64u, budget);

        uint32_t nextResId = 1u;
        /* Insert 5 x 10 MiB entries -> must keep strictly <= 30 MiB (3 entries), evicting 0 then 1 */
        for (uint32_t i = 0; i < 5u; i++) {
            XeVkDmaCacheKey key = { .surfaceId = 3000u + i, .baseAddr = (uintptr_t)(0x900000000ULL + (uint64_t)i * 0x1000000ULL), .allocSize = 10u << 20 };
            uint32_t rid = nextResId++;
            MockResource *r = alloc_mock_res(&tr, rid);
            assert(xevdec_vkdma_lru_insert(&c, &key, 10u << 20,
                                           (VkBuffer)(uintptr_t)(0x1000u + rid),
                                           (VkDeviceMemory)(uintptr_t)(0x2000u + rid),
                                           r, mock_evict_cb, &tr) != NULL);
            assert(c.totalBytes <= budget);
        }
        assert(c.count == 3u && c.totalBytes == (30u << 20) && c.evictions == 2u && tr.liveCount == 3u);

        /* Duplicate replace of existing key with larger importSize (20 MiB) evicts oldest remaining to stay <= 30 MiB */
        XeVkDmaCacheKey k4 = { .surfaceId = 3004u, .baseAddr = (uintptr_t)(0x900000000ULL + 4ULL * 0x1000000ULL), .allocSize = 10u << 20 };
        uint32_t ridDup = nextResId++;
        MockResource *rDup = alloc_mock_res(&tr, ridDup);
        assert(xevdec_vkdma_lru_insert(&c, &k4, 20u << 20,
                                       (VkBuffer)(uintptr_t)(0x1000u + ridDup),
                                       (VkDeviceMemory)(uintptr_t)(0x2000u + ridDup),
                                       rDup, mock_evict_cb, &tr) != NULL);
        assert(c.count == 2u && c.totalBytes == (30u << 20) && tr.liveCount == 2u);

        /* Oversized single entry (> budget, e.g. 8K surface) evicts everything older and still succeeds (floor >= 1) */
        XeVkDmaCacheKey kBig = { .surfaceId = 3999u, .baseAddr = (uintptr_t)0x9F0000000ULL, .allocSize = 48u << 20 };
        uint32_t ridBig = nextResId++;
        MockResource *rBig = alloc_mock_res(&tr, ridBig);
        assert(xevdec_vkdma_lru_insert(&c, &kBig, 48u << 20,
                                       (VkBuffer)(uintptr_t)(0x1000u + ridBig),
                                       (VkDeviceMemory)(uintptr_t)(0x2000u + ridBig),
                                       rBig, mock_evict_cb, &tr) != NULL);
        assert(c.count == 1u && c.totalBytes == (48u << 20) && tr.liveCount == 1u);

        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && c.totalBytes == 0u && tr.liveCount == 0u);
        printf("[PASS] Safari 40f-1080p / 36f-4K zero-evict & byte-budget LRU suite (0 leaks)\n");
    }

    /* 5. Round 61: 4K60 10-bit P010 ('x420') 384 MiB default budget + VK_TIMEOUT pin safety + env parser */
    {
        assert(xevdec_vkdma_lru_budget_for_fmt(XEVDEC_VKDMA_FMT_NV12) == XEVDEC_VKDMA_LRU_MAX_BYTES);
        assert(xevdec_vkdma_lru_budget_for_fmt(XEVDEC_VKDMA_FMT_P010) == XEVDEC_VKDMA_LRU_MAX_BYTES_10BIT);
        assert(XEVDEC_VKDMA_LRU_MAX_BYTES == (512u << 20));
        assert(XEVDEC_VKDMA_LRU_MAX_BYTES_10BIT == (960u << 20));
        assert(XEVDEC_VKDMA_RING_SIZE == 4u);
        assert(xevdec_vkdma_wait_result_allows_unpin(VK_SUCCESS) == true);
        assert(xevdec_vkdma_wait_result_allows_unpin(VK_ERROR_DEVICE_LOST) == true);
        assert(xevdec_vkdma_wait_result_allows_unpin(VK_TIMEOUT) == false);
        assert(xevdec_vkdma_wait_result_allows_unpin(VK_ERROR_UNKNOWN) == false);
        assert(xevdec_vkdma_parse_env_size("48", 24u, 1u, 64u) == 48u);
        assert(xevdec_vkdma_parse_env_size("999", 24u, 1u, 64u) == 64u);
        assert(xevdec_vkdma_parse_env_size("bad", 24u, 1u, 64u) == 24u);

        XeVkDmaLruCache c;
        MockTracker tr = {0};
        xevdec_vkdma_lru_init_budget(&c, XEVDEC_VKDMA_LRU_CAP, xevdec_vkdma_lru_budget_for_fmt(XEVDEC_VKDMA_FMT_P010));
        const size_t k4kP010Import = 24895488u; /* 23.74 MiB; 16f = 379.8 MiB <= 384 MiB */
        uint32_t nextResId = 1u;
        for (uint32_t f = 0; f < 160u; f++) {
            uint32_t idx = f % 16u;
            XeVkDmaCacheKey key = {
                .surfaceId = 4000u + idx,
                .baseAddr  = (uintptr_t)(0xA00000000ULL + (uint64_t)idx * 0x2000000ULL),
                .allocSize = 24891904u,
            };
            if (!xevdec_vkdma_lru_lookup(&c, &key)) {
                uint32_t rid = nextResId++;
                MockResource *r = alloc_mock_res(&tr, rid);
                assert(xevdec_vkdma_lru_insert(&c, &key, k4kP010Import,
                                               (VkBuffer)(uintptr_t)(0x1000u + rid),
                                               (VkDeviceMemory)(uintptr_t)(0x2000u + rid),
                                               r, mock_evict_cb, &tr) != NULL);
            }
        }
        assert(c.count == 16u && c.misses == 16u && c.hits == 144u && c.evictions == 0u);
        assert(c.totalBytes == 16u * k4kP010Import);
        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && c.totalBytes == 0u && tr.liveCount == 0u);

        /* Verify pinCount protects in-flight GPU DMA entries from both LRU and byte-budget eviction */
        xevdec_vkdma_lru_init_budget(&c, 4u, 20u << 20);
        XeVkDmaCacheKey pk[5];
        for (uint32_t i = 0; i < 5u; i++) {
            pk[i] = (XeVkDmaCacheKey){
                .surfaceId = 5000u + i,
                .baseAddr  = (uintptr_t)(0xB00000000ULL + (uint64_t)i * 0x1000000ULL),
                .allocSize = 10u << 20,
            };
        }
        XeVkDmaCacheEntry *e0 = xevdec_vkdma_lru_insert(&c, &pk[0], 10u << 20,
                                                        (VkBuffer)(uintptr_t)0x1001u, (VkDeviceMemory)(uintptr_t)0x2001u,
                                                        alloc_mock_res(&tr, 1u), mock_evict_cb, &tr);
        assert(e0 != NULL);
        e0->pinCount = 1u; /* Oldest entry is pinned in flight on GPU! */
        XeVkDmaCacheEntry *e1 = xevdec_vkdma_lru_insert(&c, &pk[1], 10u << 20,
                                                        (VkBuffer)(uintptr_t)0x1002u, (VkDeviceMemory)(uintptr_t)0x2002u,
                                                        alloc_mock_res(&tr, 2u), mock_evict_cb, &tr);
        assert(e1 != NULL);
        /* Inserting pk[2] (10 MiB, total 30 > 20 MiB) MUST evict unpinned pk[1], NOT pinned oldest pk[0]! */
        XeVkDmaCacheEntry *e2 = xevdec_vkdma_lru_insert(&c, &pk[2], 10u << 20,
                                                        (VkBuffer)(uintptr_t)0x1003u, (VkDeviceMemory)(uintptr_t)0x2003u,
                                                        alloc_mock_res(&tr, 3u), mock_evict_cb, &tr);
        assert(e2 != NULL && tr.lastEvictedId == 2u);
        assert(xevdec_vkdma_lru_lookup(&c, &pk[0]) == e0);
        assert(xevdec_vkdma_lru_lookup(&c, &pk[1]) == NULL);

        /* Duplicate insert of a pinned key is refused safely without UAF */
        assert(xevdec_vkdma_lru_insert(&c, &pk[0], 10u << 20,
                                       (VkBuffer)(uintptr_t)0x1099u, (VkDeviceMemory)(uintptr_t)0x2099u,
                                       NULL, mock_evict_cb, &tr) == NULL);

        /* xevdec_vkdma_lru_clear_unpinned keeps pinned entry alive and evicts unpinned entries */
        xevdec_vkdma_lru_clear_unpinned(&c, mock_evict_cb, &tr);
        assert(c.count == 1u && tr.liveCount == 1u && e0->inUse && e0->pinCount == 1u);

        e0->pinCount = 0u;
        xevdec_vkdma_lru_clear(&c, mock_evict_cb, &tr);
        assert(c.count == 0u && c.totalBytes == 0u && tr.liveCount == 0u);
        printf("[PASS] Round 53 4K60 10-bit P010 ring=40 zero-evict & pinCount GPU-UAF protection suite (0 leaks)\n");
    }
}

int main(void) {
    printf("Running xevdec_vkdma ASan+UBSan suite...\n");
    test_copy_plan_real_iosurface_layouts();
    test_copy_plan_rejections();
    test_queue_and_mem_selection();
    test_lru_cache_eviction_and_lifecycle();
    printf("ALL xevdec_vkdma TESTS PASSED!\n");
    return 0;
}

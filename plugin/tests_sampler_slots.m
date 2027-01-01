// Host stand-ins: no Vulkan loader and no Metal device.
#import <Foundation/Foundation.h>
#include <pthread.h>
#include "nvmtl_vk.h"
#define CHECK(label, expr) do { if (!(expr)) { puts(#label); exit(1); } } while (0)
#define nvlog(...) ((void)0)
typedef int VkResult, VkSamplerAddressMode, VkBorderColor, VkCompareOp, VkDescriptorType, VkImageLayout;
typedef void *VkImageView, *VkBuffer, *VkBufferView;
#define VK_WHOLE_SIZE SIZE_MAX
enum { VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET = 100, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC,
    VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
    VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER,
    VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_UNDEFINED };
enum { VK_SUCCESS, VK_ERROR_INITIALIZATION_FAILED, VK_ERROR_FEATURE_NOT_PRESENT, VK_ERROR_TOO_MANY_OBJECTS,
    VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, VK_STRUCTURE_TYPE_SAMPLER_REDUCTION_MODE_CREATE_INFO,
    VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, VK_DESCRIPTOR_TYPE_SAMPLER, VK_SAMPLER_REDUCTION_MODE_WEIGHTED_AVERAGE,
    VK_SAMPLER_REDUCTION_MODE_MIN, VK_SAMPLER_REDUCTION_MODE_MAX, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
    VK_SAMPLER_ADDRESS_MODE_MIRROR_CLAMP_TO_EDGE, VK_SAMPLER_ADDRESS_MODE_REPEAT,
    VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER,
    VK_FILTER_LINEAR, VK_FILTER_NEAREST, VK_SAMPLER_MIPMAP_MODE_LINEAR, VK_SAMPLER_MIPMAP_MODE_NEAREST,
    VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK, VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK, VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE,
    VK_BORDER_COLOR_INT_OPAQUE_WHITE, VK_BORDER_COLOR_INT_OPAQUE_BLACK, VK_LOD_CLAMP_NONE = 1000,
    VK_FALSE = 0, VK_TRUE = 1 };
#define VK_NULL_HANDLE NULL
typedef struct { int sType; const void *pNext; unsigned reductionMode; } VkSamplerReductionModeCreateInfo;
typedef struct {
    int sType; const void *pNext;
    unsigned flags, magFilter, minFilter, mipmapMode;
    int addressModeU, addressModeV, addressModeW;
    float mipLodBias, maxAnisotropy, minLod, maxLod;
    unsigned anisotropyEnable, compareEnable, compareOp, borderColor, unnormalizedCoordinates;
} VkSamplerCreateInfo, *VkSampler;
#include "nvmtl_sampler_state.h"
typedef struct { VkSampler slots[NVMTL_NSAMP]; } MockSet, *VkDescriptorSet;
typedef struct { VkSampler sampler; VkImageView view; VkImageLayout layout; } VkDescriptorImageInfo;
typedef struct { int type; void *next; VkDescriptorSet set; unsigned binding, start, count, desc;
    const VkDescriptorImageInfo *images; const void *buf, *view; } VkWriteDescriptorSet;
typedef struct { int type; void *next; VkDescriptorSet src; unsigned binding, start;
    VkDescriptorSet dst; unsigned dest, offset, count; } VkCopyDescriptorSet;
static MockSet sets[16], heapSet;
static VkDescriptorSet g_heapSet = &heapSet;
static VkDescriptorSet nvmtl_alloc_set(nvk_cmdbuf *c) {
    CHECK(capacity, c->nsets < 16);
    unsigned i = c->nsets++;
    return c->sets[i].set = &sets[i];
}
static int g_mutable, g_ssbo_align = 1;
int nvmtl_table_ubo(void) { return 0; }
uint16_t nvmtl_vk_vendor(void) { return 0; }
#define nvmtl_enc78_on(x) 1
#define nvmtl_enc78_count(x, y) ((void)0)
typedef struct { void *buffer; size_t offset, range; } VkDescriptorBufferInfo;
static struct { unsigned maxSamplerAllocationCount; float maxSamplerAnisotropy; } g_lim = {4096, 16};
static int g_dev, g_sampler_anisotropy, g_sampler_mirror_clamp, g_sampler_minmax, g_heap_sampler_binding = 1;
static VkSamplerCreateInfo pool[8192], dummy;
static VkSampler heap[2048], g_dummySampler = &dummy;
static int created, destroyed;
static VkResult pvkCreateSampler(int dev, const VkSamplerCreateInfo *s, void *alloc, VkSampler *out) {
    CHECK(capacity, created < 8192);
    *out = &pool[created++]; **out = *s;
    return VK_SUCCESS;
}
static void pvkDestroySampler(int dev, VkSampler s, void *alloc) {
    CHECK(release, s->sType == VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO);
    s->sType = 0; ++destroyed;
}
static void pvkUpdateDescriptorSets(int dev, int n, VkWriteDescriptorSet *w, int copies, VkCopyDescriptorSet *cp) {
    (void)copies; (void)cp;
    for (int i = 0; i < n; ++i, ++w) {
        if (w->desc != VK_DESCRIPTOR_TYPE_SAMPLER || w->set != g_heapSet) continue;
        CHECK(write, w->binding == 1 && w->start && w->start + w->count <= 2048);
        for (unsigned j = 0; j < w->count; ++j) heap[w->start + j] = w->images[j].sampler;
    }
}
int nvmtl_vk_init(void) { return 0; }
static int ensure_bindless_heap(void) { return 0; }
int nvmtl_vk_heap_written(void) { return 0; }
static uint64_t table[192], g_dummyBuf_addr;
static nvk_buffer g_dummyBuf, page = { .map = table };
static nvk_buffer *nvmtl_upload_slot(nvk_cmdbuf *c, size_t *off) { *off = 0; return &page; }
uint64_t nvmtl_vk_buffer_address(nvk_buffer *b) { (void)b; return 1; }
static uint32_t nvmtl_bl_slot(void *a, void *b, int c, int d) { (void)a; (void)b; (void)c; (void)d; return 0; }
static void (*panv_use_images)(void *, unsigned, VkImageView *);
static nvk_image g_dummyImg, g_dummyStex;
static VkBufferView g_dummyTexView;
static VkSampler g_readSampler;

static uint64_t epoch_now = 1, epoch_drained = 0;
uint64_t nvmtl_ep_now(void) { return epoch_now; }
uint64_t nvmtl_ep_drained(void) { return epoch_drained; }
static int epoch_idle;   // no command buffer runs: a step of the epoch also drains it
void nvmtl_ep_step(void) { if (epoch_idle) epoch_drained = epoch_now++; }

#include "live.h"

static nvk_sampler make_plain(int linear) {
    nvk_sampler s;
    CHECK(create, !nvmtl_vk_sampler_create(linear, 0, &s));
    return s;
}

int main(void) {
    nvk_sampler first = make_plain(0);
    const uint32_t slot = nvmtl_vk_bindless_sampler_slot(first.s);
    CHECK(slot, slot == 2047);
    VkSampler held = heap[slot];
    CHECK(held, held == first.s);

    // A command buffer submitted before the free is still running.
    nvmtl_vk_sampler_destroy(&first);
    memset(g_sampler_slots + 1, 1, 2047);

    nvk_sampler next = make_plain(1);   // a different state, so it needs a slot of its own
    const uint32_t again = nvmtl_vk_bindless_sampler_slot(next.s);
    if (again == slot) {
        puts("reused");
        return 1;
    }
    CHECK(kept, heap[slot] == held);
    nvmtl_vk_sampler_destroy(&next);

    // The GPU is done, but nobody frees another sampler: the sweep itself has to close the epoch.
    epoch_idle = 1; epoch_drained = epoch_now - 1;
    memset(g_sampler_slots + 1, 1, 2047);
    nvk_sampler later = make_plain(1);
    CHECK(reuse, nvmtl_vk_bindless_sampler_slot(later.s) == slot);
    nvmtl_vk_sampler_destroy(&later);
    puts("held");
    return 0;
}

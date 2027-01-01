// Host stand-ins: migrate runs, the wait fails, and the new image must stay alive.
#import <Foundation/Foundation.h>
#include "nvmtl_vk.h"

#define CHECK(label, expr) do { if (!(expr)) { puts(#label); exit(1); } } while (0)
#define nvlog(...) ((void)0)

typedef int VkResult;
typedef void *VkImage, *VkDeviceMemory, *VkImageView, *VkDevice, *VkCommandBuffer;
typedef int VkImageLayout, VkImageType, VkFormat, VkSampleCountFlagBits, VkImageTiling;
typedef int VkSharingMode, VkImageUsageFlags, VkImageCreateFlags, VkStructureType;
typedef int VkComponentSwizzle, VkImageViewType, VkImageAspectFlags, VkAccessFlags;
typedef int VkPipelineStageFlags, VkDependencyFlags, VkQueueFlagBits;
#define VK_NULL_HANDLE NULL
#define VK_SUCCESS 0
#define VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO 14
#define VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO 5
#define VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO 15
#define VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER 45
#define VK_IMAGE_TYPE_1D 0
#define VK_IMAGE_TYPE_2D 1
#define VK_IMAGE_TYPE_3D 2
#define VK_SAMPLE_COUNT_1_BIT 1
#define VK_IMAGE_TILING_OPTIMAL 0
#define VK_SHARING_MODE_EXCLUSIVE 0
#define VK_IMAGE_LAYOUT_UNDEFINED 0
#define VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL 6
#define VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL 7
#define VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT 0x20
#define VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT 1
#define VK_IMAGE_VIEW_TYPE_1D 0
#define VK_IMAGE_VIEW_TYPE_2D 1
#define VK_IMAGE_VIEW_TYPE_3D 2
#define VK_IMAGE_VIEW_TYPE_CUBE 3
#define VK_IMAGE_VIEW_TYPE_1D_ARRAY 4
#define VK_IMAGE_VIEW_TYPE_2D_ARRAY 5
#define VK_IMAGE_VIEW_TYPE_CUBE_ARRAY 6
#define VK_IMAGE_ASPECT_COLOR_BIT 1
#define VK_COMPONENT_SWIZZLE_ZERO 1
#define VK_COMPONENT_SWIZZLE_R 3
#define VK_ACCESS_MEMORY_WRITE_BIT 0x10000
#define VK_ACCESS_TRANSFER_READ_BIT 0x800
#define VK_ACCESS_TRANSFER_WRITE_BIT 0x1000
#define VK_ACCESS_MEMORY_READ_BIT 0x8000
#define VK_PIPELINE_STAGE_ALL_COMMANDS_BIT 0x10000
#define VK_PIPELINE_STAGE_TRANSFER_BIT 0x1000
#define VK_QUEUE_FAMILY_IGNORED (~0u)
#define VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT 0x10

typedef struct { uint32_t width, height, depth; } VkExtent3D;
typedef struct { int sType; const void *pNext; VkImageCreateFlags flags; VkImageType imageType; VkFormat format;
    VkExtent3D extent; uint32_t mipLevels, arrayLayers; VkSampleCountFlagBits samples; VkImageTiling tiling;
    VkImageUsageFlags usage; VkSharingMode sharingMode; uint32_t queueFamilyIndexCount;
    const uint32_t *pQueueFamilyIndices; VkImageLayout initialLayout; } VkImageCreateInfo;
typedef struct { uint64_t size, alignment; uint32_t memoryTypeBits; } VkMemoryRequirements;
typedef struct { int sType; const void *pNext; uint64_t allocationSize; uint32_t memoryTypeIndex; } VkMemoryAllocateInfo;
typedef struct { VkComponentSwizzle r, g, b, a; } VkComponentMapping;
typedef struct { VkImageAspectFlags aspectMask; uint32_t baseMipLevel, levelCount, baseArrayLayer, layerCount; } VkImageSubresourceRange;
typedef struct { int sType; const void *pNext; int flags; VkImage image; VkImageViewType viewType; VkFormat format;
    VkComponentMapping components; VkImageSubresourceRange subresourceRange; } VkImageViewCreateInfo;
typedef struct { int sType; const void *pNext; VkAccessFlags srcAccessMask, dstAccessMask;
    VkImageLayout oldLayout, newLayout; uint32_t srcQueueFamilyIndex, dstQueueFamilyIndex;
    VkImage image; VkImageSubresourceRange subresourceRange; } VkImageMemoryBarrier;
typedef struct { VkImageAspectFlags aspectMask; uint32_t mipLevel, baseArrayLayer, layerCount; } VkImageSubresourceLayers;
typedef struct { int32_t x, y, z; } VkOffset3D;
typedef struct { VkImageSubresourceLayers srcSubresource; VkOffset3D srcOffset;
    VkImageSubresourceLayers dstSubresource; VkOffset3D dstOffset; VkExtent3D extent; } VkImageCopy;
typedef struct { uint32_t propertyFlags; uint32_t heapIndex; } VkMemoryType;
typedef struct { uint32_t memoryTypeCount; VkMemoryType memoryTypes[4]; } VkPhysicalDeviceMemoryProperties;
// The live function names this type; a stub is enough because own_views stays 0.
typedef struct { int unused; } nvmtl_own_views;

static int g_state = 1;
static void *g_dev = (void *)1;
static VkPhysicalDeviceMemoryProperties g_memp = { 1, { { 0, 0 } } };
static uint64_t g_alloc_bytes, g_sys_bytes, g_sys_align, g_vram_bytes, g_img_align;
static uint64_t g_res2_off, g_res2_on, g_res2_off_b, g_res2_on_b, g_res2_fail;
static __thread nvk_cmdbuf t_mig_cb;
static __thread nvk_cmdbuf *t_mig_batch;
static __thread unsigned t_mig_n;

static char old_img, new_img, old_mem, new_mem, old_view, new_view;
static int destroyed_new, freed_new, destroyed_new_view, waits;

void nvmtl_vk_image_upload_barrier(nvk_image *i) { (void)i; }
typedef int VkImageViewUsageCreateInfo;
#define nvmtl_vk_view_guard(...) 0
static void nvmtl_vk_image_formats(VkImageCreateInfo *ici, nvmtl_own_views *own, int restricted) { (void)ici; (void)own; }
static VkResult nvmtl_typed_CreateImage(VkDevice dev, const VkImageCreateInfo *info, const void *a, VkImage *out) {
    (void)dev; (void)info; (void)a; *out = &new_img; return VK_SUCCESS;
}
static void pvkGetImageMemoryRequirements(VkDevice dev, VkImage img, VkMemoryRequirements *mr) {
    (void)dev; (void)img; mr->size = 4096; mr->alignment = 256; mr->memoryTypeBits = 1;
}
static int nvmtl_vk_vram_wall0(uint64_t size, void *a, void *b, void *c, void *d) {
    (void)size; (void)a; (void)b; (void)c; (void)d; return 0;
}
static int memtype(uint32_t bits, int want) { (void)bits; (void)want; return 0; }
static VkResult pvkAllocateMemory(VkDevice dev, const VkMemoryAllocateInfo *info, const void *a, VkDeviceMemory *out) {
    (void)dev; (void)info; (void)a; *out = &new_mem; return VK_SUCCESS;
}
static VkResult pvkBindImageMemory(VkDevice dev, VkImage img, VkDeviceMemory mem, uint64_t off) {
    (void)dev; (void)img; (void)mem; (void)off; return VK_SUCCESS;
}
static VkResult pvkCreateImageView(VkDevice dev, const VkImageViewCreateInfo *info, const void *a, VkImageView *out) {
    (void)dev; (void)info; (void)a; *out = &new_view; return VK_SUCCESS;
}
int nvmtl_vk_cmd_begin(nvk_queue *q, nvk_cmdbuf *out) { (void)q; memset(out, 0, sizeof *out); out->cb = (void *)2; return 0; }
static void pvkCmdPipelineBarrier(VkCommandBuffer cb, int a, int b, int c, int d, const void *e, int f, const void *g, int n, const void *h) {
    (void)cb; (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)n; (void)h;
}
static void pvkCmdCopyImage(VkCommandBuffer cb, VkImage src, int sl, VkImage dst, int dl, uint32_t n, const VkImageCopy *r) {
    (void)cb; (void)src; (void)sl; (void)dst; (void)dl; (void)n; (void)r;
}
int nvmtl_vk_submit_wait_at(nvk_cmdbuf *c, const char *who) { (void)c; (void)who; waits++; return -2; }
static void nvmtl_vk_budget_charge(uint64_t n) { (void)n; }
static void pvkDestroyImageView(VkDevice dev, VkImageView v, const void *a) {
    (void)dev; (void)a; if (v == &new_view) destroyed_new_view++;
}
static void pvkDestroyImage(VkDevice dev, VkImage img, const void *a) {
    (void)dev; (void)a; if (img == &new_img) destroyed_new++;
}
static void pvkFreeMemory(VkDevice dev, VkDeviceMemory mem, const void *a) {
    (void)dev; (void)a; if (mem == &new_mem) freed_new++;
}

#include "live.h"

int main(void) {
    nvk_image img = {0}, old = {0};
    img.img = &old_img; img.mem = &old_mem; img.view = &old_view;
    img.w = 8; img.h = 8; img.fmt = 37; img.mtl_type = 2; img.layers = 1; img.mips = 1;
    img.usage = 0x17; img.layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL; img.alloc = 4096;
    const int rc = nvmtl_vk_image_migrate(&img, 1, 0, &old);
    CHECK(waited, waits == 1);
    CHECK(failed, rc == -1);
    if (destroyed_new || freed_new || destroyed_new_view) {
        puts("destroyed");
        return 1;
    }
    puts("kept");
    return 0;
}

/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#include <syslog.h>
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdatomic.h>
#include <os/lock.h>
#include <math.h>
#define VK_NO_PROTOTYPES 1
#include <vulkan/vulkan.h>
#include "nvmtl_vk.h"
#include "nvmtl_gfx_opt.h"
#include "nvmtl_tex_upload.h"
#include "nvmtl_cmd_refusal.h"
#include "nvmtl_sampler_state.h"
#include "nvmtl_y422_convert.h"
#include "nvmtl_gpu_accounting.h"
static int g_sampler_anisotropy, g_sampler_mirror_clamp, g_sampler_minmax;
static int g_scalar_layout;
static int g_resource_min_lod, g_storage_extended, g_storage_read_untyped, g_storage_write_untyped;

void nvlog(const char *fmt, ...);

static __thread uint32_t g_copy_aspect_override, g_copy_bpp_override;
void nvmtl_vk_copy_aspect_override(uint32_t aspect, uint32_t bpp) { g_copy_aspect_override = aspect; g_copy_bpp_override = bpp; }
static VkImageAspectFlags nvmtl_copy_aspect(const nvk_image *img)
{
    if (g_copy_aspect_override) return (VkImageAspectFlags)g_copy_aspect_override;
    switch (img ? img->fmt : 0) {
    case VK_FORMAT_D16_UNORM: case VK_FORMAT_X8_D24_UNORM_PACK32: case VK_FORMAT_D32_SFLOAT:
    case VK_FORMAT_D16_UNORM_S8_UINT: case VK_FORMAT_D24_UNORM_S8_UINT: case VK_FORMAT_D32_SFLOAT_S8_UINT: return VK_IMAGE_ASPECT_DEPTH_BIT;
    case VK_FORMAT_S8_UINT: return VK_IMAGE_ASPECT_STENCIL_BIT;
    default: return VK_IMAGE_ASPECT_COLOR_BIT;
    }
}
static VkImageAspectFlags nvmtl_barrier_aspect(const nvk_image *img)
{
    switch (img ? img->fmt : 0) {
    case VK_FORMAT_D16_UNORM: case VK_FORMAT_X8_D24_UNORM_PACK32: case VK_FORMAT_D32_SFLOAT: return VK_IMAGE_ASPECT_DEPTH_BIT;
    case VK_FORMAT_D16_UNORM_S8_UINT: case VK_FORMAT_D24_UNORM_S8_UINT: case VK_FORMAT_D32_SFLOAT_S8_UINT:
        return VK_IMAGE_ASPECT_DEPTH_BIT | VK_IMAGE_ASPECT_STENCIL_BIT;
    case VK_FORMAT_S8_UINT: return VK_IMAGE_ASPECT_STENCIL_BIT;
    default: return VK_IMAGE_ASPECT_COLOR_BIT;
    }
}

#include <unistd.h>
#include <limits.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/sysctl.h>
#include <pthread.h>
#include <dispatch/dispatch.h>
#include <os/lock.h>
static pthread_mutex_t g_gpu_clock_lock = PTHREAD_MUTEX_INITIALIZER;
static inline const char *nvmtl_pick_vk(const char *staged, const char *dev) {
    return access(staged, R_OK) == 0 ? staged : dev;
}
#define NVMTL_LOADER nvmtl_pick_vk("/Library/GPUBundles/nvmtl/libvulkan.dylib", \
                                   "/Library/GPUBundles/nvmtl/libvulkan.dylib")
/*
 * The Vulkan driver under this process's Metal device follows the GPU it runs on: NVK for NVIDIA (the NVAccel
 * accelerator), RADV for AMD and ANV for Intel (NMXAccel, the accelerator for the GPUs NMXGPU drives).
 */
#include <IOKit/IOKitLib.h>
static _Atomic uint16_t g_vendor;
static uint16_t nvmtl_pci_vendor_of(io_service_t accel)
{
    io_registry_entry_t pci = 0; uint16_t v = 0;
    if (IORegistryEntryGetParentEntry(accel, kIOServicePlane, &pci) != KERN_SUCCESS) return 0;
    CFTypeRef d = IORegistryEntryCreateCFProperty(pci, CFSTR("vendor-id"), kCFAllocatorDefault, 0);
    if (d && CFGetTypeID(d) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)d) >= 2) {
        const UInt8 *b = CFDataGetBytePtr((CFDataRef)d); v = (uint16_t)(b[0] | (b[1] << 8));
    }
    if (d) CFRelease(d);
    IOObjectRelease(pci);
    return v;
}
/* the vendor of the accelerator a Metal device was made on (0 if the port is neither of ours); the first one wins */
uint16_t nvmtl_vk_set_accelerator(mach_port_t accel)
{
    uint16_t v = 0;
    if (accel && IOObjectConformsTo(accel, "NMXAccel")) { v = nvmtl_pci_vendor_of(accel); if (v != 0x1002 && v != 0x8086) v = 0; }
    else if (accel && IOObjectConformsTo(accel, "NVAccel")) v = 0x10de;
    if (v) {
        uint16_t expected = 0;
        (void)atomic_compare_exchange_strong_explicit(&g_vendor, &expected, v, memory_order_acq_rel, memory_order_acquire);
    }
    return v;
}
void nvmtl_vk_open_accounting(mach_port_t accel)
{
    uint16_t v = 0;
    if (accel && IOObjectConformsTo(accel, "NMXAccel")) { v = nvmtl_pci_vendor_of(accel); if (v != 0x1002 && v != 0x8086) v = 0; }
    else if (accel && IOObjectConformsTo(accel, "NVAccel")) v = 0x10de;
    if (v && atomic_load_explicit(&g_vendor, memory_order_acquire) == v) nvmtl_gpu_accounting_open(accel);
}
/* a process that starts Vulkan before Metal makes a device: NVIDIA when its accelerator runs, else the AMD/Intel one.
 * Never speculatively latch 0x10de on IORegistry lookup failure (r72). */
uint16_t nvmtl_vk_vendor(void)
{
    uint16_t cur = atomic_load_explicit(&g_vendor, memory_order_acquire);
    if (cur) return cur;
    uint16_t resolved = 0;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
    if (s) {
        IOObjectRelease(s);
        resolved = 0x10de;
    } else {
        s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
        uint16_t v = s ? nvmtl_pci_vendor_of(s) : 0;
        if (s) IOObjectRelease(s);
        if (v == 0x1002 || v == 0x8086) resolved = v;
    }
    if (!resolved) return 0;
    uint16_t expected = 0;
    if (!atomic_compare_exchange_strong_explicit(&g_vendor, &expected, resolved, memory_order_acq_rel, memory_order_acquire))
        return expected;
    return resolved;
}
static const char *nvmtl_vk_icd_json(void) {
    switch (nvmtl_vk_vendor()) {
    case 0x1002: return "/Library/GPUBundles/nvmtl/radeon_icd.json";
    case 0x8086: return "/Library/GPUBundles/nvmtl/intel_icd.json";
    case 0x10de: return "/Library/GPUBundles/nvmtl/nvk_icd.json";
    default:     return NULL;
    }
}
#define NVMTL_ICD    nvmtl_vk_icd_json()
static inline const char *nvmtl_icd_lib_path(void) {
    const char *e = getenv("NVMTL_ICD_LIB"); if (e && access(e, R_OK) == 0) return e;
    switch (nvmtl_vk_vendor()) {
    case 0x1002: return "/Library/GPUBundles/nvmtl/libvulkan_radeon.dylib";
    case 0x8086: return "/Library/GPUBundles/nvmtl/libvulkan_intel.dylib";
    case 0x10de: return "/Library/GPUBundles/nvmtl/libvulkan_nouveau.dylib";
    default:     return NULL;
    }
}
#define NVMTL_ICD_LIB nvmtl_icd_lib_path()

static void *g_lib;
static int g_sample_loader_unwrapped;
static VkInstance g_inst; static VkPhysicalDevice g_pdev; static VkDevice g_dev; static VkQueue g_queue;
static int g_global_prio_active; /* 0=default, 1=LOW, 2=MEDIUM, 3=HIGH */
static int g_host_query_reset, g_occlusion_precise;
static int g_atomic64_buffer, g_atomic64_shared;
static int g_storage8, g_draw_parameters;
static int g_coop_matrix, g_float16, g_simd_shuffle, g_vulkan_memory_model, g_vulkan_memory_device_scope, g_storage16, g_uniform_storage16;
static int g_bindless, g_heap_features;
static VkPhysicalDeviceMemoryProperties g_memp;
static int g_has_sysmem_type;
static inline int nvmtl_memp_has_non_device_local(const VkPhysicalDeviceMemoryProperties *mp)
{
    if (!mp) return 0;
    for (uint32_t i = 0; i < mp->memoryTypeCount; i++)
        if (!(mp->memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT))
            return 1;
    return 0;
}
int nvmtl_vk_has_sysmem_spill(void) { return g_has_sysmem_type; }
static uint32_t g_qfam = UINT32_MAX;
static uint32_t g_timestamp_bits;
static PFN_vkGetCalibratedTimestampsEXT pvkGetCalibratedTimestampsEXT;
static nvmtl_gpu_clock g_gpu_clock;
static char g_name[256];
static VkPhysicalDeviceLimits g_lim;
static uint64_t g_max_buffer_size;
static uint32_t g_sm_count;
static _Atomic int g_state;
static _Atomic int g_was_up;
static int g_robust_buffer;
static size_t g_ssbo_align = NVMTL_SSBO_ALIGN_FALLBACK;
static _Atomic long g_slow_submit_ms;
static _Atomic uint64_t g_submit_wait_ns, g_submit_waits;
void nvmtl_vk_submit_wait_stats(uint64_t *total_ns, uint64_t *waits)
{
    if (total_ns) *total_ns = atomic_load(&g_submit_wait_ns);
    if (waits) *waits = atomic_load(&g_submit_waits);
}
static int nvmtl_sb_can_op(const char *op, const char *path)
{
#ifdef __APPLE__
    if (!path || !path[0]) return 0;
    const pid_t pid = getpid();
    if (sandbox_check(pid, op, 1 | 0x40000000, path) == 0) return 1;
    const size_t n = strlen(path);
    if (n > 0u && path[n - 1u] != '/' && n + 2u < PATH_MAX) {
        char sl[PATH_MAX];
        memcpy(sl, path, n);
        sl[n] = '/';
        sl[n + 1u] = '\0';
        if (sandbox_check(pid, op, 1 | 0x40000000, sl) == 0) return 1;
    }
    return 0;
#else
    (void)op; (void)path;
    return 1;
#endif
}
static int nvmtl_probe_dir_rw(const char *dir)
{
    if (!dir || !dir[0]) return 0;
    if (!nvmtl_dir_precheck_writable(dir)) return 0;
    struct stat st;
    if (lstat(dir, &st) != 0) {
        if (!nvmtl_sb_can_op("file-write-create", dir)) return 0;
        if (mkdir(dir, 0700) != 0 && errno == ENOENT) {
            char parent[PATH_MAX];
            if (strlcpy(parent, dir, sizeof parent) < sizeof parent) {
                char *slash = strrchr(parent, '/');
                if (slash && slash > parent) {
                    *slash = '\0';
                    if (nvmtl_sb_can_op("file-write-create", parent)) {
                        (void)mkdir(parent, 0700);
                        (void)mkdir(dir, 0700);
                    }
                }
            }
        }
    }
    int dfd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dfd < 0) return 0;
    struct statfs sfs;
    int ro_fs = (fstatfs(dfd, &sfs) == 0 && (sfs.f_flags & MNT_RDONLY) != 0);
    close(dfd);
    if (ro_fs) return 0;
    char probe[PATH_MAX];
    if (snprintf(probe, sizeof probe, "%s/.nvmtl-sb-probe", dir) >= (int)sizeof probe) return 0;
#ifdef __APPLE__
    const pid_t pid = getpid();
    if (sandbox_check(pid, "file-write-create", 1 | 0x40000000, probe) == 0 &&
        sandbox_check(pid, "file-write-data", 1 | 0x40000000, probe) == 0) {
        return 1;
    }
    return 0;
#else
    static _Atomic unsigned s_probe_seq;
    const unsigned seq = atomic_fetch_add_explicit(&s_probe_seq, 1u, memory_order_relaxed);
    if (snprintf(probe, sizeof probe, "%s/.nvmtl-probe-%d-%u", dir, getpid(), seq) >= (int)sizeof probe) return 0;
    int pfd = open(probe, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (pfd < 0) return 0;
    int ok = (write(pfd, "x", 1) == 1);
    close(pfd);
    unlink(probe);
    return ok;
#endif
}
static int nvmtl_probe_dir_rw_cb(const char *dir, void *ctx)
{
    (void)ctx;
    return nvmtl_probe_dir_rw(dir);
}
static long nvmtl_gpu_wait_budget_ms(void)
{
    static long cached;
    if (cached) return cached;
    const char *e = getenv("NVRM_FLUSH_TIMEOUT_MS");
    long v = e ? atol(e) : 0;
    if (v > 0) { cached = v; return cached; }
    const char *me = getprogname();
    cached = (me && strcmp(me, "WindowServer") == 0) ? 5000 : 60000;
    return cached;
}
static size_t g_alloc_bytes;
static size_t g_imported_bytes;
static uint64_t g_buf_made, g_buf_gone, g_img_made, g_img_gone;
static uint64_t g_pool_blocks, g_pool_live, g_pool_bytes;
static uint64_t g_img_align, g_sys_align;
void (*nvmtl_purge_report_hook)(const char *why);
static uint64_t g_budget_delta;
static int g_budget_stale;
static void nvmtl_vk_budget_charge(uint64_t bytes)
{
    g_budget_delta += (bytes + 65535ull) & ~65535ull;
}
static uint64_t g_vram_bytes, g_sys_bytes, g_spilled;
static int g_budget_ext;
static int g_rt;
#define NVMTL_RT_BUFFER_USAGE (g_rt ? (VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_STORAGE_BIT_KHR | VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR) : 0)
static PFN_vkCreateAccelerationStructureKHR pvkCreateAccelerationStructureKHR;
static PFN_vkDestroyAccelerationStructureKHR pvkDestroyAccelerationStructureKHR;
static PFN_vkGetAccelerationStructureBuildSizesKHR pvkGetAccelerationStructureBuildSizesKHR;
static PFN_vkCmdBuildAccelerationStructuresKHR pvkCmdBuildAccelerationStructuresKHR;
static PFN_vkGetAccelerationStructureDeviceAddressKHR pvkGetAccelerationStructureDeviceAddressKHR;
static PFN_vkCmdCopyAccelerationStructureKHR pvkCmdCopyAccelerationStructureKHR;
#define NVMTL_VRAM_NONIMAGE (2655ull << 20)
#define NVMTL_VRAM_HEADROOM_DEFAULT (1024ull << 20)
static uint64_t nvmtl_vk_headroom(void)
{
    static long long ovr = -2;
    if (ovr == -2) { const char *e = getenv("NVMTL_VRAM_HEADROOM_MB"); ovr = (e && *e) ? atoll(e) : -1; }
    return ovr >= 0 ? (uint64_t)ovr << 20 : NVMTL_VRAM_HEADROOM_DEFAULT;
}
#define NVMTL_VRAM_HEADROOM nvmtl_vk_headroom()
static int nvmtl_vk_vram_wall(uint64_t want, uint64_t *freev_out, uint64_t *bud_out, uint64_t *used_out, int *measured_out);

static uint64_t g_buf_vram_refused;
static uint64_t g_heap_vram_refused;
static uint64_t g_cmd_begun, g_cmd_submitted, g_cmd_abandoned;
void nvmtl_vk_cmd_counts(uint64_t *begun, uint64_t *submitted, uint64_t *abandoned)
{
    if (begun) *begun = g_cmd_begun; if (submitted) *submitted = g_cmd_submitted; if (abandoned) *abandoned = g_cmd_abandoned;
}
void nvmtl_vk_counts(uint64_t *bm, uint64_t *bg, uint64_t *im, uint64_t *ig, size_t *bytes)
{
    if (bm) *bm = g_buf_made;  if (bg) *bg = g_buf_gone;
    if (im) *im = g_img_made;  if (ig) *ig = g_img_gone;
    if (bytes) *bytes = __atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED);
}

#define INSTANCE_FNS(X) X(vkEnumeratePhysicalDevices) X(vkGetPhysicalDeviceProperties) X(vkGetPhysicalDeviceFeatures) \
    X(vkEnumerateDeviceExtensionProperties) X(vkGetPhysicalDeviceQueueFamilyProperties) X(vkGetPhysicalDeviceMemoryProperties) X(vkGetPhysicalDeviceMemoryProperties2) X(vkGetPhysicalDeviceProperties2) X(vkCreateDevice) X(vkGetDeviceProcAddr)
#define DEVICE_FNS(X) X(vkGetDeviceQueue) X(vkCreateBuffer) X(vkGetBufferMemoryRequirements) X(vkAllocateMemory) \
    X(vkBindBufferMemory) X(vkMapMemory) X(vkUnmapMemory) X(vkCreateImage) X(vkGetImageMemoryRequirements) X(vkBindImageMemory) \
    X(vkCreateImageView) X(vkCreateRenderPass) X(vkCreateFramebuffer) X(vkCreateShaderModule) X(vkDestroyShaderModule) X(vkCreatePipelineLayout) X(vkDestroyPipelineLayout) \
    X(vkDestroyPipeline) X(vkDestroyRenderPass) X(vkCreateGraphicsPipelines) X(vkCreateComputePipelines) X(vkCmdDispatch) X(vkCmdPushConstants) X(vkCreateCommandPool) X(vkAllocateCommandBuffers) X(vkBeginCommandBuffer) \
    X(vkCmdBeginRenderPass) X(vkCmdBindPipeline) X(vkCmdDraw) X(vkCmdEndRenderPass) X(vkEndCommandBuffer) \
    X(vkQueueSubmit) X(vkQueueBindSparse) X(vkCreateFence) X(vkWaitForFences) X(vkResetFences) X(vkDestroyFence) X(vkCmdCopyImageToBuffer) X(vkCmdCopyBufferToImage) X(vkCmdCopyBuffer) \
    X(vkCmdPipelineBarrier) X(vkCmdClearColorImage) X(vkCmdClearDepthStencilImage) X(vkDeviceWaitIdle) X(vkFreeCommandBuffers) X(vkCmdSetViewport) X(vkCmdSetScissor) X(vkCmdSetPrimitiveTopology) X(vkCmdSetPrimitiveRestartEnable) X(vkCmdBindVertexBuffers) X(vkCreateDescriptorSetLayout) X(vkCreateDescriptorPool) X(vkDestroyDescriptorPool) X(vkDestroyDescriptorSetLayout) X(vkAllocateDescriptorSets) X(vkUpdateDescriptorSets) X(vkCmdBindDescriptorSets) X(vkCreateSampler) X(vkDestroySampler) X(vkFreeDescriptorSets) X(vkCmdSetBlendConstants) X(vkCmdSetStencilReference) X(vkCmdSetDepthBias) X(vkCmdFillBuffer) X(vkCmdBindIndexBuffer) X(vkCmdDrawIndexed) X(vkCmdCopyImage) X(vkCmdBlitImage) X(vkGetBufferDeviceAddress) X(vkCmdWriteTimestamp) X(vkCreateQueryPool) X(vkCmdResetQueryPool) X(vkCmdBeginQuery) X(vkCmdEndQuery) X(vkCmdCopyQueryPoolResults) X(vkGetQueryPoolResults) X(vkDestroyQueryPool) X(vkResetQueryPool) X(vkCmdDrawIndirect) X(vkCmdDrawIndexedIndirect) X(vkCmdDispatchIndirect) X(vkCmdSetCullMode) X(vkCmdSetFrontFace) X(vkCmdSetDepthTestEnable) X(vkCmdSetDepthWriteEnable) X(vkCmdSetDepthCompareOp) \
    X(vkDestroyBuffer) X(vkFreeMemory) X(vkDestroyImage) X(vkDestroyImageView) X(vkDestroyFramebuffer) X(vkDestroyCommandPool) \
    X(vkResetCommandPool) \
    X(vkCmdSetStencilTestEnable) X(vkCmdSetStencilOp) X(vkCmdSetStencilCompareMask) X(vkCmdSetStencilWriteMask) X(vkCmdSetDepthBiasEnable)
static int g_dyn3;
static int nvmtl_vk_is_windowserver(void);
static int g_multi_viewport;
static uint32_t g_max_viewports = 1;
static PFN_vkCmdSetViewportWithCount pvkCmdSetViewportWithCount;
static PFN_vkCmdSetScissorWithCount pvkCmdSetScissorWithCount;
int nvmtl_vk_multi_viewport(void) { return g_multi_viewport; }
uint32_t nvmtl_vk_max_viewports(void) { return g_max_viewports; }
static int g_provoking;   /* provoking vertex is per-draw dynamic state, and the last vertex can provoke */
static int g_raster_order; /* fragmentShaderPixelInterlock */
static int g_barycentric;  /* fragmentShaderBarycentric */
static int g_divisor;     /* per-instance step rates (VK_KHR_vertex_attribute_divisor), up to g_max_divisor */
static uint32_t g_max_divisor;
static PFN_vkCmdSetProvokingVertexModeEXT pvkCmdSetProvokingVertexModeEXT;
static int g_tess;
static int g_indep, g_logic_op;
static int g_a2one;
static int g_dual;
static int g_wide;
static PFN_vkCmdSetLineWidth pvkCmdSetLineWidth;
static int g_pstat;
static PFN_vkGetPipelineExecutablePropertiesKHR p_pstat_props;
static PFN_vkGetPipelineExecutableStatisticsKHR p_pstat_stats;
static int g_mutable;
static int g_texel_dynamic, g_texel_nonuniform;
static int g_mutable_layout;
static PFN_vkCreateBufferView pvkCreateBufferView; static PFN_vkDestroyBufferView pvkDestroyBufferView;
static void *g_dummyTexAlias, *g_dummyTexView;
static void nvmtl_spirv_texel_mask(const void *p, size_t n, uint64_t out[7]);
static int g_host_import; static size_t g_host_align;
static int g_linmod;
static PFN_vkGetMemoryHostPointerPropertiesEXT pvkGetMemoryHostPointerPropertiesEXT;
static int g_sample_locations;
#include "nvmtl_sample_depth_contract.h"
static VkResult (*pnvk_sample_depth_contract)(VkDevice, uint32_t *, uint32_t *);
static VkResult (*pnvk_sample_depth_image)(VkDevice, VkImage, uint32_t *);
static uint32_t g_sample_depth_flags, g_sample_depth_counts;
static VkPhysicalDeviceSampleLocationsPropertiesEXT g_sample_props;
static PFN_vkCmdSetSampleLocationsEXT pvkCmdSetSampleLocationsEXT;
static int g_clip;
static int g_topo_any;
static PFN_vkCmdSetPolygonModeEXT pvkCmdSetPolygonModeEXT;
static PFN_vkCmdSetDepthClampEnableEXT pvkCmdSetDepthClampEnableEXT;
static PFN_vkCmdBindVertexBuffers2 pvkCmdBindVertexBuffers2;
static PFN_vkCreateRenderPass2 pvkCreateRenderPass2;
static PFN_vkCreatePipelineCache pvkCreatePipelineCache;
static uint32_t g_pci_device_id;
static uint8_t  g_mesa_uuid[16];
static int      g_maint5;
static int      g_pipeline_binary;
static int      g_feedback_loop;
static PFN_vkCreatePipelineBinariesKHR pvkCreatePipelineBinariesKHR;
static PFN_vkDestroyPipelineBinaryKHR pvkDestroyPipelineBinaryKHR;
static PFN_vkGetPipelineKeyKHR pvkGetPipelineKeyKHR;
static PFN_vkGetPipelineBinaryDataKHR pvkGetPipelineBinaryDataKHR;
static PFN_vkReleaseCapturedPipelineDataKHR pvkReleaseCapturedPipelineDataKHR;
// Process-local, never import cache blobs from another device or driver.
static VkPipelineCache nvmtl_device_pcache(void);
static VkPipelineCache g_device_pcache;
static pthread_once_t g_device_pcache_once = PTHREAD_ONCE_INIT;
static uint32_t g_dsr_depth_modes, g_dsr_stencil_modes, g_dsr_indep, g_dsr_indep_none;
static void *nvmtl_rp_shape_variant_ex(nvk_pipeline *p, uint32_t load, uint32_t load_dontcare, uint32_t store_discard,
                                       int force_general, uint32_t prm, uint32_t dmode, uint32_t smode);
#define DECL(f) static PFN_##f p##f;
static PFN_vkGetInstanceProcAddr pvkGetInstanceProcAddr; static PFN_vkCreateInstance pvkCreateInstance;
// Chrome's GPU process (and other sandboxed renderers) may not read sysctl hw.memsize, so the driver's
// sysconf(_SC_PHYS_PAGES) returns -1 there; NVK then fails "Failed to query total system memory", the device never comes
// up and the app has no Metal device (measured 10-12: Chrome on an RTX 5060 had no WebGL with its GPU sandbox on, and
// WebGL on the GPU with it off). The kernel's host_info answers the same number through a Mach call sandboxes allow.
#include "nvmtl_fd_token.h"
static long nvmtl_sysconf(int name)
{
    long v = sysconf(name);
    if (v > 0 || name != _SC_PHYS_PAGES) return v;
    static mach_port_t host;
    if (!host) host = mach_host_self();
    host_basic_info_data_t hi; mach_msg_type_number_t n = HOST_BASIC_INFO_COUNT;
    if (host_info(host, HOST_BASIC_INFO, (host_info_t)&hi, &n) != KERN_SUCCESS || !hi.max_mem) return v;
    long page = getpagesize();
    return page > 0 ? (long)(hi.max_mem / (uint64_t)page) : v;
}
// Point one imported symbol of the image that holds `inside` at `repl` (its lazy and non-lazy pointers). Returns how
// many pointers were changed. The driver's own dylib only: nothing else in the process is touched.
static int nvmtl_rebind_import(const void *inside, const char *symbol, void *repl)
{
    Dl_info di;
    if (!dladdr(inside, &di) || !di.dli_fbase) return -1;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)di.dli_fbase;
    if (mh->magic != MH_MAGIC_64) return -1;
    const struct segment_command_64 *text = NULL, *linkedit = NULL;
    const struct symtab_command *st = NULL; const struct dysymtab_command *dst = NULL;
    const uint8_t *lc = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc += ((const struct load_command *)lc)->cmdsize) {
        const struct load_command *c = (const struct load_command *)lc;
        if (c->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *sg = (const struct segment_command_64 *)c;
            if (!strcmp(sg->segname, SEG_TEXT)) text = sg;
            else if (!strcmp(sg->segname, SEG_LINKEDIT)) linkedit = sg;
        } else if (c->cmd == LC_SYMTAB) st = (const struct symtab_command *)c;
        else if (c->cmd == LC_DYSYMTAB) dst = (const struct dysymtab_command *)c;
    }
    if (!text || !linkedit || !st || !dst || !dst->nindirectsyms) return -1;
    const intptr_t slide = (intptr_t)mh - (intptr_t)text->vmaddr;
    const uint8_t *lebase = (const uint8_t *)(slide + linkedit->vmaddr - linkedit->fileoff);
    const struct nlist_64 *syms = (const struct nlist_64 *)(lebase + st->symoff);
    const char *strs = (const char *)(lebase + st->stroff);
    const uint32_t *ind = (const uint32_t *)(lebase + dst->indirectsymoff);
    int changed = 0;
    lc = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, lc += ((const struct load_command *)lc)->cmdsize) {
        const struct load_command *c = (const struct load_command *)lc;
        if (c->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *sg = (const struct segment_command_64 *)c;
        if (strncmp(sg->segname, "__DATA", 6)) continue;
        const struct section_64 *sec = (const struct section_64 *)(sg + 1);
        for (uint32_t k = 0; k < sg->nsects; k++, sec++) {
            const uint32_t type = sec->flags & SECTION_TYPE;
            if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **slots = (void **)(slide + sec->addr);
            for (uint64_t e = 0; e < sec->size / sizeof(void *); e++) {
                if ((uint64_t)sec->reserved1 + e >= dst->nindirectsyms) break;   // a malformed table ends the section
                const uint32_t si = ind[sec->reserved1 + e];
                if (si == INDIRECT_SYMBOL_ABS || si == INDIRECT_SYMBOL_LOCAL || (si & INDIRECT_SYMBOL_ABS) || si >= st->nsyms) continue;
                if (syms[si].n_un.n_strx >= st->strsize) continue;
                if (strcmp(strs + syms[si].n_un.n_strx, symbol)) continue;
                vm_address_t page = (vm_address_t)&slots[e] & ~(vm_address_t)(getpagesize() - 1);
                // __DATA_CONST is read-only after binding: open the one page, write, close it again
                if (vm_protect(mach_task_self(), page, getpagesize(), 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) continue;
                slots[e] = repl;
                if (!strcmp(sg->segname, "__DATA_CONST")) vm_protect(mach_task_self(), page, getpagesize(), 0, VM_PROT_READ);
                changed++;
            }
        }
    }
    return changed;
}

INSTANCE_FNS(DECL) DEVICE_FNS(DECL)
#undef DECL
#define LOAD_I(f) do { p##f = (PFN_##f)pvkGetInstanceProcAddr(g_inst, #f); if (!p##f) { nvlog("vk: missing %s", #f); return -1; } } while (0);
#define LOAD_D(f) do { p##f = (PFN_##f)pvkGetDeviceProcAddr(g_dev, #f);   if (!p##f) { nvlog("vk: missing %s", #f); return -1; } } while (0);

_Static_assert(sizeof(VkBuffer) == sizeof(void *) && _Alignof(VkBuffer) == _Alignof(void *), "VkBuffer bridge ABI");
static VkResult nvmtl_opaque_CreateBuffer(VkDevice dev, const VkBufferCreateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    VkBuffer handle = VK_NULL_HANDLE;
    VkResult result = pvkCreateBuffer(dev, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}
_Static_assert(sizeof(VkDeviceMemory) == sizeof(void *) && _Alignof(VkDeviceMemory) == _Alignof(void *), "VkDeviceMemory bridge ABI");
static VkResult nvmtl_opaque_AllocateMemory(VkDevice dev, const VkMemoryAllocateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    VkDeviceMemory handle = VK_NULL_HANDLE;
    VkResult result = pvkAllocateMemory(dev, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}
_Static_assert(sizeof(VkImage) == sizeof(void *) && _Alignof(VkImage) == _Alignof(void *), "VkImage bridge ABI");
static VkImageCreateFlags nvmtl_sample_depth_flags(const VkImageCreateInfo *info)
{
    if (!g_sample_locations || info->samples <= VK_SAMPLE_COUNT_1_BIT || info->tiling != VK_IMAGE_TILING_OPTIMAL ||
        !(info->usage & VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)) return info->flags;
    switch (info->format) {
    case VK_FORMAT_D16_UNORM: case VK_FORMAT_X8_D24_UNORM_PACK32: case VK_FORMAT_D32_SFLOAT:
    case VK_FORMAT_D16_UNORM_S8_UINT: case VK_FORMAT_D24_UNORM_S8_UINT: case VK_FORMAT_D32_SFLOAT_S8_UINT:
        return info->flags | VK_IMAGE_CREATE_SAMPLE_LOCATIONS_COMPATIBLE_DEPTH_BIT_EXT;
    default: return info->flags;
    }
}
static int nvmtl_fbfetch_on(void);
static int nvmtl_vk_format_color_supported(uint32_t vkfmt, VkImageTiling tiling);
static VkResult nvmtl_typed_CreateImage(VkDevice dev, const VkImageCreateInfo *info, const VkAllocationCallbacks *allocator, VkImage *out)
{
    if (!info || !out) return VK_ERROR_UNKNOWN;
    VkImageCreateInfo adjusted = *info;
    adjusted.flags = nvmtl_sample_depth_flags(info);
    // a colour attachment is also an input attachment for [[color(n)]] framebuffer fetch (nvmtl_fbfetch_on)
    if ((adjusted.usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && nvmtl_fbfetch_on() &&
        nvmtl_vk_format_color_supported((uint32_t)adjusted.format, adjusted.tiling))
        adjusted.usage |= VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT;
    VkImage handle = VK_NULL_HANDLE;
    VkResult result = pvkCreateImage(dev, &adjusted, allocator, &handle);
    if (result != VK_SUCCESS) return result;
    if (g_sample_locations &&
        (adjusted.flags & VK_IMAGE_CREATE_SAMPLE_LOCATIONS_COMPATIBLE_DEPTH_BIT_EXT)) {
        uint32_t flags = 0;
        result = pnvk_sample_depth_image ? pnvk_sample_depth_image(dev, handle, &flags) : VK_ERROR_FEATURE_NOT_PRESENT;
        if (result != VK_SUCCESS || (flags & NVMTL_SAMPLE_DEPTH_CONTRACT_REQUIRED) != NVMTL_SAMPLE_DEPTH_CONTRACT_REQUIRED) {
            pvkDestroyImage(dev, handle, allocator);
            return result != VK_SUCCESS ? result : VK_ERROR_FEATURE_NOT_PRESENT;
        }
    }
    *out = handle;
    return VK_SUCCESS;
}
static VkResult nvmtl_opaque_CreateImage(VkDevice dev, const VkImageCreateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    VkImage handle = VK_NULL_HANDLE;
    VkResult result = nvmtl_typed_CreateImage(dev, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}
_Static_assert(sizeof(VkImageView) == sizeof(void *) && _Alignof(VkImageView) == _Alignof(void *), "VkImageView bridge ABI");
static VkResult nvmtl_opaque_CreateImageView(VkDevice dev, const VkImageViewCreateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    VkImageView handle = VK_NULL_HANDLE;
    VkResult result = pvkCreateImageView(dev, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}
_Static_assert(sizeof(VkPipelineLayout) == sizeof(void *) && _Alignof(VkPipelineLayout) == _Alignof(void *), "VkPipelineLayout bridge ABI");
static VkResult nvmtl_opaque_CreatePipelineLayout(VkDevice dev, const VkPipelineLayoutCreateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    VkPipelineLayout handle = VK_NULL_HANDLE;
    VkResult result = pvkCreatePipelineLayout(dev, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}
_Static_assert(sizeof(VkCommandPool) == sizeof(void *) && _Alignof(VkCommandPool) == _Alignof(void *), "VkCommandPool bridge ABI");
static VkResult nvmtl_opaque_CreateCommandPool(VkDevice dev, const VkCommandPoolCreateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    VkCommandPool handle = VK_NULL_HANDLE;
    VkResult result = pvkCreateCommandPool(dev, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}
static VkResult nvmtl_opaque_CreateGraphicsPipelines(VkDevice dev, VkPipelineCache cache, uint32_t count, const VkGraphicsPipelineCreateInfo *info, const VkAllocationCallbacks *allocator, void **out)
{
    if (count != 1) return VK_ERROR_INITIALIZATION_FAILED;
    VkPipeline handle = VK_NULL_HANDLE;
    VkGraphicsPipelineCreateInfo pinfo;
    if (g_pstat) { pinfo = *info; pinfo.flags |= VK_PIPELINE_CREATE_CAPTURE_STATISTICS_BIT_KHR; info = &pinfo; }
    VkResult result = pvkCreateGraphicsPipelines(dev, cache, count, info, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    else if (handle) pvkDestroyPipeline(dev, handle, allocator);
    return result;
}
int nvmtl_vk_pipeline_stats(void *pipe, char *out, size_t n)
{
    if (!n) return -1; out[0] = 0;
    if (!g_pstat || !pipe || !p_pstat_props || !p_pstat_stats) return -1;
    VkPipelineInfoKHR pi = { VK_STRUCTURE_TYPE_PIPELINE_INFO_KHR, NULL, (VkPipeline)pipe };
    uint32_t ne = 0; if (p_pstat_props(g_dev, &pi, &ne, NULL) != VK_SUCCESS || !ne) return -1;
    VkPipelineExecutablePropertiesKHR ep[4]; if (ne > 4) ne = 4;
    for (uint32_t i = 0; i < ne; i++) ep[i] = (VkPipelineExecutablePropertiesKHR){ VK_STRUCTURE_TYPE_PIPELINE_EXECUTABLE_PROPERTIES_KHR };
    if (p_pstat_props(g_dev, &pi, &ne, ep) < 0) return -1;
    static const char *lname[] = { "Instruction count", "Static cycle count", "Max warps/SM", "Number of GPRs", "Spills to memory",
                                   "Fills from memory", "Spills to reg", "Fills from reg", "Code size", "SLM size" };
    static const char *sname[] = { "instr", "cyc", "warps", "gpr", "spillM", "fillM", "spillR", "fillR", "code", "slm" };
    size_t w = 0;
    for (uint32_t e = 0; e < ne && w + 1 < n; e++) {
        int k = snprintf(out + w, n - w, "%s%s:", e ? " | " : "", ep[e].name); if (k > 0) w += (size_t)k < n - w ? (size_t)k : n - w - 1;
        VkPipelineExecutableInfoKHR ei = { VK_STRUCTURE_TYPE_PIPELINE_EXECUTABLE_INFO_KHR, NULL, (VkPipeline)pipe, e };
        VkPipelineExecutableStatisticKHR st[16]; uint32_t ns = 16;
        for (uint32_t i = 0; i < ns; i++) st[i] = (VkPipelineExecutableStatisticKHR){ VK_STRUCTURE_TYPE_PIPELINE_EXECUTABLE_STATISTIC_KHR };
        if (p_pstat_stats(g_dev, &ei, &ns, st) < 0) continue;
        for (uint32_t i = 0; i < ns && w + 1 < n; i++) {
            const char *nm = st[i].name; for (unsigned j = 0; j < sizeof lname / sizeof *lname; j++) if (!strcmp(nm, lname[j])) { nm = sname[j]; break; }
            unsigned long long v = st[i].format == VK_PIPELINE_EXECUTABLE_STATISTIC_FORMAT_INT64_KHR ? (unsigned long long)st[i].value.i64
                                 : st[i].format == VK_PIPELINE_EXECUTABLE_STATISTIC_FORMAT_FLOAT64_KHR ? (unsigned long long)st[i].value.f64
                                 : st[i].format == VK_PIPELINE_EXECUTABLE_STATISTIC_FORMAT_BOOL32_KHR ? (unsigned long long)st[i].value.b32 : st[i].value.u64;
            k = snprintf(out + w, n - w, " %s %llu", nm, v); if (k > 0) w += (size_t)k < n - w ? (size_t)k : n - w - 1;
        }
    }
    return 0;
}
static int g_simd32;
/* Whether a module depends on the SIMD-group width: any GroupNonUniform* capability, or a barrier with Subgroup scope
   (simdgroup_barrier needs no capability; SIMD-group indices are plain arithmetic for 32 threads). */
static int nvmtl_spirv_uses_simd(const void *p, size_t n)
{
    if (!p || n < 20 || (n & 3u)) return 0;
    const uint32_t *w = p; size_t words = n / sizeof *w;
    if (w[0] != 0x07230203u) return 0;
    uint32_t three[4]; unsigned nthree = 0;   /* constants of value 3 = Scope Subgroup; one per integer type */
    for (size_t i = 5; i < words; ) {
        uint32_t count = w[i] >> 16, op = w[i] & 0xffffu;
        if (!count || count > words - i) return 0;
        if (op == 17 && count == 2 && ((w[i + 1] >= 61 && w[i + 1] <= 68) || w[i + 1] == 6026)) return 1;
        if (op == 43 && count == 4 && w[i + 3] == 3 && nthree < 4) three[nthree++] = w[i + 2];
        if ((op == 224 && count == 4) || (op == 225 && count == 3))
            for (unsigned k = 0; k < nthree; k++) if (w[i + 1] == three[k]) return 1;
        i += count;
    }
    return 0;
}
/* simd: the kernel uses SIMD-group operations. The translator and -threadExecutionWidth both say 32 threads, but Mesa takes
   a narrower width when it likes (8 for the MPS sort), and such a kernel then computes garbage. So 32 is required here. */
static VkResult nvmtl_opaque_CreateComputePipelines(VkDevice dev, VkPipelineCache cache, uint32_t count, const VkComputePipelineCreateInfo *info, const VkAllocationCallbacks *allocator, void **out, int simd)
{
    if (count != 1) return VK_ERROR_INITIALIZATION_FAILED;
    VkPipeline handle = VK_NULL_HANDLE;
    VkComputePipelineCreateInfo ci = *info;
    VkPipelineShaderStageRequiredSubgroupSizeCreateInfo width = { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_REQUIRED_SUBGROUP_SIZE_CREATE_INFO, (void *)ci.stage.pNext, 32 };
    if (simd && g_simd32) ci.stage.pNext = &width;
    VkResult result = pvkCreateComputePipelines(dev, cache, count, &ci, allocator, &handle);
    if (result == VK_SUCCESS) *out = handle;
    else if (handle) pvkDestroyPipeline(dev, handle, allocator);
    return result;
}
_Static_assert(sizeof(VkPipeline) == sizeof(void *) && _Alignof(VkPipeline) == _Alignof(void *), "VkPipeline bridge ABI");
_Static_assert(sizeof(VkCommandBuffer) == sizeof(void *) && _Alignof(VkCommandBuffer) == _Alignof(void *), "VkCommandBuffer bridge ABI");
static VkResult nvmtl_opaque_AllocateCommandBuffers(VkDevice dev, const VkCommandBufferAllocateInfo *info, void **out)
{
    if (info->commandBufferCount != 1) return VK_ERROR_INITIALIZATION_FAILED;
    VkCommandBuffer handle = VK_NULL_HANDLE;
    VkResult result = pvkAllocateCommandBuffers(dev, info, &handle);
    if (result == VK_SUCCESS) *out = handle;
    return result;
}

#define VKCK(x, what) do { VkResult r_ = (x); if (r_ != VK_SUCCESS) { nvlog("vk: %s -> %d", what, r_); return -1; } } while (0)
#include <fcntl.h>
typedef struct { uint32_t version, surfaceID, plane, pad; uint64_t size_B; } nvmtl_vram_rec;
static void (*pnvk_stage_import)(const nvmtl_vram_rec *);
static uint32_t (*pnvk_surface_dirty)(VkDevice, uint32_t, uint32_t);
static int (*pnvk_sparse)(void);
static void (VKAPI_PTR *panv_drop_color_resolves)(VkCommandBuffer);
static void (VKAPI_PTR *panv_use_images)(VkCommandBuffer, uint32_t, const VkImageView *);   /* nvmtlCmdUseImages of our Mesa, else NULL */
static int g_qsparse, g_sparse;
static int g_extfd;

int nvmtl_vk_format_block(uint32_t f, uint32_t *bw, uint32_t *bh, uint32_t *block_bytes)
{
    if (f >= 131 && f <= 146) { *bw = *bh = 4; *block_bytes = (f <= 134 || f == 139 || f == 140) ? 8 : 16; return 1; }
    *bw = *bh = 1; *block_bytes = 0; return 0;
}
static inline uint32_t nvmtl_blocks(uint32_t v, uint32_t b) { return b > 1 ? (v + b - 1) / b : v; }

static int nvmtl_spirv_bands_ok(const void *p, size_t n, const char *what);
static int nvmtl_spirv_ok(const void *p, size_t n, const char *what)
{
    if (!p || n < 20 || (n & 3u)) {
        nvlog("vk: %s is not SPIR-V (%zu bytes) — refusing to build a pipeline from it", what, n);
        return 0;
    }
    uint32_t magic = ((const uint32_t *)p)[0];
    if (magic != 0x07230203u) {
        nvlog("vk: %s is not SPIR-V (first word 0x%08x, %zu bytes) — refusing to build a pipeline from it",
              what, magic, n);
        return 0;
    }
    if (!(g_atomic64_buffer && g_atomic64_shared)) {
        // ANV has them on buffers only: an atomic on a threadgroup ulong needs a Workgroup pointer to a 64-bit integer
        const uint32_t *w = p;
        size_t words = n / sizeof *w;
        uint32_t atomic64 = 0, shared = 0, long_id[2] = { 0, 0 }, longs = 0;
        for (size_t i = 5; i < words; ) {
            uint32_t count = w[i] >> 16, op = w[i] & 0xffffu;
            if (!count || count > words - i) return 0;
            if (op == 17 && count == 2 && w[i + 1] == 12) atomic64 = 1;
            else if (op == 21 && count == 4 && w[i + 2] == 64 && longs < 2) long_id[longs++] = w[i + 1];
            else if (op == 32 && count == 4 && w[i + 2] == 4 && (w[i + 3] == long_id[0] || w[i + 3] == long_id[1])) shared = 1;
            else if (op == 54) break;   // the first function: every type is known
            i += count;
        }
        if (atomic64 && (!g_atomic64_buffer || (shared && !g_atomic64_shared))) {
            nvlog("vk: %s requires integer atomic64 features unavailable on this device", what);
            return 0;
        }
    }
    {
        const uint32_t *w = p; size_t words = n / sizeof *w;
        for (size_t i = 5; i < words; ) {
            uint32_t count = w[i] >> 16, op = w[i] & 0xffffu;
            if (!count || count > words - i) return 0;
            if (op == 17 && count == 2) {
                uint32_t cap = w[i + 1];
                if (cap == 42 && !g_resource_min_lod) {
                    nvlog("vk: %s uses MinLod but shaderResourceMinLod is unavailable", what);
                    return 0;
                }
                int supported = cap == 9 ? g_float16 : cap == 4433 ? g_storage16 : cap == 4434 ? g_uniform_storage16 :
                                cap == 49 ? g_storage_extended : cap == 55 ? g_storage_read_untyped : cap == 56 ? g_storage_write_untyped :
                                cap == 5305 ? g_mutable && g_texel_dynamic : cap == 5312 ? g_mutable && g_texel_nonuniform :
                                cap == 5345 ? g_vulkan_memory_model : cap == 5346 ? g_vulkan_memory_device_scope :
                                cap == 6022 ? g_coop_matrix : 1;
                if (!supported) { nvlog("vk: %s requires unavailable enabled capability %u", what, cap); return 0; }
            }
            i += count;
        }
    }
    return nvmtl_spirv_bands_ok(p, n, what);
}

#define NVMTL_VKMSG_SITES    128
#define NVMTL_VKMSG_VERBATIM 8
#define NVMTL_VKMSG_EVERY    4096
static struct { uint64_t key, n; } g_vkmsg_sites[NVMTL_VKMSG_SITES];
static uint64_t g_vkmsg_over;
static int g_vkmsg_want;
static VkDebugUtilsMessengerEXT g_vkmsg;
static pthread_mutex_t g_vkmsg_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t nvmtl_vkmsg_key(const char *id, const char *m)
{
    uint64_t h = 1469598103934665603ull; int dig = 0;
    for (const char *s = id; *s; s++) { h ^= (unsigned char)*s; h *= 1099511628211ull; }
    h ^= 0xff; h *= 1099511628211ull;
    for (const char *s = m; *s; s++) {
        int d = *s >= '0' && *s <= '9'; if (d && dig) continue; dig = d;
        h ^= d ? (unsigned char)'#' : (unsigned char)*s; h *= 1099511628211ull;
    }
    return h ? h : 1;
}
static int nvmtl_vkmsg_budget(uint64_t key, uint64_t *rep, int *full)
{
    *rep = 0; *full = 0; uint64_t n; int i = 0;
    pthread_mutex_lock(&g_vkmsg_lock);
    for (; i < NVMTL_VKMSG_SITES; i++) {
        if (g_vkmsg_sites[i].key == key) break;
        if (!g_vkmsg_sites[i].key) { g_vkmsg_sites[i].key = key; break; }
    }
    if (i < NVMTL_VKMSG_SITES) n = ++g_vkmsg_sites[i].n; else { n = ++g_vkmsg_over; *full = 1; }
    pthread_mutex_unlock(&g_vkmsg_lock);
    if (n <= NVMTL_VKMSG_VERBATIM) return 1;
    if (n % NVMTL_VKMSG_EVERY == 0) { *rep = n; return 1; }
    return 0;
}
static VkBool32 VKAPI_PTR nvmtl_vkmsg_cb(VkDebugUtilsMessageSeverityFlagBitsEXT sev, VkDebugUtilsMessageTypeFlagsEXT type,
                                         const VkDebugUtilsMessengerCallbackDataEXT *d, void *user)
{
    (void)type; (void)user;
    const char *id = d && d->pMessageIdName ? d->pMessageIdName : "?", *m = d && d->pMessage ? d->pMessage : "(no message)";
    uint64_t rep; int full;
    if (!nvmtl_vkmsg_budget(nvmtl_vkmsg_key(id, m), &rep, &full)) return VK_FALSE;
    const char *b = strrchr(id, '/'); b = b ? b + 1 : id;
    char t[600]; snprintf(t, sizeof t, "nvk-reason: %s %s: %s", (sev & VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT) ? "E" : "W", b, m);
    for (char *c = t; *c; c++) if ((unsigned char)*c < 0x20) *c = ' ';
    /* the release log file is out of reach in WindowServer's sandbox; ANV's device-lost reason arrives here */
    if (sev & VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT) syslog(LOG_ERR, "NullMoth: %s", t);
    if (rep) nvmtl_logf("pid %d NVMTL: %s   [logged %llu times now%s]\n", getpid(), t, (unsigned long long)rep, full ? ", table full" : "");
    else     nvmtl_logf("pid %d NVMTL: %s%s\n", getpid(), t, full ? "   [table full]" : "");
    return VK_FALSE;
}
static int nvmtl_vkmsg_off_by_env(void) { const char *e = getenv("NVMTL_NVK_MESSAGES"); return e && !strcmp(e, "0"); }
static int nvmtl_vkmsg_listed(void)
{
    if (nvmtl_vkmsg_off_by_env()) return 0;
    PFN_vkEnumerateInstanceExtensionProperties en =
        (PFN_vkEnumerateInstanceExtensionProperties)pvkGetInstanceProcAddr(NULL, "vkEnumerateInstanceExtensionProperties");
    uint32_t n = 0; if (!en || en(NULL, &n, NULL) != VK_SUCCESS || !n) return 0;
    VkExtensionProperties *p = calloc(n, sizeof *p); if (!p) return 0;
    int hit = 0; VkResult r = en(NULL, &n, p);
    if (r == VK_SUCCESS || r == VK_INCOMPLETE)
        for (uint32_t i = 0; i < n; i++) if (!strcmp(p[i].extensionName, VK_EXT_DEBUG_UTILS_EXTENSION_NAME)) hit = 1;
    free(p); return hit;
}

static int nvmtl_sample_loader_diagnostic(void)
{
    if (pnvk_sample_depth_contract || pnvk_sample_depth_image) return 0;
    const char *layers = getenv("VK_INSTANCE_LAYERS");
    if (!layers || strcmp(layers, "VK_LAYER_KHRONOS_validation") ||
        getenv("VK_LOADER_LAYERS_ENABLE") || getenv("VK_LOADER_LAYERS_ALLOW") ||
        getenv("VK_LOADER_LAYERS_DISABLE")) return 0;
    PFN_vkEnumerateInstanceLayerProperties enlayer =
        (PFN_vkEnumerateInstanceLayerProperties)pvkGetInstanceProcAddr(NULL, "vkEnumerateInstanceLayerProperties");
    PFN_vkEnumerateInstanceExtensionProperties enext =
        (PFN_vkEnumerateInstanceExtensionProperties)pvkGetInstanceProcAddr(NULL, "vkEnumerateInstanceExtensionProperties");
    uint32_t n = 0;
    if (!enlayer || !enext || enlayer(&n, NULL) != VK_SUCCESS || n != 1) return 0;
    VkLayerProperties layer;
    if (enlayer(&n, &layer) != VK_SUCCESS || n != 1 ||
        strcmp(layer.layerName, "VK_LAYER_KHRONOS_validation")) return 0;
    n = 0;
    if (enext(layer.layerName, &n, NULL) != VK_SUCCESS || !n || n > 128) return 0;
    VkExtensionProperties *ext = calloc(n, sizeof *ext);
    if (!ext) return 0;
    int settings = 0, validation = 0;
    VkResult r = enext(layer.layerName, &n, ext);
    if (r == VK_SUCCESS) for (uint32_t i = 0; i < n; ++i) {
        settings |= !strcmp(ext[i].extensionName, VK_EXT_LAYER_SETTINGS_EXTENSION_NAME);
        validation |= !strcmp(ext[i].extensionName, VK_EXT_VALIDATION_FEATURES_EXTENSION_NAME);
    }
    free(ext); return settings && validation;
}
static VkResult nvmtl_vkmsg_create_instance(VkInstanceCreateInfo *ici)
{
    VkInstanceCreateInfo original = *ici;
    const char *ext[16]; uint32_t count = original.enabledExtensionCount;
    if (count > 13) return pvkCreateInstance(ici, NULL, &g_inst);
    for (uint32_t i = 0; i < count; ++i) ext[i] = original.ppEnabledExtensionNames[i];
    g_vkmsg_want = nvmtl_vkmsg_listed();
    const uint32_t diagnostic_count = count;
    if (g_vkmsg_want) ext[count++] = VK_EXT_DEBUG_UTILS_EXTENSION_NAME;
    g_sample_loader_unwrapped = !original.enabledLayerCount && nvmtl_sample_loader_diagnostic();
    VkBool32 wrap = VK_FALSE;
    VkLayerSettingEXT setting = { "VK_LAYER_KHRONOS_validation", "unique_handles",
        VK_LAYER_SETTING_TYPE_BOOL32_EXT, 1, &wrap };
    VkValidationFeatureEnableEXT sync = VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT;
    VkValidationFeaturesEXT validation = { VK_STRUCTURE_TYPE_VALIDATION_FEATURES_EXT,
        original.pNext, 1, &sync, 0, NULL };
    VkLayerSettingsCreateInfoEXT settings = { VK_STRUCTURE_TYPE_LAYER_SETTINGS_CREATE_INFO_EXT,
        &validation, 1, &setting };
    const char *layer = "VK_LAYER_KHRONOS_validation";
    if (g_sample_loader_unwrapped) {
        ext[count++] = VK_EXT_LAYER_SETTINGS_EXTENSION_NAME;
        ext[count++] = VK_EXT_VALIDATION_FEATURES_EXTENSION_NAME;
        ici->pNext = &settings; ici->enabledLayerCount = 1; ici->ppEnabledLayerNames = &layer;
    }
    ici->enabledExtensionCount = count; ici->ppEnabledExtensionNames = count ? ext : NULL;
    VkResult r = pvkCreateInstance(ici, NULL, &g_inst);
    if (r != VK_SUCCESS && g_vkmsg_want) {

        for (uint32_t i = diagnostic_count; i + 1 < count; ++i) ext[i] = ext[i + 1];
        --count; g_vkmsg_want = 0;
        ici->enabledExtensionCount = count; ici->ppEnabledExtensionNames = count ? ext : NULL;
        r = pvkCreateInstance(ici, NULL, &g_inst);
    }
    if (r != VK_SUCCESS) g_sample_loader_unwrapped = 0;
    *ici = original;
    return r;
}
static void nvmtl_vkmsg_arm(void)
{
    if (!g_vkmsg_want) {
        nvlog("vk: NVK messages OFF: %s", nvmtl_vkmsg_off_by_env() ? "NVMTL_NVK_MESSAGES=0" : "the instance has no VK_EXT_debug_utils");
        return;
    }
    PFN_vkCreateDebugUtilsMessengerEXT c = (PFN_vkCreateDebugUtilsMessengerEXT)pvkGetInstanceProcAddr(g_inst, "vkCreateDebugUtilsMessengerEXT");
    VkDebugUtilsMessengerCreateInfoEXT mi = { VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT, NULL, 0,
        VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT,
        VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT,
        nvmtl_vkmsg_cb, NULL };
    VkResult r = c ? c(g_inst, &mi, NULL, &g_vkmsg) : VK_ERROR_EXTENSION_NOT_PRESENT;
    if (r != VK_SUCCESS) { g_vkmsg = VK_NULL_HANDLE; nvlog("vk: NVK messages OFF: vkCreateDebugUtilsMessengerEXT %s %d", c ? "returned" : "is missing,", r); return; }
    nvlog("vk: NVK messages ON: its own warnings and errors land here as \"nvk-reason:\"");
    const char *e = getenv("NVMTL_NVK_MESSAGES");
    if (e && !strcmp(e, "probe")) {
        PFN_vkSubmitDebugUtilsMessageEXT s = (PFN_vkSubmitDebugUtilsMessageEXT)pvkGetInstanceProcAddr(g_inst, "vkSubmitDebugUtilsMessageEXT");
        VkDebugUtilsMessengerCallbackDataEXT cd = { VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CALLBACK_DATA_EXT, NULL, 0,
            "apps-vkmsg/probe:1", 0, "probe delivered by the ICD", 0, NULL, 0, NULL, 0, NULL };
        if (s) s(g_inst, VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT, VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT, &cd);
        else nvlog("vk: NVK messages probe: vkSubmitDebugUtilsMessageEXT is missing");
    }
}

static int nvmtl_fsc_rw_likely_available(void)
{
    if (!nvmtl_fscache_active()) return 0;
    if (!nvmtl_fsc_euid_is_fixed()) return 0;
    const char *roOnly = getenv("MTL_SHADER_CACHE_READ_ONLY");
    if (roOnly && roOnly[0] == '1') return 0;
    const char *rwEnv = getenv("NVMTL_FSCACHE_RW_DIR");
    if (rwEnv && rwEnv[0]) {
        char probe[PATH_MAX];
        if (snprintf(probe, sizeof probe, "%s/functions.data", rwEnv) < (int)sizeof probe &&
            nvmtl_sb_can_op("file-write-create", probe) && nvmtl_sb_can_op("file-write-data", probe)) {
            return 1;
        }
    }
    char fscDir[PATH_MAX];
    return nvmtl_fsc_resolve_rw_dir(fscDir, sizeof fscDir, NULL, "nvmtl_v1") == NVMTL_FSC_OK;
}

static int nvmtl_vk_initialize(void)
{
    int cur = atomic_load_explicit(&g_state, memory_order_acquire);
    if (cur) return cur == 1 ? 0 : -1;
    const char *icdLib = NVMTL_ICD_LIB;
    if (!icdLib) {
        nvlog("vk: GPU vendor unresolved - deferring Vulkan init");
        return 1; /* Deferred (not a permanent failure): keep g_state == 0 so caller can retry once vendor resolves. */
    }
    /* Keep g_state == 0 while initializing under g_vk_init_lock so concurrent callers
     * wait on g_vk_init_lock instead of observing a spurious -1 failure (r72 P1 fix). */
    if (!getenv("NVRM_FLUSH_TIMEOUT_MS")) {
        char budget[32]; snprintf(budget, sizeof budget, "%ld", nvmtl_gpu_wait_budget_ms());
        setenv("NVRM_FLUSH_TIMEOUT_MS", budget, 1);
        nvlog("vk: GPU wait budget %s ms for %s (WindowServer keeps 5000 - a frozen desktop is worse than a dropped frame)", budget, getprogname());
    }
    if (getprogname() && !strcmp(getprogname(), "WindowServer"))
        setenv("XEGFX_NO_VIDEO_DECODE", "1", 0);
    if (nvmtl_fsc_rw_likely_available()) {
        setenv("MESA_SHADER_CACHE_DISABLE", "1", 0);
    }
    {
        char ucd[PATH_MAX] = {0}, utd[PATH_MAX] = {0}, resolved[PATH_MAX] = {0};
        const size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, ucd, sizeof ucd);
        const size_t tn = confstr(_CS_DARWIN_USER_TEMP_DIR, utd, sizeof utd);
        const char *ucdPtr = (n > 0 && n < sizeof ucd) ? ucd : NULL;
        const char *utdPtr = (tn > 0 && tn < sizeof utd) ? utd : NULL;
        const char *mscDis = getenv("MESA_SHADER_CACHE_DISABLE");
        if (getuid() == geteuid() && !(mscDis && (mscDis[0] == '1' || mscDis[0] == 't' || mscDis[0] == 'T'))) {
            const int mesaRc = nvmtl_resolve_mesa_cache_dir(
                getenv("MESA_SHADER_CACHE_DIR"), getenv("XDG_CACHE_HOME"), getenv("NVMTL_NO_MESA_CACHE_DIR"),
                getenv("HOME"), ucdPtr, utdPtr, getenv("TMPDIR"), getprogname(),
                nvmtl_probe_dir_rw_cb, NULL, resolved, sizeof resolved);
            if (mesaRc == 1 && resolved[0]) {
                setenv("MESA_SHADER_CACHE_DIR", resolved, 1);
                nvlog("vk: %s sandboxed cache - Mesa shader disk cache at %s", getprogname(), resolved);
            }
        }
        if (getuid() == geteuid()) {
            char runtimeDir[PATH_MAX] = {0};
            const int rtRc = nvmtl_resolve_xdg_runtime_dir(
                getenv("XDG_RUNTIME_DIR"), utdPtr, getenv("TMPDIR"),
                getenv("MESA_SHADER_CACHE_DIR"), ucdPtr,
                nvmtl_probe_dir_rw_cb, NULL, runtimeDir, sizeof runtimeDir);
            if (rtRc == 1 && runtimeDir[0]) {
                setenv("XDG_RUNTIME_DIR", runtimeDir, 1);
                nvlog("vk: %s sandbox runtime dir - XDG_RUNTIME_DIR set to %s", getprogname(), runtimeDir);
            }
        }
    }
    g_lib = dlopen(icdLib, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    if (g_lib) {
        pvkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)dlsym(g_lib, "vkGetInstanceProcAddr");
        if (!pvkGetInstanceProcAddr)
            pvkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)dlsym(g_lib, "vk_icdGetInstanceProcAddr");
        if (pvkGetInstanceProcAddr) {
            char vid[1200];
            nvlog("vk: driver opened directly: %s (image %s)", NVMTL_ICD_LIB, nvmtl_image_ident((const void *)pvkGetInstanceProcAddr, vid, sizeof vid));
            { int rb = nvmtl_rebind_import((const void *)pvkGetInstanceProcAddr, "_sysconf", (void *)nvmtl_sysconf);
              if (rb <= 0) nvlog("vk: memory-size fallback missing: _sysconf not rebound in %s (%d) -- sandboxed apps may have no device", NVMTL_ICD_LIB, rb); }
            if (nvmtl_vk_vendor() == 0x10de) { int rb = nvmtl_rebind_import((const void *)pvkGetInstanceProcAddr, "_open", (void *)nvmtl_icd_open);
              if (rb <= 0) nvlog("vk: owned handle fallback missing: _open not rebound in %s (%d)", NVMTL_ICD_LIB, rb); }
            pnvk_stage_import = (void (*)(const nvmtl_vram_rec *))dlsym(g_lib, "nvmtl_nvk_stage_import");
            pnvk_surface_dirty = (uint32_t (*)(VkDevice, uint32_t, uint32_t))dlsym(g_lib, "nvmtl_nvk_surface_dirty");
            pnvk_sample_depth_contract = (VkResult (*)(VkDevice, uint32_t *, uint32_t *))dlsym(g_lib, "nvmtl_nvk_sample_depth_contract_v1");
            pnvk_sample_depth_image = (VkResult (*)(VkDevice, VkImage, uint32_t *))dlsym(g_lib, "nvmtl_nvk_sample_depth_image_v1");
            pnvk_sparse = (int (*)(void))dlsym(g_lib, "nvmtl_nvk_sparse_bind_v1");
            panv_drop_color_resolves = (void (VKAPI_PTR *)(VkCommandBuffer))pvkGetInstanceProcAddr(NULL, "nvmtlCmdDropColorResolves");
            panv_use_images = (void (VKAPI_PTR *)(VkCommandBuffer, uint32_t, const VkImageView *))pvkGetInstanceProcAddr(NULL, "nvmtlCmdUseImages");
        }
        else { nvlog("vk: %s has no vkGetInstanceProcAddr", NVMTL_ICD_LIB); dlclose(g_lib); g_lib = NULL; }
    } else {
        nvlog("vk: dlopen(%s): %s", NVMTL_ICD_LIB, dlerror());
    }
    if (!pvkGetInstanceProcAddr) {
        const char *icdJson = NVMTL_ICD;
        if (icdJson && !getenv("VK_ICD_FILENAMES")) setenv("VK_ICD_FILENAMES", icdJson, 1);
        g_lib = dlopen(NVMTL_LOADER, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
        if (!g_lib) { nvlog("vk: dlopen(%s): %s", NVMTL_LOADER, dlerror()); return -1; }
        pvkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)dlsym(g_lib, "vkGetInstanceProcAddr");
        if (!pvkGetInstanceProcAddr) { nvlog("vk: no vkGetInstanceProcAddr"); return -1; }
        nvlog("vk: fell back to the loader at %s", NVMTL_LOADER);
    }
    pvkCreateInstance = (PFN_vkCreateInstance)pvkGetInstanceProcAddr(NULL, "vkCreateInstance");
    if (!pvkCreateInstance) { nvlog("vk: no vkCreateInstance"); return -1; }

    VkApplicationInfo ai = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "NVMTLDriver", 1, "NVMTL", 1, VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &ai, 0, NULL, 0, NULL };
    VKCK(nvmtl_vkmsg_create_instance(&ici), "vkCreateInstance");
    nvmtl_vkmsg_arm();
    INSTANCE_FNS(LOAD_I)

    uint32_t n = 0; VkResult er = pvkEnumeratePhysicalDevices(g_inst, &n, NULL);
    if (er != VK_SUCCESS || !n) {
        nvlog("vk: zero physical devices through this ICD — vkEnumeratePhysicalDevices -> VkResult %d, count %u, in %s (uid %u euid %u): %s",
              (int)er, n, getprogname(), (unsigned)getuid(), (unsigned)geteuid(),
              er != VK_SUCCESS ? "the ENUMERATION failed, so NVK could not reach the device (not an absent GPU)"
                               : "the enumeration SUCCEEDED and found no device through this ICD");
        return -1; }
    nvlog("vk: pdev %u physical device(s) through this ICD (VkResult %d)", n, (int)er);
    VkPhysicalDevice pds[8]; if (n > 8) n = 8; pvkEnumeratePhysicalDevices(g_inst, &n, pds); g_pdev = pds[0];
    VkPhysicalDeviceProperties pp; pvkGetPhysicalDeviceProperties(g_pdev, &pp);
    g_pci_device_id = pp.deviceID;
    {
        Dl_info di;
        if (dladdr((const void *)pvkGetInstanceProcAddr, &di) && di.dli_fbase)
            (void)nvmtl_extract_macho_uuid_mem((const uint8_t *)di.dli_fbase, 65536, g_mesa_uuid);
    }
    snprintf(g_name, sizeof g_name, "%s", pp.deviceName);
    g_lim = pp.limits;
    g_ssbo_align = nvmtl_calc_ssbo_align(g_lim.minStorageBufferOffsetAlignment);
    { VkPhysicalDeviceMaintenance4Properties m4 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MAINTENANCE_4_PROPERTIES };
      VkPhysicalDeviceShaderSMBuiltinsPropertiesNV sm = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_SM_BUILTINS_PROPERTIES_NV, &m4 };
      VkPhysicalDeviceProperties2 p2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &sm };
      pvkGetPhysicalDeviceProperties2(g_pdev, &p2); g_sm_count = sm.shaderSMCount;
      g_max_buffer_size = m4.maxBufferSize ? (uint64_t)m4.maxBufferSize : (uint64_t)g_lim.maxStorageBufferRange;
      if (!g_sm_count && pp.vendorID == 0x8086) {
          char brand[128] = {0};
          const char *me = getprogname();
          const int skipBrand =
#ifdef __APPLE__
              (sandbox_check(getpid(), NULL, 0) != 0) ||
#endif
              (me && (strncmp(me, "com.apple.WebKit.", 17) == 0 ||
                      strcmp(me, "VTDecoderXPCService") == 0 ||
                      strcmp(me, "VTEncoderXPCService") == 0));
          if (!skipBrand) {
              size_t blen = sizeof(brand) - 1;
              (void)sysctlbyname("machdep.cpu.brand_string", brand, &blen, NULL, 0);
          }
          g_sm_count = nvmtl_intel_eu_count(pp.deviceID, brand);
      }
      nvlog("vk: limits — image array layers %u, shared memory %u B, workgroup %ux%ux%u (%u invocations), SMs %u, ssbo align %zu B (device %llu)",
            g_lim.maxImageArrayLayers, g_lim.maxComputeSharedMemorySize, g_lim.maxComputeWorkGroupSize[0], g_lim.maxComputeWorkGroupSize[1],
            g_lim.maxComputeWorkGroupSize[2], g_lim.maxComputeWorkGroupInvocations, g_sm_count,
            g_ssbo_align, (unsigned long long)g_lim.minStorageBufferOffsetAlignment); }
    pvkGetPhysicalDeviceMemoryProperties(g_pdev, &g_memp);
    g_has_sysmem_type = nvmtl_memp_has_non_device_local(&g_memp);

    uint32_t qn = 0; pvkGetPhysicalDeviceQueueFamilyProperties(g_pdev, &qn, NULL);
    VkQueueFamilyProperties qf[16]; if (qn > 16) qn = 16; pvkGetPhysicalDeviceQueueFamilyProperties(g_pdev, &qn, qf);
    for (uint32_t i = 0; i < qn; i++)
        if ((qf[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) && (qf[i].queueFlags & VK_QUEUE_COMPUTE_BIT)) { g_qfam = i; g_qsparse = (qf[i].queueFlags & VK_QUEUE_SPARSE_BINDING_BIT) != 0; break; }
    if (g_qfam == UINT32_MAX) { nvlog("vk: no graphics+compute queue family"); return -1; }
    g_timestamp_bits = qf[g_qfam].timestampValidBits;

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qci = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, g_qfam, 1, &prio };

    static const char *kWant[24] = { "VK_EXT_extended_dynamic_state3", "VK_EXT_depth_clip_enable", "VK_EXT_memory_budget",
                                    "VK_KHR_acceleration_structure", "VK_KHR_ray_query", "VK_KHR_deferred_host_operations",
                                    "VK_EXT_external_memory_host",
                                    "VK_EXT_image_drm_format_modifier",
                                    "VK_KHR_external_memory_fd",
                                    "VK_EXT_mutable_descriptor_type", "VK_KHR_cooperative_matrix", "VK_EXT_calibrated_timestamps", "VK_EXT_sample_locations", "VK_KHR_pipeline_executable_properties",
                                    "VK_EXT_provoking_vertex", "VK_KHR_vertex_attribute_divisor", "VK_KHR_global_priority", "VK_EXT_global_priority",
                                    "VK_KHR_maintenance5", "VK_KHR_pipeline_binary", "VK_EXT_attachment_feedback_loop_layout",
                                    "VK_EXT_shader_stencil_export" /* [[stencil]] */, "VK_EXT_fragment_shader_interlock" /* [[raster_order_group]] */,
                                    "VK_KHR_fragment_shader_barycentric" /* [[barycentric_coord]] */ };
    const char *exts[24]; uint32_t next = 0; int have[24] = {0};
    uint32_t na = 0;
    if (pvkEnumerateDeviceExtensionProperties &&
        pvkEnumerateDeviceExtensionProperties(g_pdev, NULL, &na, NULL) == VK_SUCCESS && na) {
        VkExtensionProperties *props = calloc(na, sizeof *props);
        if (props && pvkEnumerateDeviceExtensionProperties(g_pdev, NULL, &na, props) == VK_SUCCESS) {
            for (uint32_t i = 0; i < na; i++)
                for (int w = 0; w < 24; w++)
                    if (!have[w] && !strcmp(props[i].extensionName, kWant[w])) have[w] = 1;
            for (int w = 0; w < 24; w++) {
                /* Prefer VK_KHR_global_priority; enable VK_EXT_global_priority only as fallback */
                if (w == 17 && have[16]) continue;
                if (have[w]) exts[next++] = kWant[w];
            }
        }
        free(props);
    }
    /* Single-sample rendering uses its fixed center; only MSAA needs this extension. */
    if (have[12]) {
        PFN_vkGetPhysicalDeviceProperties2 props2 = (PFN_vkGetPhysicalDeviceProperties2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceProperties2");
        g_sample_props = (VkPhysicalDeviceSampleLocationsPropertiesEXT){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SAMPLE_LOCATIONS_PROPERTIES_EXT };
        VkPhysicalDeviceProperties2 pp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &g_sample_props };
        if (props2) props2(g_pdev, &pp);
        g_sample_locations = props2 && g_lim.maxPushConstantsSize >= NVMTL_SAMPLE_POSITION_OFFSET + NVMTL_SAMPLE_POSITION_BYTES && g_sample_props.variableSampleLocations &&
            g_sample_props.maxSampleLocationGridSize.width >= 1 && g_sample_props.maxSampleLocationGridSize.height >= 1 &&
            (g_sample_props.sampleLocationSampleCounts & (VK_SAMPLE_COUNT_2_BIT | VK_SAMPLE_COUNT_4_BIT | VK_SAMPLE_COUNT_8_BIT)) == (VK_SAMPLE_COUNT_2_BIT | VK_SAMPLE_COUNT_4_BIT | VK_SAMPLE_COUNT_8_BIT) && g_sample_props.sampleLocationSubPixelBits == 4 &&
            g_sample_props.sampleLocationCoordinateRange[0] <= 0 && g_sample_props.sampleLocationCoordinateRange[1] >= 0.9375f;
    }
    g_dyn3 = have[0]; g_budget_ext = have[2]; g_rt = have[3] && have[4] && have[5];
    g_host_import = have[6];
    g_linmod = have[7];
    g_extfd = have[8];
    { const char *e = getenv("NVMTL_PSTAT"); g_pstat = have[13] && e && *e == '1'; }
    VkPhysicalDeviceMutableDescriptorTypeFeaturesEXT qm = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MUTABLE_DESCRIPTOR_TYPE_FEATURES_EXT };
    if (have[9] && !getenv("NVMTL_NO_TEXBUF")) {
        PFN_vkGetPhysicalDeviceFeatures2 get = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceFeatures2 features = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &qm };
        if (get) get(g_pdev, &features);
    }
    g_mutable = qm.mutableDescriptorType == VK_TRUE;
    nvlog("vk: par3 VK_EXT_mutable_descriptor_type %s — texture buffers %s", have[9] ? "present" : "ABSENT",
          g_mutable ? "ON (mutable texture/storage bands)" : have[9] ? "OFF (disabled or unsupported)" : "OFF");
    nvlog("vk: VK_EXT_image_drm_format_modifier %s - a buffer texture's row pitch is %s", have[7] ? "present" : "ABSENT",
          have[7] ? "the app's own bytesPerRow (explicit DRM linear layout)" : "what LINEAR tiling picks; any other bytesPerRow is refused");
    nvlog("vk: VK_EXT_memory_budget %s — VRAM budget is %s", have[2] ? "present" : "ABSENT", have[2] ? "MEASURED" : "estimated at 70 %% of the card");
    nvlog("vk: %s %s · %s %s", kWant[0], have[0] ? "present" : "ABSENT", kWant[1], have[1] ? "present" : "ABSENT");
    VkPhysicalDeviceRayQueryFeaturesKHR rqf = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_QUERY_FEATURES_KHR, NULL, VK_TRUE };
    VkPhysicalDeviceAccelerationStructureFeaturesKHR asf = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_FEATURES_KHR, &rqf,
                                                            VK_TRUE, VK_FALSE, VK_FALSE, VK_FALSE, VK_TRUE };
    VkPhysicalDeviceVulkan12Features v12 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, g_rt ? (void *)&asf : NULL };
    v12.bufferDeviceAddress = VK_TRUE;
    VkPhysicalDeviceVulkan11Features v11 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &v12 };
    VkPhysicalDeviceCooperativeMatrixFeaturesKHR cmf = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR };
    static VkPhysicalDeviceMutableDescriptorTypeFeaturesEXT mdf;
    if (g_mutable) { mdf = (VkPhysicalDeviceMutableDescriptorTypeFeaturesEXT){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MUTABLE_DESCRIPTOR_TYPE_FEATURES_EXT, v12.pNext, VK_TRUE }; v12.pNext = &mdf; }
    static VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHR pef;
    if (g_pstat) { pef = (VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHR){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_EXECUTABLE_PROPERTIES_FEATURES_KHR, v12.pNext, VK_TRUE }; v12.pNext = &pef; }
    static VkPhysicalDeviceMaintenance5FeaturesKHR m5f;
    static VkPhysicalDevicePipelineBinaryFeaturesKHR pbf;
    static VkDevicePipelineBinaryInternalCacheControlKHR pbic;
    static VkPhysicalDeviceAttachmentFeedbackLoopLayoutFeaturesEXT aflf;
    if (have[20]) {
        PFN_vkGetPhysicalDeviceFeatures2 gpf_fl = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceAttachmentFeedbackLoopLayoutFeaturesEXT qaf = {
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ATTACHMENT_FEEDBACK_LOOP_LAYOUT_FEATURES_EXT, NULL, VK_FALSE };
        VkPhysicalDeviceFeatures2 qf2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &qaf };
        if (gpf_fl) gpf_fl(g_pdev, &qf2);
        if (qaf.attachmentFeedbackLoopLayout) {
            g_feedback_loop = 1;
            aflf = (VkPhysicalDeviceAttachmentFeedbackLoopLayoutFeaturesEXT){
                VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ATTACHMENT_FEEDBACK_LOOP_LAYOUT_FEATURES_EXT, v12.pNext, VK_TRUE };
            v12.pNext = &aflf;
        }
    }
    static VkPhysicalDeviceFragmentShaderInterlockFeaturesEXT fsi;
    if (have[22]) {
        PFN_vkGetPhysicalDeviceFeatures2 get = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceFragmentShaderInterlockFeaturesEXT q = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FRAGMENT_SHADER_INTERLOCK_FEATURES_EXT };
        VkPhysicalDeviceFeatures2 features = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &q };
        if (get) get(g_pdev, &features);
        g_raster_order = q.fragmentShaderPixelInterlock == VK_TRUE;
        if (g_raster_order) {
            fsi = (VkPhysicalDeviceFragmentShaderInterlockFeaturesEXT){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FRAGMENT_SHADER_INTERLOCK_FEATURES_EXT, v12.pNext };
            fsi.fragmentShaderPixelInterlock = VK_TRUE;
            v12.pNext = &fsi;
        }
    }
    static VkPhysicalDeviceFragmentShaderBarycentricFeaturesKHR fsb;
    if (have[23]) {
        PFN_vkGetPhysicalDeviceFeatures2 get = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceFragmentShaderBarycentricFeaturesKHR q = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FRAGMENT_SHADER_BARYCENTRIC_FEATURES_KHR };
        VkPhysicalDeviceFeatures2 features = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &q };
        if (get) get(g_pdev, &features);
        g_barycentric = q.fragmentShaderBarycentric == VK_TRUE;
        if (g_barycentric) {
            fsb = (VkPhysicalDeviceFragmentShaderBarycentricFeaturesKHR){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FRAGMENT_SHADER_BARYCENTRIC_FEATURES_KHR, v12.pNext, VK_TRUE };
            v12.pNext = &fsb;
        }
    }
    if (have[18] || have[19]) {
        PFN_vkGetPhysicalDeviceFeatures2 gpf_r59 = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceMaintenance5FeaturesKHR qm5 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MAINTENANCE_5_FEATURES_KHR, NULL, VK_FALSE };
        VkPhysicalDevicePipelineBinaryFeaturesKHR qpb = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_BINARY_FEATURES_KHR, have[18] ? (void *)&qm5 : NULL, VK_FALSE };
        VkPhysicalDeviceFeatures2 qf2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, have[19] ? (void *)&qpb : (void *)&qm5 };
        if (gpf_r59) gpf_r59(g_pdev, &qf2);
        if (have[18] && qm5.maintenance5) {
            g_maint5 = 1;
            m5f = (VkPhysicalDeviceMaintenance5FeaturesKHR){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MAINTENANCE_5_FEATURES_KHR, v12.pNext, VK_TRUE };
            v12.pNext = &m5f;
        }
        if (have[19] && qpb.pipelineBinaries) {
            g_pipeline_binary = 1;
            pbf = (VkPhysicalDevicePipelineBinaryFeaturesKHR){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_BINARY_FEATURES_KHR, v12.pNext, VK_TRUE };
            v12.pNext = &pbf;
            VkPhysicalDevicePipelineBinaryPropertiesKHR pbp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_BINARY_PROPERTIES_KHR };
            VkPhysicalDeviceProperties2 pp2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &pbp };
            if (pvkGetPhysicalDeviceProperties2) pvkGetPhysicalDeviceProperties2(g_pdev, &pp2);
            if (nvmtl_fscache_active() && pbp.pipelineBinaryInternalCacheControl) {
                pbic = (VkDevicePipelineBinaryInternalCacheControlKHR){
                    VK_STRUCTURE_TYPE_DEVICE_PIPELINE_BINARY_INTERNAL_CACHE_CONTROL_KHR, v12.pNext, VK_TRUE };
                v12.pNext = &pbic;
            }
        }
    }
    VkPhysicalDeviceExtendedDynamicState3FeaturesEXT dyn3 = {
        VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_3_FEATURES_EXT, &v11 };
    dyn3.extendedDynamicState3PolygonMode = VK_TRUE;
    static VkPhysicalDeviceProvokingVertexFeaturesEXT pvf;
    if (g_dyn3) {
        PFN_vkGetPhysicalDeviceFeatures2 gpf = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceProvokingVertexFeaturesEXT qpv = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROVOKING_VERTEX_FEATURES_EXT };
        VkPhysicalDeviceExtendedDynamicState3FeaturesEXT q3 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_3_FEATURES_EXT, have[14] ? &qpv : NULL };
        VkPhysicalDeviceFeatures2 qf2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &q3 };
        if (gpf) gpf(g_pdev, &qf2);
        g_clip = qf2.features.depthClamp && q3.extendedDynamicState3DepthClampEnable;
        g_provoking = have[14] && qpv.provokingVertexLast && q3.extendedDynamicState3ProvokingVertexMode;
        if (g_provoking) {
            dyn3.extendedDynamicState3ProvokingVertexMode = VK_TRUE;
            pvf = (VkPhysicalDeviceProvokingVertexFeaturesEXT){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROVOKING_VERTEX_FEATURES_EXT, dyn3.pNext, VK_TRUE, VK_FALSE };
            dyn3.pNext = &pvf;
        }
    }
    if (g_clip) dyn3.extendedDynamicState3DepthClampEnable = VK_TRUE;
    /* MTLVertexStepFunctionPerInstance with a stepRate other than 1 is a binding divisor; Metal's base instance is
       Vulkan's firstInstance, so non-zero first instances must work with it too. */
    static VkPhysicalDeviceVertexAttributeDivisorFeaturesKHR divf;
    if (have[15]) {
        PFN_vkGetPhysicalDeviceFeatures2 gpf = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        PFN_vkGetPhysicalDeviceProperties2 gpp = (PFN_vkGetPhysicalDeviceProperties2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceProperties2");
        VkPhysicalDeviceVertexAttributeDivisorFeaturesKHR qd = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VERTEX_ATTRIBUTE_DIVISOR_FEATURES_KHR };
        VkPhysicalDeviceFeatures2 qf2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &qd };
        VkPhysicalDeviceVertexAttributeDivisorPropertiesKHR dp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VERTEX_ATTRIBUTE_DIVISOR_PROPERTIES_KHR };
        VkPhysicalDeviceProperties2 pp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &dp };
        if (gpf && gpp) { gpf(g_pdev, &qf2); gpp(g_pdev, &pp); }
        g_divisor = qd.vertexAttributeInstanceRateDivisor && dp.supportsNonZeroFirstInstance;
        g_max_divisor = dp.maxVertexAttribDivisor;
        if (g_divisor) {
            divf = (VkPhysicalDeviceVertexAttributeDivisorFeaturesKHR){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VERTEX_ATTRIBUTE_DIVISOR_FEATURES_KHR,
                                                                        v12.pNext, VK_TRUE, VK_FALSE };
            v12.pNext = &divf;
        }
    }
    nvlog("vk: vertex step rates %s", g_divisor ? "ON (binding divisors)" : "OFF - per-instance data steps once per instance");
    {
        PFN_vkGetPhysicalDeviceFeatures2 gpf2 = (PFN_vkGetPhysicalDeviceFeatures2)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFeatures2");
        VkPhysicalDeviceVulkan12Features q12 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES };
        VkPhysicalDeviceCooperativeMatrixFeaturesKHR qcm = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR };
        VkPhysicalDeviceVulkan11Features q11 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, have[10] ? (void *)&qcm : NULL };
        q12.pNext = &q11;
        VkPhysicalDeviceFeatures2 f2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &q12 };
        if (gpf2) gpf2(g_pdev, &f2);
        v12.shaderFloat16 = q12.shaderFloat16;
        v12.shaderInt8 = q12.shaderInt8;
        v12.storageBuffer8BitAccess = q12.storageBuffer8BitAccess;
        g_storage8 = q12.storageBuffer8BitAccess;
        g_draw_parameters = q11.shaderDrawParameters;
        v12.vulkanMemoryModel = q12.vulkanMemoryModel;
        v12.vulkanMemoryModelDeviceScope = q12.vulkanMemoryModelDeviceScope;
        v11.storageBuffer16BitAccess = q11.storageBuffer16BitAccess;
        v11.uniformAndStorageBuffer16BitAccess = q11.uniformAndStorageBuffer16BitAccess;
        v11.shaderDrawParameters = q11.shaderDrawParameters;  /* [[base_vertex]] / [[base_instance]] (Blender 4.2) */
        g_float16 = q12.shaderFloat16 == VK_TRUE;
        g_vulkan_memory_model = q12.vulkanMemoryModel == VK_TRUE;
        g_vulkan_memory_device_scope = q12.vulkanMemoryModelDeviceScope == VK_TRUE;
        g_storage16 = q11.storageBuffer16BitAccess == VK_TRUE;
        g_uniform_storage16 = q11.uniformAndStorageBuffer16BitAccess == VK_TRUE;
        if (pvkGetPhysicalDeviceProperties2) {
            VkPhysicalDeviceSubgroupProperties sgp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES, NULL };
            VkPhysicalDeviceProperties2 sp2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &sgp };
            pvkGetPhysicalDeviceProperties2(g_pdev, &sp2);
            const VkSubgroupFeatureFlags needOps = VK_SUBGROUP_FEATURE_SHUFFLE_BIT | VK_SUBGROUP_FEATURE_SHUFFLE_RELATIVE_BIT;
            const VkShaderStageFlags needStg = VK_SHADER_STAGE_FRAGMENT_BIT | VK_SHADER_STAGE_COMPUTE_BIT;
            g_simd_shuffle = ((sgp.supportedOperations & needOps) == needOps && (sgp.supportedStages & needStg) == needStg) ? 1 : 0;
            static VkPhysicalDeviceSubgroupSizeControlFeatures ssc;
            ssc = (VkPhysicalDeviceSubgroupSizeControlFeatures){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_SIZE_CONTROL_FEATURES };
            VkPhysicalDeviceSubgroupSizeControlProperties ssp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_SIZE_CONTROL_PROPERTIES };
            VkPhysicalDeviceFeatures2 sf = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &ssc };
            VkPhysicalDeviceProperties2 sp3 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &ssp };
            if (gpf2) gpf2(g_pdev, &sf);
            pvkGetPhysicalDeviceProperties2(g_pdev, &sp3);
            g_simd32 = ssc.subgroupSizeControl && (ssp.requiredSubgroupSizeStages & VK_SHADER_STAGE_COMPUTE_BIT) &&
                       ssp.minSubgroupSize <= 32 && ssp.maxSubgroupSize >= 32;
            if (g_simd32) { ssc.pNext = v12.pNext; v12.pNext = &ssc; }
            nvlog("vk: SIMD-group kernels %s", g_simd32 ? "always run 32 wide" : "run at the width Vulkan picks - wrong results possible");
        }
        unsigned tile_mask = 0;
        VkPhysicalDeviceCooperativeMatrixPropertiesKHR cp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_PROPERTIES_KHR };
        if (have[10] && pvkGetPhysicalDeviceProperties2) {
            VkPhysicalDeviceProperties2 p2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &cp };
            pvkGetPhysicalDeviceProperties2(g_pdev, &p2);
            PFN_vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR get_tiles =
                (PFN_vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR");
            uint32_t count = 0;
            if (get_tiles && get_tiles(g_pdev, &count, NULL) == VK_SUCCESS && count) {
                VkCooperativeMatrixPropertiesKHR *tiles = calloc(count, sizeof *tiles);
                if (tiles) {
                    for (uint32_t i = 0; i < count; ++i) tiles[i].sType = VK_STRUCTURE_TYPE_COOPERATIVE_MATRIX_PROPERTIES_KHR;
                    if (get_tiles(g_pdev, &count, tiles) == VK_SUCCESS)
                        for (uint32_t i = 0; i < count; ++i) {
                            const VkCooperativeMatrixPropertiesKHR *t = &tiles[i];
                            if (t->MSize != 16 || t->NSize != 8 || (t->KSize != 8 && t->KSize != 16) ||
                                t->AType != VK_COMPONENT_TYPE_FLOAT16_KHR || t->BType != VK_COMPONENT_TYPE_FLOAT16_KHR ||
                                t->CType != t->ResultType || (t->CType != VK_COMPONENT_TYPE_FLOAT16_KHR && t->CType != VK_COMPONENT_TYPE_FLOAT32_KHR) ||
                                t->scope != VK_SCOPE_SUBGROUP_KHR || t->saturatingAccumulation) continue;
                            unsigned bit = (t->KSize == 16 ? 2u : 0u) + (t->CType == VK_COMPONENT_TYPE_FLOAT32_KHR ? 1u : 0u);
                            tile_mask |= 1u << bit;
                        }
                    free(tiles);
                }
            }
        }
        g_coop_matrix = have[10] && qcm.cooperativeMatrix && g_float16 && g_vulkan_memory_model &&
                        (cp.cooperativeMatrixSupportedStages & VK_SHADER_STAGE_COMPUTE_BIT) && tile_mask == 15;
        if (g_coop_matrix) { cmf.cooperativeMatrix = VK_TRUE; cmf.pNext = v12.pNext; v12.pNext = &cmf; }
        nvlog("vk: cooperative matrix %d, half arithmetic %d, storage16 %d/%d, Vulkan memory model %d/%d, tiles 0x%x",
              g_coop_matrix, g_float16, g_storage16, g_uniform_storage16, g_vulkan_memory_model, g_vulkan_memory_device_scope, tile_mask);
        v12.shaderBufferInt64Atomics = q12.shaderBufferInt64Atomics;
        v12.shaderSharedInt64Atomics = q12.shaderSharedInt64Atomics;
        g_atomic64_buffer = q12.shaderBufferInt64Atomics == VK_TRUE;
        g_atomic64_shared = q12.shaderSharedInt64Atomics == VK_TRUE;
        nvlog("vk: integer atomic64 buffer %d, shared %d", g_atomic64_buffer, g_atomic64_shared);
        v12.hostQueryReset = q12.hostQueryReset;
        g_host_query_reset = q12.hostQueryReset == VK_TRUE;
        v12.samplerMirrorClampToEdge = q12.samplerMirrorClampToEdge;
        g_sampler_mirror_clamp = q12.samplerMirrorClampToEdge == VK_TRUE;
        v12.samplerFilterMinmax = q12.samplerFilterMinmax; g_sampler_minmax = q12.samplerFilterMinmax == VK_TRUE;
        v12.scalarBlockLayout = q12.scalarBlockLayout; g_scalar_layout = q12.scalarBlockLayout == VK_TRUE;
        v12.shaderOutputLayer = q12.shaderOutputLayer; v12.shaderOutputViewportIndex = q12.shaderOutputViewportIndex;
        nvlog("vk: par1 shaderOutputLayer %d, shaderOutputViewportIndex %d", q12.shaderOutputLayer, q12.shaderOutputViewportIndex);
        v12.shaderStorageImageArrayNonUniformIndexing = q12.shaderStorageImageArrayNonUniformIndexing;   // array<texture, access::write>
        g_texel_dynamic = v12.shaderStorageTexelBufferArrayDynamicIndexing = q12.shaderStorageTexelBufferArrayDynamicIndexing;
        g_texel_nonuniform = v12.shaderStorageTexelBufferArrayNonUniformIndexing = q12.shaderStorageTexelBufferArrayNonUniformIndexing;
        const char *off = getenv("NVMTL_NO_BINDLESS");
        g_bindless = gpf2 && !(off && *off == '1') && q12.descriptorIndexing && q12.runtimeDescriptorArray &&
                     q12.shaderSampledImageArrayNonUniformIndexing && q12.descriptorBindingPartiallyBound &&
                     q12.descriptorBindingSampledImageUpdateAfterBind && q12.descriptorBindingUpdateUnusedWhilePending;
        if (g_bindless) {
            v12.descriptorIndexing = v12.runtimeDescriptorArray = v12.shaderSampledImageArrayNonUniformIndexing = VK_TRUE;
            v12.descriptorBindingPartiallyBound = v12.descriptorBindingSampledImageUpdateAfterBind = VK_TRUE;
            v12.descriptorBindingUpdateUnusedWhilePending = VK_TRUE;
            g_heap_features = g_mutable && q12.descriptorBindingStorageImageUpdateAfterBind &&
                q12.descriptorBindingUniformTexelBufferUpdateAfterBind && q12.descriptorBindingStorageTexelBufferUpdateAfterBind &&
                q12.shaderStorageImageArrayNonUniformIndexing && q12.shaderUniformTexelBufferArrayNonUniformIndexing &&
                q12.shaderStorageTexelBufferArrayNonUniformIndexing && q12.shaderUniformTexelBufferArrayDynamicIndexing &&
                q12.shaderStorageTexelBufferArrayDynamicIndexing && f2.features.shaderStorageImageArrayDynamicIndexing;
            if (g_heap_features) {
                v12.descriptorBindingStorageImageUpdateAfterBind = VK_TRUE;
                v12.descriptorBindingUniformTexelBufferUpdateAfterBind = v12.descriptorBindingStorageTexelBufferUpdateAfterBind = VK_TRUE;
                v12.shaderUniformTexelBufferArrayNonUniformIndexing = v12.shaderUniformTexelBufferArrayDynamicIndexing = VK_TRUE;
            }
        }
        nvlog("vk: descriptor indexing %s - bindless textures %s", g_bindless ? "present" : (off && *off == '1') ? "DISABLED by NVMTL_NO_BINDLESS" : "ABSENT",
              g_bindless ? "ON (set 2)" : "OFF");
    }
    VkPhysicalDeviceFeatures supported; pvkGetPhysicalDeviceFeatures(g_pdev, &supported);
    if (!supported.shaderInt64) { nvlog("vk: 64-bit shader addresses unavailable"); return -1; }
    VkPhysicalDeviceFeatures enabled = {0}; enabled.shaderInt64 = VK_TRUE;
    g_resource_min_lod = enabled.shaderResourceMinLod = supported.shaderResourceMinLod;
    g_storage_extended = enabled.shaderStorageImageExtendedFormats = supported.shaderStorageImageExtendedFormats;
    g_storage_read_untyped = enabled.shaderStorageImageReadWithoutFormat = supported.shaderStorageImageReadWithoutFormat;
    g_storage_write_untyped = enabled.shaderStorageImageWriteWithoutFormat = supported.shaderStorageImageWriteWithoutFormat;
    enabled.sampleRateShading = supported.sampleRateShading;
    enabled.fillModeNonSolid = supported.fillModeNonSolid;
    enabled.depthClamp = g_clip;
    enabled.depthBiasClamp = supported.depthBiasClamp;
    enabled.occlusionQueryPrecise = supported.occlusionQueryPrecise;
    g_occlusion_precise = supported.occlusionQueryPrecise == VK_TRUE;
    enabled.samplerAnisotropy = supported.samplerAnisotropy;
    enabled.shaderStorageImageArrayDynamicIndexing = supported.shaderStorageImageArrayDynamicIndexing;
    enabled.imageCubeArray = supported.imageCubeArray;   // texturecube_array storage writes / sampled cube arrays (ImageCubeArray, SampledCubeArray)
    // Metal apps read past buffer ends and Apple GPUs tolerate it; on NVK an unchecked load off the end of a
    // mapping is an MMU FAULT_PTE that kills the channel (WoW at the login screen). Bounds-checked buffer and
    // vertex-fetch access turns those reads into zeros instead.
    enabled.robustBufferAccess = supported.robustBufferAccess;
    g_robust_buffer = enabled.robustBufferAccess == VK_TRUE;
    nvlog("vk: robustBufferAccess %s", supported.robustBufferAccess ? "ON (out-of-range buffer reads return zeros)" : "ABSENT - out-of-range buffer reads can fault the channel");
    g_sampler_anisotropy = supported.samplerAnisotropy == VK_TRUE;
    nvlog("vk: sampler anisotropy %d (max %g), mirror-clamp-to-edge %d", g_sampler_anisotropy,
          (double)g_lim.maxSamplerAnisotropy, g_sampler_mirror_clamp);
    enabled.tessellationShader = supported.tessellationShader; g_tess = supported.tessellationShader == VK_TRUE;
    enabled.vertexPipelineStoresAndAtomics = supported.vertexPipelineStoresAndAtomics;
    enabled.fragmentStoresAndAtomics = supported.fragmentStoresAndAtomics;
    enabled.drawIndirectFirstInstance = supported.drawIndirectFirstInstance;
    enabled.independentBlend = supported.independentBlend; g_indep = supported.independentBlend == VK_TRUE;
    enabled.logicOp = supported.logicOp; g_logic_op = supported.logicOp == VK_TRUE;
    enabled.alphaToOne = supported.alphaToOne; g_a2one = supported.alphaToOne == VK_TRUE;
    enabled.dualSrcBlend = supported.dualSrcBlend; g_dual = supported.dualSrcBlend == VK_TRUE;
    enabled.wideLines = supported.wideLines; g_wide = supported.wideLines == VK_TRUE;
    enabled.multiViewport = !nvmtl_vk_is_windowserver() && supported.multiViewport && v12.shaderOutputViewportIndex &&
                            g_lim.maxViewports >= 2 && pp.apiVersion >= VK_API_VERSION_1_3;
    nvlog("vk: sel1 wideLines %s (range %g..%g)", g_wide ? "AVAILABLE" : "ABSENT", (double)g_lim.lineWidthRange[0], (double)g_lim.lineWidthRange[1]);
    nvlog("vk: par2 dualSrcBlend %s", g_dual ? "AVAILABLE" : "ABSENT");
    if (pnvk_sparse && pnvk_sparse() == 1 && supported.sparseBinding) { enabled.sparseBinding = VK_TRUE; g_sparse = 1; }
    nvlog("vk: alphaToCoverage always, alphaToOne %s", g_a2one ? "AVAILABLE" : "ABSENT");
    nvlog("vk: tessellation %s, vertex-stage stores %s", g_tess ? "AVAILABLE" : "ABSENT", supported.vertexPipelineStoresAndAtomics ? "on" : "off");
    VkDeviceQueueGlobalPriorityCreateInfoKHR qgp = {
        VK_STRUCTURE_TYPE_DEVICE_QUEUE_GLOBAL_PRIORITY_CREATE_INFO_KHR, NULL, VK_QUEUE_GLOBAL_PRIORITY_MEDIUM_KHR };
    const char *noprio = getenv("NVMTL_NO_QUEUE_PRIO");
    const char *prog = getprogname();
    const int is_ws = prog && !strcmp(prog, "WindowServer");
    if (have[16] || have[17]) {
        const int prioTier = nvmtl_select_queue_global_priority_v2(
            nvmtl_vk_vendor(), prog, is_ws, noprio, getenv("NVMTL_WS_HIGH_PRIO"));
        if (prioTier > 0) {
            qgp.globalPriority = prioTier == 3 ? VK_QUEUE_GLOBAL_PRIORITY_HIGH_KHR
                               : prioTier == 2 ? VK_QUEUE_GLOBAL_PRIORITY_MEDIUM_KHR
                                               : VK_QUEUE_GLOBAL_PRIORITY_LOW_KHR;
            qci.pNext = &qgp;
        }
    }
    VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, g_dyn3 ? (const void *)&dyn3 : (const void *)&v11, 0,
                               1, &qci, 0, NULL, next, next ? exts : NULL, &enabled };
    VkResult dev_rc = pvkCreateDevice(g_pdev, &dci, NULL, &g_dev);
    if (dev_rc != VK_SUCCESS && qci.pNext && qgp.globalPriority == VK_QUEUE_GLOBAL_PRIORITY_HIGH_KHR) {
        qgp.globalPriority = VK_QUEUE_GLOBAL_PRIORITY_MEDIUM_KHR;
        dev_rc = pvkCreateDevice(g_pdev, &dci, NULL, &g_dev);
    }
    if (dev_rc != VK_SUCCESS && qci.pNext) {
        qci.pNext = NULL;
        dev_rc = pvkCreateDevice(g_pdev, &dci, NULL, &g_dev);
    }
    if (dev_rc != VK_SUCCESS && g_heap_features) {
        g_heap_features = 0;
        v12.descriptorBindingStorageImageUpdateAfterBind = VK_FALSE;
        v12.descriptorBindingUniformTexelBufferUpdateAfterBind = v12.descriptorBindingStorageTexelBufferUpdateAfterBind = VK_FALSE;
        v12.shaderUniformTexelBufferArrayNonUniformIndexing = v12.shaderUniformTexelBufferArrayDynamicIndexing = VK_FALSE;
        dev_rc = pvkCreateDevice(g_pdev, &dci, NULL, &g_dev);
    }
    VKCK(dev_rc, "vkCreateDevice");
    g_global_prio_active = !qci.pNext ? 0
                         : qgp.globalPriority == VK_QUEUE_GLOBAL_PRIORITY_HIGH_KHR ? 3
                         : qgp.globalPriority == VK_QUEUE_GLOBAL_PRIORITY_MEDIUM_KHR ? 2 : 1;
    nvlog("vk: global queue priority %s via %s (is_ws=%d, prog=%s)",
          g_global_prio_active == 0 ? "default"
          : g_global_prio_active == 3 ? "HIGH (GuC 1)"
          : g_global_prio_active == 2 ? "MEDIUM (GuC 2)" : "LOW (GuC 3)",
          have[16] ? "KHR" : have[17] ? "EXT" : "none", is_ws, prog ? prog : "?");
    DEVICE_FNS(LOAD_D)
    if (g_pstat) { p_pstat_props = (PFN_vkGetPipelineExecutablePropertiesKHR)pvkGetDeviceProcAddr(g_dev, "vkGetPipelineExecutablePropertiesKHR");
                   p_pstat_stats = (PFN_vkGetPipelineExecutableStatisticsKHR)pvkGetDeviceProcAddr(g_dev, "vkGetPipelineExecutableStatisticsKHR");
                   if (!p_pstat_props || !p_pstat_stats) g_pstat = 0;
                   nvlog("pstat: per-pipeline compile statistics %s", g_pstat ? "ON (NVMTL_PSTAT=1)" : "unavailable"); }
    { extern void nvmtl_bl_hook_destroy(void); nvmtl_bl_hook_destroy(); }
    if (g_sample_locations) {
        pvkCmdSetSampleLocationsEXT = (PFN_vkCmdSetSampleLocationsEXT)pvkGetDeviceProcAddr(g_dev, "vkCmdSetSampleLocationsEXT");
        if (!pvkCmdSetSampleLocationsEXT) g_sample_locations = 0;
    }
    if (g_sample_loader_unwrapped) {
        pnvk_sample_depth_contract = (VkResult (*)(VkDevice, uint32_t *, uint32_t *))
            pvkGetDeviceProcAddr(g_dev, "vkNVMTLGetSampleDepthContractV1");
        pnvk_sample_depth_image = (VkResult (*)(VkDevice, VkImage, uint32_t *))
            pvkGetDeviceProcAddr(g_dev, "vkNVMTLVerifySampleDepthImageV1");
        nvlog("vk: sample-depth loader diagnostic unique_handles=false; synchronization/core validation retained");
    }

    if (g_sample_locations && (!pnvk_sample_depth_contract || !pnvk_sample_depth_image ||
        pnvk_sample_depth_contract(g_dev, &g_sample_depth_flags, &g_sample_depth_counts) != VK_SUCCESS ||
        (g_sample_depth_flags & NVMTL_SAMPLE_DEPTH_CONTRACT_REQUIRED) != NVMTL_SAMPLE_DEPTH_CONTRACT_REQUIRED ||
        (g_sample_depth_counts & 0xf) != 0xf)) g_sample_locations = 0;
    nvlog("vk: sample locations backend %d; Metal capability pending native qualification", g_sample_locations);
    if (have[11] && g_timestamp_bits && g_timestamp_bits <= 64 &&
        isfinite(g_lim.timestampPeriod) && g_lim.timestampPeriod > 0) {
        PFN_vkGetPhysicalDeviceCalibrateableTimeDomainsEXT domains =
            (PFN_vkGetPhysicalDeviceCalibrateableTimeDomainsEXT)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceCalibrateableTimeDomainsEXT");
        uint32_t n = 0;
        if (domains && domains(g_pdev, &n, NULL) == VK_SUCCESS && n && n <= 16) {
            VkTimeDomainEXT list[16];
            if (domains(g_pdev, &n, list) == VK_SUCCESS) {
                for (uint32_t i = 0; i < n; ++i) if (list[i] == VK_TIME_DOMAIN_DEVICE_EXT)
                    pvkGetCalibratedTimestampsEXT = (PFN_vkGetCalibratedTimestampsEXT)
                        pvkGetDeviceProcAddr(g_dev, "vkGetCalibratedTimestampsEXT");
            }
        }
    }
    pvkCmdSetLineWidth = (PFN_vkCmdSetLineWidth)pvkGetDeviceProcAddr(g_dev, "vkCmdSetLineWidth");
    if (g_wide && !pvkCmdSetLineWidth) { nvlog("vk: sel1 vkCmdSetLineWidth missing - wide lines OFF"); g_wide = 0; }
    if (g_rt) {
#define LOAD_RT(f) p##f = (PFN_##f)pvkGetDeviceProcAddr(g_dev, #f);
        LOAD_RT(vkCreateAccelerationStructureKHR) LOAD_RT(vkDestroyAccelerationStructureKHR) LOAD_RT(vkGetAccelerationStructureBuildSizesKHR)
        LOAD_RT(vkCmdBuildAccelerationStructuresKHR) LOAD_RT(vkGetAccelerationStructureDeviceAddressKHR) LOAD_RT(vkCmdCopyAccelerationStructureKHR)
        if (!pvkCreateAccelerationStructureKHR || !pvkGetAccelerationStructureBuildSizesKHR || !pvkCmdBuildAccelerationStructuresKHR ||
            !pvkGetAccelerationStructureDeviceAddressKHR) { nvlog("vk: ray tracing entry points missing — ray tracing OFF"); g_rt = 0; }
    }
    nvlog("vk: ray tracing %s", g_rt ? "AVAILABLE (acceleration structures + ray queries on NVK's software BVH)" : "ABSENT on this NVK");
    if (g_host_import) {
        pvkGetMemoryHostPointerPropertiesEXT = (PFN_vkGetMemoryHostPointerPropertiesEXT)
            pvkGetDeviceProcAddr(g_dev, "vkGetMemoryHostPointerPropertiesEXT");
        VkPhysicalDeviceExternalMemoryHostPropertiesEXT hp = {
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_MEMORY_HOST_PROPERTIES_EXT, NULL, 0 };
        VkPhysicalDeviceProperties2 hp2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &hp };
        pvkGetPhysicalDeviceProperties2(g_pdev, &hp2);
        g_host_align = (size_t)hp.minImportedHostPointerAlignment;
        if (!pvkGetMemoryHostPointerPropertiesEXT || !g_host_align || (g_host_align & (g_host_align - 1))) {
            nvlog("vk: host-pointer import OFF — entry point %s, alignment %zu (must be a power of two)",
                  pvkGetMemoryHostPointerPropertiesEXT ? "present" : "MISSING", g_host_align);
            g_host_import = 0; g_host_align = 0;
        }
    }
    nvlog("vk: newBufferWithBytesNoCopy: %s", g_host_import
          ? "imports the caller's pages (VK_EXT_external_memory_host)" : "must COPY — no host-pointer import on this device");
    if (g_dyn3) {
        VkPhysicalDeviceExtendedDynamicState3PropertiesEXT p3 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_3_PROPERTIES_EXT };
        VkPhysicalDeviceProperties2 p2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &p3 };
        pvkGetPhysicalDeviceProperties2(g_pdev, &p2); g_topo_any = p3.dynamicPrimitiveTopologyUnrestricted ? 1 : 0;
    }
    nvlog("vk: G14 primitive topology is dynamic; points/lines on a triangle-class pipeline: %s", g_topo_any ? "yes" : "NO");
    if (g_dyn3) {
        pvkCmdSetPolygonModeEXT = (PFN_vkCmdSetPolygonModeEXT)pvkGetDeviceProcAddr(g_dev, "vkCmdSetPolygonModeEXT");
        if (!pvkCmdSetPolygonModeEXT) { nvlog("vk: the extension is enabled but vkCmdSetPolygonModeEXT is missing — fill mode stays static"); g_dyn3 = 0; }
    }
    if (g_provoking) {
        pvkCmdSetProvokingVertexModeEXT = (PFN_vkCmdSetProvokingVertexModeEXT)pvkGetDeviceProcAddr(g_dev, "vkCmdSetProvokingVertexModeEXT");
        if (!pvkCmdSetProvokingVertexModeEXT) g_provoking = 0;
    }
    nvlog("vk: provoking vertex %s", g_provoking ? "dynamic, first or last (Apple GL's setProvokingVertexMode:)" : "first only");
    if (g_clip) {
        pvkCmdSetDepthClampEnableEXT = (PFN_vkCmdSetDepthClampEnableEXT)pvkGetDeviceProcAddr(g_dev, "vkCmdSetDepthClampEnableEXT");
        if (!pvkCmdSetDepthClampEnableEXT) { nvlog("vk: vkCmdSetDepthClampEnableEXT is missing — depth clip mode stays static"); g_clip = 0; }
    }
    pvkCmdBindVertexBuffers2 = (PFN_vkCmdBindVertexBuffers2)pvkGetDeviceProcAddr(g_dev, "vkCmdBindVertexBuffers2");
    if (enabled.multiViewport) {
        pvkCmdSetViewportWithCount = (PFN_vkCmdSetViewportWithCount)pvkGetDeviceProcAddr(g_dev, "vkCmdSetViewportWithCount");
        pvkCmdSetScissorWithCount = (PFN_vkCmdSetScissorWithCount)pvkGetDeviceProcAddr(g_dev, "vkCmdSetScissorWithCount");
        if (pvkCmdSetViewportWithCount && pvkCmdSetScissorWithCount) {
            g_multi_viewport = 1;
            g_max_viewports = g_lim.maxViewports > NVMTL_MAX_VIEWPORTS ? NVMTL_MAX_VIEWPORTS : g_lim.maxViewports;
        }
    }
    nvlog("vk: multiViewport %s (maxViewports %u, cap %u)", g_multi_viewport ? "ON (dynamic count)" : "OFF (single viewport)",
          g_lim.maxViewports, g_max_viewports);
    pvkCreateRenderPass2 = (PFN_vkCreateRenderPass2)pvkGetDeviceProcAddr(g_dev, "vkCreateRenderPass2");
    pvkCreatePipelineCache = (PFN_vkCreatePipelineCache)pvkGetDeviceProcAddr(g_dev, "vkCreatePipelineCache");
    if (g_pipeline_binary) {
        pvkCreatePipelineBinariesKHR = (PFN_vkCreatePipelineBinariesKHR)pvkGetDeviceProcAddr(g_dev, "vkCreatePipelineBinariesKHR");
        pvkDestroyPipelineBinaryKHR = (PFN_vkDestroyPipelineBinaryKHR)pvkGetDeviceProcAddr(g_dev, "vkDestroyPipelineBinaryKHR");
        pvkGetPipelineKeyKHR = (PFN_vkGetPipelineKeyKHR)pvkGetDeviceProcAddr(g_dev, "vkGetPipelineKeyKHR");
        pvkGetPipelineBinaryDataKHR = (PFN_vkGetPipelineBinaryDataKHR)pvkGetDeviceProcAddr(g_dev, "vkGetPipelineBinaryDataKHR");
        pvkReleaseCapturedPipelineDataKHR = (PFN_vkReleaseCapturedPipelineDataKHR)pvkGetDeviceProcAddr(g_dev, "vkReleaseCapturedPipelineDataKHR");
        if (!pvkCreatePipelineBinariesKHR || !pvkDestroyPipelineBinaryKHR ||
            !pvkGetPipelineBinaryDataKHR || !pvkReleaseCapturedPipelineDataKHR)
            g_pipeline_binary = 0;
    }
    nvlog("vk: r59 maintenance5=%d pipeline_binary=%d fscache=%d", g_maint5, g_pipeline_binary, nvmtl_fscache_active());
    pvkCreateBufferView = (PFN_vkCreateBufferView)pvkGetDeviceProcAddr(g_dev, "vkCreateBufferView");
    pvkDestroyBufferView = (PFN_vkDestroyBufferView)pvkGetDeviceProcAddr(g_dev, "vkDestroyBufferView");
    { VkPhysicalDeviceDepthStencilResolveProperties dsp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DEPTH_STENCIL_RESOLVE_PROPERTIES };
      VkPhysicalDeviceProperties2 pp2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &dsp };
      pvkGetPhysicalDeviceProperties2(g_pdev, &pp2);
      g_dsr_depth_modes = dsp.supportedDepthResolveModes; g_dsr_stencil_modes = dsp.supportedStencilResolveModes;
      g_dsr_indep = dsp.independentResolve; g_dsr_indep_none = dsp.independentResolveNone;
      nvlog("vk: par1 vkCreateRenderPass2 %s; depth resolve modes 0x%x, stencil 0x%x, independent %u/%u", pvkCreateRenderPass2 ? "loaded" : "ABSENT",
            g_dsr_depth_modes, g_dsr_stencil_modes, g_dsr_indep, g_dsr_indep_none); }
    nvlog("vk: apps-dyn dynamic vertex strides (vkCmdBindVertexBuffers2): %s", pvkCmdBindVertexBuffers2 ? "yes" : "NO — MTLBufferLayoutStrideDynamic pipelines are refused");
    pvkGetDeviceQueue(g_dev, g_qfam, 0, &g_queue);

    atomic_store_explicit(&g_was_up, 1, memory_order_release);
    atomic_store_explicit(&g_state, 1, memory_order_release);
    nvlog("vk: UP in this Metal process — \"%s\" api %u.%u.%u, queue family %u", g_name,
          VK_VERSION_MAJOR(pp.apiVersion), VK_VERSION_MINOR(pp.apiVersion), VK_VERSION_PATCH(pp.apiVersion), g_qfam);
    return 0;
}
static pthread_mutex_t g_vk_init_lock = PTHREAD_MUTEX_INITIALIZER;
int nvmtl_vk_init(void) {
    int st = atomic_load_explicit(&g_state, memory_order_acquire);
    if (st == 1) return 0;
    if (st == -1) return -1;
    pthread_mutex_lock(&g_vk_init_lock);
    st = atomic_load_explicit(&g_state, memory_order_acquire);
    if (st == 0) {
        int rc = nvmtl_vk_initialize();
        if (rc == 0) {
            st = atomic_load_explicit(&g_state, memory_order_acquire);
        } else if (rc < 0) {
            atomic_store_explicit(&g_state, -1, memory_order_release);
            st = -1;
        }
        /* rc > 0 means deferred (vendor unresolved): leave g_state == 0 for retry. */
    }
    pthread_mutex_unlock(&g_vk_init_lock);
    return st == 1 ? 0 : -1;
}
int nvmtl_vk_device_removed(void)
{
    return atomic_load_explicit(&g_state, memory_order_acquire) == -1
        && atomic_load_explicit(&g_was_up, memory_order_acquire) != 0;
}
size_t nvmtl_vk_ssbo_align(void) { return g_ssbo_align; }
int nvmtl_vk_robust_buffer(void) { return g_robust_buffer; }
uint32_t nvmtl_vk_pci_device_id(void) {
    if (atomic_load_explicit(&g_state, memory_order_acquire) == 0) (void)nvmtl_vk_init();
    return g_pci_device_id;
}
void nvmtl_vk_mesa_uuid(uint8_t out[16]) {
    if (!out) return;
    if (atomic_load_explicit(&g_state, memory_order_acquire) == 0) {
        if (!nvmtl_extract_macho_uuid_file(NVMTL_ICD_LIB, out)) {
            (void)nvmtl_vk_init();
            memcpy(out, g_mesa_uuid, 16);
        }
        return;
    }
    memcpy(out, g_mesa_uuid, 16);
}
int nvmtl_vk_pipeline_binary_active(void) { return atomic_load_explicit(&g_state, memory_order_acquire) == 1 && g_pipeline_binary; }
int nvmtl_vk_maint5_active(void) { return atomic_load_explicit(&g_state, memory_order_acquire) == 1 && g_maint5; }
const char *nvmtl_vk_device_name(void) { return atomic_load_explicit(&g_state, memory_order_acquire) == 1 ? g_name : "(vulkan down)"; }
static bool nvmtl_vk_device_opened(uint16_t vendor)
{
    return atomic_load_explicit(&g_state, memory_order_acquire) == 1 && nvmtl_vk_vendor() == vendor;
}
void nvmtl_vk_limits(uint32_t *layers, uint32_t *shared_bytes, uint32_t wg[3], uint32_t *wg_inv, uint32_t *sm) {
    int up = (atomic_load_explicit(&g_state, memory_order_acquire) == 1) || (nvmtl_vk_init() == 0);
    if (layers) *layers = up ? g_lim.maxImageArrayLayers : 0;
    if (shared_bytes) *shared_bytes = up ? g_lim.maxComputeSharedMemorySize : 0;
    if (wg) { wg[0] = up ? g_lim.maxComputeWorkGroupSize[0] : 0; wg[1] = up ? g_lim.maxComputeWorkGroupSize[1] : 0; wg[2] = up ? g_lim.maxComputeWorkGroupSize[2] : 0; }
    if (wg_inv) *wg_inv = up ? g_lim.maxComputeWorkGroupInvocations : 0;
    if (sm) *sm = up ? g_sm_count : 0;
}

void nvmtl_vk_pubcaps(uint32_t *color_samples, uint32_t *depth_samples, uint64_t *max_storage_range, uint64_t *linear_align) {
    int up = (atomic_load_explicit(&g_state, memory_order_acquire) == 1) || (nvmtl_vk_init() == 0);
    if (color_samples) *color_samples = up ? (uint32_t)(g_lim.framebufferColorSampleCounts & g_lim.sampledImageColorSampleCounts) : 0;
    if (depth_samples) *depth_samples = up ? (uint32_t)(g_lim.framebufferDepthSampleCounts & g_lim.sampledImageDepthSampleCounts) : 0;
    if (max_storage_range) *max_storage_range = up ? (uint64_t)g_lim.maxStorageBufferRange : 0;
    if (linear_align) {
        uint64_t a = up ? (uint64_t)g_lim.optimalBufferCopyRowPitchAlignment : 0;
        uint64_t t = up ? (uint64_t)g_lim.minTexelBufferOffsetAlignment : 0;
        *linear_align = a > t ? a : t;
    }
}

uint64_t nvmtl_vk_max_buffer_size(void) {
    int up = (atomic_load_explicit(&g_state, memory_order_acquire) == 1) || (nvmtl_vk_init() == 0);
    return up ? (g_max_buffer_size ? g_max_buffer_size : (uint64_t)g_lim.maxStorageBufferRange) : 0;
}

static int memtype(uint32_t bits, VkMemoryPropertyFlags want)
{
    if (want & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)
        for (uint32_t i = 0; i < g_memp.memoryTypeCount; i++)
            if ((bits & (1u << i)) && (g_memp.memoryTypes[i].propertyFlags & want) == want
                && !(g_memp.memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) return (int)i;
    for (uint32_t i = 0; i < g_memp.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (g_memp.memoryTypes[i].propertyFlags & want) == want) return (int)i;
    return -1;
}

#define NVMTL_POOL_BLOCK (32u << 20)
#define NVMTL_POOL_MAX   (4u << 20)
#define NVMTL_POOL_KEEP  2
static int nvmtl_vk_is_windowserver(void)
{
    static int cached = -1;
    if (cached < 0) {
        const char *me = getprogname();
        cached = (geteuid() == 88) || (me && strcmp(me, "WindowServer") == 0);
    }
    return cached;
}
static size_t nvmtl_pool_block_bytes(void)
{
    if (g_has_sysmem_type) return NVMTL_POOL_BLOCK;
    static size_t cached;
    if (!cached) {
        const char *e = getenv("NVMTL_UMA_POOL_BLOCK_MB");
        long long mb = (e && *e) ? atoll(e) : (nvmtl_vk_is_windowserver() ? 32 : 16);
        if (mb < 2) mb = 2;
        if (mb > 64) mb = 64;
        cached = (size_t)mb << 20;
    }
    return cached;
}
static size_t nvmtl_pool_max_bytes(void)
{
    return NVMTL_POOL_MAX;
}
static uint32_t nvmtl_pool_keep_empty(void)
{
    return (g_has_sysmem_type || nvmtl_vk_is_windowserver()) ? NVMTL_POOL_KEEP : 1u;   // with 0, an app whose last small buffer goes and comes back maps a new block each time (5 ms)
}
static size_t g_bar1_bytes; static int g_bar1_off;
static int bar1_on(void)
{
    static int env = -1;
    if (env < 0) { const char *e = getenv("NVMTL_SHARED_VRAM"); env = e && e[0] == '1';
        if (!env) nvlog("vk: shared-in-VRAM off - Shared stays in system RAM at every size (batch 56 default; NVMTL_SHARED_VRAM=1 opts in)"); }
    return env;
}
static int bar1_memtype(uint32_t bits, VkDeviceSize size)
{
    if (g_bar1_off) return -1;
    if (!bar1_on()) { g_bar1_off = 1; return -1; }
    const VkMemoryPropertyFlags want = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    for (uint32_t i = 0; i < g_memp.memoryTypeCount; i++) {
        if (!(bits & (1u << i)) || (g_memp.memoryTypes[i].propertyFlags & want) != want) continue;
        VkDeviceSize heap = g_memp.memoryHeaps[g_memp.memoryTypes[i].heapIndex].size;
        VkDeviceSize budget = heap > (256ull << 20) ? heap - (256ull << 20) : 0;
        { static long long cap = -2; if (cap == -2) { const char *e = getenv("NVMTL_SHARED_VRAM_BUDGET_MB"); cap = (e && *e) ? atoll(e) : -1; }
          if (cap >= 0 && ((VkDeviceSize)cap << 20) < budget) budget = (VkDeviceSize)cap << 20; }
        { static int said; if (!said++) nvlog("vk: shared-in-VRAM: memory type %u flags 0x%x heap %u of %llu MB, budget %llu MB",
              i, g_memp.memoryTypes[i].propertyFlags, g_memp.memoryTypes[i].heapIndex, (unsigned long long)(heap >> 20), (unsigned long long)(budget >> 20)); }
        if (g_bar1_bytes + size > budget) { static int full; if (!full++) nvlog("vk: shared-in-VRAM budget full (%zu + %llu > %llu bytes) - system RAM from here", g_bar1_bytes, (unsigned long long)size, (unsigned long long)budget); return -1; }
        return (int)i;
    }
    { static int said; if (!said++) nvlog("vk: shared-in-VRAM: no DEVICE_LOCAL|HOST_VISIBLE|HOST_COHERENT type in bits 0x%x", bits); }
    return -1;
}
static int  pool_buffer_create(size_t size, nvk_buffer *out);
static int  pool_buffer_create_in(int vram, size_t size, nvk_buffer *out);
static int  vpool_on(void);
static void pool_buffer_release(nvk_buffer *b);
static int  ipool_image_bind(VkImage img, const VkMemoryRequirements *mr, nvk_image *out);
static void ipool_image_release(nvk_image *i);
#define NVMTL_BUFPARK_N     32
#define NVMTL_BUFPARK_BYTES (256ull << 20)
#define NVMTL_BUFPARK_MAX1  (64ull << 20)
static uint64_t nvmtl_bpark_max_bytes(void)
{
    static long long cached = -1;
    if (cached < 0) {
        const char *e = getenv("NVMTL_BUFPARK_MB");
        if (e && *e) {
            long long mb = atoll(e);
            if (mb < 0) mb = 0;
            if (mb > 512) mb = 512;
            cached = mb << 20;
        } else {
            cached = (g_has_sysmem_type || nvmtl_vk_is_windowserver())
                ? (long long)NVMTL_BUFPARK_BYTES : (long long)(48ull << 20);
        }
    }
    return (uint64_t)cached;
}
static pthread_mutex_t g_bpark_lock = PTHREAD_MUTEX_INITIALIZER;
static nvk_buffer g_bpark[NVMTL_BUFPARK_N];
static unsigned g_bpark_n;
static uint64_t g_bpark_bytes;
static _Atomic uint64_t g_bpark_parked, g_bpark_reused, g_bpark_evicted, g_bpark_drained;
static int bpark_on(void)
{
    static int on = -1;
    if (on < 0) { on = !getenv("NVMTL_NO_BUFREUSE");
        nvlog("buffer park: %s (NVMTL_NO_BUFREUSE=%s)", on ? "a dead MTLBuffer's memory is reused by the next create of its exact size and placement"
              : "OFF - every dead buffer is freed", getenv("NVMTL_NO_BUFREUSE") ?: "unset"); }
    return on;
}
static int bpark_kind(const nvk_buffer *b) { return b->bar1 ? 2 : b->map ? 1 : 0; }
static void bpark_census(const char *what)
{
    const uint64_t n = atomic_load(&g_bpark_parked) + atomic_load(&g_bpark_reused);
    if (n & (n - 1)) return;
    nvlog("buffer park (%s): %llu parked, %llu reused, %llu evicted, %llu drained; %u held, %llu bytes", what,
          (unsigned long long)atomic_load(&g_bpark_parked), (unsigned long long)atomic_load(&g_bpark_reused),
          (unsigned long long)atomic_load(&g_bpark_evicted), (unsigned long long)atomic_load(&g_bpark_drained),
          g_bpark_n, (unsigned long long)g_bpark_bytes);
}
static void bpark_free(nvk_buffer *b)
{
    pvkDestroyBuffer(g_dev, (VkBuffer)b->buf, NULL);
    if (b->map && pvkUnmapMemory) pvkUnmapMemory(g_dev, (VkDeviceMemory)b->mem);
    if (b->bar1) g_bar1_bytes -= b->alloc;
    pvkFreeMemory(g_dev, (VkDeviceMemory)b->mem, NULL);
    __atomic_sub_fetch(&g_alloc_bytes, b->alloc, __ATOMIC_RELAXED);
    if (b->imported) __atomic_sub_fetch(&g_imported_bytes, b->alloc, __ATOMIC_RELAXED);
    memset(b, 0, sizeof *b);
}
// <wtl> WindowServer asks for linear views that run up to a few KB past a page-rounded buffer (Apple's GPUs just read
// on); on Intel such buffers get a spare page that views may use, so those views are not refused
static size_t buftex_slack(size_t size)
{
    static int on = -1;
    if (on < 0) on = nvmtl_vk_vendor() == 0x8086 && !getenv("NVMTL_NO_BUFTEX_SLACK");
    return on && size >= 16384 && size <= SIZE_MAX - 4096 && size + 4096 <= g_max_buffer_size && !(size & 4095) ? 4096 : 0;
}
static size_t buftex_room(const nvk_buffer *b) { return !b->imported && !b->sparse && b->alloc > b->size ? b->alloc : b->size; }
// </wtl>
static int bpark_take(size_t size, int host_visible, nvk_buffer *out)
{
    if (!bpark_on()) return -1;
    const int want = host_visible == 2 ? 2 : host_visible ? 1 : 0;
    int hit = -1; nvk_buffer got;
    pthread_mutex_lock(&g_bpark_lock);
    for (unsigned k = g_bpark_n; k-- > 0; ) {
        const int kind = bpark_kind(&g_bpark[k]);
        if (g_bpark[k].size == size && (kind == want || (want == 2 && kind == 1 && g_bar1_off))) { hit = (int)k; break; } }
    if (hit >= 0) {
        got = g_bpark[hit]; g_bpark_bytes -= got.alloc;
        memmove(&g_bpark[hit], &g_bpark[hit + 1], (g_bpark_n - (unsigned)hit - 1) * sizeof got); g_bpark_n--;
    }
    pthread_mutex_unlock(&g_bpark_lock);
    if (hit < 0) return -1;
    *out = got; g_buf_made++;
    atomic_fetch_add(&g_bpark_reused, 1); bpark_census("reuse");
    return 0;
}
static void bpark_drain_private(void)
{
    nvk_buffer out[NVMTL_BUFPARK_N]; unsigned nout = 0;
    pthread_mutex_lock(&g_bpark_lock);
    unsigned w = 0;
    for (unsigned k = 0; k < g_bpark_n; k++) {
        if (bpark_kind(&g_bpark[k]) == 0) { g_bpark_bytes -= g_bpark[k].alloc; out[nout++] = g_bpark[k]; }
        else g_bpark[w++] = g_bpark[k]; }
    g_bpark_n = w;
    pthread_mutex_unlock(&g_bpark_lock);
    for (unsigned k = 0; k < nout; k++) bpark_free(&out[k]);
    if (nout) { atomic_fetch_add(&g_bpark_drained, nout);
        nvlog("buffer park: VRAM wall refused - drained %u parked Private buffers", nout); }
}
void nvmtl_vk_bpark_drain_all(void)
{
    if (g_state != 1) return;
    nvk_buffer out[NVMTL_BUFPARK_N]; unsigned nout = 0;
    pthread_mutex_lock(&g_bpark_lock);
    if (g_bpark_n) {
        nout = g_bpark_n;
        memcpy(out, g_bpark, nout * sizeof out[0]);
        g_bpark_n = 0;
        g_bpark_bytes = 0;
    }
    pthread_mutex_unlock(&g_bpark_lock);
    for (unsigned k = 0; k < nout; k++) bpark_free(&out[k]);
    if (nout) { atomic_fetch_add(&g_bpark_drained, nout);
        nvlog("buffer park: UMA pressure - drained %u parked buffers", nout); }
}
static uint64_t nvmtl_vk_uma_owned_bytes(void);
static int nvmtl_vk_uma_admit(uint64_t want, int allow_pool_rt_drain);
static int nvmtl_vk_buffer_create_body(size_t size, int host_visible, nvk_buffer *out);
static pthread_mutex_t nvmtl_submit_mutex;
static uint64_t g_res3_made, g_res3_madesys, g_res3_off, g_res3_on, g_res3_off_b, g_res3_on_b;
void nvmtl_vk_res3_stats(uint64_t out[6]) { out[0] = g_res3_made; out[1] = g_res3_madesys; out[2] = g_res3_off; out[3] = g_res3_on;
    out[4] = g_res3_off_b >> 20; out[5] = g_res3_on_b >> 20; }
static int nvmtl_vk_sparse_on(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_NO_SPARSE_BUF"), *r = getenv("NVMTL_NO_RES2");
        on = g_sparse && g_qsparse && !(e && e[0] == '1') && !(r && r[0] == '1');
        nvlog("residency (res3): Private buffers >= 1 MiB %s (NVK sparse bind %s, queue sparse %s, NVMTL_NO_SPARSE_BUF=%s)",
              on ? "get a STABLE GPU address whose memory pages" : "as before (fixed memory)",
              g_sparse ? "present" : "ABSENT", g_qsparse ? "yes" : "no", e ? e : "unset");
    }
    return on;
}
static int nvmtl_vk_sparse_bind(VkBuffer b, int unbind_first, VkDeviceMemory mem, VkDeviceSize size)
{
    VkSparseMemoryBind mb[2]; uint32_t n = 0;
    if (unbind_first) mb[n++] = (VkSparseMemoryBind){ 0, size, VK_NULL_HANDLE, 0, 0 };
    if (mem) mb[n++] = (VkSparseMemoryBind){ 0, size, mem, 0, 0 };
    VkSparseBufferMemoryBindInfo bbi = { b, n, mb };
    VkBindSparseInfo bsi = { VK_STRUCTURE_TYPE_BIND_SPARSE_INFO, NULL, 0, NULL, 1, &bbi, 0, NULL, 0, NULL, 0, NULL };
    VkFenceCreateInfo fci = { VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, NULL, 0 }; VkFence f = VK_NULL_HANDLE;
    if (pvkCreateFence(g_dev, &fci, NULL, &f) != VK_SUCCESS) return -1;
    pthread_mutex_lock(&nvmtl_submit_mutex);
    VkResult r = g_state == 1 ? pvkQueueBindSparse(g_queue, 1, &bsi, f) : VK_ERROR_DEVICE_LOST;
    pthread_mutex_unlock(&nvmtl_submit_mutex);
    if (r == VK_SUCCESS) r = pvkWaitForFences(g_dev, 1, &f, VK_TRUE, 5000000000ull);
    pvkDestroyFence(g_dev, f, NULL);
    if (r != VK_SUCCESS) nvlog("residency (res3): vkQueueBindSparse(%s%s, %llu MB) -> %d", unbind_first ? "unbind + " : "",
                               mem ? "bind" : "nothing", (unsigned long long)(size >> 20), r);
    return r == VK_SUCCESS ? 0 : -1;
}
static int nvmtl_vk_sysmem_type(uint32_t bits)
{
    for (uint32_t k = 0; k < g_memp.memoryTypeCount; k++)
        if ((bits & (1u << k)) && !(g_memp.memoryTypes[k].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) return (int)k;
    return -1;
}
static int nvmtl_vk_buffer_create_sparse(size_t size, nvk_buffer *out)
{
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, VK_BUFFER_CREATE_SPARSE_BINDING_BIT, size,
        VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_VERTEX_BUFFER_BIT |
        VK_BUFFER_USAGE_INDEX_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT |
        VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | NVMTL_RT_BUFFER_USAGE,
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer b = VK_NULL_HANDLE;
    if (pvkCreateBuffer(g_dev, &bci, NULL, &b) != VK_SUCCESS) return -1;
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, b, &mr);
    if (!g_has_sysmem_type && !nvmtl_vk_uma_admit(mr.size, 1)) {
        pvkDestroyBuffer(g_dev, b, NULL);
        g_buf_vram_refused++;
        return -1;
    }
    uint64_t bfree = 0, bbud = 0, bused = 0; int bmeas = 0;
    int sys = nvmtl_vk_vram_wall(mr.size, &bfree, &bbud, &bused, &bmeas);
    VkMemoryAllocateFlagsInfo mafi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, NULL, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &mafi, mr.size, 0 };
    VkDeviceMemory m = VK_NULL_HANDLE; VkResult ar = VK_ERROR_OUT_OF_DEVICE_MEMORY;
    if (!sys) { int mt = memtype(mr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
                if (mt >= 0) { mai.memoryTypeIndex = (uint32_t)mt; ar = pvkAllocateMemory(g_dev, &mai, NULL, &m); } }
    if (ar != VK_SUCCESS) { int mt = nvmtl_vk_sysmem_type(mr.memoryTypeBits); sys = 1;
                            if (mt >= 0) { mai.memoryTypeIndex = (uint32_t)mt; ar = pvkAllocateMemory(g_dev, &mai, NULL, &m); } }
    if (ar != VK_SUCCESS || nvmtl_vk_sparse_bind(b, 0, m, mr.size)) {
        if (m) pvkFreeMemory(g_dev, m, NULL);
        pvkDestroyBuffer(g_dev, b, NULL);
        static unsigned n; if (n++ < 4) nvlog("residency (res3): a %zu-byte stable-address buffer was refused (alloc %d) - the old path", size, ar);
        return -1;
    }
    out->buf = b; out->mem = m; out->size = size; out->alloc = mr.size; out->sparse = 1; out->sysmem = sys;
    __atomic_add_fetch(&g_alloc_bytes, mr.size, __ATOMIC_RELAXED); g_buf_made++; g_res3_made++;
    if (!sys) nvmtl_vk_budget_charge(mr.size);
    else { g_res3_madesys++; g_buf_vram_refused++;
           nvlog("vk: private buffer of %zu bytes REFUSED VRAM (our soft gate) -> system memory under a stable address (res3): %llu MB free, "
                 "heapUsage %llu of budget %llu MB, %llu refused so far", size, (unsigned long long)(bfree >> 20),
                 (unsigned long long)(bused >> 20), (unsigned long long)(bbud >> 20), (unsigned long long)g_buf_vram_refused); }
    return 0;
}

int nvmtl_vk_buffer_create(size_t size, int host_visible, nvk_buffer *out)
{
    const uint64_t t0 = nvmtl_perf_now();
    nvk_buffer pending = {0};
    const int r = nvmtl_vk_buffer_create_body(size, host_visible, &pending);
    if (r) {
        if (pending.buf) pvkDestroyBuffer(g_dev, (VkBuffer)pending.buf, NULL);
        if (pending.mem) {
            if (pending.map) pvkUnmapMemory(g_dev, (VkDeviceMemory)pending.mem);
            pvkFreeMemory(g_dev, (VkDeviceMemory)pending.mem, NULL);
            if (!host_visible) g_budget_stale = 1;
        }
        memset(out, 0, sizeof *out);
    } else {
        if (!pending.gpu_addr && pending.buf) pending.gpu_addr = nvmtl_vk_buffer_address(&pending);
        *out = pending;
    }
    nvmtl_perf_note(r == 0 && out->pool ? NVP_BUFPOOL : NVP_BUFNEW, t0, size);
    return r;
}
static int nvmtl_vk_buffer_create_body(size_t size, int host_visible, nvk_buffer *out)
{
    if (nvmtl_vk_init()) return -1;
    const size_t pool_max = nvmtl_pool_max_bytes();
    memset(out, 0, sizeof *out); out->size = size;
    if (host_visible == 2 && size <= pool_max && vpool_on() && pool_buffer_create_in(1, size, out) == 0) return 0;
    memset(out, 0, sizeof *out); out->size = size;
    if (host_visible && size <= pool_max && pool_buffer_create(size, out) == 0) return 0;
    memset(out, 0, sizeof *out); out->size = size;
    if (bpark_take(size, host_visible, out) == 0) return 0;
    memset(out, 0, sizeof *out); out->size = size;
    if (!host_visible && size >= (1u << 20) && nvmtl_vk_sparse_on() && nvmtl_vk_buffer_create_sparse(size, out) == 0) return 0;
    memset(out, 0, sizeof *out); out->size = size;
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, size + buftex_slack(size),
        VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_VERTEX_BUFFER_BIT |
        VK_BUFFER_USAGE_INDEX_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT |
        VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | NVMTL_RT_BUFFER_USAGE,
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VKCK(nvmtl_opaque_CreateBuffer(g_dev, &bci, NULL, &out->buf), "vkCreateBuffer");
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, out->buf, &mr);
    int mt = memtype(mr.memoryTypeBits, host_visible
        ? (VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) : VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if (mt < 0) { nvlog("vk: no memory type for buffer (host_visible=%d)", host_visible); return -1; }
    if (!g_has_sysmem_type && !nvmtl_vk_uma_admit(mr.size, 1)) {
        g_buf_vram_refused++;
        nvlog("vk: UMA cap (%llu MB) refused %s buffer of %zu bytes (owned %llu MB, imported %llu MB)",
              (unsigned long long)(nvmtl_vk_uma_alloc_cap_bytes() >> 20),
              host_visible ? "shared" : "private", size,
              (unsigned long long)(nvmtl_vk_uma_owned_bytes() >> 20),
              (unsigned long long)(((uint64_t)__atomic_load_n(&g_imported_bytes, __ATOMIC_RELAXED)) >> 20));
        return -1;
    }
    if (host_visible == 2 && size > pool_max) { int bt = bar1_memtype(mr.memoryTypeBits, mr.size); if (bt >= 0) {
        VkMemoryAllocateFlagsInfo bf = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, NULL, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
        VkMemoryAllocateInfo bi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &bf, mr.size, (uint32_t)bt };
        VkDeviceMemory bm = VK_NULL_HANDLE; void *bp = NULL;
        VkResult r1 = pvkAllocateMemory(g_dev, &bi, NULL, &bm);
        VkResult r2 = r1 == VK_SUCCESS ? pvkMapMemory(g_dev, bm, 0, VK_WHOLE_SIZE, 0, &bp) : r1;
        VkResult r3 = r2 == VK_SUCCESS ? pvkBindBufferMemory(g_dev, out->buf, bm, 0) : r2;
        if (r3 == VK_SUCCESS) {
            out->mem = bm; out->map = bp; out->alloc = mr.size; out->bar1 = 1; out->mtype1 = bt + 1; __atomic_add_fetch(&g_alloc_bytes, mr.size, __ATOMIC_RELAXED); g_bar1_bytes += mr.size; g_buf_made++;
            { static int said; if (!said++) nvlog("vk: shared buffer of %zu bytes placed in VRAM through BAR1 (type %d)", size, bt); }
            return 0; }
        if (bp) pvkUnmapMemory(g_dev, bm);
        if (bm) pvkFreeMemory(g_dev, bm, NULL);
        g_bar1_off = 1;
        nvlog("vk: shared-in-VRAM REFUSED (alloc %d, map %d, bind %d) at %zu BAR bytes - system RAM for this process", r1, r2, r3, g_bar1_bytes); } }
    VkMemoryAllocateFlagsInfo mafi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, NULL,
                                       VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &mafi, mr.size, (uint32_t)mt };
    if (!host_visible) {
        uint64_t bbud = 0, bused = 0, bfree = 0; int bmeas = 0;
        int bgate = nvmtl_vk_vram_wall(mr.size, &bfree, &bbud, &bused, &bmeas);
        VkResult br = bgate ? VK_ERROR_OUT_OF_DEVICE_MEMORY
                            : nvmtl_opaque_AllocateMemory(g_dev, &mai, NULL, &out->mem);
        if (br != VK_SUCCESS && !bgate && !g_has_sysmem_type) {
            nvmtl_vk_bpark_drain_all();
            nvmtl_vk_rt_pool_drain();
            nvmtl_vk_async_stage_pool_drain();
            nvmtl_vk_pool_drain_empty();
            if (nvmtl_uma_reap_hook) nvmtl_uma_reap_hook();
            br = nvmtl_opaque_AllocateMemory(g_dev, &mai, NULL, &out->mem);
        }
        if (br != VK_SUCCESS) {
            g_buf_vram_refused++;
            bpark_drain_private();
            nvlog("vk: private buffer of %zu bytes REFUSED VRAM (%s) -> %d: %llu MB free, %llu MB headroom, "
                  "heapUsage %llu of budget %llu MB (%s), %llu buffers live, %llu refused so far "
                  "- the caller places it in system memory",
                  size, bgate ? "our soft gate" : "RM refused it", br,
                  (unsigned long long)(bfree >> 20), (unsigned long long)(NVMTL_VRAM_HEADROOM >> 20),
                  (unsigned long long)(bused >> 20), (unsigned long long)(bbud >> 20),
                  bmeas ? "measured" : "estimated",
                  (unsigned long long)(g_buf_made - g_buf_gone),
                  (unsigned long long)g_buf_vram_refused);
            return -1;
        }
    } else {
        VkResult hr = nvmtl_opaque_AllocateMemory(g_dev, &mai, NULL, &out->mem);
        if (hr != VK_SUCCESS && !g_has_sysmem_type) {
            nvmtl_vk_bpark_drain_all();
            nvmtl_vk_rt_pool_drain();
            nvmtl_vk_async_stage_pool_drain();
            nvmtl_vk_pool_drain_empty();
            if (nvmtl_uma_reap_hook) nvmtl_uma_reap_hook();
            hr = nvmtl_opaque_AllocateMemory(g_dev, &mai, NULL, &out->mem);
        }
        VKCK(hr, "vkAllocateMemory(buffer)");
    }
    out->alloc = mr.size; out->mtype1 = mt + 1;
    if (!host_visible) nvmtl_vk_budget_charge(mr.size);
    VKCK(pvkBindBufferMemory(g_dev, out->buf, out->mem, 0), "vkBindBufferMemory");
    if (host_visible) { VkResult mr_ = pvkMapMemory(g_dev, out->mem, 0, VK_WHOLE_SIZE, 0, &out->map); if (mr_ != VK_SUCCESS) {
        nvlog("vk: vkMapMemory -> %d with %llu buffers live (%llu made, %llu gone), %zu bytes allocated, memory type %d", mr_,
              (unsigned long long)(g_buf_made - g_buf_gone), (unsigned long long)g_buf_made, (unsigned long long)g_buf_gone, __atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED), mt);
        return -1; } }
    __atomic_add_fetch(&g_alloc_bytes, mr.size, __ATOMIC_RELAXED);
    g_buf_made++;
    if ((g_buf_made & 0xFFF) == 0) nvlog("buffer census: %llu made, %llu gone, %llu live, %zu bytes allocated; pool %llu blocks, %llu pooled live, %llu bytes in ranges",
        (unsigned long long)g_buf_made, (unsigned long long)g_buf_gone, (unsigned long long)(g_buf_made - g_buf_gone), __atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED),
        (unsigned long long)g_pool_blocks, (unsigned long long)g_pool_live, (unsigned long long)g_pool_bytes);
    { static int said[2]; if (!said[!!host_visible]) { said[!!host_visible] = 1;
        nvlog("vk: buffers (host_visible=%d) take memory type %d flags 0x%x heap %u", host_visible, mt,
              g_memp.memoryTypes[mt].propertyFlags, g_memp.memoryTypes[mt].heapIndex); } }
    return 0;
}

size_t nvmtl_vk_host_import_align(void) { return g_host_align; }
const char *nvmtl_image_ident(const void *addr, char *out, size_t n)
{
    Dl_info di;
    if (!out || !n) return "";
    snprintf(out, n, "?");
    if (!addr || !dladdr(addr, &di) || !di.dli_fbase) return out;
    const char *path = di.dli_fname ? di.dli_fname : "?";
    const struct mach_header_64 *mh = (const struct mach_header_64 *)di.dli_fbase;
    if (mh->magic != MH_MAGIC_64) { snprintf(out, n, "not-64-bit %s", path); return out; }
    const struct load_command *lc = (const struct load_command *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds && lc->cmdsize; i++, lc = (const struct load_command *)((const char *)lc + lc->cmdsize)) {
        if (lc->cmd != LC_UUID) continue;
        const uint8_t *u = ((const struct uuid_command *)lc)->uuid;
        snprintf(out, n, "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X %s", u[0], u[1], u[2], u[3], u[4], u[5],
                 u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15], path);
        return out;
    }
    snprintf(out, n, "no-uuid %s", path);
    return out;
}

// i915 holds userptr pages for writing, so a read-only range (constant data, a mapped file) fails at the next submit
// with EFAULT and ANV loses the device (N-284, WindowServer); such buffers are copied instead
static int nvmtl_range_writable(const void *ptr, size_t size)
{
    mach_vm_address_t a = (mach_vm_address_t)(uintptr_t)ptr, end = a + size;
    while (a < end) {
        mach_vm_address_t ra = a; mach_vm_size_t rs = 0; vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj = MACH_PORT_NULL;
        if (mach_vm_region(mach_task_self(), &ra, &rs, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS)
            return 0;
        if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
        if (ra > a || !(info.protection & VM_PROT_WRITE)) return 0;
        a = ra + rs;
    }
    return 1;
}

static int nvmtl_vk_buffer_import_host_ex(void *ptr, size_t size, nvk_buffer *out, int by_use);
int nvmtl_vk_buffer_import_host(void *ptr, size_t size, nvk_buffer *out) { return nvmtl_vk_buffer_import_host_ex(ptr, size, out, 0); }
// by_use: the memory of an IOSurface. Our Mesa lists it only with the command buffers that use it, not with every
// submission (i915 walks the whole list each time, 1.2 us for each living surface). What Mesa cannot see in a command
// buffer - a descriptor in the gpuResourceID heap, a buffer address - makes it list the memory always again, so the
// address is not read here; nvmtl_vk_buffer_address reads it when somebody asks. Another Mesa ignores the structure.
static int nvmtl_vk_buffer_import_host_ex(void *ptr, size_t size, nvk_buffer *out, int by_use)
{
    if (nvmtl_vk_init()) return -1;
    memset(out, 0, sizeof *out);
    if (!g_host_import || !pvkGetMemoryHostPointerPropertiesEXT || !g_host_align || (g_host_align & (g_host_align - 1)) || !ptr || !size) return -1;
    const size_t page_off = (size_t)((uintptr_t)ptr & (g_host_align - 1));
    void *page_base = (void *)((uintptr_t)ptr - page_off);
    if (size > SIZE_MAX - page_off || page_off + size > SIZE_MAX - (g_host_align - 1)) return -1;
    const size_t import_size = (page_off + size + (g_host_align - 1)) & ~(g_host_align - 1);
    if (!nvmtl_range_writable(page_base, import_size)) {
        static int said; if (said++ < 4) nvlog("vk: host-pointer import refused — %p (base %p +%zu, rounded %zu) is not all writable memory; that buffer is COPIED",
                                               ptr, page_base, page_off + size, import_size);
        return -1;
    }
    VkMemoryHostPointerPropertiesEXT mhp = { VK_STRUCTURE_TYPE_MEMORY_HOST_POINTER_PROPERTIES_EXT, NULL, 0 };
    if (pvkGetMemoryHostPointerPropertiesEXT(g_dev, VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT, page_base, &mhp) != VK_SUCCESS
        || !mhp.memoryTypeBits) { nvlog("vk: this pointer reports no importable memory type"); return -1; }
    out->size = size;
    VkExternalMemoryBufferCreateInfo emb = { VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, NULL,
                                             VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT };
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &emb, 0, size,
        VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_VERTEX_BUFFER_BIT |
        VK_BUFFER_USAGE_INDEX_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT |
        VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | NVMTL_RT_BUFFER_USAGE,
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    if (nvmtl_opaque_CreateBuffer(g_dev, &bci, NULL, &out->buf) != VK_SUCCESS) {
        nvlog("vk: vkCreateBuffer refused an external-memory buffer of %zu bytes", size); out->buf = NULL; return -1; }
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, (VkBuffer)out->buf, &mr);
    if (mr.alignment && (page_off % (size_t)mr.alignment) != 0) {
        static int said; if (!said++) nvlog("vk: host-pointer import refused — ptr %p (page offset 0x%zx) is not aligned to buffer requirement %llu; that buffer is COPIED",
                                            ptr, page_off, (unsigned long long)mr.alignment);
        pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); out->buf = NULL; return -1;
    }
    if (mr.size > (VkDeviceSize)(SIZE_MAX - page_off) || page_off + (size_t)mr.size > SIZE_MAX - (g_host_align - 1)) {
        pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); out->buf = NULL; return -1;
    }
    size_t alloc_size = (page_off + (size_t)mr.size + (g_host_align - 1)) & ~(g_host_align - 1);
    if (alloc_size < import_size) alloc_size = import_size;
    if (alloc_size > import_size && !nvmtl_range_writable(page_base, alloc_size)) {
        pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); out->buf = NULL; return -1;
    }
    int mt = memtype(mr.memoryTypeBits & mhp.memoryTypeBits,
                     VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    if (mt < 0) { nvlog("vk: no host-visible memory type is both importable and valid for this buffer");
                  pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); out->buf = NULL; return -1; }
    static const VkBaseInStructure listed = { (VkStructureType)1000999108 /* NVMTL_STRUCTURE_TYPE_MEMORY_LISTED_BY_USE, Mesa's anv_private.h */, NULL };
    VkMemoryAllocateFlagsInfo mafi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, by_use ? &listed : NULL,
                                       VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
    VkImportMemoryHostPointerInfoEXT imp = { VK_STRUCTURE_TYPE_IMPORT_MEMORY_HOST_POINTER_INFO_EXT, &mafi,
                                             VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT, page_base };
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &imp, alloc_size, (uint32_t)mt };
    const VkResult imported = nvmtl_opaque_AllocateMemory(g_dev, &mai, NULL, &out->mem);
    if (imported != VK_SUCCESS) {
        // result code, the alignment the driver demands and where this pointer sits in a page: #667 only had the pointer
        nvlog("vk: vkAllocateMemory refused the imported host pointer %p (base %p +0x%zx, %zu bytes, alloc %zu, memory type %d, VkResult %d, required alignment %zu)",
              ptr, page_base, page_off, size, alloc_size, mt, (int)imported, (size_t)g_host_align);
        pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); out->buf = NULL; out->mem = NULL; return -1; }
    if (pvkBindBufferMemory(g_dev, (VkBuffer)out->buf, (VkDeviceMemory)out->mem, (VkDeviceSize)page_off) != VK_SUCCESS) {
        nvlog("vk: vkBindBufferMemory refused the imported allocation");
        pvkFreeMemory(g_dev, (VkDeviceMemory)out->mem, NULL); pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL);
        out->buf = NULL; out->mem = NULL; return -1; }
    out->map = ptr; out->alloc = size; out->imported = 1; out->moff = page_off; out->mtype1 = mt + 1;
    if (!by_use) out->gpu_addr = nvmtl_vk_buffer_address(out);
    __atomic_add_fetch(&g_alloc_bytes, size, __ATOMIC_RELAXED);
    __atomic_add_fetch(&g_imported_bytes, size, __ATOMIC_RELAXED);
    g_buf_made++;
    { static int said; if (!said++) nvlog("vk: imported the caller's pages as device memory — %zu bytes (alloc %zu, page_off 0x%zx) at %p, memory type %d", size, alloc_size, page_off, ptr, mt); }
    return 0;
}

static pthread_key_t g_stage_key; static pthread_once_t g_stage_once = PTHREAD_ONCE_INIT;
static void nvmtl_stage_free(void *p) { nvk_buffer *b = p; nvmtl_vk_buffer_destroy(b); free(b); }
static void nvmtl_stage_key_make(void) { if (pthread_key_create(&g_stage_key, nvmtl_stage_free)) nvlog("stage: pthread_key_create FAILED"); }
static int nvmtl_vk_stage(nvk_queue *q, size_t size, nvk_buffer *out)
{
    (void)q; pthread_once(&g_stage_once, nvmtl_stage_key_make);
    nvk_buffer *s = pthread_getspecific(g_stage_key);
    if (!s) { s = calloc(1, sizeof *s); if (!s) return -1; if (pthread_setspecific(g_stage_key, s)) { free(s); nvlog("stage: pthread_setspecific FAILED"); return -1; } }
    if (s->buf && s->size >= size) { *out = *s; return 0; }
    nvmtl_vk_buffer_destroy(s); memset(s, 0, sizeof *s);
    if (nvmtl_vk_buffer_create(size, 1, s)) { memset(s, 0, sizeof *s); return -1; }
    *out = *s;
    return 0;
}

static void (*g_vk_fmt_props_fn)(VkPhysicalDevice, VkFormat, VkFormatProperties *);
static pthread_once_t g_vk_fmt_props_once = PTHREAD_ONCE_INIT;
static void nvmtl_vk_fmt_props_init(void)
{
    g_vk_fmt_props_fn = (void (*)(VkPhysicalDevice, VkFormat, VkFormatProperties *))
        pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFormatProperties");
    if (!g_vk_fmt_props_fn)
        nvlog("vk: vkGetPhysicalDeviceFormatProperties is missing — format capability probes disabled");
}

int nvmtl_vk_format_is_storage(uint32_t vkfmt)
{
    if (nvmtl_vk_init()) return 0;
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!g_vk_fmt_props_fn) return 0;
    VkFormatProperties fpz; memset(&fpz, 0, sizeof fpz); g_vk_fmt_props_fn(g_pdev, (VkFormat)vkfmt, &fpz);
    return (fpz.optimalTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT) != 0;
}
int nvmtl_vk_format_sampled_supported(uint32_t vkfmt)
{
    if (nvmtl_vk_init()) return 0;
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!g_vk_fmt_props_fn) return 0;
    VkFormatProperties fpz; memset(&fpz, 0, sizeof fpz); g_vk_fmt_props_fn(g_pdev, (VkFormat)vkfmt, &fpz);
    return (fpz.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT) != 0;
}
int nvmtl_vk_sampled_a8(int mipmapped)
{
    if (nvmtl_vk_init() || !g_maint5) return 0;
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!g_vk_fmt_props_fn) return 0;
    VkFormatProperties fp;
    g_vk_fmt_props_fn(g_pdev, VK_FORMAT_A8_UNORM_KHR, &fp);
    VkFormatFeatureFlags required = VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT | VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT |
                                    VK_FORMAT_FEATURE_TRANSFER_SRC_BIT | VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
    if (mipmapped) required |= VK_FORMAT_FEATURE_BLIT_SRC_BIT | VK_FORMAT_FEATURE_BLIT_DST_BIT;
    return (fp.optimalTilingFeatures & required) == required;
}
static int nvmtl_vk_format_color_supported(uint32_t vkfmt, VkImageTiling tiling)
{
    if (!g_inst || !g_pdev) return 1;
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!g_vk_fmt_props_fn) return 1;
    VkFormatProperties fpz; memset(&fpz, 0, sizeof fpz); g_vk_fmt_props_fn(g_pdev, (VkFormat)vkfmt, &fpz);
    VkFormatFeatureFlags feats = (tiling == VK_IMAGE_TILING_OPTIMAL) ? fpz.optimalTilingFeatures : fpz.linearTilingFeatures;
    return (feats & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT) != 0;
}
/* Integer attachments cannot blend: as in Vulkan, OpenGL and Direct3D their fragments are written unblended. */
static VkBool32 nvmtl_blend_on(const nvk_rt *rt, uint32_t i)
{
    if (!rt->blend[i].enabled) return VK_FALSE;
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!g_vk_fmt_props_fn) return VK_TRUE;
    VkFormatProperties fp; g_vk_fmt_props_fn(g_pdev, (VkFormat)rt->cfmt[i], &fp);
    return (fp.optimalTilingFeatures & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND_BIT) != 0;
}
static int nvmtl_colour_formats_supported(const nvk_rt *rt)
{
    for (uint32_t i = 0; i < rt->ncol; i++)
        if (rt->cfmt[i] && !nvmtl_vk_format_color_supported(rt->cfmt[i], VK_IMAGE_TILING_OPTIMAL)) {
            nvlog("pipeline REFUSED: colour attachment %u format %u cannot be rendered to", i, rt->cfmt[i]);
            return 0;
        }
    return 1;
}
static int nvmtl_vk_cube_compat(uint32_t mtl_type, uint32_t w, uint32_t h, uint32_t layers)
{ return mtl_type == 3 && w == h && w <= 0x8000 && layers >= 6; }
// Storage belongs to the image. Only the linear view may expose it to a shader.
uint32_t nvmtl_vk_storage_format(uint32_t fmt)
{
    if (fmt == VK_FORMAT_R8G8B8A8_SRGB) return VK_FORMAT_R8G8B8A8_UNORM;
    if (fmt == VK_FORMAT_B8G8R8A8_SRGB) return VK_FORMAT_B8G8R8A8_UNORM;
    return fmt;
}
static int nvmtl_vk_image_storage(int made_for, uint32_t fmt, uint32_t samples)
{
    return (made_for & NVMTL_IMAGE_STORAGE) && samples == 1 && nvmtl_vk_format_is_storage(nvmtl_vk_storage_format(fmt));
}

static uint32_t nvmtl_vk_srgb_pair(uint32_t f)
{
    switch (f) {
        case VK_FORMAT_R8_UNORM: return VK_FORMAT_R8_SRGB;                          case VK_FORMAT_R8_SRGB: return VK_FORMAT_R8_UNORM;
        case VK_FORMAT_R8G8_UNORM: return nvmtl_vk_format_sampled_supported(VK_FORMAT_R8G8_SRGB) ? VK_FORMAT_R8G8_SRGB : 0;
        case VK_FORMAT_R8G8_SRGB: return VK_FORMAT_R8G8_UNORM;
        case VK_FORMAT_R8G8B8A8_UNORM: return VK_FORMAT_R8G8B8A8_SRGB;              case VK_FORMAT_R8G8B8A8_SRGB: return VK_FORMAT_R8G8B8A8_UNORM;
        case VK_FORMAT_B8G8R8A8_UNORM: return VK_FORMAT_B8G8R8A8_SRGB;              case VK_FORMAT_B8G8R8A8_SRGB: return VK_FORMAT_B8G8R8A8_UNORM;
        case VK_FORMAT_A8B8G8R8_UNORM_PACK32: return VK_FORMAT_A8B8G8R8_SRGB_PACK32; case VK_FORMAT_A8B8G8R8_SRGB_PACK32: return VK_FORMAT_A8B8G8R8_UNORM_PACK32;
        default: return 0;
    }
}

/*
 * The formats a texture may be viewed as, grouped by bytes per pixel.
 *
 * Metal allows newTextureViewWithPixelFormat: between any two formats of the same size, for a
 * buffer-backed texture as much as for an ordinary one, and rejects a format of a different size.
 * An ordinary image here already carries every such view, because it is created with
 * VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT and no format list, which permits all compatible formats. A
 * buffer alias has to name its formats instead, since a DRM-format-modifier image that is mutable
 * is required to carry a VkImageFormatListCreateInfo. Naming only the format's sRGB counterpart
 * refused every other view Metal allows, which leaves a client that views a BGRA8Unorm surface as
 * RGBA8Unorm - screen capture does exactly that - with no texture at all.
 *
 * These are the uncompressed formats this driver maps a MTLPixelFormat to. A format it does not
 * map cannot be asked for, and a buffer alias of a block-compressed format is refused earlier.
 */
static const VkFormat nvmtl_vk_view1[] = {
    VK_FORMAT_R8_UNORM, VK_FORMAT_R8_SRGB, VK_FORMAT_R8_SNORM, VK_FORMAT_R8_UINT, VK_FORMAT_R8_SINT, VK_FORMAT_A8_UNORM_KHR,
};
static const VkFormat nvmtl_vk_view2[] = {
    VK_FORMAT_R16_UNORM, VK_FORMAT_R16_SNORM, VK_FORMAT_R16_UINT, VK_FORMAT_R16_SINT, VK_FORMAT_R16_SFLOAT,
    VK_FORMAT_R8G8_UNORM, VK_FORMAT_R8G8_SRGB, VK_FORMAT_R8G8_SNORM, VK_FORMAT_R8G8_UINT, VK_FORMAT_R8G8_SINT,
};
static const VkFormat nvmtl_vk_view4[] = {
    VK_FORMAT_R32_UINT, VK_FORMAT_R32_SINT, VK_FORMAT_R32_SFLOAT,
    VK_FORMAT_R16G16_UNORM, VK_FORMAT_R16G16_SNORM, VK_FORMAT_R16G16_UINT, VK_FORMAT_R16G16_SINT,
    VK_FORMAT_R16G16_SFLOAT,
    VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_R8G8B8A8_SRGB, VK_FORMAT_R8G8B8A8_SNORM,
    VK_FORMAT_R8G8B8A8_UINT, VK_FORMAT_R8G8B8A8_SINT,
    VK_FORMAT_B8G8R8A8_UNORM, VK_FORMAT_B8G8R8A8_SRGB,
    VK_FORMAT_A2B10G10R10_UNORM_PACK32, VK_FORMAT_A2B10G10R10_UINT_PACK32,
    VK_FORMAT_A2R10G10B10_UNORM_PACK32,
    VK_FORMAT_B10G11R11_UFLOAT_PACK32, VK_FORMAT_E5B9G9R9_UFLOAT_PACK32,
};
static const VkFormat nvmtl_vk_view8[] = {
    VK_FORMAT_R32G32_UINT, VK_FORMAT_R32G32_SINT, VK_FORMAT_R32G32_SFLOAT,
    VK_FORMAT_R16G16B16A16_UNORM, VK_FORMAT_R16G16B16A16_SNORM, VK_FORMAT_R16G16B16A16_UINT,
    VK_FORMAT_R16G16B16A16_SINT, VK_FORMAT_R16G16B16A16_SFLOAT,
};
static const VkFormat nvmtl_vk_view16[] = {
    VK_FORMAT_R32G32B32A32_UINT, VK_FORMAT_R32G32B32A32_SINT, VK_FORMAT_R32G32B32A32_SFLOAT,
};

/* The group a texture of this many bytes per pixel belongs to. The mask kept on an image is
   relative to the group its own size selects, so 32 bits is always enough for it. */
static uint32_t nvmtl_vk_view_group(uint32_t bpp, const VkFormat **out)
{
    switch (bpp) {
        case 1:  *out = nvmtl_vk_view1;  return (uint32_t)(sizeof nvmtl_vk_view1 / sizeof *nvmtl_vk_view1) - !g_maint5;
        case 2:  *out = nvmtl_vk_view2;  return (uint32_t)(sizeof nvmtl_vk_view2  / sizeof *nvmtl_vk_view2);
        case 4:  *out = nvmtl_vk_view4;  return (uint32_t)(sizeof nvmtl_vk_view4  / sizeof *nvmtl_vk_view4);
        case 8:  *out = nvmtl_vk_view8;  return (uint32_t)(sizeof nvmtl_vk_view8  / sizeof *nvmtl_vk_view8);
        case 16: *out = nvmtl_vk_view16; return (uint32_t)(sizeof nvmtl_vk_view16 / sizeof *nvmtl_vk_view16);
        default: *out = NULL; return 0;
    }
}

/* Every format named in an image's format list has to support what the image itself is used for:
   naming one that does not makes the whole vkCreateImage fail, which costs the texture rather than
   one view of it. */
static VkFormatFeatureFlags nvmtl_vk_usage_features(VkImageUsageFlags u)
{
    VkFormatFeatureFlags f = 0;
    if (u & VK_IMAGE_USAGE_SAMPLED_BIT)          f |= VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT;
    if (u & VK_IMAGE_USAGE_STORAGE_BIT)          f |= VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT;
    if (u & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) f |= VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT;
    if (u & VK_IMAGE_USAGE_TRANSFER_SRC_BIT)     f |= VK_FORMAT_FEATURE_TRANSFER_SRC_BIT;
    if (u & VK_IMAGE_USAGE_TRANSFER_DST_BIT)     f |= VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
    return f;
}

/* Does the format list this image was created with carry vkfmt? A view of a format absent from the
   list is undefined, so a format that did not make it in stays refused. */
static int nvmtl_vk_view_listed(const nvk_image *img, uint32_t vkfmt)
{
    const VkFormat *tbl = NULL;
    const uint32_t n = nvmtl_vk_view_group(img->bpp, &tbl);
    for (uint32_t i = 0; i < n; i++)
        if ((uint32_t)tbl[i] == vkfmt) return (int)((img->vfl >> i) & 1u);
    return 0;
}
int nvmtl_vk_view_storage(const nvk_image *img, uint32_t fmt)
{
    if (!img->storage || fmt != nvmtl_vk_storage_format(fmt)) return 0;
    if (!img->vfl) return nvmtl_vk_format_is_storage(fmt);
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!nvmtl_vk_view_listed(img, fmt) || !g_vk_fmt_props_fn) return 0;
    VkFormatProperties fp;
    g_vk_fmt_props_fn(g_pdev, (VkFormat)fmt, &fp);
    return (fp.linearTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT) != 0;
}
static PFN_vkGetPhysicalDeviceImageFormatProperties2 g_vk_gif2_fn;
static pthread_once_t g_vk_gif2_once = PTHREAD_ONCE_INIT;
static void nvmtl_vk_gif2_init(void)
{
    g_vk_gif2_fn = (PFN_vkGetPhysicalDeviceImageFormatProperties2)
        pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceImageFormatProperties2");
    if (!g_vk_gif2_fn)
        nvlog("vk: vkGetPhysicalDeviceImageFormatProperties2 is MISSING — no 3D texture can take a per-slice attachment view");
}
static int nvmtl_vk_3d_slice_ok(VkFormat fmt, VkImageUsageFlags usage)
{
    pthread_once(&g_vk_gif2_once, nvmtl_vk_gif2_init);
    if (!g_vk_gif2_fn) return 0;
    VkPhysicalDeviceImageFormatInfo2 in = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2, NULL, fmt,
        VK_IMAGE_TYPE_3D, VK_IMAGE_TILING_OPTIMAL, usage,
        VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | VK_IMAGE_CREATE_EXTENDED_USAGE_BIT | VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT };
    VkImageFormatProperties2 props = { VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2 };
    VkResult r = g_vk_gif2_fn(g_pdev, &in, &props);
    static _Atomic int said;
    if (r != VK_SUCCESS && atomic_fetch_add_explicit(&said, 1, memory_order_relaxed) < 4)
        nvlog("vk: a 3D VkFormat %u usage 0x%x cannot take 2D_ARRAY_COMPATIBLE (VkResult %d) — its depthPlane attachments stay REFUSED",
              (unsigned)fmt, (unsigned)usage, (int)r);
    return r == VK_SUCCESS;
}
/* ANV clears a target to any colour in a few microseconds when it knows every format the image is viewed in, and has room for
   six of them, two of which its own copies take. Without the list only all zeros is that fast: opaque black on a 1080p
   target took 245 us instead of 6. BGRA and RGBA stand in for each other in apps that forget the usage flag.
   An image with layers has one fast colour in any case: zeros without the list, a colour by format with it. */
typedef struct { VkImageFormatListCreateInfo info; VkFormat fmt[4]; } nvmtl_own_views;
static uint32_t nvmtl_vk_own_formats(uint32_t f, VkFormat out[4])
{
    const uint32_t pair = nvmtl_vk_srgb_pair(f);
    const int bgra = f == VK_FORMAT_B8G8R8A8_UNORM || f == VK_FORMAT_B8G8R8A8_SRGB, rgba = f == VK_FORMAT_R8G8B8A8_UNORM || f == VK_FORMAT_R8G8B8A8_SRGB;
    uint32_t n = 0;
    out[n++] = (VkFormat)f;
    if (pair) out[n++] = (VkFormat)pair;
    if (f == VK_FORMAT_R8_UNORM && g_maint5) out[n++] = VK_FORMAT_A8_UNORM_KHR;
    if (bgra || rgba) { out[n++] = bgra ? VK_FORMAT_R8G8B8A8_UNORM : VK_FORMAT_B8G8R8A8_UNORM; out[n++] = bgra ? VK_FORMAT_R8G8B8A8_SRGB : VK_FORMAT_B8G8R8A8_SRGB; }
    return n;
}
static int nvmtl_vk_own_view(uint32_t f, uint32_t view)
{
    VkFormat own[4];
    for (uint32_t i = nvmtl_vk_own_formats(f, own); i--; ) if (own[i] == (VkFormat)view) return 1;
    return 0;
}
static void nvmtl_vk_image_formats(VkImageCreateInfo *ici, nvmtl_own_views *own, int restricted)
{
    const VkFormat *formats = own->fmt;
    uint32_t n;
    if (restricted) n = nvmtl_vk_own_formats(ici->format, own->fmt);
    else if ((ici->usage & VK_IMAGE_USAGE_STORAGE_BIT) && ici->format != nvmtl_vk_storage_format(ici->format))
        n = nvmtl_vk_view_group(4, &formats); // Preserve PixelFormatView reinterpretations.
    else return;
    own->info = (VkImageFormatListCreateInfo){ VK_STRUCTURE_TYPE_IMAGE_FORMAT_LIST_CREATE_INFO, ici->pNext, n, formats };
    ici->pNext = &own->info;
}
static void nvmtl_vk_image_mutable(VkImageCreateInfo *ici, nvk_image *out, nvmtl_own_views *own)
{
    if ((ici->usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && nvmtl_fbfetch_on()
        && nvmtl_vk_format_color_supported((uint32_t)ici->format, ici->tiling))
        ici->usage |= VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT;
    if (g_feedback_loop && (ici->usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && (ici->usage & VK_IMAGE_USAGE_SAMPLED_BIT)
        && nvmtl_vk_format_color_supported((uint32_t)ici->format, ici->tiling))
        ici->usage |= VK_IMAGE_USAGE_ATTACHMENT_FEEDBACK_LOOP_BIT_EXT;
    if (ici->format != VK_FORMAT_A8_UNORM_KHR) ici->flags |= VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT;
    if (ici->usage & (VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT))
        ici->flags |= VK_IMAGE_CREATE_EXTENDED_USAGE_BIT;
    if (ici->imageType == VK_IMAGE_TYPE_2D && ici->samples == VK_SAMPLE_COUNT_1_BIT
        && nvmtl_vk_cube_compat(out->mtl_type, ici->extent.width, ici->extent.height, ici->arrayLayers))
        ici->flags |= VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT;
    if (ici->imageType == VK_IMAGE_TYPE_3D && (ici->usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT)
        && nvmtl_vk_3d_slice_ok(ici->format, ici->usage))
        ici->flags |= VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT;
    out->own_views = out->own_views && ici->arrayLayers == 1 && (ici->usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && (ici->flags & VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT)
        && nvmtl_vk_format_color_supported(ici->format, ici->tiling);
    nvmtl_vk_image_formats(ici, own, out->own_views);
    out->vkflags = (uint32_t)ici->flags; out->usage = (uint32_t)ici->usage;
}
static int nvmtl_vk_view_guard(const nvk_image *img, uint32_t vkfmt, int a8, VkImageViewType vt, uint32_t levelCount,
                               VkImageViewUsageCreateInfo *uci, const char *who)
{
    const uint32_t t = img->mtl_type;
    int ok;
    switch (vt) {
        case VK_IMAGE_VIEW_TYPE_1D: case VK_IMAGE_VIEW_TYPE_1D_ARRAY: ok = t <= 1; break;
        case VK_IMAGE_VIEW_TYPE_2D: case VK_IMAGE_VIEW_TYPE_2D_ARRAY:
            ok = (t >= 2 && t <= 6) || t == 8
              || (t == 7 && (img->vkflags & VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT) && levelCount == 1); break;
        case VK_IMAGE_VIEW_TYPE_3D: ok = t == 7; break;
        case VK_IMAGE_VIEW_TYPE_CUBE: case VK_IMAGE_VIEW_TYPE_CUBE_ARRAY:
            ok = t == 5 || t == 6 || (img->vkflags & VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT) != 0; break;
        default: ok = 0; break;
    }
    if (!ok) { nvlog("%s: view type %d of a textureType-%u image refused (NVK asserts on it)", who, (int)vt, t); return -1; }
    if (vkfmt != img->fmt) {
        if (img->own_views && !nvmtl_vk_own_view(img->fmt, vkfmt)) {   // Apple forbids this view: what a pass only cleared may read as another colour
            static _Atomic int said; if (said++ < 4) nvlog("%s: view format %u of a format-%u texture made without MTLTextureUsagePixelFormatView", who, vkfmt, img->fmt); }
        if (!(img->vkflags & VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT)) {
            nvlog("%s: view format %u of a format-%u image that is not mutable (depth / buffer texture) refused", who, vkfmt, img->fmt); return -1; }
        if (img->vfl && !nvmtl_vk_view_listed(img, vkfmt)) {
            nvlog("%s: view format %u of a buffer texture (format %u, %u B) refused - its image's format list (mask 0x%x) does not carry it",
                  who, vkfmt, img->fmt, img->bpp, img->vfl); return -1; }
        uint32_t bw = 1, bh = 1, bb = 0;
        /* Depth/stencil formats have no mutable colour aliases. */
        if ((vkfmt >= VK_FORMAT_D16_UNORM && vkfmt <= VK_FORMAT_D32_SFLOAT_S8_UINT) ||
            (img->fmt >= VK_FORMAT_D16_UNORM && img->fmt <= VK_FORMAT_D32_SFLOAT_S8_UINT)) return -1;
        /* BC formats come in adjacent numeric pairs. Equal block size alone is insufficient. */
        int bc = nvmtl_vk_format_block(vkfmt, &bw, &bh, &bb);
        /* One level of a compressed image may still be seen as blocks of plain texels, as before. */
        if (bc ? img->bw <= 1 || (vkfmt - 131) / 2 != (img->fmt - 131) / 2 : img->bw > 1 && levelCount != 1) {
            nvlog("%s: incompatible compressed view %u of %u", who, vkfmt, img->fmt); return -1; }
    }
    if (!img->usage) return 0;
    uint32_t img_usage = img->usage;
    if ((img_usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && nvmtl_fbfetch_on() &&
        nvmtl_vk_format_color_supported(img->fmt, img->vfl ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL))
        img_usage |= VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT;
    uint32_t view_usage = img_usage;
    if (a8 || vkfmt != nvmtl_vk_storage_format(vkfmt)) {
        view_usage &= ~(uint32_t)VK_IMAGE_USAGE_STORAGE_BIT;
    }
    // Even the base view of an extended-usage image may be sampleable only (e.g. RGB9E5).
    if (vkfmt != img->fmt || ((img_usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) &&
        !nvmtl_vk_format_color_supported(vkfmt, img->vfl ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL))) {
        pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
        if (g_vk_fmt_props_fn) {
            VkFormatProperties fp; memset(&fp, 0, sizeof fp);
            g_vk_fmt_props_fn(g_pdev, (VkFormat)vkfmt, &fp);
            VkFormatFeatureFlags feats = img->vfl ? fp.linearTilingFeatures : fp.optimalTilingFeatures;
            if ((view_usage & VK_IMAGE_USAGE_STORAGE_BIT) && !(feats & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT))
                view_usage &= ~(uint32_t)VK_IMAGE_USAGE_STORAGE_BIT;
            if ((view_usage & (VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT))
                && !(feats & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT))
                view_usage &= ~(uint32_t)(VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT);
            if ((view_usage & VK_IMAGE_USAGE_SAMPLED_BIT) && !(feats & VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT))
                view_usage &= ~(uint32_t)VK_IMAGE_USAGE_SAMPLED_BIT;
        } else if ((view_usage & VK_IMAGE_USAGE_STORAGE_BIT) && !nvmtl_vk_format_is_storage(vkfmt)) {
            view_usage &= ~(uint32_t)VK_IMAGE_USAGE_STORAGE_BIT;
        }
    }
    if (vkfmt == VK_FORMAT_A8_UNORM_KHR && vkfmt != img->fmt) {
        if (!g_maint5 || !(view_usage & VK_IMAGE_USAGE_STORAGE_BIT)) return -1;
        view_usage = VK_IMAGE_USAGE_STORAGE_BIT;
    }
    if (view_usage == img_usage) return 0;
    if (!view_usage) view_usage = VK_IMAGE_USAGE_SAMPLED_BIT;
    *uci = (VkImageViewUsageCreateInfo){ VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO, NULL, (VkImageUsageFlags)view_usage };
    return 1;
}
/* OpModuleProcessed "nvmtl.twin <destination> <source> <kind>". Slot 31 is reserved for read(). */
static void nvmtl_twin_mark(const char *mark, size_t bytes, nvk_pipeline *out, unsigned stage)
{
    if (strncmp(mark, "nvmtl.twin ", 11)) return;
    const char *p = mark + 11;
    unsigned fields[3] = {0};
    for (unsigned i = 0; i < 3; ++i) {
        if (*p < '0' || *p > '9') return;
        do {
            fields[i] = fields[i] * 10 + (*p++ - '0');
            if (fields[i] >= NVMTL_NSAMP) return;
        } while (*p >= '0' && *p <= '9');
        if (i < 2 && *p++ != ' ') return;
    }
    if (bytes - (size_t)(p - mark) > 4) return;
    while (p < mark + bytes) if (*p++) return;
    const unsigned dst = fields[0], src = fields[1], kind = fields[2];
    if (dst >= NVMTL_NSAMP - 1 || src == dst || !kind || kind > 3) return;
    out->twin[stage][dst] = src | (kind << 5);
    out->twin_mask[stage] |= 1u << dst;
}

/* Collect sampler marks and "nvmtl.levels <texture slot> <first element of binding 480> <textures>". */
static void nvmtl_spirv_stage_marks(const void *p, size_t n, nvk_pipeline *out, unsigned stage)
{
    nvk_level_run *runs = out->levels[stage];
    memset(out->twin[stage], 0, sizeof out->twin[stage]);
    out->twin_mask[stage] = 0;
    memset(runs, 0, NVK_LEVEL_RUNS * sizeof *runs);
    const uint32_t *w = (const uint32_t *)p; const size_t nw = n / 4; unsigned k = 0;
    if (!p || nw < 5 || w[0] != 0x07230203u) return;
    for (size_t i = 5; i < nw; ) {
        const uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || i + wc > nw || op == 54) break;   /* OpFunction: the module's declarations end here */
        if (op == 330 && wc > 1 && !(w[i + wc - 1] >> 24)) {
            const char *mark = (const char *)&w[i + 1];
            unsigned tex, first, count;
            if (k < NVK_LEVEL_RUNS && sscanf(mark, "nvmtl.levels %u %u %u", &tex, &first, &count) == 3 &&
                count && tex < 128 && count <= 128 - tex && first < 128 && count * NVK_LEVEL_VIEWS <= 128 - first)
                runs[k++] = (nvk_level_run){ (uint8_t)tex, (uint8_t)first, (uint8_t)count };
            else
                nvmtl_twin_mark(mark, (wc - 1) * 4, out, stage);
        }
        i += wc;
    }
}
static uint32_t nvmtl_spirv_stex_hi(const void *p, size_t n, uint32_t *array_len)
{
    *array_len = 0;
    enum { STEX0 = 480, NSTEX = 128 };
    const uint32_t *w = (const uint32_t *)p; size_t nw = n / 4; uint32_t hi = 0;
    if (!p || nw < 5 || w[0] != 0x07230203u) return 0;
    const uint32_t bound = w[3];
    /* def[id]: word offset of the pointer type, array type, constant or variable that declares it */
    uint32_t *def = bound && bound < (1u << 24) ? (uint32_t *)calloc(bound, sizeof *def) : NULL;
    for (size_t i = 5; def && i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu, id = 0;
        if (!wc || i + wc > nw) break;
        if ((op == 32 || op == 28) && wc >= 4) id = w[i + 1];
        else if ((op == 59 || op == 43) && wc >= 4) id = w[i + 2];
        if (id && id < bound) def[id] = (uint32_t)i;
        i += wc;
    }
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || i + wc > nw) break;
        if (op == 71 && wc == 4 && w[i + 2] == 33) {
            uint32_t id = w[i + 1], b = w[i + 3];
            if (b >= STEX0 && b < STEX0 + NSTEX) {
                uint32_t len = 1, v = def && id < bound ? def[id] : 0, t = 0;
                if (v && (w[v] & 0xffffu) == 59) t = w[v + 1] < bound ? def[w[v + 1]] : 0;   /* OpVariable -> pointer */
                if (t && (w[t] & 0xffffu) == 32) t = w[t + 3] < bound ? def[w[t + 3]] : 0;   /* -> pointee */
                if (t && (w[t] & 0xffffu) == 28) {                                            /* OpTypeArray */
                    uint32_t c = w[t + 3] < bound ? def[w[t + 3]] : 0;
                    if (c && (w[c] & 0xffffu) == 43) len = w[c + 3];
                    if (len > STEX0 + NSTEX - b) len = STEX0 + NSTEX - b;
                    if (b == STEX0 && len > *array_len) *array_len = len;
                }
                if (b - STEX0 + len > hi) hi = b - STEX0 + len;
            }
        }
        i += wc;
    }
    free(def);
    return hi;
}
int nvmtl_vk_image_create_mips(uint32_t w, uint32_t h, int bgra, uint32_t mips, nvk_image *out)
{
    return nvmtl_vk_image_create_ex(w, h, bgra ? VK_FORMAT_B8G8R8A8_UNORM : VK_FORMAT_R8G8B8A8_UNORM, 4, 0, mips, out);
}
int nvmtl_vk_image_create_ex(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, nvk_image *out)
{
    return nvmtl_vk_image_create_ex2(w, h, vkfmt, bpp, a8, mips, 0, out);
}
int nvmtl_vk_image_create_ex2(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, nvk_image *out)
{
    return nvmtl_vk_image_create_typed(w, h, vkfmt, bpp, a8, mips, storage, 2, 1, out);
}
uint64_t nvmtl_vk_vram_bytes(void)
{
    uint64_t best = 0;
    for (uint32_t i = 0; i < g_memp.memoryHeapCount; i++)
        if ((g_memp.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) && g_memp.memoryHeaps[i].size > best) best = g_memp.memoryHeaps[i].size;
    return best;
}
void nvmtl_vk_mem_split(uint64_t *vram, uint64_t *sys) { if (vram) *vram = g_vram_bytes; if (sys) *sys = g_sys_bytes; }
static int nvmtl_vk_vram_budget(uint64_t *budget, uint64_t *used)
{
    static uint64_t cb, cu, when; static int measured;
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!when || g_budget_stale || now - when > 50000000ull) {
        g_budget_stale = 0;
        uint32_t heap = 0; uint64_t best = 0;
        for (uint32_t i = 0; i < g_memp.memoryHeapCount; i++)
            if ((g_memp.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) && g_memp.memoryHeaps[i].size > best) { best = g_memp.memoryHeaps[i].size; heap = i; }
        measured = 0; cb = best * 7 / 10; cu = g_vram_bytes;
        if (g_budget_ext && pvkGetPhysicalDeviceMemoryProperties2) {
            VkPhysicalDeviceMemoryBudgetPropertiesEXT b = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT, NULL, { 0 }, { 0 } };
            VkPhysicalDeviceMemoryProperties2 mp = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_PROPERTIES_2, &b, { 0 } };
            pvkGetPhysicalDeviceMemoryProperties2(g_pdev, &mp);
            if (b.heapBudget[heap]) { cb = b.heapBudget[heap]; cu = b.heapUsage[heap]; measured = 1; }
        }
        when = now;
        g_budget_delta = 0;
    }
    *budget = cb; *used = cu; return measured;
}
static int nvmtl_vk_vram_wall0(uint64_t want, uint64_t *freev_out, uint64_t *bud_out, uint64_t *used_out, int *measured_out);
uint64_t (*nvmtl_reclaim_hook)(uint64_t need);
void (*nvmtl_res2_pressure_hook)(uint64_t want);
uint64_t (*nvmtl_res2_evict_hook)(uint64_t want);
static uint64_t g_res2_evict_calls, g_res2_evict_won;
static int nvmtl_res2_evict_off(void) {
    static int off = -1;
    if (off < 0) { const char *e = getenv("NVMTL_NO_RES2_EVICT"); off = (e && *e && *e != '0') ? 1 : 0; }
    return off;
}
static __thread int t_in_reclaim;
static uint64_t g_res1_calls, g_res1_credit, g_res1_seen_free, g_res1_admit;
static int nvmtl_vk_vram_wall(uint64_t want, uint64_t *freev_out, uint64_t *bud_out, uint64_t *used_out, int *measured_out)
{
    uint64_t fv = 0, bd = 0, us = 0; int ms = 0;
    int gate = nvmtl_vk_vram_wall0(want, &fv, &bd, &us, &ms);
    if (fv > g_res1_seen_free) { uint64_t up = fv - g_res1_seen_free; g_res1_credit = g_res1_credit > up ? g_res1_credit - up : 0; }
    g_res1_seen_free = fv;
    if (gate && nvmtl_reclaim_hook && !t_in_reclaim) {
        uint64_t need = want + NVMTL_VRAM_HEADROOM > fv + g_res1_credit ? want + NVMTL_VRAM_HEADROOM - fv - g_res1_credit : 0;
        if (need) {
            t_in_reclaim = 1; g_res1_calls++;
            g_res1_credit += nvmtl_reclaim_hook(need);
            t_in_reclaim = 0;
        }
        if (ms && want + NVMTL_VRAM_HEADROOM <= fv + g_res1_credit) {
            g_res1_credit = g_res1_credit > want ? g_res1_credit - want : 0; g_res1_admit++; gate = 0;
            { static unsigned said; if (said++ < 8 || said % 1000 == 0)
                nvlog("residency (res1): %llu MB admitted to VRAM on purged bytes RM has not shown yet (free %llu MB, credit left %llu MB, %llu admitted)",
                      (unsigned long long)(want >> 20), (unsigned long long)(fv >> 20), (unsigned long long)(g_res1_credit >> 20),
                      (unsigned long long)g_res1_admit); }
        }
    }
    if (gate && nvmtl_res2_pressure_hook && !t_in_reclaim) nvmtl_res2_pressure_hook(want);
    if (gate && nvmtl_res2_evict_hook && !t_in_reclaim && !nvmtl_res2_evict_off()) {
        t_in_reclaim = 1;
        const uint64_t freed = nvmtl_res2_evict_hook(want);
        t_in_reclaim = 0;
        if (freed) {
            g_budget_stale = 1;
            const int g2 = nvmtl_vk_vram_wall0(want, &fv, &bd, &us, &ms);
            if (!g2) { gate = 0; g_res2_evict_won++;
                { static unsigned said; if (said++ < 8 || said % 4096 == 0)
                    nvlog("residency (res2): evicted %llu MB on the allocating thread and ADMITTED a %llu MB "
                          "resource to VRAM (free now %llu MB; Apple's order - the newest wins the card; %llu admitted)",
                          (unsigned long long)(freed >> 20), (unsigned long long)(want >> 20),
                          (unsigned long long)(fv >> 20), (unsigned long long)g_res2_evict_won); } }
            g_res2_evict_calls++;
        }
    }
    if (freev_out) *freev_out = fv;
    if (bud_out) *bud_out = bd;
    if (used_out) *used_out = us;
    if (measured_out) *measured_out = ms;
    return gate;
}
void (*nvmtl_uma_reap_hook)(void);
uint64_t nvmtl_vk_host_ram_bytes(void)
{
    static _Atomic uint64_t cached;
    uint64_t cur = atomic_load_explicit(&cached, memory_order_acquire);
    if (cur) return cur;
    uint64_t mem = 0;
    host_basic_info_data_t hi;
    mach_msg_type_number_t cnt = HOST_BASIC_INFO_COUNT;
    if (host_info(mach_host_self(), HOST_BASIC_INFO, (host_info_t)&hi, &cnt) == KERN_SUCCESS &&
        hi.max_mem >= (2ull << 30)) {
        mem = hi.max_mem;
    } else {
        size_t sz = sizeof mem;
        if (sysctlbyname("hw.memsize", &mem, &sz, NULL, 0) != 0 || mem < (2ull << 30))
            mem = 16ull << 30;
    }
    atomic_store_explicit(&cached, mem, memory_order_release);
    return mem;
}
uint64_t nvmtl_vk_uma_working_set_for(uint64_t host_ram, uint64_t card_bytes)
{
    uint64_t by_card = (card_bytes / 4) * 3;
    uint64_t by_ram = host_ram ? (host_ram / 32) * 7 : by_card;
    uint64_t ws = (by_card && by_card < by_ram) ? by_card : by_ram;
    return ws > (1ull << 30) ? ws : (1ull << 30);
}
uint64_t nvmtl_vk_uma_alloc_cap_bytes(void)
{
    if (g_has_sysmem_type) return UINT64_MAX;
    static uint64_t cached;
    if (!cached) {
        const char *e = getenv("NVMTL_UMA_MAX_ALLOC_MB");
        if (e && *e) {
            long long mb = atoll(e);
            if (mb < 128) mb = 128;
            cached = (uint64_t)mb << 20;
        } else {
            if (nvmtl_vk_is_windowserver()) {
                uint64_t ws_cap = (nvmtl_vk_host_ram_bytes() / 32) * 9;
                cached = ws_cap > (1ull << 30) ? ws_cap : (1ull << 30);
            } else {
                cached = nvmtl_vk_working_set();
            }
        }
    }
    return cached;
}
static uint64_t nvmtl_vk_uma_owned_bytes(void)
{
    uint64_t cur = (uint64_t)__atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED);
    uint64_t imp = (uint64_t)__atomic_load_n(&g_imported_bytes, __ATOMIC_RELAXED);
    return cur > imp ? cur - imp : 0;
}
static int nvmtl_vk_uma_admit(uint64_t want, int allow_pool_rt_drain)
{
    if (g_has_sysmem_type) return 1;
    const uint64_t cap = nvmtl_vk_uma_alloc_cap_bytes();
    uint64_t cur = nvmtl_vk_uma_owned_bytes();
    if (want <= cap && cur <= cap - want) return 1;
    static __thread int t_in_uma_drain;
    if (!t_in_uma_drain) {
        t_in_uma_drain = 1;
        nvmtl_vk_bpark_drain_all();
        if (allow_pool_rt_drain) {
            nvmtl_vk_rt_pool_drain();
            nvmtl_vk_async_stage_pool_drain();
            nvmtl_vk_pool_drain_empty();
            if (nvmtl_uma_reap_hook) nvmtl_uma_reap_hook();
        }
        t_in_uma_drain = 0;
    }
    cur = nvmtl_vk_uma_owned_bytes();
    return (want <= cap && cur <= cap - want) ? 1 : 0;
}
static int nvmtl_vk_vram_wall0(uint64_t want, uint64_t *freev_out, uint64_t *bud_out, uint64_t *used_out, int *measured_out)
{
    /* shortcut: UMA has no separate non-DEVICE_LOCAL spill heap, enforce per-process wired UMA ceiling until discrete eGPU is attached */
    static int force_uma_wall = -1;
    if (force_uma_wall < 0) { const char *e = getenv("NVMTL_FORCE_UMA_WALL"); force_uma_wall = (e && *e && *e != '0') ? 1 : 0; }
    if (!g_has_sysmem_type && !force_uma_wall) {
        uint64_t cap = nvmtl_vk_uma_alloc_cap_bytes();
        uint64_t used = nvmtl_vk_uma_owned_bytes();
        uint64_t freev = cap > used ? cap - used : 0;
        if (freev_out) *freev_out = freev;
        if (bud_out) *bud_out = cap;
        if (used_out) *used_out = used;
        if (measured_out) *measured_out = 0;
        return (want > freev) ? 1 : 0;
    }
    uint64_t bud = 0, used = 0;
    int measured = nvmtl_vk_vram_budget(&bud, &used);
    uint64_t card = nvmtl_vk_vram_bytes();
    uint64_t inv = bud / 9 * 10;
    uint64_t freev = card;
    uint64_t head = NVMTL_VRAM_HEADROOM;
    int gate;
    if (!measured || !bud) gate = (used + g_budget_delta + want + head > bud);
    else if (inv >= card) gate = 0;
    else { freev = inv > used ? inv - used : 0;

           freev = freev > g_budget_delta ? freev - g_budget_delta : 0;
           gate = (want + head > freev); }
    if (freev_out) *freev_out = freev;
    if (bud_out) *bud_out = bud;
    if (used_out) *used_out = used;
    if (measured_out) *measured_out = measured;
    return gate;
}
uint64_t nvmtl_vk_working_set(void)
{
    uint64_t b = 0, u = 0; if (nvmtl_vk_init()) return 2ull << 30;
    if (!g_has_sysmem_type) {
        static long long ovr = -2;
        if (ovr == -2) { const char *e = getenv("NVMTL_UMA_WORKING_SET_MB"); ovr = (e && *e) ? atoll(e) : -1; }
        if (ovr > 0) {
            uint64_t custom = (uint64_t)ovr << 20;
            return custom > (256ull << 20) ? custom : (256ull << 20);
        }
        return nvmtl_vk_uma_working_set_for(nvmtl_vk_host_ram_bytes(), nvmtl_vk_vram_bytes());
    }
    { static int res2 = -1; if (res2 < 0) { const char *e = getenv("NVMTL_NO_RES2"), *w = getenv("NVMTL_RES2_WS");
          res2 = !(w && w[0] == '0') && g_sparse && !(e && e[0] == '1'); }
      if (res2 && nvmtl_vk_vram_bytes()) return nvmtl_vk_vram_bytes(); }
    nvmtl_vk_vram_budget(&b, &u);
    static long long ovr = -2; if (ovr == -2) { const char *e = getenv("NVMTL_VRAM_WS_NONIMAGE_MB"); ovr = (e && *e) ? atoll(e) : -1; }
    uint64_t nonimg = ovr >= 0 ? (uint64_t)ovr << 20 : NVMTL_VRAM_NONIMAGE;
    if (u > g_vram_bytes && u - g_vram_bytes > nonimg) nonimg = u - g_vram_bytes;
    uint64_t reserve = NVMTL_VRAM_HEADROOM + nonimg;
    uint64_t room = b > reserve ? b - reserve : 0;
    { static long long pct = -2; if (pct == -2) { const char *e = getenv("NVMTL_WS_FILL_PCT"); pct = (e && *e) ? atoll(e) : 92;
          if (pct < 50 || pct > 100) pct = 92; }
      room = room / 100 * (uint64_t)pct; }
    return room > (1ull << 30) ? room : (1ull << 30);
}
unsigned long long nvmtl_tex_objs_live(void);
unsigned long long nvmtl_tex_objs_released(void);
static void nvmtl_vk_image_census(void)
{
    if ((g_img_made & 0xFFF) == 0)
    { uint64_t bud = 0, used = 0; int m = nvmtl_vk_vram_budget(&bud, &used);
        nvlog("image accounting: VRAM images asked %llu MB, 64K-aligned %llu MB (+%llu waste); system images %llu -> %llu MB; all our allocations %llu MB (BAR1 %llu MB); NVK charges heap0 %llu MB -> NON-IMAGE %llu MB",
              (unsigned long long)(g_vram_bytes >> 20), (unsigned long long)(g_img_align >> 20),
              (unsigned long long)((g_img_align > g_vram_bytes ? g_img_align - g_vram_bytes : 0) >> 20),
              (unsigned long long)(g_sys_bytes >> 20), (unsigned long long)(g_sys_align >> 20),
              (unsigned long long)(((uint64_t)__atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED)) >> 20), (unsigned long long)(g_bar1_bytes >> 20),
              (unsigned long long)(used >> 20),
              (unsigned long long)((used > g_img_align ? used - g_img_align : 0) >> 20));
        nvlog("image census: %llu made, %llu gone, %llu live; VRAM %llu MB, system memory %llu MB (%llu spilled); card %llu MB; budget %llu MB used %llu MB (%s); MTLTexture objects %llu live, %llu released",
              (unsigned long long)g_img_made, (unsigned long long)g_img_gone, (unsigned long long)(g_img_made - g_img_gone),
              (unsigned long long)(g_vram_bytes >> 20), (unsigned long long)(g_sys_bytes >> 20), (unsigned long long)g_spilled,
              (unsigned long long)(nvmtl_vk_vram_bytes() >> 20), (unsigned long long)(bud >> 20), (unsigned long long)(used >> 20), m ? "measured" : "estimated",
              nvmtl_tex_objs_live(), nvmtl_tex_objs_released()); }
}
static pthread_mutex_t g_rt_pool_lock = PTHREAD_MUTEX_INITIALIZER;
typedef struct {
    nvk_image img;
    int is_depth;
    uint32_t aspect;
    uint64_t put;   // when it came back, ns
} nvmtl_rt_pool_entry;
#define NVMTL_RT_POOL_CAP       32u
#define NVMTL_RT_POOL_MAX_BYTES (192ull << 20)
#define NVMTL_RT_POOL_MAX_ONE   (64ull << 20)
static size_t nvmtl_rt_pool_max_bytes(void)
{
    const size_t base = (g_has_sysmem_type || nvmtl_vk_is_windowserver())
        ? (size_t)NVMTL_RT_POOL_MAX_BYTES : (size_t)(64ull << 20), part = (size_t)(nvmtl_vk_vram_bytes() / 64);
    return part > base ? part : base;   // a pair of targets with 4 samples for a whole screen is larger than the base
}
static size_t nvmtl_rt_pool_max_one(void)
{
    const size_t half = nvmtl_rt_pool_max_bytes() / 2;
    return half > NVMTL_RT_POOL_MAX_ONE ? half : (size_t)NVMTL_RT_POOL_MAX_ONE;
}
static nvmtl_rt_pool_entry g_rt_pool[NVMTL_RT_POOL_CAP];   // oldest first
static unsigned g_rt_pool_n;
static size_t g_rt_pool_bytes;
/* What the pool may hold. Targets in use plus targets kept never exceed the most this process had in use at one time
   within the last one to two periods, so the pool alone never raises a process's peak. A period is 16 times the
   usual wait of a target for its next use, read from this process's own reuses; the bounds only keep a slow drawer (4
   frames a second) from losing its targets and a fast one from being woken more than 4 times a second. */
static uint64_t g_rt_live, g_rt_peak[2], g_rt_turn, g_rt_wait;
static int g_rt_timer;
static uint64_t nvmtl_rt_period(void)
{
    const uint64_t p = 16 * g_rt_wait;
    return !p || p > NSEC_PER_SEC ? NSEC_PER_SEC : p < NSEC_PER_SEC / 4 ? NSEC_PER_SEC / 4 : p;
}
static uint64_t nvmtl_rt_most(void) { return g_rt_peak[0] > g_rt_peak[1] ? g_rt_peak[0] : g_rt_peak[1]; }
/* Lock held. Moves into ev what must go before `add` more bytes come in. */
static unsigned nvmtl_rt_pool_trim(uint64_t now, uint64_t add, nvmtl_rt_pool_entry *ev)
{
    const uint64_t period = nvmtl_rt_period();
    if (now - g_rt_turn >= period) {
        g_rt_peak[1] = now - g_rt_turn < 2 * period ? g_rt_peak[0] : g_rt_live;
        g_rt_peak[0] = g_rt_live;
        g_rt_turn = now;
    }
    if (g_rt_live > g_rt_peak[0]) g_rt_peak[0] = g_rt_live;
    const uint64_t most = nvmtl_rt_most();
    unsigned n = 0;
    while (n < g_rt_pool_n && (now - g_rt_pool[n].put > period || (add && g_rt_pool_n - n >= NVMTL_RT_POOL_CAP)
           || g_rt_pool_bytes + add > nvmtl_rt_pool_max_bytes() || g_rt_live + g_rt_pool_bytes + add > most)) {
        ev[n] = g_rt_pool[n];
        g_rt_pool_bytes -= g_rt_pool[n++].img.alloc;
    }
    if (n) memmove(&g_rt_pool[0], &g_rt_pool[n], (g_rt_pool_n -= n) * sizeof g_rt_pool[0]);
    return n;
}
static void nvmtl_rt_pool_free(nvmtl_rt_pool_entry *ev, unsigned n)
{
    for (unsigned k = 0; k < n; k++) nvmtl_vk_image_destroy(&ev[k].img);
}
static void nvmtl_rt_pool_tick(void *ctx);
static void nvmtl_rt_pool_arm(uint64_t now)   // lock held; fires when the newest target is a period old
{
    if (g_rt_timer || !g_rt_pool_n) return;
    g_rt_timer = 1;
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(g_rt_pool[g_rt_pool_n - 1].put + nvmtl_rt_period() + NSEC_PER_MSEC - now)),
                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), NULL, nvmtl_rt_pool_tick);
}
static void nvmtl_rt_pool_tick(void *ctx)   // an idle process gives back everything and is not woken again
{
    nvmtl_rt_pool_entry ev[NVMTL_RT_POOL_CAP];
    pthread_mutex_lock(&g_rt_pool_lock);
    g_rt_timer = 0;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    const unsigned n = nvmtl_rt_pool_trim(now, 0, ev);
    nvmtl_rt_pool_arm(now);
    pthread_mutex_unlock(&g_rt_pool_lock);
    nvmtl_rt_pool_free(ev, n);
}
/* A texture that could go to the pool was made (its bytes) or let go (minus its bytes). */
void nvmtl_vk_rt_pool_live(int64_t bytes)
{
    nvmtl_rt_pool_entry ev[NVMTL_RT_POOL_CAP];
    pthread_mutex_lock(&g_rt_pool_lock);
    g_rt_live += (uint64_t)bytes;
    const unsigned n = bytes > 0 ? nvmtl_rt_pool_trim(clock_gettime_nsec_np(CLOCK_UPTIME_RAW), 0, ev) : 0;
    pthread_mutex_unlock(&g_rt_pool_lock);
    nvmtl_rt_pool_free(ev, n);
}

void nvmtl_vk_rt_pool_drain(void)
{
    nvmtl_rt_pool_entry ev[NVMTL_RT_POOL_CAP];
    pthread_mutex_lock(&g_rt_pool_lock);
    const unsigned n = g_rt_pool_n;
    memcpy(ev, g_rt_pool, n * sizeof ev[0]);
    g_rt_pool_n = 0;
    g_rt_pool_bytes = 0;
    pthread_mutex_unlock(&g_rt_pool_lock);
    nvmtl_rt_pool_free(ev, n);
}

int nvmtl_vk_rt_pool_take(uint32_t w, uint32_t h, uint32_t mips, uint32_t samples, uint32_t vkfmt, uint32_t usage_want,
                          int storage, int is_depth, uint32_t aspect, nvk_image *out)
{
    if (g_state != 1 || !out || w < 64 || h < 64 || w > 4096 || h > 4096) return -1;
    const uint32_t own_views = (storage & NVMTL_IMAGE_OWN_VIEWS) && nvmtl_vk_format_color_supported(vkfmt, VK_IMAGE_TILING_OPTIMAL);
    storage = is_depth ? 0 : nvmtl_vk_image_storage(storage, vkfmt, samples);
    pthread_mutex_lock(&g_rt_pool_lock);
    for (unsigned k = g_rt_pool_n; k-- > 0; ) {
        nvmtl_rt_pool_entry *e = &g_rt_pool[k];
        if (e->is_depth != (is_depth != 0)) continue;
        if (is_depth && e->aspect != aspect) continue;
        if (e->img.w != w || e->img.h != h || e->img.mips != mips || e->img.fmt != vkfmt || MAX(e->img.samples, 1u) != samples) continue;   // one-sample colour images carry 0
        /* an image that cannot have own views (no target, not mutable) never carries the mark, whatever was asked when it was made */
        const int can_own = (e->img.usage & VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) && (e->img.vkflags & VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT);
        if (!is_depth && ((int)e->img.storage != storage || (can_own && e->img.own_views != own_views))) continue;
        if (usage_want && (e->img.usage & usage_want) != usage_want) continue;
        const uint64_t wait = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - e->put;
        g_rt_wait = g_rt_wait ? (7 * g_rt_wait + wait) / 8 : wait;
        *out = e->img;
        g_rt_pool_bytes -= e->img.alloc;
        if (k + 1 < g_rt_pool_n)
            memmove(&g_rt_pool[k], &g_rt_pool[k + 1], (g_rt_pool_n - k - 1) * sizeof g_rt_pool[0]);
        g_rt_pool_n--;
        pthread_mutex_unlock(&g_rt_pool_lock);
        out->up_token = 0;
        return 0;
    }
    pthread_mutex_unlock(&g_rt_pool_lock);
    return -1;
}

int nvmtl_vk_rt_pool_put(nvk_image *i, int is_depth, uint32_t aspect)
{
    if (g_state != 1 || !i || !i->img || !i->mem || !i->view) return -1;
    if (i->placed == 1 || i->sysmem || i->vfl || i->a8 || i->mtl_type != (i->samples > 1 ? 4 : 2) || i->layers != 1)
        return -1;
    if (i->w < 64 || i->h < 64 || i->w > 4096 || i->h > 4096 || i->alloc == 0 || i->alloc > nvmtl_rt_pool_max_one())
        return -1;
    nvmtl_vk_image_upload_barrier(i);
    nvmtl_rt_pool_entry ev[NVMTL_RT_POOL_CAP];
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    int rc = -1;
    pthread_mutex_lock(&g_rt_pool_lock);
    const unsigned n = nvmtl_rt_pool_trim(now, i->alloc, ev);
    if (g_rt_pool_n < NVMTL_RT_POOL_CAP && g_rt_pool_bytes + i->alloc <= nvmtl_rt_pool_max_bytes()
        && g_rt_live + g_rt_pool_bytes + i->alloc <= nvmtl_rt_most()) {
        nvmtl_rt_pool_entry *dst = &g_rt_pool[g_rt_pool_n++];
        *dst = (nvmtl_rt_pool_entry){ .img = *i, .is_depth = is_depth != 0, .aspect = aspect, .put = now };
        dst->img.up_token = 0;
        g_rt_pool_bytes += i->alloc;
        memset(i, 0, sizeof *i);
        nvmtl_rt_pool_arm(now);
        rc = 0;
    }
    pthread_mutex_unlock(&g_rt_pool_lock);
    nvmtl_rt_pool_free(ev, n);
    return rc;
}
static VkResult nvmtl_vk_alloc_image_mem(const VkMemoryRequirements *mr, VkDeviceMemory *mem, uint32_t *sysmem, const char *what)
{
    *sysmem = 0;
    int mt = memtype(mr->memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if (mt < 0) { nvlog("vk: no device-local memory type for the %s image", what); return VK_ERROR_OUT_OF_DEVICE_MEMORY; }
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr->size, (uint32_t)mt };
    uint64_t bud = 0, used = 0, freev = 0; int measured = 0;
    int gate = nvmtl_vk_vram_wall(mr->size, &freev, &bud, &used, &measured);
    if (gate) {
        nvmtl_vk_rt_pool_drain();
        if (!g_has_sysmem_type) {
            nvmtl_vk_bpark_drain_all();
            nvmtl_vk_async_stage_pool_drain();
            nvmtl_vk_pool_drain_empty();
            if (nvmtl_uma_reap_hook) nvmtl_uma_reap_hook();
        }
        g_budget_stale = 1;
        gate = nvmtl_vk_vram_wall(mr->size, &freev, &bud, &used, &measured);
    }
    VkResult r = VK_ERROR_OUT_OF_DEVICE_MEMORY;
    if (!gate) {
        r = pvkAllocateMemory(g_dev, &mai, NULL, mem);
        if (r == VK_ERROR_OUT_OF_DEVICE_MEMORY || r == VK_ERROR_OUT_OF_HOST_MEMORY) {
            nvmtl_vk_rt_pool_drain();
            if (!g_has_sysmem_type) {
                nvmtl_vk_bpark_drain_all();
                nvmtl_vk_async_stage_pool_drain();
                nvmtl_vk_pool_drain_empty();
                if (nvmtl_uma_reap_hook) nvmtl_uma_reap_hook();
            }
            g_budget_stale = 1;
            r = pvkAllocateMemory(g_dev, &mai, NULL, mem);
        }
    } else nvlog("vk: soft VRAM gate: %llu MB free on the card, this %s image wants %llu MB + %llu MB headroom -> SYSTEM MEMORY (heapUsage %llu of budget %llu MB, %s)",
               (unsigned long long)(freev >> 20), what, (unsigned long long)(mr->size >> 20),
               (unsigned long long)(NVMTL_VRAM_HEADROOM >> 20), (unsigned long long)(used >> 20),
               (unsigned long long)(bud >> 20), measured ? "measured" : "estimated");
    if (r == VK_ERROR_OUT_OF_DEVICE_MEMORY && nvmtl_res2_evict_hook && !t_in_reclaim && !nvmtl_res2_evict_off()) {
        t_in_reclaim = 1;
        const uint64_t freed = nvmtl_res2_evict_hook(mr->size | (1ull << 63));
        t_in_reclaim = 0;
        if (freed) {
            mai.memoryTypeIndex = (uint32_t)mt;
            r = pvkAllocateMemory(g_dev, &mai, NULL, mem);
            g_res2_evict_calls++; if (r == VK_SUCCESS) g_res2_evict_won++;
            { static unsigned said; if (said++ < 8 || said % 4096 == 0)
                nvlog("residency (res2): evicted %llu MB on the allocating thread for a %llu MB %s image -> %s "
                      "(%llu of %llu retries won the card)",
                      (unsigned long long)(freed >> 20), (unsigned long long)(mr->size >> 20), what,
                      r == VK_SUCCESS ? "VRAM" : "still system memory",
                      (unsigned long long)g_res2_evict_won, (unsigned long long)g_res2_evict_calls); }
        }
    }
    if (r == VK_ERROR_OUT_OF_DEVICE_MEMORY) {
        int mt2 = -1;
        for (uint32_t i = 0; i < g_memp.memoryTypeCount; i++)
            if ((mr->memoryTypeBits & (1u << i)) && !(g_memp.memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) { mt2 = (int)i; break; }
        if (mt2 >= 0) { mai.memoryTypeIndex = (uint32_t)mt2; r = pvkAllocateMemory(g_dev, &mai, NULL, mem); if (r == VK_SUCCESS) *sysmem = 1; }
        if (r == VK_SUCCESS) { g_spilled++;
            if (nvmtl_purge_report_hook) nvmtl_purge_report_hook(what);
            nvlog("vk: %s image SPILLED to system memory (%s): images hold %llu MB VRAM + %llu MB system, heapUsage %llu MB, %llu MB free, %llu spilled so far",
                  what, gate ? "our soft gate" : "RM refused it",
                  (unsigned long long)(g_vram_bytes >> 20), (unsigned long long)(g_sys_bytes >> 20),
                  (unsigned long long)(used >> 20), (unsigned long long)(freev >> 20),
                  (unsigned long long)g_spilled); }
        else nvlog("vk: %s image: VRAM full and no system-memory type takes it (bits 0x%x) -> %d", what, mr->memoryTypeBits, r);
    }
    return r;
}
static VkResult nvmtl_alloc_opaque_image_mem(const VkMemoryRequirements *mr, void **out, uint32_t *sysmem, const char *what)
{
    VkDeviceMemory memory = VK_NULL_HANDLE;
    VkResult result = nvmtl_vk_alloc_image_mem(mr, &memory, sysmem, what);
    if (result == VK_SUCCESS) {
        *out = memory;
        if (!*sysmem) nvmtl_vk_budget_charge(mr->size);
    }
    return result;
}
static void nvmtl_failed_image(nvk_image *image)
{
    if (image->view) pvkDestroyImageView(g_dev, (VkImageView)image->view, NULL);
    if (image->img) pvkDestroyImage(g_dev, (VkImage)image->img, NULL);
    if (image->placed == 2) {
        ipool_image_release(image);
    } else if (image->mem && !image->placed) {
        pvkFreeMemory(g_dev, (VkDeviceMemory)image->mem, NULL);

        if (!image->sysmem) g_budget_stale = 1;
    }
    memset(image, 0, sizeof *image);
}
static void nvmtl_commit_image(nvk_image *image)
{
    if (image->mem && !image->placed) {
        uint64_t aligned = (image->alloc + 65535ull) & ~65535ull;
        __atomic_add_fetch(&g_alloc_bytes, image->alloc, __ATOMIC_RELAXED);
        if (image->sysmem) { g_sys_bytes += image->alloc; g_sys_align += aligned; }
        else { g_vram_bytes += image->alloc; g_img_align += aligned; }
    }
    g_img_made++;
    nvmtl_vk_image_census();
}

static int nvmtl_vk_image_create_ms_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int made_for, uint32_t samples, uint32_t mtl_type, uint32_t layers, nvk_image *out);
int nvmtl_vk_image_create_ms(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, uint32_t samples, nvk_image *out)
{
    return nvmtl_vk_image_create_ms_full(w, h, vkfmt, bpp, 0, 0, samples, 4, 1, out);
}
int nvmtl_vk_image_create_ms_full(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int made_for, uint32_t samples, uint32_t mtl_type, uint32_t layers, nvk_image *out)
{
    nvk_image pending = {0};
    int result = nvmtl_vk_image_create_ms_lifetime_body(w, h, vkfmt, bpp, a8, made_for, samples, mtl_type, layers, &pending);
    if (result) { nvmtl_failed_image(&pending); memset(out, 0, sizeof *out); }
    else { nvmtl_commit_image(&pending); *out = pending; }
    return result;
}
static int nvmtl_vk_image_create_ms_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int made_for, uint32_t samples, uint32_t mtl_type, uint32_t layers, nvk_image *out)
{
    if (!w || !h || !layers || (mtl_type != 4 && mtl_type != 8) || (mtl_type == 4 && layers != 1)) return -1;
    if (samples != 2 && samples != 4 && samples != 8) { nvlog("image_create: sampleCount %u is not carried (2, 4, 8)", samples); return -1; }
    if (nvmtl_vk_init()) return -1;
    memset(out, 0, sizeof *out); out->w = w; out->h = h; out->mips = 1; out->fmt = vkfmt; out->bpp = bpp ? bpp : 4; out->mtl_type = mtl_type; out->layers = layers; out->samples = samples; out->a8 = a8 ? 1u : 0u;
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, 0, VK_IMAGE_TYPE_2D, (VkFormat)vkfmt, { w, h, 1 }, 1, layers,
        (VkSampleCountFlagBits)samples, VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT,
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    nvmtl_own_views own; out->own_views = (made_for & NVMTL_IMAGE_OWN_VIEWS) != 0;
    nvmtl_vk_image_mutable(&ici, out, &own);
    VKCK(nvmtl_opaque_CreateImage(g_dev, &ici, NULL, &out->img), "vkCreateImage(ms)");
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, out->img, &mr);
    if (ipool_image_bind((VkImage)out->img, &mr, out) != 0) {
        VKCK(nvmtl_alloc_opaque_image_mem(&mr, &out->mem, &out->sysmem, "multisample"), "vkAllocateMemory(ms)");
        out->alloc = mr.size;
        VKCK(pvkBindImageMemory(g_dev, out->img, out->mem, 0), "vkBindImageMemory(ms)");
    }
    VkComponentMapping swz = a8 ? (VkComponentMapping){ VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_R }
                                : (VkComponentMapping){ 0, 0, 0, 0 };
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, out->img, mtl_type == 8 ? VK_IMAGE_VIEW_TYPE_2D_ARRAY : VK_IMAGE_VIEW_TYPE_2D, (VkFormat)vkfmt,
        swz, { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, layers } };
    VKCK(nvmtl_opaque_CreateImageView(g_dev, &vci, NULL, &out->view), "vkCreateImageView(ms)");
    nvlog("image_create: %ux%u %u-sample colour target", w, h, samples);
    return 0;
}
static int nvmtl_vk_image_create_typed_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, nvk_image *out);
int nvmtl_vk_image_create_typed(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, nvk_image *out)
{
    nvk_image pending = {0};
    int result = nvmtl_vk_image_create_typed_lifetime_body(w, h, vkfmt, bpp, a8, mips, storage, mtl_type, layers, &pending);
    if (result) { nvmtl_failed_image(&pending); memset(out, 0, sizeof *out); }
    else { nvmtl_commit_image(&pending); *out = pending; }
    return result;
}
static int nvmtl_vk_image_create_typed_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, nvk_image *out)
{
    if (!layers || (mtl_type < 2 && h != 1) || mtl_type == 4 || mtl_type > 7
        || ((mtl_type == 0 || mtl_type == 2) && layers != 1) || (mtl_type == 5 && layers != 6) || (mtl_type == 6 && layers % 6)) {
        nvlog("image_create: textureType %u with %u layer(s) is not carried", mtl_type, layers); return -1; }
    if (nvmtl_vk_init()) return -1;
    if (!mips) mips = 1;
    VkFormat fmt = (VkFormat)vkfmt;
    const uint32_t own_views = (storage & NVMTL_IMAGE_OWN_VIEWS) != 0;
    storage = nvmtl_vk_image_storage(storage, vkfmt, 1);
    memset(out, 0, sizeof *out); out->own_views = own_views; out->w = w; out->h = h; out->mips = mips; out->fmt = vkfmt; out->bpp = bpp ? bpp : 4;
    out->storage = storage ? 1 : 0; out->mtl_type = mtl_type; out->layers = layers; out->a8 = a8 ? 1u : 0u;
    { uint32_t bb = 0; if (nvmtl_vk_format_block(vkfmt, &out->bw, &out->bh, &bb)) { out->bpp = bb; out->storage = 0; storage = 0; } }
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, (mtl_type == 5 || mtl_type == 6) ? VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT : 0, mtl_type == 7 ? VK_IMAGE_TYPE_3D : mtl_type < 2 ? VK_IMAGE_TYPE_1D : VK_IMAGE_TYPE_2D,
        fmt, { w, h, mtl_type == 7 ? layers : 1 }, mips, mtl_type == 7 ? 1 : layers, VK_SAMPLE_COUNT_1_BIT, VK_IMAGE_TILING_OPTIMAL,
        (out->bw > 1 || fmt == VK_FORMAT_A8_UNORM_KHR ? 0 : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) | VK_IMAGE_USAGE_TRANSFER_SRC_BIT |
        VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT | (storage ? VK_IMAGE_USAGE_STORAGE_BIT : 0),
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    out->usage = (uint32_t)ici.usage;
    nvmtl_own_views own;
    nvmtl_vk_image_mutable(&ici, out, &own);
    VKCK(nvmtl_opaque_CreateImage(g_dev, &ici, NULL, &out->img), "vkCreateImage");
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, out->img, &mr);
    if (ipool_image_bind((VkImage)out->img, &mr, out) != 0) {
        VKCK(nvmtl_alloc_opaque_image_mem(&mr, &out->mem, &out->sysmem, "colour"), "vkAllocateMemory(image)");
        out->alloc = mr.size;
        VKCK(pvkBindImageMemory(g_dev, out->img, out->mem, 0), "vkBindImageMemory");
    }
    return nvmtl_vk_image_view_create_range_aspect(out, vkfmt, a8, VK_IMAGE_ASPECT_COLOR_BIT, 0, mips, 0, mtl_type == 7 ? 1 : layers, mtl_type, &out->view);
}
#include <sys/sysctl.h>
/* A GPU with no display of its own (laptops whose screen is on the Intel or AMD GPU; the kernel sets
   debug.nvaccel_headless) hands frames to that GPU's WindowServer, which reads an IOSurface from system memory and
   cannot page our VRAM copy off. Apple's two-GPU Macs copy the discrete GPU's frames the same way. So on such a GPU,
   IOSurface textures are private per process and copied out after every GPU write. */
static int nvmtl_gpu_headless(void)
{
    static _Atomic int h = -1;
    int cur = atomic_load_explicit(&h, memory_order_acquire);
    if (cur >= 0) return cur;
    uint16_t vend = nvmtl_vk_vendor();
    if (!vend) return 1;
    /* AMD/Intel (NMXAccel): WindowServer draws into NMXGPU's framebuffer, so this device is always an app-only GPU */
    if (vend != 0x10de) {
        atomic_store_explicit(&h, 1, memory_order_release);
        nvlog("AMD/Intel GPU: IOSurfaces are copied out to system memory");
        return 1;
    }
    /* NVIDIA (NVAccel): Seatbelt-safe IORegistry check (no debug.nvaccel_headless sysctl).
     * NVAccel publishes IOGLBundleName == "AppleMetalOpenGLRenderer" only when display-owning. */
    int headless = 1;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
    if (s) {
        CFTypeRef gl = IORegistryEntryCreateCFProperty(s, CFSTR("IOGLBundleName"), kCFAllocatorDefault, 0);
        if (gl) {
            if (CFGetTypeID(gl) == CFStringGetTypeID() &&
                CFStringCompare((CFStringRef)gl, CFSTR("AppleMetalOpenGLRenderer"), 0) == kCFCompareEqualTo) {
                headless = 0;
            }
            CFRelease(gl);
        }
        IOObjectRelease(s);
    }
    atomic_store_explicit(&h, headless, memory_order_release);
    if (headless) nvlog("headless GPU: the display belongs to another GPU - IOSurfaces are copied out to system memory");
    return headless;
}
int nvmtl_vk_surface_share_on(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_NO_SURFACE_SHARE");
        on = pnvk_stage_import && g_extfd && g_linmod && !(e && e[0] == '1') && !nvmtl_gpu_headless();
        nvlog("item 7: IOSurface textures %s (NVK import %s, VK_KHR_external_memory_fd %s, DRM linear %s, NVMTL_NO_SURFACE_SHARE=%s)",
              on ? "live in the surface's family VRAM (one per surface, every process)" : "private per process (copies)",
              pnvk_stage_import ? "present" : "ABSENT", g_extfd ? "present" : "ABSENT", g_linmod ? "present" : "ABSENT", e ?: "unset");
    }
    return on;
}
static int nvmtl_vk_surface_mark_newest(uint32_t surfaceID, uint32_t plane, uint32_t flags)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_NO_SURFACE_PAGEOFF");
        on = pnvk_surface_dirty && !(e && e[0] == '1') && !nvmtl_gpu_headless();
        nvlog("after a GPU write, IOSurface VRAM is %s (NVK dirty export %s, NVMTL_NO_SURFACE_PAGEOFF=%s)",
              on ? "marked newest; a CPU lock / the display pipe pages it off (Apple's page-off)" : "copied out eagerly (old)",
              pnvk_surface_dirty ? "present" : "ABSENT", e ?: "unset");
    }
    if (!on || !g_dev) return -1;
    uint32_t st = pnvk_surface_dirty(g_dev, surfaceID, plane | flags);
    if (st == 0x80000007u) return 1;    /* NVRM_SS_BUSY: a try that found the accelerator lock taken */
    if (st) { static unsigned n; if (n++ < 8 || n % 2000 == 0) nvlog("surface %u dirty refused (%#x) - copy-out (%u so far)", surfaceID, st, n); }
    return st ? -1 : 0;
}
int nvmtl_vk_surface_dirty(uint32_t surfaceID, uint32_t plane) { return nvmtl_vk_surface_mark_newest(surfaceID, plane, 0); }
/* the same mark, given up instead of waiting when the accelerator lock is taken (NVRM_SS_PLANE_TRYLOCK; only an NVAccel
   that publishes NVAccelSurfaceWait is asked): 0 marked, 1 the lock was taken, -1 refused */
int nvmtl_vk_surface_dirty_try(uint32_t surfaceID, uint32_t plane) { return nvmtl_vk_surface_mark_newest(surfaceID, plane, 0x40000000u); }
// <wsmark> The same mark where the Vulkan driver has no NVK escape (ANV, the Intel GPU over XeGfx): on the accelerator's
// 'XGDR' connection, which WindowServer's sandbox already allows (libdrm sends ANV's DRM ioctls on it). Selector 1,
// scalars (surface ID, 1 pending / 0 ready) -> status, 0 = taken. An accelerator without it (XeGfxAccel before 0.9.4)
// answers kIOReturnBadArgument: not taken, and WindowServer keeps waiting for its composites itself. Without these marks
// WindowServer waited for every composite to finish: 41 % of its main thread, ~30 frames/s (2026-11-03 14:22).
static _Atomic io_connect_t g_xgdr_mark;
static pthread_mutex_t g_xgdr_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t g_xgdr_retry_after_ns = 0;
static io_connect_t nvmtl_xgdr_ensure(void)
{
    io_connect_t conn = atomic_load_explicit(&g_xgdr_mark, memory_order_acquire);
    if (conn) return conn;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    pthread_mutex_lock(&g_xgdr_lock);
    conn = atomic_load_explicit(&g_xgdr_mark, memory_order_acquire);
    if (!conn && (!g_xgdr_retry_after_ns || now >= g_xgdr_retry_after_ns)) {
        // NVAccel on NVIDIA, NMXAccel over XeGfx (nmx_accel_names.h), as the accelerator lookup above
        const int isIntel = nvmtl_vk_vendor() == 0x8086;
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(isIntel ? "NMXAccel" : "NVAccel"));
        if (!s) s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(isIntel ? "NVAccel" : "NMXAccel"));
        if (!s) {
            static unsigned noSvcLogged;
            if (noSvcLogged++ < 4u) nvlog("WindowServer marks: no NVAccel/NMXAccel service (will retry)");
            g_xgdr_retry_after_ns = now + 1000000000ull;
        } else {
            io_connect_t opened = 0;
            kern_return_t kr = IOServiceOpen(s, mach_task_self(), 0x58474452u /* 'XGDR' */, &opened);
            IOObjectRelease(s);
            if (kr != KERN_SUCCESS || !opened) {
                static unsigned openFailLogged;
                if (openFailLogged++ < 4u) nvlog("WindowServer marks: 'XGDR' connection refused (%#x, will retry)", kr);
                g_xgdr_retry_after_ns = now + 1000000000ull;
            } else {
                conn = opened;
                g_xgdr_retry_after_ns = 0;
                atomic_store_explicit(&g_xgdr_mark, opened, memory_order_release);
                nvlog("WindowServer marks: on the accelerator's 'XGDR' connection (no NVK escape in this Vulkan driver)");
            }
        }
    }
    pthread_mutex_unlock(&g_xgdr_lock);
    return conn;
}
static uint32_t nvmtl_xgdr_gpu_mark_rect_bands(uint32_t surfaceID, int pending, uint64_t packedDirty, uint64_t bandMask64)
{
    const io_connect_t conn = nvmtl_xgdr_ensure();
    if (!conn) return 0x80000002u;
    static _Atomic int sNoBands4;
    uint64_t in[6] = { surfaceID, pending ? 1u : 0u, packedDirty, bandMask64, 0, 0 };
    const int useBands = pending && bandMask64 != 0ULL && bandMask64 != ~0ULL &&
                         !atomic_load_explicit(&sNoBands4, memory_order_acquire);
    uint32_t nin = useBands ? 4u : ((pending && packedDirty) ? 3u : 2u);
    uint64_t out = 0x80000002u;
    uint32_t n = 1;
    // PENDING precedes submission. Only the final READY sees all surface-out writes.
    static _Atomic int sNoSeed;
    uint32_t raw = 0, seed = 0;
    if (!pending && surfaceID && !atomic_load_explicit(&sNoSeed, memory_order_acquire) &&
        nvmtl_ws_cpu_seed(surfaceID, &raw, &seed)) {
        in[3] = raw;
        in[4] = seed;
        in[5] = 1;
        nin = 6;
    }
    kern_return_t kr = IOConnectCallScalarMethod(conn, 1, in, nin, &out, &n);
    if (nin == 6 && kr == kIOReturnBadArgument) {
        atomic_store_explicit(&sNoSeed, 1, memory_order_release);
        n = 1;
        kr = IOConnectCallScalarMethod(conn, 1, in, 2, &out, &n);
    }
    if ((kr != KERN_SUCCESS || n != 1) && nin == 4u) {
        if (kr == kIOReturnBadArgument)
            atomic_store_explicit(&sNoBands4, 1, memory_order_release);
        nin = (pending && packedDirty) ? 3u : 2u;
        out = 0x80000002u; n = 1;
        kr = IOConnectCallScalarMethod(conn, 1, in, nin, &out, &n);
    }
    if ((kr != KERN_SUCCESS || n != 1) && nin == 3u) {
        out = 0x80000002u; n = 1;
        kr = IOConnectCallScalarMethod(conn, 1, in, 2, &out, &n);
    }
    if (kr != KERN_SUCCESS || n != 1) {
        static unsigned logged;
        if (logged++ < 4) nvlog("WindowServer marks: selector 1 answered %#x (XeGfxAccel before 0.9.4?)", kr);
        return 0x80000002u;
    }
    return (uint32_t)out;
}
static uint32_t nvmtl_xgdr_gpu_mark_rect(uint32_t surfaceID, int pending, uint64_t packedDirty)
{
    return nvmtl_xgdr_gpu_mark_rect_bands(surfaceID, pending, packedDirty, 0ULL);
}
int nvmtl_vk_scale_ctl(uint32_t srcSid, uint32_t dstSid, uint64_t *outVal)
{
    const io_connect_t conn = nvmtl_xgdr_ensure();
    if (!conn) return -1;
    uint64_t in[2] = { srcSid, dstSid }, out = 0;
    uint32_t n = 1;
    kern_return_t kr = IOConnectCallScalarMethod(conn, 2, in, 2, &out, &n);
    if (kr != KERN_SUCCESS || n != 1) return -1;
    if (outVal) *outVal = out;
    return 0;
}
static _Atomic int g_xgdr_foreign_state; /* 0 = unknown/retryable, 1 = enabled, -1 = disabled */
static _Atomic uint32_t g_xgdr_foreign_caps;
static pthread_mutex_t g_xgdr_foreign_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t g_xgdr_foreign_retry_after_ns = 0;

static int nvmtl_xgdr_foreign_ready(void)
{
    const int st = atomic_load_explicit(&g_xgdr_foreign_state, memory_order_acquire);
    if (st != 0) return st > 0;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    pthread_mutex_lock(&g_xgdr_foreign_lock);
    int cur = atomic_load_explicit(&g_xgdr_foreign_state, memory_order_acquire);
    if (cur == 0 && (!g_xgdr_foreign_retry_after_ns || now >= g_xgdr_foreign_retry_after_ns)) {
        const uint16_t vid = nvmtl_vk_vendor();
        const char *e = getenv("NVMTL_NO_FOREIGN_SURF_SYNC");
        if ((e && e[0] && e[0] != '0') || (vid != 0u && vid != 0x8086u)) {
            atomic_store_explicit(&g_xgdr_foreign_state, -1, memory_order_release);
            cur = -1;
        } else if (vid == 0u) {
            /* Vendor not initialized yet: retry once accelerator is bound. */
            g_xgdr_foreign_retry_after_ns = now + 100000000ull;
        } else {
            const io_connect_t conn = nvmtl_xgdr_ensure();
            if (!conn) {
                g_xgdr_foreign_retry_after_ns = now + 1000000000ull;
            } else {
                uint64_t in[15];
                uint32_t nin = 0;
                (void)nvmtl_pack_foreign_sids(NVMTL_FOREIGN_OP_PROBE, NULL, 0, in, &nin);
                uint64_t out = 1;
                uint32_t nout = 1;
                kern_return_t kr = IOConnectCallScalarMethod(conn, 4, in, nin, &out, &nout);
                if (kr == KERN_SUCCESS && nout == 1 && out == 0) {
                    /* Capability probe (r73): OP_PROBE | (1u << 16) returns 0x30000 on 0.9.19
                     * (bit 16 = READ_ONLY, bit 17 = NO_ACQUIRE_ON_FAIL), 0 on 0.9.18.
                     * Require a conclusive reply before latching enabled (P0-02): a transient
                     * error or malformed reply retries instead of latching caps=0 permanently. */
                    uint32_t caps = 0u;
                    int capsConclusive = 0;
                    uint64_t capIn[15];
                    uint32_t capNin = 0;
                    (void)nvmtl_pack_foreign_sids(NVMTL_FOREIGN_OP_PROBE | NVMTL_FOREIGN_FLAG_READ_ONLY,
                                                  NULL, 0, capIn, &capNin);
                    uint64_t capOut = 0;
                    uint32_t capNout = 1;
                    kern_return_t ckr = IOConnectCallScalarMethod(conn, 4, capIn, capNin, &capOut, &capNout);
                    if (ckr == KERN_SUCCESS && capNout == 1 && capOut != 0x80000002ull &&
                        (capOut == 0ull || ((capOut & 0xffff0000ull) != 0ull && (capOut & 0xffffull) == 0ull))) {
                        caps = (uint32_t)(capOut & 0xffff0000u);
                        capsConclusive = 1;
                    } else if (ckr == kIOReturnBadArgument) {
                        caps = 0u;
                        capsConclusive = 1;
                    }
                    if (capsConclusive) {
                        atomic_store_explicit(&g_xgdr_foreign_caps, caps, memory_order_release);
                        atomic_store_explicit(&g_xgdr_foreign_state, 1, memory_order_release);
                        g_xgdr_foreign_retry_after_ns = 0;
                        cur = 1;
                        nvlog("foreign-surf: XGDR selector 4 enabled in %s (caps=%#x)", getprogname() ?: "?", caps);
                    } else {
                        static unsigned capFailLogged;
                        if (capFailLogged++ < 4u)
                            nvlog("foreign-surf: capability probe inconclusive (ckr=%#x out=%#llx) - retrying", ckr, (unsigned long long)capOut);
                        g_xgdr_foreign_retry_after_ns = now + 1000000000ull;
                    }
                } else {
                    static unsigned probeFailLogged;
                    if (probeFailLogged++ < 4u)
                        nvlog("foreign-surf: XGDR selector 4 unavailable (kr=%#x out=%llu) - retrying later", kr, (unsigned long long)out);
                    g_xgdr_foreign_retry_after_ns = now + ((kr == kIOReturnBadArgument || kr == kIOReturnUnsupported) ? 5000000000ull : 1000000000ull);
                }
            }
        }
    }
    pthread_mutex_unlock(&g_xgdr_foreign_lock);
    return cur > 0;
}
struct nvmtl_xgdr_send_ctx {
    io_connect_t conn;
    kern_return_t fail_kr; /* First non-KERN_SUCCESS error; never overwritten by rollback (P1-01). */
};
static int nvmtl_xgdr_foreign_send(const uint64_t scalars[15], uint32_t scalarCount, void *ctx)
{
    struct nvmtl_xgdr_send_ctx *sc = (struct nvmtl_xgdr_send_ctx *)ctx;
    const io_connect_t conn = sc ? sc->conn : atomic_load_explicit(&g_xgdr_mark, memory_order_acquire);
    if (!conn) {
        if (sc && sc->fail_kr == KERN_SUCCESS) sc->fail_kr = kIOReturnNotOpen;
        return -1;
    }
    uint64_t out = 0;
    uint32_t nout = 1;
    kern_return_t kr = IOConnectCallScalarMethod(conn, 4, scalars, scalarCount, &out, &nout);
    if (kr != KERN_SUCCESS && sc && sc->fail_kr == KERN_SUCCESS) sc->fail_kr = kr;
    if (kr != KERN_SUCCESS || nout != 1) return -1;
    return (out > 0x7fffffffULL) ? -1 : (int)out;
}
static int nvmtl_xgdr_foreign_call_ex(uint32_t op, const uint32_t *sids, uint32_t count,
                                      int noAcquireOnFail, kern_return_t *outFailKr,
                                      uint32_t *outLeaked, uint32_t *outLeakedCount)
{
    if (outFailKr) *outFailKr = KERN_SUCCESS;
    if (outLeakedCount) *outLeakedCount = 0u;
    if (!sids || !count) return 0;
    if (!nvmtl_xgdr_foreign_ready()) return -1;
    struct nvmtl_xgdr_send_ctx sctx = { atomic_load_explicit(&g_xgdr_mark, memory_order_acquire), KERN_SUCCESS };
    const int rc = nvmtl_foreign_dispatch_chunks_ex2(op, sids, count, noAcquireOnFail, nvmtl_xgdr_foreign_send, &sctx,
                                                     outLeaked, outLeakedCount);
    if (outFailKr) *outFailKr = sctx.fail_kr;
    return rc;
}
int nvmtl_vk_foreign_surf_ready(void)
{
    return nvmtl_xgdr_foreign_ready();
}
uint32_t nvmtl_vk_foreign_surf_caps(void)
{
    if (!nvmtl_xgdr_foreign_ready()) return 0u;
    return atomic_load_explicit(&g_xgdr_foreign_caps, memory_order_acquire);
}
int nvmtl_vk_foreign_surf_mark(const uint32_t *sids, uint32_t count, int pending)
{
    return nvmtl_xgdr_foreign_call_ex(pending ? NVMTL_FOREIGN_OP_MARK_PENDING : NVMTL_FOREIGN_OP_MARK_READY,
                                      sids, count, 1, NULL, NULL, NULL);
}
static int nvmtl_vk_foreign_surf_release_flags(uint32_t flags, const uint32_t *sids, uint32_t count,
                                               uint32_t *outFailed, uint32_t *outFailedCount)
{
    if (outFailedCount) *outFailedCount = 0u;
    if (!sids || !count) return 0;
    if (!nvmtl_xgdr_foreign_ready()) {
        if (outFailed && outFailedCount) {
            uint32_t nf = 0u;
            for (uint32_t k = 0; k < count; k++) if (sids[k] != 0u) outFailed[nf++] = sids[k];
            *outFailedCount = nf;
        }
        return -1;
    }
    uint32_t localFailed[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t *failBuf = outFailed ? outFailed : localFailed;
    uint32_t nFail = 0u;
    struct nvmtl_xgdr_send_ctx sctx = { atomic_load_explicit(&g_xgdr_mark, memory_order_acquire), KERN_SUCCESS };
    int rc = nvmtl_foreign_dispatch_release_chunks_flags(flags, sids, count, nvmtl_xgdr_foreign_send, &sctx,
                                                         failBuf, &nFail);
    if (rc < 0 && (flags & NVMTL_FOREIGN_FLAG_READ_ONLY) && sctx.fail_kr == kIOReturnBadArgument && nFail > 0u) {
        /* Backward-compat guard (P0-01): replay ONLY unconfirmed chunks (never already-released chunks). */
        atomic_fetch_and_explicit(&g_xgdr_foreign_caps, ~NVMTL_FOREIGN_CAP_READ_ONLY, memory_order_acq_rel);
        uint32_t retrySids[NVMTL_FOREIGN_BUF_SIDS];
        const uint32_t nRetry = nFail > NVMTL_FOREIGN_BUF_SIDS ? NVMTL_FOREIGN_BUF_SIDS : nFail;
        memcpy(retrySids, failBuf, nRetry * sizeof(uint32_t));
        sctx.fail_kr = KERN_SUCCESS;
        nFail = 0u;
        rc = nvmtl_foreign_dispatch_release_chunks_flags(0u, retrySids, nRetry, nvmtl_xgdr_foreign_send, &sctx,
                                                         failBuf, &nFail);
    }
    if (outFailedCount) *outFailedCount = nFail;
    return rc;
}
int nvmtl_vk_foreign_surf_release(const uint32_t *sids, uint32_t count, uint32_t *outFailed, uint32_t *outFailedCount)
{
    return nvmtl_vk_foreign_surf_release_flags(0u, sids, count, outFailed, outFailedCount);
}
int nvmtl_vk_foreign_surf_release_ro(const uint32_t *sids, uint32_t count, uint32_t *outFailed, uint32_t *outFailedCount)
{
    /* Honor caller's per-hold acquisition mode unconditionally (P0-01): never consult mutable global caps. */
    return nvmtl_vk_foreign_surf_release_flags(NVMTL_FOREIGN_FLAG_READ_ONLY, sids, count, outFailed, outFailedCount);
}
int nvmtl_vk_foreign_surf_wait(const uint32_t *sids, uint32_t count)
{
    return nvmtl_xgdr_foreign_call_ex(NVMTL_FOREIGN_OP_WAIT_READY, sids, count, 1, NULL, NULL, NULL);
}
static uint32_t nvmtl_surface_job_call(const uint64_t *in, uint32_t n, void *failed)
{
    uint64_t out = 0;
    uint32_t nout = 1;
    const io_connect_t conn = atomic_load_explicit(&g_xgdr_mark, memory_order_acquire);
    if (conn && IOConnectCallScalarMethod(conn, 4, in, n, &out, &nout) == KERN_SUCCESS && nout == 1) return (uint32_t)out;
    if (failed) *(bool *)failed = true;
    return 0u;
}
uint32_t nvmtl_vk_surface_job_start(const uint32_t *sids, uint32_t count, uint32_t writes)
{
    return nvmtl_surface_job_send(sids, count, writes, nvmtl_surface_job_call, NULL);
}
uint32_t nvmtl_vk_surface_job_end(uint32_t job, const uint32_t *sids, uint32_t count, bool *failed)
{
    uint64_t in[1u + NVMTL_FOREIGN_MAX_SIDS / 2u] = { NVMTL_FOREIGN_OP_JOB_END | count << 8 | (uint64_t)job << 32 };
    for (uint32_t k = 0u; k < count; k++) in[1u + k / 2u] |= (uint64_t)sids[k] << (k & 1u ? 32 : 0);
    return nvmtl_surface_job_call(in, 1u + (count + 1u) / 2u, failed);
}
static int nvmtl_vk_foreign_surf_wait_and_mark_ex(const uint32_t *sids, uint32_t count, int readOnly, int *outUsedRO,
                                                  uint32_t *outLeaked, uint32_t *outLeakedCount)
{
    if (outUsedRO) *outUsedRO = 0;
    if (outLeakedCount) *outLeakedCount = 0u;
    if (!sids || !count) return 0;
    if (!nvmtl_xgdr_foreign_ready()) return -1;
    static _Atomic int sNoFused;
    const uint32_t caps = atomic_load_explicit(&g_xgdr_foreign_caps, memory_order_acquire);
    int useRO = (readOnly && (caps & NVMTL_FOREIGN_CAP_READ_ONLY)) ? 1 : 0;
    const int noAcquireOnFail = (caps & NVMTL_FOREIGN_CAP_NO_ACQUIRE_ON_FAIL) ? 1 : 0;
    if (!atomic_load_explicit(&sNoFused, memory_order_acquire)) {
        kern_return_t kr = KERN_SUCCESS;
        uint32_t nLeaked = 0u;
        int rc = nvmtl_xgdr_foreign_call_ex(
            NVMTL_FOREIGN_OP_WAIT_AND_MARK | (useRO ? NVMTL_FOREIGN_FLAG_READ_ONLY : 0u),
            sids, count, noAcquireOnFail, &kr, outLeaked, &nLeaked);
        if (nLeaked > 0u) {
            /* Rollback left unconfirmed holds in kernel (P1-C): report exact leaked SIDs + mode to caller
             * for cleanup and NEVER blindly retry/reacquire on top of live holds. */
            if (outUsedRO && useRO) *outUsedRO = 1;
            if (outLeakedCount) *outLeakedCount = nLeaked;
            return rc;
        }
        if (rc < 0 && useRO && kr == kIOReturnBadArgument) {
            /* Backward-compat guard: kernel rejected bit 16 -> latch off READ_ONLY and retry plain op. */
            atomic_fetch_and_explicit(&g_xgdr_foreign_caps, ~NVMTL_FOREIGN_CAP_READ_ONLY, memory_order_acq_rel);
            useRO = 0;
            kr = KERN_SUCCESS;
            rc = nvmtl_xgdr_foreign_call_ex(NVMTL_FOREIGN_OP_WAIT_AND_MARK, sids, count, noAcquireOnFail, &kr,
                                            outLeaked, &nLeaked);
            if (nLeaked > 0u) {
                if (outLeakedCount) *outLeakedCount = nLeaked;
                return rc;
            }
        }
        if (rc >= 0) {
            if (outUsedRO && rc == NVMTL_FOREIGN_STATUS_OK && useRO) *outUsedRO = 1;
            return rc;
        }
        if (kr != kIOReturnBadArgument) return rc;
        const int wrc = nvmtl_vk_foreign_surf_wait(sids, count);
        if (wrc != NVMTL_FOREIGN_STATUS_OK) return wrc;
        const int mrc = nvmtl_xgdr_foreign_call_ex(NVMTL_FOREIGN_OP_MARK_PENDING, sids, count, 1, NULL,
                                                   outLeaked, outLeakedCount);
        /* Only latch sNoFused when BOTH non-fused wait and mark return OK (0) cleanly (older kext
         * without fused op), never on TIMEOUT (1), DEADLOCK (2), CAP_REJECTED (3), or transport error (N02). */
        if (mrc == NVMTL_FOREIGN_STATUS_OK)
            atomic_store_explicit(&sNoFused, 1, memory_order_release);
        return mrc;
    }
    const int wrc = nvmtl_vk_foreign_surf_wait(sids, count);
    if (wrc != NVMTL_FOREIGN_STATUS_OK) return wrc;
    return nvmtl_xgdr_foreign_call_ex(NVMTL_FOREIGN_OP_MARK_PENDING, sids, count, 1, NULL,
                                      outLeaked, outLeakedCount);
}
int nvmtl_vk_foreign_surf_wait_and_mark(const uint32_t *sids, uint32_t count, uint32_t *outLeaked, uint32_t *outLeakedCount)
{
    return nvmtl_vk_foreign_surf_wait_and_mark_ex(sids, count, 0, NULL, outLeaked, outLeakedCount);
}
int nvmtl_vk_foreign_surf_wait_and_mark_ro(const uint32_t *sids, uint32_t count, int *outUsedRO,
                                           uint32_t *outLeaked, uint32_t *outLeakedCount)
{
    return nvmtl_vk_foreign_surf_wait_and_mark_ex(sids, count, 1, outUsedRO, outLeaked, outLeakedCount);
}
// WindowServer completion mark (NVAccel nvSurfGpuEscape), on NVK's surface escape: 0 = the kernel took it
uint32_t nvmtl_vk_surface_gpu_mark_rect_bands(uint32_t surfaceID, int pending, uint64_t packedDirty, uint64_t bandMask64)
{
    if (!pnvk_surface_dirty) return nvmtl_xgdr_gpu_mark_rect_bands(surfaceID, pending, packedDirty, bandMask64);
    if (!g_dev) return 0x80000002u;
    return pnvk_surface_dirty(g_dev, surfaceID, 0x80000000u | (pending ? 1u : 0u));
}
uint32_t nvmtl_vk_surface_gpu_mark_rect(uint32_t surfaceID, int pending, uint64_t packedDirty)
{
    return nvmtl_vk_surface_gpu_mark_rect_bands(surfaceID, pending, packedDirty, 0ULL);
}
uint32_t nvmtl_vk_surface_gpu_mark(uint32_t surfaceID, int pending)
{
    return nvmtl_vk_surface_gpu_mark_rect(surfaceID, pending, 0u);
}
/* 1 when NVAccel publishes NVAccelSurfaceWait: its page-off waits for a surface WindowServer's GPU is still writing */
int nvmtl_vk_accel_surface_wait(void)
{
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
    // <wsmark> NMXAccel over XeGfx (nmx_accel_names.h) publishes NVAccelSurfaceWait too. Looked up only as NVAccel, the
    // Intel desktop kept the late release order with its kernel waits on (2026-11-03 15:44: "marked newest after the GPU
    // finishes"), and every swap that waited in a transaction for a mark the completion thread could only send after
    // publishing (which needs the accelerator) ran into the 100 ms timeout: 116 timeouts, 116 late ready marks.
    if (!s) s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (!s) return 0;
    CFTypeRef v = IORegistryEntryCreateCFProperty(s, CFSTR("NVAccelSurfaceWait"), kCFAllocatorDefault, 0);
    int on = 0;
    if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &on);
    if (v) CFRelease(v);
    IOObjectRelease(s);
    return on == 1;
}
int nvmtl_vk_surface_vram(uint32_t surfaceID, uint32_t plane, size_t need, nvk_buffer *out)
{
    memset(out, 0, sizeof *out);
    if (!nvmtl_vk_surface_share_on() || !need) return -1;
    uint32_t all = g_memp.memoryTypeCount >= 32 ? 0xffffffffu : ((1u << g_memp.memoryTypeCount) - 1u);
    int mt = memtype(all, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if (mt < 0) return -1;
    nvmtl_vram_rec r = { 3, surfaceID, plane, 0, (uint64_t)need };
    VkImportMemoryFdInfoKHR imp = { VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR, NULL, VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT,
                                    open("/dev/null", O_RDONLY | O_CLOEXEC) };
    if (imp.fd < 0) return -1;
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &imp, need, (uint32_t)mt };
    VkDeviceMemory m = VK_NULL_HANDLE;
    pnvk_stage_import(&r);
    VkResult vr = pvkAllocateMemory(g_dev, &mai, NULL, &m);
    pnvk_stage_import(NULL);
    if (vr != VK_SUCCESS) {
        close(imp.fd);
        static unsigned n; if (n++ < 8 || n % 1000 == 0)
            nvlog("item 7: surface %u plane %u: family VRAM import refused (%d) - private image + copies (%u so far)", surfaceID, plane, (int)vr, n);
        return -1;
    }
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, need,
                               VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer b = VK_NULL_HANDLE;
    if (pvkCreateBuffer(g_dev, &bci, NULL, &b) != VK_SUCCESS || pvkBindBufferMemory(g_dev, b, m, 0) != VK_SUCCESS) {
        if (b) pvkDestroyBuffer(g_dev, b, NULL);
        pvkFreeMemory(g_dev, m, NULL);
        nvlog("item 7: surface %u: a buffer over the imported VRAM was refused - private", surfaceID);
        return -1;
    }
    out->buf = b; out->mem = m; out->size = need; out->alloc = 0; out->imported = 1;
    g_buf_made++;
    return 0;
}
int nvmtl_vk_image_create_fmt(uint32_t w, uint32_t h, int bgra, nvk_image *out) { return nvmtl_vk_image_create_mips(w, h, bgra, 1, out); }

int nvmtl_vk_image_create(uint32_t w, uint32_t h, nvk_image *out) { return nvmtl_vk_image_create_fmt(w, h, 0, out); }

#define NVMTL_NBUF   32
#define NVMTL_NTEX   128
#define NVMTL_ADDRESS_BINDING (NVMTL_NBUF + NVMTL_NTEX + NVMTL_NSAMP)
#define NVMTL_ADDRESS_BINDING_NUMBER 640
#define NVMTL_BINDING_NUMBER(i) ((i) == NVMTL_ADDRESS_BINDING ? NVMTL_ADDRESS_BINDING_NUMBER : \
                                 (i) >= NVMTL_STEX_BASE ? NVMTL_STEX_BINDING_NUMBER + ((i) - NVMTL_STEX_BASE) : (i))
#define NVMTL_NSTEX 128
#define NVMTL_STEX_BASE (NVMTL_ADDRESS_BINDING + 1)
#define NVMTL_STEX_BINDING_NUMBER 480
#define NVMTL_NBIND (NVMTL_STEX_BASE + NVMTL_NSTEX)
#define NVMTL_STEX_DESCS (2 * NVMTL_NSTEX - 1)   /* 128 single bindings; binding 480 holds 127 more */
#define NVMTL_DISPATCH_PC_BYTES 84   /* the translator's KERNEL_DISPATCH_PUSH_CONSTANT_SIZE */
_Static_assert(NVMTL_NTEX == 128, "nvmtl_addr_tex_* helpers assume 128 texture slots");
_Static_assert(NVMTL_STEX_BINDING_NUMBER == 480 && NVMTL_NSTEX == 128, "nvmtl_spirv_stex_hi() scans for this band by value");

int nvmtl_vk_dual_src(void) { return g_dual; }
int nvmtl_spirv_has_index1(const void *p, size_t n)
{
    const uint32_t *w = (const uint32_t *)p; size_t nw = n / 4;
    if (!p || nw < 5 || w[0] != 0x07230203u) return 0;
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || i + wc > nw) return 0;
        if (op == 71 && wc == 4 && w[i + 2] == 32 && w[i + 3] == 1) return 1;
        i += wc;
    }
    return 0;
}
static int ensure_bindless_heap(void);
static int g_heap_sampler_binding;
// Every sampled texture reaches its shader through set 2, so nearly every program has the heap. Only one with a module
// that uses bindings 2 to 4 can write through it: until then no texture needs GENERAL, a storage slot or a barrier.
static _Atomic int g_heap_written;
// Bindings 2 to 4 have fewer slots than binding 0 and nothing checks the index. A texture got a slot beyond them because
// no shader could write: from then on none may.
static _Atomic int g_heap_overflow;
static int nvmtl_heap_writer(const char *what)
{
    atomic_store(&g_heap_written, 1);
    if (!atomic_load(&g_heap_overflow)) return 1;
    nvlog("vk: %s writes through the bindless heap, but more textures hold ids than it has slots to write - refused", what);
    return 0;
}
static int nvmtl_spirv_bands_ok(const void *p, size_t n, const char *what)
{
    const uint32_t *w = (const uint32_t *)p; size_t nw = n / 4;
    if (!p || (n & 3) || nw < 5 || w[0] != 0x07230203u) return 0;
    const uint32_t bound = w[3];
    uint8_t *heap = bound && bound < (1u << 24) ? (uint8_t *)calloc(bound, 1) : NULL;
    if (!heap) return 0;
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || wc > nw - i || (op == 71 && (wc < 3 || w[i + 1] >= bound ||
            ((w[i + 2] == 33 || w[i + 2] == 34) && wc != 4)))) { free(heap); return 0; }
        if (op == 71 && wc == 4 && w[i + 2] == 34 && w[i + 3] == 2) heap[w[i + 1]] = 1;
        i += wc;
    }
    int ok = 1;
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (op == 71 && wc == 4 && w[i + 2] == 33) {
            uint32_t id = w[i + 1], b = w[i + 3];
            int inheap = heap[id];
            // Cached modules may have been translated with a different set 2.
            if (inheap && (b > 4 || ensure_bindless_heap() || (b == 1 && !g_heap_sampler_binding) ||
                           (b >= 2 && !nvmtl_vk_heap_extended()))) {
                nvlog("vk: %s needs unavailable set 2 binding %u", what, b);
                ok = 0;
                break;
            }
            if (inheap && b >= 2 && !nvmtl_heap_writer(what)) { ok = 0; break; }
            if (!inheap && !(b < NVMTL_ADDRESS_BINDING || b == NVMTL_ADDRESS_BINDING_NUMBER ||
                             (b >= NVMTL_STEX_BINDING_NUMBER && b < NVMTL_STEX_BINDING_NUMBER + NVMTL_NSTEX))) {
                const char *band = b >= 192 && b < 200 ? "[[color(n)]] framebuffer fetch (programmable blending)"
                                 : b >= 200 && b < 480 ? "imageblock / tile memory" : "no band this driver builds";
                static _Atomic int said;
                if (said++ < 8)
                    nvlog("vk: %s declares descriptor binding %u — %s, a band this device's set layout does not have; built "
                          "(a read that survives constant folding still stops in NVK's descriptor lowering)", what, b, band);
                // Mesa divides by the size of the binding: a tile function made into a compute pipeline ended the process
                if (b >= 200 && b < 480) { ok = 0; break; }
            }
        }
        i += wc;
    }
    free(heap);
    return ok;
}
static int nvmtl_spirv_bmask(const void *p, size_t n, uint64_t out[4])
{
    const uint32_t *w = (const uint32_t *)p; size_t nw = n / 4;
    memset(out, 0, 4 * sizeof *out);
    if (!p || nw < 5 || w[0] != 0x07230203u) return 0;
    // the bindless texture heap (set 2, bound once per command buffer) has bindings of its own: its binding 0 is not
    // the stage's buffer 0, and counting it put every textured draw on the slow descriptor path
    const uint32_t bound = w[3];
    uint8_t *heap = bound && bound < (1u << 24) ? (uint8_t *)calloc(bound, 1) : NULL;
    if (!heap) return 0;
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || i + wc > nw) { free(heap); return 0; }
        if (op == 71 && wc == 4 && w[i + 2] == 34 && w[i + 3] == 2 && w[i + 1] < bound) heap[w[i + 1]] = 1;
        i += wc;
    }
    int ok = 1;
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (op == 71 && wc == 4 && w[i + 2] == 33 && !(w[i + 1] < bound && heap[w[i + 1]])) {
            uint32_t b = w[i + 3];
            if (b == NVMTL_ADDRESS_BINDING_NUMBER) out[NVMTL_ADDRESS_BINDING >> 6] |= 1ull << (NVMTL_ADDRESS_BINDING & 63);
            else if (b < NVMTL_ADDRESS_BINDING) out[b >> 6] |= 1ull << (b & 63);
            else if (!(b >= NVMTL_STEX_BINDING_NUMBER && b < NVMTL_STEX_BINDING_NUMBER + NVMTL_NSTEX)) { ok = 0; break; }
        }
        i += wc;
    }
    free(heap);
    return ok;
}
enum { NVMTL_SLOT_NONE = 0, NVMTL_SLOT_BUF, NVMTL_SLOT_TEX, NVMTL_SLOT_SAMP, NVMTL_SLOT_TEXBUF, NVMTL_SLOT_TWIN };
typedef struct { uint8_t kind, general; void *h; size_t off; size_t size; uint64_t address; } nvmtl_slot;
// Every handle a slot holds is an NVK object pointer (VkBuffer, VkImageView, VkSampler, VkBufferView), and NVK reads
// through each one in vkUpdateDescriptorSets. A value that is not an 8-byte-aligned user address cannot be a live
// object, and NVK faults on it: WindowServer died a few seconds after each start on RTX 3060 machines with a buffer
// handle of 0x01006000000748c0 and a sampler handle of 0xa3 in a descriptor write. Such a slot binds the dummy instead
// and the log says whether the handle was bad when it was bound or the slot changed after binding.
static int nvmtl_handle_plausible(const void *h)
{
    const uintptr_t v = (uintptr_t)h;
    return v >= 0x10000 && v < (1ull << 47) && !(v & 7);
}
static const nvmtl_slot *nvmtl_slot_checked(const nvmtl_slot *sl, uint32_t which, uint32_t binding)
{
    if (!sl || sl->kind == NVMTL_SLOT_NONE || !sl->h || nvmtl_handle_plausible(sl->h)) return sl;
    static int said;
    if (said < 8) {
        said++;
        nvlog("vk: binding %u of set %u (kind %u) holds handle 0x%llx after it was bound, which cannot be a live object - "
              "the dummy is written instead (said up to 8 times)", binding, which, sl->kind, (unsigned long long)(uintptr_t)sl->h);
    }
    return NULL;
}
enum { NVMTL_TABLE_TEXTURES = 1, NVMTL_TABLE_SAMPLERS = 2, NVMTL_TABLE_PRESENCE = 4 };
#define NVMTL_EMB_KEYMAX 480
static int nvmtl_dirty_only_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_NO_DIRTYONLY"); on = !(e && *e && *e != '0');
        nvlog("vk: dirty-only bindings %s (NVMTL_NO_DIRTYONLY=%s)", on ? "ON - unchanged descriptors are copied, unchanged argument-buffer tables skipped" : "OFF", e ? e : "unset"); }
    return on;
}
#define NVMTL_FRAG_SLOTS 4
typedef struct {
    void *layout;
    uint64_t mask[4], general[2], table_mode;
    uint8_t twin[NVMTL_NSAMP];
    nvmtl_slot slots[NVMTL_FRAG_SLOTS];
} nvmtl_frag_key;
typedef struct { nvmtl_frag_key key; void *tab; VkDescriptorSet set; unsigned idx; } nvmtl_frag_set;
typedef struct { nvmtl_slot s[2][NVMTL_NBIND];
                 uint16_t used[2];
                 uint8_t dirty[2], last_heap[2], last_tbany[2]; VkDescriptorSet last[2]; unsigned last_idx[2]; uint32_t last_hi[2], last_array[2]; uint64_t lastw[2][4];
                 uint64_t chg[2][(NVMTL_NBIND + 63) / 64]; uint64_t texgen[2]; const void *emb_fn[2]; uint64_t emb_gen[2]; uint32_t emb_n[2];
                 /* The pipeline proven to fit last[], and the state that proof holds for; see nvmtl_hot_arm. */
                 const void *hot_p[2]; uint64_t hot_pipe[2], hot_texgen[2]; VkDescriptorSet hot_set[2]; uint8_t hot_table[2];
                 uint8_t address_tex_valid[2], address_tex_written[2];
                 uint64_t address_tex_dirty[2][(NVMTL_NTEX + 63) / 64];
                 uint32_t lastdyn[2]; void *lasttab[2];
                 uint64_t lasttb[2][7];   /* sampled texel, storage texel, 2D-array and binding-480 array masks */
                 uint64_t cube_mask[2][2]; /* texture slots in each set currently bound to a cube texture */
                 uint64_t last_general_tex[2][2]; /* sampled texture slots written as GENERAL in last[which] */
                 uint32_t last_storage16_bias[2];
                 nvk_level_run last_levels[2][NVK_LEVEL_RUNS];
                 uint8_t last_twin[2][NVMTL_NSAMP];
                 uint32_t last_twin_mask[2];
                 uint32_t off2[2], off4[2]; /* buffer slots whose offset is not a multiple of 2, of 4 */
                 /* samplers a shader brought itself, parked in sampler slots it leaves free, and what each displaced */
                 uint32_t park_mask[2]; uint8_t park_kind[2][NVMTL_NSAMP], park_saved_kind[2][NVMTL_NSAMP];
                 void *park_h[2][NVMTL_NSAMP], *park_saved[2][NVMTL_NSAMP]; size_t park_saved_off[2][NVMTL_NSAMP];
                 uint16_t bound_count[2];
                 uint64_t enc_tex[2][NVMTL_NTEX / 64]; /* textures the current encoder bound, for is_null_texture */
                 nvmtl_host_copy_bindings host_copies;
                 nvmtl_frag_set frag[8][2]; /* cleared with last[] before a pooled table is published */
                 // Payloads below are read only after address_tex_valid or emb_fn is published.
                 uint64_t address_tex[2][NVMTL_NTEX];
                 uint64_t emb_key[2][NVMTL_EMB_KEYMAX]; } nvmtl_bindtable;
_Static_assert(offsetof(nvmtl_bindtable, frag) < offsetof(nvmtl_bindtable, address_tex), "pooled reset must clear fragment sets");

static VkDescriptorSetLayout g_setLayout;
static __thread int          t_skip_suballoc_pool;
static VkDescriptorPool      g_empty_pool;
static VkDescriptorSet       g_empty_set;
static pthread_mutex_t       g_desc_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned              g_peak_sets, g_peak_fbs;
static nvk_buffer            g_dummyBuf;
static uint64_t              g_dummyBuf_addr;
static nvk_image             g_dummyImg;
#define NVMTL_BINDLESS_SLOTS      131072
#define NVMTL_BINDLESS_QUARANTINE 1024
#define NVMTL_BINDLESS_SAMPLER_SLOTS 2048   /* the translator's reflect::BINDLESS_SAMPLER_SLOTS; slot 0 stays the dummy */
static VkDescriptorSetLayout g_heapLayout; static VkDescriptorPool g_heapPool; static VkDescriptorSet g_heapSet;
static int g_heap_state;     /* 0 = untried, 1 = ready, -1 = unavailable/refused */
static pthread_mutex_t g_heap_lock = PTHREAD_MUTEX_INITIALIZER;
#define NVMTL_HEAP_PREFIX 8192u
#define NVMTL_HEAP_FIRST 6u
_Static_assert(NVMTL_HEAP_PREFIX > NVMTL_HEAP_FIRST + NVMTL_BINDLESS_QUARANTINE, "need live slots");
static int g_dummyTexStorage, g_dummies_ready, g_heap_extended;
typedef struct { uint32_t begin, end, next, head, count; } nvmtl_heap_range;
static nvmtl_heap_range g_sample_range = { 1, NVMTL_BINDLESS_SLOTS, 1 }, g_storage_range;
static uint32_t g_heap_fifo[NVMTL_BINDLESS_SLOTS], g_heap_live;

static nvk_image             g_dummyStex;
static VkSampler             g_dummySampler;
/* The translator's own sampler for read() of a cube, at the last sampler slot (Metal has 16, so no app binds it):
 * nearest, and every mip level. */
#define NVMTL_READ_SAMP (NVMTL_NBUF + NVMTL_NTEX + NVMTL_NSAMP - 1)
static VkSampler             g_readSampler;

#define NVMTL_SAMPLER_INTERN_CAP 65536u   /* ANV's maxSamplerAllocationCount */
#define NVMTL_SAMPLER_INTERN_BUCKETS 8192u
typedef struct { uint32_t words[17]; } nvmtl_sampler_key;
typedef struct {
    nvmtl_sampler_key key;
    VkSampler handle;
    uint64_t refs, owners;   // a zero-bias twin may also be a Metal state in its own right
    VkSampler twins[3];
    uint32_t mask, heap, run;   // run: slots from heap on, 4 with the twins, 1 without
    uint32_t state_next, handle_next;
    uint64_t free_ep;   // when the last owner let go: command buffers up to then may still read the slots
} nvmtl_sampler_intern_entry;
static nvmtl_sampler_intern_entry g_sampler_entries[NVMTL_SAMPLER_INTERN_CAP + 1];
static uint32_t g_sampler_state_heads[NVMTL_SAMPLER_INTERN_BUCKETS];
static uint32_t g_sampler_handle_heads[NVMTL_SAMPLER_INTERN_BUCKETS];
static uint32_t g_sampler_intern_next = 1, g_sampler_intern_free, g_sampler_intern_live;
static pthread_mutex_t g_sampler_intern_lock = PTHREAD_MUTEX_INITIALIZER;

static uint32_t nvmtl_sampler_float_bits(float value)
{
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static int nvmtl_sampler_make_key(const VkSamplerCreateInfo *s, nvmtl_sampler_key *key)
{

    const VkSamplerReductionModeCreateInfo *mode = s ? s->pNext : NULL;
    if (!s || s->sType != VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO ||
        (mode && (mode->sType != VK_STRUCTURE_TYPE_SAMPLER_REDUCTION_MODE_CREATE_INFO || mode->pNext)))
        return -1;
    *key = (nvmtl_sampler_key){{
        s->flags, s->magFilter, s->minFilter, s->mipmapMode,
        s->addressModeU, s->addressModeV, s->addressModeW,
        nvmtl_sampler_float_bits(s->mipLodBias), s->anisotropyEnable,
        nvmtl_sampler_float_bits(s->maxAnisotropy), s->compareEnable,
        s->compareOp, nvmtl_sampler_float_bits(s->minLod),
        nvmtl_sampler_float_bits(s->maxLod), s->borderColor,
        s->unnormalizedCoordinates, mode ? mode->reductionMode : VK_SAMPLER_REDUCTION_MODE_WEIGHTED_AVERAGE
    }};
    return 0;
}

static uint32_t nvmtl_sampler_key_bucket(const nvmtl_sampler_key *key)
{
    uint32_t hash = 2166136261u;
    for (size_t i = 0; i < sizeof(key->words) / sizeof(key->words[0]); ++i)
        hash = (hash ^ key->words[i]) * 16777619u;
    hash ^= hash >> 16;
    return hash & (NVMTL_SAMPLER_INTERN_BUCKETS - 1);
}

static uint32_t nvmtl_sampler_handle_bucket(VkSampler handle)
{
    uint64_t bits = (uint64_t)(uintptr_t)handle;
    bits ^= bits >> 33;
    bits *= UINT64_C(0xff51afd7ed558ccd);
    bits ^= bits >> 33;
    return (uint32_t)bits & (NVMTL_SAMPLER_INTERN_BUCKETS - 1);
}

static VkResult nvmtl_sampler_acquire(const VkSamplerCreateInfo *info, VkSampler *out)
{
    if (!out) return VK_ERROR_INITIALIZATION_FAILED;
    *out = VK_NULL_HANDLE;
    nvmtl_sampler_key key;
    if (nvmtl_sampler_make_key(info, &key)) return VK_ERROR_FEATURE_NOT_PRESENT;
    const uint32_t state_bucket = nvmtl_sampler_key_bucket(&key);
    pthread_mutex_lock(&g_sampler_intern_lock);
    for (uint32_t i = g_sampler_state_heads[state_bucket]; i; i = g_sampler_entries[i].state_next) {
        nvmtl_sampler_intern_entry *entry = &g_sampler_entries[i];
        if (memcmp(&entry->key, &key, sizeof(key)) != 0) continue;
        if (entry->refs == UINT64_MAX) {
            pthread_mutex_unlock(&g_sampler_intern_lock);
            return VK_ERROR_TOO_MANY_OBJECTS;
        }
        ++entry->refs;
        *out = entry->handle;
        pthread_mutex_unlock(&g_sampler_intern_lock);
        return VK_SUCCESS;
    }
    uint32_t capacity = g_lim.maxSamplerAllocationCount;
    if (capacity > NVMTL_SAMPLER_INTERN_CAP) capacity = NVMTL_SAMPLER_INTERN_CAP;
    if (g_sampler_intern_live >= capacity) {
        pthread_mutex_unlock(&g_sampler_intern_lock);
        return VK_ERROR_TOO_MANY_OBJECTS;
    }
    VkSampler handle = VK_NULL_HANDLE;
    VkResult result = pvkCreateSampler(g_dev, info, NULL, &handle);
    if (result != VK_SUCCESS || handle == VK_NULL_HANDLE) {
        pthread_mutex_unlock(&g_sampler_intern_lock);
        return result == VK_SUCCESS ? VK_ERROR_INITIALIZATION_FAILED : result;
    }
    uint32_t index;
    if (g_sampler_intern_free) {
        index = g_sampler_intern_free;
        g_sampler_intern_free = g_sampler_entries[index].state_next;
    } else {
        index = g_sampler_intern_next++;
    }
    uint32_t handle_bucket = nvmtl_sampler_handle_bucket(handle);
    g_sampler_entries[index] = (nvmtl_sampler_intern_entry){
        .key = key, .handle = handle, .refs = 1,
        .state_next = g_sampler_state_heads[state_bucket],
        .handle_next = g_sampler_handle_heads[handle_bucket]
    };
    g_sampler_state_heads[state_bucket] = index;
    g_sampler_handle_heads[handle_bucket] = index;
    ++g_sampler_intern_live;
    *out = handle;
    pthread_mutex_unlock(&g_sampler_intern_lock);
    return VK_SUCCESS;
}

static void nvmtl_sampler_release_locked(VkSampler handle)
{
    if (handle == VK_NULL_HANDLE) return;
    uint32_t *handle_link = &g_sampler_handle_heads[nvmtl_sampler_handle_bucket(handle)];
    while (*handle_link && g_sampler_entries[*handle_link].handle != handle)
        handle_link = &g_sampler_entries[*handle_link].handle_next;
    if (!*handle_link) { nvlog("sampler release: handle is not owned by the sampler interner"); return; }
    uint32_t index = *handle_link;
    nvmtl_sampler_intern_entry *entry = &g_sampler_entries[index];
    if (--entry->refs == 0) {
        *handle_link = entry->handle_next;
        uint32_t *state_link = &g_sampler_state_heads[nvmtl_sampler_key_bucket(&entry->key)];
        while (*state_link != index)
            state_link = &g_sampler_entries[*state_link].state_next;
        *state_link = entry->state_next;

        pvkDestroySampler(g_dev, handle, NULL);
        *entry = (nvmtl_sampler_intern_entry){ .state_next = g_sampler_intern_free };
        g_sampler_intern_free = index;
        --g_sampler_intern_live;
    }
}
static void nvmtl_sampler_release(VkSampler handle)
{
    pthread_mutex_lock(&g_sampler_intern_lock);
    nvmtl_sampler_release_locked(handle);
    pthread_mutex_unlock(&g_sampler_intern_lock);
}


int nvmtl_table_ubo(void)
{
    static int v = -1;
    if (v < 0) {
        const char *e = getenv("NVMTL_TABLE_SSBO");
        v = g_scalar_layout && !(e && e[0] == '1');
        nvlog("G1: address table (binding 640) is %s (NVMTL_TABLE_SSBO=%s, scalarBlockLayout %d, zero-dlopen)",
              v ? "a UNIFORM_BUFFER_DYNAMIC - an NVK constant bank, read with ldc" : "a STORAGE buffer (as before)", e ? e : "unset",
              g_scalar_layout);
    }
    return v;
}
static VkDescriptorType binding_type(uint32_t i)
{
    if (i == NVMTL_ADDRESS_BINDING && nvmtl_table_ubo()) return VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC;
    if (i >= NVMTL_STEX_BASE) return VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    if (i < NVMTL_NBUF || i == NVMTL_ADDRESS_BINDING) return VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
    if (i < NVMTL_NBUF + NVMTL_NTEX) return VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE;
    return VK_DESCRIPTOR_TYPE_SAMPLER;
}

static int g_descriptor_state;
static pthread_once_t g_descriptor_once = PTHREAD_ONCE_INIT;
static void nvmtl_vk_zero_dummies(void);
static int ensure_descriptors_init_impl(void)
{
    g_descriptor_state = -1;
    VkDescriptorSetLayoutBinding b[NVMTL_NBIND];
    for (uint32_t i = 0; i < NVMTL_NBIND; i++) {
        b[i].binding = NVMTL_BINDING_NUMBER(i); b[i].descriptorType = binding_type(i);
        /* an array of write textures is declared at binding 480 and indexed from there: give that binding every slot */
        b[i].descriptorCount = i == NVMTL_STEX_BASE ? NVMTL_NSTEX : 1;
        b[i].stageFlags = VK_SHADER_STAGE_ALL; b[i].pImmutableSamplers = NULL;
    }
    VkDescriptorSetLayoutCreateInfo lci = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, NVMTL_NBIND, b };
    static const VkDescriptorType texTypes[2] = { VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER };
    static const VkDescriptorType stexTypes[2] = { VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER };
    /* The list of pBindings[i] is element i. ANV looks it up by binding number: without the second copy it gives the storage
     * textures (480 and up) room for every type, samplers included, and a pool then holds a ninth of its sets. */
    static VkMutableDescriptorTypeListEXT mlists[NVMTL_STEX_BINDING_NUMBER + NVMTL_NSTEX];
    _Static_assert(NVMTL_NBIND <= NVMTL_STEX_BINDING_NUMBER, "the two copies must not overlap");
    VkMutableDescriptorTypeCreateInfoEXT mci = { VK_STRUCTURE_TYPE_MUTABLE_DESCRIPTOR_TYPE_CREATE_INFO_EXT, NULL, NVMTL_STEX_BINDING_NUMBER + NVMTL_NSTEX, mlists };
    g_mutable_layout = g_mutable;
    if (g_mutable_layout) {
        for (uint32_t i = 0; i < NVMTL_NBIND; i++) {
            mlists[i] = (VkMutableDescriptorTypeListEXT){ 0, NULL };
            if (b[i].descriptorType == VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE) { b[i].descriptorType = VK_DESCRIPTOR_TYPE_MUTABLE_EXT; mlists[i] = (VkMutableDescriptorTypeListEXT){ 2, texTypes }; }
            else if (b[i].descriptorType == VK_DESCRIPTOR_TYPE_STORAGE_IMAGE) { b[i].descriptorType = VK_DESCRIPTOR_TYPE_MUTABLE_EXT; mlists[i] = mlists[b[i].binding] = (VkMutableDescriptorTypeListEXT){ 2, stexTypes }; }
        }
        lci.pNext = &mci;
    }
    VKCK(pvkCreateDescriptorSetLayout(g_dev, &lci, NULL, &g_setLayout), "vkCreateDescriptorSetLayout");
    /* Allocate the 3 tiny dummy objects directly without triggering multi-MiB g_pool/g_ipool blocks. */
    t_skip_suballoc_pool = 1;
    int drc_buf = nvmtl_vk_buffer_create(256, 1, &g_dummyBuf);
    if (!drc_buf) {
        if (g_dummyBuf.map) memset(g_dummyBuf.map, 0, g_dummyBuf.size);
        g_dummyBuf_addr = nvmtl_vk_buffer_address(&g_dummyBuf);
    }
    int drc_img = (!drc_buf) ? nvmtl_vk_image_create_fmt(1, 1, 0, &g_dummyImg) : -1;
    int drc_stex = (!drc_buf && !drc_img) ? nvmtl_vk_image_create_ex2(1, 1, VK_FORMAT_R8G8B8A8_UNORM, 4, 0, 1, 1, &g_dummyStex) : -1;
    t_skip_suballoc_pool = 0;
    if (drc_buf || drc_img) return -1;
    if (drc_stex || !g_dummyStex.storage) {
        nvlog("vk: NO storage dummy image (RGBA8 storage refused) — a declared-but-unbound storage texture stays unwritten");
        g_dummyStex.view = NULL;
    }
    if (g_mutable && nvmtl_vk_texel_view_create(&g_dummyBuf, 0, 256, VK_FORMAT_R8G8B8A8_UNORM, 1, &g_dummyTexAlias, &g_dummyTexView, &g_dummyTexStorage)) {
        nvlog("vk: par3 NO texel dummy — texture buffers are turned OFF for this process (the layout stays mutable)"); g_mutable = 0; }
    // <wtl>
    /* The sampler a shader gets at a slot nothing was bound to. A Metal constexpr sampler defaults to mip_filter::none,
     * so this one reads level 0 only: with maxLod unclamped it picked a mip level, and CoreAnimation's Dock badge digit (a
     * 108x108 texture with seven never-filled levels, drawn into 46 px) sampled an empty level and vanished. */
    VkSamplerCreateInfo sci = { VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO };
    sci.magFilter = sci.minFilter = VK_FILTER_LINEAR; sci.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST; sci.maxLod = 0.25f;
    // </wtl>
    VKCK(nvmtl_sampler_acquire(&sci, &g_dummySampler), "sampler acquire (dummy)");
    VkSamplerCreateInfo rsci = { VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO };
    rsci.addressModeU = rsci.addressModeV = rsci.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE; rsci.maxLod = VK_LOD_CLAMP_NONE;
    VKCK(nvmtl_sampler_acquire(&rsci, &g_readSampler), "sampler acquire (read)");
    nvmtl_vk_zero_dummies();
    {
        VkDescriptorPoolSize esizes[5] = {
            { VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC, 1 },
            { VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, NVMTL_NBUF + 1 },
            { VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,  NVMTL_NTEX },
            { VK_DESCRIPTOR_TYPE_SAMPLER,        NVMTL_NSAMP },
            { VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,  NVMTL_STEX_DESCS } };
        VkDescriptorPoolCreateInfo epci = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, 0, 1, 5, esizes };
        static const VkDescriptorType emut4[4] = { VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER,
                                                   VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER };
        VkMutableDescriptorTypeListEXT eplists[5] = { { 0, NULL }, { 0, NULL }, { 4, emut4 }, { 0, NULL }, { 4, emut4 } };
        VkMutableDescriptorTypeCreateInfoEXT epmi = { VK_STRUCTURE_TYPE_MUTABLE_DESCRIPTOR_TYPE_CREATE_INFO_EXT, NULL, 5, eplists };
        if (g_mutable_layout) { esizes[2].type = VK_DESCRIPTOR_TYPE_MUTABLE_EXT; esizes[4].type = VK_DESCRIPTOR_TYPE_MUTABLE_EXT; epci.pNext = &epmi; }
        VkDescriptorPool epool = VK_NULL_HANDLE;
        VkDescriptorSet eset = VK_NULL_HANDLE;
        if (pvkCreateDescriptorPool(g_dev, &epci, NULL, &epool) == VK_SUCCESS) {
            VkDescriptorSetAllocateInfo eai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, epool, 1, &g_setLayout };
            if (pvkAllocateDescriptorSets(g_dev, &eai, &eset) == VK_SUCCESS) {
                VkDescriptorBufferInfo dummyB = { (VkBuffer)g_dummyBuf.buf, 0, VK_WHOLE_SIZE };
                VkDescriptorImageInfo  dummyI = { VK_NULL_HANDLE, (VkImageView)g_dummyImg.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
                VkDescriptorImageInfo  dummyS = { g_dummySampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
                VkDescriptorImageInfo  readS = { g_readSampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
                VkDescriptorImageInfo  dummySt = { VK_NULL_HANDLE, (VkImageView)g_dummyStex.view, VK_IMAGE_LAYOUT_GENERAL };
                VkWriteDescriptorSet *ew = (VkWriteDescriptorSet *)calloc(NVMTL_NBIND, sizeof *ew);
                if (ew) {
                    uint32_t nw = 0;
                    for (uint32_t i = 0; i < NVMTL_NBIND; i++) {
                        VkDescriptorType ty = binding_type(i);
                        const VkDescriptorBufferInfo *pb = NULL; const VkDescriptorImageInfo *pi = NULL;
                        if (ty == VK_DESCRIPTOR_TYPE_STORAGE_BUFFER || ty == VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC) pb = &dummyB;
                        else if (ty == VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE) pi = &dummyI;
                        else if (ty == VK_DESCRIPTOR_TYPE_SAMPLER) pi = i == NVMTL_READ_SAMP ? &readS : &dummyS;
                        else if (g_dummyStex.view) pi = &dummySt;
                        else continue;
                        ew[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, eset, NVMTL_BINDING_NUMBER(i), 0, 1, ty, pi, pb, NULL };
                    }
                    pvkUpdateDescriptorSets(g_dev, nw, ew, 0, NULL);
                    free(ew);
                    g_empty_pool = epool;
                    g_empty_set = eset;
                } else {
                    pvkDestroyDescriptorPool(g_dev, epool, NULL);
                }
            } else {
                pvkDestroyDescriptorPool(g_dev, epool, NULL);
            }
        }
    }
    nvlog("vk: descriptor model ready — set 0, %d bindings (buffers 0-%d, textures %d-%d, samplers %d-%d)",
          NVMTL_NBIND, NVMTL_NBUF - 1, NVMTL_NBUF, NVMTL_NBUF + NVMTL_NTEX - 1, NVMTL_NBUF + NVMTL_NTEX, NVMTL_ADDRESS_BINDING - 1);
    nvlog("vk: + address table at %d, storage textures %d-%d (dummy %s)", NVMTL_ADDRESS_BINDING_NUMBER,
          NVMTL_STEX_BINDING_NUMBER, NVMTL_STEX_BINDING_NUMBER + NVMTL_NSTEX - 1, g_dummyStex.view ? "ok" : "MISSING");
    g_descriptor_state = 1;
    return 0;
}

static void ensure_descriptors_once(void) {
    (void)ensure_descriptors_init_impl();
}

/* One-time descriptor + dummy init runs via pthread_once OUTSIDE g_desc_lock so
 * nvmtl_vk_zero_dummies() can safely acquire nvmtl_submit_mutex without AB-BA deadlock
 * against nvmtl_vk_submit_begin_at (nvmtl_submit_mutex -> nvmtl_cmd_retire -> g_desc_lock). */
static int ensure_descriptors(void) {
    pthread_once(&g_descriptor_once, ensure_descriptors_once);
    return g_descriptor_state == 1 ? 0 : -1;
}

/* Uniform texels share the sampled budget. Storage texels share the storage
 * image budget. Both stage sets are visible to ALL, including the long array at 480. */
static int nvmtl_heap_fits(uint32_t samplers)
{
    if (!g_heap_features || !g_dummies_ready || !g_dummyStex.view || !g_dummyTexView ||
        !g_dummyTexStorage || !pvkGetPhysicalDeviceProperties2 || g_lim.maxBoundDescriptorSets < 3) return 0;
    VkPhysicalDeviceDescriptorIndexingProperties d = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_PROPERTIES };
    VkPhysicalDeviceProperties2 props = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &d };
    pvkGetPhysicalDeviceProperties2(g_pdev, &props);
    const uint32_t sampled = NVMTL_BINDLESS_SLOTS + NVMTL_HEAP_PREFIX + 2 * NVMTL_NTEX;
    const uint32_t storage = 2 * (NVMTL_HEAP_PREFIX + NVMTL_STEX_DESCS);
    const uint32_t ns = samplers + 2 * NVMTL_NSAMP;
    const uint32_t pool = NVMTL_BINDLESS_SLOTS + samplers + 3 * NVMTL_HEAP_PREFIX;
    return d.maxUpdateAfterBindDescriptorsInAllPools >= pool &&
        d.maxPerStageDescriptorUpdateAfterBindSampledImages >= sampled && d.maxDescriptorSetUpdateAfterBindSampledImages >= sampled &&
        d.maxPerStageDescriptorUpdateAfterBindStorageImages >= storage && d.maxDescriptorSetUpdateAfterBindStorageImages >= storage &&
        d.maxPerStageDescriptorUpdateAfterBindSamplers >= ns && d.maxDescriptorSetUpdateAfterBindSamplers >= ns &&
        d.maxPerStageUpdateAfterBindResources >= sampled + storage + ns + 2 * (NVMTL_NBUF + 1) + NVMTL_NCOL;
}

/* Lazy bindless heap creation (NV-5c): only materialize the 131,072-slot set 2 heap when
 * a shader actually declares set 2 or a caller asks for a bindless texture/sampler slot.
 * Pipelines record their own p->has_heap bit at creation so earlier 2-set pipelines stay valid. */
static int ensure_bindless_heap(void)
{
    int st = __atomic_load_n(&g_heap_state, __ATOMIC_ACQUIRE);
    if (st != 0) return st == 1 ? 0 : -1;
    if (ensure_descriptors()) return -1;
    pthread_mutex_lock(&g_desc_lock);
    st = __atomic_load_n(&g_heap_state, __ATOMIC_RELAXED);
    if (st != 0) {
        pthread_mutex_unlock(&g_desc_lock);
        return st == 1 ? 0 : -1;
    }
    if (!g_bindless) {
        __atomic_store_n(&g_heap_state, -1, __ATOMIC_RELEASE);
        pthread_mutex_unlock(&g_desc_lock);
        return -1;
    }
    VkDescriptorBindingFlags hf = VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT | VK_DESCRIPTOR_BINDING_UPDATE_AFTER_BIND_BIT |
                                  VK_DESCRIPTOR_BINDING_UPDATE_UNUSED_WHILE_PENDING_BIT;
    const char *nas = getenv("NVMTL_NO_ARGBUF_SAMPLERS"); uint32_t hnb = (nas && nas[0] == '1') ? 1u : 2u;
    const uint32_t base = hnb;
    const VkDescriptorBindingFlags hfs[5] = { hf, hf, hf, hf, hf };
    VkDescriptorSetLayoutBindingFlagsCreateInfo hfi = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO, NULL, hnb, hfs };
    VkDescriptorSetLayoutBinding hb[5] = {
        { 0, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, NVMTL_BINDLESS_SLOTS, VK_SHADER_STAGE_ALL, NULL },
        { 1, VK_DESCRIPTOR_TYPE_SAMPLER, NVMTL_BINDLESS_SAMPLER_SLOTS, VK_SHADER_STAGE_ALL, NULL },
        { 2, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, NVMTL_HEAP_PREFIX, VK_SHADER_STAGE_ALL, NULL },
        { 3, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, NVMTL_HEAP_PREFIX, VK_SHADER_STAGE_ALL, NULL },
        { 4, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER, NVMTL_HEAP_PREFIX, VK_SHADER_STAGE_ALL, NULL }
    };
    if (nvmtl_heap_fits(base == 2 ? NVMTL_BINDLESS_SAMPLER_SLOTS : 0)) {
        if (base == 1) memmove(hb + 1, hb + 2, 3 * sizeof *hb);
        hnb += 3;
    }
    VkDescriptorSetLayoutCreateInfo hli = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, &hfi,
                                            VK_DESCRIPTOR_SET_LAYOUT_CREATE_UPDATE_AFTER_BIND_POOL_BIT, hnb, hb };
    VkDescriptorPoolSize hs[5];
    for (uint32_t i = 0; i < hnb; ++i) hs[i] = (VkDescriptorPoolSize){ hb[i].descriptorType, hb[i].descriptorCount };
    VkDescriptorPoolCreateInfo hpi = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL,
                                       VK_DESCRIPTOR_POOL_CREATE_UPDATE_AFTER_BIND_BIT, 1, hnb, hs };
    VkDescriptorSetLayout hl = VK_NULL_HANDLE; VkDescriptorPool hp = VK_NULL_HANDLE; VkDescriptorSet hset = VK_NULL_HANDLE;
    VkResult hr;
    for (;;) {
        hfi.bindingCount = hli.bindingCount = hpi.poolSizeCount = hnb;
        // The implementation may impose a smaller limit on this particular layout.
        if (hnb > base) {
            PFN_vkGetDescriptorSetLayoutSupport query = (PFN_vkGetDescriptorSetLayoutSupport)
                pvkGetDeviceProcAddr(g_dev, "vkGetDescriptorSetLayoutSupport");
            VkDescriptorSetLayoutSupport support = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_SUPPORT };
            if (query) query(g_dev, &hli, &support);
            if (!support.supported) { hnb = base; continue; }
        }
        hr = pvkCreateDescriptorSetLayout(g_dev, &hli, NULL, &hl);
        if (hr == VK_SUCCESS) {
            hr = pvkCreateDescriptorPool(g_dev, &hpi, NULL, &hp);
            if (hr == VK_SUCCESS) {
                VkDescriptorSetAllocateInfo hai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, hp, 1, &hl };
                hr = pvkAllocateDescriptorSets(g_dev, &hai, &hset);
                if (hr == VK_SUCCESS) break;
                pvkDestroyDescriptorPool(g_dev, hp, NULL);
            }
            pvkDestroyDescriptorSetLayout(g_dev, hl, NULL);
        }
        hl = VK_NULL_HANDLE; hp = VK_NULL_HANDLE; hset = VK_NULL_HANDLE;
        if (hnb == 1) break;
        nvlog("vk: %u-binding heap refused (%d), retrying with %u", hnb, hr, hnb > base ? base : 1);
        hnb = hnb > base ? base : 1;
    }
    VkDescriptorImageInfo *fill = hr == VK_SUCCESS ? (VkDescriptorImageInfo *)malloc(sizeof *fill * NVMTL_BINDLESS_SLOTS) : NULL;
    if (fill && g_dummyImg.view) {
        for (uint32_t k = 0; k < NVMTL_BINDLESS_SLOTS; k++)
            fill[k] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)g_dummyImg.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
        VkWriteDescriptorSet hw = { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, hset, 0, 0, NVMTL_BINDLESS_SLOTS,
                                    VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, fill, NULL, NULL };
        pvkUpdateDescriptorSets(g_dev, 1, &hw, 0, NULL);
        static VkDescriptorImageInfo sfill[NVMTL_BINDLESS_SAMPLER_SLOTS];
        for (uint32_t k = 0; k < NVMTL_BINDLESS_SAMPLER_SLOTS; k++)
            sfill[k] = (VkDescriptorImageInfo){ (VkSampler)g_dummySampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
        VkWriteDescriptorSet sw = { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, hset, 1, 0, NVMTL_BINDLESS_SAMPLER_SLOTS,
                                    VK_DESCRIPTOR_TYPE_SAMPLER, sfill, NULL, NULL };
        if (base == 2 && hnb >= 2) { pvkUpdateDescriptorSets(g_dev, 1, &sw, 0, NULL); g_heap_sampler_binding = 1; }
        if (hnb > base) {
            // Reuse the sampled fill allocation for storage, then both texel bindings.
            for (uint32_t k = 0; k < NVMTL_HEAP_PREFIX; ++k)
                fill[k] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)g_dummyStex.view, VK_IMAGE_LAYOUT_GENERAL };
            hw.dstBinding = 2; hw.descriptorCount = NVMTL_HEAP_PREFIX; hw.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
            pvkUpdateDescriptorSets(g_dev, 1, &hw, 0, NULL);
            VkBufferView *texels = (VkBufferView *)fill;
            for (uint32_t k = 0; k < NVMTL_HEAP_PREFIX; ++k) texels[k] = (VkBufferView)g_dummyTexView;
            hw.pImageInfo = NULL; hw.pTexelBufferView = texels;
            hw.dstBinding = 3; hw.descriptorType = VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER;
            pvkUpdateDescriptorSets(g_dev, 1, &hw, 0, NULL);
            hw.dstBinding = 4; hw.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER;
            pvkUpdateDescriptorSets(g_dev, 1, &hw, 0, NULL);
            g_sample_range.begin = g_sample_range.next = NVMTL_HEAP_PREFIX;
            g_storage_range = (nvmtl_heap_range){ NVMTL_HEAP_FIRST, NVMTL_HEAP_PREFIX, NVMTL_HEAP_FIRST };
            g_heap_extended = 1;
        }
        g_heapLayout = hl; g_heapPool = hp; g_heapSet = hset;
        nvlog("vk: BINDLESS heap ready - set 2, %d sampled images, every slot the dummy until a texture asks for its gpuResourceID", NVMTL_BINDLESS_SLOTS);
    } else {
        if (hp) pvkDestroyDescriptorPool(g_dev, hp, NULL);
        if (hl) pvkDestroyDescriptorSetLayout(g_dev, hl, NULL);
        nvlog("vk: BINDLESS heap NOT created (vk result %d, fill %s) - gpuResourceID stays a lookup token, a runtime-indexed texture reads element 0",
              (int)hr, fill ? "ok" : "none");
    }
    free(fill);
    __atomic_store_n(&g_heap_state, g_heapSet ? 1 : -1, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&g_desc_lock);
    return g_heapSet ? 0 : -1;
}

int nvmtl_vk_heap_extended(void)
{
    return __atomic_load_n(&g_heap_state, __ATOMIC_ACQUIRE) == 1 && g_heap_extended;
}
int nvmtl_vk_heap_written(void) { return atomic_load_explicit(&g_heap_written, memory_order_acquire); }

/* by_use: only our own table names the slot, and nvmtl_address_snapshot reports the view with each command buffer that reads it.
 * Otherwise any command buffer may read the slot, and Mesa lists the memory of the texture with every submission. */
static void nvmtl_heap_write_locked(uint32_t slot, nvmtl_heap_views v, int by_use)
{
    static const VkBaseInStructure listed = { (VkStructureType)1000999109 /* ANV listed by caller */, NULL };
    const void *chain = by_use && panv_use_images ? &listed : NULL;
    const int low = g_heap_extended && slot < NVMTL_HEAP_PREFIX;
    VkDescriptorImageInfo sample = { VK_NULL_HANDLE, (VkImageView)(v.sample ?: g_dummyImg.view),
        low && v.storage && !v.twin ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkWriteDescriptorSet w[4] = {
        { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, v.sample ? chain : NULL, g_heapSet, 0, slot, 1, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, &sample }
    };
    if (!low) { pvkUpdateDescriptorSets(g_dev, 1, w, 0, NULL); return; }
    VkDescriptorImageInfo storage = { VK_NULL_HANDLE, (VkImageView)(v.storage ?: g_dummyStex.view), VK_IMAGE_LAYOUT_GENERAL };
    VkBufferView u = (VkBufferView)(v.texel ?: g_dummyTexView), t = (VkBufferView)(v.storage_texel ?: g_dummyTexView);
    w[1] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, v.storage ? chain : NULL, g_heapSet, 2, slot, 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &storage };
    // panv_use_images only lists images. ANV must track the buffer aliases itself.
    w[2] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, g_heapSet, 3, slot, 1, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, NULL, NULL, &u };
    w[3] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, g_heapSet, 4, slot, 1, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER, NULL, NULL, &t };
    pvkUpdateDescriptorSets(g_dev, 4, w, 0, NULL);
}
// Binding 1 and the interner share a lock. The heap holds references of its own, so a slot outlives the Metal object: an app
// may let go of a sampler that its argument buffer still names. Only a full heap takes back the slots of states without an owner.
static uint8_t g_sampler_slots[NVMTL_BINDLESS_SAMPLER_SLOTS];

static nvmtl_sampler_intern_entry *nvmtl_sampler_locked(VkSampler h)
{
    for (uint32_t i = g_sampler_handle_heads[nvmtl_sampler_handle_bucket(h)]; i; i = g_sampler_entries[i].handle_next)
        if (g_sampler_entries[i].handle == h) return &g_sampler_entries[i];
    return NULL;
}

static VkSampler nvmtl_sampler_variant(const nvmtl_sampler_intern_entry *entry, unsigned kind)
{
    kind &= entry->mask;
    return kind ? entry->twins[kind - 1] : entry->handle;
}

static void nvmtl_sampler_write_run(nvmtl_sampler_intern_entry *entry, int live)
{
    const uint32_t count = entry->run;
    VkDescriptorImageInfo ii[4] = {0};
    for (uint32_t k = 0; k < count; ++k) {
        g_sampler_slots[entry->heap + k] = live;
        ii[k].sampler = live ? nvmtl_sampler_variant(entry, k) : g_dummySampler;
    }
    VkWriteDescriptorSet w = { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, g_heapSet, 1, entry->heap, count,
                               VK_DESCRIPTOR_TYPE_SAMPLER, ii, NULL, NULL };
    pvkUpdateDescriptorSets(g_dev, 1, &w, 0, NULL);
}

static void nvmtl_sampler_heap_sweep(void)
{
    nvmtl_ep_step();   // the samplers freed while the ring was full belong to the epoch that is still open
    const uint64_t drained = nvmtl_ep_drained();
    for (uint32_t i = 1; i < g_sampler_intern_next; ++i) {
        nvmtl_sampler_intern_entry *entry = &g_sampler_entries[i];
        if (!entry->heap || entry->owners || entry->free_ep > drained) continue;
        VkSampler held[4] = { entry->handle, entry->twins[0], entry->twins[1], entry->twins[2] };
        nvmtl_sampler_write_run(entry, 0);
        entry->heap = 0;
        for (unsigned k = 4; k--; ) nvmtl_sampler_release_locked(held[k]);
    }
}

uint32_t nvmtl_vk_bindless_sampler_slot(void *vksampler)
{
    if (!vksampler || ensure_bindless_heap() || !g_heapSet || !g_heap_sampler_binding) return 0;
    uint32_t slot = 0;
    pthread_mutex_lock(&g_sampler_intern_lock);
    nvmtl_sampler_intern_entry *entry = nvmtl_sampler_locked((VkSampler)vksampler);
    if (entry && entry->owners) {
        for (int pass = 0; !entry->heap && pass < 3; ++pass) {   // 1: after a sweep; 2: a full heap takes the state without its twins
            if (pass == 1) nvmtl_sampler_heap_sweep();
            const unsigned count = entry->mask && pass < 2 ? 4 : 1;
            // runs of four fill the heap from below, single slots from above; the last quarter is for single slots only
            const unsigned end = count == 4 ? NVMTL_BINDLESS_SAMPLER_SLOTS / 4 * 3 : NVMTL_BINDLESS_SAMPLER_SLOTS;
            unsigned free_run = 0;
            for (unsigned n = 1; n < end; ++n) {
                const unsigned i = count == 4 ? n : NVMTL_BINDLESS_SAMPLER_SLOTS - n;
                free_run = g_sampler_slots[i] ? 0 : free_run + 1;
                if (free_run == count) {
                    entry->heap = i + 1 - count; entry->run = count;
                    nvmtl_sampler_write_run(entry, 1);
                    ++entry->refs;
                    for (unsigned k = 0; k < 3; ++k) if (entry->twins[k]) ++nvmtl_sampler_locked(entry->twins[k])->refs;
                    break;
                }
            }
        }
        slot = entry->heap;
        if (slot && entry->run == 4) slot |= NVMTL_BINDLESS_SAMPLER_SLOTS;
    }
    pthread_mutex_unlock(&g_sampler_intern_lock);
    if (!slot) nvlog("vk: no contiguous sampler heap space or no live sampler");
    return slot;
}
static uint32_t nvmtl_heap_take_locked(nvmtl_heap_range *r)
{
    if (r->next < r->end) return r->next++;
    if (r->count <= NVMTL_BINDLESS_QUARANTINE) return 0;
    const uint32_t slot = g_heap_fifo[r->begin + r->head];
    r->head = (r->head + 1) % (r->end - r->begin);
    --r->count;
    return slot;
}
static uint32_t nvmtl_bindless_put(nvmtl_heap_views v, int by_use)
{
    if ((!v.sample && !v.texel) || (v.texel && !g_heap_features) ||
        ensure_bindless_heap() || (!g_heap_extended && v.texel)) return 0;
    uint32_t slot = 0, live = 0;
    pthread_mutex_lock(&g_heap_lock);
    nvmtl_heap_range *r = g_heap_extended && (v.storage || v.texel || v.write_usage) ? &g_storage_range : &g_sample_range;
    slot = nvmtl_heap_take_locked(r);
    if (!slot && r == &g_storage_range && !v.texel && !nvmtl_vk_heap_written()) {   // it can still be sampled
        atomic_store(&g_heap_overflow, 1);
        if (!atomic_load(&g_heap_written)) slot = nvmtl_heap_take_locked(r = &g_sample_range);
    }
    if (slot) { nvmtl_heap_write_locked(slot, v, by_use); live = ++g_heap_live; }
    pthread_mutex_unlock(&g_heap_lock);
    if (!slot) { static _Atomic int said; if (!said++) nvlog("vk: BINDLESS range [%u,%u) exhausted - using the dummy", r->begin, r->end); }
    else if ((live & 0xFFF) == 0) nvlog("vk: BINDLESS heap census - %u textures hold slots", live);
    return slot;
}
uint32_t nvmtl_vk_bindless_put(nvmtl_heap_views v) { return nvmtl_bindless_put(v, 0); }
void nvmtl_vk_bindless_drop(uint32_t slot);
#define NVMTL_BL_CAP (1u << 18)
static void **g_bl_key; static uint32_t *g_bl_val; static uint32_t g_bl_n; static pthread_mutex_t g_bl_lock = PTHREAD_MUTEX_INITIALIZER;
static uint32_t nvmtl_bl_hash(const void *p) { uint64_t x = (uint64_t)(uintptr_t)p; x ^= x >> 33; x *= 0xff51afd7ed558ccdull; x ^= x >> 33; return (uint32_t)x & (NVMTL_BL_CAP - 1); }
// A parked binding can change only the storage partner. Key by both views,
// and retire every pairing when the sampled handle dies.
static void *g_bl_storage[NVMTL_HEAP_PREFIX];
static int nvmtl_bl_find_locked(const void *v, void *storage, int any)
{
    for (uint32_t h = nvmtl_bl_hash(v); g_bl_key[h]; h = (h + 1) & (NVMTL_BL_CAP - 1)) {
        uint32_t slot = g_bl_val[h];
        if (g_bl_key[h] == v && (any || (slot < NVMTL_HEAP_PREFIX ? g_bl_storage[slot] : NULL) == storage)) return (int)h;
    }
    return -1;
}
static uint32_t nvmtl_bl_slot(void *view, void *storage, int texel, int twin)
{
    if (!view || ensure_bindless_heap() || (texel && !g_heap_extended)) return 0;
    if (!g_heap_extended) storage = NULL;
    pthread_mutex_lock(&g_bl_lock);
    if (!g_bl_key) { g_bl_key = (void **)calloc(NVMTL_BL_CAP, sizeof *g_bl_key); g_bl_val = (uint32_t *)calloc(NVMTL_BL_CAP, sizeof *g_bl_val);
        if (!g_bl_key || !g_bl_val) { free(g_bl_key); free(g_bl_val); g_bl_key = NULL; g_bl_val = NULL; pthread_mutex_unlock(&g_bl_lock); return 0; } }
    int at = nvmtl_bl_find_locked(view, storage, 0);
    if (at >= 0) { uint32_t s = g_bl_val[at]; pthread_mutex_unlock(&g_bl_lock); return s; }
    const int full = g_bl_n >= NVMTL_BL_CAP / 2;
    pthread_mutex_unlock(&g_bl_lock);
    if (full) { static int said; if (!said++) nvlog("vk: bindless-all map FULL - this texture reads the dummy"); return 0; }
    nvmtl_heap_views views = texel ? (nvmtl_heap_views){ NULL, NULL, view, storage } : (nvmtl_heap_views){ .sample = view, .storage = storage, .twin = twin };
    uint32_t s = nvmtl_bindless_put(views, 1);
    if (!s) return 0;
    pthread_mutex_lock(&g_bl_lock);
    at = nvmtl_bl_find_locked(view, storage, 0);
    if (at >= 0) { uint32_t won = g_bl_val[at]; pthread_mutex_unlock(&g_bl_lock); nvmtl_vk_bindless_drop(s); return won; }
    uint32_t h = nvmtl_bl_hash(view); while (g_bl_key[h]) h = (h + 1) & (NVMTL_BL_CAP - 1);
    if (g_heap_extended && s < NVMTL_HEAP_PREFIX) g_bl_storage[s] = storage;
    g_bl_key[h] = view; g_bl_val[h] = s; g_bl_n++;
    pthread_mutex_unlock(&g_bl_lock);
    { static _Atomic unsigned said; if (said++ < 2) nvlog("vk: bindless-all - textures reach shaders as heap slots in the per-draw table (first slot %u)", s); }
    return s;
}
static void nvmtl_bl_forget(const void *view)
{
    if (!view) return;
    for (;;) {
        pthread_mutex_lock(&g_bl_lock);
        int at = g_bl_key ? nvmtl_bl_find_locked(view, NULL, 1) : -1;
        if (at < 0) { pthread_mutex_unlock(&g_bl_lock); return; }
        uint32_t slot = g_bl_val[at], i = (uint32_t)at, j = i;
        g_bl_key[i] = NULL; g_bl_n--;
        for (;;) {
            j = (j + 1) & (NVMTL_BL_CAP - 1);
            if (!g_bl_key[j]) break;
            uint32_t k = nvmtl_bl_hash(g_bl_key[j]);
            if ((j > i && (k <= i || k > j)) || (j < i && (k <= i && k > j))) { g_bl_key[i] = g_bl_key[j]; g_bl_val[i] = g_bl_val[j]; g_bl_key[j] = NULL; i = j; }
        }
        pthread_mutex_unlock(&g_bl_lock);
        nvmtl_vk_bindless_drop(slot);
    }
}
static PFN_vkDestroyImageView g_bl_real_destroy_view;
static VKAPI_ATTR void VKAPI_CALL nvmtl_bl_destroy_view(VkDevice d, VkImageView v, const VkAllocationCallbacks *a)
{ nvmtl_bl_forget((const void *)v); g_bl_real_destroy_view(d, v, a); }
void nvmtl_bl_hook_destroy(void) { if (!g_bl_real_destroy_view && pvkDestroyImageView) { g_bl_real_destroy_view = pvkDestroyImageView; pvkDestroyImageView = nvmtl_bl_destroy_view; } }
void nvmtl_vk_bindless_drop(uint32_t slot)
{
    if (!g_heapSet || slot < (g_heap_extended ? NVMTL_HEAP_FIRST : 1) || slot >= NVMTL_BINDLESS_SLOTS) return;
    pthread_mutex_lock(&g_heap_lock);
    nvmtl_heap_write_locked(slot, (nvmtl_heap_views){0}, 0);
    nvmtl_heap_range *r = slot < g_sample_range.begin ? &g_storage_range : &g_sample_range;
    g_heap_fifo[r->begin + (r->head + r->count) % (r->end - r->begin)] = slot;
    ++r->count;
    if (g_heap_live) g_heap_live--;
    pthread_mutex_unlock(&g_heap_lock);
}

int nvmtl_vk_bind_buffer_offset(nvk_cmdbuf *c, uint32_t set, uint32_t index, size_t offset);

static inline void nvmtl_note_offset(nvmtl_bindtable *t, uint32_t set, uint32_t index, size_t off)
{
    const uint32_t bit = 1u << index;
    t->off2[set] = (off & 1) ? t->off2[set] | bit : t->off2[set] & ~bit;
    t->off4[set] = (off & 3) ? t->off4[set] | bit : t->off4[set] & ~bit;
}
static int nvmtl_bind_slot(nvk_cmdbuf *c, uint32_t set, uint32_t binding, uint8_t kind, void *h, size_t off)
{
    if (set > 1 || binding >= NVMTL_NBIND) return -1;
    if (kind != NVMTL_SLOT_NONE && h && !nvmtl_handle_plausible(h)) {
        static int said;
        if (said < 8) {
            said++;
            nvlog("vk: binding %u of set %u (kind %u) was given handle 0x%llx, which cannot be a live object - the slot is "
                  "left empty (said up to 8 times)", binding, set, kind, (unsigned long long)(uintptr_t)h);
        }
        kind = NVMTL_SLOT_NONE; h = NULL; off = 0;
    }
    if (!c->table) {
        if (kind == NVMTL_SLOT_NONE) return 0;
        if (c->pooled_table) {
            nvmtl_bindtable *t = c->pooled_table;
            for (unsigned i = 0; i < 2; ++i)
                memset(t->s[i], 0, t->used[i] * sizeof(nvmtl_slot));
            memset((char *)t + sizeof t->s, 0, offsetof(nvmtl_bindtable, address_tex) - sizeof t->s);
            c->table = t;
            c->pooled_table = NULL;
        } else {
            c->table = calloc(1, sizeof(nvmtl_bindtable));
            if (!c->table) { nvlog("vk: out of memory for the binding table"); return -1; }
        }
    }
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    // Include even rejected handles: the caller can still write buffer size/address.
    if (binding >= __atomic_load_n(&t->used[set], __ATOMIC_RELAXED))
        __atomic_fetch_max(&t->used[set], binding + 1, __ATOMIC_RELAXED);
    if (kind != NVMTL_SLOT_NONE && binding >= NVMTL_NBUF) {
        const uint32_t k = binding >= NVMTL_STEX_BASE ? binding - NVMTL_STEX_BASE : binding - NVMTL_NBUF;
        if (k < NVMTL_NTEX && !(t->enc_tex[set][k >> 6] & (1ull << (k & 63)))) {
            t->enc_tex[set][k >> 6] |= 1ull << (k & 63);
            if (t->last_heap[set] & NVMTL_TABLE_PRESENCE) t->last_heap[set] = UINT8_MAX;
        }
    }
    nvmtl_slot *sl = &t->s[set][binding];
    if (sl->kind == NVMTL_SLOT_NONE && kind == NVMTL_SLOT_NONE) return 0;
    // The heap can become available between two binds of the same pair.
    const int paired = binding >= NVMTL_STEX_BASE && nvmtl_vk_heap_written();
    const uint32_t sample = paired ? NVMTL_NBUF + (binding - NVMTL_STEX_BASE) : 0;
    const int general = kind == NVMTL_SLOT_TEX;
    if (sl->kind != kind || sl->h != h || sl->off != off ||
        (paired && t->s[set][sample].general != general)) {
        t->dirty[set] = 1;
        t->chg[set][binding >> 6] |= 1ull << (binding & 63);
        // Every chg bit outside the buffer slots comes with a new texgen: nvmtl_snapshot_set_c relies on it.
        if (binding >= NVMTL_NBUF || kind != NVMTL_SLOT_BUF || sl->kind != NVMTL_SLOT_BUF) t->texgen[set]++;
        if (paired) {
            t->s[set][sample].size = 0;
            t->s[set][sample].general = general;
            t->chg[set][sample >> 6] |= 1ull << (sample & 63);
            nvmtl_addr_tex_mark_dirty(t->address_tex_dirty[set], binding - NVMTL_STEX_BASE);
        }
        if (binding >= NVMTL_NBUF && binding < NVMTL_NBUF + NVMTL_NTEX) {
            const uint32_t k = binding - NVMTL_NBUF;
            sl->size = 0; /* cached bindless slot belongs to the old view */
            nvmtl_addr_tex_mark_dirty(t->address_tex_dirty[set], k);
            if (off || sl->off) {
                if (kind == NVMTL_SLOT_TEX && h && off) t->cube_mask[set][k >> 6] |= 1ull << (k & 63);
                else t->cube_mask[set][k >> 6] &= ~(1ull << (k & 63));
            }
        }
    }
    if (sl->kind == NVMTL_SLOT_NONE && kind != NVMTL_SLOT_NONE) t->bound_count[set]++;
    else if (sl->kind != NVMTL_SLOT_NONE && kind == NVMTL_SLOT_NONE && t->bound_count[set]) t->bound_count[set]--;
    sl->kind = kind; sl->h = h; sl->off = off;
    if (binding < NVMTL_NBUF) nvmtl_note_offset(t, set, binding, off);
    return 0;
}

/* The table outlives the encoder, but Metal starts every encoder without textures: is_null_texture must not see what the
   encoder before it bound. The slots stay, so nothing else changes. */
void nvmtl_vk_encoder_begin(nvk_cmdbuf *c)
{
    nvmtl_bindtable *t = c->table;
    if (!t) return;
    memset(t->enc_tex, 0, sizeof t->enc_tex);
    for (int set = 0; set < 2; set++) {
        t->emb_fn[set] = NULL;
        if (t->last_heap[set] & NVMTL_TABLE_PRESENCE) t->last_heap[set] = UINT8_MAX;
    }
}
int nvmtl_vk_emb_same(nvk_cmdbuf *c, uint32_t set, const void *fn, const uint64_t *key, uint32_t n)
{
    nvmtl_bindtable *t = c ? (nvmtl_bindtable *)c->table : NULL;
    if (!t || set > 1 || !fn || n > NVMTL_EMB_KEYMAX || !nvmtl_dirty_only_on()) return 0;
    return t->emb_fn[set] == fn && t->emb_gen[set] == t->texgen[set] && t->emb_n[set] == n && !memcmp(t->emb_key[set], key, (size_t)n * 8);
}
void nvmtl_vk_emb_note(nvk_cmdbuf *c, uint32_t set, const void *fn, const uint64_t *key, uint32_t n)
{
    nvmtl_bindtable *t = c ? (nvmtl_bindtable *)c->table : NULL;
    if (!t || set > 1) return;
    if (!fn || n > NVMTL_EMB_KEYMAX) { t->emb_fn[set] = NULL; return; }
    t->emb_fn[set] = fn; t->emb_gen[set] = t->texgen[set]; t->emb_n[set] = n; memcpy(t->emb_key[set], key, (size_t)n * 8);
}
int nvmtl_vk_bind_buffer_offset(nvk_cmdbuf *c, uint32_t set, uint32_t index, size_t offset)
{
    if (set > 1 || index >= NVMTL_NBUF || !c->table) return -1;
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    if (t->s[set][index].kind != NVMTL_SLOT_BUF) return -1;
    if (offset >= t->s[set][index].size) { nvlog("buffer offset %zu exceeds buffer length %zu", offset, t->s[set][index].size); return -1; }
    if (t->s[set][index].off != offset) { t->dirty[set] = 1; t->chg[set][index >> 6] |= 1ull << (index & 63); }
    t->s[set][index].off = offset;
    nvmtl_note_offset(t, set, index, offset);
    return 0;
}

#define NVMTL_TABLES_PER_PAGE 256
#define NVMTL_TABLE_BYTES ((2 * NVMTL_NBUF + NVMTL_NTEX) * sizeof(uint64_t))
typedef struct nvmtl_address_page { nvk_buffer buffer; struct nvmtl_address_page *next; } nvmtl_address_page;
#define NVMTL_KEEP 256
#define NVMTL_CB_DPOOL_SETS 32u
#define NVMTL_BULK_DPOOL_SETS 128u
#define NVMTL_BULK_DPOOL_KEEP 64u
/* A descriptor pool of one command buffer. Its sets are made once and written again after the command buffer's fence:
   making one costs more than a draw, because ANV clears all 448 descriptors of the layout. */
typedef struct { VkDescriptorPool pool; uint32_t cap, n; VkDescriptorSet sets[]; } nvmtl_dpool;
typedef struct {
    VkCommandPool pool;
    VkCommandBuffer cb;
    nvmtl_bindtable *table;
    nvmtl_dpool *dpool;
    uint8_t heavy;
} nvmtl_keep_ctx;
static pthread_mutex_t g_keep_lock = PTHREAD_MUTEX_INITIALIZER;
static nvmtl_keep_ctx g_keep_pool[NVMTL_KEEP]; static unsigned g_keep_npool;
static nvmtl_address_page *g_keep_page[NVMTL_KEEP]; static unsigned g_keep_npage;
#define NVMTL_RING_KEEP 64u
static pthread_mutex_t g_ring_pool_lock = PTHREAD_MUTEX_INITIALIZER;
static nvk_buffer g_ring_pool[NVMTL_RING_KEEP];
static unsigned g_ring_npool;
int nvmtl_vk_ring_chunk_pop(size_t size, nvk_buffer *out)
{
    if (!out || g_state != 1) return -1;
    pthread_mutex_lock(&g_ring_pool_lock);
    for (unsigned i = g_ring_npool; i-- > 0;) {
        if (g_ring_pool[i].size == size && g_ring_pool[i].buf && g_ring_pool[i].map) {
            *out = g_ring_pool[i];
            g_ring_pool[i] = g_ring_pool[--g_ring_npool];
            pthread_mutex_unlock(&g_ring_pool_lock);
            return 0;
        }
    }
    pthread_mutex_unlock(&g_ring_pool_lock);
    return -1;
}
int nvmtl_vk_ring_chunk_push(nvk_buffer *b)
{
    if (!b || !b->buf || !b->map || g_state != 1) return 0;
    int kept = 0;
    pthread_mutex_lock(&g_ring_pool_lock);
    if (g_ring_npool < NVMTL_RING_KEEP) {
        g_ring_pool[g_ring_npool++] = *b;
        memset(b, 0, sizeof *b);
        kept = 1;
    }
    pthread_mutex_unlock(&g_ring_pool_lock);
    return kept;
}
void nvmtl_vk_ring_pool_drain(void)
{
    if (g_state != 1) return;
    nvk_buffer out[NVMTL_RING_KEEP];
    unsigned n = 0;
    pthread_mutex_lock(&g_ring_pool_lock);
    if (g_ring_npool) {
        n = g_ring_npool;
        memcpy(out, g_ring_pool, n * sizeof out[0]);
        g_ring_npool = 0;
    }
    pthread_mutex_unlock(&g_ring_pool_lock);
    for (unsigned i = 0; i < n; i++) nvmtl_vk_buffer_destroy(&out[i]);
}
static void nvmtl_dpool_destroy(nvmtl_dpool *dp)
{
    if (dp) pvkDestroyDescriptorPool(g_dev, dp->pool, NULL);
    free(dp);
}
static nvmtl_dpool *nvmtl_dpool_create(uint32_t nsets)
{
    nvmtl_dpool *dp = malloc(sizeof *dp + nsets * sizeof dp->sets[0]);
    if (!dp) return NULL;
    dp->cap = nsets; dp->n = 0;
    VkDescriptorPoolSize sizes[5] = {
        { VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC, nsets },
        { VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, (NVMTL_NBUF + 1) * nsets },
        { VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,  NVMTL_NTEX  * nsets },
        { VK_DESCRIPTOR_TYPE_SAMPLER,        NVMTL_NSAMP * nsets },
        { VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,  NVMTL_STEX_DESCS * nsets } };
    VkDescriptorPoolCreateInfo pci = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, 0, nsets, 5, sizes };
    static const VkDescriptorType mut4[4] = { VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER,
                                              VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER };
    VkMutableDescriptorTypeListEXT plists[5] = { { 0, NULL }, { 0, NULL }, { 4, mut4 }, { 0, NULL }, { 4, mut4 } };
    VkMutableDescriptorTypeCreateInfoEXT pmi = { VK_STRUCTURE_TYPE_MUTABLE_DESCRIPTOR_TYPE_CREATE_INFO_EXT, NULL, 5, plists };
    if (g_mutable_layout) { sizes[2].type = VK_DESCRIPTOR_TYPE_MUTABLE_EXT; sizes[4].type = VK_DESCRIPTOR_TYPE_MUTABLE_EXT; pci.pNext = &pmi; }
    if (pvkCreateDescriptorPool(g_dev, &pci, NULL, &dp->pool) != VK_SUCCESS) { free(dp); return NULL; }
    return dp;
}
static pthread_mutex_t g_bulk_dpool_lock = PTHREAD_MUTEX_INITIALIZER;
static nvmtl_dpool *g_bulk_dpools[NVMTL_BULK_DPOOL_KEEP];
static unsigned g_nbulk_dpools;
static nvmtl_dpool *nvmtl_bulk_dpool_pop(void)
{
    nvmtl_dpool *dp = NULL;
    pthread_mutex_lock(&g_bulk_dpool_lock);
    if (g_nbulk_dpools) dp = g_bulk_dpools[--g_nbulk_dpools];
    pthread_mutex_unlock(&g_bulk_dpool_lock);
    return dp ? dp : nvmtl_dpool_create(NVMTL_BULK_DPOOL_SETS);
}
static void nvmtl_bulk_dpool_push(nvmtl_dpool *dp)
{
    if (g_state != 1) return;
    pthread_mutex_lock(&g_bulk_dpool_lock);
    if (g_nbulk_dpools < NVMTL_BULK_DPOOL_KEEP) { g_bulk_dpools[g_nbulk_dpools++] = dp; dp = NULL; }
    pthread_mutex_unlock(&g_bulk_dpool_lock);
    nvmtl_dpool_destroy(dp);
}
// Set once a process has lost NVMTL_WIT_LOST_MAX witnesses: reuse stops and every pool is destroyed after its fence
// signals, so a witness that keeps going missing costs speed, never memory. Each lost witness has already cost its
// submit thread the verdict's wait (1 s), so the cap is small.
#define NVMTL_WIT_LOST_MAX 8
static int g_keep_retired;
static int nvmtl_keep_on(void)
{
    static int on = -1;
    if (__atomic_load_n(&g_keep_retired, __ATOMIC_ACQUIRE)) return 0;
    if (on < 0) {
        const char *e = getenv("NVMTL_POOL_REUSE");
        on = (!e || e[0] == '1') && getenv("NVMTL_NO_POOL_REUSE") == NULL;
        if (on) nvlog("vk: pool reuse ON (witness-guarded default) - empty command pools and address pages kept (<= %d), reused only on THE WITNESS", NVMTL_KEEP);
        else nvlog("vk: pool reuse OFF by environment - command pools and address pages are created and destroyed per commit");
    }
    return on;
}
static nvmtl_keep_ctx nvmtl_keep_pool_pop(void)
{
    nvmtl_keep_ctx ctx = {0};
    if (!nvmtl_keep_on()) return ctx;
    pthread_mutex_lock(&g_keep_lock); if (g_keep_npool) ctx = g_keep_pool[--g_keep_npool]; pthread_mutex_unlock(&g_keep_lock);
    return ctx;
}
static int nvmtl_keep_pool_push(nvmtl_keep_ctx ctx)
{
    int kept = 0;
    if (!nvmtl_keep_on()) return 0;
    pthread_mutex_lock(&g_keep_lock); if (g_keep_npool < NVMTL_KEEP) { g_keep_pool[g_keep_npool++] = ctx; kept = 1; } pthread_mutex_unlock(&g_keep_lock);
    return kept;
}
static nvmtl_address_page *nvmtl_keep_page_pop(void)
{
    nvmtl_address_page *p = NULL;
    if (!nvmtl_keep_on()) return p;
    pthread_mutex_lock(&g_keep_lock); if (g_keep_npage) p = g_keep_page[--g_keep_npage]; pthread_mutex_unlock(&g_keep_lock);
    return p;
}
static int nvmtl_keep_page_push(nvmtl_address_page *p)
{
    int kept = 0;
    if (!nvmtl_keep_on()) return 0;
    pthread_mutex_lock(&g_keep_lock); if (g_keep_npage < NVMTL_KEEP) { p->next = NULL; g_keep_page[g_keep_npage++] = p; kept = 1; } pthread_mutex_unlock(&g_keep_lock);
    return kept;
}
#define NVMTL_WIT_SLOTS 65536u
#define NVMTL_WSEQ_BLIND 0xFFFFFFFFu
/* The fence signalled but the witness never landed: the GPU is done with the command buffer, but its pool and address
 * pages are not certified for reuse, so retire leaks them instead of keeping or destroying them. */
#define NVMTL_WSEQ_LOST 0xFFFFFFFEu
static nvk_buffer g_wit; static int g_wit_state;
static uint32_t g_wit_seq;
static uint64_t g_wit_ok, g_wit_waited, g_wit_leak, g_wit_blind, g_wit_ctl_run, g_wit_ctl_fired, g_wit_lost;
static int nvmtl_wit_ready(void)
{
    int st = __atomic_load_n(&g_wit_state, __ATOMIC_ACQUIRE);
    if (st) return st > 0;
    pthread_mutex_lock(&g_keep_lock);
    st = g_wit_state;
    if (!st) {
        if (nvmtl_vk_buffer_create(NVMTL_WIT_SLOTS * 4, 1, &g_wit) == 0 && g_wit.map) { memset(g_wit.map, 0, NVMTL_WIT_SLOTS * 4); st = 1; }
        else { nvmtl_vk_buffer_destroy(&g_wit); st = -1;
               nvlog("vk: keep witness buffer REFUSED - command pools and address pages go back to create/destroy per commit"); }
        __atomic_store_n(&g_wit_state, st, __ATOMIC_RELEASE);
    }
    pthread_mutex_unlock(&g_keep_lock);
    return st > 0;
}
static int nvmtl_wit_needed(void)
{
    static int need = -1;
    if (need < 0) {
        const char *e = getenv("NVMTL_FORCE_WITNESS");
        need = (nvmtl_vk_vendor() != 0x8086 || (e && e[0] == '1')) ? 1 : 0;
    }
    return need;
}
static uint32_t nvmtl_wit_read(uint32_t s) { return ((volatile uint32_t *)g_wit.map)[s % NVMTL_WIT_SLOTS]; }
static uint32_t nvmtl_wit_record(nvk_cmdbuf *c)
{
    /* A command buffer that ran compiled machine code is never certified for reuse: the program, its
     * constant bank and its launch descriptor come from this pool's upload memory outside what the
     * witness proves finished, so a kept pool could be overwritten while the GPU still reads them. */
    if (!nvmtl_wit_needed()) return (c->in_rp || c->direct_sass) ? NVMTL_WSEQ_BLIND : 0;
    if (c->in_rp || c->direct_sass || !nvmtl_wit_ready()) { __atomic_add_fetch(&g_wit_blind, 1, __ATOMIC_RELAXED); return NVMTL_WSEQ_BLIND; }
    uint32_t s;
    do s = __atomic_add_fetch(&g_wit_seq, 1, __ATOMIC_RELAXED); while (s == 0 || s >= NVMTL_WSEQ_LOST);
    VkMemoryBarrier toT = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_WRITE_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &toT, 0, NULL, 0, NULL);
    // NVMTL_WIT_SKIP_EVERY=N leaves every Nth witness unwritten: the test that a lost witness costs one pool, not the process
    static long skip_every = -1; if (skip_every < 0) { const char *e = getenv("NVMTL_WIT_SKIP_EVERY"); skip_every = e ? atol(e) : 0; }
    if (!(skip_every > 0 && s % (uint32_t)skip_every == 0))
        pvkCmdFillBuffer(c->cb, (VkBuffer)g_wit.buf, (VkDeviceSize)(s % NVMTL_WIT_SLOTS) * 4, 4, s);
    const int intel = nvmtl_vk_vendor() == 0x8086;
    const VkAccessFlags dstA = VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT
                             | (intel ? VK_ACCESS_MEMORY_WRITE_BIT : 0)
                             | (c->surface_flush ? VK_ACCESS_SHADER_READ_BIT : 0);
    const VkPipelineStageFlags dstS = VK_PIPELINE_STAGE_HOST_BIT
                                    | ((intel || c->surface_flush) ? VK_PIPELINE_STAGE_ALL_COMMANDS_BIT : 0);
    VkMemoryBarrier toH = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT, dstA };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT, dstS, 0, 1, &toH, 0, NULL, 0, NULL);
    c->surface_flush = 0;
    return s;
}
static void nvmtl_wit_control(uint32_t s)
{
    static int on = -1; if (on < 0) { const char *e = getenv("NVMTL_KEEP_WITNESS_CONTROL"); on = e && e[0] == '1'; }
    if (!on || s == 0 || s >= NVMTL_WSEQ_LOST) return;
    __atomic_add_fetch(&g_wit_ctl_run, 1, __ATOMIC_RELAXED);
    if (nvmtl_wit_read(s) != s) __atomic_add_fetch(&g_wit_ctl_fired, 1, __ATOMIC_RELAXED);
    else nvlog("vk: keep witness CONTROL DID NOT FIRE - slot already held %u before its submit; the witness proves nothing", s);
}
static int nvmtl_keep_verdict(uint32_t s)
{
    if (!nvmtl_keep_on() || s == NVMTL_WSEQ_BLIND) return 0;
    if (s == 0) return 1;
    if (s == NVMTL_WSEQ_LOST) return -1;
    if (g_state != 1 || g_wit_state <= 0) return -1;
    if (nvmtl_wit_read(s) == s) { __atomic_add_fetch(&g_wit_ok, 1, __ATOMIC_RELAXED); return 1; }
    static long wait_ms = -1; if (wait_ms < 0) { const char *e = getenv("NVMTL_WIT_WAIT_MS"); wait_ms = e ? atol(e) : 1000; }
    const uint64_t w0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    for (;;) {
        const uint32_t v = nvmtl_wit_read(s);
        const uint64_t us = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - w0) / 1000;
        if (v == s) {
            if (!__atomic_fetch_add(&g_wit_waited, 1, __ATOMIC_RELAXED))
                nvlog("vk: keep witness %u landed only %llu us AFTER the flush returned - the flush is not synchronous any more", s, (unsigned long long)us);
            return 1;
        }
        if (v > s && ((v - s) % NVMTL_WIT_SLOTS) == 0) {
            if (!__atomic_fetch_add(&g_wit_leak, 1, __ATOMIC_RELAXED))
                nvlog("vk: keep witness %u overwritten by %u before check - pool and pages LEAKED, not reused", s, v);
            return -1;
        }
        if (us >= (uint64_t)wait_ms * 1000) {
            if (!__atomic_fetch_add(&g_wit_leak, 1, __ATOMIC_RELAXED))
                nvlog("vk: keep witness %u NOT seen after %ld ms (slot holds %u) - pool and pages LEAKED, not reused", s, wait_ms, v);
            return -1;
        }
        if (us < 1000) sched_yield(); else usleep(50);
    }
}
static int g_perf_on = -1;
static pthread_mutex_t g_perf_lock = PTHREAD_MUTEX_INITIALIZER;
typedef struct { uint64_t n, ns, bytes; } nvmtl_perf_acc;
static nvmtl_perf_acc g_perf[NVP_N]; static uint64_t g_perf_last;
static __thread int g_perf_kind;
uint64_t nvmtl_perf_now(void)
{
    if (g_perf_on < 0) { const char *e = getenv("NVMTL_PERF_LOG"); g_perf_on = e && e[0] && e[0] != '0'; }
    return g_perf_on ? clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) : 0;
}
void nvmtl_perf_note(int what, uint64_t t0, uint64_t bytes)
{
    if (!t0 || what < 0 || what >= NVP_N) return;
    const uint64_t dt = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0;
    pthread_mutex_lock(&g_perf_lock); g_perf[what].n++; g_perf[what].ns += dt; g_perf[what].bytes += bytes; pthread_mutex_unlock(&g_perf_lock);
}
static void nvmtl_perf_submit(unsigned sets, const uint64_t *pt)
{
    if (!pt[0]) return;
    static const char *const nm[NVP_N] = { "begin", "bufnew", "bufpool", "bufdel", "heap", "syncin", "syncout", "copy" };
    char s[640]; int k = 0; s[0] = 0;
    pthread_mutex_lock(&g_perf_lock);
    const double gap = !g_perf_kind && g_perf_last ? (double)(pt[0] - g_perf_last) / 1e3 : 0;
    for (int i = 0; i < NVP_N; i++) if (g_perf[i].n && k < (int)sizeof s - 64)
        k += snprintf(s + k, sizeof s - (size_t)k, " %s %llu:%.1f:%lluK", nm[i], (unsigned long long)g_perf[i].n,
                      (double)g_perf[i].ns / 1e3, (unsigned long long)(g_perf[i].bytes >> 10));
    memset(g_perf, 0, sizeof g_perf);
    if (!g_perf_kind) g_perf_last = pt[7];
    pthread_mutex_unlock(&g_perf_lock);
    fprintf(stderr, "PERFSUB k%d sets %u gap %.1f hook %.1f end %.1f fence %.1f submit %.1f wait %.1f retire %.1f wit %llu:%llu:%llu:%llu ctl %llu/%llu |%s\n",
            g_perf_kind, sets, gap, (double)(pt[1] - pt[0]) / 1e3, (double)(pt[2] - pt[1]) / 1e3, (double)(pt[3] - pt[2]) / 1e3,
            (double)(pt[4] - pt[3]) / 1e3, (double)(pt[5] - pt[4]) / 1e3, (double)(pt[7] - pt[6]) / 1e3,
            (unsigned long long)g_wit_ok, (unsigned long long)g_wit_waited, (unsigned long long)g_wit_leak,
            (unsigned long long)g_wit_blind, (unsigned long long)g_wit_ctl_fired, (unsigned long long)g_wit_ctl_run, s);
}
static uint8_t nvmtl_table_mode(const uint32_t *w, size_t bytes, int heap)
{
    uint8_t mode = heap ? NVMTL_TABLE_TEXTURES : 0;
    for (size_t i = 5, n = bytes / 4; i < n; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || wc > n - i || op == 54) break;
        if (op == 330) { /* OpModuleProcessed */
            size_t len = (wc - 1) * 4;
            if (len >= sizeof "nvmtl.sampler-array" && !memcmp(w + i + 1, "nvmtl.sampler-array", sizeof "nvmtl.sampler-array"))
                mode |= NVMTL_TABLE_SAMPLERS;
            if (len >= sizeof "nvmtl.texture-presence" && !memcmp(w + i + 1, "nvmtl.texture-presence", sizeof "nvmtl.texture-presence"))
                mode |= NVMTL_TABLE_PRESENCE;
        }
        i += wc;
    }
    return mode;
}

static nvk_buffer *nvmtl_upload_slot(nvk_cmdbuf *c, size_t *offset) {
    unsigned slot = c->address_count % NVMTL_TABLES_PER_PAGE;
    nvmtl_address_page *page = c->address_pages;
    if (slot == 0) {
        page = nvmtl_keep_page_pop();
        if (!page) {
            page = calloc(1, sizeof(*page));
            if (!page) return NULL;
            if (nvmtl_vk_buffer_create(NVMTL_TABLE_BYTES * NVMTL_TABLES_PER_PAGE, 1, &page->buffer) || !page->buffer.map) {
                nvmtl_vk_buffer_destroy(&page->buffer); free(page); return NULL;
            }
        }
        page->next = c->address_pages; c->address_pages = page;
    }
    *offset = slot * NVMTL_TABLE_BYTES;
    c->address_count++;
    return &page->buffer;
}

// Base row at 0, presence at 16..19, variant rows at 20, 36 and 52. Preserve texture indices.
static void nvmtl_sampler_table_write(uint64_t *addresses, unsigned i, uint32_t sampler, int textures)
{
    const uint32_t base = sampler & (NVMTL_BINDLESS_SAMPLER_SLOTS - 1);
    for (unsigned k = 0; k < 4; ++k) {
        unsigned cell = 2 * NVMTL_NBUF + i + (k ? 4 + k * 16 : 0);
        uint32_t index = base + ((sampler & NVMTL_BINDLESS_SAMPLER_SLOTS) ? k : 0);
        uint32_t texture = textures ? (uint32_t)addresses[cell] : 0;
        addresses[cell] = texture | ((uint64_t)index << 32);
    }
}

static int nvmtl_address_snapshot(nvk_cmdbuf *c, uint32_t which, int table_mode, VkDescriptorBufferInfo *out) {
    size_t offset;
    nvk_buffer *buffer = nvmtl_upload_slot(c, &offset);
    if (!buffer) return -1;
    uint64_t *addresses = (uint64_t *)((uint8_t *)buffer->map + offset);
    nvmtl_bindtable *t = c->table;
    const uint64_t dummy_addr = g_dummyBuf_addr ? g_dummyBuf_addr : nvmtl_vk_buffer_address(&g_dummyBuf);
    for (unsigned i = 0; i < NVMTL_NBUF; ++i) {
        nvmtl_slot *s = t ? &t->s[which][i] : NULL;
        addresses[i] = s && s->kind == NVMTL_SLOT_BUF ? s->address + s->off : dummy_addr;
    }
    uint64_t self = buffer->gpu_addr ? buffer->gpu_addr : nvmtl_vk_buffer_address(buffer);
    if (!self) nvlog("address table: page has no device address - array_ref<void> arguments will read 0");
    else self += offset;
    for (unsigned i = 0; i < NVMTL_NBUF; ++i) addresses[NVMTL_NBUF + i] = self ? self + i * sizeof(uint64_t) : 0;
    if (table_mode & NVMTL_TABLE_TEXTURES) {
        if (t) {
            VkImageView used[2 * NVMTL_NTEX]; uint32_t nused = 0;
            const int written = nvmtl_vk_heap_written();
            if (t->address_tex_written[which] != written) {
                t->address_tex_written[which] = written; t->address_tex_valid[which] = 0;
                for (uint32_t k = 0; k < NVMTL_NTEX; ++k) t->s[which][NVMTL_NBUF + k].size = 0;
            }
            const int full = !t->address_tex_valid[which];
            uint32_t i = 0;
            while (full ? i < NVMTL_NTEX : nvmtl_addr_tex_take_dirty(t->address_tex_dirty[which], &i)) {
                nvmtl_slot *s = &t->s[which][NVMTL_NBUF + i], *u = &t->s[which][NVMTL_STEX_BASE + i];
                const int texel = s->kind == NVMTL_SLOT_TEXBUF;
                const int twin = u->kind == NVMTL_SLOT_TWIN && s->kind == NVMTL_SLOT_TEX;
                void *storage = written && (u->kind == s->kind || twin) ? u->h : NULL;
                if ((s->kind == NVMTL_SLOT_TEX || (texel && written)) && s->h) {
                    if (!s->size) s->size = nvmtl_bl_slot(s->h, storage, texel, twin);
                    if (s->size && !texel) {
                        used[nused++] = (VkImageView)s->h;
                        if (storage && storage != s->h) used[nused++] = (VkImageView)storage;
                    }
                    t->address_tex[which][i] = s->size;
                } else t->address_tex[which][i] = 0;
                if (full) ++i;
            }
            if (full) {
                t->address_tex_valid[which] = 1;
                memset(t->address_tex_dirty[which], 0, sizeof t->address_tex_dirty[which]);
            }
            if (nused && panv_use_images) panv_use_images(c->cb, nused, used);
            memcpy(addresses + 2 * NVMTL_NBUF, t->address_tex[which], sizeof t->address_tex[which]);
        } else {
            memset(addresses + 2 * NVMTL_NBUF, 0, NVMTL_NTEX * sizeof(uint64_t));
        }
    }
    if (table_mode & NVMTL_TABLE_PRESENCE) {
        uint32_t present[NVMTL_NTEX / 32] = {0};
        if (t) for (unsigned i = 0; i < NVMTL_NTEX; ++i) {
            if ((t->enc_tex[which][i / 64] >> (i % 64) & 1) && (t->s[which][NVMTL_NBUF + i].h || t->s[which][NVMTL_STEX_BASE + i].h))
                present[i / 32] |= 1u << (i % 32);
        }
        for (unsigned i = 0; i < NVMTL_NTEX / 32; ++i) {
            unsigned cell = 2 * NVMTL_NBUF + 16 + i;
            uint32_t texture = (table_mode & NVMTL_TABLE_TEXTURES) ? (uint32_t)addresses[cell] : 0;
            addresses[cell] = ((uint64_t)present[i] << 32) | texture;
        }
    }
    if (table_mode & NVMTL_TABLE_SAMPLERS) {
        for (unsigned i = 0; i < 16; ++i) {
            unsigned binding = NVMTL_NBUF + NVMTL_NTEX + i;
            const nvmtl_slot *s = t ? nvmtl_slot_checked(&t->s[which][binding], which, binding) : NULL;
            uint32_t sampler = 0;
            // Dynamic arrays index Metal slots, even if a shader parked a descriptor there.
            void *h = s && s->kind == NVMTL_SLOT_SAMP ? (s->off ? (void *)s->off : s->h) : NULL;
            if (t && (t->park_mask[which] & (1u << i)))
                h = t->park_saved_off[which][i] ? (void *)t->park_saved_off[which][i] : t->park_saved[which][i];
            if (h) {
                sampler = nvmtl_vk_bindless_sampler_slot(h);
                if (!sampler) { nvlog("vk: no heap slot for sampler argument %u", i); return -1; }
            }
            nvmtl_sampler_table_write(addresses, i, sampler, table_mode & NVMTL_TABLE_TEXTURES);
        }
    }
    *out = (VkDescriptorBufferInfo){ buffer->buf, offset, NVMTL_TABLE_BYTES };
    return 0;
}

static void nvmtl_spirv_retarget_set(uint32_t *w, size_t words, uint32_t newSet)
{
    if (words < 5 || w[0] != 0x07230203u) return;
    size_t i = 5;
    while (i < words) {
        uint32_t count = w[i] >> 16, op = w[i] & 0xffff;
        if (count == 0 || i + count > words) return;
        if (op == 71  && count >= 4 && w[i + 2] == 34  && w[i + 3] == 0) w[i + 3] = newSet;
        i += count;
    }
}

static uint32_t nvmtl_spirv_has_specid(const void *code, size_t words, uint32_t id)
{
    const uint32_t *w = code;
    for (size_t i = 5; i < words; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffff;
        if (!wc || i + wc > words) return 0;
        if (op == 71 && wc >= 4 && w[i + 2] == 1 && w[i + 3] == id) return 1;
        if (op == 54) return 0;
        i += wc;
    }
    return 0;
}
static int nvmtl_spirv_writes_heap(const void *code, size_t bytes)
{
    // Only the bindless arrays carry both decorations; bands_ok has checked the module.
    const uint32_t *w = (const uint32_t *)code; const size_t n = bytes / 4;
    for (size_t i = 5; w && i < n && w[i] >> 16; i += w[i] >> 16) {
        if ((w[i] & 0xffffu) != 71 || w[i] >> 16 != 4 || w[i + 2] != 34 || w[i + 3] != 2) continue;
        for (size_t j = 5; j < n && w[j] >> 16; j += w[j] >> 16)
            if ((w[j] & 0xffffu) == 71 && w[j] >> 16 == 4 && w[j + 1] == w[i + 1] && w[j + 2] == 33 && w[j + 3] >= 2) return 1;
    }
    return 0;
}
static int nvmtl_spirv_uses_set(const void *code, size_t words, uint32_t set)
{
    const uint32_t *w = (const uint32_t *)code;
    if (!w || words < 5 || w[0] != 0x07230203u) return 0;
    for (size_t i = 5; i < words; ) {
        uint32_t count = w[i] >> 16, op = w[i] & 0xffff;
        if (count == 0 || i + count > words) return 0;
        if (op == 71 && count >= 4 && w[i + 2] == 34 && w[i + 3] == set) return 1;
        i += count;
    }
    return 0;
}

#define NVMTL_E78_HAS(m, i) (!(m) || (((m)[(i) >> 6] >> ((i) & 63)) & 1))
static int nvmtl_fbfetch_on(void);
void *(*nvmtl_cube_faces_hook)(void *tex);
void *(*nvmtl_level_view_hook)(void *tex, uint32_t level);
/* Element j of binding 480 when it belongs to a run of level views. An absent level is the null descriptor, which reads
 * 0 and drops writes as Metal wants (Mesa takes it whether or not nullDescriptor is enabled). */
static int nvmtl_level_element(const nvk_level_run *levels, const nvmtl_bindtable *t, uint32_t which, uint32_t j, void **view)
{
    for (unsigned k = 0; k < NVK_LEVEL_RUNS && levels[k].count; k++) {
        if (j < levels[k].first || j >= levels[k].first + levels[k].count * NVK_LEVEL_VIEWS) continue;
        const uint32_t at = j - levels[k].first, i = NVMTL_STEX_BASE + levels[k].tex + at / NVK_LEVEL_VIEWS, level = at % NVK_LEVEL_VIEWS;
        const nvmtl_slot *sl = nvmtl_slot_checked(t ? &t->s[which][i] : NULL, which, i);
        *view = NULL;
        if (sl && (sl->kind == NVMTL_SLOT_TEX || sl->kind == NVMTL_SLOT_TWIN) && sl->h) {
            if (!level) *view = sl->h;
            else if (sl->off && nvmtl_level_view_hook) *view = nvmtl_level_view_hook((void *)sl->off, level);
        }
        if (!*view && nvmtl_vk_vendor() != 0x8086u) *view = g_dummyStex.view;
        return 1;
    }
    return 0;
}
static inline void *nvmtl_sampled_view(const nvmtl_slot *sl, const uint64_t *arrays, uint32_t k)
{
    // Texture slots use the buffer offset field for the bound cube texture token (face view created lazily).
    if (!arrays || !sl->off || !((arrays[k >> 6] >> (k & 63)) & 1)) return sl->h;
    if (!nvmtl_handle_plausible((void *)sl->off)) {
        nvlog("cube read: implausible token at texture %u", k);
        return NULL;
    }
    void *view = nvmtl_cube_faces_hook ? nvmtl_cube_faces_hook((void *)sl->off) : (void *)sl->off;
    if (view && nvmtl_handle_plausible(view)) return view;
    nvlog("cube read: no face array view at texture %u", k);
    return NULL;
}
static inline VkImageLayout nvmtl_sampled_image_layout(const nvk_cmdbuf *c, uint32_t which, uint32_t tex_slot)
{
    if (which == 1u && c && c->in_rp && c->self_tex && c->pass_fetch && tex_slot < NVMTL_NTEX
        && ((c->self_tex_slots[tex_slot >> 6] >> (tex_slot & 63)) & 1ull)) {
        return VK_IMAGE_LAYOUT_GENERAL;
    }
    const nvmtl_bindtable *t = c ? c->table : NULL;
    if (t && tex_slot < NVMTL_NTEX && t->s[which][NVMTL_NBUF + tex_slot].general) return VK_IMAGE_LAYOUT_GENERAL;
    return VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
}
/* Resolve the shader's sampler in a local copy. Another pipeline may use the app's slot directly. */
static inline const nvmtl_slot *nvmtl_snapshot_slot(const nvmtl_bindtable *t, uint32_t which, uint32_t i,
                                                   const uint8_t *twin, nvmtl_slot *resolved)
{
    if (!t) return NULL;
    const uint32_t j = i - (NVMTL_NBUF + NVMTL_NTEX);
    if (j >= NVMTL_NSAMP || !twin[j]) return &t->s[which][i];
    const unsigned code = twin[j];
    memcpy(resolved, &t->s[which][NVMTL_NBUF + NVMTL_NTEX + (code & 31)], sizeof *resolved);
    if (resolved->kind == NVMTL_SLOT_SAMP && resolved->h) {
        pthread_mutex_lock(&g_sampler_intern_lock);
        const nvmtl_sampler_intern_entry *entry = nvmtl_sampler_locked((VkSampler)resolved->h);
        resolved->h = entry && entry->owners ? (void *)nvmtl_sampler_variant(entry, code >> 5) : NULL;
        pthread_mutex_unlock(&g_sampler_intern_lock);
    }
    return resolved;
}
#define NVMTL_COPY_HAS(m, i) ((m) && (i) < 256u && (((m)[(i) >> 6] >> ((i) & 63)) & 1))
static __attribute__((noinline)) VkDescriptorSet nvmtl_snapshot_set_md_full(
    nvk_cmdbuf *c, uint32_t which, uint32_t stex_hi, uint32_t stex_array, const nvk_pipeline *p, const uint64_t *mask, const uint64_t *tb,
    VkDescriptorSet set, VkDescriptorSet from, const uint64_t *copym, uint32_t storage16_bias, int table_mode)
{
    VkWriteDescriptorSet w[NVMTL_NBIND];
    VkCopyDescriptorSet cp[NVMTL_NBIND]; uint32_t ncp = 0;
    if (!from) copym = NULL;
    VkDescriptorBufferInfo bi[NVMTL_NBIND];
    VkDescriptorImageInfo  ii[NVMTL_NBIND];
    VkBufferView tv[NVMTL_NBIND];
    VkDescriptorBufferInfo addressInfo;
    const uint64_t *arrays = tb ? tb + 4 : NULL;
    if (!g_mutable) tb = NULL;
    uint32_t dyn = 0; void *tab = NULL;
    if (NVMTL_E78_HAS(mask, NVMTL_ADDRESS_BINDING)) {
        if (nvmtl_address_snapshot(c, which, table_mode, &addressInfo)) { c->skipped++; return VK_NULL_HANDLE; }
        if (nvmtl_table_ubo()) { dyn = (uint32_t)addressInfo.offset; tab = (void *)addressInfo.buffer; addressInfo.offset = 0; }
    }
    if (which < 2) { c->dyn_out[which] = dyn; c->tab_out[which] = tab; }
    VkDescriptorBufferInfo dummyB = { (VkBuffer)g_dummyBuf.buf, 0, VK_WHOLE_SIZE };
    VkDescriptorImageInfo  dummyI = { VK_NULL_HANDLE, (VkImageView)g_dummyImg.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkDescriptorImageInfo  dummyS = { g_dummySampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
    VkDescriptorImageInfo  readS = { g_readSampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    const size_t ssbo_align = g_ssbo_align;
    uint32_t nw = 0;
    if (mask && (mask[0] & mask[1] & mask[2]) == UINT64_MAX && (mask[3] & 1)) mask = NULL;
    for (uint32_t i = 0; i < NVMTL_STEX_BASE; i++) {
        if (!NVMTL_E78_HAS(mask, i)) {
            // Skip the rest of an empty word, or advance to its next active binding.
            const uint64_t bits = mask[i >> 6] >> (i & 63);
            if (!bits) { i |= 63u; continue; }
            i += (uint32_t)__builtin_ctzll(bits);
            if (i >= NVMTL_STEX_BASE) break;
        }
        VkDescriptorType ty = binding_type(i);
        nvmtl_slot resolved;
        const nvmtl_slot *sl = nvmtl_slot_checked(nvmtl_snapshot_slot(t, which, i, p->twin[which], &resolved), which, i);
        const VkDescriptorBufferInfo *pb = NULL; const VkDescriptorImageInfo *pi = NULL;
        if (ty == VK_DESCRIPTOR_TYPE_STORAGE_BUFFER || ty == VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC) {
            if (i == NVMTL_ADDRESS_BINDING) pb = &addressInfo;
            else if (sl && sl->kind == NVMTL_SLOT_BUF && nvmtl_ssbo_offset_ok(sl->off, ssbo_align, i, storage16_bias)) {
                bi[i] = (VkDescriptorBufferInfo){ (VkBuffer)sl->h, nvmtl_ssbo_bind_offset(sl->off, ssbo_align), VK_WHOLE_SIZE }; pb = &bi[i];
            } else {
                if (sl && sl->kind == NVMTL_SLOT_BUF) { static int said; if (!said++) nvlog("vk: buffer slot %u is bound at offset %zu, not a multiple of %zu — reachable only through the address table", i, sl->off, ssbo_align); }
                pb = &dummyB;
            }
        } else if (ty == VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE) {
            const uint32_t k = i - NVMTL_NBUF; const int wantT = tb && ((tb[k >> 6] >> (k & 63)) & 1);
            if (wantT) {
                tv[i] = (VkBufferView)(sl && sl->kind == NVMTL_SLOT_TEXBUF && sl->h ? sl->h : g_dummyTexView);
                w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_BINDING_NUMBER(i), 0, 1, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, NULL, NULL, &tv[i] };
                continue;
            }
            if (NVMTL_COPY_HAS(copym, i)) { cp[ncp++] = (VkCopyDescriptorSet){ VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET, NULL, from, NVMTL_BINDING_NUMBER(i), 0, set, NVMTL_BINDING_NUMBER(i), 0, 1 }; continue; }
            if (sl && sl->kind == NVMTL_SLOT_TEX && sl->h) {
                void *view = nvmtl_sampled_view(sl, arrays, k);
                if (!view) { c->skipped++; return VK_NULL_HANDLE; }
                ii[i] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)view, nvmtl_sampled_image_layout(c, which, k) }; pi = &ii[i];
            }
            else {
                if (sl && sl->kind == NVMTL_SLOT_TEX) { static int said; if (!said++) nvlog("vk: texture slot %u is bound to a texture with no sampled view - the dummy image is bound instead (said once)", i - NVMTL_NBUF); }
                pi = &dummyI;
            }
        } else {
            if (NVMTL_COPY_HAS(copym, i)) { cp[ncp++] = (VkCopyDescriptorSet){ VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET, NULL, from, NVMTL_BINDING_NUMBER(i), 0, set, NVMTL_BINDING_NUMBER(i), 0, 1 }; continue; }
            if (sl && sl->kind == NVMTL_SLOT_SAMP && sl->h) { ii[i] = (VkDescriptorImageInfo){ (VkSampler)sl->h, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED }; pi = &ii[i]; }
            else {
                if (sl && sl->kind == NVMTL_SLOT_SAMP) { static int said; if (!said++) nvlog("vk: sampler slot %u is bound to a sampler state with no VkSampler - the dummy sampler is bound instead (said once)", i - NVMTL_NBUF - NVMTL_NTEX); }
                pi = i == NVMTL_READ_SAMP ? &readS : &dummyS;
            }
        }
        w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_BINDING_NUMBER(i), 0, 1, ty, pi, pb, NULL };
    }
    if (stex_hi > NVMTL_NSTEX) stex_hi = NVMTL_NSTEX;
    for (uint32_t j = 0; j < stex_hi; j++) {
        uint32_t i = NVMTL_STEX_BASE + j;
        const nvmtl_slot *sl = nvmtl_slot_checked(t ? &t->s[which][i] : NULL, which, i);
        if (tb && ((tb[2 + (j >> 6)] >> (j & 63)) & 1)) {
            tv[i] = (VkBufferView)(sl && sl->kind == NVMTL_SLOT_TEXBUF && sl->h ? sl->h : g_dummyTexView);
            w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_BINDING_NUMBER(i), 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER, NULL, NULL, &tv[i] };
            continue;
        }
        if (NVMTL_COPY_HAS(copym, i)) { cp[ncp++] = (VkCopyDescriptorSet){ VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET, NULL, from, NVMTL_BINDING_NUMBER(i), 0, set, NVMTL_BINDING_NUMBER(i), 0, 1 }; continue; }
        int bound = sl && (sl->kind == NVMTL_SLOT_TEX || sl->kind == NVMTL_SLOT_TWIN) && sl->h;
        void *view = bound ? sl->h : g_dummyStex.view;
        if (!bound) { static int said; if (!said++) nvlog("vk: storage texture %u is declared by the shader (through %u) but nothing writable is bound there — %s", j, stex_hi - 1, view ? "dummy" : "left UNWRITTEN"); }
        if (!view) continue;
        ii[i] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)view, VK_IMAGE_LAYOUT_GENERAL };
        w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_BINDING_NUMBER(i), 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &ii[i], NULL, NULL };
    }
    nvmtl_enc78_count(E78C_WRITES, nw);
    pvkUpdateDescriptorSets(g_dev, nw, w, ncp, cp);
    /* binding 480, elements 1..: the same slots again, for a shader that indexes an array of write textures */
    nw = 0;
    for (uint32_t j = 1; j < stex_array && j < stex_hi; j++) {
        uint32_t i = NVMTL_STEX_BASE + j;
        const nvmtl_slot *sl = nvmtl_slot_checked(t ? &t->s[which][i] : NULL, which, i);
        // All elements of binding 480 are texel buffers only when binding 480 is declared as a texel-buffer array.
        if (tb && (tb[6] & 1)) {
            tv[i] = (VkBufferView)(sl && sl->kind == NVMTL_SLOT_TEXBUF && sl->h ? sl->h : g_dummyTexView);
            w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_STEX_BINDING_NUMBER, j, 1, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER, NULL, NULL, &tv[i] };
            continue;
        }
        void *view = sl && (sl->kind == NVMTL_SLOT_TEX || sl->kind == NVMTL_SLOT_TWIN) && sl->h ? sl->h : g_dummyStex.view;
        if (!nvmtl_level_element(p->levels[which], t, which, j, &view) && !view) continue;
        ii[i] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)view, VK_IMAGE_LAYOUT_GENERAL };
        w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_STEX_BINDING_NUMBER, j, 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &ii[i], NULL, NULL };
    }
    if (nw) {
        nvmtl_enc78_count(E78C_WRITES, nw);
        pvkUpdateDescriptorSets(g_dev, nw, w, 0, NULL);
    }
    return set;
}
static VkDescriptorSet nvmtl_dpool_take(nvmtl_dpool *dp, uint32_t *used)
{
    if (*used == dp->n && dp->n < dp->cap) {
        VkDescriptorSetLayout ls[32];
        uint32_t n = dp->cap - dp->n < 32u ? dp->cap - dp->n : 32u;
        if (dp->cap == NVMTL_CB_DPOOL_SETS && n > 8u) n = 8u;
        for (uint32_t k = 0; k < n; k++) ls[k] = g_setLayout;
        VkDescriptorSetAllocateInfo ai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, dp->pool, n, ls };
        if (pvkAllocateDescriptorSets(g_dev, &ai, dp->sets + dp->n) == VK_SUCCESS) dp->n += n;
        else dp->cap = dp->n;   /* full: do not ask it again */
    }
    return *used < dp->n ? dp->sets[(*used)++] : VK_NULL_HANDLE;
}
static VkDescriptorSet nvmtl_alloc_set(nvk_cmdbuf *c)
{
    if (ensure_descriptors()) { c->skipped++; return VK_NULL_HANDLE; }
    if (c->nsets == c->capsets) {
        unsigned cap = c->capsets ? c->capsets * 2 : 64;
        nvk_setref *grown = (nvk_setref *)realloc(c->sets, cap * sizeof *grown);
        if (!grown) { c->skipped++; return VK_NULL_HANDLE; }
        c->sets = grown; c->capsets = cap;
    }
    VkDescriptorSet set = VK_NULL_HANDLE;
    if (!c->local_dpool) c->local_dpool = nvmtl_dpool_create(NVMTL_CB_DPOOL_SETS);
    if (c->local_dpool) set = nvmtl_dpool_take(c->local_dpool, &c->local_dpool_nsets);
    if (!set && c->nextra_dpools) set = nvmtl_dpool_take(c->extra_dpools[c->nextra_dpools - 1u], &c->cur_extra_nsets);
    if (!set) {
        if (c->nextra_dpools == c->capextra_dpools) {
            unsigned cap = c->capextra_dpools ? c->capextra_dpools * 2u : 4u;
            void **grown = (void **)realloc(c->extra_dpools, cap * sizeof *grown);
            if (grown) { c->extra_dpools = grown; c->capextra_dpools = cap; }
        }
        nvmtl_dpool *dp = c->nextra_dpools < c->capextra_dpools ? nvmtl_bulk_dpool_pop() : NULL;
        if (dp) {
            c->extra_dpools[c->nextra_dpools++] = dp;
            c->cur_extra_nsets = 0;
            set = nvmtl_dpool_take(dp, &c->cur_extra_nsets);
        }
    }
    if (!set) {
        nvlog("vk: descriptor set allocation FAILED — this draw is SKIPPED, not recorded blind");
        c->skipped++; return VK_NULL_HANDLE;
    }
    c->sets[c->nsets++] = (nvk_setref){ NULL, set };
    return set;
}
static VkDescriptorSet nvmtl_snapshot_set_md(nvk_cmdbuf *c, uint32_t which, uint32_t stex_hi, uint32_t stex_array, const nvk_pipeline *p, const uint64_t *mask, const uint64_t *tb,
                                             VkDescriptorSet from, const uint64_t *copym, uint32_t storage16_bias, int table_mode)
{
    VkDescriptorSet set = nvmtl_alloc_set(c);
    if (!set) return VK_NULL_HANDLE;
    _Static_assert(NVMTL_ADDRESS_BINDING == 192, "update sparse mask for new layout");
    // Slots 0..191 fill three words. The address table occupies bit 0 of word 3.
    if (!mask || stex_hi > 0 || (__builtin_popcountll(mask[0]) + __builtin_popcountll(mask[1]) +
        __builtin_popcountll(mask[2]) + (mask[3] & 1ull)) > 16u)
        return nvmtl_snapshot_set_md_full(c, which, stex_hi, stex_array, p, mask, tb, set, from, copym, storage16_bias, table_mode);
    VkWriteDescriptorSet w[16];
    VkCopyDescriptorSet cp[16]; uint32_t ncp = 0;
    if (!from) copym = NULL;
    VkDescriptorBufferInfo bi[16]; uint32_t nbi = 0;
    VkDescriptorImageInfo  ii[16]; uint32_t nii = 0;
    VkBufferView tv[16];           uint32_t ntv = 0;
    VkDescriptorBufferInfo addressInfo;
    const uint64_t *arrays = tb ? tb + 4 : NULL;
    if (!g_mutable) tb = NULL;
    uint32_t dyn = 0; void *tab = NULL;
    if (NVMTL_E78_HAS(mask, NVMTL_ADDRESS_BINDING)) {
        if (nvmtl_address_snapshot(c, which, table_mode, &addressInfo)) { c->skipped++; return VK_NULL_HANDLE; }
        if (nvmtl_table_ubo()) { dyn = (uint32_t)addressInfo.offset; tab = (void *)addressInfo.buffer; addressInfo.offset = 0; }
    }
    if (which < 2) { c->dyn_out[which] = dyn; c->tab_out[which] = tab; }
    VkDescriptorBufferInfo dummyB = { (VkBuffer)g_dummyBuf.buf, 0, VK_WHOLE_SIZE };
    VkDescriptorImageInfo  dummyI = { VK_NULL_HANDLE, (VkImageView)g_dummyImg.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkDescriptorImageInfo  dummyS = { g_dummySampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
    VkDescriptorImageInfo  readS = { g_readSampler, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED };
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    const size_t ssbo_align = g_ssbo_align;
    uint32_t nw = 0;
    for (uint32_t wi = 0; wi < 4; wi++) {
        uint64_t bits = wi < 3 ? mask[wi] : (mask[3] & 1ull);
        while (bits) {
            const uint32_t i = (wi << 6) + (uint32_t)__builtin_ctzll(bits);
            bits &= bits - 1;
            VkDescriptorType ty = binding_type(i);
            nvmtl_slot resolved;
            const nvmtl_slot *sl = nvmtl_slot_checked(nvmtl_snapshot_slot(t, which, i, p->twin[which], &resolved), which, i);
            const VkDescriptorBufferInfo *pb = NULL; const VkDescriptorImageInfo *pi = NULL;
            if (ty == VK_DESCRIPTOR_TYPE_STORAGE_BUFFER || ty == VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC) {
                if (i == NVMTL_ADDRESS_BINDING) pb = &addressInfo;
                else if (sl && sl->kind == NVMTL_SLOT_BUF && nvmtl_ssbo_offset_ok(sl->off, ssbo_align, i, storage16_bias)) {
                    bi[nbi] = (VkDescriptorBufferInfo){ (VkBuffer)sl->h, nvmtl_ssbo_bind_offset(sl->off, ssbo_align), VK_WHOLE_SIZE }; pb = &bi[nbi++];
                } else pb = &dummyB;
            } else if (ty == VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE) {
                const uint32_t k = i - NVMTL_NBUF; const int wantT = tb && ((tb[k >> 6] >> (k & 63)) & 1);
                if (wantT) {
                    tv[ntv] = (VkBufferView)(sl && sl->kind == NVMTL_SLOT_TEXBUF && sl->h ? sl->h : g_dummyTexView);
                    w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_BINDING_NUMBER(i), 0, 1, VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, NULL, NULL, &tv[ntv++] };
                    continue;
                }
                if (NVMTL_COPY_HAS(copym, i)) { cp[ncp++] = (VkCopyDescriptorSet){ VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET, NULL, from, NVMTL_BINDING_NUMBER(i), 0, set, NVMTL_BINDING_NUMBER(i), 0, 1 }; continue; }
                if (sl && sl->kind == NVMTL_SLOT_TEX && sl->h) {
                    void *view = nvmtl_sampled_view(sl, arrays, k);
                    if (!view) { c->skipped++; return VK_NULL_HANDLE; }
                    ii[nii] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)view, nvmtl_sampled_image_layout(c, which, k) }; pi = &ii[nii++];
                }
                else pi = &dummyI;
            } else {
                if (NVMTL_COPY_HAS(copym, i)) { cp[ncp++] = (VkCopyDescriptorSet){ VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET, NULL, from, NVMTL_BINDING_NUMBER(i), 0, set, NVMTL_BINDING_NUMBER(i), 0, 1 }; continue; }
                if (sl && sl->kind == NVMTL_SLOT_SAMP && sl->h) { ii[nii] = (VkDescriptorImageInfo){ (VkSampler)sl->h, VK_NULL_HANDLE, VK_IMAGE_LAYOUT_UNDEFINED }; pi = &ii[nii++]; }
                else pi = i == NVMTL_READ_SAMP ? &readS : &dummyS;
            }
            w[nw++] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_BINDING_NUMBER(i), 0, 1, ty, pi, pb, NULL };
        }
    }
    nvmtl_enc78_count(E78C_WRITES, nw);
    pvkUpdateDescriptorSets(g_dev, nw, w, ncp, cp);
    return set;
}
// Call only where last[which] has just been shown, or made, to fit p: same texel, level, bias and table state,
// storage covered, and pm inside lastw. Remembers p if from here on only buffer slots can change unnoticed.
static void nvmtl_hot_arm(nvmtl_bindtable *t, uint32_t which, const nvk_pipeline *p, const uint64_t pm[4], const uint64_t gtex[2])
{
    t->hot_p[which] = NULL;
    if (!p->pipe || !nvmtl_table_ubo() || (pm[0] & 0xffffffffull) || gtex[0] || gtex[1]) return;
    if (p->twin_mask[which] || t->last_twin_mask[which]) return;
    // These two words are combined with cube_mask, so the result is not a property of the pipeline alone.
    if (p->tbany && (p->tbm[which][4] | p->tbm[which][5])) return;
    uint64_t other = t->chg[which][0] >> 32;
    for (unsigned k = 1; k < sizeof t->chg[which] / sizeof t->chg[which][0]; k++) other |= t->chg[which][k];
    if (other) return;
    t->hot_pipe[which] = (uint64_t)(uintptr_t)p->pipe;
    t->hot_texgen[which] = t->texgen[which];
    t->hot_set[which] = t->last[which];
    t->hot_table[which] = NVMTL_E78_HAS(pm, NVMTL_ADDRESS_BINDING) ? 1 : 0;
    t->hot_p[which] = p;
}
static VkDescriptorSet nvmtl_snapshot_set_c(nvk_cmdbuf *c, uint32_t which, const nvk_pipeline *p)
{
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    const uint32_t storage16_bias = which == 0 || p->storage16_bias == UINT32_MAX ? p->storage16_bias : 0;
    if (!t || which > 1 || !nvmtl_enc78_on(NVMTL_E78_H3))
        return nvmtl_snapshot_set_md(c, which, p->stex_hi[which], p->stex_array[which], p, NULL, p->tbany ? p->tbm[which] : NULL, VK_NULL_HANDLE, NULL, storage16_bias, p->table_mode[which]);
    // Same pipeline, same set, and no slot outside the buffers changed since nvmtl_hot_arm: the set still fits.
    // The pipeline reads no buffer through the set itself, so a dirty table needs at most a new address table.
    int table_failed = 0;
    if (t->hot_p[which] == p && t->hot_pipe[which] == (uint64_t)(uintptr_t)p->pipe
        && t->hot_texgen[which] == t->texgen[which]
        && t->last[which] && t->hot_set[which] == t->last[which]
        && t->last_heap[which] == p->table_mode[which]
        && !p->twin_mask[which] && !t->last_twin_mask[which]   // twins are chosen by the bound samplers
        && (which == 0 || !c->self_tex)
        && t->last_idx[which] < c->nsets
        && (VkDescriptorSet)c->sets[t->last_idx[which]].set == t->last[which]) {
        int keep = !t->dirty[which] || !t->hot_table[which];
        if (!keep) {
            const nvmtl_address_page *page = (const nvmtl_address_page *)c->address_pages;
            if (t->lasttab[which] && page && (void *)page->buffer.buf == t->lasttab[which]
                && (c->address_count % NVMTL_TABLES_PER_PAGE) != 0) {
                VkDescriptorBufferInfo ai;
                if (!nvmtl_address_snapshot(c, which, p->table_mode[which], &ai)) {
                    t->lastdyn[which] = (uint32_t)ai.offset;
                    t->lastw[which][0] &= ~t->chg[which][0];   // the kept set still holds the old buffers there
                    t->chg[which][0] = 0;                      // the other words are zero, see nvmtl_hot_arm
                    t->dirty[which] = 0;
                    keep = 1;
                } else table_failed = 1;
            }
        }
        if (keep) {
            c->dyn_out[which] = t->lastdyn[which]; c->tab_out[which] = t->lasttab[which];
            nvmtl_enc78_count(E78C_SETREUSE, 1);
            return t->last[which];
        }
    }
    const uint64_t all[4] = { ~0ull, ~0ull, ~0ull, ~0ull };
    const uint64_t *pm = p->bmask_ok ? p->bmask : (p->gmask_ok && which < 2) ? p->gmask[which] : all;
    uint32_t hi = p->stex_hi[which];
    uint32_t array_len = p->stex_array[which];
    const int storage_covered = hi <= t->last_hi[which] && array_len <= t->last_array[which];
    // A texture binding holds an image or, for a shader that reads a texel buffer there, a texel buffer (the layout's
    // descriptors are mutable). The last set can be bound again, or copied from, only by a pipeline that reads the same
    // bindings as texel buffers or cube-face arrays. Skip copying/comparing when neither pipeline nor bound cubes need it.
    const uint64_t *tb = NULL;
    uint64_t tb_buf[7];
    int sametb;
    if (!p->tbany) {
        sametb = !t->last_tbany[which];
    } else {
        const uint64_t *rawtb = p->tbm[which];
        const uint64_t a0 = rawtb[4] & t->cube_mask[which][0];
        const uint64_t a1 = rawtb[5] & t->cube_mask[which][1];
        if (rawtb[0] | rawtb[1] | rawtb[2] | rawtb[3] | a0 | a1 | rawtb[6]) {
            tb_buf[0] = rawtb[0]; tb_buf[1] = rawtb[1]; tb_buf[2] = rawtb[2]; tb_buf[3] = rawtb[3];
            tb_buf[4] = a0; tb_buf[5] = a1; tb_buf[6] = rawtb[6];
            tb = tb_buf;
            sametb = t->last_tbany[which] && !memcmp(t->lasttb[which], tb_buf, sizeof tb_buf);
        } else {
            sametb = !t->last_tbany[which];
        }
    }
    uint64_t gtex[2] = { 0, 0 };
    if (which == 1u && c->in_rp && c->self_tex && c->pass_fetch) {
        gtex[0] = c->self_tex_slots[0];
        gtex[1] = c->self_tex_slots[1];
    }
    sametb = sametb
        && !memcmp(t->last_general_tex[which], gtex, sizeof gtex)
        && t->last_heap[which] == p->table_mode[which]  /* only heap snapshots include texture addresses */
        && t->last_storage16_bias[which] == storage16_bias
        && !memcmp(t->last_levels[which], p->levels[which], sizeof p->levels[which]);
    if (p->twin_mask[which] || t->last_twin_mask[which]) {
        sametb = sametb && p->twin_mask[which] == t->last_twin_mask[which]
            && !memcmp(t->last_twin[which], p->twin[which], sizeof p->twin[which]);
        // Sampler slots occupy the upper half of change word 2.
        _Static_assert(NVMTL_NBUF + NVMTL_NTEX == 160 && NVMTL_NSAMP == 32, "update sampler change mask");
        const uint32_t changed = t->chg[which][2] >> 32;
        for (uint32_t bits = p->twin_mask[which]; bits && changed; bits &= bits - 1) {
            unsigned j = __builtin_ctz(bits);
            if (changed & (1u << (p->twin[which][j] & 31))) t->chg[which][2] |= 1ull << (32 + j);
        }
    }
    const int valid = sametb && t->last[which] && t->last_idx[which] < c->nsets
                      && (VkDescriptorSet)c->sets[t->last_idx[which]].set == t->last[which];
    const int live = valid && !t->dirty[which];
    // Keep dirty bits for later pipelines when this draw only reads unchanged textures and samplers.
    if (valid && storage_covered &&
        (live || (!hi && !(pm[0] & 0xffffffffull) && !NVMTL_E78_HAS(pm, NVMTL_ADDRESS_BINDING)))) {
        int covered = 1;
        for (int k = 0; k < 4; k++)
            if (pm[k] & (~t->lastw[which][k] | t->chg[which][k])) covered = 0;
        if (covered) {
            nvmtl_hot_arm(t, which, p, pm, gtex);
            c->dyn_out[which] = t->lastdyn[which]; c->tab_out[which] = t->lasttab[which];
            nvmtl_enc78_count(E78C_SETREUSE, 1); return t->last[which];
        }
    }
    // If the previous set contains only the address table, changing textures also
    // needs just a fresh table offset. Never clear dirty bits for other descriptors.
    const uint64_t *prev = t->lastw[which];
    const int tableOnly = !t->last_hi[which] && !prev[0] && !prev[1] && !prev[2] && prev[3] == 1ull;
    const int was = valid && t->dirty[which];
    if (was && !table_failed && nvmtl_table_ubo() && storage_covered && !(pm[0] & 0xffffffffull)
        && (tableOnly || (!(t->chg[which][0] >> 32) && !t->chg[which][1] && !t->chg[which][2] && !t->chg[which][3]
        && !t->chg[which][4] && !t->chg[which][5]))) {
        int covered = 1;
        for (int k = 0; k < 4; k++) if (pm[k] & ~t->lastw[which][k]) covered = 0;
        const int table = NVMTL_E78_HAS(pm, NVMTL_ADDRESS_BINDING);
        const nvmtl_address_page *page = (const nvmtl_address_page *)c->address_pages;
        const int samePage = !table || (t->lasttab[which] && page && (c->address_count % NVMTL_TABLES_PER_PAGE) != 0
                                        && (void *)page->buffer.buf == t->lasttab[which]);
        VkDescriptorBufferInfo ai;
        if (covered && samePage && (!table || !nvmtl_address_snapshot(c, which, p->table_mode[which], &ai))) {
            if (table) {
                t->lastdyn[which] = (uint32_t)ai.offset;
                t->lastw[which][0] &= ~t->chg[which][0];   // the kept set still holds the old buffers there
                t->dirty[which] = 0; memset(t->chg[which], 0, sizeof t->chg[which]);
            }
            nvmtl_hot_arm(t, which, p, pm, gtex);
            c->dyn_out[which] = t->lastdyn[which]; c->tab_out[which] = t->lasttab[which];
            nvmtl_enc78_count(E78C_SETREUSE, 1);
            return t->last[which];
        }
    }
    uint64_t m[4];
    for (int k = 0; k < 4; k++) m[k] = pm[k] | (live ? t->lastw[which][k] : 0);
    if (live && t->last_hi[which] > hi) hi = t->last_hi[which];
    if (live && t->last_array[which] > array_len) array_len = t->last_array[which];
    VkDescriptorSet from = VK_NULL_HANDLE; uint64_t cm[4] = { 0, 0, 0, 0 };
    if (live && nvmtl_dirty_only_on()) {
        from = t->last[which];
        for (int k = 0; k < 4; k++) cm[k] = t->lastw[which][k];
        // Word 3 holds the address bit followed by at most 63 storage textures.
        _Static_assert(NVMTL_STEX_BASE == 193 && NVMTL_NSTEX >= 63, "update descriptor copy mask");
        const uint32_t n = t->last_hi[which] < 63 ? t->last_hi[which] : 63;
        cm[3] = (cm[3] & 1ull) | (((1ull << n) - 1) << 1);
        for (int k = 0; k < 4; k++) cm[k] &= ~t->chg[which][k];
    }
    VkDescriptorSet s = VK_NULL_HANDLE;
    unsigned idx = 0;
    nvmtl_frag_key key;
    size_t key_len = 0;
    nvmtl_frag_set *fill = NULL;
    // Only a changed sampled slot can enter here. The command buffer owns the resources and immutable sets.
    _Static_assert(NVMTL_NBUF == 32 && NVMTL_NTEX == 128 && NVMTL_ADDRESS_BINDING == 192, "update fragment masks");
    if (which == 1 && p->gmask_ok && !p->bmask_ok && !hi && !array_len && !tb && t->dirty[1]
        && ((t->chg[1][0] >> 32) || t->chg[1][1] || (uint32_t)t->chg[1][2])
        && (!m[3] || (m[3] == 1 && nvmtl_table_ubo()))
        && __builtin_popcountll(m[0]) + __builtin_popcountll(m[1]) + __builtin_popcountll(m[2]) <= NVMTL_FRAG_SLOTS) {
        key.layout = p->layout;
        key.table_mode = p->table_mode[1];
        memcpy(key.twin, p->twin[1], sizeof key.twin);
        memcpy(key.mask, m, sizeof m);
        memcpy(key.general, gtex, sizeof gtex);
        unsigned n = 0;
        uint64_t hash = (uintptr_t)p->layout;
        for (unsigned w = 0; w < 3; ++w) {
            for (uint64_t bits = m[w]; bits; bits &= bits - 1) {
                nvmtl_slot resolved;
                const nvmtl_slot *sl = nvmtl_snapshot_slot(t, 1, 64 * w + __builtin_ctzll(bits), key.twin, &resolved);
                memcpy(&key.slots[n++], sl, sizeof *sl);
                hash = nvmtl_splitmix64(hash ^ (uintptr_t)sl->h ^ sl->off);
            }
        }
        key_len = offsetof(nvmtl_frag_key, slots) + n * sizeof(nvmtl_slot);
        nvmtl_frag_set *ways = t->frag[hash & 7];
        // Prefer an empty way, then evict the older set even when alternating views hash alike.
        fill = &ways[0];
        for (unsigned i = 0; i < 2; ++i) {
            nvmtl_frag_set *e = &ways[i];
            if (!e->set) { fill = e; break; }
            if (e->idx < fill->idx) fill = e;
            if (e->idx >= c->nsets || c->sets[e->idx].set != e->set || memcmp(&e->key, &key, key_len)) continue;
            uint32_t dyn = 0;
            if (m[3]) {
                // Binding 640 has fixed offset zero and range NVMTL_TABLE_BYTES. Never reuse the table contents.
                const nvmtl_address_page *page = c->address_pages;
                if (!page || !e->tab || page->buffer.buf != e->tab || !(c->address_count % NVMTL_TABLES_PER_PAGE)) continue;
                VkDescriptorBufferInfo ai;
                if (nvmtl_address_snapshot(c, 1, p->table_mode[1], &ai)) { c->skipped++; return VK_NULL_HANDLE; }
                dyn = (uint32_t)ai.offset;
            }
            c->dyn_out[1] = dyn; c->tab_out[1] = e->tab;
            s = e->set; idx = e->idx;
            nvmtl_enc78_count(E78C_SETREUSE, 1);
            break;
        }
    }
    if (!s) {
        s = nvmtl_snapshot_set_md(c, which, hi, array_len, p, m, tb, from, from ? cm : NULL, storage16_bias, p->table_mode[which]);
        if (!s) return s;
        idx = c->nsets - 1;
        if (fill) {
            memcpy(&fill->key, &key, key_len);
            fill->tab = c->tab_out[1]; fill->set = s; fill->idx = idx;
        }
        nvmtl_enc78_count(E78C_SETNEW, 1);
    }
    t->last[which] = s; t->last_idx[which] = idx; t->last_hi[which] = hi; t->dirty[which] = 0;
    t->last_array[which] = array_len;
    t->last_heap[which] = p->table_mode[which];
    t->last_tbany[which] = tb != NULL;
    if (tb) memcpy(t->lasttb[which], tb, sizeof t->lasttb[which]);
    memcpy(t->last_general_tex[which], gtex, sizeof gtex);
    t->last_storage16_bias[which] = storage16_bias;
    memcpy(t->last_levels[which], p->levels[which], sizeof p->levels[which]);
    t->last_twin_mask[which] = p->twin_mask[which];
    if (p->twin_mask[which]) memcpy(t->last_twin[which], p->twin[which], sizeof p->twin[which]);
    t->lastdyn[which] = c->dyn_out[which]; t->lasttab[which] = c->tab_out[which];
    memset(t->chg[which], 0, sizeof t->chg[which]);
    memcpy(t->lastw[which], m, sizeof m);
    nvmtl_hot_arm(t, which, p, pm, gtex);
    return s;
}

void nvmtl_vk_get_host_copy_bindings(const nvk_cmdbuf *c, unsigned encoders, nvmtl_host_copy_bindings *out)
{
    if (!c) return;
    const nvmtl_bindtable *table = (const nvmtl_bindtable *)c->table;
    nvmtl_host_copy_bindings_seal(table ? &table->host_copies : NULL, encoders, c->compute_encoders,
                                  c->host_copy_untracked, c->direct_sass, out);
}

__attribute__((cold, noinline))
void nvmtl_vk_note_host_copy_binding(nvk_cmdbuf *c, const void *handle, uint32_t index)
{
    nvmtl_bindtable *table = c ? (nvmtl_bindtable *)c->table : NULL;
    if (!c || c->host_copy_untracked || !table) return;
    if (nvmtl_host_copy_bindings_record(&table->host_copies, handle, index, NVMTL_NBUF))
        c->host_copy_untracked = 1;
}

int nvmtl_vk_bind_buffer(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_buffer *b, size_t offset)
{
    if (index >= NVMTL_NBUF) { nvlog("bind buffer: index %u is outside [0,%d)", index, NVMTL_NBUF); return -1; }
    if (!b) {
        if (set > 1) return -1;
        if (!c->table || ((nvmtl_bindtable *)c->table)->s[set][index].kind == NVMTL_SLOT_NONE) return 0;
        int r = nvmtl_bind_slot(c, set, index, NVMTL_SLOT_NONE, NULL, 0);
        if (!r) { nvmtl_slot *sl = &((nvmtl_bindtable *)c->table)->s[set][index]; sl->size = 0; sl->address = 0; }
        return r;
    }
    if (!b->buf || offset >= b->size) {   // not the buffer that was there before
        nvlog("bind buffer: offset %zu outside length %zu", offset, b->size);
        (void)nvmtl_vk_bind_buffer(c, set, index, NULL, 0);
        return -1;
    }
    int r = nvmtl_bind_slot(c, set, index, NVMTL_SLOT_BUF, b->buf, offset);
    if (!r && c->table) { nvmtl_bindtable *t = (nvmtl_bindtable *)c->table; nvmtl_slot *sl = &t->s[set][index]; uint64_t a = nvmtl_vk_buffer_address(b);
              if (sl->size != b->size || sl->address != a) t->dirty[set] = 1;
              sl->size = b->size; sl->address = a; }
    return r;
}
void *nvmtl_vk_buffers_keep(const nvk_cmdbuf *c)
{
    nvmtl_slot (*k)[NVMTL_NBUF] = calloc(2, sizeof *k);
    const nvmtl_bindtable *t = c->table;
    for (int set = 0; k && t && set < 2; set++) memcpy(k[set], t->s[set], sizeof k[set]);
    return k;
}
void nvmtl_vk_buffers_back(nvk_cmdbuf *c, void *kept)
{
    const nvmtl_slot (*k)[NVMTL_NBUF] = kept;
    nvmtl_bindtable *t = c->table;
    for (uint32_t set = 0; k && t && set < 2; set++) for (uint32_t i = 0; i < NVMTL_NBUF; i++) {
        const nvmtl_slot *was = &k[set][i]; nvmtl_slot *sl = &t->s[set][i];
        if (sl->kind == was->kind && sl->h == was->h && sl->off == was->off && sl->size == was->size && sl->address == was->address) continue;
        if (nvmtl_bind_slot(c, set, i, was->kind, was->h, was->off)) continue;
        sl->size = was->size; sl->address = was->address; t->dirty[set] = 1;   /* setBytes binds a slice of its buffer: the size is the slice's */
    }
    free(kept);
}
int nvmtl_vk_trace_buffers(nvk_cmdbuf *c, char *out, size_t cap)
{
    if (!out || cap < 16) return 0;
    out[0] = 0;
    if (!c || !c->table) { snprintf(out, cap, " (no bind table)"); return 0; }
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    size_t n = 0, lim = cap - 8;
    int k = 0;
    for (int set = 0; set < 2; set++)
        for (int i = 0; i < NVMTL_NBUF; i++) {
            nvmtl_slot *s = &t->s[set][i];
            if (s->kind != NVMTL_SLOT_BUF) continue;
            int w = snprintf(out + n, lim - n, " %c%d 0x%llx+%zu/%zu", set ? 'f' : 'v', i,
                             (unsigned long long)s->address, s->off, s->size);
            if (w < 0 || (size_t)w >= lim - n) { out[n] = 0; snprintf(out + n, cap - n, " +more"); return k; }
            n += (size_t)w; k++;
        }
    if (!k) snprintf(out, cap, " (none)");
    return k;
}
/* The command buffer retains both textures. Allocate saved views only for sets that park them. */
struct nvmtl_parked_textures {
    uint64_t mask[2], self[2], enc[2];   /* enc: the slot's enc_tex bit before it was parked */
    void *sample[NVMTL_NTEX], *storage[NVMTL_NTEX];
    size_t sample_off[NVMTL_NTEX], storage_off[NVMTL_NTEX];
    uint8_t sample_kind[NVMTL_NTEX], storage_kind[NVMTL_NTEX];
};

int nvmtl_vk_bind_parked_texture(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *sample, void *faces, void *storage, void *levels, int texel, int twin, int srgb)
{
    if (set > 1 || index >= NVMTL_NTEX) return -1;
    struct nvmtl_parked_textures *p = c->parked_tex[set];
    if (!p) {
        p = calloc(1, sizeof *p);
        if (!p) return -1;
        c->parked_tex[set] = p;
    }
    const unsigned w = index >> 6;
    const uint64_t bit = 1ull << (index & 63);
    nvmtl_bindtable *t = c->table;
    if (!(p->mask[w] & bit)) {
        const nvmtl_slot *s = t ? &t->s[set][NVMTL_NBUF + index] : NULL;
        const nvmtl_slot *u = t ? &t->s[set][NVMTL_STEX_BASE + index] : NULL;
        p->sample[index] = s ? s->h : NULL;
        p->sample_off[index] = s ? s->off : 0;
        p->sample_kind[index] = s ? s->kind : NVMTL_SLOT_NONE;
        p->storage[index] = u ? u->h : NULL;
        p->storage_off[index] = u ? u->off : 0;
        p->storage_kind[index] = u ? u->kind : NVMTL_SLOT_NONE;
        p->enc[w] = (p->enc[w] & ~bit) | (t ? t->enc_tex[set][w] & bit : 0);
        if (set == 1) p->self[w] = (p->self[w] & ~bit) | (c->self_tex_slots[w] & bit);
    }
    const int kind = texel ? NVMTL_SLOT_TEXBUF : NVMTL_SLOT_TEX;
    if (nvmtl_bind_slot(c, set, NVMTL_NBUF + index, sample ? kind : NVMTL_SLOT_NONE, sample, sample ? (size_t)faces : 0)) return -1;
    p->mask[w] |= bit;
    c->parked_tex_active[set] = 1;
    if (!set) c->srgb_embedded[w] = (c->srgb_embedded[w] & ~bit) | (srgb ? bit : 0);
    if (set == 1) {
        c->self_tex_slots[w] &= ~bit;
        c->self_tex = !!(c->self_tex_slots[0] | c->self_tex_slots[1]);
    }
    return nvmtl_bind_slot(c, set, NVMTL_STEX_BASE + index, storage ? (twin ? NVMTL_SLOT_TWIN : kind) : NVMTL_SLOT_NONE, storage, storage ? (size_t)levels : 0);
}

static void nvmtl_srgb_slots(const nvk_cmdbuf *c, const uint64_t direct[2], uint64_t slots[2])
{
    const struct nvmtl_parked_textures *p = c->parked_tex[0];
    for (unsigned w = 0; w < 2; w++)
        slots[w] = (direct[w] & ~(p ? p->mask[w] : 0ull)) | c->srgb_embedded[w];
}

static void nvmtl_unpark_texture(nvk_cmdbuf *c, uint32_t set, uint32_t index, int replacing_sample)
{
    struct nvmtl_parked_textures *p = c->parked_tex[set];
    const unsigned w = index >> 6;
    const uint64_t bit = 1ull << (index & 63);
    if (!p) { c->parked_tex_active[set] = 0; return; }
    if (!(p->mask[w] & bit)) return;
    p->mask[w] &= ~bit;
    if (!set) c->srgb_embedded[w] &= ~bit;
    c->parked_tex_active[set] = !!(p->mask[0] | p->mask[1]);
    /* Even a same-handle app bind changes ownership without advancing texgen. */
    if (c->table) ((nvmtl_bindtable *)c->table)->emb_fn[set] = NULL;
    if (!replacing_sample) {
        nvmtl_bind_slot(c, set, NVMTL_NBUF + index, p->sample_kind[index], p->sample[index], p->sample_off[index]);
        if (set == 1) {
            c->self_tex_slots[w] = (c->self_tex_slots[w] & ~bit) | (p->self[w] & bit);
            c->self_tex = !!(c->self_tex_slots[0] | c->self_tex_slots[1]);
        }
        nvmtl_bind_slot(c, set, NVMTL_STEX_BASE + index, p->storage_kind[index], p->storage[index], p->storage_off[index]);
        /* giving back what an earlier encoder left there is not a binding by this one */
        nvmtl_bindtable *t = c->table;
        if (t) {
            t->enc_tex[set][w] = (t->enc_tex[set][w] & ~bit) | (p->enc[w] & bit);
            if (t->last_heap[set] & NVMTL_TABLE_PRESENCE) t->last_heap[set] = UINT8_MAX;
        }
    } else {
        nvmtl_bind_slot(c, set, NVMTL_STEX_BASE + index, NVMTL_SLOT_NONE, NULL, 0);
    }
}

void nvmtl_vk_parked_textures_keep(nvk_cmdbuf *c, uint32_t set, const uint64_t keep[2])
{
    if (set > 1) return;
    if (!c->parked_tex[set]) { c->parked_tex_active[set] = 0; return; }
    struct nvmtl_parked_textures *p = c->parked_tex[set];
    for (unsigned w = 0; w < 2; ++w) {
        for (uint64_t drop = p->mask[w] & ~(keep ? keep[w] : 0); drop; drop &= drop - 1)
            nvmtl_unpark_texture(c, set, 64 * w + __builtin_ctzll(drop), 0);
        /* A pass restart or an unrelated fragment setter can reassert these before an emb_same hit. */
        if (set == 1) c->self_tex_slots[w] &= ~p->mask[w];
    }
    if (set == 1) c->self_tex = !!(c->self_tex_slots[0] | c->self_tex_slots[1]);
}

int nvmtl_vk_bind_texture(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_image *img)
{
    if (index >= NVMTL_NTEX) { nvlog("bind texture: index %u is outside [0,%d)", index, NVMTL_NTEX); return -1; }
    return nvmtl_vk_bind_texture_view(c, set, index, img->view, NULL);
}
int nvmtl_vk_bind_sampler(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_sampler *s)
{
    if (index >= NVMTL_NSAMP) { nvlog("bind sampler: index %u is outside [0,%d)", index, NVMTL_NSAMP); return -1; }
    // the app set this slot itself, so a sampler parked here has nothing to hand back
    if (set <= 1 && c->table) {
        nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
        if (t->park_mask[set] & (1u << index)) {
            t->park_mask[set] &= ~(1u << index); t->emb_fn[set] = NULL;
            if (t->last_heap[set] & NVMTL_TABLE_SAMPLERS) t->last_heap[set] = UINT8_MAX;   // the saved sampler changed even on a same-handle bind
        }
    }
    return nvmtl_bind_slot(c, set, NVMTL_NBUF + NVMTL_NTEX + index, s ? NVMTL_SLOT_SAMP : NVMTL_SLOT_NONE, s ? s->s : NULL, s ? (size_t)s->pixel : 0);
}
/* Metal keeps an app's sampler in its slot while a shader with its own constexpr or argument-buffer sampler draws. Vulkan
   has no such samplers, so the translator parks them in slots the shader leaves free. Keep what each one displaced and put
   it back once a shader no longer needs the slot: Core Animation binds a linear sampler once, then its Dock upscale read a
   parked nearest sampler and drew 32x32 blocks (#363). NVMTL_NO_SAMPLER_RESTORE=1 keeps the old behaviour. */
static int nvmtl_sampler_restore_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_NO_SAMPLER_RESTORE"); on = !(e && *e && *e != '0');
        nvlog("vk: app samplers displaced by a shader's own sampler are %s (NVMTL_NO_SAMPLER_RESTORE=%s)", on ? "put back" : "left overwritten (OLD)", e ? e : "unset"); }
    return on;
}
int nvmtl_vk_bind_parked_sampler(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_sampler *s)
{
    if (!nvmtl_sampler_restore_on()) return nvmtl_vk_bind_sampler(c, set, index, s);
    if (index >= NVMTL_NSAMP || set > 1) { nvlog("bind parked sampler: index %u set %u out of range", index, set); return -1; }
    const uint32_t b = NVMTL_NBUF + NVMTL_NTEX + index, bit = 1u << index;
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    const uint8_t kind = t ? t->s[set][b].kind : NVMTL_SLOT_NONE;
    void *h = t ? t->s[set][b].h : NULL;
    const size_t off = t ? t->s[set][b].off : 0;
    const int parked = t && (t->park_mask[set] & bit) && kind == t->park_kind[set][index] && h == t->park_h[set][index];
    int r = nvmtl_bind_slot(c, set, b, s ? NVMTL_SLOT_SAMP : NVMTL_SLOT_NONE, s ? s->s : NULL, s ? (size_t)s->pixel : 0);
    if (r) return r;
    t = (nvmtl_bindtable *)c->table;
    if (!t) return 0;   /* a slot cleared before anything was bound: there is nothing to park */
    if (!parked) { t->park_saved_kind[set][index] = kind; t->park_saved[set][index] = h; t->park_saved_off[set][index] = off; }
    t->park_kind[set][index] = t->s[set][b].kind; t->park_h[set][index] = t->s[set][b].h;
    t->park_mask[set] |= bit;
    return 0;
}
void nvmtl_vk_parked_samplers_keep(nvk_cmdbuf *c, uint32_t set, uint32_t keep)
{
    nvmtl_bindtable *t = c ? (nvmtl_bindtable *)c->table : NULL;
    if (!t || set > 1) return;
    for (uint32_t drop = t->park_mask[set] & ~keep; drop; drop &= drop - 1) {
        const uint32_t i = (uint32_t)__builtin_ctz(drop), b = NVMTL_NBUF + NVMTL_NTEX + i;
        const nvmtl_slot *sl = &t->s[set][b];
        if (sl->kind == t->park_kind[set][i] && sl->h == t->park_h[set][i])
            nvmtl_bind_slot(c, set, b, t->park_saved_kind[set][i], t->park_saved[set][i], t->park_saved_off[set][i]);
        t->park_mask[set] &= ~(1u << i);
        t->emb_fn[set] = NULL;
    }
}
/* A mesh or object stage runs on the vertex set, but Metal keeps their argument tables apart. take() copies what the app
   bound there, clear() leaves the set as a new encoder has it, put() gives the app its bindings back. */
struct nvmtl_vertex_keep { uint64_t enc_tex[NVMTL_NTEX / 64]; uint32_t n; nvmtl_slot s[NVMTL_NBIND]; };
void nvmtl_vk_vertex_clear(nvk_cmdbuf *c)
{
    nvmtl_vk_parked_textures_keep(c, 0, NULL);
    nvmtl_vk_parked_samplers_keep(c, 0, 0);
    nvmtl_bindtable *t = c->table;
    if (!t) return;
    for (uint32_t b = 0; b < t->used[0]; b++) {
        nvmtl_bind_slot(c, 0, b, NVMTL_SLOT_NONE, NULL, 0);
        t->s[0][b].size = 0; t->s[0][b].address = 0;
    }
    memset(t->enc_tex[0], 0, sizeof t->enc_tex[0]);
    t->emb_fn[0] = NULL;
    if (t->last_heap[0] & NVMTL_TABLE_PRESENCE) t->last_heap[0] = UINT8_MAX;
}
void *nvmtl_vk_vertex_take(nvk_cmdbuf *c)
{
    struct nvmtl_vertex_keep *k = calloc(1, sizeof *k);
    if (!k) return NULL;
    nvmtl_vk_parked_textures_keep(c, 0, NULL);   /* parked slots go back to the app's before they are copied */
    nvmtl_vk_parked_samplers_keep(c, 0, 0);
    const nvmtl_bindtable *t = c->table;
    if (t) {
        k->n = t->used[0];
        memcpy(k->s, t->s[0], k->n * sizeof k->s[0]);
        memcpy(k->enc_tex, t->enc_tex[0], sizeof k->enc_tex);
    }
    return k;
}
void nvmtl_vk_vertex_put(nvk_cmdbuf *c, void *keep)
{
    struct nvmtl_vertex_keep *k = keep;
    nvmtl_vk_vertex_clear(c);
    for (uint32_t b = 0; b < k->n; b++) {
        const nvmtl_slot *s = &k->s[b];
        if (s->kind == NVMTL_SLOT_NONE || nvmtl_bind_slot(c, 0, b, s->kind, s->h, s->off)) continue;
        nvmtl_slot *sl = &((nvmtl_bindtable *)c->table)->s[0][b];
        sl->size = s->size; sl->address = s->address;
    }
    if (c->table) memcpy(((nvmtl_bindtable *)c->table)->enc_tex[0], k->enc_tex, sizeof k->enc_tex);
    free(k);
}

int nvmtl_vk_sample_positions_backend(void) { return nvmtl_vk_init() == 0 && g_sample_locations; }
// Fixed Vulkan sample locations use the same pattern as Metal, even without programmable MSAA.
int nvmtl_vk_sample_payload_available(void)
{
    return g_sample_locations || (g_lim.standardSampleLocations &&
        g_lim.maxPushConstantsSize >= NVMTL_SAMPLE_POSITION_OFFSET + NVMTL_SAMPLE_POSITION_BYTES);
}
int nvmtl_vk_sample_positions_default(uint32_t count, nvmtl_sample_pattern *out)
{
    /* Without the programmable-position backend the hardware still draws the standard pattern, which is Metal's default.
       Apps read these positions and pass them back to setSamplePositions; returning nothing left their array
       uninitialised, the pass then failed validation and drew nothing (Chess). */
    if (nvmtl_vk_sample_positions_backend() && count != 1 && !(g_sample_props.sampleLocationSampleCounts & count)) return -1;
    return nvmtl_sample_default(count, out);
}
static VkSampleLocationsInfoEXT nvmtl_sample_info(const nvmtl_sample_pattern *p, VkSampleLocationEXT vk[8])
{
    for (uint32_t i = 0; i < p->count; ++i) vk[i] = (VkSampleLocationEXT){ nvmtl_sample_raster_coordinate(p->position[i].x), nvmtl_sample_raster_coordinate(p->position[i].y) };
    return (VkSampleLocationsInfoEXT){ VK_STRUCTURE_TYPE_SAMPLE_LOCATIONS_INFO_EXT, NULL,
        (VkSampleCountFlagBits)p->count, {1,1}, p->count, vk };
}

/*
 * Framebuffer fetch ([[color(n)]] reads, Apple's programmable blending): the translator gives each read colour attachment an
 * input attachment at set 3, binding 192+n. Every render pass in an app declares its colour attachments as input
 * attachments too (in GENERAL layout, with a self-dependency), so a pipeline that reads them stays compatible with every
 * other pipeline of the pass; a draw with such a pipeline binds set 3 to the open pass's colour views behind a by-region
 * barrier, so it reads what the earlier draws wrote. Blender's Eevee resolves its lighting that way on Apple GPUs (the
 * identity this driver answers with), and read nothing before: every lit surface came out black (#152). WindowServer keeps
 * its passes as they were (NVMTL_FBFETCH_WS=1 opts it in) until this is proven on the desktop; NVMTL_NO_FBFETCH=1 turns it off.
 */
#define NVMTL_FETCH_SET 3
#define NVMTL_FETCH_BINDING 192
static VkDescriptorSetLayout g_fetchLayout, g_emptyLayout;
static VkDescriptorPool g_fetchPools[64]; static unsigned g_nfetchPools;
static int nvmtl_fbfetch_on(void)
{
    static _Atomic int on = -1;
    int v = atomic_load_explicit(&on, memory_order_acquire);
    if (v < 0) {
        const char *off = getenv("NVMTL_NO_FBFETCH"), *ws = getenv("NVMTL_FBFETCH_WS");
        const int is_ws = getprogname() && !strcmp(getprogname(), "WindowServer");
        v = !(off && off[0] == '1') && !(is_ws && ws && ws[0] == '0');
        int expected = -1;
        if (atomic_compare_exchange_strong_explicit(&on, &expected, v, memory_order_acq_rel, memory_order_acquire)) {
            nvlog("vk: framebuffer fetch %s", v ? "ON - render passes declare their colour attachments as input attachments"
                                                : (is_ws && ws && ws[0] == '0') ? "off in WindowServer (NVMTL_FBFETCH_WS=0)" : "OFF (NVMTL_NO_FBFETCH=1)");
        } else {
            v = expected;
        }
    }
    return v;
}
uint32_t nvmtl_spirv_fetch_mask(const void *code, size_t bytes)
{
    const uint32_t *w = (const uint32_t *)code; const size_t nw = bytes / 4; uint32_t m = 0;
    if (nw < 5 || w[0] != 0x07230203u) return 0;
    for (size_t i = 5; i < nw; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
        if (!wc || i + wc > nw) break;
        if (op == 71 && wc == 4 && w[i + 2] == 33 && w[i + 3] >= NVMTL_FETCH_BINDING && w[i + 3] < NVMTL_FETCH_BINDING + NVMTL_NCOL)
            m |= 1u << (w[i + 3] - NVMTL_FETCH_BINDING);
        i += wc;
    }
    return m;
}
static int nvmtl_fetch_layouts_locked(void)
{
    if (g_fetchLayout) return 0;
    VkDescriptorSetLayoutBinding fb[NVMTL_NCOL];
    for (uint32_t i = 0; i < NVMTL_NCOL; i++)
        fb[i] = (VkDescriptorSetLayoutBinding){ NVMTL_FETCH_BINDING + i, VK_DESCRIPTOR_TYPE_INPUT_ATTACHMENT, 1, VK_SHADER_STAGE_FRAGMENT_BIT, NULL };
    VkDescriptorSetLayoutCreateInfo fli = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, NVMTL_NCOL, fb };
    VkDescriptorSetLayoutCreateInfo eli = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, 0, NULL };
    if (pvkCreateDescriptorSetLayout(g_dev, &fli, NULL, &g_fetchLayout) != VK_SUCCESS) { g_fetchLayout = VK_NULL_HANDLE; return -1; }
    if (pvkCreateDescriptorSetLayout(g_dev, &eli, NULL, &g_emptyLayout) != VK_SUCCESS) { g_emptyLayout = VK_NULL_HANDLE; return -1; }
    return 0;
}
static void nvmtl_fetch_barrier(nvk_cmdbuf *c)
{
    // what the earlier draws (or triangles) of this pass wrote is what the next one reads (the pass's self-dependency)
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_ACCESS_INPUT_ATTACHMENT_READ_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
                          VK_DEPENDENCY_BY_REGION_BIT, 1, &mb, 0, NULL, 0, NULL);
}
// <wtl>
static void nvmtl_self_tex_barrier(nvk_cmdbuf *c)
{
    // A draw that samples its own pass's attachment must see the earlier draws: Intel's render cache is not coherent
    // with the sampler, so without this WindowServer's software cursor and QuartzCore's self-sampled attachment_0
    // blend modes (26..61) read stale framebuffer contents. Keep VK_DEPENDENCY_BY_REGION_BIT as required by Vulkan
    // for framebuffer-space subpass self-dependencies (r71).
    if (!c->self_tex || !c->in_rp) return;
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
                          VK_DEPENDENCY_BY_REGION_BIT, 1, &mb, 0, NULL, 0, NULL);
}
static VkDescriptorSet nvmtl_fetch_set_make(nvk_cmdbuf *c, uint32_t mask);
static VkDescriptorSet nvmtl_fetch_set(nvk_cmdbuf *c, uint32_t mask)
{
    // One set per pass and mask, not one per draw: the set only names the pass's colour views, which do not change
    // between the draws of a pass, and allocating and writing it for each draw cost WindowServer about a millisecond
    // per frame of window drag.
    if (c->fetch_last_set && c->fetch_last_mask == mask && !memcmp(c->fetch_last_view, c->fetchview, sizeof c->fetchview))
        return (VkDescriptorSet)c->fetch_last_set;
    VkDescriptorSet set = nvmtl_fetch_set_make(c, mask);
    c->fetch_last_set = (void *)set; c->fetch_last_mask = mask;
    memcpy(c->fetch_last_view, c->fetchview, sizeof c->fetchview);
    return set;
}
// </wtl>
static VkDescriptorSet nvmtl_fetch_set_make(nvk_cmdbuf *c, uint32_t mask)   // <wtl>
{
    VkDescriptorSet set = VK_NULL_HANDLE; VkDescriptorPool pool = VK_NULL_HANDLE;
    pthread_mutex_lock(&g_desc_lock);
    VkResult r = VK_ERROR_OUT_OF_POOL_MEMORY;
    for (unsigned k = g_nfetchPools; k-- > 0 && r != VK_SUCCESS;) {
        VkDescriptorSetAllocateInfo ai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, g_fetchPools[k], 1, &g_fetchLayout };
        pool = g_fetchPools[k]; r = pvkAllocateDescriptorSets(g_dev, &ai, &set);
    }
    if (r != VK_SUCCESS && g_nfetchPools < 64) {
        VkDescriptorPoolSize ps = { VK_DESCRIPTOR_TYPE_INPUT_ATTACHMENT, NVMTL_NCOL * 1024 };
        VkDescriptorPoolCreateInfo pci = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, VK_DESCRIPTOR_POOL_CREATE_FREE_DESCRIPTOR_SET_BIT, 1024, 1, &ps };
        if (pvkCreateDescriptorPool(g_dev, &pci, NULL, &g_fetchPools[g_nfetchPools]) == VK_SUCCESS) {
            pool = g_fetchPools[g_nfetchPools++];
            VkDescriptorSetAllocateInfo ai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, 1, &g_fetchLayout };
            r = pvkAllocateDescriptorSets(g_dev, &ai, &set);
        }
    }
    pthread_mutex_unlock(&g_desc_lock);
    if (r != VK_SUCCESS) return VK_NULL_HANDLE;
    if (c->nsets == c->capsets) {
        unsigned cap = c->capsets ? c->capsets * 2 : 64;
        nvk_setref *grown = (nvk_setref *)realloc(c->sets, cap * sizeof *grown);
        if (!grown) { pthread_mutex_lock(&g_desc_lock); pvkFreeDescriptorSets(g_dev, pool, 1, &set); pthread_mutex_unlock(&g_desc_lock); return VK_NULL_HANDLE; }
        c->sets = grown; c->capsets = cap;
    }
    c->sets[c->nsets++] = (nvk_setref){ pool, set };   // freed with the command buffer's other sets
    c->nsets_global++;
    VkDescriptorImageInfo ii[NVMTL_NCOL]; VkWriteDescriptorSet w[NVMTL_NCOL]; uint32_t nw = 0;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        if (!(mask & (1u << i))) continue;
        // A [[color(n)]] the pass has no attachment for reads the zeroed dummy image (Metal leaves that read undefined).
        // Core Animation's fragment shaders declare color(0), color(1) and color(2) and draw in passes with one colour
        // attachment: refusing those draws dropped every background fill, so in Terminal cleared screens, erased lines
        // and backspaced letters stayed on screen (2.1.0, which added framebuffer fetch).
        void *view = c->fetchview[i] ? c->fetchview[i] : g_dummyImg.view;
        if (!view) return VK_NULL_HANDLE;
        ii[nw] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)view,
                                          c->fetchview[i] ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
        w[nw] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_FETCH_BINDING + i, 0, 1,
                                        VK_DESCRIPTOR_TYPE_INPUT_ATTACHMENT, &ii[nw], NULL, NULL };
        nw++;
    }
    if (nw) pvkUpdateDescriptorSets(g_dev, nw, w, 0, NULL);
    return set;
}

/* With framebuffer fetch off (the WindowServer default) a fragment shader that reads [[color(n)]] still has the input
 * attachment descriptors at set 3, and nothing was bound there: the read was undefined. Core Animation's uber fragment
 * shader reads color(0..2) at its entry, so every compositor pass that uses it depends on that read. One set, made once,
 * points every binding at the zeroed dummy image, the same image a fetch pass uses for an attachment it does not have. */
static VkDescriptorSet nvmtl_fetch_zero_set(void)
{
    static VkDescriptorSet zero;
    if (zero) return zero;
    if (!g_dummyImg.view) return VK_NULL_HANDLE;
    pthread_mutex_lock(&g_desc_lock);
    if (!zero && !nvmtl_fetch_layouts_locked()) {
        VkDescriptorSet set = VK_NULL_HANDLE; VkResult r = VK_ERROR_OUT_OF_POOL_MEMORY;
        for (unsigned k = g_nfetchPools; k-- > 0 && r != VK_SUCCESS;) {
            VkDescriptorSetAllocateInfo ai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, g_fetchPools[k], 1, &g_fetchLayout };
            r = pvkAllocateDescriptorSets(g_dev, &ai, &set);
        }
        if (r != VK_SUCCESS && g_nfetchPools < 64) {
            VkDescriptorPoolSize ps = { VK_DESCRIPTOR_TYPE_INPUT_ATTACHMENT, NVMTL_NCOL * 1024 };
            VkDescriptorPoolCreateInfo pci = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, VK_DESCRIPTOR_POOL_CREATE_FREE_DESCRIPTOR_SET_BIT, 1024, 1, &ps };
            if (pvkCreateDescriptorPool(g_dev, &pci, NULL, &g_fetchPools[g_nfetchPools]) == VK_SUCCESS) {
                VkDescriptorSetAllocateInfo ai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, g_fetchPools[g_nfetchPools++], 1, &g_fetchLayout };
                r = pvkAllocateDescriptorSets(g_dev, &ai, &set);
            }
        }
        if (r == VK_SUCCESS) {
            VkDescriptorImageInfo ii[NVMTL_NCOL]; VkWriteDescriptorSet w[NVMTL_NCOL];
            for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
                ii[i] = (VkDescriptorImageInfo){ VK_NULL_HANDLE, (VkImageView)g_dummyImg.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
                w[i] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_FETCH_BINDING + i, 0, 1, VK_DESCRIPTOR_TYPE_INPUT_ATTACHMENT, &ii[i], NULL, NULL };
            }
            pvkUpdateDescriptorSets(g_dev, NVMTL_NCOL, w, 0, NULL);
            zero = set;
            nvlog("vk: framebuffer fetch is off and a pipeline reads [[color(n)]] - those reads see the dummy image, not an unbound descriptor");
        }
    }
    pthread_mutex_unlock(&g_desc_lock);
    return zero;
}

static void nvmtl_bind_graphics_sets(nvk_cmdbuf *c, VkPipelineLayout layout, uint32_t count,
                                    const VkDescriptorSet *sets, uint32_t offset_count, const uint32_t *offsets)
{
    int same = c->graphics_layout == (void *)layout && c->graphics_set_count == count
        && c->graphics_offset_count == offset_count;
    for (uint32_t i = 0; same && i < count; i++) same = c->graphics_sets[i] == (void *)sets[i];
    for (uint32_t i = 0; same && i < offset_count; i++) same = c->graphics_offsets[i] == offsets[i];
    if (same) return;
    pvkCmdBindDescriptorSets(c->cb, VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, count, sets, offset_count, offsets);
    c->graphics_layout = (void *)layout; c->graphics_set_count = count; c->graphics_offset_count = offset_count;
    for (uint32_t i = 0; i < count; i++) c->graphics_sets[i] = (void *)sets[i];
    for (uint32_t i = 0; i < offset_count; i++) c->graphics_offsets[i] = offsets[i];
}

void nvmtl_vk_cmd_bind_set(nvk_cmdbuf *c, nvk_pipeline *p)
{
    VkDescriptorSet s[3] = { nvmtl_snapshot_set_c(c, 0, p), nvmtl_snapshot_set_c(c, 1, p), p->has_heap ? g_heapSet : VK_NULL_HANDLE };
    if (!s[0] || !s[1]) { c->nobind = 1; return; }
    c->nobind = 0;
    // Mesa sends every constant of the draw again after a push, so push only what changed.
    if (c->sample_pattern.count && nvmtl_vk_sample_payload_available() &&
        (c->pushed_layout != p->layout || memcmp(c->pushed_positions, c->sample_pattern.position, NVMTL_SAMPLE_POSITION_BYTES))) {
        pvkCmdPushConstants(c->cb, (VkPipelineLayout)p->layout, VK_SHADER_STAGE_FRAGMENT_BIT, NVMTL_SAMPLE_POSITION_OFFSET,
                           NVMTL_SAMPLE_POSITION_BYTES, c->sample_pattern.position);
        c->pushed_layout = p->layout; memcpy(c->pushed_positions, c->sample_pattern.position, NVMTL_SAMPLE_POSITION_BYTES);
    }
    nvmtl_bind_graphics_sets(c, (VkPipelineLayout)p->layout, p->has_heap ? 3 : 2, s, nvmtl_table_ubo() ? 2 : 0, c->dyn_out);
    c->fetch_draw = 0;
    if (p->skip_draws) { c->nobind = 1; return; }
    if (p->fetch_zero) {
        VkDescriptorSet zs = nvmtl_fetch_zero_set();
        if (zs) pvkCmdBindDescriptorSets(c->cb, VK_PIPELINE_BIND_POINT_GRAPHICS, (VkPipelineLayout)p->layout, NVMTL_FETCH_SET, 1, &zs, 0, NULL);
        else { static int said; if (said++ < 4) nvlog("vk: no descriptor set for the [[color(n)]] reads of a pipeline with fetch off - they stay undefined"); }
    }
    if (p->fetch_mask && c->in_rp) {
        VkDescriptorSet fs = nvmtl_fetch_set(c, p->fetch_mask);
        if (!fs) { static int said; if (said++ < 4) nvlog("vk: framebuffer fetch set could not be made (mask 0x%x) - this draw is skipped", p->fetch_mask); c->nobind = 1; return; }
        pvkCmdBindDescriptorSets(c->cb, VK_PIPELINE_BIND_POINT_GRAPHICS, (VkPipelineLayout)p->layout, NVMTL_FETCH_SET, 1, &fs, 0, NULL);
        /* Draw commands emit nvmtl_fetch_barrier(c) once before the first draw/sub-draw (r71). */
        c->fetch_draw = 1;
    }
}

#define NVMTL_DEPTH_USAGE (VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT | \
                           VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT)
int nvmtl_vk_depth_create(uint32_t w, uint32_t h, nvk_image *out)
{
    return nvmtl_vk_depth_create_ex(w, h, VK_FORMAT_D32_SFLOAT, VK_IMAGE_ASPECT_DEPTH_BIT, out);
}
int nvmtl_vk_depth_create_ex(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, nvk_image *out)
{ return nvmtl_vk_depth_create_ms(w, h, vkfmt, aspect, 1, out); }
int nvmtl_vk_depth_create_ms(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, nvk_image *out)
{ return nvmtl_vk_depth_create_full(w, h, vkfmt, aspect, samples, samples > 1 ? 4u : 2u, 1u, 1u, out); }
static int placed_ok(const VkMemoryRequirements *mr, const nvk_heap *heap, size_t offset, const char *what);
static int nvmtl_vk_depth_create_full_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, uint32_t mtl_type,
                               uint32_t layers, uint32_t mips, nvk_heap *heap, size_t offset, nvk_image *out);
/* Puts a new image in the place of one from the pool, in memory of its own: the kernel gives that out zeroed, a shared
   slab does not. */
int nvmtl_vk_rt_pool_renew(nvk_image *i, int is_depth, uint32_t aspect)
{
    if (i->samples > 1) return -1;   // always cleared through the image (nvmtl_first_use_resets), never renewed
    nvk_image n;
    const int was = t_skip_suballoc_pool;
    t_skip_suballoc_pool = 1;
    const int rc = is_depth ? nvmtl_vk_depth_create_full(i->w, i->h, i->fmt, aspect, 1, 2, 1, 1, &n)
                            : nvmtl_vk_image_create_typed(i->w, i->h, i->fmt, i->bpp, 0, i->mips, (i->storage ? NVMTL_IMAGE_STORAGE : 0) | (i->own_views ? NVMTL_IMAGE_OWN_VIEWS : 0), 2, 1, &n);
    t_skip_suballoc_pool = was;
    if (rc) return -1;
    nvk_image old = *i;
    *i = n;   // first: another thread may be reading the size and format, which are the same in both
    nvmtl_vk_rt_pool_live(-(int64_t)old.alloc);
    if (nvmtl_vk_rt_pool_put(&old, is_depth, aspect)) nvmtl_vk_image_destroy(&old);
    nvmtl_vk_rt_pool_live((int64_t)n.alloc);
    return 0;
}

int nvmtl_vk_depth_create_full(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, uint32_t mtl_type,
                               uint32_t layers, uint32_t mips, nvk_image *out)
{
    nvk_image pending = {0};
    int result = nvmtl_vk_depth_create_full_lifetime_body(w, h, vkfmt, aspect, samples, mtl_type, layers, mips, NULL, 0, &pending);
    if (result) { nvmtl_failed_image(&pending); memset(out, 0, sizeof *out); }
    else { nvmtl_commit_image(&pending); *out = pending; }
    return result;
}
static uint32_t nvmtl_depth_bpp(uint32_t vkfmt) { return vkfmt == VK_FORMAT_D16_UNORM || vkfmt == VK_FORMAT_D16_UNORM_S8_UINT ? 2 : vkfmt == VK_FORMAT_S8_UINT ? 1 : 4; }
static int nvmtl_vk_depth_create_full_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, uint32_t mtl_type,
                               uint32_t layers, uint32_t mips, nvk_heap *heap, size_t offset, nvk_image *out)
{
    if (nvmtl_vk_init()) return -1;
    if (!layers) layers = 1;
    if (!mips) mips = 1;
    if (mtl_type == 5 && layers != 6) layers = 6;
    const int cube = mtl_type == 5 || mtl_type == 6;
    memset(out, 0, sizeof *out); out->w = w; out->h = h; out->fmt = vkfmt; out->bpp = nvmtl_depth_bpp(vkfmt); out->samples = samples > 1 ? samples : 1;
    out->mtl_type = mtl_type == 3 || cube || mtl_type == 8 ? mtl_type : (samples > 1 ? 4 : 2); out->layers = layers; out->mips = mips;
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, cube ? VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT : 0, VK_IMAGE_TYPE_2D,
        (VkFormat)vkfmt, { w, h, 1 }, mips, layers, (VkSampleCountFlagBits)out->samples, VK_IMAGE_TILING_OPTIMAL,
        NVMTL_DEPTH_USAGE, VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    if (samples == 1 && nvmtl_vk_cube_compat(mtl_type, w, h, layers)) ici.flags |= VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT;
    out->vkflags = (uint32_t)ici.flags;
    VKCK(nvmtl_opaque_CreateImage(g_dev, &ici, NULL, &out->img), "vkCreateImage(depth)");
    out->usage = (uint32_t)ici.usage;
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, out->img, &mr);
    if (heap) {
        if (placed_ok(&mr, heap, offset, "placed depth image")) return -1;
        VKCK(pvkBindImageMemory(g_dev, out->img, (VkDeviceMemory)heap->mem, offset), "vkBindImageMemory(placed depth)");
        out->mem = heap->mem; out->placed = 1;
    } else if (ipool_image_bind((VkImage)out->img, &mr, out) != 0) {
        VKCK(nvmtl_alloc_opaque_image_mem(&mr, &out->mem, &out->sysmem, "depth"), "vkAllocateMemory(depth)");
        out->alloc = mr.size;
        VKCK(pvkBindImageMemory(g_dev, out->img, out->mem, 0), "vkBindImageMemory(depth)");
    }
    VkImageViewType vt = out->mtl_type == 3 || out->mtl_type == 8 ? VK_IMAGE_VIEW_TYPE_2D_ARRAY : out->mtl_type == 5 ? VK_IMAGE_VIEW_TYPE_CUBE
                       : out->mtl_type == 6 ? VK_IMAGE_VIEW_TYPE_CUBE_ARRAY : VK_IMAGE_VIEW_TYPE_2D;
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, out->img, vt,
        (VkFormat)vkfmt, { 0 }, { (VkImageAspectFlags)aspect, 0, mips, 0, layers } };
    VKCK(nvmtl_opaque_CreateImageView(g_dev, &vci, NULL, &out->view), "vkCreateImageView(depth)");
    return 0;
}

void nvmtl_vk_cmd_set_depth(nvk_cmdbuf *c, int test, int write, int compare)
{
    const uint8_t t = test ? 1u : 0u, w = write ? 1u : 0u, cmp = (uint8_t)compare;
    if (c->depth_state_set && c->depth_test == t && c->depth_write_set == w && c->depth_cmp == cmp)
        return;
    if (!c->depth_state_set || c->depth_test != t) pvkCmdSetDepthTestEnable(c->cb, t ? VK_TRUE : VK_FALSE);
    if (!c->depth_state_set || c->depth_write_set != w) pvkCmdSetDepthWriteEnable(c->cb, w ? VK_TRUE : VK_FALSE);
    if (!c->depth_state_set || c->depth_cmp != cmp) pvkCmdSetDepthCompareOp(c->cb, (VkCompareOp)compare);
    c->depth_test = t; c->depth_write_set = w; c->depth_cmp = cmp; c->depth_state_set = 1u;
}

int nvmtl_vk_pipeline_create_depth(const void *vs, size_t vn, const void *fs, size_t fn, int bgra, int hasDepth, nvk_pipeline *out)
{
    return nvmtl_vk_pipeline_create_ex(vs, vn, fs, fn, bgra ? VK_FORMAT_B8G8R8A8_UNORM : VK_FORMAT_R8G8B8A8_UNORM, hasDepth, out);
}
int nvmtl_vk_pipeline_create_ex(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, int hasDepth, nvk_pipeline *out)
{
    return nvmtl_vk_pipeline_create_ex2(vs, vn, fs, fn, vkfmt, hasDepth ? VK_FORMAT_D32_SFLOAT : 0, out);
}
#include "nvmtl_physical_bounds.h"
#include "nvmtl_independent_helpers.h"
static NSData *nvmtl_safe_physical_shader(const void *data, size_t len) {
    if (len % sizeof(uint32_t)) { nvlog("physical bounds: malformed shader size"); return nil; }
    NSMutableData *result = [NSMutableData dataWithBytes:data length:len];
    int n = nvmtl_relax_physical_bounds(result.mutableBytes, len / sizeof(uint32_t));
    if (n < 0) { nvlog("physical bounds: malformed shader or allocation failure"); return nil; }
    if (n) nvlog("physical bounds: relaxed %d allocation-relative access chains", n);
    return nvmtl_independent_helpers(result);
}
#include "nvmtl_readonly_metadata.h"
static int nvmtl_align_guard_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_NO_ALIGN_GUARD"); on = !(e && e[0] == '1');
        nvlog("align guard: %s (NVMTL_NO_ALIGN_GUARD=%s, translator %s)", on ? "ON - a misaligned binding runs the SAFE module, as Apple runs it" : "OFF",
              e ? e : "unset", xlate_lower_ex ? "reports promises" : "has NO nvmtl_lower_buffer_addresses_ex - guard inert"); }
    return on;
}
static _Atomic unsigned long long g_ag_render_safe, g_ag_untraceable, g_ag_guarded, g_ag_switched;
static int nvmtl_spirv_ssbo_table(const void *spv, size_t n)
{
    const uint32_t *w = (const uint32_t *)spv; size_t nw = n / 4;
    if (nw < 5 || w[0] != 0x07230203u) return 0;
    uint32_t tid = 0;
    for (size_t i = 5; i < nw; ) { uint32_t len = w[i] >> 16, op = w[i] & 0xffffu; if (!len || i + len > nw) return 0;
        if (op == 71 && len >= 4 && w[i + 2] == 33 && w[i + 3] == 640) tid = w[i + 1];
        i += len; }
    if (!tid) return 0;
    for (size_t i = 5; i < nw; ) { uint32_t len = w[i] >> 16, op = w[i] & 0xffffu; if (!len || i + len > nw) return 0;
        if (op == 59 && len >= 4 && w[i + 2] == tid) return w[i + 3] == 12;
        i += len; }
    return 0;
}
static _Atomic unsigned long long g_g1_refused;
// Lowering flags: the module for buffers bound at any multiple of 2 bytes, or of 1 byte; and the request for info[4] and
// info[5], the buffers that need such a module when their offset is not a multiple of 2, of 4.
enum { NVMTL_AG_ANY2 = 0x20, NVMTL_AG_ANY1 = 0x40, NVMTL_AG_STARTS = 0x80, NVMTL_AG_INFO = 6 };
static NSData *nvmtl_address_shader_g0(const void *data, size_t len, uint32_t flags, uint32_t *info);
static NSData *nvmtl_address_shader_g_uncached(const void *data, size_t len, uint32_t flags, uint32_t *info);
static NSData *nvmtl_address_shader_g(const void *data, size_t len, uint32_t flags, uint32_t *info) {
    /* 16-shard in-RAM cache keyed by 32B SHA-256 (zero full-SPIR-V key copy!) + fscache lowered-SPIR-V persistence. */
    static NSMutableDictionary *shards[16];
    static os_unfair_lock shard_lk[16];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (int s = 0; s < 16; s++) {
            shards[s] = [NSMutableDictionary new];
            shard_lk[s] = OS_UNFAIR_LOCK_INIT;
        }
    });
    const int ubo = nvmtl_table_ubo();
    uint8_t digest[32];
    {
        CC_SHA256_CTX ctx;
        CC_SHA256_Init(&ctx);
        static const char tag[4] = {'L','O','W','2'};
        uint32_t hdr[2] = { flags, (uint32_t)ubo };
        CC_SHA256_Update(&ctx, tag, 4);
        CC_SHA256_Update(&ctx, hdr, sizeof hdr);
        CC_SHA256_Update(&ctx, data, (CC_LONG)len);
        CC_SHA256_Final(digest, &ctx);
    }
    const unsigned sh = digest[0] & 15u;
    NSData *key = [NSData dataWithBytes:digest length:32];
    os_unfair_lock_lock(&shard_lk[sh]);
    NSArray *hit = shards[sh][key];
    os_unfair_lock_unlock(&shard_lk[sh]);
    if (hit) {
        if (info) memcpy(info, [hit[1] bytes], NVMTL_AG_INFO * sizeof *info);
        return hit[0] == (id)[NSNull null] ? nil : hit[0];
    }
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    if (fsc) {
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, digest, &sl)) {
            uint32_t got[NVMTL_AG_INFO];
            if (sl.size >= sizeof got + 20 && ((sl.size - sizeof got) % 4) == 0) {
                memcpy(got, sl.data, sizeof got);
                const uint8_t *spvPtr = (const uint8_t *)sl.data + sizeof got;
                if (*(const uint32_t *)spvPtr == 0x07230203u) {
                    NSData *d = [NSData dataWithBytes:spvPtr length:sl.size - sizeof got];
                    nvmtl_fsc_release(&sl);
                    if (info) memcpy(info, got, sizeof got);
                    os_unfair_lock_lock(&shard_lk[sh]);
                    if (shards[sh].count >= 512) [shards[sh] removeAllObjects];
                    shards[sh][key] = @[d, [NSData dataWithBytes:got length:sizeof got]];
                    os_unfair_lock_unlock(&shard_lk[sh]);
                    return d;
                }
            }
            nvmtl_fsc_release(&sl);
        }
    }
    uint32_t got[NVMTL_AG_INFO] = {0};
    NSData *d = nvmtl_address_shader_g_uncached(data, len, flags, got);
    if (info) memcpy(info, got, sizeof got);
    if (d && fsc) {
        size_t total = sizeof got + d.length;
        uint8_t *buf = (uint8_t *)malloc(total);
        if (buf) {
            memcpy(buf, got, sizeof got);
            memcpy(buf + sizeof got, d.bytes, d.length);
            (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, digest, buf, total, NVMTL_FSC_PUT_ASYNC);
            free(buf);
        }
    }
    os_unfair_lock_lock(&shard_lk[sh]);
    if (shards[sh].count >= 512) [shards[sh] removeAllObjects];
    shards[sh][key] = @[d ?: (id)[NSNull null], [NSData dataWithBytes:got length:sizeof got]];
    os_unfair_lock_unlock(&shard_lk[sh]);
    return d;
}
static _Atomic unsigned long long g_g1_descriptors;
static NSData *nvmtl_address_shader_g_uncached(const void *data, size_t len, uint32_t flags, uint32_t *info) {
    NSData *d = nvmtl_address_shader_g0(data, len, flags, info);
    if (d && nvmtl_table_ubo() && nvmtl_spirv_ssbo_table(d.bytes, d.length)) {
        // Address lowering refused this module, so its buffers are still descriptors and its table at 640 is still a
        // storage buffer. The descriptor path serves such a module as it did before the table became a Uniform block;
        // only the table has to move with it.
        uint8_t *out = NULL; size_t n = 0; char err[512] = {0};
        if (xlate_to_uniform && !xlate_to_uniform(d.bytes, d.length, &out, &n, err, sizeof err)) {
            NSData *moved = [NSData dataWithBytes:out length:n]; xlate_free(out, n);
            if (!nvmtl_spirv_ssbo_table(moved.bytes, moved.length)) {
                const unsigned long long k = atomic_fetch_add(&g_g1_descriptors, 1) + 1;
                if (k <= 16 || !(k & (k - 1))) nvlog("G1: a module address lowering refused keeps its buffer descriptors; its table at 640 moved to a Uniform block (%llu so far)", k);
                return moved;
            }
        }
        const unsigned long long k = atomic_fetch_add(&g_g1_refused, 1) + 1;
        if (k <= 16 || !(k & (k - 1))) nvlog("G1: a module still declares a STORAGE-buffer table at 640 while the table is Uniform - REFUSED (%llu so far; %s; NVMTL_TABLE_SSBO=1 restores it)", k,
                                             xlate_to_uniform ? (err[0] ? err : "the table did not move") : "the translator has no nvmtl_table_to_uniform");
        return nil;
    }
    return d;
}
static NSData *nvmtl_address_shader_g0(const void *data, size_t len, uint32_t flags, uint32_t *info) {
    if (info) memset(info, 0, NVMTL_AG_INFO * sizeof *info);
    __attribute__((objc_precise_lifetime)) NSData *prepared = nvmtl_preserve_readonly_metadata([NSData dataWithBytes:data length:len]);
    data = prepared.bytes; len = prepared.length;
    static unsigned said;
    if (!nvmtl_xlate_ready() || !xlate_lower || !xlate_free) {
        if (said++ < 40) nvlog("address lowering UNAVAILABLE (translator exports no nvmtl_lower_buffer_addresses): shader kept as-is");
        return nvmtl_safe_physical_shader(data, len);
    }
    uint8_t *out = NULL; size_t n = 0; char err[512] = {0};
    const int ubo = nvmtl_table_ubo();
    const int ex = xlate_lower_ex && (nvmtl_align_guard_on() || ubo);
    if (ex ? xlate_lower_ex(data, len, flags | (ubo ? 2u : 0u), &out, &n, info, err, sizeof err) : xlate_lower(data, len, &out, &n, err, sizeof err)) {
        if (info) memset(info, 0, 4 * sizeof *info);   // which buffers need another module stays: they are all descriptors now
        if (flags & (NVMTL_AG_ANY2 | NVMTL_AG_ANY1)) { nvlog("a kernel cannot run with a buffer bound off a 4-byte boundary: %s", err); return nil; }
        if (said++ < 40) nvlog("address lowering REFUSED, shader kept as-is: %s", err);
        return nvmtl_safe_physical_shader(data, len);
    }
    if (info && !nvmtl_align_guard_on()) memset(info, 0, NVMTL_AG_INFO * sizeof *info);
    NSData *result = nvmtl_safe_physical_shader(out, n); xlate_free(out, n); return result;
}
// `unit`: 0, or 1 or 2 for buffers bound at any multiple of so many bytes. `by` receives the buffers that need such a module.
static uint32_t nvmtl_any_offset_flags(uint32_t unit) { return unit ? 1u | (unit == 1 ? NVMTL_AG_ANY1 : NVMTL_AG_ANY2) : 0; }
static NSData *nvmtl_address_shader(const void *data, size_t len, uint32_t unit, uint32_t *by2, uint32_t *by4) {
    if (unit) return nvmtl_address_shader_g(data, len, nvmtl_any_offset_flags(unit), NULL);
    /* FLAG_AUTO_CLAMP_ALIGN = 0x10 tells r59 libnvmtl_translate to inspect + clamp alignment promises in ONE pass. */
    uint32_t info[NVMTL_AG_INFO] = {0};
    const uint32_t f0 = nvmtl_align_guard_on() ? 0x10u | NVMTL_AG_STARTS : 0u;
    NSData *d = nvmtl_address_shader_g(data, len, f0, info);
    if (g_ssbo_align <= 4) { *by2 = info[4]; *by4 = info[5]; }
    if (d && (info[0] || info[2])) {
        const unsigned long long k = atomic_fetch_add(&g_ag_render_safe, 1) + 1;
        if (!(k & (k - 1))) nvlog("align guard: %llu render module(s) built SAFE - %u access(es) rested on a promised %u-byte alignment (bindings %#x%s)",
                                  k, info[3], info[1], info[0], info[2] ? ", untraceable" : "");
        d = nvmtl_address_shader_g(data, len, 1, NULL);
    }
    return d;
}
int nvmtl_vk_pipeline_create_ex2(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, nvk_pipeline *out)
{
    return nvmtl_vk_pipeline_create_blend(vs, vn, fs, fn, vkfmt, depthfmt, NULL, out);
}
// kind: what the shader wants at each location, 0 where it does nothing with the value. The translator loads every declared input, so a load alone does not count.
static int nvmtl_spv_input_kinds(const void *spv, size_t n, uint8_t kind[32])
{
    const uint32_t *w = (const uint32_t *)spv; size_t nw = n / 4; memset(kind, 0, 32);
    if (nw < 5 || w[0] != 0x07230203u) return -1;
    uint32_t bound = w[3]; if (!bound || bound > (1u << 22)) return -1;
    uint8_t *tk = calloc(bound, 1), *loc = calloc(bound, 1);
    if (!tk || !loc) { free(tk); free(loc); return -1; }
    for (size_t i = 5; i < nw; ) {
        uint32_t len = w[i] >> 16, op = w[i] & 0xffffu; if (!len || i + len > nw) { free(tk); free(loc); return -1; }
        const uint32_t *a = w + i + 1;
        if (op == 71 && len >= 4 && a[0] < bound && a[1] == 30 && a[2] < 32) loc[a[0]] = (uint8_t)(a[2] + 1);
        else if (op == 22 && len >= 3 && a[0] < bound) tk[a[0]] = 1;
        else if (op == 21 && len >= 4 && a[0] < bound) tk[a[0]] = a[2] ? 2 : 3;
        else if (op == 23 && len >= 4 && a[0] < bound && a[1] < bound) tk[a[0]] = tk[a[1]];
        else if (op == 32 && len >= 4 && a[0] < bound && a[2] < bound) tk[a[0]] = tk[a[2]];
        else if (op == 59 && len >= 4 && a[0] < bound && a[1] < bound && a[2] == 1 && loc[a[1]]) tk[a[1]] = tk[a[0]] ? tk[a[0]] : 1;
        else if (op == 61 && len >= 4 && a[1] < bound && a[2] < bound && loc[a[2]] && tk[a[2]]) { loc[a[1]] = loc[a[2]]; tk[a[1]] = tk[a[2]]; }
        i += len;
    }
    int body = 0;
    for (size_t i = 5; i < nw; i += w[i] >> 16) {   // a second pass: a loop can name a value above its load
        const uint32_t len = w[i] >> 16, op = w[i] & 0xffffu, *a = w + i + 1;
        if (op == 54) body = 1;
        if (!body || (op == 61 && len >= 4 && a[2] < bound && loc[a[2]] && tk[a[2]])) continue;
        for (uint32_t j = 0; j + 1 < len; j++) if (a[j] < bound && loc[a[j]] && tk[a[j]]) kind[loc[a[j]] - 1] = tk[a[j]];
    }
    free(tk); free(loc); return 0;
}
static int nvmtl_vk_format_is_vertex(VkFormat f)
{
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (!g_vk_fmt_props_fn) return 1;
    VkFormatProperties p; memset(&p, 0, sizeof p); g_vk_fmt_props_fn(g_pdev, f, &p);
    return (p.bufferFeatures & VK_FORMAT_FEATURE_VERTEX_BUFFER_BIT) != 0;
}
_Static_assert(VK_FORMAT_R8G8_UINT - 2 == VK_FORMAT_R8G8_USCALED && VK_FORMAT_R8G8_SINT - 2 == VK_FORMAT_R8G8_SSCALED, "INT-2 = SCALED (8-bit)");
_Static_assert(VK_FORMAT_R8_UINT - 2 == VK_FORMAT_R8_USCALED && VK_FORMAT_R8G8B8A8_SINT - 2 == VK_FORMAT_R8G8B8A8_SSCALED, "INT-2 = SCALED (8-bit)");
_Static_assert(VK_FORMAT_R16_UINT - 2 == VK_FORMAT_R16_USCALED && VK_FORMAT_R16G16B16A16_SINT - 2 == VK_FORMAT_R16G16B16A16_SSCALED, "INT-2 = SCALED (16-bit)");
// VK_FORMAT_UNDEFINED: the device cannot fetch this for such a shader variable, the vertex shader has to load it
static VkFormat nvmtl_vertex_vkformat(uint32_t mtl, int kind)
{
    static const struct { uint8_t mtl, isint; VkFormat vk; } T[] = {
        { 1, 1, VK_FORMAT_R8G8_UINT }, { 2, 1, VK_FORMAT_R8G8B8_UINT }, { 3, 1, VK_FORMAT_R8G8B8A8_UINT },
        { 4, 1, VK_FORMAT_R8G8_SINT }, { 5, 1, VK_FORMAT_R8G8B8_SINT }, { 6, 1, VK_FORMAT_R8G8B8A8_SINT },
        { 7, 0, VK_FORMAT_R8G8_UNORM }, { 8, 0, VK_FORMAT_R8G8B8_UNORM }, { 9, 0, VK_FORMAT_R8G8B8A8_UNORM },
        { 10, 0, VK_FORMAT_R8G8_SNORM }, { 11, 0, VK_FORMAT_R8G8B8_SNORM }, { 12, 0, VK_FORMAT_R8G8B8A8_SNORM },
        { 13, 1, VK_FORMAT_R16G16_UINT }, { 14, 1, VK_FORMAT_R16G16B16_UINT }, { 15, 1, VK_FORMAT_R16G16B16A16_UINT },
        { 16, 1, VK_FORMAT_R16G16_SINT }, { 17, 1, VK_FORMAT_R16G16B16_SINT }, { 18, 1, VK_FORMAT_R16G16B16A16_SINT },
        { 19, 0, VK_FORMAT_R16G16_UNORM }, { 20, 0, VK_FORMAT_R16G16B16_UNORM }, { 21, 0, VK_FORMAT_R16G16B16A16_UNORM },
        { 22, 0, VK_FORMAT_R16G16_SNORM }, { 23, 0, VK_FORMAT_R16G16B16_SNORM }, { 24, 0, VK_FORMAT_R16G16B16A16_SNORM },
        { 25, 0, VK_FORMAT_R16G16_SFLOAT }, { 26, 0, VK_FORMAT_R16G16B16_SFLOAT }, { 27, 0, VK_FORMAT_R16G16B16A16_SFLOAT },
        { 28, 0, VK_FORMAT_R32_SFLOAT }, { 29, 0, VK_FORMAT_R32G32_SFLOAT }, { 30, 0, VK_FORMAT_R32G32B32_SFLOAT }, { 31, 0, VK_FORMAT_R32G32B32A32_SFLOAT },
        { 32, 2, VK_FORMAT_R32_SINT }, { 33, 2, VK_FORMAT_R32G32_SINT }, { 34, 2, VK_FORMAT_R32G32B32_SINT }, { 35, 2, VK_FORMAT_R32G32B32A32_SINT },
        { 36, 2, VK_FORMAT_R32_UINT }, { 37, 2, VK_FORMAT_R32G32_UINT }, { 38, 2, VK_FORMAT_R32G32B32_UINT }, { 39, 2, VK_FORMAT_R32G32B32A32_UINT },
        { 40, 0, VK_FORMAT_A2B10G10R10_SNORM_PACK32 }, { 41, 0, VK_FORMAT_A2B10G10R10_UNORM_PACK32 }, { 42, 0, VK_FORMAT_B8G8R8A8_UNORM },
        { 45, 1, VK_FORMAT_R8_UINT }, { 46, 1, VK_FORMAT_R8_SINT }, { 47, 0, VK_FORMAT_R8_UNORM }, { 48, 0, VK_FORMAT_R8_SNORM },
        { 49, 1, VK_FORMAT_R16_UINT }, { 50, 1, VK_FORMAT_R16_SINT }, { 51, 0, VK_FORMAT_R16_UNORM }, { 52, 0, VK_FORMAT_R16_SNORM },
        { 53, 0, VK_FORMAT_R16_SFLOAT }, { 54, 0, VK_FORMAT_B10G11R11_UFLOAT_PACK32 }, { 55, 0, VK_FORMAT_E5B9G9R9_UFLOAT_PACK32 } };
    VkFormat v = VK_FORMAT_UNDEFINED; int isint = 0;
    for (size_t i = 0; i < sizeof T / sizeof T[0]; i++) if (T[i].mtl == mtl) { v = T[i].vk; isint = T[i].isint; break; }
    if (v == VK_FORMAT_UNDEFINED) return v;
    if (kind == 1 && isint == 2) return VK_FORMAT_UNDEFINED;   // Vulkan converts no 32 bit integers
    if (isint == 1 && kind == 1) v = (VkFormat)(v - 2);
    return nvmtl_vk_format_is_vertex(v) ? v : VK_FORMAT_UNDEFINED;
}
static int nvmtl_vertex_input_build_kinds(const nvk_vertex_input *vin, const uint8_t kind[32], VkVertexInputBindingDescription *vib, uint32_t *nvib,
                                          VkVertexInputAttributeDescription *via, uint32_t *nvia, VkVertexInputBindingDivisorDescriptionKHR *vdiv,
                                          uint32_t *ndiv, nvk_pipeline *p)
{
    uint32_t *mask = &p->vin_mask, *dyn = &p->vin_dyn, *stv = p->vin_stride;
    p->vin_pull = 0;
    *nvib = *nvia = *ndiv = *mask = *dyn = 0; memset(stv, 0, 32 * sizeof *stv);
    if (vin && vin->nattr > NVMTL_NVIN) return -1;
    uint32_t described = 0;
    for (uint32_t k = 0; vin && k < vin->nattr; k++) {
        uint32_t loc = vin->attr[k].location, buf = vin->attr[k].buffer;
        if (loc >= NVMTL_NVIN || buf >= NVMTL_NVIN) { nvlog("G16 pipeline: vertex attribute %u / buffer %u is outside [0,%d)", loc, buf, NVMTL_NVIN); return -1; }
        if (described & (1u << loc)) return -1;
        described |= 1u << loc;
        if (!kind[loc]) continue;
        uint32_t stride = vin->layout[buf].stride;
        if ((stride != NVMTL_STRIDE_DYNAMIC && stride > g_lim.maxVertexInputBindingStride) ||
            vin->attr[k].offset > g_lim.maxVertexInputAttributeOffset || nvmtl_vertex_vkformat(vin->attr[k].mtlfmt, kind[loc]) == VK_FORMAT_UNDEFINED)
            p->vin_pull |= 1u << buf;
    }
    for (uint32_t k = 0; vin && k < vin->nattr; k++) {
        uint32_t loc = vin->attr[k].location, buf = vin->attr[k].buffer;
        if (!kind[loc]) continue;
        if (p->vin_pull & (1u << buf)) {
            if (*mask & (1u << buf)) continue;
            if (loc >= g_lim.maxVertexInputAttributes || buf >= g_lim.maxVertexInputBindings || vin->layout[buf].step > 2) {
                static _Atomic int said;
                if (!atomic_exchange(&said, 1)) nvlog("vertex pull: no usable input for location %u, binding %u, step %u — REFUSED",
                    loc, buf, vin->layout[buf].step);
                return -1;
            }
            // The first replaced input frees both a location and the binding for its address record.
            via[(*nvia)++] = (VkVertexInputAttributeDescription){ loc, buf, VK_FORMAT_R32G32B32A32_UINT, 0 };
            vib[(*nvib)++] = (VkVertexInputBindingDescription){ buf, 0, VK_VERTEX_INPUT_RATE_VERTEX };
            *mask |= 1u << buf;
            if (vin->layout[buf].step) stv[buf] = vin->layout[buf].stride;
            if (stv[buf] == NVMTL_STRIDE_DYNAMIC) *dyn |= 1u << buf;
            continue;
        }
        via[*nvia] = (VkVertexInputAttributeDescription){ loc, buf, nvmtl_vertex_vkformat(vin->attr[k].mtlfmt, kind[loc]), vin->attr[k].offset }; (*nvia)++;
        if (*mask & (1u << buf)) continue;
        *mask |= 1u << buf;
        uint32_t step = vin->layout[buf].step, stride = step == 0 ? 0 : vin->layout[buf].stride;
        if (stride == NVMTL_STRIDE_DYNAMIC) { *dyn |= 1u << buf; stride = 0; }
        stv[buf] = stride;
        if (step > 2) { nvlog("G16 pipeline: vertex step function %u (per patch) is tessellation — not carried", step); return -1; }
        const uint32_t rate = vin->layout[buf].rate;
        if (step == 2 && rate != 1) {
            if (g_divisor && rate && rate <= g_max_divisor) vdiv[(*ndiv)++] = (VkVertexInputBindingDivisorDescriptionKHR){ buf, rate };
            else { static int said; if (said++ < 4) nvlog("G16 pipeline: per-instance step rate %u needs VK_KHR_vertex_attribute_divisor "
                "(%s) — stepping once per instance", rate, g_divisor ? "beyond its limit" : "absent"); }
        }
        vib[*nvib] = (VkVertexInputBindingDescription){ buf, stride, step == 2 ? VK_VERTEX_INPUT_RATE_INSTANCE : VK_VERTEX_INPUT_RATE_VERTEX }; (*nvib)++;
    }
    for (uint32_t l = 0; l < NVMTL_NVIN; l++) if (kind[l] && !(described & (1u << l))) { static int said; if (said++ < 8)
        nvlog("G16 pipeline: the vertex shader reads attribute %u and the vertex descriptor does not describe it — it reads undefined values", l); }
    return 0;
}

static uint32_t nvmtl_rt_shape(const nvk_pipeline *p, uint32_t cf[NVMTL_NCOL], uint32_t *rmask)
{
    memset(cf, 0, NVMTL_NCOL * sizeof *cf);
    *rmask = p->rmask;
    if (!p->ncol && p->cfmt) { cf[0] = p->cfmt; *rmask = p->samples > 1 ? 1u : 0u; return 1; }
    uint32_t n = p->ncol > NVMTL_NCOL ? NVMTL_NCOL : p->ncol;
    for (uint32_t i = 0; i < n; i++) cf[i] = p->cfmts[i];
    return n;
}
static int nvmtl_tight_subpass_deps_on(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_TIGHT_SUBPASS_DEPS");
        on = !(e && *e && e[0] == '0');
    }
    return on;
}
static VkResult nvmtl_make_render_pass_ex(const nvk_pipeline *p, uint32_t load, uint32_t load_dontcare,
                                          uint32_t store_discard, int force_general, VkRenderPass *out)
{
    load_dontcare &= ~load;
    VkSampleCountFlagBits sc = (VkSampleCountFlagBits)(p->samples > 1 ? p->samples : 1);
    int ms = p->samples > 1, anyres = 0;
    uint32_t cf[NVMTL_NCOL], rmask, ncol = nvmtl_rt_shape(p, cf, &rmask);
    VkAttachmentDescription atts[2 * NVMTL_NCOL + 1]; uint32_t n = 0;
    VkAttachmentReference cref[NVMTL_NCOL], rref[NVMTL_NCOL], dref = { 0, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL };
    for (uint32_t i = 0; i < ncol; i++) {
        cref[i] = rref[i] = (VkAttachmentReference){ VK_ATTACHMENT_UNUSED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL };
        if (!cf[i]) continue;
        const int ld = (load & NVMTL_LOAD_COLOUR(i)) != 0;
        const int dc = !ld && (load_dontcare & NVMTL_LOAD_COLOUR(i)) != 0;
        cref[i].attachment = n;
        const VkImageLayout outside = force_general & NVMTL_GENERAL_COLOR(i) ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        atts[n++] = (VkAttachmentDescription){ 0, (VkFormat)cf[i], sc,
            ld ? VK_ATTACHMENT_LOAD_OP_LOAD : dc ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR,
            VK_ATTACHMENT_STORE_OP_STORE,
            VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_DONT_CARE,
            ld ? outside : VK_IMAGE_LAYOUT_UNDEFINED, outside };
    }
    if (p->has_depth) {
        const int dl = (load & NVMTL_LOAD_DEPTH) != 0;
        const int ddc = !dl && (load_dontcare & NVMTL_LOAD_DEPTH) != 0;
        const int sl = p->has_stencil ? (load & NVMTL_LOAD_STENCIL) != 0 : dl;
        const int sdc = p->has_stencil ? (!sl && (load_dontcare & NVMTL_LOAD_STENCIL) != 0) : ddc;
        dref.attachment = n;
        atts[n++] = (VkAttachmentDescription){ 0, (VkFormat)(p->dfmt ? p->dfmt : VK_FORMAT_D32_SFLOAT), sc,
            dl ? VK_ATTACHMENT_LOAD_OP_LOAD : ddc ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR,
            VK_ATTACHMENT_STORE_OP_STORE,
            sl ? VK_ATTACHMENT_LOAD_OP_LOAD : !p->has_stencil ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : sdc ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR,
            !p->has_stencil ? VK_ATTACHMENT_STORE_OP_DONT_CARE : VK_ATTACHMENT_STORE_OP_STORE,
            (dl || (p->has_stencil && sl)) ? VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_UNDEFINED,
            VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL };
    }
    for (uint32_t i = 0; ms && i < ncol; i++) {
        if (!cf[i] || !(rmask & (1u << i))) continue;
        rref[i].attachment = n; anyres = 1;
        atts[n++] = (VkAttachmentDescription){ 0, (VkFormat)cf[i], VK_SAMPLE_COUNT_1_BIT,
            VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_STORE, VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_DONT_CARE,
            VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL };
    }
    /* Gate VK_IMAGE_LAYOUT_GENERAL & pInputAttachments strictly on actual framebuffer fetch / self-sampling (r74):
     * normal passes stay in VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL so Intel ANV enables FCV Fast-Clear & CCS_E! */
    VkAttachmentReference iref[NVMTL_NCOL];
    const int input_att = nvmtl_fbfetch_on() && ncol > 0 && p->fetch_mask != 0;
    // GENERAL changes layouts only. Keep the same self-dependency as the pipeline pass.
    const int pass_fetch = ncol > 0 && (input_att || force_general);
    for (uint32_t i = 0; pass_fetch && i < ncol; i++) {
        if (cref[i].attachment != VK_ATTACHMENT_UNUSED) cref[i].layout = VK_IMAGE_LAYOUT_GENERAL;
        if (input_att) iref[i] = (VkAttachmentReference){ cref[i].attachment, VK_IMAGE_LAYOUT_GENERAL };
    }
    VkSubpassDescription sp = { 0, VK_PIPELINE_BIND_POINT_GRAPHICS, input_att ? ncol : 0, input_att ? iref : NULL, ncol, ncol ? cref : NULL, anyres ? rref : NULL,
        p->has_depth ? &dref : NULL, 0, NULL };
    const int tight = nvmtl_tight_subpass_deps_on() && !p->tess;
    const VkPipelineStageFlags dep0_src_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
           | (p->has_depth ? VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkPipelineStageFlags dep0_dst_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT
           | (p->has_depth ? (VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT) : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkAccessFlags dep0_src_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT
           | (p->has_depth ? VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0))
        : VK_ACCESS_MEMORY_WRITE_BIT;
    const VkAccessFlags dep0_dst_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT
           | VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT
           | VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | VK_ACCESS_INDEX_READ_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT
           | (input_att ? VK_ACCESS_INPUT_ATTACHMENT_READ_BIT : 0)
           | (p->has_depth ? (VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT) : 0))
        : (VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT);
    const VkPipelineStageFlags dep1_src_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | (p->has_depth ? VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkPipelineStageFlags dep1_dst_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT
           | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT
           | (p->has_depth ? (VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT) : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkAccessFlags dep1_src_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT
           | (p->has_depth ? VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0))
        : VK_ACCESS_MEMORY_WRITE_BIT;
    const VkAccessFlags dep1_dst_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT
           | VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT
           | VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | VK_ACCESS_INDEX_READ_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT
           | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT
           | (p->has_depth ? (VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT) : 0))
        : (VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT);
    const VkSubpassDependency deps[3] = {
        { VK_SUBPASS_EXTERNAL, 0, dep0_src_stg, dep0_dst_stg, dep0_src_acc, dep0_dst_acc, 0 },
        { 0, VK_SUBPASS_EXTERNAL, dep1_src_stg, dep1_dst_stg, dep1_src_acc, dep1_dst_acc, 0 },
        { 0, 0, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
          VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, (input_att ? VK_ACCESS_INPUT_ATTACHMENT_READ_BIT : 0u) | VK_ACCESS_SHADER_READ_BIT, VK_DEPENDENCY_BY_REGION_BIT } };
    VkRenderPassCreateInfo rpci = { VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, NULL, 0, n, atts, 1, &sp, ncol ? 3u : 2u, deps };
    return pvkCreateRenderPass(g_dev, &rpci, NULL, out);
}
static VkResult nvmtl_make_render_pass(const nvk_pipeline *p, uint32_t load, VkRenderPass *out)
{
    return nvmtl_make_render_pass_ex(p, load, 0u, 0u, 0, out);
}

/* ===== Global deduplicated VkPipelineLayout (8 gfx + 2 cmp) & 16-shard VkRenderPass cache ===== */
static VkPipelineLayout g_shared_gfx_layouts[8];
static VkPipelineLayout g_shared_cmp_layouts[2];
static pthread_mutex_t g_shared_layout_lock = PTHREAD_MUTEX_INITIALIZER;

static VkResult nvmtl_shared_gfx_layout(int has_heap, int has_fetch, int has_tess, VkPipelineLayout *out)
{
    const unsigned idx = ((unsigned)(!!has_heap) << 0) | ((unsigned)(!!has_fetch) << 1) |
                         ((unsigned)(!!has_tess) << 2);
    VkPipelineLayout cached = __atomic_load_n(&g_shared_gfx_layouts[idx], __ATOMIC_ACQUIRE);
    if (cached) { *out = cached; return VK_SUCCESS; }
    if (has_fetch) {
        pthread_mutex_lock(&g_desc_lock);
        const int fl = nvmtl_fetch_layouts_locked();
        pthread_mutex_unlock(&g_desc_lock);
        if (fl) return VK_ERROR_INITIALIZATION_FAILED;
    }
    pthread_mutex_lock(&g_shared_layout_lock);
    cached = g_shared_gfx_layouts[idx];
    if (cached) { pthread_mutex_unlock(&g_shared_layout_lock); *out = cached; return VK_SUCCESS; }
    VkDescriptorSetLayout sl2[4] = { g_setLayout, g_setLayout, has_heap ? g_heapLayout : VK_NULL_HANDLE, VK_NULL_HANDLE };
    uint32_t nsl = has_heap ? 3u : 2u;
    if (has_fetch) {
        if (!has_heap) sl2[2] = g_emptyLayout;
        sl2[3] = g_fetchLayout; nsl = 4u;
    }
    VkPushConstantRange pc[2]; uint32_t npc = 0;
#ifndef NVMTL_TESS_PC_BYTES
#define NVMTL_TESS_PC_BYTES 96
#endif
    if (has_tess) pc[npc++] = (VkPushConstantRange){ VK_SHADER_STAGE_TESSELLATION_CONTROL_BIT, 0, NVMTL_TESS_PC_BYTES };
    if (nvmtl_vk_sample_payload_available()) pc[npc++] = (VkPushConstantRange){ VK_SHADER_STAGE_FRAGMENT_BIT, NVMTL_SAMPLE_POSITION_OFFSET,
        NVMTL_SAMPLE_POSITION_BYTES };
    VkPipelineLayoutCreateInfo plci = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, nsl, sl2, npc, npc ? pc : NULL };
    VkPipelineLayout made = VK_NULL_HANDLE;
    VkResult r = pvkCreatePipelineLayout(g_dev, &plci, NULL, &made);
    if (r == VK_SUCCESS && made) __atomic_store_n(&g_shared_gfx_layouts[idx], made, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&g_shared_layout_lock);
    if (r == VK_SUCCESS) *out = made;
    return r;
}

static VkResult nvmtl_shared_cmp_layout(int has_heap, VkPipelineLayout *out)
{
    const unsigned idx = has_heap ? 1u : 0u;
    VkPipelineLayout cached = __atomic_load_n(&g_shared_cmp_layouts[idx], __ATOMIC_ACQUIRE);
    if (cached) { *out = cached; return VK_SUCCESS; }
    pthread_mutex_lock(&g_shared_layout_lock);
    cached = g_shared_cmp_layouts[idx];
    if (cached) { pthread_mutex_unlock(&g_shared_layout_lock); *out = cached; return VK_SUCCESS; }
    VkDescriptorSetLayout sl2c[3] = { g_setLayout, g_setLayout, has_heap ? g_heapLayout : VK_NULL_HANDLE };
    VkPushConstantRange pcr = { VK_SHADER_STAGE_COMPUTE_BIT, 0, NVMTL_DISPATCH_PC_BYTES };
    VkPipelineLayoutCreateInfo plci = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, has_heap ? 3u : 2u, sl2c, 1, &pcr };
    VkPipelineLayout made = VK_NULL_HANDLE;
    VkResult r = pvkCreatePipelineLayout(g_dev, &plci, NULL, &made);
    if (r == VK_SUCCESS && made) __atomic_store_n(&g_shared_cmp_layouts[idx], made, __ATOMIC_RELEASE);
    pthread_mutex_unlock(&g_shared_layout_lock);
    if (r == VK_SUCCESS) *out = made;
    return r;
}

typedef struct {
    uint32_t ncol, dfmt, samples, rmask, load, load_dontcare, store_discard, flags;
    uint32_t cf[NVMTL_NCOL];
} nvmtl_rp_key_t;
typedef struct nvmtl_rp_node {
    nvmtl_rp_key_t key;
    VkRenderPass rp;
    struct nvmtl_rp_node *next;
} nvmtl_rp_node_t;
static nvmtl_rp_node_t *g_rp_shards[16];
static os_unfair_lock g_rp_shard_lk[16];

static VkResult nvmtl_shared_render_pass_ex(const nvk_pipeline *p, uint32_t load, uint32_t load_dontcare,
                                            uint32_t store_discard, int force_general, VkRenderPass *out)
{
    load_dontcare &= ~load;
    nvmtl_rp_key_t k;
    memset(&k, 0, sizeof k);
    k.ncol = nvmtl_rt_shape(p, k.cf, &k.rmask);
    k.dfmt = p->has_depth ? (p->dfmt ? p->dfmt : VK_FORMAT_D32_SFLOAT) : 0u;
    k.samples = p->samples > 1 ? p->samples : 1u;
    k.load = load;
    k.load_dontcare = load_dontcare;
    k.store_discard = store_discard;
    const int input_att = nvmtl_fbfetch_on() && k.ncol > 0 && p->fetch_mask != 0;
    const int pass_fetch = k.ncol > 0 && (input_att || force_general);
    k.flags = (p->has_depth ? 1u : 0u) | (p->has_stencil ? 2u : 0u) | (p->tess ? 4u : 0u)
            | (input_att ? 8u : 0u) | (pass_fetch ? 32u : 0u) | ((force_general & ~1u) << 5)
            | ((nvmtl_tight_subpass_deps_on() && !p->tess) ? 16u : 0u);
    const uint32_t h = nvmtl_fsc_crc32c(0u, &k, sizeof k);
    const unsigned sh = h & 15u;
    os_unfair_lock_lock(&g_rp_shard_lk[sh]);
    for (nvmtl_rp_node_t *it = g_rp_shards[sh]; it; it = it->next) {
        if (memcmp(&it->key, &k, sizeof k) == 0) {
            *out = it->rp;
            os_unfair_lock_unlock(&g_rp_shard_lk[sh]);
            return VK_SUCCESS;
        }
    }
    os_unfair_lock_unlock(&g_rp_shard_lk[sh]);
    VkRenderPass made = VK_NULL_HANDLE;
    VkResult r = nvmtl_make_render_pass_ex(p, load, load_dontcare, store_discard, force_general, &made);
    if (r != VK_SUCCESS) return r;
    os_unfair_lock_lock(&g_rp_shard_lk[sh]);
    for (nvmtl_rp_node_t *it = g_rp_shards[sh]; it; it = it->next) {
        if (memcmp(&it->key, &k, sizeof k) == 0) {
            *out = it->rp;
            os_unfair_lock_unlock(&g_rp_shard_lk[sh]);
            pvkDestroyRenderPass(g_dev, made, NULL);
            return VK_SUCCESS;
        }
    }
    nvmtl_rp_node_t *node = (nvmtl_rp_node_t *)malloc(sizeof *node);
    if (node) {
        node->key = k; node->rp = made; node->next = g_rp_shards[sh]; g_rp_shards[sh] = node;
        *out = made;
        os_unfair_lock_unlock(&g_rp_shard_lk[sh]);
        return VK_SUCCESS;
    }
    os_unfair_lock_unlock(&g_rp_shard_lk[sh]);
    *out = made;
    return VK_SUCCESS;
}
static VkResult nvmtl_shared_render_pass(const nvk_pipeline *p, uint32_t load, VkRenderPass *out)
{
    return nvmtl_shared_render_pass_ex(p, load, 0u, 0u, 0, out);
}

/* ===== VK_KHR_pipeline_binary Serialization & Replay (NVMTL_FSC_REC_PSO_BINARY) ===== */
#define NVMTL_PSO_BIN_MAGIC 0x4250564Eu /* 'NVPB' */
#define NVMTL_PSO_BIN_VER   14u
#define NVMTL_PSO_BIN_MULTI 4u
/* The sampler tables change all binary headers, including compute variants. */
static uint32_t nvmtl_pso_bin_version(uint32_t kind, uint32_t pull) { return kind == 1u || kind == NVMTL_PSO_BIN_MULTI ? (pull ? 16u : 15u) : NVMTL_PSO_BIN_VER; }
#define NVMTL_PSO_BIN_MAX_STAGES 8u

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t kind;     /* 1=graphics, 2=compute, 3=compute_variant, 4=graphics with dynamic counts */
    uint32_t nbins;
    uint32_t stex_hi[2], stex_array[2];
    nvk_level_run levels[2][NVK_LEVEL_RUNS];
    uint8_t twin[2][NVMTL_NSAMP];
    uint32_t twin_mask[2];
    uint32_t vin_mask;
    uint32_t vin_dyn;
    uint32_t vin_stride[32];
    uint64_t bmask[4];
    uint32_t bmask_ok;
    uint64_t gmask[2][4];
    uint32_t gmask_ok;
    union { uint32_t compute_readonly_slots, vin_pull; };
    uint32_t storage16_bias;
    uint32_t ag_mask, ag_req, ag_by2[2], ag_by4[2];
    uint32_t lin;
    uint64_t tbm[2][7];
    uint32_t tbany;
    uint32_t fetch_mask;
    uint32_t fetch_zero;
    uint8_t  has_heap;
    uint8_t  has_tess;
    uint8_t  has_stage_key;
    uint8_t  simd;
    uint32_t tess_n, tess_cpidx, tess_nvb, tess_vb[8];
    uint8_t  stage_key[32];
    uint8_t  vin_kinds[32];
} nvmtl_pso_bin_hdr_t;

typedef struct {
    uint32_t key_size;
    uint32_t data_size;
    uint8_t  key[VK_MAX_PIPELINE_BINARY_KEY_SIZE_KHR];
} nvmtl_pso_bin_entry_hdr_t;

static void nvmtl_pso_bin_describe(nvmtl_pso_bin_hdr_t *hdr, const nvk_pipeline *p, uint32_t kind, uint32_t nbins, const uint8_t stage_key[32])
{
    memset(hdr, 0, sizeof *hdr);
    hdr->magic = NVMTL_PSO_BIN_MAGIC;
    hdr->version = nvmtl_pso_bin_version(kind, p ? p->vin_pull : 0);
    hdr->kind = kind;
    hdr->nbins = nbins;
    if (p) {
        memcpy(hdr->stex_hi, p->stex_hi, sizeof hdr->stex_hi);
        memcpy(hdr->stex_array, p->stex_array, sizeof hdr->stex_array);
        memcpy(hdr->levels, p->levels, sizeof hdr->levels);
        memcpy(hdr->twin, p->twin, sizeof hdr->twin);
        memcpy(hdr->twin_mask, p->twin_mask, sizeof hdr->twin_mask);
        hdr->vin_mask = p->vin_mask; hdr->vin_dyn = p->vin_dyn;
        memcpy(hdr->vin_stride, p->vin_stride, sizeof hdr->vin_stride);
        memcpy(hdr->bmask, p->bmask, sizeof hdr->bmask); hdr->bmask_ok = p->bmask_ok;
        memcpy(hdr->gmask, p->gmask, sizeof hdr->gmask); hdr->gmask_ok = p->gmask_ok;
        if (kind == 1u || kind == NVMTL_PSO_BIN_MULTI) hdr->vin_pull = p->vin_pull;
        else hdr->compute_readonly_slots = p->compute_readonly_slots;
        hdr->storage16_bias = p->storage16_bias;
        hdr->ag_mask = p->ag_mask; hdr->ag_req = p->ag_req; 
        memcpy(hdr->ag_by2, p->ag_by2, sizeof hdr->ag_by2); memcpy(hdr->ag_by4, p->ag_by4, sizeof hdr->ag_by4);
        hdr->lin = p->lin;
        memcpy(hdr->tbm, p->tbm, sizeof hdr->tbm); hdr->tbany = p->tbany;
        hdr->fetch_mask = p->fetch_mask; hdr->fetch_zero = p->fetch_zero;
        // Bit 0 is the layout. Bits 1–2 and 3–4 select extra words for each stage.
        hdr->has_heap = p->has_heap | (p->table_mode[0] & 6u) | ((p->table_mode[1] & 6u) << 2);
        // Binaries bake in the descriptor layout and contain no SPIR-V to inspect on replay.
        if (p->has_heap) {
            if (nvmtl_vk_heap_extended()) hdr->has_heap |= 32u;
            hdr->has_heap |= g_heap_sampler_binding ? 64u : 128u;  // old records specify neither
        }
        hdr->has_tess = (uint8_t)((p->tess ? 1u : 0u) | (p->heap_written ? 2u : 0u) | 4u);   // 4: this record knows bit 1
        hdr->simd = p->simd;
        hdr->tess_n = p->tess_n; hdr->tess_cpidx = p->tess_cpidx; hdr->tess_nvb = p->tess_nvb;
        memcpy(hdr->tess_vb, p->tess_vb, sizeof hdr->tess_vb);
        memcpy(hdr->vin_kinds, p->vin_kinds, sizeof hdr->vin_kinds);
    }
    if (stage_key) { hdr->has_stage_key = 1u; memcpy(hdr->stage_key, stage_key, 32); }
}
static int nvmtl_vk_capture_pso_binary(VkPipeline pipe, const nvk_pipeline *p, uint32_t kind,
                                       const uint8_t stage_key[32], uint8_t **out_blob, size_t *out_len)
{
    if (!out_blob || !out_len) return -1;
    *out_blob = NULL; *out_len = 0;
    if (kind == 2u) {   // compute: the code belongs to the threadgroup sizes (kind 3), this record only describes the module
        nvmtl_pso_bin_hdr_t *hdr = calloc(1, sizeof *hdr);
        if (!hdr) return -1;
        nvmtl_pso_bin_describe(hdr, p, kind, 0, stage_key);
        *out_blob = (uint8_t *)hdr; *out_len = sizeof *hdr;
        return 0;
    }
    if (!g_pipeline_binary || !pipe || !pvkCreatePipelineBinariesKHR || !pvkGetPipelineBinaryDataKHR ||
        !pvkDestroyPipelineBinaryKHR || !pvkReleaseCapturedPipelineDataKHR)
        return -1;
    VkPipelineBinaryCreateInfoKHR bci = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_CREATE_INFO_KHR, NULL, NULL, pipe, NULL };
    VkPipelineBinaryHandlesInfoKHR bhi = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_HANDLES_INFO_KHR, NULL, 0, NULL };
    VkResult r = pvkCreatePipelineBinariesKHR(g_dev, &bci, NULL, &bhi);
    if (r != VK_SUCCESS || !bhi.pipelineBinaryCount || bhi.pipelineBinaryCount > NVMTL_PSO_BIN_MAX_STAGES) {
        VkReleaseCapturedPipelineDataInfoKHR ri = { VK_STRUCTURE_TYPE_RELEASE_CAPTURED_PIPELINE_DATA_INFO_KHR, NULL, pipe };
        pvkReleaseCapturedPipelineDataKHR(g_dev, &ri, NULL);
        return -1;
    }
    VkPipelineBinaryKHR bins[NVMTL_PSO_BIN_MAX_STAGES] = {0};
    bhi.pPipelineBinaries = bins;
    r = pvkCreatePipelineBinariesKHR(g_dev, &bci, NULL, &bhi);
    {
        VkReleaseCapturedPipelineDataInfoKHR ri = { VK_STRUCTURE_TYPE_RELEASE_CAPTURED_PIPELINE_DATA_INFO_KHR, NULL, pipe };
        pvkReleaseCapturedPipelineDataKHR(g_dev, &ri, NULL);
    }
    if (r != VK_SUCCESS) {
        for (uint32_t i = 0; i < bhi.pipelineBinaryCount; i++)
            if (bins[i]) pvkDestroyPipelineBinaryKHR(g_dev, bins[i], NULL);
        return -1;
    }
    VkPipelineBinaryKeyKHR keys[NVMTL_PSO_BIN_MAX_STAGES];
    size_t sizes[NVMTL_PSO_BIN_MAX_STAGES] = {0};
    size_t total = sizeof(nvmtl_pso_bin_hdr_t);
    int ok = 1;
    for (uint32_t i = 0; i < bhi.pipelineBinaryCount; i++) {
        memset(&keys[i], 0, sizeof keys[i]);
        keys[i].sType = VK_STRUCTURE_TYPE_PIPELINE_BINARY_KEY_KHR;
        VkPipelineBinaryDataInfoKHR di = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_DATA_INFO_KHR, NULL, bins[i] };
        if (pvkGetPipelineBinaryDataKHR(g_dev, &di, &keys[i], &sizes[i], NULL) != VK_SUCCESS || !sizes[i] ||
            keys[i].keySize == 0 || keys[i].keySize > VK_MAX_PIPELINE_BINARY_KEY_SIZE_KHR) {
            ok = 0; break;
        }
        total += sizeof(nvmtl_pso_bin_entry_hdr_t) + sizes[i];
    }
    uint8_t *buf = ok ? (uint8_t *)malloc(total) : NULL;
    if (!buf) {
        for (uint32_t i = 0; i < bhi.pipelineBinaryCount; i++)
            if (bins[i]) pvkDestroyPipelineBinaryKHR(g_dev, bins[i], NULL);
        return -1;
    }
    nvmtl_pso_bin_hdr_t hdr;
    nvmtl_pso_bin_describe(&hdr, p, kind, bhi.pipelineBinaryCount, stage_key);
    memcpy(buf, &hdr, sizeof hdr);
    size_t off = sizeof hdr;
    for (uint32_t i = 0; i < bhi.pipelineBinaryCount && ok; i++) {
        nvmtl_pso_bin_entry_hdr_t eh;
        memset(&eh, 0, sizeof eh);
        eh.key_size = keys[i].keySize;
        eh.data_size = (uint32_t)sizes[i];
        memcpy(eh.key, keys[i].key, keys[i].keySize);
        memcpy(buf + off, &eh, sizeof eh);
        off += sizeof eh;
        VkPipelineBinaryDataInfoKHR di = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_DATA_INFO_KHR, NULL, bins[i] };
        size_t got = sizes[i];
        if (pvkGetPipelineBinaryDataKHR(g_dev, &di, &keys[i], &got, buf + off) != VK_SUCCESS || got != sizes[i])
            ok = 0;
        off += sizes[i];
    }
    for (uint32_t i = 0; i < bhi.pipelineBinaryCount; i++)
        if (bins[i]) pvkDestroyPipelineBinaryKHR(g_dev, bins[i], NULL);
    if (!ok) { free(buf); return -1; }
    *out_blob = buf; *out_len = total;
    return 0;
}

static int nvmtl_vk_unpack_pso_binaries(const void *blob, size_t blob_len, uint32_t want_kind,
                                        nvmtl_pso_bin_hdr_t *out_hdr,
                                        VkPipelineBinaryKHR out_bins[NVMTL_PSO_BIN_MAX_STAGES],
                                        uint32_t *out_nbins)
{
    if (!g_pipeline_binary || !blob || blob_len < sizeof(nvmtl_pso_bin_hdr_t) || !out_hdr || !out_bins || !out_nbins)
        return -1;
    nvmtl_pso_bin_hdr_t hdr;
    memcpy(&hdr, blob, sizeof hdr);
    if (hdr.magic != NVMTL_PSO_BIN_MAGIC || hdr.version != nvmtl_pso_bin_version(want_kind, hdr.vin_pull) ||
        hdr.kind != want_kind || (hdr.nbins == 0) != (want_kind == 2u) || hdr.nbins > NVMTL_PSO_BIN_MAX_STAGES)
        return -1;
    for (unsigned stage = 0; stage < 2; ++stage) {
        uint32_t mask = 0;
        for (unsigned j = 0; j < NVMTL_NSAMP; ++j) {
            unsigned code = hdr.twin[stage][j];
            if (!code) continue;
            if (j == NVMTL_NSAMP - 1 || (code & 31) == j || code < 32 || code >= 128) return -1;
            mask |= 1u << j;
        }
        if (mask != hdr.twin_mask[stage]) return -1;
    }
    if ((hdr.has_heap & 1u) && (ensure_bindless_heap() || !!(hdr.has_heap & 32u) != nvmtl_vk_heap_extended() ||
        (hdr.has_heap & 192u) != (g_heap_sampler_binding ? 64u : 128u))) return -1;
    if ((hdr.has_heap & 10u) && (!(hdr.has_heap & 1u) || !g_heap_sampler_binding)) return -1;
    if ((hdr.has_heap & 32u) && !(hdr.has_tess & 4u)) return -1;
    if ((hdr.has_tess & 2u) && !nvmtl_heap_writer("a stored pipeline")) return -1;
    // A binary has no SPIR-V capability list. Recheck a texel-buffer array via normal compilation.
    if (((hdr.tbm[0][6] | hdr.tbm[1][6]) & 1) && !(g_mutable && g_texel_dynamic && g_texel_nonuniform))
        return -1;
    if (!g_mutable)
        for (unsigned i = 0; i < 2; i++)
            if (hdr.tbm[i][0] | hdr.tbm[i][1] | hdr.tbm[i][2] | hdr.tbm[i][3]) return -1;
    for (unsigned i = 0; i < 2; i++)
        if (hdr.stex_array[i] > hdr.stex_hi[i] || hdr.stex_hi[i] > NVMTL_NSTEX) return -1;
    if (want_kind == 2u) { *out_hdr = hdr; *out_nbins = 0; return 0; }
    const uint8_t *base = (const uint8_t *)blob;
    size_t off = sizeof hdr;
    VkPipelineBinaryKeyKHR keys[NVMTL_PSO_BIN_MAX_STAGES];
    VkPipelineBinaryDataKHR datas[NVMTL_PSO_BIN_MAX_STAGES];
    for (uint32_t i = 0; i < hdr.nbins; i++) {
        if (off + sizeof(nvmtl_pso_bin_entry_hdr_t) > blob_len) return -1;
        nvmtl_pso_bin_entry_hdr_t eh;
        memcpy(&eh, base + off, sizeof eh);
        off += sizeof eh;
        if (!eh.key_size || eh.key_size > VK_MAX_PIPELINE_BINARY_KEY_SIZE_KHR || !eh.data_size || off + eh.data_size > blob_len)
            return -1;
        memset(&keys[i], 0, sizeof keys[i]);
        keys[i].sType = VK_STRUCTURE_TYPE_PIPELINE_BINARY_KEY_KHR;
        keys[i].keySize = eh.key_size;
        memcpy(keys[i].key, eh.key, eh.key_size);
        datas[i] = (VkPipelineBinaryDataKHR){ eh.data_size, (void *)(base + off) };
        off += eh.data_size;
    }
    VkPipelineBinaryKeysAndDataKHR kd = { hdr.nbins, keys, datas };
    VkPipelineBinaryCreateInfoKHR bci = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_CREATE_INFO_KHR, NULL, &kd, VK_NULL_HANDLE, NULL };
    memset(out_bins, 0, sizeof(VkPipelineBinaryKHR) * NVMTL_PSO_BIN_MAX_STAGES);
    VkPipelineBinaryHandlesInfoKHR bhi = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_HANDLES_INFO_KHR, NULL, hdr.nbins, out_bins };
    if (pvkCreatePipelineBinariesKHR(g_dev, &bci, NULL, &bhi) != VK_SUCCESS || bhi.pipelineBinaryCount != hdr.nbins) {
        for (uint32_t i = 0; i < hdr.nbins; i++)
            if (out_bins[i]) pvkDestroyPipelineBinaryKHR(g_dev, out_bins[i], NULL);
        return -1;
    }
    *out_hdr = hdr;
    *out_nbins = hdr.nbins;
    return 0;
}
int nvmtl_vk_pipeline_create_blend(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const nvk_blend_state *blend, nvk_pipeline *out)
{ return nvmtl_vk_pipeline_create_vin(vs, vn, fs, fn, vkfmt, depthfmt, blend, NULL, out); }
int nvmtl_vk_pipeline_create_vin(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const nvk_blend_state *blend,
                                 const nvk_vertex_input *vin, nvk_pipeline *out)
{ return nvmtl_vk_pipeline_create_vin_ms(vs, vn, fs, fn, vkfmt, depthfmt, blend, vin, 1, out); }
#define NVMTL_TESS_NVB 8
#define NVMTL_TESS_PC_BYTES 96
_Static_assert(NVMTL_SAMPLE_POSITION_OFFSET >= NVMTL_TESS_PC_BYTES, "fragment and TESC push ranges must not overlap");

typedef struct { uint32_t *w; size_t n, cap; int bad; } nvtsb;
static void nvt_put(nvtsb *b, uint32_t v) {
    if (b->bad) return;
    if (b->n == b->cap) { size_t nc = b->cap ? b->cap * 2 : 256; uint32_t *nw = (uint32_t *)realloc(b->w, nc * 4);
        if (!nw) { b->bad = 1; return; } b->w = nw; b->cap = nc; }
    b->w[b->n++] = v;
}
static void nvt_ins(nvtsb *b, uint32_t op, const uint32_t *a, uint32_t na) { nvt_put(b, ((na + 1) << 16) | op); for (uint32_t i = 0; i < na; i++) nvt_put(b, a[i]); }
#define NVT(b, op, ...) do { const uint32_t a_[] = { __VA_ARGS__ }; nvt_ins((b), (op), a_, (uint32_t)(sizeof a_ / sizeof a_[0])); } while (0)
static void nvt_str(nvtsb *b, uint32_t op, const uint32_t *pre, uint32_t npre, const char *s, const uint32_t *post, uint32_t npost) {
    size_t sl = strlen(s), sw = sl / 4 + 1;
    nvt_put(b, (uint32_t)((1 + npre + sw + npost) << 16) | op);
    for (uint32_t i = 0; i < npre; i++) nvt_put(b, pre[i]);
    for (size_t i = 0; i < sw; i++) { uint32_t v = 0; for (int k = 0; k < 4; k++) { size_t j = i * 4 + k; if (j < sl) v |= (uint32_t)(uint8_t)s[j] << (8 * k); } nvt_put(b, v); }
    for (uint32_t i = 0; i < npost; i++) nvt_put(b, post[i]);
}

typedef struct {
    nvtsb caps, ep, deco, glob, fn;
    uint32_t id, glsl, cur;
    uint32_t t_void, t_fn, t_bool, t_u64, t_u8, t_vec[3][5];
    struct { uint32_t ty, lo, hi, id; } k[192]; int nk;
    struct { uint32_t sc, ty, id; } p[48]; int np;
    int err;
} nvtc;
static uint32_t nvt_id(nvtc *c) { return c->id++; }
static uint32_t nvt_ptr(nvtc *c, uint32_t sc, uint32_t ty) {
    for (int i = 0; i < c->np; i++) if (c->p[i].sc == sc && c->p[i].ty == ty) return c->p[i].id;
    if (c->np == 48) { c->err = 1; return 0; }
    uint32_t id = nvt_id(c); NVT(&c->glob, 32, id, sc, ty); c->p[c->np].sc = sc; c->p[c->np].ty = ty; c->p[c->np++].id = id; return id;
}
static uint32_t nvt_k2(nvtc *c, uint32_t ty, uint32_t lo, uint32_t hi, int wide) {
    for (int i = 0; i < c->nk; i++) if (c->k[i].ty == ty && c->k[i].lo == lo && c->k[i].hi == hi) return c->k[i].id;
    if (c->nk == 192) { c->err = 1; return 0; }
    uint32_t id = nvt_id(c);
    if (wide) NVT(&c->glob, 43, ty, id, lo, hi); else NVT(&c->glob, 43, ty, id, lo);
    c->k[c->nk].ty = ty; c->k[c->nk].lo = lo; c->k[c->nk].hi = hi; c->k[c->nk++].id = id; return id;
}
#define NVT_F 0
#define NVT_I 1
#define NVT_U 2
static uint32_t nvt_ku(nvtc *c, uint32_t v) { return nvt_k2(c, c->t_vec[NVT_U][1], v, 0, 0); }
static uint32_t nvt_ki(nvtc *c, int32_t v) { return nvt_k2(c, c->t_vec[NVT_I][1], (uint32_t)v, 0, 0); }
static uint32_t nvt_kf(nvtc *c, float f) { uint32_t v; memcpy(&v, &f, 4); return nvt_k2(c, c->t_vec[NVT_F][1], v, 0, 0); }
static uint32_t nvt_k64(nvtc *c, uint64_t v) { return nvt_k2(c, c->t_u64, (uint32_t)v, (uint32_t)(v >> 32), 1); }
static uint32_t nvt_op1(nvtc *c, uint32_t op, uint32_t ty, uint32_t a) { uint32_t r = nvt_id(c); NVT(&c->fn, op, ty, r, a); return r; }
static uint32_t nvt_op2(nvtc *c, uint32_t op, uint32_t ty, uint32_t a, uint32_t b) { uint32_t r = nvt_id(c); NVT(&c->fn, op, ty, r, a, b); return r; }
static uint32_t nvt_ext1(nvtc *c, uint32_t ty, uint32_t inst, uint32_t a) { uint32_t r = nvt_id(c); NVT(&c->fn, 12, ty, r, c->glsl, inst, a); return r; }
static uint32_t nvt_ext2(nvtc *c, uint32_t ty, uint32_t inst, uint32_t a, uint32_t b) { uint32_t r = nvt_id(c); NVT(&c->fn, 12, ty, r, c->glsl, inst, a, b); return r; }
static uint32_t nvt_sel(nvtc *c, uint32_t ty, uint32_t cond, uint32_t a, uint32_t b) { uint32_t r = nvt_id(c); NVT(&c->fn, 169, ty, r, cond, a, b); return r; }
static uint32_t nvt_ex(nvtc *c, uint32_t ty, uint32_t comp, uint32_t i) { uint32_t r = nvt_id(c); NVT(&c->fn, 81, ty, r, comp, i); return r; }
static uint32_t nvt_add64(nvtc *c, uint32_t a, uint32_t b) { return nvt_op2(c, 128, c->t_u64, a, b); }
static uint32_t nvt_widen(nvtc *c, uint32_t u32) { return nvt_op1(c, 113, c->t_u64, u32); }
static uint32_t nvt_load(nvtc *c, uint32_t addr, uint32_t ty, uint32_t align) {
    uint32_t pt = nvt_ptr(c, 5349, ty), p = nvt_op1(c, 120, pt, addr), v = nvt_id(c);
    NVT(&c->fn, 61, ty, v, p, 2, align);
    return v;
}
static uint32_t nvt_load32(nvtc *c, uint32_t addr) { return nvt_load(c, addr, c->t_vec[NVT_U][1], 4); }
static void nvt_types(nvtc *c, int wide) {
    if (!c->id) {
        c->id = 1;
        c->t_void = nvt_id(c); NVT(&c->glob, 19, c->t_void);
        c->t_fn = nvt_id(c); NVT(&c->glob, 33, c->t_fn, c->t_void);
    }
    if (!c->t_bool) { c->t_bool = nvt_id(c); NVT(&c->glob, 20, c->t_bool); }
    for (int k = 0; k < 3; k++) if (!c->t_vec[k][1]) {
        c->t_vec[k][1] = nvt_id(c);
        if (k == NVT_F) NVT(&c->glob, 22, c->t_vec[k][1], 32);
        else NVT(&c->glob, 21, c->t_vec[k][1], 32, k == NVT_I);
    }
    if (wide && !c->t_u64) { c->t_u64 = nvt_id(c); NVT(&c->glob, 21, c->t_u64, 64, 0); }
    for (int k = 0; k < 3; k++) for (uint32_t n = 2; n <= 4; n++) if (!c->t_vec[k][n]) {
        c->t_vec[k][n] = nvt_id(c); NVT(&c->glob, 23, c->t_vec[k][n], c->t_vec[k][1], n);
    }
}
static uint32_t *nvt_link(nvtc *c, size_t *outn) {
    nvtsb *s[5] = { &c->caps, &c->ep, &c->deco, &c->glob, &c->fn };
    size_t n = 5; for (int i = 0; i < 5; i++) { if (s[i]->bad) c->err = 1; n += s[i]->n; }
    uint32_t *w = c->err ? NULL : (uint32_t *)malloc(n * 4);
    if (w) {
        w[0] = 0x07230203; w[1] = 0x00010300; w[2] = 0; w[3] = c->id; w[4] = 0;
        size_t o = 5; for (int i = 0; i < 5; i++) { if (s[i]->n) memcpy(w + o, s[i]->w, s[i]->n * 4); o += s[i]->n; }
        *outn = n;
    }
    for (int i = 0; i < 5; i++) free(s[i]->w);
    return w;
}

#include "nvmtl_srgb.h"

typedef struct { uint32_t op, a, b; } nvt_def;
typedef struct { uint32_t var, loc, patch, kind, comps, arrlen; } nvt_in;
typedef struct { uint32_t model, domain, spacing_at, order_at, pid_deco_at, pid_var, pid_kind, maxloc; int has_loc; int nin; nvt_in in[40]; uint32_t builtin[3], builtin_ty[3]; } nvt_tese;
static int nvt_scan_inputs(const uint32_t *w, size_t n, nvt_tese *t, nvtc *c) {
    memset(t, 0, sizeof *t); t->model = ~0u;
    if (n < 5 || w[0] != 0x07230203) return -1;
    uint32_t bound = w[3]; if (!bound || bound > (1u << 22)) return -1;
    nvt_def *d = (nvt_def *)calloc(bound, sizeof *d); uint32_t *loc = (uint32_t *)calloc(bound, 4), *fl = (uint32_t *)calloc(bound, 4);
    if (!d || !loc || !fl) { free(d); free(loc); free(fl); return -1; }
    int rc = 0;
    for (size_t i = 5; i < n; ) {
        uint32_t wc = w[i] >> 16, op = w[i] & 0xffff;
        if (!wc || i + wc > n) { rc = -1; break; }
        const uint32_t *o = w + i + 1;
        #define NVT_ID_OK(x) ((x) < bound)
        if (op == 15 && wc >= 3) {
            if (c && t->model != ~0u) { rc = -1; break; }
            t->model = o[0];
        } else if (c && op == 20 && wc == 2) c->t_bool = o[0];
        else if (op == 16 && wc >= 3) {
            if (o[1] == 22 || o[1] == 24 || o[1] == 25) t->domain = o[1];
            else if (o[1] >= 1 && o[1] <= 3) t->spacing_at = (uint32_t)(i + 2);
            else if (o[1] == 4 || o[1] == 5) t->order_at = (uint32_t)(i + 2);
        } else if (op == 71 && wc >= 3 && NVT_ID_OK(o[0])) {
            if (o[1] == 30 && wc >= 4) loc[o[0]] = o[2] + 1;
            else if (o[1] == 15) fl[o[0]] |= 1;
            else if (o[1] == 11 && wc >= 4) { fl[o[0]] |= 2;
                if (o[2] == 42 || o[2] == 43 || o[2] == 4425) t->builtin[o[2] == 4425 ? 2 : o[2] - 42] = o[0];
                if (o[2] == 7) { t->pid_deco_at = (uint32_t)i; t->pid_var = o[0]; } }
        } else if ((op == 21 || op == 22 || op == 23 || op == 28 || op == 32) && wc >= 3 && NVT_ID_OK(o[0])) {
            d[o[0]].op = op; d[o[0]].a = o[1]; d[o[0]].b = wc >= 4 ? o[2] : 0;
            if (c && op == 22 && o[1] == 32) c->t_vec[NVT_F][1] = o[0];
            if (c && op == 21 && wc == 4) {
                if (o[1] == 32) c->t_vec[o[2] ? NVT_I : NVT_U][1] = o[0];
                if (o[1] == 64 && !o[2]) c->t_u64 = o[0];
                if (o[1] == 8 && !o[2]) c->t_u8 = o[0];
            }
            if (c && op == 23 && wc == 4 && o[2] >= 2 && o[2] <= 4)
                for (int k = 0; k < 3; k++) if (c->t_vec[k][1] == o[1]) c->t_vec[k][o[2]] = o[0];
        } else if (op == 43 && wc >= 4 && NVT_ID_OK(o[1])) { d[o[1]].op = 43; d[o[1]].a = o[0]; d[o[1]].b = o[2]; }
        else if (op == 59 && wc >= 4 && NVT_ID_OK(o[1]) && o[2] == 1) { d[o[1]].op = 59; d[o[1]].a = o[0]; }
        i += wc;
    }
    for (uint32_t id = 0; rc == 0 && id < bound; id++) {
        if (d[id].op != 59 || !loc[id] || (fl[id] & 2)) continue;
        uint32_t L = loc[id] - 1; if (!t->has_loc || L > t->maxloc) t->maxloc = L; t->has_loc = 1;
        if (t->nin == 40) { rc = -2; break; }
        nvt_in *e = &t->in[t->nin++]; e->var = id; e->loc = L; e->patch = fl[id] & 1;
        uint32_t ty = d[id].a < bound && d[d[id].a].op == 32 ? d[d[id].a].b : 0;
        if (ty < bound && d[ty].op == 28) {
            uint32_t len = d[ty].b; e->arrlen = len < bound && d[len].op == 43 ? d[len].b : 0; ty = d[ty].a;
        }
        e->comps = 1;
        if (ty < bound && d[ty].op == 23) { e->comps = d[ty].b; ty = d[ty].a; }
        if (ty < bound && d[ty].op == 22 && d[ty].a == 32) e->kind = NVT_F;
        else if (ty < bound && d[ty].op == 21 && d[ty].a == 32) e->kind = d[ty].b ? NVT_I : NVT_U;
        else e->kind = 99;
    }
    for (int i = 0; c && i < 3; i++) if (t->builtin[i]) {
        uint32_t pt = d[t->builtin[i]].a;
        t->builtin_ty[i] = pt < bound && d[pt].op == 32 ? d[pt].b : 0;
    }
    if (rc == 0 && t->pid_var) {
        uint32_t pt = t->pid_var < bound ? d[t->pid_var].a : 0, ty = pt < bound && d[pt].op == 32 ? d[pt].b : 0;
        t->pid_kind = ty < bound && d[ty].op == 21 && d[ty].a == 32 ? (d[ty].b ? NVT_I : NVT_U) : 99;
    }
    #undef NVT_ID_OK
    free(d); free(loc); free(fl);
    return rc;
}
int nvmtl_spirv_tess_info(const void *spv, size_t bytes, uint32_t *patchType, uint32_t *cps) {
    nvt_tese t; if (!spv || nvt_scan_inputs((const uint32_t *)spv, bytes / 4, &t, NULL) || t.model != 2) return 0;
    *patchType = t.domain == 22 ? 1 : t.domain == 24 ? 2 : 0; *cps = 0;
    for (int i = 0; i < t.nin; i++) if (!t.in[i].patch && t.in[i].arrlen) { *cps = t.in[i].arrlen; break; }
    return *patchType != 0;
}

static uint32_t *nvmtl_tess_patch_tese(const uint32_t *w, size_t n, uint32_t spacing, uint32_t order, size_t *outn, uint32_t *pidloc, const char **why) {
    nvt_tese t; *pidloc = ~0u;
    if (nvt_scan_inputs(w, n, &t, NULL)) { *why = "the post-tessellation module does not parse"; return NULL; }
    if (t.model != 2) { *why = "the vertex function is not a post-tessellation (TessellationEvaluation) module"; return NULL; }
    if (!t.spacing_at || !t.order_at) { *why = "the post-tessellation module declares no spacing or vertex order to set"; return NULL; }
    uint32_t *o = (uint32_t *)malloc((n + 3) * 4); if (!o) { *why = "out of memory"; return NULL; }
    size_t at = t.pid_deco_at;
    if (!at) { memcpy(o, w, n * 4); *outn = n; }
    else {
        memcpy(o, w, (at + 4) * 4);
        *pidloc = t.has_loc ? t.maxloc + 1 : 0;
        o[at + 2] = 30; o[at + 3] = *pidloc;
        o[at + 4] = (3u << 16) | 71; o[at + 5] = t.pid_var; o[at + 6] = 15;
        memcpy(o + at + 7, w + at + 4, (n - at - 4) * 4); *outn = n + 3;
    }
    size_t sh = at && t.spacing_at > at ? 3 : 0, oh = at && t.order_at > at ? 3 : 0;
    o[t.spacing_at + sh] = spacing; o[t.order_at + oh] = order;
    return o;
}

typedef struct { uint8_t fmt, kind, bits, comps, bgra; } nvt_fmt;
static const nvt_fmt k_nvt_fmt[] = {
    { 1, 4, 8, 2, 0 }, { 2, 4, 8, 3, 0 }, { 3, 4, 8, 4, 0 }, { 4, 5, 8, 2, 0 }, { 5, 5, 8, 3, 0 }, { 6, 5, 8, 4, 0 },
    { 7, 2, 8, 2, 0 }, { 8, 2, 8, 3, 0 }, { 9, 2, 8, 4, 0 }, { 10, 3, 8, 2, 0 }, { 11, 3, 8, 3, 0 }, { 12, 3, 8, 4, 0 },
    { 13, 4, 16, 2, 0 }, { 14, 4, 16, 3, 0 }, { 15, 4, 16, 4, 0 }, { 16, 5, 16, 2, 0 }, { 17, 5, 16, 3, 0 }, { 18, 5, 16, 4, 0 },
    { 19, 2, 16, 2, 0 }, { 20, 2, 16, 3, 0 }, { 21, 2, 16, 4, 0 }, { 22, 3, 16, 2, 0 }, { 23, 3, 16, 3, 0 }, { 24, 3, 16, 4, 0 },
    { 25, 1, 16, 2, 0 }, { 26, 1, 16, 3, 0 }, { 27, 1, 16, 4, 0 }, { 28, 0, 32, 1, 0 }, { 29, 0, 32, 2, 0 }, { 30, 0, 32, 3, 0 },
    { 31, 0, 32, 4, 0 }, { 32, 5, 32, 1, 0 }, { 33, 5, 32, 2, 0 }, { 34, 5, 32, 3, 0 }, { 35, 5, 32, 4, 0 }, { 36, 4, 32, 1, 0 },
    { 37, 4, 32, 2, 0 }, { 38, 4, 32, 3, 0 }, { 39, 4, 32, 4, 0 }, { 40, 3, 10, 4, 0 }, { 41, 2, 10, 4, 0 }, { 42, 2, 8, 4, 1 }, { 45, 4, 8, 1, 0 }, { 46, 5, 8, 1, 0 },
    { 47, 2, 8, 1, 0 }, { 48, 3, 8, 1, 0 }, { 49, 4, 16, 1, 0 }, { 50, 5, 16, 1, 0 }, { 51, 2, 16, 1, 0 }, { 52, 3, 16, 1, 0 },
    { 53, 1, 16, 1, 0 }, { 54, 6, 11, 3, 0 }, { 55, 7, 9, 3, 0 },
};
static const nvt_fmt *nvt_fmt_of(uint32_t f) { for (size_t i = 0; i < sizeof k_nvt_fmt / sizeof k_nvt_fmt[0]; i++) if (k_nvt_fmt[i].fmt == f) return &k_nvt_fmt[i]; return NULL; }
static int nvt_fmt_class(const nvt_fmt *f) { return f->kind == 4 ? NVT_U : f->kind == 5 ? NVT_I : NVT_F; }

static uint32_t nvt_bytes(const nvt_fmt *f) {
    return f->bits == 10 || f->kind >= 6 ? 4 : f->comps * f->bits / 8;
}

static uint32_t nvt_pull(nvtc *c, const nvt_fmt *f, uint32_t addr, uint32_t bit0, uint32_t kind, uint32_t m, int exact) {
    uint32_t wd[5] = {0}, comp[4] = {0}, bytes = bit0 / 8 + nvt_bytes(f);
    uint32_t F = c->t_vec[NVT_F][1], U = c->t_vec[NVT_U][1], I = c->t_vec[NVT_I][1];
    for (uint32_t i = 0; i < bytes; i += 4) {
        uint32_t a = i ? nvt_add64(c, addr, nvt_k64(c, i)) : addr;
        if (!exact) wd[i/4] = nvt_load32(c, a);
        else {
            // Physical loads must be scalar-aligned even when the binding or stride is odd.
            for (uint32_t j = 0; j < 4 && i + j < bytes; j++) {
                uint32_t v = nvt_load(c, j ? nvt_add64(c, a, nvt_k64(c, j)) : a, c->t_u8, 1);
                v = nvt_op1(c, 113, U, v);
                wd[i/4] = j ? nvt_op2(c, 197, U, wd[i/4], nvt_op2(c, 196, U, v, nvt_ku(c, j * 8))) : v;
            }
        }
    }
    for (uint32_t k = 0; k < f->comps; k++) {
        uint32_t at = bit0 + k * f->bits, word = wd[at / 32], off = at % 32, bits = f->bits == 10 && k == 3 ? 2 : f->bits;   // 10_10_10_2
        float scale = f->kind == 2 ? (float)((1u << bits) - 1) : f->kind == 3 ? (float)((1u << (bits - 1)) - 1) : 1.0f;
        switch (f->kind) {
        case 0: comp[k] = nvt_op1(c, 124, F, word); break;
        case 1: comp[k] = nvt_ex(c, F, nvt_ext1(c, c->t_vec[NVT_F][2], 62, word), off / 16); break;
        case 2: comp[k] = nvt_op2(c, 133, F, nvt_op1(c, 112, F, bits == 32 ? word :
                    ({ uint32_t r = nvt_id(c); NVT(&c->fn, 203, U, r, word, nvt_ku(c, off), nvt_ku(c, bits)); r; })), nvt_kf(c, 1.0f / scale)); break;
        case 3: { uint32_t s = nvt_id(c); NVT(&c->fn, 202, I, s, nvt_op1(c, 124, I, word), nvt_ku(c, off), nvt_ku(c, bits));
                  comp[k] = nvt_ext2(c, F, 40, nvt_op2(c, 133, F, nvt_op1(c, 111, F, s), nvt_kf(c, 1.0f / scale)), nvt_kf(c, -1.0f)); break; }
        case 6: { // RG11B10 has the half exponent and no sign.
            if (k == 2) bits = 10;
            uint32_t u = nvt_id(c); NVT(&c->fn, 203, U, u, word, nvt_ku(c, off), nvt_ku(c, bits));
            u = nvt_op2(c, 196, U, u, nvt_ku(c, 15 - bits));
            comp[k] = nvt_ex(c, F, nvt_ext1(c, c->t_vec[NVT_F][2], 62, u), 0); break; }
        case 7: { // RGB9E5 scales each mantissa by 2^(exponent - 24).
            uint32_t u = nvt_id(c); NVT(&c->fn, 203, U, u, word, nvt_ku(c, off), nvt_ku(c, 9));
            uint32_t exp = nvt_op2(c, 194, U, word, nvt_ku(c, 27));
            uint32_t factor = nvt_op2(c, 196, U, nvt_op2(c, 128, U, exp, nvt_ku(c, 127 - 24)), nvt_ku(c, 23));
            comp[k] = nvt_op2(c, 133, F, nvt_op1(c, 112, F, u), nvt_op1(c, 124, F, factor)); break; }
        case 4: if (bits == 32) comp[k] = word; else { comp[k] = nvt_id(c); NVT(&c->fn, 203, U, comp[k], word, nvt_ku(c, off), nvt_ku(c, bits)); } break;
        default: { uint32_t iw = nvt_op1(c, 124, I, word); if (bits == 32) comp[k] = iw;
                   else { comp[k] = nvt_id(c); NVT(&c->fn, 202, I, comp[k], iw, nvt_ku(c, off), nvt_ku(c, bits)); } break; }
        }
    }
    if (f->bgra) { uint32_t s = comp[0]; comp[0] = comp[2]; comp[2] = s; }
    uint32_t have = (uint32_t)nvt_fmt_class(f), v[4];
    for (uint32_t j = 0; j < m; j++) {
        if (j < f->comps) v[j] = have == kind ? comp[j] : nvt_op1(c, kind == NVT_F ? (have == NVT_I ? 111 : 112) : 124, c->t_vec[kind][1], comp[j]);
        else v[j] = kind == NVT_F ? nvt_kf(c, j == 3 ? 1.0f : 0.0f) : kind == NVT_I ? nvt_ki(c, j == 3) : nvt_ku(c, j == 3);
    }
    if (m == 1) return v[0];
    uint32_t r = nvt_id(c);
    if (m == 2) NVT(&c->fn, 80, c->t_vec[kind][2], r, v[0], v[1]);
    else if (m == 3) NVT(&c->fn, 80, c->t_vec[kind][3], r, v[0], v[1], v[2]);
    else NVT(&c->fn, 80, c->t_vec[kind][4], r, v[0], v[1], v[2], v[3]);
    return r;
}
static uint32_t nvt_vertex_index(nvtc *c, uint32_t step, uint32_t rate, const uint32_t ids[3]) {
    if (!step) return nvt_ku(c, 0);
    if (step == 1) return ids[0];
    if (rate <= 1) return ids[1];   // Metal calls 0 an error; it steps once per instance here too
    uint32_t u = c->t_vec[NVT_U][1], relative = nvt_op2(c, 130, u, ids[1], ids[2]);
    return nvt_op2(c, 128, u, ids[2], nvt_op2(c, 134, u, relative, nvt_ku(c, rate)));
}

static void nvt_vertex_fetch(nvtc *c, const nvt_in *e, const nvt_fmt *f, uint32_t record, uint32_t index, uint32_t offset) {
    uint32_t u = c->t_vec[NVT_U][1], lo = nvt_ex(c, u, record, 0), hi = nvt_ex(c, u, record, 1);
    uint32_t base = nvt_add64(c, nvt_widen(c, lo), nvt_op2(c, 196, c->t_u64, nvt_widen(c, hi), nvt_ku(c, 32)));
    uint32_t stride = nvt_widen(c, nvt_ex(c, u, record, 3));
    uint32_t start = nvt_add64(c, nvt_op2(c, 132, c->t_u64, nvt_widen(c, index), stride), nvt_k64(c, offset));
    // Two uint32 factors plus a uint32 offset and at most 16 bytes fit in uint64.
    uint32_t end = nvt_add64(c, start, nvt_k64(c, nvt_bytes(f)));
    uint32_t fits = nvt_op2(c, 178, c->t_bool, end, nvt_widen(c, nvt_ex(c, u, record, 2)));
    uint32_t read = nvt_id(c), merge = nvt_id(c);
    NVT(&c->fn, 247, merge, 0); NVT(&c->fn, 250, fits, read, merge);
    NVT(&c->fn, 248, read);
    uint32_t val = nvt_pull(c, f, nvt_add64(c, base, start), 0, e->kind, e->comps, 1);
    NVT(&c->fn, 62, e->var, val);
    NVT(&c->fn, 249, merge); NVT(&c->fn, 248, merge);
}

static uint32_t *nvt_vertex_shader(const uint32_t *w, size_t n, const nvk_vertex_input *vin, const nvk_pipeline *p,
                                   const VkVertexInputAttributeDescription *via, uint32_t nvia, size_t *outn) {
    nvtc c = {0}; nvt_tese t;
    if (nvt_scan_inputs(w, n, &t, &c) || t.model != 0 || w[1] < 0x10400 || !g_storage8) return NULL;
    c.id = w[3];
    uint32_t need = 0, extra[32 + 3], nextra = 0, ids[3] = {0}, records[32] = {0};
    const nvt_in *inputs[32] = {0};
    for (int i = 0; i < t.nin; i++) {
        const nvt_in *e = &t.in[i];
        if (e->loc >= 32 || inputs[e->loc]) return NULL;
        inputs[e->loc] = e;
    }
    for (uint32_t i = 0; i < nvia; i++) {
        uint32_t b = via[i].binding;
        if (!(p->vin_pull & (1u << b))) continue;
        if (vin->layout[b].step == 1) need |= 1;
        if (vin->layout[b].step == 2) need |= vin->layout[b].rate > 1 ? 6 : 2;
    }
    nvt_types(&c, 1);
    uint32_t u = c.t_vec[NVT_U][1];
    NVT(&c.caps, 17, 11); NVT(&c.caps, 17, 5347); NVT(&c.caps, 17, 4448);
    if (!c.t_u8) { c.t_u8 = nvt_id(&c); NVT(&c.glob, 21, c.t_u8, 8, 0); }
    if ((need & 4) && !g_draw_parameters) goto refuse;
    if (need & 4) NVT(&c.caps, 17, 4427);
    for (int i = 0; i < 3; i++) if (need & (1u << i)) {
        uint32_t v = t.builtin[i], ty = t.builtin_ty[i];
        if (!v) {
            v = extra[nextra++] = nvt_id(&c); ty = u;
            NVT(&c.glob, 59, nvt_ptr(&c, 1, ty), v, 1);
            NVT(&c.deco, 71, v, 11, i == 2 ? 4425 : 42 + i);
        }
        if (ty != u && ty != c.t_vec[NVT_I][1]) goto refuse;
        ids[i] = nvt_op1(&c, 61, ty, v);
        if (ty != u) ids[i] = nvt_op1(&c, 124, u, ids[i]);
    }
    for (uint32_t i = 0; i < nvia; i++) {
        uint32_t b = via[i].binding;
        if (!(p->vin_pull & (1u << b))) continue;
        uint32_t v = extra[nextra++] = nvt_id(&c), ty = c.t_vec[NVT_U][4];
        NVT(&c.glob, 59, nvt_ptr(&c, 1, ty), v, 1);
        NVT(&c.deco, 71, v, 30, via[i].location);
        records[b] = nvt_op1(&c, 61, ty, v);
    }
    c.glsl = nvt_id(&c);
    for (uint32_t k = 0; k < vin->nattr; k++) {
        uint32_t loc = vin->attr[k].location, b = vin->attr[k].buffer;
        if (!records[b] || !p->vin_kinds[loc]) continue;
        const nvt_in *e = inputs[loc];
        const nvt_fmt *f = nvt_fmt_of(vin->attr[k].mtlfmt);
        if (!e || !f || e->kind > NVT_U || !e->comps || e->comps > 4 || e->arrlen) goto refuse;
        uint32_t ty = c.t_vec[e->kind][e->comps], zero = nvt_id(&c);
        NVT(&c.glob, 46, ty, zero);
        NVT(&c.glob, 59, nvt_ptr(&c, 6, ty), e->var, 6, zero);
        uint32_t idx = nvt_vertex_index(&c, vin->layout[b].step, vin->layout[b].rate, ids);
        nvt_vertex_fetch(&c, e, f, records[b], idx, vin->attr[k].offset);
    }

    // Keep the entry label on the original body so successor phis still name their predecessor.
    nvtsb body = c.fn; c.fn = (nvtsb){0};
    uint32_t entry = 0, fn = 0, label = 0;
    nvtsb *dst = &c.ep;
    int extensions = 0, inserted = 0;
    for (size_t i = 5; i < n; i += w[i] >> 16) {
        uint32_t wc = w[i] >> 16, op = w[i] & 65535;
        const uint32_t *a = w + i + 1;
        if (!extensions && op != 17) {
            if (w[1] < 0x10500) {
                nvt_str(dst, 10, NULL, 0, "SPV_KHR_physical_storage_buffer", NULL, 0);
                nvt_str(dst, 10, NULL, 0, "SPV_KHR_8bit_storage", NULL, 0);
            }
            extensions = 1;
        }
        if (op == 14 && wc == 3) {
            nvt_str(dst, 11, &c.glsl, 1, "GLSL.std.450", NULL, 0);
            NVT(dst, 14, 5348, a[1]); continue;
        }
        if (op == 15 && wc >= 4) {
            entry = a[1]; nvt_put(dst, w[i] + (nextra << 16));
            for (uint32_t j = 1; j < wc; j++) nvt_put(dst, w[i+j]);
            for (uint32_t j = 0; j < nextra; j++) nvt_put(dst, extra[j]);
            continue;
        }
        if (op == 71 || op == 72 || (op >= 19 && op <= 39)) dst = &c.deco;
        if (op == 54 && wc >= 5) { dst = &c.fn; fn = a[1]; }
        if (op == 248 && entry && fn == entry && wc == 2) {
            label = a[0]; entry = 0; NVT(dst, 248, nvt_id(&c)); continue;
        }
        if (label && op != 59 && op != 8 && op != 317) {
            for (size_t j = 0; j < body.n; j++) nvt_put(dst, body.w[j]);
            NVT(dst, 249, label); NVT(dst, 248, label); label = 0; inserted = 1;
        }
        if ((op == 71 && wc >= 3) || (op == 59 && wc >= 4 && a[2] == 1) || ((op == 65 || op == 66) && wc >= 5)) {
            uint32_t var = op == 71 ? a[0] : op == 59 ? a[1] : a[2];
            int replaced = 0;
            for (uint32_t k = 0; k < vin->nattr; k++) {
                const nvt_in *e = inputs[vin->attr[k].location];
                if (!e || e->var != var || !records[vin->attr[k].buffer] || !p->vin_kinds[vin->attr[k].location]) continue;
                if (op == 65 || op == 66) {
                    nvt_put(dst, w[i]); nvt_put(dst, nvt_ptr(&c, 6, c.t_vec[e->kind][1]));
                    for (uint32_t j = 2; j < wc; j++) nvt_put(dst, w[i+j]);
                }
                replaced = 1; break;
            }
            if (replaced) continue;
        }
        nvt_ins(dst, op, a, wc - 1);
    }
    if (body.bad || !inserted) c.err = 1;
    free(body.w);
    uint32_t *out = nvt_link(&c, outn);
    if (out) out[1] = w[1];
    return out;
refuse:
    free(c.caps.w); free(c.ep.w); free(c.deco.w); free(c.glob.w); free(c.fn.w);
    return NULL;
}

static uint32_t nvt_load_if(nvtc *c, uint32_t cond, uint32_t addr, uint32_t other) {
    uint32_t lt = nvt_id(c), lm = nvt_id(c), from = c->cur;
    NVT(&c->fn, 247, lm, 0); NVT(&c->fn, 250, cond, lt, lm);
    NVT(&c->fn, 248, lt); c->cur = lt; uint32_t v = nvt_load32(c, addr); NVT(&c->fn, 249, lm);
    NVT(&c->fn, 248, lm); uint32_t r = nvt_id(c); NVT(&c->fn, 245, c->t_vec[NVT_U][1], r, v, lt, other, from); c->cur = lm;
    return r;
}

#ifndef NVMTL_TESS_DESC_DEFINED
#define NVMTL_TESS_DESC_DEFINED
typedef struct { uint32_t patch_type, n, partition, winding, stepfn, scale_en, cpidx; float maxf; int32_t inst_loc, base_loc; } nvk_tess_desc;
#endif

static uint32_t *nvmtl_tess_make_vs(int base, size_t *n) {
    nvtc c; memset(&c, 0, sizeof c); nvt_types(&c, 0);
    NVT(&c.caps, 17, 1); if (base) NVT(&c.caps, 17, 4427);
    NVT(&c.caps, 14, 0, 1);
    uint32_t I = c.t_vec[NVT_I][1], U = c.t_vec[NVT_U][1], UN = c.t_vec[NVT_U][base ? 3 : 2];
    uint32_t pin = nvt_ptr(&c, 1, I), pout = nvt_ptr(&c, 3, UN);
    uint32_t vi = nvt_id(&c), ii = nvt_id(&c), out = nvt_id(&c), main_ = nvt_id(&c);
    NVT(&c.glob, 59, pin, vi, 1); NVT(&c.glob, 59, pin, ii, 1); NVT(&c.glob, 59, pout, out, 3);
    NVT(&c.deco, 71, vi, 11, 42); NVT(&c.deco, 71, ii, 11, 43); NVT(&c.deco, 71, out, 30, 0);
    uint32_t bi = base ? nvt_id(&c) : 0;
    if (base) { NVT(&c.glob, 59, pin, bi, 1); NVT(&c.deco, 71, bi, 11, 4425); }
    { const uint32_t pre[2] = { 0, main_ }, post[4] = { vi, ii, out, bi }; nvt_str(&c.ep, 15, pre, 2, "main", post, base ? 4 : 3); }
    NVT(&c.fn, 54, c.t_void, main_, 0, c.t_fn); NVT(&c.fn, 248, nvt_id(&c));
    uint32_t a = nvt_id(&c), b = nvt_id(&c); NVT(&c.fn, 61, I, a, vi); NVT(&c.fn, 61, I, b, ii);
    uint32_t v = nvt_id(&c); a = nvt_op1(&c, 124, U, a); b = nvt_op1(&c, 124, U, b);
    if (base) { uint32_t d = nvt_id(&c); NVT(&c.fn, 61, I, d, bi); d = nvt_op1(&c, 124, U, d); NVT(&c.fn, 80, UN, v, a, b, d); }
    else NVT(&c.fn, 80, UN, v, a, b);
    NVT(&c.fn, 62, out, v); NVT(&c.fn, 253); NVT(&c.fn, 56);
    return nvt_link(&c, n);
}

static uint32_t *nvmtl_tess_make_tcs(const nvt_tese *t, const nvk_tess_desc *td, const nvk_vertex_input *vin, uint32_t pidloc,
                                     uint32_t *vbmap, uint32_t *nvb, size_t *n, char *why, size_t wl) {
    nvtc c; memset(&c, 0, sizeof c); nvt_types(&c, 1);
    uint32_t F = c.t_vec[NVT_F][1], U = c.t_vec[NVT_U][1], I = c.t_vec[NVT_I][1], U64 = c.t_u64, quad = td->patch_type == 2;
    *nvb = 0;
    struct { const nvt_in *in; const nvt_fmt *f; uint32_t off, slot, stride, step; int sys; } pl[40]; int npl = 0;
    int inst_found = 0;
    for (int i = 0; i < t->nin; i++) {
        const nvt_in *e = &t->in[i];
        if (e->loc == pidloc && e->patch) continue;
        if (e->kind == 99) { snprintf(why, wl, "TESE input Location %u is not a 32-bit scalar/vector", e->loc); goto refuse; }
        if (!e->patch && e->arrlen != td->n) { snprintf(why, wl, "TESE control-point input Location %u has %u elements, the patch has %u", e->loc, e->arrlen, td->n); goto refuse; }
        int a = -1; for (uint32_t k = 0; vin && k < vin->nattr; k++) if (vin->attr[k].location == e->loc) a = (int)k;
        if (e->patch && td->base_loc >= 0 && (uint32_t)td->base_loc == e->loc) {
            if (e->comps != 1 || e->kind == NVT_F) { snprintf(why, wl, "base_instance Location %u is not an integer scalar", e->loc); goto refuse; }
            pl[npl].in = e; pl[npl++].sys = 2; continue; }
        int is_inst = e->patch && ((td->inst_loc >= 0 && (uint32_t)td->inst_loc == e->loc) ||
                                   (td->inst_loc < 0 && a < 0 && !inst_found && e->comps == 1 && e->kind != NVT_F));
        if (is_inst) { if (e->comps != 1 || e->kind == NVT_F) { snprintf(why, wl, "instance_id Location %u is not an integer scalar", e->loc); goto refuse; }
            pl[npl].in = e; pl[npl++].sys = 1; inst_found = 1; continue; }
        if (a < 0) { snprintf(why, wl, "TESE reads Location %u and the vertex descriptor has no attribute %u", e->loc, e->loc); goto refuse; }
        const nvt_fmt *f = nvt_fmt_of(vin->attr[a].mtlfmt);
        if (!f) { snprintf(why, wl, "attribute %u: MTLVertexFormat %u is not carried for tessellation", e->loc, vin->attr[a].mtlfmt); goto refuse; }
        if ((nvt_fmt_class(f) == NVT_F) != (e->kind == NVT_F)) { snprintf(why, wl, "attribute %u: format %u and the shader's type disagree on float vs integer", e->loc, vin->attr[a].mtlfmt); goto refuse; }
        uint32_t b = vin->attr[a].buffer, step = vin->layout[b].step, rate = vin->layout[b].rate;
        if (step == 1) { snprintf(why, wl, "attribute %u: buffer %u steps PER VERTEX, which a post-tessellation function cannot fetch", e->loc, b); goto refuse; }
        if (step == 2 && rate != 1) { snprintf(why, wl, "attribute %u: per-instance step rate %u is not carried for tessellation", e->loc, rate); goto refuse; }
        if (step && vin->layout[b].stride == NVMTL_STRIDE_DYNAMIC) { snprintf(why, wl, "attribute %u: buffer %u has a dynamic stride "
            "(MTLBufferLayoutStrideDynamic), which the tessellation pull does not carry", e->loc, b); goto refuse; }
        uint32_t al = f->bits == 8 ? 1 : f->bits == 16 ? 2 : 4;
        if (vin->attr[a].offset & (al - 1) || (step && vin->layout[b].stride & 3)) { snprintf(why, wl, "attribute %u: offset %u is not a multiple of %u or stride %u not of 4", e->loc, vin->attr[a].offset, al, vin->layout[b].stride); goto refuse; }
        uint32_t s = 0; while (s < *nvb && vbmap[s] != b) s++;
        if (s == *nvb) { if (*nvb == NVMTL_TESS_NVB) { snprintf(why, wl, "more than %d vertex buffers feed one tessellation pipeline", NVMTL_TESS_NVB); goto refuse; } vbmap[(*nvb)++] = b; }
        pl[npl].in = e; pl[npl].f = f; pl[npl].off = vin->attr[a].offset; pl[npl].slot = s; pl[npl].stride = step ? vin->layout[b].stride : 0;
        pl[npl].step = step; pl[npl++].sys = 0;
    }

    NVT(&c.caps, 17, 1); NVT(&c.caps, 17, 3); NVT(&c.caps, 17, 11); NVT(&c.caps, 17, 5347);
    { const uint32_t none[1] = { 0 }; nvt_str(&c.caps, 10, none, 0, "SPV_KHR_physical_storage_buffer", none, 0);
      c.glsl = nvt_id(&c); const uint32_t pre[1] = { c.glsl }; nvt_str(&c.caps, 11, pre, 1, "GLSL.std.450", none, 0); }
    NVT(&c.caps, 14, 5348, 1);
    uint32_t arr8 = nvt_id(&c); NVT(&c.glob, 28, arr8, U64, nvt_ku(&c, NVMTL_TESS_NVB)); NVT(&c.deco, 71, arr8, 6, 8);
    uint32_t pcs = nvt_id(&c); NVT(&c.glob, 30, pcs, U64, U64, U64, U, F, arr8);
    NVT(&c.deco, 71, pcs, 2);
    { const uint32_t offs[6] = { 0, 8, 16, 24, 28, 32 }; for (uint32_t m = 0; m < 6; m++) NVT(&c.deco, 72, pcs, m, 35, offs[m]); }
    uint32_t pc = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 9, pcs), pc, 9);
    uint32_t ids_t = c.t_vec[NVT_U][td->base_loc >= 0 ? 3 : 2], inids_t = nvt_id(&c); NVT(&c.glob, 28, inids_t, ids_t, nvt_ku(&c, 32));
    uint32_t inids = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 1, inids_t), inids, 1); NVT(&c.deco, 71, inids, 30, 0);
    uint32_t invid = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 1, I), invid, 1); NVT(&c.deco, 71, invid, 11, 8);
    uint32_t f4 = nvt_id(&c); NVT(&c.glob, 28, f4, F, nvt_ku(&c, 4)); uint32_t f2 = nvt_id(&c); NVT(&c.glob, 28, f2, F, nvt_ku(&c, 2));
    uint32_t outer = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 3, f4), outer, 3); NVT(&c.deco, 71, outer, 11, 11); NVT(&c.deco, 71, outer, 15);
    uint32_t inner = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 3, f2), inner, 3); NVT(&c.deco, 71, inner, 11, 12); NVT(&c.deco, 71, inner, 15);
    uint32_t iface[48]; uint32_t nif = 0; iface[nif++] = inids; iface[nif++] = invid; iface[nif++] = outer; iface[nif++] = inner;
    uint32_t outv[40], pidout = 0;
    for (int i = 0; i < npl; i++) {
        const nvt_in *e = pl[i].in; uint32_t ty = c.t_vec[e->kind][e->comps];
        if (!e->patch) { uint32_t at = nvt_id(&c); NVT(&c.glob, 28, at, ty, nvt_ku(&c, td->n)); ty = at; }
        outv[i] = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 3, ty), outv[i], 3); NVT(&c.deco, 71, outv[i], 30, e->loc);
        if (e->patch) NVT(&c.deco, 71, outv[i], 15);
        iface[nif++] = outv[i];
    }
    if (pidloc != ~0u && t->pid_kind == 99) { snprintf(why, wl, "the post-tessellation patch_id is not a 32-bit integer"); goto refuse; }
    if (pidloc != ~0u) { pidout = nvt_id(&c); NVT(&c.glob, 59, nvt_ptr(&c, 3, c.t_vec[t->pid_kind][1]), pidout, 3); NVT(&c.deco, 71, pidout, 30, pidloc); NVT(&c.deco, 71, pidout, 15); iface[nif++] = pidout; }
    uint32_t main_ = nvt_id(&c);
    { const uint32_t pre[2] = { 1, main_ }; nvt_str(&c.ep, 15, pre, 2, "main", iface, nif); }
    NVT(&c.ep, 16, main_, 26, td->n ? td->n : 1);

    NVT(&c.fn, 54, c.t_void, main_, 0, c.t_fn); c.cur = nvt_id(&c); NVT(&c.fn, 248, c.cur);
    uint32_t pu64 = nvt_ptr(&c, 9, U64), pu32 = nvt_ptr(&c, 9, U), pf32 = nvt_ptr(&c, 9, F);
    #define NVT_PC(ptrty, ty, ...) ({ uint32_t p_ = nvt_id(&c), v_ = nvt_id(&c); NVT(&c.fn, 65, ptrty, p_, pc, __VA_ARGS__); NVT(&c.fn, 61, ty, v_, p_); v_; })
    uint32_t fac = NVT_PC(pu64, U64, nvt_ku(&c, 0)), cpx = NVT_PC(pu64, U64, nvt_ku(&c, 1)), pix = NVT_PC(pu64, U64, nvt_ku(&c, 2));
    uint32_t istr = NVT_PC(pu32, U, nvt_ku(&c, 3)), scl = NVT_PC(pf32, F, nvt_ku(&c, 4));
    uint32_t ids = ({ uint32_t p_ = nvt_id(&c), v_ = nvt_id(&c); NVT(&c.fn, 65, nvt_ptr(&c, 1, ids_t), p_, inids, nvt_ku(&c, 0)); NVT(&c.fn, 61, ids_t, v_, p_); v_; });
    uint32_t pos = nvt_ex(&c, U, ids, 0), iid = nvt_ex(&c, U, ids, 1);
    uint32_t inv = ({ uint32_t v_ = nvt_id(&c); NVT(&c.fn, 61, I, v_, invid); nvt_op1(&c, 124, U, v_); });
    uint32_t z64 = nvt_k64(&c, 0);
    uint32_t pid = nvt_load_if(&c, nvt_op2(&c, 171, c.t_bool, pix, z64),
                               nvt_add64(&c, pix, nvt_op2(&c, 132, U64, nvt_widen(&c, pos), nvt_k64(&c, 4))), pos);
    uint32_t cpv = nvt_op2(&c, 128, U, nvt_op2(&c, 132, U, pid, nvt_ku(&c, td->n)), inv);
    if (td->cpidx) {
        uint32_t w4 = td->cpidx == 1 ? 2 : 4, byte = nvt_op2(&c, 132, U64, nvt_widen(&c, cpv), nvt_k64(&c, w4));
        uint32_t ea = nvt_add64(&c, cpx, byte), wa = nvt_op2(&c, 199, U64, ea, nvt_k64(&c, ~3ull));
        uint32_t word = nvt_load_if(&c, nvt_op2(&c, 171, c.t_bool, cpx, z64), wa, cpv);
        if (td->cpidx == 1) {
            uint32_t sh = nvt_op2(&c, 132, U, nvt_op2(&c, 199, U, nvt_op1(&c, 113, U, ea), nvt_ku(&c, 2)), nvt_ku(&c, 8));
            uint32_t hv = nvt_id(&c); NVT(&c.fn, 203, U, hv, word, sh, nvt_ku(&c, 16));
            cpv = nvt_sel(&c, U, nvt_op2(&c, 171, c.t_bool, cpx, z64), hv, cpv);
        } else cpv = word;
    }
    for (int i = 0; i < npl; i++) {
        const nvt_in *e = pl[i].in; uint32_t ty = c.t_vec[e->kind][e->comps], val;
        if (pl[i].sys) { val = pl[i].sys == 2 ? nvt_ex(&c, U, ids, 2) : iid; if (e->kind != NVT_U) val = nvt_op1(&c, 124, I, val); }
        else {
            uint32_t idx = pl[i].step == 4 ? cpv : pl[i].step == 3 ? pid : pl[i].step == 2 ? iid : nvt_ku(&c, 0);
            uint32_t vb = NVT_PC(pu64, U64, nvt_ku(&c, 5), nvt_ku(&c, pl[i].slot));
            uint32_t addr = nvt_add64(&c, nvt_add64(&c, vb, nvt_op2(&c, 132, U64, nvt_widen(&c, idx), nvt_k64(&c, pl[i].stride))), nvt_k64(&c, pl[i].off & ~3u));
            val = nvt_pull(&c, pl[i].f, addr, (pl[i].off & 3) * 8, e->kind, e->comps, 0);
        }
        if (e->patch) NVT(&c.fn, 62, outv[i], val);
        else { uint32_t p_ = nvt_id(&c); NVT(&c.fn, 65, nvt_ptr(&c, 3, ty), p_, outv[i], inv); NVT(&c.fn, 62, p_, val); }
    }
    if (pidout) NVT(&c.fn, 62, pidout, t->pid_kind == NVT_U ? pid : nvt_op1(&c, 124, I, pid));
    uint32_t fsz = quad ? 12 : 8, fa = fac;
    if (td->stepfn & 2) fa = nvt_add64(&c, fa, nvt_op2(&c, 132, U64, nvt_widen(&c, iid), nvt_widen(&c, istr)));
    if (td->stepfn & 1) fa = nvt_add64(&c, fa, nvt_op2(&c, 132, U64, nvt_widen(&c, pos), nvt_k64(&c, fsz)));
    uint32_t h[3], e[6], ne = quad ? 4 : 3, ni = quad ? 2 : 1;
    for (uint32_t k = 0; k < (quad ? 3u : 2u); k++) h[k] = nvt_ext1(&c, c.t_vec[NVT_F][2], 62, nvt_load32(&c, k ? nvt_add64(&c, fa, nvt_k64(&c, 4 * k)) : fa));
    for (uint32_t k = 0; k < ne + ni; k++) e[k] = nvt_ex(&c, F, h[k / 2], k % 2);
    uint32_t ok = 0;
    for (uint32_t k = 0; k < ne; k++) { uint32_t g = nvt_op2(&c, 186, c.t_bool, e[k], nvt_kf(&c, 0.0f)); ok = k ? nvt_op2(&c, 167, c.t_bool, ok, g) : g; }
    uint32_t kmax = nvt_kf(&c, td->maxf), z = nvt_kf(&c, 0.0f);
    for (uint32_t k = 0; k < ne + ni; k++) {
        uint32_t x = e[k];
        if (td->scale_en) x = nvt_op2(&c, 133, F, x, scl);
        x = nvt_sel(&c, F, nvt_op2(&c, 186, c.t_bool, x, kmax), kmax, x);
        if (td->partition == 0) x = nvt_ext1(&c, F, 29, nvt_ext1(&c, F, 9, nvt_ext1(&c, F, 30, x)));
        if (k < ne) x = nvt_sel(&c, F, ok, x, z);
        uint32_t p_ = nvt_id(&c), dst = k < ne ? outer : inner, di = k < ne ? k : k - ne;
        NVT(&c.fn, 65, nvt_ptr(&c, 3, F), p_, dst, nvt_ki(&c, (int32_t)di)); NVT(&c.fn, 62, p_, x);
    }
    for (uint32_t k = ne; k < 4; k++) { uint32_t p_ = nvt_id(&c); NVT(&c.fn, 65, nvt_ptr(&c, 3, F), p_, outer, nvt_ki(&c, (int32_t)k)); NVT(&c.fn, 62, p_, z); }
    if (!quad) { uint32_t p_ = nvt_id(&c); NVT(&c.fn, 65, nvt_ptr(&c, 3, F), p_, inner, nvt_ki(&c, 1)); NVT(&c.fn, 62, p_, z); }
    NVT(&c.fn, 253); NVT(&c.fn, 56);
    #undef NVT_PC
    uint32_t *out = nvt_link(&c, n);
    if (!out) snprintf(why, wl, "out of memory building the tessellation control stage");
    return out;
refuse:
    free(c.caps.w); free(c.ep.w); free(c.deco.w); free(c.glob.w); free(c.fn.w);
    return NULL;
}
_Static_assert(sizeof(((nvk_pipeline *)0)->tess_vb) / sizeof(uint32_t) == NVMTL_TESS_NVB, "nvk_pipeline.tess_vb holds NVMTL_TESS_NVB slots");
_Static_assert(NVMTL_LOAD_ALL == (1u << (NVMTL_NCOL + 2)) - 1u, "NVMTL_LOAD_ALL must be every load bit: NVMTL_NCOL colour + depth + stencil");
_Static_assert(NVMTL_RPX_MAX == (1u << (NVMTL_NCOL + 2)) - 4u, "NVMTL_RPX_MAX must be every nonzero load key minus the 3 that rpv[] holds");

static void nvmtl_failed_pipeline(nvk_pipeline *pipeline)
{
    if (pipeline->pipe) pvkDestroyPipeline(g_dev, (VkPipeline)pipeline->pipe, NULL);
    if (pipeline->mod) pvkDestroyShaderModule(g_dev, (VkShaderModule)pipeline->mod, NULL);
    if (pipeline->layout && !pipeline->shared_layout) pvkDestroyPipelineLayout(g_dev, (VkPipelineLayout)pipeline->layout, NULL);
    if (pipeline->rp && !pipeline->shared_rp) pvkDestroyRenderPass(g_dev, (VkRenderPass)pipeline->rp, NULL);
    free(pipeline->ag_src);
    memset(pipeline, 0, sizeof *pipeline);
}
_Static_assert(sizeof(VkRenderPass) == sizeof(void *) && _Alignof(VkRenderPass) == _Alignof(void *), "VkRenderPass bridge ABI");
#define NVMTL_PIPELINE_STAGE(call, what) do { VkResult stage_result = (call); if (stage_result != VK_SUCCESS) { nvlog("vk: %s -> %d", what, stage_result); goto pipeline_failed; } } while (0)
static int nvmtl_vk_pipeline_create_impl(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend_,
                                         const void *vin_, uint32_t samples, const nvk_tess_desc *td, const nvk_rt *rt, void *out_,
                                         uint8_t **out_bin, size_t *out_bin_len);
int nvmtl_vk_pipeline_create_vin_ms(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend_,
                                    const void *vin_, uint32_t samples, void *out_)
{ return nvmtl_vk_pipeline_create_impl(vs, vn, fs, fn, vkfmt, depthfmt, blend_, vin_, samples, NULL, NULL, out_, NULL, NULL); }
int nvmtl_vk_pipeline_create_tess(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend,
                                  const void *vin, uint32_t samples, const nvk_tess_desc *td, void *out)
{
    if (!td) { nvlog("tess pipeline REFUSED: no tessellation description"); return -1; }
    return nvmtl_vk_pipeline_create_impl(vs, vn, fs, fn, vkfmt, depthfmt, blend, vin, samples, td, NULL, out, NULL, NULL);
}
int nvmtl_vk_pipeline_create_rt_cap(const void *vs, size_t vn, const void *fs, size_t fn, const void *rt_, const void *vin, uint32_t samples,
                                    const void *td_, nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len)
{
    const nvk_rt *rt = (const nvk_rt *)rt_;
    const nvk_tess_desc *td = (const nvk_tess_desc *)td_;
    if (!rt || rt->ncol > NVMTL_NCOL) { nvlog("pipeline REFUSED: %u colour attachments (this driver carries %u)", rt ? rt->ncol : 0u, NVMTL_NCOL); return -1; }
    if (nvmtl_vk_init()) return -1;
    uint32_t f0 = 0; while (f0 < rt->ncol && !rt->cfmt[f0]) f0++;
    for (uint32_t i = f0 + 1; !g_indep && i < rt->ncol; i++)
        if (rt->cfmt[i] && memcmp(&rt->blend[i], &rt->blend[f0], sizeof rt->blend[i])) {
            nvlog("pipeline REFUSED: colour attachments %u and %u blend differently and this device has no independentBlend", f0, i); return -1; }
    return nvmtl_vk_pipeline_create_impl(vs, vn, fs, fn, rt->ncol ? rt->cfmt[0] : 0u, rt->dfmt, NULL, vin, samples, td, rt, out, out_bin, out_bin_len);
}
int nvmtl_vk_pipeline_create_rt(const void *vs, size_t vn, const void *fs, size_t fn, const nvk_rt *rt, const void *vin, uint32_t samples,
                                const nvk_tess_desc *td, void *out)
{
    return nvmtl_vk_pipeline_create_rt_cap(vs, vn, fs, fn, rt, vin, samples, td, (nvk_pipeline *)out, NULL, NULL);
}
static VkPipelineViewportStateCreateInfo nvmtl_pipeline_viewports(VkDynamicState *dyn, int multi)
{
    dyn[0] = multi ? VK_DYNAMIC_STATE_VIEWPORT_WITH_COUNT : VK_DYNAMIC_STATE_VIEWPORT;
    dyn[1] = multi ? VK_DYNAMIC_STATE_SCISSOR_WITH_COUNT : VK_DYNAMIC_STATE_SCISSOR;
    return (VkPipelineViewportStateCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
        NULL, 0, multi ? 0u : 1u, NULL, multi ? 0u : 1u, NULL };
}
static _Thread_local char g_tess_why[256];
const char *nvmtl_vk_tess_why(void) { return g_tess_why; }
static int nvmtl_vk_pipeline_create_impl_lifetime_body(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend_,
                                         const void *vin_, uint32_t samples, const nvk_tess_desc *td, const nvk_rt *rt, void *out_,
                                         uint8_t **out_bin, size_t *out_bin_len);
static int nvmtl_vk_pipeline_create_impl(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend_,
                                         const void *vin_, uint32_t samples, const nvk_tess_desc *td, const nvk_rt *rt, void *out_,
                                         uint8_t **out_bin, size_t *out_bin_len)
{
    nvk_pipeline pending = {0};
    int result = nvmtl_vk_pipeline_create_impl_lifetime_body(vs, vn, fs, fn, vkfmt, depthfmt, blend_, vin_, samples, td, rt, &pending, out_bin, out_bin_len);
    if (result) { nvmtl_failed_pipeline(&pending); memset(out_, 0, sizeof pending); }
    else *(nvk_pipeline *)out_ = pending;
    return result;
}
static int nvmtl_vk_pipeline_create_impl_lifetime_body(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend_,
                                         const void *vin_, uint32_t samples, const nvk_tess_desc *td, const nvk_rt *rt, void *out_,
                                         uint8_t **out_bin, size_t *out_bin_len)
{
    const nvk_blend_state *blend = (const nvk_blend_state *)blend_; const nvk_vertex_input *vin = (const nvk_vertex_input *)vin_; nvk_pipeline *out = (nvk_pipeline *)out_;
    nvk_rt lrt;
    if (!rt) {
        memset(&lrt, 0, sizeof lrt); lrt.ncol = vkfmt ? 1u : 0u; lrt.cfmt[0] = vkfmt; lrt.dfmt = depthfmt;
        lrt.blend[0] = blend ? *blend : (nvk_blend_state){ VK_FALSE, VK_BLEND_FACTOR_ONE, VK_BLEND_FACTOR_ZERO, VK_BLEND_OP_ADD,
                                                           VK_BLEND_FACTOR_ONE, VK_BLEND_FACTOR_ZERO, VK_BLEND_OP_ADD, 0xf };
        rt = &lrt;
    }
    if (samples != 1 && samples != 2 && samples != 4 && samples != 8) { nvlog("pipeline: rasterSampleCount %u is not carried (1, 2, 4, 8)", samples); return -1; }
    uint32_t by2[2] = { 0 }, by4[2] = { 0 };
    NSData *vdata = nvmtl_address_shader(vs, vn, rt->any_unit, &by2[0], &by4[0]), *fdata = nvmtl_address_shader(fs, fn, rt->any_unit, &by2[1], &by4[1]);
    if (!vdata || !fdata) return -1;
    vs = vdata.bytes; vn = vdata.length; fs = fdata.bytes; fn = fdata.length;
    if (nvmtl_vk_init()) return -1;
    if (!nvmtl_colour_formats_supported(rt)) return -1;
    if (rt->logic_op_enabled && !g_logic_op) { nvlog("pipeline REFUSED: this device has no logicOp feature"); return -1; }
    memset(out, 0, sizeof *out);
    memcpy(out->ag_by2, by2, sizeof by2); memcpy(out->ag_by4, by4, sizeof by4);
    out->storage16_bias = rt->any_unit ? UINT32_MAX : 0;
    NSData *tvsd = nil, *ttcd = nil;
    if (td) {
        g_tess_why[0] = 0;
        if (!g_tess) { nvlog("tess pipeline REFUSED: this device reports no tessellationShader"); return -1; }
        nvt_tese t0;
        if (nvt_scan_inputs((const uint32_t *)vs, vn / 4, &t0, NULL) || t0.model != 2) { nvlog("tess pipeline REFUSED: the vertex module is not a TessellationEvaluation module after address lowering"); return -1; }
        uint32_t spacing = td->partition == 2 ? 3 : td->partition == 3 ? 2 : 1;
        const char *flip = getenv("NVMTL_TESS_ORDER_FLIP"); int fl = flip && *flip == '1';
        uint32_t order = ((td->winding == 0) != fl) ? 5 : 4;
        size_t ten = 0, tcn = 0, gvn = 0; uint32_t pidloc = ~0u, nvb = 0; const char *why = NULL; char why2[256] = "";
        uint32_t *te = nvmtl_tess_patch_tese((const uint32_t *)vs, vn / 4, spacing, order, &ten, &pidloc, &why);
        if (!te) { snprintf(g_tess_why, sizeof g_tess_why, "%s", why ? why : "?"); nvlog("tess pipeline REFUSED: %s", g_tess_why); return -1; }
        uint32_t *tc = nvmtl_tess_make_tcs(&t0, td, vin, pidloc, out->tess_vb, &nvb, &tcn, why2, sizeof why2);
        uint32_t *gv = tc ? nvmtl_tess_make_vs(td->base_loc >= 0, &gvn) : NULL;
        if (!tc || !gv) { snprintf(g_tess_why, sizeof g_tess_why, "%s", tc ? "out of memory building the tessellation vertex stage" : why2);
            nvlog("tess pipeline REFUSED: %s", g_tess_why); free(te); free(tc); return -1; }
        vdata = [NSData dataWithBytesNoCopy:te length:ten * 4 freeWhenDone:YES];
        ttcd = [NSData dataWithBytesNoCopy:tc length:tcn * 4 freeWhenDone:YES];
        tvsd = [NSData dataWithBytesNoCopy:gv length:gvn * 4 freeWhenDone:YES];
        vs = vdata.bytes; vn = vdata.length;
        out->tess = 1; out->tess_n = td->n; out->tess_cpidx = td->cpidx; out->tess_nvb = nvb;
        nvlog("tess pipeline: %s patch, %u control points, partition %u, winding %u%s, factor step %u, scale %u, cp index %u, max %.0f, "
              "%u vertex buffer(s) pulled, patch_id at Location %d, instance_id Location %d",
              td->patch_type == 2 ? "quad" : "triangle", td->n, td->partition, td->winding, fl ? " (vertex order STRAIGHT by NVMTL_TESS_ORDER_FLIP - the negative control)" : "",
              td->stepfn, td->scale_en, td->cpidx, (double)td->maxf, nvb, (int)pidloc, (int)td->inst_loc);
    }
    VkVertexInputBindingDescription vib[NVMTL_NVIN]; VkVertexInputAttributeDescription via[NVMTL_NVIN]; uint32_t nvib = 0, nvia = 0;
    VkVertexInputBindingDivisorDescriptionKHR vdiv[NVMTL_NVIN]; uint32_t ndiv = 0;
    if (!td) {
        if (nvmtl_spv_input_kinds(vs, vn, out->vin_kinds)) return -1;
        if (nvmtl_vertex_input_build_kinds(vin, out->vin_kinds, vib, &nvib, via, &nvia, vdiv, &ndiv, out)) return -1;
        if (out->vin_pull) {
            size_t words = 0;
            uint32_t *pulled = nvt_vertex_shader(vs, vn / 4, vin, out, via, nvia, &words);
            if (!pulled) {
                static _Atomic int said;
                if (!atomic_exchange(&said, 1)) nvlog("vertex pull: cannot rewrite vertex inputs for bindings %#x — REFUSED", out->vin_pull);
                return -1;
            }
            vdata = [NSData dataWithBytesNoCopy:pulled length:words * 4 freeWhenDone:YES];
            vs = vdata.bytes; vn = vdata.length;
        }
    }
    if ((out->vin_dyn & ~out->vin_pull) && !pvkCmdBindVertexBuffers2) { nvlog("apps-dyn pipeline: layout(s) %#x are MTLBufferLayoutStrideDynamic and "
        "vkCmdBindVertexBuffers2 is not loaded — REFUSED", out->vin_dyn); return -1; }
    int hasDepth = rt->dfmt != 0;
    out->has_depth = hasDepth; out->dfmt = rt->dfmt; out->cfmt = rt->ncol ? rt->cfmt[0] : 0u; out->samples = samples;
    out->ncol = rt->ncol; memcpy(out->cfmts, rt->cfmt, sizeof out->cfmts);
    out->has_stencil = rt->dfmt >= VK_FORMAT_S8_UINT && rt->dfmt <= VK_FORMAT_D32_SFLOAT_S8_UINT;
    for (uint32_t i = 0; samples > 1 && i < rt->ncol; i++) if (rt->cfmt[i]) out->rmask |= 1u << i;
    out->stex_hi[0] = nvmtl_spirv_stex_hi(vs, vn, &out->stex_array[0]);
    out->stex_hi[1] = nvmtl_spirv_stex_hi(fs, fn, &out->stex_array[1]);
    nvmtl_spirv_stage_marks(vs, vn, out, 0); nvmtl_spirv_stage_marks(fs, fn, out, 1);
    nvmtl_spirv_texel_mask(vs, vn, out->tbm[0]); nvmtl_spirv_texel_mask(fs, fn, out->tbm[1]);
    out->tbany = 0; for (int k = 0; k < 7; k++) out->tbany |= (out->tbm[0][k] | out->tbm[1][k]) != 0;
    (void)vkfmt;
    if (!nvmtl_spirv_ok(vs, vn, "vertex module") || !nvmtl_spirv_ok(fs, fn, "fragment module")) return -1;
    if (td && (!nvmtl_spirv_bands_ok(tvsd.bytes, tvsd.length, "tess vertex") ||
               !nvmtl_spirv_bands_ok(ttcd.bytes, ttcd.length, "tess control"))) return -1;
    if (!td) {
        out->render_readonly[0] = nvmtl_spirv_readonly_slots(vs, vn, NVMTL_NBUF, 0, true);
        out->render_readonly[1] = nvmtl_spirv_readonly_slots(fs, fn, NVMTL_NBUF, 1, true);
    }
    const uint32_t raw_fetch_mask = nvmtl_spirv_fetch_mask(fs, fn);
    out->fetch_mask = nvmtl_fbfetch_on() ? raw_fetch_mask : 0;
    out->fetch_zero = nvmtl_fbfetch_on() ? 0 : raw_fetch_mask;
    VkRenderPass pass = VK_NULL_HANDLE;
    VKCK(nvmtl_shared_render_pass(out, 0, &pass), "vkCreateRenderPass");
    out->rp = pass;
    out->shared_rp = 1;

    if (!td) out->gmask_ok = (uint32_t)(nvmtl_spirv_bmask(vs, vn, out->gmask[0]) && nvmtl_spirv_bmask(fs, fn, out->gmask[1]));
    VkShaderModuleCreateInfo vsm = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, vn, (const uint32_t *)vs };
    uint32_t *fcopy = (uint32_t *)malloc(fn);
    if (!fcopy) { nvlog("vk: out of memory copying the fragment module"); return -1; }
    memcpy(fcopy, fs, fn);
    if (ensure_descriptors()) { free(fcopy); return -1; }
    const int uses_heap = nvmtl_spirv_uses_set(vs, vn / 4, 2) || nvmtl_spirv_uses_set(fs, fn / 4, 2)
        || (td && (nvmtl_spirv_uses_set(tvsd.bytes, tvsd.length / 4, 2) || nvmtl_spirv_uses_set(ttcd.bytes, ttcd.length / 4, 2)));
    if (uses_heap && (ensure_bindless_heap() || !g_heapSet)) {
        free(fcopy); nvlog("vk: render pipeline REFUSED - a shader indexes the bindless heap (set 2) and this device has none"); return -1; }
    out->table_mode[0] = nvmtl_table_mode(vs, vn, uses_heap);
    out->table_mode[1] = nvmtl_table_mode(fs, fn, uses_heap);
    if (((out->table_mode[0] | out->table_mode[1]) & NVMTL_TABLE_SAMPLERS) && (!uses_heap || !g_heap_sampler_binding)) {
        free(fcopy); nvlog("vk: dynamic sampler arrays require the set 2 sampler heap"); return -1; }
    nvmtl_spirv_retarget_set(fcopy, fn / 4, 1);
    VkShaderModuleCreateInfo fsm = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, fn, fcopy };
    VkShaderModuleCreateInfo tvi = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, td ? tvsd.length : 0, td ? (const uint32_t *)tvsd.bytes : NULL };
    VkShaderModuleCreateInfo tci = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, td ? ttcd.length : 0, td ? (const uint32_t *)ttcd.bytes : NULL };
    VkShaderModule vmod = VK_NULL_HANDLE, fmod = VK_NULL_HANDLE, tvm = VK_NULL_HANDLE, tcm = VK_NULL_HANDLE;
    VkPipelineShaderStageCreateInfo stages[4];
    uint32_t nstages = 2;
    if (g_maint5) {
        /* VK_KHR_maintenance5 inline VkShaderModuleCreateInfo: 0 vkCreateShaderModule / vkDestroyShaderModule calls! */
        stages[0] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, &vsm, 0, td ? VK_SHADER_STAGE_TESSELLATION_EVALUATION_BIT : VK_SHADER_STAGE_VERTEX_BIT, VK_NULL_HANDLE, "main", NULL };
        stages[1] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, &fsm, 0, VK_SHADER_STAGE_FRAGMENT_BIT, VK_NULL_HANDLE, "main", NULL };
        if (td) {
            stages[nstages++] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, &tvi, 0, VK_SHADER_STAGE_VERTEX_BIT, VK_NULL_HANDLE, "main", NULL };
            stages[nstages++] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, &tci, 0, VK_SHADER_STAGE_TESSELLATION_CONTROL_BIT, VK_NULL_HANDLE, "main", NULL };
        }
    } else {
        NVMTL_PIPELINE_STAGE(pvkCreateShaderModule(g_dev, &vsm, NULL, &vmod), "vkCreateShaderModule(vertex)");
        NVMTL_PIPELINE_STAGE(pvkCreateShaderModule(g_dev, &fsm, NULL, &fmod), "vkCreateShaderModule(fragment)");
        stages[0] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, td ? VK_SHADER_STAGE_TESSELLATION_EVALUATION_BIT : VK_SHADER_STAGE_VERTEX_BIT, vmod, "main", NULL };
        stages[1] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_FRAGMENT_BIT, fmod, "main", NULL };
        if (td) {
            NVMTL_PIPELINE_STAGE(pvkCreateShaderModule(g_dev, &tvi, NULL, &tvm), "vkCreateShaderModule(tessellation vertex)");
            NVMTL_PIPELINE_STAGE(pvkCreateShaderModule(g_dev, &tci, NULL, &tcm), "vkCreateShaderModule(tessellation control)");
            stages[nstages++] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_VERTEX_BIT, tvm, "main", NULL };
            stages[nstages++] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_TESSELLATION_CONTROL_BIT, tcm, "main", NULL };
        }
    }

    if (ensure_descriptors()) goto pipeline_failed;
    out->has_heap = (uint8_t)(uses_heap ? 1u : 0u);
    out->heap_written = (uint8_t)(uses_heap && (nvmtl_spirv_writes_heap(vs, vn) || nvmtl_spirv_writes_heap(fs, fn) ||
        (td && (nvmtl_spirv_writes_heap(tvsd.bytes, tvsd.length) || nvmtl_spirv_writes_heap(ttcd.bytes, ttcd.length)))));
    // NVMTL_SKIP_FS=<hex>[,<hex>...]: draws with a fragment shader of that FNV-1a hash (the trace's "fs %08x") are skipped,
    // to find which shader hangs the GPU. A diagnostic only; unset, nothing is skipped.
    { const char *sk = getenv("NVMTL_SKIP_FS"); out->skip_draws = 0;
      if (sk && *sk) { uint32_t hh = 2166136261u; const uint8_t *bb = (const uint8_t *)fs; for (size_t i = 0; i < fn; i++) { hh ^= bb[i]; hh *= 16777619u; }
          char want[16]; snprintf(want, sizeof want, "%08x", hh); if (strstr(sk, want)) { out->skip_draws = 1; nvlog("NVMTL_SKIP_FS: fragment shader %s - its draws are skipped", want); } } }
    {
        VkPipelineLayout sharedPl = VK_NULL_HANDLE;
        NVMTL_PIPELINE_STAGE(nvmtl_shared_gfx_layout(out->has_heap, (out->fetch_mask || out->fetch_zero) ? 1 : 0, td ? 1 : 0, &sharedPl), "vkCreatePipelineLayout");
        out->layout = (void *)sharedPl;
        out->shared_layout = 1;
    }

    VkPipelineVertexInputDivisorStateCreateInfoKHR vdi = { VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_DIVISOR_STATE_CREATE_INFO_KHR, NULL, ndiv, vdiv };
    VkPipelineVertexInputStateCreateInfo vi = { VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, ndiv ? &vdi : NULL, 0, nvib, vib, nvia, via };
    VkPipelineInputAssemblyStateCreateInfo ia = { VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, NULL, 0,
        td ? VK_PRIMITIVE_TOPOLOGY_PATCH_LIST : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST, VK_FALSE };
    VkPipelineTessellationStateCreateInfo tss = { VK_STRUCTURE_TYPE_PIPELINE_TESSELLATION_STATE_CREATE_INFO, NULL, 0, 1 };
    // At most 23 states with stencil, dynamic vertex stride, line width, sample locations and dynamic-state3.
    VkDynamicState dyn[24] = { [2] = VK_DYNAMIC_STATE_CULL_MODE,
        VK_DYNAMIC_STATE_BLEND_CONSTANTS, VK_DYNAMIC_STATE_STENCIL_REFERENCE, VK_DYNAMIC_STATE_DEPTH_BIAS,
        VK_DYNAMIC_STATE_PRIMITIVE_TOPOLOGY, VK_DYNAMIC_STATE_PRIMITIVE_RESTART_ENABLE, VK_DYNAMIC_STATE_FRONT_FACE,
        VK_DYNAMIC_STATE_DEPTH_TEST_ENABLE, VK_DYNAMIC_STATE_DEPTH_WRITE_ENABLE, VK_DYNAMIC_STATE_DEPTH_COMPARE_OP,
        VK_DYNAMIC_STATE_STENCIL_TEST_ENABLE, VK_DYNAMIC_STATE_STENCIL_OP, VK_DYNAMIC_STATE_STENCIL_COMPARE_MASK, VK_DYNAMIC_STATE_STENCIL_WRITE_MASK };
    VkPipelineViewportStateCreateInfo vps = nvmtl_pipeline_viewports(dyn, rt->multi_viewport);
    uint32_t ndyn = hasDepth ? (out->has_stencil ? 16u : 12u) : 9u;
    dyn[ndyn++] = VK_DYNAMIC_STATE_DEPTH_BIAS_ENABLE; // core Vulkan 1.3, like primitive-restart enable
    if (g_dyn3) {
        dyn[ndyn++] = VK_DYNAMIC_STATE_POLYGON_MODE_EXT;
        if (g_provoking) dyn[ndyn++] = VK_DYNAMIC_STATE_PROVOKING_VERTEX_MODE_EXT;
        if (g_clip) dyn[ndyn++] = VK_DYNAMIC_STATE_DEPTH_CLAMP_ENABLE_EXT;
    }
    if (out->vin_dyn & ~out->vin_pull) dyn[ndyn++] = VK_DYNAMIC_STATE_VERTEX_INPUT_BINDING_STRIDE;
    if (g_wide) dyn[ndyn++] = VK_DYNAMIC_STATE_LINE_WIDTH;
    if (g_sample_locations && samples > 1) dyn[ndyn++] = VK_DYNAMIC_STATE_SAMPLE_LOCATIONS_EXT;
    VkPipelineDynamicStateCreateInfo dsci = { VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, NULL, 0, ndyn, dyn };
    // Metal has no depth-bias enable switch. Enable it dynamically for nonzero bias, keeping the ordinary zero-bias
    // path disabled rather than making every pipeline use depth bias, and reset it for every new Metal encoder.
    VkPipelineRasterizationStateCreateInfo rs = { VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, NULL, 0,
        VK_FALSE, rt->discard ? VK_TRUE : VK_FALSE, VK_POLYGON_MODE_FILL, VK_CULL_MODE_NONE, VK_FRONT_FACE_COUNTER_CLOCKWISE, VK_FALSE, 0, 0, 0, 1.0f };
    if (rt->a2one && !g_a2one) { nvlog("pipeline REFUSED: alphaToOneEnabled and this device has no alphaToOne feature"); goto pipeline_failed; }
    const VkSampleMask samples_on = ~rt->samples_off;
    VkPipelineMultisampleStateCreateInfo ms = { VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, NULL, 0,
        (VkSampleCountFlagBits)(samples > 1 ? samples : 1), VK_FALSE, 0, &samples_on,
        rt->a2c ? VK_TRUE : VK_FALSE, rt->a2one ? VK_TRUE : VK_FALSE };
    nvmtl_sample_pattern default_sample;
    VkSampleLocationEXT default_vk[8];
    VkPipelineSampleLocationsStateCreateInfoEXT sample_state = { VK_STRUCTURE_TYPE_PIPELINE_SAMPLE_LOCATIONS_STATE_CREATE_INFO_EXT };
    if (g_sample_locations && samples > 1) {
        if (nvmtl_sample_default(samples > 1 ? samples : 1, &default_sample)) goto pipeline_failed;
        sample_state.sampleLocationsEnable = VK_TRUE;
        sample_state.sampleLocationsInfo = nvmtl_sample_info(&default_sample, default_vk);
        ms.pNext = &sample_state;
    }
    VkPipelineColorBlendAttachmentState cba[NVMTL_NCOL];
    for (uint32_t i = 0; i < rt->ncol; i++) {
        const nvk_blend_state *b = &rt->blend[i];
        cba[i] = rt->cfmt[i]
            ? (VkPipelineColorBlendAttachmentState){ nvmtl_blend_on(rt, i), b->src_rgb, b->dst_rgb, b->op_rgb, b->src_alpha, b->dst_alpha, b->op_alpha, b->write_mask }
            : (VkPipelineColorBlendAttachmentState){ VK_FALSE, VK_BLEND_FACTOR_ONE, VK_BLEND_FACTOR_ZERO, VK_BLEND_OP_ADD,
                                                     VK_BLEND_FACTOR_ONE, VK_BLEND_FACTOR_ZERO, VK_BLEND_OP_ADD, 0 };
    }
    VkPipelineColorBlendStateCreateInfo cb = { VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, NULL, 0,
        rt->logic_op_enabled, rt->logic_op_enabled ? (VkLogicOp)rt->logic_op : VK_LOGIC_OP_COPY,
        rt->ncol, rt->ncol ? cba : NULL, { 0, 0, 0, 0 } };
    VkPipelineDepthStencilStateCreateInfo ds = { VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO, NULL, 0,
        VK_TRUE, VK_TRUE, VK_COMPARE_OP_LESS, VK_FALSE, VK_FALSE, { 0 }, { 0 }, 0.0f, 1.0f };
    const VkPipelineCreateFlags fl_bit = (g_feedback_loop && nvmtl_fbfetch_on() && rt->ncol > 0 && out->fetch_mask != 0)
        ? VK_PIPELINE_CREATE_COLOR_ATTACHMENT_FEEDBACK_LOOP_BIT_EXT : 0;
    VkPipelineCreateFlags2CreateInfoKHR flags2 = { VK_STRUCTURE_TYPE_PIPELINE_CREATE_FLAGS_2_CREATE_INFO_KHR, NULL,
        VK_PIPELINE_CREATE_2_CAPTURE_DATA_BIT_KHR | (VkPipelineCreateFlags2KHR)fl_bit };
    const int want_cap = (out_bin && out_bin_len && g_pipeline_binary) ? 1 : 0;
    VkGraphicsPipelineCreateInfo gp = { VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, want_cap ? (const void *)&flags2 : NULL, want_cap ? 0 : fl_bit, nstages, stages,
        &vi, &ia, td ? &tss : NULL, &vps, &rs, &ms, hasDepth ? &ds : NULL, &cb, &dsci, out->layout, out->rp, 0, VK_NULL_HANDLE, -1 };
    NVMTL_PIPELINE_STAGE(nvmtl_opaque_CreateGraphicsPipelines(g_dev, nvmtl_device_pcache(), 1, &gp, NULL, &out->pipe), "vkCreateGraphicsPipelines");
    if (want_cap) {
        (void)nvmtl_vk_capture_pso_binary((VkPipeline)out->pipe, out, rt->multi_viewport ? NVMTL_PSO_BIN_MULTI : 1u, NULL, out_bin, out_bin_len);
    }
    if (tcm) pvkDestroyShaderModule(g_dev, tcm, NULL);
    if (tvm) pvkDestroyShaderModule(g_dev, tvm, NULL);
    if (fmod) pvkDestroyShaderModule(g_dev, fmod, NULL);
    if (vmod) pvkDestroyShaderModule(g_dev, vmod, NULL);
    free(fcopy);
    return 0;
pipeline_failed:
    if (tcm) pvkDestroyShaderModule(g_dev, tcm, NULL);
    if (tvm) pvkDestroyShaderModule(g_dev, tvm, NULL);
    if (fmod) pvkDestroyShaderModule(g_dev, fmod, NULL);
    if (vmod) pvkDestroyShaderModule(g_dev, vmod, NULL);
    free(fcopy);
    return -1;
}

int nvmtl_vk_replay_render_pso_binary(const void *blob, size_t blob_len, const void *rt_, const void *vin_,
                                      uint32_t samples, const void *td_, nvk_pipeline *out)
{
    const nvk_rt *rt = (const nvk_rt *)rt_;
    const nvk_vertex_input *vin = (const nvk_vertex_input *)vin_;
    const nvk_tess_desc *td = (const nvk_tess_desc *)td_;
    if (!g_pipeline_binary || !blob || !rt || !out || rt->ncol > NVMTL_NCOL) return -1;
    if (nvmtl_vk_init()) return -1;
    if (!nvmtl_colour_formats_supported(rt) || (rt->logic_op_enabled && !g_logic_op)) return -1;
    nvmtl_pso_bin_hdr_t hdr;
    VkPipelineBinaryKHR bins[NVMTL_PSO_BIN_MAX_STAGES];
    uint32_t nbins = 0;
    if (nvmtl_vk_unpack_pso_binaries(blob, blob_len, rt->multi_viewport ? NVMTL_PSO_BIN_MULTI : 1u, &hdr, bins, &nbins) != 0) return -1;
    nvk_pipeline pending = {0};
    pending.has_depth = rt->dfmt != 0;
    pending.dfmt = rt->dfmt;
    pending.cfmt = rt->ncol ? rt->cfmt[0] : 0u;
    pending.samples = samples;
    pending.ncol = rt->ncol;
    memcpy(pending.cfmts, rt->cfmt, sizeof pending.cfmts);
    pending.has_stencil = rt->dfmt >= VK_FORMAT_S8_UINT && rt->dfmt <= VK_FORMAT_D32_SFLOAT_S8_UINT;
    for (uint32_t i = 0; samples > 1 && i < rt->ncol; i++) if (rt->cfmt[i]) pending.rmask |= 1u << i;
    memcpy(pending.stex_hi, hdr.stex_hi, sizeof pending.stex_hi);
    memcpy(pending.stex_array, hdr.stex_array, sizeof pending.stex_array);
    memcpy(pending.levels, hdr.levels, sizeof pending.levels);
    memcpy(pending.twin, hdr.twin, sizeof pending.twin);
    memcpy(pending.twin_mask, hdr.twin_mask, sizeof pending.twin_mask);
    memcpy(pending.vin_kinds, hdr.vin_kinds, sizeof pending.vin_kinds);
    memcpy(pending.gmask, hdr.gmask, sizeof pending.gmask);
    pending.gmask_ok = hdr.gmask_ok;
    memcpy(pending.tbm, hdr.tbm, sizeof pending.tbm);
    pending.tbany = hdr.tbany;
    pending.fetch_mask = hdr.fetch_mask;
    pending.fetch_zero = hdr.fetch_zero;
    pending.storage16_bias = hdr.storage16_bias;
    memcpy(pending.ag_by2, hdr.ag_by2, sizeof pending.ag_by2); memcpy(pending.ag_by4, hdr.ag_by4, sizeof pending.ag_by4);
    pending.has_heap = hdr.has_heap & 1u;
    pending.heap_written = hdr.has_tess >> 1 & 1u;
    pending.table_mode[0] = pending.has_heap | (hdr.has_heap & 6u);
    pending.table_mode[1] = pending.has_heap | ((hdr.has_heap >> 2) & 6u);
    pending.tess = hdr.has_tess & 1u;
    pending.tess_n = hdr.tess_n; pending.tess_cpidx = hdr.tess_cpidx; pending.tess_nvb = hdr.tess_nvb;
    memcpy(pending.tess_vb, hdr.tess_vb, sizeof pending.tess_vb);

    if (ensure_descriptors()) goto replay_fail;
    if (pending.has_heap && (ensure_bindless_heap() || !g_heapSet)) goto replay_fail;
    VkRenderPass pass = VK_NULL_HANDLE;
    if (nvmtl_shared_render_pass(&pending, 0, &pass) != VK_SUCCESS) goto replay_fail;
    pending.rp = (void *)pass; pending.shared_rp = 1;
    const int is_tess = (td != NULL) || (hdr.has_tess & 1u);
    VkPipelineLayout sharedPl = VK_NULL_HANDLE;
    if (nvmtl_shared_gfx_layout(pending.has_heap, (pending.fetch_mask || pending.fetch_zero) ? 1 : 0, is_tess, &sharedPl) != VK_SUCCESS)
        goto replay_fail;
    pending.layout = (void *)sharedPl; pending.shared_layout = 1;

    VkVertexInputBindingDescription vib[NVMTL_NVIN]; VkVertexInputAttributeDescription via[NVMTL_NVIN]; uint32_t nvib = 0, nvia = 0;
    VkVertexInputBindingDivisorDescriptionKHR vdiv[NVMTL_NVIN]; uint32_t ndiv = 0;
    if (!is_tess) {
        if (nvmtl_vertex_input_build_kinds(vin, hdr.vin_kinds, vib, &nvib, via, &nvia, vdiv, &ndiv, &pending) ||
            pending.vin_pull != hdr.vin_pull || pending.vin_mask != hdr.vin_mask || pending.vin_dyn != hdr.vin_dyn ||
            memcmp(pending.vin_stride, hdr.vin_stride, sizeof hdr.vin_stride))
            goto replay_fail;
    }
    VkPipelineShaderStageCreateInfo stages[4];
    uint32_t nstages = 2;
    stages[0] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, is_tess ? VK_SHADER_STAGE_TESSELLATION_EVALUATION_BIT : VK_SHADER_STAGE_VERTEX_BIT, VK_NULL_HANDLE, "main", NULL };
    stages[1] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_FRAGMENT_BIT, VK_NULL_HANDLE, "main", NULL };
    if (is_tess) {
        stages[nstages++] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_VERTEX_BIT, VK_NULL_HANDLE, "main", NULL };
        stages[nstages++] = (VkPipelineShaderStageCreateInfo){ VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_TESSELLATION_CONTROL_BIT, VK_NULL_HANDLE, "main", NULL };
    }
    VkPipelineVertexInputDivisorStateCreateInfoKHR vdi = { VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_DIVISOR_STATE_CREATE_INFO_KHR, NULL, ndiv, vdiv };
    VkPipelineVertexInputStateCreateInfo vi = { VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, ndiv ? &vdi : NULL, 0, nvib, vib, nvia, via };
    VkPipelineInputAssemblyStateCreateInfo ia = { VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, NULL, 0,
        is_tess ? VK_PRIMITIVE_TOPOLOGY_PATCH_LIST : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST, VK_FALSE };
    VkPipelineTessellationStateCreateInfo tss = { VK_STRUCTURE_TYPE_PIPELINE_TESSELLATION_STATE_CREATE_INFO, NULL, 0, 1 };
    VkDynamicState dyn[24] = { [2] = VK_DYNAMIC_STATE_CULL_MODE,
        VK_DYNAMIC_STATE_BLEND_CONSTANTS, VK_DYNAMIC_STATE_STENCIL_REFERENCE, VK_DYNAMIC_STATE_DEPTH_BIAS,
        VK_DYNAMIC_STATE_PRIMITIVE_TOPOLOGY, VK_DYNAMIC_STATE_PRIMITIVE_RESTART_ENABLE, VK_DYNAMIC_STATE_FRONT_FACE,
        VK_DYNAMIC_STATE_DEPTH_TEST_ENABLE, VK_DYNAMIC_STATE_DEPTH_WRITE_ENABLE, VK_DYNAMIC_STATE_DEPTH_COMPARE_OP,
        VK_DYNAMIC_STATE_STENCIL_TEST_ENABLE, VK_DYNAMIC_STATE_STENCIL_OP, VK_DYNAMIC_STATE_STENCIL_COMPARE_MASK, VK_DYNAMIC_STATE_STENCIL_WRITE_MASK };
    VkPipelineViewportStateCreateInfo vps = nvmtl_pipeline_viewports(dyn, rt->multi_viewport);
    uint32_t ndyn = pending.has_depth ? (pending.has_stencil ? 16u : 12u) : 9u;
    dyn[ndyn++] = VK_DYNAMIC_STATE_DEPTH_BIAS_ENABLE;
    if (g_dyn3) {
        dyn[ndyn++] = VK_DYNAMIC_STATE_POLYGON_MODE_EXT;
        if (g_provoking) dyn[ndyn++] = VK_DYNAMIC_STATE_PROVOKING_VERTEX_MODE_EXT;
        if (g_clip) dyn[ndyn++] = VK_DYNAMIC_STATE_DEPTH_CLAMP_ENABLE_EXT;
    }
    if (pending.vin_dyn & ~pending.vin_pull) dyn[ndyn++] = VK_DYNAMIC_STATE_VERTEX_INPUT_BINDING_STRIDE;
    if (g_wide) dyn[ndyn++] = VK_DYNAMIC_STATE_LINE_WIDTH;
    if (g_sample_locations && samples > 1) dyn[ndyn++] = VK_DYNAMIC_STATE_SAMPLE_LOCATIONS_EXT;
    VkPipelineDynamicStateCreateInfo dsci = { VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, NULL, 0, ndyn, dyn };
    VkPipelineRasterizationStateCreateInfo rs = { VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, NULL, 0,
        VK_FALSE, rt->discard ? VK_TRUE : VK_FALSE, VK_POLYGON_MODE_FILL, VK_CULL_MODE_NONE, VK_FRONT_FACE_COUNTER_CLOCKWISE, VK_FALSE, 0, 0, 0, 1.0f };
    if (rt->a2one && !g_a2one) goto replay_fail;
    const VkSampleMask samples_on = ~rt->samples_off;
    VkPipelineMultisampleStateCreateInfo ms = { VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, NULL, 0,
        (VkSampleCountFlagBits)(samples > 1 ? samples : 1), VK_FALSE, 0, &samples_on,
        rt->a2c ? VK_TRUE : VK_FALSE, rt->a2one ? VK_TRUE : VK_FALSE };
    nvmtl_sample_pattern default_sample; VkSampleLocationEXT default_vk[8];
    VkPipelineSampleLocationsStateCreateInfoEXT sample_state = { VK_STRUCTURE_TYPE_PIPELINE_SAMPLE_LOCATIONS_STATE_CREATE_INFO_EXT };
    if (g_sample_locations && samples > 1) {
        if (nvmtl_sample_default(samples > 1 ? samples : 1, &default_sample)) goto replay_fail;
        sample_state.sampleLocationsEnable = VK_TRUE;
        sample_state.sampleLocationsInfo = nvmtl_sample_info(&default_sample, default_vk);
        ms.pNext = &sample_state;
    }
    VkPipelineColorBlendAttachmentState cba[NVMTL_NCOL];
    for (uint32_t i = 0; i < rt->ncol; i++) {
        const nvk_blend_state *b = &rt->blend[i];
        cba[i] = rt->cfmt[i]
            ? (VkPipelineColorBlendAttachmentState){ nvmtl_blend_on(rt, i), b->src_rgb, b->dst_rgb, b->op_rgb, b->src_alpha, b->dst_alpha, b->op_alpha, b->write_mask }
            : (VkPipelineColorBlendAttachmentState){ VK_FALSE, VK_BLEND_FACTOR_ONE, VK_BLEND_FACTOR_ZERO, VK_BLEND_OP_ADD,
                                                     VK_BLEND_FACTOR_ONE, VK_BLEND_FACTOR_ZERO, VK_BLEND_OP_ADD, 0 };
    }
    VkPipelineColorBlendStateCreateInfo cb = { VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, NULL, 0,
        rt->logic_op_enabled, rt->logic_op_enabled ? (VkLogicOp)rt->logic_op : VK_LOGIC_OP_COPY,
        rt->ncol, rt->ncol ? cba : NULL, { 0, 0, 0, 0 } };
    VkPipelineDepthStencilStateCreateInfo ds = { VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO, NULL, 0,
        VK_TRUE, VK_TRUE, VK_COMPARE_OP_LESS, VK_FALSE, VK_FALSE, { 0 }, { 0 }, 0.0f, 1.0f };
    const VkPipelineCreateFlags fl_bit = (g_feedback_loop && nvmtl_fbfetch_on() && rt->ncol > 0 && pending.fetch_mask != 0)
        ? VK_PIPELINE_CREATE_COLOR_ATTACHMENT_FEEDBACK_LOOP_BIT_EXT : 0;
    VkPipelineBinaryInfoKHR bin_info = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_INFO_KHR, NULL, nbins, bins };
    VkGraphicsPipelineCreateInfo gp = { VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, &bin_info, fl_bit, nstages, stages,
        &vi, &ia, is_tess ? &tss : NULL, &vps, &rs, &ms, pending.has_depth ? &ds : NULL, &cb, &dsci, pending.layout, pending.rp, 0, VK_NULL_HANDLE, -1 };
    VkResult rc = nvmtl_opaque_CreateGraphicsPipelines(g_dev, VK_NULL_HANDLE, 1, &gp, NULL, &pending.pipe);
    for (uint32_t i = 0; i < nbins; i++) pvkDestroyPipelineBinaryKHR(g_dev, bins[i], NULL);
    if (rc != VK_SUCCESS || !pending.pipe) { nvmtl_failed_pipeline(&pending); return -1; }
    *out = pending;
    return 0;
replay_fail:
    for (uint32_t i = 0; i < nbins; i++) pvkDestroyPipelineBinaryKHR(g_dev, bins[i], NULL);
    nvmtl_failed_pipeline(&pending);
    return -1;
}

int nvmtl_vk_pipeline_create_fmt(const void *vs, size_t vn, const void *fs, size_t fn, int bgra, nvk_pipeline *out)
{ return nvmtl_vk_pipeline_create_depth(vs, vn, fs, fn, bgra, 0, out); }

int nvmtl_vk_pipeline_create(const void *vs, size_t vn, const void *fs, size_t fn, nvk_pipeline *out)
{ return nvmtl_vk_pipeline_create_fmt(vs, vn, fs, fn, 0, out); }

static VkResult nvmtl_sampler_acquire_state(const VkSamplerCreateInfo *info, VkSampler *out)
{
    const int border = info->addressModeU == VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER ||
                       info->addressModeV == VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER ||
                       info->addressModeW == VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
    const int opaque = info->borderColor == VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE ||
                       info->borderColor == VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK;
    const unsigned mask = info->compareEnable ? 0 : ((border && opaque) | ((info->mipLodBias != 0) << 1));
    VkSampler handles[4] = {0};
    for (unsigned k = 0; k <= mask; ++k) {
        if (k & ~mask) continue;
        VkSamplerCreateInfo variant = *info;
        if (k & 1) variant.borderColor = info->borderColor == VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE ?
            VK_BORDER_COLOR_INT_OPAQUE_WHITE : VK_BORDER_COLOR_INT_OPAQUE_BLACK;
        if (k & 2) variant.mipLodBias = 0;
        VkResult result = nvmtl_sampler_acquire(&variant, &handles[k]);
        if (result != VK_SUCCESS) {
            while (k) nvmtl_sampler_release(handles[--k]);
            return result;
        }
    }
    pthread_mutex_lock(&g_sampler_intern_lock);
    nvmtl_sampler_intern_entry *entry = nvmtl_sampler_locked(handles[0]);
    ++entry->owners;
    entry->mask = mask;
    memcpy(entry->twins, handles + 1, sizeof entry->twins);
    pthread_mutex_unlock(&g_sampler_intern_lock);
    *out = handles[0];
    return VK_SUCCESS;
}

int nvmtl_vk_sampler_create(int linear, int repeat, nvk_sampler *out)
{
    if (!out) return -1;
    memset(out, 0, sizeof *out);
    if (nvmtl_vk_init()) return -1;
    VkSamplerAddressMode am = repeat ? VK_SAMPLER_ADDRESS_MODE_REPEAT : VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    VkSamplerCreateInfo sci = { VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO };
    sci.magFilter = sci.minFilter = linear ? VK_FILTER_LINEAR : VK_FILTER_NEAREST;
    sci.mipmapMode = linear ? VK_SAMPLER_MIPMAP_MODE_LINEAR : VK_SAMPLER_MIPMAP_MODE_NEAREST;
    sci.addressModeU = sci.addressModeV = sci.addressModeW = am;
    sci.maxLod = VK_LOD_CLAMP_NONE;
    VkSampler handle = VK_NULL_HANDLE;
    VKCK(nvmtl_sampler_acquire_state(&sci, &handle), "sampler acquire");
    out->s = (void *)handle;
    out->linear = linear; out->repeat = repeat; out->lod_max = VK_LOD_CLAMP_NONE;
    return 0;
}

int nvmtl_vk_sampler_create_desc(const nvmtl_sampler_desc *desc, nvk_sampler *out)
{
    if (!out) return -1;
    nvmtl_sampler_desc d = {0}; if (desc) d = *desc;
    memset(out, 0, sizeof *out);
    if (!desc || nvmtl_vk_init()) return -1;
    const nvmtl_sampler_caps caps = { g_sampler_anisotropy, g_sampler_mirror_clamp, g_lim.maxSamplerAnisotropy };
    VkSamplerCreateInfo sci;
    if (nvmtl_sampler_info(&d, &caps, &sci)) { nvlog("sampler descriptor unsupported or invalid - refused, not substituted"); return -1; }
    VkSamplerReductionModeCreateInfo mode = { VK_STRUCTURE_TYPE_SAMPLER_REDUCTION_MODE_CREATE_INFO, NULL,
        d.reduction == 1 ? VK_SAMPLER_REDUCTION_MODE_MIN : VK_SAMPLER_REDUCTION_MODE_MAX };
    if (d.reduction && !d.compare_function && d.min_filter && d.mag_filter && d.mip_filter == 2) {   // Metal ignores it for every other filter
        if (!g_sampler_minmax) { nvlog("sampler reduction mode unsupported - refused"); return -1; }
        sci.pNext = &mode;
    }
    VkSampler h = VK_NULL_HANDLE;
    VkResult r = nvmtl_sampler_acquire_state(&sci, &h);
    if (r != VK_SUCCESS || h == VK_NULL_HANDLE) { nvlog("vkCreateSampler (full state) -> %d", r); return -1; }
    out->s = (void *)h; out->desc = d; out->full_state = 1; out->lod_min = d.lod_min; out->lod_max = d.lod_max;
    out->linear = d.min_filter || d.mag_filter; out->repeat = d.address_s == 2;
    return 0;
}

void nvmtl_vk_sampler_destroy(nvk_sampler *s)
{
    if (!s || !s->s) return;
    VkSampler handle = (VkSampler)s->s;
    s->s = NULL;
    VkSampler twins[3];
    pthread_mutex_lock(&g_sampler_intern_lock);
    nvmtl_sampler_intern_entry *entry = nvmtl_sampler_locked(handle);
    if (!entry || !entry->owners) {
        pthread_mutex_unlock(&g_sampler_intern_lock);
        nvlog("sampler destroy: no live state");
        return;
    }
    memcpy(twins, entry->twins, sizeof twins);
    if (!--entry->owners) entry->free_ep = nvmtl_ep_now();
    pthread_mutex_unlock(&g_sampler_intern_lock);
    for (unsigned i = 0; i < 3; ++i) nvmtl_sampler_release(twins[i]);
    nvmtl_sampler_release(handle);
}

static void nvmtl_device_pcache_init(void)
{
    if (!g_dev || !pvkCreatePipelineCache) return;
    VkPipelineCacheCreateInfo pci = { VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO, NULL, 0, 0, NULL };
    VkPipelineCache cache = VK_NULL_HANDLE;
    if (pvkCreatePipelineCache(g_dev, &pci, NULL, &cache) == VK_SUCCESS)
        g_device_pcache = cache;
}
static VkPipelineCache nvmtl_device_pcache(void)
{
    if (atomic_load_explicit(&g_state, memory_order_acquire) != 1) return VK_NULL_HANDLE;
    pthread_once(&g_device_pcache_once, nvmtl_device_pcache_init);
    return g_device_pcache;
}

static int nvmtl_vk_compute_pipeline_create_g_ex(const void *cs, size_t n, uint32_t flags,
                                                 const uint8_t pso_key[32], const uint8_t stage_key[32],
                                                 nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len);
static int nvmtl_vk_compute_pipeline_create_g(const void *cs, size_t n, uint32_t flags, nvk_pipeline *out)
{ return nvmtl_vk_compute_pipeline_create_g_ex(cs, n, flags, NULL, NULL, out, NULL, NULL); }
int nvmtl_vk_compute_pipeline_create_cap(const void *cs, size_t n, const uint8_t pso_key[32], const uint8_t stage_key[32],
                                         nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len)
{ return nvmtl_vk_compute_pipeline_create_g_ex(cs, n, 0, pso_key, stage_key, out, out_bin, out_bin_len); }
__attribute__((noinline))
static uint32_t nvmtl_spirv_compute_readonly(const void *code, size_t size)
{
    return nvmtl_spirv_compute_readonly_slots(code, size, NVMTL_NBUF);
}
static int nvmtl_vk_compute_pipeline_create_g_lifetime_body(const void *cs, size_t n, uint32_t flags,
                                                            const uint8_t pso_key[32], const uint8_t stage_key[32],
                                                            nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len, const nvk_pipeline *recover);
static int nvmtl_vk_compute_pipeline_create_g_ex(const void *cs, size_t n, uint32_t flags,
                                                 const uint8_t pso_key[32], const uint8_t stage_key[32],
                                                 nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len)
{
    nvk_pipeline pending = {0};
    int result = nvmtl_vk_compute_pipeline_create_g_lifetime_body(cs, n, flags, pso_key, stage_key, &pending, out_bin, out_bin_len, NULL);
    if (result) { nvmtl_failed_pipeline(&pending); memset(out, 0, sizeof pending); }
    else *(nvk_pipeline *)out = pending;
    return result;
}
/* Threadgroup memory the module uses, laid out as Mesa does it. Mesa checks the size only in debug builds: above the limit it
   writes a size code the GPU does not have, and the threads run past the memory they got. */
static uint64_t nvmtl_spirv_threadgroup_bytes(const void *p, size_t bytes)
{
    const uint32_t *w = (const uint32_t *)p; const size_t nw = bytes / 4;
    if (!p || nw < 5 || w[0] != 0x07230203u || !w[3] || w[3] > (1u << 22)) return 0;
    const uint32_t bound = w[3];
    typedef struct { uint64_t size; uint32_t align, value; uint8_t shared; } id_info;   /* shared: 1 a threadgroup variable, 2 and used */
    id_info *d = (id_info *)calloc(bound, sizeof *d);
    if (!d) return 0;
    int any = 0, body = 0;
    for (size_t i = 5; i < nw; ) {
        const uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu, *o = w + i + 1;
        if (!wc || i + wc > nw) break;
        if (op == 54) { if (!any) break; body = 1; }
        if (body) { for (uint32_t k = 0; k + 1 < wc; k++) if (o[k] < bound && d[o[k]].shared) d[o[k]].shared = 2; }
        else if (op == 20 && wc == 2 && o[0] < bound) d[o[0]].size = d[o[0]].align = 4;                                   /* bool */
        else if ((op == 21 || op == 22) && wc >= 3 && o[0] < bound) d[o[0]].size = d[o[0]].align = (o[1] + 7) / 8;       /* int, float */
        else if ((op == 43 || op == 50) && wc >= 4 && o[1] < bound) d[o[1]].value = o[2];                                 /* constants */
        else if (op == 23 && wc == 4 && o[0] < bound && o[1] < bound) {                                                   /* vector */
            d[o[0]].size = d[o[1]].size * o[2]; d[o[0]].align = d[o[1]].align * (o[2] == 3 ? 4 : o[2]); }
        else if ((op == 24 || op == 28) && wc == 4 && o[0] < bound && o[1] < bound) {                                     /* matrix, array */
            const uint64_t al = d[o[1]].align ? d[o[1]].align : 1, one = (d[o[1]].size + al - 1) / al * al, count = op == 24 ? o[2] : o[2] < bound ? d[o[2]].value : 0;
            d[o[0]].size = count && one > (UINT64_MAX >> 1) / count ? UINT64_MAX >> 1 : one * count; d[o[0]].align = (uint32_t)al; }
        else if (op == 30 && o[0] < bound) {                                                                              /* struct */
            uint64_t at = 0; uint32_t most = 1;
            for (uint32_t k = 1; k + 1 < wc; k++) if (o[k] < bound) { const uint32_t al = d[o[k]].align ? d[o[k]].align : 1; at = (at + al - 1) / al * al + d[o[k]].size; if (al > most) most = al; }
            d[o[0]].size = at; d[o[0]].align = most; }
        else if (op == 32 && wc == 4 && o[0] < bound && o[2] < bound) { d[o[0]].size = d[o[0]].align = 8; d[o[0]].value = o[2]; }   /* pointer: value is what it points to */
        else if (op == 59 && wc >= 4 && o[0] < bound && o[1] < bound && o[2] == 4) { d[o[1]].shared = 1; d[o[1]].value = d[o[0]].value; any = 1; }
        i += wc;
    }
    uint64_t total = 0;
    for (uint32_t k = 0; any && k < bound; k++) if (d[k].shared == 2 && total <= UINT32_MAX) {
        const id_info *t = &d[d[k].value]; const uint64_t al = t->align ? t->align : 1; total = (total + al - 1) / al * al + t->size; }
    free(d);
    return total;
}
// A recovered module borrows the original pipeline's bindings, offset guards and specialization.
static int nvmtl_compute_compatible(const nvk_pipeline *p, const nvk_pipeline *q)
{
    return p->has_heap == q->has_heap && p->table_mode[0] == q->table_mode[0] &&
        p->simd == q->simd && p->lin == q->lin && p->storage16_bias == q->storage16_bias &&
        p->ag_mask == q->ag_mask && p->ag_req == q->ag_req &&
        p->ag_by2[0] == q->ag_by2[0] && p->ag_by4[0] == q->ag_by4[0] &&
        p->compute_readonly_slots == q->compute_readonly_slots &&
        p->stex_hi[0] == q->stex_hi[0] && p->stex_array[0] == q->stex_array[0] &&
        !memcmp(p->levels[0], q->levels[0], sizeof p->levels[0]) &&
        !memcmp(p->twin[0], q->twin[0], sizeof p->twin[0]) &&
        !memcmp(p->tbm[0], q->tbm[0], sizeof p->tbm[0]) &&
        p->bmask_ok == q->bmask_ok && !memcmp(p->bmask, q->bmask, sizeof p->bmask);
}
static int nvmtl_vk_compute_pipeline_create_g_lifetime_body(const void *cs, size_t n, uint32_t flags,
                                                            const uint8_t pso_key[32], const uint8_t stage_key[32],
                                                            nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len, const nvk_pipeline *recover)
{
    const void *const ag_src = cs; const size_t ag_srcn = n; uint32_t ag[NVMTL_AG_INFO];
    const int any = (flags & (NVMTL_AG_ANY2 | NVMTL_AG_ANY1)) != 0;
    NSData *data = nvmtl_address_shader_g(cs, n, flags & 1 ? flags : flags | NVMTL_AG_STARTS, ag); if (!data) return -1;
    if (!(flags & 1) && ag[2]) {
        const unsigned long long k = atomic_fetch_add(&g_ag_untraceable, 1) + 1;
        if (!(k & (k - 1))) nvlog("align guard: %llu compute module(s) built SAFE - a promised access could not be traced to a binding", k);
        data = nvmtl_address_shader_g(cs, n, 1, NULL); if (!data) return -1;
        ag[0] = 0;
    }
    if (nvmtl_vk_init()) return -1;
    const uint64_t shared = nvmtl_spirv_threadgroup_bytes(cs, n);
    uint64_t most = 1024;   /* Mesa reports 48 KB, the GPU hands out powers of two: up to 64 KB works */
    while (most < g_lim.maxComputeSharedMemorySize) most *= 2;
    if (shared > most) {
        nvlog("compute pipeline REFUSED: %llu bytes of threadgroup memory, the device has %llu", (unsigned long long)shared, (unsigned long long)most);
        return -1;
    }
    uint32_t storage16_bias = any ? UINT32_MAX : 0;   // such a module adds the low bits of every descriptor's offset itself
    if (!any && xlate_rebase_storage16_align && g_robust_buffer &&
        g_lim.minStorageBufferOffsetAlignment <= 16 &&
        g_ssbo_align >= 4 && g_ssbo_align <= 16 &&
        nvmtl_spirv_has_16bit_type(data.bytes, data.length)) {
        uint8_t *rebased = NULL; size_t rebased_size = 0; uint32_t mask = 0;
        if (!xlate_rebase_storage16_align(data.bytes, data.length, (uint32_t)g_ssbo_align,
                                          &rebased, &rebased_size, &mask)) {
            data = [NSData dataWithBytes:rebased length:rebased_size];
            if (xlate_free) xlate_free(rebased, rebased_size);
            storage16_bias = mask;
        }
    }
    cs = data.bytes; n = data.length;
    if (ensure_descriptors()) return -1;
    const int uses_heap = nvmtl_spirv_uses_set(cs, n / 4, 2);
    if (uses_heap && (ensure_bindless_heap() || !g_heapSet)) {
        nvlog("vk: compute pipeline REFUSED - the kernel indexes the bindless heap (set 2) and this device has none"); return -1; }
    memset(out, 0, sizeof *out);
    out->has_heap = (uint8_t)(uses_heap ? 1u : 0u);
    out->heap_written = (uint8_t)(uses_heap && nvmtl_spirv_writes_heap(cs, n));
    out->table_mode[0] = nvmtl_table_mode(cs, n, uses_heap);
    out->table_mode[1] = out->has_heap;
    if ((out->table_mode[0] & NVMTL_TABLE_SAMPLERS) && (!uses_heap || !g_heap_sampler_binding)) {
        nvlog("vk: dynamic sampler arrays require the set 2 sampler heap"); return -1; }
    out->compute_readonly_slots = nvmtl_spirv_compute_readonly(ag_src, ag_srcn);
    out->storage16_bias = storage16_bias;
    if (!(flags & 1) && g_ssbo_align <= 4) { out->ag_by2[0] = ag[4]; out->ag_by4[0] = ag[5] & ~storage16_bias; }
    if (!(flags & 1) && ag[0]) {
        if (!(out->ag_src = malloc(ag_srcn))) { nvlog("align guard: out of memory keeping a module's source - pipeline REFUSED"); return -1; }
        memcpy(out->ag_src, ag_src, ag_srcn); out->ag_srcn = ag_srcn; out->ag_mask = ag[0]; out->ag_req = ag[1] >= 8 ? ag[1] : 8;
        atomic_fetch_add(&g_ag_guarded, 1);
    }
    if (!nvmtl_spirv_ok(cs, n, "compute module")) return -1;
    out->simd = (uint8_t)nvmtl_spirv_uses_simd(cs, n);
    out->stex_hi[0] = nvmtl_spirv_stex_hi(cs, n, &out->stex_array[0]);
    nvmtl_spirv_stage_marks(cs, n, out, 0);
    nvmtl_spirv_texel_mask(cs, n, out->tbm[0]); memset(out->tbm[1], 0, sizeof out->tbm[1]);
    out->tbany = (out->tbm[0][0] | out->tbm[0][1] | out->tbm[0][2] | out->tbm[0][3] | out->tbm[0][4] | out->tbm[0][5] | out->tbm[0][6]) != 0;
    out->lin = nvmtl_spirv_has_specid(cs, n / 4, 3);
    out->bmask_ok = (uint32_t)nvmtl_spirv_bmask(cs, n, out->bmask);
    if (recover && !nvmtl_compute_compatible(recover, out)) return -1;
    uint8_t lowered_stage_key[32] = {0};
    if (stage_key) {
        memcpy(lowered_stage_key, stage_key, 32);
    } else {
        nvmtl_fsc_sha256(cs, n, lowered_stage_key);
    }
    int csp1_persisted = 0;
    if (nvmtl_fscache_active() && nvmtl_fsc_global()) {
        /* Persist post-lowered compute SPIR-V keyed by lowered_stage_key for lazy new-TG-size variants on warm start. */
        nvmtl_fsc_t *fsc_g = nvmtl_fsc_global();
        nvmtl_fsc_stats_t fst; memset(&fst, 0, sizeof fst);
        nvmtl_fsc_get_stats(fsc_g, &fst);
        uint8_t csk[32];
        CC_SHA256_CTX sctx; CC_SHA256_Init(&sctx);
        static const char stag[4] = {'C','S','P','1'};
        CC_SHA256_Update(&sctx, stag, 4); CC_SHA256_Update(&sctx, lowered_stage_key, 32);
        CC_SHA256_Final(csk, &sctx);
        int prc = nvmtl_fsc_put(fsc_g, NVMTL_FSC_REC_STAGE_COMPILED, csk, cs, n, NVMTL_FSC_PUT_ASYNC);
        csp1_persisted = (fst.rw_available != 0) && (prc == NVMTL_FSC_OK);
        if (out->ag_mask && out->ag_src && out->ag_srcn) {
            uint8_t agk[32];
            CC_SHA256_CTX actx; CC_SHA256_Init(&actx);
            static const char atag[4] = {'A','G','S','1'};
            CC_SHA256_Update(&actx, atag, 4); CC_SHA256_Update(&actx, lowered_stage_key, 32);
            CC_SHA256_Final(agk, &actx);
            (void)nvmtl_fsc_put(fsc_g, NVMTL_FSC_REC_STAGE_COMPILED, agk, out->ag_src, out->ag_srcn, NVMTL_FSC_PUT_ASYNC);
        }
    }
    if (pso_key) { memcpy(out->pso_key, pso_key, 32); out->has_pso_key = 1; }
    else if (!stage_key) {
        // Built while a program encodes (sampler states, threadgroup lengths, unaligned bindings): the module itself is the key.
        // Without one the code of every threadgroup size was compiled again in every process.
        const uint32_t ubo = nvmtl_table_ubo() ? 1u : 0u;
        CC_SHA256_CTX kctx; CC_SHA256_Init(&kctx);
        CC_SHA256_Update(&kctx, "CSPV1", 5); CC_SHA256_Update(&kctx, lowered_stage_key, 32); CC_SHA256_Update(&kctx, &ubo, sizeof ubo);
        CC_SHA256_Final(out->pso_key, &kctx); out->has_pso_key = 1;
    }
    memcpy(out->stage_key, lowered_stage_key, 32); out->has_stage_key = 1;
    VkShaderModuleCreateInfo smi = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, n, (const uint32_t *)cs };
    VkShaderModule mod = VK_NULL_HANDLE;
    if (!g_maint5 || !csp1_persisted || !stage_key || recover) {
        VKCK(pvkCreateShaderModule(g_dev, &smi, NULL, &mod), "vkCreateShaderModule(compute)");
        out->mod = mod;
        if (recover) return 0;
    }
    VkPipelineLayout sharedPl = VK_NULL_HANDLE;
    VKCK(nvmtl_shared_cmp_layout(out->has_heap, &sharedPl), "vkCreatePipelineLayout(compute)");
    out->layout = (void *)sharedPl; out->shared_layout = 1;
    // No VkPipeline here: the threadgroup size comes with the dispatch, and nvmtl_compute_variant compiles for it. A pipeline
    // of the module's default size was compiled at this place before, as long as the real one, and nothing ever ran it.
    const int want_cap = (out_bin && out_bin_len && g_pipeline_binary) ? 1 : 0;
    if (want_cap) {
        (void)nvmtl_vk_capture_pso_binary(VK_NULL_HANDLE, out, 2u, lowered_stage_key, out_bin, out_bin_len);
    }
    return 0;
}

int nvmtl_vk_replay_compute_pso_binary(const void *blob, size_t blob_len, const uint8_t pso_key[32], nvk_pipeline *out)
{
    if (!g_pipeline_binary || !blob || !out) return -1;
    if (nvmtl_vk_init()) return -1;
    nvmtl_pso_bin_hdr_t hdr;
    VkPipelineBinaryKHR bins[NVMTL_PSO_BIN_MAX_STAGES];
    uint32_t nbins = 0;
    if (nvmtl_vk_unpack_pso_binaries(blob, blob_len, 2u, &hdr, bins, &nbins) != 0) return -1;
    nvk_pipeline pending = {0};
    pending.has_heap = hdr.has_heap & 1u;
    pending.heap_written = hdr.has_tess >> 1 & 1u;
    pending.table_mode[0] = pending.has_heap | (hdr.has_heap & 6u);
    pending.table_mode[1] = pending.has_heap | ((hdr.has_heap >> 2) & 6u);
    pending.simd = hdr.simd;
    pending.compute_readonly_slots = hdr.compute_readonly_slots;
    pending.storage16_bias = hdr.storage16_bias;
    pending.ag_mask = hdr.ag_mask; pending.ag_req = hdr.ag_req; 
    memcpy(pending.ag_by2, hdr.ag_by2, sizeof pending.ag_by2); memcpy(pending.ag_by4, hdr.ag_by4, sizeof pending.ag_by4);
    memcpy(pending.stex_hi, hdr.stex_hi, sizeof pending.stex_hi);
    memcpy(pending.stex_array, hdr.stex_array, sizeof pending.stex_array);
    memcpy(pending.levels, hdr.levels, sizeof pending.levels);
    memcpy(pending.twin, hdr.twin, sizeof pending.twin);
    memcpy(pending.twin_mask, hdr.twin_mask, sizeof pending.twin_mask);
    memcpy(pending.tbm, hdr.tbm, sizeof pending.tbm); pending.tbany = hdr.tbany;
    pending.lin = hdr.lin;
    memcpy(pending.bmask, hdr.bmask, sizeof pending.bmask); pending.bmask_ok = hdr.bmask_ok;
    if (pso_key) { memcpy(pending.pso_key, pso_key, 32); pending.has_pso_key = 1; }
    if (hdr.has_stage_key) { memcpy(pending.stage_key, hdr.stage_key, 32); pending.has_stage_key = 1; }
    if (ensure_descriptors()) goto cmp_replay_fail;
    if (pending.has_heap && (ensure_bindless_heap() || !g_heapSet)) goto cmp_replay_fail;
    VkPipelineLayout sharedPl = VK_NULL_HANDLE;
    if (nvmtl_shared_cmp_layout(pending.has_heap, &sharedPl) != VK_SUCCESS) goto cmp_replay_fail;
    pending.layout = (void *)sharedPl; pending.shared_layout = 1;
    *out = pending;
    return 0;
cmp_replay_fail:
    nvmtl_failed_pipeline(&pending);
    return -1;
}

int nvmtl_vk_tg_reject(const uint32_t l[3], const uint32_t *t, const char *kernel, uint32_t lin)
{
    static _Atomic unsigned zero_n, over_n, lin_n;
    if (!l[0] || !l[1] || !l[2] || (t && (!t[0] || !t[1] || !t[2]))) {
        if (!zero_n++) nvlog("dispatch: zero dimension (%s grid %ux%ux%u tg %ux%ux%u) is a silent no-op, as on Apple - first of its kind in this process",
            kernel ? kernel : "-", t ? t[0] : 0, t ? t[1] : 0, t ? t[2] : 0, l[0], l[1], l[2]);
        return 1;
    }
    if (g_state != 1) return 0;
    const uint32_t *w = g_lim.maxComputeWorkGroupSize;
    if (lin && (l[0] > w[0] || l[1] > w[1] || l[2] > w[2]) && (uint64_t)l[0] * l[1] * l[2] <= g_lim.maxComputeWorkGroupInvocations) {
        if (!lin_n++) nvlog("dispatch: %s threadgroup %ux%ux%u runs LINEARIZED as %ux1x1 (SpecId 3) - over the per-dimension limit %ux%ux%u, inside %u invocations",
            kernel ? kernel : "-", l[0], l[1], l[2], l[0] * l[1] * l[2], w[0], w[1], w[2], g_lim.maxComputeWorkGroupInvocations);
        return 0;
    }
    if (l[0] > w[0] || l[1] > w[1] || l[2] > w[2] || (uint64_t)l[0] * l[1] * l[2] > g_lim.maxComputeWorkGroupInvocations) {
        unsigned n = ++over_n;
        if (n <= 16 || !(n & 1023))
            nvlog("dispatch REFUSED: %s threadgroup %ux%ux%u exceeds the hardware limit %ux%ux%u (%u invocations) - launched, QMD CTA_THREAD_DIMENSION2 (8 bits) wraps and SKEDCHECK16 kills the channel (Xid 13); skipped [%u so far]",
                  kernel ? kernel : "-", l[0], l[1], l[2], w[0], w[1], w[2], g_lim.maxComputeWorkGroupInvocations, n);
        return 1;
    }
    return 0;
}
// Variant creation and retirement for one pipeline share a lock. Spread
// different pipelines across locks so their first dispatches can compile
// concurrently, even when another recording is building a long variant.
static os_unfair_lock *nvmtl_variant_lock(const nvk_pipeline *pipeline)
{
    static os_unfair_lock locks[8];
    return &locks[nvmtl_variant_lock_bucket(pipeline)];
}
static pthread_mutex_t g_ag_lock = PTHREAD_MUTEX_INITIALIZER;
// The SPIR-V a compute pipeline was made from. Pipelines loaded from a cache may have to translate it now.
static NSData *nvmtl_compute_source(const nvk_pipeline *p)
{
    NVMTLComputePipelineState *ps = (__bridge NVMTLComputePipelineState *)p->ag_owner;
    if (!ps) return nil;
    if (ps->_variantSpirv) return ps->_variantSpirv;
    if (ps->_variantMake) return ps->_variantMake();
    NVMTLFunction *fn = ps->_function;
    if (fn && !fn->_isLinked && (nvmtl_fn_must_link(fn) || nvmtl_linked_functions_has_any(ps->_linkedFunctions) || ps->_preloadedLibraries.count)) {
        id linked = nvmtl_link_stage(fn, ps->_linkedFunctions, ps->_preloadedLibraries, NULL);
        fn = [linked isKindOfClass:[NVMTLFunction class]] ? linked : nil;
    }
    return fn && nvmtl_fn_ensure_spirv(fn, NULL) ? fn->_spirv : nil;
}
// Metal takes any offset that is a multiple of the element, 2 bytes for half and 1 for uchar, and MPS uses that.
uint32_t nvmtl_vk_any_offset_unit(const nvk_cmdbuf *c, const nvk_pipeline *p)
{
    const nvmtl_bindtable *t = (const nvmtl_bindtable *)c->table;
    if (!t) return 0;
    if ((p->ag_by2[0] & t->off2[0]) | (p->ag_by2[1] & t->off2[1])) return 1;
    return ((p->ag_by4[0] & t->off4[0]) | (p->ag_by4[1] & t->off4[1])) ? 2 : 0;
}
static nvk_pipeline *nvmtl_any_offset_pick(nvk_pipeline *p, uint32_t unit)
{
    pthread_mutex_lock(&g_ag_lock);
    nvk_pipeline *sp = (nvk_pipeline *)p->ag_safe[unit];
    if (!sp) {
        NSData *src = nvmtl_compute_source(p);
        sp = src.length ? calloc(1, sizeof *sp) : NULL;
        if (sp && nvmtl_vk_compute_pipeline_create_g(src.bytes, src.length, nvmtl_any_offset_flags(unit), sp)) { free(sp); sp = NULL; }
        p->ag_safe[unit] = sp;
        nvlog("align guard: a buffer is bound off a %d-byte boundary - %s", unit == 1 ? 2 : 4, sp ? "this kernel now runs a module that reads any address" : "that module FAILED, such dispatches are SKIPPED");
    }
    pthread_mutex_unlock(&g_ag_lock);
    return sp;
}
static nvk_pipeline *nvmtl_align_guard_pick(nvk_cmdbuf *c, nvk_pipeline *p)
{
    const nvmtl_bindtable *t = (const nvmtl_bindtable *)c->table;
    const uint32_t unit = nvmtl_vk_any_offset_unit(c, p);
    if (unit) {
        nvk_pipeline *any = nvmtl_any_offset_pick(p, unit);
        if (!any) c->offset_refused = 1;
        return any;
    }
    if (!p->ag_mask) return p;
    const uint64_t m = (uint64_t)p->ag_req - 1;
    int bad = -1; uint64_t at = 0;
    _Static_assert(NVMTL_NBUF >= 32, "alignment mask addresses 32 buffers");
    for (uint32_t bits = p->ag_mask; bits; bits &= bits - 1) {
        const uint32_t b = (uint32_t)__builtin_ctz(bits);
        const nvmtl_slot *s = t ? &t->s[0][b] : NULL;
        if (s && s->kind == NVMTL_SLOT_BUF && ((s->address + s->off) & m)) { bad = (int)b; at = s->address + s->off; break; }
    }
    if (bad < 0) return p;
    pthread_mutex_lock(&g_ag_lock);
    nvk_pipeline *sp = (nvk_pipeline *)p->ag_safe[0];
    if (!sp && !p->ag_src && p->has_stage_key && nvmtl_fscache_active() && nvmtl_fsc_global()) {
        uint8_t agk[32];
        CC_SHA256_CTX actx; CC_SHA256_Init(&actx);
        static const char atag[4] = {'A','G','S','1'};
        CC_SHA256_Update(&actx, atag, 4); CC_SHA256_Update(&actx, p->stage_key, 32);
        CC_SHA256_Final(agk, &actx);
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(nvmtl_fsc_global(), NVMTL_FSC_REC_STAGE_COMPILED, agk, &sl)) {
            void *cp = malloc(sl.size);
            if (cp) { memcpy(cp, sl.data, sl.size); p->ag_src = cp; p->ag_srcn = sl.size; }
            nvmtl_fsc_release(&sl);
        }
    }
    if (!sp && !p->ag_src) {
        NSData *src = nvmtl_compute_source(p);
        if (src.length && (p->ag_src = malloc(src.length))) { memcpy(p->ag_src, src.bytes, src.length); p->ag_srcn = src.length; }
    }
    if (!sp && p->ag_src) {
        sp = calloc(1, sizeof *sp);
        if (sp && nvmtl_vk_compute_pipeline_create_g(p->ag_src, p->ag_srcn, 1, sp)) { free(sp); sp = NULL; }
        p->ag_safe[0] = sp;
        nvlog("align guard: buffer %d bound at GPU address %#llx is not %u-aligned - %s", bad, (unsigned long long)at, p->ag_req,
              sp ? "this kernel now runs its SAFE module on such bindings (Apple runs a broken alignment promise exactly)" : "SAFE module FAILED - such dispatches are SKIPPED");
    }
    pthread_mutex_unlock(&g_ag_lock);
    const unsigned long long k = atomic_fetch_add(&g_ag_switched, 1) + 1;
    if (!(k & (k - 1))) nvlog("align guard: %llu dispatch(es) ran a SAFE module (%llu modules guarded)", k, (unsigned long long)atomic_load(&g_ag_guarded));
    return sp;
}
// The module of a pipeline whose CSP1 record is not there: a full store, a lock another process held, a damaged record.
static VkShaderModule nvmtl_compute_remake_module(const nvk_pipeline *p)
{
    NSData *src = nvmtl_compute_source(p);
    nvk_pipeline again = {0};
    VkShaderModule mod = VK_NULL_HANDLE;
    if (src.length && !nvmtl_vk_compute_pipeline_create_g_lifetime_body(src.bytes, src.length, 0, NULL,
            p->has_stage_key ? p->stage_key : NULL, &again, NULL, NULL, p)) {
        mod = (VkShaderModule)again.mod; again.mod = NULL;
    }
    nvmtl_failed_pipeline(&again);
    return mod;
}
static VkPipeline nvmtl_compute_variant(nvk_pipeline *p, const uint32_t l[3])
{
    if (nvmtl_vk_tg_reject(l, NULL, "(variant)", p->lin)) return VK_NULL_HANDLE;
    VkPipeline found = VK_NULL_HANDLE;
    os_unfair_lock *variant_lock = nvmtl_variant_lock(p);
    os_unfair_lock_lock(variant_lock);
    for (uint32_t i = 0; i < p->nvar; i++) if (!memcmp(p->var[i].l, l, sizeof p->var[i].l)) { found = (VkPipeline)p->var[i].pipe; break; }
    os_unfair_lock_unlock(variant_lock);
    if (found) return found;

    const uint32_t *wl = g_lim.maxComputeWorkGroupSize;
    uint32_t sd[4] = { l[0], l[1], l[2], (p->lin && (l[0] > wl[0] || l[1] > wl[1] || l[2] > wl[2])) ? 1u : 0u };
    VkSpecializationMapEntry me[4] = { { 0, 0, 4 }, { 1, 4, 4 }, { 2, 8, 4 }, { 3, 12, 4 } };
    VkSpecializationInfo si = { 4, me, 16, sd };

    nvmtl_fsc_t *fsc = nvmtl_fscache_active() ? nvmtl_fsc_global() : NULL;
    uint8_t cvar_key[32] = {0};
    const int have_cvar_key = (fsc && g_pipeline_binary && p->has_pso_key) ? 1 : 0;
    int replace_cvar = 0;
    if (have_cvar_key) {
        CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
        static const char tag[5] = {'C','V','A','R','1'};
        CC_SHA256_Update(&ctx, tag, 5);
        CC_SHA256_Update(&ctx, p->pso_key, 32);
        CC_SHA256_Update(&ctx, sd, sizeof sd);
        CC_SHA256_Final(cvar_key, &ctx);
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, cvar_key, &sl)) {
            nvmtl_pso_bin_hdr_t hdr;
            VkPipelineBinaryKHR bins[NVMTL_PSO_BIN_MAX_STAGES];
            uint32_t nbins = 0;
            if (nvmtl_vk_unpack_pso_binaries(sl.data, sl.size, 3u, &hdr, bins, &nbins) == 0) {
                VkPipelineBinaryInfoKHR bin_info = { VK_STRUCTURE_TYPE_PIPELINE_BINARY_INFO_KHR, NULL, nbins, bins };
                VkComputePipelineCreateInfo cpi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, &bin_info, 0,
                    { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_COMPUTE_BIT, VK_NULL_HANDLE, "main", &si },
                    (VkPipelineLayout)p->layout, VK_NULL_HANDLE, -1 };
                void *found_raw = NULL;
                VkResult rr = nvmtl_opaque_CreateComputePipelines(g_dev, VK_NULL_HANDLE, 1, &cpi, NULL, &found_raw, hdr.simd);
                found = (VkPipeline)found_raw;
                for (uint32_t i = 0; i < nbins; i++) pvkDestroyPipelineBinaryKHR(g_dev, bins[i], NULL);
                if (rr != VK_SUCCESS) { if (found) pvkDestroyPipeline(g_dev, found, NULL); found = VK_NULL_HANDLE; }
            }
            if (!found) replace_cvar = 1;
            nvmtl_fsc_release(&sl);
        }
    }

    if (!found) {
        NVMTL_COMPILE_OF_PROGRAM;
        VkPipelineCreateFlags2CreateInfoKHR flags2 = { VK_STRUCTURE_TYPE_PIPELINE_CREATE_FLAGS_2_CREATE_INFO_KHR, NULL, VK_PIPELINE_CREATE_2_CAPTURE_DATA_BIT_KHR };
        VkShaderModule own = VK_NULL_HANDLE;
        nvmtl_fsc_slice_t sl = {0};
        if (!p->mod) {
            uint8_t csk[32];
            CC_SHA256_CTX sctx; CC_SHA256_Init(&sctx);
            static const char stag[4] = {'C','S','P','1'};
            CC_SHA256_Update(&sctx, stag, 4); CC_SHA256_Update(&sctx, p->stage_key, 32);
            CC_SHA256_Final(csk, &sctx);
            int hit = p->has_stage_key && fsc && nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, csk, &sl);
            if (hit && (!nvmtl_spirv_ok(sl.data, sl.size, "cached compute module") ||
                        nvmtl_spirv_uses_set(sl.data, sl.size / 4, 2) != p->has_heap)) {
                nvmtl_fsc_release(&sl);
                hit = 0;
            }
            if (!hit && !(own = nvmtl_compute_remake_module(p))) {
                nvlog("vk: compute variant %ux%ux%u: no module in the store and none from the source — this dispatch is SKIPPED", l[0], l[1], l[2]);
                return VK_NULL_HANDLE;   // the pipeline as it is has another threadgroup size
            }
        }
        if (p->mod || own) {
            VkComputePipelineCreateInfo cpi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, have_cvar_key ? (const void *)&flags2 : NULL, 0,
                { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_COMPUTE_BIT, own ? own : (VkShaderModule)p->mod, "main", &si },
                (VkPipelineLayout)p->layout, VK_NULL_HANDLE, -1 };
            void *found_raw = NULL;
            VkResult r = nvmtl_opaque_CreateComputePipelines(g_dev, nvmtl_device_pcache(), 1, &cpi, NULL, &found_raw, p->simd);
            found = (VkPipeline)found_raw;
            if (own) pvkDestroyShaderModule(g_dev, own, NULL);
            if (r != VK_SUCCESS) {
                if (found) pvkDestroyPipeline(g_dev, found, NULL);
                nvlog("vk: compute variant %ux%ux%u -> %d — this dispatch is SKIPPED", l[0], l[1], l[2], r); found = VK_NULL_HANDLE;
            }
        } else {
            {
                VkShaderModuleCreateInfo smi = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, sl.size, (const uint32_t *)sl.data };
                VkShaderModule tmpMod = VK_NULL_HANDLE;
                VkResult mr = g_maint5 ? VK_SUCCESS : pvkCreateShaderModule(g_dev, &smi, NULL, &tmpMod);
                if (mr == VK_SUCCESS) {
                    VkComputePipelineCreateInfo cpi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, have_cvar_key ? (const void *)&flags2 : NULL, 0,
                        { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, tmpMod ? NULL : (const void *)&smi, 0, VK_SHADER_STAGE_COMPUTE_BIT, tmpMod, "main", &si },
                        (VkPipelineLayout)p->layout, VK_NULL_HANDLE, -1 };
                    void *found_raw = NULL;
                    VkResult r = nvmtl_opaque_CreateComputePipelines(g_dev, nvmtl_device_pcache(), 1, &cpi, NULL, &found_raw, nvmtl_spirv_uses_simd(sl.data, sl.size));
                    found = (VkPipeline)found_raw;
                    if (tmpMod) pvkDestroyShaderModule(g_dev, tmpMod, NULL);
                    if (r != VK_SUCCESS) {
                        if (found) pvkDestroyPipeline(g_dev, found, NULL);
                        nvlog("vk: compute variant (lazy CSP1) %ux%ux%u -> %d — this dispatch is SKIPPED", l[0], l[1], l[2], r); found = VK_NULL_HANDLE;
                    }
                }
                nvmtl_fsc_release(&sl);
            }
        }
        if (found && have_cvar_key) {
            uint8_t *bin = NULL; size_t binLen = 0;
            if (nvmtl_vk_capture_pso_binary(found, p, 3u, p->has_stage_key ? p->stage_key : NULL, &bin, &binLen) == 0 && bin && binLen) {
                (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_PSO_BINARY, cvar_key, bin, binLen,
                                    NVMTL_FSC_PUT_ASYNC | (replace_cvar ? NVMTL_FSC_PUT_REPLACE : 0u));
                free(bin);
                nvmtl_rcp_note_group(p, l);
            }
        }
    }

    if (!found) return VK_NULL_HANDLE;
    os_unfair_lock_lock(variant_lock);
    VkPipeline existing = VK_NULL_HANDLE;
    for (uint32_t i = 0; i < p->nvar; i++) if (!memcmp(p->var[i].l, l, sizeof p->var[i].l)) { existing = (VkPipeline)p->var[i].pipe; break; }
    if (existing) {
        os_unfair_lock_unlock(variant_lock);
        pvkDestroyPipeline(g_dev, found, NULL);
        return existing;
    }
    if (p->nvar == p->capvar && p->capvar < NVMTL_NVAR_MAX) {
        uint32_t cap = p->capvar ? p->capvar * 2 : NVMTL_NVAR;
        struct nvmtl_cvar *g = realloc(p->var, cap * sizeof *g);
        if (g) { p->var = g; p->capvar = cap;
            if (cap > NVMTL_NVAR) nvlog("vk: cvar1 one kernel now has %u threadgroup-size variants (table grown to %u)", p->nvar, cap); }
    }
    if (p->nvar < p->capvar) { memcpy(p->var[p->nvar].l, l, sizeof p->var[p->nvar].l); p->var[p->nvar].pipe = found; p->nvar++; }
    else {
        static _Atomic unsigned said;
        if (!atomic_fetch_add_explicit(&said, 1, memory_order_relaxed))
            nvlog("vk: one kernel was dispatched with more than %u threadgroup sizes — variants now leak", p->capvar);
    }
    os_unfair_lock_unlock(variant_lock);
    return found;
}

int nvmtl_vk_cmd_dispatch_sass(nvk_cmdbuf *c,
                               const void *sass, uint32_t sass_len,
                               uint32_t regs, uint32_t smem, uint32_t barriers, uint32_t nparams,
                               const uint32_t threads[3], const uint32_t tg[3])
{
    static int (*hook)(void *, const void *, uint32_t, uint32_t, uint32_t, uint32_t,
                       const uint64_t *, uint32_t, const uint32_t *, const uint32_t *);
    static int looked;
    uint64_t params[16];
    uint32_t grid[3];

    if (!c || !c->cb || !sass || !sass_len) return -1;
    if (nvmtl_vk_vendor() != 0x10de) return -3;     /* NVIDIA machine code: the caller dispatches the SPIR-V instead */
    if (nparams > 16) { nvlog("sass dispatch: %u parameters is more than 16 — REFUSED", nparams); return -2; }

    if (!looked) {

        const char *path = getenv("NVMTL_NVK_DYLIB");
        void *h = dlopen(path && *path ? path : "/Library/GPUBundles/nvmtl/libvulkan_nouveau.dylib",
                         RTLD_NOW | RTLD_LOCAL);
        looked = 1;
        if (!h) nvlog("sass dispatch: cannot open NVK: %s", dlerror());
        else {
            hook = (int (*)(void *, const void *, uint32_t, uint32_t, uint32_t, uint32_t,
                            const uint64_t *, uint32_t, const uint32_t *, const uint32_t *))
                       dlsym(h, "nvmtl_nvk_dispatch_sass_v1");
            nvlog("sass dispatch: NVK hook %s", hook ? "found" : "MISSING — this NVK predates it");
        }
    }
    if (!hook) return -3;

    for (int d = 0; d < 3; d++) {
        if (!tg[d] || !threads[d]) return -4;
        if (threads[d] % tg[d]) {
            nvlog("sass dispatch: %u threads is not a whole number of %u-wide groups on axis %d — "
                  "REFUSED, the SPIR-V path owns the partial tail", threads[d], tg[d], d);
            return -5;
        }
        grid[d] = threads[d] / tg[d];
    }

    if (!c->table) { nvlog("sass dispatch: no bind table"); return -6; }
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    for (uint32_t i = 0; i < nparams; i++) {
        nvmtl_slot *s = &t->s[0][i];
        if (s->kind != NVMTL_SLOT_BUF || !s->address) {
            nvlog("sass dispatch: parameter %u wants a buffer at [[buffer(%u)]] and slot kind is %u "
                  "— REFUSED", i, i, s->kind);
            return -7;
        }
        params[i] = s->address + (uint64_t)s->off;
    }

    /* The native hook bypasses Vulkan binding calls. Even a failed hook may have changed backend state. */
    c->host_copy_untracked = 1;
    int rc = hook(c->cb, sass, sass_len, regs, smem, barriers, params, nparams, tg, grid);
    if (rc) { nvlog("sass dispatch: NVK refused it, rc=%d", rc); return -8; }
    if (nvmtl_trace_on())
        nvtrace("SASS DISPATCH %u B, regs %u, %u param(s) | tg %ux%ux%u grid %ux%ux%u | p0 0x%llx",
                sass_len, regs, nparams, tg[0], tg[1], tg[2], grid[0], grid[1], grid[2],
                nparams ? (unsigned long long)params[0] : 0ull);
    return 0;
}

static VkDescriptorSet nvmtl_compute_set1(nvk_cmdbuf *c, const nvk_pipeline *p, int cached)
{
    const nvmtl_bindtable *t = (const nvmtl_bindtable *)c->table;
    const int set1_tb = p->tbany && (p->tbm[1][0] | p->tbm[1][1] | p->tbm[1][2] | p->tbm[1][3] | p->tbm[1][6]) != 0;
    if (g_empty_set != VK_NULL_HANDLE && (!t || !t->bound_count[1]) && !p->stex_hi[1] && !set1_tb) {
        c->dyn_out[1] = 0;
        c->tab_out[1] = NULL;
        return g_empty_set;
    }
    return cached ? nvmtl_snapshot_set_c(c, 1, p)
                  : nvmtl_snapshot_set_md(c, 1, p->stex_hi[1], p->stex_array[1], p, NULL,
                                          p->tbany ? p->tbm[1] : NULL, VK_NULL_HANDLE, NULL, 0, 1);
}

static inline void nvmtl_cmd_bind_compute_pipeline(nvk_cmdbuf *c, VkPipeline vp)
{
    if (vp && c->compute_pipeline == (void *)vp) return;
    pvkCmdBindPipeline(c->cb, VK_PIPELINE_BIND_POINT_COMPUTE, vp);
    c->compute_pipeline = (void *)vp;
}

void nvmtl_vk_cmd_dispatch_threads(nvk_cmdbuf *c, nvk_pipeline *p, const uint32_t threads[3], const uint32_t tgIn[3])
{
    uint32_t tg[3], groups[3];
    for (int d = 0; d < 3; d++) { if (!tgIn[d] || !threads[d]) return; tg[d] = tgIn[d]; groups[d] = 1 + (threads[d] - 1) / tg[d]; }
    if (!(p = nvmtl_align_guard_pick(c, p))) { c->skipped++; return; }
    VkDescriptorSet s[3];
    s[0] = nvmtl_snapshot_set_c(c, 0, p);
    s[1] = s[0] ? nvmtl_compute_set1(c, p, 1) : VK_NULL_HANDLE;
    s[2] = p->has_heap ? g_heapSet : VK_NULL_HANDLE;
    if (!s[0] || !s[1]) { c->nobind = 1; return; }
    c->nobind = 0;
    /* Prevalidate all active full/tail variants before recording any dispatch so partial edge strips are never dropped. */
    struct {
        VkPipeline vp;
        uint32_t local[3], gc[3], tbase[3], gbase[3];
    } parts[8];
    uint32_t nparts = 0;
    for (uint32_t mask = 0; mask < 8; mask++) {
        uint32_t tails = 0;
        uint32_t local[3], gc[3], tbase[3] = { 0, 0, 0 }, gbase[3] = { 0, 0, 0 }; int nonempty = 1;
        for (int d = 0; d < 3; d++) {
            uint32_t full = threads[d] / tg[d], tail = threads[d] % tg[d];
            tails |= tail;
            local[d] = tg[d]; gc[d] = 0;
            if (!(mask & (1u << d))) gc[d] = full;
            else if (!tail) nonempty = 0;
            else { local[d] = tail; gc[d] = 1; tbase[d] = full * tg[d]; gbase[d] = full; }
            if (!gc[d]) nonempty = 0;
        }
        if (!nonempty) continue;
        VkPipeline vp = nvmtl_compute_variant(p, local);
        if (!vp) {
            c->skipped++;
            nvlog("vk: dispatchThreads %ux%ux%u (tg %ux%ux%u): tail variant %ux%ux%u unavailable — refusing partial dispatch",
                  threads[0], threads[1], threads[2], tg[0], tg[1], tg[2], local[0], local[1], local[2]);
            return;
        }
        parts[nparts].vp = vp;
        memcpy(parts[nparts].local, local, sizeof local);
        memcpy(parts[nparts].gc, gc, sizeof gc);
        memcpy(parts[nparts].tbase, tbase, sizeof tbase);
        memcpy(parts[nparts].gbase, gbase, sizeof gbase);
        nparts++;
        if (!tails) break;
    }
    int bound = 0;
    for (uint32_t pi = 0; pi < nparts; pi++) {
        const uint32_t *local = parts[pi].local, *gc = parts[pi].gc, *tbase = parts[pi].tbase, *gbase = parts[pi].gbase;
        nvmtl_cmd_bind_compute_pipeline(c, parts[pi].vp);
        if (!bound) { pvkCmdBindDescriptorSets(c->cb, VK_PIPELINE_BIND_POINT_COMPUTE, (VkPipelineLayout)p->layout, 0, p->has_heap ? 3 : 2, s, nvmtl_table_ubo() ? 2 : 0, c->dyn_out); bound = 1; }
        // Metal allows any group count per axis; Vulkan caps it (NVK: 0x7fffffff x 65535 x 65535, the width of the QMD
        // grid fields). Geekbench's OpenCL Face Detection dispatched past 65535 on y and NAK's nak_fill_qmd aborted the
        // process. Split into chunks and advance thread_base/threadgroup_base, which the translated kernel adds to
        // GlobalInvocationId/WorkgroupId, so every chunk sees the positions of the whole grid.
        uint32_t cap[3];
        for (int d = 0; d < 3; d++) cap[d] = g_lim.maxComputeWorkGroupCount[d] ? g_lim.maxComputeWorkGroupCount[d] : 65535;
        if ((gc[0] > cap[0] || gc[1] > cap[1] || gc[2] > cap[2])) {
            static int said;
            if (!said++) nvlog("vk: dispatch of %ux%ux%u groups exceeds the device's %ux%ux%u — split into chunks",
                               gc[0], gc[1], gc[2], cap[0], cap[1], cap[2]);
        }
        for (uint32_t z = 0; z < gc[2]; z += cap[2])
        for (uint32_t y = 0; y < gc[1]; y += cap[1])
        for (uint32_t x = 0; x < gc[0]; x += cap[0]) {
            uint32_t off[3] = { x, y, z }, n[3];
            for (int d = 0; d < 3; d++) n[d] = gc[d] - off[d] < cap[d] ? gc[d] - off[d] : cap[d];
            uint32_t pc[21] = { threads[0], threads[1], threads[2],
                                tbase[0] + off[0] * local[0], tbase[1] + off[1] * local[1], tbase[2] + off[2] * local[2],
                                gbase[0] + off[0], gbase[1] + off[1], gbase[2] + off[2], groups[0], groups[1], groups[2],
                                tg[0], tg[1], tg[2], 0, 0, 0, threads[0], threads[1], threads[2] };
            if (c->si_set) memcpy(pc + 15, c->si_region, sizeof c->si_region);
            pvkCmdPushConstants(c->cb, (VkPipelineLayout)p->layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, NVMTL_DISPATCH_PC_BYTES, pc);
            pvkCmdDispatch(c->cb, n[0], n[1], n[2]);
        }
    }
}
void nvmtl_vk_cmd_dispatch_indirect_tg(nvk_cmdbuf *c, nvk_pipeline *p, nvk_buffer *b, size_t off, const uint32_t tgIn[3])
{
    uint32_t tg[3], g[3] = { 0, 0, 0 };
    for (int d = 0; d < 3; d++) { if (!tgIn[d]) return; tg[d] = tgIn[d]; }
    if (!(p = nvmtl_align_guard_pick(c, p))) { c->skipped++; return; }
    VkPipeline vp = nvmtl_compute_variant(p, tg);
    if (!vp) { c->skipped++; return; }
    VkDescriptorSet s[3];
    s[0] = nvmtl_snapshot_set_c(c, 0, p);
    s[1] = s[0] ? nvmtl_compute_set1(c, p, 1) : VK_NULL_HANDLE;
    s[2] = p->has_heap ? g_heapSet : VK_NULL_HANDLE;
    if (!s[0] || !s[1]) { c->nobind = 1; return; }
    c->nobind = 0;
    (void)g;   // the grid is the GPU's to write: never read at record time (it was stale or 0, Eevee's light culling)
    nvmtl_cmd_bind_compute_pipeline(c, vp);
    pvkCmdBindDescriptorSets(c->cb, VK_PIPELINE_BIND_POINT_COMPUTE, (VkPipelineLayout)p->layout, 0, p->has_heap ? 3 : 2, s, nvmtl_table_ubo() ? 2 : 0, c->dyn_out);
    // 0x80000000 | threadgroup size: the shader takes threads_per_grid and threadgroups_per_grid from NumWorkgroups
    // (translator stage_input/kernel_grid.rs), the grid the GPU actually dispatched
    const uint32_t F = 0x80000000u;
    uint32_t pc[21] = { F | tg[0], F | tg[1], F | tg[2], 0, 0, 0, 0, 0, 0, F, F, F, tg[0], tg[1], tg[2], 0, 0, 0, F | tg[0], F | tg[1], F | tg[2] };
    if (c->si_set) memcpy(pc + 15, c->si_region, sizeof c->si_region);
    pvkCmdPushConstants(c->cb, (VkPipelineLayout)p->layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, NVMTL_DISPATCH_PC_BYTES, pc);
    pvkCmdDispatchIndirect(c->cb, (VkBuffer)b->buf, off);
}
int nvmtl_vk_queue_create(nvk_queue *out)
{
    if (nvmtl_vk_init()) return -1;
    memset(out, 0, sizeof *out);
    out->prio_tier = 1u; /* Normal / AboveNormal default */
    VkCommandPoolCreateInfo cpci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, NULL,
        VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, g_qfam };
    VKCK(nvmtl_opaque_CreateCommandPool(g_dev, &cpci, NULL, &out->pool), "vkCreateCommandPool");
    return 0;
}
void nvmtl_vk_queue_set_priority(nvk_queue *q, uint32_t mtl_priority)
{
    if (!q) return;
    __atomic_store_n(&q->prio_tier, nvmtl_mtl_gpu_priority_vk_tier(mtl_priority), __ATOMIC_RELEASE);
}
int nvmtl_vk_global_priority_active(void)
{
    return g_global_prio_active;
}

static long double nvmtl_tick_delta(uint64_t value, uint64_t anchor, unsigned bits)
{
    uint64_t d = value - anchor;
    if (bits < 64) d &= (1ull << bits) - 1;
    if (d & (1ull << (bits - 1))) {
        uint64_t magnitude = bits == 64 ? (~d + 1) : ((1ull << bits) - d);
        return -(long double)magnitude;
    }
    return (long double)d;
}
static int nvmtl_gpu_timing_on(void)
{
    static int on = -1;
    if (on < 0) {
        on = nvmtl_should_enable_gpu_timing(
            NVMTL_RELEASE, getprogname(),
            getenv("NVMTL_GPU_TIMING"), getenv("NVMTL_WS_GPU_ACCOUNTING"));
    }
    return on;
}
__attribute__((visibility("default")))
int nvmtl_vk_gpu_timing_active(void)
{
    return nvmtl_gpu_timing_on();
}
static _Atomic uint64_t g_vk_wake_epoch;
static _Atomic uint64_t g_gpu_clock_next_ns;
static _Atomic int g_gpu_clock_refreshing;
void nvmtl_vk_on_display_wake(void)
{
    atomic_fetch_add_explicit(&g_vk_wake_epoch, 1u, memory_order_release);
    atomic_store_explicit(&g_gpu_clock_next_ns, 0ull, memory_order_release);
    pthread_mutex_lock(&g_gpu_clock_lock);
    g_gpu_clock.valid = 0;
    pthread_mutex_unlock(&g_gpu_clock_lock);
}
void nvmtl_vk_clock_refresh(void)
{
    if (!nvmtl_gpu_timing_on() || g_state != 1 || !pvkGetCalibratedTimestampsEXT || !g_timestamp_bits) return;
    pthread_mutex_lock(&g_gpu_clock_lock);
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (g_gpu_clock.valid && now >= g_gpu_clock.uptime_ns &&
        now - g_gpu_clock.uptime_ns < 1000000000ull) {
        pthread_mutex_unlock(&g_gpu_clock_lock); return;
    }
    nvmtl_gpu_clock best = {0}, previous = {0};
    unsigned advancing = 0;
    VkCalibratedTimestampInfoEXT info = { VK_STRUCTURE_TYPE_CALIBRATED_TIMESTAMP_INFO_EXT, NULL, VK_TIME_DOMAIN_DEVICE_EXT };
    for (unsigned i = 0; i < 3; ++i) {
        uint64_t tick = 0, deviation = UINT64_MAX;
        uint64_t before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        VkResult rc = pvkGetCalibratedTimestampsEXT(g_dev, 1, &info, &tick, &deviation);
        uint64_t after = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (rc != VK_SUCCESS || after < before || after - before > 2000000ull || deviation > 1000000ull) break;
        uint64_t error = (after - before + 1) / 2 + deviation;
        if (error > 1000000ull) break;
        nvmtl_gpu_clock sample = { tick, before + (after-before)/2, error,
                                  g_timestamp_bits, g_lim.timestampPeriod, 1 };
        if (previous.valid) {
            long double elapsed = nvmtl_tick_delta(tick, previous.gpu_tick, g_timestamp_bits) * sample.period_ns;
            long double host = (long double)sample.uptime_ns - previous.uptime_ns;
            long double tolerance = (long double)error + previous.uncertainty_ns + 2000;
            if (elapsed <= 0 || fabsl(elapsed - host) > tolerance) break;
            ++advancing;
        }
        previous = sample;
        if (!best.valid || error < best.uncertainty_ns) best = sample;
    }
    g_gpu_clock = advancing == 2 ? best : (nvmtl_gpu_clock){0};
    atomic_store_explicit(&g_gpu_clock_next_ns, now + 1000000000ull, memory_order_release);
    pthread_mutex_unlock(&g_gpu_clock_lock);
}
void nvmtl_vk_clock_refresh_async(void)
{
    if (!nvmtl_gpu_timing_on() || atomic_load_explicit(&g_state, memory_order_acquire) != 1 ||
        !pvkGetCalibratedTimestampsEXT || !g_timestamp_bits) return;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW_APPROX);
    const uint64_t next = atomic_load_explicit(&g_gpu_clock_next_ns, memory_order_relaxed);
    if (next && now < next) return;
    if (atomic_exchange_explicit(&g_gpu_clock_refreshing, 1, memory_order_acq_rel) != 0) return;
    static dispatch_once_t once;
    static dispatch_queue_t q;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.nvmtl.clock",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    dispatch_async(q, ^{
        nvmtl_vk_clock_refresh();
        atomic_store_explicit(&g_gpu_clock_refreshing, 0, memory_order_release);
    });
}
static nvmtl_gpu_clock nvmtl_clock_snapshot(void)
{
    pthread_mutex_lock(&g_gpu_clock_lock);
    nvmtl_gpu_clock clock = g_gpu_clock;
    pthread_mutex_unlock(&g_gpu_clock_lock);
    return clock;
}
int nvmtl_vk_interval_seconds(const nvmtl_gpu_interval *t, double *start, double *end)
{
    if (start) *start = 0;
    if (end) *end = 0;
    if (!t || !t->valid || !t->clock.valid || !t->clock.valid_bits || t->clock.valid_bits > 64) return -1;
    long double a = (long double)t->clock.uptime_ns +
        nvmtl_tick_delta(t->start_tick, t->clock.gpu_tick, t->clock.valid_bits) * t->clock.period_ns;
    long double b = (long double)t->clock.uptime_ns +
        nvmtl_tick_delta(t->end_tick, t->clock.gpu_tick, t->clock.valid_bits) * t->clock.period_ns;
    long double error = t->clock.uncertainty_ns;
    if (!isfinite(a) || !isfinite(b) || a <= 0 || b < a) return -1;
    const long double lo = (long double)t->host_before_ns - error, hi = (long double)t->host_after_ns + error, dur = b - a;
    if (a < lo || b > hi) {
        if (dur > hi - lo) return -1;
        if (b > hi) { b = hi; a = b - dur; }
        if (a < lo) { a = lo; b = a + dur; }
    }
    if (start) *start = (double)(a / 1e9L);
    if (end) *end = (double)(b / 1e9L);
    return 0;
}
#define NVMTL_FPOOL_MAX 128
static VkFence g_fpool[NVMTL_FPOOL_MAX]; static unsigned g_nfpool;
static pthread_mutex_t g_fpool_lock = PTHREAD_MUTEX_INITIALIZER;
static VkResult nvmtl_fpool_pop(VkFence *out) {
    VkFence f = VK_NULL_HANDLE;
    pthread_mutex_lock(&g_fpool_lock);
    if (g_nfpool) f = g_fpool[--g_nfpool];
    pthread_mutex_unlock(&g_fpool_lock);
    if (f != VK_NULL_HANDLE) {
        if (pvkResetFences(g_dev, 1, &f) == VK_SUCCESS) { *out = f; return VK_SUCCESS; }
        pvkDestroyFence(g_dev, f, NULL);
    }
    VkFenceCreateInfo fci = { VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
    return pvkCreateFence(g_dev, &fci, NULL, out);
}
static void nvmtl_fpool_push(VkFence f) {
    if (f == VK_NULL_HANDLE) return;
    int kept = 0;
    pthread_mutex_lock(&g_fpool_lock);
    if (g_nfpool < NVMTL_FPOOL_MAX) { g_fpool[g_nfpool++] = f; kept = 1; }
    pthread_mutex_unlock(&g_fpool_lock);
    if (!kept) pvkDestroyFence(g_dev, f, NULL);
}
#define NVMTL_TSPOOL_MAX 256
static VkQueryPool g_tspool[NVMTL_TSPOOL_MAX]; static unsigned g_ntspool; static pthread_mutex_t g_tspool_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned nvmtl_tspool_cap(void) {
    static int cap = -1;
    if (cap < 0) { const char *e = getenv("NVMTL_TSPOOL_KEEP"); int v = e ? atoi(e) : NVMTL_TSPOOL_MAX;
        cap = v < 0 ? 0 : v > NVMTL_TSPOOL_MAX ? NVMTL_TSPOOL_MAX : v;
        nvlog("vk: timing query pools recycled (keep <= %d, NVMTL_TSPOOL_KEEP=%s) - one mapped allocation per pool, not per command buffer", cap, e ? e : "unset"); }
    return (unsigned)cap;
}
static VkQueryPool nvmtl_tspool_pop(void) {
    VkQueryPool q = VK_NULL_HANDLE;
    if (!nvmtl_tspool_cap()) return q;
    pthread_mutex_lock(&g_tspool_lock); if (g_ntspool) q = g_tspool[--g_ntspool]; pthread_mutex_unlock(&g_tspool_lock);
    return q;
}
static void nvmtl_tspool_push(VkQueryPool q) {
    int kept = 0;
    pthread_mutex_lock(&g_tspool_lock);
    if (g_ntspool < nvmtl_tspool_cap()) { g_tspool[g_ntspool++] = q; kept = 1; }
    pthread_mutex_unlock(&g_tspool_lock);
    if (!kept) pvkDestroyQueryPool(g_dev, q, NULL);
}
void nvmtl_vk_keep_pool_drain(void)
{
    if (g_state != 1) return;
    nvmtl_keep_ctx pools[NVMTL_KEEP];
    unsigned np = 0;
    nvmtl_address_page *pages[NVMTL_KEEP];
    unsigned npg = 0;
    pthread_mutex_lock(&g_keep_lock);
    if (g_keep_npool) {
        np = g_keep_npool;
        memcpy(pools, g_keep_pool, np * sizeof pools[0]);
        g_keep_npool = 0;
    }
    if (g_keep_npage) {
        npg = g_keep_npage;
        memcpy(pages, g_keep_page, npg * sizeof pages[0]);
        g_keep_npage = 0;
    }
    pthread_mutex_unlock(&g_keep_lock);
    for (unsigned i = 0; i < np; i++) {
        nvmtl_dpool_destroy(pools[i].dpool);
        free(pools[i].table);
        if (pools[i].cb && pools[i].pool) pvkFreeCommandBuffers(g_dev, pools[i].pool, 1, &pools[i].cb);
        if (pools[i].pool) pvkDestroyCommandPool(g_dev, pools[i].pool, NULL);
    }
    for (unsigned i = 0; i < npg; i++) {
        if (pages[i]) { nvmtl_vk_buffer_destroy(&pages[i]->buffer); free(pages[i]); }
    }
    VkQueryPool tsp[NVMTL_TSPOOL_MAX];
    unsigned nts = 0;
    pthread_mutex_lock(&g_tspool_lock);
    if (g_ntspool) {
        nts = g_ntspool;
        memcpy(tsp, g_tspool, nts * sizeof tsp[0]);
        g_ntspool = 0;
    }
    pthread_mutex_unlock(&g_tspool_lock);
    for (unsigned i = 0; i < nts; i++) pvkDestroyQueryPool(g_dev, tsp[i], NULL);
    VkFence fp[NVMTL_FPOOL_MAX];
    unsigned nf = 0;
    pthread_mutex_lock(&g_fpool_lock);
    if (g_nfpool) {
        nf = g_nfpool;
        memcpy(fp, g_fpool, nf * sizeof fp[0]);
        g_nfpool = 0;
    }
    pthread_mutex_unlock(&g_fpool_lock);
    for (unsigned i = 0; i < nf; i++) pvkDestroyFence(g_dev, fp[i], NULL);
    nvmtl_dpool *bdp[NVMTL_BULK_DPOOL_KEEP];
    unsigned nbd = 0;
    pthread_mutex_lock(&g_bulk_dpool_lock);
    if (g_nbulk_dpools) {
        nbd = g_nbulk_dpools;
        memcpy(bdp, g_bulk_dpools, nbd * sizeof bdp[0]);
        g_nbulk_dpools = 0;
    }
    pthread_mutex_unlock(&g_bulk_dpool_lock);
    for (unsigned i = 0; i < nbd; i++) nvmtl_dpool_destroy(bdp[i]);
}
// Every caller of nvmtl_vk_cmd_begin sees only -1, and the queue's nil for WindowServer used to carry no cause. The
// reason is logged here with the Vulkan result where there is one. One call site per cause: nvlog throttles by format.
static int nvmtl_cmd_refused(nvmtl_refusal why, int vkresult)
{
    switch (why) {
    case NVMTL_REFUSE_BACKEND_DOWN: nvlog("vk: command buffer refused in %s: " NVMTL_REFUSE_TEXT_BACKEND_DOWN, getprogname()); break;
    case NVMTL_REFUSE_POOL:  nvlog("vk: command buffer refused in %s: " NVMTL_REFUSE_TEXT_POOL " (VkResult %d)", getprogname(), vkresult); break;
    case NVMTL_REFUSE_ALLOC: nvlog("vk: command buffer refused in %s: " NVMTL_REFUSE_TEXT_ALLOC " (VkResult %d)", getprogname(), vkresult); break;
    case NVMTL_REFUSE_BEGIN: nvlog("vk: command buffer refused in %s: " NVMTL_REFUSE_TEXT_BEGIN " (VkResult %d)", getprogname(), vkresult); break;
    default: break;
    }
    return -1;
}
int nvmtl_vk_cmd_begin(nvk_queue *q, nvk_cmdbuf *out)
{
    if (nvmtl_vk_init()) return nvmtl_cmd_refused(NVMTL_REFUSE_BACKEND_DOWN, 0);
    const uint64_t b0 = nvmtl_perf_now();
    memset(out, 0, sizeof *out);
    out->prio_tier = q ? (uint8_t)__atomic_load_n(&q->prio_tier, __ATOMIC_ACQUIRE) : 1u;
    nvmtl_keep_ctx ctx = nvmtl_keep_pool_pop();
    VkCommandPool pool = ctx.pool;
    VkCommandBuffer cb = ctx.cb;
    VkCommandPoolCreateInfo cpci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, NULL,
        VK_COMMAND_POOL_CREATE_TRANSIENT_BIT, g_qfam };
    VkResult result = VK_SUCCESS;
    if (pool != VK_NULL_HANDLE) {
        result = pvkResetCommandPool(g_dev, pool, ctx.heavy ? VK_COMMAND_POOL_RESET_RELEASE_RESOURCES_BIT : 0);
        if (result != VK_SUCCESS) {
            if (cb) pvkFreeCommandBuffers(g_dev, pool, 1, &cb);
            pvkDestroyCommandPool(g_dev, pool, NULL);
            pool = VK_NULL_HANDLE; cb = VK_NULL_HANDLE;
            result = pvkCreateCommandPool(g_dev, &cpci, NULL, &pool);
        }
    } else {
        result = pvkCreateCommandPool(g_dev, &cpci, NULL, &pool);
    }
    if (result != VK_SUCCESS) {
        nvmtl_dpool_destroy(ctx.dpool);
        free(ctx.table);
        nvlog("vk: recording pool creation -> %d", result);
        return nvmtl_cmd_refused(NVMTL_REFUSE_POOL, result);
    }
    out->pool = pool;
    out->pooled_table = ctx.table;
    out->local_dpool = ctx.dpool;
    if (cb != VK_NULL_HANDLE) {
        out->cb = cb;
    } else {
        VkCommandBufferAllocateInfo ai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, NULL, pool,
            VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1 };
        result = nvmtl_opaque_AllocateCommandBuffers(g_dev, &ai, &out->cb);
        if (result != VK_SUCCESS) {
            nvmtl_dpool_destroy(out->local_dpool);
            free(out->pooled_table);
            pvkDestroyCommandPool(g_dev, pool, NULL);
            memset(out, 0, sizeof *out);
            return nvmtl_cmd_refused(NVMTL_REFUSE_ALLOC, result);
        }
    }
    VkCommandBufferBeginInfo bi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, NULL,
        VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT, NULL };
    result = pvkBeginCommandBuffer(out->cb, &bi);
    if (result != VK_SUCCESS) {
        nvmtl_dpool_destroy(out->local_dpool);
        free(out->pooled_table);
        pvkDestroyCommandPool(g_dev, pool, NULL);
        memset(out, 0, sizeof *out);
        return nvmtl_cmd_refused(NVMTL_REFUSE_BEGIN, result);
    }
    /* On Intel single-queue g_queue, every CB ends with ALL_COMMANDS -> HOST | ALL_COMMANDS (r61),
     * so a second leading ALL_COMMANDS -> ALL_COMMANDS barrier here is a duplicate PIPE_CONTROL stall.
     * Opt back in via NVMTL_XE_CB_BARRIER=1 if debugging inter-CB ordering. */
    static int cbb = -1;
    if (cbb < 0) { const char *e = getenv("NVMTL_XE_CB_BARRIER"); cbb = nvmtl_vk_vendor() == 0x8086 && (e && e[0] == '1'); }
    if (cbb) {
        VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT,
                               VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT };
        pvkCmdPipelineBarrier(out->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    }
    if (nvmtl_gpu_timing_on() && pvkGetCalibratedTimestampsEXT && g_timestamp_bits) {
        VkQueryPoolCreateInfo qi = { VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, NULL, 0, VK_QUERY_TYPE_TIMESTAMP, 2, 0 };
        VkQueryPool timing = nvmtl_tspool_pop();
        if (timing != VK_NULL_HANDLE || pvkCreateQueryPool(g_dev, &qi, NULL, &timing) == VK_SUCCESS) {
            out->timing_pool = timing;
            pvkCmdResetQueryPool(out->cb, timing, 0, 2);
            pvkCmdWriteTimestamp(out->cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, timing, 0);
        }
    }
    g_cmd_begun++;
    nvmtl_perf_note(NVP_BEGIN, b0, 0);
    return 0;
}

/* An encoder goes on in `d`, a command buffer just begun, with everything it had set in `s`: bindings, and the state that
   the encoder does not set again when its pass resumes. Nothing may be parked in `s`. */
int nvmtl_vk_cmd_carry(nvk_cmdbuf *d, const nvk_cmdbuf *s)
{
    const nvmtl_bindtable *from = (const nvmtl_bindtable *)s->table;
    if (from) {
        nvmtl_bindtable *t = calloc(1, sizeof *t);
        if (!t) return -1;
        free(d->table); free(d->pooled_table);
        d->table = t; d->pooled_table = NULL;
        for (int k = 0; k < 2; k++) {
            memcpy(t->s[k], from->s[k], from->used[k] * sizeof(nvmtl_slot));
            t->used[k] = from->used[k]; t->bound_count[k] = from->bound_count[k];
            t->off2[k] = from->off2[k]; t->off4[k] = from->off4[k];
            for (uint32_t b = NVMTL_NBUF; b < NVMTL_NBUF + NVMTL_NTEX; b++) t->s[k][b].size = 0;   /* cached in the old table */
            t->last_heap[k] = UINT8_MAX; t->dirty[k] = 1;
            memset(t->chg[k], 0xff, sizeof t->chg[k]);
        }
        memcpy(t->cube_mask, from->cube_mask, sizeof t->cube_mask);
        memcpy(t->enc_tex, from->enc_tex, sizeof t->enc_tex);
    }
    d->depth_view = s->depth_view;
    d->heap_writes = s->heap_writes;
    memcpy(d->si_region, s->si_region, sizeof d->si_region); d->si_set = s->si_set;
    d->skip_group = s->skip_group; d->restart_off = s->restart_off;
    d->sample_pattern = s->sample_pattern;
    d->host_copy_untracked = 1;
    if (s->blend_color_set) nvmtl_vk_cmd_set_blend_color(d, s->blend_rgba);
    if (s->line_width_set) nvmtl_vk_cmd_set_line_width(d, s->line_width_px);
    if (s->poly_set) (void)nvmtl_vk_cmd_set_polygon_mode(d, s->poly_line);
    if (s->provoking_set) nvmtl_vk_cmd_set_provoking_last(d, s->provoking_last);
    if (s->depth_clip_set) (void)nvmtl_vk_cmd_set_depth_clip(d, s->depth_clip_val);
    if (s->depth_bias_set) nvmtl_vk_cmd_set_depth_bias(d, s->db_const, s->db_slope, s->db_clamp);
    if (s->stencil_ref_set) nvmtl_vk_cmd_set_stencil_ref(d, s->st_ref[0], s->st_ref[1]);
    return 0;
}

static pthread_mutex_t g_rpv_lock = PTHREAD_MUTEX_INITIALIZER;
static void *nvmtl_rp_variant_ex(nvk_pipeline *p, uint32_t load, uint32_t load_dontcare,
                                 uint32_t store_discard, int force_general, uint32_t was)
{
    uint32_t cf[NVMTL_NCOL], rmask, ncol = nvmtl_rt_shape(p, cf, &rmask), keep = 0;
    for (uint32_t i = 0; i < ncol; i++) if (cf[i]) keep |= NVMTL_LOAD_COLOUR(i);
    if (p->has_depth) keep |= NVMTL_LOAD_DEPTH | (p->has_stencil ? NVMTL_LOAD_STENCIL : 0u);
    load &= keep;
    load_dontcare &= keep & ~load;
    store_discard &= keep;
    {
        static uint32_t seenmrt, seenany;
        if (ncol >= 2 && !(__atomic_fetch_or(&seenmrt, 1u << ncol, __ATOMIC_RELAXED) & (1u << ncol)))
            nvlog("vk: apps2 MRT PASS: %u colour slots (load 0x%x of 0x%x possible, depth %d, stencil %u, samples %u, resolve 0x%x)",
                  ncol, load, keep, p->has_depth, p->has_stencil, p->samples, rmask);
        if (!__atomic_fetch_or(&seenany, 1u, __ATOMIC_RELAXED))
            nvlog("vk: apps2 pass-shape instrument LIVE (first pass: %u colour slot(s), depth %d) — a run with no "
                  "'MRT PASS' line above therefore MEASURED that every render pass in this process had one colour slot",
                  ncol, p->has_depth);
    }
    if (!load_dontcare && !store_discard && !force_general) {
        if (!load) return p->rp;
        if (load < 4u) {
            void *fast = __atomic_load_n(&p->rpv[load], __ATOMIC_ACQUIRE);
            if (fast) return fast;
        }
        pthread_mutex_lock(&g_rpv_lock);
        int legacy = load < 4u;
        void *rp = legacy ? __atomic_load_n(&p->rpv[load], __ATOMIC_RELAXED) : NULL;
        for (uint32_t i = 0; !legacy && i < p->nrpx; i++) if (p->rpxk[i] == load) { rp = p->rpx[i]; break; }
        if (!rp && !legacy && p->nrpx >= p->crpx && p->crpx < NVMTL_RPX_MAX) {
            uint32_t cap = p->crpx ? p->crpx * 2u : NVMTL_RPX_GROW;
            if (cap > NVMTL_RPX_MAX) cap = NVMTL_RPX_MAX;
            void **gx = (void **)realloc(p->rpx, cap * sizeof *gx);
            if (gx) { p->rpx = gx; uint32_t *gk = (uint32_t *)realloc(p->rpxk, cap * sizeof *gk); if (gk) { p->rpxk = gk; p->crpx = cap; } }
        }
        if (!rp && !legacy && p->nrpx >= p->crpx)
            nvlog("vk: apps2 load variant 0x%x on pipeline %p: rpx holds %u of a DERIVED ceiling of %u and did not grow — "
                  "pass refused",
                  load, (void *)p, p->crpx, NVMTL_RPX_MAX);
        else if (!rp) {
            VkRenderPass made = VK_NULL_HANDLE;
            VkResult r = p->shared_rp ? nvmtl_shared_render_pass(p, load, &made) : nvmtl_make_render_pass(p, load, &made);
            if (r == VK_SUCCESS && legacy) {
                rp = (void *)made;
                __atomic_store_n(&p->rpv[load], rp, __ATOMIC_RELEASE);
                nvlog("vk: G11 load-action render pass variant %u made (%u colour slot(s), colour %s, depth %s)", load, ncol, (load & 1u) ? "LOAD" : "clear", (load & 2u) ? "LOAD" : "clear");
            } else if (r == VK_SUCCESS) {
                rp = (void *)made; p->rpxk[p->nrpx] = load; p->rpx[p->nrpx++] = rp;
                nvlog("vk: apps2 load variant 0x%x made (%u colour slot(s), stencil %s)", load, ncol, (load & NVMTL_LOAD_STENCIL) ? "LOAD" : "clear");
            } else if (legacy) nvlog("vk: G11 vkCreateRenderPass(variant %u) -> %d — pass refused", load, r);
            else nvlog("vk: apps2 vkCreateRenderPass(variant 0x%x) -> %d — pass refused", load, r);
        }
        pthread_mutex_unlock(&g_rpv_lock);
        if (rp && (load & 1u) && was != VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL && was != VK_IMAGE_LAYOUT_UNDEFINED) {
            static int said; if (!said++) nvlog("vk: G11 a Load pass began on an image resting in layout %u (declared TRANSFER_SRC)", was);
        }
        return rp;
    }
    VkRenderPass made = VK_NULL_HANDLE;
    if (nvmtl_shared_render_pass_ex(p, load, load_dontcare, store_discard, force_general, &made) == VK_SUCCESS)
        return (void *)made;
    return NULL;
}

int nvmtl_vk_cmd_begin_render_ex(nvk_cmdbuf *c, nvk_image *img, nvk_pipeline *p, const double clear[4], uint32_t load)
{ return nvmtl_vk_cmd_begin_render_ms(c, img, p, clear, load, NULL); }
static void nvmtl_clear_colour(VkClearColorValue *cv, uint32_t fmt, const double c[4])
{
    int kind = 0; double lo = 0, hi[4] = { 0, 0, 0, 0 }, m = 0;
    switch (fmt) {
        case VK_FORMAT_R8_UINT: case VK_FORMAT_R8G8_UINT: case VK_FORMAT_R8G8B8A8_UINT: case VK_FORMAT_B8G8R8A8_UINT: kind = 1; m = 255; break;
        case VK_FORMAT_R16_UINT: case VK_FORMAT_R16G16_UINT: case VK_FORMAT_R16G16B16A16_UINT: kind = 1; m = 65535; break;
        case VK_FORMAT_R32_UINT: case VK_FORMAT_R32G32_UINT: case VK_FORMAT_R32G32B32A32_UINT: kind = 1; m = 4294967295.0; break;
        case VK_FORMAT_A2B10G10R10_UINT_PACK32: case VK_FORMAT_A2R10G10B10_UINT_PACK32: kind = 1; m = -1; break;
        case VK_FORMAT_R8_SINT: case VK_FORMAT_R8G8_SINT: case VK_FORMAT_R8G8B8A8_SINT: kind = 2; m = 127; break;
        case VK_FORMAT_R16_SINT: case VK_FORMAT_R16G16_SINT: case VK_FORMAT_R16G16B16A16_SINT: kind = 2; m = 32767; break;
        case VK_FORMAT_R32_SINT: case VK_FORMAT_R32G32_SINT: case VK_FORMAT_R32G32B32A32_SINT: kind = 2; m = 2147483647.0; break;
        default: for (int i = 0; i < 4; i++) cv->float32[i] = (float)c[i]; return;
    }
    for (int i = 0; i < 4; i++) hi[i] = m < 0 ? (i == 3 ? 3 : 1023) : m;
    for (int i = 0; i < 4; i++) {
        double v = c[i];
        if (kind == 1) { lo = 0; v = v < lo ? lo : v > hi[i] ? hi[i] : v; cv->uint32[i] = (uint32_t)v; }
        else { lo = -hi[i] - 1; v = v < lo ? lo : v > hi[i] ? hi[i] : v; cv->int32[i] = (int32_t)v; }
    }
}

#define NVMTL_FB_MAX_VIEWS (2 * NVMTL_NCOL + 2)
typedef struct {
    VkFramebuffer fb;
    VkRenderPass rp;
    uint32_t w, h, layers, nviews;
    VkImageView views[NVMTL_FB_MAX_VIEWS];
    uint64_t hash, lru;
    _Atomic uint32_t refs;
} nvmtl_fb_node;
typedef struct {
    VkRenderPass rp;
    uint32_t w, h, layers, nviews;
    const VkImageView *views;
} nvmtl_fb_key;
static pthread_mutex_t g_fb_cache_lock = PTHREAD_MUTEX_INITIALIZER;
static nvmtl_fb_ht g_fb_ht;
static uint64_t g_fb_cache_lru;
static _Atomic uint64_t g_fb_cache_hits;
static _Atomic uint64_t g_fb_cache_misses;
static int nvmtl_fb_cache_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_NO_FB_CACHE"); on = !(e && *e && e[0] != '0'); }
    return on;
}
static uint64_t nvmtl_fb_hash(VkRenderPass rp, uint32_t w, uint32_t h, uint32_t layers, uint32_t nviews, const VkImageView *views)
{
    uint64_t x = 14695981039346656037ull;
    x ^= (uint64_t)(uintptr_t)rp; x *= 1099511628211ull;
    x ^= ((uint64_t)w << 32) | h; x *= 1099511628211ull;
    x ^= ((uint64_t)layers << 16) | nviews; x *= 1099511628211ull;
    for (uint32_t i = 0; i < nviews; i++) { x ^= (uint64_t)(uintptr_t)views[i]; x *= 1099511628211ull; }
    return x;
}
static int nvmtl_fb_node_match(const void *pnode, const void *pctx)
{
    const nvmtl_fb_node *e = (const nvmtl_fb_node *)pnode;
    const nvmtl_fb_key *k = (const nvmtl_fb_key *)pctx;
    return e->rp == k->rp && e->w == k->w && e->h == k->h && e->layers == k->layers && e->nviews == k->nviews
        && (!k->nviews || !memcmp(e->views, k->views, k->nviews * sizeof(VkImageView)));
}
static uint64_t nvmtl_fb_node_lru(const void *pnode)
{
    return ((const nvmtl_fb_node *)pnode)->lru;
}
static int nvmtl_fb_cmd_retain(nvk_cmdbuf *c, nvmtl_fb_node *node)
{
    if (c->nfb_ref == c->capfb_ref) {
        unsigned cap = c->capfb_ref ? c->capfb_ref * 2 : 16;
        void **grown = (void **)realloc(c->fb_refs, cap * sizeof *grown);
        if (grown) { c->fb_refs = grown; c->capfb_ref = cap; }
    }
    if (c->nfb_ref < c->capfb_ref) { c->fb_refs[c->nfb_ref++] = node; return 0; }
    return -1;
}
static void nvmtl_fb_node_free(nvmtl_fb_node *node)
{
    if (!node) return;
    if (node->fb && g_dev) pvkDestroyFramebuffer(g_dev, node->fb, NULL);
    free(node);
}
static void nvmtl_fb_cache_release_batch(void **refs, unsigned n)
{
    if (!refs || !n) return;
    for (unsigned i = 0; i < n; i++) {
        nvmtl_fb_node *node = (nvmtl_fb_node *)refs[i];
        if (!node) continue;
        if (atomic_fetch_sub_explicit(&node->refs, 1u, memory_order_acq_rel) == 1u) {
            nvmtl_fb_node_free(node);
        }
    }
}
static void nvmtl_fb_cache_invalidate_view(VkImageView view)
{
    if (!view) return;
    nvmtl_fb_node *dead[NVMTL_FB_CACHE_MAX];
    unsigned ndead = 0;
    pthread_mutex_lock(&g_fb_cache_lock);
    if (g_fb_ht.count > 0u) {
        uint32_t i = 0u;
        while (i < NVMTL_FB_CACHE_SLOTS) {
            nvmtl_fb_node *e = (nvmtl_fb_node *)g_fb_ht.slots[i].node;
            if (!e) { i++; continue; }
            int hit = 0;
            for (uint32_t k = 0; k < e->nviews; k++) if (e->views[k] == view) { hit = 1; break; }
            if (hit) {
                nvmtl_fb_ht_delete_at(&g_fb_ht, i);
                if (atomic_fetch_sub_explicit(&e->refs, 1u, memory_order_acq_rel) == 1u && ndead < NVMTL_FB_CACHE_MAX) dead[ndead++] = e;
                continue;
            }
            i++;
        }
    }
    pthread_mutex_unlock(&g_fb_cache_lock);
    for (unsigned i = 0; i < ndead; i++) nvmtl_fb_node_free(dead[i]);
}
static void nvmtl_fb_cache_invalidate_rp(VkRenderPass rp)
{
    if (!rp) return;
    nvmtl_fb_node *dead[NVMTL_FB_CACHE_MAX];
    unsigned ndead = 0;
    pthread_mutex_lock(&g_fb_cache_lock);
    if (g_fb_ht.count > 0u) {
        uint32_t i = 0u;
        while (i < NVMTL_FB_CACHE_SLOTS) {
            nvmtl_fb_node *e = (nvmtl_fb_node *)g_fb_ht.slots[i].node;
            if (!e) { i++; continue; }
            if (e->rp == rp) {
                nvmtl_fb_ht_delete_at(&g_fb_ht, i);
                if (atomic_fetch_sub_explicit(&e->refs, 1u, memory_order_acq_rel) == 1u && ndead < NVMTL_FB_CACHE_MAX) dead[ndead++] = e;
                continue;
            }
            i++;
        }
    }
    pthread_mutex_unlock(&g_fb_cache_lock);
    for (unsigned i = 0; i < ndead; i++) nvmtl_fb_node_free(dead[i]);
}
static VkFramebuffer nvmtl_fb_cache_acquire(nvk_cmdbuf *c, VkRenderPass rp, uint32_t w, uint32_t h, uint32_t layers,
                                            uint32_t nviews, const VkImageView *views)
{
    if (nviews > NVMTL_FB_MAX_VIEWS) return VK_NULL_HANDLE;
    const uint64_t hash = nvmtl_fb_hash(rp, w, h, layers, nviews, views);
    const nvmtl_fb_key key = { rp, w, h, layers, nviews, views };
    pthread_mutex_lock(&g_fb_cache_lock);
    nvmtl_fb_node *hit = (nvmtl_fb_node *)nvmtl_fb_ht_find(&g_fb_ht, hash, nvmtl_fb_node_match, &key, NULL);
    if (hit) {
        hit->lru = ++g_fb_cache_lru;
        if (nvmtl_fb_cmd_retain(c, hit) == 0) {
            atomic_fetch_add_explicit(&hit->refs, 1u, memory_order_relaxed);
            VkFramebuffer fb = hit->fb;
            pthread_mutex_unlock(&g_fb_cache_lock);
            atomic_fetch_add_explicit(&g_fb_cache_hits, 1u, memory_order_relaxed);
            return fb;
        }
        pthread_mutex_unlock(&g_fb_cache_lock);
        return VK_NULL_HANDLE;
    }
    pthread_mutex_unlock(&g_fb_cache_lock);
    atomic_fetch_add_explicit(&g_fb_cache_misses, 1u, memory_order_relaxed);
    VkFramebufferCreateInfo fci = { VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, NULL, 0, rp, nviews, views, w, h, layers };
    VkFramebuffer fb = VK_NULL_HANDLE;
    if (pvkCreateFramebuffer(g_dev, &fci, NULL, &fb) != VK_SUCCESS) return VK_NULL_HANDLE;
    nvmtl_fb_node *node = (nvmtl_fb_node *)calloc(1, sizeof *node);
    if (!node) { pvkDestroyFramebuffer(g_dev, fb, NULL); return VK_NULL_HANDLE; }
    node->fb = fb; node->rp = rp; node->w = w; node->h = h; node->layers = layers; node->nviews = nviews;
    if (nviews) memcpy(node->views, views, nviews * sizeof(VkImageView));
    node->hash = hash;
    nvmtl_fb_node *evicted = NULL;
    pthread_mutex_lock(&g_fb_cache_lock);
    hit = (nvmtl_fb_node *)nvmtl_fb_ht_find(&g_fb_ht, hash, nvmtl_fb_node_match, &key, NULL);
    if (hit) {
        hit->lru = ++g_fb_cache_lru;
        if (nvmtl_fb_cmd_retain(c, hit) == 0) {
            atomic_fetch_add_explicit(&hit->refs, 1u, memory_order_relaxed);
            VkFramebuffer dup = hit->fb;
            pthread_mutex_unlock(&g_fb_cache_lock);
            nvmtl_fb_node_free(node);
            return dup;
        }
    }
    if (nvmtl_fb_cmd_retain(c, node) != 0) {
        pthread_mutex_unlock(&g_fb_cache_lock);
        nvmtl_fb_node_free(node);
        return VK_NULL_HANDLE;
    }
    node->lru = ++g_fb_cache_lru;
    atomic_init(&node->refs, 2u);
    if (g_fb_ht.count >= NVMTL_FB_CACHE_MAX) {
        nvmtl_fb_node *old = (nvmtl_fb_node *)nvmtl_fb_ht_evict_lru(&g_fb_ht, nvmtl_fb_node_lru);
        if (old && atomic_fetch_sub_explicit(&old->refs, 1u, memory_order_acq_rel) == 1u) evicted = old;
    }
    if (nvmtl_fb_ht_insert(&g_fb_ht, hash, node) != 0) {
        /* Should never occur since count < NVMTL_FB_CACHE_MAX < NVMTL_FB_CACHE_SLOTS; keep owned only by cmdbuf. */
        atomic_store_explicit(&node->refs, 1u, memory_order_relaxed);
    }
    pthread_mutex_unlock(&g_fb_cache_lock);
    if (evicted) nvmtl_fb_node_free(evicted);
    return fb;
}

/* Persistent attachment VkImageView cache keyed by (VkImage, vkfmt, level, slice, nlayers, depth, a8, vt) (r55):
 * Keeps mipmap/layer/sRGB/depth attachment views persistent for the lifetime of the VkImage instead of
 * retiring them in c->rvs[], unlocking ~100% g_fb_cache hit rate on CABackdropLayer blur pyramids & WebGL FBOs. */
#define NVMTL_AV_BUCKETS       256u
#define NVMTL_AV_PER_IMAGE_MAX 32u
typedef struct nvmtl_av_node {
    struct nvmtl_av_node *next;
    VkImage      img;
    VkImageView  view;
    uint32_t     vkfmt;
    uint32_t     level;
    uint32_t     slice;
    uint32_t     nlayers;
    uint8_t      depth;
    uint8_t      a8;
    uint8_t      vt;
} nvmtl_av_node;
static pthread_mutex_t g_av_cache_lock = PTHREAD_MUTEX_INITIALIZER;
static nvmtl_av_node *g_av_buckets[NVMTL_AV_BUCKETS];
static _Atomic uint32_t g_av_cache_count;

static inline uint32_t nvmtl_av_bucket(VkImage img)
{
    uint64_t x = (uint64_t)(uintptr_t)img;
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdull;
    x ^= x >> 33;
    return (uint32_t)(x & (NVMTL_AV_BUCKETS - 1u));
}

static VkImageView nvmtl_av_cache_lookup(
    VkImage img, uint32_t vkfmt, uint32_t level, uint32_t slice, uint32_t nlayers,
    uint8_t depth, uint8_t a8, uint8_t vt, uint32_t *out_img_count)
{
    if (!img || atomic_load_explicit(&g_av_cache_count, memory_order_relaxed) == 0u) {
        if (out_img_count) *out_img_count = 0u;
        return VK_NULL_HANDLE;
    }
    const uint32_t b = nvmtl_av_bucket(img);
    uint32_t icnt = 0u;
    VkImageView found = VK_NULL_HANDLE;
    pthread_mutex_lock(&g_av_cache_lock);
    for (nvmtl_av_node *n = g_av_buckets[b]; n; n = n->next) {
        if (n->img != img) continue;
        icnt++;
        if (n->vkfmt == vkfmt && n->level == level && n->slice == slice && n->nlayers == nlayers &&
            n->depth == depth && n->a8 == a8 && n->vt == vt) {
            found = n->view;
            break;
        }
    }
    pthread_mutex_unlock(&g_av_cache_lock);
    if (out_img_count) *out_img_count = icnt;
    return found;
}

/* Attempt to store newly created view persistently for img.
 * Returns the persistent VkImageView (existing on race duplicate, or view on insert),
 * or VK_NULL_HANDLE if per-image cap exceeded / OOM (caller falls back to c->rvs[]). */
static VkImageView nvmtl_av_cache_store(
    VkImage img, uint32_t vkfmt, uint32_t level, uint32_t slice, uint32_t nlayers,
    uint8_t depth, uint8_t a8, uint8_t vt, VkImageView view)
{
    if (!img || !view) return VK_NULL_HANDLE;
    nvmtl_av_node *fresh = (nvmtl_av_node *)calloc(1, sizeof *fresh);
    if (!fresh) return VK_NULL_HANDLE;
    fresh->img = img; fresh->view = view;
    fresh->vkfmt = vkfmt; fresh->level = level; fresh->slice = slice; fresh->nlayers = nlayers;
    fresh->depth = depth; fresh->a8 = a8; fresh->vt = vt;
    const uint32_t b = nvmtl_av_bucket(img);
    uint32_t icnt = 0u;
    VkImageView existing = VK_NULL_HANDLE;
    pthread_mutex_lock(&g_av_cache_lock);
    for (nvmtl_av_node *n = g_av_buckets[b]; n; n = n->next) {
        if (n->img != img) continue;
        icnt++;
        if (n->vkfmt == vkfmt && n->level == level && n->slice == slice && n->nlayers == nlayers &&
            n->depth == depth && n->a8 == a8 && n->vt == vt) {
            existing = n->view;
            break;
        }
    }
    if (!existing && icnt < NVMTL_AV_PER_IMAGE_MAX) {
        fresh->next = g_av_buckets[b];
        g_av_buckets[b] = fresh;
        atomic_fetch_add_explicit(&g_av_cache_count, 1u, memory_order_relaxed);
        pthread_mutex_unlock(&g_av_cache_lock);
        return view;
    }
    pthread_mutex_unlock(&g_av_cache_lock);
    free(fresh);
    if (existing) {
        pvkDestroyImageView(g_dev, view, NULL);
        return existing;
    }
    return VK_NULL_HANDLE;
}

static void nvmtl_av_cache_destroy_image(VkImage img)
{
    if (!img || atomic_load_explicit(&g_av_cache_count, memory_order_relaxed) == 0u) return;
    const uint32_t b = nvmtl_av_bucket(img);
    nvmtl_av_node *dead = NULL;
    uint32_t removed = 0u;
    pthread_mutex_lock(&g_av_cache_lock);
    nvmtl_av_node **pp = &g_av_buckets[b];
    while (*pp) {
        nvmtl_av_node *n = *pp;
        if (n->img == img) {
            *pp = n->next;
            n->next = dead;
            dead = n;
            removed++;
        } else {
            pp = &n->next;
        }
    }
    if (removed) atomic_fetch_sub_explicit(&g_av_cache_count, removed, memory_order_relaxed);
    pthread_mutex_unlock(&g_av_cache_lock);
    while (dead) {
        nvmtl_av_node *n = dead;
        dead = n->next;
        if (n->view) {
            nvmtl_fb_cache_invalidate_view(n->view);
            if (g_dev) pvkDestroyImageView(g_dev, n->view, NULL);
        }
        free(n);
    }
}

int nvmtl_vk_has_float16(void) { return !nvmtl_vk_init() && g_float16 != 0; }
int nvmtl_vk_has_simd_shuffle(void) { return !nvmtl_vk_init() && g_simd_shuffle != 0; }
int nvmtl_vk_fbfetch_enabled(void) { return !nvmtl_vk_init() && nvmtl_fbfetch_on() != 0; }
int nvmtl_vk_bindless_available(void) { return !nvmtl_vk_init() && g_bindless != 0; }
int nvmtl_vk_has_barycentric(void) { return !nvmtl_vk_init() && g_barycentric != 0; }
int nvmtl_vk_has_raster_order(void) { return !nvmtl_vk_init() && g_raster_order != 0; }
void nvmtl_vk_fb_cache_stats(uint64_t *hits, uint64_t *misses, uint32_t *live_fbs, uint32_t *live_av)
{
    if (hits) *hits = atomic_load_explicit(&g_fb_cache_hits, memory_order_relaxed);
    if (misses) *misses = atomic_load_explicit(&g_fb_cache_misses, memory_order_relaxed);
    if (live_fbs) {
        pthread_mutex_lock(&g_fb_cache_lock);
        *live_fbs = g_fb_ht.count;
        pthread_mutex_unlock(&g_fb_cache_lock);
    }
    if (live_av) *live_av = atomic_load_explicit(&g_av_cache_count, memory_order_relaxed);
}

// Whether multisampled depth is resolved is a matter of the last SUBMITTED use, not of the last recorded one. A recording
// notes the first and the last layout it gives such an image (which the part retains); the transition into the first one goes
// into the prologue of its submission. Not for an image in a heap: a transition writes its memory, and at the start of
// the part that can still be another resource's.
typedef struct nvmtl_ms_use {
    struct nvmtl_ms_use *next;
    nvk_image *image;
    uint32_t first, last;
    nvmtl_sample_pattern pattern;   // the positions its samples were last drawn with here; count 0: not drawn here
} nvmtl_ms_use;

static int nvmtl_ms_depth(const nvk_image *im)
{
    return im->samples > 1 && im->placed != 1 && (nvmtl_barrier_aspect(im) & VK_IMAGE_ASPECT_DEPTH_BIT);
}
// The place of the image in the table of this command buffer, at most half full: its use, or an empty cell.
static nvmtl_ms_use **nvmtl_ms_cell(const nvk_cmdbuf *c, const nvk_image *im)
{
    uint32_t h = nvmtl_bl_hash(im) & (c->ms_cap - 1);
    while (c->ms_table[h] && c->ms_table[h]->image != im) h = (h + 1) & (c->ms_cap - 1);
    return &c->ms_table[h];
}
static nvmtl_ms_use *nvmtl_ms_find(const nvk_cmdbuf *c, const nvk_image *im) { return c->ms_cap ? *nvmtl_ms_cell(c, im) : NULL; }
static nvmtl_ms_use *nvmtl_ms_local(nvk_cmdbuf *c, nvk_image *im)
{
    nvmtl_ms_use *u = nvmtl_ms_find(c, im);
    if (u) return u;
    if (2 * c->ms_n >= c->ms_cap) {
        const uint32_t cap = c->ms_cap ? 2 * c->ms_cap : 16;
        nvmtl_ms_use **table = calloc(cap, sizeof *table);
        if (!table) { c->ms_error = 1; return NULL; }
        free(c->ms_table); c->ms_table = table; c->ms_cap = cap;
        for (u = c->ms_uses; u; u = u->next) *nvmtl_ms_cell(c, u->image) = u;
    }
    if (!(u = calloc(1, sizeof *u))) { c->ms_error = 1; return NULL; }
    u->image = im;
    u->next = c->ms_uses;
    c->ms_n++;
    return c->ms_uses = *nvmtl_ms_cell(c, im) = u;
}
// As for depth, only submission order establishes the initial layout. Placed aliases
// must transition inline, after the last use of the previous owner of their memory.
static int nvmtl_local_storage(const nvk_image *im)
{
    return im->storage && im->placed != 1 && nvmtl_vk_heap_written();
}
static uint32_t *nvmtl_color_layout(nvk_cmdbuf *c, nvk_image *im)
{
    if (!nvmtl_local_storage(im)) return &im->layout;
    nvmtl_ms_use *u = nvmtl_ms_local(c, im);
    return u ? &u->last : NULL;
}
int nvmtl_vk_storage_ready(nvk_cmdbuf *c, nvk_image *im)
{
    if (!nvmtl_local_storage(im)) return im->layout == VK_IMAGE_LAYOUT_GENERAL;
    nvmtl_ms_use *u = nvmtl_ms_local(c, im);
    if (!u) return 0;
    if (!u->last) u->first = u->last = VK_IMAGE_LAYOUT_GENERAL;
    return u->last == VK_IMAGE_LAYOUT_GENERAL;
}
// A first sample needs no pass suspension. Its barrier precedes the part.
int nvmtl_ms_depth_unresolved(nvk_cmdbuf *c, nvk_image *im)
{
    if (!nvmtl_ms_depth(im)) return im->samples > 1 && im->layout == VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
    nvmtl_ms_use *u = nvmtl_ms_local(c, im);
    if (!u) return 0;
    if (u->last) return u->last != VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    u->first = u->last = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    return 0;
}
static void nvmtl_depth_attached(nvk_cmdbuf *c, nvk_image *im, const nvmtl_sample_pattern *drawn)
{
    if (!nvmtl_ms_depth(im)) im->layout = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
    else {
        nvmtl_ms_use *u = nvmtl_ms_local(c, im);
        if (u) { u->last = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL; u->pattern = *drawn; if (!drawn->count) nvmtl_sample_default(im->samples, &u->pattern); }
    }
}
static void nvmtl_image_barrier(nvk_cmdbuf *, nvk_image *, VkImageLayout, VkImageLayout,
                                VkAccessFlags, VkAccessFlags, VkPipelineStageFlags, VkPipelineStageFlags);
static void nvmtl_private_depth_layout(nvk_cmdbuf *, nvk_image *, VkImageLayout);
static void img_to(nvk_cmdbuf *, nvk_image *, VkImageLayout, VkAccessFlags, VkAccessFlags, VkPipelineStageFlags, VkPipelineStageFlags);
/* A transfer clear uses the image format and cannot select individual 3D planes. */
static int nvmtl_clear_attachment_view(nvk_cmdbuf *c, const nvk_pass *ps, uint32_t i)
{
    nvk_image *img = ps->col[i];
    if (!nvmtl_vk_format_color_supported(ps->colfmt[i] ? ps->colfmt[i] : img->fmt, img->vfl ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL)) {
        /* RGB9E5 and the like cannot be rendered to, a copy can still clear them. */
        if (img->samples > 1 || img->mtl_type == 7 || img->bw > 1) return -1;
        img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        VkImageSubresourceRange r = { VK_IMAGE_ASPECT_COLOR_BIT, ps->col_level[i], 1, ps->col_layer[i], ps->layers > 1 ? ps->layers : 1u };
        VkClearColorValue cv; nvmtl_clear_colour(&cv, img->fmt, ps->clear[i]);
        pvkCmdClearColorImage(c->cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cv, 1, &r);
        return 0;
    }
    nvk_pass clear = { .w = ps->colw[i], .h = ps->colh[i], .layers = ps->layers, .keep_dirty = 1,
        .col = { ps->col[i] }, .colview = { ps->colview[i] }, .colfmt = { ps->colfmt[i] },
        .colw = { ps->colw[i] }, .colh = { ps->colh[i] }, .sample_pattern = ps->sample_pattern,
        .col_level = { ps->col_level[i] }, .col_layer = { ps->col_layer[i] } };
    memcpy(clear.clear[0], ps->clear[i], sizeof clear.clear[0]);
    return nvmtl_vk_cmd_empty_pass(c, &clear);
}

static int nvmtl_fmt_stencil(uint32_t f);
static void nvmtl_shape_identify(nvk_pipeline *p);
static uint32_t nvmtl_image_samples(const nvk_image *img) { return img->samples > 1 ? img->samples : 1u; }
/* One sample count for a pass: that of its first attachment, 0 without one. An attachment with another count is cleared, not drawn to. */
uint32_t nvmtl_vk_pass_samples(const nvk_pass *ps)
{
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) if (ps->col[i]) return nvmtl_image_samples(ps->col[i]);
    return ps->ds ? nvmtl_image_samples(ps->ds) : 0;
}
static uint32_t nvmtl_fmt_numeric(uint32_t f)
{
    switch (f) {
    case VK_FORMAT_R8_UINT: case VK_FORMAT_R8G8_UINT: case VK_FORMAT_R8G8B8A8_UINT: case VK_FORMAT_A2B10G10R10_UINT_PACK32: case VK_FORMAT_A2R10G10B10_UINT_PACK32:
    case VK_FORMAT_R16_UINT: case VK_FORMAT_R16G16_UINT: case VK_FORMAT_R16G16B16A16_UINT: case VK_FORMAT_R32_UINT: case VK_FORMAT_R32G32_UINT: case VK_FORMAT_R32G32B32A32_UINT: return 1;
    case VK_FORMAT_R8_SINT: case VK_FORMAT_R8G8_SINT: case VK_FORMAT_R8G8B8A8_SINT: case VK_FORMAT_R16_SINT: case VK_FORMAT_R16G16_SINT: case VK_FORMAT_R16G16B16A16_SINT:
    case VK_FORMAT_R32_SINT: case VK_FORMAT_R32G32_SINT: case VK_FORMAT_R32G32B32A32_SINT: return 2;
    default: return 0;
    }
}
/* Metal without validation lets a pipeline name attachments the pass does not have. fix[i] says what to do with colour i:
   0 nothing, 1 take the format of the texture, 2 drop it; fix[NVMTL_NCOL] = 2 drops depth and stencil (another depth
   format is begin_pass's to handle). *samples is the count to build for. Returns 0 when the pipeline fits as it is. */
int nvmtl_vk_pass_misfit(const nvk_pass *ps, const nvk_pipeline *p, uint8_t fix[NVMTL_NCOL + 1], uint32_t *samples)
{
    uint32_t cf[NVMTL_NCOL], rmask, ncol = nvmtl_rt_shape(p, cf, &rmask), any = 0;
    const uint32_t have = p->samples > 1 ? p->samples : 1u, want = nvmtl_vk_pass_samples(ps);
    memset(fix, 0, NVMTL_NCOL + 1);
    for (uint32_t i = 0; i < ncol; i++) {
        if (!cf[i]) continue;
        const uint32_t f = !ps->col[i] ? 0 : ps->colfmt[i] ? ps->colfmt[i] : ps->col[i]->fmt;
        if (f == cf[i] && nvmtl_image_samples(ps->col[i]) == want) continue;
        fix[i] = f && nvmtl_image_samples(ps->col[i]) == want && nvmtl_fmt_numeric(f) == nvmtl_fmt_numeric(cf[i]) ? 1 : 2;
        any = 1;
    }
    if (p->has_depth && (!ps->ds || nvmtl_image_samples(ps->ds) != want)) { fix[NVMTL_NCOL] = 2; any = 1; }
    *samples = want ? want : have;
    return any || *samples != have;
}
int nvmtl_vk_cmd_begin_pass(nvk_cmdbuf *c, const nvk_pass *ps, nvk_pipeline *p)
{
    nvk_pipeline fit, *const own = p;
    if (!p->rp || !ps->w || !ps->h) { nvlog("begin_render: apps2 no render pass or a %ux%u pass — pass REFUSED", ps->w, ps->h); return -1; }
    nvmtl_sample_pattern pattern = ps->sample_pattern;
    /* Positions for another number of samples than the attachments have cannot be used. */
    if (pattern.count != (p->samples > 1 ? p->samples : 1) && nvmtl_sample_default(p->samples > 1 ? p->samples : 1, &pattern)) return -1;
    if (!nvmtl_sample_pattern_valid(&pattern)) { nvlog("sample positions: invalid"); return -1; }
    if (nvmtl_sample_pattern_quantize(&pattern, &pattern)) return -1;
    if (ps->sample_pattern.count && !g_sample_locations) {
        // The shader must observe the locations used by the fixed-function rasterizer.
        if (nvmtl_sample_default(pattern.count, &pattern)) return -1;
    }
    uint32_t cf[NVMTL_NCOL], rmask, ncol = nvmtl_rt_shape(p, cf, &rmask);
    for (uint32_t i = 0; i < ncol; i++) {
        if (!cf[i]) continue;
        nvk_image *img = ps->col[i], *resolve = ps->res[i];
        if (!img || !ps->colview[i]) { nvlog("begin_render: apps2 the pipeline draws colour attachment %u and the pass has no texture there — pass REFUSED", i); return -1; }
        if (p->samples > 1) {
            if (img->samples != p->samples) { nvlog("begin_render: pipeline has %u samples but the colour target has %u — pass REFUSED", p->samples, img->samples); return -1; }
            if ((rmask & (1u << i)) && resolve && (resolve->samples > 1 || ps->resw[i] < ps->w || ps->resh[i] < ps->h)) { nvlog("begin_render: resolve texture must be 1-sample and cover the pass — pass REFUSED"); return -1; }
        } else if (img->samples > 1) { nvlog("begin_render: a 1-sample pipeline on a %u-sample target — pass REFUSED", img->samples); return -1; }
        // The render pass is built in the pipeline's format and the attachment view is in the texture's: Vulkan's render
        // pass begin asserts they are equal, and that assert aborted the app (1.13 crash report, iOS Simulator). WAS a
        // census line only. The pass is refused instead, like the sample-count mismatches above.
        if ((ps->colfmt[i] ? ps->colfmt[i] : img->fmt) != cf[i]) { static int said; if (said++ < 4) nvlog("begin_render: colour %u: the pipeline's format %u draws into a format-%u attachment - pass REFUSED", i, cf[i], ps->colfmt[i] ? ps->colfmt[i] : img->fmt); return -1; }
    }
    if (p->has_depth && !ps->dsview) { nvlog("begin_render: pipeline has a depth attachment but the encoder has no depth texture — pass REFUSED"); return -1; }
    if (p->has_depth && ps->ds) {
        uint32_t ds_s = ps->ds->samples > 1 ? ps->ds->samples : 1u, p_s = p->samples > 1 ? p->samples : 1u;
        if (ds_s != p_s) { nvlog("begin_render: apps2 pipeline has %u samples but the depth target has %u — pass REFUSED", p_s, ds_s); return -1; }
        if (ps->ds->fmt != p->dfmt) {
            /* Metal lets a pipeline name a stencil the pass does not have, and the other way round. Mesa looks up the planes
               the render pass names without checking them: a stencil that is not in the image hangs the GPU. The render
               pass follows the image; the pipeline is drawn as it is. */
            if (p->samples > 1) nvmtl_shape_identify(p);
            fit = *p; fit.dfmt = ps->ds->fmt; fit.has_stencil = (uint32_t)nvmtl_fmt_stencil(fit.dfmt);
            VkRenderPass rp = VK_NULL_HANDLE;
            if (nvmtl_shared_render_pass_ex(&fit, 0, 0, 0, 0, &rp) != VK_SUCCESS) return -1;
            fit.rp = (void *)rp; p = &fit;
        }
    }
    const uint32_t eff_dontcare = ps->load_dontcare & ~ps->load;
    nvk_pass full;
    {
        uint32_t add = 0;
        const uint32_t nl = ps->layers > 1 ? ps->layers : 1u;
        /* A view clear transitions only its subresources, but layout is tracked per image. */
        /* The pass clears its depth texture also when the pipeline names no depth format. */
        const int ds_stencil = p->has_depth ? (int)p->has_stencil : ps->ds ? nvmtl_fmt_stencil(ps->ds->fmt) : 0;
        const int ds_here = ps->ds && (p->has_depth || !(ps->load & NVMTL_LOAD_DEPTH) || (ds_stencil && !(ps->load & NVMTL_LOAD_STENCIL)));
        if (!c->in_rp && ds_here && (ps->ds->mips > 1 || ps->ds->layers > nl))
            nvmtl_private_depth_layout(c, ps->ds, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL);
        for (uint32_t i = 0; i < ncol; i++) {
            nvk_image *img = ps->col[i];
            if (!c->in_rp && cf[i] && img && (img->mips > 1 || img->layers > nl))
                img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
                       VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
            if (!cf[i] || !img || ((ps->load | eff_dontcare) & NVMTL_LOAD_COLOUR(i)) || (ps->colw[i] <= ps->w && ps->colh[i] <= ps->h)) continue;
            if (c->in_rp) return -1;
            if (img->mtl_type == 7 || (ps->colfmt[i] && ps->colfmt[i] != img->fmt)) {
                if (nvmtl_clear_attachment_view(c, ps, i)) return -1;
                add |= NVMTL_LOAD_COLOUR(i);
                continue;
            }
            VkImageSubresourceRange r = { VK_IMAGE_ASPECT_COLOR_BIT, ps->col_level[i], 1, ps->col_layer[i], nl };
            VkImageMemoryBarrier b0 = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
                VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, r };
            pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &b0);
            VkClearColorValue cv; nvmtl_clear_colour(&cv, img->fmt, ps->clear[i]);
            pvkCmdClearColorImage(c->cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cv, 1, &r);
            VkImageMemoryBarrier b1 = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
                VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
                VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, r };
            pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, 0, NULL, 0, NULL, 1, &b1);
            uint32_t *layout = nvmtl_color_layout(c, img);
            if (!layout) return -1;
            *layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
            add |= NVMTL_LOAD_COLOUR(i);
        }
        if (ds_here && !c->in_rp) {
            nvk_image *d = ps->ds;
            const uint32_t dw = (d->w >> ps->ds_level) ? (d->w >> ps->ds_level) : 1u, dh = (d->h >> ps->ds_level) ? (d->h >> ps->ds_level) : 1u;
            const int dl = (ps->load & NVMTL_LOAD_DEPTH) != 0, sl = ds_stencil ? (ps->load & NVMTL_LOAD_STENCIL) != 0 : dl;
            const int ddc = !dl && (eff_dontcare & NVMTL_LOAD_DEPTH) != 0;
            const int sdc = ds_stencil ? (!sl && (eff_dontcare & NVMTL_LOAD_STENCIL) != 0) : ddc;
            VkImageAspectFlags all = nvmtl_copy_aspect(d), clr = 0;
            if (d->fmt == VK_FORMAT_D16_UNORM_S8_UINT || d->fmt == VK_FORMAT_D24_UNORM_S8_UINT || d->fmt == VK_FORMAT_D32_SFLOAT_S8_UINT)
                all |= VK_IMAGE_ASPECT_STENCIL_BIT;
            if (!dl && !ddc && (all & VK_IMAGE_ASPECT_DEPTH_BIT)) clr |= VK_IMAGE_ASPECT_DEPTH_BIT;
            if (ds_stencil && !sl && !sdc && (all & VK_IMAGE_ASPECT_STENCIL_BIT)) clr |= VK_IMAGE_ASPECT_STENCIL_BIT;
            if (clr && (!p->has_depth || dw > ps->w || dh > ps->h)) {
                if (clr != all && nvmtl_ms_depth(d))
                    nvmtl_private_depth_layout(c, d, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL);
                VkImageSubresourceRange r = { all, ps->ds_level, 1, ps->ds_layer, nl };
                VkImageMemoryBarrier b0 = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
                    clr == all ? VK_IMAGE_LAYOUT_UNDEFINED : nvmtl_ms_depth(d) ? VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL : (VkImageLayout)d->layout, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                    VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)d->img, r };
                pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &b0);
                VkClearDepthStencilValue dv = { ps->clear_depth, ps->clear_stencil };
                VkImageSubresourceRange rc = r; rc.aspectMask = clr;
                pvkCmdClearDepthStencilImage(c->cb, (VkImage)d->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &dv, 1, &rc);
                VkImageMemoryBarrier b1 = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
                    VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
                    VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
                    VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)d->img, r };
                pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                    VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT, 0, 0, NULL, 0, NULL, 1, &b1);
                nvmtl_depth_attached(c, d, &pattern);
                add |= ((clr & VK_IMAGE_ASPECT_DEPTH_BIT) ? NVMTL_LOAD_DEPTH : 0u) | ((clr & VK_IMAGE_ASPECT_STENCIL_BIT) ? NVMTL_LOAD_STENCIL : 0u);
                if (!ds_stencil) add |= NVMTL_LOAD_STENCIL;
            }
        }
        if (add) {
            static int said; if (said++ < 8) nvlog("begin_render: fullclear %ux%u render area — Clear attachments 0x%x are larger and were cleared WHOLE, as Apple and AMD do",
                                                   ps->w, ps->h, add);
            full = *ps; full.load |= add; full.load_dontcare &= ~full.load; ps = &full;
        }
    }
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        nvk_image *img = ps->col[i];
        if (!img || (i < ncol && cf[i]) || ((ps->load | eff_dontcare) & NVMTL_LOAD_COLOUR(i))) continue;
        if (c->in_rp) return -1;
        if (ps->colview[i] == img->view && img->samples <= 1) {
            if (nvmtl_vk_cmd_clear_image(c, img, ps->clear[i])) return -1;
        } else if (nvmtl_clear_attachment_view(c, ps, i)) return -1;
    }
    if (p->has_depth && ps->ds && ps->ds->samples > 1 && (g_sample_locations || nvmtl_ms_depth(ps->ds)) &&
        (ps->load & (NVMTL_LOAD_DEPTH | NVMTL_LOAD_STENCIL)))
        nvmtl_private_depth_layout(c, ps->ds, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL);
    else if (!c->in_rp && p->has_depth && ps->ds && (ps->load & (NVMTL_LOAD_DEPTH | NVMTL_LOAD_STENCIL)) &&
             ps->ds->layout != VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL) {
        const int is_undef = ps->ds->layout == VK_IMAGE_LAYOUT_UNDEFINED;
        img_to(c, ps->ds, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
               is_undef ? 0 : (VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT),
               VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
               is_undef ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
               VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT);
    }
    VkImageView views[2 * NVMTL_NCOL + 2]; uint32_t nviews = 0, was = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL; int first = 1;
    uint32_t prm = 0;
    for (uint32_t i = 0; p->samples > 1 && i < ncol; i++) if (cf[i] && (rmask & (1u << i)) && ps->res[i] && ps->resview[i]) prm |= 1u << i;
    const int dres = p->samples > 1 && p->has_depth && ps->dres && ps->dresview &&
                     (ps->dresmode || ps->sresmode);
    void *rpShape = NULL;
    if (p->samples > 1 && (prm != (rmask & ((1u << ncol) - 1u)) || dres)) {
        rpShape = nvmtl_rp_shape_variant_ex(p, ps->load, ps->load_dontcare & ~ps->load, ps->store_discard,
                                            ps->force_general, prm, dres ? ps->dresmode : 0, dres ? ps->sresmode : 0);
        if (!rpShape) { nvlog("begin_render: par1 no resolve-shape render pass — pass REFUSED"); return -1; }
        static int said; if (said++ < 8) nvlog("begin_render: par1 %u-sample pass resolves colour 0x%x of 0x%x%s", p->samples, prm, rmask, dres ? " + depth/stencil" : "");
    }
    void *colviews[NVMTL_NCOL];
    memset(colviews, 0, sizeof colviews);
    // The implicit subpass transition covers only attached mips and layers.
    for (uint32_t mask = ps->force_general >> 1; mask; mask &= mask - 1) {
        img_to(c, ps->col[__builtin_ctz(mask)], VK_IMAGE_LAYOUT_GENERAL, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
               VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_GRAPHICS_BIT);
    }
    for (uint32_t i = 0; i < ncol; i++) {
        if (!cf[i]) continue;
        uint32_t *layout = nvmtl_color_layout(c, ps->col[i]);
        if (!layout) return -1;
        const VkImageLayout outside = ps->force_general & NVMTL_GENERAL_COLOR(i) ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        if (!c->in_rp && (ps->load & NVMTL_LOAD_COLOUR(i)) && *layout != outside) {
            /* Transition ANY non-TRANSFER_SRC color attachment before LOAD_OP_LOAD (r71 P1-06):
             * UNDEFINED runs ANV ISL_AUX_OP_AMBIGUATE; SHADER_READ_ONLY / GENERAL / PREINITIALIZED
             * preserve contents and synchronize prior transfer/compute/host writes. */
            const int is_undef = *layout == VK_IMAGE_LAYOUT_UNDEFINED;
            img_to(c, ps->col[i], outside,
                   is_undef ? 0 : (VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT),
                   VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
                   is_undef ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                   VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
        }
        if (first) { was = *layout; first = 0; }
        *layout = outside;
        void *cv = ps->colview[i];
        if (ps->col[i]->a8 && cv == ps->col[i]->view) {
            uint32_t aw = 0, ah = 0;
            if (nvmtl_vk_cmd_attachment_view(c, ps->col[i], 0, ps->col_level[i], ps->col_layer[i], &cv, &aw, &ah)) return -1;
        }
        colviews[i] = cv;
        views[nviews++] = (VkImageView)cv;
    }
    if (p->has_depth) { views[nviews++] = (VkImageView)ps->dsview; if (ps->ds) nvmtl_depth_attached(c, ps->ds, &pattern); }
    for (uint32_t i = 0; p->samples > 1 && i < ncol; i++) {
        if (!cf[i] || !(prm & (1u << i))) continue;
        void *rv = ps->resview[i];
        if (ps->res[i]->a8 && rv == ps->res[i]->view) {
            uint32_t rw = 0, rh = 0;
            if (nvmtl_vk_cmd_attachment_view(c, ps->res[i], 0, 0, 0, &rv, &rw, &rh)) return -1;
        }
        // The layout tracker covers the whole image, including untouched mips and slices.
        img_to(c, ps->res[i], VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT,
               VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
        views[nviews++] = (VkImageView)rv;
    }
    if (dres) {
        img_to(c, ps->dres, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT,
               VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
        views[nviews++] = (VkImageView)ps->dresview;
    }
    const VkRenderPass fbRp = rpShape ? (VkRenderPass)rpShape : (VkRenderPass)p->rp;
    const uint32_t fbLayers = ps->layers > 1 ? ps->layers : 1;
    int persistent = nvmtl_fb_cache_on() && nviews <= NVMTL_FB_MAX_VIEWS;
    if (persistent && c->nrv) {
        for (uint32_t vi = 0; vi < nviews && persistent; vi++)
            for (unsigned ri = 0; ri < c->nrv; ri++)
                if (c->rvs[ri] == (void *)views[vi]) { persistent = 0; break; }
    }
    VkFramebuffer fb = VK_NULL_HANDLE;
    if (persistent) {
        fb = nvmtl_fb_cache_acquire(c, fbRp, ps->w, ps->h, fbLayers, nviews, views);
    }
    if (fb) {
        c->fb = fb;
    } else {
        VkFramebufferCreateInfo fci = { VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, NULL, 0, fbRp,
            nviews, views, ps->w, ps->h, fbLayers };
        VKCK(pvkCreateFramebuffer(g_dev, &fci, NULL, &fb), "vkCreateFramebuffer");
        c->fb = fb;
        if (c->nfb == c->capfb) {
            unsigned cap = c->capfb ? c->capfb * 2 : 16;
            void **grown = (void **)realloc(c->fbs, cap * sizeof *grown);
            if (grown) { c->fbs = grown; c->capfb = cap; }
        }
        if (c->nfb < c->capfb) c->fbs[c->nfb++] = fb;
        else {

            pvkDestroyFramebuffer(g_dev, fb, NULL); c->fb = NULL;
            nvlog("vk: framebuffer retention allocation failed; pass refused");
            return -1;
        }
    }
    VkClearValue cv[2 * NVMTL_NCOL + 1]; uint32_t ncv = 0; memset(cv, 0, sizeof cv);
    for (uint32_t i = 0; i < ncol; i++) if (cf[i]) { nvmtl_clear_colour(&cv[ncv].color, cf[i], ps->clear[i]); ncv++; }
    if (p->has_depth) { cv[ncv].depthStencil.depth = ps->clear_depth; cv[ncv].depthStencil.stencil = ps->clear_stencil; ncv++; }
    void *rpUse = rpShape;
    if (!rpUse && p == own) rpUse = nvmtl_rp_variant_ex(p, ps->load, ps->load_dontcare & ~ps->load, ps->store_discard, ps->force_general, was);
    else if (!rpUse) {
        VkRenderPass rp = VK_NULL_HANDLE;
        if (nvmtl_shared_render_pass_ex(p, ps->load, ps->load_dontcare, ps->store_discard, ps->force_general, &rp) == VK_SUCCESS) rpUse = (void *)rp;
    }
    if (!rpUse) return -1; // A clear pass cannot substitute for LOAD or GENERAL.
    VkRenderPassBeginInfo rbi = { VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, NULL, (VkRenderPass)rpUse, c->fb,
        { { 0, 0 }, { ps->w, ps->h } }, ncv, cv };
    c->sample_pattern = pattern;
    VkSampleLocationEXT vkpos[8];
    VkSampleLocationsInfoEXT locations = nvmtl_sample_info(&pattern, vkpos);
    VkAttachmentSampleLocationsEXT attachment = { p->has_depth ? ncv - 1 : 0, locations };
    VkSubpassSampleLocationsEXT subpass = { 0, locations };
    VkRenderPassSampleLocationsBeginInfoEXT location_begin = {
        VK_STRUCTURE_TYPE_RENDER_PASS_SAMPLE_LOCATIONS_BEGIN_INFO_EXT, NULL,
        p->has_depth ? 1u : 0u, p->has_depth ? &attachment : NULL,
        p->has_depth ? 1u : 0u, p->has_depth ? &subpass : NULL };
    if (g_sample_locations && pattern.count > 1) {

        rbi.pNext = &location_begin;
        pvkCmdSetSampleLocationsEXT(c->cb, &locations);
    }
    { extern int nvmtl_pt_armed(void);
      if (nvmtl_pt_armed() && c->pt_n < 128 && g_timestamp_bits) {
          if (!c->pt_pool) { VkQueryPoolCreateInfo qi = { VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, NULL, 0, VK_QUERY_TYPE_TIMESTAMP, 256, 0 };
              VkQueryPool qp; if (pvkCreateQueryPool(g_dev, &qi, NULL, &qp) == VK_SUCCESS) { pvkCmdResetQueryPool(c->cb, qp, 0, 256); c->pt_pool = (void *)qp; } }
          if (c->pt_pool) { pvkCmdWriteTimestamp(c->cb, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, (VkQueryPool)c->pt_pool, 2 * c->pt_n);
              c->pt_w[c->pt_n] = ps->w; c->pt_h[c->pt_n] = ps->h; c->pt_f[c->pt_n] = ncol ? cf[0] : (p->has_depth ? 1000u + p->dfmt : 0u); c->pt_open = 1;
              memset(c->pt_fs[c->pt_n], 0, sizeof c->pt_fs[c->pt_n]); }
      } }
    pvkCmdBeginRenderPass(c->cb, &rbi, VK_SUBPASS_CONTENTS_INLINE);
    c->in_rp = 1; c->self_tex = 0; c->self_tex_slots[0] = 0; c->self_tex_slots[1] = 0; c->topo_set = 0;
    c->pass_input_att = (uint8_t)((nvmtl_fbfetch_on() && ncol > 0 && p->fetch_mask != 0) ? 1u : 0u);
    c->pass_resolved = prm;
    c->pass_fetch = (uint8_t)((ncol > 0 && (c->pass_input_att || ps->force_general)) ? 1u : 0u);
    c->track_dirty = ps->track_dirty;
    c->has_sc = 0; c->has_vp = 0;
    if (!ps->keep_dirty) { c->dr_state = 0; c->dr_count = 0; }
    c->rp_w = ps->w; c->rp_h = ps->h;   // <barrierregion>
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) c->fetchview[i] = (i < ncol && cf[i]) ? colviews[i] : NULL;
    if (own->pipe) nvmtl_vk_cmd_bind_pipeline(c, own);
    const float fw = (float)ps->w, fh = (float)ps->h;
    if (!(c->vp_cmd_set && c->vp_x == 0.0f && c->vp_y == 0.0f && c->vp_w == fw && c->vp_h == fh && c->vp_zn == 0.0f && c->vp_zf == 1.0f)) {
        VkViewport vp = { 0.0f, fh, fw, -fh, 0.0f, 1.0f };
        pvkCmdSetViewport(c->cb, 0, 1, &vp);
    }
    c->vp_x = 0.0f; c->vp_y = 0.0f; c->vp_w = fw; c->vp_h = fh; c->vp_zn = 0.0f; c->vp_zf = 1.0f; c->vp_cmd_set = 1;
    if (!(c->sc_cmd_set && c->sc_x == 0 && c->sc_y == 0 && c->sc_w == ps->w && c->sc_h == ps->h)) {
        VkRect2D sc = { { 0, 0 }, { ps->w, ps->h } };
        pvkCmdSetScissor(c->cb, 0, 1, &sc);
    }
    c->sc_x = 0; c->sc_y = 0; c->sc_w = ps->w; c->sc_h = ps->h; c->sc_cmd_set = 1;
    return 0;
}
int nvmtl_vk_cmd_begin_render_ms(nvk_cmdbuf *c, nvk_image *img, nvk_pipeline *p, const double clear[4], uint32_t load, nvk_image *resolve)
{
    nvk_pass ps; memset(&ps, 0, sizeof ps);
    void *cv = img->view; uint32_t cw = img->w, ch = img->h;
    if (img->a8 && nvmtl_vk_cmd_attachment_view(c, img, 0, 0, 0, &cv, &cw, &ch)) return -1;
    ps.col[0] = img; ps.colview[0] = cv; ps.colw[0] = cw; ps.colh[0] = ch;
    if (resolve) {
        void *rv = resolve->view; uint32_t rw = resolve->w, rh = resolve->h;
        if (resolve->a8 && nvmtl_vk_cmd_attachment_view(c, resolve, 0, 0, 0, &rv, &rw, &rh)) return -1;
        ps.res[0] = resolve; ps.resview[0] = rv; ps.resw[0] = rw; ps.resh[0] = rh;
    }
    memcpy(ps.clear[0], clear, sizeof ps.clear[0]);
    ps.dsview = c->depth_view; ps.clear_depth = 1.0f;
    ps.load = load | ((load & NVMTL_LOAD_DEPTH) ? NVMTL_LOAD_STENCIL : 0u);
    ps.track_dirty = 1u;
    ps.w = img->w; ps.h = img->h;
    return nvmtl_vk_cmd_begin_pass(c, &ps, p);
}

int nvmtl_vk_cmd_retire_view(nvk_cmdbuf *c, void *view)
{
    if (c->nrv == c->caprv) {
        unsigned cap = c->caprv ? c->caprv * 2 : 8;
        void **grown = (void **)realloc(c->rvs, cap * sizeof *grown);
        if (grown) { c->rvs = grown; c->caprv = cap; }
    }
    if (c->nrv < c->caprv) { c->rvs[c->nrv++] = view; return 0; }
    nvlog("vk: apps2 attachment-view list realloc FAILED — view %p destroyed now and its pass REFUSED", view);
    pvkDestroyImageView(g_dev, (VkImageView)view, NULL);
    return -1;
}
/* Slices of one level: a 3D image has fewer planes in every further level. */
static uint32_t nvmtl_vk_slices(const nvk_image *img, uint32_t level)
{
    const uint32_t n = img->layers ? img->layers : 1;
    return img->mtl_type != 7 ? n : level < 32 && n >> level ? n >> level : 1u;
}
int nvmtl_vk_cmd_attachment_view(nvk_cmdbuf *c, nvk_image *img, int depth, uint32_t level, uint32_t slice, void **out, uint32_t *w, uint32_t *h)
{
    const uint32_t mips = img->mips ? img->mips : 1, layers = nvmtl_vk_slices(img, level);
    *out = NULL;
    if (level >= mips || slice >= layers) { nvlog("encoder: apps2 attachment level %u slice %u is outside the image (%u level(s), %u slice(s)) — pass REFUSED", level, slice, mips, layers); return -1; }
    *w = img->w >> level ? img->w >> level : 1u; *h = img->h >> level ? img->h >> level : 1u;
    /* Vulkan framebuffer color/input attachments MUST have identity swizzle (VUID-VkFramebufferCreateInfo-pAttachments-00884
     * and Intel ANV RENDER_SURFACE_STATE SCS_ZERO): never reuse img->view when img->a8 == 1 ({ZERO,ZERO,ZERO,R}). */
    if (!img->a8 && img->mtl_type != 7 && ((mips <= 1 && layers <= 1) || (depth && !level && !slice))) {
        if (!img->view) { nvlog("encoder: apps2 attachment image has no view — pass REFUSED"); return -1; }
        if (mips > 1 || layers > 1 || img->mtl_type == 7) { static int said; if (said++ < 4) nvlog("encoder: apps2 a %s attachment at level 0 slice 0 of a %u-level %u-slice image uses the image's own view (as before)", depth ? "depth/stencil" : "3D", mips, layers); }
        *out = img->view; return 0;
    }
    if (depth) { nvlog("encoder: apps2 a depth/stencil attachment at level %u slice %u is not carried — pass REFUSED", level, slice); return -1; }
    if (img->mtl_type == 7 && !(img->vkflags & VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT)) {
        nvlog("encoder: apps2 a 3D attachment at level %u slice %u needs 2D_ARRAY_COMPATIBLE, which this image did not get — pass REFUSED", level, slice);
        return -1; }
    uint32_t vt = img->mtl_type <= 1 ? 0u : (img->mtl_type == 4 || img->mtl_type == 8) ? 4u : 2u;
    uint32_t icnt = 0u;
    VkImageView cached = nvmtl_av_cache_lookup((VkImage)img->img, img->fmt, level, slice, 1u, 0u, 0u, (uint8_t)vt, &icnt);
    if (cached) { *out = (void *)cached; return 0; }
    void *v = NULL;
    if (nvmtl_vk_image_view_create_range(img, img->fmt, 0, level, 1, slice, 1, vt, &v)) return -1;
    if (icnt < NVMTL_AV_PER_IMAGE_MAX) {
        VkImageView stored = nvmtl_av_cache_store((VkImage)img->img, img->fmt, level, slice, 1u, 0u, 0u, (uint8_t)vt, (VkImageView)v);
        if (stored) { *out = (void *)stored; return 0; }
    }
    if (nvmtl_vk_cmd_retire_view(c, v)) return -1;
    *out = v; return 0;
}
int nvmtl_vk_cmd_attachment_view_fmt(nvk_cmdbuf *c, nvk_image *img, int depth, uint32_t level, uint32_t slice, uint32_t vkfmt, int a8,
                                     void **out, uint32_t *w, uint32_t *h)
{
    (void)a8; /* Framebuffer color & input attachments always require identity swizzle (a8 = 0). */
    if (depth || !vkfmt || vkfmt == img->fmt) return nvmtl_vk_cmd_attachment_view(c, img, depth, level, slice, out, w, h);
    const uint32_t mips = img->mips ? img->mips : 1, layers = nvmtl_vk_slices(img, level);
    *out = NULL;
    if (level >= mips || slice >= layers) { nvlog("encoder: gl3 format-view attachment level %u slice %u is outside the image (%u level(s), %u slice(s)) — pass REFUSED", level, slice, mips, layers); return -1; }
    if (img->mtl_type == 7 && !(img->vkflags & VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT)) { nvlog("encoder: gl3 a format view of a 3D attachment that is not 2D_ARRAY_COMPATIBLE — pass REFUSED"); return -1; }
    *w = img->w >> level ? img->w >> level : 1u; *h = img->h >> level ? img->h >> level : 1u;
    uint32_t vt = img->mtl_type <= 1 ? 0u : (img->mtl_type == 4 || img->mtl_type == 8) ? 4u : 2u;
    uint32_t icnt = 0u;
    VkImageView cached = nvmtl_av_cache_lookup((VkImage)img->img, vkfmt, level, slice, 1u, 0u, 0u, (uint8_t)vt, &icnt);
    if (cached) { *out = (void *)cached; return 0; }
    void *v = NULL;
    if (nvmtl_vk_image_view_create_range(img, vkfmt, 0, level, 1, slice, 1, vt, &v)) return -1;
    if (icnt < NVMTL_AV_PER_IMAGE_MAX) {
        VkImageView stored = nvmtl_av_cache_store((VkImage)img->img, vkfmt, level, slice, 1u, 0u, 0u, (uint8_t)vt, (VkImageView)v);
        if (stored) {
            static int said; if (said++ < 4) nvlog("encoder: gl3 colour attachment in its VIEW's format %u over a format-%u image (persistent view cached)", vkfmt, img->fmt);
            *out = (void *)stored; return 0;
        }
    }
    if (nvmtl_vk_cmd_retire_view(c, v)) return -1;
    static int said; if (said++ < 4) nvlog("encoder: gl3 colour attachment in its VIEW's format %u over a format-%u image", vkfmt, img->fmt);
    *out = v; return 0;
}
void nvmtl_vk_pipeline_sig(const nvk_pipeline *p, nvk_rtsig *out)
{
    uint32_t rmask; memset(out, 0, sizeof *out);
    out->ncol = nvmtl_rt_shape(p, out->cfmts, &rmask);
    while (out->ncol && !out->cfmts[out->ncol - 1]) out->ncol--;
    out->has_depth = p->has_depth ? 1u : 0u;   /* not its format: begin_pass takes that of the image */
    out->samples = p->samples > 1 ? p->samples : 1u;
}
int nvmtl_vk_pipeline_compatible(const nvk_rtsig *sig, const nvk_pipeline *p)
{ nvk_rtsig s; nvmtl_vk_pipeline_sig(p, &s); return !memcmp(&s, sig, sizeof s); }

static int nvmtl_fmt_stencil(uint32_t f) { return f >= VK_FORMAT_S8_UINT && f <= VK_FORMAT_D32_SFLOAT_S8_UINT; }
int nvmtl_vk_cmd_attachment_view_n(nvk_cmdbuf *c, nvk_image *img, int depth, uint32_t level, uint32_t slice, uint32_t nlayers,
                                   uint32_t vkfmt, int a8, void **out, uint32_t *w, uint32_t *h)
{
    if (nlayers <= 1 && !(depth && (level || slice || img->layers > 1 || img->mips > 1)))
        return nvmtl_vk_cmd_attachment_view_fmt(c, img, depth, level, slice, vkfmt, a8, out, w, h);
    if (!nlayers) nlayers = 1;
    const uint32_t mips = img->mips ? img->mips : 1, layers = nvmtl_vk_slices(img, level);
    *out = NULL;
    if (level >= mips || slice > layers || nlayers > layers - slice) {
        nvlog("encoder: par1 attachment level %u slices [%u,%u) is outside the image (%u level(s), %u slice(s)) — pass REFUSED", level, slice, slice + nlayers, mips, layers);
        return -1; }
    // A layered colour attachment over a 3D texture's depth planes (Metal renderTargetArrayLength > 1 on a 3D texture; Blender
    // Eevee's volume passes) is a 2D-array view of one level of the 3D image, which Vulkan allows for an image created
    // 2D_ARRAY_COMPATIBLE (all our 3D colour images, nvmtl_vk_image_create).
    if (img->mtl_type == 7 && (depth || !(img->vkflags & VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT))) { nvlog("encoder: par1 a %s 3D attachment is not carried — pass REFUSED", depth ? "depth" : "layered (not 2D_ARRAY_COMPATIBLE)"); return -1; }
    *w = img->w >> level ? img->w >> level : 1u; *h = img->h >> level ? img->h >> level : 1u;
    const uint32_t eff_fmt = depth ? img->fmt : (vkfmt ? vkfmt : img->fmt);
    (void)a8; /* Framebuffer color & input attachments always require identity swizzle (a8 = 0). */
    const uint8_t eff_a8 = 0u;
    const uint32_t eff_vt = depth
        ? (nlayers > 1 ? 3u : 2u)
        : (nlayers > 1 ? (img->mtl_type <= 1 ? 1u : img->mtl_type == 8 ? 8u : 3u) : (img->mtl_type <= 1 ? 0u : (img->mtl_type == 4 || img->mtl_type == 8) ? 4u : 2u));
    uint32_t icnt = 0u;
    VkImageView cached = nvmtl_av_cache_lookup((VkImage)img->img, eff_fmt, level, slice, nlayers, depth ? 1u : 0u, eff_a8, (uint8_t)eff_vt, &icnt);
    if (cached) { *out = (void *)cached; return 0; }
    void *v = NULL;
    if (depth) {
        VkImageAspectFlags asp = img->fmt == VK_FORMAT_S8_UINT ? VK_IMAGE_ASPECT_STENCIL_BIT
                               : (VkImageAspectFlags)(VK_IMAGE_ASPECT_DEPTH_BIT | (nvmtl_fmt_stencil(img->fmt) ? VK_IMAGE_ASPECT_STENCIL_BIT : 0));
        VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, (VkImage)img->img,
            nlayers > 1 ? VK_IMAGE_VIEW_TYPE_2D_ARRAY : VK_IMAGE_VIEW_TYPE_2D, (VkFormat)img->fmt, { 0 }, { asp, level, 1, slice, nlayers } };
        VkImageView vv = VK_NULL_HANDLE;
        VkResult r = pvkCreateImageView(g_dev, &vci, NULL, &vv);
        if (r != VK_SUCCESS) { nvlog("encoder: par1 depth attachment view level %u slices [%u,%u) -> %d — pass REFUSED", level, slice, slice + nlayers, r); return -1; }
        v = (void *)vv;
    } else {
        if (nvmtl_vk_image_view_create_range(img, eff_fmt, 0, level, 1, slice, nlayers, eff_vt, &v)) return -1;
    }
    if (icnt < NVMTL_AV_PER_IMAGE_MAX) {
        VkImageView stored = nvmtl_av_cache_store((VkImage)img->img, eff_fmt, level, slice, nlayers, depth ? 1u : 0u, eff_a8, (uint8_t)eff_vt, (VkImageView)v);
        if (stored) { *out = (void *)stored; return 0; }
    }
    if (nvmtl_vk_cmd_retire_view(c, v)) return -1;
    *out = v; return 0;
}
static VkResolveModeFlagBits nvmtl_resolve_mode(uint32_t mtlp1, int stencil)
{
    if (!mtlp1) return VK_RESOLVE_MODE_NONE;
    uint32_t f = mtlp1 - 1;
    VkResolveModeFlagBits m = stencil ? VK_RESOLVE_MODE_SAMPLE_ZERO_BIT : f == 1 ? VK_RESOLVE_MODE_MIN_BIT : f == 2 ? VK_RESOLVE_MODE_MAX_BIT : VK_RESOLVE_MODE_SAMPLE_ZERO_BIT;
    uint32_t have = stencil ? g_dsr_stencil_modes : g_dsr_depth_modes;
    if (!(have & m)) { static int said; if (said++ < 4) nvlog("encoder: par1 %s resolve mode 0x%x is not offered by this device (0x%x) — sample 0", stencil ? "stencil" : "depth", m, have); m = VK_RESOLVE_MODE_SAMPLE_ZERO_BIT; }
    return m;
}
static VkResult nvmtl_make_render_pass_shape_ex(const nvk_pipeline *p, uint32_t load, uint32_t load_dontcare,
                                                uint32_t store_discard, int force_general,
                                                uint32_t prm, uint32_t dmode, uint32_t smode, VkRenderPass *out)
{
    if (!pvkCreateRenderPass2) return VK_ERROR_FEATURE_NOT_PRESENT;
    load_dontcare &= ~load;
    VkSampleCountFlagBits sc = (VkSampleCountFlagBits)(p->samples > 1 ? p->samples : 1);
    int ms = p->samples > 1, anyres = 0;
    uint32_t cf[NVMTL_NCOL], rmask, ncol = nvmtl_rt_shape(p, cf, &rmask);
    VkAttachmentDescription2 atts[2 * NVMTL_NCOL + 2]; uint32_t n = 0;
    VkAttachmentReference2 cref[NVMTL_NCOL], rref[NVMTL_NCOL];
    VkAttachmentReference2 dref = { VK_STRUCTURE_TYPE_ATTACHMENT_REFERENCE_2, NULL, VK_ATTACHMENT_UNUSED, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, 0 };
    VkAttachmentReference2 drref = dref;
    for (uint32_t i = 0; i < ncol; i++) {
        cref[i] = rref[i] = (VkAttachmentReference2){ VK_STRUCTURE_TYPE_ATTACHMENT_REFERENCE_2, NULL, VK_ATTACHMENT_UNUSED, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, 0 };
        if (!cf[i]) continue;
        const int ld = (load & NVMTL_LOAD_COLOUR(i)) != 0;
        const int dc = !ld && (load_dontcare & NVMTL_LOAD_COLOUR(i)) != 0;
        cref[i].attachment = n;
        const VkImageLayout outside = force_general & NVMTL_GENERAL_COLOR(i) ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        atts[n++] = (VkAttachmentDescription2){ VK_STRUCTURE_TYPE_ATTACHMENT_DESCRIPTION_2, NULL, 0, (VkFormat)cf[i], sc,
            ld ? VK_ATTACHMENT_LOAD_OP_LOAD : dc ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR,
            VK_ATTACHMENT_STORE_OP_STORE,
            VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_DONT_CARE,
            ld ? outside : VK_IMAGE_LAYOUT_UNDEFINED, outside };
    }
    if (p->has_depth) {
        const int dl = (load & NVMTL_LOAD_DEPTH) != 0;
        const int ddc = !dl && (load_dontcare & NVMTL_LOAD_DEPTH) != 0;
        const int sl = p->has_stencil ? (load & NVMTL_LOAD_STENCIL) != 0 : dl;
        const int sdc = p->has_stencil ? (!sl && (load_dontcare & NVMTL_LOAD_STENCIL) != 0) : ddc;
        dref.attachment = n;
        atts[n++] = (VkAttachmentDescription2){ VK_STRUCTURE_TYPE_ATTACHMENT_DESCRIPTION_2, NULL, 0, (VkFormat)(p->dfmt ? p->dfmt : VK_FORMAT_D32_SFLOAT), sc,
            dl ? VK_ATTACHMENT_LOAD_OP_LOAD : ddc ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR,
            VK_ATTACHMENT_STORE_OP_STORE,
            sl ? VK_ATTACHMENT_LOAD_OP_LOAD : !p->has_stencil ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : sdc ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR,
            !p->has_stencil ? VK_ATTACHMENT_STORE_OP_DONT_CARE : VK_ATTACHMENT_STORE_OP_STORE,
            (dl || (p->has_stencil && sl)) ? VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_UNDEFINED,
            VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL };
    }
    for (uint32_t i = 0; ms && i < ncol; i++) {
        if (!cf[i] || !(prm & (1u << i))) continue;
        rref[i].attachment = n; anyres = 1;
        atts[n++] = (VkAttachmentDescription2){ VK_STRUCTURE_TYPE_ATTACHMENT_DESCRIPTION_2, NULL, 0, (VkFormat)cf[i], VK_SAMPLE_COUNT_1_BIT,
            VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_STORE, VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_DONT_CARE,
            VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL };
    }
    VkResolveModeFlagBits dm = VK_RESOLVE_MODE_NONE, sm = VK_RESOLVE_MODE_NONE;
    const uint32_t df = p->dfmt ? p->dfmt : VK_FORMAT_D32_SFLOAT;
    if (ms && p->has_depth && (dmode || smode)) {
        dm = df == VK_FORMAT_S8_UINT ? VK_RESOLVE_MODE_NONE : nvmtl_resolve_mode(dmode, 0);
        sm = p->has_stencil ? nvmtl_resolve_mode(smode, 1) : VK_RESOLVE_MODE_NONE;
        if (dm && sm && dm != sm && !g_dsr_indep) dm = sm = VK_RESOLVE_MODE_SAMPLE_ZERO_BIT;
        if (p->has_stencil && df != VK_FORMAT_S8_UINT && (!dm || !sm) && !g_dsr_indep_none) { if (!dm) dm = VK_RESOLVE_MODE_SAMPLE_ZERO_BIT; if (!sm) sm = VK_RESOLVE_MODE_SAMPLE_ZERO_BIT; }
        drref.attachment = n;
        atts[n++] = (VkAttachmentDescription2){ VK_STRUCTURE_TYPE_ATTACHMENT_DESCRIPTION_2, NULL, 0, (VkFormat)df, VK_SAMPLE_COUNT_1_BIT,
            VK_ATTACHMENT_LOAD_OP_LOAD, VK_ATTACHMENT_STORE_OP_STORE,
            VK_ATTACHMENT_LOAD_OP_LOAD, VK_ATTACHMENT_STORE_OP_STORE,
            VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL };
    }
    VkSubpassDescriptionDepthStencilResolve dsr = { VK_STRUCTURE_TYPE_SUBPASS_DESCRIPTION_DEPTH_STENCIL_RESOLVE, NULL, dm, sm, &drref };
    VkAttachmentReference2 iref2[NVMTL_NCOL];
    const int input_att = nvmtl_fbfetch_on() && ncol > 0 && p->fetch_mask != 0;
    // GENERAL changes layouts only. Keep the same self-dependency as the pipeline pass.
    const int pass_fetch = ncol > 0 && (input_att || force_general);
    for (uint32_t i = 0; pass_fetch && i < ncol; i++) {
        if (cref[i].attachment != VK_ATTACHMENT_UNUSED) cref[i].layout = VK_IMAGE_LAYOUT_GENERAL;
        if (input_att) {
            iref2[i] = (VkAttachmentReference2){ VK_STRUCTURE_TYPE_ATTACHMENT_REFERENCE_2, NULL, cref[i].attachment, VK_IMAGE_LAYOUT_GENERAL,
                                                 cref[i].attachment != VK_ATTACHMENT_UNUSED ? VK_IMAGE_ASPECT_COLOR_BIT : 0 };
        }
    }
    VkSubpassDescription2 sp = { VK_STRUCTURE_TYPE_SUBPASS_DESCRIPTION_2, drref.attachment != VK_ATTACHMENT_UNUSED ? (const void *)&dsr : NULL, 0,
        VK_PIPELINE_BIND_POINT_GRAPHICS, 0, input_att ? ncol : 0, input_att ? iref2 : NULL, ncol, ncol ? cref : NULL, anyres ? rref : NULL, p->has_depth ? &dref : NULL, 0, NULL };
    const int tight = nvmtl_tight_subpass_deps_on() && !p->tess;
    const VkPipelineStageFlags dep0_src_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
           | (p->has_depth ? VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkPipelineStageFlags dep0_dst_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT
           | (p->has_depth ? (VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT) : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkAccessFlags dep0_src_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT
           | (p->has_depth ? VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0))
        : VK_ACCESS_MEMORY_WRITE_BIT;
    const VkAccessFlags dep0_dst_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT
           | VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT
           | VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | VK_ACCESS_INDEX_READ_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT
           | (input_att ? VK_ACCESS_INPUT_ATTACHMENT_READ_BIT : 0)
           | (p->has_depth ? (VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT) : 0))
        : (VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT);
    const VkPipelineStageFlags dep1_src_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | (p->has_depth ? VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkPipelineStageFlags dep1_dst_stg = tight
        ? (VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
           | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT
           | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT
           | (p->has_depth ? (VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT) : 0))
        : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkAccessFlags dep1_src_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT
           | (p->has_depth ? VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0))
        : VK_ACCESS_MEMORY_WRITE_BIT;
    const VkAccessFlags dep1_dst_acc = tight
        ? (VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT
           | VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT
           | VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | VK_ACCESS_INDEX_READ_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT
           | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT
           | (p->has_depth ? (VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT) : 0))
        : (VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT);
    const VkSubpassDependency2 deps2[3] = {
        { VK_STRUCTURE_TYPE_SUBPASS_DEPENDENCY_2, NULL, VK_SUBPASS_EXTERNAL, 0, dep0_src_stg, dep0_dst_stg, dep0_src_acc, dep0_dst_acc, 0, 0 },
        { VK_STRUCTURE_TYPE_SUBPASS_DEPENDENCY_2, NULL, 0, VK_SUBPASS_EXTERNAL, dep1_src_stg, dep1_dst_stg, dep1_src_acc, dep1_dst_acc, 0, 0 },
        { VK_STRUCTURE_TYPE_SUBPASS_DEPENDENCY_2, NULL, 0, 0, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
          VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, (input_att ? VK_ACCESS_INPUT_ATTACHMENT_READ_BIT : 0u) | VK_ACCESS_SHADER_READ_BIT, VK_DEPENDENCY_BY_REGION_BIT, 0 } };
    VkRenderPassCreateInfo2 rci = { VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO_2, NULL, 0, n, atts, 1, &sp, ncol ? 3u : 2u, deps2, 0, NULL };
    return pvkCreateRenderPass2(g_dev, &rci, NULL, out);
}
typedef struct { uint64_t identity; uint32_t load, load_dontcare, store_discard, force_general, prm, dmode, smode, dfmt; void *rp; } nvmtl_shape_rp;
static uint64_t g_shape_identity;
static nvmtl_shape_rp *g_srp; static uint32_t g_nsrp, g_csrp;
#define NVMTL_SRP_MAX 65536
static void nvmtl_shape_identify(nvk_pipeline *p)
{
    pthread_mutex_lock(&g_rpv_lock);
    if (!p->shape_identity && g_shape_identity != UINT64_MAX) p->shape_identity = ++g_shape_identity;
    pthread_mutex_unlock(&g_rpv_lock);
}
static void *nvmtl_rp_shape_variant_ex(nvk_pipeline *p, uint32_t load, uint32_t load_dontcare, uint32_t store_discard,
                                       int force_general, uint32_t prm, uint32_t dmode, uint32_t smode)
{
    uint32_t cf[NVMTL_NCOL], rmask, ncol = nvmtl_rt_shape(p, cf, &rmask), keep = 0;
    for (uint32_t i = 0; i < ncol; i++) if (cf[i]) keep |= NVMTL_LOAD_COLOUR(i);
    if (p->has_depth) keep |= NVMTL_LOAD_DEPTH | (p->has_stencil ? NVMTL_LOAD_STENCIL : 0u);
    load &= keep;
    load_dontcare &= keep & ~load;
    store_discard &= keep;
    const uint32_t fg = force_general;
    void *rp = NULL;
    pthread_mutex_lock(&g_rpv_lock);
    if (!p->shape_identity) {
        if (g_shape_identity == UINT64_MAX) { pthread_mutex_unlock(&g_rpv_lock); return NULL; }
        p->shape_identity = ++g_shape_identity;
    }
    for (uint32_t i = 0; i < g_nsrp; i++)
        if (g_srp[i].identity == p->shape_identity && g_srp[i].load == load &&
            g_srp[i].load_dontcare == load_dontcare && g_srp[i].store_discard == store_discard &&
            g_srp[i].force_general == fg && g_srp[i].prm == prm &&
            g_srp[i].dmode == dmode && g_srp[i].smode == smode && g_srp[i].dfmt == p->dfmt) { rp = g_srp[i].rp; break; }
    if (!rp && g_nsrp == g_csrp && g_csrp < NVMTL_SRP_MAX) {
        uint32_t cap = g_csrp ? g_csrp * 2u : 16u;
        nvmtl_shape_rp *gx = (nvmtl_shape_rp *)realloc(g_srp, cap * sizeof *gx);
        if (gx) { g_srp = gx; g_csrp = cap; }
    }
    if (!rp && g_nsrp < g_csrp) {
        VkRenderPass made = VK_NULL_HANDLE;
        VkResult r = nvmtl_make_render_pass_shape_ex(p, load, load_dontcare, store_discard, force_general, prm, dmode, smode, &made);
        if (r == VK_SUCCESS) {
            g_srp[g_nsrp++] = (nvmtl_shape_rp){ p->shape_identity, load, load_dontcare, store_discard, fg, prm, dmode, smode, p->dfmt, (void *)made }; rp = (void *)made;
            nvlog("vk: par1 resolve-shape render pass made (%u colour slot(s), %u samples, resolves colour 0x%x of 0x%x, depth filter %d, stencil filter %d, load 0x%x)",
                  ncol, p->samples, prm, rmask, (int)dmode - 1, (int)smode - 1, load);
        } else nvlog("vk: par1 resolve-shape vkCreateRenderPass2 -> %d (%s)", r, pvkCreateRenderPass2 ? "the device refused it" : "vkCreateRenderPass2 not loaded");
    } else if (!rp) nvlog("vk: par1 resolve-shape list full (%u) — this pass is REFUSED", g_nsrp);
    pthread_mutex_unlock(&g_rpv_lock);
    return rp;
}
int nvmtl_vk_image_view_create_range_swz(nvk_image *img, uint32_t vkfmt, int a8, uint32_t aspect, uint32_t baseLevel, uint32_t levelCount, uint32_t baseLayer,
                                         uint32_t layerCount, uint32_t mtl_view_type, const uint8_t mtl_swz[4], void **out_view)
{
    if (img && a8 && img->fmt == VK_FORMAT_A8_UNORM_KHR) { vkfmt = img->fmt; a8 = 0; }
    void *v = NULL;
    if (nvmtl_vk_image_view_create_range_aspect(img, vkfmt, a8, aspect, baseLevel, levelCount, baseLayer, layerCount, mtl_view_type, &v)) return -1;
    pvkDestroyImageView(g_dev, (VkImageView)v, NULL);
    static const VkComponentSwizzle a8map[6] = { VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ONE, VK_COMPONENT_SWIZZLE_ZERO,
                                                 VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_R };
    VkComponentSwizzle m[4];
    for (int i = 0; i < 4; i++) {
        uint8_t s = mtl_swz[i] <= 5 ? mtl_swz[i] : (uint8_t)(2 + i);
        m[i] = a8 ? a8map[s] : (VkComponentSwizzle)(s + 1);
    }
    const uint32_t mips = img->mips ? img->mips : 1, layers = img->layers ? img->layers : 1;
    if (!levelCount) levelCount = mips - baseLevel;
    if (!layerCount) layerCount = layers - baseLayer;
    VkImageViewType vt = mtl_view_type == 0 ? VK_IMAGE_VIEW_TYPE_1D : mtl_view_type == 1 ? VK_IMAGE_VIEW_TYPE_1D_ARRAY : (mtl_view_type == 3 || mtl_view_type == 8) ? VK_IMAGE_VIEW_TYPE_2D_ARRAY
                       : mtl_view_type == 5 ? VK_IMAGE_VIEW_TYPE_CUBE : mtl_view_type == 6 ? VK_IMAGE_VIEW_TYPE_CUBE_ARRAY : mtl_view_type == 7 ? VK_IMAGE_VIEW_TYPE_3D : VK_IMAGE_VIEW_TYPE_2D;
    if (mtl_view_type == 7) layerCount = 1;
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, (VkImage)img->img, vt, (VkFormat)vkfmt, { m[0], m[1], m[2], m[3] },
        { (VkImageAspectFlags)aspect, baseLevel, levelCount, baseLayer, layerCount } };
    VkImageViewUsageCreateInfo uci;
    int vg = nvmtl_vk_view_guard(img, vkfmt, a8, vci.viewType, vci.subresourceRange.levelCount, &uci, "image_view_create(swizzle)");
    if (vg < 0) return -1;
    if (vg > 0) {
        uci.usage &= ~(VkImageUsageFlags)VK_IMAGE_USAGE_STORAGE_BIT; vci.pNext = &uci; }
    else { uci = (VkImageViewUsageCreateInfo){ VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO, NULL,
               (VkImageUsageFlags)(img->usage ? img->usage : (VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT)) & ~(VkImageUsageFlags)VK_IMAGE_USAGE_STORAGE_BIT };
           if (uci.usage) vci.pNext = &uci; }
    if (aspect != VK_IMAGE_ASPECT_COLOR_BIT && vci.pNext) uci.usage &= VK_IMAGE_USAGE_SAMPLED_BIT;   /* attachments take the view without a swizzle */
    VkImageView vv = VK_NULL_HANDLE;
    VKCK(pvkCreateImageView(g_dev, &vci, NULL, &vv), "vkCreateImageView(swizzle)");
    *out_view = vv;
    return 0;
}
int nvmtl_vk_pass_kind(const nvk_pass *ps)
{
    int legacy = ps->col[0] && ps->colview[0] == ps->col[0]->view && !ps->res[0] && !ps->ds && !ps->dsview;
    int allLoad = 1, anyRes = 0, any = 0;
    const uint32_t keepMask = ps->load | ps->load_dontcare;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        if (!ps->col[i]) continue;
        if (i) legacy = 0;
        any = 1;
        if (!(keepMask & NVMTL_LOAD_COLOUR(i))) allLoad = 0;
        if (ps->res[i]) anyRes = 1;
    }
    if (ps->ds) {
        any = 1;
        if (!(keepMask & NVMTL_LOAD_DEPTH) || (nvmtl_fmt_stencil(ps->ds->fmt) && !(keepMask & NVMTL_LOAD_STENCIL))) allLoad = 0;
    }
    if (ps->dres || ps->layers > 1) { legacy = 0; anyRes |= ps->dres != NULL; }
    if (legacy && ps->col[0]->samples <= 1) return 0;
    if (!any || (allLoad && !anyRes)) return 1;
    return 2;
}

#include "nvmtl_stencil_resolve_spv.h"

static int nvmtl_stencil_pipeline(nvk_pipeline *p, uint32_t fmt)
{
    if (ensure_descriptors()) return -1;
    VkRenderPass rp;
    p->dfmt = fmt; p->has_depth = p->has_stencil = 1;
    p->samples = 1; p->shared_rp = 1;
    VKCK(nvmtl_shared_render_pass(p, 0, &rp), "stencil resolve render pass");
    p->rp = rp;
    VkPushConstantRange push = { VK_SHADER_STAGE_FRAGMENT_BIT, 0, 12 };
    VkPipelineLayoutCreateInfo li = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, 1, &g_setLayout, 1, &push };
    VKCK(nvmtl_opaque_CreatePipelineLayout(g_dev, &li, NULL, &p->layout), "stencil resolve layout");

    VkShaderModuleCreateInfo modules[] = {
        { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, sizeof nvmtl_stencil_resolve_vert, nvmtl_stencil_resolve_vert },
        { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, sizeof nvmtl_stencil_resolve_frag, nvmtl_stencil_resolve_frag } };
    VkPipelineShaderStageCreateInfo stages[] = {
        { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_VERTEX_BIT, NULL, "main" },
        { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_FRAGMENT_BIT, NULL, "main" } };
    VkPipelineVertexInputStateCreateInfo vi = { VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO };
    VkPipelineInputAssemblyStateCreateInfo ia = { VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, NULL, 0, VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST };
    VkPipelineViewportStateCreateInfo vp = { VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, NULL, 0, 1, NULL, 1 };
    VkPipelineRasterizationStateCreateInfo rs = { VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, .lineWidth = 1 };
    VkPipelineMultisampleStateCreateInfo ms = { VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, NULL, 0, VK_SAMPLE_COUNT_1_BIT };
    VkStencilOpState replace = { VK_STENCIL_OP_KEEP, VK_STENCIL_OP_REPLACE, VK_STENCIL_OP_KEEP, VK_COMPARE_OP_ALWAYS, 255, 0, 255 };
    VkPipelineDepthStencilStateCreateInfo ds = { VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO, NULL, 0,
        VK_TRUE, VK_FALSE, VK_COMPARE_OP_ALWAYS, VK_FALSE, VK_TRUE, replace, replace };
    VkPipelineColorBlendStateCreateInfo cb = { VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO };
    VkDynamicState dyn[] = { VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR, VK_DYNAMIC_STATE_STENCIL_WRITE_MASK, VK_DYNAMIC_STATE_DEPTH_WRITE_ENABLE };
    VkPipelineDynamicStateCreateInfo dc = { VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, NULL, 0, 4, dyn };
    VkGraphicsPipelineCreateInfo gp = { VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, NULL, 0, 2, stages,
        &vi, &ia, NULL, &vp, &rs, &ms, &ds, &cb, &dc, p->layout, rp, 0, VK_NULL_HANDLE, -1 };
    VkResult r = pvkCreateShaderModule(g_dev, &modules[0], NULL, &stages[0].module);
    if (r == VK_SUCCESS) {
        r = pvkCreateShaderModule(g_dev, &modules[1], NULL, &stages[1].module);
        if (r == VK_SUCCESS) {
            r = nvmtl_opaque_CreateGraphicsPipelines(g_dev, nvmtl_device_pcache(), 1, &gp, NULL, &p->pipe);
            pvkDestroyShaderModule(g_dev, stages[1].module, NULL);
        }
        pvkDestroyShaderModule(g_dev, stages[0].module, NULL);
    }
    if (r == VK_SUCCESS) return 0;
    pvkDestroyPipelineLayout(g_dev, p->layout, NULL);
    p->layout = NULL;
    nvlog("vk: stencil resolve pipeline -> %d", r);
    return -1;
}

int nvmtl_vk_cmd_resolve_stencil(nvk_cmdbuf *c, const nvk_pass *ps)
{
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static nvk_pipeline pipelines[VK_FORMAT_D32_SFLOAT_S8_UINT - VK_FORMAT_D16_UNORM_S8_UINT + 1];
    nvk_image *src = ps->ds, *dst = ps->dres;
    if (c->in_rp || !src || !dst) return -1;
    const int combined = src->fmt >= VK_FORMAT_D16_UNORM_S8_UINT && src->fmt <= VK_FORMAT_D32_SFLOAT_S8_UINT;
    const uint32_t filter = ps->dresmode ? ps->dresmode - 1 : ps->stencil_depth_filter;
    const uint32_t mode = filter == 1 ? VK_RESOLVE_MODE_MIN_BIT : filter == 2 ? VK_RESOLVE_MODE_MAX_BIT : VK_RESOLVE_MODE_SAMPLE_ZERO_BIT;
    if (!ps->stencil_depth_filter && (!combined || g_dsr_indep_none) && pvkCreateRenderPass2 &&
        ((ps->dresmode ? g_dsr_depth_modes : g_dsr_stencil_modes) & mode))
        return nvmtl_vk_cmd_empty_pass(c, ps);
    if (!combined || dst->fmt != src->fmt) return -1;   // the pass below names a stencil
    nvk_pipeline *p = &pipelines[src->fmt - VK_FORMAT_D16_UNORM_S8_UINT];
    pthread_mutex_lock(&lock);
    int ready = p->pipe || !nvmtl_stencil_pipeline(p, src->fmt);
    pthread_mutex_unlock(&lock);
    if (!ready) return -1;
    int rc = -1;

    const int shader_depth = ps->dresmode != 0;
    const nvmtl_sample_pattern pattern = c->sample_pattern;
    const VkPipelineStageFlags tests = VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
    const VkAccessFlags access = VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
    img_to(c, src, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
    if (dst->layout == VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL) {
        // Native resolve writes must reach the depth load even without a layout change.
        VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, access };
        pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, tests, 0, 1, &mb, 0, NULL, 0, NULL);
    } else img_to(c, dst, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, access, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, tests);
    for (uint32_t layer = 0; layer < (ps->layers ? ps->layers : 1); ++layer) {
        VkDescriptorSet set = nvmtl_alloc_set(c);
        if (!set) goto restore;
        VkDescriptorImageInfo images[2];
        VkWriteDescriptorSet writes[2];
        _Static_assert(NVMTL_NBUF == 32, "stencil resolve shader uses texture bindings 32 and 33");
        for (unsigned i = 0; i < 2; ++i) {
            void *view;
            uint32_t aspect = i ? VK_IMAGE_ASPECT_STENCIL_BIT : VK_IMAGE_ASPECT_DEPTH_BIT;
            if (nvmtl_vk_image_view_create_range_aspect(src, src->fmt, 0, aspect, ps->ds_level, 1, ps->ds_layer + layer, 1, 4, &view) ||
                nvmtl_vk_cmd_retire_view(c, view)) goto restore;
            images[i] = (VkDescriptorImageInfo){ NULL, view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
            writes[i] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, NVMTL_NBUF + i, 0, 1,
                                               VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, &images[i] };
        }
        pvkUpdateDescriptorSets(g_dev, 2, writes, 0, NULL);
        // Only clear stencil inside the render area. The destination layout is already tracked above.
        nvk_pass pass = { .dsview = ps->dresview, .w = ps->w, .h = ps->h, .load = shader_depth ? NVMTL_LOAD_ALL : NVMTL_LOAD_DEPTH };
        uint32_t w, h;
        if (ps->layers > 1 && nvmtl_vk_cmd_attachment_view_n(c, dst, 1, ps->dres_level, ps->dres_layer + layer, 1, 0, 0, &pass.dsview, &w, &h)) goto restore;
        if (nvmtl_vk_cmd_begin_pass(c, &pass, p)) goto restore;
        uint32_t zero = 0;
        nvmtl_bind_graphics_sets(c, p->layout, 1, &set, nvmtl_table_ubo(), &zero);
        // A zero write mask selects the optional depth-only draw, including pixels with stencil 0.
        uint32_t args[] = { filter ? src->samples : 1, filter == 2, 0 };
        for (unsigned i = shader_depth ? 0 : 1; i <= (shader_depth ? 0 : 8); i++) {
            args[2] = i ? 1u << (i - 1) : 0;
            if (i <= 1) pvkCmdSetDepthWriteEnable(c->cb, i == 0);
            pvkCmdSetStencilWriteMask(c->cb, VK_STENCIL_FACE_FRONT_AND_BACK, args[2]);
            pvkCmdPushConstants(c->cb, p->layout, VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof args, args);
            c->pushed_layout = NULL;
            pvkCmdDraw(c->cb, 3, 1, 0, 0);
        }
        nvmtl_vk_cmd_end_render(c);
        // Static pipeline state invalidates cached Metal dynamic state.
        c->depth_state_set = c->stencil_state_set = c->stencil_ops_set = c->stencil_ref_set = 0;
        c->cull_set = c->blend_color_set = c->line_width_set = c->poly_set = c->provoking_set = c->depth_clip_set = c->depth_bias_set = 0;
    }
    img_to(c, dst, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, access, VK_ACCESS_SHADER_READ_BIT, tests,
           VK_PIPELINE_STAGE_ALL_GRAPHICS_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
    rc = 0;
restore:
    c->sample_pattern = pattern;
    img_to(c, src, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL, VK_ACCESS_SHADER_READ_BIT, access, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, tests);
    return rc;
}

// Resolve-only passes also use this cache. Keep pipeline addresses stable as it grows.
typedef struct nvmtl_shape { nvk_rtsig k; uint32_t rmask; nvk_pipeline p; struct nvmtl_shape *next; } nvmtl_shape;
static nvmtl_shape *g_shapes;
int nvmtl_vk_cmd_empty_pass(nvk_cmdbuf *c, const nvk_pass *ps)
{
    nvk_rtsig k; memset(&k, 0, sizeof k); uint32_t rmask = 0;
    const uint32_t samples = nvmtl_vk_pass_samples(ps);
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        if (!ps->col[i] || nvmtl_image_samples(ps->col[i]) != samples) continue;   // begin_pass clears it
        uint32_t vf = ps->colfmt[i] ? ps->colfmt[i] : ps->col[i]->fmt;
        if (!nvmtl_vk_format_color_supported(vf, ps->col[i]->vfl ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL)) continue;   // begin_pass clears it
        k.cfmts[i] = vf; k.ncol = i + 1;
        /* Vulkan wants one format for a resolve, but Mesa resolves through the two views and converts (sRGB, HDR to BGRA8). */
        if (ps->res[i]) rmask |= 1u << i;
    }
    if (ps->ds && nvmtl_image_samples(ps->ds) == samples) { k.has_depth = 1; k.dfmt = ps->ds->fmt; }
    k.samples = samples ? samples : 1u;
    if (k.samples == 1) rmask = 0;
    pthread_mutex_lock(&g_rpv_lock);
    nvk_pipeline *p = NULL;
    nvmtl_shape *shape;
    for (shape = g_shapes; shape; shape = shape->next)
        if (!memcmp(&shape->k, &k, sizeof k) && shape->rmask == rmask) { p = &shape->p; break; }
    if (!p && (shape = calloc(1, sizeof *shape))) {
        nvk_pipeline *q = &shape->p;
        q->ncol = k.ncol; memcpy(q->cfmts, k.cfmts, sizeof q->cfmts); q->cfmt = k.cfmts[0];
        q->has_depth = (int)k.has_depth; q->dfmt = k.dfmt; q->has_stencil = (uint32_t)nvmtl_fmt_stencil(k.dfmt); q->samples = k.samples; q->rmask = rmask;
        VkRenderPass made = VK_NULL_HANDLE; VkResult r = nvmtl_shared_render_pass(q, 0, &made);
        if (r == VK_SUCCESS) { q->rp = (void *)made; q->shared_rp = 1; shape->k = k; shape->rmask = rmask; shape->next = g_shapes; g_shapes = shape; p = q; }
        else { free(shape); nvlog("encoder: apps2 empty-pass vkCreateRenderPass -> %d", r); }
    }
    pthread_mutex_unlock(&g_rpv_lock);
    if (!p) return -1;
    if (nvmtl_vk_cmd_begin_pass(c, ps, p)) return -1;
    nvmtl_vk_cmd_end_render(c);
    return 0;
}
int nvmtl_vk_cmd_begin_render(nvk_cmdbuf *c, nvk_image *img, nvk_pipeline *p, const double clear[4])
{ return nvmtl_vk_cmd_begin_render_ex(c, img, p, clear, 0); }
/* One viewport and viewport arrays both build the Vulkan viewport here, so an array draws what a single one draws:
   a negative size flips and is passed on. */
static inline VkViewport nvmtl_vk_viewport(float x, float y, float w, float h, float zn, float zf)
{
    /* Vulkan requires minDepth/maxDepth in [0,1] and NVK asserts it (nvk_emit_viewport "0.0 <= zmin && zmin <= 1.0");
       Apple GPUs take any value. 1.10 crash reports (10-11, RTX 4060): mediaanalysisd's Live Text draw aborted there on
       every run. The !(>=) form also sends NaN to Metal's defaults, 0 and 1. */
    if (!(zn >= 0.0f)) zn = 0.0f; else if (zn > 1.0f) zn = 1.0f;
    if (!(zf >= 0.0f)) zf = isnan(zf) ? 1.0f : 0.0f; else if (zf > 1.0f) zf = 1.0f;
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h)) x = y = w = h = 0.0f;   /* covers nothing */
    return (VkViewport){ x, y + h, w, -h, zn, zf };
}
void nvmtl_vk_cmd_set_viewport(nvk_cmdbuf *c, float x, float y, float w, float h, float zn, float zf)
{
    const VkViewport vp = nvmtl_vk_viewport(x, y, w, h, zn, zf);
    zn = vp.minDepth; zf = vp.maxDepth;
    c->has_vp = !(x == 0.0f && y == 0.0f && w == (float)c->rp_w && h == (float)c->rp_h);
    if (c->vp_cmd_set && c->vp_x == x && c->vp_y == y && c->vp_w == w && c->vp_h == h && c->vp_zn == zn && c->vp_zf == zf)
        return;
    c->vp_x = x; c->vp_y = y; c->vp_w = w; c->vp_h = h; c->vp_zn = zn; c->vp_zf = zf; c->vp_cmd_set = 1;
    pvkCmdSetViewport(c->cb, 0, 1, &vp);
}
static inline int nvmtl_vk_viewport_valid(float x, float y, float w, float h)
{
    const float lo = g_lim.viewportBoundsRange[0], hi = g_lim.viewportBoundsRange[1];
    const float x1 = x + w, y1 = y + h;
    /* either sign of a size; NaN and infinity fail a comparison */
    return fabsf(w) <= g_lim.maxViewportDimensions[0] && fabsf(h) <= g_lim.maxViewportDimensions[1] &&
           x >= lo && x <= hi && x1 >= lo && x1 <= hi && y >= lo && y <= hi && y1 >= lo && y1 <= hi;
}
void nvmtl_vk_cmd_set_viewports_and_scissors(nvk_cmdbuf *c, const nvk_viewport *vps, uint32_t vp_count,
                                             const nvk_rect *scs, uint32_t sc_count)
{
    if (!c || !vps || vp_count < 2 || !g_multi_viewport) return;
    const uint32_t n = vp_count > g_max_viewports ? g_max_viewports : vp_count;
    VkViewport vk_vp[NVMTL_MAX_VIEWPORTS];
    VkRect2D vk_sc[NVMTL_MAX_VIEWPORTS];
    int any_dirty = 0;
    int32_t ux0 = 0, uy0 = 0, ux1 = 0, uy1 = 0;
    for (uint32_t i = 0; i < n; i++) {
        const nvk_viewport v = vps[i];
        if (!nvmtl_vk_viewport_valid(v.x, v.y, v.w, v.h)) {
            vk_vp[i] = (VkViewport){ 0.0f, 1.0f, 1.0f, -1.0f, 0.0f, 1.0f };
            vk_sc[i] = (VkRect2D){ { 0, 0 }, { 0, 0 } };
            continue;
        }
        vk_vp[i] = nvmtl_vk_viewport(v.x, v.y, v.w, v.h, v.zn, v.zf);
        vk_sc[i] = (i < sc_count && scs)
            ? (VkRect2D){ { scs[i].x, scs[i].y }, { scs[i].w, scs[i].h } }
            : (VkRect2D){ { 0, 0 }, { c->rp_w, c->rp_h } };
        if (!c->rp_w || !c->rp_h || !vk_sc[i].extent.width || !vk_sc[i].extent.height) continue;
        int32_t ix0 = 0, iy0 = 0, ix1 = (int32_t)c->rp_w, iy1 = (int32_t)c->rp_h;
        const double vx0 = floor((double)fminf(v.x, v.x + v.w));
        const double vx1 = ceil((double)fmaxf(v.x, v.x + v.w));
        const double vy0 = floor((double)fminf(v.y, v.y + v.h));
        const double vy1 = ceil((double)fmaxf(v.y, v.y + v.h));
        if (vx0 > (double)ix0) ix0 = (vx0 >= (double)ix1) ? ix1 : (int32_t)vx0;
        if (vy0 > (double)iy0) iy0 = (vy0 >= (double)iy1) ? iy1 : (int32_t)vy0;
        if (vx1 < (double)ix1) ix1 = (vx1 <= (double)ix0) ? ix0 : (int32_t)vx1;
        if (vy1 < (double)iy1) iy1 = (vy1 <= (double)iy0) ? iy0 : (int32_t)vy1;
        const int64_t sx1 = (int64_t)vk_sc[i].offset.x + vk_sc[i].extent.width;
        const int64_t sy1 = (int64_t)vk_sc[i].offset.y + vk_sc[i].extent.height;
        if (vk_sc[i].offset.x > ix0) ix0 = vk_sc[i].offset.x;
        if (vk_sc[i].offset.y > iy0) iy0 = vk_sc[i].offset.y;
        if (sx1 < ix1) ix1 = (int32_t)sx1;
        if (sy1 < iy1) iy1 = (int32_t)sy1;
        if (ix1 <= ix0 || iy1 <= iy0) continue;
        if (!any_dirty) { ux0 = ix0; uy0 = iy0; ux1 = ix1; uy1 = iy1; any_dirty = 1; }
        else {
            if (ix0 < ux0) ux0 = ix0; if (iy0 < uy0) uy0 = iy0;
            if (ix1 > ux1) ux1 = ix1; if (iy1 > uy1) uy1 = iy1;
        }
    }
    pvkCmdSetViewportWithCount(c->cb, n, vk_vp);
    pvkCmdSetScissorWithCount(c->cb, n, vk_sc);
    c->vp_cmd_set = 0; c->sc_cmd_set = 0;
    c->has_vp = 0; c->has_sc = 1;
    if (any_dirty) {
        c->sc_x = ux0; c->sc_y = uy0; c->sc_w = (uint32_t)(ux1 - ux0); c->sc_h = (uint32_t)(uy1 - uy0);
    } else {
        c->sc_x = 0; c->sc_y = 0; c->sc_w = 0; c->sc_h = 0;
    }
}
static void nvmtl_vk_zero_dummies(void)
{
    static int done;
    if (done) return;
    done = 1;
    nvk_image *imgs[2] = { &g_dummyImg, g_dummyStex.view ? &g_dummyStex : NULL };
    VkCommandPool pool = VK_NULL_HANDLE; VkCommandBuffer cb = VK_NULL_HANDLE; VkFence fence = VK_NULL_HANDLE;
    VkCommandPoolCreateInfo cpci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, NULL, 0, g_qfam };
    if (pvkCreateCommandPool(g_dev, &cpci, NULL, &pool) != VK_SUCCESS) { nvlog("vk: dummy zero-fill SKIPPED — vkCreateCommandPool failed; an unbound texture still samples uninitialised memory"); return; }
    VkCommandBufferAllocateInfo cbai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, NULL, pool, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1 };
    if (pvkAllocateCommandBuffers(g_dev, &cbai, &cb) != VK_SUCCESS) { nvlog("vk: dummy zero-fill SKIPPED — vkAllocateCommandBuffers failed; an unbound texture still samples uninitialised memory"); pvkDestroyCommandPool(g_dev, pool, NULL); return; }
    VkCommandBufferBeginInfo bi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, NULL, VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT, NULL };
    if (pvkBeginCommandBuffer(cb, &bi) != VK_SUCCESS) { nvlog("vk: dummy zero-fill SKIPPED — vkBeginCommandBuffer failed; an unbound texture still samples uninitialised memory"); pvkDestroyCommandPool(g_dev, pool, NULL); return; }
    VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
    VkClearColorValue zero; memset(&zero, 0, sizeof zero);
    for (int k = 0; k < 2; k++) {
        if (!imgs[k] || !imgs[k]->img) continue;
        VkImageLayout fin = (imgs[k] == &g_dummyStex) ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
        VkImageMemoryBarrier toDst = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
            0, VK_ACCESS_TRANSFER_WRITE_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)imgs[k]->img, range };
        pvkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toDst);
        pvkCmdClearColorImage(cb, (VkImage)imgs[k]->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &zero, 1, &range);
        VkImageMemoryBarrier toFin = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
            VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, fin,
            VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)imgs[k]->img, range };
        pvkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, NULL, 0, NULL, 1, &toFin);
        imgs[k]->layout = (uint32_t)fin;
    }
    if (pvkEndCommandBuffer(cb) != VK_SUCCESS) { nvlog("vk: dummy zero-fill SKIPPED — vkEndCommandBuffer failed; an unbound texture still samples uninitialised memory"); pvkDestroyCommandPool(g_dev, pool, NULL); return; }
    VkFenceCreateInfo fci = { VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, NULL, 0 };
    if (pvkCreateFence(g_dev, &fci, NULL, &fence) != VK_SUCCESS) { nvlog("vk: dummy zero-fill SKIPPED — vkCreateFence failed; an unbound texture still samples uninitialised memory"); pvkDestroyCommandPool(g_dev, pool, NULL); return; }
    VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, 0, NULL, NULL, 1, &cb, 0, NULL };
    pthread_mutex_lock(&nvmtl_submit_mutex);
    VkResult sr = (atomic_load_explicit(&g_state, memory_order_acquire) == 1)
                ? pvkQueueSubmit(g_queue, 1, &si, fence)
                : VK_ERROR_DEVICE_LOST;
    pthread_mutex_unlock(&nvmtl_submit_mutex);
    if (sr != VK_SUCCESS) { nvlog("vk: dummy zero-fill FAILED — vkQueueSubmit -> %d; an unbound texture still samples uninitialised memory", sr); pvkDestroyFence(g_dev, fence, NULL); pvkDestroyCommandPool(g_dev, pool, NULL); return; }
    VkResult wr = pvkWaitForFences(g_dev, 1, &fence, VK_TRUE, 2000000000ull);
    pvkDestroyFence(g_dev, fence, NULL);
    if (wr != VK_SUCCESS) { nvlog("vk: dummy zero-fill did not complete — vkWaitForFences -> %d; an unbound texture may still sample uninitialised memory", wr); return; }
    pvkDestroyCommandPool(g_dev, pool, NULL);
    g_dummies_ready = 1;
    nvlog("vk: dummy images ZEROED and transitioned (sampled -> SHADER_READ_ONLY_OPTIMAL%s) — a declared-but-unbound texture now reads opaque black, not uninitialised VRAM",
          g_dummyStex.view ? ", storage -> GENERAL" : "; no storage dummy");
}

int nvmtl_vk_cmd_clear_image(nvk_cmdbuf *c, nvk_image *img, const double clear[4])
{
    VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
    VkImageMemoryBarrier toDst = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
        VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_ACCESS_TRANSFER_WRITE_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toDst);
    VkClearColorValue cv; nvmtl_clear_colour(&cv, img->fmt, clear);
    pvkCmdClearColorImage(c->cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cv, 1, &range);
    VkImageMemoryBarrier toSrc = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
        VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                          0, 0, NULL, 0, NULL, 1, &toSrc);
    uint32_t *finalLayout = nvmtl_color_layout(c, img);
    if (!finalLayout) return -1;
    *finalLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    return 0;
}

// <barrierregion> a draw writes at most the intersection of its viewport and scissor (pass extent when unset):
// keep up to NVMTL_DIRTY_MAX pairwise-disjoint dirty rects, coalescing only overlapping/touching rects or minimal-waste on overflow.
static inline void nvmtl_dirty_note(nvk_cmdbuf *c) {
    if (!c->track_dirty || c->dr_state == 2) return;
    if (!c->rp_w || !c->rp_h) { c->dr_state = 2; c->dr_count = 0; return; }
    int32_t x0 = 0, y0 = 0, x1 = (int32_t)c->rp_w, y1 = (int32_t)c->rp_h;
    if (c->has_vp && isfinite(c->vp_x) && isfinite(c->vp_y) && isfinite(c->vp_w) && isfinite(c->vp_h)) {
        const double vx0 = floor((double)(c->vp_w >= 0.0f ? c->vp_x : c->vp_x + c->vp_w));
        const double vx1 = ceil((double)(c->vp_w >= 0.0f ? c->vp_x + c->vp_w : c->vp_x));
        const double vy0 = floor((double)(c->vp_h >= 0.0f ? c->vp_y : c->vp_y + c->vp_h));
        const double vy1 = ceil((double)(c->vp_h >= 0.0f ? c->vp_y + c->vp_h : c->vp_y));
        if (vx0 > (double)x0) x0 = (vx0 >= (double)x1) ? x1 : (int32_t)vx0;
        if (vy0 > (double)y0) y0 = (vy0 >= (double)y1) ? y1 : (int32_t)vy0;
        if (vx1 < (double)x1) x1 = (vx1 <= (double)x0) ? x0 : (int32_t)vx1;
        if (vy1 < (double)y1) y1 = (vy1 <= (double)y0) ? y0 : (int32_t)vy1;
    }
    if (c->has_sc) {
        const int64_t sx1 = (int64_t)c->sc_x + c->sc_w, sy1 = (int64_t)c->sc_y + c->sc_h;
        if (c->sc_x > x0) x0 = c->sc_x; if (c->sc_y > y0) y0 = c->sc_y;
        if (sx1 < x1) x1 = (int32_t)sx1; if (sy1 < y1) y1 = (int32_t)sy1;
    }
    if (x1 <= x0 || y1 <= y0) return;   // an empty scissor/viewport draws nothing
    if (c->dr_state == 0) {
        c->dr_x0 = x0; c->dr_y0 = y0; c->dr_x1 = x1; c->dr_y1 = y1;
        c->dr_rects[0] = (nvk_rect){ x0, y0, (uint32_t)(x1 - x0), (uint32_t)(y1 - y0) };
        c->dr_count = 1; c->dr_state = 1;
        return;
    }
    if (x0 < c->dr_x0) c->dr_x0 = x0; if (y0 < c->dr_y0) c->dr_y0 = y0;
    if (x1 > c->dr_x1) c->dr_x1 = x1; if (y1 > c->dr_y1) c->dr_y1 = y1;
    for (uint32_t i = 0; i < c->dr_count; i++) {
        const int32_t ex0 = c->dr_rects[i].x, ey0 = c->dr_rects[i].y;
        const int32_t ex1 = ex0 + (int32_t)c->dr_rects[i].w, ey1 = ey0 + (int32_t)c->dr_rects[i].h;
        if (ex0 <= x0 && ey0 <= y0 && ex1 >= x1 && ey1 >= y1) return;
    }
    for (;;) {
        int merged = 0;
        for (uint32_t i = 0; i < c->dr_count; i++) {
            const int32_t ex0 = c->dr_rects[i].x, ey0 = c->dr_rects[i].y;
            const int32_t ex1 = ex0 + (int32_t)c->dr_rects[i].w, ey1 = ey0 + (int32_t)c->dr_rects[i].h;
            if (x0 <= ex1 && x1 >= ex0 && y0 <= ey1 && y1 >= ey0) {
                if (ex0 < x0) x0 = ex0; if (ey0 < y0) y0 = ey0;
                if (ex1 > x1) x1 = ex1; if (ey1 > y1) y1 = ey1;
                c->dr_rects[i] = c->dr_rects[--c->dr_count];
                merged = 1;
                break;
            }
        }
        if (!merged) break;
    }
    if (c->dr_count < NVMTL_DIRTY_MAX) {
        c->dr_rects[c->dr_count++] = (nvk_rect){ x0, y0, (uint32_t)(x1 - x0), (uint32_t)(y1 - y0) };
        return;
    }
    uint32_t best = 0; uint64_t bestWaste = UINT64_MAX;
    const uint64_t newArea = (uint64_t)(uint32_t)(x1 - x0) * (uint64_t)(uint32_t)(y1 - y0);
    for (uint32_t i = 0; i < c->dr_count; i++) {
        const int32_t ex0 = c->dr_rects[i].x, ey0 = c->dr_rects[i].y;
        const int32_t ex1 = ex0 + (int32_t)c->dr_rects[i].w, ey1 = ey0 + (int32_t)c->dr_rects[i].h;
        const int32_t ux0 = x0 < ex0 ? x0 : ex0, uy0 = y0 < ey0 ? y0 : ey0;
        const int32_t ux1 = x1 > ex1 ? x1 : ex1, uy1 = y1 > ey1 ? y1 : ey1;
        const uint64_t uArea = (uint64_t)(uint32_t)(ux1 - ux0) * (uint64_t)(uint32_t)(uy1 - uy0);
        const uint64_t eArea = (uint64_t)c->dr_rects[i].w * (uint64_t)c->dr_rects[i].h;
        const uint64_t waste = uArea > (eArea + newArea) ? (uArea - eArea - newArea) : 0;
        if (waste < bestWaste) { bestWaste = waste; best = i; }
    }
    {
        const int32_t ex0 = c->dr_rects[best].x, ey0 = c->dr_rects[best].y;
        const int32_t ex1 = ex0 + (int32_t)c->dr_rects[best].w, ey1 = ey0 + (int32_t)c->dr_rects[best].h;
        if (ex0 < x0) x0 = ex0; if (ey0 < y0) y0 = ey0;
        if (ex1 > x1) x1 = ex1; if (ey1 > y1) y1 = ey1;
        c->dr_rects[best] = c->dr_rects[--c->dr_count];
    }
    for (;;) {
        int merged = 0;
        for (uint32_t i = 0; i < c->dr_count; i++) {
            const int32_t ex0 = c->dr_rects[i].x, ey0 = c->dr_rects[i].y;
            const int32_t ex1 = ex0 + (int32_t)c->dr_rects[i].w, ey1 = ey0 + (int32_t)c->dr_rects[i].h;
            if (x0 <= ex1 && x1 >= ex0 && y0 <= ey1 && y1 >= ey0) {
                if (ex0 < x0) x0 = ex0; if (ey0 < y0) y0 = ey0;
                if (ex1 > x1) x1 = ex1; if (ey1 > y1) y1 = ey1;
                c->dr_rects[i] = c->dr_rects[--c->dr_count];
                merged = 1;
                break;
            }
        }
        if (!merged) break;
    }
    c->dr_rects[c->dr_count++] = (nvk_rect){ x0, y0, (uint32_t)(x1 - x0), (uint32_t)(y1 - y0) };
}
int nvmtl_vk_snapshot_dirty(nvk_cmdbuf *c, int32_t *x, int32_t *y, uint32_t *w, uint32_t *h) {
    const unsigned s = c->dr_state; c->dr_state = 0; c->dr_count = 0;
    if (s == 1) { *x = c->dr_x0; *y = c->dr_y0; *w = (uint32_t)(c->dr_x1 - c->dr_x0); *h = (uint32_t)(c->dr_y1 - c->dr_y0); }
    return (int)s;
}
int nvmtl_vk_snapshot_dirty_rects(nvk_cmdbuf *c, nvk_rect *out, uint32_t max_rects, uint32_t *nrects) {
    const unsigned s = c->dr_state;
    const uint32_t n = c->dr_count;
    c->dr_state = 0; c->dr_count = 0;
    if (nrects) *nrects = 0;
    if (s != 1 || !out || !max_rects) return (int)s;
    if (n == 0) return 0;
    if (n <= max_rects) {
        memcpy(out, c->dr_rects, n * sizeof(nvk_rect));
        if (nrects) *nrects = n;
        return 1;
    }
    out[0] = (nvk_rect){ c->dr_x0, c->dr_y0, (uint32_t)(c->dr_x1 - c->dr_x0), (uint32_t)(c->dr_y1 - c->dr_y0) };
    if (nrects) *nrects = 1;
    return 1;
}
// the switch file is looked at once a second (disabled in release builds to avoid 1 Hz access() noise)
int nvmtl_region_on(void) {
#if NVMTL_RELEASE
    return 1;
#else
    static _Atomic uint64_t chk; static _Atomic int on = 1;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), last = atomic_load(&chk);
    if (now - last > 1000000000ull && atomic_compare_exchange_strong(&chk, &(uint64_t){last}, now))
        atomic_store(&on, access("/Library/GPUBundles/nobarrierregion", F_OK) != 0);
    return atomic_load(&on);
#endif
}
#define NVMTL_DRAW(c, DRAW) do { \
    if ((c)->skip_group) break; \
    nvmtl_dirty_note(c); \
    DRAW; \
} while (0)
/*
 * Metal orders [[color(n)]] reads per pixel between the primitives of one draw: a fragment reads what every earlier
 * triangle of the same draw wrote there. An input attachment read here is not ordered within a draw, and NVK has neither
 * rasterization-order attachment access nor fragment shader interlock. Core Animation draws a text cell's background, its
 * glyph and the cursor in one draw, so a later triangle could read the pixel before the erase landed and put the old
 * cursor's edge back (a one-pixel line left in Terminal). Small triangle-list draws whose pipeline reads the attachments
 * are drawn one triangle (and instance) at a time behind the same by-region barrier used between draws; instanced
 * triangle strips one instance at a time. Draws over
 * NVMTL_FETCH_SPLIT_MAX triangles (default 256; a game's full-screen blend) stay whole: splitting them would cost far more
 * than the ordering is worth there. NVMTL_FETCH_UNORDERED=1 draws every one whole.
 */
static int nvmtl_fetch_split(nvk_cmdbuf *c, uint32_t count, uint32_t instances)
{
    static int unordered = -1, maxTris = -1;
    if (unordered < 0) { const char *e = getenv("NVMTL_FETCH_UNORDERED"); unordered = e && e[0] == '1'; }
    if (maxTris < 0) { const char *e = getenv("NVMTL_FETCH_SPLIT_MAX"); maxTris = e ? atoi(e) : 1024; if (maxTris < 0) maxTris = 0; }
    if (!c->fetch_draw || unordered) return 0;
    // Core Animation draws text cells as one instanced quad strip; each instance is its own draw so a later cell or
    // the cursor reads what the earlier ones wrote (I-119: stale bands along Terminal's full rows)
    if (c->topo == 4 && instances > 1 && count >= 3) {
        static int maxInst = -1;
        if (maxInst < 0) { const char *e = getenv("NVMTL_FETCH_STRIP_MAX"); maxInst = e ? atoi(e) : 8192; if (maxInst < 0) maxInst = 0; }
        if (instances <= (uint32_t)maxInst) return 2;
        static int said3; if (said3++ < 2) nvlog("vk: framebuffer fetch strip draw of %u instances drawn whole (split limit %d)", instances, maxInst);
        return 0;
    }
    if (c->topo != 3) {
        static int said; if (said++ < 2) nvlog("vk: framebuffer fetch draw of MTLPrimitiveType %u is drawn whole - "
                                               "overlapping primitives in it can read stale colour", c->topo);
        return 0;
    }
    const uint64_t tris = (uint64_t)(count / 3) * instances;
    if (tris > (uint64_t)maxTris) {
        static int said2; if (said2++ < 2) nvlog("vk: framebuffer fetch draw of %llu triangles drawn whole (split limit %d)",
                                                 (unsigned long long)tris, maxTris);
        return 0;
    }
    return count > 3 || instances > 1;
}
void nvmtl_vk_cmd_draw(nvk_cmdbuf *c, uint32_t first, uint32_t count, uint32_t instances, uint32_t baseInstance)
{
    if (c->nobind || !instances) return;
    const uint32_t n = instances;
    nvmtl_self_tex_barrier(c);   // <wtl>
    const int split = nvmtl_fetch_split(c, count, n);
    if (split == 2) {
        for (uint32_t k = 0; k < n; k++) {
            nvmtl_fetch_barrier(c);
            NVMTL_DRAW(c, pvkCmdDraw(c->cb, count, 1, first, baseInstance + k));
        }
        return;
    }
    if (split) {
        for (uint32_t k = 0; k < n; k++) for (uint32_t i = 0; i + 3 <= count; i += 3) {
            nvmtl_fetch_barrier(c);
            NVMTL_DRAW(c, pvkCmdDraw(c->cb, 3, 1, first + i, baseInstance + k));
        }
        return;
    }
    if (c->fetch_draw) nvmtl_fetch_barrier(c);
    NVMTL_DRAW(c, pvkCmdDraw(c->cb, count, n, first, baseInstance));
}
void nvmtl_vk_cmd_set_scissor(nvk_cmdbuf *c, int32_t x, int32_t y, uint32_t w, uint32_t h)
{
    c->has_sc = !(x == 0 && y == 0 && w == c->rp_w && h == c->rp_h);
    if (c->sc_cmd_set && c->sc_x == x && c->sc_y == y && c->sc_w == w && c->sc_h == h) return;
    VkRect2D r = { { x, y }, { w, h } }; c->sc_x = x; c->sc_y = y; c->sc_w = w; c->sc_h = h; c->sc_cmd_set = 1;
    pvkCmdSetScissor(c->cb, 0, 1, &r);
}
void nvmtl_vk_cmd_bind_pipeline(nvk_cmdbuf *c, nvk_pipeline *p) {
    if (p->pipe && c->graphics_pipeline == p->pipe) return;
    pvkCmdBindPipeline(c->cb, VK_PIPELINE_BIND_POINT_GRAPHICS, (VkPipeline)p->pipe);
    c->graphics_pipeline = p->pipe;
    c->graphics_pull = p->vin_pull;
    if (!p->has_depth) {
        c->depth_state_set = 0;
        c->stencil_state_set = 0;
        c->stencil_ops_set = 0;
        c->stencil_ref_set = 0;
    } else if (!p->has_stencil) {
        c->stencil_state_set = 0;
        c->stencil_ops_set = 0;
        c->stencil_ref_set = 0;
    }
    if (!(p->vin_dyn & ~p->vin_pull)) c->bound_vbo_dyn_mask = 0;
}
int nvmtl_vk_cmd_set_topology(nvk_cmdbuf *c, unsigned mtlType) {
    static const VkPrimitiveTopology map[5] = { VK_PRIMITIVE_TOPOLOGY_POINT_LIST, VK_PRIMITIVE_TOPOLOGY_LINE_LIST,
        VK_PRIMITIVE_TOPOLOGY_LINE_STRIP, VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST, VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP };
    if (c->nobind) return 0;
    if (mtlType > 4) { static int said; if (said++ < 4) nvlog("G14 draw: unknown MTLPrimitiveType %u — NOT drawn", mtlType); return -1; }
    if (mtlType < 3 && !g_topo_any) { static int said2; if (said2++ < 4) nvlog("G14 draw: point/line primitives need "
        "dynamicPrimitiveTopologyUnrestricted, which this device does not report — NOT drawn (was: rasterised as triangles)"); return -1; }
    const unsigned restart = ((mtlType == 2 || mtlType == 4) && !c->restart_off) ? 1u : 0u;
    if (c->topo_set && c->topo == mtlType && c->topo_restart == restart) return 0;
    c->topo = mtlType; c->topo_set = 1u; c->topo_restart = restart;
    pvkCmdSetPrimitiveTopology(c->cb, map[mtlType]);
    pvkCmdSetPrimitiveRestartEnable(c->cb, restart ? VK_TRUE : VK_FALSE);
    if (mtlType != 3) { static int told[5]; if (!told[mtlType]++) nvlog("G14 first draw of MTLPrimitiveType %u in this process", mtlType); }
    return 0;
}
uint32_t nvmtl_vk_vertex_stride_limit(void) { return g_lim.maxVertexInputBindingStride; }

static int nvmtl_bind_pulled(nvk_cmdbuf *c, const nvk_pipeline *p, const uint32_t *strides, uint32_t set) {
    nvmtl_bindtable *t = c->table;
    size_t slot;
    nvk_buffer *page = nvmtl_upload_slot(c, &slot);
    if (!page) return -1;
    VkDeviceSize offset = slot;
    _Static_assert(NVMTL_TABLE_BYTES >= NVMTL_NVIN * 16, "one uint4 per pulled vertex buffer");
    uint32_t *data = (uint32_t *)((uint8_t *)page->map + offset);
    VkBuffer buffer = page->buf;
    VkDeviceSize zero = 0;
    for (uint32_t m = c->graphics_pull; m; m &= m - 1) {
        uint32_t i = __builtin_ctz(m), bit = 1u << i;
        const nvmtl_slot *s = t ? &t->s[0][i] : NULL;
        if (!s || s->kind != NVMTL_SLOT_BUF || !s->h || !s->address || s->off >= s->size ||
            s->size - s->off > UINT32_MAX || s->size > UINT64_MAX - s->address) return -1;
        if ((p->vin_dyn & bit) && (!strides || !(set & bit))) return -1;
        uint64_t address = s->address + s->off;
        data[0] = (uint32_t)address; data[1] = address >> 32;
        data[2] = (uint32_t)(s->size - s->off);
        data[3] = (p->vin_dyn & bit) ? strides[i] : p->vin_stride[i];
        c->bound_vbo_mask &= ~bit;
        c->bound_vbo_dyn_mask &= ~bit;
        if (p->vin_dyn & ~c->graphics_pull) pvkCmdBindVertexBuffers2(c->cb, i, 1, &buffer, &offset, NULL, &zero);
        else pvkCmdBindVertexBuffers(c->cb, i, 1, &buffer, &offset);
        offset += 16; data += 4;
    }
    return 0;
}

int nvmtl_vk_cmd_vertex_inputs(nvk_cmdbuf *c, const nvk_pipeline *p, const uint32_t *vstride, uint32_t vset)
{
    if (c->nobind || !p || !p->vin_mask) return 0;
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    uint32_t m = p->vin_mask, dyn = p->vin_dyn;
    if (c->graphics_pull) {
        if (nvmtl_bind_pulled(c, p, vstride, vset)) {
            static _Atomic int said;
            if (!atomic_exchange(&said, 1)) nvlog("vertex pull: missing address, invalid range, unset stride or upload failure for bindings %#x — NOT drawn", c->graphics_pull);
            return -1;
        }
        m &= ~c->graphics_pull; dyn &= ~c->graphics_pull;
    }
    while (m) {
        const uint32_t i = (uint32_t)__builtin_ctz(m);
        m &= m - 1u;
        const uint32_t bit = 1u << i;
        nvmtl_slot *sl = t ? &t->s[0][i] : NULL;
        if (!sl || sl->kind != NVMTL_SLOT_BUF || !sl->h) { static int said; if (said++ < 8) nvlog("G16 draw: the pipeline fetches vertex "
            "attributes from buffer index %u and nothing is bound there — NOT drawn", i); return -1; }
        VkBuffer b = (VkBuffer)sl->h; VkDeviceSize off = sl->off;
        if (!dyn) {
            if ((c->bound_vbo_mask & bit) && c->bound_vbo[i] == (void *)b && c->bound_vbo_off[i] == (uint64_t)off)
                continue;
            c->bound_vbo_mask |= bit;
            c->bound_vbo_dyn_mask &= ~bit;
            c->bound_vbo[i] = (void *)b;
            c->bound_vbo_off[i] = (uint64_t)off;
            pvkCmdBindVertexBuffers(c->cb, i, 1, &b, &off);
            continue;
        }
        VkDeviceSize st = p->vin_stride[i];
        if (dyn & bit) {
            if (!vstride || !(vset & bit)) { static int said; if (said++ < 8) nvlog("apps-dyn draw: buffer index %u has a dynamic stride "
                "(MTLBufferLayoutStrideDynamic) and no attributeStride was set there — NOT drawn", i); return -1; }
            st = vstride[i];
            if (st > g_lim.maxVertexInputBindingStride) { static int said; if (said++ < 8) nvlog("apps-dyn draw: attributeStride %llu at "
                "buffer index %u is past maxVertexInputBindingStride %u — NOT drawn", (unsigned long long)st, i, g_lim.maxVertexInputBindingStride); return -1; }
        }
        if ((c->bound_vbo_mask & bit) && (c->bound_vbo_dyn_mask & bit) &&
            c->bound_vbo[i] == (void *)b && c->bound_vbo_off[i] == (uint64_t)off && c->bound_vbo_stride[i] == (uint32_t)st)
            continue;
        c->bound_vbo_mask |= bit;
        c->bound_vbo_dyn_mask |= bit;
        c->bound_vbo[i] = (void *)b;
        c->bound_vbo_off[i] = (uint64_t)off;
        c->bound_vbo_stride[i] = (uint32_t)st;
        pvkCmdBindVertexBuffers2(c->cb, i, 1, &b, &off, NULL, &st);
    }
    return 0;
}
void nvmtl_vk_cmd_set_cull(nvk_cmdbuf *c, int mode)
{
    const uint8_t m = (uint8_t)(mode & 3), ff = (uint8_t)((mode & 4) ? 1u : 0u);
    if (!c->cull_set || c->cull_mode != m) {
        pvkCmdSetCullMode(c->cb, m == 1 ? VK_CULL_MODE_FRONT_BIT : m == 2 ? VK_CULL_MODE_BACK_BIT : VK_CULL_MODE_NONE);
        c->cull_mode = m;
    }
    if (!c->cull_set || c->front_face != ff) {
        pvkCmdSetFrontFace(c->cb, ff ? VK_FRONT_FACE_COUNTER_CLOCKWISE : VK_FRONT_FACE_CLOCKWISE);
        c->front_face = ff;
    }
    c->cull_set = 1u;
}
static inline void nvmtl_cmd_bind_ibo(nvk_cmdbuf *c, VkBuffer buf, VkDeviceSize offset, int is32)
{
    const uint8_t t32 = is32 ? 1u : 0u;
    if (c->bound_ibo == (void *)buf && c->bound_ibo_off == (uint64_t)offset && c->bound_ibo_is32 == t32)
        return;
    c->bound_ibo = (void *)buf;
    c->bound_ibo_off = (uint64_t)offset;
    c->bound_ibo_is32 = t32;
    pvkCmdBindIndexBuffer(c->cb, buf, offset, t32 ? VK_INDEX_TYPE_UINT32 : VK_INDEX_TYPE_UINT16);
}
// An index offset at or past the end of the index buffer: Vulkan's whole-size bind then underflows to a range over
// 4 GB and NVK's assert aborted the app (1.13 crash report, a video app drawing through OpenGL). Metal treats such a draw
// as invalid; it is skipped here and logged once.
static int nvmtl_index_range_ok(const nvk_buffer *idx, size_t offset)
{
    if (idx && idx->buf && offset < idx->size && idx->size - offset <= 0xffffffffull) return 1;
    static int told; if (!told++) nvlog("draw: index offset %zu outside its %llu-byte buffer - draw skipped", offset,
                                        (unsigned long long)(idx ? idx->size : 0));
    return 0;
}
void nvmtl_vk_cmd_draw_indexed(nvk_cmdbuf *c, nvk_buffer *idx, size_t offset, uint32_t count, int is32,
                               uint32_t instances, int32_t baseVertex, uint32_t baseInstance)
{
    if (!nvmtl_index_range_ok(idx, offset)) return;
    nvmtl_cmd_bind_ibo(c, (VkBuffer)idx->buf, offset, is32);
    if (c->nobind || !instances) return;
    const uint32_t n = instances;
    nvmtl_self_tex_barrier(c);   // <wtl>
    const int split = nvmtl_fetch_split(c, count, n);
    if (split == 2) {
        for (uint32_t k = 0; k < n; k++) {
            nvmtl_fetch_barrier(c);
            NVMTL_DRAW(c, pvkCmdDrawIndexed(c->cb, count, 1, 0, baseVertex, baseInstance + k));
        }
        return;
    }
    if (split) {
        for (uint32_t k = 0; k < n; k++) for (uint32_t i = 0; i + 3 <= count; i += 3) {
            nvmtl_fetch_barrier(c);
            NVMTL_DRAW(c, pvkCmdDrawIndexed(c->cb, 3, 1, i, baseVertex, baseInstance + k));
        }
        return;
    }
    if (c->fetch_draw) nvmtl_fetch_barrier(c);
    NVMTL_DRAW(c, pvkCmdDrawIndexed(c->cb, count, n, 0, baseVertex, baseInstance));
}

void nvmtl_vk_cmd_set_blend_color(nvk_cmdbuf *c, const float rgba[4])
{
    if (c->blend_color_set && !memcmp(c->blend_rgba, rgba, sizeof c->blend_rgba)) return;
    memcpy(c->blend_rgba, rgba, sizeof c->blend_rgba);
    c->blend_color_set = 1u;
    pvkCmdSetBlendConstants(c->cb, rgba);
}
void nvmtl_vk_cmd_set_stencil_ref(nvk_cmdbuf *c, uint32_t front, uint32_t back)
{
    if (c->stencil_ref_set && c->st_ref[0] == front && c->st_ref[1] == back) return;
    c->st_ref[0] = front; c->st_ref[1] = back; c->stencil_ref_set = 1u;
    if (front == back) {
        pvkCmdSetStencilReference(c->cb, VK_STENCIL_FACE_FRONT_AND_BACK, front);
    } else {
        pvkCmdSetStencilReference(c->cb, VK_STENCIL_FACE_FRONT_BIT, front);
        pvkCmdSetStencilReference(c->cb, VK_STENCIL_FACE_BACK_BIT, back);
    }
}
void nvmtl_vk_cmd_set_stencil(nvk_cmdbuf *c, int enable, const uint32_t *f, const uint32_t *b)
{
    const uint8_t en = enable ? 1u : 0u;
    if (!en) {
        if (!c->stencil_state_set || c->stencil_en != 0u) {
            pvkCmdSetStencilTestEnable(c->cb, VK_FALSE);
            c->stencil_en = 0u;
            c->stencil_state_set = 1u;
        }
        return;
    }
    if (c->stencil_state_set && c->stencil_en == 1u && c->stencil_ops_set &&
        !memcmp(c->stencil_f, f, 6 * sizeof(uint32_t)) && !memcmp(c->stencil_b, b, 6 * sizeof(uint32_t)))
        return;
    if (!c->stencil_state_set || c->stencil_en != 1u)
        pvkCmdSetStencilTestEnable(c->cb, VK_TRUE);
    const uint32_t *o[2] = { f, b }; const VkStencilFaceFlags face[2] = { VK_STENCIL_FACE_FRONT_BIT, VK_STENCIL_FACE_BACK_BIT };
    for (int i = 0; i < 2; i++) {
        pvkCmdSetStencilOp(c->cb, face[i], (VkStencilOp)o[i][1], (VkStencilOp)o[i][3], (VkStencilOp)o[i][2], (VkCompareOp)o[i][0]);
        pvkCmdSetStencilCompareMask(c->cb, face[i], o[i][4]);
        pvkCmdSetStencilWriteMask(c->cb, face[i], o[i][5]);
    }
    memcpy(c->stencil_f, f, 6 * sizeof(uint32_t));
    memcpy(c->stencil_b, b, 6 * sizeof(uint32_t));
    c->stencil_en = 1u;
    c->stencil_ops_set = 1u;
    c->stencil_state_set = 1u;
}
void nvmtl_vk_cmd_set_depth_bias(nvk_cmdbuf *c, float constant, float slope, float clamp)
{
    if (c->depth_bias_set && c->db_const == constant && c->db_slope == slope && c->db_clamp == clamp) return;
    c->db_const = constant; c->db_slope = slope; c->db_clamp = clamp; c->depth_bias_set = 1u;
    pvkCmdSetDepthBiasEnable(c->cb, constant != 0.0f || slope != 0.0f);
    pvkCmdSetDepthBias(c->cb, constant, clamp, slope);
}
void nvmtl_vk_cmd_set_line_width(nvk_cmdbuf *c, float w)
{
    if (!g_wide) return;
    float px = !(w >= 1.0f) ? 1.0f : w > 64.0f ? 64.0f : (float)(int)(w + 0.5f);
    if (c->line_width_set && c->line_width_px == px) return;
    c->line_width_px = px; c->line_width_set = 1u;
    pvkCmdSetLineWidth(c->cb, px);
}

int nvmtl_vk_fill_buffer(nvk_queue *q, nvk_buffer *b, size_t offset, size_t size, uint8_t value)
{
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    if (nvmtl_vk_cmd_fill_buffer(&c, b, offset, size, value)) { nvmtl_vk_cmd_abandon(&c); return -1; }
    return nvmtl_vk_submit_wait(&c);
}
static int nvmtl_counter_finish(nvk_cmdbuf *c);
static void nvmtl_counter_retire(nvk_cmdbuf *c);
static int nvmtl_counter_reset_finish(nvk_cmdbuf *c, VkCommandBuffer *reset);
static int g_pt_left; static uint64_t g_pt_seq;
void nvmtl_vk_pt_note(nvk_cmdbuf *c, uint32_t fs)
{
    if (!c || !c->pt_open || !c->pt_pool || c->pt_n >= 128 || !fs) return;
    for (unsigned k = 0; k < 4; k++) { if (c->pt_fs[c->pt_n][k] == fs) return; if (!c->pt_fs[c->pt_n][k]) { c->pt_fs[c->pt_n][k] = fs; return; } }
}
int nvmtl_pt_armed(void)
{
#if defined(NVMTL_RELEASE) && NVMTL_RELEASE
    return 0;
#else
    static uint64_t next; uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (g_pt_left <= 0 && now >= next) { next = now + 250000000ull;
        if (access("/tmp/nvmtl-passtime-request", F_OK) == 0) { unlink("/tmp/nvmtl-passtime-request"); g_pt_left = 400; nvlog("passtime: ARMED for 400 passes"); } }
    return g_pt_left > 0;
#endif
}
int nvmtl_vk_can_drop_resolves(void) { return panv_drop_color_resolves != NULL; }
void nvmtl_vk_cmd_leave_render(nvk_cmdbuf *c) {
    if (c->pass_resolved) { panv_drop_color_resolves(c->cb); c->pass_resolved = 0; }
    nvmtl_vk_cmd_end_render(c);
}
void nvmtl_vk_cmd_end_render(nvk_cmdbuf *c) {
    pvkCmdEndRenderPass(c->cb); c->in_rp = 0;
    if (c->pt_open && c->pt_pool) { pvkCmdWriteTimestamp(c->cb, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, (VkQueryPool)c->pt_pool, 2 * c->pt_n + 1); c->pt_n++; c->pt_open = 0; g_pt_left--; }
}

void nvmtl_vk_cmd_surface_flush(nvk_cmdbuf *c) {
    if (!c || !c->cb || c->in_rp || nvmtl_vk_vendor() != 0x8086) return;
    /* Defer flush to the single end-of-CB HOST/coherent barrier in nvmtl_wit_record / nvmtl_vk_submit_begin_at
     * so we emit ONE coherent flush barrier per IOSurface-writing CB instead of two back-to-back ALL_COMMANDS stalls. */
    c->surface_flush = 1;
}

static void nvmtl_cmd_clear_parked_tex(nvk_cmdbuf *c)
{
    c->srgb_embedded[0] = c->srgb_embedded[1] = 0;
    for (unsigned i = 0; i < 2; ++i) { free(c->parked_tex[i]); c->parked_tex[i] = NULL; c->parked_tex_active[i] = 0; }
    c->self_tex = 0; c->self_tex_slots[0] = 0; c->self_tex_slots[1] = 0;
}

static void nvmtl_cmd_retire(nvk_cmdbuf *c)
{
    while (c->ms_uses) {
        nvmtl_ms_use *u = c->ms_uses;
        c->ms_uses = u->next;
        free(u);
    }
    free(c->ms_table); c->ms_table = NULL; c->ms_n = c->ms_cap = 0;
    nvmtl_counter_retire(c);
    nvmtl_vk_cmd_retire_occlusion(c);
    if (c->timing_pool) {
        nvmtl_tspool_push((VkQueryPool)c->timing_pool);
        c->timing_pool = NULL;
    }
    for (unsigned i = 0; i < c->nfb; i++) pvkDestroyFramebuffer(g_dev, (VkFramebuffer)c->fbs[i], NULL);
    free(c->fbs); c->fbs = NULL; c->nfb = c->capfb = 0; c->fb = NULL;
    nvmtl_fb_cache_release_batch(c->fb_refs, c->nfb_ref);
    free(c->fb_refs); c->fb_refs = NULL; c->nfb_ref = c->capfb_ref = 0;
    for (unsigned i = 0; i < c->nrv; i++) pvkDestroyImageView(g_dev, (VkImageView)c->rvs[i], NULL);
    free(c->rvs); c->rvs = NULL; c->nrv = c->caprv = 0;
    void **extra_dps = c->extra_dpools;
    const unsigned nextra_dps = c->nextra_dpools;
    c->extra_dpools = NULL;
    c->nextra_dpools = c->capextra_dpools = c->cur_extra_nsets = 0;
    const uint8_t wasHeavy = (nextra_dps > 0 || c->nsets_global > 0 || c->local_dpool_nsets >= 16u) ? 1u : 0u;
    if (c->nsets_global) {
        pthread_mutex_lock(&g_desc_lock);
        for (unsigned i = 0; i < c->nsets;) {
            if (!c->sets[i].pool) { i++; continue; }
            VkDescriptorPool p = (VkDescriptorPool)c->sets[i].pool; VkDescriptorSet run[256]; unsigned n = 0;
            while (i < c->nsets && c->sets[i].pool == (void *)p && n < 256) run[n++] = (VkDescriptorSet)c->sets[i++].set;
            pvkFreeDescriptorSets(g_dev, p, n, run);
        }
        pthread_mutex_unlock(&g_desc_lock);
    }
    free(c->sets); c->sets = NULL; c->nsets = c->capsets = c->nsets_global = 0; c->nobind = 0; c->skipped = 0;
    c->fetch_last_set = NULL;   // <wtl> freed with the sets above
    nvmtl_cmd_clear_parked_tex(c);
    nvmtl_bindtable *keep_tbl = (nvmtl_bindtable *)(c->table ? c->table : c->pooled_table);
    c->table = NULL; c->pooled_table = NULL;
    nvmtl_dpool *keep_dp = c->local_dpool;
    c->local_dpool = NULL; c->local_dpool_nsets = 0;
    nvmtl_address_page *page = c->address_pages;
    const int keep = nvmtl_keep_verdict(c->wseq);
    while (c->bc_stage) {
        nvmtl_address_page *stage = c->bc_stage;
        c->bc_stage = stage->next;
        if (keep >= 0) nvmtl_vk_buffer_destroy(&stage->buffer);
        free(stage);
    }
    if (extra_dps) {
        if (keep >= 0) {
            for (unsigned i = 0; i < nextra_dps; i++)
                nvmtl_bulk_dpool_push(extra_dps[i]);
        }
        free(extra_dps);
    }
    while (page) { nvmtl_address_page *next = page->next;
        if (keep >= 0 && !(keep > 0 && nvmtl_keep_page_push(page))) { nvmtl_vk_buffer_destroy(&page->buffer); free(page); }
        page = next; }
    c->address_pages = NULL; c->address_count = 0;
    if (c->cb && c->pool) {
        VkCommandBuffer cb = (VkCommandBuffer)c->cb;
        VkCommandPool pool = (VkCommandPool)c->pool;
        c->cb = NULL; c->pool = NULL;
        if (keep > 0) {
            nvmtl_keep_ctx ctx = { pool, cb, keep_tbl, keep_dp, wasHeavy };
            if (!nvmtl_keep_pool_push(ctx)) {
                nvmtl_dpool_destroy(keep_dp);
                free(keep_tbl);
                pvkFreeCommandBuffers(g_dev, pool, 1, &cb);
                pvkDestroyCommandPool(g_dev, pool, NULL);
            }
        } else if (keep == 0) {
            nvmtl_dpool_destroy(keep_dp);
            free(keep_tbl);
            pvkFreeCommandBuffers(g_dev, pool, 1, &cb);
            pvkDestroyCommandPool(g_dev, pool, NULL);
        } else {
            /* Witness lost: leak GPU-referenced pool/cb/dpool safely; host table is CPU-only. */
            free(keep_tbl);
        }
    } else {
        if (keep >= 0) nvmtl_dpool_destroy(keep_dp);
        free(keep_tbl);
    }
}

int nvmtl_vk_cmd_abandon(nvk_cmdbuf *c)
{
    if (!c) return 0;
    if (g_state != 1 || !c->cb) { nvmtl_cmd_clear_parked_tex(c); return 0; }
    g_cmd_abandoned++;
    nvmtl_cmd_retire(c);
    return 0;
}

static pthread_mutex_t nvmtl_submit_mutex = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
void (*nvmtl_pre_submit_hook)(void);
void (*nvmtl_pre_release_hook)(void *);
typedef struct { nvk_cmdbuf cb; unsigned begun, n, fills, copies, nhold; unsigned long long bytes; void *hold[4]; } nvmtl_prologue;
static __thread nvmtl_prologue *g_pre_cur;
static __thread nvk_image *g_up_img;   // the texture of the asynchronous upload being submitted
static _Atomic unsigned long long g_pre_subs, g_pre_copies, g_pre_fills, g_pre_bytes, g_pre_fail;
static int nvmtl_prologue_on(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_PRESUBMIT_PROLOGUE"); on = !(e && e[0] == '0');
        nvlog("vk: pre-submit prologue %s (NVMTL_PRESUBMIT_PROLOGUE=%s)", on ? "ON - managed uploads and zero fills ride the submit they serve"
              : "OFF - every managed upload is its own submit, as before b78", e ? e : "unset");
    }
    return on;
}
int nvmtl_vk_pre_open(void)
{
    nvmtl_prologue *p = g_pre_cur;
    if (!p || p->nhold >= sizeof p->hold / sizeof p->hold[0]) return 0;
    if (!p->begun) {
        if (nvmtl_vk_cmd_begin(NULL, &p->cb)) { g_pre_fail++; nvlog("vk: pre-submit prologue begin FAILED - this flush submits on its own"); return 0; }
        p->begun = 1;
        /* On Intel single-queue, the preceding CB's end-of-CB ALL_COMMANDS->HOST|ALL_COMMANDS barrier already
         * ordered prior GPU writes against TRANSFER; emit here only on non-Intel. */
        if (nvmtl_vk_vendor() != 0x8086) {
            VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT };
            pvkCmdPipelineBarrier(p->cb.cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
        }
    }
    return 1;
}
int nvmtl_vk_pre_copy(nvk_buffer *src, size_t srcOff, nvk_buffer *dst, size_t dstOff, size_t size)
{
    nvmtl_prologue *p = g_pre_cur;
    if (!p || !p->begun || !src || !dst) return -1;
    if (!size) return 0;
    if (srcOff > src->size || size > src->size - srcOff || dstOff > dst->size || size > dst->size - dstOff) return -1;
    if (p->fills && !p->copies) {
        VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT };
        pvkCmdPipelineBarrier(p->cb.cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    }
    VkBufferCopy bc = { srcOff, dstOff, size };
    pvkCmdCopyBuffer(p->cb.cb, (VkBuffer)src->buf, (VkBuffer)dst->buf, 1, &bc);
    p->n++; p->copies++; p->bytes += size;
    return 0;
}
static int nvmtl_record_fill(nvk_cmdbuf *, nvk_buffer *, size_t, size_t, uint32_t, int);
int nvmtl_vk_pre_fill(nvk_buffer *b, size_t offset, size_t size, uint32_t word)
{
    nvmtl_prologue *p = g_pre_cur;
    if (!p || !p->begun || !b) return -1;
    if (!size) return 0;
    if (nvmtl_record_fill(&p->cb, b, offset, size, word, 1)) return -1;
    p->n++; p->fills++; p->bytes += size;
    return 0;
}
void nvmtl_vk_pre_hold(void *retained)
{
    nvmtl_prologue *p = g_pre_cur;
    if (p && retained && p->nhold < sizeof p->hold / sizeof p->hold[0]) p->hold[p->nhold++] = retained;
}
static void nvmtl_pre_drop(nvmtl_prologue *p)
{
    for (unsigned i = 0; i < p->nhold; i++) if (p->hold[i] && nvmtl_pre_release_hook) nvmtl_pre_release_hook(p->hold[i]);
    p->nhold = 0;
}
// seen: a wait came back with the fence signalled and the device in order. Nobody asks the kernel a second time: with ANV
// every vkWaitForFences is two ioctls (the wait and the context's reset status). One look after the signal is enough,
// i915 counts a hang while the request is unfinished (__i915_request_reset). Command buffers of one submission share it: fence_refs[1].
struct nvmtl_inflight { nvk_cmdbuf *c; VkFence fence; _Atomic uint32_t *fence_refs; _Atomic uint32_t seen; nvmtl_prologue pre; uint64_t pt[8]; uint64_t accounting_submitted; };
static _Atomic uint32_t *nvmtl_inflight_seen(const nvmtl_inflight *f) { return f->fence_refs ? &f->fence_refs[1] : (_Atomic uint32_t *)&f->seen; }
nvmtl_inflight *nvmtl_vk_inflight_new(void) { return calloc(1, sizeof(nvmtl_inflight)); }
void nvmtl_vk_inflight_free(nvmtl_inflight *f)
{
    if (!f) return;
    if (f->fence_refs) {
        if (atomic_fetch_sub_explicit(f->fence_refs, 1u, memory_order_acq_rel) == 1u) {
            free(f->fence_refs);
            if (atomic_load_explicit(&g_state, memory_order_acquire) == 1 && f->fence)
                nvmtl_fpool_push(f->fence);
        }
        f->fence_refs = NULL;
    }
    free(f);
}
void nvmtl_vk_gsub_nvk_stats(uint64_t *out, unsigned n)
{
    static void (*fn)(uint64_t *, unsigned); static int looked;
    if (!looked) { fn = g_lib ? (void (*)(uint64_t *, unsigned))dlsym(g_lib, "nvkmd_nvrm_gsub_stats") : NULL; looked = 1; }
    for (unsigned i = 0; i < n; i++) out[i] = 0;
    if (fn) fn(out, n); else if (n) out[0] = ~0ull;
}
static struct { const char *who; uint64_t n; uint64_t ns; } g_subwho[24];
static unsigned g_subwho_n;
static pthread_mutex_t g_subwho_lock = PTHREAD_MUTEX_INITIALIZER;   // two threads could take entry 24 of 24
static void nvmtl_subwho_note(const char *who, uint64_t ns)
{
    if (!who) who = "?";
    unsigned i = 0;
    pthread_mutex_lock(&g_subwho_lock);
    for (; i < g_subwho_n; i++) if (g_subwho[i].who == who) break;
    if (i == g_subwho_n) {
        if (g_subwho_n >= 24) { pthread_mutex_unlock(&g_subwho_lock); return; }
        g_subwho[g_subwho_n].who = who; g_subwho[g_subwho_n].n = 0; g_subwho[g_subwho_n].ns = 0;
        i = g_subwho_n++;
    }
    g_subwho[i].n++; g_subwho[i].ns += ns;
    uint64_t total = 0;
    for (unsigned k = 0; k < g_subwho_n; k++) total += g_subwho[k].n;
    if ((total & 0xfff) == 0) {
        char line[1200]; size_t off = 0;
        for (unsigned k = 0; k < g_subwho_n && off < sizeof line - 90; k++) {
            int w = snprintf(line + off, sizeof line - off, "%s%s=%llu", off ? ", " : "",
                             g_subwho[k].who, (unsigned long long)g_subwho[k].n);
            if (w > 0) off += (size_t)w;
        }
        nvlog("vk: submit census over %llu submissions - %s", (unsigned long long)total, line);
    }
    pthread_mutex_unlock(&g_subwho_lock);
}
int nvmtl_vk_submit_wait_at(nvk_cmdbuf *c, const char *who)
{
    nvmtl_inflight f;
    const int r = nvmtl_vk_submit_begin_at(c, &f, who);
    return r ? r : nvmtl_vk_submit_finish(&f);
}
// Under nvmtl_submit_mutex, after the zero fills: member i of a submission takes each image from the layout that the member
// before it, or else the last submission, left it in.
static void nvmtl_ms_prepare(nvk_cmdbuf **cs, uint32_t i, nvmtl_prologue *pre)
{
    for (nvmtl_ms_use *u = cs[i]->ms_uses; u; u = u->next) {
        if (!u->first) continue;   // its first pass clears or discards
        VkImageLayout from = (VkImageLayout)u->image->layout;
        const nvmtl_sample_pattern *drawn = &u->image->ms_pattern;
        for (uint32_t j = 0; j < i; j++) {
            const nvmtl_ms_use *v = nvmtl_ms_find(cs[j], u->image);
            if (v) { from = v->last; if (v->pattern.count) drawn = &v->pattern; }
        }
        if (from == u->first) continue;
        if (!pre->begun) {
            if (nvmtl_vk_cmd_begin(NULL, &pre->cb)) { g_pre_fail++; cs[i]->ms_error = 1; nvlog("vk: no prologue for image transitions - a shader may read an older picture"); return; }
            pre->begun = 1;
        }
        const VkAccessFlags rw = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
        pre->cb.sample_pattern = *drawn;
        nvmtl_image_barrier(&pre->cb, u->image, from, u->first, from ? rw : 0, rw,
                            VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
        pre->n++;
    }
}
static void nvmtl_ms_submitted(nvk_cmdbuf *c)
{
    for (nvmtl_ms_use *u = c->ms_uses; u; u = u->next) {
        if (!c->ms_error || u->first != u->last) u->image->layout = u->last;   // its first change was lost: the next submission makes it
        if (u->pattern.count) u->image->ms_pattern = u->pattern;
    }
}
// Ends the prologue of member i and puts it before the member's commands.
static void nvmtl_pre_close(nvk_cmdbuf **cs, uint32_t i, nvmtl_prologue *pre, VkCommandBuffer *cbs, uint32_t *ncb)
{
    const unsigned transfers = pre->n;
    if (cs[i]->ms_uses) nvmtl_ms_prepare(cs, i, pre);
    if (!pre->begun) return;
    VkResult pr = VK_SUCCESS;
    if (transfers) {
        VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT };
        pvkCmdPipelineBarrier(pre->cb.cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    }
    if (pre->n) pr = pvkEndCommandBuffer(pre->cb.cb);
    if (pre->n && pr == VK_SUCCESS) { cbs[(*ncb)++] = pre->cb.cb; return; }
    if (pre->n) { g_pre_fail++; cs[i]->ms_error = 1; nvlog("vk: pre-submit prologue End -> %d - %u uploads/fills (%llu bytes) LOST, the GPU keeps the old bytes", pr, pre->n, pre->bytes); }
    nvmtl_cmd_retire(&pre->cb); nvmtl_pre_drop(pre); pre->begun = 0;
}
int nvmtl_vk_submit_begin_at(nvk_cmdbuf *c, nvmtl_inflight *f, const char *who)
{
    nvmtl_subwho_note(who, 0);
    memset(f, 0, sizeof *f); f->c = c;
    uint64_t *const pt = f->pt;
    if (g_state != 1 || !c || !c->cb) return -2;
    if (c->ms_error || c->counter_error) { nvmtl_cmd_retire(c); return -1; }
    VkCommandBuffer counter_reset = VK_NULL_HANDLE;
    if (nvmtl_counter_reset_finish(c, &counter_reset)) { nvmtl_cmd_retire(c); return -1; }
    c->timing.host_before_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (c->timing_pool && !c->in_rp) {
        c->timing.clock = nvmtl_clock_snapshot();
        pvkCmdWriteTimestamp(c->cb, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, (VkQueryPool)c->timing_pool, 1);
    } else c->timing.clock.valid = 0;
    pt[0] = nvmtl_perf_now();
    const int pro = nvmtl_prologue_on();
    if (!pro && nvmtl_pre_submit_hook) { const int k0 = g_perf_kind; g_perf_kind |= 1; nvmtl_pre_submit_hook(); g_perf_kind = k0; }
    const uint64_t sA = nvmtl_perf_now();
    const uint32_t wseq = (nvmtl_keep_on() && nvmtl_wit_needed()) ? nvmtl_wit_record(c)
                        : ((nvmtl_keep_on() && (c->in_rp || c->direct_sass)) ? NVMTL_WSEQ_BLIND : 0);
    /* VkFence signaling already guarantees host visibility of coherent PAT-3 device writes on Intel Xe-LPG,
     * and VkRenderPass external subpass dependencies / compute/transfer barriers order intra-queue work;
     * do NOT emit an unconditional ALL_COMMANDS GPU drain when wseq == 0 (opt-in NVMTL_XE_END_BARRIER=1, r74). */
    static int xe_end_bar = -1;
    if (xe_end_bar < 0) { const char *e = getenv("NVMTL_XE_END_BARRIER"); xe_end_bar = e && e[0] == '1'; }
    if (nvmtl_vk_vendor() == 0x8086 && !c->in_rp && (xe_end_bar || (wseq != 0u && wseq >= NVMTL_WSEQ_LOST))) {
        const VkAccessFlags dstA = VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT
                                 | (c->surface_flush ? VK_ACCESS_SHADER_READ_BIT : 0);
        const VkPipelineStageFlags dstS = VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
        VkMemoryBarrier hb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, dstA };
        pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, dstS, 0, 1, &hb, 0, NULL, 0, NULL);
    }
    c->surface_flush = 0;
    VkResult result = pvkEndCommandBuffer(c->cb);
    const uint64_t sB = nvmtl_perf_now();
    if (result != VK_SUCCESS) { nvmtl_cmd_retire(c); return -1; }
    VkFence fence = VK_NULL_HANDLE;
    result = nvmtl_fpool_pop(&fence);
    const uint64_t sC = nvmtl_perf_now();
    if (result != VK_SUCCESS) { nvmtl_cmd_retire(c); return -1; }
    nvmtl_prologue *const pre = &f->pre;
    pthread_mutex_lock(&nvmtl_submit_mutex);
    if (pro && g_up_img) {
        /* Finished only when its texture is used by the CPU again or destroyed, so it must hold nothing: a texture held here
         * would live as long as this one, or forever when it is this one. It reads no other resource, the rest waits. */
        if (g_up_img->stale == 2) {
            nvmtl_prologue *const up = g_pre_cur; g_pre_cur = pre;
            g_up_img->stale = 0;
            if (!nvmtl_vk_pre_open() || nvmtl_vk_zero_image(NULL, g_up_img)) nvlog("zero-fill: the texture of an upload could not be cleared - around the upload it holds what its memory held");
            g_pre_cur = up;
        }
    } else if (pro && nvmtl_pre_submit_hook) {
        nvmtl_prologue *const up = g_pre_cur; g_pre_cur = pre;
        const int k0 = g_perf_kind; g_perf_kind |= 1; nvmtl_pre_submit_hook(); g_perf_kind = k0;
        g_pre_cur = up;
    }
    const uint64_t sD = nvmtl_perf_now();
    VkCommandBuffer cbs[3]; uint32_t ncb = 0;
    if (counter_reset) cbs[ncb++] = counter_reset;
    nvmtl_pre_close(&c, 0, pre, cbs, &ncb);
    cbs[ncb++] = c->cb;
    VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, 0, NULL, NULL, ncb, cbs, 0, NULL };
    c->wseq = wseq;
    nvmtl_wit_control(wseq);
    const uint64_t sE = nvmtl_perf_now();
    if (pt[0]) { pt[1] = pt[0] + (sA - pt[0]) + (sD - sC); pt[2] = pt[1] + (sB - sA) + (sE - sD); pt[3] = pt[2] + (sC - sB); }
    f->accounting_submitted = nvmtl_gpu_accounting_submit_stamp();
    result = g_state == 1 ? pvkQueueSubmit(g_queue, 1, &si, fence) : VK_ERROR_DEVICE_LOST;
    if (result == VK_SUCCESS) nvmtl_ms_submitted(c);
    pthread_mutex_unlock(&nvmtl_submit_mutex);
    pt[4] = nvmtl_perf_now();
    g_cmd_submitted++;
    if (result != VK_SUCCESS) {
        g_state = -1;
        nvlog("vk: queue submit -> %d; disabling backend and retaining uncertain in-flight resources", result);
        return -2;
    }
    f->fence = fence;
    return 0;
}
int nvmtl_vk_submit_begin_batch(nvk_cmdbuf **cs, nvmtl_inflight **fs, uint32_t count)
{
    if (g_state != 1 || !cs || !fs || !count || count > 8u) return -2;
    if (count == 1u) return nvmtl_vk_submit_begin_at(cs[0], fs[0], "ahead_batch");
    nvmtl_subwho_note("ahead_batch", 0);
    for (uint32_t i = 0; i < count; i++) {
        if (!cs[i] || !cs[i]->cb || !fs[i]) return -2;
        memset(fs[i], 0, sizeof *fs[i]);
        fs[i]->c = cs[i];
    }
    VkFence fence = VK_NULL_HANDLE;
    _Atomic uint32_t *frefs = (_Atomic uint32_t *)calloc(2, sizeof *frefs);   // users of the fence, seen signalled
    if (!frefs || nvmtl_fpool_pop(&fence) != VK_SUCCESS) {
        free(frefs);
        if (fence) nvmtl_fpool_push(fence);
        for (uint32_t i = 0; i < count; i++) nvmtl_cmd_retire(cs[i]);
        return -1;
    }
    const int pro = nvmtl_prologue_on();
    if (!pro && nvmtl_pre_submit_hook) {
        const int k0 = g_perf_kind; g_perf_kind |= 1; nvmtl_pre_submit_hook(); g_perf_kind = k0;
    }
    static int xe_end_bar = -1;
    if (xe_end_bar < 0) { const char *e = getenv("NVMTL_XE_END_BARRIER"); xe_end_bar = e && e[0] == '1'; }
    VkCommandBuffer counter_resets[8] = { VK_NULL_HANDLE };
    uint32_t wseqs[8] = { 0 };
    for (uint32_t i = 0; i < count; i++) {
        nvk_cmdbuf *c = cs[i];
        if (c->ms_error || c->counter_error || nvmtl_counter_reset_finish(c, &counter_resets[i])) {
            free(frefs);
            nvmtl_fpool_push(fence);
            for (uint32_t k = 0; k < count; k++) nvmtl_cmd_retire(cs[k]);
            return -1;
        }
        c->timing.host_before_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (c->timing_pool && !c->in_rp) {
            c->timing.clock = nvmtl_clock_snapshot();
            pvkCmdWriteTimestamp(c->cb, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, (VkQueryPool)c->timing_pool, 1);
        } else {
            c->timing.clock.valid = 0;
        }
        const uint32_t wseq = (nvmtl_keep_on() && nvmtl_wit_needed()) ? nvmtl_wit_record(c)
                            : ((nvmtl_keep_on() && (c->in_rp || c->direct_sass)) ? NVMTL_WSEQ_BLIND : 0);
        if (nvmtl_vk_vendor() == 0x8086 && !c->in_rp && (xe_end_bar || (wseq != 0u && wseq >= NVMTL_WSEQ_LOST))) {
            const VkAccessFlags dstA = VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT
                                     | (c->surface_flush ? VK_ACCESS_SHADER_READ_BIT : 0);
            const VkPipelineStageFlags dstS = VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
            VkMemoryBarrier hb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, dstA };
            pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, dstS, 0, 1, &hb, 0, NULL, 0, NULL);
        }
        c->surface_flush = 0;
        if (pvkEndCommandBuffer(c->cb) != VK_SUCCESS) {
            free(frefs);
            nvmtl_fpool_push(fence);
            for (uint32_t k = 0; k < count; k++) nvmtl_cmd_retire(cs[k]);
            return -1;
        }
        wseqs[i] = wseq;
    }
    nvmtl_prologue *const pre = &fs[0]->pre;
    pthread_mutex_lock(&nvmtl_submit_mutex);
    if (pro && nvmtl_pre_submit_hook) {
        nvmtl_prologue *const up = g_pre_cur; g_pre_cur = pre;
        const int k0 = g_perf_kind; g_perf_kind |= 1; nvmtl_pre_submit_hook(); g_perf_kind = k0;
        g_pre_cur = up;
    }
    VkCommandBuffer cbs[3 * 8]; // reset, prologue and body per member
    uint32_t ncb = 0;
    const uint64_t acct_stamp = nvmtl_gpu_accounting_submit_stamp();
    for (uint32_t i = 0; i < count; i++) {
        if (counter_resets[i]) cbs[ncb++] = counter_resets[i];
        nvmtl_pre_close(cs, i, &fs[i]->pre, cbs, &ncb);
        cbs[ncb++] = cs[i]->cb;
        cs[i]->wseq = wseqs[i];
        nvmtl_wit_control(wseqs[i]);
        fs[i]->accounting_submitted = acct_stamp;
    }
    VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, 0, NULL, NULL, ncb, cbs, 0, NULL };
    VkResult result = g_state == 1 ? pvkQueueSubmit(g_queue, 1, &si, fence) : VK_ERROR_DEVICE_LOST;
    if (result == VK_SUCCESS) for (uint32_t i = 0; i < count; i++) nvmtl_ms_submitted(cs[i]);
    pthread_mutex_unlock(&nvmtl_submit_mutex);
    g_cmd_submitted += count;
    if (result != VK_SUCCESS) {
        free(frefs);
        g_state = -1;
        nvlog("vk: batched queue submit (%u CBs) -> %d; disabling backend and retaining uncertain in-flight resources", count, result);
        return -2;
    }
    atomic_init(frefs, count);
    for (uint32_t i = 0; i < count; i++) {
        fs[i]->fence = fence;
        fs[i]->fence_refs = frefs;
    }
    return 0;
}
int nvmtl_vk_submit_finish(nvmtl_inflight *f)
{
    if (atomic_load_explicit(&g_state, memory_order_acquire) != 1)
        return -2;
    nvk_cmdbuf *const c = f->c; const VkFence fence = f->fence; uint64_t *const pt = f->pt;
    nvmtl_prologue *const pre = &f->pre;
    const long budget_ms = nvmtl_gpu_wait_budget_ms();
    uint64_t w0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    const uint64_t start_wake_epoch = atomic_load_explicit(&g_vk_wake_epoch, memory_order_acquire);
    int wake_budget_reset = 0;
    VkResult wr = VK_ERROR_DEVICE_LOST; long waited_ms = 0, said_ms = 0;
    // A fence that is late is a GPU that is busy, not a GPU that is gone. Giving up at the budget used to disable the
    // backend for the rest of the process; in WindowServer every later command buffer was then refused and CoreDisplay
    // aborted the session, which is what three Macs on macOS 26 reported as a crash. The wait now runs on past the
    // budget, in calls twice as long as the budget: the Vulkan driver's own no-progress detector is armed per call
    // with a five-second threshold, checked after the call's own deadline, so it turns a stalled channel into
    // VK_ERROR_DEVICE_LOST only when a single call outlasts that threshold. A fence that neither signals nor errors
    // for ten budgets (50 s in WindowServer, ten minutes elsewhere) is given up as lost, so a stall nothing reports still ends.
    const long give_up_ms = budget_ms * 10;
    for (;;) {
        if (atomic_load_explicit(&g_state, memory_order_acquire) != 1) {
            wr = VK_ERROR_DEVICE_LOST;
            break;
        }
        const long slice_ms = budget_ms < 250 ? 500 : budget_ms * 2;
        wr = atomic_load(nvmtl_inflight_seen(f)) ? VK_SUCCESS : pvkWaitForFences(g_dev, 1, &fence, VK_TRUE, (uint64_t)slice_ms * 1000 * 1000);
        if (wr == VK_SUCCESS) atomic_store(nvmtl_inflight_seen(f), 1);
        if (wr == VK_TIMEOUT && !wake_budget_reset &&
            atomic_load_explicit(&g_vk_wake_epoch, memory_order_acquire) != start_wake_epoch) {
            /* Display/system woke while waiting on a pre-sleep fence: give it one fresh post-wake budget
             * instead of falsely declaring permanent VK_ERROR_DEVICE_LOST in WindowServer. */
            wake_budget_reset = 1;
            w0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
            said_ms = 0;
            nvlog("vk: display wake observed during fence wait in %s — granting fresh post-wake budget", getprogname());
            continue;
        }
        waited_ms = (long)((clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - w0) / 1000000ull);
        if (wr != VK_TIMEOUT) break;
        if (atomic_load_explicit(&g_state, memory_order_acquire) != 1) break;
        if (waited_ms >= give_up_ms) {
            nvlog("vk: fence still pending after %ld ms in %s with no error from the device; giving it up as lost", waited_ms, getprogname());
            break;
        }
        if (waited_ms >= budget_ms && waited_ms - said_ms >= budget_ms) {
            said_ms = waited_ms;
            nvlog("vk: fence still pending after %ld ms (budget %ld ms) in %s - waiting on, the device has not reported a loss", waited_ms, budget_ms, getprogname());
        }
    }
    pt[5] = nvmtl_perf_now();
    atomic_fetch_add(&g_submit_wait_ns, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - w0);
    atomic_fetch_add(&g_submit_waits, 1);
    if (waited_ms > g_slow_submit_ms) {
        g_slow_submit_ms = waited_ms;
        if (waited_ms >= 1000)
            nvlog("vk: slowest submit so far %ld ms (budget %ld ms) - this is the wait the old 5 s watchdog called a dead device", waited_ms, budget_ms);
    }
    if (wr != VK_SUCCESS || atomic_load_explicit(&g_state, memory_order_acquire) != 1) {
        atomic_store_explicit(&g_state, -1, memory_order_release);
        nvlog("vk: fence wait -> %d after %ld ms (budget %ld ms); the device is lost, disabling backend without retiring in-flight resources", wr, waited_ms, budget_ms);
        return -2;
    }
    if (c->wseq && c->wseq != NVMTL_WSEQ_BLIND) {
        // The fence has already signalled, so the GPU is finished with this command buffer; the witness only certifies
        // its pool and address pages for reuse. A missing one used to switch the backend off for the whole process, and
        // every later command buffer came back nil: a terminal printing fast froze for good with its CoreAnimation commit
        // waiting forever (issue 322). Now that command buffer's pool and pages are leaked, never reused, and work goes on.
        if (nvmtl_keep_verdict(c->wseq) < 0) {
            const unsigned long long n = __atomic_add_fetch(&g_wit_lost, 1, __ATOMIC_RELAXED);
            if (n == 1 || (n & 0xFF) == 0)
                nvlog("vk: completion witness %u missing after its fence signalled (slot holds %u; %llu so far in %s) - "
                      "its pool and pages are leaked, the backend stays on", c->wseq, nvmtl_wit_read(c->wseq), n, getprogname());
            c->wseq = NVMTL_WSEQ_LOST;
            if (n == NVMTL_WIT_LOST_MAX && !__atomic_exchange_n(&g_keep_retired, 1, __ATOMIC_ACQ_REL))
                nvlog("vk: %d completion witnesses missing in %s - pool reuse is off for this process; pools are destroyed after their fences",
                      NVMTL_WIT_LOST_MAX, getprogname());
        } else c->wseq = 0;
    }
    c->timing.host_after_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (c->timing_pool && c->timing.clock.valid) {
        uint64_t pair[4] = {0};
        VkResult qr = pvkGetQueryPoolResults(g_dev, (VkQueryPool)c->timing_pool, 0, 2,
            sizeof pair, pair, 16, VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WITH_AVAILABILITY_BIT);
        if (qr == VK_SUCCESS && pair[1] && pair[3]) {
            c->timing.start_tick = pair[0]; c->timing.end_tick = pair[2]; c->timing.valid = 1;
            double a, b;
            if (nvmtl_vk_interval_seconds(&c->timing, &a, &b)) c->timing.valid = 0;
            else if (f->accounting_submitted) {
                nvmtl_gpu_accounting_complete(a, b, c->timing.host_after_ns, f->accounting_submitted);
                f->accounting_submitted = 0;
            }
        }
    }
    if (c->pt_pool && c->pt_n) {
        uint64_t r[256] = {0}; const unsigned n = c->pt_n;
        if (pvkGetQueryPoolResults(g_dev, (VkQueryPool)c->pt_pool, 0, 2 * n, sizeof(uint64_t) * 2 * n, r, 8, VK_QUERY_RESULT_64_BIT) == VK_SUCCESS) {
            static FILE *pf; if (!pf) { char fp[512]; const char *td = getenv("TMPDIR"); snprintf(fp, sizeof fp, "%s/nvmtl-passtime-%d.log", td && *td ? td : "/tmp", (int)getpid()); pf = fopen(fp, "a"); }
            const double us = g_lim.timestampPeriod / 1000.0; const uint64_t mask = g_timestamp_bits >= 64 ? ~0ull : ((1ull << g_timestamp_bits) - 1);
            const uint64_t seq = ++g_pt_seq;
            for (unsigned i = 0; pf && i < n; i++) {
                const double gpu = (double)((r[2 * i + 1] - r[2 * i]) & mask) * us;
                const double gap = i ? (double)((r[2 * i] - r[2 * i - 1]) & mask) * us : 0.0;
                fprintf(pf, "cb %llu pass %u %ux%u fmt %u gpu_us %.1f gap_us %.1f fs %08x %08x %08x %08x\n", (unsigned long long)seq, i, c->pt_w[i], c->pt_h[i], c->pt_f[i], gpu, gap,
                        c->pt_fs[i][0], c->pt_fs[i][1], c->pt_fs[i][2], c->pt_fs[i][3]);
            }
            if (pf) fflush(pf);
        }
        pvkDestroyQueryPool(g_dev, (VkQueryPool)c->pt_pool, NULL); c->pt_pool = NULL; c->pt_n = 0;
    }
    if (f->fence_refs) {
        if (atomic_fetch_sub_explicit(f->fence_refs, 1u, memory_order_acq_rel) == 1u) {
            free(f->fence_refs);
            nvmtl_fpool_push(fence);
        }
        f->fence_refs = NULL;
    } else {
        nvmtl_fpool_push(fence);
    }
    if (c->nsets > g_peak_sets) { g_peak_sets = c->nsets; nvlog("vk: commit high-water: %u descriptor sets = %u draws in one command buffer", c->nsets, c->nsets / 2); }
    if (c->nfb > g_peak_fbs) g_peak_fbs = c->nfb;
    if (c->skipped) nvlog("vk: commit with %u draws/dispatches SKIPPED (no descriptor set could be allocated)", c->skipped);
    const unsigned perf_sets = c->nsets;
    pt[6] = nvmtl_perf_now();
    if (pre->begun) {
        pre->cb.wseq = c->wseq; nvmtl_cmd_retire(&pre->cb); nvmtl_pre_drop(pre);
        const unsigned long long k = g_pre_subs++; g_pre_copies += pre->copies; g_pre_fills += pre->fills; g_pre_bytes += pre->bytes;
        if (!k || ((k + 1) & 0xFFF) == 0)
            nvlog("vk: pre-submit prologue census: %llu submits carried %llu managed uploads + %llu zero fills (%llu KB) - each WAS its own submit; %llu prologues failed",
                  k + 1, (unsigned long long)g_pre_copies, (unsigned long long)g_pre_fills, (unsigned long long)(g_pre_bytes >> 10), (unsigned long long)g_pre_fail);
    }
    int counter_status = c->counter_recording ? nvmtl_counter_finish(c) : 0;
    nvmtl_cmd_retire(c);
    pt[7] = nvmtl_perf_now();
    nvmtl_perf_submit(perf_sets, pt);
    return counter_status;
}

static void nvmtl_vk_buffer_destroy_body(nvk_buffer *b);
void nvmtl_vk_buffer_destroy(nvk_buffer *b)
{
    const uint64_t t0 = nvmtl_perf_now();
    const size_t n = b ? b->size : 0;
    nvmtl_vk_buffer_destroy_body(b);
    nvmtl_perf_note(NVP_BUFDEL, t0, n);
}
static void nvmtl_vk_buffer_destroy_body(nvk_buffer *b)
{
    if (g_state != 1 || !b || !b->buf) return;
    g_buf_gone++;
    pvkDestroyBuffer(g_dev, (VkBuffer)b->buf, NULL);
    if (b->pool) pool_buffer_release(b);
    if (!b->placed && !b->imported && b->mem && b->map && pvkUnmapMemory) { pvkUnmapMemory(g_dev, (VkDeviceMemory)b->mem); b->map = NULL; }
    if (b->bar1) g_bar1_bytes -= b->alloc;
    if (!b->placed && b->mem) {
        pvkFreeMemory(g_dev, (VkDeviceMemory)b->mem, NULL);
        __atomic_sub_fetch(&g_alloc_bytes, b->alloc, __ATOMIC_RELAXED);
        if (b->imported) __atomic_sub_fetch(&g_imported_bytes, b->alloc, __ATOMIC_RELAXED);
    }
    memset(b, 0, sizeof *b);
}

void nvmtl_vk_buffer_retire(nvk_buffer *b)
{
    if (g_state != 1 || !b || !b->buf) return;
    if (!bpark_on() || b->pool || b->placed || b->imported || b->moff || !b->mem || !b->alloc || b->alloc > NVMTL_BUFPARK_MAX1) {
        nvmtl_vk_buffer_destroy(b); return; }
    const uint64_t t0 = nvmtl_perf_now();
    const size_t n = b->size;
    nvk_buffer ev[NVMTL_BUFPARK_N + 1]; unsigned nev = 0;
    const uint64_t bpark_cap = nvmtl_bpark_max_bytes();
    if (!bpark_cap) { nvmtl_vk_buffer_destroy(b); return; }
    pthread_mutex_lock(&g_bpark_lock);
    while (g_bpark_n && (g_bpark_n >= NVMTL_BUFPARK_N || g_bpark_bytes + b->alloc > bpark_cap)) {
        ev[nev++] = g_bpark[0]; g_bpark_bytes -= g_bpark[0].alloc;
        memmove(&g_bpark[0], &g_bpark[1], (g_bpark_n - 1) * sizeof g_bpark[0]); g_bpark_n--; }
    g_bpark[g_bpark_n++] = *b; g_bpark_bytes += b->alloc;
    pthread_mutex_unlock(&g_bpark_lock);
    g_buf_gone++;
    memset(b, 0, sizeof *b);
    for (unsigned k = 0; k < nev; k++) bpark_free(&ev[k]);
    if (nev) atomic_fetch_add(&g_bpark_evicted, nev);
    atomic_fetch_add(&g_bpark_parked, 1); bpark_census("park");
    nvmtl_perf_note(NVP_BUFDEL, t0, n);
}

void nvmtl_vk_image_destroy(nvk_image *i)
{
    if (g_state != 1 || !i || !i->img) return;
    nvmtl_vk_image_upload_barrier(i);   // an async upload must finish before we free this image's memory (#96)
    g_img_gone++;
    if (i->view) { nvmtl_fb_cache_invalidate_view((VkImageView)i->view); pvkDestroyImageView(g_dev, (VkImageView)i->view, NULL); }
    nvmtl_av_cache_destroy_image((VkImage)i->img);
    pvkDestroyImage(g_dev, (VkImage)i->img, NULL);
    if (i->placed == 2) { ipool_image_release(i); }
    else if (!i->placed && i->mem) { pvkFreeMemory(g_dev, (VkDeviceMemory)i->mem, NULL); __atomic_sub_fetch(&g_alloc_bytes, i->alloc, __ATOMIC_RELAXED); if (i->sysmem) { g_sys_bytes -= i->alloc; g_sys_align -= (i->alloc + 65535ull) & ~65535ull; } else { g_vram_bytes -= i->alloc; g_img_align -= (i->alloc + 65535ull) & ~65535ull; }    }
    memset(i, 0, sizeof *i);
}

static uint64_t g_res1_off, g_res1_on, g_res1_refused, g_res1_off_b, g_res1_on_b;
void nvmtl_vk_res1_stats(uint64_t out[6]) { out[0] = g_res1_off; out[1] = g_res1_on; out[2] = g_res1_refused;
    out[3] = g_res1_off_b >> 20; out[4] = g_res1_on_b >> 20; out[5] = g_res1_calls; }
int nvmtl_vk_image_reback(nvk_image *i, int to_sysmem, int a8)
{
    if (g_state != 1 || !i || !i->img || i->placed || !i->usage || i->vfl || i->samples > 1 || i->mtl_type == 4 || i->mtl_type > 7
        || (i->usage & VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)) return -1;
    nvmtl_vk_image_upload_barrier(i);   // migrating the image recreates its memory: drain a pending upload first
    if (!to_sysmem == !i->sysmem) return 1;
    const uint32_t t = i->mtl_type;
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, (VkImageCreateFlags)i->vkflags,
        t == 7 ? VK_IMAGE_TYPE_3D : t < 2 ? VK_IMAGE_TYPE_1D : VK_IMAGE_TYPE_2D, (VkFormat)i->fmt,
        { i->w, i->h, t == 7 ? i->layers : 1 }, i->mips ? i->mips : 1, t == 7 ? 1 : i->layers, VK_SAMPLE_COUNT_1_BIT,
        VK_IMAGE_TILING_OPTIMAL, (VkImageUsageFlags)i->usage, VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    nvmtl_own_views own; nvmtl_vk_image_formats(&ici, &own, i->own_views);
    VkImage img = VK_NULL_HANDLE; VkDeviceMemory mem = VK_NULL_HANDLE; VkImageView view = VK_NULL_HANDLE;
    if (nvmtl_typed_CreateImage(g_dev, &ici, NULL, &img) != VK_SUCCESS) return -1;
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, img, &mr);
    int mt = -1;
    if (to_sysmem) {
        for (uint32_t k = 0; k < g_memp.memoryTypeCount; k++)
            if ((mr.memoryTypeBits & (1u << k)) && !(g_memp.memoryTypes[k].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) { mt = (int)k; break; }
    } else {
        if (nvmtl_vk_vram_wall(mr.size, NULL, NULL, NULL, NULL)) { pvkDestroyImage(g_dev, img, NULL); g_res1_refused++; return 1; }
        mt = memtype(mr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    }
    if (mt < 0) { pvkDestroyImage(g_dev, img, NULL); return -1; }
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr.size, (uint32_t)mt };
    if (pvkAllocateMemory(g_dev, &mai, NULL, &mem) != VK_SUCCESS) { pvkDestroyImage(g_dev, img, NULL); if (!to_sysmem) g_res1_refused++; return to_sysmem ? -1 : 1; }
    if (pvkBindImageMemory(g_dev, img, mem, 0) != VK_SUCCESS) { pvkFreeMemory(g_dev, mem, NULL); pvkDestroyImage(g_dev, img, NULL); return -1; }
    VkComponentMapping swz = a8 ? (VkComponentMapping){ VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_R }
                                : (VkComponentMapping){ 0, 0, 0, 0 };
    VkImageViewType viewType = t == 0 ? VK_IMAGE_VIEW_TYPE_1D : t == 1 ? VK_IMAGE_VIEW_TYPE_1D_ARRAY : t == 3 ? VK_IMAGE_VIEW_TYPE_2D_ARRAY
                             : t == 5 ? VK_IMAGE_VIEW_TYPE_CUBE : t == 6 ? VK_IMAGE_VIEW_TYPE_CUBE_ARRAY : t == 7 ? VK_IMAGE_VIEW_TYPE_3D : VK_IMAGE_VIEW_TYPE_2D;
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, img, viewType,
        (VkFormat)i->fmt, swz, { VK_IMAGE_ASPECT_COLOR_BIT, 0, i->mips ? i->mips : 1, 0, t == 7 ? 1 : i->layers } };
    VkImageViewUsageCreateInfo uci;
    int vg = nvmtl_vk_view_guard(i, i->fmt, a8, viewType, vci.subresourceRange.levelCount, &uci, "reback");
    if (vg > 0) vci.pNext = &uci;
    if (vg < 0 || pvkCreateImageView(g_dev, &vci, NULL, &view) != VK_SUCCESS) { pvkFreeMemory(g_dev, mem, NULL); pvkDestroyImage(g_dev, img, NULL); return -1; }
    if (i->view) { nvmtl_fb_cache_invalidate_view((VkImageView)i->view); pvkDestroyImageView(g_dev, (VkImageView)i->view, NULL); }
    nvmtl_av_cache_destroy_image((VkImage)i->img);
    pvkDestroyImage(g_dev, (VkImage)i->img, NULL);
    if (i->mem) { pvkFreeMemory(g_dev, (VkDeviceMemory)i->mem, NULL); __atomic_sub_fetch(&g_alloc_bytes, i->alloc, __ATOMIC_RELAXED); if (i->sysmem) { g_sys_bytes -= i->alloc; g_sys_align -= (i->alloc + 65535ull) & ~65535ull; } else { g_vram_bytes -= i->alloc; g_img_align -= (i->alloc + 65535ull) & ~65535ull; }    }
    uint64_t aligned = (mr.size + 65535ull) & ~65535ull;
    __atomic_add_fetch(&g_alloc_bytes, mr.size, __ATOMIC_RELAXED);
    if (to_sysmem) { g_sys_bytes += mr.size; g_sys_align += aligned; g_res1_off++; g_res1_off_b += i->alloc; }
    else { g_vram_bytes += mr.size; g_img_align += aligned; nvmtl_vk_budget_charge(mr.size); g_res1_on++; g_res1_on_b += mr.size; }
    i->img = img; i->mem = mem; i->view = view; i->alloc = mr.size; i->sysmem = to_sysmem ? 1 : 0; i->a8 = a8 ? 1u : 0u; i->layout = VK_IMAGE_LAYOUT_UNDEFINED;
    return 0;
}

static uint64_t g_res2_off, g_res2_on, g_res2_off_b, g_res2_on_b, g_res2_fail;
void nvmtl_vk_res2_stats(uint64_t out[5]) { out[0] = g_res2_off; out[1] = g_res2_on; out[2] = g_res2_off_b >> 20; out[3] = g_res2_on_b >> 20; out[4] = g_res2_fail; }
int nvmtl_vk_vram_room(uint64_t want) { g_budget_stale = 1; return !nvmtl_vk_vram_wall0(want, NULL, NULL, NULL, NULL); }
uint64_t nvmtl_vk_vram_free_now(void) { uint64_t f = 0; g_budget_stale = 1; (void)nvmtl_vk_vram_wall0(0, &f, NULL, NULL, NULL); return f; }
uint64_t nvmtl_vk_vram_headroom(void) { return NVMTL_VRAM_HEADROOM; }
void nvmtl_vk_bindless_rewrite(uint32_t slot, nvmtl_heap_views view)
{
    if (!g_heapSet || slot < (g_heap_extended ? NVMTL_HEAP_FIRST : 1) || slot >= NVMTL_BINDLESS_SLOTS || !view.sample) return;
    pthread_mutex_lock(&g_heap_lock); nvmtl_heap_write_locked(slot, view, 0); pthread_mutex_unlock(&g_heap_lock);
}
void nvmtl_vk_image_free_backing(nvk_image *o)
{
    if (g_state != 1 || !o || !o->img) return;
    nvmtl_vk_image_upload_barrier(o);
    if (o->view) { nvmtl_fb_cache_invalidate_view((VkImageView)o->view); pvkDestroyImageView(g_dev, (VkImageView)o->view, NULL); }
    nvmtl_av_cache_destroy_image((VkImage)o->img);
    pvkDestroyImage(g_dev, (VkImage)o->img, NULL);
    if (o->mem) { pvkFreeMemory(g_dev, (VkDeviceMemory)o->mem, NULL); __atomic_sub_fetch(&g_alloc_bytes, o->alloc, __ATOMIC_RELAXED); if (o->sysmem) { g_sys_bytes -= o->alloc; g_sys_align -= (o->alloc + 65535ull) & ~65535ull; } else { g_vram_bytes -= o->alloc; g_img_align -= (o->alloc + 65535ull) & ~65535ull; }    }
    memset(o, 0, sizeof *o);
}
static __thread nvk_cmdbuf t_mig_cb; static __thread nvk_cmdbuf *t_mig_batch; static __thread unsigned t_mig_n;
int nvmtl_vk_mig_batch_begin(void)
{
    if (t_mig_batch) return 0;
    if (nvmtl_vk_cmd_begin(NULL, &t_mig_cb)) return -1;
    t_mig_batch = &t_mig_cb; t_mig_n = 0; return 0;
}
int nvmtl_vk_mig_batch_end(void)
{
    nvk_cmdbuf *c = t_mig_batch; if (!c) return 0;
    t_mig_batch = NULL;
    if (!t_mig_n) { nvmtl_vk_cmd_abandon(c); return 0; }
    const unsigned n = t_mig_n; t_mig_n = 0;
    const int r = nvmtl_vk_submit_wait(c);
    if (r) nvlog("residency (res2): evict-batch of %u copies FAILED to complete (%d) - those textures now read undefined contents", n, r);
    return r;
}
int nvmtl_vk_image_migrate(nvk_image *i, int to_sysmem, int a8, nvk_image *old_out)
{
    if (g_state != 1 || !i || !i->img || i->placed || !i->usage || i->vfl || i->samples > 1 || i->mtl_type == 4 || i->mtl_type > 7
        || (i->usage & VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)) return -1;
    if (!to_sysmem == !i->sysmem) return 1;
    nvmtl_vk_image_upload_barrier(i);   // as in reback: a pending upload still writes the old memory
    const uint32_t t = i->mtl_type, mips = i->mips ? i->mips : 1, nl = t == 7 ? 1 : (i->layers ? i->layers : 1);
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, (VkImageCreateFlags)i->vkflags,
        t == 7 ? VK_IMAGE_TYPE_3D : t < 2 ? VK_IMAGE_TYPE_1D : VK_IMAGE_TYPE_2D, (VkFormat)i->fmt,
        { i->w, i->h, t == 7 ? i->layers : 1 }, mips, nl, VK_SAMPLE_COUNT_1_BIT,
        VK_IMAGE_TILING_OPTIMAL, (VkImageUsageFlags)i->usage, VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    nvmtl_own_views own; nvmtl_vk_image_formats(&ici, &own, i->own_views);
    VkImage img = VK_NULL_HANDLE; VkDeviceMemory mem = VK_NULL_HANDLE; VkImageView view = VK_NULL_HANDLE;
    if (nvmtl_typed_CreateImage(g_dev, &ici, NULL, &img) != VK_SUCCESS) return -1;
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, img, &mr);
    int mt = -1;
    if (to_sysmem) {
        for (uint32_t k = 0; k < g_memp.memoryTypeCount; k++)
            if ((mr.memoryTypeBits & (1u << k)) && !(g_memp.memoryTypes[k].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) { mt = (int)k; break; }
    } else {
        if (nvmtl_vk_vram_wall0(mr.size, NULL, NULL, NULL, NULL)) { pvkDestroyImage(g_dev, img, NULL); return 1; }
        mt = memtype(mr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    }
    if (mt < 0) { pvkDestroyImage(g_dev, img, NULL); return -1; }
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr.size, (uint32_t)mt };
    if (pvkAllocateMemory(g_dev, &mai, NULL, &mem) != VK_SUCCESS) { pvkDestroyImage(g_dev, img, NULL); return to_sysmem ? -1 : 1; }
    if (pvkBindImageMemory(g_dev, img, mem, 0) != VK_SUCCESS) goto fail;
    { VkComponentMapping swz = a8 ? (VkComponentMapping){ VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_R }
                                  : (VkComponentMapping){ 0, 0, 0, 0 };
      VkImageViewType vt = t == 0 ? VK_IMAGE_VIEW_TYPE_1D : t == 1 ? VK_IMAGE_VIEW_TYPE_1D_ARRAY : t == 3 ? VK_IMAGE_VIEW_TYPE_2D_ARRAY
                         : t == 5 ? VK_IMAGE_VIEW_TYPE_CUBE : t == 6 ? VK_IMAGE_VIEW_TYPE_CUBE_ARRAY : t == 7 ? VK_IMAGE_VIEW_TYPE_3D : VK_IMAGE_VIEW_TYPE_2D;
      VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, img, vt, (VkFormat)i->fmt, swz,
                                    { VK_IMAGE_ASPECT_COLOR_BIT, 0, mips, 0, nl } };
      VkImageViewUsageCreateInfo uci;
      int vg = nvmtl_vk_view_guard(i, i->fmt, a8, vt, mips, &uci, "migrate");
      if (vg > 0) vci.pNext = &uci;
      if (vg < 0 || pvkCreateImageView(g_dev, &vci, NULL, &view) != VK_SUCCESS) goto fail; }
    const VkImageLayout was = (VkImageLayout)i->layout;
    if (was != VK_IMAGE_LAYOUT_UNDEFINED) {
        nvk_cmdbuf c0, *cp = t_mig_batch; if (!cp) { if (nvmtl_vk_cmd_begin(NULL, &c0)) goto fail; cp = &c0; }
        const VkImageSubresourceRange rr = { VK_IMAGE_ASPECT_COLOR_BIT, 0, mips, 0, nl };
        VkImageMemoryBarrier b[2] = {
            { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT,
              was, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)i->img, rr },
            { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
              VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, img, rr } };
        pvkCmdPipelineBarrier(cp->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 2, b);
        VkImageCopy reg[16]; const uint32_t nm = mips > 16 ? 16 : mips;
        for (uint32_t m = 0; m < nm; m++) {
            const uint32_t w = i->w >> m ? i->w >> m : 1, h = i->h >> m ? i->h >> m : 1, d = t == 7 ? (i->layers >> m ? i->layers >> m : 1) : 1;
            reg[m] = (VkImageCopy){ { VK_IMAGE_ASPECT_COLOR_BIT, m, 0, nl }, { 0, 0, 0 }, { VK_IMAGE_ASPECT_COLOR_BIT, m, 0, nl }, { 0, 0, 0 }, { w, h, d } };
        }
        pvkCmdCopyImage(cp->cb, (VkImage)i->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, nm, reg);
        VkImageMemoryBarrier a = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
            VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, was,
            VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, img, rr };
        pvkCmdPipelineBarrier(cp->cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, NULL, 0, NULL, 1, &a);
        // the GPU is lost or hangs and may still write the new image: it stays
        if (cp == &c0) { if (nvmtl_vk_submit_wait(&c0)) { g_res2_fail++; return -1; } }
        else t_mig_n++;
    }
    *old_out = *i;
    { uint64_t aligned = (mr.size + 65535ull) & ~65535ull;
      __atomic_add_fetch(&g_alloc_bytes, mr.size, __ATOMIC_RELAXED);
      if (to_sysmem) { g_sys_bytes += mr.size; g_sys_align += aligned; g_res2_off++; g_res2_off_b += i->alloc; }
      else { g_vram_bytes += mr.size; g_img_align += aligned; nvmtl_vk_budget_charge(mr.size); g_res2_on++; g_res2_on_b += mr.size; } }
    i->img = img; i->mem = mem; i->view = view; i->alloc = mr.size; i->sysmem = to_sysmem ? 1 : 0; i->a8 = a8 ? 1u : 0u; i->layout = (uint32_t)was;
    return 0;
fail:
    if (view) pvkDestroyImageView(g_dev, view, NULL);
    pvkDestroyImage(g_dev, img, NULL);
    pvkFreeMemory(g_dev, mem, NULL);
    g_res2_fail++;
    return -1;
}

int nvmtl_vk_buffer_migrate(nvk_buffer *b, int to_sysmem)
{
    if (g_state != 1 || !b || !b->sparse || !b->buf || !b->mem) return -1;
    if (!to_sysmem == !b->sysmem) return 1;
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, (VkBuffer)b->buf, &mr);
    int mt;
    if (to_sysmem) mt = nvmtl_vk_sysmem_type(mr.memoryTypeBits);
    else { if (nvmtl_vk_vram_wall0(mr.size, NULL, NULL, NULL, NULL)) return 1; mt = memtype(mr.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT); }
    if (mt < 0) return -1;
    VkMemoryAllocateFlagsInfo mafi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, NULL, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &mafi, mr.size, (uint32_t)mt };
    VkDeviceMemory nm = VK_NULL_HANDLE;
    if (pvkAllocateMemory(g_dev, &mai, NULL, &nm) != VK_SUCCESS) return to_sysmem ? -1 : 1;
    VkBufferCreateInfo tci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, mr.size, VK_BUFFER_USAGE_TRANSFER_DST_BIT,
                               VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer tmp = VK_NULL_HANDLE;
    if (pvkCreateBuffer(g_dev, &tci, NULL, &tmp) != VK_SUCCESS) { pvkFreeMemory(g_dev, nm, NULL); return -1; }
    if (pvkBindBufferMemory(g_dev, tmp, nm, 0) != VK_SUCCESS) { pvkDestroyBuffer(g_dev, tmp, NULL); pvkFreeMemory(g_dev, nm, NULL); return -1; }
    { nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(NULL, &c)) { pvkDestroyBuffer(g_dev, tmp, NULL); pvkFreeMemory(g_dev, nm, NULL); return -1; }
      VkMemoryBarrier pre = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT };
      pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &pre, 0, NULL, 0, NULL);
      VkBufferCopy bc = { 0, 0, b->size < mr.size ? b->size : mr.size };
      pvkCmdCopyBuffer(c.cb, (VkBuffer)b->buf, tmp, 1, &bc);
      VkMemoryBarrier post = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT };
      pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &post, 0, NULL, 0, NULL);
      if (nvmtl_vk_submit_wait(&c)) { pvkDestroyBuffer(g_dev, tmp, NULL); pvkFreeMemory(g_dev, nm, NULL); return -1; } }
    pvkDestroyBuffer(g_dev, tmp, NULL);
    if (nvmtl_vk_sparse_bind((VkBuffer)b->buf, 1, nm, mr.size)) {
        if (nvmtl_vk_sparse_bind((VkBuffer)b->buf, 0, (VkDeviceMemory)b->mem, mr.size))
            nvlog("residency (res3): a %llu MB buffer is LEFT WITHOUT BACKING (rebind and restore both refused) - its GPU address will fault",
                  (unsigned long long)(mr.size >> 20));
        pvkFreeMemory(g_dev, nm, NULL);
        return -1;
    }
    pvkFreeMemory(g_dev, (VkDeviceMemory)b->mem, NULL);
    __atomic_sub_fetch(&g_alloc_bytes, b->alloc, __ATOMIC_RELAXED);
    __atomic_add_fetch(&g_alloc_bytes, mr.size, __ATOMIC_RELAXED);
    if (to_sysmem) { g_res3_off++; g_res3_off_b += b->alloc; }
    else { nvmtl_vk_budget_charge(mr.size); g_res3_on++; g_res3_on_b += mr.size; }
    b->mem = nm; b->alloc = mr.size; b->sysmem = to_sysmem ? 1 : 0; b->mtype1 = mt + 1;
    return 0;
}

void nvmtl_vk_queue_destroy(nvk_queue *q)
{
    if (g_state != 1 || !q) return;
    nvmtl_vk_buffer_destroy(&q->stage);
    if (q->pool) pvkDestroyCommandPool(g_dev, (VkCommandPool)q->pool, NULL);
    memset(q, 0, sizeof *q);
}

size_t nvmtl_vk_allocated_bytes(void) { return __atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED); }
size_t nvmtl_vk_imported_bytes(void) { return __atomic_load_n(&g_imported_bytes, __ATOMIC_RELAXED); }

/* One reusable staging buffer per thread for surface uploads, instead of a new one per upload (community patch #96).
 * The upload itself stays synchronous: #96 also deferred the fence wait to overlap uploads, but
 * nvmtl_vk_image_destroy() frees an image and its memory at once, so an app that uploads a surface and frees it
 * (IOSurface-backed textures do) would leave the GPU copying into freed memory. A thread keeps at most
 * NVMTL_UPSTAGE_KEEP bytes between uploads (a 4K BGRA frame); a larger one-off upload frees its buffer afterwards. */
#define NVMTL_UPSTAGE_KEEP (32u << 20)
typedef struct { nvk_buffer buf; nvk_cmdbuf cb; } nvmtl_upstage;
static pthread_key_t g_upstage_key; static pthread_once_t g_upstage_once = PTHREAD_ONCE_INIT;
static void nvmtl_upstage_free(void *p)
{
    nvmtl_upstage *st = p;
    if (!st) return;
    if (st->buf.buf) nvmtl_vk_buffer_destroy(&st->buf);
    free(st);
}
static void nvmtl_upstage_key_make(void)
{
    if (pthread_key_create(&g_upstage_key, nvmtl_upstage_free)) nvlog("stage: pthread_key_create FAILED");
}
static nvmtl_upstage *nvmtl_upstage_get(size_t size)
{
    pthread_once(&g_upstage_once, nvmtl_upstage_key_make);
    nvmtl_upstage *st = pthread_getspecific(g_upstage_key);
    if (!st) {
        st = calloc(1, sizeof *st);
        if (!st) return NULL;
        if (pthread_setspecific(g_upstage_key, st)) { free(st); return NULL; }
    }
    if (!st->buf.buf || st->buf.size < size) {
        if (st->buf.buf) nvmtl_vk_buffer_destroy(&st->buf);
        memset(&st->buf, 0, sizeof st->buf);
        if (nvmtl_vk_buffer_create(size, 1, &st->buf)) { memset(&st->buf, 0, sizeof st->buf); return NULL; }
    }
    return st;
}

// Streaming loads avoid serial PCIe reads from write-combining IOSurface pages.
// Ordinary memory, unaligned sources, short rows, and other CPUs retain memcpy.
#if defined(__x86_64__)
#include <immintrin.h>
__attribute__((target("sse4.1")))
static void nvmtl_copy_surface_stream(void *dst, const void *src, size_t n)
{
    const __m128i *s = (const __m128i *)src;
    char *d = (char *)dst;
    const size_t blocks = n / 64;
    _mm_mfence();
    for (size_t i = 0; i < blocks; i++, s += 4, d += 64) {
        const __m128i a = _mm_stream_load_si128((__m128i *)s);
        const __m128i b = _mm_stream_load_si128((__m128i *)s + 1);
        const __m128i c = _mm_stream_load_si128((__m128i *)s + 2);
        const __m128i e = _mm_stream_load_si128((__m128i *)s + 3);
        _mm_storeu_si128((__m128i *)d, a);
        _mm_storeu_si128((__m128i *)(d + 16), b);
        _mm_storeu_si128((__m128i *)(d + 32), c);
        _mm_storeu_si128((__m128i *)(d + 48), e);
    }
    _mm_mfence();
    memcpy(d, s, n - blocks * 64);
}
#endif
static void nvmtl_copy_from_surface(void *dst, const void *src, size_t n)
{
#if defined(__x86_64__)
    if (n >= 4096 && !((uintptr_t)src & 15) && __builtin_cpu_supports("sse4.1")) {
        nvmtl_copy_surface_stream(dst, src, n); return;
    }
#endif
    memcpy(dst, src, n);
}

// Surface-in from the IOSurface's own pages. nvmtl_vk_image_write reads every byte of the surface with the CPU, and
// WindowServer lets go of a client's surface after each frame, so for a large window most of that copy is page faults:
// a full-screen 4K Safari window took ~20 ms per upload against ~7 ms for a 3200x1800 one. Importing the locked pages as
// host memory (VK_EXT_external_memory_host) lets the copy engine read them, and the CPU never touches them (~8 ms at 4K).
// The caller holds the surface lock across the call, and the import is released before it returns.
// Non-zero when the pages cannot be imported (block-compressed format, base or length not a multiple of the import
// alignment, no host import on this device); the caller then uses nvmtl_vk_image_write.
// <nullmoth-3.0 cb6029b8> A buffer-to-image copy into a multisample image is invalid Vulkan and can fault GPU firmware.
static int nvmtl_copy_into_multisample(const char *who, const nvk_image *img)
{
    if (!img || img->samples <= 1) return 0;
    static _Atomic int said;
    if (atomic_fetch_add(&said, 1) < 8) nvlog("%s: %ux%u image has %u samples - a buffer is not copied into a multisample image, refused", who, img->w, img->h, img->samples);
    return 1;
}
int nvmtl_vk_image_write_host(nvk_queue *q, nvk_image *img, void *base, size_t row_bytes, size_t bytes)
{
    if (nvmtl_copy_into_multisample("image_write_host", img)) return -1;
    const size_t bpp = img->bpp ? img->bpp : 4;
    // bufferRowLength counts texels, so the row pitch has to be a whole number of them
    if (img->bw > 1 || img->bh > 1 || !row_bytes || row_bytes % bpp || row_bytes < (size_t)img->w * bpp) return -1;
    if (g_host_align) bytes = (bytes + g_host_align - 1) & ~(g_host_align - 1);
    if ((size_t)img->h * row_bytes > bytes) return -1;
    nvk_buffer hb;
    if (nvmtl_vk_buffer_import_host(base, bytes, &hb)) return -1;
    nvk_cmdbuf c;
    if (nvmtl_vk_cmd_begin(q, &c)) { nvmtl_vk_buffer_destroy(&hb); return -1; }
    VkImageSubresourceRange range = { nvmtl_barrier_aspect(img), 0, 1, 0, 1 };
    VkImageMemoryBarrier toDst = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toDst);
    VkBufferImageCopy bic = { 0, (uint32_t)(row_bytes / bpp), 0, { nvmtl_copy_aspect(img), 0, 0, 1 }, { 0, 0, 0 }, { img->w, img->h, 1 } };
    pvkCmdCopyBufferToImage(c.cb, (VkBuffer)hb.buf, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &bic);
    VkImageMemoryBarrier toRead = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
        VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &toRead);
    img->layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    const int rc = nvmtl_vk_submit_wait_at(&c, "surface upload (imported pages)");
    nvmtl_vk_buffer_destroy(&hb);
    return rc;
}

// <wtl>
// A CPU-written IOSurface is uploaded at bind time (nvmtlSurfaceIn). Waiting for that copy put one GPU round trip
// into every bind of a changed surface: Chromium with CPU raster binds a fresh tile surface per draw and its GPU
// process spent its scroll frames in these waits (Discord's DM list). The copy now takes the async region
// path: it has its own staging buffer, queue order and its SHADER_READ barrier put it before the draw that samples
// the image, and the handle is finished before a readback, destroy or re-upload. Apps only: WindowServer's surfaces
// keep the synchronous upload. NVMTL_ASYNC_SURFACE_UPLOAD=0 turns it off.
static __thread int g_up_force_async;   // set by nvmtl_vk_image_write for one surface upload
static int nvmtl_async_surface_upload(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_ASYNC_SURFACE_UPLOAD"), *me = getprogname();
        on = e ? e[0] == '1' : !(me && !strcmp(me, "WindowServer"));
        nvlog("vk: async surface upload %s (NVMTL_ASYNC_SURFACE_UPLOAD=%s)", on ? "ON" : "OFF", e ? e : "unset");
    }
    return on;
}
// </wtl>
int nvmtl_vk_image_write(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes)
{
    if (nvmtl_copy_into_multisample("image_write", img)) return -1;
    // <wtl>
    if (nvmtl_async_surface_upload() && img->bw <= 1 && img->bh <= 1 && (img->layers ? img->layers : 1) == 1) {
        g_up_force_async = 1;
        const int rc = nvmtl_vk_image_write_region_level_layer(q, img, src, row_bytes, 0, 0, img->w, img->h, 0, 0);
        g_up_force_async = 0;
        return rc;
    }
    // </wtl>
    const size_t bpp = img->bpp ? img->bpp : 4;
    const uint32_t cols = nvmtl_blocks(img->w, img->bw), rows = nvmtl_blocks(img->h, img->bh);
    if (row_bytes < (size_t)cols * bpp) { nvlog("image_write: bytesPerRow %zu < %u blocks * %zu B", row_bytes, cols, bpp); return -1; }
    const size_t tight = (size_t)cols * bpp;
    nvmtl_upstage *sl = nvmtl_upstage_get(tight * (size_t)rows);
    if (!sl) return -1;
    uint8_t *dst = (uint8_t *)sl->buf.map;
    if (row_bytes == tight) nvmtl_copy_from_surface(dst, src, tight * (size_t)rows);   /* a 4K surface is 2160 rows of 15 KB: one pass, not 2160 calls */
    else for (uint32_t y = 0; y < rows; y++)
        nvmtl_copy_from_surface(dst + (size_t)y * tight, (const uint8_t *)src + (size_t)y * row_bytes, tight);
    nvk_cmdbuf *const c = &sl->cb;
    if (nvmtl_vk_cmd_begin(q, c)) return -1;
    VkImageSubresourceRange range = { nvmtl_barrier_aspect(img), 0, 1, 0, 1 };
    VkImageMemoryBarrier toDst = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toDst);
    VkBufferImageCopy bic = { 0, 0, 0, { nvmtl_copy_aspect(img), 0, 0, 1 }, { 0, 0, 0 }, { img->w, img->h, 1 } };
    pvkCmdCopyBufferToImage(c->cb, (VkBuffer)sl->buf.buf, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &bic);
    VkImageMemoryBarrier toRead = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
        VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &toRead);
    img->layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    const int rc = nvmtl_vk_submit_wait_at(c, "surface upload");
    if (sl->buf.size > NVMTL_UPSTAGE_KEEP) { nvmtl_vk_buffer_destroy(&sl->buf); memset(&sl->buf, 0, sizeof sl->buf); }
    return rc;
}

int nvmtl_vk_copy_buffer(nvk_queue *q, nvk_buffer *src, size_t srcOff, nvk_buffer *dst, size_t dstOff, size_t size)
{
    const uint64_t t0 = nvmtl_perf_now();
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    if (nvmtl_vk_cmd_copy_buffer(&c, src, srcOff, dst, dstOff, size)) { nvmtl_vk_cmd_abandon(&c); return -1; }
    const int k0 = g_perf_kind; g_perf_kind |= 2;
    const int r = nvmtl_vk_submit_wait(&c);
    g_perf_kind = k0;
    nvmtl_perf_note(NVP_COPY, t0, size);
    return r;
}

int nvmtl_vk_image_read(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes)
{
    nvmtl_vk_image_upload_barrier(img);   // a readback must observe a pending async upload: finish it first
    const size_t bpp = img->bpp ? img->bpp : 4;
    const uint32_t cols = nvmtl_blocks(img->w, img->bw), rows = nvmtl_blocks(img->h, img->bh);
    if (row_bytes < (size_t)cols * bpp) { nvlog("image_read: bytesPerRow %zu < %u blocks * %zu B", row_bytes, cols, bpp); return -1; }
    nvk_buffer stage;
    if (nvmtl_vk_stage(q, (size_t)cols * rows * bpp, &stage)) return -1;
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    // SurfaceOut also reads images last used as sampled/storage images or blit
    // destinations. A completed fence does not change their image layout or
    // provide the transfer-read dependency. Transition the copied subresource.
    VkImageSubresourceRange range = { nvmtl_barrier_aspect(img), 0, 1, 0, 1 };
    VkImageMemoryBarrier toSrc = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
        VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_READ_BIT,
        (VkImageLayout)img->layout, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
    pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
                         0, 0, NULL, 0, NULL, 1, &toSrc);
    img->layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    VkBufferImageCopy bic = { 0, 0, 0, { nvmtl_copy_aspect(img), 0, 0, 1 }, { 0, 0, 0 }, { img->w, img->h, 1 } };
    pvkCmdCopyImageToBuffer(c.cb, img->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, stage.buf, 1, &bic);
    if (nvmtl_vk_submit_wait(&c)) return -1;
    const uint8_t *src = (const uint8_t *)stage.map;
    for (uint32_t y = 0; y < rows; y++) memcpy((uint8_t *)dst + y * row_bytes, src + (size_t)y * cols * bpp, (size_t)cols * bpp);
    return 0;
}

// <wtl>
// Surface-in/out on an Intel or AMD GPU staged each frame through a write-combining buffer that the CPU then copied:
// about 8 ms per 2560x1600 surface (N-266, I-108). The surface's own pages, imported once as a host pointer, let the
// GPU copy straight into or out of them.
int nvmtl_vk_surface_host_on(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_NO_SURFACE_HOST");
        on = !nvmtl_vk_init() && g_host_import && g_host_align && nvmtl_vk_vendor() != 0x10de && !(e && e[0] == '1');
        nvlog("vk: IOSurface copies %s (host import %s, NVMTL_NO_SURFACE_HOST=%s)", on ? "go straight to the surface's pages"
              : "stage through a buffer", g_host_import ? "present" : "ABSENT", e ? e : "unset");
    }
    return on;
}
// The kernel lets go of a closed host import only during a later one. A surface that dies before that leaves its pages with
// the process until the process ends, so the last reference is dropped four imports later, or after two seconds.
static os_unfair_lock g_surf_late_lock = OS_UNFAIR_LOCK_INIT;
static struct { CFTypeRef surf; uint64_t imports, ns; } *g_surf_late;
static uint32_t g_surf_late_n, g_surf_late_cap;
static uint64_t g_surf_imports;
static int g_surf_late_timer;
static void nvmtl_surface_late_drop(int import, int timer)
{
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    CFTypeRef gone[32]; uint32_t k; int again = 0;
    do {
        os_unfair_lock_lock(&g_surf_late_lock);
        if (import) { g_surf_imports++; import = 0; }
        for (k = 0; k < 32 && k < g_surf_late_n && (g_surf_late[k].imports + 4 <= g_surf_imports || now - g_surf_late[k].ns > 1900000000ull); k++)
            gone[k] = g_surf_late[k].surf;
        if (k) memmove(g_surf_late, g_surf_late + k, (g_surf_late_n -= k) * sizeof *g_surf_late);
        if (timer && k < 32) again = g_surf_late_timer = g_surf_late_n != 0;
        os_unfair_lock_unlock(&g_surf_late_lock);
        for (uint32_t i = 0; i < k; i++) CFRelease(gone[i]);
    } while (k == 32);
    if (again) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ nvmtl_surface_late_drop(0, 1); });
}
void nvmtl_vk_surface_release_late(CFTypeRef surf)
{
    os_unfair_lock_lock(&g_surf_late_lock);
    if (g_surf_late_n == g_surf_late_cap) {
        void *grown = realloc(g_surf_late, (g_surf_late_cap + 64) * sizeof *g_surf_late);
        if (!grown) { os_unfair_lock_unlock(&g_surf_late_lock); CFRelease(surf); return; }
        g_surf_late = grown; g_surf_late_cap += 64;
    }
    g_surf_late[g_surf_late_n].surf = surf; g_surf_late[g_surf_late_n].imports = g_surf_imports;
    g_surf_late[g_surf_late_n++].ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    const int arm = !g_surf_late_timer; g_surf_late_timer = 1;
    os_unfair_lock_unlock(&g_surf_late_lock);
    if (arm) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ nvmtl_surface_late_drop(0, 1); });
}
int nvmtl_vk_surface_host_import(void *base, size_t alloc, nvk_buffer *out)
{
    memset(out, 0, sizeof *out);
    if (!nvmtl_vk_surface_host_on() || !base) return -1;
    // WindowServer's window surfaces end mid-page (2472x1376: 3332.5 pages); rounding down cut off their last row.
    // The rest of that page is still the surface's own mapping, so round up when one VM region covers it.
    size_t len = alloc & ~(g_host_align - 1);
    if (len < alloc && !getenv("NVMTL_NO_SURFACE_ROUNDUP")) {
        mach_vm_address_t a = (mach_vm_address_t)(uintptr_t)base; mach_vm_size_t sz = 0;
        vm_region_basic_info_data_64_t info; mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj = MACH_PORT_NULL;
        const size_t up = (alloc + g_host_align - 1) & ~(g_host_align - 1);
        if (mach_vm_region(mach_task_self(), &a, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj) == KERN_SUCCESS
            && a <= (uintptr_t)base && (uintptr_t)base + up <= a + sz) len = up;
        static int said; if (said++ < 4) nvlog("surface host import: %zu-byte surface ends mid-page -> %zu bytes (%s)", alloc, len,
                                               len == up ? "rounded up inside its own mapping" : "rounded down, region too short");
    }
    const int r = nvmtl_vk_buffer_import_host_ex(base, len, out, 1);
    if (!r) nvmtl_surface_late_drop(1, 0);
    return r;
}
// to_image: buffer -> image (surface-in), else image -> buffer (surface-out); off/row_bytes locate the plane in hb
int nvmtl_vk_image_xfer_host(nvk_queue *q, nvk_image *img, nvk_buffer *hb, size_t off, size_t row_bytes, int to_image)
{
    const size_t bpp = img->bpp ? img->bpp : 4;
    if (!hb->buf || img->bw > 1 || img->bh > 1 || (img->layers ? img->layers : 1) != 1 || !img->w || !img->h
        || row_bytes % bpp || row_bytes < (size_t)img->w * bpp
        || off + row_bytes * (img->h - 1) + (size_t)img->w * bpp > hb->size) return -1;
    nvmtl_vk_image_upload_barrier(img);
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    VkImageSubresourceRange range = { nvmtl_barrier_aspect(img), 0, 1, 0, 1 };
    VkBufferImageCopy bic = { off, (uint32_t)(row_bytes / bpp), 0, { nvmtl_copy_aspect(img), 0, 0, 1 }, { 0, 0, 0 }, { img->w, img->h, 1 } };
    if (to_image) {
        VkImageMemoryBarrier toDst = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
            VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
        pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toDst);
        pvkCmdCopyBufferToImage(c.cb, (VkBuffer)hb->buf, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &bic);
        VkImageMemoryBarrier toRead = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
            VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
        pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &toRead);
        img->layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    } else {
        VkImageMemoryBarrier toSrc = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT,
            VK_ACCESS_TRANSFER_READ_BIT, (VkImageLayout)img->layout, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, range };
        pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toSrc);
        img->layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        pvkCmdCopyImageToBuffer(c.cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, (VkBuffer)hb->buf, 1, &bic);
        VkBufferMemoryBarrier toHost = { VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT,
            VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkBuffer)hb->buf, 0, VK_WHOLE_SIZE };
        pvkCmdPipelineBarrier(c.cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 0, NULL, 1, &toHost, 0, NULL);
    }
    return nvmtl_vk_submit_wait_at(&c, to_image ? "surface upload (host)" : "surface readback (host)");
}
// </wtl>

static int nvmtl_copy_has_image(const char *what, const nvk_image *img)
{
    if (img && img->img) return 1;
    static _Atomic unsigned said;   // the first few name the texture; a per-frame copy must not flood the log
    if (atomic_fetch_add(&said, 1) >= 16) return 0;
    if (!img) { nvlog("%s: no texture - not copied", what); return 0; }
    nvlog("%s: texture %ux%u fmt %u type %u layers %u mips %u usage 0x%x placed %d sysmem %u has no VkImage - not copied",
          what, img->w, img->h, img->fmt, img->mtl_type, img->layers, img->mips, img->usage, img->placed, img->sysmem);
    return 0;
}

static void img_to(nvk_cmdbuf *c, nvk_image *img, VkImageLayout to,
                   VkAccessFlags srcA, VkAccessFlags dstA, VkPipelineStageFlags srcS, VkPipelineStageFlags dstS)
{
    if (nvmtl_ms_depth(img) || nvmtl_local_storage(img)) {
        nvmtl_ms_use *u = nvmtl_ms_local(c, img);
        if (!u || u->last == to) return;
        if (!u->last) u->first = to;
        else {   // the positions of the pass that drew it, not those of a pass since then
            const nvmtl_sample_pattern now = c->sample_pattern;
            if (u->pattern.count) c->sample_pattern = u->pattern;
            nvmtl_image_barrier(c, img, u->last, to, srcA, dstA, srcS, dstS);
            c->sample_pattern = now;
        }
        u->last = to;
        return;
    }
    if ((VkImageLayout)img->layout == to) return;
    nvmtl_image_barrier(c, img, img->layout, to, srcA, dstA, srcS, dstS);
    img->layout = to;
}
static void nvmtl_image_barrier(nvk_cmdbuf *c, nvk_image *img, VkImageLayout from, VkImageLayout to,
                                VkAccessFlags srcA, VkAccessFlags dstA, VkPipelineStageFlags srcS, VkPipelineStageFlags dstS)
{
    VkImageSubresourceRange r = { nvmtl_barrier_aspect(img), 0, img->mips ? img->mips : 1, 0, img->mtl_type == 7 ? 1 : (img->layers ? img->layers : 1) };
    VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, srcA, dstA,
        from, to, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, r };
    nvmtl_sample_pattern pattern = c->sample_pattern;
    VkSampleLocationEXT positions[8]; VkSampleLocationsInfoEXT locations;
    if (g_sample_locations && img->samples > 1 && (r.aspectMask & VK_IMAGE_ASPECT_DEPTH_BIT)) {
        if (pattern.count != img->samples) nvmtl_sample_default(img->samples, &pattern);
        locations = nvmtl_sample_info(&pattern, positions);

        b.pNext = &locations;
    }
    pvkCmdPipelineBarrier(c->cb, srcS, dstS, 0, 0, NULL, 0, NULL, 1, &b);
}
/* Zeros in the levels of `mask` of a colour target, between two encoders. The layout stays what it was. */
void nvmtl_vk_cmd_zero_levels(nvk_cmdbuf *c, nvk_image *img, uint32_t mask)
{
    if (!c || !c->cb || !img || !img->img || !mask) return;
    uint32_t *layout = nvmtl_color_layout(c, img);
    if (!layout) return;
    const VkImageLayout was = *layout ?: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
    VkImageSubresourceRange r[32]; uint32_t n = 0;
    for (uint32_t l = 0; l < 32; l++)
        if (mask >> l & 1) r[n++] = (VkImageSubresourceRange){ VK_IMAGE_ASPECT_COLOR_BIT, l, 1, 0, 1 };
    const VkClearColorValue zero = {0};
    pvkCmdClearColorImage(c->cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &zero, n, r);
    img_to(c, img, was, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
           VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
}

/* The first command for an image whose memory another one had: zeros in every level, slice and sample. Its compression data
 * is the other one's too, and Mesa takes that as it is for an image in UNDEFINED, so zeros in the memory alone are not
 * enough where the image can be compressed. c: NULL in the prologue of a submission. The layout after it is
 * nvmtl_vk_image_zero_layout: no clear takes a block-compressed format, the GPU cannot compress it, and a fill does. */
uint32_t nvmtl_vk_image_zero_layout(const nvk_image *i) { return i->bw > 1 ? VK_IMAGE_LAYOUT_UNDEFINED : VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL; }
int nvmtl_vk_zero_image(nvk_cmdbuf *c, nvk_image *i)
{
    nvmtl_prologue *p = c ? NULL : g_pre_cur;
    if (!c && !(p && p->begun)) return -1;
    if (i->bw > 1) {
        nvk_buffer b; size_t at;
        if (nvmtl_vk_image_range(i, &b, &at)) return -1;
        return c ? nvmtl_vk_cmd_fill_buffer(c, &b, at, i->alloc, 0) : nvmtl_vk_pre_fill(&b, at, i->alloc, 0);
    }
    const VkCommandBuffer cb = c ? c->cb : p->cb.cb;
    const VkImageSubresourceRange r = { nvmtl_barrier_aspect(i), 0, i->mips ? i->mips : 1, 0, i->mtl_type == 7 ? 1 : (i->layers ? i->layers : 1) };
    const VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)i->img, r };
    pvkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &b);
    if (r.aspectMask & VK_IMAGE_ASPECT_COLOR_BIT) {
        const VkClearColorValue zero = {0};
        pvkCmdClearColorImage(cb, (VkImage)i->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &zero, 1, &r);
    } else {
        const VkClearDepthStencilValue zero = {0};
        pvkCmdClearDepthStencilImage(cb, (VkImage)i->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &zero, 1, &r);
        if (i->samples > 1) {   // no shader reads the coarse depth of several samples, so the zeros must be in the samples themselves: only leaving the layout writes them there
            VkImageMemoryBarrier out = b;
            for (int k = 0; k < 2; k++) {
                out.oldLayout = k ? VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL : VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
                out.newLayout = k ? VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL : VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
                out.srcAccessMask = out.dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
                pvkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, NULL, 0, NULL, 1, &out);
            }
        }
    }
    if (p) { p->n++; p->fills++; p->bytes += i->alloc; }
    return 0;
}

static void nvmtl_private_depth_layout(nvk_cmdbuf *c, nvk_image *img, VkImageLayout to)
{
    // A resumed pass and the final resolve must load the stored samples.
    img_to(c, img, to, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
           VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
}
int nvmtl_vk_cmd_prepare_sampled_image(nvk_cmdbuf *c, nvk_image *img, int storage)
{
    if (!c || !img || c->in_rp) return -1;
    const VkImageLayout to = storage ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    if (g_sample_locations && img->samples > 1 && (nvmtl_barrier_aspect(img) & VK_IMAGE_ASPECT_DEPTH_BIT))
        nvmtl_private_depth_layout(c, img, to);
    else img_to(c, img, to, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
                VK_ACCESS_SHADER_READ_BIT | (storage ? VK_ACCESS_SHADER_WRITE_BIT : 0),
                VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | (storage ? (nvmtl_vk_heap_extended() ? VK_PIPELINE_STAGE_ALL_GRAPHICS_BIT : 0)
                                                               : VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT));
    return 0;
}

// Asynchronous texture upload (NVMTL_ASYNC_TEX_UPLOAD, default OFF). replaceRegion otherwise submits a copy
// and drains the GPU before returning, so a GL app that uploads many textures per frame stalls once per
// upload. With the flag on, a region upload gets its OWN staging buffer and command buffer, is submitted
// without waiting, and its handle is kept on the image (nvk_image.up_token). The handle is finished (fence
// waited, staging freed) before anything overwrites, reads back or frees that image's memory -- see
// plugin/nvmtl_tex_upload.h for the invariants (unit-tested in tools/test_tex_upload.c). An earlier attempt
// (community PR #96) deferred the wait without this lifetime guard and corrupted IOSurface textures that are
// uploaded then destroyed; the guard below is what makes it safe, and it is a no-op on the synchronous path
// because up_token is only ever set here.
static int nvmtl_async_tex_upload(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_ASYNC_TEX_UPLOAD");
        on = e ? (e[0] == '1') : (nvmtl_vk_vendor() == 0x8086);
        nvlog("vk: async texture upload %s (NVMTL_ASYNC_TEX_UPLOAD)", on ? "ON" : "OFF (default)");
    }
    return on;
}
typedef struct nvmtl_asyncup {
    nvmtl_inflight infl;
    nvk_buffer stage;
    nvk_cmdbuf cb;
    struct nvmtl_asyncup *prev;
    uint32_t depth;
} nvmtl_asyncup;
static pthread_mutex_t g_asyncup_mutex = PTHREAD_MUTEX_INITIALIZER;
// Non-blocking fence status probe (returns 1 if signaled or error/device-lost, 0 if still pending).
int nvmtl_vk_submit_poll_signaled(const nvmtl_inflight *f)
{
    if (!f || !f->fence || atomic_load_explicit(&g_state, memory_order_acquire) != 1 || atomic_load(nvmtl_inflight_seen(f))) return 1;
    const VkResult r = pvkWaitForFences(g_dev, 1, &f->fence, VK_TRUE, 0);
    if (r == VK_SUCCESS) atomic_store(nvmtl_inflight_seen(f), 1);
    return r != VK_TIMEOUT ? 1 : 0;
}
int nvmtl_vk_submit_seen(const nvmtl_inflight *f) { return atomic_load(nvmtl_inflight_seen(f)) != 0; }
// Wait up to timeout_ns for ANY fence in fs[0..count-1] to signal (eliminates cross-queue HoL blocking, r73).
// Returns 1 if any fence signaled, 0 on timeout, -1 on error/device-lost. With a single fence the answer is kept for poll and finish.
int nvmtl_vk_submit_wait_any(const nvmtl_inflight *const *fs, uint32_t count, uint64_t timeout_ns)
{
    if (!fs || !count) return 1;
    if (atomic_load_explicit(&g_state, memory_order_acquire) != 1) return -1;
    VkFence fences[64];
    uint32_t n = 0u;
    for (uint32_t i = 0u; i < count && n < 64u; i++) {
        if (!fs[i] || !fs[i]->fence || atomic_load(nvmtl_inflight_seen(fs[i]))) return 1;
        const VkFence cand = fs[i]->fence;
        int dup = 0;
        for (uint32_t j = 0u; j < n; j++) {
            if (fences[j] == cand) { dup = 1; break; }
        }
        if (!dup) fences[n++] = cand;
    }
    if (!n) return 1;
    const VkResult wr = pvkWaitForFences(g_dev, n, fences, VK_FALSE, timeout_ns);
    if (wr == VK_SUCCESS && n == 1u) atomic_store(nvmtl_inflight_seen(fs[0]), 1);
    if (wr == VK_SUCCESS) return 1;
    if (wr == VK_TIMEOUT) return 0;
    return -1;
}
// Atomically read and clear an image's pending async-upload chain (the consume/finish-first decision).
static uint64_t nvmtl_asyncup_take(nvk_image *img)
{
    if (!img) return 0;
    pthread_mutex_lock(&g_asyncup_mutex);
    nvmtl_up_state s = { img->up_token };
    const uint64_t token = nvmtl_up_before_consume(&s);
    img->up_token = 0;
    pthread_mutex_unlock(&g_asyncup_mutex);
    return token;
}
// Push a newly submitted async upload onto img's chain without blocking on prior uploads (r54).
// Reaps already-signaled older uploads non-blockingly, and only detaches an excess tail beyond
// NVMTL_ASYNCUP_CHAIN_MAX (returned to caller to finish outside the lock).
static nvmtl_asyncup *nvmtl_asyncup_push(nvk_image *img, nvmtl_asyncup *au)
{
    nvmtl_asyncup *reap = NULL;
    pthread_mutex_lock(&g_asyncup_mutex);
    nvmtl_asyncup *prev = (nvmtl_asyncup *)(uintptr_t)img->up_token;
    au->prev = prev;
    au->depth = prev ? (prev->depth + 1u) : 1u;
    nvmtl_up_state s = { 0 };
    nvmtl_up_set(&s, (uint64_t)(uintptr_t)au);
    img->up_token = s.infl;
    // Trim any already-completed suffix (g_queue is FIFO, so if node k is signaled, all older nodes are too)
    // or enforce NVMTL_ASYNCUP_CHAIN_MAX cap so per-texture staging stays bounded.
    nvmtl_asyncup *cur = au;
    uint32_t kept = 1u;
    while (cur->prev) {
        if (nvmtl_asyncup_chain_need_drain(kept) || nvmtl_vk_submit_poll_signaled(&cur->prev->infl)) {
            reap = cur->prev;
            cur->prev = NULL;
            break;
        }
        cur = cur->prev;
        kept++;
    }
    au->depth = kept;
    pthread_mutex_unlock(&g_asyncup_mutex);
    return reap;
}
// Finish (fence-wait) and free an async-upload chain taken from an image. Called OUTSIDE the lock so one
// image's wait never blocks uploads to another. Because g_queue is strictly FIFO, waiting on the newest
// head first guarantees all older nodes in the chain are already signaled (1 wait instead of N).
/* Recycled host-visible staging buffer pool for async replaceRegion: uploads (r56):
 * Eliminates per-glyph/tile vkCreateBuffer + vkAllocateMemory + vkMapMemory + munmap churn on CA::CG::Queue. */
#define NVMTL_ASYNC_STAGE_POOL_CAP 16u
#define NVMTL_ASYNC_STAGE_POOL_MAX_BYTES (32u << 20)   // a new 16 MB buffer costs 30 ms of mapping and page faults
#define NVMTL_ASYNC_STAGE_POOL_TOTAL (48u << 20)
static os_unfair_lock g_async_stage_lock = OS_UNFAIR_LOCK_INIT;
static nvk_buffer g_async_stage_pool[NVMTL_ASYNC_STAGE_POOL_CAP];
static uint32_t g_async_stage_count;
static size_t g_async_stage_bytes;
static _Atomic uint64_t g_async_stage_hits, g_async_stage_misses;

static int nvmtl_asyncup_stage_acquire(size_t bytes, nvk_buffer *out)
{
    if (!out || !bytes) return -1;
    if (bytes <= NVMTL_ASYNC_STAGE_POOL_MAX_BYTES) {
        size_t allocSz = 4096u;
        while (allocSz < bytes) allocSz <<= 1;
        if (bytes > (4u << 20)) allocSz = (bytes + 0xfffff) & ~(size_t)0xfffff;
        os_unfair_lock_lock(&g_async_stage_lock);
        int best = -1;
        for (uint32_t i = 0; i < g_async_stage_count; i++) {
            const size_t sz = g_async_stage_pool[i].size;
            if (sz >= bytes && sz <= allocSz * 2u) {
                if (best < 0 || sz < g_async_stage_pool[best].size) best = (int)i;
            }
        }
        if (best >= 0) {
            *out = g_async_stage_pool[best];
            g_async_stage_count--;
            if ((uint32_t)best < g_async_stage_count)
                memmove(&g_async_stage_pool[best], &g_async_stage_pool[best + 1],
                        (g_async_stage_count - (uint32_t)best) * sizeof(g_async_stage_pool[0]));
            g_async_stage_bytes -= out->size;
            os_unfair_lock_unlock(&g_async_stage_lock);
            atomic_fetch_add_explicit(&g_async_stage_hits, 1u, memory_order_relaxed);
            return 0;
        }
        os_unfair_lock_unlock(&g_async_stage_lock);
        atomic_fetch_add_explicit(&g_async_stage_misses, 1u, memory_order_relaxed);
        return nvmtl_vk_buffer_create(allocSz, 1, out);
    }
    atomic_fetch_add_explicit(&g_async_stage_misses, 1u, memory_order_relaxed);
    return nvmtl_vk_buffer_create(bytes, 1, out);
}

static void nvmtl_asyncup_stage_release(nvk_buffer *buf)
{
    if (!buf || !buf->buf) return;
    if (buf->size > 0 && buf->size <= NVMTL_ASYNC_STAGE_POOL_MAX_BYTES && buf->map && !buf->imported) {
        nvk_buffer ev[NVMTL_ASYNC_STAGE_POOL_CAP];
        uint32_t nev = 0;
        os_unfair_lock_lock(&g_async_stage_lock);
        uint32_t drop = 0;
        while (drop < g_async_stage_count &&
               (g_async_stage_count - drop >= NVMTL_ASYNC_STAGE_POOL_CAP ||
                g_async_stage_bytes + buf->size > NVMTL_ASYNC_STAGE_POOL_TOTAL)) {
            ev[nev++] = g_async_stage_pool[drop];
            g_async_stage_bytes -= g_async_stage_pool[drop].size;
            drop++;
        }
        if (drop) {
            g_async_stage_count -= drop;
            if (g_async_stage_count)
                memmove(g_async_stage_pool, g_async_stage_pool + drop,
                        g_async_stage_count * sizeof(g_async_stage_pool[0]));
        }
        g_async_stage_pool[g_async_stage_count++] = *buf;
        g_async_stage_bytes += buf->size;
        memset(buf, 0, sizeof *buf);
        os_unfair_lock_unlock(&g_async_stage_lock);
        for (uint32_t i = 0; i < nev; i++) nvmtl_vk_buffer_destroy(&ev[i]);
        return;
    }
    nvmtl_vk_buffer_destroy(buf);
}

void nvmtl_vk_async_stage_pool_stats(uint64_t *hits, uint64_t *misses, uint32_t *pooled)
{
    if (hits) *hits = atomic_load_explicit(&g_async_stage_hits, memory_order_relaxed);
    if (misses) *misses = atomic_load_explicit(&g_async_stage_misses, memory_order_relaxed);
    if (pooled) {
        os_unfair_lock_lock(&g_async_stage_lock);
        *pooled = g_async_stage_count;
        os_unfair_lock_unlock(&g_async_stage_lock);
    }
}

void nvmtl_vk_async_stage_pool_drain(void)
{
    nvk_buffer ev[NVMTL_ASYNC_STAGE_POOL_CAP];
    uint32_t n = 0;
    os_unfair_lock_lock(&g_async_stage_lock);
    if (g_async_stage_count) {
        n = g_async_stage_count;
        memcpy(ev, g_async_stage_pool, n * sizeof(ev[0]));
        g_async_stage_count = 0;
        g_async_stage_bytes = 0;
    }
    os_unfair_lock_unlock(&g_async_stage_lock);
    for (uint32_t i = 0; i < n; i++) {
        nvmtl_vk_buffer_destroy(&ev[i]);
    }
}

static void nvmtl_asyncup_finish_chain(nvmtl_asyncup *head)
{
    while (head) {
        nvmtl_asyncup *prev = head->prev;
        head->prev = NULL;
        nvmtl_vk_submit_finish(&head->infl);
        nvmtl_asyncup_stage_release(&head->stage);
        free(head);
        head = prev;
    }
}
static void nvmtl_asyncup_finish(uint64_t token)
{
    if (!token) return;
    nvmtl_asyncup_finish_chain((nvmtl_asyncup *)(uintptr_t)token);
}
// Public guard for the consumers (readback, surface-out, migration, destroy): finish a pending upload first.
void nvmtl_vk_image_upload_barrier(nvk_image *img) { nvmtl_asyncup_finish(nvmtl_asyncup_take(img)); }

static inline uint32_t nvmtl_lvl(uint32_t d, uint32_t l) { d >>= l; return d ? d : 1; }
/* Whether a region lies in the level. Metal takes whole blocks at the edge of a compressed mip: level 2 of 60x32 is 15x8 pixels
 * and may be copied as 16x8. Vulkan counts pixels up to the edge, so the size is cut to that; the block is copied whole. */
static int nvmtl_region_fit(const nvk_image *i, uint32_t level, uint32_t x, uint32_t y, uint32_t *w, uint32_t *h)
{
    const uint32_t bw = i->bw ? i->bw : 1, bh = i->bh ? i->bh : 1, lw = nvmtl_lvl(i->w, level), lh = nvmtl_lvl(i->h, level);
    if (!*w || !*h || x >= lw || y >= lh || *w > nvmtl_blocks(lw, bw) * bw - x || *h > nvmtl_blocks(lh, bh) * bh - y) return 0;
    if (bw > 1) {
        if (x % bw || y % bh) { nvlog("copy: origin (%u,%u) is not block-aligned", x, y); return 0; }
        *w = nvmtl_blocks(*w, bw) * bw;
        *h = nvmtl_blocks(*h, bh) * bh;
    }
    if (*w > lw - x) *w = lw - x;
    if (*h > lh - y) *h = lh - y;
    return 1;
}
int nvmtl_vk_image_write_region_level(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes,
                                      uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level)
{ return nvmtl_vk_image_write_region_level_layer(q, img, src, row_bytes, x, y, w, h, level, 0); }
int nvmtl_vk_image_write_region_level_layer(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes,
                                      uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level, uint32_t layer)
{
    if (nvmtl_copy_into_multisample("image_write_region", img)) return -1;
    if (layer >= (img->layers ? img->layers : 1)) { nvlog("image_write_region: layer %u — this image has %u", layer, img->layers ? img->layers : 1); return -1; }
    if (!nvmtl_region_fit(img, level, x, y, &w, &h)) { nvlog("image_write_region: %ux%u at (%u,%u) is outside level %u of %ux%u", w, h, x, y, level, img->w, img->h); return -1; }
    const size_t bpp = img->bpp ? img->bpp : 4;
    const uint32_t cols = nvmtl_blocks(w, img->bw), rows = nvmtl_blocks(h, img->bh);
    if (row_bytes < (size_t)cols * bpp) { nvlog("image_write_region: bytesPerRow %zu < %u blocks * %zu B", row_bytes, cols, bpp); return -1; }
    const size_t bytes = (size_t)cols * rows * bpp;
    // Decide sync vs async. Async gives each upload its own staging buffer + command buffer and chains
    // onto img->up_token without stalling CA::CG::Queue on prior glyph/tile uploads (r54).
    nvmtl_up_state upst = { 0 };
    uint64_t finish_first = 0;
    const nvmtl_up_submit mode = nvmtl_up_before_upload(&upst, nvmtl_async_tex_upload() || g_up_force_async, &finish_first);   // <wtl>
    (void)finish_first;
    nvmtl_asyncup *au = NULL;
    nvk_buffer *stageb, stage_sync;
    nvk_cmdbuf local_cb, *c;
    if (mode == NVMTL_UP_SUBMIT_ASYNC) {
        au = (nvmtl_asyncup *)calloc(1, sizeof *au);
        if (!au || nvmtl_asyncup_stage_acquire(bytes, &au->stage)) { free(au); au = NULL; }   // fall back to sync
    }
    if (au) { stageb = &au->stage; c = &au->cb; }
    else {
        // Sync fallback: drain any prior pending async uploads to THIS image before synchronous upload.
        const uint64_t prior = nvmtl_asyncup_take(img);
        if (prior) nvmtl_asyncup_finish(prior);
        if (nvmtl_vk_stage(q, bytes, &stage_sync)) return -1;
        stageb = &stage_sync; c = &local_cb;
    }
    uint8_t *dst = (uint8_t *)stageb->map;
    if (row_bytes == (size_t)cols * bpp) memcpy(dst, src, bytes);
    else for (uint32_t r = 0; r < rows; r++) memcpy(dst + (size_t)r * cols * bpp, (const uint8_t *)src + (size_t)r * row_bytes, (size_t)cols * bpp);
    if (nvmtl_vk_cmd_begin(q, c)) { if (au) { nvmtl_asyncup_stage_release(&au->stage); free(au); } return -1; }
    img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
           VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
           VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
    VkBufferImageCopy bic = { 0, 0, 0, { nvmtl_copy_aspect(img), level, img->mtl_type == 7 ? 0u : layer, 1 }, { (int32_t)x, (int32_t)y, img->mtl_type == 7 ? (int32_t)layer : 0 }, { w, h, 1 } };
    pvkCmdCopyBufferToImage(c->cb, (VkBuffer)stageb->buf, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &bic);
    img_to(c, img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
           VK_PIPELINE_STAGE_TRANSFER_BIT,
           VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
    if (au) {
        // Submit without waiting; queue FIFO order + the TRANSFER/SHADER_READ barriers above order
        // back-to-back async uploads and subsequent draws without stalling CA::CG::Queue (r54).
        g_up_img = img; const int failed = nvmtl_vk_submit_begin_at(c, &au->infl, "tex upload async"); g_up_img = NULL;
        if (failed) { nvmtl_asyncup_stage_release(&au->stage); free(au); return -1; }
        nvmtl_asyncup *reap = nvmtl_asyncup_push(img, au);
        if (reap) nvmtl_asyncup_finish_chain(reap);
        return 0;
    }
    return nvmtl_vk_submit_wait(c);
}

int nvmtl_vk_image_read_region_level(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes,
                                     uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level)
{ return nvmtl_vk_image_read_region_level_layer(q, img, dst, row_bytes, x, y, w, h, level, 0); }
int nvmtl_vk_image_read_region_level_layer(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes,
                                     uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level, uint32_t layer)
{
    nvmtl_vk_image_upload_barrier(img);   // a readback must observe a pending async upload: finish it first
    if (layer >= (img->layers ? img->layers : 1)) { nvlog("image_read_region: layer %u — this image has %u", layer, img->layers ? img->layers : 1); return -1; }
    if (!nvmtl_region_fit(img, level, x, y, &w, &h)) { nvlog("image_read_region: %ux%u at (%u,%u) is outside level %u of %ux%u", w, h, x, y, level, img->w, img->h); return -1; }
    const size_t bpp = img->bpp ? img->bpp : 4;
    const uint32_t cols = nvmtl_blocks(w, img->bw), rows = nvmtl_blocks(h, img->bh);
    if (row_bytes < (size_t)cols * bpp) { nvlog("image_read_region: bytesPerRow %zu < %u blocks * %zu B", row_bytes, cols, bpp); return -1; }
    nvk_buffer stage;
    if (nvmtl_vk_stage(q, (size_t)cols * rows * bpp, &stage)) return -1;
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    img_to(&c, img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
           VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT, VK_ACCESS_TRANSFER_READ_BIT,
           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
    VkBufferImageCopy bic = { 0, 0, 0, { nvmtl_copy_aspect(img), level, img->mtl_type == 7 ? 0u : layer, 1 }, { (int32_t)x, (int32_t)y, img->mtl_type == 7 ? (int32_t)layer : 0 }, { w, h, 1 } };
    pvkCmdCopyImageToBuffer(c.cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, (VkBuffer)stage.buf, 1, &bic);
    if (nvmtl_vk_submit_wait(&c)) return -1;
    const uint8_t *src = (const uint8_t *)stage.map;
    for (uint32_t r = 0; r < rows; r++) memcpy((uint8_t *)dst + (size_t)r * row_bytes, src + (size_t)r * cols * bpp, (size_t)cols * bpp);
    return 0;
}

int nvmtl_vk_copy_image(nvk_queue *q, nvk_image *src, uint32_t sx, uint32_t sy,
                        nvk_image *dst, uint32_t dx, uint32_t dy, uint32_t w, uint32_t h)
{
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    if (nvmtl_vk_cmd_copy_image(&c, src, sx, sy, dst, dx, dy, w, h)) { nvmtl_vk_cmd_abandon(&c); return -1; }
    return nvmtl_vk_submit_wait(&c);
}

int nvmtl_vk_copy_buffer_to_image(nvk_queue *q, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                  nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h)
{
    return nvmtl_vk_copy_buffer_to_image_layer(q, b, off, row_bytes, img, x, y, w, h, 0);
}
int nvmtl_vk_copy_buffer_to_image_layer(nvk_queue *q, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                  nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t layer)
{
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    if (nvmtl_vk_cmd_copy_buffer_to_image_layer(&c, b, off, row_bytes, img, x, y, w, h, layer)) { nvmtl_vk_cmd_abandon(&c); return -1; }
    return nvmtl_vk_submit_wait(&c);
}

int nvmtl_vk_copy_image_to_buffer(nvk_queue *q, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                  nvk_buffer *b, size_t off, uint32_t row_bytes)
{
    return nvmtl_vk_copy_image_to_buffer_layer(q, img, x, y, w, h, b, off, row_bytes, 0);
}
int nvmtl_vk_copy_image_to_buffer_layer(nvk_queue *q, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                  nvk_buffer *b, size_t off, uint32_t row_bytes, uint32_t layer)
{
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    if (nvmtl_vk_cmd_copy_image_to_buffer_layer(&c, img, x, y, w, h, b, off, row_bytes, layer)) { nvmtl_vk_cmd_abandon(&c); return -1; }
    return nvmtl_vk_submit_wait(&c);
}

void nvmtl_vk_cmd_draw_indirect(nvk_cmdbuf *c, nvk_buffer *b, size_t off)
{
    if (c->nobind) return;
    nvmtl_self_tex_barrier(c);
    if (c->fetch_draw) nvmtl_fetch_barrier(c);
    NVMTL_DRAW(c, pvkCmdDrawIndirect(c->cb, (VkBuffer)b->buf, off, 1, 0));
}
int nvmtl_vk_cmd_draw_patches(nvk_cmdbuf *c, const nvk_pipeline *p, uint64_t fac, uint32_t istride, float scale, uint64_t cpx, uint64_t pix,
                              uint32_t start, uint32_t count, uint32_t instances, uint32_t baseInstance, nvk_buffer *ind, size_t indoff)
{
    if (c->nobind) return 0;
    if (!p || !p->tess || !fac) return -1;
    struct { uint64_t fac, cpx, pix; uint32_t istride; float scale; uint64_t vb[NVMTL_TESS_NVB]; } pc;
    _Static_assert(sizeof pc == NVMTL_TESS_PC_BYTES, "the TESC's push-constant block is 96 bytes, offsets 0/8/16/24/28/32");
    memset(&pc, 0, sizeof pc); pc.fac = fac; pc.cpx = cpx; pc.pix = pix; pc.istride = istride; pc.scale = scale;
    nvmtl_bindtable *t = (nvmtl_bindtable *)c->table;
    for (uint32_t k = 0; k < p->tess_nvb && k < NVMTL_TESS_NVB; k++) {
        uint32_t i = p->tess_vb[k]; nvmtl_slot *sl = t && i < NVMTL_NVIN ? &t->s[0][i] : NULL;
        if (!sl || sl->kind != NVMTL_SLOT_BUF || !sl->h || !sl->address) { static int said; if (said++ < 8) nvlog("tess draw: the pipeline pulls "
            "control points from vertex buffer index %u and nothing is bound there — NOT drawn", i); return -1; }
        pc.vb[k] = sl->address + sl->off;
        if (pc.vb[k] & 3) { static int said2; if (said2++ < 8) nvlog("tess draw: vertex buffer index %u is bound at an offset that is not "
            "4-byte aligned — NOT drawn (the TESC loads whole words)", i); return -1; }
    }
    pvkCmdPushConstants(c->cb, (VkPipelineLayout)p->layout, VK_SHADER_STAGE_TESSELLATION_CONTROL_BIT, 0, sizeof pc, &pc);
    pvkCmdSetPrimitiveTopology(c->cb, VK_PRIMITIVE_TOPOLOGY_PATCH_LIST);
    pvkCmdSetPrimitiveRestartEnable(c->cb, VK_FALSE);
    c->topo_set = 0;
    nvmtl_dirty_note(c);   // <barrierregion>
    nvmtl_self_tex_barrier(c);
    if (c->fetch_draw) nvmtl_fetch_barrier(c);
    if (ind) pvkCmdDrawIndirect(c->cb, (VkBuffer)ind->buf, indoff, 1, 0);
    else pvkCmdDraw(c->cb, count, instances, start, baseInstance);
    { static int told; if (!told++) nvlog("tess: first patch draw in this process (%s)", ind ? "indirect" : "direct"); }
    return 0;
}
void nvmtl_vk_cmd_draw_indexed_indirect(nvk_cmdbuf *c, nvk_buffer *idx, size_t idxOff, int is32, nvk_buffer *b, size_t off)
{
    if (!nvmtl_index_range_ok(idx, idxOff)) return;
    nvmtl_cmd_bind_ibo(c, (VkBuffer)idx->buf, idxOff, is32);
    if (c->nobind) return;
    nvmtl_self_tex_barrier(c);
    if (c->fetch_draw) nvmtl_fetch_barrier(c);
    NVMTL_DRAW(c, pvkCmdDrawIndexedIndirect(c->cb, (VkBuffer)b->buf, off, 1, 0));
}
void nvmtl_vk_cmd_barrier(nvk_cmdbuf *c)
{
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                          0, 1, &mb, 0, NULL, 0, NULL);
}
void nvmtl_vk_cmd_barrier_c2c(nvk_cmdbuf *c)
{
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                          0, 1, &mb, 0, NULL, 0, NULL);
}
void nvmtl_vk_cmd_barrier_c2c_indirect(nvk_cmdbuf *c)
{
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_SHADER_WRITE_BIT,
        VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                          VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT,
                          0, 1, &mb, 0, NULL, 0, NULL);
}

int nvmtl_vk_rt_available(void) { return nvmtl_vk_init() ? 0 : g_rt; }

static uint32_t nvmtl_fill_geometries(const nvmtl_geom *g, uint32_t n, uint64_t instances_addr, uint32_t instance_count, int instance,
                                      VkAccelerationStructureGeometryKHR *out, uint32_t *counts)
{
    if (instance) {
        out[0] = (VkAccelerationStructureGeometryKHR){ VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR, NULL, VK_GEOMETRY_TYPE_INSTANCES_KHR };
        out[0].geometry.instances = (VkAccelerationStructureGeometryInstancesDataKHR){
            VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_INSTANCES_DATA_KHR, NULL, VK_FALSE, { .deviceAddress = instances_addr } };
        counts[0] = instance_count;
        return 1;
    }
    for (uint32_t i = 0; i < n; i++) {
        out[i] = (VkAccelerationStructureGeometryKHR){ VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR, NULL,
                                                        g[i].is_boxes ? VK_GEOMETRY_TYPE_AABBS_KHR : VK_GEOMETRY_TYPE_TRIANGLES_KHR };
        if (g[i].is_boxes)
            out[i].geometry.aabbs = (VkAccelerationStructureGeometryAabbsDataKHR){
                VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_AABBS_DATA_KHR, NULL, { .deviceAddress = g[i].boxes }, g[i].box_stride };
        else
            out[i].geometry.triangles = (VkAccelerationStructureGeometryTrianglesDataKHR){
                VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_TRIANGLES_DATA_KHR, NULL, (VkFormat)g[i].vertex_format,
                { .deviceAddress = g[i].vertices }, g[i].stride, g[i].max_vertex, (VkIndexType)g[i].index_type,
                { .deviceAddress = g[i].indices }, { .deviceAddress = 0 } };
        out[i].flags = g[i].opaque ? VK_GEOMETRY_OPAQUE_BIT_KHR : 0;
        counts[i] = g[i].count;
    }
    return n;
}

int nvmtl_vk_accel_sizes(const nvmtl_geom *g, uint32_t n, int instance, uint32_t instance_count, size_t *as_size, size_t *scratch_size)
{
    if (nvmtl_vk_init() || !g_rt) return -1;
    if (n > NVMTL_MAX_GEOMS) { nvlog("vk: %u geometries in one acceleration structure — more than %d carried", n, NVMTL_MAX_GEOMS); return -1; }
    VkAccelerationStructureGeometryKHR geoms[NVMTL_MAX_GEOMS]; uint32_t counts[NVMTL_MAX_GEOMS];
    uint32_t ng = nvmtl_fill_geometries(g, n, 0, instance_count, instance, geoms, counts);
    VkAccelerationStructureBuildGeometryInfoKHR bi = { VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR, NULL,
        instance ? VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR : VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR,
        VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR, VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR,
        VK_NULL_HANDLE, VK_NULL_HANDLE, ng, geoms, NULL, { .deviceAddress = 0 } };
    VkAccelerationStructureBuildSizesInfoKHR sz = { VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR };
    pvkGetAccelerationStructureBuildSizesKHR(g_dev, VK_ACCELERATION_STRUCTURE_BUILD_TYPE_DEVICE_KHR, &bi, counts, &sz);
    *as_size = sz.accelerationStructureSize; *scratch_size = sz.buildScratchSize;
    return 0;
}

int nvmtl_vk_accel_create(nvk_buffer *backing, size_t size, int instance, nvk_accel *out)
{
    if (nvmtl_vk_init() || !g_rt) return -1;
    memset(out, 0, sizeof *out);
    VkAccelerationStructureCreateInfoKHR ci = { VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR, NULL, 0, (VkBuffer)backing->buf, 0, size,
        instance ? VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR : VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR, 0 };
    VkAccelerationStructureKHR as;
    VKCK(pvkCreateAccelerationStructureKHR(g_dev, &ci, NULL, &as), "vkCreateAccelerationStructureKHR");
    VkAccelerationStructureDeviceAddressInfoKHR ai = { VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR, NULL, as };
    out->as = as; out->addr = pvkGetAccelerationStructureDeviceAddressKHR(g_dev, &ai); out->size = size; out->instance = instance;
    return 0;
}

void nvmtl_vk_accel_destroy(nvk_accel *a)
{
    if (a->as && pvkDestroyAccelerationStructureKHR) pvkDestroyAccelerationStructureKHR(g_dev, (VkAccelerationStructureKHR)a->as, NULL);
    a->as = NULL;
}

int nvmtl_vk_cmd_build_accel(nvk_cmdbuf *c, nvk_accel *dst, const nvmtl_geom *g, uint32_t n, uint64_t instances_addr, uint32_t instance_count, uint64_t scratch_addr)
{
    if (!g_rt || !dst->as) return -1;
    if (n > NVMTL_MAX_GEOMS) return -1;
    VkAccelerationStructureGeometryKHR geoms[NVMTL_MAX_GEOMS]; uint32_t counts[NVMTL_MAX_GEOMS];
    VkAccelerationStructureBuildRangeInfoKHR ranges[NVMTL_MAX_GEOMS];
    uint32_t ng = nvmtl_fill_geometries(g, n, instances_addr, instance_count, dst->instance, geoms, counts);
    for (uint32_t i = 0; i < ng; i++) ranges[i] = (VkAccelerationStructureBuildRangeInfoKHR){ counts[i], 0, 0, 0 };
    VkAccelerationStructureBuildGeometryInfoKHR bi = { VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR, NULL,
        dst->instance ? VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR : VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR,
        VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR, VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR,
        VK_NULL_HANDLE, (VkAccelerationStructureKHR)dst->as, ng, geoms, NULL, { .deviceAddress = scratch_addr } };
    const VkAccelerationStructureBuildRangeInfoKHR *rp = ranges;
    pvkCmdBuildAccelerationStructuresKHR((VkCommandBuffer)c->cb, 1, &bi, &rp);
    nvmtl_vk_cmd_barrier(c);
    return 0;
}

int nvmtl_vk_cmd_copy_accel(nvk_cmdbuf *c, nvk_accel *src, nvk_accel *dst)
{
    if (!g_rt || !src->as || !dst->as || !pvkCmdCopyAccelerationStructureKHR) return -1;
    VkCopyAccelerationStructureInfoKHR ci = { VK_STRUCTURE_TYPE_COPY_ACCELERATION_STRUCTURE_INFO_KHR, NULL,
        (VkAccelerationStructureKHR)src->as, (VkAccelerationStructureKHR)dst->as, VK_COPY_ACCELERATION_STRUCTURE_MODE_CLONE_KHR };
    pvkCmdCopyAccelerationStructureKHR((VkCommandBuffer)c->cb, &ci);
    nvmtl_vk_cmd_barrier(c);
    return 0;
}

int nvmtl_vk_convert_instances(const void *mtl, uint32_t stride, uint32_t count, const uint64_t *as_addrs, uint32_t n_as, void *out,
                               uint32_t mtl_type, uint32_t *uid_out, const uint32_t *as_ift)
{
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *src = (const uint8_t *)mtl + (size_t)i * stride;
        const float *m = (const float *)src; const uint32_t *w = (const uint32_t *)(src + 48);
        VkAccelerationStructureInstanceKHR *d = (VkAccelerationStructureInstanceKHR *)out + i;
        memset(d, 0, sizeof *d);
        for (int r = 0; r < 3; r++) for (int col = 0; col < 4; col++) d->transform.matrix[r][col] = m[col * 3 + r];
        uint32_t options = w[0], mask = w[1], ift = w[2], as_index = w[3];
        uint32_t user = mtl_type == 1 ? w[4] : mtl_type == 3 ? w[3] : 0;
        if (uid_out) uid_out[i] = user;
        d->instanceCustomIndex = user & 0xFFFFFF;
        d->mask = mask & 0xFF;
        const uint32_t add = (mtl_type != 3 && as_ift && as_index < n_as) ? as_ift[as_index] : 0;
        uint64_t slot = (uint64_t)ift + (add & 0x7FFFFFu);
        if (slot > 0x7FFFFFu) { static unsigned said; if (said++ < 4)
            nvlog("vk: instance %u intersection function table slot %llu is past 0x7FFFFF - the table reads slot %u", i, (unsigned long long)slot, ift & 0x7FFFFFu);
            slot = ift & 0x7FFFFFu; }
        d->instanceShaderBindingTableRecordOffset = (uint32_t)slot | (add & 0x800000u);
        d->flags = options & 0xF;
        if (mtl_type == 3) {
            uint64_t ref; memcpy(&ref, src + 64, 8);
            d->accelerationStructureReference = ref;
            if (!ref) nvlog("vk: indirect instance %u names a nil structure - it is inactive", i);
        } else if (as_index < n_as) d->accelerationStructureReference = as_addrs[as_index];
        else { d->accelerationStructureReference = 0; nvlog("vk: instance %u names structure %u of %u — dropped", i, as_index, n_as); }
    }
    return 0;
}

int nvmtl_vk_image_write_region(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes,
                                uint32_t x, uint32_t y, uint32_t w, uint32_t h)
{ return nvmtl_vk_image_write_region_level(q, img, src, row_bytes, x, y, w, h, 0); }
int nvmtl_vk_image_read_region(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes,
                               uint32_t x, uint32_t y, uint32_t w, uint32_t h)
{ return nvmtl_vk_image_read_region_level(q, img, dst, row_bytes, x, y, w, h, 0); }

int nvmtl_vk_image_gen_mipmaps(nvk_queue *q, nvk_image *img)
{
    nvk_cmdbuf c; if (nvmtl_vk_cmd_begin(q, &c)) return -1;
    if (nvmtl_vk_cmd_image_gen_mipmaps(&c, img)) { nvmtl_vk_cmd_abandon(&c); return -1; }
    return nvmtl_vk_submit_wait(&c);
}

int nvmtl_vk_image_view_create(nvk_image *img, int bgra, uint32_t baseLevel, uint32_t levelCount, void **out_view)
{
    return nvmtl_vk_image_view_create_ex(img, bgra ? VK_FORMAT_B8G8R8A8_UNORM : VK_FORMAT_R8G8B8A8_UNORM, 0, baseLevel, levelCount, out_view);
}
static VkImageViewType nvmtl_vk_view_type_of(const nvk_image *img) {
    switch (img->mtl_type) { case 0: return VK_IMAGE_VIEW_TYPE_1D; case 1: return VK_IMAGE_VIEW_TYPE_1D_ARRAY; case 3: return VK_IMAGE_VIEW_TYPE_2D_ARRAY;
        case 5: return VK_IMAGE_VIEW_TYPE_CUBE; case 6: return VK_IMAGE_VIEW_TYPE_CUBE_ARRAY; case 7: return VK_IMAGE_VIEW_TYPE_3D; default: return VK_IMAGE_VIEW_TYPE_2D; }
}
static uint32_t nvmtl_vk_view_layers_of(const nvk_image *img) { return img->mtl_type == 7 ? 1u : (img->layers ? img->layers : 1u); }
int nvmtl_vk_image_view_create_ex(nvk_image *img, uint32_t vkfmt, int a8, uint32_t baseLevel, uint32_t levelCount, void **out_view)
{
    if (nvmtl_vk_init()) return -1;
    if (!levelCount) levelCount = (img->mips ? img->mips : 1) - baseLevel;
    if ((uint64_t)baseLevel + levelCount > (img->mips ? img->mips : 1)) {
        nvlog("image_view_create: levels [%u,%u) is outside the %u level(s) this texture has", baseLevel, baseLevel + levelCount, img->mips);
        return -1;
    }
    VkFormat fmt = (VkFormat)vkfmt;
    VkComponentMapping swz = a8 ? (VkComponentMapping){ VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_R }
                                : (VkComponentMapping){ 0, 0, 0, 0 };
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, (VkImage)img->img,
        nvmtl_vk_view_type_of(img), fmt, swz, { VK_IMAGE_ASPECT_COLOR_BIT, baseLevel, levelCount, 0, nvmtl_vk_view_layers_of(img) } };
    VkImageViewUsageCreateInfo uci;
    int vg = nvmtl_vk_view_guard(img, vkfmt, a8, vci.viewType, vci.subresourceRange.levelCount, &uci, "image_view_create");
    if (vg < 0) return -1;
    if (vg > 0) vci.pNext = &uci;
    VkImageView v = VK_NULL_HANDLE;
    VKCK(pvkCreateImageView(g_dev, &vci, NULL, &v), "vkCreateImageView(view)");
    *out_view = v;
    return 0;
}
int nvmtl_vk_image_view_create_aspect(nvk_image *img, uint32_t vkfmt, uint32_t aspect, uint32_t baseLevel, uint32_t levelCount, void **out_view)
{
    if (nvmtl_vk_init()) return -1;
    if (!levelCount) levelCount = (img->mips ? img->mips : 1) - baseLevel;
    if ((uint64_t)baseLevel + levelCount > (img->mips ? img->mips : 1)) { nvlog("image_view_create(aspect): levels [%u,%u) is outside the %u level(s)", baseLevel, baseLevel + levelCount, img->mips); return -1; }
    if (img->fmt != vkfmt) { nvlog("image_view_create(aspect): view format %u is not the image's format %u", vkfmt, img->fmt); return -1; }
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, (VkImage)img->img,
        nvmtl_vk_view_type_of(img), (VkFormat)vkfmt, { 0 }, { (VkImageAspectFlags)aspect, baseLevel, levelCount, 0, nvmtl_vk_view_layers_of(img) } };
    VkImageViewUsageCreateInfo uci;
    int vg = nvmtl_vk_view_guard(img, vkfmt, 0, vci.viewType, levelCount, &uci, "aspect view");
    if (vg < 0) return -1;
    if (vg > 0) vci.pNext = &uci;
    VkImageView v = VK_NULL_HANDLE;
    VKCK(pvkCreateImageView(g_dev, &vci, NULL, &v), "vkCreateImageView(aspect view)");
    *out_view = v;
    return 0;
}
void nvmtl_vk_image_view_destroy(void *view) { if (view) { nvmtl_fb_cache_invalidate_view((VkImageView)view); pvkDestroyImageView(g_dev, (VkImageView)view, NULL); } }
int nvmtl_vk_texel_on(void) { return g_mutable && pvkCreateBufferView != NULL; }
int nvmtl_vk_texel_view_create(nvk_buffer *b, size_t offset, size_t range, uint32_t vkfmt, int storage, void **alias, void **view, int *storage_ok)
{
    *alias = *view = NULL; if (storage_ok) *storage_ok = 0;
    if (!nvmtl_vk_texel_on()) { nvlog("texel buffer: not carried on this device (mutable descriptors %d, vkCreateBufferView %s)", g_mutable, pvkCreateBufferView ? "yes" : "NO"); return -1; }
    if (!b || !b->buf || !b->mem) { nvlog("texel buffer: the buffer has no memory of its own (pooled/imported) — not carried"); return -1; }
    if (!range || offset > b->size || range > b->size - offset) { nvlog("texel buffer: [%zu,+%zu) is outside the %zu-byte buffer", offset, range, b->size); return -1; }
    static PFN_vkGetPhysicalDeviceFormatProperties gfp; if (!gfp) gfp = (PFN_vkGetPhysicalDeviceFormatProperties)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFormatProperties");
    VkFormatProperties fp = { 0 }; if (gfp) gfp(g_pdev, (VkFormat)vkfmt, &fp);
    if (!(fp.bufferFeatures & VK_FORMAT_FEATURE_UNIFORM_TEXEL_BUFFER_BIT)) { nvlog("texel buffer: VkFormat %u is not a uniform texel format on this device", vkfmt); return -1; }
    const int st = storage && (fp.bufferFeatures & VK_FORMAT_FEATURE_STORAGE_TEXEL_BUFFER_BIT);
    if (storage && !st) { static int said; if (said++ < 4) nvlog("texel buffer: VkFormat %u is not a STORAGE texel format — the texture reads, its writes are refused", vkfmt); }
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, range,
        VK_BUFFER_USAGE_UNIFORM_TEXEL_BUFFER_BIT | (st ? VK_BUFFER_USAGE_STORAGE_TEXEL_BUFFER_BIT : 0), VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer ab = VK_NULL_HANDLE;
    VKCK(pvkCreateBuffer(g_dev, &bci, NULL, &ab), "vkCreateBuffer(texel alias)");
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, ab, &mr);
    const VkDeviceSize at = (VkDeviceSize)b->moff + offset;
    if (mr.alignment && at % mr.alignment) {
        nvlog("texel buffer: offset %llu is not a multiple of the texel alignment %llu — refused", (unsigned long long)at, (unsigned long long)mr.alignment);
        pvkDestroyBuffer(g_dev, ab, NULL); return -1; }
    VkResult r = pvkBindBufferMemory(g_dev, ab, (VkDeviceMemory)b->mem, at);
    if (r != VK_SUCCESS) { nvlog("texel buffer: vkBindBufferMemory(alias) -> %d", r); pvkDestroyBuffer(g_dev, ab, NULL); return -1; }
    VkBufferViewCreateInfo vci = { VK_STRUCTURE_TYPE_BUFFER_VIEW_CREATE_INFO, NULL, 0, ab, (VkFormat)vkfmt, 0, range };
    VkBufferView v = VK_NULL_HANDLE;
    r = pvkCreateBufferView(g_dev, &vci, NULL, &v);
    if (r != VK_SUCCESS) { nvlog("texel buffer: vkCreateBufferView -> %d", r); pvkDestroyBuffer(g_dev, ab, NULL); return -1; }
    *alias = ab; *view = v; if (storage_ok) *storage_ok = st;
    return 0;
}
void nvmtl_vk_texel_view_destroy(void *alias, void *view)
{
    if (view && nvmtl_vk_heap_extended()) nvmtl_bl_forget(view);
    if (view && pvkDestroyBufferView) pvkDestroyBufferView(g_dev, (VkBufferView)view, NULL);
    if (alias) pvkDestroyBuffer(g_dev, (VkBuffer)alias, NULL);
}
int nvmtl_vk_bind_texel_view(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *view, int storage)
{
    if (index >= NVMTL_NTEX) { nvlog("bind texel view: index %u is outside [0,%d)", index, NVMTL_NTEX); return -1; }
    if (set < 2 && c->parked_tex_active[set]) nvmtl_unpark_texture(c, set, index, 1);
    int rc = nvmtl_bind_slot(c, set, NVMTL_NBUF + index, view ? NVMTL_SLOT_TEXBUF : NVMTL_SLOT_NONE, view, 0);
    if (index < NVMTL_NSTEX) nvmtl_bind_slot(c, set, NVMTL_STEX_BASE + index, storage && view ? NVMTL_SLOT_TEXBUF : NVMTL_SLOT_NONE, storage ? view : NULL, 0);
    return rc;
}
static void nvmtl_spirv_texel_mask(const void *p, size_t n, uint64_t out[7])
{
    memset(out, 0, 7 * sizeof *out);
    const uint32_t *w = (const uint32_t *)p; size_t nw = n / 4;
    if (!p || nw < 5 || w[0] != 0x07230203u || !w[3] || w[3] > (1u << 22)) return;
    const uint32_t bound = w[3];
    uint8_t *kind = (uint8_t *)calloc(bound, 1);
    if (!kind) return;
    for (int pass = 0; pass < 2; pass++)
        for (size_t i = 5; i < nw; ) {
            uint32_t wc = w[i] >> 16, op = w[i] & 0xffffu;
            if (!wc || i + wc > nw) break;
            // Track scalar buffers (1), 2D-array images (2) and buffer arrays (3) through pointer -> variable;
            // bit 0x80 marks variables in DescriptorSet >= 2 (ignored in pass 1).
            if (pass == 0 && op == 71 && wc == 4 && w[i + 2] == 34 && w[i + 3] >= 2 && w[i + 1] < bound)
                kind[w[i + 1]] |= 0x80u;
            if (pass == 0 && op == 25 && wc >= 9 && w[i + 1] < bound) {
                if (w[i + 3] == 5) kind[w[i + 1]] = 1;
                if (w[i + 3] == 1 && w[i + 5] && w[i + 7] == 1) kind[w[i + 1]] = 2;
            }
            if (pass == 0 && ((op == 28 && wc == 4) || (op == 29 && wc == 3)) && w[i + 1] < bound && w[i + 2] < bound)
                kind[w[i + 1]] = kind[w[i + 2]] == 1 ? 3 : kind[w[i + 2]];
            if (pass == 0 && op == 32 && wc == 4 && w[i + 1] < bound && w[i + 3] < bound) kind[w[i + 1]] = kind[w[i + 3]];
            if (pass == 0 && op == 59 && wc >= 4 && w[i + 2] < bound && w[i + 1] < bound)
                kind[w[i + 2]] = (uint8_t)((kind[w[i + 2]] & 0x80u) | (kind[w[i + 1]] & 0x7fu));
            if (pass == 1 && op == 71 && wc == 4 && w[i + 2] == 33 && w[i + 1] < bound &&
                kind[w[i + 1]] && !(kind[w[i + 1]] & 0x80u)) {
                uint32_t b = w[i + 3];
                uint8_t knd = kind[w[i + 1]];
                if (b >= NVMTL_NBUF && b < NVMTL_NBUF + NVMTL_NTEX) {
                    uint32_t k = b - NVMTL_NBUF, base = knd == 2 ? 4 : 0;
                    out[base + (k >> 6)] |= 1ull << (k & 63);
                } else if (b >= NVMTL_STEX_BINDING_NUMBER && b < NVMTL_STEX_BINDING_NUMBER + NVMTL_NSTEX && (knd == 1 || knd == 3)) {
                    uint32_t k = b - NVMTL_STEX_BINDING_NUMBER;
                    out[2 + (k >> 6)] |= 1ull << (k & 63);
                    if (knd == 3 && b == NVMTL_STEX_BINDING_NUMBER) out[6] |= 1ull;
                }
            }
            i += wc;
        }
    free(kind);
}

int nvmtl_vk_bind_texture_view(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *view, void *faces)
{
    if (index >= NVMTL_NTEX) { nvlog("bind texture view: index %u is outside [0,%d)", index, NVMTL_NTEX); return -1; }
    if (set < 2 && c->parked_tex_active[set]) nvmtl_unpark_texture(c, set, index, 1);
    const uint8_t kind = view ? NVMTL_SLOT_TEX : NVMTL_SLOT_NONE;
    const size_t off = view ? (size_t)faces : 0;
    /* No heap slot here: nvmtl_address_snapshot takes one when a shader reads its textures through the table. A texture in
     * the heap can be used by any command buffer, so Mesa then lists its memory with every submission. */
    return nvmtl_bind_slot(c, set, NVMTL_NBUF + index, kind, view, off);
}
int nvmtl_vk_bind_storage_view(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *view, void *levels, int twin)
{
    if (index >= NVMTL_NSTEX) return -1;
    if (set < 2 && c->parked_tex_active[set]) nvmtl_unpark_texture(c, set, index, 0);
    return nvmtl_bind_slot(c, set, NVMTL_STEX_BASE + index, view ? (twin ? NVMTL_SLOT_TWIN : NVMTL_SLOT_TEX) : NVMTL_SLOT_NONE, view, view ? (size_t)levels : 0);
}

/* Can a dispatch have written the storage copy `view`? It is bound at a slot that the kernel writes, or came from an argument buffer. */
int nvmtl_vk_twin_written(const nvk_cmdbuf *c, uint32_t set, const void *view, const uint64_t writes[2])
{
    const nvmtl_bindtable *t = c->table;
    if (!t || set > 1) return 0;
    const struct nvmtl_parked_textures *p = c->parked_tex_active[set] ? c->parked_tex[set] : NULL;
    for (uint32_t i = 0; i < NVMTL_NSTEX; i++) {
        const nvmtl_slot *s = &t->s[set][NVMTL_STEX_BASE + i];
        if (s->kind == NVMTL_SLOT_TWIN && s->h == view && ((writes[i >> 6] | (p ? p->mask[i >> 6] : 0)) >> (i & 63) & 1)) return 1;
    }
    return 0;
}

int nvmtl_vk_have_polygon_mode(void) { return g_dyn3; }
int nvmtl_vk_have_provoking_last(void) { return g_provoking; }
uint32_t nvmtl_vk_storage_formatless_caps(int need_heap)
{
    if (nvmtl_vk_init()) return 0u;
    if (need_heap && g_heap_features) (void)ensure_bindless_heap();
    return (g_storage_read_untyped ? 1u : 0u) | (g_storage_write_untyped ? 2u : 0u) |
           (nvmtl_vk_heap_extended() ? 32u : 0u);
}
void nvmtl_vk_cmd_set_provoking_last(nvk_cmdbuf *c, int last)
{
    if (!g_provoking) return;
    const uint8_t v = last ? 1u : 0u;
    if (c->provoking_set && c->provoking_last == v) return;
    c->provoking_last = v; c->provoking_set = 1u;
    pvkCmdSetProvokingVertexModeEXT(c->cb, v ? VK_PROVOKING_VERTEX_MODE_LAST_VERTEX_EXT : VK_PROVOKING_VERTEX_MODE_FIRST_VERTEX_EXT);
}
int nvmtl_vk_cmd_set_polygon_mode(nvk_cmdbuf *c, int line)
{
    if (!g_dyn3 || !pvkCmdSetPolygonModeEXT) return -1;
    const uint8_t v = line ? 1u : 0u;
    if (c->poly_set && c->poly_line == v) return 0;
    c->poly_line = v; c->poly_set = 1u;
    pvkCmdSetPolygonModeEXT(c->cb, v ? VK_POLYGON_MODE_LINE : VK_POLYGON_MODE_FILL);
    return 0;
}

#include "nvmtl_visibility_sum_spv.h"
static pthread_mutex_t g_visibility_sum_lock = PTHREAD_MUTEX_INITIALIZER;
static VkPipeline g_visibility_sum_pipeline;
static VkPipelineLayout g_visibility_sum_layout;

static int nvmtl_visibility_sum_init(void)
{
    int rc = -1;
    pthread_mutex_lock(&g_visibility_sum_lock);
    if (g_visibility_sum_pipeline) { rc = 0; goto done; }
    VkShaderModule mod = VK_NULL_HANDLE;
    VkShaderModuleCreateInfo sm = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0,
                                   sizeof nvmtl_visibility_sum_spv, nvmtl_visibility_sum_spv };
    if (pvkCreateShaderModule(g_dev, &sm, NULL, &mod) != VK_SUCCESS) goto done;
    VkPushConstantRange push = { VK_SHADER_STAGE_COMPUTE_BIT, 0, 24 };
    VkPipelineLayoutCreateInfo li = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, 0, NULL, 1, &push };
    VkPipelineLayout layout = VK_NULL_HANDLE;
    if (pvkCreatePipelineLayout(g_dev, &li, NULL, &layout) == VK_SUCCESS) {
        VkPipelineShaderStageCreateInfo stage = { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0,
                                                 VK_SHADER_STAGE_COMPUTE_BIT, mod, "main", NULL };
        VkComputePipelineCreateInfo pi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, NULL, 0,
                                          stage, layout, VK_NULL_HANDLE, -1 };
        VkPipeline pipeline = VK_NULL_HANDLE;
        if (pvkCreateComputePipelines(g_dev, VK_NULL_HANDLE, 1, &pi, NULL, &pipeline) == VK_SUCCESS) {
            g_visibility_sum_layout = layout; g_visibility_sum_pipeline = pipeline; rc = 0;
        } else {
            if (pipeline) pvkDestroyPipeline(g_dev, pipeline, NULL);
            pvkDestroyPipelineLayout(g_dev, layout, NULL);
        }
    }
    pvkDestroyShaderModule(g_dev, mod, NULL);
done:
    pthread_mutex_unlock(&g_visibility_sum_lock);
    return rc;
}

int nvmtl_vk_cmd_sum_occlusion(nvk_cmdbuf *c, nvk_buffer *src, size_t first, uint32_t count, nvk_buffer *dst, size_t offset)
{
    if (!c || c->in_rp || !src || !dst || !count || first > src->size / 8 ||
        count > src->size / 8 - first || (offset & 7) || offset > dst->size || dst->size - offset < 8 ||
        nvmtl_visibility_sum_init()) return -1;
    struct { uint64_t src, dst; uint32_t count, pad; } args = {
        nvmtl_vk_buffer_address(src) + first * 8,
        nvmtl_vk_buffer_address(dst) + offset, count, 0
    };
    if (!args.src || !args.dst) return -1;
    nvmtl_vk_cmd_barrier(c);
    nvmtl_cmd_bind_compute_pipeline(c, g_visibility_sum_pipeline);
    pvkCmdPushConstants(c->cb, g_visibility_sum_layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof args, &args);
    pvkCmdDispatch(c->cb, 1, 1, 1);
    nvmtl_vk_cmd_barrier(c);
    return 0;
}

// Decodes packed 4:2:2 rows of `src` (at src_off) into RGBA8 in `dst`, outside a render pass (nvmtl_y422_convert.h).
static pthread_mutex_t g_y422_lock = PTHREAD_MUTEX_INITIALIZER;
static VkPipeline g_y422_pipeline;
static VkPipelineLayout g_y422_layout;
static int nvmtl_y422_init(void)
{
    int rc = -1;
    pthread_mutex_lock(&g_y422_lock);
    if (g_y422_pipeline) { rc = 0; goto done; }
    if (!g_dev || !pvkCreateShaderModule || !pvkCreatePipelineLayout || !pvkCreateComputePipelines || !pvkGetBufferDeviceAddress) goto done;
    VkShaderModule mod = VK_NULL_HANDLE;
    VkShaderModuleCreateInfo sm = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, sizeof nvmtl_y422_convert_spv, nvmtl_y422_convert_spv };
    if (pvkCreateShaderModule(g_dev, &sm, NULL, &mod) != VK_SUCCESS) goto done;
    VkPushConstantRange push = { VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof(nvmtl_y422_convert_args) };
    VkPipelineLayoutCreateInfo li = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, 0, NULL, 1, &push };
    VkPipelineLayout layout = VK_NULL_HANDLE;
    if (pvkCreatePipelineLayout(g_dev, &li, NULL, &layout) == VK_SUCCESS) {
        VkPipelineShaderStageCreateInfo stage = { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_COMPUTE_BIT, mod, "main", NULL };
        VkComputePipelineCreateInfo pi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, NULL, 0, stage, layout, VK_NULL_HANDLE, -1 };
        VkPipeline pipeline = VK_NULL_HANDLE;
        if (pvkCreateComputePipelines(g_dev, VK_NULL_HANDLE, 1, &pi, NULL, &pipeline) == VK_SUCCESS) {
            g_y422_layout = layout; g_y422_pipeline = pipeline; rc = 0;
        } else {
            if (pipeline) pvkDestroyPipeline(g_dev, pipeline, NULL);
            pvkDestroyPipelineLayout(g_dev, layout, NULL);
        }
    }
    pvkDestroyShaderModule(g_dev, mod, NULL);
done:
    pthread_mutex_unlock(&g_y422_lock);
    return rc;
}
int nvmtl_vk_cmd_y422_convert(nvk_cmdbuf *c, nvk_buffer *src, size_t src_off, size_t pitch, nvk_buffer *dst, uint32_t w, uint32_t h, uint32_t mtl_format)
{
    if (!c || c->in_rp || !src || !dst || nvmtl_y422_convert_check(w, h, pitch, src_off, src->size, dst->size)) return -1;
    const uint32_t groups = nvmtl_y422_convert_groups(w, h);
    if (!groups || (g_lim.maxComputeWorkGroupCount[0] && groups > g_lim.maxComputeWorkGroupCount[0])) return -1;
    if (nvmtl_y422_init()) return -1;
    const uint64_t sa = nvmtl_vk_buffer_address(src), da = nvmtl_vk_buffer_address(dst);
    if (!sa || !da) return -1;
    nvmtl_y422_convert_args a = { sa + src_off, da, w, h, (uint32_t)(pitch / 4u), mtl_format };
    nvmtl_vk_cmd_barrier(c);
    nvmtl_cmd_bind_compute_pipeline(c, g_y422_pipeline);
    pvkCmdPushConstants(c->cb, g_y422_layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof a, &a);
    pvkCmdDispatch(c->cb, groups, 1, 1);
    nvmtl_vk_cmd_barrier(c);
    return 0;
}

enum { NVMTL_OCCLUSION_PAGE = 128 };
typedef struct nvmtl_occlusion_page {
    struct nvmtl_occlusion_page *next;
    VkQueryPool pool;
    uint32_t base;
} nvmtl_occlusion_page;

static nvmtl_occlusion_page *nvmtl_occlusion_find(nvk_cmdbuf *c, uint32_t query)
{
    for (nvmtl_occlusion_page *p = c->occlusion_pages; p; p = p->next)
        if (query >= p->base && query - p->base < NVMTL_OCCLUSION_PAGE) return p;
    return NULL;
}

int nvmtl_vk_cmd_alloc_occlusion(nvk_cmdbuf *c, uint32_t *query)
{
    if (!c || !c->cb || !query || !g_host_query_reset || !g_occlusion_precise ||
        !pvkResetQueryPool || c->occlusion_count == UINT32_MAX) {
        nvlog("visibility: precise host-reset queries unavailable"); return -1;
    }
    const uint32_t idx = c->occlusion_count;
    nvmtl_occlusion_page *p = nvmtl_occlusion_find(c, idx);
    if (!p) {
        p = calloc(1, sizeof *p);
        if (!p) return -1;
        VkQueryPoolCreateInfo qi = { VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, NULL, 0,
                                    VK_QUERY_TYPE_OCCLUSION, NVMTL_OCCLUSION_PAGE, 0 };
        if (pvkCreateQueryPool(g_dev, &qi, NULL, &p->pool) != VK_SUCCESS) { free(p); return -1; }
        pvkResetQueryPool(g_dev, p->pool, 0, NVMTL_OCCLUSION_PAGE);
        p->base = idx; p->next = c->occlusion_pages; c->occlusion_pages = p;
    }
    *query = idx; c->occlusion_count++;
    return 0;
}

void nvmtl_vk_cmd_retire_occlusion(nvk_cmdbuf *c)
{
    nvmtl_occlusion_page *p = c->occlusion_pages;
    while (p) {
        nvmtl_occlusion_page *next = p->next;
        pvkDestroyQueryPool(g_dev, p->pool, NULL); free(p); p = next;
    }
    c->occlusion_pages = NULL; c->occlusion_count = 0;
}

int nvmtl_vk_cmd_begin_occlusion(nvk_cmdbuf *c, uint32_t idx)
{
    nvmtl_occlusion_page *p = nvmtl_occlusion_find(c, idx);
    if (!p || !c->in_rp) return -1;
    pvkCmdBeginQuery(c->cb, p->pool, idx - p->base, VK_QUERY_CONTROL_PRECISE_BIT);
    return 0;
}

void nvmtl_vk_cmd_end_occlusion(nvk_cmdbuf *c, uint32_t idx)
{
    nvmtl_occlusion_page *p = nvmtl_occlusion_find(c, idx);
    if (p && c->in_rp) pvkCmdEndQuery(c->cb, p->pool, idx - p->base);
}

int nvmtl_vk_cmd_copy_occlusion(nvk_cmdbuf *c, uint32_t first, uint32_t count, nvk_buffer *dst, size_t off)
{
    nvmtl_occlusion_page *p = nvmtl_occlusion_find(c, first);
    if (!p || !count || c->in_rp || first - p->base + count > NVMTL_OCCLUSION_PAGE ||
        !dst || !dst->buf || off > dst->size || (size_t)count * 8 > dst->size - off) return -1;
    pvkCmdCopyQueryPoolResults(c->cb, p->pool, first - p->base, count, (VkBuffer)dst->buf, off, 8,
                              VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT);
    return 0;
}

int nvmtl_vk_cmd_set_depth_clip(nvk_cmdbuf *c, int clip)
{
    if (!g_clip || !pvkCmdSetDepthClampEnableEXT) return -1;
    const uint8_t v = clip ? 1u : 0u;
    if (c->depth_clip_set && c->depth_clip_val == v) return 0;
    c->depth_clip_val = v; c->depth_clip_set = 1u;
    /* With no explicit depth clip override, clamping also disables near/far clipping. */
    pvkCmdSetDepthClampEnableEXT(c->cb, v ? VK_FALSE : VK_TRUE);
    return 0;
}

#define NVMTL_COUNTER_PAGE 64u
typedef struct nvmtl_counter_state { uint32_t count; nvk_buffer values; } nvmtl_counter_state;
typedef struct nvmtl_counter_page { struct nvmtl_counter_page *next; VkQueryPool pool; uint32_t used; } nvmtl_counter_page;
typedef struct { nvmtl_counter_state *state; VkQueryPool pool; uint32_t index; } nvmtl_counter_write;
typedef struct {
    nvk_cmdbuf reset;
    nvmtl_counter_page *pages;
    nvmtl_counter_write *pending;
    size_t count, capacity;
    unsigned reset_ended;
} nvmtl_counter_recording;

static int nvmtl_counter_fail(nvk_cmdbuf *c) { if (c) c->counter_error = 1; return -1; }
static void nvmtl_counter_memory_barrier(nvk_cmdbuf *c)
{
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_HOST_WRITE_BIT,
        VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_HOST_READ_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_HOST_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
}
static pthread_mutex_t g_cal_lock = PTHREAD_MUTEX_INITIALIZER;

// Q32 nanoseconds preserve the float period without rounding individual samples.
// CPU elapsed time selects the wrap epoch only. Older queries can land after a newer sample.
static uint64_t nvmtl_metal_timestamp(uint64_t raw, uint64_t now)
{
    static uint64_t last_raw, last_ns;
    static __int128 last_time;
    const uint64_t period = (uint64_t)(g_lim.timestampPeriod * 0x1p32 + 0.5);
    const __int128 wrap = (__int128)1 << g_timestamp_bits;
    if (!last_ns) {
        last_raw = raw;
        last_ns = now;
        last_time = (__int128)now << 32;
    }
    __int128 expected = (((__int128)now - last_ns) * (1ull << 32)) / period;
    __int128 delta = expected + (((__int128)raw - last_raw - expected + wrap / 2) & (wrap - 1)) - wrap / 2;
    __int128 time = last_time + delta * period;
    if (delta > 0) {
        last_raw = raw;
        last_ns = now;
        last_time = time;
    }
    return (uint64_t)(time * 3 / (250ull << 32));
}
static int nvmtl_counter_finish(nvk_cmdbuf *c)
{
    nvmtl_counter_recording *r = c->counter_recording;
    uint64_t raw[NVMTL_COUNTER_PAGE];
    pthread_mutex_lock(&g_cal_lock);
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    for (size_t i = 0; i < r->count;) {
        uint32_t n = r->count - i < NVMTL_COUNTER_PAGE ? (uint32_t)(r->count - i) : NVMTL_COUNTER_PAGE;
        if (pvkGetQueryPoolResults(g_dev, r->pending[i].pool, 0, n, sizeof raw, raw, 8, VK_QUERY_RESULT_64_BIT) != VK_SUCCESS) {
            pthread_mutex_unlock(&g_cal_lock);
            return -1;
        }
        for (uint32_t j = 0; j < n; ++j, ++i) {
            nvmtl_counter_write *w = &r->pending[i];
            ((uint64_t *)w->state->values.map)[w->index] = nvmtl_metal_timestamp(raw[j], now);
        }
    }
    pthread_mutex_unlock(&g_cal_lock);
    return 0;
}
static int nvmtl_counter_clock_valid(void)
{
    return g_timestamp_bits && g_timestamp_bits <= 64 && g_lim.timestampPeriod >= 0x1p-32 && g_lim.timestampPeriod < 0x1p32;
}
static int nvmtl_counter_reset_finish(nvk_cmdbuf *c, VkCommandBuffer *reset)
{
    *reset = VK_NULL_HANDLE;
    nvmtl_counter_recording *r = c->counter_recording;
    if (!r) return 0;
    if (r->reset_ended || !r->reset.cb || r->reset.in_rp) return nvmtl_counter_fail(c);
    if (pvkEndCommandBuffer(r->reset.cb) != VK_SUCCESS) return nvmtl_counter_fail(c);
    r->reset_ended = 1; *reset = (VkCommandBuffer)r->reset.cb;
    return 0;
}
static void nvmtl_counter_retire(nvk_cmdbuf *c)
{
    nvmtl_counter_recording *r = c->counter_recording;
    if (!r) return;
    r->reset.wseq = c->wseq;
    nvmtl_cmd_retire(&r->reset);
    for (nvmtl_counter_page *p = r->pages; p;) {
        nvmtl_counter_page *next = p->next;
        pvkDestroyQueryPool(g_dev, p->pool, NULL); free(p); p = next;
    }
    free(r->pending); free(r); c->counter_recording = NULL;
}
int nvmtl_vk_ts_available(void)
{
    return !nvmtl_vk_init() && nvmtl_counter_clock_valid() && pvkCreateQueryPool && pvkCmdWriteTimestamp &&
           pvkCmdResetQueryPool && pvkGetQueryPoolResults;
}
void *nvmtl_vk_ts_pool_create(uint32_t count)
{
    if (!count || (size_t)count > SIZE_MAX / 8 || !nvmtl_vk_ts_available()) return NULL;
    nvmtl_counter_state *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->count = count;
    if (nvmtl_vk_buffer_create((size_t)count * 8, 1, &s->values) || !s->values.map) {
        nvmtl_vk_buffer_destroy(&s->values); free(s); return NULL;
    }
    memset(s->values.map, 0, (size_t)count * 8);
    return s;
}
void nvmtl_vk_ts_pool_destroy(void *pool)
{
    nvmtl_counter_state *s = pool;
    if (!s) return;
    if (g_dev && g_state == 1) nvmtl_vk_buffer_destroy(&s->values);
    free(s);
}
int nvmtl_vk_cmd_ts_write(nvk_cmdbuf *c, void *pool, uint32_t idx, int barrier)
{
    nvmtl_counter_state *s = pool;
    if (!c || !c->cb || !s || idx >= s->count || c->counter_error) return nvmtl_counter_fail(c);
    nvmtl_counter_recording *r = c->counter_recording;
    if (!r) {
        r = calloc(1, sizeof *r);
        if (!r) return nvmtl_counter_fail(c);
        c->counter_recording = r;
        if (nvmtl_vk_cmd_begin(NULL, &r->reset)) return nvmtl_counter_fail(c);
    }
    if (r->reset_ended) return nvmtl_counter_fail(c);
    if (r->count == r->capacity) {
        size_t cap = r->capacity ? r->capacity * 2 : 16;
        if (cap < r->capacity || cap > SIZE_MAX / sizeof *r->pending) return nvmtl_counter_fail(c);
        void *q = realloc(r->pending, cap * sizeof *r->pending);
        if (!q) return nvmtl_counter_fail(c);
        r->pending = q; r->capacity = cap;
    }
    nvmtl_counter_page *p = r->pages;
    if (!p || p->used == NVMTL_COUNTER_PAGE) {
        p = calloc(1, sizeof *p);
        if (!p) return nvmtl_counter_fail(c);
        VkQueryPoolCreateInfo qi = { VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, NULL, 0,
            VK_QUERY_TYPE_TIMESTAMP, NVMTL_COUNTER_PAGE, 0 };
        if (pvkCreateQueryPool(g_dev, &qi, NULL, &p->pool) != VK_SUCCESS) { free(p); return nvmtl_counter_fail(c); }
        p->next = r->pages; r->pages = p;
        pvkCmdResetQueryPool(r->reset.cb, p->pool, 0, NVMTL_COUNTER_PAGE);
    }
    uint32_t query = p->used++;
    pvkCmdWriteTimestamp(c->cb, barrier ? VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT : VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
        p->pool, query);
    r->pending[r->count++] = (nvmtl_counter_write){s, p->pool, idx};
    if (barrier && !c->in_rp) nvmtl_vk_cmd_barrier(c);
    return 0;
}
int nvmtl_vk_cmd_ts_resolve(nvk_cmdbuf *c, void *pool, uint32_t first, uint32_t count, nvk_buffer *dst, size_t off)
{
    nvmtl_counter_state *s = pool;
    if (!c || !c->cb || !s || !count || first > s->count || count > s->count-first ||
        !dst || !dst->buf || (off & 7) || off > dst->size || (size_t)count*8 > dst->size-off || c->in_rp)
        return nvmtl_counter_fail(c);
    if (c->counter_recording || c->counter_error) return nvmtl_counter_fail(c);
    nvmtl_counter_memory_barrier(c);
    if (nvmtl_vk_cmd_copy_buffer(c, &s->values, (size_t)first*8, dst, off, (size_t)count*8)) return nvmtl_counter_fail(c);
    nvmtl_vk_cmd_barrier(c);
    return 0;
}
int nvmtl_vk_ts_read(void *pool, uint32_t first, uint32_t count, uint64_t *out)
{
    nvmtl_counter_state *s = pool;
    if (!s || !out || !count || first > s->count || count > s->count-first || !s->values.map || g_state != 1) return -1;
    memcpy(out, (const char *)s->values.map + (size_t)first*8, (size_t)count*8);
    return 0;
}
static int nvmtl_counter_sample(uint64_t *cpu, uint64_t *raw)
{
    if (pvkGetCalibratedTimestampsEXT) {
        VkCalibratedTimestampInfoEXT info = { VK_STRUCTURE_TYPE_CALIBRATED_TIMESTAMP_INFO_EXT, NULL, VK_TIME_DOMAIN_DEVICE_EXT };
        uint64_t deviation, start = mach_absolute_time();
        if (pvkGetCalibratedTimestampsEXT(g_dev, 1, &info, raw, &deviation) == VK_SUCCESS) {
            *cpu = start + (mach_absolute_time() - start) / 2;
            return 0;
        }
    }
    static VkQueryPool pool;
    if (!pool) {
        VkQueryPoolCreateInfo qi = { VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, NULL, 0, VK_QUERY_TYPE_TIMESTAMP, 1, 0 };
        if (pvkCreateQueryPool(g_dev, &qi, NULL, &pool) != VK_SUCCESS) return -1;
    }
    nvk_cmdbuf cb;
    if (nvmtl_vk_cmd_begin(NULL, &cb)) return -1;
    pvkCmdResetQueryPool(cb.cb, pool, 0, 1);
    pvkCmdWriteTimestamp(cb.cb, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, pool, 0);
    uint64_t start = mach_absolute_time();
    if (nvmtl_vk_submit_wait(&cb)) return -1;
    *cpu = start + (mach_absolute_time() - start) / 2;
    return pvkGetQueryPoolResults(g_dev, pool, 0, 1, 8, raw, 8, VK_QUERY_RESULT_64_BIT) == VK_SUCCESS ? 0 : -1;
}
int nvmtl_vk_gpu_timestamp(uint64_t *cpu_ns, uint64_t *gpu)
{
    pthread_mutex_lock(&g_cal_lock);
    uint64_t cpu = mach_absolute_time(), raw = 0;
    int ok = !nvmtl_vk_init() && nvmtl_counter_clock_valid() && !nvmtl_counter_sample(&cpu, &raw);
    if (cpu_ns) *cpu_ns = cpu;
    if (gpu) *gpu = ok ? nvmtl_metal_timestamp(raw, clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) : 0;
    pthread_mutex_unlock(&g_cal_lock);
    return ok ? 0 : -1;
}

uint64_t nvmtl_vk_buffer_address(nvk_buffer *b)
{
    if (!b || !b->buf) return 0;
    if (b->gpu_addr) return b->gpu_addr;
    if (!pvkGetBufferDeviceAddress) return 0;
    VkBufferDeviceAddressInfo i = { VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, NULL, (VkBuffer)b->buf };
    uint64_t addr = pvkGetBufferDeviceAddress(g_dev, &i);
    b->gpu_addr = addr;
    return addr;
}

static const VkPipelineStageFlags kNvmtlXferProducerStages =
    VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT |
    VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT |
    VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
    VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT |
    VK_PIPELINE_STAGE_TRANSFER_BIT;
static const VkPipelineStageFlags kNvmtlXferBufConsumerStages =
    VK_PIPELINE_STAGE_VERTEX_INPUT_BIT | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT |
    VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT |
    VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT;

static inline void nvmtl_cmd_pre_transfer_buf(nvk_cmdbuf *c, VkAccessFlags dst_acc)
{
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_HOST_WRITE_BIT, dst_acc };
    pvkCmdPipelineBarrier(c->cb, kNvmtlXferProducerStages | VK_PIPELINE_STAGE_HOST_BIT,
                          VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
}
static inline void nvmtl_cmd_post_transfer_buf(nvk_cmdbuf *c)
{
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
        VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | VK_ACCESS_INDEX_READ_BIT | VK_ACCESS_UNIFORM_READ_BIT |
        VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT |
        VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT, kNvmtlXferBufConsumerStages,
                          0, 1, &mb, 0, NULL, 0, NULL);
}

static int nvmtl_record_fill(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, size_t size, uint32_t word, int prologue)
{
    if (!size) return 0;
    if (offset > b->size || size > b->size - offset) return -1;
    if ((offset | size) & 3) {
        size_t head = -offset & 3;
        if (head > size) head = size;
        const size_t middle = (size - head) & ~(size_t)3, tail = size - head - middle;
        if (c->fill_offset % NVMTL_TABLE_BYTES == 0) {
            c->fill_page = nvmtl_upload_slot(c, &c->fill_offset);
            if (!c->fill_page) { nvlog("vk: fill upload allocation failed"); return -1; }
        }
        // Two copies keep a nonuniform pre-fill word in phase across the aligned middle.
        uint32_t pattern[2] = { word, word };
        _Static_assert(NVMTL_TABLE_BYTES % sizeof pattern == 0, "fill patterns must fit whole in each upload slot");
        const size_t src = c->fill_offset;
        memcpy((uint8_t *)c->fill_page->map + src, pattern, sizeof pattern);
        c->fill_offset += sizeof pattern;
        memcpy(&word, (uint8_t *)pattern + head, sizeof word);
        VkBufferCopy edges[2]; uint32_t n = 0;
        if (head) edges[n++] = (VkBufferCopy){ src, offset, head };
        if (tail) edges[n++] = (VkBufferCopy){ src + head, offset + head + middle, tail };
        nvmtl_cmd_pre_transfer_buf(c, VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT);
        pvkCmdCopyBuffer(c->cb, c->fill_page->buf, b->buf, n, edges);
        offset += head;
        size = middle;
    } else if (!prologue) nvmtl_cmd_pre_transfer_buf(c, VK_ACCESS_TRANSFER_WRITE_BIT);
    if (size) pvkCmdFillBuffer(c->cb, (VkBuffer)b->buf, offset, size, word);
    if (!prologue) nvmtl_cmd_post_transfer_buf(c);
    return 0;
}

int nvmtl_vk_cmd_fill_buffer(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, size_t size, uint8_t value)
{
    return nvmtl_record_fill(c, b, offset, size, value * 0x01010101u, 0);
}

int nvmtl_vk_cmd_fill_word(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, size_t size, uint32_t word) { return nvmtl_record_fill(c, b, offset, size, word, 0); }

int nvmtl_vk_cmd_write_word(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, uint32_t word)
{
    if ((offset & 3) || offset > b->size || b->size - offset < 4) return -1;
    nvmtl_cmd_pre_transfer_buf(c, VK_ACCESS_TRANSFER_WRITE_BIT);
    pvkCmdFillBuffer(c->cb, (VkBuffer)b->buf, offset, 4, word);
    nvmtl_cmd_post_transfer_buf(c);
    return 0;
}

int nvmtl_vk_cmd_copy_rows(nvk_cmdbuf *c, nvk_buffer *src, size_t so, size_t sr,
                           nvk_buffer *dst, size_t off, size_t dr, size_t span, size_t rows)
{
    if (!rows || !span || sr < span || dr < span ||
        so > src->size || span > src->size - so || rows - 1 > (src->size - so - span) / sr ||
        off > dst->size || span > dst->size - off || rows - 1 > (dst->size - off - span) / dr) return -1;
    if (sr == span && dr == span) return nvmtl_vk_cmd_copy_buffer(c, src, so, dst, off, rows * span);
    nvmtl_cmd_pre_transfer_buf(c, VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT);
    VkBufferCopy regions[128];
    for (size_t y = 0; y < rows;) {
        uint32_t n = rows - y < 128 ? (uint32_t)(rows - y) : 128;
        for (uint32_t i = 0; i < n; ++i, ++y)
            regions[i] = (VkBufferCopy){ so + y * sr, off + y * dr, span };
        pvkCmdCopyBuffer(c->cb, (VkBuffer)src->buf, (VkBuffer)dst->buf, n, regions);
    }
    nvmtl_cmd_post_transfer_buf(c);
    return 0;
}
int nvmtl_vk_cmd_copy_buffer(nvk_cmdbuf *c, nvk_buffer *src, size_t srcOff, nvk_buffer *dst, size_t dstOff, size_t size)
{
    if (!size) return 0;
    if (srcOff > src->size || size > src->size-srcOff || dstOff > dst->size || size > dst->size-dstOff) return -1;
    nvmtl_cmd_pre_transfer_buf(c, VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT);
    VkBufferCopy bc = { srcOff, dstOff, size };
    pvkCmdCopyBuffer(c->cb, (VkBuffer)src->buf, (VkBuffer)dst->buf, 1, &bc);
    nvmtl_cmd_post_transfer_buf(c);
    return 0;
}

int nvmtl_vk_cmd_copy_image(nvk_cmdbuf *c, nvk_image *src, uint32_t sx, uint32_t sy,
                        nvk_image *dst, uint32_t dx, uint32_t dy, uint32_t w, uint32_t h)
{
    return nvmtl_vk_cmd_copy_image_sub(c, src, 0, 0, sx, sy, dst, 0, 0, dx, dy, w, h);
}

int nvmtl_vk_cmd_copy_buffer_to_image_layer(nvk_cmdbuf *c, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                  nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t layer)
{ return nvmtl_vk_cmd_copy_buffer_to_image_level_layer(c, b, off, row_bytes, img, x, y, w, h, 0, layer); }
int nvmtl_vk_cmd_copy_buffer_to_image_level_layer(nvk_cmdbuf *c, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                  nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level, uint32_t layer)
{
    // A texture with no VkImage reached here from RealityKit's texture setup (Logic Pro, Dolby Atmos mixer): the layout
    // barrier below handed the Vulkan driver a null image and crashed. Refuse the copy and name the texture.
    if (!nvmtl_copy_has_image("copy_buffer_to_image", img)) return -1;
    if (nvmtl_copy_into_multisample("copy_buffer_to_image", img)) return -1;
    if (level >= (img->mips ? img->mips : 1)) { nvlog("copy_buffer_to_image: level %u — this image has %u", level, img->mips ? img->mips : 1); return -1; }
    if (!nvmtl_region_fit(img, level, x, y, &w, &h)) { nvlog("copy_buffer_to_image: %ux%u at (%u,%u) is outside level %u of %ux%u", w, h, x, y, level, img->w, img->h); return -1; }
    const uint32_t bpp = g_copy_bpp_override ? g_copy_bpp_override : (img->bpp ? img->bpp : 4);
    const uint32_t bw = img->bw ? img->bw : 1, bh = img->bh ? img->bh : 1;
    const uint32_t cols = nvmtl_blocks(w, bw), rows = nvmtl_blocks(h, bh);
    const uint64_t tight = (uint64_t)cols * bpp;
    if (!row_bytes) { if (tight > UINT32_MAX) return -1; row_bytes = (uint32_t)tight; }
    if (layer >= nvmtl_vk_slices(img, level) || row_bytes < tight || row_bytes % bpp || off > b->size || (uint64_t)(rows-1)*row_bytes+tight > b->size-off) return -1;
    nvmtl_cmd_pre_transfer_buf(c, VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT);
    img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
           VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
           VK_ACCESS_TRANSFER_WRITE_BIT, kNvmtlXferProducerStages, VK_PIPELINE_STAGE_TRANSFER_BIT);
    VkBufferImageCopy bic = { off, row_bytes / bpp * bw, 0, { nvmtl_copy_aspect(img), level, img->mtl_type == 7 ? 0u : layer, 1 },
                              { (int32_t)x, (int32_t)y, img->mtl_type == 7 ? (int32_t)layer : 0 }, { w, h, 1 } };
    pvkCmdCopyBufferToImage(c->cb, (VkBuffer)b->buf, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &bic);
    img_to(c, img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT,
           VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT,
           VK_PIPELINE_STAGE_TRANSFER_BIT,
           VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT |
           VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT);
    return 0;
}

int nvmtl_vk_cmd_copy_image_to_buffer_layer(nvk_cmdbuf *c, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                  nvk_buffer *b, size_t off, uint32_t row_bytes, uint32_t layer)
{ return nvmtl_vk_cmd_copy_image_to_buffer_level_layer(c, img, x, y, w, h, b, off, row_bytes, 0, layer); }
int nvmtl_vk_cmd_copy_image_to_buffer_level_layer(nvk_cmdbuf *c, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                  nvk_buffer *b, size_t off, uint32_t row_bytes, uint32_t level, uint32_t layer)
{
    if (!nvmtl_copy_has_image("copy_image_to_buffer", img)) return -1;
    if (level >= (img->mips ? img->mips : 1)) { nvlog("copy_image_to_buffer: level %u — this image has %u", level, img->mips ? img->mips : 1); return -1; }
    if (!nvmtl_region_fit(img, level, x, y, &w, &h)) { nvlog("copy_image_to_buffer: %ux%u at (%u,%u) is outside level %u of %ux%u", w, h, x, y, level, img->w, img->h); return -1; }
    const uint32_t bpp = g_copy_bpp_override ? g_copy_bpp_override : (img->bpp ? img->bpp : 4);
    const uint32_t bw = img->bw ? img->bw : 1, bh = img->bh ? img->bh : 1;
    const uint32_t cols = nvmtl_blocks(w, bw), rows = nvmtl_blocks(h, bh);
    const uint64_t tight = (uint64_t)cols * bpp;
    if (!row_bytes) { if (tight > UINT32_MAX) return -1; row_bytes = (uint32_t)tight; }
    if (layer >= nvmtl_vk_slices(img, level) || row_bytes < tight || row_bytes % bpp || off > b->size || (uint64_t)(rows-1)*row_bytes+tight > b->size-off) return -1;
    uint32_t *layout = nvmtl_ms_depth(img) ? NULL : nvmtl_color_layout(c, img);
    if (layout && *layout == VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL) {
        VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
            VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT |
            VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
            VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT };
        pvkCmdPipelineBarrier(c->cb, kNvmtlXferProducerStages, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    } else {
        img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
               VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT |
               VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
               VK_ACCESS_TRANSFER_READ_BIT, kNvmtlXferProducerStages, VK_PIPELINE_STAGE_TRANSFER_BIT);
    }
    VkBufferImageCopy bic = { off, row_bytes / bpp * bw, 0, { nvmtl_copy_aspect(img), level, img->mtl_type == 7 ? 0u : layer, 1 },
                              { (int32_t)x, (int32_t)y, img->mtl_type == 7 ? (int32_t)layer : 0 }, { w, h, 1 } };
    pvkCmdCopyImageToBuffer(c->cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, (VkBuffer)b->buf, 1, &bic);
    VkBufferMemoryBarrier toHost = { VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
                                     VK_ACCESS_HOST_READ_BIT | VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT | VK_ACCESS_INDEX_READ_BIT |
                                     VK_ACCESS_UNIFORM_READ_BIT | VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT |
                                     VK_ACCESS_INDIRECT_COMMAND_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
                                     VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkBuffer)b->buf, off,
                                     (uint64_t)(rows - 1) * row_bytes + tight };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_HOST_BIT | kNvmtlXferBufConsumerStages,
                          0, 0, NULL, 1, &toHost, 0, NULL);
    img_to(c, img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT,
           VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT,
           VK_PIPELINE_STAGE_TRANSFER_BIT,
           VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT |
           VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT);
    return 0;
}

int nvmtl_vk_cmd_image_gen_mipmaps(nvk_cmdbuf *c, nvk_image *img)
{ return nvmtl_vk_cmd_image_gen_mipmaps_range(c, img, 0, img->mips, 0, img->layers); }
// A texture view generates only its own levels and slices: base is read, base+1 .. base+count-1 are written.
int nvmtl_vk_cmd_image_gen_mipmaps_range(nvk_cmdbuf *c, nvk_image *img, uint32_t base, uint32_t count, uint32_t layer, uint32_t layers)
{
    if (!img->mips || img->mips < 2) { nvlog("generateMipmaps: texture has %u level(s); nothing to generate", img->mips); return 0; }
    VkFilter filter = VK_FILTER_LINEAR;
    pthread_once(&g_vk_fmt_props_once, nvmtl_vk_fmt_props_init);
    if (g_vk_fmt_props_fn) {
        VkFormatProperties fp;
        g_vk_fmt_props_fn(g_pdev, (VkFormat)img->fmt, &fp);
        if (!(fp.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT)) filter = VK_FILTER_NEAREST;
    }
    uint32_t *layout = nvmtl_color_layout(c, img);
    if (!layout) return -1;
    if (*layout == VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL) {
        VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
            VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
            VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT };
        pvkCmdPipelineBarrier(c->cb, kNvmtlXferProducerStages, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    } else {
        img_to(c, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
               VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
               VK_ACCESS_TRANSFER_WRITE_BIT, kNvmtlXferProducerStages, VK_PIPELINE_STAGE_TRANSFER_BIT);
    }
    const uint32_t is3d = (img->mtl_type == 7);
    const uint32_t nlayers = (!is3d && img->layers > 1) ? layers : 1u;
    if (is3d || img->layers <= 1) layer = 0;
    int32_t mw = (int32_t)nvmtl_lvl(img->w, base), mh = (int32_t)nvmtl_lvl(img->h, base);
    int32_t md = is3d ? (int32_t)nvmtl_lvl(img->layers ? img->layers : 1u, base) : 1;
    for (uint32_t i = base + 1; i < base + count && i < img->mips; i++) {
        VkImageSubresourceRange src = { VK_IMAGE_ASPECT_COLOR_BIT, i - 1, 1, layer, nlayers };
        VkImageMemoryBarrier toSrc = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL,
            VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT,
            VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img, src };
        pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &toSrc);
        int32_t nw = mw > 1 ? mw / 2 : 1, nh = mh > 1 ? mh / 2 : 1, nd = is3d ? (md > 1 ? md / 2 : 1) : 1;
        VkImageBlit b = { { VK_IMAGE_ASPECT_COLOR_BIT, i - 1, layer, nlayers }, { { 0, 0, 0 }, { mw, mh, md } },
                          { VK_IMAGE_ASPECT_COLOR_BIT, i,     layer, nlayers }, { { 0, 0, 0 }, { nw, nh, nd } } };
        pvkCmdBlitImage(c->cb, (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                        (VkImage)img->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &b, filter);
        VkImageMemoryBarrier back = toSrc;
        back.srcAccessMask = VK_ACCESS_TRANSFER_READ_BIT; back.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        back.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL; back.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &back);
        mw = nw; mh = nh; md = nd;
    }
    VkImageMemoryBarrier fin = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)img->img,
        { VK_IMAGE_ASPECT_COLOR_BIT, 0, img->mips, 0, (!is3d && img->layers > 1) ? img->layers : 1u } };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT |
                          VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                          0, 0, NULL, 0, NULL, 1, &fin);
    *layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    return 0;
}

// The levels below level 0, after a copy into level 0 (which leaves SHADER_READ_ONLY). c: NULL in the prologue of a submission.
// Works on a copy of the description: other threads are recording with the layout that is tracked in it.
int nvmtl_vk_fill_mipmaps(nvk_cmdbuf *c, const nvk_image *img)
{
    nvmtl_prologue *p = c ? NULL : g_pre_cur;
    if (!c && !(p && p->begun)) return -1;
    nvk_image i = *img; i.layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    i.storage = 0;   // this stack copy must never enter the submission list
    if (nvmtl_vk_cmd_image_gen_mipmaps(c ? c : &p->cb, &i)) return -1;
    if (p) p->n++;
    return 0;
}

#define NVMTL_BUFFER_USAGE (VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | \
        VK_BUFFER_USAGE_INDEX_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | \
        VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | NVMTL_RT_BUFFER_USAGE)
static uint32_t g_heap_memtype_bits;
static pthread_once_t g_heap_memtype_once = PTHREAD_ONCE_INIT;
static void heap_memtype_bits_init(void)
{
    uint32_t bits = ~0u;
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, 4096, NVMTL_BUFFER_USAGE, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer b = VK_NULL_HANDLE;
    if (pvkCreateBuffer(g_dev, &bci, NULL, &b) == VK_SUCCESS) { VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, b, &mr); bits &= mr.memoryTypeBits; pvkDestroyBuffer(g_dev, b, NULL); }
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, 0, VK_IMAGE_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM, { 64, 64, 1 }, 1, 1,
        VK_SAMPLE_COUNT_1_BIT, VK_IMAGE_TILING_OPTIMAL,
        VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT,
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    VkImage im = VK_NULL_HANDLE;
    if (nvmtl_typed_CreateImage(g_dev, &ici, NULL, &im) == VK_SUCCESS) { VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, im, &mr); bits &= mr.memoryTypeBits; pvkDestroyImage(g_dev, im, NULL); }
    ici.format = VK_FORMAT_D32_SFLOAT_S8_UINT; ici.usage = NVMTL_DEPTH_USAGE; im = VK_NULL_HANDLE;
    if (nvmtl_typed_CreateImage(g_dev, &ici, NULL, &im) == VK_SUCCESS) { VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, im, &mr); bits &= mr.memoryTypeBits; pvkDestroyImage(g_dev, im, NULL); }
    g_heap_memtype_bits = bits;
    nvlog("vk: placement-heap memory types: 0x%x", bits);
}
static uint32_t heap_memtype_bits(void)
{
    pthread_once(&g_heap_memtype_once, heap_memtype_bits_init);
    return g_heap_memtype_bits;
}
static int nvmtl_vk_heap_create_body(size_t size, int host_visible, int allow_drain, nvk_heap *out);
static int nvmtl_vk_heap_create_ex(size_t size, int host_visible, int allow_drain, nvk_heap *out)
{
    const uint64_t t0 = nvmtl_perf_now();
    nvk_heap pending = {0};
    const int r = nvmtl_vk_heap_create_body(size, host_visible, allow_drain, &pending);
    if (r) memset(out, 0, sizeof *out);
    else *out = pending;
    nvmtl_perf_note(NVP_HEAP, t0, size);
    return r;
}
int nvmtl_vk_heap_create(size_t size, int host_visible, nvk_heap *out)
{
    return nvmtl_vk_heap_create_ex(size, host_visible, 1, out);
}
static int nvmtl_vk_heap_create_body(size_t size, int host_visible, int allow_drain, nvk_heap *out)
{
    if (nvmtl_vk_init()) return -1;
    memset(out, 0, sizeof *out); out->size = size; out->host_visible = host_visible;
    uint32_t bits = heap_memtype_bits();
    int mt = memtype(bits, host_visible ? (VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) : VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if (mt < 0) { nvlog("vk: no memory type serves a %s placement heap (bits 0x%x)", host_visible ? "shared" : "private", bits); return -1; }
    VkMemoryAllocateFlagsInfo mafi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, NULL, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
    VkMemoryAllocateInfo mai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &mafi, size, (uint32_t)mt };
    if (!g_has_sysmem_type && !nvmtl_vk_uma_admit(size, allow_drain)) {
        g_heap_vram_refused++;
        nvlog("vk: UMA cap (%llu MB) refused %s placement heap of %zu bytes (owned %llu MB, imported %llu MB)",
              (unsigned long long)(nvmtl_vk_uma_alloc_cap_bytes() >> 20),
              host_visible ? "shared" : "private", size,
              (unsigned long long)(nvmtl_vk_uma_owned_bytes() >> 20),
              (unsigned long long)(((uint64_t)__atomic_load_n(&g_imported_bytes, __ATOMIC_RELAXED)) >> 20));
        return -1;
    }
    VkDeviceMemory mem = VK_NULL_HANDLE;
    { uint64_t hbud = 0, hused = 0, hfree = 0; int hmeas = 0;
      int hgate = host_visible ? 0 : nvmtl_vk_vram_wall(size, &hfree, &hbud, &hused, &hmeas);
      VkResult r_ = hgate ? VK_ERROR_OUT_OF_DEVICE_MEMORY : pvkAllocateMemory(g_dev, &mai, NULL, &mem);
      if (r_ != VK_SUCCESS && !hgate && !g_has_sysmem_type) {
          nvmtl_vk_bpark_drain_all();
          if (allow_drain) {
              nvmtl_vk_rt_pool_drain();
              nvmtl_vk_async_stage_pool_drain();
              nvmtl_vk_pool_drain_empty();
              if (nvmtl_uma_reap_hook) nvmtl_uma_reap_hook();
          }
          r_ = pvkAllocateMemory(g_dev, &mai, NULL, &mem);
      }
      if (r_ == VK_SUCCESS && !host_visible) nvmtl_vk_budget_charge(size);
      if (r_ == VK_ERROR_OUT_OF_DEVICE_MEMORY && !host_visible) {
          int mt2 = -1; for (uint32_t i = 0; i < g_memp.memoryTypeCount; i++) if ((bits & (1u << i)) && !(g_memp.memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) { mt2 = (int)i; break; }
          if (mt2 >= 0) { mai.memoryTypeIndex = (uint32_t)mt2; r_ = pvkAllocateMemory(g_dev, &mai, NULL, &mem); mt = mt2;
              if (r_ == VK_SUCCESS) { g_heap_vram_refused++;
                  nvlog("vk: private placement heap of %zu bytes REFUSED VRAM (%s) -> SYSTEM MEMORY: %llu MB free, "
                        "%llu MB headroom, heapUsage %llu of budget %llu MB (%s), %llu heaps refused so far",
                        size, hgate ? "our soft gate" : "RM refused it", (unsigned long long)(hfree >> 20),
                        (unsigned long long)(NVMTL_VRAM_HEADROOM >> 20), (unsigned long long)(hused >> 20),
                        (unsigned long long)(hbud >> 20), hmeas ? "measured" : "estimated",
                        (unsigned long long)g_heap_vram_refused); } }
      }
      if (r_ != VK_SUCCESS) { nvlog("vk: vkAllocateMemory(placement heap) -> %d", r_); return -1; } }
    out->mem = mem; out->memtype = (uint32_t)mt;
    if (host_visible) {
        VkResult mapped = pvkMapMemory(g_dev, mem, 0, VK_WHOLE_SIZE, 0, &out->map);
        if (mapped != VK_SUCCESS) { pvkFreeMemory(g_dev, mem, NULL); memset(out, 0, sizeof *out); return -1; }
    }
    __atomic_add_fetch(&g_alloc_bytes, size, __ATOMIC_RELAXED);
    return 0;
}
void nvmtl_vk_heap_destroy(nvk_heap *h)
{
    if (g_state != 1 || !h || !h->mem) return;
    if (h->map && pvkUnmapMemory) { pvkUnmapMemory(g_dev, (VkDeviceMemory)h->mem); h->map = NULL; }
    pvkFreeMemory(g_dev, (VkDeviceMemory)h->mem, NULL); __atomic_sub_fetch(&g_alloc_bytes, h->size, __ATOMIC_RELAXED);
    memset(h, 0, sizeof *h);
}
static int placed_ok(const VkMemoryRequirements *mr, const nvk_heap *heap, size_t offset, const char *what)
{
    if (!(mr->memoryTypeBits & (1u << heap->memtype))) { nvlog("vk: %s cannot live in memory type %u", what, heap->memtype); return -1; }
    if (mr->alignment && (offset % mr->alignment)) { nvlog("vk: %s offset %zu breaks alignment %llu", what, offset, (unsigned long long)mr->alignment); return -1; }
    if (offset > heap->size || mr->size > heap->size - offset) { nvlog("vk: %s at %zu + %llu overruns the heap (%zu)", what, offset, (unsigned long long)mr->size, heap->size); return -1; }
    return 0;
}
int nvmtl_vk_buffer_create_placed(size_t size, nvk_heap *heap, size_t offset, nvk_buffer *out)
{
    if (nvmtl_vk_init() || !heap || !heap->mem) return -1;
    memset(out, 0, sizeof *out); out->size = size;
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, size, NVMTL_BUFFER_USAGE, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VKCK(nvmtl_opaque_CreateBuffer(g_dev, &bci, NULL, &out->buf), "vkCreateBuffer(placed)");
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, out->buf, &mr);
    if (placed_ok(&mr, heap, offset, "placed buffer")) { pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); memset(out, 0, sizeof *out); return -1; }
    if (pvkBindBufferMemory(g_dev, out->buf, (VkDeviceMemory)heap->mem, offset) != VK_SUCCESS) {
        pvkDestroyBuffer(g_dev, (VkBuffer)out->buf, NULL); memset(out, 0, sizeof *out); return -1;
    }
    out->mem = heap->mem; out->placed = 1; out->alloc = 0; out->mtype1 = (int)heap->memtype + 1;
    out->moff = offset;
    out->map = heap->map ? (char *)heap->map + offset : NULL;
    out->gpu_addr = nvmtl_vk_buffer_address(out);
    g_buf_made++;
    return 0;
}

static int nvmtl_vk_image_create_buffer_alias_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int storage, int render,
                                       const nvk_buffer *b, size_t offset, size_t row_pitch, nvk_image *out);
int nvmtl_vk_image_create_buffer_alias(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int storage, int render,
                                       const nvk_buffer *b, size_t offset, size_t row_pitch, nvk_image *out)
{
    nvk_image pending = {0};
    int result = nvmtl_vk_image_create_buffer_alias_lifetime_body(w, h, vkfmt, bpp, a8, storage, render, b, offset, row_pitch, &pending);
    if (result) { nvmtl_failed_image(&pending); memset(out, 0, sizeof *out); }
    else { nvmtl_commit_image(&pending); *out = pending; }
    return result;
}
static int nvmtl_vk_image_create_buffer_alias_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int storage, int render,
                                       const nvk_buffer *b, size_t offset, size_t row_pitch, nvk_image *out)
{
    if (nvmtl_vk_init() || !b || !b->buf || !b->mem || !w || !h) { nvlog("buffer texture: REFUSED, no buffer memory to alias (%ux%u)", w, h); return -1; }
    { uint32_t bw = 0, bh = 0, bb = 0;
      if (nvmtl_vk_format_block(vkfmt, &bw, &bh, &bb)) { nvlog("buffer texture: VkFormat %u is block-compressed; a linear alias of it is not built", vkfmt); return -1; } }
    if (!bpp) bpp = 4;
    if (row_pitch < (size_t)w * bpp || row_pitch > UINT32_MAX || row_pitch % bpp) {
        nvlog("buffer texture: bytesPerRow %zu cannot hold %u texels of %u B", row_pitch, w, bpp); return -1; }
    if (g_linmod && nvmtl_vk_vendor() == 0x10de && row_pitch % 32) {
        nvlog("buffer texture: REFUSED, bytesPerRow %zu is not a multiple of 32 B (the texture header's linear pitch unit)", row_pitch); return -1; }
    const size_t room = buftex_room(b);
    if (offset > b->size || (size_t)row_pitch * (h - 1) + (size_t)w * bpp > room - offset) {
        nvlog("buffer texture: REFUSED, %ux%u at offset %zu pitch %zu overruns the %zu-byte buffer (%zu with its spare)", w, h, offset, row_pitch, b->size, room); return -1; }
    PFN_vkGetPhysicalDeviceFormatProperties gfp = (PFN_vkGetPhysicalDeviceFormatProperties)pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceFormatProperties");
    VkFormatProperties fp; memset(&fp, 0, sizeof fp);
    if (gfp) gfp(g_pdev, (VkFormat)vkfmt, &fp);
    VkFormatFeatureFlags lf = fp.linearTilingFeatures;
    if (!(lf & VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT)) { nvlog("buffer texture: VkFormat %u cannot be sampled LINEAR (features 0x%x)", vkfmt, (unsigned)lf); return -1; }
    int wantS = storage, wantR = render;
    const uint32_t store_fmt = nvmtl_vk_storage_format(vkfmt);
    if (storage && store_fmt != vkfmt) gfp(g_pdev, (VkFormat)store_fmt, &fp);
    storage = storage && (fp.linearTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT);
    render = render && (lf & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT);
    if (wantS != storage || wantR != render)
        nvlog("buffer texture: VkFormat %u linear features 0x%x drop%s%s", vkfmt, (unsigned)lf, wantS != storage ? " ShaderWrite" : "", wantR != render ? " RenderTarget" : "");
    memset(out, 0, sizeof *out); out->w = w; out->h = h; out->mips = 1; out->fmt = vkfmt; out->bpp = bpp;
    out->storage = storage ? 1 : 0; out->mtl_type = 2; out->layers = 1; out->a8 = a8 ? 1u : 0u;
    VkSubresourceLayout pl = { 0, 0, (VkDeviceSize)row_pitch, 0, 0 };
    VkImageDrmFormatModifierExplicitCreateInfoEXT eci = { VK_STRUCTURE_TYPE_IMAGE_DRM_FORMAT_MODIFIER_EXPLICIT_CREATE_INFO_EXT, NULL,
        0 , 1, &pl };
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, g_linmod ? (void *)&eci : NULL, 0, VK_IMAGE_TYPE_2D, (VkFormat)vkfmt,
        { w, h, 1 }, 1, 1, VK_SAMPLE_COUNT_1_BIT, g_linmod ? VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT : VK_IMAGE_TILING_LINEAR,
        VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT
            | (storage ? VK_IMAGE_USAGE_STORAGE_BIT : 0)
            | (render ? (VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | (nvmtl_fbfetch_on() ? VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT : 0)) : 0),
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_PREINITIALIZED };
    // Host imports without explicit pitch can still use a matching native linear layout.
    VkExternalMemoryImageCreateInfo emi = { VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, ici.pNext, VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT };
    if (b->imported) ici.pNext = &emi;
    /* Name every format of this texture's own size that the device will carry for this tiling and
       usage, so that a view of any of them is legal. With VK_IMAGE_CREATE_EXTENDED_USAGE_BIT
       (Vulkan 1.1 core), view formats like *_SRGB that lack STORAGE_IMAGE_BIT (or COLOR_ATTACHMENT_BIT
       for R8_SRGB) stay in viewFormats while VkImageViewUsageCreateInfo strips unsupported usage bits
       per view in nvmtl_vk_view_guard. */
    uint32_t vmask = 0;
    const VkFormat *vtbl = NULL;
    const uint32_t vtbln = nvmtl_vk_view_group(bpp, &vtbl);
    VkFormat vlist[32];
    uint32_t nlist = 0;
    int need_ext_usage = (ici.usage & VK_IMAGE_USAGE_STORAGE_BIT) ? 1 : 0;
    VkImageFormatListCreateInfo fl = { VK_STRUCTURE_TYPE_IMAGE_FORMAT_LIST_CREATE_INFO, ici.pNext, 0, vlist };
    if (vtbln) {
        const VkFormatFeatureFlags full_need = nvmtl_vk_usage_features(ici.usage);
        const VkFormatFeatureFlags base_need = VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT
                                             | VK_FORMAT_FEATURE_TRANSFER_SRC_BIT
                                             | VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
        int self_listed = 0;
        for (uint32_t i = 0; i < vtbln && nlist < (uint32_t)(sizeof vlist / sizeof *vlist); i++) {
            VkFormatProperties pp; memset(&pp, 0, sizeof pp);
            if (gfp) gfp(g_pdev, vtbl[i], &pp);
            if ((pp.linearTilingFeatures & base_need) != base_need) continue;
            if (vtbl[i] == VK_FORMAT_A8_UNORM_KHR && !(pp.linearTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT)) continue;
            if ((pp.linearTilingFeatures & full_need) != full_need) need_ext_usage = 1;
            if ((uint32_t)vtbl[i] == vkfmt) self_listed = 1;
            vlist[nlist++] = vtbl[i];
            vmask |= 1u << i;
        }
        /* An image has to name its own format. If it did not survive the filter then this size
           group cannot describe it, so fall through to a single-format image rather than build a
           list the driver will reject. */
        if (!self_listed || nlist < 2) {
            if (nlist) nvlog("buffer texture: VkFormat %u stays single-format - only %u of its %u same-size format(s) are supported LINEAR for usage 0x%x%s",
                             vkfmt, nlist, vtbln, (unsigned)ici.usage, self_listed ? "" : " and its own format is not among them");
            vmask = 0; nlist = 0;
        }
    }
    if (nlist) {
        PFN_vkGetPhysicalDeviceImageFormatProperties2 gif = (PFN_vkGetPhysicalDeviceImageFormatProperties2)
            pvkGetInstanceProcAddr(g_inst, "vkGetPhysicalDeviceImageFormatProperties2");
        VkImageCreateFlags mut_flags = VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT
                                     | (need_ext_usage ? VK_IMAGE_CREATE_EXTENDED_USAGE_BIT : 0u);
        VkImageFormatListCreateInfo qfl = { VK_STRUCTURE_TYPE_IMAGE_FORMAT_LIST_CREATE_INFO, NULL, nlist, vlist };
        VkPhysicalDeviceImageDrmFormatModifierInfoEXT qmi = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_DRM_FORMAT_MODIFIER_INFO_EXT, &qfl,
            0 , VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
        VkPhysicalDeviceImageFormatInfo2 qi = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2, g_linmod ? (void *)&qmi : (void *)&qfl,
            ici.format, ici.imageType, ici.tiling, ici.usage, mut_flags };
        VkImageFormatProperties2 qo; memset(&qo, 0, sizeof qo); qo.sType = VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2;
        VkResult qr = gif ? gif(g_pdev, &qi, &qo) : VK_ERROR_EXTENSION_NOT_PRESENT;
        if (qr != VK_SUCCESS && need_ext_usage && gif) {
            /* Safe fallback for ICDs that reject EXTENDED_USAGE_BIT on DRM modifier queries:
               filter strictly by full_need without EXTENDED_USAGE_BIT. */
            const VkFormatFeatureFlags full_need = nvmtl_vk_usage_features(ici.usage);
            uint32_t flist_n = 0, fmask = 0;
            int fself = 0;
            for (uint32_t i = 0; i < vtbln && flist_n < (uint32_t)(sizeof vlist / sizeof *vlist); i++) {
                VkFormatProperties pp; memset(&pp, 0, sizeof pp);
                if (gfp) gfp(g_pdev, vtbl[i], &pp);
                if ((pp.linearTilingFeatures & full_need) != full_need) continue;
                if ((uint32_t)vtbl[i] == vkfmt) fself = 1;
                vlist[flist_n++] = vtbl[i];
                fmask |= 1u << i;
            }
            if (fself && flist_n >= 2) {
                nlist = flist_n; vmask = fmask;
                qfl.viewFormatCount = nlist;
                mut_flags = VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT;
                qi.flags = mut_flags;
                memset(&qo, 0, sizeof qo); qo.sType = VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2;
                qr = gif(g_pdev, &qi, &qo);
            }
        }
        if (qr == VK_SUCCESS) { ici.flags |= mut_flags; fl.viewFormatCount = nlist; ici.pNext = &fl; }
        else { nvlog("buffer texture: VkFormat %u stays single-format - a mutable image over its %u same-size format(s) is refused (VkResult %d%s)",
                     vkfmt, nlist, (int)qr, gif ? "" : ", no vkGetPhysicalDeviceImageFormatProperties2"); vmask = 0; nlist = 0; }
    }
    out->vfl = vmask;
    const VkFormat store_as = a8 ? VK_FORMAT_A8_UNORM_KHR : (VkFormat)store_fmt;
    if (storage && (a8 || store_fmt != vkfmt) && !nvmtl_vk_view_listed(out, store_as)) {   // it can still be read
        nvlog("buffer texture: no storage view of VkFormat %u on this device - shader writes to it are LOST", (unsigned)store_as);
        storage = 0; out->storage = 0; ici.usage &= ~(VkImageUsageFlags)VK_IMAGE_USAGE_STORAGE_BIT;
    }
    if (b->imported && !g_linmod) {
        pthread_once(&g_vk_gif2_once, nvmtl_vk_gif2_init);
        VkImageFormatListCreateInfo formats = fl;
        formats.pNext = NULL;
        VkPhysicalDeviceExternalImageFormatInfo ext = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO,
            nlist ? &formats : NULL, VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT };
        VkPhysicalDeviceImageFormatInfo2 query = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2, &ext,
            ici.format, ici.imageType, ici.tiling, ici.usage, ici.flags };
        VkExternalImageFormatProperties external = { VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES };
        VkImageFormatProperties2 props = { VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2, &external };
        if (!g_vk_gif2_fn || g_vk_gif2_fn(g_pdev, &query, &props) != VK_SUCCESS ||
            (external.externalMemoryProperties.externalMemoryFeatures &
             (VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT | VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT)) != VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT)
            return -1;
    }
    VKCK(nvmtl_opaque_CreateImage(g_dev, &ici, NULL, &out->img), "vkCreateImage(buffer texture)");
    out->layout = VK_IMAGE_LAYOUT_PREINITIALIZED;
    out->vkflags = (uint32_t)ici.flags; out->usage = (uint32_t)ici.usage;
    if (!g_linmod) {
        PFN_vkGetImageSubresourceLayout gsl = (PFN_vkGetImageSubresourceLayout)pvkGetInstanceProcAddr(g_inst, "vkGetImageSubresourceLayout");
        VkImageSubresource sr = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0 }; VkSubresourceLayout got; memset(&got, 0, sizeof got);
        if (gsl) gsl(g_dev, (VkImage)out->img, &sr, &got);
        if (!gsl || (h > 1 && got.rowPitch != row_pitch) || got.offset) {
            nvlog("buffer texture: LINEAR tiling picked pitch %llu offset %llu, the app's bytesPerRow is %zu - refused",
                  (unsigned long long)got.rowPitch, (unsigned long long)got.offset, row_pitch);
            pvkDestroyImage(g_dev, (VkImage)out->img, NULL); memset(out, 0, sizeof *out); return -1; }
    }
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, (VkImage)out->img, &mr);
    uint32_t all = g_memp.memoryTypeCount >= 32 ? 0xffffffffu : ((1u << g_memp.memoryTypeCount) - 1u);
    if (!g_linmod && (b->imported || h == 1) && mr.size > room - offset) return -1;
    size_t bind_at = b->moff + offset;
    size_t sub_off = 0u;
    if (g_linmod && mr.alignment > 1 && (bind_at % mr.alignment) != 0) {
        size_t split_bind = 0u, split_sub = 0u;
        if (nvmtl_buffer_alias_split_offset(b->moff, offset, mr.alignment, &split_bind, &split_sub) == 1) {
            pvkDestroyImage(g_dev, (VkImage)out->img, NULL);
            out->img = NULL;
            pl.offset = (VkDeviceSize)split_sub;
            VKCK(nvmtl_opaque_CreateImage(g_dev, &ici, NULL, &out->img), "vkCreateImage(buffer texture sub-offset)");
            pvkGetImageMemoryRequirements(g_dev, (VkImage)out->img, &mr);
            bind_at = split_bind;
            sub_off = split_sub;
        }
    }
    // every buffer records its memory type; a linear image need only accept that one (ANV's take types 0-1 of 0-3)
    const uint32_t need = b->mtype1 ? 1u << (b->mtype1 - 1) : all;
    const char *why = (mr.memoryTypeBits & need) != need ? "memory types" : (mr.alignment && bind_at % mr.alignment) ? "alignment" : NULL;
    if (why) {
        nvlog("buffer texture: refused on %s - image types 0x%x of 0x%x, bind at %zu (buffer %zu + %zu, sub +%zu) vs alignment %llu",
              why, mr.memoryTypeBits, all, bind_at, b->moff, offset, sub_off, (unsigned long long)mr.alignment);
        pvkDestroyImage(g_dev, (VkImage)out->img, NULL); memset(out, 0, sizeof *out); return -1; }
    if (mr.size > b->size - (offset >= sub_off ? (offset - sub_off) : 0u))
        nvlog("buffer texture: image size %llu runs %llu B past the buffer's %zu at offset %zu (sub +%zu; the tail of the last row, never addressed)",
              (unsigned long long)mr.size, (unsigned long long)(mr.size - (b->size - (offset >= sub_off ? (offset - sub_off) : 0u))), b->size, offset, sub_off);
    VKCK(pvkBindImageMemory(g_dev, (VkImage)out->img, (VkDeviceMemory)b->mem, bind_at), "vkBindImageMemory(buffer texture)");
    out->mem = b->mem; out->placed = 1; out->alloc = 0;
    if (nvmtl_vk_image_view_create_range(out, vkfmt, a8, 0, 1, 0, 1, 2, &out->view)) return -1;

    nvlog("buffer texture: %ux%u VkFormat %u pitch %zu bound at %zu (sub +%zu, %s, align %llu, size %llu, storage %d, render %d, view formats 0x%x)", w, h, vkfmt, row_pitch, bind_at, sub_off,
          g_linmod ? "DRM linear" : "LINEAR", (unsigned long long)mr.alignment, (unsigned long long)mr.size, storage, render, out->vfl);
    return 0;
}

typedef nvmtl_pool_range pool_range;
typedef struct pool_block {
    struct pool_block *next; nvk_heap heap; size_t used; uint32_t nlive;
    int vram;
    size_t dirty; VkBuffer whole;   // image blocks: the bytes below `dirty` were handed out before; a buffer over the block
    pool_range *fr; uint32_t nfr, cfr;
} pool_block;
static pool_block *g_pool;
#define NVMTL_VPOOL_BLOCK (8u << 20)
static pool_block *g_vpool;
static uint64_t g_vpool_blocks;
static pthread_mutex_t g_pool_lock = PTHREAD_MUTEX_INITIALIZER;
static size_t g_pool_align;

static size_t pool_align(void)
{
    if (g_pool_align) return g_pool_align;
    size_t a = 256;
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, 4096, NVMTL_BUFFER_USAGE, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer b = VK_NULL_HANDLE;
    if (pvkCreateBuffer(g_dev, &bci, NULL, &b) == VK_SUCCESS) {
        VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, b, &mr);
        if (mr.alignment > a) a = (size_t)mr.alignment;
        pvkDestroyBuffer(g_dev, b, NULL);
    }
    g_pool_align = a; return a;
}
static int pool_block_take(pool_block *blk, size_t len, size_t *off)
{
    for (uint32_t i = 0; i < blk->nfr; i++) {
        if (blk->fr[i].len >= len) {
            *off = blk->fr[i].off; blk->fr[i].off += len; blk->fr[i].len -= len;
            if (!blk->fr[i].len) blk->fr[i] = blk->fr[--blk->nfr];
            return 1;
        }
    }
    if (blk->used + len <= blk->heap.size) { *off = blk->used; blk->used += len; return 1; }
    return 0;
}
static void pool_block_give(pool_block *blk, size_t off, size_t len)
{
    nvmtl_pool_range_give(&blk->fr, &blk->nfr, &blk->cfr, &blk->used, blk->nlive, off, len);
}
static int vpool_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_SHARED_POOL_VRAM"); on = !(e && e[0] == '0');
        if (!on) nvlog("vk: small Shared buffers stay in the system-RAM pool (NVMTL_SHARED_POOL_VRAM=0)"); }
    return on && bar1_on() && !g_bar1_off;
}
static const char *pool_place_why(int vram)
{
    if (vram) return "VRAM through BAR1";
    if (!bar1_on()) return "system RAM BY DESIGN - Shared is system RAM on a discrete GPU (batch 56; NVMTL_SHARED_VRAM=1 opts in)";
    if (g_bar1_off) return "system RAM - BAR1 REFUSED a VRAM block for this process (see the REFUSED line above)";
    return "system RAM - this request never asked for VRAM (host_visible != 2)";
}
static int vpool_heap_create(size_t size, nvk_heap *out)
{
    static uint32_t bits;
    memset(out, 0, sizeof *out);
    if (!bits) {
        VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, 4096, NVMTL_BUFFER_USAGE, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
        VkBuffer pb = VK_NULL_HANDLE;
        if (pvkCreateBuffer(g_dev, &bci, NULL, &pb) != VK_SUCCESS) return -1;
        VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, pb, &mr); pvkDestroyBuffer(g_dev, pb, NULL);
        bits = mr.memoryTypeBits; if (!bits) return -1;
    }
    int bt = bar1_memtype(bits, size); if (bt < 0) return -1;
    VkMemoryAllocateFlagsInfo bf = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, NULL, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0 };
    VkMemoryAllocateInfo bi = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &bf, size, (uint32_t)bt };
    VkDeviceMemory bm = VK_NULL_HANDLE; void *bp = NULL;
    VkResult r1 = pvkAllocateMemory(g_dev, &bi, NULL, &bm);
    VkResult r2 = r1 == VK_SUCCESS ? pvkMapMemory(g_dev, bm, 0, VK_WHOLE_SIZE, 0, &bp) : r1;
    if (r2 != VK_SUCCESS || !bp) {
        if (r1 == VK_SUCCESS && r2 == VK_SUCCESS) pvkUnmapMemory(g_dev, bm);
        if (bm) pvkFreeMemory(g_dev, bm, NULL);
        g_bar1_off = 1;
        nvlog("buffer pool: VRAM block REFUSED (alloc %d, map %d) at %zu BAR bytes - small Shared buffers take system RAM for this process", r1, r2, g_bar1_bytes);
        return -1; }
    out->mem = bm; out->map = bp; out->size = size; out->memtype = (uint32_t)bt; out->host_visible = 1;
    __atomic_add_fetch(&g_alloc_bytes, size, __ATOMIC_RELAXED); g_bar1_bytes += size;
    return 0;
}
static size_t nvmtl_uma_next_block_bytes(uint64_t cur_blocks, size_t min_bytes, size_t max_bytes, const char *override_env)
{
    if (g_has_sysmem_type || nvmtl_vk_is_windowserver()) return max_bytes;
    if (override_env && *override_env) return max_bytes;
    size_t sz = (512u << 10);
    for (uint64_t i = 0; i < cur_blocks && sz < max_bytes; i++) sz <<= 1;
    while (sz < min_bytes && sz < max_bytes) sz <<= 1;
    if (sz > max_bytes) sz = max_bytes;
    return sz;
}
static int pool_buffer_create_in(int vram, size_t size, nvk_buffer *out)
{
    if (t_skip_suballoc_pool) return -1;
    const size_t max_blk_sz = vram ? NVMTL_VPOOL_BLOCK : nvmtl_pool_block_bytes();
    if (size > max_blk_sz) return -1;
    size_t al = pool_align(), len = (size + buftex_slack(size) + al - 1) / al * al; if (!len) len = al;
    if (len > max_blk_sz) return -1;
    pthread_mutex_lock(&g_pool_lock);
    pool_block **head = vram ? &g_vpool : &g_pool;
    pool_block *blk = *head; size_t off = 0; int got = 0;
    for (; blk; blk = blk->next) if (pool_block_take(blk, len, &off)) { got = 1; break; }
    if (!got) {
        const size_t alloc_sz = vram ? NVMTL_VPOOL_BLOCK
                                     : nvmtl_uma_next_block_bytes(g_pool_blocks, len, max_blk_sz, getenv("NVMTL_UMA_POOL_BLOCK_MB"));
        pool_block *nb = calloc(1, sizeof *nb);
        if (!nb || (vram ? vpool_heap_create(NVMTL_VPOOL_BLOCK, &nb->heap) : nvmtl_vk_heap_create_ex(alloc_sz, 1, 0, &nb->heap))) { free(nb); pthread_mutex_unlock(&g_pool_lock); return -1; }
        nb->vram = vram; nb->next = *head; *head = nb; g_pool_blocks++; if (vram) g_vpool_blocks++;
        nvlog("buffer pool: block #%llu mapped (%zu MiB, %s; %llu VRAM blocks, memory type %u); %llu pooled buffers live in %llu bytes of ranges",
              (unsigned long long)g_pool_blocks, nb->heap.size >> 20, pool_place_why(vram), (unsigned long long)g_vpool_blocks,
              nb->heap.memtype, (unsigned long long)g_pool_live, (unsigned long long)g_pool_bytes);
        blk = nb; if (!pool_block_take(blk, len, &off)) { pthread_mutex_unlock(&g_pool_lock); return -1; }
    }
    blk->nlive++; g_pool_live++; g_pool_bytes += len;
    pthread_mutex_unlock(&g_pool_lock);
    nvk_buffer pb; memset(&pb, 0, sizeof pb);
    if (nvmtl_vk_buffer_create_placed(size, &blk->heap, off, &pb)) {
        pthread_mutex_lock(&g_pool_lock); blk->nlive--; g_pool_live--; g_pool_bytes -= len; pool_block_give(blk, off, len); pthread_mutex_unlock(&g_pool_lock);
        return -1;
    }
    *out = pb; out->pool = blk; out->poff = off; out->alloc = len; out->size = size;
    if (!out->map && blk->heap.map) out->map = (uint8_t *)blk->heap.map + off;
    if (out->map && buftex_slack(size)) memset((uint8_t *)out->map + size, 0, len - size);   // a view that runs past the end shows this, not another buffer's bytes
    if ((g_buf_made & 0xFFF) == 0) nvlog("buffer census: %llu made, %llu gone, %llu live, %zu bytes allocated; pool %llu blocks, %llu pooled live, %llu bytes in ranges",
        (unsigned long long)g_buf_made, (unsigned long long)g_buf_gone, (unsigned long long)(g_buf_made - g_buf_gone), __atomic_load_n(&g_alloc_bytes, __ATOMIC_RELAXED),
        (unsigned long long)g_pool_blocks, (unsigned long long)g_pool_live, (unsigned long long)g_pool_bytes);
    return 0;
}
static int pool_buffer_create(size_t size, nvk_buffer *out) { return pool_buffer_create_in(0, size, out); }
static void pool_buffer_release(nvk_buffer *b)
{
    pool_block *blk = (pool_block *)b->pool; if (!blk) return;
    pthread_mutex_lock(&g_pool_lock);
    blk->nlive--; g_pool_live--; g_pool_bytes -= b->alloc;
    pool_block_give(blk, b->poff, b->alloc);
    if (!blk->nlive) {
        pool_block **head = blk->vram ? &g_vpool : &g_pool;
        uint32_t empties = 0; for (pool_block *p = *head; p; p = p->next) if (!p->nlive) empties++;
        if (empties > nvmtl_pool_keep_empty()) {
            pool_block **pp = head; while (*pp && *pp != blk) pp = &(*pp)->next;
            if (*pp) { *pp = blk->next; const size_t hs = blk->heap.size; const int v = blk->vram;
                nvmtl_vk_heap_destroy(&blk->heap); free(blk->fr); free(blk); g_pool_blocks--;
                if (v) { g_vpool_blocks--; g_bar1_bytes -= hs; } }
        }
    }
    pthread_mutex_unlock(&g_pool_lock);
    b->pool = NULL;
}
#define NVMTL_IPOOL_BLOCK (16u << 20)
#define NVMTL_IPOOL_MAX   (2u << 20)
#define NVMTL_IPOOL_ALIGN 65536u
static pool_block *g_ipool;
static uint64_t g_ipool_blocks, g_ipool_live, g_ipool_bytes;
static pthread_mutex_t g_ipool_lock = PTHREAD_MUTEX_INITIALIZER;
static int ipool_on(void)
{
    if (g_has_sysmem_type) return 0;
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_NO_IMGPOOL");
        on = !(e && e[0] == '1');
    }
    return on;
}
/* shortcut: 64 KiB quantum for <=2 MiB optimal UMA images, upgrade to size-class segregated slabs if sub-16 KiB texture waste ever exceeds 32 MiB */
static int ipool_image_bind(VkImage img, const VkMemoryRequirements *mr, nvk_image *out)
{
    if (t_skip_suballoc_pool || !ipool_on() || !img || !mr || !out) return -1;
    if (mr->size == 0 || mr->size > NVMTL_IPOOL_MAX || mr->alignment > NVMTL_IPOOL_ALIGN) return -1;
    const size_t len = ((size_t)mr->size + (NVMTL_IPOOL_ALIGN - 1u)) & ~(size_t)(NVMTL_IPOOL_ALIGN - 1u);
    if (!len || len > NVMTL_IPOOL_BLOCK) return -1;

    pool_block *blk = NULL;
    size_t off = 0;
    uint64_t cur_ipool_blocks = 0;
    pthread_mutex_lock(&g_ipool_lock);
    cur_ipool_blocks = g_ipool_blocks;
    for (pool_block *p = g_ipool; p; p = p->next) {
        if ((mr->memoryTypeBits & (1u << p->heap.memtype)) && pool_block_take(p, len, &off)) {
            blk = p;
            out->stale = off < p->dirty;
            if (off + len > p->dirty) p->dirty = off + len;
            blk->nlive++; g_ipool_live++; g_ipool_bytes += len;
            break;
        }
    }
    pthread_mutex_unlock(&g_ipool_lock);

    if (!blk) {
        const size_t alloc_sz = nvmtl_uma_next_block_bytes(cur_ipool_blocks, len, NVMTL_IPOOL_BLOCK, NULL);
        pool_block *nb = calloc(1, sizeof *nb);
        if (!nb) return -1;
        if (nvmtl_vk_heap_create(alloc_sz, 0, &nb->heap) != 0) {
            free(nb);
            return -1;
        }
        if (!(mr->memoryTypeBits & (1u << nb->heap.memtype)) || !pool_block_take(nb, len, &off)) {
            nvmtl_vk_heap_destroy(&nb->heap);
            free(nb->fr);
            free(nb);
            return -1;
        }
        nb->dirty = off + len;   // the kernel gives a new block out zeroed
        pthread_mutex_lock(&g_ipool_lock);
        nb->nlive = 1;
        nb->next = g_ipool;
        g_ipool = nb;
        g_ipool_blocks++; g_ipool_live++; g_ipool_bytes += len;
        blk = nb;
        pthread_mutex_unlock(&g_ipool_lock);
    }

    if (pvkBindImageMemory(g_dev, img, (VkDeviceMemory)blk->heap.mem, off) != VK_SUCCESS) {
        pthread_mutex_lock(&g_ipool_lock);
        blk->nlive--; g_ipool_live--; g_ipool_bytes -= len;
        pool_block_give(blk, off, len);
        pthread_mutex_unlock(&g_ipool_lock);
        return -1;
    }
    out->mem = blk->heap.mem;
    out->placed = 2;
    out->ipool = blk;
    out->ipoff = off;
    out->alloc = len;
    out->sysmem = 0;
    return 0;
}
static void ipool_block_free(pool_block *blk)
{
    if (blk->whole) pvkDestroyBuffer(g_dev, blk->whole, NULL);
    nvmtl_vk_heap_destroy(&blk->heap); free(blk->fr); free(blk);
}
/* The memory of an image in a shared block, as part of a buffer over that block. -1: the image has memory of its own. */
int nvmtl_vk_image_range(nvk_image *i, nvk_buffer *b, size_t *off)
{
    pool_block *blk = i && i->placed == 2 ? (pool_block *)i->ipool : NULL;
    if (!blk) return -1;
    pthread_mutex_lock(&g_ipool_lock);
    if (!blk->whole) {
        VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, blk->heap.size, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
        VkBuffer n = VK_NULL_HANDLE;
        if (pvkCreateBuffer(g_dev, &bci, NULL, &n) == VK_SUCCESS) {
            VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, n, &mr);
            if ((mr.memoryTypeBits & (1u << blk->heap.memtype)) && mr.size <= blk->heap.size
                && pvkBindBufferMemory(g_dev, n, (VkDeviceMemory)blk->heap.mem, 0) == VK_SUCCESS) blk->whole = n;
            else pvkDestroyBuffer(g_dev, n, NULL);
        }
    }
    memset(b, 0, sizeof *b); b->buf = blk->whole; b->size = blk->heap.size;
    pthread_mutex_unlock(&g_ipool_lock);
    *off = i->ipoff;
    return b->buf ? 0 : -1;
}
static void ipool_image_release(nvk_image *i)
{
    if (!i || i->placed != 2 || !i->ipool) return;
    pool_block *blk = (pool_block *)i->ipool;
    const size_t off = i->ipoff, len = i->alloc;
    i->ipool = NULL; i->ipoff = 0;
    pool_block *dead = NULL;
    pthread_mutex_lock(&g_ipool_lock);
    if (blk->nlive) blk->nlive--;
    if (g_ipool_live) g_ipool_live--;
    g_ipool_bytes = (g_ipool_bytes >= len) ? (g_ipool_bytes - len) : 0;
    pool_block_give(blk, off, len);
    if (!blk->nlive) {
        uint32_t empties = 0;
        for (pool_block *p = g_ipool; p; p = p->next) if (!p->nlive) empties++;
        if (empties > nvmtl_pool_keep_empty()) {
            pool_block **pp = &g_ipool;
            while (*pp && *pp != blk) pp = &(*pp)->next;
            if (*pp) { *pp = blk->next; dead = blk; if (g_ipool_blocks) g_ipool_blocks--; }
        }
    }
    pthread_mutex_unlock(&g_ipool_lock);
    if (dead) ipool_block_free(dead);
}
void nvmtl_vk_pool_drain_empty(void)
{
    if (g_state != 1) return;
    uint32_t drained = 0;
    size_t freed_bytes = 0;
    pthread_mutex_lock(&g_pool_lock);
    pool_block **heads[2] = { &g_pool, &g_vpool };
    for (int h = 0; h < 2; h++) {
        pool_block **pp = heads[h];
        while (*pp) {
            pool_block *blk = *pp;
            if (!blk->nlive) {
                *pp = blk->next;
                const size_t hs = blk->heap.size;
                const int v = blk->vram;
                nvmtl_vk_heap_destroy(&blk->heap);
                free(blk->fr);
                free(blk);
                g_pool_blocks--;
                if (v) { g_vpool_blocks--; g_bar1_bytes -= hs; }
                drained++;
                freed_bytes += hs;
            } else {
                pp = &blk->next;
            }
        }
    }
    pthread_mutex_unlock(&g_pool_lock);
    pool_block *idead = NULL;
    pthread_mutex_lock(&g_ipool_lock);
    pool_block **ipp = &g_ipool;
    while (*ipp) {
        pool_block *blk = *ipp;
        if (!blk->nlive) {
            *ipp = blk->next;
            blk->next = idead;
            idead = blk;
            if (g_ipool_blocks) g_ipool_blocks--;
            drained++;
            freed_bytes += blk->heap.size;
        } else {
            ipp = &blk->next;
        }
    }
    pthread_mutex_unlock(&g_ipool_lock);
    while (idead) {
        pool_block *next = idead->next;
        ipool_block_free(idead);
        idead = next;
    }
    if (drained) {
        nvlog("buffer/image pool: UMA pressure - drained %u empty pool block(s) (%zu MiB)",
              drained, freed_bytes >> 20);
    }
}

int nvmtl_vk_image_placed_fits(const nvk_image *img, size_t len)
{
    if (g_state != 1 || !img || !img->img) return 0;
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, (VkImage)img->img, &mr);
    if ((size_t)mr.size <= len) return 1;
    nvlog("vk: placed image %ux%u fmt %u needs %llu B but its range is %zu B - REFUSED (the size query answered for a different image)",
          img->w, img->h, img->fmt, (unsigned long long)mr.size, len);
    return 0;
}
/* The memory of a heap can go from one resource to the next between two dispatches, and the barrier there only empties the shader caches.
 * On Meteor Lake the lines of a compressed image stay in the L3 cache apart from those of a buffer at the same address, and written back later
 * they replace its contents. Mesa leaves an image with this flag uncompressed there. Render passes and copies are followed by a full barrier. */
static VkImageCreateFlags nvmtl_heap_image_flags(int made_for, uint32_t samples)
{
    return (made_for & NVMTL_IMAGE_STORAGE) && samples == 1 ? VK_IMAGE_CREATE_ALIAS_BIT : 0;
}
static int nvmtl_vk_image_create_typed_placed_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, uint32_t samples, nvk_heap *heap, size_t offset, nvk_image *out);
int nvmtl_vk_image_create_typed_placed(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, uint32_t samples, nvk_heap *heap, size_t offset, nvk_image *out)
{
    nvk_image pending = {0};
    int result = nvmtl_vk_image_create_typed_placed_lifetime_body(w, h, vkfmt, bpp, a8, mips, storage, mtl_type, layers, samples, heap, offset, &pending);
    if (result) { nvmtl_failed_image(&pending); memset(out, 0, sizeof *out); }
    else { nvmtl_commit_image(&pending); *out = pending; }
    return result;
}
static int nvmtl_vk_image_create_typed_placed_lifetime_body(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, uint32_t samples, nvk_heap *heap, size_t offset, nvk_image *out)
{
    if (!layers || (mtl_type < 2 && h != 1) || mtl_type > 8 || ((samples > 1) != (mtl_type == 4 || mtl_type == 8))
        || (samples > 1 && (mips != 1 || (mtl_type == 4 && layers != 1)))
        || ((mtl_type == 0 || mtl_type == 2) && layers != 1) || (mtl_type == 5 && layers != 6) || (mtl_type == 6 && layers % 6)) {
        nvlog("image_create: textureType %u with %u layer(s) is not carried", mtl_type, layers); return -1; }
    if (nvmtl_vk_init() || !heap || !heap->mem) return -1;
    if (!mips) mips = 1;
    VkFormat fmt = (VkFormat)vkfmt;
    const uint32_t own_views = (storage & NVMTL_IMAGE_OWN_VIEWS) != 0;
    const VkImageCreateFlags heap_flags = nvmtl_heap_image_flags(storage, samples);
    storage = nvmtl_vk_image_storage(storage, vkfmt, samples);
    memset(out, 0, sizeof *out); out->own_views = own_views; out->w = w; out->h = h; out->mips = mips; out->fmt = vkfmt; out->bpp = bpp ? bpp : 4;
    out->samples = samples; out->storage = storage ? 1 : 0; out->mtl_type = mtl_type; out->layers = layers; out->a8 = a8 ? 1u : 0u;
    { uint32_t bb = 0; if (nvmtl_vk_format_block(vkfmt, &out->bw, &out->bh, &bb)) { out->bpp = bb; out->storage = 0; storage = 0; } }
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, (mtl_type == 5 || mtl_type == 6) ? VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT : 0, mtl_type == 7 ? VK_IMAGE_TYPE_3D : mtl_type < 2 ? VK_IMAGE_TYPE_1D : VK_IMAGE_TYPE_2D,
        fmt, { w, h, mtl_type == 7 ? layers : 1 }, mips, mtl_type == 7 ? 1 : layers, (VkSampleCountFlagBits)samples, VK_IMAGE_TILING_OPTIMAL,
        (out->bw > 1 ? 0 : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) | VK_IMAGE_USAGE_TRANSFER_SRC_BIT |
        VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT | (storage ? VK_IMAGE_USAGE_STORAGE_BIT : 0),
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    nvmtl_own_views own;
    ici.flags |= heap_flags;
    nvmtl_vk_image_mutable(&ici, out, &own);
    VKCK(nvmtl_opaque_CreateImage(g_dev, &ici, NULL, &out->img), "vkCreateImage(placed)");
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, out->img, &mr);
    if (placed_ok(&mr, heap, offset, "placed image")) { pvkDestroyImage(g_dev, (VkImage)out->img, NULL); memset(out, 0, sizeof *out); return -1; }
    VKCK(pvkBindImageMemory(g_dev, out->img, (VkDeviceMemory)heap->mem, offset), "vkBindImageMemory(placed)");
    out->mem = heap->mem; out->placed = 1; out->alloc = 0;
    return nvmtl_vk_image_view_create_range_aspect(out, vkfmt, a8, VK_IMAGE_ASPECT_COLOR_BIT, 0, mips, 0, mtl_type == 7 ? 1 : layers, mtl_type, &out->view);
}
int nvmtl_vk_depth_create_ex_placed(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, uint32_t mtl_type, uint32_t layers, uint32_t mips, nvk_heap *heap, size_t offset, nvk_image *out)
{
    if (!heap || !heap->mem) return -1;
    nvk_image pending = {0};
    int result = nvmtl_vk_depth_create_full_lifetime_body(w, h, vkfmt, aspect, samples, mtl_type, layers, mips, heap, offset, &pending);
    if (result) { nvmtl_failed_image(&pending); memset(out, 0, sizeof *out); }
    else { nvmtl_commit_image(&pending); *out = pending; }
    return result;
}
int nvmtl_vk_buffer_size_align(size_t size, size_t *out_size, size_t *out_align)
{
    if (nvmtl_vk_init()) return -1;
    VkBufferCreateInfo bci = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, size ? size : 1, NVMTL_BUFFER_USAGE, VK_SHARING_MODE_EXCLUSIVE, 0, NULL };
    VkBuffer b = VK_NULL_HANDLE;
    VKCK(pvkCreateBuffer(g_dev, &bci, NULL, &b), "vkCreateBuffer(size query)");
    VkMemoryRequirements mr; pvkGetBufferMemoryRequirements(g_dev, b, &mr); pvkDestroyBuffer(g_dev, b, NULL);
    size_t align = (size_t)mr.alignment;
    if (align < 256u) align = 256u;
    if (g_ssbo_align > align) align = g_ssbo_align;
    *out_size = (size_t)mr.size; *out_align = align;
    return 0;
}
static int nvmtl_vk_image_size_align_uncached(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t mips, uint32_t mtl_type, uint32_t layers, uint32_t samples, int depth_attachment, int made_for, size_t *out_size, size_t *out_align)
{
    if (nvmtl_vk_init()) return -1;
    if (!mips) mips = 1;
    if (!layers) layers = 1;
    uint32_t qbw = 1, qbh = 1, qbb = 0; int compressed = nvmtl_vk_format_block(vkfmt, &qbw, &qbh, &qbb);
    const int storage = !depth_attachment && !compressed && nvmtl_vk_image_storage(made_for, vkfmt, samples);
    nvmtl_own_views own;   // the list of own views can make the image larger: the answer counts it, also where the placed image goes without
    VkImageCreateInfo ici = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, (mtl_type == 5 || mtl_type == 6) ? VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT : 0, (!depth_attachment && mtl_type == 7) ? VK_IMAGE_TYPE_3D : (!depth_attachment && mtl_type < 2) ? VK_IMAGE_TYPE_1D : VK_IMAGE_TYPE_2D,
        (VkFormat)vkfmt, { w, h, (!depth_attachment && mtl_type == 7) ? layers : 1 }, mips, mtl_type == 7 ? 1 : layers, (VkSampleCountFlagBits)samples, VK_IMAGE_TILING_OPTIMAL,
        depth_attachment ? NVMTL_DEPTH_USAGE
                         : ((compressed ? 0 : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT |
                            VK_IMAGE_USAGE_SAMPLED_BIT | (storage ? VK_IMAGE_USAGE_STORAGE_BIT : 0)),
        VK_SHARING_MODE_EXCLUSIVE, 0, NULL, VK_IMAGE_LAYOUT_UNDEFINED };
    VkImage im = VK_NULL_HANDLE;
    if (!depth_attachment) {
        ici.flags |= nvmtl_heap_image_flags(made_for, samples);
        nvk_image shape = { .mtl_type = mtl_type, .own_views = (made_for & NVMTL_IMAGE_OWN_VIEWS) != 0 };
        nvmtl_vk_image_mutable(&ici, &shape, &own);
    } else if (samples == 1 && nvmtl_vk_cube_compat(mtl_type, w, h, layers)) ici.flags |= VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT;
    VKCK(nvmtl_typed_CreateImage(g_dev, &ici, NULL, &im), "vkCreateImage(size query)");
    VkMemoryRequirements mr; pvkGetImageMemoryRequirements(g_dev, im, &mr); pvkDestroyImage(g_dev, im, NULL);
    *out_size = (size_t)mr.size; *out_align = (size_t)(mr.alignment ? mr.alignment : 256);
    return 0;
}

typedef struct {
    VkDevice dev;
    uint32_t key[9];
    size_t size, align;
    int valid;
} nvmtl_sizequery_entry;
static nvmtl_sizequery_entry nvmtl_sizequeries[256];
static unsigned nvmtl_sizequery_next;
static pthread_mutex_t nvmtl_sizequery_lock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic unsigned long g_sq_hit, g_sq_miss;
int nvmtl_vk_image_size_align(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t mips, uint32_t mtl_type, uint32_t layers, uint32_t samples, int depth_attachment, int made_for, size_t *out_size, size_t *out_align)
{
    if (nvmtl_vk_init()) return -1;
    const uint32_t key[9] = {w, h, vkfmt, mips, mtl_type, layers, samples,
                            (uint32_t)depth_attachment, (uint32_t)made_for};
    const char *disable = getenv("NVMTL_NO_SIZEQUERY_CACHE");
    const int enabled = !(disable && disable[0] && disable[0] != '0');
    if (enabled) {
        pthread_mutex_lock(&nvmtl_sizequery_lock);
        for (unsigned i = 0; i < 256; ++i) {
            const nvmtl_sizequery_entry *e = &nvmtl_sizequeries[i];
            if (e->valid && e->dev == g_dev && !memcmp(e->key, key, sizeof key)) {
                *out_size = e->size; *out_align = e->align;
                pthread_mutex_unlock(&nvmtl_sizequery_lock);
                unsigned long hn = ++g_sq_hit;
                if (!(hn & (hn - 1))) nvlog("sizequery: HIT %ux%u fmt %u -> %zu/%zu [%lu hit, %lu miss]", w, h, vkfmt, *out_size, *out_align, hn, (unsigned long)g_sq_miss);
                return 0;
            }
        }
        pthread_mutex_unlock(&nvmtl_sizequery_lock);
    }
    const int rc = nvmtl_vk_image_size_align_uncached(w, h, vkfmt, mips, mtl_type,
                      layers, samples, depth_attachment, made_for, out_size, out_align);
    unsigned long mn = ++g_sq_miss;
    if (!(mn & (mn - 1))) nvlog("sizequery: %s %ux%u fmt %u rc %d [%lu hit, %lu miss]", enabled ? "miss" : "OFF", w, h, vkfmt, rc, (unsigned long)g_sq_hit, mn);
    if (!rc && enabled) {
        pthread_mutex_lock(&nvmtl_sizequery_lock);
        nvmtl_sizequery_entry *e = &nvmtl_sizequeries[nvmtl_sizequery_next++ % 256];
        e->dev = g_dev; memcpy(e->key, key, sizeof key);
        e->size = *out_size; e->align = *out_align; e->valid = 1;
        pthread_mutex_unlock(&nvmtl_sizequery_lock);
    }
    return rc;
}

/* Texture-to-texture copy with a depth range. A 3D image keeps its depth in ->layers; a Metal copy into or out of a 3D texture names
   the plane with origin.z and the plane count with size.depth (slice must be 0). WAS: z and depth were dropped, so every plane of a
   3D destination landed on plane 0 (Factorio builds its night colour-grading LUT, a 16x16x16 3D texture, from sixteen 16x16 copies). */
static int nvmtl_copy_full_barrier(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_COPY_FULL_BARRIER"); on = (e && e[0] == '1') ? 1 : 0; }
    return on;
}
int nvmtl_vk_cmd_copy_image_rects(nvk_cmdbuf *c, nvk_image *src, nvk_image *dst, const nvk_rect *rects, uint32_t nrects)
{
    if (!c || !c->cb || !src || !dst || !src->img || !dst->img || !rects || !nrects
        || src->fmt != dst->fmt
        || (src->samples ? src->samples : 1) != (dst->samples ? dst->samples : 1)) {
        nvlog("copy_image_rects: incompatible images or empty rect list");
        return -1;
    }
    const uint32_t maxW = src->w < dst->w ? src->w : dst->w;
    const uint32_t maxH = src->h < dst->h ? src->h : dst->h;
    const VkImageAspectFlags aspects = nvmtl_barrier_aspect(src);
    VkImageCopy regions[NVMTL_DIRTY_MAX];
    uint32_t count = 0;
    for (uint32_t i = 0; i < nrects && count < NVMTL_DIRTY_MAX; i++) {
        int32_t rx = rects[i].x, ry = rects[i].y;
        int64_t rx1 = (int64_t)rx + rects[i].w, ry1 = (int64_t)ry + rects[i].h;
        if (rx < 0) rx = 0; if (ry < 0) ry = 0;
        if (rx1 > (int64_t)maxW) rx1 = (int64_t)maxW;
        if (ry1 > (int64_t)maxH) ry1 = (int64_t)maxH;
        if (rx1 <= rx || ry1 <= ry) continue;
        regions[count++] = (VkImageCopy){
            { aspects, 0, 0, 1 }, { rx, ry, 0 },
            { aspects, 0, 0, 1 }, { rx, ry, 0 },
            { (uint32_t)(rx1 - rx), (uint32_t)(ry1 - ry), 1 }
        };
    }
    if (!count) return 0;
    if (nvmtl_local_storage(src) || nvmtl_local_storage(dst) || nvmtl_copy_full_barrier() || src->img == dst->img || src->samples > 1 || dst->samples > 1) {
        nvmtl_vk_cmd_barrier(c);
        img_to(c, src, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_READ_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        img_to(c, dst, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        pvkCmdCopyImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                        (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, count, regions);
        img_to(c, dst, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
               VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
        nvmtl_vk_cmd_barrier(c);
        return 0;
    }
    const VkImageSubresourceRange sr = { aspects, 0, src->mips ? src->mips : 1, 0, src->layers ? src->layers : 1 };
    const VkImageSubresourceRange dr = { nvmtl_barrier_aspect(dst), 0, dst->mips ? dst->mips : 1, 0, dst->layers ? dst->layers : 1 };
    VkPipelineStageFlags preSrcStage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
                                     | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
                                     | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
                                     | VK_PIPELINE_STAGE_TRANSFER_BIT;
    VkAccessFlags srcAccess = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    VkAccessFlags dstPrevAccess = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT
                                | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    if (aspects & (VK_IMAGE_ASPECT_DEPTH_BIT | VK_IMAGE_ASPECT_STENCIL_BIT)) {
        preSrcStage |= VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
        srcAccess |= VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
        dstPrevAccess |= VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
    }
    VkImageMemoryBarrier pre[2] = {
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, srcAccess, VK_ACCESS_TRANSFER_READ_BIT,
          (VkImageLayout)src->layout, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)src->img, sr },
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, dstPrevAccess, VK_ACCESS_TRANSFER_WRITE_BIT,
          (VkImageLayout)dst->layout, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)dst->img, dr }
    };
    pvkCmdPipelineBarrier(c->cb, preSrcStage, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 2, pre);
    src->layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    dst->layout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    pvkCmdCopyImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                    (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, count, regions);
    VkImageMemoryBarrier post = {
        VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)dst->img, dr
    };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                          0, 0, NULL, 0, NULL, 1, &post);
    dst->layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    return 0;
}
int nvmtl_vk_cmd_copy_image_sub3(nvk_cmdbuf *c, nvk_image *src, uint32_t sl, uint32_t ss, uint32_t sx, uint32_t sy, uint32_t sz,
                                 nvk_image *dst, uint32_t dl, uint32_t ds, uint32_t dx, uint32_t dy, uint32_t dz,
                                 uint32_t w, uint32_t h, uint32_t depth)
{
    if (!depth) depth = 1;
    const int s3 = src && src->mtl_type == 7, d3 = dst && dst->mtl_type == 7;
    /* A format view shares its root's image, so the two images of a legal Metal copy may differ in format. Vulkan
     * copies the bits between colour formats of one texel size. */
    if (!c || !src || !dst || !w || !h
        || (src->fmt != dst->fmt && !g_copy_aspect_override && (src->bpp != dst->bpp || nvmtl_barrier_aspect(src) != VK_IMAGE_ASPECT_COLOR_BIT
                                     || nvmtl_barrier_aspect(dst) != VK_IMAGE_ASPECT_COLOR_BIT))
        || (src->samples ? src->samples : 1) != (dst->samples ? dst->samples : 1)
        || ss >= (src->layers ? src->layers : 1) || ds >= (dst->layers ? dst->layers : 1)
        || sl >= (src->mips ? src->mips : 1) || dl >= (dst->mips ? dst->mips : 1)) {
        nvlog("copy_image_sub: incompatible format/sample count or invalid subresource");
        return -1;
    }
    uint32_t dw = w, dh = h;
    if (!nvmtl_region_fit(src, sl, sx, sy, &w, &h) || !nvmtl_region_fit(dst, dl, dx, dy, &dw, &dh)) {
        nvlog("copy_image_sub: region outside selected mip extent");
        return -1;
    }
    {   /* planes: a 3D image has nvmtl_lvl(layers, level) of them; a 2D image only plane 0 */
        const uint32_t sd = s3 ? nvmtl_lvl(src->layers ? src->layers : 1, sl) : 1u, dd = d3 ? nvmtl_lvl(dst->layers ? dst->layers : 1, dl) : 1u;
        if ((s3 ? (sz > sd || depth > sd - sz) : (sz != 0 || (!d3 && depth != 1)))
            || (d3 ? (dz > dd || depth > dd - dz) : (dz != 0 || (!s3 && depth != 1)))
            || (!s3 && depth > (src->layers ? src->layers : 1) - ss) || (!d3 && depth > (dst->layers ? dst->layers : 1) - ds)) {
            nvlog("copy_image_sub: depth range z %u/%u +%u is outside the 3D extent (%u / %u planes)", sz, dz, depth, sd, dd);
            return -1;
        }
    }

    // One VkImageCopy extent cannot end at two different partial blocks.
    if ((w != dw || h != dh) && src->bw > 1 && dst->bw > 1) {
        if (src->bw != dst->bw || src->bh != dst->bh || src->bpp != dst->bpp) return -1;
        const size_t bytes = (size_t)nvmtl_blocks(w, src->bw) * nvmtl_blocks(h, src->bh) * src->bpp;
        nvmtl_address_page *stage = c->bc_stage;
        if (!stage || stage->buffer.size < bytes) {
            stage = calloc(1, sizeof *stage);
            if (!stage || nvmtl_vk_buffer_create(bytes, 0, &stage->buffer)) { free(stage); return -1; }
            stage->next = c->bc_stage;
            c->bc_stage = stage;
        }
        for (uint32_t z = 0; z < depth; ++z) {
            nvmtl_vk_cmd_barrier(c); // finish the previous read of this staging plane
            if (nvmtl_vk_cmd_copy_image_to_buffer_level_layer(c, src, sx, sy, w, h, &stage->buffer, 0, 0, sl, (s3 ? sz : ss) + z) ||
                nvmtl_vk_cmd_copy_buffer_to_image_level_layer(c, &stage->buffer, 0, 0, dst, dx, dy, dw, dh, dl, (d3 ? dz : ds) + z)) return -1;
        }
        return 0;
    }
    if (dw < w) w = dw;
    if (dh < h) h = dh;
    const VkImageAspectFlags aspects = nvmtl_barrier_aspect(src);
    const VkImageAspectFlags copied = g_copy_aspect_override ? (VkImageAspectFlags)g_copy_aspect_override : aspects;
    if (copied & ~(aspects & (g_copy_aspect_override ? nvmtl_barrier_aspect(dst) : ~0u))) { nvlog("copy_image_sub: one image lacks the aspect"); return -1; }
    VkImageCopy regions[2]; uint32_t count = 0;
    for (VkImageAspectFlags aspect = VK_IMAGE_ASPECT_COLOR_BIT;
         aspect <= VK_IMAGE_ASPECT_STENCIL_BIT; aspect <<= 1) {
        if (!(copied & aspect)) continue;
        /* Vulkan: a 3D image uses base layer 0 / layer count 1 and offset.z; a 2D side of a 2D<->3D copy carries the plane count as its layerCount */
        regions[count++] = (VkImageCopy){ { aspect, sl, s3 ? 0u : ss, s3 ? 1u : (d3 ? depth : 1u) }, { (int32_t)sx, (int32_t)sy, s3 ? (int32_t)sz : 0 },
                                         { aspect, dl, d3 ? 0u : ds, d3 ? 1u : (s3 ? depth : 1u) }, { (int32_t)dx, (int32_t)dy, d3 ? (int32_t)dz : 0 },
                                         { w, h, depth } };
    }
    if (src->img == dst->img) {
        // img_to transitions the whole image, including both disjoint copy regions.
        nvmtl_vk_cmd_barrier(c);
        img_to(c, src, VK_IMAGE_LAYOUT_GENERAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT,
               VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        pvkCmdCopyImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_GENERAL,
                        (VkImage)dst->img, VK_IMAGE_LAYOUT_GENERAL, count, regions);
        img_to(c, src, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT,
               VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
        if (!nvmtl_ms_depth(src) && !nvmtl_local_storage(src)) dst->layout = src->layout;
        return 0;
    }
    if (nvmtl_local_storage(src) || nvmtl_local_storage(dst) || nvmtl_copy_full_barrier() || src->samples > 1 || dst->samples > 1) {
        nvmtl_vk_cmd_barrier(c);
        img_to(c, src, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_READ_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        img_to(c, dst, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        pvkCmdCopyImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                        (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, count, regions);
        img_to(c, dst, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
               VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
        nvmtl_vk_cmd_barrier(c);
        return 0;
    }
    const VkImageSubresourceRange sr = { aspects, 0, src->mips ? src->mips : 1, 0, nvmtl_vk_view_layers_of(src) };
    const VkImageSubresourceRange dr = { nvmtl_barrier_aspect(dst), 0, dst->mips ? dst->mips : 1, 0, nvmtl_vk_view_layers_of(dst) };
    VkPipelineStageFlags preSrcStage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
                                     | VK_PIPELINE_STAGE_VERTEX_SHADER_BIT
                                     | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
                                     | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
                                     | VK_PIPELINE_STAGE_TRANSFER_BIT;
    VkAccessFlags srcAccess = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    VkAccessFlags dstPrevAccess = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT
                                | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    if (aspects & (VK_IMAGE_ASPECT_DEPTH_BIT | VK_IMAGE_ASPECT_STENCIL_BIT)) {
        preSrcStage |= VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
        srcAccess |= VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
        dstPrevAccess |= VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
    }
    VkImageMemoryBarrier pre[2] = {
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, srcAccess, VK_ACCESS_TRANSFER_READ_BIT,
          (VkImageLayout)src->layout, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)src->img, sr },
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, dstPrevAccess, VK_ACCESS_TRANSFER_WRITE_BIT,
          (VkImageLayout)dst->layout, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)dst->img, dr }
    };
    pvkCmdPipelineBarrier(c->cb, preSrcStage, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 2, pre);
    src->layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    dst->layout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    pvkCmdCopyImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                    (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, count, regions);
    VkImageMemoryBarrier post = {
        VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)dst->img, dr
    };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                          0, 0, NULL, 0, NULL, 1, &post);
    dst->layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    return 0;
}
int nvmtl_vk_srgb_format(uint32_t fmt)
{
    switch (fmt) {
    case VK_FORMAT_R8_SRGB: case VK_FORMAT_R8G8_SRGB: case VK_FORMAT_R8G8B8A8_SRGB: case VK_FORMAT_B8G8R8A8_SRGB:
    case VK_FORMAT_A8B8G8R8_SRGB_PACK32: return 1;
    default: return 0;
    }
}
int nvmtl_vk_cmd_blit_image_2d(nvk_cmdbuf *c, nvk_image *src, nvk_image *dst, uint32_t w, uint32_t h)
{
    if (!c || !src || !dst || !src->img || !dst->img || !w || !h || w > src->w || h > src->h || w > dst->w || h > dst->h
        || (src->samples ? src->samples : 1) > 1 || (dst->samples ? dst->samples : 1) > 1) {
        nvlog("blit_image_2d: refused (%ux%u, VkFormat %u -> %u)", w, h, src ? src->fmt : 0, dst ? dst->fmt : 0);
        return -1;
    }
    const VkImageBlit r = { { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { { 0, 0, 0 }, { (int32_t)w, (int32_t)h, 1 } },
                            { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { { 0, 0, 0 }, { (int32_t)w, (int32_t)h, 1 } } };
    nvmtl_vk_cmd_barrier(c);
    img_to(c, src, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_READ_BIT,
           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
    img_to(c, dst, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
    pvkCmdBlitImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                    (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &r, VK_FILTER_NEAREST);
    img_to(c, dst, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
           VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
    nvmtl_vk_cmd_barrier(c);
    return 0;
}
int nvmtl_vk_cmd_blit_image_scaled_rect(nvk_cmdbuf *c, nvk_image *src, uint32_t sx0, uint32_t sy0, uint32_t sx1, uint32_t sy1,
                                        nvk_image *dst, uint32_t dx0, uint32_t dy0, uint32_t dx1, uint32_t dy1)
{
    if (!c || !c->cb || !src || !dst || !src->img || !dst->img
        || sx1 <= sx0 || sy1 <= sy0 || dx1 <= dx0 || dy1 <= dy0
        || sx1 > src->w || sy1 > src->h || dx1 > dst->w || dy1 > dst->h
        || (src->samples ? src->samples : 1) > 1 || (dst->samples ? dst->samples : 1) > 1)
        return -1;
    const VkImageBlit r = {
        { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { { (int32_t)sx0, (int32_t)sy0, 0 }, { (int32_t)sx1, (int32_t)sy1, 1 } },
        { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { { (int32_t)dx0, (int32_t)dy0, 0 }, { (int32_t)dx1, (int32_t)dy1, 1 } }
    };
    if (nvmtl_local_storage(src) || nvmtl_local_storage(dst) || nvmtl_copy_full_barrier() || src->img == dst->img) {
        nvmtl_vk_cmd_barrier(c);
        img_to(c, src, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_READ_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        img_to(c, dst, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
               VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
        pvkCmdBlitImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                        (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &r, VK_FILTER_LINEAR);
        img_to(c, src, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT, VK_ACCESS_SHADER_READ_BIT,
               VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
        img_to(c, dst, VK_IMAGE_LAYOUT_GENERAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT,
               VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
        nvmtl_vk_cmd_barrier(c);
        return 0;
    }
    const VkImageSubresourceRange sr = { VK_IMAGE_ASPECT_COLOR_BIT, 0, src->mips ? src->mips : 1, 0, src->layers ? src->layers : 1 };
    const VkImageSubresourceRange dr = { VK_IMAGE_ASPECT_COLOR_BIT, 0, dst->mips ? dst->mips : 1, 0, dst->layers ? dst->layers : 1 };
    const VkPipelineStageFlags preSrcStage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
                                           | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
                                           | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
                                           | VK_PIPELINE_STAGE_TRANSFER_BIT;
    const VkAccessFlags srcAccess = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    const VkAccessFlags dstPrevAccess = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_SHADER_READ_BIT
                                      | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    VkImageMemoryBarrier pre[2] = {
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, srcAccess, VK_ACCESS_TRANSFER_READ_BIT,
          (VkImageLayout)src->layout, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)src->img, sr },
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, dstPrevAccess, VK_ACCESS_TRANSFER_WRITE_BIT,
          (VkImageLayout)dst->layout, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)dst->img, dr }
    };
    pvkCmdPipelineBarrier(c->cb, preSrcStage, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 2, pre);
    src->layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    dst->layout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    pvkCmdBlitImage(c->cb, (VkImage)src->img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                    (VkImage)dst->img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &r, VK_FILTER_LINEAR);
    VkImageMemoryBarrier post[2] = {
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_READ_BIT,
          VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
          VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)src->img, sr },
        { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT,
          VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT,
          VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL,
          VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, (VkImage)dst->img, dr }
    };
    pvkCmdPipelineBarrier(c->cb, VK_PIPELINE_STAGE_TRANSFER_BIT,
                          VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
                        | VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                          0, 0, NULL, 0, NULL, 2, post);
    src->layout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    dst->layout = VK_IMAGE_LAYOUT_GENERAL;
    return 0;
}
int nvmtl_vk_cmd_blit_image_scaled(nvk_cmdbuf *c, nvk_image *src, uint32_t sw, uint32_t sh, nvk_image *dst, uint32_t dw, uint32_t dh)
{
    return nvmtl_vk_cmd_blit_image_scaled_rect(c, src, 0u, 0u, sw, sh, dst, 0u, 0u, dw, dh);
}
int nvmtl_vk_cmd_copy_image_sub(nvk_cmdbuf *c, nvk_image *src, uint32_t sl, uint32_t ss, uint32_t sx, uint32_t sy,
                                nvk_image *dst, uint32_t dl, uint32_t ds, uint32_t dx, uint32_t dy, uint32_t w, uint32_t h)
{
    return nvmtl_vk_cmd_copy_image_sub3(c, src, sl, ss, sx, sy, 0, dst, dl, ds, dx, dy, 0, w, h, 1);
}
int nvmtl_vk_image_view_create_range(nvk_image *img, uint32_t vkfmt, int a8, uint32_t baseLevel, uint32_t levelCount,
                                     uint32_t baseLayer, uint32_t layerCount, uint32_t mtl_view_type, void **out_view)
{
    nvk_image format_image = {.fmt = vkfmt};
    return nvmtl_vk_image_view_create_range_aspect(img, vkfmt, a8, nvmtl_copy_aspect(&format_image), baseLevel, levelCount, baseLayer, layerCount, mtl_view_type, out_view);
}
int nvmtl_vk_image_view_create_range_aspect(nvk_image *img, uint32_t vkfmt, int a8, uint32_t aspect, uint32_t baseLevel, uint32_t levelCount,
                                     uint32_t baseLayer, uint32_t layerCount, uint32_t mtl_view_type, void **out_view)
{
    if (!img || !out_view || nvmtl_vk_init()) return -1;
    if (a8 && img->fmt == VK_FORMAT_A8_UNORM_KHR) { vkfmt = img->fmt; a8 = 0; }
    nvk_image format_image = {.fmt = vkfmt};
    if (!aspect || (aspect & ~nvmtl_barrier_aspect(&format_image))) return -1;
    const uint32_t mips = img->mips ? img->mips : 1, layers = nvmtl_vk_slices(img, baseLevel);
    if (baseLevel >= mips || baseLayer >= layers) return -1;
    if (!levelCount) levelCount = mips - baseLevel;
    if (!layerCount) layerCount = layers - baseLayer;
    if (levelCount > mips - baseLevel) { nvlog("image_view_create(range): levels [%u,%u) is outside the %u level(s)", baseLevel, baseLevel + levelCount, mips); return -1; }
    if (layerCount > layers - baseLayer) { nvlog("image_view_create(range): slices [%u,%u) is outside the %u slice(s)", baseLayer, baseLayer + layerCount, layers); return -1; }
    VkImageViewType vt;
    switch (mtl_view_type) {
        case 0: vt = VK_IMAGE_VIEW_TYPE_1D; break;
        case 1: vt = VK_IMAGE_VIEW_TYPE_1D_ARRAY; break;
        case 2: vt = VK_IMAGE_VIEW_TYPE_2D; if (layerCount != 1) { nvlog("image_view_create(range): a 2D view of %u slices", layerCount); return -1; } break;
        case 3: vt = VK_IMAGE_VIEW_TYPE_2D_ARRAY; break;
        case 4: vt = VK_IMAGE_VIEW_TYPE_2D; if ((img->mtl_type != 4 && img->mtl_type != 8) || layerCount != 1 || baseLevel != 0 || levelCount != 1) { nvlog("image_view_create(range): a multisample view of a %u-typed image / %u slices", img->mtl_type, layerCount); return -1; } break;
        case 8: vt = VK_IMAGE_VIEW_TYPE_2D_ARRAY; if (img->mtl_type != 8 || baseLevel != 0 || levelCount != 1) return -1; break;
        case 5: vt = VK_IMAGE_VIEW_TYPE_CUBE; if (layerCount != 6) { nvlog("image_view_create(range): a cube view of %u slices", layerCount); return -1; } break;
        case 6: vt = VK_IMAGE_VIEW_TYPE_CUBE_ARRAY; if (layerCount % 6) { nvlog("image_view_create(range): a cube-array view of %u slices", layerCount); return -1; } break;
        case 7: vt = VK_IMAGE_VIEW_TYPE_3D; if (img->mtl_type != 7 || baseLayer) { nvlog("image_view_create(range): a 3D view of a non-3D image or from slice %u", baseLayer); return -1; } layerCount = 1; break;
        default: nvlog("image_view_create(range): view textureType %u is not carried", mtl_view_type); return -1;
    }
    VkComponentMapping swz = a8 ? (VkComponentMapping){ VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_ZERO, VK_COMPONENT_SWIZZLE_R }
                                : (VkComponentMapping){ 0, 0, 0, 0 };
    VkImageViewCreateInfo vci = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, (VkImage)img->img, vt, (VkFormat)vkfmt, swz,
        { (VkImageAspectFlags)aspect, baseLevel, levelCount, baseLayer, layerCount } };
    VkImageViewUsageCreateInfo uci;
    int vg = nvmtl_vk_view_guard(img, vkfmt, a8, vci.viewType, vci.subresourceRange.levelCount, &uci, "image_view_create(range)");
    if (vg < 0) return -1;
    if (vg > 0) vci.pNext = &uci;
    VkImageView v = VK_NULL_HANDLE;
    VKCK(pvkCreateImageView(g_dev, &vci, NULL, &v), "vkCreateImageView(range)");
    *out_view = v;
    return 0;
}

static void nvmtl_destroy_pipe_once(VkPipeline *seen, uint32_t *nseen, uint32_t cap, VkPipeline h)
{
    if (!h) return;
    for (uint32_t i = 0; i < *nseen; i++) if (seen[i] == h) return;
    if (*nseen < cap) seen[(*nseen)++] = h;
    pvkDestroyPipeline(g_dev, h, NULL);
}
void nvmtl_vk_pipeline_destroy(nvk_pipeline *p)
{
    if (!p || !g_dev) return;
    VkPipeline seen[64]; uint32_t nseen = 0;
    os_unfair_lock *variant_lock = nvmtl_variant_lock(p);
    os_unfair_lock_lock(variant_lock);
    for (uint32_t i = 0; i < p->nvar; i++) nvmtl_destroy_pipe_once(seen, &nseen, 64, (VkPipeline)p->var[i].pipe);
    free(p->var); p->var = NULL; p->nvar = p->capvar = 0;
    os_unfair_lock_unlock(variant_lock);
    nvmtl_destroy_pipe_once(seen, &nseen, 64, (VkPipeline)p->pipe);
    pthread_mutex_lock(&g_ag_lock);
    nvk_pipeline *safe[3]; memcpy(safe, p->ag_safe, sizeof safe); memset(p->ag_safe, 0, sizeof p->ag_safe);
    pthread_mutex_unlock(&g_ag_lock);
    for (int i = 0; i < 3; i++) if (safe[i]) { nvmtl_vk_pipeline_destroy(safe[i]); free(safe[i]); }
    VkRenderPass deadSrpStack[32]; VkRenderPass *deadSrp = deadSrpStack; uint32_t ndeadSrp = 0, capDeadSrp = 32;
    pthread_mutex_lock(&g_rpv_lock);
    if (!p->shared_rp) {
        for (uint32_t i = 1; i < 4; i++) if (p->rpv[i] && p->rpv[i] != p->rp) pvkDestroyRenderPass(g_dev, (VkRenderPass)p->rpv[i], NULL);
        for (uint32_t i = 0; i < p->nrpx; i++) if (p->rpx[i] && p->rpx[i] != p->rp) pvkDestroyRenderPass(g_dev, (VkRenderPass)p->rpx[i], NULL);
    }
    free(p->rpx); free(p->rpxk); p->rpx = NULL; p->rpxk = NULL; p->nrpx = p->crpx = 0;
    if (p->shape_identity) {
        uint32_t w = 0;
        for (uint32_t i = 0; i < g_nsrp; i++) {
            if (g_srp[i].identity == p->shape_identity) {
                if (g_srp[i].rp) {
                    if (ndeadSrp == capDeadSrp) {
                        uint32_t nc = capDeadSrp * 2;
                        VkRenderPass *grown = (deadSrp == deadSrpStack) ? (VkRenderPass *)malloc(nc * sizeof *grown) : (VkRenderPass *)realloc(deadSrp, nc * sizeof *grown);
                        if (grown) { if (deadSrp == deadSrpStack) memcpy(grown, deadSrpStack, ndeadSrp * sizeof *grown); deadSrp = grown; capDeadSrp = nc; }
                    }
                    if (ndeadSrp < capDeadSrp) deadSrp[ndeadSrp++] = (VkRenderPass)g_srp[i].rp;
                    else pvkDestroyRenderPass(g_dev, (VkRenderPass)g_srp[i].rp, NULL);
                }
            } else g_srp[w++] = g_srp[i];
        }
        g_nsrp = w;
    }
    pthread_mutex_unlock(&g_rpv_lock);
    for (uint32_t i = 0; i < ndeadSrp; i++) { nvmtl_fb_cache_invalidate_rp(deadSrp[i]); pvkDestroyRenderPass(g_dev, deadSrp[i], NULL); }
    if (deadSrp != deadSrpStack) free(deadSrp);
    if (p->rp && !p->shared_rp) { nvmtl_fb_cache_invalidate_rp((VkRenderPass)p->rp); pvkDestroyRenderPass(g_dev, (VkRenderPass)p->rp, NULL); }
    if (p->mod) pvkDestroyShaderModule(g_dev, (VkShaderModule)p->mod, NULL);
    if (p->layout && !p->shared_layout) pvkDestroyPipelineLayout(g_dev, (VkPipelineLayout)p->layout, NULL);
    free(p->ag_src);
    memset(p, 0, sizeof *p);
    static _Atomic unsigned long long freed;
    const unsigned long long k = atomic_fetch_add(&freed, 1) + 1;
    if (!(k & (k - 1))) nvlog("psofree: %llu pipeline state(s) freed after their last command buffer completed", k);
}

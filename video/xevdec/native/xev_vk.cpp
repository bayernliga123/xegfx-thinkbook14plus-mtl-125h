/* SPDX-License-Identifier: MIT
 * Vulkan Video decode runtime over Mesa ANV. See xev_vk.h for the contract. */
#include "xev_vk.h"
#include <algorithm>
#include <dlfcn.h>
#include <immintrin.h>
#include <mutex>
#include <new>
#include <stdlib.h>
#include <string.h>

namespace {

#define INSTANCE_FNS(X) \
    X(DestroyInstance) X(EnumeratePhysicalDevices) X(EnumerateDeviceExtensionProperties) X(CreateDevice) \
    X(GetDeviceProcAddr) X(GetPhysicalDeviceProperties) X(GetPhysicalDeviceFeatures2) \
    X(GetPhysicalDeviceQueueFamilyProperties2) X(GetPhysicalDeviceMemoryProperties) \
    X(GetPhysicalDeviceVideoCapabilitiesKHR) X(GetPhysicalDeviceVideoFormatPropertiesKHR)
#define DEVICE_FNS(X) \
    X(DestroyDevice) X(DeviceWaitIdle) X(GetDeviceQueue) X(QueueSubmit2) X(CreateSemaphore) X(DestroySemaphore) \
    X(WaitSemaphores) X(GetSemaphoreCounterValue) X(CreateCommandPool) X(DestroyCommandPool) \
    X(AllocateCommandBuffers) X(BeginCommandBuffer) X(EndCommandBuffer) X(CreateFence) X(DestroyFence) \
    X(WaitForFences) X(CreateImage) X(DestroyImage) X(GetImageMemoryRequirements) X(BindImageMemory) \
    X(CreateImageView) X(DestroyImageView) X(CreateBuffer) X(DestroyBuffer) X(GetBufferMemoryRequirements) \
    X(BindBufferMemory) X(AllocateMemory) X(FreeMemory) X(MapMemory) X(InvalidateMappedMemoryRanges) \
    X(CmdPipelineBarrier2) X(CmdCopyImageToBuffer) X(CreateVideoSessionKHR) X(DestroyVideoSessionKHR) \
    X(GetVideoSessionMemoryRequirementsKHR) X(BindVideoSessionMemoryKHR) X(CmdBeginVideoCodingKHR) \
    X(CmdControlVideoCodingKHR) X(CmdDecodeVideoKHR) X(CmdEndVideoCodingKHR)

/* a zeroed Vulkan structure with its type set */
template <class T> T vks(VkStructureType type, const void *next = nullptr) {
    T s{};
    s.sType = type;
    s.pNext = (decltype(s.pNext))next;
    return s;
}

struct Fns {
#define DECL(n) PFN_vk##n n;
    INSTANCE_FNS(DECL) DEVICE_FNS(DECL)
#undef DECL
};

struct Dev {
    AVHWDeviceContext ctx;      /* first: AVHWDeviceContext* is the Dev* */
    AVVulkanDeviceContext hw;
    void *lib;
    Fns vk;
    const char *exts[16];
    int nbExts;
    std::mutex *queueMtx;
    uint32_t queueBase[64];
    uint32_t families[64], nbFamilies;
    uint32_t decodeFamily, xferFamily, initFamily;
    VkVideoCodecOperationFlagsKHR decodeOps;
    VkPhysicalDeviceMemoryProperties mem;

    ~Dev() {
        if (hw.act_dev && vk.DestroyDevice) {
            vk.DeviceWaitIdle(hw.act_dev);
            vk.DestroyDevice(hw.act_dev, nullptr);
        }
        if (hw.inst && vk.DestroyInstance) vk.DestroyInstance(hw.inst, nullptr);
        if (lib) dlclose(lib);
        delete[] queueMtx;
    }
};

int averr(VkResult r) {
    if (r == VK_SUCCESS) return 0;
    return r == VK_ERROR_OUT_OF_HOST_MEMORY || r == VK_ERROR_OUT_OF_DEVICE_MEMORY ? AVERROR(ENOMEM) : AVERROR_EXTERNAL;
}

template <class T> T alignUp(T v, T a) { return (v + a - 1) / a * a; }

/* The video engine does not snoop CPU caches here, even for HOST_COHERENT memory. */
void flushCache(const void *p, size_t len) {
    _mm_mfence();
    for (uintptr_t a = (uintptr_t)p & ~(uintptr_t)63; a < (uintptr_t)p + len; a += 64) _mm_clflush((const void *)a);
    _mm_mfence();
}

uint32_t findMemory(const Dev *d, uint32_t bits, VkMemoryPropertyFlags want) {
    for (uint32_t i = 0; i < d->mem.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (d->mem.memoryTypes[i].propertyFlags & want) == want) return i;
    return UINT32_MAX;
}

void lockQueue(AVHWDeviceContext *c, uint32_t family, uint32_t index) {
    Dev *d = reinterpret_cast<Dev *>(c);
    d->queueMtx[d->queueBase[family] + index].lock();
}
void unlockQueue(AVHWDeviceContext *c, uint32_t family, uint32_t index) {
    Dev *d = reinterpret_cast<Dev *>(c);
    d->queueMtx[d->queueBase[family] + index].unlock();
}

int submit(Dev *d, uint32_t family, VkCommandBuffer cmd, const VkSemaphoreSubmitInfo *wait, uint32_t nbWait,
           const VkSemaphoreSubmitInfo *signal, uint32_t nbSignal, VkFence fence) {
    VkQueue queue;
    d->vk.GetDeviceQueue(d->hw.act_dev, family, 0, &queue);
    auto cb = vks<VkCommandBufferSubmitInfo>(VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO);
    cb.commandBuffer = cmd;
    auto si = vks<VkSubmitInfo2>(VK_STRUCTURE_TYPE_SUBMIT_INFO_2);
    si.waitSemaphoreInfoCount = nbWait;
    si.pWaitSemaphoreInfos = wait;
    si.commandBufferInfoCount = 1;
    si.pCommandBufferInfos = &cb;
    si.signalSemaphoreInfoCount = nbSignal;
    si.pSignalSemaphoreInfos = signal;
    lockQueue(&d->ctx, family, 0);
    VkResult r = d->vk.QueueSubmit2(queue, 1, &si, fence);
    unlockQueue(&d->ctx, family, 0);
    return averr(r);
}

VkSemaphoreSubmitInfo semInfo(VkSemaphore s, uint64_t value) {
    auto i = vks<VkSemaphoreSubmitInfo>(VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO);
    i.semaphore = s;
    i.value = value;
    i.stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
    return i;
}

int waitValue(Dev *d, VkSemaphore s, uint64_t value) {
    auto w = vks<VkSemaphoreWaitInfo>(VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO);
    w.semaphoreCount = 1;
    w.pSemaphores = &s;
    w.pValues = &value;
    return averr(d->vk.WaitSemaphores(d->hw.act_dev, &w, UINT64_MAX));
}

VkImageMemoryBarrier2 imageBarrier(const AVVkFrame &f, VkImageLayout to, VkPipelineStageFlags2 stage,
                                   VkAccessFlags2 access) {
    auto b = vks<VkImageMemoryBarrier2>(VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2);
    b.srcStageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;  /* chains with the semaphore wait */
    b.srcAccessMask = f.layout[0] == VK_IMAGE_LAYOUT_UNDEFINED ? 0 : VK_ACCESS_2_MEMORY_WRITE_BIT;
    b.dstStageMask = stage;
    b.dstAccessMask = access;
    b.oldLayout = f.layout[0];
    b.newLayout = to;
    b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    b.image = f.img[0];
    b.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    return b;
}

void barriers(Dev *d, VkCommandBuffer cmd, const VkImageMemoryBarrier2 *b, uint32_t n) {
    auto dep = vks<VkDependencyInfo>(VK_STRUCTURE_TYPE_DEPENDENCY_INFO);
    dep.imageMemoryBarrierCount = n;
    dep.pImageMemoryBarriers = b;
    d->vk.CmdPipelineBarrier2(cmd, &dep);
}

/* ---- device ---- */

int initDevice(Dev *d) {
    const char *env = getenv("XEGFX_VK_LIB");
    if (env && env[0]) d->lib = dlopen(env, RTLD_NOW | RTLD_LOCAL);
    if (!d->lib) d->lib = dlopen("/Library/GPUBundles/nvmtl/libvulkan_intel.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!d->lib) return AVERROR(ENOSYS);
    auto gipa = (PFN_vkGetInstanceProcAddr)dlsym(d->lib, "vkGetInstanceProcAddr");
    if (!gipa) gipa = (PFN_vkGetInstanceProcAddr)dlsym(d->lib, "vk_icdGetInstanceProcAddr");
    if (!gipa) return AVERROR(ENOSYS);
    d->hw.get_proc_addr = gipa;
    auto createInstance = (PFN_vkCreateInstance)gipa(nullptr, "vkCreateInstance");
    if (!createInstance) return AVERROR(ENOSYS);
    auto app = vks<VkApplicationInfo>(VK_STRUCTURE_TYPE_APPLICATION_INFO);
    app.apiVersion = VK_API_VERSION_1_3;
    auto ici = vks<VkInstanceCreateInfo>(VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO);
    ici.pApplicationInfo = &app;
    VkResult r = createInstance(&ici, nullptr, &d->hw.inst);
    if (r != VK_SUCCESS) return averr(r);
#define LOAD(n) if (!(d->vk.n = (PFN_vk##n)gipa(d->hw.inst, "vk" #n))) return AVERROR(ENOSYS);
    INSTANCE_FNS(LOAD)
#undef LOAD

    VkPhysicalDevice phys[8];
    uint32_t nbPhys = 8;
    r = d->vk.EnumeratePhysicalDevices(d->hw.inst, &nbPhys, phys);
    if (r != VK_SUCCESS && r != VK_INCOMPLETE) return averr(r);

    VkQueueFamilyProperties2 qf[64];
    VkQueueFamilyVideoPropertiesKHR video[64];
    uint32_t nbQf = 0;
    bool found = false;
    for (uint32_t p = 0; p < nbPhys && !found; p++) {
        nbQf = 64;
        for (int i = 0; i < 64; i++) {
            video[i] = vks<VkQueueFamilyVideoPropertiesKHR>(VK_STRUCTURE_TYPE_QUEUE_FAMILY_VIDEO_PROPERTIES_KHR);
            qf[i] = vks<VkQueueFamilyProperties2>(VK_STRUCTURE_TYPE_QUEUE_FAMILY_PROPERTIES_2, &video[i]);
        }
        d->vk.GetPhysicalDeviceQueueFamilyProperties2(phys[p], &nbQf, qf);
        for (uint32_t i = 0; i < nbQf; i++)
            if (qf[i].queueFamilyProperties.queueFlags & VK_QUEUE_VIDEO_DECODE_BIT_KHR) {
                found = true;
                d->hw.phys_dev = phys[p];
                d->decodeFamily = i;
                d->decodeOps = video[i].videoCodecOperations;
                break;
            }
    }
    if (!found) return AVERROR(ENOSYS);
    d->vk.GetPhysicalDeviceMemoryProperties(d->hw.phys_dev, &d->mem);

    static const char *const wanted[] = {
        VK_KHR_VIDEO_QUEUE_EXTENSION_NAME, VK_KHR_VIDEO_DECODE_QUEUE_EXTENSION_NAME,
        VK_KHR_VIDEO_MAINTENANCE_1_EXTENSION_NAME, VK_KHR_VIDEO_MAINTENANCE_2_EXTENSION_NAME,
        VK_KHR_VIDEO_DECODE_H264_EXTENSION_NAME, VK_KHR_VIDEO_DECODE_H265_EXTENSION_NAME,
        VK_KHR_VIDEO_DECODE_AV1_EXTENSION_NAME, VK_KHR_VIDEO_DECODE_VP9_EXTENSION_NAME,
        VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME, VK_EXT_GLOBAL_PRIORITY_EXTENSION_NAME};
    uint32_t nbAvail = 0;
    r = d->vk.EnumerateDeviceExtensionProperties(d->hw.phys_dev, nullptr, &nbAvail, nullptr);
    if (r != VK_SUCCESS) return averr(r);
    VkExtensionProperties *avail = new (std::nothrow) VkExtensionProperties[nbAvail];
    if (!avail) return AVERROR(ENOMEM);
    r = d->vk.EnumerateDeviceExtensionProperties(d->hw.phys_dev, nullptr, &nbAvail, avail);
    bool lowPrio = false;
    for (const char *w : wanted)
        for (uint32_t i = 0; r == VK_SUCCESS && i < nbAvail; i++)
            if (!strcmp(avail[i].extensionName, w)) {
                d->exts[d->nbExts++] = w;
                lowPrio |= !strcmp(w, VK_EXT_GLOBAL_PRIORITY_EXTENSION_NAME);
                break;
            }
    delete[] avail;
    if (r != VK_SUCCESS) return averr(r);
    /* the first four are required */
    if (d->nbExts < 4 || strcmp(d->exts[3], wanted[3])) return AVERROR(ENOSYS);

    auto vp9 = vks<VkPhysicalDeviceVideoDecodeVP9FeaturesKHR>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_DECODE_VP9_FEATURES_KHR);
    auto m2 = vks<VkPhysicalDeviceVideoMaintenance2FeaturesKHR>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_MAINTENANCE_2_FEATURES_KHR, &vp9);
    auto m1 = vks<VkPhysicalDeviceVideoMaintenance1FeaturesKHR>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_MAINTENANCE_1_FEATURES_KHR, &m2);
    auto f13 = vks<VkPhysicalDeviceVulkan13Features>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES, &m1);
    auto f12 = vks<VkPhysicalDeviceVulkan12Features>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &f13);
    auto f11 = vks<VkPhysicalDeviceVulkan11Features>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &f12);
    auto f = vks<VkPhysicalDeviceFeatures2>(VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &f11);
    d->vk.GetPhysicalDeviceFeatures2(d->hw.phys_dev, &f);
    if (!f13.synchronization2 || !f12.timelineSemaphore || !m1.videoMaintenance1 || !m2.videoMaintenance2)
        return AVERROR(ENOSYS);
    /* enable only what is used */
    VkBool32 ycbcr = f11.samplerYcbcrConversion;
    f.features = {};
    f11 = vks<VkPhysicalDeviceVulkan11Features>(f11.sType, &f12);
    f11.samplerYcbcrConversion = ycbcr;
    f12 = vks<VkPhysicalDeviceVulkan12Features>(f12.sType, &f13);
    f12.timelineSemaphore = VK_TRUE;
    f13 = vks<VkPhysicalDeviceVulkan13Features>(f13.sType, &m1);
    f13.synchronization2 = VK_TRUE;

    float prio[64];
    for (float &v : prio) v = 1.0f;
    auto low = vks<VkDeviceQueueGlobalPriorityCreateInfoKHR>(VK_STRUCTURE_TYPE_DEVICE_QUEUE_GLOBAL_PRIORITY_CREATE_INFO_KHR);
    low.globalPriority = VK_QUEUE_GLOBAL_PRIORITY_LOW_KHR;
    VkDeviceQueueCreateInfo qci[64];
    uint32_t nbMtx = 0;
    int xferBits = 1000;
    d->initFamily = UINT32_MAX;
    for (uint32_t i = 0; i < nbQf; i++) {
        VkQueueFlags flags = qf[i].queueFamilyProperties.queueFlags;
        uint32_t count = std::min(qf[i].queueFamilyProperties.queueCount, 64u);
        if (!count || !(flags & (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT | VK_QUEUE_TRANSFER_BIT |
                                 VK_QUEUE_VIDEO_DECODE_BIT_KHR | VK_QUEUE_VIDEO_ENCODE_BIT_KHR)))
            continue;
        if (flags & (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT)) {
            flags |= VK_QUEUE_TRANSFER_BIT;
            if (d->initFamily == UINT32_MAX) d->initFamily = i;
        }
        if ((flags & VK_QUEUE_TRANSFER_BIT) && __builtin_popcount(flags) < xferBits) {
            xferBits = __builtin_popcount(flags);
            d->xferFamily = i;
        }
        qci[d->nbFamilies] = {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, lowPrio ? &low : nullptr, 0, i, count, prio};
        d->families[d->nbFamilies++] = i;
        d->queueBase[i] = nbMtx;
        nbMtx += count;
        d->hw.qf[d->hw.nb_qf++] = {(int)i, (int)count, (VkQueueFlagBits)flags,
                                   (VkVideoCodecOperationFlagBitsKHR)video[i].videoCodecOperations};
    }
    if (xferBits == 1000 || d->initFamily == UINT32_MAX) return AVERROR(ENOSYS);
    d->queueMtx = new (std::nothrow) std::mutex[nbMtx];
    if (!d->queueMtx) return AVERROR(ENOMEM);

    auto dci = vks<VkDeviceCreateInfo>(VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f);
    dci.queueCreateInfoCount = d->nbFamilies;
    dci.pQueueCreateInfos = qci;
    dci.enabledExtensionCount = d->nbExts;
    dci.ppEnabledExtensionNames = d->exts;
    r = d->vk.CreateDevice(d->hw.phys_dev, &dci, nullptr, &d->hw.act_dev);
    if (r != VK_SUCCESS) {
        d->hw.act_dev = VK_NULL_HANDLE;
        return averr(r);
    }
#define LOAD(n) if (!(d->vk.n = (PFN_vk##n)d->vk.GetDeviceProcAddr(d->hw.act_dev, "vk" #n))) return AVERROR(ENOSYS);
    DEVICE_FNS(LOAD)
#undef LOAD
    d->hw.enabled_dev_extensions = d->exts;
    d->hw.nb_enabled_dev_extensions = d->nbExts;
    d->hw.lock_queue = lockQueue;
    d->hw.unlock_queue = unlockQueue;
    d->ctx.hwctx = &d->hw;
    return 0;
}

/* ---- picture pool ---- */

struct Profile {
    union {
        VkVideoDecodeH264ProfileInfoKHR h264;
        VkVideoDecodeH265ProfileInfoKHR h265;
        VkVideoDecodeAV1ProfileInfoKHR av1;
        VkVideoDecodeVP9ProfileInfoKHR vp9;
    } codec;
    VkVideoProfileInfoKHR info;
    VkVideoProfileListInfoKHR list;
    /* the structures point into this object */
    void link() {
        info.pNext = &codec;
        list = {VK_STRUCTURE_TYPE_VIDEO_PROFILE_LIST_INFO_KHR, nullptr, 1, &info};
    }
};

struct Pool;
struct Pic {
    AVVkFrame vkf;              /* first: AVVkFrame* is the Pic* */
    std::mutex mtx;
    VkDeviceMemory mem;
    VkImageView view;
    Pool *pool;
    AVBufferRef *frames;        /* held while the picture is out */
    Pic *next;
};

struct Pool {
    AVHWFramesContext fc;       /* first: the frames AVBufferRef's data */
    AVVulkanFramesContext vkfc;
    Dev *dev;
    Profile prof;
    std::mutex mtx;
    Pic *idle;
    bool retired;
};

void destroyPic(Dev *d, Pic *p) {
    VkDevice dev = d->hw.act_dev;
    if (p->vkf.sem[0]) {
        if (p->vkf.sem_value[0]) waitValue(d, p->vkf.sem[0], p->vkf.sem_value[0]);
        d->vk.DestroySemaphore(dev, p->vkf.sem[0], nullptr);
    }
    if (p->view) d->vk.DestroyImageView(dev, p->view, nullptr);
    if (p->vkf.img[0]) d->vk.DestroyImage(dev, p->vkf.img[0], nullptr);
    if (p->mem) d->vk.FreeMemory(dev, p->mem, nullptr);
    delete p;
}

/* A new image must leave UNDEFINED on a graphics or compute queue: ANV sets up the compression metadata in that
 * transition, which the video queue cannot do (garbage output and GPU hangs). */
int initLayout(Dev *d, AVVkFrame &f) {
    VkDevice dev = d->hw.act_dev;
    auto pi = vks<VkCommandPoolCreateInfo>(VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO);
    pi.queueFamilyIndex = d->initFamily;
    VkCommandPool pool;
    VkResult r = d->vk.CreateCommandPool(dev, &pi, nullptr, &pool);
    if (r != VK_SUCCESS) return averr(r);
    VkCommandBufferAllocateInfo ai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, pool,
                                      VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
    VkCommandBuffer cmd;
    auto bi = vks<VkCommandBufferBeginInfo>(VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO);
    int e = averr(d->vk.AllocateCommandBuffers(dev, &ai, &cmd));
    if (!e) e = averr(d->vk.BeginCommandBuffer(cmd, &bi));
    if (!e) {
        VkImageMemoryBarrier2 bar = imageBarrier(f, VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR,
                                                 VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, VK_ACCESS_2_MEMORY_WRITE_BIT);
        barriers(d, cmd, &bar, 1);
        e = averr(d->vk.EndCommandBuffer(cmd));
    }
    if (!e) {
        VkSemaphoreSubmitInfo signal = semInfo(f.sem[0], 1);
        e = submit(d, d->initFamily, cmd, nullptr, 0, &signal, 1, VK_NULL_HANDLE);
    }
    if (!e) {
        f.sem_value[0] = 1;
        f.layout[0] = VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR;
        e = waitValue(d, f.sem[0], 1);  /* the command pool goes away; happens once per image */
    }
    d->vk.DestroyCommandPool(dev, pool, nullptr);
    return e;
}

Pic *createPic(Pool *pool) {
    Dev *d = pool->dev;
    VkDevice dev = d->hw.act_dev;
    Pic *p = new (std::nothrow) Pic();
    if (!p) return nullptr;
    p->pool = pool;
    p->vkf.queue_family[0] = VK_QUEUE_FAMILY_IGNORED;

    auto ci = vks<VkImageCreateInfo>(VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, &pool->prof.list);
    ci.imageType = VK_IMAGE_TYPE_2D;
    ci.format = pool->vkfc.format[0];
    ci.extent = {(uint32_t)pool->fc.width, (uint32_t)pool->fc.height, 1};
    ci.mipLevels = ci.arrayLayers = 1;
    ci.samples = VK_SAMPLE_COUNT_1_BIT;
    ci.tiling = VK_IMAGE_TILING_OPTIMAL;
    ci.usage = pool->vkfc.usage;
    if (d->nbFamilies > 1) {
        ci.sharingMode = VK_SHARING_MODE_CONCURRENT;
        ci.queueFamilyIndexCount = d->nbFamilies;
        ci.pQueueFamilyIndices = d->families;
    }
    if (d->vk.CreateImage(dev, &ci, nullptr, &p->vkf.img[0]) != VK_SUCCESS) {
        p->vkf.img[0] = VK_NULL_HANDLE;
        destroyPic(d, p);
        return nullptr;
    }
    VkMemoryRequirements req;
    d->vk.GetImageMemoryRequirements(dev, p->vkf.img[0], &req);
    auto ded = vks<VkMemoryDedicatedAllocateInfo>(VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO);
    ded.image = p->vkf.img[0];
    VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &ded, req.size,
                               findMemory(d, req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)};
    VkSemaphoreTypeCreateInfo type = {VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO, nullptr, VK_SEMAPHORE_TYPE_TIMELINE, 0};
    auto sci = vks<VkSemaphoreCreateInfo>(VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &type);
    auto vci = vks<VkImageViewCreateInfo>(VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO);
    vci.image = p->vkf.img[0];
    vci.viewType = VK_IMAGE_VIEW_TYPE_2D;
    vci.format = ci.format;
    vci.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    if (ai.memoryTypeIndex == UINT32_MAX ||
        d->vk.AllocateMemory(dev, &ai, nullptr, &p->mem) != VK_SUCCESS ||
        d->vk.BindImageMemory(dev, p->vkf.img[0], p->mem, 0) != VK_SUCCESS ||
        d->vk.CreateImageView(dev, &vci, nullptr, &p->view) != VK_SUCCESS ||
        d->vk.CreateSemaphore(dev, &sci, nullptr, &p->vkf.sem[0]) != VK_SUCCESS || initLayout(d, p->vkf)) {
        destroyPic(d, p);
        return nullptr;
    }
    return p;
}

void lockFrame(AVHWFramesContext *, AVVkFrame *f) { reinterpret_cast<Pic *>(f)->mtx.lock(); }
void unlockFrame(AVHWFramesContext *, AVVkFrame *f) { reinterpret_cast<Pic *>(f)->mtx.unlock(); }

void freeIdle(Pool *pool) {
    Pic *list;
    {
        std::lock_guard<std::mutex> l(pool->mtx);
        list = pool->idle;
        pool->idle = nullptr;
    }
    while (list) {
        Pic *next = list->next;
        destroyPic(pool->dev, list);
        list = next;
    }
}

/* Last reference to the frames context: no picture is out any more. */
void freePool(void *opaque, uint8_t *) {
    Pool *pool = (Pool *)opaque;
    freeIdle(pool);
    AVBufferRef *dev = pool->fc.device_ref;
    delete pool;
    av_buffer_unref(&dev);
}

void releasePic(void *opaque, uint8_t *) {
    Pic *p = (Pic *)opaque;
    Pool *pool = p->pool;
    AVBufferRef *frames = p->frames;
    p->frames = nullptr;
    bool retired;
    {
        std::lock_guard<std::mutex> l(pool->mtx);
        retired = pool->retired;
        if (!retired) {
            p->next = pool->idle;
            pool->idle = p;
        }
    }
    if (retired) destroyPic(pool->dev, p);
    av_buffer_unref(&frames);
}

/* ---- runtime ---- */

constexpr int kSlots = 4, kMaxBits = 32, kMaxRefs = 17, kMaxSessionMem = 128;

struct Bits : XevBits {
    VkDeviceMemory mem;
    size_t cap;
    uint64_t ready;     /* value of done_ after which the GPU no longer reads it */
    bool held;
};

class VkRuntime final : public XevVk {
public:
    AVBufferRef *devRef_ = nullptr;
    Dev *d_ = nullptr;

    VkCommandPool cmdPool_ = VK_NULL_HANDLE;
    VkCommandBuffer cmd_[kSlots] = {};
    VkSemaphore done_ = VK_NULL_HANDLE;     /* timeline; also orders decodes, the session has state */
    uint64_t submitted_ = 0, slotValue_[kSlots] = {};

    XevSeq seq_ = {};
    Profile prof_ = {};
    VkVideoCapabilitiesKHR caps_ = {};
    VkVideoSessionKHR session_ = VK_NULL_HANDLE;
    VkDeviceMemory sessionMem_[kMaxSessionMem] = {};
    uint32_t nbSessionMem_ = 0;
    bool needReset_ = true;

    AVBufferRef *frames_ = nullptr;         /* current pool */
    Bits *bits_[kMaxBits] = {};
    int nbBits_ = 0;

    int init() {
        auto pi = vks<VkCommandPoolCreateInfo>(VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO);
        pi.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        pi.queueFamilyIndex = d_->decodeFamily;
        VkResult r = d_->vk.CreateCommandPool(dev(), &pi, nullptr, &cmdPool_);
        if (r != VK_SUCCESS) return averr(r);
        VkCommandBufferAllocateInfo ai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, cmdPool_,
                                          VK_COMMAND_BUFFER_LEVEL_PRIMARY, kSlots};
        r = d_->vk.AllocateCommandBuffers(dev(), &ai, cmd_);
        if (r != VK_SUCCESS) return averr(r);
        VkSemaphoreTypeCreateInfo type = {VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO, nullptr, VK_SEMAPHORE_TYPE_TIMELINE, 0};
        auto sci = vks<VkSemaphoreCreateInfo>(VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &type);
        return averr(d_->vk.CreateSemaphore(dev(), &sci, nullptr, &done_));
    }

    ~VkRuntime() override {
        if (done_ && submitted_) waitValue(d_, done_, submitted_);
        retirePool();
        destroySession();
        for (int i = 0; i < nbBits_; i++) destroyBits(bits_[i]);
        if (done_) d_->vk.DestroySemaphore(dev(), done_, nullptr);
        if (cmdPool_) d_->vk.DestroyCommandPool(dev(), cmdPool_, nullptr);
        av_buffer_unref(&devRef_);
    }

    VkDevice dev() const { return d_->hw.act_dev; }

    void retirePool() {
        if (!frames_) return;
        Pool *pool = (Pool *)frames_->data;
        {
            std::lock_guard<std::mutex> l(pool->mtx);
            pool->retired = true;
        }
        freeIdle(pool);
        av_buffer_unref(&frames_);
    }

    void destroySession() {
        if (session_) d_->vk.DestroyVideoSessionKHR(dev(), session_, nullptr);
        session_ = VK_NULL_HANDLE;
        for (uint32_t i = 0; i < nbSessionMem_; i++) d_->vk.FreeMemory(dev(), sessionMem_[i], nullptr);
        nbSessionMem_ = 0;
    }

    int configure(const XevSeq &s) override {
        if (s.bitDepth != 8 && s.bitDepth != 10) return AVERROR(ENOSYS);
        if (!(d_->decodeOps & s.op)) return AVERROR(ENOSYS);
        if (session_ && s.op == seq_.op && s.stdProfile == seq_.stdProfile && s.bitDepth == seq_.bitDepth &&
            s.interlaced == seq_.interlaced) {
            /* the session is made with the GPU's maximum size and slot count, so anything allowed fits */
            if (!fits(s, caps_)) return AVERROR(ENOSYS);
            seq_ = s;
            return 0;
        }

        Profile p = {};
        auto h264 = vks<VkVideoDecodeH264CapabilitiesKHR>(VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_CAPABILITIES_KHR);
        auto h265 = vks<VkVideoDecodeH265CapabilitiesKHR>(VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_CAPABILITIES_KHR);
        auto av1 = vks<VkVideoDecodeAV1CapabilitiesKHR>(VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_CAPABILITIES_KHR);
        auto vp9 = vks<VkVideoDecodeVP9CapabilitiesKHR>(VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_CAPABILITIES_KHR);
        void *codecCaps;
        const char *stdName;
        uint32_t stdVersion;
#define STD(C) stdName = VK_STD_VULKAN_VIDEO_CODEC_##C##_EXTENSION_NAME, stdVersion = VK_STD_VULKAN_VIDEO_CODEC_##C##_SPEC_VERSION
        switch (s.op) {
        case VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR:
            p.codec.h264 = {VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_PROFILE_INFO_KHR, nullptr,
                            (StdVideoH264ProfileIdc)s.stdProfile,
                            s.interlaced ? VK_VIDEO_DECODE_H264_PICTURE_LAYOUT_INTERLACED_INTERLEAVED_LINES_BIT_KHR
                                         : VK_VIDEO_DECODE_H264_PICTURE_LAYOUT_PROGRESSIVE_KHR};
            codecCaps = &h264;
            STD(H264_DECODE);
            break;
        case VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR:
            p.codec.h265 = {VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_PROFILE_INFO_KHR, nullptr,
                            (StdVideoH265ProfileIdc)s.stdProfile};
            codecCaps = &h265;
            STD(H265_DECODE);
            break;
        case VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR:
            /* film grain would need a second output image; this GPU generation has none anyway */
            p.codec.av1 = {VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_PROFILE_INFO_KHR, nullptr,
                           (StdVideoAV1Profile)s.stdProfile, VK_FALSE};
            codecCaps = &av1;
            STD(AV1_DECODE);
            break;
        case VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR:
            p.codec.vp9 = {VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_PROFILE_INFO_KHR, nullptr,
                           (StdVideoVP9Profile)s.stdProfile};
            codecCaps = &vp9;
            STD(VP9_DECODE);
            break;
        default:
            return AVERROR(ENOSYS);
        }
#undef STD
        p.info = vks<VkVideoProfileInfoKHR>(VK_STRUCTURE_TYPE_VIDEO_PROFILE_INFO_KHR);
        p.info.videoCodecOperation = s.op;
        p.info.chromaSubsampling = VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR;
        p.info.lumaBitDepth = p.info.chromaBitDepth =
            s.bitDepth == 8 ? VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR : VK_VIDEO_COMPONENT_BIT_DEPTH_10_BIT_KHR;
        p.link();

        auto dec = vks<VkVideoDecodeCapabilitiesKHR>(VK_STRUCTURE_TYPE_VIDEO_DECODE_CAPABILITIES_KHR, codecCaps);
        auto caps = vks<VkVideoCapabilitiesKHR>(VK_STRUCTURE_TYPE_VIDEO_CAPABILITIES_KHR, &dec);
        VkResult r = d_->vk.GetPhysicalDeviceVideoCapabilitiesKHR(d_->hw.phys_dev, &p.info, &caps);
        if (r != VK_SUCCESS)
            return r == VK_ERROR_OUT_OF_HOST_MEMORY ? AVERROR(ENOMEM) : AVERROR(ENOSYS);
        if (!(dec.flags & VK_VIDEO_DECODE_CAPABILITY_DPB_AND_OUTPUT_COINCIDE_BIT_KHR) ||
            !(caps.flags & VK_VIDEO_CAPABILITY_SEPARATE_REFERENCE_IMAGES_BIT_KHR) || !fits(s, caps) ||
            caps.minBitstreamBufferSizeAlignment > 4096)
            return AVERROR(ENOSYS);

        VkFormat format = formatFor(s.bitDepth);
        VkPhysicalDeviceVideoFormatInfoKHR fi = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_FORMAT_INFO_KHR, &p.list,
                                                 kUsage};
        VkVideoFormatPropertiesKHR props[8];
        for (auto &pr : props) pr = vks<VkVideoFormatPropertiesKHR>(VK_STRUCTURE_TYPE_VIDEO_FORMAT_PROPERTIES_KHR);
        uint32_t nb = 8;
        r = d_->vk.GetPhysicalDeviceVideoFormatPropertiesKHR(d_->hw.phys_dev, &fi, &nb, props);
        bool ok = false;
        for (uint32_t i = 0; (r == VK_SUCCESS || r == VK_INCOMPLETE) && i < nb; i++) ok |= props[i].format == format;
        if (!ok) return AVERROR(ENOSYS);

        VkExtensionProperties std = {};
        strcpy(std.extensionName, stdName);
        std.specVersion = stdVersion;

        if (submitted_) {
            int e = waitValue(d_, done_, submitted_);
            if (e < 0) return e;
        }
        destroySession();
        auto ci = vks<VkVideoSessionCreateInfoKHR>(VK_STRUCTURE_TYPE_VIDEO_SESSION_CREATE_INFO_KHR);
        ci.queueFamilyIndex = d_->decodeFamily;
        ci.flags = VK_VIDEO_SESSION_CREATE_INLINE_SESSION_PARAMETERS_BIT_KHR;
        ci.pVideoProfile = &p.info;
        ci.pictureFormat = ci.referencePictureFormat = format;
        ci.maxCodedExtent = caps.maxCodedExtent;
        ci.maxDpbSlots = caps.maxDpbSlots;
        ci.maxActiveReferencePictures = caps.maxActiveReferencePictures;
        ci.pStdHeaderVersion = &std;
        r = d_->vk.CreateVideoSessionKHR(dev(), &ci, nullptr, &session_);
        if (r != VK_SUCCESS) {
            session_ = VK_NULL_HANDLE;
            return averr(r);
        }
        int e = bindSession();
        if (e < 0) {
            destroySession();
            return e;
        }
        seq_ = s;
        prof_ = p;
        prof_.link();
        caps_ = caps;
        caps_.pNext = nullptr;
        needReset_ = true;
        return 0;
    }

    static constexpr VkImageUsageFlags kUsage = VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR |
                                                VK_IMAGE_USAGE_VIDEO_DECODE_DPB_BIT_KHR |
                                                VK_IMAGE_USAGE_TRANSFER_SRC_BIT;

    static VkFormat formatFor(uint32_t depth) {
        return depth == 8 ? VK_FORMAT_G8_B8R8_2PLANE_420_UNORM : VK_FORMAT_G10X6_B10X6R10X6_2PLANE_420_UNORM_3PACK16;
    }

    static bool fits(const XevSeq &s, const VkVideoCapabilitiesKHR &c) {
        // No lower bound: pictures are padded up to minCodedExtent (16x16 HEVC is legal, the GPU minimum is 64x64).
        return s.width <= c.maxCodedExtent.width && s.height <= c.maxCodedExtent.height && s.dpbSlots <= c.maxDpbSlots;
    }

    int bindSession() {
        uint32_t nb = 0;
        VkResult r = d_->vk.GetVideoSessionMemoryRequirementsKHR(dev(), session_, &nb, nullptr);
        if (r != VK_SUCCESS) return averr(r);
        if (nb > kMaxSessionMem) return AVERROR(ENOSYS);
        VkVideoSessionMemoryRequirementsKHR req[kMaxSessionMem];
        for (uint32_t i = 0; i < nb; i++) req[i] = vks<VkVideoSessionMemoryRequirementsKHR>(VK_STRUCTURE_TYPE_VIDEO_SESSION_MEMORY_REQUIREMENTS_KHR);
        r = d_->vk.GetVideoSessionMemoryRequirementsKHR(dev(), session_, &nb, req);
        if (r != VK_SUCCESS) return averr(r);
        VkBindVideoSessionMemoryInfoKHR bind[kMaxSessionMem];
        for (uint32_t i = 0; i < nb; i++) {
            const VkMemoryRequirements &m = req[i].memoryRequirements;
            VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, nullptr, m.size,
                                       findMemory(d_, m.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)};
            if (ai.memoryTypeIndex == UINT32_MAX) ai.memoryTypeIndex = findMemory(d_, m.memoryTypeBits, 0);
            r = d_->vk.AllocateMemory(dev(), &ai, nullptr, &sessionMem_[nbSessionMem_]);
            if (r != VK_SUCCESS) return averr(r);
            bind[i] = {VK_STRUCTURE_TYPE_BIND_VIDEO_SESSION_MEMORY_INFO_KHR, nullptr, req[i].memoryBindIndex,
                       sessionMem_[nbSessionMem_++], 0, m.size};
        }
        return averr(d_->vk.BindVideoSessionMemoryKHR(dev(), session_, nb, bind));
    }

    AVBufferRef *acquirePicture(uint32_t width, uint32_t height) override {
        if (!session_) return nullptr;
        const VkExtent2D &g = caps_.pictureAccessGranularity, &min = caps_.minCodedExtent, &max = caps_.maxCodedExtent;
        if (width > max.width || height > max.height) return nullptr;
        width = alignUp(std::max(width, min.width), std::max(g.width, 2u));
        height = alignUp(std::max(height, min.height), std::max(g.height, 2u));

        Pool *pool = frames_ ? (Pool *)frames_->data : nullptr;
        if (pool && (pool->fc.width != (int)width || pool->fc.height != (int)height ||
                     pool->prof.info.videoCodecOperation != seq_.op || poolProfile_ != seq_.stdProfile ||
                     poolDepth_ != seq_.bitDepth || poolInterlaced_ != seq_.interlaced)) {
            retirePool();
            pool = nullptr;
        }
        if (!pool && !(pool = newPool(width, height))) return nullptr;

        Pic *p;
        {
            std::lock_guard<std::mutex> l(pool->mtx);
            p = pool->idle;
            if (p) pool->idle = p->next;
        }
        if (!p && !(p = createPic(pool))) return nullptr;
        p->frames = av_buffer_ref(frames_);
        AVBufferRef *ref = p->frames ? av_buffer_create((uint8_t *)&p->vkf, sizeof(p->vkf), releasePic, p, 0) : nullptr;
        if (!ref) releasePic(p, nullptr);
        return ref;
    }

    uint32_t poolProfile_ = 0, poolDepth_ = 0;
    bool poolInterlaced_ = false;

    Pool *newPool(uint32_t width, uint32_t height) {
        Pool *pool = new (std::nothrow) Pool();
        if (!pool) return nullptr;
        pool->dev = d_;
        pool->prof = prof_;
        pool->prof.link();
        pool->vkfc.usage = (VkImageUsageFlagBits)kUsage;
        pool->vkfc.format[0] = formatFor(seq_.bitDepth);
        pool->vkfc.lock_frame = lockFrame;
        pool->vkfc.unlock_frame = unlockFrame;
        pool->fc.device_ref = av_buffer_ref(devRef_);
        pool->fc.device_ctx = &d_->ctx;
        pool->fc.hwctx = &pool->vkfc;
        pool->fc.format = AV_PIX_FMT_VULKAN;
        pool->fc.sw_format = seq_.bitDepth == 8 ? AV_PIX_FMT_NV12 : AV_PIX_FMT_P010LE;
        pool->fc.width = width;
        pool->fc.height = height;
        if (pool->fc.device_ref)
            frames_ = av_buffer_create((uint8_t *)&pool->fc, sizeof(pool->fc), freePool, pool, 0);
        if (!frames_) {
            freePool(pool, nullptr);
            return nullptr;
        }
        poolProfile_ = seq_.stdProfile;
        poolDepth_ = seq_.bitDepth;
        poolInterlaced_ = seq_.interlaced;
        return pool;
    }

    AVBufferRef *framesContext(AVBufferRef *picture) override {
        return picture ? av_buffer_ref(((Pic *)picture->data)->frames) : nullptr;
    }

    void destroyBits(Bits *b) {
        if (b->buffer) d_->vk.DestroyBuffer(dev(), b->buffer, nullptr);
        if (b->mem) d_->vk.FreeMemory(dev(), b->mem, nullptr);
        delete b;
    }

    XevBits *acquireBits(size_t minSize) override {
        constexpr size_t kSlack = 4096 + 64;    /* alignment tail and prefetch padding */
        if (minSize > (size_t)1 << 30) return nullptr;
        uint64_t completed = 0;
        if (d_->vk.GetSemaphoreCounterValue(dev(), done_, &completed) != VK_SUCCESS) return nullptr;
        int best = -1, victim = -1;
        for (int i = 0; i < nbBits_; i++) {
            Bits *b = bits_[i];
            if (b->held || b->ready > completed) continue;
            if (b->size < minSize) victim = i;
            else if (best < 0 || b->size < bits_[best]->size) best = i;
        }
        if (best >= 0) {
            bits_[best]->held = true;
            return bits_[best];
        }
        if (victim >= 0 && nbBits_ >= 2 * kSlots) {
            destroyBits(bits_[victim]);
            bits_[victim] = bits_[--nbBits_];
        }
        if (nbBits_ == kMaxBits) return nullptr;

        Bits *b = new (std::nothrow) Bits();
        if (!b) return nullptr;
        b->cap = 256 << 10;
        while (b->cap < minSize + kSlack) b->cap *= 2;
        b->size = b->cap - kSlack;
        auto ci = vks<VkBufferCreateInfo>(VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO);
        ci.flags = VK_BUFFER_CREATE_VIDEO_PROFILE_INDEPENDENT_BIT_KHR;
        ci.size = b->cap;
        ci.usage = VK_BUFFER_USAGE_VIDEO_DECODE_SRC_BIT_KHR;
        void *map = nullptr;
        if (d_->vk.CreateBuffer(dev(), &ci, nullptr, &b->buffer) == VK_SUCCESS) {
            VkMemoryRequirements req;
            d_->vk.GetBufferMemoryRequirements(dev(), b->buffer, &req);
            VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, nullptr, req.size,
                                       findMemory(d_, req.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                                                          VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)};
            if (ai.memoryTypeIndex != UINT32_MAX &&
                d_->vk.AllocateMemory(dev(), &ai, nullptr, &b->mem) == VK_SUCCESS &&
                d_->vk.BindBufferMemory(dev(), b->buffer, b->mem, 0) == VK_SUCCESS &&
                d_->vk.MapMemory(dev(), b->mem, 0, VK_WHOLE_SIZE, 0, &map) != VK_SUCCESS)
                map = nullptr;
        } else {
            b->buffer = VK_NULL_HANDLE;
        }
        if (!map) {
            destroyBits(b);
            return nullptr;
        }
        b->data = (uint8_t *)map;
        b->held = true;
        bits_[nbBits_++] = b;
        return b;
    }

    void releaseBits(XevBits *bits) override {
        if (bits) static_cast<Bits *>(bits)->held = false;
    }

    int decode(const XevDecode &d) override {
        int e = submitDecode(d);
        releaseBits(d.bits);
        return e;
    }

    int submitDecode(const XevDecode &d) {
        if (!session_ || !d.info || !d.dst || !d.bits) return AVERROR(EINVAL);
        Bits *bits = static_cast<Bits *>(d.bits);
        if (!d.bitsSize || d.bitsSize > bits->size) return AVERROR_INVALIDDATA;
        VkVideoDecodeInfoKHR info = *d.info;
        uint32_t nbRefs = info.referenceSlotCount;
        if (nbRefs > kMaxRefs) return AVERROR_INVALIDDATA;

        Pic *dst = (Pic *)d.dst->data;
        Pic *pics[kMaxRefs + 1] = {dst};        /* each distinct picture once */
        int nbPics = 1;
        VkVideoReferenceSlotInfoKHR begin[kMaxRefs + 1];
        uint32_t nbBegin = 0;
        bool dstIsRef = false;
        for (uint32_t i = 0; i < nbRefs; i++) {
            const VkVideoReferenceSlotInfoKHR &slot = info.pReferenceSlots[i];
            if (!d.refs[i] || !slot.pPictureResource) return AVERROR_INVALIDDATA;
            Pic *p = (Pic *)d.refs[i]->data;
            const_cast<VkVideoPictureResourceInfoKHR *>(slot.pPictureResource)->imageViewBinding = p->view;
            dstIsRef |= p == dst;
            if (std::find(pics, pics + nbPics, p) == pics + nbPics) pics[nbPics++] = p;
            begin[nbBegin++] = slot;
        }
        info.dstPictureResource.imageViewBinding = d.info->dstPictureResource.imageViewBinding = dst->view;
        const VkVideoReferenceSlotInfoKHR *setup = info.pSetupReferenceSlot;
        if (setup) {
            if (!setup->pPictureResource) return AVERROR_INVALIDDATA;
            const_cast<VkVideoPictureResourceInfoKHR *>(setup->pPictureResource)->imageViewBinding = dst->view;
            /* a picture may be bound only once: if dst is a reference, its slot is already in the list */
            if (!dstIsRef) {
                begin[nbBegin] = *setup;
                begin[nbBegin++].slotIndex = -1;
            }
        }

        int slot = submitted_ % kSlots;
        if (slotValue_[slot]) {
            int e = waitValue(d_, done_, slotValue_[slot]);
            if (e < 0) return e;
        }

        size_t align = std::max<size_t>(caps_.minBitstreamBufferSizeAlignment, 1);
        size_t end = std::min(alignUp(d.bitsSize + 64, std::max<size_t>(align, 64)), bits->cap);
        memset(bits->data + d.bitsSize, 0, end - d.bitsSize);
        flushCache(bits->data, end);
        info.srcBuffer = d.info->srcBuffer = bits->buffer;
        info.srcBufferOffset = d.info->srcBufferOffset = 0;
        info.srcBufferRange = d.info->srcBufferRange = alignUp(d.bitsSize, align);

        /* address order; other users lock one picture at a time */
        std::sort(pics, pics + nbPics);
        for (int i = 0; i < nbPics; i++) pics[i]->mtx.lock();
        int e = record(cmd_[slot], info, begin, nbBegin, pics, nbPics, dst, setup || dstIsRef);
        if (!e) {
            VkSemaphoreSubmitInfo wait[kMaxRefs + 2], signal[kMaxRefs + 2];
            wait[0] = semInfo(done_, submitted_);
            signal[0] = semInfo(done_, submitted_ + 1);
            for (int i = 0; i < nbPics; i++) {
                wait[i + 1] = semInfo(pics[i]->vkf.sem[0], pics[i]->vkf.sem_value[0]);
                signal[i + 1] = semInfo(pics[i]->vkf.sem[0], pics[i]->vkf.sem_value[0] + 1);
            }
            e = submit(d_, d_->decodeFamily, cmd_[slot], wait, nbPics + 1, signal, nbPics + 1, VK_NULL_HANDLE);
        }
        if (!e) {
            slotValue_[slot] = bits->ready = ++submitted_;
            for (int i = 0; i < nbPics; i++) {
                AVVkFrame &f = pics[i]->vkf;
                f.sem_value[0]++;
                f.layout[0] = layoutFor(pics[i], dst, setup || dstIsRef);
                f.access[0] = VK_ACCESS_MEMORY_WRITE_BIT;
                f.queue_family[0] = VK_QUEUE_FAMILY_IGNORED;
            }
        }
        for (int i = 0; i < nbPics; i++) pics[i]->mtx.unlock();
        /* the driver tracks codec state while recording: start over after a lost submission */
        needReset_ = e != 0;
        return e;
    }

    /* A dst that is also a reference must be in the DPB layout, the only one valid for both. */
    static VkImageLayout layoutFor(const Pic *p, const Pic *dst, bool dstInDpb) {
        return p == dst && !dstInDpb ? VK_IMAGE_LAYOUT_VIDEO_DECODE_DST_KHR : VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR;
    }

    int record(VkCommandBuffer cmd, const VkVideoDecodeInfoKHR &info, const VkVideoReferenceSlotInfoKHR *slots,
               uint32_t nbSlots, Pic *const *pics, int nbPics, const Pic *dst, bool dstInDpb) {
        auto bi = vks<VkCommandBufferBeginInfo>(VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO);
        bi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        VkResult r = d_->vk.BeginCommandBuffer(cmd, &bi);
        if (r != VK_SUCCESS) return averr(r);
        VkImageMemoryBarrier2 bar[kMaxRefs + 1];
        for (int i = 0; i < nbPics; i++)
            bar[i] = imageBarrier(pics[i]->vkf, layoutFor(pics[i], dst, dstInDpb),
                                  VK_PIPELINE_STAGE_2_VIDEO_DECODE_BIT_KHR,
                                  VK_ACCESS_2_VIDEO_DECODE_READ_BIT_KHR | VK_ACCESS_2_VIDEO_DECODE_WRITE_BIT_KHR);
        barriers(d_, cmd, bar, nbPics);
        auto start = vks<VkVideoBeginCodingInfoKHR>(VK_STRUCTURE_TYPE_VIDEO_BEGIN_CODING_INFO_KHR);
        start.videoSession = session_;
        start.referenceSlotCount = nbSlots;
        start.pReferenceSlots = slots;
        d_->vk.CmdBeginVideoCodingKHR(cmd, &start);
        if (needReset_) {
            VkVideoCodingControlInfoKHR ctl = {VK_STRUCTURE_TYPE_VIDEO_CODING_CONTROL_INFO_KHR, nullptr,
                                               VK_VIDEO_CODING_CONTROL_RESET_BIT_KHR};
            d_->vk.CmdControlVideoCodingKHR(cmd, &ctl);
        }
        d_->vk.CmdDecodeVideoKHR(cmd, &info);
        auto stop = vks<VkVideoEndCodingInfoKHR>(VK_STRUCTURE_TYPE_VIDEO_END_CODING_INFO_KHR);
        d_->vk.CmdEndVideoCodingKHR(cmd, &stop);
        return averr(d_->vk.EndCommandBuffer(cmd));
    }

    void reset() override { needReset_ = true; }
};

/* ---- download ---- */

struct Staging {
    Dev *d;
    VkBuffer buffer = VK_NULL_HANDLE;
    VkDeviceMemory mem = VK_NULL_HANDLE;
    VkCommandPool pool = VK_NULL_HANDLE;
    VkFence fence = VK_NULL_HANDLE;
    ~Staging() {
        VkDevice dev = d->hw.act_dev;
        if (fence) d->vk.DestroyFence(dev, fence, nullptr);
        if (pool) d->vk.DestroyCommandPool(dev, pool, nullptr);
        if (buffer) d->vk.DestroyBuffer(dev, buffer, nullptr);
        if (mem) d->vk.FreeMemory(dev, mem, nullptr);
    }
};

int download(AVFrame *dst, AVHWFramesContext *fc, AVVkFrame *f) {
    Staging s{reinterpret_cast<Dev *>(fc->device_ctx)};
    Dev *d = s.d;
    VkDevice dev = d->hw.act_dev;
    AVVulkanFramesContext *vkfc = (AVVulkanFramesContext *)fc->hwctx;
    const size_t bpp = fc->sw_format == AV_PIX_FMT_P010LE ? 2 : 1;
    const size_t w = fc->width, h = fc->height, stride = w * bpp;
    const size_t size = stride * h * 3 / 2;

    auto ci = vks<VkBufferCreateInfo>(VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO);
    ci.size = size;
    ci.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    VkResult r = d->vk.CreateBuffer(dev, &ci, nullptr, &s.buffer);
    if (r != VK_SUCCESS) return averr(r);
    VkMemoryRequirements req;
    d->vk.GetBufferMemoryRequirements(dev, s.buffer, &req);
    uint32_t type = findMemory(d, req.memoryTypeBits,
                               VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
    if (type == UINT32_MAX) type = findMemory(d, req.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT);
    if (type == UINT32_MAX) return AVERROR_EXTERNAL;
    VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, nullptr, req.size, type};
    void *map = nullptr;
    if ((r = d->vk.AllocateMemory(dev, &ai, nullptr, &s.mem)) != VK_SUCCESS ||
        (r = d->vk.BindBufferMemory(dev, s.buffer, s.mem, 0)) != VK_SUCCESS ||
        (r = d->vk.MapMemory(dev, s.mem, 0, VK_WHOLE_SIZE, 0, &map)) != VK_SUCCESS)
        return averr(r);
    auto pi = vks<VkCommandPoolCreateInfo>(VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO);
    pi.queueFamilyIndex = d->xferFamily;
    auto fi = vks<VkFenceCreateInfo>(VK_STRUCTURE_TYPE_FENCE_CREATE_INFO);
    if ((r = d->vk.CreateCommandPool(dev, &pi, nullptr, &s.pool)) != VK_SUCCESS ||
        (r = d->vk.CreateFence(dev, &fi, nullptr, &s.fence)) != VK_SUCCESS)
        return averr(r);
    VkCommandBufferAllocateInfo cai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, s.pool,
                                       VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
    VkCommandBuffer cmd;
    auto bi = vks<VkCommandBufferBeginInfo>(VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO);
        bi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    if ((r = d->vk.AllocateCommandBuffers(dev, &cai, &cmd)) != VK_SUCCESS ||
        (r = d->vk.BeginCommandBuffer(cmd, &bi)) != VK_SUCCESS)
        return averr(r);

    vkfc->lock_frame(fc, f);
    VkImageMemoryBarrier2 bar = imageBarrier(*f, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                                             VK_PIPELINE_STAGE_2_TRANSFER_BIT, VK_ACCESS_2_TRANSFER_READ_BIT);
    barriers(d, cmd, &bar, 1);
    VkBufferImageCopy copy[2] = {};
    copy[0].bufferRowLength = w;
    copy[0].imageSubresource = {VK_IMAGE_ASPECT_PLANE_0_BIT, 0, 0, 1};
    copy[0].imageExtent = {(uint32_t)w, (uint32_t)h, 1};
    copy[1].bufferOffset = stride * h;
    copy[1].bufferRowLength = w / 2;
    copy[1].imageSubresource = {VK_IMAGE_ASPECT_PLANE_1_BIT, 0, 0, 1};
    copy[1].imageExtent = {(uint32_t)w / 2, (uint32_t)h / 2, 1};
    d->vk.CmdCopyImageToBuffer(cmd, f->img[0], VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, s.buffer, 2, copy);
    VkMemoryBarrier2 host = {VK_STRUCTURE_TYPE_MEMORY_BARRIER_2, nullptr, VK_PIPELINE_STAGE_2_TRANSFER_BIT,
                             VK_ACCESS_2_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_2_HOST_BIT, VK_ACCESS_2_HOST_READ_BIT};
    auto dep = vks<VkDependencyInfo>(VK_STRUCTURE_TYPE_DEPENDENCY_INFO);
    dep.memoryBarrierCount = 1;
    dep.pMemoryBarriers = &host;
    d->vk.CmdPipelineBarrier2(cmd, &dep);
    int e = averr(d->vk.EndCommandBuffer(cmd));
    if (!e) {
        VkSemaphoreSubmitInfo wait = semInfo(f->sem[0], f->sem_value[0]);
        VkSemaphoreSubmitInfo signal = semInfo(f->sem[0], f->sem_value[0] + 1);
        e = submit(d, d->xferFamily, cmd, &wait, 1, &signal, 1, s.fence);
    }
    if (!e) {
        f->sem_value[0]++;
        f->layout[0] = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        f->access[0] = VK_ACCESS_TRANSFER_READ_BIT;
    }
    vkfc->unlock_frame(fc, f);
    if (e) return e;
    r = d->vk.WaitForFences(dev, 1, &s.fence, VK_TRUE, UINT64_MAX);
    if (r != VK_SUCCESS) return averr(r);
    VkMappedMemoryRange range = {VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE, nullptr, s.mem, 0, VK_WHOLE_SIZE};
    if ((r = d->vk.InvalidateMappedMemoryRanges(dev, 1, &range)) != VK_SUCCESS) return averr(r);
    flushCache(map, size);

    const uint8_t *src = (const uint8_t *)map;
    for (int plane = 0; plane < 2; plane++) {
        size_t rows = std::min<size_t>(plane ? (dst->height + 1) / 2 : dst->height, plane ? h / 2 : h);
        size_t bytes = std::min<size_t>((plane ? (dst->width + 1) / 2 * 2 : dst->width) * bpp, stride);
        bytes = std::min<size_t>(bytes, abs(dst->linesize[plane]));
        for (size_t y = 0; y < rows; y++)
            memcpy(dst->data[plane] + (ptrdiff_t)y * dst->linesize[plane], src + y * stride, bytes);
        src += stride * h;
    }
    return 0;
}

}  // namespace

XevVk *XevVk::create(AVBufferRef *device) {
    if (!device) return nullptr;
    VkRuntime *v = new (std::nothrow) VkRuntime();
    if (!v) return nullptr;
    v->devRef_ = av_buffer_ref(device);
    if (v->devRef_) {
        v->d_ = reinterpret_cast<Dev *>(v->devRef_->data);
        if (!v->init()) return v;
    }
    delete v;
    return nullptr;
}

extern "C" int av_hwdevice_ctx_create(AVBufferRef **out, enum AVHWDeviceType type, const char *, AVDictionary *, int) {
    if (!out) return AVERROR(EINVAL);
    *out = nullptr;
    if (type != AV_HWDEVICE_TYPE_VULKAN) return AVERROR(EINVAL);
    Dev *d = new (std::nothrow) Dev();
    if (!d) return AVERROR(ENOMEM);
    int e = initDevice(d);
    if (!e) {
        *out = av_buffer_create((uint8_t *)&d->ctx, sizeof(d->ctx),
                                [](void *o, uint8_t *) { delete (Dev *)o; }, d, 0);
        if (*out) return 0;
        e = AVERROR(ENOMEM);
    }
    delete d;
    return e;
}

extern "C" int av_hwframe_transfer_data(AVFrame *dst, const AVFrame *src, int) {
    if (!dst || !src || !src->data[0] || !src->hw_frames_ctx) return AVERROR(EINVAL);
    AVHWFramesContext *fc = (AVHWFramesContext *)src->hw_frames_ctx->data;
    const bool blank = !dst->data[0];
    if (blank) {
        dst->format = fc->sw_format;
        dst->width = fc->width;
        dst->height = fc->height;
        int e = av_frame_get_buffer(dst, 0);
        if (e < 0) return e;
    } else if (dst->format != fc->sw_format || !dst->data[1] || dst->width <= 0 || dst->height <= 0) {
        return AVERROR(EINVAL);
    }
    int e = download(dst, fc, (AVVkFrame *)src->data[0]);
    if (blank) {
        if (e) {
            av_frame_unref(dst);
        } else {
            if (src->width > 0) dst->width = src->width;
            if (src->height > 0) dst->height = src->height;
        }
    }
    return e;
}

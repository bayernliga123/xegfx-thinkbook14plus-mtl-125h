/*
 * XeVEnc — FFmpeg-Free Direct Vulkan Video Hardware Encoder Bundle for macOS VideoToolbox
 * Target: Intel Core Ultra 5 125H (8086:7d55, Meteor Lake Xe-LPG / Xe-LPM+ GT1 VDEnc, macOS Tahoe x86_64).
 *
 * Implements Apple's VTVideoEncoder CMBaseClass / VTVideoEncoderClass plugin SPI directly over
 * Mesa ANV (/Library/GPUBundles/nvmtl/libvulkan_intel.dylib) with ZERO FFmpeg and ZERO libswscale:
 *   - H.264 ('avc1'): 8-bit NV12 (High / Main / Baseline, CABAC & CAVLC) via VK_KHR_video_encode_h264
 *   - HEVC  ('hvc1'): 8-bit NV12 (Main) & 10-bit P010 (Main10 HDR10) via VK_KHR_video_encode_h265
 *   - AV1   ('av01'): 8-bit NV12 & 10-bit P010 (Main, studio/full-range) via VK_KHR_video_encode_av1
 *
 * Pipeline:
 *   - Direct dlopen of shared libvulkan_intel.dylib (never bundles private ANV or hijacks XEGFX_VK_LIB).
 *   - Zero-CPU-copy IOSurface -> persistent Tile4 VkImage via VK_EXT_external_memory_host + timeline
 *     semaphore handoff into vkCmdEncodeVideoKHR (zero redundant CPU Fence #1, persistent VkImageViews).
 *   - Native macOS VTPixelTransferSession color-space-accurate conversion for 32BGRA / 32ARGB / 422 / planar.
 *   - Parameter sets (SPS/PPS/VPS/AV1 SeqHdr) extracted via vkGetEncodedVideoSessionParametersKHR.
 *   - Automatic HuC Hardware BRC (CBR/VBR) when advertised by ANV, with NaN-safe userland CQP fallback.
 *   - Targeted vkInvalidateMappedMemoryRanges on exact written bitstream slice (zero VK_WHOLE_SIZE storm).
 */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <IOKit/IOKitLib.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <math.h>
#include <os/log.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifndef VK_NO_PROTOTYPES
#define VK_NO_PROTOTYPES
#endif
#include <vulkan/vulkan.h>

#include "../../plugin/nvmtl_gpu_accounting.h"
#include "xevenc_bitstream.h"
#include "xevenc_rate_limits.h"
#include "xevenc_size.h"

#define XEVENC_VKDMA_ENABLE_RUNTIME
#include "xevenc_vkdma.h"

/* ---- Private CoreMedia / VideoToolbox Encoder Plugin SPI (macOS 15..26 Tahoe x86_64) ---- */
typedef CFTypeRef CMBaseObjectRef;
typedef uint64_t  CMBaseClassID;
typedef CFTypeRef VTVideoEncoderRef;
typedef CFTypeRef VTEncoderSessionRef;
typedef void     *VTEncoderFrameRef;

extern CMBaseClassID VTVideoEncoderGetClassID(void);
extern CMBaseObjectRef VTVideoEncoderGetCMBaseObject(VTVideoEncoderRef encoder);
extern void *CMBaseObjectGetDerivedStorage(CMBaseObjectRef obj);
extern OSStatus CMDerivedObjectCreate(CFAllocatorRef allocator, const void *vtable,
                                      CMBaseClassID classID, CFTypeRef *objectOut);

extern OSStatus VTEncoderSessionSetPixelBufferAttributes(VTEncoderSessionRef session,
                                                         CFDictionaryRef attributes);
extern OSStatus VTEncoderSessionCreateVideoFormatDescription(VTEncoderSessionRef session,
                                                             CMVideoCodecType codecType,
                                                             int32_t width,
                                                             int32_t height,
                                                             CFDictionaryRef extensions,
                                                             CMVideoFormatDescriptionRef *outFmt);
extern OSStatus VTEncoderSessionCreateVideoFormatDescriptionFromHEVCParameterSets(
    VTEncoderSessionRef session,
    size_t parameterSetCount,
    const uint8_t *const *parameterSetPointers,
    const size_t *parameterSetSizes,
    int nalUnitHeaderLength,
    CFDictionaryRef extensions,
    CMVideoFormatDescriptionRef *outFmt);
extern OSStatus VTEncoderSessionEmitEncodedFrame(VTEncoderSessionRef session,
                                                 VTEncoderFrameRef frameRef,
                                                 OSStatus status,
                                                 VTEncodeInfoFlags infoFlags,
                                                 CMSampleBufferRef sampleBuffer);
extern OSStatus VTRegisterVideoEncoderWithInfo(CMVideoCodecType codecType,
                                               CFDictionaryRef info,
                                               void *factoryFn);

#pragma pack(push, 4)
typedef struct {
    uint32_t version;               /* = 1 */
    size_t   derivedStorageSize;    /* = sizeof(void *) */
    Boolean  (*equal)(CMBaseObjectRef obj1, CMBaseObjectRef obj2); /* +0x0C (FigBaseObjectEqual) */
    OSStatus (*invalidate)(CMBaseObjectRef obj);                   /* +0x14 (VTCompressionSessionInvalidate) */
    void     (*finalize)(CMBaseObjectRef obj);                     /* +0x1C (FigBaseObjectFinalize) */
    CFStringRef (*copyFormattingDesc)(CMBaseObjectRef obj);        /* +0x24 (FigBaseObjectCopyDebugDescription) */
    OSStatus (*copyProperty)(CMBaseObjectRef obj, CFStringRef key, CFAllocatorRef alloc, void *valOut); /* +0x2C */
    OSStatus (*setProperty)(CMBaseObjectRef obj, CFStringRef key, CFTypeRef val);                       /* +0x34 */
    OSStatus (*notificationBarrier)(CMBaseObjectRef obj);                                               /* +0x3C */
    void    *reserved[3];
} XeEncCMBaseClass;
_Static_assert(offsetof(XeEncCMBaseClass, equal) == 0x0C, "CMBaseClass.equal ABI offset");
_Static_assert(offsetof(XeEncCMBaseClass, invalidate) == 0x14, "CMBaseClass.invalidate ABI offset");
_Static_assert(offsetof(XeEncCMBaseClass, finalize) == 0x1C, "CMBaseClass.finalize ABI offset");
_Static_assert(offsetof(XeEncCMBaseClass, copyFormattingDesc) == 0x24, "CMBaseClass.copyFormattingDesc ABI offset");
_Static_assert(offsetof(XeEncCMBaseClass, copyProperty) == 0x2C, "CMBaseClass.copyProperty ABI offset");
_Static_assert(offsetof(XeEncCMBaseClass, setProperty) == 0x34, "CMBaseClass.setProperty ABI offset");
_Static_assert(offsetof(XeEncCMBaseClass, notificationBarrier) == 0x3C, "CMBaseClass.notificationBarrier ABI offset");

typedef struct {
    uint32_t version;               /* = 1 */
    OSStatus (*startSession)(VTVideoEncoderRef encoder,
                             VTEncoderSessionRef session,
                             CMVideoDimensions dimensions,
                             CFTypeRef pixelBufferPoolOrOpts);
    OSStatus (*encodeFrame)(VTVideoEncoderRef encoder,
                            VTEncoderFrameRef frameRef,
                            CVImageBufferRef imageBuffer,
                            CMTime presentationTimeStamp,
                            CMTime duration,
                            CFDictionaryRef frameProperties,
                            VTEncodeInfoFlags *infoFlagsOut);
    OSStatus (*completeFrames)(VTVideoEncoderRef encoder,
                               CMTime completeUntilPresentationTimeStamp);
    OSStatus (*copySupportedPropertyDictionary)(VTVideoEncoderRef encoder,
                                                CFDictionaryRef *outDict);
    void    *beginPass;
    void    *endPass;
    OSStatus (*prepareToEncodeFrames)(VTVideoEncoderRef encoder);   /* read from version 2 on */
} XeVTVideoEncoderClass;
_Static_assert(offsetof(XeVTVideoEncoderClass, beginPass) == 0x24, "VTVideoEncoderClass.beginPass ABI offset");
_Static_assert(offsetof(XeVTVideoEncoderClass, prepareToEncodeFrames) == 0x34, "VTVideoEncoderClass.prepareToEncodeFrames ABI offset");
#pragma pack(pop)

typedef struct {
    uint64_t                     flags;
    const XeEncCMBaseClass      *baseClass;
    const XeVTVideoEncoderClass *derivedClass;
} XeEncCMDerivedVTable;

/* ---- GPU Accounting Bridge (required symbol by nvmtl_gpu_accounting.c) ---- */
__attribute__((visibility("hidden")))
void nvlog(const char *fmt, ...) {
    if (!fmt) return;
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    os_log(OS_LOG_DEFAULT, "XeVEnc: %{public}s", buf);
}

static void xevenc_gpu_accounting_ensure_open(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        typedef int (*xevenc_sbc_fn)(pid_t, const char *, int, ...);
        xevenc_sbc_fn sbc = (xevenc_sbc_fn)dlsym(RTLD_DEFAULT, "sandbox_check");
        const pid_t pid = getpid();
        const BOOL isSandboxed = (sbc != NULL && sbc(pid, NULL, 0) != 0);

        int acctEnabled = 0;
        const char *acct = getenv("NVMTL_GPU_ACCOUNTING");
        if (acct) {
            acctEnabled = (strcmp(acct, "1") == 0);
        } else if (!isSandboxed || sbc(pid, "file-read-data", 1 /* SANDBOX_FILTER_PATH */ | 0x40000000 /* SANDBOX_CHECK_NO_REPORT */,
                                       "/Library/GPUBundles/nvmtl/nvrm610.conf") == 0) {
            FILE *f = fopen("/Library/GPUBundles/nvmtl/nvrm610.conf", "r");
            if (f) {
                char line[256];
                while (fgets(line, sizeof line, f)) {
                    char *p = line;
                    while (*p == ' ' || *p == '\t') p++;
                    if (*p == '#' || *p == '\n' || *p == '\r' || !*p) continue;
                    char *eq = strchr(p, '=');
                    if (!eq) continue;
                    *eq = '\0';
                    char *key = p;
                    char *val = eq + 1;
                    char *end = key + strlen(key);
                    while (end > key && (end[-1] == ' ' || end[-1] == '\t')) *--end = '\0';
                    while (*val == ' ' || *val == '\t') val++;
                    end = val + strlen(val);
                    while (end > val && (end[-1] == '\n' || end[-1] == '\r' || end[-1] == ' ' || end[-1] == '\t')) *--end = '\0';
                    if (strcmp(key, "NVMTL_GPU_ACCOUNTING") == 0) {
                        acctEnabled = (strcmp(val, "1") == 0);
                        break;
                    }
                }
                fclose(f);
            }
        }
        if (!acctEnabled) return;

        /* P2-3: Under Seatbelt, skip IOKit NVAccelGPUAccounting probe silently when denied. */
        if (isSandboxed &&
            sbc(pid, "iokit-get-properties", 0 /* SANDBOX_FILTER_NONE */ | 0x40000000 /* SANDBOX_CHECK_NO_REPORT */) != 0) {
            return;
        }

        CFMutableDictionaryRef matching = IOServiceMatching("IOAccelerator");
        if (!matching) return;
        io_iterator_t it = IO_OBJECT_NULL;
        if (IOServiceGetMatchingServices(kIOMainPortDefault, matching, &it) != KERN_SUCCESS) return;
        io_service_t svc;
        while ((svc = IOIteratorNext(it)) != IO_OBJECT_NULL) {
            CFTypeRef prop = IORegistryEntryCreateCFProperty(svc, CFSTR(NV_GPU_ACCOUNTING_PROPERTY),
                                                             kCFAllocatorDefault, 0);
            if (prop) {
                CFRelease(prop);
                nvmtl_gpu_accounting_open_with_enable((uint32_t)svc, 1);
                IOObjectRelease(svc);
                break;
            }
            IOObjectRelease(svc);
        }
        IOObjectRelease(it);
    });
}

/* ---- ANV Video Encode Activation (Zero setenv(), Bounded Mach-O Parser, Thread-Safe) ---- */

static bool xevenc_addr_in_range(uintptr_t addr, size_t len, uintptr_t lo, uintptr_t hi) {
    return addr >= lo && hi >= lo && addr <= hi && len <= (size_t)(hi - addr);
}

static bool xevenc_addr_has_prot(uintptr_t addr, size_t len, vm_prot_t req_prot) {
    if (!addr || !len || addr > UINTPTR_MAX - len) return false;
    vm_address_t r = (vm_address_t)addr;
    vm_size_t sz = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t obj = MACH_PORT_NULL;
    if (vm_region_64(mach_task_self(), &r, &sz, VM_REGION_BASIC_INFO_64,
                     (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS)
        return false;
    if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
    return (info.protection & req_prot) == req_prot &&
           (uintptr_t)r <= addr && (uintptr_t)r + (uintptr_t)sz >= addr + len;
}

static bool xevenc_addr_is_readable(uintptr_t addr, size_t len) {
    return xevenc_addr_has_prot(addr, len, VM_PROT_READ);
}

static bool xevenc_addr_is_writable(uintptr_t addr, size_t len) {
    return xevenc_addr_has_prot(addr, len, VM_PROT_READ | VM_PROT_WRITE);
}

/*
 * Enable ANV_DEBUG_VIDEO_DECODE (bit 4) | ANV_DEBUG_VIDEO_ENCODE (bit 5) directly on
 * any loaded libvulkan_intel.dylib _anv_debug global. Never mutates process environ via
 * setenv(), avoiding heap UAF races against concurrent getenv() in multithreaded hosts.
 * P2-1: Hardened with vm_region_64 & sizeofcmds / __LINKEDIT / __DATA bounds checks.
 */
static void xevenc_enable_anv_video_encode(void) {
    if (getenv("XEGFX_NO_XEVENC")) return;

    const uint32_t imgCount = _dyld_image_count();
    for (uint32_t i = 0; i < imgCount; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !strstr(name, "libvulkan_intel")) continue;

        const struct mach_header_64 *mh = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!mh || !xevenc_addr_is_readable((uintptr_t)mh, sizeof(*mh)) ||
            mh->magic != MH_MAGIC_64 || mh->cputype != CPU_TYPE_X86_64 ||
            mh->sizeofcmds == 0u ||
            !xevenc_addr_is_readable((uintptr_t)(mh + 1), mh->sizeofcmds))
            continue;
        const intptr_t slide = _dyld_get_image_vmaddr_slide(i);

        const struct segment_command_64 *linkedit = NULL;
        const struct symtab_command *symtab = NULL;
        uintptr_t dataLo[8], dataHi[8];
        int nData = 0;
        const uint8_t *cmdPtr = (const uint8_t *)(mh + 1);
        const uint8_t *cmdEnd = cmdPtr + mh->sizeofcmds;
        for (uint32_t c = 0; c < mh->ncmds && cmdPtr + sizeof(struct load_command) <= cmdEnd; c++) {
            const struct load_command *lc = (const struct load_command *)cmdPtr;
            if (lc->cmdsize < sizeof(struct load_command) || cmdPtr + lc->cmdsize > cmdEnd)
                break;
            if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
                const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
                if (strncmp(seg->segname, SEG_LINKEDIT, 16) == 0) {
                    linkedit = seg;
                } else if (strncmp(seg->segname, "__DATA", 6) == 0 && seg->vmsize > 0u && nData < 8) {
                    uintptr_t lo = (uintptr_t)((intptr_t)seg->vmaddr + slide);
                    uintptr_t hi = lo + (uintptr_t)seg->vmsize;
                    if (hi >= lo) {
                        dataLo[nData] = lo;
                        dataHi[nData] = hi;
                        nData++;
                    }
                }
            } else if (lc->cmd == LC_SYMTAB && lc->cmdsize >= sizeof(struct symtab_command)) {
                symtab = (const struct symtab_command *)lc;
            }
            cmdPtr += lc->cmdsize;
        }
        if (!linkedit || !symtab || symtab->nsyms == 0u || symtab->strsize == 0u) continue;
        if (linkedit->vmaddr < linkedit->fileoff || linkedit->vmsize == 0u) continue;

        const size_t symsBytes = (size_t)symtab->nsyms * sizeof(struct nlist_64);
        const size_t strBytes  = (size_t)symtab->strsize;
        const uint64_t leFileLo = linkedit->fileoff;
        const uint64_t leFileHi = leFileLo + linkedit->filesize;
        if (leFileHi < leFileLo) continue;
        if ((uint64_t)symtab->symoff < leFileLo || symsBytes > (size_t)(leFileHi - symtab->symoff)) continue;
        if ((uint64_t)symtab->stroff < leFileLo || strBytes  > (size_t)(leFileHi - symtab->stroff)) continue;

        const uintptr_t leLo = (uintptr_t)((intptr_t)linkedit->vmaddr + slide);
        const uintptr_t leHi = leLo + (uintptr_t)linkedit->vmsize;
        if (leHi < leLo) continue;
        const uintptr_t symAddr = leLo + (uintptr_t)((uint64_t)symtab->symoff - leFileLo);
        const uintptr_t strAddr = leLo + (uintptr_t)((uint64_t)symtab->stroff - leFileLo);
        if (!xevenc_addr_in_range(symAddr, symsBytes, leLo, leHi) ||
            !xevenc_addr_in_range(strAddr, strBytes, leLo, leHi) ||
            !xevenc_addr_is_readable(symAddr, symsBytes) ||
            !xevenc_addr_is_readable(strAddr, strBytes))
            continue;

        const struct nlist_64 *syms = (const struct nlist_64 *)symAddr;
        const char *strs = (const char *)strAddr;
        static const char kSymName[] = "_anv_debug";
        const size_t kSymNameSize = sizeof(kSymName); /* includes NUL terminator */

        for (uint32_t s = 0; s < symtab->nsyms; s++) {
            if ((syms[s].n_type & N_STAB) != 0) continue;
            if ((syms[s].n_type & N_TYPE) != N_SECT) continue;
            const uint32_t strx = syms[s].n_un.n_strx;
            if (strx >= symtab->strsize || (size_t)(symtab->strsize - strx) < kSymNameSize) continue;
            if (memcmp(strs + strx, kSymName, kSymNameSize) == 0 && syms[s].n_value != 0u) {
                const uintptr_t anvDbgAddr = (uintptr_t)((intptr_t)syms[s].n_value + slide);
                bool inData = (nData == 0);
                for (int k = 0; k < nData; k++) {
                    if (xevenc_addr_in_range(anvDbgAddr, sizeof(uint32_t), dataLo[k], dataHi[k])) {
                        inData = true;
                        break;
                    }
                }
                if ((anvDbgAddr & (sizeof(uint32_t) - 1u)) == 0u && inData &&
                    xevenc_addr_is_writable(anvDbgAddr, sizeof(uint32_t))) {
                    uint32_t *anvDbg = (uint32_t *)anvDbgAddr;
                    __atomic_fetch_or(anvDbg, (1u << 4) | (1u << 5), __ATOMIC_SEQ_CST);
                }
                break;
            }
        }
    }
}

__attribute__((constructor))
static void xevenc_ctor(void) {
    xevenc_enable_anv_video_encode();
}

/* ============================================================================
 * Direct Vulkan Device Singleton (shared across encoder sessions in-process)
 * ============================================================================ */

/* Pages of this process that the GPU uses as VkDeviceMemory. */
typedef struct XeHostMem {
    vm_address_t addr;
    vm_size_t    size;
} XeHostMem;

typedef struct XeHostMemNode {
    struct XeHostMemNode *next;
    XeHostMem             mem;
} XeHostMemNode;

typedef struct XeVkDevice {
    int32_t                         refCount;
    int32_t                         deviceLost;
    XeHostMemNode                  *deferredHostMem; /* protected by g_vk_dev_mtx; freed after vkDestroyDevice */
    void                           *vkHandle;
    PFN_vkGetInstanceProcAddr       gipa;
    PFN_vkGetDeviceProcAddr         gdpa;

    VkInstance                      inst;
    VkPhysicalDevice                physDev;
    VkDevice                        dev;

    uint32_t                        encQueueFamily;
    uint32_t                        xferQueueFamily;
    VkQueue                         encQueue;
    VkQueue                         xferQueue;
    pthread_mutex_t                 encQueueMtx;
    pthread_mutex_t                 xferQueueMtx;
    pthread_mutex_t                *xferQueueMtxPtr;

    VkPhysicalDeviceMemoryProperties memProps;
    VkDeviceSize                    nonCoherentAtomSize;
    size_t                          minHostAlign;
    size_t                          pageSize;

    bool                            hasH264;
    bool                            hasH265;
    bool                            hasAV1;
    bool                            hasExtHostMem;

    /* Instance / PhysicalDevice procs */
    PFN_vkDestroyInstance                            pDestroyInstance;
    PFN_vkGetPhysicalDeviceProperties2               pGetPhysProps2;
    PFN_vkGetPhysicalDeviceMemoryProperties          pGetPhysMemProps;
    PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR      pGetPhysVideoCaps;
    PFN_vkGetPhysicalDeviceVideoFormatPropertiesKHR  pGetPhysVideoFmts;

    /* Core Device procs */
    PFN_vkDestroyDevice                     pDestroyDevice;
    PFN_vkDeviceWaitIdle                    pDeviceWaitIdle;
    PFN_vkQueueWaitIdle                     pQueueWaitIdle;
    PFN_vkGetDeviceQueue                    pGetDeviceQueue;
    PFN_vkCreateCommandPool                 pCreateCommandPool;
    PFN_vkDestroyCommandPool                pDestroyCommandPool;
    PFN_vkAllocateCommandBuffers            pAllocateCommandBuffers;
    PFN_vkResetCommandBuffer                pResetCommandBuffer;
    PFN_vkBeginCommandBuffer                pBeginCommandBuffer;
    PFN_vkEndCommandBuffer                  pEndCommandBuffer;
    PFN_vkCreateFence                       pCreateFence;
    PFN_vkDestroyFence                      pDestroyFence;
    PFN_vkResetFences                       pResetFences;
    PFN_vkWaitForFences                     pWaitForFences;
    PFN_vkCreateSemaphore                   pCreateSemaphore;
    PFN_vkDestroySemaphore                  pDestroySemaphore;
    PFN_vkWaitSemaphores                    pWaitSemaphores;
    PFN_vkQueueSubmit2                      pQueueSubmit2;
    PFN_vkCmdPipelineBarrier2               pCmdPipelineBarrier2;
    PFN_vkCmdCopyBufferToImage              pCmdCopyBufferToImage;
    PFN_vkCreateImage                       pCreateImage;
    PFN_vkDestroyImage                      pDestroyImage;
    PFN_vkGetImageMemoryRequirements        pGetImageMemoryRequirements;
    PFN_vkBindImageMemory                   pBindImageMemory;
    PFN_vkCreateImageView                   pCreateImageView;
    PFN_vkDestroyImageView                  pDestroyImageView;
    PFN_vkCreateBuffer                      pCreateBuffer;
    PFN_vkDestroyBuffer                     pDestroyBuffer;
    PFN_vkGetBufferMemoryRequirements       pGetBufferMemoryRequirements;
    PFN_vkBindBufferMemory                  pBindBufferMemory;
    PFN_vkAllocateMemory                    pAllocateMemory;
    PFN_vkFreeMemory                        pFreeMemory;
    PFN_vkMapMemory                         pMapMemory;
    PFN_vkUnmapMemory                       pUnmapMemory;
    PFN_vkInvalidateMappedMemoryRanges      pInvalidateMappedMemoryRanges;
    PFN_vkCreateQueryPool                   pCreateQueryPool;
    PFN_vkDestroyQueryPool                  pDestroyQueryPool;
    PFN_vkGetQueryPoolResults               pGetQueryPoolResults;
    PFN_vkCmdResetQueryPool                 pCmdResetQueryPool;
    PFN_vkCmdBeginQuery                     pCmdBeginQuery;
    PFN_vkCmdEndQuery                       pCmdEndQuery;
    PFN_vkGetMemoryHostPointerPropertiesEXT pGetMemoryHostPointerPropertiesEXT;

    /* Vulkan Video Encode procs */
    PFN_vkCreateVideoSessionKHR                     pCreateVideoSession;
    PFN_vkDestroyVideoSessionKHR                    pDestroyVideoSession;
    PFN_vkGetVideoSessionMemoryRequirementsKHR      pGetVideoSessionMemReqs;
    PFN_vkBindVideoSessionMemoryKHR                 pBindVideoSessionMem;
    PFN_vkCreateVideoSessionParametersKHR           pCreateVideoSessionParams;
    PFN_vkDestroyVideoSessionParametersKHR          pDestroyVideoSessionParams;
    PFN_vkGetEncodedVideoSessionParametersKHR       pGetEncodedVideoSessionParams;
    PFN_vkCmdBeginVideoCodingKHR                   pCmdBeginVideoCoding;
    PFN_vkCmdEndVideoCodingKHR                     pCmdEndVideoCoding;
    PFN_vkCmdControlVideoCodingKHR                 pCmdControlVideoCoding;
    PFN_vkCmdEncodeVideoKHR                        pCmdEncodeVideo;
} XeVkDevice;

static pthread_mutex_t g_vk_dev_mtx = PTHREAD_MUTEX_INITIALIZER;
static XeVkDevice     *g_vk_dev = NULL;
static int             g_vk_dev_probed = 0;

static bool xevenc_has_ext(const VkExtensionProperties *exts, uint32_t count, const char *name) {
    for (uint32_t i = 0; i < count; i++) {
        if (strcmp(exts[i].extensionName, name) == 0) return true;
    }
    return false;
}

static uint32_t xevenc_select_mem_type(const VkPhysicalDeviceMemoryProperties *mp,
                                       uint32_t typeBits,
                                       VkMemoryPropertyFlags required,
                                       VkMemoryPropertyFlags preferred,
                                       VkMemoryPropertyFlags *outFlags) {
    const uint32_t cnt = (mp->memoryTypeCount <= VK_MAX_MEMORY_TYPES)
                       ? mp->memoryTypeCount : (uint32_t)VK_MAX_MEMORY_TYPES;
    const VkMemoryPropertyFlags both = required | preferred;
    for (uint32_t i = 0; i < cnt; i++) {
        if ((typeBits & (1u << i)) && ((mp->memoryTypes[i].propertyFlags & both) == both)) {
            if (outFlags) *outFlags = mp->memoryTypes[i].propertyFlags;
            return i;
        }
    }
    for (uint32_t i = 0; i < cnt; i++) {
        if ((typeBits & (1u << i)) && ((mp->memoryTypes[i].propertyFlags & required) == required)) {
            if (outFlags) *outFlags = mp->memoryTypes[i].propertyFlags;
            return i;
        }
    }
    return UINT32_MAX;
}

static void xevenc_free_host_mem(XeHostMem *host) {
    if (host->addr) vm_deallocate(mach_task_self(), host->addr, host->size);
    *host = (XeHostMem){0};
}

static void xevenc_vk_defer_host_mem(XeVkDevice *vkd, const XeHostMem mem[4]) {
    if (!vkd) return;
    pthread_mutex_lock(&g_vk_dev_mtx);
    for (int i = 0; i < 4; i++) {
        if (!mem[i].addr) continue;
        XeHostMemNode *node = (XeHostMemNode *)malloc(sizeof(*node));
        if (!node) continue; /* keep pinned rather than freeing while VkDevice is alive */
        node->mem = mem[i];
        node->next = vkd->deferredHostMem;
        vkd->deferredHostMem = node;
    }
    pthread_mutex_unlock(&g_vk_dev_mtx);
}

static void xevenc_release_vk_device(XeVkDevice *vkd) {
    if (!vkd) return;
    pthread_mutex_lock(&g_vk_dev_mtx);
    int rem = __atomic_sub_fetch(&vkd->refCount, 1, __ATOMIC_ACQ_REL);
    /* When the last active encode session closes, drop g_vk_dev's singleton reference too
     * so idle VTEncoderXPCService frees its VkDevice, /dev/dri fd, and wired GEM pools (r75). */
    if (rem == 1 && g_vk_dev == vkd) {
        g_vk_dev = NULL;
        rem = __atomic_sub_fetch(&vkd->refCount, 1, __ATOMIC_ACQ_REL);
    }
    pthread_mutex_unlock(&g_vk_dev_mtx);
    if (rem != 0)
        return;
    if (vkd->dev != VK_NULL_HANDLE) {
        if (!__atomic_load_n(&vkd->deviceLost, __ATOMIC_ACQUIRE) && vkd->pDeviceWaitIdle)
            (void)vkd->pDeviceWaitIdle(vkd->dev);
        if (vkd->pDestroyDevice)
            vkd->pDestroyDevice(vkd->dev, NULL);
        vkd->dev = VK_NULL_HANDLE;
    }
    XeHostMemNode *node = vkd->deferredHostMem;
    vkd->deferredHostMem = NULL;
    while (node) {
        XeHostMemNode *next = node->next;
        xevenc_free_host_mem(&node->mem);
        free(node);
        node = next;
    }
    if (vkd->inst != VK_NULL_HANDLE && vkd->pDestroyInstance) {
        vkd->pDestroyInstance(vkd->inst, NULL);
        vkd->inst = VK_NULL_HANDLE;
    }
    pthread_mutex_destroy(&vkd->encQueueMtx);
    pthread_mutex_destroy(&vkd->xferQueueMtx);
    if (vkd->vkHandle) {
        dlclose(vkd->vkHandle);
        vkd->vkHandle = NULL;
    }
    free(vkd);
}

static void xevenc_retire_vk_device(XeVkDevice *lost) {
    if (!lost) return;
    __atomic_store_n(&lost->deviceLost, 1, __ATOMIC_RELEASE);
    XeVkDevice *singletonToDrop = NULL;
    pthread_mutex_lock(&g_vk_dev_mtx);
    if (g_vk_dev == lost) {
        singletonToDrop = g_vk_dev;
        g_vk_dev = NULL;
    }
    pthread_mutex_unlock(&g_vk_dev_mtx);
    if (singletonToDrop)
        xevenc_release_vk_device(singletonToDrop);
}

static XeVkDevice *xevenc_get_vk_device(void) {
    XeVkDevice *staleToDrop = NULL;
    pthread_mutex_lock(&g_vk_dev_mtx);
    if (g_vk_dev) {
        if (!__atomic_load_n(&g_vk_dev->deviceLost, __ATOMIC_ACQUIRE)) {
            __atomic_add_fetch(&g_vk_dev->refCount, 1, __ATOMIC_ACQ_REL);
            XeVkDevice *ret = g_vk_dev;
            pthread_mutex_unlock(&g_vk_dev_mtx);
            return ret;
        }
        staleToDrop = g_vk_dev;
        g_vk_dev = NULL;
    }
    pthread_mutex_unlock(&g_vk_dev_mtx);

    if (staleToDrop)
        xevenc_release_vk_device(staleToDrop);

    pthread_mutex_lock(&g_vk_dev_mtx);
    if (g_vk_dev && !__atomic_load_n(&g_vk_dev->deviceLost, __ATOMIC_ACQUIRE)) {
        __atomic_add_fetch(&g_vk_dev->refCount, 1, __ATOMIC_ACQ_REL);
        XeVkDevice *ret = g_vk_dev;
        pthread_mutex_unlock(&g_vk_dev_mtx);
        return ret;
    }

    g_vk_dev_probed++;

    const char *vkPath = getenv("XEGFX_VK_LIB");
    if (!vkPath || !vkPath[0]) vkPath = "/Library/GPUBundles/nvmtl/libvulkan_intel.dylib";

    void *h = dlopen(vkPath, RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        if (g_vk_dev_probed <= 4) {
            os_log_error(OS_LOG_DEFAULT, "XeVEnc: dlopen(%{public}s) failed: %{public}s",
                         vkPath, dlerror() ?: "?");
        }
        pthread_mutex_unlock(&g_vk_dev_mtx);
        return NULL;
    }

    VkInstance inst = VK_NULL_HANDLE;
    VkDevice dev = VK_NULL_HANDLE;
    PFN_vkDestroyInstance pDestroyInstance = NULL;
    PFN_vkDestroyDevice pDestroyDevice = NULL;

    PFN_vkGetInstanceProcAddr gipa = (PFN_vkGetInstanceProcAddr)dlsym(h, "vk_icdGetInstanceProcAddr");
    if (!gipa) gipa = (PFN_vkGetInstanceProcAddr)dlsym(h, "vkGetInstanceProcAddr");
    if (!gipa) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: missing vkGetInstanceProcAddr in %{public}s", vkPath);
        goto fail_dl;
    }

    PFN_vkCreateInstance pCreateInstance = (PFN_vkCreateInstance)gipa(VK_NULL_HANDLE, "vkCreateInstance");
    if (!pCreateInstance) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: missing vkCreateInstance");
        goto fail_dl;
    }

    VkApplicationInfo appInfo = {
        .sType            = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pApplicationName = "XeVEnc",
        .apiVersion       = VK_API_VERSION_1_3,
    };
    VkInstanceCreateInfo instInfo = {
        .sType            = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &appInfo,
    };
    VkResult vr = pCreateInstance(&instInfo, NULL, &inst);
    if (vr != VK_SUCCESS || inst == VK_NULL_HANDLE) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: vkCreateInstance failed (%d)", (int)vr);
        goto fail_dl;
    }

    /* Patch _anv_debug AFTER vkCreateInstance() so ANV's one-time ANV_DEBUG parse has already
     * completed and our atomic OR sticks before vkEnumeratePhysicalDevices() probes queues. */
    xevenc_enable_anv_video_encode();

    pDestroyInstance = (PFN_vkDestroyInstance)gipa(inst, "vkDestroyInstance");
    PFN_vkEnumeratePhysicalDevices pEnumPhys = (PFN_vkEnumeratePhysicalDevices)gipa(inst, "vkEnumeratePhysicalDevices");
    PFN_vkGetPhysicalDeviceQueueFamilyProperties pGetQF =
        (PFN_vkGetPhysicalDeviceQueueFamilyProperties)gipa(inst, "vkGetPhysicalDeviceQueueFamilyProperties");
    PFN_vkEnumerateDeviceExtensionProperties pEnumDevExts =
        (PFN_vkEnumerateDeviceExtensionProperties)gipa(inst, "vkEnumerateDeviceExtensionProperties");
    PFN_vkCreateDevice pCreateDevice = (PFN_vkCreateDevice)gipa(inst, "vkCreateDevice");
    PFN_vkGetDeviceProcAddr gdpa = (PFN_vkGetDeviceProcAddr)gipa(inst, "vkGetDeviceProcAddr");

    if (!pEnumPhys || !pGetQF || !pEnumDevExts || !pCreateDevice) {
        goto fail_dl;
    }

    uint32_t physCount = 0;
    if (pEnumPhys(inst, &physCount, NULL) != VK_SUCCESS || physCount == 0) {
        goto fail_dl;
    }
    if (physCount > 8) physCount = 8;
    VkPhysicalDevice physList[8];
    if (pEnumPhys(inst, &physCount, physList) != VK_SUCCESS) {
        goto fail_dl;
    }

    VkPhysicalDevice chosenPhys = VK_NULL_HANDLE;
    uint32_t encQf = UINT32_MAX, xferQf = UINT32_MAX;
    for (uint32_t d = 0; d < physCount; d++) {
        uint32_t qfCount = 0;
        pGetQF(physList[d], &qfCount, NULL);
        if (qfCount == 0) continue;
        if (qfCount > 16) qfCount = 16;
        VkQueueFamilyProperties qfs[16];
        pGetQF(physList[d], &qfCount, qfs);

        uint32_t eIdx = UINT32_MAX, tDedicated = UINT32_MAX, tAny = UINT32_MAX;
        for (uint32_t q = 0; q < qfCount; q++) {
            if (qfs[q].queueCount == 0) continue;
            if (eIdx == UINT32_MAX && (qfs[q].queueFlags & VK_QUEUE_VIDEO_ENCODE_BIT_KHR))
                eIdx = q;
            if (qfs[q].queueFlags & VK_QUEUE_TRANSFER_BIT) {
                if (tAny == UINT32_MAX) tAny = q;
                if (tDedicated == UINT32_MAX && !(qfs[q].queueFlags & VK_QUEUE_GRAPHICS_BIT))
                    tDedicated = q;
            }
        }
        if (eIdx != UINT32_MAX && tAny != UINT32_MAX) {
            chosenPhys = physList[d];
            encQf = eIdx;
            xferQf = (tDedicated != UINT32_MAX) ? tDedicated : tAny;
            break;
        }
    }

    if (chosenPhys == VK_NULL_HANDLE) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: no Vulkan physical device with VIDEO_ENCODE queue");
        goto fail_dl;
    }

    uint32_t extCount = 0;
    pEnumDevExts(chosenPhys, NULL, &extCount, NULL);
    VkExtensionProperties *exts = extCount ? (VkExtensionProperties *)calloc(extCount, sizeof(*exts)) : NULL;
    if (exts) pEnumDevExts(chosenPhys, NULL, &extCount, exts);

    if (!exts ||
        !xevenc_has_ext(exts, extCount, VK_KHR_VIDEO_QUEUE_EXTENSION_NAME) ||
        !xevenc_has_ext(exts, extCount, VK_KHR_VIDEO_ENCODE_QUEUE_EXTENSION_NAME)) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: missing VK_KHR_video_encode_queue extension");
        free(exts);
        goto fail_dl;
    }

    const char *reqExts[10];
    uint32_t reqExtCount = 0;
    reqExts[reqExtCount++] = VK_KHR_VIDEO_QUEUE_EXTENSION_NAME;
    reqExts[reqExtCount++] = VK_KHR_VIDEO_ENCODE_QUEUE_EXTENSION_NAME;
    if (xevenc_has_ext(exts, extCount, VK_KHR_SYNCHRONIZATION_2_EXTENSION_NAME))
        reqExts[reqExtCount++] = VK_KHR_SYNCHRONIZATION_2_EXTENSION_NAME;

    bool hasH264 = xevenc_has_ext(exts, extCount, VK_KHR_VIDEO_ENCODE_H264_EXTENSION_NAME);
    bool hasH265 = xevenc_has_ext(exts, extCount, VK_KHR_VIDEO_ENCODE_H265_EXTENSION_NAME);
    bool hasAV1  = xevenc_has_ext(exts, extCount, VK_KHR_VIDEO_ENCODE_AV1_EXTENSION_NAME);
    bool hasHost = xevenc_has_ext(exts, extCount, VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME);
    if (hasH264) reqExts[reqExtCount++] = VK_KHR_VIDEO_ENCODE_H264_EXTENSION_NAME;
    if (hasH265) reqExts[reqExtCount++] = VK_KHR_VIDEO_ENCODE_H265_EXTENSION_NAME;
    if (hasAV1)  reqExts[reqExtCount++] = VK_KHR_VIDEO_ENCODE_AV1_EXTENSION_NAME;
    if (hasHost) reqExts[reqExtCount++] = VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME;
    free(exts);

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qInfos[2];
    uint32_t qInfoCount = 0;
    qInfos[qInfoCount++] = (VkDeviceQueueCreateInfo){
        .sType            = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = encQf,
        .queueCount       = 1u,
        .pQueuePriorities = &prio,
    };
    if (xferQf != encQf) {
        qInfos[qInfoCount++] = (VkDeviceQueueCreateInfo){
            .sType            = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = xferQf,
            .queueCount       = 1u,
            .pQueuePriorities = &prio,
        };
    }

    VkPhysicalDeviceVulkan13Features feat13 = {
        .sType            = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
        .synchronization2 = VK_TRUE,
    };
    VkPhysicalDeviceVulkan12Features feat12 = {
        .sType             = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
        .pNext             = &feat13,
        .timelineSemaphore = VK_TRUE,
    };
    VkDeviceCreateInfo devInfo = {
        .sType                   = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext                   = &feat12,
        .queueCreateInfoCount    = qInfoCount,
        .pQueueCreateInfos       = qInfos,
        .enabledExtensionCount   = reqExtCount,
        .ppEnabledExtensionNames = reqExts,
    };

    vr = pCreateDevice(chosenPhys, &devInfo, NULL, &dev);
    if (vr != VK_SUCCESS || dev == VK_NULL_HANDLE) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: vkCreateDevice failed (%d)", (int)vr);
        goto fail_dl;
    }
    pDestroyDevice = (PFN_vkDestroyDevice)(gdpa ? gdpa(dev, "vkDestroyDevice") : gipa(inst, "vkDestroyDevice"));

    XeVkDevice *vkd = (XeVkDevice *)calloc(1, sizeof(XeVkDevice));
    if (!vkd) {
        goto fail_dl;
    }

    vkd->refCount         = 2; /* 1 for g_vk_dev singleton + 1 for caller */
    vkd->deviceLost       = 0;
    vkd->vkHandle         = h;
    vkd->gipa             = gipa;
    vkd->gdpa             = gdpa;
    vkd->inst             = inst;
    vkd->physDev          = chosenPhys;
    vkd->dev              = dev;
    vkd->encQueueFamily   = encQf;
    vkd->xferQueueFamily  = xferQf;
    vkd->hasH264          = hasH264;
    vkd->hasH265          = hasH265;
    vkd->hasAV1           = hasAV1;
    vkd->hasExtHostMem    = hasHost;
    vkd->pDestroyInstance = pDestroyInstance;
    vkd->pDestroyDevice   = pDestroyDevice;
    pthread_mutex_init(&vkd->encQueueMtx, NULL);
    pthread_mutex_init(&vkd->xferQueueMtx, NULL);
    vkd->xferQueueMtxPtr  = (xferQf == encQf) ? &vkd->encQueueMtx : &vkd->xferQueueMtx;

    bool ok = true;
#define LOAD_I(fld, sym) do { vkd->fld = (typeof(vkd->fld))gipa(inst, sym); if (!vkd->fld) { ok = false; os_log_error(OS_LOG_DEFAULT, "XeVEnc: missing %{public}s", sym); } } while (0)
#define LOAD_D(fld, sym) do { vkd->fld = (typeof(vkd->fld))(gdpa ? gdpa(dev, sym) : gipa(inst, sym)); if (!vkd->fld) { ok = false; os_log_error(OS_LOG_DEFAULT, "XeVEnc: missing %{public}s", sym); } } while (0)
    LOAD_I(pGetPhysProps2,    "vkGetPhysicalDeviceProperties2");
    LOAD_I(pGetPhysMemProps,  "vkGetPhysicalDeviceMemoryProperties");
    LOAD_I(pGetPhysVideoCaps, "vkGetPhysicalDeviceVideoCapabilitiesKHR");
    LOAD_I(pGetPhysVideoFmts, "vkGetPhysicalDeviceVideoFormatPropertiesKHR");

    LOAD_D(pDeviceWaitIdle,              "vkDeviceWaitIdle");
    LOAD_D(pQueueWaitIdle,               "vkQueueWaitIdle");
    LOAD_D(pGetDeviceQueue,              "vkGetDeviceQueue");
    LOAD_D(pCreateCommandPool,           "vkCreateCommandPool");
    LOAD_D(pDestroyCommandPool,          "vkDestroyCommandPool");
    LOAD_D(pAllocateCommandBuffers,      "vkAllocateCommandBuffers");
    LOAD_D(pResetCommandBuffer,          "vkResetCommandBuffer");
    LOAD_D(pBeginCommandBuffer,          "vkBeginCommandBuffer");
    LOAD_D(pEndCommandBuffer,            "vkEndCommandBuffer");
    LOAD_D(pCreateFence,                 "vkCreateFence");
    LOAD_D(pDestroyFence,                "vkDestroyFence");
    LOAD_D(pResetFences,                 "vkResetFences");
    LOAD_D(pWaitForFences,               "vkWaitForFences");
    LOAD_D(pCreateSemaphore,             "vkCreateSemaphore");
    LOAD_D(pDestroySemaphore,            "vkDestroySemaphore");
    LOAD_D(pWaitSemaphores,              "vkWaitSemaphores");
    LOAD_D(pQueueSubmit2,                "vkQueueSubmit2");
    LOAD_D(pCmdPipelineBarrier2,         "vkCmdPipelineBarrier2");
    LOAD_D(pCmdCopyBufferToImage,        "vkCmdCopyBufferToImage");
    LOAD_D(pCreateImage,                 "vkCreateImage");
    LOAD_D(pDestroyImage,                "vkDestroyImage");
    LOAD_D(pGetImageMemoryRequirements,  "vkGetImageMemoryRequirements");
    LOAD_D(pBindImageMemory,             "vkBindImageMemory");
    LOAD_D(pCreateImageView,             "vkCreateImageView");
    LOAD_D(pDestroyImageView,            "vkDestroyImageView");
    LOAD_D(pCreateBuffer,                "vkCreateBuffer");
    LOAD_D(pDestroyBuffer,               "vkDestroyBuffer");
    LOAD_D(pGetBufferMemoryRequirements, "vkGetBufferMemoryRequirements");
    LOAD_D(pBindBufferMemory,            "vkBindBufferMemory");
    LOAD_D(pAllocateMemory,              "vkAllocateMemory");
    LOAD_D(pFreeMemory,                  "vkFreeMemory");
    LOAD_D(pMapMemory,                   "vkMapMemory");
    LOAD_D(pUnmapMemory,                 "vkUnmapMemory");
    LOAD_D(pInvalidateMappedMemoryRanges,"vkInvalidateMappedMemoryRanges");
    LOAD_D(pCreateQueryPool,             "vkCreateQueryPool");
    LOAD_D(pDestroyQueryPool,            "vkDestroyQueryPool");
    LOAD_D(pGetQueryPoolResults,         "vkGetQueryPoolResults");
    LOAD_D(pCmdResetQueryPool,           "vkCmdResetQueryPool");
    LOAD_D(pCmdBeginQuery,               "vkCmdBeginQuery");
    LOAD_D(pCmdEndQuery,                 "vkCmdEndQuery");

    LOAD_D(pCreateVideoSession,          "vkCreateVideoSessionKHR");
    LOAD_D(pDestroyVideoSession,         "vkDestroyVideoSessionKHR");
    LOAD_D(pGetVideoSessionMemReqs,      "vkGetVideoSessionMemoryRequirementsKHR");
    LOAD_D(pBindVideoSessionMem,         "vkBindVideoSessionMemoryKHR");
    LOAD_D(pCreateVideoSessionParams,    "vkCreateVideoSessionParametersKHR");
    LOAD_D(pDestroyVideoSessionParams,   "vkDestroyVideoSessionParametersKHR");
    LOAD_D(pGetEncodedVideoSessionParams,"vkGetEncodedVideoSessionParametersKHR");
    LOAD_D(pCmdBeginVideoCoding,         "vkCmdBeginVideoCodingKHR");
    LOAD_D(pCmdEndVideoCoding,           "vkCmdEndVideoCodingKHR");
    LOAD_D(pCmdControlVideoCoding,       "vkCmdControlVideoCodingKHR");
    LOAD_D(pCmdEncodeVideo,              "vkCmdEncodeVideoKHR");
#undef LOAD_I
#undef LOAD_D

    if (hasHost) {
        vkd->pGetMemoryHostPointerPropertiesEXT = (PFN_vkGetMemoryHostPointerPropertiesEXT)
            (gdpa ? gdpa(dev, "vkGetMemoryHostPointerPropertiesEXT")
                  : gipa(inst, "vkGetMemoryHostPointerPropertiesEXT"));
        if (!vkd->pGetMemoryHostPointerPropertiesEXT) vkd->hasExtHostMem = false;
    }

    if (!ok) {
        pthread_mutex_destroy(&vkd->encQueueMtx);
        pthread_mutex_destroy(&vkd->xferQueueMtx);
        free(vkd);
        goto fail_dl;
    }

    vkd->pGetDeviceQueue(dev, encQf, 0u, &vkd->encQueue);
    vkd->pGetDeviceQueue(dev, xferQf, 0u, &vkd->xferQueue);

    VkPhysicalDeviceExternalMemoryHostPropertiesEXT hostProps = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_MEMORY_HOST_PROPERTIES_EXT,
    };
    VkPhysicalDeviceProperties2 props2 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,
        .pNext = vkd->hasExtHostMem ? &hostProps : NULL,
    };
    vkd->pGetPhysProps2(chosenPhys, &props2);
    vkd->pGetPhysMemProps(chosenPhys, &vkd->memProps);
    vkd->nonCoherentAtomSize = props2.properties.limits.nonCoherentAtomSize;
    if (vkd->nonCoherentAtomSize == 0u) vkd->nonCoherentAtomSize = 64u;
    vkd->minHostAlign = vkd->hasExtHostMem ? (size_t)hostProps.minImportedHostPointerAlignment : 4096u;
    if (vkd->minHostAlign == 0u) vkd->minHostAlign = 4096u;
    long ps = sysconf(_SC_PAGESIZE);
    vkd->pageSize = (ps > 0) ? (size_t)ps : 4096u;

    g_vk_dev = vkd;
    os_log(OS_LOG_DEFAULT,
           "XeVEnc: Direct Vulkan Video ready (%{public}s, encQF=%u xferQF=%u h264=%d h265=%d av1=%d hostMem=%d atom=%llu)",
           props2.properties.deviceName, encQf, xferQf, hasH264, hasH265, hasAV1, vkd->hasExtHostMem,
           (unsigned long long)vkd->nonCoherentAtomSize);
    pthread_mutex_unlock(&g_vk_dev_mtx);
    return vkd;

fail_dl:
    if (dev != VK_NULL_HANDLE && pDestroyDevice) pDestroyDevice(dev, NULL);
    if (inst != VK_NULL_HANDLE && pDestroyInstance) pDestroyInstance(inst, NULL);
    if (h) dlclose(h);
    pthread_mutex_unlock(&g_vk_dev_mtx);
    return NULL;
}

/* ============================================================================
 * Colorimetry & Codec Level Helpers
 * ============================================================================ */

typedef struct XeColorTags {
    uint8_t     primaries;       /* H.273 / ISO 23091-4 */
    uint8_t     transfer;
    uint8_t     matrix;
    bool        fullRange;
    CFStringRef cfPrimaries;     /* non-owning constant CFStringRef */
    CFStringRef cfTransfer;
    CFStringRef cfMatrix;
} XeColorTags;

static bool xevenc_is_10bit_cv_format(OSType pf) {
    return pf == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
           pf == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
}

static bool xevenc_is_full_range_cv_format(OSType pf) {
    return pf == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
           pf == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange ||
           pf == kCVPixelFormatType_420YpCbCr8PlanarFullRange;
}

static bool xevenc_is_native_dma_cv_format(OSType pf, bool want10Bit) {
    if (want10Bit) {
        return pf == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
               pf == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
    }
    return pf == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
           pf == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
}

static uint8_t xevenc_bit_width_u32(uint32_t v) {
    uint8_t bits = 1u;
    while (bits < 31u && (1u << bits) <= v) bits++;
    return bits;
}

static int xevenc_h264_profile_level(CFStringRef name) {
    if (!name) return 0;
    char s[64];
    if (!CFStringGetCString(name, s, sizeof s, kCFStringEncodingASCII) || (CFIndex)strlen(s) != CFStringGetLength(name))
        return -1;
    return xevenc_h264_named_level(s);
}

static StdVideoH265LevelIdc xevenc_choose_h265_level(int w, int h, double fps, StdVideoH265LevelIdc maxLvl) {
    uint64_t samples = (uint64_t)w * (uint64_t)h;
    uint64_t sps = (uint64_t)((double)samples * (fps > 1.0 ? fps : 30.0));
    StdVideoH265LevelIdc lvl = STD_VIDEO_H265_LEVEL_IDC_5_1;
    if (samples <= 983040 && sps <= 33423360)        lvl = STD_VIDEO_H265_LEVEL_IDC_3_1;
    else if (samples <= 2228224 && sps <= 66846720)  lvl = STD_VIDEO_H265_LEVEL_IDC_4_0;
    else if (samples <= 2228224 && sps <= 133693440) lvl = STD_VIDEO_H265_LEVEL_IDC_4_1;
    else if (samples <= 8912896 && sps <= 267386880) lvl = STD_VIDEO_H265_LEVEL_IDC_5_0;
    else                                             lvl = STD_VIDEO_H265_LEVEL_IDC_5_1;
    return (lvl > maxLvl) ? maxLvl : lvl;
}

static StdVideoAV1Level xevenc_choose_av1_level(int w, int h, double fps, StdVideoAV1Level maxLvl) {
    uint64_t samples = (uint64_t)w * (uint64_t)h;
    uint64_t sps = (uint64_t)((double)samples * (fps > 1.0 ? fps : 30.0));
    StdVideoAV1Level lvl = STD_VIDEO_AV1_LEVEL_5_1;
    if (samples <= 921600 && sps <= 33177600)        lvl = STD_VIDEO_AV1_LEVEL_3_1;
    else if (samples <= 2359296 && sps <= 70778880)  lvl = STD_VIDEO_AV1_LEVEL_4_0;
    else if (samples <= 2359296 && sps <= 141557760) lvl = STD_VIDEO_AV1_LEVEL_4_1;
    else if (samples <= 8912896 && sps <= 267386880) lvl = STD_VIDEO_AV1_LEVEL_5_0;
    else if (samples <= 8912896 && sps <= 534773760) lvl = STD_VIDEO_AV1_LEVEL_5_1;
    else                                             lvl = STD_VIDEO_AV1_LEVEL_5_3;
    return (lvl > maxLvl) ? maxLvl : lvl;
}

/* ============================================================================
 * Per-Instance Direct Vulkan Video Encoder Context
 * ============================================================================ */

typedef struct XeDpbSlotState {
    VkImage                        img;
    VkDeviceMemory                 mem;
    VkImageView                    view;
    VkImageLayout                  layout;
    StdVideoEncodeH264ReferenceInfo h264Ref;
    StdVideoEncodeH265ReferenceInfo h265Ref;
    StdVideoEncodeAV1ReferenceInfo  av1Ref;
    StdVideoEncodeAV1ExtensionHeader av1Ext;
} XeDpbSlotState;

typedef struct XeVEncCtx {
    CMVideoCodecType            codecType;
    VTEncoderSessionRef         session;
    CMVideoFormatDescriptionRef outFmtDesc;
    int32_t                     width;
    int32_t                     height;
    uint32_t                    imgWidth;
    uint32_t                    imgHeight;

    /* Configurable VideoToolbox Compression Properties (protected by propLock) */
    BOOL                        realTime;
    BOOL                        allowFrameReordering;
    BOOL                        allowTemporalCompression;
    BOOL                        constantBitRate;
    int64_t                     averageBitRate;
    XeVEncRateLimit             dataRateLimits[2];
    XeVEncRateWindow            rateWindow; /* encodeQueue */
    double                      quality;                /* <0 unset, [0..1] */
    double                      expectedFrameRate;
    int32_t                     maxKeyFrameInterval;
    double                      maxKeyFrameIntervalDuration;
    int32_t                     minAllowedQp;
    int32_t                     maxAllowedQp;
    int32_t                     maxFrameDelayCount;
    uint32_t                    pendingFrames;
    uint32_t                    pendingEmits;
    pthread_cond_t              frameEmitted;
    pthread_cond_t              emitDrained;
    BOOL                        forceMain10;
    BOOL                        rcDirty;
    CFStringRef                 profileLevel;
    CFStringRef                 h264EntropyMode;
    CFStringRef                 colorPrimaries;
    CFStringRef                 transferFunction;
    CFStringRef                 ycbcrMatrix;
    CFDataRef                   masteringDisplay;
    CFDataRef                   contentLightLevel;

    /* Serialized encodeQueue / emitQueue runtime state */
    pthread_mutex_t             propLock;
    dispatch_queue_t            encodeQueue;
    dispatch_queue_t            emitQueue;
    uint8_t                     encodeQueueTag;
    uint8_t                     emitQueueTag;
    _Atomic uintptr_t           encodeOwnerThread;
    _Atomic uintptr_t           emitOwnerThread;
    _Atomic BOOL                invalidated;
    _Atomic bool                lostReference; /* emitQueue rejected a reference */
    BOOL                        codecOpened;
    BOOL                        want10Bit;
    XeColorTags                 color;
    uint8_t                     mdcv[24];  /* HDR10 metadata as in the HEVC SEI payloads */
    uint8_t                     clli[4];
    bool                        haveMdcv, haveClli;
    int                         gopSize;

    /* Hung GPU wait quarantine (never unlock/free dmaPb while GPU still active) */
    CVPixelBufferRef            hungPb;
    uint64_t                    hungSemVal;
    bool                        gpuHung;
    bool                        hungWaitFence;

    /* Direct Vulkan Video Encode Objects */
    XeVkDevice                 *startVkd;  /* from StartSession until the session closes */
    XeVkDevice                 *vkd;       /* set while the resources below exist */
    CFStringRef                 openProfile;
    int32_t                     openWidth;
    int32_t                     openHeight;
    XeHostMem                   hostMem[4]; /* source image, two reference images, bitstream */
    VkFormat                    vkFmt;
    VkVideoProfileInfoKHR       profile;
    union {
        VkVideoEncodeH264ProfileInfoKHR h264;
        VkVideoEncodeH265ProfileInfoKHR h265;
        VkVideoEncodeAV1ProfileInfoKHR  av1;
    } codecProfile;
    VkVideoProfileListInfoKHR   profileList;

    VkVideoCapabilitiesKHR              videoCaps;
    VkVideoEncodeCapabilitiesKHR        encCaps;
    VkVideoEncodeH264CapabilitiesKHR    h264Caps;
    VkVideoEncodeH265CapabilitiesKHR    h265Caps;
    VkVideoEncodeAV1CapabilitiesKHR     av1Caps;

    VkVideoSessionKHR           videoSession;
    VkDeviceMemory             *sessionMems;
    uint32_t                    sessionMemCount;
    VkVideoSessionParametersKHR sessionParams;

    /* Persistent source image + 2-slot DPB & views (#27) */
    VkImage                     srcImg;
    VkDeviceMemory              srcMem;
    VkImageView                 srcView;
    VkImageLayout               srcLayout;
    XeDpbSlotState              dpb[2];
    int                         lastRefSlot; /* -1 before first keyframe */
    bool                        droppable;   /* no later picture refers to the one just coded */

    /* Bitstream output buffer (dstBufferOffset = 0, targeted invalidate #2) */
    VkBuffer                    bitstreamBuf;
    VkDeviceMemory              bitstreamMem;
    VkDeviceSize                bitstreamSize;
    VkDeviceSize                bitstreamAllocSize;
    bool                        bitstreamCoherent;
    uint8_t                    *bitstreamMap;

    /* Encode command buffer, sync, feedback query */
    VkCommandPool               encCmdPool;
    VkCommandBuffer             encCmdBuf;
    VkFence                     encFence;
    VkSemaphore                 timelineSem;
    uint64_t                    semVal;
    VkQueryPool                 queryPool;

    /* Extracted encoded session parameter bytes (SPS/PPS/VPS/AV1 SeqHdr) */
    uint8_t                    *paramBytes;
    size_t                      paramBytesLen;
    uint8_t                     av1SeqHdrObu[128];
    size_t                      av1SeqHdrObuLen;

    /* Hardware HuC BRC vs software CQP state */
    bool                                    hwBrcActive;
    VkVideoEncodeRateControlModeFlagBitsKHR activeRcMode;
    bool                                    rcNeedsControl;
    bool                                    rcNeedsReset;
    int64_t                                 activeBitrate;
    bool                                    activeCbr;
    double                                  activeFps;

    /* Codec frame counters */
    uint32_t                    h264FrameNum;
    uint32_t                    h264Poc;
    uint16_t                    h264IdrPicId;
    uint32_t                    h264Log2MaxFrameNum;
    uint32_t                    h264Log2MaxPocLsb;
    int32_t                     hevcPoc;
    uint8_t                     av1OrderHint;
    uint8_t                     av1TileCols;
    uint8_t                     av1TileRows;

    /* VTPixelTransferSession color converter (replaces libswscale #22) */
    VTPixelTransferSessionRef   xferSess;
    VTPixelTransferSessionRef   startSess; /* converts on the CPU until the GPU path of xferSess is ready */
    _Atomic bool               *gpuReady;  /* shared with the warm-up; its reference count lies behind it */
    CVPixelBufferRef            convBuf;
    OSType                      convBufFmt;

    /* DMA upload & software RC */
    XeEncVkDmaContext           vkDma;
    XeVEncRateCtrl              rc;
    int64_t                     frameIndex;
    int64_t                     framesSinceKey;
    CMTime                      lastKeyPts;
    BOOL                        haveLastKeyPts;
    CMTime                      lastPts;
    XeVEncFrameClock            frameClock;
} XeVEncCtx;

/* What encoding a frame moves on; put back when the result is thrown away. */
typedef struct XeVEncCodingState {
    uint32_t h264FrameNum;
    uint32_t h264Poc;
    uint16_t h264IdrPicId;
    int32_t  hevcPoc;
    uint8_t  av1OrderHint;
    int      lastRefSlot;
} XeVEncCodingState;

static inline XeVEncCtx *xevenc_ctx(VTVideoEncoderRef enc) {
    if (!enc) return NULL;
    void **slot = (void **)CMBaseObjectGetDerivedStorage(VTVideoEncoderGetCMBaseObject(enc));
    return slot ? (XeVEncCtx *)(*slot) : NULL;
}

static inline XeVEncCtx *xevenc_ctx_base(CMBaseObjectRef obj) {
    if (!obj) return NULL;
    void **slot = (void **)CMBaseObjectGetDerivedStorage(obj);
    return slot ? (XeVEncCtx *)(*slot) : NULL;
}

static const char *xevenc_codec_name(CMVideoCodecType ct) {
    switch (ct) {
        case kCMVideoCodecType_H264: return "h264_vkdirect";
        case kCMVideoCodecType_HEVC: return "hevc_vkdirect";
        case kCMVideoCodecType_AV1:  return "av1_vkdirect";
        default:                     return "unknown";
    }
}

/* ---- Resolution of Colorimetry from Properties + Input Frame ---- */

static void xevenc_resolve_color_tags(XeVEncCtx *c, CVImageBufferRef pb) {
    CFTypeRef cpOwned = NULL, tfOwned = NULL, ymOwned = NULL;
    CFStringRef cp = NULL, tf = NULL, ym = NULL;
    pthread_mutex_lock(&c->propLock);
    if (c->colorPrimaries)   { cpOwned = CFRetain(c->colorPrimaries);   cp = (CFStringRef)cpOwned; }
    if (c->transferFunction) { tfOwned = CFRetain(c->transferFunction); tf = (CFStringRef)tfOwned; }
    if (c->ycbcrMatrix)      { ymOwned = CFRetain(c->ycbcrMatrix);      ym = (CFStringRef)ymOwned; }
    pthread_mutex_unlock(&c->propLock);

    if (!cp && pb) {
        cpOwned = CVBufferCopyAttachment(pb, kCVImageBufferColorPrimariesKey, NULL);
        if (cpOwned && CFGetTypeID(cpOwned) == CFStringGetTypeID()) cp = (CFStringRef)cpOwned;
    }
    if (!tf && pb) {
        tfOwned = CVBufferCopyAttachment(pb, kCVImageBufferTransferFunctionKey, NULL);
        if (tfOwned && CFGetTypeID(tfOwned) == CFStringGetTypeID()) tf = (CFStringRef)tfOwned;
    }
    if (!ym && pb) {
        ymOwned = CVBufferCopyAttachment(pb, kCVImageBufferYCbCrMatrixKey, NULL);
        if (ymOwned && CFGetTypeID(ymOwned) == CFStringGetTypeID()) ym = (CFStringRef)ymOwned;
    }

    /* CoreVideo knows the code points of all its colour names; 2 means "unspecified". */
    XeColorTags t = {0};
    const bool hd = c->height >= 720;
    int cpCode = cp ? CVColorPrimariesGetIntegerCodePointForString(cp) : 2;
    int tfCode = tf ? CVTransferFunctionGetIntegerCodePointForString(tf) : 2;
    int ymCode = ym ? CVYCbCrMatrixGetIntegerCodePointForString(ym) : 2;
    if (cpCode == 2) cpCode = hd ? 1 : 6;
    if (tfCode == 2) tfCode = 1;
    if (ymCode == 2) ymCode = hd ? 1 : 6;
    t.primaries   = (uint8_t)cpCode;
    t.transfer    = (uint8_t)tfCode;
    t.matrix      = (uint8_t)ymCode;
    t.cfPrimaries = CVColorPrimariesGetStringForIntegerCodePoint(cpCode);
    t.cfTransfer  = CVTransferFunctionGetStringForIntegerCodePoint(tfCode);
    t.cfMatrix    = CVYCbCrMatrixGetStringForIntegerCodePoint(ymCode);

    if (cpOwned) CFRelease(cpOwned);
    if (tfOwned) CFRelease(tfOwned);
    if (ymOwned) CFRelease(ymOwned);

    OSType pf = pb ? CVPixelBufferGetPixelFormatType(pb) : 0;
    t.fullRange = xevenc_is_full_range_cv_format(pf);
    c->color = t;
}

static OSStatus xevenc_resolve_hdr(XeVEncCtx *c, CVImageBufferRef pb) {
    /* HDR10 data set on the session counts first, then what the frame carries. */
    CFDataRef hdr[2] = { NULL, NULL };
    pthread_mutex_lock(&c->propLock);
    if (c->masteringDisplay)  hdr[0] = (CFDataRef)CFRetain(c->masteringDisplay);
    if (c->contentLightLevel) hdr[1] = (CFDataRef)CFRetain(c->contentLightLevel);
    pthread_mutex_unlock(&c->propLock);
    const CFStringRef hdrKeys[2] = { kCVImageBufferMasteringDisplayColorVolumeKey, kCVImageBufferContentLightLevelInfoKey };
    const CFStringRef extKeys[2] = { kCMFormatDescriptionExtension_MasteringDisplayColorVolume, kCMFormatDescriptionExtension_ContentLightLevelInfo };
    CFMutableDictionaryRef ext = NULL;
    uint8_t *const hdrTo[2] = { c->mdcv, c->clli };
    bool *const hdrHave[2] = { &c->haveMdcv, &c->haveClli };
    for (int i = 0; i < 2; i++) {
        if (!hdr[i] && pb) hdr[i] = (CFDataRef)CVBufferCopyAttachment(pb, hdrKeys[i], NULL);
        const CFIndex length = hdr[i] && CFGetTypeID(hdr[i]) == CFDataGetTypeID() ? CFDataGetLength(hdr[i]) : 0;
        *hdrHave[i] = xevenc_hdr_size_valid(i == 0, length);
        if (*hdrHave[i]) CFDataGetBytes(hdr[i], CFRangeMake(0, length), hdrTo[i]);
        /* Keep the configuration atom and all other extensions when HDR changes on a key frame. */
        CFTypeRef old = c->outFmtDesc ? CMFormatDescriptionGetExtension(c->outFmtDesc, extKeys[i]) : NULL;
        if (c->outFmtDesc && (*hdrHave[i] ? !old || !CFEqual(old, hdr[i]) : old != NULL)) {
            if (!ext) ext = CFDictionaryCreateMutableCopy(NULL, 0, CMFormatDescriptionGetExtensions(c->outFmtDesc));
            if (!ext) {
                for (; i < 2; i++) if (hdr[i]) CFRelease(hdr[i]);
                return kVTAllocationFailedErr;
            }
            if (*hdrHave[i]) CFDictionarySetValue(ext, extKeys[i], hdr[i]);
            else CFDictionaryRemoveValue(ext, extKeys[i]);
        }
        if (hdr[i]) CFRelease(hdr[i]);
    }
    if (!ext) return noErr;
    CMVideoFormatDescriptionRef fmt = NULL;
    OSStatus st = CMVideoFormatDescriptionCreate(NULL, c->codecType, c->width, c->height, ext, &fmt);
    CFRelease(ext);
    if (st != noErr) return st;
    CFRelease(c->outFmtDesc);
    c->outFmtDesc = fmt;
    return noErr;
}

/* ---- Vulkan Image & Resource Allocation Helpers ---- */

/* The kernel driver makes and maps its own buffers page by page: 62 MB for a 4K session took 200 ms and held up the first
 * frames. Handing in pages of this process costs a quarter of that. A driver that refuses them gets an ordinary allocation.
 * *memTypeFlags holds the properties of memType on entry and those of the memory that was taken on return. */
static VkResult xevenc_alloc_memory(XeVkDevice *vkd, const VkMemoryRequirements *req, uint32_t memType,
                                    VkMemoryPropertyFlags *memTypeFlags, VkDeviceMemory *mem, XeHostMem *host) {
    const vm_size_t align = vkd->minHostAlign > vkd->pageSize ? vkd->minHostAlign : vkd->pageSize;
    *host = (XeHostMem){0};
    if (vkd->hasExtHostMem && align > 0u && align == vkd->pageSize &&
        req->size > 0u && req->size <= SIZE_MAX - (align - 1u)) {
        const vm_size_t size = ((vm_size_t)req->size + align - 1u) / align * align;
        if (vm_allocate(mach_task_self(), &host->addr, size, VM_FLAGS_ANYWHERE) == KERN_SUCCESS && host->addr) {
            host->size = size;
            VkMemoryHostPointerPropertiesEXT props = { .sType = VK_STRUCTURE_TYPE_MEMORY_HOST_POINTER_PROPERTIES_EXT };
            VkImportMemoryHostPointerInfoEXT import = {
                .sType        = VK_STRUCTURE_TYPE_IMPORT_MEMORY_HOST_POINTER_INFO_EXT,
                .handleType   = VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT,
                .pHostPointer = (void *)host->addr,
            };
            VkMemoryAllocateInfo info = {
                .sType          = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
                .pNext          = &import,
                .allocationSize = size,
            };
            if (vkd->pGetMemoryHostPointerPropertiesEXT(vkd->dev, import.handleType, import.pHostPointer, &props) == VK_SUCCESS) {
                info.memoryTypeIndex = xevenc_vkdma_select_coherent_mem_type(&vkd->memProps, req->memoryTypeBits,
                                                                             props.memoryTypeBits);
                if (info.memoryTypeIndex != UINT32_MAX && vkd->pAllocateMemory(vkd->dev, &info, NULL, mem) == VK_SUCCESS) {
                    *memTypeFlags = vkd->memProps.memoryTypes[info.memoryTypeIndex].propertyFlags;
                    return VK_SUCCESS;
                }
            }
            xevenc_free_host_mem(host);
        }
    }
    VkMemoryAllocateInfo info = {
        .sType           = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize  = req->size,
        .memoryTypeIndex = memType,
    };
    return vkd->pAllocateMemory(vkd->dev, &info, NULL, mem);
}

static bool xevenc_create_video_image(XeVEncCtx *c,
                                      uint32_t w, uint32_t h,
                                      VkImageUsageFlags usage,
                                      VkImageCreateFlags createFlags,
                                      bool concurrentXfer,
                                      VkImage *outImg,
                                      VkDeviceMemory *outMem,
                                      XeHostMem *host,
                                      VkImageView *outView,
                                      VkImageUsageFlags viewUsage) {
    XeVkDevice *vkd = c->vkd;
    uint32_t qfIndices[2] = { vkd->xferQueueFamily, vkd->encQueueFamily };
    bool useConc = concurrentXfer && (vkd->xferQueueFamily != vkd->encQueueFamily);

    VkImageCreateInfo imgInfo = {
        .sType                 = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
        .pNext                 = &c->profileList,
        .flags                 = createFlags,
        .imageType             = VK_IMAGE_TYPE_2D,
        .format                = c->vkFmt,
        .extent                = { w, h, 1u },
        .mipLevels             = 1u,
        .arrayLayers           = 1u,
        .samples               = VK_SAMPLE_COUNT_1_BIT,
        .tiling                = VK_IMAGE_TILING_OPTIMAL,
        .usage                 = usage,
        .sharingMode           = useConc ? VK_SHARING_MODE_CONCURRENT : VK_SHARING_MODE_EXCLUSIVE,
        .queueFamilyIndexCount = useConc ? 2u : 0u,
        .pQueueFamilyIndices   = useConc ? qfIndices : NULL,
        .initialLayout         = VK_IMAGE_LAYOUT_UNDEFINED,
    };

    VkImage img = VK_NULL_HANDLE;
    if (vkd->pCreateImage(vkd->dev, &imgInfo, NULL, &img) != VK_SUCCESS)
        return false;

    VkMemoryRequirements req;
    vkd->pGetImageMemoryRequirements(vkd->dev, img, &req);
    uint32_t memType = xevenc_select_mem_type(&vkd->memProps, req.memoryTypeBits,
                                              VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, 0u, NULL);
    if (memType == UINT32_MAX) {
        memType = xevenc_select_mem_type(&vkd->memProps, req.memoryTypeBits, 0u, 0u, NULL);
    }
    if (memType == UINT32_MAX) {
        vkd->pDestroyImage(vkd->dev, img, NULL);
        return false;
    }

    VkMemoryPropertyFlags memFlags = 0u;
    VkDeviceMemory mem = VK_NULL_HANDLE;
    if (xevenc_alloc_memory(vkd, &req, memType, &memFlags, &mem, host) != VK_SUCCESS) {
        vkd->pDestroyImage(vkd->dev, img, NULL);
        return false;
    }
    if (vkd->pBindImageMemory(vkd->dev, img, mem, 0u) != VK_SUCCESS) {
        vkd->pDestroyImage(vkd->dev, img, NULL);
        vkd->pFreeMemory(vkd->dev, mem, NULL);
        xevenc_free_host_mem(host);
        return false;
    }

    VkImageViewUsageCreateInfo ivUsage = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO,
        .usage = viewUsage,
    };
    VkImageViewCreateInfo viewInfo = {
        .sType            = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        .pNext            = (viewUsage != 0u) ? &ivUsage : NULL,
        .image            = img,
        .viewType         = VK_IMAGE_VIEW_TYPE_2D,
        .format           = c->vkFmt,
        .components       = {
            VK_COMPONENT_SWIZZLE_IDENTITY, VK_COMPONENT_SWIZZLE_IDENTITY,
            VK_COMPONENT_SWIZZLE_IDENTITY, VK_COMPONENT_SWIZZLE_IDENTITY,
        },
        .subresourceRange = {
            .aspectMask     = VK_IMAGE_ASPECT_COLOR_BIT,
            .baseMipLevel   = 0u,
            .levelCount     = 1u,
            .baseArrayLayer = 0u,
            .layerCount     = 1u,
        },
    };
    VkImageView view = VK_NULL_HANDLE;
    if (vkd->pCreateImageView(vkd->dev, &viewInfo, NULL, &view) != VK_SUCCESS) {
        vkd->pDestroyImage(vkd->dev, img, NULL);
        vkd->pFreeMemory(vkd->dev, mem, NULL);
        xevenc_free_host_mem(host);
        return false;
    }

    *outImg  = img;
    *outMem  = mem;
    *outView = view;
    return true;
}

/* Poll/wait for a previously timed-out GPU submission before touching its dmaPb or Vulkan handles. */
static bool xevenc_try_reap_hung_gpu_locked(XeVEncCtx *c, uint64_t timeoutNs) {
    if (!c || !c->gpuHung) return true;
    XeVkDevice *vkd = c->vkd;
    bool stopped = true;
    if (vkd && vkd->dev != VK_NULL_HANDLE) {
        VkResult wr = VK_SUCCESS;
        if (c->hungWaitFence && c->encFence != VK_NULL_HANDLE) {
            wr = vkd->pWaitForFences(vkd->dev, 1u, &c->encFence, VK_TRUE, timeoutNs);
        } else if (c->timelineSem != VK_NULL_HANDLE) {
            VkSemaphoreWaitInfo wi = {
                .sType          = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO,
                .semaphoreCount = 1u,
                .pSemaphores    = &c->timelineSem,
                .pValues        = &c->hungSemVal,
            };
            wr = vkd->pWaitSemaphores(vkd->dev, &wi, timeoutNs);
        }
        if (wr == VK_ERROR_DEVICE_LOST) {
            xevenc_retire_vk_device(vkd);   /* its context is gone and runs nothing any more: the next frame opens a new device */
        } else if (wr != VK_SUCCESS) {
            stopped = false;
        }
    }
    if (stopped) {
        if (c->hungPb) {
            CVPixelBufferUnlockBaseAddress(c->hungPb, kCVPixelBufferLock_ReadOnly);
            CFRelease(c->hungPb);
            c->hungPb = NULL;
        }
        c->gpuHung = false;
        c->hungWaitFence = false;
        c->hungSemVal = 0u;
    }
    return stopped;
}

/* ---- Session Teardown (100% Idempotent, Zeroes All Handles) ---- */

static _Atomic int *xevenc_ready_refs(_Atomic bool *ready) {
    return (_Atomic int *)(void *)((char *)ready + sizeof(int));
}

static void xevenc_release_ready(_Atomic bool *ready) {
    if (atomic_fetch_sub_explicit(xevenc_ready_refs(ready), 1, memory_order_acq_rel) == 1) free((void *)ready);
}

static void xevenc_drop_start_transfer(XeVEncCtx *c) {
    if (c->startSess) {
        VTPixelTransferSessionInvalidate(c->startSess);
        CFRelease(c->startSess);
        c->startSess = NULL;
    }
    if (c->gpuReady) {
        xevenc_release_ready(c->gpuReady);
        c->gpuReady = NULL;
    }
}

static void xevenc_close_codec_locked(XeVEncCtx *c) {
    if (!c) return;
    if (c->startVkd) {
        xevenc_release_vk_device(c->startVkd);
        c->startVkd = NULL;
    }
    XeVkDevice *vkd = c->vkd;

    if (c->gpuHung) {
        (void)xevenc_try_reap_hung_gpu_locked(c, 2000000000ULL);
    }

    if (c->gpuHung && vkd && vkd->dev != VK_NULL_HANDLE) {
        /* GPU still has in-flight DMA/encode referencing hungPb and Vulkan objects.
         * Never unlock hungPb or vkDestroy active handles early; detach a reaper that
         * waits until fence/sem signals or VK_ERROR_DEVICE_LOST before releasing vkd. */
        CVPixelBufferRef hungPb = c->hungPb;
        VkFence hungFence = c->hungWaitFence ? c->encFence : VK_NULL_HANDLE;
        VkSemaphore hungSem = (!c->hungWaitFence) ? c->timelineSem : VK_NULL_HANDLE;
        uint64_t hungSemVal = c->hungSemVal;
        c->hungPb = NULL;
        c->gpuHung = false;
        c->hungWaitFence = false;
        c->hungSemVal = 0u;
        xevenc_vkdma_abandon_context(&c->vkDma);
        c->encFence = VK_NULL_HANDLE;
        c->timelineSem = VK_NULL_HANDLE;
        c->queryPool = VK_NULL_HANDLE;
        c->bitstreamMap = NULL;
        c->bitstreamBuf = VK_NULL_HANDLE;
        c->bitstreamMem = VK_NULL_HANDLE;
        c->srcView = VK_NULL_HANDLE;
        c->srcImg = VK_NULL_HANDLE;
        c->srcMem = VK_NULL_HANDLE;
        for (int i = 0; i < 2; i++) {
            c->dpb[i].view = VK_NULL_HANDLE;
            c->dpb[i].img = VK_NULL_HANDLE;
            c->dpb[i].mem = VK_NULL_HANDLE;
            c->dpb[i].layout = VK_IMAGE_LAYOUT_UNDEFINED;
        }
        c->sessionParams = VK_NULL_HANDLE;
        c->videoSession = VK_NULL_HANDLE;
        if (c->sessionMems) { free(c->sessionMems); c->sessionMems = NULL; }
        c->sessionMemCount = 0u;
        c->encCmdPool = VK_NULL_HANDLE;
        c->encCmdBuf = VK_NULL_HANDLE;
        c->vkd = NULL;
        struct { XeHostMem mem[4]; } host;
        memcpy(host.mem, c->hostMem, sizeof host.mem);
        memset(c->hostMem, 0, sizeof c->hostMem);
        xevenc_retire_vk_device(vkd);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            bool done = false;
            for (int tries = 0; tries < 60 && !done; tries++) {
                VkResult wr = VK_SUCCESS;
                if (hungFence != VK_NULL_HANDLE) {
                    wr = vkd->pWaitForFences(vkd->dev, 1u, &hungFence, VK_TRUE, 1000000000ULL);
                } else if (hungSem != VK_NULL_HANDLE) {
                    VkSemaphoreWaitInfo wi = {
                        .sType          = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO,
                        .semaphoreCount = 1u,
                        .pSemaphores    = &hungSem,
                        .pValues        = &hungSemVal,
                    };
                    wr = vkd->pWaitSemaphores(vkd->dev, &wi, 1000000000ULL);
                }
                done = wr == VK_SUCCESS || wr == VK_ERROR_DEVICE_LOST;
            }
            if (done) {
                if (hungPb) {
                    CVPixelBufferUnlockBaseAddress(hungPb, kCVPixelBufferLock_ReadOnly);
                    CFRelease(hungPb);
                }
                xevenc_vk_defer_host_mem(vkd, host.mem);
                xevenc_release_vk_device(vkd);
            } else {
                os_log_error(OS_LOG_DEFAULT, "XeVEnc: GPU remained hung >60s; keeping DMA/host buffers pinned to avoid UAF");
            }
        });
    } else {
        bool gpuIdle = true;
        if (vkd && vkd->dev != VK_NULL_HANDLE) {
            if (__atomic_load_n(&vkd->deviceLost, __ATOMIC_ACQUIRE) || !vkd->pQueueWaitIdle) {
                gpuIdle = false;
            } else {
                if (vkd->encQueue != VK_NULL_HANDLE) {
                    pthread_mutex_lock(&vkd->encQueueMtx);
                    VkResult qr = vkd->pQueueWaitIdle(vkd->encQueue);
                    pthread_mutex_unlock(&vkd->encQueueMtx);
                    if (qr != VK_SUCCESS) {
                        gpuIdle = false;
                        if (qr == VK_ERROR_DEVICE_LOST) xevenc_retire_vk_device(vkd);
                    }
                }
                if (gpuIdle && vkd->xferQueue != VK_NULL_HANDLE && vkd->xferQueueFamily != vkd->encQueueFamily &&
                    !__atomic_load_n(&vkd->deviceLost, __ATOMIC_ACQUIRE)) {
                    pthread_mutex_lock(vkd->xferQueueMtxPtr);
                    VkResult qr = vkd->pQueueWaitIdle(vkd->xferQueue);
                    pthread_mutex_unlock(vkd->xferQueueMtxPtr);
                    if (qr != VK_SUCCESS) {
                        gpuIdle = false;
                        if (qr == VK_ERROR_DEVICE_LOST) xevenc_retire_vk_device(vkd);
                    }
                }
                if (__atomic_load_n(&vkd->deviceLost, __ATOMIC_ACQUIRE))
                    gpuIdle = false;
            }
        }

        xevenc_vkdma_destroy_context(&c->vkDma);

        if (vkd && vkd->dev != VK_NULL_HANDLE) {
            VkDevice dev = vkd->dev;
            if (c->encFence != VK_NULL_HANDLE) {
                vkd->pDestroyFence(dev, c->encFence, NULL);
                c->encFence = VK_NULL_HANDLE;
            }
            if (c->timelineSem != VK_NULL_HANDLE) {
                vkd->pDestroySemaphore(dev, c->timelineSem, NULL);
                c->timelineSem = VK_NULL_HANDLE;
            }
            if (c->queryPool != VK_NULL_HANDLE) {
                vkd->pDestroyQueryPool(dev, c->queryPool, NULL);
                c->queryPool = VK_NULL_HANDLE;
            }
            if (c->bitstreamMap && c->bitstreamMem != VK_NULL_HANDLE) {
                vkd->pUnmapMemory(dev, c->bitstreamMem);
                c->bitstreamMap = NULL;
            }
            if (c->bitstreamBuf != VK_NULL_HANDLE) {
                vkd->pDestroyBuffer(dev, c->bitstreamBuf, NULL);
                c->bitstreamBuf = VK_NULL_HANDLE;
            }
            if (c->bitstreamMem != VK_NULL_HANDLE) {
                vkd->pFreeMemory(dev, c->bitstreamMem, NULL);
                c->bitstreamMem = VK_NULL_HANDLE;
            }
            if (c->srcView != VK_NULL_HANDLE) {
                vkd->pDestroyImageView(dev, c->srcView, NULL);
                c->srcView = VK_NULL_HANDLE;
            }
            if (c->srcImg != VK_NULL_HANDLE) {
                vkd->pDestroyImage(dev, c->srcImg, NULL);
                c->srcImg = VK_NULL_HANDLE;
            }
            if (c->srcMem != VK_NULL_HANDLE) {
                vkd->pFreeMemory(dev, c->srcMem, NULL);
                c->srcMem = VK_NULL_HANDLE;
            }
            for (int i = 0; i < 2; i++) {
                if (c->dpb[i].view != VK_NULL_HANDLE) {
                    vkd->pDestroyImageView(dev, c->dpb[i].view, NULL);
                    c->dpb[i].view = VK_NULL_HANDLE;
                }
                if (c->dpb[i].img != VK_NULL_HANDLE) {
                    vkd->pDestroyImage(dev, c->dpb[i].img, NULL);
                    c->dpb[i].img = VK_NULL_HANDLE;
                }
                if (c->dpb[i].mem != VK_NULL_HANDLE) {
                    vkd->pFreeMemory(dev, c->dpb[i].mem, NULL);
                    c->dpb[i].mem = VK_NULL_HANDLE;
                }
                c->dpb[i].layout = VK_IMAGE_LAYOUT_UNDEFINED;
            }
            if (c->sessionParams != VK_NULL_HANDLE) {
                vkd->pDestroyVideoSessionParams(dev, c->sessionParams, NULL);
                c->sessionParams = VK_NULL_HANDLE;
            }
            if (c->videoSession != VK_NULL_HANDLE) {
                vkd->pDestroyVideoSession(dev, c->videoSession, NULL);
                c->videoSession = VK_NULL_HANDLE;
            }
            if (c->sessionMems) {
                for (uint32_t i = 0; i < c->sessionMemCount; i++) {
                    if (c->sessionMems[i] != VK_NULL_HANDLE)
                        vkd->pFreeMemory(dev, c->sessionMems[i], NULL);
                }
                free(c->sessionMems);
                c->sessionMems = NULL;
                c->sessionMemCount = 0u;
            }
            if (c->encCmdPool != VK_NULL_HANDLE) {
                vkd->pDestroyCommandPool(dev, c->encCmdPool, NULL);
                c->encCmdPool = VK_NULL_HANDLE;
                c->encCmdBuf = VK_NULL_HANDLE;
            }
        }
        if (gpuIdle) {
            for (int i = 0; i < 4; i++) xevenc_free_host_mem(&c->hostMem[i]);
        } else {   /* lost or busy: the pages stay until the device is destroyed */
            xevenc_vk_defer_host_mem(vkd, c->hostMem);
            memset(c->hostMem, 0, sizeof c->hostMem);
        }
        if (vkd) {
            c->vkd = NULL;
            xevenc_release_vk_device(vkd);
        }
    }
    if (c->openProfile) { CFRelease(c->openProfile); c->openProfile = NULL; }
    c->openWidth = 0;
    c->openHeight = 0;

    if (c->outFmtDesc) {
        CFRelease(c->outFmtDesc);
        c->outFmtDesc = NULL;
    }
    const bool warming = c->gpuReady && !atomic_load_explicit(c->gpuReady, memory_order_acquire);
    xevenc_drop_start_transfer(c);
    if (c->xferSess) {
        if (!warming) VTPixelTransferSessionInvalidate(c->xferSess); /* else the warm-up holds the last reference */
        CFRelease(c->xferSess);
        c->xferSess = NULL;
    }
    if (c->convBuf) {
        CFRelease(c->convBuf);
        c->convBuf = NULL;
        c->convBufFmt = 0;
    }
    if (c->paramBytes) {
        free(c->paramBytes);
        c->paramBytes = NULL;
        c->paramBytesLen = 0u;
    }
    c->av1SeqHdrObuLen = 0u;
    c->lastRefSlot = -1;
    c->codecOpened = NO;
}

/* ---- Build Format Description & Codec Session Parameters ---- */

static CFDictionaryRef xevenc_copy_format_extensions(XeVEncCtx *c, CFStringRef atomKey,
                                                     const uint8_t *atomBytes, size_t atomLen) {
    CFMutableDictionaryRef ext = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                           &kCFTypeDictionaryKeyCallBacks,
                                                           &kCFTypeDictionaryValueCallBacks);
    if (!ext) return NULL;
    if (atomKey && atomBytes && atomLen > 0u) {
        CFDataRef atomData = CFDataCreate(kCFAllocatorDefault, atomBytes, (CFIndex)atomLen);
        if (atomData) {
            CFDictionaryRef atoms = CFDictionaryCreate(kCFAllocatorDefault,
                                                       (const void **)&atomKey,
                                                       (const void **)&atomData, 1,
                                                       &kCFTypeDictionaryKeyCallBacks,
                                                       &kCFTypeDictionaryValueCallBacks);
            if (atoms) {
                CFDictionarySetValue(ext, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms, atoms);
                CFRelease(atoms);
            }
            CFRelease(atomData);
        }
    }
    pthread_mutex_lock(&c->propLock);
    CFStringRef cp = c->colorPrimaries ? c->colorPrimaries : c->color.cfPrimaries;
    CFStringRef tf = c->transferFunction ? c->transferFunction : c->color.cfTransfer;
    CFStringRef ym = c->ycbcrMatrix ? c->ycbcrMatrix : c->color.cfMatrix;
    if (cp) CFDictionarySetValue(ext, kCMFormatDescriptionExtension_ColorPrimaries, cp);
    if (tf) CFDictionarySetValue(ext, kCMFormatDescriptionExtension_TransferFunction, tf);
    if (ym) CFDictionarySetValue(ext, kCMFormatDescriptionExtension_YCbCrMatrix, ym);
    if (c->color.fullRange)
        CFDictionarySetValue(ext, kCMFormatDescriptionExtension_FullRangeVideo, kCFBooleanTrue);
    pthread_mutex_unlock(&c->propLock);
    CFDataRef mdcv = c->haveMdcv ? CFDataCreate(NULL, c->mdcv, sizeof c->mdcv) : NULL;
    CFDataRef clli = c->haveClli ? CFDataCreate(NULL, c->clli, sizeof c->clli) : NULL;
    if (mdcv) { CFDictionarySetValue(ext, kCMFormatDescriptionExtension_MasteringDisplayColorVolume, mdcv); CFRelease(mdcv); }
    if (clli) { CFDictionarySetValue(ext, kCMFormatDescriptionExtension_ContentLightLevelInfo, clli); CFRelease(clli); }
    if (c->want10Bit) {
        int32_t bits = 10;
        CFNumberRef bn = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &bits);
        if (bn) {
            CFDictionarySetValue(ext, CFSTR("BitsPerComponent"), bn);
            CFRelease(bn);
        }
    }
    return ext;
}

static bool xevenc_set_requested_format_size(XeVEncCtx *c) {
    if (!c->outFmtDesc) return false;
    const CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(c->outFmtDesc);
    if (dim.width == c->width && dim.height == c->height) return true;

    /* The parameter sets describe the chroma-aligned crop; keep their configuration atom. */
    CMVideoFormatDescriptionRef fmt = NULL;
    OSStatus st = CMVideoFormatDescriptionCreate(kCFAllocatorDefault, c->codecType, c->width, c->height,
                                                CMFormatDescriptionGetExtensions(c->outFmtDesc), &fmt);
    CFRelease(c->outFmtDesc);
    c->outFmtDesc = fmt;
    return st == noErr && fmt != NULL;
}

static bool xevenc_init_session_params_and_fmtdesc(XeVEncCtx *c, double fps, BOOL useCavlc, double peakRate) {
    XeVkDevice *vkd = c->vkd;
    const uint32_t fpsNum = (uint32_t)llround((fps >= 1.0 && fps <= 240.0 ? fps : 30.0) * 1000.0);
    const uint32_t fpsDen = 1000u;

    if (c->codecType == kCMVideoCodecType_H264) {
        const uint32_t mbW = (uint32_t)((c->width + 15) / 16);
        const uint32_t mbH = (uint32_t)((c->height + 15) / 16);
        const uint32_t codedW = mbW * 16u;
        const uint32_t codedH = mbH * 16u;
        const StdVideoH264ProfileIdc profIdc = c->codecProfile.h264.stdProfileIdc;
        const bool isBaseline = (profIdc == STD_VIDEO_H264_PROFILE_IDC_BASELINE);
        const bool isHigh = (profIdc == STD_VIDEO_H264_PROFILE_IDC_HIGH);
        const bool useCabac = (!isBaseline && !useCavlc);
        const bool constrainedHigh = c->openProfile && CFStringFind(c->openProfile, CFSTR("ConstrainedHigh"), 0).location != kCFNotFound;

        /* Vulkan uses an enum, not the level_idc written to the SPS. */
        static const StdVideoH264LevelIdc levels[] = {
            STD_VIDEO_H264_LEVEL_IDC_1_3, STD_VIDEO_H264_LEVEL_IDC_3_0, STD_VIDEO_H264_LEVEL_IDC_3_1,
            STD_VIDEO_H264_LEVEL_IDC_3_2, STD_VIDEO_H264_LEVEL_IDC_4_0, STD_VIDEO_H264_LEVEL_IDC_4_1,
            STD_VIDEO_H264_LEVEL_IDC_4_2, STD_VIDEO_H264_LEVEL_IDC_5_0, STD_VIDEO_H264_LEVEL_IDC_5_1,
            STD_VIDEO_H264_LEVEL_IDC_5_2 };
        const size_t count = sizeof levels / sizeof levels[0];
        _Static_assert(sizeof levels / sizeof levels[0] == sizeof xevenc_h264_levels / sizeof xevenc_h264_levels[0], "H.264 levels");
        int maxLevel = 0;
        for (size_t i = 0; i < count && levels[i] <= c->h264Caps.maxLevelIdc; i++)
            maxLevel = xevenc_h264_levels[i].name;
        const int named = xevenc_h264_profile_level(c->openProfile);
        const int chosen = xevenc_choose_h264_level(mbW * mbH, fps, peakRate, isHigh, named, maxLevel);
        size_t index = 0;
        while (index < count && xevenc_h264_levels[index].name != chosen) index++;
        if (index == count) return false;
        const StdVideoH264LevelIdc level = levels[index];

        c->h264Log2MaxFrameNum = 8u; /* log2_max_frame_num_minus4 = 4 -> mod 256 */
        c->h264Log2MaxPocLsb   = 10u; /* log2_max_pic_order_cnt_lsb_minus4 = 6 -> mod 1024 */

        StdVideoH264SequenceParameterSetVui vui = {
            .flags = {
                .video_signal_type_present_flag = 1,
                .video_full_range_flag          = c->color.fullRange ? 1u : 0u,
                .color_description_present_flag = 1,
                .timing_info_present_flag       = 1,
                .bitstream_restriction_flag     = 1,
            },
            .video_format             = 5u, /* Unspecified */
            .colour_primaries         = c->color.primaries,
            .transfer_characteristics = c->color.transfer,
            .matrix_coefficients      = c->color.matrix,
            .num_units_in_tick        = fpsDen,
            .time_scale               = fpsNum * 2u,
            .max_num_reorder_frames   = 0u,
            .max_dec_frame_buffering  = 1u,
        };

        StdVideoH264SequenceParameterSet sps = {
            .flags = {
                .constraint_set0_flag        = isBaseline ? 1u : 0u,
                .constraint_set1_flag        = (isBaseline || profIdc == STD_VIDEO_H264_PROFILE_IDC_MAIN) ? 1u : 0u,
                .constraint_set4_flag        = constrainedHigh ? 1u : 0u,
                .constraint_set5_flag        = constrainedHigh ? 1u : 0u,
                .direct_8x8_inference_flag   = 1u,
                .frame_mbs_only_flag         = 1u,
                .frame_cropping_flag         = (codedW > (uint32_t)c->width || codedH > (uint32_t)c->height) ? 1u : 0u,
                .vui_parameters_present_flag = 1u,
            },
            .profile_idc                        = profIdc,
            .level_idc                          = level,
            .chroma_format_idc                  = STD_VIDEO_H264_CHROMA_FORMAT_IDC_420,
            .seq_parameter_set_id               = 0u,
            .log2_max_frame_num_minus4          = (uint8_t)(c->h264Log2MaxFrameNum - 4u),
            .pic_order_cnt_type                 = STD_VIDEO_H264_POC_TYPE_0,
            .log2_max_pic_order_cnt_lsb_minus4  = (uint8_t)(c->h264Log2MaxPocLsb - 4u),
            .max_num_ref_frames                 = 1u,
            .pic_width_in_mbs_minus1            = mbW - 1u,
            .pic_height_in_map_units_minus1     = mbH - 1u,
            .frame_crop_right_offset            = (codedW - (uint32_t)c->width) / 2u,
            .frame_crop_bottom_offset           = (codedH - (uint32_t)c->height) / 2u,
            .pSequenceParameterSetVui           = &vui,
        };

        StdVideoH264PictureParameterSet pps = {
            .flags = {
                .transform_8x8_mode_flag              = isHigh ? 1u : 0u,
                .deblocking_filter_control_present_flag = 1u,
                .entropy_coding_mode_flag             = useCabac ? 1u : 0u,
            },
            .seq_parameter_set_id                 = 0u,
            .pic_parameter_set_id                 = 0u,
            .num_ref_idx_l0_default_active_minus1 = 0u,
            .num_ref_idx_l1_default_active_minus1 = 0u,
            .weighted_bipred_idc                  = STD_VIDEO_H264_WEIGHTED_BIPRED_IDC_DEFAULT,
            .pic_init_qp_minus26                  = 0,
        };

        VkVideoEncodeH264SessionParametersAddInfoKHR addInfo = {
            .sType       = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_SESSION_PARAMETERS_ADD_INFO_KHR,
            .stdSPSCount = 1u,
            .pStdSPSs    = &sps,
            .stdPPSCount = 1u,
            .pStdPPSs    = &pps,
        };
        VkVideoEncodeH264SessionParametersCreateInfoKHR codecParams = {
            .sType              = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .maxStdSPSCount     = 1u,
            .maxStdPPSCount     = 1u,
            .pParametersAddInfo = &addInfo,
        };
        VkVideoEncodeQualityLevelInfoKHR qlInfo = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_ENCODE_QUALITY_LEVEL_INFO_KHR,
            .pNext        = &codecParams,
            .qualityLevel = 0u,
        };
        VkVideoSessionParametersCreateInfoKHR spInfo = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .pNext        = &qlInfo,
            .videoSession = c->videoSession,
        };
        if (vkd->pCreateVideoSessionParams(vkd->dev, &spInfo, NULL, &c->sessionParams) != VK_SUCCESS)
            return false;

        VkVideoEncodeH264SessionParametersGetInfoKHR h264Get = {
            .sType       = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_SESSION_PARAMETERS_GET_INFO_KHR,
            .writeStdSPS = VK_TRUE,
            .writeStdPPS = VK_TRUE,
            .stdSPSId    = 0u,
            .stdPPSId    = 0u,
        };
        VkVideoEncodeSessionParametersGetInfoKHR getInfo = {
            .sType                  = VK_STRUCTURE_TYPE_VIDEO_ENCODE_SESSION_PARAMETERS_GET_INFO_KHR,
            .pNext                  = &h264Get,
            .videoSessionParameters = c->sessionParams,
        };
        VkVideoEncodeH264SessionParametersFeedbackInfoKHR h264Fb = {
            .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_SESSION_PARAMETERS_FEEDBACK_INFO_KHR,
        };
        VkVideoEncodeSessionParametersFeedbackInfoKHR fbInfo = {
            .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_SESSION_PARAMETERS_FEEDBACK_INFO_KHR,
            .pNext = &h264Fb,
        };
        size_t sz = 0u;
        VkResult vr = vkd->pGetEncodedVideoSessionParams(vkd->dev, &getInfo, &fbInfo, &sz, NULL);
        if ((vr != VK_SUCCESS && vr != VK_INCOMPLETE) || sz == 0u) return false;
        c->paramBytes = (uint8_t *)malloc(sz);
        if (!c->paramBytes) return false;
        vr = vkd->pGetEncodedVideoSessionParams(vkd->dev, &getInfo, &fbInfo, &sz, c->paramBytes);
        if (vr != VK_SUCCESS || sz == 0u) return false;
        c->paramBytesLen = sz;

        const uint8_t *spsPtr = NULL, *ppsPtr = NULL;
        size_t spsLen = 0u, ppsLen = 0u;
        if (!xevenc_extract_h264_param_sets(c->paramBytes, c->paramBytesLen, &spsPtr, &spsLen, &ppsPtr, &ppsLen))
            return false;

        uint8_t avcc[2048];
        size_t avccLen = xevenc_build_avcc_atom(spsPtr, spsLen, ppsPtr, ppsLen, avcc, sizeof avcc);
        if (avccLen == 0u) return false;

        if (c->outFmtDesc) { CFRelease(c->outFmtDesc); c->outFmtDesc = NULL; }
        CFDictionaryRef ext = xevenc_copy_format_extensions(c, CFSTR("avcC"), avcc, avccLen);
        OSStatus fst = VTEncoderSessionCreateVideoFormatDescription(
            c->session, kCMVideoCodecType_H264, c->width, c->height, ext, &c->outFmtDesc);
        if (ext) CFRelease(ext);
        if (fst != noErr || !c->outFmtDesc) {
            const uint8_t *psPtrs[2] = { spsPtr, ppsPtr };
            const size_t   psLens[2] = { spsLen, ppsLen };
            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                kCFAllocatorDefault, 2, psPtrs, psLens, 4, &c->outFmtDesc);
        }
        return xevenc_set_requested_format_size(c);
    }

    if (c->codecType == kCMVideoCodecType_HEVC) {
        const uint32_t alignedW = (uint32_t)((c->width + 7) & ~7);
        const uint32_t alignedH = (uint32_t)((c->height + 7) & ~7);
        const StdVideoH265ProfileIdc profIdc = c->codecProfile.h265.stdProfileIdc;
        const StdVideoH265LevelIdc lvlIdc = xevenc_choose_h265_level(c->width, c->height, fps, c->h265Caps.maxLevelIdc);

        StdVideoH265ProfileTierLevel ptl = {
            .flags = {
                .general_progressive_source_flag    = 1u,
                .general_frame_only_constraint_flag = 1u,
            },
            .general_profile_idc = profIdc,
            .general_level_idc   = lvlIdc,
        };
        StdVideoH265DecPicBufMgr dpbm = {
            .max_dec_pic_buffering_minus1 = { 1u },
            .max_num_reorder_pics         = { 0u },
            .max_latency_increase_plus1   = { 0u },
        };
        StdVideoH265VideoParameterSet vps = {
            .flags = {
                .vps_temporal_id_nesting_flag           = 1u,
                .vps_sub_layer_ordering_info_present_flag = 1u,
            },
            .vps_video_parameter_set_id = 0u,
            .vps_max_sub_layers_minus1  = 0u,
            .pDecPicBufMgr              = &dpbm,
            .pProfileTierLevel          = &ptl,
        };
        StdVideoH265SequenceParameterSetVui vui = {
            .flags = {
                .video_signal_type_present_flag  = 1u,
                .video_full_range_flag           = c->color.fullRange ? 1u : 0u,
                .colour_description_present_flag = 1u,
                .vui_timing_info_present_flag    = 1u,
            },
            .video_format             = 5u,
            .colour_primaries         = c->color.primaries,
            .transfer_characteristics = c->color.transfer,
            .matrix_coeffs            = c->color.matrix,
            .vui_num_units_in_tick    = fpsDen,
            .vui_time_scale           = fpsNum,
        };
        StdVideoH265SequenceParameterSet sps = {
            .flags = {
                .sps_temporal_id_nesting_flag             = 1u,
                .conformance_window_flag                  = (alignedW > (uint32_t)c->width || alignedH > (uint32_t)c->height) ? 1u : 0u,
                .sps_sub_layer_ordering_info_present_flag = 1u,
                .amp_enabled_flag                         = 1u,
                .sample_adaptive_offset_enabled_flag      = 1u,
                .strong_intra_smoothing_enabled_flag      = 1u,
                .vui_parameters_present_flag              = 1u,
            },
            .chroma_format_idc                          = STD_VIDEO_H265_CHROMA_FORMAT_IDC_420,
            .pic_width_in_luma_samples                  = alignedW,
            .pic_height_in_luma_samples                 = alignedH,
            .sps_video_parameter_set_id                 = 0u,
            .sps_max_sub_layers_minus1                  = 0u,
            .sps_seq_parameter_set_id                   = 0u,
            .bit_depth_luma_minus8                      = c->want10Bit ? 2u : 0u,
            .bit_depth_chroma_minus8                    = c->want10Bit ? 2u : 0u,
            .log2_max_pic_order_cnt_lsb_minus4          = 8u, /* 12-bit POC LSB (4096) */
            .log2_min_luma_coding_block_size_minus3     = 0u, /* 8x8 min CB */
            .log2_diff_max_min_luma_coding_block_size   = 3u, /* 64x64 CTB */
            .log2_min_luma_transform_block_size_minus2  = 0u, /* 4x4 min TB */
            .log2_diff_max_min_luma_transform_block_size = 3u, /* 32x32 max TB */
            .max_transform_hierarchy_depth_inter        = 2u,
            .max_transform_hierarchy_depth_intra        = 2u,
            .num_short_term_ref_pic_sets                = 0u,
            .conf_win_right_offset                      = (alignedW - (uint32_t)c->width) / 2u,
            .conf_win_bottom_offset                     = (alignedH - (uint32_t)c->height) / 2u,
            .pProfileTierLevel                          = &ptl,
            .pDecPicBufMgr                              = &dpbm,
            .pSequenceParameterSetVui                   = &vui,
        };
        StdVideoH265PictureParameterSet pps = {
            .flags = {
                .cu_qp_delta_enabled_flag               = 1u,
                .pps_loop_filter_across_slices_enabled_flag = 1u,
                .deblocking_filter_control_present_flag = 1u,
            },
            .pps_pic_parameter_set_id             = 0u,
            .pps_seq_parameter_set_id             = 0u,
            .sps_video_parameter_set_id           = 0u,
            .num_ref_idx_l0_default_active_minus1 = 0u,
            .num_ref_idx_l1_default_active_minus1 = 0u,
            .init_qp_minus26                      = 0,
            .diff_cu_qp_delta_depth               = 0u,
        };

        VkVideoEncodeH265SessionParametersAddInfoKHR addInfo = {
            .sType       = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_SESSION_PARAMETERS_ADD_INFO_KHR,
            .stdVPSCount = 1u, .pStdVPSs = &vps,
            .stdSPSCount = 1u, .pStdSPSs = &sps,
            .stdPPSCount = 1u, .pStdPPSs = &pps,
        };
        VkVideoEncodeH265SessionParametersCreateInfoKHR codecParams = {
            .sType              = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .maxStdVPSCount     = 1u,
            .maxStdSPSCount     = 1u,
            .maxStdPPSCount     = 1u,
            .pParametersAddInfo = &addInfo,
        };
        VkVideoEncodeQualityLevelInfoKHR qlInfo = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_ENCODE_QUALITY_LEVEL_INFO_KHR,
            .pNext        = &codecParams,
            .qualityLevel = 0u,
        };
        VkVideoSessionParametersCreateInfoKHR spInfo = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .pNext        = &qlInfo,
            .videoSession = c->videoSession,
        };
        if (vkd->pCreateVideoSessionParams(vkd->dev, &spInfo, NULL, &c->sessionParams) != VK_SUCCESS)
            return false;

        VkVideoEncodeH265SessionParametersGetInfoKHR h265Get = {
            .sType       = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_SESSION_PARAMETERS_GET_INFO_KHR,
            .writeStdVPS = VK_TRUE,
            .writeStdSPS = VK_TRUE,
            .writeStdPPS = VK_TRUE,
            .stdVPSId    = 0u,
            .stdSPSId    = 0u,
            .stdPPSId    = 0u,
        };
        VkVideoEncodeSessionParametersGetInfoKHR getInfo = {
            .sType                  = VK_STRUCTURE_TYPE_VIDEO_ENCODE_SESSION_PARAMETERS_GET_INFO_KHR,
            .pNext                  = &h265Get,
            .videoSessionParameters = c->sessionParams,
        };
        VkVideoEncodeH265SessionParametersFeedbackInfoKHR h265Fb = {
            .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_SESSION_PARAMETERS_FEEDBACK_INFO_KHR,
        };
        VkVideoEncodeSessionParametersFeedbackInfoKHR fbInfo = {
            .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_SESSION_PARAMETERS_FEEDBACK_INFO_KHR,
            .pNext = &h265Fb,
        };
        size_t sz = 0u;
        VkResult vr = vkd->pGetEncodedVideoSessionParams(vkd->dev, &getInfo, &fbInfo, &sz, NULL);
        if ((vr != VK_SUCCESS && vr != VK_INCOMPLETE) || sz == 0u) return false;
        c->paramBytes = (uint8_t *)malloc(sz);
        if (!c->paramBytes) return false;
        vr = vkd->pGetEncodedVideoSessionParams(vkd->dev, &getInfo, &fbInfo, &sz, c->paramBytes);
        if (vr != VK_SUCCESS || sz == 0u) return false;
        c->paramBytesLen = sz;

        const uint8_t *vpsPtr = NULL, *spsPtr = NULL, *ppsPtr = NULL;
        size_t vpsLen = 0u, spsLen = 0u, ppsLen = 0u;
        if (!xevenc_extract_hevc_param_sets(c->paramBytes, c->paramBytesLen,
                                            &vpsPtr, &vpsLen, &spsPtr, &spsLen, &ppsPtr, &ppsLen))
            return false;

        const uint8_t *psPtrs[3] = { vpsPtr, spsPtr, ppsPtr };
        const size_t   psLens[3] = { vpsLen, spsLen, ppsLen };
        if (c->outFmtDesc) { CFRelease(c->outFmtDesc); c->outFmtDesc = NULL; }
        CFDictionaryRef ext = xevenc_copy_format_extensions(c, NULL, NULL, 0);
        OSStatus fst = VTEncoderSessionCreateVideoFormatDescriptionFromHEVCParameterSets(
            c->session, 3, psPtrs, psLens, 4, ext, &c->outFmtDesc);
        if (fst != noErr || !c->outFmtDesc) {
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                kCFAllocatorDefault, 3, psPtrs, psLens, 4, ext, &c->outFmtDesc);
        }
        if (ext) CFRelease(ext);
        return xevenc_set_requested_format_size(c);
    }

    if (c->codecType == kCMVideoCodecType_AV1) {
        StdVideoAV1ColorConfig cc = {
            .flags = {
                .mono_chrome                    = 0u,
                .color_range                    = c->color.fullRange ? 1u : 0u, /* #22 */
                .separate_uv_delta_q            = 0u,
                .color_description_present_flag = 1u,
            },
            .BitDepth                 = c->want10Bit ? 10u : 8u,
            .subsampling_x            = 1u,
            .subsampling_y            = 1u,
            .color_primaries          = (StdVideoAV1ColorPrimaries)c->color.primaries,
            .transfer_characteristics = (StdVideoAV1TransferCharacteristics)c->color.transfer,
            .matrix_coefficients      = (StdVideoAV1MatrixCoefficients)c->color.matrix,
            .chroma_sample_position   = STD_VIDEO_AV1_CHROMA_SAMPLE_POSITION_UNKNOWN,
        };
        StdVideoAV1SequenceHeader seqHdr = {
            .flags = {
                .enable_order_hint = 1u,
            },
            .seq_profile                    = STD_VIDEO_AV1_PROFILE_MAIN,
            .frame_width_bits_minus_1       = (uint8_t)(xevenc_bit_width_u32((uint32_t)(c->width - 1)) - 1u),
            .frame_height_bits_minus_1      = (uint8_t)(xevenc_bit_width_u32((uint32_t)(c->height - 1)) - 1u),
            .max_frame_width_minus_1        = (uint16_t)(c->width - 1),
            .max_frame_height_minus_1       = (uint16_t)(c->height - 1),
            .order_hint_bits_minus_1        = 7u, /* 8-bit order_hint (mod 256) */
            .seq_force_integer_mv           = STD_VIDEO_AV1_SELECT_INTEGER_MV,
            .seq_force_screen_content_tools = STD_VIDEO_AV1_SELECT_SCREEN_CONTENT_TOOLS,
            .pColorConfig                   = &cc,
            .pTimingInfo                    = NULL,
        };
        StdVideoEncodeAV1OperatingPointInfo opPoint = {
            .operating_point_idc = 0u,
            .seq_level_idx       = (uint8_t)xevenc_choose_av1_level(c->width, c->height, fps, c->av1Caps.maxLevel),
            .seq_tier            = 0u,
        };

        VkVideoEncodeAV1SessionParametersCreateInfoKHR codecParams = {
            .sType                  = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .pStdSequenceHeader     = &seqHdr,
            .pStdDecoderModelInfo   = NULL,
            .stdOperatingPointCount = 1u,
            .pStdOperatingPoints    = &opPoint,
        };
        VkVideoEncodeQualityLevelInfoKHR qlInfo = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_ENCODE_QUALITY_LEVEL_INFO_KHR,
            .pNext        = &codecParams,
            .qualityLevel = 0u,
        };
        VkVideoSessionParametersCreateInfoKHR spInfo = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .pNext        = &qlInfo,
            .videoSession = c->videoSession,
        };
        if (vkd->pCreateVideoSessionParams(vkd->dev, &spInfo, NULL, &c->sessionParams) != VK_SUCCESS)
            return false;

        VkVideoEncodeSessionParametersGetInfoKHR getInfo = {
            .sType                  = VK_STRUCTURE_TYPE_VIDEO_ENCODE_SESSION_PARAMETERS_GET_INFO_KHR,
            .videoSessionParameters = c->sessionParams,
        };
        VkVideoEncodeSessionParametersFeedbackInfoKHR fbInfo = {
            .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_SESSION_PARAMETERS_FEEDBACK_INFO_KHR,
        };
        size_t sz = 0u;
        VkResult vr = vkd->pGetEncodedVideoSessionParams(vkd->dev, &getInfo, &fbInfo, &sz, NULL);
        if ((vr != VK_SUCCESS && vr != VK_INCOMPLETE) || sz == 0u || sz > sizeof(c->av1SeqHdrObu))
            return false;
        vr = vkd->pGetEncodedVideoSessionParams(vkd->dev, &getInfo, &fbInfo, &sz, c->av1SeqHdrObu);
        if (vr != VK_SUCCESS || sz == 0u) return false;
        c->av1SeqHdrObuLen = sz;

        uint8_t tmpOut[128];
        XeVEncAV1PackResult pr;
        if (!xevenc_av1_filter_obus_and_build_av1c(c->av1SeqHdrObu, c->av1SeqHdrObuLen,
                                                   tmpOut, sizeof tmpOut, &pr) || pr.av1cLen == 0u)
            return false;

        /* Tile count conforming to AV1 max tile area (4096x2304). */
        uint32_t sbCols = (c->imgWidth + 63u) / 64u;
        uint32_t sbRows = (c->imgHeight + 63u) / 64u;
        uint32_t maxTileAreaSb = (4096u * 2304u) / (64u * 64u);
        c->av1TileCols = (sbCols * sbRows > maxTileAreaSb) ? 2u : 1u;
        c->av1TileRows = ((sbCols * sbRows) > maxTileAreaSb * 2u) ? 2u : 1u;

        if (c->outFmtDesc) { CFRelease(c->outFmtDesc); c->outFmtDesc = NULL; }
        CFDictionaryRef ext = xevenc_copy_format_extensions(c, CFSTR("av1C"), pr.av1c, pr.av1cLen);
        OSStatus fst = VTEncoderSessionCreateVideoFormatDescription(
            c->session, kCMVideoCodecType_AV1, c->width, c->height, ext, &c->outFmtDesc);
        if (ext) CFRelease(ext);
        if (fst != noErr || !c->outFmtDesc) {
            CFDictionaryRef ext2 = xevenc_copy_format_extensions(c, CFSTR("av1C"), pr.av1c, pr.av1cLen);
            CMVideoFormatDescriptionCreate(kCFAllocatorDefault, kCMVideoCodecType_AV1,
                                           c->width, c->height, ext2, &c->outFmtDesc);
            if (ext2) CFRelease(ext2);
        }
        return (c->outFmtDesc != NULL);
    }
    return false;
}

/* ---- Rate Control Mode Selection (Auto HuC Hardware BRC vs CQP Fallback) ---- */

static void xevenc_update_rc_mode_locked(XeVEncCtx *c, int64_t bitrate, bool cbr, double quality,
                                         double fps, int minQp, int maxQp, const XeVEncRateLimit limits[2]) {
    xevenc_rate_window_configure(&c->rateWindow, limits);
    bitrate = xevenc_rate_limit_target(limits, bitrate);
    const bool qpBoundsChanged = xevenc_rc_set_qp_bounds(&c->rc, minQp, maxQp);
    xevenc_rc_update_target(&c->rc, bitrate, cbr, quality, fps);

    const char *forceCqp = getenv("XEVENC_FORCE_CQP");
    /* HEVC HuC ignores bitrate changes on Xe-LPG. Keep Vulkan encode with per-frame QP feedback. */
    const bool cqpForced = limits[0].bytes || (c->codecType == kCMVideoCodecType_HEVC) ||
                           (forceCqp && forceCqp[0] && strcmp(forceCqp, "0") != 0);

    bool wantHwBrc = false;
    VkVideoEncodeRateControlModeFlagBitsKHR wantMode = VK_VIDEO_ENCODE_RATE_CONTROL_MODE_DISABLED_BIT_KHR;
    if (!cqpForced && bitrate > 0) {
        if (cbr && (c->encCaps.rateControlModes & VK_VIDEO_ENCODE_RATE_CONTROL_MODE_CBR_BIT_KHR)) {
            wantHwBrc = true;
            wantMode = VK_VIDEO_ENCODE_RATE_CONTROL_MODE_CBR_BIT_KHR;
        } else if (c->encCaps.rateControlModes & VK_VIDEO_ENCODE_RATE_CONTROL_MODE_VBR_BIT_KHR) {
            wantHwBrc = true;
            wantMode = VK_VIDEO_ENCODE_RATE_CONTROL_MODE_VBR_BIT_KHR;
        } else if (c->encCaps.rateControlModes & VK_VIDEO_ENCODE_RATE_CONTROL_MODE_CBR_BIT_KHR) {
            wantHwBrc = true;
            wantMode = VK_VIDEO_ENCODE_RATE_CONTROL_MODE_CBR_BIT_KHR;
        }
    }

    if (wantMode != c->activeRcMode) {
        c->rcNeedsReset = true;
        c->rcNeedsControl = true;
        c->lastRefSlot = -1; /* RESET_BIT_KHR deactivates all DPB slots in VkVideoSessionKHR */
    } else if (wantHwBrc && (qpBoundsChanged || bitrate != c->activeBitrate || cbr != c->activeCbr ||
                             fabs(fps - c->activeFps) > 0.01)) {
        c->rcNeedsControl = true;
    }

    c->hwBrcActive   = wantHwBrc;
    c->activeRcMode  = wantMode;
    c->activeBitrate = bitrate;
    c->activeCbr     = cbr;
    c->activeFps     = fps;
}

static bool xevenc_alloc_bitstream_buffer_locked(XeVEncCtx *c, VkDeviceSize rawMinSize) {
    if (!c || !c->vkd || c->vkd->dev == VK_NULL_HANDLE) return false;
    XeVkDevice *vkd = c->vkd;
    VkDeviceSize sizeAlign = c->videoCaps.minBitstreamBufferSizeAlignment;
    if (sizeAlign < 4096u) sizeAlign = 4096u;
    if (rawMinSize < 262144u) rawMinSize = 262144u;
    const VkDeviceSize maxBsCap = (VkDeviceSize)(64u << 20);
    if (rawMinSize > maxBsCap) rawMinSize = maxBsCap;
    const VkDeviceSize newSize = ((rawMinSize + sizeAlign - 1u) / sizeAlign) * sizeAlign;

    VkBuffer newBuf = VK_NULL_HANDLE;
    VkBufferCreateInfo bsInfo = {
        .sType       = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .pNext       = &c->profileList,
        .size        = newSize,
        .usage       = VK_BUFFER_USAGE_VIDEO_ENCODE_DST_BIT_KHR,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE,
    };
    if (vkd->pCreateBuffer(vkd->dev, &bsInfo, NULL, &newBuf) != VK_SUCCESS)
        return false;

    VkMemoryRequirements bsReq;
    vkd->pGetBufferMemoryRequirements(vkd->dev, newBuf, &bsReq);
    VkMemoryPropertyFlags bsFlags = 0u;
    uint32_t bsMemType = xevenc_select_mem_type(&vkd->memProps, bsReq.memoryTypeBits,
                                                VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT,
                                                VK_MEMORY_PROPERTY_HOST_CACHED_BIT, &bsFlags);
    if (bsMemType == UINT32_MAX) {
        bsMemType = xevenc_select_mem_type(&vkd->memProps, bsReq.memoryTypeBits,
                                           VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT,
                                           VK_MEMORY_PROPERTY_HOST_COHERENT_BIT, &bsFlags);
    }
    if (bsMemType == UINT32_MAX) {
        vkd->pDestroyBuffer(vkd->dev, newBuf, NULL);
        return false;
    }

    XeHostMem newHost;
    VkDeviceMemory newMem = VK_NULL_HANDLE;
    void *mapped = NULL;
    if (xevenc_alloc_memory(vkd, &bsReq, bsMemType, &bsFlags, &newMem, &newHost) != VK_SUCCESS ||
        vkd->pBindBufferMemory(vkd->dev, newBuf, newMem, 0u) != VK_SUCCESS ||
        vkd->pMapMemory(vkd->dev, newMem, 0u, VK_WHOLE_SIZE, 0u, &mapped) != VK_SUCCESS ||
        !mapped) {
        vkd->pDestroyBuffer(vkd->dev, newBuf, NULL);
        if (newMem != VK_NULL_HANDLE) vkd->pFreeMemory(vkd->dev, newMem, NULL);
        xevenc_free_host_mem(&newHost);
        return false;
    }

    const bool coherent = (bsFlags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) != 0u;
    if (!coherent) {
        VkMappedMemoryRange initInv = {
            .sType  = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE,
            .memory = newMem,
            .offset = 0u,
            .size   = VK_WHOLE_SIZE,
        };
        vkd->pInvalidateMappedMemoryRanges(vkd->dev, 1u, &initInv);
    }

    /* Replace previous bitstream buffer only after the new buffer is fully bound & mapped. */
    if (c->bitstreamMap && c->bitstreamMem != VK_NULL_HANDLE)
        vkd->pUnmapMemory(vkd->dev, c->bitstreamMem);
    if (c->bitstreamBuf != VK_NULL_HANDLE)
        vkd->pDestroyBuffer(vkd->dev, c->bitstreamBuf, NULL);
    if (c->bitstreamMem != VK_NULL_HANDLE)
        vkd->pFreeMemory(vkd->dev, c->bitstreamMem, NULL);
    xevenc_free_host_mem(&c->hostMem[3]);

    c->hostMem[3]         = newHost;
    c->bitstreamBuf       = newBuf;
    c->bitstreamMem       = newMem;
    c->bitstreamSize      = newSize;
    c->bitstreamAllocSize = bsReq.size;
    c->bitstreamCoherent  = coherent;
    c->bitstreamMap       = (uint8_t *)mapped;
    return true;
}

/* ---- Open Direct Vulkan Video Encode Session ---- */

static void xevenc_configure_profile(XeVEncCtx *c, BOOL want10Bit, CFStringRef profStr,
                                      VkExtensionProperties *stdHdr) {
    /* Configure Vulkan Video Profile */
    memset(&c->profile, 0, sizeof(c->profile));
    memset(&c->codecProfile, 0, sizeof(c->codecProfile));
    c->profile.sType             = VK_STRUCTURE_TYPE_VIDEO_PROFILE_INFO_KHR;
    c->profile.chromaSubsampling = VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR;
    c->profile.lumaBitDepth      = want10Bit ? VK_VIDEO_COMPONENT_BIT_DEPTH_10_BIT_KHR
                                             : VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR;
    c->profile.chromaBitDepth    = c->profile.lumaBitDepth;

    memset(&c->videoCaps, 0, sizeof(c->videoCaps));
    memset(&c->encCaps, 0, sizeof(c->encCaps));
    c->videoCaps.sType = VK_STRUCTURE_TYPE_VIDEO_CAPABILITIES_KHR;
    c->encCaps.sType   = VK_STRUCTURE_TYPE_VIDEO_ENCODE_CAPABILITIES_KHR;
    c->videoCaps.pNext = &c->encCaps;

    if (c->codecType == kCMVideoCodecType_H264) {
        c->profile.videoCodecOperation = VK_VIDEO_CODEC_OPERATION_ENCODE_H264_BIT_KHR;
        c->codecProfile.h264.sType     = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_PROFILE_INFO_KHR;
        if (profStr && CFStringFind(profStr, CFSTR("Baseline"), 0).location != kCFNotFound)
            c->codecProfile.h264.stdProfileIdc = STD_VIDEO_H264_PROFILE_IDC_BASELINE;
        else if (profStr && CFStringFind(profStr, CFSTR("Main"), 0).location != kCFNotFound)
            c->codecProfile.h264.stdProfileIdc = STD_VIDEO_H264_PROFILE_IDC_MAIN;
        else
            c->codecProfile.h264.stdProfileIdc = STD_VIDEO_H264_PROFILE_IDC_HIGH;
        c->profile.pNext = &c->codecProfile.h264;
        memset(&c->h264Caps, 0, sizeof(c->h264Caps));
        c->h264Caps.sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_CAPABILITIES_KHR;
        c->encCaps.pNext  = &c->h264Caps;
        snprintf(stdHdr->extensionName, sizeof stdHdr->extensionName, "%s", VK_STD_VULKAN_VIDEO_CODEC_H264_ENCODE_EXTENSION_NAME);
        stdHdr->specVersion = VK_STD_VULKAN_VIDEO_CODEC_H264_ENCODE_SPEC_VERSION;
    } else if (c->codecType == kCMVideoCodecType_HEVC) {
        c->profile.videoCodecOperation     = VK_VIDEO_CODEC_OPERATION_ENCODE_H265_BIT_KHR;
        c->codecProfile.h265.sType         = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_PROFILE_INFO_KHR;
        c->codecProfile.h265.stdProfileIdc = want10Bit ? STD_VIDEO_H265_PROFILE_IDC_MAIN_10
                                                       : STD_VIDEO_H265_PROFILE_IDC_MAIN;
        c->profile.pNext = &c->codecProfile.h265;
        memset(&c->h265Caps, 0, sizeof(c->h265Caps));
        c->h265Caps.sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_CAPABILITIES_KHR;
        c->encCaps.pNext  = &c->h265Caps;
        snprintf(stdHdr->extensionName, sizeof stdHdr->extensionName, "%s", VK_STD_VULKAN_VIDEO_CODEC_H265_ENCODE_EXTENSION_NAME);
        stdHdr->specVersion = VK_STD_VULKAN_VIDEO_CODEC_H265_ENCODE_SPEC_VERSION;
    } else {
        c->profile.videoCodecOperation  = VK_VIDEO_CODEC_OPERATION_ENCODE_AV1_BIT_KHR;
        c->codecProfile.av1.sType       = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_PROFILE_INFO_KHR;
        c->codecProfile.av1.stdProfile  = STD_VIDEO_AV1_PROFILE_MAIN;
        c->profile.pNext = &c->codecProfile.av1;
        memset(&c->av1Caps, 0, sizeof(c->av1Caps));
        c->av1Caps.sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_CAPABILITIES_KHR;
        c->encCaps.pNext = &c->av1Caps;
        snprintf(stdHdr->extensionName, sizeof stdHdr->extensionName, "%s", VK_STD_VULKAN_VIDEO_CODEC_AV1_ENCODE_EXTENSION_NAME);
        stdHdr->specVersion = VK_STD_VULKAN_VIDEO_CODEC_AV1_ENCODE_SPEC_VERSION;
    }
}

static bool xevenc_profile_size_supported(const XeVEncCtx *c, CMVideoDimensions dimensions) {
    const bool h264 = c->codecType == kCMVideoCodecType_H264;
    const VkExtent2D min = c->videoCaps.minCodedExtent, max = c->videoCaps.maxCodedExtent;
    return xevenc_edge_fits((uint32_t)dimensions.width, xevenc_image_edge((uint32_t)dimensions.width, h264),
                            min.width, max.width) &&
           xevenc_edge_fits((uint32_t)dimensions.height, xevenc_image_edge((uint32_t)dimensions.height, h264),
                            min.height, max.height);
}

static bool xevenc_session_size_supported(XeVEncCtx *c, XeVkDevice *vkd, CMVideoDimensions dimensions) {
    const bool h264 = c->codecType == kCMVideoCodecType_H264;
    const CFStringRef h264Profiles[] = {
        kVTProfileLevel_H264_High_AutoLevel,
        kVTProfileLevel_H264_Main_AutoLevel,
        kVTProfileLevel_H264_Baseline_AutoLevel,
    };
    bool supported = false;
    /* ProfileLevel and the source bit depth may be chosen after session creation. */
    for (int i = 0; i < (h264 ? 3 : 2); ++i) {
        VkExtensionProperties stdHdr = {0};
        xevenc_configure_profile(c, !h264 && i == 1, h264 ? h264Profiles[i] : NULL, &stdHdr);
        if (vkd->pGetPhysVideoCaps(vkd->physDev, &c->profile, &c->videoCaps) == VK_SUCCESS &&
            xevenc_profile_size_supported(c, dimensions)) {
            supported = true;
            break;
        }
    }
    return supported;
}

/* Everything of a session that takes time and depends only on size, bit depth and profile. */
static OSStatus xevenc_open_resources_locked(XeVEncCtx *c, BOOL want10Bit) {
    if (c->width <= 0 || c->height <= 0) return kVTParameterErr;

    pthread_mutex_lock(&c->propLock);
    CFStringRef profStr = c->profileLevel ? (CFStringRef)CFRetain(c->profileLevel) : NULL;
    pthread_mutex_unlock(&c->propLock);

    XeVkDevice *vkd = xevenc_get_vk_device();
    if (c->vkd) {
        if (c->vkd == vkd && c->want10Bit == want10Bit &&
            c->openWidth == c->width && c->openHeight == c->height &&
            (profStr == c->openProfile || (profStr && c->openProfile && CFEqual(profStr, c->openProfile)))) {
            if (profStr) CFRelease(profStr);
            xevenc_release_vk_device(vkd);
            return noErr;
        }
        xevenc_close_codec_locked(c); /* prepared for another input than the one that came */
    }
    if (!vkd) {
        if (profStr) CFRelease(profStr);
        return kVTVideoEncoderMalfunctionErr;
    }
    if ((c->codecType == kCMVideoCodecType_H264 && !vkd->hasH264) ||
        (c->codecType == kCMVideoCodecType_HEVC && !vkd->hasH265) ||
        (c->codecType == kCMVideoCodecType_AV1  && !vkd->hasAV1)) {
        if (profStr) CFRelease(profStr);
        xevenc_release_vk_device(vkd);
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: Vulkan Video extension not available for %{public}s",
                     xevenc_codec_name(c->codecType));
        return kVTVideoEncoderNotAvailableNowErr;
    }

    c->vkd       = vkd;
    c->want10Bit = want10Bit;
    c->vkFmt     = want10Bit ? VK_FORMAT_G10X6_B10X6R10X6_2PLANE_420_UNORM_3PACK16
                             : VK_FORMAT_G8_B8R8_2PLANE_420_UNORM;

    VkExtensionProperties stdHdr = {0};
    xevenc_configure_profile(c, want10Bit, profStr, &stdHdr);
    c->openProfile = profStr;
    c->openWidth   = c->width;
    c->openHeight  = c->height;

    c->profileList = (VkVideoProfileListInfoKHR){
        .sType        = VK_STRUCTURE_TYPE_VIDEO_PROFILE_LIST_INFO_KHR,
        .profileCount = 1u,
        .pProfiles    = &c->profile,
    };

    VkResult vr = vkd->pGetPhysVideoCaps(vkd->physDev, &c->profile, &c->videoCaps);
    if (vr != VK_SUCCESS) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: GetPhysicalDeviceVideoCapabilitiesKHR failed (%d)", (int)vr);
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }

    if (!xevenc_profile_size_supported(c, (CMVideoDimensions){c->width, c->height})) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderNotAvailableNowErr;
    }
    const bool h264 = c->codecType == kCMVideoCodecType_H264;
    c->imgWidth = xevenc_image_edge((uint32_t)c->width, h264);
    c->imgHeight = xevenc_image_edge((uint32_t)c->height, h264);

    /* Create VkVideoSessionKHR & bind all required session memory */
    VkVideoSessionCreateInfoKHR sessInfo = {
        .sType                      = VK_STRUCTURE_TYPE_VIDEO_SESSION_CREATE_INFO_KHR,
        .queueFamilyIndex           = vkd->encQueueFamily,
        .pVideoProfile              = &c->profile,
        .pictureFormat              = c->vkFmt,
        .maxCodedExtent             = { c->imgWidth, c->imgHeight },
        .referencePictureFormat     = c->vkFmt,
        .maxDpbSlots                = (c->videoCaps.maxDpbSlots >= 2u) ? 2u : c->videoCaps.maxDpbSlots,
        .maxActiveReferencePictures = 1u,
        .pStdHeaderVersion          = &stdHdr,
    };
    vr = vkd->pCreateVideoSession(vkd->dev, &sessInfo, NULL, &c->videoSession);
    if (vr != VK_SUCCESS || c->videoSession == VK_NULL_HANDLE) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: vkCreateVideoSessionKHR failed (%d)", (int)vr);
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }

    uint32_t memReqCnt = 0u;
    vr = vkd->pGetVideoSessionMemReqs(vkd->dev, c->videoSession, &memReqCnt, NULL);
    if (vr != VK_SUCCESS) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    if (memReqCnt > 0u) {
        VkVideoSessionMemoryRequirementsKHR *reqs =
            (VkVideoSessionMemoryRequirementsKHR *)calloc(memReqCnt, sizeof(*reqs));
        VkBindVideoSessionMemoryInfoKHR *binds =
            (VkBindVideoSessionMemoryInfoKHR *)calloc(memReqCnt, sizeof(*binds));
        c->sessionMems = (VkDeviceMemory *)calloc(memReqCnt, sizeof(VkDeviceMemory));
        if (!reqs || !binds || !c->sessionMems) {
            free(reqs); free(binds);
            xevenc_close_codec_locked(c);
            return kVTAllocationFailedErr;
        }
        c->sessionMemCount = memReqCnt;
        for (uint32_t i = 0; i < memReqCnt; i++)
            reqs[i].sType = VK_STRUCTURE_TYPE_VIDEO_SESSION_MEMORY_REQUIREMENTS_KHR;
        vr = vkd->pGetVideoSessionMemReqs(vkd->dev, c->videoSession, &memReqCnt, reqs);
        if (vr != VK_SUCCESS) {
            free(reqs); free(binds);
            xevenc_close_codec_locked(c);
            return kVTVideoEncoderMalfunctionErr;
        }
        bool bindOk = true;
        for (uint32_t i = 0; i < memReqCnt; i++) {
            uint32_t mt = xevenc_select_mem_type(&vkd->memProps, reqs[i].memoryRequirements.memoryTypeBits,
                                                 VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, 0u, NULL);
            if (mt == UINT32_MAX)
                mt = xevenc_select_mem_type(&vkd->memProps, reqs[i].memoryRequirements.memoryTypeBits, 0u, 0u, NULL);
            if (mt == UINT32_MAX) { bindOk = false; break; }
            VkMemoryAllocateInfo mai = {
                .sType           = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
                .allocationSize  = reqs[i].memoryRequirements.size,
                .memoryTypeIndex = mt,
            };
            if (vkd->pAllocateMemory(vkd->dev, &mai, NULL, &c->sessionMems[i]) != VK_SUCCESS) {
                bindOk = false;
                break;
            }
            binds[i] = (VkBindVideoSessionMemoryInfoKHR){
                .sType           = VK_STRUCTURE_TYPE_BIND_VIDEO_SESSION_MEMORY_INFO_KHR,
                .memoryBindIndex = reqs[i].memoryBindIndex,
                .memory          = c->sessionMems[i],
                .memoryOffset    = 0u,
                .memorySize      = reqs[i].memoryRequirements.size,
            };
        }
        if (!bindOk || vkd->pBindVideoSessionMem(vkd->dev, c->videoSession, memReqCnt, binds) != VK_SUCCESS) {
            free(reqs); free(binds);
            xevenc_close_codec_locked(c);
            return kVTVideoEncoderMalfunctionErr;
        }
        free(reqs);
        free(binds);
    }

    /* Create persistent Tile4 input image + 2 DPB images + persistent VkImageViews (#27) */
    if (!xevenc_create_video_image(c, c->imgWidth, c->imgHeight,
                                   VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_VIDEO_ENCODE_SRC_BIT_KHR,
                                   VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | VK_IMAGE_CREATE_EXTENDED_USAGE_BIT,
                                   true, &c->srcImg, &c->srcMem, &c->hostMem[0], &c->srcView,
                                   VK_IMAGE_USAGE_VIDEO_ENCODE_SRC_BIT_KHR)) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    c->srcLayout = VK_IMAGE_LAYOUT_UNDEFINED;

    for (int i = 0; i < 2; i++) {
        if (!xevenc_create_video_image(c, c->imgWidth, c->imgHeight,
                                       VK_IMAGE_USAGE_VIDEO_ENCODE_DPB_BIT_KHR, 0u,
                                       false, &c->dpb[i].img, &c->dpb[i].mem, &c->hostMem[1 + i], &c->dpb[i].view,
                                       VK_IMAGE_USAGE_VIDEO_ENCODE_DPB_BIT_KHR)) {
            xevenc_close_codec_locked(c);
            return kVTVideoEncoderMalfunctionErr;
        }
        c->dpb[i].layout = VK_IMAGE_LAYOUT_UNDEFINED;
    }
    c->lastRefSlot = -1;

    /* Allocate host-visible cached bitstream buffer (dstBufferOffset = 0, targeted invalidate #2) */
    VkDeviceSize rawBs = (VkDeviceSize)3u * (VkDeviceSize)c->imgWidth * (VkDeviceSize)c->imgHeight + 65536u;
    if (!xevenc_alloc_bitstream_buffer_locked(c, rawBs)) {
        xevenc_close_codec_locked(c);
        return kVTAllocationFailedErr;
    }

    /* Command pool/buffer, fence, timeline semaphore, feedback query pool */
    VkCommandPoolCreateInfo cpInfo = {
        .sType            = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags            = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
        .queueFamilyIndex = vkd->encQueueFamily,
    };
    if (vkd->pCreateCommandPool(vkd->dev, &cpInfo, NULL, &c->encCmdPool) != VK_SUCCESS) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    VkCommandBufferAllocateInfo cbAlloc = {
        .sType              = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool        = c->encCmdPool,
        .level              = VK_COMMAND_BUFFER_LEVEL_PRIMARY,
        .commandBufferCount = 1u,
    };
    if (vkd->pAllocateCommandBuffers(vkd->dev, &cbAlloc, &c->encCmdBuf) != VK_SUCCESS) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    VkFenceCreateInfo fenceInfo = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
    if (vkd->pCreateFence(vkd->dev, &fenceInfo, NULL, &c->encFence) != VK_SUCCESS) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    VkSemaphoreTypeCreateInfo semType = {
        .sType         = VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO,
        .semaphoreType = VK_SEMAPHORE_TYPE_TIMELINE,
        .initialValue  = 0u,
    };
    VkSemaphoreCreateInfo semInfo = {
        .sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO,
        .pNext = &semType,
    };
    if (vkd->pCreateSemaphore(vkd->dev, &semInfo, NULL, &c->timelineSem) != VK_SUCCESS) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    c->semVal = 0u;

    VkQueryPoolVideoEncodeFeedbackCreateInfoKHR fbCreate = {
        .sType               = VK_STRUCTURE_TYPE_QUERY_POOL_VIDEO_ENCODE_FEEDBACK_CREATE_INFO_KHR,
        .pNext               = &c->profile,
        .encodeFeedbackFlags = VK_VIDEO_ENCODE_FEEDBACK_BITSTREAM_BUFFER_OFFSET_BIT_KHR |
                               VK_VIDEO_ENCODE_FEEDBACK_BITSTREAM_BYTES_WRITTEN_BIT_KHR,
    };
    VkQueryPoolCreateInfo qpInfo = {
        .sType      = VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
        .pNext      = &fbCreate,
        .queryType  = VK_QUERY_TYPE_VIDEO_ENCODE_FEEDBACK_KHR,
        .queryCount = 1u,
    };
    if (vkd->pCreateQueryPool(vkd->dev, &qpInfo, NULL, &c->queryPool) != VK_SUCCESS) {
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }

    /* Initialize direct VkDMA context (FFmpeg-free) */
    xevenc_vkdma_init_context(&c->vkDma);
    if (vkd->hasExtHostMem) {
        XeEncVkDmaDeviceDesc dmaDesc = {
            .physDev                          = vkd->physDev,
            .actDev                           = vkd->dev,
            .alloc                            = NULL,
            .queueFamily                      = vkd->xferQueueFamily,
            .queue                            = vkd->xferQueue,
            .queueMtx                         = vkd->xferQueueMtxPtr,
            .memProps                         = vkd->memProps,
            .minHostAlign                     = vkd->minHostAlign,
            .pageSize                         = vkd->pageSize,
            .pCreateCommandPool               = vkd->pCreateCommandPool,
            .pDestroyCommandPool              = vkd->pDestroyCommandPool,
            .pAllocateCommandBuffers          = vkd->pAllocateCommandBuffers,
            .pResetCommandBuffer              = vkd->pResetCommandBuffer,
            .pBeginCommandBuffer              = vkd->pBeginCommandBuffer,
            .pEndCommandBuffer                = vkd->pEndCommandBuffer,
            .pQueueSubmit2                    = vkd->pQueueSubmit2,
            .pCmdPipelineBarrier2             = vkd->pCmdPipelineBarrier2,
            .pCmdCopyBufferToImage            = vkd->pCmdCopyBufferToImage,
            .pCreateBuffer                    = vkd->pCreateBuffer,
            .pDestroyBuffer                   = vkd->pDestroyBuffer,
            .pGetBufferMemoryRequirements     = vkd->pGetBufferMemoryRequirements,
            .pAllocateMemory                  = vkd->pAllocateMemory,
            .pFreeMemory                      = vkd->pFreeMemory,
            .pBindBufferMemory                = vkd->pBindBufferMemory,
            .pGetMemoryHostPointerPropertiesEXT = vkd->pGetMemoryHostPointerPropertiesEXT,
        };
        if (!xevenc_vkdma_setup_context(&c->vkDma, &dmaDesc)) {
            os_log_error(OS_LOG_DEFAULT, "XeVEnc: VkDMA setup failed");
            xevenc_close_codec_locked(c);
            return kVTVideoEncoderMalfunctionErr;
        }
    } else {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: VK_EXT_external_memory_host required for DMA upload");
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }

    /* The kernel makes the pages and page tables of all this memory at the first submission: let that be now. */
    const uint64_t ready = ++c->semVal;
    const VkSemaphoreWaitInfo wait = {
        .sType          = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO,
        .semaphoreCount = 1u,
        .pSemaphores    = &c->timelineSem,
        .pValues        = &ready,
    };
    if (!xevenc_vkdma_submit_nothing(&c->vkDma, c->timelineSem, ready)) {
        if (c->vkDma.lastSubmitResult == VK_ERROR_DEVICE_LOST) xevenc_retire_vk_device(vkd);
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    VkResult waitRes = vkd->pWaitSemaphores(vkd->dev, &wait, XEVENC_VK_WAIT_TIMEOUT_NS);
    if (waitRes != VK_SUCCESS) {
        if (waitRes == VK_ERROR_DEVICE_LOST) {
            xevenc_retire_vk_device(vkd);
        } else {
            c->gpuHung       = true;
            c->hungWaitFence = false;
            c->hungSemVal    = ready;
            xevenc_retire_vk_device(vkd);
        }
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }
    return noErr;
}

static OSStatus xevenc_ensure_codec_open_locked(XeVEncCtx *c, CVImageBufferRef firstFrame, CMTime duration) {
    if (c->gpuHung) {
        if (!xevenc_try_reap_hung_gpu_locked(c, 0u))
            return kVTVideoEncoderMalfunctionErr;
        xevenc_close_codec_locked(c);
    } else if (c->vkd && __atomic_load_n(&c->vkd->deviceLost, __ATOMIC_ACQUIRE)) {
        xevenc_close_codec_locked(c);
    }
    if (c->codecOpened) return noErr;

    pthread_mutex_lock(&c->propLock);
    const BOOL want10Bit = (c->codecType != kCMVideoCodecType_H264) &&
                           (c->forceMain10 || (firstFrame && xevenc_is_10bit_cv_format(CVPixelBufferGetPixelFormatType(firstFrame))));
    const double fps = (c->expectedFrameRate >= 1.0 && c->expectedFrameRate <= 240.0) ? c->expectedFrameRate : 30.0;
    const int64_t bitrate = c->averageBitRate;
    const XeVEncRateLimit limits[2] = { c->dataRateLimits[0], c->dataRateLimits[1] };
    const BOOL cbr = c->constantBitRate;
    const double quality = c->quality;
    const int minQp = c->minAllowedQp;
    const int maxQp = c->maxAllowedQp;
    const BOOL allowTemporal = c->allowTemporalCompression;
    const BOOL useCavlc = c->h264EntropyMode && CFEqual(c->h264EntropyMode, kVTH264EntropyMode_CAVLC);
    const double headerFps = c->codecType == kCMVideoCodecType_H264
        ? xevenc_h264_fps(c->expectedFrameRate, CMTIME_IS_NUMERIC(duration) ? CMTimeGetSeconds(duration) : 0.0) : fps;
    int gopSize = c->maxKeyFrameInterval;
    if (gopSize <= 0 && c->maxKeyFrameIntervalDuration > 0.0)
        gopSize = (int)llround(c->maxKeyFrameIntervalDuration * fps);
    if (!allowTemporal) gopSize = 1;
    else if (gopSize <= 0) gopSize = (int)llround(fps * 2.0);
    if (gopSize < 1) gopSize = 1;
    c->rcDirty = NO;
    pthread_mutex_unlock(&c->propLock);

    OSStatus st = xevenc_open_resources_locked(c, want10Bit);
    if (st != noErr) return st;
    c->gopSize = gopSize;
    xevenc_resolve_color_tags(c, firstFrame);
    st = xevenc_resolve_hdr(c, firstFrame);
    if (st != noErr) return st;

    /* Session parameters + immediate CMVideoFormatDescription from vkGetEncodedVideoSessionParametersKHR */
    if (!xevenc_init_session_params_and_fmtdesc(c, headerFps, useCavlc, xevenc_rate_limit_peak(limits, bitrate))) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: session parameters / format desc init failed for %{public}s",
                     xevenc_codec_name(c->codecType));
        xevenc_close_codec_locked(c);
        return kVTVideoEncoderMalfunctionErr;
    }

    /* Rate controller & HuC BRC auto-negotiation */
    xevenc_rc_init(&c->rc,
                   c->codecType == kCMVideoCodecType_AV1,
                   c->codecType == kCMVideoCodecType_HEVC,
                   c->width, c->height, fps, xevenc_rate_limit_target(limits, bitrate),
                   cbr, quality, minQp, maxQp);
    c->activeRcMode   = VK_VIDEO_ENCODE_RATE_CONTROL_MODE_DEFAULT_KHR;
    c->rcNeedsControl = true;
    c->rcNeedsReset   = true;
    xevenc_update_rc_mode_locked(c, bitrate, cbr, quality, fps, minQp, maxQp, limits);

    c->h264FrameNum = 0u;
    c->h264Poc      = 0u;
    c->h264IdrPicId = 0u;
    c->hevcPoc      = 0;
    c->av1OrderHint = 0u;

    xevenc_gpu_accounting_ensure_open();
    c->codecOpened = YES;
    os_log(OS_LOG_DEFAULT,
           "XeVEnc: opened %{public}s %dx%d (%s, rc=%s, qp=%d, bitrate=%lld, gop=%d, cavlc=%d, fullRange=%d)",
           xevenc_codec_name(c->codecType), c->width, c->height,
           c->want10Bit ? "P010" : "NV12",
           c->hwBrcActive ? (c->activeCbr ? "HuC-CBR" : "HuC-VBR") : "CQP",
           xevenc_rc_next_qp(&c->rc, false), (long long)c->activeBitrate, gopSize,
           useCavlc ? 1 : 0, c->color.fullRange ? 1 : 0);
    return noErr;
}

/* ---- Color-Space-Accurate VTPixelTransferSession Conversion (Zero libswscale #22) ---- */

static VTPixelTransferSessionRef xevenc_create_transfer(XeVEncCtx *c, CVPixelBufferRef srcPb) {
    VTPixelTransferSessionRef sess = NULL;
    if (VTPixelTransferSessionCreate(kCFAllocatorDefault, &sess) != noErr || !sess) return NULL;
    (void)VTSessionSetProperty(sess, kVTPixelTransferPropertyKey_ScalingMode, kVTScalingMode_Normal);
    if (c->color.cfMatrix)
        (void)VTSessionSetProperty(sess, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, c->color.cfMatrix);
    CFTypeRef srcCp = CVBufferCopyAttachment(srcPb, kCVImageBufferColorPrimariesKey, NULL);
    CFTypeRef srcTf = CVBufferCopyAttachment(srcPb, kCVImageBufferTransferFunctionKey, NULL);
    const bool needColorMatch =
        (srcCp && c->color.cfPrimaries && !CFEqual(srcCp, c->color.cfPrimaries)) ||
        (srcTf && c->color.cfTransfer  && !CFEqual(srcTf, c->color.cfTransfer));
    if (srcCp) CFRelease(srcCp);
    if (srcTf) CFRelease(srcTf);
    if (needColorMatch) {
        if (c->color.cfPrimaries)
            (void)VTSessionSetProperty(sess, kVTPixelTransferPropertyKey_DestinationColorPrimaries, c->color.cfPrimaries);
        if (c->color.cfTransfer)
            (void)VTSessionSetProperty(sess, kVTPixelTransferPropertyKey_DestinationTransferFunction, c->color.cfTransfer);
    }
    if (c->realTime)
        (void)VTSessionSetProperty(sess, kVTPixelTransferPropertyKey_RealTime, kCFBooleanTrue);
    return sess;
}

static CVPixelBufferRef xevenc_prepare_dma_pixelbuffer(XeVEncCtx *c, CVPixelBufferRef srcPb) {
    if (!c || !srcPb) return NULL;
    const OSType pf = CVPixelBufferGetPixelFormatType(srcPb);
    const int pbW = (int)CVPixelBufferGetWidth(srcPb);
    const int pbH = (int)CVPixelBufferGetHeight(srcPb);
    if (pbW <= 0 || pbH <= 0) return NULL;

    /* Fast path: IOSurface-backed NV12 / P010 at exact session dimensions goes straight to GPU DMA */
    if (xevenc_is_native_dma_cv_format(pf, c->want10Bit) &&
        pbW == c->width && pbH == c->height &&
        CVPixelBufferGetIOSurface(srcPb) != NULL) {
        return (CVPixelBufferRef)CFRetain(srcPb);
    }

    const OSType dstFmt = c->want10Bit
        ? (c->color.fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                              : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        : (c->color.fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                              : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);

    if (!c->convBuf || c->convBufFmt != dstFmt) {
        if (c->convBuf) { CFRelease(c->convBuf); c->convBuf = NULL; }
        NSDictionary *attrs = @{
            (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
            (__bridge NSString *)kCVPixelBufferBytesPerRowAlignmentKey: @(64),
        };
        CVReturn cr = CVPixelBufferCreate(kCFAllocatorDefault, (size_t)c->width, (size_t)c->height,
                                          dstFmt, (__bridge CFDictionaryRef)attrs, &c->convBuf);
        if (cr != kCVReturnSuccess || !c->convBuf) return NULL;
        c->convBufFmt = dstFmt;
        if (c->color.cfPrimaries)
            CVBufferSetAttachment(c->convBuf, kCVImageBufferColorPrimariesKey, c->color.cfPrimaries, kCVAttachmentMode_ShouldPropagate);
        if (c->color.cfTransfer)
            CVBufferSetAttachment(c->convBuf, kCVImageBufferTransferFunctionKey, c->color.cfTransfer, kCVAttachmentMode_ShouldPropagate);
        if (c->color.cfMatrix)
            CVBufferSetAttachment(c->convBuf, kCVImageBufferYCbCrMatrixKey, c->color.cfMatrix, kCVAttachmentMode_ShouldPropagate);
    }

    /* Fast row-copy fallback for non-IOSurface NV12 / P010 of matching format & size */
    if (xevenc_is_native_dma_cv_format(pf, c->want10Bit) && pbW == c->width && pbH == c->height &&
        CVPixelBufferIsPlanar(srcPb) && CVPixelBufferGetPlaneCount(srcPb) >= 2 &&
        CVPixelBufferIsPlanar(c->convBuf) && CVPixelBufferGetPlaneCount(c->convBuf) >= 2) {
        bool copied = false;
        if (CVPixelBufferLockBaseAddress(srcPb, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
            if (CVPixelBufferLockBaseAddress(c->convBuf, 0) == kCVReturnSuccess) {
                const size_t yBytes  = (size_t)c->width * (c->want10Bit ? 2u : 1u);
                const size_t uvBytes = (size_t)((c->width + 1) / 2) * (c->want10Bit ? 4u : 2u);
                const size_t yH      = (size_t)c->height;
                const size_t uvH     = (size_t)((c->height + 1) / 2);
                const size_t sYH     = CVPixelBufferGetHeightOfPlane(srcPb, 0);
                const size_t sUVH    = CVPixelBufferGetHeightOfPlane(srcPb, 1);
                const size_t dYH     = CVPixelBufferGetHeightOfPlane(c->convBuf, 0);
                const size_t dUVH    = CVPixelBufferGetHeightOfPlane(c->convBuf, 1);
                const uint8_t *sY  = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(srcPb, 0);
                const uint8_t *sUV = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(srcPb, 1);
                uint8_t *dY  = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(c->convBuf, 0);
                uint8_t *dUV = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(c->convBuf, 1);
                const size_t sYStr  = CVPixelBufferGetBytesPerRowOfPlane(srcPb, 0);
                const size_t sUVStr = CVPixelBufferGetBytesPerRowOfPlane(srcPb, 1);
                const size_t dYStr  = CVPixelBufferGetBytesPerRowOfPlane(c->convBuf, 0);
                const size_t dUVStr = CVPixelBufferGetBytesPerRowOfPlane(c->convBuf, 1);
                if (sY && sUV && dY && dUV &&
                    sYH >= yH && dYH >= yH && sUVH >= uvH && dUVH >= uvH &&
                    sYStr >= yBytes && dYStr >= yBytes && sUVStr >= uvBytes && dUVStr >= uvBytes) {
                    for (size_t y = 0; y < yH; y++)
                        memcpy(dY + y * dYStr, sY + y * sYStr, yBytes);
                    for (size_t y = 0; y < uvH; y++)
                        memcpy(dUV + y * dUVStr, sUV + y * sUVStr, uvBytes);
                    copied = true;
                }
                CVPixelBufferUnlockBaseAddress(c->convBuf, 0);
            }
            CVPixelBufferUnlockBaseAddress(srcPb, kCVPixelBufferLock_ReadOnly);
        }
        if (copied)
            return (CVPixelBufferRef)CFRetain(c->convBuf);
    }

    /* Color-space-accurate native macOS VTPixelTransferSession (32BGRA / 32ARGB / 2vuy / yuvs / y420 / scaling).
     * Always set DestinationYCbCrMatrix (BT.709/BT.601/BT.2020) for exact RGB->YCbCr matrixing; only enable
     * DestinationColorPrimaries/TransferFunction when source explicitly differs from target, avoiding slow
     * ColorSync/Metal gamut-remapping passes on matching SDR/HDR buffers. */
    if (!c->xferSess) {
        c->xferSess = xevenc_create_transfer(c, srcPb);
        if (!c->xferSess) return NULL;
        /* The GPU path of a new session compiles its shaders first: 100 ms, and seconds the first time ever. Until it is
         * ready the same session type converts on the CPU, which starts at once. */
        c->startSess = xevenc_create_transfer(c, srcPb);
        if (c->startSess && VTSessionSetProperty(c->startSess, CFSTR("EnableGPUAcceleratedTransfer"), kCFBooleanFalse) != noErr) {
            CFRelease(c->startSess);
            c->startSess = NULL;
        }
        if (c->startSess) {
            _Atomic bool *ready = c->gpuReady = (_Atomic bool *)malloc(2u * sizeof(int));
            if (ready) {
                atomic_init(ready, false);
                atomic_init(xevenc_ready_refs(ready), 2);
                CVPixelBufferRef scratch = NULL;
                VTPixelTransferSessionRef sess = (VTPixelTransferSessionRef)CFRetain(c->xferSess);
                (void)CVPixelBufferCreate(NULL, CVPixelBufferGetWidth(c->convBuf), CVPixelBufferGetHeight(c->convBuf), dstFmt,
                                          (__bridge CFDictionaryRef)@{ (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{} }, &scratch);
                CFRetain(srcPb);
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    @autoreleasepool {
                        if (scratch) (void)VTPixelTransferSessionTransferImage(sess, srcPb, scratch);
                        atomic_store_explicit(ready, true, memory_order_release);
                        xevenc_release_ready(ready);
                        CFRelease(srcPb);
                        if (scratch) CFRelease(scratch);
                        CFRelease(sess);
                    }
                });
            } else {
                CFRelease(c->startSess);
                c->startSess = NULL;
            }
        }
    }
    if (c->startSess && !atomic_load_explicit(c->gpuReady, memory_order_acquire)) {
        if (VTPixelTransferSessionTransferImage(c->startSess, srcPb, c->convBuf) == noErr)
            return (CVPixelBufferRef)CFRetain(c->convBuf);
        const uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        while (!atomic_load_explicit(c->gpuReady, memory_order_acquire)) {
            if (!xevenc_wait_for_transfer(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start, atomic_load(&c->invalidated)))
                return NULL; /* Both sessions stay alive for the next frame. */
            usleep(1000);
        }
    }
    xevenc_drop_start_transfer(c);

    if (VTPixelTransferSessionTransferImage(c->xferSess, srcPb, c->convBuf) != noErr) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: VTPixelTransferSessionTransferImage failed (srcFmt=0x%08x)", (unsigned)pf);
        return NULL;
    }
    return (CVPixelBufferRef)CFRetain(c->convBuf);
}

/* ---- Hardware Direct Vulkan Encode Execution (Chained DMA -> Encode, Zero Fence #1) ---- */

static bool xevenc_encode_one_frame_vk(XeVEncCtx *c,
                                       CVPixelBufferRef dmaPb,
                                       bool isKey,
                                       bool wantDroppable,
                                       int qp,
                                       uint64_t *outOffset,
                                       uint64_t *outBytes) {
    XeVkDevice *vkd = c->vkd;
    if (!vkd || vkd->dev == VK_NULL_HANDLE || c->gpuHung ||
        __atomic_load_n(&vkd->deviceLost, __ATOMIC_ACQUIRE))
        return false;
    const XeEncVkDmaPixelFormat dmaFmt = c->want10Bit ? XEVENC_VKDMA_FMT_P010 : XEVENC_VKDMA_FMT_NV12;

    if (CVPixelBufferLockBaseAddress(dmaPb, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
        return false;

    /* Step 1: Submit GPU DMA upload on transfer queue signaling timelineSem = xferSigVal (no CPU fence!) */
    const uint64_t xferSigVal = ++c->semVal;
    if (!xevenc_vkdma_submit_upload(&c->vkDma, dmaPb, dmaFmt,
                                    c->width, c->height, (int)c->imgWidth, (int)c->imgHeight,
                                    c->srcImg, c->srcLayout,
                                    c->timelineSem, 0u, xferSigVal)) {
        bool lost = (c->vkDma.lastSubmitResult == VK_ERROR_DEVICE_LOST);
        CVPixelBufferUnlockBaseAddress(dmaPb, kCVPixelBufferLock_ReadOnly);
        if (lost) {
            xevenc_retire_vk_device(vkd);
            xevenc_close_codec_locked(c);
        }
        return false;
    }
    c->srcLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;

    /* Helper to drain submitted transfer if encode recording/submit fails before fence wait */
    bool encSubmitted = false;
    bool ok = false;
    c->droppable = false;
    bool deviceLost = false;
    bool gpuTimedOut = false;

    const int refSlot = (!isKey && c->lastRefSlot >= 0) ? c->lastRefSlot : -1;
    const int curSlot = (refSlot >= 0) ? (1 - refSlot) : 0;

    /* Stage codec/RC state into locals; commit only after vkQueueSubmit2 + fence wait succeed. */
    uint32_t nextH264FrameNum = c->h264FrameNum;
    uint32_t nextH264Poc      = c->h264Poc;
    uint16_t nextH264IdrPicId = c->h264IdrPicId;
    int32_t  nextHevcPoc      = c->hevcPoc;
    uint8_t  nextAv1OrderHint = c->av1OrderHint;
    StdVideoEncodeH264ReferenceInfo  nextH264Ref = {0};
    StdVideoEncodeH265ReferenceInfo  nextH265Ref = {0};
    StdVideoEncodeAV1ExtensionHeader nextAv1Ext  = {0};
    StdVideoEncodeAV1ReferenceInfo   nextAv1Ref  = {0};
    const bool didRcControl = c->rcNeedsControl;

    if (vkd->pResetCommandBuffer(c->encCmdBuf, 0u) != VK_SUCCESS)
        goto finish;
    VkCommandBufferBeginInfo cbBegin = {
        .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
    };
    if (vkd->pBeginCommandBuffer(c->encCmdBuf, &cbBegin) != VK_SUCCESS)
        goto finish;

    /* Reset feedback query on GPU before coding */
    vkd->pCmdResetQueryPool(c->encCmdBuf, c->queryPool, 0u, 1u);

    /* Image barriers: srcImg -> VIDEO_ENCODE_SRC_KHR, curDpb -> VIDEO_ENCODE_DPB_KHR */
    VkImageMemoryBarrier2 imgBars[3];
    uint32_t barCount = 0u;
    imgBars[barCount++] = (VkImageMemoryBarrier2){
        .sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask        = VK_PIPELINE_STAGE_2_NONE,
        .srcAccessMask       = 0u,
        .dstStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
        .dstAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_READ_BIT_KHR,
        .oldLayout           = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        .newLayout           = VK_IMAGE_LAYOUT_VIDEO_ENCODE_SRC_KHR,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .image               = c->srcImg,
        .subresourceRange    = { VK_IMAGE_ASPECT_COLOR_BIT, 0u, 1u, 0u, 1u },
    };
    if (c->dpb[curSlot].layout == VK_IMAGE_LAYOUT_UNDEFINED) {
        imgBars[barCount++] = (VkImageMemoryBarrier2){
            .sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
            .srcStageMask        = VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT,
            .srcAccessMask       = 0u,
            .dstStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
            .dstAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_WRITE_BIT_KHR,
            .oldLayout           = VK_IMAGE_LAYOUT_UNDEFINED,
            .newLayout           = VK_IMAGE_LAYOUT_VIDEO_ENCODE_DPB_KHR,
            .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
            .image               = c->dpb[curSlot].img,
            .subresourceRange    = { VK_IMAGE_ASPECT_COLOR_BIT, 0u, 1u, 0u, 1u },
        };
    } else {
        imgBars[barCount++] = (VkImageMemoryBarrier2){
            .sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
            .srcStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
            .srcAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_READ_BIT_KHR | VK_ACCESS_2_VIDEO_ENCODE_WRITE_BIT_KHR,
            .dstStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
            .dstAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_WRITE_BIT_KHR,
            .oldLayout           = VK_IMAGE_LAYOUT_VIDEO_ENCODE_DPB_KHR,
            .newLayout           = VK_IMAGE_LAYOUT_VIDEO_ENCODE_DPB_KHR,
            .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
            .image               = c->dpb[curSlot].img,
            .subresourceRange    = { VK_IMAGE_ASPECT_COLOR_BIT, 0u, 1u, 0u, 1u },
        };
    }
    if (refSlot >= 0) {
        imgBars[barCount++] = (VkImageMemoryBarrier2){
            .sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
            .srcStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
            .srcAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_WRITE_BIT_KHR,
            .dstStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
            .dstAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_READ_BIT_KHR,
            .oldLayout           = VK_IMAGE_LAYOUT_VIDEO_ENCODE_DPB_KHR,
            .newLayout           = VK_IMAGE_LAYOUT_VIDEO_ENCODE_DPB_KHR,
            .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
            .image               = c->dpb[refSlot].img,
            .subresourceRange    = { VK_IMAGE_ASPECT_COLOR_BIT, 0u, 1u, 0u, 1u },
        };
    }
    VkDependencyInfo preDep = {
        .sType                   = VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .imageMemoryBarrierCount = barCount,
        .pImageMemoryBarriers    = imgBars,
    };
    vkd->pCmdPipelineBarrier2(c->encCmdBuf, &preDep);

    /* Rate Control structures (HuC Hardware BRC when supported, else DISABLED/CQP) */
    const uint32_t fpsNum = (uint32_t)llround((c->activeFps >= 1.0 && c->activeFps <= 240.0 ? c->activeFps : 30.0) * 1000.0);
    const uint32_t fpsDen = 1000u;

    VkVideoEncodeH264RateControlInfoKHR      h264RcInfo = { .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_RATE_CONTROL_INFO_KHR };
    VkVideoEncodeH264RateControlLayerInfoKHR h264RcLayer = { .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_RATE_CONTROL_LAYER_INFO_KHR };
    VkVideoEncodeH265RateControlInfoKHR      h265RcInfo = { .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_RATE_CONTROL_INFO_KHR };
    VkVideoEncodeH265RateControlLayerInfoKHR h265RcLayer = { .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_RATE_CONTROL_LAYER_INFO_KHR };
    VkVideoEncodeAV1RateControlInfoKHR       av1RcInfo = { .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_RATE_CONTROL_INFO_KHR };
    VkVideoEncodeAV1RateControlLayerInfoKHR  av1RcLayer = { .sType = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_RATE_CONTROL_LAYER_INFO_KHR };

    uint64_t avgBr = (uint64_t)(c->activeBitrate > 0 ? c->activeBitrate : 4000000);
    uint64_t maxBr = (c->activeBitrate > 0)
                     ? (c->activeCbr ? avgBr : ((avgBr <= UINT64_MAX / 3u) ? ((avgBr * 3u) / 2u) : avgBr))
                     : 6000000u;
    if (c->encCaps.maxBitrate > 0u) {
        if (avgBr > c->encCaps.maxBitrate) avgBr = c->encCaps.maxBitrate;
        if (maxBr > c->encCaps.maxBitrate) maxBr = c->encCaps.maxBitrate;
    }
    VkVideoEncodeRateControlLayerInfoKHR rcLayer = {
        .sType                = VK_STRUCTURE_TYPE_VIDEO_ENCODE_RATE_CONTROL_LAYER_INFO_KHR,
        .averageBitrate       = avgBr,
        .maxBitrate           = maxBr,
        .frameRateNumerator   = fpsNum,
        .frameRateDenominator = fpsDen,
    };
    VkVideoEncodeRateControlInfoKHR rcInfo = {
        .sType                        = VK_STRUCTURE_TYPE_VIDEO_ENCODE_RATE_CONTROL_INFO_KHR,
        .rateControlMode              = c->activeRcMode,
        .layerCount                   = c->hwBrcActive ? 1u : 0u,
        .pLayers                      = c->hwBrcActive ? &rcLayer : NULL,
        .virtualBufferSizeInMs        = c->hwBrcActive ? (c->activeCbr ? 1000u : 1500u) : 0u,
        .initialVirtualBufferSizeInMs = c->hwBrcActive ? (c->activeCbr ? 750u : 1000u) : 0u,
    };

    if (c->codecType == kCMVideoCodecType_H264) {
        h264RcInfo.flags                  = VK_VIDEO_ENCODE_H264_RATE_CONTROL_REGULAR_GOP_BIT_KHR |
                                            VK_VIDEO_ENCODE_H264_RATE_CONTROL_REFERENCE_PATTERN_FLAT_BIT_KHR;
        h264RcInfo.gopFrameCount          = (uint32_t)c->gopSize;
        h264RcInfo.idrPeriod              = (uint32_t)c->gopSize;
        h264RcInfo.consecutiveBFrameCount = 0u;
        h264RcInfo.temporalLayerCount     = c->hwBrcActive ? 1u : 0u;
        rcInfo.pNext = &h264RcInfo;
        if (c->hwBrcActive) {
            h264RcLayer.useMinQp = VK_TRUE;
            h264RcLayer.minQp    = (VkVideoEncodeH264QpKHR){ c->rc.minQp, c->rc.minQp, c->rc.minQp };
            h264RcLayer.useMaxQp = VK_TRUE;
            h264RcLayer.maxQp    = (VkVideoEncodeH264QpKHR){ c->rc.maxQp, c->rc.maxQp, c->rc.maxQp };
            rcLayer.pNext        = &h264RcLayer;
        }
    } else if (c->codecType == kCMVideoCodecType_HEVC) {
        h265RcInfo.flags                  = VK_VIDEO_ENCODE_H265_RATE_CONTROL_REGULAR_GOP_BIT_KHR |
                                            VK_VIDEO_ENCODE_H265_RATE_CONTROL_REFERENCE_PATTERN_FLAT_BIT_KHR;
        h265RcInfo.gopFrameCount          = (uint32_t)c->gopSize;
        h265RcInfo.idrPeriod              = (uint32_t)c->gopSize;
        h265RcInfo.consecutiveBFrameCount = 0u;
        h265RcInfo.subLayerCount          = c->hwBrcActive ? 1u : 0u;
        rcInfo.pNext = &h265RcInfo;
        if (c->hwBrcActive) {
            h265RcLayer.useMinQp = VK_TRUE;
            h265RcLayer.minQp    = (VkVideoEncodeH265QpKHR){ c->rc.minQp, c->rc.minQp, c->rc.minQp };
            h265RcLayer.useMaxQp = VK_TRUE;
            h265RcLayer.maxQp    = (VkVideoEncodeH265QpKHR){ c->rc.maxQp, c->rc.maxQp, c->rc.maxQp };
            rcLayer.pNext        = &h265RcLayer;
        }
    } else {
        av1RcInfo.flags                             = VK_VIDEO_ENCODE_AV1_RATE_CONTROL_REGULAR_GOP_BIT_KHR |
                                                      VK_VIDEO_ENCODE_AV1_RATE_CONTROL_REFERENCE_PATTERN_FLAT_BIT_KHR;
        av1RcInfo.gopFrameCount                     = (uint32_t)c->gopSize;
        av1RcInfo.keyFramePeriod                    = (uint32_t)c->gopSize;
        av1RcInfo.consecutiveBipredictiveFrameCount = 0u;
        av1RcInfo.temporalLayerCount                = c->hwBrcActive ? 1u : 0u;
        rcInfo.pNext = &av1RcInfo;
        if (c->hwBrcActive) {
            av1RcLayer.useMinQIndex = VK_TRUE;
            av1RcLayer.minQIndex    = (VkVideoEncodeAV1QIndexKHR){ (uint32_t)c->rc.minQp, (uint32_t)c->rc.minQp, (uint32_t)c->rc.minQp };
            av1RcLayer.useMaxQIndex = VK_TRUE;
            av1RcLayer.maxQIndex    = (VkVideoEncodeAV1QIndexKHR){ (uint32_t)c->rc.maxQp, (uint32_t)c->rc.maxQp, (uint32_t)c->rc.maxQp };
            rcLayer.pNext           = &av1RcLayer;
        }
    }

    /* Reference & setup picture resources */
    VkVideoPictureResourceInfoKHR curDpbRes = {
        .sType            = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR,
        .codedOffset      = { 0, 0 },
        .codedExtent      = { (uint32_t)c->width, (uint32_t)c->height },
        .baseArrayLayer   = 0u,
        .imageViewBinding = c->dpb[curSlot].view,
    };
    VkVideoPictureResourceInfoKHR refDpbRes = {
        .sType            = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR,
        .codedOffset      = { 0, 0 },
        .codedExtent      = { (uint32_t)c->width, (uint32_t)c->height },
        .baseArrayLayer   = 0u,
        .imageViewBinding = (refSlot >= 0) ? c->dpb[refSlot].view : VK_NULL_HANDLE,
    };

    VkVideoReferenceSlotInfoKHR setupSlot = {
        .sType            = VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR,
        .slotIndex        = curSlot,
        .pPictureResource = &curDpbRes,
    };
    VkVideoReferenceSlotInfoKHR activeRefSlot = {
        .sType            = VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR,
        .slotIndex        = refSlot,
        .pPictureResource = &refDpbRes,
    };

    /* Codec-specific per-frame structures (all stack-local, non-const safe) */
    StdVideoEncodeH264ReferenceListsInfo h264RefLists;
    StdVideoEncodeH264PictureInfo        h264PicInfo;
    StdVideoEncodeH264SliceHeader        h264SliceHdr;
    VkVideoEncodeH264NaluSliceInfoKHR    h264NaluSlice;
    VkVideoEncodeH264PictureInfoKHR      vkH264Pic;
    VkVideoEncodeH264DpbSlotInfoKHR      h264CurDpbInfo, h264RefDpbInfo;

    StdVideoEncodeH265ReferenceListsInfo     h265RefLists;
    StdVideoH265ShortTermRefPicSet           h265StRps;
    StdVideoEncodeH265LongTermRefPics        h265LtRps;
    StdVideoEncodeH265PictureInfo            h265PicInfo;
    StdVideoEncodeH265SliceSegmentHeader     h265SliceHdr;
    VkVideoEncodeH265NaluSliceSegmentInfoKHR h265NaluSlice;
    VkVideoEncodeH265PictureInfoKHR          vkH265Pic;
    VkVideoEncodeH265DpbSlotInfoKHR          h265CurDpbInfo, h265RefDpbInfo;

    StdVideoAV1TileInfo              av1TileInfo;
    StdVideoAV1Quantization          av1Quant;
    StdVideoAV1Segmentation          av1Seg;
    StdVideoAV1LoopFilter            av1Lf;
    StdVideoAV1CDEF                  av1Cdef;
    StdVideoAV1LoopRestoration       av1Lr;
    StdVideoAV1GlobalMotion          av1Gm;
    StdVideoEncodeAV1ExtensionHeader av1ExtHdr;
    StdVideoEncodeAV1PictureInfo     av1PicInfo;
    VkVideoEncodeAV1PictureInfoKHR   vkAv1Pic;
    VkVideoEncodeAV1DpbSlotInfoKHR   av1CurDpbInfo, av1RefDpbInfo;

    VkVideoEncodeInfoKHR encInfo = {
        .sType               = VK_STRUCTURE_TYPE_VIDEO_ENCODE_INFO_KHR,
        .dstBuffer           = c->bitstreamBuf,
        .dstBufferOffset     = 0u,
        .dstBufferRange      = c->bitstreamSize,
        .srcPictureResource  = {
            .sType            = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR,
            .codedOffset      = { 0, 0 },
            .codedExtent      = { (uint32_t)c->width, (uint32_t)c->height },
            .baseArrayLayer   = 0u,
            .imageViewBinding = c->srcView,
        },
        .pSetupReferenceSlot = &setupSlot,
        .referenceSlotCount  = (refSlot >= 0) ? 1u : 0u,
        .pReferenceSlots     = (refSlot >= 0) ? &activeRefSlot : NULL,
    };

    if (c->codecType == kCMVideoCodecType_H264) {
        const uint32_t fnMask  = (1u << c->h264Log2MaxFrameNum) - 1u;
        const uint32_t pocMask = (1u << c->h264Log2MaxPocLsb) - 1u;
        const int clampedQp = xevenc_clamp_int(qp, 10, 51);
        const bool isIdr = (isKey || refSlot < 0);

        if (isIdr) {
            nextH264FrameNum = 0u;
            nextH264Poc      = 0u;
            nextH264IdrPicId = (uint16_t)((c->h264IdrPicId + 1u) & 1u);
        } else {
            nextH264FrameNum = (c->h264FrameNum + 1u) & fnMask;
            nextH264Poc      = (c->h264Poc + 2u) & pocMask;
        }

        memset(&h264RefLists, 0, sizeof(h264RefLists));
        memset(h264RefLists.RefPicList0, STD_VIDEO_H264_NO_REFERENCE_PICTURE, sizeof(h264RefLists.RefPicList0));
        memset(h264RefLists.RefPicList1, STD_VIDEO_H264_NO_REFERENCE_PICTURE, sizeof(h264RefLists.RefPicList1));
        if (!isIdr) {
            h264RefLists.num_ref_idx_l0_active_minus1 = 0u;
            h264RefLists.RefPicList0[0] = (uint8_t)refSlot;
        }

        h264PicInfo = (StdVideoEncodeH264PictureInfo){
            .flags = {
                .IdrPicFlag   = isIdr ? 1u : 0u,
                .is_reference = (wantDroppable && !isIdr) ? 0u : 1u,
            },
            .seq_parameter_set_id = 0u,
            .pic_parameter_set_id = 0u,
            .idr_pic_id           = nextH264IdrPicId,
            .primary_pic_type     = isIdr ? STD_VIDEO_H264_PICTURE_TYPE_IDR : STD_VIDEO_H264_PICTURE_TYPE_P,
            .frame_num            = nextH264FrameNum,
            .PicOrderCnt          = (int32_t)nextH264Poc,
            .temporal_id          = 0u,
            .pRefLists            = &h264RefLists,
        };
        h264SliceHdr = (StdVideoEncodeH264SliceHeader){
            .flags = {
                .direct_spatial_mv_pred_flag = 1u,
            },
            .first_mb_in_slice             = 0u,
            .slice_type                    = isIdr ? STD_VIDEO_H264_SLICE_TYPE_I : STD_VIDEO_H264_SLICE_TYPE_P,
            .slice_qp_delta                = (int8_t)(clampedQp - 26),
            .cabac_init_idc                = STD_VIDEO_H264_CABAC_INIT_IDC_0,
            .disable_deblocking_filter_idc = STD_VIDEO_H264_DISABLE_DEBLOCKING_FILTER_IDC_DISABLED,
        };
        h264NaluSlice = (VkVideoEncodeH264NaluSliceInfoKHR){
            .sType           = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_NALU_SLICE_INFO_KHR,
            .constantQp      = c->hwBrcActive ? 0 : clampedQp,
            .pStdSliceHeader = &h264SliceHdr,
        };
        vkH264Pic = (VkVideoEncodeH264PictureInfoKHR){
            .sType               = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_PICTURE_INFO_KHR,
            .naluSliceEntryCount = 1u,
            .pNaluSliceEntries   = &h264NaluSlice,
            .pStdPictureInfo     = &h264PicInfo,
        };
        encInfo.pNext = &vkH264Pic;

        nextH264Ref = (StdVideoEncodeH264ReferenceInfo){
            .primary_pic_type = h264PicInfo.primary_pic_type,
            .FrameNum         = h264PicInfo.frame_num,
            .PicOrderCnt      = h264PicInfo.PicOrderCnt,
            .temporal_id      = 0u,
        };
        h264CurDpbInfo = (VkVideoEncodeH264DpbSlotInfoKHR){
            .sType             = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_DPB_SLOT_INFO_KHR,
            .pStdReferenceInfo = &nextH264Ref,
        };
        setupSlot.pNext = &h264CurDpbInfo;

        if (refSlot >= 0) {
            h264RefDpbInfo = (VkVideoEncodeH264DpbSlotInfoKHR){
                .sType             = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_DPB_SLOT_INFO_KHR,
                .pStdReferenceInfo = &c->dpb[refSlot].h264Ref,
            };
            activeRefSlot.pNext = &h264RefDpbInfo;
        }
    } else if (c->codecType == kCMVideoCodecType_HEVC) {
        const int clampedQp = xevenc_clamp_int(qp, 10, 51);
        const bool isIdr = (isKey || refSlot < 0);

        if (isIdr) {
            nextHevcPoc = 0;
        } else {
            nextHevcPoc = (c->hevcPoc + 1) & 0xFFF; /* 12-bit POC LSB */
        }

        memset(&h265RefLists, 0, sizeof(h265RefLists));
        memset(h265RefLists.RefPicList0, STD_VIDEO_H265_NO_REFERENCE_PICTURE, sizeof(h265RefLists.RefPicList0));
        memset(h265RefLists.RefPicList1, STD_VIDEO_H265_NO_REFERENCE_PICTURE, sizeof(h265RefLists.RefPicList1));
        memset(&h265StRps, 0, sizeof(h265StRps));
        memset(&h265LtRps, 0, sizeof(h265LtRps));

        if (!isIdr) {
            h265RefLists.num_ref_idx_l0_active_minus1 = 0u;
            h265RefLists.num_ref_idx_l1_active_minus1 = 0u;
            h265RefLists.RefPicList0[0] = (uint8_t)refSlot;
            h265RefLists.RefPicList1[0] = (uint8_t)refSlot;
            int32_t deltaPoc = nextHevcPoc - c->dpb[refSlot].h265Ref.PicOrderCntVal;
            if (deltaPoc <= 0) deltaPoc += 4096;
            if (deltaPoc < 1) deltaPoc = 1;
            h265StRps.num_negative_pics      = 1u;
            h265StRps.num_positive_pics      = 0u;
            h265StRps.delta_poc_s0_minus1[0] = (uint16_t)(deltaPoc - 1);
            h265StRps.used_by_curr_pic_s0_flag = 1u;
        }

        h265PicInfo = (StdVideoEncodeH265PictureInfo){
            .flags = {
                .is_reference                   = 1u,
                .IrapPicFlag                    = isIdr ? 1u : 0u,
                .pic_output_flag                = 1u,
                .short_term_ref_pic_set_sps_flag = 0u,
                .slice_temporal_mvp_enabled_flag = 0u,
            },
            .pic_type                  = isIdr ? STD_VIDEO_H265_PICTURE_TYPE_IDR : STD_VIDEO_H265_PICTURE_TYPE_P,
            .sps_video_parameter_set_id = 0u,
            .pps_seq_parameter_set_id  = 0u,
            .pps_pic_parameter_set_id  = 0u,
            .PicOrderCntVal            = nextHevcPoc,
            .TemporalId                = 0u,
            .pRefLists                 = &h265RefLists,
            .pShortTermRefPicSet       = &h265StRps,
            .pLongTermRefPics          = &h265LtRps,
        };
        h265SliceHdr = (StdVideoEncodeH265SliceSegmentHeader){
            .flags = {
                .first_slice_segment_in_pic_flag           = 1u,
                .slice_sao_luma_flag                       = 1u,
                .slice_sao_chroma_flag                     = 1u,
                .collocated_from_l0_flag                   = 1u,
                .slice_loop_filter_across_slices_enabled_flag = 1u,
            },
            .slice_type            = isIdr ? STD_VIDEO_H265_SLICE_TYPE_I : STD_VIDEO_H265_SLICE_TYPE_P,
            .slice_segment_address = 0u,
            .collocated_ref_idx    = 0u,
            .MaxNumMergeCand       = 5u,
            .slice_qp_delta        = (int8_t)(clampedQp - 26),
        };
        h265NaluSlice = (VkVideoEncodeH265NaluSliceSegmentInfoKHR){
            .sType                   = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_NALU_SLICE_SEGMENT_INFO_KHR,
            .constantQp              = c->hwBrcActive ? 0 : clampedQp,
            .pStdSliceSegmentHeader  = &h265SliceHdr,
        };
        vkH265Pic = (VkVideoEncodeH265PictureInfoKHR){
            .sType                     = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_PICTURE_INFO_KHR,
            .naluSliceSegmentEntryCount = 1u,
            .pNaluSliceSegmentEntries  = &h265NaluSlice,
            .pStdPictureInfo           = &h265PicInfo,
        };
        encInfo.pNext = &vkH265Pic;

        nextH265Ref = (StdVideoEncodeH265ReferenceInfo){
            .pic_type       = h265PicInfo.pic_type,
            .PicOrderCntVal = h265PicInfo.PicOrderCntVal,
            .TemporalId     = 0u,
        };
        h265CurDpbInfo = (VkVideoEncodeH265DpbSlotInfoKHR){
            .sType             = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_DPB_SLOT_INFO_KHR,
            .pStdReferenceInfo = &nextH265Ref,
        };
        setupSlot.pNext = &h265CurDpbInfo;

        if (refSlot >= 0) {
            h265RefDpbInfo = (VkVideoEncodeH265DpbSlotInfoKHR){
                .sType             = VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_DPB_SLOT_INFO_KHR,
                .pStdReferenceInfo = &c->dpb[refSlot].h265Ref,
            };
            activeRefSlot.pNext = &h265RefDpbInfo;
        }
    } else {
        /* AV1 */
        const uint8_t qIdx = (uint8_t)xevenc_clamp_int(qp, 1, 255);
        const bool isIntra = (isKey || refSlot < 0);

        if (isIntra) {
            nextAv1OrderHint = 0u;
        } else {
            nextAv1OrderHint = (uint8_t)((c->av1OrderHint + 1u) & 0xFFu);
        }

        av1TileInfo = (StdVideoAV1TileInfo){
            .flags = { .uniform_tile_spacing_flag = 1u },
            .TileCols = c->av1TileCols ? c->av1TileCols : 1u,
            .TileRows = c->av1TileRows ? c->av1TileRows : 1u,
        };
        memset(&av1Quant, 0, sizeof(av1Quant));
        av1Quant.base_q_idx = qIdx;
        memset(&av1Seg, 0, sizeof(av1Seg));
        memset(&av1Lf, 0, sizeof(av1Lf));
        static const int8_t kDefaultRefDeltas[STD_VIDEO_AV1_TOTAL_REFS_PER_FRAME] = { 1, 0, 0, 0, -1, 0, -1, -1 };
        memcpy(av1Lf.loop_filter_ref_deltas, kDefaultRefDeltas, sizeof(kDefaultRefDeltas));
        av1Lf.update_mode_delta = 1u;
        memset(&av1Cdef, 0, sizeof(av1Cdef));
        memset(&av1Lr, 0, sizeof(av1Lr));
        av1Lr.LoopRestorationSize[0] = 1u;
        av1Lr.LoopRestorationSize[1] = 1u;
        av1Lr.LoopRestorationSize[2] = 1u;
        memset(&av1Gm, 0, sizeof(av1Gm));
        memset(&av1ExtHdr, 0, sizeof(av1ExtHdr));

        memset(&av1PicInfo, 0, sizeof(av1PicInfo));
        av1PicInfo.flags.error_resilient_mode = isIntra ? 1u : 0u;
        av1PicInfo.flags.show_frame           = 1u;
        av1PicInfo.flags.showable_frame       = isIntra ? 0u : 1u;
        av1PicInfo.frame_type                 = isIntra ? STD_VIDEO_AV1_FRAME_TYPE_KEY : STD_VIDEO_AV1_FRAME_TYPE_INTER;
        av1PicInfo.current_frame_id           = (uint32_t)curSlot;
        av1PicInfo.order_hint                 = nextAv1OrderHint;
        av1PicInfo.primary_ref_frame          = isIntra ? STD_VIDEO_AV1_PRIMARY_REF_NONE : 0u; /* 0 = LAST_FRAME */
        av1PicInfo.refresh_frame_flags        = isIntra ? 0xFFu : (uint8_t)(1u << curSlot);
        av1PicInfo.render_width_minus_1       = (uint16_t)(c->width - 1);
        av1PicInfo.render_height_minus_1      = (uint16_t)(c->height - 1);
        av1PicInfo.interpolation_filter       = STD_VIDEO_AV1_INTERPOLATION_FILTER_EIGHTTAP;
        av1PicInfo.TxMode                     = STD_VIDEO_AV1_TX_MODE_SELECT;
        av1PicInfo.pTileInfo                  = &av1TileInfo;
        av1PicInfo.pQuantization              = &av1Quant;
        av1PicInfo.pSegmentation              = &av1Seg;
        av1PicInfo.pLoopFilter                = &av1Lf;
        av1PicInfo.pCDEF                      = &av1Cdef;
        av1PicInfo.pLoopRestoration           = &av1Lr;
        av1PicInfo.pGlobalMotion              = &av1Gm;
        av1PicInfo.pExtensionHeader           = &av1ExtHdr;

        if (!isIntra) {
            const uint8_t refOh = c->dpb[refSlot].av1Ref.OrderHint;
            for (int r = 0; r < (int)STD_VIDEO_AV1_NUM_REF_FRAMES; r++)
                av1PicInfo.ref_order_hint[r] = refOh;
            for (int r = 0; r < (int)STD_VIDEO_AV1_REFS_PER_FRAME; r++)
                av1PicInfo.ref_frame_idx[r] = (int8_t)refSlot;
        }

        vkAv1Pic = (VkVideoEncodeAV1PictureInfoKHR){
            .sType            = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_PICTURE_INFO_KHR,
            .predictionMode   = isIntra ? VK_VIDEO_ENCODE_AV1_PREDICTION_MODE_INTRA_ONLY_KHR
                                        : VK_VIDEO_ENCODE_AV1_PREDICTION_MODE_SINGLE_REFERENCE_KHR,
            .rateControlGroup = isIntra ? VK_VIDEO_ENCODE_AV1_RATE_CONTROL_GROUP_INTRA_KHR
                                        : VK_VIDEO_ENCODE_AV1_RATE_CONTROL_GROUP_PREDICTIVE_KHR,
            .constantQIndex   = qIdx,
            .pStdPictureInfo  = &av1PicInfo,
        };
        for (int i = 0; i < (int)STD_VIDEO_AV1_REFS_PER_FRAME; i++)
            vkAv1Pic.referenceNameSlotIndices[i] = -1;
        if (!isIntra)
            vkAv1Pic.referenceNameSlotIndices[0] = refSlot; /* LAST_FRAME */
        encInfo.pNext = &vkAv1Pic;

        nextAv1Ext = (StdVideoEncodeAV1ExtensionHeader){ 0u, 0u };
        nextAv1Ref = (StdVideoEncodeAV1ReferenceInfo){
            .RefFrameId       = (uint32_t)curSlot,
            .frame_type       = av1PicInfo.frame_type,
            .OrderHint        = av1PicInfo.order_hint,
            .pExtensionHeader = &nextAv1Ext,
        };
        av1CurDpbInfo = (VkVideoEncodeAV1DpbSlotInfoKHR){
            .sType             = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_DPB_SLOT_INFO_KHR,
            .pStdReferenceInfo = &nextAv1Ref,
        };
        setupSlot.pNext = &av1CurDpbInfo;

        if (refSlot >= 0) {
            av1RefDpbInfo = (VkVideoEncodeAV1DpbSlotInfoKHR){
                .sType             = VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_DPB_SLOT_INFO_KHR,
                .pStdReferenceInfo = &c->dpb[refSlot].av1Ref,
            };
            activeRefSlot.pNext = &av1RefDpbInfo;
        }
    }

    /* BeginVideoCoding requires active ref slots + setup slot with slotIndex = -1 */
    VkVideoReferenceSlotInfoKHR beginSlots[2];
    uint32_t beginSlotCount = 0u;
    if (refSlot >= 0)
        beginSlots[beginSlotCount++] = activeRefSlot;
    beginSlots[beginSlotCount] = setupSlot;
    beginSlots[beginSlotCount].slotIndex = -1;
    beginSlots[beginSlotCount].pNext = NULL;
    beginSlotCount++;

    VkVideoBeginCodingInfoKHR beginCoding = {
        .sType                  = VK_STRUCTURE_TYPE_VIDEO_BEGIN_CODING_INFO_KHR,
        .pNext                  = c->rcNeedsControl ? NULL : &rcInfo,
        .videoSession           = c->videoSession,
        .videoSessionParameters = c->sessionParams,
        .referenceSlotCount     = beginSlotCount,
        .pReferenceSlots        = beginSlots,
    };
    vkd->pCmdBeginVideoCoding(c->encCmdBuf, &beginCoding);

    if (didRcControl) {
        VkVideoEncodeQualityLevelInfoKHR qlCtrl = {
            .sType        = VK_STRUCTURE_TYPE_VIDEO_ENCODE_QUALITY_LEVEL_INFO_KHR,
            .pNext        = &rcInfo,
            .qualityLevel = 0u,
        };
        VkVideoCodingControlInfoKHR ctrl = {
            .sType = VK_STRUCTURE_TYPE_VIDEO_CODING_CONTROL_INFO_KHR,
            .pNext = &qlCtrl,
            .flags = VK_VIDEO_CODING_CONTROL_ENCODE_QUALITY_LEVEL_BIT_KHR |
                     VK_VIDEO_CODING_CONTROL_ENCODE_RATE_CONTROL_BIT_KHR |
                     (c->rcNeedsReset ? VK_VIDEO_CODING_CONTROL_RESET_BIT_KHR : 0u),
        };
        vkd->pCmdControlVideoCoding(c->encCmdBuf, &ctrl);
    }

    vkd->pCmdBeginQuery(c->encCmdBuf, c->queryPool, 0u, 0u);
    vkd->pCmdEncodeVideo(c->encCmdBuf, &encInfo);
    vkd->pCmdEndQuery(c->encCmdBuf, c->queryPool, 0u);

    VkVideoEndCodingInfoKHR endCoding = { .sType = VK_STRUCTURE_TYPE_VIDEO_END_CODING_INFO_KHR };
    vkd->pCmdEndVideoCoding(c->encCmdBuf, &endCoding);

    VkBufferMemoryBarrier2 bsBar = {
        .sType               = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
        .srcStageMask        = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
        .srcAccessMask       = VK_ACCESS_2_VIDEO_ENCODE_WRITE_BIT_KHR,
        .dstStageMask        = VK_PIPELINE_STAGE_2_HOST_BIT,
        .dstAccessMask       = VK_ACCESS_2_HOST_READ_BIT,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .buffer              = c->bitstreamBuf,
        .offset              = 0u,
        .size                = VK_WHOLE_SIZE,
    };
    VkDependencyInfo postDep = {
        .sType                    = VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .bufferMemoryBarrierCount = 1u,
        .pBufferMemoryBarriers    = &bsBar,
    };
    vkd->pCmdPipelineBarrier2(c->encCmdBuf, &postDep);

    if (vkd->pEndCommandBuffer(c->encCmdBuf) != VK_SUCCESS ||
        vkd->pResetFences(vkd->dev, 1u, &c->encFence) != VK_SUCCESS)
        goto finish;

    /* Submit encode CB waiting on transfer timelineSem == xferSigVal, signaling encFence */
    VkSemaphoreSubmitInfo waitSem = {
        .sType     = VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
        .semaphore = c->timelineSem,
        .value     = xferSigVal,
        .stageMask = VK_PIPELINE_STAGE_2_VIDEO_ENCODE_BIT_KHR,
    };
    VkCommandBufferSubmitInfo cmdSub = {
        .sType         = VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO,
        .commandBuffer = c->encCmdBuf,
    };
    VkSubmitInfo2 subInfo = {
        .sType                  = VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
        .waitSemaphoreInfoCount = 1u,
        .pWaitSemaphoreInfos    = &waitSem,
        .commandBufferInfoCount = 1u,
        .pCommandBufferInfos    = &cmdSub,
    };

    pthread_mutex_lock(&vkd->encQueueMtx);
    VkResult subRes = vkd->pQueueSubmit2(vkd->encQueue, 1u, &subInfo, c->encFence);
    pthread_mutex_unlock(&vkd->encQueueMtx);
    if (subRes != VK_SUCCESS) {
        if (subRes == VK_ERROR_DEVICE_LOST) deviceLost = true;
        goto finish;
    }

    encSubmitted = true;
    VkResult waitRes = vkd->pWaitForFences(vkd->dev, 1u, &c->encFence, VK_TRUE, XEVENC_VK_WAIT_TIMEOUT_NS);
    if (waitRes != VK_SUCCESS) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: vkWaitForFences failed (%d)", (int)waitRes);
        if (waitRes == VK_ERROR_DEVICE_LOST) deviceLost = true;
        else gpuTimedOut = true;
        goto finish;
    }

    /* GPU command buffer completed: image layouts and RC control transitions took effect on GPU. */
    c->srcLayout = VK_IMAGE_LAYOUT_VIDEO_ENCODE_SRC_KHR;
    c->dpb[curSlot].layout = VK_IMAGE_LAYOUT_VIDEO_ENCODE_DPB_KHR;
    if (didRcControl) {
        c->rcNeedsControl = false;
        c->rcNeedsReset   = false;
    }

    /* P1-5: Read query feedback WITH VK_QUERY_RESULT_WITH_STATUS_BIT_KHR: { offset, bytesWritten, status }.
     * Advance frame_num/POC/order_hint and commit dpb[curSlot]/lastRefSlot ONLY when
     * status == VK_QUERY_RESULT_STATUS_COMPLETE_KHR && qBytes > 0! */
    uint64_t qdata[3] = { 0u, 0u, 0u };
    VkResult qres = vkd->pGetQueryPoolResults(vkd->dev, c->queryPool, 0u, 1u,
                                              sizeof(qdata), qdata, sizeof(qdata),
                                              VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT |
                                              VK_QUERY_RESULT_WITH_STATUS_BIT_KHR);
    if (qres != VK_SUCCESS) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: vkGetQueryPoolResults failed (%d)", (int)qres);
        if (qres == VK_ERROR_DEVICE_LOST) deviceLost = true;
        c->lastRefSlot = -1;
        goto finish;
    }

    const uint64_t qOff = qdata[0];
    const uint64_t qBytes = qdata[1];
    const int32_t qStatus = (int32_t)(int64_t)qdata[2];
    if (!xevenc_encode_feedback_valid(qStatus, qOff, qBytes, (uint64_t)c->bitstreamSize)) {
        os_log_error(OS_LOG_DEFAULT, "XeVEnc: invalid encode feedback status=%d offset=%llu bytes=%llu (cap=%llu)",
                     (int)qStatus, (unsigned long long)qOff, (unsigned long long)qBytes,
                     (unsigned long long)c->bitstreamSize);
        c->lastRefSlot = -1;
        if (qStatus == VK_QUERY_RESULT_STATUS_INSUFFICIENT_BITSTREAM_BUFFER_RANGE_KHR &&
            c->bitstreamSize < (VkDeviceSize)(64u << 20)) {
            VkDeviceSize nextSize = (c->bitstreamSize <= (VkDeviceSize)(32u << 20))
                ? (c->bitstreamSize * 2u) : (VkDeviceSize)(64u << 20);
            if (xevenc_alloc_bitstream_buffer_locked(c, nextSize)) {
                os_log(OS_LOG_DEFAULT, "XeVEnc: grew bitstream buffer to %llu bytes after insufficient range",
                       (unsigned long long)c->bitstreamSize);
            }
        }
        goto finish;
    }

    /* Targeted cache invalidation on ONLY the written slice (#2 — eliminates 25 MB clflushopt storm!) */
    if (!c->bitstreamCoherent) {
        const VkDeviceSize atom = vkd->nonCoherentAtomSize;
        const VkDeviceSize invOff = (qOff / atom) * atom;
        VkDeviceSize invEnd = ((qOff + qBytes + atom - 1u) / atom) * atom;
        if (invEnd > c->bitstreamAllocSize) invEnd = c->bitstreamAllocSize;
        VkMappedMemoryRange invRange = {
            .sType  = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE,
            .memory = c->bitstreamMem,
            .offset = invOff,
            .size   = invEnd - invOff,
        };
        vkd->pInvalidateMappedMemoryRanges(vkd->dev, 1u, &invRange);
    }

    /* Commit codec POC/frame_num/order_hint and DPB reference metadata ONLY on verified COMPLETE feedback. */
    if (c->codecType == kCMVideoCodecType_H264) {
        /* The stream decides: a driver that marks the picture as a reference anyway makes it one for the decoder. */
        c->droppable = wantDroppable && !xevenc_h264_is_reference(c->bitstreamMap + qOff, (size_t)qBytes);
        if (!c->droppable) c->h264FrameNum = nextH264FrameNum;
        c->h264Poc      = nextH264Poc;
        c->h264IdrPicId = nextH264IdrPicId;
        c->dpb[curSlot].h264Ref = nextH264Ref;
    } else if (c->codecType == kCMVideoCodecType_HEVC) {
        c->hevcPoc = nextHevcPoc;
        c->dpb[curSlot].h265Ref = nextH265Ref;
    } else {
        c->av1OrderHint = nextAv1OrderHint;
        c->dpb[curSlot].av1Ext = nextAv1Ext;
        c->dpb[curSlot].av1Ref = nextAv1Ref;
        c->dpb[curSlot].av1Ref.pExtensionHeader = &c->dpb[curSlot].av1Ext;
    }
    if (!c->droppable) c->lastRefSlot = curSlot;
    *outOffset = qOff;
    *outBytes  = qBytes;
    ok = true;

finish:
    if (!encSubmitted) {
        /* Transfer was submitted; wait on timeline semaphore (bounded 5s) before unlocking CVPixelBuffer! */
        VkSemaphoreWaitInfo wi = {
            .sType          = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO,
            .semaphoreCount = 1u,
            .pSemaphores    = &c->timelineSem,
            .pValues        = &xferSigVal,
        };
        VkResult swr = vkd->pWaitSemaphores(vkd->dev, &wi, XEVENC_VK_WAIT_TIMEOUT_NS);
        if (swr == VK_ERROR_DEVICE_LOST) {
            deviceLost = true;
        } else if (swr != VK_SUCCESS) {
            gpuTimedOut = true;
        }
    }
    if (gpuTimedOut) {
        /* GPU has not stopped referencing dmaPb; keep dmaPb locked & retained until reaped. */
        c->gpuHung       = true;
        c->hungWaitFence = encSubmitted;
        c->hungSemVal    = xferSigVal;
        c->hungPb        = (CVPixelBufferRef)CFRetain(dmaPb);
        xevenc_retire_vk_device(vkd);
        return false;
    }
    CVPixelBufferUnlockBaseAddress(dmaPb, kCVPixelBufferLock_ReadOnly);
    if (deviceLost) {
        xevenc_retire_vk_device(vkd);
        xevenc_close_codec_locked(c);
    }
    return ok;
}

/* ---- Direct Bitstream Packer -> CMSampleBuffer (Single-Copy, Never Emits Directly #3/#27) ---- */

static OSStatus xevenc_build_sample_buffer(XeVEncCtx *c,
                                           const uint8_t *rawData,
                                           size_t rawLen,
                                           bool forcedKey,
                                           bool droppable,
                                           CMTime pts,
                                           CMTime dur,
                                           size_t left,
                                           size_t *outCodedBytes,
                                           size_t *outSampleBytes,
                                           bool *outIsKey,
                                           CMSampleBufferRef *outSampleBuf) {
    if (!c || !rawData || rawLen == 0u || !c->outFmtDesc || !outSampleBuf)
        return kVTVideoEncoderMalfunctionErr;

    *outSampleBuf = NULL;
    const bool isAv1 = c->codecType == kCMVideoCodecType_AV1, isHevc = c->codecType == kCMVideoCodecType_HEVC;
    uint8_t meta[80];
    size_t metaLen = 0u;
    if (forcedKey && isHevc)
        metaLen = xevenc_hevc_hdr_sei(c->haveMdcv ? c->mdcv : NULL, c->haveClli ? c->clli : NULL, meta);
    else if (forcedKey && isAv1)
        metaLen = xevenc_av1_hdr_obus(c->haveMdcv ? c->mdcv : NULL, c->haveClli ? c->clli : NULL, meta);
    const size_t seqLen = (isAv1 && forcedKey) ? c->av1SeqHdrObuLen : 0u;
    const size_t prefixLen = seqLen + metaLen;
    const size_t padded = xevenc_rc_filler(&c->rc, 0, left);
    const size_t packed = prefixLen + rawLen + 64u;
    const size_t allocCap = packed > padded ? packed : padded;
    uint8_t *mem = (uint8_t *)malloc(allocCap);
    if (!mem) return kVTAllocationFailedErr;

    size_t sampleBytes = 0u;
    bool isKey = forcedKey;
    if (seqLen > 0u) memcpy(mem, c->av1SeqHdrObu, seqLen);
    if (metaLen > 0u) memcpy(mem + seqLen, meta, metaLen);

    if (c->codecType == kCMVideoCodecType_H264) {
        XeVEncH264PackResult pr;
        if (!xevenc_h264_annexb_to_avcc(rawData, rawLen, mem, allocCap, &pr)) {
            free(mem);
            return kVTVideoEncoderMalfunctionErr;
        }
        sampleBytes = pr.outLen;
        isKey = pr.isKeyframe;
    } else if (c->codecType == kCMVideoCodecType_HEVC) {
        XeVEncHEVCPackResult pr;
        if (!xevenc_hevc_annexb_to_hvcc(rawData, rawLen, mem + prefixLen, allocCap - prefixLen, &pr)) {
            free(mem);
            return kVTVideoEncoderMalfunctionErr;
        }
        sampleBytes = prefixLen + pr.outLen;
        isKey = pr.isKeyframe;
    } else if (c->codecType == kCMVideoCodecType_AV1) {
        XeVEncAV1PackResult pr;
        if (!xevenc_av1_filter_obus_and_build_av1c(rawData, rawLen, mem + prefixLen, allocCap - prefixLen, &pr)) {
            free(mem);
            return kVTVideoEncoderMalfunctionErr;
        }
        sampleBytes = prefixLen + pr.outLen;
        isKey = forcedKey || pr.isKeyframe;
    } else {
        free(mem);
        return kVTCouldNotFindVideoEncoderErr;
    }

    if (sampleBytes == 0u) {
        free(mem);
        return kVTVideoEncoderMalfunctionErr;
    }

    *outCodedBytes = sampleBytes;
    const size_t filler = xevenc_rc_filler(&c->rc, sampleBytes, left);
    sampleBytes += xevenc_write_filler(mem + sampleBytes, filler, isAv1, isHevc);
    *outSampleBytes = sampleBytes;

    /* Zero-extra-copy ownership transfer of mem into CMBlockBuffer (freed via kCFAllocatorMalloc) */
    CMBlockBufferRef blockBuf = NULL;
    OSStatus st = CMBlockBufferCreateWithMemoryBlock(
        kCFAllocatorDefault, mem, sampleBytes, kCFAllocatorMalloc, NULL, 0, sampleBytes, 0, &blockBuf);
    if (st != noErr || !blockBuf) {
        free(mem);
        return (st != noErr) ? st : kVTAllocationFailedErr;
    }

    CMSampleTimingInfo timing = {
        .duration              = dur,
        .presentationTimeStamp = pts,
        .decodeTimeStamp       = pts, /* IPPP zero-B-frame GOP: monotonic DTS == PTS */
    };
    CMSampleBufferRef sbuf = NULL;
    st = CMSampleBufferCreate(kCFAllocatorDefault, blockBuf, true, NULL, NULL,
                              c->outFmtDesc, 1, 1, &timing, 1, &sampleBytes, &sbuf);
    CFRelease(blockBuf);
    if (st != noErr || !sbuf)
        return (st != noErr) ? st : kVTAllocationFailedErr;

    CFArrayRef attArr = CMSampleBufferGetSampleAttachmentsArray(sbuf, true);
    if (attArr && CFArrayGetCount(attArr) > 0) {
        CFMutableDictionaryRef att = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attArr, 0);
        if (!isKey) {
            CFDictionarySetValue(att, kCMSampleAttachmentKey_NotSync, kCFBooleanTrue);
            CFDictionarySetValue(att, kCMSampleAttachmentKey_DependsOnOthers, kCFBooleanTrue);
        } else {
            CFDictionarySetValue(att, kCMSampleAttachmentKey_DependsOnOthers, kCFBooleanFalse);
        }
        if (droppable) CFDictionarySetValue(att, kCMSampleAttachmentKey_IsDependedOnByOthers, kCFBooleanFalse);
    }

    if (outIsKey)       *outIsKey       = isKey;
    *outSampleBuf = sbuf;
    return noErr;
}

/* ============================================================================
 * CMBaseClass & VTVideoEncoderClass SPI Callbacks
 * ============================================================================ */

static inline bool xevenc_on_encode_queue(XeVEncCtx *c) {
    if (!c || !c->encodeQueue) return false;
    if (dispatch_get_specific(&c->encodeQueueTag) == c) return true;
    return atomic_load_explicit(&c->encodeOwnerThread, memory_order_acquire) == (uintptr_t)pthread_self();
}

static inline bool xevenc_on_emit_queue(XeVEncCtx *c) {
    if (!c || !c->emitQueue) return false;
    if (dispatch_get_specific(&c->emitQueueTag) == c) return true;
    return atomic_load_explicit(&c->emitOwnerThread, memory_order_acquire) == (uintptr_t)pthread_self();
}

static void xevenc_destroy_ctx_storage(XeVEncCtx *c) {
    if (!c) return;
    c->encodeQueue = nil;
    c->emitQueue   = nil;
    xevenc_rate_window_clear(&c->rateWindow);
    if (c->outFmtDesc)        { CFRelease(c->outFmtDesc); c->outFmtDesc = NULL; }
    if (c->profileLevel)      { CFRelease(c->profileLevel); c->profileLevel = NULL; }
    if (c->h264EntropyMode)   { CFRelease(c->h264EntropyMode); c->h264EntropyMode = NULL; }
    if (c->colorPrimaries)    { CFRelease(c->colorPrimaries); c->colorPrimaries = NULL; }
    if (c->transferFunction)  { CFRelease(c->transferFunction); c->transferFunction = NULL; }
    if (c->ycbcrMatrix)       { CFRelease(c->ycbcrMatrix); c->ycbcrMatrix = NULL; }
    if (c->masteringDisplay)  { CFRelease(c->masteringDisplay); c->masteringDisplay = NULL; }
    if (c->contentLightLevel) { CFRelease(c->contentLightLevel); c->contentLightLevel = NULL; }
    pthread_cond_destroy(&c->emitDrained);
    pthread_cond_destroy(&c->frameEmitted);
    pthread_mutex_destroy(&c->propLock);
    free(c);
}

static void xevenc_finalize(CMBaseObjectRef obj) {
    void **slot = (void **)CMBaseObjectGetDerivedStorage(obj);
    if (!slot || !*slot) return;
    XeVEncCtx *c = (XeVEncCtx *)(*slot);
    *slot = NULL;

    pthread_mutex_lock(&c->propLock);
    atomic_store_explicit(&c->invalidated, YES, memory_order_release);
    pthread_cond_broadcast(&c->frameEmitted);
    pthread_cond_broadcast(&c->emitDrained);
    pthread_mutex_unlock(&c->propLock);

    const bool onEncode = xevenc_on_encode_queue(c);
    const bool onEmit   = xevenc_on_emit_queue(c);

    if (!onEncode && !onEmit) {
        if (c->encodeQueue) {
            dispatch_sync(c->encodeQueue, ^{
                atomic_store_explicit(&c->encodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                xevenc_close_codec_locked(c);
                atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
            });
        } else {
            xevenc_close_codec_locked(c);
        }
        if (c->emitQueue) {
            dispatch_sync(c->emitQueue, ^{});
        }
        xevenc_destroy_ctx_storage(c);
        return;
    }

    /* Re-entrant finalize from emitQueue or encodeQueue: never self-dispatch_sync (SIGILL). */
    dispatch_queue_t encQ  = c->encodeQueue;
    dispatch_queue_t emitQ = c->emitQueue;
    if (onEncode) {
        xevenc_close_codec_locked(c);
        if (emitQ) {
            dispatch_async(emitQ, ^{
                xevenc_destroy_ctx_storage(c);
            });
        } else {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                xevenc_destroy_ctx_storage(c);
            });
        }
    } else {
        /* onEmit: drain encodeQueue asynchronously, then drain emitQueue before freeing c. */
        if (encQ) {
            dispatch_async(encQ, ^{
                xevenc_close_codec_locked(c);
                if (emitQ) {
                    dispatch_async(emitQ, ^{
                        xevenc_destroy_ctx_storage(c);
                    });
                } else {
                    xevenc_destroy_ctx_storage(c);
                }
            });
        } else {
            xevenc_close_codec_locked(c);
            dispatch_async(emitQ, ^{
                xevenc_destroy_ctx_storage(c);
            });
        }
    }
}

static OSStatus xevenc_invalidate(CMBaseObjectRef obj) {
    XeVEncCtx *c = xevenc_ctx_base(obj);
    if (!c) return noErr;
    pthread_mutex_lock(&c->propLock);
    atomic_store_explicit(&c->invalidated, YES, memory_order_release);
    pthread_cond_broadcast(&c->frameEmitted);
    pthread_cond_broadcast(&c->emitDrained);
    pthread_mutex_unlock(&c->propLock);
    if (c->encodeQueue) {
        if (xevenc_on_encode_queue(c)) {
            xevenc_close_codec_locked(c);
        } else {
            /* Safe even when invoked from emitQueue: encodeQueue never blocks on emitQueue. */
            dispatch_sync(c->encodeQueue, ^{
                atomic_store_explicit(&c->encodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                xevenc_close_codec_locked(c);
                atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
            });
        }
    } else {
        xevenc_close_codec_locked(c);
    }
    /* P1-1: Drain emitQueue safely before returning so VTEncoderSessionEmitEncodedFrame never
     * fires after teardown (skip self-sync when called re-entrantly from emitQueue; atomic
     * invalidated gate + CFRetain(emitSession) still protect any remaining queued blocks). */
    if (c->emitQueue && !xevenc_on_emit_queue(c)) {
        dispatch_sync(c->emitQueue, ^{});
    }
    return noErr;
}

static CFStringRef xevenc_copy_formatting_desc(CMBaseObjectRef obj) {
    XeVEncCtx *c = xevenc_ctx_base(obj);
    if (!c) return CFSTR("<XeVEnc nil>");
    return CFStringCreateWithFormat(kCFAllocatorDefault, NULL,
                                    CFSTR("<XeVEnc %s %dx%d Intel-GT1-DirectVulkan>"),
                                    xevenc_codec_name(c->codecType), c->width, c->height);
}

static OSStatus xevenc_copy_property(CMBaseObjectRef obj, CFStringRef key,
                                     CFAllocatorRef alloc, void *valOut) {
    XeVEncCtx *c = xevenc_ctx_base(obj);
    if (!c || !key || !valOut) return kVTParameterErr;
    if (!alloc) alloc = kCFAllocatorDefault;

    if (CFEqual(key, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder)) {
        *(CFBooleanRef *)valOut = kCFBooleanTrue;
        return noErr;
    }
    if (CFEqual(key, kVTCompressionPropertyKey_NumberOfPendingFrames)) {
        pthread_mutex_lock(&c->propLock);
        int32_t pf = (c->pendingFrames > (uint32_t)INT32_MAX) ? INT32_MAX : (int32_t)c->pendingFrames;
        pthread_mutex_unlock(&c->propLock);
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt32Type, &pf);
        return noErr;
    }

    if (CFEqual(key, kVTCompressionPropertyKey_SupportsBaseFrameQP)) {
        *(CFBooleanRef *)valOut = kCFBooleanTrue;
        return noErr;
    }

    pthread_mutex_lock(&c->propLock);
    OSStatus st = kVTPropertyNotSupportedErr;
    if (CFEqual(key, kVTCompressionPropertyKey_RealTime)) {
        *(CFBooleanRef *)valOut = c->realTime ? kCFBooleanTrue : kCFBooleanFalse;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_AllowFrameReordering)) {
        *(CFBooleanRef *)valOut = c->allowFrameReordering ? kCFBooleanTrue : kCFBooleanFalse;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_AllowTemporalCompression)) {
        *(CFBooleanRef *)valOut = c->allowTemporalCompression ? kCFBooleanTrue : kCFBooleanFalse;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_AverageBitRate)) {
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt64Type, &c->averageBitRate);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_ConstantBitRate)) {
        const int64_t br = c->constantBitRate ? c->averageBitRate : 0;
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt64Type, &br);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_DataRateLimits)) {
        NSMutableArray *limits = [NSMutableArray arrayWithCapacity:4];
        for (int i = 0; i < 2 && c->dataRateLimits[i].bytes; ++i) {
            [limits addObject:@(c->dataRateLimits[i].bytes)];
            [limits addObject:@(c->dataRateLimits[i].seconds)];
        }
        *(CFArrayRef *)valOut = (__bridge_retained CFArrayRef)[limits copy];
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_Quality)) {
        float q = (c->quality >= 0.0) ? (float)c->quality : 0.65f;
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberFloat32Type, &q);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_ExpectedFrameRate)) {
        double fps = c->expectedFrameRate > 0.0 ? c->expectedFrameRate : 30.0;
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberFloat64Type, &fps);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_MaxKeyFrameInterval)) {
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt32Type, &c->maxKeyFrameInterval);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration)) {
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberFloat64Type, &c->maxKeyFrameIntervalDuration);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_MaxFrameDelayCount)) {
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt32Type, &c->maxFrameDelayCount);
        st = noErr;
    } else if (CFEqual(key, CFSTR("MinAllowedFrameQP"))) {
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt32Type, &c->minAllowedQp);
        st = noErr;
    } else if (CFEqual(key, CFSTR("MaxAllowedFrameQP"))) {
        *(CFNumberRef *)valOut = CFNumberCreate(alloc, kCFNumberSInt32Type, &c->maxAllowedQp);
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_ProfileLevel)) {
        *(CFStringRef *)valOut = c->profileLevel ? (CFStringRef)CFRetain(c->profileLevel) : NULL;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_H264EntropyMode) && c->codecType == kCMVideoCodecType_H264) {
        *(CFStringRef *)valOut = c->h264EntropyMode ? (CFStringRef)CFRetain(c->h264EntropyMode) : NULL;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_ColorPrimaries)) {
        *(CFStringRef *)valOut = c->colorPrimaries ? (CFStringRef)CFRetain(c->colorPrimaries) : NULL;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_TransferFunction)) {
        *(CFStringRef *)valOut = c->transferFunction ? (CFStringRef)CFRetain(c->transferFunction) : NULL;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_YCbCrMatrix)) {
        *(CFStringRef *)valOut = c->ycbcrMatrix ? (CFStringRef)CFRetain(c->ycbcrMatrix) : NULL;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_MasteringDisplayColorVolume)) {
        *(CFDataRef *)valOut = c->masteringDisplay ? (CFDataRef)CFRetain(c->masteringDisplay) : NULL;
        st = noErr;
    } else if (CFEqual(key, kVTCompressionPropertyKey_ContentLightLevelInfo)) {
        *(CFDataRef *)valOut = c->contentLightLevel ? (CFDataRef)CFRetain(c->contentLightLevel) : NULL;
        st = noErr;
    }
    pthread_mutex_unlock(&c->propLock);
    return st;
}

static bool xevenc_profile_name_supported(CMVideoCodecType codec, CFTypeRef name) {
    if (!name) return true;
    if (CFGetTypeID(name) != CFStringGetTypeID()) return false;
    if (codec == kCMVideoCodecType_HEVC)
        return CFEqual(name, kVTProfileLevel_HEVC_Main_AutoLevel) || CFEqual(name, kVTProfileLevel_HEVC_Main10_AutoLevel);
    if (codec == kCMVideoCodecType_AV1) /* no names in the SDK: anything that says Main, with 10 bit for Main10 */
        return CFStringFind((CFStringRef)name, CFSTR("Main"), 0).location != kCFNotFound;
    return xevenc_h264_profile_level((CFStringRef)name) >= 0;
}

static OSStatus xevenc_set_property(CMBaseObjectRef obj, CFStringRef key, CFTypeRef val) {
    XeVEncCtx *c = xevenc_ctx_base(obj);
    if (!c || !key) return kVTParameterErr;

    pthread_mutex_lock(&c->propLock);
    OSStatus st = noErr;
    if (CFEqual(key, kVTCompressionPropertyKey_RealTime)) {
        if (val && CFGetTypeID(val) == CFBooleanGetTypeID())
            c->realTime = CFBooleanGetValue((CFBooleanRef)val);
    } else if (CFEqual(key, kVTCompressionPropertyKey_AllowFrameReordering)) {
        if (val && CFGetTypeID(val) == CFBooleanGetTypeID())
            c->allowFrameReordering = CFBooleanGetValue((CFBooleanRef)val);
    } else if (CFEqual(key, kVTCompressionPropertyKey_AllowTemporalCompression)) {
        if (val && CFGetTypeID(val) == CFBooleanGetTypeID())
            c->allowTemporalCompression = CFBooleanGetValue((CFBooleanRef)val);
    } else if (CFEqual(key, kVTCompressionPropertyKey_AverageBitRate)) {
        int64_t v = 0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberSInt64Type, &v)) {
            c->averageBitRate = v > 0 ? v : 0;
            c->constantBitRate = NO;
            c->rcDirty = YES; /* Applied safely on encodeQueue (#4) */
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_ConstantBitRate)) {
        int64_t v = 0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberSInt64Type, &v)) {
            c->averageBitRate = v > 0 ? v : 0;
            c->constantBitRate = (v > 0);
            c->rcDirty = YES; /* Applied safely on encodeQueue (#4) */
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_DataRateLimits)) {
        XeVEncRateLimit limits[2] = {0};
        if (val && CFGetTypeID(val) != CFArrayGetTypeID()) {
            st = kVTParameterErr;
        } else {
            const CFIndex count = val ? CFArrayGetCount((CFArrayRef)val) : 0;
            if (count != 0 && count != 2 && count != 4)
                st = kVTParameterErr;
            for (CFIndex i = 0; st == noErr && i < count; i += 2) {
                CFTypeRef bytes = CFArrayGetValueAtIndex((CFArrayRef)val, i);
                CFTypeRef secs = CFArrayGetValueAtIndex((CFArrayRef)val, i + 1);
                double b, sec;
                if (CFGetTypeID(bytes) != CFNumberGetTypeID() || CFGetTypeID(secs) != CFNumberGetTypeID() ||
                    !CFNumberGetValue((CFNumberRef)bytes, kCFNumberFloat64Type, &b) ||
                    !CFNumberGetValue((CFNumberRef)secs, kCFNumberFloat64Type, &sec) ||
                    !xevenc_rate_limit_set(&limits[i / 2], b, sec))
                    st = kVTParameterErr;
            }
        }
        if (st == noErr) {
            memcpy(c->dataRateLimits, limits, sizeof limits);
            c->rcDirty = YES;
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_Quality)) {
        double q = 0.65;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberFloat64Type, &q)) {
            c->quality = xevenc_clamp_double(q, 0.0, 1.0);
            c->rcDirty = YES;
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_ExpectedFrameRate)) {
        double fps = 30.0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberFloat64Type, &fps)) {
            c->expectedFrameRate = (isfinite(fps) && fps >= 1.0 && fps <= 240.0) ? fps : 30.0;
            c->rcDirty = YES;
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_MaxKeyFrameInterval)) {
        int32_t kfi = 0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &kfi))
            c->maxKeyFrameInterval = kfi;
    } else if (CFEqual(key, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration)) {
        double sec = 0.0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberFloat64Type, &sec))
            c->maxKeyFrameIntervalDuration = isfinite(sec) ? sec : 0.0;
    } else if (CFEqual(key, kVTCompressionPropertyKey_MaxFrameDelayCount)) {
        int32_t d = 0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &d) && d >= kVTUnlimitedFrameDelayCount)
            c->maxFrameDelayCount = d;
        else st = kVTParameterErr;
    } else if (CFEqual(key, CFSTR("MinAllowedFrameQP"))) {
        int32_t qp = 0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &qp)) {
            c->minAllowedQp = qp;
            c->rcDirty = YES;
        }
    } else if (CFEqual(key, CFSTR("MaxAllowedFrameQP"))) {
        int32_t qp = 0;
        if (val && CFGetTypeID(val) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &qp)) {
            c->maxAllowedQp = qp;
            c->rcDirty = YES;
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_ProfileLevel)) {
        if (!xevenc_profile_name_supported(c->codecType, val)) {
            st = kVTParameterErr; /* as Apple's encoder: 4:2:2 and monochrome, for example, would come out as Main */
        } else {
            if (c->profileLevel) CFRelease(c->profileLevel);
            c->profileLevel = val ? (CFStringRef)CFRetain(val) : NULL;
            c->forceMain10 = val && CFStringFind(c->profileLevel, CFSTR("Main10"), 0).location != kCFNotFound;
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_H264EntropyMode) && c->codecType == kCMVideoCodecType_H264) {
        if (c->h264EntropyMode) { CFRelease(c->h264EntropyMode); c->h264EntropyMode = NULL; }
        if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
            c->h264EntropyMode = (CFStringRef)CFRetain(val);
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_ColorPrimaries)) {
        if (c->colorPrimaries) { CFRelease(c->colorPrimaries); c->colorPrimaries = NULL; }
        if (val && CFGetTypeID(val) == CFStringGetTypeID()) c->colorPrimaries = (CFStringRef)CFRetain(val);
    } else if (CFEqual(key, kVTCompressionPropertyKey_TransferFunction)) {
        if (c->transferFunction) { CFRelease(c->transferFunction); c->transferFunction = NULL; }
        if (val && CFGetTypeID(val) == CFStringGetTypeID()) c->transferFunction = (CFStringRef)CFRetain(val);
    } else if (CFEqual(key, kVTCompressionPropertyKey_YCbCrMatrix)) {
        if (c->ycbcrMatrix) { CFRelease(c->ycbcrMatrix); c->ycbcrMatrix = NULL; }
        if (val && CFGetTypeID(val) == CFStringGetTypeID()) c->ycbcrMatrix = (CFStringRef)CFRetain(val);
    } else if (CFEqual(key, kVTCompressionPropertyKey_MasteringDisplayColorVolume) ||
               CFEqual(key, kVTCompressionPropertyKey_ContentLightLevelInfo)) {
        const bool mastering = CFEqual(key, kVTCompressionPropertyKey_MasteringDisplayColorVolume);
        if (val && (CFGetTypeID(val) != CFDataGetTypeID() || !xevenc_hdr_size_valid(mastering, CFDataGetLength((CFDataRef)val)))) {
            st = kVTParameterErr;
        } else {
            CFDataRef *slot = mastering ? &c->masteringDisplay : &c->contentLightLevel;
            CFDataRef copy = val ? CFDataCreateCopy(NULL, (CFDataRef)val) : NULL;
            if (val && !copy) st = kVTAllocationFailedErr;
            else {
                if (*slot) CFRelease(*slot);
                *slot = copy;
            }
        }
    } else if (CFEqual(key, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder)) {
        st = kVTPropertyReadOnlyErr;
    } else {
        st = kVTPropertyNotSupportedErr;
    }
    pthread_mutex_unlock(&c->propLock);
    return st;
}

static OSStatus xevenc_start_session(VTVideoEncoderRef encoder,
                                     VTEncoderSessionRef session,
                                     CMVideoDimensions dimensions,
                                     CFTypeRef pixelBufferPoolOrOpts) {
    (void)pixelBufferPoolOrOpts;
    XeVEncCtx *c = xevenc_ctx(encoder);
    if (!c || !session) return kVTParameterErr;
    if (dimensions.width <= 0 || dimensions.height <= 0) return kVTParameterErr;
    if (!xevenc_size_allowed(dimensions.width, dimensions.height, c->codecType == kCMVideoCodecType_H264))
        return kVTVideoEncoderNotAvailableNowErr;
    if (atomic_load_explicit(&c->invalidated, memory_order_acquire))
        return kVTInvalidSessionErr;

    /* Serialize against any in-flight prepareToEncodeFrames on encodeQueue and close any prior size/session. */
    __block OSStatus startSt = noErr;
    void (^applyStart)(void) = ^{
        if (atomic_load_explicit(&c->invalidated, memory_order_acquire)) {
            startSt = kVTInvalidSessionErr;
            return;
        }
        if (c->vkd || c->startVkd) {
            xevenc_close_codec_locked(c);
        }
        /* Kept until the session closes: the first frame then finds the device open. */
        XeVkDevice *vkd = xevenc_get_vk_device();
        if (!vkd || !xevenc_session_size_supported(c, vkd, dimensions)) {
            xevenc_release_vk_device(vkd);
            startSt = kVTVideoEncoderNotAvailableNowErr;
            return;
        }
        c->startVkd = vkd;
        c->session  = session;
        c->width    = dimensions.width;
        c->height   = dimensions.height;
    };
    if (c->encodeQueue && !xevenc_on_encode_queue(c)) {
        dispatch_sync(c->encodeQueue, ^{
            atomic_store_explicit(&c->encodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
            applyStart();
            atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
        });
    } else {
        applyStart();
    }
    if (startSt != noErr) return startSt;

    @autoreleasepool {
        NSMutableArray<NSNumber *> *fmts = [NSMutableArray arrayWithObjects:
            @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
            nil];
        if (c->codecType != kCMVideoCodecType_H264) {
            [fmts addObject:@(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)];
            [fmts addObject:@(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)];
        }
        [fmts addObject:@(kCVPixelFormatType_32BGRA)];
        [fmts addObject:@(kCVPixelFormatType_420YpCbCr8Planar)];

        NSDictionary *pbAttrs = @{
            (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: fmts,
            (__bridge NSString *)kCVPixelBufferWidthKey: @(c->width),
            (__bridge NSString *)kCVPixelBufferHeightKey: @(c->height),
            /* no BytesPerRowAlignment: the GPU copy takes any stride, and asking for 64 makes VideoToolbox convert every
             * frame of the sizes macOS lays out on 32 (852, 854, ...) */
            (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
        };
        (void)VTEncoderSessionSetPixelBufferAttributes(session, (__bridge CFDictionaryRef)pbAttrs);
    }
    return noErr;
}

/* Delivery runs behind encoding. Suppress queued dependants until a key is accepted. */
static void xevenc_emit_frame(XeVEncCtx *c, VTEncoderSessionRef session, VTEncoderFrameRef frame,
                              OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sample,
                              bool key, bool droppable) {
    if (sample && !key && atomic_load(&c->lostReference))
        status = kVTVideoEncoderMalfunctionErr;
    OSStatus result = VTEncoderSessionEmitEncodedFrame(session, frame, status, flags, status == noErr ? sample : NULL);
    if (status == noErr && xevenc_lost_reference(key, sample != NULL, droppable))
        atomic_store(&c->lostReference, result != noErr);
}

static OSStatus xevenc_encode_frame(VTVideoEncoderRef encoder,
                                    VTEncoderFrameRef frameRef,
                                    CVImageBufferRef imageBuffer,
                                    CMTime presentationTimeStamp,
                                    CMTime duration,
                                    CFDictionaryRef frameProperties,
                                    VTEncodeInfoFlags *infoFlagsOut) {
    XeVEncCtx *c = xevenc_ctx(encoder);
    if (!c || !imageBuffer) return kVTParameterErr;

    BOOL forceKey = NO;
    int32_t frameQp = -1;
    bool droppable = false;
    if (frameProperties) {
        CFTypeRef fk = CFDictionaryGetValue(frameProperties, kVTEncodeFrameOptionKey_ForceKeyFrame);
        if (fk && CFGetTypeID(fk) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)fk))
            forceKey = YES;
        /* The low latency rate control of VideoToolbox (video calls) chooses quantiser and temporal layer of every frame. */
        CFTypeRef fq = CFDictionaryGetValue(frameProperties, kVTEncodeFrameOptionKey_BaseFrameQP);
        int32_t q = 0;
        if (fq && CFGetTypeID(fq) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)fq, kCFNumberSInt32Type, &q) && q >= 0)
            frameQp = q;
        droppable = CFDictionaryGetValue(frameProperties, CFSTR("RequestNonReferenceFrame")) == kCFBooleanTrue;
        /* We hand out no long term references, so a refresh from the last acknowledged one is a key frame. */
        if (CFDictionaryContainsKey(frameProperties, CFSTR("EncoderFirstMbInRecvSlices")) ||
            CFDictionaryGetValue(frameProperties, kVTEncodeFrameOptionKey_ForceLTRRefresh) == kCFBooleanTrue)
            forceKey = YES;
    }

    if (!c->encodeQueue || !c->emitQueue || xevenc_on_encode_queue(c))
        return kVTInvalidSessionErr;
    pthread_mutex_lock(&c->propLock);
    if (atomic_load_explicit(&c->invalidated, memory_order_acquire)) {
        pthread_mutex_unlock(&c->propLock);
        return kVTInvalidSessionErr;
    }
    const int32_t delay = c->maxFrameDelayCount;
    ++c->pendingFrames;
    pthread_mutex_unlock(&c->propLock);
    const VTEncodeInfoFlags emitFlags = kVTEncodeInfo_Asynchronous;
    if (infoFlagsOut) *infoFlagsOut = emitFlags;
    CFRetain(encoder);
    CFRetain(imageBuffer);
    dispatch_async(c->encodeQueue, ^{
        atomic_store_explicit(&c->encodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
        @autoreleasepool {
            OSStatus st = noErr;
            VTEncodeInfoFlags callbackFlags = emitFlags;
            CMSampleBufferRef sbuf = NULL;
            CVPixelBufferRef dmaPb = NULL;
            size_t codedBytes = 0u, sampleBytes = 0u;
            bool emittedKey = false, emittedDroppable = false;
            bool wantKey = forceKey;
            bool encOk = false;
            double kfiDur = 0.0;
            int32_t kfiCount = 0;
            bool capped = false; /* MaxAllowedFrameQP: "the encoder may drop frames to maintain bitrate and QP goals" */

            const BOOL isInvalidated = atomic_load_explicit(&c->invalidated, memory_order_acquire);
            if (isInvalidated) {
                st = kVTInvalidSessionErr;
                goto emit;
            }

            st = xevenc_ensure_codec_open_locked(c, imageBuffer, duration);
            if (st != noErr) goto emit;

            /* Snapshot runtime RC & GOP properties safely under propLock (#4, P2-1) */
            {
                pthread_mutex_lock(&c->propLock);
                const BOOL dirty = c->rcDirty;
                const int64_t br = c->averageBitRate;
                const XeVEncRateLimit limits[2] = { c->dataRateLimits[0], c->dataRateLimits[1] };
                const bool cbr = c->constantBitRate ? true : false;
                const double q = c->quality;
                double fps = (c->expectedFrameRate >= 1.0 && c->expectedFrameRate <= 240.0) ? c->expectedFrameRate : 30.0;
                const int minQp = c->minAllowedQp;
                const int maxQp = c->maxAllowedQp;
                capped = maxQp > 0;
                kfiCount = c->maxKeyFrameInterval;
                kfiDur = c->maxKeyFrameIntervalDuration;
                const BOOL allowTemp = c->allowTemporalCompression;
                c->rcDirty = NO;
                pthread_mutex_unlock(&c->propLock);

                double sinceLast = 0.0, sinceKey = NAN;
                bool newEpoch = false;
                if (CMTIME_IS_NUMERIC(presentationTimeStamp)) {
                    if (CMTIME_IS_NUMERIC(c->lastPts)) {
                        newEpoch = c->lastPts.epoch != presentationTimeStamp.epoch;
                        if (!newEpoch) sinceLast = CMTimeGetSeconds(CMTimeSubtract(presentationTimeStamp, c->lastPts));
                    }
                    if (c->haveLastKeyPts && CMTIME_IS_NUMERIC(c->lastKeyPts) && c->lastKeyPts.epoch == presentationTimeStamp.epoch)
                        sinceKey = CMTimeGetSeconds(CMTimeSubtract(presentationTimeStamp, c->lastKeyPts));
                    c->lastPts = presentationTimeStamp;
                }
                fps = xevenc_frame_clock_tick(&c->frameClock, sinceLast, fps);

                int effGop = kfiCount;
                if (effGop <= 0 && kfiDur > 0.0) effGop = (int)llround(kfiDur * fps);
                if (!allowTemp) effGop = 1;
                else if (effGop <= 0) effGop = (int)llround(fps * 2.0);
                if (effGop < 1) effGop = 1;
                c->gopSize = effGop;
                c->rc.gop = effGop;
                c->rc.offline = !c->realTime;
                wantKey |= xevenc_key_due(sinceLast, sinceKey, newEpoch, kfiDur, kfiCount, effGop, c->framesSinceKey);

                if (dirty || fabs(fps - c->activeFps) > 0.1 * c->activeFps) {
                    xevenc_update_rc_mode_locked(c, br, cbr, q, fps, minQp, maxQp, limits);
                }
                xevenc_rc_advance(&c->rc, sinceLast);
            }

            dmaPb = xevenc_prepare_dma_pixelbuffer(c, imageBuffer);
            if (!dmaPb) {
                st = kVTVideoEncoderMalfunctionErr;
                goto emit;
            }

            wantKey |= c->frameIndex == 0 || c->lastRefSlot < 0 || atomic_load(&c->lostReference);

            if (wantKey) {
                st = xevenc_resolve_hdr(c, imageBuffer);
                if (st != noErr) goto emit;
            }

            /* The stream has no reordering, so input PTS is also the emitted DTS. */
            const bool timedLimit = c->rateWindow.limits[0].bytes && CMTIME_IS_NUMERIC(presentationTimeStamp);
            size_t left = SIZE_MAX;
            const size_t allowance = timedLimit
                ? xevenc_rate_window_allowance(&c->rateWindow, presentationTimeStamp, c->activeFps, wantKey, &left) : SIZE_MAX;
            const bool ownQp = frameQp < 0;
            int qp = xevenc_frame_qp(&c->rc, frameQp, wantKey);
            const uint64_t acctSub = nvmtl_gpu_accounting_submit_stamp();
            const uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);

            uint64_t bsOff = 0u, bsLen = 0u;
            for (int attempt = 0; ; attempt++) {
                const XeVEncCodingState before = {
                    c->h264FrameNum, c->h264Poc, c->h264IdrPicId, c->hevcPoc, c->av1OrderHint, c->lastRefSlot };
                encOk = xevenc_encode_one_frame_vk(c, dmaPb, wantKey, droppable, qp, &bsOff, &bsLen);
                if (!encOk) break;
                if (!ownQp || bsLen <= allowance) break;
                const bool lastTry = qp >= c->rc.maxQp;
                /* Every frame goes out, even over the limit. Only a client that capped the quantiser has asked for drops. */
                if (lastTry && (wantKey || !capped || bsLen <= left)) break;
                /* The picture it refers to is untouched: the next encode simply replaces this one. */
                c->h264FrameNum = before.h264FrameNum;
                c->h264Poc      = before.h264Poc;
                c->h264IdrPicId = before.h264IdrPicId;
                c->hevcPoc      = before.hevcPoc;
                c->av1OrderHint = before.av1OrderHint;
                c->lastRefSlot  = before.lastRefSlot;
                if (lastTry) {
                    callbackFlags |= kVTEncodeInfo_FrameDropped;
                    break;
                }
                qp = attempt == 2 ? c->rc.maxQp
                    : xevenc_rate_retry_qp(qp, c->rc.maxQp, (size_t)bsLen, allowance, c->codecType == kCMVideoCodecType_AV1);
                c->rc.curQp = qp;
            }

            const uint64_t t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#ifdef XEVENC_TRACE
            fprintf(stderr, "frame %lld%s qp %d bytes %llu ms %.1f\n", (long long)c->frameIndex, wantKey ? " key" : "", qp, (unsigned long long)bsLen, (double)(t1 - t0) * 1e-6);
#endif
            if (acctSub && t1 > t0)
                nvmtl_gpu_accounting_complete((double)t0 * 1e-9, (double)t1 * 1e-9, t1, acctSub);

            if (!encOk) {
                os_log_error(OS_LOG_DEFAULT, "XeVEnc: direct Vulkan encode failed (frame=%lld)", (long long)c->frameIndex);
                st = kVTVideoEncoderMalfunctionErr;
                goto emit;
            }

            if (callbackFlags & kVTEncodeInfo_FrameDropped) goto emit;

            emittedDroppable = c->droppable;
            st = xevenc_build_sample_buffer(c, c->bitstreamMap + bsOff, (size_t)bsLen, wantKey, emittedDroppable,
                                            presentationTimeStamp, duration, left,
                                            &codedBytes, &sampleBytes, &emittedKey, &sbuf);
            if (st != noErr || !sbuf) {
                os_log_error(OS_LOG_DEFAULT, "XeVEnc: build_sample_buffer failed (%d)", (int)st);
                if (st == noErr) st = kVTVideoEncoderMalfunctionErr;
                goto emit;
            }

            xevenc_rc_after_frame(&c->rc, codedBytes, sampleBytes, emittedKey, qp, !c->hwBrcActive && ownQp);

            if (timedLimit)
                xevenc_rate_window_record(&c->rateWindow, presentationTimeStamp, sampleBytes);

            if (emittedKey) {
                c->framesSinceKey = 1;
                c->lastKeyPts = presentationTimeStamp;
                c->haveLastKeyPts = YES;
            } else {
                c->framesSinceKey++;
            }
            c->frameIndex++;

        emit:
            /* Keys may overwrite slot zero even on the first try. A sample build failure also loses any new reference. */
            if (st != noErr && xevenc_lost_reference(wantKey, encOk, emittedDroppable))
                c->lastRefSlot = -1;
            if (dmaPb) CFRelease(dmaPb);
            CFRelease(imageBuffer);
            /* VTEncoderSessionRef is an internal non-CF VideoToolbox struct (not a CFTypeRef);
             * lifetime is guarded by CFRetain(encoder) + atomic invalidated gate + emitQueue drain in invalidate(). */
            VTEncoderSessionRef emitSession = c->session;
            dispatch_queue_t emitQ = c->emitQueue;
            const BOOL alreadyInv = atomic_load_explicit(&c->invalidated, memory_order_acquire);
            /* Decrement pendingFrames and wake EncodeFrame BEFORE invoking client callback on
             * separate serial emitQueue — breaks AB-BA deadlock with VT compressionQueue! */
            pthread_mutex_lock(&c->propLock);
            if (c->pendingFrames > 0u) --c->pendingFrames;
            if (emitQ && !alreadyInv) ++c->pendingEmits;
            pthread_cond_broadcast(&c->frameEmitted);
            pthread_mutex_unlock(&c->propLock);
            if (alreadyInv) {
                atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
                if (sbuf) CFRelease(sbuf);
                CFRelease(encoder);
            } else if (emitQ) {
                atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
                dispatch_async(emitQ, ^{
                    @autoreleasepool {
                        /* P1-1: Gate emission on atomic !invalidated so VTEncoderSessionEmitEncodedFrame
                         * never fires after invalidate(). */
                        if (!atomic_load_explicit(&c->invalidated, memory_order_acquire) && emitSession) {
                            /* Track emitOwnerThread across VTEncoderSessionEmitEncodedFrame so even if
                             * the client callback calls VTCompressionSession* (which pushes VT's
                             * compressionQueue on top of emitQueue, shadowing dispatch_get_specific),
                             * xevenc_on_emit_queue() still detects queue ownership reliably! */
                            atomic_store_explicit(&c->emitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                            xevenc_emit_frame(c, emitSession, frameRef, st, callbackFlags, sbuf, emittedKey, emittedDroppable);
                            atomic_store_explicit(&c->emitOwnerThread, 0, memory_order_release);
                        }
                        pthread_mutex_lock(&c->propLock);
                        if (c->pendingEmits > 0u) --c->pendingEmits;
                        if (c->pendingEmits == 0u) pthread_cond_broadcast(&c->emitDrained);
                        pthread_mutex_unlock(&c->propLock);
                        /* Do NOT dereference `c` after CFRelease(encoder) — may finalize `encoder`.
                         * If finalize fires here directly on emitQ, dispatch_get_specific matches. */
                        if (sbuf) CFRelease(sbuf);
                        CFRelease(encoder);
                    }
                });
            } else {
                if (!atomic_load_explicit(&c->invalidated, memory_order_acquire) && emitSession) {
                    xevenc_emit_frame(c, emitSession, frameRef, st, callbackFlags, sbuf, emittedKey, emittedDroppable);
                }
                atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
                if (sbuf) CFRelease(sbuf);
                CFRelease(encoder);
            }
        }
    });
    if (delay >= 0) {
        pthread_mutex_lock(&c->propLock);
        while (!atomic_load_explicit(&c->invalidated, memory_order_acquire) && c->pendingFrames > (uint32_t)delay)
            pthread_cond_wait(&c->frameEmitted, &c->propLock);
        pthread_mutex_unlock(&c->propLock);
    }
    return noErr;
}

/* VideoToolbox calls this for VTCompressionSessionPrepareToEncodeFrames, or by itself just before the first frame. The work
 * runs on encodeQueue, so that a client that never prepared is not held up in EncodeFrame. What fails here is reported by
 * the first frame, which tries again. */
static OSStatus xevenc_prepare_to_encode_frames(VTVideoEncoderRef encoder) {
    XeVEncCtx *c = xevenc_ctx(encoder);
    if (!c || !c->encodeQueue || xevenc_on_encode_queue(c)) return noErr;
    if (atomic_load_explicit(&c->invalidated, memory_order_acquire)) return kVTInvalidSessionErr;
    CFRetain(encoder);
    dispatch_async(c->encodeQueue, ^{
        atomic_store_explicit(&c->encodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
        @autoreleasepool {
            const bool lost = c->vkd && __atomic_load_n(&c->vkd->deviceLost, __ATOMIC_ACQUIRE);
            if (!atomic_load_explicit(&c->invalidated, memory_order_acquire) && c->width > 0 && c->height > 0 &&
                xevenc_should_prepare(c->codecOpened, lost, c->gpuHung)) {
                if (lost) xevenc_close_codec_locked(c);
                pthread_mutex_lock(&c->propLock);
                const BOOL want10Bit = c->codecType != kCMVideoCodecType_H264 && c->forceMain10;
                pthread_mutex_unlock(&c->propLock);
                (void)xevenc_open_resources_locked(c, want10Bit);
            }
        }
        atomic_store_explicit(&c->encodeOwnerThread, 0, memory_order_release);
        CFRelease(encoder);
    });
    return noErr;
}

static OSStatus xevenc_complete_frames(VTVideoEncoderRef encoder, CMTime completeUntil) {
    (void)completeUntil;
    XeVEncCtx *c = xevenc_ctx(encoder);
    if (!c || !c->encodeQueue) return noErr;
    if (xevenc_on_encode_queue(c) || xevenc_on_emit_queue(c)) {
        return noErr;
    }
    dispatch_sync(c->encodeQueue, ^{
        /* P1-2: Drain all queued async encodes in strict order, then release cached IOSurface
         * userptr imports so completed/paused encoder sessions never retain wired UMA. */
        if (!c->gpuHung) {
            xevenc_vkdma_flush_cache(&c->vkDma);
        }
    });
    /* Drain all in-flight emit callbacks before CompleteFrames returns (bounded wait avoids
     * permanent deadlock if a client callback on emitQueue races with CompleteFrames on VT's
     * compressionQueue). */
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_sec += 5;
    pthread_mutex_lock(&c->propLock);
    while (!atomic_load_explicit(&c->invalidated, memory_order_acquire) && c->pendingEmits > 0u) {
        if (pthread_cond_timedwait(&c->emitDrained, &c->propLock, &deadline) == ETIMEDOUT) {
            break;
        }
    }
    pthread_mutex_unlock(&c->propLock);
    return noErr;
}

static OSStatus xevenc_copy_supported_properties(VTVideoEncoderRef encoder, CFDictionaryRef *outDict) {
    const XeVEncCtx *c = xevenc_ctx(encoder);
    if (!outDict) return kVTParameterErr;
    static CFDictionaryRef sProps[2]; /* [1]: H.264 */
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @autoreleasepool {
            NSDictionary *rwBool = @{
                (__bridge NSString *)kVTPropertyTypeKey: (__bridge NSString *)kVTPropertyType_Boolean,
                (__bridge NSString *)kVTPropertyReadWriteStatusKey: (__bridge NSString *)kVTPropertyReadWriteStatus_ReadWrite,
            };
            NSDictionary *roBool = @{
                (__bridge NSString *)kVTPropertyTypeKey: (__bridge NSString *)kVTPropertyType_Boolean,
                (__bridge NSString *)kVTPropertyReadWriteStatusKey: (__bridge NSString *)kVTPropertyReadWriteStatus_ReadOnly,
            };
            NSDictionary *rwNum = @{
                (__bridge NSString *)kVTPropertyTypeKey: (__bridge NSString *)kVTPropertyType_Number,
                (__bridge NSString *)kVTPropertyReadWriteStatusKey: (__bridge NSString *)kVTPropertyReadWriteStatus_ReadWrite,
            };
            NSDictionary *roNum = @{
                (__bridge NSString *)kVTPropertyTypeKey: (__bridge NSString *)kVTPropertyType_Number,
                (__bridge NSString *)kVTPropertyReadWriteStatusKey: (__bridge NSString *)kVTPropertyReadWriteStatus_ReadOnly,
            };
            NSDictionary *rwAny = @{
                (__bridge NSString *)kVTPropertyReadWriteStatusKey: (__bridge NSString *)kVTPropertyReadWriteStatus_ReadWrite,
            };
            NSDictionary *d = @{
                (__bridge NSString *)kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder: roBool,
                (__bridge NSString *)kVTCompressionPropertyKey_NumberOfPendingFrames: roNum,
                (__bridge NSString *)kVTCompressionPropertyKey_SupportsBaseFrameQP: roBool,
                (__bridge NSString *)kVTCompressionPropertyKey_RealTime: rwBool,
                (__bridge NSString *)kVTCompressionPropertyKey_AllowFrameReordering: rwBool,
                (__bridge NSString *)kVTCompressionPropertyKey_AllowTemporalCompression: rwBool,
                (__bridge NSString *)kVTCompressionPropertyKey_AverageBitRate: rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_ConstantBitRate: rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_DataRateLimits: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_Quality: rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_ExpectedFrameRate: rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_MaxKeyFrameInterval: rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_MaxFrameDelayCount: rwNum,
                @"MinAllowedFrameQP": rwNum,
                @"MaxAllowedFrameQP": rwNum,
                (__bridge NSString *)kVTCompressionPropertyKey_ProfileLevel: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_H264EntropyMode: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_ColorPrimaries: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_TransferFunction: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_YCbCrMatrix: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_MasteringDisplayColorVolume: rwAny,
                (__bridge NSString *)kVTCompressionPropertyKey_ContentLightLevelInfo: rwAny,
            };
            NSMutableDictionary *others = [d mutableCopy];
            [others removeObjectForKey:(__bridge NSString *)kVTCompressionPropertyKey_H264EntropyMode];
            sProps[0] = (CFDictionaryRef)CFBridgingRetain(others);
            sProps[1] = (CFDictionaryRef)CFBridgingRetain(d);
        }
    });
    *outDict = (CFDictionaryRef)CFRetain(sProps[c && c->codecType == kCMVideoCodecType_H264]);
    return noErr;
}

/* ---- VTable & Exact 4 Exported Factory Functions ---- */

static const XeEncCMBaseClass kXeEncBaseClass = {
    .version             = 1,
    .derivedStorageSize  = sizeof(void *),
    .equal               = NULL,
    .invalidate          = xevenc_invalidate,
    .finalize            = xevenc_finalize,
    .copyFormattingDesc  = xevenc_copy_formatting_desc,
    .copyProperty        = xevenc_copy_property,
    .setProperty         = xevenc_set_property,
    .notificationBarrier = NULL,
    .reserved            = { NULL, NULL, NULL },
};

static const XeVTVideoEncoderClass kXeEncDerivedClass = {
    .version                         = 2,
    .startSession                    = xevenc_start_session,
    .encodeFrame                     = xevenc_encode_frame,
    .completeFrames                  = xevenc_complete_frames,
    .copySupportedPropertyDictionary = xevenc_copy_supported_properties,
    .beginPass                       = NULL,
    .endPass                         = NULL,
    .prepareToEncodeFrames           = xevenc_prepare_to_encode_frames,
};

static const XeEncCMDerivedVTable kXeEncVTable = {
    .flags        = 0,
    .baseClass    = &kXeEncBaseClass,
    .derivedClass = &kXeEncDerivedClass,
};

static OSStatus xevenc_create_common(CMVideoCodecType codecType,
                                     CFAllocatorRef allocator,
                                     VTVideoEncoderRef *encoderOut) {
    if (!encoderOut) return kVTParameterErr;
    *encoderOut = NULL;
    if (getenv("XEGFX_NO_XEVENC")) return kVTVideoEncoderNotAvailableNowErr;
    if (codecType != kCMVideoCodecType_H264 &&
        codecType != kCMVideoCodecType_HEVC &&
        codecType != kCMVideoCodecType_AV1) {
        return kVTCouldNotFindVideoEncoderErr;
    }

    CFTypeRef obj = NULL;
    OSStatus st = CMDerivedObjectCreate(allocator ? allocator : kCFAllocatorDefault,
                                        &kXeEncVTable, VTVideoEncoderGetClassID(), &obj);
    if (st != noErr || !obj) return st != noErr ? st : kVTAllocationFailedErr;

    XeVEncCtx *c = (XeVEncCtx *)calloc(1, sizeof(XeVEncCtx));
    if (!c) {
        CFRelease(obj);
        return kVTAllocationFailedErr;
    }
    c->codecType                = codecType;
    c->allowTemporalCompression = YES;
    c->allowFrameReordering     = NO;
    c->quality                  = -1.0;
    c->expectedFrameRate        = 0.0; /* Unset: use the first frame duration for H.264 headers if available. */
    c->maxFrameDelayCount       = kVTUnlimitedFrameDelayCount;
    c->lastRefSlot              = -1;
    pthread_mutex_init(&c->propLock, NULL);
    pthread_cond_init(&c->frameEmitted, NULL);
    pthread_cond_init(&c->emitDrained, NULL);

    dispatch_queue_attr_t qattr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
    c->encodeQueue = dispatch_queue_create("org.watchthelight.xevenc.encode", qattr);
    dispatch_queue_set_specific(c->encodeQueue, &c->encodeQueueTag, c, NULL);
    c->emitQueue = dispatch_queue_create("org.watchthelight.xevenc.emit", qattr);
    dispatch_queue_set_specific(c->emitQueue, &c->emitQueueTag, c, NULL);

    void **slot = (void **)CMBaseObjectGetDerivedStorage(VTVideoEncoderGetCMBaseObject(obj));
    *slot = c;
    *encoderOut = obj;
    return noErr;
}

__attribute__((visibility("default")))
OSStatus XeVEncH264_CreateInstance(CMVideoCodecType codecType, CFAllocatorRef allocator, VTVideoEncoderRef *encoderOut) {
    return xevenc_create_common(codecType ? codecType : kCMVideoCodecType_H264, allocator, encoderOut);
}

__attribute__((visibility("default")))
OSStatus XeVEncHEVC_CreateInstance(CMVideoCodecType codecType, CFAllocatorRef allocator, VTVideoEncoderRef *encoderOut) {
    return xevenc_create_common(codecType ? codecType : kCMVideoCodecType_HEVC, allocator, encoderOut);
}

__attribute__((visibility("default")))
OSStatus XeVEncAV1_CreateInstance(CMVideoCodecType codecType, CFAllocatorRef allocator, VTVideoEncoderRef *encoderOut) {
    return xevenc_create_common(codecType ? codecType : kCMVideoCodecType_AV1, allocator, encoderOut);
}

__attribute__((visibility("default")))
int32_t XeVEnc_RegisterAll(int rating) {
    static dispatch_once_t once;
    static int32_t gStatus = 0;
    const int useRating = (rating > 0) ? rating : 2000;
    dispatch_once(&once, ^{
        @autoreleasepool {
            xevenc_enable_anv_video_encode();
            struct {
                CMVideoCodecType fourcc;
                NSString        *cid;
                NSString        *name;
                void            *fn;
                NSArray         *profiles;
            } encoders[3] = {
                { kCMVideoCodecType_H264, @"com.xegfx.videoencoder.h264", @"Intel Arc Xe-LPG H.264 (HW)", (void *)XeVEncH264_CreateInstance, nil },
                { kCMVideoCodecType_HEVC, @"com.xegfx.videoencoder.hevc", @"Intel Arc Xe-LPG HEVC (HW)",  (void *)XeVEncHEVC_CreateInstance, @[@1, @2] },
                { kCMVideoCodecType_AV1,  @"com.xegfx.videoencoder.av1",  @"Intel Arc Xe-LPG AV1 (HW)",   (void *)XeVEncAV1_CreateInstance,  @[@"0"] },
            };
            for (int i = 0; i < 3; i++) {
                NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:@{
                    @"CMClassImplementationID": encoders[i].cid,
                    @"CMClassImplementationName": encoders[i].name,
                    @"VTRating": @(useRating),
                    @"VTQualityRating": @90,
                    @"VTIsHardwareAccelerated": @YES,
                    @"VTAllowSandboxedEncode": @YES,
                }];
                if (encoders[i].profiles) {
                    info[@"VTSupportedProfileArray"] = encoders[i].profiles;
                }
                OSStatus st = VTRegisterVideoEncoderWithInfo(encoders[i].fourcc, (__bridge CFDictionaryRef)info, encoders[i].fn);
                if (st != noErr && gStatus == 0) gStatus = st;
            }
        }
    });
    return gStatus;
}

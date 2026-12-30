/*
 * libxevdec.dylib — Intel Xe-LPG / Xe-LPM+ (GT1 vcs0/vcs1) Hardware Video -> macOS VideoToolbox Decoder
 * Supports all 6 Intel Meteor Lake VDBox codec families (11 FourCCs):
 *   - H.264 ('avc1', 'avc3'): Vulkan Video + ZeroCopyDMA (8-bit NV12, up to 4096x4096)
 *   - HEVC ('hvc1', 'hev1') & compatible Dolby Vision ('dvh1', 'dvhe'): Vulkan Video + ZeroCopyDMA (8-bit/10-bit P010, up to 8192x8192)
 *   - VP9 ('vp09'): Vulkan Video + ZeroCopyDMA (Profile 0 8-bit & Profile 2 10-bit, up to 8192x8192) + 4-thread slice SW fallback
 *   - AV1 ('av01'): Vulkan Video + ZeroCopyDMA (Main 8-bit & 10-bit, up to 8192x8192)
 *   - MPEG-2 ('mp2v'): Direct vcs0 VDBox MFX + libavcodec SW fallback (up to 4096x4096)
 *   - JPEG / MJPEG ('jpeg', 'dmb1'): Direct vcs0 VDBox MFX + libavcodec SW fallback (up to 16384x16384)
 */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <IOKit/IOKitLib.h>
#import <VideoToolbox/VideoToolbox.h>
#include <os/log.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/loader.h>
#include <malloc/malloc.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include "xevdec_copy.h"
#include "../../plugin/nvmtl_gpu_accounting.h"
#include "../../plugin/nvmtl_gfx_opt.h"
#include "../../plugin/nvmtl_xpc_relay_logic.h"

#ifdef XEV_NATIVE
#include "native/xev_av.h"
#define XEVDEC_SW_BACKEND "Apple-SW"
#else
#define XEVDEC_SW_BACKEND "libavcodec-SW"
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/dict.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/mastering_display_metadata.h>
#include <libavutil/mem.h>
#include <libavutil/pixdesc.h>
#include <libavutil/refstruct.h>
#endif

#ifdef XEVDEC_UNIT_TEST
#define xevdec_ff_hold_vp9(c, slot) ((void)(slot))
static inline void xevdec_ff_prepare_nontemporal_packet(AVCodecContext *avctx) {
    (void)avctx;
}
static inline int xevdec_ff_flush_nontemporal_frame(AVCodecContext *avctx, AVFrame *outFrame) {
    (void)avctx; (void)outFrame;
    return AVERROR(EAGAIN);
}
#define nvmtl_gpu_accounting_open(a) ((void)(a))
#define nvmtl_gpu_accounting_open_with_enable(a, e) do { (void)(a); (void)(e); } while (0)
#define nvmtl_gpu_accounting_submit_stamp() ((uint64_t)0)
#define nvmtl_gpu_accounting_complete(s, e, h, sub) do { (void)(s); (void)(e); (void)(h); (void)(sub); } while (0)
#else
#define XEVDEC_VKDMA_ENABLE_RUNTIME
#include "xevdec_vkdma.h"

#define XEVDEC_MFX_ENABLE_RUNTIME
#include "xevdec_mfx_hw.h"

#ifndef XEV_NATIVE
extern void xevdec_ff_hold_vp9(AVCodecContext *, void **);
extern void xevdec_ff_prepare_nontemporal_packet(AVCodecContext *avctx);
extern int xevdec_ff_flush_nontemporal_frame(AVCodecContext *avctx, AVFrame *outFrame);
#endif
#endif

#ifdef XEVDEC_UNIT_TEST
#include "xevdec_vkdma.h"
#include "xevdec_mfx_hw.h"
typedef struct { int unused; } XeVkDmaContext;
typedef struct { int unused; } XeVkDmaJob;
typedef struct { int unused; } XeMfxHwContext;
static inline void xevdec_vkdma_init(XeVkDmaContext *c) { (void)c; }
static inline void xevdec_vkdma_teardown(XeVkDmaContext *c) { (void)c; }
static inline void xevdec_vkdma_flush_cache(XeVkDmaContext *c) { (void)c; }
static inline void xevdec_vkdma_destroy(XeVkDmaContext *c) { (void)c; }
static inline bool xevdec_vkdma_take_device_lost(XeVkDmaContext *c, bool *outWasHung) {
    (void)c;
    if (outWasHung) *outWasHung = false;
    return false;
}
static inline bool xevdec_vkdma_submit_frame(XeVkDmaContext *c, AVFrame *src, CVPixelBufferRef pb,
                                             enum AVPixelFormat swFmt, XeVkDmaJob *job) {
    (void)c; (void)src; (void)pb; (void)swFmt; (void)job;
    return false;
}
static inline bool xevdec_vkdma_wait_frame(XeVkDmaContext *c, const XeVkDmaJob *job, CVPixelBufferRef pb,
                                           uint64_t *t0, uint64_t *t1) {
    (void)c; (void)job; (void)pb; (void)t0; (void)t1;
    return false;
}
static inline bool xevdec_vkdma_copy_frame(XeVkDmaContext *c, AVFrame *src, CVPixelBufferRef pb,
                                           enum AVPixelFormat swFmt, uint64_t *t0, uint64_t *t1) {
    (void)c; (void)src; (void)pb; (void)swFmt; (void)t0; (void)t1;
    return false;
}
static inline bool xevdec_mfx_init(XeMfxHwContext *c) { (void)c; return false; }
static inline void xevdec_mfx_destroy(XeMfxHwContext *c) { (void)c; }
static inline void xevdec_mfx_reset_dpb(XeMfxHwContext *c) { (void)c; }
static inline bool xevdec_mfx_mpeg2_set_extradata(XeMfxHwContext *c, const uint8_t *d, size_t n) { (void)c; (void)d; (void)n; return false; }
static inline bool xevdec_mfx_mpeg2_held_dimensions(XeMfxHwContext *c, int *w, int *h) { (void)c; (void)w; (void)h; return false; }
static inline bool xevdec_mfx_mpeg2_peek_dimensions(XeMfxHwContext *c, const uint8_t *d, size_t n, int *w, int *h) { (void)c; (void)d; (void)n; (void)w; (void)h; return false; }
static inline bool xevdec_mfx_flush_mpeg2(XeMfxHwContext *c, uint8_t *y, size_t sy, uint8_t *uv, size_t suv, int *w, int *h, void **op, int64_t *pts) {
    (void)c; (void)y; (void)sy; (void)uv; (void)suv; (void)w; (void)h; (void)op; (void)pts; return false;
}
static inline bool xevdec_mfx_decode_jpeg(XeMfxHwContext *c, const uint8_t *d, size_t n, uint8_t *y, size_t sy, uint8_t *uv, size_t suv, int *w, int *h, bool *f) {
    (void)c; (void)d; (void)n; (void)y; (void)sy; (void)uv; (void)suv; (void)w; (void)h; (void)f; return false;
}
static inline bool xevdec_mfx_decode_mpeg2_ex(XeMfxHwContext *c, const uint8_t *d, size_t n, void *op, int64_t pts, uint8_t *y, size_t sy, uint8_t *uv, size_t suv, int *w, int *h, bool *em, void **oop, int64_t *opts) {
    (void)c; (void)d; (void)n; (void)op; (void)pts; (void)y; (void)sy; (void)uv; (void)suv; (void)w; (void)h; (void)em; (void)oop; (void)opts; return false;
}
#endif

/* ---- Private CoreMedia / VideoToolbox Plugin SPI (macOS 14..26) ---- */
typedef CFTypeRef CMBaseObjectRef;
typedef uint64_t CMBaseClassID;
typedef CFTypeRef VTVideoDecoderRef;
typedef CFTypeRef VTDecoderSessionRef;
typedef void *VTDecompressionFrameRef;

#ifdef XEVDEC_UNIT_TEST
static CMBaseObjectRef xevdec_test_get_base_obj(VTVideoDecoderRef decoder);
static void *xevdec_test_get_derived_storage(CMBaseObjectRef obj);
static OSStatus xevdec_test_set_pb_attrs(VTDecoderSessionRef session, CFDictionaryRef attributes);
static CVPixelBufferPoolRef xevdec_test_get_pb_pool(VTDecoderSessionRef session);
static OSStatus xevdec_test_emit_frame(VTDecoderSessionRef session, VTDecompressionFrameRef frameRef,
                                       OSStatus status, VTDecodeInfoFlags infoFlags,
                                       CVImageBufferRef imageBuffer);
static inline VTDecoderSessionRef xevdec_retain_session(VTDecoderSessionRef sess) {
    return sess;
}
static inline void xevdec_release_session(VTDecoderSessionRef sess) {
    (void)sess;
}
static inline VTVideoDecoderRef xevdec_retain_dec(VTVideoDecoderRef dec) {
    return dec;
}
static inline void xevdec_release_dec(VTVideoDecoderRef dec) {
    (void)dec;
}
#define VTVideoDecoderGetCMBaseObject           xevdec_test_get_base_obj
#define CMBaseObjectGetDerivedStorage           xevdec_test_get_derived_storage
#define VTDecoderSessionSetPixelBufferAttributes xevdec_test_set_pb_attrs
#define VTDecoderSessionGetPixelBufferPool      xevdec_test_get_pb_pool
#define VTDecoderSessionEmitDecodedFrame        xevdec_test_emit_frame
#else
static inline VTDecoderSessionRef xevdec_retain_session(VTDecoderSessionRef sess) {
    /* VTDecoderSessionRef is an internal non-CF VideoToolbox struct (not a CFTypeRef);
     * lifetime is guarded by CFRetain(dec) + atomic invalidated gate + emitQueue drain in invalidate(). */
    return sess;
}
static inline void xevdec_release_session(VTDecoderSessionRef sess) {
    (void)sess;
}
static inline VTVideoDecoderRef xevdec_retain_dec(VTVideoDecoderRef dec) {
    return dec ? (VTVideoDecoderRef)CFRetain(dec) : NULL;
}
static inline void xevdec_release_dec(VTVideoDecoderRef dec) {
    if (dec) CFRelease(dec);
}
extern CMBaseClassID VTVideoDecoderGetClassID(void);
extern CMBaseObjectRef VTVideoDecoderGetCMBaseObject(VTVideoDecoderRef decoder);
extern void *CMBaseObjectGetDerivedStorage(CMBaseObjectRef obj);
extern OSStatus CMDerivedObjectCreate(CFAllocatorRef allocator, const void *vtable,
                                      CMBaseClassID classID, CFTypeRef *objectOut);

extern OSStatus VTDecoderSessionSetPixelBufferAttributes(VTDecoderSessionRef session, CFDictionaryRef attributes);
extern CVPixelBufferPoolRef VTDecoderSessionGetPixelBufferPool(VTDecoderSessionRef session);
extern OSStatus VTDecoderSessionEmitDecodedFrame(VTDecoderSessionRef session, VTDecompressionFrameRef frameRef,
                                                 OSStatus status, VTDecodeInfoFlags infoFlags,
                                                 CVImageBufferRef imageBuffer);
extern OSStatus VTRegisterVideoDecoderWithInfo(CMVideoCodecType codecType, CFDictionaryRef info, void *factoryFn);
#endif

#pragma pack(push, 4)
typedef struct {
    uint32_t version;               /* = 1 */
    size_t   derivedStorageSize;    /* = sizeof(void *) */
    Boolean  (*equal)(CMBaseObjectRef obj1, CMBaseObjectRef obj2); /* +0x0C (FigBaseObjectEqual) */
    OSStatus (*invalidate)(CMBaseObjectRef obj);                   /* +0x14 (VTDecompressionSessionInvalidate) */
    void     (*finalize)(CMBaseObjectRef obj);                     /* +0x1C (FigBaseObjectFinalize) */
    CFStringRef (*copyFormattingDesc)(CMBaseObjectRef obj);        /* +0x24 (FigBaseObjectCopyDebugDescription) */
    OSStatus (*copyProperty)(CMBaseObjectRef obj, CFStringRef key, CFAllocatorRef alloc, void *valOut); /* +0x2C */
    OSStatus (*setProperty)(CMBaseObjectRef obj, CFStringRef key, CFTypeRef val);                       /* +0x34 */
    OSStatus (*notificationBarrier)(CMBaseObjectRef obj);                                               /* +0x3C */
    void    *reserved[3];
} XeCMBaseClass;
_Static_assert(offsetof(XeCMBaseClass, equal) == 0x0C, "CMBaseClass.equal ABI offset");
_Static_assert(offsetof(XeCMBaseClass, invalidate) == 0x14, "CMBaseClass.invalidate ABI offset");
_Static_assert(offsetof(XeCMBaseClass, finalize) == 0x1C, "CMBaseClass.finalize ABI offset");
_Static_assert(offsetof(XeCMBaseClass, copyFormattingDesc) == 0x24, "CMBaseClass.copyFormattingDesc ABI offset");
_Static_assert(offsetof(XeCMBaseClass, copyProperty) == 0x2C, "CMBaseClass.copyProperty ABI offset");
_Static_assert(offsetof(XeCMBaseClass, setProperty) == 0x34, "CMBaseClass.setProperty ABI offset");
_Static_assert(offsetof(XeCMBaseClass, notificationBarrier) == 0x3C, "CMBaseClass.notificationBarrier ABI offset");

typedef struct {
    uint32_t version;               /* = 3 */
    OSStatus (*startSession)(VTVideoDecoderRef dec, VTDecoderSessionRef session, CMVideoFormatDescriptionRef fmt);
    OSStatus (*decodeFrame)(VTVideoDecoderRef dec, VTDecompressionFrameRef frameRef, CMSampleBufferRef sbuf,
                            VTDecodeFrameFlags flags, VTDecodeInfoFlags *infoFlagsOut);
    OSStatus (*copySupportedPropertyDictionary)(VTVideoDecoderRef dec, CFDictionaryRef *outDict);
    void    *reserved0;
    void    *reserved1;
    Boolean  (*canAcceptFormatDescription)(VTVideoDecoderRef dec, CMFormatDescriptionRef newFmt);
    OSStatus (*finishDelayedFrames)(VTVideoDecoderRef dec);
    void    *tileStart;
    void    *tileDecode;
    void    *tileFinish;
} XeVTVideoDecoderClass;
#pragma pack(pop)

typedef struct {
    uint64_t                     flags;
    const XeCMBaseClass         *baseClass;
    const XeVTVideoDecoderClass *derivedClass;
} XeCMDerivedVTable;

/* ---- Global Shared Vulkan HW Device Context (Zero setenv(), Safe Device-Lost Recovery) ---- */
static pthread_mutex_t g_vk_mtx = PTHREAD_MUTEX_INITIALIZER;
static AVBufferRef *g_vk_dev = NULL;
static int g_vk_probed = 0;

static void xevdec_retire_vk_device(const AVBufferRef *lostRef) {
#ifdef XEVDEC_UNIT_TEST
    (void)lostRef;
#else
    pthread_mutex_lock(&g_vk_mtx);
    if (g_vk_dev && (!lostRef || g_vk_dev->data == lostRef->data)) {
        os_log_error(OS_LOG_DEFAULT, "XeVDec: retiring lost/hung Vulkan HW device so new sessions recreate it");
        av_buffer_unref(&g_vk_dev);
        g_vk_probed = 0;
    }
    pthread_mutex_unlock(&g_vk_mtx);
#endif
}

static AVBufferRef *xevdec_get_vk_device(void) {
#ifdef XEVDEC_UNIT_TEST
    (void)g_vk_mtx; (void)g_vk_dev; (void)g_vk_probed;
    return NULL;
#else
    AVBufferRef *ret = NULL;
    pthread_mutex_lock(&g_vk_mtx);
    if (!g_vk_dev) {
        g_vk_probed++;
        av_log_set_level(AV_LOG_QUIET);
        AVDictionary *vkOpts = NULL;
        av_dict_set(&vkOpts, "device_extensions", VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME, 0);
        int err = av_hwdevice_ctx_create(&g_vk_dev, AV_HWDEVICE_TYPE_VULKAN, NULL, vkOpts, 0);
        av_dict_free(&vkOpts);
        if (err < 0 || !g_vk_dev) {
            g_vk_dev = NULL;
            err = av_hwdevice_ctx_create(&g_vk_dev, AV_HWDEVICE_TYPE_VULKAN, NULL, NULL, 0);
        }
        if (err < 0 || !g_vk_dev) {
            g_vk_dev = NULL;
            if (g_vk_probed <= 4) {
                os_log_error(OS_LOG_DEFAULT, "XeVDec: av_hwdevice_ctx_create(VULKAN) attempt %d failed (%d) in %{public}s",
                             g_vk_probed, err, getprogname() ?: "?");
            }
        } else {
            os_log(OS_LOG_DEFAULT, "XeVDec: initialized Intel Arc GT1 Vulkan Video device in %{public}s (pid %d)",
                   getprogname() ?: "?", getpid());
        }
    }
    if (g_vk_dev) ret = av_buffer_ref(g_vk_dev);
    pthread_mutex_unlock(&g_vk_mtx);
    return ret;
#endif
}

/* ---- Per-Process Video Decode GPU Accounting (Activity Monitor % GPU via NMXAccel) ---- */
#ifdef XEVDEC_UNIT_TEST
static void xevdec_gpu_accounting_ensure_open(void) {}
#else
__attribute__((visibility("hidden")))
void nvlog(const char *fmt, ...) {
    if (!fmt) return;
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    os_log(OS_LOG_DEFAULT, "XeVDec: %{public}s", buf);
}

static void xevdec_gpu_accounting_ensure_open(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        typedef int (*xevdec_sbc_fn)(pid_t, const char *, int, ...);
        xevdec_sbc_fn sbc = (xevdec_sbc_fn)dlsym(RTLD_DEFAULT, "sandbox_check");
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

        /* P2-3: Under Seatbelt (e.g. com.apple.WebKit.GPU), skip IOKit NVAccelGPUAccounting
         * probe silently when iokit-get-properties is denied so zero Seatbelt reports fire. */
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
#endif

/* ---- Pending VTDecompressionFrameRef tracker (guarantees zero leaked frameRefs on flush/corrupt packets) ---- */
#define XE_MAX_PENDING 128

typedef struct {
    VTDecompressionFrameRef  ref;
    int64_t                  pts;
    BOOL                     hasPts;
    BOOL                     doNotOutput;
    BOOL                     isAsync;
} XeVDecPendingEntry;

typedef struct {
    CMVideoCodecType         codecType;
    enum AVCodecID           avCodecId;
    VTDecoderSessionRef      session;
    CMVideoFormatDescriptionRef fmtDesc;
    CFDictionaryRef          colorAtts;
    int32_t                  width, height;
    OSType                   pixFmt;
    BOOL                     fullRange;
    _Atomic int32_t          activeBitDepth;
    _Atomic BOOL             activeFullRange;
    BOOL                     realTime;
    int32_t                  threadCount;

    pthread_mutex_t          lock;
    pthread_mutex_t          poolLock;
    CVPixelBufferPoolRef     fallbackPool;
    int32_t                  fallbackPoolW;
    int32_t                  fallbackPoolH;
    OSType                   fallbackPoolFmt;
    dispatch_queue_t         decodeQueue;
    dispatch_queue_t         dmaQueue;
    dispatch_queue_t         dmaWaitQueue;
    dispatch_queue_t         emitQueue;
    dispatch_source_t        idleTimer;
    uint64_t                 idleFlushNs;
    _Atomic uint64_t         lastActivityNs;
    _Atomic BOOL             idleTimerArmed;
    uint8_t                  decodeQueueTag;
    uint8_t                  dmaQueueTag;
    uint8_t                  dmaWaitQueueTag;
    uint8_t                  emitQueueTag;
    _Atomic uintptr_t        decodeOwnerThread;
    _Atomic uintptr_t        dmaOwnerThread;
    _Atomic uintptr_t        dmaWaitOwnerThread;
    _Atomic uintptr_t        emitOwnerThread;
    dispatch_semaphore_t     emitSlots;
    dispatch_semaphore_t     dmaSlots;
    _Atomic uint64_t         flushGen;
    _Atomic BOOL             invalidated;
    _Atomic BOOL             sessionClosed;
    AVCodecContext          *avctx;
    AVFrame                 *hwFrame;
    CFDataRef                extradataRef;
    CFDataRef                doviAtomRef;
    uint64_t                 lastFeedNs;    /* when the last packet came in, and the longest recent gap between two */
    uint64_t                 feedGapNs;
    BOOL                     heldWatch;     /* a check for held pictures is on its way (xevdec_watch_held_locked) */
    BOOL                     usingVulkan;
    BOOL                     awaitingSync;
    uint8_t                  nalLengthSize;
    void                    *vp9Pictures[16];
    unsigned                 vp9Next;
    AVBufferRef             *vp9Pool;

    XeVDecPendingEntry       pending[XE_MAX_PENDING];
    int                      nPending;
    uint64_t                 decodedFrames;
    XeVkDmaContext           vkdma;
    XeMfxHwContext           mfx;
    BOOL                     mfxActive;
    BOOL                     mfxMpeg2Failed;
#ifdef XEV_NATIVE
    VTDecompressionSessionRef appleSw;   /* MPEG-2/JPEG that the MFX engine cannot decode */
#endif
    _Atomic uint64_t         fallbackFrames;
    _Atomic uint64_t         softwareFrames;
    _Atomic uint64_t         syncDrops;
    _Atomic uint64_t         errFlushes;
    _Atomic uint64_t         resets;
    uint64_t                 lastRecoveryLogNs;
    uint64_t                 lastErrLogNs;
    _Atomic bool             requireHardware;
    _Atomic(const char *)    lastBackend;
} XeVDecState;

static inline void xevdec_fourcc_str(CMVideoCodecType cc, char out[5]) {
    const unsigned char b[4] = {
        (unsigned char)((cc >> 24) & 0xFFu),
        (unsigned char)((cc >> 16) & 0xFFu),
        (unsigned char)((cc >> 8)  & 0xFFu),
        (unsigned char)(cc & 0xFFu),
    };
    for (int i = 0; i < 4; i++)
        out[i] = (b[i] >= 0x20u && b[i] <= 0x7Eu) ? (char)b[i] : '?';
    out[4] = '\0';
}

static inline void xevdec_log_frame_progress(const XeVDecState *s, uint64_t n,
                                             int w, int h, const char *backend) {
    if (n == 1 || (n % 1800) == 0) {
        char fcc[5];
        xevdec_fourcc_str(s->codecType, fcc);
        os_log(OS_LOG_DEFAULT,
               "XeVDec: %{public}s decoded frame #%llu (%dx%d, codec=%{public}s, backend=%{public}s, syncDrops=%llu, errFlushes=%llu, resets=%llu)",
               getprogname() ?: "?", (unsigned long long)n, w, h, fcc, backend ?: "?",
               (unsigned long long)atomic_load_explicit(&s->syncDrops, memory_order_relaxed),
               (unsigned long long)atomic_load_explicit(&s->errFlushes, memory_order_relaxed),
               (unsigned long long)atomic_load_explicit(&s->resets, memory_order_relaxed));
    }
}

static inline BOOL xevdec_on_emit_queue(XeVDecState *s);

/* P1-1: Unified strictly-ordered emission helper.
 * Routes EVERY VTDecoderSessionEmitDecodedFrame call through emitQueue (and optionally
 * dmaQueue -> dmaWaitQueue -> emitQueue when preserving FIFO order behind in-flight DMA
 * jobs), retaining emitSession & dec across queued blocks and gating on !invalidated. */
static void xevdec_emit_ordered(VTVideoDecoderRef dec, XeVDecState *s,
                                VTDecompressionFrameRef fref, OSStatus status,
                                VTDecodeInfoFlags infoFlags, CVPixelBufferRef pb,
                                BOOL throughDmaPipeline, BOOL waitSync) {
    if (!s || !fref) return;
    if (atomic_load_explicit(&s->sessionClosed, memory_order_acquire)) return;
    VTDecoderSessionRef sess = s->session;
    if (!sess) return;

    dispatch_queue_t emitQ = s->emitQueue;
    if (!emitQ) {
        VTDecoderSessionEmitDecodedFrame(sess, fref, status, infoFlags, pb);
        return;
    }
    if (xevdec_on_emit_queue(s)) {
        if (!atomic_load_explicit(&s->sessionClosed, memory_order_acquire)) {
            VTDecoderSessionEmitDecodedFrame(sess, fref, status, infoFlags, pb);
        }
        return;
    }
    if (waitSync) {
        VTDecoderSessionRef emitSession = xevdec_retain_session(sess);
        dispatch_sync(emitQ, ^{
            if (!atomic_load_explicit(&s->sessionClosed, memory_order_acquire) && emitSession) {
                atomic_store_explicit(&s->emitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                VTDecoderSessionEmitDecodedFrame(emitSession, fref, status, infoFlags, pb);
                atomic_store_explicit(&s->emitOwnerThread, 0, memory_order_release);
            }
        });
        xevdec_release_session(emitSession);
        return;
    }

    VTDecoderSessionRef emitSession = xevdec_retain_session(sess);
    VTVideoDecoderRef decRef = xevdec_retain_dec(dec);
    CVPixelBufferRef pbRef = pb ? (CVPixelBufferRef)CFRetain(pb) : NULL;
    dispatch_queue_t dmaQ = s->dmaQueue;
    dispatch_queue_t dmaWaitQ = s->dmaWaitQueue;

    void (^emitBlock)(void) = ^{
        if (!atomic_load_explicit(&s->sessionClosed, memory_order_acquire) && emitSession) {
            CVPixelBufferRef outPb = pbRef;
            OSStatus outSt = status;
            VTDecodeInfoFlags outFl = infoFlags;
            if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
                outPb = NULL;
                outSt = noErr;
                outFl = (infoFlags & kVTDecodeInfo_Asynchronous) | kVTDecodeInfo_FrameDropped;
            }
            atomic_store_explicit(&s->emitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
            VTDecoderSessionEmitDecodedFrame(emitSession, fref, outSt, outFl, outPb);
            atomic_store_explicit(&s->emitOwnerThread, 0, memory_order_release);
        }
        if (pbRef) CVPixelBufferRelease(pbRef);
        xevdec_release_session(emitSession);
        xevdec_release_dec(decRef);
    };

    if (throughDmaPipeline && dmaQ) {
        dispatch_async(dmaQ, ^{
            if (dmaWaitQ) {
                dispatch_async(dmaWaitQ, ^{
                    dispatch_async(emitQ, emitBlock);
                });
            } else {
                dispatch_async(emitQ, emitBlock);
            }
        });
    } else {
        dispatch_async(emitQ, emitBlock);
    }
}

static void xevdec_pending_add_ex(VTVideoDecoderRef dec, XeVDecState *s, VTDecompressionFrameRef ref, BOOL doNotOutput,
                                  BOOL hasPts, int64_t pts, BOOL isAsync) {
    if (!ref) return;
    for (int i = 0; i < s->nPending; i++) {
        if (s->pending[i].ref == ref) {
            s->pending[i].doNotOutput = doNotOutput;
            s->pending[i].hasPts = hasPts;
            s->pending[i].pts = pts;
            s->pending[i].isAsync = isAsync;
            return;
        }
    }
    if (s->nPending < XE_MAX_PENDING) {
        s->pending[s->nPending++] = (XeVDecPendingEntry){
            .ref = ref, .pts = pts, .hasPts = hasPts, .doNotOutput = doNotOutput, .isAsync = isAsync
        };
    } else {
        /* Evict oldest as dropped so VideoToolbox never stalls */
        VTDecompressionFrameRef old = s->pending[0].ref;
        BOOL oldAsync = s->pending[0].isAsync;
        memmove(&s->pending[0], &s->pending[1], (XE_MAX_PENDING - 1) * sizeof(XeVDecPendingEntry));
        s->pending[XE_MAX_PENDING - 1] = (XeVDecPendingEntry){
            .ref = ref, .pts = pts, .hasPts = hasPts, .doNotOutput = doNotOutput, .isAsync = isAsync
        };
        if (old)
            xevdec_emit_ordered(dec, s, old, noErr,
                                (oldAsync ? kVTDecodeInfo_Asynchronous : 0) | kVTDecodeInfo_FrameDropped,
                                NULL, oldAsync, !oldAsync);
    }
}

static void xevdec_pending_add(VTVideoDecoderRef dec, XeVDecState *s, VTDecompressionFrameRef ref, BOOL doNotOutput) {
    xevdec_pending_add_ex(dec, s, ref, doNotOutput, NO, 0, NO);
}

static BOOL xevdec_pending_take(XeVDecState *s, VTDecompressionFrameRef ref, BOOL *outDoNotOutput) {
    if (!ref) return NO;
    for (int i = 0; i < s->nPending; i++) {
        if (s->pending[i].ref == ref) {
            if (outDoNotOutput) *outDoNotOutput = s->pending[i].doNotOutput;
            memmove(&s->pending[i], &s->pending[i + 1], (size_t)(s->nPending - i - 1) * sizeof(XeVDecPendingEntry));
            s->nPending--;
            return YES;
        }
    }
    return NO;
}

static VTDecompressionFrameRef xevdec_pending_take_by_pts(XeVDecState *s, int64_t pts, BOOL *outDoNotOutput) {
    for (int i = 0; i < s->nPending; i++) {
        if (s->pending[i].hasPts && s->pending[i].pts == pts) {
            VTDecompressionFrameRef r = s->pending[i].ref;
            if (outDoNotOutput) *outDoNotOutput = s->pending[i].doNotOutput;
            memmove(&s->pending[i], &s->pending[i + 1], (size_t)(s->nPending - i - 1) * sizeof(XeVDecPendingEntry));
            s->nPending--;
            return r;
        }
    }
    return NULL;
}

static VTDecompressionFrameRef xevdec_pending_pop_oldest(XeVDecState *s, BOOL *outDoNotOutput) {
    if (s->nPending <= 0) return NULL;
    VTDecompressionFrameRef r = s->pending[0].ref;
    if (outDoNotOutput) *outDoNotOutput = s->pending[0].doNotOutput;
    memmove(&s->pending[0], &s->pending[1], (size_t)(s->nPending - 1) * sizeof(XeVDecPendingEntry));
    s->nPending--;
    return r;
}

static void xevdec_pending_drop_all(VTVideoDecoderRef dec, XeVDecState *s) {
    if (atomic_load_explicit(&s->sessionClosed, memory_order_acquire)) {
        s->nPending = 0;
        return;
    }
    while (s->nPending > 0) {
        BOOL wasAsync = s->pending[0].isAsync;
        VTDecompressionFrameRef r = xevdec_pending_pop_oldest(s, NULL);
        if (r)
            xevdec_emit_ordered(dec, s, r, noErr,
                                (wasAsync ? kVTDecodeInfo_Asynchronous : 0) | kVTDecodeInfo_FrameDropped,
                                NULL, NO, !wasAsync);
    }
}

static inline BOOL xevdec_codec_uses_vulkan(enum AVCodecID avId) {
    return (avId == AV_CODEC_ID_H264 ||
            avId == AV_CODEC_ID_HEVC ||
            avId == AV_CODEC_ID_VP9  ||
            avId == AV_CODEC_ID_AV1);
}

static inline BOOL xevdec_codec_uses_mfx(enum AVCodecID avId) {
    return (avId == AV_CODEC_ID_MPEG2VIDEO ||
            avId == AV_CODEC_ID_MJPEG);
}

static inline BOOL xevdec_is_dovi_codec(CMVideoCodecType codecType) {
    return (codecType == kCMVideoCodecType_DolbyVisionHEVC || codecType == 'dvhe');
}
static inline BOOL xevdec_is_h264_codec(CMVideoCodecType codecType) {
    return (codecType == kCMVideoCodecType_H264 || codecType == 'avc3' ||
            codecType == NVMTL_XPC_RELAY_FOURCC_H264);
}
static inline BOOL xevdec_is_vp9_codec(CMVideoCodecType codecType) {
    return (codecType == kCMVideoCodecType_VP9 || codecType == 'qvp9' ||
            codecType == NVMTL_XPC_RELAY_FOURCC_VP9);
}

static inline int32_t xevdec_max_dim_for_codec(const XeVDecState *s) {
    switch (s->avCodecId) {
        case AV_CODEC_ID_H264:       return 4096;
        case AV_CODEC_ID_HEVC:       return 8192;
        case AV_CODEC_ID_VP9:        return 8192;
        case AV_CODEC_ID_AV1:        return 8192;
        case AV_CODEC_ID_MPEG2VIDEO: return s->mfxActive ? (int32_t)XEVDEC_MFX_MPEG2_MAX_DIM : 4096;
        case AV_CODEC_ID_MJPEG:      return 16384;
        default:                     return 4096;
    }
}

static enum AVPixelFormat xevdec_get_format(AVCodecContext *ctx, const enum AVPixelFormat *pix_fmts) {
    XeVDecState *s = (XeVDecState *)ctx->opaque;
    if (ctx->hw_device_ctx) {
        for (const enum AVPixelFormat *p = pix_fmts; *p != AV_PIX_FMT_NONE; p++) {
            if (*p == AV_PIX_FMT_VULKAN) {
                if (s) s->usingVulkan = YES;
                return AV_PIX_FMT_VULKAN;
            }
        }
    }
    if (s) {
        s->usingVulkan = NO;
        if (atomic_load(&s->requireHardware)) return AV_PIX_FMT_NONE;
    }
    /* Never pick another hwaccel (such as AV_PIX_FMT_VIDEOTOOLBOX) on SW fallback to avoid recursive VT calls. */
    for (const enum AVPixelFormat *p = pix_fmts; *p != AV_PIX_FMT_NONE; p++) {
        const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(*p);
        if (desc && !(desc->flags & AV_PIX_FMT_FLAG_HWACCEL))
            return *p;
    }
    return pix_fmts[0];
}

static CFDataRef xevdec_copy_atom(CMFormatDescriptionRef fmt, CFStringRef atomKey) {
    if (!fmt || !atomKey) return NULL;
    CFDictionaryRef atoms = CMFormatDescriptionGetExtension(fmt, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    if (!atoms || CFGetTypeID(atoms) != CFDictionaryGetTypeID()) return NULL;
    CFTypeRef d = CFDictionaryGetValue(atoms, atomKey);
    if (d && CFGetTypeID(d) == CFDataGetTypeID()) return (CFDataRef)CFRetain(d);
    return NULL;
}

static CFDataRef xevdec_copy_dovi_atom(CMFormatDescriptionRef fmt) {
    CFDataRef d = xevdec_copy_atom(fmt, CFSTR("dvcC"));
    if (!d) d = xevdec_copy_atom(fmt, CFSTR("dvvC"));
    return d;
}

/*
 * Inspect Dolby Vision 'dvcC' / 'dvvC' (DOVIDecoderConfigurationRecord) atom:
 *   bytes 0..1: dv_version_major, dv_version_minor
 *   bytes 2..3: dv_profile (7b), dv_level (6b), rpu/el/bl flags (3b)
 *   byte  4:    dv_bl_signal_compatibility_id (4b), compression (2b), reserved (2b)
 * Accept HDR10/SDR/HLG-compatible profiles (Profile 8/9 or bl_signal_compatibility_id != 0)
 * on HEVC Vulkan Video, and reject Profile 5 (proprietary IPTPQc2) with -12910 so Apple's
 * native Dolby Vision pipeline renders accurate colors.
 */
static BOOL xevdec_dovi_format_supported(CMFormatDescriptionRef fmt) {
    CFDataRef dovi = xevdec_copy_dovi_atom(fmt);
    if (!dovi) return NO;
    CFIndex len = CFDataGetLength(dovi);
    BOOL ok = NO;
    if (len >= 4) {
        const uint8_t *b = CFDataGetBytePtr(dovi);
        const uint32_t w = ((uint32_t)b[2] << 8) | (uint32_t)b[3];
        const unsigned dvProfile = (w >> 9) & 0x7fu;
        const unsigned blCompat  = (len >= 5) ? (((unsigned)b[4] >> 4) & 0x0fu) : 0u;
        if (dvProfile == 5u) {
            ok = NO;
        } else if (dvProfile == 8u || dvProfile == 9u || blCompat != 0u) {
            ok = YES;
        }
    }
    CFRelease(dovi);
    return ok;
}

// qpprime_y_zero_transform_bypass_flag of a High 4:4:4 Predictive SPS NAL (no emulation prevention this early).
static BOOL xevdec_h264_sps_lossless(const uint8_t *nal, size_t n) {
    size_t pos = 32;                                   // NAL header, profile, constraints, level
    uint32_t v[4] = {0};                               // sps id, chroma_format_idc, bit depths
#define XEV_BIT() (pos < n * 8 ? (nal[pos >> 3] >> (7 - (pos & 7))) & 1u : 0u)
    for (int i = 0; i < 4; i++) {
        int z = 0;
        while (z < 31 && !XEV_BIT()) { z++; pos++; }
        pos++;
        uint32_t x = 0;
        for (int b = 0; b < z; b++, pos++) x = x << 1 | XEV_BIT();
        v[i] = (1u << z) - 1u + x;
        if (i == 1 && v[1] == 3u) pos++;               // separate_colour_plane_flag
    }
    return pos < n * 8 && XEV_BIT();
#undef XEV_BIT
}

static void xevdec_fmt_probe_layout(CMVideoCodecType codecType, enum AVCodecID avId,
                                    CMFormatDescriptionRef fmt,
                                    int32_t *outBitDepth, BOOL *outChroma420, BOOL *outFullRange) {
    int32_t bitDepth = 8;
    BOOL chroma420 = YES;
    BOOL fullRange = (avId == AV_CODEC_ID_MJPEG);
    BOOL hasExplicitFullRange = NO;

    if (fmt) {
        CFBooleanRef fr = CMFormatDescriptionGetExtension(fmt, kCMFormatDescriptionExtension_FullRangeVideo);
        if (fr && CFGetTypeID(fr) == CFBooleanGetTypeID()) {
            fullRange = CFBooleanGetValue(fr);
            hasExplicitFullRange = YES;
        }

        int32_t extBitDepth = 0;
        CFNumberRef bpc = CMFormatDescriptionGetExtension(fmt, kCMFormatDescriptionExtension_BitsPerComponent);
        if (bpc && CFGetTypeID(bpc) == CFNumberGetTypeID()) {
            int32_t v = 0;
            if (CFNumberGetValue(bpc, kCFNumberSInt32Type, &v) && v >= 8 && v <= 16)
                extBitDepth = v;
        }

        if (avId == AV_CODEC_ID_HEVC || codecType == kCMVideoCodecType_HEVC ||
            codecType == 'hev1' || codecType == kCMVideoCodecType_DolbyVisionHEVC || codecType == 'dvhe') {
            CFDataRef hvcc = xevdec_copy_atom(fmt, CFSTR("hvcC"));
            if (hvcc) {
                CFIndex len = CFDataGetLength(hvcc);
                if (len >= 18) {
                    const uint8_t *b = CFDataGetBytePtr(hvcc);
                    uint8_t chromaFormat = b[16] & 0x03u;
                    int32_t bdLuma = 8 + (int32_t)(b[17] & 0x07u);
                    int32_t bdChroma = (len >= 19) ? (8 + (int32_t)(b[18] & 0x07u)) : bdLuma;
                    chroma420 = (chromaFormat == 1u);
                    bitDepth = (bdLuma > bdChroma) ? bdLuma : bdChroma;
                }
                CFRelease(hvcc);
            }
        } else if (avId == AV_CODEC_ID_VP9 || xevdec_is_vp9_codec(codecType)) {
            CFDataRef vpcc = xevdec_copy_atom(fmt, CFSTR("vpcC"));
            if (vpcc) {
                CFIndex len = CFDataGetLength(vpcc);
                const uint8_t *b = (len > 0) ? CFDataGetBytePtr(vpcc) : NULL;
                if (b && len >= 8 && memcmp(b + 4, "vpcC", 4) == 0) {
                    b += 8;
                    len -= 8;
                }
                if (b && len >= 7 && b[0] == 1u) {
                    int32_t bd = (int32_t)((b[6] >> 4) & 0x0fu);
                    uint8_t chroma = (b[6] >> 1) & 0x07u;
                    BOOL atomFullRange = (b[6] & 0x01u) != 0u;
                    if (bd >= 8 && bd <= 16)
                        bitDepth = bd;
                    chroma420 = (chroma <= 1u);
                    if (!hasExplicitFullRange)
                        fullRange = atomFullRange;
                }
                CFRelease(vpcc);
            }
        } else if (avId == AV_CODEC_ID_AV1 || codecType == kCMVideoCodecType_AV1 || codecType == 'qav1') {
            CFDataRef av1c = xevdec_copy_atom(fmt, CFSTR("av1C"));
            if (av1c) {
                CFIndex len = CFDataGetLength(av1c);
                if (len >= 3) {
                    const uint8_t *b = CFDataGetBytePtr(av1c);
                    if (b[0] == 0x81u) {
                        uint8_t seqProfile   = (b[1] >> 5) & 0x07u;
                        uint8_t highBitdepth = (b[2] >> 6) & 0x01u;
                        uint8_t twelveBit    = (b[2] >> 5) & 0x01u;
                        uint8_t monochrome   = (b[2] >> 4) & 0x01u;
                        uint8_t subX         = (b[2] >> 3) & 0x01u;
                        uint8_t subY         = (b[2] >> 2) & 0x01u;
                        if (seqProfile == 2u && highBitdepth)
                            bitDepth = twelveBit ? 12 : 10;
                        else
                            bitDepth = highBitdepth ? 10 : 8;
                        chroma420 = (!monochrome && subX == 1u && subY == 1u);
                    }
                }
                CFRelease(av1c);
            }
        } else if (avId == AV_CODEC_ID_H264 || xevdec_is_h264_codec(codecType)) {
            CFDataRef avcc = xevdec_copy_atom(fmt, CFSTR("avcC"));
            if (avcc) {
                CFIndex len = CFDataGetLength(avcc);
                if (len >= 4) {
                    const uint8_t *b = CFDataGetBytePtr(avcc);
                    if (b[0] == 1u) {
                        uint8_t profileIdc = b[1];
                        /* The GPU has no transform bypass (lossless): report it as unsupported like 4:4:4. */
                        const BOOL lossless = profileIdc == 244u && len >= 9 && (b[5] & 0x1fu) &&
                            xevdec_h264_sps_lossless(b + 8, MIN(((size_t)b[6] << 8) | b[7], (size_t)len - 8u));
                        if (profileIdc == 110u) {
                            bitDepth = 10;
                        } else if (profileIdc == 122u || profileIdc == 144u || profileIdc == 244u) {
                            chroma420 = NO;
                        } else if (profileIdc == 88u && !(b[2] & 0xC0u)) {
                            chroma420 = NO;   // Extended without Baseline/Main compatibility: SP/SI slices, no hardware
                        }
                        if (profileIdc != 66u && profileIdc != 77u && profileIdc != 88u && len >= 7) {
                            size_t off = 6u;
                            uint8_t numSps = b[5] & 0x1fu;
                            BOOL walkOk = YES;
                            for (uint8_t i = 0; i < numSps; i++) {
                                if (off + 2u > (size_t)len) { walkOk = NO; break; }
                                size_t spsLen = ((size_t)b[off] << 8) | (size_t)b[off + 1u];
                                off += 2u;
                                if (spsLen > (size_t)len - off) { walkOk = NO; break; }
                                off += spsLen;
                            }
                            if (walkOk && off < (size_t)len) {
                                uint8_t numPps = b[off++];
                                for (uint8_t i = 0; i < numPps; i++) {
                                    if (off + 2u > (size_t)len) { walkOk = NO; break; }
                                    size_t ppsLen = ((size_t)b[off] << 8) | (size_t)b[off + 1u];
                                    off += 2u;
                                    if (ppsLen > (size_t)len - off) { walkOk = NO; break; }
                                    off += ppsLen;
                                }
                            } else {
                                walkOk = NO;
                            }
                            if (walkOk && off + 4u <= (size_t)len) {
                                uint8_t cf = b[off] & 0x03u;
                                int32_t bdL = 8 + (int32_t)(b[off + 1u] & 0x07u);
                                int32_t bdC = 8 + (int32_t)(b[off + 2u] & 0x07u);
                                chroma420 = (cf == 1u) && !lossless;
                                int32_t extBd = (bdL > bdC) ? bdL : bdC;
                                if (extBd > bitDepth || profileIdc != 110u)
                                    bitDepth = extBd;
                            }
                        }
                    }
                }
                CFRelease(avcc);
            }
        }

        if (extBitDepth > bitDepth)
            bitDepth = extBitDepth;
    }

    if (outBitDepth) *outBitDepth = bitDepth;
    if (outChroma420) *outChroma420 = chroma420;
    if (outFullRange) *outFullRange = fullRange;
}

static BOOL xevdec_pixelbuffer_matches(CVPixelBufferRef pb, int w, int h, BOOL is10Bit,
                                       size_t minRowY, size_t minRowUV) {
    if (!pb || w <= 0 || h <= 0 || minRowY == 0u || minRowUV == 0u)
        return NO;
    const OSType pf = CVPixelBufferGetPixelFormatType(pb);
    if (is10Bit) {
        if (pf != kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange &&
            pf != kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)
            return NO;
    } else {
        if (pf != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
            pf != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
            return NO;
    }
    if (!CVPixelBufferIsPlanar(pb) || CVPixelBufferGetPlaneCount(pb) < 2u)
        return NO;
    const size_t uvW = (size_t)((w + 1) / 2);
    const size_t uvH = (size_t)((h + 1) / 2);
    if (CVPixelBufferGetWidthOfPlane(pb, 0) != (size_t)w ||
        CVPixelBufferGetHeightOfPlane(pb, 0) != (size_t)h ||
        CVPixelBufferGetWidthOfPlane(pb, 1) != uvW ||
        CVPixelBufferGetHeightOfPlane(pb, 1) != uvH ||
        CVPixelBufferGetBytesPerRowOfPlane(pb, 0) < minRowY ||
        CVPixelBufferGetBytesPerRowOfPlane(pb, 1) < minRowUV)
        return NO;
    return YES;
}

static OSStatus xevdec_configure_pool_locked(XeVDecState *s, int32_t w, int32_t h, OSType pixFmt) {
    if (!s->session || w <= 0 || h <= 0) return -12903;
    if (s->width == w && s->height == h && s->pixFmt == pixFmt) return noErr;
    OSStatus st;
    @autoreleasepool {
        NSDictionary *attrs = @{
            (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(pixFmt),
            (__bridge NSString *)kCVPixelBufferWidthKey: @(w),
            (__bridge NSString *)kCVPixelBufferHeightKey: @(h),
            (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
            (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey: @YES,
        };
        st = VTDecoderSessionSetPixelBufferAttributes(s->session, (__bridge CFDictionaryRef)attrs);
    }
    if (st == noErr) {
        s->width = w;
        s->height = h;
        s->pixFmt = pixFmt;
    }
    return st;
}

static OSStatus xevdec_configure_pool(XeVDecState *s, int32_t w, int32_t h, OSType pixFmt) {
    pthread_mutex_lock(&s->poolLock);
    BOOL changed = (s->width != w || s->height != h || s->pixFmt != pixFmt);
    OSStatus st = xevdec_configure_pool_locked(s, w, h, pixFmt);
    pthread_mutex_unlock(&s->poolLock);
    if (changed && st == noErr)
        xevdec_vkdma_flush_cache(&s->vkdma);
    return st;
}

static void xevdec_release_fallback_pool_locked(XeVDecState *s) {
    if (!s) return;
    if (s->fallbackPool) {
        CVPixelBufferPoolFlush(s->fallbackPool, kCVPixelBufferPoolFlushExcessBuffers);
        CVPixelBufferPoolRelease(s->fallbackPool);
        s->fallbackPool = NULL;
    }
    s->fallbackPoolW = 0;
    s->fallbackPoolH = 0;
    s->fallbackPoolFmt = 0;
}

static void xevdec_flush_fallback_pool(XeVDecState *s) {
    if (!s) return;
    pthread_mutex_lock(&s->poolLock);
    if (s->fallbackPool)
        CVPixelBufferPoolFlush(s->fallbackPool, kCVPixelBufferPoolFlushExcessBuffers);
    if (s->session && !atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        CVPixelBufferPoolRef sessPool = VTDecoderSessionGetPixelBufferPool(s->session);
        if (sessPool)
            CVPixelBufferPoolFlush(sessPool, kCVPixelBufferPoolFlushExcessBuffers);
    }
    pthread_mutex_unlock(&s->poolLock);
}

static CVPixelBufferRef xevdec_borrow_fallback_pool_buffer(XeVDecState *s, int32_t w, int32_t h, OSType wantFmt) {
    if (!s || w <= 0 || h <= 0) return NULL;
    CVPixelBufferPoolRef fbPool = NULL;
    BOOL changed = NO;

    pthread_mutex_lock(&s->poolLock);
    if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        pthread_mutex_unlock(&s->poolLock);
        return NULL;
    }
    if (!s->fallbackPool || s->fallbackPoolW != w || s->fallbackPoolH != h || s->fallbackPoolFmt != wantFmt) {
        xevdec_release_fallback_pool_locked(s);
        changed = YES;
        @autoreleasepool {
            NSDictionary *poolAttrs = @{
                (__bridge NSString *)kCVPixelBufferPoolMinimumBufferCountKey: @4,
            };
            NSDictionary *pbAttrs = @{
                (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(wantFmt),
                (__bridge NSString *)kCVPixelBufferWidthKey: @(w),
                (__bridge NSString *)kCVPixelBufferHeightKey: @(h),
                (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
                (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey: @YES,
            };
            CVPixelBufferPoolRef created = NULL;
            if (CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                        (__bridge CFDictionaryRef)poolAttrs,
                                        (__bridge CFDictionaryRef)pbAttrs,
                                        &created) == kCVReturnSuccess && created) {
                s->fallbackPool = created;
                s->fallbackPoolW = w;
                s->fallbackPoolH = h;
                s->fallbackPoolFmt = wantFmt;
            }
        }
    }
    if (s->fallbackPool) {
        fbPool = s->fallbackPool;
        CVPixelBufferPoolRetain(fbPool);
    }
    pthread_mutex_unlock(&s->poolLock);

    if (changed)
        xevdec_vkdma_flush_cache(&s->vkdma);

    CVPixelBufferRef pb = NULL;
    if (fbPool) {
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, fbPool, &pb);
        CVPixelBufferPoolRelease(fbPool);
    }
    if (!pb) {
        @autoreleasepool {
            NSDictionary *fbAttrs = @{
                (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
                (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey: @YES,
            };
            CVPixelBufferCreate(kCFAllocatorDefault, (size_t)w, (size_t)h, wantFmt,
                                (__bridge CFDictionaryRef)fbAttrs, &pb);
        }
    }
    return pb;
}

static CVPixelBufferRef xevdec_borrow_pool_buffer(XeVDecState *s, int32_t w, int32_t h, OSType wantFmt) {
    if (!s || w <= 0 || h <= 0) return NULL;
    BOOL reconfigured = NO;
    pthread_mutex_lock(&s->poolLock);
    if (!s->session) {
        pthread_mutex_unlock(&s->poolLock);
        return NULL;
    }
    if (w != s->width || h != s->height || wantFmt != s->pixFmt) {
        if (xevdec_configure_pool_locked(s, w, h, wantFmt) != noErr) {
            pthread_mutex_unlock(&s->poolLock);
            return NULL;
        }
        reconfigured = YES;
    }
    CVPixelBufferPoolRef pool = VTDecoderSessionGetPixelBufferPool(s->session);
    if (pool)
        CVPixelBufferPoolRetain(pool);
    pthread_mutex_unlock(&s->poolLock);

    if (reconfigured)
        xevdec_vkdma_flush_cache(&s->vkdma);

    CVPixelBufferRef pb = NULL;
    if (pool) {
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb);
        CVPixelBufferPoolRelease(pool);
    }

    /* P0-2: Fall back to a cached private IOSurface CVPixelBufferPool keyed on (w, h, wantFmt)
     * whenever the client-pinned VT pool yields NULL, a non-planar format (e.g. 32BGRA for WebGL /
     * QuickLook / AVAssetImageGenerator), a mismatched bit-depth (e.g. 8-bit 420v on a 10-bit
     * P010 stream), or mismatched plane dimensions (in-band VP9/AV1 spatial downscale).
     * VideoToolbox's built-in VTPixelTransfer converts our wantFmt IOSurface cleanly instead of -12909. */
    BOOL needFallback = (!pb || !CVPixelBufferIsPlanar(pb) || CVPixelBufferGetPlaneCount(pb) < 2u);
    if (!needFallback) {
        const BOOL want10Bit = (wantFmt == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
                                wantFmt == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange);
        const OSType pf = CVPixelBufferGetPixelFormatType(pb);
        const BOOL fmtOk = want10Bit
            ? (pf == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
               pf == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)
            : (pf == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
               pf == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
        const size_t uvW = (size_t)((w + 1) / 2);
        const size_t uvH = (size_t)((h + 1) / 2);
        const BOOL dimsMatch =
            CVPixelBufferGetWidthOfPlane(pb, 0) == (size_t)w &&
            CVPixelBufferGetHeightOfPlane(pb, 0) == (size_t)h &&
            CVPixelBufferGetWidthOfPlane(pb, 1) == uvW &&
            CVPixelBufferGetHeightOfPlane(pb, 1) == uvH;
        if (!fmtOk || !dimsMatch)
            needFallback = YES;
    }
    if (needFallback) {
        if (pb) {
            CVPixelBufferRelease(pb);
            pb = NULL;
        }
        pb = xevdec_borrow_fallback_pool_buffer(s, w, h, wantFmt);
    }
    return pb;
}

static void xevdec_rebuild_color_atts(XeVDecState *s) {
    if (s->colorAtts) { CFRelease(s->colorAtts); s->colorAtts = NULL; }
    if (!s->fmtDesc) return;
    CFStringRef keys[11] = {
        kCMFormatDescriptionExtension_ColorPrimaries,
        kCMFormatDescriptionExtension_TransferFunction,
        kCMFormatDescriptionExtension_YCbCrMatrix,
        kCMFormatDescriptionExtension_GammaLevel,
        kCMFormatDescriptionExtension_ChromaLocationTopField,
        kCMFormatDescriptionExtension_ChromaLocationBottomField,
        kCMFormatDescriptionExtension_MasteringDisplayColorVolume,
        kCMFormatDescriptionExtension_ContentLightLevelInfo,
        kCMFormatDescriptionExtension_AmbientViewingEnvironment,
        kCMFormatDescriptionExtension_PixelAspectRatio,
        kCMFormatDescriptionExtension_CleanAperture
    };
    CFStringRef cvKeys[11] = {
        kCVImageBufferColorPrimariesKey,
        kCVImageBufferTransferFunctionKey,
        kCVImageBufferYCbCrMatrixKey,
        kCVImageBufferGammaLevelKey,
        kCVImageBufferChromaLocationTopFieldKey,
        kCVImageBufferChromaLocationBottomFieldKey,
        kCVImageBufferMasteringDisplayColorVolumeKey,
        kCVImageBufferContentLightLevelInfoKey,
        kCVImageBufferAmbientViewingEnvironmentKey,
        kCVImageBufferPixelAspectRatioKey,
        kCVImageBufferCleanApertureKey
    };
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(kCFAllocatorDefault, 11,
                                                         &kCFTypeDictionaryKeyCallBacks,
                                                         &kCFTypeDictionaryValueCallBacks);
    if (!d) return;
    for (int i = 0; i < 11; i++) {
        CFTypeRef val = CMFormatDescriptionGetExtension(s->fmtDesc, keys[i]);
        if (val) CFDictionarySetValue(d, cvKeys[i], val);
    }
    if (CFDictionaryGetCount(d) > 0) s->colorAtts = d;
    else CFRelease(d);
}

static void xevdec_release_pictures(XeVDecState *s) {
    for (unsigned i = 0; i < sizeof(s->vp9Pictures)/sizeof(s->vp9Pictures[0]); ++i)
        av_refstruct_unref(&s->vp9Pictures[i]);
    av_buffer_unref(&s->vp9Pool);
}

static void xevdec_close_codec(XeVDecState *s) {
    xevdec_release_pictures(s);
    xevdec_vkdma_flush_cache(&s->vkdma);
    pthread_mutex_lock(&s->poolLock);
    xevdec_release_fallback_pool_locked(s);
    pthread_mutex_unlock(&s->poolLock);
    if (s->avctx) avcodec_free_context(&s->avctx);
#ifdef XEV_NATIVE
    if (s->appleSw) {
        VTDecompressionSessionInvalidate(s->appleSw);
        CFRelease(s->appleSw);
        s->appleSw = NULL;
    }
#endif
    if (s->hwFrame) av_frame_free(&s->hwFrame);
    if (s->extradataRef) { CFRelease(s->extradataRef); s->extradataRef = NULL; }
    if (s->doviAtomRef) { CFRelease(s->doviAtomRef); s->doviAtomRef = NULL; }
    s->usingVulkan = NO;
}

static CFDataRef xevdec_copy_codec_extradata(CMVideoCodecType codecType, CMFormatDescriptionRef fmt) {
    CFStringRef atomKey = NULL;
    if (xevdec_is_h264_codec(codecType)) atomKey = CFSTR("avcC");
    else if (codecType == kCMVideoCodecType_HEVC || codecType == 'hev1' ||
             codecType == kCMVideoCodecType_DolbyVisionHEVC || codecType == 'dvhe') atomKey = CFSTR("hvcC");
    else if (xevdec_is_vp9_codec(codecType)) atomKey = CFSTR("vpcC");
    else if (codecType == kCMVideoCodecType_AV1 || codecType == 'qav1') atomKey = CFSTR("av1C");
    else if (codecType == kCMVideoCodecType_MPEG2Video) atomKey = CFSTR("esds");
    return xevdec_copy_atom(fmt, atomKey);
}

/* Locate raw MPEG-2 sequence header (00 00 01 B3) inside raw extradata or an MP4 'esds' atom. */
static const uint8_t *xevdec_mpeg2_find_seq_hdr(const uint8_t *buf, size_t len, size_t *outLen) {
    if (!buf || len < 4u) return NULL;
    for (size_t i = 0; i + 4u <= len; i++) {
        if (buf[i] == 0x00u && buf[i + 1u] == 0x00u && buf[i + 2u] == 0x01u && buf[i + 3u] == 0xB3u) {
            if (outLen) *outLen = len - i;
            return buf + i;
        }
    }
    return NULL;
}

static BOOL xevdec_fmt_ext_equal(CMFormatDescriptionRef a, CMFormatDescriptionRef b, CFStringRef key) {
    CFTypeRef va = CMFormatDescriptionGetExtension(a, key);
    CFTypeRef vb = CMFormatDescriptionGetExtension(b, key);
    if (!va && !vb) return YES;
    if (!va || !vb) return NO;
    return CFEqual(va, vb) ? YES : NO;
}

static BOOL xevdec_format_requires_reopen(XeVDecState *s, CMFormatDescriptionRef curFmt) {
    if (!curFmt || !s->fmtDesc) return YES;
    if (CMFormatDescriptionGetMediaSubType(curFmt) != s->codecType) return YES;
    CMVideoDimensions oldDim = CMVideoFormatDescriptionGetDimensions(s->fmtDesc);
    CMVideoDimensions newDim = CMVideoFormatDescriptionGetDimensions(curFmt);
    /* VP9 and AV1 pictures may refer to pictures of another size: Chromium makes a new format description for every coded
     * size, and a new decoder would lose the references until the next key frame. */
    if (s->avCodecId != AV_CODEC_ID_VP9 && s->avCodecId != AV_CODEC_ID_AV1 &&
        (oldDim.width != newDim.width || oldDim.height != newDim.height)) return YES;
    int32_t oldBitDepth = 8, newBitDepth = 8;
    BOOL oldChroma420 = YES, newChroma420 = YES;
    BOOL oldFullRange = NO, newFullRange = NO;
    xevdec_fmt_probe_layout(s->codecType, s->avCodecId, s->fmtDesc,
                            &oldBitDepth, &oldChroma420, &oldFullRange);
    xevdec_fmt_probe_layout(s->codecType, s->avCodecId, curFmt,
                            &newBitDepth, &newChroma420, &newFullRange);
    if ((oldBitDepth > 8) != (newBitDepth > 8) || oldBitDepth != newBitDepth ||
        oldChroma420 != newChroma420 || oldFullRange != newFullRange)
        return YES;
    if (xevdec_is_dovi_codec(s->codecType)) {
        CFDataRef newDovi = xevdec_copy_dovi_atom(curFmt);
        BOOL sameDovi = NO;
        if (!newDovi && !s->doviAtomRef) sameDovi = YES;
        else if (newDovi && s->doviAtomRef && CFEqual(newDovi, s->doviAtomRef)) sameDovi = YES;
        if (newDovi) CFRelease(newDovi);
        if (!sameDovi) return YES;
    }
    CFDataRef newExtra = xevdec_copy_codec_extradata(s->codecType, curFmt);
    BOOL sameExtra = NO;
    if (!newExtra && !s->extradataRef) sameExtra = YES;
    else if (newExtra && s->extradataRef && CFEqual(newExtra, s->extradataRef)) sameExtra = YES;
    if (newExtra) CFRelease(newExtra);
    return !sameExtra;
}

static void xevdec_setup_avctx(XeVDecState *s, AVCodecContext *ctx, int width, int height, AVBufferRef *vkDev) {
    ctx->width = width;
    ctx->height = height;
    ctx->flags |= AV_CODEC_FLAG_COPY_OPAQUE | AV_CODEC_FLAG_UNALIGNED;
    if (xevdec_codec_uses_vulkan(s->avCodecId) ||
        s->avCodecId == AV_CODEC_ID_MPEG2VIDEO || s->avCodecId == AV_CODEC_ID_MJPEG) {
        /* Zero-delay 4-thread slice decode: gives Vulkan Video 4-deep async exec_pool
         * (vulkan_decode.c: async_depth = max(2*nb_q, thread_count) = 4) and accelerates SW fallback. */
        ctx->thread_type = FF_THREAD_SLICE;
        ctx->thread_count = 4;
    } else {
        ctx->thread_count = 1;
    }
    ctx->opaque = s;
    ctx->get_format = xevdec_get_format;
    if (vkDev) {
        ctx->hw_device_ctx = vkDev; /* takes ownership */
    }
}

static OSStatus xevdec_open_avcodec(XeVDecState *s) {
    const AVCodec *codec = s->avctx->codec;
    CMVideoDimensions dim = { s->avctx->width, s->avctx->height };
    const BOOL wantVk = xevdec_codec_uses_vulkan(s->avCodecId);
    const int savedErrRec = s->avctx->err_recognition;
    if (s->avCodecId == AV_CODEC_ID_H264 && s->avctx->extradata != NULL)
        s->avctx->err_recognition |= AV_EF_EXPLODE;
    const int openErr = avcodec_open2(s->avctx, codec, NULL);
    if (s->avctx)
        s->avctx->err_recognition = savedErrRec;
    if (openErr < 0) {
        /* Retry without extradata only for non-H.264/HEVC codecs (e.g. non-AnnexB 'av1C');
         * dropping 'avcC'/'hvcC' breaks length-prefixed MP4 NAL framing in FFmpeg. */
        BOOL retried = NO;
        if (s->avctx->extradata != NULL &&
            s->avCodecId != AV_CODEC_ID_H264 && s->avCodecId != AV_CODEC_ID_HEVC) {
            avcodec_free_context(&s->avctx);
            s->avctx = avcodec_alloc_context3(codec);
            if (s->avctx) {
                xevdec_setup_avctx(s, s->avctx, dim.width, dim.height,
                                   wantVk ? xevdec_get_vk_device() : NULL);
                retried = (avcodec_open2(s->avctx, codec, NULL) == 0);
            }
        }
        if (!retried) {
            xevdec_close_codec(s);
            return -12911;
        }
    }

    return noErr;
}

static OSStatus xevdec_open_codec(XeVDecState *s, CMVideoFormatDescriptionRef fmt) {
    xevdec_close_codec(s);

    if (xevdec_is_dovi_codec(s->codecType) && !xevdec_dovi_format_supported(fmt))
        return -12910; /* kVTVideoDecoderUnsupportedDataFormatErr -> Apple native DV handles Profile 5 */

    const AVCodec *codec = avcodec_find_decoder(s->avCodecId);
    if (!codec) return -12906;

    CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fmt);
    const int32_t maxDim = xevdec_max_dim_for_codec(s);
    if (dim.width < 16 || dim.height < 16 || dim.width > maxDim || dim.height > maxDim)
        return -12910; /* kVTVideoDecoderUnsupportedDataFormatErr -> VT falls back cleanly */

    int32_t probedBitDepth = 8;
    BOOL probedChroma420 = YES;
    BOOL probedFullRange = NO;
    xevdec_fmt_probe_layout(s->codecType, s->avCodecId, fmt,
                            &probedBitDepth, &probedChroma420, &probedFullRange);
    if (probedBitDepth > 10 || (probedBitDepth > 8 && !probedChroma420) ||
        (s->avCodecId == AV_CODEC_ID_H264 && (probedBitDepth > 8 || !probedChroma420)))
        return -12910;
#ifdef XEV_NATIVE
    /* No software decoder behind the GPU here: refuse now, so VideoToolbox can choose its own. */
    if (!probedChroma420)
        return -12910;
#endif

    s->avctx = avcodec_alloc_context3(codec);
    s->hwFrame = av_frame_alloc();
    if (!s->avctx || !s->hwFrame) {
        xevdec_close_codec(s);
        return -12904;
    }

    const BOOL wantVk = xevdec_codec_uses_vulkan(s->avCodecId);
    xevdec_setup_avctx(s, s->avctx, dim.width, dim.height,
                       wantVk ? xevdec_get_vk_device() : NULL);

    if (xevdec_is_dovi_codec(s->codecType))
        s->doviAtomRef = xevdec_copy_dovi_atom(fmt);

    s->fullRange = probedFullRange;
    s->nalLengthSize = 0u;

    CFDataRef extra = xevdec_copy_codec_extradata(s->codecType, fmt);
    if (extra) {
        s->extradataRef = extra;
        CFIndex len = CFDataGetLength(extra);
        /* Note: VP9 'vpcC' ISOBMFF box is not raw extradata for FFmpeg's vp9 decoder (it parses frame headers inline) */
        if (len > 0 && s->avCodecId != AV_CODEC_ID_VP9) {
            const uint8_t *srcPtr = CFDataGetBytePtr(extra);
            size_t srcLen = (size_t)len;
            if (s->avCodecId == AV_CODEC_ID_H264 && srcLen >= 5u && srcPtr[0] == 1u) {
                s->nalLengthSize = (uint8_t)((srcPtr[4] & 0x03u) + 1u);
            } else if (s->avCodecId == AV_CODEC_ID_HEVC && srcLen >= 22u) {
                s->nalLengthSize = (uint8_t)((srcPtr[21] & 0x03u) + 1u);
            }
            if (s->avCodecId == AV_CODEC_ID_MPEG2VIDEO) {
                size_t seqLen = 0;
                const uint8_t *seqPtr = xevdec_mpeg2_find_seq_hdr(srcPtr, srcLen, &seqLen);
                if (seqPtr && seqLen > 0) {
                    srcPtr = seqPtr;
                    srcLen = seqLen;
                } else {
                    srcPtr = NULL;
                    srcLen = 0;
                }
            }
            if (srcPtr && srcLen > 0) {
                s->avctx->extradata = av_mallocz(srcLen + AV_INPUT_BUFFER_PADDING_SIZE);
                if (s->avctx->extradata) {
                    memcpy(s->avctx->extradata, srcPtr, srcLen);
                    s->avctx->extradata_size = (int)srcLen;
                }
            }
        }
    }

    if (xevdec_codec_uses_mfx(s->avCodecId) && s->mfxActive) {
        xevdec_mfx_reset_dpb(&s->mfx);
        s->mfxMpeg2Failed = NO;
        if (s->avCodecId == AV_CODEC_ID_MPEG2VIDEO && s->avctx->extradata && s->avctx->extradata_size > 0) {
            (void)xevdec_mfx_mpeg2_set_extradata(&s->mfx, s->avctx->extradata, (size_t)s->avctx->extradata_size);
        }
    }

    /* Direct MFX needs the packet headers only. Start software workers on first fallback. */
    const BOOL direct = s->mfxActive;
    atomic_store(&s->lastBackend, NULL);
    if (!direct) {
        OSStatus status = xevdec_open_avcodec(s);
        if (status) return status;
    }

    const BOOL init10Bit = (probedBitDepth > 8) ||
                           (s->avctx->sw_pix_fmt == AV_PIX_FMT_P010LE || s->avctx->sw_pix_fmt == AV_PIX_FMT_YUV420P10LE ||
                            s->avctx->pix_fmt == AV_PIX_FMT_YUV420P10LE || s->avctx->pix_fmt == AV_PIX_FMT_P010LE);
    OSType initFmt = init10Bit
        ? (s->fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                        : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        : (s->fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                        : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
    OSStatus poolSt = xevdec_configure_pool(s, dim.width, dim.height, initFmt);
    if (poolSt == noErr) {
        const int32_t activeBd = (probedBitDepth > 8) ? probedBitDepth : (init10Bit ? 10 : 8);
        atomic_store_explicit(&s->activeBitDepth, activeBd, memory_order_release);
        atomic_store_explicit(&s->activeFullRange, s->fullRange, memory_order_release);
        s->awaitingSync = (s->avCodecId != AV_CODEC_ID_MJPEG);
    }
    return poolSt;
}

static CFStringRef xevdec_av_primaries_to_cv(enum AVColorPrimaries p) {
    switch (p) {
        case AVCOL_PRI_BT709:      return kCVImageBufferColorPrimaries_ITU_R_709_2;
        case AVCOL_PRI_BT470BG:    return kCVImageBufferColorPrimaries_EBU_3213;
        case AVCOL_PRI_SMPTE170M:
        case AVCOL_PRI_SMPTE240M:  return kCVImageBufferColorPrimaries_SMPTE_C;
        case AVCOL_PRI_BT2020:     return kCVImageBufferColorPrimaries_ITU_R_2020;
        case AVCOL_PRI_SMPTE431:   return kCVImageBufferColorPrimaries_DCI_P3;
        case AVCOL_PRI_SMPTE432:   return kCVImageBufferColorPrimaries_P3_D65;
        case AVCOL_PRI_EBU3213:    return kCVImageBufferColorPrimaries_P22;
        default:                   return NULL;
    }
}

static CFStringRef xevdec_av_trc_to_cv(enum AVColorTransferCharacteristic t) {
    switch (t) {
        case AVCOL_TRC_BT709:
        case AVCOL_TRC_SMPTE170M:
        case AVCOL_TRC_BT2020_10:
        case AVCOL_TRC_BT2020_12:  return kCVImageBufferTransferFunction_ITU_R_709_2;
        case AVCOL_TRC_SMPTE240M:  return kCVImageBufferTransferFunction_SMPTE_240M_1995;
        case AVCOL_TRC_LINEAR:     return kCVImageBufferTransferFunction_Linear;
        case AVCOL_TRC_IEC61966_2_1: return kCVImageBufferTransferFunction_sRGB;
        case AVCOL_TRC_SMPTE2084:  return kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;
        case AVCOL_TRC_SMPTE428:   return kCVImageBufferTransferFunction_SMPTE_ST_428_1;
        case AVCOL_TRC_ARIB_STD_B67: return kCVImageBufferTransferFunction_ITU_R_2100_HLG;
        default:                   return NULL;
    }
}

static CFStringRef xevdec_av_matrix_to_cv(enum AVColorSpace c) {
    switch (c) {
        case AVCOL_SPC_BT709:      return kCVImageBufferYCbCrMatrix_ITU_R_709_2;
        case AVCOL_SPC_BT470BG:
        case AVCOL_SPC_SMPTE170M:  return kCVImageBufferYCbCrMatrix_ITU_R_601_4;
        case AVCOL_SPC_SMPTE240M:  return kCVImageBufferYCbCrMatrix_SMPTE_240M_1995;
        case AVCOL_SPC_BT2020_NCL:
        case AVCOL_SPC_BT2020_CL:  return kCVImageBufferYCbCrMatrix_ITU_R_2020;
        default:                   return NULL;
    }
}

static CFStringRef xevdec_av_chroma_loc_to_cv(enum AVChromaLocation loc) {
    switch (loc) {
        case AVCHROMA_LOC_LEFT:       return kCVImageBufferChromaLocation_Left;
        case AVCHROMA_LOC_CENTER:     return kCVImageBufferChromaLocation_Center;
        case AVCHROMA_LOC_TOPLEFT:    return kCVImageBufferChromaLocation_TopLeft;
        case AVCHROMA_LOC_TOP:        return kCVImageBufferChromaLocation_Top;
        case AVCHROMA_LOC_BOTTOMLEFT: return kCVImageBufferChromaLocation_BottomLeft;
        case AVCHROMA_LOC_BOTTOM:     return kCVImageBufferChromaLocation_Bottom;
        default:                      return NULL;
    }
}

static inline BOOL xevdec_resolve_full_range(const XeVDecState *s, const AVFrame *f) {
    if (f) {
        /* P1-4: Prefer explicit bitstream color_range over stale/mismatched container activeFullRange. */
        if (f->color_range == AVCOL_RANGE_JPEG)
            return YES;
        if (f->color_range == AVCOL_RANGE_MPEG)
            return NO;
        if (f->format == AV_PIX_FMT_YUVJ420P ||
            f->format == AV_PIX_FMT_YUVJ422P ||
            f->format == AV_PIX_FMT_YUVJ444P)
            return YES;
    }
    return s ? atomic_load_explicit(&s->activeFullRange, memory_order_acquire) : NO;
}

static inline void xevdec_note_activity(XeVDecState *s) {
    if (!s || !s->idleTimer || s->idleFlushNs == 0u) return;
    if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) return;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    atomic_store_explicit(&s->lastActivityNs, now, memory_order_release);
    if (!atomic_exchange_explicit(&s->idleTimerArmed, YES, memory_order_acq_rel)) {
        dispatch_source_set_timer(s->idleTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, (int64_t)s->idleFlushNs),
                                  DISPATCH_TIME_FOREVER,
                                  (s->idleFlushNs >= 1000000000ULL) ? (250ULL * NSEC_PER_MSEC) : (10ULL * NSEC_PER_MSEC));
    }
}

static uint16_t xevdec_rational_to_u16_scaled(AVRational r, double scale) {
    if (r.den <= 0 || r.num <= 0) return 0u;
    double v = ((double)r.num / (double)r.den) * scale + 0.5;
    if (v <= 0.0) return 0u;
    if (v >= 65535.0) return 65535u;
    return (uint16_t)v;
}

static uint32_t xevdec_rational_to_u32_scaled(AVRational r, double scale) {
    if (r.den <= 0 || r.num <= 0) return 0u;
    double v = ((double)r.num / (double)r.den) * scale + 0.5;
    if (v <= 0.0) return 0u;
    if (v >= 4294967295.0) return UINT32_MAX;
    return (uint32_t)v;
}

static inline void xevdec_put_be16(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v >> 8);
    dst[1] = (uint8_t)(v & 0xFFu);
}

static inline void xevdec_put_be32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v >> 24);
    dst[1] = (uint8_t)((v >> 16) & 0xFFu);
    dst[2] = (uint8_t)((v >> 8) & 0xFFu);
    dst[3] = (uint8_t)(v & 0xFFu);
}

static void xevdec_attach_frame_colorspace(CFDictionaryRef baseAtts, const AVFrame *src, CVPixelBufferRef pb) {
    if (!pb) return;

    const BOOL hasPrim      = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferColorPrimariesKey);
    const BOOL hasTrc       = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferTransferFunctionKey);
    const BOOL hasMat       = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferYCbCrMatrixKey);
    const BOOL hasChromaTop = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferChromaLocationTopFieldKey);
    const BOOL hasChromaBot = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferChromaLocationBottomFieldKey);
    const BOOL hasMdcv      = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferMasteringDisplayColorVolumeKey);
    const BOOL hasClli      = baseAtts && CFDictionaryContainsKey(baseAtts, kCVImageBufferContentLightLevelInfoKey);
    CFStringRef chromaLoc   = ((!hasChromaTop || !hasChromaBot) && src)
        ? xevdec_av_chroma_loc_to_cv(src->chroma_location)
        : NULL;

    CFDataRef mdcvData = NULL;
    if (!hasMdcv && src) {
        const AVFrameSideData *sd = av_frame_get_side_data(src, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA);
        if (sd && sd->data && sd->size >= sizeof(AVMasteringDisplayMetadata)) {
            const AVMasteringDisplayMetadata *mdm = (const AVMasteringDisplayMetadata *)sd->data;
            if (mdm->has_primaries && mdm->has_luminance) {
                /* SMPTE ST 2086 / ISO/IEC 23008-2 D.2.28 big-endian payload: G, B, R, WP (0.00002) + max/min lum (0.0001 cd/m^2). */
                static const int kMdcvOrder[3] = { 1, 2, 0 }; /* AVMasteringDisplayMetadata stores R, G, B */
                uint8_t mdcv[24];
                for (int i = 0; i < 3; i++) {
                    const int srcIdx = kMdcvOrder[i];
                    xevdec_put_be16(mdcv + i * 4 + 0, xevdec_rational_to_u16_scaled(mdm->display_primaries[srcIdx][0], 50000.0));
                    xevdec_put_be16(mdcv + i * 4 + 2, xevdec_rational_to_u16_scaled(mdm->display_primaries[srcIdx][1], 50000.0));
                }
                xevdec_put_be16(mdcv + 12, xevdec_rational_to_u16_scaled(mdm->white_point[0], 50000.0));
                xevdec_put_be16(mdcv + 14, xevdec_rational_to_u16_scaled(mdm->white_point[1], 50000.0));
                xevdec_put_be32(mdcv + 16, xevdec_rational_to_u32_scaled(mdm->max_luminance, 10000.0));
                xevdec_put_be32(mdcv + 20, xevdec_rational_to_u32_scaled(mdm->min_luminance, 10000.0));
                mdcvData = CFDataCreate(kCFAllocatorDefault, mdcv, (CFIndex)sizeof(mdcv));
            }
        }
    }

    CFDataRef clliData = NULL;
    if (!hasClli && src) {
        const AVFrameSideData *sd = av_frame_get_side_data(src, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL);
        if (sd && sd->data && sd->size >= sizeof(AVContentLightMetadata)) {
            const AVContentLightMetadata *clm = (const AVContentLightMetadata *)sd->data;
            if (clm->MaxCLL > 0u || clm->MaxFALL > 0u) {
                uint8_t clli[4];
                uint16_t maxCll  = (clm->MaxCLL > 65535u)  ? 65535u : (uint16_t)clm->MaxCLL;
                uint16_t maxFall = (clm->MaxFALL > 65535u) ? 65535u : (uint16_t)clm->MaxFALL;
                xevdec_put_be16(clli + 0, maxCll);
                xevdec_put_be16(clli + 2, maxFall);
                clliData = CFDataCreate(kCFAllocatorDefault, clli, (CFIndex)sizeof(clli));
            }
        }
    }

    /* Fast path (r55): single bulk CVBufferSetAttachments call when baseAtts already carries
     * primaries/transfer/matrix and there is no per-frame chroma location or HDR side data to merge;
     * avoid unconditional CVBufferRemoveAttachment traps that dirty IOSurface non-bulk value cache. */
    if (baseAtts && hasPrim && hasTrc && hasMat && !chromaLoc && !mdcvData && !clliData) {
        CVBufferSetAttachments(pb, baseAtts, kCVAttachmentMode_ShouldPropagate);
    } else {
        CFMutableDictionaryRef merged = baseAtts
            ? CFDictionaryCreateMutableCopy(kCFAllocatorDefault, CFDictionaryGetCount(baseAtts) + 7, baseAtts)
            : CFDictionaryCreateMutable(kCFAllocatorDefault, 7,
                                        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const int w = (src && src->width > 0) ? src->width : (int)CVPixelBufferGetWidth(pb);
        const int h = (src && src->height > 0) ? src->height : (int)CVPixelBufferGetHeight(pb);
        const BOOL isHD = (w >= 1280 || h >= 720);
        if (merged) {
            if (!hasPrim) {
                CFStringRef prim = src ? xevdec_av_primaries_to_cv(src->color_primaries) : NULL;
                if (!prim) prim = isHD ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_SMPTE_C;
                CFDictionarySetValue(merged, kCVImageBufferColorPrimariesKey, prim);
            }
            if (!hasTrc) {
                CFStringRef trc = src ? xevdec_av_trc_to_cv(src->color_trc) : NULL;
                if (!trc) trc = kCVImageBufferTransferFunction_ITU_R_709_2;
                CFDictionarySetValue(merged, kCVImageBufferTransferFunctionKey, trc);
            }
            if (!hasMat) {
                CFStringRef mat = src ? xevdec_av_matrix_to_cv(src->colorspace) : NULL;
                if (!mat) mat = isHD ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4;
                CFDictionarySetValue(merged, kCVImageBufferYCbCrMatrixKey, mat);
            }
            if (!hasChromaTop && chromaLoc)
                CFDictionarySetValue(merged, kCVImageBufferChromaLocationTopFieldKey, chromaLoc);
            if (!hasChromaBot && chromaLoc)
                CFDictionarySetValue(merged, kCVImageBufferChromaLocationBottomFieldKey, chromaLoc);
            if (mdcvData)
                CFDictionarySetValue(merged, kCVImageBufferMasteringDisplayColorVolumeKey, mdcvData);
            if (clliData)
                CFDictionarySetValue(merged, kCVImageBufferContentLightLevelInfoKey, clliData);
            CVBufferSetAttachments(pb, merged, kCVAttachmentMode_ShouldPropagate);
            CFRelease(merged);
        } else if (baseAtts) {
            CVBufferSetAttachments(pb, baseAtts, kCVAttachmentMode_ShouldPropagate);
        }
    }

    if (!hasMdcv && !mdcvData && CVBufferHasAttachment(pb, kCVImageBufferMasteringDisplayColorVolumeKey))
        CVBufferRemoveAttachment(pb, kCVImageBufferMasteringDisplayColorVolumeKey);
    if (!hasClli && !clliData && CVBufferHasAttachment(pb, kCVImageBufferContentLightLevelInfoKey))
        CVBufferRemoveAttachment(pb, kCVImageBufferContentLightLevelInfoKey);
    if (mdcvData) CFRelease(mdcvData);
    if (clliData) CFRelease(clliData);
}

static void xevdec_noop_buf_free(void *opaque, uint8_t *data) {
    (void)opaque;
    (void)data;
}

static CMVideoDimensions xevdec_h26x_format_size(const XeVDecState *s) {
    if (s->fmtDesc && (s->avCodecId == AV_CODEC_ID_H264 || s->avCodecId == AV_CODEC_ID_HEVC))
        return CMVideoFormatDescriptionGetDimensions(s->fmtDesc);
    return (CMVideoDimensions){0, 0};
}

static CMVideoDimensions xevdec_frame_size(const AVFrame *src, CMVideoDimensions fmtSize,
                                           int *outCropL, int *outCropT) {
    enum AVPixelFormat fmt = src->format;
    if (fmt == AV_PIX_FMT_VULKAN) {
        const AVHWFramesContext *hwfc = src->hw_frames_ctx ? (const void *)src->hw_frames_ctx->data : NULL;
        fmt = hwfc && hwfc->sw_format != AV_PIX_FMT_NONE ? hwfc->sw_format : AV_PIX_FMT_NV12;
    }
    const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(fmt);
    const int alignX = desc ? 1 << desc->log2_chroma_w : 1;
    const int alignY = desc ? 1 << desc->log2_chroma_h : 1;
    int cropL = 0, cropT = 0, visW = src->width, visH = src->height;
    if (src->crop_left < (size_t)src->width &&
        src->crop_right < (size_t)src->width - src->crop_left &&
        src->crop_top < (size_t)src->height &&
        src->crop_bottom < (size_t)src->height - src->crop_top) {
        cropL = (int)(src->crop_left & ~(size_t)(alignX - 1));
        cropT = (int)(src->crop_top & ~(size_t)(alignY - 1));
        visW -= cropL + (int)src->crop_right;
        visH -= cropT + (int)src->crop_bottom;
    }
    if (outCropL) *outCropL = cropL;
    if (outCropT) *outCropT = cropT;
    if (alignX == 2 && alignY == 2 &&
        xevdec_format_size_fits_420_crop(visW, visH, fmtSize.width, fmtSize.height))
        return fmtSize;
    return (CMVideoDimensions){visW, visH};
}

static CVPixelBufferRef xevdec_frame_to_pixelbuffer_ex(XeVDecState *s, AVFrame *src, CMVideoDimensions fmtSize,
                                                       CFDictionaryRef colorAtts, const char **backendOut, BOOL allowVkDma) {
    if (!src || src->width <= 0 || src->height <= 0) return NULL;
    const BOOL isVkSrc = (src->format == AV_PIX_FMT_VULKAN);

    int cropL, cropT;
    const CMVideoDimensions size = xevdec_frame_size(src, fmtSize, &cropL, &cropT);
    const int w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return NULL;

    if (isVkSrc) {
        enum AVPixelFormat swFmt = AV_PIX_FMT_NV12;
        if (src->hw_frames_ctx) {
            AVHWFramesContext *hwfc = (AVHWFramesContext *)src->hw_frames_ctx->data;
            if (hwfc && hwfc->sw_format != AV_PIX_FMT_NONE) swFmt = hwfc->sw_format;
        }
        if (swFmt == AV_PIX_FMT_NV12 || swFmt == AV_PIX_FMT_P010LE) {
            const BOOL is10Bit = (swFmt == AV_PIX_FMT_P010LE);
            const BOOL fullRange = xevdec_resolve_full_range(s, src);
            OSType wantFmt = is10Bit
                ? (fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
                : (fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange  : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
            const size_t minRowY  = is10Bit ? ((size_t)w * 2u) : (size_t)w;
            const size_t minRowUV = is10Bit ? ((size_t)((w + 1) / 2) * 4u) : ((size_t)((w + 1) / 2) * 2u);

            CVPixelBufferRef pb = xevdec_borrow_pool_buffer(s, w, h, wantFmt);
            if (pb) {
                if (is10Bit && atomic_load_explicit(&s->activeBitDepth, memory_order_acquire) < 10)
                    atomic_store_explicit(&s->activeBitDepth, 10, memory_order_release);
                if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
                    if (xevdec_pixelbuffer_matches(pb, w, h, is10Bit, minRowY, minRowUV)) {
                        if (allowVkDma) {
                            /* Fast path (Round 3): Direct zero-CPU-copy GPU DMA AVVkFrame -> IOSurface */
                            xevdec_gpu_accounting_ensure_open();
                            uint64_t dmaSub = nvmtl_gpu_accounting_submit_stamp();
                            uint64_t gpuT0 = 0, gpuT1 = 0;
                            if (xevdec_vkdma_copy_frame(&s->vkdma, src, pb, swFmt, &gpuT0, &gpuT1)) {
                                xevdec_note_activity(s);
                                if (dmaSub && gpuT1 > gpuT0)
                                    nvmtl_gpu_accounting_complete((double)gpuT0 * 1e-9, (double)gpuT1 * 1e-9, gpuT1, dmaSub);
                                CVPixelBufferUnlockBaseAddress(pb, 0);
                                xevdec_attach_frame_colorspace(colorAtts, src, pb);
                                static const char *const kZeroCopy = "Intel-GT1-VulkanVideo-ZeroCopyDMA";
                                atomic_store_explicit(&s->lastBackend, kZeroCopy, memory_order_release);
                                if (backendOut) *backendOut = kZeroCopy;
                                return pb;
                            }

                            bool dmaHung = false;
                            if (xevdec_vkdma_take_device_lost(&s->vkdma, &dmaHung)) {
                                const AVBufferRef *lostRef = src->hw_frames_ctx
                                    ? ((AVHWFramesContext *)src->hw_frames_ctx->data)->device_ref
                                    : NULL;
                                xevdec_retire_vk_device(lostRef);
                                if (!dmaHung)
                                    CVPixelBufferUnlockBaseAddress(pb, 0);
                                CVPixelBufferRelease(pb);
                                return NULL;
                            }
                        }

                        /* Graceful fallback (Round 2): uncropped av_hwframe_transfer_data into locked CVPixelBuffer */
                        if (cropL == 0 && cropT == 0 && w == src->width && h == src->height) {
                            uint8_t *dstY    = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
                            size_t   strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
                            uint8_t *dstUV   = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
                            size_t   strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
                            AVFrame *direct = av_frame_alloc();
                            if (direct && dstY && dstUV && strideY <= INT_MAX && strideUV <= INT_MAX &&
                                xevdec_pixelbuffer_matches(pb, w, h, is10Bit, minRowY, minRowUV)) {
                                direct->format = swFmt;
                                direct->width  = w;
                                direct->height = h;
                                direct->data[0] = dstY;
                                direct->data[1] = dstUV;
                                direct->linesize[0] = (int)strideY;
                                direct->linesize[1] = (int)strideUV;
                                direct->buf[0] = av_buffer_create(dstY, strideY * (size_t)h, xevdec_noop_buf_free, NULL, 0);
                                direct->buf[1] = av_buffer_create(dstUV, strideUV * (size_t)((h + 1) / 2), xevdec_noop_buf_free, NULL, 0);
                                int xfer = -1;
                                if (direct->buf[0] && direct->buf[1]) {
                                    xevdec_gpu_accounting_ensure_open();
                                    uint64_t xferSub = nvmtl_gpu_accounting_submit_stamp();
                                    uint64_t xferT0 = xferSub ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
                                    xfer = av_hwframe_transfer_data(direct, src, 0);
                                    if (xfer == 0 && xferSub && xferT0) {
                                        uint64_t xferT1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                                        if (xferT1 > xferT0)
                                            nvmtl_gpu_accounting_complete((double)xferT0 * 1e-9, (double)xferT1 * 1e-9, xferT1, xferSub);
                                    }
                                }
                                av_frame_free(&direct);
                                CVPixelBufferUnlockBaseAddress(pb, 0);
                                if (xfer == 0) {
                                    xevdec_attach_frame_colorspace(colorAtts, src, pb);
                                    atomic_fetch_add_explicit(&s->fallbackFrames, 1, memory_order_relaxed);
                                    static const char *const kAvx2 = "Intel-GT1-VulkanVideo-AVX2";
                                    atomic_store_explicit(&s->lastBackend, kAvx2, memory_order_release);
                                    if (backendOut) *backendOut = kAvx2;
                                    return pb;
                                }
                            } else {
                                if (direct) av_frame_free(&direct);
                                CVPixelBufferUnlockBaseAddress(pb, 0);
                            }
                        } else {
                            CVPixelBufferUnlockBaseAddress(pb, 0);
                        }
                    } else {
                        CVPixelBufferUnlockBaseAddress(pb, 0);
                    }
                }
                CVPixelBufferRelease(pb);
            }
        }
    }

    AVFrame *f = src;
    AVFrame *swTmp = NULL;
    if (isVkSrc) {
        swTmp = av_frame_alloc();
        int xfer = -1;
        if (swTmp) {
            xevdec_gpu_accounting_ensure_open();
            uint64_t xferSub = nvmtl_gpu_accounting_submit_stamp();
            uint64_t xferT0 = xferSub ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
            xfer = av_hwframe_transfer_data(swTmp, src, 0);
            if (xfer == 0 && xferSub && xferT0) {
                uint64_t xferT1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                if (xferT1 > xferT0)
                    nvmtl_gpu_accounting_complete((double)xferT0 * 1e-9, (double)xferT1 * 1e-9, xferT1, xferSub);
            }
        }
        if (!swTmp || xfer < 0) {
            if (swTmp) av_frame_free(&swTmp);
            return NULL;
        }
        f = swTmp;
    }

    const BOOL is10Bit = (f->format == AV_PIX_FMT_P010LE || f->format == AV_PIX_FMT_YUV420P10LE);
    const BOOL fullRange = xevdec_resolve_full_range(s, f);
    OSType wantFmt;
    if (is10Bit) {
        wantFmt = fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                            : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
    } else {
        wantFmt = fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    }

    CVPixelBufferRef pb = xevdec_borrow_pool_buffer(s, w, h, wantFmt);
    if (!pb) {
        if (swTmp) av_frame_free(&swTmp);
        return NULL;
    }
    if (is10Bit && atomic_load_explicit(&s->activeBitDepth, memory_order_acquire) < 10)
        atomic_store_explicit(&s->activeBitDepth, 10, memory_order_release);

    if (CVPixelBufferLockBaseAddress(pb, 0) != kCVReturnSuccess) {
        CVPixelBufferRelease(pb);
        if (swTmp) av_frame_free(&swTmp);
        return NULL;
    }
    uint8_t *dstY    = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t   strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    uint8_t *dstUV   = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t   strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    const int uvH = (h + 1) / 2;
    const int uvW = (w + 1) / 2;
    const size_t minRowY  = is10Bit ? ((size_t)w * 2u) : (size_t)w;
    const size_t minRowUV = is10Bit ? ((size_t)uvW * 4u) : ((size_t)uvW * 2u);

    BOOL copied = NO;
    const int uvCropL = cropL / 2;
    const int uvCropT = cropT / 2;
    if (dstY && dstUV && f->width >= cropL + w && f->height >= cropT + h &&
        xevdec_pixelbuffer_matches(pb, w, h, is10Bit, minRowY, minRowUV)) {
        if (f->format == AV_PIX_FMT_NV12) {
            if (f->data[0] && f->data[1] &&
                f->linesize[0] >= cropL + w && f->linesize[1] >= (uvCropL + uvW) * 2 &&
                strideY >= (size_t)w && strideUV >= (size_t)uvW * 2u) {
                const uint8_t *srcY  = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL;
                const uint8_t *srcUV = f->data[1] + (size_t)uvCropT * (size_t)f->linesize[1] + (size_t)uvCropL * 2u;
                xevdec_copy_nv12_planes(dstY, strideY, dstUV, strideUV,
                                        srcY, (size_t)f->linesize[0],
                                        srcUV, (size_t)f->linesize[1], w, h);
                copied = YES;
            }
        } else if (f->format == AV_PIX_FMT_P010LE) {
            /* Both P010LE and macOS 'x420' store 10-bit values in the high 10 bits of little-endian uint16_t! */
            if (f->data[0] && f->data[1] &&
                f->linesize[0] >= (cropL + w) * 2 && f->linesize[1] >= (uvCropL + uvW) * 4 &&
                strideY >= (size_t)w * 2u && strideUV >= (size_t)uvW * 4u) {
                const uint8_t *srcY  = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL * 2u;
                const uint8_t *srcUV = f->data[1] + (size_t)uvCropT * (size_t)f->linesize[1] + (size_t)uvCropL * 4u;
                xevdec_copy_p010_planes(dstY, strideY, dstUV, strideUV,
                                        srcY, (size_t)f->linesize[0],
                                        srcUV, (size_t)f->linesize[1], w, h);
                copied = YES;
            }
        } else if (f->format == AV_PIX_FMT_YUV420P || f->format == AV_PIX_FMT_YUVJ420P) {
            /* SW fallback path: planar YUV420P -> NV12 interleave (AVX2 non-temporal streaming) */
            if (f->data[0] && f->data[1] && f->data[2] &&
                f->linesize[0] >= cropL + w && f->linesize[1] >= uvCropL + uvW && f->linesize[2] >= uvCropL + uvW &&
                strideY >= (size_t)w && strideUV >= (size_t)uvW * 2u) {
                const uint8_t *srcY = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL;
                const uint8_t *srcU = f->data[1] + (size_t)uvCropT * (size_t)f->linesize[1] + (size_t)uvCropL;
                const uint8_t *srcV = f->data[2] + (size_t)uvCropT * (size_t)f->linesize[2] + (size_t)uvCropL;
                xevdec_copy_rows_nt(dstY, strideY, srcY, (size_t)f->linesize[0], (size_t)w, h);
                xevdec_interleave_uv8_nt(dstUV, strideUV,
                                         srcU, (size_t)f->linesize[1],
                                         srcV, (size_t)f->linesize[2], uvW, uvH);
                copied = YES;
            }
        } else if (f->format == AV_PIX_FMT_YUV422P || f->format == AV_PIX_FMT_YUVJ422P) {
            /* SW fallback path: planar YUV422P/YUVJ422P -> NV12 (AVX2 vertical 2:1 avg + interleave) */
            if (f->data[0] && f->data[1] && f->data[2] &&
                f->linesize[0] >= cropL + w && f->linesize[1] >= uvCropL + uvW && f->linesize[2] >= uvCropL + uvW &&
                strideY >= (size_t)w && strideUV >= (size_t)uvW * 2u) {
                const uint8_t *srcY = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL;
                const uint8_t *srcU = f->data[1] + (size_t)cropT * (size_t)f->linesize[1] + (size_t)uvCropL;
                const uint8_t *srcV = f->data[2] + (size_t)cropT * (size_t)f->linesize[2] + (size_t)uvCropL;
                xevdec_yuv422p_to_nv12_nt(dstY, strideY, dstUV, strideUV,
                                          srcY, (size_t)f->linesize[0],
                                          srcU, (size_t)f->linesize[1],
                                          srcV, (size_t)f->linesize[2], w, h);
                copied = YES;
            }
        } else if (f->format == AV_PIX_FMT_YUV444P || f->format == AV_PIX_FMT_YUVJ444P) {
            /* SW fallback path: planar YUV444P/YUVJ444P -> NV12 (AVX2 2x2 box filter + interleave) */
            if (f->data[0] && f->data[1] && f->data[2] &&
                f->linesize[0] >= cropL + w && f->linesize[1] >= cropL + w && f->linesize[2] >= cropL + w &&
                strideY >= (size_t)w && strideUV >= (size_t)uvW * 2u) {
                const uint8_t *srcY = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL;
                const uint8_t *srcU = f->data[1] + (size_t)cropT * (size_t)f->linesize[1] + (size_t)cropL;
                const uint8_t *srcV = f->data[2] + (size_t)cropT * (size_t)f->linesize[2] + (size_t)cropL;
                xevdec_yuv444p_to_nv12_nt(dstY, strideY, dstUV, strideUV,
                                          srcY, (size_t)f->linesize[0],
                                          srcU, (size_t)f->linesize[1],
                                          srcV, (size_t)f->linesize[2], w, h);
                copied = YES;
            }
        } else if (f->format == AV_PIX_FMT_GRAY8) {
            /* SW fallback path: GRAY8 -> NV12 (Y copy + 0x80 neutral chroma fill) */
            if (f->data[0] && f->linesize[0] >= cropL + w &&
                strideY >= (size_t)w && strideUV >= (size_t)uvW * 2u) {
                const uint8_t *srcY = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL;
                xevdec_gray8_to_nv12_nt(dstY, strideY, dstUV, strideUV,
                                        srcY, (size_t)f->linesize[0], w, h);
                copied = YES;
            }
        } else if (f->format == AV_PIX_FMT_YUV420P10LE) {
            /* SW fallback 10-bit: low 10-bit planar -> high 10-bit biplanar 'x420' (<< 6, AVX2 non-temporal) */
            if (f->data[0] && f->data[1] && f->data[2] &&
                f->linesize[0] >= (cropL + w) * 2 &&
                f->linesize[1] >= (uvCropL + uvW) * 2 &&
                f->linesize[2] >= (uvCropL + uvW) * 2 &&
                strideY >= (size_t)w * 2u && strideUV >= (size_t)uvW * 4u) {
                const uint8_t *srcY = f->data[0] + (size_t)cropT * (size_t)f->linesize[0] + (size_t)cropL * 2u;
                const uint8_t *srcU = f->data[1] + (size_t)uvCropT * (size_t)f->linesize[1] + (size_t)uvCropL * 2u;
                const uint8_t *srcV = f->data[2] + (size_t)uvCropT * (size_t)f->linesize[2] + (size_t)uvCropL * 2u;
                xevdec_shift10_y_nt(dstY, strideY, srcY, (size_t)f->linesize[0], w, h);
                xevdec_interleave_uv10_nt(dstUV, strideUV,
                                          srcU, (size_t)f->linesize[1],
                                          srcV, (size_t)f->linesize[2], uvW, uvH);
                copied = YES;
            }
        }
    }

    CVPixelBufferUnlockBaseAddress(pb, 0);
    if (swTmp) av_frame_free(&swTmp);
    if (!copied) {
        CVPixelBufferRelease(pb);
        return NULL;
    }
    xevdec_attach_frame_colorspace(colorAtts, src, pb);
    if (isVkSrc) {
        atomic_fetch_add_explicit(&s->fallbackFrames, 1, memory_order_relaxed);
        static const char *const kAvx2 = "Intel-GT1-VulkanVideo-AVX2";
        atomic_store_explicit(&s->lastBackend, kAvx2, memory_order_release);
        if (backendOut) *backendOut = kAvx2;
    } else {
        atomic_fetch_add_explicit(&s->softwareFrames, 1, memory_order_relaxed);
        static const char *const kSw = XEVDEC_SW_BACKEND;
        atomic_store_explicit(&s->lastBackend, kSw, memory_order_release);
        if (backendOut) *backendOut = kSw;
    }
    return pb;
}

static inline CVPixelBufferRef xevdec_frame_to_pixelbuffer(XeVDecState *s, AVFrame *src, CMVideoDimensions fmtSize,
                                                           CFDictionaryRef colorAtts, const char **backendOut) {
    return xevdec_frame_to_pixelbuffer_ex(s, src, fmtSize, colorAtts, backendOut, YES);
}

static BOOL xevdec_try_submit_vkdma(XeVDecState *s, AVFrame *src, CMVideoDimensions fmtSize,
                                    CVPixelBufferRef *outPb, XeVkDmaJob *outJob,
                                    uint64_t *outDmaSub, BOOL *outDeviceLost) {
    if (outPb) *outPb = NULL;
    if (outDmaSub) *outDmaSub = 0;
    if (outDeviceLost) *outDeviceLost = NO;
    if (!s || !src || !outPb || !outJob || src->format != AV_PIX_FMT_VULKAN ||
        src->width <= 0 || src->height <= 0)
        return NO;

    const CMVideoDimensions size = xevdec_frame_size(src, fmtSize, NULL, NULL);
    const int w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return NO;

    enum AVPixelFormat swFmt = AV_PIX_FMT_NV12;
    if (src->hw_frames_ctx) {
        AVHWFramesContext *hwfc = (AVHWFramesContext *)src->hw_frames_ctx->data;
        if (hwfc && hwfc->sw_format != AV_PIX_FMT_NONE) swFmt = hwfc->sw_format;
    }
    if (swFmt != AV_PIX_FMT_NV12 && swFmt != AV_PIX_FMT_P010LE)
        return NO;

    const BOOL is10Bit = (swFmt == AV_PIX_FMT_P010LE);
    const BOOL fullRange = xevdec_resolve_full_range(s, src);
    OSType wantFmt = is10Bit
        ? (fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        : (fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange  : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
    const size_t minRowY  = is10Bit ? ((size_t)w * 2u) : (size_t)w;
    const size_t minRowUV = is10Bit ? ((size_t)((w + 1) / 2) * 4u) : ((size_t)((w + 1) / 2) * 2u);

    CVPixelBufferRef pb = xevdec_borrow_pool_buffer(s, w, h, wantFmt);
    if (!pb) return NO;

    if (is10Bit && atomic_load_explicit(&s->activeBitDepth, memory_order_acquire) < 10)
        atomic_store_explicit(&s->activeBitDepth, 10, memory_order_release);

    if (CVPixelBufferLockBaseAddress(pb, 0) != kCVReturnSuccess) {
        CVPixelBufferRelease(pb);
        return NO;
    }
    if (!xevdec_pixelbuffer_matches(pb, w, h, is10Bit, minRowY, minRowUV)) {
        CVPixelBufferUnlockBaseAddress(pb, 0);
        CVPixelBufferRelease(pb);
        return NO;
    }

    xevdec_gpu_accounting_ensure_open();
    uint64_t dmaSub = nvmtl_gpu_accounting_submit_stamp();
    if (xevdec_vkdma_submit_frame(&s->vkdma, src, pb, swFmt, outJob)) {
        xevdec_note_activity(s);
        *outPb = pb;
        if (outDmaSub) *outDmaSub = dmaSub;
        return YES;
    }

    bool dmaHung = false;
    if (xevdec_vkdma_take_device_lost(&s->vkdma, &dmaHung)) {
        const AVBufferRef *lostRef = src->hw_frames_ctx
            ? ((AVHWFramesContext *)src->hw_frames_ctx->data)->device_ref
            : NULL;
        xevdec_retire_vk_device(lostRef);
        if (outDeviceLost) *outDeviceLost = YES;
        if (!dmaHung)
            CVPixelBufferUnlockBaseAddress(pb, 0);
        CVPixelBufferRelease(pb);
        return NO;
    }

    CVPixelBufferUnlockBaseAddress(pb, 0);
    CVPixelBufferRelease(pb);
    return NO;
}

static void xevdec_recover_decode_error_locked(XeVDecState *s, const char *reason,
                                               int errCode, int decodeErrFlags,
                                               BOOL wasAwaitingSync) {
    if (!s) return;
    /* V7: Bump flushGen immediately so any in-flight async DMA/emit jobs from before
     * corruption was detected are dropped as NULL pixel buffers instead of leaking mosaic. */
    atomic_fetch_add_explicit(&s->flushGen, 1, memory_order_acq_rel);
    xevdec_release_pictures(s);
    if (s->avctx && avcodec_is_open(s->avctx))
        avcodec_flush_buffers(s->avctx);
    s->awaitingSync = (s->avCodecId != AV_CODEC_ID_MJPEG);
    uint64_t ef = atomic_fetch_add_explicit(&s->errFlushes, 1, memory_order_relaxed) + 1u;
    if (!wasAwaitingSync) {
        uint64_t nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (s->lastErrLogNs == 0 || nowNs - s->lastErrLogNs >= 1000000000ULL) {
            s->lastErrLogNs = nowNs;
            char fcc[5];
            xevdec_fourcc_str(s->codecType, fcc);
            os_log_error(OS_LOG_DEFAULT,
                         "XeVDec: %{public}s mid-stream %{public}s error (codec=%{public}s, err=%d, decErrFlags=0x%x, syncDrops=%llu, errFlushes=%llu, resets=%llu) -> flush + re-arm awaitingSync",
                         getprogname() ?: "?", reason ?: "decode", fcc, errCode, decodeErrFlags,
                         (unsigned long long)atomic_load_explicit(&s->syncDrops, memory_order_relaxed),
                         (unsigned long long)ef,
                         (unsigned long long)atomic_load_explicit(&s->resets, memory_order_relaxed));
        }
    }
}

static void xevdec_drain_available(VTVideoDecoderRef dec, XeVDecState *s, VTDecodeFrameFlags flags,
                                   BOOL *outHadError, BOOL *outErrEmitted, int *outCleanFrames) {
    if (outHadError) *outHadError = NO;
    if (outErrEmitted) *outErrEmitted = NO;
    if (outCleanFrames) *outCleanFrames = 0;

    while (s->avctx && !atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        av_frame_unref(s->hwFrame);
        int ret = avcodec_receive_frame(s->avctx, s->hwFrame);
        if (ret == AVERROR(EAGAIN) && (flags & kVTDecodeFrame_EnableTemporalProcessing) == 0)
            ret = xevdec_ff_flush_nontemporal_frame(s->avctx, s->hwFrame);
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF)
            break;
        if (ret < 0) {
            const BOOL wasAwaiting = s->awaitingSync;
            xevdec_recover_decode_error_locked(s, "receive_frame", ret, 0, wasAwaiting);
            if (outHadError) *outHadError = YES;
            break;
        }

        /* Delay VP9 image-view destruction so its semaphore wait overlaps subsequent submissions. */
        if (s->avCodecId == AV_CODEC_ID_VP9 && s->hwFrame->format == AV_PIX_FMT_VULKAN && s->hwFrame->hw_frames_ctx) {
            AVBufferRef *pool = s->hwFrame->hw_frames_ctx;
            if (s->vp9Pool && s->vp9Pool->data != pool->data) xevdec_release_pictures(s);
            if (!s->vp9Pool) s->vp9Pool = av_buffer_ref(pool);
            if (s->vp9Pool) {
                const unsigned slots = sizeof(s->vp9Pictures) / sizeof(s->vp9Pictures[0]);
                xevdec_ff_hold_vp9(s->avctx, &s->vp9Pictures[s->vp9Next++ % slots]);
            }
        }
        VTDecompressionFrameRef origOpaque = (VTDecompressionFrameRef)s->hwFrame->opaque;
        VTDecompressionFrameRef fref = origOpaque;
        BOOL doNotOutput = (flags & kVTDecodeFrame_DoNotOutputFrame) != 0;
        if (origOpaque != NULL) {
            /* V9: If the frame carries a non-NULL opaque frameRef that is no longer in pending[],
             * it was already consumed (e.g. secondary output of a multi-output packet). Do NOT
             * fall back to PTS/oldest and steal another packet's unconsumed frameRef! */
            if (!xevdec_pending_take(s, origOpaque, &doNotOutput))
                fref = NULL;
        } else {
            if (s->hwFrame->pts != AV_NOPTS_VALUE)
                fref = xevdec_pending_take_by_pts(s, s->hwFrame->pts, &doNotOutput);
            else
                fref = NULL;
            if (!fref)
                fref = xevdec_pending_pop_oldest(s, &doNotOutput);
        }

        const VTDecodeInfoFlags asyncFlag = (flags & kVTDecodeFrame_EnableAsynchronousDecompression)
                                            ? kVTDecodeInfo_Asynchronous : 0;
        /* Distinguish real corruption (AV_FRAME_FLAG_CORRUPT or decode_error_flags != 0) from
         * pure AV_FRAME_FLAG_DISCARD (hidden altref / non-displayed frames in VP9/AV1). */
        const BOOL isCorrupt = ((s->hwFrame->flags & AV_FRAME_FLAG_CORRUPT) != 0) ||
                               (s->hwFrame->decode_error_flags != 0);
        const BOOL isDiscard = (s->hwFrame->flags & AV_FRAME_FLAG_DISCARD) != 0;
        if (isCorrupt) {
            const BOOL wasAwaiting = s->awaitingSync;
            const int deflags = s->hwFrame->decode_error_flags;
            av_frame_unref(s->hwFrame);
            xevdec_recover_decode_error_locked(s, "corrupt_frame", 0, deflags, wasAwaiting);
            if (fref) {
                OSStatus errSt = wasAwaiting ? noErr : -12909;
                xevdec_emit_ordered(dec, s, fref, errSt, asyncFlag | kVTDecodeInfo_FrameDropped, NULL,
                                    (asyncFlag != 0), (asyncFlag == 0));
                if (outErrEmitted) *outErrEmitted = YES;
            }
            if (outHadError) *outHadError = YES;
            break;
        }
        if (!fref) {
            av_frame_unref(s->hwFrame);
            continue;
        }
        if (doNotOutput || isDiscard) {
            xevdec_emit_ordered(dec, s, fref, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL,
                                (asyncFlag != 0), (asyncFlag == 0));
            av_frame_unref(s->hwFrame);
            continue;
        }
        if (outCleanFrames) (*outCleanFrames)++;
        const CMVideoDimensions fmtSize = xevdec_h26x_format_size(s);

        if ((flags & kVTDecodeFrame_EnableAsynchronousDecompression) != 0 &&
            s->emitQueue && s->emitSlots && !atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
            AVFrame *outFrame = av_frame_alloc();
            if (outFrame) {
                av_frame_move_ref(outFrame, s->hwFrame);
                const uint64_t jobGen = atomic_load_explicit(&s->flushGen, memory_order_acquire);
                CFDictionaryRef atts = s->colorAtts ? (CFDictionaryRef)CFRetain(s->colorAtts) : NULL;
                const VTDecodeInfoFlags infoFlags = asyncFlag;
                const BOOL useVk = s->usingVulkan;
                const VTDecoderSessionRef rawSession = s->session;
                BOOL gotSlot = NO;
                while (!atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
                    if (dispatch_semaphore_wait(s->emitSlots, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) == 0) {
                        gotSlot = YES;
                        break;
                    }
                }
                if (!gotSlot) {
                    av_frame_free(&outFrame);
                    if (atts) CFRelease(atts);
                    /* Retire fref as dropped on emitQueue so VTDecompressionSessionWaitForAsynchronousFrames never hangs. */
                    xevdec_emit_ordered(dec, s, fref, noErr, infoFlags | kVTDecodeInfo_FrameDropped, NULL, NO, NO);
                    break;
                }
                VTDecoderSessionRef emitSession = xevdec_retain_session(rawSession);
                VTVideoDecoderRef decRef = xevdec_retain_dec(dec);
                dispatch_semaphore_t slotsSem = s->emitSlots;
                dispatch_semaphore_t dmaSem   = s->dmaSlots;
                dispatch_queue_t dmaWaitQ     = s->dmaWaitQueue;
                dispatch_queue_t emitQ        = s->emitQueue;
                __block AVFrame *qframe       = outFrame;

                if (s->dmaQueue && dmaSem) {
                    /* Pipelined 3-stage ZeroCopyDMA (r55):
                     *   Stage 1 (dmaQueue):     borrow pb, lock, record & vkQueueSubmit2 into 4-slot ring (NO wait, NO dma->mtx during execbuf!)
                     *   Stage 2 (dmaWaitQueue): vkWaitForFences, immediately signal dmaSem & unlock pb, attach color, free DPB AVFrame!
                     *   Stage 3 (emitQueue):    VTDecoderSessionEmitDecodedFrame (sync XPC reply never stalls dmaWaitQueue or dmaSlots!)
                     * Invariant: CVPixelBufferUnlockBaseAddress & VTDecoderSessionEmitDecodedFrame NEVER run
                     * until vkWaitForFences returns VK_SUCCESS, eliminating any risk of visual corruption. */
                    dispatch_async(s->dmaQueue, ^{
                        atomic_store_explicit(&s->dmaOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                        BOOL hasDmaJob = NO;
                        BOOL dmaDeviceLost = NO;
                        CVPixelBufferRef submittedPb = NULL;
                        XeVkDmaJob job;
                        memset(&job, 0, sizeof(job));
                        uint64_t dmaSub = 0;

                        if (!atomic_load_explicit(&s->invalidated, memory_order_acquire) &&
                            atomic_load_explicit(&s->flushGen, memory_order_acquire) == jobGen &&
                            qframe && qframe->format == AV_PIX_FMT_VULKAN) {
                            dispatch_semaphore_wait(dmaSem, DISPATCH_TIME_FOREVER);
                            if (!atomic_load_explicit(&s->invalidated, memory_order_acquire) &&
                                atomic_load_explicit(&s->flushGen, memory_order_acquire) == jobGen) {
                                hasDmaJob = xevdec_try_submit_vkdma(s, qframe, fmtSize, &submittedPb, &job, &dmaSub, &dmaDeviceLost);
                            }
                            if (!hasDmaJob) {
                                dispatch_semaphore_signal(dmaSem);
                            }
                        }

                        atomic_store_explicit(&s->dmaOwnerThread, 0, memory_order_release);

                        __block AVFrame *eframe = qframe;
                        dispatch_queue_t waitStageQ = dmaWaitQ ? dmaWaitQ : emitQ;
                        dispatch_async(waitStageQ, ^{
                            if (dmaWaitQ)
                                atomic_store_explicit(&s->dmaWaitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                            CVPixelBufferRef pb = NULL;
                            OSStatus emitStatus = noErr;
                            VTDecodeInfoFlags emitInfo = infoFlags;

                            if (hasDmaJob) {
                                uint64_t gpuT0 = 0, gpuT1 = 0;
                                bool waitOk = xevdec_vkdma_wait_frame(&s->vkdma, &job, submittedPb, &gpuT0, &gpuT1);
                                dispatch_semaphore_signal(dmaSem);
                                if (waitOk) {
                                    if (dmaSub && gpuT1 > gpuT0)
                                        nvmtl_gpu_accounting_complete((double)gpuT0 * 1e-9, (double)gpuT1 * 1e-9, gpuT1, dmaSub);
                                    CVPixelBufferUnlockBaseAddress(submittedPb, 0);
                                    if (atomic_load_explicit(&s->invalidated, memory_order_acquire) ||
                                        atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen) {
                                        CVPixelBufferRelease(submittedPb);
                                        emitInfo |= kVTDecodeInfo_FrameDropped;
                                    } else {
                                        xevdec_attach_frame_colorspace(atts, eframe, submittedPb);
                                        static const char *const kZeroCopy = "Intel-GT1-VulkanVideo-ZeroCopyDMA";
                                        atomic_store_explicit(&s->lastBackend, kZeroCopy, memory_order_release);
                                        pb = submittedPb;
                                        uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
                                        xevdec_log_frame_progress(s, n, eframe->width, eframe->height, kZeroCopy);
                                    }
                                } else {
                                    bool dmaHung = false;
                                    bool dmaLost = xevdec_vkdma_take_device_lost(&s->vkdma, &dmaHung);
                                    if (dmaLost) {
                                        const AVBufferRef *lostRef = (eframe && eframe->hw_frames_ctx)
                                            ? ((AVHWFramesContext *)eframe->hw_frames_ctx->data)->device_ref
                                            : NULL;
                                        xevdec_retire_vk_device(lostRef);
                                    }
                                    if (!dmaHung)
                                        CVPixelBufferUnlockBaseAddress(submittedPb, 0);
                                    CVPixelBufferRelease(submittedPb);
                                    if (atomic_load_explicit(&s->invalidated, memory_order_acquire) ||
                                        atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen) {
                                        emitInfo |= kVTDecodeInfo_FrameDropped;
                                    } else if (dmaLost) {
                                        emitStatus = -12909;
                                        emitInfo |= kVTDecodeInfo_FrameDropped;
                                    } else {
                                        const char *backendLabel = useVk ? "Intel-GT1-VulkanVideo-AVX2" : XEVDEC_SW_BACKEND;
                                        /* dmaWaitQueue must not contend on vkdma slots without dmaSem; use direct fallback. */
                                        pb = xevdec_frame_to_pixelbuffer_ex(s, eframe, fmtSize, atts, &backendLabel, NO);
                                        if (pb) {
                                            uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
                                            xevdec_log_frame_progress(s, n, eframe->width, eframe->height, backendLabel);
                                        } else {
                                            emitStatus = -12909;
                                            emitInfo |= kVTDecodeInfo_FrameDropped;
                                        }
                                    }
                                }
                            } else if (atomic_load_explicit(&s->invalidated, memory_order_acquire) ||
                                       atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen) {
                                emitInfo |= kVTDecodeInfo_FrameDropped;
                            } else if (dmaDeviceLost) {
                                emitStatus = -12909;
                                emitInfo |= kVTDecodeInfo_FrameDropped;
                            } else {
                                const char *backendLabel = useVk ? "Intel-GT1-VulkanVideo-AVX2" : XEVDEC_SW_BACKEND;
                                /* dmaQueue already attempted vkdma submit under dmaSem; use direct fallback here. */
                                pb = xevdec_frame_to_pixelbuffer_ex(s, eframe, fmtSize, atts, &backendLabel, NO);
                                if (pb) {
                                    uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
                                    xevdec_log_frame_progress(s, n, eframe->width, eframe->height, backendLabel);
                                } else {
                                    emitStatus = -12909;
                                    emitInfo |= kVTDecodeInfo_FrameDropped;
                                }
                            }

                            /* Release FFmpeg DPB reference & color dictionary BEFORE XPC emit so
                             * decodeQueue never stalls on DPB slots while VTDecoderXPCService waits on XPC reply. */
                            av_frame_free(&eframe);
                            if (atts) CFRelease(atts);
                            if (dmaWaitQ)
                                atomic_store_explicit(&s->dmaWaitOwnerThread, 0, memory_order_release);

                            if (dmaWaitQ) {
                                dispatch_async(emitQ, ^{
                                    CVPixelBufferRef emitPb = pb;
                                    OSStatus stOut = emitStatus;
                                    VTDecodeInfoFlags flOut = emitInfo;
                                    const BOOL isInv = atomic_load_explicit(&s->invalidated, memory_order_acquire);
                                    const BOOL isStale = (atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen);
                                    if (emitPb && (isInv || isStale)) {
                                        CVPixelBufferRelease(emitPb);
                                        emitPb = NULL;
                                        stOut = noErr;
                                        flOut = infoFlags | kVTDecodeInfo_FrameDropped;
                                    } else if (isInv || isStale) {
                                        stOut = noErr;
                                        flOut = infoFlags | kVTDecodeInfo_FrameDropped;
                                    }
                                    dispatch_semaphore_signal(slotsSem);
                                    if (emitSession &&
                                        !atomic_load_explicit(&s->sessionClosed, memory_order_acquire)) {
                                        atomic_store_explicit(&s->emitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                                        VTDecoderSessionEmitDecodedFrame(emitSession, fref, stOut, flOut, emitPb);
                                        atomic_store_explicit(&s->emitOwnerThread, 0, memory_order_release);
                                    }
                                    if (emitPb) CVPixelBufferRelease(emitPb);
                                    xevdec_release_session(emitSession);
                                    xevdec_release_dec(decRef);
                                });
                            } else {
                                dispatch_semaphore_signal(slotsSem);
                                if (emitSession && !atomic_load_explicit(&s->sessionClosed, memory_order_acquire)) {
                                    CVPixelBufferRef emitPb = pb;
                                    OSStatus stOut = emitStatus;
                                    VTDecodeInfoFlags flOut = emitInfo;
                                    const BOOL isInv = atomic_load_explicit(&s->invalidated, memory_order_acquire);
                                    const BOOL isStale = (atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen);
                                    if (isInv || isStale) {
                                        emitPb = NULL;
                                        stOut = noErr;
                                        flOut = infoFlags | kVTDecodeInfo_FrameDropped;
                                    }
                                    atomic_store_explicit(&s->emitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                                    VTDecoderSessionEmitDecodedFrame(emitSession, fref, stOut, flOut, emitPb);
                                    atomic_store_explicit(&s->emitOwnerThread, 0, memory_order_release);
                                }
                                if (pb) CVPixelBufferRelease(pb);
                                xevdec_release_session(emitSession);
                                xevdec_release_dec(decRef);
                            }
                        });
                    });
                    continue;
                }

                dispatch_async(emitQ, ^{
                    CVPixelBufferRef pb = NULL;
                    OSStatus emitStatus = noErr;
                    VTDecodeInfoFlags emitInfo = infoFlags;
                    if (atomic_load_explicit(&s->invalidated, memory_order_acquire) ||
                        atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen) {
                        emitInfo |= kVTDecodeInfo_FrameDropped;
                    } else {
                        const char *backendLabel = useVk ? "Intel-GT1-VulkanVideo-AVX2" : XEVDEC_SW_BACKEND;
                        pb = xevdec_frame_to_pixelbuffer(s, qframe, fmtSize, atts, &backendLabel);
                        if (pb) {
                            uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
                            xevdec_log_frame_progress(s, n, qframe->width, qframe->height, backendLabel);
                        } else {
                            emitStatus = -12909;
                            emitInfo |= kVTDecodeInfo_FrameDropped;
                        }
                    }
                    av_frame_free(&qframe);
                    if (atts) CFRelease(atts);
                    /* Signal emitSlots BEFORE invoking user callback via VTDecoderSessionEmitDecodedFrame
                     * so decodeQueue never blocks waiting on client callback reentrancy. Track
                     * emitOwnerThread across VTDecoderSessionEmitDecodedFrame so nested VideoToolbox
                     * decompressionQueue dispatch_sync calls cannot shadow dispatch_get_specific. */
                    dispatch_semaphore_signal(slotsSem);
                    if (emitSession && !atomic_load_explicit(&s->sessionClosed, memory_order_acquire)) {
                        CVPixelBufferRef emitPb = pb;
                        OSStatus stOut = emitStatus;
                        VTDecodeInfoFlags flOut = emitInfo;
                        const BOOL isInv = atomic_load_explicit(&s->invalidated, memory_order_acquire);
                        const BOOL isStale = (atomic_load_explicit(&s->flushGen, memory_order_acquire) != jobGen);
                        if (isInv || isStale) {
                            emitPb = NULL;
                            stOut = noErr;
                            flOut = infoFlags | kVTDecodeInfo_FrameDropped;
                        }
                        atomic_store_explicit(&s->emitOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                        VTDecoderSessionEmitDecodedFrame(emitSession, fref, stOut, flOut, emitPb);
                        atomic_store_explicit(&s->emitOwnerThread, 0, memory_order_release);
                    }
                    if (pb) CVPixelBufferRelease(pb);
                    xevdec_release_session(emitSession);
                    /* Do NOT touch `s` after xevdec_release_dec(decRef); if finalize fires directly here on
                     * emitQueue, dispatch_get_specific(&s->emitQueueTag) == s is still true. */
                    xevdec_release_dec(decRef);
                });
                continue;
            }
        }

        const char *backendLabel = s->usingVulkan ? "Intel-GT1-VulkanVideo-AVX2" : XEVDEC_SW_BACKEND;
        CVPixelBufferRef pb = xevdec_frame_to_pixelbuffer(s, s->hwFrame, fmtSize, s->colorAtts, &backendLabel);
        av_frame_unref(s->hwFrame);

        if (pb) {
            uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
            xevdec_log_frame_progress(s, n, s->width, s->height, backendLabel);
            xevdec_emit_ordered(dec, s, fref, noErr, asyncFlag, pb, (asyncFlag != 0), (asyncFlag == 0));
            CVPixelBufferRelease(pb);
        } else {
            xevdec_emit_ordered(dec, s, fref, -12909, asyncFlag | kVTDecodeInfo_FrameDropped, NULL,
                                (asyncFlag != 0), (asyncFlag == 0));
        }
    }
}

/* ---- VTVideoDecoder & CMBaseObject Callbacks ---- */
static inline XeVDecState *xevdec_state_from_base(CMBaseObjectRef obj) {
    void **st = (void **)CMBaseObjectGetDerivedStorage(obj);
    return st ? (XeVDecState *)(*st) : NULL;
}
static inline XeVDecState *xevdec_state_from_dec(VTVideoDecoderRef dec) {
    return xevdec_state_from_base(VTVideoDecoderGetCMBaseObject(dec));
}

static inline BOOL xevdec_on_decode_queue(XeVDecState *s) {
    if (!s || !s->decodeQueue) return NO;
    if (dispatch_get_specific(&s->decodeQueueTag) == s) return YES;
    return atomic_load_explicit(&s->decodeOwnerThread, memory_order_acquire) == (uintptr_t)pthread_self();
}

static inline BOOL xevdec_on_dma_queue(XeVDecState *s) {
    if (!s || !s->dmaQueue) return NO;
    if (dispatch_get_specific(&s->dmaQueueTag) == s) return YES;
    return atomic_load_explicit(&s->dmaOwnerThread, memory_order_acquire) == (uintptr_t)pthread_self();
}

static inline BOOL xevdec_on_dma_wait_queue(XeVDecState *s) {
    if (!s || !s->dmaWaitQueue) return NO;
    if (dispatch_get_specific(&s->dmaWaitQueueTag) == s) return YES;
    return atomic_load_explicit(&s->dmaWaitOwnerThread, memory_order_acquire) == (uintptr_t)pthread_self();
}

static inline BOOL xevdec_on_emit_queue(XeVDecState *s) {
    if (!s || !s->emitQueue) return NO;
    if (dispatch_get_specific(&s->emitQueueTag) == s) return YES;
    return atomic_load_explicit(&s->emitOwnerThread, memory_order_acquire) == (uintptr_t)pthread_self();
}

#ifndef XEVDEC_UNIT_TEST

/* Idempotent codec/resource close — keeps XeVDecState and mutexes alive until finalize! */
static void xevdec_close_resources_locked(XeVDecState *s) {
    if (!s) return;
    xevdec_pending_drop_all(NULL, s);
    xevdec_close_codec(s);
    xevdec_vkdma_teardown(&s->vkdma);
    if (s->mfxActive) {
        xevdec_mfx_destroy(&s->mfx);
        s->mfxActive = NO;
    }
    if (s->colorAtts) { CFRelease(s->colorAtts); s->colorAtts = NULL; }
    if (s->fmtDesc)   { CFRelease(s->fmtDesc);   s->fmtDesc = NULL; }
    s->session = NULL;
}

static void xevdec_destroy_state_final(XeVDecState *s) {
    if (!s) return;
    pthread_mutex_lock(&s->lock);
    xevdec_close_resources_locked(s);
    pthread_mutex_unlock(&s->lock);
    xevdec_vkdma_destroy(&s->vkdma);
#if !__has_feature(objc_arc)
    if (s->idleTimer)    dispatch_release(s->idleTimer);
    if (s->decodeQueue)  dispatch_release(s->decodeQueue);
    if (s->dmaQueue)     dispatch_release(s->dmaQueue);
    if (s->dmaWaitQueue) dispatch_release(s->dmaWaitQueue);
    if (s->emitQueue)    dispatch_release(s->emitQueue);
    if (s->emitSlots)    dispatch_release(s->emitSlots);
    if (s->dmaSlots)     dispatch_release(s->dmaSlots);
#endif
    s->idleTimer    = NULL;
    s->decodeQueue  = NULL;
    s->dmaQueue     = NULL;
    s->dmaWaitQueue = NULL;
    s->emitQueue    = NULL;
    s->emitSlots    = NULL;
    s->dmaSlots     = NULL;
    pthread_mutex_destroy(&s->poolLock);
    pthread_mutex_destroy(&s->lock);
    free(s);
}

static void xevdec_base_finalize(CMBaseObjectRef obj) {
    void **st = (void **)CMBaseObjectGetDerivedStorage(obj);
    if (!st || !*st) return;
    XeVDecState *s = (XeVDecState *)(*st);
    *st = NULL;
    atomic_store_explicit(&s->invalidated, YES, memory_order_release);
    atomic_store_explicit(&s->sessionClosed, YES, memory_order_release);
    atomic_fetch_add_explicit(&s->flushGen, 1, memory_order_acq_rel);
    if (s->idleTimer) dispatch_source_cancel(s->idleTimer);

    const BOOL onDecode  = xevdec_on_decode_queue(s);
    const BOOL onDma     = xevdec_on_dma_queue(s);
    const BOOL onDmaWait = xevdec_on_dma_wait_queue(s);
    const BOOL onEmit    = xevdec_on_emit_queue(s);

    if (!onDecode && !onDma && !onDmaWait && !onEmit) {
        if (s->decodeQueue)  dispatch_sync(s->decodeQueue, ^{});
        if (s->dmaQueue)     dispatch_sync(s->dmaQueue, ^{});
        if (s->dmaWaitQueue) dispatch_sync(s->dmaWaitQueue, ^{});
        if (s->emitQueue)    dispatch_sync(s->emitQueue, ^{});
        xevdec_destroy_state_final(s);
        return;
    }

    /* Finalize triggered synchronously on decodeQueue/dmaQueue/dmaWaitQueue/emitQueue: defer final destruction
     * asynchronously across the pipeline order (decode -> dma -> dmaWait -> emit) to avoid dispatch_sync SIGILL. */
    dispatch_queue_t decQ     = s->decodeQueue;
    dispatch_queue_t dmaQ     = s->dmaQueue;
    dispatch_queue_t dmaWaitQ = s->dmaWaitQueue;
    dispatch_queue_t emitQ    = s->emitQueue;
    void (^runDestroy)(void) = ^{
        xevdec_destroy_state_final(s);
    };
    void (^drainEmit)(void) = ^{
        if (emitQ) dispatch_async(emitQ, runDestroy);
        else runDestroy();
    };
    void (^drainDmaWait)(void) = ^{
        if (dmaWaitQ) dispatch_async(dmaWaitQ, drainEmit);
        else drainEmit();
    };
    void (^drainDmaThenWait)(void) = ^{
        if (dmaQ) dispatch_async(dmaQ, drainDmaWait);
        else drainDmaWait();
    };
    if (decQ) dispatch_async(decQ, drainDmaThenWait);
    else drainDmaThenWait();
}

static OSStatus xevdec_base_invalidate(CMBaseObjectRef obj) {
    XeVDecState *s = xevdec_state_from_base(obj);
    if (!s) return noErr;
    atomic_store_explicit(&s->invalidated, YES, memory_order_release);
    atomic_fetch_add_explicit(&s->flushGen, 1, memory_order_acq_rel);
    if (s->idleTimer) dispatch_source_cancel(s->idleTimer);

    /* Never free(s) or destroy mutexes in invalidate: VTVideoDecoderRef is still alive and
     * concurrent copyProperty/decodeFrame/finishDelayedFrames may still dereference s. */
    const BOOL onDecode  = xevdec_on_decode_queue(s);
    const BOOL onDma     = xevdec_on_dma_queue(s);
    const BOOL onDmaWait = xevdec_on_dma_wait_queue(s);
    const BOOL onEmit    = xevdec_on_emit_queue(s);

    if (!onDecode && !onDma && !onDmaWait && !onEmit) {
        if (s->decodeQueue)  dispatch_sync(s->decodeQueue, ^{});
        if (s->dmaQueue)     dispatch_sync(s->dmaQueue, ^{});
        if (s->dmaWaitQueue) dispatch_sync(s->dmaWaitQueue, ^{});
        if (s->emitQueue)    dispatch_sync(s->emitQueue, ^{});
        /* Drop any frames still buffered in s->pending[] onto emitQueue and drain emitQueue
         * BEFORE closing sessionClosed so VTDecompressionSessionWaitForAsynchronousFrames
         * inside VTDecompressionSessionInvalidate never hangs on un-emitted frameRefs! */
        void (^dropPendingBlock)(void) = ^{
            pthread_mutex_lock(&s->lock);
            xevdec_pending_drop_all((VTVideoDecoderRef)obj, s);
            pthread_mutex_unlock(&s->lock);
        };
        if (s->decodeQueue) dispatch_sync(s->decodeQueue, dropPendingBlock);
        else dropPendingBlock();
        if (s->emitQueue) dispatch_sync(s->emitQueue, ^{});
        atomic_store_explicit(&s->sessionClosed, YES, memory_order_release);
        void (^closeBlock)(void) = ^{
            pthread_mutex_lock(&s->lock);
            xevdec_close_resources_locked(s);
            pthread_mutex_unlock(&s->lock);
        };
        if (s->decodeQueue) dispatch_sync(s->decodeQueue, closeBlock);
        else closeBlock();
        return noErr;
    }

    /* Re-entrant invalidate from emitQueue/dmaWaitQueue/dmaQueue/decodeQueue callback:
     * Seal sessionClosed immediately so no queued emitQueue block invokes VTDecoderSessionEmitDecodedFrame
     * after re-entrant invalidate() returns, then drain & close asynchronously. */
    atomic_store_explicit(&s->sessionClosed, YES, memory_order_release);
    CFRetain(obj);
    dispatch_queue_t decQ     = s->decodeQueue;
    dispatch_queue_t dmaQ     = s->dmaQueue;
    dispatch_queue_t dmaWaitQ = s->dmaWaitQueue;
    dispatch_queue_t emitQ    = s->emitQueue;
    void (^finishClose)(void) = ^{
        pthread_mutex_lock(&s->lock);
        xevdec_close_resources_locked(s);
        pthread_mutex_unlock(&s->lock);
        CFRelease(obj);
    };
    void (^drainEmitThenClose)(void) = ^{
        if (emitQ) {
            dispatch_async(emitQ, ^{
                if (decQ) dispatch_async(decQ, finishClose);
                else finishClose();
            });
        } else if (decQ) {
            dispatch_async(decQ, finishClose);
        } else {
            finishClose();
        }
    };
    void (^drainDmaWait)(void) = ^{
        if (dmaWaitQ) dispatch_async(dmaWaitQ, drainEmitThenClose);
        else drainEmitThenClose();
    };
    void (^drainDma)(void) = ^{
        if (dmaQ) dispatch_async(dmaQ, drainDmaWait);
        else drainDmaWait();
    };
    if (decQ) dispatch_async(decQ, drainDma);
    else drainDma();
    return noErr;
}

static CFStringRef xevdec_base_copy_desc(CMBaseObjectRef obj) {
    return CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("<XeVDec %p>"), obj);
}

static OSStatus xevdec_base_copy_prop(CMBaseObjectRef obj, CFStringRef key, CFAllocatorRef alloc, void *valOut) {
    XeVDecState *s = xevdec_state_from_base(obj);
    if (!s || !key || !valOut) return -12903;
    CFTypeRef *out = (CFTypeRef *)valOut;
    if (CFEqual(key, kVTDecompressionPropertyKey_RealTime)) {
        *out = CFRetain(s->realTime ? kCFBooleanTrue : kCFBooleanFalse);
        return noErr;
    }
    if (CFEqual(key, kVTDecompressionPropertyKey_ThreadCount)) {
        *out = CFNumberCreate(alloc, kCFNumberSInt32Type, &s->threadCount);
        return noErr;
    }
    if (CFEqual(key, CFSTR("EnableVideoToolboxQoS"))) {
        *out = CFRetain(kCFBooleanTrue);
        return noErr;
    }
    if (CFEqual(key, CFSTR("UsingHardwareAcceleratedVideoDecoder"))) {
        const char *backend = atomic_load(&s->lastBackend);
        *out = CFRetain((backend ? strcmp(backend, XEVDEC_SW_BACKEND) != 0 : (s->mfxActive || xevdec_codec_uses_vulkan(s->avCodecId))) ? kCFBooleanTrue : kCFBooleanFalse);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecDirectDMACount"))) {
        XeVkDmaStats st;
        xevdec_vkdma_get_stats(&s->vkdma, &st);
        int64_t v = (int64_t)st.directDmaFrames;
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecSoftwareCount"))) {
        int64_t v = (int64_t)atomic_load(&s->softwareFrames);
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecFallbackCount"))) {
        int64_t v = (int64_t)atomic_load_explicit(&s->fallbackFrames, memory_order_relaxed);
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecCacheHits"))) {
        XeVkDmaStats st;
        xevdec_vkdma_get_stats(&s->vkdma, &st);
        int64_t v = (int64_t)st.cacheHits;
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecCacheMisses"))) {
        XeVkDmaStats st;
        xevdec_vkdma_get_stats(&s->vkdma, &st);
        int64_t v = (int64_t)st.cacheMisses;
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecCacheEvictions"))) {
        XeVkDmaStats st;
        xevdec_vkdma_get_stats(&s->vkdma, &st);
        int64_t v = (int64_t)st.cacheEvictions;
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecCacheCount"))) {
        XeVkDmaStats st;
        xevdec_vkdma_get_stats(&s->vkdma, &st);
        int64_t v = (int64_t)st.cacheCount;
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecCacheBytes"))) {
        XeVkDmaStats st;
        xevdec_vkdma_get_stats(&s->vkdma, &st);
        int64_t v = (int64_t)st.cacheBytes;
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecLastBackend"))) {
        const char *lbl = atomic_load_explicit(&s->lastBackend, memory_order_acquire);
        *out = CFStringCreateWithCString(alloc, lbl ? lbl : "none", kCFStringEncodingUTF8);
        return noErr;
    }
    if (CFEqual(key, CFSTR("XeVDecMfxCount"))) {
        XeMfxHwStats st;
        xevdec_mfx_get_stats(&s->mfx, &st);
        int64_t v = (int64_t)(st.jpegFrames + st.mpeg2Frames);
        *out = CFNumberCreate(alloc, kCFNumberSInt64Type, &v);
        return noErr;
    }
    return -12900; /* kVTPropertyNotSupportedErr */
}

static OSStatus xevdec_base_set_prop(CMBaseObjectRef obj, CFStringRef key, CFTypeRef val) {
    XeVDecState *s = xevdec_state_from_base(obj);
    if (!s || !key) return -12903;
    if (CFEqual(key, kVTDecompressionPropertyKey_RealTime)) {
        if (val && CFGetTypeID(val) == CFBooleanGetTypeID())
            s->realTime = CFBooleanGetValue((CFBooleanRef)val);
        return noErr;
    }
    if (CFEqual(key, kVTDecompressionPropertyKey_ThreadCount)) {
        if (val && CFGetTypeID(val) == CFNumberGetTypeID())
            CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &s->threadCount);
        return noErr;
    }
    if (CFEqual(key, CFSTR("RequireHardwareAcceleratedVideoDecoder"))) {
        if (!val || CFGetTypeID(val) != CFBooleanGetTypeID()) return kVTParameterErr;
        atomic_store(&s->requireHardware, CFBooleanGetValue(val));
        return noErr;
    }
    /* Accept optional hints quietly so callers (Chrome / WebRTC / AVFoundation) never fail session setup */
    if (CFEqual(key, kVTDecompressionPropertyKey_FieldMode) ||
        CFEqual(key, kVTDecompressionPropertyKey_OnlyTheseFrames) ||
        CFEqual(key, kVTDecompressionPropertyKey_SuggestedQualityOfServiceTiers) ||
        CFEqual(key, kVTDecompressionPropertyKey_ReducedFrameDelivery) ||
        CFEqual(key, CFSTR("Usage")) ||
        CFEqual(key, CFSTR("DecoderUsage")) ||
        CFEqual(key, CFSTR("ThrottleForBackground")) ||
        CFEqual(key, CFSTR("EnableHardwareAcceleratedVideoDecoder"))) {
        return noErr;
    }
    return -12900;
}

static OSStatus xevdec_vt_start_session(VTVideoDecoderRef dec, VTDecoderSessionRef session, CMVideoFormatDescriptionRef fmt) {
    XeVDecState *s = xevdec_state_from_dec(dec);
    if (!s || !session || !fmt || atomic_load_explicit(&s->invalidated, memory_order_acquire)) return -12903;
    __block OSStatus st = -12903;
    void (^openBlock)(void) = ^{
        pthread_mutex_lock(&s->lock);
        if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
            pthread_mutex_unlock(&s->lock);
            st = -12903;
            return;
        }
        s->session = session;
        CMVideoCodecType fmtType = CMFormatDescriptionGetMediaSubType(fmt);
        if ((s->avCodecId == AV_CODEC_ID_H264 && xevdec_is_h264_codec(fmtType)) ||
            (s->avCodecId == AV_CODEC_ID_HEVC && (fmtType == kCMVideoCodecType_HEVC || fmtType == 'hev1' ||
                                                  fmtType == kCMVideoCodecType_DolbyVisionHEVC || fmtType == 'dvhe')) ||
            (s->avCodecId == AV_CODEC_ID_VP9  && xevdec_is_vp9_codec(fmtType)) ||
            (s->avCodecId == AV_CODEC_ID_AV1  && (fmtType == kCMVideoCodecType_AV1  || fmtType == 'qav1'))) {
            s->codecType = fmtType;
        }
        if (s->fmtDesc) CFRelease(s->fmtDesc);
        s->fmtDesc = (CMVideoFormatDescriptionRef)CFRetain(fmt);
        xevdec_rebuild_color_atts(s);
        st = xevdec_open_codec(s, fmt);
        if (st == noErr) {
            char fcc[5];
            xevdec_fourcc_str(s->codecType, fcc);
            os_log(OS_LOG_DEFAULT,
                   "XeVDec: %{public}s session start (codec=%{public}s, %dx%d, syncDrops=%llu, errFlushes=%llu, resets=%llu)",
                   getprogname() ?: "?", fcc, s->width, s->height,
                   (unsigned long long)atomic_load_explicit(&s->syncDrops, memory_order_relaxed),
                   (unsigned long long)atomic_load_explicit(&s->errFlushes, memory_order_relaxed),
                   (unsigned long long)atomic_load_explicit(&s->resets, memory_order_relaxed));
        }
        pthread_mutex_unlock(&s->lock);
    };
    /* Open codec on decodeQueue (QOS_CLASS_USER_INTERACTIVE) so FFmpeg slice worker pthreads inherit UI QoS. */
    if (s->decodeQueue && !xevdec_on_decode_queue(s))
        dispatch_sync(s->decodeQueue, openBlock);
    else
        openBlock();
    return st;
}
#endif /* !XEVDEC_UNIT_TEST */

/* ---- Direct Intel VDBox MFX (vcs0) Hardware Decode Paths for JPEG/MJPEG & MPEG-2 ---- */

static void xevdec_mfx_flush_mpeg2_locked(VTVideoDecoderRef dec, XeVDecState *s, VTDecodeFrameFlags flags) {
    if (!s || !s->session || !s->mfxActive || s->avCodecId != AV_CODEC_ID_MPEG2VIDEO)
        return;
    int mw = 0, mh = 0;
    if (!xevdec_mfx_mpeg2_held_dimensions(&s->mfx, &mw, &mh) || mw < 16 || mh < 16) {
        xevdec_mfx_reset_dpb(&s->mfx);
        return;
    }
    OSType wantFmt = s->fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                                  : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CVPixelBufferRef pb = xevdec_borrow_pool_buffer(s, mw, mh, wantFmt);
    if (!pb) {
        xevdec_mfx_reset_dpb(&s->mfx);
        return;
    }
    bool flushed = false;
    void *outOpaque = NULL;
    int64_t outPts = 0;
    int outW = 0, outH = 0;
    if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
        uint8_t *dstY    = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
        size_t   strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
        uint8_t *dstUV   = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
        size_t   strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
        if (dstY && dstUV &&
            xevdec_pixelbuffer_matches(pb, mw, mh, NO, (size_t)mw, (size_t)((mw + 1) / 2) * 2u)) {
            flushed = xevdec_mfx_flush_mpeg2(&s->mfx, dstY, strideY, dstUV, strideUV,
                                             &outW, &outH, &outOpaque, &outPts);
        }
        CVPixelBufferUnlockBaseAddress(pb, 0);
    }
    if (flushed) {
        VTDecompressionFrameRef fref = (VTDecompressionFrameRef)outOpaque;
        BOOL doNotOutput = (flags & kVTDecodeFrame_DoNotOutputFrame) != 0;
        if (!xevdec_pending_take(s, fref, &doNotOutput))
            fref = xevdec_pending_pop_oldest(s, &doNotOutput);
        if (fref) {
            const BOOL isAsync = (flags & kVTDecodeFrame_EnableAsynchronousDecompression) != 0;
            const VTDecodeInfoFlags asyncFlag = isAsync ? kVTDecodeInfo_Asynchronous : 0;
            if (doNotOutput) {
                xevdec_emit_ordered(dec, s, fref, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, NO, !isAsync);
            } else {
                xevdec_attach_frame_colorspace(s->colorAtts, NULL, pb);
                __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
                static const char *const kMfxMpeg2 = "Intel-GT1-VDBox-MFX-MPEG2";
                atomic_store_explicit(&s->lastBackend, kMfxMpeg2, memory_order_release);
                xevdec_emit_ordered(dec, s, fref, noErr, asyncFlag, pb, NO, !isAsync);
            }
        }
    }
    CVPixelBufferRelease(pb);
}

static BOOL xevdec_try_mfx_packet_locked(VTVideoDecoderRef dec, XeVDecState *s, const AVPacket *pkt,
                                         VTDecompressionFrameRef frameRef, VTDecodeFrameFlags flags) {
    if (!s || !s->mfxActive || !pkt || !pkt->data || pkt->size <= 0)
        return NO;

    const BOOL doNotOutput = (flags & kVTDecodeFrame_DoNotOutputFrame) != 0;
    const BOOL isAsync = (flags & kVTDecodeFrame_EnableAsynchronousDecompression) != 0;
    const VTDecodeInfoFlags infoFlags = isAsync ? kVTDecodeInfo_Asynchronous : 0;

    if (s->avCodecId == AV_CODEC_ID_MJPEG) {
        int jw = 0, jh = 0;
        bool jfull = true;
        if (!xevdec_mfx_jpeg_probe(pkt->data, (size_t)pkt->size, &jw, &jh, &jfull))
            return NO; /* Progressive SOF2 / 12-bit / unsupported MCU -> seamless libavcodec SW fallback */
        if (jw < 16 || jh < 16 || jw > (int)XEVDEC_MFX_JPEG_MAX_DIM || jh > (int)XEVDEC_MFX_JPEG_MAX_DIM)
            return NO;
        if (doNotOutput) {
            xevdec_emit_ordered(dec, s, frameRef, noErr, infoFlags | kVTDecodeInfo_FrameDropped, NULL, NO, !isAsync);
            return YES;
        }
        OSType wantFmt = jfull ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                               : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        CVPixelBufferRef pb = xevdec_borrow_pool_buffer(s, jw, jh, wantFmt);
        if (!pb) return NO;
        bool ok = false;
        if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
            uint8_t *dstY    = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
            size_t   strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
            uint8_t *dstUV   = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
            size_t   strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
            int outW = 0, outH = 0;
            bool outFull = jfull;
            if (dstY && dstUV &&
                xevdec_pixelbuffer_matches(pb, jw, jh, NO, (size_t)jw, (size_t)((jw + 1) / 2) * 2u)) {
                xevdec_gpu_accounting_ensure_open();
                uint64_t mfxSub = nvmtl_gpu_accounting_submit_stamp();
                uint64_t mfxT0 = mfxSub ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
                ok = xevdec_mfx_decode_jpeg(&s->mfx, pkt->data, (size_t)pkt->size,
                                            dstY, strideY, dstUV, strideUV,
                                            &outW, &outH, &outFull);
                if (ok && mfxSub && mfxT0) {
                    uint64_t mfxT1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                    if (mfxT1 > mfxT0)
                        nvmtl_gpu_accounting_complete((double)mfxT0 * 1e-9, (double)mfxT1 * 1e-9, mfxT1, mfxSub);
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, 0);
        }
        if (!ok) {
            CVPixelBufferRelease(pb);
            return NO;
        }
        xevdec_attach_frame_colorspace(s->colorAtts, NULL, pb);
        static const char *const kMfxJpeg = "Intel-GT1-VDBox-MFX-JPEG";
        atomic_store_explicit(&s->lastBackend, kMfxJpeg, memory_order_release);
        uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
        xevdec_log_frame_progress(s, n, jw, jh, kMfxJpeg);
        xevdec_emit_ordered(dec, s, frameRef, noErr, infoFlags, pb, NO, !isAsync);
        CVPixelBufferRelease(pb);
        return YES;
    }

    if (s->avCodecId == AV_CODEC_ID_MPEG2VIDEO) {
        if (s->mfxMpeg2Failed)
            return NO;
        int mw = 0, mh = 0;
        if (!xevdec_mfx_mpeg2_peek_dimensions(&s->mfx, pkt->data, (size_t)pkt->size, &mw, &mh)) {
            xevdec_mfx_flush_mpeg2_locked(dec, s, flags);
            xevdec_mfx_reset_dpb(&s->mfx);
            s->mfxMpeg2Failed = YES;
            return NO;
        }
        int heldW = 0, heldH = 0;
        if (xevdec_mfx_mpeg2_held_dimensions(&s->mfx, &heldW, &heldH) &&
            (heldW != mw || heldH != mh)) {
            xevdec_mfx_flush_mpeg2_locked(dec, s, flags);
        }
        OSType wantFmt = s->fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                                      : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        CVPixelBufferRef pb = xevdec_borrow_pool_buffer(s, mw, mh, wantFmt);
        if (!pb) {
            xevdec_mfx_flush_mpeg2_locked(dec, s, flags);
            xevdec_mfx_reset_dpb(&s->mfx);
            s->mfxMpeg2Failed = YES;
            return NO;
        }
        xevdec_pending_add(dec, s, frameRef, doNotOutput);
        bool ok = false, emitFrame = false;
        void *outOpaque = NULL;
        int64_t outPts = 0;
        int outW = 0, outH = 0;
        if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
            uint8_t *dstY    = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
            size_t   strideY = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
            uint8_t *dstUV   = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
            size_t   strideUV = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
            if (dstY && dstUV &&
                xevdec_pixelbuffer_matches(pb, mw, mh, NO, (size_t)mw, (size_t)((mw + 1) / 2) * 2u)) {
                xevdec_gpu_accounting_ensure_open();
                uint64_t mfxSub = nvmtl_gpu_accounting_submit_stamp();
                uint64_t mfxT0 = mfxSub ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
                ok = xevdec_mfx_decode_mpeg2_ex(&s->mfx, pkt->data, (size_t)pkt->size,
                                                frameRef, pkt->pts,
                                                dstY, strideY, dstUV, strideUV,
                                                &outW, &outH, &emitFrame, &outOpaque, &outPts);
                if (ok && mfxSub && mfxT0) {
                    uint64_t mfxT1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                    if (mfxT1 > mfxT0)
                        nvmtl_gpu_accounting_complete((double)mfxT0 * 1e-9, (double)mfxT1 * 1e-9, mfxT1, mfxSub);
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, 0);
        }
        if (!ok) {
            CVPixelBufferRelease(pb);
            (void)xevdec_pending_take(s, frameRef, NULL);
            xevdec_mfx_flush_mpeg2_locked(dec, s, flags);
            xevdec_mfx_reset_dpb(&s->mfx);
            s->mfxMpeg2Failed = YES;
            return NO;
        }
        static const char *const kMfxMpeg2 = "Intel-GT1-VDBox-MFX-MPEG2";
        atomic_store_explicit(&s->lastBackend, kMfxMpeg2, memory_order_release);
        if (emitFrame) {
            VTDecompressionFrameRef emitRef = (VTDecompressionFrameRef)outOpaque;
            BOOL emitDoNotOutput = doNotOutput;
            if (!xevdec_pending_take(s, emitRef, &emitDoNotOutput))
                emitRef = xevdec_pending_pop_oldest(s, &emitDoNotOutput);
            if (emitRef) {
                if (emitDoNotOutput) {
                    xevdec_emit_ordered(dec, s, emitRef, noErr, infoFlags | kVTDecodeInfo_FrameDropped, NULL, NO, !isAsync);
                } else {
                    xevdec_attach_frame_colorspace(s->colorAtts, NULL, pb);
                    uint64_t n = __atomic_add_fetch(&s->decodedFrames, 1, __ATOMIC_RELAXED);
                    xevdec_log_frame_progress(s, n, outW, outH, kMfxMpeg2);
                    xevdec_emit_ordered(dec, s, emitRef, noErr, infoFlags, pb, NO, !isAsync);
                }
            }
        }
        CVPixelBufferRelease(pb);
        return YES;
    }

    return NO;
}

/* Lightweight VP9 single-frame uncompressed header probe: requires true KEY_FRAME (ft == 0),
 * NOT intra_only (which does not refresh all 8 DPB slots or reset all 4 probability contexts). */
static BOOL xevdec_vp9_frame_is_key(const uint8_t *data, size_t len) {
    if (!data || len < 2u) return NO;
    size_t bitPos = 0;
    const size_t totalBits = (len > 4u ? 4u : len) * 8u;
    #define XEVDEC_VP9_BIT() ((bitPos < totalBits) ? ((data[bitPos >> 3] >> (7u - (bitPos & 7u))) & 1u) : 0u)
    unsigned marker = (XEVDEC_VP9_BIT() << 1); bitPos++;
    marker |= XEVDEC_VP9_BIT(); bitPos++;
    if (marker != 2u) return NO;
    unsigned prof = XEVDEC_VP9_BIT(); bitPos++;
    prof |= (XEVDEC_VP9_BIT() << 1); bitPos++;
    if (prof == 3u) {
        unsigned rsv = XEVDEC_VP9_BIT(); bitPos++;
        if (rsv != 0u) return NO;
    }
    unsigned showExisting = XEVDEC_VP9_BIT(); bitPos++;
    if (showExisting) return NO;
    unsigned frameType = XEVDEC_VP9_BIT(); bitPos++; /* 0 = KEY_FRAME, 1 = INTER_FRAME */
    #undef XEVDEC_VP9_BIT
    return (frameType == 0u);
}

/* VP9 packet sync probe (V8): while awaitingSync, subframe 0 of a superframe (or single frame)
 * MUST itself be a KEY_FRAME (ft == 0), so a leading [INTER][KEY] superframe never fails on
 * subframe 0 against an empty DPB. */
static BOOL xevdec_vp9_packet_is_sync(const uint8_t *data, size_t len) {
    if (!data || len < 2u) return NO;

    const uint8_t marker = data[len - 1u];
    if ((marker & 0xE0u) == 0xC0u) {
        const size_t bytesPerSize = (size_t)(((marker >> 3) & 0x03u) + 1u);
        const size_t numFrames = (size_t)((marker & 0x07u) + 1u);
        const size_t indexSize = 2u + numFrames * bytesPerSize;
        if (len > indexSize && data[len - indexSize] == marker) {
            const size_t payloadLimit = len - indexSize;
            const uint8_t *sizeTable = data + payloadLimit + 1u;
            size_t offset = 0;
            size_t firstFrameSize = 0;
            BOOL indexValid = YES;
            for (size_t i = 0; i < numFrames; i++) {
                size_t fsz = 0;
                for (size_t b = 0; b < bytesPerSize; b++)
                    fsz |= (size_t)sizeTable[i * bytesPerSize + b] << (b * 8u);
                if (fsz == 0u || fsz > payloadLimit - offset) {
                    indexValid = NO;
                    break;
                }
                if (i == 0u) firstFrameSize = fsz;
                offset += fsz;
            }
            if (indexValid)
                return xevdec_vp9_frame_is_key(data, firstFrameSize);
        }
    }
    return xevdec_vp9_frame_is_key(data, len);
}

/* Lightweight AV1 Temporal Unit OBU probe: checks for Sequence Header & first frame's KEY_FRAME status. */
static void xevdec_av1_probe_packet(const uint8_t *data, size_t len,
                                    BOOL *outHasSeqHdr, BOOL *outHasFrame, BOOL *outFirstFrameSync) {
    if (outHasSeqHdr) *outHasSeqHdr = NO;
    if (outHasFrame) *outHasFrame = NO;
    if (outFirstFrameSync) *outFirstFrameSync = NO;
    if (!data || len == 0u) return;

    BOOL reducedStill = NO;
    BOOL seenFrame = NO;
    size_t pos = 0;
    while (pos < len) {
        uint8_t hdr = data[pos++];
        if (hdr & 0x80u) break; /* forbidden bit */
        uint8_t obuType = (hdr >> 3) & 0x0Fu;
        BOOL hasExt = (hdr & 0x04u) != 0u;
        BOOL hasSize = (hdr & 0x02u) != 0u;
        if (hasExt) {
            if (pos >= len) break;
            pos++;
        }
        size_t payloadSize = 0;
        if (hasSize) {
            uint64_t sz = 0;
            BOOL ok = NO;
            for (int b = 0; b < 8 && pos < len; b++) {
                uint8_t v = data[pos++];
                sz |= (uint64_t)(v & 0x7Fu) << (b * 7);
                if ((v & 0x80u) == 0u) { ok = YES; break; }
            }
            if (!ok || sz > len - pos) break;
            payloadSize = (size_t)sz;
        } else {
            payloadSize = len - pos;
        }
        const uint8_t *payload = data + pos;
        if (obuType == 1u /* AV1_OBU_SEQUENCE_HEADER */) {
            if (outHasSeqHdr) *outHasSeqHdr = YES;
            if (payloadSize >= 1u && ((payload[0] >> 3) & 1u) != 0u)
                reducedStill = YES;
        } else if ((obuType == 3u /* AV1_OBU_FRAME_HEADER */ || obuType == 6u /* AV1_OBU_FRAME */) && !seenFrame) {
            seenFrame = YES;
            if (outHasFrame) *outHasFrame = YES;
            if (reducedStill) {
                if (outFirstFrameSync) *outFirstFrameSync = YES;
            } else if (payloadSize >= 1u) {
                uint8_t sef = (payload[0] >> 7) & 1u;
                uint8_t ft  = (payload[0] >> 5) & 3u;
                uint8_t showFrame = (payload[0] >> 4) & 1u;
                /* Require displayed AV1_FRAME_KEY (ft == 0 && show_frame == 1), NOT intra_only (ft == 2)
                 * or hidden KEY_FRAME (show_frame == 0, which does not imply refresh_frame_flags == 0xFF). */
                if (outFirstFrameSync)
                    *outFirstFrameSync = (!sef && ft == 0u && showFrame != 0u);
            }
        }
        pos += payloadSize;
    }
}

typedef struct {
    BOOL parsed;
    BOOL hasSyncVcl;      /* H.264 IDR (5); HEVC IRAP (16..21) */
    BOOL hasNonSyncVcl;   /* H.264 non-IDR VCL (1..4); HEVC non-IRAP VCL (0..15, 22..31) */
    BOOL hasParamOrSei;   /* H.264 SEI/SPS/PPS (6,7,8); HEVC VPS/SPS/PPS/PREFIX_SEI (32,33,34,39) */
    BOOL recoveryPoint;   /* H.264 recovery point SEI with recovery_frame_cnt 0 */
} XeVDecH26xProbe;

// An SEI NAL with a recovery point of zero frames: decoding starts exactly there (open-GOP I frame).
static BOOL xevdec_h264_sei_recovers_now(const uint8_t *nal, size_t n) {
    size_t i = 1;
    while (i + 2 < n) {                                // payload type, size, at least one byte
        uint32_t type = 0, size = 0;
        while (i < n && nal[i] == 0xffu) { type += 255; i++; }
        if (i < n) type += nal[i++];
        while (i < n && nal[i] == 0xffu) { size += 255; i++; }
        if (i < n) size += nal[i++];
        if (type == 6u) return size && i < n && (nal[i] & 0x80u);   // recovery_frame_cnt ue(v) == 0
        if (size > n - i) break;
        i += size;
    }
    return NO;
}

static inline void xevdec_h26x_classify_nal(enum AVCodecID codecId, const uint8_t *nal, size_t n, XeVDecH26xProbe *out) {
    const uint8_t nal0 = nal[0];
    if (codecId == AV_CODEC_ID_H264) {
        uint8_t t = nal0 & 0x1Fu;
        if (t == 5u) {
            out->hasSyncVcl = YES;
        } else if (t >= 1u && t <= 4u) {
            out->hasNonSyncVcl = YES;
        } else if (t == 6u || t == 7u || t == 8u) {
            out->hasParamOrSei = YES;
            if (t == 6u && xevdec_h264_sei_recovers_now(nal, n)) out->recoveryPoint = YES;
        }
    } else if (codecId == AV_CODEC_ID_HEVC) {
        uint8_t t = (nal0 >> 1) & 0x3Fu;
        if (t >= 16u && t <= 21u) {
            out->hasSyncVcl = YES;
        } else if (t <= 15u || (t >= 22u && t <= 31u)) {
            out->hasNonSyncVcl = YES;
        } else if (t == 32u || t == 33u || t == 34u || t == 39u) {
            out->hasParamOrSei = YES;
        }
    }
}

static XeVDecH26xProbe xevdec_h26x_probe_packet(enum AVCodecID codecId, uint8_t nalLenSize,
                                                const uint8_t *data, size_t len) {
    XeVDecH26xProbe res;
    memset(&res, 0, sizeof(res));
    if (!data || len == 0u) return res;

    if (nalLenSize >= 1u && nalLenSize <= 4u) {
        XeVDecH26xProbe framed;
        memset(&framed, 0, sizeof(framed));
        size_t pos = 0;
        BOOL framedOk = NO;
        while (pos + nalLenSize <= len) {
            uint32_t nlen = 0;
            for (uint8_t i = 0; i < nalLenSize; i++)
                nlen = (nlen << 8) | (uint32_t)data[pos + i];
            pos += nalLenSize;
            if (nlen == 0u || nlen > len - pos) {
                framedOk = NO;
                break;
            }
            framedOk = YES;
            xevdec_h26x_classify_nal(codecId, data + pos, nlen, &framed);
            pos += nlen;
        }
        if (framedOk && pos == len) {
            framed.parsed = YES;
            return framed;
        }
    }

    /* Annex-B fallback scan */
    for (size_t i = 0; i + 3u < len; i++) {
        if (data[i] == 0u && data[i + 1u] == 0u) {
            size_t sc = 0;
            if (data[i + 2u] == 1u) sc = 3u;
            else if (i + 4u < len && data[i + 2u] == 0u && data[i + 3u] == 1u) sc = 4u;
            if (sc > 0u && i + sc < len) {
                res.parsed = YES;
                xevdec_h26x_classify_nal(codecId, data + i + sc, len - i - sc, &res);
                i += sc - 1u;
            }
        }
    }
    return res;
}

static void xevdec_perform_reset_locked(VTVideoDecoderRef dec, XeVDecState *s) {
    /* P1-1 & P1-2: Bump flushGen, drain dmaQueue + dmaWaitQueue so all pre-reset in-flight
     * frames have already enqueued onto emitQueue, flush unpinned userptr LRU + fallback pool,
     * and emit pending drops strictly in-order through emitQueue. */
    atomic_fetch_add_explicit(&s->flushGen, 1, memory_order_acq_rel);
    if ((s->dmaQueue && !xevdec_on_dma_queue(s)) ||
        (s->dmaWaitQueue && !xevdec_on_dma_wait_queue(s))) {
        pthread_mutex_unlock(&s->lock);
        if (s->dmaQueue && !xevdec_on_dma_queue(s))
            dispatch_sync(s->dmaQueue, ^{});
        if (s->dmaWaitQueue && !xevdec_on_dma_wait_queue(s))
            dispatch_sync(s->dmaWaitQueue, ^{});
        pthread_mutex_lock(&s->lock);
        if (!s->avctx || !s->session || atomic_load_explicit(&s->invalidated, memory_order_acquire))
            return;
    }
    xevdec_vkdma_flush_cache(&s->vkdma);
    xevdec_flush_fallback_pool(s);
    if (s->mfxActive) {
        xevdec_mfx_reset_dpb(&s->mfx);
        s->mfxMpeg2Failed = NO;
    }
    xevdec_release_pictures(s);
    if (avcodec_is_open(s->avctx)) avcodec_flush_buffers(s->avctx);
    xevdec_pending_drop_all(dec, s);
    s->awaitingSync = (s->avCodecId != AV_CODEC_ID_MJPEG);
    atomic_fetch_add_explicit(&s->resets, 1, memory_order_relaxed);
}

#ifdef XEV_NATIVE
/* Decodes one MPEG-2/JPEG packet with Apple's software decoder. Asking for no hardware acceleration keeps
 * VideoToolbox from choosing this plugin again. Returns a pool buffer, or NULL. */
static CVPixelBufferRef xevdec_apple_sw_decode(XeVDecState *s, const AVPacket *pkt) {
    const OSType fmt = s->fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                                    : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if (!s->appleSw) {
        NSDictionary *spec = @{ (__bridge NSString *)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @NO };
        NSDictionary *want = @{ (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(fmt) };
        if (VTDecompressionSessionCreate(NULL, s->fmtDesc, (__bridge CFDictionaryRef)spec, (__bridge CFDictionaryRef)want,
                                         NULL, &s->appleSw) != noErr) {
            s->appleSw = NULL;
            return NULL;
        }
    }
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef sample = NULL;
    const size_t size = (size_t)pkt->size;
    __block CVPixelBufferRef src = NULL;
    if (CMBlockBufferCreateWithMemoryBlock(NULL, pkt->data, size, kCFAllocatorNull, NULL, 0, size, 0, &block) == noErr &&
        CMSampleBufferCreateReady(NULL, block, s->fmtDesc, 1, 0, NULL, 1, &size, &sample) == noErr) {
        VTDecompressionSessionDecodeFrameWithOutputHandler(s->appleSw, sample, 0, NULL,
            ^(OSStatus st, VTDecodeInfoFlags info, CVImageBufferRef img, CMTime pts, CMTime dur) {
                if (st == noErr && img && !src) src = CVPixelBufferRetain(img);
            });
    }
    if (sample) CFRelease(sample);
    if (block) CFRelease(block);
    if (!src) return NULL;

    const int w = (int)CVPixelBufferGetWidth(src), h = (int)CVPixelBufferGetHeight(src);
    CVPixelBufferRef pb = CVPixelBufferGetPixelFormatType(src) == fmt ? xevdec_borrow_pool_buffer(s, w, h, fmt) : NULL;
    BOOL ok = NO;
    if (pb && CVPixelBufferLockBaseAddress(src, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
        if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
            if (xevdec_pixelbuffer_matches(pb, w, h, NO, (size_t)w, (size_t)((w + 1) / 2) * 2u)) {
                xevdec_copy_nv12_planes(CVPixelBufferGetBaseAddressOfPlane(pb, 0), CVPixelBufferGetBytesPerRowOfPlane(pb, 0),
                                        CVPixelBufferGetBaseAddressOfPlane(pb, 1), CVPixelBufferGetBytesPerRowOfPlane(pb, 1),
                                        CVPixelBufferGetBaseAddressOfPlane(src, 0), CVPixelBufferGetBytesPerRowOfPlane(src, 0),
                                        CVPixelBufferGetBaseAddressOfPlane(src, 1), CVPixelBufferGetBytesPerRowOfPlane(src, 1), w, h);
                ok = YES;
            }
            CVPixelBufferUnlockBaseAddress(pb, 0);
        }
        CVPixelBufferUnlockBaseAddress(src, kCVPixelBufferLock_ReadOnly);
    }
    CVPixelBufferRelease(src);
    if (!ok && pb) { CVPixelBufferRelease(pb); pb = NULL; }
    return pb;
}
#endif

/* kVTDecodeFrame_EnableTemporalProcessing allows a decoder to keep pictures back, it does not ask for display order: Apple's software
 * H.264 and HEVC decoders answer every packet at once, in decode order, with the flag or without. Callers depend on that.
 * WebKit's decompression session sets the flag, sends one packet and sends the next only after the answer, so a picture held
 * back for display order stopped MediaSource video with B frames for good. Callers sort by time stamp themselves. */
static VTDecodeFrameFlags xevdec_output_flags(enum AVCodecID codec, VTDecodeFrameFlags flags) {
    if (codec == AV_CODEC_ID_H264 || codec == AV_CODEC_ID_HEVC)
        flags &= ~(VTDecodeFrameFlags)kVTDecodeFrame_EnableTemporalProcessing;
    return flags;
}

static void xevdec_process_packet_locked(VTVideoDecoderRef dec, XeVDecState *s, AVPacket *pkt, VTDecompressionFrameRef frameRef,
                                         CMFormatDescriptionRef curFmt, BOOL doReset, BOOL sampleNotSync,
                                         BOOL samplePartialSync, VTDecodeFrameFlags flags) {
    const BOOL isAsync = (flags & kVTDecodeFrame_EnableAsynchronousDecompression) != 0;
    const VTDecodeInfoFlags asyncFlag = isAsync ? kVTDecodeInfo_Asynchronous : 0;

    if (!s->avctx || !s->session || atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        if (s->session && frameRef && !atomic_load_explicit(&s->sessionClosed, memory_order_acquire))
            xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
        return;
    }

    if (curFmt && s->fmtDesc && curFmt != s->fmtDesc && !CMFormatDescriptionEqual(curFmt, s->fmtDesc)) {
        if (xevdec_format_requires_reopen(s, curFmt)) {
            if (s->avCodecId == AV_CODEC_ID_MPEG2VIDEO && s->mfxActive)
                xevdec_mfx_flush_mpeg2_locked(dec, s, flags);
            if (avcodec_is_open(s->avctx)) {
                avcodec_send_packet(s->avctx, NULL);
                xevdec_drain_available(dec, s, flags | kVTDecodeFrame_EnableTemporalProcessing, NULL, NULL, NULL);
            }
            if ((s->dmaQueue && !xevdec_on_dma_queue(s)) ||
                (s->dmaWaitQueue && !xevdec_on_dma_wait_queue(s)) ||
                (s->emitQueue && !xevdec_on_emit_queue(s))) {
                pthread_mutex_unlock(&s->lock);
                if (s->dmaQueue && !xevdec_on_dma_queue(s))
                    dispatch_sync(s->dmaQueue, ^{});
                if (s->dmaWaitQueue && !xevdec_on_dma_wait_queue(s))
                    dispatch_sync(s->dmaWaitQueue, ^{});
                if (s->emitQueue && !xevdec_on_emit_queue(s))
                    dispatch_sync(s->emitQueue, ^{});
                pthread_mutex_lock(&s->lock);
                if (!s->session || atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
                    if (s->session && frameRef && !atomic_load_explicit(&s->sessionClosed, memory_order_acquire))
                        xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
                    return;
                }
            }
            xevdec_pending_drop_all(dec, s);
            CFRelease(s->fmtDesc);
            s->fmtDesc = (CMVideoFormatDescriptionRef)CFRetain(curFmt);
            xevdec_rebuild_color_atts(s);
            OSStatus reSt = xevdec_open_codec(s, s->fmtDesc);
            if (reSt != noErr) {
                if (s->session && frameRef)
                    xevdec_emit_ordered(dec, s, frameRef, reSt, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, NO, !isAsync);
                return;
            }
        } else {
            CFRelease(s->fmtDesc);
            s->fmtDesc = (CMVideoFormatDescriptionRef)CFRetain(curFmt);
            xevdec_rebuild_color_atts(s);
            int32_t curBitDepth = 8;
            BOOL curChroma420 = YES;
            BOOL curFullRange = NO;
            xevdec_fmt_probe_layout(s->codecType, s->avCodecId, curFmt,
                                    &curBitDepth, &curChroma420, &curFullRange);
            s->fullRange = curFullRange;
            if (curBitDepth <= 8 && s->avctx &&
                (s->avctx->sw_pix_fmt == AV_PIX_FMT_P010LE || s->avctx->sw_pix_fmt == AV_PIX_FMT_YUV420P10LE ||
                 s->avctx->pix_fmt == AV_PIX_FMT_P010LE || s->avctx->pix_fmt == AV_PIX_FMT_YUV420P10LE)) {
                curBitDepth = 10;
            }
            atomic_store_explicit(&s->activeFullRange, curFullRange, memory_order_release);
            atomic_store_explicit(&s->activeBitDepth, curBitDepth, memory_order_release);
        }
    }

    if (doReset) {
        xevdec_perform_reset_locked(dec, s);
        if (!s->avctx || !s->session || atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
            if (s->session && frameRef && !atomic_load_explicit(&s->sessionClosed, memory_order_acquire))
                xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
            return;
        }
    }

    /* V6: Classify H.264/HEVC parameter/SEI-only packets (0 VCL slices) regardless of awaitingSync,
     * so mid-stream standalone SPS/PPS/VPS/SEI packets never trigger false DPB flushes or strand frameRef. */
    XeVDecH26xProbe h26xProbe;
    memset(&h26xProbe, 0, sizeof(h26xProbe));
    BOOL isParamOnlyPacket = NO;
    if (s->avCodecId == AV_CODEC_ID_H264 || s->avCodecId == AV_CODEC_ID_HEVC) {
        h26xProbe = xevdec_h26x_probe_packet(s->avCodecId, s->nalLengthSize,
                                             pkt->data, (size_t)pkt->size);
        if (h26xProbe.parsed && !h26xProbe.hasSyncVcl && !h26xProbe.hasNonSyncVcl && h26xProbe.hasParamOrSei)
            isParamOnlyPacket = YES;
    }

    /* Leading non-sync / pre-keyframe gating after startSession, reopen, doReset, or mid-stream error
     * recovery so inter-frames are never fed into an empty/stale DPB before a clean KEY/IDR/IRAP frame. */
    const BOOL wasAwaitingSync = s->awaitingSync;
    BOOL packetCanClearSync = YES;
    if (s->awaitingSync && s->avCodecId != AV_CODEC_ID_MJPEG) {
        if (s->avCodecId == AV_CODEC_ID_VP9) {
            BOOL vp9Sync = xevdec_vp9_packet_is_sync(pkt->data, (size_t)pkt->size);
            if (!vp9Sync) {
                atomic_fetch_add_explicit(&s->syncDrops, 1, memory_order_relaxed);
                xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
                return;
            }
            packetCanClearSync = YES;
        } else if (s->avCodecId == AV_CODEC_ID_AV1) {
            BOOL av1Seq = NO, av1HasFrame = NO, av1Sync = NO;
            xevdec_av1_probe_packet(pkt->data, (size_t)pkt->size, &av1Seq, &av1HasFrame, &av1Sync);
            if ((av1HasFrame && !av1Sync) || (!av1HasFrame && !av1Seq)) {
                atomic_fetch_add_explicit(&s->syncDrops, 1, memory_order_relaxed);
                xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
                return;
            }
            packetCanClearSync = (av1HasFrame && av1Sync);
        } else if (s->avCodecId == AV_CODEC_ID_H264 || s->avCodecId == AV_CODEC_ID_HEVC) {
            if (h26xProbe.hasSyncVcl || (h26xProbe.recoveryPoint && h26xProbe.hasNonSyncVcl)) {
                packetCanClearSync = YES;
            } else if (isParamOnlyPacket) {
                /* Parameter/SEI-only packet: feed to prime SPS/PPS while keeping awaitingSync = YES. */
                packetCanClearSync = NO;
            } else {
                /* Contains non-IRAP VCL slices (even with SEI/SPS/PPS) or no decodable sync/param NALUs:
                 * drop before decode regardless of whether caller omitted NotSync. */
                atomic_fetch_add_explicit(&s->syncDrops, 1, memory_order_relaxed);
                xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
                return;
            }
        } else {
            if (sampleNotSync && !samplePartialSync) {
                atomic_fetch_add_explicit(&s->syncDrops, 1, memory_order_relaxed);
                xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
                return;
            }
            packetCanClearSync = (!sampleNotSync || samplePartialSync);
        }
    }

    if (s->mfxActive) {
        if (xevdec_try_mfx_packet_locked(dec, s, pkt, frameRef, flags)) {
            if (s->awaitingSync && packetCanClearSync)
                s->awaitingSync = NO;
            return;
        }
    }

#ifdef XEV_NATIVE
    if (xevdec_codec_uses_mfx(s->avCodecId)) {
        CVPixelBufferRef pb = atomic_load(&s->requireHardware) ? NULL : xevdec_apple_sw_decode(s, pkt);
        const BOOL drop = !pb || (flags & kVTDecodeFrame_DoNotOutputFrame) != 0;
        if (pb) {
            xevdec_attach_frame_colorspace(s->colorAtts, NULL, pb);
            atomic_store_explicit(&s->lastBackend, XEVDEC_SW_BACKEND, memory_order_release);
            atomic_fetch_add_explicit(&s->softwareFrames, 1, memory_order_relaxed);
            if (packetCanClearSync)
                s->awaitingSync = NO;
        }
        xevdec_emit_ordered(dec, s, frameRef, pb ? noErr : -12909, asyncFlag | (drop ? kVTDecodeInfo_FrameDropped : 0),
                            drop ? NULL : pb, NO, !isAsync);
        if (pb) CVPixelBufferRelease(pb);
        return;
    }
#endif
    if ((atomic_load(&s->requireHardware) && !s->avctx->hw_device_ctx) ||
        (!avcodec_is_open(s->avctx) && xevdec_open_avcodec(s) != noErr)) {
        xevdec_emit_ordered(dec, s, frameRef, -12911, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
        return;
    }

    /* V6: Dedicated non-VCL parameter/SEI-only path (both pre-sync and mid-stream).
     * Never pushes frameRef into s->pending[] and never triggers recovery flush if the decoder
     * returns AVERROR_INVALIDDATA for a no-slice packet; always retires frameRef cleanly 1-to-1. */
    if (isParamOnlyPacket) {
        pkt->opaque = NULL;
        int paramSend = avcodec_send_packet(s->avctx, pkt);
        if (paramSend == AVERROR(EAGAIN)) {
            BOOL preDrainErr = NO;
            xevdec_drain_available(dec, s, flags, &preDrainErr, NULL, NULL);
            if (preDrainErr) {
                xevdec_pending_drop_all(dec, s);
                xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
                return;
            }
            paramSend = avcodec_send_packet(s->avctx, pkt);
        }
        if (paramSend == 0) {
            BOOL paramDrainErr = NO;
            xevdec_drain_available(dec, s, flags, &paramDrainErr, NULL, NULL);
            if (paramDrainErr)
                xevdec_pending_drop_all(dec, s);
        }
        xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
        return;
    }

    /* V9: Send packet BEFORE adding frameRef to s->pending[] so an EAGAIN pre-drain of older
     * outputs can never steal this packet's unaccepted frameRef. */
    if ((flags & kVTDecodeFrame_EnableTemporalProcessing) == 0)
        xevdec_ff_prepare_nontemporal_packet(s->avctx);
    int sendErr = avcodec_send_packet(s->avctx, pkt);
    if (sendErr == AVERROR(EAGAIN)) {
        BOOL preDrainErr = NO;
        BOOL preErrEmitted = NO;
        xevdec_drain_available(dec, s, flags, &preDrainErr, &preErrEmitted, NULL);
        if (preDrainErr) {
            OSStatus errSt = (!preErrEmitted && !wasAwaitingSync) ? -12909 : noErr;
            xevdec_emit_ordered(dec, s, frameRef, errSt, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
            xevdec_pending_drop_all(dec, s);
            return;
        }
        if ((flags & kVTDecodeFrame_EnableTemporalProcessing) == 0)
            xevdec_ff_prepare_nontemporal_packet(s->avctx);
        sendErr = avcodec_send_packet(s->avctx, pkt);
    }
    if (sendErr < 0) {
        if (sendErr != AVERROR(EAGAIN) && sendErr != AVERROR_EOF)
            xevdec_recover_decode_error_locked(s, "send_packet", sendErr, 0, wasAwaitingSync);
        OSStatus errSt = (wasAwaitingSync || sendErr == AVERROR(EAGAIN) || sendErr == AVERROR_EOF) ? noErr : -12909;
        xevdec_emit_ordered(dec, s, frameRef, errSt, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
        if (sendErr != AVERROR(EAGAIN) && sendErr != AVERROR_EOF)
            xevdec_pending_drop_all(dec, s);
        return;
    }

    const BOOL doNotOutput = (flags & kVTDecodeFrame_DoNotOutputFrame) != 0;
    xevdec_pending_add_ex(dec, s, frameRef, doNotOutput, (pkt->pts != AV_NOPTS_VALUE), pkt->pts, isAsync);

    BOOL drainErr = NO;
    BOOL errEmitted = NO;
    int drainedClean = 0;
    xevdec_drain_available(dec, s, flags, &drainErr, &errEmitted, &drainedClean);
    if (drainErr) {
        if (!errEmitted && xevdec_pending_take(s, frameRef, NULL)) {
            OSStatus errSt = wasAwaitingSync ? noErr : -12909;
            xevdec_emit_ordered(dec, s, frameRef, errSt, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
        }
        xevdec_pending_drop_all(dec, s);
        return;
    }

    /* Clear awaitingSync ONLY after both avcodec_send_packet and avcodec_receive_frame succeed cleanly. */
    if (s->awaitingSync && packetCanClearSync) {
        s->awaitingSync = NO;
        uint64_t sd = atomic_load_explicit(&s->syncDrops, memory_order_relaxed);
        uint64_t ef = atomic_load_explicit(&s->errFlushes, memory_order_relaxed);
        uint64_t rs = atomic_load_explicit(&s->resets, memory_order_relaxed);
        if (sd > 0 || ef > 0 || rs > 0) {
            uint64_t nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            if (s->lastRecoveryLogNs == 0 || nowNs - s->lastRecoveryLogNs >= 1000000000ULL) {
                s->lastRecoveryLogNs = nowNs;
                char fcc[5];
                xevdec_fourcc_str(s->codecType, fcc);
                os_log(OS_LOG_DEFAULT,
                       "XeVDec: %{public}s sync recovered (codec=%{public}s, %dx%d, syncDrops=%llu, errFlushes=%llu, resets=%llu)",
                       getprogname() ?: "?", fcc, s->width, s->height,
                       (unsigned long long)sd, (unsigned long long)ef, (unsigned long long)rs);
            }
        }
    }

#ifdef XEV_NATIVE
    /* The decoder skips the leading pictures of an open GOP after a jump to its key picture. No picture will ever answer such
     * a packet, so answer now: a caller that waits for it would stand still. */
    if ((s->avCodecId == AV_CODEC_ID_H264 || s->avCodecId == AV_CODEC_ID_HEVC) && !xevdec_packet_pictures(s->avctx) &&
        xevdec_pending_take(s, frameRef, NULL)) {
        xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
        return;
    }
#endif

    /* VP9 & AV1 with FF_THREAD_SLICE have zero DPB output reordering delay: if send_packet succeeded
     * and no picture emerged, the packet was an invisible altref/no-display frame — retire its frameRef
     * strictly in-order via emitQueue so s->pending[] & NumberOfFramesBeingDecoded never leak and
     * show_existing_frame never inherits a stale past PTS (r55/r61). */
    const BOOL isZeroReorderCodec = (s->avCodecId == AV_CODEC_ID_VP9 || s->avCodecId == AV_CODEC_ID_AV1) &&
                                    !(s->avctx->thread_type & FF_THREAD_FRAME);
    if ((((flags & (kVTDecodeFrame_EnableAsynchronousDecompression | kVTDecodeFrame_EnableTemporalProcessing)) == 0 ||
          isZeroReorderCodec ||
          (s->avctx->codec && !(s->avctx->codec->capabilities & AV_CODEC_CAP_DELAY)))) &&
        xevdec_pending_take(s, frameRef, NULL)) {
        xevdec_emit_ordered(dec, s, frameRef, noErr, asyncFlag | kVTDecodeInfo_FrameDropped, NULL, isAsync, !isAsync);
    }
}

#ifndef XEVDEC_UNIT_TEST
/* A picture normally leaves with its own packet (xevdec_output_flags). If one is still held when no packet has come for a
 * while (a stream whose picture needs a second packet), hand it out: the macOS wrapper for Dolby Vision never passes
 * FinishDelayedFrames on, so its caller would wait for ever. The DPB stays as it is. The time follows the caller: four times
 * the longest recent gap between packets, at least a quarter of a second, at most two. Runs on decodeQueue with s->lock held. */
static void xevdec_check_held_later(VTVideoDecoderRef dec, XeVDecState *s) {
    uint64_t wait = s->feedGapNs * 4u;
    if (wait < NSEC_PER_SEC / 4u) wait = NSEC_PER_SEC / 4u;
    if (wait > NSEC_PER_SEC * 2u) wait = NSEC_PER_SEC * 2u;
    const uint64_t seen = s->lastFeedNs;
    VTVideoDecoderRef decRef = xevdec_retain_dec(dec);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)wait), s->decodeQueue, ^{
        atomic_store_explicit(&s->decodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
        pthread_mutex_lock(&s->lock);
        s->heldWatch = NO;
        if (!atomic_load_explicit(&s->invalidated, memory_order_acquire) && s->nPending > 0 && s->session &&
            s->avctx && avcodec_is_open(s->avctx)) {
            if (s->lastFeedNs != seen) {
                s->heldWatch = YES;
                xevdec_check_held_later(decRef, s);
            } else {
                xevdec_drain_available(decRef, s, kVTDecodeFrame_EnableAsynchronousDecompression, NULL, NULL, NULL);
            }
        }
        pthread_mutex_unlock(&s->lock);
        atomic_store_explicit(&s->decodeOwnerThread, 0, memory_order_release);
        xevdec_release_dec(decRef);
    });
}
static void xevdec_watch_held_locked(VTVideoDecoderRef dec, XeVDecState *s) {
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    const uint64_t gap = s->lastFeedNs ? now - s->lastFeedNs : 0u, old = s->feedGapNs - s->feedGapNs / 8u;
    s->lastFeedNs = now;
    s->feedGapNs = gap > old ? gap : old;
    if (s->heldWatch || s->nPending <= 0 || !s->decodeQueue ||
        (s->avCodecId != AV_CODEC_ID_H264 && s->avCodecId != AV_CODEC_ID_HEVC))
        return;
    s->heldWatch = YES;
    xevdec_check_held_later(dec, s);
}

static OSStatus xevdec_vt_decode_frame(VTVideoDecoderRef dec, VTDecompressionFrameRef frameRef,
                                       CMSampleBufferRef sbuf, VTDecodeFrameFlags flags,
                                       VTDecodeInfoFlags *infoFlagsOut) {
    XeVDecState *s = xevdec_state_from_dec(dec);
    if (infoFlagsOut) *infoFlagsOut = 0;
    if (!s || !s->session) return -12903;
    if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        return -12903;
    }

    flags = xevdec_output_flags(s->avCodecId, flags);
    const BOOL wantAsync = (flags & kVTDecodeFrame_EnableAsynchronousDecompression) != 0 && s->decodeQueue != NULL;
    /* Inspect ResetDecoderBeforeDecoding BEFORE empty-buffer early return (matching AV1DecoderSW). */
    CFTypeRef resetAtt = CMGetAttachment(sbuf, kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding, NULL);
    BOOL doReset = (resetAtt && CFGetTypeID(resetAtt) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)resetAtt));
    BOOL sampleNotSync = NO;
    BOOL samplePartialSync = NO;
    BOOL sampleDroppable = NO;
    /* Honor per-sample DoNotDisplay / NotSync / PartialSync / DependsOnOthers attachments. */
    CFArrayRef sAtts = CMSampleBufferGetSampleAttachmentsArray(sbuf, false);
    if (sAtts && CFArrayGetCount(sAtts) > 0) {
        CFDictionaryRef d0 = (CFDictionaryRef)CFArrayGetValueAtIndex(sAtts, 0);
        if (d0 && CFGetTypeID(d0) == CFDictionaryGetTypeID()) {
            CFTypeRef dnd = CFDictionaryGetValue(d0, kCMSampleAttachmentKey_DoNotDisplay);
            if (dnd && CFGetTypeID(dnd) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)dnd))
                flags |= kVTDecodeFrame_DoNotOutputFrame;
            CFTypeRef ns = CFDictionaryGetValue(d0, kCMSampleAttachmentKey_NotSync);
            if (ns && CFGetTypeID(ns) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)ns))
                sampleNotSync = YES;
            CFTypeRef ps = CFDictionaryGetValue(d0, kCMSampleAttachmentKey_PartialSync);
            if (ps && CFGetTypeID(ps) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)ps))
                samplePartialSync = YES;
            CFTypeRef dep = CFDictionaryGetValue(d0, kCMSampleAttachmentKey_IsDependedOnByOthers);
            if (dep && CFGetTypeID(dep) == CFBooleanGetTypeID() && !CFBooleanGetValue((CFBooleanRef)dep))
                sampleDroppable = YES;
        }
    }
    /* Live YouTube / WebRTC upstream drop recovery (r75): when upstream dropped a reference frame,
     * reset DPB & await next keyframe instead of rendering 1-2s of corrupted VP9/AV1 inter-frames. */
    if (!doReset) {
        CFTypeRef dropReason = CMGetAttachment(sbuf, kCMSampleBufferAttachmentKey_DroppedFrameReason, NULL);
        if (dropReason && !sampleDroppable) {
            doReset = YES;
        }
    }

    CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sbuf);
    size_t totalLen = bb ? CMBlockBufferGetDataLength(bb) : 0;
    if (!bb || totalLen == 0) {
        if (wantAsync) {
            if (infoFlagsOut) *infoFlagsOut = kVTDecodeInfo_Asynchronous;
            VTVideoDecoderRef decRef = xevdec_retain_dec(dec);
            dispatch_async(s->decodeQueue, ^{
                if (doReset) {
                    atomic_store_explicit(&s->decodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                    pthread_mutex_lock(&s->lock);
                    if (s->avctx && s->session && !atomic_load_explicit(&s->invalidated, memory_order_acquire))
                        xevdec_perform_reset_locked(decRef, s);
                    pthread_mutex_unlock(&s->lock);
                    atomic_store_explicit(&s->decodeOwnerThread, 0, memory_order_release);
                }
                xevdec_emit_ordered(decRef, s, frameRef, noErr,
                                    kVTDecodeInfo_Asynchronous | kVTDecodeInfo_FrameDropped,
                                    NULL, YES, NO);
                xevdec_release_dec(decRef);
            });
            return noErr;
        }
        if (doReset) {
            if (xevdec_on_decode_queue(s) || xevdec_on_dma_queue(s) || xevdec_on_dma_wait_queue(s) || xevdec_on_emit_queue(s)) {
                xevdec_emit_ordered(dec, s, frameRef, -12903, kVTDecodeInfo_FrameDropped, NULL, NO, NO);
                return -12903;
            }
            if (s->decodeQueue) {
                dispatch_sync(s->decodeQueue, ^{
                    atomic_store_explicit(&s->decodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
                    if (s->dmaQueue)     dispatch_sync(s->dmaQueue, ^{});
                    if (s->dmaWaitQueue) dispatch_sync(s->dmaWaitQueue, ^{});
                    if (s->emitQueue)    dispatch_sync(s->emitQueue, ^{});
                    pthread_mutex_lock(&s->lock);
                    if (s->avctx && s->session && !atomic_load_explicit(&s->invalidated, memory_order_acquire))
                        xevdec_perform_reset_locked(dec, s);
                    pthread_mutex_unlock(&s->lock);
                    atomic_store_explicit(&s->decodeOwnerThread, 0, memory_order_release);
                });
            } else {
                if (s->dmaQueue)     dispatch_sync(s->dmaQueue, ^{});
                if (s->dmaWaitQueue) dispatch_sync(s->dmaWaitQueue, ^{});
                if (s->emitQueue)    dispatch_sync(s->emitQueue, ^{});
                pthread_mutex_lock(&s->lock);
                if (s->avctx && s->session && !atomic_load_explicit(&s->invalidated, memory_order_acquire))
                    xevdec_perform_reset_locked(dec, s);
                pthread_mutex_unlock(&s->lock);
            }
        }
        xevdec_emit_ordered(dec, s, frameRef, noErr, kVTDecodeInfo_FrameDropped, NULL, NO, YES);
        return noErr;
    }
    if (totalLen > (size_t)(INT_MAX - AV_INPUT_BUFFER_PADDING_SIZE)) {
        xevdec_emit_ordered(dec, s, frameRef, -12904, kVTDecodeInfo_FrameDropped, NULL, NO, YES);
        return -12904;
    }

    AVPacket *pkt = av_packet_alloc();
    if (!pkt || av_new_packet(pkt, (int)totalLen) < 0) {
        if (pkt) av_packet_free(&pkt);
        xevdec_emit_ordered(dec, s, frameRef, -12904, kVTDecodeInfo_FrameDropped, NULL, NO, YES);
        return -12904;
    }
    if (CMBlockBufferCopyDataBytes(bb, 0, totalLen, pkt->data) != kCMBlockBufferNoErr) {
        av_packet_free(&pkt);
        xevdec_emit_ordered(dec, s, frameRef, -12909, kVTDecodeInfo_FrameDropped, NULL, NO, YES);
        return -12909;
    }

    CMTime pts = CMSampleBufferGetPresentationTimeStamp(sbuf);
    if (CMTIME_IS_NUMERIC(pts)) pkt->pts = pts.value;
    pkt->opaque = frameRef;

    CMFormatDescriptionRef curFmt = CMSampleBufferGetFormatDescription(sbuf);

    if (wantAsync) {
        if (infoFlagsOut) *infoFlagsOut = kVTDecodeInfo_Asynchronous;
        if (curFmt) CFRetain(curFmt);
        CFRetain(dec);
        __block AVPacket *qpkt = pkt;
        dispatch_async(s->decodeQueue, ^{
            atomic_store_explicit(&s->decodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
            pthread_mutex_lock(&s->lock);
            xevdec_process_packet_locked(dec, s, qpkt, frameRef, curFmt, doReset, sampleNotSync, samplePartialSync, flags);
            xevdec_watch_held_locked(dec, s);
            pthread_mutex_unlock(&s->lock);
            atomic_store_explicit(&s->decodeOwnerThread, 0, memory_order_release);
            av_packet_free(&qpkt);
            if (curFmt) CFRelease(curFmt);
            CFRelease(dec);
        });
        return noErr;
    }

    if (xevdec_on_decode_queue(s) || xevdec_on_dma_queue(s) || xevdec_on_dma_wait_queue(s) || xevdec_on_emit_queue(s)) {
        av_packet_free(&pkt);
        xevdec_emit_ordered(dec, s, frameRef, -12903, kVTDecodeInfo_FrameDropped, NULL, NO, NO);
        return -12903;
    }

    if (s->decodeQueue) {
        dispatch_sync(s->decodeQueue, ^{
            atomic_store_explicit(&s->decodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
            if (s->dmaQueue)
                dispatch_sync(s->dmaQueue, ^{});
            if (s->dmaWaitQueue)
                dispatch_sync(s->dmaWaitQueue, ^{});
            if (s->emitQueue)
                dispatch_sync(s->emitQueue, ^{});
            pthread_mutex_lock(&s->lock);
            xevdec_process_packet_locked(dec, s, pkt, frameRef, curFmt, doReset, sampleNotSync, samplePartialSync, flags);
            xevdec_watch_held_locked(dec, s);
            pthread_mutex_unlock(&s->lock);
            atomic_store_explicit(&s->decodeOwnerThread, 0, memory_order_release);
        });
    } else {
        if (s->dmaQueue)
            dispatch_sync(s->dmaQueue, ^{});
        if (s->dmaWaitQueue)
            dispatch_sync(s->dmaWaitQueue, ^{});
        if (s->emitQueue)
            dispatch_sync(s->emitQueue, ^{});
        pthread_mutex_lock(&s->lock);
        xevdec_process_packet_locked(dec, s, pkt, frameRef, curFmt, doReset, sampleNotSync, samplePartialSync, flags);
        pthread_mutex_unlock(&s->lock);
    }
    av_packet_free(&pkt);
    return noErr;
}

static OSStatus xevdec_vt_copy_supported_props(VTVideoDecoderRef dec, CFDictionaryRef *outDict) {
    (void)dec;
    if (!outDict) return -12903;
    static CFDictionaryRef sProps = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        /* Pure CoreFoundation creation so sProps is genuinely retained under both MRC and ARC. */
        const void *rwKeys[1] = { kVTPropertyReadWriteStatusKey };
        const void *rwVals[1] = { kVTPropertyReadWriteStatus_ReadWrite };
        CFDictionaryRef rw = CFDictionaryCreate(kCFAllocatorDefault, rwKeys, rwVals, 1,
                                                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *roKeys[1] = { kVTPropertyReadWriteStatusKey };
        const void *roVals[1] = { kVTPropertyReadWriteStatus_ReadOnly };
        CFDictionaryRef ro = CFDictionaryCreate(kCFAllocatorDefault, roKeys, roVals, 1,
                                                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[18] = {
            kVTDecompressionPropertyKey_RealTime,
            kVTDecompressionPropertyKey_ThreadCount,
            CFSTR("EnableVideoToolboxQoS"),
            CFSTR("DecoderUsage"),
            CFSTR("Usage"),
            CFSTR("UsingHardwareAcceleratedVideoDecoder"),
            CFSTR("EnableHardwareAcceleratedVideoDecoder"),
            CFSTR("RequireHardwareAcceleratedVideoDecoder"),
            CFSTR("XeVDecDirectDMACount"),
            CFSTR("XeVDecFallbackCount"),
            CFSTR("XeVDecCacheHits"),
            CFSTR("XeVDecCacheMisses"),
            CFSTR("XeVDecCacheEvictions"),
            CFSTR("XeVDecCacheCount"),
            CFSTR("XeVDecCacheBytes"),
            CFSTR("XeVDecLastBackend"),
            CFSTR("XeVDecMfxCount"),
            CFSTR("XeVDecSoftwareCount"),
        };
        const void *vals[18] = { rw, rw, ro, rw, rw, ro, rw, rw, ro, ro, ro, ro, ro, ro, ro, ro, ro, ro };
        sProps = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 18,
                                    &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        if (rw) CFRelease(rw);
        if (ro) CFRelease(ro);
    });
    *outDict = (CFDictionaryRef)CFRetain(sProps);
    return noErr;
}
#endif /* !XEVDEC_UNIT_TEST */

static Boolean xevdec_vt_can_accept_fmt(VTVideoDecoderRef dec, CMFormatDescriptionRef newFmt) {
    XeVDecState *s = xevdec_state_from_dec(dec);
    if (!s || !newFmt) return false;
    if (CMFormatDescriptionGetMediaSubType(newFmt) != s->codecType) return false;
    if (xevdec_is_dovi_codec(s->codecType) && !xevdec_dovi_format_supported(newFmt)) return false;
    CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(newFmt);
    const int32_t maxDim = xevdec_max_dim_for_codec(s);
    if (dim.width < 16 || dim.height < 16 || dim.width > maxDim || dim.height > maxDim)
        return false;

    int32_t newBitDepth = 8;
    BOOL newChroma420 = YES;
    BOOL newFullRange = NO;
    xevdec_fmt_probe_layout(s->codecType, s->avCodecId, newFmt,
                            &newBitDepth, &newChroma420, &newFullRange);
    if (newBitDepth > 10 || (newBitDepth > 8 && !newChroma420) ||
        (s->avCodecId == AV_CODEC_ID_H264 && (newBitDepth > 8 || !newChroma420)))
        return false;

    const int32_t curBitDepth = atomic_load_explicit(&s->activeBitDepth, memory_order_acquire);
    if (curBitDepth > 0) {
        const BOOL curFullRange = atomic_load_explicit(&s->activeFullRange, memory_order_acquire);
        if ((newBitDepth > 8) != (curBitDepth > 8) || newFullRange != curFullRange)
            return false;
    }

    Boolean accept = true;
    pthread_mutex_lock(&s->lock);
    if (s->fmtDesc) {
        if (CMFormatDescriptionEqual(newFmt, s->fmtDesc)) {
            accept = true;
        } else if (xevdec_format_requires_reopen(s, newFmt) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_CleanAperture) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_PixelAspectRatio) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_FullRangeVideo) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_ColorPrimaries) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_TransferFunction) ||
                   !xevdec_fmt_ext_equal(s->fmtDesc, newFmt, kCMFormatDescriptionExtension_YCbCrMatrix)) {
            accept = false;
        }
    }
    pthread_mutex_unlock(&s->lock);
    return accept;
}

#ifndef XEVDEC_UNIT_TEST
static OSStatus xevdec_vt_finish_delayed(VTVideoDecoderRef dec) {
    XeVDecState *s = xevdec_state_from_dec(dec);
    if (!s) return -12903;
    if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) return noErr;
    if (xevdec_on_decode_queue(s) || xevdec_on_dma_queue(s) || xevdec_on_dma_wait_queue(s) || xevdec_on_emit_queue(s)) return noErr;
    /* NOTE: VTDecompressionSessionWaitForAsynchronousFrames ALWAYS invokes finishDelayedFrames (+0x34)
     * mid-GOP before waiting for all outstanding frameRefs to emit. Therefore finishDelayedFrames MUST
     * emit any delayed reorder frames WITHOUT calling avcodec_send_packet(NULL) or avcodec_flush_buffers()
     * on VP9/AV1/H.264/HEVC so active DPB references survive mid-stream WaitForAsynchronousFrames! */
    __block BOOL needCodecFlush = NO;
    void (^drain)(void) = ^{
        atomic_store_explicit(&s->decodeOwnerThread, (uintptr_t)pthread_self(), memory_order_release);
        pthread_mutex_lock(&s->lock);
        if (!atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
            if (s->avCodecId == AV_CODEC_ID_MPEG2VIDEO && s->mfxActive && s->session) {
                xevdec_mfx_flush_mpeg2_locked(dec, s, kVTDecodeFrame_EnableAsynchronousDecompression);
                s->awaitingSync = YES;
            } else if (s->avctx && avcodec_is_open(s->avctx) && s->session) {
                const BOOL isZeroReorder = (s->avCodecId == AV_CODEC_ID_VP9 ||
                                            s->avCodecId == AV_CODEC_ID_AV1 ||
                                            s->avCodecId == AV_CODEC_ID_MJPEG) &&
                                           !(s->avctx->thread_type & FF_THREAD_FRAME);
                if (isZeroReorder) {
                    /* Zero-reorder codecs have no buffered reorder pictures; just drain ready output. */
                    xevdec_drain_available(dec, s, kVTDecodeFrame_EnableAsynchronousDecompression |
                                                   kVTDecodeFrame_EnableTemporalProcessing, NULL, NULL, NULL);
                } else if (s->avCodecId == AV_CODEC_ID_H264 || s->avCodecId == AV_CODEC_ID_HEVC) {
                    /* Emit delayed B-frame reorder pictures via xevdec_ff_flush_nontemporal_frame while
                     * keeping SHORT_REF / LONG_REF intact in the DPB for subsequent mid-GOP frames. */
                    xevdec_drain_available(dec, s, kVTDecodeFrame_EnableAsynchronousDecompression, NULL, NULL, NULL);
                } else if (s->nPending > 0) {
                    avcodec_send_packet(s->avctx, NULL);
                    xevdec_drain_available(dec, s, kVTDecodeFrame_EnableAsynchronousDecompression |
                                                   kVTDecodeFrame_EnableTemporalProcessing, NULL, NULL, NULL);
                    needCodecFlush = YES;
                }
            }
        }
        pthread_mutex_unlock(&s->lock);
        atomic_store_explicit(&s->decodeOwnerThread, 0, memory_order_release);
    };
    if (s->decodeQueue) dispatch_sync(s->decodeQueue, drain);
    else drain();
    if (s->dmaQueue)     dispatch_sync(s->dmaQueue, ^{});
    if (s->dmaWaitQueue) dispatch_sync(s->dmaWaitQueue, ^{});
    if (s->emitQueue)    dispatch_sync(s->emitQueue, ^{});
    void (^flushCleanup)(void) = ^{
        pthread_mutex_lock(&s->lock);
        if (!atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
            if (needCodecFlush) {
                if (s->avctx && avcodec_is_open(s->avctx)) avcodec_flush_buffers(s->avctx);
                s->awaitingSync = (s->avCodecId != AV_CODEC_ID_MJPEG);
            }
            xevdec_release_pictures(s);
            if (s->nPending > 0)
                xevdec_pending_drop_all(dec, s);
            /* P1-2: Release unpinned userptr LRU & fallback pool buffers on pause/drain (does NOT touch DPB). */
            xevdec_vkdma_flush_cache(&s->vkdma);
            xevdec_flush_fallback_pool(s);
        }
        pthread_mutex_unlock(&s->lock);
    };
    if (s->decodeQueue) dispatch_sync(s->decodeQueue, flushCleanup);
    else flushCleanup();
    if (s->emitQueue) dispatch_sync(s->emitQueue, ^{});
    return noErr;
}

static const XeCMBaseClass kXeBaseClass = {
    .version = 1,
    .derivedStorageSize = sizeof(void *),
    .equal = NULL,
    .invalidate = xevdec_base_invalidate,
    .finalize = xevdec_base_finalize,
    .copyFormattingDesc = xevdec_base_copy_desc,
    .copyProperty = xevdec_base_copy_prop,
    .setProperty = xevdec_base_set_prop,
    .notificationBarrier = NULL,
    .reserved = { NULL, NULL, NULL },
};

static const XeVTVideoDecoderClass kXeVTClass = {
    .version = 3,
    .startSession = xevdec_vt_start_session,
    .decodeFrame = xevdec_vt_decode_frame,
    .copySupportedPropertyDictionary = xevdec_vt_copy_supported_props,
    .reserved0 = NULL,
    .reserved1 = NULL,
    .canAcceptFormatDescription = xevdec_vt_can_accept_fmt,
    .finishDelayedFrames = xevdec_vt_finish_delayed,
    .tileStart = NULL,
    .tileDecode = NULL,
    .tileFinish = NULL,
};

static const XeCMDerivedVTable kXeDerivedVTable = {
    .flags = 0,
    .baseClass = &kXeBaseClass,
    .derivedClass = &kXeVTClass,
};

static OSStatus xevdec_create_backend(CFAllocatorRef allocator, CMVideoCodecType codecType,
                                     enum AVCodecID avId, VTVideoDecoderRef *outInstance, BOOL software) {
    if (!outInstance) return -12903;
    *outInstance = NULL;
    if (xevdec_codec_uses_vulkan(avId)) {
        AVBufferRef *probeDev = xevdec_get_vk_device();
        if (!probeDev) {
            /* Refuse instance creation if Vulkan device could not open so VideoToolbox uses Apple SW cleanly */
            return -12906;
        }
        av_buffer_unref(&probeDev);
    }
    CFTypeRef obj = NULL;
    OSStatus err = CMDerivedObjectCreate(allocator, &kXeDerivedVTable, VTVideoDecoderGetClassID(), &obj);
    if (err != noErr || !obj) {
        if (obj) CFRelease(obj);
        return err ? err : -12904;
    }
    XeVDecState *s = (XeVDecState *)calloc(1, sizeof(XeVDecState));
    if (!s) {
        CFRelease(obj);
        return -12904;
    }
    pthread_mutex_init(&s->lock, NULL);
    pthread_mutex_init(&s->poolLock, NULL);
    xevdec_vkdma_init(&s->vkdma);
    if (!software && xevdec_codec_uses_mfx(avId) && !getenv("XEVDEC_DISABLE_MFX")) {
        s->mfxActive = xevdec_mfx_init(&s->mfx);
        if (!s->mfxActive) {
            xevdec_vkdma_destroy(&s->vkdma);
            pthread_mutex_destroy(&s->poolLock);
            pthread_mutex_destroy(&s->lock);
            free(s);
            CFRelease(obj);
            return -12906;
        }
    }
    s->decodeQueue = dispatch_queue_create("com.xegfx.xevdec.decode",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_queue_set_specific(s->decodeQueue, &s->decodeQueueTag, s, NULL);
    s->dmaQueue = dispatch_queue_create("com.xegfx.xevdec.dma",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_queue_set_specific(s->dmaQueue, &s->dmaQueueTag, s, NULL);
    s->dmaWaitQueue = dispatch_queue_create("com.xegfx.xevdec.dmawait",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_queue_set_specific(s->dmaWaitQueue, &s->dmaWaitQueueTag, s, NULL);
    s->emitQueue = dispatch_queue_create("com.xegfx.xevdec.emit",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    dispatch_queue_set_specific(s->emitQueue, &s->emitQueueTag, s, NULL);
    /* P1-2: Idle timer on dmaQueue evicts unpinned userptr LRU + excess fallback pool buffers
     * after 8s (configurable via XEVDEC_VKDMA_IDLE_MS) with zero steady-state hot-path overhead. */
    s->idleFlushNs = xevdec_vkdma_runtime_idle_ns();
    s->idleTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, s->dmaQueue);
    if (s->idleTimer) {
        dispatch_source_set_timer(s->idleTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 250ULL * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(s->idleTimer, ^{
            if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) return;
            const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            const uint64_t last = atomic_load_explicit(&s->lastActivityNs, memory_order_acquire);
            const uint64_t idleNs = s->idleFlushNs;
            if (last == 0u || (now >= last && (now - last) >= idleNs)) {
                atomic_store_explicit(&s->idleTimerArmed, NO, memory_order_release);
                xevdec_vkdma_flush_cache(&s->vkdma);
                xevdec_flush_fallback_pool(s);
                /* If a new frame arrived while flushing, re-arm the idle timer. */
                const uint64_t afterLast = atomic_load_explicit(&s->lastActivityNs, memory_order_acquire);
                if (afterLast != last && !atomic_load_explicit(&s->invalidated, memory_order_acquire) &&
                    !atomic_exchange_explicit(&s->idleTimerArmed, YES, memory_order_acq_rel)) {
                    dispatch_source_set_timer(s->idleTimer,
                                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)idleNs),
                                              DISPATCH_TIME_FOREVER,
                                              (idleNs >= 1000000000ULL) ? (250ULL * NSEC_PER_MSEC) : (10ULL * NSEC_PER_MSEC));
                }
            } else {
                const uint64_t rem = idleNs - (now - last);
                dispatch_source_set_timer(s->idleTimer,
                                          dispatch_time(DISPATCH_TIME_NOW, (int64_t)rem),
                                          DISPATCH_TIME_FOREVER,
                                          (idleNs >= 1000000000ULL) ? (250ULL * NSEC_PER_MSEC) : (10ULL * NSEC_PER_MSEC));
            }
        });
        dispatch_resume(s->idleTimer);
    }
    s->emitSlots = dispatch_semaphore_create(12);
    s->dmaSlots  = dispatch_semaphore_create((long)XEVDEC_VKDMA_RING_SIZE);
    s->codecType = codecType;
    s->avCodecId = avId;
    s->threadCount = 2;
    xevdec_gpu_accounting_ensure_open();

    void **st = (void **)CMBaseObjectGetDerivedStorage((CMBaseObjectRef)obj);
    *st = s;
    *outInstance = (VTVideoDecoderRef)obj;
    return noErr;
}

static OSStatus xevdec_create_common(CFAllocatorRef allocator, CMVideoCodecType codecType,
                                     enum AVCodecID avId, VTVideoDecoderRef *outInstance) {
    return xevdec_create_backend(allocator, codecType, avId, outInstance, NO);
}

#ifndef XEV_NATIVE
static OSStatus xevdec_mpeg2_software(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    return xevdec_create_backend(allocator, kCMVideoCodecType_MPEG2Video, AV_CODEC_ID_MPEG2VIDEO, outInstance, YES);
}
#endif

static OSStatus xevdec_xpc_h264_create(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, NVMTL_XPC_RELAY_FOURCC_H264, AV_CODEC_ID_H264, outInstance);
}

static OSStatus xevdec_xpc_vp9_create(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, NVMTL_XPC_RELAY_FOURCC_VP9, AV_CODEC_ID_VP9, outInstance);
}

/* VideoToolbox calls the factory as (void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance). */
__attribute__((visibility("default")))
OSStatus XeVDecH264_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_H264, AV_CODEC_ID_H264, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecAVC3_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, 'avc3', AV_CODEC_ID_H264, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecHEVC_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_HEVC, AV_CODEC_ID_HEVC, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecHEV1_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, 'hev1', AV_CODEC_ID_HEVC, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecDVH1_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_DolbyVisionHEVC, AV_CODEC_ID_HEVC, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecDVHE_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, 'dvhe', AV_CODEC_ID_HEVC, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecVP9_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_VP9, AV_CODEC_ID_VP9, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecAV1_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_AV1, AV_CODEC_ID_AV1, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecMPEG2_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_MPEG2Video, AV_CODEC_ID_MPEG2VIDEO, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecJPEG_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_JPEG, AV_CODEC_ID_MJPEG, outInstance);
}

__attribute__((visibility("default")))
OSStatus XeVDecDMB1_CreateInstance(void *unused, CFAllocatorRef allocator, VTVideoDecoderRef *outInstance) {
    (void)unused;
    return xevdec_create_common(allocator, kCMVideoCodecType_JPEG_OpenDML, AV_CODEC_ID_MJPEG, outInstance);
}

__attribute__((visibility("default")))
void XeVDec_Prewarm(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AVBufferRef *dev = xevdec_get_vk_device();
        if (dev) {
            (void)avcodec_find_decoder(AV_CODEC_ID_H264);
            (void)avcodec_find_decoder(AV_CODEC_ID_HEVC);
            (void)avcodec_find_decoder(AV_CODEC_ID_VP9);
            (void)avcodec_find_decoder(AV_CODEC_ID_AV1);
            av_buffer_unref(&dev);
        }
    });
}

static NSDictionary *xevdec_hevc_caps_dict(void) {
    NSDictionary *lvl = @{
        @"VTMaxDecodeLevel": @186,
        @"VTMaxPlaybackLevel": @186,
    };
    return @{
        @"VTSupportedProfileArray": @[@1, @2, @3],
        @"VTMaxDecodeLevel": @186,
        @"VTMaxPlaybackLevel": @186,
        @"VTPerProfileDetails": @{
            @"1": lvl,
            @"2": lvl,
            @"3": lvl,
        },
    };
}

static bool xevdec_addr_in_range(uintptr_t addr, size_t len, uintptr_t lo, uintptr_t hi) {
    return addr >= lo && hi >= lo && addr <= hi && len <= (size_t)(hi - addr);
}

static bool xevdec_addr_has_prot(uintptr_t addr, size_t len, vm_prot_t req_prot) {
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
static bool xevdec_addr_is_readable(uintptr_t addr, size_t len) {
    return xevdec_addr_has_prot(addr, len, VM_PROT_READ);
}
static bool xevdec_addr_is_writable(uintptr_t addr, size_t len) {
    return xevdec_addr_has_prot(addr, len, VM_PROT_READ | VM_PROT_WRITE);
}

// shortcut: segment-validated x86_64 prologue scan on VTRegisterVideoDecoderWithInfo;
// fails closed to NULL if VideoToolbox framework layout or prologue changes across OS updates.
static CFTypeRef xevdec_find_vt_decoder_registry(void) {
    void *vtRegFn = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo");
    void *figRunOnce = dlsym(RTLD_DEFAULT, "FigThreadRunOnce");
    CFTypeID (*getRegTypeID)(void) = (CFTypeID (*)(void))dlsym(RTLD_DEFAULT, "FigRegistryGetTypeID");
    Dl_info di;
    if (!vtRegFn || !figRunOnce || !getRegTypeID || !dladdr(vtRegFn, &di) ||
        !di.dli_fbase || !di.dli_fname || strstr(di.dli_fname, "/VideoToolbox.framework/") == NULL) {
        os_log_error(OS_LOG_DEFAULT, "XeVDec: VideoToolbox framework or registry symbols unavailable");
        return NULL;
    }
    const struct mach_header_64 *mh = (const struct mach_header_64 *)di.dli_fbase;
    if (!xevdec_addr_is_readable((uintptr_t)mh, sizeof(*mh)) ||
        mh->magic != MH_MAGIC_64 || mh->cputype != CPU_TYPE_X86_64 ||
        !xevdec_addr_is_readable((uintptr_t)(mh + 1), mh->sizeofcmds)) {
        os_log_error(OS_LOG_DEFAULT, "XeVDec: invalid VideoToolbox Mach-O header");
        return NULL;
    }
    intptr_t slide = 0;
    bool haveText = false;
    uintptr_t textLo = 0, textHi = 0, dataLo[8], dataHi[8];
    int nData = 0;
    const uint8_t *cmdp = (const uint8_t *)(mh + 1);
    const uint8_t *cmdEnd = cmdp + mh->sizeofcmds;
    for (uint32_t i = 0; i < mh->ncmds && cmdp + sizeof(struct load_command) <= cmdEnd; i++) {
        const struct load_command *lc = (const struct load_command *)cmdp;
        if (lc->cmdsize < sizeof(struct load_command) || cmdp + lc->cmdsize > cmdEnd) break;
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)cmdp;
            if (strncmp(seg->segname, "__TEXT", 16) == 0 && seg->vmsize > 0) {
                slide = (intptr_t)(uintptr_t)mh - (intptr_t)seg->vmaddr;
                haveText = true;
                break;
            }
        }
        cmdp += lc->cmdsize;
    }
    if (!haveText) return NULL;
    cmdp = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds && cmdp + sizeof(struct load_command) <= cmdEnd; i++) {
        const struct load_command *lc = (const struct load_command *)cmdp;
        if (lc->cmdsize < sizeof(struct load_command) || cmdp + lc->cmdsize > cmdEnd) break;
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)cmdp;
            uintptr_t lo = (uintptr_t)((intptr_t)seg->vmaddr + slide);
            uintptr_t hi = lo + (uintptr_t)seg->vmsize;
            if (hi < lo) { cmdp += lc->cmdsize; continue; }
            if (strncmp(seg->segname, "__TEXT", 16) == 0) { textLo = lo; textHi = hi; }
            else if (strncmp(seg->segname, "__DATA", 6) == 0 && nData < 8) { dataLo[nData] = lo; dataHi[nData] = hi; nData++; }
        }
        cmdp += lc->cmdsize;
    }

    const uint8_t *code = (const uint8_t *)vtRegFn;
    if (!xevdec_addr_in_range((uintptr_t)code, 80u, textLo, textHi) ||
        !xevdec_addr_is_readable((uintptr_t)code, 80u)) return NULL;
    for (size_t i = 0; i + 19u <= 80u; i++) {
        const uint8_t *p = code + i;
        if (p[0] == 0x48u && p[1] == 0x8du && p[2] == 0x3du &&
            p[7] == 0x48u && p[8] == 0x8du && p[9] == 0x35u &&
            p[14] == 0xe8u) {
            int32_t d1 = 0, d2 = 0, d3 = 0;
            memcpy(&d1, p + 3, 4);
            memcpy(&d2, p + 10, 4);
            memcpy(&d3, p + 15, 4);
            uintptr_t onceAddr = (uintptr_t)(p + 7 + (ptrdiff_t)d1);
            uintptr_t initFn   = (uintptr_t)(p + 14 + (ptrdiff_t)d2);
            uintptr_t callTgt  = (uintptr_t)(p + 19 + (ptrdiff_t)d3);
            bool onceOk = false;
            for (int k = 0; k < nData; k++)
                if (xevdec_addr_in_range(onceAddr, sizeof(pthread_once_t), dataLo[k], dataHi[k])) onceOk = true;
            onceOk = onceOk && xevdec_addr_is_readable(onceAddr, sizeof(pthread_once_t));
            bool initOk = xevdec_addr_in_range(initFn, 48u, textLo, textHi) &&
                          xevdec_addr_is_readable(initFn, 48u);
            bool callOk = (callTgt == (uintptr_t)figRunOnce);
            if (!callOk && xevdec_addr_in_range(callTgt, 6u, textLo, textHi) &&
                xevdec_addr_is_readable(callTgt, 6u)) {
                const uint8_t *sb = (const uint8_t *)callTgt;
                if (sb[0] == 0xffu && sb[1] == 0x25u) {
                    int32_t gd = 0; memcpy(&gd, sb + 2, 4);
                    uintptr_t gotSlot = (uintptr_t)(sb + 6 + (ptrdiff_t)gd);
                    if ((gotSlot & (sizeof(void *) - 1u)) == 0 && xevdec_addr_is_readable(gotSlot, sizeof(void *))) {
                        void *tgt = NULL; memcpy(&tgt, (const void *)gotSlot, sizeof(tgt));
                        if (tgt == figRunOnce) callOk = true;
                    }
                }
            }
            if (!onceOk || !initOk || !callOk) {
                os_log_error(OS_LOG_DEFAULT, "XeVDec: VideoToolbox init prologue validation failed");
                return NULL;
            }
            const uint8_t *initCode = (const uint8_t *)initFn;
            for (size_t j = 0; j + 7u <= 48u; j++) {
                const uint8_t *q = initCode + j;
                if (q[0] == 0x48u && q[1] == 0x8du && q[2] == 0x15u) {
                    int32_t dr = 0; memcpy(&dr, q + 3, 4);
                    uintptr_t regSlot = (uintptr_t)(q + 7 + (ptrdiff_t)dr);
                    bool regSlotOk = false;
                    for (int k = 0; k < nData; k++)
                        if ((regSlot & (sizeof(void *) - 1u)) == 0 &&
                            xevdec_addr_in_range(regSlot, sizeof(void *), dataLo[k], dataHi[k]))
                            regSlotOk = true;
                    if (!regSlotOk || !xevdec_addr_is_readable(regSlot, sizeof(void *))) return NULL;
                    CFTypeRef reg = NULL;
                    memcpy(&reg, (const void *)regSlot, sizeof(reg));
                    if (reg != NULL && ((uintptr_t)reg & (sizeof(void *) - 1u)) == 0 &&
                        malloc_size((const void *)reg) >= 32u &&
                        xevdec_addr_is_readable((uintptr_t)reg, 32u) &&
                        CFGetTypeID(reg) == getRegTypeID()) {
                        return reg;
                    }
                    os_log_error(OS_LOG_DEFAULT, "XeVDec: gVTDecoderRegistry validation failed (reg=%p)", reg);
                    return NULL;
                }
            }
            return NULL;
        }
    }
    os_log_error(OS_LOG_DEFAULT, "XeVDec: failed to locate validated gVTDecoderRegistry in VideoToolbox");
    return NULL;
}

static OSStatus xevdec_register_avd_gva_overrides(int useRating, CFStringRef hwKey) {
    typedef OSStatus (*FigRegistryAddItemFn)(CFTypeRef, CFDictionaryRef, void *);
    typedef OSStatus (*FigRegistryCopyItemListFn)(CFTypeRef, CFArrayRef *, int32_t *);
    typedef CFTypeID (*FigRegistryItemGetTypeIDFn)(void);
    typedef OSStatus (*FigRegistryItemCopyDescriptionFn)(CFTypeRef, CFDictionaryRef *);
    typedef OSStatus (*FigRegistryItemGetFactoryFn)(CFTypeRef, int, void **);

    FigRegistryAddItemFn addItem = (FigRegistryAddItemFn)dlsym(RTLD_DEFAULT, "FigRegistryAddItem");
    if (!addItem) {
        os_log_error(OS_LOG_DEFAULT, "XeVDec: FigRegistryAddItem unavailable; AVD/GVA overrides skipped");
        return -1;
    }
    CFTypeRef reg = xevdec_find_vt_decoder_registry();
    if (!reg) {
        os_log_error(OS_LOG_DEFAULT, "XeVDec: gVTDecoderRegistry unavailable; AVD/GVA overrides skipped");
        return -1;
    }

    FigRegistryCopyItemListFn copyItemList =
        (FigRegistryCopyItemListFn)dlsym(RTLD_DEFAULT, "FigRegistryCopyItemList");
    FigRegistryItemGetTypeIDFn getItemTypeID =
        (FigRegistryItemGetTypeIDFn)dlsym(RTLD_DEFAULT, "FigRegistryItemGetTypeID");
    FigRegistryItemCopyDescriptionFn copyDesc =
        (FigRegistryItemCopyDescriptionFn)dlsym(RTLD_DEFAULT, "FigRegistryItemCopyDescription");
    FigRegistryItemGetFactoryFn getFactory =
        (FigRegistryItemGetFactoryFn)dlsym(RTLD_DEFAULT, "FigRegistryItemGetFactory");

    /* Restrict legacy pre-existing FigRegistryItem factory binding strictly to exact VTDecoderXPCService
     * (P1-5: non-XPC callers rely on Version 2 FigRegistryAddItem overrides without object mutation). */
    const char *procName = getprogname();
    const bool allowPreItemBind = (procName != NULL && strcmp(procName, "VTDecoderXPCService") == 0);

    /* Snapshot pre-existing Version 1 system FigRegistryItems BEFORE adding Version 2 overrides,
     * because FigRegistryCopyItemList returns only the highest-version item per CMClassImplementationID. */
    CFArrayRef preItems = NULL;
    if (allowPreItemBind && copyItemList && getItemTypeID && copyDesc && getFactory) {
        (void)copyItemList(reg, &preItems, NULL);
    }

    NSDictionary *hevcCaps = xevdec_hevc_caps_dict();
    NSArray<NSNumber *> *h264Profiles = @[@1, @2, @3];
    NSArray<NSDictionary *> *overrides = @[
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.avc",  @"ct": @[@"avc1", @"avc3"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecH264_CreateInstance], @"hevc": @NO,  @"h264": @YES },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.h264.gva", @"ct": @[@"avc1", @"avc3"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecH264_CreateInstance], @"hevc": @NO,  @"h264": @YES },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.hevc", @"ct": @[@"hvc1", @"hev1"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecHEVC_CreateInstance], @"hevc": @YES, @"h264": @NO  },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.vp9",  @"ct": @[@"vp09", @"qvp9"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecVP9_CreateInstance],  @"hevc": @NO,  @"h264": @NO  },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.av1",  @"ct": @[@"av01", @"qav1"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecAV1_CreateInstance],  @"hevc": @NO,  @"h264": @NO  },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.vpx.gva",  @"ct": @[@"vp09", @"qvp9"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecVP9_CreateInstance],  @"hevc": @NO,  @"h264": @NO  },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.qvpx.gva", @"ct": @"qvp9",             @"fn": [NSValue valueWithPointer:(const void *)XeVDecVP9_CreateInstance],  @"hevc": @NO,  @"h264": @NO  },
        @{ @"id": @NVMTL_XPC_RELAY_VP9_PUBLIC_ID,                  @"ct": @[@"vp09", @"qvp9"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecVP9_CreateInstance],  @"hevc": @NO,  @"h264": @NO, @"rating": @(useRating + 50) },
        @{ @"id": @NVMTL_XPC_RELAY_H264_PUBLIC_ID,                 @"ct": @[@"avc1", @"avc3"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecH264_CreateInstance], @"hevc": @NO,  @"h264": @YES, @"rating": @(useRating + 50) },
        @{ @"id": @NVMTL_XPC_RELAY_HEVC_PUBLIC_ID,                 @"ct": @[@"hvc1", @"hev1"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecHEVC_CreateInstance], @"hevc": @YES, @"h264": @NO,  @"rating": @(useRating + 50) },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.hevc.gva", @"ct": @[@"hvc1", @"hev1"], @"fn": [NSValue valueWithPointer:(const void *)XeVDecHEVC_CreateInstance], @"hevc": @YES, @"h264": @NO  },
        @{ @"id": @NVMTL_XPC_RELAY_ID_H264,                        @"ct": @"xea1",             @"fn": [NSValue valueWithPointer:(const void *)xevdec_xpc_h264_create],    @"hevc": @NO,  @"h264": @YES },
        @{ @"id": @NVMTL_XPC_RELAY_ID_VP9,                         @"ct": @"xev9",             @"fn": [NSValue valueWithPointer:(const void *)xevdec_xpc_vp9_create],     @"hevc": @NO,  @"h264": @NO  },
    ];
    NSMutableDictionary<NSString *, NSValue *> *overrideFns = [NSMutableDictionary dictionaryWithCapacity:overrides.count];
    int okCount = 0;
    OSStatus firstErr = noErr;
    for (NSDictionary *ov in overrides) {
        NSString *implID = ov[@"id"];
        NSNumber *ovRating = ov[@"rating"] ?: @(useRating);
        NSMutableDictionary *matchInfo = [NSMutableDictionary dictionaryWithDictionary:@{
            @"VTCodecType": ov[@"ct"],
            @"VTRating": ovRating,
            @"VTIsHardwareAccelerated": @YES,
            @"VTAllowSandboxedDecode": @YES,
        }];
        if (hwKey) {
            matchInfo[(__bridge NSString *)hwKey] = @YES;
        }
        if ([ov[@"h264"] boolValue]) {
            matchInfo[@"VTSupportedProfileArray"] = h264Profiles;
        }
        if ([ov[@"hevc"] boolValue]) {
            matchInfo[@"VTDecoderCapabilities"] = hevcCaps;
        }
        NSDictionary *entry = @{
            @"CMClassID": @"com.apple.videotoolbox.videodecoder",
            @"CMClassImplementationID": implID,
            @"CMClassImplementationName": @"Intel XeVDec Vulkan Video",
            @"CMClassImplementationVersion": @2,
            @"VTFactoryFunctionHasSpecificationArgument": @NO,
            @"CMMatchingInfo": matchInfo,
        };
        OSStatus st = addItem(reg, (__bridge CFDictionaryRef)entry, [ov[@"fn"] pointerValue]);
        if (st == noErr) {
            overrideFns[implID] = ov[@"fn"];
            okCount++;
        } else {
            if (firstErr == noErr) firstErr = st;
            os_log_error(OS_LOG_DEFAULT, "XeVDec: FigRegistryAddItem override %{public}@ failed -> %d",
                         implID, (int)st);
        }
    }

    // shortcut: bind factoryFn on pre-snapshotted FigRegistryItems calibrated via FigRegistryItemGetFactory,
    // strictly restricted to VTDecoderXPCService and guarded by per-object malloc_size + writable VM checks (P1-5).
    size_t factoryOffset = 0;
    int boundCount = 0;
    if (allowPreItemBind && copyItemList && getItemTypeID && copyDesc && getFactory) {
        CFTypeID itemTID = getItemTypeID();
        CFArrayRef postItems = NULL;
        if (copyItemList(reg, &postItems, NULL) == noErr && postItems) {
            CFIndex nPost = CFArrayGetCount(postItems);
            for (CFIndex i = 0; i < nPost && factoryOffset == 0; i++) {
                CFTypeRef item = CFArrayGetValueAtIndex(postItems, i);
                if (!item || CFGetTypeID(item) != itemTID) continue;
                CFDictionaryRef desc = NULL;
                if (copyDesc(item, &desc) != noErr || !desc) continue;
                NSDictionary *d = (__bridge NSDictionary *)desc;
                BOOL isOurs = [d[@"CMClassImplementationName"] isEqualToString:@"Intel XeVDec Vulkan Video"];
                CFRelease(desc);
                if (!isOurs) continue;
                void *probeFn = NULL;
                if (getFactory(item, 0, &probeFn) != noErr || !probeFn) continue;
                size_t itemAllocSz = malloc_size((const void *)item);
                static const size_t kCandidateOffsets[3] = { 0x38u, 0x40u, 0x48u };
                size_t matchedOff = 0;
                int matchCount = 0;
                for (int k = 0; k < 3; k++) {
                    size_t off = kCandidateOffsets[k];
                    uintptr_t slotAddr = (uintptr_t)item + off;
                    if (itemAllocSz < off + sizeof(void *) ||
                        !xevdec_addr_is_readable(slotAddr, sizeof(void *)))
                        continue;
                    void *slot = NULL;
                    memcpy(&slot, (const void *)slotAddr, sizeof(slot));
                    if (slot == probeFn) {
                        matchedOff = off;
                        matchCount++;
                    }
                }
                if (matchCount == 1) {
                    factoryOffset = matchedOff;
                }
            }
            CFRelease(postItems);
        }
        if (factoryOffset != 0 && preItems) {
            CFIndex nPre = CFArrayGetCount(preItems);
            for (CFIndex i = 0; i < nPre; i++) {
                CFTypeRef item = CFArrayGetValueAtIndex(preItems, i);
                if (!item || CFGetTypeID(item) != itemTID) continue;
                CFDictionaryRef desc = NULL;
                if (copyDesc(item, &desc) != noErr || !desc) continue;
                NSDictionary *d = (__bridge NSDictionary *)desc;
                NSString *cid = d[@"CMClassImplementationID"];
                NSValue *fnVal = (cid && [cid isKindOfClass:[NSString class]]) ? overrideFns[cid] : nil;
                BOOL hasSpecArg = [d[@"VTFactoryFunctionHasSpecificationArgument"] boolValue];
                CFRelease(desc);
                if (!fnVal || hasSpecArg) continue;
                size_t itemAllocSz = malloc_size((const void *)item);
                uintptr_t slotAddr = (uintptr_t)item + factoryOffset;
                if (itemAllocSz < factoryOffset + sizeof(void *) ||
                    (slotAddr & (sizeof(void *) - 1u)) != 0 ||
                    !xevdec_addr_is_writable(slotAddr, sizeof(void *)))
                    continue;
                void *targetFn = [fnVal pointerValue];
                void *curFn = NULL;
                if (getFactory(item, 0, &curFn) == noErr && curFn != targetFn) {
                    void *slotVal = NULL;
                    memcpy(&slotVal, (const void *)slotAddr, sizeof(slotVal));
                    if (slotVal == curFn) {
                        __atomic_store_n((void **)slotAddr, targetFn, __ATOMIC_RELEASE);
                        void *chkFn = NULL;
                        if (getFactory(item, 0, &chkFn) == noErr && chkFn == targetFn) {
                            boundCount++;
                        }
                    }
                }
            }
        }
    }
    if (preItems) {
        CFRelease(preItems);
    }

    os_log(OS_LOG_DEFAULT, "XeVDec: registered %d/%lu AVD/GVA/XPC FigRegistry overrides and bound %d pre-existing items (off=0x%zx, rating=%d) in %{public}s",
           okCount, (unsigned long)overrides.count, boundCount, factoryOffset, useRating, getprogname() ?: "?");
    return (okCount == (int)overrides.count) ? noErr : (firstErr != noErr ? firstErr : -1);
}

__attribute__((visibility("default")))
int32_t XeVDec_RegisterAll(int rating) {
    static dispatch_once_t once;
    static int32_t gStatus = 0;
    const int useRating = (rating > 0) ? rating : 2000;
    dispatch_once(&once, ^{
        @autoreleasepool {
            /* Populate Apple's supplemental decoder registry FIRST so our VTRating=2000 overrides it */
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9);
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_HEVC);
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
            CFStringRef *hwKeyPtr = (CFStringRef *)dlsym(RTLD_DEFAULT, "kVTVideoDecoder_IsHardwareAccelerated");
            CFStringRef hwKey = (hwKeyPtr && *hwKeyPtr) ? *hwKeyPtr : CFSTR("VTIsHardwareAccelerated");
            NSDictionary *hevcCaps = xevdec_hevc_caps_dict();

            struct { CMVideoCodecType fourcc; NSString *cid; void *fn; const char *label; } codecs[15] = {
                { kCMVideoCodecType_H264,            @"com.xegfx.videodecoder.h264",  (void *)XeVDecH264_CreateInstance,  "H.264"         },
                { 'avc3',                            @"com.xegfx.videodecoder.avc3",  (void *)XeVDecAVC3_CreateInstance,  "H.264-avc3"    },
                { NVMTL_XPC_RELAY_FOURCC_H264,       @NVMTL_XPC_RELAY_ID_H264,        (void *)xevdec_xpc_h264_create,     "H.264-xpc"     },
                { kCMVideoCodecType_HEVC,            @"com.xegfx.videodecoder.hevc",  (void *)XeVDecHEVC_CreateInstance,  "HEVC"          },
                { 'hev1',                            @"com.xegfx.videodecoder.hev1",  (void *)XeVDecHEV1_CreateInstance,  "HEVC-hev1"     },
                { kCMVideoCodecType_DolbyVisionHEVC, @"com.xegfx.videodecoder.dvh1",  (void *)XeVDecDVH1_CreateInstance,  "DolbyVision-8" },
                { 'dvhe',                            @"com.xegfx.videodecoder.dvhe",  (void *)XeVDecDVHE_CreateInstance,  "DolbyVision-e" },
                { kCMVideoCodecType_VP9,             @"com.xegfx.videodecoder.vp9",   (void *)XeVDecVP9_CreateInstance,   "VP9"           },
                { 'qvp9',                            @"com.xegfx.videodecoder.qvp9",  (void *)XeVDecVP9_CreateInstance,   "VP9-qvp9"      },
                { NVMTL_XPC_RELAY_FOURCC_VP9,        @NVMTL_XPC_RELAY_ID_VP9,         (void *)xevdec_xpc_vp9_create,      "VP9-xpc"       },
                { kCMVideoCodecType_AV1,             @"com.xegfx.videodecoder.av1",   (void *)XeVDecAV1_CreateInstance,   "AV1"           },
                { 'qav1',                            @"com.xegfx.videodecoder.qav1",  (void *)XeVDecAV1_CreateInstance,   "AV1-qav1"      },
                { kCMVideoCodecType_MPEG2Video,      @"com.xegfx.videodecoder.mpeg2", (void *)XeVDecMPEG2_CreateInstance, "MPEG-2"        },
                { kCMVideoCodecType_JPEG,            @"com.xegfx.videodecoder.jpeg",  (void *)XeVDecJPEG_CreateInstance,  "JPEG"          },
                { kCMVideoCodecType_JPEG_OpenDML,    @"com.xegfx.videodecoder.dmb1",  (void *)XeVDecDMB1_CreateInstance,  "JPEG-OpenDML"  },
            };
            for (int i = 0; i < 15; i++) {
                /* For 'dvh1', macOS synthesizes a composite dolbyvision.hevc:<hvc1-id> wrapper at the same
                 * rating as 'hvc1'. Give our 'dvh1' handler useRating+1 so Profile 8/9/HDR10-compatible DV
                 * decodes directly on HEVC Vulkan Video, while Profile 5 returns -12910 and falls through
                 * cleanly to Apple's native Dolby Vision pipeline.
                 * Give non-colliding VP9/qvp9 handlers useRating+50 (2050) so they always win over stock
                 * AppleGVAVPXDecoder.bundle (vpx.gva/qvpx.gva) when IOGVAXDecode=Yes (r52). */
                const int codecRating = (codecs[i].fourcc == kCMVideoCodecType_DolbyVisionHEVC)
                                        ? (useRating + 1)
                                        : (codecs[i].fourcc == kCMVideoCodecType_VP9 || codecs[i].fourcc == 'qvp9')
                                          ? (useRating + 50)
                                          : useRating;
                NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:@{
                    @"CMClassImplementationID": codecs[i].cid,
                    @"VTRating": @(codecRating),
                    @"VTIsHardwareAccelerated": @YES,
                }];
                info[(__bridge NSString *)hwKey] = @YES;
                if (xevdec_is_h264_codec(codecs[i].fourcc)) {
                    info[@"VTSupportedProfileArray"] = @[@1, @2, @3];
                }
                if (codecs[i].fourcc == kCMVideoCodecType_HEVC || codecs[i].fourcc == 'hev1') {
                    info[@"VTDecoderCapabilities"] = hevcCaps;
                }
                OSStatus st = VTRegisterVideoDecoderWithInfo(codecs[i].fourcc, (__bridge CFDictionaryRef)info, codecs[i].fn);
                if (st != noErr && gStatus == 0) gStatus = st;
                os_log(OS_LOG_DEFAULT, "XeVDec: registered %{public}s hardware decoder in %{public}s -> %d",
                       codecs[i].label, getprogname() ?: "?", (int)st);
            }
#ifndef XEV_NATIVE   /* native: Apple's own MPEG-2 decoder serves requests without hardware */
            /* VT filters factories by acceleration before it passes format dimensions. */
            NSMutableDictionary *sw = [@{@"CMClassImplementationID": @"com.xegfx.videodecoder.mpeg2.sw",
                                         @"VTRating": @(useRating - 1), @"VTIsHardwareAccelerated": @NO} mutableCopy];
            sw[(__bridge NSString *)hwKey] = @NO;
            OSStatus swStatus = VTRegisterVideoDecoderWithInfo(kCMVideoCodecType_MPEG2Video,
                (__bridge CFDictionaryRef)sw, (void *)xevdec_mpeg2_software);
            if (!gStatus) gStatus = swStatus;
#endif
            /* After the 11 VTRegisterVideoDecoderWithInfo calls have initialized VideoToolbox's FigRegistry,
             * register exact AVD/GVA implementation ID overrides so delegated XPC clients requesting
             * DecoderID="com.apple.videotoolbox.videodecoder.avd.*" instantiate XeVDec instead of AppleAVD. */
            OSStatus ovStatus = xevdec_register_avd_gva_overrides(useRating, hwKey);
            if (!gStatus && ovStatus != noErr) gStatus = ovStatus;
            /* macOS loads only Apple-signed encoder plug-ins from the plug-in folders, so our encoder is registered here,
             * in the processes that already use this decoder. XEGFX_NO_XEVENC turns it off. */
            if (!getenv("XEGFX_NO_XEVENC") && strcmp(getprogname() ?: "", "VTDecoderXPCService") != 0) {
                void *enc = dlopen("/Library/Video/Plug-Ins/XeVEnc.bundle/Contents/MacOS/XeVEnc", RTLD_NOW | RTLD_LOCAL);
                int32_t (*registerEncoders)(int) = enc ? (int32_t (*)(int))dlsym(enc, "XeVEnc_RegisterAll") : NULL;
                os_log(OS_LOG_DEFAULT, "XeVDec: hardware encoders in %{public}s -> %d", getprogname() ?: "?",
                       registerEncoders ? (int)registerEncoders(rating) : -1);
            }
        }
    });
    return gStatus;
}
#endif /* !XEVDEC_UNIT_TEST */

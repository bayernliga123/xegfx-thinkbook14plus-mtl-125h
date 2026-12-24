/*
 * nvmtl_prewarm_system_cache.m — Prewarmed Global Read-Only System Metal Cache Builder
 * & Dual-Sandbox (Cryptex WebKit.GPUProcess.sb + com.apple.iconservicesagent.sb) RO-Tier
 * Verification Harness.
 *
 * Build BOTH the optional IconServices interposer dylib and the prewarm executable from this
 * single source file:
 *   xcrun clang -arch x86_64 -fobjc-arc -O2 -DPREWARM_INTERPOSE_DYLIB -dynamiclib \
 *     -o /private/tmp/libnvmtl_prewarm_interpose.dylib tools/nvmtl_prewarm_system_cache.m \
 *     -framework Foundation -framework Metal -framework IOKit
 *   xcrun clang -arch x86_64 -fobjc-arc -O2 \
 *     -o /private/tmp/nvmtl_prewarm_system_cache tools/nvmtl_prewarm_system_cache.m \
 *     -framework Foundation -framework Cocoa -framework CoreGraphics \
 *     -framework Metal -framework IOKit
 *
 * Loads the staged userland stack:
 *   - /private/tmp/xegfx-stage/NVMTLDriver.bundle
 *   - /private/tmp/xegfx-stage/libvulkan_intel.dylib
 *   - /private/tmp/xegfx-stage/libdrm.2.dylib (via DYLD_LIBRARY_PATH)
 *   - /private/tmp/xegfx-stage/libnvmtl_translate.dylib
 * into an isolated temporary RW cache directory, freshly pre-compiles common macOS Tahoe
 * system shaders and pipelines from:
 *   - Live IconServices / IconRendering / RenderBox / CoreImage Tahoe Liquid Glass icons
 *   - SkyLight.framework/Versions/A/Resources/SkyLightShaders.air64.metallib
 *   - QuartzCore.framework/Versions/A/Resources/default.metallib
 *     (UI, Liquid Glass SDF, CASDFGenerator SDF, generic ubershader & fixed_vert/frag FC presets)
 *   - RenderBox.framework/Versions/A/Resources/default.metallib
 *     (standard, filter_blur/color/distance, path_edges, custom_effect, accumulator, resolve,
 *      non-zero RB::Shader::Constant::_shader_state FC presets, 2-RT cfmt 97+83 & stencil PSOs)
 *   - IconRendering.framework/Versions/A/Resources/default.metallib
 *     (visible-function linked glass PSOs + additional binary function linking)
 *   - CoreImage.framework/Versions/A/Resources/{default,ci_filters,ci_ubershader}.metallib
 *     (common compute kernels + LIB_INDEX ANM1/MTG1 metadata)
 * and atomically exports:
 *   - <out_dir>/system_functions.list
 *   - <out_dir>/system_functions.data
 *
 * With --verify-sandbox, forks clean subprocesses under BOTH:
 *   1. Cryptex com.apple.WebKit.GPUProcess.sb
 *   2. /System/Library/Sandbox/Profiles/com.apple.iconservicesagent.sb
 *   3. (When --interpose-dylib is provided) live Tahoe Liquid Glass ISGenerationRequest replay
 *      inside /System/Library/Sandbox/Profiles/com.apple.iconservicesagent.sb
 * pointing NVMTL_SYSTEM_CACHE_DIR=<out_dir> (strictly RO) + an empty RW dir, and asserts:
 *   - ro_available == 1, hits_ro > 0, hits_rw == 0, misses == 0, entry_count_rw == 0
 *   - 0 libLLVM.dylib images loaded in dyld
 *   - 0 libnvmtl_translate.dylib images loaded in dyld
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
#import <objc/message.h>
#import <objc/runtime.h>

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../plugin/nvmtl_fscache.h"

static const char *kDefaultDriverPath =
    "/private/tmp/xegfx-stage/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver";
static const char *kDefaultIcdPath =
    "/private/tmp/xegfx-stage/libvulkan_intel.dylib";
static const char *kDefaultXlatePath =
    "/private/tmp/xegfx-stage/libnvmtl_translate.dylib";

#ifndef PREWARM_INTERPOSE_DYLIB
static const char *kDefaultDrmDir =
    "/private/tmp/xegfx-stage";
static const char *kDefaultOutDir =
    "/private/tmp/xegfx-prewarm";
#endif

#ifdef PREWARM_INTERPOSE_DYLIB

typedef int (*pfn_fsc_runtime_flush)(void);
typedef int (*pfn_fsc_runtime_stats)(nvmtl_fsc_stats_t *out);

static void *gInterposeHandle = NULL;
static id<MTLDevice> gInterposeDevice = nil;
static pthread_mutex_t gInterposeLock = PTHREAD_MUTEX_INITIALIZER;

static id<MTLDevice> get_staged_r61_device(void) {
    pthread_mutex_lock(&gInterposeLock);
    if (!gInterposeDevice) {
        const char *bin = getenv("NVMTL_PREWARM_DRIVER_BIN");
        if (!bin || !*bin) bin = kDefaultDriverPath;
        if (!getenv("NVMTL_ICD_LIB")) setenv("NVMTL_ICD_LIB", kDefaultIcdPath, 1);
        if (!getenv("NVMTL_XLATE_LIB")) setenv("NVMTL_XLATE_LIB", kDefaultXlatePath, 1);
        gInterposeHandle = dlopen(bin, RTLD_NOW | RTLD_LOCAL);
        if (!gInterposeHandle) {
            fprintf(stderr, "[prewarm-interpose] FATAL dlopen(%s): %s\n", bin, dlerror());
            pthread_mutex_unlock(&gInterposeLock);
            _exit(98);
        }
        Class devCls = NSClassFromString(@"NVMTLDevice");
        if (!devCls) {
            fprintf(stderr, "[prewarm-interpose] FATAL NVMTLDevice class missing\n");
            pthread_mutex_unlock(&gInterposeLock);
            _exit(97);
        }
        Dl_info di;
        memset(&di, 0, sizeof(di));
        if (!dladdr((__bridge const void *)devCls, &di) || !di.dli_fname ||
            strstr(di.dli_fname, "/Library/GPUBundles/") != NULL) {
            fprintf(stderr, "[prewarm-interpose] FATAL NVMTLDevice loaded from wrong path: %s\n",
                    di.dli_fname ? di.dli_fname : "(null)");
            pthread_mutex_unlock(&gInterposeLock);
            _exit(96);
        }
        io_service_t accel = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
        if (accel == IO_OBJECT_NULL) {
            fprintf(stderr, "[prewarm-interpose] FATAL NMXAccel service not found\n");
            pthread_mutex_unlock(&gInterposeLock);
            _exit(95);
        }
        gInterposeDevice = ((id (*)(id, SEL, mach_port_t))objc_msgSend)(
            [devCls alloc], @selector(initWithAcceleratorPort:), accel);
        IOObjectRelease(accel);
        if (!gInterposeDevice) {
            fprintf(stderr, "[prewarm-interpose] FATAL initWithAcceleratorPort returned nil\n");
            pthread_mutex_unlock(&gInterposeLock);
            _exit(94);
        }
    }
    id<MTLDevice> dev = gInterposeDevice;
    pthread_mutex_unlock(&gInterposeLock);
    return dev;
}

id<MTLDevice> prewarm_MTLCreateSystemDefaultDevice(void) NS_RETURNS_RETAINED;
id<MTLDevice> prewarm_MTLCreateSystemDefaultDevice(void) {
    return get_staged_r61_device();
}

NSArray<id<MTLDevice>> *prewarm_MTLCopyAllDevices(void) NS_RETURNS_RETAINED;
NSArray<id<MTLDevice>> *prewarm_MTLCopyAllDevices(void) {
    id<MTLDevice> d = get_staged_r61_device();
    return d ? @[d] : @[];
}

NSArray<id<MTLDevice>> *prewarm_MTLCopyAllDevicesWithObserver(id<NSObject> *observer,
                                                              MTLDeviceNotificationHandler handler) NS_RETURNS_RETAINED;
NSArray<id<MTLDevice>> *prewarm_MTLCopyAllDevicesWithObserver(id<NSObject> *observer,
                                                              MTLDeviceNotificationHandler handler) {
    if (observer) *observer = [NSObject new];
    (void)handler;
    id<MTLDevice> d = get_staged_r61_device();
    return d ? @[d] : @[];
}

__attribute__((visibility("default")))
int prewarm_interpose_flush(void) {
    if (!gInterposeHandle) return -1;
    pfn_fsc_runtime_flush fn = (pfn_fsc_runtime_flush)dlsym(gInterposeHandle, "nvmtl_fsc_runtime_flush");
    return fn ? fn() : -1;
}

__attribute__((visibility("default")))
int prewarm_interpose_stats(nvmtl_fsc_stats_t *out) {
    if (!gInterposeHandle || !out) return -1;
    pfn_fsc_runtime_stats fn = (pfn_fsc_runtime_stats)dlsym(gInterposeHandle, "nvmtl_fsc_runtime_stats");
    return fn ? fn(out) : -1;
}

__attribute__((used, section("__DATA,__interpose")))
static struct { const void *replacement; const void *replacee; } gPrewarmInterposers[] = {
    { (const void *)prewarm_MTLCreateSystemDefaultDevice, (const void *)MTLCreateSystemDefaultDevice },
    { (const void *)prewarm_MTLCopyAllDevices, (const void *)MTLCopyAllDevices },
    { (const void *)prewarm_MTLCopyAllDevicesWithObserver, (const void *)MTLCopyAllDevicesWithObserver },
};

#else /* Main prewarm & dual-sandbox verification executable */

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>

#include <assert.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>

extern int sandbox_init_with_parameters(const char *profile, uint64_t flags,
                                        const char *const parameters[], char **errorbuf);
extern void sandbox_free_error(char *errorbuf);
#ifndef SANDBOX_NAMED_EXTERNAL
#define SANDBOX_NAMED_EXTERNAL 0x0003
#endif

@interface ISImageDescriptor : NSObject
- (instancetype)initWithSize:(CGSize)size scale:(CGFloat)scale;
@property (nonatomic) BOOL ignoreCache;
@end

@interface ISGenerationRequest : NSObject
@property (retain) id icon;
@property (retain) id imageDescriptor;
- (id)generateImage;
@end

static const char *kSkyLightMetallib =
    "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/SkyLightShaders.air64.metallib";
static const char *kQuartzCoreMetallib =
    "/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib";
static const char *kRenderBoxMetallib =
    "/System/Library/PrivateFrameworks/RenderBox.framework/Versions/A/Resources/default.metallib";
static const char *kIconRenderingMetallib =
    "/System/Library/PrivateFrameworks/IconRendering.framework/Versions/A/Resources/default.metallib";
static const char *kCoreImageDefaultMetallib =
    "/System/Library/Frameworks/CoreImage.framework/Versions/A/Resources/default.metallib";
static const char *kCoreImageFiltersMetallib =
    "/System/Library/Frameworks/CoreImage.framework/Versions/A/Resources/ci_filters.metallib";
static const char *kCoreImageUberMetallib =
    "/System/Library/Frameworks/CoreImage.framework/Versions/A/Resources/ci_ubershader.metallib";
static const char *kCoreUIMetallib =
    "/System/Library/PrivateFrameworks/CoreUI.framework/Versions/A/Resources/default.metallib";

/* Round 72 Tier 1 High-ROI system & newly un-denied daemon/framework metallibs
 * (compact pack; NEVER bulk-prewarm 150 MiB MPS / 28 MiB Espresso!). */
static const char *kWallpaperSequoiaMetallib =
    "/System/Library/ExtensionKit/Extensions/WallpaperSequoiaExtension.appex/Contents/Resources/default.metallib";
static const char *kWallpaperMacintoshMetallib =
    "/System/Library/ExtensionKit/Extensions/WallpaperMacintoshExtension.appex/Contents/Resources/default.metallib";
static const char *kAppleMetalGLDefaultMetallib =
    "/System/Library/Extensions/AppleMetalOpenGLRenderer.bundle/Contents/Resources/default.metallib";
static const char *kAppleMetalGLPixelConvMetallib =
    "/System/Library/Extensions/AppleMetalOpenGLRenderer.bundle/Contents/Resources/PixelConverter.metallib";
static const char *kVideoToolboxMetallib =
    "/System/Library/Frameworks/VideoToolbox.framework/Versions/A/Resources/default.metallib";
static const char *kMediaAnalysisMetallib =
    "/System/Library/PrivateFrameworks/MediaAnalysis.framework/Versions/A/Resources/default.metallib";
static const char *kVideoProcessingMetallib =
    "/System/Library/PrivateFrameworks/VideoProcessing.framework/Versions/A/Resources/default.metallib";
static const char *kVisionDefaultMetallib =
    "/System/Library/Frameworks/Vision.framework/Versions/A/Resources/default.metallib";
static const char *kVisionImageFiltersMetallib =
    "/System/Library/Frameworks/Vision.framework/Versions/A/Resources/ImageFilters.metallib";
static const char *kVisionCoreMetallib =
    "/System/Library/PrivateFrameworks/VisionCore.framework/Versions/A/Resources/default.metallib";
static const char *kNeutrinoCoreMetallib =
    "/System/Library/PrivateFrameworks/NeutrinoCore.framework/Versions/A/Resources/default.metallib";
static const char *kPhotoImagingMetallib =
    "/System/Library/PrivateFrameworks/PhotoImaging.framework/Versions/A/Resources/default.metallib";
static const char *kPhotosUICoreMetallib =
    "/System/Library/PrivateFrameworks/PhotosUICore.framework/Versions/A/Resources/default.metallib";
static const char *kCMPhotoMetallib =
    "/System/Library/PrivateFrameworks/CMPhoto.framework/Versions/A/Resources/default.metallib";

static const char *kGpuSandboxPath =
    "/System/Volumes/Preboot/Cryptexes/App/System/Library/StagedFrameworks/Safari/"
    "WebKit.framework/Versions/A/Resources/com.apple.WebKit.GPUProcess.sb";
static const char *kGpuSandboxFallback =
    "/System/Library/Frameworks/WebKit.framework/Versions/A/Resources/com.apple.WebKit.GPUProcess.sb";
static const char *kIconServicesSandboxPath =
    "/System/Library/Sandbox/Profiles/com.apple.iconservicesagent.sb";

typedef int (*pfn_fsc_runtime_flush)(void);
typedef int (*pfn_fsc_runtime_stats)(nvmtl_fsc_stats_t *out);
typedef int (*pfn_fsc_runtime_export_ro_pair)(const char *dir, const char *basename);

typedef struct {
    void *driver_handle;
    id<MTLDevice> dev;
    pfn_fsc_runtime_flush fn_flush;
    pfn_fsc_runtime_stats fn_stats;
    pfn_fsc_runtime_export_ro_pair fn_export;
} DriverSession;

typedef struct {
    id<MTLLibrary> slLib;
    id<MTLLibrary> caLib;
    id<MTLLibrary> rbLib;
    id<MTLLibrary> irLib;
    id<MTLLibrary> ciDefLib;
    id<MTLLibrary> ciFiltLib;
    id<MTLLibrary> ciUberLib;
    id<MTLLibrary> cuiLib;
    /* Round 72 Tier 1 High-ROI libraries */
    id<MTLLibrary> wpSeqLib;
    id<MTLLibrary> wpMacLib;
    id<MTLLibrary> glDefLib;
    id<MTLLibrary> glPixLib;
    id<MTLLibrary> vtDefLib;
    id<MTLLibrary> maDefLib;
    id<MTLLibrary> vpDefLib;
    id<MTLLibrary> visDefLib;
    id<MTLLibrary> visFltLib;
    id<MTLLibrary> vcDefLib;
    id<MTLLibrary> ncDefLib;
    id<MTLLibrary> piDefLib;
    id<MTLLibrary> puDefLib;
    id<MTLLibrary> cmpDefLib;
} SystemLibs;

typedef struct {
    NSUInteger index;
    MTLDataType type;
    uint8_t bytes[16];
    size_t nbytes;
} FcOverride;

typedef struct {
    const char *lib_tag; /* "SL", "CA", "RB", "CI_DEF", "CI_FILT", "CI_UBER" */
    const char *vert_name;
    const char *frag_name; /* NULL or "NONE" for vertex-only (e.g. path_edges stencil) */
    bool blend_enabled;
    MTLPixelFormat pix_fmt0;
    MTLPixelFormat pix_fmt1; /* MTLPixelFormatInvalid for 1-RT */
    MTLPixelFormat depth_fmt;
    MTLPixelFormat stencil_fmt;
    bool request_reflection;
    const FcOverride *v_overrides;
    size_t v_override_count;
    const FcOverride *f_overrides;
    size_t f_override_count;
} RenderSpec;

typedef struct {
    const char *lib_tag;
    const char *kern_name;
    bool request_reflection;
} ComputeSpec;

static uint64_t now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ull + (uint64_t)ts.tv_nsec / 1000ull;
}

static int unlink_cb(const char *fpath, const struct stat *sb, int typeflag, struct FTW *ftwbuf) {
    (void)sb; (void)typeflag; (void)ftwbuf;
    return remove(fpath);
}

static void rm_rf_tmp(const char *path) {
    if (!path || strncmp(path, "/private/tmp/", 13) != 0) return;
    (void)nftw(path, unlink_cb, 32, FTW_DEPTH | FTW_PHYS);
}

static bool extract_macho_uuid_file(const char *path, char out_str[37]) {
    if (!path || !out_str) return false;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;
    uint8_t buf[16384];
    ssize_t n = pread(fd, buf, sizeof(buf), 0);
    close(fd);
    if (n < (ssize_t)sizeof(struct mach_header_64)) return false;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)buf;
    if (mh->magic != MH_MAGIC_64) return false;
    size_t off = sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds && off + sizeof(struct load_command) <= (size_t)n; i++) {
        const struct load_command *lc = (const struct load_command *)(buf + off);
        if (lc->cmdsize < sizeof(struct load_command) || off + lc->cmdsize > (size_t)n) break;
        if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) {
            const struct uuid_command *uc = (const struct uuid_command *)lc;
            snprintf(out_str, 37,
                     "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
                     uc->uuid[0], uc->uuid[1], uc->uuid[2], uc->uuid[3],
                     uc->uuid[4], uc->uuid[5], uc->uuid[6], uc->uuid[7],
                     uc->uuid[8], uc->uuid[9], uc->uuid[10], uc->uuid[11],
                     uc->uuid[12], uc->uuid[13], uc->uuid[14], uc->uuid[15]);
            return true;
        }
        off += lc->cmdsize;
    }
    return false;
}

static bool verify_no_live_gpubundles_loaded(const char *tag) {
    uint32_t cnt = _dyld_image_count();
    bool ok = true;
    for (uint32_t i = 0; i < cnt; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        if (strstr(nm, "/Library/GPUBundles/") != NULL) {
            fprintf(stderr, "[%s] FAIL: live /Library/GPUBundles image loaded instead of staged: %s\n",
                    tag, nm);
            ok = false;
        }
    }
    return ok;
}

static bool open_driver(const char *driver_path, DriverSession *out) {
    out->driver_handle = NULL;
    out->dev = nil;
    out->fn_flush = NULL;
    out->fn_stats = NULL;
    out->fn_export = NULL;
    void *h = dlopen(driver_path, RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        fprintf(stderr, "[prewarm] ERROR: dlopen(%s) failed: %s\n", driver_path, dlerror());
        return false;
    }
    Class devCls = NSClassFromString(@"NVMTLDevice");
    if (!devCls) {
        fprintf(stderr, "[prewarm] ERROR: NVMTLDevice class not found\n");
        return false;
    }
    Dl_info di;
    memset(&di, 0, sizeof(di));
    if (dladdr((__bridge const void *)devCls, &di) == 0 || !di.dli_fname) {
        fprintf(stderr, "[prewarm] ERROR: dladdr(NVMTLDevice) failed\n");
        return false;
    }
    if (strcmp(di.dli_fname, driver_path) != 0) {
        fprintf(stderr, "[prewarm] ERROR: NVMTLDevice resolved from %s (requested %s)\n",
                di.dli_fname, driver_path);
        return false;
    }
    io_service_t accel = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (accel == IO_OBJECT_NULL) {
        fprintf(stderr, "[prewarm] ERROR: IOServiceMatching(NMXAccel) returned IO_OBJECT_NULL\n");
        return false;
    }
    id<MTLDevice> dev = ((id (*)(id, SEL, mach_port_t))objc_msgSend)(
        [devCls alloc], @selector(initWithAcceleratorPort:), accel);
    IOObjectRelease(accel);
    if (!dev) {
        fprintf(stderr, "[prewarm] ERROR: initWithAcceleratorPort failed\n");
        return false;
    }
    out->driver_handle = h;
    out->dev = dev;
    out->fn_flush = (pfn_fsc_runtime_flush)dlsym(h, "nvmtl_fsc_runtime_flush");
    out->fn_stats = (pfn_fsc_runtime_stats)dlsym(h, "nvmtl_fsc_runtime_stats");
    out->fn_export = (pfn_fsc_runtime_export_ro_pair)dlsym(h, "nvmtl_fsc_runtime_export_ro_pair");
    if (!out->fn_flush || !out->fn_stats || !out->fn_export) {
        fprintf(stderr, "[prewarm] ERROR: missing runtime fscache symbols (flush=%p stats=%p export=%p)\n",
                (void *)out->fn_flush, (void *)out->fn_stats, (void *)out->fn_export);
        return false;
    }
    return verify_no_live_gpubundles_loaded("open_driver");
}

static id<MTLLibrary> lib_for_tag(const SystemLibs *libs, const char *tag) {
    if (strcmp(tag, "SL") == 0) return libs->slLib;
    if (strcmp(tag, "CA") == 0) return libs->caLib;
    if (strcmp(tag, "RB") == 0) return libs->rbLib;
    if (strcmp(tag, "IR") == 0) return libs->irLib;
    if (strcmp(tag, "CI_DEF") == 0) return libs->ciDefLib;
    if (strcmp(tag, "CI_FILT") == 0) return libs->ciFiltLib;
    if (strcmp(tag, "CI_UBER") == 0) return libs->ciUberLib;
    if (strcmp(tag, "CUI") == 0) return libs->cuiLib;
    if (strcmp(tag, "WP_SEQ") == 0) return libs->wpSeqLib;
    if (strcmp(tag, "WP_MAC") == 0) return libs->wpMacLib;
    if (strcmp(tag, "GL_DEF") == 0) return libs->glDefLib;
    if (strcmp(tag, "GL_PIX") == 0) return libs->glPixLib;
    if (strcmp(tag, "VT_DEF") == 0) return libs->vtDefLib;
    if (strcmp(tag, "MA_DEF") == 0) return libs->maDefLib;
    if (strcmp(tag, "VP_DEF") == 0) return libs->vpDefLib;
    if (strcmp(tag, "VIS_DEF") == 0) return libs->visDefLib;
    if (strcmp(tag, "VIS_FLT") == 0) return libs->visFltLib;
    if (strcmp(tag, "VC_DEF") == 0) return libs->vcDefLib;
    if (strcmp(tag, "NC_DEF") == 0) return libs->ncDefLib;
    if (strcmp(tag, "PI_DEF") == 0) return libs->piDefLib;
    if (strcmp(tag, "PU_DEF") == 0) return libs->puDefLib;
    if (strcmp(tag, "CMP_DEF") == 0) return libs->cmpDefLib;
    return nil;
}

static size_t mtl_data_type_bytes(MTLDataType dt) {
    switch (dt) {
        case MTLDataTypeBool:
        case MTLDataTypeChar:
        case MTLDataTypeUChar:   return 1;
        case MTLDataTypeBool2:
        case MTLDataTypeChar2:
        case MTLDataTypeUChar2:
        case MTLDataTypeShort:
        case MTLDataTypeUShort:
        case MTLDataTypeHalf:    return 2;
        case MTLDataTypeBool3:
        case MTLDataTypeChar3:
        case MTLDataTypeUChar3:  return 3;
        case MTLDataTypeBool4:
        case MTLDataTypeChar4:
        case MTLDataTypeUChar4:
        case MTLDataTypeShort2:
        case MTLDataTypeUShort2:
        case MTLDataTypeHalf2:
        case MTLDataTypeInt:
        case MTLDataTypeUInt:
        case MTLDataTypeFloat:   return 4;
        case MTLDataTypeShort3:
        case MTLDataTypeUShort3:
        case MTLDataTypeHalf3:   return 6;
        case MTLDataTypeShort4:
        case MTLDataTypeUShort4:
        case MTLDataTypeHalf4:
        case MTLDataTypeInt2:
        case MTLDataTypeUInt2:
        case MTLDataTypeFloat2:  return 8;
        case MTLDataTypeInt3:
        case MTLDataTypeUInt3:
        case MTLDataTypeFloat3:  return 12;
        case MTLDataTypeInt4:
        case MTLDataTypeUInt4:
        case MTLDataTypeFloat4:  return 16;
        default:                 return 4;
    }
}

static MTLVertexFormat vertex_format_for_data_type(MTLDataType dt) {
    switch (dt) {
        case MTLDataTypeFloat:   return MTLVertexFormatFloat;
        case MTLDataTypeFloat2:  return MTLVertexFormatFloat2;
        case MTLDataTypeFloat3:  return MTLVertexFormatFloat3;
        case MTLDataTypeFloat4:  return MTLVertexFormatFloat4;
        case MTLDataTypeHalf:    return MTLVertexFormatHalf2;
        case MTLDataTypeHalf2:   return MTLVertexFormatHalf2;
        case MTLDataTypeHalf3:   return MTLVertexFormatHalf3;
        case MTLDataTypeHalf4:   return MTLVertexFormatHalf4;
        case MTLDataTypeInt:     return MTLVertexFormatInt;
        case MTLDataTypeInt2:    return MTLVertexFormatInt2;
        case MTLDataTypeInt3:    return MTLVertexFormatInt3;
        case MTLDataTypeInt4:    return MTLVertexFormatInt4;
        case MTLDataTypeUInt:    return MTLVertexFormatUInt;
        case MTLDataTypeUInt2:   return MTLVertexFormatUInt2;
        case MTLDataTypeUInt3:   return MTLVertexFormatUInt3;
        case MTLDataTypeUInt4:   return MTLVertexFormatUInt4;
        case MTLDataTypeShort2:  return MTLVertexFormatShort2;
        case MTLDataTypeShort4:  return MTLVertexFormatShort4;
        case MTLDataTypeUShort2: return MTLVertexFormatUShort2;
        case MTLDataTypeUShort4: return MTLVertexFormatUShort4;
        case MTLDataTypeUChar4:  return MTLVertexFormatUChar4Normalized;
        default:                 return MTLVertexFormatFloat4;
    }
}

static NSUInteger vertex_format_bytes(MTLVertexFormat fmt) {
    switch (fmt) {
        case MTLVertexFormatFloat:
        case MTLVertexFormatInt:
        case MTLVertexFormatUInt:
        case MTLVertexFormatHalf2:
        case MTLVertexFormatShort2:
        case MTLVertexFormatUShort2:
        case MTLVertexFormatUChar4Normalized:
            return 4;
        case MTLVertexFormatFloat2:
        case MTLVertexFormatInt2:
        case MTLVertexFormatUInt2:
        case MTLVertexFormatHalf3:
        case MTLVertexFormatHalf4:
        case MTLVertexFormatShort4:
        case MTLVertexFormatUShort4:
            return 8;
        case MTLVertexFormatFloat3:
        case MTLVertexFormatInt3:
        case MTLVertexFormatUInt3:
            return 12;
        case MTLVertexFormatFloat4:
        case MTLVertexFormatInt4:
        case MTLVertexFormatUInt4:
        default:
            return 16;
    }
}

static MTLVertexDescriptor *build_vertex_descriptor_for_fn(id<MTLFunction> vfn) {
    if (!vfn) return nil;
    NSArray<MTLVertexAttribute *> *attrs = vfn.vertexAttributes;
    if (!attrs || attrs.count == 0) return nil;
    MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
    NSUInteger offset = 0;
    BOOL any = NO;
    for (MTLVertexAttribute *va in attrs) {
        if (!va.active) continue;
        NSUInteger idx = va.attributeIndex;
        if (idx >= 31) continue;
        MTLVertexFormat fmt = vertex_format_for_data_type(va.attributeType);
        NSUInteger sz = vertex_format_bytes(fmt);
        vd.attributes[idx].format = fmt;
        vd.attributes[idx].offset = offset;
        vd.attributes[idx].bufferIndex = 0;
        offset = (offset + sz + 3u) & ~(NSUInteger)3u;
        any = YES;
    }
    if (!any) return nil;
    vd.layouts[0].stride = (offset + 15u) & ~(NSUInteger)15u;
    vd.layouts[0].stepFunction = MTLVertexStepFunctionPerVertex;
    vd.layouts[0].stepRate = 1;
    return vd;
}

static void format_hex(const uint8_t *buf, size_t n, char *out) {
    static const char hx[] = "0123456789abcdef";
    for (size_t i = 0; i < n; i++) {
        out[i * 2] = hx[(buf[i] >> 4) & 0xF];
        out[i * 2 + 1] = hx[buf[i] & 0xF];
    }
    out[n * 2] = '\0';
}

static size_t parse_hex(const char *s, uint8_t *out, size_t cap) {
    size_t n = 0;
    while (n < cap && s[0] && s[1]) {
        unsigned int b = 0;
        if (sscanf(s, "%2x", &b) != 1) break;
        out[n++] = (uint8_t)b;
        s += 2;
    }
    return n;
}

/* Cold-phase loader: inspects functionConstantsDictionary, merges optional explicit FcOverrides
 * (non-zero presets), and records every (index:type:hexval) in outFcSpec so sandbox replay
 * NEVER invokes functionConstantsDictionary (0 libLLVM.dylib). */
static id<MTLFunction> load_function_cold_with_overrides(id<MTLLibrary> lib,
                                                         NSString *name,
                                                         const FcOverride *overrides,
                                                         size_t override_count,
                                                         NSString **outFcSpec) {
    if (outFcSpec) *outFcSpec = @"NONE";
    if (!lib || !name) return nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) return nil;

    NSDictionary<NSString *, MTLFunctionConstant *> *cdict = fn.functionConstantsDictionary;
    if ((!cdict || cdict.count == 0) && override_count == 0) {
        return fn;
    }

    MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableSet<NSNumber *> *setIndices = [NSMutableSet set];
    BOOL anySet = NO;

    /* 1. Apply explicit overrides first (using dictionary type when present). */
    NSMutableDictionary<NSNumber *, MTLFunctionConstant *> *byIdx = [NSMutableDictionary dictionary];
    for (MTLFunctionConstant *fc in cdict.allValues) {
        byIdx[@(fc.index)] = fc;
    }
    for (size_t i = 0; i < override_count; i++) {
        const FcOverride *ov = &overrides[i];
        MTLFunctionConstant *fc = byIdx[@(ov->index)];
        MTLDataType dt = fc ? fc.type : ov->type;
        size_t nb = mtl_data_type_bytes(dt);
        uint8_t val[64];
        memset(val, 0, sizeof(val));
        size_t copy_n = ov->nbytes < nb ? ov->nbytes : nb;
        if (copy_n > sizeof(val)) copy_n = sizeof(val);
        memcpy(val, ov->bytes, copy_n);
        [cv setConstantValue:val type:dt atIndex:ov->index];
        char hexbuf[130];
        format_hex(val, nb, hexbuf);
        [parts addObject:[NSString stringWithFormat:@"%lu:%lu:%s",
                          (unsigned long)ov->index, (unsigned long)dt, hexbuf]];
        [setIndices addObject:@(ov->index)];
        anySet = YES;
    }

    /* 2. Zero-fill any remaining required function constants not explicitly overridden. */
    NSArray<MTLFunctionConstant *> *sorted = [cdict.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(MTLFunctionConstant *a, MTLFunctionConstant *b) {
            if (a.index < b.index) return NSOrderedAscending;
            if (a.index > b.index) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    for (MTLFunctionConstant *fc in sorted) {
        if (!fc.required) continue;
        if ([setIndices containsObject:@(fc.index)]) continue;
        uint8_t zeros[64];
        memset(zeros, 0, sizeof(zeros));
        size_t nb = mtl_data_type_bytes(fc.type);
        [cv setConstantValue:zeros type:fc.type atIndex:fc.index];
        char hexbuf[130];
        format_hex(zeros, nb, hexbuf);
        [parts addObject:[NSString stringWithFormat:@"%lu:%lu:%s",
                          (unsigned long)fc.index, (unsigned long)fc.type, hexbuf]];
        anySet = YES;
    }

    if (!anySet) return fn;

    NSError *err = nil;
    id<MTLFunction> specFn = [lib newFunctionWithName:name constantValues:cv error:&err];
    if (specFn) {
        if (outFcSpec) *outFcSpec = [parts componentsJoinedByString:@","];
        return specFn;
    }
    return fn;
}

static id<MTLFunction> load_function_cold(id<MTLLibrary> lib,
                                          NSString *name,
                                          NSString **outFcSpec) {
    return load_function_cold_with_overrides(lib, name, NULL, 0, outFcSpec);
}

/* Warm/sandbox-phase loader: NEVER invokes functionConstantsDictionary (0 libLLVM). */
static id<MTLFunction> load_function_from_fc_spec(id<MTLLibrary> lib,
                                                  NSString *name,
                                                  const char *fc_spec) {
    if (!lib || !name) return nil;
    if (!fc_spec || !fc_spec[0] || strcmp(fc_spec, "NONE") == 0) {
        return [lib newFunctionWithName:name];
    }
    MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
    const char *p = fc_spec;
    while (*p) {
        unsigned long idx = 0, dt = 0;
        char hexbuf[130] = {0};
        int consumed = 0;
        if (sscanf(p, "%lu:%lu:%128[^,\n]%n", &idx, &dt, hexbuf, &consumed) == 3 && consumed > 0) {
            uint8_t val[64];
            memset(val, 0, sizeof(val));
            (void)parse_hex(hexbuf, val, sizeof(val));
            [cv setConstantValue:val type:(MTLDataType)dt atIndex:(NSUInteger)idx];
            p += consumed;
        } else if (sscanf(p, "%lu:%lu%n", &idx, &dt, &consumed) == 2 && consumed > 0) {
            uint8_t zeros[64];
            memset(zeros, 0, sizeof(zeros));
            [cv setConstantValue:zeros type:(MTLDataType)dt atIndex:(NSUInteger)idx];
            p += consumed;
        } else {
            break;
        }
        if (*p == ',') p++;
    }
    NSError *err = nil;
    return [lib newFunctionWithName:name constantValues:cv error:&err];
}

static void configure_render_desc_attachments(MTLRenderPipelineDescriptor *desc, const RenderSpec *sp) {
    if (sp->pix_fmt0 != MTLPixelFormatInvalid) {
        desc.colorAttachments[0].pixelFormat = sp->pix_fmt0;
        if (sp->blend_enabled) {
            desc.colorAttachments[0].blendingEnabled = YES;
            desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
            desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
            desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
            desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
            desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
    }
    if (sp->pix_fmt1 != MTLPixelFormatInvalid) {
        desc.colorAttachments[1].pixelFormat = sp->pix_fmt1;
    }
    if (sp->depth_fmt != MTLPixelFormatInvalid) {
        desc.depthAttachmentPixelFormat = sp->depth_fmt;
    }
    if (sp->stencil_fmt != MTLPixelFormatInvalid) {
        desc.stencilAttachmentPixelFormat = sp->stencil_fmt;
    }
}

static id<MTLRenderPipelineState> compile_render_spec_cold(
    id<MTLDevice> dev,
    const SystemLibs *libs,
    NSMutableDictionary<NSString *, id<MTLFunction>> *fnCache,
    NSMutableDictionary<NSString *, NSString *> *fcSpecCache,
    const RenderSpec *sp,
    NSString **outVFcSpec,
    NSString **outFFcSpec,
    NSError **outErr) {
    id<MTLLibrary> lib = lib_for_tag(libs, sp->lib_tag);
    if (!lib) return nil;

    id<MTLFunction> vfn = nil;
    NSString *vspec = @"NONE";
    if (sp->v_override_count > 0) {
        vfn = load_function_cold_with_overrides(lib, @(sp->vert_name),
                                                sp->v_overrides, sp->v_override_count, &vspec);
    } else {
        NSString *vk = [NSString stringWithFormat:@"%s:%s", sp->lib_tag, sp->vert_name];
        vfn = fnCache[vk];
        if (!vfn) {
            vfn = load_function_cold(lib, @(sp->vert_name), &vspec);
            if (vfn) {
                fnCache[vk] = vfn;
                fcSpecCache[vk] = vspec ?: @"NONE";
            }
        } else {
            vspec = fcSpecCache[vk] ?: @"NONE";
        }
    }
    if (!vfn) return nil;

    id<MTLFunction> ffn = nil;
    NSString *fspec = @"NONE";
    bool hasFrag = (sp->frag_name && sp->frag_name[0] && strcmp(sp->frag_name, "NONE") != 0);
    if (hasFrag) {
        if (sp->f_override_count > 0) {
            ffn = load_function_cold_with_overrides(lib, @(sp->frag_name),
                                                    sp->f_overrides, sp->f_override_count, &fspec);
        } else {
            NSString *fk = [NSString stringWithFormat:@"%s:%s", sp->lib_tag, sp->frag_name];
            ffn = fnCache[fk];
            if (!ffn) {
                ffn = load_function_cold(lib, @(sp->frag_name), &fspec);
                if (ffn) {
                    fnCache[fk] = ffn;
                    fcSpecCache[fk] = fspec ?: @"NONE";
                }
            } else {
                fspec = fcSpecCache[fk] ?: @"NONE";
            }
        }
        if (!ffn) return nil;
    }

    if (outVFcSpec) *outVFcSpec = vspec ?: @"NONE";
    if (outFFcSpec) *outFFcSpec = fspec ?: @"NONE";

    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = vfn;
    desc.fragmentFunction = ffn;
    MTLVertexDescriptor *vd = build_vertex_descriptor_for_fn(vfn);
    if (vd) desc.vertexDescriptor = vd;
    configure_render_desc_attachments(desc, sp);

    if (sp->request_reflection) {
        MTLRenderPipelineReflection *refl = nil;
        return [dev newRenderPipelineStateWithDescriptor:desc
                                                 options:(MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo)
                                              reflection:&refl
                                                   error:outErr];
    }
    return [dev newRenderPipelineStateWithDescriptor:desc error:outErr];
}

static id<MTLRenderPipelineState> replay_render_spec_warm(
    id<MTLDevice> dev,
    const SystemLibs *libs,
    NSMutableDictionary<NSString *, id<MTLFunction>> *fnCache,
    const RenderSpec *sp,
    const char *v_fc_spec,
    const char *f_fc_spec,
    NSError **outErr) {
    id<MTLLibrary> lib = lib_for_tag(libs, sp->lib_tag);
    if (!lib) return nil;

    NSString *vk = [NSString stringWithFormat:@"%s:%s:%s", sp->lib_tag, sp->vert_name, v_fc_spec];
    id<MTLFunction> vfn = fnCache[vk];
    if (!vfn) {
        vfn = load_function_from_fc_spec(lib, @(sp->vert_name), v_fc_spec);
        if (vfn) fnCache[vk] = vfn;
    }
    if (!vfn) return nil;

    id<MTLFunction> ffn = nil;
    bool hasFrag = (sp->frag_name && sp->frag_name[0] && strcmp(sp->frag_name, "NONE") != 0);
    if (hasFrag) {
        NSString *fk = [NSString stringWithFormat:@"%s:%s:%s", sp->lib_tag, sp->frag_name, f_fc_spec];
        ffn = fnCache[fk];
        if (!ffn) {
            ffn = load_function_from_fc_spec(lib, @(sp->frag_name), f_fc_spec);
            if (ffn) fnCache[fk] = ffn;
        }
        if (!ffn) return nil;
    }

    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = vfn;
    desc.fragmentFunction = ffn;
    MTLVertexDescriptor *vd = build_vertex_descriptor_for_fn(vfn);
    if (vd) desc.vertexDescriptor = vd;
    configure_render_desc_attachments(desc, sp);

    if (sp->request_reflection) {
        MTLRenderPipelineReflection *refl = nil;
        return [dev newRenderPipelineStateWithDescriptor:desc
                                                 options:(MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo)
                                              reflection:&refl
                                                   error:outErr];
    }
    return [dev newRenderPipelineStateWithDescriptor:desc error:outErr];
}

typedef struct {
    const char *lib;
    const char *v;
    const char *f;
} RenderPair;

/* 1. Curated common macOS Tahoe system render pairs (SkyLight + QuartzCore, 3 formats x 2 blends). */
static const RenderPair kRenderPairs[] = {
    /* --- SkyLight copy / composite / blur / shadow pipelines --- */
    { "SL", "SimpleVertex",                "SimpleTextureFragment" },
    { "SL", "SimpleVertex",                "SimpleTextureFragmentUV" },
    { "SL", "SimpleVertex",                "SimpleTextureTintFragment" },
    { "SL", "SimpleVertex",                "SimpleTextureEDRFragment" },
    { "SL", "SimpleVertex",                "SimpleTextureScaleToSDRFragment" },
    { "SL", "SimpleVertex",                "AlphaTextureFragment" },
    { "SL", "SimpleVertex",                "SimpleColorFragment" },
    { "SL", "SimpleVertex",                "SimpleGrayscale" },
    { "SL", "SimpleVertex",                "InPlaceAlphaUnpremultiply" },
    { "SL", "SimpleVertex",                "InPlaceSover" },
    { "SL", "SimpleVertex",                "InPlaceColorOrClampEDR" },
    { "SL", "SimpleVertex",                "GroupFadeTextureFragment" },
    { "SL", "SimpleColorVertex",           "SimpleColorFragment" },
    { "SL", "SimpleTextureLightingVertex", "SimpleTextureLightingFragment" },
    { "SL", "SimpleMeshVertex",            "SimpleTextureFragment" },
    { "SL", "SimpleVertexShadow",          "ShadowHorizontalBlurFragment" },
    { "SL", "SimpleVertexShadow",          "ShadowVerticalBlurFragment" },
    { "SL", "SimpleVertexShadow",          "ShadowVerticalBlurRGBAFragment" },
    { "SL", "SimpleVertexShadow",          "ShadowCompositeFragment" },
    { "SL", "BlurCompositeVertex",         "BlurComposite" },
    { "SL", "UberCompositeVertex",         "UberCompositeFragment" },
    { "SL", "UberCompositeVertex",         "UberResampleLanczosFragmentBGRA" },

    /* --- QuartzCore common UI vertex/fragment pipelines (FP32 _lpf & FP16 _lph) --- */
    { "CA", "image_rect_blit_vert_lpf",    "image_rect_blit_frag_lpf" },
    { "CA", "image_rect_blit_vert_lph",    "image_rect_blit_frag_lph" },
    { "CA", "buffer_image_blit_vert_lpf",  "buffer_image_blit_frag_lpf" },
    { "CA", "buffer_image_blit_vert_lph",  "buffer_image_blit_frag_lph" },
    { "CA", "std_vert0_lpf",               "inplace_copy_lpf" },
    { "CA", "std_vert0_lph",               "inplace_copy_lph" },
    { "CA", "std_vert0_lpf",               "attachment_clear_frag_lpf" },
    { "CA", "std_vert0_lph",               "attachment_clear_frag_lph" },
    { "CA", "std_vert0_lpf",               "edr_scale_lpf" },
    { "CA", "std_vert0_lph",               "edr_scale_lph" },
    { "CA", "upsample_vert_lpf",           "upsample_frag_lpf" },
    { "CA", "upsample_vert_lph",           "upsample_frag_lph" },
    { "CA", "downsample_blur_vert_lpf",    "downsample_blur_2_frag_lpf" },
    { "CA", "downsample_blur_vert_lpf",    "downsample_blur_4_frag_lpf" },
    { "CA", "downsample_blur_vert_lpf",    "downsample_4_frag_lpf" },
    { "CA", "downsample_blur_vert_lpf",    "downsample_8_frag_lpf" },
    { "CA", "downsample_blur_vert_lph",    "downsample_blur_2_frag_lph" },
    { "CA", "downsample_blur_vert_lph",    "downsample_blur_4_frag_lph" },
    { "CA", "std_vert0_lpf",               "single_pass_blur_3_lpf" },
    { "CA", "std_vert0_lph",               "single_pass_blur_3_lph" },
    { "CA", "std_vert0_lpf",               "narrow_blur_7_frag_lpf" },
    { "CA", "std_vert0_lpf",               "narrow_blur_11_frag_lpf" },
    { "CA", "std_vert0_lpf",               "narrow_blur_15_frag_lpf" },
    { "CA", "std_vert0_lph",               "narrow_blur_7_frag_lph" },
    { "CA", "std_vert0_lph",               "narrow_blur_11_frag_lph" },
    { "CA", "variable_blur_vert_lpf",      "variable_blur_frag_lpf" },
    { "CA", "variable_blur_vert_lph",      "variable_blur_frag_lph" },
    { "CA", "std_vert0_lpf",               "glass_background_lpf" },
    { "CA", "std_vert0_lpf",               "glass_foreground_lpf" },
    { "CA", "std_vert0_lph",               "glass_background_lph" },
    { "CA", "std_vert0_lph",               "glass_foreground_lph" },
    { "CA", "std_vert0_lpf",               "glass_background_sdf_lpf" },
    { "CA", "std_vert0_lpf",               "glass_background_sdf_no_bleed_lpf" },
    { "CA", "std_vert0_lpf",               "glass_foreground_sdf_lpf" },
    { "CA", "std_vert0_lph",               "glass_background_sdf_lph" },
    { "CA", "std_vert0_lph",               "glass_background_sdf_no_bleed_lph" },
    { "CA", "std_vert0_lph",               "glass_foreground_sdf_lph" },
    { "CA", "path_rect_vert_lpf",          "path_rect_frag_lpf" },
    { "CA", "path_rect_vert_lph",          "path_rect_frag_lph" },
    { "CA", "path_blit_vert_lpf",          "path_blit_frag_lpf" },
    { "CA", "path_blit_vert_lph",          "path_blit_frag_lph" },
    { "CA", "stroke_line_vert_lpf",        "stroke_line_frag_lpf" },
    { "CA", "stroke_line_vert_lph",        "stroke_line_frag_lph" },
    { "CA", "std_vert0_lpf",               "axial_shading_frag_lpf" },
    { "CA", "std_vert0_lpf",               "radial_shading_frag_lpf" },
    { "CA", "std_vert1_lph",               "axial_shading_frag_lph" },
    { "CA", "std_vert1_lph",               "radial_shading_frag_lph" },
    { "CA", "asg_vert_lpf",                "asg_frag_lpf" },
    { "CA", "asg_vert_lph",                "asg_frag_lph" },
    { "CA", "read_surf_vert",              "read_surf_frag" },
};

/* 2. QuartzCore CASDFGenerator SDF / Jump-Flooding pipelines (opaque; RGBA16F, R16F, BGRA8). */
static const RenderPair kQuartzCoreSdfPairs[] = {
    { "CA", "sdf_filter_vert_lpf",         "brim_init_lpf" },
    { "CA", "sdf_filter_vert_lpf",         "brim_jump_lpf" },
    { "CA", "sdf_filter_vert_lpf",         "brim_outline_lpf" },
    { "CA", "sdf_filter_vert_lpf",         "sdf_gen_field_lpf" },
    { "CA", "sdf_filter_vert_lpf",         "sdf_gen_gradients_lpf" },
    { "CA", "sdf_filter_vert_lph",         "brim_init_lph" },
    { "CA", "sdf_filter_vert_lph",         "brim_jump_lph" },
    { "CA", "sdf_filter_vert_lph",         "brim_outline_lph" },
    { "CA", "sdf_filter_vert_lph",         "sdf_gen_field_lph" },
    { "CA", "sdf_filter_vert_lph",         "sdf_gen_gradients_lph" },
};

/* Helpers for concise FcOverride declarations */
#define FC_BOOL(idx, v)     { (idx), MTLDataTypeBool,   { (uint8_t)((v) ? 1 : 0) }, 1 }
#define FC_U8(idx, v)       { (idx), MTLDataTypeUChar,  { (uint8_t)(v) }, 1 }
#define FC_U8X4(idx,a,b,c,d){ (idx), MTLDataTypeUChar4, { (uint8_t)(a),(uint8_t)(b),(uint8_t)(c),(uint8_t)(d) }, 4 }
#define FC_U32X4(idx,w0,w1,w2,w3) { (idx), MTLDataTypeUInt4, { \
    (uint8_t)((w0) & 0xFFu), (uint8_t)(((w0)>>8)&0xFFu), (uint8_t)(((w0)>>16)&0xFFu), (uint8_t)(((w0)>>24)&0xFFu), \
    (uint8_t)((w1) & 0xFFu), (uint8_t)(((w1)>>8)&0xFFu), (uint8_t)(((w1)>>16)&0xFFu), (uint8_t)(((w1)>>24)&0xFFu), \
    (uint8_t)((w2) & 0xFFu), (uint8_t)(((w2)>>8)&0xFFu), (uint8_t)(((w2)>>16)&0xFFu), (uint8_t)(((w2)>>24)&0xFFu), \
    (uint8_t)((w3) & 0xFFu), (uint8_t)(((w3)>>8)&0xFFu), (uint8_t)(((w3)>>16)&0xFFu), (uint8_t)(((w3)>>24)&0xFFu) \
}, 16 }

/* 3. QuartzCore Generic Ubershader & Common Fixed-Pipeline FC Presets (from live Tahoe
 *    Terminal / Safari / WebKit.GPU / ActivityMonitor / SystemProfiler RW miss telemetry). */
static const FcOverride kCaVertGen[]    = { FC_BOOL(0, 1), FC_BOOL(1, 1) };
static const FcOverride kCaVertTc0[]    = { FC_U8(53, 1) };
static const FcOverride kCaVertTc01[]   = { FC_U8(53, 1), FC_U8(54, 1) };
static const FcOverride kCaVertVlay1[]  = { FC_U8(3, 1) };

/* Generic ubershader fragment preset (~835 KiB PSO loaded on startup by every CA Metal app!) */
static const FcOverride kCaFragGeneric[] = {
    FC_BOOL(0, 1),  FC_BOOL(4, 1),  FC_U8(5, 1),    FC_BOOL(7, 1),  FC_BOOL(8, 1),
    FC_BOOL(9, 1),  FC_BOOL(10, 1), FC_BOOL(11, 1), FC_BOOL(15, 1), FC_BOOL(16, 1),
    FC_BOOL(17, 1), FC_BOOL(18, 1), FC_BOOL(19, 1), FC_BOOL(20, 1), FC_BOOL(21, 1),
    FC_BOOL(22, 1), FC_BOOL(23, 1), FC_BOOL(24, 1), FC_BOOL(25, 1), FC_BOOL(26, 1),
    FC_BOOL(27, 1),
};
/* Solid / dest clear / copy */
static const FcOverride kCaFragDest1[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(35, 1),
};
/* Solid fill + blend 62 */
static const FcOverride kCaFragSolidB62[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(29, 62),
};
/* Vertex color (layout=1, tex_fn=13) + blend 62 */
static const FcOverride kCaFragVcolB62[] = {
    FC_U8(3, 1), FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(28, 13), FC_U8(29, 62),
};
/* Vertex color + blend 28 + dest_count 1 */
static const FcOverride kCaFragVcolB28[] = {
    FC_U8(3, 1), FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(28, 13), FC_U8(29, 28), FC_U8(35, 1),
};
/* Single-plane texture + blend 62 (#1 most frequent CA layer composite) */
static const FcOverride kCaFragTex1B62[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 1), FC_U8(29, 62), FC_U8(32, 1), FC_U8(51, 1), FC_U8(53, 1),
};
/* Single-plane texture + coord_fn=5 + blend 62 */
static const FcOverride kCaFragTex1C5B62[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 1), FC_U8(29, 62), FC_U8(32, 1), FC_U8(49, 5), FC_U8(51, 1), FC_U8(53, 1),
};
/* Single-plane texture + blend 59 + dest 1 */
static const FcOverride kCaFragTex1B59[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 1), FC_U8(29, 59), FC_U8(32, 1), FC_U8(35, 1), FC_U8(51, 1), FC_U8(53, 1),
};
/* Single-plane texture + tex_fn 3 / 11 / 20 + blend 62 */
static const FcOverride kCaFragTex1Fn3B62[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 3), FC_U8(29, 62), FC_U8(32, 1), FC_U8(51, 1), FC_U8(53, 1),
};
static const FcOverride kCaFragTex1Fn11B62[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 11), FC_U8(29, 62), FC_U8(32, 1), FC_U8(51, 1), FC_U8(53, 1),
};
static const FcOverride kCaFragTex1Fn20B62[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 20), FC_U8(29, 62), FC_U8(32, 1), FC_U8(51, 1), FC_U8(53, 1),
};
/* Single-plane texture + color matrix (5,1,5,0) + blend 62 */
static const FcOverride kCaFragTex1ColorMat[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1), FC_BOOL(23, 1),
    FC_U8(28, 1), FC_U8(29, 62), FC_U8(32, 1), FC_U8(51, 1), FC_U8(53, 1),
    FC_U8(57, 3), FC_U8X4(59, 5, 1, 5, 0),
};
/* Single-plane texture + img_fn=25 / 10 / 15 + blend 62 */
static const FcOverride kCaFragTex1Img25[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 1), FC_U8(29, 62), FC_U8(32, 1), FC_U8(47, 25), FC_U8(51, 1), FC_U8(53, 1),
};
static const FcOverride kCaFragImg10Fn1[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(28, 1), FC_U8(29, 62), FC_U8(32, 1), FC_U8(47, 10), FC_U8(53, 1),
};
static const FcOverride kCaFragImg10Fn3[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(28, 3), FC_U8(29, 62), FC_U8(32, 1), FC_U8(47, 10), FC_U8(53, 1),
};
static const FcOverride kCaFragImg15Fn3[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(28, 3), FC_U8(29, 62), FC_U8(32, 1), FC_U8(47, 15), FC_U8(53, 1),
};
/* Two-image composite (image_count=2, tc0=1, tc1=1) */
static const FcOverride kCaFragImg2[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_U8(28, 6), FC_U8(29, 62), FC_U8(32, 2),
    FC_U8(47, 10), FC_U8(48, 10), FC_U8(53, 1), FC_U8(54, 1),
};
/* Noise dithering texture + blend 62 */
static const FcOverride kCaFragNoise32[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(8, 1), FC_BOOL(21, 1), FC_U8(29, 62), FC_U8(36, 32),
};
/* Unbounded range (EDR/HDR) single-plane texture */
static const FcOverride kCaFragTex1Edr[] = {
    FC_BOOL(4, 1), FC_U8(5, 1), FC_BOOL(7, 1), FC_BOOL(15, 1),
    FC_U8(28, 1), FC_U8(29, 62), FC_U8(32, 1), FC_BOOL(39, 1), FC_U8(51, 1), FC_U8(53, 1),
};

typedef struct {
    const char *vname;
    const char *fname;
    const FcOverride *v_ov;
    size_t v_cnt;
    const FcOverride *f_ov;
    size_t f_cnt;
    bool opaque_only;
} CaFcPreset;

#define ARR_CNT(a) (sizeof(a) / sizeof((a)[0]))
static const CaFcPreset kCaFcPresets[] = {
    /* Generic ubershader (uses fc_framebuffer_fetch=1 programmable blend -> opaque PSO only;
     * compiled on startup by Terminal/Safari/WebKit.GPU/etc. in BGRA8 & RGBA16F). */
    { "fixed_vert_lph_gen", "fixed_frag_lph_cpf", kCaVertGen,   ARR_CNT(kCaVertGen),   kCaFragGeneric,     ARR_CNT(kCaFragGeneric),     true  },
    /* Common specialized fixed_vert_lph_spc + fixed_frag_lph_cph presets */
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", NULL,         0,                     kCaFragDest1,       ARR_CNT(kCaFragDest1),       true  },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", NULL,         0,                     kCaFragSolidB62,    ARR_CNT(kCaFragSolidB62),    false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", NULL,         0,                     kCaFragNoise32,     ARR_CNT(kCaFragNoise32),     false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertVlay1, ARR_CNT(kCaVertVlay1), kCaFragVcolB62,     ARR_CNT(kCaFragVcolB62),     false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertVlay1, ARR_CNT(kCaVertVlay1), kCaFragVcolB28,     ARR_CNT(kCaFragVcolB28),     false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1B62,     ARR_CNT(kCaFragTex1B62),     false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1C5B62,   ARR_CNT(kCaFragTex1C5B62),   false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1B59,     ARR_CNT(kCaFragTex1B59),     false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1Fn3B62,  ARR_CNT(kCaFragTex1Fn3B62),  false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1Fn11B62, ARR_CNT(kCaFragTex1Fn11B62), false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1Fn20B62, ARR_CNT(kCaFragTex1Fn20B62), false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1ColorMat,ARR_CNT(kCaFragTex1ColorMat),false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1Img25,   ARR_CNT(kCaFragTex1Img25),   false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragImg10Fn1,    ARR_CNT(kCaFragImg10Fn1),    false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragImg10Fn3,    ARR_CNT(kCaFragImg10Fn3),    false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragImg15Fn3,    ARR_CNT(kCaFragImg15Fn3),    false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc01,  ARR_CNT(kCaVertTc01),  kCaFragImg2,        ARR_CNT(kCaFragImg2),        false },
    { "fixed_vert_lph_spc", "fixed_frag_lph_cph", kCaVertTc0,   ARR_CNT(kCaVertTc0),   kCaFragTex1Edr,     ARR_CNT(kCaFragTex1Edr),     false },
};

/* 4. Expanded RenderBox UI / Filter / Custom / Path-Edges / Accumulator pairs (BGRA8 & RGBA16F).
 *    Note: custom_fn / visible-function-table linked RenderBox pipelines (primitive_custom_*,
 *    filter_custom_*, accumulator_custom_*, custom_effect_*) are compiled directly via real
 *    IconServices/IconRendering/RenderBox execution in Phase 0 (iconservices-prewarm). */
static const RenderPair kRenderBoxPairs[] = {
    { "RB", "primitive__vertex",                "primitive_color_fragment" },
    { "RB", "primitive__vertex",                "primitive_coverage_fragment" },
    { "RB", "primitive_gradient_vertex",        "primitive_gradient_fragment" },
    { "RB", "primitive_image_vertex",           "primitive_image_fragment" },
    { "RB", "plane__vertex",                    "plane_color_fragment" },
    { "RB", "plane_image_stretch_vertex",       "plane_image_stretch_fragment" },
    { "RB", "primitive__vertex",                "accumulator_color_fragment" },
    { "RB", "primitive__vertex",                "accumulator_coverage_fragment" },
    { "RB", "accumulator_gradient_vertex",      "accumulator_gradient_fragment" },
    { "RB", "accumulator_image_vertex",         "accumulator_image_fragment" },
    { "RB", "accumulator_mesh_gradient_vertex", "accumulator_mesh_gradient_fragment" },
    { "RB", "path_interior_vertex",             "path_interior_fragment" },
    { "RB", "path_exterior_vertex",             "path_exterior_fragment" },
    { "RB", "path_distance_vertex",             "path_distance_fragment" },
    { "RB", "stroke_lines_vertex",              "stroke_lines_fragment" },
    { "RB", "stroke_joins_vertex",              "stroke_joins_fragment" },
    { "RB", "stroke_particles_vertex",          "stroke_particles_fragment" },
    { "RB", "mask__vertex",                     "mask_color_fragment" },
    { "RB", "mask__vertex",                     "mask_coverage_fragment" },
    { "RB", "mask__vertex",                     "mask_accumulate_fragment" },
    { "RB", "mask_gradient_vertex",             "mask_gradient_fragment" },
    { "RB", "mask_image_vertex",                "mask_image_fragment" },
    { "RB", "alpha_effect_vertex",              "alpha_effect_fragment" },
    { "RB", "custom_effect_vertex",             "alpha_effect_fragment" },
    { "RB", "uber_vertex",                      "uber_resolve_fragment" },
};

/* Opaque RenderBox full-screen filter / resolve passes (BGRA8 & RGBA16F, blend=0). */
static const RenderPair kRenderBoxOpaquePairs[] = {
    { "RB", "plane__vertex",                    "filter_blur_fragment" },
    { "RB", "plane__vertex",                    "filter_color_fragment" },
    { "RB", "plane__vertex",                    "filter_distance_fragment" },
    { "RB", "plane__vertex",                    "resolve_color_fragment" },
    { "RB", "plane__vertex",                    "resolve_sample_fragment" },
    { "RB", "plane__vertex",                    "resolve_inplace_fragment" },
    { "RB", "plane__vertex",                    "spill_fragment" },
};

/* 5. High-hit non-zero RB::Shader::Constant::_shader_state (uint4 at FC index 0) presets
 *    extracted from live Dock + iconservicesagent RW miss telemetry (has_clip_coverage,
 *    extended_color, floating_point_color, has_blend, filter_blur, filter_distance, etc.). */
typedef struct {
    const char *vname;
    const char *fname;
    uint32_t s0, s1, s2, s3;
    MTLPixelFormat fmt0;
    MTLPixelFormat fmt1;
    MTLPixelFormat stencil_fmt;
    bool blend;
} RbStatePreset;

static const RbStatePreset kRbStatePresets[] = {
    /* primitive_image (Dock + iconservicesagent top hit!) */
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00400087u, 0x00000013u, 0x00005473u, 0x00000030u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00440447u, 0x00000002u, 0x0000545au, 0x0000000cu, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00400087u, 0x00000002u, 0x00005450u, 0x0000000cu, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00440447u, 0x00000002u, 0x0008540au, 0x0000000cu, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x10400047u, 0x0000002cu, 0x00005473u, 0x0000003du, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00410087u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00410047u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00440447u, 0x0000002bu, 0x00005473u, 0x0000003du, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00440447u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00450447u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00640447u, 0x00000002u, 0x00005450u, 0x0000000cu, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00650447u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    /* primitive_color & primitive_coverage & primitive_gradient & plane_color */
    { "primitive__vertex",         "primitive_color_fragment",    0x00010045u, 0x00000000u, 0x00005473u, 0x00000035u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive__vertex",         "primitive_color_fragment",    0x00011145u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive__vertex",         "primitive_color_fragment",    0x00014945u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive__vertex",         "primitive_coverage_fragment", 0x00000084u, 0x00000013u, 0x00005473u, 0x00000030u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive__vertex",         "primitive_coverage_fragment", 0x00000144u, 0x00000013u, 0x00005473u, 0x00000030u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive__vertex",         "primitive_coverage_fragment", 0x00004d44u, 0x00000015u, 0x00005473u, 0x00000032u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_gradient_vertex", "primitive_gradient_fragment", 0x00000046u, 0x00000000u, 0x00005473u, 0x00000034u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "primitive_gradient_vertex", "primitive_gradient_fragment", 0x06c11146u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, true  },
    { "plane__vertex",             "plane_color_fragment",        0x00000002u, 0x00000000u, 0x00005473u, 0x00000034u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "plane_color_fragment",        0x00000002u, 0x00000000u, 0x00005450u, 0x00000004u, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    /* filter_distance (Dock/iconservicesagent SDF + 2-RT cfmt 97+83 = RGBA16F + RG16F!) */
    { "plane__vertex",             "filter_distance_fragment",    0x0000001fu, 0x00000000u, 0x00005473u, 0x00000034u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_distance_fragment",    0x0008001fu, 0x00000000u, 0x00004041u, 0x00000034u, MTLPixelFormatRG16Float,   MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_distance_fragment",    0x000c001fu, 0x00000000u, 0x00004041u, 0x00000034u, MTLPixelFormatRG16Float,   MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_distance_fragment",    0x0010001fu, 0x00000000u, 0x00004041u, 0x00000034u, MTLPixelFormatRG16Float,   MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_distance_fragment",    0x0018001fu, 0x00000000u, 0x00004041u, 0x00000034u, MTLPixelFormatRG16Float,   MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_distance_fragment",    0x0024001fu, 0x00000000u, 0x00005473u, 0x00000034u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    /* filter_blur & filter_color */
    { "plane__vertex",             "filter_blur_fragment",        0x0810001eu, 0x00000000u, 0x00004041u, 0x00000034u, MTLPixelFormatRG16Float,   MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_blur_fragment",        0x0f14001eu, 0x00000000u, 0x00004050u, 0x00000004u, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_blur_fragment",        0x0f14001eu, 0x00000000u, 0x00005450u, 0x00000004u, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    { "plane__vertex",             "filter_color_fragment",       0x0000001cu, 0x00000000u, 0x00005450u, 0x00000004u, MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,   MTLPixelFormatInvalid, false },
    /* 2-RT (cfmt 97+83 = RGBA16Float + RG16Float) & Stencil RenderBox descriptors */
    { "primitive_image_vertex",    "primitive_image_fragment",    0x00440447u, 0x00000002u, 0x00005473u, 0x0000003cu, MTLPixelFormatRGBA16Float, MTLPixelFormatRG16Float, MTLPixelFormatInvalid, true  },
    { "primitive__vertex",         "primitive_color_fragment",    0x00010045u, 0x00000000u, 0x00005473u, 0x00000035u, MTLPixelFormatRGBA16Float, MTLPixelFormatRG16Float, MTLPixelFormatInvalid, true  },
    { "plane__vertex",             "plane_color_fragment",        0x00000002u, 0x00000000u, 0x00005473u, 0x00000034u, MTLPixelFormatRGBA16Float, MTLPixelFormatRG16Float, MTLPixelFormatStencil8, false },
    { "path_edges_vertex",         "NONE",                        0x00000000u, 0x00000000u, 0x00000000u, 0x00000000u, MTLPixelFormatInvalid,     MTLPixelFormatInvalid,   MTLPixelFormatStencil8, false },
    { "path_edges_vertex",         "NONE",                        0x00000000u, 0x00000000u, 0x00000000u, 0x00000000u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatStencil8, false },
    { "path_interior_vertex",      "path_interior_fragment",      0x00000000u, 0x00000000u, 0x00000000u, 0x00000000u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatStencil8, true  },
    { "path_exterior_vertex",      "path_exterior_fragment",      0x00000000u, 0x00000000u, 0x00000000u, 0x00000000u, MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,   MTLPixelFormatStencil8, true  },
};

/* 6. QuartzCore + CoreImage compute kernels (compiled with reflection so ANM1/MTG1 LIB_INDEX
 *    records are cached in system_functions.{list,data}!). */
static const ComputeSpec kComputeSpecs[] = {
    /* QuartzCore compute kernels */
    { "CA",      "variable_blur_downsample_compute",    true  },
    { "CA",      "read_write_surf_compute",             true  },
    { "CA",      "compute_apl",                         true  },
    { "CA",      "compute_apl_fast",                    true  },
    { "CA",      "rgb_to_420f",                         true  },
    { "CA",      "compute_average_luma",                true  },
    { "CA",      "compute_sum_luma",                    true  },
    { "CA",      "dynamic_system_ootf_decimate",        true  },
    /* CoreImage default.metallib common compute kernels (with LIB_INDEX reflection) */
    { "CI_DEF",  "convert_rgb8_to_rgba8_texture",       true  },
    { "CI_DEF",  "convert_rgb8_to_rgba8_buffer",        true  },
    { "CI_DEF",  "nearestNeighborDownsampling",         true  },
    { "CI_DEF",  "halfToAlphaBL",                       true  },
    { "CI_DEF",  "halfToAlphaBL_RWS",                   true  },
    { "CI_DEF",  "kernel_InitialConversion",            true  },
    { "CI_DEF",  "kernel_PyramidGenerateLevel",         true  },
};

/* 7. Round 72 Tier 1 High-ROI render pairs (Wallpaper AppExes, AppleMetalOpenGLRenderer,
 *    VideoToolbox, CMPhoto) — kept compact (BGRA8Unorm opaque, plus RGBA16Float for Wallpaper)
 *    so unified RO cache stays under the 2,867-entry shard threshold (~27-30 MiB). */
static const RenderPair kTier1WallpaperRenderPairs[] = {
    { "WP_SEQ", "drawVertex",           "drawFragment" },
    { "WP_SEQ", "screenTriangleVertex", "backgroundFragment" },
    { "WP_MAC", "pixelVertex",          "pixelFragment" },
    { "WP_MAC", "pixelVertex",          "shadowFragment" },
    { "WP_MAC", "backgroundVertex",     "backgroundFragment" },
};

static const RenderPair kTier1SingleFmtRenderPairs[] = {
    /* AppleMetalOpenGLRenderer core blit/clear/resolve pipelines */
    { "GL_DEF",  "clearVertex",          "clearFragment" },
    { "GL_DEF",  "texturedVertex2D",     "texturedFragment2DFloat" },
    { "GL_DEF",  "texturedVertex2D",     "texturedFragment2DFloatMSAA" },
    { "GL_DEF",  "texturedVertex2D",     "texturedFragment2DFloatResolvePoint" },
    { "GL_DEF",  "texturedVertex2D",     "texturedFragment2DFloatResolveLinear" },
    { "GL_DEF",  "texturedVertex3D",     "texturedFragment3DFloat" },
    { "GL_DEF",  "texturedVertex2D",     "texturedFragment2DInt" },
    { "GL_DEF",  "texturedVertex2D",     "texturedFragment2DUInt" },
    /* VideoToolbox YUV/color-convert render pipelines */
    { "VT_DEF",  "VTMTSVertexFunction",  "VTMTSFragmentRGtoRGFunctionf" },
    { "VT_DEF",  "VTMTSVertexFunction",  "VTMTSFragmentFunction" },
    { "VT_DEF",  "VTMTSVertexFunction",  "VTMTSFragmentFunctionf" },
    { "VT_DEF",  "VTMTSVertexFunction",  "VTMTSFragmentToR_RGFunction" },
    { "VT_DEF",  "VTMTSVertexFunction",  "VTMTSFragmentToR_RGFunctionf" },
    /* CMPhoto Bayer/Quadra/Simple render pipelines */
    { "CMP_DEF", "simple_vs",            "simple_fs" },
    { "CMP_DEF", "simple_vs",            "bayer_repack_fs" },
    { "CMP_DEF", "simple_vs",            "bayer_unpack_fs" },
    { "CMP_DEF", "simple_vs",            "quadra_repack_fs" },
    { "CMP_DEF", "simple_vs",            "quadra_unpack_fs" },
};

/* Tier 1 libs whose standalone MTLFunctionTypeKernel functions are auto-prewarmed with reflection. */
static const char *kTier1AutoComputeTags[] = {
    "GL_DEF",
    "GL_PIX",
    "VT_DEF",
    "MA_DEF",
    "VP_DEF",
    "VIS_DEF",
    "VC_DEF",
    "NC_DEF",
    "PI_DEF",
    "CMP_DEF",
};

static const MTLPixelFormat kTargetFormats[] = {
    MTLPixelFormatBGRA8Unorm,
    MTLPixelFormatBGR10A2Unorm,
    MTLPixelFormatRGBA16Float,
};

static const MTLPixelFormat kSdfFormats[] = {
    MTLPixelFormatRGBA16Float,
    MTLPixelFormatR16Float,
    MTLPixelFormatBGRA8Unorm,
};

static const MTLPixelFormat kRenderBoxFormats[] = {
    MTLPixelFormatBGRA8Unorm,
    MTLPixelFormatRGBA16Float,
};

static const char *kLivePrewarmApps[] = {
    "/System/Library/CoreServices/Finder.app",
    "/Applications/Safari.app",
    "/System/Applications/System Settings.app",
    "/System/Applications/Utilities/Terminal.app",
    "/System/Applications/Mail.app",
    "/System/Applications/App Store.app",
    "/System/Applications/Notes.app",
    "/System/Applications/Utilities/Activity Monitor.app",
    "/System/Applications/Calculator.app",
    "/System/Applications/Preview.app",
    "/System/Applications/TextEdit.app",
    "/System/Applications/Calendar.app",
};

static const char *kLiveVerifyApps[] = {
    "/System/Library/CoreServices/Finder.app",
    "/Applications/Safari.app",
    "/System/Applications/System Settings.app",
    "/System/Applications/Utilities/Terminal.app",
    "/System/Applications/Mail.app",
    "/System/Applications/App Store.app",
};

static bool check_no_compiler_dylibs_loaded(const char *profile_kind) {
    uint32_t cnt = _dyld_image_count();
    bool ok = true;
    for (uint32_t i = 0; i < cnt; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        if (strstr(nm, "libLLVM") != NULL) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: forbidden libLLVM image loaded: %s\n",
                    profile_kind, nm);
            ok = false;
        }
        if (strstr(nm, "libnvmtl_translate") != NULL) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: forbidden libnvmtl_translate image loaded: %s\n",
                    profile_kind, nm);
            ok = false;
        }
    }
    return ok && verify_no_live_gpubundles_loaded(profile_kind);
}

static id<MTLLibrary> load_optional_lib(id<MTLDevice> dev, const char *path, const char *tag, bool is_sandbox) {
    if (!path || access(path, R_OK) != 0) {
        if (!is_sandbox) {
            fprintf(stderr, "[%s] note: optional Tier 1 metallib unreadable/absent: %s\n", tag, path ? path : "(null)");
        }
        return nil;
    }
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(path)] error:&err];
    if (!lib && !is_sandbox) {
        fprintf(stderr, "[%s] note: optional Tier 1 metallib failed to load (%s): %s\n",
                tag, path, err ? err.localizedDescription.UTF8String : "nil");
    }
    return lib;
}

static bool load_all_system_libs(id<MTLDevice> dev, SystemLibs *out, const char *tag, bool is_sandbox) {
    out->slLib = nil; out->caLib = nil; out->rbLib = nil; out->irLib = nil;
    out->ciDefLib = nil; out->ciFiltLib = nil; out->ciUberLib = nil; out->cuiLib = nil;
    out->wpSeqLib = nil; out->wpMacLib = nil; out->glDefLib = nil; out->glPixLib = nil;
    out->vtDefLib = nil; out->maDefLib = nil; out->vpDefLib = nil; out->visDefLib = nil;
    out->visFltLib = nil; out->vcDefLib = nil; out->ncDefLib = nil; out->piDefLib = nil;
    out->puDefLib = nil; out->cmpDefLib = nil;
    NSError *err = nil;
    out->slLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kSkyLightMetallib)] error:&err];
    if (!out->slLib) {
        fprintf(stderr, "[%s] FAIL: SkyLight metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->caLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kQuartzCoreMetallib)] error:&err];
    if (!out->caLib) {
        fprintf(stderr, "[%s] FAIL: QuartzCore metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->rbLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kRenderBoxMetallib)] error:&err];
    if (!out->rbLib) {
        fprintf(stderr, "[%s] FAIL: RenderBox metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->irLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kIconRenderingMetallib)] error:&err];
    if (!out->irLib) {
        fprintf(stderr, "[%s] FAIL: IconRendering metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->ciDefLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kCoreImageDefaultMetallib)] error:&err];
    if (!out->ciDefLib) {
        fprintf(stderr, "[%s] FAIL: CoreImage default.metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->ciFiltLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kCoreImageFiltersMetallib)] error:&err];
    if (!out->ciFiltLib) {
        fprintf(stderr, "[%s] FAIL: CoreImage ci_filters.metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->ciUberLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kCoreImageUberMetallib)] error:&err];
    if (!out->ciUberLib) {
        fprintf(stderr, "[%s] FAIL: CoreImage ci_ubershader.metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }
    out->cuiLib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(kCoreUIMetallib)] error:&err];
    if (!out->cuiLib) {
        fprintf(stderr, "[%s] FAIL: CoreUI default.metallib load failed: %s\n",
                tag, err ? err.localizedDescription.UTF8String : "nil");
        return false;
    }

    /* Round 72 Tier 1 High-ROI system/daemon metallibs (loaded whenever readable by this process/sandbox). */
    out->wpSeqLib  = load_optional_lib(dev, kWallpaperSequoiaMetallib,      tag, is_sandbox);
    out->wpMacLib  = load_optional_lib(dev, kWallpaperMacintoshMetallib,    tag, is_sandbox);
    out->glDefLib  = load_optional_lib(dev, kAppleMetalGLDefaultMetallib,   tag, is_sandbox);
    out->glPixLib  = load_optional_lib(dev, kAppleMetalGLPixelConvMetallib, tag, is_sandbox);
    out->vtDefLib  = load_optional_lib(dev, kVideoToolboxMetallib,          tag, is_sandbox);
    out->maDefLib  = load_optional_lib(dev, kMediaAnalysisMetallib,         tag, is_sandbox);
    out->vpDefLib  = load_optional_lib(dev, kVideoProcessingMetallib,       tag, is_sandbox);
    out->visDefLib = load_optional_lib(dev, kVisionDefaultMetallib,         tag, is_sandbox);
    out->visFltLib = load_optional_lib(dev, kVisionImageFiltersMetallib,    tag, is_sandbox);
    out->vcDefLib  = load_optional_lib(dev, kVisionCoreMetallib,            tag, is_sandbox);
    out->ncDefLib  = load_optional_lib(dev, kNeutrinoCoreMetallib,          tag, is_sandbox);
    out->piDefLib  = load_optional_lib(dev, kPhotoImagingMetallib,          tag, is_sandbox);
    out->puDefLib  = load_optional_lib(dev, kPhotosUICoreMetallib,          tag, is_sandbox);
    out->cmpDefLib = load_optional_lib(dev, kCMPhotoMetallib,               tag, is_sandbox);
    return true;
}

static bool apply_sandbox_profile(const char *profile_kind,
                                  const char *ro_dir,
                                  const char *xlate_path,
                                  const char *rw_dir,
                                  const char **out_profile_label) {
    char *errbuf = NULL;
    if (strcmp(profile_kind, "webkit") == 0) {
        char ro_root[1024];
        strlcpy(ro_root, ro_dir, sizeof(ro_root));
        if (xlate_path && xlate_path[0] == '/') {
            size_t i = 0, last_slash = 0;
            while (ro_root[i] && xlate_path[i] && ro_root[i] == xlate_path[i]) {
                if (ro_root[i] == '/') last_slash = i;
                i++;
            }
            if (last_slash > 0) ro_root[last_slash] = '\0';
        }
        const char *sbPath = (access(kGpuSandboxPath, R_OK) == 0) ? kGpuSandboxPath : kGpuSandboxFallback;
        const char *home = getenv("HOME") ?: "/var/empty";
        char prefDir[512];
        snprintf(prefDir, sizeof(prefDir), "%s/Library/Preferences", home);
        const char *params[] = {
            "HOME_DIR", home,
            "HOME_LIBRARY_PREFERENCES_DIR", prefDir,
            "DARWIN_USER_CACHE_DIR", rw_dir,
            "DARWIN_USER_TEMP_DIR", rw_dir,
            "DARWIN_USER_DIR", rw_dir,
            "ENABLE_SANDBOX_MESSAGE_FILTER", "NO",
            "ENABLE_SYSTEM_CONTENT_PATH_SANDBOX_RULES", "NO",
            "WEBCONTENT_IS_RUNNING", "NO",
            "CPU", "x86_64",
            "OS_VERSION", "260000",
            "WEBKIT2_FRAMEWORK_DIR", ro_root,
            NULL
        };
        if (out_profile_label) *out_profile_label = "Cryptex com.apple.WebKit.GPUProcess.sb";
        if (sandbox_init_with_parameters(sbPath, SANDBOX_NAMED_EXTERNAL, params, &errbuf) != 0) {
            fprintf(stderr, "[sandbox-verify:webkit] sandbox_init(%s) failed: %s\n",
                    sbPath, errbuf ?: "?");
            if (errbuf) sandbox_free_error(errbuf);
            return false;
        }
        return true;
    } else if (strcmp(profile_kind, "iconservices") == 0 ||
               strcmp(profile_kind, "iconservices-live") == 0) {
        char pIs[1024], pMetal[1024], pMetalFe[1024], pArch[1024];
        snprintf(pIs, sizeof(pIs), "%s/is_cache", rw_dir);
        snprintf(pMetal, sizeof(pMetal), "%s", rw_dir);
        snprintf(pMetalFe, sizeof(pMetalFe), "%s/metalfe", rw_dir);
        snprintf(pArch, sizeof(pArch), "%s/gpuarch", rw_dir);
        (void)mkdir(pIs, 0755);
        (void)mkdir(pMetalFe, 0755);
        (void)mkdir(pArch, 0755);
        const char *params[] = {
            "IS_CACHE_PATH", pIs,
            "METAL_CACHE_PATH", pMetal,
            "METALFE_CACHE_PATH", pMetalFe,
            "GPU_ARCHIVER_CACHE_PATH", pArch,
            "TEMPORARY_ITEMS_PATH", rw_dir,
            "TEMPORARY_DIRECTORY_PATH", rw_dir,
            "CACHE_DIRECTORY_PATH", rw_dir,
            "ICONSERVICES_STORE_SERVICE_NAME", "com.apple.iconservices.store",
            NULL
        };
        if (out_profile_label) *out_profile_label = "/System/Library/Sandbox/Profiles/com.apple.iconservicesagent.sb";
        if (sandbox_init_with_parameters(kIconServicesSandboxPath, SANDBOX_NAMED_EXTERNAL, params, &errbuf) != 0) {
            fprintf(stderr, "[sandbox-verify:%s] sandbox_init(%s) failed: %s\n",
                    profile_kind, kIconServicesSandboxPath, errbuf ?: "?");
            if (errbuf) sandbox_free_error(errbuf);
            return false;
        }
        return true;
    }
    fprintf(stderr, "[sandbox-verify] unknown profile kind: %s\n", profile_kind);
    return false;
}

static int run_iconservices_prewarm_child(const char *rw_dir,
                                          const char *ro_dir,
                                          const char *driver_path,
                                          const char *icd_path,
                                          const char *xlate_path) {
    @autoreleasepool {
        setenv("NVMTL_PREWARM_DRIVER_BIN", driver_path, 1);
        setenv("NVMTL_FSCACHE_RW_DIR", rw_dir, 1);
        setenv("NVMTL_SYSTEM_CACHE_DIR", ro_dir, 1);
        setenv("NVMTL_ICD_LIB", icd_path, 1);
        setenv("NVMTL_XLATE_LIB", xlate_path, 1);
        setenv("MESA_SHADER_CACHE_DISABLE", "1", 1);
        unsetenv("NVMTL_LEGACY_CACHE");

        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/IconFoundation.framework/IconFoundation", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/IconRendering.framework/IconRendering", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/RenderBox.framework/RenderBox", RTLD_NOW);

        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev || !verify_no_live_gpubundles_loaded("iconservices-prewarm")) {
            fprintf(stderr, "[iconservices-prewarm] FAIL: staged device not active\n");
            return 1;
        }

        Class clsISIcon = NSClassFromString(@"ISIcon");
        Class clsISDesc = NSClassFromString(@"ISImageDescriptor");
        Class clsGenReq = NSClassFromString(@"ISGenerationRequest");
        if (!clsISIcon || !clsISDesc || !clsGenReq) {
            fprintf(stderr, "[iconservices-prewarm] FAIL: IconServices classes unavailable\n");
            return 2;
        }

        uint64_t t0 = now_us();
        size_t rendered = 0;
        const CGFloat sizes[] = { 128.0, 32.0 };
        for (size_t i = 0; i < ARR_CNT(kLivePrewarmApps); i++) {
            if (access(kLivePrewarmApps[i], R_OK) != 0) continue;
            id icon = [[clsISIcon alloc] initWithURL:[NSURL fileURLWithPath:@(kLivePrewarmApps[i])]];
            if (!icon) continue;
            for (size_t si = 0; si < ARR_CNT(sizes); si++) {
                id desc = [[clsISDesc alloc] initWithSize:CGSizeMake(sizes[si], sizes[si]) scale:2.0];
                [desc setIgnoreCache:YES];
                id req = [[clsGenReq alloc] init];
                [req setIcon:icon];
                [req setImageDescriptor:desc];
                id ifImg = [req generateImage];
                CGImageRef cg = ifImg ? ((CGImageRef (*)(id, SEL))objc_msgSend)(ifImg, @selector(CGImage)) : NULL;
                if (cg) rendered++;
            }
        }

        pfn_fsc_runtime_flush fl = (pfn_fsc_runtime_flush)dlsym(RTLD_DEFAULT, "prewarm_interpose_flush");
        pfn_fsc_runtime_stats stf = (pfn_fsc_runtime_stats)dlsym(RTLD_DEFAULT, "prewarm_interpose_stats");
        if (!fl || fl() != 0) {
            fprintf(stderr, "[iconservices-prewarm] FAIL: prewarm_interpose_flush failed\n");
            return 3;
        }
        nvmtl_fsc_stats_t st;
        memset(&st, 0, sizeof(st));
        if (stf) (void)stf(&st);
        printf("[iconservices-prewarm] Rendered %zu live Tahoe Liquid Glass icons in %.1f ms "
               "(fscache entries=%llu, rw_bytes=%.2f MiB)\n",
               rendered, (double)(now_us() - t0) / 1000.0,
               (unsigned long long)st.entry_count,
               (double)st.bytes_rw / (1024.0 * 1024.0));
        return (rendered > 0) ? 0 : 4;
    }
}

static int run_iconservices_live_verify_child(const char *ro_dir,
                                              const char *driver_path,
                                              const char *icd_path,
                                              const char *xlate_path) {
    @autoreleasepool {
        char rw_dir[] = "/private/tmp/nvmtl-sbx-islive.XXXXXX";
        if (!mkdtemp(rw_dir)) {
            perror("mkdtemp rw_dir");
            return 2;
        }

        setenv("NVMTL_PREWARM_DRIVER_BIN", driver_path, 1);
        setenv("NVMTL_SYSTEM_CACHE_DIR", ro_dir, 1);
        setenv("NVMTL_FSCACHE_RW_DIR", rw_dir, 1);
        setenv("NVMTL_ICD_LIB", icd_path, 1);
        setenv("NVMTL_XLATE_LIB", xlate_path, 1);
        setenv("MESA_SHADER_CACHE_DISABLE", "1", 1);
        unsetenv("NVMTL_LEGACY_CACHE");

        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/IconFoundation.framework/IconFoundation", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/IconRendering.framework/IconRendering", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/RenderBox.framework/RenderBox", RTLD_NOW);

        /* Load staged NVMTLDriver + Vulkan ICD BEFORE applying Seatbelt. */
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) {
            fprintf(stderr, "[sandbox-verify:iconservices-live] FAIL: MTLCreateSystemDefaultDevice nil\n");
            rm_rf_tmp(rw_dir);
            return 3;
        }

        const char *profile_label = "iconservices-live";
        if (!apply_sandbox_profile("iconservices-live", ro_dir, xlate_path, rw_dir, &profile_label)) {
            rm_rf_tmp(rw_dir);
            return 4;
        }

        /* Confirm RO dir is readable inside sandbox. */
        char probe_r[1024];
        snprintf(probe_r, sizeof(probe_r), "%s/system_functions.data", ro_dir);
        int rfd = open(probe_r, O_RDONLY | O_NOFOLLOW);
        if (rfd < 0) {
            fprintf(stderr, "[sandbox-verify:iconservices-live] FAIL: cannot open %s RO inside sandbox: %s\n",
                    probe_r, strerror(errno));
            rm_rf_tmp(rw_dir);
            return 5;
        }
        close(rfd);

        Class clsISIcon = NSClassFromString(@"ISIcon");
        Class clsISDesc = NSClassFromString(@"ISImageDescriptor");
        Class clsGenReq = NSClassFromString(@"ISGenerationRequest");
        if (!clsISIcon || !clsISDesc || !clsGenReq) {
            rm_rf_tmp(rw_dir);
            return 6;
        }

        uint64_t t0 = now_us();
        size_t rendered = 0;
        for (size_t i = 0; i < ARR_CNT(kLiveVerifyApps); i++) {
            if (access(kLiveVerifyApps[i], R_OK) != 0) continue;
            id icon = [[clsISIcon alloc] initWithURL:[NSURL fileURLWithPath:@(kLiveVerifyApps[i])]];
            id desc = [[clsISDesc alloc] initWithSize:CGSizeMake(128.0, 128.0) scale:2.0];
            [desc setIgnoreCache:YES];
            id req = [[clsGenReq alloc] init];
            [req setIcon:icon];
            [req setImageDescriptor:desc];
            id ifImg = [req generateImage];
            CGImageRef cg = ifImg ? ((CGImageRef (*)(id, SEL))objc_msgSend)(ifImg, @selector(CGImage)) : NULL;
            if (!cg) {
                fprintf(stderr, "[sandbox-verify:iconservices-live] FAIL: icon %s returned NULL CGImage\n",
                        kLiveVerifyApps[i]);
                rm_rf_tmp(rw_dir);
                return 7;
            }
            rendered++;
        }
        uint64_t elapsed_us = now_us() - t0;

        pfn_fsc_runtime_stats stf = (pfn_fsc_runtime_stats)dlsym(RTLD_DEFAULT, "prewarm_interpose_stats");
        nvmtl_fsc_stats_t st;
        memset(&st, 0, sizeof(st));
        assert(stf && stf(&st) == 0);

        bool dyld_clean = check_no_compiler_dylibs_loaded("iconservices-live");
        printf("[sandbox-verify:iconservices-live] %s live Tahoe icons: rendered=%zu in %.2f ms\n",
               profile_label, rendered, (double)elapsed_us / 1000.0);
        printf("[sandbox-verify:iconservices-live] fscache stats: ro_avail=%u hits_ro=%llu hits_rw=%llu "
               "misses=%llu entry_ro=%llu entry_rw=%llu bytes_ro=%llu dyld_0_llvm_0_xlate=%d\n",
               st.ro_available,
               (unsigned long long)st.hits_ro,
               (unsigned long long)st.hits_rw,
               (unsigned long long)st.misses,
               (unsigned long long)st.entry_count_ro,
               (unsigned long long)st.entry_count_rw,
               (unsigned long long)st.bytes_ro,
               dyld_clean ? 1 : 0);

        rm_rf_tmp(rw_dir);
        if (!dyld_clean) return 11;
        if (st.ro_available != 1 || st.hits_ro == 0 || st.hits_rw != 0 ||
            st.misses != 0 || st.entry_count_rw != 0 || rendered == 0) {
            fprintf(stderr, "[sandbox-verify:iconservices-live] FAIL: expected ro=1 hits_ro>0 hits_rw=0 misses=0 entry_rw=0\n");
            return 12;
        }
        printf("[sandbox-verify:iconservices-live] PASS: 100%% RO tier hit on live Tahoe Liquid Glass icons "
               "(hits_ro=%llu, misses=0, 0 libLLVM, 0 libnvmtl_translate)\n",
               (unsigned long long)st.hits_ro);
        return 0;
    }
}

static int run_sandbox_verify_child(const char *profile_kind,
                                    const char *ro_dir,
                                    const char *driver_path,
                                    const char *icd_path,
                                    const char *xlate_path,
                                    const char *manifest_path) {
    @autoreleasepool {
        char rw_dir[] = "/private/tmp/nvmtl-sbx-rw.XXXXXX";
        if (!mkdtemp(rw_dir)) {
            perror("mkdtemp rw_dir");
            return 2;
        }

        setenv("NVMTL_SYSTEM_CACHE_DIR", ro_dir, 1);
        setenv("NVMTL_FSCACHE_RW_DIR", rw_dir, 1);
        setenv("NVMTL_ICD_LIB", icd_path, 1);
        setenv("NVMTL_XLATE_LIB", xlate_path, 1);
        setenv("MESA_SHADER_CACHE_DISABLE", "1", 1);
        unsetenv("NVMTL_LEGACY_CACHE");

        NSString *manifestText = [NSString stringWithContentsOfFile:@(manifest_path)
                                                           encoding:NSUTF8StringEncoding
                                                              error:nil];
        if (!manifestText || manifestText.length == 0) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: cannot read manifest %s\n",
                    profile_kind, manifest_path);
            rm_rf_tmp(rw_dir);
            return 8;
        }
        NSArray<NSString *> *manifestLines =
            [manifestText componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];

        /* Open staged NVMTLDriver + Vulkan ICD BEFORE applying sandbox. */
        DriverSession sess;
        if (!open_driver(driver_path, &sess)) {
            rm_rf_tmp(rw_dir);
            return 3;
        }

        const char *profile_label = profile_kind;
        if (!apply_sandbox_profile(profile_kind, ro_dir, xlate_path, rw_dir, &profile_label)) {
            rm_rf_tmp(rw_dir);
            return 4;
        }

        /* Confirm RO directory is non-writable inside webkit sandbox and readable in both. */
        if (strcmp(profile_kind, "webkit") == 0) {
            char probe_w[1024];
            snprintf(probe_w, sizeof(probe_w), "%s/.sbx_write_probe", ro_dir);
            int wfd = open(probe_w, O_CREAT | O_WRONLY, 0600);
            if (wfd >= 0) {
                close(wfd);
                unlink(probe_w);
                fprintf(stderr, "[sandbox-verify:%s] FAIL: RO dir unexpectedly writable inside sandbox\n",
                        profile_kind);
                rm_rf_tmp(rw_dir);
                return 5;
            }
        }
        char probe_r[1024];
        snprintf(probe_r, sizeof(probe_r), "%s/system_functions.data", ro_dir);
        int rfd = open(probe_r, O_RDONLY | O_NOFOLLOW);
        if (rfd < 0) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: cannot open %s RO inside sandbox: %s\n",
                    profile_kind, probe_r, strerror(errno));
            rm_rf_tmp(rw_dir);
            return 5;
        }
        close(rfd);

        uint64_t t0 = now_us();
        SystemLibs libs;
        if (!load_all_system_libs(sess.dev, &libs, profile_kind, true)) {
            rm_rf_tmp(rw_dir);
            return 6;
        }

        /* Verify IconRendering + RenderBox + CoreUI functions index cleanly inside sandbox (0 libLLVM). */
        id<MTLFunction> irGlass = [libs.irLib newFunctionWithName:@"glassHighlight"];
        id<MTLFunction> rbVis = [libs.rbLib newFunctionWithName:@"__RB::C0"];
        id<MTLFunction> cuiFn = [libs.cuiLib newFunctionWithName:@"CUIInnerGlowKernel"];
        if (!irGlass || !rbVis || !cuiFn) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: visible/CoreUI function lookup failed (irGlass=%p rbVis=%p cuiFn=%p)\n",
                    profile_kind, (__bridge void *)irGlass, (__bridge void *)rbVis, (__bridge void *)cuiFn);
            rm_rf_tmp(rw_dir);
            return 7;
        }

        NSMutableDictionary<NSString *, id<MTLFunction>> *fnCache = [NSMutableDictionary dictionary];
        size_t replayed_render = 0;
        size_t replayed_linked = 0;
        size_t replayed_compute = 0;

        for (NSString *nsLine in manifestLines) {
            const char *line = nsLine.UTF8String;
            if (!line || !line[0]) continue;
            if (line[0] == 'R' && line[1] == ' ') {
                char tag[16] = {0}, a[128] = {0}, b[128] = {0};
                char vfc[4096] = {0}, ffc[4096] = {0};
                int blend = 0, refl = 0;
                unsigned long fmt0 = 0, fmt1 = 0, dfmt = 0, sfmt = 0;
                if (sscanf(line, "R %15s %127s %127s %d %lu %lu %lu %lu %d %4095s %4095s",
                           tag, a, b, &blend, &fmt0, &fmt1, &dfmt, &sfmt, &refl, vfc, ffc) == 11) {
                    if (!lib_for_tag(&libs, tag)) continue; /* Tier 1 lib not readable under this sandbox */
                    RenderSpec sp = {
                        .lib_tag = tag,
                        .vert_name = a,
                        .frag_name = (strcmp(b, "NONE") == 0) ? NULL : b,
                        .blend_enabled = (blend != 0),
                        .pix_fmt0 = (MTLPixelFormat)fmt0,
                        .pix_fmt1 = (MTLPixelFormat)fmt1,
                        .depth_fmt = (MTLPixelFormat)dfmt,
                        .stencil_fmt = (MTLPixelFormat)sfmt,
                        .request_reflection = (refl != 0),
                    };
                    NSError *err = nil;
                    id<MTLRenderPipelineState> pso =
                        replay_render_spec_warm(sess.dev, &libs, fnCache, &sp, vfc, ffc, &err);
                    if (!pso) {
                        fprintf(stderr, "[sandbox-verify:%s] FAIL: replay render %s %s+%s blend=%d fmt=%lu/%lu/%lu failed: %s\n",
                                profile_kind, tag, a, b, blend, fmt0, fmt1, sfmt,
                                err ? err.localizedDescription.UTF8String : "nil");
                        rm_rf_tmp(rw_dir);
                        return 9;
                    }
                    replayed_render++;
                }
            } else if (line[0] == 'L' && line[1] == ' ') {
                char vname[128] = {0}, fname[128] = {0}, vis1[128] = {0}, vis2[128] = {0};
                char vfc[4096] = {0}, ffc[4096] = {0};
                unsigned long fmt = 0;
                if (sscanf(line, "L %127s %127s %127s %127s %lu %4095s %4095s",
                           vname, fname, vis1, vis2, &fmt, vfc, ffc) == 7) {
                    id<MTLFunction> vfn = load_function_from_fc_spec(libs.rbLib, @(vname), vfc);
                    id<MTLFunction> ffn = load_function_from_fc_spec(libs.rbLib, @(fname), ffc);
                    id<MTLFunction> ir1 = [libs.irLib newFunctionWithName:@(vis1)];
                    id<MTLFunction> ir2 = (strcmp(vis2, "NONE") != 0) ? [libs.irLib newFunctionWithName:@(vis2)] : nil;
                    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
                    rpd.vertexFunction = vfn;
                    rpd.fragmentFunction = ffn;
                    rpd.colorAttachments[0].pixelFormat = (MTLPixelFormat)fmt;
                    rpd.supportAddingFragmentBinaryFunctions = YES;
                    MTLLinkedFunctions *lf = [MTLLinkedFunctions linkedFunctions];
                    lf.binaryFunctions = ir1 ? @[ir1] : @[];
                    rpd.fragmentLinkedFunctions = lf;
                    NSError *err = nil;
                    id<MTLRenderPipelineState> basePso = [sess.dev newRenderPipelineStateWithDescriptor:rpd error:&err];
                    if (!basePso) {
                        fprintf(stderr, "[sandbox-verify:%s] FAIL: replay linked base %s+%s (%s) failed: %s\n",
                                profile_kind, vname, fname, vis1,
                                err ? err.localizedDescription.UTF8String : "nil");
                        rm_rf_tmp(rw_dir);
                        return 9;
                    }
                    replayed_linked++;
                    if (ir2) {
                        MTLRenderPipelineFunctionsDescriptor *fd = [MTLRenderPipelineFunctionsDescriptor new];
                        fd.fragmentAdditionalBinaryFunctions = @[ir2];
                        id<MTLRenderPipelineState> extPso =
                            [basePso newRenderPipelineStateWithAdditionalBinaryFunctions:fd error:&err];
                        if (!extPso) {
                            fprintf(stderr, "[sandbox-verify:%s] FAIL: replay linked add %s+%s (+%s) failed: %s\n",
                                    profile_kind, vname, fname, vis2,
                                    err ? err.localizedDescription.UTF8String : "nil");
                            rm_rf_tmp(rw_dir);
                            return 9;
                        }
                        replayed_linked++;
                    }
                }
            } else if (line[0] == 'C' && line[1] == ' ') {
                char tag[16] = {0}, a[128] = {0}, cfc[4096] = {0};
                int refl = 0;
                if (sscanf(line, "C %15s %127s %d %4095s", tag, a, &refl, cfc) == 4) {
                    id<MTLLibrary> lib = lib_for_tag(&libs, tag);
                    if (!lib) continue; /* Tier 1 lib not readable under this sandbox */
                    id<MTLFunction> fn = load_function_from_fc_spec(lib, @(a), cfc);
                    NSError *err = nil;
                    id<MTLComputePipelineState> cps = nil;
                    if (fn) {
                        if (refl) {
                            MTLComputePipelineReflection *crefl = nil;
                            cps = [sess.dev newComputePipelineStateWithFunction:fn
                                                                        options:(MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo)
                                                                     reflection:&crefl
                                                                          error:&err];
                        } else {
                            cps = [sess.dev newComputePipelineStateWithFunction:fn error:&err];
                        }
                    }
                    if (!cps) {
                        fprintf(stderr, "[sandbox-verify:%s] FAIL: replay compute %s %s failed: %s\n",
                                profile_kind, tag, a, err ? err.localizedDescription.UTF8String : "nil");
                        rm_rf_tmp(rw_dir);
                        return 10;
                    }
                    replayed_compute++;
                }
            }
        }

        uint64_t elapsed_us = now_us() - t0;
        nvmtl_fsc_stats_t st;
        memset(&st, 0, sizeof(st));
        assert(sess.fn_stats(&st) == 0);

        bool dyld_clean = check_no_compiler_dylibs_loaded(profile_kind);
        printf("[sandbox-verify:%s] %s replay: render=%zu linked=%zu compute=%zu "
               "(IR_fns=%lu RB_fns=%lu CI_fns=%lu CUI_fns=%lu) in %.2f ms\n",
               profile_kind, profile_label, replayed_render, replayed_linked, replayed_compute,
               (unsigned long)libs.irLib.functionNames.count,
               (unsigned long)libs.rbLib.functionNames.count,
               (unsigned long)libs.ciDefLib.functionNames.count,
               (unsigned long)libs.cuiLib.functionNames.count,
               (double)elapsed_us / 1000.0);
        printf("[sandbox-verify:%s] fscache stats: ro_avail=%u hits_ro=%llu hits_rw=%llu misses=%llu "
               "entry_ro=%llu entry_rw=%llu bytes_ro=%llu dyld_0_llvm_0_xlate=%d\n",
               profile_kind,
               st.ro_available,
               (unsigned long long)st.hits_ro,
               (unsigned long long)st.hits_rw,
               (unsigned long long)st.misses,
               (unsigned long long)st.entry_count_ro,
               (unsigned long long)st.entry_count_rw,
               (unsigned long long)st.bytes_ro,
               dyld_clean ? 1 : 0);

        rm_rf_tmp(rw_dir);

        if (!dyld_clean) return 11;
        if (st.ro_available != 1 || st.hits_ro == 0 || st.hits_rw != 0 ||
            st.misses != 0 || st.entry_count_rw != 0) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: expected ro_available=1 hits_ro>0 hits_rw==0 misses==0 entry_rw==0 "
                            "(got ro=%u hits_ro=%llu hits_rw=%llu misses=%llu entry_rw=%llu)\n",
                    profile_kind, st.ro_available,
                    (unsigned long long)st.hits_ro,
                    (unsigned long long)st.hits_rw,
                    (unsigned long long)st.misses,
                    (unsigned long long)st.entry_count_rw);
            return 12;
        }
        if (replayed_render + replayed_linked + replayed_compute == 0) {
            fprintf(stderr, "[sandbox-verify:%s] FAIL: 0 pipelines replayed\n", profile_kind);
            return 13;
        }
        printf("[sandbox-verify:%s] PASS: 100%% RO tier hit (hits_ro=%llu, misses=0, 0 libLLVM, 0 libnvmtl_translate)\n",
               profile_kind, (unsigned long long)st.hits_ro);
        return 0;
    }
}

static int run_sandbox_child_proc(const char *prog,
                                  const char *profile_kind,
                                  const char *out_dir,
                                  const char *driver_path,
                                  const char *icd_path,
                                  const char *xlate_path,
                                  const char *manifest_path) {
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        unsetenv("DYLD_INSERT_LIBRARIES");
        execl(prog, prog, "--sandbox-verify-child", profile_kind,
              out_dir, driver_path, icd_path, xlate_path, manifest_path, (char *)NULL);
        _exit(127);
    }
    int wstatus = 0;
    if (waitpid(pid, &wstatus, 0) != pid || !WIFEXITED(wstatus) || WEXITSTATUS(wstatus) != 0) {
        fprintf(stderr, "[prewarm] ERROR: sandbox verification child (%s) failed (status=0x%x, exit=%d)\n",
                profile_kind, wstatus, WIFEXITED(wstatus) ? WEXITSTATUS(wstatus) : -1);
        return 1;
    }
    return 0;
}

static int run_interposed_child_proc(const char *prog,
                                     const char *mode,
                                     const char *interpose_dylib,
                                     const char *arg1,
                                     const char *arg2,
                                     const char *driver_path,
                                     const char *icd_path,
                                     const char *xlate_path) {
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        setenv("DYLD_INSERT_LIBRARIES", interpose_dylib, 1);
        if (strcmp(mode, "--iconservices-prewarm-child") == 0) {
            execl(prog, prog, mode, arg1, arg2, driver_path, icd_path, xlate_path, (char *)NULL);
        } else {
            execl(prog, prog, mode, arg1, driver_path, icd_path, xlate_path, (char *)NULL);
        }
        _exit(127);
    }
    int wstatus = 0;
    if (waitpid(pid, &wstatus, 0) != pid || !WIFEXITED(wstatus) || WEXITSTATUS(wstatus) != 0) {
        fprintf(stderr, "[prewarm] ERROR: interposed child (%s) failed (status=0x%x, exit=%d)\n",
                mode, wstatus, WIFEXITED(wstatus) ? WEXITSTATUS(wstatus) : -1);
        return 1;
    }
    return 0;
}

static bool inspect_exported_archive_headers(const char *out_dir, char out_vkey_hex[65]) {
    char lp[1024], dp[1024];
    snprintf(lp, sizeof(lp), "%s/system_functions.list", out_dir);
    snprintf(dp, sizeof(dp), "%s/system_functions.data", out_dir);
    int lfd = open(lp, O_RDONLY | O_NOFOLLOW);
    int dfd = open(dp, O_RDONLY | O_NOFOLLOW);
    if (lfd < 0 || dfd < 0) {
        if (lfd >= 0) close(lfd);
        if (dfd >= 0) close(dfd);
        return false;
    }
    nvmtl_fsc_list_hdr_t lh;
    nvmtl_fsc_data_hdr_t dh;
    ssize_t ln = pread(lfd, &lh, sizeof(lh), 0);
    ssize_t dn = pread(dfd, &dh, sizeof(dh), 0);
    close(lfd);
    close(dfd);
    if (ln != (ssize_t)sizeof(lh) || dn != (ssize_t)sizeof(dh)) return false;
    if (lh.magic != NVMTL_FSC_LIST_MAGIC || dh.magic != NVMTL_FSC_DATA_MAGIC) return false;
    if (lh.schema_ver != NVMTL_FSC_SCHEMA_VERSION || dh.schema_ver != NVMTL_FSC_SCHEMA_VERSION) return false;
    if (memcmp(lh.version_key, dh.version_key, 32) != 0) return false;
    format_hex(lh.version_key, 32, out_vkey_hex);
    return true;
}

static void print_usage(const char *prog) {
    fprintf(stderr,
            "Usage: %s [options]\n"
            "  --out-dir <dir>           Output dir for system_functions.{list,data} (default: %s)\n"
            "  --driver <path>           Staged NVMTLDriver binary path\n"
            "  --icd <path>              Staged Mesa ANV libvulkan_intel.dylib path\n"
            "  --drm <dir>               Staged libdrm.2.dylib directory\n"
            "  --xlate <path>            Staged libnvmtl_translate.dylib path\n"
            "  --interpose-dylib <path>  Optional interposer dylib for live Tahoe IconServices prewarm & replay\n"
            "  --seed <program>          Run it first; the shaders it compiles go into the cache too\n"
            "  --verify-sandbox          Verify 100%% RO hit under Cryptex WebKit.GPUProcess.sb\n"
            "                            and /System/Library/Sandbox/Profiles/com.apple.iconservicesagent.sb\n",
            prog, kDefaultOutDir);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 8 && strcmp(argv[1], "--sandbox-verify-child") == 0) {
            return run_sandbox_verify_child(argv[2], argv[3], argv[4], argv[5], argv[6], argv[7]);
        }
        if (argc == 7 && strcmp(argv[1], "--iconservices-prewarm-child") == 0) {
            return run_iconservices_prewarm_child(argv[2], argv[3], argv[4], argv[5], argv[6]);
        }
        if (argc == 6 && strcmp(argv[1], "--iconservices-live-verify-child") == 0) {
            return run_iconservices_live_verify_child(argv[2], argv[3], argv[4], argv[5]);
        }

        const char *out_dir = kDefaultOutDir;
        const char *driver_path = kDefaultDriverPath;
        const char *icd_path = kDefaultIcdPath;
        const char *drm_dir = kDefaultDrmDir;
        const char *xlate_path = kDefaultXlatePath;
        const char *interpose_dylib = NULL;
        const char *seed_program = NULL;
        bool do_verify_sandbox = false;
        char driver_buf[1024] = {0};
        char drm_buf[1024] = {0};

        /* Honor NVMTL_BUNDLE_PATH / MESA_VK_PATH / XLATE_PATH env vars as defaults before CLI overrides. */
        const char *env_bundle = getenv("NVMTL_BUNDLE_PATH");
        if (env_bundle && env_bundle[0]) {
            size_t blen = strlen(env_bundle);
            if (blen > 7 && strcmp(env_bundle + blen - 7, ".bundle") == 0) {
                snprintf(driver_buf, sizeof(driver_buf), "%s/Contents/MacOS/NVMTLDriver", env_bundle);
                driver_path = driver_buf;
            } else {
                driver_path = env_bundle;
            }
        }
        const char *env_vk = getenv("MESA_VK_PATH");
        if (env_vk && env_vk[0]) {
            icd_path = env_vk;
            const char *sl = strrchr(env_vk, '/');
            if (sl && (size_t)(sl - env_vk) < sizeof(drm_buf)) {
                memcpy(drm_buf, env_vk, (size_t)(sl - env_vk));
                drm_buf[sl - env_vk] = '\0';
                drm_dir = drm_buf;
            }
        }
        const char *env_xl = getenv("XLATE_PATH");
        if (env_xl && env_xl[0]) {
            xlate_path = env_xl;
        }

        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--out-dir") == 0 && i + 1 < argc) {
                out_dir = argv[++i];
            } else if (strcmp(argv[i], "--driver") == 0 && i + 1 < argc) {
                driver_path = argv[++i];
            } else if (strcmp(argv[i], "--icd") == 0 && i + 1 < argc) {
                icd_path = argv[++i];
            } else if (strcmp(argv[i], "--drm") == 0 && i + 1 < argc) {
                drm_dir = argv[++i];
            } else if (strcmp(argv[i], "--xlate") == 0 && i + 1 < argc) {
                xlate_path = argv[++i];
            } else if (strcmp(argv[i], "--interpose-dylib") == 0 && i + 1 < argc) {
                interpose_dylib = argv[++i];
            } else if (strcmp(argv[i], "--seed") == 0 && i + 1 < argc) {
                seed_program = argv[++i];
            } else if (strcmp(argv[i], "--verify-sandbox") == 0) {
                do_verify_sandbox = true;
            } else {
                print_usage(argv[0]);
                return 2;
            }
        }

        /* Ensure DYLD_LIBRARY_PATH begins with staged drm_dir BEFORE loading any Vulkan ICD. */
        const char *cur_dlp = getenv("DYLD_LIBRARY_PATH");
        if (!cur_dlp || strncmp(cur_dlp, drm_dir, strlen(drm_dir)) != 0) {
            if (!getenv("NVMTL_PREWARM_REEXEC")) {
                char new_dlp[2048];
                if (cur_dlp && cur_dlp[0]) {
                    snprintf(new_dlp, sizeof(new_dlp), "%s:%s", drm_dir, cur_dlp);
                } else {
                    strlcpy(new_dlp, drm_dir, sizeof(new_dlp));
                }
                setenv("DYLD_LIBRARY_PATH", new_dlp, 1);
                setenv("NVMTL_PREWARM_REEXEC", "1", 1);
                execv(argv[0], (char *const *)argv);
                perror("execv(DYLD_LIBRARY_PATH)");
                return 1;
            }
        }

        /* Print and verify staged stack Mach-O UUIDs up front. */
        char drm_dylib[1024];
        snprintf(drm_dylib, sizeof(drm_dylib), "%s/libdrm.2.dylib", drm_dir);
        char u_drv[37] = "?", u_icd[37] = "?", u_drm[37] = "?", u_xl[37] = "?";
        if (!extract_macho_uuid_file(driver_path, u_drv) ||
            !extract_macho_uuid_file(icd_path, u_icd) ||
            !extract_macho_uuid_file(drm_dylib, u_drm) ||
            !extract_macho_uuid_file(xlate_path, u_xl)) {
            fprintf(stderr, "[prewarm] ERROR: failed reading Mach-O LC_UUID from staged binaries!\n");
            return 1;
        }
        printf("[prewarm] Staged stack UUIDs:\n"
               "  NVMTLDriver:        %s (%s)\n"
               "  libvulkan_intel:    %s (%s)\n"
               "  libdrm.2.dylib:     %s (%s)\n"
               "  libnvmtl_translate: %s (%s)\n",
               u_drv, driver_path, u_icd, icd_path, u_drm, drm_dylib, u_xl, xlate_path);

        char tmp_rw[] = "/private/tmp/nvmtl-prewarm-rw.XXXXXX";
        char tmp_ro[] = "/private/tmp/nvmtl-prewarm-ro.XXXXXX";
        if (!mkdtemp(tmp_rw) || !mkdtemp(tmp_ro)) {
            perror("mkdtemp");
            return 1;
        }
        char manifest_path[1024];
        snprintf(manifest_path, sizeof(manifest_path), "%s/manifest.txt", tmp_ro);

        uint64_t t0 = now_us();

        /* Phase 0 (BEFORE parent opens tmp_rw): live Tahoe IconServices / IconRendering /
         * RenderBox / CoreImage icon prewarm into tmp_rw/functions.{list,data}. */
        bool ran_live_icons = false;
        if (interpose_dylib && access(interpose_dylib, R_OK) == 0) {
            if (run_interposed_child_proc(argv[0], "--iconservices-prewarm-child",
                                          interpose_dylib, tmp_rw, tmp_ro,
                                          driver_path, icd_path, xlate_path) != 0) {
                rm_rf_tmp(tmp_rw);
                rm_rf_tmp(tmp_ro);
                return 1;
            }
            ran_live_icons = true;
        }

        setenv("NVMTL_FSCACHE_RW_DIR", tmp_rw, 1);
        setenv("NVMTL_SYSTEM_CACHE_DIR", tmp_ro, 1);
        setenv("NVMTL_ICD_LIB", icd_path, 1);
        setenv("NVMTL_XLATE_LIB", xlate_path, 1);
        setenv("MESA_SHADER_CACHE_DISABLE", "1", 1);
        unsetenv("NVMTL_LEGACY_CACHE");
        /* Uses the INSTALLED driver: only valid when --driver is the same build, else its records are dropped. */
        NSTask *seed = seed_program ? [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@(seed_program)]
                                                                  arguments:@[] error:nil terminationHandler:nil] : nil;
        [seed waitUntilExit];
        if (seed_program && (!seed || seed.terminationStatus != 0)) {
            fprintf(stderr, "[prewarm] ERROR: %s did not run or failed\n", seed_program);
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        DriverSession sess;
        if (!open_driver(driver_path, &sess)) {
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        SystemLibs libs;
        if (!load_all_system_libs(sess.dev, &libs, "prewarm", false)) {
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        /* Sanity-check MTLB TYPE=4 visible function classification on IconRendering + RenderBox. */
        id<MTLFunction> irGlass = [libs.irLib newFunctionWithName:@"glassHighlight"];
        id<MTLFunction> rbVis = [libs.rbLib newFunctionWithName:@"__RB::C0"];
        if (!irGlass || irGlass.functionType != MTLFunctionTypeVisible ||
            !rbVis || rbVis.functionType != MTLFunctionTypeVisible) {
            fprintf(stderr, "[prewarm] ERROR: visible function classification check failed\n");
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }
        printf("[prewarm] Verified system metallibs: IconRendering=%lu fns, RenderBox=%lu fns, "
               "CoreImage(def=%lu filt=%lu uber=%lu), CoreUI=%lu fns\n",
               (unsigned long)libs.irLib.functionNames.count,
               (unsigned long)libs.rbLib.functionNames.count,
               (unsigned long)libs.ciDefLib.functionNames.count,
               (unsigned long)libs.ciFiltLib.functionNames.count,
               (unsigned long)libs.ciUberLib.functionNames.count,
               (unsigned long)libs.cuiLib.functionNames.count);

        FILE *mf = fopen(manifest_path, "w");
        if (!mf) {
            perror("fopen manifest");
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        NSMutableDictionary<NSString *, id<MTLFunction>> *fnCache = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSString *> *fcSpecCache = [NSMutableDictionary dictionary];
        size_t sl_ok = 0, sl_skip = 0, ca_ok = 0, ca_skip = 0;
        size_t ca_sdf_ok = 0, ca_sdf_skip = 0, ca_fc_ok = 0, ca_fc_skip = 0;
        size_t rb_ok = 0, rb_skip = 0, rb_st_ok = 0, rb_st_skip = 0;
        size_t comp_ok = 0, comp_skip = 0;
        size_t t1_rend_ok = 0, t1_rend_skip = 0, t1_comp_ok = 0, t1_comp_skip = 0;

        /* 1. SkyLight + QuartzCore common UI & Liquid Glass SDF (3 formats x 2 blends). */
        for (size_t i = 0; i < ARR_CNT(kRenderPairs); i++) {
            bool is_sl = (strcmp(kRenderPairs[i].lib, "SL") == 0);
            for (size_t fi = 0; fi < ARR_CNT(kTargetFormats); fi++) {
                for (int blend = 0; blend <= 1; blend++) {
                    RenderSpec sp = {
                        .lib_tag = kRenderPairs[i].lib,
                        .vert_name = kRenderPairs[i].v,
                        .frag_name = kRenderPairs[i].f,
                        .blend_enabled = (blend != 0),
                        .pix_fmt0 = kTargetFormats[fi],
                        .pix_fmt1 = MTLPixelFormatInvalid,
                        .depth_fmt = MTLPixelFormatInvalid,
                        .stencil_fmt = MTLPixelFormatInvalid,
                        .request_reflection = (fi == 0 && blend == 0),
                    };
                    NSError *err = nil;
                    NSString *vspec = nil, *fspec = nil;
                    id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                        sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                    if (pso) {
                        fprintf(mf, "R %s %s %s %d %lu 0 0 0 %d %s %s\n",
                                sp.lib_tag, sp.vert_name, sp.frag_name,
                                blend, (unsigned long)sp.pix_fmt0,
                                sp.request_reflection ? 1 : 0,
                                vspec.UTF8String, fspec.UTF8String);
                        if (is_sl) sl_ok++; else ca_ok++;
                    } else {
                        if (is_sl) sl_skip++; else ca_skip++;
                    }
                }
            }
        }

        /* 2. QuartzCore CASDFGenerator SDF / Jump-Flooding pairs (opaque, 3 formats). */
        for (size_t i = 0; i < ARR_CNT(kQuartzCoreSdfPairs); i++) {
            for (size_t fi = 0; fi < ARR_CNT(kSdfFormats); fi++) {
                RenderSpec sp = {
                    .lib_tag = kQuartzCoreSdfPairs[i].lib,
                    .vert_name = kQuartzCoreSdfPairs[i].v,
                    .frag_name = kQuartzCoreSdfPairs[i].f,
                    .blend_enabled = false,
                    .pix_fmt0 = kSdfFormats[fi],
                    .pix_fmt1 = MTLPixelFormatInvalid,
                    .depth_fmt = MTLPixelFormatInvalid,
                    .stencil_fmt = MTLPixelFormatInvalid,
                    .request_reflection = false,
                };
                NSError *err = nil;
                NSString *vspec = nil, *fspec = nil;
                id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                    sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                if (pso) {
                    fprintf(mf, "R %s %s %s 0 %lu 0 0 0 0 %s %s\n",
                            sp.lib_tag, sp.vert_name, sp.frag_name,
                            (unsigned long)sp.pix_fmt0,
                            vspec.UTF8String, fspec.UTF8String);
                    ca_sdf_ok++;
                } else {
                    ca_sdf_skip++;
                }
            }
        }

        /* 3. QuartzCore Generic Ubershader & Common Fixed-Pipeline FC Presets (BGRA8 & RGBA16F). */
        for (size_t i = 0; i < ARR_CNT(kCaFcPresets); i++) {
            const CaFcPreset *pr = &kCaFcPresets[i];
            for (size_t fi = 0; fi < ARR_CNT(kRenderBoxFormats); fi++) {
                int max_blend = pr->opaque_only ? 0 : 1;
                for (int blend = 0; blend <= max_blend; blend++) {
                    RenderSpec sp = {
                        .lib_tag = "CA",
                        .vert_name = pr->vname,
                        .frag_name = pr->fname,
                        .blend_enabled = (blend != 0),
                        .pix_fmt0 = kRenderBoxFormats[fi],
                        .pix_fmt1 = MTLPixelFormatInvalid,
                        .depth_fmt = MTLPixelFormatInvalid,
                        .stencil_fmt = MTLPixelFormatInvalid,
                        .request_reflection = false,
                        .v_overrides = pr->v_ov,
                        .v_override_count = pr->v_cnt,
                        .f_overrides = pr->f_ov,
                        .f_override_count = pr->f_cnt,
                    };
                    NSError *err = nil;
                    NSString *vspec = nil, *fspec = nil;
                    id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                        sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                    if (pso) {
                        fprintf(mf, "R CA %s %s %d %lu 0 0 0 0 %s %s\n",
                                sp.vert_name, sp.frag_name,
                                blend, (unsigned long)sp.pix_fmt0,
                                vspec.UTF8String, fspec.UTF8String);
                        ca_fc_ok++;
                    } else {
                        ca_fc_skip++;
                        if (fi == 0 && blend == 0) {
                            fprintf(stderr, "[prewarm] note: skipped CA-FC[%zu] %s+%s: %s\n",
                                    i, pr->vname, pr->fname,
                                    err ? err.localizedDescription.UTF8String : "nil");
                        }
                    }
                }
            }
        }

        /* 3b. QuartzCore A8Unorm (mask / half4 A8 fbfetch) & BGRA8Unorm_sRGB PSO variants (r70 G12). */
        static const size_t kCaExtraPresetIdx[] = { 0, 1, 2, 6 }; /* Generic, Dest1 (half4 fbfetch), SolidB62, Tex1B62 */
        static const MTLPixelFormat kCaExtraFormats[] = {
            MTLPixelFormatA8Unorm,
            MTLPixelFormatBGRA8Unorm_sRGB,
        };
        for (size_t pi = 0; pi < ARR_CNT(kCaExtraPresetIdx); pi++) {
            const size_t idx = kCaExtraPresetIdx[pi];
            if (idx >= ARR_CNT(kCaFcPresets)) continue;
            const CaFcPreset *pr = &kCaFcPresets[idx];
            for (size_t fi = 0; fi < ARR_CNT(kCaExtraFormats); fi++) {
                int max_blend = pr->opaque_only ? 0 : 1;
                for (int blend = 0; blend <= max_blend; blend++) {
                    RenderSpec sp = {
                        .lib_tag = "CA",
                        .vert_name = pr->vname,
                        .frag_name = pr->fname,
                        .blend_enabled = (blend != 0),
                        .pix_fmt0 = kCaExtraFormats[fi],
                        .pix_fmt1 = MTLPixelFormatInvalid,
                        .depth_fmt = MTLPixelFormatInvalid,
                        .stencil_fmt = MTLPixelFormatInvalid,
                        .request_reflection = false,
                        .v_overrides = pr->v_ov,
                        .v_override_count = pr->v_cnt,
                        .f_overrides = pr->f_ov,
                        .f_override_count = pr->f_cnt,
                    };
                    NSError *err = nil;
                    NSString *vspec = nil, *fspec = nil;
                    id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                        sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                    if (pso) {
                        fprintf(mf, "R CA %s %s %d %lu 0 0 0 0 %s %s\n",
                                sp.vert_name, sp.frag_name,
                                blend, (unsigned long)sp.pix_fmt0,
                                vspec.UTF8String, fspec.UTF8String);
                        ca_fc_ok++;
                    } else {
                        ca_fc_skip++;
                        fprintf(stderr, "[prewarm] note: skipped CA-FC-extra[%zu] fmt=%lu %s+%s: %s\n",
                                idx, (unsigned long)sp.pix_fmt0, pr->vname, pr->fname,
                                err ? err.localizedDescription.UTF8String : "nil");
                    }
                }
            }
        }

        /* 4. Expanded RenderBox standard / filter / custom / accumulator / resolve pairs. */
        for (size_t i = 0; i < ARR_CNT(kRenderBoxPairs); i++) {
            for (size_t fi = 0; fi < ARR_CNT(kRenderBoxFormats); fi++) {
                for (int blend = 0; blend <= 1; blend++) {
                    RenderSpec sp = {
                        .lib_tag = kRenderBoxPairs[i].lib,
                        .vert_name = kRenderBoxPairs[i].v,
                        .frag_name = kRenderBoxPairs[i].f,
                        .blend_enabled = (blend != 0),
                        .pix_fmt0 = kRenderBoxFormats[fi],
                        .pix_fmt1 = MTLPixelFormatInvalid,
                        .depth_fmt = MTLPixelFormatInvalid,
                        .stencil_fmt = MTLPixelFormatInvalid,
                        .request_reflection = (fi == 0 && blend == 0),
                    };
                    NSError *err = nil;
                    NSString *vspec = nil, *fspec = nil;
                    id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                        sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                    if (pso) {
                        fprintf(mf, "R %s %s %s %d %lu 0 0 0 %d %s %s\n",
                                sp.lib_tag, sp.vert_name, sp.frag_name,
                                blend, (unsigned long)sp.pix_fmt0,
                                sp.request_reflection ? 1 : 0,
                                vspec.UTF8String, fspec.UTF8String);
                        rb_ok++;
                    } else {
                        rb_skip++;
                        if (fi == 0 && blend == 0) {
                            fprintf(stderr, "[prewarm] note: skipped RB %s+%s: %s\n",
                                    sp.vert_name, sp.frag_name,
                                    err ? err.localizedDescription.UTF8String : "nil");
                        }
                    }
                }
            }
        }

        /* 4b. RenderBox opaque filter / resolve passes (BGRA8 & RGBA16F, blend=0). */
        for (size_t i = 0; i < ARR_CNT(kRenderBoxOpaquePairs); i++) {
            for (size_t fi = 0; fi < ARR_CNT(kRenderBoxFormats); fi++) {
                RenderSpec sp = {
                    .lib_tag = kRenderBoxOpaquePairs[i].lib,
                    .vert_name = kRenderBoxOpaquePairs[i].v,
                    .frag_name = kRenderBoxOpaquePairs[i].f,
                    .blend_enabled = false,
                    .pix_fmt0 = kRenderBoxFormats[fi],
                    .pix_fmt1 = MTLPixelFormatInvalid,
                    .depth_fmt = MTLPixelFormatInvalid,
                    .stencil_fmt = MTLPixelFormatInvalid,
                    .request_reflection = (fi == 0),
                };
                NSError *err = nil;
                NSString *vspec = nil, *fspec = nil;
                id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                    sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                if (pso) {
                    fprintf(mf, "R %s %s %s 0 %lu 0 0 0 %d %s %s\n",
                            sp.lib_tag, sp.vert_name, sp.frag_name,
                            (unsigned long)sp.pix_fmt0,
                            sp.request_reflection ? 1 : 0,
                            vspec.UTF8String, fspec.UTF8String);
                    rb_ok++;
                } else {
                    rb_skip++;
                }
            }
        }

        /* 5. RenderBox non-zero RB::Shader::Constant::_shader_state + 2-RT (97+83) + Stencil presets. */
        for (size_t i = 0; i < ARR_CNT(kRbStatePresets); i++) {
            const RbStatePreset *pr = &kRbStatePresets[i];
            FcOverride stOv[1] = { FC_U32X4(0, pr->s0, pr->s1, pr->s2, pr->s3) };
            bool useOv = (pr->s0 || pr->s1 || pr->s2 || pr->s3);
            bool hasFrag = (pr->fname && strcmp(pr->fname, "NONE") != 0);
            RenderSpec sp = {
                .lib_tag = "RB",
                .vert_name = pr->vname,
                .frag_name = hasFrag ? pr->fname : NULL,
                .blend_enabled = pr->blend,
                .pix_fmt0 = pr->fmt0,
                .pix_fmt1 = pr->fmt1,
                .depth_fmt = MTLPixelFormatInvalid,
                .stencil_fmt = pr->stencil_fmt,
                .request_reflection = false,
                .v_overrides = useOv ? stOv : NULL,
                .v_override_count = useOv ? 1 : 0,
                .f_overrides = (useOv && hasFrag) ? stOv : NULL,
                .f_override_count = (useOv && hasFrag) ? 1 : 0,
            };
            NSError *err = nil;
            NSString *vspec = nil, *fspec = nil;
            id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
            if (pso) {
                fprintf(mf, "R RB %s %s %d %lu %lu 0 %lu 0 %s %s\n",
                        pr->vname, hasFrag ? pr->fname : "NONE",
                        pr->blend ? 1 : 0,
                        (unsigned long)pr->fmt0,
                        (unsigned long)pr->fmt1,
                        (unsigned long)pr->stencil_fmt,
                        vspec.UTF8String, fspec.UTF8String);
                rb_st_ok++;
            } else {
                rb_st_skip++;
                fprintf(stderr, "[prewarm] note: skipped RB-state[%zu] %s+%s: %s\n",
                        i, pr->vname, pr->fname ?: "NONE",
                        err ? err.localizedDescription.UTF8String : "nil");
            }
        }

        /* 6. QuartzCore + CoreImage compute kernels (with LIB_INDEX ANM1/MTG1 reflection). */
        for (size_t i = 0; i < ARR_CNT(kComputeSpecs); i++) {
            id<MTLLibrary> lib = lib_for_tag(&libs, kComputeSpecs[i].lib_tag);
            NSString *cspec = @"NONE";
            id<MTLFunction> fn = load_function_cold(lib, @(kComputeSpecs[i].kern_name), &cspec);
            NSError *err = nil;
            id<MTLComputePipelineState> cps = nil;
            if (fn) {
                if (kComputeSpecs[i].request_reflection) {
                    MTLComputePipelineReflection *crefl = nil;
                    cps = [sess.dev newComputePipelineStateWithFunction:fn
                                                                options:(MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo)
                                                             reflection:&crefl
                                                                  error:&err];
                } else {
                    cps = [sess.dev newComputePipelineStateWithFunction:fn error:&err];
                }
            }
            if (cps) {
                fprintf(mf, "C %s %s %d %s\n",
                        kComputeSpecs[i].lib_tag, kComputeSpecs[i].kern_name,
                        kComputeSpecs[i].request_reflection ? 1 : 0,
                        (cspec ?: @"NONE").UTF8String);
                comp_ok++;
            } else {
                comp_skip++;
                fprintf(stderr, "[prewarm] note: skipped compute %s %s: %s\n",
                        kComputeSpecs[i].lib_tag, kComputeSpecs[i].kern_name,
                        err ? err.localizedDescription.UTF8String : "nil");
            }
        }
        /* 6b. CoreUI default.metallib kernels (index all functions; compile standalone compute kernels if any). */
        for (NSString *cuiName in libs.cuiLib.functionNames) {
            NSString *cspec = @"NONE";
            id<MTLFunction> fn = load_function_cold(libs.cuiLib, cuiName, &cspec);
            if (!fn || fn.functionType != MTLFunctionTypeKernel) continue;
            NSError *err = nil;
            MTLComputePipelineReflection *crefl = nil;
            id<MTLComputePipelineState> cps = [sess.dev newComputePipelineStateWithFunction:fn
                                                                                    options:(MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo)
                                                                                 reflection:&crefl
                                                                                      error:&err];
            if (cps) {
                fprintf(mf, "C CUI %s 1 %s\n", cuiName.UTF8String, (cspec ?: @"NONE").UTF8String);
                comp_ok++;
            } else {
                comp_skip++;
                fprintf(stderr, "[prewarm] note: skipped CoreUI compute %s: %s\n",
                        cuiName.UTF8String, err ? err.localizedDescription.UTF8String : "nil");
            }
        }

        /* 7. Round 72 Tier 1 High-ROI render & compute pack (Wallpaper AppExes,
         *    AppleMetalOpenGLRenderer, VideoToolbox, MediaAnalysis, VideoProcessing,
         *    Vision/VisionCore, NeutrinoCore/PhotoImaging/PhotosUICore/CMPhoto). */
        for (size_t i = 0; i < ARR_CNT(kTier1WallpaperRenderPairs); i++) {
            for (size_t fi = 0; fi < ARR_CNT(kRenderBoxFormats); fi++) {
                RenderSpec sp = {
                    .lib_tag = kTier1WallpaperRenderPairs[i].lib,
                    .vert_name = kTier1WallpaperRenderPairs[i].v,
                    .frag_name = kTier1WallpaperRenderPairs[i].f,
                    .blend_enabled = false,
                    .pix_fmt0 = kRenderBoxFormats[fi],
                    .pix_fmt1 = MTLPixelFormatInvalid,
                    .depth_fmt = MTLPixelFormatInvalid,
                    .stencil_fmt = MTLPixelFormatInvalid,
                    .request_reflection = false,
                };
                NSError *err = nil;
                NSString *vspec = nil, *fspec = nil;
                id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                    sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
                if (pso) {
                    fprintf(mf, "R %s %s %s 0 %lu 0 0 0 0 %s %s\n",
                            sp.lib_tag, sp.vert_name, sp.frag_name,
                            (unsigned long)sp.pix_fmt0,
                            vspec.UTF8String, fspec.UTF8String);
                    t1_rend_ok++;
                } else {
                    t1_rend_skip++;
                }
            }
        }
        for (size_t i = 0; i < ARR_CNT(kTier1SingleFmtRenderPairs); i++) {
            RenderSpec sp = {
                .lib_tag = kTier1SingleFmtRenderPairs[i].lib,
                .vert_name = kTier1SingleFmtRenderPairs[i].v,
                .frag_name = kTier1SingleFmtRenderPairs[i].f,
                .blend_enabled = false,
                .pix_fmt0 = MTLPixelFormatBGRA8Unorm,
                .pix_fmt1 = MTLPixelFormatInvalid,
                .depth_fmt = MTLPixelFormatInvalid,
                .stencil_fmt = MTLPixelFormatInvalid,
                .request_reflection = false,
            };
            NSError *err = nil;
            NSString *vspec = nil, *fspec = nil;
            id<MTLRenderPipelineState> pso = compile_render_spec_cold(
                sess.dev, &libs, fnCache, fcSpecCache, &sp, &vspec, &fspec, &err);
            if (pso) {
                fprintf(mf, "R %s %s %s 0 %lu 0 0 0 0 %s %s\n",
                        sp.lib_tag, sp.vert_name, sp.frag_name,
                        (unsigned long)sp.pix_fmt0,
                        vspec.UTF8String, fspec.UTF8String);
                t1_rend_ok++;
            } else {
                t1_rend_skip++;
            }
        }
        for (size_t ti = 0; ti < ARR_CNT(kTier1AutoComputeTags); ti++) {
            const char *tag = kTier1AutoComputeTags[ti];
            id<MTLLibrary> lib = lib_for_tag(&libs, tag);
            if (!lib) continue;
            for (NSString *fnName in lib.functionNames) {
                NSString *cspec = @"NONE";
                id<MTLFunction> fn = load_function_cold(lib, fnName, &cspec);
                if (!fn || fn.functionType != MTLFunctionTypeKernel) continue;
                NSError *err = nil;
                id<MTLComputePipelineState> cps = [sess.dev newComputePipelineStateWithFunction:fn error:&err];
                if (cps) {
                    fprintf(mf, "C %s %s 0 %s\n", tag, fnName.UTF8String, (cspec ?: @"NONE").UTF8String);
                    t1_comp_ok++;
                } else {
                    t1_comp_skip++;
                }
            }
        }
        /* Index-only Tier 1 micro-libs (Vision ImageFilters extern fns, PhotosUICore fragment fns) -> LIB_INDEX. */
        if (libs.visFltLib) (void)libs.visFltLib.functionNames;
        if (libs.puDefLib)  (void)libs.puDefLib.functionNames;
        fclose(mf);

        /* Flush async queue and export atomic RO pair. */
        int frc = sess.fn_flush();
        if (frc != 0) {
            fprintf(stderr, "[prewarm] ERROR: nvmtl_fsc_runtime_flush failed rc=%d\n", frc);
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        if (mkdir(out_dir, 0755) != 0 && errno != EEXIST) {
            perror("mkdir out_dir");
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }
        int erc = sess.fn_export(out_dir, "system_functions");
        if (erc != 0) {
            fprintf(stderr, "[prewarm] ERROR: nvmtl_fsc_runtime_export_ro_pair(%s) failed rc=%d\n",
                    out_dir, erc);
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        nvmtl_fsc_stats_t st;
        memset(&st, 0, sizeof(st));
        (void)sess.fn_stats(&st);
        uint64_t elapsed_ms = (now_us() - t0) / 1000ull;

        char list_path[1024], data_path[1024], vkey_hex[65] = {0};
        snprintf(list_path, sizeof(list_path), "%s/system_functions.list", out_dir);
        snprintf(data_path, sizeof(data_path), "%s/system_functions.data", out_dir);
        struct stat st_list, st_data;
        if (stat(list_path, &st_list) != 0 || stat(data_path, &st_data) != 0 ||
            !inspect_exported_archive_headers(out_dir, vkey_hex)) {
            fprintf(stderr, "[prewarm] ERROR: exported system_functions.{list,data} missing or invalid headers!\n");
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        size_t total_direct_psos = sl_ok + ca_ok + ca_sdf_ok + ca_fc_ok + rb_ok + rb_st_ok + comp_ok + t1_rend_ok + t1_comp_ok;
        printf("[prewarm] Built %s/system_functions.{list,data} in %llu ms:\n"
               "  Live IconServices/Glass:      %s\n"
               "  SkyLight render PSOs:         %zu ok (%zu skipped)\n"
               "  QuartzCore UI/glass PSOs:     %zu ok (%zu skipped)\n"
               "  QuartzCore SDF PSOs:          %zu ok (%zu skipped)\n"
               "  QuartzCore ubershader/FC PSOs:%zu ok (%zu skipped)\n"
               "  RenderBox expanded PSOs:      %zu ok (%zu skipped)\n"
               "  RenderBox FC/2-RT/stencil:    %zu ok (%zu skipped)\n"
               "  QuartzCore+CoreImage compute: %zu ok (%zu skipped)\n"
               "  Tier 1 High-ROI render:   %zu ok (%zu skipped)\n"
               "  Tier 1 High-ROI compute:  %zu ok (%zu skipped)\n"
               "  Total direct manifest PSOs:   %zu\n"
               "  Archive entries (unified):    %llu (list=%lld B, data=%lld B / %.2f MiB)\n"
               "  Archive version_key:          %s (NVFL/NVFD, schema_ver=%u)\n",
               out_dir, (unsigned long long)elapsed_ms,
               ran_live_icons ? "ENABLED (Tahoe Liquid Glass + IconRendering linked PSOs)" : "disabled",
               sl_ok, sl_skip, ca_ok, ca_skip, ca_sdf_ok, ca_sdf_skip,
               ca_fc_ok, ca_fc_skip, rb_ok, rb_skip, rb_st_ok, rb_st_skip,
               comp_ok, comp_skip,
               t1_rend_ok, t1_rend_skip, t1_comp_ok, t1_comp_skip,
               total_direct_psos,
               (unsigned long long)st.entry_count,
               (long long)st_list.st_size, (long long)st_data.st_size,
               (double)st_data.st_size / (1024.0 * 1024.0),
               vkey_hex, (unsigned)NVMTL_FSC_SCHEMA_VERSION);

        if (total_direct_psos == 0 || st.entry_count == 0) {
            fprintf(stderr, "[prewarm] ERROR: 0 pipelines compiled!\n");
            rm_rf_tmp(tmp_rw);
            rm_rf_tmp(tmp_ro);
            return 1;
        }

        int rc = 0;
        if (do_verify_sandbox) {
            if (run_sandbox_child_proc(argv[0], "webkit", out_dir,
                                       driver_path, icd_path, xlate_path, manifest_path) != 0) {
                rc = 1;
            }
            if (run_sandbox_child_proc(argv[0], "iconservices", out_dir,
                                       driver_path, icd_path, xlate_path, manifest_path) != 0) {
                rc = 1;
            }
            if (ran_live_icons) {
                if (run_interposed_child_proc(argv[0], "--iconservices-live-verify-child",
                                              interpose_dylib, out_dir, NULL,
                                              driver_path, icd_path, xlate_path) != 0) {
                    rc = 1;
                }
            }
        }

        rm_rf_tmp(tmp_rw);
        rm_rf_tmp(tmp_ro);
        return rc;
    }
}
#endif

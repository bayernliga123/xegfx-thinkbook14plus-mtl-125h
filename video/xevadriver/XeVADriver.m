#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <os/log.h>

extern OSStatus VTRegisterVideoDecoderWithInfo(CMVideoCodecType, CFDictionaryRef, void *);
typedef int32_t (*RegisterAll)(int);

#ifndef LIBRARY_ROOT
#define LIBRARY_ROOT "/Library"
#endif

static void *loadCodec(const char *relative, const char *installed) {
    // VT keeps factory pointers for the process lifetime.
    const int flags = RTLD_NOW | RTLD_LOCAL | RTLD_FIRST;
    return dlopen(relative, flags) ?: dlopen(installed, flags);
}

static int registerDecoder(void *lib) {
    if (!lib) return -1;
    // RegisterAll in the full decoder also rebinds FigRegistry items and loads a fixed encoder.
    if (!dlsym(lib, "XeVDecH264_CreateInstance")) {
        RegisterAll standalone = dlsym(lib, "XeVDec_RegisterAll");
        return standalone ? standalone(2000) : -1;
    }
    static const struct { CMVideoCodecType type; NSString *name; const char *symbol; } codecs[] = {
        {'avc1', @"h264", "XeVDecH264_CreateInstance"},
        {'avc3', @"avc3", "XeVDecAVC3_CreateInstance"},
        {'hvc1', @"hevc", "XeVDecHEVC_CreateInstance"},
        {'hev1', @"hev1", "XeVDecHEV1_CreateInstance"},
        {'dvh1', @"dvh1", "XeVDecDVH1_CreateInstance"},
        {'dvhe', @"dvhe", "XeVDecDVHE_CreateInstance"},
        {'vp09', @"vp9", "XeVDecVP9_CreateInstance"},
        {'qvp9', @"qvp9", "XeVDecVP9_CreateInstance"},
        {'av01', @"av1", "XeVDecAV1_CreateInstance"},
        {'qav1', @"qav1", "XeVDecAV1_CreateInstance"},
        {'mp2v', @"mpeg2", "XeVDecMPEG2_CreateInstance"},
        {'jpeg', @"jpeg", "XeVDecJPEG_CreateInstance"},
        {'dmb1', @"dmb1", "XeVDecDMB1_CreateInstance"},
    };
    NSDictionary *level = @{@"VTMaxDecodeLevel": @186, @"VTMaxPlaybackLevel": @186};
    NSDictionary *caps = @{@"VTSupportedProfileArray": @[@1,@2,@3],
        @"VTMaxDecodeLevel": @186, @"VTMaxPlaybackLevel": @186,
        @"VTPerProfileDetails": @{@"1": level, @"2": level, @"3": level}};
    int result = 0;
    for (size_t i = 0; i < sizeof codecs / sizeof *codecs; ++i) {
        void *factory = dlsym(lib, codecs[i].symbol);
        CMVideoCodecType type = codecs[i].type;
        NSMutableDictionary *info = [@{
            @"CMClassImplementationID": [@"com.xegfx.videodecoder." stringByAppendingString:codecs[i].name],
            @"VTIsHardwareAccelerated": @YES,
            @"VTRating": @(type == 'vp09' || type == 'qvp9' ? 2050 : type == 'dvh1' ? 2001 : 2000)
        } mutableCopy];
        if (type == 'avc1' || type == 'avc3') info[@"VTSupportedProfileArray"] = @[@1,@2,@3];
        if (type == 'hvc1' || type == 'hev1') info[@"VTDecoderCapabilities"] = caps;
        int status = factory ? VTRegisterVideoDecoderWithInfo(type, (__bridge CFDictionaryRef)info, factory) : -1;
        if (!result) result = status;
    }
    return result;
}

static void registerCodecs(void) {
    @autoreleasepool {
        int enc = -1;
        if (!getenv("XEGFX_NO_XEVENC")) {
            void *lib = loadCodec("@loader_path/../../../../Video/Plug-Ins/XeVEnc.bundle/Contents/MacOS/XeVEnc",
                                  LIBRARY_ROOT "/Video/Plug-Ins/XeVEnc.bundle/Contents/MacOS/XeVEnc");
            RegisterAll reg = lib ? dlsym(lib, "XeVEnc_RegisterAll") : NULL;
            if (reg) enc = reg(2000);
        }
        int dec = registerDecoder(loadCodec("@loader_path/../../../nvmtl/libxevdec.dylib",
                                            LIBRARY_ROOT "/GPUBundles/nvmtl/libxevdec.dylib"));
        os_log(os_log_create("org.watchthelight.xeva", "registration"),
               "encoder=%{public}d decoder=%{public}d", enc, dec);
    }
}

// AppleGVA opens the bundle in the middle of VideoToolbox's walk over its codecs and calls Create only for decoders.
// The registration therefore starts here, on another thread: this one holds the loader's lock.
__attribute__((constructor))
static void initializeDriver(void) {
    Dl_info image;
    if (getenv("XEGFX_NO_XEVA") || !dladdr(initializeDriver, &image) ||
        !dlopen(image.dli_fname, RTLD_LAZY | RTLD_LOCAL | RTLD_NOLOAD)) return;   // the reference outlives AppleGVA's dlclose
    dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), NULL, (dispatch_function_t)registerCodecs);
}

int32_t AVD_CreateAVDAccelerator(void) { return -1; }   // no accelerator of AppleGVA's own kind: VideoToolbox goes on to the next codec

void AVD_DestroyAVDAccelerator(void) {}

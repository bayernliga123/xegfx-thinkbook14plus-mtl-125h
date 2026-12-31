/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>   // the decode service finds the GPU in the I/O registry (#175)
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/fat.h>
#include <libkern/OSByteOrder.h>
#include <malloc/malloc.h>
#define NVMTL_HAS_SHARED_SYNC_LATCH 1
int g_nvmtl_cf_sync_denied_latch = 0;
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>
#include <stdint.h>
#include <math.h>
#include <vulkan/vulkan_core.h>
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>
#include "nvmtl_sample_positions.h"
#include "nvmtl_logic_op.h"
#include "nvmtl_log_failure.h"
#include "nvmtl_xpc_relay_logic.h"
#include "nvmtl_xevdec_match.h"
#include <crt_externs.h>
#include <libproc.h>
#include <sys/sysctl.h>
#include <notify.h>
#ifndef NVMTL_RELEASE
#define NVMTL_RELEASE 0
#endif
#if NVMTL_RELEASE
#include <fcntl.h>
#include <sys/stat.h>
static inline int nvmtl_rel_devpath(const char *p) {
    return p && (!strncmp(p, "/tmp/nvmtl-", 11) || !strncmp(p, "/private/tmp/nvmtl-", 19));
}
static inline int nvmtl_rel_access(const char *p, int m) { return nvmtl_rel_devpath(p) ? -1 : access(p, m); }
static inline FILE *nvmtl_rel_fopen(const char *p, const char *m) {
    if (nvmtl_rel_devpath(p)) return NULL;
    if (!m || (m[0] != 'a' && m[0] != 'w')) return fopen(p, m);
    // Defer truncation until fstat confirms regular single-link file owned by geteuid().
    const int fd = open(p, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC | (m[0] == 'a' ? O_APPEND : 0), 0644);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_nlink != 1 || st.st_uid != geteuid()
        || (m[0] == 'w' && ftruncate(fd, 0) != 0)) { close(fd); return NULL; }
    FILE *f = fdopen(fd, m[0] == 'a' ? "a" : "w");
    if (!f) close(fd);
    return f;
}
// Function-like on purpose: an object-like `#define access` also renamed every Objective-C `-access` method in this
// one-TU plugin, so release builds answered -[MTLBinding access] with nothing (selector nvmtl_rel_access in the
// shipped binary). Apple's OpenCL then read every image as read-only and refused write-only images (-38).
#define access(p, m) nvmtl_rel_access(p, m)
#define fopen(p, m) nvmtl_rel_fopen(p, m)
#endif
int nvmtl_vk_init(void);
void nvmtl_gl_caps_enable(void);
uint16_t nvmtl_vk_set_accelerator(mach_port_t accelerator);
void nvmtl_vk_open_accounting(mach_port_t accelerator);
uint16_t nvmtl_vk_vendor(void);
static bool nvmtl_vk_device_opened(uint16_t vendor);
const char *nvmtl_vk_device_name(void);
void nvmtl_vk_counts(uint64_t *bm, uint64_t *bg, uint64_t *im, uint64_t *ig, size_t *bytes);
void nvmtl_vk_cmd_counts(uint64_t *begun, uint64_t *submitted, uint64_t *abandoned);

static int nvmtl_sample_payload_abi(id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return 0;
    const unsigned long long expected[] = {NVMTL_SAMPLE_POSITION_OFFSET, NVMTL_SAMPLE_POSITION_BYTES, NVMTL_MAX_SAMPLE_POSITIONS, sizeof(nvmtl_sample_position)};
    NSArray *keys = @[@"offset", @"size", @"positions", @"stride"];
    for (NSUInteger i = 0; i < keys.count; ++i) {
        id number = value[keys[i]];
        if (![number isKindOfClass:[NSNumber class]]) return 0;
        const char *type = [number objCType];
        if (!type || !type[0] || type[1] || !strchr("cCsSiIlLqQ", type[0])) return 0;
        if ([number longLongValue] < 0 || [number unsignedLongLongValue] != expected[i]) return 0;
    }
    return 1;
}

#define NVLOG_SITES    256
#define NVLOG_VERBATIM 8
#define NVLOG_EVERY    4096
static struct { const char *fmt; uint64_t n; } g_nvlog_sites[NVLOG_SITES];
static pthread_mutex_t g_nvlog_lock = PTHREAD_MUTEX_INITIALIZER;
static int nvlog_dropped(const char *fmt, uint64_t *rep) {
    *rep = 0;
    pthread_mutex_lock(&g_nvlog_lock);
    int i = 0;
    for (; i < NVLOG_SITES; i++) {
        if (g_nvlog_sites[i].fmt == fmt) break;
        if (!g_nvlog_sites[i].fmt) { g_nvlog_sites[i].fmt = fmt; break; }
    }
    if (i == NVLOG_SITES) { pthread_mutex_unlock(&g_nvlog_lock); return 0; }
    uint64_t n = ++g_nvlog_sites[i].n;
    pthread_mutex_unlock(&g_nvlog_lock);
    if (n <= NVLOG_VERBATIM) return 0;
    if (n % NVLOG_EVERY == 0) { *rep = n; return 0; }
    return 1;
}
// Uncapped: the xe-live pass logger repeats one format hundreds of times on purpose, and nvlog keeps only 8 of each.
void nvlog_raw(const char *fmt, ...) {
    char b[512]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a);
    syslog(LOG_NOTICE, "NVMTL: %s", b);
}
const char *nvmtl_log_path(void) {
#if NVMTL_RELEASE
    return "/private/tmp/nvmtl-off.log";
#endif
    // A diagnostic probe needs its own file even when the system log is writable.
    // Otherwise the per-run fault watcher reads an empty file and misses GPU faults.
    const char *requested = getenv("NVMTL_LOG_PATH");
    if (requested && *requested) return requested;
    static char path[1024]; static int decided;
    if (!decided) {
        decided = 1;
        FILE *f = fopen("/tmp/nvmtl.log", "a");
        if (f) { fclose(f); snprintf(path, sizeof path, "/tmp/nvmtl.log"); }
        else { const char *t = getenv("TMPDIR"); snprintf(path, sizeof path, "%s/nvmtl.log", (t && *t) ? t : "/private/tmp"); }
    }
    return path;
}
// NVMTL_LOGF_BEGIN: the one writer of the plugin log. A multi-line writer holds the lock between begin and end so its lines
// stay together; a failed open leaves the lock free and returns NULL (callers stay silent, as they always did).
static pthread_mutex_t g_logf_lock = PTHREAD_MUTEX_INITIALIZER;   // not recursive: nothing may log through nvlog between begin and end
FILE *nvmtl_log_begin(void) {
    pthread_mutex_lock(&g_logf_lock);
    FILE *f = fopen(nvmtl_log_path(), "a");
    if (!f) pthread_mutex_unlock(&g_logf_lock);
    return f;
}
void nvmtl_log_end(FILE *f) {
    if (!f) return;
    fclose(f);
    pthread_mutex_unlock(&g_logf_lock);
}
// The format check rides on the first declaration: nvmtl_vk.h is imported after this definition, and clang ignores an
// attribute added after a definition (-Wignored-attributes, a warning the plugin build refuses).
void nvmtl_logf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void nvmtl_logf(const char *fmt, ...) {
    FILE *f = nvmtl_log_begin();
    if (!f) return;
    va_list a; va_start(a, fmt); vfprintf(f, fmt, a); va_end(a);
    nvmtl_log_end(f);
}
// NVMTL_LOGF_END
void nvlog(const char *fmt, ...) {
    uint64_t rep; if (nvlog_dropped(fmt, &rep)) return;
    char b[512]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a);
    char t[640];
    if (rep) snprintf(t, sizeof t, "%s   [logged %llu times now]", b, (unsigned long long)rep);
    else     snprintf(t, sizeof t, "%s", b);
#if NVMTL_RELEASE
    if (nvmtl_log_failure(t)) syslog(LOG_ERR, "NullMoth: %s", t);
#else
    syslog(LOG_NOTICE, "NVMTL: %s", t);
    nvmtl_logf("pid %d NVMTL: %s\n", getpid(), t);
#endif
}

#define NVMTL_OOM_STREAK      32
#define NVMTL_OOM_COOLDOWN_NS (250ull * 1000ull * 1000ull)
static _Atomic uint64_t g_oom_streak, g_oom_until;
static int nvmtl_alloc_blocked(void) {
    if (atomic_load(&g_oom_streak) < NVMTL_OOM_STREAK) return 0;
    if (clock_gettime_nsec_np(CLOCK_MONOTONIC) >= atomic_load(&g_oom_until)) {
        atomic_store(&g_oom_streak, NVMTL_OOM_STREAK - 1);
        return 0;
    }
    return 1;
}
static void nvmtl_alloc_ok(void) { atomic_store(&g_oom_streak, 0); }
static void nvmtl_alloc_failed(const char *what) {
    uint64_t n = atomic_fetch_add(&g_oom_streak, 1) + 1;
    atomic_store(&g_oom_until, clock_gettime_nsec_np(CLOCK_MONOTONIC) + NVMTL_OOM_COOLDOWN_NS);
    if (n < NVMTL_OOM_STREAK) return;
    uint64_t bm = 0, bg = 0, im = 0, ig = 0; size_t bytes = 0;
    nvmtl_vk_counts(&bm, &bg, &im, &ig, &bytes);
    uint64_t cb = 0, cs = 0, ca = 0; nvmtl_vk_cmd_counts(&cb, &cs, &ca);
    nvlog("ALLOCATION FAILING (%s) - throttling %llu ms. buffers made %llu freed %llu LIVE %llu | "
          "images made %llu freed %llu LIVE %llu | holding %llu MB of VkDeviceMemory | cmdbufs begun %llu submitted %llu abandoned %llu",
          what, (unsigned long long)(NVMTL_OOM_COOLDOWN_NS / 1000000ull),
          (unsigned long long)bm, (unsigned long long)bg, (unsigned long long)(bm - bg),
          (unsigned long long)im, (unsigned long long)ig, (unsigned long long)(im - ig),
          (unsigned long long)(bytes >> 20), (unsigned long long)cb, (unsigned long long)cs, (unsigned long long)ca);
}
@interface MTLIOAccelDevice : NSObject
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end
@protocol MTLDeviceSPI <NSObject> @end
OBJC_EXPORT
@interface NVMTLDevice : MTLIOAccelDevice <MTLDevice, MTLDeviceSPI>
- (id<MTLTexture>)nvmtlNewUncachedSurfaceTexture:(MTLTextureDescriptor *)d surface:(IOSurfaceRef)surf plane:(NSUInteger)plane;
@end
#import "NVMTLObjects.h"
#import "nvmtl_msl_cache.h"
static void nvmtl_rcp_library(id lib);
static id nvmtl_decline_shader_validation(NVMTLDevice *real);
static void nvmtl_rcp_kick(void);
static void nvmtl_rcp_note_render(MTLRenderPipelineDescriptor *d, BOOL multi, uint32_t unit, NSData *skey, const uint8_t *key);
static void nvmtl_rcp_note_compute(NVMTLFunction *f, const uint8_t *key);
static void nvmtl_rcp_note_group(nvk_pipeline *p, const uint32_t l[3]);
static NVMTLMSLCache *nvmtl_shared_msl_cache(void);
static NVMTLMSLCache *nvmtl_shared_msl_cache_if_init(void);
static NSOperationQueue *nvmtl_library_compile_queue(void);
static NSOperationQueue *nvmtl_pipeline_compile_queue(void);
void nvmtl_vendor_compile_airs(NSDictionary<NSString *, NSString *> *airs,
                               NSDictionary<NSString *, NSString *> *stages);
void nvmtl_vendor_attach_sass(id device, id pipelineState, id function);
int  nvmtl_vendor_dispatch_sass(id pipelineState, nvk_cmdbuf *c,
                                const uint32_t threads[3], const uint32_t tg[3]);
id   nvmtl_vendor_apple_pipeline(id device, id function);
id   nvmtl_sass_kernel_for_function(id function);
id   nvmtl_sass_kernel_for_linked(id function, NSDictionary *mods, NSDictionary *fc);
BOOL nvmtl_sass_tables_wanted(void);
int  nvmtl_sass_dispatch(id encoder, MTLSize grid, MTLSize group, uint32_t kind, BOOL hasFallback);
NSDictionary<NSString *, NSData *> *nvmtl_translate_metallib(NSData *lib, NSDictionary **stages, NSDictionary **airs);
NSData *nvmtl_compile_library_entry(NSData *air, NSString *ll, NSString *stage, NSString *name, NSString **error);
void nvmtl_vendor_compile_airs(NSDictionary<NSString *, NSString *> *airs,
                               NSDictionary<NSString *, NSString *> *stages);
#include <sys/stat.h>
NSDictionary<NSString *, NSData *> *nvmtl_translate_metallib_k(NSData *lib, NSData *knownKey, NSDictionary **stages, NSDictionary **airs);
NSData *nvmtl_lib_sha256(NSData *lib);
NSData *nvmtl_libkey_for_file(NSString *path, NSData *lib, const struct stat *before);
int nvmtl_stat_same(const struct stat *a, const struct stat *b);
static char gNVMTLLibKeyAssoc, gNVMTLLibFileAssoc;
NSArray<NSString *> *nvmtl_externs_of_airs(NSDictionary<NSString *, NSString *> *airs);
NSSet<NSString *> *nvmtl_mtlb_extern_names(NSData *raw);
@interface NSObject (NVMTLExternSPI)
- (id)newExternFunctionWithName:(NSString *)name;
- (id)nvmtlAppleTwinOf:(id)lib;
@end
static nvk_queue g_nvmtl_dev_queue;
static _Atomic int g_nvmtl_dev_queue_ok;
static pthread_once_t g_nvmtl_dev_queue_once = PTHREAD_ONCE_INIT;
static void nvmtl_device_queue_init(void) {
    if (nvmtl_vk_queue_create(&g_nvmtl_dev_queue)) { nvlog("device queue FAILED"); return; }
    atomic_store_explicit(&g_nvmtl_dev_queue_ok, 1, memory_order_release);
}
static nvk_queue *nvmtl_device_queue(void) {
    pthread_once(&g_nvmtl_dev_queue_once, nvmtl_device_queue_init);
    return atomic_load_explicit(&g_nvmtl_dev_queue_ok, memory_order_acquire) ? &g_nvmtl_dev_queue : NULL;
}
/* Zero-allowlist port-scoped IOGLBundleName readiness (r72):
 * XeGfxAccel/NVAccel publish IOGLBundleName == "AppleMetalOpenGLRenderer" ONLY inside
 * onCountGrewLocked() once armed (never unarmed or headless). IOGLBundleName is explicitly
 * allowed in system.sb, application.sb, com.apple.WebKit.GPUProcess.sb, and Chrome gpu.sb
 * with zero debug.* sysctls and zero Seatbelt violations. Never cache 0 or 1 globally. */
static bool nvmtl_port_gl_bundle_ready(io_service_t port)
{
    if (port == IO_OBJECT_NULL) return false;
    CFTypeRef gl = IORegistryEntryCreateCFProperty(port, CFSTR("IOGLBundleName"), kCFAllocatorDefault, 0);
    if (!gl) return false;
    bool ok = (CFGetTypeID(gl) == CFStringGetTypeID()) &&
              (CFStringCompare((CFStringRef)gl, CFSTR("AppleMetalOpenGLRenderer"), 0) == kCFCompareEqualTo);
    CFRelease(gl);
    return ok;
}
static bool nvmtl_accel_armed_for_port(mach_port_t port)
{
    if (port != IO_OBJECT_NULL) {
        return nvmtl_port_gl_bundle_ready((io_service_t)port);
    }
    /* Fallback ONLY when no accelerator port was handed (e.g. constructor xevdec registration).
     * Fixed dual-GPU loop: continue checking NVAccel if NMXAccel exists unarmed. */
    const char *names[2] = { "NMXAccel", "NVAccel" };
    for (int i = 0; i < 2; i++) {
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(names[i]));
        if (!s) continue;
        bool ok = nvmtl_port_gl_bundle_ready(s);
        IOObjectRelease(s);
        if (ok) return true;
    }
    return false;
}
static bool nvmtl_accel_armed(void)
{
    return nvmtl_accel_armed_for_port(IO_OBJECT_NULL);
}
static bool nvmtl_port_is_headless(mach_port_t port)
{
    if (port == IO_OBJECT_NULL) return false;
    CFTypeRef h1 = IORegistryEntryCreateCFProperty((io_service_t)port, CFSTR("NMXAccelHeadless"), kCFAllocatorDefault, 0);
    bool headless = (h1 == kCFBooleanTrue);
    if (h1) CFRelease(h1);
    if (headless) return true;
    CFTypeRef h2 = IORegistryEntryCreateCFProperty((io_service_t)port, CFSTR("NVAccelHeadless"), kCFAllocatorDefault, 0);
    headless = (h2 == kCFBooleanTrue);
    if (h2) CFRelease(h2);
    return headless;
}
#include <dlfcn.h>
#include <execinfo.h>
#include <libgen.h>
// The video libraries tile and untile frames in the Blackwell (GB20x) layout. Earlier GPUs' NVDEC/NVENC use the classic
// one: on an RTX 3070 Laptop (issue #65, measured against Apple's software codecs) H.264 decode showed shifted macroblock
// rows and a green stripe, and both encoders produced torn pictures. The decoder's only difference is its untiling mode
// (1 = Blackwell, 0 = classic), so earlier GPUs load libnvdec_h264_t2d.dylib, the same library with mode 0 (51 dB on
// GA104). The encoders are not registered on them, so apps use Apple's encoder until they are fixed for those GPUs.
// Set from the I/O registry where no Metal device (and so no Vulkan device name) exists: -1 = unknown, use the name.
static _Atomic int g_video_blackwell = -1;
// One string from the per-generation profile NVRM publishes on the GPU's PCI device ("nvrm-gpu-profile": chip,
// generation, engine classes, scan-out model, video layout). False when the driver is older than the profile or the key
// is missing; callers then keep their previous rule.
static bool nvmtl_gpu_profile_string(CFStringRef key, char *out, size_t n)
{
    bool ok = false;
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &it) != KERN_SUCCESS) return false;
    for (io_object_t o; !ok && (o = IOIteratorNext(it)); IOObjectRelease(o)) {
        CFTypeRef d = IORegistryEntryCreateCFProperty(o, CFSTR("nvrm-gpu-profile"), kCFAllocatorDefault, 0);
        if (!d) continue;
        if (CFGetTypeID(d) == CFDictionaryGetTypeID()) {
            CFTypeRef v = CFDictionaryGetValue((CFDictionaryRef)d, key);
            if (v && CFGetTypeID(v) == CFStringGetTypeID()) ok = CFStringGetCString((CFStringRef)v, out, (CFIndex)n, kCFStringEncodingUTF8);
        }
        CFRelease(d);
    }
    IOObjectRelease(it);
    return ok;
}
// True when the generation the driver published is this one, whatever family follows it. The TU11x cards publish
// "Turing GTX 16" where the TU10x ones publish plain "Turing", so an exact compare left every GTX 16 card without a
// hardware encoder. Both GTX 16 chips encode on the Turing libraries: measured on a GTX 1650 (TU117), H.264 and HEVC
// 5 of 5 frames with no errors, although its profile lists no encoder class (the library allocates the class itself).
static bool nvmtl_gen_is(const char *gen, const char *name)
{
    size_t n = strlen(name);
    return !strncmp(gen, name, n) && (gen[n] == '\0' || gen[n] == ' ');
}
static bool nvmtl_video_is_blackwell(void)
{
    int cur = atomic_load_explicit(&g_video_blackwell, memory_order_acquire);
    if (cur >= 0) return cur == 1;
    char layout[32];
    if (nvmtl_gpu_profile_string(CFSTR("video-layout"), layout, sizeof layout)) {
        int val = !strcmp(layout, "blackwell") ? 1 : 0;
        atomic_store_explicit(&g_video_blackwell, val, memory_order_release);
        return val == 1;
    }
    return strstr(nvmtl_vk_device_name(), "NVK GB") != NULL;
}
// The H.264 encoder library built for this card's generation, or NULL when we ship none for it (then the app keeps
// Apple's encoder, which is what every non-Blackwell card got before these libraries existed).
// The setup a card's NVENC expects differs per generation: Turing and Ampere write the same picture setup apart from
// the class byte, and Blackwell differs in the plane offsets, the input layout and the padding. Each library is
// checked byte-for-byte against NVIDIA's own output on that generation before it ships.
// The HEVC encoder library for this card's generation. Turing and Ampere write the same HEVC setup apart from the
// class byte, checked byte-for-byte against NVIDIA's own output on each; Blackwell differs in the layout as it does
// for H.264.
static const char *nvmtl_nvenc_hevc_library_for_this_gpu(void)
{
    char gen[32];
    if (!nvmtl_gpu_profile_string(CFSTR("generation"), gen, sizeof gen))
        return nvmtl_video_is_blackwell() ? "libnvenc_hevc.dylib" : NULL;
    if (nvmtl_gen_is(gen, "Blackwell")) return "libnvenc_hevc.dylib";
    if (nvmtl_gen_is(gen, "Ampere")) return "libnvenc_hevc_ga10x.dylib";
    if (nvmtl_gen_is(gen, "Turing")) return "libnvenc_hevc_tu10x.dylib";
    return NULL;
}
static const char *nvmtl_nvenc_library_for_this_gpu(void)
{
    char gen[32];
    if (!nvmtl_gpu_profile_string(CFSTR("generation"), gen, sizeof gen)) {
        // No profile: fall back to the name test, which only recognises Blackwell.
        return nvmtl_video_is_blackwell() ? "libnvenc_h264.dylib" : NULL;
    }
    if (nvmtl_gen_is(gen, "Blackwell")) return "libnvenc_h264.dylib";
    if (nvmtl_gen_is(gen, "Ampere")) return "libnvenc_h264_ga10x.dylib";
    if (nvmtl_gen_is(gen, "Turing")) return "libnvenc_h264_tu10x.dylib";
    return NULL;
}
static bool nvmtl_is_sandboxed(void)
{
    typedef int (*sandbox_check_fn)(pid_t, const char *, int, ...);
    static sandbox_check_fn sbc = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sbc = (sandbox_check_fn)dlsym(RTLD_DEFAULT, "sandbox_check");
    });
    return sbc ? (sbc(getpid(), NULL, 0) != 0) : false;
}
static bool nvmtl_signed_by_apple(void)
{
    extern int csops(pid_t, unsigned int, void *, size_t);   /* not in the SDK */
    static bool apple;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uint32_t flags = 0;
        apple = csops(getpid(), 0 /* CS_OPS_STATUS */, &flags, sizeof flags) == 0 && (flags & 0x04000000 /* CS_PLATFORM_BINARY */) != 0;
        /* Apple's apps from the App Store are no platform binaries: go by the signed identifier. A long one is cut (ERANGE). */
        struct { uint32_t magic, length; char name[256]; } ident = { 0 };
        if (!apple) { (void)csops(getpid(), 11 /* CS_OPS_IDENTITY */, &ident, sizeof ident); apple = !strncmp(ident.name, "com.apple.", 10); }
    });
    return apple;
}
static unsigned nvmtl_process_video_policy(bool gpu_open)
{
    return nvmtl_video_policy(getprogname(), nvmtl_signed_by_apple(), nvmtl_is_sandboxed(), gpu_open);
}

static bool nvmtl_video_can_open_gpu(bool intel)
{
    if (nvmtl_vk_device_opened(intel ? 0x8086 : 0x10de)) return true;
    io_service_t accel = IOServiceGetMatchingService(kIOMainPortDefault,
        IOServiceMatching(intel ? "NMXAccel" : "NVAccel"));
    if (!accel && intel)
        accel = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NVAccel"));
    if (!accel) return false;
    io_connect_t conn = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceOpen(accel, mach_task_self(), intel ? 0x58474452u /* 'XGDR' */ : 0, &conn);
    IOObjectRelease(accel);
    if (kr != KERN_SUCCESS) return false;
    IOServiceClose(conn);
    return true;
}
static void nvmtl_nvdec_register(void)
{
    typedef int32_t (*RegFn)(uint32_t, CFDictionaryRef, void *);
    RegFn reg = (RegFn)dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo");
    if (!reg) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *me = getprogname();
        if (getenv("NVMTL_NO_NVDEC")) { nvlog("nvdec: NVMTL_NO_NVDEC set - not registering in %s", me); return; }
        Dl_info di;
        if (!dladdr((const void *)nvmtl_nvdec_register, &di) || !di.dli_fname) { nvlog("nvdec: dladdr failed - not registering"); return; }
        char dir[1024], path[1200];
        strlcpy(dir, di.dli_fname, sizeof dir);
        snprintf(path, sizeof path, "%s/%s", dirname(dir), nvmtl_video_is_blackwell() ? "libnvdec_h264.dylib" : "libnvdec_h264_t2d.dylib");
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!h) { nvlog("nvdec: dlopen %s FAILED: %s", path, dlerror()); return; }
        void *fac = dlsym(h, "NVDecH264_CreateInstance");
        if (!fac) { nvlog("nvdec: %s has no NVDecH264_CreateInstance", path); return; }
        NSDictionary *info = @{ @"CMClassImplementationID": @"com.nvmtl.videodecoder.avc.nvdec",
                                @"VTRating": @1000, @"VTIsHardwareAccelerated": @YES };
        int32_t st = reg('avc1', (__bridge CFDictionaryRef)info, fac);
        nvlog("nvdec: H.264 decoder %s in %s (VTRegisterVideoDecoderWithInfo -> %d, rating 1000, %s)",
              st ? "NOT registered" : "REGISTERED", me, (int)st, path);
    });
}
static void nvmtl_nvenc_register(void)
{
    typedef int32_t (*RegFn)(uint32_t, CFDictionaryRef, void *);
    RegFn reg = (RegFn)dlsym(RTLD_DEFAULT, "VTRegisterVideoEncoderWithInfo");
    if (!reg) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *me = getprogname();
        if (getenv("NVMTL_NO_NVENC")) { nvlog("nvenc: NVMTL_NO_NVENC set - not registering in %s", me); return; }
        const char *lib = nvmtl_nvenc_library_for_this_gpu();
        if (!lib) { nvlog("nvenc: no encoder library for %s - H.264 encode stays on Apple's encoder", nvmtl_vk_device_name()); return; }
        Dl_info di;
        if (!dladdr((const void *)nvmtl_nvenc_register, &di) || !di.dli_fname) { nvlog("nvenc: dladdr failed - not registering"); return; }
        char dir[1024], path[1200];
        strlcpy(dir, di.dli_fname, sizeof dir);
        snprintf(path, sizeof path, "%s/%s", dirname(dir), lib);
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!h) { nvlog("nvenc: dlopen %s FAILED: %s", path, dlerror()); return; }
        void *fac = dlsym(h, "NVEncH264_CreateInstance");
        if (!fac) { nvlog("nvenc: %s has no NVEncH264_CreateInstance", path); return; }
        NSDictionary *info = @{ @"CMClassImplementationID": @"com.nvmtl.videoencoder.avc.nvenc",
                                @"CMClassImplementationName": @"NVIDIA NVENC H.264",
                                @"VTRating": @1000, @"VTIsHardwareAccelerated": @YES };
        int32_t st = reg('avc1', (__bridge CFDictionaryRef)info, fac);
        nvlog("nvenc: H.264 encoder %s in %s (VTRegisterVideoEncoderWithInfo -> %d, rating 1000, %s)",
              st ? "NOT registered" : "REGISTERED", me, (int)st, path);
    });
}
// An encoder built outside this driver can register itself beside ours and let VTRating decide which
// one an app gets, so both can be installed and compared. The one this was written for reports H.264
// at about 5 ms where the library we ship takes about 12, and it runs on Turing, Ampere and Ada,
// which nvmtl_nvenc_register above turns away for not being Blackwell.
// Off unless NVMTL_NVENCVT names this process (or is 1), from nvrm610.conf or the environment.
// This loads code into every app that encodes, so the library and the directory holding it must be
// ours and nobody else's. The firmware taught this: it used to sit in /Users/Shared, which is mode
// 1777, and the only permission step was a chmod that adds read bits and never takes write away, so
// a directory left there by any user was adopted as-is. A path anyone can write is not a path you can
// trust. lstat, not stat: a symlink must not be followed into something else.
static bool nvmtl_loadable_root_only(const char *path)
{
    struct stat st;
    if (lstat(path, &st) != 0 || !S_ISREG(st.st_mode)) return false;
    if (st.st_uid != 0 || (st.st_mode & (S_IWGRP | S_IWOTH))) return false;
    char dir[1024]; strlcpy(dir, path, sizeof dir);
    char *d = dirname(dir);
    struct stat ds;                                  // a writable directory lets the file be swapped
    if (!d || lstat(d, &ds) != 0 || !S_ISDIR(ds.st_mode)) return false;
    return ds.st_uid == 0 && !(ds.st_mode & (S_IWGRP | S_IWOTH));
}
static void nvmtl_nvencvt_register(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *me = getprogname();
        const char *sel = getenv("NVMTL_NVENCVT");
        if (!sel || !*sel || !strcmp(sel, "0")) return;
        if (strcmp(sel, "1")) {                      // a process list, so one app can be moved over at a time
            char list[512]; strlcpy(list, sel, sizeof list);
            bool named = false;
            for (char *t = strtok(list, ", :"); t && !named; t = strtok(NULL, ", :")) named = !strcmp(t, me);
            if (!named) return;
        }
        Dl_info di;
        if (!dladdr((const void *)nvmtl_nvencvt_register, &di) || !di.dli_fname) { nvlog("nvencvt: dladdr failed - not registering"); return; }
        char dir[1024], path[1200];
        strlcpy(dir, di.dli_fname, sizeof dir);
        snprintf(path, sizeof path, "%s/libnvencvt.dylib", dirname(dir));
        if (!nvmtl_loadable_root_only(path)) {
            nvlog("nvencvt: %s is absent, or is not a root-owned file inside a root-owned directory - REFUSED", path);
            return;
        }
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!h) { nvlog("nvencvt: dlopen %s FAILED: %s", path, dlerror()); return; }
        typedef int32_t (*RegFn)(int);
        RegFn r = (RegFn)dlsym(h, "NVEncVT_Register");
        if (!r) { nvlog("nvencvt: %s has no NVEncVT_Register", path); return; }
        int rating = 1100;                           // above our own 1000, so the opt-in one wins where it is asked for
        const char *rv = getenv("NVMTL_NVENCVT_RATING");
        if (rv) { int v = atoi(rv); if (v > 0) rating = v; }
        int32_t st = r(rating);
        nvlog("nvencvt: external encoder %s in %s (NVEncVT_Register -> %d, rating %d, %s)",
              st ? "NOT registered" : "REGISTERED", me, (int)st, rating, path);
    });
}
static void nvmtl_nvdec_hevc_register(void)
{
    typedef int32_t (*RegFn)(uint32_t, CFDictionaryRef, void *);
    RegFn reg = (RegFn)dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo");
    if (!reg) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *me = getprogname();
        if (getenv("NVMTL_NO_NVDEC_HEVC")) { nvlog("nvdec: NVMTL_NO_NVDEC_HEVC set - not registering HEVC in %s", me); return; }
        Dl_info di;
        if (!dladdr((const void *)nvmtl_nvdec_hevc_register, &di) || !di.dli_fname) { nvlog("nvdec: dladdr failed - not registering HEVC"); return; }
        char dir[1024], path[1200];
        strlcpy(dir, di.dli_fname, sizeof dir);
        snprintf(path, sizeof path, "%s/libnvdec_hevc.dylib", dirname(dir));
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!h) { nvlog("nvdec: dlopen %s FAILED: %s", path, dlerror()); return; }
        void *fac = dlsym(h, "NVDecHEVC_CreateInstance");
        if (!fac) { nvlog("nvdec: %s has no NVDecHEVC_CreateInstance", path); return; }
        NSDictionary *info = @{ @"CMClassImplementationID": @"com.nvmtl.videodecoder.hevc.nvdec",
                                @"VTRating": @1000, @"VTIsHardwareAccelerated": @YES };
        int32_t st = reg('hvc1', (__bridge CFDictionaryRef)info, fac);
        nvlog("nvdec: HEVC decoder %s in %s (VTRegisterVideoDecoderWithInfo -> %d, rating 1000, %s)",
              st ? "NOT registered" : "REGISTERED", me, (int)st, path);
    });
}
static bool nvmtl_is_chromium_gpu_helper(const char *me)
{
    int *argcp = _NSGetArgc();
    char ***argvp = _NSGetArgv();
    return nvmtl_match_chromium_gpu_helper(me, argcp ? *argcp : 0, (argvp && *argvp) ? *argvp : NULL);
}
static _Atomic(void *) g_xevdec_dylib;
static void nvmtl_xevdec_prewarm(void) {
    const char *me = getprogname();
    void *h = atomic_load_explicit(&g_xevdec_dylib, memory_order_acquire);
    if (!h || (!nvmtl_is_decode_service(me) && !nvmtl_is_chromium_gpu_helper(me))) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        typedef void (*PrewarmFn)(void);
        PrewarmFn pw = (PrewarmFn)dlsym(h, "XeVDec_Prewarm");
        if (pw) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                pw();
            });
        }
    });
}
static uint32_t nvmtl_video_pci_device(uint16_t vendor)
{
    uint32_t dev = 0;
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &it) == KERN_SUCCESS) {
        for (io_object_t o; !dev && (o = IOIteratorNext(it)); IOObjectRelease(o)) {
            CFTypeRef v = IORegistryEntryCreateCFProperty(o, CFSTR("vendor-id"), kCFAllocatorDefault, 0);
            CFTypeRef c = IORegistryEntryCreateCFProperty(o, CFSTR("class-code"), kCFAllocatorDefault, 0);
            CFTypeRef d = IORegistryEntryCreateCFProperty(o, CFSTR("device-id"), kCFAllocatorDefault, 0);
            uint32_t vv = 0, cc = 0, dd = 0;
            if (v && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)v) >= 4)
                CFDataGetBytes((CFDataRef)v, CFRangeMake(0, 4), (UInt8 *)&vv);
            if (c && CFGetTypeID(c) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)c) >= 4)
                CFDataGetBytes((CFDataRef)c, CFRangeMake(0, 4), (UInt8 *)&cc);
            if (d && CFGetTypeID(d) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)d) >= 4)
                CFDataGetBytes((CFDataRef)d, CFRangeMake(0, 4), (UInt8 *)&dd);
            if ((vv & 0xffff) == vendor && (cc >> 16) == 0x03) dev = dd & 0xffff;
            if (v) CFRelease(v);
            if (c) CFRelease(c);
            if (d) CFRelease(d);
        }
        IOObjectRelease(it);
    }
    return dev;
}
static bool nvmtl_detect_intel_gpu(void)
{
    if (nvmtl_video_pci_device(0x8086)) return true;
    const char *xeServices[3] = { "XeGfx", "XeGfxDeviceControl", "XeGfxIntelFramebuffer" };
    for (int i = 0; i < 3; i++) {
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(xeServices[i]));
        if (s) { IOObjectRelease(s); return true; }
    }
    return false;
}
static int32_t nvmtl_xevdec_xpc_fallback_factory(void *unused, CFAllocatorRef alloc, CFTypeRef *out)
{
    (void)unused;
    (void)alloc;
    if (out) *out = NULL;
    return -12906; /* kVTCouldNotFindVideoDecoderErr: never runs locally when out-of-process XPC is active */
}

/* ---- Delegated XPC Relay VTVideoDecoder (Round 50 / r50) ----
 * Processes carrying Apple's `com.apple.developer.videotoolbox.client-sandboxed-decoder`
 * entitlement (notably Safari's `com.apple.WebKit.GPU`) bypass out-of-process XPC for
 * H.264/VP9 and invoke the registered FigRegistry factory in-process instead.
 * This thin VTVideoDecoder resolves all CoreMedia/VideoToolbox symbols via dlsym
 * (ZERO dlopen, ZERO extra framework links) and relays decode via 100% public
 * VTDecompressionSessionCreate using internal relay FourCCs ('xea1'/'xev9'), which
 * VideoToolbox routes natively out-of-process to VTDecoderXPCService (XeVDec GT1 Vulkan Video). */

typedef struct { int32_t width; int32_t height; } nvmtl_cm_dims_t;
typedef struct { int64_t value; int32_t timescale; uint32_t flags; int64_t epoch; } nvmtl_cm_time_t;
typedef struct { nvmtl_cm_time_t duration; nvmtl_cm_time_t pts; nvmtl_cm_time_t dts; } nvmtl_cm_timing_t;
typedef struct { void *cb; void *refCon; } nvmtl_vt_cb_rec_t;

#pragma pack(push, 4)
typedef struct {
    uint32_t version;
    size_t   derivedStorageSize;
    int32_t  (*init)(CFTypeRef obj);
    void     (*finalize)(CFTypeRef obj);
    int32_t  (*invalidate)(CFTypeRef obj);
    CFStringRef (*copyFormattingDesc)(CFTypeRef obj);
    int32_t  (*copyProperty)(CFTypeRef obj, CFStringRef key, CFAllocatorRef alloc, void *valOut);
    int32_t  (*setProperty)(CFTypeRef obj, CFStringRef key, CFTypeRef val);
    int32_t  (*clearProperty)(CFTypeRef obj, CFStringRef key);
    void    *reserved[3];
} nvmtl_cm_base_class_t;

typedef struct {
    uint32_t version;
    int32_t  (*startSession)(CFTypeRef dec, CFTypeRef session, CFTypeRef fmt);
    int32_t  (*decodeFrame)(CFTypeRef dec, void *frameRef, CFTypeRef sbuf, uint32_t flags, uint32_t *infoFlagsOut);
    int32_t  (*copySupportedPropertyDictionary)(CFTypeRef dec, CFDictionaryRef *outDict);
    void    *reserved0;
    void    *reserved1;
    Boolean  (*canAcceptFormatDescription)(CFTypeRef dec, CFTypeRef newFmt);
    int32_t  (*finishDelayedFrames)(CFTypeRef dec);
    void    *tileStart;
    void    *tileDecode;
    void    *tileFinish;
} nvmtl_vt_dec_class_t;
#pragma pack(pop)

typedef struct {
    uint64_t                    flags;
    const nvmtl_cm_base_class_t *baseClass;
    const nvmtl_vt_dec_class_t  *derivedClass;
} nvmtl_cm_derived_vtable_t;

typedef struct {
    bool ready;
    uint64_t (*vtGetClassID)(void);
    CFTypeRef (*vtGetCMBase)(CFTypeRef);
    void *(*cmGetDerivedStorage)(CFTypeRef);
    int32_t (*cmDerivedCreate)(CFAllocatorRef, const void *, uint64_t, CFTypeRef *);
    int32_t (*vtEmitFrame)(CFTypeRef, void *, int32_t, uint32_t, CFTypeRef);
    CFDictionaryRef (*vtGetDestAttrs)(CFTypeRef);
    Boolean (*vtRunningInProcess)(void);
    int32_t (*cmVideoFmtCreate)(CFAllocatorRef, uint32_t, int32_t, int32_t, CFDictionaryRef, CFTypeRef *);
    nvmtl_cm_dims_t (*cmVideoFmtGetDims)(CFTypeRef);
    uint32_t (*cmFmtGetSubType)(CFTypeRef);
    CFDictionaryRef (*cmFmtGetExts)(CFTypeRef);
    Boolean (*cmFmtEqual)(CFTypeRef, CFTypeRef);
    CFTypeRef (*cmSbGetDataBuf)(CFTypeRef);
    size_t (*cmBbGetDataLen)(CFTypeRef);
    CFTypeRef (*cmSbGetFmt)(CFTypeRef);
    CFIndex (*cmSbGetNumSamples)(CFTypeRef);
    int32_t (*cmSbGetTiming)(CFTypeRef, CFIndex, nvmtl_cm_timing_t *);
    int32_t (*cmSbGetTimingArr)(CFTypeRef, CFIndex, nvmtl_cm_timing_t *, CFIndex *);
    size_t (*cmSbGetSampleSize)(CFTypeRef, CFIndex);
    int32_t (*cmSbGetSampleSizeArr)(CFTypeRef, CFIndex, size_t *, CFIndex *);
    CFArrayRef (*cmSbGetAttsArr)(CFTypeRef, Boolean);
    int32_t (*cmSbCreateReady)(CFAllocatorRef, CFTypeRef, CFTypeRef, CFIndex, CFIndex,
                               const nvmtl_cm_timing_t *, CFIndex, const size_t *, CFTypeRef *);
    CFDictionaryRef (*cmCopyAtts)(CFAllocatorRef, CFTypeRef, uint32_t);
    void (*cmSetAtts)(CFTypeRef, CFDictionaryRef, uint32_t);
    int32_t (*vtDecCreate)(CFAllocatorRef, CFTypeRef, CFDictionaryRef, CFDictionaryRef,
                           const nvmtl_vt_cb_rec_t *, CFTypeRef *);
    int32_t (*vtDecDecode)(CFTypeRef, CFTypeRef, uint32_t, void *, uint32_t *);
    int32_t (*vtDecFinishDelayed)(CFTypeRef);
    int32_t (*vtDecWaitAsync)(CFTypeRef);
    Boolean (*vtDecCanAcceptFmt)(CFTypeRef, CFTypeRef);
    void (*vtDecInvalidate)(CFTypeRef);
    int32_t (*vtSessSetProp)(CFTypeRef, CFStringRef, CFTypeRef);
    int32_t (*vtSessCopyProp)(CFTypeRef, CFStringRef, CFAllocatorRef, void *);
    CFStringRef kEnableHW;
    CFStringRef kRequireHW;
    CFStringRef kDecoderID;
    CFStringRef kUsingHW;
    CFStringRef kIOSurfaceProps;
    CFStringRef kMetalCompat;
    CFStringRef kRWStatusKey;
    CFStringRef kRWStatusRW;
    CFStringRef kRWStatusRO;
} nvmtl_xpc_relay_spi_t;

static nvmtl_xpc_relay_spi_t g_xpc_relay_spi;

static CFStringRef nvmtl_dlsym_cfstr(const char *sym, CFStringRef fallback)
{
    CFStringRef *p = (CFStringRef *)dlsym(RTLD_DEFAULT, sym);
    return (p && *p) ? *p : fallback;
}

static bool nvmtl_xpc_relay_spi_ensure(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        nvmtl_xpc_relay_spi_t *s = &g_xpc_relay_spi;
        s->vtGetClassID        = (uint64_t (*)(void))dlsym(RTLD_DEFAULT, "VTVideoDecoderGetClassID");
        s->vtGetCMBase         = (CFTypeRef (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "VTVideoDecoderGetCMBaseObject");
        s->cmGetDerivedStorage = (void *(*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMBaseObjectGetDerivedStorage");
        s->cmDerivedCreate     = (int32_t (*)(CFAllocatorRef, const void *, uint64_t, CFTypeRef *))dlsym(RTLD_DEFAULT, "CMDerivedObjectCreate");
        s->vtEmitFrame         = (int32_t (*)(CFTypeRef, void *, int32_t, uint32_t, CFTypeRef))dlsym(RTLD_DEFAULT, "VTDecoderSessionEmitDecodedFrame");
        s->vtGetDestAttrs      = (CFDictionaryRef (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "VTDecoderSessionGetDestinationPixelBufferAttributes");
        s->vtRunningInProcess  = (Boolean (*)(void))dlsym(RTLD_DEFAULT, "VTAreVideoDecodersRunningInProcess");
        s->cmVideoFmtCreate    = (int32_t (*)(CFAllocatorRef, uint32_t, int32_t, int32_t, CFDictionaryRef, CFTypeRef *))dlsym(RTLD_DEFAULT, "CMVideoFormatDescriptionCreate");
        s->cmVideoFmtGetDims   = (nvmtl_cm_dims_t (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMVideoFormatDescriptionGetDimensions");
        s->cmFmtGetSubType     = (uint32_t (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMFormatDescriptionGetMediaSubType");
        s->cmFmtGetExts        = (CFDictionaryRef (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMFormatDescriptionGetExtensions");
        s->cmFmtEqual          = (Boolean (*)(CFTypeRef, CFTypeRef))dlsym(RTLD_DEFAULT, "CMFormatDescriptionEqual");
        s->cmSbGetDataBuf      = (CFTypeRef (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMSampleBufferGetDataBuffer");
        s->cmBbGetDataLen      = (size_t (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMBlockBufferGetDataLength");
        s->cmSbGetFmt          = (CFTypeRef (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMSampleBufferGetFormatDescription");
        s->cmSbGetNumSamples   = (CFIndex (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "CMSampleBufferGetNumSamples");
        s->cmSbGetTiming       = (int32_t (*)(CFTypeRef, CFIndex, nvmtl_cm_timing_t *))dlsym(RTLD_DEFAULT, "CMSampleBufferGetSampleTimingInfo");
        s->cmSbGetTimingArr    = (int32_t (*)(CFTypeRef, CFIndex, nvmtl_cm_timing_t *, CFIndex *))dlsym(RTLD_DEFAULT, "CMSampleBufferGetSampleTimingInfoArray");
        s->cmSbGetSampleSize   = (size_t (*)(CFTypeRef, CFIndex))dlsym(RTLD_DEFAULT, "CMSampleBufferGetSampleSize");
        s->cmSbGetSampleSizeArr = (int32_t (*)(CFTypeRef, CFIndex, size_t *, CFIndex *))dlsym(RTLD_DEFAULT, "CMSampleBufferGetSampleSizeArray");
        s->cmSbGetAttsArr      = (CFArrayRef (*)(CFTypeRef, Boolean))dlsym(RTLD_DEFAULT, "CMSampleBufferGetSampleAttachmentsArray");
        s->cmSbCreateReady     = (int32_t (*)(CFAllocatorRef, CFTypeRef, CFTypeRef, CFIndex, CFIndex,
                                              const nvmtl_cm_timing_t *, CFIndex, const size_t *, CFTypeRef *))dlsym(RTLD_DEFAULT, "CMSampleBufferCreateReady");
        s->cmCopyAtts          = (CFDictionaryRef (*)(CFAllocatorRef, CFTypeRef, uint32_t))dlsym(RTLD_DEFAULT, "CMCopyDictionaryOfAttachments");
        s->cmSetAtts           = (void (*)(CFTypeRef, CFDictionaryRef, uint32_t))dlsym(RTLD_DEFAULT, "CMSetAttachments");
        s->vtDecCreate         = (int32_t (*)(CFAllocatorRef, CFTypeRef, CFDictionaryRef, CFDictionaryRef,
                                              const nvmtl_vt_cb_rec_t *, CFTypeRef *))dlsym(RTLD_DEFAULT, "VTDecompressionSessionCreate");
        s->vtDecDecode         = (int32_t (*)(CFTypeRef, CFTypeRef, uint32_t, void *, uint32_t *))dlsym(RTLD_DEFAULT, "VTDecompressionSessionDecodeFrame");
        s->vtDecFinishDelayed  = (int32_t (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "VTDecompressionSessionFinishDelayedFrames");
        s->vtDecWaitAsync      = (int32_t (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "VTDecompressionSessionWaitForAsynchronousFrames");
        s->vtDecCanAcceptFmt   = (Boolean (*)(CFTypeRef, CFTypeRef))dlsym(RTLD_DEFAULT, "VTDecompressionSessionCanAcceptFormatDescription");
        s->vtDecInvalidate     = (void (*)(CFTypeRef))dlsym(RTLD_DEFAULT, "VTDecompressionSessionInvalidate");
        s->vtSessSetProp       = (int32_t (*)(CFTypeRef, CFStringRef, CFTypeRef))dlsym(RTLD_DEFAULT, "VTSessionSetProperty");
        s->vtSessCopyProp      = (int32_t (*)(CFTypeRef, CFStringRef, CFAllocatorRef, void *))dlsym(RTLD_DEFAULT, "VTSessionCopyProperty");
        s->kEnableHW           = nvmtl_dlsym_cfstr("kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder",
                                                   CFSTR("EnableHardwareAcceleratedVideoDecoder"));
        s->kRequireHW          = nvmtl_dlsym_cfstr("kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder",
                                                   CFSTR("RequireHardwareAcceleratedVideoDecoder"));
        s->kDecoderID          = nvmtl_dlsym_cfstr("kVTVideoDecoderSpecification_DecoderID", CFSTR("DecoderID"));
        s->kUsingHW            = nvmtl_dlsym_cfstr("kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder",
                                                   CFSTR("UsingHardwareAcceleratedVideoDecoder"));
        s->kIOSurfaceProps     = nvmtl_dlsym_cfstr("kCVPixelBufferIOSurfacePropertiesKey", CFSTR("IOSurfaceProperties"));
        s->kMetalCompat        = nvmtl_dlsym_cfstr("kCVPixelBufferMetalCompatibilityKey", CFSTR("MetalCompatibility"));
        s->kRWStatusKey        = nvmtl_dlsym_cfstr("kVTPropertyReadWriteStatusKey", CFSTR("ReadWriteStatus"));
        s->kRWStatusRW         = nvmtl_dlsym_cfstr("kVTPropertyReadWriteStatus_ReadWrite", CFSTR("ReadWrite"));
        s->kRWStatusRO         = nvmtl_dlsym_cfstr("kVTPropertyReadWriteStatus_ReadOnly", CFSTR("ReadOnly"));
        s->ready = (s->vtGetClassID && s->vtGetCMBase && s->cmGetDerivedStorage && s->cmDerivedCreate &&
                    s->vtEmitFrame && s->vtRunningInProcess && s->cmVideoFmtCreate && s->cmVideoFmtGetDims &&
                    s->cmFmtGetSubType && s->cmFmtGetExts && s->cmFmtEqual && s->cmSbGetDataBuf &&
                    s->cmBbGetDataLen && s->cmSbGetFmt && s->cmSbGetNumSamples && s->cmSbGetTiming &&
                    s->cmSbGetSampleSize && s->cmSbCreateReady && s->vtDecCreate && s->vtDecDecode &&
                    s->vtDecFinishDelayed && s->vtDecWaitAsync && s->vtDecCanAcceptFmt && s->vtDecInvalidate &&
                    s->vtSessSetProp && s->vtSessCopyProp);
    });
    return g_xpc_relay_spi.ready;
}

typedef struct {
    pthread_mutex_t        lock;
    pthread_mutex_t        emitMtx;
    pthread_cond_t         emitCond;
    int                    inEmit;
    int                    cbWaitDepth;
    CFTypeRef              outerSession;
    CFTypeRef              innerSession;
    CFTypeRef              origFmt;
    CFTypeRef              relayFmt;
    CFMutableDictionaryRef pendingProps;
    uint32_t               relayCodec;
    bool                   realTime;
    bool                   realTimeExplicit;
    bool                   maximizePowerEff;
    _Atomic int32_t        inFlightFrames;
    _Atomic int32_t        refCount;
    _Atomic bool           invalidated;
} nvmtl_xpc_relay_state_t;

static inline void nvmtl_xpc_relay_inflight_dec(nvmtl_xpc_relay_state_t *s)
{
    if (!s) return;
    int32_t cur = atomic_load_explicit(&s->inFlightFrames, memory_order_relaxed);
    while (cur > 0) {
        if (atomic_compare_exchange_weak_explicit(&s->inFlightFrames, &cur,
                                                  nvmtl_xpc_relay_inflight_sub_clamped(cur),
                                                  memory_order_acq_rel, memory_order_relaxed))
            break;
    }
}

typedef struct nvmtl_xpc_relay_cb_node {
    const nvmtl_xpc_relay_state_t  *state;
    struct nvmtl_xpc_relay_cb_node *prev;
} nvmtl_xpc_relay_cb_node_t;

/* Per-thread stack of active relay emit callbacks so concurrent or nested/re-entrant
 * callbacks never overwrite a shared atomic thread slot (r51). */
static __thread nvmtl_xpc_relay_cb_node_t *g_xpc_relay_cb_stack;

static inline int nvmtl_xpc_relay_self_cb_depth(const nvmtl_xpc_relay_state_t *s)
{
    int depth = 0;
    for (nvmtl_xpc_relay_cb_node_t *n = g_xpc_relay_cb_stack; n != NULL; n = n->prev) {
        if (n->state == s) depth++;
    }
    return depth;
}

static inline void nvmtl_xpc_relay_state_retain(nvmtl_xpc_relay_state_t *s)
{
    if (s) atomic_fetch_add_explicit(&s->refCount, 1, memory_order_relaxed);
}

static void nvmtl_xpc_relay_state_release(nvmtl_xpc_relay_state_t *s)
{
    if (!s) return;
    if (atomic_fetch_sub_explicit(&s->refCount, 1, memory_order_acq_rel) == 1) {
        pthread_cond_destroy(&s->emitCond);
        pthread_mutex_destroy(&s->emitMtx);
        pthread_mutex_destroy(&s->lock);
        free(s);
    }
}

static void nvmtl_xpc_relay_teardown_inner(nvmtl_xpc_relay_state_t *s, CFTypeRef inner, bool onCb)
{
    if (!inner) return;
    if (!onCb) {
        g_xpc_relay_spi.vtDecInvalidate(inner);
        CFRelease(inner);
        nvmtl_xpc_relay_state_release(s);
    } else {
        /* Cannot synchronously call VTDecompressionSessionInvalidate(inner) on inner's own
         * callback thread (WaitForAsynchronousFrames would self-deadlock). Defer off-thread;
         * inner's refCount keeps s alive until vtDecInvalidate(inner)+CFRelease(inner) finishes. */
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            g_xpc_relay_spi.vtDecInvalidate(inner);
            CFRelease(inner);
            nvmtl_xpc_relay_state_release(s);
        });
    }
}

static __thread void *g_xpc_relay_sync_fref;
static __thread bool  g_xpc_relay_sync_emitted;

static int32_t nvmtl_xevdec_run_av1_prewarm_sync(const char *who, bool force);

static inline nvmtl_xpc_relay_state_t *nvmtl_xpc_relay_state_from_base(CFTypeRef obj)
{
    if (!obj || !g_xpc_relay_spi.cmGetDerivedStorage) return NULL;
    void **st = (void **)g_xpc_relay_spi.cmGetDerivedStorage(obj);
    return st ? (nvmtl_xpc_relay_state_t *)(*st) : NULL;
}

static inline nvmtl_xpc_relay_state_t *nvmtl_xpc_relay_state_from_dec(CFTypeRef dec)
{
    if (!dec || !g_xpc_relay_spi.vtGetCMBase) return NULL;
    return nvmtl_xpc_relay_state_from_base(g_xpc_relay_spi.vtGetCMBase(dec));
}

static void nvmtl_xpc_relay_dict_copy_entry(const void *k, const void *v, void *ctx)
{
    if (k && v && ctx) CFDictionarySetValue((CFMutableDictionaryRef)ctx, k, v);
}

static void nvmtl_xpc_relay_replay_prop(const void *k, const void *v, void *ctx)
{
    if (k && ctx && g_xpc_relay_spi.vtSessSetProp)
        (void)g_xpc_relay_spi.vtSessSetProp((CFTypeRef)ctx, (CFStringRef)k, (CFTypeRef)v);
}

static CFTypeRef nvmtl_xpc_relay_clone_fmt(CFTypeRef srcFmt, uint32_t relayCodec)
{
    if (!srcFmt || !relayCodec) return NULL;
    nvmtl_cm_dims_t dim = g_xpc_relay_spi.cmVideoFmtGetDims(srcFmt);
    if (dim.width <= 0 || dim.height <= 0) return NULL;
    CFDictionaryRef exts = g_xpc_relay_spi.cmFmtGetExts(srcFmt);
    CFMutableDictionaryRef cleanExts = NULL;
    if (exts && CFDictionaryContainsKey(exts, CFSTR("VerbatimSampleDescription"))) {
        /* Strip VerbatimSampleDescription whose stsd header carries the original FourCC ('avc1'/'vp09')
         * so XPC serialization of the cloned 'xea1'/'xev9' CMFormatDescription stays self-consistent. */
        cleanExts = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, exts);
        if (cleanExts) {
            CFDictionaryRemoveValue(cleanExts, CFSTR("VerbatimSampleDescription"));
            exts = cleanExts;
        }
    }
    CFTypeRef outFmt = NULL;
    int32_t st = g_xpc_relay_spi.cmVideoFmtCreate(kCFAllocatorDefault, relayCodec, dim.width, dim.height, exts, &outFmt);
    if (cleanExts) CFRelease(cleanExts);
    if (st != 0) {
        if (outFmt) CFRelease(outFmt);
        return NULL;
    }
    return outFmt;
}

static void nvmtl_xpc_relay_emit_frame(nvmtl_xpc_relay_state_t *s, void *frameRef,
                                       int32_t status, uint32_t infoFlags, CFTypeRef imageBuffer)
{
    if (!s || !frameRef) return;
    nvmtl_xpc_relay_state_retain(s);
    pthread_mutex_lock(&s->emitMtx);
    CFTypeRef outer = s->outerSession;
    if (!outer) {
        pthread_mutex_unlock(&s->emitMtx);
        nvmtl_xpc_relay_state_release(s);
        return;
    }
    const bool inv = atomic_load_explicit(&s->invalidated, memory_order_acquire);
    s->inEmit++;
    pthread_mutex_unlock(&s->emitMtx);

    nvmtl_xpc_relay_cb_node_t cbNode = { .state = s, .prev = g_xpc_relay_cb_stack };
    g_xpc_relay_cb_stack = &cbNode;
    if (inv) {
        /* Even while invalidating, outer VTDecompressionSessionWaitForAsynchronousFrames waits
         * on its FigSemaphore until every in-flight frameRef is completed (as FrameDropped). */
        (void)g_xpc_relay_spi.vtEmitFrame(outer, frameRef, -12903,
                                          nvmtl_xpc_relay_drop_info_flags(infoFlags), NULL);
    } else {
        (void)g_xpc_relay_spi.vtEmitFrame(outer, frameRef, status, infoFlags, imageBuffer);
    }
    g_xpc_relay_cb_stack = cbNode.prev;

    pthread_mutex_lock(&s->emitMtx);
    s->inEmit--;
    /* Always broadcast on every decrement: an on-callback invalidate/finalize waiter sleeps
     * on (inEmit > cbWaitDepth) where cbWaitDepth >= 1 (e.g. inEmit 2 -> 1), not just == 0. */
    pthread_cond_broadcast(&s->emitCond);
    pthread_mutex_unlock(&s->emitMtx);
    nvmtl_xpc_relay_state_release(s);
}

static void nvmtl_xpc_relay_drain_emits(nvmtl_xpc_relay_state_t *s, int selfDepth)
{
    pthread_mutex_lock(&s->emitMtx);
    if (selfDepth > 0) {
        s->cbWaitDepth += selfDepth;
        pthread_cond_broadcast(&s->emitCond);
    }
    while (s->inEmit > (selfDepth > 0 ? s->cbWaitDepth : 0))
        pthread_cond_wait(&s->emitCond, &s->emitMtx);
    if (selfDepth > 0) {
        s->cbWaitDepth -= selfDepth;
        pthread_cond_broadcast(&s->emitCond);
    }
    s->outerSession = NULL;
    pthread_mutex_unlock(&s->emitMtx);
}

static void nvmtl_xpc_relay_output_cb(void *refCon, void *sourceFrameRefCon, int32_t status,
                                      uint32_t infoFlags, CFTypeRef imageBuffer,
                                      nvmtl_cm_time_t pts, nvmtl_cm_time_t dur)
{
    (void)pts;
    (void)dur;
    nvmtl_xpc_relay_state_t *s = (nvmtl_xpc_relay_state_t *)refCon;
    if (!s) return;
    nvmtl_xpc_relay_inflight_dec(s);
    if (g_xpc_relay_sync_fref != NULL && g_xpc_relay_sync_fref == sourceFrameRefCon)
        g_xpc_relay_sync_emitted = true;
    nvmtl_xpc_relay_emit_frame(s, sourceFrameRefCon, status, infoFlags, imageBuffer);
}

static int32_t nvmtl_xpc_relay_base_invalidate(CFTypeRef obj)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_base(obj);
    if (!s) return 0;
    const int selfDepth = nvmtl_xpc_relay_self_cb_depth(s);
    const bool onCb = (selfDepth > 0);

    pthread_mutex_lock(&s->emitMtx);
    atomic_store_explicit(&s->invalidated, true, memory_order_release);
    pthread_mutex_unlock(&s->emitMtx);

    pthread_mutex_lock(&s->lock);
    CFTypeRef inner = s->innerSession;
    s->innerSession = NULL;
    pthread_mutex_unlock(&s->lock);

    nvmtl_xpc_relay_teardown_inner(s, inner, onCb);
    nvmtl_xpc_relay_drain_emits(s, selfDepth);
    return 0;
}

static void nvmtl_xpc_relay_base_finalize(CFTypeRef obj)
{
    if (!obj || !g_xpc_relay_spi.cmGetDerivedStorage) return;
    void **st = (void **)g_xpc_relay_spi.cmGetDerivedStorage(obj);
    if (!st || !*st) return;
    nvmtl_xpc_relay_state_t *s = (nvmtl_xpc_relay_state_t *)(*st);
    *st = NULL;
    const int selfDepth = nvmtl_xpc_relay_self_cb_depth(s);
    const bool onCb = (selfDepth > 0);

    pthread_mutex_lock(&s->emitMtx);
    atomic_store_explicit(&s->invalidated, true, memory_order_release);
    pthread_mutex_unlock(&s->emitMtx);

    pthread_mutex_lock(&s->lock);
    CFTypeRef inner = s->innerSession;
    s->innerSession = NULL;
    CFTypeRef origFmt = s->origFmt;
    s->origFmt = NULL;
    CFTypeRef relayFmt = s->relayFmt;
    s->relayFmt = NULL;
    CFMutableDictionaryRef pending = s->pendingProps;
    s->pendingProps = NULL;
    pthread_mutex_unlock(&s->lock);

    nvmtl_xpc_relay_teardown_inner(s, inner, onCb);
    nvmtl_xpc_relay_drain_emits(s, selfDepth);

    if (origFmt) CFRelease(origFmt);
    if (relayFmt) CFRelease(relayFmt);
    if (pending) CFRelease(pending);

    nvmtl_xpc_relay_state_release(s);
}

static CFStringRef nvmtl_xpc_relay_base_copy_desc(CFTypeRef obj)
{
    return CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("<NVMTLXpcRelay %p>"), obj);
}

static CFArrayRef nvmtl_xpc_relay_copy_pixfmts(uint32_t relayCodec, bool byQuality)
{
    uint32_t fmts[4];
    CFIndex cnt = 0;
    if (relayCodec == NVMTL_XPC_RELAY_FOURCC_VP9) {
        if (byQuality) {
            fmts[0] = 0x78343230u; /* 'x420' (10-bit HDR P010 video-range) */
            fmts[1] = 0x78663230u; /* 'xf20' (10-bit HDR P010 full-range) */
            fmts[2] = 0x34323076u; /* '420v' */
            fmts[3] = 0x34323066u; /* '420f' */
        } else {
            fmts[0] = 0x34323076u; /* '420v' */
            fmts[1] = 0x34323066u; /* '420f' */
            fmts[2] = 0x78343230u; /* 'x420' */
            fmts[3] = 0x78663230u; /* 'xf20' */
        }
        cnt = 4;
    } else {
        fmts[0] = 0x34323076u; /* '420v' */
        fmts[1] = 0x34323066u; /* '420f' */
        cnt = 2;
    }
    CFNumberRef nums[4];
    for (CFIndex i = 0; i < cnt; i++) {
        int32_t v = (int32_t)fmts[i];
        nums[i] = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &v);
    }
    CFArrayRef arr = CFArrayCreate(kCFAllocatorDefault, (const void **)nums, cnt, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; i < cnt; i++) if (nums[i]) CFRelease(nums[i]);
    return arr;
}

static int32_t nvmtl_xpc_relay_base_copy_prop(CFTypeRef obj, CFStringRef key, CFAllocatorRef alloc, void *valOut)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_base(obj);
    if (!s || !key || !valOut) return -12903;
    CFTypeRef *out = (CFTypeRef *)valOut;

    /* Serve static/immutable MediaToolbox properties locally in O(1) without a sync XPC round-trip (r53). */
    if (CFEqual(key, CFSTR("SupportedPixelFormatsOrderedByPerformance"))) {
        CFArrayRef arr = nvmtl_xpc_relay_copy_pixfmts(s->relayCodec, false);
        if (!arr) return -12904;
        *out = arr;
        return 0;
    }
    if (CFEqual(key, CFSTR("SupportedPixelFormatsOrderedByQuality"))) {
        CFArrayRef arr = nvmtl_xpc_relay_copy_pixfmts(s->relayCodec, true);
        if (!arr) return -12904;
        *out = arr;
        return 0;
    }
    if (CFEqual(key, CFSTR("PixelFormatsWithReducedResolutionSupport"))) {
        CFArrayRef arr = CFArrayCreate(alloc ? alloc : kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
        if (!arr) return -12904;
        *out = arr;
        return 0;
    }
    if (CFEqual(key, CFSTR("ContentHasInterframeDependencies"))) {
        *out = CFRetain(kCFBooleanTrue);
        return 0;
    }
    if (CFEqual(key, CFSTR("MaximizePowerEfficiency"))) {
        pthread_mutex_lock(&s->lock);
        bool mpe = s->maximizePowerEff;
        pthread_mutex_unlock(&s->lock);
        *out = CFRetain(mpe ? kCFBooleanTrue : kCFBooleanFalse);
        return 0;
    }
    if (CFEqual(key, CFSTR("RealTime"))) {
        pthread_mutex_lock(&s->lock);
        bool rt = s->realTime;
        pthread_mutex_unlock(&s->lock);
        *out = CFRetain(rt ? kCFBooleanTrue : kCFBooleanFalse);
        return 0;
    }
    if (CFEqual(key, CFSTR("NumberOfFramesBeingDecoded"))) {
        int32_t n = atomic_load_explicit(&s->inFlightFrames, memory_order_acquire);
        if (n < 0) n = 0;
        CFNumberRef num = CFNumberCreate(alloc ? alloc : kCFAllocatorDefault, kCFNumberSInt32Type, &n);
        if (!num) return -12904;
        *out = num;
        return 0;
    }
    if (CFEqual(key, g_xpc_relay_spi.kUsingHW)) {
        /* startSession fails closed if inner does not report UsingHardwareAcceleratedVideoDecoder == YES. */
        *out = CFRetain(kCFBooleanTrue);
        return 0;
    }

    pthread_mutex_lock(&s->lock);
    CFTypeRef inner = s->innerSession ? CFRetain(s->innerSession) : NULL;
    pthread_mutex_unlock(&s->lock);

    if (inner) {
        int32_t st = g_xpc_relay_spi.vtSessCopyProp(inner, key, alloc, valOut);
        CFRelease(inner);
        return st;
    }
    return -12900; /* kVTPropertyNotSupportedErr */
}

static int32_t nvmtl_xpc_relay_base_set_prop(CFTypeRef obj, CFStringRef key, CFTypeRef val)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_base(obj);
    if (!s || !key) return -12903;

    const bool isRealTime = CFEqual(key, CFSTR("RealTime"));
    const bool isMaxPower = CFEqual(key, CFSTR("MaximizePowerEfficiency"));
    const bool isSoftHint = isMaxPower ||
                            CFEqual(key, CFSTR("OutputPoolRequestedMinimumBufferCount")) ||
                            CFEqual(key, CFSTR("AllowBitstreamToChangeFrameDimensions")) ||
                            CFEqual(key, CFSTR("PropagatePerFrameHDRDisplayMetadata"));

    pthread_mutex_lock(&s->lock);
    if (isRealTime) {
        s->realTime = (!val || (CFGetTypeID(val) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)val)));
        s->realTimeExplicit = true;
    } else if (isMaxPower) {
        s->maximizePowerEff = (val && CFGetTypeID(val) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)val));
    }
    CFTypeRef inner = s->innerSession ? CFRetain(s->innerSession) : NULL;
    if (!inner) {
        if (!s->pendingProps) {
            s->pendingProps = CFDictionaryCreateMutable(kCFAllocatorDefault, 8,
                                                        &kCFTypeDictionaryKeyCallBacks,
                                                        &kCFTypeDictionaryValueCallBacks);
        }
        if (s->pendingProps) {
            if (val) CFDictionarySetValue(s->pendingProps, key, val);
            else CFDictionaryRemoveValue(s->pendingProps, key);
        }
        pthread_mutex_unlock(&s->lock);
        return 0;
    }
    pthread_mutex_unlock(&s->lock);

    int32_t st = g_xpc_relay_spi.vtSessSetProp(inner, key, val);
    CFRelease(inner);
    if (st == -12900 && isSoftHint) return 0;
    return st;
}

static int32_t nvmtl_xpc_relay_vt_start_session(CFTypeRef dec, CFTypeRef outerSession, CFTypeRef origFmt)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_dec(dec);
    if (!s || !outerSession || !origFmt || atomic_load_explicit(&s->invalidated, memory_order_acquire))
        return -12903;
    const uint32_t srcSubType = g_xpc_relay_spi.cmFmtGetSubType(origFmt);
    if (!nvmtl_xpc_relay_source_matches_relay(srcSubType, s->relayCodec))
        return -12910;
    const char *decIdC = nvmtl_xpc_relay_decoder_id_for_codec(s->relayCodec);
    if (!decIdC) return -12906;

    CFTypeRef relayFmt = nvmtl_xpc_relay_clone_fmt(origFmt, s->relayCodec);
    if (!relayFmt) return -12910;

    CFTypeRef inner = NULL;
    int32_t st = -12906;
    @autoreleasepool {
        NSDictionary *spec = @{
            (__bridge NSString *)g_xpc_relay_spi.kEnableHW: @YES,
            (__bridge NSString *)g_xpc_relay_spi.kRequireHW: @YES,
            (__bridge NSString *)g_xpc_relay_spi.kDecoderID: [NSString stringWithUTF8String:decIdC],
        };
        NSDictionary *baseAttrs = @{
            (__bridge NSString *)g_xpc_relay_spi.kIOSurfaceProps: @{},
            (__bridge NSString *)g_xpc_relay_spi.kMetalCompat: @YES,
        };
        /* Propagate outer destination pixel buffer attributes (pixel format, IOSurface properties,
         * dimensions/alignment) through to VTDecoderXPCService so outer VideoToolbox avoids redundant
         * VTPixelTransfer conversions or color/range mismatches (r51). */
        NSMutableDictionary *mergedAttrs = nil;
        CFDictionaryRef outerAttrs = g_xpc_relay_spi.vtGetDestAttrs
                                   ? g_xpc_relay_spi.vtGetDestAttrs(outerSession) : NULL;
        if (outerAttrs && CFGetTypeID(outerAttrs) == CFDictionaryGetTypeID() &&
            CFDictionaryGetCount(outerAttrs) > 0) {
            mergedAttrs = [(__bridge NSDictionary *)outerAttrs mutableCopy];
            /* Strip Width/Height so mid-stream ABR resolution switches never pin the inner pool (r61). */
            [mergedAttrs removeObjectForKey:@"Width"];
            [mergedAttrs removeObjectForKey:@"Height"];
            NSString *iosKey = (__bridge NSString *)g_xpc_relay_spi.kIOSurfaceProps;
            NSString *mtlKey = (__bridge NSString *)g_xpc_relay_spi.kMetalCompat;
            if (!mergedAttrs[iosKey]) mergedAttrs[iosKey] = @{};
            mergedAttrs[mtlKey] = @YES;
        }
        NSDictionary *attrs = mergedAttrs ? mergedAttrs : baseAttrs;
        nvmtl_vt_cb_rec_t cbRec = { (void *)nvmtl_xpc_relay_output_cb, (void *)s };
        st = g_xpc_relay_spi.vtDecCreate(kCFAllocatorDefault, relayFmt,
                                         (__bridge CFDictionaryRef)spec,
                                         (__bridge CFDictionaryRef)attrs,
                                         &cbRec, &inner);
        if ((st != 0 || !inner) && mergedAttrs != nil && st != -12906 && st != -12910) {
            if (inner) { g_xpc_relay_spi.vtDecInvalidate(inner); CFRelease(inner); inner = NULL; }
            attrs = baseAttrs;
            st = g_xpc_relay_spi.vtDecCreate(kCFAllocatorDefault, relayFmt,
                                             (__bridge CFDictionaryRef)spec,
                                             (__bridge CFDictionaryRef)attrs,
                                             &cbRec, &inner);
        }
        if ((st != 0 || !inner) && st != -12910 && !getenv("NVMTL_NO_XEVDEC_XPC_PREWARM")) {
            /* VTDecoderXPCService may be cold or idle-restarted without libxevdec loaded yet:
             * run one serialized AV1 warm-up so XeVDec_RegisterAll registers 'xea1'/'xev9', then retry once. */
            if (inner) { g_xpc_relay_spi.vtDecInvalidate(inner); CFRelease(inner); inner = NULL; }
            (void)nvmtl_xevdec_run_av1_prewarm_sync("xpc-relay", true);
            st = g_xpc_relay_spi.vtDecCreate(kCFAllocatorDefault, relayFmt,
                                             (__bridge CFDictionaryRef)spec,
                                             (__bridge CFDictionaryRef)attrs,
                                             &cbRec, &inner);
            if ((st != 0 || !inner) && attrs != baseAttrs && st != -12910) {
                if (inner) { g_xpc_relay_spi.vtDecInvalidate(inner); CFRelease(inner); inner = NULL; }
                st = g_xpc_relay_spi.vtDecCreate(kCFAllocatorDefault, relayFmt,
                                                 (__bridge CFDictionaryRef)spec,
                                                 (__bridge CFDictionaryRef)baseAttrs,
                                                 &cbRec, &inner);
            }
        }
    }
    /* Retain s on behalf of inner's output callback refCon; released after vtDecInvalidate(inner)+CFRelease(inner). */
    nvmtl_xpc_relay_state_retain(s);
    if (st != 0 || !inner) {
        if (inner) { g_xpc_relay_spi.vtDecInvalidate(inner); CFRelease(inner); }
        nvmtl_xpc_relay_state_release(s);
        CFRelease(relayFmt);
        return (st != 0) ? st : -12906;
    }

    /* Fail closed if VTDecoderXPCService somehow fell back to software instead of XeVDec HW. */
    CFTypeRef usingHw = NULL;
    int32_t hwSt = g_xpc_relay_spi.vtSessCopyProp(inner, g_xpc_relay_spi.kUsingHW, kCFAllocatorDefault, &usingHw);
    bool isHw = (hwSt == 0 && usingHw == kCFBooleanTrue);
    if (usingHw) CFRelease(usingHw);
    if (!isHw) {
        nvmtl_xpc_relay_teardown_inner(s, inner, false);
        CFRelease(relayFmt);
        return -12906;
    }

    CFMutableDictionaryRef toReplay = NULL;
    pthread_mutex_lock(&s->emitMtx);
    if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        pthread_mutex_unlock(&s->emitMtx);
        nvmtl_xpc_relay_teardown_inner(s, inner, false);
        CFRelease(relayFmt);
        return -12903;
    }
    s->outerSession = outerSession;
    pthread_mutex_unlock(&s->emitMtx);

    pthread_mutex_lock(&s->lock);
    CFTypeRef oldInner = s->innerSession;
    s->innerSession = inner;
    if (s->origFmt) CFRelease(s->origFmt);
    s->origFmt = CFRetain(origFmt);
    if (s->relayFmt) CFRelease(s->relayFmt);
    s->relayFmt = relayFmt;
    toReplay = s->pendingProps;
    s->pendingProps = NULL;
    bool rtDefault = s->realTime;
    bool rtExplicit = s->realTimeExplicit;
    CFTypeRef innerRef = CFRetain(inner);
    pthread_mutex_unlock(&s->lock);

    if (oldInner) {
        nvmtl_xpc_relay_teardown_inner(s, oldInner, false);
    }
    if (!rtExplicit && g_xpc_relay_spi.vtSessSetProp) {
        (void)g_xpc_relay_spi.vtSessSetProp(innerRef, CFSTR("RealTime"), rtDefault ? kCFBooleanTrue : kCFBooleanFalse);
    }
    if (toReplay) {
        CFDictionaryApplyFunction(toReplay, nvmtl_xpc_relay_replay_prop, (void *)innerRef);
        CFRelease(toReplay);
    }
    CFRelease(innerRef);
    return 0;
}

static int32_t nvmtl_xpc_relay_vt_decode_frame(CFTypeRef dec, void *frameRef, CFTypeRef sbuf,
                                               uint32_t flags, uint32_t *infoFlagsOut)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_dec(dec);
    if (infoFlagsOut) *infoFlagsOut = 0;
    if (!s || !sbuf) return -12903;
    if (atomic_load_explicit(&s->invalidated, memory_order_acquire)) {
        nvmtl_xpc_relay_emit_frame(s, frameRef, -12903, 2u /* kVTDecodeInfo_FrameDropped */, NULL);
        return -12903;
    }

    CFTypeRef bb = g_xpc_relay_spi.cmSbGetDataBuf(sbuf);
    size_t bbLen = bb ? g_xpc_relay_spi.cmBbGetDataLen(bb) : 0;
    CFIndex nSamp = g_xpc_relay_spi.cmSbGetNumSamples(sbuf);
    if (!bb || bbLen == 0 || nSamp <= 0) {
        nvmtl_xpc_relay_emit_frame(s, frameRef, 0, 2u /* kVTDecodeInfo_FrameDropped */, NULL);
        return 0;
    }

    CFTypeRef curFmt = g_xpc_relay_spi.cmSbGetFmt(sbuf);
    pthread_mutex_lock(&s->lock);
    CFTypeRef inner = s->innerSession ? CFRetain(s->innerSession) : NULL;
    CFTypeRef relayFmt = s->relayFmt ? CFRetain(s->relayFmt) : NULL;
    CFTypeRef origFmt = (curFmt != NULL && s->origFmt != NULL && curFmt != s->origFmt) ? CFRetain(s->origFmt) : NULL;
    pthread_mutex_unlock(&s->lock);

    bool needFmtUpdate = false;
    if (origFmt) {
        needFmtUpdate = !g_xpc_relay_spi.cmFmtEqual(curFmt, origFmt);
        CFRelease(origFmt);
    }

    if (!inner || !relayFmt) {
        if (inner) CFRelease(inner);
        if (relayFmt) CFRelease(relayFmt);
        nvmtl_xpc_relay_emit_frame(s, frameRef, -12903, 2u /* kVTDecodeInfo_FrameDropped */, NULL);
        return -12903;
    }

    if (needFmtUpdate) {
        if (nvmtl_xpc_relay_source_matches_relay(g_xpc_relay_spi.cmFmtGetSubType(curFmt), s->relayCodec)) {
            CFTypeRef newRelay = nvmtl_xpc_relay_clone_fmt(curFmt, s->relayCodec);
            if (newRelay) {
                pthread_mutex_lock(&s->lock);
                if (s->origFmt) CFRelease(s->origFmt);
                s->origFmt = CFRetain(curFmt);
                if (s->relayFmt) CFRelease(s->relayFmt);
                s->relayFmt = CFRetain(newRelay);
                pthread_mutex_unlock(&s->lock);
                CFRelease(relayFmt);
                relayFmt = newRelay;
            }
        }
    }

    nvmtl_cm_timing_t timing1 = { {0, 0, 0, 0}, {0, 0, 0, 0}, {0, 0, 0, 0} };
    nvmtl_cm_timing_t *timingArr = NULL;
    CFIndex nTimings = 0;
    size_t size1 = 0;
    size_t *sizeArr = NULL;
    CFIndex nSizes = 0;
    if (nSamp == 1) {
        if (g_xpc_relay_spi.cmSbGetTiming(sbuf, 0, &timing1) == 0) {
            timingArr = &timing1;
            nTimings = 1;
        }
        size1 = g_xpc_relay_spi.cmSbGetSampleSize(sbuf, 0);
        if (size1 == 0) size1 = bbLen;
        sizeArr = &size1;
        nSizes = 1;
    } else {
        if (g_xpc_relay_spi.cmSbGetTimingArr) {
            CFIndex needed = 0;
            if (g_xpc_relay_spi.cmSbGetTimingArr(sbuf, 0, NULL, &needed) == 0 && needed > 0 && needed <= 1024) {
                timingArr = (nvmtl_cm_timing_t *)calloc((size_t)needed, sizeof(nvmtl_cm_timing_t));
                if (timingArr && g_xpc_relay_spi.cmSbGetTimingArr(sbuf, needed, timingArr, &nTimings) != 0) {
                    free(timingArr); timingArr = NULL; nTimings = 0;
                }
            }
        }
        if (g_xpc_relay_spi.cmSbGetSampleSizeArr) {
            CFIndex needed = 0;
            if (g_xpc_relay_spi.cmSbGetSampleSizeArr(sbuf, 0, NULL, &needed) == 0 && needed > 0 && needed <= 1024) {
                sizeArr = (size_t *)calloc((size_t)needed, sizeof(size_t));
                if (sizeArr && g_xpc_relay_spi.cmSbGetSampleSizeArr(sbuf, needed, sizeArr, &nSizes) != 0) {
                    free(sizeArr); sizeArr = NULL; nSizes = 0;
                }
            }
        }
    }

    CFTypeRef relaySb = NULL;
    int32_t sbSt = g_xpc_relay_spi.cmSbCreateReady(kCFAllocatorDefault, bb, relayFmt, nSamp,
                                                   nTimings, timingArr, nSizes, sizeArr, &relaySb);
    if (timingArr && timingArr != &timing1) free(timingArr);
    if (sizeArr && sizeArr != &size1) free(sizeArr);
    CFRelease(relayFmt);

    if (sbSt != 0 || !relaySb) {
        if (relaySb) CFRelease(relaySb);
        CFRelease(inner);
        int32_t retErr = (sbSt != 0) ? sbSt : -12904;
        nvmtl_xpc_relay_emit_frame(s, frameRef, retErr, 2u /* kVTDecodeInfo_FrameDropped */, NULL);
        return retErr;
    }

    /* Propagate BOTH ShouldNotPropagate (0: ResetDecoderBeforeDecoding, DrainAfterDecoding, TrimDuration*)
     * AND ShouldPropagate (1) buffer-level attachments plus per-sample attachments (r55). */
    if (g_xpc_relay_spi.cmCopyAtts && g_xpc_relay_spi.cmSetAtts) {
        CFDictionaryRef nonPropAtts = g_xpc_relay_spi.cmCopyAtts(kCFAllocatorDefault, sbuf, 0u /* kCMAttachmentMode_ShouldNotPropagate */);
        if (nonPropAtts) {
            g_xpc_relay_spi.cmSetAtts(relaySb, nonPropAtts, 0u);
            CFRelease(nonPropAtts);
        }
        CFDictionaryRef bufAtts = g_xpc_relay_spi.cmCopyAtts(kCFAllocatorDefault, sbuf, 1u /* kCMAttachmentMode_ShouldPropagate */);
        if (bufAtts) {
            g_xpc_relay_spi.cmSetAtts(relaySb, bufAtts, 1u);
            CFRelease(bufAtts);
        }
    }
    if (g_xpc_relay_spi.cmSbGetAttsArr) {
        CFArrayRef srcArr = g_xpc_relay_spi.cmSbGetAttsArr(sbuf, false);
        if (srcArr && CFArrayGetCount(srcArr) > 0) {
            CFArrayRef dstArr = g_xpc_relay_spi.cmSbGetAttsArr(relaySb, true);
            if (dstArr) {
                CFIndex cnt = CFArrayGetCount(srcArr);
                CFIndex dstCnt = CFArrayGetCount(dstArr);
                if (dstCnt < cnt) cnt = dstCnt;
                for (CFIndex i = 0; i < cnt; i++) {
                    CFDictionaryRef sd = (CFDictionaryRef)CFArrayGetValueAtIndex(srcArr, i);
                    CFMutableDictionaryRef dd = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(dstArr, i);
                    if (sd && dd && CFDictionaryGetCount(sd) > 0)
                        CFDictionaryApplyFunction(sd, nvmtl_xpc_relay_dict_copy_entry, dd);
                }
            }
        }
    }

    uint32_t innerInfo = 0;
    void *prevSyncFref = g_xpc_relay_sync_fref;
    bool prevSyncEmitted = g_xpc_relay_sync_emitted;
    g_xpc_relay_sync_fref = frameRef;
    g_xpc_relay_sync_emitted = false;
    atomic_fetch_add_explicit(&s->inFlightFrames, 1, memory_order_acq_rel);
    int32_t st = g_xpc_relay_spi.vtDecDecode(inner, relaySb, flags, frameRef, &innerInfo);
    bool wasEmitted = g_xpc_relay_sync_emitted;
    g_xpc_relay_sync_fref = prevSyncFref;
    g_xpc_relay_sync_emitted = prevSyncEmitted;

    if (st == 0 && !wasEmitted && (flags & 1u /* kVTDecodeFrame_EnableAsynchronousDecompression */))
        innerInfo |= 1u /* kVTDecodeInfo_Asynchronous */;
    if (infoFlagsOut) *infoFlagsOut = innerInfo;
    CFRelease(relaySb);
    CFRelease(inner);

    if (st != 0 && !wasEmitted) {
        nvmtl_xpc_relay_inflight_dec(s);
        nvmtl_xpc_relay_emit_frame(s, frameRef, st,
                                   nvmtl_xpc_relay_drop_info_flags((flags & 1u) ? 1u : 0u), NULL);
    }
    return st;
}

static int32_t nvmtl_xpc_relay_vt_copy_supported_props(CFTypeRef dec, CFDictionaryRef *outDict)
{
    (void)dec;
    if (!outDict) return -12903;
    static CFDictionaryRef sProps;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const void *rwK[1] = { g_xpc_relay_spi.kRWStatusKey };
        const void *rwV[1] = { g_xpc_relay_spi.kRWStatusRW };
        const void *roV[1] = { g_xpc_relay_spi.kRWStatusRO };
        CFDictionaryRef rw = CFDictionaryCreate(kCFAllocatorDefault, rwK, rwV, 1,
                                                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionaryRef ro = CFDictionaryCreate(kCFAllocatorDefault, rwK, roV, 1,
                                                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[27] = {
            CFSTR("RealTime"),
            CFSTR("MaximizePowerEfficiency"),
            CFSTR("ContentHasInterframeDependencies"),
            CFSTR("SupportedPixelFormatsOrderedByPerformance"),
            CFSTR("SupportedPixelFormatsOrderedByQuality"),
            CFSTR("PixelFormatsWithReducedResolutionSupport"),
            CFSTR("OutputPoolRequestedMinimumBufferCount"),
            CFSTR("AllowBitstreamToChangeFrameDimensions"),
            CFSTR("PropagatePerFrameHDRDisplayMetadata"),
            CFSTR("NumberOfFramesBeingDecoded"),
            CFSTR("ThreadCount"),
            g_xpc_relay_spi.kUsingHW,
            g_xpc_relay_spi.kEnableHW,
            g_xpc_relay_spi.kRequireHW,
            CFSTR("FieldMode"),
            CFSTR("OnlyTheseFrames"),
            CFSTR("ReducedFrameDelivery"),
            CFSTR("SuggestedQualityOfServiceTiers"),
            CFSTR("Usage"),
            CFSTR("ThrottleForBackground"),
            CFSTR("XeVDecDirectDMACount"),
            CFSTR("XeVDecFallbackCount"),
            CFSTR("XeVDecSoftwareCount"),
            CFSTR("XeVDecLastBackend"),
            CFSTR("XeVDecCacheHits"),
            CFSTR("XeVDecCacheMisses"),
            CFSTR("XeVDecCacheEvictions"),
        };
        const void *vals[27] = {
            rw, rw, ro, ro, ro, ro, rw, rw, rw, ro,
            rw, ro, rw, rw, rw, rw, rw, rw, rw, rw,
            ro, ro, ro, ro, ro, ro, ro
        };
        sProps = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 27,
                                    &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        if (rw) CFRelease(rw);
        if (ro) CFRelease(ro);
    });
    if (!sProps) return -12904;
    *outDict = (CFDictionaryRef)CFRetain(sProps);
    return 0;
}

static bool nvmtl_xpc_relay_fmt_bool_ext(CFDictionaryRef exts, CFStringRef key)
{
    if (!exts || !key) return false;
    CFTypeRef v = CFDictionaryGetValue(exts, key);
    if (!v) return false;
    if (CFGetTypeID(v) == CFBooleanGetTypeID())
        return CFBooleanGetValue((CFBooleanRef)v);
    if (CFGetTypeID(v) == CFNumberGetTypeID()) {
        int iv = 0;
        if (CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &iv)) return iv != 0;
    }
    return false;
}

static int nvmtl_xpc_relay_fmt_layout(CFDictionaryRef exts, uint32_t relayCodec, bool *outChroma420)
{
    int bpc = 8;
    bool c420 = true;
    if (exts) {
        CFTypeRef bv = CFDictionaryGetValue(exts, CFSTR("BitsPerComponent"));
        if (bv && CFGetTypeID(bv) == CFNumberGetTypeID()) {
            int iv = 0;
            if (CFNumberGetValue((CFNumberRef)bv, kCFNumberIntType, &iv) && iv > bpc) bpc = iv;
        }
        CFTypeRef atoms = CFDictionaryGetValue(exts, CFSTR("SampleDescriptionExtensionAtoms"));
        if (atoms && CFGetTypeID(atoms) == CFDictionaryGetTypeID()) {
            if (relayCodec == NVMTL_XPC_RELAY_FOURCC_H264) {
                CFTypeRef avcc = CFDictionaryGetValue((CFDictionaryRef)atoms, CFSTR("avcC"));
                if (avcc && CFGetTypeID(avcc) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)avcc) >= 4) {
                    const uint8_t *b = CFDataGetBytePtr((CFDataRef)avcc);
                    if (b[0] == 1u) {
                        if (b[1] == 110u && bpc < 10) bpc = 10;
                        else if (b[1] == 122u || b[1] == 144u || b[1] == 244u) c420 = false;
                    }
                }
            } else if (relayCodec == NVMTL_XPC_RELAY_FOURCC_VP9) {
                CFTypeRef vpcc = CFDictionaryGetValue((CFDictionaryRef)atoms, CFSTR("vpcC"));
                if (vpcc && CFGetTypeID(vpcc) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)vpcc) >= 7) {
                    const uint8_t *b = CFDataGetBytePtr((CFDataRef)vpcc);
                    uint8_t profile = b[4];
                    uint8_t bd = (uint8_t)((b[6] >> 4) & 0x0Fu);
                    if (bd >= 8u && (int)bd > bpc) bpc = (int)bd;
                    if (profile == 1u || profile == 3u) c420 = false;
                }
            }
        }
    }
    if (outChroma420) *outChroma420 = c420;
    return bpc;
}

static Boolean nvmtl_xpc_relay_vt_can_accept_fmt(CFTypeRef dec, CFTypeRef newFmt)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_dec(dec);
    if (!s || !newFmt || atomic_load_explicit(&s->invalidated, memory_order_acquire))
        return false;
    if (!nvmtl_xpc_relay_source_matches_relay(g_xpc_relay_spi.cmFmtGetSubType(newFmt), s->relayCodec))
        return false;
    pthread_mutex_lock(&s->lock);
    CFTypeRef inner = s->innerSession ? CFRetain(s->innerSession) : NULL;
    CFTypeRef origFmt = s->origFmt ? CFRetain(s->origFmt) : NULL;
    pthread_mutex_unlock(&s->lock);
    if (!inner) {
        if (origFmt) CFRelease(origFmt);
        return false;
    }

    nvmtl_cm_dims_t newDim = g_xpc_relay_spi.cmVideoFmtGetDims(newFmt);
    nvmtl_cm_dims_t origDim = origFmt ? g_xpc_relay_spi.cmVideoFmtGetDims(origFmt) : (nvmtl_cm_dims_t){0, 0};
    Boolean ok = false;
    if (origFmt && newDim.width == origDim.width && newDim.height == origDim.height) {
        CFTypeRef probeFmt = nvmtl_xpc_relay_clone_fmt(newFmt, s->relayCodec);
        ok = probeFmt ? g_xpc_relay_spi.vtDecCanAcceptFmt(inner, probeFmt) : false;
        if (probeFmt) CFRelease(probeFmt);
    } else {
        /* Mid-stream ABR resolution change (e.g. YouTube 720p -> 1080p): Apple's public
         * VTDecompressionSessionCanAcceptFormatDescription(inner) enforces oldDim==newDim, while
         * VTDecompressionSessionDecodeFrame(inner) calls xevdec_vt_can_accept_fmt directly. */
        const int32_t maxDim = (s->relayCodec == NVMTL_XPC_RELAY_FOURCC_H264) ? 4096 : 8192;
        if (newDim.width >= 16 && newDim.height >= 16 && newDim.width <= maxDim && newDim.height <= maxDim) {
            CFDictionaryRef newExts = g_xpc_relay_spi.cmFmtGetExts(newFmt);
            CFDictionaryRef origExts = origFmt ? g_xpc_relay_spi.cmFmtGetExts(origFmt) : NULL;
            bool newC420 = true, origC420 = true;
            int newBpc = nvmtl_xpc_relay_fmt_layout(newExts, s->relayCodec, &newC420);
            int origBpc = nvmtl_xpc_relay_fmt_layout(origExts, s->relayCodec, &origC420);
            bool newFR = nvmtl_xpc_relay_fmt_bool_ext(newExts, CFSTR("FullRangeVideo"));
            bool origFR = nvmtl_xpc_relay_fmt_bool_ext(origExts, CFSTR("FullRangeVideo"));
            CFTypeRef newTF = newExts ? CFDictionaryGetValue(newExts, CFSTR("CVImageBufferTransferFunction")) : NULL;
            CFTypeRef origTF = origExts ? CFDictionaryGetValue(origExts, CFSTR("CVImageBufferTransferFunction")) : NULL;
            CFTypeRef newCP = newExts ? CFDictionaryGetValue(newExts, CFSTR("CVImageBufferColorPrimaries")) : NULL;
            CFTypeRef origCP = origExts ? CFDictionaryGetValue(origExts, CFSTR("CVImageBufferColorPrimaries")) : NULL;
            bool tfEq = (newTF == origTF) || (newTF && origTF && CFEqual(newTF, origTF));
            bool cpEq = (newCP == origCP) || (newCP && origCP && CFEqual(newCP, origCP));
            bool codecOk = (s->relayCodec == NVMTL_XPC_RELAY_FOURCC_H264)
                         ? (newBpc <= 8 && newC420)
                         : (newBpc <= 10 && !(newBpc > 8 && !newC420));
            ok = codecOk && (newC420 == origC420) && ((newBpc > 8) == (origBpc > 8)) && (newFR == origFR) && tfEq && cpEq;
        }
    }
    if (origFmt) CFRelease(origFmt);
    CFRelease(inner);
    return ok;
}

static int32_t nvmtl_xpc_relay_vt_finish_delayed(CFTypeRef dec)
{
    nvmtl_xpc_relay_state_t *s = nvmtl_xpc_relay_state_from_dec(dec);
    if (!s || atomic_load_explicit(&s->invalidated, memory_order_acquire)) return 0;
    if (nvmtl_xpc_relay_self_cb_depth(s) > 0) return 0;
    pthread_mutex_lock(&s->lock);
    CFTypeRef inner = s->innerSession ? CFRetain(s->innerSession) : NULL;
    pthread_mutex_unlock(&s->lock);
    if (!inner) return 0;
    int32_t st = g_xpc_relay_spi.vtDecFinishDelayed(inner);
    (void)g_xpc_relay_spi.vtDecWaitAsync(inner);
    CFRelease(inner);
    return st;
}

static const nvmtl_cm_base_class_t kNVMTLXpcRelayBaseClass = {
    .version = 1,
    .derivedStorageSize = sizeof(void *),
    .init = NULL,
    .finalize = nvmtl_xpc_relay_base_finalize,
    .invalidate = nvmtl_xpc_relay_base_invalidate,
    .copyFormattingDesc = nvmtl_xpc_relay_base_copy_desc,
    .copyProperty = nvmtl_xpc_relay_base_copy_prop,
    .setProperty = nvmtl_xpc_relay_base_set_prop,
    .clearProperty = NULL,
    .reserved = { NULL, NULL, NULL },
};

static const nvmtl_vt_dec_class_t kNVMTLXpcRelayVTClass = {
    .version = 3,
    .startSession = nvmtl_xpc_relay_vt_start_session,
    .decodeFrame = nvmtl_xpc_relay_vt_decode_frame,
    .copySupportedPropertyDictionary = nvmtl_xpc_relay_vt_copy_supported_props,
    .reserved0 = NULL,
    .reserved1 = NULL,
    .canAcceptFormatDescription = nvmtl_xpc_relay_vt_can_accept_fmt,
    .finishDelayedFrames = nvmtl_xpc_relay_vt_finish_delayed,
    .tileStart = NULL,
    .tileDecode = NULL,
    .tileFinish = NULL,
};

static const nvmtl_cm_derived_vtable_t kNVMTLXpcRelayVTable = {
    .flags = 0,
    .baseClass = &kNVMTLXpcRelayBaseClass,
    .derivedClass = &kNVMTLXpcRelayVTClass,
};

static int32_t nvmtl_xpc_relay_create_instance(uint32_t relayCodec, CFAllocatorRef alloc, CFTypeRef *out)
{
    if (!out) return -12903;
    *out = NULL;
    if (!nvmtl_xpc_relay_spi_ensure()) return -12906;
    if (!nvmtl_xpc_relay_should_enable(getprogname(), g_xpc_relay_spi.vtRunningInProcess() != 0,
                                       getenv("NVMTL_NO_XEVDEC_XPC_RELAY")))
        return -12906;

    CFTypeRef obj = NULL;
    int32_t err = g_xpc_relay_spi.cmDerivedCreate(alloc, &kNVMTLXpcRelayVTable,
                                                  g_xpc_relay_spi.vtGetClassID(), &obj);
    if (err != 0 || !obj) {
        if (obj) CFRelease(obj);
        return err ? err : -12904;
    }
    nvmtl_xpc_relay_state_t *s = (nvmtl_xpc_relay_state_t *)calloc(1, sizeof(*s));
    if (!s) {
        CFRelease(obj);
        return -12904;
    }
    pthread_mutex_init(&s->lock, NULL);
    pthread_mutex_init(&s->emitMtx, NULL);
    pthread_cond_init(&s->emitCond, NULL);
    atomic_init(&s->refCount, 1);
    s->relayCodec = relayCodec;
    s->realTime = true;
    void **st = (void **)g_xpc_relay_spi.cmGetDerivedStorage(obj);
    *st = s;
    *out = obj;
    return 0;
}

static int32_t nvmtl_xevdec_xpc_relay_h264_factory(void *unused, CFAllocatorRef alloc, CFTypeRef *out)
{
    (void)unused;
    return nvmtl_xpc_relay_create_instance(NVMTL_XPC_RELAY_FOURCC_H264, alloc, out);
}

static int32_t nvmtl_xevdec_xpc_relay_vp9_factory(void *unused, CFAllocatorRef alloc, CFTypeRef *out)
{
    (void)unused;
    return nvmtl_xpc_relay_create_instance(NVMTL_XPC_RELAY_FOURCC_VP9, alloc, out);
}
static bool nvmtl_addr_in_range(uintptr_t addr, size_t len, uintptr_t lo, uintptr_t hi)
{
    return addr >= lo && hi >= lo && addr <= hi && len <= (size_t)(hi - addr);
}
static bool nvmtl_addr_has_prot(uintptr_t addr, size_t len, vm_prot_t req_prot)
{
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
static bool nvmtl_addr_is_readable(uintptr_t addr, size_t len)
{
    return nvmtl_addr_has_prot(addr, len, VM_PROT_READ);
}
static bool nvmtl_addr_is_writable(uintptr_t addr, size_t len)
{
    return nvmtl_addr_has_prot(addr, len, VM_PROT_READ | VM_PROT_WRITE);
}
// shortcut: segment-validated x86_64 prologue scan on VTRegisterVideoDecoderWithInfo matching xevdec.m;
// fails closed to NULL (falls back to Apple supplemental registration) if VideoToolbox layout changes.
static CFTypeRef nvmtl_vt_find_decoder_registry(void)
{
    void *vtRegFn = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo");
    void *figRunOnce = dlsym(RTLD_DEFAULT, "FigThreadRunOnce");
    CFTypeID (*getRegTypeID)(void) = (CFTypeID (*)(void))dlsym(RTLD_DEFAULT, "FigRegistryGetTypeID");
    Dl_info di;
    if (!vtRegFn || !figRunOnce || !getRegTypeID || !dladdr(vtRegFn, &di) ||
        !di.dli_fbase || !di.dli_fname || strstr(di.dli_fname, "/VideoToolbox.framework/") == NULL)
        return NULL;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)di.dli_fbase;
    if (!nvmtl_addr_is_readable((uintptr_t)mh, sizeof(*mh)) ||
        mh->magic != MH_MAGIC_64 || mh->cputype != CPU_TYPE_X86_64 ||
        !nvmtl_addr_is_readable((uintptr_t)(mh + 1), mh->sizeofcmds))
        return NULL;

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
    if (!nvmtl_addr_in_range((uintptr_t)code, 80u, textLo, textHi) ||
        !nvmtl_addr_is_readable((uintptr_t)code, 80u)) return NULL;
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
                if (nvmtl_addr_in_range(onceAddr, sizeof(pthread_once_t), dataLo[k], dataHi[k])) onceOk = true;
            onceOk = onceOk && nvmtl_addr_is_writable(onceAddr, sizeof(pthread_once_t));
            bool initOk = nvmtl_addr_in_range(initFn, 48u, textLo, textHi) &&
                          nvmtl_addr_is_readable(initFn, 48u);
            bool callOk = (callTgt == (uintptr_t)figRunOnce);
            if (!callOk && nvmtl_addr_in_range(callTgt, 6u, textLo, textHi) &&
                nvmtl_addr_is_readable(callTgt, 6u)) {
                const uint8_t *sb = (const uint8_t *)callTgt;
                if (sb[0] == 0xffu && sb[1] == 0x25u) {
                    int32_t gd = 0; memcpy(&gd, sb + 2, 4);
                    uintptr_t gotSlot = (uintptr_t)(sb + 6 + (ptrdiff_t)gd);
                    if ((gotSlot & (sizeof(void *) - 1u)) == 0 && nvmtl_addr_is_readable(gotSlot, sizeof(void *))) {
                        void *tgt = NULL; memcpy(&tgt, (const void *)gotSlot, sizeof(tgt));
                        if (tgt == figRunOnce) callOk = true;
                    }
                }
            }
            if (!onceOk || !initOk || !callOk) return NULL;

            const uint8_t *initCode = (const uint8_t *)initFn;
            for (size_t j = 0; j + 7u <= 48u; j++) {
                const uint8_t *q = initCode + j;
                if (q[0] == 0x48u && q[1] == 0x8du && q[2] == 0x15u) {
                    int32_t dr = 0; memcpy(&dr, q + 3, 4);
                    uintptr_t regSlot = (uintptr_t)(q + 7 + (ptrdiff_t)dr);
                    bool regSlotOk = false;
                    for (int k = 0; k < nData; k++)
                        if ((regSlot & (sizeof(void *) - 1u)) == 0 &&
                            nvmtl_addr_in_range(regSlot, sizeof(void *), dataLo[k], dataHi[k]))
                            regSlotOk = true;
                    if (!regSlotOk || !nvmtl_addr_is_readable(regSlot, sizeof(void *))) return NULL;
                    CFTypeRef reg = NULL;
                    memcpy(&reg, (const void *)regSlot, sizeof(reg));
                    if (!reg) {
                        /* Initialize gVTDecoderRegistry via VideoToolbox's own validated FigThreadRunOnce
                         * (avoids VTIsHardwareDecodeSupported -> CFPreferences deadlock inside GPUProcess.sb). */
                        ((void (*)(void *, void *))figRunOnce)((void *)onceAddr, (void *)initFn);
                        memcpy(&reg, (const void *)regSlot, sizeof(reg));
                    }
                    if (reg != NULL && ((uintptr_t)reg & (sizeof(void *) - 1u)) == 0 &&
                        malloc_size((const void *)reg) >= 32u &&
                        nvmtl_addr_is_readable((uintptr_t)reg, 32u) &&
                        CFGetTypeID(reg) == getRegTypeID())
                        return reg;
                    return NULL;
                }
            }
            return NULL;
        }
    }
    return NULL;
}
static bool nvmtl_xevdec_should_prewarm_xpc(const char *me)
{
    if (!me) return false;
    if (strcmp(me, "com.apple.WebKit.GPU") == 0) {
        char cacheDir[PATH_MAX];
        size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, cacheDir, sizeof(cacheDir));
        if (n > 0 && n < sizeof(cacheDir) && strstr(cacheDir, "nsattributedstringagent") != NULL)
            return false;
        return true;
    }
    return strcmp(me, "QuickTime Player") == 0 ||
           strcmp(me, "TV") == 0 ||
           strcmp(me, "Photos") == 0 ||
           strcmp(me, "FaceTime") == 0;
}
static int nvmtl_xevdec_register_delegated_xpc_entries(void)
{
    typedef Boolean (*VTInProcFn)(void);
    typedef int32_t (*FigRegAddItemFn)(CFTypeRef, CFDictionaryRef, void *);
    VTInProcFn inProcFn = (VTInProcFn)dlsym(RTLD_DEFAULT, "VTAreVideoDecodersRunningInProcess");
    if (!inProcFn || inProcFn()) return 0; /* Only install XPC routing entries when VideoToolbox delegates out-of-process */
    FigRegAddItemFn addItem = (FigRegAddItemFn)dlsym(RTLD_DEFAULT, "FigRegistryAddItem");
    CFTypeRef reg = nvmtl_vt_find_decoder_registry();
    if (!addItem || !reg) return 0;
    CFStringRef *hwKeyPtr = (CFStringRef *)dlsym(RTLD_DEFAULT, "kVTVideoDecoder_IsHardwareAccelerated");
    CFStringRef hwKey = (hwKeyPtr && *hwKeyPtr) ? *hwKeyPtr : CFSTR("VTIsHardwareAccelerated");
    NSDictionary *lvl = @{ @"VTMaxDecodeLevel": @186, @"VTMaxPlaybackLevel": @186 };
    NSDictionary *hevcCaps = @{
        @"VTSupportedProfileArray": @[@1, @2, @3],
        @"VTMaxDecodeLevel": @186,
        @"VTMaxPlaybackLevel": @186,
        @"VTPerProfileDetails": @{ @"1": lvl, @"2": lvl, @"3": lvl },
    };
    NSArray<NSDictionary *> *items = @[
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.avc",  @"ct": @[@"avc1", @"avc3"], @"profs": @[@1, @2, @3], @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_h264_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.h264.gva", @"ct": @[@"avc1", @"avc3"], @"profs": @[@1, @2, @3], @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_h264_factory] },
        /* Dedicated non-colliding H.264 & HEVC public HW entries (VTRating 2050) + hevc.gva parity (r56). */
        @{ @"id": @NVMTL_XPC_RELAY_H264_PUBLIC_ID,                 @"ct": @[@"avc1", @"avc3"], @"profs": @[@1, @2, @3], @"rating": @2050, @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_h264_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.hevc", @"ct": @[@"hvc1", @"hev1"], @"hevc": @YES,           @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_fallback_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.hevc.gva", @"ct": @[@"hvc1", @"hev1"], @"hevc": @YES,           @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_fallback_factory] },
        @{ @"id": @NVMTL_XPC_RELAY_HEVC_PUBLIC_ID,                 @"ct": @[@"hvc1", @"hev1"], @"hevc": @YES, @"rating": @2050, @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_fallback_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.vpx.gva",  @"ct": @[@"vp09", @"qvp9"],                          @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_vp9_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.qvpx.gva", @"ct": @"qvp9",                                      @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_vp9_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.vp9",  @"ct": @[@"vp09", @"qvp9"],                          @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_vp9_factory] },
        /* Dedicated non-colliding VP9 relay entry (VTRating 2050 > 2000 > stock GVA/AVD 0..400) so
         * generic vp09/qvp9 selection in WebKit.GPU always picks NVMTLXpcRelay even with IOGVAXDecode=Yes (r52). */
        @{ @"id": @NVMTL_XPC_RELAY_VP9_PUBLIC_ID,                  @"ct": @[@"vp09", @"qvp9"], @"rating": @2050,        @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_relay_vp9_factory] },
        @{ @"id": @"com.apple.videotoolbox.videodecoder.avd.av1",  @"ct": @[@"av01", @"qav1"],                          @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_fallback_factory] },
        @{ @"id": @NVMTL_XPC_RELAY_ID_H264,                        @"ct": @"xea1",             @"profs": @[@1, @2, @3], @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_fallback_factory] },
        @{ @"id": @NVMTL_XPC_RELAY_ID_VP9,                         @"ct": @"xev9",                                      @"fn": [NSValue valueWithPointer:(const void *)nvmtl_xevdec_xpc_fallback_factory] },
    ];
    int okCount = 0;
    for (NSDictionary *ov in items) {
        NSNumber *ratingNum = ov[@"rating"] ?: @2000;
        NSMutableDictionary *mi = [NSMutableDictionary dictionaryWithDictionary:@{
            @"VTCodecType": ov[@"ct"],
            @"VTRating": ratingNum,
            @"VTIsHardwareAccelerated": @YES,
            @"VTAllowSandboxedDecode": @YES,
        }];
        mi[(__bridge NSString *)hwKey] = @YES;
        if (ov[@"profs"]) mi[@"VTSupportedProfileArray"] = ov[@"profs"];
        if ([ov[@"hevc"] boolValue]) mi[@"VTDecoderCapabilities"] = hevcCaps;
        NSDictionary *entry = @{
            @"CMClassID": @"com.apple.videotoolbox.videodecoder",
            @"CMClassImplementationID": ov[@"id"],
            @"CMClassImplementationName": @"Intel XeVDec Vulkan Video (XPC)",
            @"CMClassImplementationVersion": @2,
            @"VTFactoryFunctionHasSpecificationArgument": @NO,
            @"CMMatchingInfo": mi,
        };
        if (addItem(reg, (__bridge CFDictionaryRef)entry, [ov[@"fn"] pointerValue]) == 0)
            okCount++;
    }
    return okCount;
}
static pthread_mutex_t g_xevdec_prewarm_mtx = PTHREAD_MUTEX_INITIALIZER;
static uint64_t g_xevdec_last_warm_ok_ns;
static int32_t nvmtl_xevdec_run_av1_prewarm_sync(const char *who, bool force)
{
    typedef int32_t (*CMVideoFmtCreateFn)(CFAllocatorRef, uint32_t, int32_t, int32_t, CFDictionaryRef, CFTypeRef *);
    typedef int32_t (*VTDecCreateFn)(CFAllocatorRef, CFTypeRef, CFDictionaryRef, CFDictionaryRef, const nvmtl_vt_cb_rec_t *, CFTypeRef *);
    typedef void (*VTDecInvalidateFn)(CFTypeRef);
    CMVideoFmtCreateFn fmtCreate = (CMVideoFmtCreateFn)dlsym(RTLD_DEFAULT, "CMVideoFormatDescriptionCreate");
    VTDecCreateFn decCreate = (VTDecCreateFn)dlsym(RTLD_DEFAULT, "VTDecompressionSessionCreate");
    VTDecInvalidateFn decInval = (VTDecInvalidateFn)dlsym(RTLD_DEFAULT, "VTDecompressionSessionInvalidate");
    if (!fmtCreate || !decCreate || !decInval) return -12906;
    CFStringRef atomsKey = nvmtl_dlsym_cfstr("kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms",
                                             CFSTR("SampleDescriptionExtensionAtoms"));
    CFStringRef enHwKey  = nvmtl_dlsym_cfstr("kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder",
                                             CFSTR("EnableHardwareAcceleratedVideoDecoder"));

    const uint64_t enterNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    pthread_mutex_lock(&g_xevdec_prewarm_mtx);
    if (!force && g_xevdec_last_warm_ok_ns != 0) {
        pthread_mutex_unlock(&g_xevdec_prewarm_mtx);
        return 0;
    }
    if (force && g_xevdec_last_warm_ok_ns >= enterNs) {
        /* Another thread completed a fresh warm-up while we waited on the mutex; skip redundant IPC. */
        pthread_mutex_unlock(&g_xevdec_prewarm_mtx);
        return 0;
    }
    int32_t sst = -12906;
    @autoreleasepool {
        /* Minimal 320x240 AV1 session warms VTDecoderXPCService so NVMTLDriver + XeVDec_RegisterAll(2000)
         * + Vulkan Video init complete BEFORE the first H.264/VP9/HEVC video frame arrives. */
        static const uint8_t av1c[4] = { 0x81, 0x08, 0x0c, 0x00 };
        NSDictionary *ext = @{ (__bridge NSString *)atomsKey: @{ @"av1C": [NSData dataWithBytes:av1c length:sizeof(av1c)] } };
        CFTypeRef av1Fmt = NULL;
        int32_t fst = fmtCreate(kCFAllocatorDefault, 'av01', 320, 240, (__bridge CFDictionaryRef)ext, &av1Fmt);
        if (fst == 0 && av1Fmt) {
            CFTypeRef sess = NULL;
            nvmtl_vt_cb_rec_t cb = { NULL, NULL };
            NSDictionary *spec = @{ (__bridge NSString *)enHwKey: @YES };
            sst = decCreate(kCFAllocatorDefault, av1Fmt, (__bridge CFDictionaryRef)spec, NULL, &cb, &sess);
            if (sst == 0 && sess) {
                decInval(sess);
                CFRelease(sess);
                g_xevdec_last_warm_ok_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            }
            CFRelease(av1Fmt);
            nvlog("xevdec: VTDecoderXPCService AV1 prewarm (%s, force=%d) -> %d",
                  who ? who : "?", force ? 1 : 0, (int)sst);
        }
    }
    pthread_mutex_unlock(&g_xevdec_prewarm_mtx);
    return sst;
}
static void nvmtl_xevdec_prewarm_xpc_async(const char *me)
{
    if (getenv("NVMTL_NO_XEVDEC_XPC_PREWARM")) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        char *procName = me ? strdup(me) : NULL;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            (void)nvmtl_xevdec_run_av1_prewarm_sync(procName ? procName : "?", false);
            free(procName);
        });
    });
}
static void nvmtl_xevdec_register_delegated_caps(const char *me)
{
    typedef void (*SuppFn)(uint32_t);
    SuppFn supp = (SuppFn)dlsym(RTLD_DEFAULT, "VTRegisterSupplementalVideoDecoderIfAvailable");
    if (!supp) return; /* ZERO dynamic library loading (forbidden in GPUProcess.sb) */
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        supp('vp09');
        supp('hvc1');
        supp('av01');
        int nXpc = nvmtl_xevdec_register_delegated_xpc_entries();
        bool prewarm = nXpc > 0 && nvmtl_xevdec_should_prewarm_xpc(me);
        if (prewarm) nvmtl_xevdec_prewarm_xpc_async(me);
        nvlog("xevdec: registered supplemental VideoToolbox decoders (vp09/hvc1/av01) + %d/10 delegated XPC routes (prewarm=%d) in %s (decodes via VTDecoderXPCService)",
              nXpc, prewarm ? 1 : 0, me);
    });
}
/* libxevdec registers our encoder too. Programs that leave decoding to the service do not load it and need the encoder alone. */
static void nvmtl_xevenc_register(void)
{
    if (getenv("NVMTL_NO_XEVDEC") || getenv("XEGFX_NO_XEVENC") || !nvmtl_accel_armed() ||
        !dlsym(RTLD_DEFAULT, "VTRegisterVideoEncoderWithInfo")) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *path = "/Library/Video/Plug-Ins/XeVEnc.bundle/Contents/MacOS/XeVEnc";
        /* Some sandboxes (WebKit's GPU process) refuse foreign code: ask first, without a report in the log. */
        if (sandbox_check(getpid(), "file-map-executable", 1 | 0x40000000, path) != 0) return;
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
        int32_t (*reg)(int) = h ? (int32_t (*)(int))dlsym(h, "XeVEnc_RegisterAll") : NULL;
        int32_t st = reg ? reg(2000) : -1;
        nvlog("xevenc: hardware encoders in %s -> %d", getprogname(), (int)st);
    });
}
static void nvmtl_xevdec_register(unsigned policy, bool decoder_service)
{
    const char *me = getprogname();
    if ((policy & NVMTL_VIDEO_ENCODE) && !(policy & NVMTL_VIDEO_DECODE)) nvmtl_xevenc_register();
    if (!(policy & (NVMTL_VIDEO_DECODE | NVMTL_VIDEO_DELEGATE))) return;
    if (getenv("NVMTL_NO_XEVDEC")) { nvlog("xevdec: NVMTL_NO_XEVDEC set - not registering in %s", me); return; }
    if (!nvmtl_accel_armed()) return;
    if (policy & NVMTL_VIDEO_DELEGATE) {
        nvmtl_xevdec_register_delegated_caps(me);
        return;
    }
    if (!decoder_service && !dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo")) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *vt_h = NULL;
        if (decoder_service && !dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo")) {
            vt_h = dlopen("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox", RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST);
        }
        if (!dlsym(vt_h ? vt_h : RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo")) return;
        const char *path = "/Library/GPUBundles/nvmtl/libxevdec.dylib";
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
        if (!h) { nvlog("xevdec: dlopen %s FAILED in %s: %s", path, me, dlerror()); return; }
        typedef int32_t (*RegAllFn)(int);
        RegAllFn fn = (RegAllFn)dlsym(h, "XeVDec_RegisterAll");
        if (!fn) { nvlog("xevdec: %s missing XeVDec_RegisterAll", path); return; }
        int32_t st = fn(2000);
        atomic_store_explicit(&g_xevdec_dylib, h, memory_order_release);
        nvlog("xevdec: Intel GT1 hardware decoders (H.264/HEVC/VP9/AV1/MPEG-2/JPEG) %s in %s (-> %d)",
              st ? "PARTIAL/FAILED" : "REGISTERED", me, (int)st);
    });
}
static void nvmtl_nvenc_hevc_register(void)
{
    typedef int32_t (*RegFn)(uint32_t, CFDictionaryRef, void *);
    RegFn reg = (RegFn)dlsym(RTLD_DEFAULT, "VTRegisterVideoEncoderWithInfo");
    if (!reg) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *me = getprogname();
        if (getenv("NVMTL_NO_NVENC_HEVC")) { nvlog("nvenc: NVMTL_NO_NVENC_HEVC set - not registering HEVC in %s", me); return; }
        const char *lib = nvmtl_nvenc_hevc_library_for_this_gpu();
        if (!lib) { nvlog("nvenc: no HEVC encoder library for %s - HEVC encode stays on Apple's encoder", nvmtl_vk_device_name()); return; }
        Dl_info di;
        if (!dladdr((const void *)nvmtl_nvenc_hevc_register, &di) || !di.dli_fname) { nvlog("nvenc: dladdr failed - not registering HEVC"); return; }
        char dir[1024], path[1200];
        strlcpy(dir, di.dli_fname, sizeof dir);
        snprintf(path, sizeof path, "%s/%s", dirname(dir), lib);
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!h) { nvlog("nvenc: dlopen %s FAILED: %s", path, dlerror()); return; }
        void *fac = dlsym(h, "NVEncHEVC_CreateInstance");
        if (!fac) { nvlog("nvenc: %s has no NVEncHEVC_CreateInstance", path); return; }
        NSDictionary *info = @{ @"CMClassImplementationID": @"com.nvmtl.videoencoder.hevc.nvenc",
                                @"CMClassImplementationName": @"NVIDIA NVENC HEVC",
                                @"VTRating": @1000, @"VTIsHardwareAccelerated": @YES };
        int32_t st = reg('hvc1', (__bridge CFDictionaryRef)info, fac);
        nvlog("nvenc: HEVC encoder %s in %s (VTRegisterVideoEncoderWithInfo -> %d, rating 1000, %s)",
              st ? "NOT registered" : "REGISTERED", me, (int)st, path);
    });
}
static void nvmtl_nv_video_register(unsigned policy, bool early)
{
    if (policy & NVMTL_VIDEO_DECODE) {
        nvmtl_nvdec_register();
        nvmtl_nvdec_hevc_register();
    }
    if (policy & NVMTL_VIDEO_ENCODE) {
        nvmtl_nvenc_register();
        nvmtl_nvenc_hevc_register();
        if (!early) nvmtl_nvencvt_register();
    }
}

static void nvmtl_video_register_without_metal(void)
{
    const bool decoder_service = nvmtl_is_decode_service(getprogname());
    const bool vt_decode = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo") != NULL;
    const bool vt_encode = dlsym(RTLD_DEFAULT, "VTRegisterVideoEncoderWithInfo") != NULL;
    if (!decoder_service && !vt_decode && !vt_encode) return;

    unsigned policy = nvmtl_process_video_policy(true);
    if (!policy) return;
    const unsigned without_gpu = nvmtl_process_video_policy(false);
    const bool early_decode = !getenv("NVMTL_NO_NVDEC") && (decoder_service || vt_decode);
    const bool intel_open = nvmtl_vk_device_opened(0x8086);
    if (!getenv("NVMTL_NO_NVDEC") && (intel_open || nvmtl_detect_intel_gpu())) {
        if (policy != without_gpu && !nvmtl_video_can_open_gpu(true)) policy = without_gpu;
        nvmtl_xevdec_register(policy, decoder_service);
        if (decoder_service || intel_open) nvmtl_xevdec_prewarm();
        return;   /* an NVIDIA card beside it registers its codecs when Metal opens it */
    }
    if (!early_decode) policy &= ~NVMTL_VIDEO_DECODE;
    if (!vt_encode) policy &= ~NVMTL_VIDEO_ENCODE;
    policy &= NVMTL_VIDEO_DECODE | NVMTL_VIDEO_ENCODE;
    if (!policy) return;

    // NVDEC/NVENC open the GPU themselves. Old NVRM publishes no video layout, so use the existing PCI fallback.
    uint32_t dev = nvmtl_video_pci_device(0x10de);
    if (!dev && !nvmtl_vk_device_opened(0x10de)) return;
    if ((policy & ~without_gpu) && !nvmtl_video_can_open_gpu(false)) policy &= without_gpu;
    if (!policy) return;
    if (dev) {
        char layout[32];
        bool blackwell = nvmtl_gpu_profile_string(CFSTR("video-layout"), layout, sizeof layout)
                        ? !strcmp(layout, "blackwell") : (dev >= 0x2b00 && dev < 0x3000);
        atomic_store_explicit(&g_video_blackwell, blackwell, memory_order_release);
    }
    if (decoder_service) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            nvmtl_nv_video_register(policy, true);
        });
    } else {
        nvmtl_nv_video_register(policy, true);
    }
}

static void nvmtl_video_image_added(const struct mach_header *header, intptr_t slide)
{
    (void)slide;
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname ||
        !strstr(info.dli_fname, "/VideoToolbox.framework/")) return;
    // The add-image callback precedes library initialization. Registration can itself load a library.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        nvmtl_video_register_without_metal();
    });
}

static void nvmtl_conf_knobs(void);
__attribute__((constructor)) static void nvmtl_video_at_load(void)
{
    nvmtl_conf_knobs();
    const char *disable = getenv("NVMTL_DISABLE");
    if ((disable && disable[0] == '1') || !nvmtl_process_video_policy(true)) return;
    if (dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderWithInfo") ||
        dlsym(RTLD_DEFAULT, "VTRegisterVideoEncoderWithInfo")) {
        // Preserve the early registration for video clients that never make a Metal device (#175).
        nvmtl_video_register_without_metal();
    } else if (nvmtl_is_decode_service(getprogname())) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            nvmtl_video_register_without_metal();
        });
    } else {
        _dyld_register_func_for_add_image(nvmtl_video_image_added);
    }
}

// ANGLE refuses Metal on NVIDIA (disableMetalOnNvidia), and Chromium on macOS has no other GL backend, so without this
// the GPU process exits at start-up and the app draws everything on the CPU. Chrome, Chromium, Brave, Edge and Discord
// get it by default: without it their GPU process cannot start. Electron stays opt-in (NVMTL_ANGLE_METAL=1) because it showed artifacts,
// stutter and lost transparency on several cards. NVMTL_ANGLE_METAL=0 turns the rule off in every process. An existing
// ANGLE override is kept; no sandbox setting is changed.
static bool nvmtl_angle_chrome_family(void)
{
    return nvmtl_angle_is_chrome_family(getprogname()) != 0;
}
static int nvmtl_on_nmxaccel(void)
{
    static int on = -1;
    if (on < 0) {
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
        if (s) { on = 1; IOObjectRelease(s); }
        else on = 0;
    }
    return on;
}
__attribute__((constructor)) static void nvmtl_angle_allow_nvidia(void)
{
    nvmtl_conf_knobs();
    const char *opt = getenv("NVMTL_ANGLE_METAL");
    if (opt && !strcmp(opt, "0")) return;
    const char *me = getprogname();
    if (nvmtl_angle_is_system_daemon(me)) return;
    {
        char execPath[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(getpid(), execPath, sizeof execPath) > 0 &&
            (strncmp(execPath, "/System/", 8) == 0 || strncmp(execPath, "/usr/libexec/", 13) == 0)) {
            return;
        }
    }
    const int onNmx = nvmtl_on_nmxaccel();
    if (!nvmtl_angle_should_enable(me, onNmx, opt)) return;
    const char *key = "ANGLE_FEATURE_OVERRIDES_DISABLED", *rule = "disableMetalOnNvidia";
    const char *cur = getenv(key);
    if (cur && strstr(cur, rule)) return;
    // One line per process, outside nvlog's release failure filter: a field report must show whether the rule was
    // active in this process.
    const char *why = (opt && !strcmp(opt, "1")) ? "NVMTL_ANGLE_METAL=1"
                    : nvmtl_angle_is_chrome_family(me) ? "Chrome family"
                    : "Intel NMXAccel Electron/CEF";
    syslog(LOG_NOTICE, "NullMoth: angle: Metal allowed in %s (%s; NVMTL_ANGLE_METAL=0 disables)", me ? me : "?", why);
    char v[1024];
    if (cur && *cur) snprintf(v, sizeof v, "%s:%s", cur, rule); else snprintf(v, sizeof v, "%s", rule);
    setenv(key, v, 1);
}
static bool nvmtl_process_is_allowed_for_port(mach_port_t port)
{
    const char *me = getprogname();
    if (!me) return false;
    const char *dis = getenv("NVMTL_DISABLE");
    if (dis && dis[0] == '1') {
        nvlog("  NVMTL_DISABLE=1: no device for %s", me);
        return false;
    }
    if (nvmtl_should_deny_decode_service_mtl(me, getenv("NVMTL_ENABLE"), getenv("NVMTL_ALLOW_DECODE_SVC_MTL"))) {
        static dispatch_once_t decLogOnce;
        dispatch_once(&decLogOnce, ^{
            nvlog("  decode service: skipping unused Metal device in %s (XeVDec uses Vulkan directly)", me);
        });
        return false;
    }
    if (!strcmp(me, "WindowServer")) {
        if (nvmtl_port_is_headless(port)) {
            nvlog("  headless GPU: no device for WindowServer (it composites on the GPU that owns the display)");
            return false;
        }
    }
    if (!nvmtl_accel_armed_for_port(port)) {
        nvlog("  accelerator port %u unarmed (IOGLBundleName != AppleMetalOpenGLRenderer) -- no device for %s", port, me);
        return false;
    }
    nvlog("  allow-listed: %s", me);
    return true;
}

/* Zero-allocation open-addressed weak caches for IOSurface backings & shared host BOs (r56):
 * Replaces per-wrap NSData(56B) + NSNumber boxing + NSMapTable + @synchronized(device). */
@interface NVMTLWeakTexBox : NSObject { @public __weak NVMTLTexture *_tex; } @end
@implementation NVMTLWeakTexBox @end

typedef struct {
    nvmtl_surf_cache_key key;
    uint64_t hash;
    void *box; /* CFBridgingRetain'd NVMTLWeakTexBox, reused across slot overwrites */
    uint8_t state; /* 0 = empty, 1 = occupied, 2 = tombstone */
} nvmtl_surf_ht_slot;

@interface NVMTLSurfCache : NSObject {
@public
    nvmtl_surf_ht_slot *_slots;
    uint32_t _cap, _used, _filled;
}
- (NVMTLTexture *)lookupKey:(const nvmtl_surf_cache_key *)key;
- (void)setTexture:(NVMTLTexture *)tex forKey:(const nvmtl_surf_cache_key *)key;
- (void)compactDead;
@end
@implementation NVMTLSurfCache
- (instancetype)init {
    self = [super init];
    if (self) {
        _cap = 128u;
        _slots = (nvmtl_surf_ht_slot *)calloc(_cap, sizeof(nvmtl_surf_ht_slot));
    }
    return self;
}
- (void)dealloc {
    if (_slots) {
        for (uint32_t i = 0; i < _cap; i++) {
            if (_slots[i].box) { CFBridgingRelease(_slots[i].box); _slots[i].box = NULL; }
        }
        free(_slots);
        _slots = NULL;
    }
}
- (void)rehashTo:(uint32_t)newCap {
    nvmtl_surf_ht_slot *ns = (nvmtl_surf_ht_slot *)calloc(newCap, sizeof(nvmtl_surf_ht_slot));
    if (!ns) return;
    const uint32_t mask = newCap - 1u;
    uint32_t live = 0u;
    for (uint32_t i = 0; i < _cap; i++) {
        nvmtl_surf_ht_slot *s = &_slots[i];
        if (s->state == 1u && s->box) {
            NVMTLTexture *t = ((__bridge NVMTLWeakTexBox *)s->box)->_tex;
            if (t) {
                uint32_t idx = (uint32_t)(s->hash & mask);
                while (ns[idx].state == 1u) idx = (idx + 1u) & mask;
                ns[idx] = *s;
                s->box = NULL;
                live++;
                continue;
            }
        }
        if (s->box) { CFBridgingRelease(s->box); s->box = NULL; }
    }
    free(_slots);
    _slots = ns;
    _cap = newCap;
    _used = live;
    _filled = live;
}
- (NVMTLTexture *)lookupKey:(const nvmtl_surf_cache_key *)key {
    if (!_slots || !_cap || !key) return nil;
    const uint64_t h = nvmtl_surf_cache_key_hash(key);
    const uint32_t mask = _cap - 1u;
    uint32_t idx = (uint32_t)(h & mask);
    for (uint32_t step = 0; step < _cap; step++) {
        nvmtl_surf_ht_slot *s = &_slots[idx];
        if (s->state == 0u) return nil;
        if (s->state == 1u && s->hash == h && nvmtl_surf_cache_key_eq(&s->key, key)) {
            NVMTLTexture *t = s->box ? ((__bridge NVMTLWeakTexBox *)s->box)->_tex : nil;
            if (t) return t;
            s->state = 2u;
            if (_used > 0u) _used--;
            return nil;
        }
        idx = (idx + 1u) & mask;
    }
    return nil;
}
- (void)setTexture:(NVMTLTexture *)tex forKey:(const nvmtl_surf_cache_key *)key {
    if (!_slots || !_cap || !key || !tex) return;
    if ((_filled + 1u) * 10u >= _cap * 6u) {
        /* Sweep dead weak entries first so the table compacts without unnecessary growth. */
        for (uint32_t i = 0; i < _cap; i++) {
            nvmtl_surf_ht_slot *s = &_slots[i];
            if (s->state == 1u && (!s->box || !((__bridge NVMTLWeakTexBox *)s->box)->_tex)) {
                s->state = 2u;
                if (_used > 0u) _used--;
            }
        }
        const uint32_t nextCap = (_used * 10u >= _cap * 5u && _cap < (1u << 20)) ? (_cap * 2u) : _cap;
        [self rehashTo:nextCap];
    }
    const uint64_t h = nvmtl_surf_cache_key_hash(key);
    const uint32_t mask = _cap - 1u;
    uint32_t idx = (uint32_t)(h & mask);
    uint32_t firstTomb = UINT32_MAX;
    for (uint32_t step = 0; step < _cap; step++) {
        nvmtl_surf_ht_slot *s = &_slots[idx];
        if (s->state == 0u) {
            uint32_t target = (firstTomb != UINT32_MAX) ? firstTomb : idx;
            nvmtl_surf_ht_slot *d = &_slots[target];
            const uint8_t prevState = d->state;
            d->key = *key;
            d->hash = h;
            if (!d->box) d->box = (void *)CFBridgingRetain([NVMTLWeakTexBox new]);
            ((__bridge NVMTLWeakTexBox *)d->box)->_tex = tex;
            d->state = 1u;
            _used++;
            if (prevState == 0u) _filled++;
            return;
        }
        if (s->state == 2u) {
            if (firstTomb == UINT32_MAX) firstTomb = idx;
        } else if (s->hash == h && nvmtl_surf_cache_key_eq(&s->key, key)) {
            if (!s->box) s->box = (void *)CFBridgingRetain([NVMTLWeakTexBox new]);
            ((__bridge NVMTLWeakTexBox *)s->box)->_tex = tex;
            return;
        }
        idx = (idx + 1u) & mask;
    }
}
- (void)compactDead {
    if (!_slots || !_cap) return;
    uint32_t live = 0u;
    for (uint32_t i = 0; i < _cap; i++) {
        nvmtl_surf_ht_slot *s = &_slots[i];
        if (s->state == 1u) {
            NVMTLTexture *t = s->box ? ((__bridge NVMTLWeakTexBox *)s->box)->_tex : nil;
            if (t) { live++; continue; }
            s->state = 2u;
            if (_used > 0u) _used--;
        }
    }
    uint32_t targetCap = _cap;
    while (targetCap > 128u && live * 4u < targetCap) targetCap >>= 1;
    if (targetCap != _cap || _filled > live) {
        [self rehashTo:targetCap];
    }
}
@end

@interface NVMTLWeakHostBufBox : NSObject { @public __weak NVMTLHostBuf *_hb; } @end
@implementation NVMTLWeakHostBufBox @end

typedef struct {
    uint32_t sid;
    uint8_t state;
    void *box;
} nvmtl_hostbuf_ht_slot;

@interface NVMTLHostBufCache : NSObject {
@public
    os_unfair_lock _lock;
    nvmtl_hostbuf_ht_slot *_slots;
    uint32_t _cap, _used, _filled;
}
- (NVMTLHostBuf *)lookupSid:(uint32_t)sid;
- (void)setHostBuf:(NVMTLHostBuf *)hb forSid:(uint32_t)sid;
- (void)compactDead;
- (void)statsCap:(uint32_t *)outCap used:(uint32_t *)outUsed;
@end
@implementation NVMTLHostBufCache
- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _cap = 128u;
        _slots = (nvmtl_hostbuf_ht_slot *)calloc(_cap, sizeof(nvmtl_hostbuf_ht_slot));
    }
    return self;
}
- (void)dealloc {
    if (_slots) {
        for (uint32_t i = 0; i < _cap; i++) {
            if (_slots[i].box) { CFBridgingRelease(_slots[i].box); _slots[i].box = NULL; }
        }
        free(_slots);
        _slots = NULL;
    }
}
- (void)rehashLockedTo:(uint32_t)newCap {
    nvmtl_hostbuf_ht_slot *ns = (nvmtl_hostbuf_ht_slot *)calloc(newCap, sizeof(nvmtl_hostbuf_ht_slot));
    if (!ns) return;
    const uint32_t mask = newCap - 1u;
    uint32_t live = 0u;
    for (uint32_t i = 0; i < _cap; i++) {
        nvmtl_hostbuf_ht_slot *s = &_slots[i];
        if (s->state == 1u && s->box) {
            NVMTLHostBuf *hb = ((__bridge NVMTLWeakHostBufBox *)s->box)->_hb;
            if (hb) {
                uint32_t idx = (uint32_t)(nvmtl_splitmix64((uint64_t)s->sid) & mask);
                while (ns[idx].state == 1u) idx = (idx + 1u) & mask;
                ns[idx] = *s;
                s->box = NULL;
                live++;
                continue;
            }
        }
        if (s->box) { CFBridgingRelease(s->box); s->box = NULL; }
    }
    free(_slots);
    _slots = ns;
    _cap = newCap;
    _used = live;
    _filled = live;
}
- (NVMTLHostBuf *)lookupSid:(uint32_t)sid {
    if (!sid) return nil;
    os_unfair_lock_lock(&_lock);
    NVMTLHostBuf *found = nil;
    if (_slots && _cap) {
        const uint32_t mask = _cap - 1u;
        uint32_t idx = (uint32_t)(nvmtl_splitmix64((uint64_t)sid) & mask);
        for (uint32_t step = 0; step < _cap; step++) {
            nvmtl_hostbuf_ht_slot *s = &_slots[idx];
            if (s->state == 0u) break;
            if (s->state == 1u && s->sid == sid) {
                found = s->box ? ((__bridge NVMTLWeakHostBufBox *)s->box)->_hb : nil;
                if (!found) {
                    s->state = 2u;
                    if (_used > 0u) _used--;
                }
                break;
            }
            idx = (idx + 1u) & mask;
        }
    }
    os_unfair_lock_unlock(&_lock);
    return found;
}
- (void)setHostBuf:(NVMTLHostBuf *)hb forSid:(uint32_t)sid {
    if (!sid || !hb) return;
    os_unfair_lock_lock(&_lock);
    if (_slots && _cap) {
        if ((_filled + 1u) * 10u >= _cap * 6u) {
            for (uint32_t i = 0; i < _cap; i++) {
                nvmtl_hostbuf_ht_slot *s = &_slots[i];
                if (s->state == 1u && (!s->box || !((__bridge NVMTLWeakHostBufBox *)s->box)->_hb)) {
                    s->state = 2u;
                    if (_used > 0u) _used--;
                }
            }
            const uint32_t nextCap = (_used * 10u >= _cap * 5u && _cap < (1u << 20)) ? (_cap * 2u) : _cap;
            [self rehashLockedTo:nextCap];
        }
        const uint32_t mask = _cap - 1u;
        uint32_t idx = (uint32_t)(nvmtl_splitmix64((uint64_t)sid) & mask);
        uint32_t firstTomb = UINT32_MAX;
        for (uint32_t step = 0; step < _cap; step++) {
            nvmtl_hostbuf_ht_slot *s = &_slots[idx];
            if (s->state == 0u) {
                uint32_t target = (firstTomb != UINT32_MAX) ? firstTomb : idx;
                nvmtl_hostbuf_ht_slot *d = &_slots[target];
                const uint8_t prevState = d->state;
                d->sid = sid;
                if (!d->box) d->box = (void *)CFBridgingRetain([NVMTLWeakHostBufBox new]);
                ((__bridge NVMTLWeakHostBufBox *)d->box)->_hb = hb;
                d->state = 1u;
                _used++;
                if (prevState == 0u) _filled++;
                break;
            }
            if (s->state == 2u) {
                if (firstTomb == UINT32_MAX) firstTomb = idx;
            } else if (s->sid == sid) {
                if (!s->box) s->box = (void *)CFBridgingRetain([NVMTLWeakHostBufBox new]);
                ((__bridge NVMTLWeakHostBufBox *)s->box)->_hb = hb;
                break;
            }
            idx = (idx + 1u) & mask;
        }
    }
    os_unfair_lock_unlock(&_lock);
}
- (void)compactDead {
    os_unfair_lock_lock(&_lock);
    if (_slots && _cap) {
        uint32_t live = 0u;
        for (uint32_t i = 0; i < _cap; i++) {
            nvmtl_hostbuf_ht_slot *s = &_slots[i];
            if (s->state == 1u) {
                NVMTLHostBuf *hb = s->box ? ((__bridge NVMTLWeakHostBufBox *)s->box)->_hb : nil;
                if (hb) { live++; continue; }
                s->state = 2u;
                if (_used > 0u) _used--;
            }
        }
        uint32_t targetCap = _cap;
        while (targetCap > 128u && live * 4u < targetCap) targetCap >>= 1;
        if (targetCap != _cap || _filled > live) {
            [self rehashLockedTo:targetCap];
        }
    }
    os_unfair_lock_unlock(&_lock);
}
- (void)statsCap:(uint32_t *)outCap used:(uint32_t *)outUsed {
    os_unfair_lock_lock(&_lock);
    if (outCap) *outCap = _cap;
    if (outUsed) *outUsed = _used;
    os_unfair_lock_unlock(&_lock);
}
@end

static void nvmtl_mempressure_install(void);
@implementation NVMTLDevice
+ (void)load {
    char me[1200], ts[40] = "?"; time_t now = time(NULL); struct tm tm;
    if (localtime_r(&now, &tm)) strftime(ts, sizeof ts, "%Y-%m-%dT%H:%M:%S%z", &tm);
    nvlog("NVMTLDevice +load in pid %d (static class, image-owned) image %s at %s", getpid(),
          nvmtl_image_ident((const void *)nvmtl_image_ident, me, sizeof me), ts);
}
static void nvmtl_fill_pool_args(uint8_t *a, int second)
{
    memset(a, 0, 2440);
    a[0x005] = 0x04; a[0x008] = 0x01; a[0x00a] = 0x01; a[0x00c] = 0x01; a[0x01a] = 0x01;
    a[0x020] = 0x01; a[0x021] = 0x01; a[0x023] = 0x01; a[0x024] = 0x40; a[0x05a] = 0x01;
    a[0x105] = 0x10;
    if (second) { a[0x000] = 0x40; a[0x012] = 0x01; a[0x052] = 0x01; a[0x06a] = 0x04; }
}
static void nvmtl_install_hw_resource_pools(id dev)
{
    if (!getenv("NVMTL_HWPOOL")) { nvlog("  hw resource pools: NVMTL_HWPOOL unset, leaving slot 2 NULL"); return; }
    Class POOL = objc_getClass("MTLIOAccelResourcePool");
    Class RES  = objc_getClass("MTLIOAccelPooledResource");
    if (!POOL || !RES) { nvlog("  hw resource pools: MTLIOAccelResourcePool/PooledResource missing"); return; }
    SEL init = NSSelectorFromString(@"initWithDevice:resourceClass:resourceArgs:resourceArgsSize:options:");
    id (*mk)(id, SEL, id, Class, const void *, unsigned long, unsigned long) = (void *)objc_msgSend;
    static uint8_t args[3][2440];
    __unsafe_unretained id pools[3] = {0};
    for (int i = 0; i < 3; i++) {
        nvmtl_fill_pool_args(args[i], i == 1);
        pools[i] = mk([POOL alloc], init, dev, RES, args[i], 2440, 0);
        nvlog("  pool %d -> %p", i, (__bridge void *)pools[i]);
        if (!pools[i]) { nvlog("  hw resource pools: pool %d came back nil, NOT installing", i); return; }
    }
    void (*set)(id, SEL, __unsafe_unretained id *, int) = (void *)objc_msgSend;
    set(dev, NSSelectorFromString(@"setHwResourcePool:count:"), pools, 3);
    nvlog("  hw resource pools: installed 3 (slot 2 + count)");
}
+ (instancetype)allocWithZone:(struct _NSZone *)zone {
    /* Deny unused Metal device creation in Apple video decode XPC services BEFORE allocating
     * MTLIOAccelDevice or calling [super initWithAcceleratorPort:] (avoids IOAccel open/close
     * and avoids -[MTLIOAccelDevice dealloc] on an uninitialized instance). */
    const char *prog = getprogname();
    if (nvmtl_should_deny_decode_service_mtl(prog, getenv("NVMTL_ENABLE"), getenv("NVMTL_ALLOW_DECODE_SVC_MTL"))) {
        static dispatch_once_t decLogOnce;
        dispatch_once(&decLogOnce, ^{
            nvlog("  decode service: skipping unused Metal device in %s (XeVDec uses Vulkan directly)", prog ?: "?");
        });
        return nil;
    }
    return [super allocWithZone:zone];
}
- (instancetype)initWithAcceleratorPort:(mach_port_t)port {
    const char *prog = getprogname();
    nvlog("-[NVMTLDevice initWithAcceleratorPort:%u] in %s", port, prog ?: "?");
    self = [super initWithAcceleratorPort:port];
    if (!self) { nvlog("  super initWithAcceleratorPort: returned nil"); return nil; }
    if (!nvmtl_process_is_allowed_for_port(port)) {
        nvlog("  not allow-listed: no device for %s", prog ?: "?");
        return nil;
    }
    {   /* one GPU per process: the plugin runs a single Vulkan device, so a second Metal device on another vendor's
           accelerator (a PC with an NVIDIA card and an AMD or Intel GPU) is refused rather than given the wrong GPU */
        uint16_t mine = nvmtl_vk_set_accelerator(port), live = nvmtl_vk_vendor();
        if (!mine || !live || mine != live) { nvlog("  accelerator vendor %04x, live %04x: refusing device", mine, live); return nil; }
        nvlog("  GPU vendor %04x (%s)", live, live == 0x1002 ? "AMD, RADV" : live == 0x8086 ? "Intel, ANV" : "NVIDIA, NVK");
    }
    nvlog("MTLIOAccelDevice's initWithAcceleratorPort: -> %p", (__bridge void *)self);
    nvmtl_install_hw_resource_pools(self);
    [self nvmtlProbeGPUPass];
    if (nvmtl_vk_init()) {
        nvlog("  NVK did not come up in this process - refusing to be the Metal device for %s", getprogname());
        return nil;
    }
    gNVMTLMainDevice = self;
    nvmtl_vk_open_accounting(port);
    nvmtl_mempressure_install();
    nvmtl_gl_caps_enable();
    unsigned video_policy = nvmtl_process_video_policy(true); // The selected accelerator and Vulkan device opened.
    if (nvmtl_vk_vendor() == 0x10de) {
        nvmtl_nv_video_register(video_policy, false);
    } else if (nvmtl_vk_vendor() == 0x8086) {
        nvmtl_xevdec_register(video_policy, nvmtl_is_decode_service(prog));
        if (video_policy & NVMTL_VIDEO_DECODE) nvmtl_xevdec_prewarm();
    }
    SEL il = sel_registerName("initLimits");
    if ([self respondsToSelector:il]) {
        ((void (*)(id, SEL))objc_msgSend)(self, il);
        #define NVMTL_U(n) ((unsigned long)((NSUInteger (*)(id, SEL))objc_msgSend)(self, sel_registerName(n)))
        nvlog("limits: -initLimits (featureProfile %lu) -> maxTextureWidth2D %lu, maxComputeTextures %lu, maxComputeBuffers %lu",
              NVMTL_U("featureProfile"), NVMTL_U("maxTextureWidth2D"), NVMTL_U("maxComputeTextures"), NVMTL_U("maxComputeBuffers"));
        #undef NVMTL_U
    } else nvlog("limits: -initLimits not found - every table-served limit stays 0 (CoreImage will refuse renders)");
    return nvmtl_decline_shader_validation(self);
}

- (void)nvmtlProbeGPUPass {
#if !NVMTL_RELEASE
    if (access("/Library/GPUBundles/nvmtl-gpupass-probe", F_OK) != 0) return;
    static int done = 0; if (done) return; done = 1;
    if (nvmtl_vk_init()) { nvlog("gpupass probe: Vulkan is down in this process — cannot answer"); return; }
    NSString *p = @"/System/Library/Frameworks/CoreDisplay.framework/Versions/A/Resources/default.metallib";
    NSData *d = [NSData dataWithContentsOfFile:p];
    if (!d) { nvlog("gpupass probe: cannot read CoreDisplay's metallib"); return; }
    NSDictionary *stages = nil, *airs = nil;
    NSDictionary<NSString *, NSData *> *fns = nvmtl_translate_metallib(d, &stages, &airs);
    nvlog("gpupass probe: %lu functions translated from CoreDisplay's metallib", (unsigned long)fns.count);
    // The index holds each entry's AIR bitcode, not SPIR-V; translate it as a library function lookup does.
    NSData *(^spirv)(NSString *) = ^NSData *(NSString *name) {
        NSString *why = nil;
        NSData *s = fns[name] ? nvmtl_compile_library_entry(fns[name], airs[name], stages[name], name, &why) : nil;
        if (fns[name] && !s) nvlog("gpupass probe: %s did not translate: %s", name.UTF8String, why.UTF8String ?: "?");
        return s;
    };
    NSData *v = spirv(@"ViewportToNDC");
    if (!v) { nvlog("gpupass probe: NO ViewportToNDC — the vertex half is missing"); return; }
    for (NSString *fname in @[@"GPUPass", @"ColorFill", @"TextureCopy"]) {
        NSData *f = spirv(fname);
        if (!f) { nvlog("gpupass probe: no %s in the translated set", fname.UTF8String); continue; }
        nvk_pipeline pipe; memset(&pipe, 0, sizeof pipe);
        int rc = nvmtl_vk_pipeline_create_depth(v.bytes, v.length, f.bytes, f.length, 1, 0, &pipe);
        nvlog("gpupass probe: ViewportToNDC + %s -> %s   (%lu + %lu bytes of SPIR-V)",
              fname.UTF8String, rc ? "*** vkCreateGraphicsPipelines FAILED ***" : "*** PIPELINE BUILT ***",
              (unsigned long)v.length, (unsigned long)f.length);
    }
#endif
}
- (NSString *)vendorName {
    const uint16_t vid = nvmtl_vk_vendor();
    NSString *v = vid == 0x1002 ? @"AMD" : vid == 0x8086 ? @"Intel" : @"NVIDIA";
#if !NVMTL_RELEASE
    static NSMutableSet *seen; static dispatch_once_t once; dispatch_once(&once, ^{ seen = [NSMutableSet new]; });
    Dl_info i = {0}; const char *who = dladdr(__builtin_return_address(0), &i) && i.dli_fname ? i.dli_fname : "?";
    @synchronized(seen) { NSString *k = @(who); if (![seen containsObject:k]) { [seen addObject:k]; nvlog("vendorName -> %s (asked by %s)", v.UTF8String, who); } }
#endif
    return v;
}
// the Intel GPU's "model" from XeGfxIntelFB, so Metal and About This Mac use one name
static NSString *nvmtl_intel_model(void)
{
    static NSString *model; static dispatch_once_t once;
    dispatch_once(&once, ^{
        io_iterator_t it = 0;
        if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &it) != KERN_SUCCESS) return;
        for (io_service_t s; (s = IOIteratorNext(it)); IOObjectRelease(s)) {
            if (model) continue;
            CFTypeRef v = IORegistryEntryCreateCFProperty(s, CFSTR("vendor-id"), kCFAllocatorDefault, 0);
            CFTypeRef m = IORegistryEntryCreateCFProperty(s, CFSTR("model"), kCFAllocatorDefault, 0);
            if (v && m && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength(v) >= 2 && CFGetTypeID(m) == CFDataGetTypeID() &&
                *(const uint16_t *)CFDataGetBytePtr(v) == 0x8086 && CFDataGetLength(m) > 1)
                model = [[NSString alloc] initWithBytes:CFDataGetBytePtr(m) length:strnlen((const char *)CFDataGetBytePtr(m), CFDataGetLength(m))
                                               encoding:NSUTF8StringEncoding];
            if (v) CFRelease(v);
            if (m) CFRelease(m);
        }
        IOObjectRelease(it);
    });
    return model;
}
- (NSString *)name {
    if (nvmtl_vk_vendor() == 0x8086) {
        Dl_info di = {0};
        if (dladdr(__builtin_return_address(0), &di) && di.dli_fname && strstr(di.dli_fname, "MPSCore")) {
            return @"Arc Meteor Lake Xe-LPG";
        }
        NSString *m = nvmtl_intel_model();
        if (m.length) return m;
    }
    static NSString *cachedName;
    static dispatch_once_t vkOnce;
    dispatch_once(&vkOnce, ^{
        (void)nvmtl_vk_init();
        if (nvmtl_vk_vendor() == 0x8086 && nvmtl_intel_model().length) {
            cachedName = nvmtl_intel_model();
            return;
        }
        const char *vkname = nvmtl_vk_device_name();
        NSString *full = [NSString stringWithUTF8String:(vkname ? vkname : "NVIDIA GPU")];
        NSRange cut = [full rangeOfString:@" (NVK "];
        NSString *marketing = (cut.location != NSNotFound) ? [full substringToIndex:cut.location] : full;
        cachedName = [NSString stringWithFormat:@"%@ (NVMTL over %@)", marketing, full];
    });
    return cachedName;
}
- (id<MTLCommandQueue>)newCommandQueue { return [self newCommandQueueWithMaxCommandBufferCount:64]; }
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)n {
    if (nvmtl_vk_init()) { nvlog("newCommandQueue: Vulkan/NVK is down — no queue"); return nil; }
    NVMTLCommandQueue *q = [NVMTLCommandQueue new];
    q->_capacityCount = n ? n : 64;
    q->_dev = self;
    if (nvmtl_vk_queue_create(&q->_q)) { nvlog("newCommandQueue: command pool FAILED"); return nil; }
    nvlog("newCommandQueue -> %p (NVK command pool)", (__bridge void *)q); return q; }

static int nvmtl_uma_unified_managed(void) {
    const char *no = getenv("NVMTL_NO_UMA_MANAGED");
    if (no && *no && *no != '0') return 0;
    return !nvmtl_vk_has_sysmem_spill();
}
static void nvmtl_zero_new_buffer(NVMTLBuffer *b, NSUInteger len);
static __thread int gZeroSkip;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)len options:(MTLResourceOptions)opt {
    if (nvmtl_vk_init() || len > nvmtl_vk_max_buffer_size()) return nil;
    if (nvmtl_alloc_blocked()) return nil;
    NVMTLBuffer *b = [NVMTLBuffer new];
    b->_storage = (MTLStorageMode)((opt >> MTLResourceStorageModeShift) & 0xF);
    b->_ropt = opt & ((MTLResourceOptions)0xF | ((MTLResourceOptions)0x3 << MTLResourceHazardTrackingModeShift));
    int hv = (b->_storage == MTLStorageModeShared) ||
             (b->_storage == MTLStorageModeManaged && (getenv("NVMTL_MANAGED_SYSMEM") || nvmtl_uma_unified_managed()));
    if (nvmtl_vk_buffer_create(len, (hv && b->_storage == MTLStorageModeShared) ? 2 : hv, &b->_b)) {
        if (hv || !nvmtl_vk_has_sysmem_spill()) { nvmtl_alloc_failed("newBufferWithLength"); nvlog("newBufferWithLength: FAILED"); return nil; }
        nvlog("newBufferWithLength:%lu private: VRAM refused - placing it in system memory", (unsigned long)len);
        if (nvmtl_vk_buffer_create(len, 1, &b->_b)) { nvmtl_alloc_failed("newBufferWithLength"); nvlog("newBufferWithLength: FAILED"); return nil; }
    }
    nvmtl_alloc_ok();
    if (b->_storage == MTLStorageModeManaged && !b->_b.map && nvmtl_vk_buffer_create(len, 1, &b->_shadow)) {
        nvlog("newBufferWithLength:%lu managed: shadow refused - placing it in system memory", (unsigned long)len);
        memset(&b->_shadow, 0, sizeof b->_shadow); nvmtl_vk_buffer_destroy(&b->_b);
        if (nvmtl_vk_buffer_create(len, 1, &b->_b)) { nvmtl_alloc_failed("newBufferWithLength"); return nil; }
    }
    if (!gZeroSkip) nvmtl_zero_new_buffer(b, len);
    nvlog("newBufferWithLength:%lu storage %d -> %p%s", (unsigned long)len, (int)b->_storage, (__bridge void *)b, b->_b.map ? "" : " VRAM"); return b; }

- (id<MTLBuffer>)newBufferWithBytes:(const void *)bytes length:(NSUInteger)len options:(MTLResourceOptions)opt {
    int priv = (((opt >> MTLResourceStorageModeShift) & 0xF) == MTLStorageModePrivate);
    MTLResourceOptions o2 = priv ? ((opt & ~(MTLResourceOptions)(0xF << MTLResourceStorageModeShift)) | MTLResourceStorageModeShared) : opt;
    gZeroSkip = bytes != NULL;
    id<MTLBuffer> b = [self newBufferWithLength:len options:o2];
    gZeroSkip = 0;
    if (b && b.contents && bytes) memcpy(b.contents, bytes, len);
    if (b && priv) ((NVMTLBuffer *)b)->_storage = MTLStorageModePrivate;
    if (b && bytes && ((NVMTLBuffer *)b)->_shadow.map) [b didModifyRange:NSMakeRange(0, len)];
    return b; }

static int nvmtl_depthfmt(MTLPixelFormat f, uint32_t *vk, uint32_t *aspect)
{
    switch (f) {
    case MTLPixelFormatDepth16Unorm: *vk = VK_FORMAT_D16_UNORM; *aspect = VK_IMAGE_ASPECT_DEPTH_BIT; return 0;
    case MTLPixelFormatDepth32Float: *vk = VK_FORMAT_D32_SFLOAT; *aspect = VK_IMAGE_ASPECT_DEPTH_BIT; return 0;
    case MTLPixelFormatStencil8: *vk = VK_FORMAT_S8_UINT; *aspect = VK_IMAGE_ASPECT_STENCIL_BIT; return 0;
    case MTLPixelFormatDepth24Unorm_Stencil8: *vk = VK_FORMAT_D24_UNORM_S8_UINT; *aspect = VK_IMAGE_ASPECT_DEPTH_BIT | VK_IMAGE_ASPECT_STENCIL_BIT; return 0;
    case MTLPixelFormatDepth32Float_Stencil8: *vk = VK_FORMAT_D32_SFLOAT_S8_UINT; *aspect = VK_IMAGE_ASPECT_DEPTH_BIT | VK_IMAGE_ASPECT_STENCIL_BIT; return 0;
    case MTLPixelFormatX32_Stencil8: *vk = VK_FORMAT_D32_SFLOAT_S8_UINT; *aspect = VK_IMAGE_ASPECT_STENCIL_BIT; return 0;
    case MTLPixelFormatX24_Stencil8: *vk = VK_FORMAT_D24_UNORM_S8_UINT; *aspect = VK_IMAGE_ASPECT_STENCIL_BIT; return 0;
    default: return -1;
    }
}
// A Vulkan subpass has one depth/stencil slot: a stencil texture of its own is drawn through a pair (nvmtlBuildPass).
static uint32_t nvmtl_pass_depth_format(uint32_t depth, MTLPixelFormat stencil)
{
    if (stencil != MTLPixelFormatInvalid) {
        if (depth == VK_FORMAT_D32_SFLOAT) return VK_FORMAT_D32_SFLOAT_S8_UINT;
        if (depth == VK_FORMAT_D16_UNORM && nvmtl_vk_format_sampled_supported(VK_FORMAT_D16_UNORM_S8_UINT))
            return VK_FORMAT_D16_UNORM_S8_UINT;
    }
    return depth;
}
static int nvmtl_pixfmt(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8)
{
    *a8 = 0;
    switch (f) {
    case MTLPixelFormatA8Unorm:          *vk = 9  ;               *bpp = 1;  *a8 = 1; return 0;
    case MTLPixelFormatR8Unorm:          *vk = 9  ;               *bpp = 1;  return 0;
    case MTLPixelFormatR8Unorm_sRGB:     *vk = 15 ;                *bpp = 1;  return 0;
    case MTLPixelFormatR8Snorm:          *vk = 10 ;               *bpp = 1;  return 0;
    case MTLPixelFormatR8Uint:           *vk = 13 ;                *bpp = 1;  return 0;
    case MTLPixelFormatR8Sint:           *vk = 14 ;                *bpp = 1;  return 0;
    case MTLPixelFormatR16Unorm:         *vk = 70 ;              *bpp = 2;  return 0;
    case MTLPixelFormatR16Snorm:         *vk = 71 ;              *bpp = 2;  return 0;
    case MTLPixelFormatR16Uint:          *vk = 74 ;               *bpp = 2;  return 0;
    case MTLPixelFormatR16Sint:          *vk = 75 ;               *bpp = 2;  return 0;
    case MTLPixelFormatR16Float:         *vk = 76 ;             *bpp = 2;  return 0;
    case MTLPixelFormatRG8Unorm:         *vk = 16 ;             *bpp = 2;  return 0;
    case MTLPixelFormatRG8Unorm_sRGB: {
        static _Atomic int rg8_srgb_vk = 0;
        int v = atomic_load_explicit(&rg8_srgb_vk, memory_order_relaxed);
        if (!v) {
            v = nvmtl_vk_format_sampled_supported(22) ? 22 : 16;
            atomic_store_explicit(&rg8_srgb_vk, v, memory_order_relaxed);
        }
        *vk = (uint32_t)v; *bpp = 2; return 0;
    }
    case MTLPixelFormatRG8Snorm:         *vk = 17 ;             *bpp = 2;  return 0;
    case MTLPixelFormatRG8Uint:          *vk = 20 ;              *bpp = 2;  return 0;
    case MTLPixelFormatRG8Sint:          *vk = 21 ;              *bpp = 2;  return 0;
    case MTLPixelFormatR32Uint:          *vk = 98 ;               *bpp = 4;  return 0;
    case MTLPixelFormatR32Sint:          *vk = 99 ;               *bpp = 4;  return 0;
    case MTLPixelFormatR32Float:         *vk = 100 ;            *bpp = 4;  return 0;
    case MTLPixelFormatRG16Unorm:        *vk = 77 ;           *bpp = 4;  return 0;
    case MTLPixelFormatRG16Snorm:        *vk = 78 ;           *bpp = 4;  return 0;
    case MTLPixelFormatRG16Uint:         *vk = 81 ;            *bpp = 4;  return 0;
    case MTLPixelFormatRG16Sint:         *vk = 82 ;            *bpp = 4;  return 0;
    case MTLPixelFormatRG16Float:        *vk = 83 ;          *bpp = 4;  return 0;
    case MTLPixelFormatRGBA8Unorm:       *vk = 37 ;         *bpp = 4;  return 0;
    case MTLPixelFormatRGBA8Unorm_sRGB:  *vk = 43 ;          *bpp = 4;  return 0;
    case MTLPixelFormatRGBA8Snorm:       *vk = 38 ;         *bpp = 4;  return 0;
    case MTLPixelFormatRGBA8Uint:        *vk = 41 ;          *bpp = 4;  return 0;
    case MTLPixelFormatRGBA8Sint:        *vk = 42 ;          *bpp = 4;  return 0;
    case MTLPixelFormatBGRA8Unorm:       *vk = 44 ;         *bpp = 4;  return 0;
    case MTLPixelFormatBGRA8Unorm_sRGB:  *vk = 50 ;          *bpp = 4;  return 0;
    case MTLPixelFormatRGB10A2Unorm:     *vk = 64 ; *bpp = 4; return 0;
    case MTLPixelFormatRGB10A2Uint:      *vk = 68 ; *bpp = 4; return 0;
    case MTLPixelFormatBGR10A2Unorm:     *vk = 58 ; *bpp = 4; return 0;
    case MTLPixelFormatRG11B10Float:     *vk = 122 ; *bpp = 4; return 0;
    // Apple's extended-range formats have no Vulkan twin. CoreAnimation renders video and wide-colour layers into them
    // (PBGRAXb is BGRA10_XR); without them Apple TV aborted on every video (#309). Each maps to a format of the same size
    // that holds the values this driver's readers expect: the 64-bit ones to half floats (the whole -0.75..1.25 range,
    // blendable), the 32-bit ones to 10:10:10:2 unorm (10-bit precision, values above 1.0 clamp). The bytes are not
    // Apple's XR bit layout, which only a CPU reading raw texels would see.
    case MTLPixelFormatBGRA10_XR:        *vk = 97 ; *bpp = 8; return 0;
    case MTLPixelFormatBGRA10_XR_sRGB:   *vk = 97 ; *bpp = 8; return 0;
    case MTLPixelFormatBGR10_XR:         *vk = 58 ; *bpp = 4; return 0;
    case MTLPixelFormatBGR10_XR_sRGB:    *vk = 58 ; *bpp = 4; return 0;
    case MTLPixelFormatRGB9E5Float:      *vk = 123 ;  *bpp = 4; return 0;
    case MTLPixelFormatRG32Uint:         *vk = 101 ;           *bpp = 8;  return 0;
    case MTLPixelFormatRG32Sint:         *vk = 102 ;           *bpp = 8;  return 0;
    case MTLPixelFormatRG32Float:        *vk = 103 ;         *bpp = 8;  return 0;
    case MTLPixelFormatRGBA16Unorm:      *vk = 91 ;     *bpp = 8;  return 0;
    case MTLPixelFormatRGBA16Snorm:      *vk = 92 ;     *bpp = 8;  return 0;
    case MTLPixelFormatRGBA16Uint:       *vk = 95 ;      *bpp = 8;  return 0;
    case MTLPixelFormatRGBA16Sint:       *vk = 96 ;      *bpp = 8;  return 0;
    case MTLPixelFormatRGBA16Float:      *vk = 97 ;    *bpp = 8;  return 0;
    case MTLPixelFormatRGBA32Uint:       *vk = 107 ;     *bpp = 16; return 0;
    case MTLPixelFormatRGBA32Sint:       *vk = 108 ;     *bpp = 16; return 0;
    case MTLPixelFormatRGBA32Float:      *vk = 109 ;   *bpp = 16; return 0;
    case MTLPixelFormatBC1_RGBA:         *vk = 133 ;   *bpp = 8;  return 0;
    case MTLPixelFormatBC1_RGBA_sRGB:    *vk = 134 ;    *bpp = 8;  return 0;
    case MTLPixelFormatBC2_RGBA:         *vk = 135 ;        *bpp = 16; return 0;
    case MTLPixelFormatBC2_RGBA_sRGB:    *vk = 136 ;         *bpp = 16; return 0;
    case MTLPixelFormatBC3_RGBA:         *vk = 137 ;        *bpp = 16; return 0;
    case MTLPixelFormatBC3_RGBA_sRGB:    *vk = 138 ;         *bpp = 16; return 0;
    case MTLPixelFormatBC4_RUnorm:       *vk = 139 ;        *bpp = 8;  return 0;
    case MTLPixelFormatBC4_RSnorm:       *vk = 140 ;        *bpp = 8;  return 0;
    case MTLPixelFormatBC5_RGUnorm:      *vk = 141 ;        *bpp = 16; return 0;
    case MTLPixelFormatBC5_RGSnorm:      *vk = 142 ;        *bpp = 16; return 0;
    case MTLPixelFormatBC6H_RGBUfloat:   *vk = 143 ;      *bpp = 16; return 0;
    case MTLPixelFormatBC6H_RGBFloat:    *vk = 144 ;      *bpp = 16; return 0;
    case MTLPixelFormatBC7_RGBAUnorm:    *vk = 145 ;        *bpp = 16; return 0;
    case MTLPixelFormatBC7_RGBAUnorm_sRGB: *vk = 146 ;       *bpp = 16; return 0;
    case MTLPixelFormatInvalid:          *vk = 37 ;         *bpp = 4;  return 0;
    default: break;
    }
    static MTLPixelFormat seen[32]; static int nseen;
    int dup = 0; for (int i = 0; i < nseen; i++) if (seen[i] == f) dup = 1;
    if (!dup) { if (nseen < 32) seen[nseen++] = f; nvlog("pixel format %lu is NOT carried by this driver yet (compressed / depth-stencil / packed YUV) — nil", (unsigned long)f); }
    return -1;
}
int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8) { return nvmtl_pixfmt(f, vk, bpp, a8); }
int nvmtl_depthfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *aspect) { return nvmtl_depthfmt(f, vk, aspect); }

static NSString *nvmtl_varying_key(id v) {
    if (![v isKindOfClass:[NSDictionary class]]) return nil;
    id s = ((NSDictionary *)v)[@"user_semantic"]; if ([s isKindOfClass:[NSString class]]) return s;
    id n = ((NSDictionary *)v)[@"name"]; return [n isKindOfClass:[NSString class]] ? n : nil;
}
static int nvmtl_varying_one_location(id v) {
    id t = [v isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)v)[@"type_name"] : nil;
    return ![t isKindOfClass:[NSString class]] || ([(NSString *)t rangeOfString:@"x"].location == NSNotFound && [(NSString *)t rangeOfString:@"["].location == NSNotFound);
}
static NSData *nvmtl_varying_link(NVMTLFunction *vf, NVMTLFunction *ff) {
    NSDictionary *vr = nvmtl_function_reflection(vf), *fr = nvmtl_function_reflection(ff);
    NSArray *vv = [vr isKindOfClass:[NSDictionary class]] ? vr[@"varyings"] : nil, *fv = [fr isKindOfClass:[NSDictionary class]] ? fr[@"varyings"] : nil;
    if (![fv isKindOfClass:[NSArray class]] || !fv.count) return nil;
    if (![vv isKindOfClass:[NSArray class]]) { static int said; if (!said++) nvlog("varylink: %s has no reflected varyings - %s keeps its own Locations", vf->_fname.UTF8String ?: "?", ff->_fname.UTF8String ?: "?"); return nil; }
    enum { NL = 128 };
    uint8_t used[NL] = { 0 }, have[NL] = { 0 }; uint32_t remap[NL]; for (uint32_t i = 0; i < NL; i++) remap[i] = i;
    NSMutableDictionary<NSString *, NSNumber *> *out = [NSMutableDictionary new];
    for (id v in vv) {
        NSNumber *l = [v isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)v)[@"location"] : nil;
        if (![l isKindOfClass:[NSNumber class]] || l.unsignedIntValue >= NL || !nvmtl_varying_one_location(v)) { static int said; if (!said++) nvlog("varylink: a vertex varying of %s is not one Location in 0..127 - pipeline keeps its Locations", vf->_fname.UTF8String ?: "?"); return nil; }
        used[l.unsignedIntValue] = 1; NSString *k = nvmtl_varying_key(v); if (k) out[k] = l;
    }
    uint32_t next = 0; int change = 0, unmatched = 0;
    for (id f in fv) {
        NSNumber *l = [f isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)f)[@"location"] : nil;
        if (![l isKindOfClass:[NSNumber class]] || l.unsignedIntValue >= NL || !nvmtl_varying_one_location(f)) { static int said; if (!said++) nvlog("varylink: a fragment varying of %s is not one Location in 0..127 - pipeline keeps its Locations", ff->_fname.UTF8String ?: "?"); return nil; }
        uint32_t L = l.unsignedIntValue, T; NSString *k = nvmtl_varying_key(f); NSNumber *to = k ? out[k] : nil;
        if (to) T = to.unsignedIntValue;
        else { while (next < NL && used[next]) next++; if (next >= NL) return nil; T = next; used[next] = 1; unmatched++; }
        if (have[L]) return nil;
        have[L] = 1; remap[L] = T; if (T != L) change = 1;
    }
    if (!change) return nil;
    const uint32_t *w = (const uint32_t *)ff->_spirv.bytes; size_t n = ff->_spirv.length / 4;
    if (n < 5 || w[0] != 0x07230203u) return nil;
    NSMutableData *md = [ff->_spirv mutableCopy]; uint32_t *m = (uint32_t *)md.mutableBytes;
    NSMutableIndexSet *inputs = [NSMutableIndexSet indexSet]; int memberLoc = 0;
    for (size_t i = 5; i < n; ) { uint32_t op = m[i] & 0xffffu, wc = m[i] >> 16; if (!wc || i + wc > n) return nil;
        if (op == 59  && wc >= 4 && m[i + 3] == 1 ) [inputs addIndex:m[i + 2]];
        if (op == 72  && wc >= 5 && m[i + 3] == 30 ) memberLoc = 1;
        i += wc; }
    if (memberLoc) { static int said; if (!said++) nvlog("varylink: %s decorates Locations on block members - not linked (said once)", ff->_fname.UTF8String ?: "?"); return nil; }
    int moved = 0;
    for (size_t i = 5; i < n; ) { uint32_t op = m[i] & 0xffffu, wc = m[i] >> 16;
        if (op == 71  && wc >= 4 && m[i + 2] == 30  && [inputs containsIndex:m[i + 1]]) {
            uint32_t L = m[i + 3];
            if (L >= NL || !have[L]) { static int said; if (!said++) nvlog("varylink: %s reads Input Location %u that its reflection does not name - not linked", ff->_fname.UTF8String ?: "?", L); return nil; }
            if (remap[L] != L) { m[i + 3] = remap[L]; moved++; } }
        i += wc; }
    static unsigned told; if (told++ < 8 || told % 4096 == 0)
        nvlog("varylink: %s -> %s: %d fragment input(s) moved onto the vertex output of the same name, %d written by no vertex output (#%u)",
              vf->_fname.UTF8String ?: "?", ff->_fname.UTF8String ?: "?", moved, unmatched, told);
    return md;
}
// The Location at which the vertex stage made from a mesh function hands on the [[primitive_id]] that the mesh wrote, or -1.
// The name is PRIMITIVE_ID_SEMANTIC in the translator's mesh_lower.rs.
int nvmtl_mesh_primitive_id_location(NVMTLFunction *vf) {
    NSDictionary *r = nvmtl_function_reflection(vf);
    NSArray *vv = [r isKindOfClass:[NSDictionary class]] ? r[@"varyings"] : nil;
    if (![vv isKindOfClass:[NSArray class]]) return -1;
    for (id v in vv) {
        if (![nvmtl_varying_key(v) isEqualToString:@"user(m2v.primitive_id)"]) continue;
        NSNumber *l = ((NSDictionary *)v)[@"location"];
        return [l isKindOfClass:[NSNumber class]] ? l.intValue : -1;
    }
    return -1;
}
// The fragment module with its PrimitiveId input moved to that Location (the input is a flat uint already). The same fragment
// function keeps the built-in in a pipeline with a vertex function. nil: the module cannot be linked.
static NSData *nvmtl_mesh_primitive_id_link(NSData *spirv, uint32_t loc) {
    NSMutableData *md = [spirv mutableCopy]; uint32_t *m = (uint32_t *)md.mutableBytes; size_t n = md.length / 4;
    if (n < 5 || m[0] != 0x07230203u) return nil;
    NSMutableIndexSet *inputs = [NSMutableIndexSet indexSet];
    for (size_t i = 5; i < n; ) { uint32_t op = m[i] & 0xffffu, wc = m[i] >> 16; if (!wc || i + wc > n) return nil;
        if (op == 59 && wc >= 4 && m[i + 3] == 1) [inputs addIndex:m[i + 2]];
        i += wc; }
    BOOL reads = NO, taken = NO;
    for (size_t i = 5; i < n; ) { uint32_t op = m[i] & 0xffffu, wc = m[i] >> 16;
        if (op == 71 && wc == 4 && [inputs containsIndex:m[i + 1]]) {
            if (m[i + 2] == 30 && m[i + 3] == loc) taken = YES;
            else if (m[i + 2] == 11 && m[i + 3] == 7) { m[i + 2] = 30; m[i + 3] = loc; reads = YES; } }
        i += wc; }
    return !reads ? spirv : taken ? nil : md;
}
static BOOL nvmtl_desc_fbo(MTLTextureDescriptor *d) {
    SEL s = sel_registerName("framebufferOnly");
    return d && [d respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(d, s);
}
// GBGR422 / BGRG422 (on by default, NVMTL_YUV422=0 turns them off): a full-width RGBA8 image holding what Metal's sampler returns,
// with the packed bytes kept beside it (nvmtl_yuv422.h). CoreVideo hands webcam frames (2vuy, yuvs) to Metal as these textures.
static id<MTLTexture> nvmtl_make_y422_texture(MTLTextureDescriptor *d, NVMTLTexture *t) {
    const char *on = getenv("NVMTL_YUV422");
    // On unless NVMTL_YUV422=0. Apple's drivers create both 4:2:2 formats for every process and CoreVideo hands camera
    // frames (2vuy, yuvs) to Metal as these textures; refusing them left a camera preview black.
    if (on && on[0] == '0') { static int said; if (!said++) nvlog("newTextureWithDescriptor: 4:2:2 pixel format %lu is switched off (NVMTL_YUV422=0) -> nil", (unsigned long)d.pixelFormat); return nil; }
    if (d.textureType != MTLTextureType2D || d.mipmapLevelCount != 1 || d.arrayLength > 1 || d.depth != 1 || d.sampleCount > 1 ||
        !d.width || !d.height || (d.width & 1u) || d.width > 16384 || d.height > 16384 ||
        nvmtl_usage_shader_writes(d.usage) || (d.usage & MTLTextureUsageRenderTarget)) {
        nvlog("newTextureWithDescriptor: 4:2:2 texture refused (needs a 2D one-level texture of even width, sampled only): %lux%lu type %lu usage 0x%lx",
              (unsigned long)d.width, (unsigned long)d.height, (unsigned long)d.textureType, (unsigned long)d.usage);
        return nil; }
    if (nvmtl_vk_image_create_typed((uint32_t)d.width, (uint32_t)d.height, 37u, 4u, 0, 1, 0, 2u, 1u, &t->_i)) { nvmtl_alloc_failed("newTextureWithDescriptor"); return nil; }
    nvmtl_alloc_ok();
    t->_q = nvmtl_device_queue(); t->_usage = d.usage; t->_fmt = d.pixelFormat; t->_y422 = (uint32_t)d.pixelFormat;
    size_t bytes = nvmtl_y422_row_bytes((uint32_t)d.width) * d.height;
    if (nvmtl_vk_buffer_create(bytes, 1, &t->_y422Raw) || !t->_y422Raw.map) return nil;
    memset(t->_y422Raw.map, 0, bytes);
    nvmtl_texture_desc_swizzle(t, d);
    if (![t nvmtlY422Upload:0 rows:(uint32_t)d.height]) return nil;
    nvlog("newTextureWithDescriptor: %lux%lu 4:2:2 format %lu as full-width RGBA8 -> %p", (unsigned long)d.width, (unsigned long)d.height, (unsigned long)d.pixelFormat, (__bridge void *)t);
    return t;
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d {
    if (nvmtl_vk_init()) return nil;
    if (d.textureType == MTLTextureTypeTextureBuffer) {
        extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
        uint32_t vkf = 0, bpp = 0; int a8 = 0;
        if (!nvmtl_vk_texel_on() || !d.width || nvmtl_pixfmt_public(d.pixelFormat, &vkf, &bpp, &a8) || !bpp) {
            nvlog("newTextureWithDescriptor: texture buffer %lu x fmt %lu not carried -> nil", (unsigned long)d.width, (unsigned long)d.pixelFormat); return nil; }
        size_t tbBytes = 0;
        if (__builtin_mul_overflow((size_t)d.width, (size_t)bpp, &tbBytes) || !tbBytes) {
            nvlog("newTextureWithDescriptor: texture buffer %lu x %u B overflow -> nil", (unsigned long)d.width, bpp); return nil; }
        id<MTLBuffer> b = [self newBufferWithLength:(NSUInteger)tbBytes options:d.resourceOptions];
        return b ? [b newTextureWithDescriptor:d offset:0 bytesPerRow:(NSUInteger)tbBytes] : nil;
    }
    if (nvmtl_alloc_blocked()) return nil;
    NVMTLTexture *t = [NVMTLTexture new];
    t->_ropt = (MTLResourceOptions)d.cpuCacheMode | ((MTLResourceOptions)d.hazardTrackingMode << MTLResourceHazardTrackingModeShift)
             | ((MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift);
    t->_fbo = nvmtl_desc_fbo(d); t->_noGpuOpt = !d.allowGPUOptimizedContents;
    t->_isDrawable = nvmtl_desc_is_drawable(d);
    t->_fmt = d.pixelFormat;
    uint32_t dvk = 0, dasp = 0;
    if (nvmtl_depthfmt(d.pixelFormat, &dvk, &dasp) == 0) {
        t->_q = nvmtl_device_queue();
        const uint32_t dtt = (uint32_t)d.textureType, dms = (d.textureType == MTLTextureType2DMultisample || dtt == 8) ? (uint32_t)d.sampleCount : 1u;
        const uint32_t dmips = (uint32_t)(d.mipmapLevelCount ? d.mipmapLevelCount : 1);
        const uint32_t dlays = nvmtl_vk_layers_for_desc(dtt, (uint32_t)d.arrayLength, 1u);
        const BOOL canPoolD = (d.storageMode == MTLStorageModePrivate && dtt == (dms > 1 ? 4 : 2) && dmips == 1 && dlays == 1
                               && d.width >= 64 && d.height >= 64 && d.width <= 4096 && d.height <= 4096);
        if (canPoolD && nvmtl_vk_rt_pool_take((uint32_t)d.width, (uint32_t)d.height, 1, dms, dvk, 0, 0, 1, dasp, &t->_i) == 0) {
            t->_rtPoolable = YES; t->_rtFresh = YES; t->_isDepthPool = YES; t->_depthAspect = dasp;
            nvmtl_rt_taken(t, YES);
            t->_usage = d.usage;
            nvmtl_texture_desc_swizzle(t, d);
            return t;
        }
        if (nvmtl_vk_depth_create_full((uint32_t)d.width, (uint32_t)d.height, dvk, dasp, dms, dtt, dlays, dmips, &t->_i)) { nvlog("depth texture FAILED (format %lu)", (unsigned long)d.pixelFormat); return nil; }
        t->_depthAspect = dasp;
        if (canPoolD) { t->_rtPoolable = YES; t->_isDepthPool = YES; nvmtl_rt_taken(t, NO); }
        t->_usage = d.usage;
        nvmtl_tex_made(t);
        nvlog("newTextureWithDescriptor: %lux%lu DEPTH32F type %lu layers %u mips %u -> %p", (unsigned long)d.width, (unsigned long)d.height, (unsigned long)d.textureType, t->_i.layers, t->_i.mips, (__bridge void *)t);
        nvmtl_texture_desc_swizzle(t, d);
        return t;
    }
    if (nvmtl_y422_is_format((uint32_t)d.pixelFormat)) return nvmtl_make_y422_texture(d, t);
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt(d.pixelFormat, &vkf, &bpp, &a8)) return nil;
    int wantStex = nvmtl_usage_wants_storage((uint64_t)d.usage);
    const BOOL canPoolC = (d.storageMode == MTLStorageModePrivate && (d.textureType == MTLTextureType2D || (d.textureType == MTLTextureType2DMultisample && d.sampleCount > 1))
                           && (d.arrayLength <= 1) && (d.depth <= 1)
                           && !a8 && (d.usage & MTLTextureUsageRenderTarget)
                           && d.width >= 64 && d.height >= 64 && d.width <= 4096 && d.height <= 4096);
    if (d.textureType == MTLTextureType2DMultisample || d.textureType == MTLTextureType2DMultisampleArray) {
        if (d.mipmapLevelCount != 1 || d.depth != 1) { nvlog("newTextureWithDescriptor: invalid multisample color descriptor"); return nil; }
        if (nvmtl_usage_shader_writes(d.usage)) { static _Atomic unsigned long msw; const unsigned long k = atomic_fetch_add(&msw, 1) + 1;
            if (!(k & (k - 1))) nvlog("newTextureWithDescriptor: %lu multisample texture(s) asked for shader writes - created like Apple (M1/D300 create them); no storage view", k); }
        if (canPoolC && nvmtl_vk_rt_pool_take((uint32_t)d.width, (uint32_t)d.height, 1, (uint32_t)d.sampleCount, vkf, 0, 0, 0, 0, &t->_i) == 0) { t->_rtPoolable = YES; t->_rtFresh = YES; nvmtl_rt_taken(t, YES); }
        else if (nvmtl_vk_image_create_ms_full((uint32_t)d.width, (uint32_t)d.height, vkf, bpp, a8, (uint32_t)d.sampleCount, (uint32_t)d.textureType, (uint32_t)d.arrayLength, &t->_i)) { nvmtl_alloc_failed("newTextureWithDescriptor"); nvlog("newTextureWithDescriptor: FAILED (multisample)"); return nil; }
        else if (canPoolC) { t->_rtPoolable = YES; nvmtl_rt_taken(t, NO); }
    } else if (canPoolC && nvmtl_vk_rt_pool_take((uint32_t)d.width, (uint32_t)d.height, (uint32_t)MAX(d.mipmapLevelCount, 1), 1, vkf, 0, wantStex, 0, 0, &t->_i) == 0) {
        t->_rtPoolable = YES; t->_rtFresh = YES; nvmtl_rt_taken(t, YES);
    } else {
        const uint32_t type = (uint32_t)d.textureType, mips = (uint32_t)d.mipmapLevelCount;
        const uint32_t layers = nvmtl_vk_layers_for_desc(type, (uint32_t)d.arrayLength, (uint32_t)d.depth);
        int made = 0;
        // Native alpha preserves the logical alpha of both opaque border colors.
        if (a8 && d.usage == MTLTextureUsageShaderRead && nvmtl_vk_sampled_a8(mips > 1))
            made = !nvmtl_vk_image_create_typed((uint32_t)d.width, (uint32_t)d.height, VK_FORMAT_A8_UNORM_KHR, bpp, 0, mips, 0, type, layers, &t->_i);
        if (!made && nvmtl_vk_image_create_typed((uint32_t)d.width, (uint32_t)d.height, vkf, bpp, a8, mips, wantStex, type, layers, &t->_i)) {
            nvmtl_alloc_failed("newTextureWithDescriptor"); nvlog("newTextureWithDescriptor: FAILED"); return nil; }
        if (canPoolC) { t->_rtPoolable = YES; nvmtl_rt_taken(t, NO); }
    }
    nvmtl_alloc_ok();
    t->_q = nvmtl_device_queue();
    t->_stex = t->_i.storage != 0;
    t->_usage = d.usage;
    nvmtl_tex_made(t);
    if (nvmtl_should_warn_shader_write_lost((uint64_t)d.usage, t->_stex ? 1 : 0, (uint32_t)d.textureType, nvmtl_vk_srgb_format(vkf))) {
        static _Atomic unsigned long lost;
        const unsigned long k = atomic_fetch_add(&lost, 1) + 1;
        if (!(k & (k - 1))) nvlog("newTextureWithDescriptor: pixel format %lu asked for shader writes and NVK cannot make it a storage image — shader writes to it will be LOST (%lu texture(s) so far in this process)", (unsigned long)d.pixelFormat, k); }
    nvmtl_texture_desc_swizzle(t, d);
    nvlog("newTextureWithDescriptor: %lux%lu%s -> %p", (unsigned long)d.width, (unsigned long)d.height, t->_stex ? " +storage" : "", (__bridge void *)t); return t; }

typedef struct { uint32_t magic, seed, gen; } nvmtl_vram_tag;
#define NVMTL_VRAM_MAGIC 0x564d5634u
static unsigned long long g_surf_vram, g_surf_private, g_surfin_skip, g_surfin_copy;
static CFStringRef nvmtl_vram_tag_key(NSUInteger plane) { return CFStringCreateWithFormat(NULL, NULL, CFSTR("NVMTLVramAt:p%lu"), (unsigned long)plane); }
static int nvmtl_vram_tag_current(IOSurfaceRef surf, NSUInteger plane, uint32_t seed)
{
    CFStringRef k = nvmtl_vram_tag_key(plane); CFTypeRef v = IOSurfaceCopyValue(surf, k); CFRelease(k);
    nvmtl_vram_tag t = { 0, 0, 0 };
    int ok = v && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)v) == (CFIndex)sizeof t;
    if (ok) memcpy(&t, CFDataGetBytePtr((CFDataRef)v), sizeof t);
    if (v) CFRelease(v);
    return ok && t.magic == NVMTL_VRAM_MAGIC && t.seed == seed;
}
static uint32_t nvmtl_vram_gen(IOSurfaceRef surf, NSUInteger plane)
{
    CFStringRef k = nvmtl_vram_tag_key(plane); CFTypeRef v = IOSurfaceCopyValue(surf, k); CFRelease(k);
    nvmtl_vram_tag t = { 0, 0, 0 };
    if (v && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)v) == (CFIndex)sizeof t) memcpy(&t, CFDataGetBytePtr((CFDataRef)v), sizeof t);
    if (v) CFRelease(v);
    return t.magic == NVMTL_VRAM_MAGIC ? t.gen : 0;
}
static void nvmtl_vram_tag_write(IOSurfaceRef surf, NSUInteger plane, uint32_t seed, uint32_t gen)
{
    nvmtl_vram_tag t = { NVMTL_VRAM_MAGIC, seed, gen };
    CFDataRef dd = CFDataCreate(NULL, (const UInt8 *)&t, sizeof t); CFStringRef k = nvmtl_vram_tag_key(plane);
    IOSurfaceSetValue(surf, k, dd); CFRelease(k); CFRelease(dd);
}
static uint32_t nvmtl_vram_tag_bump(IOSurfaceRef surf, NSUInteger plane, uint32_t seed)
{
    const uint32_t g = nvmtl_vram_gen(surf, plane) + 1; nvmtl_vram_tag_write(surf, plane, seed, g); return g;
}
static void nvmtl_vram_tag_set(IOSurfaceRef surf, NSUInteger plane, uint32_t seed)
{
    nvmtl_vram_tag t = { NVMTL_VRAM_MAGIC, seed, nvmtl_vram_gen(surf, plane) };
    CFDataRef d = CFDataCreate(NULL, (const UInt8 *)&t, sizeof t); CFStringRef k = nvmtl_vram_tag_key(plane);
    IOSurfaceSetValue(surf, k, d); CFRelease(k); CFRelease(d);
}
static int nvmtl_ws_want_tiled_scaled(IOSurfaceRef surf, NSUInteger plane, uint32_t w, uint32_t h, uint32_t bpp)
{
    static int is_ws = -1;
    if (is_ws < 0) is_ws = (getprogname() && !strcmp(getprogname(), "WindowServer") && nvmtl_vk_vendor() == 0x8086 && !getenv("NVMTL_NO_SCALED_TILED_RT")) ? 1 : 0;
    if (!is_ws || !surf || plane != 0 || bpp != 4 || IOSurfaceGetPlaneCount(surf) > 1 || w < 640 || h < 480) return 0;
    uint64_t info = 0;
    if (nvmtl_vk_scale_ctl(0, 0, &info) != 0) return 0;
    const uint32_t nw = (uint32_t)((info >> 48) & 0xffffu), nh = (uint32_t)((info >> 32) & 0xffffu);
    const uint32_t sw = (uint32_t)((info >> 16) & 0xffffu), sh = (uint32_t)(info & 0xffffu);
    if (!nw || !nh || !sw || !sh || (sw == nw && sh == nh)) return 0;
    return (w == sw && h == sh) ? 1 : 0;
}
static int nvmtl_surface_image_create(NVMTLTexture *t, IOSurfaceRef surf, NSUInteger plane, uint32_t w, uint32_t h,
                                      uint32_t vkf, uint32_t bpp, int a8, int stex, IOSurfaceRef siblingComp, NVMTLHostBufCache *hostCache)
{
    if (surf && plane == 0 && IOSurfaceGetPlaneCount(surf) <= 1 && nvmtl_vk_surface_share_on()) {
        size_t row = IOSurfaceGetBytesPerRow(surf), sh = IOSurfaceGetHeight(surf);
        if ((size_t)w * (bpp ? bpp : 4) <= row && h <= sh && row % 32 == 0) {
            nvk_buffer vb;
            if (!nvmtl_vk_surface_vram(IOSurfaceGetID(surf), 0, row * h, &vb)) {
                if (!nvmtl_vk_image_create_buffer_alias(w, h, vkf, bpp, a8, stex, 1, &vb, 0, row, &t->_i)) {
                    t->_vramBuf = vb; t->_vramOn = YES; g_surf_vram++;
                    uint32_t seed = IOSurfaceGetSeed(surf);
                    int current = nvmtl_vram_tag_current(surf, 0, seed);
                    if (current) { t->_surfSeed = seed; t->_surfSynced = YES; }
                    static unsigned n; if (n++ < 8 || n % 2000 == 0)
                        nvlog("item 7: surface %u %ux%u pitch %zu -> the family's VRAM%s (vram %llu, private %llu)", (unsigned)IOSurfaceGetID(surf),
                              w, h, row, current ? ", already current (no upload)" : "", g_surf_vram, g_surf_private);
                    return 0;
                }
                nvmtl_vk_buffer_destroy(&vb);
            }
        }
    }
    // <wtl>
    // Intel/AMD: the image is laid over the surface's own pages (explicit linear layout, the surface's bytesPerRow), so
    // what the GPU draws is in the surface when the command buffer completes, and CPU writes need no upload (I-108).
    // A plane of a multi-plane surface (video: NV12/P010, 4K wallpapers and players) is laid over its own part of the
    // same pages, at the plane's offset and bytesPerRow; copying a 4K frame in and out on the CPU every frame kept
    // WindowServer at 200%. NVMTL_NO_PLANE_ALIAS=1 keeps those planes on private images.
    // <xescale> When WindowServer composites into an active scaled HiDPI surface (e.g. 3456x2160 or 3840x2400),
    // Pipe A scans out the 2560x1600 companion IOSurface rather than this surface's host pages. Backing this surface
    // with VK_IMAGE_TILING_OPTIMAL (Intel Tile4 + lossless Flat-CCS compression) cuts ROP/blend bandwidth by 2.5-4x!
    // Pre-import the surface's host pages as a buffer so non-swapchain targets (ScreenCaptureKit / replayd screenshot
    // IOSurfaces, which are shared cross-process) can receive a zero-CPU-copy vkCmdCopyImageToBuffer on demand!
    if (nvmtl_ws_want_tiled_scaled(surf, plane, w, h, bpp ? bpp : 4)) {
        int wantSt = stex || nvmtl_vk_format_is_storage(vkf);
        if (!nvmtl_vk_image_create_typed(w, h, vkf, bpp, a8, 1, wantSt, 2u, 1u, &t->_i)) {
            t->_xescaleTiled = YES; nvmtl_tex_made(t);
            t->_surfSeed = IOSurfaceGetSeed(surf);
            t->_surfSynced = YES;
            const size_t row = IOSurfaceGetBytesPerRow(surf), sh = IOSurfaceGetHeight(surf);
            void *base = IOSurfaceGetBaseAddress(surf);
            if (!base && IOSurfaceLock(surf, kIOSurfaceLockAvoidSync, NULL) == kIOReturnSuccess) {
                base = IOSurfaceGetBaseAddress(surf);
                IOSurfaceUnlock(surf, kIOSurfaceLockAvoidSync, NULL);
            }
            if (base && row >= (size_t)w * 4u && (row & 3u) == 0 && sh >= h
                && !nvmtl_vk_surface_host_import(base, IOSurfaceGetAllocSize(surf), &t->_hostBuf)) {
                t->_hostState = 1;
            }
            nvlog("xescale: WindowServer scaled target %u (%ux%u) -> Tile4 + CCS optimal render target (hostBuf=%d)",
                  (unsigned)IOSurfaceGetID(surf), w, h, (int)t->_hostState);
            return 0;
        }
    }
    const int multi = surf && IOSurfaceGetPlaneCount(surf) > 1;
    if (surf && (multi ? !getenv("NVMTL_NO_PLANE_ALIAS") : plane == 0) && nvmtl_vk_surface_host_on()) {
        const uint32_t pi = (uint32_t)plane;
        size_t row = multi ? IOSurfaceGetBytesPerRowOfPlane(surf, pi) : IOSurfaceGetBytesPerRow(surf);
        size_t sh = multi ? IOSurfaceGetHeightOfPlane(surf, pi) : IOSurfaceGetHeight(surf);
        uintptr_t base = (uintptr_t)IOSurfaceGetBaseAddress(surf);
        uintptr_t pbase = multi ? (uintptr_t)IOSurfaceGetBaseAddressOfPlane(surf, pi) : base;
        if (!base && IOSurfaceLock(surf, kIOSurfaceLockAvoidSync, NULL) == kIOReturnSuccess) {
            base = (uintptr_t)IOSurfaceGetBaseAddress(surf);
            pbase = multi ? (uintptr_t)IOSurfaceGetBaseAddressOfPlane(surf, pi) : base;
            IOSurfaceUnlock(surf, kIOSurfaceLockAvoidSync, NULL);
        }
        const size_t off = (base && pbase >= base) ? (size_t)(pbase - base) : (size_t)-1;
        const size_t allocSize = IOSurfaceGetAllocSize(surf);
        const uint32_t surfSid = (uint32_t)IOSurfaceGetID(surf);
        if (off != (size_t)-1 && (size_t)w * (bpp ? bpp : 4) <= row && h <= sh
            && (nvmtl_vk_vendor() != 0x10de || row % 32 == 0)) {
            /* Share one host-imported VkBuffer/VkDeviceMemory across all planes of a multi-plane
             * IOSurface (NV12/P010) to halve i915_gem_create_userptr ioctls, wired userptr pages,
             * and i915 execbuf2 BO list entries in WindowServer & WebKit.GPU (r50). */
            NVMTLHostBuf *hb = (hostCache && surfSid != 0u) ? [hostCache lookupSid:surfSid] : nil;
            if (hb && (hb->_base != base || hb->_alloc != allocSize || !hb->_buf.buf || !hb->_buf.mem))
                hb = nil;
            BOOL freshlyImported = NO;
            if (!hb) {
                nvk_buffer tmpBuf;
                if (!nvmtl_vk_surface_host_import((void *)base, allocSize, &tmpBuf)) {
                    hb = [NVMTLHostBuf new];
                    hb->_buf = tmpBuf;
                    hb->_base = base;
                    hb->_alloc = allocSize;
                    hb->_sid = surfSid;
                    freshlyImported = YES;
                }
            }
            if (hb) {
                if (!nvmtl_vk_image_create_buffer_alias(w, h, vkf, bpp, a8, stex, 1, &hb->_buf, off, row, &t->_i)) {
                    if (freshlyImported && hostCache && surfSid != 0u)
                        [hostCache setHostBuf:hb forSid:surfSid];
                    t->_hostBufOwner = hb;
                    t->_hostBuf = hb->_buf;
                    t->_hostState = 1; t->_hostImg = YES; t->_surfSeed = IOSurfaceGetSeed(surf); t->_surfSynced = YES;
                    static unsigned n; if (n++ < 8 || n % 2000 == 0)
                        nvlog("surface %u %ux%u plane %u at +%zu pitch %zu -> an image in the surface's own pages (%s)",
                              (unsigned)surfSid, w, h, pi, off, row, freshlyImported ? "new host BO" : "shared host BO");
                    return 0;
                }
                hb = nil; /* ARC releases freshlyImported NVMTLHostBuf -> nvmtl_vk_buffer_destroy; leaves shared BO intact */
            }
        } else if (multi) {
            static unsigned n; if (n++ < 8)
                nvlog("surface %u plane %u %ux%u: not laid over its pages (offset %zd, row %zu, plane height %zu)",
                      (unsigned)surfSid, pi, w, h, (ssize_t)off, row, sh);
        }
        static int is_ws_intel = -1;
        if (is_ws_intel < 0) is_ws_intel = (getprogname() && !strcmp(getprogname(), "WindowServer") && nvmtl_vk_vendor() == 0x8086) ? 1 : 0;
        if (!base && is_ws_intel && !multi && plane == 0 && (bpp ? bpp : 4) == 4 && w >= 640 && h >= 480) {
            uint64_t info = 0;
            if (nvmtl_vk_scale_ctl(0, 0, &info) == 0) {
                const uint32_t nw = (uint32_t)((info >> 48) & 0xffffu), nh = (uint32_t)((info >> 32) & 0xffffu);
                const uint32_t srcSid = (uint32_t)IOSurfaceGetID(surf);
                const BOOL panel = nw && nh && w == nw && h == nh;
                /* The HDMI output copies pixels on the CPU and cannot read a protected surface: it needs the companion too. */
                if (srcSid && (panel || (IOSurfaceGetPixelFormat(surf) == 0x42475241u && nvmtl_ws_query_hdmi_online()))) {
                    static int no_native_tiled = -1;
                    if (no_native_tiled < 0) {
                        const char *e = getenv("NVMTL_NO_NATIVE_TILED_RT");
                        no_native_tiled = (e && *e && e[0] != '0') ? 1 : 0;
                    }
                    if (panel && !no_native_tiled) {
                        int wantSt = stex || nvmtl_vk_format_is_storage(vkf);
                        if (!nvmtl_vk_image_create_typed(w, h, vkf, 4, a8, 1, wantSt, 2u, 1u, &t->_i)) {
                            t->_xescaleTiled = YES; nvmtl_tex_made(t);
                            t->_surfSeed = IOSurfaceGetSeed(surf);
                            t->_surfSynced = YES;
                            nvlog("xescale: WindowServer native protected scanout surface %u (%ux%u) -> Tile4 + CCS optimal render target",
                                  srcSid, w, h);
                            return 0;
                        }
                    }
                    const size_t crow = ((size_t)w * 4u + 63u) & ~(size_t)63u;
                    const size_t calloc_sz = (crow * (size_t)h + 4095u) & ~(size_t)4095u;
                    IOSurfaceRef cs = siblingComp ? (IOSurfaceRef)CFRetain(siblingComp) : IOSurfaceCreate((__bridge CFDictionaryRef)@{
                        (__bridge NSString *)kIOSurfaceWidth: @(w),
                        (__bridge NSString *)kIOSurfaceHeight: @(h),
                        (__bridge NSString *)kIOSurfaceBytesPerElement: @4,
                        (__bridge NSString *)kIOSurfaceBytesPerRow: @(crow),
                        (__bridge NSString *)kIOSurfaceAllocSize: @(calloc_sz),
                        (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241u)
                    });
                    if (cs) {
                        void *cbase = IOSurfaceGetBaseAddress(cs);
                        if (!cbase && IOSurfaceLock(cs, kIOSurfaceLockAvoidSync, NULL) == kIOReturnSuccess) {
                            cbase = IOSurfaceGetBaseAddress(cs);
                            IOSurfaceUnlock(cs, kIOSurfaceLockAvoidSync, NULL);
                        }
                        if (cbase && !nvmtl_vk_surface_host_import(cbase, IOSurfaceGetAllocSize(cs), &t->_hostBuf)) {
                            if (!nvmtl_vk_image_create_buffer_alias(w, h, vkf, 4, a8, stex, 1, &t->_hostBuf, 0, crow, &t->_i)) {
                                const uint32_t dstSid = (uint32_t)IOSurfaceGetID(cs);
                                uint64_t regOut = 1;
                                if (dstSid && (siblingComp || (nvmtl_vk_scale_ctl(srcSid, dstSid, &regOut) == 0 && regOut == 0))) {
                                    t->_wsCompSurf = cs;
                                    t->_wsCompSid = siblingComp ? 0 : srcSid;
                                    t->_hostState = 1;
                                    t->_hostImg = YES;
                                    t->_surfSeed = IOSurfaceGetSeed(surf);
                                    t->_surfSynced = YES;
                                    nvlog("xescale: WindowServer protected scanout surface %u (%ux%u) -> zero-copy companion %u",
                                          srcSid, w, h, dstSid);
                                    return 0;
                                }
                                nvmtl_vk_image_destroy(&t->_i);
                            }
                            nvmtl_vk_buffer_destroy(&t->_hostBuf);
                            t->_hostState = 0;
                        }
                        CFRelease(cs);
                    }
                }
            }
        }
    }
    // </wtl>
    g_surf_private++;
    // A private image stands for the whole surface: wrappers that read it and wrappers that write it must share ONE image
    // (nvmtlNewSurfaceTexture caches it), or what one writes the other never sees. So it is made writable whenever the
    // format can be, whatever the first wrapper asked for.
    if (!stex && nvmtl_vk_format_is_storage(vkf)) stex = 1;
    if (surf) {
        const size_t prow = IOSurfaceGetBytesPerRow(surf), pplanes = IOSurfaceGetPlaneCount(surf);
        nvlog("item 7: surface %u %ux%u plane %lu -> a private image, copied in and out (%s; row %zu bytes, %zu plane(s))",
              (unsigned)IOSurfaceGetID(surf), w, h, (unsigned long)plane,
              (plane != 0 || pplanes > 1) ? "more than one plane" : ((size_t)w * (bpp ? bpp : 4) > prow || h > IOSurfaceGetHeight(surf)) ? "image larger than the surface"
              : (prow % 32) ? "the row is not a multiple of 32 bytes" : "the family VRAM could not be used", prow, pplanes);
    }
    return nvmtl_vk_image_create_typed(w, h, vkf, bpp, a8, 1, stex, 2u, 1u, &t->_i);
}

// <surfpin> O(1) intrusive doubly-linked LRU pin list protected by g_surf_cache_lock (r56).
// Eliminates O(N) NSMutableArray scans/shifts on 192..320 pinned surfaces and defers texture
// deallocation (vkDestroyImage / CFRelease) outside g_surf_cache_lock.
static os_unfair_lock g_surf_cache_lock = OS_UNFAIR_LOCK_INIT;
static NVMTLTexture *__unsafe_unretained g_surf_pin_head; /* oldest (LRU) */
static NVMTLTexture *__unsafe_unretained g_surf_pin_tail; /* newest (MRU) */
static NSUInteger g_surf_pin_count;
static size_t g_surf_pin_bytes;
static int nvmtl_surfpin_on(void) {
#if NVMTL_RELEASE
    return 1;
#else
    static _Atomic uint64_t chk; static _Atomic int on = 1;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), last = atomic_load(&chk);
    if (now - last > 1000000000ull && atomic_compare_exchange_strong(&chk, &(uint64_t){last}, now))
        atomic_store(&on, access("/Library/GPUBundles/nosurfpin", F_OK) != 0);
    return atomic_load(&on);
#endif
}
static size_t nvmtl_surf_pin_charge_bytes(NVMTLTexture *t) {
    if (!t || !t->_surf) return 0;
    if (IOSurfaceGetPlaneCount(t->_surf) > 1) {
        const uint32_t pi = (uint32_t)t->_plane;
        const size_t bpr = IOSurfaceGetBytesPerRowOfPlane(t->_surf, pi);
        const size_t ph  = IOSurfaceGetHeightOfPlane(t->_surf, pi);
        if (bpr && ph) return bpr * ph;
    }
    return IOSurfaceGetAllocSize(t->_surf);
}
static void nvmtl_surf_pin_limits(NSUInteger *maxCount, size_t *maxBytes) {
    static dispatch_once_t once;
    static NSUInteger sCount = 48;
    static size_t sBytes = (128u << 20);
    dispatch_once(&once, ^{
        size_t c = 0, b = 0;
        nvmtl_calc_surf_pin_limits_v2(getprogname(), &c, &b);
        sCount = (NSUInteger)c;
        sBytes = b;
    });
    *maxCount = sCount; *maxBytes = sBytes;
}
static inline void nvmtl_fill_iosurf_sig(IOSurfaceRef s, nvmtl_iosurf_sig *out) {
    out->sid = (uint32_t)IOSurfaceGetID(s);
    out->pixfmt = (uint32_t)IOSurfaceGetPixelFormat(s);
    out->plane_count = (uint32_t)IOSurfaceGetPlaneCount(s);
    out->alloc_size = IOSurfaceGetAllocSize(s);
    out->width = IOSurfaceGetWidth(s);
    out->height = IOSurfaceGetHeight(s);
    out->bytes_per_row = IOSurfaceGetBytesPerRow(s);
    out->base_addr = (uintptr_t)IOSurfaceGetBaseAddress(s);
}
static BOOL nvmtl_same_iosurface_tex(NVMTLTexture *backing, IOSurfaceRef b) {
    if (!backing) return NO;
    IOSurfaceRef a = backing->_surf;
    if (a == b) return a != NULL;
    if (!a || !b) return NO;
    nvmtl_iosurf_sig sa;
    if (backing->_surfSigValid) sa = backing->_surfSig;
    else nvmtl_fill_iosurf_sig(a, &sa);
    nvmtl_iosurf_sig sb;
    nvmtl_fill_iosurf_sig(b, &sb);
    if (!nvmtl_iosurf_sig_equal(&sa, &sb)) return NO;
    if (sa.plane_count > 1) {
        for (size_t p = 0; p < (size_t)sa.plane_count; p++) {
            if (IOSurfaceGetWidthOfPlane(a, p) != IOSurfaceGetWidthOfPlane(b, p) ||
                IOSurfaceGetHeightOfPlane(a, p) != IOSurfaceGetHeightOfPlane(b, p) ||
                IOSurfaceGetBytesPerRowOfPlane(a, p) != IOSurfaceGetBytesPerRowOfPlane(b, p) ||
                IOSurfaceGetBaseAddressOfPlane(a, p) != IOSurfaceGetBaseAddressOfPlane(b, p))
                return NO;
        }
    }
    return YES;
}
static inline void nvmtl_surf_pin_unlink_into(NVMTLTexture *t, NSMutableArray *evicted) {
    if (!t || !t->_pinInList) return;
    NVMTLTexture *__unsafe_unretained prev = (__bridge NVMTLTexture *)t->_pinPrev;
    NVMTLTexture *__unsafe_unretained next = (__bridge NVMTLTexture *)t->_pinNext;
    if (prev) prev->_pinNext = t->_pinNext;
    else g_surf_pin_head = next;
    if (next) next->_pinPrev = t->_pinPrev;
    else g_surf_pin_tail = prev;
    t->_pinPrev = NULL;
    t->_pinNext = NULL;
    t->_pinInList = 0u;
    if (g_surf_pin_count > 0) g_surf_pin_count--;
    const size_t sub = nvmtl_surf_pin_charge_bytes(t);
    g_surf_pin_bytes = (g_surf_pin_bytes >= sub) ? (g_surf_pin_bytes - sub) : 0;
    NVMTLTexture *owned = (NVMTLTexture *)CFBridgingRelease((__bridge void *)t);
    if (evicted && owned) [evicted addObject:owned];
}
static inline void nvmtl_surf_pin_append(NVMTLTexture *t) {
    t->_pinPrev = (__bridge void *)g_surf_pin_tail;
    t->_pinNext = NULL;
    if (g_surf_pin_tail) g_surf_pin_tail->_pinNext = (__bridge void *)t;
    else g_surf_pin_head = t;
    g_surf_pin_tail = t;
    t->_pinInList = 1u;
    (void)CFBridgingRetain(t);
    g_surf_pin_count++;
    g_surf_pin_bytes += nvmtl_surf_pin_charge_bytes(t);
}
/* A companion holds the only copy of its picture: keep it while WindowServer still holds the surface it stands for. */
static BOOL nvmtl_surf_pin_scanout(NVMTLTexture *t) {
    return t->_wsScanoutPinned || (t->_wsCompSurf && t->_surf && (IOSurfaceIsInUse(t->_surf) || CFGetRetainCount(t->_surf) > 1));
}
static void nvmtl_surf_pin(NVMTLTexture *t, NSMutableArray *evicted) {
    if (!t || !t->_surf || !nvmtl_surfpin_on()) return;
    const uint64_t nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    t->_pinLastUseNs = nowNs;
    if (t->_pinInList) {
        if (t != g_surf_pin_tail) {
            /* O(1) promote to MRU tail without releasing/re-retaining */
            NVMTLTexture *__unsafe_unretained prev = (__bridge NVMTLTexture *)t->_pinPrev;
            NVMTLTexture *__unsafe_unretained next = (__bridge NVMTLTexture *)t->_pinNext;
            if (prev) prev->_pinNext = t->_pinNext;
            else g_surf_pin_head = next;
            if (next) next->_pinPrev = t->_pinPrev;
            t->_pinPrev = (__bridge void *)g_surf_pin_tail;
            t->_pinNext = NULL;
            if (g_surf_pin_tail) g_surf_pin_tail->_pinNext = (__bridge void *)t;
            else g_surf_pin_head = t;
            g_surf_pin_tail = t;
        }
        return;
    }
    const uint32_t tSid = t->_surfSid ? t->_surfSid : (uint32_t)IOSurfaceGetID(t->_surf);
    if (tSid != 0u) {
        NVMTLTexture *__unsafe_unretained cur = g_surf_pin_head;
        while (cur) {
            NVMTLTexture *__unsafe_unretained nxt = (__bridge NVMTLTexture *)cur->_pinNext;
            const uint32_t cSid = cur->_surfSid ? cur->_surfSid : (cur->_surf ? (uint32_t)IOSurfaceGetID(cur->_surf) : 0u);
            if (cSid == tSid && cur->_plane == t->_plane && cur->_stex == t->_stex) {
                nvmtl_surf_pin_unlink_into(cur, evicted);
            }
            cur = nxt;
        }
    }
    nvmtl_surf_pin_append(t);
    /* Reap stale (>10s idle) unused multi-plane video surfaces when above 256 MiB (throttled 2s, r53). */
    static uint64_t g_surf_pin_last_reap_ns;
    if (g_surf_pin_bytes > (256u << 20) && g_surf_pin_count > 1 &&
        (nowNs < g_surf_pin_last_reap_ns || (nowNs - g_surf_pin_last_reap_ns) >= 2000000000ull)) {
        g_surf_pin_last_reap_ns = nowNs;
        NVMTLTexture *__unsafe_unretained cur = g_surf_pin_head;
        while (cur && cur != g_surf_pin_tail) {
            NVMTLTexture *__unsafe_unretained nxt = (__bridge NVMTLTexture *)cur->_pinNext;
            const size_t pc = cur->_surf ? IOSurfaceGetPlaneCount(cur->_surf) : 0u;
            const CFIndex rcCap = (CFIndex)(pc > 1u ? pc : 1u);
            if (!cur->_wsScanoutPinned && cur->_surf && pc > 1u &&
                __atomic_load_n(&cur->_resRefs, __ATOMIC_ACQUIRE) == 0 &&
                nowNs > cur->_pinLastUseNs && (nowNs - cur->_pinLastUseNs) > 10000000000ull &&
                !IOSurfaceIsInUse(cur->_surf) && CFGetRetainCount(cur->_surf) <= rcCap) {
                nvmtl_surf_pin_unlink_into(cur, evicted);
            }
            cur = nxt;
        }
    }
    NSUInteger maxC = 64; size_t maxB = (256u << 20);
    nvmtl_surf_pin_limits(&maxC, &maxB);
    while (g_surf_pin_count > 1 && (g_surf_pin_count > maxC || g_surf_pin_bytes > maxB)) {
        NVMTLTexture *__unsafe_unretained victim = nil;
        const NSUInteger scanLimit = MIN(MAX(g_surf_pin_count / 4, (NSUInteger)1), (NSUInteger)8);
        NVMTLTexture *__unsafe_unretained cur = g_surf_pin_head;
        for (NSUInteger j = 0; cur && j < scanLimit; j++, cur = (__bridge NVMTLTexture *)cur->_pinNext) {
            if (nvmtl_surf_pin_scanout(cur) || __atomic_load_n(&cur->_resRefs, __ATOMIC_ACQUIRE) > 0) continue;
            if (!victim) victim = cur;
            const size_t pc = cur->_surf ? IOSurfaceGetPlaneCount(cur->_surf) : 0u;
            const CFIndex rcCap = (CFIndex)(pc > 1u ? pc : 1u);
            const BOOL multiPlane = pc > 1u;
            const BOOL recentlyUsedVideo = multiPlane && nowNs >= cur->_pinLastUseNs &&
                                           (nowNs - cur->_pinLastUseNs) <= 4000000000ull;
            if (cur->_surf && !recentlyUsedVideo &&
                !IOSurfaceIsInUse(cur->_surf) && CFGetRetainCount(cur->_surf) <= rcCap) {
                victim = cur;
                break;
            }
        }
        if (!victim) {
            /* All scanned LRU entries are pinned scanout or in-flight on GPU; stop evicting rather than
             * disturbing an in-flight GPU surface. */
            NVMTLTexture *__unsafe_unretained scan = g_surf_pin_head;
            while (scan && scan != g_surf_pin_tail) {
                if (!nvmtl_surf_pin_scanout(scan) && __atomic_load_n(&scan->_resRefs, __ATOMIC_ACQUIRE) == 0) {
                    victim = scan;
                    break;
                }
                scan = (__bridge NVMTLTexture *)scan->_pinNext;
            }
            if (!victim) break;
        }
        nvmtl_surf_pin_unlink_into(victim, evicted);
    }
    static unsigned n; if (n++ < 8 || n % 2000 == 0)
        nvlog("surface pin: %lu backings held, %zu MB", (unsigned long)g_surf_pin_count, g_surf_pin_bytes >> 20);
}
static void nvmtl_surf_pin_sweep_companions(NSMutableArray *evicted) {
    if (g_surf_pin_count <= 8) return;
    NSUInteger toCheck = g_surf_pin_count - 8;
    NVMTLTexture *__unsafe_unretained cur = g_surf_pin_head;
    while (cur && toCheck-- > 0) {
        NVMTLTexture *__unsafe_unretained nxt = (__bridge NVMTLTexture *)cur->_pinNext;
        if (!cur->_wsScanoutPinned && __atomic_load_n(&cur->_resRefs, __ATOMIC_ACQUIRE) == 0 &&
            (cur->_wsCompSurf || cur->_xescaleTiled) &&
            cur->_surf && !IOSurfaceIsInUse(cur->_surf) && CFGetRetainCount(cur->_surf) <= 1) {
            nvmtl_surf_pin_unlink_into(cur, evicted);
        }
        cur = nxt;
    }
}
static char nvmtl_surface_cache_key;
static char nvmtl_surface_host_cache_key;
static __weak id g_nvmtl_surf_cache_dev;
static NVMTLSurfCache *g_nvmtl_surf_cache_fast;
static NVMTLHostBufCache *g_nvmtl_host_cache_fast;
static _Atomic uint64_t g_nvmtl_ws_surf_gen;
static _Atomic uint64_t g_surf_pin_purged_entries;
static _Atomic uint64_t g_surf_pin_purged_bytes;
static _Atomic int g_surf_pin_idle_armed;
static dispatch_queue_t g_nvmtl_mempressure_q;
static dispatch_source_t g_nvmtl_mempressure_src;
static int g_nvmtl_display_notify_tok = -1;

/* Purge inactive non-in-flight IOSurface backings from g_surf_pin and compact weak
 * NVMTLSurfCache / NVMTLHostBufCache tables on memory pressure, display sleep, or idle (r57).
 * Textures are ALWAYS released outside g_surf_cache_lock; entries with _resRefs > 0 or
 * _wsScanoutPinned are strictly preserved so in-flight GPU work and scanout never UAF. */
static NSUInteger nvmtl_surf_pin_purge_ex(int level, size_t *outRemBytes, uint64_t *outMinRemNs) {
    const int isWs = (getprogname() && !strcmp(getprogname(), "WindowServer")) ? 1 : 0;
    NSUInteger maxC = 48;
    size_t maxB = (128u << 20);
    nvmtl_surf_pin_limits(&maxC, &maxB);
    size_t targetC = maxC, targetB = maxB;
    nvmtl_surf_pin_purge_target_ex(level, isWs, (size_t)maxC, maxB, &targetC, &targetB);

    NSMutableArray *evicted = [NSMutableArray new];
    NVMTLSurfCache *cache = nil;
    NVMTLHostBufCache *hostCache = nil;
    size_t freedBytes = 0;
    size_t remBytes = 0;
    uint64_t minRemNs = UINT64_MAX;
    const uint64_t nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);

    os_unfair_lock_lock(&g_surf_cache_lock);
    const int maxPass = (level == NVMTL_PIN_PURGE_WARN) ? 2 : 1;
    for (int pass = 0; pass < maxPass; pass++) {
        if (g_surf_pin_count <= targetC && g_surf_pin_bytes <= targetB) break;
        NVMTLTexture *__unsafe_unretained cur = g_surf_pin_head;
        while (cur && (g_surf_pin_count > targetC || g_surf_pin_bytes > targetB)) {
            NVMTLTexture *__unsafe_unretained nxt = (__bridge NVMTLTexture *)cur->_pinNext;
            const int resRefs = __atomic_load_n(&cur->_resRefs, __ATOMIC_ACQUIRE);
            const int wsPinned = nvmtl_surf_pin_scanout(cur) ? 1 : 0;
            const int inUse = cur->_surf ? (IOSurfaceIsInUse(cur->_surf) ? 1 : 0) : 0;
            const long surfRC = cur->_surf ? (long)CFGetRetainCount(cur->_surf) : 0;
            const size_t pc = cur->_surf ? IOSurfaceGetPlaneCount(cur->_surf) : 0u;
            const long rcCap = (long)(pc > 1u ? pc : 1u);
            const uint64_t ageNs = (nowNs >= cur->_pinLastUseNs) ? (nowNs - cur->_pinLastUseNs) : 0ull;
            if (nvmtl_surf_pin_can_purge_entry_ex(level, resRefs, wsPinned, inUse, surfRC, rcCap, ageNs, pass)) {
                freedBytes += nvmtl_surf_pin_charge_bytes(cur);
                nvmtl_surf_pin_unlink_into(cur, evicted);
            } else if (level == NVMTL_PIN_PURGE_IDLE && resRefs == 0 && !wsPinned && !inUse && surfRC <= rcCap &&
                       ageNs < 30000000000ull) {
                const uint64_t rem = 30000000000ull - ageNs;
                if (rem < minRemNs) minRemNs = rem;
            }
            cur = nxt;
        }
    }
    cache = g_nvmtl_surf_cache_fast;
    hostCache = g_nvmtl_host_cache_fast;
    remBytes = g_surf_pin_bytes;
    os_unfair_lock_unlock(&g_surf_cache_lock);

    const NSUInteger evictedCount = evicted.count;
    /* Release evicted NVMTLTextures -> NVMTLHostBuf -> vkDestroyBuffer (GEM_CLOSE) outside lock. */
    [evicted removeAllObjects];

    if (evictedCount > 0 || level == NVMTL_PIN_PURGE_WARN || level == NVMTL_PIN_PURGE_CRITICAL || level == NVMTL_PIN_PURGE_SLEEP) {
        if (cache) {
            os_unfair_lock_lock(&g_surf_cache_lock);
            [cache compactDead];
            remBytes = g_surf_pin_bytes;
            os_unfair_lock_unlock(&g_surf_cache_lock);
        }
        if (hostCache) {
            [hostCache compactDead];
        }
    }
    if (level == NVMTL_PIN_PURGE_IDLE) {
        nvmtl_vk_bpark_drain_all();
        if (!isWs) {
            nvmtl_vk_rt_pool_drain();
            nvmtl_vk_async_stage_pool_drain();
            nvmtl_vk_ring_pool_drain();
        }
        nvmtl_vk_pool_drain_empty();
    } else if (level == NVMTL_PIN_PURGE_WARN) {
        nvmtl_vk_bpark_drain_all();
        if (!isWs) nvmtl_vk_rt_pool_drain();
        nvmtl_vk_async_stage_pool_drain();
        nvmtl_vk_pool_drain_empty();
    } else if (level == NVMTL_PIN_PURGE_CRITICAL || level == NVMTL_PIN_PURGE_SLEEP) {
        nvmtl_vk_bpark_drain_all();
        nvmtl_vk_rt_pool_drain();
        nvmtl_vk_async_stage_pool_drain();
        nvmtl_vk_ring_pool_drain();
        nvmtl_vk_keep_pool_drain();
        nvmtl_vk_pool_drain_empty();
        NVMTLMSLCache *msl = nvmtl_shared_msl_cache_if_init();
        if (msl) [msl clearMemory];
        nvmtl_ram_caches_clear();
        nvmtl_fsc_t *fsc = nvmtl_fsc_global_if_init();
        if (fsc) nvmtl_fsc_unload(fsc);
    }
    if (evictedCount > 0) {
        atomic_fetch_add_explicit(&g_surf_pin_purged_entries, (uint64_t)evictedCount, memory_order_relaxed);
        atomic_fetch_add_explicit(&g_surf_pin_purged_bytes, (uint64_t)freedBytes, memory_order_relaxed);
        nvlog("surface pin purge (level=%d): evicted %lu backing(s) (%zu MB), remaining %zu MB",
              level, (unsigned long)evictedCount, freedBytes >> 20, remBytes >> 20);
    }
    if (outRemBytes) *outRemBytes = remBytes;
    if (outMinRemNs) *outMinRemNs = minRemNs;
    return evictedCount;
}

static NSUInteger nvmtl_surf_pin_purge(int level, size_t *outRemBytes) {
    return nvmtl_surf_pin_purge_ex(level, outRemBytes, NULL);
}

static size_t nvmtl_surf_pin_idle_cap(void) {   // what the idle reaper leaves pinned
    return getprogname() && !strcmp(getprogname(), "WindowServer") ? (128u << 20) : (32u << 20);
}
static void nvmtl_surf_pin_arm_idle_reaper_after(uint64_t delayNs) {
    nvmtl_mempressure_install();
    dispatch_queue_t q = g_nvmtl_mempressure_q;
    if (!q) return;
    int expected = 0;
    if (!atomic_compare_exchange_strong_explicit(&g_surf_pin_idle_armed, &expected, 1,
                                                 memory_order_acq_rel, memory_order_relaxed)) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delayNs), q, ^{
        atomic_store_explicit(&g_surf_pin_idle_armed, 0, memory_order_release);
        size_t remBytes = 0;
        uint64_t minRemNs = UINT64_MAX;
        const NSUInteger nEvicted = nvmtl_surf_pin_purge_ex(NVMTL_PIN_PURGE_IDLE, &remBytes, &minRemNs);
        const uint64_t nextDelay = nvmtl_surf_pin_idle_next_delay_ns_ex(remBytes, nvmtl_surf_pin_idle_cap(), nEvicted, minRemNs);
        if (nextDelay > 0ull) {
            nvmtl_surf_pin_arm_idle_reaper_after(nextDelay);
        }
    });
}

static void nvmtl_surf_pin_arm_idle_reaper(void) {
    nvmtl_surf_pin_arm_idle_reaper_after(30ull * NSEC_PER_SEC);
}

static void nvmtl_mempressure_install(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        dispatch_queue_t q = dispatch_queue_create("com.nullmoth.nvmtl.mempressure", attr);
        if (!q) return;
        g_nvmtl_mempressure_q = q;

        dispatch_source_t src = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
            DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL, q);
        if (src) {
            dispatch_source_set_event_handler(src, ^{
                const unsigned long flags = dispatch_source_get_data(src);
                if (flags & DISPATCH_MEMORYPRESSURE_CRITICAL) {
                    (void)nvmtl_surf_pin_purge(NVMTL_PIN_PURGE_CRITICAL, NULL);
                } else if (flags & DISPATCH_MEMORYPRESSURE_WARN) {
                    (void)nvmtl_surf_pin_purge(NVMTL_PIN_PURGE_WARN, NULL);
                }
            });
            dispatch_resume(src);
            g_nvmtl_mempressure_src = src;
        }

        /* Graceful no-op if strict Seatbelt sandbox denies notifyd (e.g. WebKit.GPU). */
        int tok = -1;
        if (notify_register_dispatch("com.apple.iokit.hid.displayStatus", &tok, q, ^(int t) {
            uint64_t state = 1;
            if (notify_get_state(t, &state) != NOTIFY_STATUS_OK) return;
            if (state == 0) {
                (void)nvmtl_surf_pin_purge(NVMTL_PIN_PURGE_SLEEP, NULL);
            } else {
                nvmtl_ws_on_display_wake();
                nvmtl_vk_on_display_wake();
            }
        }) == NOTIFY_STATUS_OK) {
            g_nvmtl_display_notify_tok = tok;
        }
    });
}

__attribute__((visibility("default")))
void nvmtl_debug_trigger_mempressure(int level) {
    (void)nvmtl_surf_pin_purge(level, NULL);
}

__attribute__((visibility("default")))
void nvmtl_debug_simulate_display_sleep_wake(void) {
    (void)nvmtl_surf_pin_purge(NVMTL_PIN_PURGE_SLEEP, NULL);
    nvmtl_ws_on_display_wake();
    nvmtl_vk_on_display_wake();
}

__attribute__((visibility("default")))
void nvmtl_debug_surf_pin_stats(size_t *out_count, size_t *out_bytes,
                                uint64_t *out_purged_entries, uint64_t *out_purged_bytes,
                                uint32_t *out_host_cap, uint32_t *out_host_used) {
    NVMTLHostBufCache *hc = nil;
    os_unfair_lock_lock(&g_surf_cache_lock);
    if (out_count) *out_count = (size_t)g_surf_pin_count;
    if (out_bytes) *out_bytes = g_surf_pin_bytes;
    hc = g_nvmtl_host_cache_fast;
    os_unfair_lock_unlock(&g_surf_cache_lock);
    if (out_purged_entries) *out_purged_entries = atomic_load_explicit(&g_surf_pin_purged_entries, memory_order_relaxed);
    if (out_purged_bytes) *out_purged_bytes = atomic_load_explicit(&g_surf_pin_purged_bytes, memory_order_relaxed);
    if (out_host_cap || out_host_used) {
        uint32_t cap = 0, used = 0;
        if (hc) [hc statsCap:&cap used:&used];
        if (out_host_cap) *out_host_cap = cap;
        if (out_host_used) *out_host_used = used;
    }
}
static inline id<MTLTexture> nvmtl_wrap_cached_backing(NVMTLTexture *backing, MTLTextureDescriptor *d, NSUInteger plane) {
    const MTLResourceOptions ropt = (MTLResourceOptions)d.cpuCacheMode
        | ((MTLResourceOptions)d.hazardTrackingMode << MTLResourceHazardTrackingModeShift)
        | ((MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift);
    const BOOL fbo = nvmtl_desc_fbo(d);
    const BOOL isDrawable = nvmtl_desc_is_drawable(d);
    if (d.pixelFormat == backing->_fmt && backing->_i.mtl_type == 2
        && (backing->_i.mips ? backing->_i.mips : 1) == 1 && (backing->_i.layers ? backing->_i.layers : 1) == 1) {
        NVMTLTexture *t = [NVMTLTexture new];
        __atomic_fetch_add(&backing->_nviews, 1, __ATOMIC_ACQ_REL);
        t->_ropt = ropt;
        t->_fbo = fbo; t->_noGpuOpt = !d.allowGPUOptimizedContents;
        t->_isDrawable = isDrawable;
        t->_parent = backing;
        t->_viewParent = nil;
        t->_q = backing->_q;
        t->_fmt = d.pixelFormat;
        t->_surf = backing->_surf;
        t->_surfSid = backing->_surfSid;
        t->_plane = plane;
        t->_mips = 1;
        t->_viewType = (uint32_t)MTLTextureType2D;
        t->_viewSlices = 1;
        t->_stex = backing->_stex;
        t->_usage = d.usage;
        nvmtl_texture_desc_swizzle(t, d);
        return t;
    }
    NVMTLTexture *alias = (NVMTLTexture *)[backing newTextureViewWithPixelFormat:d.pixelFormat];
    if (alias) {
        alias->_viewParent = nil; alias->_usage = d.usage; alias->_ropt = ropt; alias->_fbo = fbo; alias->_noGpuOpt = !d.allowGPUOptimizedContents; alias->_isDrawable = isDrawable;
        nvmtl_texture_desc_swizzle(alias, d);
        return alias;
    }
    return nil;
}
- (id<MTLTexture>)nvmtlNewUncachedSurfaceTexture:(MTLTextureDescriptor *)d surface:(IOSurfaceRef)surf plane:(NSUInteger)plane {
    return [self nvmtlNewSurfaceTexture:d surface:surf plane:plane cache:nil hostCache:nil];
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d iosurface:(IOSurfaceRef)surf plane:(NSUInteger)plane {
    NVMTLSurfCache *cache = nil;
    NVMTLHostBufCache *hostCache = nil;
    os_unfair_lock_lock(&g_surf_cache_lock);
    if (g_nvmtl_surf_cache_dev == self && g_nvmtl_surf_cache_fast && g_nvmtl_host_cache_fast) {
        cache = g_nvmtl_surf_cache_fast;
        hostCache = g_nvmtl_host_cache_fast;
    } else {
        cache = objc_getAssociatedObject(self, &nvmtl_surface_cache_key);
        if (!cache) { cache = [NVMTLSurfCache new];
            objc_setAssociatedObject(self, &nvmtl_surface_cache_key, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        hostCache = objc_getAssociatedObject(self, &nvmtl_surface_host_cache_key);
        if (!hostCache) { hostCache = [NVMTLHostBufCache new];
            objc_setAssociatedObject(self, &nvmtl_surface_host_cache_key, hostCache, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        g_nvmtl_surf_cache_dev = self;
        g_nvmtl_surf_cache_fast = cache;
        g_nvmtl_host_cache_fast = hostCache;
    }
    os_unfair_lock_unlock(&g_surf_cache_lock);
    return [self nvmtlNewSurfaceTexture:d surface:surf plane:plane cache:cache hostCache:hostCache];
}
- (id<MTLTexture>)nvmtlNewSurfaceTexture:(MTLTextureDescriptor *)d surface:(IOSurfaceRef)surf plane:(NSUInteger)plane cache:(NVMTLSurfCache *)cache hostCache:(NVMTLHostBufCache *)hostCache {
    if (nvmtl_vk_init()) return nil;
    size_t w = d.width, h = d.height;
    if (!w || !h || w > UINT32_MAX || h > UINT32_MAX) return nil;
    if (surf && plane >= MAX((size_t)1, IOSurfaceGetPlaneCount(surf))) return nil;
    if (nvmtl_y422_is_format((uint32_t)d.pixelFormat)) {   // a video frame: decoded on use
        if (!surf || w != IOSurfaceGetWidthOfPlane(surf, (uint32_t)plane) || h != IOSurfaceGetHeightOfPlane(surf, (uint32_t)plane)) { nvlog("4:2:2 texture over an IOSurface plane: size mismatch or no surface - nil"); return nil; }
        NVMTLTexture *yt = [NVMTLTexture new];
        yt->_ropt = (MTLResourceOptions)d.cpuCacheMode | ((MTLResourceOptions)d.hazardTrackingMode << MTLResourceHazardTrackingModeShift)
                  | ((MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift);
        yt->_fbo = nvmtl_desc_fbo(d); yt->_noGpuOpt = !d.allowGPUOptimizedContents;
        yt->_isDrawable = nvmtl_desc_is_drawable(d);
        yt->_fmt = d.pixelFormat;
        id<MTLTexture> made = nvmtl_make_y422_texture(d, yt);
        if (made) { yt->_y422Surf = (IOSurfaceRef)CFRetain(surf); yt->_y422Plane = plane; }
        return made;
    }
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt(d.pixelFormat, &vkf, &bpp, &a8)) return nil;
    const int wantStex = nvmtl_usage_wants_storage((uint64_t)d.usage);
    const uint32_t sid = surf ? (uint32_t)IOSurfaceGetID(surf) : 0u;
    const nvmtl_surf_cache_key key = nvmtl_surf_cache_key_make(sid, (uint32_t)plane, (uint32_t)w, (uint32_t)h, bpp, a8, wantStex);

    NVMTLTexture *backing = nil;
    IOSurfaceRef sibComp = NULL;
    if (cache && surf && sid != 0u) {
        os_unfair_lock_lock(&g_surf_cache_lock);
        backing = [cache lookupKey:&key];
        if ((!backing || backing->_vramOn || !nvmtl_same_iosurface_tex(backing, surf)) && !wantStex) {
            const nvmtl_surf_cache_key wkey = nvmtl_surf_cache_key_make(sid, (uint32_t)plane, (uint32_t)w, (uint32_t)h, bpp, a8, 1);
            NVMTLTexture *wb = [cache lookupKey:&wkey];
            if (wb && !wb->_vramOn && nvmtl_same_iosurface_tex(wb, surf) &&
                (d.pixelFormat == wb->_fmt || wb->_i.vfl > 0 || (wb->_i.vkflags & VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT))) {
                backing = wb;
            }
        }
        if (backing && !backing->_vramOn && nvmtl_same_iosurface_tex(backing, surf)) {
            NSMutableArray *hitEvicted = backing->_pinInList ? nil : [NSMutableArray new];
            nvmtl_surf_pin(backing, hitEvicted); /* O(1) promote; zero-alloc when already pinned */
            const BOOL needIdleArm = (g_surf_pin_bytes > nvmtl_surf_pin_idle_cap());
            os_unfair_lock_unlock(&g_surf_cache_lock);
            if (hitEvicted.count) [hitEvicted removeAllObjects];
            if (needIdleArm) nvmtl_surf_pin_arm_idle_reaper();
            id<MTLTexture> wrapped = nvmtl_wrap_cached_backing(backing, d, plane);
            if (wrapped) return wrapped;
            /* View creation refused: fall through to fresh backing creation */
            backing = nil;
            os_unfair_lock_lock(&g_surf_cache_lock);
        } else {
            backing = nil;
        }
        const nvmtl_surf_cache_key skey = nvmtl_surf_cache_key_make(sid, (uint32_t)plane, (uint32_t)w, (uint32_t)h, bpp, a8, !wantStex);
        NVMTLTexture *sib = [cache lookupKey:&skey];
        if (sib && nvmtl_same_iosurface_tex(sib, surf) && sib->_wsCompSurf) {
            sibComp = (IOSurfaceRef)CFRetain(sib->_wsCompSurf);
        }
        os_unfair_lock_unlock(&g_surf_cache_lock);
    }

    /* Cache miss: create Vulkan image / userptr host import completely OUTSIDE g_surf_cache_lock (r56). */
    NVMTLTexture *t = [NVMTLTexture new];
    t->_ropt = (MTLResourceOptions)d.cpuCacheMode | ((MTLResourceOptions)d.hazardTrackingMode << MTLResourceHazardTrackingModeShift)
             | ((MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift);
    t->_fbo = nvmtl_desc_fbo(d); t->_noGpuOpt = !d.allowGPUOptimizedContents;
    t->_isDrawable = nvmtl_desc_is_drawable(d);
    t->_fmt = d.pixelFormat;
    const int createRc = nvmtl_surface_image_create(t, surf, plane, (uint32_t)w, (uint32_t)h, vkf, bpp, a8, wantStex, sibComp, hostCache);
    if (sibComp) CFRelease(sibComp);
    if (createRc) {
        nvlog("newTextureWithDescriptor:iosurface:plane: image create FAILED (%zux%zu)", w, h); return nil; }
    t->_q = nvmtl_device_queue();
    if (surf) nvmtl_track_surface(surf);
    t->_surf = surf; if (surf) { CFRetain(surf); t->_surfOwned = YES; nvmtl_fill_iosurf_sig(surf, &t->_surfSig); t->_surfSigValid = YES; }
    t->_surfSid = sid;
    t->_plane = plane;
    t->_fmt = d.pixelFormat;
    t->_stex = t->_i.storage != 0;
    t->_usage = d.usage;
    nvmtl_texture_desc_swizzle(t, d);

    if (cache && surf && sid != 0u && !t->_vramOn) {
        NSMutableArray *evicted = [NSMutableArray new];
        NVMTLTexture *winner = nil;
        os_unfair_lock_lock(&g_surf_cache_lock);
        NVMTLTexture *existing = [cache lookupKey:&key];
        if (existing && !existing->_vramOn && nvmtl_same_iosurface_tex(existing, surf)) {
            winner = existing;
            nvmtl_surf_pin(winner, evicted);
        } else {
            [cache setTexture:t forKey:&key];
            if (t->_stex && !wantStex) {
                const nvmtl_surf_cache_key wkey = nvmtl_surf_cache_key_make(sid, (uint32_t)plane, (uint32_t)w, (uint32_t)h, bpp, a8, 1);
                [cache setTexture:t forKey:&wkey];
            } else if (wantStex && (!t->_stex || t->_i.vfl > 0 || (t->_i.vkflags & VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT))) {
                const nvmtl_surf_cache_key rkey = nvmtl_surf_cache_key_make(sid, (uint32_t)plane, (uint32_t)w, (uint32_t)h, bpp, a8, 0);
                if (![cache lookupKey:&rkey]) [cache setTexture:t forKey:&rkey];
            }
            if (t->_wsCompSurf || t->_xescaleTiled) nvmtl_surf_pin_sweep_companions(evicted);
            nvmtl_surf_pin(t, evicted);
            atomic_fetch_add_explicit(&g_nvmtl_ws_surf_gen, 1, memory_order_relaxed);
        }
        const BOOL needIdleArm = (g_surf_pin_bytes > nvmtl_surf_pin_idle_cap());   // most apps may pin no more than 128 MB
        os_unfair_lock_unlock(&g_surf_cache_lock);
        [evicted removeAllObjects]; /* Deallocate evicted textures outside g_surf_cache_lock */
        if (needIdleArm) nvmtl_surf_pin_arm_idle_reaper();
        if (winner) {
            id<MTLTexture> wrapped = nvmtl_wrap_cached_backing(winner, d, plane);
            if (wrapped) return wrapped;
        }
    }
    nvlog("newTextureWithDescriptor:iosurface:%p plane:%lu -> %p (%zux%zu fmt %lu)",
          (void *)surf, (unsigned long)plane, (__bridge void *)t, w, h, (unsigned long)d.pixelFormat);
    return t; }

- (id<MTLLibrary>)nvmtlNewLibraryWithSPIRV:(NSDictionary<NSString *, NSData *> *)fns {
    NVMTLLibrary *lib = [NVMTLLibrary new]; lib->_fns = fns;
    nvlog("library from SPIR-V: %lu functions", (unsigned long)fns.count); return lib; }

NSString *nvmtl_library_file(id lib) { return lib ? [objc_getAssociatedObject(lib, &gNVMTLLibFileAssoc) firstObject] : nil; }
static id nvmtl_fail(NSError **err, NSString *why) {
    nvlog("%s", why ? why.UTF8String : "(no reason given)");
    if (err) *err = [NSError errorWithDomain:MTLLibraryErrorDomain code:MTLLibraryErrorCompileFailure
                                    userInfo:@{ NSLocalizedDescriptionKey: why ?: @"failed" }];
    return nil;
}

- (id<MTLLibrary>)nvmtlAppleTwinOf:(NVMTLLibrary *)lib {
    if (![lib isKindOfClass:[NVMTLLibrary class]]) return nil;
    @synchronized (lib) { return [self nvmtlAppleTwinOfLocked:lib]; }
}
- (id<MTLLibrary>)nvmtlAppleTwinOfLocked:(NVMTLLibrary *)lib {
    if (lib->_twinTried) return lib->_appleTwin;
    lib->_twinTried = YES;
    static NSMapTable *twinByKey, *twinByFile; static dispatch_once_t twinOnce;
    dispatch_once(&twinOnce, ^{ twinByKey = [NSMapTable strongToWeakObjectsMapTable]; twinByFile = [NSMapTable strongToWeakObjectsMapTable]; });
    NSData *libKey = objc_getAssociatedObject(lib, &gNVMTLLibKeyAssoc), *ckey = getenv("NVMTL_NO_TWINMEMO") ? nil : libKey;
    if (ckey) {
        id t; @synchronized (twinByKey) { t = [twinByKey objectForKey:ckey]; }
        if (t) { lib->_appleTwin = t; nvlog("apple twin: shared by content key -> %s", object_getClassName(t)); return t; }
    }
    NSArray *file = getenv("NVMTL_NO_TWINURL") ? nil : objc_getAssociatedObject(lib, &gNVMTLLibFileAssoc);
    if (file.count == 2 && libKey && [file[1] length] == sizeof(struct stat)) {
        NSString *fp = file[0]; NSData *then = file[1]; struct stat now; char rp[PATH_MAX];
        Class ub = class_getSuperclass(object_getClass(self));
        NSString *byPath = [@"p:" stringByAppendingString:realpath(fp.fileSystemRepresentation, rp) ? @(rp) : fp];
        NSString *byIno = [NSString stringWithFormat:@"i:%llu:%llu", (unsigned long long)((const struct stat *)then.bytes)->st_dev,
                           (unsigned long long)((const struct stat *)then.bytes)->st_ino];
        id live = nil; NSData *liveKey = nil;
        if (!getenv("NVMTL_TWINURL_NOGUARD_TEST")) @synchronized (twinByKey) {
            for (NSString *k in @[byPath, byIno]) { id t = [twinByFile objectForKey:k]; NSData *tk = t ? objc_getAssociatedObject(t, &gNVMTLLibKeyAssoc) : nil;
                if (t && ![tk isEqual:libKey]) { live = t; liveKey = tk; break; } } }
        if (stat(fp.fileSystemRepresentation, &now) != 0 || !nvmtl_stat_same(then.bytes, &now))
            nvlog("apple twin: %s changed since it was indexed - building from the bytes instead", fp.UTF8String);
        else if (live)
            nvlog("apple twin: a live Apple library of %s holds other content (Apple's file cache would serve it) - building from the bytes instead", fp.UTF8String);
        else if (ub && class_respondsToSelector(ub, @selector(newLibraryWithURL:error:))) {
            struct objc_super usup = { self, ub }; NSError *ue = nil;
            id apple = ((id (*)(struct objc_super *, SEL, NSURL *, NSError **))objc_msgSendSuper)(
                           &usup, @selector(newLibraryWithURL:error:), [NSURL fileURLWithPath:fp], &ue);
            if (apple) {
                lib->_appleTwin = apple;
                objc_setAssociatedObject(apple, &gNVMTLLibKeyAssoc, libKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                @synchronized (twinByKey) { if (ckey) [twinByKey setObject:apple forKey:ckey];
                                            [twinByFile setObject:apple forKey:byPath]; [twinByFile setObject:apple forKey:byIno]; }
                nvlog("apple twin: %s via its file (no container copy or hash) -> %s", fp.lastPathComponent.UTF8String, object_getClassName(apple));
                return apple; }
            nvlog("apple twin: super refused the file %s: %s - building from the bytes instead", fp.UTF8String,
                  [ue localizedDescription].UTF8String ?: "(no reason given)");
        }
    }
    NSData *raw = lib->_raw;
    if (!raw.length && lib->_rawPath.length)
        raw = [NSData dataWithContentsOfFile:lib->_rawPath options:NSDataReadingMappedIfSafe error:NULL];
    if (!raw.length) { nvlog("apple twin: this library kept no container bytes%s - cannot build one",
                             lib->_rawPath.length ? " and its file could not be re-read" : ""); return nil; }
    Class base = class_getSuperclass(object_getClass(self));
    if (!base || !class_respondsToSelector(base, @selector(newLibraryWithData:error:))) {
        nvlog("apple twin: base class %s has no newLibraryWithData:error: - nothing to build from",
              base ? class_getName(base) : "(none)");
        return nil; }
    dispatch_block_t keep = ^{ (void)raw; };
    dispatch_data_t dd = dispatch_data_create(raw.bytes, raw.length,
                                              dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0),
                                              getenv("NVMTL_NO_NOCOPY") ? DISPATCH_DATA_DESTRUCTOR_DEFAULT : keep);
    struct objc_super sup = { self, base };
    NSError *e = nil;
    id apple = ((id (*)(struct objc_super *, SEL, dispatch_data_t, NSError **))objc_msgSendSuper)(
                   &sup, @selector(newLibraryWithData:error:), dd, &e);
    if (!apple) {
        nvlog("apple twin: super refused the %lu B container: %s", (unsigned long)raw.length,
              [e localizedDescription].UTF8String ?: "(no reason given)");
        return nil; }
    lib->_appleTwin = apple;
    if (ckey) @synchronized (twinByKey) { [twinByKey setObject:apple forKey:ckey]; }
    nvlog("apple twin: %lu B container -> %s", (unsigned long)raw.length, object_getClassName(apple));
    return apple; }

static NSString *nvmtl_link_dump_dir(void);
static void nvmtl_stitch_dump(const char *what, NSString *dag, NSArray *fns, id apple, id<MTLLibrary> mine) {
    NSString *dir = nvmtl_link_dump_dir();
    if (!dir) return;
    static _Atomic int seq; int n = ++seq;
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *names = mine ? [mine.functionNames sortedArrayUsingSelector:@selector(compare:)] : nil;
    NSMutableString *t = [NSMutableString stringWithFormat:@"what %s\nresult %@\n", what, names ? [names componentsJoinedByString:@","] : @"(nil)"];
    for (id f in fns) {
        if ([f isKindOfClass:[NVMTLFunction class]]) {
            NVMTLFunction *o = (NVMTLFunction *)f;
            [t appendFormat:@"fn %@ spec %@ fcv %s\n", o->_fname, o->_specName.length ? o->_specName : @"-", o->_fcv ? "yes" : "no"];
        } else [t appendFormat:@"fn foreign %s %@\n", object_getClassName(f), [f conformsToProtocol:@protocol(MTLFunction)] ? ((id<MTLFunction>)f).name : @"?"];
    }
    [t appendFormat:@"dag %lu B\n%@\n", (unsigned long)dag.length, dag ?: @"(none)"];
    NSString *base = [dir stringByAppendingFormat:@"/stitch-%03d", n];
    BOOL ok = [t writeToFile:[base stringByAppendingString:@".txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    SEL s = sel_registerName("libraryDataContents");
    NSData *c = [apple respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(apple, s) : nil;
    BOOL okc = [c isKindOfClass:[NSData class]] && [c writeToFile:[base stringByAppendingString:@".mtlb"] atomically:YES];
    nvlog("stitch dump %d (%s): %s, container %s", n, what, ok ? base.UTF8String : "text FAILED to write", okc ? "written" : "NOT written");
}
- (id<MTLLibrary>)newLibraryWithStitchedDescriptor:(id)desc error:(NSError **)err {
    if (err) *err = nil;
    NSArray *graphs = [desc respondsToSelector:@selector(functionGraphs)]
                    ? [desc performSelector:@selector(functionGraphs)] : nil;
    NSArray *fns = [desc respondsToSelector:@selector(functions)]
                 ? [desc performSelector:@selector(functions)] : nil;
    nvlog("newLibraryWithStitchedDescriptor: %lu graph(s), %lu function(s) supplied",
          (unsigned long)graphs.count, (unsigned long)fns.count);
    // Apple's stitcher asks an archive for its own private records, so the archives are looked up here and not passed on.
    if ([desc respondsToSelector:@selector(binaryArchives)] && [(MTLStitchedLibraryDescriptor *)desc binaryArchives].count) {
        MTLStitchedLibraryDescriptor *plain = [desc copy];
        if ((plain.options & 1) && !nvmtl_archive_lists(plain.binaryArchives, nvmtl_archive_stitched_key(plain))) {   // MTLStitchedLibraryOptionFailOnBinaryArchiveMiss
            if (err) *err = nvmtl_archive_miss_error(@"stitched library");
            return nil;
        }
        plain.binaryArchives = @[]; plain.options = MTLStitchedLibraryOptionNone;
        desc = plain;
    }
    for (id g in graphs) {
        NSString *gn = [g respondsToSelector:@selector(functionName)]
                     ? [g performSelector:@selector(functionName)] : nil;
        NSArray *nodes = [g respondsToSelector:@selector(nodes)] ? [g performSelector:@selector(nodes)] : nil;
        id outn = [g respondsToSelector:@selector(outputNode)] ? [g performSelector:@selector(outputNode)] : nil;
        NSString *on = [outn respondsToSelector:@selector(name)] ? [outn performSelector:@selector(name)] : nil;
        nvlog("  graph \"%s\": %lu node(s), output \"%s\"", gn.UTF8String ?: "?",
              (unsigned long)nodes.count, on.UTF8String ?: "-");
        for (id n in nodes) {
            NSString *nn = [n respondsToSelector:@selector(name)] ? [n performSelector:@selector(name)] : nil;
            NSArray *args = [n respondsToSelector:@selector(arguments)]
                          ? [n performSelector:@selector(arguments)] : nil;
            NSMutableString *wiring = [NSMutableString new];
            for (id a in args) {
                id idx = [a respondsToSelector:@selector(argumentIndex)] ? [a valueForKey:@"argumentIndex"] : nil;
                NSString *an = [a respondsToSelector:@selector(name)] ? [a performSelector:@selector(name)] : nil;
                if (idx) [wiring appendFormat:@"arg%@ ", idx];
                else if (an.length) [wiring appendFormat:@"%@() ", an];
                else [wiring appendString:@"? "];
            }
            nvlog("    node \"%s\"(%s)", nn.UTF8String ?: "?", wiring.UTF8String);
        }
    }
    Class base = class_getSuperclass(object_getClass(self));
    if (!base || !class_respondsToSelector(base, @selector(newLibraryWithStitchedDescriptor:error:))) {
        nvlog("newLibraryWithStitchedDescriptor: base class %s does not implement it - nothing to bridge",
              base ? class_getName(base) : "(none)");
        return nvmtl_fail(err, @"newLibraryWithStitchedDescriptor: the base class does not implement it either");
    }
    id sendDesc = desc;
    if (fns.count) {
        NSUInteger swapped = 0;
        NSArray *subbed = [self nvmtlAppleFunctionsFor:fns what:"newLibraryWithStitchedDescriptor" swapped:&swapped error:err];
        if (!subbed) return nil;
        if (swapped) {
            id copy = [desc conformsToProtocol:@protocol(NSCopying)] ? [desc copy] : nil;
            if (!copy || ![copy respondsToSelector:@selector(setFunctions:)])
                return nvmtl_fail(err, @"newLibraryWithStitchedDescriptor: the descriptor cannot be rebuilt with Apple's functions");
            ((void (*)(id, SEL, NSArray *))objc_msgSend)(copy, @selector(setFunctions:), subbed);
            sendDesc = copy;
            nvlog("newLibraryWithStitchedDescriptor: %lu of %lu function(s) swapped for Apple's own",
                  (unsigned long)swapped, (unsigned long)fns.count);
        }
    }
    struct objc_super sup = { self, base };
    id apple = ((id (*)(struct objc_super *, SEL, id, NSError **))objc_msgSendSuper)(
                   &sup, @selector(newLibraryWithStitchedDescriptor:error:), sendDesc, err);
    if (!apple) {
        if (err && *err) { nvlog("newLibraryWithStitchedDescriptor: Apple's stitcher failed: %s",
                                 [*err localizedDescription].UTF8String ?: "(no reason)"); return nil; }
        return nvmtl_fail(err, @"newLibraryWithStitchedDescriptor: Apple's stitcher returned nothing and said nothing");
    }
    id<MTLLibrary> mine = [self nvmtlBridgeAppleLibrary:apple what:"newLibraryWithStitchedDescriptor" error:err];
    nvmtl_stitch_dump("newLibraryWithStitchedDescriptor", nil, ((MTLStitchedLibraryDescriptor *)desc).functions, apple, mine);
    return mine;
}

- (NSArray *)nvmtlAppleFunctionsFor:(NSArray *)fns what:(const char *)what swapped:(NSUInteger *)swappedOut error:(NSError **)err {
    if (err) *err = nil;
    if (swappedOut) *swappedOut = 0;
    NSMutableArray *subbed = [NSMutableArray arrayWithCapacity:fns.count];
    NSUInteger swapped = 0;
    for (id f in fns) {
        if (![f isKindOfClass:[NVMTLFunction class]]) { [subbed addObject:f]; continue; }
        NVMTLFunction *ours = (NVMTLFunction *)f;
        NSString *fname = ours->_fname ?: @"";
        id<MTLLibrary> twin = [self nvmtlAppleTwinOf:(NVMTLLibrary *)ours->_lib];
        id<MTLFunction> af = nil;
        if (twin && ours->_specName.length) {
            MTLFunctionDescriptor *fd = [MTLFunctionDescriptor functionDescriptor];
            fd.name = fname; fd.specializedName = ours->_specName;
            if (ours->_fcv) fd.constantValues = ours->_fcv;
            NSError *fe = nil;
            af = [twin newFunctionWithDescriptor:fd error:&fe];
            if (!af) nvlog("  %s: apple twin refused \"%s\" as \"%s\": %s", what, fname.UTF8String,
                           ours->_specName.UTF8String, [fe localizedDescription].UTF8String ?: "(no reason)");
        }
        if (twin && !af && ours->_fcv) {
            NSError *fe = nil;
            af = [twin newFunctionWithName:fname constantValues:ours->_fcv error:&fe];
            if (!af) nvlog("  %s: apple twin refused \"%s\" with its constant values: %s", what,
                           fname.UTF8String, [fe localizedDescription].UTF8String ?: "(no reason)");
        }
        if (twin && !af) af = [twin newFunctionWithName:fname];
        if (!af) {
            nvlog("%s: no Apple twin function for \"%s\" - refusing rather than handing Apple's compiler a function "
                  "it cannot read", what, fname.UTF8String);
            return nvmtl_fail(err, [NSString stringWithFormat:@"%s: cannot supply function \"%@\" to Apple's compiler", what, fname]);
        }
        [subbed addObject:af]; swapped++;
    }
    if (swappedOut) *swappedOut = swapped;
    return subbed;
}

/* ---- r59 Native-Style Fat-Metallib Slice Extractor + 16-Shard In-RAM Library & PSO Caches ---- */
static NSData *nvmtl_extract_air64_mtlb(NSData *mapped) {
    if (!mapped || mapped.length < 16) return mapped;
    const uint8_t *b = (const uint8_t *)mapped.bytes;
    const size_t n = mapped.length;
    if (memcmp(b, "MTLB", 4) == 0) return mapped;
    uint32_t magic = 0;
    memcpy(&magic, b, 4);
    if (magic == FAT_CIGAM && n >= sizeof(struct fat_header)) {
        struct fat_header fh;
        memcpy(&fh, b, sizeof fh);
        uint32_t nfat = OSSwapBigToHostInt32(fh.nfat_arch);
        if (nfat > 0 && nfat <= 64 && sizeof(struct fat_header) + (size_t)nfat * sizeof(struct fat_arch) <= n) {
            const uint8_t *ap = b + sizeof(struct fat_header);
            size_t fallbackOff = 0, fallbackSz = 0;
            for (uint32_t i = 0; i < nfat; i++) {
                struct fat_arch fa;
                memcpy(&fa, ap + (size_t)i * sizeof fa, sizeof fa);
                uint32_t cpu = (uint32_t)OSSwapBigToHostInt32((uint32_t)fa.cputype);
                uint32_t off = OSSwapBigToHostInt32(fa.offset);
                uint32_t sz  = OSSwapBigToHostInt32(fa.size);
                if (sz >= 16 && (size_t)off + (size_t)sz <= n && memcmp(b + off, "MTLB", 4) == 0) {
                    if (cpu == 0x01000017u) {
                        nvlog("fat-metallib: extracted AIR64 slice %u (%u B from %zu B fat container)", i, sz, n);
                        return [NSData dataWithBytes:b + off length:sz];
                    }
                    if (!fallbackSz && (cpu == 0x01000016u || cpu == 0x01000018u)) {
                        fallbackOff = off; fallbackSz = sz;
                    }
                }
            }
            if (fallbackSz) {
                nvlog("fat-metallib: extracted fallback AIR slice (%zu B from %zu B fat container)", fallbackSz, n);
                return [NSData dataWithBytes:b + fallbackOff length:fallbackSz];
            }
        }
    } else if (magic == FAT_CIGAM_64 && n >= sizeof(struct fat_header)) {
        struct fat_header fh;
        memcpy(&fh, b, sizeof fh);
        uint32_t nfat = OSSwapBigToHostInt32(fh.nfat_arch);
        if (nfat > 0 && nfat <= 64 && sizeof(struct fat_header) + (size_t)nfat * sizeof(struct fat_arch_64) <= n) {
            const uint8_t *ap = b + sizeof(struct fat_header);
            uint64_t fallbackOff = 0, fallbackSz = 0;
            for (uint32_t i = 0; i < nfat; i++) {
                struct fat_arch_64 fa;
                memcpy(&fa, ap + (size_t)i * sizeof fa, sizeof fa);
                uint32_t cpu = (uint32_t)OSSwapBigToHostInt32((uint32_t)fa.cputype);
                uint64_t off = OSSwapBigToHostInt64(fa.offset);
                uint64_t sz  = OSSwapBigToHostInt64(fa.size);
                if (sz >= 16 && off <= n && sz <= n - off && memcmp(b + off, "MTLB", 4) == 0) {
                    if (cpu == 0x01000017u) {
                        nvlog("fat-metallib64: extracted AIR64 slice %u (%llu B from %zu B fat container)", i, (unsigned long long)sz, n);
                        return [NSData dataWithBytes:b + off length:(NSUInteger)sz];
                    }
                    if (!fallbackSz && (cpu == 0x01000016u || cpu == 0x01000018u)) {
                        fallbackOff = off; fallbackSz = sz;
                    }
                }
            }
            if (fallbackSz) {
                nvlog("fat-metallib64: extracted fallback AIR slice (%llu B from %zu B fat container)", (unsigned long long)fallbackSz, n);
                return [NSData dataWithBytes:b + fallbackOff length:(NSUInteger)fallbackSz];
            }
        }
    }
    return mapped;
}

enum { NVMTL_RAM_SHARDS = 16, NVMTL_RAM_LIB_CAP = 64, NVMTL_RAM_PSO_CAP = 128 };
static NSMutableDictionary<NSData *, id> *g_ram_lib_shards[NVMTL_RAM_SHARDS];
static NSMutableDictionary<NSData *, id> *g_ram_rpso_shards[NVMTL_RAM_SHARDS];
static NSMutableDictionary<NSData *, id> *g_ram_cpso_shards[NVMTL_RAM_SHARDS];
static os_unfair_lock g_ram_lib_lk[NVMTL_RAM_SHARDS];
static os_unfair_lock g_ram_rpso_lk[NVMTL_RAM_SHARDS];
static os_unfair_lock g_ram_cpso_lk[NVMTL_RAM_SHARDS];
static _Atomic uint64_t g_ram_lib_hits, g_ram_lib_misses, g_ram_pso_hits, g_ram_pso_misses;

static void nvmtl_ram_caches_init(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (int i = 0; i < NVMTL_RAM_SHARDS; i++) {
            g_ram_lib_shards[i]  = [NSMutableDictionary new];
            g_ram_rpso_shards[i] = [NSMutableDictionary new];
            g_ram_cpso_shards[i] = [NSMutableDictionary new];
            g_ram_lib_lk[i]  = OS_UNFAIR_LOCK_INIT;
            g_ram_rpso_lk[i] = OS_UNFAIR_LOCK_INIT;
            g_ram_cpso_lk[i] = OS_UNFAIR_LOCK_INIT;
        }
    });
}
void nvmtl_ram_caches_clear(void) {
    nvmtl_ram_caches_init();
    for (int i = 0; i < NVMTL_RAM_SHARDS; i++) {
        NSMutableDictionary *oldLib = nil, *oldRpso = nil, *oldCpso = nil;
        os_unfair_lock_lock(&g_ram_lib_lk[i]);
        if (g_ram_lib_shards[i].count) { oldLib = g_ram_lib_shards[i]; g_ram_lib_shards[i] = [NSMutableDictionary new]; }
        os_unfair_lock_unlock(&g_ram_lib_lk[i]);
        os_unfair_lock_lock(&g_ram_rpso_lk[i]);
        if (g_ram_rpso_shards[i].count) { oldRpso = g_ram_rpso_shards[i]; g_ram_rpso_shards[i] = [NSMutableDictionary new]; }
        os_unfair_lock_unlock(&g_ram_rpso_lk[i]);
        os_unfair_lock_lock(&g_ram_cpso_lk[i]);
        if (g_ram_cpso_shards[i].count) { oldCpso = g_ram_cpso_shards[i]; g_ram_cpso_shards[i] = [NSMutableDictionary new]; }
        os_unfair_lock_unlock(&g_ram_cpso_lk[i]);
        (void)oldLib; (void)oldRpso; (void)oldCpso;
    }
}
void nvmtl_ram_cache_stats(uint64_t *lib_hits, uint64_t *lib_misses, uint64_t *pso_hits, uint64_t *pso_misses) {
    if (lib_hits)   *lib_hits   = atomic_load_explicit(&g_ram_lib_hits, memory_order_relaxed);
    if (lib_misses) *lib_misses = atomic_load_explicit(&g_ram_lib_misses, memory_order_relaxed);
    if (pso_hits)   *pso_hits   = atomic_load_explicit(&g_ram_pso_hits, memory_order_relaxed);
    if (pso_misses) *pso_misses = atomic_load_explicit(&g_ram_pso_misses, memory_order_relaxed);
}
static id<MTLLibrary> nvmtl_ram_lib_get(const uint8_t key[32]) {
    if (!nvmtl_fscache_active() || getenv("NVMTL_NO_RAM_CACHE")) return nil;
    nvmtl_ram_caches_init();
    unsigned sh = key[0] & (NVMTL_RAM_SHARDS - 1);
    NSData *k = [NSData dataWithBytes:key length:32];
    os_unfair_lock_lock(&g_ram_lib_lk[sh]);
    id v = g_ram_lib_shards[sh][k];
    os_unfair_lock_unlock(&g_ram_lib_lk[sh]);
    if (v) atomic_fetch_add_explicit(&g_ram_lib_hits, 1, memory_order_relaxed);
    else   atomic_fetch_add_explicit(&g_ram_lib_misses, 1, memory_order_relaxed);
    return v;
}
static void nvmtl_ram_lib_put(const uint8_t key[32], id<MTLLibrary> lib) {
    if (!lib || !nvmtl_fscache_active() || getenv("NVMTL_NO_RAM_CACHE")) return;
    nvmtl_ram_caches_init();
    unsigned sh = key[0] & (NVMTL_RAM_SHARDS - 1);
    NSData *k = [NSData dataWithBytes:key length:32];
    NSMutableDictionary *evicted = nil;
    os_unfair_lock_lock(&g_ram_lib_lk[sh]);
    if (g_ram_lib_shards[sh].count >= NVMTL_RAM_LIB_CAP) { evicted = g_ram_lib_shards[sh]; g_ram_lib_shards[sh] = [NSMutableDictionary new]; }
    g_ram_lib_shards[sh][k] = lib;
    os_unfair_lock_unlock(&g_ram_lib_lk[sh]);
    (void)evicted;
}
// A build from a recipe (tl_rcp.mode) keeps away from the RAM caches: it changes the pipeline it works on, and must not get one the program draws with.
static NVMTLRenderPipelineState *nvmtl_ram_rpso_get(const uint8_t key[32]) {
    if (tl_rcp.mode || !nvmtl_fscache_active() || getenv("NVMTL_NO_RAM_CACHE")) return nil;
    nvmtl_ram_caches_init();
    unsigned sh = key[0] & (NVMTL_RAM_SHARDS - 1);
    NSData *k = [NSData dataWithBytes:key length:32];
    os_unfair_lock_lock(&g_ram_rpso_lk[sh]);
    id v = g_ram_rpso_shards[sh][k];
    os_unfair_lock_unlock(&g_ram_rpso_lk[sh]);
    if (v) atomic_fetch_add_explicit(&g_ram_pso_hits, 1, memory_order_relaxed);
    else   atomic_fetch_add_explicit(&g_ram_pso_misses, 1, memory_order_relaxed);
    return v;
}
static void nvmtl_ram_rpso_put(const uint8_t key[32], NVMTLRenderPipelineState *ps) {
    if (!ps || tl_rcp.mode || !nvmtl_fscache_active() || getenv("NVMTL_NO_RAM_CACHE")) return;
    nvmtl_ram_caches_init();
    unsigned sh = key[0] & (NVMTL_RAM_SHARDS - 1);
    NSData *k = [NSData dataWithBytes:key length:32];
    NSMutableDictionary *evicted = nil;
    os_unfair_lock_lock(&g_ram_rpso_lk[sh]);
    if (g_ram_rpso_shards[sh].count >= NVMTL_RAM_PSO_CAP) { evicted = g_ram_rpso_shards[sh]; g_ram_rpso_shards[sh] = [NSMutableDictionary new]; }
    g_ram_rpso_shards[sh][k] = ps;
    os_unfair_lock_unlock(&g_ram_rpso_lk[sh]);
    (void)evicted;
}
static NVMTLComputePipelineState *nvmtl_ram_cpso_get(const uint8_t key[32]) {
    if (tl_rcp.mode || !nvmtl_fscache_active() || getenv("NVMTL_NO_RAM_CACHE")) return nil;
    nvmtl_ram_caches_init();
    unsigned sh = key[0] & (NVMTL_RAM_SHARDS - 1);
    NSData *k = [NSData dataWithBytes:key length:32];
    os_unfair_lock_lock(&g_ram_cpso_lk[sh]);
    id v = g_ram_cpso_shards[sh][k];
    os_unfair_lock_unlock(&g_ram_cpso_lk[sh]);
    if (v) atomic_fetch_add_explicit(&g_ram_pso_hits, 1, memory_order_relaxed);
    else   atomic_fetch_add_explicit(&g_ram_pso_misses, 1, memory_order_relaxed);
    return v;
}
static void nvmtl_ram_cpso_put(const uint8_t key[32], NVMTLComputePipelineState *ps) {
    if (!ps || tl_rcp.mode || !nvmtl_fscache_active() || getenv("NVMTL_NO_RAM_CACHE")) return;
    nvmtl_ram_caches_init();
    unsigned sh = key[0] & (NVMTL_RAM_SHARDS - 1);
    NSData *k = [NSData dataWithBytes:key length:32];
    NSMutableDictionary *evicted = nil;
    os_unfair_lock_lock(&g_ram_cpso_lk[sh]);
    if (g_ram_cpso_shards[sh].count >= NVMTL_RAM_PSO_CAP) { evicted = g_ram_cpso_shards[sh]; g_ram_cpso_shards[sh] = [NSMutableDictionary new]; }
    g_ram_cpso_shards[sh][k] = ps;
    os_unfair_lock_unlock(&g_ram_cpso_lk[sh]);
    (void)evicted;
}

static void nvmtl_hash_fn_list(CC_SHA256_CTX *ctx, NSArray *fns) {
    uint32_t cnt = (uint32_t)fns.count;
    CC_SHA256_Update(ctx, &cnt, sizeof cnt);
    for (id fn in fns) {
        if ([fn isKindOfClass:[NVMTLFunction class]]) {
            uint8_t sk[32] = {0};
            if (nvmtl_fn_stage_key((NVMTLFunction *)fn, sk)) {
                CC_SHA256_Update(ctx, sk, 32);
                continue;
            }
        }
        NSString *nm = [fn respondsToSelector:@selector(name)] ? ((id (*)(id, SEL))objc_msgSend)(fn, @selector(name)) : @"";
        const char *u = nm.UTF8String ?: "";
        uint32_t nl = (uint32_t)strlen(u);
        CC_SHA256_Update(ctx, &nl, sizeof nl);
        CC_SHA256_Update(ctx, u, nl);
    }
}

static void nvmtl_hash_linked_functions(CC_SHA256_CTX *ctx, MTLLinkedFunctions *lf, NSArray *dylibs) {
    uint8_t present = (lf && nvmtl_linked_functions_has_any(lf)) ? 1u : 0u;
    CC_SHA256_Update(ctx, &present, 1);
    if (!present) return;
    nvmtl_hash_fn_list(ctx, lf.functions);
    nvmtl_hash_fn_list(ctx, lf.binaryFunctions);
    NSArray *pf = [lf respondsToSelector:@selector(privateFunctions)] ? [(id)lf valueForKey:@"privateFunctions"] : nil;
    nvmtl_hash_fn_list(ctx, [pf isKindOfClass:[NSArray class]] ? pf : nil);
    NSDictionary *grps = lf.groups;
    uint32_t ng = (uint32_t)grps.count;
    CC_SHA256_Update(ctx, &ng, sizeof ng);
    if (ng) {
        NSArray *keys = [grps.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *gk in keys) {
            const char *gu = gk.UTF8String ?: "";
            uint32_t gl = (uint32_t)strlen(gu);
            CC_SHA256_Update(ctx, &gl, sizeof gl);
            CC_SHA256_Update(ctx, gu, gl);
            id gv = grps[gk];
            nvmtl_hash_fn_list(ctx, [gv isKindOfClass:[NSArray class]] ? gv : nil);
        }
    }
    NSMutableArray *all = [NSMutableArray arrayWithArray:nvmtl_linked_all_table_fns(lf) ?: @[]];
    for (id gv in grps.allValues) if ([gv isKindOfClass:[NSArray class]]) for (id f in gv) if ([all indexOfObjectIdenticalTo:f] == NSNotFound) [all addObject:f];
    for (id f in all) if ([f isKindOfClass:[NVMTLFunction class]]) nvmtl_hash_fn_dylibs(ctx, f, dylibs);
}

static void nvmtl_hash_dylib_list(CC_SHA256_CTX *ctx, NSArray *dylibs) {
    uint32_t cnt = (uint32_t)dylibs.count;
    CC_SHA256_Update(ctx, &cnt, sizeof cnt);
    for (id dl in dylibs) {
        // The container's bytes, hashed below, hold the install name. An empty name here keeps the keys of stored shaders.
        const uint32_t ul = 0;
        CC_SHA256_Update(ctx, &ul, sizeof ul);
        Ivar liv = class_getInstanceVariable([dl class], "_lib");
        id libObj = liv ? object_getIvar(dl, liv) : nil;
        if ([libObj isKindOfClass:[NVMTLLibrary class]]) {
            NSData *raw = ((NVMTLLibrary *)libObj)->_raw;
            if (raw.length) {
                uint8_t dh[32];
                nvmtl_fsc_sha256(raw.bytes, raw.length, dh);
                CC_SHA256_Update(ctx, dh, 32);
            }
        }
    }
}

// A build of NVMTLRecipe.m learns the key, and need not go on when that is all or the store has the pipeline.
static BOOL nvmtl_rcp_enough(const uint8_t key[32], BOOL have) {
    if (tl_rcp.mode == RCP_NONE || tl_rcp.mode == RCP_PLAIN) return NO;
    tl_rcp.have = have; memcpy(tl_rcp.key, key, 32);
    if (tl_rcp.mode == RCP_KEY) return YES;
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    return tl_rcp.stored = have && fsc && nvmtl_fsc_contains(fsc, NVMTL_FSC_REC_PSO_BINARY, key);
}
BOOL nvmtl_compute_render_pso_key(MTLRenderPipelineDescriptor *d, NVMTLFunction *vf, NVMTLFunction *ff,
                                  const void *rt_, const void *vin_, uint32_t samples, uint32_t a8mask,
                                  const void *td_, uint8_t out_key[32])
{
    if (!vf || !ff || !rt_ || !out_key) return NO;
    uint8_t vsk[32], fsk[32];
    if (!nvmtl_fn_stage_key(vf, vsk) || !nvmtl_fn_stage_key(ff, fsk)) return NO;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    const BOOL multi = ((const nvk_rt *)rt_)->multi_viewport;
    const BOOL fixedPayload = nvmtl_vk_sample_payload_available() && !nvmtl_vk_sample_positions_backend();
    const char *tag = fixedPayload ? (multi ? "RPSO6" : "RPSO5") : (multi ? "RPSO4" : "RPSO3");
    CC_SHA256_Update(&ctx, tag, 5);
    CC_SHA256_Update(&ctx, vsk, 32);
    CC_SHA256_Update(&ctx, fsk, 32);
    CC_SHA256_Update(&ctx, rt_, offsetof(nvk_rt, multi_viewport));
    nvk_vertex_input zvin;
    memset(&zvin, 0, sizeof zvin);
    CC_SHA256_Update(&ctx, vin_ ? vin_ : &zvin, sizeof(nvk_vertex_input));
    uint32_t envf = (nvmtl_table_ubo() ? 1u : 0u)
                  | (nvmtl_vk_dual_src() ? 2u : 0u)
                  | (nvmtl_vk_fbfetch_enabled() ? 4u : 0u)
                  | (nvmtl_vk_sample_positions_backend() ? 8u : 0u)
                  | (multi ? 16u : 0u) | ((const nvk_rt *)rt_)->any_unit << 5;
    uint32_t meta[4] = { samples, a8mask, envf, td_ ? 1u : 0u };
    CC_SHA256_Update(&ctx, meta, sizeof meta);
    const nvk_rt *rt = rt_;
    if (rt->logic_op_enabled) {
        const uint32_t logic[] = { rt->logic_op_enabled, rt->logic_op };
        CC_SHA256_Update(&ctx, logic, sizeof logic);
    }
    if (rt->samples_off) {
        const uint32_t samples_off[] = { 'smsk', rt->samples_off };
        CC_SHA256_Update(&ctx, samples_off, sizeof samples_off);
    }
    if (d) {
        uint32_t tess[7] = {
            (uint32_t)d.tessellationPartitionMode,
            (uint32_t)d.tessellationOutputWindingOrder,
            (uint32_t)d.tessellationFactorStepFunction,
            d.isTessellationFactorScaleEnabled ? 1u : 0u,
            (uint32_t)d.tessellationControlPointIndexType,
            (uint32_t)d.tessellationFactorFormat,
            (uint32_t)d.maxTessellationFactor
        };
        CC_SHA256_Update(&ctx, tess, sizeof tess);
        nvmtl_hash_linked_functions(&ctx, d.vertexLinkedFunctions, d.vertexPreloadedLibraries);
        nvmtl_hash_linked_functions(&ctx, d.fragmentLinkedFunctions, d.fragmentPreloadedLibraries);
        nvmtl_hash_dylib_list(&ctx, d.vertexPreloadedLibraries);
        nvmtl_hash_dylib_list(&ctx, d.fragmentPreloadedLibraries);
    }
    nvmtl_hash_fn_dylibs(&ctx, vf, d.vertexPreloadedLibraries);
    nvmtl_hash_fn_dylibs(&ctx, ff, d.fragmentPreloadedLibraries);
    CC_SHA256_Final(out_key, &ctx);
    return YES;
}

static void nvmtl_compute_ram_rpso_key(const uint8_t pso_key[32], BOOL icb, NSString *label, uint8_t out_key[32])
{
    (void)label;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char tag[5] = {'R','R','A','M','1'};
    CC_SHA256_Update(&ctx, tag, 5);
    CC_SHA256_Update(&ctx, pso_key, 32);
    uint8_t icb_b = icb ? 1u : 0u;
    CC_SHA256_Update(&ctx, &icb_b, 1);
    CC_SHA256_Final(out_key, &ctx);
}

BOOL nvmtl_compute_compute_pso_key_ex(NVMTLFunction *f, MTLLinkedFunctions *lf, NSArray *dylibs, uint8_t out_key[32])
{
    if (!f || !out_key) return NO;
    uint8_t sk[32];
    if (!nvmtl_fn_stage_key(f, sk)) return NO;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char tag[5] = {'C','P','S','O','3'};
    CC_SHA256_Update(&ctx, tag, 5);
    CC_SHA256_Update(&ctx, sk, 32);
    uint32_t envf = nvmtl_table_ubo() ? 1u : 0u;
    CC_SHA256_Update(&ctx, &envf, sizeof envf);
    nvmtl_hash_linked_functions(&ctx, lf, dylibs);
    nvmtl_hash_dylib_list(&ctx, dylibs);
    nvmtl_hash_fn_dylibs(&ctx, f, dylibs);
    CC_SHA256_Final(out_key, &ctx);
    return YES;
}

BOOL nvmtl_compute_compute_pso_key(NVMTLFunction *f, uint8_t out_key[32])
{
    return nvmtl_compute_compute_pso_key_ex(f, nil, nil, out_key);
}

static void nvmtl_compute_ram_cpso_key(const uint8_t pso_key[32], BOOL icb, NSUInteger askT, MTLSize required, NSString *label, uint8_t out_key[32])
{
    (void)label;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char tag[5] = {'C','R','A','M','1'};
    CC_SHA256_Update(&ctx, tag, 5);
    CC_SHA256_Update(&ctx, pso_key, 32);
    uint64_t meta[5] = { icb ? 1ull : 0ull, askT, required.width, required.height, required.depth };
    CC_SHA256_Update(&ctx, meta, sizeof meta);
    CC_SHA256_Final(out_key, &ctx);
}

- (id<MTLLibrary>)newLibraryWithDAG:(NSString *)dag functions:(NSArray *)fns error:(NSError **)err {
    if (err) *err = nil;
    uint8_t dagKey[32] = {0};
    BOOL haveKey = NO;
    if (nvmtl_fscache_active() && dag.length) {
        CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
        static const char tag[4] = {'D','A','G','1'};
        CC_SHA256_Update(&ctx, tag, 4);
        const char *du = dag.UTF8String ?: "";
        CC_SHA256_Update(&ctx, du, (CC_LONG)strlen(du));
        nvmtl_hash_fn_list(&ctx, fns);
        CC_SHA256_Final(dagKey, &ctx);
        haveKey = YES;
        id<MTLLibrary> ramHit = nvmtl_ram_lib_get(dagKey);
        if (ramHit) return ramHit;
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        if (fsc) {
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_DAG_MTLB, dagKey, &sl)) {
                NSData *mtlb = [NSData dataWithBytes:sl.data length:sl.size];
                nvmtl_fsc_release(&sl);
                id<MTLLibrary> mine = [self nvmtlNewLibraryFromMTLBBytes:mtlb error:NULL];
                if (mine) { nvmtl_ram_lib_put(dagKey, mine); return mine; }
            }
        }
    }
    Class base = class_getSuperclass(object_getClass(self));
    if (!base || !class_respondsToSelector(base, @selector(newLibraryWithDAG:functions:error:))) {
        nvlog("newLibraryWithDAG: base class %s does not implement it - nothing to bridge", base ? class_getName(base) : "(none)");
        return nvmtl_fail(err, @"newLibraryWithDAG: the base class does not implement it either");
    }
    NSUInteger swapped = 0;
    NSArray *afns = [self nvmtlAppleFunctionsFor:fns what:"newLibraryWithDAG" swapped:&swapped error:err];
    if (!afns) return nil;
    nvlog("newLibraryWithDAG: %lu B DAG, %lu of %lu function(s) swapped for Apple's own",
          (unsigned long)dag.length, (unsigned long)swapped, (unsigned long)fns.count);
    struct objc_super sup = { self, base };
    id apple = ((id (*)(struct objc_super *, SEL, id, id, NSError **))objc_msgSendSuper)(
                   &sup, @selector(newLibraryWithDAG:functions:error:), dag, afns, err);
    if (!apple) {
        if (err && *err) { nvlog("newLibraryWithDAG: Apple's stitcher failed: %s",
                                 [*err localizedDescription].UTF8String ?: "(no reason)"); return nil; }
        return nvmtl_fail(err, @"newLibraryWithDAG: Apple's stitcher returned nothing and said nothing");
    }
    NSData *rawMtlb = nil;
    SEL ldcSel = sel_registerName("libraryDataContents");
    if (haveKey && [apple respondsToSelector:ldcSel]) {
        NSData *r = ((id (*)(id, SEL))objc_msgSend)(apple, ldcSel);
        if ([r isKindOfClass:[NSData class]] && r.length >= 16 && memcmp(r.bytes, "MTLB", 4) == 0) rawMtlb = r;
    }
    id<MTLLibrary> mine = [self nvmtlBridgeAppleLibrary:apple what:"newLibraryWithDAG" error:err];
    if (mine && haveKey) {
        if (rawMtlb && nvmtl_fsc_global())
            (void)nvmtl_fsc_put(nvmtl_fsc_global(), NVMTL_FSC_REC_DAG_MTLB, dagKey, rawMtlb.bytes, rawMtlb.length, NVMTL_FSC_PUT_ASYNC);
        nvmtl_ram_lib_put(dagKey, mine);
    }
    nvmtl_stitch_dump("newLibraryWithDAG", dag, fns, apple, mine);
    return mine;
}

- (void)newLibraryWithStitchedDescriptor:(id)desc completionHandler:(void (^)(id<MTLLibrary>, NSError *))handler {
    id descCopy = [desc respondsToSelector:@selector(copyWithZone:)] ? [desc copy] : desc;
    void (^hCopy)(id<MTLLibrary>, NSError *) = [handler copy];
    [nvmtl_library_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil;
        id<MTLLibrary> lib = [self newLibraryWithStitchedDescriptor:descCopy error:&e];
        if (hCopy) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ hCopy(lib, lib ? nil : e); });
    }}];
}
- (id<MTLLibrary>)newLibraryWithStitchedDescriptorSPI:(id)desc error:(NSError **)err {
    nvlog("newLibraryWithStitchedDescriptorSPI: routed through the public stitcher bridge");
    return [self newLibraryWithStitchedDescriptor:desc error:err];
}
- (id<MTLLibrary>)newLibraryWithStitchedDescriptor:(id)desc destinationBinaryArchive:(id)archive error:(NSError **)err {
    id<MTLLibrary> lib = [self newLibraryWithStitchedDescriptor:desc error:err];
    if (lib && archive && nvmtl_fscache_active() &&
        [archive respondsToSelector:@selector(addFunctionWithDescriptor:library:error:)] &&
        [lib isKindOfClass:[NVMTLLibrary class]]) {
        NVMTLLibrary *nl = (NVMTLLibrary *)lib;
        for (NSString *fnName in nl.functionNames) {
            MTLFunctionDescriptor *fd = [MTLFunctionDescriptor functionDescriptor];
            fd.name = fnName;
            ((BOOL (*)(id, SEL, id, id, NSError **))objc_msgSend)(
                archive, @selector(addFunctionWithDescriptor:library:error:), fd, lib, NULL);
        }
    }
    return lib;
}

- (id<MTLLibrary>)nvmtlNewLibraryFromMTLBBytes:(NSData *)bytes error:(NSError **)err {
    if (err) *err = nil;
    if (![bytes isKindOfClass:[NSData class]] || bytes.length < 4)
        return nvmtl_fail(err, @"newLibraryWithData: empty or invalid container");
    bytes = nvmtl_extract_air64_mtlb(bytes);
    NSDictionary *stages = nil, *airs = nil;
    NSDictionary<NSString *, NSData *> *fns = nvmtl_translate_metallib(bytes, &stages, &airs);
    if (!fns) return nvmtl_fail(err, @"newLibraryWithData: translation produced nothing");
    NVMTLLibrary *lib = [NVMTLLibrary new]; lib->_fns = fns; lib->_stages = stages; lib->_airs = airs; lib->_externs = nvmtl_externs_of_airs(airs);
    lib->_raw = bytes;
    nvmtl_rcp_library(lib);
    nvmtl_vendor_compile_airs((NSDictionary<NSString *, NSString *> *)airs,
                              (NSDictionary<NSString *, NSString *> *)stages);
    return lib;
}
- (id<MTLLibrary>)newLibraryWithData:(dispatch_data_t)data error:(NSError **)err {
    NSData *bytes = [NSData dataWithData:(NSData *)data];
    return [self nvmtlNewLibraryFromMTLBBytes:bytes error:err];
}
- (id<MTLLibrary>)nvmtlBridgeAppleLibrary:(id)apple what:(const char *)what error:(NSError **)err {
    if (!apple) return nil;
    SEL s = sel_registerName("libraryDataContents");
    if (![apple respondsToSelector:s]) return nvmtl_fail(err, [NSString stringWithFormat:@"%s: Apple's library has no libraryDataContents", what]);
    NSData *mtlb = ((id (*)(id, SEL))objc_msgSend)(apple, s);
    if (![mtlb isKindOfClass:[NSData class]] || mtlb.length < 4) return nvmtl_fail(err, [NSString stringWithFormat:@"%s: libraryDataContents is not a container", what]);
    id<MTLLibrary> mine = [self nvmtlNewLibraryFromMTLBBytes:[mtlb copy] error:err];
    nvlog("%s: Apple's %s (%lu B container) -> %s", what, object_getClassName(apple), (unsigned long)mtlb.length, mine ? "ours" : "FAILED to translate");
    return mine;
}
- (id)nvmtlLinkCI:(SEL)s functions:(id)fns info:(const void *)info error:(NSError **)err {
    uint8_t ciKey[32] = {0};
    BOOL haveKey = NO;
    if (nvmtl_fscache_active() && !info && [fns isKindOfClass:[NSArray class]] && ((NSArray *)fns).count) {
        CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
        static const char tag[4] = {'C','I','F','1'};
        CC_SHA256_Update(&ctx, tag, 4);
        const char *sn = sel_getName(s);
        CC_SHA256_Update(&ctx, sn, (CC_LONG)strlen(sn));
        nvmtl_hash_fn_list(&ctx, (NSArray *)fns);
        CC_SHA256_Final(ciKey, &ctx);
        haveKey = YES;
        id<MTLLibrary> ramHit = nvmtl_ram_lib_get(ciKey);
        if (ramHit) return ramHit;
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        if (fsc) {
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_DAG_MTLB, ciKey, &sl)) {
                NSData *mtlb = [NSData dataWithBytes:sl.data length:sl.size];
                nvmtl_fsc_release(&sl);
                id<MTLLibrary> mine = [self nvmtlNewLibraryFromMTLBBytes:mtlb error:NULL];
                if (mine) { nvmtl_ram_lib_put(ciKey, mine); return mine; }
            }
        }
    }
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    id apple = ((id (*)(struct objc_super *, SEL, id, const void *, NSError **))objc_msgSendSuper)(&sup, s, fns, info, err);
    if (!apple) {
        if (err && *err) { nvlog("%s: Apple's linker failed: %s", sel_getName(s), [*err localizedDescription].UTF8String ?: "(no reason)"); return nil; }
        return nvmtl_fail(err, [NSString stringWithFormat:@"%s: Apple's linker returned nothing and said nothing", sel_getName(s)]);
    }
    if ([apple isKindOfClass:[NVMTLLibrary class]]) return apple;
    NSData *rawMtlb = nil;
    SEL ldcSel = sel_registerName("libraryDataContents");
    if (haveKey && [apple respondsToSelector:ldcSel]) {
        NSData *r = ((id (*)(id, SEL))objc_msgSend)(apple, ldcSel);
        if ([r isKindOfClass:[NSData class]] && r.length >= 16 && memcmp(r.bytes, "MTLB", 4) == 0) rawMtlb = r;
    }
    id<MTLLibrary> mine = [self nvmtlBridgeAppleLibrary:apple what:sel_getName(s) error:err];
    if (mine && haveKey) {
        if (rawMtlb && nvmtl_fsc_global())
            (void)nvmtl_fsc_put(nvmtl_fsc_global(), NVMTL_FSC_REC_DAG_MTLB, ciKey, rawMtlb.bytes, rawMtlb.length, NVMTL_FSC_PUT_ASYNC);
        nvmtl_ram_lib_put(ciKey, mine);
    }
    return mine;
}
- (id)newLibraryWithImageFilterFunctionsSPI:(id)fns imageFilterFunctionInfo:(const void *)info error:(NSError **)err {
    return [self nvmtlLinkCI:_cmd functions:fns info:info error:err];
}
- (id)newLibraryWithCIFilters:(id)fns imageFilterFunctionInfo:(const void *)info error:(NSError **)err {
    return [self nvmtlLinkCI:_cmd functions:fns info:info error:err];
}
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)src options:(MTLCompileOptions *)opt error:(NSError **)err {
    // Metal's own library cache leaves this option out of its key, as ours does. A comment at the end keeps both apart.
    if (@available(macOS 26.0, *)) {
        const MTLSize t = opt.requiredThreadsPerThreadgroup;
        if (src && opt && (t.width | t.height | t.depth)) src = [src stringByAppendingFormat:@"\n// required threads %lu %lu %lu\n", (unsigned long)t.width, (unsigned long)t.height, (unsigned long)t.depth];
    }
    NSData *ckey = !getenv("NVMTL_NO_MSLCACHE") ? nvmtl_msl_cache_key(src, opt, NULL) : nil;
    if (ckey && ckey.length == 32 && nvmtl_fscache_active()) {
        const uint8_t *kbytes = (const uint8_t *)ckey.bytes;
        id<MTLLibrary> ramHit = nvmtl_ram_lib_get(kbytes);
        if (ramHit) {
            if (err) *err = nil;
            nvmtl_note_compile_dylibs(ramHit, opt.libraries);
            return ramHit;
        }
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        if (fsc) {
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_MSL_MTLB, kbytes, &sl)) {
                NSData *cached = [NSData dataWithBytes:sl.data length:sl.size];
                nvmtl_fsc_release(&sl);
                NSError *ce = nil;
                id<MTLLibrary> mine = [self nvmtlNewLibraryFromMTLBBytes:cached error:&ce];
                if (mine) {
                    if (err) *err = nil;
                    nvmtl_note_compile_dylibs(mine, opt.libraries);
                    nvmtl_ram_lib_put(kbytes, mine);
                    nvlog("fscache: MSL->MTLB hit (%lu B MSL -> %lu B MTLB)", (unsigned long)src.length, (unsigned long)cached.length);
                    return mine;
                }
            }
            nvmtl_fsc_inflight_t *ift = nvmtl_fsc_inflight_table(fsc);
            nvmtl_fsc_inflight_token_t tok = {0};
            nvmtl_fsc_inflight_status_t ifs = ift ? nvmtl_fsc_inflight_begin(ift, NVMTL_FSC_REC_MSL_MTLB, kbytes, &tok, NULL, NULL) : NVMTL_FSC_INFLIGHT_OWNER;
            if (ifs == NVMTL_FSC_INFLIGHT_DONE) {
                id<MTLLibrary> r2 = nvmtl_ram_lib_get(kbytes);
                if (r2) { if (err) *err = nil; nvmtl_note_compile_dylibs(r2, opt.libraries); return r2; }
                nvmtl_fsc_slice_t sl2 = {0};
                if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_MSL_MTLB, kbytes, &sl2)) {
                    NSData *c2 = [NSData dataWithBytes:sl2.data length:sl2.size];
                    nvmtl_fsc_release(&sl2);
                    id<MTLLibrary> m2 = [self nvmtlNewLibraryFromMTLBBytes:c2 error:NULL];
                    if (m2) { if (err) *err = nil; nvmtl_note_compile_dylibs(m2, opt.libraries); nvmtl_ram_lib_put(kbytes, m2); return m2; }
                }
            }
            struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
            id apple = ((id (*)(struct objc_super *, SEL, id, id, NSError **))objc_msgSendSuper)(&sup, @selector(newLibraryWithSource:options:error:), src, opt, err);
            NSData *mtlb = nil;
            if (apple) {
                SEL s = sel_registerName("libraryDataContents");
                if ([apple respondsToSelector:s]) {
                    NSData *raw = ((id (*)(id, SEL))objc_msgSend)(apple, s);
                    if ([raw isKindOfClass:[NSData class]] && raw.length >= 16 && memcmp(raw.bytes, "MTLB", 4) == 0)
                        mtlb = raw;
                }
            }
            id<MTLLibrary> mine = [self nvmtlBridgeAppleLibrary:apple what:"newLibraryWithSource" error:err];
            if (mine && mtlb) {
                (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_MSL_MTLB, kbytes, mtlb.bytes, mtlb.length, NVMTL_FSC_PUT_ASYNC);
                nvmtl_ram_lib_put(kbytes, mine);
            }
            if (ift && ifs == NVMTL_FSC_INFLIGHT_OWNER) nvmtl_fsc_inflight_end(ift, &tok, mine != nil ? 0 : -1, NULL);
            nvmtl_note_compile_dylibs(mine, opt.libraries);
            return mine;
        }
    }
    if (ckey && !nvmtl_fscache_active()) {
        BOOL diskHit = NO;
        NSData *cached = [nvmtl_shared_msl_cache() lookupKey:ckey diskHit:&diskHit];
        if (cached) {
            NSError *ce = nil;
            id<MTLLibrary> mine = [self nvmtlNewLibraryFromMTLBBytes:cached error:&ce];
            if (mine) {
                if (err) *err = nil;
                nvmtl_note_compile_dylibs(mine, opt.libraries);
                nvlog("mslcache: %s hit (%lu B MSL -> %lu B MTLB)",
                      diskHit ? "DISK" : "MEM", (unsigned long)src.length, (unsigned long)cached.length);
                return mine;
            }
            [nvmtl_shared_msl_cache() evictKey:ckey];
        }
    }
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    id apple = ((id (*)(struct objc_super *, SEL, id, id, NSError **))objc_msgSendSuper)(&sup, @selector(newLibraryWithSource:options:error:), src, opt, err);
    NSData *mtlb = nil;
    if (ckey && apple) {
        SEL s = sel_registerName("libraryDataContents");
        if ([apple respondsToSelector:s]) {
            NSData *raw = ((id (*)(id, SEL))objc_msgSend)(apple, s);
            if ([raw isKindOfClass:[NSData class]] && raw.length >= 16 && memcmp(raw.bytes, "MTLB", 4) == 0)
                mtlb = raw;
        }
    }
    id<MTLLibrary> mine = [self nvmtlBridgeAppleLibrary:apple what:"newLibraryWithSource" error:err];
    if (mine && ckey && mtlb) {
        if (nvmtl_fscache_active() && ckey.length == 32) {
            nvmtl_ram_lib_put((const uint8_t *)ckey.bytes, mine);
        } else {
            [nvmtl_shared_msl_cache() storeData:mtlb forKey:ckey];
        }
    }
    nvmtl_note_compile_dylibs(mine, opt.libraries);
    return mine;
}
- (void)newLibraryWithSource:(NSString *)src options:(MTLCompileOptions *)opt completionHandler:(MTLNewLibraryCompletionHandler)h {
    NSString *srcCopy = [src copy];
    MTLCompileOptions *optCopy = [opt copy];
    MTLNewLibraryCompletionHandler handler = [h copy];
    [nvmtl_library_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil;
        id<MTLLibrary> lib = [self newLibraryWithSource:srcCopy options:optCopy error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(lib, e); });
    }}];
}
- (id)targetDeviceArchitecture {
    static id arch; static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class c = NSClassFromString(@"MTLTargetDeviceArchitecture");
        if (!c) { nvlog("targetDeviceArchitecture: Metal has no MTLTargetDeviceArchitecture class — returning nil"); return; }
        arch = [c new];
        ((void (*)(id, SEL, unsigned))objc_msgSend)(arch, sel_registerName("setCpuType:"), 0x01000016u);
        ((void (*)(id, SEL, unsigned))objc_msgSend)(arch, sel_registerName("setSubType:"), 0u);
    });
    return arch;
}
- (id<MTLLibrary>)newDefaultLibrary {
    NSURL *u = [[NSBundle mainBundle] URLForResource:@"default" withExtension:@"metallib"];
    if (!u) { nvlog("newDefaultLibrary: the main bundle has no default.metallib"); return nil; }
    return [self newLibraryWithURL:u error:NULL];
}
- (id<MTLLibrary>)newDefaultLibraryWithBundle:(NSBundle *)b error:(NSError **)err {
    NSURL *u = [b URLForResource:@"default" withExtension:@"metallib"];
    if (!u) return nvmtl_fail(err, [NSString stringWithFormat:@"newDefaultLibraryWithBundle: %@ has no default.metallib", b.bundlePath]);
    return [self newLibraryWithURL:u error:err];
}
// Imports relative to the library's own folder make two files with the same content two libraries.
static BOOL nvmtl_lib_fits_path(id lib, NSString *path) {
    if (![lib isKindOfClass:[NVMTLLibrary class]] || [nvmtl_library_file(lib) isEqualToString:path]) return YES;
    return !nvmtl_mtlb_imports_relative(((NVMTLLibrary *)lib)->_raw);
}
/* The library this process already made from a file that has not changed since (device, inode, size and both times). VideoToolbox opens its
 * library again for every transfer session, which is one per tile of a HEIC picture, and reading and hashing it took most of the decode. */
static os_unfair_lock g_file_lib_lk = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSArray<NSData *> *> *g_file_lib;   // path -> stat, content key
static id<MTLLibrary> nvmtl_file_lib_get(NSString *path, const struct stat *now) {
    os_unfair_lock_lock(&g_file_lib_lk);
    NSArray<NSData *> *e = g_file_lib[path];
    os_unfair_lock_unlock(&g_file_lib_lk);
    if (!e || !nvmtl_stat_same(e[0].bytes, now)) return nil;
    id<MTLLibrary> lib = nvmtl_ram_lib_get(e[1].bytes);
    return lib && nvmtl_lib_fits_path(lib, path) ? lib : nil;
}
static void nvmtl_file_lib_note(NSString *path, const struct stat *before, NSData *key) {
    struct stat now;
    if (!path || key.length != 32 || stat(path.fileSystemRepresentation, &now) != 0 || !nvmtl_stat_same(before, &now)) return;   // changed while it was read
    NSArray *e = @[[NSData dataWithBytes:&now length:sizeof now], key];
    os_unfair_lock_lock(&g_file_lib_lk);
    if (!g_file_lib || g_file_lib.count >= 256) g_file_lib = [NSMutableDictionary new];
    g_file_lib[[path copy]] = e;
    os_unfair_lock_unlock(&g_file_lib_lk);
}
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)err {
    if (err) *err = nil;
    NSString *fp = url.isFileURL ? url.absoluteURL.path : nil; struct stat s0; int st0 = fp ? stat(fp.fileSystemRepresentation, &s0) : -1;
    if (st0 == 0) { id<MTLLibrary> same = nvmtl_file_lib_get(fp, &s0); if (same) return same; }
    NSData *d = nil;
    @autoreleasepool {
        NSData *mapped = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
        if (!mapped && url.path.length) {
            fp = url.path; st0 = stat(fp.fileSystemRepresentation, &s0);
            mapped = [NSData dataWithContentsOfFile:url.path options:NSDataReadingMappedIfSafe error:NULL];
            if (mapped) nvlog("newLibraryWithURL: %s has no scheme - mapped %lu bytes by path instead",
                              url.path.UTF8String, (unsigned long)mapped.length);
        }
        if (mapped) {
            NSData *slice = nvmtl_extract_air64_mtlb(mapped);
            /* Copy out standalone slice if it came from a fat container, so the 160 MB mmap is unmapped at pool drain! */
            d = (slice == mapped) ? [NSData dataWithBytes:mapped.bytes length:mapped.length] : slice;
        }
    }
    if (!d) return nvmtl_fail(err, [NSString stringWithFormat:@"newLibraryWithURL: cannot read %@", url.path ?: url.absoluteString]);
    NSDictionary *stages = nil, *airs = nil;
    NSData *ckey = (st0 == 0 ? nvmtl_libkey_for_file(fp, d, &s0) : nil) ?: nvmtl_lib_sha256(d);
    if (st0 == 0) nvmtl_file_lib_note(fp, &s0, ckey);
    if (ckey.length == 32 && nvmtl_fscache_active()) {
        id<MTLLibrary> ramHit = nvmtl_ram_lib_get((const uint8_t *)ckey.bytes);
        if (ramHit && nvmtl_lib_fits_path(ramHit, fp)) return ramHit;
    }
    NSDictionary<NSString *, NSData *> *fns = nvmtl_translate_metallib_k(d, ckey, &stages, &airs);
    if (!fns) return nvmtl_fail(err, [NSString stringWithFormat:@"newLibraryWithURL: translation produced nothing for %@", url.path]);
    NVMTLLibrary *lib = [NVMTLLibrary new]; lib->_fns = fns; lib->_stages = stages; lib->_airs = airs; lib->_externs = nvmtl_externs_of_airs(airs);
    lib->_raw = d;
    objc_setAssociatedObject(lib, &gNVMTLLibKeyAssoc, ckey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (st0 == 0) objc_setAssociatedObject(lib, &gNVMTLLibFileAssoc, @[[fp copy], [NSData dataWithBytes:&s0 length:sizeof s0]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (ckey.length == 32 && nvmtl_fscache_active()) nvmtl_ram_lib_put((const uint8_t *)ckey.bytes, lib);
    nvmtl_rcp_library(lib);
    return lib; }

- (id<MTLLibrary>)nvmtlLibraryFromPath:(NSString *)path error:(NSError **)err {
    if (err) *err = nil;
    if (!path) return nvmtl_fail(err, @"newLibraryWithFile: nil path");
    struct stat s0; const int st0 = stat(path.fileSystemRepresentation, &s0);
    if (st0 == 0) { id<MTLLibrary> same = nvmtl_file_lib_get(path, &s0); if (same) return same; }
    NSData *d = nil;
    @autoreleasepool {
        NSData *mapped = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
        if (mapped) {
            NSData *slice = nvmtl_extract_air64_mtlb(mapped);
            d = (slice == mapped) ? [NSData dataWithBytes:mapped.bytes length:mapped.length] : slice;
        }
    }
    if (!d) return nvmtl_fail(err, [NSString stringWithFormat:@"newLibraryWithFile: cannot read %@", path]);
    NSDictionary *stages = nil, *airs = nil;
    NSData *ckey = (st0 == 0 ? nvmtl_libkey_for_file(path, d, &s0) : nil) ?: nvmtl_lib_sha256(d);
    if (st0 == 0) nvmtl_file_lib_note(path, &s0, ckey);
    if (ckey.length == 32 && nvmtl_fscache_active()) {
        id<MTLLibrary> ramHit = nvmtl_ram_lib_get((const uint8_t *)ckey.bytes);
        if (ramHit && nvmtl_lib_fits_path(ramHit, path)) return ramHit;
    }
    NSDictionary<NSString *, NSData *> *fns = nvmtl_translate_metallib_k(d, ckey, &stages, &airs);
    if (!fns) return nvmtl_fail(err, [NSString stringWithFormat:@"newLibraryWithFile: translation produced nothing for %@", path]);
    nvlog("newLibraryWithFile: %s -> %lu functions", path.UTF8String, (unsigned long)fns.count);
    NVMTLLibrary *lib = [NVMTLLibrary new]; lib->_fns = fns; lib->_stages = stages; lib->_airs = airs; lib->_externs = nvmtl_externs_of_airs(airs);
    lib->_rawPath = [path copy];
    lib->_raw = d;   // the pipeline keys, type, installName, imports and newDynamicLibrary read it; the functions point into it anyway
    objc_setAssociatedObject(lib, &gNVMTLLibKeyAssoc, ckey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (st0 == 0) objc_setAssociatedObject(lib, &gNVMTLLibFileAssoc, @[lib->_rawPath, [NSData dataWithBytes:&s0 length:sizeof s0]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (ckey.length == 32 && nvmtl_fscache_active()) nvmtl_ram_lib_put((const uint8_t *)ckey.bytes, lib);
    nvmtl_rcp_library(lib);
    return lib; }

- (id<MTLLibrary>)newLibraryWithFile:(NSString *)path error:(NSError **)err {
    return [self nvmtlLibraryFromPath:path error:err]; }

enum { NVMTL_MTLBlendFactorUnspecialized = 19, NVMTL_MTLBlendOperationUnspecialized = 5 };
static int nvmtl_blend_factor(MTLBlendFactor f, uint32_t *v) {
    if ((NSUInteger)f == NVMTL_MTLBlendFactorUnspecialized) {
        nvlog("blend: factor %lu is MTLBlendFactorUnspecialized — the app expects this slot's factor at PSO specialization; not implemented",
            (unsigned long)f); return -1; }
    switch (f) {
        case MTLBlendFactorZero: *v = VK_BLEND_FACTOR_ZERO; return 0;
        case MTLBlendFactorOne: *v = VK_BLEND_FACTOR_ONE; return 0;
        case MTLBlendFactorSourceColor: *v = VK_BLEND_FACTOR_SRC_COLOR; return 0;
        case MTLBlendFactorOneMinusSourceColor: *v = VK_BLEND_FACTOR_ONE_MINUS_SRC_COLOR; return 0;
        case MTLBlendFactorSourceAlpha: *v = VK_BLEND_FACTOR_SRC_ALPHA; return 0;
        case MTLBlendFactorOneMinusSourceAlpha: *v = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA; return 0;
        case MTLBlendFactorDestinationColor: *v = VK_BLEND_FACTOR_DST_COLOR; return 0;
        case MTLBlendFactorOneMinusDestinationColor: *v = VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR; return 0;
        case MTLBlendFactorDestinationAlpha: *v = VK_BLEND_FACTOR_DST_ALPHA; return 0;
        case MTLBlendFactorOneMinusDestinationAlpha: *v = VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA; return 0;
        case MTLBlendFactorSourceAlphaSaturated: *v = VK_BLEND_FACTOR_SRC_ALPHA_SATURATE; return 0;
        case MTLBlendFactorBlendColor: *v = VK_BLEND_FACTOR_CONSTANT_COLOR; return 0;
        case MTLBlendFactorOneMinusBlendColor: *v = VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR; return 0;
        case MTLBlendFactorBlendAlpha: *v = VK_BLEND_FACTOR_CONSTANT_ALPHA; return 0;
        case MTLBlendFactorOneMinusBlendAlpha: *v = VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA; return 0;
        case MTLBlendFactorSource1Color: case MTLBlendFactorOneMinusSource1Color:
        case MTLBlendFactorSource1Alpha: case MTLBlendFactorOneMinusSource1Alpha:
            if (nvmtl_vk_dual_src()) {
                *v = f == MTLBlendFactorSource1Color ? VK_BLEND_FACTOR_SRC1_COLOR : f == MTLBlendFactorOneMinusSource1Color ? VK_BLEND_FACTOR_ONE_MINUS_SRC1_COLOR
                   : f == MTLBlendFactorSource1Alpha ? VK_BLEND_FACTOR_SRC1_ALPHA : VK_BLEND_FACTOR_ONE_MINUS_SRC1_ALPHA;
                return 0; }
            nvlog("blend: factor %lu is DUAL-SOURCE (Source1*) and this device did not enable dualSrcBlend", (unsigned long)f); return -1;
        default:
            nvlog("blend: factor %lu is not a value this driver knows (newer than its Metal enum table)", (unsigned long)f); return -1;
    }
}
static int nvmtl_blend_op(MTLBlendOperation op, uint32_t *v) {
    if ((NSUInteger)op == NVMTL_MTLBlendOperationUnspecialized) {
        nvlog("blend: operation %lu is MTLBlendOperationUnspecialized — supplied at PSO specialization; not implemented",
            (unsigned long)op); return -1; }
    switch (op) {
        case MTLBlendOperationAdd: *v = VK_BLEND_OP_ADD; return 0;
        case MTLBlendOperationSubtract: *v = VK_BLEND_OP_SUBTRACT; return 0;
        case MTLBlendOperationReverseSubtract: *v = VK_BLEND_OP_REVERSE_SUBTRACT; return 0;
        case MTLBlendOperationMin: *v = VK_BLEND_OP_MIN; return 0;
        case MTLBlendOperationMax: *v = VK_BLEND_OP_MAX; return 0;
        default:
            nvlog("blend: operation %lu is not a value this driver knows", (unsigned long)op); return -1;
    }
}
// An A8Unorm attachment is an R8 image on Vulkan whose red lane holds Metal's alpha (the shader variant broadcasts alpha
// to every lane). A factor that reads the destination's alpha must read its colour instead: R8 has no alpha to read.
static uint32_t nvmtl_a8_factor(uint32_t f) {
    switch (f) {
    /* The red equation must still use the alpha component of each factor. */
    case VK_BLEND_FACTOR_CONSTANT_COLOR: return VK_BLEND_FACTOR_CONSTANT_ALPHA;
    case VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR: return VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA;
    case VK_BLEND_FACTOR_SRC_ALPHA_SATURATE: return VK_BLEND_FACTOR_ONE;
    case VK_BLEND_FACTOR_DST_ALPHA: return VK_BLEND_FACTOR_DST_COLOR;
    case VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA: return VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR;
    case VK_BLEND_FACTOR_SRC1_ALPHA: return VK_BLEND_FACTOR_SRC1_COLOR;
    case VK_BLEND_FACTOR_ONE_MINUS_SRC1_ALPHA: return VK_BLEND_FACTOR_ONE_MINUS_SRC1_COLOR;
    default: return f;
    }
}
static int nvmtl_blend_from(MTLRenderPipelineColorAttachmentDescriptor *ca, int noWrite, int a8, int logic, nvk_blend_state *b) {
    *b = (nvk_blend_state){ .enabled = !logic && ca.blendingEnabled,
        .src_rgb = VK_BLEND_FACTOR_ONE, .dst_rgb = VK_BLEND_FACTOR_ZERO, .op_rgb = VK_BLEND_OP_ADD,
        .src_alpha = VK_BLEND_FACTOR_ONE, .dst_alpha = VK_BLEND_FACTOR_ZERO, .op_alpha = VK_BLEND_OP_ADD };
    if (!noWrite && a8) {
        if (ca.writeMask & MTLColorWriteMaskAlpha) b->write_mask |= VK_COLOR_COMPONENT_R_BIT;
    } else if (!noWrite) {
        if (ca.writeMask & MTLColorWriteMaskRed) b->write_mask |= VK_COLOR_COMPONENT_R_BIT;
        if (ca.writeMask & MTLColorWriteMaskGreen) b->write_mask |= VK_COLOR_COMPONENT_G_BIT;
        if (ca.writeMask & MTLColorWriteMaskBlue) b->write_mask |= VK_COLOR_COMPONENT_B_BIT;
        if (ca.writeMask & MTLColorWriteMaskAlpha) b->write_mask |= VK_COLOR_COMPONENT_A_BIT;
    }
    if (b->enabled && (nvmtl_blend_factor(ca.sourceRGBBlendFactor, &b->src_rgb) ||
        nvmtl_blend_factor(ca.destinationRGBBlendFactor, &b->dst_rgb) || nvmtl_blend_op(ca.rgbBlendOperation, &b->op_rgb) ||
        nvmtl_blend_factor(ca.sourceAlphaBlendFactor, &b->src_alpha) || nvmtl_blend_factor(ca.destinationAlphaBlendFactor, &b->dst_alpha) ||
        nvmtl_blend_op(ca.alphaBlendOperation, &b->op_alpha)))
        return -1;
    return 0;
}
static int nvmtl_logic_from(MTLRenderPipelineDescriptor *d, nvk_rt *rt) {
    if (!nvmtl_logic_operation_enabled(d)) return 0;
    if (![d respondsToSelector:@selector(logicOperation)]) return -1;
    int op = nvmtl_vk_logic_operation(d.logicOperation);
    if (op < 0) return -1;
    rt->logic_op_enabled = 1; rt->logic_op = (uint32_t)op;
    return 0;
}
static NSString *nvmtl_hex_of_key32(const uint8_t k[32]);
static NVMTLFunction *nvmtl_empty_fragment(void) {
    static NVMTLFunction *fn; static dispatch_once_t once;
    dispatch_once(&once, ^{
        static const uint32_t w[] = { 0x07230203, 0x00010000, 0, 5, 0,
            0x00020011, 1, 0x0003000E, 0, 1,
            0x0005000F, 4, 1, 0x6E69616D, 0, 0x00030010, 1, 7,
            0x00020013, 2, 0x00030021, 3, 2,
            0x00050036, 2, 1, 0, 3, 0x000200F8, 4, 0x000100FD, 0x00010038 };
        NVMTLFunction *f = [NVMTLFunction new];
        f->_spirv = [NSData dataWithBytes:w length:sizeof w]; f->_fname = @"(no fragment function)"; f->_stage = @"fragment";
        fn = f;
    });
    return fn;
}
MTLRenderPipelineDescriptor *nvmtl_gl_rewrite_descriptor(MTLRenderPipelineDescriptor *d, NSError **err);
BOOL nvmtl_gl_is_apple_gl_function(id f);
id<MTLFunction> nvmtl_gl_function(id f, NSError **err);
NSData *nvmtl_translate_samplers(NVMTLFunction *fn, NSDictionary *states, uint32_t a8, NSString **err);
void nvmtl_gl_tag_reflection(id refl, MTLRenderPipelineDescriptor *d);
void nvmtl_gl_tag_compute_reflection(id refl, id fn);
- (id<MTLRenderPipelineState>)nvmtlBuildRenderPSO:(MTLRenderPipelineDescriptor *)d multiViewport:(BOOL)multi anyOffset:(uint32_t)unit options:(MTLPipelineOption)o
                                    captureBlob:(NSData **)outBlob outKey:(uint8_t *)outKey error:(NSError **)err {
    if (err) *err = nil;
    if (outBlob) *outBlob = nil;
    // Work on a copy: some descriptor getters (vertexLinkedFunctions, ...) create their object on first read, and the
    // caller's descriptor then no longer equals a fresh one. Apple's GL keys its built-in (blit) pipelines by the
    // descriptor it passed here, so every blit missed and built a new pipeline.
    d = [d copy];
    d = nvmtl_gl_rewrite_descriptor(d, err); if (!d) return nil;
    if (nvmtl_vk_init()) return nvmtl_fail(err, @"pipeline: Vulkan is not up in this process");
    id<MTLFunction> vfn = d.vertexFunction, ffn = d.fragmentFunction;
    if (!vfn) return nvmtl_fail(err, @"pipeline: descriptor is missing a vertex function");
    int noFrag = ffn == nil;
    if (noFrag) ffn = nvmtl_empty_fragment();
    if (![(id)vfn isKindOfClass:[NVMTLFunction class]] || ![(id)ffn isKindOfClass:[NVMTLFunction class]])
        return nvmtl_fail(err, [NSString stringWithFormat:
            @"pipeline: REFUSED - these functions are not ours: vertex %s, fragment %s "
             "(from a library entry point this driver does not implement)",
            object_getClassName(vfn), object_getClassName(ffn)]);
    NVMTLFunction *vf = (NVMTLFunction *)vfn, *ff = (NVMTLFunction *)ffn;
    const BOOL fscActive = nvmtl_fscache_active() != 0;
    if (!fscActive) {
        NSError *le = nil;
        id<MTLFunction> lv = nvmtl_link_stage(vfn, d.vertexLinkedFunctions, d.vertexPreloadedLibraries, &le);
        id<MTLFunction> lfr = lv ? (noFrag ? ffn : nvmtl_link_stage(ffn, d.fragmentLinkedFunctions, d.fragmentPreloadedLibraries, &le)) : nil;
        if (!lv || !lfr) { if (err) *err = le; return nil; }
        vf = (NVMTLFunction *)lv; ff = (NVMTLFunction *)lfr;
    }

    nvk_rt rt; memset(&rt, 0, sizeof rt); uint32_t a8mask = 0;
    rt.multi_viewport = multi; rt.any_unit = unit;
    if (nvmtl_logic_from(d, &rt)) return nvmtl_fail(err, @"pipeline: unsupported logic operation");
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *ca = d.colorAttachments[i];
        if (ca.pixelFormat == MTLPixelFormatInvalid) continue;
        uint32_t svk = 0, sbpp = 0; int sa8 = 0;
        if (nvmtl_pixfmt(ca.pixelFormat, &svk, &sbpp, &sa8))
            return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: colour attachment %u pixel format %lu not carried by this driver", i, (unsigned long)ca.pixelFormat]);
        if (nvmtl_blend_from(ca, noFrag, sa8, rt.logic_op_enabled, &rt.blend[i]))
            return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: colour attachment %u has a blend factor or operation this driver cannot translate (the reason is the preceding \"blend:\" log line)", i]);
        if (sa8) {
            a8mask |= 1u << i;
            if (rt.blend[i].enabled) {
                rt.blend[i].src_rgb = nvmtl_a8_factor(rt.blend[i].src_alpha); rt.blend[i].dst_rgb = nvmtl_a8_factor(rt.blend[i].dst_alpha);
                rt.blend[i].op_rgb = rt.blend[i].op_alpha; }
        }
        rt.cfmt[i] = svk; rt.ncol = i + 1;
    }
    uint32_t dvk = 0, dasp = 0;
    MTLPixelFormat dpf = d.depthAttachmentPixelFormat != MTLPixelFormatInvalid ? d.depthAttachmentPixelFormat : d.stencilAttachmentPixelFormat;
    if (dpf != MTLPixelFormatInvalid && nvmtl_depthfmt(dpf, &dvk, &dasp)) return nvmtl_fail(err, @"pipeline: depth/stencil attachment pixel format not carried by this driver");
    rt.dfmt = nvmtl_pass_depth_format(dvk, d.stencilAttachmentPixelFormat); rt.discard = d.rasterizationEnabled ? 0u : 1u;
    rt.a2c = !noFrag && d.alphaToCoverageEnabled; rt.a2one = !noFrag && d.alphaToOneEnabled; rt.samples_off = nvmtl_samples_off(d);
    uint32_t rsc = (uint32_t)([d respondsToSelector:@selector(rasterSampleCount)] ? d.rasterSampleCount : d.sampleCount); if (!rsc) rsc = 1;

    nvk_vertex_input vin; memset(&vin, 0, sizeof vin); NSMutableString *vdesc = [NSMutableString string];
    MTLVertexDescriptor *vd = d.vertexDescriptor;
    for (NSUInteger a = 0; vd && a < NVMTL_NVIN; a++) {
        MTLVertexAttributeDescriptor *ad = vd.attributes[a]; if (!ad || ad.format == MTLVertexFormatInvalid) continue;
        NSUInteger bi = ad.bufferIndex; if (bi >= NVMTL_NVIN) return nvmtl_fail(err, @"pipeline: vertex attribute names a buffer index outside [0,31)");
        MTLVertexBufferLayoutDescriptor *ld = vd.layouts[bi];
        vin.attr[vin.nattr].location = (uint32_t)a; vin.attr[vin.nattr].buffer = (uint32_t)bi;
        vin.attr[vin.nattr].mtlfmt = (uint32_t)ad.format; vin.attr[vin.nattr].offset = (uint32_t)ad.offset; vin.nattr++;
        vin.layout[bi].stride = ld.stride == MTLBufferLayoutStrideDynamic ? NVMTL_STRIDE_DYNAMIC : (uint32_t)ld.stride; vin.layout[bi].step = (uint32_t)ld.stepFunction; vin.layout[bi].rate = (uint32_t)ld.stepRate;
        [vdesc appendFormat:@" a%lu=fmt%lu@buf%lu+%lu(stride %lu step %lu/%lu)", (unsigned long)a, (unsigned long)ad.format, (unsigned long)bi,
            (unsigned long)ad.offset, (unsigned long)ld.stride, (unsigned long)ld.stepFunction, (unsigned long)ld.stepRate];
    }

    uint8_t psoKey[32] = {0}, ramKey[32] = {0};
    // Identical generated vertex programs can own different mesh kernels and descriptor limits.
    const BOOL havePsoKey = !vf->_meshVertex && nvmtl_compute_render_pso_key(d, vf, ff, &rt, vin.nattr ? &vin : NULL, rsc, a8mask, NULL, psoKey);
    if (havePsoKey) nvmtl_compute_ram_rpso_key(psoKey, d.supportIndirectCommandBuffers, d.label, ramKey);
    if (outKey && havePsoKey) memcpy(outKey, psoKey, 32);
    if (nvmtl_rcp_enough(psoKey, havePsoKey)) return nil;

    const BOOL failOnMiss = (o & MTLPipelineOptionFailOnBinaryArchiveMiss) != 0;
    nvmtl_fsc_t *fsc = fscActive ? nvmtl_fsc_global() : NULL;
    const BOOL canBinary = (havePsoKey && fscActive && nvmtl_vk_pipeline_binary_active());

    /* Helper block to finalize a replayed render PSO without touching SPIR-V/LLVM/xlate. */
    NVMTLRenderPipelineState *(^finishReplay)(NSData *blob) = ^NVMTLRenderPipelineState *(NSData *blob) {
        NVMTLRenderPipelineState *rps = [NVMTLRenderPipelineState new];
        if (nvmtl_vk_replay_render_pso_binary(blob.bytes, blob.length, &rt, vin.nattr ? &vin : NULL, rsc, NULL, &rps->_p) != 0)
            return nil;
        nvk_blend_state blend = rt.blend[0]; uint32_t cvk = rt.cfmt[0];
        rps->_vname = vf->_fname; rps->_fname = ff->_fname;
        rps->_blend = [NSString stringWithFormat:@"%u rgb(%u,%u,op %u) a(%u,%u,op %u) mask %x fmt %u", blend.enabled, blend.src_rgb, blend.dst_rgb,
            blend.op_rgb, blend.src_alpha, blend.dst_alpha, blend.op_alpha, blend.write_mask, (unsigned)cvk];
        rps->_vdesc = vdesc; rps->_descriptor = [d copy];
        rps->_linkedVert = vf; rps->_linkedFrag = noFrag ? nil : ff;
        rps->_a8mask = a8mask; rps->_anyUnit = unit;
        nvmtl_render_keep_linked(rps, vf, ff);
        return rps;
    };

    /* Tier 1 (mandatory first when FailOnBinaryArchiveMiss is set): check d.binaryArchives. */
    if (d.binaryArchives.count && canBinary && !outBlob) {
        NSData *arcBlob = nil;
        if (nvmtl_archive_fetch_pso_binary(d.binaryArchives, psoKey, &arcBlob) && arcBlob.length) {
            nvmtl_archive_seed_refl(d.binaryArchives, vf);
            if (!noFrag) nvmtl_archive_seed_refl(d.binaryArchives, ff);
            NVMTLRenderPipelineState *rps = finishReplay(arcBlob);
            if (rps) {
                nvmtl_ram_rpso_put(ramKey, rps);
                nvlog("pipeline: BINARY ARCHIVE HIT (1-hop, 0 SPIR-V, %lu B) %s / %s",
                      (unsigned long)arcBlob.length, vf->_fname.UTF8String ?: "?", ff->_fname.UTF8String ?: "?");
                return rps;
            }
        }
        if (failOnMiss && !nvmtl_archive_lists(d.binaryArchives, nvmtl_hex_of_key32(psoKey))) {
            if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorCompilationFailure
                                            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"binary archive miss: render PSO (%@ / %@) not in descriptor.binaryArchives", vf->_fname, ff->_fname]}];
            return nil;
        }
    } else if (failOnMiss && !(havePsoKey && nvmtl_archive_lists(d.binaryArchives, nvmtl_hex_of_key32(psoKey)))) {
        NSString *why = nvmtl_archive_refusal(d.binaryArchives, nvmtl_archive_key_render(d));
        if (why) {
            if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorCompilationFailure
                                            userInfo:@{NSLocalizedDescriptionKey: why}];
            return nil;
        }
    }

    /* Tier 0: 16-shard in-RAM PSO cache (microsecond hit). */
    if (havePsoKey && fscActive && !outBlob) {
        NVMTLRenderPipelineState *ramHit = nvmtl_ram_rpso_get(ramKey);
        if (ramHit) return ramHit;
    }

    /* Tier 2: nvmtl_fscache (RO system + RW user) 1-hop VK_KHR_pipeline_binary replay! */
    BOOL replaceFsc = NO;
    if (canBinary && fsc) {
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, psoKey, &sl)) {
            NSData *blob = [NSData dataWithBytes:sl.data length:sl.size];
            nvmtl_fsc_release(&sl);
            NVMTLRenderPipelineState *rps = finishReplay(blob);
            if (rps) {
                if (outBlob) { *outBlob = blob; return rps; }
                nvmtl_ram_rpso_put(ramKey, rps);
                nvlog("pipeline: FSCACHE BINARY HIT (1-hop, 0 SPIR-V, %lu B) %s / %s",
                      (unsigned long)blob.length, vf->_fname.UTF8String ?: "?", ff->_fname.UTF8String ?: "?");
                return rps;
            }
            replaceFsc = YES;
        }
    }

    NVMTL_COMPILE_OF_PROGRAM;
    /* Tier 3: Cold miss — coalesce concurrent compiles for the same PSO key via nvmtl_fsc_inflight! */
    nvmtl_fsc_inflight_t *ift = (canBinary && fsc) ? nvmtl_fsc_inflight_table(fsc) : NULL;
    __block nvmtl_fsc_inflight_token_t ifTok = {0};
    nvmtl_fsc_inflight_status_t ifStatus = NVMTL_FSC_INFLIGHT_OWNER;
    if (ift) {
        ifStatus = nvmtl_fsc_inflight_begin(ift, NVMTL_FSC_REC_PSO_BINARY, psoKey, &ifTok, NULL, NULL);
        if (ifStatus == NVMTL_FSC_INFLIGHT_DONE) {
            if (!outBlob) {
                NVMTLRenderPipelineState *r2 = nvmtl_ram_rpso_get(ramKey);
                if (r2) return r2;
            }
            nvmtl_fsc_slice_t sl2 = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, psoKey, &sl2)) {
                NSData *b2 = [NSData dataWithBytes:sl2.data length:sl2.size];
                nvmtl_fsc_release(&sl2);
                NVMTLRenderPipelineState *rps2 = finishReplay(b2);
                if (rps2) {
                    if (outBlob) *outBlob = b2;
                    else nvmtl_ram_rpso_put(ramKey, rps2);
                    return rps2;
                }
                replaceFsc = YES;
            }
        }
    }
    void (^endInflight)(BOOL) = ^(BOOL ok) {
        if (ift && ifStatus == NVMTL_FSC_INFLIGHT_OWNER) {
            nvmtl_fsc_inflight_end(ift, &ifTok, ok ? 0 : -1, NULL);
        }
    };

    /* Cold path only: link visible/dylib stages (deferred from warm path!) and lazily translate AIR -> SPIR-V. */
    if (fscActive) {
        NSError *le = nil;
        if (vf->_needsLink || nvmtl_linked_functions_has_any(d.vertexLinkedFunctions) || d.vertexPreloadedLibraries.count) {
            id<MTLFunction> lv = nvmtl_link_stage(vf, d.vertexLinkedFunctions, d.vertexPreloadedLibraries, &le);
            if (!lv) { endInflight(NO); if (err) *err = le; return nil; }
            vf = (NVMTLFunction *)lv;
        }
        if (!noFrag && (ff->_needsLink || nvmtl_linked_functions_has_any(d.fragmentLinkedFunctions) || d.fragmentPreloadedLibraries.count)) {
            id<MTLFunction> lfr = nvmtl_link_stage(ff, d.fragmentLinkedFunctions, d.fragmentPreloadedLibraries, &le);
            if (!lfr) { endInflight(NO); if (err) *err = le; return nil; }
            ff = (NVMTLFunction *)lfr;
        }
    }
    if (!nvmtl_fn_ensure_spirv(vf, err)) {
        if (vf->_needsLink) {
            NSError *le = nil;
            id<MTLFunction> lv = nvmtl_link_stage(vf, d.vertexLinkedFunctions, d.vertexPreloadedLibraries, &le);
            if (!lv || !nvmtl_fn_ensure_spirv((NVMTLFunction *)lv, err)) {
                endInflight(NO); if (err && !*err) *err = le; return nil;
            }
            vf = (NVMTLFunction *)lv;
        } else {
            endInflight(NO);
            return nil;
        }
    }
    if (!noFrag && !nvmtl_fn_ensure_spirv(ff, err)) {
        if (ff->_needsLink) {
            NSError *le = nil;
            id<MTLFunction> lfr = nvmtl_link_stage(ff, d.fragmentLinkedFunctions, d.fragmentPreloadedLibraries, &le);
            if (!lfr || !nvmtl_fn_ensure_spirv((NVMTLFunction *)lfr, err)) {
                endInflight(NO); if (err && !*err) *err = le; return nil;
            }
            ff = (NVMTLFunction *)lfr;
        } else {
            endInflight(NO);
            return nil;
        }
    }

    id samplePayload = noFrag ? nil : nvmtl_function_reflection(ff)[@"fragment_sample_positions"];
    if (samplePayload && samplePayload != [NSNull null] && !nvmtl_sample_payload_abi(samplePayload)) {
        endInflight(NO);
        return nvmtl_fail(err, @"pipeline: fragment sample-position payload ABI mismatch");
    }
    if ([samplePayload isKindOfClass:[NSDictionary class]] && !nvmtl_vk_sample_payload_available()) {
        endInflight(NO);
        return nvmtl_fail(err, @"pipeline: fragment sample positions need standard locations and sufficient push constants");
    }
    for (uint32_t i = 0; i < rt.ncol; i++) {
        const nvk_blend_state *b = &rt.blend[i];
        int dual = b->enabled && ((b->src_rgb >= 15 && b->src_rgb <= 18) || (b->dst_rgb >= 15 && b->dst_rgb <= 18) ||
                                  (b->src_alpha >= 15 && b->src_alpha <= 18) || (b->dst_alpha >= 15 && b->dst_alpha <= 18));
        if (!dual) continue;
        if (i != 0) { endInflight(NO); return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: colour attachment %u uses a dual-source factor; only attachment 0 may (Metal and Vulkan alike)", i]); }
        if (!nvmtl_spirv_has_index1(ff->_spirv.bytes, ff->_spirv.length)) {
            endInflight(NO);
            return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: %@ uses a dual-source blend factor and its fragment SPIR-V has no Index 1 output (the translator predates dual-source)", ff->_fname]);
        }
        static int said; if (said++ < 4) nvlog("pipeline: par2 dual-source blending on %s", ff->_fname.UTF8String);
    }

    NVMTLRenderPipelineState *ps = [NVMTLRenderPipelineState new];
    nvk_blend_state blend = rt.blend[0]; uint32_t cvk = rt.cfmt[0];
    ps->_vname = vf->_fname; ps->_fname = ff->_fname;
    ps->_blend = [NSString stringWithFormat:@"%u rgb(%u,%u,op %u) a(%u,%u,op %u) mask %x fmt %u", blend.enabled, blend.src_rgb, blend.dst_rgb,
        blend.op_rgb, blend.src_alpha, blend.dst_alpha, blend.op_alpha, blend.write_mask, (unsigned)cvk];
    if (blend.enabled || blend.write_mask != 0xf) nvlog("pipeline: blend %u rgb(%u,%u,op %u) alpha(%u,%u,op %u) vkmask %x", blend.enabled,
        blend.src_rgb, blend.dst_rgb, blend.op_rgb, blend.src_alpha, blend.dst_alpha, blend.op_alpha, blend.write_mask);
    for (uint32_t i = 0; i < rt.ncol; i++)
        if (rt.cfmt[i]) nvlog("pipeline: rt slot %u/%u cfmt %u blend %u rgb(%u,%u,op %u) alpha(%u,%u,op %u) vkmask %x%s",
            i, rt.ncol, rt.cfmt[i], rt.blend[i].enabled, rt.blend[i].src_rgb, rt.blend[i].dst_rgb, rt.blend[i].op_rgb,
            rt.blend[i].src_alpha, rt.blend[i].dst_alpha, rt.blend[i].op_alpha, rt.blend[i].write_mask,
            rt.blend[i].write_mask ? "" : "  <- writes NO colour");
    if (rt.a2c || rt.a2one) nvlog("pipeline: alphaToCoverage %u alphaToOne %u", rt.a2c, rt.a2one);
    ps->_vdesc = vdesc; ps->_descriptor = [d copy];
    ps->_linkedVert = vf; ps->_linkedFrag = noFrag ? nil : ff;
    if (!vf->_spirv.length || !ff->_spirv.length) {
        endInflight(NO);
        return nvmtl_fail(err, [NSString stringWithFormat:
            @"pipeline: REFUSED — %@ is a visible function, not an entry point (vertex %lu B, fragment %lu B)",
            !vf->_spirv.length ? vf->_fname : ff->_fname,
            (unsigned long)vf->_spirv.length, (unsigned long)ff->_spirv.length]);
    }
    NVMTLFunction *ffx = ff;
    ps->_a8mask = a8mask; ps->_anyUnit = unit;
    if (a8mask && !noFrag && !ff->_hashSpirv && (ff->_air || ff->_airBitcode.length || ff->_lib)) {
        NSString *why = nil; NSData *fa = nvmtl_translate_samplers(ff, nil, a8mask, &why);
        if (!fa) { endInflight(NO); return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: A8 target variant of %@ REFUSED: %@", ff->_fname, why ?: @"?"]); }
        if (fa != ff->_spirv) {
            ffx = [NVMTLFunction new]; ffx->_spirv = fa; ffx->_fname = ff->_fname; ffx->_stage = ff->_stage; ffx->_fc = ff->_fc;
            @synchronized (ff) {
                ffx->_refl = ff->_refl; ffx->_airNames = ff->_airNames; ffx->_arguments = ff->_arguments; ffx->_embedded = ff->_embedded;
            }
            static _Atomic unsigned na8; if (atomic_fetch_add(&na8, 1) < 8)
                nvlog("pipeline: %s writes alpha into A8 target(s) mask %#x (%lu B variant)", ff->_fname.UTF8String, a8mask, (unsigned long)fa.length);
        }
    }
    NSData *flk = noFrag ? nil : nvmtl_varying_link(vf, ffx);
    const int pidLoc = noFrag ? -1 : nvmtl_mesh_primitive_id_location(vf);
    if (pidLoc >= 0 && !(flk = nvmtl_mesh_primitive_id_link(flk ?: ffx->_spirv, (uint32_t)pidLoc))) {
        endInflight(NO);
        return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: the [[primitive_id]] of the mesh function cannot be linked to %@", ff->_fname]);
    }
    const void *fsb = flk ? flk.bytes : ffx->_spirv.bytes; size_t fsl = flk ? flk.length : ffx->_spirv.length;
    uint32_t tpt = 0, tcps = 0; int prc;
    uint8_t *capBin = NULL; size_t capBinLen = 0;
    const BOOL wantCap = (canBinary && (fsc != NULL || outBlob != NULL));
    if (nvmtl_spirv_tess_info(vf->_spirv.bytes, vf->_spirv.length, &tpt, &tcps)) {
        if (d.tessellationFactorFormat != MTLTessellationFactorFormatHalf) {
            endInflight(NO);
            return nvmtl_fail(err, @"tess pipeline: REFUSED - tessellationFactorFormat is not Half");
        }
        NSDictionary *tr = nvmtl_function_reflection(vf)[@"tessellation"]; if (![tr isKindOfClass:[NSDictionary class]]) tr = nil;
        NSNumber *rn = [tr[@"control_point_count"] isKindOfClass:[NSNumber class]] ? tr[@"control_point_count"] : nil;
        NSNumber *ra = [tr[@"amplification_count"] isKindOfClass:[NSNumber class]] ? tr[@"amplification_count"] : nil;
        NSDictionary *ri = [tr[@"instance_id"] isKindOfClass:[NSDictionary class]] ? tr[@"instance_id"] : nil;
        NSNumber *rl = [ri[@"location"] isKindOfClass:[NSNumber class]] ? ri[@"location"] : nil;
        NSDictionary *rb = [tr[@"base_instance"] isKindOfClass:[NSDictionary class]] ? tr[@"base_instance"] : nil;
        NSNumber *rbl = [rb[@"location"] isKindOfClass:[NSNumber class]] ? rb[@"location"] : nil;
        if (ra.unsignedIntValue > 1) { endInflight(NO); return nvmtl_fail(err, @"tess pipeline: REFUSED - vertex amplification with tessellation is not carried"); }
        uint32_t n = rn.unsignedIntValue ? rn.unsignedIntValue : tcps;
        if (rn.unsignedIntValue && tcps && rn.unsignedIntValue != tcps) {
            endInflight(NO);
            return nvmtl_fail(err, [NSString stringWithFormat:@"tess pipeline: REFUSED - %@ reflects %u control points and its module reads %u", vf->_fname, rn.unsignedIntValue, tcps]);
        }
        if (n > 32 || (!n && !tr)) {
            endInflight(NO);
            return nvmtl_fail(err, [NSString stringWithFormat:@"tess pipeline: REFUSED - %@ has no fixed control-point count in 0..32 (%u)", vf->_fname, n]);
        }
        if (!tr) nvlog("tess pipeline: %s has no reflection - its instance_id Location is inferred from the interface", vf->_fname.UTF8String ?: "?");
        float mf = (float)d.maxTessellationFactor; if (mf > 64.0f) mf = 64.0f; if (mf < 1.0f) mf = 1.0f;
        nvk_tess_desc td = { tpt, n, (uint32_t)d.tessellationPartitionMode, (uint32_t)d.tessellationOutputWindingOrder,
            (uint32_t)d.tessellationFactorStepFunction, d.isTessellationFactorScaleEnabled ? 1u : 0u, (uint32_t)d.tessellationControlPointIndexType,
            mf, rl ? rl.intValue : -1, rbl ? rbl.intValue : -1 };
        prc = nvmtl_vk_pipeline_create_rt_cap(vf->_spirv.bytes, vf->_spirv.length, fsb, fsl, &rt, vin.nattr ? &vin : NULL, rsc, &td, &ps->_p,
                                              wantCap ? &capBin : NULL, wantCap ? &capBinLen : NULL);
        if (prc && nvmtl_vk_tess_why()[0]) {
            free(capBin); endInflight(NO);
            return nvmtl_fail(err, [NSString stringWithFormat:@"tess pipeline: REFUSED - %@: %s", vf->_fname, nvmtl_vk_tess_why()]);
        }
    } else {
        prc = nvmtl_vk_pipeline_create_rt_cap(vf->_spirv.bytes, vf->_spirv.length, fsb, fsl, &rt, vin.nattr ? &vin : NULL, rsc, NULL, &ps->_p,
                                              wantCap ? &capBin : NULL, wantCap ? &capBinLen : NULL);
    }
    if (prc) {
        free(capBin);
        endInflight(NO);
        nvlog("pipeline FAILED: %s / %s — see the vk: line above for the VkResult", vf->_fname.UTF8String ?: "?", ff->_fname.UTF8String ?: "?");
        return nvmtl_fail(err, [NSString stringWithFormat:@"pipeline: vkCreateGraphicsPipelines FAILED (%@ / %@)", vf->_fname, ff->_fname]);
    }
    // Without an exported Vulkan binary, archive the verified pipeline key and rebuild on lookup.
    if (outBlob && havePsoKey && !(capBin && capBinLen)) *outBlob = [NSData data];
    if (capBin && capBinLen) {
        if (fsc && havePsoKey)
            (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_PSO_BINARY, psoKey, capBin, capBinLen,
                                NVMTL_FSC_PUT_ASYNC | (replaceFsc ? NVMTL_FSC_PUT_REPLACE : 0u));
        if (outBlob)
            *outBlob = [NSData dataWithBytes:capBin length:capBinLen];
        free(capBin);
    }
    nvmtl_render_keep_linked(ps, vf, ff);
    if (havePsoKey && fscActive) nvmtl_ram_rpso_put(ramKey, ps);
    endInflight(YES);
    if (canBinary && fsc && !outBlob) nvmtl_rcp_note_render(d, multi, unit, nil, psoKey);
    nvlog("newRenderPipelineStateWithDescriptor: -> %p (VkPipeline from %lu+%lu B of SPIR-V)",
          (__bridge void *)ps, (unsigned long)vf->_spirv.length, (unsigned long)ff->_spirv.length);
    return ps;
}

- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d error:(NSError **)err {
    return [self nvmtlBuildRenderPSO:d multiViewport:NO anyOffset:0 options:MTLPipelineOptionNone captureBlob:NULL outKey:NULL error:err];
}

- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d options:(MTLPipelineOption)o
                                                          reflection:(MTLAutoreleasedRenderPipelineReflection *)r error:(NSError **)err {
    id<MTLRenderPipelineState> ps = [self nvmtlBuildRenderPSO:d multiViewport:NO anyOffset:0 options:o captureBlob:NULL outKey:NULL error:err];
    MTLRenderPipelineDescriptor *rd = (ps && [(id)ps isKindOfClass:[NVMTLRenderPipelineState class]] && ((NVMTLRenderPipelineState *)ps)->_descriptor)
                                      ? ((NVMTLRenderPipelineState *)ps)->_descriptor : d;
    if (r) *r = ps ? (MTLRenderPipelineReflection *)nvmtl_render_reflection(rd) : nil;
    if (r && *r) nvmtl_gl_tag_reflection(*r, rd);
    return ps;
}

NSData *nvmtl_build_render_pso_blob_for_archive(id dev, MTLRenderPipelineDescriptor *d, uint8_t out_key[32], NSError **err) {
    if (!dev || !d) return nil;
    NSData *blob = nil;
    id<MTLRenderPipelineState> ps = [(NVMTLDevice *)dev nvmtlBuildRenderPSO:d multiViewport:NO anyOffset:0 options:MTLPipelineOptionNone captureBlob:&blob outKey:out_key error:err];
    return ps ? blob : nil;
}

- (NVMTLRenderPipelineState *)nvmtlTryReplaySamplerVariant:(MTLRenderPipelineDescriptor *)d multiViewport:(BOOL)multi anyOffset:(uint32_t)unit samplerKey:(NSData *)skey
                                                    outKey:(uint8_t[32])outKey hasKey:(BOOL *)hasKey {
    if (hasKey) *hasKey = NO;
    if (!d || !skey.length || !nvmtl_fscache_active() || !nvmtl_vk_pipeline_binary_active()) return nil;
    if (nvmtl_vk_init()) return nil;
    id<MTLFunction> vfn = d.vertexFunction, ffn = d.fragmentFunction;
    if (!vfn) return nil;
    int noFrag = (ffn == nil);
    if (noFrag) ffn = nvmtl_empty_fragment();
    if (![(id)vfn isKindOfClass:[NVMTLFunction class]] || ![(id)ffn isKindOfClass:[NVMTLFunction class]]) return nil;
    NVMTLFunction *vf = (NVMTLFunction *)vfn, *ff = (NVMTLFunction *)ffn;
    nvk_rt rt; memset(&rt, 0, sizeof rt); uint32_t a8mask = 0;
    rt.multi_viewport = multi; rt.any_unit = unit;
    if (nvmtl_logic_from(d, &rt)) return nil;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *ca = d.colorAttachments[i];
        if (ca.pixelFormat == MTLPixelFormatInvalid) continue;
        uint32_t svk = 0, sbpp = 0; int sa8 = 0;
        if (nvmtl_pixfmt(ca.pixelFormat, &svk, &sbpp, &sa8)) return nil;
        if (nvmtl_blend_from(ca, noFrag, sa8, rt.logic_op_enabled, &rt.blend[i])) return nil;
        if (sa8) {
            a8mask |= 1u << i;
            if (rt.blend[i].enabled) {
                rt.blend[i].src_rgb = nvmtl_a8_factor(rt.blend[i].src_alpha); rt.blend[i].dst_rgb = nvmtl_a8_factor(rt.blend[i].dst_alpha);
                rt.blend[i].op_rgb = rt.blend[i].op_alpha;
            }
        }
        rt.cfmt[i] = svk; rt.ncol = i + 1;
    }
    uint32_t dvk = 0, dasp = 0;
    MTLPixelFormat dpf = d.depthAttachmentPixelFormat != MTLPixelFormatInvalid ? d.depthAttachmentPixelFormat : d.stencilAttachmentPixelFormat;
    if (dpf != MTLPixelFormatInvalid && nvmtl_depthfmt(dpf, &dvk, &dasp)) return nil;
    rt.dfmt = nvmtl_pass_depth_format(dvk, d.stencilAttachmentPixelFormat); rt.discard = d.rasterizationEnabled ? 0u : 1u;
    rt.a2c = !noFrag && d.alphaToCoverageEnabled; rt.a2one = !noFrag && d.alphaToOneEnabled; rt.samples_off = nvmtl_samples_off(d);
    uint32_t rsc = (uint32_t)([d respondsToSelector:@selector(rasterSampleCount)] ? d.rasterSampleCount : d.sampleCount); if (!rsc) rsc = 1;
    nvk_vertex_input vin; memset(&vin, 0, sizeof vin);
    MTLVertexDescriptor *vd = d.vertexDescriptor;
    for (NSUInteger a = 0; vd && a < NVMTL_NVIN; a++) {
        MTLVertexAttributeDescriptor *ad = vd.attributes[a]; if (!ad || ad.format == MTLVertexFormatInvalid) continue;
        NSUInteger bi = ad.bufferIndex; if (bi >= NVMTL_NVIN) return nil;
        MTLVertexBufferLayoutDescriptor *ld = vd.layouts[bi];
        vin.attr[vin.nattr].location = (uint32_t)a; vin.attr[vin.nattr].buffer = (uint32_t)bi;
        vin.attr[vin.nattr].mtlfmt = (uint32_t)ad.format; vin.attr[vin.nattr].offset = (uint32_t)ad.offset; vin.nattr++;
        vin.layout[bi].stride = ld.stride == MTLBufferLayoutStrideDynamic ? NVMTL_STRIDE_DYNAMIC : (uint32_t)ld.stride;
        vin.layout[bi].step = (uint32_t)ld.stepFunction; vin.layout[bi].rate = (uint32_t)ld.stepRate;
    }
    uint8_t baseKey[32] = {0}, svKey[32] = {0};
    if (!nvmtl_compute_render_pso_key(d, vf, ff, &rt, vin.nattr ? &vin : NULL, rsc, a8mask, NULL, baseKey)) return nil;
    CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
    static const char tag[4] = {'S','V','P','1'};
    CC_SHA256_Update(&ctx, tag, 4);
    CC_SHA256_Update(&ctx, baseKey, 32);
    CC_SHA256_Update(&ctx, skey.bytes, (CC_LONG)skey.length);
    CC_SHA256_Final(svKey, &ctx);
    if (outKey) memcpy(outKey, svKey, 32);
    if (hasKey) *hasKey = YES;
    if (nvmtl_rcp_enough(svKey, YES)) return nil;
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    if (!fsc) return nil;
    nvmtl_fsc_slice_t sl = {0};
    if (!nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, svKey, &sl)) return nil;
    NVMTLRenderPipelineState *rps = [NVMTLRenderPipelineState new];
    int rrc = nvmtl_vk_replay_render_pso_binary(sl.data, sl.size, &rt, vin.nattr ? &vin : NULL, rsc, NULL, &rps->_p);
    size_t blen = sl.size;
    nvmtl_fsc_release(&sl);
    if (rrc != 0) return nil;
    nvk_blend_state blend = rt.blend[0]; uint32_t cvk = rt.cfmt[0];
    rps->_vname = vf->_fname; rps->_fname = ff->_fname;
    rps->_blend = [NSString stringWithFormat:@"%u rgb(%u,%u,op %u) a(%u,%u,op %u) mask %x fmt %u", blend.enabled, blend.src_rgb, blend.dst_rgb,
        blend.op_rgb, blend.src_alpha, blend.dst_alpha, blend.op_alpha, blend.write_mask, (unsigned)cvk];
    rps->_vdesc = @""; rps->_descriptor = [d copy];
    rps->_linkedVert = vf; rps->_linkedFrag = noFrag ? nil : ff;
    rps->_a8mask = a8mask; rps->_anyUnit = unit;
    nvlog("pipeline: FSCACHE SAMPLER VARIANT HIT (1-hop, 0 LLVM, %zu B) %s / %s",
          blen, vf->_fname.UTF8String ?: "?", ff->_fname.UTF8String ?: "?");
    return rps;
}
// Asynchronous pipeline builds share a bounded pool. A serial queue made an app that creates its pipelines up front
// (games, a browser's GPU process) wait for them one after another on one core.
// Width: one less than the physical cores (the performance cores on a CPU with two kinds), 1 to 8, and at most half
// the memory in GB: translating a large kernel alone peaks near 300 MB. NVMTL_PIPELINE_THREADS sets it; 1 is the old
// serial behaviour.
static int nvmtl_sysctl_int(const char *name) {
    int value = 0; size_t size = sizeof value;
    return sysctlbyname(name, &value, &size, NULL, 0) == 0 && size == sizeof value ? value : 0;
}
static NSInteger nvmtl_pipeline_compile_width(void) {
    /* Query hw.perflevel* directly (allowed in WebKit.GPUProcess.sb; hw.nperflevels is denied). */
    const int perf0_raw = nvmtl_sysctl_int("hw.perflevel0.physicalcpu");
    const int perf1_raw = nvmtl_sysctl_int("hw.perflevel1.physicalcpu");
    const int perf0 = (perf0_raw > 0 && perf1_raw > 0) ? perf0_raw : 0;
    int phys = nvmtl_sysctl_int("hw.physicalcpu");
    if (phys <= 0) phys = (int)NSProcessInfo.processInfo.activeProcessorCount;
    return (NSInteger)nvmtl_compile_worker_count(phys, perf0, NSProcessInfo.processInfo.physicalMemory,
                                                 getenv("NVMTL_PIPELINE_THREADS"));
}
static NSInteger nvmtl_library_compile_width(void) {
    const int perf0_raw = nvmtl_sysctl_int("hw.perflevel0.physicalcpu");
    const int perf1_raw = nvmtl_sysctl_int("hw.perflevel1.physicalcpu");
    const int perf0 = (perf0_raw > 0 && perf1_raw > 0) ? perf0_raw : 0;
    int phys = nvmtl_sysctl_int("hw.physicalcpu");
    if (phys <= 0) phys = (int)NSProcessInfo.processInfo.activeProcessorCount;
    const char *env = getenv("NVMTL_LIBRARY_THREADS");
    if (!env || !*env) env = getenv("NVMTL_PIPELINE_THREADS");
    return (NSInteger)nvmtl_compile_worker_count(phys, perf0, NSProcessInfo.processInfo.physicalMemory, env);
}
static NSOperationQueue *nvmtl_library_compile_queue(void) {
    static NSOperationQueue *queue; static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [NSOperationQueue new];
        queue.name = @"nvmtl.library.compile";
        queue.qualityOfService = NSQualityOfServiceUserInitiated;
        queue.maxConcurrentOperationCount = nvmtl_library_compile_width();
        nvlog("library compile: %ld asynchronous builds at a time", (long)queue.maxConcurrentOperationCount);
    });
    return queue;
}
static NSOperationQueue *nvmtl_pipeline_compile_queue(void) {
    static NSOperationQueue *queue; static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [NSOperationQueue new];
        queue.name = @"nvmtl.pipeline.compile";
        queue.qualityOfService = NSQualityOfServiceUserInitiated;   // what the completion handlers run at
        queue.maxConcurrentOperationCount = nvmtl_pipeline_compile_width();
        nvlog("pipeline compile: %ld asynchronous builds at a time", (long)queue.maxConcurrentOperationCount);
    });
    return queue;
}
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d completionHandler:(MTLNewRenderPipelineStateCompletionHandler)h {
    MTLRenderPipelineDescriptor *snapshot = [d copy];
    MTLNewRenderPipelineStateCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; id<MTLRenderPipelineState> ps = [self newRenderPipelineStateWithDescriptor:snapshot error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, e); });
    }}];
}
- (void)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)d options:(MTLPipelineOption)o
                           completionHandler:(MTLNewRenderPipelineStateWithReflectionCompletionHandler)h {
    MTLRenderPipelineDescriptor *snapshot = [d copy];
    MTLNewRenderPipelineStateWithReflectionCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; MTLRenderPipelineReflection *reflection = nil;
        id<MTLRenderPipelineState> ps = [self newRenderPipelineStateWithDescriptor:snapshot options:o reflection:&reflection error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, reflection, e); });
    }}];
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)fn options:(MTLPipelineOption)o
                                                        reflection:(MTLAutoreleasedComputePipelineReflection *)r error:(NSError **)err {
    id<MTLComputePipelineState> ps = [self newComputePipelineStateWithFunction:fn error:err];
    if (r) *r = ps ? (MTLComputePipelineReflection *)nvmtl_compute_reflection(fn) : nil;
    return ps;
}
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)fn completionHandler:(MTLNewComputePipelineStateCompletionHandler)h {
    MTLNewComputePipelineStateCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; id<MTLComputePipelineState> ps = [self newComputePipelineStateWithFunction:fn error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, e); });
    }}];
}
- (void)newComputePipelineStateWithFunction:(id<MTLFunction>)fn options:(MTLPipelineOption)o
                          completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)h {
    MTLNewComputePipelineStateWithReflectionCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; MTLComputePipelineReflection *reflection = nil;
        id<MTLComputePipelineState> ps = [self newComputePipelineStateWithFunction:fn options:o reflection:&reflection error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, reflection, e); });
    }}];
}

static NSString *nvmtl_tg_mismatch(id fn, NSUInteger ask, const char *who) {
    if (!ask || ![(id)fn isKindOfClass:[NVMTLFunction class]]) return nil;
    NSUInteger attr = nvmtl_air_max_tg((NVMTLFunction *)fn);
    if (!attr || attr == ask) return nil;
    return [NSString stringWithFormat:@"Kernel specified max total threads per threadgroup (%lu) must match %s specified max total threads "
            "per threadgroup (%lu) - \"%@\" REFUSED, as both real drivers refuse it", (unsigned long)attr, who, (unsigned long)ask, ((NVMTLFunction *)fn)->_fname];
}
static void nvmtl_log_compute_descriptor(MTLComputePipelineDescriptor *d) {
    if (!d) return;
    MTLLinkedFunctions *lf = d.linkedFunctions;
    unsigned long f = 0, p = 0, b = 0, g = 0;
    if (lf) {
        f = (unsigned long)lf.functions.count;
        b = (unsigned long)lf.binaryFunctions.count;
        g = (unsigned long)lf.groups.count;
        if ([lf respondsToSelector:@selector(privateFunctions)])
            p = (unsigned long)[(NSArray *)[lf valueForKey:@"privateFunctions"] count];
    }
    nvlog("computePipelineDescriptor: \"%s\" linked=%s functions=%lu private=%lu binary=%lu groups=%lu maxTG=%lu multWidth=%d",
          d.computeFunction.name.UTF8String ?: "(nil)", lf ? "YES" : "no", f, p, b, g,
          (unsigned long)d.maxTotalThreadsPerThreadgroup,
          (int)d.threadGroupSizeIsMultipleOfThreadExecutionWidth);
}
// Compute stage_in: the translator reads the layout from the last line of the AIR (wrapper StageInScope), so the function
// is copied with that line and every cache keyed on the AIR text keeps the layouts apart.
static id<MTLFunction> nvmtl_stage_in_function(MTLComputePipelineDescriptor *d, id<MTLFunction> f, NSError **err) {
    MTLStageInputOutputDescriptor *sd = d.stageInputDescriptor;
    NSMutableString *attrs = [NSMutableString string], *layouts = [NSMutableString string];
    unsigned na = 0, nl = 0; uint32_t used = 0; BOOL dynamic = NO, indexed = NO;
    for (NSUInteger a = 0; sd && a < 31; a++) {
        MTLAttributeDescriptor *ad = sd.attributes[a]; if (!ad || ad.format == MTLAttributeFormatInvalid || ad.bufferIndex >= 31) continue;
        [attrs appendFormat:@" %lu %lu %lu %lu", (unsigned long)a, (unsigned long)ad.bufferIndex, (unsigned long)ad.offset, (unsigned long)ad.format]; na++;
        if (used & (1u << ad.bufferIndex)) continue;
        used |= 1u << ad.bufferIndex;
        MTLBufferLayoutDescriptor *ld = sd.layouts[ad.bufferIndex];
        NSUInteger stride = ld.stride;
        if (stride == NSUIntegerMax) { stride = 256; dynamic = YES; }   // MTLBufferLayoutStrideDynamic: a stand-in, see nvmtl_compute_with_strides
        [layouts appendFormat:@" %lu %lu %lu %lu", (unsigned long)ad.bufferIndex, (unsigned long)stride, (unsigned long)ld.stepFunction, (unsigned long)ld.stepRate]; nl++;
        indexed |= ld.stepFunction == MTLStepFunctionThreadPositionInGridXIndexed || ld.stepFunction == MTLStepFunctionThreadPositionInGridYIndexed;
    }
    if (indexed) [layouts appendFormat:@" %lu %lu", (unsigned long)sd.indexBufferIndex, (unsigned long)sd.indexType];
    if (!na || ![(id)f isKindOfClass:[NVMTLFunction class]]) return f;
    if (dynamic) [layouts appendString:@" dynamic"];   // keeps the pipeline apart from one whose stride is the stand-in
    NVMTLFunction *fn = (NVMTLFunction *)f;
    NSString *air = nvmtl_fn_air(fn);
    if (!air) return nvmtl_fail(err, @"pipeline: compute stage_in needs the function's AIR");
    NVMTLFunction *s = [NVMTLFunction new];
    s->_stageInLayout = [NSString stringWithFormat:@"\n; nvmtl.stage_in %u%@ %u%@\n", na, attrs, nl, layouts];
    s->_air = [air stringByAppendingString:s->_stageInLayout];
    nvlog("compute stage_in layout:%s (index buffer %lu, index type %lu)", [s->_stageInLayout stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String,
          (unsigned long)sd.indexBufferIndex, (unsigned long)sd.indexType);
    s->_fname = fn->_fname; s->_stage = fn->_stage; s->_fc = fn->_fc; s->_fcv = fn->_fcv; s->_specName = fn->_specName;
    s->_lib = fn->_lib; s->_needsLink = fn->_needsLink;
    s->_airBitcode = [s->_air dataUsingEncoding:NSUTF8StringEncoding]; s->_isLinked = YES;
    return s;
}
static BOOL nvmtl_stage_in_is_dynamic(MTLComputePipelineDescriptor *d) {
    MTLStageInputOutputDescriptor *sd = d.stageInputDescriptor;
    for (NSUInteger a = 0; sd && a < 31; a++) {
        MTLAttributeDescriptor *ad = sd.attributes[a];
        if (ad && ad.format != MTLAttributeFormatInvalid && ad.bufferIndex < 31 && sd.layouts[ad.bufferIndex].stride == NSUIntegerMax) return YES;
    }
    return NO;
}
/* The pipeline of `base`, whose stage_in has dynamic strides, for the strides of the encoder. Strides are constants of the shader. */
NVMTLComputePipelineState *nvmtl_compute_with_strides(NVMTLComputePipelineState *base, NSDictionary<NSNumber *, NSNumber *> *strides) {
    MTLComputePipelineDescriptor *d = [base->_dynDesc copy];
    MTLStageInputOutputDescriptor *sd = d.stageInputDescriptor;
    NSMutableString *key = [NSMutableString stringWithString:@"strides"];
    for (NSUInteger a = 0; a < 31; a++) {
        MTLAttributeDescriptor *ad = sd.attributes[a];
        if (!ad || ad.format == MTLAttributeFormatInvalid || ad.bufferIndex >= 31 || sd.layouts[ad.bufferIndex].stride != NSUIntegerMax) continue;
        NSNumber *st = strides[@(ad.bufferIndex)];
        if (!st || st.unsignedLongLongValue > UINT32_MAX) return nil;
        [key appendFormat:@" %lu:%@", (unsigned long)ad.bufferIndex, st];
        sd.layouts[ad.bufferIndex].stride = st.unsignedIntegerValue;
    }
    @synchronized (base) {
        if (!base->_samplerVariants) base->_samplerVariants = [NSMutableDictionary new];
        NVMTLComputePipelineState *ps = base->_samplerVariants[key];
        if (ps) return (id)ps == [NSNull null] ? nil : ps;
        NSError *e = nil;
        ps = (NVMTLComputePipelineState *)[gNVMTLMainDevice newComputePipelineStateWithDescriptor:d options:MTLPipelineOptionNone reflection:nil error:&e];
        if (!ps) nvlog("compute stage_in %s: %s", key.UTF8String, e.localizedDescription.UTF8String ?: "?");
        base->_samplerVariants[key] = ps ?: (id)[NSNull null];
        return ps;
    }
}
static MTLSize nvmtl_required_threads(MTLComputePipelineDescriptor *d) {
    if (@available(macOS 26.0, *)) return d.requiredThreadsPerThreadgroup;
    return MTLSizeMake(0, 0, 0);
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)d options:(MTLPipelineOption)o
                                                          reflection:(MTLAutoreleasedComputePipelineReflection *)r error:(NSError **)err {
    nvmtl_log_compute_descriptor(d);
    id<MTLFunction> glf = nil;
    if (nvmtl_gl_is_apple_gl_function(d.computeFunction)) {   // Apple's OpenGL runs tessellation and vertex work as kernels
        id<MTLFunction> mine = nvmtl_gl_function(d.computeFunction, err);
        if (r) *r = nil;
        if (!mine) return nil;
        d = [d copy];
        d.computeFunction = glf = mine;
    }
    if (!nvmtl_fscache_active() && (o & MTLPipelineOptionFailOnBinaryArchiveMiss)) {
        NSString *why = nvmtl_archive_refusal(d.binaryArchives, nvmtl_archive_key_compute(d.computeFunction));
        if (why) { if (r) *r = nil; if (err) *err = nvmtl_archive_miss_error(@"compute pipeline"); return nil; }
        o &= ~MTLPipelineOptionFailOnBinaryArchiveMiss;
    }
    id<MTLFunction> kfn = d.computeFunction;
    if (!nvmtl_fscache_active() && !d.stageInputDescriptor) {
        NSError *le = nil; kfn = nvmtl_link_kernel(d, &le);
        if (!kfn) { if (err) *err = le; if (r) *r = nil; return nil; }
    }
    if (!(kfn = nvmtl_stage_in_function(d, kfn, err))) { if (r) *r = nil; return nil; }
    NSString *tgWhy = nvmtl_tg_mismatch(kfn, d.maxTotalThreadsPerThreadgroup, "compute pipeline");
    if (tgWhy) { if (r) *r = nil; return nvmtl_fail(err, tgWhy); }
    id<MTLComputePipelineState> ps = [self nvmtlBuildComputePSO:kfn archives:d.binaryArchives options:o
                                                            icb:d.supportIndirectCommandBuffers
                                                           askT:d.maxTotalThreadsPerThreadgroup
                                                       required:nvmtl_required_threads(d)
                                                          label:d.label
                                                linkedFunctions:d.linkedFunctions
                                             preloadedLibraries:d.preloadedLibraries
                                                    captureBlob:NULL outKey:NULL error:err];
    if (ps && nvmtl_stage_in_is_dynamic(d)) ((NVMTLComputePipelineState *)ps)->_dynDesc = [d copy];
    if (r) *r = ps ? (MTLComputePipelineReflection *)nvmtl_compute_reflection(((NVMTLComputePipelineState *)ps)->_function ?: kfn) : nil;
    if (r && *r && glf) nvmtl_gl_tag_compute_reflection(*r, glf);
    return ps;
}
- (void)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)d options:(MTLPipelineOption)o
                            completionHandler:(MTLNewComputePipelineStateWithReflectionCompletionHandler)h {
    MTLComputePipelineDescriptor *snapshot = [d copy];
    MTLNewComputePipelineStateWithReflectionCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; MTLComputePipelineReflection *reflection = nil;
        id<MTLComputePipelineState> ps = [self newComputePipelineStateWithDescriptor:snapshot options:o reflection:&reflection error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, reflection, e); });
    }}];
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)d error:(NSError **)err {
    nvlog("cpdesc: withDescriptor:error: -> options route");
    return [self newComputePipelineStateWithDescriptor:d options:MTLPipelineOptionNone reflection:nil error:err];
}
- (void)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)d
                            completionHandler:(MTLNewComputePipelineStateCompletionHandler)h {
    MTLComputePipelineDescriptor *snapshot = [d copy];
    MTLNewComputePipelineStateCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; id<MTLComputePipelineState> ps = [self newComputePipelineStateWithDescriptor:snapshot options:MTLPipelineOptionNone reflection:nil error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, e); });
    }}];
}
- (BOOL)supportsFunctionPointers { return YES; }
- (BOOL)supportsFunctionPointersFromRender { return YES; }
- (BOOL)supportsDynamicLibraries { return YES; }
- (BOOL)supportsRenderDynamicLibraries { return YES; }
- (id<MTLDynamicLibrary>)newDynamicLibrary:(id<MTLLibrary>)lib error:(NSError **)err { return nvmtl_new_dylib(lib, err); }
- (id<MTLDynamicLibrary>)newDynamicLibraryWithURL:(NSURL *)url error:(NSError **)err { return nvmtl_new_dylib_url(url, err); }
- (BOOL)supportsBinaryArchives { return YES; }
- (BOOL)supportsVertexAmplificationCount:(NSUInteger)n { return n == 1; }
- (BOOL)supportsTileShaders { return NO; }
- (void)unloadShaderCaches {
    nvmtl_ram_caches_clear();
    nvmtl_fsc_t *fsc = nvmtl_fsc_global_if_init();
    if (fsc) nvmtl_fsc_unload(fsc);
}
typedef struct {
    uint32_t hits;
    uint32_t misses;
} NVMTLCacheStats;

static inline uint32_t nvmtl_sat_u32(uint64_t v) { return v > UINT32_MAX ? UINT32_MAX : (uint32_t)v; }

- (NVMTLCacheStats)libraryCacheStats {
    nvmtl_fsc_stats_t st;
    memset(&st, 0, sizeof st);
    (void)nvmtl_fsc_runtime_stats(&st);
    uint64_t lh = 0, lm = 0, ph = 0, pm = 0;
    nvmtl_ram_cache_stats(&lh, &lm, &ph, &pm);
    NVMTLCacheStats r;
    r.hits   = nvmtl_sat_u32(lh + st.hits_ro + st.hits_rw + st.hits_pending);
    r.misses = nvmtl_sat_u32(lm + st.misses);
    return r;
}
- (NVMTLCacheStats)pipelineCacheStats {
    nvmtl_fsc_stats_t st;
    memset(&st, 0, sizeof st);
    (void)nvmtl_fsc_runtime_stats(&st);
    uint64_t lh = 0, lm = 0, ph = 0, pm = 0;
    nvmtl_ram_cache_stats(&lh, &lm, &ph, &pm);
    NVMTLCacheStats r;
    r.hits   = nvmtl_sat_u32(ph + st.hits_ro + st.hits_rw + st.hits_pending);
    r.misses = nvmtl_sat_u32(pm + st.misses);
    return r;
}
- (NSDictionary *)nvmtlLibraryCacheStats {
    nvmtl_fsc_stats_t st;
    memset(&st, 0, sizeof st);
    (void)nvmtl_fsc_runtime_stats(&st);
    uint64_t lh = 0, lm = 0, ph = 0, pm = 0;
    nvmtl_ram_cache_stats(&lh, &lm, &ph, &pm);
    return @{
        @"hits_ro": @(st.hits_ro),
        @"hits_rw": @(st.hits_rw),
        @"hits_pending": @(st.hits_pending),
        @"misses": @(st.misses),
        @"bytes_ro": @(st.bytes_ro),
        @"bytes_rw": @(st.bytes_rw),
        @"entry_count": @(st.entry_count),
        @"ram_hits": @(lh),
        @"ram_misses": @(lm),
    };
}
- (NSDictionary *)nvmtlPipelineCacheStats {
    nvmtl_fsc_stats_t st;
    memset(&st, 0, sizeof st);
    (void)nvmtl_fsc_runtime_stats(&st);
    uint64_t lh = 0, lm = 0, ph = 0, pm = 0;
    nvmtl_ram_cache_stats(&lh, &lm, &ph, &pm);
    return @{
        @"hits_ro": @(st.hits_ro),
        @"hits_rw": @(st.hits_rw),
        @"hits_pending": @(st.hits_pending),
        @"misses": @(st.misses),
        @"bytes_ro": @(st.bytes_ro),
        @"bytes_rw": @(st.bytes_rw),
        @"entry_count": @(st.entry_count),
        @"ram_hits": @(ph),
        @"ram_misses": @(pm),
    };
}
- (const void *)getShaderCacheKeys {
    return NULL;
}
- (id<MTLBinaryArchive>)newBinaryArchiveWithDescriptor:(MTLBinaryArchiveDescriptor *)d error:(NSError **)err { return nvmtl_new_binary_archive(d, err); }
- (BOOL)supportsShaderBarycentricCoordinates { return nvmtl_vk_has_barycentric() != 0; }
- (BOOL)areBarycentricCoordsSupported { return nvmtl_vk_has_barycentric() != 0; }
- (BOOL)supportsPrimitiveMotionBlur { return NO; }
- (NSMutableDictionary *)copyIOSurfaceSharedTextureProperties:(MTLTextureDescriptor *)d {
    const char *why = NULL; uint32_t vkf = 0, bpp = 0; int a8 = 0; MTLPixelFormat f = d ? d.pixelFormat : MTLPixelFormatInvalid;
    if (!d) why = "no descriptor";
    else if (d.textureType != MTLTextureType2D) why = "not a 2D texture";
    else if (d.mipmapLevelCount != 1) why = "mipmapped";
    else if (d.sampleCount > 1 || d.arrayLength != 1 || d.depth != 1) why = "multisampled, arrayed or deep";
    else if (!d.width || !d.height || d.width > 16384 || d.height > 16384) why = "size out of range";
    else if (f == MTLPixelFormatDepth16Unorm || f == MTLPixelFormatDepth32Float || f == MTLPixelFormatStencil8 || f == MTLPixelFormatDepth24Unorm_Stencil8
             || f == MTLPixelFormatDepth32Float_Stencil8 || f == MTLPixelFormatX32_Stencil8 || f == MTLPixelFormatX24_Stencil8) why = "a depth/stencil format";
    else if (f >= 130 && f < 250) why = "a block-compressed or subsampled format";
    else if (nvmtl_pixfmt(f, &vkf, &bpp, &a8) || !bpp) why = "a pixel format this driver cannot make";
    if (why) {
        nvlog("copyIOSurfaceSharedTextureProperties: fmt %lu %lux%lu type %lu mips %lu -> nil (%s; apps3)", (unsigned long)f,
              (unsigned long)(d ? d.width : 0), (unsigned long)(d ? d.height : 0), (unsigned long)(d ? d.textureType : 0), (unsigned long)(d ? d.mipmapLevelCount : 0), why);
        return nil; }
    size_t row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, (size_t)d.width * bpp);
    size_t alloc = IOSurfaceAlignProperty(kIOSurfaceAllocSize, row * (size_t)d.height);
    NSMutableDictionary *p = [@{ (__bridge NSString *)kIOSurfaceWidth: @(d.width), (__bridge NSString *)kIOSurfaceHeight: @(d.height),
                                 (__bridge NSString *)kIOSurfaceBytesPerElement: @(bpp), (__bridge NSString *)kIOSurfaceBytesPerRow: @(row),
                                 (__bridge NSString *)kIOSurfaceAllocSize: @(alloc) } mutableCopy];
    nvlog("copyIOSurfaceSharedTextureProperties: fmt %lu %lux%lu -> %zu B/row, %zu B (apps1)", (unsigned long)f, (unsigned long)d.width, (unsigned long)d.height, row, alloc);
    return p;
}
- (id<MTLTexture>)newSharedTextureWithHandle:(MTLSharedTextureHandle *)h {
    id<MTLTexture> t = [super newSharedTextureWithHandle:h];
    BOOL ours = [(id)t isKindOfClass:[NVMTLTexture class]];
    if (ours) ((NVMTLTexture *)t)->_shareable = YES;
    nvlog("newSharedTextureWithHandle: %p -> %p%s", (__bridge void *)h, (__bridge void *)t, !t ? " (nil)" : ours ? " shareable" : " NOT ours - left as it is");
    return t;
}
- (id<MTLSharedEvent>)newSharedEventWithHandle:(MTLSharedEventHandle *)h {
    Class c = NSClassFromString(@"_MTLSharedEvent");
    id s = h && [c instancesRespondToSelector:@selector(initWithSharedEventHandle:)] ? ((id (*)(id, SEL, id))objc_msgSend)([c alloc], @selector(initWithSharedEventHandle:), h) : nil;
    return nvmtl_shared_event_import(self, s);
}
- (id<MTLSharedEvent>)newSharedEventWithMachPort:(unsigned int)port {
    Class c = NSClassFromString(@"_MTLSharedEvent");
    id s = port && [c instancesRespondToSelector:@selector(initWithMachPort:)] ? ((id (*)(id, SEL, unsigned int))objc_msgSend)([c alloc], @selector(initWithMachPort:), port) : nil;
    return nvmtl_shared_event_import(self, s);
}

- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)dd {
    NVMTLDepthStencilState *s = [NVMTLDepthStencilState new];
    s->_label = [dd.label copy];
    s->_write = dd.isDepthWriteEnabled ? 1 : 0;
    s->_compare = (int)dd.depthCompareFunction;
    MTLStencilDescriptor *sd[2] = { dd.frontFaceStencil, dd.backFaceStencil }; uint32_t *o[2] = { s->_sf, s->_sb };
    for (int f = 0; f < 2; f++) {
        MTLStencilDescriptor *x = sd[f];
        o[f][0] = x ? (uint32_t)x.stencilCompareFunction : 7u;   o[f][1] = x ? (uint32_t)x.stencilFailureOperation : 0u;
        o[f][2] = x ? (uint32_t)x.depthFailureOperation : 0u;    o[f][3] = x ? (uint32_t)x.depthStencilPassOperation : 0u;
        o[f][4] = x ? (uint32_t)(x.readMask & 0xffu) : 0xffu;   o[f][5] = x ? (uint32_t)(x.writeMask & 0xffu) : 0xffu;
        if (o[f][0] != 7u || o[f][1] || o[f][2] || o[f][3]) s->_stencil = 1;
    }
    nvlog("newDepthStencilStateWithDescriptor: -> %p (write %d, compare %d, stencil %d f{%u %u %u %u %x %x} b{%u %u %u %u %x %x})",
          (__bridge void *)s, s->_write, s->_compare, s->_stencil, s->_sf[0], s->_sf[1], s->_sf[2], s->_sf[3], s->_sf[4], s->_sf[5],
          s->_sb[0], s->_sb[1], s->_sb[2], s->_sb[3], s->_sb[4], s->_sb[5]);
    return s; }

static uint16_t nvmtl_assign_pixel_sampler_id(NSDictionary *state) {
    if (!state) return 0;
    static NSMutableArray<NSDictionary *> *table;
    static os_unfair_lock lk = OS_UNFAIR_LOCK_INIT;
    static int off = -1;
    if (off < 0) off = getenv("NVMTL_NO_SAMPKEY") != NULL;
    NSDictionary *norm = state;
    if (!off) {
        NSMutableDictionary *m = [state mutableCopy];
        m[@"lod_max_clamp"] = @65504.0f;
        norm = m;
    }
    os_unfair_lock_lock(&lk);
    if (!table) table = [NSMutableArray new];
    NSUInteger n = table.count;
    for (NSUInteger i = 0; i < n; i++) {
        if ([table[i] isEqual:norm]) {
            os_unfair_lock_unlock(&lk);
            return (uint16_t)(i + 1);
        }
    }
    uint16_t assigned = 0;
    if (n < 65534) {
        [table addObject:[norm copy]];
        assigned = (uint16_t)(n + 1);
    }
    os_unfair_lock_unlock(&lk);
    return assigned;
}

- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)sd {
    if (nvmtl_vk_init()) return nil;
    NVMTLSamplerState *s = [NVMTLSamplerState new];
    s->_label = [sd.label copy];
    if (!sd.normalizedCoordinates) {
        float minLod, maxLod;
        if (nvmtl_sampler_lod_clamps(sd.lodMinClamp, sd.lodMaxClamp, VK_LOD_CLAMP_NONE, &minLod, &maxLod)) return nil;
        NSArray *addresses=@[@"ClampToEdge",@"MirrorClampToEdge",@"Repeat",@"MirroredRepeat",@"ClampToZero",@"ClampToBorder"];
        NSArray *compare=@[@"None",@"Less",@"Equal",@"LessEqual",@"Greater",@"NotEqual",@"GreaterEqual",@"Always"];
        if(sd.sAddressMode>=addresses.count || sd.tAddressMode>=addresses.count || sd.rAddressMode>=addresses.count || sd.compareFunction>=compare.count) return nil;
        s->_pixelState=@{@"min_filter":sd.minFilter==MTLSamplerMinMagFilterLinear?@"Linear":@"Nearest",
            @"mag_filter":sd.magFilter==MTLSamplerMinMagFilterLinear?@"Linear":@"Nearest",
            @"mip_filter":(@[@"None",@"Nearest",@"Linear"])[MIN((NSUInteger)sd.mipFilter,2u)],
            @"address_mode_s":addresses[sd.sAddressMode],@"address_mode_t":addresses[sd.tAddressMode],@"address_mode_r":addresses[sd.rAddressMode],
            @"coordinates":@"Pixel",@"compare_function":compare[sd.compareFunction],@"max_anisotropy":@(sd.maxAnisotropy),
            @"lod_min_clamp":@(minLod),@"lod_max_clamp":@(maxLod),
            @"border_color":(@[@"TransparentBlack",@"OpaqueBlack",@"OpaqueWhite"])[MIN((NSUInteger)sd.borderColor,2u)],
            @"reduction":@"WeightedAverage",@"lod_bias":@0};
        s->_pixelId = nvmtl_assign_pixel_sampler_id(s->_pixelState);
        if (sd.supportArgumentBuffers) {
            nvmtl_sampler_desc pixel = { .min_filter = (uint32_t)sd.minFilter, .mag_filter = (uint32_t)sd.magFilter,
                .address_s = (uint32_t)sd.sAddressMode, .address_t = (uint32_t)sd.tAddressMode, .address_r = (uint32_t)sd.rAddressMode,
                .compare_function = (uint32_t)sd.compareFunction, .max_anisotropy = 1, .border_color = (uint32_t)sd.borderColor, .pixel = 1 };
            (void)nvmtl_vk_sampler_create_desc(&pixel, &s->_argS);
        }
#if !NVMTL_RELEASE
        nvlog("pixel sampler: %s",s->_pixelState.description.UTF8String);
#endif
    }
    int linear = (sd.minFilter == MTLSamplerMinMagFilterLinear || sd.magFilter == MTLSamplerMinMagFilterLinear);
    int repeat = (sd.sAddressMode == MTLSamplerAddressModeRepeat);
    int failed;
    if (sd.normalizedCoordinates && !getenv("NVMTL_NO_SAMPLER_CONTRACT")) {
        if ((NSUInteger)sd.minFilter > 1 || (NSUInteger)sd.magFilter > 1 || (NSUInteger)sd.mipFilter > 2 ||
            (NSUInteger)sd.sAddressMode > 5 || (NSUInteger)sd.tAddressMode > 5 || (NSUInteger)sd.rAddressMode > 5 ||
            (NSUInteger)sd.compareFunction > 7 || (NSUInteger)sd.borderColor > 2 || sd.maxAnisotropy < 1 || sd.maxAnisotropy > 16) return nil;
        nvmtl_sampler_desc request = { .min_filter = (uint32_t)sd.minFilter, .mag_filter = (uint32_t)sd.magFilter,
            .mip_filter = (uint32_t)sd.mipFilter, .address_s = (uint32_t)sd.sAddressMode, .address_t = (uint32_t)sd.tAddressMode,
            .address_r = (uint32_t)sd.rAddressMode, .compare_function = (uint32_t)sd.compareFunction,
            .max_anisotropy = (uint32_t)sd.maxAnisotropy, .border_color = (uint32_t)sd.borderColor,
            .lod_min = sd.lodMinClamp, .lod_max = sd.lodMaxClamp };
        if (@available(macOS 26.0, *)) { request.lod_bias = sd.lodBias; request.reduction = (uint32_t)sd.reductionMode; }
        failed = nvmtl_vk_sampler_create_desc(&request, &s->_s);
    } else
        failed = nvmtl_vk_sampler_create(linear, repeat, &s->_s);
    if (failed) { nvlog("newSamplerStateWithDescriptor: FAILED"); return nil; }
    nvlog("newSamplerStateWithDescriptor: -> %p (%s, %s)", (__bridge void *)s,
          linear ? "linear" : "nearest", repeat ? "repeat" : "clamp");
    return s; }

- (id<MTLComputePipelineState>)nvmtlBuildComputePSO:(id<MTLFunction>)fn archives:(NSArray *)archives options:(MTLPipelineOption)o
                                                icb:(BOOL)icb askT:(NSUInteger)askT required:(MTLSize)required label:(NSString *)label
                                    linkedFunctions:(MTLLinkedFunctions *)lfIn preloadedLibraries:(NSArray *)dylibs
                                        captureBlob:(NSData **)outBlob outKey:(uint8_t *)outKey error:(NSError **)err {
    if (err) *err = nil;
    if (outBlob) *outBlob = nil;
    if (nvmtl_vk_init()) return nvmtl_fail(err, @"newComputePipelineState: Vulkan is not up in this process");
    if (fn && ![(id)fn isKindOfClass:[NVMTLFunction class]])
        return nvmtl_fail(err, [NSString stringWithFormat:
            @"newComputePipelineState: REFUSED - this function is not ours: %s", object_getClassName(fn)]);
    NVMTLFunction *f = (NVMTLFunction *)fn;
    NVMTLFunction *origF = f;
#if !NVMTL_RELEASE
    {
        FILE *lg = nvmtl_log_begin();
        if (lg) {
            fprintf(lg, "pid %d NVMTL: computePipelineFromFunction: \"%s\" needsLink=%s\n", getpid(),
                    f ? f->_fname.UTF8String : "(nil)", (f && f->_needsLink) ? "YES" : "no");
            nvmtl_log_end(lg);
        }
    }
#endif
    const BOOL fscActive = nvmtl_fscache_active() != 0;
    if (!fscActive && f && (f->_needsLink || nvmtl_linked_functions_has_any(lfIn) || dylibs.count)) {
        NSError *le = nil; id<MTLFunction> lk = nvmtl_link_stage(fn, lfIn, dylibs, &le);
        if (!lk) { if (err) *err = le; return nil; }
        f = (NVMTLFunction *)lk; fn = lk;
    }
    if (!f) return nvmtl_fail(err, @"newComputePipelineState: nil function");
    if (f.functionType != MTLFunctionTypeKernel) {
        nvlog("newComputePipelineState: \"%s\" is a %s, not a kernel — REFUSED",
              f->_fname.UTF8String, f->_stage.length ? f->_stage.UTF8String : "non-kernel");
        if (err) *err = [NSError errorWithDomain:MTLLibraryErrorDomain code:MTLLibraryErrorCompileFailure
                                        userInfo:@{ NSLocalizedDescriptionKey: @"function is not a kernel" }];
        return nil;
    }
    const MTLSize stated = required.width ? nvmtl_air_required_tg(f) : MTLSizeMake(0, 0, 0);
    if (stated.width && (required.width != stated.width || required.height != stated.height || required.depth != stated.depth))   // MSL 5.1.3: creation fails
        return nvmtl_fail(err, [NSString stringWithFormat:@"\"%@\" requires %lux%lux%lu threads per threadgroup, the pipeline descriptor asks for %lux%lux%lu", f->_fname,
            (unsigned long)stated.width, (unsigned long)stated.height, (unsigned long)stated.depth, (unsigned long)required.width, (unsigned long)required.height, (unsigned long)required.depth]);
    // Machine code compiled ahead of time (NVMTLSass.m), from the linker or looked up for this function, runs
    // instead of a Vulkan pipeline, which is then never built for it.
    id sass = f->_sassKernel ?: nvmtl_sass_kernel_for_function(f);
    if (sass && !outBlob) {
        NVMTLComputePipelineState *ps = [NVMTLComputePipelineState new];
        ps->_function = f; ps->_attrT = nvmtl_air_max_tg(f); ps->_sassKernel = sass; ps->_sassOnly = YES;
        ps->_icb = icb; ps->_askT = askT; ps->_required = required; ps->_label = [label copy];
        nvlog("newComputePipelineStateWithFunction: %s -> %p from compiled machine code",
              f->_fname.UTF8String, (__bridge void *)ps);
        return ps;
    }

    uint8_t psoKey[32] = {0}, stageKey[32] = {0}, ramKey[32] = {0};
    const BOOL havePsoKey = nvmtl_compute_compute_pso_key_ex(f, lfIn, dylibs, psoKey);
    const BOOL haveStageKey = nvmtl_fn_stage_key(f, stageKey);
    if (havePsoKey) nvmtl_compute_ram_cpso_key(psoKey, icb, askT, required, label, ramKey);
    if (outKey && havePsoKey) memcpy(outKey, psoKey, 32);
    if (nvmtl_rcp_enough(psoKey, havePsoKey)) return nil;

    const BOOL failOnMiss = (o & MTLPipelineOptionFailOnBinaryArchiveMiss) != 0;
    nvmtl_fsc_t *fsc = fscActive ? nvmtl_fsc_global() : NULL;
    const BOOL canBinary = (havePsoKey && fscActive && nvmtl_vk_pipeline_binary_active());

    const uint8_t *psoKeyPtr = psoKey;
    const BOOL external = havePsoKey && (nvmtl_linked_functions_has_any(lfIn) || dylibs.count);
    NSData *reflKey = external ? [NSData dataWithBytes:psoKey length:32] : haveStageKey ? [NSData dataWithBytes:stageKey length:32] : nil;
    NSArray *tableFnsCopy = nvmtl_linked_all_table_fns(lfIn);
    MTLLinkedFunctions *lfCopy = lfIn ? [lfIn copy] : nil;
    NSArray *dylibsCopy = dylibs.count ? [dylibs copy] : nil;
    NSArray *archivesCopy = archives.count ? [archives copy] : nil;
    NVMTLComputePipelineState *(^finishReplay)(NSData *blob) = ^NVMTLComputePipelineState *(NSData *blob) {
        NVMTLComputePipelineState *cps = [NVMTLComputePipelineState new];
        if (nvmtl_vk_replay_compute_pso_binary(blob.bytes, blob.length, psoKeyPtr, &cps->_p) != 0)
            return nil;
        cps->_p.ag_owner = (__bridge const void *)cps;
        cps->_function = f;
        if (external) {   // the same function, answering with what was found out when it was linked with these
            NVMTLFunction *own = cps->_function = [NVMTLFunction new];
            own->_fname = f->_fname; own->_stage = f->_stage; own->_air = f->_air; own->_airBitcode = f->_airBitcode; own->_airFlags = f->_airFlags; own->_fc = f->_fc;
            own->_lib = f->_lib; own->_fcv = f->_fcv; own->_specName = f->_specName; own->_stageInLayout = f->_stageInLayout;
            own->_needsLink = f->_needsLink; own->_isLinked = f->_isLinked; own->_hashSpirv = f->_hashSpirv; own->_spirv = f->_spirv;
            own->_reflKey = reflKey;
        }
        cps->_origFunction = origF;
        cps->_linkedFunctions = lfCopy;
        cps->_preloadedLibraries = dylibsCopy;
        cps->_archives = archivesCopy;
        cps->_attrT = nvmtl_air_max_tg(f);
        cps->_icb = icb; cps->_askT = askT; cps->_required = required; cps->_label = [label copy];
        cps->_tableFns = tableFnsCopy;
        return cps;
    };

    /* Tier 1 (mandatory first when FailOnBinaryArchiveMiss is set): check archives. */
    if (archives.count && canBinary && !outBlob) {
        NSData *arcBlob = nil;
        if (nvmtl_archive_fetch_pso_binary(archives, psoKey, &arcBlob) && arcBlob.length) {
            nvmtl_archive_seed_refl(archives, f);
            /* Also seed CSP1 from the archive into fscache so arbitrary TG sizes work with 0 libLLVM/libxlate! */
            if (haveStageKey && fsc) {
                uint8_t csk[32];
                CC_SHA256_CTX sctx; CC_SHA256_Init(&sctx);
                static const char stag[4] = {'C','S','P','1'};
                CC_SHA256_Update(&sctx, stag, 4); CC_SHA256_Update(&sctx, stageKey, 32);
                CC_SHA256_Final(csk, &sctx);
                NSData *csp = nil;
                if (nvmtl_archive_fetch_function_spv(archives, csk, &csp) && csp.length) {
                    (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, csk, csp.bytes, csp.length, NVMTL_FSC_PUT_ASYNC);
                }
            }
            NVMTLComputePipelineState *cps = finishReplay(arcBlob);
            if (cps) {
                nvmtl_ram_cpso_put(ramKey, cps);
                nvlog("computePipeline: BINARY ARCHIVE HIT (1-hop, 0 SPIR-V, %lu B) %s",
                      (unsigned long)arcBlob.length, f->_fname.UTF8String ?: "?");
                return cps;
            }
        }
        if (failOnMiss && !nvmtl_archive_lists(archives, nvmtl_hex_of_key32(psoKey))) {
            if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorCompilationFailure
                                            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"binary archive miss: compute PSO (%@) not in descriptor.binaryArchives", f->_fname]}];
            return nil;
        }
    } else if (failOnMiss && !(havePsoKey && nvmtl_archive_lists(archives, nvmtl_hex_of_key32(psoKey)))) {
        NSString *why = nvmtl_archive_refusal(archives, nvmtl_archive_key_compute(fn));
        if (why) {
            if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorCompilationFailure
                                            userInfo:@{NSLocalizedDescriptionKey: why}];
            return nil;
        }
    }

    /* Tier 0: 16-shard in-RAM compute PSO cache. */
    if (havePsoKey && fscActive && !outBlob) {
        NVMTLComputePipelineState *ramHit = nvmtl_ram_cpso_get(ramKey);
        if (ramHit) return ramHit;
    }

    /* Tier 2: nvmtl_fscache (RO system + RW user) 1-hop VK_KHR_pipeline_binary replay! */
    BOOL replaceFsc = NO;
    if (canBinary && fsc) {
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, psoKey, &sl)) {
            NSData *blob = [NSData dataWithBytes:sl.data length:sl.size];
            nvmtl_fsc_release(&sl);
            NVMTLComputePipelineState *cps = finishReplay(blob);
            if (cps) {
                if (outBlob) { *outBlob = blob; return cps; }
                nvmtl_ram_cpso_put(ramKey, cps);
                nvlog("computePipeline: FSCACHE BINARY HIT (1-hop, 0 SPIR-V, %lu B) %s",
                      (unsigned long)blob.length, f->_fname.UTF8String ?: "?");
                return cps;
            }
            replaceFsc = YES;
        }
    }

    NVMTL_COMPILE_OF_PROGRAM;
    /* Tier 3: Cold miss — coalesce concurrent compiles via nvmtl_fsc_inflight. */
    nvmtl_fsc_inflight_t *ift = (canBinary && fsc) ? nvmtl_fsc_inflight_table(fsc) : NULL;
    __block nvmtl_fsc_inflight_token_t ifTok = {0};
    nvmtl_fsc_inflight_status_t ifStatus = NVMTL_FSC_INFLIGHT_OWNER;
    if (ift) {
        ifStatus = nvmtl_fsc_inflight_begin(ift, NVMTL_FSC_REC_PSO_BINARY, psoKey, &ifTok, NULL, NULL);
        if (ifStatus == NVMTL_FSC_INFLIGHT_DONE) {
            if (!outBlob) {
                NVMTLComputePipelineState *r2 = nvmtl_ram_cpso_get(ramKey);
                if (r2) return r2;
            }
            nvmtl_fsc_slice_t sl2 = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, psoKey, &sl2)) {
                NSData *b2 = [NSData dataWithBytes:sl2.data length:sl2.size];
                nvmtl_fsc_release(&sl2);
                NVMTLComputePipelineState *cps2 = finishReplay(b2);
                if (cps2) {
                    if (outBlob) *outBlob = b2;
                    else nvmtl_ram_cpso_put(ramKey, cps2);
                    return cps2;
                }
                replaceFsc = YES;
            }
        }
    }
    void (^endInflight)(BOOL) = ^(BOOL ok) {
        if (ift && ifStatus == NVMTL_FSC_INFLIGHT_OWNER) {
            nvmtl_fsc_inflight_end(ift, &ifTok, ok ? 0 : -1, NULL);
        }
    };

    NVMTLFunction *const unlinked = f;
    if (fscActive && (f->_needsLink || nvmtl_linked_functions_has_any(lfIn) || dylibs.count)) {
        NSError *le = nil;
        id<MTLFunction> lk = nvmtl_link_stage(f, lfIn, dylibs, &le);
        if (!lk) { endInflight(NO); if (err) *err = le; return nil; }
        f = (NVMTLFunction *)lk; fn = lk;
        if (f->_sassKernel && !outBlob) {
            endInflight(NO);
            NVMTLComputePipelineState *ps = [NVMTLComputePipelineState new];
            ps->_function = f; ps->_attrT = nvmtl_air_max_tg(f); ps->_sassKernel = f->_sassKernel; ps->_sassOnly = YES;
            ps->_icb = icb; ps->_askT = askT; ps->_required = required; ps->_label = [label copy];
            return ps;
        }
    }
    if (!nvmtl_fn_ensure_spirv(f, err) || !f->_spirv.length) {
        if (f->_needsLink) {
            NSError *le = nil;
            id<MTLFunction> lk = nvmtl_link_stage(f, lfIn, dylibs, &le);
            if (!lk || !nvmtl_fn_ensure_spirv((NVMTLFunction *)lk, err) || !((NVMTLFunction *)lk)->_spirv.length) {
                endInflight(NO);
                if (err && !*err) *err = le ?: [NSError errorWithDomain:@"NVMTL" code:1 userInfo:@{NSLocalizedDescriptionKey: @"newComputePipelineState: function has no SPIR-V"}];
                return nil;
            }
            f = (NVMTLFunction *)lk; fn = lk;
        } else {
            endInflight(NO);
            if (err && *err) return nil;   // keep the compiler's own message
            return nvmtl_fail(err, @"newComputePipelineState: function has no SPIR-V");
        }
    }
    if (f != unlinked) f->_reflKey = reflKey;
    uint8_t cspStageKey[32] = {0};
    const BOOL haveCspStageKey = nvmtl_fn_stage_key(f, cspStageKey);

    NVMTLComputePipelineState *ps = [NVMTLComputePipelineState new];
    ps->_function = f;
    ps->_origFunction = origF;
    ps->_linkedFunctions = lfCopy;
    ps->_preloadedLibraries = dylibsCopy;
    ps->_archives = archivesCopy;
    ps->_attrT = nvmtl_air_max_tg(f);
    ps->_icb = icb; ps->_askT = askT; ps->_required = required; ps->_label = [label copy];
    ps->_tableFns = tableFnsCopy;
    uint8_t *capBin = NULL; size_t capBinLen = 0;
    const BOOL wantCap = (canBinary && (fsc != NULL || outBlob != NULL));
    if (nvmtl_vk_compute_pipeline_create_cap(f->_spirv.bytes, f->_spirv.length,
                                             havePsoKey ? psoKey : NULL,
                                             haveCspStageKey ? cspStageKey : (haveStageKey ? stageKey : NULL),
                                             &ps->_p,
                                             wantCap ? &capBin : NULL,
                                             wantCap ? &capBinLen : NULL)) {
        free(capBin);
        endInflight(NO);
        return nvmtl_fail(err, @"newComputePipelineState: vkCreateComputePipelines FAILED");
    }
    ps->_p.ag_owner = (__bridge const void *)ps;
    // Without an exported Vulkan binary, archive the verified pipeline key and rebuild on lookup.
    if (outBlob && havePsoKey && !(capBin && capBinLen)) *outBlob = [NSData data];
    if (capBin && capBinLen) {
        if (fsc && havePsoKey)
            (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_PSO_BINARY, psoKey, capBin, capBinLen,
                                NVMTL_FSC_PUT_ASYNC | (replaceFsc ? NVMTL_FSC_PUT_REPLACE : 0u));
        if (outBlob)
            *outBlob = [NSData dataWithBytes:capBin length:capBinLen];
        free(capBin);
    }
    if (havePsoKey && fscActive) nvmtl_ram_cpso_put(ramKey, ps);
    endInflight(YES);
    if (canBinary && fsc && !outBlob) nvmtl_rcp_note_compute(origF, psoKey);
    nvlog("newComputePipelineStateWithFunction: %s -> %p (%lu B of SPIR-V)",
          f->_fname.UTF8String, (__bridge void *)ps, (unsigned long)f->_spirv.length);
    nvmtl_vendor_attach_sass(self, ps, f);
    { id apple = nvmtl_vendor_apple_pipeline(self, f); if (apple && !outBlob) return apple; }
    return ps;
}

- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)fn error:(NSError **)err {
    return [self nvmtlBuildComputePSO:fn archives:nil options:MTLPipelineOptionNone icb:NO askT:0 required:MTLSizeMake(0, 0, 0) label:nil
                      linkedFunctions:nil preloadedLibraries:nil captureBlob:NULL outKey:NULL error:err];
}

NSData *nvmtl_build_compute_pso_blob_for_archive(id dev, MTLComputePipelineDescriptor *d, uint8_t out_key[32], NSError **err) {
    if (!dev || !d) return nil;
    id<MTLFunction> kfn = d.computeFunction;
    if (!nvmtl_fscache_active() && !d.stageInputDescriptor) {
        NSError *le = nil; kfn = nvmtl_link_kernel(d, &le);
        if (!kfn) { if (err) *err = le; return nil; }
    }
    if (!(kfn = nvmtl_stage_in_function(d, kfn, err))) return nil;
    NSData *blob = nil;
    id<MTLComputePipelineState> ps = [(NVMTLDevice *)dev nvmtlBuildComputePSO:kfn archives:nil options:MTLPipelineOptionNone
                                                                          icb:d.supportIndirectCommandBuffers
                                                                         askT:d.maxTotalThreadsPerThreadgroup
                                                                     required:nvmtl_required_threads(d)
                                                                        label:d.label
                                                              linkedFunctions:d.linkedFunctions
                                                           preloadedLibraries:d.preloadedLibraries
                                                                  captureBlob:&blob outKey:out_key error:err];
    return ps ? blob : nil;
}

- (BOOL)supportsRaytracing { return nvmtl_vk_rt_available() != 0; }
- (BOOL)supportsRaytracingFromRender { return nvmtl_vk_rt_available() != 0; }
- (BOOL)supportsRasterizationRateMapWithLayerCount:(NSUInteger)n { return NO; }
- (id<MTLRasterizationRateMap>)newRasterizationRateMapWithDescriptor:(MTLRasterizationRateMapDescriptor *)d { return nil; }
- (MTLAccelerationStructureSizes)accelerationStructureSizesWithDescriptor:(MTLAccelerationStructureDescriptor *)desc {
    MTLAccelerationStructureSizes s = { 0, 0, 0 };
    nvmtl_geom geoms[NVMTL_MAX_GEOMS]; int instance = 0; uint32_t icount = 0;
    uint32_t n = nvmtl_geoms_from_descriptor(desc, geoms, NVMTL_MAX_GEOMS, &instance, &icount, nil);
    size_t as = 0, sc = 0;
    if (nvmtl_vk_accel_sizes(geoms, n, instance, icount, &as, &sc)) {
        nvlog("accelerationStructureSizesWithDescriptor: FAILED (%s)", nvmtl_vk_rt_available() ? "sizes" : "no ray tracing on this NVK"); return s; }
    s.accelerationStructureSize = as; s.buildScratchBufferSize = sc + 256; s.refitScratchBufferSize = sc + 256;
    nvlog("accelerationStructureSizesWithDescriptor: %s -> %zu bytes, scratch %zu", instance ? "instances" : "primitives", as, sc);
    return s;
}
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)size {
    if (nvmtl_vk_init() || !nvmtl_vk_rt_available()) { nvlog("newAccelerationStructureWithSize: no ray tracing on this NVK"); return nil; }
    NVMTLAccelerationStructure *a = [NVMTLAccelerationStructure new];
    a->_storage = MTLStorageModePrivate;
    if (nvmtl_vk_buffer_create(size < 256 ? 256 : size, 0, &a->_b)) { nvlog("newAccelerationStructureWithSize: FAILED"); return nil; }
    nvlog("newAccelerationStructureWithSize:%lu -> %p", (unsigned long)size, (__bridge void *)a); return a;
}
- (id<MTLAccelerationStructure>)newAccelerationStructureWithDescriptor:(MTLAccelerationStructureDescriptor *)desc {
    MTLAccelerationStructureSizes s = [self accelerationStructureSizesWithDescriptor:desc];
    return s.accelerationStructureSize ? [self newAccelerationStructureWithSize:s.accelerationStructureSize] : nil;
}
- (MTLSizeAndAlign)heapAccelerationStructureSizeAndAlignWithSize:(NSUInteger)size {
    size_t want = size < 256 ? 256 : size, sz = want, al = 256;
    if (nvmtl_vk_buffer_size_align(want, &sz, &al)) { sz = want; al = 256; }
    if (sz < want) sz = want;
    if (al < 256) al = 256;
    MTLSizeAndAlign r = { sz, al }; return r;
}
- (MTLSizeAndAlign)heapAccelerationStructureSizeAndAlignWithDescriptor:(MTLAccelerationStructureDescriptor *)desc {
    MTLAccelerationStructureSizes s = [self accelerationStructureSizesWithDescriptor:desc];
    if (!s.accelerationStructureSize) { MTLSizeAndAlign r = { 0, 256 }; return r; }
    return [self heapAccelerationStructureSizeAndAlignWithSize:s.accelerationStructureSize];
}
- (BOOL)supportsBCTextureCompression { return YES; }
- (BOOL)supportsInt64 { return YES; }
- (BOOL)isQuadDataSharingSupported { return YES; }
- (BOOL)supportsCounterSampling:(MTLCounterSamplingPoint)p {
    return nvmtl_vk_ts_available() && (p == MTLCounterSamplingPointAtDrawBoundary || p == MTLCounterSamplingPointAtDispatchBoundary || p == MTLCounterSamplingPointAtBlitBoundary);
}
- (NSArray *)counterSets { return nvmtl_vk_ts_available() ? @[nvmtl_timestamp_counter_set()] : @[]; }
- (id<MTLCounterSampleBuffer>)newCounterSampleBufferWithDescriptor:(MTLCounterSampleBufferDescriptor *)desc error:(NSError **)err {
    const NSUInteger n = desc.sampleCount;
    NSInteger code = MTLCounterSampleBufferErrorInvalid;
    const char *why = !desc ? "no descriptor"
                    : ![desc.counterSet.name isEqualToString:MTLCommonCounterSetTimestamp] ? "a counter set this device does not offer"
                    : (desc.storageMode != MTLStorageModeShared && desc.storageMode != MTLStorageModePrivate) ? "invalid storage mode"
                    : (!n || n > UINT32_MAX || n > self.maxBufferLength / sizeof(uint64_t)) ? "invalid sample count" : NULL;
    void *pool = why ? NULL : nvmtl_vk_ts_pool_create((uint32_t)n);
    if (!why && !pool) { why = "the query pool could not be made"; code = MTLCounterSampleBufferErrorInternal; }
    if (why) {
        nvlog("newCounterSampleBuffer: refused - %s (set %s, %lu samples)", why, desc.counterSet.name.UTF8String ?: "nil", (unsigned long)n);
        if (err) *err = [NSError errorWithDomain:MTLCounterErrorDomain code:code
                                        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"counter sample buffer refused: %s", why]}];
        return nil;
    }
    NVMTLCounterSampleBuffer *b = [NVMTLCounterSampleBuffer new];
    b->_pool = pool; b->_count = n; b->_storage = desc.storageMode; b->_label = [desc.label copy]; b->_dev = self;
    if (err) *err = nil;
    return b;
}
- (void)sampleTimestamps:(MTLTimestamp *)cpu gpuTimestamp:(MTLTimestamp *)gpu {
    uint64_t c = 0, g = 0;
    if (nvmtl_vk_gpu_timestamp(&c, &g)) {
        static int said; if (!said++) nvlog("sampleTimestamps: the GPU clock could not be read - gpu answers 0 (said once)");
    }
    if (cpu) *cpu = c;
    if (gpu) *gpu = g;
}
- (id<MTLResidencySet>)newResidencySetWithDescriptor:(MTLResidencySetDescriptor *)d error:(NSError **)err {
    if (err) *err = nil;
    NVMTLResidencySet *r = [NVMTLResidencySet new]; r->_dev = self; r->_label = d.label; r->_allocs = [NSMutableSet new];
    nvlog("newResidencySetWithDescriptor: -> %p (residency is implicit here)", (__bridge void *)r); return r;
}
- (id<MTLEvent>)newEvent { NVMTLEvent *e = [NVMTLEvent new]; e->_dev = self; return e; }
- (id<MTLSharedEvent>)newSharedEvent { NVMTLSharedEvent *e = [NVMTLSharedEvent new]; e->_dev = self; return e; }
- (MTLArgumentBuffersTier)argumentBuffersSupport { return nvmtl_vk_bindless_available() ? MTLArgumentBuffersTier2 : MTLArgumentBuffersTier1; }
- (BOOL)supportsFamily:(MTLGPUFamily)f {
    switch ((NSInteger)f) {
        case MTLGPUFamilyMac2: case MTLGPUFamilyCommon1: case MTLGPUFamilyCommon2: case MTLGPUFamilyCommon3: return YES;
        case 2001 : return YES;
        case 4001 : case 4002 : return YES; /* MTLGPUFamilyMacCatalyst1 / MTLGPUFamilyMacCatalyst2 */
        case 5001 : return YES;
        default: return NO;
    }
}
- (BOOL)supportsFeatureSet:(MTLFeatureSet)fs { return fs >= 10000 && fs <= 10005; }
- (id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)hd {
    if (hd.type == MTLHeapTypeSparse) return nil; // No Vulkan backing for Metal sparse tiles.
    if (!hd || !hd.size) { nvlog("newHeapWithDescriptor: no size"); return nil; }
    if (nvmtl_vk_init()) return nil;
    if (nvmtl_alloc_blocked()) return nil;
    NVMTLHeap *h = [NVMTLHeap new];
    h->_dev = self; h->_size = hd.size; h->_used = 0; h->_storage = hd.storageMode; h->_cache = hd.cpuCacheMode; h->_type = hd.type;
    h->_hazard = hd.hazardTrackingMode;
    if (hd.type == MTLHeapTypePlacement) {
        if (nvmtl_vk_heap_create(hd.size, hd.storageMode == MTLStorageModeShared, &h->_hm)) { nvmtl_alloc_failed("newHeapWithDescriptor"); nvlog("newHeapWithDescriptor: PLACEMENT %lu bytes FAILED", (unsigned long)hd.size); return nil; }
        nvmtl_alloc_ok();
        nvlog("newHeapWithDescriptor: PLACEMENT %lu bytes (%s) -> %p", (unsigned long)hd.size, hd.storageMode == MTLStorageModeShared ? "shared" : "private", (__bridge void *)h);
        return h;
    }
    if (!getenv("NVMTL_NO_HEAP_ALIAS") && (hd.storageMode == MTLStorageModePrivate || hd.storageMode == MTLStorageModeShared)) {
        nvmtl_heap_back(h, hd.size, hd.storageMode == MTLStorageModeShared);
        if (!nvmtl_vk_has_sysmem_spill() && !h->_backed) {
            nvmtl_alloc_failed("newHeapWithDescriptor");
            nvlog("newHeapWithDescriptor: UMA automatic heap %lu bytes FAILED", (unsigned long)hd.size);
            return nil;
        }
    }
    nvmtl_alloc_ok();
    nvlog("newHeapWithDescriptor: %lu bytes -> %p", (unsigned long)hd.size, (__bridge void *)h);
    return h;
}
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)len options:(MTLResourceOptions)opt {
    size_t sz = len, al = 256;
    if (nvmtl_vk_buffer_size_align(len, &sz, &al)) { sz = len; al = 256; }
    MTLSizeAndAlign r = { sz, al }; return r;
}
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)d {
    uint32_t dvk = 0, dasp = 0, vkf = 0, bpp = 0; int a8 = 0; size_t sz = 0, al = 256;
    int depth = d && nvmtl_depthfmt(d.pixelFormat, &dvk, &dasp) == 0;
    if (!d || (!depth && nvmtl_pixfmt(d.pixelFormat, &vkf, &bpp, &a8))) { MTLSizeAndAlign r = { 0, 256 }; return r; }
    uint32_t mtl_type = (uint32_t)d.textureType;
    if (![self supportsTextureSampleCount:d.sampleCount] || ((d.sampleCount > 1) != (mtl_type == 4 || mtl_type == 8)) ||
        (d.sampleCount > 1 && (d.mipmapLevelCount != 1 || d.depth != 1 || (mtl_type == 4 && d.arrayLength != 1)))) return (MTLSizeAndAlign){0, 256};
    uint32_t layers = nvmtl_vk_layers_for_desc(mtl_type, (uint32_t)d.arrayLength, (uint32_t)d.depth);
    if (nvmtl_vk_image_size_align((uint32_t)d.width, (uint32_t)d.height, depth ? dvk : vkf, (uint32_t)d.mipmapLevelCount, mtl_type, layers, (uint32_t)d.sampleCount, depth,
                                  nvmtl_usage_wants_storage((uint64_t)d.usage) && !a8, &sz, &al)) { sz = d.width * d.height * (bpp ? bpp : 4); al = 256; }
    MTLSizeAndAlign r = { sz, al }; return r;
}
- (id<MTLIndirectCommandBuffer>)newIndirectCommandBufferWithDescriptor:(MTLIndirectCommandBufferDescriptor *)d
                                                       maxCommandCount:(NSUInteger)n options:(MTLResourceOptions)o {
    if (!n) { nvlog("newIndirectCommandBufferWithDescriptor: maxCommandCount 0"); return nil; }
    NVMTLIndirectCommandBuffer *icb = [NVMTLIndirectCommandBuffer new];
    icb->_dev = self; icb->_cmds = [NSMutableArray arrayWithCapacity:n];
    icb->_opts = o; icb->_madeFrom = [d copy];
    for (NSUInteger i = 0; i < n; i++) { NVMTLIndirectCommand *c = [NVMTLIndirectCommand new]; c->_owner = icb; [icb->_cmds addObject:c]; }
    nvlog("newIndirectCommandBufferWithDescriptor: %lu slots -> %p", (unsigned long)n, (__bridge void *)icb);
    return icb;
}
- (id<MTLFence>)newFence {
    NVMTLFence *f = [NVMTLFence new]; f->_dev = self; return f;
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithArguments:(NSArray<MTLArgumentDescriptor *> *)args {
    if (!args.count) { nvlog("newArgumentEncoderWithArguments: 0 argument(s) -> nil"); return nil; }
    NSMutableArray *fields = [NSMutableArray new]; NSUInteger off = 0, maxAlign = 1;
    const struct { MTLDataType base; NSUInteger bytes; } vectors[] = {
        {MTLDataTypeFloat,4}, {MTLDataTypeHalf,2}, {MTLDataTypeBFloat,2}, {MTLDataTypeInt,4}, {MTLDataTypeUInt,4},
        {MTLDataTypeShort,2}, {MTLDataTypeUShort,2}, {MTLDataTypeChar,1}, {MTLDataTypeUChar,1},
        {MTLDataTypeBool,1}, {MTLDataTypeLong,8}, {MTLDataTypeULong,8}
    };
    for (MTLArgumentDescriptor *a in [args sortedArrayUsingComparator:^NSComparisonResult(MTLArgumentDescriptor *x, MTLArgumentDescriptor *y) {
        return [@(x.index) compare:@(y.index)];
    }]) {
        NSUInteger align = 8, columns = 1, n = a.arrayLength ?: 1;
        MTLDataType t = a.dataType;
        // Matrices are arrays of column vectors. Three lanes occupy four lanes in memory.
        if ((t >= MTLDataTypeFloat2x2 && t <= MTLDataTypeFloat4x4) ||
            (t >= MTLDataTypeHalf2x2 && t <= MTLDataTypeHalf4x4)) {
            BOOL half = t >= MTLDataTypeHalf2x2;
            NSUInteger m = t - (half ? MTLDataTypeHalf2x2 : MTLDataTypeFloat2x2);
            columns = 2 + m / 3;
            t = (half ? MTLDataTypeHalf2 : MTLDataTypeFloat2) + m % 3;
        }
        for (NSUInteger i = 0; i < sizeof vectors / sizeof *vectors; i++) {
            NSUInteger lane = t - vectors[i].base;
            if (lane < 4) { align = vectors[i].bytes * (lane == 2 ? 4 : lane + 1); break; }
        }
        NSUInteger sz = align * columns;
        maxAlign = MAX(maxAlign, align);
        off = (off + align - 1) / align * align;
        for (NSUInteger k = 0; k < n; k++)
            [fields addObject:@{ @"argument_index": @(a.index + k), @"field_offset": @(off + k * sz), @"size": @(sz), @"buffer_index": @(NSUIntegerMax), @"descriptor_built": @YES }];
        off += n * sz;
    }
    NVMTLArgumentEncoder *e = [NVMTLArgumentEncoder new];
    e->_fields = fields; e->_fieldByIndex = nvmtl_index_argument_fields(fields);
    e->_airSize = (off + maxAlign - 1) / maxAlign * maxAlign; e->_airAlign = maxAlign;
    nvmtl_argenc_prebuild(e);
    nvlog("newArgumentEncoderWithArguments: %lu descriptor(s) -> %lu field(s), %lu bytes", (unsigned long)args.count, (unsigned long)fields.count, (unsigned long)e->_airSize);
    return e;
}
- (NSUInteger)currentAllocatedSize { return (NSUInteger)nvmtl_vk_allocated_bytes(); }
- (uint64_t)recommendedMaxWorkingSetSize {
    const uint64_t ws = nvmtl_vk_working_set();
    static _Atomic int logged;
    if (!atomic_exchange_explicit(&logged, 1, memory_order_relaxed))
        nvlog("recommendedMaxWorkingSetSize -> %llu MB", (unsigned long long)(ws >> 20));
    return ws;
}
- (BOOL)hasUnifiedMemory {
    // Intel Xe-LPG shares system RAM; default ON on 0x8086 unless NVMTL_XE_UNIFIED=0
    static int uni = -1;
    if (uni < 0) { const char *e = getenv("NVMTL_XE_UNIFIED"); uni = e ? (*e && *e != '0') : (nvmtl_vk_vendor() == 0x8086); }
    return uni && nvmtl_vk_vendor() == 0x8086;
}
- (uint64_t)dedicatedMemorySize { return [self hasUnifiedMemory] ? 0ULL : nvmtl_vk_vram_bytes(); }

- (BOOL)nvmtlSampleCountOK:(NSUInteger)n {
    if (n == 0 || (n & (n - 1)) != 0 || n > 8) return NO;
    uint32_t col = 0, dep = 0; nvmtl_vk_pubcaps(&col, &dep, NULL, NULL);
    if (!col) { static int said; if (!said++) nvlog("supportsTextureSampleCount:%lu: NVK reported no sample-count mask (Vulkan down) - answering NO (UNKNOWN)", (unsigned long)n); return NO; }
    return ((col & dep) & (uint32_t)n) != 0;
}
- (BOOL)supportsTextureSampleCount:(NSUInteger)n { return [self nvmtlSampleCountOK:n]; }
- (BOOL)supportsSampleCount:(NSUInteger)n { return [self nvmtlSampleCountOK:n]; }

- (NSUInteger)maxBufferLength {
    uint64_t range = 0; nvmtl_vk_pubcaps(NULL, NULL, &range, NULL);
    if (!range) { static int said; if (!said++) nvlog("maxBufferLength: NVK limits unavailable - answering 0 (UNKNOWN)"); return 0; }
    if ([self hasUnifiedMemory]) return (NSUInteger)nvmtl_vk_max_buffer_size();
    return (NSUInteger)MIN(range, nvmtl_vk_working_set() / 4 * 3);
}

- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(MTLPixelFormat)fmt {
    (void)fmt;
    uint64_t a = 0; nvmtl_vk_pubcaps(NULL, NULL, NULL, &a);
    uint64_t v = a > 256 ? a : 256;
    static int said;
    if (!said++) nvlog("minimumLinearTextureAlignmentForPixelFormat: -> %llu (NVK asked %llu, Apple's D300 ruler 256)",
                       (unsigned long long)v, (unsigned long long)a);
    return (NSUInteger)v;
}

- (MTLReadWriteTextureTier)readWriteTextureSupport { return MTLReadWriteTextureTier2; }
- (BOOL)supports32BitFloatFiltering { return YES; }
- (BOOL)supports32BitMSAA { return YES; }
- (BOOL)supportsQueryTextureLOD { return YES; }
- (BOOL)supportsPullModelInterpolation { return NO; }

- (BOOL)areRasterOrderGroupsSupported { return nvmtl_vk_has_raster_order() != 0; }
- (BOOL)areProgrammableSamplePositionsSupported { return nvmtl_vk_sample_positions_backend() != 0; }
- (void)getDefaultSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count {
    nvmtl_sample_pattern p;
    if (!positions || count > UINT32_MAX || nvmtl_vk_sample_positions_default((uint32_t)count, &p)) return;
    for (NSUInteger i = 0; i < count; ++i) positions[i] = (MTLSamplePosition){ p.position[i].x, p.position[i].y };
}

- (BOOL)shouldMaximizeConcurrentCompilation { return [objc_getAssociatedObject(self, _cmd) boolValue]; }
- (void)setShouldMaximizeConcurrentCompilation:(BOOL)v {
    objc_setAssociatedObject(self, @selector(shouldMaximizeConcurrentCompilation), @(v ? YES : NO), OBJC_ASSOCIATION_RETAIN);
    nvlog("setShouldMaximizeConcurrentCompilation:%d - async library (%ld) & pipeline (%ld) queues active",
          v ? 1 : 0, (long)nvmtl_library_compile_width(), (long)nvmtl_pipeline_compile_width());
}

- (id<MTLCommandQueue>)newCommandQueueWithDescriptor:(MTLCommandQueueDescriptor *)d {
    NSUInteger n = d ? d.maxCommandBufferCount : 0;
    if (d && [d respondsToSelector:@selector(logState)] && [d logState]) {
        static int said;
        if (!said++) nvlog("newCommandQueueWithDescriptor: an MTLLogState was set - shader logging is not implemented, its messages are dropped");
    }
    return [self newCommandQueueWithMaxCommandBufferCount:n ? n : 64];
}

- (MTLArchitecture *)architecture {
    id cached = objc_getAssociatedObject(self, _cmd);
    if (cached) return cached;
    Class ac = objc_getClass("MTLArchitecture");
    Ivar nv = ac ? class_getInstanceVariable(ac, "_name") : NULL;
    if (!ac || !nv) {
        static int said;
        if (!said++) nvlog("architecture: MTLArchitecture%s unavailable on this macOS - answering nil (UNKNOWN)", ac ? "'s _name ivar" : "");
        return nil;
    }
    const uint16_t ven = nvmtl_vk_vendor();
    NSString *prefix = (ven == 0x8086) ? @"anv_" : (ven == 0x1002) ? @"radv_" : @"nvk_";
    NSMutableString *s = [NSMutableString stringWithString:prefix];
    int gap = 1;
    for (const char *p = nvmtl_vk_device_name(); *p; p++) {
        char c = *p;
        int alnum = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        if (alnum) { if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a'); [s appendFormat:@"%c", c]; gap = 0; }
        else if (!gap) { [s appendString:@"_"]; gap = 1; }
    }
    id a = [[ac alloc] init];
    if (!a) { static int said; if (!said++) nvlog("architecture: [MTLArchitecture alloc] init failed - answering nil (UNKNOWN)"); return nil; }
    object_setIvar(a, nv, (__bridge id)CFBridgingRetain([s copy]));
    objc_setAssociatedObject(self, _cmd, a, OBJC_ASSOCIATION_RETAIN);
    nvlog("architecture -> %s", [s UTF8String]);
    return a;
}

- (NSUInteger)maxTextureLayers { uint32_t l = 0; nvmtl_vk_limits(&l, NULL, NULL, NULL, NULL); return l; }
- (NSUInteger)maxComputeThreadgroupMemory { uint32_t b = 0; nvmtl_vk_limits(NULL, &b, NULL, NULL, NULL); return b; }
- (NSUInteger)maxThreadgroupMemoryLength { return [self maxComputeThreadgroupMemory]; }
- (MTLSize)maxThreadsPerThreadgroup { uint32_t wg[3] = { 0, 0, 0 }; nvmtl_vk_limits(NULL, NULL, wg, NULL, NULL); return MTLSizeMake(wg[0], wg[1], wg[2]); }
- (NSUInteger)gpuCoreCount { uint32_t sm = 0; nvmtl_vk_limits(NULL, NULL, NULL, NULL, &sm);
    if (!sm) { static int said; if (!said++) nvlog("gpuCoreCount: NVK reported no SM count; answering 1 so MPS divides by something real"); return 1; }
    return sm; }

/* macOS Tahoe 25G342 MTLDeviceSPI overrides for QuartzCore, SkyLight, CoreImage & WebKit (r55). */
- (BOOL)isSystemDefaultDevice { return YES; }
- (BOOL)supportPriorityBand { return YES; }
- (BOOL)supportsBGR10A2 { return YES; }
- (BOOL)supportsNativeHardwareFP16 {
    static int gate = -1;
    if (gate < 0) { const char *e = getenv("NVMTL_NATIVE_FP16"); gate = !(e && *e && e[0] == '0'); }
    return gate && nvmtl_vk_has_float16() != 0;
}
- (BOOL)supportsSIMDShuffleAndFill {
    static int gate = -1;
    if (gate < 0) { const char *e = getenv("NVMTL_SIMD_SHUFFLE"); gate = !(e && *e && e[0] == '0'); }
    return gate && nvmtl_vk_has_simd_shuffle() != 0;
}
- (BOOL)isFramebufferReadSupported { return nvmtl_vk_fbfetch_enabled() != 0; }
- (BOOL)supportsUnalignedVertexFetch { return YES; }
- (BOOL)supportsArgumentBuffersTier2 { return self.argumentBuffersSupport == MTLArgumentBuffersTier2; }
- (BOOL)supportsSharedStorageTextures { return YES; }
- (BOOL)supportsSharedStorageHeapResources { return YES; }
- (BOOL)supportsMemoryOrderAtomics { return YES; }
- (BOOL)supportsSRGBwrites { return YES; }
- (BOOL)supportsPlacementSparse { return NO; }
// Threads for the asynchronous builds, which stay limited by memory; an app that asks for the maximum gets one per CPU to plan with.
- (NSUInteger)maximumConcurrentCompilationTaskCount {
    return self.shouldMaximizeConcurrentCompilation ? MAX((NSUInteger)9, NSProcessInfo.processInfo.activeProcessorCount) : 8; }
- (NSUInteger)maxConcurrentExecutingCompilationTasks { return 8; }
- (NSUInteger)requiredLinearTextureBytesPerRowForDescriptor:(MTLTextureDescriptor *)d {
    if (!d || !d.width) return 0;
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt(d.pixelFormat, &vkf, &bpp, &a8) || !bpp) return 0;
    return (NSUInteger)nvmtl_required_linear_bpr((size_t)d.width, bpp);
}
- (id<MTLTexture>)newTextureWithBytesNoCopy:(void *)pointer length:(NSUInteger)length
                                 descriptor:(MTLTextureDescriptor *)d
                                deallocator:(void (^)(void *pointer, NSUInteger length))deallocator {
    if (!pointer || !length || !d || d.textureType != MTLTextureType2D ||
        d.mipmapLevelCount != 1 || d.arrayLength != 1 || d.depth != 1 || d.sampleCount > 1 ||
        !d.width || !d.height)
        return nil;
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt(d.pixelFormat, &vkf, &bpp, &a8) || !bpp) return nil;
    uint32_t bw = 0, bh = 0, bb = 0;
    if (nvmtl_vk_format_block(vkf, &bw, &bh, &bb)) return nil;
    const size_t bpr = nvmtl_nocopy_texture_bpr((size_t)d.width, (size_t)d.height, bpp, (size_t)length);
    if (!bpr) return nil;
    MTLResourceOptions bopt = ((d.resourceOptions & ~(MTLResourceOptions)(0xF << MTLResourceStorageModeShift)) | MTLResourceStorageModeShared);
    id<MTLBuffer> buf = [self newBufferWithBytesNoCopy:pointer length:length options:bopt deallocator:nil];
    if (!buf) return nil;
    id<MTLTexture> tex = [buf newTextureWithDescriptor:d offset:0 bytesPerRow:(NSUInteger)bpr];
    if (!tex) return nil;
    if (deallocator && [(id)buf isKindOfClass:[NVMTLBuffer class]]) {
        ((NVMTLBuffer *)buf)->_hostDealloc = [deallocator copy];
    }
    return tex;
}

@end

#import "NVMTLDevice_contract.m"

#import "NVMTLObjects.m"
#import "NVMTLForward.m"
#import "NVMTLLibraryLoad.m"
#import "NVMTLGL.m"
#import "NVMTLGLVBlank.m"
#import "NVMTLEmbedded.m"
#import "NVMTLVendorCompiler.m"
#include "nvmtl_vk.c"
#import "NVMTLRecipe.m"
#import "NVMTLTools.m"
#import "NVMTLSass.m"

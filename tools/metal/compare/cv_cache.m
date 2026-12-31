#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>

enum { Trials = 20 };
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> pipeline;
static id<MTLBuffer> tag;
static uint32_t loops = 20000;
static double deadline;

static BOOL more(int i) { return i < Trials && CACurrentMediaTime() < deadline; }

static void busy(id<MTLCommandBuffer> cb) {
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:pipeline];
    [e setBuffer:tag offset:0 atIndex:0];
    [e setBytes:&loops length:sizeof loops atIndex:1];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [e endEncoding];
}

static BOOL setup(void) {
    alarm(57);
    setlinebuf(stdout);
    deadline = CACurrentMediaTime() + 17;
    device = MTLCreateSystemDefaultDevice() ?: MTLCopyAllDevices().firstObject;
    queue = [device newCommandQueue];
    tag = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    // surface_lock.m's bounded xorshift. The final blit can depend on this word.
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void busy(device uint *out [[buffer(0)]], constant uint &n [[buffer(1)]]) {"
        "uint x=n|1u; for(uint i=0;i<n;i++){x^=x<<13;x^=x>>17;x^=x<<5;}"
        "out[0]=x ? 0x55555555u : 0u;}";
    id<MTLLibrary> lib = [device newLibraryWithSource:source options:nil error:NULL];
    id<MTLFunction> fn = [lib newFunctionWithName:@"busy"];
    if (fn) pipeline = [device newComputePipelineStateWithFunction:fn error:NULL];
    if (!queue || !tag || !pipeline) return NO;
    for (int i = 0; i < 14 && more(i); i++) @autoreleasepool {
        double best = INFINITY;
        for (int j = 0; j < 3; j++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            busy(cb);
            double start = CACurrentMediaTime();
            [cb commit];
            [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted ||
                *(uint32_t *)tag.contents != 0x55555555) return NO;
            double wall = CACurrentMediaTime() - start, gpu = cb.GPUEndTime - cb.GPUStartTime;
            best = fmin(best, gpu > 1e-6 && gpu < wall * 1.5 + .001 ? gpu : wall);
        }
        if (best >= .012 && best <= .018) break;
        loops = fmin(2e9, fmax(100, loops * fmin(6, fmax(.1, .015 / fmax(best, 1e-6)))));
    }
    return YES;
}

#import <CoreVideo/CoreVideo.h>

static id<MTLBuffer> result;
static id<MTLComputePipelineState> reader;

static BOOL setupReader(void) {
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void pixel(device const uint *gate [[buffer(0)]], device uint *out [[buffer(1)]],"
        "texture2d<float,access::read> t [[texture(0)]]) {"
        "if(gate[0]) out[0]=uint(round(t.read(uint2(0,0)).r * 255.0f));}";
    id<MTLLibrary> lib = [device newLibraryWithSource:source options:nil error:NULL];
    id<MTLFunction> fn = [lib newFunctionWithName:@"pixel"];
    if (fn) reader = [device newComputePipelineStateWithFunction:fn error:NULL];
    result = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    return reader && result;
}

static void readPixel(id<MTLCommandBuffer> cb, id<MTLTexture> t) {
    *(uint32_t *)result.contents = UINT32_MAX;
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:reader];
    [e setBuffer:tag offset:0 atIndex:0];
    [e setBuffer:result offset:0 atIndex:1];
    [e setTexture:t atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [e endEncoding];
}

static CVPixelBufferPoolRef pool(void) {
    CVPixelBufferPoolRef p = NULL;
    NSDictionary *attrs = @{(id)kCVPixelBufferWidthKey:@64, (id)kCVPixelBufferHeightKey:@64,
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferMetalCompatibilityKey:@YES, (id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &p);
    return p;
}

static CVMetalTextureRef wrap(CVMetalTextureCacheRef cache, CVPixelBufferRef pb) {
    CVMetalTextureRef cv = NULL;
    CVMetalTextureCacheCreateTextureFromImage(NULL, cache, pb, NULL,
        MTLPixelFormatBGRA8Unorm, 64, 64, 0, &cv);
    return cv;
}

static BOOL fill(CVPixelBufferRef pb) {
    if (CVPixelBufferLockBaseAddress(pb, 0)) return NO;
    memset(CVPixelBufferGetBaseAddress(pb), 0x55, CVPixelBufferGetBytesPerRow(pb) * 64);
    return !CVPixelBufferUnlockBaseAddress(pb, 0);
}

static void identity(BOOL flush) {
    CVPixelBufferPoolRef p = pool();
    CVPixelBufferRef pb = NULL;
    CVMetalTextureCacheRef cache = NULL;
    CVMetalTextureRef a = NULL, b = NULL;
    id<MTLTexture> first = nil, second = nil;
    @autoreleasepool {
        if (p && !CVPixelBufferPoolCreatePixelBuffer(NULL, p, &pb) && fill(pb) &&
            !CVMetalTextureCacheCreate(NULL, NULL, device, NULL, &cache)) {
            a = wrap(cache, pb);
            if (flush) CVMetalTextureCacheFlush(cache, 0);
            b = wrap(cache, pb);
            if (a) first = CVMetalTextureGetTexture(a);
            if (b) second = CVMetalTextureGetTexture(b);
            CFRelease(cache);
        }
    }
    const char *mode = flush ? "flush" : "plain";
    BOOL valid = first && second;
    printf("%s twice.%s %s | metal=%d cv=%d\n", valid ? "INFO" : "SKIP", mode,
           first == second ? "same" : "distinct", valid ? 1+(first != second) : 0,
           valid ? 1+(a != b) : 0);
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (first && cb) {
        readPixel(cb, first);
        [cb commit];
        [cb waitUntilCompleted];
    }
    BOOL ran = first && cb.status == MTLCommandBufferStatusCompleted;
    uint32_t value = *(uint32_t *)result.contents;
    printf("%s cache-released.%s %s | red=%u status=%lu\n", ran ? "INFO" : "SKIP",
           mode, value == 85 ? "valid" : "changed", value, (unsigned long)cb.status);
    if (a) CFRelease(a);
    if (b) CFRelease(b);
    CVPixelBufferRelease(pb);
    CVPixelBufferPoolRelease(p);
}

static void recycle(BOOL keepCV, BOOL keepMetal, BOOL flush) {
    NSDictionary *limit = @{(id)kCVPixelBufferPoolAllocationThresholdKey:@1};
    int n = 0, reused = 0, blocked = 0, sameObject = 0, changed = 0, late = 0;
    for (int i = 0; more(i); i++) @autoreleasepool {
        CVPixelBufferPoolRef p = pool();
        CVPixelBufferRef pb = NULL, next = NULL;
        CVMetalTextureCacheRef cache = NULL;
        CVMetalTextureRef cv = NULL;
        __attribute__((objc_precise_lifetime)) id<MTLTexture> t = nil;
        id<MTLCommandBuffer> cb = nil;
        uintptr_t original = 0;
        IOSurfaceID sid = 0;
        @autoreleasepool {
            if (p && !CVPixelBufferPoolCreatePixelBuffer(NULL, p, &pb) && fill(pb) &&
                !CVMetalTextureCacheCreate(NULL, NULL, device, NULL, &cache)) {
                cv = wrap(cache, pb);
                if (cv) t = CVMetalTextureGetTexture(cv);
                if (t && CVPixelBufferGetIOSurface(pb)) {
                    sid = IOSurfaceGetID(CVPixelBufferGetIOSurface(pb));
                    original = (uintptr_t)pb;
                    cb = [queue commandBuffer];
                    busy(cb);
                    readPixel(cb, t);
                    [cb commit];
                }
                if (!keepMetal) t = nil;
                if (!keepCV && cv) { CFRelease(cv); cv = NULL; }
            }
            CVPixelBufferRelease(pb);
        }
        if (flush && cache) CVMetalTextureCacheFlush(cache, 0);
        [cb waitUntilScheduled];
        if (cb.status == MTLCommandBufferStatusScheduled) {
            // Never write the recycled image. The retaining command buffer owns the GPU texture.
            CVReturn rc = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(NULL, p, (__bridge CFDictionaryRef)limit, &next);
            BOOL live = cb.status == MTLCommandBufferStatusScheduled;
            [cb waitUntilCompleted];
            if (!live) late++;
            else if (cb.status == MTLCommandBufferStatusCompleted &&
                     (!rc || rc == kCVReturnWouldExceedAllocationThreshold)) {
                n++;
                blocked += rc == kCVReturnWouldExceedAllocationThreshold;
                sameObject += next && (uintptr_t)next == original;
                reused += next && CVPixelBufferGetIOSurface(next) &&
                          IOSurfaceGetID(CVPixelBufferGetIOSurface(next)) == sid;
                changed += *(uint32_t *)result.contents != 85;
            }
        } else if (cb) [cb waitUntilCompleted];
        CVPixelBufferRelease(next);
        if (cv) CFRelease(cv);
        if (cache) CFRelease(cache);
        CVPixelBufferPoolRelease(p);
    }
    // CVMetalTextureCache.h: retaining the wrapper indicates the image should not be recycled.
    const char *verdict = !n ? "SKIP" : !keepCV ? "INFO" : reused || sameObject ? "FAIL" : "PASS";
    printf("%s pool.cv%d.metal%d.%s %s | n=%d sameSurface=%d sameBuffer=%d threshold=%d changed=%d late=%d\n",
           verdict, keepCV, keepMetal, flush ? "flush" : "plain",
           reused || sameObject ? "reused" : blocked == n ? "held" : "other",
           n, reused, sameObject, blocked, changed, late);
}

int main(void) { @autoreleasepool {
    if (!setup() || !setupReader()) { puts("SKIP cv_cache.setup | 0"); return 0; }
    for (int flush = 0; flush < 2; flush++) {
        identity(flush);
        for (int mode = 0; mode < 4; mode++) recycle(mode & 1, !!(mode & 2), flush);
    }
    return 0;
} }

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

static IOSurfaceRef surface(void) {
    return IOSurfaceCreate((__bridge CFDictionaryRef)@{
        (id)kIOSurfaceWidth:@64, (id)kIOSurfaceHeight:@64,
        (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')});
}

static void writePixel(id<MTLCommandBuffer> cb, id<MTLTexture> t) {
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    [b copyFromBuffer:tag sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:256
           sourceSize:MTLSizeMake(1,1,1) toTexture:t destinationSlice:0 destinationLevel:0
    destinationOrigin:MTLOriginMake(0,0,0)];
    if (t.storageMode == MTLStorageModeManaged) [b synchronizeResource:t.buffer ?: (id<MTLResource>)t];
    [b endEncoding];
}

typedef enum { Plain, View, Surface, Linear } Kind;

static id<MTLTexture> texture(Kind kind, MTLStorageMode mode) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
        MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
    d.storageMode = mode;
    d.usage = MTLTextureUsageShaderRead;
    if (kind == View) d.usage |= MTLTextureUsagePixelFormatView;
    if (kind == Surface) {
        IOSurfaceRef s = surface();
        if (!s) return nil;
        id<MTLTexture> t = [device newTextureWithDescriptor:d iosurface:s plane:0];
        CFRelease(s);
        return t;
    }
    if (kind == Linear) {
        NSUInteger alignment = [device minimumLinearTextureAlignmentForPixelFormat:d.pixelFormat];
        if (!alignment || 256 % alignment) return nil;
        id<MTLBuffer> buf = [device newBufferWithLength:64*256 options:
            mode == MTLStorageModeShared ? MTLResourceStorageModeShared : MTLResourceStorageModeManaged];
        return [buf newTextureWithDescriptor:d offset:0 bytesPerRow:256];
    }
    return [device newTextureWithDescriptor:d];
}

static void probe(const char *name, id<MTLTexture> cpu, id<MTLTexture> gpu, BOOL replace) {
    const MTLRegion region = MTLRegionMake2D(0,0,1,1);
    const uint32_t initial = 0x11111111, updated = 0x55555555;
    int n = 0, early = 0, scheduled = 0, old = 0, fresh = 0, control = 0;
    double total = 0;
    for (int i = 0; cpu && gpu && more(i); i++) @autoreleasepool {
        [cpu replaceRegion:region mipmapLevel:0 withBytes:&initial bytesPerRow:4];
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        busy(cb);
        if (replace) readPixel(cb, gpu);
        else writePixel(cb, gpu);
        [cb commit];
        [cb waitUntilScheduled];
        if (cb.status != MTLCommandBufferStatusScheduled) {
            [cb waitUntilCompleted];
            continue;
        }
        uint32_t pixel = 0;
        double start = CACurrentMediaTime();
        if (replace) [cpu replaceRegion:region mipmapLevel:0 withBytes:&updated bytesPerRow:4];
        else [cpu getBytes:&pixel bytesPerRow:4 fromRegion:region mipmapLevel:0];
        double end = CACurrentMediaTime();
        BOOL live = cb.status == MTLCommandBufferStatusScheduled;
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) continue;
        uint32_t value = replace ? *(uint32_t *)result.contents : pixel & 255;
        if (replace) {
            id<MTLCommandBuffer> check = [queue commandBuffer];
            readPixel(check, gpu);
            [check commit];
            [check waitUntilCompleted];
            if (check.status != MTLCommandBufferStatusCompleted) continue;
            control += *(uint32_t *)result.contents == 85;
        } else {
            [cpu getBytes:&pixel bytesPerRow:4 fromRegion:region mipmapLevel:0];
            control += pixel == updated;
        }
        n++;
        total += end - start;
        scheduled += live;
        early += cb.GPUEndTime > 0 ? end < cb.GPUEndTime : live;
        old += value == 17;
        fresh += value == 85;
    }
    // MTLResource.h guarantees shared coherency at command buffer boundaries only.
    printf("%s %s.%s.%s %s %s | n=%d early=%d stillScheduled=%d old=%d new=%d other=%d "
           "controlNew=%d | meanMs=%.3f\n", n ? "INFO" : "SKIP", name,
           cpu.storageMode == MTLStorageModeManaged ? "managed" : "shared",
           replace ? "replace" : "get", !n ? "unobserved" : early == n ? "early" :
           early ? "mixed" : "after-gpu", !n ? "unknown" : fresh == n ? "new" :
           old == n ? "old" : "mixed", n, early, scheduled, old, fresh, n-old-fresh,
           control, n ? 1000*total/n : 0);
}

int main(void) { @autoreleasepool {
    if (!setup() || !setupReader()) { puts("SKIP texture_cpu.setup | 0"); return 0; }
    const char *names[] = {"plain", "view", "iosurface", "linear"};
    for (Kind k = Plain; k <= Linear; k++) @autoreleasepool {
        id<MTLTexture> base = device.hasUnifiedMemory ? texture(k, MTLStorageModeShared) : nil;
        if (!base) base = texture(k, MTLStorageModeManaged);
        id<MTLTexture> cpu = k == View ? [base newTextureViewWithPixelFormat:base.pixelFormat] : base;
        probe(names[k], cpu, base, NO);
        probe(names[k], cpu, base, YES);
        if (k == View) {
            probe("gpu-view", base, cpu, NO);
            probe("gpu-view", base, cpu, YES);
        }
    }
    return 0;
} }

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
    if (t.storageMode == MTLStorageModeManaged) [b synchronizeResource:t];
    [b endEncoding];
}

static id<MTLTexture> texture(IOSurfaceRef s) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
        MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
    d.storageMode = device.hasUnifiedMemory ? MTLStorageModeShared : MTLStorageModeManaged;
    return [device newTextureWithDescriptor:d iosurface:s plane:0];
}

typedef struct { int active, local; } Usage;
static Usage usage(IOSurfaceRef s) {
    return (Usage){IOSurfaceIsInUse(s), IOSurfaceGetUseCount(s)};
}

static void observe(void) {
    int n = 0, released = 0, changed[3] = {}, active[3] = {}, count[3] = {};
    uint32_t seeds[4] = {};
    for (int i = 0; more(i); i++) @autoreleasepool {
        IOSurfaceRef s = surface();
        if (!s) break;
        __weak id<MTLTexture> wt;
        __weak id<MTLCommandBuffer> wc;
        Usage u[3];
        BOOL valid = NO;
        @autoreleasepool {
            __attribute__((objc_precise_lifetime)) id<MTLTexture> t = texture(s);
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            if (t && cb) {
                wt = t;
                wc = cb;
                u[0] = usage(s);
                busy(cb);
                writePixel(cb, t);
                uint32_t before = IOSurfaceGetSeed(s);
                [cb commit];
                uint32_t committed = IOSurfaceGetSeed(s);
                [cb waitUntilScheduled];
                u[1] = usage(s);
                BOOL flight = cb.status == MTLCommandBufferStatusScheduled;
                [cb waitUntilCompleted];
                uint32_t done = IOSurfaceGetSeed(s);
                if (flight && cb.status == MTLCommandBufferStatusCompleted &&
                    !IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL)) {
                    uint32_t locked = IOSurfaceGetSeed(s);
                    if (!IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL)) {
                        seeds[0] = before; seeds[1] = committed; seeds[2] = done; seeds[3] = locked;
                        valid = YES;
                    }
                }
            }
        }
        if (valid) {
            n++;
            BOOL gone = !wt && !wc;
            released += gone;
            u[2] = usage(s);
            for (int k = 0; k < 3; k++) {
                changed[k] += seeds[k] != seeds[k+1];
                if (k == 2 && !gone) continue;
                active[k] += u[k].active;
                count[k] += u[k].local;
            }
        }
        CFRelease(s);
    }
    printf("%s seed %s | n=%d changed(commit,done,lock)=%d,%d,%d last=%u,%u,%u,%u\n",
           n ? "INFO" : "SKIP", changed[0] ? "commit" : changed[1] ? "completion" :
           changed[2] ? "lock" : "unchanged", n, changed[0], changed[1], changed[2],
           seeds[0], seeds[1], seeds[2], seeds[3]);
    const char *phase[] = {"texture","scheduled","released"};
    for (int k = 0; k < 3; k++) {
        int samples = k == 2 ? released : n;
        printf("%s use.%s %s | n=%d inUse=%d localSum=%d\n", samples ? "INFO" : "SKIP",
               phase[k], active[k] ? "in-use" : "idle", samples, active[k], count[k]);
    }
}

static void purge(uint32_t state, const char *name) {
    int n = 0, accepted = 0, still = 0, queried = 0;
    uint32_t old = UINT32_MAX, current = UINT32_MAX;
    kern_return_t rc = KERN_FAILURE;
    id<MTLSharedEvent> event = [device newSharedEvent];
    for (int i = 0; event && more(i); i++) @autoreleasepool {
        IOSurfaceRef s = surface();
        if (!s) break;
        id<MTLTexture> t = texture(s);
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        if (t && cb) {
            // IOSurfaceRef.h: Empty invalidates content. Finish all surface access before discarding.
            writePixel(cb, t);
            [cb encodeSignalEvent:event value:i+1];
            busy(cb);
            [cb commit];
            [cb waitUntilScheduled];
            BOOL flight = [event waitUntilSignaledValue:i+1 timeoutMS:100] &&
                          cb.status == MTLCommandBufferStatusScheduled;
            uint32_t prior = UINT32_MAX, after = UINT32_MAX;
            kern_return_t result = flight ? IOSurfaceSetPurgeable(s, state, &prior) : KERN_FAILURE;
            BOOL live = flight && cb.status == MTLCommandBufferStatusScheduled;
            BOOL got = live && !IOSurfaceSetPurgeable(s, kIOSurfacePurgeableKeepCurrent, &after)
                       && cb.status == MTLCommandBufferStatusScheduled;
            [cb waitUntilCompleted];
            if (flight && cb.status == MTLCommandBufferStatusCompleted) {
                n++; accepted += !result; still += live; queried += got;
                old = prior; current = after; rc = result;
            }
            IOSurfaceSetPurgeable(s, kIOSurfacePurgeableNonVolatile, NULL);
        }
        CFRelease(s);
    }
    printf("%s purge.%s %s | n=%d accepted=%d stillScheduled=%d queried=%d lastRC=%d old=%u current=%u\n",
           n ? "INFO" : "SKIP", name, accepted ? "accepted" : "refused",
           n, accepted, still, queried, rc, old, current);
}

int main(void) { @autoreleasepool {
    if (!setup()) { puts("SKIP surface_state.setup | 0"); return 0; }
    observe();
    purge(kIOSurfacePurgeableVolatile, "volatile");
    purge(kIOSurfacePurgeableEmpty, "empty");
    return 0;
} }

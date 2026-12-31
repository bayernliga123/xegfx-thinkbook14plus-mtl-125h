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

typedef struct { NSUInteger deviceBytes, size, used, allocated, available; } Sizes;
static Sizes sizes(id<MTLHeap> h, NSUInteger align) {
    return (Sizes){device.currentAllocatedSize, h.size, h.usedSize, h.currentAllocatedSize,
                   [h maxAvailableSizeWithAlignment:align]};
}
static void printSizes(const char *stage, Sizes s) {
    printf(" %s=%lu/%lu/%lu/%lu/%lu", stage, (unsigned long)s.deviceBytes, (unsigned long)s.size,
           (unsigned long)s.used, (unsigned long)s.allocated, (unsigned long)s.available);
}

enum { Query = MTLPurgeableStateKeepCurrent, NonVolatile = MTLPurgeableStateNonVolatile,
       Volatile = MTLPurgeableStateVolatile, Empty = MTLPurgeableStateEmpty };
static const char *stateName(NSUInteger s) {
    switch (s) {
        case Query: return "query";
        case NonVolatile: return "nonvolatile";
        case Volatile: return "volatile";
        case Empty: return "empty";
        default: return "unknown";
    }
}

// MTLResource.h: setPurgeableState returns the prior (query: current) state.
// A volatile allocation may become empty between calls. Report the observed states.
static void transitions(const char *name, id target, id<MTLHeap> h) {
    for (NSUInteger from = NonVolatile; from <= Empty; from++) {
        for (NSUInteger to = Query; to <= Empty; to++) {
            [target setPurgeableState:NonVolatile];
            [target setPurgeableState:from];
            NSUInteger before = [target setPurgeableState:Query];
            Sizes a = sizes(h, 256);
            NSUInteger prior = [target setPurgeableState:to];
            NSUInteger after = [target setPurgeableState:Query];
            Sizes b = sizes(h, 256);
            printf("%s %s.%s-to-%s %s | before=%lu returned=%lu after=%lu | device/size/used/allocated/free",
                   before == from ? "INFO" : "SKIP", name, stateName(from), stateName(to),
                   stateName(prior), (unsigned long)before, (unsigned long)prior, (unsigned long)after);
            printSizes("before", a);
            printSizes("after", b);
            puts("");
        }
    }
    [target setPurgeableState:NonVolatile];
}

static void transfer(id<MTLCommandBuffer> cb, id<MTLBuffer> b, id<MTLTexture> t,
                     id<MTLBuffer> out) {
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    if (b) {
        [e copyFromBuffer:out ? b : tag sourceOffset:0 toBuffer:out ?: b destinationOffset:0 size:4];
    } else if (out) {
        [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(1,1,1) toBuffer:out destinationOffset:0
                destinationBytesPerRow:256 destinationBytesPerImage:256];
    } else {
        [e copyFromBuffer:tag sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:256
               sourceSize:MTLSizeMake(1,1,1) toTexture:t destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0,0,0)];
    }
    [e endEncoding];
}

typedef enum { Buffer, Texture, Heap } Kind;
static void probe(Kind kind, const char *name) {
    id<MTLHeap> h = nil;
    id<MTLBuffer> b = nil;
    id<MTLTexture> t = nil;
    if (kind == Heap) {
        MTLHeapDescriptor *d = [MTLHeapDescriptor new];
        d.size = 1 << 20;
        d.storageMode = MTLStorageModePrivate;
        d.hazardTrackingMode = MTLHazardTrackingModeTracked;
        h = [device newHeapWithDescriptor:d];
        b = [h newBufferWithLength:65536 options:MTLResourceStorageModePrivate];
    } else if (kind == Buffer) {
        b = [device newBufferWithLength:65536 options:MTLResourceStorageModePrivate];
    } else {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
            MTLPixelFormatBGRA8Unorm width:128 height:128 mipmapped:NO];
        d.storageMode = MTLStorageModePrivate;
        t = [device newTextureWithDescriptor:d];
    }
    id target = h ?: (id)b ?: t;
    id<MTLBuffer> out = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    if ((!b && !t) || !out) { printf("SKIP %s.allocation | 0\n", name); return; }
    transitions(name, target, h);
    int n = 0, fixed = 0, vol = 0, empty = 0, restored = 0, kept = 0, discarded = 0;
    for (int i = 0; more(i); i++) @autoreleasepool {
        if ([target setPurgeableState:Query] != NonVolatile) break;
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        busy(cb);
        transfer(cb, b, t, nil);
        [cb commit];
        [cb waitUntilScheduled];
        // MTLResource.h: access while purgeable is undefined. Only query in flight.
        BOOL live = cb.status == MTLCommandBufferStatusScheduled;
        NSUInteger state = [target setPurgeableState:Query];
        live &= cb.status == MTLCommandBufferStatusScheduled;
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) continue;
        if (live) {
            n++; fixed += state == NonVolatile; vol += state == Volatile; empty += state == Empty;
        }
        NSUInteger previous = [target setPurgeableState:Volatile];
        NSUInteger returned = [target setPurgeableState:NonVolatile];
        if (returned == Empty) { discarded++; continue; }
        if (previous != NonVolatile || returned != Volatile || [target setPurgeableState:Query] != NonVolatile) continue;
        *(uint32_t *)out.contents = 0;
        id<MTLCommandBuffer> read = [queue commandBuffer];
        transfer(read, b, t, out);
        [read commit];
        [read waitUntilCompleted];
        if (read.status == MTLCommandBufferStatusCompleted) {
            restored++;
            kept += *(uint32_t *)out.contents == 0x55555555;
        }
    }
    printf("%s %s.scheduled %s | n=%d nonvolatile=%d volatile=%d empty=%d\n",
           n ? "INFO" : "SKIP", name, n == fixed ? "nonvolatile" : "other", n, fixed, vol, empty);
    printf("%s %s.restore %s | n=%d kept=%d changed=%d discarded=%d\n",
           restored ? "INFO" : "SKIP", name, restored == kept ? "kept" : "changed",
           restored, kept, restored-kept, discarded);
}

int main(void) { @autoreleasepool {
    if (!setup()) { puts("SKIP purge.setup | 0"); return 0; }
    probe(Buffer, "buffer");
    probe(Texture, "texture");
    probe(Heap, "heap");
    return 0;
} }

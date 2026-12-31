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

enum { Length = 1 << 20 };
static MTLSizeAndAlign layout;
static id<MTLBuffer> result;
static id<MTLHeap> heap(void) {
    MTLHeapDescriptor *d = [MTLHeapDescriptor new];
    d.storageMode = MTLStorageModePrivate;
    d.size = layout.size;
    d.hazardTrackingMode = MTLHazardTrackingModeUntracked;
    return [device newHeapWithDescriptor:d];
}

static id<MTLBuffer> buffer(id<MTLHeap> h) {
    return [h newBufferWithLength:Length options:MTLResourceStorageModePrivate];
}

// The caller has already waited for all uses of this untracked allocation.
static BOOL readWord(id<MTLBuffer> src, uint32_t *word) {
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    *(uint32_t *)result.contents = 0;
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromBuffer:src sourceOffset:0 toBuffer:result destinationOffset:0 size:4];
    [e endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    *word = *(uint32_t *)result.contents;
    return cb.status == MTLCommandBufferStatusCompleted;
}

static void alias(BOOL useEvent) {
    const char *name = useEvent ? "event" : "fence";
    int n = 0, correct = 0, calls = 0, badFlag = 0, allocated = 0;
    Sizes start = {}, first = {}, released = {}, second = {}, done = {};
    for (int i = 0; more(i); i++) @autoreleasepool {
        id<MTLHeap> h = heap();
        if (!h) break;
        start = sizes(h, layout.align);
        // MTLResource.h: heapOffset is always zero for automatic heaps.
        // Require each logical buffer to span the entire heap to establish overlap.
        if (h.size != Length) break;
        __attribute__((objc_precise_lifetime)) id<MTLBuffer> a = buffer(h);
        if (!a) break;
        first = sizes(h, layout.align);
        id<MTLFence> fence = useEvent ? nil : [device newFence];
        id<MTLEvent> event = useEvent ? [device newEvent] : nil;
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        if ((!fence && !event) || !cb) break;
        busy(cb);
        id<MTLBlitCommandEncoder> writer = [cb blitCommandEncoder];
        [writer copyFromBuffer:tag sourceOffset:0 toBuffer:a destinationOffset:0 size:4];
        if (fence) [writer updateFence:fence];
        [writer endEncoding];
        if (event) [cb encodeSignalEvent:event value:1];
        BOOL initial = a.isAliasable;
        [a makeAliasable];
        calls++;
        released = sizes(h, layout.align);
        if (initial || !a.isAliasable) { badFlag++; continue; }
        id<MTLBuffer> b = buffer(h);
        if (!b || a == b) continue;
        allocated++;
        second = sizes(h, layout.align);
        if (event) [cb encodeWaitForEvent:event value:1];
        id<MTLBlitCommandEncoder> reuse = [cb blitCommandEncoder];
        if (fence) [reuse waitForFence:fence];
        [reuse fillBuffer:b range:NSMakeRange(0, Length) value:0xaa];
        [reuse endEncoding];
        [cb commit];
        [cb waitUntilScheduled];
        BOOL live = cb.status == MTLCommandBufferStatusScheduled;
        [cb waitUntilCompleted];
        uint32_t word;
        if (!live || cb.status != MTLCommandBufferStatusCompleted || !readWord(b, &word)) continue;
        done = sizes(h, layout.align);
        n++;
        correct += word == 0xaaaaaaaa;
    }
    // MTLResource.h: isAliasable reports whether makeAliasable succeeded.
    printf("%s %s.makeAliasable | n=%d wrong=%d secondAllocated=%d\n",
           !calls ? "SKIP" : badFlag ? "FAIL" : "PASS", name, calls, badFlag, allocated);
    // MTLBlitCommandEncoder.h fence ordering and fillBuffer value; MTLCommandBuffer.h event wait.
    printf("%s %s.overwrite | n=%d second=%d wrong=%d | device/size/used/allocated/free",
           !n ? "SKIP" : correct == n ? "PASS" : "FAIL", name, n, correct, n-correct);
    printSizes("empty", start);
    printSizes("first", first);
    printSizes("aliasable", released);
    printSizes("second", second);
    printSizes("done", done);
    puts("");
}

static void lifetime(BOOL purge) {
    int n = 0, gone = 0, survived = 0, intact = 0, discarded = 0;
    Sizes before = {}, during = {}, after = {};
    for (int i = 0; more(i); i++) @autoreleasepool {
        __weak id<MTLHeap> weak;
        __attribute__((objc_precise_lifetime)) id<MTLHeap> owner = nil;
        id<MTLBuffer> survivor;
        @autoreleasepool {
            id<MTLHeap> h = heap();
            survivor = buffer(h);
            if (!survivor) break;
            weak = h;
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            busy(cb);
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromBuffer:tag sourceOffset:0 toBuffer:survivor destinationOffset:0 size:4];
            [e endEncoding];
            [cb commit];
            [cb waitUntilScheduled];
            BOOL live = cb.status == MTLCommandBufferStatusScheduled;
            [cb waitUntilCompleted];
            if (!live || cb.status != MTLCommandBufferStatusCompleted) continue;
            before = sizes(h, layout.align);
            if (purge) {
                owner = h;
                [h setPurgeableState:MTLPurgeableStateVolatile];
                during = sizes(h, layout.align);
                MTLPurgeableState prior = [h setPurgeableState:MTLPurgeableStateNonVolatile];
                after = sizes(h, layout.align);
                if (prior == MTLPurgeableStateEmpty) { discarded++; continue; }
                if (prior != MTLPurgeableStateVolatile ||
                    [h setPurgeableState:MTLPurgeableStateKeepCurrent] != MTLPurgeableStateNonVolatile)
                    continue;
            }
        }
        BOOL released = !weak;
        uint32_t word;
        if (!readWord(survivor, &word)) continue;
        n++; gone += released; intact += word == 0x55555555;
        survived += released && word == 0x55555555;
    }
    if (purge) {
        printf("%s heap.restore %s | n=%d intact=%d discarded=%d | device/size/used/allocated/free",
               n ? "INFO" : "SKIP", intact == n ? "kept" : "changed", n, intact, discarded);
        printSizes("before", before);
        printSizes("volatile", during);
        printSizes("restored", after);
        puts("");
    } else {
        printf("%s heap.owner-release %s | n=%d deallocated=%d intact=%d\n",
               n ? "INFO" : "SKIP", gone ? "outlived" : "retained", n, gone, intact);
        printf("%s heap.outlived %s | n=%d intact=%d\n", gone ? "INFO" : "SKIP",
               !gone ? "retained" : survived == gone ? "kept" : "changed", gone, survived);
    }
}

int main(void) { @autoreleasepool {
    if (!setup()) { puts("SKIP heap_alias.setup | 0"); return 0; }
    layout = [device heapBufferSizeAndAlignWithLength:Length options:MTLResourceStorageModePrivate];
    result = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    if (!layout.size || layout.size > 8*Length || !result) {
        puts("SKIP heap_alias.layout | 0"); return 0;
    }
    alias(NO);
    alias(YES);
    lifetime(YES);
    lifetime(NO);
    return 0;
} }

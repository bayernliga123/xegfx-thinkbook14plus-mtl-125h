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

#include <sys/mman.h>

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

static id<MTLBuffer> wrap(dispatch_data_t pages, void *ptr, dispatch_block_t notify) {
    return [device newBufferWithBytesNoCopy:ptr length:getpagesize()
        options:MTLResourceStorageModeShared deallocator:^(void *p, NSUInteger length) {
            (void)p; (void)length;
            (void)dispatch_data_get_size(pages);
            if (notify) notify();
        }];
}

// A separate owner keeps even a premature callback from unmapping GPU memory.
static dispatch_data_t allocate(void **ptr) {
    *ptr = mmap(NULL, getpagesize(), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (*ptr == MAP_FAILED) return nil;
    return dispatch_data_create(*ptr, getpagesize(), NULL, DISPATCH_DATA_DESTRUCTOR_MUNMAP);
}

static void copyWord(id<MTLCommandBuffer> cb, id<MTLBuffer> src) {
    *(uint32_t *)result.contents = 0;
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    [b copyFromBuffer:src sourceOffset:0 toBuffer:result destinationOffset:0 size:4];
    [b endEncoding];
}

typedef enum { Before, Flight, After } Release;
static void lifetime(Release when, const char *name) {
    int n = 0, phaseCounts[6] = {}, scheduled = 0, completed = 0, wrong = 0;
    for (int i = 0; more(i); i++) @autoreleasepool {
        void *ptr;
        __attribute__((objc_precise_lifetime)) dispatch_data_t pages = allocate(&ptr);
        if (!pages) break;
        *(uint32_t *)ptr = 85;
        dispatch_semaphore_t called = dispatch_semaphore_create(0);
        NSObject *lock = [NSObject new];
        __block int phase = 0, observed = 5;
        __block MTLCommandBufferStatus status = MTLCommandBufferStatusNotEnqueued;
        BOOL valid = NO;
        @autoreleasepool {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            __weak id<MTLCommandBuffer> weak = cb;
            __attribute__((objc_precise_lifetime)) id<MTLBuffer> src = wrap(pages, ptr, ^{
                MTLCommandBufferStatus atCall = weak.status;
                @synchronized (lock) { observed = phase; status = atCall; }
                dispatch_semaphore_signal(called);
            });
            if (!src || !cb.retainedReferences) break;
            @autoreleasepool {
                busy(cb);
                copyWord(cb, src);
            }
            if (when == Before) src = nil;
            @synchronized (lock) { phase = 1; }
            [cb commit];
            [cb waitUntilScheduled];
            @synchronized (lock) { phase = 2; }
            valid = cb.status == MTLCommandBufferStatusScheduled;
            if (when == Flight) {
                src = nil;
                valid &= cb.status == MTLCommandBufferStatusScheduled;
            }
            [cb waitUntilCompleted];
            @synchronized (lock) { phase = 3; }
            if (when == After) src = nil;
            valid &= cb.status == MTLCommandBufferStatusCompleted;
            @synchronized (lock) { phase = 4; }
        }
        if (!valid) continue;
        n++;
        wrong += *(uint32_t *)result.contents != 85;
        dispatch_semaphore_wait(called, dispatch_time(DISPATCH_TIME_NOW, 25*NSEC_PER_MSEC));
        @synchronized (lock) {
            phaseCounts[observed]++;
            scheduled += status == MTLCommandBufferStatusScheduled;
            completed += status == MTLCommandBufferStatusCompleted;
        }
    }
    printf("%s release.%s %s | n=%d beforeCommit=%d committing=%d beforeWaitReturned=%d "
           "afterWait=%d drainingOrLater=%d unseen=%d scheduled=%d completed=%d changed=%d\n", n ? "INFO" : "SKIP", name,
           phaseCounts[0] ? "early" : phaseCounts[5] ? "pending" :
           phaseCounts[2] ? "before-return" : "deferred", n, phaseCounts[0], phaseCounts[1],
           phaseCounts[2], phaseCounts[3], phaseCounts[4], phaseCounts[5], scheduled, completed, wrong);
}

typedef enum { NoCopy, Shared, Linear } Source;
static void visibility(Source kind, const char *name) {
    int n = 0, old = 0, fresh = 0, late = 0;
    for (int i = 0; more(i); i++) @autoreleasepool {
        void *ptr = NULL;
        __attribute__((objc_precise_lifetime)) dispatch_data_t pages = nil;
        BOOL managed = kind == Linear && !device.hasUnifiedMemory;
        id<MTLBuffer> src;
        if (kind == NoCopy) {
            pages = allocate(&ptr);
            if (!pages) break;
            src = wrap(pages, ptr, nil);
        } else {
            src = [device newBufferWithLength:16384 options:managed ?
                MTLResourceStorageModeManaged : MTLResourceStorageModeShared];
        }
        if (!src) break;
        id<MTLTexture> t = nil;
        if (kind == Linear) {
            MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
                MTLPixelFormatRGBA8Unorm width:64 height:64 mipmapped:NO];
            d.storageMode = src.storageMode;
            d.usage = MTLTextureUsageShaderRead;
            NSUInteger alignment = [device minimumLinearTextureAlignmentForPixelFormat:d.pixelFormat];
            if (!alignment || 256 % alignment) break;
            t = [src newTextureWithDescriptor:d offset:0 bytesPerRow:256];
            if (!t) break;
        }
        volatile uint32_t *word = src.contents;
        *word = 17;
        if (managed) [src didModifyRange:NSMakeRange(0,4)];
        id<MTLCommandBuffer> first = [queue commandBuffer], read = [queue commandBuffer];
        if (!first || !read) break;
        busy(first);
        if (t) readPixel(read, t); else copyWord(read, src);
        [first commit];
        [first waitUntilScheduled];
        [read commit];
        BOOL live = first.status == MTLCommandBufferStatusScheduled &&
                    (read.status == MTLCommandBufferStatusCommitted ||
                     read.status == MTLCommandBufferStatusScheduled);
        if (live) {
            *word = 85;
            if (managed) [src didModifyRange:NSMakeRange(0,4)];
        }
        double written = CACurrentMediaTime();
        [first waitUntilCompleted];
        [read waitUntilCompleted];
        // MTLCommandBuffer.h: GPUStartTime is host time. Reject missing or overlapping samples.
        if (!live || first.status != MTLCommandBufferStatusCompleted ||
            read.status != MTLCommandBufferStatusCompleted || read.GPUStartTime <= written) {
            late++;
            continue;
        }
        uint32_t value = *(uint32_t *)result.contents;
        n++; old += value == 17; fresh += value == 85;
    }
    printf("%s write.%s %s | n=%d old=%d new=%d other=%d unverified=%d\n",
           n ? "INFO" : "SKIP", name, fresh == n ? "new" : old == n ? "old" : "mixed",
           n, old, fresh, n-old-fresh, late);
}

int main(void) { @autoreleasepool {
    if (!setup() || !setupReader()) { puts("SKIP nocopy.setup | 0"); return 0; }
    lifetime(Before, "before-commit");
    lifetime(Flight, "scheduled");
    lifetime(After, "completed");
    visibility(NoCopy, "nocopy");
    visibility(Shared, "shared");
    visibility(Linear, "linear");
    return 0;
} }

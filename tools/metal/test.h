// Define CASE and the number of 32-bit result words N before including.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static id<MTLDevice> dev;
static id<MTLCommandQueue> queue;
static uint64_t seed;
static uint32_t want[N], got[N];
static void model(void);
static void execute(void);
static void history(size_t first);
#ifndef HISTORY
static void history(size_t first) {}
#endif

static void timeout(int sig) {
    static const char s[] = "FAIL " CASE ": timeout after 18 seconds\n";
    (void)write(STDOUT_FILENO, s, sizeof s - 1);
    _exit(1);
}

static void stop(BOOL skip, NSString *why) __attribute__((noreturn));
static void stop(BOOL skip, NSString *why) {
    NSString *msg = [[why componentsSeparatedByCharactersInSet:
                      NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    printf("%s " CASE ": %s\n", skip ? "SKIP" : "FAIL", msg.UTF8String ?: "unknown error");
    _exit(skip ? 0 : 1);
}
#define REQUIRE(x) do { if (!(x)) stop(NO, @#x); } while (0)
#define NEED(x, reason) do { if (!(x)) stop(YES, @reason); } while (0)

static inline id<MTLCommandBuffer> command(id<MTLCommandQueue> q) {
    id<MTLCommandBuffer> cb = [q commandBuffer];
    REQUIRE(cb);
    cb.label = @CASE;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> b) {
        if (b.status == MTLCommandBufferStatusError) stop(NO, b.error.description);
    }];
    return cb;
}
static inline void waitFor(id<MTLCommandBuffer> cb) {
    [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted)
        stop(NO, cb.error.description ?: @"wait returned before completion");
}
static inline void finish(id<MTLCommandBuffer> cb) {
    [cb commit];
    waitFor(cb);
}
static inline id<MTLBuffer> shared(size_t bytes) {
    REQUIRE(bytes && bytes <= 64 * 1024 * 1024);
    id<MTLBuffer> b = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    REQUIRE(b);
    memset(b.contents, 0xcd, bytes);
    return b;
}
static inline id<MTLLibrary> library(NSString *source) {
    NSError *error = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:
        [@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:source]
        options:nil error:&error];
    if (!lib) stop(NO, error.description);
    return lib;
}
static inline id<MTLComputePipelineState> compute(id<MTLLibrary> lib, NSString *name) {
    NSError *error = nil;
    id<MTLFunction> f = [lib newFunctionWithName:name];
    REQUIRE(f);
    id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:f error:&error];
    if (!p) stop(NO, error.description);
    return p;
}
#define TRIANGLE @"vertex float4 vs(uint i [[vertex_id]]) {\n" \
    " return float4(i == 1 ? 3.0f : -1.0f, i == 2 ? 3.0f : -1.0f, 0.5f, 1.0f); }\n"
#define RGBA MTLPixelFormatRGBA8Unorm
static inline id<MTLRenderPipelineState> render(MTLRenderPipelineDescriptor *p) {
    NSError *error = nil;
    id<MTLRenderPipelineState> s = [dev newRenderPipelineStateWithDescriptor:p error:&error];
    if (!s) stop(NO, error.description);
    return s;
}
static inline MTLTextureDescriptor *target(int w, int h) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:RGBA
        width:w height:h mipmapped:NO];
    d.storageMode = MTLStorageModePrivate;
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    return d;
}
static inline id<MTLTexture> texture(MTLTextureDescriptor *d) {
    id<MTLTexture> t = [dev newTextureWithDescriptor:d];
    REQUIRE(t);
    return t;
}
// Keep alternate allocations alive. Clear matching targets to dirty both pixels and metadata.
static NSMutableArray *anchors;
static inline void poison(MTLTextureDescriptor *d) {
    anchors = [NSMutableArray new];
    @autoreleasepool {
        id<MTLCommandBuffer> cb = command(queue);
        for (int i = 0; i < 24; ++i) {
            id<MTLTexture> t = texture(d);
            if (i & 1) [anchors addObject:t];
            for (NSUInteger s = 0; s < d.arrayLength; ++s)
                for (NSUInteger l = 0; l < d.mipmapLevelCount; ++l) {
                    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
                    BOOL st = d.pixelFormat == MTLPixelFormatStencil8;
                    MTLRenderPassAttachmentDescriptor *a = st ? (id)p.stencilAttachment : p.colorAttachments[0];
                    a.texture = t;
                    a.slice = s;
                    a.level = l;
                    a.loadAction = MTLLoadActionClear;
                    a.storeAction = MTLStoreActionStore;
                    if (st) p.stencilAttachment.clearStencil = 255;
                    else p.colorAttachments[0].clearColor = MTLClearColorMake(1,1,1,1);
                    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
                    REQUIRE(e);
                    [e endEncoding];
                }
        }
        finish(cb);
    }
}
static inline void readPlane(id<MTLBlitCommandEncoder> b, id<MTLTexture> t,
                             int slice, int level, id<MTLBuffer> out, size_t offset) {
    NSUInteger w = t.width >> level, h = t.height >> level;
    NSUInteger row = w * (t.pixelFormat == MTLPixelFormatStencil8 ? 1 : 4);
    REQUIRE(b && w && h && !(row % 256) && offset + h * row <= out.length);
    [b copyFromTexture:t sourceSlice:slice sourceLevel:level sourceOrigin:MTLOriginMake(0,0,0)
        sourceSize:MTLSizeMake(w,h,1) toBuffer:out destinationOffset:offset
        destinationBytesPerRow:row destinationBytesPerImage:0];
}

// DRY=1: for a Mesa that sends nothing to the GPU. Proves that first, then says so on stderr.
static void dry(void) {
    if (!getenv("DRY")) return;
    setenv("XG_DRY_RUN", "1", 1);
    id<MTLBuffer> b = shared(256);
    memset(b.contents, 0xab, 256);
    id<MTLCommandBuffer> cb = command(queue);
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e fillBuffer:b range:NSMakeRange(0, 256) value:7];
    [e endEncoding];
    finish(cb);
    if (*(uint8_t *)b.contents != 0xab) stop(NO, @"refused: this Mesa executes");
    fputs("DRY RUN PROVED\n", stderr);
}
static int check(void) {
    size_t first = N, count = 0;
    for (size_t i = 0; i < N; ++i) {
        if (got[i] == want[i]) continue;
        if (!count++) first = i;
    }
    if (!count) puts("PASS " CASE);
    else {
        printf("FAIL " CASE ": word %zu expected %08x found %08x, %zu wrong",
               first, want[first], got[first], count);
        history(first);
        putchar('\n');
    }
    return count != 0;
}

#ifndef OWN_MAIN
int main(int argc, char **argv) {
    setbuf(stdout, NULL);
    signal(SIGALRM, timeout);
    alarm(18);
    @autoreleasepool {
        seed = argc > 1 ? strtoull(argv[1], NULL, 0) : 1;
        model();
#ifdef SELFTEST
        (void)execute;
        memcpy(got, want, sizeof got);
        int bad = check();
        got[N - 1] ^= 1;
        return bad + check();
#else
        dev = MTLCreateSystemDefaultDevice();
        NEED(dev, "no Metal device");
        NEED([dev supportsFamily:MTLGPUFamilyMac2], "requires Mac2");
        queue = [dev newCommandQueue];
        REQUIRE(queue);
        dry();
        execute();
        return check();
#endif
    }
}
#endif

// 2200 small textures that shaders may read and write, all alive, READ through their resource IDs in an argument buffer. Every one must show its own colour.
#define CASE "many_ids"
#define OWN_MAIN
enum { N = 1 };
#import <QuartzCore/QuartzCore.h>
#include "test.h"
static void model(void) {}
static void execute(void) {}
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; enum { K = 2200 }; int bad = 0;
    id<MTLLibrary> lib = library(@"struct A { texture2d<float> t; };\nkernel void rd(constant A *a [[buffer(0)]], device float *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = a[i].t.read(uint2(1)).r; }\n");
    id<MTLComputePipelineState> ps = compute(lib, @"rd");
    for (int wr = 0; wr < 2; wr++) @autoreleasepool {
        NSMutableArray *all = [NSMutableArray new]; id<MTLBuffer> ab = shared(K * 8), out = shared(K * 4);
        id<MTLBuffer> fill = shared(K * 1024); id<MTLCommandBuffer> up = command(queue); id<MTLBlitCommandEncoder> b = [up blitCommandEncoder]; double T0 = CACurrentMediaTime(), tn = 0, tr = 0, ti = 0; for (int i = 0; i < K; i++) { double q0 = CACurrentMediaTime(); MTLTextureDescriptor *d = target(4, 4); d.pixelFormat = MTLPixelFormatR32Float; d.storageMode = MTLStorageModePrivate; d.usage = MTLTextureUsageShaderRead | (wr ? MTLTextureUsageShaderWrite : 0); id<MTLTexture> t = [dev newTextureWithDescriptor:d]; REQUIRE(t); tn += CACurrentMediaTime() - q0; q0 = CACurrentMediaTime();
            for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) ((float *)((char *)fill.contents + i * 1024 + y * 256))[x] = i + 1;
            [b copyFromBuffer:fill sourceOffset:i * 1024 sourceBytesPerRow:256 sourceBytesPerImage:1024 sourceSize:MTLSizeMake(4, 4, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; tr += CACurrentMediaTime() - q0; q0 = CACurrentMediaTime(); [all addObject:t]; ((MTLResourceID *)ab.contents)[i] = t.gpuResourceID; ti += CACurrentMediaTime() - q0; if (i == 299) printf("  first 300: make %.0f ms, fill %.0f ms, id %.0f ms\n", tn * 1e3, tr * 1e3, ti * 1e3); }
        printf("  all made after %.0f ms\n", (CACurrentMediaTime() - T0) * 1e3); [b endEncoding]; [up commit];
        id<MTLCommandBuffer> cb = command(queue); id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:ps]; [e setBuffer:ab offset:0 atIndex:0]; [e setBuffer:out offset:0 atIndex:1]; for (id<MTLTexture> t in all) [e useResource:t usage:MTLResourceUsageRead];
        [e dispatchThreads:MTLSizeMake(K, 1, 1) threadsPerThreadgroup:MTLSizeMake(8, 1, 1)]; [e endEncoding]; finish(cb); 
        int k = 0, first = -1; for (int i = 0; i < K; i++) if (((float *)out.contents)[i] != i + 1) { if (!k++) first = i; } bad += k != 0; printf("%s %s: %d of %d textures wrong, first %d\n", k ? "FAIL" : "PASS", wr ? "read and write usage" : "read usage", k, K, first);
    }
    printf("DONE many_ids: %d of 2 cases failed\n", bad); return bad != 0;
} }

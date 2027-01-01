// alias [reps]: a texture of a heap is written by a kernel, read by a second one and given back (makeAliasable); a buffer then gets the same place, a third
// kernel writes it, a blit and a fourth kernel read it. Every step is its own encoder, as MPS does it. The buffer must hold what the third kernel wrote.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static id<MTLComputePipelineState> ps(NSString *n) { NSError *e = nil; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:&e]; if (!p) { printf("no %s: %s\n", n.UTF8String, e.description.UTF8String); exit(2); } return p; }
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
 "kernel void wr(texture2d<float, access::write> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { t.write(float4(0.01f + 0.001f*(p.x + p.y*t.get_width())), p); }\n"
 "kernel void rd(texture2d<float, access::read> t [[texture(0)]], device float *o [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { o[p.x + p.y*t.get_width()] = t.read(p).x; }\n"
 "kernel void smp(texture2d<float> t [[texture(0)]], device float *o [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { constexpr sampler s(coord::pixel); o[p.x + p.y*t.get_width()] = t.sample(s, float2(p) + 0.5f).x; }\n"
 "kernel void put(device float *w [[buffer(0)]], constant float &k [[buffer(1)]], uint i [[thread_position_in_grid]]) { w[i] = k + float(i); }\n"
 "kernel void get(device const float *w [[buffer(0)]], device float *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = w[i]; }\n";
int main(int argc, char **argv) { @autoreleasepool {
    int reps = argc > 1 ? atoi(argv[1]) : 20; dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError *e = nil; lib = [dev newLibraryWithSource:src options:nil error:&e];
    if (!lib) { printf("library: %s\n", e.description.UTF8String); return 2; }
    id<MTLComputePipelineState> wr = ps(@"wr"), rd = ps(@"rd"), smp = ps(@"smp"), put = ps(@"put"), get = ps(@"get");
    const struct { const char *name; MTLPixelFormat f; int bpp; } fm[] = {{"r16f",MTLPixelFormatR16Float,2},{"r32f",MTLPixelFormatR32Float,4},{"rgba8",MTLPixelFormatRGBA8Unorm,4},{"rgba16f",MTLPixelFormatRGBA16Float,8},{"rgba32f",MTLPixelFormatRGBA32Float,16},{"a8",MTLPixelFormatA8Unorm,1},{"r8",MTLPixelFormatR8Unorm,1},{"rg8",MTLPixelFormatRG8Unorm,2},{"bgra8",MTLPixelFormatBGRA8Unorm,4},{"rgb10a2",MTLPixelFormatRGB10A2Unorm,4},{"rg11b10",MTLPixelFormatRG11B10Float,4}};
    const int sizes[] = {8, 64, 300, 1000}; int total = 0, wrong = 0;
    for (int f = 0; f < (int)(sizeof fm / sizeof *fm); f++) { const int t0 = total, w0 = wrong; for (int si = 0; si < 4; si++) for (int mode = 0; mode < 6; mode++) for (int tr = 1; tr <= 2; tr++) {
        if (mode > 3 && tr == 1) continue; int n = sizes[si], bad = 0, same = 0; char first[200] = ""; __block id<MTLHeap> kept = nil;
        // mode 0: write, read, buffer. 1: write, sample, buffer. 2: write, buffer. 3: as 0 with all steps in one encoder
        for (int r = 0; r < reps; r++) @autoreleasepool {
            MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.size = 32 << 20; hd.storageMode = MTLStorageModePrivate; hd.hazardTrackingMode = tr;
            id<MTLHeap> h = mode == 5 && kept ? kept : [dev newHeapWithDescriptor:hd]; kept = h;
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fm[f].f width:n height:n mipmapped:NO];
            td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModePrivate; td.hazardTrackingMode = tr;
            id<MTLTexture> t = [h newTextureWithDescriptor:td]; id<MTLBuffer> side = [dev newBufferWithLength:n*n*4 options:0], o1 = [dev newBufferWithLength:64 options:0], o2 = [dev newBufferWithLength:64 options:0];
            id<MTLFence> fe = [dev newFence];
            id<MTLCommandBuffer> cb = [q commandBuffer]; __block id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder];
            void (^next)(void) = ^{ if (mode == 3) { [c memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeTextures]; return; } if (mode < 4) [c updateFence:fe]; [c endEncoding]; c = [cb computeCommandEncoder]; if (mode < 4) [c waitForFence:fe]; };
            [c setComputePipelineState:wr]; [c setTexture:t atIndex:0]; [c dispatchThreads:MTLSizeMake(n, n, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; next();
            if (mode != 2) { [c setComputePipelineState:mode == 1 ? smp : rd]; [c setTexture:t atIndex:0]; [c setBuffer:side offset:0 atIndex:0]; [c dispatchThreads:MTLSizeMake(n, n, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; next(); }
            NSUInteger off = t.heapOffset; [t makeAliasable];
            id<MTLBuffer> w = [h newBufferWithLength:64 options:MTLResourceStorageModePrivate | (tr << MTLResourceHazardTrackingModeShift)]; same += w.heapOffset == off;
            float k = 100.0f + r; [c setComputePipelineState:put]; [c setBuffer:w offset:0 atIndex:0]; [c setBytes:&k length:4 atIndex:1]; [c dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; next();
            [c setComputePipelineState:get]; [c setBuffer:w offset:0 atIndex:0]; [c setBuffer:o2 offset:0 atIndex:1]; [c dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)];
            if (mode < 4) [c updateFence:fe]; [c endEncoding];
            id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; if (mode < 4) [b waitForFence:fe]; [b copyFromBuffer:w sourceOffset:0 toBuffer:o1 destinationOffset:0 size:64]; [b endEncoding];
            [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("ERROR %s\n", cb.error.description.UTF8String); return 3; }
            const float *p1 = o1.contents, *p2 = o2.contents; int miss = 0; for (int i = 0; i < 16; i++) if (p1[i] != k + i || p2[i] != k + i) { if (!miss && !bad) snprintf(first, sizeof first, "[%d] blit %g kernel %g want %g", i, p1[i], p2[i], k + i); miss = 1; }
            bad += miss;
        }
        total += reps; wrong += bad; static const char *mn[] = {"write+read", "write+sample", "write", "one encoder", "no fence", "heap kept"};
        if (bad || same != reps) printf("%-8s %3dx%-3d %-12s %-9s same place %d/%d  wrong %d  %s\n", fm[f].name, n, n, mn[mode], tr == 1 ? "untracked" : "tracked", same, reps, bad, first);
    }
    printf("%s %s: texture written by a kernel, then a buffer in its place: %d cases, %d wrong\n", wrong > w0 ? "FAIL" : "PASS", fm[f].name, total - t0, wrong - w0); }
    printf("DONE %d cases, %d wrong\n", total, wrong); return wrong != 0;
} }

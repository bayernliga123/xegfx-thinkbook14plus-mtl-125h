// alias2 [reps]: every way to fill a texture of a heap x every way to fill the buffer that gets its place afterwards (tracked heap, no fences), and the reverse
// order (the buffer first, then a texture in its place). The second resource must hold what was written last.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
 "struct V { float4 p [[position]]; };\n"
 "vertex V vs(uint i [[vertex_id]]) { V v; v.p = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0.5, 1); return v; }\n"
 "fragment float4 fs(V v [[stage_in]]) { return float4(0.25f + 0.001f*v.p.x); }\n"
 "kernel void wr(texture2d<float, access::write> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { t.write(float4(0.25f + 0.001f*p.x), p); }\n"
 "kernel void rd(texture2d<float, access::read> t [[texture(0)]], device float *o [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { o[p.x + p.y*16] = t.read(p).x; }\n"
 "kernel void put(device float *w [[buffer(0)]], constant float &k [[buffer(1)]], uint i [[thread_position_in_grid]]) { w[i] = k + float(i); }\n"
 "kernel void get(device const float *w [[buffer(0)]], device float *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = w[i]; }\n";
static id<MTLComputePipelineState> ps(NSString *n) { NSError *e = nil; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:&e]; if (!p) { printf("no %s\n", n.UTF8String); exit(2); } return p; }
int main(int argc, char **argv) { @autoreleasepool {
    int reps = argc > 1 ? atoi(argv[1]) : 4; dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError *e = nil; lib = [dev newLibraryWithSource:src options:nil error:&e];
    if (!lib) { printf("library: %s\n", e.description.UTF8String); return 2; }
    id<MTLComputePipelineState> wr = ps(@"wr"), rd = ps(@"rd"), put = ps(@"put"), get = ps(@"get");
    enum { TK, TR, TC, TB, TM, TD, TN }; static const char *tn[] = {"kernel", "draw", "clear", "blit", "msaa draw", "depth draw"};
    enum { BK, BC, BF, BN }; static const char *bn[] = {"kernel", "blit copy", "blit fill"};
    const MTLPixelFormat F = MTLPixelFormatRGBA8Unorm, D = MTLPixelFormatDepth32Float;
    static id<MTLRenderPipelineState> rp[3];
    for (int k = 0; k < 3; k++) { MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"vs"]; d.fragmentFunction = k == 2 ? nil : [lib newFunctionWithName:@"fs"];
        if (k < 2) d.colorAttachments[0].pixelFormat = F; else d.depthAttachmentPixelFormat = D; d.rasterSampleCount = k == 1 ? 4 : 1; rp[k] = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!rp[k]) { printf("pipeline %s\n", e.description.UTF8String); return 2; } }
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthWriteEnabled = YES; dd.depthCompareFunction = MTLCompareFunctionAlways; id<MTLDepthStencilState> ds = [dev newDepthStencilStateWithDescriptor:dd];
    const int sizes[] = {16, 200, 1024}; int total = 0, wrong = 0;
    for (int dir = 0; dir < 2; dir++) for (int tk = 0; tk < TN; tk++) for (int bk = 0; bk < BN; bk++) for (int us = 0; us < 2; us++) for (int si = 0; si < 3; si++) {
        const int n = sizes[si]; int bad = 0, same = 0; char first[160] = "";
        if (us == 0 && tk == TK) continue;                        // us 1: the texture may also be written by kernels
        if (us == 1 && (tk == TM || tk == TD)) continue;
        if (dir == 1 && (tk == TM || tk == TD || tk == TC)) continue;
        for (int r = 0; r < reps; r++) @autoreleasepool {
            MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.size = 64 << 20; hd.storageMode = MTLStorageModePrivate; hd.hazardTrackingMode = MTLHazardTrackingModeTracked; id<MTLHeap> h = [dev newHeapWithDescriptor:hd];
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:tk == TD ? D : F width:n height:n mipmapped:NO];
            td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | (us ? MTLTextureUsageShaderWrite : 0); td.storageMode = MTLStorageModePrivate; td.hazardTrackingMode = MTLHazardTrackingModeTracked;
            if (tk == TM) { td.textureType = MTLTextureType2DMultisample; td.sampleCount = 4; }
            id<MTLBuffer> o = [dev newBufferWithLength:4096 options:0], in = [dev newBufferWithLength:n*n*4 options:0]; memset(in.contents, 64, n*n*4);
            float k = 100.0f + r; id<MTLBuffer> ks = [dev newBufferWithLength:64 options:0]; for (int i = 0; i < 16; i++) ((float *)ks.contents)[i] = k + i;
            __block id<MTLCommandBuffer> cb = [q commandBuffer];
            void (^fillTexture)(id<MTLTexture>) = ^(id<MTLTexture> t) {
                if (tk == TK) { id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:wr]; [c setTexture:t atIndex:0]; [c dispatchThreads:MTLSizeMake(n, n, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [c endEncoding]; }
                else if (tk == TB) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromBuffer:in sourceOffset:0 sourceBytesPerRow:n*4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(n, n, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding]; }
                else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; if (tk == TD) { p.depthAttachment.texture = t; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.clearDepth = 0.75; p.depthAttachment.storeAction = MTLStoreActionStore; }
                    else { p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(0.25, 0.25, 0.25, 0.25); p.colorAttachments[0].storeAction = MTLStoreActionStore; }
                    id<MTLRenderCommandEncoder> c = [cb renderCommandEncoderWithDescriptor:p]; if (tk != TC) { [c setRenderPipelineState:rp[tk == TM ? 1 : tk == TD ? 2 : 0]]; if (tk == TD) [c setDepthStencilState:ds]; [c drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } [c endEncoding]; }
            };
            void (^fillBuffer)(id<MTLBuffer>) = ^(id<MTLBuffer> w) {
                if (bk == BK) { id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:put]; [c setBuffer:w offset:0 atIndex:0]; [c setBytes:&k length:4 atIndex:1]; [c dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; [c endEncoding]; }
                else { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; if (bk == BC) [b copyFromBuffer:ks sourceOffset:0 toBuffer:w destinationOffset:0 size:64]; else [b fillBuffer:w range:NSMakeRange(0, 64) value:0x42]; [b endEncoding]; }
            };
            if (dir == 0) {
                id<MTLTexture> t = [h newTextureWithDescriptor:td]; if (!t) { printf("no texture\n"); return 2; } fillTexture(t); NSUInteger off = t.heapOffset; [t makeAliasable];
                id<MTLBuffer> w = [h newBufferWithLength:64 options:MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeTracked]; same += w.heapOffset == off; fillBuffer(w);
                id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromBuffer:w sourceOffset:0 toBuffer:o destinationOffset:0 size:64]; [b endEncoding];
                id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:get]; [c setBuffer:w offset:0 atIndex:0]; [c setBuffer:o offset:256 atIndex:1]; [c dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; [c endEncoding];
                [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("ERROR %s\n", cb.error.description.UTF8String); return 3; }
                const float *a = o.contents; float f; memset(&f, 0x42, 4); int miss = 0; for (int i = 0; i < 16; i++) { float want = bk == BF ? f : k + i; if (a[i] != want || a[64 + i] != want) { if (!miss && !bad) snprintf(first, sizeof first, "[%d] blit %g kernel %g want %g", i, a[i], a[64 + i], want); miss = 1; } } bad += miss;
            } else {
                id<MTLBuffer> w = [h newBufferWithLength:n*n*4 options:MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeTracked]; fillBuffer(w); NSUInteger off = w.heapOffset; [w makeAliasable];
                id<MTLTexture> t = [h newTextureWithDescriptor:td]; if (!t) { printf("no texture\n"); return 2; } same += t.heapOffset == off; fillTexture(t);
                id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:rd]; [c setTexture:t atIndex:0]; [c setBuffer:o offset:0 atIndex:0]; [c dispatchThreads:MTLSizeMake(16, 16, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [c endEncoding];
                id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(16, 16, 1) toBuffer:o destinationOffset:1024 destinationBytesPerRow:64 destinationBytesPerImage:0]; [b endEncoding];
                [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("ERROR %s\n", cb.error.description.UTF8String); return 3; }
                const float *a = o.contents; const uint8_t *b8 = (const uint8_t *)o.contents + 1024; int miss = 0;
                for (int i = 0; i < 256; i++) { float want = tk == TB ? 64 / 255.0f : 0.25f + 0.001f * (i % 16 + (tk == TR ? 0.5f : 0)); if (fabsf(a[i] - want) > 0.003f || fabsf(b8[i*4] / 255.0f - want) > 0.003f) { if (!miss && !bad) snprintf(first, sizeof first, "[%d] kernel %g blit %g want %g", i, a[i], b8[i*4] / 255.0f, want); miss = 1; } } bad += miss;
            }
        }
        total += reps; wrong += bad;
        if (bad || same != reps) printf("%s  texture by %-10s buffer by %-9s %s %4d  same place %d/%d  wrong %d  %s\n", dir ? "buffer, then texture" : "texture, then buffer", tn[tk], bn[bk], us ? "+write" : "      ", n, same, reps, bad, first);
    }
    printf("%s heap place, every writer: %d cases, %d wrong\nDONE\n", wrong ? "FAIL" : "PASS", total, wrong); return wrong != 0;
} }

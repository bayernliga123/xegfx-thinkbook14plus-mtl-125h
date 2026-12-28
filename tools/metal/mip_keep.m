// Only level 0 of a texture with 4 levels is written, by a copy: a shader that samples level 1 or 2 must see it (Core Animation relies on that).
// And: what the app writes into a smaller level stays. One line per case.
#define CASE "mip_keep"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
enum { RED = 0xff0000ff, GREEN = 0xff00ff00 };
static int bad, ran;
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue];
    id<MTLLibrary> lib = library(TRIANGLE @"fragment float4 fs(float4 p [[position]], texture2d<float> t [[texture(0)]], constant float &l [[buffer(0)]]) { constexpr sampler s(filter::nearest, mip_filter::nearest); return t.sample(s, float2(0.5), level(l)); }\n"
        "kernel void ks(texture2d<float> t [[texture(0)]], constant float &l [[buffer(0)]], device uint *o [[buffer(1)]]) { constexpr sampler s(filter::nearest, mip_filter::nearest); *o = pack_float_to_unorm4x8(t.sample(s, float2(0.5), level(l))); }\n");
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [lib newFunctionWithName:@"vs"]; pd.fragmentFunction = [lib newFunctionWithName:@"fs"]; pd.colorAttachments[0].pixelFormat = RGBA;
    id<MTLRenderPipelineState> ps = render(pd); id<MTLComputePipelineState> ks = compute(lib, @"ks"); dry();
    id<MTLBuffer> src = shared(131072); for (int i = 0; i < 32768; i++) ((uint32_t *)src.contents)[i] = i < 16384 ? RED : GREEN;
    static const char *hn[] = { "same command buffer, render", "same command buffer, kernel", "next command buffer, committed at once", "next command buffer, after a wait", "read encoded first", "two copies in one encoder", "getBytes", "level 1 written in the same blit encoder", "level 1 written in a blit encoder of its own", "level 1 drawn in the same command buffer", "generateMipmaps after it", "copy again, once more sampled" };
    for (int size = 32; size <= 128; size *= 4) for (int target_ = 0; target_ < 2; target_++) for (int how = 0; how < 12; how++) for (int lev = 1; lev < 3; lev++) @autoreleasepool {
        MTLTextureDescriptor *d = target(size, size); d.mipmapLevelCount = 4; if (!target_) d.usage = MTLTextureUsageShaderRead; if (how == 9 && !target_) continue; if (how >= 7 && how <= 9 && lev == 2) continue;   // nobody wrote level 2 there
        id<MTLTexture> t = texture(d), u = texture(d), o = texture(target(16, 16)); id<MTLBuffer> out = shared(4096); __block uint32_t got1 = 0;
        void (^copy)(id<MTLBlitCommandEncoder>, id<MTLTexture>, int, size_t) = ^(id<MTLBlitCommandEncoder> e, id<MTLTexture> x, int l, size_t from) { NSUInteger s = size >> l;
            [e copyFromBuffer:src sourceOffset:from sourceBytesPerRow:512 sourceBytesPerImage:512 * s sourceSize:MTLSizeMake(s, s, 1) toTexture:x destinationSlice:0 destinationLevel:l destinationOrigin:MTLOriginMake(0,0,0)]; };
        void (^kernel)(id<MTLCommandBuffer>, id<MTLTexture>) = ^(id<MTLCommandBuffer> cb, id<MTLTexture> x) { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; float l = lev; [e setComputePipelineState:ks]; [e setTexture:x atIndex:0]; [e setBytes:&l length:4 atIndex:0]; [e setBuffer:out offset:0 atIndex:1];
            [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [e endEncoding]; };
        id<MTLCommandBuffer> a = command(queue), b = command(queue); [a enqueue]; [b enqueue]; uint32_t want1 = how >= 7 && how <= 9 ? GREEN : RED; const BOOL early = how == 4; if (early) kernel(b, t);
        id<MTLBlitCommandEncoder> e = [a blitCommandEncoder]; if (how == 11) copy(e, t, 0, 65536); else copy(e, t, 0, 0); if (how == 5) copy(e, u, 0, 0); if (how == 7) copy(e, t, 1, 65536); if (how == 10) [e generateMipmapsForTexture:t]; [e endEncoding];
        if (how == 8) { e = [a blitCommandEncoder]; copy(e, t, 1, 65536); [e endEncoding]; }
        if (how == 9) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t; p.colorAttachments[0].level = 1; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 0, 1); [[a renderCommandEncoderWithDescriptor:p] endEncoding]; }
        if (how == 11) { kernel(a, t); e = [a blitCommandEncoder]; copy(e, t, 0, 0); [e endEncoding]; }
        if (how == 0) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = o; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore; float l = lev;
            id<MTLRenderCommandEncoder> r = [a renderCommandEncoderWithDescriptor:p]; [r setRenderPipelineState:ps]; [r setFragmentTexture:t atIndex:0]; [r setFragmentBytes:&l length:4 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [r endEncoding];
            e = [a blitCommandEncoder]; [e copyFromTexture:o sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(16,16,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:0]; [e endEncoding]; }
        else if (how == 1) kernel(a, t);
        [a commit]; if (how == 3) waitFor(a);
        if (!early && how != 0 && how != 1 && how != 6) kernel(b, how == 5 ? u : t); [b commit]; waitFor(a); waitFor(b); got1 = *(uint32_t *)out.contents;
        if (how == 6) { id<MTLBuffer> h = shared(65536); id<MTLCommandBuffer> cb = command(queue); e = [cb blitCommandEncoder]; [e copyFromTexture:t sourceSlice:0 sourceLevel:lev sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(size >> lev, size >> lev, 1) toBuffer:h destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:0]; [e endEncoding]; finish(cb); got1 = *(uint32_t *)h.contents; }
        ran++; const BOOL w = got1 != want1; bad += w; printf("%s %s, %dpx%s, level %d", w ? "FAIL" : "PASS", hn[how], size, target_ ? " target" : "", lev); if (w) printf(": %08x expected, %08x found", want1, got1); printf("\n");
    }
    printf("DONE mip_keep: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

// Three command buffers on one 4x target (colour or depth): c0 clears and draws the left half, b loads and draws the top half, a reads (0 samples it in a
// shader, 1 loads and resolves it, 2 a pass with DontCare that covers everything first). Encoded in every order of a and b, run c0 b a. Also the stencil of depth32+stencil8.
#define CASE "ms_mixed"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
static int bad, ran;
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue];
    id<MTLLibrary> lib = library(@"struct V { float4 p [[position]]; }; vertex V vz(uint i [[vertex_id]], constant float &z [[buffer(0)]]) { V v; v.p = float4(i == 1 ? 3.0f : -1.0f, i == 2 ? 3.0f : -1.0f, z, 1); return v; }\n"
        "fragment float4 fz(V v [[stage_in]]) { return float4(v.p.z, 0, 0, 1); }\n"
        "fragment float4 rd(V v [[stage_in]], depth2d_ms<float> t [[texture(0)]]) { return float4(t.read(uint2(v.p.xy), 1), 0, 0, 1); }\n"
        "fragment float4 rc(V v [[stage_in]], texture2d_ms<float> t [[texture(0)]]) { return float4(t.read(uint2(v.p.xy), 1).r, 0, 0, 1); }\n"); dry();
    const int rounds = getenv("DRY") ? 1 : 4;
    static id<MTLRenderPipelineState> draw[2], rd[2]; for (int k = 0; k < 2; k++) { MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:@"vz"]; p.fragmentFunction = k ? nil : [lib newFunctionWithName:@"fz"]; p.rasterSampleCount = 4;
        if (k) p.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float; else p.colorAttachments[0].pixelFormat = MTLPixelFormatR32Float; draw[k] = render(p);
        p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:@"vz"]; p.fragmentFunction = [lib newFunctionWithName:k ? @"rd" : @"rc"]; p.colorAttachments[0].pixelFormat = MTLPixelFormatR32Float; rd[k] = render(p); }
    MTLDepthStencilDescriptor *sd = [MTLDepthStencilDescriptor new]; sd.depthCompareFunction = MTLCompareFunctionAlways; sd.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [dev newDepthStencilStateWithDescriptor:sd];
    for (int k = 0; k < 2; k++) for (int size = 32; size <= 512; size *= 4) for (int how = 0; how < 3; how++) for (int before = 0; before < 2; before++) for (int order = 0; order < 2; order++) for (int clear = 0; clear < 2; clear++) {
        int wrong = 0; float g1 = 0, w1 = 0;
        for (int r = 0; r < rounds; r++) @autoreleasepool {
            const float cv = clear ? 1 : 0.125, z0 = 0.25, z1 = 0.5; MTLTextureDescriptor *d = target(size, size); d.pixelFormat = k ? MTLPixelFormatDepth32Float : MTLPixelFormatR32Float; d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4; id<MTLTexture> t = texture(d);
            d = target(size, size); d.pixelFormat = MTLPixelFormatR32Float; id<MTLTexture> o = texture(d); d = target(size, size); d.pixelFormat = MTLPixelFormatDepth32Float; id<MTLTexture> od = texture(d);
            id<MTLCommandBuffer> c0 = command(queue), b = command(queue), a = command(queue); [c0 enqueue]; [b enqueue]; [a enqueue];
            MTLRenderPassDescriptor *(^on)(MTLLoadAction) = ^(MTLLoadAction l) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; if (k) { p.depthAttachment.texture = t; p.depthAttachment.loadAction = l; p.depthAttachment.storeAction = MTLStoreActionStore; p.depthAttachment.clearDepth = cv; }
                else { p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = l; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].clearColor = MTLClearColorMake(cv, 0, 0, 1); } return p; };
            void (^paint)(id<MTLCommandBuffer>, MTLLoadAction, float, MTLScissorRect) = ^(id<MTLCommandBuffer> cb, MTLLoadAction l, float z, MTLScissorRect s) { id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:on(l)]; [e setRenderPipelineState:draw[k]]; if (k) [e setDepthStencilState:ds];
                [e setScissorRect:s]; [e setVertexBytes:&z length:4 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; };
            // before: a texture that has a sampled use already recorded. how 2: b's pass does not load but covers everything
            void (^C0)(void) = ^{ paint(c0, MTLLoadActionClear, z0, (MTLScissorRect){ 0, 0, size / 2, size }); if (before) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = o; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
                id<MTLRenderCommandEncoder> e = [c0 renderCommandEncoderWithDescriptor:p]; float z = 0; [e setRenderPipelineState:rd[k]]; [e setVertexBytes:&z length:4 atIndex:0]; [e setFragmentTexture:t atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; } };
            void (^B)(void) = ^{ if (how == 2) paint(b, MTLLoadActionDontCare, z1, (MTLScissorRect){ 0, 0, size, size }); else paint(b, MTLLoadActionLoad, z1, (MTLScissorRect){ 0, 0, size, size / 2 }); };
            void (^A)(void) = ^{ if (how == 1) { MTLRenderPassDescriptor *p = on(MTLLoadActionLoad); if (k) { p.depthAttachment.resolveTexture = od; p.depthAttachment.storeAction = MTLStoreActionMultisampleResolve; } else { p.colorAttachments[0].resolveTexture = o; p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; } [[a renderCommandEncoderWithDescriptor:p] endEncoding]; }
                else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = o; p.colorAttachments[0].loadAction = MTLLoadActionDontCare; p.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLRenderCommandEncoder> e = [a renderCommandEncoderWithDescriptor:p]; float z = 0;
                    [e setRenderPipelineState:rd[k]]; [e setVertexBytes:&z length:4 atIndex:0]; [e setFragmentTexture:t atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; } };
            C0(); if (order) { A(); B(); } else { B(); A(); } [c0 commit]; [b commit]; [a commit]; waitFor(a);
            id<MTLBuffer> out = shared(size * size * 4 + 256 * size); id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; NSUInteger row = MAX(256, size * 4);
            [e copyFromTexture:how == 1 && k ? od : o sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(size,size,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:0]; [e endEncoding]; finish(cb);
            for (int y = 0; y < size; y++) for (int x = 0; x < size; x++) { float g = ((float *)((char *)out.contents + y * row))[x], w = how == 2 || y < size / 2 ? z1 : x < size / 2 ? z0 : cv; if (g != w && !wrong++) { g1 = g; w1 = w; } }
        }
        static const char *hn[] = { "sampled", "loaded and resolved", "DontCare, covered, sampled" };
        ran++; bad += wrong != 0; printf("%s %s 4x %dpx, %s%s, %s, clear %g", wrong ? "FAIL" : "PASS", k ? "depth" : "colour", size, hn[how], before ? ", sampled before" : "", order ? "reader encoded first" : "control", clear ? 1.0 : 0.125); if (wrong) printf(": %d px, %g expected, %g found", wrong, w1, g1); printf("\n");
    }
    printf("DONE ms_mixed: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

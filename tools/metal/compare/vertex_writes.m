// vertex_writes: a vertex function without output writes the arguments of the next draws, all inside one render pass, as Safari's WebGPU does to check indices:
// draw 1 writes two argument buffers, barrier, an indirect draw reads one of them and may zero the other, barrier, an indexed indirect draw uses the result.
// On GPUs of the Mac family Safari ends the encoder and goes on in a new one instead of a barrier (the third way here).
#import <Metal/Metal.h>
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct Indexed { MTLDrawIndexedPrimitivesIndirectArguments args; uint lost; }; struct Plain { MTLDrawPrimitivesIndirectArguments args; uint lost; };\n"
"[[vertex]] void check(device const MTLDrawIndexedPrimitivesIndirectArguments& in [[buffer(0)]], device Indexed& a [[buffer(1)]], device Plain& b [[buffer(2)]], const constant uint* n [[buffer(3)]]) {\n"
"  bool lost = in.indexCount > 1000000 || in.instanceCount > 1000000; bool bad = lost || addsat(in.indexCount, in.indexStart) > n[0] || in.indexStart >= n[0] || addsat(in.instanceCount, in.baseInstance) > n[1];\n"
"  a.args.indexCount = select(in.indexCount, 0u, bad); a.args.instanceCount = in.instanceCount; a.args.indexStart = select(in.indexStart, 0u, bad); a.args.baseVertex = in.baseVertex; a.args.baseInstance = in.baseInstance;\n"
"  b.args.vertexCount = select(in.indexCount, 0u, bad); b.args.instanceCount = 1; b.args.vertexStart = in.indexStart; b.args.baseInstance = 0; if (lost) b.lost = 1; }\n"
"[[vertex]] void clampIndex(device const uint* ib [[buffer(0)]], device Indexed& a [[buffer(1)]], const constant uint* n [[buffer(2)]], uint i [[vertex_id]]) {\n"
"  uint v = n[1] + ib[min(i, n[2])]; if (addsat(v, uint(a.args.baseVertex)) >= n[0] + n[1]) { a.args.indexCount = 0u; a.args.instanceCount = 0u; a.args.indexStart = 0u; a.args.baseVertex = 0u; a.args.baseInstance = 0u; a.lost = 1; } }\n"
"struct V { float4 p [[position]]; float s [[point_size]]; }; vertex V v(uint i [[vertex_id]]) { return { float4(-1 + (2 * float(i) + 1) / 8, 0, 0.5, 1), 1 }; }\n"
"fragment float4 f() { return float4(1); }\n";
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int cases = 0, fails = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { puts(e.localizedDescription.UTF8String); return 1; }
    id<MTLRenderPipelineState> (^pipe)(NSString *, NSString *, BOOL) = ^id<MTLRenderPipelineState>(NSString *vs, NSString *fs, BOOL bare) { NSError *er = nil; MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
        p.vertexFunction = [l newFunctionWithName:vs]; if (fs) p.fragmentFunction = [l newFunctionWithName:fs]; else p.rasterizationEnabled = NO; if (!bare) p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; p.inputPrimitiveTopology = MTLPrimitiveTopologyClassPoint;
        id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:p error:&er]; if (!s) printf("no pipeline %s: %s\n", vs.UTF8String, er.localizedDescription.UTF8String); return s; };
    id<MTLRenderPipelineState> pcs[2] = { pipe(@"check", nil, NO), pipe(@"check", nil, YES) }, pis[2] = { pipe(@"clampIndex", nil, NO), pipe(@"clampIndex", nil, YES) }, pd = pipe(@"v", @"f", NO); if (!pcs[0] || !pcs[1] || !pis[0] || !pis[1] || !pd) return 1;
    // index lists of 4: all inside 8 vertices, or one outside; the pixels of the good list must be white, the other list draws nothing
    for (int how = 0; how < 4; how++) for (int before = 0; before < 2; before++) for (int outside = 0; outside < 2; outside++) for (int repeat = 0; repeat < 2; repeat++) for (int bare = 0; bare < 2; bare++) @autoreleasepool {
        id<MTLRenderPipelineState> pc = pcs[bare], pi = pis[bare]; // bare: the pipelines without rasterization do not name the format of the attachment
        const uint32_t ix[5] = { 7, 1, 3, 5, outside ? 9 : 6 }; const MTLDrawIndexedPrimitivesIndirectArguments arg = { 4, 1, 1, 0, 0 }; cases++;
        id<MTLBuffer> ib = [d newBufferWithBytes:ix length:sizeof ix options:MTLResourceStorageModeShared], in = [d newBufferWithBytes:&arg length:sizeof arg options:MTLResourceStorageModeShared];
        id<MTLBuffer> a = [d newBufferWithLength:64 options:MTLResourceStorageModeShared], b = [d newBufferWithLength:64 options:MTLResourceStorageModeShared], out = [d newBufferWithLength:256 options:MTLResourceStorageModeShared]; memset(a.contents, 0, 64); memset(b.contents, 0, 64);
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:1 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate; id<MTLTexture> x = [d newTextureWithDescriptor:t];
        MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = x; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> c = [q commandBuffer]; __block id<MTLRenderCommandEncoder> n = [c renderCommandEncoderWithDescriptor:r]; __block BOOL drawn = before;
        void (^barrier)(void) = ^{ if (how == 3) { [n endEncoding]; r.colorAttachments[0].loadAction = drawn ? MTLLoadActionLoad : MTLLoadActionClear; n = [c renderCommandEncoderWithDescriptor:r]; } if (how == 0) [n memoryBarrierWithScope:MTLBarrierScopeBuffers afterStages:MTLRenderStageVertex beforeStages:MTLRenderStageVertex];
            if (how == 1) { id<MTLResource> rs[2] = { a, b }; [n memoryBarrierWithResources:rs count:2 afterStages:MTLRenderStageVertex beforeStages:MTLRenderStageVertex]; } };
        if (before) { [n setRenderPipelineState:pd]; [n drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:1]; }
        for (int k = 0; k <= repeat; k++) {
            const uint32_t n1[2] = { 5, 0xffffffffu }, n2[3] = { 8, 0, 4 };
            [n setRenderPipelineState:pc]; [n setVertexBuffer:in offset:0 atIndex:0]; [n setVertexBuffer:a offset:0 atIndex:1]; [n setVertexBuffer:b offset:0 atIndex:2]; [n setVertexBytes:n1 length:8 atIndex:3]; [n drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:1]; barrier();
            [n setRenderPipelineState:pi]; [n setVertexBuffer:ib offset:0 atIndex:0]; [n setVertexBuffer:a offset:0 atIndex:1]; [n setVertexBytes:n2 length:12 atIndex:2]; [n drawPrimitives:MTLPrimitiveTypePoint indirectBuffer:b indirectBufferOffset:0]; barrier();
            [n setRenderPipelineState:pd]; [n drawIndexedPrimitives:MTLPrimitiveTypePoint indexType:MTLIndexTypeUInt32 indexBuffer:ib indexBufferOffset:0 indirectBuffer:a indirectBufferOffset:0]; drawn = YES;
        }
        [n endEncoding]; id<MTLBlitCommandEncoder> bl = [c blitCommandEncoder]; [bl copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(8, 1, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256]; [bl endEncoding];
        [c commit]; [c waitUntilCompleted]; char g[9] = "", w[9] = "........"; const uint8_t *px = out.contents; for (int k = 0; k < 8; k++) g[k] = px[4 * k] > 128 ? '#' : '.'; if (before) w[0] = '#'; if (!outside) for (int k = 1; k < 5; k++) w[ix[k]] = '#';
        const uint32_t *aw = a.contents, *bw = b.contents; BOOL ok = !strcmp(g, w) && !c.error; const char *H[] = { "scope barrier   ", "resource barrier", "no barrier      ", "new encoder     " }; if (!ok && how != 2) fails++;
        printf("%s %s, %s, index %s, %d time(s), %s: %s, expected %s; arguments %u %u %u, plain %u %u %u; error %ld\n", how == 2 ? "ask " : ok ? "ok  " : "FAIL", H[how], before ? "after a draw" : "first draws ", outside ? "outside" : "inside ", repeat + 1, bare ? "bare pipelines" : "same format   ", g, w, aw[0], aw[1], aw[2], bw[0], bw[1], bw[2], (long)c.error.code);
    }
    printf("DONE %d cases, %d FAIL\n", cases, fails); return fails != 0;
} }

// A render pass that is cut at an execute of GPU-written commands: what the pass holds must survive the cut. Every picture is
// compared with the same draws without an indirect command buffer.
#import <Metal/Metal.h>
#include <stdio.h>
static id<MTLDevice> d; static id<MTLCommandQueue> q; static id<MTLLibrary> lib; static int checks, bad; static id<MTLBuffer> pos, idx; static id<MTLTexture> img; static id<MTLSamplerState> smp;
static id<MTLComputePipelineState> enc; static id<MTLArgumentEncoder> ae; static id<MTLDepthStencilState> dsA, dsB;
static NSString *src = @"#include <metal_stdlib>\n#include <metal_command_buffer>\nusing namespace metal;\n"
"struct O { float4 p [[position]]; float2 t; float k [[flat]]; };\n"
// one triangle strip quad per base instance: x step, depth falls with the instance
"vertex O vs(uint v [[vertex_id]], uint b [[base_instance]], constant float4 *p [[buffer(0)]]) { float4 r = p[b]; float2 c(v & 1, v >> 1); O o; o.p = float4(r.xy + c * r.z, r.w, 1); o.t = c; o.k = 0.1 * (b + 1); return o; }\n"
"fragment float4 fs(O i [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant float4 &c [[buffer(1)]]) { return float4(i.k, t.sample(s, i.t).x, c.x, 0.5); }\n"
"struct A { command_buffer cb [[id(0)]]; depth_stencil_state ds [[id(1)]]; };\n"
"kernel void enc(device const A &a [[buffer(0)]], device const ushort *ix [[buffer(1)]], constant uint &m [[buffer(2)]], uint i [[thread_position_in_grid]]) { render_command c(a.cb, i);\n"
"  if (m) { c.set_cull_mode(i & 1 ? cull_mode::back : cull_mode::none); c.set_front_facing_winding(winding::counterclockwise); if (i >= 2) c.set_depth_stencil_state(a.ds); c.set_depth_bias(0, 0, 0); c.set_triangle_fill_mode(triangle_fill_mode::fill); }\n"
"  c.draw_indexed_primitives(primitive_type::triangle_strip, 4, ix + 4 * i, 1, 0, i + 1); }\n";
typedef id<MTLRenderCommandEncoder> E; typedef void (^Set)(MTLRenderPassDescriptor *);
static id<MTLRenderPipelineState> pso(NSUInteger samples, BOOL blend, BOOL depth) { MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; r.vertexFunction = [lib newFunctionWithName:@"vs"]; r.fragmentFunction = [lib newFunctionWithName:@"fs"];
    r.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; r.rasterSampleCount = samples; r.supportIndirectCommandBuffers = YES; if (depth) r.depthAttachmentPixelFormat = r.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
    if (blend) { r.colorAttachments[0].blendingEnabled = YES; r.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorBlendColor; r.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
    NSError *e = nil; id p = [d newRenderPipelineStateWithDescriptor:r error:&e]; if (!p) printf("pipeline %s\n", e.localizedDescription.UTF8String); return p; }
static id<MTLTexture> tex(MTLPixelFormat f, NSUInteger s, MTLStorageMode m) { MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:64 height:64 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; if (s > 1) { t.textureType = MTLTextureType2DMultisample; t.sampleCount = s; t.usage = MTLTextureUsageRenderTarget; } t.storageMode = m; return [d newTextureWithDescriptor:t]; }
static void run(const char *name, NSUInteger samples, BOOL blend, BOOL depth, BOOL states, BOOL first) { @autoreleasepool {
    id<MTLRenderPipelineState> ps = pso(samples, blend, depth); id<MTLBuffer> out[2]; id<MTLCommandBuffer> c = [q commandBuffer]; const uint32_t m = states; const float four[4] = { 0.7f }, five[4] = { 0.3f };
    for (int way = 0; way < 2; way++) @autoreleasepool {
        MTLIndirectCommandBufferDescriptor *x = [MTLIndirectCommandBufferDescriptor new]; x.commandTypes = MTLIndirectCommandTypeDrawIndexed; x.inheritPipelineState = x.inheritBuffers = YES;
        if (states) { x.inheritCullMode = x.inheritFrontFacingWinding = x.inheritDepthStencilState = x.inheritDepthBias = x.inheritTriangleFillMode = NO; }
        id<MTLIndirectCommandBuffer> b = [d newIndirectCommandBufferWithDescriptor:x maxCommandCount:4 options:MTLResourceStorageModePrivate];
        if (way) { id<MTLBuffer> a = [d newBufferWithLength:ae.encodedLength options:0]; [ae setArgumentBuffer:a offset:0]; [ae setIndirectCommandBuffer:b atIndex:0]; [ae setDepthStencilState:dsB atIndex:1];
            id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:enc]; [k setBuffer:a offset:0 atIndex:0]; [k setBuffer:idx offset:0 atIndex:1]; [k setBytes:&m length:4 atIndex:2]; [k useResource:b usage:MTLResourceUsageWrite]; [k useResource:idx usage:MTLResourceUsageRead];
            [k dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [k endEncoding]; }   // as Dawn: the render encoder never names the index buffer
        id<MTLTexture> t = tex(MTLPixelFormatRGBA8Unorm, 1, MTLStorageModePrivate); MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(0.2, 0.4, 0.6, 1);
        if (samples > 1) { p.colorAttachments[0].texture = tex(MTLPixelFormatRGBA8Unorm, samples, MTLStorageModePrivate); p.colorAttachments[0].resolveTexture = t; p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; }
        else { p.colorAttachments[0].texture = t; p.colorAttachments[0].storeAction = MTLStoreActionStore; }
        if (depth) { p.depthAttachment.texture = p.stencilAttachment.texture = tex(MTLPixelFormatDepth32Float_Stencil8, samples, MTLStorageModePrivate); p.depthAttachment.loadAction = p.stencilAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.clearDepth = 1; p.stencilAttachment.clearStencil = 3;
            p.depthAttachment.storeAction = p.stencilAttachment.storeAction = MTLStoreActionDontCare; }
        E e = [c renderCommandEncoderWithDescriptor:p]; [e setRenderPipelineState:ps]; [e setVertexBuffer:pos offset:0 atIndex:0]; [e setFragmentTexture:img atIndex:0]; [e setFragmentSamplerState:smp atIndex:0]; [e setFragmentBytes:four length:16 atIndex:1];
        if (blend) [e setBlendColorRed:0.8 green:0.5 blue:0.25 alpha:1]; if (depth) { [e setDepthStencilState:dsA]; [e setStencilReferenceValue:3]; } [e setViewport:(MTLViewport){ 2, 3, 60, 58, 0, 1 }]; [e setScissorRect:(MTLScissorRect){ 4, 0, 52, 64 }];
        void (^one)(int) = ^(int i) { [e drawIndexedPrimitives:MTLPrimitiveTypeTriangleStrip indexCount:4 indexType:MTLIndexTypeUInt16 indexBuffer:idx indexBufferOffset:0 instanceCount:1 baseVertex:0 baseInstance:i]; };
        if (!first) one(0);
        if (way) [e executeCommandsInBuffer:b withRange:NSMakeRange(0, 4)];
        else for (int i = 0; i < 4; i++) { if (states) { [e setCullMode:i & 1 ? MTLCullModeBack : MTLCullModeNone]; [e setFrontFacingWinding:MTLWindingCounterClockwise]; if (i >= 2) [e setDepthStencilState:dsB]; } one(i + 1); }
        if (!first) { if (states) { [e setCullMode:MTLCullModeNone]; if (depth) [e setDepthStencilState:dsA]; } one(5); [e setFragmentBytes:five length:16 atIndex:1]; one(6); }
        [e endEncoding]; out[way] = [d newBufferWithLength:16384 options:0]; id<MTLBlitCommandEncoder> l = [c blitCommandEncoder]; [l copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 64, 1) toBuffer:out[way] destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:16384]; [l endEncoding]; }
    [c commit]; [c waitUntilCompleted]; int diff = 0, drawn = 0; const uint32_t *u = out[0].contents, *v = out[1].contents; for (int i = 0; i < 4096; i++) { diff += u[i] != v[i]; drawn += u[i] != u[0]; }
    const BOOL ok = !diff && drawn > 200 && c.status == MTLCommandBufferStatusCompleted; checks++; bad += !ok; printf("%s %s: %d pixels differ, %d drawn %s\n", ok ? "PASS" : "FAIL", name, diff, drawn, c.error ? c.error.localizedDescription.UTF8String : ""); } }
int main(void) { @autoreleasepool { setvbuf(stdout, NULL, _IOLBF, 0); d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; lib = [d newLibraryWithSource:src options:nil error:&e]; if (!lib) { printf("MSL %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLFunction> f = [lib newFunctionWithName:@"enc"]; enc = [d newComputePipelineStateWithFunction:f error:&e]; if (!enc) { printf("%s\n", e.localizedDescription.UTF8String); return 1; } ae = [f newArgumentEncoderWithBufferIndex:0];
    pos = [d newBufferWithLength:256 options:0]; float *p = pos.contents; for (int i = 0; i < 7; i++) { p[4 * i] = -0.9f + 0.2f * i; p[4 * i + 1] = -0.8f + 0.13f * i; p[4 * i + 2] = 0.6f; p[4 * i + 3] = i & 1 ? 0.2f + 0.1f * i : 0.8f - 0.1f * i; }
    idx = [d newBufferWithLength:64 options:0]; for (int i = 0; i < 16; i++) ((uint16_t *)idx.contents)[i] = i & 3;
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:4 height:4 mipmapped:NO]; t.storageMode = MTLStorageModeShared; img = [d newTextureWithDescriptor:t]; uint8_t b[16]; for (int i = 0; i < 16; i++) b[i] = 16 * i; [img replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:b bytesPerRow:4];
    MTLSamplerDescriptor *s = [MTLSamplerDescriptor new]; s.supportArgumentBuffers = NO; smp = [d newSamplerStateWithDescriptor:s];
    MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new]; z.depthCompareFunction = MTLCompareFunctionLess; z.depthWriteEnabled = YES; MTLStencilDescriptor *st = [MTLStencilDescriptor new]; st.stencilCompareFunction = MTLCompareFunctionEqual; st.depthStencilPassOperation = MTLStencilOperationKeep; z.frontFaceStencil = z.backFaceStencil = st; dsA = [d newDepthStencilStateWithDescriptor:z];
    z.depthCompareFunction = MTLCompareFunctionGreater; z.depthWriteEnabled = NO; z.frontFaceStencil = z.backFaceStencil = nil; dsB = [d newDepthStencilStateWithDescriptor:z];
    run("texture, sampler, viewport, scissor", 1, NO, NO, NO, NO); run("blend colour", 1, YES, NO, NO, NO); run("depth and stencil reference", 1, NO, YES, NO, NO); run("raster and depth state set by the GPU", 1, NO, YES, YES, NO);
    run("4 samples, resolve", 4, YES, NO, NO, NO); run("4 samples, depth", 4, YES, YES, YES, NO); run("nothing but the execute", 1, NO, NO, NO, YES); run("nothing but the execute, 4 samples, depth", 4, NO, YES, NO, YES);
    printf("DONE %d checks, %d bad\n", checks, bad); } return bad != 0; }

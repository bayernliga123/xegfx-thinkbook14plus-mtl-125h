// depth16_clear: which 16 bit number does a render pass write for a clear depth between two of them, and which one does a triangle at the same depth get?
#import <Metal/Metal.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nvertex float4 v(uint i [[vertex_id]], constant float &z [[buffer(0)]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, z, 1); }\n" options:nil error:&e];
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"v"]; p.depthAttachmentPixelFormat = MTLPixelFormatDepth16Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!ps) { puts(e.localizedDescription.UTF8String); return 1; }
    MTLDepthStencilDescriptor *sd = [MTLDepthStencilDescriptor new]; sd.depthCompareFunction = MTLCompareFunctionAlways; sd.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:sd];
    const double step[] = { 0, 1, 13107, 26214, 32767, 39321, 52428, 65534 }, part[] = { 0, 0.25, 0.499, 0.5, 0.501, 0.75, 0.999 };
    for (int size = 0; size < 2; size++) for (int s = 0; s < 8; s++) { printf("%s number %5.0f plus 0 .25 .499 .5 .501 .75 .999: clear", size ? "512x512" : "  8x8  ", step[s]);
        for (int draw = 0; draw < 2; draw++) { if (draw) printf("  draw");
            for (int k = 0; k < 7; k++) @autoreleasepool {
                double z = (step[s] + part[k]) / 65535; float zf = (float)z; NSUInteger w = size ? 512 : 8;
                MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth16Unorm width:w height:w mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate;
                id<MTLTexture> x = [d newTextureWithDescriptor:t]; id<MTLBuffer> o = [d newBufferWithLength:256 options:MTLResourceStorageModeShared];
                MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.depthAttachment.texture = x; r.depthAttachment.loadAction = MTLLoadActionClear; r.depthAttachment.storeAction = MTLStoreActionStore; r.depthAttachment.clearDepth = draw ? 1 : z;
                id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> en = [c renderCommandEncoderWithDescriptor:r];
                if (draw) { [en setRenderPipelineState:ps]; [en setDepthStencilState:ds]; [en setVertexBytes:&zf length:4 atIndex:0]; [en drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } [en endEncoding];
                id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(w / 2, w / 2, 0) sourceSize:MTLSizeMake(1, 1, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256]; [b endEncoding];
                [c commit]; [c waitUntilCompleted]; printf(" %+d", (int)*(uint16_t *)o.contents - (int)step[s]); if (c.error) printf("(error %ld)", (long)c.error.code);
            } } puts(""); }
    puts("DONE"); return 0;
} }

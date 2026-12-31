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
    // Beyond the range: browsers add half a step to the clear depth, so 1 becomes a little more than 1. The pass only clears, or draws with "always" behind it.
    const double beyond[] = { 1.0000075, 1.0000153, 1.5, 2, -0.0000075, -0.25, -1 }; const struct { const char *n; MTLPixelFormat f; } F[] = { { "depth16", MTLPixelFormatDepth16Unorm }, { "depth32f", MTLPixelFormatDepth32Float }, { "depth32f+s8", MTLPixelFormatDepth32Float_Stencil8 } };
    for (int f = 0; f < 3; f++) for (int size = 0; size < 2; size++) { printf("%-11s %s clear to 1.0000075 1.0000153 1.5 2 -.0000075 -.25 -1:", F[f].n, size ? "512x512" : "  8x8  ");
        for (int k = 0; k < 7; k++) @autoreleasepool { NSUInteger w = size ? 512 : 8; MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:F[f].f width:w height:w mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate;
            id<MTLTexture> x = [d newTextureWithDescriptor:t]; id<MTLBuffer> o = [d newBufferWithLength:256 options:MTLResourceStorageModeShared]; memset(o.contents, 0xEE, 256);
            MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.depthAttachment.texture = x; r.depthAttachment.loadAction = MTLLoadActionClear; r.depthAttachment.storeAction = MTLStoreActionStore; r.depthAttachment.clearDepth = beyond[k];
            if (f == 2) { r.stencilAttachment.texture = x; r.stencilAttachment.loadAction = MTLLoadActionClear; }
            id<MTLCommandBuffer> c = [q commandBuffer]; [[c renderCommandEncoderWithDescriptor:r] endEncoding]; id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
            [b copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(w / 2, w / 2, 0) sourceSize:MTLSizeMake(1, 1, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256 options:f == 2 ? MTLBlitOptionDepthFromDepthStencil : MTLBlitOptionNone]; [b endEncoding];
            [c commit]; [c waitUntilCompleted]; if (f) printf(" %.7g", *(float *)o.contents); else printf(" %u", *(uint16_t *)o.contents); if (c.error) printf("(error %ld)", (long)c.error.code); }
        puts(""); }
    puts("DONE"); return 0;
} }

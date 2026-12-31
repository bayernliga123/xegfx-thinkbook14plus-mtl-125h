// view_of_view: a texture view with a swizzle made from a view (or a texture) that already has one. Does the second one work on the channels of the first one's
// result, or on the stored channels? Prints the four values read in a kernel for colour and depth formats; nothing is judged ("ask").
#import <Metal/Metal.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; kernel void k(texture2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) { o[0] = t.read(uint2(0)); }" options:nil error:&e];
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e]; if (!p) { puts(e.localizedDescription.UTF8String); return 1; }
    const struct { const char *n; MTLPixelFormat f; int depth; } F[] = { { "rgba8", MTLPixelFormatRGBA8Unorm, 0 }, { "r32f", MTLPixelFormatR32Float, 0 }, { "depth32f", MTLPixelFormatDepth32Float, 1 }, { "depth32f+s8", MTLPixelFormatDepth32Float_Stencil8, 1 }, { "depth16", MTLPixelFormatDepth16Unorm, 1 } };
    const MTLTextureSwizzleChannels S[] = { MTLTextureSwizzleChannelsMake(2, 3, 4, 5), MTLTextureSwizzleChannelsMake(0, 2, 1, 2), MTLTextureSwizzleChannelsMake(3, 4, 2, 1), MTLTextureSwizzleChannelsMake(5, 4, 3, 2), MTLTextureSwizzleChannelsMake(1, 1, 0, 3) }; const char *N[] = { "RGBA", "0R1R", "GBR1", "ABGR", "110G" };
    for (int f = 0; f < 5; f++) for (int own = 0; own < 2; own++) for (int a = 0; a < 5; a++) for (int b = 0; b < 5; b++) @autoreleasepool {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:F[f].f width:4 height:4 mipmapped:NO]; t.storageMode = MTLStorageModePrivate; t.usage = MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView; if (own) t.swizzle = S[a];
        id<MTLTexture> x = [d newTextureWithDescriptor:t], one = own ? x : [x newTextureViewWithPixelFormat:F[f].f textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1) swizzle:S[a]], two = [one newTextureViewWithPixelFormat:F[f].f textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1) swizzle:S[b]];
        id<MTLBuffer> in = [d newBufferWithLength:1024 options:0], o = [d newBufferWithLength:16 options:0]; for (int k = 0; k < 256; k++) { if (f == 0) ((uint32_t *)in.contents)[k] = 0xFF99CC33; else if (f == 4) ((uint16_t *)in.contents)[k] = 16384; else ((float *)in.contents)[k] = 0.25f; }
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLBlitCommandEncoder> w = [c blitCommandEncoder]; [w copyFromBuffer:in sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:1024 sourceSize:MTLSizeMake(4, 4, 1) toTexture:x destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0) options:f == 3 ? MTLBlitOptionDepthFromDepthStencil : MTLBlitOptionNone]; [w endEncoding];
        id<MTLComputeCommandEncoder> m = [c computeCommandEncoder]; [m setComputePipelineState:p]; [m setTexture:two ?: x atIndex:0]; [m setBuffer:o offset:0 atIndex:0]; [m dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [m endEncoding]; [c commit]; [c waitUntilCompleted];
        const float *v = o.contents; printf("ask  %-11s %s %s then %s: %.2f %.2f %.2f %.2f%s\n", F[f].n, own ? "texture" : "view   ", N[a], N[b], v[0], v[1], v[2], v[3], !two ? " (no view)" : c.error ? " (error)" : ""); }
    puts("DONE"); return 0;
} }

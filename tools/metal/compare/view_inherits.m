// view_inherits: a texture (or a view) with a swizzle, and a view of it made WITHOUT naming a swizzle: does it keep the swizzle of its source or read the
// stored channels? Three ways: newTextureViewWithPixelFormat:, the one with levels and slices, and a view descriptor (macOS 26) with its default swizzle.
// Prints the four values read in a kernel and the swizzle property of the view; nothing is judged ("ask").
#import <Metal/Metal.h>
#import <objc/message.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    if (![d supportsFamily:MTLGPUFamilyMac2]) { puts("no swizzle on this device\nDONE"); return 0; }
    id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; kernel void k(texture2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) { o[0] = t.read(uint2(0)); }" options:nil error:&e];
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e]; if (!p) { puts(e.localizedDescription.UTF8String); return 1; }
    const MTLTextureSwizzleChannels S[] = { MTLTextureSwizzleChannelsMake(0, 2, 1, 2), MTLTextureSwizzleChannelsMake(3, 4, 2, 1), MTLTextureSwizzleChannelsMake(5, 4, 3, 2) }; const char *N[] = { "0R1R", "GBR1", "ABGR" };
    const char *W[] = { "format only", "levels and slices", "descriptor" };
    for (int own = 0; own < 2; own++) for (int a = 0; a < 3; a++) for (int w = 0; w < 3; w++) @autoreleasepool {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO];
        t.storageMode = MTLStorageModePrivate; t.usage = MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView; if (own) t.swizzle = S[a];
        id<MTLTexture> x = [d newTextureWithDescriptor:t], one = own ? x : [x newTextureViewWithPixelFormat:t.pixelFormat textureType:t.textureType levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1) swizzle:S[a]], two = nil;
        if (w == 0) two = [one newTextureViewWithPixelFormat:t.pixelFormat];
        if (w == 1) two = [one newTextureViewWithPixelFormat:t.pixelFormat textureType:t.textureType levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1)];
        if (w == 2) { Class V = NSClassFromString(@"MTLTextureViewDescriptor"); SEL m = sel_registerName("newTextureViewWithDescriptor:"); if (!V || ![one respondsToSelector:m]) { printf("ask  %s %s, %s: no such call\n", own ? "texture" : "view   ", N[a], W[w]); continue; }
            id v = [V new]; const NSRange first = NSMakeRange(0, 1);   // by message: the SDK of macOS 15 does not know the class
            ((void (*)(id, SEL, NSUInteger))objc_msgSend)(v, sel_registerName("setPixelFormat:"), t.pixelFormat); ((void (*)(id, SEL, NSUInteger))objc_msgSend)(v, sel_registerName("setTextureType:"), t.textureType);
            ((void (*)(id, SEL, NSRange))objc_msgSend)(v, sel_registerName("setLevelRange:"), first); ((void (*)(id, SEL, NSRange))objc_msgSend)(v, sel_registerName("setSliceRange:"), first);
            two = ((id (*)(id, SEL, id))objc_msgSend)(one, m, v); }
        id<MTLBuffer> in = [d newBufferWithLength:1024 options:0], o = [d newBufferWithLength:16 options:0]; for (int k = 0; k < 256; k++) ((uint32_t *)in.contents)[k] = 0xFF99CC33;
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromBuffer:in sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:1024 sourceSize:MTLSizeMake(4, 4, 1) toTexture:x destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
        id<MTLComputeCommandEncoder> m = [c computeCommandEncoder]; [m setComputePipelineState:p]; [m setTexture:two ?: x atIndex:0]; [m setBuffer:o offset:0 atIndex:0]; [m dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [m endEncoding]; [c commit]; [c waitUntilCompleted];
        const float *v = o.contents; MTLTextureSwizzleChannels r = two.swizzle; printf("ask  %s %s, %s: %.2f %.2f %.2f %.2f, property %u %u %u %u%s\n", own ? "texture" : "view   ", N[a], W[w], v[0], v[1], v[2], v[3], r.red, r.green, r.blue, r.alpha, !two ? " (no view)" : c.error ? " (error)" : ""); }
    puts("DONE"); return 0;
} }

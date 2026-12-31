// swizzle_places: a texture with a channel order of its own (descriptor or view). Where does the order count: a read in a shader,
// a write, a render pass, a blend, a clear, a resolve, a copy, several samples? Prints the raw bytes and what a shader reads.
// Last: a volume copied from a buffer with bytesPerImage 0.
#import <Metal/Metal.h>
static NSString *const src = @R"MSL(
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; };
vertex V vs(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) }; }
fragment float4 fs(V v [[stage_in]]) { return float4(0.2, 0.4, 0.6, 0.5); }
kernel void wr(texture2d<float, access::write> t [[texture(0)]], uint2 g [[thread_position_in_grid]]) { t.write(float4(0.2, 0.4, 0.6, 1), g); }
kernel void rd(texture2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) { o[0] = t.read(uint2(1, 1)); constexpr sampler s; o[1] = t.sample(s, float2(0.4)); }
kernel void rdms(texture2d_ms<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) { o[0] = t.read(uint2(1, 1), 2); o[1] = o[0]; }
kernel void rdbuf(texture_buffer<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) { o[0] = t.read(1u); o[1] = o[0]; }
)MSL";
static id<MTLDevice> d; static id<MTLCommandQueue> q; static id<MTLLibrary> l; static id<MTLBuffer> raw, seen;
static const MTLTextureSwizzleChannels W = { MTLTextureSwizzleBlue, MTLTextureSwizzleAlpha, MTLTextureSwizzleOne, MTLTextureSwizzleRed };
static id<MTLTexture> make(int samples, BOOL own) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO];
    t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsagePixelFormatView; t.storageMode = MTLStorageModePrivate;
    if (samples > 1) { t.textureType = MTLTextureType2DMultisample; t.sampleCount = samples; t.usage &= ~MTLTextureUsageShaderWrite; }
    if (own) t.swizzle = W;
    return [d newTextureWithDescriptor:t];
}
static id<MTLTexture> view(id<MTLTexture> t) { return [t newTextureViewWithPixelFormat:t.pixelFormat textureType:t.textureType levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1) swizzle:W]; }
static void draw(id<MTLCommandBuffer> c, id<MTLTexture> t, id<MTLTexture> to, BOOL shader, BOOL blend, MTLLoadAction load) {
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = t; r.colorAttachments[0].loadAction = load;
    r.colorAttachments[0].clearColor = MTLClearColorMake(0.8, 0.6, 0.4, 0.2); r.colorAttachments[0].storeAction = to ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionStore; r.colorAttachments[0].resolveTexture = to;
    id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:r];
    if (shader) {
        MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vs"]; p.fragmentFunction = [l newFunctionWithName:@"fs"];
        MTLRenderPipelineColorAttachmentDescriptor *a = p.colorAttachments[0]; a.pixelFormat = t.pixelFormat; p.rasterSampleCount = t.sampleCount;
        if (blend) { a.blendingEnabled = YES; a.sourceRGBBlendFactor = a.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha; a.destinationRGBBlendFactor = a.destinationAlphaBlendFactor = MTLBlendFactorDestinationAlpha; }
        [e setRenderPipelineState:[d newRenderPipelineStateWithDescriptor:p error:nil]]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    [e endEncoding];
}
static void kern(id<MTLCommandBuffer> c, NSString *n, id<MTLTexture> t) {
    id<MTLComputeCommandEncoder> e = [c computeCommandEncoder]; [e setComputePipelineState:[d newComputePipelineStateWithFunction:[l newFunctionWithName:n] error:nil]];
    [e setTexture:t atIndex:0]; [e setBuffer:seen offset:0 atIndex:0]; [e dispatchThreads:[n isEqual:@"wr"] ? MTLSizeMake(4, 4, 1) : MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [e endEncoding];
}
static void fetch(id<MTLCommandBuffer> c, id<MTLTexture> t) {
    id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
    [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(4, 4, 1) toBuffer:raw destinationOffset:0 destinationBytesPerRow:16 destinationBytesPerImage:64]; [b endEncoding];
}
static void say(NSString *n, id<MTLCommandBuffer> c, BOOL bytes) {
    [c commit]; [c waitUntilCompleted]; const uint8_t *p = raw.contents; const float *f = seen.contents; printf("%-34s", n.UTF8String);
    if (bytes) printf(" raw %3d %3d %3d %3d", p[20], p[21], p[22], p[23]);
    printf(" read %.2f %.2f %.2f %.2f sample %.2f %.2f %.2f %.2f error %ld\n", f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], (long)c.error.code); memset(raw.contents, 0, raw.length); memset(seen.contents, 0, seen.length);
}
int main(void) { alarm(60); @autoreleasepool {
    d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { printf("FAIL library %s\n", e.description.UTF8String); return 1; }
    raw = [d newBufferWithLength:4096 options:0]; seen = [d newBufferWithLength:256 options:0];
    for (int own = 0; own < 2; own++) {
        NSString *w = own ? @"descriptor" : @"view"; id<MTLTexture> b, t; id<MTLCommandBuffer> c;
#define NEW(n) b = make(n, own); t = own ? b : view(b); c = [q commandBuffer]
        NEW(1); draw(c, t, nil, NO, NO, MTLLoadActionClear); fetch(c, b); kern(c, @"rd", t); say([w stringByAppendingString:@" clear"], c, YES);
        NEW(1); draw(c, t, nil, YES, NO, MTLLoadActionClear); fetch(c, b); kern(c, @"rd", t); say([w stringByAppendingString:@" draw"], c, YES);
        NEW(1); draw(c, t, nil, NO, NO, MTLLoadActionClear); draw(c, t, nil, YES, YES, MTLLoadActionLoad); fetch(c, b); kern(c, @"rd", t); say([w stringByAppendingString:@" blend over a clear"], c, YES);
        NEW(1); kern(c, @"wr", t); fetch(c, b); kern(c, @"rd", t); say([w stringByAppendingString:@" write"], c, YES);
        NEW(1); draw(c, t, nil, YES, NO, MTLLoadActionClear); fetch(c, t); kern(c, @"rd", b); say([w stringByAppendingString:@" copy from it, read the base"], c, YES);
        NEW(1); { id<MTLTexture> s = make(1, NO); draw(c, s, nil, YES, NO, MTLLoadActionClear); id<MTLBlitCommandEncoder> x = [c blitCommandEncoder];
            [x copyFromTexture:s sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(4, 4, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [x endEncoding]; }
        fetch(c, b); kern(c, @"rd", t); say([w stringByAppendingString:@" copy into it"], c, YES);
        NEW(4); draw(c, t, nil, YES, NO, MTLLoadActionClear); kern(c, @"rdms", t); say([w stringByAppendingString:@" four samples, read"], c, NO);
        NEW(4); { id<MTLTexture> to = make(1, own), tv = own ? to : view(to); draw(c, t, tv, YES, NO, MTLLoadActionClear); fetch(c, to); kern(c, @"rd", tv); say([w stringByAppendingString:@" four samples, resolve"], c, YES); }
    }
    MTLTextureDescriptor *t = [MTLTextureDescriptor new]; t.textureType = MTLTextureType3D; t.pixelFormat = MTLPixelFormatR32Uint; t.width = t.height = t.depth = 4; t.storageMode = MTLStorageModePrivate; t.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> v = [d newTextureWithDescriptor:t]; id<MTLBuffer> a = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:256 options:0]; for (int i = 0; i < 64; i++) ((uint32_t *)a.contents)[i] = 100 + i;
    for (int bpi = 0; bpi <= 64; bpi += 64) {
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLBlitCommandEncoder> x = [c blitCommandEncoder];
        [x copyFromBuffer:a sourceOffset:0 sourceBytesPerRow:16 sourceBytesPerImage:bpi sourceSize:MTLSizeMake(4, 4, 4) toTexture:v destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [x copyFromTexture:v sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(4, 4, 4) toBuffer:o destinationOffset:0 destinationBytesPerRow:16 destinationBytesPerImage:64]; [x endEncoding];
        [c commit]; [c waitUntilCompleted]; const uint32_t *p = o.contents; printf("volume, bytesPerImage %2d: first texel of each slice %u %u %u %u error %ld\n", bpi, p[0], p[16], p[32], p[48], (long)c.error.code); memset(o.contents, 0, 256);
    }
    printf("DONE\n"); return 0; } }

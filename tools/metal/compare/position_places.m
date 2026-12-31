// position_places: in a pass with 4 samples, where do x, y, z and w of [[position]] belong: to the centre of the pixel or to the
// sample? Asked for a function that runs once per pixel or once per sample, and for positions that name their place themselves.
// Every line is a question (no expected value): offsets from the centre of the first pixel, in pixels, for samples 0 to 3.
#import <Metal/Metal.h>
static NSString *const src = @R"MSL(
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; float a; };
vertex V vs(uint i [[vertex_id]]) {   // z = x / 8, 1 / w = 1 + x / 4 at the pixel x
    float2 c = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1); float w = i == 1 ? 0.2 : 1; return { float4(c * w, (c.x * 0.5 + 0.5) * w * 0.25, w), 1 };
}
struct D { float4 p [[position]]; };
struct DS { float4 p [[position]]; float a [[sample_perspective]]; };
static float4 off(float4 p) { return float4(fract(p.x) - 0.5, fract(p.y) - 0.5, p.z * 32 - floor(p.x) - 0.5, (p.w - 1) * 4 - floor(p.x) - 0.5); }
#define TWO(N, T) fragment float4 N##_pixel(T v [[stage_in]]) { return off(v.p); } \
    fragment float4 N##_id(T v [[stage_in]], uint s [[sample_id]]) { return off(v.p) + float4(0, 0, 0, s * 0); }
#ifdef DEFAULT
TWO(plain, D)
fragment float4 plain_varying(DS v [[stage_in]]) { return off(v.p) * v.a; }
#endif
#ifdef CENTRE
struct Ce { float4 p [[position, center_no_perspective]]; };
TWO(centre, Ce)
#endif
#ifdef CENTROID
struct Cd { float4 p [[position, centroid_no_perspective]]; };
TWO(centroid, Cd)
#endif
#ifdef SAMPLE
struct Sa { float4 p [[position, sample_no_perspective]]; };
TWO(sample, Sa)
#endif
kernel void rd(texture2d_ms<float> t [[texture(0)]], device float4 *o [[buffer(0)]], uint3 g [[thread_position_in_grid]]) {
    o[(g.y * 8 + g.x) * 4 + g.z] = t.read(g.xy, g.z);
}
)MSL";
int main(void) { alarm(60); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int n = 0;
    NSDictionary *sets = @{ @"DEFAULT": @[ @"plain_pixel", @"plain_id", @"plain_varying" ], @"CENTRE": @[ @"centre_pixel", @"centre_id" ],
        @"CENTROID": @[ @"centroid_pixel", @"centroid_id" ], @"SAMPLE": @[ @"sample_pixel", @"sample_id" ] };
    for (NSString *set in @[ @"DEFAULT", @"CENTRE", @"CENTROID", @"SAMPLE" ]) {
        MTLCompileOptions *co = [MTLCompileOptions new]; co.preprocessorMacros = @{ set: @1 }; e = nil;
        id<MTLLibrary> l = [d newLibraryWithSource:src options:co error:&e]; if (!l) { printf("ask  %s: the compiler refuses it: %.120s\n", set.UTF8String, [e.localizedDescription componentsSeparatedByString:@"\n"][0].UTF8String); continue; }
        for (NSString *f in sets[set]) @autoreleasepool {
            MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:8 height:8 mipmapped:NO];
            t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate; t.textureType = MTLTextureType2DMultisample; t.sampleCount = 4;
            id<MTLTexture> x = [d newTextureWithDescriptor:t]; id<MTLBuffer> o = [d newBufferWithLength:8 * 8 * 16 * 4 options:MTLResourceStorageModeShared];
            MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vs"]; p.fragmentFunction = [l newFunctionWithName:f];
            p.colorAttachments[0].pixelFormat = t.pixelFormat; p.rasterSampleCount = 4; e = nil;
            id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:p error:&e]; n++;
            if (!s) { printf("ask  %s: no pipeline: %.200s\n", f.UTF8String, e.localizedDescription.UTF8String); continue; }
            id<MTLCommandBuffer> c = [q commandBuffer]; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
            r.colorAttachments[0].texture = x; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> w = [c renderCommandEncoderWithDescriptor:r]; [w setRenderPipelineState:s]; [w drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [w endEncoding];
            id<MTLComputePipelineState> k = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"rd"] error:&e]; id<MTLComputeCommandEncoder> m = [c computeCommandEncoder];
            [m setComputePipelineState:k]; [m setTexture:x atIndex:0]; [m setBuffer:o offset:0 atIndex:0]; [m dispatchThreads:MTLSizeMake(8, 8, 4) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [m endEncoding];
            [c commit]; [c waitUntilCompleted]; const float *v = o.contents; int same = 0;
            for (int i = 0; i < 64; i++) { BOOL ok = YES; for (int j = 0; j < 16; j++) ok &= fabsf(v[i * 16 + j] - v[j]) < 0.004f; same += ok; }
            printf("ask  %s:", f.UTF8String); for (int j = 0; j < 4; j++) { printf(" ("); for (int a = 0; a < 4; a++) printf("%s%.3f", a ? " " : "", v[j * 4 + a] + 0.0f); printf(")"); }
            printf(" same in %d of 64 pixels; error %ld\n", same, (long)c.error.code);
        } }
    printf("DONE %d questions\n", n); return 0; } }

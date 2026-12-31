// fragment_places: where a fragment function stands. (1) dfdx, dfdy and fwidth of a value that is not linear: does every pixel
// get the difference inside its own row and column (fine) or do all four pixels of a quad get one value (coarse)?
// (2) [[position]] in a function that runs once per sample: the centre of the pixel or the place of the sample?
#import <Metal/Metal.h>
static NSString *const src = @R"MSL(
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; };
vertex V vs(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0.25, 1) }; }
template <typename T> static float4 places(float2 p) {
    float2 q = floor(p); T f = T(q.x * q.x + 5 * q.x * q.y + 2 * q.y * q.y);
    return float4(dfdx(f), dfdy(f), fwidth(f), f);
}
fragment float4 fs_float(V v [[stage_in]]) { return places<float>(v.p.xy); }
fragment float4 fs_half(V v [[stage_in]]) { return places<half>(v.p.xy); }
fragment float4 ps_id(V v [[stage_in]], uint s [[sample_id]]) { return float4(fract(v.p.xy), v.p.z, s); }
struct S { float4 p [[position]]; float a [[sample_perspective]]; };
vertex S vss(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0.25, 1), float(i) }; }
fragment float4 ps_varying(S v [[stage_in]]) { return float4(fract(v.p.xy), v.p.z, v.a); }
fragment float4 ps_pixel(V v [[stage_in]]) { return float4(fract(v.p.xy), v.p.z, 9); }
kernel void rd(texture2d_ms<float> t [[texture(0)]], device float4 *o [[buffer(0)]], uint3 g [[thread_position_in_grid]]) {
    o[(g.y * 8 + g.x) * 4 + g.z] = t.read(g.xy, g.z);
}
)MSL";
static int bad, cases;
static void say(BOOL ok, NSString *s) { cases++; bad += !ok; printf("%s %s\n", ok ? "ok  " : "FAIL", s.UTF8String); }
static float f(int x, int y) { return x * x + 5 * x * y + 2 * y * y; }
int main(void) { alarm(60); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { printf("FAIL library %s\n", e.description.UTF8String); return 1; }
    for (NSString *n in @[ @"fs_float", @"fs_half", @"ps_pixel", @"ps_id", @"ps_varying" ]) {
        BOOL ms = [n hasPrefix:@"ps"]; int samples = ms ? 4 : 1;
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:8 height:8 mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate;
        if (ms) { t.textureType = MTLTextureType2DMultisample; t.sampleCount = 4; }
        id<MTLTexture> x = [d newTextureWithDescriptor:t]; id<MTLBuffer> o = [d newBufferWithLength:8 * 8 * 16 * 4 options:MTLResourceStorageModeShared];
        MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
        p.vertexFunction = [l newFunctionWithName:[n isEqual:@"ps_varying"] ? @"vss" : @"vs"]; p.fragmentFunction = [l newFunctionWithName:n];
        p.colorAttachments[0].pixelFormat = t.pixelFormat; p.rasterSampleCount = samples;
        id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:p error:&e];
        if (!s) { say(NO, [NSString stringWithFormat:@"%@ pipeline %@", n, e]); continue; }
        id<MTLCommandBuffer> c = [q commandBuffer]; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
        r.colorAttachments[0].texture = x; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> w = [c renderCommandEncoderWithDescriptor:r]; [w setRenderPipelineState:s];
        [w drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [w endEncoding];
        if (ms) {
            id<MTLComputePipelineState> k = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"rd"] error:&e]; id<MTLComputeCommandEncoder> m = [c computeCommandEncoder];
            [m setComputePipelineState:k]; [m setTexture:x atIndex:0]; [m setBuffer:o offset:0 atIndex:0];
            [m dispatchThreads:MTLSizeMake(8, 8, 4) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [m endEncoding];
        } else {
            id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
            [b copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(8, 8, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:128 destinationBytesPerImage:1024]; [b endEncoding];
        }
        [c commit]; [c waitUntilCompleted]; const float *v = o.contents;
        if (!ms) {
            int fine[3] = { 0 }, coarse[3] = { 0 }, off = 0;
            for (int y = 0; y < 8; y++) for (int i = 0; i < 8; i++) {
                const float *a = v + (y * 8 + i) * 4; int X = i & ~1, Y = y & ~1;
                float fx = f(X + 1, y) - f(X, y), fy = f(i, Y + 1) - f(i, Y), want[3] = { fx, fy, fabsf(fx) + fabsf(fy) };
                for (int k = 0; k < 3; k++) fine[k] += fabsf(a[k] - want[k]) < 0.01f;
                float q0 = a[0] - (f(X + 1, Y) - f(X, Y)), q1 = a[1] - (f(X, Y + 1) - f(X, Y)); coarse[0] += fabsf(q0) < 0.01f; coarse[1] += fabsf(q1) < 0.01f;
                off += fabsf(a[3] - f(i, y)) > 0.01f;
            }
            say(fine[0] == 64 && fine[1] == 64 && fine[2] == 64 && !off, [NSString stringWithFormat:@"%@: of 64 pixels fine dfdx %d dfdy %d fwidth %d; as the first pixel of the quad %d %d; wrong value %d; error %ld", n, fine[0], fine[1], fine[2], coarse[0], coarse[1], off, (long)c.error.code]);
        } else {
            int centre = 0, z = 0; for (int i = 0; i < 256; i++) { centre += fabsf(v[i * 4] - 0.5f) < 0.001f && fabsf(v[i * 4 + 1] - 0.5f) < 0.001f; z += fabsf(v[i * 4 + 2] - 0.25f) < 0.001f; }
            say(centre == 256 && z == 256, [NSString stringWithFormat:@"%@: of 256 samples %d at the centre, depth right %d; first pixel (%.3f %.3f) (%.3f %.3f) (%.3f %.3f) (%.3f %.3f); error %ld", n, centre, z, v[0], v[1], v[4], v[5], v[8], v[9], v[12], v[13], (long)c.error.code]);
        }
    }
    printf("DONE %d cases, %d FAIL\n", cases, bad); return bad != 0; } }

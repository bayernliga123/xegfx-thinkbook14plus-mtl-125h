// tex6: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>

static int clampi(int v, int w) { return v < 0 ? 0 : v >= w ? w - 1 : v; }
// texel value of (x, y, layer, level) on a size 8 >> level texture
static uint e(int x, int y, int l, int L) { int w = 8 >> L; return clampi(x, w) + 10 * clampi(y, w) + 100 * l + 1000 * L; }
static uint dp(int x, int y, int l, int L) { return e(x, y, l, L); }
static uint W4(uint a, uint b, uint c, uint dd) { return a + 3 * b + 5 * c + 7 * dd; }
static void x01(uint c, uint *w) { w[0]=c+1; w[1]=c+2+100*c; w[2]=c+3; w[3]=c+2+100*(3-c); }
static void x02(uint c, uint *w) { w[0]=c+2+100*c; w[1]=e(2+c,3,0,0); w[2]=e(2,3+c,c,0); w[3]=e(1+c,5-c,0,0); }
static void x03(uint c, uint *w) { w[0]=e(1,6,0,0); w[1]=w[2]=w[3]=e(2+c,5-c,0,0); }
static void x04(uint c, uint *w) { w[0]=e(0,3,0,1); w[1]=e(c,3-c,0,1); w[2]=e((int)c-1,2-(int)c,c,1); w[3]=e(2,1,c,1); }
static void x05(uint c, uint *w) { w[0]=e(3,6,1,0); w[1]=e(2+c,5-c,1+c,0); w[2]=e(c,2,3,0); w[3]=e(c,1,2,1); }
static void x06(uint c, uint *w) { int L=c%3; w[0]=e(1,0,0,L); w[1]=e(0,1,0,L); w[2]=e(0,1,c,L); w[3]=e(1,1,1,L); }
static void x07(uint c, uint *w) { int L=c%3; w[0]=e(1,1,0,L); w[1]=e(0,1,0,L); w[2]=e(1,1,0,L); w[3]=e(1,1,0,L); }
static void x08(uint c, uint *w) { w[0]=e(1,2,c,0); w[1]=e(0,0,c+2,1); w[2]=e(3,5,c+6*(c&1),0); w[3]=e(5,3,c+6*(c&1),0); }
static void x09(uint c, uint *w) { w[0]=dp(1,6,0,0); w[1]=dp(2+c,5-c,0,0); w[2]=dp(c,3-(int)c,0,1); w[3]=dp(2+c,5-c,c,0); }
static void x10(uint c, uint *w) { w[0]=w[1]=w[2]=w[3]=1; }
static void x11(uint c, uint *w) { w[0]=w[1]=w[2]=1; w[3]=dp(3,5,c,0); }
static void x12(uint c, uint *w) { w[0]=W4(3,4,4,3); w[1]=W4(5,5,4,4); w[2]=W4(3+c-2,4+c-2,4+c-2,3+c-2); w[3]=W4(c,c,c,c); }
static void x13(uint c, uint *w) { int x=3+(int)c-2, y=3+1-(int)c; uint v00=dp(x,y,0,0), v10=dp(x+1,y,0,0), v01=dp(x,y+1,0,0), v11=dp(x+1,y+1,0,0);
  w[0]=W4(v01,v11,v10,v00); w[1]=W4(v01+100*c,v11+100*c,v10+100*c,v00+100*c); int k=(3+(int)c-2)+10*(4+1-(int)c);
  w[2]=W4(k<(int)v01,k<(int)v11,k<(int)v10,k<(int)v00); w[3]=w[2]; }
static void x14(uint c, uint *w) { int s=8>>(c%3); w[0]=s+100*s+30000+100000*8+1000000*4; w[1]=s+400+1000*s+10000*s+200000+1000000*s; w[2]=s+400+1000*s; w[3]=70000+100000*(8+40+3000); }
static void x15(uint c, uint *w) { w[0]=69990+c; w[1]=e(c,1,c,1); w[2]=e(c,2,3-c,1); w[3]=c; }
static void x16(uint c, uint *w) { w[0]=c+20+100*c; w[1]=3+10*c+100*(3-c); w[2]=c+10+100*c+1000*(c%3); w[3]=5+10*c+100*(3-c)+2000; }
static void x17(uint c, uint *w) { uint x=c+1; w[0]=x+1000*(x+7); w[1]=x+100*c+1000*(x+100*c+9); w[2]=x+20+5000; w[3]=x+30+100*c+999000; }
static void x18(uint c, uint *w) { uint x=c+1; w[0]=50+c+1000*(x+100*((c+1)&3)); w[1]=(x+1+100*c)==(x+100*c)?77:x+1+100*c; w[2]=60+c; w[3]=x+10+10000*(x+10); }
static void x19(uint c, uint *w) { w[0]=e(c,2,0,0)+10000; w[1]=W4(3+c-2,4+c-2,4+c-2,3+c-2)+10000; w[2]=c+30+10000; w[3]=1+10000; }
static void x20(uint c, uint *w) { int x=2+c; w[0]=(uint)-(x+30); w[1]=(uint)-(int)(c+40); w[2]=W4(1000-(x-1+30),1000-(x+30),1000-(x+20),1000-(x-1+20)); w[3]=x+30; }
static void x21(uint c, uint *w) { int L=c%3; w[0]=dp(1,1,0,L); w[1]=dp(1,1,c,L); w[2]=1; w[3]=1; }
static void x22(uint c, uint *w) { w[0]=W4(3,4,4,3); w[1]=W4(4,4,3,3); w[2]=W4(dp(3,4,0,0),dp(4,4,0,0),dp(4,3,0,0),dp(3,3,0,0)); w[3]=4+10*(8>>(c%3)); }
static void (*X[])(uint, uint*) = {x01,x02,x03,x04,x05,x06,x07,x08,x09,x10,x11,x12,x13,x14,x15,x16,x17,x18,x19,x20,x21,x22};
static id<MTLDevice> d; static id<MTLCommandQueue> q;
static void run(void (^f)(id<MTLCommandBuffer>)) { id<MTLCommandBuffer> cb = [q commandBuffer]; f(cb); [cb commit]; [cb waitUntilCompleted]; }
static id<MTLTexture> make(MTLTextureType type, MTLPixelFormat fmt, int w, int h, int depth, int layers, int levels, int samples, MTLTextureUsage use) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor new]; t.textureType = type; t.pixelFormat = fmt; t.width = w; t.height = h; t.depth = depth; t.arrayLength = layers;
    t.mipmapLevelCount = levels; t.sampleCount = samples; t.usage = use; t.storageMode = MTLStorageModePrivate; id<MTLTexture> r = [d newTextureWithDescriptor:t]; if (!r) printf("FAIL texture type %d\n", (int)type); return r; }
// every level and slice from the value function: rgba32f (x, y, layer, level), or one 32-bit value
static void fill(id<MTLTexture> t, int kind) {
    int slices = (int)t.arrayLength * (t.textureType == MTLTextureTypeCube || t.textureType == MTLTextureTypeCubeArray ? 6 : 1);
    for (int L = 0; L < (int)t.mipmapLevelCount; L++) for (int s = 0; s < slices; s++) {
        int w = MAX(1, (int)t.width >> L), h = MAX(1, (int)t.height >> L), dp = MAX(1, (int)t.depth >> L), px = kind == 0 ? 16 : 4;
        id<MTLBuffer> b = [d newBufferWithLength:(NSUInteger)w * h * dp * px options:0];
        for (int z = 0; z < dp; z++) for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            int at = (z * h + y) * w + x, l = t.textureType == MTLTextureType3D ? z : s; int v = x + 10 * y + 100 * l + 1000 * L;
            if (kind == 0) { float *p = (float *)b.contents + 4 * at; p[0] = x; p[1] = y; p[2] = l; p[3] = L; }
            else if (kind == 1) ((float *)b.contents)[at] = v / 4096.0f;
            else if (kind == 2) ((int *)b.contents)[at] = -v;
            else ((uint32_t *)b.contents)[at] = v; }
        run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:(NSUInteger)w * px sourceBytesPerImage:(NSUInteger)w * h * px sourceSize:MTLSizeMake(w, h, dp) toTexture:t destinationSlice:s destinationLevel:L destinationOrigin:MTLOriginMake(0, 0, 0)];
            [e endEncoding]; }); } }
static void fillMS(id<MTLLibrary> l, id<MTLTexture> t) {
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vs"]; p.fragmentFunction = [l newFunctionWithName:@"fs"];
    p.colorAttachments[0].pixelFormat = t.pixelFormat; p.rasterSampleCount = 4; NSError *e = nil;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!ps) { printf("FAIL ms pipeline %s\n", e.localizedDescription.UTF8String); return; }
    for (int layer = 0; layer < (int)t.arrayLength; layer++) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
        r.colorAttachments[0].texture = t; r.colorAttachments[0].slice = layer; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
        run(^(id<MTLCommandBuffer> cb) { id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:r]; [x setRenderPipelineState:ps]; float v = t.arrayLength > 1 ? layer : 0;
            [x setFragmentBytes:&v length:4 atIndex:0]; [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [x endEncoding]; }); } }
int main(int argc, char **argv) { setvbuf(stdout, NULL, _IOLBF, 0); alarm(80); @autoreleasepool {
    d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest, mip_filter::nearest);
constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
constexpr sampler sl(coord::pixel, address::clamp_to_edge, filter::linear);
constexpr sampler bc(coord::normalized, address::clamp_to_edge, filter::bicubic);
constexpr sampler cl(coord::normalized, address::clamp_to_edge, filter::nearest, mip_filter::nearest, compare_func::less);
static uint E(float4 v) { return uint(round(v.x + 10.0f*v.y + 100.0f*v.z + 1000.0f*v.w)); }
static uint D(float v) { return uint(round(v * 4096.0f)); }
static uint W(float4 g) { return uint(round(g.x + 3.0f*g.y + 5.0f*g.z + 7.0f*g.w)); }
static float R(float k) { return k / 4096.0f; }
static float2 P(float x, float y, float w) { return float2((x + 0.5f) / w, (y + 0.5f) / w); }
static float3 F(uint face, float x, float y) { float s = (x + 0.5f) / 4.0f - 1.0f, t = (y + 0.5f) / 4.0f - 1.0f;
  if (face == 0) return float3(1, -t, -s); if (face == 1) return float3(-1, -t, s); if (face == 2) return float3(s, 1, t);
  if (face == 3) return float3(s, -1, -t); if (face == 4) return float3(s, -t, 1); return float3(-s, -t, -1); }
kernel void q01(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture1d<float> t1 [[texture(0)]], texture1d_array<float> t1a [[texture(1)]]) {
  r[0] = E(t1.sample(sn, (float(c) + 1.5f) / 8.0f)); r[1] = E(t1a.sample(sn, (float(c) + 2.5f) / 8.0f, c));
  r[2] = E(t1.read(ushort(c + 3))); r[3] = E(t1a.read(c + 2, 3 - c));
}
kernel void q02(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture1d_array<float> t1a [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<float> t2a [[texture(3)]]) {
  r[0] = E(t1a.sample(bc, (float(c) + 2.5f) / 8.0f, c)); r[1] = E(t2.sample(bc, P(2 + c, 3, 8)));
  r[2] = E(t2a.sample(bc, P(3, 2 + c, 8), c, int2(-1, 1))); r[3] = E(t2.sample(bc, P(3, 4, 8), int2(int(c) - 2, 1 - int(c))));
}
kernel void q03(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]]) {
  int2 o = int2(int(c) - 2, 1 - int(c)); r[0] = E(t2.sample(sn, P(4, 4, 8), int2(-3, 2))); r[1] = E(t2.sample(sn, P(4, 4, 8), o));
  r[2] = E(t2.sample(sp, float2(4.5f, 4.5f), o)); r[3] = E(t2.sample(sl, float2(4.5f, 4.5f), o));
}
kernel void q04(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<float> t2a [[texture(3)]], texture3d<float> t3 [[texture(4)]]) {
  int2 o = int2(int(c) - 2, 1 - int(c)); r[0] = E(t2.sample(sn, P(1, 2, 4), level(1), int2(-1, 1))); r[1] = E(t2.sample(sn, P(2, 2, 4), level(1), o));
  r[2] = E(t2a.sample(sn, P(1, 1, 4), c, level(1), o)); r[3] = E(t3.sample(sn, float3(1.5f/4, 2.5f/4, (float(c)+0.5f)/4), level(1), int3(1, -1, 0)));
}
kernel void q05(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture3d<float> t3 [[texture(4)]]) {
  float3 p = float3(4.5f/8, 4.5f/8, 4.5f/8); r[0] = E(t3.sample(sn, p, int3(-1, 2, -3))); r[1] = E(t3.sample(sn, p, int3(int(c) - 2, 1 - int(c), int(c) - 3)));
  r[2] = E(t3.read(uint3(c, 2, 3))); r[3] = E(t3.read(ushort3(c, 1, 2), 1));
}
kernel void q06(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<float> t2a [[texture(3)]], texture3d<float> t3 [[texture(4)]]) {
  float m = float(c % 3u); uint s = 8u >> (c % 3u); int2 o = int2(-1, 1); float2 z = float2(0);
  r[0] = E(t2.sample(sn, P(1, 0, s), gradient2d(z, z), min_lod_clamp(m))); r[1] = E(t2.sample(sn, P(1, 0, s), gradient2d(z, z), min_lod_clamp(m), o));
  r[2] = E(t2a.sample(sn, P(1, 0, s), c, gradient2d(z, z), min_lod_clamp(m), o)); r[3] = E(t3.sample(sn, float3(1.5f/s, 0.5f/s, 0.5f/s), gradient3d(float3(0), float3(0)), min_lod_clamp(m), int3(0, 1, 1)));
}
kernel void q07(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]]) {
  float g = float(1u << (c % 3u)) / 8.0f; uint s = 8u >> (c % 3u); r[0] = E(t2.sample(sn, P(1, 1, s), gradient2d(float2(g, 0), float2(0, g))));
  r[1] = E(t2.sample(sn, P(1, 1, s), gradient2d(float2(g, 0), float2(0, g)), int2(-1, 0))); r[2] = E(t2.sample(sn, P(1, 1, s), level(float(c % 3u)))); r[3] = E(t2.read(uint2(1, 1), c % 3u));
}
kernel void q08(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texturecube<float> tc [[texture(5)]], texturecube_array<float> tca [[texture(6)]]) {
  r[0] = E(tc.sample(sn, F(c, 1, 2))); r[1] = E(tc.sample(sn, F(c + 2, 1, 0), level(1)));
  r[2] = E(tca.sample(sn, F(c, 3, 5), c & 1u)); r[3] = E(tca.sample(sn, F(c, 5, 3), c & 1u, gradientcube(float3(0), float3(0)), min_lod_clamp(0.0f)));
}
kernel void q09(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], depth2d<float> d2 [[texture(7)]], depth2d_array<float> d2a [[texture(8)]]) {
  int2 o = int2(int(c) - 2, 1 - int(c)); r[0] = D(d2.sample(sn, P(4, 4, 8), int2(-3, 2))); r[1] = D(d2.sample(sn, P(4, 4, 8), o));
  r[2] = D(d2.sample(sn, P(2, 2, 4), level(1), o)); r[3] = D(d2a.sample(sn, P(4, 4, 8), c, o));
}
kernel void q10(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], depth2d<float> d2 [[texture(7)]], depth2d_array<float> d2a [[texture(8)]]) {
  int2 o = int2(int(c) - 2, 1 - int(c)); float k = float((2 + c) + 10 * (5 - c));
  r[0] = uint(d2.sample_compare(cl, P(4, 4, 8), R(k - 0.5f), o)) + 2u * uint(d2.sample_compare(cl, P(4, 4, 8), R(k + 0.5f), o));
  float k1 = float(c + 10 * (3 - c) + 1000);
  r[1] = uint(d2.sample_compare(cl, P(2, 2, 4), R(k1 - 0.5f), level(1), o)) + 2u * uint(d2.sample_compare(cl, P(2, 2, 4), R(k1 + 0.5f), level(1), o));
  float k2 = k + 100.0f * c;
  r[2] = uint(d2a.sample_compare(cl, P(4, 4, 8), c, R(k2 - 0.5f), o)) + 2u * uint(d2a.sample_compare(cl, P(4, 4, 8), c, R(k2 + 0.5f), o));
  float2 z = float2(0); uint L = 1u; float k3 = float(1 + 10 * 2 + 1000 * L + 100 * c);
  r[3] = uint(d2a.sample_compare(cl, P(2, 1, 4), c, R(k3 - 0.5f), gradient2d(z, z), min_lod_clamp(1.0f), int2(-1, 1))) + 2u * uint(d2a.sample_compare(cl, P(2, 1, 4), c, R(k3 + 0.5f), gradient2d(z, z), min_lod_clamp(1.0f), int2(-1, 1)));
}
kernel void q11(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], depthcube<float> dc [[texture(9)]], depthcube_array<float> dca [[texture(10)]]) {
  float k = float(1 + 10 * 2 + 100 * c); r[0] = uint(dc.sample_compare(cl, F(c, 1, 2), R(k - 0.5f))) + 2u * uint(dc.sample_compare(cl, F(c, 1, 2), R(k + 0.5f)));
  float k1 = float(1 + 10 * 0 + 100 * c + 1000); r[1] = uint(dc.sample_compare(cl, F(c, 2, 0), R(k1 - 0.5f), level(1))) + 2u * uint(dc.sample_compare(cl, F(c, 2, 0), R(k1 + 0.5f), level(1)));
  float k2 = float(3 + 10 * 5 + 100 * (c + 6)); r[2] = uint(dca.sample_compare(cl, F(c, 3, 5), 1u, R(k2 - 0.5f))) + 2u * uint(dca.sample_compare(cl, F(c, 3, 5), 1u, R(k2 + 0.5f)));
  r[3] = D(dc.sample(sn, F(c, 3, 5)));
}
kernel void q12(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<float> t2a [[texture(3)]]) {
  int2 o = int2(int(c) - 2, 1 - int(c)); float2 p = float2(4.0f/8, 4.0f/8);
  r[0] = W(t2.gather(sn, p)); r[1] = W(t2.gather(sn, p, int2(-2, 1), component::y)); r[2] = W(t2.gather(sn, p, o, component::x)); r[3] = W(t2a.gather(sn, p, c, o, component::z));
}
kernel void q13(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], depth2d<float> d2 [[texture(7)]], depth2d_array<float> d2a [[texture(8)]]) {
  int2 o = int2(int(c) - 2, 1 - int(c)); float2 p = float2(4.0f/8, 4.0f/8);
  r[0] = W(d2.gather(sn, p, o) * 4096.0f); r[1] = W(d2a.gather(sn, p, c, o) * 4096.0f);
  float k = float((3 + c - 2) + 10 * (4 + 1 - c)) + 0.5f; r[2] = W(d2.gather_compare(cl, p, R(k), o)); r[3] = W(d2a.gather_compare(cl, p, c, R(k + 100.0f * c), o));
}
kernel void q14(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<float> t2a [[texture(3)]], texture3d<float> t3 [[texture(4)]], texturecube_array<float> tca [[texture(6)]], depth2d_array<float> d2a [[texture(8)]], texture1d<float> t1 [[texture(0)]], texture1d_array<float> t1a [[texture(1)]], texture_buffer<uint> tb [[texture(11)]], texture2d_ms<float> ms [[texture(12)]], texture2d_ms_array<float> msa [[texture(13)]]) {
  uint L = c % 3u; r[0] = t2.get_width(L) + 100u * t2.get_height(L) + 10000u * t2.get_num_mip_levels() + 100000u * t1.get_width() + 1000000u * t1a.get_array_size();
  r[1] = t2a.get_width(L) + 100u * t2a.get_array_size() + 1000u * t3.get_depth(L) + 10000u * t3.get_height(L) + 100000u * tca.get_array_size() + 1000000u * tca.get_width(L);
  r[2] = d2a.get_width(L) + 100u * d2a.get_array_size() + 1000u * d2a.get_height(L);
  r[3] = tb.get_width() + 100000u * (ms.get_width() + 10u * ms.get_num_samples() + 1000u * msa.get_array_size());
}
kernel void q15(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture_buffer<uint> tb [[texture(11)]], texturecube<float> tc [[texture(5)]], texture2d_array<float> t2a [[texture(3)]]) {
  r[0] = tb.read(69990u + c).x; r[1] = E(tc.read(uint2(c, 1), c, 1)); r[2] = E(t2a.read(uint2(c, 2), 3 - c, 1)); r[3] = tb.read(c).x;
}
kernel void q16(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d_ms<float> ms [[texture(12)]], texture2d_ms_array<float> msa [[texture(13)]]) {
  r[0] = E(ms.read(uint2(c, 2), c)); r[1] = E(ms.read(ushort2(3, c), 3 - c)); r[2] = E(msa.read(uint2(c, 1), c % 3u, c)); r[3] = E(msa.read(uint2(5, c), 2, 3 - c));
}
kernel void q17(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture1d<uint, access::read_write> a1 [[texture(15)]], texture1d_array<uint, access::read_write> a1a [[texture(16)]], texture2d<uint, access::read_write> a2 [[texture(17)]], texture2d_array<uint, access::read_write> a2a [[texture(18)]]) {
  uint x = c + 1;
  r[0] = a1.atomic_fetch_add(x, 7u).x + 1000u * a1.atomic_load(x).x;
  r[1] = a1a.atomic_fetch_add(x, c, 9u).x + 1000u * a1a.atomic_load(x, c).x;
  r[2] = a2.atomic_exchange(uint2(x, 2), uint4(5)).x + 1000u * a2.atomic_load(uint2(x, 2)).x;
  r[3] = a2a.atomic_fetch_max(uint2(x, 3), c, 999u).x + 1000u * a2a.atomic_load(uint2(x, 3), c).x;
}
kernel void q18(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture1d<uint, access::read_write> a1 [[texture(15)]], texture1d_array<uint, access::read_write> a1a [[texture(16)]], texture2d<uint, access::read_write> a2 [[texture(17)]], texture2d_array<uint, access::read_write> a2a [[texture(18)]]) {
  uint x = c + 1; a1a.atomic_store(uint4(50 + c), x, c); r[0] = a1a.read(x, c).x + 1000u * a1a.read(x, (c + 1) & 3u).x;
  uint v = x + 100 * c; bool ok = false; for (int i = 0; i < 32 && !ok; i++) { uint4 e = uint4(v); ok = a1a.atomic_compare_exchange_weak(x + 1, c, &e, uint4(77)); if (!ok && e.x != v) break; }
  r[1] = a1a.read(x + 1, c).x; a2a.atomic_store(uint4(60 + c), uint2(x, 1), c); r[2] = a2a.read(uint2(x, 1), c).x;
  uint4 e2 = uint4(12345u); bool n = a2.atomic_compare_exchange_weak(uint2(x, 1), &e2, uint4(1)); r[3] = e2.x + 1000u * uint(n) + 10000u * a2.read(uint2(x, 1)).x;
}
kernel void q19(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<float> t2 [[texture(2)]], depth2d<float> d2 [[texture(7)]], texture2d<uint, access::read> r2 [[texture(14)]]) {
  auto a = t2.sparse_sample(sn, P(c, 2, 8)); r[0] = E(a.value()) + 10000u * uint(a.resident());
  auto b = t2.sparse_gather(sn, float2(4.0f/8, 4.0f/8), int2(int(c) - 2, 0)); r[1] = W(b.value()) + 10000u * uint(b.resident());
  auto e = r2.sparse_read(uint2(c, 3)); r[2] = e.value().x + 10000u * uint(e.resident());
  auto f = d2.sparse_sample_compare(cl, P(c, 2, 8), R(float(c + 20) - 0.5f)); r[3] = uint(f.value()) + 10000u * uint(f.resident());
}
kernel void q20(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texture2d<int> si [[texture(19)]], texture2d<uint> ui [[texture(14)]]) {
  constexpr sampler s(coord::pixel, filter::nearest, address::clamp_to_edge); int2 o = int2(int(c) - 2, -1);
  r[0] = uint(si.sample(s, float2(4.5f), o).x); r[1] = uint(si.read(uint2(c, 4)).x); r[2] = uint(W(float4(si.gather(sn, float2(0.5f), o)) + 1000.0f)); r[3] = ui.sample(s, float2(4.5f), o).x;
}
kernel void q21(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], depth2d<float> d2 [[texture(7)]], depth2d_array<float> d2a [[texture(8)]], depthcube<float> dc [[texture(9)]]) {
  uint L = c % 3u; float g = float(1u << L) / 8.0f; uint s = 8u >> L; gradient2d gr(float2(g, 0), float2(0, g));
  r[0] = D(d2.sample(sn, P(1, 1, s), gr)); r[1] = D(d2a.sample(sn, P(1, 0, s), c, gr, int2(0, 1)));
  float k = float(1 + 10 * 1 + 1000 * L); r[2] = uint(d2.sample_compare(cl, P(1, 1, s), R(k - 0.5f), gr)) + 2u * uint(d2.sample_compare(cl, P(1, 1, s), R(k + 0.5f), gr));
  float k1 = k + 100.0f * c; r[3] = uint(d2a.sample_compare(cl, P(1, 1, s), c, R(k1 - 0.5f), gr)) + 2u * uint(d2a.sample_compare(cl, P(1, 1, s), c, R(k1 + 0.5f), gr));
}
kernel void q22(device uint *r [[buffer(0)]], constant uint &c [[buffer(1)]], texturecube<float> tc [[texture(5)]], depthcube<float> dc [[texture(9)]], depth2d_array<float> d2a [[texture(8)]]) {
  float3 v = float3(1.0f, 0.0f, 0.0f); r[0] = W(tc.gather(sn, v)); r[1] = W(tc.gather(sn, v, component::y)); r[2] = W(dc.gather(sn, v) * 4096.0f); r[3] = d2a.get_array_size() + 10u * d2a.get_width(c % 3u);
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library %.2000s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLLibrary> vl = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; struct V { float4 p [[position]]; };\n"
        "vertex V vs(uint i [[vertex_id]]) { V o; o.p = float4(float((i << 1) & 2) * 2 - 1, float(i & 2) * 2 - 1, 0, 1); return o; }\n"
        "fragment float4 fs(V v [[stage_in]], uint s [[sample_id]], constant float &layer [[buffer(0)]]) { return float4(floor(v.p.x), floor(v.p.y), float(s), layer); }\n" options:nil error:&e];
    MTLTextureUsage R = MTLTextureUsageShaderRead, W = R | MTLTextureUsageShaderWrite;
    static id<MTLTexture> t[20];
    t[0] = make(MTLTextureType1D, MTLPixelFormatRGBA32Float, 8, 1, 1, 1, 1, 1, R); t[1] = make(MTLTextureType1DArray, MTLPixelFormatRGBA32Float, 8, 1, 1, 4, 1, 1, R);
    t[2] = make(MTLTextureType2D, MTLPixelFormatRGBA32Float, 8, 8, 1, 1, 3, 1, R); t[3] = make(MTLTextureType2DArray, MTLPixelFormatRGBA32Float, 8, 8, 1, 4, 3, 1, R);
    t[4] = make(MTLTextureType3D, MTLPixelFormatRGBA32Float, 8, 8, 8, 1, 3, 1, R); t[5] = make(MTLTextureTypeCube, MTLPixelFormatRGBA32Float, 8, 8, 1, 1, 3, 1, R);
    t[6] = make(MTLTextureTypeCubeArray, MTLPixelFormatRGBA32Float, 8, 8, 1, 2, 3, 1, R);
    t[7] = make(MTLTextureType2D, MTLPixelFormatDepth32Float, 8, 8, 1, 1, 3, 1, R); t[8] = make(MTLTextureType2DArray, MTLPixelFormatDepth32Float, 8, 8, 1, 4, 3, 1, R);
    t[9] = make(MTLTextureTypeCube, MTLPixelFormatDepth32Float, 8, 8, 1, 1, 3, 1, R); t[10] = make(MTLTextureTypeCubeArray, MTLPixelFormatDepth32Float, 8, 8, 1, 2, 3, 1, R);
    for (int i = 0; i <= 6; i++) fill(t[i], 0); for (int i = 7; i <= 10; i++) fill(t[i], 1);
    { id<MTLBuffer> b = [d newBufferWithLength:70000 * 4 options:0]; for (int i = 0; i < 70000; i++) ((uint32_t *)b.contents)[i] = i;
      t[11] = [b newTextureWithDescriptor:[MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:70000 resourceOptions:0 usage:R] offset:0 bytesPerRow:70000 * 4]; }
    t[12] = make(MTLTextureType2DMultisample, MTLPixelFormatRGBA32Float, 8, 8, 1, 1, 1, 4, R | MTLTextureUsageRenderTarget);
    t[13] = make(MTLTextureType2DMultisampleArray, MTLPixelFormatRGBA32Float, 8, 8, 1, 3, 1, 4, R | MTLTextureUsageRenderTarget);
    fillMS(vl, t[12]); fillMS(vl, t[13]);
    t[14] = make(MTLTextureType2D, MTLPixelFormatR32Uint, 8, 8, 1, 1, 1, 1, R); fill(t[14], 3);
    t[19] = make(MTLTextureType2D, MTLPixelFormatR32Sint, 8, 8, 1, 1, 1, 1, R); fill(t[19], 2);
    t[15] = make(MTLTextureType1D, MTLPixelFormatR32Uint, 8, 1, 1, 1, 1, 1, W); t[16] = make(MTLTextureType1DArray, MTLPixelFormatR32Uint, 8, 1, 1, 4, 1, 1, W);
    t[17] = make(MTLTextureType2D, MTLPixelFormatR32Uint, 8, 8, 1, 1, 1, 1, W); t[18] = make(MTLTextureType2DArray, MTLPixelFormatR32Uint, 8, 8, 1, 4, 1, 1, W);
    id<MTLBuffer> o = [d newBufferWithLength:16 options:0];
    for (int k = 0; k < (int)(sizeof X / sizeof *X); k++) { @autoreleasepool {
        if (argc > 1 && atoi(argv[1]) != k + 1) continue;
        NSString *name = [NSString stringWithFormat:@"q%02d", k + 1]; e = nil;
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:name] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", name.UTF8String, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { for (int i = 15; i <= 18; i++) fill(t[i], 3); memset(o.contents, 0xff, 16);
            run(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p]; for (int i = 0; i < 20; i++) [x setTexture:t[i] atIndex:i];
                [x setBuffer:o offset:0 atIndex:0]; [x setBytes:&c length:4 atIndex:1]; [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; });
            uint32_t *r = (uint32_t *)o.contents, w[4] = {0}; X[k](c, w); int ok = !memcmp(r, w, 16); n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u,%u,%u want %u,%u,%u,%u\n", ok ? "PASS" : "FAIL", name.UTF8String, c, r[0], r[1], r[2], r[3], w[0], w[1], w[2], w[3]); } } }
    printf("DONE %d checks, %d bad\n", n, bad); return bad > 0; } }

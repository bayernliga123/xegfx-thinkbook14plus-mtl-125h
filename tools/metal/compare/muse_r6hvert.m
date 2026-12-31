// r6hvert: written by Muse; kernels by Muse
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{3024343943u,229u},{885289108u,7313u},{3024357985u,14253u},{885303110u,21337u}}},
{"q02",{{2694420957u,4019u},{1616467365u,2214u},{2694420973u,4333u},{1616467381u,2508u}}},
{"q03",{{3165577761u,207281u},{3704555745u,223745u},{3165577577u,207281u},{3704555737u,223745u}}},
{"q04",{{436534132u,42u},{2828378388u,225u},{436534132u,108u},{2828378388u,203u}}},
{"q05",{{3738829120u,224u},{4075689208u,403u},{3738829136u,242u},{4075689224u,509u}}},
{"q06",{{1661004964u,351u},{1122101457u,383u},{1661018986u,351u},{1122115479u,383u}}},
{"q07",{{3166029434u,1212u},{2088095418u,700u},{3166029434u,1212u},{2088095418u,700u}}},
{"q08",{{35407u,3637627798u},{30559u,3502883805u},{35407u,3637627864u},{30559u,3502883783u}}},
{"q09",{{1677374867u,267u},{868932170u,328u},{1677420909u,253u},{868914228u,498u}}},
{"q10",{{1711524234u,304u},{4272282482u,177u},{1711518234u,262u},{4272276482u,135u}}},
{"q11",{{16182u,319u},{20169u,463u},{16156u,319u},{20207u,463u}}},
{"q12",{{1121561079u,311u},{4153338927u,551u},{1121571079u,311u},{4153348927u,551u}}},
{"q13",{{1751446314u,256u},{4042252439u,272u},{1751464356u,256u},{4042206481u,272u}}},
{"q14",{{1295991369u,147u},{3435074521u,62u},{1295991369u,213u},{3435074521u,128u}}},
{"q15",{{403773375u,351u},{3098669903u,230u},{403773375u,301u},{3098669903u,180u}}},
{"q16",{{4109245618u,3030817213u},{83768114u,3569793496u},{4109245618u,3030817191u},{83768114u,3569793474u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }

struct S01 { float2x2 m; uint v[4]; uint tag; };
struct S02 { float3x3 m; uchar v[8]; uint tag; };
struct S03 { uint v[6]; float4x4 m; ushort w[4]; };
struct S04 { float3 p[3]; uint v[5]; };
struct S05 { float2x3 m; int n[4]; float tail; };
struct Inner { float3x2 m; uint v[3]; };
struct S06 { Inner sub[2]; uint tag; };
struct S07 { float4 v[3]; uchar bts[12]; uint tag; };
struct S08 { ushort w[6]; float2x2 m[3]; uint tag; };
struct S09 { float3x4 m; uint v[4]; };
struct S10 { uint v[3][3]; float2 p[4]; uint tag; };
struct S11 { float4x3 m; int n[3]; uchar u[5]; };
struct S12 { uchar u[10]; float3 v; uint arr[4]; };
struct S13 { float2x4 m; ushort w[8]; uint tag; };
struct S14 { float4x4 m[2]; uint v[2]; };
struct S15 { uint tag; float3x3 m; float arr[5]; };
struct S16 { float2 p[5]; uint v[4][2]; float3x2 m; };
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S01 s = reinterpret_cast<device const S01 *>(a)[c & 1u];
    s.v[v] = b[(c * 7u + v) & 63u] + in.inst + in.col[1];
    uint x = s.v[0] + 3u * s.v[1] + 5u * s.v[2] + 7u * s.v[3] + s.tag;
    uint y = (as_type<uint>(s.m[0][0]) & 255u) + 2u * (as_type<uint>(s.m[1][1]) & 255u) + s.v[v] + i;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S02 s = reinterpret_cast<device const S02 *>(a)[c & 1u];
    s.v[v] = uchar(b[(c * 5u + 3u) & 63u] + in.col[2] + v);
    uint x = uint(s.v[0]) + 2u * uint(s.v[1]) + 4u * uint(s.v[2]) + 8u * uint(s.v[7]) + s.tag;
    uint y = (as_type<uint>(s.m[2][2]) & 1023u) + uint(s.v[v]) * 17u + in.inst;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S03 s = reinterpret_cast<device const S03 *>(a)[c & 1u];
    float4 col = s.m[1]; col[v] = float(b[(c * 11u + 1u) & 63u] & 31u) + float(v); s.m[1] = col;
    uint x = s.v[0] + s.v[5] + ((as_type<uint>(s.m[1][0]) >> 16) & 255u) + 10u * ((as_type<uint>(s.m[1][1]) >> 16) & 255u) + 100u * ((as_type<uint>(s.m[1][2]) >> 16) & 255u);
    uint y = uint(s.w[0]) + 3u * uint(s.w[3]) + (as_type<uint>(s.m[3][3]) & 255u) + in.col[0];
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S04 s = reinterpret_cast<device const S04 *>(a)[c & 1u];
    float3 p = s.p[v]; p.y = float((b[(c * 3u + 9u) & 63u] & 15u) + v); s.p[v] = p;
    uint x = s.v[0] + 2u * s.v[4] + ((as_type<uint>(s.p[0].y) >> 16) & 255u) + 10u * ((as_type<uint>(s.p[1].y) >> 16) & 255u) + 100u * ((as_type<uint>(s.p[2].y) >> 16) & 255u);
    uint y = (as_type<uint>(s.p[0].x) & 511u) + (as_type<uint>(s.p[2].z) & 511u) + in.inst;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S05 s = reinterpret_cast<device const S05 *>(a)[c & 1u];
    s.n[v] = int(b[(c * 13u + 2u) & 63u] & 63u) - int(in.col[3]);
    uint x = uint(s.n[0] + 100) + 10u * uint(s.n[1] + 100) + 100u * uint(s.n[2] + 100) + uint(s.n[3] & 255);
    uint y = (as_type<uint>(s.m[2][1]) & 255u) + (as_type<uint>(s.tail) & 255u) + i * 31u;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S06 s = reinterpret_cast<device const S06 *>(a)[c & 1u];
    s.sub[1].v[v] = b[(c * 7u + 20u) & 63u] + in.inst;
    uint x = s.sub[0].v[0] + s.sub[1].v[0] + 3u * s.sub[1].v[1] + 9u * s.sub[1].v[2] + s.tag;
    uint y = (as_type<uint>(s.sub[0].m[1][2]) & 255u) + (as_type<uint>(s.sub[1].m[0][0]) & 255u) + in.col[1];
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S07 s = reinterpret_cast<device const S07 *>(a)[c & 1u];
    float4 q = s.v[v]; q.z = float((b[(c * 17u + 4u) & 63u] & 7u) + 2u * v); s.v[v] = q;
    uint x = ((as_type<uint>(s.v[0].z) >> 16) & 255u) + 10u * ((as_type<uint>(s.v[1].z) >> 16) & 255u) + 100u * ((as_type<uint>(s.v[2].z) >> 16) & 255u) + s.tag;
    uint y = uint(s.bts[0]) + 2u * uint(s.bts[5]) + 4u * uint(s.bts[11]) + (as_type<uint>(s.v[1].w) & 255u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S08 s = reinterpret_cast<device const S08 *>(a)[c & 1u];
    float2 col = s.m[v][0]; col[0] = float((b[(c * 19u + 6u) & 63u] & 15u) + v); s.m[v][0] = col;
    uint x = ((as_type<uint>(s.m[0][0][0]) >> 16) & 255u) + 10u * ((as_type<uint>(s.m[1][0][0]) >> 16) & 255u) + 100u * ((as_type<uint>(s.m[2][0][0]) >> 16) & 255u) + uint(s.w[0]) + uint(s.w[5]);
    uint y = (as_type<uint>(s.m[0][1][1]) & 511u) + s.tag + in.inst;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S09 s = reinterpret_cast<device const S09 *>(a)[c & 1u];
    s.v[v] = b[(c * 23u + 8u) & 63u] ^ in.inst;
    uint x = s.v[0] + 3u * s.v[1] + 5u * s.v[2] + 7u * s.v[3];
    uint y = (as_type<uint>(s.m[0][0]) & 255u) + (as_type<uint>(s.m[3][2]) & 255u) + uint(s.v[v] & 255u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S10 s = reinterpret_cast<device const S10 *>(a)[c & 1u];
    s.v[v][1] = b[(c * 29u + 10u) & 63u] + in.col[2];
    uint x = s.v[0][1] + 3u * s.v[1][1] + 9u * s.v[2][1] + s.v[2][2] + s.tag;
    uint y = (as_type<uint>(s.p[3].y) & 511u) + (as_type<uint>(s.p[0].x) & 511u) + i;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S11 s = reinterpret_cast<device const S11 *>(a)[c & 1u];
    s.u[v] = uchar((b[(c * 31u + 12u) & 63u] & 63u) + in.inst);
    uint x = uint(s.u[0]) + 4u * uint(s.u[1]) + 16u * uint(s.u[2]) + 64u * uint(s.u[4]);
    uint y = uint(s.n[0] & 255) + uint(s.n[2] & 255) + (as_type<uint>(s.m[2][3]) & 255u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S12 s = reinterpret_cast<device const S12 *>(a)[c & 1u];
    s.arr[v] = b[(c * 37u + 14u) & 63u] + uint(in.s.y);
    uint x = s.arr[0] + 3u * s.arr[1] + 5u * s.arr[2] + 7u * s.arr[3];
    uint y = uint(s.u[0]) + uint(s.u[9]) + (as_type<uint>(s.v.y) & 511u) + in.col[3];
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S13 s = reinterpret_cast<device const S13 *>(a)[c & 1u];
    s.w[v] = ushort(b[(c * 41u + 16u) & 63u] + in.inst);
    uint x = uint(s.w[0]) + 3u * uint(s.w[1]) + 5u * uint(s.w[2]) + uint(s.w[7]) + s.tag;
    uint y = (as_type<uint>(s.m[3][1]) & 511u) + (as_type<uint>(s.m[0][0]) & 511u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S14 s = *reinterpret_cast<device const S14 *>(a + ((c & 1u) * 64u));
    float4 col = s.m[0][2]; col[v] = float((b[(c * 43u + 18u) & 63u] & 9u) + v); s.m[0][2] = col;
    uint x = ((as_type<uint>(s.m[0][2][0]) >> 16) & 255u) + 10u * ((as_type<uint>(s.m[0][2][1]) >> 16) & 255u) + 100u * ((as_type<uint>(s.m[0][2][2]) >> 16) & 255u) + s.v[0] + s.v[1];
    uint y = (as_type<uint>(s.m[1][3][3]) & 511u) + in.inst;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S15 s = reinterpret_cast<device const S15 *>(a)[c & 1u];
    s.arr[v] = float((b[(c * 47u + 22u) & 63u] & 13u) + 3u * v);
    uint x = ((as_type<uint>(s.arr[0]) >> 16) & 255u) + 10u * ((as_type<uint>(s.arr[1]) >> 16) & 255u) + 100u * ((as_type<uint>(s.arr[2]) >> 16) & 255u) + ((as_type<uint>(s.arr[4]) >> 16) & 255u) + s.tag;
    uint y = (as_type<uint>(s.m[1][1]) & 511u) + in.col[0] + i * 7u;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    S16 s = reinterpret_cast<device const S16 *>(a)[c & 1u];
    float2 p = s.p[v]; p.x = float((b[(c * 53u + 24u) & 63u] & 11u) + v); s.p[v] = p;
    uint x = ((as_type<uint>(s.p[0].x) >> 16) & 255u) + 10u * ((as_type<uint>(s.p[1].x) >> 16) & 255u) + 100u * ((as_type<uint>(s.p[2].x) >> 16) & 255u) + s.v[3][1];
    uint y = s.v[0][0] + s.v[1][1] + (as_type<uint>(s.m[1][2]) & 255u) + in.inst;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(32u * ((x + v) & 3u)), float(32u * ((y + 2u * v) & 3u)));
    return o;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], out = [d newBufferWithLength:4096 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG32Uint width:8 height:8 mipmapped:NO]; D.usage = MTLTextureUsageRenderTarget; D.storageMode = MTLStorageModePrivate;
    id<MTLTexture> rt = [d newTextureWithDescriptor:D]; D.pixelFormat = MTLPixelFormatDepth32Float; id<MTLTexture> z = [d newTextureWithDescriptor:D];
    D.pixelFormat = MTLPixelFormatRGBA16Float; D.width = D.height = 4; D.usage = MTLTextureUsageShaderRead; D.storageMode = MTLStorageModeShared; id<MTLTexture> t = [d newTextureWithDescriptor:D];
    __fp16 hp[64]; for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    MTLDepthStencilDescriptor *S = [MTLDepthStencilDescriptor new]; S.depthCompareFunction = MTLCompareFunctionLessEqual; S.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:S];
    MTLVertexDescriptor *V = [MTLVertexDescriptor vertexDescriptor]; MTLVertexFormat vf[] = {MTLVertexFormatFloat2, MTLVertexFormatUChar4, MTLVertexFormatShort2, MTLVertexFormatUInt}; int vo[] = {0, 8, 12, 0};
    for (int i = 0; i < 4; i++) { V.attributes[i].format = vf[i]; V.attributes[i].offset = vo[i]; V.attributes[i].bufferIndex = i == 3 ? 5 : 4; }
    V.layouts[4].stride = 16; V.layouts[5].stride = 4; V.layouts[5].stepFunction = MTLVertexStepFunctionPerInstance;
    struct { float p[2]; uint8_t c[4]; int16_t s[2]; } vb[3]; for (int i = 0; i < 3; i++) { vb[i].p[0] = (i << 1) & 2; vb[i].p[1] = i & 2; for (int j = 0; j < 4; j++) vb[i].c[j] = i * 10 + j; vb[i].s[0] = -100 * i; vb[i].s[1] = i + 7; }
    uint32_t ib[8]; for (int i = 0; i < 8; i++) ib[i] = i * 11 + 2;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        MTLRenderPipelineDescriptor *P = [MTLRenderPipelineDescriptor new]; P.vertexFunction = [l newFunctionWithName:@(T[k].n)]; P.fragmentFunction = [l newFunctionWithName:@"fs"]; P.vertexDescriptor = V;
        P.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint; P.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:P error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(out.contents, 0xff, 4096);
            MTLRenderPassDescriptor *R = [MTLRenderPassDescriptor renderPassDescriptor]; R.colorAttachments[0].texture = rt; R.colorAttachments[0].loadAction = MTLLoadActionClear; R.colorAttachments[0].clearColor = MTLClearColorMake(77, 88, 0, 0);
            R.colorAttachments[0].storeAction = MTLStoreActionStore; R.depthAttachment.texture = z; R.depthAttachment.loadAction = MTLLoadActionClear; R.depthAttachment.clearDepth = 1; R.depthAttachment.storeAction = MTLStoreActionDontCare;
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:R]; [x setRenderPipelineState:p]; [x setDepthStencilState:ds];
            [x setVertexBytes:&c length:4 atIndex:3]; [x setVertexBuffer:a offset:0 atIndex:0]; [x setVertexBuffer:b offset:0 atIndex:1]; [x setVertexTexture:t atIndex:0]; [x setVertexBytes:vb length:sizeof vb atIndex:4]; [x setVertexBytes:ib length:sizeof ib atIndex:5]; [x setFragmentBuffer:a offset:0 atIndex:0]; [x setFragmentBuffer:b offset:0 atIndex:1]; [x setFragmentBytes:&c length:4 atIndex:3]; [x setFragmentTexture:t atIndex:0];
            [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:c]; [x endEncoding];
            id<MTLBlitCommandEncoder> y = [cb blitCommandEncoder]; [y copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(8,8,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048]; [y endEncoding];
            [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)((char *)out.contents + 256 * 5) + 2 * 2; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

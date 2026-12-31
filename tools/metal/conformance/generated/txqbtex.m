// txqbtex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1414u,108u},{1931u,121u},{2448u,134u},{1309u,127u}}},
{"q02",{{1303u,1031u},{1612u,1038u},{1921u,1045u},{2230u,1052u}}},
{"q03",{{80910u,500u},{131011u,554u},{181112u,608u},{231213u,662u}}},
{"q04",{{1094713344u,8388608u},{1091567616u,4194304u},{1086324736u,2141192192u},{1077936128u,2145386496u}}},
{"q05",{{1073741824u,2139095047u},{1088421888u,2143289351u},{1090519040u,1065353223u},{1095761920u,7u}}},
{"q06",{{1410u,106u},{2331u,118u},{1612u,110u},{2533u,122u}}},
{"q07",{{2300u,0u},{1694u,1u},{1492u,2u},{1694u,3u}}},
{"q08",{{1401u,164u},{2313u,173u},{1621u,146u},{2533u,155u}}},
{"q09",{{1412u,2014u},{1622u,2533u},{1721u,2941u},{1111u,1000u}}},
{"q10",{{810102u,1290u},{709097u,779u},{1008108u,1908u},{907103u,1397u}}},
{"q11",{{3204448256u,1u},{3217031168u,1067450369u},{3223322624u,1075838977u},{3227516928u,1081081857u}}},
{"q12",{{15u,1131u},{111u,1102u},{15u,1073u},{111u,1000u}}},
{"q13",{{10320u,0u},{7836u,10u},{7008u,20u},{7836u,30u}}},
{"q14",{{2230u,2230u},{1202u,1202u},{1410u,1410u},{2022u,2022u}}},
{"q15",{{2707u,1101u},{4050u,1410u},{2202u,1000u},{4555u,1511u}}},
{"q16",{{226u,2125463552u},{386u,2126512128u},{226u,0u},{386u,2134900736u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = c; uint y = (c + 1u) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    uint4 ri = uint4(r); uint4 qi = uint4(q);
    o[0] = ri.x + ri.y * 10u + ri.z * 100u + ri.w * 1000u + qi.x + qi.z;
    o[1] = (all(r == q) ? 100u : 0u) + uint(q.y) + uint(r.z) + uint(a[c]) + b[c] * 0u + uint(s[0]) * 0u;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = 3u - c; uint y = c;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    uint4 u = uint4(r.wzyx); int4 i = int4(q.wzyx);
    o[0] = u.x * 1000u + u.y * 100u + u.z * 10u + u.w;
    o[1] = uint(i.x + i.y * 3 + i.z * 5 + i.w * 7) + (all(r == q) ? 1000u : 0u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    float4 r = t2.read(uint2(c, c));
    float4 q = t2.sample(smp, float2(float(c) + 0.5f, float(c) + 0.5f));
    int3 i = int3(r.zyx); int3 j = int3(q.zyx);
    int3 d = i - int3(2, 1, 0);
    o[0] = uint(d.x + 10) * 10000u + uint(d.y + 10) * 100u + uint(d.z + 10);
    o[1] = uint(j.x * 10 + j.y * 3 + j.z) + (all(r == q) ? 500u : 0u);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = c; uint y = 3u - c;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    o[0] = as_type<uint>(r.z);
    o[1] = as_type<uint>(q.x + 0.5f) ^ as_type<uint>(r.w);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = (c + 2u) & 3u; uint y = c;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    uint4 u = as_type<uint4>(r.wzyx); uint4 v = as_type<uint4>(q.wzyx);
    o[0] = u.y;
    o[1] = (u.x ^ u.w) + (all(u == v) ? 7u : 0u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint x = c; uint y = (2u * c + 1u) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2((float(x) + 0.5f) * 0.25f, (float(y) + 0.5f) * 0.25f));
    uint4 u = uint4(q.zyxw); int4 i = int4(r.zyxw);
    o[0] = u.x * 100u + u.y * 10u + u.z + u.w * 1000u;
    o[1] = uint(i.x + i.y + i.z + i.w) + (all(r == q) ? 100u : 0u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint acc = 0u; uint bad = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint x = (c + i) & 3u; uint y = i;
        float4 r = t2.read(uint2(x, y));
        float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
        acc += (i + 1u) * (uint(r.z) + uint(q.y) * 10u + uint(r.x) * 100u);
        bad += all(r == q) ? 0u : 1u;
    }
    o[0] = acc; o[1] = bad * 1000u + c;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = c; uint y = (2u * c + 1u) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    uint2 p = uint2(r.xy); uint2 e = uint2(q.zw);
    int2 d = int2(q.yx) - int2(r.xy);
    o[0] = p.x * 10u + p.y + e.x * 100u + e.y * 1000u;
    o[1] = uint(d.x + 5) * 10u + uint(d.y + 5) + (all(r == q) ? 100u : 0u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = (3u - c); uint y = (c + 1u) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    uint4 u = uint4(r.zyxw * 0.5f + float4(1.25f));
    int4 i = int4(q.wzyx * 1.5f);
    o[0] = u.x * 100u + u.y * 10u + u.z + u.w * 1000u;
    o[1] = uint(i.x * 1000 + i.y * 100 + i.z * 10 + i.w);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = c; uint y = (c + 2u) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    int4 i = int4(float4(0.0f) - r.yxwz);
    int3 j = int3(float3(0.0f) - q.zyx);
    o[0] = uint(i.x + 10) * 100000u + uint(i.y + 10) * 1000u + uint(i.z + 10) * 10u + uint(i.w + 20);
    o[1] = uint(j.x + 20) * 100u + uint(j.y + 10) * 10u + uint(j.z + 10);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = c; uint y = c;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    float f = -0.5f - r.x;
    float g = q.z * 0.25f;
    o[0] = as_type<uint>(f);
    o[1] = uint(as_type<int>(g)) + (all(r == q) ? 1u : 0u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = (c + 1u) & 3u; uint y = (3u - c);
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    bool4 e = r == q;
    bool4 f = r.zyxw == q.wxyz;
    o[0] = (e.x ? 1u : 0u) + (e.y ? 2u : 0u) + (e.z ? 4u : 0u) + (e.w ? 8u : 0u)
         + (f.x ? 16u : 0u) + (f.y ? 32u : 0u) + (f.z ? 64u : 0u) + (f.w ? 128u : 0u);
    o[1] = uint(r.z) * 10u + uint(q.x) + (all(r == q) ? 1000u : 0u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint acc = 0u; uint bad = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint x = i; uint y = (i + c) & 3u;
        float4 r = t2.read(uint2(x, y));
        float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
        uint3 u = uint3(q.xyz); int3 j = int3(r.xyz);
        acc += (i + 1u) * (u.x + u.y * 10u + u.z * 100u + uint(j.z));
        bad += all(r == q) ? 0u : 1u;
    }
    o[0] = acc; o[1] = bad + c * 10u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = (2u * c) & 3u; uint y = (c + 3u) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    uint4 u = uint4(r.zyxw * float4(100.0f, 10.0f, 1.0f, 1000.0f));
    int4 i = int4(q.wzyx * float4(1000.0f, 100.0f, 10.0f, 1.0f));
    o[0] = u.x + u.y + u.z + u.w;
    o[1] = uint(i.x + i.y + i.z + i.w);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint x = (c + 3u) & 3u; uint y = (2u * c) & 3u;
    float4 r = t2.read(uint2(x, y));
    float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
    int4 i = int4(r.wzyx * 2.5f);
    uint3 u = uint3(q.zyx * 0.5f);
    o[0] = uint(i.x * 1000 + i.y * 100 + i.z * 10 + i.w);
    o[1] = u.x * 100u + u.y * 10u + u.z + (all(r == q) ? 1000u : 0u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint acc = 0u; uint last = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint x = (c + i) & 3u; uint y = (c + 2u * i) & 3u;
        float4 r = t2.read(uint2(x, y));
        float4 q = t2.sample(smp, float2(float(x) + 0.5f, float(y) + 0.5f));
        uint4 rb = as_type<uint4>(r.zyxw);
        uint4 qb = as_type<uint4>(q.zyxw);
        acc += (all(rb == qb) ? uint(r.z) * 10u + uint(q.x) : 0u);
        last = rb.x ^ qb.w;
    }
    o[0] = acc; o[1] = last;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    id<MTLTexture> t[4]; uint32_t px[64]; __fp16 hp[64];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatRGBA16Float : MTLPixelFormatR32Uint width:i < 2 ? 8 : 4 height:i < 2 ? 8 : 4 mipmapped:NO];
        if (i == 3) { D.textureType = MTLTextureType2DArray; D.arrayLength = 3; } D.usage = i == 1 ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 64; i++) px[i] = i * 100 + 7; [t[0] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t[2] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    for (int z = 0; z < 3; z++) { for (int i = 0; i < 16; i++) px[i] = z * 100 + i; [t[3] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 slice:z withBytes:px bytesPerRow:16 bytesPerImage:64]; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256); memset(px, 0, sizeof px); [t[1] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

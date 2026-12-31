// r6fbuf: written by Muse; kernels by Muse
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10133597u,12013665u},{8222718u,21647989u},{4158691u,14020231u},{18231428u,23655579u}}},
{"q02",{{15304196u,11336267u},{13369144u,19071766u},{11243390u,1140785u},{6316844u,21445891u}}},
{"q03",{{4181348u,14329608u},{18269922u,22063516u},{16150914u,4132320u},{11254244u,24441783u}}},
{"q04",{{9275114u,17340959u},{7193748u,25010425u},{5447061u,7143701u},{16376794u,1850095u}}},
{"q05",{{14264264u,20347143u},{12155570u,2413418u},{8297468u,18554291u},{6188774u,618784u}}},
{"q06",{{19271672u,23356517u},{17146706u,5422222u},{15215954u,13156615u},{10315756u,7866113u}}},
{"q07",{{8213275u,763841u},{6245145u,8430595u},{18029821u,24505043u},{16306971u,6638069u}}},
{"q08",{{13768080u,21849788u},{11760717u,14216559u},{7801308u,23855272u},{5793945u,16224219u}}},
{"q09",{{19159415u,6225477u},{16165962u,20028955u},{13123069u,8230603u},{10137808u,22034657u}}},
{"q10",{{8290012u,5546713u},{4232120u,21621001u},{19210906u,25121562u},{15338564u,15661461u}}},
{"q11",{{13221087u,8542449u},{9140689u,24615553u},{8112700u,2515128u},{4271393u,18654766u}}},
{"q12",{{18245018u,11549473u},{14259152u,2024695u},{13399066u,5525385u},{9382746u,21664138u}}},
{"q13",{{7279840u,14559039u},{4296314u,860442u},{17313044u,12766187u},{14329774u,24669382u}}},
{"q14",{{12236194u,17550177u},{8173056u,8022526u},{7080958u,11517245u},{19216550u,2054517u}}},
{"q15",{{17339415u,20556544u},{14353928u,6858695u},{11364537u,18762002u},{8377962u,5065865u}}},
{"q16",{{7683519u,2060945u},{20700261u,15864071u},{17520139u,4000893u},{14536881u,17806195u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct M1 { uchar u; ushort w; uint n; float3 v; half2 h; };
struct M2 { float3 v; uchar u; ushort w; half2 h; uint n; };
struct M3 { packed_float3 p; uchar u; uint n; half2 h; ushort w; };
struct M4 { uchar u; packed_float3 p; ushort w; half2 h; uint n; };
struct M5 { half2 h; uchar u; float3 v; ushort w; };
struct M6 { ushort w; half2 h; packed_float3 p; uchar u; uint n; };
struct M7 { uint n; uchar u; half2 h; float3 v; ushort w; };
struct M8 { uchar u; ushort w; packed_float3 p; half2 h; float3 v; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M1 *srcA = (device M1 *)s;
    device M1 *dstB = (device M1 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M1 x;
    x.u = uchar(uint(a[11 + c * 17u + i * 29u]) + 3u + i * 11u);
    x.w = ushort(b[1 + c * 3u + i * 7u] + uint(a[41 + i * 13u]) * 257u);
    x.n = b[6 + c * 5u + i * 11u] ^ (uint(a[71 + i * 19u]) << 9) ^ (12345u + i * 6789u);
    x.v = float3(float((uint(a[101 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[121 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 1u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[141 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 2u;
    uint dst = (c + 1u) % 2u;
    M1 y = srcA[src];
    y.u = uchar(uint(y.u) + 37u + c * 19u);
    dstB[dst] = y;
    M1 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 5u]) * 6u + uint(s[base + 16u]) * 7u + uint(s[base + 20u]) * 8u + uint(s[base + 24u]) * 9u + uint(s[base + 32u]) * 10u + uint(s[base + 34u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M2 *srcA = (device M2 *)s;
    device M2 *dstB = (device M2 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M2 x;
    x.u = uchar(uint(a[14 + c * 17u + i * 29u]) + 12u + i * 11u);
    x.w = ushort(b[4 + c * 3u + i * 7u] + uint(a[44 + i * 13u]) * 257u);
    x.n = b[9 + c * 5u + i * 11u] ^ (uint(a[74 + i * 19u]) << 9) ^ (49380u + i * 6789u);
    x.v = float3(float((uint(a[104 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[124 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 0u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[144 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 3u;
    uint dst = (c + 1u) % 3u;
    M2 y = srcA[src];
    y.w = ushort(uint(y.w) + 12345u + c * 1000u);
    dstB[dst] = y;
    M2 z = dstB[dst];
    uint base = 128u + dst * 32u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 4u]) * 4u + uint(s[base + 8u]) * 5u + uint(s[base + 16u]) * 6u + uint(s[base + 18u]) * 7u + uint(s[base + 20u]) * 8u + uint(s[base + 22u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 25u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M3 *srcA = (device M3 *)s;
    device M3 *dstB = (device M3 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M3 x;
    x.u = uchar(uint(a[17 + c * 17u + i * 29u]) + 21u + i * 11u);
    x.w = ushort(b[7 + c * 3u + i * 7u] + uint(a[47 + i * 13u]) * 257u);
    x.n = b[12 + c * 5u + i * 11u] ^ (uint(a[77 + i * 19u]) << 9) ^ (86415u + i * 6789u);
    x.p = packed_float3(float((uint(a[107 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[127 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 3u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[147 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 3u;
    uint dst = (c + 1u) % 3u;
    M3 y = srcA[src];
    y.n = y.n ^ (0x12345678u + c * 0x11111111u);
    dstB[dst] = y;
    M3 z = dstB[dst];
    uint base = 128u + dst * 28u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.p.x * 4.0f) * 1000000u + uint(z.p.y * 4.0f) * 10000u + uint(z.p.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 4u]) * 4u + uint(s[base + 8u]) * 5u + uint(s[base + 12u]) * 6u + uint(s[base + 16u]) * 7u + uint(s[base + 17u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 22u]) * 10u + uint(s[base + 24u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M4 *srcA = (device M4 *)s;
    device M4 *dstB = (device M4 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M4 x;
    x.u = uchar(uint(a[20 + c * 17u + i * 29u]) + 30u + i * 11u);
    x.w = ushort(b[10 + c * 3u + i * 7u] + uint(a[50 + i * 13u]) * 257u);
    x.n = b[15 + c * 5u + i * 11u] ^ (uint(a[80 + i * 19u]) << 9) ^ (123450u + i * 6789u);
    x.p = packed_float3(float((uint(a[110 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[130 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 2u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[150 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 3u;
    uint dst = (c + 1u) % 3u;
    M4 y = srcA[src];
    y.p.y = y.p.y + 2.25f + float(c) * 0.5f;
    dstB[dst] = y;
    M4 z = dstB[dst];
    uint base = 128u + dst * 28u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.p.x * 4.0f) * 1000000u + uint(z.p.y * 4.0f) * 10000u + uint(z.p.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 4u]) * 4u + uint(s[base + 8u]) * 5u + uint(s[base + 12u]) * 6u + uint(s[base + 16u]) * 7u + uint(s[base + 18u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 25u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M5 *srcA = (device M5 *)s;
    device M5 *dstB = (device M5 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M5 x;
    x.u = uchar(uint(a[23 + c * 17u + i * 29u]) + 39u + i * 11u);
    x.w = ushort(b[13 + c * 3u + i * 7u] + uint(a[53 + i * 13u]) * 257u);
    x.v = float3(float((uint(a[113 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[133 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 1u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[153 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 2u;
    uint dst = (c + 1u) % 2u;
    M5 y = srcA[src];
    y.h.x = half(float(y.h.x) + 1.5f + float(c) * 0.25f);
    dstB[dst] = y;
    M5 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + uint(b[3u + c * 7u] & 0xffffu) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 16u]) * 6u + uint(s[base + 20u]) * 7u + uint(s[base + 24u]) * 8u + uint(s[base + 32u]) * 9u + uint(s[base + 33u]) * 10u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M6 *srcA = (device M6 *)s;
    device M6 *dstB = (device M6 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M6 x;
    x.u = uchar(uint(a[26 + c * 17u + i * 29u]) + 48u + i * 11u);
    x.w = ushort(b[16 + c * 3u + i * 7u] + uint(a[56 + i * 13u]) * 257u);
    x.n = b[6 + c * 5u + i * 11u] ^ (uint(a[86 + i * 19u]) << 9) ^ (197520u + i * 6789u);
    x.p = packed_float3(float((uint(a[116 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[136 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 0u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[156 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 3u;
    uint dst = (c + 1u) % 3u;
    M6 y = srcA[src];
    y.p.z = float(c + 3u) * 1.25f;
    dstB[dst] = y;
    M6 z = dstB[dst];
    uint base = 128u + dst * 28u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.p.x * 4.0f) * 1000000u + uint(z.p.y * 4.0f) * 10000u + uint(z.p.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 8u]) * 6u + uint(s[base + 12u]) * 7u + uint(s[base + 16u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 25u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M7 *srcA = (device M7 *)s;
    device M7 *dstB = (device M7 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M7 x;
    x.u = uchar(uint(a[29 + c * 17u + i * 29u]) + 57u + i * 11u);
    x.w = ushort(b[19 + c * 3u + i * 7u] + uint(a[59 + i * 13u]) * 257u);
    x.n = b[9 + c * 5u + i * 11u] ^ (uint(a[89 + i * 19u]) << 9) ^ (234555u + i * 6789u);
    x.v = float3(float((uint(a[119 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[139 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 3u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[159 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 2u;
    uint dst = (c + 1u) % 2u;
    M7 y = srcA[src];
    y.h.y = half(3.5f + float(c) * 0.5f);
    dstB[dst] = y;
    M7 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 1u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 6u]) * 6u + uint(s[base + 8u]) * 7u + uint(s[base + 16u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 32u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M8 *srcA = (device M8 *)s;
    device M8 *dstB = (device M8 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M8 x;
    x.u = uchar(uint(a[32 + c * 17u + i * 29u]) + 66u + i * 11u);
    x.w = ushort(b[2 + c * 3u + i * 7u] + uint(a[62 + i * 13u]) * 257u);
    x.p = packed_float3(float((uint(a[112 + i * 7u]) & 15u)) * 0.25f + 0.5f, float(i + 2u) * 0.5f + 1.0f, float(c + i) * 0.75f + 2.0f);
    x.v = float3(float((uint(a[122 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[142 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 2u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[162 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        srcA[i] = x;
    }
    uint src = c % 2u;
    uint dst = (c + 1u) % 2u;
    M8 y = srcA[src];
    y.u = uchar(255u - uint(y.u) + c);
    dstB[dst] = y;
    M8 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + uint(b[3u + c * 7u] & 0xffffu) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f) + uint(z.p.x * 4.0f) * 100000u + uint(z.p.y * 4.0f) * 1000u + uint(z.p.z * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 8u]) * 6u + uint(s[base + 12u]) * 7u + uint(s[base + 16u]) * 8u + uint(s[base + 18u]) * 9u + uint(s[base + 32u]) * 10u + uint(s[base + 36u]) * 11u + uint(s[base + 40u]) * 12u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M1 *srcA = (device M1 *)s;
    device M1 *dstB = (device M1 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M1 x;
    x.u = uchar(uint(a[35 + c * 17u + i * 29u]) + 75u + i * 11u);
    x.w = ushort(b[5 + c * 3u + i * 7u] + uint(a[65 + i * 13u]) * 257u);
    x.n = b[15 + c * 5u + i * 11u] ^ (uint(a[95 + i * 19u]) << 9) ^ (308625u + i * 6789u);
    x.v = float3(float((uint(a[125 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[145 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 1u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[165 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 2u;
    uint dst = (c + 1u) % 2u;
    M1 y = dstB[src];
    y.u = uchar(uint(y.u) + 37u + c * 19u);
    srcA[dst] = y;
    M1 w2 = srcA[dst];
    dstB[dst] = w2;
    M1 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 5u]) * 6u + uint(s[base + 16u]) * 7u + uint(s[base + 20u]) * 8u + uint(s[base + 24u]) * 9u + uint(s[base + 32u]) * 10u + uint(s[base + 34u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M2 *srcA = (device M2 *)s;
    device M2 *dstB = (device M2 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M2 x;
    x.u = uchar(uint(a[38 + c * 17u + i * 29u]) + 84u + i * 11u);
    x.w = ushort(b[8 + c * 3u + i * 7u] + uint(a[68 + i * 13u]) * 257u);
    x.n = b[18 + c * 5u + i * 11u] ^ (uint(a[98 + i * 19u]) << 9) ^ (345660u + i * 6789u);
    x.v = float3(float((uint(a[128 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[148 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 0u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[168 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 3u;
    uint dst = (c + 2u) % 3u;
    M2 y = dstB[src];
    y.w = ushort(uint(y.w) + 12345u + c * 1000u);
    srcA[dst] = y;
    M2 w2 = srcA[dst];
    dstB[dst] = w2;
    M2 z = dstB[dst];
    uint base = 128u + dst * 32u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 4u]) * 4u + uint(s[base + 8u]) * 5u + uint(s[base + 16u]) * 6u + uint(s[base + 18u]) * 7u + uint(s[base + 20u]) * 8u + uint(s[base + 22u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 25u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M3 *srcA = (device M3 *)s;
    device M3 *dstB = (device M3 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M3 x;
    x.u = uchar(uint(a[41 + c * 17u + i * 29u]) + 93u + i * 11u);
    x.w = ushort(b[11 + c * 3u + i * 7u] + uint(a[71 + i * 13u]) * 257u);
    x.n = b[6 + c * 5u + i * 11u] ^ (uint(a[101 + i * 19u]) << 9) ^ (382695u + i * 6789u);
    x.p = packed_float3(float((uint(a[131 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[151 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 3u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[171 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 3u;
    uint dst = (c + 2u) % 3u;
    M3 y = dstB[src];
    y.n = y.n ^ (0x12345678u + c * 0x11111111u);
    srcA[dst] = y;
    M3 w2 = srcA[dst];
    dstB[dst] = w2;
    M3 z = dstB[dst];
    uint base = 128u + dst * 28u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.p.x * 4.0f) * 1000000u + uint(z.p.y * 4.0f) * 10000u + uint(z.p.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 4u]) * 4u + uint(s[base + 8u]) * 5u + uint(s[base + 12u]) * 6u + uint(s[base + 16u]) * 7u + uint(s[base + 17u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 22u]) * 10u + uint(s[base + 24u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M4 *srcA = (device M4 *)s;
    device M4 *dstB = (device M4 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M4 x;
    x.u = uchar(uint(a[44 + c * 17u + i * 29u]) + 102u + i * 11u);
    x.w = ushort(b[14 + c * 3u + i * 7u] + uint(a[74 + i * 13u]) * 257u);
    x.n = b[9 + c * 5u + i * 11u] ^ (uint(a[104 + i * 19u]) << 9) ^ (419730u + i * 6789u);
    x.p = packed_float3(float((uint(a[134 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[154 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 2u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[174 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 3u;
    uint dst = (c + 2u) % 3u;
    M4 y = dstB[src];
    y.p.y = y.p.y + 2.25f + float(c) * 0.5f;
    srcA[dst] = y;
    M4 w2 = srcA[dst];
    dstB[dst] = w2;
    M4 z = dstB[dst];
    uint base = 128u + dst * 28u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.p.x * 4.0f) * 1000000u + uint(z.p.y * 4.0f) * 10000u + uint(z.p.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 4u]) * 4u + uint(s[base + 8u]) * 5u + uint(s[base + 12u]) * 6u + uint(s[base + 16u]) * 7u + uint(s[base + 18u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 25u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M5 *srcA = (device M5 *)s;
    device M5 *dstB = (device M5 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M5 x;
    x.u = uchar(uint(a[47 + c * 17u + i * 29u]) + 111u + i * 11u);
    x.w = ushort(b[17 + c * 3u + i * 7u] + uint(a[77 + i * 13u]) * 257u);
    x.v = float3(float((uint(a[137 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[157 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 1u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[177 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 2u;
    uint dst = (c + 1u) % 2u;
    M5 y = dstB[src];
    y.h.x = half(float(y.h.x) + 1.5f + float(c) * 0.25f);
    srcA[dst] = y;
    M5 w2 = srcA[dst];
    dstB[dst] = w2;
    M5 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + uint(b[3u + c * 7u] & 0xffffu) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 16u]) * 6u + uint(s[base + 20u]) * 7u + uint(s[base + 24u]) * 8u + uint(s[base + 32u]) * 9u + uint(s[base + 33u]) * 10u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M6 *srcA = (device M6 *)s;
    device M6 *dstB = (device M6 *)(s + 128);
    for (uint i = 0u; i < 3u; i++) {
    M6 x;
    x.u = uchar(uint(a[50 + c * 17u + i * 29u]) + 120u + i * 11u);
    x.w = ushort(b[0 + c * 3u + i * 7u] + uint(a[80 + i * 13u]) * 257u);
    x.n = b[15 + c * 5u + i * 11u] ^ (uint(a[110 + i * 19u]) << 9) ^ (493800u + i * 6789u);
    x.p = packed_float3(float((uint(a[140 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[160 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 0u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[180 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 3u;
    uint dst = (c + 2u) % 3u;
    M6 y = dstB[src];
    y.p.z = float(c + 3u) * 1.25f;
    srcA[dst] = y;
    M6 w2 = srcA[dst];
    dstB[dst] = w2;
    M6 z = dstB[dst];
    uint base = 128u + dst * 28u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.p.x * 4.0f) * 1000000u + uint(z.p.y * 4.0f) * 10000u + uint(z.p.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 8u]) * 6u + uint(s[base + 12u]) * 7u + uint(s[base + 16u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 25u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M7 *srcA = (device M7 *)s;
    device M7 *dstB = (device M7 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M7 x;
    x.u = uchar(uint(a[53 + c * 17u + i * 29u]) + 129u + i * 11u);
    x.w = ushort(b[3 + c * 3u + i * 7u] + uint(a[83 + i * 13u]) * 257u);
    x.n = b[18 + c * 5u + i * 11u] ^ (uint(a[113 + i * 19u]) << 9) ^ (530835u + i * 6789u);
    x.v = float3(float((uint(a[143 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[163 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 3u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[183 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 2u;
    uint dst = (c + 1u) % 2u;
    M7 y = dstB[src];
    y.h.y = half(3.5f + float(c) * 0.5f);
    srcA[dst] = y;
    M7 w2 = srcA[dst];
    dstB[dst] = w2;
    M7 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + (z.n & 0xffffu) + (z.n >> 16) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 1u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 6u]) * 6u + uint(s[base + 8u]) * 7u + uint(s[base + 16u]) * 8u + uint(s[base + 20u]) * 9u + uint(s[base + 24u]) * 10u + uint(s[base + 32u]) * 11u + uint(z.u) * 100000u + uint(z.w);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M8 *srcA = (device M8 *)s;
    device M8 *dstB = (device M8 *)(s + 128);
    for (uint i = 0u; i < 2u; i++) {
    M8 x;
    x.u = uchar(uint(a[56 + c * 17u + i * 29u]) + 138u + i * 11u);
    x.w = ushort(b[6 + c * 3u + i * 7u] + uint(a[86 + i * 13u]) * 257u);
    x.p = packed_float3(float((uint(a[136 + i * 7u]) & 15u)) * 0.25f + 0.5f, float(i + 1u) * 0.5f + 1.0f, float(c + i) * 0.75f + 2.0f);
    x.v = float3(float((uint(a[146 + c * 11u + i * 23u]) & 15u)) * 0.25f + 1.0f, float((uint(a[166 + i * 17u]) & 7u)) * 0.5f + 0.25f, float(c * 2u + i + 2u) * 0.75f + 1.5f);
    x.h = half2(half(float((uint(a[186 + i * 31u]) & 7u)) * 0.5f + 0.25f), half(float(c + i + 1u) * 0.25f + 1.0f));
        dstB[i] = x;
    }
    uint src = (c * 2u + 1u) % 2u;
    uint dst = (c + 1u) % 2u;
    M8 y = dstB[src];
    y.u = uchar(255u - uint(y.u) + c);
    srcA[dst] = y;
    M8 w2 = srcA[dst];
    dstB[dst] = w2;
    M8 z = dstB[dst];
    uint base = 128u + dst * 48u;
    o[0] = uint(z.u) + uint(z.w) * 3u + uint(b[3u + c * 7u] & 0xffffu) + uint(z.v.x * 4.0f) * 1000000u + uint(z.v.y * 4.0f) * 10000u + uint(z.v.z * 4.0f) * 100u + uint(float(z.h.x) * 4.0f) * 10u + uint(float(z.h.y) * 4.0f) + uint(z.p.x * 4.0f) * 100000u + uint(z.p.y * 4.0f) * 1000u + uint(z.p.z * 4.0f);
    o[1] = uint(s[base + 0u]) * 3u + uint(s[base + 2u]) * 4u + uint(s[base + 4u]) * 5u + uint(s[base + 8u]) * 6u + uint(s[base + 12u]) * 7u + uint(s[base + 16u]) * 8u + uint(s[base + 18u]) * 9u + uint(s[base + 32u]) * 10u + uint(s[base + 36u]) * 11u + uint(s[base + 40u]) * 12u + uint(z.u) * 100000u + uint(z.w);
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

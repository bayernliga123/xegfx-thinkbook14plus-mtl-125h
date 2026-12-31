// mwabuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{23773u,34969u},{26967u,13108u},{26593u,61185u},{26389u,65555u}}},
{"q02",{{897u,16017u},{621u,11058u},{651u,9035u},{735u,12012u}}},
{"q03",{{24u,61u},{4124u,7001u},{1438u,45u},{3896u,3036u}}},
{"q04",{{21213u,539u},{30418u,1277u},{16135u,545u},{7000u,21u}}},
{"q05",{{1618u,7111u},{1381u,3105u},{2168u,7111u},{2919u,3114u}}},
{"q06",{{1994u,10212u},{2748u,10209u},{2511u,10207u},{3110u,10201u}}},
{"q07",{{7508u,1579u},{7870u,2108u},{6154u,973u},{7855u,1176u}}},
{"q08",{{1865u,1113u},{1565u,1090u},{954u,67u},{1213u,1044u}}},
{"q09",{{5951u,69u},{5584u,69u},{4409u,5u},{5490u,261u}}},
{"q10",{{1039735u,47u},{935259u,47u},{919867u,47u},{917631u,47u}}},
{"q11",{{16192u,1422u},{15064u,622u},{5948u,23u},{4384u,609u}}},
{"q12",{{4929u,1013u},{4900u,7u},{660u,3015u},{898u,6019u}}},
{"q13",{{11569u,11731u},{11575u,2339u},{11581u,11783u},{11587u,13089u}}},
{"q14",{{190u,5008u},{730u,6019u},{730u,6020u},{460u,5111u}}},
{"q15",{{2420u,117u},{2675u,9108u},{3700u,17u},{2734u,9009u}}},
{"q16",{{3754u,1009u},{4146u,11018u},{1460u,27u},{1451u,1004u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct FlagU { bool f; uchar v; uint tag; };
struct UFlag { uchar v; bool f; uint tag; };
struct Flags { bool f[8]; uchar v[8]; uint tag; };
struct MixArr { bool f[5]; uchar v[3]; bool g; uint tag; };
struct Nest { uchar head; bool mid; uchar tail; bool last; };
struct Outer { uint head; Nest inr; bool ok; uchar tail; };
struct TwoArr { uchar v[6]; bool f[6]; uint tag; };
struct BoolOnly { bool a; bool b; bool c; bool d; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    FlagU arr[8];
    for (uint i = 0u; i < 8u; i++) {
        arr[i].v = a[10u + c * 13u + i * 7u];
        arr[i].f = (uint(arr[i].v) & 3u) < (c + 1u);
        arr[i].tag = b[i + c] + i;
        s[i] = uchar(arr[i].f ? 1u : 0u);
        s[16u + i] = arr[i].v;
    }
    uint sum = 0u; uint pack = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += select(uint(s[16u + i]), arr[i].tag & 255u, s[i] != 0u) * (i + 1u);
        pack |= uint(s[i]) << i;
    }
    o[0] = sum + b[20u + c]; o[1] = pack * 257u + uint(s[3u]) * 17u + c;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    UFlag arr[6];
    for (uint i = 0u; i < 6u; i++) {
        arr[i].v = a[30u + c * 11u + i * 9u];
        arr[i].f = uint(arr[i].v) > (90u + c * 40u);
        arr[i].tag = b[10u + i * 3u + c];
        s[2u * i] = arr[i].v;
        s[2u * i + 1u] = uchar(arr[i].f ? 1u : 0u);
    }
    uint sum = 0u; uint cnt = 0u;
    for (uint i = 0u; i < 6u; i++) {
        bool back = s[2u * i + 1u] != 0u;
        sum += select(7u + i, uint(s[2u * i]) + 100u, back);
        cnt += uint(s[2u * i + 1u]) * (i + 3u);
    }
    o[0] = sum; o[1] = cnt * 1000u + (arr[2].tag & 63u) + c;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Flags g;
    for (uint i = 0u; i < 8u; i++) {
        g.v[i] = a[50u + c * 7u + i * 5u];
        g.f[i] = (uint(g.v[i]) % 5u) <= c;
        s[i] = uchar(g.f[i] ? 1u : 0u);
    }
    g.tag = b[5u + c];
    bool4 lo = bool4(g.f[0], g.f[1], g.f[2], g.f[3]);
    bool4 hi = bool4(g.f[4], g.f[5], g.f[6], g.f[7]);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += uint(s[i]) * uint(g.v[i]);
    o[0] = sum + select(11u, 1000u, any(lo)) + select(13u, 2000u, all(hi));
    o[1] = select(17u, 3000u, any(hi)) + select(19u, 4000u, all(lo)) + (g.tag & 31u);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint2 x = uint2(uint(a[20u + c * 17u]), uint(a[80u + c * 9u]));
    uint2 y = uint2(100u + c * 30u, 180u - c * 20u);
    bool2 lt = x < y;
    bool2 eq = x == uint2(122u, 45u + c);
    bool2 both = lt & !eq;
    uint2 picked = select(uint2(1000u, 2000u), x + uint2(10u, 20u), both);
    s[0] = uchar(lt.x ? 1u : 0u); s[1] = uchar(lt.y ? 1u : 0u);
    s[2] = uchar(both.x ? 1u : 0u); s[3] = uchar(both.y ? 1u : 0u);
    o[0] = picked.x + picked.y * 3u + uint(s[0]) * 10000u + uint(s[3]) * 20000u;
    o[1] = select(5u, 500u, any(lt)) + select(7u, 700u, all(both)) + uint(s[1]) * 31u + uint(s[2]) * 37u + (b[c] & 15u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint3 x = uint3(uint(a[15u + c * 21u]), uint(a[60u + c * 13u]), uint(a[120u + c * 7u]));
    uint3 y = uint3(80u + c * 25u, 150u, 60u + c * 50u);
    bool3 ge = x >= y;
    bool3 ne = x != y;
    bool3 m = ge | (ne & bool3(c == 1u, c == 2u, c == 3u));
    uint3 picked = select(uint3(1u, 2u, 3u), x, m);
    s[0] = uchar(m.x ? 1u : 0u); s[1] = uchar(m.y ? 1u : 0u); s[2] = uchar(m.z ? 1u : 0u);
    o[0] = picked.x + picked.y * 5u + picked.z * 9u;
    o[1] = uint(s[0]) + uint(s[1]) * 10u + uint(s[2]) * 100u + select(3u, 3000u, any(ge)) + select(4u, 4000u, all(m));
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 x = uint4(uint(a[5u + c * 31u]), uint(a[45u + c * 19u]), uint(a[95u + c * 11u]), uint(a[160u + c * 5u]));
    uint4 y = uint4(50u + c * 40u, 200u - c * 30u, 90u, 120u + c * 20u);
    bool4 lt = x < y;
    bool4 gt = x > y;
    bool4 m = lt ^ gt;
    uint4 picked = select(y, x + uint4(1u, 2u, 3u, 4u), lt);
    s[0] = uchar(lt.x ? 1u : 0u); s[1] = uchar(lt.y ? 1u : 0u);
    s[2] = uchar(lt.z ? 1u : 0u); s[3] = uchar(lt.w ? 1u : 0u);
    o[0] = picked.x + picked.y * 3u + picked.z * 7u + picked.w * 11u;
    o[1] = uint(s[0]) + uint(s[1]) * 2u + uint(s[2]) * 4u + uint(s[3]) * 8u
         + select(100u, 10000u, any(m)) + select(200u, 20000u, all(lt)) + (b[30u + c] & 7u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    MixArr arr[4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 5u; j++) arr[i].f[j] = uint(a[20u + c * 23u + i * 17u + j * 3u]) > (70u + j * 30u);
        for (uint j = 0u; j < 3u; j++) arr[i].v[j] = a[100u + i * 11u + j * 7u + c];
        arr[i].g = arr[i].f[0] & arr[i].f[4];
        arr[i].tag = b[i * 9u + c];
        for (uint j = 0u; j < 5u; j++) s[i * 8u + j] = uchar(arr[i].f[j] ? 1u : 0u);
        s[i * 8u + 5u] = uchar(arr[i].g ? 1u : 0u);
        s[i * 8u + 6u] = arr[i].v[1];
    }
    uint sum = 0u; uint cnt = 0u;
    for (uint i = 0u; i < 4u; i++) for (uint j = 0u; j < 6u; j++) {
        cnt += uint(s[i * 8u + j]) * (i * 6u + j + 1u);
        sum += select(uint(arr[i].v[j % 3u]), 500u + j, s[i * 8u + j] != 0u);
    }
    o[0] = sum; o[1] = cnt * 10u + uint(s[6u]) + (arr[3].tag & 15u);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer arr[5];
    for (uint i = 0u; i < 5u; i++) {
        arr[i].head = b[i * 7u + c];
        arr[i].inr.head = a[40u + i * 13u + c * 3u];
        arr[i].inr.mid = (uint(arr[i].inr.head) & 7u) > c + 1u;
        arr[i].inr.tail = a[90u + i * 9u + c];
        arr[i].inr.last = uint(arr[i].inr.tail) < 128u;
        arr[i].ok = arr[i].inr.mid | arr[i].inr.last;
        arr[i].tail = uchar(uint(arr[i].inr.head) + uint(arr[i].inr.tail));
        s[i * 4u] = uchar(arr[i].inr.mid ? 1u : 0u);
        s[i * 4u + 1u] = uchar(arr[i].inr.last ? 1u : 0u);
        s[i * 4u + 2u] = uchar(arr[i].ok ? 1u : 0u);
        s[i * 4u + 3u] = arr[i].tail;
    }
    uint sum = 0u;
    for (uint i = 0u; i < 5u; i++)
        sum += (uint(s[i * 4u]) * 100u + uint(s[i * 4u + 1u]) * 10u + uint(s[i * 4u + 2u])) * (i + 1u)
             + select(9u, uint(s[i * 4u + 3u]), arr[i].ok);
    o[0] = sum; o[1] = (arr[4].head & 255u) + uint(s[18u]) * 1000u + c;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TwoArr g;
    for (uint i = 0u; i < 6u; i++) {
        g.v[i] = a[25u + c * 29u + i * 8u];
        g.f[i] = (uint(g.v[i]) % 3u) == (c % 3u);
    }
    g.tag = b[40u + c];
    device TwoArr *p = (device TwoArr *)s;
    p[0] = g;
    uint sum = 0u; uint pack = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += uint(s[i]) * (i + 2u) + uint(s[6u + i]) * 1000u;
        pack |= uint(s[6u + i]) << (i * 2u);
    }
    o[0] = sum + (p[0].tag & 63u);
    o[1] = pack + select(1u, 10000u, p[0].f[2]) + uint(s[8u]) * 7u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool f[16];
    for (uint i = 0u; i < 16u; i++) {
        f[i] = uint(a[10u + i * 11u + c * 5u]) > (40u + i * 10u);
        s[32u + i] = uchar(f[i] ? 1u : 0u);
    }
    bool4 v0 = bool4(f[0], f[1], f[2], f[3]);
    bool4 v1 = bool4(f[4], f[5], f[6], f[7]);
    bool4 v2 = bool4(f[8], f[9], f[10], f[11]);
    bool4 v3 = bool4(f[12], f[13], f[14], f[15]);
    uint cnt = 0u; uint pack = 0u;
    for (uint i = 0u; i < 16u; i++) { cnt += uint(s[32u + i]); pack |= uint(s[32u + i]) << i; }
    o[0] = pack + cnt * 100000u;
    o[1] = select(1u, 10u, any(v0)) + select(2u, 20u, all(v1)) + select(3u, 30u, any(v2)) + select(4u, 40u, all(v3)) + (b[50u + c] & 3u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar v[12]; bool f[12];
    for (uint i = 0u; i < 12u; i++) {
        v[i] = a[35u + i * 6u + c * 17u];
        f[i] = (uint(v[i]) & 15u) >= (5u + c * 3u);
        s[i] = uchar(f[i] ? 1u : 0u);
        s[64u + i] = v[i];
    }
    uint sum = 0u;
    for (uint i = 0u; i < 12u; i++)
        sum += select(uint(s[64u + i]) / 2u, uint(s[64u + i]) * 2u + uint(s[i]), s[i] != 0u) * (i + 1u);
    bool3 t = bool3(f[0], f[5], f[11]);
    o[0] = sum; o[1] = select(6u, 600u, any(t)) + select(8u, 800u, all(t)) + uint(s[11u]) * 13u + (b[15u + c] & 9u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 x = uint4(uint(a[70u + c * 3u]), uint(a[71u + c * 3u]), uint(a[72u + c * 3u]), uint(a[73u + c * 3u]));
    bool4 m = (x & uint4(15u, 31u, 63u, 127u)) > uint4(5u + c, 10u, 20u, 40u);
    uint4 picked = select(uint4(100u, 200u, 300u, 400u), x, m);
    bool2 lo = bool2(m.x, m.y);
    bool2 hi = bool2(m.z, m.w);
    bool4 both = bool4(lo, hi);
    s[0] = uchar(m.x ? 1u : 0u); s[1] = uchar(m.y ? 1u : 0u);
    s[2] = uchar(m.z ? 1u : 0u); s[3] = uchar(m.w ? 1u : 0u);
    o[0] = picked.x + picked.y * 2u + picked.z * 4u + picked.w * 8u;
    o[1] = select(1u, 1000u, any(lo)) + select(2u, 2000u, all(hi)) + select(3u, 3000u, all(both))
         + uint(s[0]) * 7u + uint(s[3]) * 11u + (b[25u + c] & 5u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    FlagU g;
    g.v = a[55u + c * 37u];
    g.f = uint(g.v) > 100u;
    g.tag = b[33u + c];
    device FlagU *p = (device FlagU *)s;
    p[0] = g;
    UFlag h;
    h.v = a[150u + c * 19u];
    h.f = uint(h.v) < 90u + c * 30u;
    h.tag = b[44u + c];
    device UFlag *q = (device UFlag *)(s + 16);
    q[0] = h;
    o[0] = uint(s[0]) * 10000u + uint(s[1]) * 10u + (p[0].tag & 255u);
    o[1] = uint(s[16u]) * 10u + uint(s[17u]) * 10000u + (q[0].tag & 255u) + select(1u, 500u, p[0].f) + select(2u, 700u, q[0].f);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool2 p = bool2(uint(a[18u + c * 37u]) > 120u, uint(a[88u + c * 29u]) < 60u + c * 40u);
    bool3 q = bool3(p, uint(a[130u + c * 17u]) > 200u - c * 30u);
    bool4 r = bool4(q, p.x & p.y);
    uint4 picked = select(uint4(10u, 20u, 30u, 40u), uint4(100u, 200u, 300u, 400u), r);
    s[0] = uchar(r.x ? 1u : 0u); s[1] = uchar(r.y ? 1u : 0u);
    s[2] = uchar(r.z ? 1u : 0u); s[3] = uchar(r.w ? 1u : 0u);
    o[0] = picked.x + picked.y + picked.z + picked.w;
    o[1] = uint(s[0]) + uint(s[1]) * 10u + uint(s[2]) * 100u + uint(s[3]) * 1000u
         + select(5u, 5000u, any(p)) + select(6u, 6000u, all(q)) + (b[8u + c] & 3u) + c;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 x = uint4(uint(a[12u + c * 43u]), uint(a[52u + c * 29u]), uint(a[102u + c * 17u]), uint(a[172u + c * 7u]));
    uint4 y = uint4(90u, 90u + c * 45u, 180u - c * 35u, 40u + c * 60u);
    bool4 m = (x <= y) & (x != uint4(87u, 12u, 200u, 33u));
    bool4 n = (x > y) | bool4(c == 0u, c == 1u, c == 2u, c == 3u);
    bool4 both = m & n;
    uint4 picked = select(y, x, both);
    s[0] = uchar(m.x ? 1u : 0u); s[1] = uchar(n.y ? 1u : 0u);
    s[2] = uchar(both.z ? 1u : 0u); s[3] = uchar(both.w ? 1u : 0u);
    o[0] = picked.x * 3u + picked.y * 5u + picked.z * 7u + picked.w * 11u;
    o[1] = uint(s[0]) * 1000u + uint(s[1]) * 100u + uint(s[2]) * 10u + uint(s[3])
         + select(9u, 9000u, any(both)) + select(8u, 8000u, all(m));
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    BoolOnly arr[6];
    for (uint i = 0u; i < 6u; i++) {
        arr[i].a = uint(a[28u + i * 14u + c * 9u]) > 80u;
        arr[i].b = uint(a[38u + i * 14u + c * 9u]) < 170u;
        arr[i].c = (uint(a[48u + i * 14u + c * 9u]) & 7u) > c;
        arr[i].d = arr[i].a & arr[i].b;
        s[i * 4u] = uchar(arr[i].a ? 1u : 0u);
        s[i * 4u + 1u] = uchar(arr[i].b ? 1u : 0u);
        s[i * 4u + 2u] = uchar(arr[i].c ? 1u : 0u);
        s[i * 4u + 3u] = uchar(arr[i].d ? 1u : 0u);
    }
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        bool4 r = bool4(arr[i].a, arr[i].b, arr[i].c, arr[i].d);
        sum += select(10u + i, 1000u + i * 100u, all(r)) + select(20u + i, 200u + i * 10u, any(r));
        sum += uint(s[i * 4u]) + uint(s[i * 4u + 1u]) * 2u + uint(s[i * 4u + 2u]) * 4u + uint(s[i * 4u + 3u]) * 8u;
    }
    o[0] = sum; o[1] = uint(s[23u]) * 10000u + uint(s[20u]) * 1000u + (b[55u + c] & 31u) + c;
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

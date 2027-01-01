// r19ffrag: written by Muse; kernels by Muse
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{61943u,164741u},{75226u,256365u},{90210u,228128u},{80977u,258192u}}},
{"q02",{{80817u,321054u},{90614u,281210u},{112220u,344391u},{103912u,271436u}}},
{"q03",{{100386u,446190u},{133860u,581127u},{142165u,530667u},{141428u,589317u}}},
{"q04",{{127908u,273964u},{145312u,287054u},{173297u,346521u},{133780u,335232u}}},
{"q05",{{80596u,224476u},{98183u,309894u},{118449u,279179u},{100458u,242805u}}},
{"q06",{{95402u,370406u},{136227u,503582u},{173253u,546215u},{146402u,415324u}}},
{"q07",{{124527u,576507u},{148672u,667757u},{170680u,712468u},{144567u,487614u}}},
{"q08",{{144205u,307644u},{181534u,370348u},{230334u,541049u},{164648u,297946u}}},
{"q09",{{179038u,570734u},{267556u,734365u},{287343u,833001u},{240340u,626187u}}},
{"q10",{{101606u,397508u},{136249u,436560u},{166243u,607285u},{147588u,440950u}}},
{"q11",{{130823u,602433u},{174812u,794979u},{231744u,976114u},{145407u,534152u}}},
{"q12",{{149625u,376152u},{230826u,535524u},{274128u,580217u},{230702u,433894u}}},
{"q13",{{196070u,572356u},{259880u,781387u},{304923u,818139u},{240288u,652729u}}},
{"q14",{{228008u,849802u},{333864u,1216598u},{392237u,1444371u},{306420u,1032328u}}},
{"q15",{{119424u,529432u},{209835u,928558u},{232557u,977995u},{193038u,713283u}}},
{"q16",{{170126u,371680u},{196101u,465912u},{294959u,562549u},{218792u,484244u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; uint f0 [[flat]]; int2 f1 [[flat]]; uint3 f2 [[flat]]; ushort4 f3 [[flat]]; uint f4 [[flat]]; int2 f5 [[flat]]; uint3 f6 [[flat]]; ushort4 f7 [[flat]]; uint f8 [[flat]]; int2 f9 [[flat]]; uint3 f10 [[flat]]; ushort4 f11 [[flat]]; uint sel [[flat]]; };
struct Out2 { uint4 c0 [[color(0)]]; uint4 c1 [[color(1)]]; };
struct Out3 { uint4 c0 [[color(0)]]; uint4 c1 [[color(1)]]; uint4 c2 [[color(2)]]; };
struct Out2D { uint4 c0 [[color(0)]]; uint4 c1 [[color(1)]]; float dep [[depth(any)]]; };
struct Out3D { uint4 c0 [[color(0)]]; uint4 c1 [[color(1)]]; uint4 c2 [[color(2)]]; float dep [[depth(any)]]; };
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); o.f0 = 100u + c * 17u; o.f1 = int2(3 + int(c) * 2, 20 - int(c)); o.f2 = uint3(5u + c, 9u + c * 3u, 13u); o.f3 = ushort4(ushort(1000u + c * 100u), ushort(2000u), ushort(3000u + c), ushort(4000u)); o.f4 = 200u + c * 29u; o.f5 = int2(-3 + int(c), 7 + int(c) * 5); o.f6 = uint3(11u, 17u + c * 7u, 23u + c); o.f7 = ushort4(ushort(500u), ushort(1500u + c * 10u), ushort(2500u), ushort(3500u + c * 100u)); o.f8 = 300u + c * 41u; o.f9 = int2(9 - int(c) * 2, -5 + int(c) * 3); o.f10 = uint3(31u + c * 2u, 37u, 41u + c * 11u); o.f11 = ushort4(ushort(700u + c), ushort(1700u), ushort(2700u + c * 20u), ushort(3700u)); o.sel = c; return o; }
uint flat_total(thread const VOut &in, uint seed) {
    uint4 w3 = uint4(in.f3);
    uint4 w7 = uint4(in.f7);
    uint4 w11 = uint4(in.f11);
    uint t = in.id * (seed + 3u) + in.f0 * 2u + in.f4 * 3u + in.f8 * 5u;
    t += uint(in.f1.x + 40) * 7u + uint(in.f1.y + 40) * 11u;
    t += uint(in.f5.x + 40) * 13u + uint(in.f5.y + 40) * 17u;
    t += uint(in.f9.x + 40) * 19u + uint(in.f9.y + 40) * 23u;
    t += in.f2.x * 29u + in.f2.y * 31u + in.f2.z * 37u;
    t += in.f6.x * 41u + in.f6.y * 43u + in.f6.z * 47u;
    t += in.f10.x * 53u + in.f10.y * 59u + in.f10.z * 61u;
    t += (w3.x + w3.y * 2u + w3.z * 3u + w3.w * 5u) / 10u;
    t += (w7.x * 7u + w7.y + w7.z * 11u + w7.w * 13u) / 10u;
    t += (w11.x * 17u + w11.y * 19u + w11.z + w11.w * 23u) / 10u;
    t += in.sel * (seed * 101u + 1000u);
    return t;
}
uint sample_total(float2 uv, uint seed) {
    float2 pts[4] = {float2(0.25f, 0.75f), float2(0.75f, 0.25f), float2(0.125f, 0.375f), float2(0.625f, 0.875f)};
    uint t = uint(round(uv.x * 4.0f)) * (seed + 2u) + uint(round(uv.y * 4.0f)) * (seed + 5u);
    for (uint k = 0u; k < 4u; k++) {
        float dx = pts[k].x - 0.5f;
        float dy = pts[k].y - 0.5f;
        uint qx = uint(round((dx + 2.0f) * 8.0f));
        uint qy = uint(round((dy + 2.0f) * 8.0f));
        t += qx * (k * 3u + seed + 1u) + qy * (k * 5u + seed + 2u);
        t += uint(round((pts[k].x + pts[k].y) * 8.0f)) * (k + 1u);
    }
    return t;
}
uint pick_val(bool ff, uint sel, device const uchar *a, device const uint *b, uint k, uint seed) {
    device const uchar *pa = a + (ff ? 64u : 16u);
    device const uint *pb = b + (sel & 3u) * 8u;
    uint idx = sel * 17u + k * 29u + seed * 7u + 5u;
    uint av = uint(pa[idx & 127u]);
    uint bv = pb[k & 7u];
    uint chosen = ff ? bv : av * 3u;
    if (sel == 0u) { chosen += bv & 1023u; }
    else if (sel == 1u) { chosen += av * 5u + (bv >> 4u); }
    else if (sel == 2u) { chosen ^= bv & 4095u; chosen += av; }
    else { chosen += (bv % 997u) + av * 7u; }
    return chosen;
}
fragment Out3 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 4u);
    uint samp = sample_total(in.uv, 6u);
    uint acc = 0u;
    for (uint k = 0u; k < 5u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 4u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 1u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 3u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 11u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1137u;
    uint y = (base ^ (acc * 3u)) + samp * 4u + in.id * 51u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    return o;
}
fragment Out2D q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 7u);
    uint samp = sample_total(in.uv, 9u);
    uint acc = 0u;
    for (uint k = 0u; k < 6u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 7u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 2u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 4u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 12u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1274u;
    uint y = (base ^ (acc * 4u)) + samp * 5u + in.id * 52u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.dep = 0.5f;
    return o;
}
fragment Out3D q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 10u);
    uint samp = sample_total(in.uv, 12u);
    uint acc = 0u;
    for (uint k = 0u; k < 7u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 10u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 3u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 5u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 13u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1411u;
    uint y = (base ^ (acc * 5u)) + samp * 3u + in.id * 53u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    o.dep = 0.5f;
    return o;
}
fragment Out2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 13u);
    uint samp = sample_total(in.uv, 15u);
    uint acc = 0u;
    for (uint k = 0u; k < 8u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 13u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 4u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 6u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 14u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1548u;
    uint y = (base ^ (acc * 2u)) + samp * 4u + in.id * 54u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    return o;
}
fragment Out3 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 16u);
    uint samp = sample_total(in.uv, 18u);
    uint acc = 0u;
    for (uint k = 0u; k < 4u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 16u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 5u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 7u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 15u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1685u;
    uint y = (base ^ (acc * 3u)) + samp * 5u + in.id * 55u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    return o;
}
fragment Out2D q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 19u);
    uint samp = sample_total(in.uv, 21u);
    uint acc = 0u;
    for (uint k = 0u; k < 5u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 19u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 6u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 8u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 16u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1822u;
    uint y = (base ^ (acc * 4u)) + samp * 3u + in.id * 56u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.dep = 0.5f;
    return o;
}
fragment Out3D q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 22u);
    uint samp = sample_total(in.uv, 24u);
    uint acc = 0u;
    for (uint k = 0u; k < 6u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 22u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 7u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 9u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 17u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 1959u;
    uint y = (base ^ (acc * 5u)) + samp * 4u + in.id * 57u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    o.dep = 0.5f;
    return o;
}
fragment Out2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 25u);
    uint samp = sample_total(in.uv, 27u);
    uint acc = 0u;
    for (uint k = 0u; k < 7u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 25u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 8u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 10u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 18u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2096u;
    uint y = (base ^ (acc * 2u)) + samp * 5u + in.id * 58u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    return o;
}
fragment Out3 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 28u);
    uint samp = sample_total(in.uv, 30u);
    uint acc = 0u;
    for (uint k = 0u; k < 8u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 28u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 9u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 11u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 19u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2233u;
    uint y = (base ^ (acc * 3u)) + samp * 3u + in.id * 59u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    return o;
}
fragment Out2D q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 31u);
    uint samp = sample_total(in.uv, 33u);
    uint acc = 0u;
    for (uint k = 0u; k < 4u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 31u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 10u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 12u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 20u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2370u;
    uint y = (base ^ (acc * 4u)) + samp * 4u + in.id * 60u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.dep = 0.5f;
    return o;
}
fragment Out3D q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 34u);
    uint samp = sample_total(in.uv, 36u);
    uint acc = 0u;
    for (uint k = 0u; k < 5u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 34u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 11u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 13u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 21u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2507u;
    uint y = (base ^ (acc * 5u)) + samp * 5u + in.id * 61u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    o.dep = 0.5f;
    return o;
}
fragment Out2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 37u);
    uint samp = sample_total(in.uv, 39u);
    uint acc = 0u;
    for (uint k = 0u; k < 6u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 37u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 12u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 14u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 22u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2644u;
    uint y = (base ^ (acc * 2u)) + samp * 3u + in.id * 62u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    return o;
}
fragment Out3 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 40u);
    uint samp = sample_total(in.uv, 42u);
    uint acc = 0u;
    for (uint k = 0u; k < 7u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 40u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 13u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 15u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 23u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2781u;
    uint y = (base ^ (acc * 3u)) + samp * 4u + in.id * 63u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    return o;
}
fragment Out2D q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 43u);
    uint samp = sample_total(in.uv, 45u);
    uint acc = 0u;
    for (uint k = 0u; k < 8u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 43u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 14u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 16u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 24u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 2918u;
    uint y = (base ^ (acc * 4u)) + samp * 5u + in.id * 64u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.dep = 0.5f;
    return o;
}
fragment Out3D q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 46u);
    uint samp = sample_total(in.uv, 48u);
    uint acc = 0u;
    for (uint k = 0u; k < 4u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 46u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 15u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 17u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 25u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 3055u;
    uint y = (base ^ (acc * 5u)) + samp * 3u + in.id * 65u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out3D o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
    o.c2 = uint4(x + y, x ^ samp, acc ^ base, in.sel + 40u);
    o.dep = 0.5f;
    return o;
}
fragment Out2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]], bool ff [[front_facing]], uint prim [[primitive_id]]) {
    uint base = flat_total(in, 49u);
    uint samp = sample_total(in.uv, 51u);
    uint acc = 0u;
    for (uint k = 0u; k < 5u; k++) {
        uint pv = pick_val(ff, in.sel, a, b, k, 49u);
        float4 tv = t.read(uint2((in.sel + k) & 3u, (k + c + 1u) & 3u));
        acc += pv * (k + 16u) + uint(round(tv.x * 4.0f)) * 3u + uint(round(tv.y * 4.0f)) * 5u + uint(round(tv.z * 4.0f)) * 18u;
        float2 sp = float2(0.25f + float(k & 1u) * 0.5f, 0.75f - float(k & 1u) * 0.5f);
        acc += uint(round((sp.x + sp.y) * 8.0f)) * (k + 1u);
    }
    uint x = base + acc + samp + uint(round(in.w * 4.0f)) * 26u + uint(round(in.n.x * 4.0f)) * 3u + uint(round(in.n.z * 4.0f)) * 7u + prim * 100000u + c * 3192u;
    uint y = (base ^ (acc * 2u)) + samp * 4u + in.id * 66u + uint(round(in.pos.x * 4.0f)) + uint(round(in.pos.y * 4.0f)) * 10u + (ff ? 777000u : 123000u);
    Out2 o;
    o.c0 = uint4(x, y, x ^ y, base);
    o.c1 = uint4(y + 11u, x + 22u, samp, acc);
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
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        MTLRenderPipelineDescriptor *P = [MTLRenderPipelineDescriptor new]; P.vertexFunction = [l newFunctionWithName:@"vs"]; P.fragmentFunction = [l newFunctionWithName:@(T[k].n)];
        P.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint; P.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:P error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(out.contents, 0xff, 4096);
            MTLRenderPassDescriptor *R = [MTLRenderPassDescriptor renderPassDescriptor]; R.colorAttachments[0].texture = rt; R.colorAttachments[0].loadAction = MTLLoadActionClear; R.colorAttachments[0].clearColor = MTLClearColorMake(77, 88, 0, 0);
            R.colorAttachments[0].storeAction = MTLStoreActionStore; R.depthAttachment.texture = z; R.depthAttachment.loadAction = MTLLoadActionClear; R.depthAttachment.clearDepth = 1; R.depthAttachment.storeAction = MTLStoreActionDontCare;
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:R]; [x setRenderPipelineState:p]; [x setDepthStencilState:ds];
            [x setVertexBytes:&c length:4 atIndex:3]; [x setFragmentBuffer:a offset:0 atIndex:0]; [x setFragmentBuffer:b offset:0 atIndex:1]; [x setFragmentBytes:&c length:4 atIndex:3]; [x setFragmentTexture:t atIndex:0];
            [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [x endEncoding];
            id<MTLBlitCommandEncoder> y = [cb blitCommandEncoder]; [y copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(8,8,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048]; [y endEncoding];
            [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)((char *)out.contents + 256 * 5) + 2 * 2; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

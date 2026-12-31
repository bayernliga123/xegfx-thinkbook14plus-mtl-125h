// vecsel: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{60u,17u},{90u,82u},{90u,196u},{130u,488u}}},
{"q02",{{19u,171u},{39u,180u},{70u,291u},{112u,301u}}},
{"q03",{{6u,270u},{105u,281u},{303u,288u},{600u,297u}}},
{"q04",{{24u,130u},{41u,141u},{76u,248u},{129u,258u}}},
{"q05",{{8019u,1322u},{16211u,1323u},{16211u,1324u},{16211u,1325u}}},
{"q06",{{19015u,367u},{19016u,368u},{19017u,369u},{19018u,370u}}},
{"q07",{{111u,63u},{221u,63u},{333u,64u},{433u,65u}}},
{"q08",{{97u,120u},{97u,121u},{105u,122u},{225u,123u}}},
{"q09",{{1312u,45u},{1312u,45u},{522u,45u},{522u,71u}}},
{"q10",{{280u,311u},{730u,112u},{550u,214u},{820u,114u}}},
{"q11",{{43210u,1030u},{34210u,931u},{34210u,842u},{35110u,753u}}},
{"q12",{{106u,323189u},{100u,223184u},{96u,323181u},{93u,623179u}}},
{"q13",{{490u,1044u},{492u,1046u},{494u,1047u},{496u,1047u}}},
{"q14",{{5752u,1122u},{5652u,922u},{5452u,922u},{5052u,622u}}},
{"q15",{{106046u,6426u},{106019u,106286u},{106028u,306095u},{306064u,603145u}}},
{"q16",{{417547u,1521u},{357040u,731u},{286640u,732u},{136437u,733u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct BoolBox { bool2 a; bool3 b; bool4 d; uint pad; };
struct Choice { bool4 m; int4 v; };

__attribute__((noinline)) static bool4 flip_mask(bool4 m) { return bool4(!m.x, m.y, !m.z, m.w); }
__attribute__((noinline)) static bool3 make_mask3(bool x, bool y, bool z) { return bool3(x, y, z); }
__attribute__((noinline)) static uint count_mask(bool4 m) { return uint(m.x) + uint(m.y) + uint(m.z) + uint(m.w); }

static uint bits2(bool2 m) { return uint(m.x) + uint(m.y) * 2u; }
static uint bits3(bool3 m) { return uint(m.x) + uint(m.y) * 2u + uint(m.z) * 4u; }
static uint bits4(bool4 m) { return uint(m.x) + uint(m.y) * 2u + uint(m.z) * 4u + uint(m.w) * 8u; }
static int isum(int3 v) { return v.x + v.y + v.z; }
static int isum(int4 v) { return v.x + v.y + v.z + v.w; }
static uint usum(uint4 v) { return v.x + v.y + v.z + v.w; }
static int ssum(short2 v) { return int(v.x) + int(v.y); }
static int ssum(short3 v) { return int(v.x) + int(v.y) + int(v.z); }
static int ssum(short4 v) { return int(v.x) + int(v.y) + int(v.z) + int(v.w); }
static uint ucsum(uchar2 v) { return uint(v.x) + uint(v.y); }
static uint ucsum(uchar3 v) { return uint(v.x) + uint(v.y) + uint(v.z); }
static uint ucsum(uchar4 v) { return uint(v.x) + uint(v.y) + uint(v.z) + uint(v.w); }
static float fsum(float2 v) { return v.x + v.y; }
static float fsum(float3 v) { return v.x + v.y + v.z; }
static float fsum(float4 v) { return v.x + v.y + v.z + v.w; }
static float hsum(half2 v) { return float(v.x) + float(v.y); }
static float hsum(half3 v) { return float(v.x) + float(v.y) + float(v.z); }
static float hsum(half4 v) { return float(v.x) + float(v.y) + float(v.z) + float(v.w); }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool2 arr[2];
    arr[0] = bool2(c == 0u, c >= 1u);
    arr[1] = bool2(c < 2u, c == 3u);
    BoolBox box;
    box.a = arr[0];
    box.b = bool3(c > 0u, c > 1u, c > 2u);
    box.d = bool4(c == 0u, c == 1u, c == 2u, c == 3u);
    box.pad = c;
    o[0] = (any(arr[0]) ? 10u : 0u) + (all(arr[0]) ? 20u : 0u) + (any(box.b) ? 30u : 0u) + (all(box.b) ? 40u : 0u) + (any(box.d) ? 50u : 0u) + (all(box.d) ? 60u : 0u);
    o[1] = bits4(box.d) + bits2(arr[1]) * 16u + bits3(box.b) * 64u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 x = int4(10, 20, 30, 40) + int4(int(c));
    int4 chosen = select(int4(1, 2, 3, 4), x, bool4(true, c >= 1u, c >= 2u, c >= 3u));
    uint4 u = select(uint4(5, 6, 7, 8), uint4(50, 60, 70, 80), bool4(c == 0u, c == 1u, c == 2u, c == 3u));
    o[0] = uint(isum(chosen));
    o[1] = usum(u) + select(100u, 200u + c, c >= 2u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short3 chosen = select(short3(1, 2, 3), short3(100, 200, 300), bool3(c > 0u, c > 1u, c > 2u));
    uchar4 u = select(uchar4(10, 20, 30, 40), uchar4(200, 201, 202, 203), bool4(c == 3u, c == 2u, c == 1u, c == 0u));
    o[0] = uint(ssum(chosen));
    o[1] = ucsum(u) + uint(select(uchar(7), uchar(9), c == 1u));
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 f = select(float4(1.5f, 2.5f, 3.5f, 4.5f), float4(10.0f, 20.0f, 30.0f, 40.0f), bool4(c >= 1u, c >= 2u, c >= 3u, false));
    half3 h = select(half3(1, 2, 3), half3(10, 20, 30), bool3(c == 0u, c == 1u, c >= 2u));
    o[0] = uint(fsum(f) * 2.0f);
    o[1] = uint(hsum(h)) + uint(select(half(100), half(200), c >= 2u)) + uint(select(5, 7, c == 1u)) + uint(select(short(10), short(20), c == 3u));
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 v = int4(5, 10, 15, 20);
    bool4 lt = v < v.wzyx;
    bool4 eq = v == int4(5, 11, 15, 21);
    bool4 ge = v.yxwz >= int4(10, 5, 20, 15);
    bool4 m = v < int4(10 + int(c));
    o[0] = bits4(lt) + bits4(eq) * 16u + bits4(ge) * 256u + bits4(m) * 4096u;
    o[1] = count_mask(lt & eq) * 1000u + count_mask(lt | eq) * 100u + count_mask(lt ^ eq) * 10u + count_mask(!lt) + c;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int3 cl = clamp(int3(-10, 5 + int(c), 100), int3(0, 0, 0), int3(10, 10, 10));
    int4 ab = abs(int4(-1, 2, -3, 4));
    uint4 ad = absdiff(uint4(10, 1, 20, 3), uint4(3, 5, 20, 10));
    o[0] = uint(isum(cl)) + uint(isum(ab)) * 100u + usum(ad) * 1000u;
    short3 mn = min(short3(5, 100, -2), short3(7, 50, 0));
    uchar4 mx = max(uchar4(1, 200, 30, 4), uchar4(10, 100, 30, 40));
    short2 cl2 = clamp(short2(-5, 5 + short(c)), short2(0, 0), short2(10, 10));
    short3 ab2 = abs(short3(-4, 5, -6));
    uchar3 ad2 = absdiff(uchar3(10, 2, 30), uchar3(3, 9, 30));
    o[1] = uint(ssum(mn) + ssum(cl2) + ssum(ab2)) + ucsum(mx) + ucsum(ad2);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 f = float4(-2.5f, 0.0f, 3.5f, float(c) - 1.5f);
    half3 h = half3(-1, 0, 2);
    half3 hsg = sign(h);
    uint stepf = uint(fsum(step(float4(0, 1, 2, 3), float4(float(c)))));
    uint steph = uint(hsum(step(half3(0, 1, 2), half3(half(c)))));
    o[0] = stepf * 100u + steph * 10u + uint(int(fsum(sign(f))) + 2);
    int3 isg = int3(sign(float3(-5, 0, 7)));
    o[1] = uint((isum(isg) + 5) * 10 + (int(sign(float(int(c) - 2))) + 2)) + uint(int(hsg.x) + 1) * 100u + uint(int(hsg.y) + 1) * 10u + uint(int(hsg.z) + 1);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float fourth = (c == 2u) ? as_type<float>(0x7fc00000u) : ((c == 3u) ? as_type<float>(0x7f800000u) : float(c));
    float4 v = float4(as_type<float>(0x7fc00000u), as_type<float>(0x7f800000u), as_type<float>(0xff800000u), fourth);
    half4 h = half4(as_type<half>(ushort(0x7e00)), as_type<half>(ushort(0x7c00)), as_type<half>(ushort(0xfc00)), half(c));
    o[0] = bits4(isnan(v)) + bits4(isinf(v)) * 16u;
    o[1] = count_mask(isnan(h)) * 100u + count_mask(isinf(h)) * 10u + c;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 f = copysign(float4(2, 3, 4, 5), float4(-1, 1, -1, float(c) - 1.5f));
    half3 h = copysign(half3(1.5f, 2.5f, 3.5f), half3(1, -1, (c == 3u) ? half(-1) : half(1)));
    bool3 hb = signbit(h);
    o[0] = bits4(signbit(f)) * 100u + uint(int(fsum(f)) + 20);
    o[1] = uint(int(hsum(h) * 2.0f) + 20) + (hb.x ? 10u : 0u) + (hb.y ? 20u : 0u) + (hb.z ? 40u : 0u);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Choice ch;
    ch.m = flip_mask(bool4(c >= 1u, c >= 2u, c >= 3u, c == 0u));
    ch.v = select(int4(100, 200, 300, 400), int4(10, 20, 30, 40), ch.m);
    bool3 t = make_mask3(c == 0u, c == 1u, c >= 2u);
    o[0] = uint(isum(ch.v));
    o[1] = count_mask(ch.m) * 100u + (any(ch.m) ? 10u : 0u) + (all(ch.m) ? 20u : 0u) + bits3(t);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int w = 30 + int(c);
    int x = 10;
    int y = 40 - 10 * int(c);
    int z = 20;
    int lo;
    int hi;
    lo = select(x, w, w < x); hi = select(w, x, w < x); w = lo; x = hi;
    lo = select(z, y, y < z); hi = select(y, z, y < z); y = lo; z = hi;
    lo = select(y, w, w < y); hi = select(w, y, w < y); w = lo; y = hi;
    lo = select(z, x, x < z); hi = select(x, z, x < z); x = lo; z = hi;
    lo = select(y, x, x < y); hi = select(x, y, x < y); x = lo; y = hi;
    o[0] = uint(w + x * 10 + y * 100 + z * 1000);
    o[1] = uint((w + x + y + z) * 10 + (z - w));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 num = int4(100, -100, 77, -77);
    int4 den = int4(7, 7, 3 + int(c), 4);
    int4 dv = num / den;
    int4 md = num % den;
    uint4 un = uint4(100, 1000, 255, 64u + c);
    uint4 ud = uint4(9, 7, 16, 3u + c);
    uint4 uq = un / ud;
    uint4 ur = un % ud;
    o[0] = uint(isum(dv) + 100);
    o[1] = uint(isum(md) + 2) * 100000u + usum(ur) * 1000u + usum(uq);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short4 sv = short4(10, -20, 30, -40);
    short2 s2 = min(sv.xy, sv.zw);
    uchar3 u = max(uchar3(5, 250, 30), uchar3(50, 20, 30).zyx);
    int4 base = int4(-5, 15, 25, 5 + int(c));
    int3 cl = clamp(base.yzw, int3(0, 0, 0), int3(10, 20, 10));
    uchar2 cu = clamp(uchar2(200, 5 + uchar(c)), uchar2(0, 0), uchar2(100, 10));
    o[0] = ucsum(u) + uint(isum(cl)) + uint(ssum(s2) + 50) + ucsum(cu);
    float2 f = max(float2(-1.5f, 2.5f), float2(0.5f, 2.0f));
    half4 h = min(half4(5, 1, 9, 2), half4(3, 7, 9, 0).wzyx);
    float3 cf = clamp(float3(-2.0f, 0.5f + float(c), 9.0f), float3(0, 0, 0), float3(1, 2, 3));
    float2 ab = abs(float2(-3, 4));
    o[1] = uint(fsum(f) * 10.0f) + uint(hsum(h)) * 100u + uint(fsum(cf) * 2.0f) + uint(fsum(ab));
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 f = float4(1.5f, 2.5f, 3.5f, 4.5f);
    bool4 m = f <= float4(1.5f, 2.0f, 4.0f, 4.0f);
    half3 h = half3(0.5f, 1.5f, 2.5f);
    bool3 hm = h > half3(half(c));
    uchar4 u = uchar4(a[0], a[1], a[2], a[3]);
    bool4 um = u < uchar4(10, 10, 20, 20);
    short2 sv = short2(-5, 5);
    bool2 sm = sv != short2(-5, short(c));
    o[0] = bits4(m) * 1000u + bits3(hm) * 100u + bits4(um) * 10u + bits2(sm);
    o[1] = (any(m) ? 500u : 0u) + (all(m) ? 400u : 0u) + (any(hm) ? 300u : 0u) + (all(hm) ? 200u : 0u) + (any(um) ? 100u : 0u) + (all(um) ? 50u : 0u) + count_mask(m & um) * 10u + count_mask(!m);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool4 m = bool4((c & 1u) != 0u, (c & 2u) != 0u, c == 3u, c == 0u);
    s[0] = uchar(m.x ? 100u : 0u);
    s[1] = uchar(m.y ? 101u : 1u);
    s[2] = uchar(m.z ? 102u : 2u);
    s[3] = uchar(m.w ? 103u : 3u);
    uint scratch = uint(s[0]) + uint(s[1]) + uint(s[2]) + uint(s[3]);
    int4 t = select(int4(1, 2, 3, 4), int4(10, 20, 30, 40), m);
    o[0] = scratch * 1000u + uint(isum(t));
    float2 ft = select(float2(1, 2), float2(10, 20), bool2(c >= 1u, c >= 2u));
    half2 ht = select(half2(1, 2), half2(5, 7), bool2(c == 0u, c == 3u));
    short3 st = select(short3(1, 2, 3), short3(100, 200, 300), bool3(c > 0u, c > 1u, c > 2u));
    uchar2 ut = bool2(c < 2u, c >= 2u) ? uchar2(50, 60) : uchar2(5, 6);
    o[1] = uint(ssum(st)) * 1000u + uint(fsum(ft)) * 100u + uint(hsum(ht)) * 10u + ucsum(ut);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 bv = uint4(b[0], b[1], b[2], b[3]);
    uint4 quot = bv / uint4(10, 100, 1000, 7);
    uint4 rem = bv % uint4(10, 100, 1000, 7);
    uint4 chosen = select(rem, quot, bool4(c >= 1u, c >= 2u, c >= 3u, false));
    short4 sd = short4(100, -100, 77, -77) / short4(7, 7, short(3 + int(c)), 4);
    uchar4 uq = uchar4(100, 255, 64, 200) / uchar4(9, 16, uchar(3u + c), 7);
    uchar4 ur = uchar4(100, 255, 64, 200) % uchar4(9, 16, uchar(3u + c), 7);
    o[0] = usum(chosen) * 10000u + ucsum(uq) * 100u + ucsum(ur) + uint(ssum(sd) + 20);
    float4 v = float4(as_type<float>(0x7fc00000u), as_type<float>(0x7f800000u), -0.0f, float(c) - 1.0f);
    float4 sv = float4(-1.0f, as_type<float>(0x7f800000u), -0.0f, float(c) - 1.0f);
    uint stepcount = uint(fsum(step(float4(0, 0, 0, 0), sv)));
    float4 cl = clamp(float4(-5, 0, 5, float(c) - 2.0f), float4(-1, -1, -1, -1), float4(1, 1, 1, 1));
    int signsum = int(fsum(sign(cl)));
    o[1] = (bits4(isnan(v)) + bits4(isinf(v)) + bits4(signbit(v))) * 100u + stepcount * 10u + uint(signsum + 2);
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

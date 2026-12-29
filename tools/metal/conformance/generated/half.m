// half: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{8112u,120u},{10112u,128u},{12112u,136u},{14112u,144u}}},
{"q02",{{203040u,180u},{415161u,306u},{627282u,432u},{839403u,558u}}},
{"q03",{{10203040u,502575u},{11223344u,502575u},{12243648u,502575u},{13263952u,502575u}}},
{"q04",{{909u,1024u},{916u,1038u},{923u,1052u},{930u,1066u}}},
{"q05",{{112u,38185u},{119u,45192u},{126u,52199u},{133u,59206u}}},
{"q06",{{110510u,74881u},{140510u,67881u},{170510u,60881u},{200510u,53881u}}},
{"q07",{{1025755u,73029327u},{1525755u,73131327u},{2025755u,73233027u},{2525755u,73333027u}}},
{"q08",{{3229629952u,19727534u},{3229630720u,19728533u},{3229631232u,19729532u},{3229631616u,19730531u}}},
{"q09",{{11223044u,352u},{12244044u,504u},{13265044u,676u},{14286044u,868u}}},
{"q10",{{12625u,1130u},{13625u,1430u},{14625u,1730u},{15625u,2030u}}},
{"q11",{{276u,1405u},{316u,1485u},{356u,1555u},{386u,1615u}}},
{"q12",{{16242014u,16242532u},{16242016u,16242516u},{16242018u,16242508u},{16242020u,16242504u}}},
{"q13",{{612u,871u},{292u,940u},{293u,1010u},{293u,1080u}}},
{"q14",{{303642u,216u},{313845u,228u},{324048u,240u},{334251u,252u}}},
{"q15",{{1073216612u,100512023u},{2042101036u,300511924u},{3010985460u,500511825u},{3979869884u,700511726u}}},
{"q16",{{3221241344u,1543517184u},{3221242112u,1543517184u},{3221242624u,1543517184u},{3221243008u,1543517184u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct HalfQuad { half4 v; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HalfQuad q;
    q.v = half4(half(12u + 4u * c), 20.0h, 6.0h, 9.0h);
    half4 w = (q.v + half4(4.0h, -4.0h, 2.0h, 3.0h)) * half4(0.5h, 1.5h, 2.0h, -0.5h) - half4(1.0h, 4.0h, 5.0h, -2.0h);
    w /= half4(1.0h, 2.0h, 1.0h, 2.0h);
    o[0] = uint(w.x) * 1000u + uint(w.y) * 100u + uint(w.z) * 10u + uint(-w.w);
    o[1] = uint((w.x + w.y + w.z - w.w) * 4.0h);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device half *h = reinterpret_cast<device half *>(s);
    for (uint i = 0u; i < 10u; i++) h[i] = half((i + 1u) * 10u + c);
    device packed_half3 *p = reinterpret_cast<device packed_half3 *>(s + 2u + 4u * c);
    half3 v = half3(*p);
    o[0] = uint(v.x) * 10000u + uint(v.y) * 100u + uint(v.z);
    o[1] = uint((v.x + v.y + v.z) * 2.0h);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 f = float4(10.5f + float(c), 20.25f + 2.0f * float(c), 30.75f + 3.0f * float(c), 40.0f + 4.0f * float(c));
    half4 h = half4(f);
    ushort4 u = ushort4(h);
    o[0] = uint(u.x) * 1000000u + uint(u.y) * 10000u + uint(u.z) * 100u + uint(u.w);
    o[1] = uint((h.x - half(u.x)) * 100.0h) * 10000u + uint((h.y - half(u.y)) * 100.0h) * 100u + uint((h.z - half(u.z)) * 100.0h);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    char4 v = char4(as_type<char>(a[20u + c]), as_type<char>(a[30]), as_type<char>(a[5]), as_type<char>(a[40]));
    int4 iv = int4(v);
    o[0] = uint(iv.x + iv.y + iv.z + iv.w + 1000);
    o[1] = uint(iv.x * 2 + iv.y * 3 + iv.z * 5 + iv.w * 7 + 1000);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[c], a[10u + c], a[20u + c], a[32u + c]);
    uint4 u = uint4(v);
    o[0] = (u.x + u.y + u.z + u.w + 2u) / 4u;
    o[1] = ((u.x + u.y + 1u) / 2u) * 1000u + (u.z + u.w + 1u) / 2u;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short2 v = short2(short(b[c] + 1000u), short(-2000));
    short2 w = short2(short(30), short(-40));
    int2 iv = int2(v);
    int2 iw = int2(w);
    o[0] = uint(iv.x * iw.x + iv.y * iw.y);
    o[1] = uint(iv.x * -7 + iv.y * 9 + 100000);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 v = int4(-50 - 10 * int(c), 100 + 50 * int(c), 300 + 100 * int(c), 2000);
    uchar4 u = uchar4(clamp(v, int4(0), int4(255)));
    int4 w = int4(-200, -100 + 10 * int(c), 90 + 20 * int(c), 500);
    char4 ch = char4(clamp(w, int4(-128), int4(127)));
    o[0] = uint(u.x) * 1000000u + uint(u.y) * 10000u + uint(u.z) * 100u + uint(u.w);
    o[1] = uint(int(ch.x) + 200) * 1000000u + uint(int(ch.y) + 200) * 10000u + uint(int(ch.z) + 200) * 100u + uint(int(ch.w) + 200);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half2 h = half2(1.5h + half(c), -2.25h);
    short2 sv = short2(short(-2 - int(c)), short(300));
    uchar4 ub = uchar4(uchar(0), uchar(60), uchar(0), uchar(64));
    half2 h2 = as_type<half2>(ub);
    o[0] = as_type<uint>(h);
    o[1] = uint(as_type<int>(sv)) + uint((h2.x + half(c)) * 1000.0h + h2.y * 100.0h);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half4 v = half4(1.0h, 2.0h, 3.0h, 4.0h);
    v.zx = half2(half(30u + 10u * c), half(11u + c));
    v.yw = half2(half(22u + 2u * c), 44.0h);
    o[0] = uint(v.x) * 1000000u + uint(v.y) * 10000u + uint(v.z) * 100u + uint(v.w);
    o[1] = uint(v.x * v.z + v.y);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half h = 12.5h + half(c);
    float f = float(h) * 2.0f + float(0.25h);
    half h2 = half(f * 0.5f);
    half4 hv = half4(1.5h, 2.5h, 3.5h, 4.5h) + half(c);
    float4 fv = float4(hv) * float4(2.0f, 4.0f, 8.0f, 16.0f);
    o[0] = uint(float(h2) * 1000.0f);
    o[1] = uint((fv.x + fv.y + fv.z + fv.w) * 10.0f);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short4 sv = short4(short(10 + 20 * int(c)), short(-5), short(100), short(7));
    short4 tv = short4(short(30), short(0), short(50), short(7));
    short4 mn = min(sv, tv);
    short4 mx = max(sv, tv);
    short4 cl = clamp(sv, short4(short(0)), short4(short(60)));
    int4 imn = int4(mn);
    int4 imx = int4(mx);
    int4 icl = int4(cl);
    uchar4 u = uchar4(uchar(200), uchar(10u + 30u * c), uchar(90), uchar(255));
    uchar4 v = uchar4(uchar(100), uchar(50), uchar(90), uchar(0));
    uchar4 mn2 = min(u, v);
    uchar4 mx2 = max(u, v);
    uchar4 cl2 = clamp(u, uchar4(uchar(20)), uchar4(uchar(150)));
    uchar4 sel = select(u, v, u > v);
    o[0] = uint(imn.x + imn.y + imn.z + imn.w + imx.x + imx.y + imx.z + imx.w + icl.x + icl.y + icl.z + icl.w);
    o[1] = uint(mn2.x) + uint(mn2.y) + uint(mn2.z) + uint(mn2.w)
         + uint(mx2.x) + uint(mx2.y) + uint(mx2.z) + uint(mx2.w)
         + uint(cl2.x) + uint(cl2.y) + uint(cl2.z) + uint(cl2.w)
         + uint(sel.x) + uint(sel.y) + uint(sel.z) + uint(sel.w);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 v = ushort4(ushort(1), ushort(3), ushort(5), ushort(7u + c));
    ushort4 w = v << ushort4(ushort(4), ushort(3), ushort(2), ushort(1));
    ushort4 r = ushort4(ushort(256), ushort(192), ushort(100), ushort(64))
              >> ushort4(ushort(4), ushort(3), ushort(2), ushort(1u + c));
    o[0] = uint(w.x) * 1000000u + uint(w.y) * 10000u + uint(w.z) * 100u + uint(w.w);
    o[1] = uint(r.x) * 1000000u + uint(r.y) * 10000u + uint(r.z) * 100u + uint(r.w);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    char4 v = char4(as_type<char>(a[20u + c]), char(-10), char(0), char(25));
    bool4 gt = v > char4(char(-100), char(-20), char(0), char(20));
    bool4 lt = v < char4(char(0), char(0), char(1), char(100));
    bool4 eq = v == char4(char(-113), char(-10), char(0), char(25));
    uint bits = (any(gt) ? 1u : 0u) + (all(gt) ? 2u : 0u) + (any(lt) ? 4u : 0u)
              + (all(lt) ? 8u : 0u) + (any(eq) ? 16u : 0u) + (all(eq) ? 32u : 0u);
    uint count = (gt.x ? 1u : 0u) + (gt.y ? 1u : 0u) + (gt.z ? 1u : 0u) + (gt.w ? 1u : 0u);
    o[0] = bits * 10u + count;
    o[1] = uint(int(v.x) + 200) * 10u + (all(eq) ? 1u : 0u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half3x3 m = half3x3(half3(1.0h, 2.0h, 3.0h), half3(4.0h, 5.0h, 6.0h), half3(7.0h, 8.0h, 9.0h));
    half3 v = half3(half(1u + c), 2.0h, 3.0h);
    half3 r = m * v;
    o[0] = uint(r.x) * 10000u + uint(r.y) * 100u + uint(r.z);
    o[1] = uint((r.x + r.y + r.z) * 2.0h);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint r = 100u + 200u * c;
    uint g = 511u;
    uint bl = 1023u - 100u * c;
    uint al = c;
    uint packed = r | (g << 10u) | (bl << 20u) | (al << 30u);
    uint ur = packed & 1023u;
    uint ug = (packed >> 10u) & 1023u;
    uint ub = (packed >> 20u) & 1023u;
    uint ua = packed >> 30u;
    o[0] = packed;
    o[1] = ur * 1000000u + ug * 1000u + ub + ua;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half vals[4] = {1.5h + half(c), -2.0h, 0.25h, 256.0h};
    device half *h = reinterpret_cast<device half *>(s);
    for (uint i = 0u; i < 4u; i++) h[i] = vals[i];
    o[0] = uint(s[0]) | (uint(s[1]) << 8u) | (uint(s[2]) << 16u) | (uint(s[3]) << 24u);
    o[1] = uint(s[4]) | (uint(s[5]) << 8u) | (uint(s[6]) << 16u) | (uint(s[7]) << 24u);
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

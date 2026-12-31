// vmix: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2000909042u,115432u},{2118822217u,4294881629u},{2236737447u,4294941233u},{2354588684u,42852u}}},
{"q02",{{4293460025u,4282581289u},{4293918784u,4283040048u},{4294377543u,4283498807u},{4294836302u,4283957566u}}},
{"q03",{{562036775u,656506880u},{159383595u,722042880u},{4051697710u,787578880u},{3649044530u,853114880u}}},
{"q04",{{13762771u,8257660u},{14221530u,8716419u},{14680289u,9175178u},{15139048u,9633937u}}},
{"q05",{{685560330u,1006u},{685560330u,1006u},{685560520u,1007u},{685560520u,1007u}}},
{"q06",{{2383992716u,407535401u},{2518802324u,1511713606u},{2670322588u,2615891811u},{2805066661u,3720070012u}}},
{"q07",{{255u,16776960u},{16711935u,65280u},{4278190335u,4294967040u},{4294902015u,4278255360u}}},
{"q08",{{2155811327u,2147450880u},{2156271871u,2147450880u},{2156732415u,2147450880u},{2157192959u,2147450880u}}},
{"q09",{{24731u,4190407431u},{25349u,4178762431u},{25967u,4167117431u},{26585u,4155472431u}}},
{"q10",{{1516843u,1629939833u},{118496818u,1697311613u},{235476793u,1747840896u},{352456768u,1815212676u}}},
{"q11",{{2768247862u,3735263727u},{2768243598u,3734898415u},{2768243058u,3736510191u},{2768244014u,3755245295u}}},
{"q12",{{305403976u,4294947279u},{305398880u,4294946279u},{305397880u,4294945279u},{305401744u,4294944279u}}},
{"q13",{{2021140480u,807540234u},{2274769930u,824383243u},{2528399380u,841226252u},{2782028830u,858069261u}}},
{"q14",{{2870020611u,3441827608u},{2870481162u,3442288159u},{2870941713u,3442748710u},{2871402264u,3443209261u}}},
{"q15",{{65601534u,305433296u},{65667069u,305498932u},{65732604u,305564568u},{65798139u,305630204u}}},
{"q16",{{118338u,156506684u},{240676u,155726396u},{489352u,155986492u},{994704u,155435580u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Codec { uchar4 a; ushort2 b; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar u = 0;
    char ch = 0;
    for (uint i = 0; i < 12u + c; i++) {
        u += a[i];
        ch += char(a[32u + i]);
    }
    uchar v = uchar(uint(a[200u + c]) + 200u);
    char d = char(int(char(a[36u + c])) + 120);
    o[0] = uint(u) | (uint(uchar(ch)) << 8u) | (uint(v) << 16u) | (uint(uchar(d)) << 24u);
    o[1] = uint(int(ch) * 1000 + int(d) * 10 + int(u));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[30u + c], a[40u + c], a[50u + c], a[60u + c]);
    short4 w = short4(char4(v));
    short4 x = w + short4(100, -50, 200, -100);
    o[0] = uint(ushort(x.x)) | (uint(ushort(x.y)) << 16u);
    o[1] = uint(ushort(x.z)) | (uint(ushort(x.w)) << 16u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[10u + c] | 0x80000000u;
    uchar4 v = as_type<uchar4>(x);
    char4 ch = as_type<char4>(x);
    ushort2 u = as_type<ushort2>(x);
    short2 sh = as_type<short2>(x);
    Codec co;
    co.a = v;
    co.b = u;
    o[0] = as_type<uint>(uchar4(co.a.y, uchar(ch.z), co.a.w, uchar(ch.x)));
    o[1] = as_type<uint>(ushort2(co.b.y, ushort(sh.x)));
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 v = uint4(a[c], a[c + 1u], a[c + 2u], a[c + 3u]);
    v.zx = uint2(v.w + 100u, v.y + 200u);
    v.yw = uint2(v.x + 1u, v.z + 2u);
    v.xy = v.yx;
    o[0] = v.x | (v.y << 16u);
    o[1] = v.z | (v.w << 16u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[10u + c], a[20u + c], a[30u + c], a[40u + c]);
    bool4 m = v > uchar4(80, 100, 120, 140);
    uchar4 sel = select(uchar4(10, 20, 30, 40), uchar4(200, 210, 220, 230), m);
    o[0] = as_type<uint>(sel);
    o[1] = (any(m) ? 1000u : 0u) + (all(m) ? 2000u : 0u) + (m.x ? 1u : 0u) + (m.y ? 2u : 0u) + (m.z ? 4u : 0u) + (m.w ? 8u : 0u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint r = a[20u + c];
    uint g = a[30u + c];
    uint bl = a[40u + c];
    uint p = ((r >> 3u) << 11u) | ((g >> 2u) << 5u) | (bl >> 3u);
    uint r5 = (p >> 11u) & 31u;
    uint g6 = (p >> 5u) & 63u;
    uint b5 = p & 31u;
    uint r8 = (r5 << 3u) | (r5 >> 2u);
    uint g8 = (g6 << 2u) | (g6 >> 4u);
    uint b8 = (b5 << 3u) | (b5 >> 2u);
    o[0] = r8 | (g8 << 8u) | (b8 << 16u) | ((p >> 8u) << 24u);
    uint r10 = (uint(a[50u + c]) << 2u) | c;
    uint g10 = (uint(a[60u + c]) << 2u) | (3u - c);
    uint b10 = (uint(a[65u + c]) << 2u) | ((c + 1u) & 3u);
    uint p10 = r10 | (g10 << 10u) | (b10 << 20u) | (c << 30u);
    uint ur = p10 & 1023u;
    uint ug = (p10 >> 10u) & 1023u;
    uint ub = (p10 >> 20u) & 1023u;
    uint ua = p10 >> 30u;
    o[1] = ub | (ug << 10u) | (ur << 20u) | (ua << 30u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 f = float4(1.0f, 0.0f, (c & 1u) ? 1.0f : 0.0f, (c & 2u) ? 1.0f : 0.0f);
    uint p = pack_float_to_unorm4x8(f);
    float4 u = unpack_unorm4x8_to_float(p);
    o[0] = p;
    o[1] = pack_float_to_unorm4x8(float4(u.y, u.x, 1.0f - u.z, u.w));
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[30u + c], a[40u + c], uchar(250), uchar(5));
    uchar4 hi = addsat(v, uchar4(100, 100, 10, 250));
    uchar4 lo = subsat(v, uchar4(250, 10, 251, 10));
    short2 sh = short2(short(-30000 - int(c) * 100), short(30000 + int(c) * 100));
    short2 shi = addsat(sh, short2(-10000, 10000));
    short2 slo = subsat(sh, short2(10000, -10000));
    o[0] = as_type<uint>(uchar4(hi.x, lo.y, hi.y, uchar(uint(ushort(slo.x)) >> 8u)));
    o[1] = as_type<uint>(shi);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[40u + c];
    o[0] = mulhi(x, 0x9e3779b9u);
    int m = mul24(int(b[10u + c]), -12345);
    o[1] = uint(mad24(int(a[100u + c]), 100000, m));
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[20u + c], a[30u + c], a[40u + c], a[50u + c]);
    uchar4 w = uchar4(100, 250, 50, 97);
    uchar4 d = absdiff(v, w);
    uchar4 h = hadd(v, w);
    uchar4 r = rhadd(v, w);
    o[0] = as_type<uint>(d);
    o[1] = as_type<uint>(uchar4(h.x, r.y, h.z, r.w));
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0xA5A50000u | b[50u + c];
    uint e = extract_bits(x, int(4u + c * 3u), 13);
    int se = extract_bits(int(x), 24, 8);
    o[0] = e | (uint(uchar(se)) << 24u);
    o[1] = insert_bits(0xDEADBEEFu, b[c + 5u], int(8u + c * 2u), 12);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long v = -((long(0x12345678) << 32) | long(b[20u + c]));
    uint2 p = as_type<uint2>(v);
    long j = as_type<long>(uint2(p.y ^ p.x, p.x));
    o[0] = uint(j);
    o[1] = uint(j >> 32);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half4 h = half4(half(c), half(2u + c), half(4u + c), half(8u + c));
    uchar4 u = uchar4(h * half4(10, 20, 30, 15));
    half4 g = half4(uchar4(10, 20, 30, 40)) + h;
    o[0] = as_type<uint>(u);
    o[1] = as_type<uint>(uchar4(g));
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar3 arr[2];
    arr[0] = uchar3(a[c], a[c + 1u], a[c + 2u]);
    arr[1] = uchar3(a[c + 3u], a[c + 4u], a[c + 5u]);
    device uchar3 *p = reinterpret_cast<device uchar3 *>(s);
    p[0] = arr[0];
    p[1] = arr[1];
    s[3] = uchar(0xAB);
    s[7] = uchar(0xCD);
    o[0] = uint(s[0]) | (uint(s[1]) << 8u) | (uint(s[2]) << 16u) | (uint(s[3]) << 24u);
    o[1] = uint(s[4]) | (uint(s[5]) << 8u) | (uint(s[6]) << 16u) | (uint(s[7]) << 24u);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device packed_short3 *p = reinterpret_cast<device packed_short3 *>(s);
    p[0] = packed_short3(short(-2 - int(c)), short(1000 + int(c)), short(-30000 + int(c) * 100));
    p[1] = packed_short3(short(0x1234 + int(c)), short(-1), short(int(b[c])));
    o[0] = uint(s[0]) | (uint(s[1]) << 8u) | (uint(s[2]) << 16u) | (uint(s[3]) << 24u);
    o[1] = uint(s[4]) | (uint(s[5]) << 8u) | (uint(s[6]) << 16u) | (uint(s[7]) << 24u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 v = uint4(b[10u + c], b[20u + c], 0x12345678u, 0x80000001u);
    uint4 r = rotate(v, uint4(1u + c, 8u, 31u, 16u + c));
    o[0] = r.x ^ r.w;
    o[1] = r.y ^ r.z;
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

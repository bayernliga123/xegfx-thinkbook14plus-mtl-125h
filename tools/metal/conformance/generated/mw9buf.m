// mw9buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{305414046u,305413992u},{305409957u,305409896u},{305409964u,305409672u},{305414835u,305413448u}}},
{"q02",{{6765u,3961262191u},{2607u,1685880301u},{5109u,618928259u},{7865u,1009517797u}}},
{"q03",{{3934388338u,17u},{2751465567u,1542u},{4172u,255803u},{6201u,135235460u}}},
{"q04",{{3507461198u,96136u},{4288343608u,813u},{4294953244u,6u},{42547u,0u}}},
{"q05",{{2147493682u,1u},{394330112u,23u},{3508u,268435894u},{131350528u,8017u}}},
{"q06",{{536977847u,536870912u},{3527460766u,3024093184u},{1704519102u,1868333056u},{13585651u,14852352u}}},
{"q07",{{1263222534u,50368u},{1263220566u,52382u},{1263259814u,54396u},{1263257718u,56410u}}},
{"q08",{{9682820u,7184222u},{12045157u,7453517u},{12277574u,7690044u},{9400871u,7959083u}}},
{"q09",{{2290144018u,2030085164u},{56034u,2147494090u},{58034u,2248763824u},{60034u,2904862609u}}},
{"q10",{{2342579608u,3073273037u},{2037678228u,3329024469u},{1732776864u,3593232585u},{1427876636u,3891126217u}}},
{"q11",{{6145u,16273u},{8041u,82553u},{9553u,3163745u},{11065u,134236745u}}},
{"q12",{{45258u,34837u},{46267u,35964u},{47272u,36899u},{48249u,37898u}}},
{"q13",{{25645u,1638138252u},{24721u,2305384u},{3825229077u,711u},{491788681u,96u}}},
{"q14",{{126607u,19340u},{3006793681u,5712u},{505011610u,3302u},{1611073964u,2299u}}},
{"q15",{{8783975u,877056u},{354910948u,268435547u},{18367397u,47808512u},{135422430u,2812u}}},
{"q16",{{45082503u,9017u},{3728755407u,19046u},{29207u,212317u},{44052475u,3017u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct SU { uint tag; ulong v; };
struct SL { uint tag; long v; };
struct SU2 { uint tag; ulong v; uint tail; };
struct Pair { ulong x; ulong y; };
struct Mix { uint a; ulong b; uint d; ulong e; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(b[10u + c]) << 32) | ulong(b[20u + c] ^ 0x12345678u);
    device ulong *p = reinterpret_cast<device ulong *>(s + 8u * c);
    *p = v;
    ulong w = *p;
    o[0] = uint(w) + uint(w >> 32) + uint(a[7u + c]);
    o[1] = uint(w) ^ uint(w >> 32);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = ulong(0);
    for (uint i = 0u; i < 8u; i++) v |= ulong(a[30u + c * 11u + i]) << (8u * i);
    *reinterpret_cast<device ulong *>(s + 16u) = v + ulong(b[3u + c]);
    uint sum = 0u;
    ulong w = ulong(0);
    for (uint i = 0u; i < 8u; i++) {
        uint bytev = uint(s[16u + i]);
        sum += bytev * (i + 1u);
        w |= ulong(bytev) << (8u * i);
    }
    o[0] = sum;
    o[1] = uint(w >> 32) ^ uint(w);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SU *p = reinterpret_cast<device SU *>(s);
    for (uint i = 0u; i < 4u; i++) {
        p[i].tag = b[i + c] + i;
        p[i].v = (ulong(b[30u + i]) << (17u + i * 9u)) | ulong(a[50u + i * 3u + c]);
    }
    SU got = p[c];
    o[0] = got.tag + uint(got.v);
    o[1] = uint(got.v >> 32) ^ got.tag;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SL *p = reinterpret_cast<device SL *>(s + 32u);
    long v = -(long((ulong(b[12u + c]) << 21) + ulong(a[9u + c])));
    p[0].tag = b[40u + c];
    p[0].v = v;
    long w = p[0].v >> (5u + c * 7u);
    ulong u = ulong(w);
    o[0] = uint(u) + p[0].tag;
    o[1] = uint(u >> 32) ^ uint(u >> 13);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = ulong(b[5u + c]) << (1u + c * 15u);
    v |= ulong(a[100u + c]) << 63;
    *reinterpret_cast<device ulong *>(s + 40u) = v;
    ulong w = *reinterpret_cast<device ulong *>(s + 40u);
    o[0] = uint(w) ^ uint(w >> 32);
    o[1] = uint(w >> (13u + c * 11u));
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(b[50u + c]) << 32) | ulong(b[55u + c]);
    ulong w = v >> (31u + c);
    ulong x = v << (29u - c * 7u);
    *reinterpret_cast<device ulong *>(s + 48u) = w;
    *reinterpret_cast<device ulong *>(s + 56u) = x;
    ulong r0 = *reinterpret_cast<device ulong *>(s + 48u);
    ulong r1 = *reinterpret_cast<device ulong *>(s + 56u);
    o[0] = uint(r0) + uint(r1 >> 32) + uint(a[3u + c]);
    o[1] = uint(r0 >> 32) ^ uint(r1);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint lo = b[15u + c] ^ 0xA5A5A5A5u;
    uint hi = b[25u + c] + uint(a[60u + c]);
    *reinterpret_cast<device uint *>(s + 8u) = lo;
    *reinterpret_cast<device uint *>(s + 12u) = hi;
    ulong w = ulong(0);
    for (uint i = 0u; i < 8u; i++) w |= ulong(s[8u + i]) << (8u * i);
    *reinterpret_cast<device ulong *>(s + 24u) = w;
    ulong r = *reinterpret_cast<device ulong *>(s + 24u);
    o[0] = uint(r) + lo + uint(s[16u]);
    o[1] = uint(r >> 32) + hi;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Pair *p = reinterpret_cast<device Pair *>(s + 16u * c);
    p[0].x = (ulong(b[8u + c]) << 40) | ulong(a[70u + c]);
    p[0].y = (ulong(b[18u + c]) << 9) | ulong(b[28u + c]);
    ulong d = p[0].y - p[0].x;
    ulong e = p[0].x + p[0].y;
    o[0] = uint(d) ^ uint(e >> 32);
    o[1] = uint(d >> 32) + uint(e);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Mix *p = reinterpret_cast<device Mix *>(s + 64u);
    p[0].a = b[2u + c];
    p[0].b = ulong(b[32u + c]) << (23u + c * 9u);
    p[0].d = b[42u + c] ^ uint(a[80u + c]);
    p[0].e = (ulong(a[90u + c]) << 56) | ulong(b[52u + c]);
    ulong w = p[0].b ^ p[0].e;
    o[0] = p[0].a + uint(w);
    o[1] = p[0].d ^ uint(w >> 32);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 8u; i++) {
        ulong v = ulong(b[i * 4u + c]) << (1u + i * 7u);
        v |= ulong(a[20u + i * 5u + c]);
        *reinterpret_cast<device ulong *>(s + 8u * i) = v;
    }
    uint lo = 0u;
    uint hi = 0u;
    for (uint i = 0u; i < 8u; i++) {
        ulong w = *reinterpret_cast<device ulong *>(s + 8u * (7u - i));
        lo += uint(w) * (i + 1u);
        hi ^= uint(w >> 32) + i;
    }
    o[0] = lo;
    o[1] = hi;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long v = long(1u + (uint(a[15u + c]) & 3u)) << (40u + c * 6u);
    v += long(b[6u + c]);
    *reinterpret_cast<device long *>(s + 80u) = v;
    long w = *reinterpret_cast<device long *>(s + 80u);
    long r = w >> (33u + c * 5u);
    o[0] = uint(ulong(w)) + uint(r);
    o[1] = uint(ulong(w) >> 32) ^ uint(b[16u + c]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(b[35u + c]) << 32) | ulong(b[45u + c] ^ uint(a[110u + c]));
    uint off = 8u + 16u * c;
    for (uint i = 0u; i < 8u; i++) s[off + i] = uchar(v >> (8u * i));
    ulong w = *reinterpret_cast<device ulong *>(s + off);
    o[0] = uint(w) + uint(s[off + 8u]);
    o[1] = uint(w >> 32) ^ uint(s[off]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SU2 *p = reinterpret_cast<device SU2 *>(s);
    for (uint i = 0u; i < 4u; i++) {
        p[i].tag = b[20u + i * 2u + c];
        p[i].v = ulong(b[30u + i * 3u]) << (11u + i * 13u + c);
        p[i].tail = uint(a[120u + i + c]) + i * 100u;
    }
    SU2 got = p[3u - c];
    o[0] = got.tag ^ uint(got.v) ^ got.tail;
    o[1] = uint(got.v >> 32) + got.tail;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(b[58u - c]) << 32) | ulong(b[48u - c]);
    ulong qv = v / ulong(3u + c * 7u);
    ulong rv = v % ulong(1000003u + c * 17u);
    *reinterpret_cast<device ulong *>(s + 96u) = qv;
    *reinterpret_cast<device ulong *>(s + 104u) = rv;
    ulong r0 = *reinterpret_cast<device ulong *>(s + 96u);
    ulong r1 = *reinterpret_cast<device ulong *>(s + 104u);
    o[0] = uint(r0) ^ uint(r1) ^ uint(a[130u + c]);
    o[1] = uint(r0 >> 32) + uint(r1 >> 16);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(b[14u + c]) << 32) | ulong(b[24u + c]);
    uint k = 5u + c * 19u;
    ulong w = (v << k) | (v >> (64u - k));
    *reinterpret_cast<device ulong *>(s + 112u) = w;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += uint(s[112u + i]) << (i * 3u);
    o[0] = sum ^ uint(a[140u + c]);
    o[1] = uint(w >> 32) ^ uint(w);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SU *p = reinterpret_cast<device SU *>(s + 128u);
    for (uint i = 0u; i < 4u; i++) {
        p[i].tag = b[i * 9u + c];
        p[i].v = ulong(b[40u + i * 4u + c]) << (1u + i * 9u + c * 3u);
        p[i].v |= ulong(a[150u + i * 7u + c]);
    }
    uint idx = (c + 1u) & 3u;
    uint base = 128u + idx * 16u + 8u;
    ulong w = ulong(0);
    for (uint i = 0u; i < 8u; i++) w |= ulong(s[base + i]) << (8u * i);
    o[0] = p[idx].tag + uint(w);
    o[1] = uint(w >> 32) ^ p[idx].tag;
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

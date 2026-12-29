// mxabuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1058u,22702u},{1188u,26384u},{1325u,28563u},{1469u,30455u}}},
{"q02",{{1416u,56422u},{1438u,56429u},{1460u,56436u},{1482u,56443u}}},
{"q03",{{956u,1939u},{867u,1544u},{790u,1637u},{709u,1534u}}},
{"q04",{{2261u,1788u},{2299u,1775u},{2337u,1746u},{2375u,1733u}}},
{"q05",{{321u,2557u},{802u,5854u},{1472u,10726u},{2457u,17551u}}},
{"q06",{{2316u,1582u},{2540u,1764u},{2508u,1946u},{2476u,2128u}}},
{"q07",{{11821u,32370u},{11832u,32637u},{11843u,32904u},{11854u,33171u}}},
{"q08",{{3436u,48827u},{4446u,51038u},{5596u,53277u},{6886u,55544u}}},
{"q09",{{294u,9027u},{307u,9062u},{320u,9081u},{333u,8956u}}},
{"q10",{{2855u,6548u},{2856u,6296u},{2857u,6044u},{2858u,5792u}}},
{"q11",{{6283u,1348u},{6286u,1349u},{6289u,1350u},{6292u,1351u}}},
{"q12",{{864u,54381u},{879u,54595u},{894u,54917u},{909u,55271u}}},
{"q13",{{1386u,3316u},{1413u,3475u},{1446u,3626u},{1469u,3785u}}},
{"q14",{{6764u,7420u},{6784u,7184u},{6804u,7172u},{6824u,7224u}}},
{"q15",{{669u,3149u},{683u,3245u},{704u,3316u},{700u,3490u}}},
{"q16",{{1050u,16208u},{1055u,16212u},{1060u,16232u},{1065u,16236u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Fst { atomic_uint cnt; uint x; uint y; };
struct Mid { uint x; atomic_uint cnt; uint y; };
struct Lst { uint x; uint y; atomic_uint cnt; };
struct FstN { atomic_uint cnt; uchar tag; ushort tail; uchar z; };
struct MidN { uchar tag; atomic_uint cnt; ushort tail; uchar z; };
struct LstN { uchar tag; ushort tail; uint x; atomic_uint cnt; };
struct Two { atomic_uint lo; uint mid; atomic_uint hi; };
struct Inner { uint x; atomic_uint cnt; };
struct Outer { uint head; Inner inr; uint tail; };
struct OuterF { Inner inr; uint tail; ushort tag; ushort pad; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Fst *p = (device Fst *)s;
    atomic_store_explicit(&p[1].cnt, 100u + c * 10u + (b[1] & 15u), memory_order_relaxed);
    p[1].x = 7u; p[1].y = 9u;
    for (uint i = 0u; i < 16u + c; i++) {
        atomic_fetch_add_explicit(&p[1].cnt, uint(a[i]) + 1u, memory_order_relaxed);
        p[1].x = i * 3u + c; p[1].y = uint(a[32u + i]) + i;
    }
    uint v = atomic_load_explicit(&p[1].cnt, memory_order_relaxed);
    o[0] = v + p[1].x; o[1] = v ^ (p[1].y * 257u);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Mid *p = (device Mid *)s;
    p[2].x = 11u; p[2].y = 13u;
    atomic_store_explicit(&p[2].cnt, 200u + c * 7u, memory_order_relaxed);
    for (uint i = 0u; i < 12u; i++) {
        p[2].x = uint(a[10u + i]) + c;
        atomic_fetch_add_explicit(&p[2].cnt, (b[i] & 31u) + i, memory_order_relaxed);
        p[2].y = i * 5u + 1u;
    }
    uint v = atomic_load_explicit(&p[2].cnt, memory_order_relaxed);
    o[0] = v * 3u + p[2].x; o[1] = v + p[2].y * 1000u;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Lst *p = (device Lst *)s;
    p[0].x = 3u; p[0].y = 4u;
    atomic_store_explicit(&p[0].cnt, 50u + (b[5] & 63u), memory_order_relaxed);
    for (uint i = 0u; i < 20u - c * 2u; i++) {
        atomic_fetch_add_explicit(&p[0].cnt, uint(a[50u + i]) & 15u, memory_order_relaxed);
        p[0].x += 2u; p[0].y = uint(a[i]) ^ (i + c);
    }
    uint v = atomic_load_explicit(&p[0].cnt, memory_order_relaxed);
    o[0] = v + p[0].x * 17u; o[1] = (v << 3) ^ p[0].y;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Fst tg[4];
    atomic_store_explicit(&tg[1].cnt, 300u + c * 3u, memory_order_relaxed);
    tg[1].x = 1u; tg[1].y = 2u;
    for (uint i = 0u; i < 16u; i++) {
        atomic_fetch_add_explicit(&tg[1].cnt, uint(a[70u + i]) + c, memory_order_relaxed);
        tg[1].x = i + uint(a[i] & 7u); tg[1].y = (b[i] & 255u) + i;
    }
    uint v = atomic_load_explicit(&tg[1].cnt, memory_order_relaxed);
    s[0] = uchar(v & 255u);
    o[0] = v + tg[1].x * 31u + uint(s[0]); o[1] = v ^ tg[1].y;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Mid tg[4];
    tg[2].x = 21u; tg[2].y = 22u;
    atomic_store_explicit(&tg[2].cnt, 10u + c * 100u, memory_order_relaxed);
    for (uint i = 0u; i < 10u + c * 3u; i++) {
        tg[2].y = uint(a[90u + i]);
        atomic_fetch_add_explicit(&tg[2].cnt, i * i + 1u, memory_order_relaxed);
        tg[2].x = (b[20u + i] & 63u) ^ i;
    }
    uint v = atomic_load_explicit(&tg[2].cnt, memory_order_relaxed);
    o[0] = v + tg[2].x; o[1] = v * 7u + tg[2].y + uint(s[9]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Lst tg[4];
    tg[3].x = 31u; tg[3].y = 32u;
    atomic_store_explicit(&tg[3].cnt, 400u + (b[9] & 31u), memory_order_relaxed);
    for (uint i = 0u; i < 14u; i++) {
        atomic_fetch_add_explicit(&tg[3].cnt, uint(a[110u + i]) & 31u, memory_order_relaxed);
        tg[3].x = i * 7u + c; tg[3].y += 3u + c;
    }
    uint v = atomic_load_explicit(&tg[3].cnt, memory_order_relaxed);
    o[0] = v ^ (tg[3].x << 5); o[1] = v + tg[3].y * 13u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device FstN *p = (device FstN *)s;
    atomic_store_explicit(&p[2].cnt, 60u + c * 11u, memory_order_relaxed);
    p[2].tag = uchar(3u + c); p[2].tail = ushort(1000u + c); p[2].z = uchar(9u);
    for (uint i = 0u; i < 15u; i++) {
        atomic_fetch_add_explicit(&p[2].cnt, uint(a[130u + i]) & 7u, memory_order_relaxed);
        p[2].tag = uchar(uint(a[i]) + i); p[2].tail = ushort((b[i] & 511u) + i); p[2].z = uchar(i * 9u + c);
    }
    uint v = atomic_load_explicit(&p[2].cnt, memory_order_relaxed);
    o[0] = v + uint(p[2].tag) * 100u + uint(p[2].tail); o[1] = v ^ (uint(p[2].z) << 8);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device MidN *p = (device MidN *)s;
    p[1].tag = uchar(5u); p[1].tail = ushort(77u); p[1].z = uchar(6u);
    atomic_store_explicit(&p[1].cnt, 80u + (b[3] & 15u), memory_order_relaxed);
    for (uint i = 0u; i < 9u + c * 2u; i++) {
        p[1].tail = ushort(200u + i * 17u + c);
        atomic_fetch_add_explicit(&p[1].cnt, uint(a[150u + i]) + 2u, memory_order_relaxed);
        p[1].tag = uchar(i + 40u); p[1].z = uchar(uint(a[20u + i]) ^ i);
    }
    uint v = atomic_load_explicit(&p[1].cnt, memory_order_relaxed);
    o[0] = v * 5u + uint(p[1].tail); o[1] = v + uint(p[1].tag) * 1000u + uint(p[1].z);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup LstN tg[6];
    tg[4].tag = uchar(8u); tg[4].tail = ushort(88u); tg[4].x = 99u;
    atomic_store_explicit(&tg[4].cnt, 120u + c * 13u, memory_order_relaxed);
    for (uint i = 0u; i < 18u; i++) {
        atomic_fetch_add_explicit(&tg[4].cnt, (b[30u + i] & 15u) + 1u, memory_order_relaxed);
        tg[4].x = uint(a[170u + i]) + i * 2u; tg[4].tail = ushort(i * 33u + c); tg[4].tag = uchar(200u - i);
    }
    uint v = atomic_load_explicit(&tg[4].cnt, memory_order_relaxed);
    o[0] = v + tg[4].x; o[1] = v ^ (uint(tg[4].tail) << 4) ^ uint(tg[4].tag);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup MidN tg[8];
    tg[5].tag = uchar(1u); tg[5].tail = ushort(2u); tg[5].z = uchar(3u);
    atomic_store_explicit(&tg[5].cnt, 500u + c, memory_order_relaxed);
    for (uint i = 0u; i < 16u; i++) {
        atomic_fetch_add_explicit(&tg[5].cnt, uint(a[i * 3u]) & 15u, memory_order_relaxed);
        tg[5].tag = uchar(uint(a[200u + i])); tg[5].tail = ushort((b[40u + i] & 1023u)); tg[5].z = uchar(i ^ c);
    }
    uint v = atomic_load_explicit(&tg[5].cnt, memory_order_relaxed);
    o[0] = v + uint(tg[5].tail) * 3u; o[1] = (v << 2) + uint(tg[5].tag) + uint(tg[5].z) * 256u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Mid *p = (device Mid *)s;
    for (uint j = 0u; j < 4u; j++) {
        p[j].x = j * 10u; p[j].y = j * 20u;
        atomic_store_explicit(&p[j].cnt, 1000u * (j + 1u) + c, memory_order_relaxed);
    }
    for (uint i = 0u; i < 24u; i++) {
        atomic_fetch_add_explicit(&p[1].cnt, uint(a[i]) & 7u, memory_order_relaxed);
        atomic_fetch_add_explicit(&p[3].cnt, uint(a[40u + i]) & 7u, memory_order_relaxed);
        p[1].x = i + c; p[3].y = uint(a[80u + i]) + c; p[1].y = (b[i] & 31u); p[3].x = i * 4u;
    }
    uint v1 = atomic_load_explicit(&p[1].cnt, memory_order_relaxed);
    uint v3 = atomic_load_explicit(&p[3].cnt, memory_order_relaxed);
    o[0] = v1 + v3 + p[1].x + p[3].x; o[1] = (v3 - v1) ^ (p[1].y << 6) ^ p[3].y;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Fst tg[4];
    for (uint j = 0u; j < 4u; j++) {
        atomic_store_explicit(&tg[j].cnt, 200u + j * 50u + c * 5u, memory_order_relaxed);
        tg[j].x = j; tg[j].y = j * 3u;
    }
    for (uint i = 0u; i < 32u; i++) {
        uint j = i & 1u;
        atomic_fetch_add_explicit(&tg[j].cnt, uint(a[100u + i]) & 3u, memory_order_relaxed);
        tg[j].x = i; tg[j].y = uint(a[i]) + c;
        atomic_fetch_add_explicit(&tg[2].cnt, 1u, memory_order_relaxed);
        tg[2].x += 1u;
    }
    uint v0 = atomic_load_explicit(&tg[0].cnt, memory_order_relaxed);
    uint v1 = atomic_load_explicit(&tg[1].cnt, memory_order_relaxed);
    uint v2 = atomic_load_explicit(&tg[2].cnt, memory_order_relaxed);
    o[0] = v0 + v1 + v2 + tg[2].x; o[1] = v0 ^ (v1 << 3) ^ tg[0].y ^ (tg[1].y << 8);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Two *p = (device Two *)s;
    atomic_store_explicit(&p[1].lo, 70u + c * 2u, memory_order_relaxed);
    p[1].mid = 123u;
    atomic_store_explicit(&p[1].hi, 900u + (b[7] & 31u), memory_order_relaxed);
    for (uint i = 0u; i < 16u + c; i++) {
        atomic_fetch_add_explicit(&p[1].lo, uint(a[60u + i]) & 15u, memory_order_relaxed);
        p[1].mid = uint(a[i]) * 2u + i;
        atomic_fetch_add_explicit(&p[1].hi, uint(a[120u + i]) & 7u, memory_order_relaxed);
    }
    uint lo = atomic_load_explicit(&p[1].lo, memory_order_relaxed);
    uint hi = atomic_load_explicit(&p[1].hi, memory_order_relaxed);
    o[0] = lo + hi + p[1].mid; o[1] = hi - lo + p[1].mid * 11u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Two tg[3];
    atomic_store_explicit(&tg[2].lo, 30u, memory_order_relaxed);
    tg[2].mid = 44u;
    atomic_store_explicit(&tg[2].hi, 600u + c * 20u, memory_order_relaxed);
    for (uint i = 0u; i < 20u; i++) {
        atomic_fetch_add_explicit(&tg[2].hi, (b[10u + i] & 7u), memory_order_relaxed);
        tg[2].mid += 5u;
        atomic_fetch_add_explicit(&tg[2].lo, uint(a[180u + i]) & 3u, memory_order_relaxed);
    }
    uint lo = atomic_load_explicit(&tg[2].lo, memory_order_relaxed);
    uint hi = atomic_load_explicit(&tg[2].hi, memory_order_relaxed);
    o[0] = lo * 100u + hi + tg[2].mid; o[1] = hi ^ (lo << 7) ^ tg[2].mid;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Outer *p = (device Outer *)s;
    p[1].head = 17u; p[1].inr.x = 18u; p[1].tail = 19u;
    atomic_store_explicit(&p[1].inr.cnt, 250u + c * 9u, memory_order_relaxed);
    for (uint i = 0u; i < 14u + c; i++) {
        atomic_fetch_add_explicit(&p[1].inr.cnt, uint(a[30u + i]) & 31u, memory_order_relaxed);
        p[1].head = i * 6u + 1u; p[1].inr.x = (b[15u + i] & 127u); p[1].tail = uint(a[90u + i]) ^ i;
    }
    uint v = atomic_load_explicit(&p[1].inr.cnt, memory_order_relaxed);
    o[0] = v + p[1].head + p[1].inr.x; o[1] = v ^ (p[1].tail << 4);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup OuterF tg[4];
    device Lst *p = (device Lst *)s;
    tg[1].inr.x = 21u; tg[1].tail = 22u; tg[1].tag = ushort(23u); tg[1].pad = ushort(24u);
    atomic_store_explicit(&tg[1].inr.cnt, 350u + c * 4u, memory_order_relaxed);
    p[2].x = 31u; p[2].y = 32u;
    atomic_store_explicit(&p[2].cnt, 450u + (b[12] & 15u), memory_order_relaxed);
    for (uint i = 0u; i < 16u; i++) {
        atomic_fetch_add_explicit(&tg[1].inr.cnt, uint(a[140u + i]) & 7u, memory_order_relaxed);
        tg[1].tail = i * 8u + c; tg[1].tag = ushort(300u + i * 3u); tg[1].inr.x = uint(a[i]);
        atomic_fetch_add_explicit(&p[2].cnt, uint(a[200u + i]) & 7u, memory_order_relaxed);
        p[2].x = (b[25u + i] & 63u); p[2].y = i * 2u + 1u;
    }
    uint v1 = atomic_load_explicit(&tg[1].inr.cnt, memory_order_relaxed);
    uint v2 = atomic_load_explicit(&p[2].cnt, memory_order_relaxed);
    o[0] = v1 + v2 + tg[1].tail + p[2].x; o[1] = (v2 - v1) ^ uint(tg[1].tag) ^ (p[2].y << 9) ^ tg[1].inr.x;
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

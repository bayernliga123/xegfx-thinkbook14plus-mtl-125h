// tgcopy: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2752u,2876u},{2896u,3020u},{3040u,3164u},{3184u,2540u}}},
{"q02",{{2234u,2358u},{2378u,2502u},{2522u,2150u},{2170u,2294u}}},
{"q03",{{2004u,2248u},{2284u,1776u},{1812u,2072u},{1852u,1856u}}},
{"q04",{{2276u,3612u},{2832u,3396u},{2348u,3692u},{2152u,3460u}}},
{"q05",{{1600u,1908u},{1764u,2264u},{2120u,2620u},{2476u,2976u}}},
{"q06",{{1108u,2008u},{1416u,2164u},{1620u,2520u},{1928u,2676u}}},
{"q07",{{2604u,3688u},{2360u,3832u},{2644u,3976u},{2400u,3624u}}},
{"q08",{{2694u,1610u},{2730u,4078u},{3662u,4114u},{3442u,1718u}}},
{"q09",{{956u,1256u},{1112u,1612u},{1468u,1768u},{1624u,2124u}}},
{"q10",{{5804u,6688u},{6600u,7228u},{7140u,7928u},{7840u,6420u}}},
{"q11",{{5052u,2906u},{5200u,3058u},{5348u,3210u},{5496u,2866u}}},
{"q12",{{3132u,5722u},{4816u,5914u},{4964u,5146u},{3208u,5514u}}},
{"q13",{{1562u,1998u},{3034u,2574u},{2458u,2126u},{3034u,3598u}}},
{"q14",{{2666u,2534u},{3334u,2702u},{2738u,2606u},{3406u,2774u}}},
{"q15",{{1512u,2012u},{2056u,1756u},{2120u,2620u},{3176u,2876u}}},
{"q16",{{6800u,10906u},{10782u,8384u},{8296u,11530u},{11406u,8952u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S1 { uchar3 v; float f; };
struct S2 { ushort h; uint2 v; };
struct S3 { bool t; half3 v; uint w[3]; };
struct Bundle { S1 p; S2 q; S3 r; };
struct Arr1 { S1 x[4]; uint n; };
struct Arr2 { S2 x[3]; ushort tail; };
static S1 make1(device const uchar *a, uint p, uint c) { S1 r; r.v = uchar3(a[p & 63u], a[(p + 16u) & 255u], uchar((p * 3u + c) & 255u)); r.f = float(p) * 0.5f + float(c); return r; }
static S2 make2(device const uchar *a, device const uint *b, uint p, uint c) { S2 r; r.h = ushort(a[(p * 5u + c) & 255u]); r.v = uint2((b[p & 63u] / 1000u) * 3u + c, uint(a[(p + 32u) & 255u]) + p); return r; }
static S3 make3(device const uchar *a, device const uint *b, uint p, uint c) { S3 r; r.t = ((p + c) & 1u) == 0u; r.v = half3(half(float(p) * 0.5f), half(float(c) + 1.5f), half(float(p & 7u) + 0.5f)); r.w[0] = p + 10u; r.w[1] = uint(a[p & 255u]); r.w[2] = (b[p & 63u] / 1000u) + c * 20u; return r; }
static uint enc1(S1 x) { return uint(x.v.x) + 2u * uint(x.v.y) + 3u * uint(x.v.z) + uint(x.f * 2.0f); }
static uint enc2(S2 x) { return uint(x.h) + 2u * x.v.x + 3u * x.v.y; }
static uint enc3(S3 x) { return (x.t ? 100u : 0u) + uint(float(x.v.x) * 2.0f) + 2u * uint(float(x.v.y) * 2.0f) + 3u * uint(float(x.v.z) * 2.0f) + x.w[0] + 2u * x.w[1] + 3u * x.w[2]; }
static void add_o(device atomic_uint *o, uint idx, uint v) { atomic_fetch_add_explicit(&o[idx], v, memory_order_relaxed); }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S1 tg[16];
    tg[l] = make1(a, l + 16u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S1 y = tg[(l + 1u + c) & 15u];
    if (l == 0u) add_o(o, 0u, enc1(y));
    if (l == 1u) add_o(o, 1u, enc1(y));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S1 tg[16];
    tg[l] = make1(a, l + 3u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S1 y = tg[(l + 5u) & 15u];
    device S1 *ds = (device S1 *)(s + g * 8u);
    if (l < 4u) ds[l] = y;
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (l == 0u) add_o(o, 0u, enc1(ds[(c + 1u) & 3u]));
    if (l == 1u) add_o(o, 1u, enc1(ds[(c + 2u) & 3u]));
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S2 tg[16];
    device S2 *ds = (device S2 *)(s + g * 16u);
    if (l < 4u) ds[l] = make2(a, b, l + 4u * g, c);
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    tg[l] = ds[l & 3u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S2 y = tg[(l + 3u + c) & 15u];
    if (l == 0u) add_o(o, 0u, enc2(y));
    if (l == 1u) add_o(o, 1u, enc2(y));
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S2 tg[16];
    tg[l] = make2(a, b, l + 8u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S2 y = tg[(l ^ (c + 1u)) & 15u];
    device S2 *ds = (device S2 *)(s + g * 16u);
    if (l < 4u) { if (((l + c) & 1u) == 0u) ds[l] = y; else ds[l] = make2(a, b, 20u + l + 4u * g, c); }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (l == 0u) add_o(o, 0u, enc2(ds[c]));
    if (l == 1u) add_o(o, 1u, enc2(ds[(c + 1u) & 3u]));
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S3 tg[16];
    tg[l] = make3(a, b, l + 16u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S3 y = tg[(l + 7u + c) & 15u];
    if (l == 0u) add_o(o, 0u, enc3(y));
    if (l == 1u) add_o(o, 1u, enc3(y));
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S3 tg[16];
    tg[l] = make3(a, b, l + 2u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S3 y = tg[(l + 9u) & 15u];
    device S3 *ds = (device S3 *)(s + g * 16u);
    if (l < 2u) { if (((l + c) & 1u) == 0u) ds[l] = y; else ds[l] = make3(a, b, 30u + l + 4u * g, c); }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (l == 0u) add_o(o, 0u, enc3(ds[c & 1u]));
    if (l == 1u) add_o(o, 1u, enc3(ds[(c + 1u) & 1u]));
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S1 tg[16];
    device S1 *ds = (device S1 *)(s + g * 8u);
    if (l < 4u) ds[l] = make1(a, l + 20u * g, c);
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    S1 arr[4]; S1 arr2[4];
    for (uint j = 0u; j < 4u; ++j) arr[j] = ds[(j + c) & 3u];
    for (uint j = 0u; j < 4u; ++j) { if (((j + c) & 1u) == 0u) arr2[j] = arr[j]; else arr2[j] = make1(a, 40u + j + 4u * g, c); }
    tg[l] = arr2[l & 3u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S1 y = tg[(l + 4u + c) & 15u];
    if (l == 0u) add_o(o, 0u, enc1(y));
    if (l == 1u) add_o(o, 1u, enc1(y));
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S2 tg[16];
    S2 arr[4];
    for (uint j = 0u; j < 4u; ++j) arr[j] = make2(a, b, l + 16u * j + 3u * g, c);
    if (((l + c) & 1u) == 0u) tg[l] = arr[c]; else tg[l] = arr[(c + 1u) & 3u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S2 y = tg[(l + 1u) & 15u];
    if (l == 0u) add_o(o, 0u, enc2(y));
    if (l == 1u) add_o(o, 1u, enc2(y));
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S3 tg[16];
    device S3 *ds = (device S3 *)(s + g * 16u);
    if (l < 2u) ds[l] = make3(a, b, l + 6u * g, c);
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    tg[l] = ds[l & 1u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S3 y = tg[(l + c + 3u) & 15u];
    if (l == 0u) add_o(o, 0u, enc3(y));
    if (l == 1u) add_o(o, 1u, enc3(y));
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Bundle tg[8];
    if (l < 8u) { Bundle x; x.p = make1(a, l + 8u * g, c); x.q = make2(a, b, l + 12u * g, c); x.r = make3(a, b, l + 4u * g, c); tg[l] = x; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    Bundle y = tg[(l + c + 1u) & 7u];
    if (l == 0u) add_o(o, 0u, enc1(y.p) + enc2(y.q) + enc3(y.r));
    if (l == 1u) add_o(o, 1u, enc1(y.p) + enc2(y.q) + enc3(y.r));
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Arr1 tg[4];
    device Arr1 *ds = (device Arr1 *)(s + g * 12u);
    if (l == 0u) { Arr1 v; for (uint j = 0u; j < 4u; ++j) v.x[j] = make1(a, j + 5u * g, c); v.n = 100u + 10u * g + c; ds[0] = v; }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (l < 4u) { if (l != c) tg[l] = ds[0]; else { Arr1 v; for (uint j = 0u; j < 4u; ++j) v.x[j] = make1(a, 50u + j + g, c); v.n = 200u + g + c; tg[l] = v; } }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    Arr1 y = tg[(l + c) & 3u];
    if (l == 0u) add_o(o, 0u, enc1(y.x[c]) + y.n);
    if (l == 1u) add_o(o, 1u, enc1(y.x[(c + 1u) & 3u]) + 2u * y.n);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Arr2 tg[4];
    if (l < 4u) { Arr2 v; for (uint j = 0u; j < 3u; ++j) v.x[j] = make2(a, b, l + 16u * j + 7u * g, c); v.tail = ushort(300u + 10u * l + g + c); tg[l] = v; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    device Arr2 *ds = (device Arr2 *)(s + g * 16u);
    if (l == c) ds[0] = tg[(l + 1u) & 3u];
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (l == 0u) add_o(o, 0u, enc2(ds[0].x[c % 3u]) + uint(ds[0].tail));
    if (l == 1u) add_o(o, 1u, enc2(ds[0].x[(c + 1u) % 3u]) + 2u * uint(ds[0].tail));
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S3 tg[16];
    S3 arr[4];
    for (uint j = 0u; j < 4u; ++j) arr[j] = make3(a, b, l + 16u * j + 5u * g, c);
    if (((l + c) & 1u) == 0u) tg[l] = arr[c]; else tg[l] = arr[(c + 2u) & 3u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S3 y = tg[l ^ 8u];
    if (l == 0u) add_o(o, 0u, enc3(y));
    if (l == 1u) add_o(o, 1u, enc3(y));
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S2 tg[16];
    device S2 *da = (device S2 *)(s + g * 16u);
    device S2 *db = (device S2 *)(s + g * 16u + 8u);
    if (l < 2u) da[l] = make2(a, b, l + 9u * g, c);
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    tg[l] = da[l & 1u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S2 y = tg[(l + 5u + c) & 15u];
    if (l < 2u) { if (l == (c & 1u)) db[l] = y; else db[l] = make2(a, b, 40u + l + 3u * g, c); }
    threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);
    if (l == 0u) add_o(o, 0u, enc2(db[0]));
    if (l == 1u) add_o(o, 1u, enc2(db[1]));
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S3 tg[4][4];
    tg[l >> 2u][l & 3u] = make3(a, b, l + 16u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S3 y = tg[((l >> 2u) + c) & 3u][((l & 3u) + 1u) & 3u];
    if (l == 0u) add_o(o, 0u, enc3(y));
    if (l == 1u) add_o(o, 1u, enc3(y));
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S1 t1[16];
    threadgroup S2 t2[16];
    threadgroup S3 t3[16];
    t1[l] = make1(a, l + 16u * g, c);
    t2[l] = make2(a, b, l + 8u * g, c);
    t3[l] = make3(a, b, l + 4u * g, c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S1 x = t1[(l + 1u + c) & 15u];
    S2 y = t2[(l + 2u + c) & 15u];
    S3 z = t3[(l + 3u + c) & 15u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (((l + c) & 1u) == 0u) { t1[l] = x; t2[l] = y; t3[l] = z; }
    else { t1[l] = make1(a, 60u + l + g, c); t2[l] = make2(a, b, 60u + l + g, c); t3[l] = make3(a, b, 60u + l + g, c); }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S1 x2 = t1[(l + 8u) & 15u];
    S2 y2 = t2[(l + 8u) & 15u];
    S3 z2 = t3[(l + 8u) & 15u];
    if (l == 0u) add_o(o, 0u, enc1(x2) + enc2(y2) + enc3(z2));
    if (l == 1u) add_o(o, 1u, enc1(x2) + enc2(y2) + enc3(z2));
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(64,1,1) threadsPerThreadgroup:MTLSizeMake(16,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

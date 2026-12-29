// tgwalk: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{27840u,98816u},{30912u,109056u},{28864u,101888u},{30912u,109056u}}},
{"q02",{{31040u,72384u},{36288u,85312u},{35392u,81856u},{32448u,76352u}}},
{"q03",{{142080u,941568u},{136192u,791552u},{141568u,880128u},{131584u,820224u}}},
{"q04",{{65536u,322272u},{98304u,426720u},{106496u,506592u},{62464u,304864u}}},
{"q05",{{43392u,234048u},{44416u,244288u},{45440u,254528u},{46464u,264768u}}},
{"q06",{{56448u,140608u},{57728u,142272u},{60032u,147008u},{60288u,150720u}}},
{"q07",{{44992u,92032u},{46528u,95104u},{49088u,99200u},{50624u,99200u}}},
{"q08",{{30912u,84160u},{34496u,92672u},{32960u,88896u},{31424u,85120u}}},
{"q09",{{35648u,35584u},{38464u,33664u},{36160u,37888u},{37952u,35968u}}},
{"q10",{{101120u,492160u},{107264u,508544u},{99072u,471680u},{109312u,516736u}}},
{"q11",{{7424u,25984u},{8192u,28672u},{7936u,27776u},{8192u,28672u}}},
{"q12",{{574848u,1444224u},{578432u,1451648u},{579968u,1457024u},{576384u,1448064u}}},
{"q13",{{42432u,191360u},{44352u,199488u},{45248u,203520u},{47168u,212672u}}},
{"q14",{{179648u,181312u},{183104u,186816u},{190656u,193344u},{185920u,186560u}}},
{"q15",{{4579u,162347u},{6621u,220070u},{7797u,252093u},{8080u,255936u}}},
{"q16",{{14692128u,95136u},{14977568u,96928u},{15272224u,98720u},{15566880u,100512u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Box { uint v[32]; uint tag; };
struct Item { uint x; uint y; };

static threadgroup uint *next_ptr(threadgroup uint *p) { return p + 1; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[32];
    for (uint k = l; k < 32u; k += 16u) t[k] = uint(a[k + c * 16u]) + 2u * k + 50u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[2u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 2u; ++n) { s0 += *p; s1 += *p * (n + 3u); ++p; }
    s1 += uint(p - &t[0]);
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[32];
    for (uint k = l; k < 32u; k += 16u) t[k] = uint(a[2u * k + c * 10u]) + k + 20u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[2u * l + 2u];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 2u; ++n) { --p; s0 += *p * (n + 1u); s1 += *p * (n + 3u); }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[48];
    for (uint k = l; k < 48u; k += 16u) t[k] = uint(a[k + c * 20u]) + k + 30u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 11u; ++n) { s0 += *p; s1 += *p * (n + 1u); p += 3; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[32];
    for (uint k = l; k < 32u; k += 16u) t[k] = uint(a[k + c * 24u]) + 3u * k + 10u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint start = (l + c * 7u) & 15u;
    threadgroup uint *p = &t[start];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 8u; ++n) { s0 += *p; s1 += *p * (n + 1u); ++p; }
    s1 += start;
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = l; k < 64u; k += 16u) t[k] = uint(a[k + c * 32u]) + k + 15u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[4u * l];
    threadgroup uint *q = &t[4u * l + 3u];
    uint s0 = 0u, s1 = 0u;
    while (p < q) { s0 += *p + *q; s1 += *p * 10u + *q; ++p; --q; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = l; k < 64u; k += 16u) t[k] = uint(a[2u * k + c * 7u]) + 2u * k + 25u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[4u * l];
    threadgroup uint *end = &t[4u * l + 4u];
    uint s0 = 0u, s1 = 0u;
    while (p < end) { s0 += *p; s1 += *p * uint(end - p); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = l; k < 64u; k += 16u) t[k] = uint(a[k + c * 40u]) + k + 60u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[4u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 3u; ++n) { s0 += *p; p = next_ptr(p); s1 += *p * (n + 1u); }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Box box;
    for (uint k = l; k < 32u; k += 16u) box.v[k] = uint(a[k + c * 12u]) + 5u * k + 35u * g;
    if (l == 0u) box.tag = 100u + c + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &box.v[2u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 2u; ++n) { s0 += *p; s1 += *p * (n + 2u); ++p; }
    s1 += box.tag;
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Item items[32];
    for (uint k = l; k < 32u; k += 16u) {
        items[k].x = uint(a[k + c * 18u]) + 4u * k + 70u * g;
        items[k].y = uint(a[100u + k + c * 10u]) + k + 30u * g;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup Item *p = &items[2u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 2u; ++n) { s0 += p->x; s1 += p->y * (n + 1u); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint m[16][8];
    for (uint col = 0u; col < 8u; ++col) m[l][col] = uint(a[4u * l + col + c * 16u]) + col * 11u + l + 20u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &m[l][0];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 8u; ++n) { s0 += *p; s1 += *p * (n + 1u); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup half t[32];
    for (uint k = l; k < 32u; k += 16u) t[k] = half(float((uint(a[k + c * 14u]) % 64u) + k + 10u * g));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup half *p = &t[2u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 2u; ++n) { s0 += uint(*p); s1 += uint(*p) * (n + 3u); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup ushort t[64];
    for (uint k = l; k < 64u; k += 16u) t[k] = ushort(uint(a[k + c * 22u]) + 20u * k + 1000u * g);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup ushort *p = &t[4u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 4u; ++n) { s0 += uint(*p); s1 += uint(*p) * (n + 1u); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint src[32];
    threadgroup uint dst[32];
    for (uint k = l; k < 32u; k += 16u) src[k] = uint(a[k + c * 26u]) + 6u * k + 80u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &src[2u * l];
    threadgroup uint *q = &dst[2u * l];
    for (uint n = 0u; n < 2u; ++n) { *q = *p + 7u + c; ++p; ++q; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    p = &dst[2u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 2u; ++n) { s0 += *p; s1 += *p * (n + 4u); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = l; k < 64u; k += 16u) t[k] = uint(a[2u * k + c * 9u]) + 3u * k + 45u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[4u * l];
    threadgroup uint *q = &t[4u * l + 3u];
    while (p < q) { uint tmp = *p; *p = *q; *q = tmp; ++p; --q; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    p = &t[4u * l];
    uint s0 = 0u, s1 = 0u;
    for (uint n = 0u; n < 4u; ++n) { s0 += *p * (n + 1u); s1 += *p * (4u - n); ++p; }
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = l; k < 64u; k += 16u)
        t[k] = (k % 4u == 3u) ? 999u : ((uint(a[k + c * 15u]) % 50u) + (k % 4u) * 10u + 5u * g);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[4u * l];
    threadgroup uint *end = &t[4u * l + 4u];
    uint s0 = 0u;
    while (p < end && *p < 55u + c * 10u) { s0 += *p; ++p; }
    uint s1 = uint(p - &t[4u * l]) * 1000u + *p;
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = l; k < 64u; k += 16u) t[k] = uint(a[k + c * 28u]) + k + 35u * g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[4u * l + 2u];
    uint s0 = p[-2] + p[-1] * 10u + p[0] * 100u + p[1] * 1000u;
    p += 2;
    uint s1 = p[-1] * 7u + uint(p - &t[0]);
    atomic_fetch_add_explicit(&o[0], s0, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s1, memory_order_relaxed);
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

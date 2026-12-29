// thr1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2017088u,0u},{2017088u,0u},{2017088u,0u},{2017088u,0u}}},
{"q02",{{63017u,96068u},{63017u,96068u},{63017u,96068u},{63017u,96068u}}},
{"q03",{{2017088u,18025248u},{2017088u,17609248u},{2017088u,17257248u},{2017088u,16969248u}}},
{"q04",{{15785248u,2017088u},{15785248u,2017088u},{15785248u,2017088u},{15785248u,2017088u}}},
{"q05",{{2024480u,61216u},{2024480u,61216u},{2024480u,61216u},{2024480u,61216u}}},
{"q06",{{600u,660u},{604u,656u},{608u,652u},{612u,648u}}},
{"q07",{{4960u,5984u},{4960u,5984u},{4960u,5984u},{4960u,5984u}}},
{"q08",{{2017088u,7392u},{2017088u,7392u},{2017088u,7392u},{2017088u,7392u}}},
{"q09",{{4294967295u,4294967295u},{4294967295u,4294967295u},{4294967295u,4294967295u},{4294967295u,4294967295u}}},
{"q10",{{2017088u,55856u},{2017088u,51696u},{2017088u,48176u},{2017088u,45296u}}},
{"q11",{{2017088u,2017088u},{2017088u,1024544u},{2017088u,512272u},{2017088u,528272u}}},
{"q12",{{17785248u,2017088u},{17785248u,2017088u},{17785248u,2017088u},{17785248u,2017088u}}},
{"q13",{{74304u,8320u},{146944u,16640u},{290816u,33280u},{576000u,66560u}}},
{"q14",{{1537088u,13065248u},{1601088u,13609248u},{1665088u,14153248u},{1729088u,14697248u}}},
{"q15",{{352u,22u},{336u,21u},{336u,21u},{352u,22u}}},
{"q16",{{288u,8u},{288u,8u},{288u,8u},{288u,8u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    atomic_fetch_add_explicit(&o[0], b[i], memory_order_relaxed);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint tgMin;
    if (l == 0u) atomic_store_explicit(&tgMin, 0xFFFFFFFFu, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_max_explicit(&o[0], b[i], memory_order_relaxed);
    atomic_fetch_min_explicit(&tgMin, b[i], memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&tgMin, memory_order_relaxed), memory_order_relaxed);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    tg[l] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint v = tg[(l + 1u + c) & 15u];
    atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], (l + 1u) * v, memory_order_relaxed);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    tg[l] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint offset = 1u; offset < 16u; offset <<= 1u) {
        uint addend = (l >= offset) ? tg[l - offset] : 0u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        tg[l] += addend;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    atomic_fetch_add_explicit(&o[0], tg[l], memory_order_relaxed);
    if (l == 15u) atomic_fetch_add_explicit(&o[1], tg[15], memory_order_relaxed);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Pair tg[16];
    tg[l].x = b[i];
    tg[(l + 8u) & 15u].y = uint(a[i]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], tg[l].x + tg[l].y, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], (l + 1u) * tg[l].y, memory_order_relaxed);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    tg[l] = g * 100u + ((l * 7u + 3u) & 15u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint phase = 0u; phase < 16u; phase++) {
        uint start = phase & 1u;
        if (l >= start && ((l - start) & 1u) == 0u && l + 1u < 16u && tg[l] > tg[l + 1u]) {
            uint tmp = tg[l];
            tg[l] = tg[l + 1u];
            tg[l + 1u] = tmp;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0u) {
        atomic_fetch_add_explicit(&o[0], tg[c], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], tg[15u - c], memory_order_relaxed);
    }
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint counter;
    if (l == 0u) atomic_store_explicit(&counter, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint slot = atomic_fetch_add_explicit(&counter, 1u, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[0], slot * slot, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], (slot + 1u) * (slot + 1u), memory_order_relaxed);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint old0 = atomic_load_explicit(&o[0], memory_order_relaxed);
    while (!atomic_compare_exchange_weak_explicit(&o[0], &old0, old0 + b[i], memory_order_relaxed, memory_order_relaxed)) {}
    uint old1 = atomic_load_explicit(&o[1], memory_order_relaxed);
    while (!atomic_compare_exchange_weak_explicit(&o[1], &old1, old1 + uint(a[i]), memory_order_relaxed, memory_order_relaxed)) {}
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    if (i < 32u) atomic_fetch_or_explicit(&o[0], 1u << i, memory_order_relaxed);
    else atomic_fetch_or_explicit(&o[1], 1u << (i - 32u), memory_order_relaxed);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint tg[16];
    atomic_store_explicit(&tg[l], b[i], memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint old = atomic_exchange_explicit(&tg[(l + 1u + c) & 15u], (l + 1u) * 10u + g, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[0], old, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[1], (l + 1u) * atomic_load_explicit(&tg[l], memory_order_relaxed), memory_order_relaxed);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    tg[l] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 8u; stride > 0u; stride >>= 1u) {
        if (l < stride) tg[l] += tg[l + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0u) {
        atomic_fetch_add_explicit(&o[0], tg[0], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], tg[c], memory_order_relaxed);
    }
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint m[4][4];
    uint row = l >> 2u;
    uint col = l & 3u;
    m[row][col] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint v = m[col][row];
    atomic_fetch_add_explicit(&o[0], (l + 1u) * v, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], v, memory_order_relaxed);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint bufA[16];
    threadgroup uint bufB[16];
    threadgroup uint *src = bufA;
    threadgroup uint *dst = bufB;
    src[l] = i + 1u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint pass = 0u; pass < c + 2u; pass++) {
        dst[l] = src[l] + src[(l + 1u) & 15u];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        threadgroup uint *tmp = src;
        src = dst;
        dst = tmp;
    }
    atomic_fetch_add_explicit(&o[0], (l + 1u) * src[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], src[l], memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint shared;
    if (l == c) shared = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], shared, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], (l + 1u) * shared, memory_order_relaxed);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup bool flags[16];
    flags[l] = ((i + c) % 3u == 0u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint n = 0u;
    for (uint k = 0u; k < 16u; k++) if (flags[k]) n++;
    atomic_fetch_add_explicit(&o[0], n, memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], n, memory_order_relaxed);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint hist[8];
    if (l < 8u) atomic_store_explicit(&hist[l], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&hist[uint(a[i]) & 7u], 1u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint weighted = 0u;
        for (uint k = 0u; k < 8u; k++) weighted += atomic_load_explicit(&hist[k], memory_order_relaxed) * (k + 1u);
        atomic_fetch_add_explicit(&o[0], weighted, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&hist[c], memory_order_relaxed), memory_order_relaxed);
    }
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

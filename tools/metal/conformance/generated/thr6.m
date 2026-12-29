// thr6: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{64u,128u},{64u,192u},{64u,256u},{64u,320u}}},
{"q02",{{64u,7456u},{128u,7520u},{192u,7584u},{256u,7648u}}},
{"q03",{{15u,60u},{25u,64u},{35u,68u},{45u,72u}}},
{"q04",{{73600u,64u},{74240u,128u},{74880u,192u},{75520u,256u}}},
{"q05",{{640u,1280u},{704u,1408u},{768u,1536u},{832u,1664u}}},
{"q06",{{34016u,192u},{34080u,256u},{34144u,320u},{34208u,384u}}},
{"q07",{{64u,128u},{128u,192u},{192u,256u},{256u,320u}}},
{"q08",{{1792u,64u},{2048u,128u},{2304u,192u},{2560u,256u}}},
{"q09",{{7488u,128u},{7552u,192u},{7616u,256u},{7680u,320u}}},
{"q10",{{76312u,49352u},{89408u,63456u},{89560u,55688u},{81560u,51720u}}},
{"q11",{{27200u,13600u},{27744u,14144u},{28288u,14688u},{28832u,15232u}}},
{"q12",{{45082u,21928u},{44785u,29320u},{43520u,36712u},{44059u,44104u}}},
{"q13",{{3378u,28658u},{3803u,31850u},{3459u,30821u},{3616u,30282u}}},
{"q14",{{3243u,12891u},{3307u,12895u},{3371u,12899u},{3435u,12903u}}},
{"q15",{{4294967295u,4043u},{4294967238u,4036u},{4294967245u,4093u},{4294967252u,4086u}}},
{"q16",{{4269756871u,20480u},{4252984007u,24576u},{4236211143u,28672u},{4219438279u,32768u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Best {
    uint value;
    uint index;
};

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint ones = simd_sum(1u);
    uint weighted = simd_sum(c + 2u);
    uint lane = simd_prefix_exclusive_sum(1u);
    if (lane == 0u) {
        atomic_fetch_add_explicit(&o[0], ones, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
    }
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint x = uint(a[i]) + 1u + c;
    uint lane = simd_prefix_exclusive_sum(1u);
    uint excl = simd_prefix_exclusive_sum(x);
    uint incl = simd_prefix_inclusive_sum(x);
    uint max_lane = simd_max(lane);
    if (lane == 0u) {
        atomic_fetch_add_explicit(&o[0], (max_lane + 1u) * (c + 1u), memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&o[1], incl - excl, memory_order_relaxed);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg_max[16];
    threadgroup uint tg_min[16];
    tg_max[l] = simd_max(l);
    tg_min[l] = simd_min(l);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint gmax = 0u;
        uint gmin = 15u;
        for (uint t = 0u; t < 16u; t++) {
            gmax = max(gmax, tg_max[t]);
            gmin = min(gmin, tg_min[t]);
        }
        atomic_fetch_max_explicit(&o[0], gmax + 10u * c, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], gmax - gmin + c, memory_order_relaxed);
    }
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint v = 1000u + g * 100u + c * 10u;
    uint bc = simd_broadcast_first(v);
    atomic_fetch_add_explicit(&o[0], bc, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], bc == v ? c + 1u : 0u, memory_order_relaxed);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    bool t = uint(a[i]) < 256u;
    bool all = simd_all(t);
    bool any = simd_any(t);
    atomic_fetch_add_explicit(&o[0], all ? 10u + c : 0u, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], any ? 20u + 2u * c : 0u, memory_order_relaxed);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint lane = simd_prefix_exclusive_sum(1u);
    uint v = 500u + i + c;
    uint sh = simd_shuffle(v, ushort(lane));
    atomic_fetch_add_explicit(&o[0], sh, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], sh == v ? c + 3u : 0u, memory_order_relaxed);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint total = simd_sum(1u);
    uint lane = simd_prefix_exclusive_sum(1u);
    ulong mask = ulong((simd_vote::vote_t)simd_ballot(true));
    mask &= (1ul << total) - 1ul;
    uint pc = uint(popcount(mask));
    if (lane == 0u) {
        atomic_fetch_add_explicit(&o[0], pc * (c + 1u), memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&o[1], pc == total ? c + 2u : 0u, memory_order_relaxed);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint qs = quad_sum(7u + c);
    atomic_fetch_add_explicit(&o[0], qs, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], qs == 4u * (7u + c) ? c + 1u : 0u, memory_order_relaxed);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint v = 100u + (l & 3u) + 10u * g + c;
    uint bc = quad_broadcast(v, 2);
    atomic_fetch_add_explicit(&o[0], bc, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], bc == 102u + 10u * g + c ? c + 2u : 0u, memory_order_relaxed);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    tg[l] = (uint(a[i]) + 61u * c) & 255u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint k = 2u; k <= 16u; k <<= 1u) {
        for (uint j = k >> 1u; j > 0u; j >>= 1u) {
            uint partner = l ^ j;
            if (partner > l) {
                uint x = tg[l];
                uint y = tg[partner];
                uint lo = min(x, y);
                uint hi = max(x, y);
                bool asc = (l & k) == 0u;
                tg[l] = asc ? lo : hi;
                tg[partner] = asc ? hi : lo;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }
    if (l == 0u) {
        uint sum0 = 0u;
        uint sum1 = 0u;
        for (uint t = 0u; t < 16u; t++) {
            sum0 += tg[t] * (t + 1u);
            sum1 += tg[t] * (16u - t);
        }
        atomic_fetch_add_explicit(&o[0], sum0, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sum1, memory_order_relaxed);
    }
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    uint x = l < 8u ? l * 10u + c : (l - 8u) * 10u + 5u + c;
    uint rank = l < 8u ? l : l - 8u;
    for (uint t = 0u; t < 8u; t++) {
        uint other = l < 8u ? t * 10u + 5u + c : t * 10u + c;
        if (other < x || (other == x && l >= 8u)) {
            rank++;
        }
    }
    tg[rank] = x;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint sum0 = 0u;
        uint sum1 = 0u;
        for (uint t = 0u; t < 16u; t++) {
            sum0 += tg[t] * (t + 1u);
            sum1 += tg[t] * (16u - t);
        }
        atomic_fetch_add_explicit(&o[0], sum0, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sum1, memory_order_relaxed);
    }
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint x = uint(a[i]);
    uint y = (((b[i] / 1000u) * 3u + c) % 11u) + 1u;
    uint z = (i % 5u) + 1u + c;
    uint p0 = simd_sum(x * y);
    uint p1 = simd_sum(x * z);
    uint lane = simd_prefix_exclusive_sum(1u);
    if (lane == 0u) {
        atomic_fetch_add_explicit(&o[0], p0, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], p1, memory_order_relaxed);
    }
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tg[16];
    uint v = (l * 5u + g * 3u + c * 2u) % 9u;
    tg[l] = v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint mx = 0u;
    for (uint t = 0u; t < 16u; t++) {
        mx = max(mx, tg[t]);
    }
    uint w = 1u << (v + 8u - mx);
    atomic_fetch_add_explicit(&o[0], w, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], w * (l + 1u), memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Best tg[16];
    int d1 = int(i) - 20;
    if (d1 < 0) {
        d1 = -d1;
    }
    int d2 = int(i) - 44;
    if (d2 < 0) {
        d2 = -d2;
    }
    tg[l].value = uint(50 - min(d1, d2)) + c;
    tg[l].index = i;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 8u; stride > 0u; stride >>= 1u) {
        if (l < stride) {
            Best other = tg[l + stride];
            if (other.value > tg[l].value || (other.value == tg[l].value && other.index < tg[l].index)) {
                tg[l] = other;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0u) {
        atomic_fetch_max_explicit(&o[0], (tg[0].value << 6u) | (63u - tg[0].index), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], tg[0].index * 100u + tg[0].value, memory_order_relaxed);
    }
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint key = (i * 29u + c * 11u) % 64u;
    uint packed = (key << 6u) | i;
    atomic_fetch_max_explicit(&o[0], ~packed, memory_order_relaxed);
    atomic_fetch_max_explicit(&o[1], packed, memory_order_relaxed);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint v = 0x80u | ((c + 1u) << 8u) | (i & 7u) | ((i & 8u) ? 0x40u : 0u) | (i == 63u ? ((c + 5u) << 12u) : 0u);
    atomic_fetch_or_explicit(&o[0], v | ((~v & 0xFFFFu) << 16u), memory_order_relaxed);
    atomic_fetch_xor_explicit(&o[1], v, memory_order_relaxed);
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

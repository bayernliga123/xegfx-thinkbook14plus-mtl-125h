// thr4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{5440u,2406u},{5504u,2410u},{5568u,2414u},{5632u,2418u}}},
{"q02",{{11296u,760u},{11360u,764u},{11424u,768u},{11488u,772u}}},
{"q03",{{3136u,256u},{3200u,260u},{3264u,264u},{3328u,268u}}},
{"q04",{{24768u,1324u},{25728u,1384u},{26688u,1444u},{27648u,1504u}}},
{"q05",{{19072u,88u},{19840u,92u},{20608u,96u},{21376u,100u}}},
{"q06",{{2080u,260u},{2144u,268u},{2208u,276u},{2272u,284u}}},
{"q07",{{736u,160u},{800u,224u},{864u,288u},{928u,352u}}},
{"q08",{{8781984u,917604u},{12976288u,1179748u},{17170592u,1441892u},{21364896u,1704036u}}},
{"q09",{{10028u,206u},{10428u,210u},{10828u,214u},{11228u,218u}}},
{"q10",{{604u,550u},{608u,614u},{612u,678u},{616u,742u}}},
{"q11",{{2017088u,7392u},{2017152u,7520u},{2017216u,7648u},{2017280u,7776u}}},
{"q12",{{8608u,512u},{15008u,912u},{21408u,1312u},{27808u,1712u}}},
{"q13",{{512u,320u},{512u,352u},{512u,320u},{512u,288u}}},
{"q14",{{77888u,4868u},{78016u,4876u},{78144u,4884u},{78272u,4892u}}},
{"q15",{{768u,736u},{768u,800u},{832u,800u},{832u,864u}}},
{"q16",{{1504u,17504u},{7904u,23904u},{14304u,30304u},{20704u,36704u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct SharedItem { float3 v; uint n; ushort2 w; };
struct Bag { uint x; uint y; float z; };
static void add_to(threadgroup uint *p, uint v) { *p += v; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup SharedItem t[16];
    t[l].v = float3(float(l + 1u), float(l + 2u), float(l + 3u));
    t[l].n = b[i] / 1000u;
    t[l].w = ushort2(ushort(l + 5u), ushort(20u - l));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    SharedItem v = t[(l + 1u) & 15u];
    uint val = uint(v.v.x + v.v.y + v.v.z) + v.n + uint(v.w.x) + uint(v.w.y) + c;
    atomic_fetch_add_explicit(&o[0], val, memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], uint(v.w.x) * 100u + g + c, memory_order_relaxed);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[4][4];
    uint row = l >> 2u;
    uint col = l & 3u;
    t[row][col] = (row + 1u) * 10u + col + 100u * g + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], t[col][row], memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], t[3][0], memory_order_relaxed);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = l + 1u + 10u * g + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    add_to(&t[(l + 1u) & 15u], (l + 1u) * 3u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], t[l], memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], t[0], memory_order_relaxed);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint x[16];
    threadgroup uint y[16];
    x[l] = l + 1u + 10u * g;
    y[l] = 0u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint pass = 0u; pass < 4u; pass++) {
        if ((pass & 1u) == 0u) y[l] = x[(l + 1u) & 15u] * 2u + pass + c;
        else x[l] = y[(l + 1u) & 15u] * 2u + pass + c;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    atomic_fetch_add_explicit(&o[0], x[l], memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], x[0], memory_order_relaxed);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = l + 1u + 10u * g + c;
    uint total = 0u;
    for (uint outer = 0u; outer < 3u; outer++) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint inner = 0u; inner < 4u; inner++) total += t[(l + outer + inner) & 15u];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        t[l] += outer + 1u;
    }
    atomic_fetch_add_explicit(&o[0], total, memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], t[0], memory_order_relaxed);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = b[i] / 1000u + 1u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint total = 0u;
    for (uint k = 0u; k < 16u; k++) total += t[k];
    if (l == 0u) atomic_fetch_add_explicit(&o[0], total, memory_order_relaxed);
    if (l == 15u) atomic_fetch_add_explicit(&o[1], t[0] + t[15], memory_order_relaxed);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint p = simd_prefix_exclusive_sum(1u);
    uint w = simd_sum(1u);
    if (p == 0u) {
        atomic_fetch_add_explicit(&o[0], w * (10u + c + g), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w * (g + 1u + c), memory_order_relaxed);
    }
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint mx;
    threadgroup atomic_uint mn;
    if (l == 0u) {
        atomic_store_explicit(&mx, 0u, memory_order_relaxed);
        atomic_store_explicit(&mn, 0xFFFFFFFFu, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint packed = (((l + 1u) * (c + 2u) + g) << 16u) | (i + 1u);
    atomic_fetch_max_explicit(&mx, packed, memory_order_relaxed);
    atomic_fetch_min_explicit(&mn, packed, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        atomic_fetch_add_explicit(&o[0], atomic_load_explicit(&mx, memory_order_relaxed), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&mn, memory_order_relaxed), memory_order_relaxed);
    }
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint flag;
    if (l == 0u) atomic_store_explicit(&flag, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint old = atomic_exchange_explicit(&flag, 1u, memory_order_relaxed);
    if (old == 0u) {
        atomic_fetch_add_explicit(&o[0], 1000u * (g + 1u) + 100u * c + 7u, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], 50u + g + c, memory_order_relaxed);
    }
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint counter;
    if (l == 0u) atomic_store_explicit(&counter, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&counter, l + 1u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint v = atomic_load_explicit(&counter, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[0], v + 10u * g + c, memory_order_relaxed);
        atomic_store_explicit(&counter, 0u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&counter, 16u - l + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint v = atomic_load_explicit(&counter, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], v + g, memory_order_relaxed);
    }
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    s[i] = uint(a[i]) + 2u * c;
    atomic_fetch_add_explicit(&o[0], b[i] + c, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], s[i], memory_order_relaxed);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup half4 t[16];
    t[l] = half4(half(float(l + 1u)), half(0.5f), half(float(g + 1u)), half(float(c + 1u)));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    half4 v = t[(l + 1u) & 15u];
    uint val = uint(round(float(v.x) + float(v.y) * 2.0f + float(v.z) * 10.0f + float(v.w) * 100.0f));
    atomic_fetch_add_explicit(&o[0], val, memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], val, memory_order_relaxed);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup bool t[16];
    t[l] = ((l + c) % 4u) < 2u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint cnt = 0u;
    for (uint k = 0u; k < 16u; k++) if (t[k]) cnt++;
    atomic_fetch_add_explicit(&o[0], cnt, memory_order_relaxed);
    if (t[(l + 1u) & 15u]) atomic_fetch_add_explicit(&o[1], l + 1u + g, memory_order_relaxed);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Bag t[16];
    t[l].x = l + 1u + 10u * g;
    t[l].y = 100u - l + c;
    t[l].z = float(l) + 0.5f;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    Bag v = t[(l + 1u) & 15u];
    v.x += 1000u;
    v.y *= 2u;
    v.z += 0.5f;
    t[(l + 1u) & 15u] = v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint val = t[l].x + t[l].y + uint(t[l].z);
    atomic_fetch_add_explicit(&o[0], val, memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], val, memory_order_relaxed);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = l + 1u + 10u * g + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (((l + c) & 1u) != 0u) return;
    atomic_fetch_add_explicit(&o[0], t[(l + 1u) & 15u], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], t[l], memory_order_relaxed);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint4 t[4];
    if ((l & 3u) == 0u) {
        uint base = l + 10u * g + 100u * c;
        t[l >> 2u] = uint4(base + 1u, base + 2u, base + 3u, base + 4u);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint4 v = t[l >> 2u];
    uint val = ((l & 3u) == 0u) ? v.x : (((l & 3u) == 1u) ? v.y : (((l & 3u) == 2u) ? v.z : v.w));
    atomic_fetch_add_explicit(&o[0], val, memory_order_relaxed);
    if ((l & 3u) == 0u) atomic_fetch_add_explicit(&o[1], v.x + v.y + v.z + v.w + 1000u, memory_order_relaxed);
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

// thr8: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{5086u,2040u},{5250u,2516u},{5414u,2992u},{5578u,3468u}}},
{"q02",{{17632u,6428u},{17632u,6164u},{17632u,5900u},{17632u,5380u}}},
{"q03",{{7504u,18800u},{7664u,19520u},{7824u,20240u},{7984u,20960u}}},
{"q04",{{15808u,64544u},{16832u,76000u},{17856u,75104u},{18880u,65824u}}},
{"q05",{{1880u,5440u},{1944u,5984u},{2008u,6528u},{2072u,7072u}}},
{"q06",{{290u,243u},{264u,222u},{258u,199u},{302u,243u}}},
{"q07",{{7231u,8653u},{7299u,9438u},{7367u,9470u},{7179u,9246u}}},
{"q08",{{7872u,1284u},{7872u,1380u},{7872u,1476u},{7872u,1572u}}},
{"q09",{{3974u,1378u},{3706u,1438u},{4994u,1506u},{4726u,1582u}}},
{"q10",{{4032u,17312u},{4096u,17584u},{4160u,17856u},{4224u,18128u}}},
{"q11",{{1600u,10880u},{1664u,11424u},{1728u,11968u},{1792u,12512u}}},
{"q12",{{8032u,1732u},{14816u,3040u},{8032u,1676u},{14816u,2728u}}},
{"q13",{{7392u,67072u},{480u,3680u},{96u,816u},{256u,2176u}}},
{"q14",{{954272u,1003104u},{945792u,1060672u},{1003104u,987168u},{1060672u,978688u}}},
{"q15",{{7392u,18240u},{13792u,34240u},{20192u,50240u},{26592u,66240u}}},
{"q16",{{2560u,3008u},{2656u,3008u},{2688u,3008u},{2656u,3008u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Box { uint v[4]; uint tag; };
struct Item { uint key; uint val; };
struct Pair { uint x; uint y; };

static uint sum_box(threadgroup Box &box) {
    return box.v[0] + box.v[1] * 2u + box.v[2] * 3u + box.v[3] * 4u + box.tag;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Box box;
    if (l < 4u) box.v[l] = uint(a[i]) + c * 10u + l * 100u;
    if (l == 4u) box.tag = uint(a[100u + g]) + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint sum = box.tag;
        for (uint k = 0u; k < 4u; k++) sum += box.v[k];
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], box.v[c] + box.tag * 2u, memory_order_relaxed);
    }
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Item items[16];
    items[l].key = (l * 7u + c * 3u) % 16u;
    items[l].val = uint(a[i]) + l * 10u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint phase = 0u; phase < 16u; phase++) {
        uint first = (phase % 2u == 0u) ? 0u : 1u;
        if (l >= first && ((l - first) % 2u == 0u) && l + 1u < 16u) {
            if (items[l].key > items[l + 1u].key) {
                Item tmp = items[l];
                items[l] = items[l + 1u];
                items[l + 1u] = tmp;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0u) {
        uint sum = 0u;
        for (uint k = 0u; k < 16u; k++) sum += items[k].key * (k + 1u) + items[k].val;
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], items[c].val + items[15u - c].key * 100u, memory_order_relaxed);
    }
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Pair pairs[8];
    if (l < 8u) pairs[l].x = uint(a[i]) + c * 5u;
    else pairs[l - 8u].y = uint(a[i + 64u]) + l;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8u) {
        atomic_fetch_add_explicit(&o[0], pairs[l].x + pairs[l].y, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], pairs[l].x * (l + 1u) + pairs[l].y, memory_order_relaxed);
    }
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Box shared[16];
    Box local;
    for (uint k = 0u; k < 4u; k++) local.v[k] = uint(a[i + k * 64u]) + k;
    local.tag = uint(a[i + 128u]) + c * 7u;
    shared[l] = local;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint src = (l + 1u + c) % 16u;
    atomic_fetch_add_explicit(&o[0], shared[src].v[c] + shared[src].tag, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], shared[src].v[(c + 1u) % 4u] * (l + 1u), memory_order_relaxed);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup float3 fv[16];
    fv[l] = float3(float(uint(a[i]) % 32u), float(l + c), float(g * 3u + (l % 5u)));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        float sum = 0.0f;
        float weighted = 0.0f;
        for (uint k = 0u; k < 16u; k++) {
            sum += fv[k].x + fv[k].y + fv[k].z;
            weighted += fv[k].y * float(k + 1u);
        }
        atomic_fetch_add_explicit(&o[0], uint(sum), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], uint(weighted), memory_order_relaxed);
    }
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup bool flags[16];
    flags[l] = ((l + c) % 3u == 0u) || (uint(a[i]) > 200u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint count = 0u;
        uint weighted = 0u;
        for (uint k = 0u; k < 16u; k++) {
            if (flags[k]) { count++; weighted += k + 1u; }
        }
        atomic_fetch_add_explicit(&o[0], count * 10u + c, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
    }
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Box box;
    if (l < 4u) box.v[l] = (b[g * 4u + l] % 251u) + c;
    if (l == 4u) box.tag = uint(a[50u + g * 10u + c]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint total = sum_box(box);
        atomic_fetch_add_explicit(&o[0], total, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], total + box.v[c] * 3u, memory_order_relaxed);
    }
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint arr[16];
    arr[l] = uint(a[i]) + l;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        threadgroup uint *p = arr;
        uint sum = 0u;
        for (uint k = 0u; k < 16u; k++) { sum += *p; p++; }
        p = arr + c;
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], *p + *(p + 8u) * 2u, memory_order_relaxed);
    }
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint arr[16];
    arr[l] = (b[l] % 389u) + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        threadgroup uint *p = &arr[10u + c];
        threadgroup uint *q = &arr[3];
        uint diff = uint(p - q);
        atomic_fetch_add_explicit(&o[0], diff * 100u + *p, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], *q + diff * diff, memory_order_relaxed);
    }
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup half hv[16];
    hv[l] = half(float(uint(a[i]) % 64u)) + half(float(c)) * half(0.5f);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        float sum = 0.0f;
        float weighted = 0.0f;
        for (uint k = 0u; k < 16u; k++) {
            sum += float(hv[k]);
            weighted += float(hv[k]) * float(k + 1u);
        }
        atomic_fetch_add_explicit(&o[0], uint(sum * 2.0f), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], uint(weighted), memory_order_relaxed);
    }
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup packed_float3 pf[16];
    pf[l] = packed_float3(float(l * 2u + c), float(uint(a[i]) % 16u), float(g + 1u));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        float sum = 0.0f;
        float weighted = 0.0f;
        for (uint k = 0u; k < 16u; k++) {
            sum += pf[k].x + pf[k].y + pf[k].z;
            weighted += pf[k].x * float(k + 1u);
        }
        atomic_fetch_add_explicit(&o[0], uint(sum), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], uint(weighted), memory_order_relaxed);
    }
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint x[16];
    threadgroup uint y[16];
    x[l] = uint(a[i]) + 10u;
    y[l] = uint(a[i + 128u]) + 100u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = ((c & 1u) != 0u) ? y : x;
    if (l == 0u) {
        uint sum = 0u;
        for (uint k = 0u; k < 16u; k++) sum += p[k];
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], p[c] + p[15u - c] * 2u, memory_order_relaxed);
    }
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint4 vec[16];
    vec[l] = uint4(uint(a[i]), l, g, c + 1u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint lane = vec[(l + 5u) % 16u][c];
    atomic_fetch_add_explicit(&o[0], lane, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], lane * (l + 1u), memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uchar bytes[32];
    bytes[l] = a[i + c];
    bytes[l + 16u] = a[i + 64u + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(bytes);
        uint lo = 0u;
        uint hi = 0u;
        for (uint k = 0u; k < 8u; k++) { lo += w[k] & 0xFFFFu; hi += w[k] >> 16u; }
        atomic_fetch_add_explicit(&o[0], lo, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], hi, memory_order_relaxed);
    }
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint inbox[16];
    inbox[l] = uint(a[i]) + c * 100u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint received = inbox[(l + 15u) % 16u];
    atomic_fetch_add_explicit(&o[0], received, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], received * ((l % 4u) + 1u), memory_order_relaxed);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint counters[4];
    if (l < 4u) atomic_store_explicit(&counters[l], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&counters[(l + c) % 4u], uint(a[i]) % 32u + 1u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint sum = 0u;
        for (uint k = 0u; k < 4u; k++)
            sum += atomic_load_explicit(&counters[k], memory_order_relaxed) * (k + 1u);
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1],
            atomic_load_explicit(&counters[c], memory_order_relaxed) +
            atomic_load_explicit(&counters[(c + 1u) % 4u], memory_order_relaxed) * 10u,
            memory_order_relaxed);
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

// thr7: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{7392u,32640u},{7904u,32640u},{8416u,32640u},{8928u,32640u}}},
{"q02",{{518003936u,61696u},{522198240u,62016u},{526392544u,62336u},{530586848u,62656u}}},
{"q03",{{2017088u,2017088u},{2017152u,2017088u},{2017216u,2017088u},{2017280u,2017088u}}},
{"q04",{{2044640u,27552u},{2044768u,27552u},{2044896u,27552u},{2045024u,27552u}}},
{"q05",{{4000u,19232u},{4064u,19552u},{4128u,19872u},{4192u,20192u}}},
{"q06",{{15488u,8096u},{15552u,8096u},{15616u,8096u},{15680u,8096u}}},
{"q07",{{1267088u,11447968u},{1267152u,11209648u},{1267216u,11003552u},{1267280u,10829680u}}},
{"q08",{{7584u,66304u},{7840u,68832u},{8160u,72352u},{8544u,76864u}}},
{"q09",{{272u,152u},{280u,152u},{288u,152u},{296u,152u}}},
{"q10",{{4448u,49456u},{4992u,55440u},{5536u,61424u},{6080u,67408u}}},
{"q11",{{2017088u,771u},{2017152u,775u},{2017216u,779u},{2017280u,783u}}},
{"q12",{{410112u,2264832u},{440832u,2435328u},{471552u,2605824u},{502272u,2776320u}}},
{"q13",{{32640u,147584u},{58240u,262784u},{83840u,377984u},{109440u,493184u}}},
{"q14",{{2017088u,3044u},{2017152u,3108u},{2017216u,3075u},{2017280u,3139u}}},
{"q15",{{3712u,445u},{4320u,474u},{4992u,451u},{5600u,480u}}},
{"q16",{{34176u,321728u},{35456u,332608u},{36736u,343488u},{38016u,354368u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Mix { uchar x; ushort y; uint z; float w; };

static uint sum_tg(threadgroup const uint *p, uint n) {
    uint total = 0u;
    for (uint k = 0u; k < n; k++) total += p[k];
    return total;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    uint base = g * 16u + l;
    t[l] = uint(a[base]) | (uint(a[base + 64u]) << 8) | (uint(a[base + 128u]) << 16) | (uint(a[base + 192u]) << 24);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uchar4 *v = reinterpret_cast<threadgroup uchar4 *>(t);
    uchar4 q = v[l];
    uint comp = c == 0u ? uint(q.x) : (c == 1u ? uint(q.y) : (c == 2u ? uint(q.z) : uint(q.w)));
    atomic_fetch_add_explicit(&o[0], comp, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], uint(q.x) + uint(q.y) + uint(q.z) + uint(q.w), memory_order_relaxed);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup ushort t[32];
    t[2u * l] = ushort(a[i]);
    t[2u * l + 1u] = ushort(uint(a[i + 64u]) + c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *u = reinterpret_cast<threadgroup uint *>(t);
    uint x = u[l];
    atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], (x & 0xffffu) * 3u + (x >> 16) * 5u, memory_order_relaxed);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup ulong t[16];
    t[l] = (ulong(b[i]) << 32) | ulong(b[i] + c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint2 *v = reinterpret_cast<threadgroup uint2 *>(t);
    uint2 q = v[(l + 5u) & 15u];
    atomic_fetch_add_explicit(&o[0], q.x, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], q.y, memory_order_relaxed);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Mix t[16];
    t[l].x = a[i];
    t[l].y = ushort(i * 10u + c);
    t[l].z = b[i] + c;
    t[l].w = float(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    Mix m = t[(l + 3u) & 15u];
    atomic_fetch_add_explicit(&o[0], uint(m.x) + uint(m.y) + m.z, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], uint(m.w * 10.0f) + uint(m.x), memory_order_relaxed);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup float4 t[16];
    if (l == 0u) {
        for (uint k = 0u; k < 16u; k++)
            t[k] = float4(float(k * 4u + g), float(k + c), float(g * 10u + k), 1.0f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float4 v = t[l];
    atomic_fetch_add_explicit(&o[0], uint(v.x + v.y + v.z + v.w), memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], uint(v.x * 3.0f + v.y * 5.0f + v.z * 7.0f + v.w * 11.0f), memory_order_relaxed);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[32];
    t[l] = uint(a[i]) + c;
    t[l + 16u] = (b[i] & 255u) + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        atomic_fetch_add_explicit(&o[0], sum_tg(t, 32u), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sum_tg(t + 16u, 16u), memory_order_relaxed);
    }
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint even[16];
    threadgroup uint odd[16];
    even[l] = uint(a[i]) + c;
    odd[l] = b[i] + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = (g & 1u) ? odd : even;
    uint v = p[(l + c) & 15u];
    atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], v * (l + 1u), memory_order_relaxed);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint x[16];
    threadgroup uint y[16];
    x[l] = uint(a[i]) + c;
    y[l] = 0u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *src = x;
    threadgroup uint *dst = y;
    for (uint pass = 0u; pass < 2u + c; pass++) {
        dst[l] = src[(l + 1u) & 15u] + pass + 1u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        threadgroup uint *tmp = src;
        src = dst;
        dst = tmp;
    }
    atomic_fetch_add_explicit(&o[0], src[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], src[l] * (l + 1u), memory_order_relaxed);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint hist[8];
    if (l < 8u) atomic_store_explicit(&hist[l], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&hist[((uint(a[i]) >> 4) + c) & 7u], 1u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8u) {
        uint n = atomic_load_explicit(&hist[l], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[0], n * (l + 1u), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], n * n, memory_order_relaxed);
    }
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = (uint(a[i]) & 15u) + c + 1u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint offset = 1u; offset < 16u; offset <<= 1) {
        uint v = l >= offset ? t[l - offset] : 0u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        t[l] += v;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    atomic_fetch_add_explicit(&o[0], t[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], t[l] * (l + 1u), memory_order_relaxed);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    threadgroup uint u[16];
    t[l] = b[i] + c;
    u[l] = uint(a[i]) + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 8u; stride > 0u; stride >>= 1) {
        if (l < stride) {
            t[l] += t[l + stride];
            u[l] = max(u[l], u[l + stride]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0u) {
        atomic_fetch_add_explicit(&o[0], t[0], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], u[0], memory_order_relaxed);
    }
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint A[64];
    threadgroup uint B[64];
    for (uint k = 0u; k < 4u; k++) {
        uint idx = l * 4u + k;
        uint row = idx / 8u;
        uint col = idx % 8u;
        A[idx] = row * 2u + col + g + c + 1u;
        B[idx] = col * 3u + row + 1u;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint k = 0u; k < 4u; k++) {
        uint idx = l * 4u + k;
        uint row = idx / 8u;
        uint col = idx % 8u;
        uint sum = 0u;
        for (uint m = 0u; m < 8u; m++) sum += A[row * 8u + m] * B[m * 8u + col];
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sum * (col + 1u), memory_order_relaxed);
    }
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[64];
    for (uint k = 0u; k < 4u; k++) {
        uint idx = l * 4u + k;
        t[idx] = uint(a[g * 64u + idx]) + c * 100u;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint k = 0u; k < 4u; k++) {
        uint idx = l * 4u + k;
        uint row = idx / 8u;
        uint col = idx % 8u;
        uint v = t[col * 8u + row];
        atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], v * (row + 1u), memory_order_relaxed);
    }
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint head;
    threadgroup uint queue[16];
    if (l == 0u) atomic_store_explicit(&head, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint slot = atomic_fetch_add_explicit(&head, 1u, memory_order_relaxed);
    queue[slot] = b[i] + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], queue[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], queue[l] % 97u, memory_order_relaxed);
    if (l == 0u)
        atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&head, memory_order_relaxed), memory_order_relaxed);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint flags[16];
    threadgroup uint vals[16];
    vals[l] = uint(a[i]) + c * 20u;
    flags[l] = (uint(a[i]) + c) & 1u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint prev = (l + 15u) & 15u;
    if (flags[prev] != 0u)
        atomic_fetch_add_explicit(&o[0], vals[prev], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], flags[l] * (l + 1u) + (flags[prev] != 0u ? vals[prev] % 13u : 0u), memory_order_relaxed);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[4][4];
    uint row = l / 4u;
    uint col = l % 4u;
    t[row][col] = uint(a[i]) + c * 10u + row * 100u + col;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint v = t[row][(col + 1u) & 3u] + t[(row + 1u) & 3u][col];
    atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], v * (l + 1u), memory_order_relaxed);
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

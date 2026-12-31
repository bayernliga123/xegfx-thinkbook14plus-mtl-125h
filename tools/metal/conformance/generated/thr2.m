// thr2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{8704u,64u},{9728u,64u},{10752u,64u},{11776u,64u}}},
{"q02",{{10752u,1024u},{11776u,1024u},{12800u,1024u},{13824u,1024u}}},
{"q03",{{1024u,576u},{2048u,576u},{3072u,576u},{4096u,576u}}},
{"q04",{{964u,4u},{1028u,4u},{1092u,4u},{1156u,4u}}},
{"q05",{{8704u,2304u},{17408u,4608u},{26112u,6912u},{34816u,9216u}}},
{"q06",{{18432u,672u},{19456u,800u},{20480u,928u},{21504u,1056u}}},
{"q07",{{544u,64u},{608u,64u},{672u,64u},{736u,64u}}},
{"q08",{{3264u,8704u},{3808u,9728u},{4352u,10752u},{4896u,11776u}}},
{"q09",{{16384u,64u},{17408u,64u},{18432u,64u},{19456u,64u}}},
{"q10",{{4096u,512u},{4608u,512u},{5120u,512u},{5632u,512u}}},
{"q11",{{3520u,640u},{3456u,576u},{3328u,512u},{3136u,448u}}},
{"q12",{{4608u,512u},{4608u,512u},{5632u,512u},{5632u,512u}}},
{"q13",{{8704u,1024u},{10752u,1024u},{12800u,1024u},{14848u,1024u}}},
{"q14",{{5120u,320u},{6144u,320u},{7168u,256u},{8192u,256u}}},
{"q15",{{64u,256u},{64u,256u},{0u,256u},{0u,320u}}},
{"q16",{{17408u,52224u},{20480u,80384u},{23552u,112640u},{26624u,148992u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    for (uint k = 0u; k < 16u; k++) sum += atomic_load_explicit(&t[k], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], 1u, memory_order_relaxed);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 2u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    uint k = 0u;
    for (; k < 16u; k++) sum += atomic_load_explicit(&t[k], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[0], sum + k, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], k, memory_order_relaxed);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], ((l * 7u) & 15u) + 1u + 16u * c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint best = 0u;
    uint idx = 0u;
    for (uint k = 0u; k < 16u; k++) {
        uint v = atomic_load_explicit(&t[k], memory_order_relaxed);
        if (v > best) { best = v; idx = k; }
    }
    atomic_fetch_add_explicit(&o[0], best, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], idx, memory_order_relaxed);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint v = 7u;
    if (l == 0u) {
        v = 0u;
        for (uint k = 0u; k < 16u; k++) v += atomic_load_explicit(&t[k], memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], l == 0u ? 1u : 0u, memory_order_relaxed);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], (l + 1u) * (c + 1u), memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint x = 0u;
    for (uint k = 0u; k < 8u; k++) x += atomic_load_explicit(&t[k], memory_order_relaxed);
    uint y = x;
    for (uint k = 8u; k < 16u; k++) x += atomic_load_explicit(&t[k], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint total = 0u;
    for (uint p = 0u; p < 2u; p++) {
        for (uint k = 0u; k < 16u; k++) total += atomic_load_explicit(&t[k], memory_order_relaxed);
        atomic_fetch_add_explicit(&t[l], c + 1u, memory_order_relaxed);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    atomic_fetch_add_explicit(&o[0], total, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&t[l], memory_order_relaxed), memory_order_relaxed);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    for (uint k = 0u; k < 16u; k++) sum += atomic_exchange_explicit(&t[k], 0u, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&t[l], memory_order_relaxed) + 1u, memory_order_relaxed);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    threadgroup uint p[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint run = 0u;
        for (uint k = 0u; k < 16u; k++) {
            run += atomic_load_explicit(&t[k], memory_order_relaxed);
            p[k] = run;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], p[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], p[15], memory_order_relaxed);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    uint k = 16u;
    for (; k > 0u; k--) sum += atomic_load_explicit(&t[k - 1u], memory_order_relaxed) + (16u - k);
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], k + 1u, memory_order_relaxed);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    uint n = 0u;
    for (uint k = 0u; k < 16u; k += 2u) {
        sum += atomic_load_explicit(&t[k], memory_order_relaxed);
        n++;
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], n, memory_order_relaxed);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    uint k = 0u;
    for (; k < 16u; k++) {
        uint v = atomic_load_explicit(&t[k], memory_order_relaxed);
        if (v > 10u) break;
        sum += v;
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], k, memory_order_relaxed);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    uint n = 0u;
    for (uint k = 0u; k < 16u; k++) {
        uint v = atomic_load_explicit(&t[k], memory_order_relaxed);
        if ((v & 1u) == 0u) sum += v;
        else n++;
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], n, memory_order_relaxed);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    atomic_store_explicit(&t[l], l + 1u + 2u * c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    for (uint k = 0u; k < 16u; k++) {
        sum += atomic_load_explicit(&t[k], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], 1u, memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_int t[16];
    atomic_store_explicit(&t[l], int(l) * 2 - 10 + int(c), memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int total = 0;
    uint n = 0u;
    for (uint k = 0u; k < 16u; k++) {
        int v = atomic_load_explicit(&t[k], memory_order_relaxed);
        total += v;
        if (v < 0) n++;
    }
    atomic_fetch_add_explicit(&o[0], uint(total), memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], n, memory_order_relaxed);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[4];
    if (l < 4u) atomic_store_explicit(&t[l], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint bin = (l < 2u + c) ? 0u : (l < 6u + c) ? 1u : (l < 11u + c) ? 2u : 3u;
    for (uint k = 0u; k < 4u; k++) {
        if (k == bin) atomic_fetch_add_explicit(&t[k], 1u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint idx = 4u;
    for (uint k = 0u; k < 4u; k++) {
        if (atomic_load_explicit(&t[k], memory_order_relaxed) > 3u) { idx = k; break; }
    }
    atomic_fetch_add_explicit(&o[0], idx, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&t[idx], memory_order_relaxed), memory_order_relaxed);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint t[16];
    threadgroup atomic_uint u[16];
    atomic_store_explicit(&t[l], l + 1u + c, memory_order_relaxed);
    atomic_store_explicit(&u[l], 16u - l + 2u * c, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0u;
    uint prod = 0u;
    for (uint k = 0u; k < 16u; k++) {
        uint x = atomic_load_explicit(&t[k], memory_order_relaxed);
        uint y = atomic_load_explicit(&u[k], memory_order_relaxed);
        sum += x + y;
        prod += x * y;
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], prod, memory_order_relaxed);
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

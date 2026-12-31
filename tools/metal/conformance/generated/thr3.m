// thr3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2017088u,252136u},{2017152u,252144u},{2017216u,252152u},{2017280u,252160u}}},
{"q02",{{55216u,126u},{55216u,166u},{55216u,206u},{55216u,246u}}},
{"q03",{{17809248u,32u},{17845248u,32u},{17605248u,32u},{18001248u,22u}}},
{"q04",{{64u,64u},{32u,128u},{24u,182u},{16u,256u}}},
{"q05",{{19520u,7360u},{25040u,9440u},{30560u,11520u},{36080u,13600u}}},
{"q06",{{164560u,14240u},{170000u,14720u},{175440u,15200u},{180880u,15680u}}},
{"q07",{{249u,121u},{204u,140u},{312u,120u},{186u,122u}}},
{"q08",{{8202114u,42u},{8488301u,43u},{8694301u,43u},{8202114u,42u}}},
{"q09",{{13168u,416u},{12384u,400u},{13184u,416u},{12992u,416u}}},
{"q10",{{153u,18u},{136u,16u},{255u,30u},{153u,18u}}},
{"q11",{{7392u,19888u},{7456u,20048u},{7520u,20208u},{7584u,20368u}}},
{"q12",{{14688u,41648u},{17712u,51904u},{20736u,62800u},{23760u,74336u}}},
{"q13",{{21120u,2720u},{33312u,4272u},{46592u,5952u},{60960u,7760u}}},
{"q14",{{42896u,5056u},{53104u,5696u},{60816u,6336u},{65648u,6976u}}},
{"q15",{{523u,4547u},{556u,4914u},{512u,4545u},{451u,3991u}}},
{"q16",{{486430144u,45568u},{486612224u,176128u},{485614656u,303104u},{485796736u,91136u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct SharedBlock { uint v[16]; uint scale; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint left = t[l > 0u ? l - 1u : 0u];
    uint right = t[l < 15u ? l + 1u : 15u];
    uint blurred = (left + 2u * t[l] + right) / 4u + c;
    atomic_fetch_add_explicit(&o[0], blurred, memory_order_relaxed);
    if (l == 0u || l == 15u) atomic_fetch_add_explicit(&o[1], blurred, memory_order_relaxed);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = ((l * 7u + 3u) & 15u) * 10u + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint k = 2u; k <= 16u; k <<= 1u) {
        for (uint j = k >> 1u; j > 0u; j >>= 1u) {
            uint p = l ^ j;
            if (p > l) {
                bool ascending = (l & k) == 0u;
                if ((t[l] > t[p]) == ascending) { uint tmp = t[l]; t[l] = t[p]; t[p] = tmp; }
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }
    atomic_fetch_add_explicit(&o[0], (l + 1u) * t[l], memory_order_relaxed);
    if (l == 3u + c) atomic_fetch_add_explicit(&o[1], t[l], memory_order_relaxed);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint src[16];
    threadgroup uint dst[16];
    threadgroup uint pref[16];
    src[l] = b[i];
    uint flag = ((b[i] >> (6u + c)) & 1u) == 0u ? 1u : 0u;
    pref[l] = flag;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 1u; stride < 16u; stride <<= 1u) {
        uint add = l >= stride ? pref[l - stride] : 0u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        pref[l] += add;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    uint total = pref[15];
    uint excl = pref[l] - flag;
    uint pos = flag != 0u ? excl : total + (l - excl);
    dst[pos] = src[l];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], (l + 1u) * dst[l], memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], total, memory_order_relaxed);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = (b[i] / 1000u) / (c + 1u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u || t[l] != t[l - 1u]) {
        uint len = 0u;
        while (l + len < 16u && t[l + len] == t[l]) len++;
        atomic_fetch_add_explicit(&o[0], 1u, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], len * len, memory_order_relaxed);
    }
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint m[16];
    threadgroup uint vec[4];
    m[l] = l + 1u + 16u * g;
    if (l < 4u) vec[l] = l + 2u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 4u) {
        uint row = 0u;
        for (uint col = 0u; col < 4u; col++) row += m[l * 4u + col] * vec[col];
        atomic_fetch_add_explicit(&o[0], (l + 1u) * row, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], row, memory_order_relaxed);
    }
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = i + 1u + c;
    uint own = t[l];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 1u; stride < 16u; stride <<= 1u) {
        uint add = l >= stride ? t[l - stride] : 0u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        t[l] += add;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    uint excl = t[l] - own;
    atomic_fetch_add_explicit(&o[0], (l + 1u) * excl, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], excl, memory_order_relaxed);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup atomic_uint best;
    if (l == 0u) atomic_store_explicit(&best, 0xFFFFFFFFu, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint value = ((uint)a[i] + c) % 23u;
    uint packed = (value << 6u) | i;
    atomic_fetch_min_explicit(&best, packed, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        uint p = atomic_load_explicit(&best, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[0], p, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], p & 63u, memory_order_relaxed);
    }
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint src[16];
    threadgroup uint dst[16];
    src[l] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint pos = 0u;
    for (uint k = 0u; k < l; k++) if (((g * 16u + k + c) % 3u) != 0u) pos++;
    if (((i + c) % 3u) != 0u) dst[pos] = src[l];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint total = 0u;
    for (uint k = 0u; k < 16u; k++) if (((g * 16u + k + c) % 3u) != 0u) total++;
    if (l < total) atomic_fetch_add_explicit(&o[0], (l + 1u) * dst[l], memory_order_relaxed);
    if (l == 0u) atomic_fetch_add_explicit(&o[1], total, memory_order_relaxed);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint list[16];
    threadgroup atomic_uint cnt;
    if (l == 0u) atomic_store_explicit(&cnt, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if ((((uint)a[i] + c) % 5u) < 2u) {
        uint pos = atomic_fetch_add_explicit(&cnt, 1u, memory_order_relaxed);
        list[pos] = i;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint n = atomic_load_explicit(&cnt, memory_order_relaxed);
    uint sum = 0u;
    for (uint k = 0u; k < n; k++) sum += list[k];
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], n, memory_order_relaxed);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint cur[16];
    threadgroup uint nxt[16];
    cur[l] = ((l * l + g + c) % 3u) == 0u ? 1u : 0u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint step = 0u; step < c + 1u; step++) {
        uint left = cur[(l + 15u) & 15u];
        uint right = cur[(l + 1u) & 15u];
        nxt[l] = (left + cur[l] + right >= 2u) ? 1u : 0u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        cur[l] = nxt[l];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    atomic_fetch_add_explicit(&o[0], (l + 1u) * cur[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], cur[l], memory_order_relaxed);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint t[16];
    t[l] = (uint)a[i] + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 8u; stride > 0u; stride >>= 1u) {
        if (l < stride) t[l] += t[l + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0u) {
        atomic_fetch_add_explicit(&o[0], t[0], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], (g + 1u) * t[0], memory_order_relaxed);
    }
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint2 t[16];
    if (l < 8u) t[l].x = i + c;
    else t[l - 8u].y = i + 10u * c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8u) {
        atomic_fetch_add_explicit(&o[0], (l + 1u) * (t[l].x + 2u * t[l].y), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], t[l].x * t[l].y, memory_order_relaxed);
    }
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup SharedBlock sh;
    sh.v[l] = (l + 1u) * (g + 1u) + c;
    if (l == 0u) sh.scale = c + 2u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], (l + 1u) * sh.v[(l + 5u) & 15u] * sh.scale, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], sh.v[l] * sh.scale, memory_order_relaxed);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint lut[16];
    if (l == 0u) {
        for (uint k = 0u; k < 16u; k++) lut[k] = k * k + 10u * c + g;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint value = lut[(l * 5u + c) & 15u];
    atomic_fetch_add_explicit(&o[0], (l + 1u) * value, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], value, memory_order_relaxed);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint v = b[i] + (uint)a[i] * (c + 1u);
    uint pc = (uint)popcount(v);
    atomic_fetch_add_explicit(&o[0], pc, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], (l + 1u) * pc, memory_order_relaxed);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    uint v = (b[i] * (c + 3u)) ^ ((uint)a[i] << 16u);
    atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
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

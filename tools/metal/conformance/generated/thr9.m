// thr9: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{86377503u,224267351u},{121308724u,259198572u},{156239945u,294129793u},{191171166u,329061014u}}},
{"q02",{{1213745208u,1481144392u},{1213745224u,1213745272u},{2018007112u,1213749320u},{2021148760u,944265288u}}},
{"q03",{{6464u,225984u},{6592u,230288u},{6464u,218208u},{6336u,207152u}}},
{"q04",{{496544u,9184976u},{496552u,9185096u},{496560u,9185216u},{496568u,9185336u}}},
{"q05",{{1082146304u,1140867712u},{1140867712u,1040202240u},{1040202240u,1115701504u},{1115701504u,973078528u}}},
{"q06",{{3907445986u,117834754u},{4025347306u,252513033u},{4160091121u,370414095u},{4277992184u,488249366u}}},
{"q07",{{1582780489u,3469197497u},{2172285804u,4058702812u},{2761791119u,336398079u},{3351296434u,925903138u}}},
{"q08",{{100050u,6422622u},{100800u,4293328870u},{101550u,3014754u},{102300u,2228258u}}},
{"q09",{{496544u,9680976u},{498160u,9708432u},{499776u,9735888u},{501392u,9763344u}}},
{"q10",{{1104412672u,1122238464u},{1110048768u,1124204544u},{1114243072u,1125253120u},{1117061120u,1107820544u}}},
{"q11",{{2425385072u,2425401520u},{2962264208u,4036006032u},{2427498640u,2423287952u},{2425393328u,2425393392u}}},
{"q12",{{66584600u,170459209u},{67502118u,188153943u},{85196852u,205848677u},{102891586u,223543411u}}},
{"q13",{{2425401520u,2425385072u},{2425393392u,2425393328u},{1888522416u,2962264304u},{2962264176u,1888522416u}}},
{"q14",{{32896u,16920u},{2155872256u,15312u},{128u,16264u},{2155905024u,17216u}}},
{"q15",{{722020129u,1508464129u},{722085666u,1508529666u},{722151203u,1508595203u},{722216740u,1508660740u}}},
{"q16",{{328798129u,1246316129u},{525409129u,1442927129u},{722020129u,1639538129u},{918631129u,1836149129u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct UShortBox { uint pad; ushort v[32]; };
struct UChar16Box { uint4 pad; uchar v[64]; };
struct UIntBox { uint v[16]; };
struct ULongUShortBox { ulong pad; ushort v[32]; };
struct HalfBox { uint pad; half v[32]; };
struct CharBox { uint pad; char v[32]; };
struct OffsetUCharBox { uint head; uchar v[32]; };
struct Short16Box { uint4 pad; short v[32]; };
struct FloatBox { float v[16]; };
struct UCharBox { uint pad; uchar v[64]; };
struct UShort2Box { uint pad; ushort2 v[16]; };
struct CopyBox { uint pad0; ushort src[32]; uint pad1; uchar dst[64]; };

static uint read_words(threadgroup uchar *p, uint idx) {
    threadgroup uint *w = reinterpret_cast<threadgroup uint *>(p);
    return w[idx] ^ w[idx + 4u];
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UShortBox box;
    for (uint j = l; j < 32u; j += 16u) box.v[j] = ushort(uint(a[j + c]) + (j << 8));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        uint idx = 2u + c;
        atomic_fetch_add_explicit(&o[0], w[idx], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[idx + 4u], memory_order_relaxed);
    }
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UChar16Box box;
    for (uint j = l; j < 64u; j += 16u) box.v[j] = a[j + 3u * c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        uint4 v = reinterpret_cast<threadgroup uint4 *>(box.v)[c];
        atomic_fetch_add_explicit(&o[0], v.x ^ v.z, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], v.y ^ v.w, memory_order_relaxed);
    }
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UIntBox box;
    threadgroup uchar4 *p = reinterpret_cast<threadgroup uchar4 *>(box.v);
    p[l] = uchar4(uchar(l * 3u + c), uchar(l * 5u + 1u), uchar(200u - l * 7u), a[l + 20u + c]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uchar *bytes = reinterpret_cast<threadgroup uchar *>(box.v);
        uint sum = 0u;
        uint weighted = 0u;
        for (uint k = 0u; k < 64u; k++) {
            uint x = uint(bytes[k]);
            sum += x;
            weighted += x * (k + 1u);
        }
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
    }
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup ULongUShortBox box;
    if (l < 8u) {
        threadgroup ulong *p = reinterpret_cast<threadgroup ulong *>(box.v);
        p[l] = ulong(b[l] + c) | (ulong(b[l + 8u]) << 16) |
               (ulong(b[l + 16u]) << 32) | (ulong(b[l + 24u]) << 48);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        uint sum = 0u;
        uint weighted = 0u;
        for (uint k = 0u; k < 32u; k++) {
            uint x = uint(box.v[k]);
            sum += x;
            weighted += x * (k + 1u);
        }
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
    }
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HalfBox box;
    for (uint j = l; j < 32u; j += 16u)
        box.v[j] = half(float((j * 3u + c) % 17u) * 0.25f);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        atomic_fetch_add_explicit(&o[0], w[1u + c], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[5u + c], memory_order_relaxed);
    }
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup CharBox box;
    for (uint j = l; j < 32u; j += 16u)
        box.v[j] = char(int((j * 37u + c * 11u) % 61u) - 30);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) {
        for (uint pass = 0u; pass < 32u; pass++) {
            for (uint k = 0u; k < 31u; k++) {
                if (box.v[k] > box.v[k + 1u]) {
                    char tmp = box.v[k];
                    box.v[k] = box.v[k + 1u];
                    box.v[k + 1u] = tmp;
                }
            }
        }
        if (g == 0u) {
            threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
            atomic_fetch_add_explicit(&o[0], w[c], memory_order_relaxed);
            atomic_fetch_add_explicit(&o[1], w[c + 4u], memory_order_relaxed);
        }
    }
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup OffsetUCharBox box;
    if (l == 0u) box.head = 0xDEADBEEFu + c;
    for (uint j = l; j < 32u; j += 16u) box.v[j] = a[j + 10u + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        atomic_fetch_add_explicit(&o[0], w[c], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[c + 4u], memory_order_relaxed);
    }
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Short16Box box;
    for (uint j = l; j < 32u; j += 16u)
        box.v[j] = short(int(a[j + c]) - 100 + int(j) * 10);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        short4 v = reinterpret_cast<threadgroup short4 *>(box.v)[c + 1u];
        int2 p = reinterpret_cast<threadgroup int2 *>(box.v)[c];
        uint x = uint(100000 + int(v.x) + 2 * int(v.y) + 3 * int(v.z) + 4 * int(v.w));
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], uint(p.x ^ p.y), memory_order_relaxed);
    }
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UIntBox box;
    box.v[l] = (b[l] + c) | ((b[l + 16u] + 100u * c) << 16);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup ushort *h = reinterpret_cast<threadgroup ushort *>(box.v);
        uint sum = 0u;
        uint weighted = 0u;
        for (uint k = 0u; k < 32u; k++) {
            uint x = uint(h[k]);
            sum += x;
            weighted += x * (k + 1u);
        }
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
    }
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup FloatBox box;
    box.v[l] = float(a[l * 3u + c]) * 0.5f + float(l * 2u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        atomic_fetch_add_explicit(&o[0], w[c + 2u], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[c + 9u], memory_order_relaxed);
    }
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UCharBox box;
    for (uint k = 0u; k < 4u; k++) box.v[l * 4u + k] = a[l * 4u + k + c * 7u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        atomic_fetch_add_explicit(&o[0], w[c] ^ w[c + 4u], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[c + 8u] ^ w[c + 12u], memory_order_relaxed);
    }
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UShort2Box box;
    box.v[l] = ushort2(ushort(a[l + c]), ushort(uint(a[l + 32u + c]) + (l << 8)));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        atomic_fetch_add_explicit(&o[0], w[c + 3u], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[c + 10u], memory_order_relaxed);
    }
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UCharBox box;
    for (uint j = l; j < 64u; j += 16u) box.v[j] = a[j + 5u + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        atomic_fetch_add_explicit(&o[0], read_words(box.v, c), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], read_words(box.v, 8u + c), memory_order_relaxed);
    }
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UCharBox box;
    for (uint j = l; j < 64u; j += 16u) box.v[j] = a[j * 2u + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        uint x = 0u;
        uint y = 0u;
        for (uint k = 0u; k < 16u; k++) {
            uint word = *w;
            x ^= word;
            y += (word & 255u) * (k + 1u);
            w++;
        }
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
    }
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UShortBox box;
    for (uint j = l; j < 32u; j += 16u) box.v[j] = ushort(b[j] + c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        threadgroup uint *w = reinterpret_cast<threadgroup uint *>(box.v);
        atomic_fetch_add_explicit(&o[0], w[5], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], w[11], memory_order_relaxed);
    }
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup CopyBox box;
    for (uint j = l; j < 32u; j += 16u) box.src[j] = ushort(b[j] + c * 1000u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *srcWords = reinterpret_cast<threadgroup uint *>(box.src);
    threadgroup uint *dstWords = reinterpret_cast<threadgroup uint *>(box.dst);
    dstWords[l] = srcWords[l];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (g == 0u && l == 0u) {
        atomic_fetch_add_explicit(&o[0], dstWords[c + 2u], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], dstWords[c + 9u], memory_order_relaxed);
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

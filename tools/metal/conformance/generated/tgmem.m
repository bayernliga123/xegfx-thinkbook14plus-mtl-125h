// tgmem: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{128u,552u},{136u,452u},{144u,552u},{144u,252u}}},
{"q02",{{28136u,6068u},{36136u,10068u},{44136u,14068u},{52136u,18068u}}},
{"q03",{{870u,1934u},{4454u,5518u},{8038u,9102u},{11622u,12686u}}},
{"q04",{{30u,4504u},{44u,4516u},{58u,4528u},{72u,4540u}}},
{"q05",{{1665u,6565u},{5025u,6565u},{3009u,6565u},{4065u,6565u}}},
{"q06",{{28136u,92136u},{36136u,100136u},{44136u,108136u},{52136u,116136u}}},
{"q07",{{498u,27674u},{1506u,196010u},{2514u,533690u},{706u,88906u}}},
{"q08",{{81034u,28017u},{83034u,25017u},{85034u,22017u},{87034u,19017u}}},
{"q09",{{6068u,36068u},{26068u,36068u},{46068u,36068u},{66068u,36068u}}},
{"q10",{{345u,345u},{1045u,972u},{1745u,1452u},{1677u,1017u}}},
{"q11",{{110u,1160u},{121u,1072u},{132u,1084u},{143u,1096u}}},
{"q12",{{3052u,1284u},{59108u,3300u},{115164u,5316u},{171220u,7332u}}},
{"q13",{{180u,324u},{220u,484u},{260u,676u},{300u,900u}}},
{"q14",{{1100u,160u},{1180u,1200u},{1260u,240u},{1340u,280u}}},
{"q15",{{7017u,9998u},{15034u,10007u},{24051u,10016u},{34068u,10025u}}},
{"q16",{{7033u,180u},{11037u,216u},{15041u,252u},{19045u,288u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct A { uint x; uint y; };
struct D { ushort u; uchar v; uchar w; uint z; };

__attribute__((noinline)) static uint sum_tg(threadgroup uint *p, uint n) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += p[i];
    return sum;
}

__attribute__((noinline)) static void add_ref(threadgroup uint &r, uint v) {
    r += v;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup atomic_uint h[8];
    for (uint i = 0u; i < 8u; i++) atomic_store_explicit(&h[i], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = 0u; i < 32u; i++) {
        uint idx = (uint(a[i + c * 16u]) >> 4u) & 7u;
        atomic_fetch_add_explicit(&h[idx], 1u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint hv[8];
    uint weighted = 0u;
    for (uint i = 0u; i < 8u; i++) {
        hv[i] = atomic_load_explicit(&h[i], memory_order_relaxed);
        weighted += hv[i] * (i + 1u);
    }
    o[0] = weighted;
    o[1] = hv[c] * 100u + hv[7u - c] * 10u + 32u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[8];
    for (uint i = 0u; i < 8u; i++) t[i] = b[i + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = 1u; i < 8u; i++) t[i] += t[i - 1u];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = t[7];
    o[1] = t[3];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint x[8];
    threadgroup uint y[8];
    threadgroup uint *src = x;
    threadgroup uint *dst = y;
    for (uint i = 0u; i < 8u; i++) src[i] = uint(a[i + c * 8u]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint pass = 0u; pass < 3u; pass++) {
        for (uint i = 0u; i < 8u; i++) dst[i] = src[i] * 3u + src[(i + 2u) & 7u] + pass;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        threadgroup uint *tmp = src;
        src = dst;
        dst = tmp;
    }
    o[0] = src[0];
    o[1] = src[7];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup A ta[4];
    threadgroup D td[4];
    for (uint i = 0u; i < 4u; i++) {
        ta[i].x = i + c + 1u;
        ta[i].y = (i + 1u) * (c + 2u);
        td[i].u = ushort(100u + i * 10u + c);
        td[i].v = uchar(i + 3u);
        td[i].w = uchar(c + 5u);
        td[i].z = 1000u + i + c;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum_a = 0u;
    uint sum_d = 0u;
    for (uint i = 0u; i < 4u; i++) {
        sum_a += ta[i].x + ta[i].y;
        sum_d += uint(td[i].u) + uint(td[i].v) + uint(td[i].w) + td[i].z;
    }
    o[0] = sum_a;
    o[1] = sum_d;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup ushort u[16];
    threadgroup uchar v[16];
    for (uint i = 0u; i < 16u; i++) {
        u[i] = ushort(a[i + 16u * c]);
        v[i] = uchar(b[i] & 255u);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum_u = 0u;
    uint sum_v = 0u;
    for (uint i = 0u; i < 15u; i++) {
        sum_u += uint(u[i]) + uint(u[i + 1u]);
        sum_v += uint(v[i]) + 2u * uint(v[i + 1u]);
    }
    o[0] = sum_u;
    o[1] = sum_v;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[16];
    for (uint i = 0u; i < 16u; i++) t[i] = b[i + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[0];
    uint sum_fwd = 0u;
    for (uint i = 0u; i < 8u; i++) sum_fwd += *p++;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    p = &t[15];
    uint sum_bwd = 0u;
    for (uint i = 0u; i < 8u; i++) sum_bwd += *p--;
    o[0] = sum_fwd;
    o[1] = sum_bwd;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[12];
    for (uint i = 0u; i < 12u; i++) t[i] = uint(a[i + c * 12u]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = t;
    threadgroup uint *end = t + 12;
    uint sum = 0u;
    uint sq = 0u;
    while (p != end) {
        uint v = *p++;
        sum += v;
        sq += v * v;
    }
    o[0] = sum;
    o[1] = sq;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[16];
    for (uint i = 0u; i < 16u; i++) t[i] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = &t[c + 2u];
    threadgroup uint *q = &t[c + 9u];
    threadgroup uint *r = &t[15u - c];
    uint diff_qp = uint(q - p);
    uint diff_rp = uint(r - p);
    o[0] = *p + *q + diff_qp * 10000u;
    o[1] = *r + diff_rp * 1000u;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint col = 0u; col < 4u; col++)
            t[r][col] = b[r * 4u + col + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint row_sum = 0u;
    for (uint col = 0u; col < 4u; col++) row_sum += t[c][col];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint col_sum = 0u;
    for (uint r = 0u; r < 4u; r++) col_sum += t[r][3u - c];
    o[0] = row_sum;
    o[1] = col_sum;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[10];
    for (uint i = 0u; i < 10u; i++) t[i] = uint(a[i + c * 10u]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = sum_tg(t, 10u);
    o[1] = sum_tg(t + c, 10u - c);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[8];
    for (uint i = 0u; i < 8u; i++) t[i] = (i + 1u) * 10u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    add_ref(t[c], 100u);
    add_ref(t[c + 4u], 1000u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = t[c];
    o[1] = t[c + 4u] + t[0];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[8];
    for (uint i = 0u; i < 8u; i++) t[i] = uint(a[c * 8u + i]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint k = 2u; k <= 8u; k <<= 1u) {
        for (uint j = k >> 1u; j > 0u; j >>= 1u) {
            for (uint i = 0u; i < 8u; i++) {
                uint l = i ^ j;
                if (l > i) {
                    bool up = ((i & k) == 0u);
                    if ((t[i] > t[l]) == up) {
                        uint tmp = t[i];
                        t[i] = t[l];
                        t[l] = tmp;
                    }
                }
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }
    uint weighted = 0u;
    for (uint i = 0u; i < 8u; i++) weighted += t[i] * (i + 1u);
    o[0] = t[0] * 1000u + t[7];
    o[1] = weighted;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float f[8];
    for (uint i = 0u; i < 8u; i++) f[i] = float(i + c + 1u) * 0.5f;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 4u; stride > 0u; stride >>= 1u) {
        for (uint i = 0u; i < stride; i++) f[i] += f[i + stride];
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    o[0] = uint(f[0] * 10.0f);
    o[1] = uint(f[0] * f[0]);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float4 v[4];
    for (uint i = 0u; i < 4u; i++)
        v[i] = float4(float(i + 1u), float(i + 2u), float(i + 3u), float(i + 4u)) + float(c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    v[c].y += 100.0f;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float lane_sum = v[c].x + v[c].y + v[c].z + v[c].w;
    float diag = v[0].x + v[1].y + v[2].z + v[3].w;
    o[0] = uint(lane_sum * 10.0f);
    o[1] = uint(diag * 10.0f);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint st[16];
    uint top = 0u;
    for (uint i = 0u; i < 8u; i++) st[top++] = b[i + c];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint popped = 0u;
    for (uint i = 0u; i < c + 1u; i++) popped += st[--top];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    st[top++] = 999u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = popped;
    o[1] = st[top - 1u] * 10u + top;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint m1[3][3];
    threadgroup uint m2[3][3];
    threadgroup uint m3[3][3];
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            m1[i][j] = i * 3u + j + 1u + c;
            m2[i][j] = (i == j) ? 2u : 1u;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            uint sum = 0u;
            for (uint k = 0u; k < 3u; k++) sum += m1[i][k] * m2[k][j];
            m3[i][j] = sum;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint total = 0u;
    for (uint i = 0u; i < 3u; i++)
        for (uint j = 0u; j < 3u; j++)
            total += m3[i][j];
    o[0] = m3[0][0] * 1000u + m3[2][2];
    o[1] = total;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

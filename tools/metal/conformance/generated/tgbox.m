// tgbox: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{8272u,4012u},{8276u,4080u},{8280u,4148u},{8284u,4216u}}},
{"q02",{{7392u,1020u},{7392u,1020u},{7392u,1020u},{7392u,1020u}}},
{"q03",{{11632u,4484u},{11648u,4384u},{11664u,4540u},{11680u,4696u}}},
{"q04",{{3072u,5072u},{3136u,5136u},{3200u,5200u},{3264u,5264u}}},
{"q05",{{11152u,3228u},{11220u,3272u},{11288u,3316u},{11356u,3360u}}},
{"q06",{{22856u,13040u},{22860u,13924u},{22864u,14808u},{22868u,15692u}}},
{"q07",{{960u,260u},{1024u,264u},{1088u,268u},{1152u,272u}}},
{"q08",{{8064u,8004u},{8128u,12008u},{8192u,16012u},{8256u,20016u}}},
{"q09",{{8352u,464u},{8352u,504u},{8352u,544u},{8352u,584u}}},
{"q10",{{7392u,1288u},{13792u,1316u},{7392u,1344u},{13792u,1372u}}},
{"q11",{{3936u,3936u},{3936u,3936u},{3936u,3936u},{3936u,3936u}}},
{"q12",{{560u,80u},{692u,108u},{824u,136u},{956u,164u}}},
{"q13",{{3968u,492u},{4032u,944u},{4096u,508u},{4160u,960u}}},
{"q14",{{7392u,464u},{7392u,492u},{7392u,520u},{7392u,548u}}},
{"q15",{{41800u,400u},{46244u,444u},{50736u,488u},{55276u,532u}}},
{"q16",{{34296u,396u},{34296u,316u},{34296u,492u},{34296u,492u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct HeadArr { uint head; uint v[16]; };
struct TwoArr { uint x[16]; uint y[16]; };
struct ItemArr { uint v[4]; uint tag; };
struct Inner { uint v[16]; };
struct Mid { Inner inner; };
struct Outer { Mid mid; uint tag; };
struct UShortBox { uint head; ushort v[16]; };
struct Float3Box { float3 v[16]; uint tag; };
struct HalfBox { uint head; half v[16]; };
struct BoolInt { bool flag; int v[16]; };
struct RevItem { uint v[4]; };
static uint sumU(threadgroup uint *p, uint n) { uint s = 0u; for (uint k = 0u; k < n; k++) s += *p++; return s; }
static void copyU(threadgroup uint *d, threadgroup uint *p, uint n) { for (uint k = 0u; k < n; k++) *d++ = *p++; }
static void addAt(threadgroup uint *p, uint idx, uint val) { p[idx] += val; }
static uint sumUS(threadgroup ushort *p, uint n) { uint s = 0u; for (uint k = 0u; k < n; k++) s += uint(*p++); return s; }
static half sumH(threadgroup half *p, uint n) { half s = half(0); for (uint k = 0u; k < n; k++) s += *p++; return s; }
static int sumI(threadgroup int *p, uint n) { int s = 0; for (uint k = 0u; k < n; k++) s += *p++; return s; }
static int diffP(threadgroup uint *p, threadgroup uint *q) { return int(q - p); }
static void addOut(device atomic_uint *o, uint x, uint y) { atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed); atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed); }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = 100u + c;
    box.v[l] = uint(a[i]) + l;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) addOut(o, sumU(box.v, 16u) + box.head, box.head * 10u + uint(a[c]));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup TwoArr box;
    box.x[l] = uint(a[i]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) copyU(box.y, box.x, 16u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) addOut(o, sumU(box.y, 16u), box.y[c] + box.y[15u - c]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup ItemArr items[4];
    items[l / 4u].v[l % 4u] = uint(a[i]);
    if ((l % 4u) == 0u) items[l / 4u].tag = (l / 4u) * 10u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) items[c].v[2] += 1000u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { uint t = 0u; for (uint k = 0u; k < 4u; k++) t += sumU(items[k].v, 4u) + items[k].tag; addOut(o, t, items[c].tag + items[c].v[2]); }
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = 0u;
    box.v[l] = (b[l] % 97u) + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { uint before = sumU(box.v, 16u); addAt(box.v, c, 500u); addOut(o, before, sumU(box.v, 16u)); }
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Outer box;
    if (l == 0u) box.tag = 700u + c;
    box.mid.inner.v[l] = uint(a[i]) + 2u * l + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) addOut(o, sumU(box.mid.inner.v, 16u) + box.tag, box.mid.inner.v[c] + box.tag);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup UShortBox box;
    if (l == 0u) box.head = 50u + c;
    box.v[l] = ushort(uint(a[i]) * 3u + l);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) addOut(o, sumUS(box.v, 16u) + box.head, uint(box.v[c]) * 10u + box.head);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Float3Box box;
    if (l == 0u) box.tag = 33u + c;
    box.v[l] = float3(float(l + c), float(uint(a[i]) % 16u), 2.0f);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup float3 *p = box.v; float3 t = float3(0.0f); for (uint k = 0u; k < 16u; k++) t += *p++; addOut(o, uint(t.x + t.y), uint(t.z) + box.tag); }
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = 0u;
    box.v[l] = (l + 1u) | ((c + 2u) << 8u) | (uint(a[i]) << 16u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup uchar *p = reinterpret_cast<threadgroup uchar *>(box.v); uint t = 0u; for (uint k = 0u; k < 64u; k++) t += uint(*p++); threadgroup uchar *q = reinterpret_cast<threadgroup uchar *>(box.v); addOut(o, t, uint(q[c * 4u + 1u]) * 1000u + uint(q[c * 4u])); }
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = 9u + c;
    box.v[l] = uint(a[i]) + l * 2u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup uint *p = &box.v[15]; uint t = 0u; for (uint k = 0u; k < 16u; k++) t += *p--; addOut(o, t, box.v[c] + box.head); }
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup TwoArr box;
    box.x[l] = uint(a[i]);
    box.y[l] = uint(a[i]) + 100u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup uint *p = ((c & 1u) != 0u) ? box.y : box.x; threadgroup uint *q = ((c & 1u) != 0u) ? box.x : box.y; addOut(o, sumU(p, 16u), sumU(q, 16u) / 16u + p[c]); }
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = c;
    box.v[l] = uint(a[i]) + l;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup uint *p = box.v; threadgroup uint *q = &box.v[1]; uint e = 0u; uint d = 0u; for (uint k = 0u; k < 8u; k++) { e += *p; p += 2; d += *q; q += 2; } addOut(o, e, d); }
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HalfBox box;
    if (l == 0u) box.head = 20u + c;
    box.v[l] = half(l) * half(0.5f) + half(c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) addOut(o, uint(sumH(box.v, 16u) * half(2.0f)) + box.head, uint(box.v[c] * half(4.0f)) + box.head);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup BoolInt box;
    if (l == 0u) box.flag = ((c % 2u) == 0u);
    box.v[l] = int(l) - 8 + int(c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) addOut(o, uint(sumI(box.v, 16u) + 1000), (box.flag ? 111u : 222u) + uint(box.v[c] + 20));
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = c;
    box.v[l] = uint(a[i]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup uint *p = box.v; threadgroup uint *q = &box.v[15]; uint t = 0u; while (p < q) { t += *p + *q; p++; q--; } addOut(o, t, box.v[c] + uint(int(q - p) + 10)); }
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup HeadArr box;
    if (l == 0u) box.head = c;
    box.v[l] = l * 10u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { threadgroup uint *p = box.v; threadgroup uint *q = &box.v[10u + c]; addOut(o, uint(diffP(p, q)) * 1000u + sumU(p, 10u + c), *q); }
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup RevItem r[3];
    if (l < 12u) r[l / 4u].v[l % 4u] = uint(a[i]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { RevItem tmp = r[0]; r[0] = r[2]; r[2] = tmp; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0u) { uint t = 0u; for (uint k = 0u; k < 3u; k++) { threadgroup uint *p = r[k].v; for (uint m = 0u; m < 4u; m++) t += (*p++) * (k * 4u + m + 1u); } addOut(o, t, r[c % 3u].v[c] + c); }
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

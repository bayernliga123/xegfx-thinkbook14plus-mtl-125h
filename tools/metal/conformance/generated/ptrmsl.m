// ptrmsl: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"p01",{{80u,80u},{198u,205u},{80u,94u},{198u,219u}}},
{"p02",{{220u,255u},{220u,255u},{130u,165u},{130u,165u}}},
{"p03",{{3u,31u},{0u,3u},{17u,45u},{0u,0u}}},
{"p04",{{27u,34u},{34u,34u},{0u,39u},{0u,39u}}},
{"p05",{{6161u,9759u},{1017u,0u},{13357u,16955u},{2017u,0u}}},
{"p06",{{1034u,2017u},{7034u,5017u},{13034u,8017u},{19034u,11017u}}},
{"p07",{{17u,2017u},{3017u,5017u},{6017u,8017u},{9017u,11017u}}},
{"p08",{{129280u,1346978363u},{128592u,2761791119u},{62368u,4176603875u},{126448u,1279606327u}}},
{"p09",{{24u,38u},{97u,111u},{225u,0u},{123u,137u}}},
{"p10",{{80u,101u},{94u,115u},{108u,129u},{122u,143u}}},
{"p11",{{2290226567u,39543u},{3233449520u,53936u},{4176606681u,2793u},{808019074u,16930u}}},
{"p12",{{11u,0u},{0u,66u},{5017u,0u},{0u,999u}}},
{"p13",{{225u,221u},{11u,204u},{0u,187u},{0u,170u}}},
{"p14",{{100u,400u},{20u,30u},{300u,200u},{40u,10u}}},
{"p15",{{59u,73u},{80u,94u},{101u,115u},{122u,136u}}},
{"p16",{{1u,0u},{1u,0u},{0u,10u},{0u,100u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void p01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = (c & 1u) ? a + 100 : a + 10;
    p += 1;
    o[0] = p[0];
    o[1] = p[c];
}

kernel void p02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = (c < 2u) ? a + 30 : a + 200;
    ++p;
    o[0] = p[0];
    o[1] = p[5];
}

kernel void p03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = (c & 1u) ? (device const uchar *)b : a;
    p += c;
    o[0] = p[0];
    o[1] = p[4];
}

kernel void p04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = (c < 2u) ? a + 40 : (device const uchar *)b + 40;
    o[0] = p[c];
    o[1] = p[1];
}

kernel void p05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *q = (c & 1u) ? (device const uchar *)b : a;
    q += 2;
    device const ushort *p = (device const ushort *)q;
    o[0] = p[c];
    o[1] = p[c + 1];
}

kernel void p06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const packed_uint3 *p = (device const packed_uint3 *)b;
    packed_uint3 v = p[c];
    o[0] = v.x + v.y;
    o[1] = v.z;
}

kernel void p07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const packed_float3 *p = (device const packed_float3 *)b;
    packed_float3 v = p[c];
    o[0] = as_type<uint>(v.x);
    o[1] = as_type<uint>(v.z);
}

kernel void p08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    struct S { uchar x; packed_short3 y; uint z; };
    S s = *(device const S *)(a + c * sizeof(S));
    o[0] = 100000u + (uint)s.x + (uint)(int)s.y.x + (uint)(int)s.y.y + (uint)(int)s.y.z;
    o[1] = s.z;
}

kernel void p09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *ps[4] = {a + 3, a + 50, (device const uchar *)b + 8, a + 200};
    o[0] = ps[c][0];
    o[1] = ps[c][2];
}

kernel void p10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = a + 5;
    for (uint k = 0; k < c + 3u; ++k) p += 2;
    o[0] = p[0];
    o[1] = p[3];
}

kernel void p11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    struct T { uint x; ushort y; uchar z; };
    T t = *(device const T *)(a + 16 + 8 * c);
    t.y = (ushort)(t.y + 1000u + c);
    o[0] = t.x + (uint)t.y + (uint)t.z;
    o[1] = t.y;
}

kernel void p12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    uint v[8];
    for (uint k = 0; k < 8u; ++k) v[k] = 0;
    v[0] = 11;
    v[2] = b[5];
    v[5] = a[9];
    v[7] = 999;
    o[0] = v[c];
    o[1] = v[c + 4];
}

kernel void p13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    threadgroup uint tg[4];
    tg[0] = b[c + 2];
    tg[1] = 0xAABBCCDDu;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup const uchar *p = (threadgroup const uchar *)tg;
    o[0] = p[c];
    o[1] = p[4 + c];
}

kernel void p14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    uint x[4] = {10, 20, 30, 40};
    uint y[4] = {100, 200, 300, 400};
    thread uint *p = (c & 1u) ? x : y;
    o[0] = p[c];
    o[1] = p[3 - c];
}

static device const uchar *step_ptr(device const uchar *p, uint n)
{
    return p + n;
}

kernel void p15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = step_ptr(a + 7, c * 3u + 1u);
    o[0] = p[0];
    o[1] = p[2];
}

kernel void p16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]])
{
    device const uchar *p = a + 10;
    device const uchar *q = a + 40;
    p += c * 10u;
    q -= c * 5u;
    o[0] = (p < q) ? 1u : 0u;
    o[1] = ((p == q) ? 10u : 0u) + ((p > q) ? 100u : 0u);
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

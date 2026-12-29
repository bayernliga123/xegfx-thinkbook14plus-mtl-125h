// atomics: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2964645576u,16575u},{2964711369u,16575u},{2964777162u,16575u},{2964842955u,16575u}}},
{"q02",{{505065u,808082u},{606065u,858585u},{707070u,908888u},{808080u,958888u}}},
{"q03",{{1000u,2000u},{1100u,2007u},{1200u,2014u},{1300u,2021u}}},
{"q04",{{50u,50u},{51u,51u},{52u,52u},{53u,53u}}},
{"q05",{{305419896u,2018915346u},{305419897u,2035692562u},{305419898u,2052469778u},{305419899u,2069246994u}}},
{"q06",{{673059850u,2629140u},{673059851u,2629140u},{673059852u,2629140u},{673059853u,2629140u}}},
{"q07",{{8u,8u},{8u,8u},{8u,8u},{8u,8u}}},
{"q08",{{8u,8u},{8u,8u},{8u,8u},{8u,8u}}},
{"q09",{{120070u,4294967259u},{125075u,4294967263u},{130080u,4294967267u},{135085u,4294967271u}}},
{"q10",{{222232u,111333u},{222233u,112333u},{222234u,113333u},{222235u,114333u}}},
{"q11",{{100u,110200u},{200u,100211u},{100u,112200u},{200u,100213u}}},
{"q12",{{1012u,15u},{1113u,16u},{1214u,17u},{1315u,18u}}},
{"q13",{{10u,15u},{20u,25u},{30u,35u},{40u,45u}}},
{"q14",{{500600u,503604u},{510610u,513614u},{520620u,523624u},{530630u,533634u}}},
{"q15",{{2864434397u,287454020u},{2864434396u,287454021u},{2864434395u,287454022u},{2864434394u,287454023u}}},
{"q16",{{1065405867u,16256u},{1073794475u,16384u},{1077988779u,16448u},{1082183083u,16512u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Node { uint head; atomic_uint count; uint tail; };

static uint add_at(device atomic_uint *q, uint off, uint v)
{
    return atomic_fetch_add_explicit(q + off, v, memory_order_relaxed);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    atomic_store_explicit(q, 200u + c, memory_order_relaxed);
    uint x0 = atomic_fetch_add_explicit(q, 30u, memory_order_relaxed);
    uint x1 = atomic_fetch_sub_explicit(q, 50u, memory_order_relaxed);
    uint x2 = atomic_fetch_and_explicit(q, 0xF0u, memory_order_relaxed);
    uint x3 = atomic_fetch_or_explicit(q, 0x0Fu, memory_order_relaxed);
    uint x4 = atomic_fetch_xor_explicit(q, 0xFFu, memory_order_relaxed);
    uint v = atomic_load_explicit(q, memory_order_relaxed);
    o[0] = x0 | (x1 << 8u) | (x2 << 16u) | (x3 << 24u);
    o[1] = x4 | (v << 8u);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    device atomic_int *r = (device atomic_int *)(s + 4);
    atomic_store_explicit(q, 50u + 10u * c, memory_order_relaxed);
    uint u0 = atomic_fetch_min_explicit(q, 80u, memory_order_relaxed);
    uint u1 = atomic_fetch_max_explicit(q, 65u, memory_order_relaxed);
    uint uf = atomic_load_explicit(q, memory_order_relaxed);
    atomic_store_explicit(r, -20 + 5 * int(c), memory_order_relaxed);
    int i0 = atomic_fetch_min_explicit(r, -12, memory_order_relaxed);
    int i1 = atomic_fetch_max_explicit(r, -18, memory_order_relaxed);
    int i_f = atomic_load_explicit(r, memory_order_relaxed);
    o[0] = u0 * 10000u + u1 * 100u + uf;
    o[1] = uint(i0 + 100) * 10000u + uint(i1 + 100) * 100u + uint(i_f + 100);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    atomic_store_explicit(q, 1000u + 100u * c, memory_order_relaxed);
    uint old = atomic_exchange_explicit(q, 2000u + 7u * c, memory_order_relaxed);
    o[0] = old;
    o[1] = atomic_load_explicit(q, memory_order_relaxed);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    atomic_store_explicit(q, 10u + c, memory_order_relaxed);
    uint expected = 10u + c;
    uint desired = 50u + c;
    while (!atomic_compare_exchange_weak_explicit(q, &expected, desired, memory_order_relaxed, memory_order_relaxed)) {
        desired = expected + 40u;
    }
    uint expected2 = 999u;
    bool ok = atomic_compare_exchange_weak_explicit(q, &expected2, 123u, memory_order_relaxed, memory_order_relaxed);
    o[0] = atomic_load_explicit(q, memory_order_relaxed) + (ok ? 1000u : 0u);
    o[1] = expected2;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    atomic_store_explicit(q, 0x12345678u + c, memory_order_relaxed);
    o[0] = uint(s[0]) | (uint(s[1]) << 8u) | (uint(s[2]) << 16u) | (uint(s[3]) << 24u);
    o[1] = uint(s[3]) | (uint(s[2]) << 8u) | (uint(s[1]) << 16u) | (uint(s[0]) << 24u);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    s[0] = uchar(10u + c);
    s[1] = uchar(20);
    s[2] = uchar(30);
    s[3] = uchar(40);
    device atomic_uint *q = (device atomic_uint *)s;
    uint v = atomic_load_explicit(q, memory_order_relaxed);
    o[0] = v;
    o[1] = v >> 8u;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    for (uint i = 0; i < 8u; i++) {
        atomic_store_explicit(&q[i], 0u, memory_order_relaxed);
    }
    for (uint k = 0; k < 64u; k++) {
        atomic_fetch_add_explicit(&q[uint(a[k]) & 7u], 1u, memory_order_relaxed);
    }
    o[0] = atomic_load_explicit(&q[c], memory_order_relaxed);
    o[1] = atomic_load_explicit(&q[c + 4u], memory_order_relaxed);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    threadgroup atomic_uint hist[8];
    for (uint i = 0; i < 8u; i++) {
        atomic_store_explicit(&hist[i], 0u, memory_order_relaxed);
    }
    for (uint k = 0; k < 64u; k++) {
        atomic_fetch_add_explicit(&hist[uint(a[k]) & 7u], 1u, memory_order_relaxed);
    }
    o[0] = atomic_load_explicit(&hist[c], memory_order_relaxed);
    o[1] = atomic_load_explicit(&hist[c + 4u], memory_order_relaxed);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    threadgroup atomic_int counter;
    atomic_store_explicit(&counter, 20 + 5 * int(c), memory_order_relaxed);
    int x0 = atomic_fetch_sub_explicit(&counter, 50, memory_order_relaxed);
    int x1 = atomic_fetch_sub_explicit(&counter, 7 + int(c), memory_order_relaxed);
    int v = atomic_load_explicit(&counter, memory_order_relaxed);
    o[0] = uint(x0 + 100) * 1000u + uint(x1 + 100);
    o[1] = uint(v);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device Node *n = (device Node *)s;
    n->head = 111u + c;
    atomic_store_explicit(&n->count, 222u, memory_order_relaxed);
    n->tail = 333u;
    uint old = atomic_fetch_add_explicit(&n->count, 10u + c, memory_order_relaxed);
    o[0] = old * 1000u + atomic_load_explicit(&n->count, memory_order_relaxed);
    o[1] = n->head * 1000u + n->tail;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    atomic_store_explicit(&q[0], 100u, memory_order_relaxed);
    atomic_store_explicit(&q[1], 200u, memory_order_relaxed);
    device atomic_uint *p = (c & 1u) ? &q[1] : &q[0];
    o[0] = atomic_fetch_add_explicit(p, 10u + c, memory_order_relaxed);
    o[1] = atomic_load_explicit(&q[0], memory_order_relaxed) * 1000u
         + atomic_load_explicit(&q[1], memory_order_relaxed);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_float *f = (device atomic_float *)s;
    atomic_store_explicit(f, 10.0f + float(c), memory_order_relaxed);
    float x0 = atomic_fetch_add_explicit(f, 2.0f, memory_order_relaxed);
    float x1 = atomic_fetch_add_explicit(f, 3.0f, memory_order_relaxed);
    float v = atomic_load_explicit(f, memory_order_relaxed);
    o[0] = uint(x0) * 100u + uint(x1);
    o[1] = uint(v);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    for (uint i = 0; i < 4u; i++) {
        atomic_store_explicit(&q[i], 10u + 10u * i, memory_order_relaxed);
    }
    o[0] = add_at(q, c, 5u);
    o[1] = atomic_load_explicit(&q[c], memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device atomic_uint *q = (device atomic_uint *)s;
    device atomic_uint *p = q + c;
    atomic_store_explicit(&p[0], 500u + 10u * c, memory_order_relaxed);
    atomic_store_explicit(&p[1], 600u + 10u * c, memory_order_relaxed);
    uint x0 = atomic_fetch_add_explicit(p, 3u, memory_order_relaxed);
    uint x1 = atomic_fetch_add_explicit(p + 1, 4u, memory_order_relaxed);
    o[0] = x0 * 1000u + x1;
    o[1] = atomic_load_explicit(p, memory_order_relaxed) * 1000u
         + atomic_load_explicit(p + 1, memory_order_relaxed);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device uint *w = (device uint *)s;
    w[0] = 0xAABBCCDDu - c;
    w[1] = 0x11223344u + c;
    ulong v = *(device ulong *)s;
    o[0] = uint(v);
    o[1] = uint(v >> 32u);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    device float *f = (device float *)s;
    *f = 1.0f + float(c);
    s[0] = uchar(0xAB);
    s[1] = uchar(0xCD);
    uint v = *(device uint *)s;
    o[0] = v;
    o[1] = v >> 16u;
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

// ptr9: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10u,73u},{11u,80u},{12u,87u},{13u,94u}}},
{"q02",{{345u,38u},{415u,45u},{485u,52u},{555u,59u}}},
{"q03",{{213u,100u},{92u,101u},{215u,102u},{96u,103u}}},
{"q04",{{194u,78u},{222u,85u},{250u,92u},{278u,99u}}},
{"q05",{{17u,24u},{87u,95u},{157u,166u},{17u,24u}}},
{"q06",{{115u,16017u},{136u,19017u},{157u,22017u},{178u,25017u}}},
{"q07",{{20553u,87u},{24151u,101u},{27749u,115u},{31347u,129u}}},
{"q08",{{2017u,3034u},{6017u,11034u},{10017u,19034u},{14017u,27034u}}},
{"q09",{{190u,59u},{225u,66u},{260u,73u},{295u,80u}}},
{"q10",{{100u,400u},{2000u,3000u},{300u,200u},{4000u,1000u}}},
{"q11",{{769u,17u},{762u,17u},{755u,17u},{748u,17u}}},
{"q12",{{10u,213u},{220u,17u},{24u,227u},{234u,31u}}},
{"q13",{{710u,64u},{905u,65u},{1107u,66u},{1316u,67u}}},
{"q14",{{52u,7u},{59u,8u},{66u,9u},{73u,10u}}},
{"q15",{{60u,200u},{61u,199u},{62u,198u},{63u,197u}}},
{"q16",{{38u,45u},{108u,115u},{178u,185u},{248u,255u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Span {
    device const uchar *p;
    uint len;
};

constant uint kTable0[4] = {100u, 200u, 300u, 400u};
constant uint kTable1[4] = {1000u, 2000u, 3000u, 4000u};

static uint sum_span(Span sp) {
    uint total = 0u;
    for (uint i = 0u; i < sp.len; i++) {
        total += uint(sp.p[i]);
    }
    return total;
}

static device const uchar *consume(device const uchar *p, uint n, thread uint *out_sum) {
    uint total = 0u;
    for (uint i = 0u; i < n; i++) {
        total += uint(*p);
        p++;
    }
    *out_sum = total;
    return p;
}

static void advance_inner(thread device const uchar **pp, uint n) {
    *pp += n;
}

static void advance_outer(thread device const uchar **pp, uint n) {
    advance_inner(pp, n);
    advance_inner(pp, 1u);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar target = uchar(73u + 7u * c);
    device const uchar *p = a;
    while (*p != target) {
        p++;
    }
    o[0] = uint(p - a);
    o[1] = uint(*p);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *lo = a + c;
    device const uchar *hi = a + c + 9u;
    uint total = 0u;
    while (lo < hi) {
        total += uint(*lo) + uint(*hi);
        lo++;
        hi--;
    }
    o[0] = total;
    o[1] = uint(*lo);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[10] = uchar(90u + c);
    device const uchar *src = ((c & 1u) == 0u) ? (a + 30) : (device const uchar *)(s + 10);
    device uchar *dst = s + 100u + c;
    *dst = uchar(uint(*src) + c);
    o[0] = uint(*dst);
    o[1] = uint(dst - s);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Span sp;
    sp.p = a + 5u + c;
    sp.len = 4u;
    o[0] = sum_span(sp);
    o[1] = sp.len * 10u + uint(*sp.p);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *ptrs[3] = {a + 2, a + 12, a + 22};
    uint idx = c % 3u;
    device const uchar *p = ptrs[idx];
    o[0] = uint(*p);
    o[1] = uint(*(p + 1)) + idx;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 20u + 3u * c;
    device const uchar *q = a + 4;
    uint idx = uint(p - q);
    o[0] = uint(a[idx]);
    o[1] = b[idx];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const ushort *p = (device const ushort *)(a + 10u + 2u * c);
    ushort v = *p;
    o[0] = uint(v);
    o[1] = uint(a[12u + 2u * c]);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint4 *p = (device const uint4 *)(b + 4u * c);
    uint4 v = *p;
    o[0] = v.z;
    o[1] = v.x + v.w;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint total = 0u;
    device const uchar *p = consume(a + 3u + c, 5u, &total);
    o[0] = total;
    o[1] = uint(*p);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = ((c & 1u) != 0u) ? kTable1 : kTable0;
    o[0] = p[c];
    o[1] = p[3u - c];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 7;
    uint total = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uchar v = *p;
        p++;
        if (i == c + 2u) {
            continue;
        }
        total += uint(v);
    }
    o[0] = total;
    o[1] = uint(p - a);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 1u + c;
    device const uchar *q = a + 30u + c;
    if ((c & 1u) != 0u) {
        device const uchar *tmp = p;
        p = q;
        q = tmp;
    }
    o[0] = uint(*p);
    o[1] = uint(*q);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 60;
    device const uchar *end = a + 64u + c;
    uint total = 0u;
    while (p < end) {
        total += uint(*p);
        p++;
    }
    o[0] = total;
    o[1] = (p == end) ? uint(p - a) : 0u;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 4;
    advance_outer(&p, c + 2u);
    o[0] = uint(*p);
    o[1] = uint(p - a);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uchar tg[16];
    threadgroup uchar *tp = tg + 4u + c;
    *tp = uchar(60u + c);
    threadgroup uchar *tq = tg + 4;
    device uchar *dp = s + 80u + c;
    *dp = uchar(200u - c);
    device uchar *dq = s + 80;
    o[0] = uint(tq[c]);
    o[1] = uint(dq[c]);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = (c == 0u) ? (a + 5) : ((c == 1u) ? (a + 15) : ((c == 2u) ? (a + 25) : (a + 35)));
    o[0] = uint(*p);
    o[1] = uint(*(p + 1));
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

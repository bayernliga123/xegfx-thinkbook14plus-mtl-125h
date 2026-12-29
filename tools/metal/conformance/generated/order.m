// order: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{20u,200u},{101u,20u},{20u,202u},{103u,20u}}},
{"q02",{{40u,400u},{301u,40u},{40u,402u},{303u,40u}}},
{"q03",{{110u,40u},{44u,16u},{118u,42u},{52u,18u}}},
{"q04",{{2000u,2010u},{1000u,1011u},{2000u,2012u},{1000u,1013u}}},
{"q05",{{200u,200u},{73u,201u},{202u,202u},{73u,203u}}},
{"q06",{{600u,700u},{701u,601u},{702u,602u},{603u,703u}}},
{"q07",{{1000u,2025u},{1001u,2027u},{1002u,2029u},{1003u,2031u}}},
{"q08",{{100u,760u},{101u,767u},{102u,774u},{103u,781u}}},
{"q09",{{140u,860u},{141u,867u},{142u,874u},{143u,881u}}},
{"q10",{{2017u,17u},{6017u,4017u},{10017u,8017u},{14017u,12017u}}},
{"q11",{{2017u,17u},{5017u,3017u},{8017u,6017u},{11017u,9017u}}},
{"q12",{{1711u,4008636142u},{2825u,4008636142u},{1717u,4008636142u},{2831u,4008636142u}}},
{"q13",{{1017u,4017u},{9017u,12017u},{17017u,20017u},{25017u,28017u}}},
{"q14",{{1017u,3017u},{5017u,7017u},{9017u,11017u},{13017u,15017u}}},
{"q15",{{6161u,9759u},{20553u,24151u},{34945u,38543u},{49337u,52935u}}},
{"q16",{{38u,45u},{66u,73u},{94u,101u},{122u,129u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S { uint x; ushort y; uchar z; uchar w; uint v[3]; };
struct V { uint3 a; uint b; };
struct P { packed_uint3 a; uint b; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    device uint *p1 = &w[0];
    device uint *p2 = &w[1];
    *p1 = 10u;
    *p2 = 20u;
    device uint *q = (c & 1u) ? p1 : p2;
    *p1 = 100u + c;
    uint x = *q;
    *q = 200u + c;
    o[0] = x;
    o[1] = *p2;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    device uint *p1 = &w[2];
    device uint *p2 = &w[3];
    *p1 = 30u;
    *p2 = 40u;
    device uint *q;
    if (c & 1u) {
        q = p1;
    } else {
        q = p2;
    }
    *p1 = 300u + c;
    uint x = *q;
    *q = 400u + c;
    o[0] = x;
    o[1] = *p2;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    w[0] = 10u + c;
    w[1] = 20u + c;
    device uint *q = (c & 1u) ? &w[0] : &w[1];
    device uint *r = &w[1];
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint x = *q;
        sum += x;
        *r = x + 5u;
    }
    o[0] = sum;
    o[1] = w[1];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    w[4] = 1000u;
    w[5] = 2000u;
    device uint *q = (c & 1u) ? &w[4] : &w[5];
    uint before = *q;
    *q = before + 10u + c;
    uint after = *q;
    o[0] = before;
    o[1] = after;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *q = (c & 1u) ? a + 10 : (device const uchar *)(s + 10);
    s[10] = uchar(200u + c);
    o[0] = uint(*q);
    o[1] = uint(s[10]);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    w[6] = 600u + c;
    w[7] = 700u + c;
    device uint *p = (c & 1u) ? &w[6] : &w[7];
    device uint *q = (c < 2u) ? &w[7] : &w[6];
    uint tmp = *p;
    *p = *q;
    *q = tmp;
    o[0] = w[6];
    o[1] = w[7];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    w[8] = 1000u + c;
    device atomic_uint *at = (device atomic_uint *)(s + 32);
    device uint *q = (c & 1u) ? &w[8] : (device uint *)(s + 32);
    uint before = *q;
    uint old = atomic_fetch_add_explicit(at, 25u, memory_order_relaxed);
    uint after = *q;
    o[0] = before;
    o[1] = after + old;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    for (uint i = 0u; i < 7u; i++) {
        w[i] = 100u + c + 10u * i;
    }
    device uint *src = w;
    device uint *dst = w + 1;
    for (uint i = 0u; i < 5u; i++) {
        dst[i] = src[i];
    }
    uint sum = 0u;
    for (uint i = 0u; i < 7u; i++) {
        sum += w[i];
    }
    o[0] = dst[4];
    o[1] = sum;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    for (uint i = 0u; i < 7u; i++) {
        w[i] = 100u + c + 10u * i;
    }
    device uint *src = w;
    device uint *dst = w + 1;
    for (int i = 4; i >= 0; i--) {
        dst[i] = src[i];
    }
    uint sum = 0u;
    for (uint i = 0u; i < 7u; i++) {
        sum += w[i];
    }
    o[0] = dst[4];
    o[1] = sum;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint3 *p = (device const uint3 *)b;
    p += c;
    o[0] = p->z;
    o[1] = p->x;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const packed_uint3 *p = (device const packed_uint3 *)b;
    p += c;
    o[0] = p->z;
    o[1] = p->x;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    w[4] = 1111u;
    w[8] = 2222u;
    device uint3 *q = (c & 1u) ? &((device uint3 *)s)[1] : &((device uint3 *)s)[2];
    *q = uint3(100u + c, 200u + c, 300u + c);
    o[0] = w[4] + w[8] + q->y + q->z;
    o[1] = ((device uint *)q)[3];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const V *v = (device const V *)b;
    o[0] = v[c].a.y;
    o[1] = v[c].b;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const P *p = (device const P *)b;
    o[0] = p[c].a.y;
    o[1] = p[c].b;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const ushort3 *p = (device const ushort3 *)a;
    ushort3 v = p[c];
    o[0] = uint(v.y);
    o[1] = uint(v.z);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar3 *p = &((device const uchar3 *)a)[c];
    p++;
    o[0] = uint(p->y);
    o[1] = uint(p->z);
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

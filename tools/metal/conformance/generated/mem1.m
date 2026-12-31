// mem1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{403769859u,875374111u},{1346978363u,1818582615u},{2290186867u,2761791119u},{3233395371u,3704999623u}}},
{"q02",{{93u,5090u},{107u,6097u},{121u,7104u},{135u,8111u}}},
{"q03",{{20u,1160u},{2097u,3237u},{4174u,5058u},{6251u,7135u}}},
{"q04",{{423u,10017u},{439u,11017u},{701u,12017u},{717u,13017u}}},
{"q05",{{17u,1030u},{1017u,2043u},{2017u,3056u},{3017u,4069u}}},
{"q06",{{17u,6211u},{2017u,10218u},{4017u,14225u},{6017u,18232u}}},
{"q07",{{47225u,34034u},{65215u,36034u},{17413u,38034u},{35403u,40034u}}},
{"q08",{{817u,103017u},{2585u,108017u},{4353u,112017u},{6377u,117017u}}},
{"q09",{{656474129u,1311874112u},{722011129u,1377410113u},{787548129u,1442946114u},{853085129u,1508482115u}}},
{"q10",{{1175043u,2017u},{66711050u,3017u},{132247057u,4017u},{197783064u,5017u}}},
{"q11",{{5217u,11034u},{6917u,13034u},{8617u,15034u},{10317u,17034u}}},
{"q12",{{4034u,83u},{6034u,97u},{8034u,111u},{10034u,125u}}},
{"q13",{{1001u,7255u},{0u,8255u},{1001u,9255u},{0u,10255u}}},
{"q14",{{67u,40017u},{99u,42017u},{131u,44017u},{163u,46017u}}},
{"q15",{{403769859u,1818582618u},{2290186867u,3704999738u},{4176603875u,1279606554u},{1751210579u,3166023418u}}},
{"q16",{{83u,76u},{170u,5122u},{257u,14168u},{88u,27166u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Mixed { uchar x; ushort y; uint z; };
struct PackedF3 { packed_float3 p; uint tag; };
struct Item { uint key; uint val; };
struct ArrBox { uint v[4]; uint tag; };
struct Inner { uint x; uchar y; };
struct Outer { Inner items[2]; uint tag; };
struct BoolBox { bool f; uint v; };
struct Cfg { uint base; uint mul; };
constant Cfg kTable[4] = {{10u, 3u}, {20u, 5u}, {30u, 7u}, {40u, 9u}};
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    reinterpret_cast<device Mixed *>(o)[0] = reinterpret_cast<device const Mixed *>(a + c * 8u)[0];
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PackedF3 pf;
    pf.p = packed_float3(float(a[c]), float(a[10u + c]), float(b[c] % 100u));
    pf.tag = b[5u + c];
    reinterpret_cast<device PackedF3 *>(s)[0] = pf;
    PackedF3 q = reinterpret_cast<device PackedF3 *>(s)[0];
    o[0] = uint(q.p.x + q.p.y + q.p.z);
    o[1] = q.tag + uint(q.p.y);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Item *p = reinterpret_cast<device Item *>(s);
    for (uint i = 0u; i < 6u; i++) { p[i].key = b[i + c]; p[i].val = uint(a[i * 10u + c]); }
    p += c;
    o[0] = p[0].key + p[0].val;
    o[1] = p[1].key + p[2].val;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    reinterpret_cast<device uint *>(s)[0] = b[10u + c];
    uchar4 u = reinterpret_cast<device uchar4 *>(s)[0];
    ushort2 h = reinterpret_cast<device ushort2 *>(s)[0];
    o[0] = uint(u.x) + uint(u.y) * 10u + uint(u.z) * 100u + uint(u.w) * 1000u;
    o[1] = uint(h.x) + uint(h.y) * 3u;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    reinterpret_cast<device uint *>(s)[0] = b[c];
    reinterpret_cast<device uint *>(s)[1] = b[c + 1u];
    ulong u = reinterpret_cast<device ulong *>(s)[0];
    o[0] = uint(u);
    o[1] = uint(u >> 32) + uint(u % 97ul);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ArrBox src;
    for (uint i = 0u; i < 4u; i++) src.v[i] = b[c + i];
    src.tag = uint(a[20u + c]);
    ArrBox dst = src;
    o[0] = dst.v[c];
    o[1] = dst.v[0] + dst.v[1] + dst.v[2] + dst.v[3] + dst.tag;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + (100u + c * 10u);
    device const uint *r = b + (20u + c);
    o[0] = uint(p[-10]) + uint(p[-1]) * 256u;
    o[1] = r[-5] + r[-1];
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    reinterpret_cast<device uint *>(s)[0] = b[20u + c];
    reinterpret_cast<device uint *>(s)[1] = b[21u + c];
    s[1] = a[c];
    o[0] = reinterpret_cast<device uint *>(s)[0];
    o[1] = uint(reinterpret_cast<device ushort *>(s + 4)[0]) + uint(s[5]) * 1000u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort *h = reinterpret_cast<device ushort *>(s);
    h[0] = ushort(b[c]);
    h[1] = ushort(b[c + 10u]);
    h[2] = ushort(40000u + c);
    h[3] = ushort(b[c + 20u]);
    o[0] = reinterpret_cast<device uint *>(s)[0];
    o[1] = reinterpret_cast<device uint *>(s)[1];
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Mixed *p = reinterpret_cast<device Mixed *>(s);
    p->x = a[c];
    p->y = ushort(b[c]);
    p->z = b[c + 2u];
    o[0] = reinterpret_cast<device uint *>(s)[0];
    o[1] = reinterpret_cast<device uint *>(s)[1];
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer outer;
    for (uint i = 0u; i < 2u; i++) { outer.items[i].x = b[c + i]; outer.items[i].y = a[c + i * 7u]; }
    outer.tag = b[c + 10u];
    reinterpret_cast<device Outer *>(s)[0] = outer;
    Outer back = reinterpret_cast<device Outer *>(s)[0];
    o[0] = back.items[0].x + uint(back.items[1].y) * 100u;
    o[1] = back.tag + back.items[1].x;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    reinterpret_cast<device uint3 *>(s)[0] = uint3(b[c], b[c + 1u], b[c + 2u]);
    reinterpret_cast<device uint3 *>(s)[1] = uint3(b[c + 3u], b[c + 4u], b[c + 5u]);
    reinterpret_cast<device packed_uint3 *>(s + 32)[0] = packed_uint3(uint(a[c]), uint(a[c + 1u]), uint(a[c + 2u]));
    reinterpret_cast<device packed_uint3 *>(s + 32)[1] = packed_uint3(uint(a[c + 10u]), uint(a[c + 11u]), uint(a[c + 12u]));
    o[0] = reinterpret_cast<device uint *>(s + 16)[0] + reinterpret_cast<device uint *>(s + 4)[0];
    o[1] = reinterpret_cast<device uint *>(s + 44)[0] + reinterpret_cast<device uint *>(s + 36)[0];
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device BoolBox *p = reinterpret_cast<device BoolBox *>(s);
    p->f = (c % 2u == 0u);
    p->v = b[c + 7u];
    o[0] = (p->f ? 1000u : 0u) + uint(s[0]);
    o[1] = p->v + uint(s[1]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + (10u + c * 3u);
    device const uchar *q = a + (50u + c * 7u);
    device const uint *r = b + (5u + c);
    device const uint *t = b + (25u + c * 2u);
    o[0] = uint(q - p) + uint(a[q - p]);
    o[1] = uint(t - r) * 1000u + b[t - r];
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 16u; i++) s[i] = a[c * 16u + i];
    for (int i = 15; i >= 0; --i) s[i + 4] = s[i];
    o[0] = reinterpret_cast<device uint *>(s + 4)[0];
    o[1] = reinterpret_cast<device uint *>(s + 16)[0] + uint(s[0]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cfg cfg = kTable[c];
    Cfg nxt = kTable[(c + 1u) & 3u];
    o[0] = cfg.base + uint(a[cfg.base + c]);
    o[1] = cfg.mul * b[c] + nxt.base + nxt.mul;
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

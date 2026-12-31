// mix4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{16958u,875374111u},{38630u,2290186867u},{60302u,3704999623u},{16182u,808002075u}}},
{"q02",{{100u,57u},{101u,1057u},{102u,2057u},{103u,3057u}}},
{"q03",{{21u,706u},{22u,707u},{23u,708u},{24u,709u}}},
{"q04",{{250u,1000u},{151u,1002u},{252u,1002u},{153u,1004u}}},
{"q05",{{210u,560u},{211u,561u},{212u,562u},{213u,563u}}},
{"q06",{{166u,210u},{167u,220u},{168u,230u},{169u,210u}}},
{"q07",{{61u,113u},{161u,113u},{261u,113u},{361u,113u}}},
{"q08",{{14u,305u},{15u,306u},{16u,307u},{17u,308u}}},
{"q09",{{38u,28u},{40u,1029u},{42u,2030u},{44u,3031u}}},
{"q10",{{410u,7u},{421u,8u},{432u,1009u},{443u,10u}}},
{"q11",{{2003u,177u},{2015u,179u},{2027u,181u},{2039u,183u}}},
{"q12",{{32630u,287454020u},{32731u,287454021u},{32832u,287454022u},{32933u,287454023u}}},
{"q13",{{7003u,16955u},{7087u,38544u},{7171u,60133u},{7255u,15930u}}},
{"q14",{{190u,500u},{193u,500u},{196u,500u},{199u,500u}}},
{"q15",{{128u,40u},{129u,50u},{130u,60u},{131u,70u}}},
{"q16",{{80u,8334u},{81u,8335u},{82u,8336u},{83u,8337u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S1 { uchar x; uint y; ushort z; };
struct S2 { float f; packed_float3 p; uint tail; };
struct S3 { float3 v[2]; uint tail; };
struct S4 { bool flag; uint x; uchar y; };
struct S5 { ushort3 v[2]; uint tail; };
struct Inner { ushort x; uchar y; };
struct S6 { uint head; Inner in[3]; uint tail; };
struct S8 { half h; half3 v; uint tail; };
struct S9 { uint x; ulong y; uint z; };
enum class Mode : uint { A = 10, B = 20, C = 30, D = 40 };
struct S10 { Mode m; uint x; uchar y; };
struct S11 { uint a : 5; uint b : 9; uint d : 18; uint tail; };
struct S12 { uchar x; uint y; ushort z; uchar w; };
struct S14 { uchar tag; packed_ushort3 v; uchar end; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S1 v = ((device const S1 *)a)[c];
    o[0] = uint(v.x) + uint(v.z);
    o[1] = v.y;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device float *)(s) = float(10u + c);
    *(device float *)(s + 4) = 20.0f;
    *(device float *)(s + 8) = 30.0f;
    *(device float *)(s + 12) = 40.0f;
    *(device uint *)(s + 16) = b[c];
    device S2 *p = (device S2 *)s;
    o[0] = uint(p->f + p->p.x + p->p.y + p->p.z);
    o[1] = p->tail + uint(p->p.z);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device float *)(s) = float(1u + c);
    *(device float *)(s + 4) = 2.0f;
    *(device float *)(s + 8) = 3.0f;
    *(device float *)(s + 12) = 99.0f;
    *(device float *)(s + 16) = 4.0f;
    *(device float *)(s + 20) = 5.0f;
    *(device float *)(s + 24) = 6.0f;
    *(device float *)(s + 28) = 88.0f;
    *(device uint *)(s + 32) = 700u + c;
    device S3 *p = (device S3 *)s;
    o[0] = uint(p->v[0].x + p->v[0].y + p->v[0].z + p->v[1].x + p->v[1].y + p->v[1].z);
    o[1] = p->tail + uint(p->v[1].z);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[0] = uchar(c & 1u);
    *(device uint *)(s + 4) = 1000u + c;
    s[8] = uchar(50u + c);
    device S4 *p = (device S4 *)s;
    o[0] = (p->flag ? 100u : 200u) + uint(p->y);
    o[1] = p->x + (p->flag ? 1u : 0u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device ushort *)(s) = ushort(10u + c);
    *(device ushort *)(s + 2) = ushort(20);
    *(device ushort *)(s + 4) = ushort(30);
    *(device ushort *)(s + 6) = ushort(999);
    *(device ushort *)(s + 8) = ushort(40);
    *(device ushort *)(s + 10) = ushort(50);
    *(device ushort *)(s + 12) = ushort(60);
    *(device ushort *)(s + 14) = ushort(888);
    *(device uint *)(s + 16) = 500u + c;
    device S5 *p = (device S5 *)s;
    o[0] = uint(p->v[0].x) + uint(p->v[0].y) + uint(p->v[0].z) + uint(p->v[1].x) + uint(p->v[1].y) + uint(p->v[1].z);
    o[1] = p->tail + uint(p->v[1].z);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device uint *)(s) = 100u + c;
    *(device ushort *)(s + 4) = ushort(10); s[6] = uchar(1);
    *(device ushort *)(s + 8) = ushort(20); s[10] = uchar(2);
    *(device ushort *)(s + 12) = ushort(30); s[14] = uchar(3);
    *(device uint *)(s + 16) = 200u;
    device S6 *p = (device S6 *)s;
    o[0] = p->head + uint(p->in[0].x) + uint(p->in[0].y) + uint(p->in[1].x) + uint(p->in[1].y) + uint(p->in[2].x) + uint(p->in[2].y);
    o[1] = p->tail + uint(p->in[c % 3u].x);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x4 m[4];
    for (uint i = 0u; i < 4u; i++) {
        m[i] = float4x4(float4(float(i * 100u + 1u), 2.0f, 3.0f, 4.0f),
                        float4(10.0f, 20.0f, 30.0f, 40.0f),
                        float4(50.0f, 60.0f, 70.0f, 80.0f),
                        float4(90.0f, 91.0f, 92.0f, 93.0f));
    }
    float4 col = m[c][2];
    o[0] = uint(col.y) + uint(m[c][0].x);
    o[1] = uint(m[c][3].w) + uint(m[c][1].y);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device half *)(s) = half(float(2u + c));
    *(device half *)(s + 8) = half(3.0f);
    *(device half *)(s + 10) = half(4.0f);
    *(device half *)(s + 12) = half(5.0f);
    *(device half *)(s + 14) = half(99.0f);
    *(device uint *)(s + 16) = 300u + c;
    device S8 *p = (device S8 *)s;
    o[0] = uint(float(p->h) + float(p->v.x) + float(p->v.y) + float(p->v.z));
    o[1] = p->tail + uint(float(p->v.z));
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device uint *)(s) = 11u + c;
    *(device ulong *)(s + 8) = (ulong(b[c]) << 32) | ulong(5);
    *(device uint *)(s + 16) = 22u + c;
    device S9 *p = (device S9 *)s;
    o[0] = p->x + p->z + uint(p->y & ulong(0xffffffffu));
    o[1] = uint(p->y >> 32) + p->x;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device uint *)(s) = 10u + 10u * c;
    *(device uint *)(s + 4) = 400u + c;
    s[8] = uchar(7u + c);
    device S10 *p = (device S10 *)s;
    o[0] = uint(p->m) + p->x;
    o[1] = uint(p->y) + (p->m == Mode::C ? 1000u : 0u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device uint *)(s) = (3u + c) | ((100u + c) << 5) | ((1000u + c) << 14);
    *(device uint *)(s + 4) = 77u + c;
    device S11 *p = (device S11 *)s;
    o[0] = p->a + p->b * 10u + p->d;
    o[1] = p->tail + p->b;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S12 *p = (device S12 *)s;
    p->x = uchar(10u + c);
    p->y = 0x11223344u;
    p->z = ushort(0x5566);
    p->w = uchar(20u + c);
    p->z = ushort(0x7788);
    p->x = uchar(30u + c);
    o[0] = uint(s[0]) + uint(s[10]) * 100u + uint(*(device ushort *)(s + 8));
    o[1] = *(device uint *)(s + 4) + c;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S1 src = ((device const S1 *)a)[c];
    device S1 *dst = (device S1 *)(s + 16);
    *dst = src;
    o[0] = (dst->x == src.x ? 1000u : 0u) + (dst->y == src.y ? 2000u : 0u) + (dst->z == src.z ? 4000u : 0u) + uint(dst->x);
    o[1] = uint(dst->z) + c;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S14 *p = (device S14 *)(s + 1);
    p->tag = uchar(40u + c);
    p->v = packed_ushort3(ushort(100u + c), ushort(200), ushort(300));
    p->end = uchar(50u + c);
    uint vx = uint(s[3]) | (uint(s[4]) << 8);
    uint vy = uint(s[5]) | (uint(s[6]) << 8);
    uint vz = uint(s[7]) | (uint(s[8]) << 8);
    o[0] = uint(s[1]) + uint(s[9]) + vx;
    o[1] = vy + vz;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = uint(sizeof(S1)) + uint(sizeof(S2)) + uint(sizeof(S3)) + uint(sizeof(S8)) + uint(sizeof(S9)) + c;
    o[1] = uint(alignof(S1)) + uint(alignof(S2)) + uint(alignof(S3)) + uint(alignof(S8)) + uint(alignof(S9)) + c * 10u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S9 *p9 = (device S9 *)s;
    device S3 *p3 = (device S3 *)(s + 64);
    device S6 *p6 = (device S6 *)(s + 128);
    device S14 *p14 = (device S14 *)(s + 192);
    uint oy = uint((device uchar *)&(p9->y) - (device uchar *)p9);
    uint oz = uint((device uchar *)&(p9->z) - (device uchar *)p9);
    uint ot = uint((device uchar *)&(p3->tail) - (device uchar *)p3);
    uint oi = uint((device uchar *)&(p6->in[2].y) - (device uchar *)p6);
    uint ov = uint((device uchar *)&(p14->v) - (device uchar *)p14);
    uint oe = uint((device uchar *)&(p14->end) - (device uchar *)p14);
    o[0] = oy + oz + ot + oi + ov + oe + c;
    o[1] = oy * 1000u + ot * 10u + oi + c;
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

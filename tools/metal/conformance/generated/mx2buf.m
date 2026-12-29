// mx2buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{138415u,1571880960u},{142450u,1506344960u},{142389u,1172373504u},{146424u,1106837504u}}},
{"q02",{{2161447833u,1893007379u},{2161907585u,1910309766u},{2162367337u,1927352301u},{2162827089u,1944652368u}}},
{"q03",{{2743958362u,4215685838u},{2861860425u,38159038u},{2979762488u,155338306u},{3097664551u,272778818u}}},
{"q04",{{4695u,2768240793u},{4614u,2768240641u},{5042u,2768240745u},{5215u,2768240849u}}},
{"q05",{{778631u,25673927u},{777631u,25689270u},{776631u,25688229u},{775631u,25687188u}}},
{"q06",{{1069547520u,3224387520u},{1076363264u,3235397672u},{1076887552u,3224387632u},{1077411840u,3235397688u}}},
{"q07",{{3236601168u,252655069u},{3253838935u,252654044u},{3271076702u,252661179u},{3288314469u,252660154u}}},
{"q08",{{7990695u,9025794u},{8451246u,9126794u},{8911797u,9227794u},{9306812u,9328794u}}},
{"q09",{{787573760u,834339681u},{853111553u,4080727897u},{918649344u,2998561585u},{984187137u,1949687561u}}},
{"q10",{{196017u,1038406u},{1204017u,1072393u},{212017u,1105512u},{1220017u,1137515u}}},
{"q11",{{2882380427u,2882387224u},{2882378370u,2882386177u},{2882376089u,2882385641u},{2882378160u,2882384593u}}},
{"q12",{{4282435696u,4294042367u},{4281975936u,119104u},{4281516208u,123438u},{4281056416u,16900671u}}},
{"q13",{{2143573436u,2883032568u},{2009361868u,3014106568u},{1816425948u,3145180568u},{1413774412u,3276254568u}}},
{"q14",{{1446808u,978788124u},{2117968u,456081451u},{1806096u,4228342074u},{1887443u,3705635401u}}},
{"q15",{{2202853679u,80908u},{2205544943u,181915u},{2206134735u,282922u},{2204615119u,383929u}}},
{"q16",{{611717298u,914292u},{611757891u,872846u},{611773844u,955904u},{611789861u,973950u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct UPair { uint x; uint y; };
struct WQuad { ushort p; ushort q; ushort r; ushort t; };
struct Byte8 { uchar v[8]; };
struct IPair { int x; int y; };
struct SQuad { short p; short q; short r; short t; };
struct FPair { float x; float y; };
struct PackA { packed_uchar3 v; uchar tag; uint x; };
struct FlagA { bool f; uchar v; ushort w; uint x; };
struct ULongA { ulong v; };
struct LongA { long v; };
struct W8 { ushort v[8]; };
struct U4 { uint v[4]; };
struct Inner { ushort a; ushort b; uint v; };
struct Outer { Inner in; uint tail; };
struct Flat3 { uint p; uint q; uint r; };
struct VecA { uint2 v; uint w; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // UPair x@0 y@4 size8; WQuad p@0 q@2 r@4 t@6 size8; no padding either side
    device UPair *p = (device UPair *)(s + 16u * c);
    p->x = b[3u + c] ^ 0x12345678u;
    p->y = b[20u + c] + uint(a[10u + c]);
    device WQuad *q = (device WQuad *)(s + 16u * c);
    o[0] = uint(q->p) + 3u * uint(q->q) + 5u * uint(q->r);
    o[1] = uint(q->t) ^ (uint(q->p) << 16);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // WQuad p@0 q@2 r@4 t@6 size8; UPair x@0 y@4 size8; no padding either side
    device WQuad *p = (device WQuad *)(s + 16u * c + 32u);
    p->p = ushort(b[5u + c]);
    p->q = ushort(0x8000u + uint(a[30u + c]));
    p->r = ushort(b[40u + c] >> 3);
    p->t = ushort(0xF000u + c * 257u);
    device UPair *q = (device UPair *)(s + 16u * c + 32u);
    o[0] = q->x;
    o[1] = q->y ^ q->x;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // Byte8 v[0..7]@0..7 size8; UPair x@0 y@4 size8; no padding either side
    device Byte8 *p = (device Byte8 *)(s + 16u * c);
    for (uint i = 0u; i < 8u; i++) { p->v[i] = uchar(a[50u + 3u * i + c] + i); }
    device UPair *q = (device UPair *)(s + 16u * c);
    o[0] = q->x + b[1u + c];
    o[1] = q->y ^ (q->x >> 8);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // UPair x@0 y@4 size8; Byte8 v[0..7]@0..7 size8; no padding either side
    device UPair *p = (device UPair *)(s + 16u * c + 64u);
    p->x = b[7u + c] * 2654435761u;
    p->y = 0xA5A50000u + uint(a[80u + c]) * 257u + c;
    device Byte8 *q = (device Byte8 *)(s + 16u * c + 64u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) { sum += uint(q->v[i]) * (i + 1u); }
    o[0] = sum;
    o[1] = uint(q->v[0]) | (uint(q->v[7]) << 24);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // IPair x@0 y@4 size8; SQuad p@0 q@2 r@4 t@6 size8; no padding either side
    device IPair *p = (device IPair *)(s + 16u * c);
    p->x = -int(b[9u + c]) - 12345;
    p->y = int(b[30u + c]) - 40000 + int(a[5u + c]);
    device SQuad *q = (device SQuad *)(s + 16u * c);
    o[0] = uint(int(q->p) + 100000) + 7u * uint(int(q->q) + 100000);
    o[1] = uint(int(q->r) + 100000) ^ (uint(int(q->t) + 100000) << 8);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // FPair x@0 y@4 size8; UPair x@0 y@4 size8; no padding either side
    device FPair *p = (device FPair *)(s + 16u * c + 32u);
    p->x = 1.5f + float(c) * 0.25f + float(a[3u + c] & 7u) * 0.125f;
    p->y = -2.25f - float(b[2u + c] & 15u) * 0.5f;
    device UPair *q = (device UPair *)(s + 16u * c + 32u);
    o[0] = q->x;
    o[1] = q->y ^ (q->x >> 16);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // PackA v@0..2 tag@3 x@4 size8; UPair x@0 y@4 size8; no padding either side
    device PackA *p = (device PackA *)(s + 16u * c);
    p->v = packed_uchar3(a[11u + c], a[22u + c], a[33u + c]);
    p->tag = uchar(0xC0u + c);
    p->x = b[15u + c] ^ 0x0F0F0F0Fu;
    device UPair *q = (device UPair *)(s + 16u * c);
    o[0] = q->x;
    o[1] = q->y + uint(a[44u + c]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // UPair x@0 y@4 size8; PackA v@0..2 tag@3 x@4 size8; no padding either side
    device UPair *p = (device UPair *)(s + 16u * c + 64u);
    p->x = uint(a[60u + c]) | (uint(a[70u + c]) << 8) | (uint(a[90u + c]) << 16) | (uint(0x5Au + c) << 24);
    p->y = b[25u + c] + 777u;
    device PackA *q = (device PackA *)(s + 16u * c + 64u);
    o[0] = uint(q->v.x) + 256u * uint(q->v.y) + 65536u * uint(q->v.z);
    o[1] = uint(q->tag) * 100000u + q->x;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // FlagA f@0 v@1 w@2 x@4 size8; UPair x@0 y@4 size8; no padding either side
    device FlagA *p = (device FlagA *)(s + 16u * c);
    p->f = (c & 1u) != 0u;
    p->v = a[15u + c];
    p->w = ushort(b[12u + c]);
    p->x = b[50u + c] ^ 0xDEAD0000u;
    device UPair *q = (device UPair *)(s + 16u * c);
    o[0] = q->x;
    o[1] = q->y ^ (q->x << 4);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // UPair x@0 y@4 size8; FlagA f@0 v@1 w@2 x@4 size8; byte0 written 0/1 so bool read is valid; no padding
    device UPair *p = (device UPair *)(s + 16u * c + 32u);
    p->x = (c & 1u) | (uint(a[25u + c]) << 8) | (uint(ushort(b[18u + c])) << 16);
    p->y = b[33u + c] * 31u + c;
    device FlagA *q = (device FlagA *)(s + 16u * c + 32u);
    o[0] = (q->f ? 1000000u : 0u) + uint(q->v) * 1000u + uint(q->w);
    o[1] = q->x ^ uint(q->w);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // ULongA v@0 size8; UPair x@0 (low word) y@4 (high word) size8; no padding either side
    device ULongA *p = (device ULongA *)(s + 16u * c);
    p->v = (ulong(b[21u + c] ^ 0xABCDEF01u) << 32) | ulong(b[8u + c] + uint(a[9u + c]));
    device UPair *q = (device UPair *)(s + 16u * c);
    o[0] = q->x ^ q->y;
    o[1] = q->y + (q->x >> 13);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // UPair x@0 (low word) y@4 (high word) size8; LongA v@0 size8; no padding either side
    device UPair *p = (device UPair *)(s + 16u * c + 64u);
    p->x = b[14u + c] + uint(a[100u + c]) * 65537u;
    p->y = 0xFFFFFFF0u - c;
    device LongA *q = (device LongA *)(s + 16u * c + 64u);
    ulong bits = ulong(q->v);
    o[0] = uint(bits) ^ uint(bits >> 32);
    o[1] = uint(bits >> (16u + 8u * c)) + (q->v < 0 ? 123456u : 0u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // W8 v[i]@2*i for i=0..7 size16; U4 v[i]@4*i for i=0..3 size16; no padding either side
    device W8 *p = (device W8 *)(s + 16u * c);
    for (uint i = 0u; i < 8u; i++) { p->v[i] = ushort(b[4u + i + c] + uint(a[20u + i]) * 257u); }
    device U4 *q = (device U4 *)(s + 16u * c);
    o[0] = q->v[0] ^ q->v[2];
    o[1] = q->v[1] + q->v[3];
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // U4 v[i]@4*i for i=0..3 size16; W8 v[i]@2*i for i=0..7 size16; no padding either side
    device U4 *p = (device U4 *)(s + 16u * c + 64u);
    for (uint i = 0u; i < 4u; i++) { p->v[i] = b[10u + 5u * i + c] * 2246822519u + i; }
    device W8 *q = (device W8 *)(s + 16u * c + 64u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) { sum += uint(q->v[i]) * (2u * i + 1u); }
    o[0] = sum + uint(a[7u + c]);
    o[1] = uint(q->v[7]) ^ (uint(q->v[0]) << 16);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // Outer in.a@0 in.b@2 in.v@4 tail@8 size12; Flat3 p@0 q@4 r@8 size12; no padding either side
    device Outer *p = (device Outer *)(s + 16u * c);
    p->in.a = ushort(b[6u + c]);
    p->in.b = ushort(0x9000u + uint(a[40u + c]));
    p->in.v = b[28u + c] ^ 0x13579BDFu;
    p->tail = b[44u + c] + c * 100000u;
    device Flat3 *q = (device Flat3 *)(s + 16u * c);
    o[0] = q->p ^ q->q;
    o[1] = q->r + (q->p >> 16);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    // VecA v.x@0 v.y@4 w@8, padding@12..15 size16; Flat3 p@0 q@4 r@8 size12; padding bytes 12..15 are not read
    device VecA *p = (device VecA *)(s + 16u * c + 64u);
    p->v = uint2(b[16u + c] ^ 0x2468ACE0u, b[36u + c] + uint(a[55u + c]));
    p->w = b[52u + c] * 17u + c;
    device Flat3 *q = (device Flat3 *)(s + 16u * c + 64u);
    o[0] = q->p + q->r;
    o[1] = q->q ^ q->r;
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

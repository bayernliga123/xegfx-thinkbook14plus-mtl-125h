// mxbbuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{305436129u,3154650537u},{305438741u,3158320561u},{305442329u,3161990584u},{305445909u,3165660607u}}},
{"q02",{{2281769929u,1492815555u},{2280852439u,1492817610u},{2279934949u,1492819666u},{2279017459u,1492821723u}}},
{"q03",{{2403207707u,3619653515u},{2537425180u,3619653147u},{2671642652u,3619651947u},{2805860124u,3619652035u}}},
{"q04",{{4294961064u,134218769u},{4294960278u,159384601u},{4294960496u,184550432u},{4294965850u,209716264u}}},
{"q05",{{4294963929u,2147469369u},{4294931144u,2147469724u},{4294898359u,2147469823u},{4294865574u,2147469786u}}},
{"q06",{{1543771u,9975u},{1544181u,10024u},{1543807u,10073u},{1543897u,10122u}}},
{"q07",{{3405432401u,1475493156u},{3405418151u,1475493059u},{3405428405u,1475493154u},{3405479583u,1475493569u}}},
{"q08",{{526780786u,1794349784u},{526784876u,1794350567u},{526788966u,1794347782u},{526793056u,1794347173u}}},
{"q09",{{8055096u,622486658u},{8061263u,621962377u},{8067430u,623535248u},{8073597u,623010967u}}},
{"q10",{{43714u,268434600u},{45802u,268434524u},{47890u,268434448u},{33610u,268431556u}}},
{"q11",{{1147894u,298014u},{1147970u,297988u},{1148046u,298218u},{1148122u,298224u}}},
{"q12",{{4294638615u,3779071690u},{4294671383u,3781168687u},{4294704151u,3783266180u},{4294736919u,3785363449u}}},
{"q13",{{1344232308u,2380994904u},{1344240432u,2395674988u},{1344182980u,2410355072u},{1344191024u,2425035156u}}},
{"q14",{{195823130u,1532240552u},{195826754u,1532471520u},{195832426u,1532702232u},{195836050u,1532933200u}}},
{"q15",{{1263739711u,1511472540u},{1263739791u,1511472562u},{1263739871u,1511472600u},{1263739951u,1511472578u}}},
{"q16",{{838934177u,822122718u},{822102853u,838962182u},{872641581u,855821122u},{855793817u,872668522u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct SF { ulong v; uint x; ushort y; };
struct SM { uint x; ulong v; ushort y; };
struct SL { uint x; ushort y; ulong v; };
struct LF { long v; uint x; ushort y; };
struct LM { uint x; long v; ushort y; };
struct LL { ushort y; uint x; long v; };
struct SP { ushort y; ulong v; ushort z; uint x; };
struct SQ { ulong v; ushort y; ushort z; uint x; };
struct SR { ushort y; ushort z; uint x; ulong v; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SF *p = (device SF *)s;
    p->x = b[1] + c * 11u;
    p->y = ushort(a[2 + c] + 300u);
    device uint *h = (device uint *)&p->v;
    h[0] = b[5] ^ (uint(a[10 + c]) << 9);
    h[1] = 0x12340000u + b[6] + c * 7u;
    ulong v = p->v;
    o[0] = uint(v) ^ uint(v >> 32) ^ p->x;
    o[1] = uint(v >> 13) + uint(v >> 47) + uint(p->y);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SM *p = (device SM *)(s + 8);
    p->x = b[2] + c * 13u;
    p->y = ushort(a[20 + c] + 500u);
    device uint *h = (device uint *)&p->v;
    h[0] = b[7] + (uint(a[30 + c]) << 17);
    h[1] = 0x89AB0000u ^ (b[8] + c);
    ulong v = p->v;
    o[0] = uint(v >> 32) - uint(v) + p->x;
    o[1] = uint(v >> 21) ^ uint(v >> 53) ^ uint(p->y);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SL *p = (device SL *)(s + 16);
    p->x = b[3] ^ (c << 8);
    p->y = ushort(a[40 + c] * 3u + 7u);
    device uint *h = (device uint *)&p->v;
    h[0] = 0x0F0F0000u + b[9] + uint(a[50 + c]);
    h[1] = b[10] * 2654435761u + c;
    ulong v = p->v;
    o[0] = uint(v >> 5) + uint(v >> 37) + p->x;
    o[1] = uint(v) ^ uint(v >> 32) ^ (uint(p->y) << 3);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device LF *p = (device LF *)s;
    p->x = b[11] + c;
    p->y = ushort(a[60 + c] + 900u);
    device uint *h = (device uint *)&p->v;
    h[0] = b[12] ^ (uint(a[70 + c]) << 5);
    h[1] = 0xFFFFFFF0u - c * 3u;
    long v = p->v;
    o[0] = uint(v) ^ uint(v >> 32) ^ p->x;
    o[1] = uint(-v >> 9) + uint(p->y);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device LM *p = (device LM *)(s + 24);
    p->x = b[13] - c * 17u;
    p->y = ushort(a[80 + c] * 5u);
    device uint *h = (device uint *)&p->v;
    h[0] = 0x80000000u + b[14] + uint(a[90 + c]);
    h[1] = 0xFFFFFFFFu - c;
    long v = p->v;
    o[0] = uint(v >> 17) + p->x;
    o[1] = uint(-v) ^ uint(-v >> 32) ^ uint(p->y);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device LL *p = (device LL *)(s + 32);
    p->y = ushort(a[100 + c] + 1234u);
    p->x = b[15] + c * 101u;
    device uint *h = (device uint *)&p->v;
    h[0] = b[16] * 97u + uint(a[110 + c]);
    h[1] = 0x00000002u + c;
    long v = p->v;
    o[0] = uint(v >> 31) ^ uint(v) ^ p->x;
    o[1] = uint(v >> 45) + uint(p->y) * 7u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SF *p = (device SF *)(s + 40);
    p->x = b[17] + c * 19u;
    p->y = ushort(a[120 + c] + 77u);
    p->v = (ulong(0xCAFE0000u + b[18] + c) << 32) | ulong(b[19] ^ (uint(a[130 + c]) << 11));
    device uint *h = (device uint *)&p->v;
    o[0] = h[0] ^ h[1] ^ p->x;
    o[1] = (h[0] >> 7) + (h[1] << 3) + uint(p->y);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SM *p = (device SM *)(s + 56);
    p->x = b[20] ^ (c << 12);
    p->y = ushort(a[140 + c] * 9u + 1u);
    p->v = (ulong(b[21] * 40503u + c) << 32) | ulong(0x13570000u + b[22] + uint(a[150 + c]));
    device uint *h = (device uint *)&p->v;
    o[0] = h[1] - h[0] + p->x;
    o[1] = (h[1] >> 9) ^ (h[0] << 5) ^ uint(p->y);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SL *p = (device SL *)(s + 80);
    p->x = b[23] + c * 23u;
    p->y = ushort(a[160 + c] + 2000u);
    p->v = (ulong(uint(a[170 + c]) + 0x2468u + c) << 40) | ulong(b[24] * 31u);
    device uint *h = (device uint *)&p->v;
    o[0] = h[0] + h[1] * 3u + p->x;
    o[1] = (h[0] ^ (h[1] << 8)) + uint(p->y);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device LF *p = (device LF *)(s + 96);
    p->x = b[25] - c;
    p->y = ushort(a[180 + c] * 11u);
    p->v = -((long(b[26] + c * 1000u) << 33) + long(a[190 + c]) + 5);
    device uint *h = (device uint *)&p->v;
    o[0] = h[0] ^ h[1] ^ p->x;
    o[1] = (h[1] >> 4) + (h[0] << 2) + uint(p->y);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device LM *p = (device LM *)(s + 112);
    p->x = b[27] + c * 29u;
    p->y = ushort(a[200 + c] + 3000u);
    p->v = (long(b[28] + c) << 35) - long(a[210 + c]) - 9;
    device uint *h = (device uint *)&p->v;
    o[0] = h[1] * 5u - h[0] + p->x;
    o[1] = (h[0] >> 13) ^ h[1] ^ (uint(p->y) << 1);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device LL *p = (device LL *)(s + 136);
    p->y = ushort(a[220 + c] * 13u + 2u);
    p->x = b[29] ^ (c << 16);
    p->v = -((long(uint(a[230 + c]) + 3u + c) << 44) + long(b[30]));
    device uint *h = (device uint *)&p->v;
    o[0] = h[0] + h[1] + p->x;
    o[1] = (h[1] << 6) ^ (h[0] >> 3) ^ uint(p->y);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SP *p = (device SP *)s;
    p->y = ushort(a[5 + c] + 111u);
    p->z = ushort(a[15 + c] + 2222u);
    p->x = b[31] + c * 31u;
    device uint *h = (device uint *)&p->v;
    h[0] = b[32] ^ (uint(a[25 + c]) << 21);
    h[1] = 0x77AA0000u + b[33] - c;
    ulong v = p->v;
    o[0] = uint(v >> 19) ^ p->x ^ uint(p->y);
    o[1] = uint(v) + uint(v >> 32) + uint(p->z) * 3u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SQ *p = (device SQ *)(s + 24);
    p->y = ushort(a[35 + c] + 333u);
    p->z = ushort(a[45 + c] * 7u);
    p->x = b[34] - c * 37u;
    p->v = (ulong(0x0BAD0000u + b[35] + c * 3u) << 32) | ulong(b[36] + (uint(a[55 + c]) << 15));
    device uint *h = (device uint *)&p->v;
    o[0] = h[1] ^ (h[0] >> 6) ^ p->x;
    o[1] = h[0] + (h[1] << 9) + uint(p->y) + uint(p->z);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SR *p = (device SR *)(s + 40);
    p->y = ushort(a[65 + c] + 444u);
    p->z = ushort(a[75 + c] + 5555u);
    p->x = b[37] + c * 41u;
    device uint *h = (device uint *)&p->v;
    h[1] = 0x5A5A0000u ^ (b[38] + c);
    h[0] = b[39] * 131u + uint(a[85 + c]);
    ulong v = p->v;
    o[0] = uint(v >> 27) + p->x + uint(p->y);
    o[1] = uint(v) ^ uint(v >> 32) ^ (uint(p->z) << 2);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SM *p = (device SM *)s;
    for (uint i = 0; i < 4u; i++) {
        p[i].x = b[40 + i] + i * 100u;
        p[i].y = ushort(a[95 + i * 4u + c] + 600u + i);
        device uint *h = (device uint *)&p[i].v;
        h[0] = b[44 + i] ^ (uint(a[115 + i * 3u + c]) << 8);
        h[1] = 0x31000000u + i * 0x01010101u + c;
    }
    ulong v = p[c].v;
    ulong w = p[c ^ 1u].v;
    o[0] = uint(v) ^ uint(w >> 32) ^ p[c].x;
    o[1] = uint(v >> 32) + uint(w) + uint(p[c].y) + uint(p[c ^ 1u].y);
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

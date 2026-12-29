// mw7buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{209113u,16623575u},{242636u,21489463u},{67199u,106775u},{100722u,9726769u}}},
{"q02",{{232021u,17577417u},{475793u,3734703u},{327245u,1921353u},{16777u,12984656u}}},
{"q03",{{153261u,120597624u},{183400u,132613531u},{789754u,106517278u},{819893u,118433299u}}},
{"q04",{{99730u,26097875u},{102687u,26206776u},{296426u,26036344u},{299351u,26068232u}}},
{"q05",{{46168u,51045897u},{315244u,55689147u},{60852u,53269735u},{329800u,57882707u}}},
{"q06",{{5297660u,38361635u},{5023837u,99009886u},{5301266u,38365817u},{5026963u,99005310u}}},
{"q07",{{67054u,40121536u},{67145u,40122656u},{211735u,59212429u},{211855u,59250540u}}},
{"q08",{{443366u,16009443u},{406150u,16424124u},{468644u,18521330u},{641328u,15173186u}}},
{"q09",{{189161u,59812u},{230181u,63516u},{182097u,67380u},{157245u,61420u}}},
{"q10",{{209593u,89108u},{113513u,80696u},{236345u,100044u},{105753u,64224u}}},
{"q11",{{135260u,12541275u},{145932u,15188995u},{110838u,9917075u},{122150u,12827097u}}},
{"q12",{{109829u,104902829u},{109006u,104002054u},{109575u,104702815u},{118048u,109096796u}}},
{"q13",{{728027u,21070213u},{75770u,4506264u},{397720u,10530546u},{769719u,19720992u}}},
{"q14",{{87500u,23906239u},{488242u,36942602u},{367832u,41697539u},{793278u,54735900u}}},
{"q15",{{451136u,37249847u},{121460u,38194579u},{481294u,39473973u},{177110u,40416695u}}},
{"q16",{{147370u,37876442u},{464647u,25444418u},{480311u,24539184u},{512418u,44144870u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Cell { uint v; uchar tag; uchar pad[3]; };
struct Row { uint v[8]; uchar tag; uchar pad[3]; };
__attribute__((noinline)) uint useDevU(device uchar *p, uint i, uint v) { uint old = uint(p[i]); p[i] = uchar(old + v); return uint(p[i]) * 257u + old; }
__attribute__((noinline)) uint useThrU(thread uchar *p, uint i, uint v) { uint old = uint(p[i]); p[i] = uchar(old ^ v); return uint(p[i]) * 131u + old; }
__attribute__((noinline)) uint useDevUS(device ushort *p, uint i, uint v) { uint old = uint(p[i]); p[i] = ushort(old + v); return uint(p[i]) * 17u + old; }
__attribute__((noinline)) uint useThrUint(thread uint *p, uint i, uint v) { uint old = p[i]; p[i] = old + v; return p[i] ^ (old << 3); }
__attribute__((noinline)) uint useDevUint(device uint *p, uint i, uint v) { uint old = p[i]; p[i] = old ^ v; return p[i] + (old >> 2); }
__attribute__((noinline)) uint useDevChar(device char *p, uint i, int v) { int old = int(p[i]); p[i] = char(old + v); return uint(int(p[i]) + 100) * 19u + uint(old + 100); }
__attribute__((noinline)) uint useThrShort(thread short *p, uint i, int v) { int old = int(p[i]); p[i] = short(old + v); return uint(int(p[i]) + 1000) * 13u + uint(old + 1000); }
__attribute__((noinline)) uint useDevUNeg(device uchar *p, int i, uint v) { uint old = uint(p[i]); p[i] = uchar(old + v); return uint(p[i]) * 71u + old; }
__attribute__((noinline)) uint useDevCell(device Cell *p, uint v) { uint old = p[1].v; p[1].v = old + v; p[0].tag = uchar(uint(p[0].tag) + v); return p[1].v ^ (old << 1) ^ uint(p[0].tag); }
__attribute__((noinline)) uint useThrCell(thread Cell *p, uint v) { uint old = p[1].v; p[1].v = old ^ v; p[0].tag = uchar(uint(p[0].tag) ^ v); return p[1].v + (old >> 1) + uint(p[0].tag); }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[19] = a[20u + c * 10u]; s[83] = a[90u + c * 10u]; s[21] = a[30u + c * 10u]; s[85] = a[120u + c * 10u];
    device uchar *p = (c & 1u) != 0u ? s + 80 : s + 16;
    uint old = uint(p[3]); p[3] = uchar(old + b[c] + 5u);
    uint h = useDevU(p, 5u, 37u + c * 11u);
    o[0] = old * 1000u + uint(p[3]) * 10u + h;
    o[1] = uint(s[19]) * 100000u + uint(s[83]) * 1000u + uint(s[21]) * 10u + uint(s[85]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar t[64];
    for (uint i = 0u; i < 64u; i++) t[i] = uchar(uint(a[i + c * 16u]) ^ (i * 3u));
    thread uchar *p;
    if (c >= 2u) p = t + 40; else p = t + 8;
    uint old = uint(p[3]); p[3] = uchar(old + uint(a[7u + c]) + 9u);
    uint h = useThrU(p, 6u, 0x5Au + c);
    o[0] = old * 2000u + uint(p[3]) + h + b[3u + c];
    o[1] = uint(t[11]) * 100000u + uint(t[43]) * 1000u + uint(t[14]) * 10u + uint(t[46]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort *w = (device ushort *)s;
    w[18] = ushort(uint(a[11u + c * 17u]) + 1000u); w[50] = ushort(uint(a[80u + c * 17u]) + 2000u);
    w[19] = ushort(b[2u + c] & 0xFFFFu); w[51] = ushort(b[30u + c] & 0xFFFFu);
    device ushort *p = c < 2u ? w + 16 : w + 48;
    uint old = uint(p[2]); p[2] = ushort(old + 123u + c);
    uint h = useDevUS(p, 3u, 456u + c * 7u);
    o[0] = old * 100u + uint(p[2]) + h;
    o[1] = uint(w[18]) * 100000u + uint(w[50]) * 100u + uint(w[19]) + uint(w[51]) * 3u;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint t[32];
    for (uint i = 0u; i < 32u; i++) t[i] = b[i] + i * 7u + c + uint(a[i + c]);
    thread uint *p = (c & 2u) != 0u ? t + 20 : t + 3;
    uint old = p[2]; p[2] = old + b[10u + c];
    uint h = useThrUint(p, 4u, 777u + c * 13u);
    o[0] = old + p[2] * 3u + h;
    o[1] = t[5] * 100u + t[22] * 10u + t[7] + t[24] * 1000u;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    w[6] = b[5u + c] + uint(a[3u + c]); w[22] = b[40u + c] + uint(a[50u + c]);
    w[8] = b[9u + c]; w[24] = b[50u + c];
    device uint *p;
    if (c == 1u || c == 3u) p = w + 20; else p = w + 4;
    uint old = p[2]; p[2] = old + 1111u + c;
    uint h = useDevUint(p, 4u, 0x1234u + c);
    o[0] = old * 5u + p[2] + h;
    o[1] = w[6] * 100u + w[22] * 10u + w[8] + w[24] * 1000u;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Row r[4];
    for (uint i = 0u; i < 4u; i++) { for (uint j = 0u; j < 8u; j++) r[i].v[j] = b[i * 8u + j] + c + uint(a[i * 20u + j]); r[i].tag = a[i * 31u + c]; r[i].pad[0] = 0; r[i].pad[1] = 0; r[i].pad[2] = 0; }
    thread uint *p = (c & 1u) == 0u ? r[3].v : r[1].v;
    uint old = p[2]; p[2] = old ^ 0xABCDEu;
    uint h = useThrUint(p, 5u, 999u + c);
    o[0] = old + p[2] * 7u + h + uint(r[1].tag) + uint(r[3].tag) * 256u;
    o[1] = r[1].v[2] * 100u + r[3].v[2] * 10u + r[1].v[5] + r[3].v[5] * 1000u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Row *r = (device Row *)s;
    for (uint i = 0u; i < 5u; i++) { for (uint j = 0u; j < 8u; j++) r[i].v[j] = b[(i * 8u + j) & 63u] + i * 100u + c; r[i].tag = a[i * 40u + c]; r[i].pad[0] = 0; r[i].pad[1] = 0; r[i].pad[2] = 0; }
    device uint *p = c > 1u ? r[4].v : r[1].v;
    uint old = p[3]; p[3] = old + 2222u;
    uint h = useDevUint(p, 6u, 0x7777u + c * 3u);
    o[0] = old * 3u + p[3] + h + uint(r[1].tag) * 10u + uint(r[4].tag);
    o[1] = r[1].v[3] * 100u + r[4].v[3] * 10u + r[1].v[6] + r[4].v[6] * 1000u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar m[4][16];
    for (uint i = 0u; i < 4u; i++) for (uint j = 0u; j < 16u; j++) m[i][j] = uchar(uint(a[i * 50u + j + c * 3u]) + i * 17u);
    thread uchar *p = ((c + 1u) & 2u) != 0u ? m[3] : m[1];
    uint old = uint(p[4]); p[4] = uchar(old + uint(b[c] & 255u));
    uint h = useThrU(p, 9u, 0x33u + c);
    o[0] = old * 3000u + uint(p[4]) + h;
    o[1] = uint(m[1][4]) * 100000u + uint(m[3][4]) * 1000u + uint(m[1][9]) * 10u + uint(m[3][9]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 16u; i++) { s[32u + i] = a[10u + i * 3u + c]; s[128u + i] = a[150u + i * 3u + c]; }
    uint acc = b[c];
    device uchar *p = s + 32;
    for (uint i = 0u; i < 8u; i++) {
        p = ((uint(a[40u + i * 13u + c * 7u]) >> (i & 3u)) & 1u) != 0u ? s + 128 : s + 32;
        uint old = uint(p[i]); p[i] = uchar(old + i * 3u + c);
        acc += old * (i + 2u) + uint(p[i]);
        acc += useDevU(p, i + 8u, i + 1u + c);
    }
    uint tail = 0u;
    for (uint i = 0u; i < 16u; i++) tail += uint(s[32u + i]) * (i + 1u) + uint(s[128u + i]) * (i + 17u);
    o[0] = acc; o[1] = tail;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar t[128];
    for (uint i = 0u; i < 128u; i++) t[i] = uchar(uint(a[i + c * 20u]) ^ (i & 31u));
    uint acc = b[20u + c];
    thread uchar *p = t + 16;
    for (uint i = 0u; i < 8u; i++) {
        if (((i + c) & 1u) != 0u) p = t + 80; else p = t + 16;
        uint old = uint(p[i]); p[i] = uchar(old ^ (0x40u + i));
        acc += old * (i + 3u) + uint(p[i]) * 2u;
        acc += useThrU(p, i + 8u, 0x21u + i + c);
    }
    uint tail = 0u;
    for (uint i = 0u; i < 16u; i++) tail += uint(t[16u + i]) * (i + 5u) + uint(t[80u + i]) * (i + 23u);
    o[0] = acc; o[1] = tail;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device char *q = (device char *)s;
    q[30] = char(int(a[15u + c * 21u] & 63u) - 20); q[90] = char(int(a[100u + c * 21u] & 63u) - 30);
    q[33] = char(int(a[40u + c] & 31u) - 10); q[93] = char(int(a[140u + c] & 31u) - 15);
    device char *p = (c & 1u) != 0u ? q + 24 : q + 84;
    int old = int(p[6]); p[6] = char(old + 7 + int(c));
    uint h = useDevChar(p, 9u, -3 - int(c));
    o[0] = uint(old + 100) * 1000u + uint(int(p[6]) + 100) + h + b[c];
    o[1] = uint(int(q[30]) + 100) * 100000u + uint(int(q[90]) + 100) * 1000u + uint(int(q[33]) + 100) * 10u + uint(int(q[93]) + 100);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short t[32];
    for (uint i = 0u; i < 32u; i++) t[i] = short(int(b[i] & 255u) - 100 + int(i) + int(a[i + c] & 15u));
    thread short *p = c < 3u ? t + 20 : t + 4;
    int old = int(p[2]); p[2] = short(old + 50 + int(c));
    uint h = useThrShort(p, 5u, -25 - int(c));
    o[0] = uint(old + 1000) * 100u + uint(int(p[2]) + 1000) + h;
    o[1] = uint(int(t[6]) + 1000) * 100000u + uint(int(t[22]) + 1000) * 100u + uint(int(t[9]) + 1000) + uint(int(t[25]) + 1000) * 3u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[60] = a[25u + c * 13u]; s[156] = a[170u + c * 13u]; s[58] = a[45u + c * 13u]; s[154] = a[200u + c * 13u];
    device uchar *p = c >= 2u ? s + 160 : s + 64;
    uint old = uint(p[-4]); p[-4] = uchar(old + 31u + c);
    uint h = useDevUNeg(p, -6, 47u + c * 5u);
    o[0] = old * 4000u + uint(p[-4]) + h + b[8u + c];
    o[1] = uint(s[60]) * 100000u + uint(s[156]) * 1000u + uint(s[58]) * 10u + uint(s[154]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint t[32];
    for (uint i = 0u; i < 32u; i++) t[i] = b[(i + c * 8u) & 63u] + uint(a[i * 5u + c]);
    thread uint *p = (c & 1u) != 0u ? t + 18 : t + 2;
    uint old = p[1]; p[1] = old + 3333u;
    uint h = useThrUint(p + 3, 2u, 4444u + c);
    o[0] = old * 9u + p[1] + h;
    o[1] = t[3] * 100u + t[19] * 10u + t[7] + t[23] * 1000u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Cell *cells = (device Cell *)(s + 32);
    for (uint i = 0u; i < 6u; i++) { cells[i].v = b[i * 7u + c] + i * 100u; cells[i].tag = a[i * 37u + c]; cells[i].pad[0] = 0; cells[i].pad[1] = 0; cells[i].pad[2] = 0; }
    device Cell *p = (c == 0u || c == 2u) ? cells + 4 : cells + 1;
    uint old = p[0].v; p[0].v = old + 5555u; p[0].tag = uchar(uint(p[0].tag) + 3u);
    uint h = useDevCell(p, 666u + c);
    o[0] = old * 11u + p[0].v + h;
    o[1] = cells[1].v * 100u + cells[4].v * 10u + cells[2].v + cells[5].v * 1000u + uint(cells[1].tag) + uint(cells[4].tag) * 7u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell cells[8];
    for (uint i = 0u; i < 8u; i++) { cells[i].v = b[i * 5u + c] + uint(a[i * 23u + c]); cells[i].tag = a[i * 29u + c]; cells[i].pad[0] = 0; cells[i].pad[1] = 0; cells[i].pad[2] = 0; }
    thread Cell *p;
    if (c > 0u) p = cells + 5; else p = cells + 1;
    uint old = p[0].v; p[0].v = old ^ 0x13579u; p[0].tag = uchar(uint(p[0].tag) ^ 0x2Au);
    uint h = useThrCell(p, 0x2468u + c);
    o[0] = old * 13u + p[0].v + h;
    o[1] = cells[1].v * 100u + cells[5].v * 10u + cells[2].v + cells[6].v * 1000u + uint(cells[1].tag) + uint(cells[5].tag) * 7u;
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

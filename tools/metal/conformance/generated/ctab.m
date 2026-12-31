// ctab: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{52u,103u},{37u,85u},{23u,68u},{10u,52u}}},
{"q02",{{400u,24u},{675u,126u},{625u,45u},{650u,99u}}},
{"q03",{{2u,116u},{30u,237u},{35u,358u},{100u,479u}}},
{"q04",{{3100u,197u},{5200u,295u},{7300u,393u},{9400u,91u}}},
{"q05",{{122u,680u},{190u,800u},{275u,900u},{378u,980u}}},
{"q06",{{61u,1090u},{129u,980u},{219u,870u},{295u,800u}}},
{"q07",{{500u,8u},{490u,7u},{467u,6u},{430u,5u}}},
{"q08",{{122u,122u},{600u,80u},{242u,85u},{440u,120u}}},
{"q09",{{24u,64u},{40u,64u},{180u,340u},{160u,340u}}},
{"q10",{{122u,182u},{10u,210u},{68u,188u},{37u,197u}}},
{"q11",{{1011u,11u},{1022u,33u},{1033u,66u},{1044u,110u}}},
{"q12",{{1u,537u},{2u,452u},{3u,368u},{4u,285u}}},
{"q13",{{103u,105u},{205u,207u},{307u,309u},{409u,3u}}},
{"q14",{{10u,3u},{100u,30u},{80u,30u},{1000u,300u}}},
{"q15",{{1u,5u},{20u,50u},{25u,40u},{400u,500u}}},
{"q16",{{78u,874845962u},{108u,1144268055u},{140u,1430533157u},{174u,1733641268u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Pair { uchar x; uint y; };
struct Holder { uint v[4]; uint extra; };
constant uint T8[8] = {10u, 23u, 37u, 52u, 68u, 85u, 103u, 122u};
constant uint U8[8] = {200u, 180u, 160u, 140u, 120u, 100u, 80u, 60u};
constant uint A4[4] = {5u, 11u, 19u, 29u};
constant uint B4[4] = {100u, 90u, 80u, 70u};
constant float3 K4[4] = {float3(1.5f, 2.0f, 0.5f), float3(2.25f, 1.0f, 3.5f), float3(0.5f, 4.5f, 1.25f), float3(3.0f, 0.75f, 2.75f)};
constant uint M[4][4] = {{1u, 2u, 3u, 4u}, {10u, 20u, 30u, 40u}, {5u, 15u, 25u, 35u}, {100u, 200u, 300u, 400u}};
constant Pair PT[4] = {{uchar(3), 100u}, {uchar(5), 200u}, {uchar(7), 300u}, {uchar(9), 400u}};
constant uint IDX[4] = {7u, 0u, 4u, 2u};
constant Holder H = {{11u, 22u, 33u, 44u}, 1000u};
static uint sum_ptr(constant uint *t, uint n) { uint sum = 0u; for (uint i = 0u; i < n; i++) sum += t[i]; return sum; }
static uint ref_pair(constant uint (&t)[4], uint i) { return t[i] * 10u + t[(i + 1u) & 3u]; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint i = uint(a[c]) & 7u; o[0] = T8[i]; o[1] = T8[(i + 3u) & 7u]; }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { float3 k = K4[c]; o[0] = uint((k.x + k.y + k.z) * 100.0f); o[1] = uint(k.x * k.y * k.z * 16.0f); }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint col = 0u; for (uint i = 0u; i < 4u; i++) col += M[i][c]; o[0] = M[c][(c + 1u) & 3u]; o[1] = col; }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = uint(PT[c].x) * 1000u + PT[c].y; o[1] = PT[(c + 1u) & 3u].y - uint(PT[c].x); }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = sum_ptr(T8, c + 4u); o[1] = sum_ptr(U8, c + 4u); }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = ref_pair(A4, c); o[1] = ref_pair(B4, c); }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = T8 + c; uint sum = 0u; uint n = 0u; while (p < T8 + 8) { sum += *p; p++; n++; } o[0] = sum; o[1] = n; }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *t; if ((c & 1u) == 0u) t = T8; else t = U8; uint sum = 0u; for (uint i = 0u; i < 4u; i++) sum += t[c + i]; o[0] = sum; o[1] = t[7u - c]; }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *t = (c < 2u) ? A4 : B4; o[0] = t[c] + t[(c + 2u) & 3u]; o[1] = sum_ptr(t, 4u); }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint i = IDX[c]; o[0] = T8[i]; o[1] = T8[i] + U8[i]; }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = H.v; o[0] = p[c] + H.extra; o[1] = sum_ptr(p, c + 1u); }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = &T8[c + 2u]; constant uint *q = &T8[1]; o[0] = uint(p - q); o[1] = uint((T8 + 7) - p) * 100u + *p; }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant Pair *p = PT + c; constant Pair *q = PT + ((c + 1u) & 3u); o[0] = p->y + uint(p->x); o[1] = uint(q - PT) * 100u + uint(q->x); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *row = M[c]; o[0] = sum_ptr(row, 4u); o[1] = row[3] - row[0]; }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint (&row)[4] = M[c]; o[0] = row[c]; o[1] = row[0] + row[3]; }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = T8; for (uint i = 0u; i < 8u; i++) s[i] = uchar(p[i]); o[0] = uint(s[c]) + uint(s[c + 4u]); o[1] = uint(s[c]) | (uint(s[c + 1u]) << 8u) | (uint(s[c + 2u]) << 16u) | (uint(s[c + 3u]) << 24u); }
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

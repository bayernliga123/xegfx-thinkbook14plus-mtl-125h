// mxcbuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{629u,4567u},{451u,4570u},{673u,4637u},{495u,4640u}}},
{"q02",{{6275u,2365u},{5602u,1906u},{3521u,1831u},{2848u,1372u}}},
{"q03",{{1448u,1207u},{1776u,1261u},{2148u,1326u},{2476u,1380u}}},
{"q04",{{1308u,8518u},{1291u,8547u},{1074u,8544u},{1057u,8573u}}},
{"q05",{{898u,6103u},{847u,6086u},{688u,6197u},{637u,6180u}}},
{"q06",{{4387u,7200u},{4942u,4443u},{5045u,6114u},{4800u,5757u}}},
{"q07",{{3665u,4617u},{4160u,5592u},{2439u,2991u},{1766u,1998u}}},
{"q08",{{5270u,6978u},{5332u,6042u},{5778u,7480u},{6224u,7920u}}},
{"q09",{{3718u,6295u},{3454u,6344u},{3157u,6162u},{2926u,6442u}}},
{"q10",{{21428u,23289u},{12487u,14370u},{7630u,5415u},{6869u,8748u}}},
{"q11",{{1975u,7888u},{1750u,7357u},{2665u,9286u},{2439u,8752u}}},
{"q12",{{10543u,23141u},{11142u,23878u},{11456u,24698u},{11537u,25507u}}},
{"q13",{{15012u,1208u},{7453u,732u},{71571u,4785u},{65195u,4400u}}},
{"q14",{{5918u,6463u},{5388u,5408u},{4858u,4353u},{6376u,5858u}}},
{"q15",{{8815u,23513u},{9736u,26052u},{10142u,27045u},{10457u,27760u}}},
{"q16",{{14143u,26404u},{13041u,29891u},{9588u,23014u},{10535u,27145u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S1 { bool on; uchar tag; bool off; uchar code; };
struct S2 { uchar tag; bool flags[5]; uchar tail; };
struct S3 { bool flags[8]; uchar n; };
struct S4 { uint base; bool on; uchar tag; };
struct S5 { bool on; uint base; uchar tag; bool last; };
struct S6 { uchar pre[3]; bool flags[4]; uchar post[2]; };
struct Inner { bool on; uchar tag; bool flags[3]; };
struct Outer { uchar head; Inner inr; bool tail; uchar code; };
struct ArrS { S1 items[3]; uchar tail; bool done; };
struct BoolOnly { bool v[6]; };
struct Mix { bool a; bool b; uchar x; bool cflag; ushort w; bool d; };
uint cnt1(thread S1 &x) { return (x.on ? 1u : 0u) + (x.off ? 2u : 0u) + uint(x.tag) * 4u + uint(x.code); }
void inv1(thread S1 &x) { x.on = !x.on; x.off = !x.off; x.code = uchar(uint(x.code) + 9u); }
S1 flip1(S1 x) { x.on = !x.on; x.off = !x.off; x.tag = uchar(uint(x.tag) ^ 90u); return x; }
uint cnt2(thread S2 &x) { uint t = uint(x.tag) + uint(x.tail) * 16u; for (uint i = 0u; i < 5u; i++) { if (x.flags[i]) t += (i + 1u) * 32u; } return t; }
void inv2(thread S2 &x) { for (uint i = 0u; i < 5u; i++) x.flags[i] = !x.flags[i]; x.tail = uchar(uint(x.tail) + 7u); }
S2 copy2(S2 x) { x.tag = uchar(uint(x.tag) + 3u); x.flags[0] = !x.flags[0]; return x; }
uint cnt2dev(device S2 &x) { uint t = uint(x.tag) * 3u + uint(x.tail); for (uint i = 0u; i < 5u; i++) { if (x.flags[i]) t += (i + 2u) * 64u; } return t; }
void inv2dev(device S2 &x) { for (uint i = 0u; i < 5u; i++) x.flags[i] = !x.flags[i]; x.tag = uchar(uint(x.tag) ^ 15u); }
uint cnt3val(S3 x) { uint t = uint(x.n) * 8u; for (uint i = 0u; i < 8u; i++) { if (x.flags[i]) t += (i + 1u); } return t; }
void inv3(thread S3 &x) { for (uint i = 0u; i < 8u; i++) x.flags[i] = !x.flags[i]; x.n = uchar(uint(x.n) + 5u); }
S3 flip3(S3 x) { inv3(x); x.flags[7] = !x.flags[7]; return x; }
uint cnt5dev(device S5 &x) { return (x.on ? 100u : 0u) + (x.last ? 200u : 0u) + uint(x.tag) + (x.base & 63u); }
void inv5dev(device S5 &x) { x.on = !x.on; x.last = !x.last; x.tag = uchar(uint(x.tag) + 11u); }
uint cnt6(thread S6 &x) { uint t = 0u; for (uint i = 0u; i < 3u; i++) t += uint(x.pre[i]) * (i + 1u); for (uint i = 0u; i < 4u; i++) { if (x.flags[i]) t += (i + 1u) * 100u; } for (uint i = 0u; i < 2u; i++) t += uint(x.post[i]) * (i + 4u); return t; }
void inv6(thread S6 &x) { for (uint i = 0u; i < 4u; i++) x.flags[i] = !x.flags[i]; x.post[0] = uchar(uint(x.post[0]) ^ 51u); }
uint cntOuter(thread Outer &x) { uint t = uint(x.head) + uint(x.code) * 8u + (x.tail ? 400u : 0u) + (x.inr.on ? 200u : 0u) + uint(x.inr.tag) * 2u; for (uint i = 0u; i < 3u; i++) { if (x.inr.flags[i]) t += (i + 1u) * 40u; } return t; }
Outer flipOuter(Outer x) { x.tail = !x.tail; x.inr.on = !x.inr.on; for (uint i = 0u; i < 3u; i++) x.inr.flags[i] = !x.inr.flags[i]; x.code = uchar(uint(x.code) + 13u); return x; }
uint cntArr(thread ArrS &x) { uint t = uint(x.tail) + (x.done ? 500u : 0u); for (uint i = 0u; i < 3u; i++) t += cnt1(x.items[i]) * (i + 1u); return t; }
void invArr(thread ArrS &x) { for (uint i = 0u; i < 3u; i++) inv1(x.items[i]); x.done = !x.done; }
uint cntBool(thread BoolOnly &x) { uint t = 0u; for (uint i = 0u; i < 6u; i++) { if (x.v[i]) t += (1u << i); } return t; }
BoolOnly flipBool(BoolOnly x) { for (uint i = 0u; i < 6u; i++) x.v[i] = !x.v[i]; return x; }
uint cntMixVal(Mix x) { return (x.a ? 1u : 0u) + (x.b ? 2u : 0u) + (x.cflag ? 4u : 0u) + (x.d ? 8u : 0u) + uint(x.x) * 16u + uint(x.w); }
void invMix(thread Mix &x) { x.a = !x.a; x.b = !x.b; x.cflag = !x.cflag; x.d = !x.d; x.x = uchar(uint(x.x) + 6u); }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S1 x; x.on = ((a[3 + c] & 1u) != 0u); x.tag = a[10 + c]; x.off = ((b[2 + c] & 16u) != 0u); x.code = uchar(b[5 + c] & 63u);
  uint before = cnt1(x); S1 y = flip1(x); inv1(x);
  o[0] = before + cnt1(y) * 3u; o[1] = cnt1(x) + uint(sizeof(S1)) * 1000u + uint(s[0]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S2 x; x.tag = a[20 + c * 3u]; x.tail = uchar(b[7 + c] & 127u);
  for (uint i = 0u; i < 5u; i++) x.flags[i] = (((uint(a[30 + c]) >> i) & 1u) != 0u);
  uint before = cnt2(x); S2 y = copy2(x); inv2(x);
  o[0] = before + cnt2(y) * 2u; o[1] = cnt2(x) + uint(s[1]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S3 x; x.n = a[40 + c];
  for (uint i = 0u; i < 8u; i++) x.flags[i] = (((b[10 + c] >> (i + 2u)) & 1u) != 0u);
  uint before = cnt3val(x); inv3(x);
  o[0] = before * 5u + cnt3val(x); o[1] = cnt3val(flip3(x)) + uint(sizeof(S3)) * 100u;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S4 x; x.base = b[12 + c]; x.on = ((a[50 + c] & 4u) != 0u); x.tag = a[60 + c];
  device S4 *p = reinterpret_cast<device S4 *>(s); *p = x;
  uint t = (p->on ? 700u : 0u) + uint(p->tag) + (p->base & 255u);
  p->on = !p->on; S4 y = *p;
  o[0] = t + (y.on ? 900u : 0u); o[1] = uint(sizeof(S4)) * 1000u + uint(y.tag) * 3u + (y.base & 31u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S5 *p = reinterpret_cast<device S5 *>(s);
  p->on = ((a[70 + c] & 2u) != 0u); p->base = b[15 + c]; p->tag = a[80 + c]; p->last = (c >= 2u);
  uint before = cnt5dev(*p); inv5dev(*p);
  o[0] = before + cnt5dev(*p) * 2u; o[1] = uint(sizeof(S5)) * 500u + uint(p->tag) + (p->base & 127u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S6 x;
  for (uint i = 0u; i < 3u; i++) x.pre[i] = a[90 + c + i];
  for (uint i = 0u; i < 4u; i++) x.flags[i] = (((uint(a[100 + c]) >> (i + 1u)) & 1u) != 0u);
  for (uint i = 0u; i < 2u; i++) x.post[i] = uchar((b[18 + c] >> (i * 5u)) & 63u);
  S6 y = x; inv6(y);
  o[0] = cnt6(x) + cnt6(y) * 2u; o[1] = cnt6(x) * 3u + uint(sizeof(S6)) * 77u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  Outer x; x.head = a[110 + c]; x.inr.on = ((b[20 + c] & 8u) != 0u); x.inr.tag = a[120 + c];
  for (uint i = 0u; i < 3u; i++) x.inr.flags[i] = (((uint(a[130 + c]) >> i) & 1u) != 0u);
  x.tail = (c != 1u); x.code = uchar(b[23 + c] & 95u);
  Outer y = flipOuter(x);
  o[0] = cntOuter(x) + cntOuter(y) * 2u; o[1] = cntOuter(y) * 3u + uint(sizeof(Outer)) * 111u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  ArrS x; x.tail = a[140 + c]; x.done = ((a[145 + c] & 8u) != 0u);
  for (uint i = 0u; i < 3u; i++) { x.items[i].on = (((uint(a[150 + c]) >> i) & 1u) != 0u); x.items[i].tag = a[155 + c + i * 2u]; x.items[i].off = ((b[25 + c + i] & 32u) != 0u); x.items[i].code = uchar(b[29 + c] & 31u) ; }
  uint before = cntArr(x); ArrS y = x; invArr(y);
  o[0] = before + cntArr(y); o[1] = cntArr(x) * 2u + uint(sizeof(ArrS)) * 90u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  BoolOnly x;
  for (uint i = 0u; i < 6u; i++) x.v[i] = (((b[32 + c] >> (i + 3u)) & 1u) != 0u);
  BoolOnly y = flipBool(x); BoolOnly z = y; z.v[c] = !z.v[c]; z.v[5] = x.v[0];
  o[0] = cntBool(x) * 100u + cntBool(y) * 10u + cntBool(z); o[1] = uint(a[160 + c]) + cntBool(z) * 7u + uint(sizeof(BoolOnly)) * 1000u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  Mix x; x.a = ((a[170 + c] & 1u) != 0u); x.b = ((a[171 + c] & 2u) != 0u); x.x = a[180 + c]; x.cflag = (c == 0u || c == 3u); x.w = ushort(b[36 + c] & 4095u); x.d = ((b[40 + c] & 64u) != 0u);
  uint before = cntMixVal(x); invMix(x);
  o[0] = before + cntMixVal(x) * 2u; o[1] = cntMixVal(x) * 3u + uint(sizeof(Mix)) * 222u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S2 *p = reinterpret_cast<device S2 *>(s);
  p->tag = a[190 + c]; p->tail = uchar(b[42 + c] & 111u);
  for (uint i = 0u; i < 5u; i++) p->flags[i] = (((uint(a[195 + c]) >> (i + 2u)) & 1u) != 0u);
  uint before = cnt2dev(*p); inv2dev(*p);
  uint bytes = 0u; for (uint i = 0u; i < 7u; i++) bytes += uint(s[i]) * (i + 1u);
  o[0] = before + cnt2dev(*p) + bytes; o[1] = bytes * 3u + uint(sizeof(S2)) * 1000u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S1 arr[4]; uint total = 0u;
  for (uint i = 0u; i < 4u; i++) { arr[i].on = (((uint(a[200 + c]) >> i) & 1u) != 0u); arr[i].tag = a[205 + c + i]; arr[i].off = ((b[45 + c + i] & 4u) != 0u); arr[i].code = uchar((b[50 + c] >> i) & 15u); }
  for (uint i = 0u; i < 4u; i++) { if ((i & 1u) == (c & 1u)) inv1(arr[i]); total += cnt1(arr[i]) * (i + 2u); }
  S1 y = flip1(arr[c]);
  o[0] = total + cnt1(y); o[1] = total * 2u + cnt1(arr[3 - c]) * 5u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S3 x; x.n = uchar(b[53 + c] & 77u);
  for (uint i = 0u; i < 8u; i++) x.flags[i] = (((uint(a[210 + c]) >> (i & 7u)) & 1u) != 0u) != ((i & 1u) == 0u);
  S3 y = x; S3 z = flip3(y); inv3(y);
  o[0] = cnt3val(x) * 10u + cnt3val(y) + cnt3val(z) * 100u; o[1] = cnt3val(z) * 7u + uint(a[215 + c]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  Outer x; Outer y;
  x.head = a[220 + c]; x.inr.on = true; x.inr.tag = a[224 + c]; x.tail = false; x.code = uchar(c * 17u + 3u);
  y.head = a[228 + c]; y.inr.on = false; y.inr.tag = a[232 + c]; y.tail = true; y.code = uchar(b[57 + c] & 63u);
  for (uint i = 0u; i < 3u; i++) { x.inr.flags[i] = (((uint(a[236 + c]) >> i) & 1u) != 0u); y.inr.flags[i] = !x.inr.flags[i]; }
  Outer tmp = x; x = y; y = tmp; Outer z = flipOuter(x);
  o[0] = cntOuter(x) + cntOuter(y) * 2u + cntOuter(z) * 3u; o[1] = cntOuter(z) * 5u + uint(s[2]);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S6 *p = reinterpret_cast<device S6 *>(s);
  for (uint i = 0u; i < 3u; i++) p->pre[i] = a[240 + c + i];
  for (uint i = 0u; i < 4u; i++) p->flags[i] = (((b[60 + c] >> (i + 4u)) & 1u) != 0u);
  for (uint i = 0u; i < 2u; i++) p->post[i] = a[246 + c + i];
  S6 y = *p; inv6(y);
  uint bytes = 0u; for (uint i = 0u; i < 9u; i++) bytes += uint(s[i]) * (i + 3u);
  o[0] = cnt6(y) + bytes; o[1] = bytes * 2u + cnt6(y) * 3u + uint(sizeof(S6)) * 333u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  Mix x; x.a = (c != 0u); x.b = ((a[250 + c] & 16u) != 0u); x.x = a[252 + c]; x.cflag = ((b[60 + c] & 2u) != 0u); x.w = ushort(b[58 + c] & 2047u); x.d = ((a[248 + c] & 1u) != 0u);
  S2 y; y.tag = a[244 + c]; y.tail = uchar(b[55 + c] & 99u);
  for (uint i = 0u; i < 5u; i++) y.flags[i] = (((uint(a[242 + c]) >> i) & 1u) != 0u) != x.a;
  if (x.cflag) invMix(x);
  S2 z = copy2(y); inv2(y);
  o[0] = cntMixVal(x) + cnt2(y) * 2u + cnt2(z) * 3u; o[1] = cntMixVal(x) * 4u + cnt2(z) * 5u + uint(s[3]);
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

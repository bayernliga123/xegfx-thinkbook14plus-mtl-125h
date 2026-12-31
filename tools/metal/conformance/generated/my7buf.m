// my7buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{81283u,123192u},{95199u,146580u},{84771u,116591u},{87543u,125824u}}},
{"q02",{{759213u,1328440u},{724994u,1433631u},{815325u,1699096u},{974900u,1855489u}}},
{"q03",{{1673905u,3976155u},{2035037u,6407670u},{2462729u,8687546u},{3072693u,12609278u}}},
{"q04",{{14668u,47702u},{20262u,77646u},{30808u,158011u},{32770u,154460u}}},
{"q05",{{6760u,40392u},{9226u,72546u},{11690u,104165u},{6793u,40361u}}},
{"q06",{{153382u,1355149u},{170550u,1939477u},{173084u,2023150u},{160578u,1595445u}}},
{"q07",{{7876893u,4871353u},{9163480u,10678119u},{9464979u,11473064u},{10448462u,13991105u}}},
{"q08",{{13939u,30789u},{20105u,43657u},{14408u,20045u},{21242u,37906u}}},
{"q09",{{62933u,111701u},{60091u,136031u},{68153u,108109u},{66338u,119194u}}},
{"q10",{{122201u,250210u},{127749u,240416u},{125694u,255363u},{127581u,302665u}}},
{"q11",{{957305u,2841890u},{973801u,3038427u},{943533u,2764549u},{1139913u,5013839u}}},
{"q12",{{10076u,139095u},{17572u,243477u},{8877u,25361u},{15915u,119078u}}},
{"q13",{{2696118u,21846225u},{2351698u,16821963u},{3283368u,23869464u},{2993014u,20002123u}}},
{"q14",{{109425u,126929u},{112903u,102181u},{95108u,75604u},{92136u,82937u}}},
{"q15",{{240680u,252192u},{261127u,355864u},{281574u,476495u},{292037u,549702u}}},
{"q16",{{181267u,538898u},{252428u,546084u},{337703u,705904u},{400234u,925331u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S01 { uint head; uint v[4]; ushort tail; };
uint h01(thread S01 *p, uint idx) { uint t = p->head * 3u + uint(p->tail); for (uint i = 0; i < 4u; i++) { if (i != idx % 4u) t += uint(p->v[i]) * (6u - i); } return t + idx; }
struct S02 { ushort tail; ushort v[5]; uint tag; uchar code; };
uint h02(thread S02 *p, uint idx) { uint t = p->tag + uint(p->tail) * 5u + uint(p->code) * 2u; uint st = idx % 5u; for (uint j = 0; j < 5u; j++) { uint i = (st + j) % 5u; t += uint(p->v[i]) * (j + 2u); } return t; }
struct S03 { uchar code; uint head; uchar v[6]; };
uint h03(thread S03 *p, uint idx) { uint t = p->head + uint(p->code) * 7u; for (uint i = 6u; i > 0u; i--) t = t * 3u + uint(p->v[i - 1u]) + idx; return t; }
struct S04 { int v[7]; uint tag; };
uint h04(thread S04 *p, uint idx) { uint t = p->tag + idx * 6u; for (uint i = 0; i < 7u; i++) t += uint(p->v[i]) * (i + 1u + idx); return t; }
struct S05 { uint head; ulong v[3]; ushort tail; };
uint h05(thread S05 *p, uint idx) { uint t = p->head * 3u + uint(p->tail); for (uint i = 0; i < 3u; i++) { if (i != idx % 3u) t += uint(p->v[i]) * (5u - i); } return t + idx; }
struct S06 { ushort tail; uint v[4]; uint tag; uchar code; };
uint h06(thread S06 *p, uint idx) { uint t = p->tag + uint(p->tail) * 5u + uint(p->code) * 2u; uint st = idx % 4u; for (uint j = 0; j < 4u; j++) { uint i = (st + j) % 4u; t += uint(p->v[i]) * (j + 2u); } return t; }
struct S07 { uchar code; uint head; ushort v[5]; };
uint h07(thread S07 *p, uint idx) { uint t = p->head + uint(p->code) * 7u; for (uint i = 5u; i > 0u; i--) t = t * 3u + uint(p->v[i - 1u]) + idx; return t; }
struct S08 { int v[6]; uint tag; };
uint h08(thread S08 *p, uint idx) { uint t = p->tag + idx * 10u; for (uint i = 0; i < 6u; i++) t += uint(p->v[i]) * (i + 1u + idx); return t; }
struct S09 { uint head; uchar v[7]; ushort tail; };
uint h09(thread S09 *p, uint idx) { uint t = p->head * 3u + uint(p->tail); for (uint i = 0; i < 7u; i++) { if (i != idx % 7u) t += uint(p->v[i]) * (9u - i); } return t + idx; }
struct S10 { ushort tail; ulong v[3]; uint tag; uchar code; };
uint h10(thread S10 *p, uint idx) { uint t = p->tag + uint(p->tail) * 5u + uint(p->code) * 2u; uint st = idx % 3u; for (uint j = 0; j < 3u; j++) { uint i = (st + j) % 3u; t += uint(p->v[i]) * (j + 2u); } return t; }
struct S11 { uchar code; uint head; uint v[4]; };
uint h11(thread S11 *p, uint idx) { uint t = p->head + uint(p->code) * 7u; for (uint i = 4u; i > 0u; i--) t = t * 3u + uint(p->v[i - 1u]) + idx; return t; }
struct S12 { int v[5]; uint tag; };
uint h12(thread S12 *p, uint idx) { uint t = p->tag + idx * 14u; for (uint i = 0; i < 5u; i++) t += uint(p->v[i]) * (i + 1u + idx); return t; }
struct S13 { uint head; ushort v[6]; ushort tail; };
uint h13(thread S13 *p, uint idx) { uint t = p->head * 3u + uint(p->tail); for (uint i = 0; i < 6u; i++) { if (i != idx % 6u) t += uint(p->v[i]) * (8u - i); } return t + idx; }
struct S14 { ushort tail; uchar v[7]; uint tag; uchar code; };
uint h14(thread S14 *p, uint idx) { uint t = p->tag + uint(p->tail) * 5u + uint(p->code) * 2u; uint st = idx % 7u; for (uint j = 0; j < 7u; j++) { uint i = (st + j) % 7u; t += uint(p->v[i]) * (j + 2u); } return t; }
struct S15 { uchar code; uint head; ulong v[3]; };
uint h15(thread S15 *p, uint idx) { uint t = p->head + uint(p->code) * 7u; for (uint i = 3u; i > 0u; i--) t = t * 3u + uint(p->v[i - 1u]) + idx; return t; }
struct S16 { uint v[4]; uint tag; };
uint h16(thread S16 *p, uint idx) { uint t = p->tag + idx * 18u; for (uint i = 0; i < 4u; i++) t += uint(p->v[i]) * (i + 1u + idx); return t; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S01 l[6];
  for (uint j = 0; j < 6u; j++) { for (uint i = 0; i < 4u; i++) l[j].v[i] = (b[(j * 9u + i * 3u + 1u) & 63u] % 1009u) + uint(a[(j * 13u + i + 1u) & 255u]); l[j].head = uint(j * 11 + 1); l[j].tail = ushort(j * 7 + 2); }
  uint k = (c * 2u + uint(a[7]) + 1u) % 6u;
  uint r1 = h01(&l[2], c);
  l[2].v[1] += 7u; l[k].v[2] += 12u;
  uint r2 = h01(l + k, k + c);
  thread S01 *p2 = &l[k]; p2->v[2] += 18u; l[(k + 1u) % 6u].v[1] += 9u;
  uint r3 = h01(&l[k], c + 3u);
  uint r4 = h01(&l[2], k);
  o[0] = r1 * 3u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 2)) + r3 * 6u + r4;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S02 l[7];
  for (uint j = 0; j < 7u; j++) { for (uint i = 0; i < 5u; i++) l[j].v[i] = ushort(uint(a[(j * 23u + i * 11u + 2u) & 255u]) * 37u + (b[(j * 5u + i) & 63u] % 251u)); l[j].tail = ushort(j * 13 + 2); l[j].tag = uint(j * 17 + 6); l[j].code = uchar(j * 5 + 2); }
  uint k = (c * 2u + uint(a[14]) + 2u) % 7u;
  uint r1 = h02(&l[2], c);
  s[0] = uchar(k + 2u); l[k].v[2] = ushort(uint(l[k].v[2]) + 5u); l[2].v[4] = ushort(uint(l[2].v[4]) + 16u);
  uint r2 = h02(l + k, k + c);
  l[k].v[4] = ushort(uint(l[k].v[4]) + 22u); l[2].v[2] = ushort(uint(l[2].v[2]) + 5u);
  uint r3 = h02(&l[k], c + 3u);
  uint r4 = h02(&l[2], k);
  o[0] = r1 * 4u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 3)) + r3 * 7u + r4 + uint(s[0]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S03 l[8];
  for (uint j = 0; j < 8u; j++) { for (uint i = 0; i < 6u; i++) l[j].v[i] = uchar(a[(j * 29u + i * 13u + 9u) & 255u] + uint(j + i)); l[j].code = uchar(j * 9 + 6); l[j].head = uint(j * 19 + 3); }
  uint k = (c * 2u + uint(a[21]) + 3u) % 8u;
  uint r1 = h03(&l[2], c);
  thread S03 *p = l + k; p->v[3] = uchar(uint(p->v[3]) + 7u); l[2].v[4] = uchar(uint(l[2].v[4]) + 12u);
  uint r2 = h03(l + k, k + c);
  thread S03 *p2 = &l[k]; p2->v[4] = uchar(uint(p2->v[4]) + 20u); l[(k + 1u) % 8u].v[3] = uchar(uint(l[(k + 1u) % 8u].v[3]) + 11u);
  uint r3 = h03(&l[k], c + 3u);
  uint r4 = h03(&l[2], k);
  o[0] = r1 * 5u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 4)) + r3 * 8u + r4;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S04 l[5];
  for (uint j = 0; j < 5u; j++) { for (uint i = 0; i < 7u; i++) l[j].v[i] = int(a[(j * 19u + i * 7u + 20u) & 255u]) - 100 + int(j * 3u + i); l[j].tag = uint(j * 7 + 4); }
  uint k = (c * 2u + uint(a[28]) + 4u) % 5u;
  uint r1 = h04(&l[2], c);
  l[2].v[4] += 10; l[k].v[5] += 15;
  uint r2 = h04(l + k, k + c);
  l[k].v[6] += 24; l[2].v[4] += 5;
  uint r3 = h04(&l[k], c + 3u);
  uint r4 = h04(&l[2], k);
  o[0] = r1 * 6u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 5)) + r3 * 9u + r4;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S05 l[6];
  for (uint j = 0; j < 6u; j++) { for (uint i = 0; i < 3u; i++) l[j].v[i] = (ulong(a[(j * 31u + i * 17u + 5u) & 255u]) << 32) + ulong(b[(j * 7u + i + 5u) & 63u] % 997u); l[j].head = uint(j * 11 + 5); l[j].tail = ushort(j * 7 + 10); }
  uint k = (c * 2u + uint(a[35]) + 5u) % 6u;
  uint r1 = h05(&l[2], c);
  s[0] = uchar(k + 5u); l[k].v[2] += ulong(8); l[2].v[1] += ulong(19);
  uint r2 = h05(l + k, k + c);
  thread S05 *p2 = &l[k]; p2->v[0] += ulong(22); l[(k + 1u) % 6u].v[2] += ulong(13);
  uint r3 = h05(&l[k], c + 3u);
  uint r4 = h05(&l[2], k);
  o[0] = r1 * 7u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 6)) + r3 * 10u + r4 + uint(s[0]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S06 l[7];
  for (uint j = 0; j < 7u; j++) { for (uint i = 0; i < 4u; i++) l[j].v[i] = (b[(j * 9u + i * 3u + 6u) & 63u] % 1009u) + uint(a[(j * 13u + i + 6u) & 255u]); l[j].tail = ushort(j * 13 + 6); l[j].tag = uint(j * 17 + 18); l[j].code = uchar(j * 5 + 6); }
  uint k = (c * 2u + uint(a[42]) + 6u) % 7u;
  uint r1 = h06(&l[2], c);
  thread S06 *p = l + k; p->v[2] += 10u; l[2].v[3] += 15u;
  uint r2 = h06(l + k, k + c);
  l[k].v[0] += 26u; l[2].v[2] += 5u;
  uint r3 = h06(&l[k], c + 3u);
  uint r4 = h06(&l[2], k);
  o[0] = r1 * 8u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 7)) + r3 * 11u + r4;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S07 l[8];
  for (uint j = 0; j < 8u; j++) { for (uint i = 0; i < 5u; i++) l[j].v[i] = ushort(uint(a[(j * 23u + i * 11u + 7u) & 255u]) * 37u + (b[(j * 5u + i) & 63u] % 251u)); l[j].code = uchar(j * 9 + 14); l[j].head = uint(j * 19 + 7); }
  uint k = (c * 2u + uint(a[49]) + 7u) % 8u;
  uint r1 = h07(&l[2], c);
  l[2].v[2] = ushort(uint(l[2].v[2]) + 13u); l[k].v[3] = ushort(uint(l[k].v[3]) + 18u);
  uint r2 = h07(l + k, k + c);
  thread S07 *p2 = &l[k]; p2->v[3] = ushort(uint(p2->v[3]) + 24u); l[(k + 1u) % 8u].v[2] = ushort(uint(l[(k + 1u) % 8u].v[2]) + 15u);
  uint r3 = h07(&l[k], c + 3u);
  uint r4 = h07(&l[2], k);
  o[0] = r1 * 9u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 1)) + r3 * 12u + r4;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S08 l[5];
  for (uint j = 0; j < 5u; j++) { for (uint i = 0; i < 6u; i++) l[j].v[i] = int(a[(j * 19u + i * 7u + 40u) & 255u]) - 100 + int(j * 3u + i); l[j].tag = uint(j * 11 + 8); }
  uint k = (c * 2u + uint(a[56]) + 8u) % 5u;
  uint r1 = h08(&l[2], c);
  s[0] = uchar(k + 8u); l[k].v[2] += 11; l[2].v[4] += 22;
  uint r2 = h08(l + k, k + c);
  l[k].v[4] += 28; l[2].v[2] += 5;
  uint r3 = h08(&l[k], c + 3u);
  uint r4 = h08(&l[2], k);
  o[0] = r1 * 10u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 2)) + r3 * 13u + r4 + uint(s[0]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S09 l[6];
  for (uint j = 0; j < 6u; j++) { for (uint i = 0; i < 7u; i++) l[j].v[i] = uchar(a[(j * 29u + i * 13u + 27u) & 255u] + uint(j + i)); l[j].head = uint(j * 11 + 9); l[j].tail = ushort(j * 7 + 18); }
  uint k = (c * 2u + uint(a[63]) + 9u) % 6u;
  uint r1 = h09(&l[2], c);
  thread S09 *p = l + k; p->v[2] = uchar(uint(p->v[2]) + 13u); l[2].v[3] = uchar(uint(l[2].v[3]) + 18u);
  uint r2 = h09(l + k, k + c);
  thread S09 *p2 = &l[k]; p2->v[3] = uchar(uint(p2->v[3]) + 26u); l[(k + 1u) % 6u].v[2] = uchar(uint(l[(k + 1u) % 6u].v[2]) + 17u);
  uint r3 = h09(&l[k], c + 3u);
  uint r4 = h09(&l[2], k);
  o[0] = r1 * 11u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 3)) + r3 * 14u + r4;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S10 l[7];
  for (uint j = 0; j < 7u; j++) { for (uint i = 0; i < 3u; i++) l[j].v[i] = (b[(j * 9u + i * 3u + 10u) & 63u] % 1009u) + uint(a[(j * 13u + i + 10u) & 255u]); l[j].tail = ushort(j * 13 + 10); l[j].tag = uint(j * 17 + 30); l[j].code = uchar(j * 5 + 10); }
  uint k = (c * 2u + uint(a[70]) + 10u) % 7u;
  uint r1 = h10(&l[2], c);
  l[2].v[1] += ulong(16); l[k].v[2] += ulong(21);
  uint r2 = h10(l + k, k + c);
  l[k].v[0] += ulong(30); l[2].v[1] += ulong(5);
  uint r3 = h10(&l[k], c + 3u);
  uint r4 = h10(&l[2], k);
  o[0] = r1 * 12u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 4)) + r3 * 15u + r4;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S11 l[8];
  for (uint j = 0; j < 8u; j++) { for (uint i = 0; i < 4u; i++) l[j].v[i] = (b[(j * 9u + i * 3u + 11u) & 63u] % 1009u) + uint(a[(j * 13u + i + 11u) & 255u]); l[j].code = uchar(j * 9 + 22); l[j].head = uint(j * 19 + 11); }
  uint k = (c * 2u + uint(a[77]) + 11u) % 8u;
  uint r1 = h11(&l[2], c);
  s[0] = uchar(k + 11u); l[k].v[3] += 14u; l[2].v[1] += 25u;
  uint r2 = h11(l + k, k + c);
  thread S11 *p2 = &l[k]; p2->v[0] += 28u; l[(k + 1u) % 8u].v[3] += 19u;
  uint r3 = h11(&l[k], c + 3u);
  uint r4 = h11(&l[2], k);
  o[0] = r1 * 13u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 5)) + r3 * 16u + r4 + uint(s[0]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S12 l[5];
  for (uint j = 0; j < 5u; j++) { for (uint i = 0; i < 5u; i++) l[j].v[i] = int(a[(j * 19u + i * 7u + 60u) & 255u]) - 100 + int(j * 3u + i); l[j].tag = uint(j * 15 + 12); }
  uint k = (c * 2u + uint(a[84]) + 12u) % 5u;
  uint r1 = h12(&l[2], c);
  thread S12 *p = l + k; p->v[2] += 16; l[2].v[3] += 21;
  uint r2 = h12(l + k, k + c);
  l[k].v[4] += 32; l[2].v[2] += 5;
  uint r3 = h12(&l[k], c + 3u);
  uint r4 = h12(&l[2], k);
  o[0] = r1 * 14u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 6)) + r3 * 17u + r4;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S13 l[6];
  for (uint j = 0; j < 6u; j++) { for (uint i = 0; i < 6u; i++) l[j].v[i] = ushort(uint(a[(j * 23u + i * 11u + 13u) & 255u]) * 37u + (b[(j * 5u + i) & 63u] % 251u)); l[j].head = uint(j * 11 + 13); l[j].tail = ushort(j * 7 + 26); }
  uint k = (c * 2u + uint(a[91]) + 13u) % 6u;
  uint r1 = h13(&l[2], c);
  l[2].v[1] = ushort(uint(l[2].v[1]) + 19u); l[k].v[2] = ushort(uint(l[k].v[2]) + 24u);
  uint r2 = h13(l + k, k + c);
  thread S13 *p2 = &l[k]; p2->v[2] = ushort(uint(p2->v[2]) + 30u); l[(k + 1u) % 6u].v[1] = ushort(uint(l[(k + 1u) % 6u].v[1]) + 21u);
  uint r3 = h13(&l[k], c + 3u);
  uint r4 = h13(&l[2], k);
  o[0] = r1 * 15u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 7)) + r3 * 18u + r4;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S14 l[7];
  for (uint j = 0; j < 7u; j++) { for (uint i = 0; i < 7u; i++) l[j].v[i] = uchar(a[(j * 29u + i * 13u + 42u) & 255u] + uint(j + i)); l[j].tail = ushort(j * 13 + 14); l[j].tag = uint(j * 17 + 42); l[j].code = uchar(j * 5 + 14); }
  uint k = (c * 2u + uint(a[98]) + 14u) % 7u;
  uint r1 = h14(&l[2], c);
  s[0] = uchar(k + 14u); l[k].v[0] = uchar(uint(l[k].v[0]) + 17u); l[2].v[2] = uchar(uint(l[2].v[2]) + 28u);
  uint r2 = h14(l + k, k + c);
  l[k].v[2] = uchar(uint(l[k].v[2]) + 34u); l[2].v[0] = uchar(uint(l[2].v[0]) + 5u);
  uint r3 = h14(&l[k], c + 3u);
  uint r4 = h14(&l[2], k);
  o[0] = r1 * 16u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 1)) + r3 * 19u + r4 + uint(s[0]);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S15 l[8];
  for (uint j = 0; j < 8u; j++) { for (uint i = 0; i < 3u; i++) l[j].v[i] = (ulong(a[(j * 31u + i * 17u + 15u) & 255u]) << 32) + ulong(b[(j * 7u + i + 15u) & 63u] % 997u); l[j].code = uchar(j * 9 + 30); l[j].head = uint(j * 19 + 15); }
  uint k = (c * 2u + uint(a[105]) + 15u) % 8u;
  uint r1 = h15(&l[2], c);
  thread S15 *p = l + k; p->v[0] += ulong(19); l[2].v[1] += ulong(24);
  uint r2 = h15(l + k, k + c);
  thread S15 *p2 = &l[k]; p2->v[1] += ulong(32); l[(k + 1u) % 8u].v[0] += ulong(23);
  uint r3 = h15(&l[k], c + 3u);
  uint r4 = h15(&l[2], k);
  o[0] = r1 * 17u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 2)) + r3 * 20u + r4;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  S16 l[5];
  for (uint j = 0; j < 5u; j++) { for (uint i = 0; i < 4u; i++) l[j].v[i] = (b[(j * 9u + i * 3u + 16u) & 63u] % 1009u) + uint(a[(j * 13u + i + 16u) & 255u]); l[j].tag = uint(j * 19 + 16); }
  uint k = (c * 2u + uint(a[112]) + 16u) % 5u;
  uint r1 = h16(&l[2], c);
  l[2].v[0] += 22u; l[k].v[1] += 27u;
  uint r2 = h16(l + k, k + c);
  l[k].v[2] += 36u; l[2].v[0] += 5u;
  uint r3 = h16(&l[k], c + 3u);
  uint r4 = h16(&l[2], k);
  o[0] = r1 * 18u + r2 * 3u + r3 + k * 100u;
  o[1] = (r1 ^ (r2 << 3)) + r3 * 21u + r4;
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

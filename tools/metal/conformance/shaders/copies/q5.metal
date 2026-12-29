#include <metal_stdlib>
using namespace metal;
#define NI __attribute__((noinline)) static
struct V7 { ushort v[7]; }; struct V5 { ushort v[5]; }; struct S4 { V5 m0; ushort m1; ushort3 m2; V7 m3; ushort m4; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  device S4 *a = (device S4 *)b; S4 l[5];
  for (uint q = 0; q < 5; q++) { for (uint j = 0; j < 5; j++) l[q].m0.v[j] = ushort(q * 100 + j + i); l[q].m1 = ushort(q * 7 + 1); l[q].m2 = ushort3(q, q + 1, q + 2); for (uint j = 0; j < 7; j++) l[q].m3.v[j] = ushort(q * 200 + j * 3 + i); l[q].m4 = ushort(q * 9 + 5); }
  S4 t = l[(c + 1) % 5]; t.m3.v[c + 1] = 77; l[(c + 3) % 5] = t; l[0].m3 = l[(c + 3) % 5].m3;
  uint z = c; for (uint q = 0; q < 5; q++) { for (uint j = 0; j < 5; j++) z = (z ^ l[q].m0.v[j]) * 16777619u; z = (z ^ l[q].m1) * 16777619u; z = (z ^ l[q].m2.x) * 16777619u; z = (z ^ l[q].m2.z) * 16777619u; for (uint j = 0; j < 7; j++) z = (z ^ l[q].m3.v[j]) * 16777619u; z = (z ^ l[q].m4) * 16777619u; }
  o[i] = z; }

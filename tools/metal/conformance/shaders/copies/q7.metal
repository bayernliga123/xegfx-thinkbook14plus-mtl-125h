#include <metal_stdlib>
using namespace metal;
#define NI __attribute__((noinline)) static
struct I2 { int v[2]; }; struct S1 { I2 m0; int m1; }; struct S3 { S1 m0; S1 m1[2]; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  device S3 *a = (device S3 *)b; S3 l[5];
  for (int q = 0; q < 5; q++) { for (int j = 0; j < 2; j++) { l[q].m0.m0.v[j] = q * 100 + j + int(i); l[q].m1[j].m1 = q * 50 + j; for (int e = 0; e < 2; e++) l[q].m1[j].m0.v[e] = q * 1000 + j * 10 + e; } l[q].m0.m1 = q * 7 + 1; }
  l[3 + ((c * 5 + 3) & 1)] = l[(c + 8) % 5]; l[(c * 3) & 1].m1[1].m0 = a[5].m0.m0; l[3 + (c & 1)] = l[c % 5]; l[c % 5].m0.m0.v[c & 1] = int(c * 1000003u + 1425483547u);
  uint z = c; for (int q = 0; q < 5; q++) { for (int j = 0; j < 2; j++) z = (z ^ uint(l[q].m0.m0.v[j])) * 16777619u; z = (z ^ uint(l[q].m0.m1)) * 16777619u; for (int j = 0; j < 2; j++) { for (int e = 0; e < 2; e++) z = (z ^ uint(l[q].m1[j].m0.v[e])) * 16777619u; z = (z ^ uint(l[q].m1[j].m1)) * 16777619u; } }
  o[i] = z; }

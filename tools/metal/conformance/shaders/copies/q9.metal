#include <metal_stdlib>
using namespace metal;
#define NI __attribute__((noinline)) static
struct S5 { uchar m0[5]; uchar m1; }; struct __attribute__((packed)) P4 { S5 m0; packed_uchar4 m1; uchar m2; uchar m3; };
static_assert(sizeof(P4) == 12, "");
NI uint f(thread P4 *p, uint i, uint c) { uint w0 = i, w1 = c; w1 = (w1 ^ p[0].m3) * 16777619u; w1 = (w1 ^ p[0].m0.m1) * 16777619u; (*p).m3 = 0; return w0 * 31 + w1; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  P4 l[5]; for (uint q = 0; q < 5; q++) { for (uint j = 0; j < 5; j++) l[q].m0.m0[j] = uchar(q * 10 + j + i); l[q].m0.m1 = uchar(q + 50); for (uint j = 0; j < 4; j++) l[q].m1[j] = uchar(q * 20 + j); l[q].m2 = uchar(q + 90); l[q].m3 = uchar(q + 120); }
  uint z = c; thread P4 *p = l + 2; z = (z ^ f(p + (-2), c & 1, c)) * 16777619u; z = (z ^ f(p + (-1 + int(c & 1)), (c + 9) & 1, c)) * 16777619u; z = (z ^ f(p + 2, c & 1, c)) * 16777619u; p[int(z % 5u) - 2].m1[0] = uchar(z + 434u);
  for (uint q = 0; q < 5; q++) { for (uint j = 0; j < 5; j++) z = (z ^ l[q].m0.m0[j]) * 16777619u; z = (z ^ l[q].m0.m1) * 16777619u; for (uint j = 0; j < 4; j++) z = (z ^ l[q].m1[j]) * 16777619u; z = (z ^ l[q].m2) * 16777619u; z = (z ^ l[q].m3) * 16777619u; }
  o[i] = z; }

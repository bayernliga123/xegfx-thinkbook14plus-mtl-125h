#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct S3 { ushort a; half h[3]; ushort u[3]; };
#define NI __attribute__((noinline)) static
NI uint f(thread S3 *p, uint c) { p[0].u[1] = ushort(c + 5); return p[0].a + uint(p[0].h[2]); }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { S3 l[2]; for (int q = 0; q < 2; q++) { l[q].a = q * 100 + i; for (int j = 0; j < 3; j++) { l[q].h[j] = half(q * 10 + j); l[q].u[j] = q * 40 + j; } } uint r = f(l, c); o[i] = r + 3 * l[0].u[1] + 5 * l[1].u[1] + 7 * l[1].a; }

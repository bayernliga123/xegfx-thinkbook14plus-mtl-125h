#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct S3 { ushort a; half h[3]; ushort u[3]; };
#define NI __attribute__((noinline)) static
NI uint f(thread S2 *p, uint c) { p[0].b += c; p[0].a ^= 3; return p[0].b; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { S2 l[2][2]; for (int q = 0; q < 4; q++) { l[q >> 1][q & 1].a = q * 100 + i; l[q >> 1][q & 1].b = q * 1000 + i; } uint r = f(l[0], c) + f(l[1], c) * 2 + f(&l[1][1], c) * 4; o[i] = r + l[0][0].a + 3 * l[1][0].a + 5 * l[1][1].b + 7 * l[0][1].a; }

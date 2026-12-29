#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct S3 { ushort a; half h[3]; ushort u[3]; };
#define NI __attribute__((noinline)) static
NI uint f(thread S2 *p, uint c) { return p[0].b * 3 + p[0].a + c; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { S2 l[4]; for (int q = 0; q < 4; q++) { l[q].a = q * 100 + i; l[q].b = q * 1000 + i; } o[i] = f(l, c) + 2 * f(l + 1, c) + 4 * f(l + (c & 3), c); }

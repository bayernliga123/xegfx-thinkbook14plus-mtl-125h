#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct S3 { ushort a; half h[3]; ushort u[3]; };
#define NI __attribute__((noinline)) static
struct W { uint2 v; uint t; }; NI uint f(thread W *p, uint c) { p[0].t = c + 9; p[0].v.y = c; return p[0].v.x; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { W l[2]; for (int q = 0; q < 2; q++) { l[q].v = uint2(q * 10 + i, q * 20 + i); l[q].t = q * 30 + i; } uint r = f(l, c); o[i] = r + 3 * l[0].t + 5 * l[0].v.y + 7 * l[1].t + 11 * l[1].v.y; }

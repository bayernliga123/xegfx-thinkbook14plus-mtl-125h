#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct B1 { S1 q[2]; };
struct B2 { S2 q[3]; uint z; };
struct B3 { S2 q; uint z[2]; };
#define NI __attribute__((noinline)) static
NI ulong f(thread S1 *p, uint i, uint c) { ulong w0 = i, w1 = c; p[0].m3 = int(c * 257u + 688104577u); w0 = (w0 ^ ulong(p[0].m2)) * 31; w1 = (w1 ^ ulong(p[0].m0)) * 1099511628211ul; return w0 * 31ul + w1; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { B1 l; for (int q = 0; q < 2; q++) { l.q[q].m0 = q * 7 + c; l.q[q].m1 = int2(q, i); l.q[q].m2 = q * 11 + i; l.q[q].m3 = -1; } ulong r = f((thread S1 *)&l, (c & 1) ^ 1, c); o[i] = uint(r) + uint(l.q[0].m3) * 3 + uint(l.q[1].m3); }

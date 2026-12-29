#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct B1 { S1 q[2]; };
struct B2 { S2 q[3]; uint z; };
struct B3 { S2 q; uint z[2]; };
#define NI __attribute__((noinline)) static
NI uint f(threadgroup S2 *p, uint c, uint i) { if (i == 0) p[0].b = c + 5; threadgroup_barrier(mem_flags::mem_threadgroup); return p[0].a + 3 * p[0].b + 5 * p[1].b; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { threadgroup B2 l; if (i == 1) { l.z = 77; for (int q = 0; q < 3; q++) { l.q[q].a = q * 100 + 9; l.q[q].b = q * 1000 + 9; } } threadgroup_barrier(mem_flags::mem_threadgroup); uint r = f((threadgroup S2 *)&l, c, i); o[i] = r + l.z + i; }

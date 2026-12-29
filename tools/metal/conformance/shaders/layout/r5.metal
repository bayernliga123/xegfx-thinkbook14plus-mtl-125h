#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct B1 { S1 q[2]; };
struct B2 { S2 q[3]; uint z; };
struct B3 { S2 q; uint z[2]; };
#define NI __attribute__((noinline)) static
NI uint f(thread S2 *p, uint c) { p[0].b = c + 5; return p[0].a; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { B3 l; l.z[0] = 77; l.z[1] = 99; l.q.a = i; l.q.b = 1000 + i; uint r = f((thread S2 *)&l, c); o[i] = r + 3 * l.q.b + 5 * l.z[0] + 7 * l.z[1]; }

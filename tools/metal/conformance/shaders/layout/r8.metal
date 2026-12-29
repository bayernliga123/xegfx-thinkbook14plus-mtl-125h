#include <metal_stdlib>
using namespace metal;
struct S1 { int m0; int2 m1; int m2; int m3; };
struct S2 { uint a; uint b; };
struct B1 { S1 q[2]; };
struct B2 { S2 q[3]; uint z; };
struct B3 { S2 q; uint z[2]; };
#define NI __attribute__((noinline)) static
NI uint f(device S2 *p, uint c, uint i) { p[i].b = c + 5; return p[i].a; }
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device B1 *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { uint r = f((device S2 *)b, c, i); o[i] = r + ((device uint *)b)[2 * i + 1] * 3; }

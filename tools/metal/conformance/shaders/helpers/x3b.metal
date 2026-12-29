#include <metal_stdlib>
using namespace metal;
struct S { uint a; ulong b; uint c; float d; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device S *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { device uint *p = (device uint *)&b[i].a; p += 2; o[i] = p[1] * 3 + p[0] + b[i].c; }

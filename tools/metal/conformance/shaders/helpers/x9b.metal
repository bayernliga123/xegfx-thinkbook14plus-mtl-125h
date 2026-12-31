#include <metal_stdlib>
using namespace metal;
struct G { array<texture2d<uint>, 3> rd; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device G *g [[buffer(3)]], uint i [[thread_position_in_grid]]) { uint n = (c + i) % 3; o[i] = g[1].rd[n].read(uint2(i & 7, i >> 3)).x; }

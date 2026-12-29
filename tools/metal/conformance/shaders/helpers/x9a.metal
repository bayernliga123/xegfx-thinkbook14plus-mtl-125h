#include <metal_stdlib>
using namespace metal;
struct G { array<texture2d<uint, access::read_write>, 3> rw; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device G *g [[buffer(3)]], uint i [[thread_position_in_grid]]) { uint n = (c + i) % 3; g[1].rw[n].write(uint4(i + 100 * c), uint2(i & 7, i >> 3)); g[1].rw[n].fence(); o[i] = g[1].rw[n].read(uint2(i & 7, i >> 3)).x; }

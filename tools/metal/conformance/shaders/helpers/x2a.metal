#include <metal_stdlib>
using namespace metal;
struct G { texture2d<uint> a; texture2d<uint> b; texture2d<uint> d; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], constant G &g [[buffer(3)]], texture2d<uint> t0 [[texture(0)]], uint i [[thread_position_in_grid]]) { texture2d<uint> t = ((c + i) & 1) ? t0 : g.b; o[i] = t.read(uint2(i & 7, i >> 3)).x; }

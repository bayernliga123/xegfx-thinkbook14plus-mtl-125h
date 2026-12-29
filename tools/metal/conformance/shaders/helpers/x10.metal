#include <metal_stdlib>
using namespace metal;
struct G { texture2d<uint, access::read_write> a; texture2d<uint, access::read_write> b; texture2d<uint, access::read_write> d; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device G *g [[buffer(3)]], texture2d<uint, access::read_write> w [[texture(2)]], uint i [[thread_position_in_grid]]) { texture2d<uint, access::read_write> t = (c == 0) ? w : g->a; t.write(uint4(i + 50 * c), uint2(i & 7, i >> 3)); t.fence(); o[i] = t.read(uint2(i & 7, i >> 3)).x; }

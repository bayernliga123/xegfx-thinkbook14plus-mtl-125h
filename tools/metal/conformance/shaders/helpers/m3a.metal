#include <metal_stdlib>
using namespace metal;
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint4 *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { if (i == 0) b[0].x = 42u + c; o[i] = b[i].y + (i ? b[i].x : 0); }

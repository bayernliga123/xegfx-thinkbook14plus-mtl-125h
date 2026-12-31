#include <metal_stdlib>
using namespace metal;
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint4 *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { if (i == 0) { b[0].x = 42u + c; o[0] = b[0].x; o[1] = b[0].y; } else if (i > 1) o[i] = b[i].x; }

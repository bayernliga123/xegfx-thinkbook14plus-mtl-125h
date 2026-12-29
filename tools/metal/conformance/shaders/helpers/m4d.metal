#include <metal_stdlib>
using namespace metal;
struct S { uint a[2]; uint b; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device S *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { ((device uint *)b)[i + c] = i; o[i] = ((device uint *)b)[i + c]; }

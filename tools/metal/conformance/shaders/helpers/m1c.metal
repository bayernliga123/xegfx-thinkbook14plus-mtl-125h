#include <metal_stdlib>
using namespace metal;
struct __attribute__((packed)) P5 { uint x; uchar y; }; struct A { P5 q[2]; ushort z; };
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device A *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { o[i] = b[i].q[(i + c) & 1].x * 5 + b[i].q[1].y + b[c].z; }

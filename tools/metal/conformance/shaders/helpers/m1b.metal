#include <metal_stdlib>
using namespace metal;
#pragma pack(push, 4)
struct S { uchar a; uint b; uint c; uint p; uint2 d; uint e; };
#pragma pack(pop)
static_assert(sizeof(S) == 28, "");
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device S *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { o[i] = b[i + c].c * 3 + b[i].d.y + b[c].e; }

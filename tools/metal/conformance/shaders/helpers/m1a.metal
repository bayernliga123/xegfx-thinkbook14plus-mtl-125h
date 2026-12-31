#include <metal_stdlib>
using namespace metal;
#pragma pack(push, 2)
struct P14 { uchar a; ushort b; uint c; uint d; ushort e; };
#pragma pack(pop)
kernel void k(device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]], device P14 *b [[buffer(2)]], uint i [[thread_position_in_grid]]) { o[i] = b[i + c].c; }

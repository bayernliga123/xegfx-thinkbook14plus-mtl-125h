#include <metal_stdlib>
using namespace metal;

__attribute__((noinline))
static texture2d<uint> pick_tex(texture2d<uint> a, texture2d<uint> b, uint sel) {
    return ((sel & 1u) != 0u) ? b : a;
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    texture2d<uint> first = pick_tex(t0, t1, c + i);
    texture2d<uint> second = pick_tex(t1, t0, c);
    uint2 coord = uint2(i & 7u, i >> 3u);
    o[i] = first.read(coord).x + second.read(coord).x * 10u;
}

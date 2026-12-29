#include <metal_stdlib>
using namespace metal;

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    texture2d<uint> a = t0;
    texture2d<uint> other = t1;
    uint acc = 0u;
    for (uint step = 0u; step <= c; ++step) {
        uint2 p = uint2((i + step) & 7u, i >> 3u);
        acc += a.read(p).x * (step + 1u);
        if (((i + step) & 1u) != 0u) {
            texture2d<uint> tmp = a;
            a = other;
            other = tmp;
        }
    }
    uint2 coord = uint2(i & 7u, i >> 3u);
    acc += a.get_width() + a.read(coord).x * 100u + other.read(coord).x;
    o[i] = acc;
}

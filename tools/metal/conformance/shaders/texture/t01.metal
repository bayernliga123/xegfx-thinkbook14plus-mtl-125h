#include <metal_stdlib>
using namespace metal;

struct Pair {
    texture2d<uint> a;
    texture2d<uint> b;
    uint sel;
};

__attribute__((noinline))
static uint query_and_read(const thread Pair &p, uint2 coord) {
    if (p.sel == 0u) {
        return p.a.get_width() + p.a.read(coord).x;
    }
    return p.a.get_height() * 2u + p.a.read(coord).x + p.b.read(coord).x;
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    Pair arr[2] = {
        { t0, t1, 0u },
        { t1, t0, 1u }
    };
    uint idx = (c + i) & 1u;
    uint2 coord = uint2(i & 7u, i >> 3u);
    uint q = query_and_read(arr[idx], coord);
    uint other = arr[idx ^ 1u].a.read(coord).x;
    o[i] = q + other;
}

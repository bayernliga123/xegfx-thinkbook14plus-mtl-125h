#include <metal_stdlib>
using namespace metal;

struct Triple {
    texture2d<uint> a;
    texture2d<uint> b;
    texture2d<uint> d;
};

__attribute__((noinline))
static uint read_triple(const thread Triple &tr, uint which, uint2 coord) {
    if (which == 0u) {
        return tr.a.read(coord).x;
    }
    if (which == 1u) {
        return tr.b.read(coord).x;
    }
    return tr.d.read(coord).x;
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    texture2d<uint> chosen = (((c ^ i) & 1u) != 0u) ? t1 : t0;
    Triple tr = { chosen, chosen, t0 };
    uint2 coord = uint2(i & 7u, i >> 3u);
    uint v0 = read_triple(tr, c % 3u, coord);
    uint v1 = read_triple(tr, (c + 1u) % 3u, coord);
    o[i] = v0 + v1 * 10u;
}

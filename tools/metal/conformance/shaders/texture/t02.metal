#include <metal_stdlib>
using namespace metal;

struct RWBox {
    texture2d<uint, access::read_write> tex;
    uint tag;
};

__attribute__((noinline))
static void maybe_write(const thread RWBox &box, uint2 dst, uint val) {
    box.tex.write(uint4(val, 0u, 0u, 0u), dst);
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    texture2d<uint, access::read_write> empty;
    RWBox arr[2] = {
        { w, 0u },
        { empty, 1u }
    };
    uint idx = (c + i) & 1u;
    RWBox copy = arr[idx];
    uint2 dst = uint2(i & 7u, (i >> 3u) + 4u);
    w.write(uint4(7000u + i, 0u, 0u, 0u), dst);
    w.fence();
    maybe_write(copy, dst, 9000u + c * 100u + i);
    w.fence();
    o[i] = w.read(dst).x;
}

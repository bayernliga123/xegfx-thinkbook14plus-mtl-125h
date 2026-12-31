#include <metal_stdlib>
using namespace metal;

__attribute__((noinline))
static uint loop_write_read(texture2d<uint, access::read_write> a,
                            texture2d<uint, access::read_write> b_tex,
                            uint n,
                            uint2 dst,
                            uint base) {
    texture2d<uint, access::read_write> cur = a;
    uint acc = 0u;
    for (uint step = 0u; step <= n; ++step) {
        uint val = base + step * 10u;
        cur.write(uint4(val, 0u, 0u, 0u), dst);
        cur.fence();
        acc += cur.read(dst).x;
        cur = ((step & 1u) == 0u) ? b_tex : a;
    }
    return acc;
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    uint2 dst = uint2(i & 7u, (i >> 3u) + 6u);
    o[i] = loop_write_read(w, w, c, dst, 4000u + i);
}

#include <metal_stdlib>
using namespace metal;

__attribute__((noinline))
static uint rw_both(texture2d<uint, access::read_write> a,
                    texture2d<uint, access::read_write> b_tex,
                    uint sel,
                    uint2 dst,
                    uint val) {
    texture2d<uint, access::read_write> chosen = ((sel & 1u) != 0u) ? b_tex : a;
    chosen.write(uint4(val, 0u, 0u, 0u), dst);
    chosen.fence();
    return chosen.read(dst).x + chosen.get_width();
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    uint2 dst = uint2(i & 7u, (i >> 3u) + 2u);
    o[i] = rw_both(w, w, c + i, dst, 5000u + c * 100u + i);
}

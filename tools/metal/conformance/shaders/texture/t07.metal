#include <metal_stdlib>
using namespace metal;

struct TexTriple {
    texture2d<uint> x;
    texture2d<uint> y;
    texture2d<uint> z;
};

struct BufPair {
    device uint *p;
    device uint *q;
};

__attribute__((noinline))
static uint read_tex_triple(const thread TexTriple &tp, uint sel, uint2 coord) {
    if (sel == 0u) {
        return tp.x.read(coord).x;
    }
    if (sel == 1u) {
        return tp.y.read(coord).x;
    }
    return tp.z.read(coord).x;
}

__attribute__((noinline))
static uint read_buf_pair(const thread BufPair &bp, uint idx) {
    return bp.p[idx] ^ bp.q[idx];
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    TexTriple tp = { t0, t0, t1 };
    if ((c & 2u) != 0u) {
        tp.x = t1;
    }
    BufPair bp = { b, b };
    if ((c & 1u) != 0u) {
        bp.q = b + 4u;
    }
    uint2 coord = uint2(i & 7u, i >> 3u);
    uint tv = read_tex_triple(tp, (i + c) % 3u, coord);
    uint bv = read_buf_pair(bp, i);
    o[i] = tv + (bv & 0xFFFFu);
}

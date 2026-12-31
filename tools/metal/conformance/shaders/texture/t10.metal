#include <metal_stdlib>
using namespace metal;

struct MixedRec {
    uchar tag;
    ushort bias;
    texture2d<uint> primary;
    packed_uint3 coeffs;
    texture2d<uint> secondary;
};

__attribute__((noinline))
static uint eval_rec(const thread MixedRec &rec, device uint *ptr, uint2 coord) {
    uint tval = ((rec.tag & 1u) == 0u) ? rec.primary.read(coord).x : rec.secondary.read(coord).x;
    uint csum = rec.coeffs[0] + rec.coeffs[1] + rec.coeffs[2];
    return tval + uint(rec.bias) + csum + (ptr[1] & 0xFFu);
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    MixedRec recs[2] = {
        { uchar(c & 1u), ushort(10u + i), t0, packed_uint3(1u, 2u, 3u), t1 },
        { uchar((c + 1u) & 1u), ushort(20u + i), t1, packed_uint3(4u, 5u, 6u), t0 }
    };
    uint idx = (c + i) & 1u;
    uint2 coord = uint2(i & 7u, i >> 3u);
    uint a = eval_rec(recs[idx], b + c, coord);
    uint d = eval_rec(recs[idx ^ 1u], b + c + 4u, coord);
    o[i] = a + d * 3u;
}

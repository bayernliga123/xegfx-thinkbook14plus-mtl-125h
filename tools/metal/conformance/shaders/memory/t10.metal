#include <metal_stdlib>
using namespace metal;

__attribute__((noinline))
uint load_u4_at(device const uchar *p, uint off) {
    ushort4 v = *(device const ushort4 *)(p + off);
    uint lo = uint(v.x) | (uint(v.y) << 16u);
    uint hi = uint(v.z) | (uint(v.w) << 16u);
    return lo ^ (hi * 3u);
}

kernel void k(
    device uint *o [[buffer(0)]],
    constant uint &c [[buffer(1)]],
    device uint *b [[buffer(2)]],
    texture2d<uint> t0 [[texture(0)]],
    texture2d<uint> t1 [[texture(1)]],
    texture2d<uint, access::read_write> w [[texture(2)]],
    uint i [[thread_position_in_grid]])
{
    device const uchar *p = (device const uchar *)b;
    uint z8 = b[8] & 7u;
    uint z4 = b[8] & 3u;

    // Helper called with a constant offset (8) and again inside a loop with a dynamic Phi offset.
    uint acc = load_u4_at(p, 8u);
    uint off = ((c + (i & 3u)) & 3u) * 8u + z8;
    for (uint step = 0u; step < 4u; ++step) {
        acc = (acc * 5u) ^ load_u4_at(p, off);
        off += 8u;
    }

    // Branch where one side stores ushort2 (mark 2) and the other stores uchar4 (mark 1) to o[i].
    device uchar *op = (device uchar *)o + i * 4u + z4;
    if (((i + c) & 1u) != 0u) {
        *(device ushort2 *)op = ushort2(ushort(acc & 0xFFFFu), ushort((acc >> 16u) & 0xFFFFu));
    } else {
        *(device uchar4 *)op = uchar4(
            uchar(acc & 0xFFu),
            uchar((acc >> 8u) & 0xFFu),
            uchar((acc >> 16u) & 0xFFu),
            uchar((acc >> 24u) & 0xFFu));
    }
}

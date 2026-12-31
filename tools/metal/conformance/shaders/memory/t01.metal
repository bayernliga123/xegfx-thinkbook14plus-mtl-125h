#include <metal_stdlib>
using namespace metal;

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
    // b[8] = 8 * 2654435761u -> low 3 bits are 0 at runtime, opaque to the compiler.
    uint z = b[8] & 7u;

    // 8-byte aligned ushort4 load at unproven offset (marks 8 + 2 -> joined in exact_words).
    uint off4 = ((i + c) & 7u) * 8u + z;
    ushort4 v0 = *(device const ushort4 *)(p + off4);
    uint lo0 = uint(v0.x) | (uint(v0.y) << 16u);
    uint hi0 = uint(v0.z) | (uint(v0.w) << 16u);

    // Backwards constant step (-8) from an unproven 8-byte aligned pointer.
    device const uchar *q = p + ((((i ^ c) & 3u) + 2u) * 8u) + z;
    ushort4 v1 = *(device const ushort4 *)(q - 8);
    uint lo1 = uint(v1.x) | (uint(v1.y) << 16u);
    uint hi1 = uint(v1.z) | (uint(v1.w) << 16u);

    // 4-byte aligned uchar4 load at unproven offset (mark 1 in exact_words).
    uint off1 = (((i * 3u + c) & 15u) * 4u) + (b[8] & 3u);
    uchar4 u = *(device const uchar4 *)(p + off1);
    uint uw = uint(u.x) | (uint(u.y) << 8u) | (uint(u.z) << 16u) | (uint(u.w) << 24u);

    uint res = (lo0 ^ (hi0 * 3u)) + (lo1 ^ hi1) + uw;
    uchar4 out_bytes = uchar4(
        uchar(res & 0xFFu),
        uchar((res >> 8u) & 0xFFu),
        uchar((res >> 16u) & 0xFFu),
        uchar((res >> 24u) & 0xFFu));

    // 4-byte aligned uchar4 store to o[i] at unproven offset (store mark 1 in exact_words).
    device uchar *op = (device uchar *)o + i * 4u + (b[8] & 3u);
    *(device uchar4 *)op = out_bytes;
}

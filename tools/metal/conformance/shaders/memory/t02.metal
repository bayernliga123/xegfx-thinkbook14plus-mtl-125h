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
    // Data-dependent index into b keeps b as a StorageBuffer descriptor in buffer_addresses,
    // exercising exact_words' StorageBuffer (OpUntypedAccessChainKHR) path.
    uint idx = b[b[i & 7u] & 7u] & 7u;
    uint z8 = b[8] & 7u;
    uint z4 = b[8] & 3u;
    device const uchar *p = (device const uchar *)b;

    // ushort4 (mark 8 + 2 joined) on StorageBuffer descriptor.
    ushort4 v4 = *(device const ushort4 *)(p + (((idx + c) & 7u) * 8u) + z8);
    uint w0 = uint(v4.x) | (uint(v4.y) << 16u);
    uint w1 = uint(v4.z) | (uint(v4.w) << 16u);

    // ushort2 (mark 2 alone, unjoined) on StorageBuffer descriptor.
    ushort2 v2 = *(device const ushort2 *)(p + (((idx + i + c) & 15u) * 4u) + z4);
    uint w2 = uint(v2.x) | (uint(v2.y) << 16u);

    // uchar4 (mark 1) on StorageBuffer descriptor.
    uchar4 u4 = *(device const uchar4 *)(p + (((idx ^ i) & 15u) * 4u) + z4);
    uint w3 = uint(u4.x) | (uint(u4.y) << 8u) | (uint(u4.z) << 16u) | (uint(u4.w) << 24u);

    o[i] = (w0 ^ w1) + (w2 ^ w3) + idx;
}

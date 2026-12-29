#include <metal_stdlib>
using namespace metal;

struct __attribute__((packed)) P5 {
    uint x;
    uchar y;
};

struct __attribute__((packed)) P9 {
    uchar tag;
    uint a;
    uint b;
};

#pragma pack(push, 2)
struct P14 {
    uchar a;
    ushort b;
    uint c;
    uint d;
    ushort e;
};
#pragma pack(pop)

struct __attribute__((packed)) PVec {
    uchar pad;
    uint2 v;
    uchar tail;
};

kernel void k(
    device uint *o [[buffer(0)]],
    constant uint &c [[buffer(1)]],
    device uint *b [[buffer(2)]],
    texture2d<uint> t0 [[texture(0)]],
    texture2d<uint> t1 [[texture(1)]],
    texture2d<uint, access::read_write> w [[texture(2)]],
    uint i [[thread_position_in_grid]])
{
    device const uchar *base = (device const uchar *)b;

    // 5-byte packed struct array (same offsets as unpacked, stride 5 vs 8).
    device const P5 *p5 = (device const P5 *)(base + c);
    P5 s5 = p5[i & 7u];

    // 9-byte packed struct copied into thread memory (llvm.memcpy align 1 -> state_copy_aligns).
    device const P9 *p9 = (device const P9 *)(base + c);
    P9 s9 = p9[i & 3u];

    // #pragma pack(2) struct (sizeof 14, all fields naturally aligned, packed by tail).
    device const P14 *p14 = (device const P14 *)(base + c * 2u);
    P14 s14 = p14[i & 3u];

    // Packed struct with vector field at odd offset copied to thread variable (tests OpCopyMemory / state_copy_aligns).
    device const PVec *pv = (device const PVec *)(base + c);
    uint2 lv = pv[i & 3u].v;

    uint r0 = s5.x ^ (uint(s5.y) * 17u);
    uint r1 = (s9.a + s9.b) ^ uint(s9.tag);
    uint r2 = (s14.c ^ (s14.d * 3u)) + (uint(s14.b) << 8u) + uint(s14.a) + uint(s14.e);
    uint r3 = lv.x ^ (lv.y * 5u);
    o[i] = r0 + r1 + r2 + r3;
}

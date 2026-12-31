#include <metal_stdlib>
using namespace metal;

struct __attribute__((packed)) PV3 {
    uchar a;
    packed_uint3 v;
    uchar z;
};

struct __attribute__((packed)) PH3 {
    uchar a;
    packed_ushort3 v;
    uchar z;
};

struct __attribute__((packed)) P5 {
    uint x;
    uchar y;
};

constant P5 kTab[4] = {
    { 0x11223344u, 0x55u },
    { 0x66778899u, 0xAAu },
    { 0xBBCCDDEEu, 0xFFu },
    { 0x13579BDFu, 0x24u }
};

__attribute__((noinline))
uint read_tab(constant P5 *p, uint idx) {
    return p[idx].x ^ (uint(p[idx].y) << 24u);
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
    device const uchar *base = (device const uchar *)b;

    // Packed structs holding packed 3-component vectors (sizes 14 and 8, odd member offsets).
    device const PV3 *pv = (device const PV3 *)(base + c);
    PV3 s1 = pv[i & 3u];
    uint r1 = (s1.v[0] ^ s1.v[1] ^ s1.v[2]) + uint(s1.a) + (uint(s1.z) << 8u);

    device const PH3 *ph = (device const PH3 *)(base + c);
    PH3 s2 = ph[i & 7u];
    uint r2 = (uint(s2.v[0]) | (uint(s2.v[1]) << 16u)) ^ (uint(s2.v[2]) + uint(s2.a) + (uint(s2.z) << 16u));

    // Program-scope constant packed struct array (5-byte stride) via helper called twice.
    uint t_a = read_tab(kTab, (i + c) & 3u);
    uint t_b = read_tab(&kTab[c & 1u], 1u);

    o[i] = r1 + (r2 ^ t_a ^ t_b);
}

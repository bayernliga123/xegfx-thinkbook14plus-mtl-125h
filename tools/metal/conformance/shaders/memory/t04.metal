#include <metal_stdlib>
using namespace metal;

struct HalfPair {
    half h;
    ushort u;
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
    // Each thread i touches only its own [i] slot: zero races regardless of threadgroup size.
    threadgroup half4 tg_vec[16];
    threadgroup packed_half3 tg_arr[16];
    threadgroup HalfPair tg_st[16];

    // Safe normal half bit patterns (exponent 0x0F..0x11, no NaN/Inf/denorm).
    ushort bits0 = ushort(0x3C00u | ((b[i + c] ^ (i * 19u)) & 0x03FFu));
    ushort bits1 = ushort(0x4000u | ((b[i + c + 1u] >> 8u) & 0x03FFu));
    ushort bits2 = ushort(0x4400u | ((b[i + c + 2u] >> 16u) & 0x03FFu));

    tg_vec[i] = half4(as_type<half>(bits1), as_type<half>(bits2), as_type<half>(bits0), as_type<half>(bits1));
    tg_arr[i] = packed_half3(as_type<half>(bits2), as_type<half>(bits0), as_type<half>(bits1));
    tg_st[i].h = as_type<half>(bits1);
    tg_st[i].u = bits2;

    // Scalar-leaf reinterpret stores (i16 -> half lane 0 of vector, array, struct).
    *(threadgroup ushort *)&tg_vec[i] = bits0;
    *(threadgroup ushort *)&tg_arr[i] = bits1;
    *(threadgroup ushort *)&tg_st[i] = bits2;

    // Scalar-leaf reinterpret loads (same-width i16 and low-byte i8 narrowing).
    ushort lv = *(threadgroup ushort *)&tg_vec[i];
    uchar lb = *(threadgroup uchar *)&tg_arr[i];
    ushort ls = *(threadgroup ushort *)&tg_st[i];

    // Verify remaining lanes/members were not clobbered by the lane-0 stores.
    ushort v1 = as_type<ushort>(tg_vec[i].y);
    ushort a1 = as_type<ushort>(tg_arr[i][1]);
    ushort su = tg_st[i].u;

    // Thread-local vector scalar-leaf reinterpret store (float -> uint4 lane 0).
    thread uint4 tv = uint4(b[i], b[i + 1u], b[i + 2u], b[i + 3u]);
    uint fbits = 0x3F800000u | (b[i + c + 4u] & 0x007FFFFFu);
    *(thread float *)&tv = as_type<float>(fbits);

    uint res = (uint(lv) | (uint(v1) << 16u))
        ^ (uint(lb) + (uint(a1) << 8u))
        ^ (uint(ls) | (uint(su) << 16u))
        ^ (tv.x + tv.y);

    // Device scalar-leaf store into half2 view of o[i] using guaranteed-normal half bits for lane 1.
    ushort out_hi = ushort(0x3C00u | ((res >> 16u) & 0x03FFu));
    ushort out_lo = ushort(res & 0xFFFFu);
    device half2 *oh = (device half2 *)&o[i];
    oh[0] = half2(as_type<half>(ushort(0x3C00u)), as_type<half>(out_hi));
    *(device ushort *)oh = out_lo;
}

// mycbuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{174167u,387594u},{223520u,291987u},{272999u,338416u},{174248u,387697u}}},
{"q02",{{150781u,581780u},{150821u,616566u},{150863u,628130u},{150808u,581780u}}},
{"q03",{{213284u,643680u},{214390u,643603u},{215528u,643696u},{213311u,643709u}}},
{"q04",{{249735u,759056u},{251774u,755497u},{247733u,759894u},{249771u,759146u}}},
{"q05",{{580978u,881890u},{581778u,879363u},{582575u,880096u},{583375u,880193u}}},
{"q06",{{387332u,941704u},{389170u,934044u},{387904u,941718u},{387350u,941704u}}},
{"q07",{{420305u,1152172u},{421070u,1152211u},{427997u,1157642u},{420332u,1152145u}}},
{"q08",{{502489u,1230145u},{505091u,1242354u},{500019u,1229500u},{502525u,1230118u}}},
{"q09",{{496820u,1406051u},{501231u,1404088u},{496832u,1406051u},{501243u,1404088u}}},
{"q10",{{92137u,357126u},{93368u,370237u},{92145u,357224u},{93356u,370203u}}},
{"q11",{{268228u,359312u},{329632u,286218u},{391134u,264558u},{268246u,359312u}}},
{"q12",{{203350u,543608u},{204963u,543274u},{206580u,543606u},{203377u,543607u}}},
{"q13",{{234568u,685437u},{234494u,682860u},{234503u,682861u},{234690u,680679u}}},
{"q14",{{71967u,852616u},{69913u,848078u},{70954u,851764u},{71994u,852616u}}},
{"q15",{{332044u,1003284u},{361051u,1003408u},{332064u,1025361u},{362065u,1008330u}}},
{"q16",{{744997u,2010426u},{547035u,1734122u},{645913u,1785012u},{745036u,2010412u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { uint x; uint y; uint tag; };
struct S02 { ushort x; uint y; uchar tag; uint z; };
struct S03 { uint y; uint tag; uint x; uint v[3]; };
struct S04 { uint x; ushort tag; uint y; };
struct S05 { uchar tag; uint x; uint y; ushort z; };
struct S06 { uint x; uint v[2]; uint y; uint tag; };
struct In07 { uint x; uint y; }; struct S07 { In07 inr; uint tag; uint z; };
struct S08 { uint tag; ushort x; ushort y; uint z; };
struct S09 { uint x; uint y; uchar v[4]; uint tag; };
struct S10 { ushort y; uint x; uint tag; };
struct S11 { uint x; uint y; uint tag; uint z; };
struct S12 { uint v[3]; uint x; uint y; uint tag; };
struct In13 { ushort x; uint y; }; struct S13 { uint tag; In13 inr; uint z; };
struct S14 { uchar x; uint y; ushort tag; uint z; };
struct S15 { uint y; ushort x; uint tag; uint v[2]; };
struct S16 { uint x; uint tag; uint y; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S01 p0; S01 p1; S01 p2;
    p0.x = b[3] + uint(a[11]) * 3u + 10u;
    p0.y = b[8] ^ (uint(a[41]) << 3) ^ 101u;
    p0.tag = 100u + uint(a[71]) + c;
    p1.x = b[4] + uint(a[18]) * 4u + 11u;
    p1.y = b[9] ^ (uint(a[46]) << 3) ^ 102u;
    p1.tag = 117u + uint(a[72]) + c;
    p2.x = b[5] + uint(a[25]) * 5u + 12u;
    p2.y = b[10] ^ (uint(a[51]) << 3) ^ 103u;
    p2.tag = 134u + uint(a[73]) + c;
    thread S01 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[131]) + b[23];
    uint idx = c % 3u;
    auto pp = &arr[idx];
    acc += (*pp)->x; (*pp)->x += b[24] + c * 7u; (*pp)->y ^= uint(a[132]) << 2;
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S02 p0; S02 p1; S02 p2;
    p0.x = b[6] + uint(a[22]) * 3u + 20u;
    p0.y = b[11] ^ (uint(a[52]) << 3) ^ 102u;
    p0.tag = 200u + uint(a[82]) + c;
    p0.z = b[16] + 2u;
    p1.x = b[7] + uint(a[29]) * 4u + 21u;
    p1.y = b[12] ^ (uint(a[57]) << 3) ^ 103u;
    p1.tag = 217u + uint(a[83]) + c;
    p1.z = b[17] + 33u;
    p2.x = b[8] + uint(a[36]) * 5u + 22u;
    p2.y = b[13] ^ (uint(a[62]) << 3) ^ 104u;
    p2.tag = 234u + uint(a[84]) + c;
    p2.z = b[18] + 64u;
    thread S02 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[142]) + b[26];
    uint idx = (uint(a[144]) + c) % 3u;
    auto pp = &arr[idx];
    (**pp).y += (**pp).x + 2u; (**pp).tag += 5u + c; acc += uint((**pp).tag);
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S03 p0; S03 p1; S03 p2;
    p0.x = b[9] + uint(a[33]) * 3u + 30u;
    p0.y = b[14] ^ (uint(a[63]) << 3) ^ 103u;
    p0.tag = 300u + uint(a[93]) + c;
    p0.v[0] = b[21] + 1u; p0.v[1] = uint(a[113]) + 3u;
    p0.v[2] = b[25] ^ 21u;
    p1.x = b[10] + uint(a[40]) * 4u + 31u;
    p1.y = b[15] ^ (uint(a[68]) << 3) ^ 104u;
    p1.tag = 317u + uint(a[94]) + c;
    p1.v[0] = b[22] + 2u; p1.v[1] = uint(a[114]) + 3u;
    p1.v[2] = b[26] ^ 22u;
    p2.x = b[11] + uint(a[47]) * 5u + 32u;
    p2.y = b[16] ^ (uint(a[73]) << 3) ^ 105u;
    p2.tag = 334u + uint(a[95]) + c;
    p2.v[0] = b[23] + 3u; p2.v[1] = uint(a[115]) + 3u;
    p2.v[2] = b[27] ^ 23u;
    thread S03 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[153]) + b[29];
    uint idx = (b[31] + c) % 3u;
    auto pp = arr + idx;
    pp[0]->x += pp[0]->v[1] + c; pp[0]->v[2] ^= pp[0]->y; acc += pp[0]->v[0];
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S04 p0; S04 p1; S04 p2;
    p0.x = b[12] + uint(a[44]) * 3u + 40u;
    p0.y = b[17] ^ (uint(a[74]) << 3) ^ 104u;
    p0.tag = 400u + uint(a[104]) + c;
    p1.x = b[13] + uint(a[51]) * 4u + 41u;
    p1.y = b[18] ^ (uint(a[79]) << 3) ^ 105u;
    p1.tag = 417u + uint(a[105]) + c;
    p2.x = b[14] + uint(a[58]) * 5u + 42u;
    p2.y = b[19] ^ (uint(a[84]) << 3) ^ 106u;
    p2.tag = 434u + uint(a[106]) + c;
    thread S04 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[164]) + b[32];
    uint idx = c % 3u; uint nxt = (idx + 1u) % 3u;
    auto pp = &arr[idx]; auto tmp = *pp; *pp = arr[nxt]; arr[nxt] = tmp;
    (*pp)->x += 1000u + c; (*pp)->y += uint(a[167]); acc += uint((*pp)->tag);
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S05 p0; S05 p1; S05 p2;
    p0.x = b[15] + uint(a[55]) * 3u + 50u;
    p0.y = b[20] ^ (uint(a[85]) << 3) ^ 105u;
    p0.tag = 500u + uint(a[115]) + c;
    p0.z = b[25] + 5u;
    p1.x = b[16] + uint(a[62]) * 4u + 51u;
    p1.y = b[21] ^ (uint(a[90]) << 3) ^ 106u;
    p1.tag = 517u + uint(a[116]) + c;
    p1.z = b[26] + 36u;
    p2.x = b[17] + uint(a[69]) * 5u + 52u;
    p2.y = b[22] ^ (uint(a[95]) << 3) ^ 107u;
    p2.tag = 534u + uint(a[117]) + c;
    p2.z = b[27] + 67u;
    thread S05 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[175]) + b[35];
    uint idx = (c + 1u) % 3u;
    auto pp = &arr[idx]; *pp = &p2;
    (*pp)->x += b[38] + c * 111u; (*pp)->y ^= c << 4; (*pp)->tag += 9u; acc += (*pp)->y;
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S06 p0; S06 p1; S06 p2;
    p0.x = b[18] + uint(a[66]) * 3u + 60u;
    p0.y = b[23] ^ (uint(a[96]) << 3) ^ 106u;
    p0.tag = 600u + uint(a[126]) + c;
    p0.v[0] = b[30] + 1u; p0.v[1] = uint(a[146]) + 6u;
    p1.x = b[19] + uint(a[73]) * 4u + 61u;
    p1.y = b[24] ^ (uint(a[101]) << 3) ^ 107u;
    p1.tag = 617u + uint(a[127]) + c;
    p1.v[0] = b[31] + 2u; p1.v[1] = uint(a[147]) + 6u;
    p2.x = b[20] + uint(a[80]) * 5u + 62u;
    p2.y = b[25] ^ (uint(a[106]) << 3) ^ 108u;
    p2.tag = 634u + uint(a[128]) + c;
    p2.v[0] = b[32] + 3u; p2.v[1] = uint(a[148]) + 6u;
    thread S06 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[186]) + b[38];
    uint idx = (uint(a[190]) + 2u * c) % 3u;
    auto pp = &arr[0];
    for (uint i = 0u; i < 3u; i++) { pp = &arr[i]; if (i == idx) { (*pp)->x += 500u + i; (*pp)->v[0] += c; } else { acc += (*pp)->y + (*pp)->v[1]; } }
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S07 p0; S07 p1; S07 p2;
    p0.inr.x = b[21] + uint(a[77]) * 3u + 70u;
    p0.inr.y = b[26] ^ (uint(a[107]) << 3) ^ 107u;
    p0.tag = 700u + uint(a[137]) + c;
    p0.z = b[31] + 7u;
    p1.inr.x = b[22] + uint(a[84]) * 4u + 71u;
    p1.inr.y = b[27] ^ (uint(a[112]) << 3) ^ 108u;
    p1.tag = 717u + uint(a[138]) + c;
    p1.z = b[32] + 38u;
    p2.inr.x = b[23] + uint(a[91]) * 5u + 72u;
    p2.inr.y = b[28] ^ (uint(a[117]) << 3) ^ 109u;
    p2.tag = 734u + uint(a[139]) + c;
    p2.z = b[33] + 69u;
    thread S07 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[197]) + b[41];
    uint idx = c % 3u;
    auto pp = &arr[idx]; auto ppp = &pp;
    (**ppp)->inr.x += (**ppp)->inr.y % 997u + c; (**ppp)->tag += 3u; acc += (**ppp)->z;
    o[0] = acc + uint(p0.inr.x) * 3u + uint(p1.inr.x) * 5u + uint(p2.inr.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.inr.y) * 11u + uint(p1.inr.y) * 13u + uint(p2.inr.y) * 17u) ^ (uint(p0.inr.x) + (uint(p1.inr.x) << 1) + uint(p2.inr.x));
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S08 p0; S08 p1; S08 p2;
    p0.x = b[24] + uint(a[88]) * 3u + 80u;
    p0.y = b[29] ^ (uint(a[118]) << 3) ^ 108u;
    p0.tag = 800u + uint(a[148]) + c;
    p0.z = b[34] + 8u;
    p1.x = b[25] + uint(a[95]) * 4u + 81u;
    p1.y = b[30] ^ (uint(a[123]) << 3) ^ 109u;
    p1.tag = 817u + uint(a[149]) + c;
    p1.z = b[35] + 39u;
    p2.x = b[26] + uint(a[102]) * 5u + 82u;
    p2.y = b[31] ^ (uint(a[128]) << 3) ^ 110u;
    p2.tag = 834u + uint(a[150]) + c;
    p2.z = b[36] + 70u;
    thread S08 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[208]) + b[44];
    uint idx = (c + uint(a[213])) % 3u;
    auto pp = &arr[idx]; auto qq = pp;
    (*qq)->x += 77u + c; acc += uint((*pp)->x) + (*pp)->z; (*pp)->y += uint((*qq)->tag);
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S09 p0; S09 p1; S09 p2;
    p0.x = b[27] + uint(a[99]) * 3u + 90u;
    p0.y = b[32] ^ (uint(a[129]) << 3) ^ 109u;
    p0.tag = 900u + uint(a[159]) + c;
    p0.v[0] = b[39] + 1u; p0.v[1] = uint(a[179]) + 9u;
    p0.v[2] = uchar(a[189] + 0u); p0.v[3] = uchar(a[199] ^ 9u);
    p1.x = b[28] + uint(a[106]) * 4u + 91u;
    p1.y = b[33] ^ (uint(a[134]) << 3) ^ 110u;
    p1.tag = 917u + uint(a[160]) + c;
    p1.v[0] = b[40] + 2u; p1.v[1] = uint(a[180]) + 9u;
    p1.v[2] = uchar(a[190] + 1u); p1.v[3] = uchar(a[200] ^ 9u);
    p2.x = b[29] + uint(a[113]) * 5u + 92u;
    p2.y = b[34] ^ (uint(a[139]) << 3) ^ 111u;
    p2.tag = 934u + uint(a[161]) + c;
    p2.v[0] = b[41] + 3u; p2.v[1] = uint(a[181]) + 9u;
    p2.v[2] = uchar(a[191] + 2u); p2.v[3] = uchar(a[201] ^ 9u);
    thread S09 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[219]) + b[47];
    uint idx = c % 2u;
    auto pp = &arr[idx]; pp++;
    (*pp)->x += 2000u + uint((*pp)->v[3]); (*pp)->v[1] = uchar(uint((*pp)->v[1]) + 13u + c); acc += uint(pp - &arr[0]);
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S10 p0; S10 p1; S10 p2;
    p0.x = b[2] + uint(a[10]) * 3u + 100u;
    p0.y = b[7] ^ (uint(a[40]) << 3) ^ 110u;
    p0.tag = 1000u + uint(a[70]) + c;
    p1.x = b[3] + uint(a[17]) * 4u + 101u;
    p1.y = b[8] ^ (uint(a[45]) << 3) ^ 111u;
    p1.tag = 1017u + uint(a[71]) + c;
    p2.x = b[4] + uint(a[24]) * 5u + 102u;
    p2.y = b[9] ^ (uint(a[50]) << 3) ^ 112u;
    p2.tag = 1034u + uint(a[72]) + c;
    thread S10 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[130]) + b[22];
    uint idx = 1u + (c % 2u);
    auto pp = &arr[idx]; pp--;
    (*pp)->y += (*pp)->x + c; (*pp)->tag ^= 0x5au; acc += (*pp)->x;
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S11 p0; S11 p1; S11 p2;
    p0.x = b[5] + uint(a[21]) * 3u + 110u;
    p0.y = b[10] ^ (uint(a[51]) << 3) ^ 111u;
    p0.tag = 1100u + uint(a[81]) + c;
    p0.z = b[15] + 11u;
    p1.x = b[6] + uint(a[28]) * 4u + 111u;
    p1.y = b[11] ^ (uint(a[56]) << 3) ^ 112u;
    p1.tag = 1117u + uint(a[82]) + c;
    p1.z = b[16] + 42u;
    p2.x = b[7] + uint(a[35]) * 5u + 112u;
    p2.y = b[12] ^ (uint(a[61]) << 3) ^ 113u;
    p2.tag = 1134u + uint(a[83]) + c;
    p2.z = b[17] + 73u;
    thread S11 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[141]) + b[25];
    uint idx = (b[29] >> 3) % 3u; idx = (idx + c) % 3u;
    auto pp = &arr[idx];
    auto px = &(*pp)->x; *px += b[30] + uint(a[147]); auto py = &(*pp)->y; *py ^= *px >> 2; acc += *px;
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S12 p0; S12 p1; S12 p2;
    p0.x = b[8] + uint(a[32]) * 3u + 120u;
    p0.y = b[13] ^ (uint(a[62]) << 3) ^ 112u;
    p0.tag = 1200u + uint(a[92]) + c;
    p0.v[0] = b[20] + 1u; p0.v[1] = uint(a[112]) + 12u;
    p0.v[2] = b[24] ^ 84u;
    p1.x = b[9] + uint(a[39]) * 4u + 121u;
    p1.y = b[14] ^ (uint(a[67]) << 3) ^ 113u;
    p1.tag = 1217u + uint(a[93]) + c;
    p1.v[0] = b[21] + 2u; p1.v[1] = uint(a[113]) + 12u;
    p1.v[2] = b[25] ^ 85u;
    p2.x = b[10] + uint(a[46]) * 5u + 122u;
    p2.y = b[15] ^ (uint(a[72]) << 3) ^ 114u;
    p2.tag = 1234u + uint(a[94]) + c;
    p2.v[0] = b[22] + 3u; p2.v[1] = uint(a[114]) + 12u;
    p2.v[2] = b[26] ^ 86u;
    thread S12 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[152]) + b[28];
    uint idx = c % 3u;
    auto pp = &arr[idx];
    S12 cp = **pp; cp.x += 300u + c; cp.v[2] += cp.y % 89u; **pp = cp; acc += cp.v[0];
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S13 p0; S13 p1; S13 p2;
    p0.inr.x = b[11] + uint(a[43]) * 3u + 130u;
    p0.inr.y = b[16] ^ (uint(a[73]) << 3) ^ 113u;
    p0.tag = 1300u + uint(a[103]) + c;
    p0.z = b[21] + 13u;
    p1.inr.x = b[12] + uint(a[50]) * 4u + 131u;
    p1.inr.y = b[17] ^ (uint(a[78]) << 3) ^ 114u;
    p1.tag = 1317u + uint(a[104]) + c;
    p1.z = b[22] + 44u;
    p2.inr.x = b[13] + uint(a[57]) * 5u + 132u;
    p2.inr.y = b[18] ^ (uint(a[83]) << 3) ^ 115u;
    p2.tag = 1334u + uint(a[105]) + c;
    p2.z = b[23] + 75u;
    thread S13 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[163]) + b[31];
    uint idx = (uint(a[170]) ^ c) % 3u;
    auto pp = &arr[idx];
    bool same = (pp == &arr[idx]) && (pp != nullptr); if (same) { (*pp)->inr.x += 41u + c; } (*pp)->inr.y += (*pp)->z % 251u; acc += same ? 17u : 3u;
    o[0] = acc + uint(p0.inr.x) * 3u + uint(p1.inr.x) * 5u + uint(p2.inr.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.inr.y) * 11u + uint(p1.inr.y) * 13u + uint(p2.inr.y) * 17u) ^ (uint(p0.inr.x) + (uint(p1.inr.x) << 1) + uint(p2.inr.x));
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S14 p0; S14 p1; S14 p2;
    p0.x = b[14] + uint(a[54]) * 3u + 140u;
    p0.y = b[19] ^ (uint(a[84]) << 3) ^ 114u;
    p0.tag = 1400u + uint(a[114]) + c;
    p0.z = b[24] + 14u;
    p1.x = b[15] + uint(a[61]) * 4u + 141u;
    p1.y = b[20] ^ (uint(a[89]) << 3) ^ 115u;
    p1.tag = 1417u + uint(a[115]) + c;
    p1.z = b[25] + 45u;
    p2.x = b[16] + uint(a[68]) * 5u + 142u;
    p2.y = b[21] ^ (uint(a[94]) << 3) ^ 116u;
    p2.tag = 1434u + uint(a[116]) + c;
    p2.z = b[26] + 76u;
    thread S14 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[174]) + b[34];
    uint idx = c % 3u; uint nxt = (idx + 2u) % 3u;
    auto pp = &arr[idx]; auto tmp = arr[nxt]; arr[nxt] = *pp; *pp = tmp;
    (**pp).y += 600u + uint((**pp).x); (**pp).tag += c; acc += (**pp).z;
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S15 p0; S15 p1; S15 p2;
    p0.x = b[17] + uint(a[65]) * 3u + 150u;
    p0.y = b[22] ^ (uint(a[95]) << 3) ^ 115u;
    p0.tag = 1500u + uint(a[125]) + c;
    p0.v[0] = b[29] + 1u; p0.v[1] = uint(a[145]) + 15u;
    p1.x = b[18] + uint(a[72]) * 4u + 151u;
    p1.y = b[23] ^ (uint(a[100]) << 3) ^ 116u;
    p1.tag = 1517u + uint(a[126]) + c;
    p1.v[0] = b[30] + 2u; p1.v[1] = uint(a[146]) + 15u;
    p2.x = b[19] + uint(a[79]) * 5u + 152u;
    p2.y = b[24] ^ (uint(a[105]) << 3) ^ 117u;
    p2.tag = 1534u + uint(a[127]) + c;
    p2.v[0] = b[31] + 3u; p2.v[1] = uint(a[147]) + 15u;
    thread S15 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[185]) + b[37];
    uint idx = (c * 2u + 1u) % 3u;
    auto pp = &arr[idx];
    uint j = (uint(a[193]) + c) % 2u; (*pp)->v[j] += (*pp)->x; (*pp)->y += (*pp)->v[j] % 1009u; acc += (*pp)->v[1u - j];
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S16 p0; S16 p1; S16 p2;
    p0.x = b[20] + uint(a[76]) * 3u + 160u;
    p0.y = b[25] ^ (uint(a[106]) << 3) ^ 116u;
    p0.tag = 1600u + uint(a[136]) + c;
    p1.x = b[21] + uint(a[83]) * 4u + 161u;
    p1.y = b[26] ^ (uint(a[111]) << 3) ^ 117u;
    p1.tag = 1617u + uint(a[137]) + c;
    p2.x = b[22] + uint(a[90]) * 5u + 162u;
    p2.y = b[27] ^ (uint(a[116]) << 3) ^ 118u;
    p2.tag = 1634u + uint(a[138]) + c;
    thread S16 *arr[3]; arr[0] = &p0; arr[1] = &p1; arr[2] = &p2;
    uint acc = uint(s[0]) + uint(a[196]) + b[40];
    uint idx = (uint(a[205]) + b[46] + c) % 3u;
    auto pp = &arr[idx];
    (*pp)->x = (*pp)->y + b[47] + c; (*pp)->y = (*pp)->x ^ uint(a[206]); (*pp)->tag += idx + 1u; acc += (*pp)->x >> 3;
    o[0] = acc + uint(p0.x) * 3u + uint(p1.x) * 5u + uint(p2.x) * 7u + uint(p0.tag) + uint(p1.tag) * 2u + uint(p2.tag) * 3u + idx;
    o[1] = (uint(p0.y) * 11u + uint(p1.y) * 13u + uint(p2.y) * 17u) ^ (uint(p0.x) + (uint(p1.x) << 1) + uint(p2.x));
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

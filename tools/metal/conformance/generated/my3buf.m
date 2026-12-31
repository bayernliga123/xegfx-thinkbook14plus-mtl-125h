// my3buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2245543075u,3888010256u},{1659895218u,2981881284u},{1273739952u,4120069665u},{1314435362u,2690255001u}}},
{"q02",{{1026858397u,748793625u},{1912478035u,3806045406u},{2757920894u,648939545u},{499002616u,559593000u}}},
{"q03",{{1888489557u,89481135u},{298396331u,1058704927u},{374257748u,2041491033u},{4183023269u,1196567086u}}},
{"q04",{{3658863039u,3188907199u},{632337265u,443136370u},{1821216153u,596465175u},{3734089087u,4189296664u}}},
{"q05",{{1611046395u,2336759523u},{2248114964u,3233158020u},{1831239952u,2756263801u},{4076657894u,1240362960u}}},
{"q06",{{2554615394u,3966995386u},{2069508340u,858588559u},{430196264u,1723764868u},{1739659027u,1000517277u}}},
{"q07",{{1768932157u,3292574276u},{2414032825u,2810583236u},{3666782308u,417782987u},{2456974934u,1755130990u}}},
{"q08",{{299972991u,861982512u},{4213208950u,11175280u},{3997594644u,2376623304u},{146439968u,1617282472u}}},
{"q09",{{1470634326u,1775616119u},{2275661462u,873062152u},{3364048792u,4215194033u},{337709754u,2627591267u}}},
{"q10",{{555015408u,1561631084u},{2793065355u,3125655391u},{1365523925u,4043410853u},{3605305268u,857347713u}}},
{"q11",{{4067466126u,193194478u},{580340803u,1461839560u},{2260716418u,2976215387u},{2259149971u,3635619827u}}},
{"q12",{{2825961657u,3095605873u},{1319728319u,2996819713u},{2115673359u,880254057u},{2131499976u,4185884959u}}},
{"q13",{{2506004077u,2508356537u},{2131666521u,1565605465u},{2805997876u,3586152821u},{2015349509u,3422030509u}}},
{"q14",{{737817190u,1463886565u},{1980234235u,3580121095u},{2962306481u,1912708097u},{1072241270u,757443879u}}},
{"q15",{{120834511u,166446106u},{600588755u,1955952442u},{1885523284u,2104645243u},{2595681319u,3719821703u}}},
{"q16",{{1646031155u,3594224901u},{4173555575u,3422068228u},{3483634226u,3813338043u},{1163469332u,2617934745u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct I01 { uint m0[4]; uint t; };
struct O01 { I01 m0; uint tag; };
struct I02 { uint m0[3]; };
struct O02 { I02 m0; };
struct I03 { ushort m0[5]; ushort t; };
struct O03 { I03 m0; ushort tag; uint z; };
struct I04 { uchar m0[6]; uchar t; ushort w; };
struct O04 { I04 m0; uchar tag; };
struct I05 { int m0[4]; int t; };
struct O05 { I05 m0; int tag; };
struct I06 { uint m0[6]; uint t[2]; };
struct O06 { I06 m0; uint tag[3]; };
struct I07 { ushort m0[4]; uint t; };
struct O07 { I07 m0; uint tag; };
struct I08 { uint m0[5]; ushort t; uchar u; };
struct O08 { I08 m0; uchar tag; ushort w; };
struct I09 { float m0[4]; float t; };
struct O09 { I09 m0; float tag; };
struct I10 { short m0[5]; short t; };
struct O10 { I10 m0; short tag; int z; };
struct I11 { uint m0[8]; uint t; };
struct O11 { I11 m0; uint tag; };
struct I12 { uchar m0[4]; };
struct O12 { I12 m0; uint tag; };
struct I13 { ulong m0[3]; ulong t; };
struct O13 { I13 m0; ulong tag; };
struct I14 { long m0[3]; long t; };
struct O14 { I14 m0; long tag; };
struct I15 { uint m0[4]; uint t; };
struct O15 { I15 m0; uint mid; uint tail[2]; };
struct I16 { ushort m0[7]; uchar t; };
struct O16 { I16 m0; uint tag; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O01 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 4u; j++) l[i].m0.m0[j] = ((uint(a[(i * 7u + j * 3u + 1u + c * 11u) & 127u]) * 6u + b[(i + j + 1u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = ((uint(a[i * 9u + 21u + c * 3u]) * 3u + b[i + 1u] + i * 57u + c * 71u));
        l[i].tag = ((uint(a[i * 13u + 41u + c * 7u]) * 7u + b[i * 2u + 1u] + i * 83u + c * 97u));
    }
    uint p = (b[3u + c * 3u] >> 3) % 4u;
    uint q = (uint(a[11u + c * 5u]) >> 1) % 4u;
    l[p].m0.m0[q] = ((b[6u + c] + uint(a[31u]) * 19u + 5111u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 4u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[8u + c])) % 4u;
    l[p2].m0.m0[q2] = ((uint(a[61u + c * 9u]) * 23u + b[1u + c * 2u] + 9077u));
    uint p3 = (uint(s[101u]) + uint(l[p2].m0.m0[q2])) % 4u;
    uint q3 = (b[21u + c] >> 5) % 4u;
    l[p3].m0.m0[q3] = ((uint(a[91u]) * 29u + 3053u + c * 313u));
    l[p].tag = ((b[16u + c] + 703u));
    uint h = 2166123916u ^ (c * 16777619u);
    uint g = 13344u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 4u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 133u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O02 l[5];
    for (uint i = 0; i < 5u; i++) {
        for (uint j = 0; j < 3u; j++) l[i].m0.m0[j] = ((uint(a[(i * 7u + j * 3u + 2u + c * 11u) & 127u]) * 7u + b[(i + j + 2u) & 31u] + i * 101u + j * 13u + c * 1000u));
    }
    uint p = (b[4u + c * 3u] >> 4) % 5u;
    uint q = (uint(a[12u + c * 5u]) >> 1) % 3u;
    l[p].m0.m0[q] = ((b[7u + c] + uint(a[32u]) * 19u + 5222u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 5u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[9u + c])) % 3u;
    l[p2].m0.m0[q2] = ((uint(a[62u + c * 9u]) * 23u + b[2u + c * 2u] + 9154u));
    uint p3 = (uint(s[102u]) + uint(l[p2].m0.m0[q2])) % 5u;
    uint q3 = (b[22u + c] >> 5) % 3u;
    l[p3].m0.m0[q3] = ((uint(a[92u]) * 29u + 3106u + c * 313u));
    uint h = 2166111571u ^ (c * 16777619u);
    uint g = 14343u + c * 31u;
    for (uint i = 0; i < 5u; i++) {
        for (uint j = 0; j < 3u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 135u + v + j * 3u; }
    }
    o[0] = h; o[1] = g;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O03 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 5u; j++) l[i].m0.m0[j] = ushort((uint(a[(i * 7u + j * 3u + 3u + c * 11u) & 127u]) * 8u + b[(i + j + 3u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = ushort((uint(a[i * 9u + 23u + c * 3u]) * 3u + b[i + 3u] + i * 57u + c * 71u));
        l[i].tag = ushort((uint(a[i * 13u + 43u + c * 7u]) * 7u + b[i * 2u + 3u] + i * 83u + c * 97u));
        l[i].z = ((uint(a[i * 13u + 54u + c * 7u]) * 7u + b[i * 2u + 6u] + i * 124u + c * 97u));
    }
    uint p = (b[5u + c * 3u] >> 5) % 4u;
    uint q = (uint(a[13u + c * 5u]) >> 1) % 5u;
    l[p].m0.m0[q] = ushort((b[8u + c] + uint(a[33u]) * 19u + 5333u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 4u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[10u + c])) % 5u;
    l[p2].m0.m0[q2] = ushort((uint(a[63u + c * 9u]) * 23u + b[3u + c * 2u] + 9231u));
    uint p3 = (uint(s[103u]) + uint(l[p2].m0.m0[q2])) % 4u;
    uint q3 = (b[23u + c] >> 5) % 5u;
    l[p3].m0.m0[q3] = ushort((uint(a[93u]) * 29u + 3159u + c * 313u));
    l[p].tag = ushort((b[18u + c] + 709u));
    uint h = 2166099226u ^ (c * 16777619u);
    uint g = 15342u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 5u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 137u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
        { uint v = uint(l[i].z); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O04 l[3];
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 6u; j++) l[i].m0.m0[j] = uchar((uint(a[(i * 7u + j * 3u + 4u + c * 11u) & 127u]) * 9u + b[(i + j + 4u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = uchar((uint(a[i * 9u + 24u + c * 3u]) * 3u + b[i + 4u] + i * 57u + c * 71u));
        l[i].m0.w = ushort((uint(a[i * 9u + 31u + c * 3u]) * 3u + b[i + 5u] + i * 88u + c * 71u));
        l[i].tag = uchar((uint(a[i * 13u + 44u + c * 7u]) * 7u + b[i * 2u + 4u] + i * 83u + c * 97u));
    }
    uint p = (b[6u + c * 3u] >> 6) % 3u;
    uint q = (uint(a[14u + c * 5u]) >> 1) % 6u;
    l[p].m0.m0[q] = uchar((b[9u + c] + uint(a[34u]) * 19u + 5444u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 3u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[11u + c])) % 6u;
    l[p2].m0.m0[q2] = uchar((uint(a[64u + c * 9u]) * 23u + b[4u + c * 2u] + 9308u));
    uint p3 = (uint(s[104u]) + uint(l[p2].m0.m0[q2])) % 3u;
    uint q3 = (b[24u + c] >> 5) % 6u;
    l[p3].m0.m0[q3] = uchar((uint(a[94u]) * 29u + 3212u + c * 313u));
    l[p].tag = uchar((b[19u + c] + 712u));
    uint h = 2166086881u ^ (c * 16777619u);
    uint g = 16341u + c * 31u;
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 6u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 139u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].m0.w); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O05 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 4u; j++) l[i].m0.m0[j] = (int(((uint(a[(i * 7u + j * 3u + 5u + c * 11u) & 127u]) * 10u + b[(i + j + 5u) & 31u] + i * 101u + j * 13u + c * 1000u)) & 2047u) - 700);
        l[i].m0.t = (int(((uint(a[i * 9u + 25u + c * 3u]) * 3u + b[i + 5u] + i * 57u + c * 71u)) & 2047u) - 700);
        l[i].tag = (int(((uint(a[i * 13u + 45u + c * 7u]) * 7u + b[i * 2u + 5u] + i * 83u + c * 97u)) & 2047u) - 700);
    }
    uint p = (b[7u + c * 3u] >> 2) % 4u;
    uint q = (uint(a[15u + c * 5u]) >> 1) % 4u;
    l[p].m0.m0[q] = (int(((b[10u + c] + uint(a[35u]) * 19u + 5555u)) & 2047u) - 700);
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 4u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[12u + c])) % 4u;
    l[p2].m0.m0[q2] = (int(((uint(a[65u + c * 9u]) * 23u + b[5u + c * 2u] + 9385u)) & 2047u) - 700);
    uint p3 = (uint(s[105u]) + uint(l[p2].m0.m0[q2])) % 4u;
    uint q3 = (b[25u + c] >> 5) % 4u;
    l[p3].m0.m0[q3] = (int(((uint(a[95u]) * 29u + 3265u + c * 313u)) & 2047u) - 700);
    l[p].tag = (int(((b[20u + c] + 715u)) & 2047u) - 700);
    uint h = 2166074536u ^ (c * 16777619u);
    uint g = 17340u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 4u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 141u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O06 l[3];
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 6u; j++) l[i].m0.m0[j] = ((uint(a[(i * 7u + j * 3u + 6u + c * 11u) & 127u]) * 11u + b[(i + j + 6u) & 31u] + i * 101u + j * 13u + c * 1000u));
        for (uint x = 0; x < 2u; x++) l[i].m0.t[x] = (((uint(a[i * 9u + 26u + c * 3u]) * 3u + b[i + 6u] + i * 57u + c * 71u) + x * 131u));
        for (uint x = 0; x < 3u; x++) l[i].tag[x] = (((uint(a[i * 13u + 46u + c * 7u]) * 7u + b[i * 2u + 6u] + i * 83u + c * 97u) + x * 173u));
    }
    uint p = (b[8u + c * 3u] >> 3) % 3u;
    uint q = (uint(a[16u + c * 5u]) >> 1) % 6u;
    l[p].m0.m0[q] = ((b[11u + c] + uint(a[36u]) * 19u + 5666u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 3u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[13u + c])) % 6u;
    l[p2].m0.m0[q2] = ((uint(a[66u + c * 9u]) * 23u + b[6u + c * 2u] + 9462u));
    uint p3 = (uint(s[106u]) + uint(l[p2].m0.m0[q2])) % 3u;
    uint q3 = (b[26u + c] >> 5) % 6u;
    l[p3].m0.m0[q3] = ((uint(a[96u]) * 29u + 3318u + c * 313u));
    l[p].tag[q % 3u] = ((b[21u] + 706u));
    uint h = 2166062191u ^ (c * 16777619u);
    uint g = 18339u + c * 31u;
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 6u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 143u + v + j * 3u; }
        for (uint x = 0; x < 2u; x++) { uint v = uint(l[i].m0.t[x]); h = h * 33u ^ v; g = ((g << 7) | (g >> 25)) + v; }
        for (uint x = 0; x < 3u; x++) { uint v = uint(l[i].tag[x]); h = ((h << 3) | (h >> 29)) ^ v; g = g * 17u + v + x; }
    }
    o[0] = h; o[1] = g;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O07 l[6];
    for (uint i = 0; i < 6u; i++) {
        for (uint j = 0; j < 4u; j++) l[i].m0.m0[j] = ushort((uint(a[(i * 7u + j * 3u + 7u + c * 11u) & 127u]) * 12u + b[(i + j + 7u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = ((uint(a[i * 9u + 27u + c * 3u]) * 3u + b[i + 7u] + i * 57u + c * 71u));
        l[i].tag = ((uint(a[i * 13u + 47u + c * 7u]) * 7u + b[i * 2u + 7u] + i * 83u + c * 97u));
    }
    uint p = (b[9u + c * 3u] >> 4) % 6u;
    uint q = (uint(a[17u + c * 5u]) >> 1) % 4u;
    l[p].m0.m0[q] = ushort((b[12u + c] + uint(a[37u]) * 19u + 5777u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 6u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[14u + c])) % 4u;
    l[p2].m0.m0[q2] = ushort((uint(a[67u + c * 9u]) * 23u + b[7u + c * 2u] + 9539u));
    uint p3 = (uint(s[107u]) + uint(l[p2].m0.m0[q2])) % 6u;
    uint q3 = (b[20u + c] >> 5) % 4u;
    l[p3].m0.m0[q3] = ushort((uint(a[97u]) * 29u + 3371u + c * 313u));
    l[p].tag = ((b[22u + c] + 721u));
    uint h = 2166049846u ^ (c * 16777619u);
    uint g = 19338u + c * 31u;
    for (uint i = 0; i < 6u; i++) {
        for (uint j = 0; j < 4u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 145u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O08 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 5u; j++) l[i].m0.m0[j] = ((uint(a[(i * 7u + j * 3u + 8u + c * 11u) & 127u]) * 13u + b[(i + j + 8u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = ushort((uint(a[i * 9u + 28u + c * 3u]) * 3u + b[i + 8u] + i * 57u + c * 71u));
        l[i].m0.u = uchar((uint(a[i * 9u + 35u + c * 3u]) * 3u + b[i + 9u] + i * 88u + c * 71u));
        l[i].tag = uchar((uint(a[i * 13u + 48u + c * 7u]) * 7u + b[i * 2u + 8u] + i * 83u + c * 97u));
        l[i].w = ushort((uint(a[i * 13u + 59u + c * 7u]) * 7u + b[i * 2u + 11u] + i * 124u + c * 97u));
    }
    uint p = (b[10u + c * 3u] >> 5) % 4u;
    uint q = (uint(a[18u + c * 5u]) >> 1) % 5u;
    l[p].m0.m0[q] = ((b[13u + c] + uint(a[38u]) * 19u + 5888u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 4u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[15u + c])) % 5u;
    l[p2].m0.m0[q2] = ((uint(a[68u + c * 9u]) * 23u + b[8u + c * 2u] + 9616u));
    uint p3 = (uint(s[108u]) + uint(l[p2].m0.m0[q2])) % 4u;
    uint q3 = (b[21u + c] >> 5) % 5u;
    l[p3].m0.m0[q3] = ((uint(a[98u]) * 29u + 3424u + c * 313u));
    l[p].tag = uchar((b[23u + c] + 724u));
    uint h = 2166037501u ^ (c * 16777619u);
    uint g = 20337u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 5u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 147u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].m0.u); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
        { uint v = uint(l[i].w); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O09 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 4u; j++) l[i].m0.m0[j] = float(((uint(a[(i * 7u + j * 3u + 9u + c * 11u) & 127u]) * 14u + b[(i + j + 9u) & 31u] + i * 101u + j * 13u + c * 1000u)) & 511u);
        l[i].m0.t = float(((uint(a[i * 9u + 29u + c * 3u]) * 3u + b[i + 9u] + i * 57u + c * 71u)) & 511u);
        l[i].tag = float(((uint(a[i * 13u + 49u + c * 7u]) * 7u + b[i * 2u + 9u] + i * 83u + c * 97u)) & 511u);
    }
    uint p = (b[2u + c * 3u] >> 6) % 4u;
    uint q = (uint(a[19u + c * 5u]) >> 1) % 4u;
    l[p].m0.m0[q] = float(((b[14u + c] + uint(a[39u]) * 19u + 5999u)) & 511u);
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 4u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[16u + c])) % 4u;
    l[p2].m0.m0[q2] = float(((uint(a[69u + c * 9u]) * 23u + b[9u + c * 2u] + 9693u)) & 511u);
    uint p3 = (uint(s[109u]) + uint(l[p2].m0.m0[q2])) % 4u;
    uint q3 = (b[22u + c] >> 5) % 4u;
    l[p3].m0.m0[q3] = float(((uint(a[99u]) * 29u + 3477u + c * 313u)) & 511u);
    l[p].tag = float(((b[15u + c] + 727u)) & 511u);
    uint h = 2166025156u ^ (c * 16777619u);
    uint g = 21336u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 4u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 149u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O10 l[5];
    for (uint i = 0; i < 5u; i++) {
        for (uint j = 0; j < 5u; j++) l[i].m0.m0[j] = short(int(((uint(a[(i * 7u + j * 3u + 10u + c * 11u) & 127u]) * 15u + b[(i + j + 10u) & 31u] + i * 101u + j * 13u + c * 1000u)) & 1023u) - 400);
        l[i].m0.t = short(int(((uint(a[i * 9u + 30u + c * 3u]) * 3u + b[i + 10u] + i * 57u + c * 71u)) & 1023u) - 400);
        l[i].tag = short(int(((uint(a[i * 13u + 50u + c * 7u]) * 7u + b[i * 2u + 10u] + i * 83u + c * 97u)) & 1023u) - 400);
        l[i].z = (int(((uint(a[i * 13u + 61u + c * 7u]) * 7u + b[i * 2u + 13u] + i * 124u + c * 97u)) & 2047u) - 700);
    }
    uint p = (b[3u + c * 3u] >> 2) % 5u;
    uint q = (uint(a[20u + c * 5u]) >> 1) % 5u;
    l[p].m0.m0[q] = short(int(((b[15u + c] + uint(a[40u]) * 19u + 6110u)) & 1023u) - 400);
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 5u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[17u + c])) % 5u;
    l[p2].m0.m0[q2] = short(int(((uint(a[70u + c * 9u]) * 23u + b[10u + c * 2u] + 9770u)) & 1023u) - 400);
    uint p3 = (uint(s[110u]) + uint(l[p2].m0.m0[q2])) % 5u;
    uint q3 = (b[23u + c] >> 5) % 5u;
    l[p3].m0.m0[q3] = short(int(((uint(a[100u]) * 29u + 3530u + c * 313u)) & 1023u) - 400);
    l[p].tag = short(int(((b[16u + c] + 730u)) & 1023u) - 400);
    uint h = 2166012811u ^ (c * 16777619u);
    uint g = 22335u + c * 31u;
    for (uint i = 0; i < 5u; i++) {
        for (uint j = 0; j < 5u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 151u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
        { uint v = uint(l[i].z); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O11 l[3];
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 8u; j++) l[i].m0.m0[j] = ((uint(a[(i * 7u + j * 3u + 11u + c * 11u) & 127u]) * 16u + b[(i + j + 11u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = ((uint(a[i * 9u + 31u + c * 3u]) * 3u + b[i + 11u] + i * 57u + c * 71u));
        l[i].tag = ((uint(a[i * 13u + 51u + c * 7u]) * 7u + b[i * 2u + 11u] + i * 83u + c * 97u));
    }
    uint p = (b[4u + c * 3u] >> 3) % 3u;
    uint q = (uint(a[21u + c * 5u]) >> 1) % 8u;
    l[p].m0.m0[q] = ((b[5u + c] + uint(a[41u]) * 19u + 6221u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 3u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[18u + c])) % 8u;
    l[p2].m0.m0[q2] = ((uint(a[71u + c * 9u]) * 23u + b[11u + c * 2u] + 9847u));
    uint p3 = (uint(s[111u]) + uint(l[p2].m0.m0[q2])) % 3u;
    uint q3 = (b[24u + c] >> 5) % 8u;
    l[p3].m0.m0[q3] = ((uint(a[101u]) * 29u + 3583u + c * 313u));
    l[p].tag = ((b[17u + c] + 733u));
    uint h = 2166000466u ^ (c * 16777619u);
    uint g = 23334u + c * 31u;
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 8u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 153u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O12 l[6];
    for (uint i = 0; i < 6u; i++) {
        for (uint j = 0; j < 4u; j++) l[i].m0.m0[j] = uchar((uint(a[(i * 7u + j * 3u + 12u + c * 11u) & 127u]) * 17u + b[(i + j + 12u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].tag = ((uint(a[i * 13u + 52u + c * 7u]) * 7u + b[i * 2u + 12u] + i * 83u + c * 97u));
    }
    uint p = (b[5u + c * 3u] >> 4) % 6u;
    uint q = (uint(a[22u + c * 5u]) >> 1) % 4u;
    l[p].m0.m0[q] = uchar((b[6u + c] + uint(a[42u]) * 19u + 6332u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 6u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[19u + c])) % 4u;
    l[p2].m0.m0[q2] = uchar((uint(a[72u + c * 9u]) * 23u + b[12u + c * 2u] + 9924u));
    uint p3 = (uint(s[112u]) + uint(l[p2].m0.m0[q2])) % 6u;
    uint q3 = (b[25u + c] >> 5) % 4u;
    l[p3].m0.m0[q3] = uchar((uint(a[102u]) * 29u + 3636u + c * 313u));
    l[p].tag = ((b[18u + c] + 736u));
    uint h = 2165988121u ^ (c * 16777619u);
    uint g = 24333u + c * 31u;
    for (uint i = 0; i < 6u; i++) {
        for (uint j = 0; j < 4u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 155u + v + j * 3u; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O13 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 3u; j++) l[i].m0.m0[j] = (ulong((uint(a[(i * 7u + j * 3u + 13u + c * 11u) & 127u]) * 18u + b[(i + j + 13u) & 31u] + i * 101u + j * 13u + c * 1000u)) * 1000003ul + 17ul);
        l[i].m0.t = (ulong((uint(a[i * 9u + 33u + c * 3u]) * 3u + b[i + 13u] + i * 57u + c * 71u)) * 1000003ul + 17ul);
        l[i].tag = (ulong((uint(a[i * 13u + 53u + c * 7u]) * 7u + b[i * 2u + 13u] + i * 83u + c * 97u)) * 1000003ul + 17ul);
    }
    uint p = (b[6u + c * 3u] >> 5) % 4u;
    uint q = (uint(a[23u + c * 5u]) >> 1) % 3u;
    l[p].m0.m0[q] = (ulong((b[7u + c] + uint(a[43u]) * 19u + 6443u)) * 1000003ul + 17ul);
    uint p2 = ((uint(l[p].m0.m0[q]) ^ uint((l[p].m0.m0[q]) >> 32)) >> 3) % 4u;
    uint q2 = ((uint(l[p2].m0.m0[0]) ^ uint((l[p2].m0.m0[0]) >> 32)) + c + uint(s[20u + c])) % 3u;
    l[p2].m0.m0[q2] = (ulong((uint(a[73u + c * 9u]) * 23u + b[0u + c * 2u] + 10001u)) * 1000003ul + 17ul);
    uint p3 = (uint(s[113u]) + (uint(l[p2].m0.m0[q2]) ^ uint((l[p2].m0.m0[q2]) >> 32))) % 4u;
    uint q3 = (b[26u + c] >> 5) % 3u;
    l[p3].m0.m0[q3] = (ulong((uint(a[103u]) * 29u + 3689u + c * 313u)) * 1000003ul + 17ul);
    l[p].tag = (ulong((b[19u + c] + 739u)) * 1000003ul + 17ul);
    uint h = 2165975776u ^ (c * 16777619u);
    uint g = 25332u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 3u; j++) { uint v = (uint(l[i].m0.m0[j]) ^ uint((l[i].m0.m0[j]) >> 32)); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 157u + v + j * 3u; }
        { uint v = (uint(l[i].m0.t) ^ uint((l[i].m0.t) >> 32)); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = (uint(l[i].tag) ^ uint((l[i].tag) >> 32)); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O14 l[4];
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 3u; j++) l[i].m0.m0[j] = (long(((uint(a[(i * 7u + j * 3u + 14u + c * 11u) & 127u]) * 19u + b[(i + j + 14u) & 31u] + i * 101u + j * 13u + c * 1000u)) & 4095u) - 1000L);
        l[i].m0.t = (long(((uint(a[i * 9u + 34u + c * 3u]) * 3u + b[i + 14u] + i * 57u + c * 71u)) & 4095u) - 1000L);
        l[i].tag = (long(((uint(a[i * 13u + 54u + c * 7u]) * 7u + b[i * 2u + 14u] + i * 83u + c * 97u)) & 4095u) - 1000L);
    }
    uint p = (b[7u + c * 3u] >> 6) % 4u;
    uint q = (uint(a[24u + c * 5u]) >> 1) % 3u;
    l[p].m0.m0[q] = (long(((b[8u + c] + uint(a[44u]) * 19u + 6554u)) & 4095u) - 1000L);
    uint p2 = ((uint(l[p].m0.m0[q]) ^ uint(ulong(l[p].m0.m0[q]) >> 32)) >> 3) % 4u;
    uint q2 = ((uint(l[p2].m0.m0[0]) ^ uint(ulong(l[p2].m0.m0[0]) >> 32)) + c + uint(s[21u + c])) % 3u;
    l[p2].m0.m0[q2] = (long(((uint(a[74u + c * 9u]) * 23u + b[1u + c * 2u] + 10078u)) & 4095u) - 1000L);
    uint p3 = (uint(s[114u]) + (uint(l[p2].m0.m0[q2]) ^ uint(ulong(l[p2].m0.m0[q2]) >> 32))) % 4u;
    uint q3 = (b[20u + c] >> 5) % 3u;
    l[p3].m0.m0[q3] = (long(((uint(a[104u]) * 29u + 3742u + c * 313u)) & 4095u) - 1000L);
    l[p].tag = (long(((b[20u + c] + 742u)) & 4095u) - 1000L);
    uint h = 2165963431u ^ (c * 16777619u);
    uint g = 26331u + c * 31u;
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j < 3u; j++) { uint v = (uint(l[i].m0.m0[j]) ^ uint(ulong(l[i].m0.m0[j]) >> 32)); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 159u + v + j * 3u; }
        { uint v = (uint(l[i].m0.t) ^ uint(ulong(l[i].m0.t) >> 32)); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = (uint(l[i].tag) ^ uint(ulong(l[i].tag) >> 32)); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O15 l[5];
    for (uint i = 0; i < 5u; i++) {
        for (uint j = 0; j < 4u; j++) l[i].m0.m0[j] = ((uint(a[(i * 7u + j * 3u + 15u + c * 11u) & 127u]) * 20u + b[(i + j + 15u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = ((uint(a[i * 9u + 35u + c * 3u]) * 3u + b[i + 15u] + i * 57u + c * 71u));
        l[i].mid = ((uint(a[i * 13u + 55u + c * 7u]) * 7u + b[i * 2u + 15u] + i * 83u + c * 97u));
        for (uint x = 0; x < 2u; x++) l[i].tail[x] = (((uint(a[i * 13u + 66u + c * 7u]) * 7u + b[i * 2u + 18u] + i * 124u + c * 97u) + x * 173u));
    }
    uint p = (b[8u + c * 3u] >> 2) % 5u;
    uint q = (uint(a[25u + c * 5u]) >> 1) % 4u;
    l[p].m0.m0[q] = ((b[9u + c] + uint(a[45u]) * 19u + 6665u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 5u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[22u + c])) % 4u;
    l[p2].m0.m0[q2] = ((uint(a[75u + c * 9u]) * 23u + b[2u + c * 2u] + 10155u));
    uint p3 = (uint(s[115u]) + uint(l[p2].m0.m0[q2])) % 5u;
    uint q3 = (b[21u + c] >> 5) % 4u;
    l[p3].m0.m0[q3] = ((uint(a[105u]) * 29u + 3795u + c * 313u));
    l[p].mid = ((b[21u + c] + 745u));
    uint h = 2165951086u ^ (c * 16777619u);
    uint g = 27330u + c * 31u;
    for (uint i = 0; i < 5u; i++) {
        for (uint j = 0; j < 4u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 161u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].mid); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
        for (uint x = 0; x < 2u; x++) { uint v = uint(l[i].tail[x]); h = ((h << 3) | (h >> 29)) ^ v; g = g * 17u + v + x; }
    }
    o[0] = h; o[1] = g;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    O16 l[3];
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 7u; j++) l[i].m0.m0[j] = ushort((uint(a[(i * 7u + j * 3u + 16u + c * 11u) & 127u]) * 21u + b[(i + j + 16u) & 31u] + i * 101u + j * 13u + c * 1000u));
        l[i].m0.t = uchar((uint(a[i * 9u + 36u + c * 3u]) * 3u + b[i + 16u] + i * 57u + c * 71u));
        l[i].tag = ((uint(a[i * 13u + 56u + c * 7u]) * 7u + b[i * 2u + 16u] + i * 83u + c * 97u));
    }
    uint p = (b[9u + c * 3u] >> 3) % 3u;
    uint q = (uint(a[26u + c * 5u]) >> 1) % 7u;
    l[p].m0.m0[q] = ushort((b[10u + c] + uint(a[46u]) * 19u + 6776u));
    uint p2 = (uint(l[p].m0.m0[q]) >> 3) % 3u;
    uint q2 = (uint(l[p2].m0.m0[0]) + c + uint(s[23u + c])) % 7u;
    l[p2].m0.m0[q2] = ushort((uint(a[76u + c * 9u]) * 23u + b[3u + c * 2u] + 10232u));
    uint p3 = (uint(s[116u]) + uint(l[p2].m0.m0[q2])) % 3u;
    uint q3 = (b[22u + c] >> 5) % 7u;
    l[p3].m0.m0[q3] = ushort((uint(a[106u]) * 29u + 3848u + c * 313u));
    l[p].tag = ((b[22u + c] + 748u));
    uint h = 2165938741u ^ (c * 16777619u);
    uint g = 28329u + c * 31u;
    for (uint i = 0; i < 3u; i++) {
        for (uint j = 0; j < 7u; j++) { uint v = uint(l[i].m0.m0[j]); h = ((h << 5) | (h >> 27)) ^ (v + i * 7u + j); g = g * 163u + v + j * 3u; }
        { uint v = uint(l[i].m0.t); h = h * 33u ^ (v + i); g = ((g << 7) | (g >> 25)) + v; }
        { uint v = uint(l[i].tag); h = ((h << 3) | (h >> 29)) ^ (v + i * 3u); g = g * 17u + v; }
    }
    o[0] = h; o[1] = g;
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

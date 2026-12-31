// my5buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{3735847u,334376499u},{3737643u,319792749u},{3736028u,279391200u},{3737954u,320699032u}}},
{"q02",{{9579108u,2781228946u},{9581941u,2772682199u},{9580688u,2773747302u},{9583783u,2774291693u}}},
{"q03",{{16666372u,2749858008u},{16667801u,2725286165u},{16669294u,2767365422u},{16670851u,2792825219u}}},
{"q04",{{18594556u,576030646u},{18595173u,1487868833u},{18596570u,335759904u},{18595663u,1149309931u}}},
{"q05",{{29327696u,690977276u},{29329805u,777853945u},{29329295u,778644027u},{29331656u,776958860u}}},
{"q06",{{4284324396u,2607614048u},{1991114608u,2150881729u},{2787572928u,2043003812u},{431412924u,3337636918u}}},
{"q07",{{42007083u,132517384u},{42006310u,134086492u},{42008777u,132158564u},{42007808u,133731192u}}},
{"q08",{{57622139u,3228882143u},{57624239u,3281040040u},{57623501u,3286009135u},{57625823u,3277135286u}}},
{"q09",{{62658231u,224067053u},{62659240u,326352202u},{62658021u,268655075u},{62657134u,384352872u}}},
{"q10",{{7680110u,1789197916u},{7678807u,1953582576u},{7681164u,1791190652u},{7683605u,1805405260u}}},
{"q11",{{3597000478u,3151307932u},{1724309835u,3410400343u},{3465778845u,3973193200u},{585089400u,790678338u}}},
{"q12",{{104984325u,1209511268u},{104986458u,1308939948u},{104981823u,3359007829u},{104983797u,563326213u}}},
{"q13",{{111179727u,2951782788u},{111182863u,1091449751u},{111180935u,3359883801u},{111183547u,1764772595u}}},
{"q14",{{11727851u,41725034u},{11729269u,47121771u},{11730289u,45567838u},{11727873u,54237025u}}},
{"q15",{{22502783u,4266370690u},{22505216u,3942229155u},{22507737u,3594403108u},{22510382u,3527372877u}}},
{"q16",{{1807616503u,917445443u},{2040220720u,1291141601u},{3509657046u,687832418u},{880004339u,494890185u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S01 { ulong g; uint x; ushort y; uint arr[5]; };
struct S02 { uint x; ulong g; ushort y; uint arr[6]; };
struct S03 { ushort y; uint x; ulong g; ushort arr[7]; };
struct S04 { ulong g; ushort y; uint x; uchar arr[8]; };
struct S05 { uint x; ushort y; ulong g; int arr[5]; };
struct S06 { ushort y; ulong g; uint x; ulong arr[4]; };
struct S07 { ulong g; uint x; uint z; ushort y; uint arr[4]; };
struct S08 { uint x; ushort y; ushort w; ulong g; ushort arr[6]; };
struct S09 { ushort y; ulong g; ushort w; uint x; uchar arr[7]; };
struct S10 { ulong g; ulong h; uint x; ushort y; int arr[6]; };
struct S11 { uint x; ulong g; uint z; ushort y; ulong arr[5]; };
struct S12 { ushort y; uint x; ushort w; ulong g; uint arr[7]; };
struct S13 { ulong g; ushort y; ushort w; uint x; ushort arr[8]; };
struct S14 { uint x; uint z; ulong g; ushort y; uchar arr[6]; };
struct S15 { ushort y; ushort w; ulong g; uint x; int arr[7]; };
struct S16 { ulong g; uint x; ushort y; ushort w; ulong arr[6]; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S01 v;
    v.g = ulong(b[3]) * 1137ul + ulong(a[6]) + ulong(c);
    v.x = b[4] + uint(a[7]) * 4u + c;
    v.y = ushort(b[5] + uint(a[8]) * 6u + c * 2u);
    for (uint i = 0; i < 5u; i++) {
        v.arr[i] = b[8 + i] + uint(a[13 + i * 3u]) * 8u + c * 12u + i * 114u;
    }
    thread uint *p = v.arr;
    uint idx = (c * 2u + 1u) % 5u;
    p[idx] = p[idx] + 623u + c * 42u;
    thread const uint *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 5u; i++) { uint e = uint(q[i]); acc += e * (i + 3u); acc2 ^= e + i * 54u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.g) ^ uint(v.g >> 32) + v.x + uint(v.y));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 4u;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S02 v;
    v.x = b[6] + uint(a[12]) * 5u + c;
    v.g = ulong(b[7]) * 1274ul + ulong(a[13]) + ulong(c);
    v.y = ushort(b[8] + uint(a[14]) * 7u + c * 3u);
    for (uint i = 0; i < 6u; i++) {
        v.arr[i] = b[11 + i] + uint(a[16 + i * 3u]) * 9u + c * 13u + i * 127u;
    }
    thread uint *p = v.arr;
    uint idx = (c * 3u + 2u) % 6u;
    p[idx] = p[idx] + 646u + c * 43u;
    thread const uint *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 6u; i++) { uint e = uint(q[i]); acc += e * (i + 4u); acc2 ^= e + i * 55u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (v.x + uint(v.g) ^ uint(v.g >> 32) + uint(v.y));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 5u;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S03 v;
    v.y = ushort(b[9] + uint(a[18]) * 8u + c * 4u);
    v.x = b[10] + uint(a[19]) * 6u + c;
    v.g = ulong(b[11]) * 1411ul + ulong(a[20]) + ulong(c);
    for (uint i = 0; i < 7u; i++) {
        v.arr[i] = ushort(b[14 + i] + uint(a[19 + i * 3u]) * 10u + c * 14u + i * 140u);
    }
    thread ushort *p = v.arr;
    uint idx = (c * 1u + 3u) % 7u;
    p[idx] = ushort(uint(p[idx]) + 351u + c * 32u);
    thread const ushort *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 7u; i++) { uint e = uint(q[i]); acc += e * (i + 5u); acc2 ^= e + i * 56u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.y) + v.x + uint(v.g) ^ uint(v.g >> 32));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 6u;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S04 v;
    v.g = ulong(b[12]) * 1548ul + ulong(a[24]) + ulong(c);
    v.y = ushort(b[13] + uint(a[25]) * 9u + c * 5u);
    v.x = b[14] + uint(a[26]) * 7u + c;
    for (uint i = 0; i < 8u; i++) {
        v.arr[i] = uchar(b[17 + i] + uint(a[22 + i * 3u]) * 11u + c * 15u + i * 153u);
    }
    thread uchar *p = v.arr;
    uint idx = (c * 2u + 4u) % 8u;
    p[idx] = uchar(uint(p[idx]) + 368u + c * 33u);
    thread const uchar *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 8u; i++) { uint e = uint(q[i]); acc += e * (i + 2u); acc2 ^= e + i * 57u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.g) ^ uint(v.g >> 32) + uint(v.y) + v.x);
    o[1] = acc2 ^ acc + uint(s[0]) + c * 7u;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S05 v;
    v.x = b[15] + uint(a[30]) * 8u + c;
    v.y = ushort(b[16] + uint(a[31]) * 10u + c * 6u);
    v.g = ulong(b[17]) * 1685ul + ulong(a[32]) + ulong(c);
    for (uint i = 0; i < 5u; i++) {
        v.arr[i] = int(b[20 + i] + uint(a[25 + i * 3u]) * 12u + c * 16u + i * 166u);
    }
    thread int *p = v.arr;
    uint idx = (c * 3u + 0u) % 5u;
    p[idx] = p[idx] + int(495u + c * 36u);
    thread const int *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 5u; i++) { uint e = uint(q[i]); acc += e * (i + 3u); acc2 ^= e + i * 58u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (v.x + uint(v.y) + uint(v.g) ^ uint(v.g >> 32));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 8u;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S06 v;
    v.y = ushort(b[18] + uint(a[36]) * 11u + c * 7u);
    v.g = ulong(b[19]) * 1822ul + ulong(a[37]) + ulong(c);
    v.x = b[20] + uint(a[38]) * 9u + c;
    for (uint i = 0; i < 4u; i++) {
        v.arr[i] = ulong(b[23 + i] + uint(a[28 + i * 3u]) * 13u + c * 17u + i * 179u) * 1047517ul + ulong(i + 1u);
    }
    thread ulong *p = v.arr;
    uint idx = (c * 1u + 2u) % 4u;
    p[idx] = p[idx] + ulong(5606u + c * 43u) * 1000003ul;
    thread const ulong *q = v.arr;
    ulong acc = 0ul; uint acc2 = 0u;
    for (uint i = 0; i < 4u; i++) { ulong e = *(q + i); acc += e * ulong(i + 4u); acc2 ^= uint(e) + uint(e >> 32) + i * 59u; }
    o[0] = uint(acc) ^ uint(acc >> 32) + (uint(v.y) + uint(v.g) ^ uint(v.g >> 32) + v.x);
    o[1] = acc2 ^ uint(acc >> 17) + uint(s[0]) + c * 9u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S07 v;
    v.g = ulong(b[21]) * 1959ul + ulong(a[42]) + ulong(c);
    v.x = b[22] + uint(a[43]) * 10u + c;
    v.z = b[23] + uint(a[44]) * 10u + c;
    v.y = ushort(b[24] + uint(a[45]) * 12u + c * 8u);
    for (uint i = 0; i < 4u; i++) {
        v.arr[i] = b[26 + i] + uint(a[31 + i * 3u]) * 14u + c * 18u + i * 192u;
    }
    thread uint *p = v.arr;
    uint idx = (c * 2u + 3u) % 4u;
    p[idx] = p[idx] + 761u + c * 48u;
    thread const uint *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 4u; i++) { uint e = uint(q[i]); acc += e * (i + 5u); acc2 ^= e + i * 60u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.g) ^ uint(v.g >> 32) + v.x + v.z + uint(v.y));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 10u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S08 v;
    v.x = b[24] + uint(a[48]) * 11u + c;
    v.y = ushort(b[25] + uint(a[49]) * 13u + c * 9u);
    v.w = ushort(b[26] + uint(a[50]) * 13u + c * 9u);
    v.g = ulong(b[27]) * 2096ul + ulong(a[51]) + ulong(c);
    for (uint i = 0; i < 6u; i++) {
        v.arr[i] = ushort(b[29 + i] + uint(a[34 + i * 3u]) * 15u + c * 19u + i * 205u);
    }
    thread ushort *p = v.arr;
    uint idx = (c * 3u + 2u) % 6u;
    p[idx] = ushort(uint(p[idx]) + 436u + c * 37u);
    thread const ushort *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 6u; i++) { uint e = uint(q[i]); acc += e * (i + 2u); acc2 ^= e + i * 61u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (v.x + uint(v.y) + uint(v.w) + uint(v.g) ^ uint(v.g >> 32));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 11u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S09 v;
    v.y = ushort(b[27] + uint(a[54]) * 14u + c * 10u);
    v.g = ulong(b[28]) * 2233ul + ulong(a[55]) + ulong(c);
    v.w = ushort(b[29] + uint(a[56]) * 14u + c * 10u);
    v.x = b[30] + uint(a[57]) * 12u + c;
    for (uint i = 0; i < 7u; i++) {
        v.arr[i] = uchar(b[32 + i] + uint(a[37 + i * 3u]) * 16u + c * 20u + i * 218u);
    }
    thread uchar *p = v.arr;
    uint idx = (c * 1u + 2u) % 7u;
    p[idx] = uchar(uint(p[idx]) + 453u + c * 38u);
    thread const uchar *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 7u; i++) { uint e = uint(q[i]); acc += e * (i + 3u); acc2 ^= e + i * 62u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.y) + uint(v.g) ^ uint(v.g >> 32) + uint(v.w) + v.x);
    o[1] = acc2 ^ acc + uint(s[0]) + c * 12u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S10 v;
    v.g = ulong(b[30]) * 2370ul + ulong(a[60]) + ulong(c);
    v.h = ulong(b[31]) * 2370ul + ulong(a[61]) + ulong(c);
    v.x = b[32] + uint(a[62]) * 13u + c;
    v.y = ushort(b[33] + uint(a[63]) * 15u + c * 11u);
    for (uint i = 0; i < 6u; i++) {
        v.arr[i] = int(b[35 + i] + uint(a[40 + i * 3u]) * 17u + c * 21u + i * 231u);
    }
    thread int *p = v.arr;
    uint idx = (c * 2u + 4u) % 6u;
    p[idx] = p[idx] + int(590u + c * 41u);
    thread const int *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 6u; i++) { uint e = uint(q[i]); acc += e * (i + 4u); acc2 ^= e + i * 63u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.g) ^ uint(v.g >> 32) + uint(v.h) ^ uint(v.h >> 32) + v.x + uint(v.y));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 13u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S11 v;
    v.x = b[33] + uint(a[66]) * 14u + c;
    v.g = ulong(b[34]) * 2507ul + ulong(a[67]) + ulong(c);
    v.z = b[35] + uint(a[68]) * 14u + c;
    v.y = ushort(b[36] + uint(a[69]) * 16u + c * 12u);
    for (uint i = 0; i < 5u; i++) {
        v.arr[i] = ulong(b[38 + i] + uint(a[43 + i * 3u]) * 18u + c * 22u + i * 244u) * 1087112ul + ulong(i + 1u);
    }
    thread ulong *p = v.arr;
    uint idx = (c * 3u + 1u) % 5u;
    p[idx] = p[idx] + ulong(6111u + c * 48u) * 1000003ul;
    thread const ulong *q = v.arr;
    ulong acc = 0ul; uint acc2 = 0u;
    for (uint i = 0; i < 5u; i++) { ulong e = *(q + i); acc += e * ulong(i + 5u); acc2 ^= uint(e) + uint(e >> 32) + i * 64u; }
    o[0] = uint(acc) ^ uint(acc >> 32) + (v.x + uint(v.g) ^ uint(v.g >> 32) + v.z + uint(v.y));
    o[1] = acc2 ^ uint(acc >> 17) + uint(s[0]) + c * 14u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S12 v;
    v.y = ushort(b[36] + uint(a[72]) * 17u + c * 13u);
    v.x = b[37] + uint(a[73]) * 15u + c;
    v.w = ushort(b[38] + uint(a[74]) * 17u + c * 13u);
    v.g = ulong(b[39]) * 2644ul + ulong(a[75]) + ulong(c);
    for (uint i = 0; i < 7u; i++) {
        v.arr[i] = b[41 + i] + uint(a[46 + i * 3u]) * 19u + c * 23u + i * 257u;
    }
    thread uint *p = v.arr;
    uint idx = (c * 1u + 5u) % 7u;
    p[idx] = p[idx] + 876u + c * 53u;
    thread const uint *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 7u; i++) { uint e = uint(q[i]); acc += e * (i + 2u); acc2 ^= e + i * 65u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.y) + v.x + uint(v.w) + uint(v.g) ^ uint(v.g >> 32));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 15u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S13 v;
    v.g = ulong(b[39]) * 2781ul + ulong(a[78]) + ulong(c);
    v.y = ushort(b[40] + uint(a[79]) * 18u + c * 14u);
    v.w = ushort(b[41] + uint(a[80]) * 18u + c * 14u);
    v.x = b[42] + uint(a[81]) * 16u + c;
    for (uint i = 0; i < 8u; i++) {
        v.arr[i] = ushort(b[44 + i] + uint(a[49 + i * 3u]) * 20u + c * 24u + i * 270u);
    }
    thread ushort *p = v.arr;
    uint idx = (c * 2u + 5u) % 8u;
    p[idx] = ushort(uint(p[idx]) + 521u + c * 42u);
    thread const ushort *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 8u; i++) { uint e = uint(q[i]); acc += e * (i + 3u); acc2 ^= e + i * 66u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.g) ^ uint(v.g >> 32) + uint(v.y) + uint(v.w) + v.x);
    o[1] = acc2 ^ acc + uint(s[0]) + c * 16u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S14 v;
    v.x = b[2] + uint(a[4]) * 17u + c;
    v.z = b[3] + uint(a[5]) * 17u + c;
    v.g = ulong(b[4]) * 2918ul + ulong(a[6]) + ulong(c);
    v.y = ushort(b[5] + uint(a[7]) * 19u + c * 15u);
    for (uint i = 0; i < 6u; i++) {
        v.arr[i] = uchar(b[7 + i] + uint(a[12 + i * 3u]) * 21u + c * 25u + i * 283u);
    }
    thread uchar *p = v.arr;
    uint idx = (c * 3u + 2u) % 6u;
    p[idx] = uchar(uint(p[idx]) + 538u + c * 43u);
    thread const uchar *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 6u; i++) { uint e = uint(q[i]); acc += e * (i + 4u); acc2 ^= e + i * 67u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (v.x + v.z + uint(v.g) ^ uint(v.g >> 32) + uint(v.y));
    o[1] = acc2 ^ acc + uint(s[0]) + c * 17u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S15 v;
    v.y = ushort(b[5] + uint(a[10]) * 20u + c * 16u);
    v.w = ushort(b[6] + uint(a[11]) * 20u + c * 16u);
    v.g = ulong(b[7]) * 3055ul + ulong(a[12]) + ulong(c);
    v.x = b[8] + uint(a[13]) * 18u + c;
    for (uint i = 0; i < 7u; i++) {
        v.arr[i] = int(b[10 + i] + uint(a[15 + i * 3u]) * 22u + c * 26u + i * 296u);
    }
    thread int *p = v.arr;
    uint idx = (c * 1u + 1u) % 7u;
    p[idx] = p[idx] + int(685u + c * 46u);
    thread const int *q = v.arr;
    uint acc = 0u; uint acc2 = 0u;
    for (uint i = 0; i < 7u; i++) { uint e = uint(q[i]); acc += e * (i + 5u); acc2 ^= e + i * 68u; acc2 = (acc2 << 3) | (acc2 >> 29); }
    o[0] = acc + (uint(v.y) + uint(v.w) + uint(v.g) ^ uint(v.g >> 32) + v.x);
    o[1] = acc2 ^ acc + uint(s[0]) + c * 18u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S16 v;
    v.g = ulong(b[8]) * 3192ul + ulong(a[16]) + ulong(c);
    v.x = b[9] + uint(a[17]) * 19u + c;
    v.y = ushort(b[10] + uint(a[18]) * 21u + c * 17u);
    v.w = ushort(b[11] + uint(a[19]) * 21u + c * 17u);
    for (uint i = 0; i < 6u; i++) {
        v.arr[i] = ulong(b[13 + i] + uint(a[18 + i * 3u]) * 23u + c * 27u + i * 309u) * 1126707ul + ulong(i + 1u);
    }
    thread ulong *p = v.arr;
    uint idx = (c * 2u + 4u) % 6u;
    p[idx] = p[idx] + ulong(6616u + c * 53u) * 1000003ul;
    thread const ulong *q = v.arr;
    ulong acc = 0ul; uint acc2 = 0u;
    for (uint i = 0; i < 6u; i++) { ulong e = *(q + i); acc += e * ulong(i + 2u); acc2 ^= uint(e) + uint(e >> 32) + i * 69u; }
    o[0] = uint(acc) ^ uint(acc >> 32) + (uint(v.g) ^ uint(v.g >> 32) + v.x + uint(v.y) + uint(v.w));
    o[1] = acc2 ^ uint(acc >> 17) + uint(s[0]) + c * 19u;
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

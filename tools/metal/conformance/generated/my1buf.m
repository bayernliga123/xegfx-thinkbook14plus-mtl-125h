// my1buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2622248u,2631687u},{1512211u,1507333u},{402182u,394755u},{16069170u,16056321u}}},
{"q02",{{206845u,1460458874u},{69621u,1157912221u},{189536u,2014042002u},{54112u,889411733u}}},
{"q03",{{3237169u,3223920u},{12678849u,12677761u},{5343368u,5329298u},{14784921u,14783906u}}},
{"q04",{{124903415u,2919918307u},{142932701u,3205233687u},{161214755u,3524103469u},{178842331u,4044299841u}}},
{"q05",{{9770261u,9803271u},{13191881u,13233927u},{16613247u,16645639u},{3257393u,3272455u}}},
{"q06",{{193105059u,118091916u},{212042844u,1493537217u},{230982101u,788607736u},{249929486u,3440170045u}}},
{"q07",{{1779752u,1776560u},{9248286u,9300217u},{16724273u,16776994u},{7423301u,7428715u}}},
{"q08",{{251970036u,4228370378u},{53815106u,3070981005u},{112149490u,1947150162u},{170046430u,755161877u}}},
{"q09",{{5765463u,5724128u},{7408909u,7464193u},{9118091u,9145346u},{10827061u,10816547u}}},
{"q10",{{237775958u,3272551484u},{237937371u,1325727107u},{237843658u,3960131292u},{238008746u,151031843u}}},
{"q11",{{14902243u,14934814u},{2006814u,1966083u},{5888987u,5855496u},{9705239u,9699341u}}},
{"q12",{{48640u,2952989457u},{108972u,1812385499u},{171264u,705331879u},{230052u,3826140785u}}},
{"q13",{{3407872u,3421429u},{4260929u,4321029u},{5111808u,5132021u},{5964891u,6024965u}}},
{"q14",{{60256u,241693u},{254946013u,1292161035u},{94240u,389147u},{254982749u,1896288265u}}},
{"q15",{{7589325u,7566145u},{9299686u,9255252u},{11010047u,10987463u},{12654616u,12701146u}}},
{"q16",{{251024123u,3876527746u},{5211823u,4212113197u},{15004327u,4211105722u},{24986475u,251719781u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { uint f0; uint f1; uint f2; };
struct S02 { uint f0; uint f1; uint f2; uint f3; uint f4; uint f5; };
struct S03 { ushort f0; ushort f1; uint f2; uint f3; };
struct S04 { ushort f0; ushort f1; uint f2; uint f3; uint f4; uint f5; uint f6; };
struct S05 { uchar f0; uchar f1; ushort f2; uint f3; uint f4; };
struct S06 { uchar f0; uchar f1; ushort f2; uint f3; uint f4; uint f5; uint f6; uint f7; };
struct S07 { uchar f0[4]; ushort f1[2]; uint f2; };
struct S08 { uchar f0[8]; uint f1; uint f2; uint f3; uint f4; };
struct S09 { ushort f0[6]; };
struct S10 { ushort f0[12]; };
struct S11 { uint f0; uchar f1[4]; uint f2; };
struct S12 { uint f0; uchar f1[4]; uint f2; uint f3; uint f4; uint f5; };
struct S13 { int f0; short f1; short f2; int f3; };
struct S14 { int f0; short f1; short f2; uint f3; uint f4; uint f5; uint f6; };
struct S15 { char f0[4]; uint f1; uint f2; };
struct S16 { char f0[8]; uint f1; uint f2; uint f3; uint f4; };
__attribute__((noinline)) uint hA(device uchar *p, int i) { return (uint(p[0]) << 16) | (uint(p[1]) << 8) | uint(p[i]); }
__attribute__((noinline)) uint hB(device const uchar *p, uint i) { return (uint(p[0]) * 1000003u) ^ (uint(p[1]) * 1009u) ^ (uint(p[i]) * 17u); }
__attribute__((noinline)) uint hC(device uchar *p, int i) { return uint(p[1]) * 65536u + uint(p[i]) * 256u + uint(p[0]); }
__attribute__((noinline)) uint hD(device const uchar *p, uint i) { return (uint(p[i]) << 24) | (uint(p[0]) << 12) | (uint(p[1]) << 4) | i; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S01 *sp = (device S01 *)(s);
    sp->f0 = b[5 + c] + c * 1137u + uint(a[11 + c]) * 257u;
    sp->f1 = b[12 + c] + c * 1168u + uint(a[28 + c]) * 273u;
    sp->f2 = b[19 + c] + c * 1199u + uint(a[45 + c]) * 289u;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int(c & 1u));
    o[1] = hC(p + (-3), int(1u - (c & 1u))) + (uint(sp->f2) & 31u);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S02 *sp = (device S02 *)(s);
    sp->f0 = b[10 + c] + c * 1274u + uint(a[22 + c]) * 257u;
    sp->f1 = b[17 + c] + c * 1305u + uint(a[39 + c]) * 273u;
    sp->f2 = b[24 + c] + c * 1336u + uint(a[56 + c]) * 289u;
    sp->f3 = b[31 + c] + c * 1367u + uint(a[73 + c]) * 305u;
    sp->f4 = b[38 + c] + c * 1398u + uint(a[90 + c]) * 321u;
    sp->f5 = b[45 + c] + c * 1429u + uint(a[107 + c]) * 337u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), (c >> 1) & 1u);
    o[1] = hD(p - 2, 1u - (c & 1u)) + (uint(sp->f5) & 31u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S03 *sp = (device S03 *)(s);
    sp->f0 = ushort(b[15 + c] + c * 3303u + uint(a[33 + c]) * 29u);
    sp->f1 = ushort(b[22 + c] + c * 3320u + uint(a[50 + c]) * 29u);
    sp->f2 = b[29 + c] + c * 1473u + uint(a[67 + c]) * 289u;
    sp->f3 = b[36 + c] + c * 1504u + uint(a[84 + c]) * 305u;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int((c >> 1) & 1u));
    o[1] = hC(p + (-3), int((c + 1u) & 1u)) + (uint(sp->f3) & 31u);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S04 *sp = (device S04 *)(s);
    sp->f0 = ushort(b[20 + c] + c * 3404u + uint(a[44 + c]) * 29u);
    sp->f1 = ushort(b[27 + c] + c * 3421u + uint(a[61 + c]) * 29u);
    sp->f2 = b[34 + c] + c * 1610u + uint(a[78 + c]) * 289u;
    sp->f3 = b[41 + c] + c * 1641u + uint(a[95 + c]) * 305u;
    sp->f4 = b[48 + c] + c * 1672u + uint(a[112 + c]) * 321u;
    sp->f5 = b[55 + c] + c * 1703u + uint(a[129 + c]) * 337u;
    sp->f6 = b[2 + c] + c * 1734u + uint(a[146 + c]) * 353u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), uint(a[30 + c] & 1u));
    o[1] = hD(p - 2, (c + 1u) & 1u) + (uint(sp->f6) & 31u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S05 *sp = (device S05 *)(s + 4);
    sp->f0 = uchar(uint(a[55 + c]) + c * 45u + 17u);
    sp->f1 = uchar(uint(a[72 + c]) + c * 46u + 26u);
    sp->f2 = ushort(b[39 + c] + c * 3539u + uint(a[89 + c]) * 29u);
    sp->f3 = b[46 + c] + c * 1778u + uint(a[106 + c]) * 305u;
    sp->f4 = b[53 + c] + c * 1809u + uint(a[123 + c]) * 321u;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int(a[20 + c] & 1u));
    o[1] = hC(p + (-3), int(1u - (c & 1u))) + (uint(sp->f4) & 31u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S06 *sp = (device S06 *)(s);
    sp->f0 = uchar(uint(a[66 + c]) + c * 46u + 17u);
    sp->f1 = uchar(uint(a[83 + c]) + c * 47u + 26u);
    sp->f2 = ushort(b[44 + c] + c * 3640u + uint(a[100 + c]) * 29u);
    sp->f3 = b[51 + c] + c * 1915u + uint(a[117 + c]) * 305u;
    sp->f4 = b[58 + c] + c * 1946u + uint(a[134 + c]) * 321u;
    sp->f5 = b[5 + c] + c * 1977u + uint(a[151 + c]) * 337u;
    sp->f6 = b[12 + c] + c * 2008u + uint(a[168 + c]) * 353u;
    sp->f7 = b[19 + c] + c * 2039u + uint(a[185 + c]) * 369u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), b[11 + c] & 1u);
    o[1] = hD(p - 2, 1u - (c & 1u)) + (uint(sp->f7) & 31u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S07 *sp = (device S07 *)(s);
    sp->f0[0] = uchar(uint(a[77 + c]) + c * 47u + 17u);
    sp->f0[1] = uchar(uint(a[94 + c]) + c * 48u + 26u);
    sp->f0[2] = uchar(uint(a[111 + c]) + c * 49u + 35u);
    sp->f0[3] = uchar(uint(a[128 + c]) + c * 50u + 44u);
    sp->f1[0] = ushort(b[3 + c] + c * 3775u + uint(a[145 + c]) * 29u);
    sp->f1[1] = ushort(b[10 + c] + c * 3792u + uint(a[162 + c]) * 29u);
    sp->f2 = b[17 + c] + c * 2145u + uint(a[179 + c]) * 353u;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int(b[9 + c] & 1u));
    o[1] = hC(p + (-3), int((c + 1u) & 1u)) + (uint(sp->f2) & 31u);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S08 *sp = (device S08 *)(s);
    sp->f0[0] = uchar(uint(a[88 + c]) + c * 48u + 17u);
    sp->f0[1] = uchar(uint(a[105 + c]) + c * 49u + 26u);
    sp->f0[2] = uchar(uint(a[122 + c]) + c * 50u + 35u);
    sp->f0[3] = uchar(uint(a[139 + c]) + c * 51u + 44u);
    sp->f0[4] = uchar(uint(a[156 + c]) + c * 52u + 53u);
    sp->f0[5] = uchar(uint(a[173 + c]) + c * 53u + 62u);
    sp->f0[6] = uchar(uint(a[190 + c]) + c * 54u + 71u);
    sp->f0[7] = uchar(uint(a[7 + c]) + c * 55u + 80u);
    sp->f1 = b[36 + c] + c * 2344u + uint(a[24 + c]) * 385u;
    sp->f2 = b[43 + c] + c * 2375u + uint(a[41 + c]) * 401u;
    sp->f3 = b[50 + c] + c * 2406u + uint(a[58 + c]) * 417u;
    sp->f4 = b[57 + c] + c * 2437u + uint(a[75 + c]) * 433u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), c & 1u);
    o[1] = hD(p - 2, (c + 1u) & 1u) + (uint(sp->f4) & 31u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S09 *sp = (device S09 *)(s);
    sp->f0[0] = ushort(b[45 + c] + c * 3909u + uint(a[99 + c]) * 29u);
    sp->f0[1] = ushort(b[52 + c] + c * 3926u + uint(a[116 + c]) * 29u);
    sp->f0[2] = ushort(b[59 + c] + c * 3943u + uint(a[133 + c]) * 29u);
    sp->f0[3] = ushort(b[6 + c] + c * 3960u + uint(a[150 + c]) * 29u);
    sp->f0[4] = ushort(b[13 + c] + c * 3977u + uint(a[167 + c]) * 29u);
    sp->f0[5] = ushort(b[20 + c] + c * 3994u + uint(a[184 + c]) * 29u);
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int(c & 1u));
    o[1] = hC(p + (-3), int(1u - (c & 1u))) + (uint(sp->f0[5]) & 31u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S10 *sp = (device S10 *)(s + 4);
    sp->f0[0] = ushort(b[50 + c] + c * 4010u + uint(a[110 + c]) * 29u);
    sp->f0[1] = ushort(b[57 + c] + c * 4027u + uint(a[127 + c]) * 29u);
    sp->f0[2] = ushort(b[4 + c] + c * 4044u + uint(a[144 + c]) * 29u);
    sp->f0[3] = ushort(b[11 + c] + c * 4061u + uint(a[161 + c]) * 29u);
    sp->f0[4] = ushort(b[18 + c] + c * 4078u + uint(a[178 + c]) * 29u);
    sp->f0[5] = ushort(b[25 + c] + c * 4095u + uint(a[195 + c]) * 29u);
    sp->f0[6] = ushort(b[32 + c] + c * 4112u + uint(a[12 + c]) * 29u);
    sp->f0[7] = ushort(b[39 + c] + c * 4129u + uint(a[29 + c]) * 29u);
    sp->f0[8] = ushort(b[46 + c] + c * 4146u + uint(a[46 + c]) * 29u);
    sp->f0[9] = ushort(b[53 + c] + c * 4163u + uint(a[63 + c]) * 29u);
    sp->f0[10] = ushort(b[0 + c] + c * 4180u + uint(a[80 + c]) * 29u);
    sp->f0[11] = ushort(b[7 + c] + c * 4197u + uint(a[97 + c]) * 29u);
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), (c >> 1) & 1u);
    o[1] = hD(p - 2, 1u - (c & 1u)) + (uint(sp->f0[11]) & 31u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S11 *sp = (device S11 *)(s);
    sp->f0 = b[55 + c] + c * 2507u + uint(a[121 + c]) * 257u;
    sp->f1[0] = uchar(uint(a[138 + c]) + c * 52u + 26u);
    sp->f1[1] = uchar(uint(a[155 + c]) + c * 53u + 35u);
    sp->f1[2] = uchar(uint(a[172 + c]) + c * 54u + 44u);
    sp->f1[3] = uchar(uint(a[189 + c]) + c * 55u + 53u);
    sp->f2 = b[30 + c] + c * 2662u + uint(a[6 + c]) * 337u;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int((c >> 1) & 1u));
    o[1] = hC(p + (-3), int((c + 1u) & 1u)) + (uint(sp->f2) & 31u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S12 *sp = (device S12 *)(s);
    sp->f0 = b[0 + c] + c * 2644u + uint(a[132 + c]) * 257u;
    sp->f1[0] = uchar(uint(a[149 + c]) + c * 53u + 26u);
    sp->f1[1] = uchar(uint(a[166 + c]) + c * 54u + 35u);
    sp->f1[2] = uchar(uint(a[183 + c]) + c * 55u + 44u);
    sp->f1[3] = uchar(uint(a[0 + c]) + c * 56u + 53u);
    sp->f2 = b[35 + c] + c * 2799u + uint(a[17 + c]) * 337u;
    sp->f3 = b[42 + c] + c * 2830u + uint(a[34 + c]) * 353u;
    sp->f4 = b[49 + c] + c * 2861u + uint(a[51 + c]) * 369u;
    sp->f5 = b[56 + c] + c * 2892u + uint(a[68 + c]) * 385u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), uint(a[30 + c] & 1u));
    o[1] = hD(p - 2, (c + 1u) & 1u) + (uint(sp->f5) & 31u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S13 *sp = (device S13 *)(s + 4);
    sp->f0 = int(b[5 + c] & 2047u) - 869 + int(c) * 37;
    sp->f1 = short(int(a[160 + c]) - 116 + int(c) * 11);
    sp->f2 = short(int(a[177 + c]) - 119 + int(c) * 11);
    sp->f3 = int(b[26 + c] & 2047u) - 890 + int(c) * 40;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int(a[20 + c] & 1u));
    o[1] = hC(p + (-3), int(1u - (c & 1u))) + (uint(sp->f3) & 31u);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S14 *sp = (device S14 *)(s);
    sp->f0 = int(b[10 + c] & 2047u) - 882 + int(c) * 37;
    sp->f1 = short(int(a[171 + c]) - 117 + int(c) * 11);
    sp->f2 = short(int(a[188 + c]) - 120 + int(c) * 11);
    sp->f3 = b[31 + c] + c * 3011u + uint(a[5 + c]) * 305u;
    sp->f4 = b[38 + c] + c * 3042u + uint(a[22 + c]) * 321u;
    sp->f5 = b[45 + c] + c * 3073u + uint(a[39 + c]) * 337u;
    sp->f6 = b[52 + c] + c * 3104u + uint(a[56 + c]) * 353u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), b[11 + c] & 1u);
    o[1] = hD(p - 2, 1u - (c & 1u)) + (uint(sp->f6) & 31u);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S15 *sp = (device S15 *)(s);
    sp->f0[0] = char(int(a[165 + c] & 127u) - 65 + int(c) * 3);
    sp->f0[1] = char(int(a[182 + c] & 127u) - 66 + int(c) * 3);
    sp->f0[2] = char(int(a[199 + c] & 127u) - 67 + int(c) * 3);
    sp->f0[3] = char(int(a[16 + c] & 127u) - 68 + int(c) * 3);
    sp->f1 = b[43 + c] + c * 3179u + uint(a[33 + c]) * 321u;
    sp->f2 = b[50 + c] + c * 3210u + uint(a[50 + c]) * 337u;
    device uchar *p = s + 6;
    o[0] = hA(p - 2, int(b[9 + c] & 1u));
    o[1] = hC(p + (-3), int((c + 1u) & 1u)) + (uint(sp->f2) & 31u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S16 *sp = (device S16 *)(s);
    sp->f0[0] = char(int(a[176 + c] & 127u) - 66 + int(c) * 3);
    sp->f0[1] = char(int(a[193 + c] & 127u) - 67 + int(c) * 3);
    sp->f0[2] = char(int(a[10 + c] & 127u) - 68 + int(c) * 3);
    sp->f0[3] = char(int(a[27 + c] & 127u) - 69 + int(c) * 3);
    sp->f0[4] = char(int(a[44 + c] & 127u) - 70 + int(c) * 3);
    sp->f0[5] = char(int(a[61 + c] & 127u) - 71 + int(c) * 3);
    sp->f0[6] = char(int(a[78 + c] & 127u) - 72 + int(c) * 3);
    sp->f0[7] = char(int(a[95 + c] & 127u) - 73 + int(c) * 3);
    sp->f1 = b[16 + c] + c * 3440u + uint(a[112 + c]) * 385u;
    sp->f2 = b[23 + c] + c * 3471u + uint(a[129 + c]) * 401u;
    sp->f3 = b[30 + c] + c * 3502u + uint(a[146 + c]) * 417u;
    sp->f4 = b[37 + c] + c * 3533u + uint(a[163 + c]) * 433u;
    device uchar *p = s + 6;
    o[0] = hB(p + (-3), c & 1u);
    o[1] = hD(p - 2, (c + 1u) & 1u) + (uint(sp->f4) & 31u);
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

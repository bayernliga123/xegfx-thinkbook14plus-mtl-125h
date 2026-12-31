// mx9buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1562351491u,3594798336u},{2764944324u,330477693u},{3967537157u,3228006066u},{875162694u,3974374647u}}},
{"q02",{{911569082u,1738184439u},{2519323372u,2812736472u},{4127077662u,1861665569u},{1439864656u,95373346u}}},
{"q03",{{4135499573u,2264377162u},{274673746u,360022687u},{3785940663u,4224835848u},{794484180u,677112533u}}},
{"q04",{{121713942u,523528125u},{4243325271u,3661547134u},{4069969304u,1057933503u},{3896613337u,1528302984u}}},
{"q05",{{3550344374u,1315096533u},{396301290u,4267746508u},{880959856u,920942453u},{3804116068u,1099926360u}}},
{"q06",{{1828197715u,649607199u},{1851542644u,1682234590u},{427037845u,702834981u},{3562984886u,2051357380u}}},
{"q07",{{3484453025u,1572741358u},{3479921314u,644281491u},{218497699u,1317847012u},{213965988u,2949807913u}}},
{"q08",{{1522792933u,3374047773u},{3682768102u,8644554u},{1547775975u,152440355u},{3707751144u,617823492u}}},
{"q09",{{368060447u,3591677600u},{1830713140u,1460069753u},{494736161u,4115728218u},{2122083894u,2386769043u}}},
{"q10",{{2358424031u,2165270226u},{2354235976u,3469953172u},{452519953u,2990490326u},{2555392634u,86883000u}}},
{"q11",{{2859895909u,4269029161u},{3428008806u,3066964050u},{3996121703u,2040919115u},{269267304u,1713216296u}}},
{"q12",{{4154040820u,2316669582u},{1149284533u,182011137u},{4094445174u,3904085136u},{3428649271u,4223453995u}}},
{"q13",{{1667625703u,4101864224u},{265102246u,1198435023u},{357736201u,2938400602u},{2441392520u,590217285u}}},
{"q14",{{2145966130u,1187159745u},{218850283u,1086617274u},{1288041268u,3418285659u},{1792560365u,3122425588u}}},
{"q15",{{930066470u,608116765u},{1140628903u,131630587u},{1416278696u,64306333u},{2336105257u,363522559u}}},
{"q16",{{1638110430u,4123237533u},{2214687747u,3978741942u},{3653738464u,2355913823u},{3966449157u,3317185040u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { packed_uint3 v; uchar t; ushort w; };
struct S02 { packed_ushort3 v; uchar t; ushort w; };
struct S03 { packed_uchar3 v; uchar t; ushort w; };
struct S04 { packed_uint3 v; ushort w; uchar t; };
struct S05 { packed_ushort3 v; ushort w; uchar t; };
struct S06 { packed_uchar3 v; ushort w; uchar t; };
struct S07 { packed_uint3 v; uchar t; uchar u; ushort w; };
struct S08 { packed_ushort3 v; uchar t; uchar u; ushort w; };
struct S09 { packed_uchar3 v; uchar t; uchar u; ushort w; };
struct S10 { packed_uint3 v; ushort w; ushort x; uchar t; };
struct S11 { packed_ushort3 v; ushort w; ushort x; uchar t; };
struct S12 { packed_uchar3 v; ushort w; ushort x; uchar t; };
struct S13 { packed_uint3 v; uchar t; };
struct S14 { packed_ushort3 v; uchar t; };
struct S15 { packed_uchar3 v; ushort w; };
struct S16 { packed_uint3 v; ushort w; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S01 *src = reinterpret_cast<device S01 *>(s);
    device S01 *dst = reinterpret_cast<device S01 *>(s + 128);
    for (int i = 0; i < 4; i++) { device uint *p = reinterpret_cast<device uint *>(&(src[i].v)); p[2] = b[i*5+28+int(c)] + uint(a[i*11+81])*257u + c*1009u + uint(i*101+34); p[0] = b[i*5+2+int(c)] + uint(a[i*11+7])*257u + c*1009u + uint(i*101+0); p[1] = b[i*5+15+int(c)] + uint(a[i*11+44])*257u + c*1009u + uint(i*101+17); src[i].t = uchar(uint(a[i*17+5]) + c*11u + uint(i*7+0)); src[i].w = ushort(b[i*3+12+int(c)] + uint(a[i*19+28])*5u + c*131u); }
    for (int i = 0; i < 4; i++) dst[i] = src[i];
    uint acc = 1u + c; uint acc2 = 20u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u + uint(dst[i].w)*1009u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u + uint(dst[i].w)*273u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S02 *src = reinterpret_cast<device S02 *>(s);
    S02 dst[5];
    for (int i = 0; i < 5; i++) { device S02 *e = src + i; device ushort *p = reinterpret_cast<device ushort *>(&e->v); *p++ = ushort(b[i*5+4+int(c)] + uint(a[i*11+14])*3u + c*17u + uint(i*29+0)); *p++ = ushort(b[i*5+17+int(c)] + uint(a[i*11+51])*3u + c*17u + uint(i*29+7)); *p = ushort(b[i*5+30+int(c)] + uint(a[i*11+88])*3u + c*17u + uint(i*29+14)); src[i].t = uchar(uint(a[i*17+10]) + c*11u + uint(i*7+0)); src[i].w = ushort(b[i*3+13+int(c)] + uint(a[i*19+33])*5u + c*131u); }
    for (int i = 0; i < 5; i++) { S02 tmp = src[i]; dst[4 - i] = tmp; }
    uint acc = 2u + c; uint acc2 = 23u + c;
    for (int i = 0; i < 5; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u + uint(dst[i].w)*1009u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u + uint(dst[i].w)*273u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S03 src[4];
    device S03 *dst = reinterpret_cast<device S03 *>(s);
    for (int i = 0; i < 4; i++) { thread uchar *p = reinterpret_cast<thread uchar *>(src + i); p[0] = uchar(uint(a[i*11+21]) + b[i*5+6+int(c)] + c*7u + uint(i*13+0)); p[1] = uchar(uint(a[i*11+58]) + b[i*5+19+int(c)] + c*7u + uint(i*13+3)); p[2] = uchar(uint(a[i*11+95]) + b[i*5+32+int(c)] + c*7u + uint(i*13+6)); src[i].t = uchar(uint(a[i*17+15]) + c*11u + uint(i*7+0)); src[i].w = ushort(b[i*3+14+int(c)] + uint(a[i*19+38])*5u + c*131u); }
    for (int i = 0; i < 4; i++) dst[(i + int(c)) & 3] = src[i];
    uint acc = 3u + c; uint acc2 = 26u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u + uint(dst[i].w)*1009u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u + uint(dst[i].w)*273u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S04 src[4];
    S04 dst[4];
    for (int i = 0; i < 4; i++) { thread uint *p = reinterpret_cast<thread uint *>(&src[i].v); p[2] = b[i*5+34+int(c)] + uint(a[i*11+79])*257u + c*1009u + uint(i*101+34); p[0] = b[i*5+8+int(c)] + uint(a[i*11+5])*257u + c*1009u + uint(i*101+0); p[1] = b[i*5+21+int(c)] + uint(a[i*11+42])*257u + c*1009u + uint(i*101+17); src[i].w = ushort(b[i*3+4+int(c)] + uint(a[i*19+1])*5u + c*131u); src[i].t = uchar(uint(a[i*17+42]) + c*11u + uint(i*7+1)); }
    for (int i = 0; i < 4; i++) dst[i ^ 1] = src[i];
    uint acc = 4u + c; uint acc2 = 29u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u + uint(dst[i].t)*1009u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u + uint(dst[i].t)*273u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S05 *src = reinterpret_cast<device S05 *>(s);
    device S05 *dst = reinterpret_cast<device S05 *>(s + 128);
    for (int i = 0; i < 5; i++) { device ushort *p = reinterpret_cast<device ushort *>(&(src[i].v)); *p++ = ushort(b[i*5+1+int(c)] + uint(a[i*11+12])*3u + c*17u + uint(i*29+0)); *p++ = ushort(b[i*5+14+int(c)] + uint(a[i*11+49])*3u + c*17u + uint(i*29+7)); *p = ushort(b[i*5+27+int(c)] + uint(a[i*11+86])*3u + c*17u + uint(i*29+14)); src[i].w = ushort(b[i*3+0+int(c)] + uint(a[i*19+6])*5u + c*131u); src[i].t = uchar(uint(a[i*17+47]) + c*11u + uint(i*7+1)); }
    for (int i = 0; i < 5; i++) dst[(i + int(c) + 1) % 5] = src[i];
    uint acc = 5u + c; uint acc2 = 32u + c;
    for (int i = 0; i < 5; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u + uint(dst[i].t)*1009u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u + uint(dst[i].t)*273u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S06 *src = reinterpret_cast<device S06 *>(s);
    S06 dst[6];
    for (int i = 0; i < 6; i++) { device S06 *e = src + i; device uchar *p = reinterpret_cast<device uchar *>(&e->v); p[0] = uchar(uint(a[i*11+19]) + b[i*5+3+int(c)] + c*7u + uint(i*13+0)); p[1] = uchar(uint(a[i*11+56]) + b[i*5+16+int(c)] + c*7u + uint(i*13+3)); p[2] = uchar(uint(a[i*11+93]) + b[i*5+29+int(c)] + c*7u + uint(i*13+6)); src[i].w = ushort(b[i*3+1+int(c)] + uint(a[i*19+11])*5u + c*131u); src[i].t = uchar(uint(a[i*17+52]) + c*11u + uint(i*7+1)); }
    for (int i = 0; i < 6; i++) { S06 tmp = src[i]; dst[i] = tmp; }
    uint acc = 6u + c; uint acc2 = 35u + c;
    for (int i = 0; i < 6; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u + uint(dst[i].t)*1009u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u + uint(dst[i].t)*273u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S07 src[4];
    device S07 *dst = reinterpret_cast<device S07 *>(s);
    for (int i = 0; i < 4; i++) { thread uint *p = reinterpret_cast<thread uint *>(src + i); p[2] = b[i*5+31+int(c)] + uint(a[i*11+77])*257u + c*1009u + uint(i*101+34); p[0] = b[i*5+5+int(c)] + uint(a[i*11+3])*257u + c*1009u + uint(i*101+0); p[1] = b[i*5+18+int(c)] + uint(a[i*11+40])*257u + c*1009u + uint(i*101+17); src[i].t = uchar(uint(a[i*17+16]) + c*11u + uint(i*7+0)); src[i].u = uchar(uint(a[i*17+57]) + c*11u + uint(i*7+1)); src[i].w = ushort(b[i*3+24+int(c)] + uint(a[i*19+62])*5u + c*131u); }
    for (int i = 0; i < 4; i++) dst[3 - i] = src[i];
    uint acc = 7u + c; uint acc2 = 38u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u + uint(dst[i].u)*1009u + uint(dst[i].w)*101u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u + uint(dst[i].u)*273u + uint(dst[i].w)*289u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S08 *src = reinterpret_cast<device S08 *>(s);
    device S08 *dst = reinterpret_cast<device S08 *>(s + 128);
    for (int i = 0; i < 6; i++) { device ushort *p = reinterpret_cast<device ushort *>(&src[i].v); *p++ = ushort(b[i*5+7+int(c)] + uint(a[i*11+10])*3u + c*17u + uint(i*29+0)); *p++ = ushort(b[i*5+20+int(c)] + uint(a[i*11+47])*3u + c*17u + uint(i*29+7)); *p = ushort(b[i*5+33+int(c)] + uint(a[i*11+84])*3u + c*17u + uint(i*29+14)); src[i].t = uchar(uint(a[i*17+2]) + c*11u + uint(i*7+0)); src[i].u = uchar(uint(a[i*17+43]) + c*11u + uint(i*7+1)); src[i].w = ushort(b[i*3+25+int(c)] + uint(a[i*19+48])*5u + c*131u); }
    for (int i = 0; i < 6; i++) dst[i ^ 1] = src[i];
    uint acc = 8u + c; uint acc2 = 41u + c;
    for (int i = 0; i < 6; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u + uint(dst[i].u)*1009u + uint(dst[i].w)*101u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u + uint(dst[i].u)*273u + uint(dst[i].w)*289u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S09 src[4];
    S09 dst[4];
    for (int i = 0; i < 4; i++) { thread uchar *p = reinterpret_cast<thread uchar *>(&(src[i].v)); p[0] = uchar(uint(a[i*11+17]) + b[i*5+0+int(c)] + c*7u + uint(i*13+0)); p[1] = uchar(uint(a[i*11+54]) + b[i*5+13+int(c)] + c*7u + uint(i*13+3)); p[2] = uchar(uint(a[i*11+91]) + b[i*5+26+int(c)] + c*7u + uint(i*13+6)); src[i].t = uchar(uint(a[i*17+7]) + c*11u + uint(i*7+0)); src[i].u = uchar(uint(a[i*17+48]) + c*11u + uint(i*7+1)); src[i].w = ushort(b[i*3+26+int(c)] + uint(a[i*19+53])*5u + c*131u); }
    for (int i = 0; i < 4; i++) dst[(i + int(c)) & 3] = src[i];
    uint acc = 9u + c; uint acc2 = 44u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u + uint(dst[i].u)*1009u + uint(dst[i].w)*101u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u + uint(dst[i].u)*273u + uint(dst[i].w)*289u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S10 *src = reinterpret_cast<device S10 *>(s);
    S10 dst[5];
    for (int i = 0; i < 5; i++) { device S10 *e = src + i; device uint *p = reinterpret_cast<device uint *>(&e->v); p[2] = b[i*5+28+int(c)] + uint(a[i*11+75])*257u + c*1009u + uint(i*101+34); p[0] = b[i*5+2+int(c)] + uint(a[i*11+1])*257u + c*1009u + uint(i*101+0); p[1] = b[i*5+15+int(c)] + uint(a[i*11+38])*257u + c*1009u + uint(i*101+17); src[i].w = ushort(b[i*3+0+int(c)] + uint(a[i*19+12])*5u + c*131u); src[i].x = ushort(b[i*3+11+int(c)] + uint(a[i*19+35])*5u + c*131u); src[i].t = uchar(uint(a[i*17+94]) + c*11u + uint(i*7+2)); }
    for (int i = 0; i < 5; i++) dst[(i + int(c) + 1) % 5] = src[i];
    uint acc = 10u + c; uint acc2 = 47u + c;
    for (int i = 0; i < 5; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u + uint(dst[i].x)*1009u + uint(dst[i].t)*101u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u + uint(dst[i].x)*273u + uint(dst[i].t)*289u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S11 src[6];
    device S11 *dst = reinterpret_cast<device S11 *>(s);
    for (int i = 0; i < 6; i++) { thread ushort *p = reinterpret_cast<thread ushort *>(src + i); *p++ = ushort(b[i*5+4+int(c)] + uint(a[i*11+8])*3u + c*17u + uint(i*29+0)); *p++ = ushort(b[i*5+17+int(c)] + uint(a[i*11+45])*3u + c*17u + uint(i*29+7)); *p = ushort(b[i*5+30+int(c)] + uint(a[i*11+82])*3u + c*17u + uint(i*29+14)); src[i].w = ushort(b[i*3+1+int(c)] + uint(a[i*19+17])*5u + c*131u); src[i].x = ushort(b[i*3+12+int(c)] + uint(a[i*19+40])*5u + c*131u); src[i].t = uchar(uint(a[i*17+99]) + c*11u + uint(i*7+2)); }
    for (int i = 0; i < 6; i++) dst[i] = src[i];
    uint acc = 11u + c; uint acc2 = 50u + c;
    for (int i = 0; i < 6; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u + uint(dst[i].x)*1009u + uint(dst[i].t)*101u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u + uint(dst[i].x)*273u + uint(dst[i].t)*289u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S12 *src = reinterpret_cast<device S12 *>(s);
    device S12 *dst = reinterpret_cast<device S12 *>(s + 128);
    for (int i = 0; i < 6; i++) { device uchar *p = reinterpret_cast<device uchar *>(&src[i].v); p[0] = uchar(uint(a[i*11+15]) + b[i*5+6+int(c)] + c*7u + uint(i*13+0)); p[1] = uchar(uint(a[i*11+52]) + b[i*5+19+int(c)] + c*7u + uint(i*13+3)); p[2] = uchar(uint(a[i*11+89]) + b[i*5+32+int(c)] + c*7u + uint(i*13+6)); src[i].w = ushort(b[i*3+2+int(c)] + uint(a[i*19+3])*5u + c*131u); src[i].x = ushort(b[i*3+13+int(c)] + uint(a[i*19+26])*5u + c*131u); src[i].t = uchar(uint(a[i*17+85]) + c*11u + uint(i*7+2)); }
    for (int i = 0; i < 6; i++) dst[5 - i] = src[i];
    uint acc = 12u + c; uint acc2 = 53u + c;
    for (int i = 0; i < 6; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u + uint(dst[i].x)*1009u + uint(dst[i].t)*101u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u + uint(dst[i].x)*273u + uint(dst[i].t)*289u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S13 src[4];
    S13 dst[4];
    for (int i = 0; i < 4; i++) { thread uint *p = reinterpret_cast<thread uint *>(&(src[i].v)); p[2] = b[i*5+34+int(c)] + uint(a[i*11+96])*257u + c*1009u + uint(i*101+34); p[0] = b[i*5+8+int(c)] + uint(a[i*11+22])*257u + c*1009u + uint(i*101+0); p[1] = b[i*5+21+int(c)] + uint(a[i*11+59])*257u + c*1009u + uint(i*101+17); src[i].t = uchar(uint(a[i*17+8]) + c*11u + uint(i*7+0)); }
    for (int i = 0; i < 4; i++) { thread uint *p = reinterpret_cast<thread uint *>(&(dst[i].v)); p[0] = 70000u + uint(i*1000); p[1] = 71000u + uint(i*1000); p[2] = 72000u + uint(i*1000); dst[i].t = uchar(190 + i*3); }
    for (int i = 0; i < 4; i++) if ((i & 1) == int(c & 1u)) dst[i] = src[i];
    uint acc = 13u + c; uint acc2 = 56u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S14 *src = reinterpret_cast<device S14 *>(s);
    device S14 *dst = reinterpret_cast<device S14 *>(s + 128);
    S14 mid[4];
    for (int i = 0; i < 4; i++) { device S14 *e = src + i; device ushort *p = reinterpret_cast<device ushort *>(&e->v); *p++ = ushort(b[i*5+1+int(c)] + uint(a[i*11+6])*3u + c*17u + uint(i*29+0)); *p++ = ushort(b[i*5+14+int(c)] + uint(a[i*11+43])*3u + c*17u + uint(i*29+7)); *p = ushort(b[i*5+27+int(c)] + uint(a[i*11+80])*3u + c*17u + uint(i*29+14)); src[i].t = uchar(uint(a[i*17+13]) + c*11u + uint(i*7+0)); }
    for (int i = 0; i < 4; i++) mid[3 - i] = src[i];
    for (int i = 0; i < 4; i++) dst[(i + int(c)) & 3] = mid[i];
    uint acc = 14u + c; uint acc2 = 59u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].t)*100003u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].t)*257u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S15 *arr = reinterpret_cast<device S15 *>(s);
    for (int i = 0; i < 5; i++) { device uchar *p = reinterpret_cast<device uchar *>(arr + i); p[0] = uchar(uint(a[i*11+13]) + b[i*5+3+int(c)] + c*7u + uint(i*13+0)); p[1] = uchar(uint(a[i*11+50]) + b[i*5+16+int(c)] + c*7u + uint(i*13+3)); p[2] = uchar(uint(a[i*11+87]) + b[i*5+29+int(c)] + c*7u + uint(i*13+6)); arr[i].w = ushort(b[i*3+0+int(c)] + uint(a[i*19+18])*5u + c*131u); }
    for (int i = int(c & 1u); i < 4; i++) arr[i + 1] = arr[i];
    uint acc = 15u + c; uint acc2 = 62u + c;
    for (int i = 0; i < 5; i++) { acc = acc*31u + uint(arr[i].v.x)*3u + uint(arr[i].v.y)*5u + uint(arr[i].v.z)*7u + uint(arr[i].w)*100003u; acc2 = (acc2 ^ (uint(arr[i].v.x) + (uint(arr[i].v.y) << 3) + (uint(arr[i].v.z) << 6) + uint(arr[i].w)*257u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S16 src[4];
    device S16 *dst = reinterpret_cast<device S16 *>(s);
    for (int i = 0; i < 4; i++) { thread uint *p = reinterpret_cast<thread uint *>(&src[i].v); p[2] = b[i*5+31+int(c)] + uint(a[i*11+94])*257u + c*1009u + uint(i*101+34); p[0] = b[i*5+5+int(c)] + uint(a[i*11+20])*257u + c*1009u + uint(i*101+0); p[1] = b[i*5+18+int(c)] + uint(a[i*11+57])*257u + c*1009u + uint(i*101+17); src[i].w = ushort(b[i*3+1+int(c)] + uint(a[i*19+4])*5u + c*131u); }
    for (int i = 0; i < 4; i++) { device uint *p = reinterpret_cast<device uint *>(&dst[i].v); p[0] = 80000u + uint(i*1000); p[1] = 81000u + uint(i*1000); p[2] = 82000u + uint(i*1000); dst[i].w = ushort(50000 + i*101); }
    for (int i = 0; i < 4; i++) dst[(int(a[10 + i]) + int(c)) & 3] = src[i];
    uint acc = 16u + c; uint acc2 = 65u + c;
    for (int i = 0; i < 4; i++) { acc = acc*31u + uint(dst[i].v.x)*3u + uint(dst[i].v.y)*5u + uint(dst[i].v.z)*7u + uint(dst[i].w)*100003u; acc2 = (acc2 ^ (uint(dst[i].v.x) + (uint(dst[i].v.y) << 3) + (uint(dst[i].v.z) << 6) + uint(dst[i].w)*257u)) * 33u + uint(i*17) + c; }
    o[0] = acc; o[1] = acc2;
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

// my6buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2463901039u,2463967238u},{3878715087u,3878781473u},{1335419439u,1335486012u},{2834449039u,2834515799u}}},
{"q02",{{3878715087u,178421467u},{206937839u,1286054902u},{661699087u,1256370193u},{1335419439u,267050284u}}},
{"q03",{{3990397570u,3990887582u},{889870158u,890361087u},{2204314906u,2204806752u},{1833143686u,1833636449u}}},
{"q04",{{2235980584u,2235980707u},{2977099860u,2977100016u},{3718219136u,3718219325u},{3852345740u,3852345194u}}},
{"q05",{{3693023236u,3693029418u},{3036490004u,3036496571u},{2026257700u,2026264652u},{1368933428u,1368940765u}}},
{"q06",{{3878715087u,3878750184u},{206937839u,206973391u},{661699087u,661735094u},{1335419439u,1335455901u}}},
{"q07",{{476427267u,555792782u},{3727128515u,3835883201u},{2716546179u,2619693988u},{1554378563u,1604470295u}}},
{"q08",{{1403911479u,1404010491u},{2565357175u,2565459630u},{3761210295u,3761316193u},{695781367u,695890708u}}},
{"q09",{{1335419439u,1338419460u},{2834449039u,2837645857u},{206937839u,210331454u},{1824590415u,1828180827u}}},
{"q10",{{852725632u,139494964u},{2873477304u,3770810199u},{3749953456u,371070066u},{1475999976u,781716909u}}},
{"q11",{{2463901039u,2464011238u},{3878715087u,3878827453u},{1335419439u,1335533972u},{2834449039u,2834565739u}}},
{"q12",{{3424179455u,3425199467u},{3122053615u,3123078234u},{3104026335u,3105055561u},{1082273103u,1083306936u}}},
{"q13",{{1404294954u,1404292821u},{1842771818u,1842773260u},{1893840042u,1893838403u},{2331056618u,2331057306u}}},
{"q14",{{3835797604u,3835848616u},{26876148u,26928877u},{194154884u,194209330u},{2670768020u,2670824183u}}},
{"q15",{{3930368985u,3930805123u},{1052767929u,1052431280u},{2801590169u,2801413481u},{89717113u,89390230u}}},
{"q16",{{1403911479u,1404183780u},{695781367u,696056337u},{3761210295u,3761487934u},{2565357175u,2565637483u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { uint x; uint y; uint z; uint tag; };
struct S02 { uint v[3]; uint tag; };
struct S03 { ushort x; ushort y; uint z; ushort p; ushort q; };
struct S04 { uchar x; uchar y; ushort z; uint w; uchar p; uchar q; ushort r; };
struct In05 { uint x; ushort y; ushort z; };
struct S05 { In05 inr; uint tag; uint tail; };
struct S06 { uint2 v; uint tag; uint tail; };
struct S07 { uint3 v; uint tag; };
struct S08 { uint4 v; uint tag; uint tail; uint extra; uint last; };
struct S09 { ulong v; uint tag; uint tail; };
struct S10 { uint tag; ulong v; ushort p; ushort q; };
struct S11 { int x; int y; int z; uint tag; };
struct In12 { ushort x; ushort y; uint z; };
struct S12 { In12 v[2]; uint tag; uint tail; };
struct S13 { uchar v[6]; ushort p; uint tag; uchar q[3]; uchar r; };
struct S14 { ushort v[5]; ushort tag; uint tail; };
struct S15 { uint x; uchar4 v; ushort2 w; uint tag; };
struct In16 { uint x; uint y; };
struct Md16 { In16 inr; uint tag; };
struct S16 { uint head; Md16 v[2]; uint tail; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S01 *src = reinterpret_cast<device const S01 *>(a);
    device S01 *dst = reinterpret_cast<device S01 *>(s);
    uint i = (c + (b[3] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S01 t = src[i];
    t.tag += 1000u + c * 17u + b[5];
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].x) * 3u;
    r1 += uint(dst[j].x) * 3u;
    r0 += uint(src[i].y) * 5u;
    r1 += uint(dst[j].y) * 5u;
    r0 += uint(src[i].z) * 7u;
    r1 += uint(dst[j].z) * 7u;
    r0 += uint(src[i].tag) * 11u;
    r1 += uint(dst[j].tag) * 11u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S02 *src = reinterpret_cast<device const S02 *>(a);
    device S02 *dst = reinterpret_cast<device S02 *>(s);
    uint i = (c * 3u + (a[9] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S02 t = src[i];
    t.v[1] ^= 0x5a5a0000u + c * 257u;
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v[0]) * 3u;
    r1 += uint(dst[j].v[0]) * 3u;
    r0 += uint(src[i].v[1]) * 5u;
    r1 += uint(dst[j].v[1]) * 5u;
    r0 += uint(src[i].v[2]) * 7u;
    r1 += uint(dst[j].v[2]) * 7u;
    r0 += uint(src[i].tag) * 11u;
    r1 += uint(dst[j].tag) * 11u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S03 *src = reinterpret_cast<device const S03 *>(a);
    device S03 *dst = reinterpret_cast<device S03 *>(s);
    uint i = (c + (b[7] >> 3)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S03 t = src[i];
    t.z += 70000u + c * 131u;
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].x) * 3u;
    r1 += uint(dst[j].x) * 3u;
    r0 += uint(src[i].y) * 5u;
    r1 += uint(dst[j].y) * 5u;
    r0 += uint(src[i].z) * 7u;
    r1 += uint(dst[j].z) * 7u;
    r0 += uint(src[i].p) * 11u;
    r1 += uint(dst[j].p) * 11u;
    r0 += uint(src[i].q) * 13u;
    r1 += uint(dst[j].q) * 13u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S04 *src = reinterpret_cast<device const S04 *>(a);
    device S04 *dst = reinterpret_cast<device S04 *>(s);
    uint i = (c * 5u + (a[20] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S04 t = src[i];
    t.x = uchar(uint(t.x) + 37u + c * 11u);
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].x) * 3u;
    r1 += uint(dst[j].x) * 3u;
    r0 += uint(src[i].y) * 5u;
    r1 += uint(dst[j].y) * 5u;
    r0 += uint(src[i].z) * 7u;
    r1 += uint(dst[j].z) * 7u;
    r0 += uint(src[i].w) * 11u;
    r1 += uint(dst[j].w) * 11u;
    r0 += uint(src[i].p) * 13u;
    r1 += uint(dst[j].p) * 13u;
    r0 += uint(src[i].q) * 17u;
    r1 += uint(dst[j].q) * 17u;
    r0 += uint(src[i].r) * 19u;
    r1 += uint(dst[j].r) * 19u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S05 *src = reinterpret_cast<device const S05 *>(a);
    device S05 *dst = reinterpret_cast<device S05 *>(s);
    uint i = (c + (b[11] >> 2)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S05 t = src[i];
    t.inr.y = ushort(uint(t.inr.y) + 1234u + c * 77u);
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].inr.x) * 3u;
    r1 += uint(dst[j].inr.x) * 3u;
    r0 += uint(src[i].inr.y) * 5u;
    r1 += uint(dst[j].inr.y) * 5u;
    r0 += uint(src[i].inr.z) * 7u;
    r1 += uint(dst[j].inr.z) * 7u;
    r0 += uint(src[i].tag) * 11u;
    r1 += uint(dst[j].tag) * 11u;
    r0 += uint(src[i].tail) * 13u;
    r1 += uint(dst[j].tail) * 13u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S06 *src = reinterpret_cast<device const S06 *>(a);
    device S06 *dst = reinterpret_cast<device S06 *>(s);
    uint i = (c * 3u + (a[33] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S06 t = src[i];
    t.v.y += 5000u + c * 91u + b[2];
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v.x) * 3u;
    r1 += uint(dst[j].v.x) * 3u;
    r0 += uint(src[i].v.y) * 5u;
    r1 += uint(dst[j].v.y) * 5u;
    r0 += uint(src[i].tag) * 7u;
    r1 += uint(dst[j].tag) * 7u;
    r0 += uint(src[i].tail) * 11u;
    r1 += uint(dst[j].tail) * 11u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S07 *src = reinterpret_cast<device const S07 *>(a);
    device S07 *dst = reinterpret_cast<device S07 *>(s);
    uint i = (c + (b[13] >> 4)) & 3u;
    uint j = (i + 1u + (c & 1u)) & 3u;
    S07 t = src[i];
    t.v.z ^= 0x00ff00ffu + c * 4099u;
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v.x) * 3u;
    r1 += uint(dst[j].v.x) * 3u;
    r0 += uint(src[i].v.y) * 5u;
    r1 += uint(dst[j].v.y) * 5u;
    r0 += uint(src[i].v.z) * 7u;
    r1 += uint(dst[j].v.z) * 7u;
    r0 += uint(src[i].tag) * 11u;
    r1 += uint(dst[j].tag) * 11u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S08 *src = reinterpret_cast<device const S08 *>(a);
    device S08 *dst = reinterpret_cast<device S08 *>(s);
    uint i = (c * 3u + (a[44] & 3u)) & 3u;
    uint j = (i + 1u + (c & 1u)) & 3u;
    S08 t = src[i];
    t.v.w += 9000u + c * 313u;
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v.x) * 3u;
    r1 += uint(dst[j].v.x) * 3u;
    r0 += uint(src[i].v.y) * 5u;
    r1 += uint(dst[j].v.y) * 5u;
    r0 += uint(src[i].v.z) * 7u;
    r1 += uint(dst[j].v.z) * 7u;
    r0 += uint(src[i].v.w) * 11u;
    r1 += uint(dst[j].v.w) * 11u;
    r0 += uint(src[i].tag) * 13u;
    r1 += uint(dst[j].tag) * 13u;
    r0 += uint(src[i].tail) * 17u;
    r1 += uint(dst[j].tail) * 17u;
    r0 += uint(src[i].extra) * 19u;
    r1 += uint(dst[j].extra) * 19u;
    r0 += uint(src[i].last) * 23u;
    r1 += uint(dst[j].last) * 23u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S09 *src = reinterpret_cast<device const S09 *>(a);
    device S09 *dst = reinterpret_cast<device S09 *>(s);
    uint i = (c + (b[17] >> 5)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S09 t = src[i];
    t.v += ulong(1000003u + c * 65599u);
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v) * 3u;
    r1 += uint(dst[j].v) * 3u;
    r0 += uint(src[i].v >> 32) * 5u;
    r1 += uint(dst[j].v >> 32) * 5u;
    r0 += uint(src[i].tag) * 7u;
    r1 += uint(dst[j].tag) * 7u;
    r0 += uint(src[i].tail) * 11u;
    r1 += uint(dst[j].tail) * 11u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S10 *src = reinterpret_cast<device const S10 *>(a);
    device S10 *dst = reinterpret_cast<device S10 *>(s);
    uint i = (c * 5u + (a[55] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S10 t = src[i];
    t.tag ^= 0x12345678u + c * 8191u;
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].tag) * 3u;
    r1 += uint(dst[j].tag) * 3u;
    r0 += uint(src[i].v) * 5u;
    r1 += uint(dst[j].v) * 5u;
    r0 += uint(src[i].v >> 32) * 7u;
    r1 += uint(dst[j].v >> 32) * 7u;
    r0 += uint(src[i].p) * 11u;
    r1 += uint(dst[j].p) * 11u;
    r0 += uint(src[i].q) * 13u;
    r1 += uint(dst[j].q) * 13u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S11 *src = reinterpret_cast<device const S11 *>(a);
    device S11 *dst = reinterpret_cast<device S11 *>(s);
    uint i = (c + (b[19] >> 3)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S11 t = src[i];
    t.tag += 4000u + c * 197u + b[6];
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].x) * 3u;
    r1 += uint(dst[j].x) * 3u;
    r0 += uint(src[i].y) * 5u;
    r1 += uint(dst[j].y) * 5u;
    r0 += uint(src[i].z) * 7u;
    r1 += uint(dst[j].z) * 7u;
    r0 += uint(src[i].tag) * 11u;
    r1 += uint(dst[j].tag) * 11u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S12 *src = reinterpret_cast<device const S12 *>(a);
    device S12 *dst = reinterpret_cast<device S12 *>(s);
    uint i = (c * 3u + (a[66] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S12 t = src[i];
    t.v[1].z += 60000u + c * 271u;
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v[0].x) * 3u;
    r1 += uint(dst[j].v[0].x) * 3u;
    r0 += uint(src[i].v[0].y) * 5u;
    r1 += uint(dst[j].v[0].y) * 5u;
    r0 += uint(src[i].v[0].z) * 7u;
    r1 += uint(dst[j].v[0].z) * 7u;
    r0 += uint(src[i].v[1].x) * 11u;
    r1 += uint(dst[j].v[1].x) * 11u;
    r0 += uint(src[i].v[1].y) * 13u;
    r1 += uint(dst[j].v[1].y) * 13u;
    r0 += uint(src[i].v[1].z) * 17u;
    r1 += uint(dst[j].v[1].z) * 17u;
    r0 += uint(src[i].tag) * 19u;
    r1 += uint(dst[j].tag) * 19u;
    r0 += uint(src[i].tail) * 23u;
    r1 += uint(dst[j].tail) * 23u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S13 *src = reinterpret_cast<device const S13 *>(a);
    device S13 *dst = reinterpret_cast<device S13 *>(s);
    uint i = (c + (b[23] >> 2)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S13 t = src[i];
    t.v[4] = uchar(uint(t.v[4]) ^ (0xa5u + c * 13u));
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v[0]) * 3u;
    r1 += uint(dst[j].v[0]) * 3u;
    r0 += uint(src[i].v[1]) * 5u;
    r1 += uint(dst[j].v[1]) * 5u;
    r0 += uint(src[i].v[2]) * 7u;
    r1 += uint(dst[j].v[2]) * 7u;
    r0 += uint(src[i].v[3]) * 11u;
    r1 += uint(dst[j].v[3]) * 11u;
    r0 += uint(src[i].v[4]) * 13u;
    r1 += uint(dst[j].v[4]) * 13u;
    r0 += uint(src[i].v[5]) * 17u;
    r1 += uint(dst[j].v[5]) * 17u;
    r0 += uint(src[i].p) * 19u;
    r1 += uint(dst[j].p) * 19u;
    r0 += uint(src[i].tag) * 23u;
    r1 += uint(dst[j].tag) * 23u;
    r0 += uint(src[i].q[0]) * 29u;
    r1 += uint(dst[j].q[0]) * 29u;
    r0 += uint(src[i].q[1]) * 31u;
    r1 += uint(dst[j].q[1]) * 31u;
    r0 += uint(src[i].q[2]) * 37u;
    r1 += uint(dst[j].q[2]) * 37u;
    r0 += uint(src[i].r) * 41u;
    r1 += uint(dst[j].r) * 41u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S14 *src = reinterpret_cast<device const S14 *>(a);
    device S14 *dst = reinterpret_cast<device S14 *>(s);
    uint i = (c * 5u + (a[77] & 7u)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S14 t = src[i];
    t.tag = ushort(uint(t.tag) + 3000u + c * 101u);
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].v[0]) * 3u;
    r1 += uint(dst[j].v[0]) * 3u;
    r0 += uint(src[i].v[1]) * 5u;
    r1 += uint(dst[j].v[1]) * 5u;
    r0 += uint(src[i].v[2]) * 7u;
    r1 += uint(dst[j].v[2]) * 7u;
    r0 += uint(src[i].v[3]) * 11u;
    r1 += uint(dst[j].v[3]) * 11u;
    r0 += uint(src[i].v[4]) * 13u;
    r1 += uint(dst[j].v[4]) * 13u;
    r0 += uint(src[i].tag) * 17u;
    r1 += uint(dst[j].tag) * 17u;
    r0 += uint(src[i].tail) * 19u;
    r1 += uint(dst[j].tail) * 19u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S15 *src = reinterpret_cast<device const S15 *>(a);
    device S15 *dst = reinterpret_cast<device S15 *>(s);
    uint i = (c + (b[29] >> 4)) & 7u;
    uint j = (i ^ (1u + c)) & 7u;
    S15 t = src[i];
    t.w.y = ushort(uint(t.w.y) ^ (0x5a5au + c * 257u));
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].x) * 3u;
    r1 += uint(dst[j].x) * 3u;
    r0 += uint(src[i].v.x) * 5u;
    r1 += uint(dst[j].v.x) * 5u;
    r0 += uint(src[i].v.y) * 7u;
    r1 += uint(dst[j].v.y) * 7u;
    r0 += uint(src[i].v.z) * 11u;
    r1 += uint(dst[j].v.z) * 11u;
    r0 += uint(src[i].v.w) * 13u;
    r1 += uint(dst[j].v.w) * 13u;
    r0 += uint(src[i].w.x) * 17u;
    r1 += uint(dst[j].w.x) * 17u;
    r0 += uint(src[i].w.y) * 19u;
    r1 += uint(dst[j].w.y) * 19u;
    r0 += uint(src[i].tag) * 23u;
    r1 += uint(dst[j].tag) * 23u;
    o[0] = r0;
    o[1] = r1;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S16 *src = reinterpret_cast<device const S16 *>(a);
    device S16 *dst = reinterpret_cast<device S16 *>(s);
    uint i = (c + (a[88] & 3u)) & 3u;
    uint j = (i + 1u + (c & 1u)) & 3u;
    S16 t = src[i];
    t.v[1].inr.y += 8000u + c * 157u + b[8];
    dst[j] = t;
    uint r0 = 17u;
    uint r1 = 29u;
    r0 += uint(src[i].head) * 3u;
    r1 += uint(dst[j].head) * 3u;
    r0 += uint(src[i].v[0].inr.x) * 5u;
    r1 += uint(dst[j].v[0].inr.x) * 5u;
    r0 += uint(src[i].v[0].inr.y) * 7u;
    r1 += uint(dst[j].v[0].inr.y) * 7u;
    r0 += uint(src[i].v[0].tag) * 11u;
    r1 += uint(dst[j].v[0].tag) * 11u;
    r0 += uint(src[i].v[1].inr.x) * 13u;
    r1 += uint(dst[j].v[1].inr.x) * 13u;
    r0 += uint(src[i].v[1].inr.y) * 17u;
    r1 += uint(dst[j].v[1].inr.y) * 17u;
    r0 += uint(src[i].v[1].tag) * 19u;
    r1 += uint(dst[j].v[1].tag) * 19u;
    r0 += uint(src[i].tail) * 23u;
    r1 += uint(dst[j].tail) * 23u;
    o[0] = r0;
    o[1] = r1;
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

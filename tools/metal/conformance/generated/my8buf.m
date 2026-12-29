// my8buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{717926294u,2855958201u},{2704313524u,4289312762u},{3432466122u,305757883u},{1758206738u,235400720u}}},
{"q02",{{2370646273u,3424873787u},{306380441u,1501322102u},{3140504199u,2297524132u},{3819305833u,3840769139u}}},
{"q03",{{3208764548u,338149610u},{3242129790u,3308640803u},{998189089u,3486745143u},{831773423u,4092653470u}}},
{"q04",{{3292146656u,1459636257u},{627806655u,1907316839u},{1763182017u,1082104749u},{3964481440u,1424658152u}}},
{"q05",{{536777907u,127896777u},{2695896744u,633031372u},{2068640194u,357971346u},{3919820494u,3541589075u}}},
{"q06",{{385687864u,3875303064u},{2003450843u,4135089916u},{2168054669u,4078427949u},{1836580938u,1743149452u}}},
{"q07",{{4251878747u,672643993u},{532172747u,1370736040u},{4050880257u,2090720238u},{3456036328u,423087109u}}},
{"q08",{{589458889u,4191141988u},{1614920420u,3029890156u},{228254369u,659769948u},{310894341u,1953613139u}}},
{"q09",{{3492262392u,4290305941u},{548371237u,921876310u},{4209314461u,3663119167u},{2144176738u,2169325881u}}},
{"q10",{{33022860u,4104427440u},{374594282u,640541627u},{3063813730u,1974821656u},{1683091404u,2792832315u}}},
{"q11",{{1464233130u,1964385456u},{3832136383u,1303777189u},{1413758041u,1845893067u},{2298212283u,244906657u}}},
{"q12",{{3699954417u,1299844869u},{320222381u,529774104u},{3870700050u,1617910786u},{705241049u,1873112u}}},
{"q13",{{1088690199u,1413531456u},{1536470191u,262604114u},{3999435678u,1083250876u},{2469923728u,3037366515u}}},
{"q14",{{2171547418u,1915949461u},{89615274u,553988995u},{575785172u,1370118866u},{4284795267u,1141228896u}}},
{"q15",{{4229590374u,1599710998u},{1213773025u,2372581168u},{1566825279u,3913763919u},{3806174470u,63558363u}}},
{"q16",{{2123035517u,1932996019u},{3889353186u,160143205u},{1257260647u,124041937u},{1806178123u,3989258617u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct I01 { long x; ulong y; };
struct S01 { I01 inr; ulong arr[3]; long tag; };
struct I02 { ulong v[4]; long s; };
struct S02 { I02 items[2]; ulong tail; };
struct I03 { long v[3]; };
struct M03 { I03 inr; ulong w[2]; };
struct S03 { M03 mids[2]; long tag; };
struct I04 { ulong p; long q; ulong r; };
struct S04 { I04 arr[3]; long tail; };
struct I05 { long arr[5]; ulong seed; };
struct S05 { ulong head; I05 inr; long tail; };
struct I06 { ulong v[2]; long w[2]; };
struct S06 { I06 x; I06 y; ulong arr[2]; };
struct I07 { ulong v[3]; };
struct M07 { I07 inr; long s; };
struct S07 { M07 arr[2]; ulong tail[2]; };
struct I08 { long x; ulong arr[3]; };
struct S08 { I08 inr; ulong tail; long tag; };
struct I09 { ulong v[2]; long s; };
struct S09 { I09 inr; ulong arr[2]; };
struct I10 { long v[4]; ulong seed; };
struct S10 { I10 inr; long tail; };
struct I11 { long v[3]; ulong w[3]; };
struct S11 { ulong head; I11 arr[2]; };
struct I12 { ulong p; ulong q; long s; };
struct S12 { I12 inr; ulong arr[4]; };
struct S13 { ulong v[2][3]; long s[2]; };
struct I14 { long v[2]; ulong seed; };
struct S14 { I14 arr[3]; ulong m[2][2]; };
struct I15 { ulong v[3]; long s; };
struct M15 { I15 left; I15 right; };
struct S15 { M15 mid; ulong tail; };
struct I16 { long v[2]; ulong w[2]; };
struct M16 { I16 arr[2]; ulong seed; };
struct S16 { M16 mid; long tag; ulong tail[2]; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S01 x; x.inr.x = long(a[3 + c]) - 100; x.inr.y = ulong(b[2 + c]) * 0x100000001UL;
    for (uint i = 0; i < 3; i++) x.arr[i] = ulong(b[i * 7 + c]) * 2654435761UL + ulong(a[i * 31 + c]);
    x.tag = -long(b[10 + c]) + long(a[50 + c]);
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (ulong(x.inr.x)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.inr.y) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.tag)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S02 x; for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 4; j++) x.items[i].v[j] = ulong(b[i * 16 + j * 3 + c]) * 0x9e3779b1UL + ulong(a[i * 40 + j * 9 + c]); x.items[i].s = long(a[i * 70 + c]) - 128; }
    x.tail = ulong(b[40 + c]) << 33 ^ ulong(b[41 + c]);
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.items[0].v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.items[0].v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.items[0].v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.items[0].v[3]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.items[1].v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.items[1].v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.items[1].v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.items[1].v[3]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.items[0].s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.items[1].s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.tail) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S03 x; for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 3; j++) x.mids[i].inr.v[j] = long(b[i * 20 + j * 5 + c]) - 20000; for (uint j = 0; j < 2; j++) x.mids[i].w[j] = ulong(a[i * 90 + j * 37 + c]) * 0x2545f4914f6cdd1dUL; } x.tag = long(a[200 + c]) - 90;
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (ulong(x.mids[0].inr.v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.mids[0].inr.v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.mids[0].inr.v[2])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.mids[1].inr.v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.mids[1].inr.v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.mids[1].inr.v[2])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.mids[0].w[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.mids[0].w[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.mids[1].w[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.mids[1].w[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.tag)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S04 *d = reinterpret_cast<device S04 *>(s);
    for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 3; j++) { d[i].arr[j].p = ulong(b[i * 24 + j * 6 + c]) * 0x1000193UL; d[i].arr[j].q = long(a[i * 100 + j * 23 + c]) - 77; d[i].arr[j].r = ulong(b[j * 11 + c]) << (17 + i * 9 + j); } d[i].tail = -long(b[i * 13 + c]); }
    S04 x = d[1]; S04 y = d[0];
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.arr[0].p) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1].p) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[2].p) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.arr[0].q)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[1].q)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[2].q)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (y.arr[0].r) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.arr[1].r) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.arr[2].r) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.tail)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(y.tail)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S05 x; x.head = ulong(b[5 + c]) * 0xd6e8feb86659fd93UL; for (uint i = 0; i < 5; i++) x.inr.arr[i] = long(a[i * 41 + c]) * 1000 - long(b[i * 9 + c]); x.inr.seed = ulong(b[55 + c]) << 40; x.tail = long(c) * 1234567 - 999;
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.head) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.arr[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.arr[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.inr.arr[2])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.arr[3])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.arr[4])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.inr.seed) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.tail)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S06 x; for (uint i = 0; i < 2; i++) { x.x.v[i] = ulong(b[i * 17 + c]) * 1099511628211UL; x.x.w[i] = long(a[i * 61 + c]) - 200; x.y.v[i] = ulong(a[i * 83 + c]) << (29 + i * 13); x.y.w[i] = -long(b[i * 19 + 3 + c]); x.arr[i] = x.x.v[i] ^ x.y.v[1 - i]; }
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.x.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.x.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.x.w[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.x.w[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.y.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.y.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.y.w[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.y.w[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S07 x; for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 3; j++) x.arr[i].inr.v[j] = ulong(b[(i * 3 + j) * 7 + c]) * 0x880355f21e6d1965UL; x.arr[i].s = long(a[i * 111 + c]) - 33; x.tail[i] = ulong(b[50 + i * 4 + c]) * 0x9fb21c651e98df25UL; }
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.arr[0].inr.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[0].inr.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[0].inr.v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[1].inr.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1].inr.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1].inr.v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.arr[0].s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[1].s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.tail[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.tail[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S08 x; x.inr.x = long(b[7 + c]) - 5000; for (uint i = 0; i < 3; i++) x.inr.arr[i] = ulong(a[i * 53 + c]) * 0x165667919e3779f9UL + ulong(b[i * 13 + c]); x.tail = ulong(b[33 + c]) << 32; x.tag = -long(a[9 + c]);
    device S08 *d = reinterpret_cast<device S08 *>(s + 64); *d = x; d->inr.arr[c & 1u] ^= 0xdeadbeefcafebabeUL; d->tag += long(c) * 17; S08 y = *d;
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (ulong(y.inr.x)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.inr.arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.inr.arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (y.inr.arr[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.tail) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(y.tag)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.tag)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S09 *d = reinterpret_cast<device S09 *>(s);
    for (uint i = 0; i < 3; i++) { for (uint j = 0; j < 2; j++) { d[i].inr.v[j] = ulong(b[i * 15 + j * 8 + c]) * 0x27d4eb2f165667c5UL; d[i].arr[j] = ulong(a[i * 67 + j * 29 + c]) << (11 + j * 21 + i); } d[i].inr.s = long(a[i * 43 + c]) - 160; }
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (d[2].inr.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[2].inr.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[1].inr.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (d[1].inr.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[0].inr.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[0].inr.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (d[0].arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[0].arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[1].arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (d[1].arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[2].arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (d[2].arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(d[0].inr.s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(d[1].inr.s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(d[2].inr.s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S10 x; for (uint i = 0; i < 4; i++) x.inr.v[i] = -long(b[i * 12 + c]) * 1000003 - long(a[i * 37 + c]); x.inr.seed = ulong(x.inr.v[c]) * 0x9e3779b97f4a7c15UL; x.tail = long(a[240 + c]) - 255;
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (ulong(x.inr.v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.v[2])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.inr.v[3])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.inr.seed) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.tail)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S11 x; x.head = ulong(b[60 - c]) * 0xbf58476d1ce4e5b9UL; for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 3; j++) { x.arr[i].v[j] = long(a[(i * 3 + j) * 29 + c]) - 128; x.arr[i].w[j] = ulong(b[(i * 3 + j) * 9 + c]) << (7 + j * 17); } }
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.head) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[0].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[0].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.arr[0].v[2])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[1].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[1].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.arr[1].v[2])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[0].w[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[0].w[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[0].w[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1].w[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1].w[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[1].w[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S12 x; x.inr.p = 0xfedcba9876543210UL ^ ulong(b[1 + c]); x.inr.q = 0x0123456789abcdefUL * ulong(a[17 + c] + 1); x.inr.s = -987654321L + long(b[c]); for (uint i = 0; i < 4; i++) x.arr[i] = (x.inr.p >> (i * 13)) * 0x94d049bb133111ebUL ^ ulong(b[i * 14 + c]);
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.inr.p) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.inr.q) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.inr.s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[3]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S13 x; for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 3; j++) x.v[i][j] = ulong(b[(i * 3 + j) * 8 + c]) * 0x2545f4914f6cdd1dUL + ulong(a[(i * 3 + j) * 31 + c]); x.s[i] = long(a[100 + i * 70 + c]) - 200; }
    device S13 *d = reinterpret_cast<device S13 *>(s + 32); *d = x; d->v[1][c & 1u] *= 0x9e3779b97f4a7c15UL; S13 y = *d;
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (y.v[0][0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.v[0][1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.v[0][2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (y.v[1][0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.v[1][1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.v[1][2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(y.s[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(y.s[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.v[0][0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S14 x; for (uint i = 0; i < 3; i++) { for (uint j = 0; j < 2; j++) x.arr[i].v[j] = long(b[i * 18 + j * 7 + c]) - 30000; x.arr[i].seed = ulong(a[i * 71 + c]) << (23 + i * 11); } for (uint i = 0; i < 2; i++) for (uint j = 0; j < 2; j++) x.m[i][j] = ulong(b[44 + i * 6 + j * 3 + c]) * 1099511628211UL;
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (ulong(x.arr[0].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[0].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[1].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.arr[1].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[2].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.arr[2].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.arr[0].seed) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[1].seed) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.arr[2].seed) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.m[0][0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.m[0][1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.m[1][0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.m[1][1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S15 *d = reinterpret_cast<device S15 *>(s);
    for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 3; j++) { d[i].mid.left.v[j] = ulong(b[i * 27 + j * 6 + c]) * 0x165667919e3779f9UL; d[i].mid.right.v[j] = ulong(a[i * 101 + j * 41 + c]) << (5 + j * 19); } d[i].mid.left.s = long(a[i * 59 + c]) - 90; d[i].mid.right.s = -long(b[i * 21 + c]); d[i].tail = ulong(b[57 - i * 5 - c]) * 0x9fb21c651e98df25UL; }
    S15 x = d[c & 1u]; S15 y = d[1 - (c & 1u)];
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (x.mid.left.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.mid.left.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.mid.left.v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (x.mid.right.v[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.mid.right.v[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.mid.right.v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.mid.left.s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(x.mid.right.s)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (x.tail) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (y.tail) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.mid.left.v[2]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S16 x; for (uint i = 0; i < 2; i++) { for (uint j = 0; j < 2; j++) { x.mid.arr[i].v[j] = long(a[(i * 2 + j) * 47 + c]) - 140; x.mid.arr[i].w[j] = ulong(b[(i * 2 + j) * 12 + c]) * 0x880355f21e6d1965UL; } x.tail[i] = ulong(b[52 + i * 5 + c]) << (31 + i * 7); } x.mid.seed = ulong(b[63 - c]) * 0x27d4eb2f165667c5UL; x.tag = -123456789L + long(c);
    device S16 *d = reinterpret_cast<device S16 *>(s + 96); *d = x; S16 y = *d; y.mid.arr[c & 1u].w[1] ^= y.mid.seed; y.tag += long(a[123 + c]);
    ulong h = 0xcbf29ce484222325UL ^ ulong(c + 1u);
    h ^= (ulong(y.mid.arr[0].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(y.mid.arr[0].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (ulong(y.mid.arr[1].v[0])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(y.mid.arr[1].v[1])) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.mid.arr[0].w[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.mid.arr[0].w[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (y.mid.arr[1].w[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.mid.arr[1].w[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.mid.seed) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(y.tag)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.tail[0]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h ^= (y.tail[1]) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0xbf58476d1ce4e5b9UL; h ^= h >> 27;
    h ^= (ulong(x.tag)) + 0x9e3779b97f4a7c15UL + (h << 6) + (h >> 2);
    h *= 0x94d049bb133111ebUL; h ^= h >> 31;
    o[0] = uint(h); o[1] = uint(h >> 32);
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

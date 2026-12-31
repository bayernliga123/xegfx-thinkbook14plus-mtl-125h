// mw5buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{3509908426u,2320959443u},{2015138512u,880384821u},{3326197949u,3065146699u},{1952885234u,2312012337u}}},
{"q02",{{2112367036u,989170515u},{1338356390u,861017890u},{2868287513u,596095426u},{1773063858u,3172881263u}}},
{"q03",{{3834276539u,2718984689u},{605094028u,2509765679u},{1488811893u,1818125316u},{2274059003u,1655108095u}}},
{"q04",{{2466576226u,1622978293u},{3422665026u,1955668602u},{2487913978u,2995515149u},{2177923144u,2721305731u}}},
{"q05",{{1188366471u,3676795335u},{1734027902u,98181262u},{3407389422u,4272511053u},{4240291483u,3317976331u}}},
{"q06",{{848397755u,3306391608u},{2084631720u,1931408109u},{2249007147u,2413864252u},{3042525013u,2534409964u}}},
{"q07",{{3934595880u,2452446718u},{1800738245u,2111024809u},{659280792u,1522820084u},{2371835545u,3948437859u}}},
{"q08",{{4160751245u,3862763292u},{4170839029u,3057237587u},{3822255153u,2528893038u},{3255895302u,1732960854u}}},
{"q09",{{1759071406u,1661826314u},{140897295u,3028774577u},{515382896u,1208931947u},{3499105682u,607558049u}}},
{"q10",{{536103903u,3867784362u},{3263883436u,3250555291u},{3651624666u,3820322628u},{2635369924u,3160244897u}}},
{"q11",{{2136553016u,937789906u},{4057195742u,3726495854u},{59753971u,3427763597u},{4209770u,46402991u}}},
{"q12",{{294517233u,284397709u},{3906905069u,2537274749u},{1601760705u,2334458405u},{2295201137u,2073660960u}}},
{"q13",{{289055646u,2977279503u},{1555604494u,1990531677u},{1039383129u,1443086367u},{2668838700u,3604350110u}}},
{"q14",{{137292154u,1128250621u},{3668752424u,316320541u},{1221294142u,1756793866u},{1264415900u,74535772u}}},
{"q15",{{1287062268u,308937074u},{3212089759u,2158879561u},{3994941853u,3130066691u},{4135398543u,4288115939u}}},
{"q16",{{1394853053u,2283334713u},{3956008989u,1456006695u},{1420949853u,2030892431u},{2397723177u,3572878842u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S12a { uint x; uint y; uint z; };
struct S12b { ushort x; ushort y; uint z; ushort w; ushort v; };
struct S12c { uchar v[12]; };
struct S12d { int x; uint y; short z; ushort w; };
struct S12e { uchar t; packed_uchar3 v; uint x; uint y; };
struct S12f { packed_uint3 v; };
struct S20a { uint v[5]; };
struct S20b { ushort v[10]; };
struct S20c { uchar x; uchar y; ushort z; uint p; uint q; uint r; ushort w; uchar u; uchar t; };
struct S20d { S12a x; uint y; uint z; };
struct S20e { int x; int y; uint z; float w; uint v; };
struct S20f { packed_uint3 v; uint x; uint y; };
struct S28a { uint v[7]; };
struct S28b { ushort v[14]; };
struct S28c { S12a x; uint y; S12a z; };
struct S28e { uint x; ushort y; ushort z; uchar p; uchar q; uchar r; uchar t; uint u; uint v; uint w; uint m; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S12a *src = reinterpret_cast<device S12a *>(s + 0u);
  device S12a *dst = reinterpret_cast<device S12a *>(s + 128u);
  for (uint i = 0u; i < 6u; i++) {
    S12a tmp;
    tmp.x = b[(i * 3u + c) & 63u] + uint(a[(i * 5u + c * 7u + 1u) & 255u]);
    tmp.y = b[(i * 7u + c * 3u + 9u) & 63u] ^ (uint(a[(i * 11u + 4u) & 255u]) << 8u);
    tmp.z = b[(i * 13u + 20u) & 63u] + c * 100000u + i;
    src[i] = tmp;
  }
  for (uint i = 0u; i < 6u; i++) dst[i] = src[i];
  uint h = 522970228u ^ (c * 16777619u);
  for (uint j = 0u; j < 72u; j++) h = (h ^ uint(s[128u + j])) * 16777619u;
  uint g = 8919u + c * 131u;
  for (uint j = 0u; j < 72u; j++) { g = g * 31u + uint(s[128u + 71u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S12b *src = reinterpret_cast<device S12b *>(s + 16u);
  device S12b *dst = reinterpret_cast<device S12b *>(s + 160u);
  for (uint i = 0u; i < 8u; i++) {
    S12b tmp;
    tmp.x = ushort(b[(i * 3u + c) & 63u] + uint(a[(i * 7u + 2u) & 255u]));
    tmp.y = ushort(uint(a[(i * 13u + c * 17u) & 255u]) * 257u + i);
    tmp.z = b[(i * 11u + 5u) & 63u] ^ (uint(a[(i * 3u + 40u) & 255u]) << 16u);
    tmp.w = ushort(b[(i * 5u + 31u) & 63u] >> 2u);
    tmp.v = ushort(uint(a[(i * 19u + c * 3u + 8u) & 255u]) + 40000u);
    src[i] = tmp;
  }
  for (uint j = 0u; j < 96u; j++) s[160u + j] = uchar(0x3Cu ^ j);
  for (uint i = 0u; i < 8u; i++) dst[i] = src[7u - i];
  uint h = 3178393255u ^ (c * 16777619u);
  for (uint j = 0u; j < 96u; j++) h = (h ^ uint(s[160u + j])) * 16777619u;
  uint g = 16838u + c * 131u;
  for (uint j = 0u; j < 96u; j++) { g = g * 31u + uint(s[160u + 95u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S12c *src = reinterpret_cast<device S12c *>(s + 32u);
  device S12c *dst = reinterpret_cast<device S12c *>(s + 176u);
  for (uint i = 0u; i < 5u; i++) {
    S12c tmp;
    for (uint j = 0u; j < 12u; j++) tmp.v[j] = uchar(a[(i * 12u + j + c * 29u) & 255u] ^ uchar(j * 17u + i));
    src[i] = tmp;
  }
  for (uint i = 0u; i < 5u; i++) dst[i] = src[(i * 2u) % 5u];
  uint h = 1538978006u ^ (c * 16777619u);
  for (uint j = 0u; j < 60u; j++) { h ^= uint(s[176u + j]); h = ((h << 5u) | (h >> 27u)) * 16777619u; }
  uint g = 24757u + c * 131u;
  for (uint j = 0u; j < 60u; j++) { g = g * 31u + uint(s[176u + 59u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S12d *src = reinterpret_cast<device S12d *>(s + 0u);
  device S12d *dst = reinterpret_cast<device S12d *>(s + 144u);
  for (uint i = 0u; i < 7u; i++) {
    S12d tmp;
    tmp.x = int(b[(i * 7u + c * 2u) & 63u]) - 20000;
    tmp.y = b[(i * 3u + 44u) & 63u] + uint(a[(i * 9u + c) & 255u]) * 1000u;
    tmp.z = short(int(a[(i * 15u + 6u) & 255u]) - 120);
    tmp.w = ushort(uint(a[(i * 21u + c * 11u) & 255u]) * 131u);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 7u; i++) dst[i] = src[6u - i];
  uint h = 4190206721u ^ (c * 16777619u);
  for (uint j = 0u; j < 84u; j++) h = (h ^ uint(s[144u + j])) * 16777619u;
  uint g = 32676u + c * 131u;
  for (uint j = 0u; j < 84u; j++) { g = g * 31u + uint(s[144u + 83u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S12e *src = reinterpret_cast<device S12e *>(s + 0u);
  device S12e *mid = reinterpret_cast<device S12e *>(s + 80u);
  device S12e *dst = reinterpret_cast<device S12e *>(s + 160u);
  for (uint i = 0u; i < 6u; i++) {
    S12e tmp;
    tmp.t = uchar(a[(i * 7u + c * 13u) & 255u] ^ 0x5Au);
    tmp.v = packed_uchar3(a[(i * 3u + 10u) & 255u], a[(i * 5u + 20u + c) & 255u], a[(i * 11u + 30u) & 255u]);
    tmp.x = b[(i * 9u + 3u) & 63u] + i * 7u;
    tmp.y = b[(i * 4u + c * 6u + 50u) & 63u] ^ uint(a[(i + 99u) & 255u]);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 6u; i++) mid[i] = src[i];
  for (uint i = 0u; i < 6u; i++) dst[i] = mid[(i + 1u) % 6u];
  uint h = 2517237168u ^ (c * 16777619u);
  for (uint j = 0u; j < 72u; j++) h = (h ^ uint(s[160u + j])) * 16777619u;
  uint g = 40595u + c * 131u;
  for (uint j = 0u; j < 72u; j++) { g = g * 31u + uint(s[160u + 71u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S12f *src = reinterpret_cast<device S12f *>(s + 0u);
  device S12f *dst = reinterpret_cast<device S12f *>(s + 128u);
  for (uint i = 0u; i < 8u; i++) {
    S12f tmp;
    tmp.v = packed_uint3(b[(i * 3u + c) & 63u], b[(i * 8u + 17u) & 63u] + uint(a[(i * 6u) & 255u]), b[(i * 12u + 33u) & 63u] ^ (c << 20u));
    src[i] = tmp;
  }
  for (uint j = 0u; j < 96u; j++) s[128u + j] = uchar(0x3Cu ^ j);
  for (uint i = 0u; i < 8u; i++) dst[i] = src[(i + c) % 8u];
  uint h = 877676515u ^ (c * 16777619u);
  for (uint j = 0u; j < 96u; j++) { h ^= uint(s[128u + j]); h = ((h << 5u) | (h >> 27u)) * 16777619u; }
  uint g = 48514u + c * 131u;
  for (uint j = 0u; j < 96u; j++) { g = g * 31u + uint(s[128u + 95u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S20a *src = reinterpret_cast<device S20a *>(s + 0u);
  device S20a *dst = reinterpret_cast<device S20a *>(s + 128u);
  for (uint i = 0u; i < 4u; i++) {
    S20a tmp;
    for (uint j = 0u; j < 5u; j++) tmp.v[j] = b[(i * 5u + j + c * 7u) & 63u] + uint(a[(i * 17u + j * 9u) & 255u]) * (j + 3u);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 4u; i++) dst[i] = src[i];
  uint h = 3533229586u ^ (c * 16777619u);
  for (uint j = 0u; j < 80u; j++) h = (h ^ uint(s[128u + j])) * 16777619u;
  uint g = 56433u + c * 131u;
  for (uint j = 0u; j < 80u; j++) { g = g * 31u + uint(s[128u + 79u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S20b *src = reinterpret_cast<device S20b *>(s + 20u);
  device S20b *dst = reinterpret_cast<device S20b *>(s + 152u);
  for (uint i = 0u; i < 5u; i++) {
    S20b tmp;
    for (uint j = 0u; j < 10u; j++) tmp.v[j] = ushort(b[(i * 10u + j + c) & 63u] + uint(a[(i * 23u + j * 7u) & 255u]) * 37u);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 5u; i++) dst[i] = src[(i * 2u) % 5u];
  uint h = 1890013261u ^ (c * 16777619u);
  for (uint j = 0u; j < 100u; j++) h = (h ^ uint(s[152u + j])) * 16777619u;
  uint g = 64352u + c * 131u;
  for (uint j = 0u; j < 100u; j++) { g = g * 31u + uint(s[152u + 99u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S20c *src = reinterpret_cast<device S20c *>(s + 40u);
  device S20c *dst = reinterpret_cast<device S20c *>(s + 160u);
  for (uint i = 0u; i < 4u; i++) {
    S20c tmp;
    tmp.x = a[(i * 7u + c * 19u) & 255u];
    tmp.y = uchar(a[(i * 11u + 3u) & 255u] + 0x40u);
    tmp.z = ushort(b[(i * 3u + 8u) & 63u]);
    tmp.p = b[(i * 13u + c) & 63u];
    tmp.q = b[(i * 6u + 27u) & 63u] ^ (uint(a[(i * 4u + 60u) & 255u]) << 12u);
    tmp.r = b[(i * 17u + 41u) & 63u] + c * 12345u;
    tmp.w = ushort(uint(a[(i * 29u + 1u) & 255u]) * 251u);
    tmp.u = uchar(a[(i * 31u + c * 5u) & 255u] ^ 0xA5u);
    tmp.t = a[(i * 37u + 77u) & 255u];
    src[i] = tmp;
  }
  for (uint j = 0u; j < 80u; j++) s[160u + j] = uchar(0x3Cu ^ j);
  for (uint i = 0u; i < 4u; i++) dst[i] = src[3u - i];
  uint h = 250600188u ^ (c * 16777619u);
  for (uint j = 0u; j < 80u; j++) { h ^= uint(s[160u + j]); h = ((h << 5u) | (h >> 27u)) * 16777619u; }
  uint g = 72271u + c * 131u;
  for (uint j = 0u; j < 80u; j++) { g = g * 31u + uint(s[160u + 79u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S20d *src = reinterpret_cast<device S20d *>(s + 0u);
  device S20d *mid = reinterpret_cast<device S20d *>(s + 64u);
  device S20d *dst = reinterpret_cast<device S20d *>(s + 128u);
  for (uint i = 0u; i < 3u; i++) {
    S20d tmp;
    tmp.x.x = b[(i * 7u + c) & 63u];
    tmp.x.y = b[(i * 11u + 14u) & 63u] + uint(a[(i * 8u) & 255u]);
    tmp.x.z = b[(i * 4u + 55u) & 63u] ^ (c << 24u);
    tmp.y = b[(i * 19u + 2u) & 63u];
    tmp.z = uint(a[(i * 14u + c * 23u) & 255u]) * 65537u + i;
    src[i] = tmp;
  }
  for (uint i = 0u; i < 3u; i++) mid[i] = src[i];
  for (uint i = 0u; i < 3u; i++) dst[i] = mid[2u - i];
  uint h = 2939575599u ^ (c * 16777619u);
  for (uint j = 0u; j < 60u; j++) h = (h ^ uint(s[128u + j])) * 16777619u;
  uint g = 80190u + c * 131u;
  for (uint j = 0u; j < 60u; j++) { g = g * 31u + uint(s[128u + 59u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S20e *src = reinterpret_cast<device S20e *>(s + 0u);
  device S20e *dst = reinterpret_cast<device S20e *>(s + 140u);
  for (uint i = 0u; i < 5u; i++) {
    S20e tmp;
    tmp.x = int(b[(i * 9u + c * 4u) & 63u]) - 30000;
    tmp.y = int(uint(a[(i * 7u + 12u) & 255u]) * 100u) - 12000;
    tmp.z = b[(i * 5u + 36u) & 63u];
    tmp.w = float(int(a[(i * 13u + c * 7u + 5u) & 255u]) - 100) * 0.5f;
    tmp.v = b[(i * 15u + 48u) & 63u] ^ uint(a[(i * 3u + 88u) & 255u]);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 5u; i++) dst[i] = src[(i + 1u) % 5u];
  uint h = 1300146014u ^ (c * 16777619u);
  for (uint j = 0u; j < 100u; j++) h = (h ^ uint(s[140u + j])) * 16777619u;
  uint g = 88109u + c * 131u;
  for (uint j = 0u; j < 100u; j++) { g = g * 31u + uint(s[140u + 99u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S20f *src = reinterpret_cast<device S20f *>(s + 80u);
  device S20f *dst = reinterpret_cast<device S20f *>(s + 176u);
  for (uint i = 0u; i < 4u; i++) {
    S20f tmp;
    tmp.v = packed_uint3(b[(i * 6u + c * 3u) & 63u], b[(i * 10u + 21u) & 63u], b[(i * 14u + 39u) & 63u] + uint(a[(i * 9u + 4u) & 255u]));
    tmp.x = b[(i * 18u + 7u) & 63u];
    tmp.y = uint(a[(i * 16u + c * 31u) & 255u]) * 4099u;
    src[i] = tmp;
  }
  for (uint i = 0u; i < 4u; i++) dst[i] = src[(i + c) % 4u];
  uint h = 3951372681u ^ (c * 16777619u);
  for (uint j = 0u; j < 80u; j++) { h ^= uint(s[176u + j]); h = ((h << 5u) | (h >> 27u)) * 16777619u; }
  uint g = 96028u + c * 131u;
  for (uint j = 0u; j < 80u; j++) { g = g * 31u + uint(s[176u + 79u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S28a *src = reinterpret_cast<device S28a *>(s + 0u);
  device S28a *dst = reinterpret_cast<device S28a *>(s + 128u);
  for (uint i = 0u; i < 3u; i++) {
    S28a tmp;
    for (uint j = 0u; j < 7u; j++) tmp.v[j] = b[(i * 7u + j + c * 11u) & 63u] ^ (uint(a[(i * 19u + j * 13u) & 255u]) << (j & 15u));
    src[i] = tmp;
  }
  for (uint j = 0u; j < 84u; j++) s[128u + j] = uchar(0x3Cu ^ j);
  for (uint i = 0u; i < 3u; i++) dst[i] = src[i];
  uint h = 2311958584u ^ (c * 16777619u);
  for (uint j = 0u; j < 84u; j++) h = (h ^ uint(s[128u + j])) * 16777619u;
  uint g = 103947u + c * 131u;
  for (uint j = 0u; j < 84u; j++) { g = g * 31u + uint(s[128u + 83u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S28b *src = reinterpret_cast<device S28b *>(s + 28u);
  device S28b *dst = reinterpret_cast<device S28b *>(s + 144u);
  for (uint i = 0u; i < 4u; i++) {
    S28b tmp;
    for (uint j = 0u; j < 14u; j++) tmp.v[j] = ushort(b[(i * 14u + j + c * 5u) & 63u] + uint(a[(i * 27u + j * 11u) & 255u]) * 91u);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 4u; i++) dst[i] = src[3u - i];
  uint h = 638859883u ^ (c * 16777619u);
  for (uint j = 0u; j < 112u; j++) h = (h ^ uint(s[144u + j])) * 16777619u;
  uint g = 111866u + c * 131u;
  for (uint j = 0u; j < 112u; j++) { g = g * 31u + uint(s[144u + 111u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S28c *src = reinterpret_cast<device S28c *>(s + 0u);
  device S28c *mid = reinterpret_cast<device S28c *>(s + 84u);
  device S28c *dst = reinterpret_cast<device S28c *>(s + 168u);
  for (uint i = 0u; i < 3u; i++) {
    S28c tmp;
    tmp.x.x = b[(i * 11u + c) & 63u];
    tmp.x.y = b[(i * 7u + 23u) & 63u];
    tmp.x.z = uint(a[(i * 10u + 15u) & 255u]) * 8191u;
    tmp.y = b[(i * 13u + 46u) & 63u] + c;
    tmp.z.x = b[(i * 17u + 4u) & 63u];
    tmp.z.y = b[(i * 3u + c * 9u + 58u) & 63u];
    tmp.z.z = uint(a[(i * 22u + 66u) & 255u]) ^ (i << 20u);
    src[i] = tmp;
  }
  for (uint i = 0u; i < 3u; i++) mid[i] = src[i];
  for (uint i = 0u; i < 3u; i++) dst[i] = mid[(i * 2u) % 3u];
  uint h = 3294411930u ^ (c * 16777619u);
  for (uint j = 0u; j < 84u; j++) { h ^= uint(s[168u + j]); h = ((h << 5u) | (h >> 27u)) * 16777619u; }
  uint g = 119785u + c * 131u;
  for (uint j = 0u; j < 84u; j++) { g = g * 31u + uint(s[168u + 83u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
  device S28e *src = reinterpret_cast<device S28e *>(s + 56u);
  device S28e *dst = reinterpret_cast<device S28e *>(s + 160u);
  for (uint i = 0u; i < 3u; i++) {
    S28e tmp;
    tmp.x = b[(i * 8u + c * 6u) & 63u];
    tmp.y = ushort(b[(i * 12u + 9u) & 63u]);
    tmp.z = ushort(uint(a[(i * 18u + 7u) & 255u]) * 173u);
    tmp.p = a[(i * 6u + c * 17u) & 255u];
    tmp.q = uchar(a[(i * 14u + 21u) & 255u] ^ 0x3Cu);
    tmp.r = a[(i * 20u + 33u) & 255u];
    tmp.t = uchar(a[(i * 26u + 45u) & 255u] + i);
    tmp.u = b[(i * 16u + 18u) & 63u];
    tmp.v = b[(i * 4u + 52u) & 63u] ^ (uint(a[(i * 5u + 90u) & 255u]) << 9u);
    tmp.w = b[(i * 20u + 29u) & 63u];
    tmp.m = uint(a[(i * 30u + c * 41u) & 255u]) * 257u + 5u;
    src[i] = tmp;
  }
  for (uint i = 0u; i < 3u; i++) dst[i] = src[2u - i];
  uint h = 1651181269u ^ (c * 16777619u);
  for (uint j = 0u; j < 84u; j++) h = (h ^ uint(s[160u + j])) * 16777619u;
  uint g = 127704u + c * 131u;
  for (uint j = 0u; j < 84u; j++) { g = g * 31u + uint(s[160u + 83u - j]) + j; g ^= g << 7u; }
  o[0] = h;
  o[1] = g ^ (h >> 16u);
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

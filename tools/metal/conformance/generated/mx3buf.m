// mx3buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{45063u,16845u},{40969u,4538u},{30992u,30746u},{57135u,61402u}}},
{"q02",{{550334u,2361299258u},{2868758u,2887167016u},{36902u,2099682342u},{898907u,2254151921u}}},
{"q03",{{15030u,32927u},{31978u,696846u},{15390u,311677u},{32338u,975596u}}},
{"q04",{{133333u,2478726u},{89066u,1504696u},{91285u,1812582u},{78662u,3480802u}}},
{"q05",{{92864u,38057967u},{60340u,35328418u},{46250u,33597219u},{40668u,32329120u}}},
{"q06",{{170061u,12848269u},{3110u,526314u},{350167u,6824867u},{26478u,11935754u}}},
{"q07",{{12582u,25560u},{72228u,32166u},{20126u,23704u},{37812u,34222u}}},
{"q08",{{141586u,144117280u},{118699u,129814795u},{95821u,115586029u},{72974u,101611184u}}},
{"q09",{{14853u,73545u},{61908u,91284u},{61500u,96389u},{41474u,76241u}}},
{"q10",{{2458441u,16518793u},{647541u,16090694u},{994524u,577465u},{1581529u,16211095u}}},
{"q11",{{344848u,13179u},{51971u,7510u},{1659410u,32837u},{211602u,8708u}}},
{"q12",{{108192u,153272u},{112192u,149128u},{116192u,145944u},{120192u,140840u}}},
{"q13",{{488217u,121121100u},{477005u,75160872u},{453762u,248517639u},{441983u,200233278u}}},
{"q14",{{10743u,2506835u},{3071u,15364819u},{10032u,7815356u},{3694u,7434866u}}},
{"q15",{{72293u,10867075u},{72045u,11025319u},{72049u,11510995u},{72057u,11735671u}}},
{"q16",{{179911u,5763944u},{151636u,10904009u},{81893u,8565282u},{53612u,7482189u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct UCell { uint x; uint y; uint z; uint w; };
struct WCell { ushort p; ushort q; ushort r; ushort t; uint tag; };
struct BCell { uchar v[8]; uint tag; };
struct MCell { uint x; ushort p; ushort q; uchar v[4]; uint y; };
struct NCell { ushort p; ushort q; uint x; ushort r; ushort t; uint y; };
struct PCell { uchar head; uchar mid; ushort p; uint x; ushort q; ushort r; };
struct QCell { uint x; uchar v[4]; ushort p; ushort q; uint y; };
struct RCell { ushort v[6]; uint tag; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device UCell *cells = reinterpret_cast<device UCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].x = b[i + c] + i; cells[i].y = b[10u + i] + c; cells[i].z = b[20u + i] ^ uint(a[i * 3u + c]); cells[i].w = b[30u + i] + i * 7u; }
    uint idx = uint(a[11u + c]) & 7u; uint sel = uint(a[41u + c]) & 3u;
    device uint *up = reinterpret_cast<device uint *>(cells); up += idx * 4u + sel; uint v = *up;
    uint other = cells[(idx + 5u) & 7u].z;
    device uint *up2 = reinterpret_cast<device uint *>(cells); up2[idx * 4u + 1u] = v ^ 4660u ^ other;
    o[0] = v + other; o[1] = cells[idx].y + cells[(idx + 1u) & 7u].x;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device WCell *cells = reinterpret_cast<device WCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].p = ushort(b[i] + i * 131u + c); cells[i].q = ushort(b[10u + i] + uint(a[i + c])); cells[i].r = ushort(i * 977u + 55u + c); cells[i].t = ushort(b[20u + i] >> 3); cells[i].tag = b[30u + i] + i; }
    uint idx = uint(a[17u + c]) & 7u; uint sel = uint(a[53u + c]) & 3u;
    device ushort *wp = reinterpret_cast<device ushort *>(cells); wp += idx * 6u + sel; uint v = uint(*wp);
    uint other = cells[(idx + 2u) & 7u].tag;
    device ushort *wp2 = reinterpret_cast<device ushort *>(cells); wp2[idx * 6u + 2u] = ushort(v + other);
    o[0] = v * 257u + other; o[1] = uint(cells[idx].r) * 65537u + uint(cells[(idx + 7u) & 7u].p);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device BCell *cells = reinterpret_cast<device BCell *>(s);
    for (uint i = 0u; i < 8u; i++) { for (uint j = 0u; j < 8u; j++) cells[i].v[j] = a[i * 16u + j * 2u + c]; cells[i].tag = b[i + 5u] + c; }
    uint idx = uint(a[23u + c]) & 7u; uint sel = uint(a[61u + c]) & 7u;
    device uchar *bp = reinterpret_cast<device uchar *>(cells); bp += idx * 12u + sel; uint v = uint(*bp);
    uint other = cells[(idx + 3u) & 7u].tag;
    device uchar *bp2 = reinterpret_cast<device uchar *>(cells); bp2[idx * 12u + 5u] = uchar(v + other);
    o[0] = v * 131u + other; o[1] = uint(cells[idx].v[5]) * 4099u + uint(cells[(idx + 1u) & 7u].v[sel]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device MCell *cells = reinterpret_cast<device MCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].x = b[i + c]; cells[i].p = ushort(i * 1234u + 77u + c); cells[i].q = ushort(b[10u + i] >> 2); for (uint j = 0u; j < 4u; j++) cells[i].v[j] = a[i * 9u + j + c]; cells[i].y = b[20u + i] + i * 31u; }
    uint idx = uint(a[29u + c]) & 7u; uint sel = uint(a[67u + c]) & 1u;
    device uint *up = reinterpret_cast<device uint *>(cells); up += idx * 4u + sel * 3u; uint v = *up;
    device ushort *wp = reinterpret_cast<device ushort *>(cells); uint wv = uint(wp[idx * 8u + 2u + (uint(a[71u + c]) & 1u)]);
    device uchar *bp = reinterpret_cast<device uchar *>(cells); uint bv = uint(bp[idx * 16u + 8u + (uint(a[73u + c]) & 3u)]);
    uint other = cells[(idx + 4u) & 7u].x;
    wp[idx * 8u + 3u] = ushort(wv + bv + other);
    o[0] = v + wv * 17u + bv; o[1] = uint(cells[idx].q) * 257u + other;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device NCell *cells = reinterpret_cast<device NCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].p = ushort(i * 771u + 13u + c); cells[i].q = ushort(b[i] >> 1); cells[i].x = b[10u + i] + c; cells[i].r = ushort(i * 331u + uint(a[i * 5u + c])); cells[i].t = ushort(b[20u + i] >> 4); cells[i].y = b[30u + i] ^ i; }
    uint idx = uint(a[31u + c]) & 7u; uint sel = uint(a[79u + c]) & 3u; uint off = sel < 2u ? sel : sel + 2u;
    device ushort *wp = reinterpret_cast<device ushort *>(cells); wp += idx * 8u + off; uint v = uint(*wp);
    device uint *up = reinterpret_cast<device uint *>(cells); uint yv = up[idx * 4u + 3u];
    uint other = cells[(idx + 6u) & 7u].x;
    device ushort *wp2 = reinterpret_cast<device ushort *>(cells); wp2[idx * 8u + 5u] = ushort(v + yv);
    o[0] = v * 19u + yv; o[1] = uint(cells[idx].t) * 1025u + other;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device PCell *cells = reinterpret_cast<device PCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].head = a[i * 7u + c]; cells[i].mid = a[i * 11u + 3u + c]; cells[i].p = ushort(i * 2003u + 9u); cells[i].x = b[i + 2u] + c; cells[i].q = ushort(b[10u + i] >> 3); cells[i].r = ushort(i * 613u + uint(a[i + c])); }
    uint idx = uint(a[37u + c]) & 7u; uint sel = uint(a[83u + c]) % 12u;
    device uchar *bp = reinterpret_cast<device uchar *>(cells); bp += idx * 12u + sel; uint v = uint(*bp);
    device ushort *wp = reinterpret_cast<device ushort *>(cells); uint wv = uint(wp[idx * 6u + 4u + (uint(a[89u + c]) & 1u)]);
    uint other = cells[(idx + 3u) & 7u].x;
    device uchar *bp2 = reinterpret_cast<device uchar *>(cells); bp2[idx * 12u] = uchar(v + wv + other);
    o[0] = v * 4099u + wv; o[1] = uint(cells[idx].head) * 65537u + other;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device QCell *cells = reinterpret_cast<device QCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].x = b[i + 1u] + c; for (uint j = 0u; j < 4u; j++) cells[i].v[j] = a[i * 13u + j * 3u + c]; cells[i].p = ushort(i * 1451u + 31u); cells[i].q = ushort(b[15u + i] >> 2); cells[i].y = b[25u + i] + i * 17u; }
    uint idx = uint(a[43u + c]) & 7u; uint sel = uint(a[97u + c]) & 1u;
    device uint *up = reinterpret_cast<device uint *>(cells); up += idx * 4u + sel * 3u; uint v = *up;
    device uchar *bp = reinterpret_cast<device uchar *>(cells); uint bv = uint(bp[idx * 16u + 4u + (uint(a[101u + c]) & 3u)]);
    uint other = uint(cells[(idx + 5u) & 7u].p) + uint(cells[(idx + 5u) & 7u].q);
    device uint *up2 = reinterpret_cast<device uint *>(cells); up2[idx * 4u + 3u] = v ^ bv ^ other;
    o[0] = v + bv * 257u; o[1] = cells[idx].y + other;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device RCell *cells = reinterpret_cast<device RCell *>(s);
    for (uint i = 0u; i < 8u; i++) { for (uint j = 0u; j < 6u; j++) cells[i].v[j] = ushort(i * 1009u + j * 257u + uint(a[j + c])); cells[i].tag = b[i + 7u] + c; }
    uint idx = uint(a[47u + c]) & 7u; uint sel = uint(a[103u + c]) % 6u;
    device ushort *wp = reinterpret_cast<device ushort *>(cells); wp += idx * 8u + sel; uint v = uint(*wp);
    device uchar *bp = reinterpret_cast<device uchar *>(cells); uint bv = uint(bp[idx * 16u + 12u + (uint(a[107u + c]) & 3u)]);
    uint other = cells[(idx + 2u) & 7u].tag;
    device ushort *wp2 = reinterpret_cast<device ushort *>(cells); wp2[idx * 8u + 4u] = ushort(v + bv + other);
    o[0] = v * 31u + bv; o[1] = uint(cells[idx].v[4]) * 8191u + other;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device UCell *cells = reinterpret_cast<device UCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].x = b[i * 3u + c] + uint(a[i * 17u + c]); cells[i].y = b[10u + i] ^ i; cells[i].z = b[20u + i] + c * 101u; cells[i].w = b[30u + i] + i * 13u; }
    uint seed = cells[2u + c].x; uint idx = (seed >> 3) & 7u; uint sel = (seed >> 7) & 3u;
    device uint *up = reinterpret_cast<device uint *>(cells); up += idx * 4u + sel; uint v = *up;
    uint other = cells[(idx + 4u) & 7u].w;
    device uint *up2 = reinterpret_cast<device uint *>(cells); up2[idx * 4u + 2u] = v + other + seed;
    o[0] = v ^ other; o[1] = cells[idx].z + cells[(idx + 1u) & 7u].y;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device WCell *cells = reinterpret_cast<device WCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].p = ushort(i * 887u + 41u); cells[i].q = ushort(b[i + c] >> 2); cells[i].r = ushort(i * 449u + uint(a[i * 3u + c])); cells[i].t = ushort(b[12u + i] >> 5); cells[i].tag = b[30u + i] + uint(a[i * 19u + c]) * 37u; }
    uint seed = cells[1u + c].tag; uint idx = (seed >> 4) & 7u; uint sel = (seed >> 9) & 3u;
    device ushort *wp = reinterpret_cast<device ushort *>(cells); wp += idx * 6u + sel; uint v = uint(*wp);
    uint other = cells[(idx + 5u) & 7u].tag;
    device ushort *wp2 = reinterpret_cast<device ushort *>(cells); wp2[idx * 6u] = ushort(v ^ other ^ seed);
    o[0] = v * 1031u + other; o[1] = uint(cells[idx].p) * 257u + uint(cells[(idx + 3u) & 7u].t);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device BCell *cells = reinterpret_cast<device BCell *>(s);
    for (uint i = 0u; i < 8u; i++) { for (uint j = 0u; j < 8u; j++) cells[i].v[j] = a[i * 21u + j * 5u + c]; cells[i].tag = b[i + 9u] ^ c; }
    uint seed = uint(cells[3u].v[2u + c]); uint idx = seed & 7u; uint sel = (seed >> 3) & 7u;
    device uchar *bp = reinterpret_cast<device uchar *>(cells); bp += idx * 12u + sel; uint v = uint(*bp);
    uint other = cells[(idx + 6u) & 7u].tag;
    device uchar *bp2 = reinterpret_cast<device uchar *>(cells); bp2[idx * 12u + 7u] = uchar(v + other + seed);
    o[0] = v * 8191u + other; o[1] = uint(cells[idx].v[7]) * 131u + uint(cells[(idx + 2u) & 7u].v[sel]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device MCell *cells = reinterpret_cast<device MCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].x = b[i + c] + i; cells[i].p = ushort(i * 1117u + 3u); cells[i].q = ushort(b[10u + i] >> 1); for (uint j = 0u; j < 4u; j++) cells[i].v[j] = a[i * 15u + j + c]; cells[i].y = b[20u + i] ^ i; }
    device uint *up = reinterpret_cast<device uint *>(cells);
    uint sum = 0u; uint msum = 0u;
    for (uint i = 0u; i < 8u; i++) { uint idx = uint(a[i * 7u + c]) & 7u; uint sel = uint(a[i * 11u + 5u + c]) & 1u; sum += up[idx * 4u + sel * 3u] + i; msum += uint(cells[(idx + 1u) & 7u].p) + uint(cells[(idx + 1u) & 7u].v[i & 3u]); }
    up[c * 4u] = sum ^ msum;
    o[0] = sum; o[1] = cells[c].x + msum;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device NCell *cells = reinterpret_cast<device NCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].p = ushort(i * 659u + 19u + c); cells[i].q = ushort(b[i] >> 3); cells[i].x = b[10u + i] + i; cells[i].r = ushort(i * 271u + uint(a[i + c])); cells[i].t = ushort(b[20u + i] >> 2); cells[i].y = b[30u + i] + c; }
    device ushort *wp = reinterpret_cast<device ushort *>(cells);
    uint sum = 0u; uint msum = 0u;
    for (uint i = 0u; i < 10u; i++) { uint idx = uint(a[i * 5u + 2u + c]) & 7u; uint sel = uint(a[i * 13u + 7u + c]) & 3u; uint off = sel < 2u ? sel : sel + 2u; sum += uint(wp[idx * 8u + off]) * (i + 1u); msum += cells[(idx + 3u) & 7u].y + uint(cells[(idx + 3u) & 7u].q); }
    wp[c * 8u + 4u] = ushort(sum + msum);
    o[0] = sum + msum; o[1] = uint(cells[c].r) * 4099u + msum;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device PCell *cells = reinterpret_cast<device PCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].head = a[i * 9u + c]; cells[i].mid = a[i * 17u + 1u + c]; cells[i].p = ushort(i * 1663u + 7u); cells[i].x = b[i + 3u] ^ c; cells[i].q = ushort(b[10u + i] >> 4); cells[i].r = ushort(i * 503u + uint(a[i * 2u + c])); }
    device uchar *bp = reinterpret_cast<device uchar *>(cells);
    uint sum = 0u; uint msum = 0u;
    for (uint i = 0u; i < 12u; i++) { uint idx = uint(a[i * 6u + 3u + c]) & 7u; uint sel = uint(a[i * 10u + 9u + c]) % 12u; sum += uint(bp[idx * 12u + sel]) * (i + 3u); msum += uint(cells[(idx + 2u) & 7u].q) + cells[(idx + 2u) & 7u].x; }
    bp[c * 12u + 1u] = uchar(sum + msum);
    o[0] = sum; o[1] = uint(cells[c].mid) * 65537u + msum;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device QCell *cells = reinterpret_cast<device QCell *>(s);
    for (uint i = 0u; i < 8u; i++) { cells[i].x = b[i + 4u] + c; for (uint j = 0u; j < 4u; j++) cells[i].v[j] = a[i * 19u + j * 2u + c]; cells[i].p = ushort(i * 1301u + 23u); cells[i].q = ushort(b[15u + i] >> 3); cells[i].y = b[25u + i] ^ i; }
    uint idx = uint(a[59u + c]) & 7u;
    cells[idx].x = b[40u + c] + uint(a[109u + c]);
    device uint *up = reinterpret_cast<device uint *>(cells); uint v = up[idx * 4u];
    device ushort *wp = reinterpret_cast<device ushort *>(cells); wp[idx * 8u + 4u] = ushort(v + uint(cells[(idx + 1u) & 7u].q));
    device uchar *bp = reinterpret_cast<device uchar *>(cells); bp[idx * 16u + 5u] = uchar(v >> 3);
    uint other = cells[(idx + 7u) & 7u].y;
    o[0] = v + other; o[1] = uint(cells[idx].p) * 257u + uint(cells[idx].v[1]) * 17u + uint(cells[(idx + 2u) & 7u].v[uint(a[113u + c]) & 3u]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device RCell *cells = reinterpret_cast<device RCell *>(s);
    for (uint i = 0u; i < 8u; i++) { for (uint j = 0u; j < 6u; j++) cells[i].v[j] = ushort(i * 2011u + j * 389u + uint(a[j * 3u + c])); cells[i].tag = b[i + 11u] + c * 7u; }
    uint idx = uint(a[63u + c]) & 7u; uint sel = uint(a[127u + c]) % 6u;
    device ushort *wp = reinterpret_cast<device ushort *>(cells); wp += idx * 8u + sel; uint v = uint(*wp);
    device uint *up = reinterpret_cast<device uint *>(cells); uint tv = up[idx * 4u + 3u];
    device uchar *bp = reinterpret_cast<device uchar *>(cells); uint bv = uint(bp[idx * 16u + sel * 2u + (uint(a[131u + c]) & 1u)]);
    uint other = uint(cells[(idx + 4u) & 7u].v[sel]) + cells[(idx + 4u) & 7u].tag;
    up[idx * 4u + 3u] = tv ^ v ^ bv;
    wp = reinterpret_cast<device ushort *>(cells); wp[idx * 8u] = ushort(other + v);
    o[0] = v * 17u + bv + tv; o[1] = cells[idx].tag + uint(cells[idx].v[0]) * 257u + other;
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

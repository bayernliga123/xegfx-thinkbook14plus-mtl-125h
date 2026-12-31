// txq1tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{22163u,20310u},{51388u,47376u},{55013u,48970u},{53614u,45988u}}},
{"q02",{{5066u,166u},{6388u,3470u},{8359u,4388u},{11116u,6942u}}},
{"q03",{{5357u,9599u},{1122u,247u},{4650u,8215u},{7248u,12552u}}},
{"q04",{{31915u,30990u},{222808u,222822u},{113053u,112854u},{112174u,111594u}}},
{"q05",{{55100u,42737u},{56683u,48916u},{67738u,37595u},{61969u,52406u}}},
{"q06",{{6014u,3993u},{19881u,25976u},{9566u,1289u},{9061u,1812u}}},
{"q07",{{4216u,7116u},{6309u,9712u},{4674u,7196u},{2643u,1786u}}},
{"q08",{{223978u,223045u},{108075u,107470u},{110826u,109254u},{116667u,115779u}}},
{"q09",{{20999u,20786u},{36063u,31917u},{55927u,46792u},{64367u,56643u}}},
{"q10",{{9585u,12901u},{10780u,14171u},{4397u,4805u},{17320u,19403u}}},
{"q11",{{7244u,8575u},{5087u,3503u},{5594u,3407u},{8946u,10321u}}},
{"q12",{{222602u,221666u},{216355u,211878u},{35940u,31564u},{113999u,109261u}}},
{"q13",{{38185u,29344u},{62851u,37766u},{51455u,49104u},{55925u,59230u}}},
{"q14",{{9049u,24006u},{13364u,14431u},{20479u,34227u},{5068u,4584u}}},
{"q15",{{5410u,2044u},{11792u,9835u},{15592u,13002u},{15713u,11703u}}},
{"q16",{{35912u,32578u},{26833u,23837u},{223311u,218805u},{33568u,27318u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct PU { texture2d<uint> p; texture2d<uint> q; uint n; };
struct PW { texture2d<uint, access::read_write> p; texture2d<uint, access::read_write> q; uint n; };
struct PF { texture2d<float> p; texture2d<float> q; uint n; };
struct PA { texture2d_array<uint> p; texture2d_array<uint> q; uint n; };
[[noinline]] uint2 hu2(PU v, uint k) {
    uint x = (v.n + k * 3u) & 7u;
    uint y = ((v.n >> 3) + k * 2u + 1u) & 7u;
    uint r = 0u;
    for (uint i = 0u; i < 3u; i++) {
        r += v.p.read(uint2((x + i) & 7u, y)).x;
        r += v.q.read(uint2(x, (y + i * 2u) & 7u)).x * (i + 2u);
    }
    return uint2(r + v.n * 3u + k, (r ^ (v.n << 1)) + k * 101u);
}
[[noinline]] uint2 hu1(PU v, uint k) {
    v.n = v.n + k * 17u + 5u;
    if ((k & 1u) == 0u) { v.p = v.q; } else { v.q = v.p; }
    return hu2(v, k + 1u);
}
[[noinline]] uint2 hw2(PW v, uint k) {
    uint x = (v.n + k) & 7u;
    uint y = ((v.n >> 4) + k * 3u) & 7u;
    uint r = v.p.read(uint2(x, y)).x + v.q.read(uint2(y, x)).x * 3u;
    r += v.p.read(uint2((x + 2u) & 7u, (y + 1u) & 7u)).x * 5u;
    r += v.q.read(uint2((y + 3u) & 7u, (x + 1u) & 7u)).x * 7u;
    return uint2(r + v.n, (r * 2u) ^ (v.n + k * 31u));
}
[[noinline]] uint2 hw1(PW v, uint k) {
    v.n = v.n ^ (k * 41u + 9u);
    if ((k & 2u) == 0u) { v.q = v.p; } else { v.p = v.q; }
    return hw2(v, k + 2u);
}
[[noinline]] uint2 hf2(PF v, uint k) {
    uint x = (v.n + k) & 3u;
    uint y = ((v.n >> 2) + k) & 3u;
    float4 f = v.p.read(uint2(x, y));
    float4 g = v.q.read(uint2(y, x));
    uint r = uint(f.x) + uint(f.y) * 10u + uint(f.z) * 100u;
    r += uint(g.x) * 3u + uint(g.y) * 30u + uint(g.z) * 300u + uint(g.w) * 7u;
    return uint2(r + v.n * 11u + k, r * 2u + v.n + k * 13u);
}
[[noinline]] uint2 hf1(PF v, uint k) {
    v.n = v.n + k * 5u + 2u;
    if ((k & 1u) == 0u) { v.q = v.p; } else { v.p = v.q; }
    return hf2(v, k + 1u);
}
[[noinline]] uint2 ha2(PA v, uint k) {
    uint x = (v.n + k * 2u) & 3u;
    uint y = ((v.n >> 2) + k) & 3u;
    uint l = (v.n + k) % 3u;
    uint r = v.p.read(uint2(x, y), l).x * 10u + v.q.read(uint2(y, x), (l + 1u) % 3u).x;
    r += v.p.read(uint2((x + 1u) & 3u, y), (l + 2u) % 3u).x * 100u;
    r += v.q.read(uint2(x, (y + 2u) & 3u), l).x * 1000u;
    return uint2(r + v.n * 7u, (r ^ (v.n << 2)) + k * 19u);
}
[[noinline]] uint2 ha1(PA v, uint k) {
    v.n = v.n + k * 7u + 3u;
    if ((k & 2u) == 0u) { v.p = v.q; } else { v.q = v.p; }
    return ha2(v, k + 3u);
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PU v; v.p = t0; v.q = t0; v.n = b[c + 1u] + uint(a[c * 13u + 1u]);
    PU w = v;
    w.q = w.p;
    w.n = w.n + c * 3u + 1u;
    uint2 r = hu1(w, c + 1u);
    o[0] = r.x + v.n; o[1] = r.y + uint(a[3u + c]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(1274u + i * 10u + c, 0u, 0u, 0u), uint2(i, (i + c + 2u) & 7u)); }
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(192u + i * 3u + c * 7u, 0u, 0u, 0u), uint2((i * 3u + c) & 7u, i)); }
    PW v; v.p = t1; v.q = t1; v.n = b[c + 2u] + uint(a[c * 13u + 2u]);
    PW w = v;
    w.p = w.q;
    w.n = w.n + c * 4u + 2u;
    uint2 r = hw1(w, c + 2u);
    o[0] = r.x + v.n; o[1] = r.y + uint(a[6u + c]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PF v; v.p = t2; v.q = t2; v.n = (b[c + 3u] % 61u) + uint(a[c * 13u + 3u]) % 17u;
    PF w = v;
    w.q = w.p;
    w.n = w.n + c * 5u + 3u;
    uint2 r = hf1(w, c + 3u);
    o[0] = r.x + v.n; o[1] = r.y + uint(a[9u + c]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PA v; v.p = t3; v.q = t3; v.n = (b[c + 4u] % 61u) + uint(a[c * 13u + 4u]) % 17u;
    PA w = v;
    w.p = w.q;
    w.n = w.n + c * 6u + 4u;
    uint2 r = ha1(w, c + 4u);
    o[0] = r.x + v.n; o[1] = r.y + uint(a[12u + c]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PU v; v.p = t0; v.q = t0; v.n = b[c + 5u] + uint(a[c * 13u + 5u]);
    PU w; w.p = t0; w.q = t0; w.n = 999u;
    w = v;
    if ((c & 1u) == 0u) { w.p = w.q; } else { w.q = w.p; }
    w.n = (w.n ^ (c * 22u)) + 15u;
    uint2 r = hu1(w, c * 2u + 5u);
    s[5u] = uchar(r.x + c);
    o[0] = r.x + uint(s[5u]); o[1] = r.y ^ v.n;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(1822u + i * 10u + c, 0u, 0u, 0u), uint2(i, (i + c + 0u) & 7u)); }
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(476u + i * 3u + c * 7u, 0u, 0u, 0u), uint2((i * 3u + c) & 7u, i)); }
    PW v; v.p = t1; v.q = t1; v.n = b[c + 6u] + uint(a[c * 13u + 6u]);
    PW w; w.p = t1; w.q = t1; w.n = 999u;
    w = v;
    if ((c & 1u) == 0u) { w.p = w.q; } else { w.q = w.p; }
    w.q.write(uint4(777u + c * 11u, 0u, 0u, 0u), uint2(c + 1u, c + 2u));
    w.n = (w.n ^ (c * 23u)) + 18u;
    uint2 r = hw1(w, c * 2u + 6u);
    s[6u] = uchar(r.x + c);
    o[0] = r.x + uint(s[6u]); o[1] = r.y ^ v.n;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PF v; v.p = t2; v.q = t2; v.n = (b[c + 7u] % 61u) + uint(a[c * 13u + 7u]) % 17u;
    PF w; w.p = t2; w.q = t2; w.n = 999u;
    w = v;
    if ((c & 1u) == 0u) { w.p = w.q; } else { w.q = w.p; }
    w.n = (w.n ^ (c * 24u)) + 21u;
    uint2 r = hf1(w, c * 2u + 7u);
    s[7u] = uchar(r.x + c);
    o[0] = r.x + uint(s[7u]); o[1] = r.y ^ v.n;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PA v; v.p = t3; v.q = t3; v.n = (b[c + 8u] % 61u) + uint(a[c * 13u + 8u]) % 17u;
    PA w; w.p = t3; w.q = t3; w.n = 999u;
    w = v;
    if ((c & 1u) == 0u) { w.p = w.q; } else { w.q = w.p; }
    w.n = (w.n ^ (c * 25u)) + 24u;
    uint2 r = ha1(w, c * 2u + 8u);
    s[8u] = uchar(r.x + c);
    o[0] = r.x + uint(s[8u]); o[1] = r.y ^ v.n;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PU v; v.p = t0; v.q = t0; v.n = b[c + 0u] + uint(a[c * 13u + 9u]);
    PU w = v; PU z = w;
    z.p = z.q;
    z.n = z.n + c * 9u + uint(a[c + 45u]);
    w.n = w.n + 12345u;
    uint2 r = hu1(z, c + 18u);
    o[0] = r.x + w.n % 1000u; o[1] = r.y + v.n % 997u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(2370u + i * 10u + c, 0u, 0u, 0u), uint2(i, (i + c + 1u) & 7u)); }
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(760u + i * 3u + c * 7u, 0u, 0u, 0u), uint2((i * 3u + c) & 7u, i)); }
    PW v; v.p = t1; v.q = t1; v.n = b[c + 1u] + uint(a[c * 13u + 10u]);
    PW w = v; PW z = w;
    z.q = z.p;
    z.n = z.n + c * 10u + uint(a[c + 50u]);
    w.n = w.n + 12345u;
    z.p.write(uint4(4242u + c, 0u, 0u, 0u), uint2(2u + c, 5u));
    uint2 r = hw1(z, c + 20u);
    o[0] = r.x + w.n % 1000u; o[1] = r.y + v.n % 997u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PF v; v.p = t2; v.q = t2; v.n = (b[c + 2u] % 61u) + uint(a[c * 13u + 11u]) % 17u;
    PF w = v; PF z = w;
    z.p = z.q;
    z.n = z.n + c * 11u + uint(a[c + 55u]);
    w.n = w.n + 12345u;
    uint2 r = hf1(z, c + 22u);
    o[0] = r.x + w.n % 1000u; o[1] = r.y + v.n % 997u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PA v; v.p = t3; v.q = t3; v.n = (b[c + 3u] % 61u) + uint(a[c * 13u + 12u]) % 17u;
    PA w = v; PA z = w;
    z.q = z.p;
    z.n = z.n + c * 12u + uint(a[c + 60u]);
    w.n = w.n + 12345u;
    uint2 r = ha1(z, c + 24u);
    o[0] = r.x + w.n % 1000u; o[1] = r.y + v.n % 997u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PU v; v.p = t0; v.q = t0; v.n = b[c + 4u] + uint(a[c * 13u + 13u]);
    PU w = v;
    for (uint i = 0u; i < c + 2u; i++) { w.n = w.n + uint(a[i * 7u + 13u]) + i; w.p = w.q; }
    w.q = w.p;
    uint2 r = hu1(w, c * 3u + 13u);
    o[0] = r.x ^ (v.n + 1443u); o[1] = r.y + b[c + 6u] % 1009u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(2918u + i * 10u + c, 0u, 0u, 0u), uint2(i, (i + c + 2u) & 7u)); }
    for (uint i = 0u; i < 8u; i++) { t1.write(uint4(1044u + i * 3u + c * 7u, 0u, 0u, 0u), uint2((i * 3u + c) & 7u, i)); }
    PW v; v.p = t1; v.q = t1; v.n = b[c + 5u] + uint(a[c * 13u + 14u]);
    PW w = v;
    for (uint i = 0u; i < c + 2u; i++) { w.n = w.n + uint(a[i * 7u + 14u]) + i; w.p = w.q; }
    w.q = w.p;
    w.p.write(uint4(900u + c * 3u, 0u, 0u, 0u), uint2(c, 7u - c));
    uint2 r = hw1(w, c * 3u + 14u);
    o[0] = r.x ^ (v.n + 1554u); o[1] = r.y + b[c + 0u] % 1009u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PF v; v.p = t2; v.q = t2; v.n = (b[c + 6u] % 61u) + uint(a[c * 13u + 15u]) % 17u;
    PF w = v;
    for (uint i = 0u; i < c + 2u; i++) { w.n = w.n + uint(a[i * 7u + 15u]) + i; w.p = w.q; }
    w.q = w.p;
    uint2 r = hf1(w, c * 3u + 15u);
    o[0] = r.x ^ (v.n + 1665u); o[1] = r.y + b[c + 1u] % 1009u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PA v; v.p = t3; v.q = t3; v.n = (b[c + 7u] % 61u) + uint(a[c * 13u + 16u]) % 17u;
    PA w = v;
    for (uint i = 0u; i < c + 2u; i++) { w.n = w.n + uint(a[i * 7u + 16u]) + i; w.p = w.q; }
    w.q = w.p;
    uint2 r = ha1(w, c * 3u + 16u);
    o[0] = r.x ^ (v.n + 1776u); o[1] = r.y + b[c + 2u] % 1009u;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    id<MTLTexture> t[4]; uint32_t px[64]; __fp16 hp[64];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatRGBA16Float : MTLPixelFormatR32Uint width:i < 2 ? 8 : 4 height:i < 2 ? 8 : 4 mipmapped:NO];
        if (i == 3) { D.textureType = MTLTextureType2DArray; D.arrayLength = 3; } D.usage = i == 1 ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 64; i++) px[i] = i * 100 + 7; [t[0] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t[2] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    for (int z = 0; z < 3; z++) { for (int i = 0; i < 16; i++) px[i] = z * 100 + i; [t[3] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 slice:z withBytes:px bytesPerRow:16 bytesPerImage:64]; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256); memset(px, 0, sizeof px); [t[1] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

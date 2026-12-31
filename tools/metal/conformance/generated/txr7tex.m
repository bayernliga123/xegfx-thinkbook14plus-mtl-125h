// txr7tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{18724u,3324u},{20824u,13124u},{22924u,22924u},{25024u,32724u}}},
{"q02",{{15024u,28024u},{24824u,37824u},{34624u,47624u},{44424u,57424u}}},
{"q03",{{258428u,6538u},{224228u,19938u},{238028u,50338u},{219828u,8738u}}},
{"q04",{{9624u,8824u},{25424u,10924u},{41224u,13024u},{57024u,15124u}}},
{"q05",{{22538u,17638u},{20938u,22938u},{19338u,12238u},{33738u,17538u}}},
{"q06",{{73741u,17141u},{39941u,47141u},{76541u,70741u},{49141u,100741u}}},
{"q07",{{92674u,14124u},{114475u,24924u},{136276u,35724u},{158077u,46524u}}},
{"q08",{{16427u,10217u},{24527u,29627u},{32627u,49037u},{40727u,4447u}}},
{"q09",{{14073u,43724u},{52780u,21452u},{27487u,17080u},{20094u,58808u}}},
{"q10",{{4017u,65641u},{13017u,76741u},{22017u,87841u},{31017u,98941u}}},
{"q11",{{17552u,52552u},{20052u,55052u},{22552u,57552u},{25052u,60052u}}},
{"q12",{{89496u,27744u},{128696u,37545u},{167896u,47346u},{143096u,57147u}}},
{"q13",{{37052u,38052u},{74052u,64629u},{29052u,41206u},{66052u,67783u}}},
{"q14",{{15424u,6424u},{25224u,16224u},{35024u,26024u},{44824u,35824u}}},
{"q15",{{40941u,68241u},{53041u,95041u},{65141u,121841u},{77241u,20641u}}},
{"q16",{{228540u,47224u},{380440u,13024u},{347540u,40424u},{323440u,12624u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Src { texture2d<uint> tex; device const uint *p; uint k; };
struct SrcF { texture2d<float> tex; device const uint *p; uint k; };
struct SrcA { texture2d_array<uint> tex; device const uint *p; uint k; };
struct SrcW { texture2d<uint, access::read_write> tex; device const uint *p; uint k; };
struct Outer { Src a; Src d; uint k; };
__attribute__((noinline)) uint rd(thread const Src &v, uint x, uint y) {
    uint t = v.tex.read(uint2(x & 7u, y & 7u)).x;
    return v.p[((t / 100u) + v.k) & 63u] + t;
}
__attribute__((noinline)) uint rd15(thread const Src &v, uint x, uint y) {
    uint t = v.tex.read(uint2(x & 7u, y & 7u)).x;
    return v.p[((t / 100u) + v.k) & 15u] + t * 3u;
}
__attribute__((noinline)) uint rd31(thread const Src &v, uint x, uint y) {
    uint t = v.tex.read(uint2(x & 7u, y & 7u)).x;
    return v.p[((t / 100u) + v.k) & 31u] + t * 5u;
}
__attribute__((noinline)) uint rdDeref(thread const Src &v, uint x, uint y) {
    uint t = v.tex.read(uint2(x & 7u, y & 7u)).x;
    uint i = ((t / 100u) + v.k) & 63u;
    return *(v.p + i) + *(v.p + ((i + 1u) & 63u)) + t;
}
__attribute__((noinline)) uint chain(thread const Src &v, uint x, uint y) {
    uint t = v.tex.read(uint2(x & 7u, y & 7u)).x;
    uint bv = v.p[((t / 100u) + v.k) & 63u];
    uint t2 = v.tex.read(uint2(bv & 7u, (bv >> 3u) & 7u)).x;
    return v.p[((t2 / 100u) + bv + v.k) & 63u] + t2 + bv;
}
__attribute__((noinline)) uint rdF(thread const SrcF &v, uint x, uint y) {
    float4 f = v.tex.read(uint2(x & 3u, y & 3u));
    uint i = (uint(f.z) * 4u + uint(f.x) + v.k) & 63u;
    return v.p[i] + uint(f.z) * 100u + uint(f.y) * 10u;
}
__attribute__((noinline)) uint rdA(thread const SrcA &v, uint x, uint y, uint layer) {
    uint t = v.tex.read(uint2(x & 3u, y & 3u), layer % 3u).x;
    return v.p[(t + v.k) & 63u] + t * 7u;
}
__attribute__((noinline)) uint rdW(thread const SrcW &v, uint x, uint y) {
    uint t = v.tex.read(uint2(x & 7u, y & 7u)).x;
    return v.p[(t + v.k) & 63u] + t;
}
__attribute__((noinline)) Src makeSrc(texture2d<uint> tx, device const uint *p, uint k) {
    Src v = {tx, p, k};
    return v;
}
__attribute__((noinline)) void bump(thread Src &v, uint d) { v.k += d; }
__attribute__((noinline)) void adv(thread Src &v, uint d) { v.p += d; v.k += d * 2u; }
__attribute__((noinline)) void setPtr(thread Src &v, device const uint *p) { v.p = p; }
__attribute__((noinline)) uint rdOuter(thread const Outer &w, uint x, uint y) {
    return rd(w.a, x, y) + rd(w.d, y, x) * 2u + w.k * 101u;
}
__attribute__((noinline)) uint rdByVal(Src v, uint x, uint y) {
    v.k += 9u;
    return rd(v, x, y);
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c};
    o[0] = rd(v, c + 1u, 2u);
    o[1] = rd(v, 3u, c);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c + 4u};
    Src w = v;
    bump(w, 13u);
    o[0] = rd(v, 2u, c + 1u);
    o[1] = rd(w, 2u, c + 1u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src arr[3] = {{t0, b, c}, {t0, b + 16, c + 2u}, {t0, b + 32, c + 5u}};
    uint sum = 0u;
    for (uint i = 0u; i < 3u; i++) sum += rd15(arr[i], i + c, i * 2u + 1u) * (i + 1u);
    o[0] = sum;
    o[1] = rd15(arr[c % 3u], 5u, c);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = makeSrc(t0, b, c * 7u + 3u);
    o[0] = rd(v, 6u, c);
    o[1] = rd(makeSrc(t0, b, c + 20u), c, 6u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c};
    adv(v, c + 2u);
    o[0] = rd15(v, 1u, c + 3u);
    adv(v, 4u);
    o[1] = rd15(v, c + 4u, 1u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c + 1u};
    o[0] = chain(v, c, 2u);
    o[1] = chain(v, 5u, c + 1u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Outer w = {{t0, b, c}, {t0, b, c + 11u}, c + 2u};
    o[0] = rdOuter(w, c + 2u, 3u);
    o[1] = rd(w.d, 1u, c) + w.k * 1000u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    SrcF v = {t2, b, c * 3u};
    o[0] = rdF(v, c, 1u);
    o[1] = rdF(v, 2u, c);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    SrcA v = {t3, b, c + 6u};
    o[0] = rdA(v, c, 2u, c);
    o[1] = rdA(v, 1u, c, c + 1u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    SrcW v = {t1, b, c * 9u + 4u};
    v.tex.write(uint4(123u + c, 0u, 0u, 0u), uint2(7u, 7u));
    o[0] = rdW(v, c, 0u);
    Src u = {t0, b, c};
    o[1] = rd(u, c, 7u) + rdW(v, 0u, c);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c};
    Src w = {t0, b + 32, c + 3u};
    o[0] = rd31(v, c + 1u, 4u);
    o[1] = rd31(w, c + 1u, 4u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c};
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) { sum += rd(v, i, c + i); bump(v, 5u); }
    o[0] = sum;
    o[1] = rd(v, 7u, c) + v.k;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, 10u};
    if ((c & 1u) != 0u) { setPtr(v, b + 32); v.k = 3u; }
    o[0] = rd31(v, 2u, c + 2u);
    o[1] = rd31(v, c, 5u) + c * 77u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c + 2u};
    o[0] = rdByVal(v, 4u, c);
    o[1] = rd(v, 4u, c);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c * 5u};
    o[0] = rdDeref(v, c + 3u, 2u);
    o[1] = rdDeref(v, 0u, c + 4u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Src v = {t0, b, c};
    uint x = c + 1u;
    uint y = 2u;
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint r = rd(v, x, y);
        sum += r * (i + 1u);
        x = r & 7u;
        y = (r >> 4u) & 7u;
        bump(v, 3u);
    }
    o[0] = sum;
    o[1] = rd(v, x, y);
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

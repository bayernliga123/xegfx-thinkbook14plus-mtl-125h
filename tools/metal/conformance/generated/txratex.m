// txratex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1737u,3567u},{3567u,5397u},{5397u,1737u},{1737u,3567u}}},
{"q02",{{1758u,3824u},{2758u,2824u},{3758u,1824u},{3758u,1824u}}},
{"q03",{{111u,42u},{342u,111u},{42u,342u},{111u,42u}}},
{"q04",{{315u,302u},{292u,279u},{269u,325u},{269u,325u}}},
{"q05",{{37u,142u},{142u,254u},{254u,37u},{37u,142u}}},
{"q06",{{1646u,1500u},{1792u,1646u},{1500u,1792u},{1646u,1500u}}},
{"q07",{{5037u,5047u},{5058u,5068u},{5079u,5059u},{5037u,5047u}}},
{"q08",{{578u,576u},{608u,605u},{638u,631u},{638u,631u}}},
{"q09",{{1462u,3672u},{5867u,1462u},{3672u,5867u},{1462u,3672u}}},
{"q10",{{2092u,4892u},{4892u,3492u},{3492u,2092u},{2092u,4892u}}},
{"q11",{{1756u,4505u},{4505u,854u},{854u,1756u},{1756u,4505u}}},
{"q12",{{1748u,915u},{4504u,1803u},{860u,4559u},{860u,4559u}}},
{"q13",{{20u,4329u},{4329u,6338u},{6338u,20u},{20u,4329u}}},
{"q14",{{1152u,3582u},{2997u,122u},{4842u,1852u},{1497u,3582u}}},
{"q15",{{922u,2825u},{2825u,4728u},{4728u,922u},{4728u,922u}}},
{"q16",{{13008u,3316u},{5808u,6005u},{12045u,1363u},{13008u,3316u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Su { texture2d<uint> tex; uint x; uint y; uint k; };
struct Sf { texture2d<float> tex; uint x; uint y; uint k; };
struct Sa { texture2d_array<uint> tex; uint x; uint y; uint layer; uint k; };
struct Sw { texture2d<uint, access::read_write> tex; uint x; uint y; uint k; };
struct Sv { texture2d<uint> tex; uint2 p; uint k; };
struct Sr { texture2d<uint> tex; uint v[3]; uint k; };
struct Sm { texture2d<uint> tex; uint x; uint y; uint k; uint at() const { return tex.read(uint2(x & 7u, y & 7u)).x + k * 9u; } };
struct Outer { Su inner; uint k; };
__attribute__((noinline)) uint rd(thread const Su &v) { return v.tex.read(uint2(v.x & 7u, v.y & 7u)).x + v.k * 3u; }
__attribute__((noinline)) uint rd(thread const Sf &v) { float4 f = v.tex.read(uint2(v.x & 3u, v.y & 3u)); return uint(f.x * 10.0f + f.y * 100.0f + f.z) + v.k; }
__attribute__((noinline)) uint rd(thread const Sa &v) { return v.tex.read(uint2(v.x & 3u, v.y & 3u), v.layer % 3u).x + v.k * 7u; }
__attribute__((noinline)) uint rd(thread const Sw &v) { return v.tex.read(uint2(v.x & 7u, v.y & 7u)).x + v.k; }
__attribute__((noinline)) uint rd(thread const Sv &v) { return v.tex.read(uint2(v.p.x & 7u, v.p.y & 7u)).x + v.k * 5u; }
__attribute__((noinline)) uint rd(thread const Sr &v) { return v.tex.read(uint2(v.v[0] & 7u, v.v[1] & 7u)).x + v.v[2] * 13u + v.k; }
__attribute__((noinline)) uint rd(thread const Sm &v) { return v.at() + 4u; }
__attribute__((noinline)) uint rd(thread const Outer &v) { return rd(v.inner) + v.k; }
__attribute__((noinline)) uint wr(thread Sw &v, uint val) { v.tex.write(uint4(val, 0u, 0u, 0u), uint2(v.x & 7u, v.y & 7u)); return v.tex.read(uint2(v.x & 7u, v.y & 7u)).x + v.k * 2u; }
__attribute__((noinline)) void bump(thread Su &v, uint d) { v.x = (v.x + d) & 7u; v.y = (v.y + 1u) & 7u; v.k += d * 5u; }
__attribute__((noinline)) uint combine(thread const Su &v, thread const Su &w) { return rd(v) * 2u + rd(w); }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Su arr[3] = {{t0, 1u, 2u, 10u}, {t0, 3u, 4u, 20u}, {t0, 5u, 6u, 30u}}; uint i = c % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]); }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Su arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t0, j * 2u + 1u, j + 2u, b[j] % 50u}; uint i = min(c, 2u); o[0] = rd(arr[i]); o[1] = rd(arr[2u - i]) + uint(a[9]); }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sf arr[3] = {{t2, 0u, 1u, 7u}, {t2, 2u, 3u, 8u}, {t2, 3u, 0u, 9u}}; uint i = c % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 2u) % 3u]); }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sf arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t2, j, 3u - j, uint(a[j * 10u])}; uint i = min(c, 2u); o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]) + b[3] % 97u; }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sa arr[3] = {{t3, 1u, 2u, 0u, 4u}, {t3, 3u, 1u, 1u, 5u}, {t3, 0u, 3u, 2u, 6u}}; uint i = c % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]); }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sa arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t3, j + 1u, 2u - j, j, uint(a[30u + j])}; uint i = (c + 1u) % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 2u) % 3u]); }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sw arr[3] = {{t1, 1u, 1u, 10u}, {t1, 2u, 3u, 20u}, {t1, 4u, 5u, 30u}}; uint i = c % 3u; o[0] = wr(arr[i], b[5] + i); o[1] = rd(arr[i]) + rd(arr[(i + 1u) % 3u]); }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sw arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t1, j * 3u, j * 2u, j + 3u}; uint i = min(c, 2u); o[0] = wr(arr[i], uint(a[20u + i]) * 4u); o[1] = t1.read(uint2(arr[i].x, arr[i].y)).x + arr[(i + 1u) % 3u].k; }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sv arr[3] = {{t0, uint2(6u, 1u), 11u}, {t0, uint2(2u, 7u), 12u}, {t0, uint2(4u, 4u), 13u}}; uint i = c % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 2u) % 3u]); }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sv arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t0, uint2(j * 2u, 6u - j * 2u), b[j + 4u] % 40u}; uint i = (c + 2u) % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]); }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sr arr[3] = {{t0, {1u, 2u, 3u}, 10u}, {t0, {4u, 5u, 6u}, 20u}, {t0, {7u, 0u, 9u}, 30u}}; uint i = c % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]); }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sr arr[3]; for (uint j = 0u; j < 3u; j++) { arr[j].tex = t0; arr[j].k = j * 17u + 2u; for (uint m = 0u; m < 3u; m++) arr[j].v[m] = j * 3u + m + 1u; } uint i = min(c, 2u); o[0] = rd(arr[i]); o[1] = rd(arr[(i + 2u) % 3u]) + uint(a[44]); }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Sm arr[3] = {{t0, 0u, 0u, 1u}, {t0, 3u, 5u, 2u}, {t0, 7u, 7u, 3u}}; uint i = c % 3u; o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Su arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t0, j + 1u, j * 2u, j * 10u + 5u}; uint i = c % 3u; bump(arr[i], c + 2u); o[0] = rd(arr[i]); o[1] = rd(arr[(i + 2u) % 3u]); }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer arr[3] = {{{t0, 0u, 1u, 5u}, 100u}, {{t0, 2u, 3u, 6u}, 200u}, {{t0, 4u, 5u, 7u}, 300u}}; uint i = min(c, 2u); o[0] = rd(arr[i]); o[1] = rd(arr[(i + 1u) % 3u]); }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Su arr[3]; for (uint j = 0u; j < 3u; j++) arr[j] = {t0, (b[j * 7u] >> 3u) & 7u, uint(a[j * 13u]) & 7u, uint(a[60u + j])}; uint i = (c + 1u) % 3u; o[0] = combine(arr[i], arr[(i + 1u) % 3u]); s[3] = uchar(o[0]); o[1] = rd(arr[(i + 2u) % 3u]) + uint(s[3]); }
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

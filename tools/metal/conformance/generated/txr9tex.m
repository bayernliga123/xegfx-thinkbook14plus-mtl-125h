// txr9tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1231u,1234u},{2772u,2782u},{4297u,4314u},{918u,942u}}},
{"q02",{{27u,39u},{143u,111u},{215u,227u},{331u,343u}}},
{"q03",{{42u,149u},{80u,111u},{118u,73u},{156u,35u}}},
{"q04",{{2836u,292u},{4376u,414u},{996u,120u},{1324u,198u}}},
{"q05",{{2553u,717u},{5317u,1958u},{8081u,3199u},{10845u,4440u}}},
{"q06",{{13508u,1u},{12581u,117u},{11654u,129u},{10727u,34u}}},
{"q07",{{7u,2787u},{1540u,950u},{3073u,2821u},{4606u,984u}}},
{"q08",{{22u,7u},{27u,3u},{24u,7u},{29u,3u}}},
{"q09",{{632u,1046u},{1052u,626u},{632u,1046u},{1052u,626u}}},
{"q10",{{55u,104u},{116u,44u},{57u,104u},{118u,44u}}},
{"q11",{{39u,98u},{75u,141u},{111u,72u},{115u,83u}}},
{"q12",{{2468u,3079u},{2771u,3382u},{3074u,2473u},{3377u,2776u}}},
{"q13",{{10u,929u},{2159u,2159u},{2470u,2470u},{4619u,3700u}}},
{"q14",{{9198u,312u},{9198u,323u},{9198u,334u},{9198u,345u}}},
{"q15",{{4403u,4414u},{4407u,4403u},{4415u,4408u},{4423u,4409u}}},
{"q16",{{1577u,4362u},{3110u,1336u},{4643u,1302u},{44u,4396u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Src { texture2d<float> tex; uint x; uint y; uint k;
  uint val() const { float4 p = tex.read(uint2(x & 3u, y & 3u)); return uint(p.x) * 10u + uint(p.y) * 100u + uint(p.z) + k; } };
struct Wrap { Src a; Src d; uint k; };
class Holder { public: texture2d<float> tex; uint x; uint y; uint k;
  Holder(texture2d<float> t, uint x_, uint y_, uint k_) : tex(t), x(x_), y(y_), k(k_) {}
  uint val() const { float4 p = tex.read(uint2(x & 3u, y & 3u)); return uint(p.z) * 7u + uint(p.x) + k; } };
__attribute__((noinline)) uint rd(thread const Src &v) { float4 p = v.tex.read(uint2(v.x & 3u, v.y & 3u)); return uint(p.x) * 3u + uint(p.y) * 30u + uint(p.z) * 300u + v.k; }
__attribute__((noinline)) uint rdv(Src v) { float4 p = v.tex.read(uint2(v.x & 3u, v.y & 3u)); return uint(p.z) * 11u + uint(p.y) * 5u + v.k; }
__attribute__((noinline)) Src makeSrc(texture2d<float> t, uint x, uint y, uint k) { Src v = {t, x, y, k}; return v; }
__attribute__((noinline)) uint rdWrap(thread const Wrap &w) { return rd(w.a) + rd(w.d) * 2u + w.k; }
__attribute__((noinline)) void bump(thread Src &v, uint d) { v.x = (v.x + d) & 3u; v.y = (v.y + d + 1u) & 3u; v.k += d * 17u; }
__attribute__((noinline)) uint gatherX(thread const Src &v) { constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear); float4 g = v.tex.gather(smp, float2(float((v.x & 1u) + 1u) * 0.25f, float((v.y & 1u) + 1u) * 0.25f), int2(0, 0), component::x); return uint(g.x + g.y + g.z + g.w) + v.k; }
__attribute__((noinline)) uint gatherYZ(thread const Src &v) { constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear); float2 uv = float2(float((v.x & 1u) + 1u) * 0.25f, float((v.y & 1u) + 2u) * 0.25f); float4 gy = v.tex.gather(smp, uv, int2(0, 0), component::y); float4 gz = v.tex.gather(smp, uv, int2(0, 0), component::z); return uint(gy.x + gy.y + gy.z + gy.w) * 100u + uint(gz.x + gz.y + gz.z + gz.w) + v.k; }
__attribute__((noinline)) uint gatherOff(thread const Src &v) { constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear); float4 g = v.tex.gather(smp, float2(0.5f, 0.5f), int2(int(v.x & 1u), -int(v.y & 1u)), component::z); return uint(g.x + g.y + g.z + g.w) * 3u + v.k; }
__attribute__((noinline)) uint rdDims(thread const Src &v) { uint w = v.tex.get_width(); uint h = v.tex.get_height(); float4 p = v.tex.read(uint2((v.x + w - 1u) & 3u, (v.y + h - 1u) & 3u)); return w * 1000u + h * 100u + uint(p.z) + v.k; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, c + 1u, b[c & 3u] & 15u}; o[0] = rd(v); o[1] = rd(v) + uint(a[c & 7u]); }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c + 2u, c, 5u + c}; o[0] = v.val(); v.x = (v.x + 1u) & 3u; o[1] = v.val() + (b[4u + c] & 7u); }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, 3u - c, c, 9u}; o[0] = rdv(v); o[1] = rdv(makeSrc(t2, c, 3u - c, 2u)); }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = makeSrc(t2, c + 1u, c + 2u, uint(a[10u + c])); o[0] = rd(v); o[1] = v.val(); }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Wrap w = {{t2, c, 1u, 3u}, {t2, 2u, c, 4u}, 100u + c}; o[0] = rdWrap(w); o[1] = rd(w.d) + w.a.val(); }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src arr[3] = {{t2, c, 0u, 1u}, {t2, 1u, c, 2u}, {t2, 2u, 3u - c, 3u}}; uint acc = 0u; for (uint i = 0u; i < 3u; i++) acc += rd(arr[i]) * (i + 1u); o[0] = acc; o[1] = arr[c % 3u].val(); }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, c, 7u}; uint first = rd(v); bump(v, c + 1u); o[0] = first; o[1] = rd(v); }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, c + 1u, 20u + c}; o[0] = gatherX(v); o[1] = gatherX(makeSrc(t2, c + 1u, c, 1u)); }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, c, 6u}; o[0] = gatherYZ(v); o[1] = gatherYZ(makeSrc(t2, c + 1u, c + 1u, 0u)); }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, c + 1u, 13u + c}; o[0] = gatherOff(v); o[1] = gatherOff(makeSrc(t2, c + 1u, c, 2u)); }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Holder h(t2, c + 1u, c, 31u); o[0] = h.val(); h.y = (h.y + 2u) & 3u; o[1] = h.val() + uint(a[c]); }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, 2u, 8u}; thread Src *p = &v; o[0] = rd(*p); p->x = (p->x + 2u) & 3u; p->k += 5u; o[1] = rd(v); }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v1 = {t2, 0u, c, 10u}; Src v2 = {t2, 3u, c, 20u}; Src v = (c & 1u) != 0u ? v2 : v1; o[0] = rd(v); o[1] = rd((c & 2u) != 0u ? v1 : v2); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, 0u, 0u}; uint acc = 0u; for (uint i = 0u; i < 4u; i++) { v.y = i; acc += rd(v); v.x = (v.x + 1u) & 3u; } o[0] = acc; o[1] = v.val(); }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c, c + 1u, 3u * c}; o[0] = rdDims(v); o[1] = rdDims(makeSrc(t2, c + 2u, c, 1u)); }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Src v = {t2, c + 1u, c + 1u, 44u}; Src w = v; bump(w, 1u + (c & 1u)); s[0] = uchar(rd(w)); o[0] = rd(v); o[1] = rd(w) + uint(s[0]); }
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

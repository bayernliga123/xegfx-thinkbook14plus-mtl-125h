// txr6tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1717u,1737u},{5327u,5367u},{1719u,1743u},{5327u,5367u}}},
{"q02",{{1011u,1027u},{1011u,1027u},{4616u,4652u},{4616u,4652u}}},
{"q03",{{817u,822u},{917u,923u},{1017u,1024u},{5225u,5237u}}},
{"q04",{{2817u,2837u},{2817u,2837u},{524u,558u},{524u,558u}}},
{"q05",{{2737u,2758u},{1541u,1574u},{2737u,2758u},{1541u,1574u}}},
{"q06",{{222u,930u},{222u,930u},{41u,327u},{41u,327u}}},
{"q07",{{14u,24u},{224u,2242u},{14u,24u},{224u,2242u}}},
{"q08",{{530u,620u},{541u,660u},{542u,660u},{533u,620u}}},
{"q09",{{5608u,713u},{709u,5610u},{5608u,713u},{709u,5610u}}},
{"q10",{{3513u,3525u},{3513u,3525u},{3019u,3043u},{3019u,3043u}}},
{"q11",{{221u,121u},{4124u,4931u},{4124u,5838u},{221u,2842u}}},
{"q12",{{2128u,4382u},{5830u,11798u},{5830u,11798u},{5830u,11798u}}},
{"q13",{{17694u,3610u},{18694u,4915u},{19694u,3610u},{20694u,4915u}}},
{"q14",{{5017u,5036u},{5017u,5036u},{2227u,2259u},{2227u,2259u}}},
{"q15",{{24u,1118u},{7324u,6400u},{2024u,1118u},{9324u,6400u}}},
{"q16",{{1148u,2542u},{2550u,5358u},{1148u,2542u},{2550u,5358u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Su { texture2d<uint> tex; uint x; uint y; uint k; };
struct Sw { texture2d<uint, access::read_write> tex; uint x; uint y; uint k; };
struct Sf { texture2d<float> tex; uint x; uint y; uint k; };
struct Sa { texture2d_array<uint> tex; uint x; uint y; uint layer; uint k; };
struct S2 { texture2d<uint> p; texture2d<uint, access::read_write> q; uint x; uint y; uint k; };
struct Sv { texture2d<uint> tex; uint2 pos; uint k; uint m() const { return tex.read(pos).x + k; } };
struct Sn { Su inner; uint k; };
__attribute__((noinline)) uint rd(thread const Su &s) { return s.tex.read(uint2(s.x & 7u, s.y & 7u)).x + s.k * 3u; }
__attribute__((noinline)) uint rd(thread const Sw &s) { return s.tex.read(uint2(s.x & 7u, s.y & 7u)).x + s.k * 3u; }
__attribute__((noinline)) uint rd(thread const Sf &s) { float4 v = s.tex.read(uint2(s.x & 3u, s.y & 3u)); return uint(v.x) + uint(v.y) * 10u + uint(v.z) * 100u + s.k * 3u; }
__attribute__((noinline)) uint rd(thread const Sa &s) { return s.tex.read(uint2(s.x & 3u, s.y & 3u), s.layer).x + s.k * 3u; }
__attribute__((noinline)) uint rd(thread const S2 &s) { return s.p.read(uint2(s.x & 7u, s.y & 7u)).x + s.q.read(uint2(s.x & 7u, s.y & 7u)).x + s.k * 3u; }
__attribute__((noinline)) uint rd(thread const Sv &s) { return s.tex.read(s.pos).x + s.k * 3u; }
__attribute__((noinline)) uint rdp(thread const Su *p) { return p->tex.read(uint2(p->x & 7u, p->y & 7u)).x + p->k * 5u; }
__attribute__((noinline)) uint rd2(thread const Su &s, uint d) { return s.tex.read(uint2((s.x + d) & 7u, (s.y + d) & 7u)).x + s.k + d * 7u; }
__attribute__((noinline)) thread const Su *pick(thread const Su &x, thread const Su &y, uint k) { return k != 0u ? &y : &x; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 1u, 2u, c + 10u};
    Su y = {t0, 5u, 6u, 20u};
    thread const Su &r = (c & 1u) != 0u ? y : x;
    o[0] = r.tex.read(uint2(r.x, r.y)).x + r.k;
    o[1] = rd(r);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 2u, 1u, 4u};
    Su y = {t0, 6u, 5u, 9u};
    thread const Su *p = c < 2u ? &x : &y;
    o[0] = p->tex.read(uint2(p->x, p->y)).x + p->k;
    o[1] = rdp(p);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, c, 1u, 5u};
    Su y = {t0, 7u - c, 6u, 9u};
    thread const Su &r = c == 3u ? y : x;
    o[0] = r.tex.read(uint2(r.x, r.y)).x + r.k * 2u;
    o[1] = rd(r) + c;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 3u, 3u, 6u};
    Su y = {t0, 4u, 0u, 13u};
    thread Su &r = (c & 2u) != 0u ? y : x;
    r.k += 4u;
    r.x = (r.x + 1u) & 7u;
    o[0] = r.tex.read(uint2(r.x, r.y)).x + r.k;
    o[1] = rd(r);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    S2 x = {t0, t1, 2u, 3u, 7u};
    S2 y = {t0, t1, 6u, 1u, 11u};
    thread S2 &r = (c & 1u) != 0u ? y : x;
    r.q.write(uint4(123u + r.k, 0u, 0u, 1u), uint2(r.x, r.y));
    o[0] = r.p.read(uint2(r.x, r.y)).x + r.q.read(uint2(r.x, r.y)).x;
    o[1] = rd(r);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sf x = {t2, 1u, 2u, 3u};
    Sf y = {t2, 3u, 0u, 8u};
    thread const Sf &r = c >= 2u ? y : x;
    float4 v = r.tex.read(uint2(r.x, r.y));
    o[0] = uint(v.x) * 10u + uint(v.y) * 100u + uint(v.z) + r.k;
    o[1] = rd(r);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sa x = {t3, 1u, 2u, 0u, 5u};
    Sa y = {t3, 3u, 3u, 2u, 9u};
    thread const Sa &r = (c & 1u) != 0u ? y : x;
    o[0] = r.tex.read(uint2(r.x, r.y), r.layer).x + r.k;
    o[1] = rd(r) + r.layer * 1000u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sw x = {t1, 2u, 2u, 30u};
    Sw y = {t1, 4u, 5u, 40u};
    thread Sw &r = c == 1u || c == 2u ? y : x;
    r.tex.write(uint4(500u + r.k, 0u, 0u, 1u), uint2(r.x, r.y));
    o[0] = r.tex.read(uint2(r.x, r.y)).x + c;
    o[1] = rd(r);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su arr[2] = {{t0, 0u, 7u, 1u}, {t0, 7u, 0u, 2u}};
    thread const Su &r = arr[c & 1u];
    thread const Su *p = &arr[(c + 1u) & 1u];
    o[0] = r.tex.read(uint2(r.x, r.y)).x + r.k;
    o[1] = rd(*p);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sv x = {t0, uint2(3u, 4u), 6u};
    Sv y = {t0, uint2(6u, 3u), 12u};
    thread const Sv &r = (c & 2u) != 0u ? y : x;
    o[0] = r.m();
    o[1] = rd(r);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 1u, 0u, 14u};
    Su y = {t0, 0u, 5u, 17u};
    thread const Su &r = c == 0u || c == 3u ? x : y;
    o[0] = r.tex.read(uint2((r.x + 1u) & 7u, r.y)).x + r.k;
    o[1] = rd2(r, c);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 5u, 2u, 21u};
    Su y = {t0, 2u, 7u, 23u};
    thread const Su *p = &x;
    if ((c & 1u) != 0u) { p = &y; }
    if (c == 2u) { p = &y; }
    o[0] = p->tex.read(uint2(p->x, p->y)).x + p->k;
    o[1] = rdp(p) + rd(*p);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 4u, 4u, 3u};
    Su y = {t0, 1u, 6u, 8u};
    uint sum = c * 1000u;
    for (uint i = 0u; i < 4u; i++) {
        thread const Su &r = ((c + i) & 1u) != 0u ? y : x;
        sum += rd(r) + i * 100u;
    }
    thread const Su &r = (c & 1u) != 0u ? y : x;
    o[0] = sum;
    o[1] = r.tex.read(uint2(r.x, r.y)).x + r.k;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sn x = {{t0, 2u, 6u, 3u}, 10u};
    Sn y = {{t0, 6u, 2u, 4u}, 20u};
    thread const Sn &r = c < 2u ? x : y;
    o[0] = r.inner.tex.read(uint2(r.inner.x, r.inner.y)).x + r.k;
    o[1] = rd(r.inner) + r.k * 2u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 7u, 7u, 31u};
    Su y = {t0, 0u, 0u, 37u};
    uint sel = uint(a[c]) & 1u;
    thread const Su &r = sel != 0u ? y : x;
    o[0] = r.tex.read(uint2(r.x, r.y)).x + b[c];
    o[1] = rd(r) + sel * 1000u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su x = {t0, 3u, 1u, 41u};
    Su y = {t0, 1u, 3u, 43u};
    thread const Su *p = pick(x, y, c & 1u);
    o[0] = p->tex.read(uint2(p->x, p->y)).x + p->k;
    o[1] = rd(*p) + rdp(p);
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

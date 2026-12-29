// txr1tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{813u,3513u},{916u,4316u},{1019u,5119u},{1122u,5922u}}},
{"q02",{{115u,4321u},{979u,5277u},{1715u,6121u},{2579u,7077u}}},
{"q03",{{10240u,10245u},{10724u,11248u},{11208u,12251u},{11692u,12230u}}},
{"q04",{{281u,665u},{1089u,2272u},{1897u,3879u},{2705u,5486u}}},
{"q05",{{2410u,570u},{2573u,1313u},{2616u,2176u},{2779u,2919u}}},
{"q06",{{1679u,1039u},{1782u,1047u},{1885u,1055u},{1988u,1063u}}},
{"q07",{{3947u,827u},{1188u,4500u},{4245u,2477u},{1264u,6372u}}},
{"q08",{{964u,6392u},{1783u,6510u},{2602u,6628u},{3421u,6746u}}},
{"q09",{{947u,9826u},{1819u,9305u},{2691u,9584u},{3691u,9959u}}},
{"q10",{{4516u,22563u},{9026u,18177u},{11836u,11691u},{18546u,9505u}}},
{"q11",{{6288u,152u},{582u,630u},{1279u,601u},{1973u,567u}}},
{"q12",{{510u,442u},{523u,448u},{536u,454u},{549u,460u}}},
{"q13",{{5470u,5477u},{8712u,8724u},{11954u,11971u},{15196u,15218u}}},
{"q14",{{5050u,1762u},{5156u,2570u},{5262u,3378u},{5368u,4186u}}},
{"q15",{{544u,557u},{2150u,1365u},{3756u,2173u},{5362u,2981u}}},
{"q16",{{3335u,17161u},{3074u,16655u},{2813u,15125u},{2552u,16219u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S {
    texture2d<uint> p;
    texture2d<uint, access::read_write> q;
    uint k;
};

__attribute__((noinline)) S make(texture2d<uint> u, texture2d<uint, access::read_write> v, uint k) {
    S s = {u, v, k};
    return s;
}
__attribute__((noinline)) uint rd(thread const S &s, uint x, uint y) {
    return s.p.read(uint2(x & 7u, y & 7u)).x + s.k * 3u;
}
__attribute__((noinline)) uint rq(thread const S &s, uint x, uint y) {
    return s.q.read(uint2(x & 7u, y & 7u)).x + s.k;
}
__attribute__((noinline)) uint wr(thread const S &s, uint x, uint y, uint v) {
    s.q.write(uint4(v, 0u, 0u, 1u), uint2(x & 7u, y & 7u));
    return s.q.read(uint2(x & 7u, y & 7u)).x + s.k * 5u;
}
__attribute__((noinline)) uint sumr(thread const S &s, uint n) {
    uint acc = s.k;
    for (uint i = 0u; i < n; i++) acc += s.p.read(uint2((s.k + i) & 7u, (i + 2u) & 7u)).x;
    return acc;
}
__attribute__((noinline)) uint2 both(thread const S &s, uint x, uint y) {
    return uint2(s.p.read(uint2(x & 7u, y & 7u)).x + s.k, s.q.read(uint2(x & 7u, y & 7u)).x + s.k * 2u);
}
__attribute__((noinline)) uint dims(thread const S &s) {
    return s.p.get_width() * 100u + s.q.get_height() * 10u + s.k;
}
__attribute__((noinline)) uint pick(thread const S &s, bool use_p, uint x, uint y) {
    if (use_p) return rd(s, x, y);
    return rq(s, x, y);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 2u); o[0] = rd(e, c, 1u); o[1] = rd(e, 3u, c + 4u); }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, b[c] & 15u); o[0] = wr(e, c, 2u, rd(e, 1u, c)); o[1] = rq(e, c, 2u) + rd(e, c + 2u, 5u); }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c * 7u + 1u); uint acc = 0u; for (uint i = 0u; i < 4u; i++) acc += rd(e, i + c, i * 2u); o[0] = acc; o[1] = acc + wr(e, c, 6u, acc & 1023u); }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 3u); S d = e; d.k += 10u; o[0] = wr(d, c, 1u, rd(e, 2u, c)); o[1] = rq(e, c, 1u) + rd(d, 4u, c); }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S arr[2] = {make(t0, t1, c + 1u), make(t0, t1, c + 21u)}; o[0] = rd(arr[c & 1u], c, 3u); o[1] = rd(arr[(c + 1u) & 1u], 5u, c); }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 4u); S d = make(e.p, e.q, e.k + 20u); o[0] = rd(d, c, 2u); o[1] = wr(d, 6u, c, rd(e, 1u, 1u)); }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { uint k = c < 2u ? c + 30u : c + 40u; S e = make(t0, t1, k); uint v = wr(e, c, 4u, 500u + c); o[0] = v + pick(e, c % 2u == 0u, c, 4u); o[1] = pick(e, c % 2u != 0u, c, 4u) + rd(e, 2u, c); }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 8u); uint v = wr(e, 2u, c, 700u + c * 13u); S d = make(t0, t1, e.k + 9u); uint2 pr = both(d, 2u, c); o[0] = v + pr.x; o[1] = pr.y + rd(d, c, 7u); }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, uint(a[20u + c * 31u]) & 31u); o[0] = dims(e) + rd(e, c, c); o[1] = dims(e) * 2u + sumr(e, 3u); }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c * 3u + 2u); o[0] = sumr(e, c + 2u); o[1] = sumr(e, 5u - c) + wr(e, c, 0u, sumr(e, 2u)); }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, (b[c + 4u] >> 4u) & 31u); o[0] = rd(e, uint(a[5u + c]) & 7u, uint(a[100u + c * 7u]) & 7u); o[1] = wr(e, uint(a[50u + c]) & 7u, c, b[c] & 511u); }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 11u); S d = make(t0, t1, c + 31u); uint v = wr(e, 3u, 3u, 100u + c); v += wr(d, 3u, 3u, 200u + c * 2u); o[0] = v; o[1] = rq(e, 3u, 3u) + rq(d, 3u, 3u); }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 1u); uint acc = 0u; for (uint i = 0u; i < 4u; i++) { e.k += i + c; acc += rd(e, i, c + i); } o[0] = acc; o[1] = acc + e.k; }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 6u); for (uint i = 0u; i < 3u; i++) wr(e, i + c, 5u, rd(e, i, 1u)); uint2 pr = both(e, c + 1u, 5u); o[0] = pr.x + pr.y; o[1] = both(e, c + 2u, 5u).y + rd(e, 7u, c); }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c + 50u); uint v = rd(e, 1u, c); e = make(t0, t1, c + 60u); o[0] = v + rd(e, 1u, c); o[1] = wr(e, c, 7u, v); }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { S e = make(t0, t1, c * 11u + 3u); uint acc = dims(e); for (uint i = 0u; i < 4u; i++) acc += wr(e, i, c + i, rd(e, c + i, i) & 1023u); o[0] = acc; o[1] = acc + sumr(e, 4u) + rq(e, 2u, c + 2u); }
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

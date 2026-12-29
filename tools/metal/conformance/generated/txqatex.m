// txqatex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{6180u,0u},{6181u,777u},{6182u,0u},{6183u,0u}}},
{"q02",{{5067u,5076u},{5068u,5077u},{5069u,0u},{5070u,0u}}},
{"q03",{{1316u,1107u},{2316u,1107u},{1316u,1107u},{2316u,1107u}}},
{"q04",{{55u,2230u},{56u,2240u},{57u,2250u},{0u,2260u}}},
{"q05",{{6074u,0u},{6074u,0u},{6074u,6076u},{6074u,6077u}}},
{"q06",{{1074u,1646u},{574u,1146u},{574u,1146u},{574u,1146u}}},
{"q07",{{0u,403u},{0u,404u},{1203u,405u},{0u,406u}}},
{"q08",{{4014u,0u},{4015u,4023u},{4016u,4024u},{4017u,4025u}}},
{"q09",{{33075u,11025u},{33078u,11026u},{33081u,11027u},{33084u,33084u}}},
{"q10",{{1802u,901u},{1804u,902u},{1806u,1234u},{1808u,1234u}}},
{"q11",{{434u,437u},{436u,0u},{438u,441u},{440u,443u}}},
{"q12",{{84u,0u},{91u,115u},{98u,0u},{105u,0u}}},
{"q13",{{32u,49u},{132u,1149u},{232u,2249u},{332u,0u}}},
{"q14",{{9975u,19951u},{6750u,19951u},{10175u,19951u},{6950u,19951u}}},
{"q15",{{360u,9999u},{368u,11u},{376u,12u},{384u,13u}}},
{"q16",{{30202u,0u},{30203u,125u},{30204u,125u},{30205u,125u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Step { uint pos; uint val; uint add; };
struct Pair2 { uint first; uint second; };
static void put1(texture2d<uint, access::read_write> t, uint2 p, uint v) {
    t.write(uint4(v, 0u, 0u, 0u), p);
}
static uint get1(texture2d<uint, access::read_write> t, uint2 p) {
    return t.read(p).x;
}
static uint twice1(texture2d<uint, access::read_write> t, uint2 p, uint v, uint add) {
    put1(t, p, v);
    t.fence();
    uint r1 = get1(t, p);
    put1(t, p, r1 + add);
    t.fence();
    return get1(t, p);
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(1u, 2u);
    put1(t1, p, uint(a[10]) + b[3]);
    t1.fence();
    uint r1 = get1(t1, p);
    put1(t1, p, r1 * 2u + c);
    t1.fence();
    uint r2 = get1(t1, p);
    if (c == 1u) { put1(t1, uint2(5u, 5u), 777u); }
    t1.fence();
    o[0] = r2; o[1] = get1(t1, uint2(5u, 5u));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint x = (uint(a[20]) + c) & 7u;
    uint2 p = uint2(x, 3u);
    uint r = twice1(t1, p, b[5] + uint(a[1]), 40u + c);
    if (c < 2u) { put1(t1, uint2(0u, 7u), r + 9u); }
    t1.fence();
    o[0] = r; o[1] = get1(t1, uint2(0u, 7u));
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(2u, 2u);
    put1(t1, p, t0.read(uint2(3u, 1u)).x);
    t1.fence();
    uint r1 = get1(t1, p);
    put1(t1, p, r1 + t3.read(uint2(1u, 2u), 2u).x);
    t1.fence();
    uint r2 = get1(t1, p);
    if ((c & 1u) != 0u) { put1(t1, p, r2 + 1000u); t1.fence(); }
    o[0] = get1(t1, p); o[1] = r1;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Step st; st.pos = 4u; st.val = b[2] + c * 10u; st.add = uint(a[30]);
    uint2 p = uint2(st.pos, 0u);
    uint r = twice1(t1, p, st.val, st.add);
    uint2 q = uint2(7u, 7u);
    if (c != 3u) { put1(t1, q, 55u + c); }
    t1.fence();
    o[0] = get1(t1, q); o[1] = r;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint2 p = uint2(i, 1u);
        put1(t1, p, b[i] + i);
        t1.fence();
        sum += get1(t1, p);
    }
    uint2 p = uint2(1u, 1u);
    put1(t1, p, sum);
    t1.fence();
    uint r = get1(t1, p);
    if (c >= 2u) { put1(t1, uint2(6u, 6u), r + c); }
    t1.fence();
    o[0] = r; o[1] = get1(t1, uint2(6u, 6u));
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(3u, 4u);
    put1(t1, p, uint(a[100]) * 3u);
    t1.fence();
    uint r1 = get1(t1, p);
    if (c == 0u) { put1(t1, p, r1 + 500u); }
    t1.fence();
    uint r2 = get1(t1, p);
    put1(t1, p, r2 + 1u);
    t1.fence();
    o[0] = get1(t1, p); o[1] = r1 + r2;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint y = (c + 2u) & 7u;
    uint2 p = uint2(2u, y);
    uint r = twice1(t1, p, 100u + uint(a[7]), b[1] & 255u);
    uint2 q = uint2(2u, (y + 1u) & 7u);
    if (c == 2u) { put1(t1, q, r * 3u); }
    t1.fence();
    o[0] = get1(t1, q); o[1] = r + y;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Pair2 pr; pr.first = 0u; pr.second = 0u;
    uint2 p = uint2(0u, 0u);
    put1(t1, p, uint(t2.read(uint2(2u, 3u)).z) + b[4]);
    t1.fence();
    pr.first = get1(t1, p);
    put1(t1, p, pr.first - 17u + c);
    t1.fence();
    pr.second = get1(t1, p);
    if (c > 0u) { put1(t1, uint2(4u, 4u), pr.second + 8u); }
    t1.fence();
    o[0] = pr.second; o[1] = get1(t1, uint2(4u, 4u));
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint acc = 0u;
    for (uint i = 0u; i < 3u; i++) {
        uint2 p = uint2(5u, i);
        uint r = twice1(t1, p, b[i + 10u], 7u + i + c);
        acc += r;
    }
    if (c == 3u) { put1(t1, uint2(5u, 1u), acc); t1.fence(); }
    o[0] = acc; o[1] = get1(t1, uint2(5u, 1u));
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2((uint(a[50]) & 3u) + c, 6u);
    put1(t1, p, 900u + c);
    t1.fence();
    uint r1 = get1(t1, p);
    put1(t1, uint2(6u, 0u), r1 + 1u);
    t1.fence();
    uint r2 = get1(t1, uint2(6u, 0u));
    put1(t1, p, r2 * 2u);
    t1.fence();
    if ((c & 2u) != 0u) { put1(t1, uint2(6u, 0u), 1234u); t1.fence(); }
    o[0] = get1(t1, p); o[1] = get1(t1, uint2(6u, 0u));
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    s[0] = uchar(200u + c);
    uint2 p = uint2(7u, 1u);
    put1(t1, p, uint(s[0]) + b[0]);
    t1.fence();
    uint r1 = get1(t1, p);
    s[1] = uchar(r1 & 255u);
    put1(t1, p, r1 + uint(s[1]));
    t1.fence();
    uint r2 = get1(t1, p);
    if (c != 1u) { put1(t1, uint2(1u, 7u), r2 + 3u); }
    t1.fence();
    o[0] = r2; o[1] = get1(t1, uint2(1u, 7u));
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = 10u;
    uint2 p = uint2(4u, 5u);
    for (uint i = 0u; i < 3u; i++) {
        put1(t1, p, v);
        t1.fence();
        v = get1(t1, p) * 2u + c + i;
    }
    put1(t1, p, v);
    t1.fence();
    if (c == 1u) { put1(t1, uint2(4u, 6u), v + uint(a[3])); }
    t1.fence();
    o[0] = get1(t1, p); o[1] = get1(t1, uint2(4u, 6u));
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(c, c + 1u);
    uint r = twice1(t1, p, t0.read(uint2(c, 0u)).x, 25u);
    uint2 q = uint2(c + 4u, c + 1u);
    if (c < 3u) { put1(t1, q, r + b[c]); }
    t1.fence();
    o[0] = r; o[1] = get1(t1, q);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(6u, 3u);
    put1(t1, p, b[20] - uint(a[9]));
    t1.fence();
    uint r1 = get1(t1, p);
    if ((c & 1u) == 0u) { put1(t1, p, r1 / 2u); } else { put1(t1, p, r1 / 3u); }
    t1.fence();
    uint r2 = get1(t1, p);
    put1(t1, p, r2 + c * 100u);
    t1.fence();
    o[0] = get1(t1, p); o[1] = r1;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint2 p = uint2(i, i);
        put1(t1, p, (i + 1u) * 10u + c);
        t1.fence();
        sum += get1(t1, p);
    }
    uint2 p = uint2(3u, 3u);
    put1(t1, p, sum);
    t1.fence();
    uint r = get1(t1, p);
    if (c == 0u) { put1(t1, uint2(0u, 0u), 9999u); t1.fence(); }
    o[0] = r; o[1] = get1(t1, uint2(0u, 0u));
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Step st; st.pos = (uint(a[77]) & 7u); st.val = b[30] + c; st.add = 60u;
    uint2 p = uint2(st.pos, 7u);
    uint r1 = twice1(t1, p, st.val, st.add);
    uint r2 = twice1(t1, p, r1 + 5u, st.add * 2u);
    if (c >= 1u) { put1(t1, uint2(7u, 0u), r2 - r1); }
    t1.fence();
    o[0] = r2; o[1] = get1(t1, uint2(7u, 0u));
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

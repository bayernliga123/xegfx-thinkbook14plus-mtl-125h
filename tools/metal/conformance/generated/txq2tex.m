// txq2tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1017u,1056u},{1027u,1066u},{1037u,1076u},{1047u,1086u}}},
{"q02",{{300u,100u},{303u,101u},{306u,102u},{309u,103u}}},
{"q03",{{100u,200u},{104u,210u},{108u,220u},{112u,230u}}},
{"q04",{{7104u,120u},{7105u,120u},{7106u,120u},{7107u,120u}}},
{"q05",{{222u,444u},{225u,450u},{228u,456u},{231u,462u}}},
{"q06",{{50u,151u},{55u,166u},{60u,181u},{65u,196u}}},
{"q07",{{700u,0u},{701u,1u},{702u,2u},{703u,3u}}},
{"q08",{{164u,53u},{164u,52u},{164u,53u},{164u,52u}}},
{"q09",{{444u,444u},{445u,445u},{446u,446u},{447u,447u}}},
{"q10",{{1712u,1707u},{1812u,1807u},{1912u,1907u},{2012u,2007u}}},
{"q11",{{424u,215u},{625u,315u},{426u,215u},{627u,315u}}},
{"q12",{{51u,42u},{152u,143u},{253u,244u},{354u,345u}}},
{"q13",{{160u,44u},{165u,462u},{170u,126u},{175u,770u}}},
{"q14",{{324u,41u},{324u,40u},{324u,41u},{324u,40u}}},
{"q15",{{72u,240u},{108u,360u},{144u,480u},{180u,600u}}},
{"q16",{{100u,1000u},{104u,1102u},{108u,1208u},{112u,1318u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[0] >> 4) & 1u;
    arr[idx].write(uint4(b[1] + c * 10u, 0u, 0u, 0u), uint2(2u, 3u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(2u, 3u)).x;
    o[0] = v;
    o[1] = v + idx + uint(a[5]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[2] / 1000u) & 1u;
    arr[idx].write(uint4(100u + c, 0u, 0u, 0u), uint2(0u, 1u));
    arr[idx].write(uint4(200u + c * 2u, 0u, 0u, 0u), uint2(7u, 1u));
    t1.fence();
    uint v0 = arr[idx ^ 1u].read(uint2(0u, 1u)).x;
    uint v1 = arr[idx ^ 1u].read(uint2(7u, 1u)).x;
    o[0] = v0 + v1;
    o[1] = v1 - v0 + idx;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[3] >> 2) & 1u;
    for (uint i = 0u; i < 4u; i++) {
        arr[idx].write(uint4(10u * (i + 1u) + c, 0u, 0u, 0u), uint2(i, 2u));
    }
    t1.fence();
    uint sum = 0u;
    uint wsum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint v = arr[idx ^ 1u].read(uint2(3u - i, 2u)).x;
        sum += v;
        wsum += v * (i + 1u);
    }
    o[0] = sum;
    o[1] = wsum;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[5] + b[6]) & 1u;
    uint x = uint(a[10]) & 7u;
    uint y = (uint(a[11]) >> 3) & 7u;
    arr[idx].write(uint4(b[7] + uint(a[12]), 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(x, y)).x;
    o[0] = v + c;
    o[1] = x * 100u + y * 10u + idx;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[8] >> 5) & 1u;
    arr[idx].write(uint4(111u, 0u, 0u, 0u), uint2(4u, 4u));
    arr[idx].write(uint4(222u + c * 3u, 0u, 0u, 0u), uint2(4u, 4u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(4u, 4u)).x;
    o[0] = v;
    o[1] = v * 2u + idx;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[9] / 7u) & 1u;
    arr[idx].write(uint4(50u + c * 5u, 0u, 0u, 0u), uint2(1u, 6u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(1u, 6u)).x;
    arr[idx ^ 1u].write(uint4(v * 3u + 1u, 0u, 0u, 0u), uint2(2u, 6u));
    t1.fence();
    uint w = arr[idx].read(uint2(2u, 6u)).x;
    o[0] = v;
    o[1] = w;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[10] >> 1) & 1u;
    uint val = select(700u + c, 900u + c, idx == 1u);
    arr[idx].write(uint4(val, 0u, 0u, 0u), uint2(5u, 0u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(5u, 0u)).x;
    o[0] = v;
    o[1] = idx * 1000u + c;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[11] + c) & 1u;
    for (uint i = 0u; i < 8u; i++) {
        arr[idx].write(uint4(i * i + 3u, 0u, 0u, 0u), uint2(i, i));
    }
    t1.fence();
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += arr[idx ^ 1u].read(uint2(i, i)).x;
    }
    o[0] = sum;
    o[1] = arr[idx ^ 1u].read(uint2(7u, 7u)).x + idx;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[12] >> 3) & 1u;
    arr[idx].write(uint4(444u + c, 0u, 0u, 0u), uint2(3u, 3u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(3u, 3u)).x;
    uint n = arr[idx ^ 1u].read(uint2(4u, 3u)).x;
    uint m = arr[idx ^ 1u].read(uint2(3u, 4u)).x;
    o[0] = v + n + m;
    o[1] = v - n + idx;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[13] / 100u) & 1u;
    uint src = t0.read(uint2(c + 1u, 2u)).x;
    arr[idx].write(uint4(src + 5u, 0u, 0u, 0u), uint2(6u, 6u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(6u, 6u)).x;
    o[0] = v;
    o[1] = src + idx;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[14] >> 6) & 1u;
    uint src = t3.read(uint2(1u, 2u), c & 1u).x + t3.read(uint2(3u, 0u), 2u).x;
    arr[idx].write(uint4(src * 2u + c, 0u, 0u, 0u), uint2(0u, 7u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(0u, 7u)).x;
    o[0] = v;
    o[1] = src + t3.get_array_size();
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[15] + 1u) & 1u;
    float4 f = t2.read(uint2(c, 3u));
    uint src = uint(f.x) * 100u + uint(f.y) * 10u + uint(f.z);
    arr[idx].write(uint4(src + 9u, 0u, 0u, 0u), uint2(7u, 7u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(7u, 7u)).x;
    o[0] = v;
    o[1] = src + idx * 7u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[16] >> 2) & 1u;
    for (uint i = 0u; i < 5u; i++) {
        arr[idx].write(uint4(20u + i * 6u + c, 0u, 0u, 0u), uint2(2u, i));
    }
    t1.fence();
    uint sum = 0u;
    uint prod = 1u;
    for (uint i = 0u; i < 5u; i++) {
        uint v = arr[idx ^ 1u].read(uint2(2u, i)).x;
        sum += v;
        prod = prod * (v & 3u) + v;
    }
    o[0] = sum;
    o[1] = prod;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = ((b[17] / 1000u) + c) & 1u;
    uint x = (b[18] >> 3) & 7u;
    arr[idx].write(uint4(uint(a[20]) + b[19] / 1000u, 0u, 0u, 0u), uint2(x, 5u));
    t1.fence();
    uint v = arr[idx ^ 1u].read(uint2(x, 5u)).x;
    s[0] = uchar(v & 255u);
    o[0] = v + uint(s[0]);
    o[1] = x * 10u + idx;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[20] >> 4) & 1u;
    for (uint i = 0u; i < 8u; i++) {
        arr[idx].write(uint4((i + 1u) * (c + 2u), 0u, 0u, 0u), uint2(i, c));
    }
    t1.fence();
    uint sum = 0u;
    uint wsum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint v = arr[idx ^ 1u].read(uint2(i, c)).x;
        sum += v;
        wsum += v * (8u - i);
    }
    o[0] = sum;
    o[1] = wsum;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    array<texture2d<uint, access::read_write>, 2> arr = {t1, t1};
    uint idx = (b[21] + b[22]) & 1u;
    arr[idx].write(uint4(10u + c, 0u, 0u, 0u), uint2(1u, 1u));
    arr[idx].write(uint4(20u + c, 0u, 0u, 0u), uint2(2u, 1u));
    arr[idx].write(uint4(30u + c, 0u, 0u, 0u), uint2(1u, 2u));
    arr[idx].write(uint4(40u + c, 0u, 0u, 0u), uint2(2u, 2u));
    t1.fence();
    uint v0 = arr[idx ^ 1u].read(uint2(1u, 1u)).x;
    uint v1 = arr[idx ^ 1u].read(uint2(2u, 1u)).x;
    uint v2 = arr[idx ^ 1u].read(uint2(1u, 2u)).x;
    uint v3 = arr[idx ^ 1u].read(uint2(2u, 2u)).x;
    o[0] = v0 + v1 + v2 + v3;
    o[1] = v0 * v3 + v1 * v2 + idx;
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

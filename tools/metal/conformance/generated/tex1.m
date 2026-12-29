// tex1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2407u,3107u},{2507u,3007u},{2607u,2907u},{2707u,2807u}}},
{"q02",{{15656u,1607u},{22056u,2507u},{28456u,3407u},{34856u,4307u}}},
{"q03",{{55u,1u},{1055u,1u},{2055u,1u},{3055u,1u}}},
{"q04",{{360u,10u},{368u,21u},{376u,32u},{384u,43u}}},
{"q05",{{4207u,100u},{4307u,100u},{4407u,100u},{4507u,100u}}},
{"q06",{{8u,15u},{109u,115u},{210u,215u},{11u,15u}}},
{"q07",{{0u,32u},{4u,36u},{8u,40u},{12u,44u}}},
{"q08",{{2u,2u},{2u,18u},{2u,34u},{2u,50u}}},
{"q09",{{12u,12u},{12u,28u},{12u,44u},{12u,60u}}},
{"q10",{{4u,4u},{4u,20u},{4u,36u},{4u,52u}}},
{"q11",{{0u,16u},{0u,20u},{0u,24u},{0u,28u}}},
{"q12",{{8u,4u},{24u,8u},{8u,4u},{24u,8u}}},
{"q13",{{8083u,4448u},{8083u,4448u},{8083u,4448u},{8083u,4448u}}},
{"q14",{{15363u,807u},{16263u,907u},{17163u,1007u},{18063u,1107u}}},
{"q15",{{4u,4u},{3u,19u},{4u,36u},{3u,51u}}},
{"q16",{{5007u,5507u},{5107u,5407u},{5207u,5307u},{5307u,5207u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

static uint read_texel(texture2d<uint> tex, uint2 coord) {
    return tex.read(coord).x;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t0.read(uint2(c, 3u)).x;
    o[1] = t0.read(uint2(7u - c, 3u)).x;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint row = c + 2u;
    uint sum = 0u;
    for (uint x = 0u; x < 8u; x++) sum += t0.read(uint2(x, row)).x;
    o[0] = sum;
    o[1] = t0.read(uint2(c, row)).x;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 coord = uint2(c + 1u, 2u);
    t1.write(uint4(b[c] + uint(a[5]), 0u, 0u, 0u), coord);
    t1.fence();
    uint4 v = t1.read(coord);
    o[0] = v.x;
    o[1] = v.y + v.z + v.w;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++)
        t1.write(uint4((i + 1u) * 10u + c, 0u, 0u, 0u), uint2(i, c));
    t1.fence();
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += t1.read(uint2(i, c)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, c)).x;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 v = t0.read(uint2(c + 2u, 5u));
    o[0] = v.x + 1000u * v.y;
    o[1] = 100u * v.w + 10u * v.z + v.y;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint layer = c % 3u;
    o[0] = t3.read(uint2(c, 2u), layer).x;
    o[1] = t3.read(uint2(3u, 3u), layer).x;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, filter::nearest, address::clamp_to_edge);
    float4 v = t2.sample(smp, float2(float(c) + 0.5f, 2.5f));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, filter::linear, address::clamp_to_edge);
    float4 v = t2.sample(smp, float2(1.0f, float(c) + 0.5f));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, filter::nearest, address::clamp_to_edge);
    float4 v = t2.sample(smp, float2(10.5f, float(c) + 0.5f));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::normalized, filter::nearest, address::repeat);
    float4 v = t2.sample(smp, float2(5.5f, float(c) + 0.5f) / 4.0f);
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, filter::nearest, address::clamp_to_zero);
    float4 v = t2.sample(smp, float2(-1.5f, float(c) + 0.5f));
    float4 w = t2.sample(smp, float2(float(c) + 0.5f, 1.5f));
    o[0] = uint(round(v.z * 4.0f));
    o[1] = uint(round(w.z * 4.0f));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler smp(coord::pixel, filter::linear, address::clamp_to_edge);
    float4 g = t2.gather(smp, float2(1.0f + float(c & 1u), 1.0f + float(c >> 1u)), int2(0), component::x);
    o[0] = uint(round((g.x + g.y + g.z + g.w) * 4.0f));
    o[1] = uint(round(max(max(g.x, g.y), max(g.z, g.w)) * 4.0f));
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t0.get_width() * 1000u + t0.get_height() * 10u + t3.get_array_size();
    o[1] = t2.get_width() * 1000u + t2.get_height() * 100u + t3.get_height() * 10u + t1.get_width();
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint dy = 0u; dy < 3u; dy++)
        for (uint dx = 0u; dx < 3u; dx++)
            t1.write(uint4(t0.read(uint2(c + dx, 1u + dy)).x, 0u, 0u, 0u), uint2(2u + dx, 3u + dy));
    t1.fence();
    uint sum = 0u;
    for (uint dy = 0u; dy < 3u; dy++)
        for (uint dx = 0u; dx < 3u; dx++)
            sum += t1.read(uint2(2u + dx, 3u + dy)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(2u, 3u)).x;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::pixel, filter::nearest, address::clamp_to_edge);
    constexpr sampler sl(coord::pixel, filter::linear, address::clamp_to_edge);
    sampler smp = ((c & 1u) != 0u) ? sl : sn;
    float4 v = t2.sample(smp, float2(1.25f, float(c) + 0.5f));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = read_texel(t0, uint2(c + 2u, 6u));
    o[1] = read_texel(t0, uint2(7u - c, 6u));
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

// tex2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4u,20u},{3u,19u},{4u,20u},{3u,19u}}},
{"q02",{{7u,39u},{7u,39u},{8u,40u},{8u,40u}}},
{"q03",{{4u,20u},{3u,19u},{2u,26u},{4u,20u}}},
{"q04",{{8u,8u},{8u,8u},{9u,9u},{9u,9u}}},
{"q05",{{3u,35u},{11u,59u},{22u,86u},{34u,114u}}},
{"q06",{{12u,60u},{10u,58u},{12u,60u},{10u,58u}}},
{"q07",{{48u,12u},{24u,0u},{48u,12u},{24u,0u}}},
{"q08",{{4u,36u},{4u,36u},{5u,37u},{5u,37u}}},
{"q09",{{0u,32u},{7u,39u},{15u,47u},{23u,55u}}},
{"q10",{{9u,41u},{3u,19u},{9u,41u},{3u,19u}}},
{"q11",{{12u,28u},{0u,0u},{12u,28u},{0u,0u}}},
{"q12",{{4u,20u},{4u,21u},{5u,23u},{5u,24u}}},
{"q13",{{1007u,1907u},{106u,211u},{1007u,1907u},{106u,211u}}},
{"q14",{{1007u,1907u},{510u,610u},{1007u,1907u},{530u,630u}}},
{"q15",{{6u,12u},{106u,112u},{206u,212u},{6u,12u}}},
{"q16",{{0u,32u},{3u,35u},{7u,39u},{11u,43u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct UintPair { uint x; uint y; };

constexpr sampler kNearestPixel(coord::pixel, address::clamp_to_edge, filter::nearest);
constexpr sampler kLinearPixel(coord::pixel, address::clamp_to_edge, filter::linear);
constexpr sampler kLinearPixelZero(coord::pixel, address::clamp_to_zero, filter::linear);
constexpr sampler kLinearRepeat(coord::normalized, address::repeat, filter::linear);
constant bool kUseLinear = true;

static uint q4(float x) { return uint(round(x * 4.0f)); }
static float4 sample_with(texture2d<float> tex, sampler smp, float2 coord) {
    return tex.sample(smp, coord);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = ((c & 1u) != 0u) ? kLinearPixel : kNearestPixel;
    float4 v = t2.sample(smp, float2(1.25f, 1.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = kNearestPixel;
    if (c < 2u) { smp = kLinearPixel; } else { smp = kNearestPixel; }
    float4 v = t2.sample(smp, float2(2.25f, 2.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = kNearestPixel;
    switch (c) {
        case 1u: smp = kLinearPixel; break;
        case 2u: smp = kLinearRepeat; break;
        default: smp = kNearestPixel; break;
    }
    float4 v = t2.sample(smp, float2(1.25f, 1.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = sample_with(t2, (c >= 2u) ? kLinearPixel : kNearestPixel, float2(2.75f, 0.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 acc = float4(0.0f);
    for (uint i = 0u; i < 2u + c; i++) {
        sampler smp = ((i & 1u) != 0u) ? kLinearPixel : kNearestPixel;
        acc += t2.sample(smp, float2(0.25f + float(i), 1.5f));
    }
    o[0] = q4(acc.x); o[1] = q4(acc.z);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = ((c & 1u) != 0u) ? kLinearPixel : kNearestPixel;
    float4 v = t2.sample(smp, float2(1.25f, 1.5f)) + t2.sample(smp, float2(2.25f, 2.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = ((c & 1u) != 0u) ? kLinearPixelZero : kLinearPixel;
    float4 g = t2.gather(smp, float2(4.0f, 2.0f));
    o[0] = q4(g.x + g.y + g.z + g.w);
    o[1] = q4(min(min(g.x, g.y), min(g.z, g.w)));
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = ((c & 2u) != 0u) ? kLinearPixel : kNearestPixel;
    float4 v = t2.sample(smp, float2(1.75f, 2.5f), level(0.0f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = float2(0.25f + float(c), 1.5f);
    float4 v = sample_with(t2, kNearestPixel, coord) + sample_with(t2, kLinearPixel, coord);
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = ((c & 1u) != 0u) ? float2(1.25f, 1.5f) : float2(2.75f, 2.5f);
    float4 v = t2.sample(kLinearPixel, coord);
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = ((c & 1u) != 0u) ? kLinearPixelZero : kLinearPixel;
    float4 v = t2.sample(smp, float2(5.5f, 1.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = float2(1.75f, 1.75f);
    float4 v = mix(t2.sample(kNearestPixel, coord), t2.sample(kLinearPixel, coord), float(c) * 0.25f);
    o[0] = q4(v.x); o[1] = q4(v.z);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    UintPair p;
    if ((c & 1u) != 0u) {
        p.x = t3.read(uint2(2u, 1u), 1u).x;
        p.y = t3.read(uint2(3u, 2u), 2u).x;
    } else {
        p.x = t0.read(uint2(2u, 1u)).x;
        p.y = t0.read(uint2(3u, 2u)).x;
    }
    o[0] = p.x; o[1] = p.y;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    t1.write(uint4(500u + 10u * c, 0u, 0u, 1u), uint2(2u, 1u));
    t1.write(uint4(600u + 10u * c, 0u, 0u, 1u), uint2(3u, 2u));
    threadgroup_barrier(mem_flags::mem_texture);
    UintPair p;
    if ((c & 1u) != 0u) {
        p.x = t1.read(uint2(2u, 1u)).x;
        p.y = t1.read(uint2(3u, 2u)).x;
    } else {
        p.x = t0.read(uint2(2u, 1u)).x;
        p.y = t0.read(uint2(3u, 2u)).x;
    }
    o[0] = p.x; o[1] = p.y;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint layer = 0u;
    for (uint i = 0u; i <= c; i++) { layer = i % 3u; }
    o[0] = t3.read(uint2(2u, 1u), layer).x;
    o[1] = t3.read(uint2(0u, 3u), layer).x;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    sampler smp = kUseLinear ? kLinearPixel : kNearestPixel;
    float4 v = t2.sample(smp, float2(0.25f + float(c), 2.5f));
    o[0] = q4(v.x); o[1] = q4(v.z);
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

// tex5: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1707u,1000u},{1807u,1000u},{1907u,1000u},{2007u,1000u}}},
{"q02",{{8u,1u},{109u,1u},{210u,1u},{11u,1u}}},
{"q03",{{500u,1u},{510u,1u},{520u,1u},{530u,1u}}},
{"q04",{{0u,16u},{4u,20u},{8u,24u},{12u,28u}}},
{"q05",{{0u,4u},{4u,20u},{8u,36u},{12u,52u}}},
{"q06",{{0u,32u},{4u,36u},{8u,40u},{12u,44u}}},
{"q07",{{8u,0u},{8u,0u},{24u,4u},{24u,4u}}},
{"q08",{{120u,20u},{136u,24u},{184u,36u},{200u,40u}}},
{"q09",{{40260u,120u},{44704u,136u},{58036u,184u},{62480u,200u}}},
{"q10",{{8628u,2507u},{9028u,2607u},{11828u,3307u},{12228u,3407u}}},
{"q11",{{48u,12u},{52u,12u},{56u,12u},{60u,12u}}},
{"q12",{{1u,8u},{1u,8u},{1u,8u},{1u,8u}}},
{"q13",{{443u,11u},{443u,11u},{443u,11u},{443u,11u}}},
{"q14",{{8u,8u},{8u,24u},{8u,40u},{8u,56u}}},
{"q15",{{0u,0u},{8u,2u},{16u,4u},{24u,6u}}},
{"q16",{{12u,28u},{8u,24u},{4u,20u},{0u,16u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

constexpr sampler kNearestPixel(coord::pixel, address::clamp_to_edge, filter::nearest);
constexpr sampler kLinearPixel(coord::pixel, address::clamp_to_edge, filter::linear);
constexpr sampler kLinearZero(coord::pixel, address::clamp_to_zero, filter::linear);
constexpr sampler kNearestNorm(coord::normalized, address::clamp_to_edge, filter::nearest);
constexpr sampler kNearestMirror(coord::normalized, address::mirrored_repeat, filter::nearest);

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 v = t0.read(ushort2(ushort(c + 1u), ushort(2u)));
    o[0] = v.x;
    o[1] = v.w * 1000u + v.y + v.z;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort layer = ushort(c % 3u);
    uint4 v = t3.read(uint2(c, 2u), layer);
    o[0] = v.x;
    o[1] = v.w;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort2 coord = ushort2(ushort(c + 2u), ushort(3u));
    t1.write(uint4(500u + c * 10u, 0u, 0u, 1u), coord);
    atomic_thread_fence(mem_flags::mem_texture, memory_order::memory_order_seq_cst, thread_scope::thread_scope_thread);
    uint4 v = t1.read(coord);
    o[0] = v.x;
    o[1] = v.w;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(kNearestPixel, float2(0.5f, 0.5f), int2(int(c), 1));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(kNearestPixel, float2(0.5f, 0.5f), level(0), int2(1, int(c)));
    o[0] = uint(round(v.y * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(kLinearPixel, float2(float(c) + 0.5f, 2.5f), gradient2d(float2(0), float2(0)));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = float2(float((c & 1u) + 1u) * 0.25f, float((c >> 1) + 1u) * 0.25f);
    float4 g = t2.gather(kNearestNorm, coord, int2(0), component::y);
    o[0] = uint(round((g.x + g.y + g.z + g.w) * 4.0f));
    o[1] = uint(round(g.w * 4.0f));
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 g = t2.gather(kNearestNorm, float2(0.5f, 0.5f), int2(int(c & 1u), int(c >> 1)), component::z);
    o[0] = uint(round((g.x + g.y + g.z + g.w) * 4.0f));
    o[1] = uint(round(g.w * 4.0f));
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = float2(float((c & 1u) + 2u) * 0.25f, float((c >> 1) + 2u) * 0.25f);
    float4 g = t2.gather(kNearestNorm, coord, int2(0), component::z);
    o[0] = uint(round(g.x * 4.0f)) * 1000u + uint(round(g.y * 4.0f)) * 100u
         + uint(round(g.z * 4.0f)) * 10u + uint(round(g.w * 4.0f));
    o[1] = uint(round((g.x + g.y + g.z + g.w) * 4.0f));
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = float2(float((c & 1u) + 2u) * 0.125f, float((c >> 1) + 3u) * 0.125f);
    uint4 g = t0.gather(kNearestNorm, coord);
    o[0] = g.x + g.y + g.z + g.w;
    o[1] = g.x;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.read(uint2(c, 3u), 0u);
    o[0] = uint(round(v.z * 4.0f));
    o[1] = uint(round(v.y * 4.0f));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t2.get_num_mip_levels();
    o[1] = t2.get_width(0u) + t2.get_height(0u);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t3.get_width(0u) * 100u + t3.get_height(0u) * 10u + t3.get_array_size();
    o[1] = t3.get_width(0u) + t3.get_height(0u) + t3.get_array_size();
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(kLinearPixel, float2(2.5f, float(c) + 0.5f), min_lod_clamp(0));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(kLinearZero, float2(0.0f, float(c) + 0.5f));
    o[0] = uint(round(v.z * 4.0f));
    o[1] = uint(round(v.y * 4.0f));
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(kNearestMirror, float2(1.125f + float(c) * 0.25f, 0.375f));
    o[0] = uint(round(v.x * 4.0f));
    o[1] = uint(round(v.z * 4.0f));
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

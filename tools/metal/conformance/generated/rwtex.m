// rwtex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2464u,7u},{2528u,18u},{2592u,29u},{2656u,40u}}},
{"q02",{{14304u,255u},{14240u,253u},{14176u,251u},{14112u,249u}}},
{"q03",{{202240u,810u},{202240u,910u},{202240u,1010u},{202240u,1110u}}},
{"q04",{{113652u,907u},{113652u,1807u},{113652u,2707u},{113652u,3607u}}},
{"q05",{{736u,4112u},{800u,4112u},{864u,4112u},{928u,4112u}}},
{"q06",{{4294934528u,17u},{4293918720u,12u},{4261412864u,7u},{3221225472u,2u}}},
{"q07",{{116u,6164u},{120u,6168u},{124u,6172u},{128u,6176u}}},
{"q08",{{120u,15u},{1720u,115u},{3320u,215u},{120u,15u}}},
{"q09",{{13132800u,14119695u},{13132800u,30896911u},{13132800u,47674127u},{13132800u,64451343u}}},
{"q10",{{15000u,2607u},{15000u,2707u},{15000u,2807u},{15000u,2907u}}},
{"q11",{{50512u,5257u},{50512u,5457u},{50512u,5657u},{50512u,5857u}}},
{"q12",{{707u,4907u},{1482u,4232u},{2232u,3582u},{2957u,2957u}}},
{"q13",{{526081u,16u},{722947u,22u},{919813u,28u},{1116679u,34u}}},
{"q14",{{47312u,4307u},{48912u,4407u},{50512u,4507u},{52112u,4607u}}},
{"q15",{{202048u,6307u},{202048u,6207u},{202048u,6107u},{202048u,6007u}}},
{"q16",{{21u,105u},{21u,105u},{22u,110u},{21u,105u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Pair { uint x; uint y; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            t1.write(uint4(x * 10u + y + c, 0u, 0u, 1u), uint2(x, y));
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 7u)).x;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            t1.write(uint4(x + y * 8u + c, 0u, 0u, 1u), uint2(x, y));
    t1.fence();
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++) {
            uint v = t1.read(uint2(x, y)).x;
            t1.write(uint4(255u - v, 0u, 0u, 1u), uint2(x, y));
        }
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 0u)).x;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++) {
            uint4 p = t0.read(uint2(x, y));
            uint4 q = uint4(p.x, p.x + 1u, p.x + 2u, p.x + 3u).wzyx;
            t1.write(q, uint2(x, y));
        }
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 1u)).x;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 8u; y++)
        for (uint x = 1; x < 7u; x++) {
            uint v = (t0.read(uint2(x - 1u, y)).x + 2u * t0.read(uint2(x, y)).x + t0.read(uint2(x + 1u, y)).x) / 4u;
            t1.write(uint4(v, 0u, 0u, 1u), uint2(x, y));
        }
    t1.fence();
    uint sum = 0;
    for (uint y = 1; y < 7u; y++)
        for (uint x = 1; x < 7u; x++)
            sum += (t1.read(uint2(x, y - 1u)).x + 2u * t1.read(uint2(x, y)).x + t1.read(uint2(x, y + 1u)).x) / 4u;
    o[0] = sum;
    o[1] = (t1.read(uint2(c + 1u, c)).x + 2u * t1.read(uint2(c + 1u, c + 1u)).x + t1.read(uint2(c + 1u, c + 2u)).x) / 4u;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint hist[8];
    for (uint i = 0; i < 8u; i++) hist[i] = 0;
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++) {
            uint idx = t0.read(uint2(x, y)).x / 100u;
            hist[(idx * idx + c) & 7u]++;
        }
    uint sum = 0;
    for (uint i = 0; i < 8u; i++) sum += hist[i] * (i + 10u);
    o[0] = sum;
    o[1] = hist[c] + hist[c + 4u] * 256u;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint mask = 0;
    uint threshold = 1500u + c * 500u;
    for (uint i = 0; i < 32u; i++)
        if (t0.read(uint2(i & 7u, i >> 3)).x > threshold) mask |= 1u << i;
    o[0] = mask;
    o[1] = uint(popcount(mask));
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 p00 = t2.read(uint2(1u, 1u));
    float4 p10 = t2.read(uint2(2u, 1u));
    float4 p01 = t2.read(uint2(1u, 2u));
    float4 p11 = t2.read(uint2(2u, 2u));
    float u = float(c + 1u) * 0.25f;
    float4 top = mix(p00, p10, u);
    float4 bot = mix(p01, p11, u);
    float4 r = mix(top, bot, 0.5f);
    o[0] = uint(r.z * 16.0f);
    o[1] = uint(r.x * 16.0f) | (uint(r.y * 16.0f) << 8);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint layer = c % 3u;
    for (uint y = 0; y < 4u; y++)
        for (uint x = 0; x < 4u; x++)
            t1.write(t3.read(uint2(x, y), layer), uint2(x, y));
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 4u; y++)
        for (uint x = 0; x < 4u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(3u, 3u)).x;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint mn[3];
    uint mx[3];
    for (uint layer = 0; layer < 3u; layer++) {
        mn[layer] = 1000000u;
        mx[layer] = 0;
        for (uint y = 0; y < 4u; y++)
            for (uint x = 0; x < 4u; x++) {
                uint v = t3.read(uint2(x, y), layer).x;
                mn[layer] = min(mn[layer], v);
                mx[layer] = max(mx[layer], v);
            }
    }
    o[0] = mn[0] | (mn[1] << 8) | (mn[2] << 16);
    o[1] = mx[0] | (mx[1] << 8) | (mx[2] << 16) | (c << 24);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint cx = 2u + c;
    int sum = 0;
    for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
            uint k = uint((dy + 1) * 3 + (dx + 1));
            int w = int(b[k] / 1000u) - 4;
            sum += w * int(t0.read(uint2(uint(int(cx) + dx), uint(3 + dy))).x);
        }
    o[0] = uint(sum);
    o[1] = t0.read(uint2(cx, 3u)).x;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 4u; y++)
        for (uint x = 0; x < 4u; x++) {
            uint v = (t0.read(uint2(2u * x, 2u * y)).x + t0.read(uint2(2u * x + 1u, 2u * y)).x +
                      t0.read(uint2(2u * x, 2u * y + 1u)).x + t0.read(uint2(2u * x + 1u, 2u * y + 1u)).x) / 4u;
            t1.write(uint4(v, 0u, 0u, 1u), uint2(x, y));
        }
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 4u; y++)
        for (uint x = 0; x < 4u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 3u)).x;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint p = t0.read(uint2(c, 0u)).x;
    uint q = t0.read(uint2(0u, 7u)).x;
    uint w = c + 1u;
    o[0] = (p * (8u - w) + q * w) / 8u;
    o[1] = (p * w + q * (8u - w)) / 8u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float3x3 m = float3x3(float3(2.0f, 0.0f, 1.0f), float3(1.0f, 3.0f, 0.0f), float3(0.0f, 1.0f, 2.0f));
    float3 col = t2.read(uint2(c, 1u)).xyz;
    float3 r = m * col;
    o[0] = uint(r.x) | (uint(r.y) << 8) | (uint(r.z) << 16);
    o[1] = uint(r.x + r.y + r.z);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 4u; y++)
        for (uint x = 0; x < 4u; x++)
            t1.write(t0.read(uint2(x + c, y + 2u)), uint2(x, y));
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 4u; y++)
        for (uint x = 0; x < 4u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(3u, 3u)).x;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            t1.write(t0.read(uint2(7u - x, 7u - y)), uint2(x, y));
    t1.fence();
    uint sum = 0;
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 0u)).x;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++) {
            uint v = t0.read(uint2(x, y)).x + (((x + y + c) % 3u == 0u) ? 5u : 0u);
            t1.write(uint4(v, 0u, 0u, 1u), uint2(x, y));
        }
    t1.fence();
    uint count = 0;
    uint diff = 0;
    for (uint y = 0; y < 8u; y++)
        for (uint x = 0; x < 8u; x++) {
            uint u = t0.read(uint2(x, y)).x;
            uint v = t1.read(uint2(x, y)).x;
            if (v != u) count++;
            diff += v - u;
        }
    o[0] = count;
    o[1] = diff;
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

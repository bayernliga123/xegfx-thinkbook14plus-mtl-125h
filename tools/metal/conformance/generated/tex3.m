// tex3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{3307u,29763u},{3407u,30663u},{3507u,31563u},{3607u,32463u}}},
{"q02",{{3071u,3307u},{3135u,3400u},{3169u,3400u},{3202u,3400u}}},
{"q03",{{8652u,707u},{37452u,1407u},{66252u,2107u},{95052u,2807u}}},
{"q04",{{50512u,457u},{50512u,2257u},{50512u,4057u},{50512u,5857u}}},
{"q05",{{63u,7u},{363u,40u},{963u,107u},{1863u,207u}}},
{"q06",{{16u,17776u},{16u,17776u},{16u,17776u},{16u,17776u}}},
{"q07",{{5807u,7u},{5907u,7u},{6007u,7u},{6107u,7u}}},
{"q08",{{2126596u,31u},{2913220u,37u},{3699844u,43u},{4486468u,49u}}},
{"q09",{{528388u,7u},{1052804u,11u},{1577220u,15u},{2101636u,19u}}},
{"q10",{{550532u,550532u},{1599364u,1599364u},{2648196u,2648196u},{3172612u,3172612u}}},
{"q11",{{8u,107u},{109u,206u},{210u,5u},{11u,104u}}},
{"q12",{{21712u,7u},{21712u,1828u},{21712u,8163u},{21712u,21712u}}},
{"q13",{{10800u,16400u},{10800u,16400u},{10800u,16400u},{10800u,16400u}}},
{"q14",{{49u,12495u},{39u,9945u},{29u,7395u},{19u,4845u}}},
{"q15",{{107u,1607u},{907u,1707u},{1707u,1807u},{2507u,1907u}}},
{"q16",{{8421380u,44u},{9470212u,52u},{10519044u,60u},{11567876u,68u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

constexpr sampler kNearest(coord::pixel, address::clamp_to_edge, filter::nearest);
constexpr sampler kLinear(coord::pixel, address::clamp_to_edge, filter::linear);
constant float4 kColour = float4(8.0f, 4.0f, 0.0f, 1.0f);
constant float4 kForeground = float4(0.5f, 0.25f, 0.0f, 0.5f);

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    for (uint y = 3u; y < 6u; y++)
        for (uint x = c; x < c + 3u; x++)
            sum += t0.sample(kNearest, float2(float(x) + 0.5f, float(y) + 0.5f)).x;
    o[0] = sum / 9u;
    o[1] = sum;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            uint xl = (x == 0u) ? 0u : x - 1u;
            uint xr = min(x + 1u, 7u);
            uint avg = (t0.read(uint2(xl, y)).x + t0.read(uint2(x, y)).x + t0.read(uint2(xr, y)).x) / 3u;
            t1.write(uint4(min(avg, 3400u), 0u, 0u, 1u), uint2(x, y));
        }
    }
    threadgroup_barrier(mem_flags::mem_texture);
    uint x = c + 1u;
    o[0] = (t1.read(uint2(x, 3u)).x + t1.read(uint2(x, 4u)).x + t1.read(uint2(x, 5u)).x) / 3u;
    o[1] = t1.read(uint2(x, 4u)).x;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint x = 0u; x < 8u; x++)
        t1.write(uint4(t0.read(uint2(7u - x, c)).x, 0u, 0u, 1u), uint2(x, 0u));
    threadgroup_barrier(mem_flags::mem_texture);
    uint sum = 0u;
    for (uint x = 0u; x < 8u; x++)
        sum += (x + 1u) * t1.read(uint2(x, 0u)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 0u)).x;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            uint sum = t0.read(uint2(2u * x, 2u * y)).x + t0.read(uint2(2u * x + 1u, 2u * y)).x
                     + t0.read(uint2(2u * x, 2u * y + 1u)).x + t0.read(uint2(2u * x + 1u, 2u * y + 1u)).x;
            t1.write(uint4(sum / 4u, 0u, 0u, 1u), uint2(x, y));
        }
    }
    threadgroup_barrier(mem_flags::mem_texture);
    uint sum = 0u;
    for (uint y = 0u; y < 4u; y++)
        for (uint x = 0u; x < 4u; x++)
            sum += t1.read(uint2(x, y)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, c)).x;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int cx = int(c) - 1;
    int cy = -1;
    uint sum = 0u;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int x = clamp(cx + dx, 0, 7);
            int y = clamp(cy + dy, 0, 7);
            sum += t0.read(uint2(uint(x), uint(y))).x;
        }
    }
    o[0] = sum;
    o[1] = sum / 9u;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    threadgroup uint hist[4];
    for (uint i = 0u; i < 4u; i++) hist[i] = 0u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint y = 0u; y < 8u; y++)
        for (uint x = 0u; x < 8u; x++)
            hist[(t0.read(uint2(x, y)).x / 100u) % 4u]++;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = hist[c];
    o[1] = hist[0] * 1000u + hist[1] * 100u + hist[2] * 10u + hist[3];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint best = 0u;
    uint pos = 0u;
    for (uint y = 0u; y < 8u; y++) {
        uint v = t0.read(uint2(c + 2u, y)).x;
        if (v > best) { best = v; pos = y; }
    }
    o[0] = best;
    o[1] = pos;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 tex = t2.sample(kNearest, float2(float(c) + 0.5f, 1.5f));
    float4 v = mix(tex, kColour, 0.25f);
    uint4 q = uint4(round(v * 4.0f));
    o[0] = ((q.x * 64u + q.y) * 64u + q.z) * 64u + q.w;
    o[1] = q.x + q.y + q.z + q.w;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 bg = t2.read(uint2(c, 0u));
    float4 v = kForeground + bg * (1.0f - kForeground.w);
    uint4 q = uint4(round(v * 4.0f));
    o[0] = ((q.x * 64u + q.y) * 64u + q.z) * 64u + q.w;
    o[1] = q.x + q.y + q.z + q.w;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint x0 = c;
    uint x1 = min(c + 1u, 3u);
    float4 hand = (t2.read(uint2(x0, 1u)) + t2.read(uint2(x1, 1u))
                 + t2.read(uint2(x0, 2u)) + t2.read(uint2(x1, 2u))) * 0.25f;
    float4 sampled = t2.sample(kLinear, float2(float(c) + 1.0f, 2.0f));
    uint4 qh = uint4(round(hand * 4.0f));
    uint4 qs = uint4(round(sampled * 4.0f));
    o[0] = ((qh.x * 64u + qh.y) * 64u + qh.z) * 64u + qh.w;
    o[1] = ((qs.x * 64u + qs.y) * 64u + qs.z) * 64u + qs.w;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t3.read(uint2(c, 2u), c % 3u).x;
    o[1] = t3.read(uint2(3u - c, 1u), (c + 1u) % 3u).x;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread uint ii[4][4];
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            ii[y][x] = t0.read(uint2(x, y)).x
                     + ((x > 0u) ? ii[y][x - 1u] : 0u)
                     + ((y > 0u) ? ii[y - 1u][x] : 0u)
                     - ((x > 0u && y > 0u) ? ii[y - 1u][x - 1u] : 0u);
        }
    }
    o[0] = ii[3][3];
    o[1] = ii[c][c];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint x = c + 1u;
    uint y = 4u;
    int tl = int(t0.read(uint2(x - 1u, y - 1u)).x);
    int tm = int(t0.read(uint2(x, y - 1u)).x);
    int tr = int(t0.read(uint2(x + 1u, y - 1u)).x);
    int ml = int(t0.read(uint2(x - 1u, y)).x);
    int mr = int(t0.read(uint2(x + 1u, y)).x);
    int bl = int(t0.read(uint2(x - 1u, y + 1u)).x);
    int bm = int(t0.read(uint2(x, y + 1u)).x);
    int br = int(t0.read(uint2(x + 1u, y + 1u)).x);
    int gx = -tl - 2 * ml - bl + tr + 2 * mr + br;
    int gy = -tl - 2 * tm - tr + bl + 2 * bm + br;
    o[0] = uint(gx + 10000);
    o[1] = uint(gy + 10000);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint thr = 1500u + c * 1000u;
    for (uint y = 0u; y < 8u; y++)
        for (uint x = 0u; x < 8u; x++)
            t1.write(uint4((t0.read(uint2(x, y)).x > thr) ? 255u : 0u, 0u, 0u, 1u), uint2(x, y));
    threadgroup_barrier(mem_flags::mem_texture);
    uint count = 0u;
    uint sum = 0u;
    for (uint y = 0u; y < 8u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            uint v = t1.read(uint2(x, y)).x;
            if (v == 255u) count++;
            sum += v;
        }
    }
    o[0] = count;
    o[1] = sum;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 4u; y++)
        for (uint x = 0u; x < 4u; x++)
            t1.write(uint4(t0.read(uint2(y, x)).x, 0u, 0u, 1u), uint2(x, y));
    threadgroup_barrier(mem_flags::mem_texture);
    o[0] = t1.read(uint2(c, 1u)).x;
    o[1] = t1.read(uint2(2u, c)).x;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 tex = t2.sample(kNearest, float2(float(c) + 0.5f, 2.5f));
    float4 v = tex.zyxw;
    uint4 q = uint4(round(v * 4.0f));
    o[0] = ((q.x * 64u + q.y) * 64u + q.z) * 64u + q.w;
    o[1] = q.x + q.y + q.z + q.w;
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

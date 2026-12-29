// samp7: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{67371012u,101u},{68355075u,89u},{69470212u,129u},{70454275u,117u}}},
{"q02",{{275781648u,19536u},{275716111u,18526u},{275650574u,17516u},{275585037u,16506u}}},
{"q03",{{17564416u,421u},{17367553u,1291u},{17170690u,2161u},{16973827u,3031u}}},
{"q04",{{32112u,120609u},{3102u,708u},{301221u,30906u},{332211u,151005u}}},
{"q05",{{17039616u,281u},{17105153u,1291u},{17170690u,2301u},{17236227u,3311u}}},
{"q06",{{12u,10u},{109u,11u},{206u,12u},{3u,10u}}},
{"q07",{{67764738u,2304u},{68026886u,6344u},{68814338u,2864u},{69076486u,6904u}}},
{"q08",{{1707u,1807u},{5001u,0u},{6u,13u},{203u,112u}}},
{"q09",{{23164u,1u},{25473u,11u},{31834u,21u},{33123u,31u}}},
{"q10",{{34669569u,2507u},{34735106u,2707u},{34800643u,2907u},{34866180u,3107u}}},
{"q11",{{17039616u,3031u},{17105153u,3171u},{17170690u,3311u},{17236227u,3451u}}},
{"q12",{{2418u,10u},{2518u,10u},{2618u,10u},{2718u,10u}}},
{"q13",{{67371012u,4044u},{68420612u,4604u},{69404675u,4154u},{70454275u,4714u}}},
{"q14",{{1807u,9000u},{9001u,1807u},{1807u,9002u},{9003u,1807u}}},
{"q15",{{45u,688u},{80u,588u},{105u,588u},{180u,688u}}},
{"q16",{{2407u,2161u},{1007u,3451u},{2707u,1011u},{107u,421u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Coord { uint x; uint y; };

constexpr sampler s_near(coord::normalized, address::clamp_to_edge, filter::nearest);
constexpr sampler s_lin(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler s_rep(coord::normalized, address::repeat, filter::nearest);
constexpr sampler s_mir(coord::normalized, address::mirrored_repeat, filter::nearest);
constexpr sampler s_pix(coord::pixel, address::clamp_to_edge, filter::nearest);

float4 sample_f(texture2d<float> t, sampler smp, float2 uv) {
    return t.sample(smp, uv, level(0.0));
}
uint read_u(texture2d<uint> t, uint2 p) { return t.read(p).x; }
uint read_u(texture2d<uint, access::read_write> t, uint2 p) { return t.read(p).x; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 uv = float2(0.3125, 0.125 + 0.25 * float(c));
    float4 v;
    if ((c & 1u) == 0u) v = t2.sample(s_near, uv, level(0.0));
    else v = t2.sample(s_lin, uv, level(0.0));
    o[0] = uint(v.x * 4.0) | (uint(v.y * 4.0) << 8) | (uint(v.z * 4.0) << 16) | (uint(v.w * 4.0) << 24);
    o[1] = uint(v.x * 100.0 + v.y * 10.0 + v.z);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 acc = float4(0.0);
    for (uint i = 0; i < 4u; i++) {
        float2 uv = float2(0.3125, 0.125 + 0.25 * float(i));
        if (i < c) acc += t2.sample(s_lin, uv, level(0.0));
        else acc += t2.sample(s_near, uv, level(0.0));
    }
    o[0] = uint(acc.x * 4.0) | (uint(acc.y * 4.0) << 8) | (uint(acc.z * 4.0) << 16) | (uint(acc.w * 4.0) << 24);
    o[1] = uint((acc.x * 1000.0 + acc.y * 100.0 + acc.z * 10.0 + acc.w) * 4.0);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 uv = float2((float(c) + 0.5) * 0.25, (float(3u - c) + 0.5) * 0.25);
    float4 vn = t2.sample(s_near, uv, level(0.0));
    float4 vl = t2.sample(s_lin, uv, level(0.0));
    o[0] = uint(vn.x) | (uint(vn.y) << 8) | (uint(vn.z) << 16) | (uint(vn.w) << 24);
    o[1] = uint(vl.x * 1000.0 + vl.y * 100.0 + vl.z * 10.0 + vl.w);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 uvs[4] = {float2(-0.375, 1.375), float2(-0.125, -0.625), float2(1.375, -0.375), float2(1.625, 1.625)};
    float2 uv = uvs[c];
    float4 vc = t2.sample(s_near, uv, level(0.0));
    float4 vr = t2.sample(s_rep, uv, level(0.0));
    float4 vm = t2.sample(s_mir, uv, level(0.0));
    o[0] = uint(vc.x) * 100000u + uint(vc.y) * 10000u + uint(vr.x) * 1000u + uint(vr.y) * 100u + uint(vm.x) * 10u + uint(vm.y);
    o[1] = uint(vc.z) * 10000u + uint(vr.z) * 100u + uint(vm.z);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 vn = t2.sample(s_near, float2((float(c) + 0.5) * 0.25, 0.375), level(0.0));
    float4 vp = t2.sample(s_pix, float2(float(c) + 0.5, 2.5), level(0.0));
    o[0] = uint(vn.x) | (uint(vn.y) << 8) | (uint(vn.z) << 16) | (uint(vn.w) << 24);
    o[1] = uint(vp.x * 1000.0 + vp.y * 100.0 + vp.z * 10.0 + vp.w);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint layer = c % 3u;
    float2 uv = float2((float(c) + 0.5) * 0.25, (float(3u - c) + 0.5) * 0.25);
    uint4 v = t3.sample(s_near, uv, layer, level(0.0));
    o[0] = v.x;
    o[1] = v.y * 1000u + v.z * 100u + v.w * 10u + layer;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 uv = float2(0.25 + 0.25 * float(c & 1u), 0.25 + 0.25 * float(c >> 1));
    float4 gx = t2.gather(s_lin, uv, int2(0), component::x);
    float4 gy = t2.gather(s_lin, uv, int2(0), component::y);
    float4 gz = t2.gather(s_lin, uv, int2(0), component::z);
    float4 gw = t2.gather(s_lin, uv, int2(0), component::w);
    float sx = gx.x + gx.y + gx.z + gx.w;
    float sy = gy.x + gy.y + gy.z + gy.w;
    float sz = gz.x + gz.y + gz.z + gz.w;
    float sw = gw.x + gw.y + gw.z + gw.w;
    o[0] = uint(sx) | (uint(sy) << 8) | (uint(sz) << 16) | (uint(sw) << 24);
    o[1] = uint(sx * 1000.0 + sy * 100.0 + sz * 10.0 + sw);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    t1.write(uint4(5000u + c, 0u, 0u, 1u), uint2(3, 3));
    threadgroup_barrier(mem_flags::mem_texture);
    switch (c) {
        case 0u: { o[0] = t0.read(uint2(1, 2)).x; o[1] = t0.read(uint2(2, 2)).x; break; }
        case 1u: { o[0] = t1.read(uint2(3, 3)).x; o[1] = t1.read(uint2(3, 2)).x; break; }
        case 2u: { o[0] = uint(t2.read(uint2(2, 1)).z); o[1] = uint(t2.read(uint2(1, 3)).z); break; }
        case 3u: { o[0] = t3.read(uint2(3, 0), 2u).x; o[1] = t3.read(uint2(0, 3), 1u).x; break; }
    }
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(c, 1u);
    uint acc = 0;
    for (uint step = 0; step < 4u; step++) {
        float4 v = t2.read(p);
        acc = acc * 16u + uint(v.z) + 1u;
        p = uint2((uint(v.z) + 1u) % 4u, (uint(v.x) * 2u + uint(v.y) + 1u) % 4u);
    }
    o[0] = acc;
    o[1] = p.x * 10u + p.y;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.sample(s_lin, float2(0.25 + 0.125 * float(c), 0.625), level(0.0));
    o[0] = uint(v.x * 2.0) | (uint(v.y * 2.0) << 8) | (uint(v.z * 2.0) << 16) | (uint(v.w * 2.0) << 24);
    o[1] = t0.sample(s_near, float2(0.1875 + 0.25 * float(c), 0.4375), level(0.0)).x;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v1 = t2.sample(s_near, float2(0.125 + 0.25 * float(c), 0.625), level(0.0), int2(0, -1));
    float4 v2 = t2.sample(s_near, float2(0.625, 0.125 + 0.25 * float(c)), level(0.0), int2(1, 0));
    o[0] = uint(v1.x) | (uint(v1.y) << 8) | (uint(v1.z) << 16) | (uint(v1.w) << 24);
    o[1] = uint(v2.x * 1000.0 + v2.y * 100.0 + v2.z * 10.0 + v2.w);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(1u + c, 2u);
    t1.write(uint4(t0.read(uint2(c, 3u)).x + 11u, 0u, 0u, 1u), p);
    threadgroup_barrier(mem_flags::mem_texture);
    uint4 v = t1.read(p);
    o[0] = v.x;
    o[1] = v.y * 1000u + v.z * 100u + v.w * 10u + t1.read(p + uint2(1, 0)).x;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 uv = float2(0.3125, 0.125 + 0.25 * float(c));
    float4 v;
    if (c < 2u) v = sample_f(t2, s_near, uv);
    else v = sample_f(t2, s_lin, uv);
    o[0] = uint(v.x * 4.0) | (uint(v.y * 4.0) << 8) | (uint(v.z * 4.0) << 16) | (uint(v.w * 4.0) << 24);
    o[1] = uint((v.x * 1000.0 + v.y * 100.0 + v.z * 10.0 + v.w) * 4.0);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    t1.write(uint4(9000u + c, 0u, 0u, 1u), uint2(2, 2));
    threadgroup_barrier(mem_flags::mem_texture);
    uint v, w;
    if ((c & 1u) == 0u) { v = read_u(t0, uint2(2, 2)); w = read_u(t1, uint2(2, 2)); }
    else { v = read_u(t1, uint2(2, 2)); w = read_u(t0, uint2(2, 2)); }
    o[0] = v;
    o[1] = w;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0, count = 0;
    for (uint y = 0; y < t2.get_height(); y++) {
        for (uint x = 0; x < t2.get_width(); x++) {
            if ((x + y + c) % 3u == 0u) {
                sum += uint(t2.read(uint2(x, y)).z) * (c + 1u);
                count++;
            }
        }
    }
    o[0] = sum;
    o[1] = count * 100u + t0.get_width() * 10u + t0.get_height();
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Coord coords[4] = {{0u, 3u}, {2u, 1u}, {3u, 3u}, {1u, 0u}};
    Coord p = coords[c];
    Coord q = coords[(c + 1u) & 3u];
    float4 v = t2.read(uint2(q.x, q.y));
    o[0] = t0.read(uint2(p.x, p.y)).x;
    o[1] = uint(v.x * 1000.0 + v.y * 100.0 + v.z * 10.0 + v.w);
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

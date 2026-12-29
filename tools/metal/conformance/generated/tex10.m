// tex10: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{26u,3u},{1126u,117u},{2226u,231u},{3026u,45u}}},
{"q02",{{151u,11104u},{1260u,21105u},{2069u,1106u},{178u,10807u}}},
{"q03",{{2884u,7u},{9284u,908u},{15684u,1809u},{22084u,2710u}}},
{"q04",{{500u,507u},{605u,712u},{710u,917u},{515u,822u}}},
{"q05",{{424u,22456u},{828u,23256u},{32u,24056u},{436u,24856u}}},
{"q06",{{410u,1008u},{921u,1109u},{1432u,1210u},{303u,1011u}}},
{"q07",{{1000u,70u},{1011u,61u},{1022u,52u},{1033u,43u}}},
{"q08",{{12u,3407u},{109u,2707u},{206u,2007u},{3u,1307u}}},
{"q09",{{4u,2407u},{105u,2607u},{206u,2807u},{7u,3007u}}},
{"q10",{{100u,0u},{101u,101u},{102u,202u},{103u,3u}}},
{"q11",{{11828u,900u},{12228u,900u},{12628u,900u},{13028u,900u}}},
{"q12",{{736u,50u},{768u,213u},{800u,52u},{832u,233u}}},
{"q13",{{5u,0u},{110u,100u},{215u,205u},{15u,10u}}},
{"q14",{{0u,17u},{105u,152u},{1206u,1283u},{1003u,1013u}}},
{"q15",{{1u,2u},{5u,6u},{9u,10u},{13u,14u}}},
{"q16",{{85u,1032u},{86u,1033u},{87u,2034u},{1008u,1035u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct PackedCoord { uint packed; uint layer; };

constexpr sampler smpEdge(coord::normalized, filter::nearest, address::clamp_to_edge);
constexpr sampler smpZero(coord::normalized, filter::nearest, address::clamp_to_zero);

static uint readLayer(texture2d_array<uint> t, uint c) {
    if (c == 0u) return t.read(uint2(0u, 0u), 0u).x;
    if (c == 1u) return t.read(uint2(1u, 1u), 1u).x;
    return t.read(uint2(c, 3u - c), c % 3u).x + 1000u;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint layer = c % 3u;
    uint v = t3.read(uint2(1u, 2u), layer).x + b[c];
    t1.write(uint4(v, 0u, 0u, 1u), uint2(2u, c));
    t1.fence();
    o[0] = t1.read(uint2(2u, c)).x;
    o[1] = t3.read(uint2(3u, c), layer).x + c * 10u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v1 = t3.read(uint2(c, 1u), c % 3u).x;
    uint v2 = t3.read(uint2(3u - c, 2u), (c + 1u) % 3u).x;
    o[0] = v1 * 10u + v2;
    o[1] = v2 * 100u + v1;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint x = 0u; x < 8u; x++) {
        t1.write(uint4(t0.read(uint2(x, c)).x + x, 0u, 0u, 1u), uint2(x, c));
    }
    t1.fence();
    uint sum = 0u;
    for (uint x = 0u; x < 8u; x++) sum += t1.read(uint2(x, c)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, c)).x;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = t3.read(uint2(c, c), c % 3u).x + 500u;
    t1.write(uint4(v, 0u, 0u, 1u), uint2(c + 1u, 3u));
    t1.fence();
    uint r = t1.read(uint2(c + 1u, 3u)).x;
    o[0] = r;
    o[1] = r + t0.read(uint2(c, 0u)).x;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    for (uint y = 0u; y < 4u; y++) sum += t3.read(uint2(c, y), (c + 1u) % 3u).x;
    uint sum0 = 0u;
    for (uint y = 0u; y < 8u; y++) sum0 += t0.read(uint2(c, y)).x;
    o[0] = sum;
    o[1] = sum0;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.read(uint2(c, (c + 1u) % 4u));
    float4 sw = v.zyxw;
    uint4 u = t3.read(uint2(c, 2u), c % 3u);
    uint4 usw = u.wzyx;
    o[0] = uint(sw.x) * 100u + uint(sw.y) * 10u + uint(sw.z);
    o[1] = usw.x * 1000u + usw.y * 100u + usw.z * 10u + usw.w;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++) {
        t1.write(uint4(i * 10u + c, 0u, 0u, 1u), uint2(i, (i + c) % 8u));
    }
    t1.fence();
    uint4 p = t1.read(uint2(c, (2u * c) % 8u));
    uint4 q = t1.read(uint2(7u - c, 7u));
    o[0] = p.x + 1000u * p.w;
    o[1] = q.x + 100u * q.y + 10u * q.z;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    PackedCoord pc;
    pc.packed = c | ((3u - c) << 8u);
    pc.layer = c % 3u;
    uint x = pc.packed & 255u;
    uint y = (pc.packed >> 8u) & 255u;
    o[0] = t3.read(uint2(x, y), pc.layer).x;
    o[1] = t0.read(uint2(x + 2u, y + 1u)).x;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 s1 = t3.sample(smpEdge, float2((float(c) + 0.5f) / 4.0f, 1.5f / 4.0f), c % 3u);
    uint4 s0 = t0.sample(smpEdge, float2((float(2u * c) + 0.5f) / 8.0f, 3.5f / 8.0f));
    o[0] = s1.x;
    o[1] = s0.x;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 out1 = t3.sample(smpZero, float2(-0.25f, 0.375f), c % 3u);
    float4 out2 = t2.sample(smpZero, float2(1.25f, 0.125f));
    o[0] = out1.x + 100u + c;
    o[1] = uint(out2.z) + t3.read(uint2(c, 0u), c % 3u).x;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 g = t0.gather(smpEdge, float2(float(c + 2u) / 8.0f, 0.5f), int2(0), component::x);
    o[0] = g.x + g.y + g.z + g.w;
    o[1] = max(max(g.x, g.y), max(g.z, g.w)) - min(min(g.x, g.y), min(g.z, g.w));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            uint v = (((x + y + c) & 1u) != 0u) ? (20u + c) : 3u;
            t1.write(uint4(v, 0u, 0u, 1u), uint2(x, y));
        }
    }
    t1.fence();
    uint sum = 0u;
    for (uint y = 0u; y < 8u; y++) {
        for (uint x = 0u; x < 8u; x++) sum += t1.read(uint2(x, y)).x;
    }
    o[0] = sum;
    o[1] = t1.read(uint2(c, c)).x * 10u + t1.read(uint2(c + 1u, c)).x;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint mx = 0u;
    uint mn = 100000u;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int cx = clamp(int(c) + dx, 0, 3);
            int cy = clamp(int(c) + dy, 0, 3);
            uint v = t3.read(uint2(uint(cx), uint(cy)), c % 3u).x;
            mx = max(mx, v);
            mn = min(mn, v);
        }
    }
    o[0] = mx;
    o[1] = mn;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = readLayer(t3, c);
    o[0] = v;
    o[1] = v + b[c] % 97u;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint layer = c % 3u;
    uint target = layer * 100u + c * 4u + 1u;
    uint found = 999u;
    uint steps = 0u;
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            steps++;
            if (t3.read(uint2(x, y), layer).x == target) {
                found = y * 4u + x;
                break;
            }
        }
        if (found != 999u) break;
    }
    o[0] = found;
    o[1] = steps;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint w = t0.get_width();
    uint v = b[c] / 1000u + 5u;
    o[0] = (w == v) ? (1000u + v) : (w * 10u + v);
    uint aw = t3.get_width();
    uint av = b[c] % 5u + c;
    o[1] = ((aw == av) ? 2000u : 1000u) + t3.get_array_size() * 10u + av;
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

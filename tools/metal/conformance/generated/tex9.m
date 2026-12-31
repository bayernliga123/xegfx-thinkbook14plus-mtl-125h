// tex9: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{8081u,441u},{8081u,442u},{8081u,443u},{8081u,444u}}},
{"q02",{{3044u,107u},{3045u,106u},{3046u,105u},{3047u,104u}}},
{"q03",{{3207u,407u},{4107u,1307u},{5007u,2207u},{5907u,3107u}}},
{"q04",{{4207u,2107u},{3507u,2807u},{2807u,3507u},{2107u,4207u}}},
{"q05",{{25256u,25256u},{25256u,24549u},{25256u,23142u},{25256u,21035u}}},
{"q06",{{88396u,90u},{88396u,1290u},{88396u,2490u},{88396u,90u}}},
{"q07",{{12u,103u},{109u,206u},{206u,9u},{3u,112u}}},
{"q08",{{4907u,42u},{4207u,129u},{3507u,216u},{2807u,303u}}},
{"q09",{{2507u,3003u},{3407u,3107u},{4307u,3211u},{5207u,3315u}}},
{"q10",{{10u,2u},{14u,6u},{26u,2u},{30u,6u}}},
{"q11",{{2060u,1030u},{2064u,1032u},{2068u,1034u},{2072u,1036u}}},
{"q12",{{3400u,1000u},{3440u,1010u},{3480u,1020u},{3520u,1030u}}},
{"q13",{{22456u,47656u},{23256u,41256u},{24056u,34856u},{24856u,28456u}}},
{"q14",{{100u,3u},{104u,7u},{108u,11u},{112u,15u}}},
{"q15",{{807u,3607u},{907u,3507u},{1007u,3407u},{1107u,3307u}}},
{"q16",{{5017u,10000u},{6017u,10004u},{7017u,10008u},{8017u,10012u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };

constexpr sampler smp(coord::normalized, filter::nearest, address::clamp_to_edge);
constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);

static void write_pattern(texture2d<uint, access::read_write> t, uint c) {
    for (uint i = 0u; i < 4u; i++)
        t.write(uint4(500u + i * 10u + c, 0u, 0u, 1u), uint2(i + c, 2u * i));
}

static void write_column(texture2d<uint, access::read_write> t, uint c) {
    for (uint y = 0u; y < 4u; y++)
        t.write(uint4(700u + y * 100u + c * 10u, 0u, 0u, 1u), uint2(1u + c, y + 2u));
}

static Pair read_column(texture2d<uint, access::read_write> t, uint c) {
    uint sum = 0u;
    for (uint y = 0u; y < 4u; y++)
        sum += t.read(uint2(1u + c, y + 2u)).x;
    Pair r;
    r.x = sum;
    r.y = t.read(uint2(1u + c, 5u)).x;
    return r;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t0.get_width() * 1000u + t0.get_height() * 10u + t0.get_num_mip_levels();
    o[1] = t2.get_width() * 100u + t2.get_height() * 10u + t3.get_num_mip_levels() + c;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t3.get_array_size() * 1000u + t3.get_width() * 10u + t3.get_height() + c;
    o[1] = t3.read(uint2(3u - c, 1u), 1u).x;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint x = (b[c] / 1000u) % 8u;
    uint y = (b[20u + c] / 1000u) % 8u;
    o[0] = t0.read(uint2(x, y)).x;
    o[1] = t0.read(uint2(y, x)).x;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort2 p = ushort2(ushort(2u + c), ushort(5u - c));
    o[0] = t0.read(p).x;
    o[1] = t0.read(p.yx).x;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    uint shifted = 0u;
    for (uint i = 0u; i < 8u; i++)
        sum += t0.read(uint2(i, i)).x;
    for (uint i = 0u; i < 8u - c; i++)
        shifted += t0.read(uint2(i, i + c)).x;
    o[0] = sum;
    o[1] = shifted;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    for (uint x = 0u; x < 8u; x++)
        sum += t0.read(uint2(x, 0u)).x + t0.read(uint2(x, 7u)).x;
    for (uint y = 1u; y < 7u; y++)
        sum += t0.read(uint2(0u, y)).x + t0.read(uint2(7u, y)).x;
    uint layer = c % 3u;
    uint sum3 = 0u;
    for (uint x = 0u; x < 4u; x++)
        sum3 += t3.read(uint2(x, 0u), layer).x + t3.read(uint2(x, 3u), layer).x;
    for (uint y = 1u; y < 3u; y++)
        sum3 += t3.read(uint2(0u, y), layer).x + t3.read(uint2(3u, y), layer).x;
    o[0] = sum;
    o[1] = sum3;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = t3.read(uint2(c, 3u - c), c % 3u).x;
    o[1] = t3.read(uint2(3u - c, c), (c + 1u) % 3u).x;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 u = t0.sample(smp, float2((float(1u + c) + 0.5f) / 8.0f, (float(6u - c) + 0.5f) / 8.0f));
    float4 v = t2.sample(smp, float2((float(c) + 0.5f) / 4.0f, (float(3u - c) + 0.5f) / 4.0f));
    o[0] = u.x;
    o[1] = uint(v.x * 100.0f + v.y * 10.0f + v.z);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint4 u = t0.sample(smp, float2(2.5f / 8.0f, (float(2u + c) + 0.5f) / 8.0f), int2(int(c) - 1, 1));
    float4 v = t2.sample(smp, float2(1.5f / 4.0f, (float(c) + 0.5f) / 4.0f), int2(2, 0));
    o[0] = u.x;
    o[1] = uint(v.x * 1000.0f + v.y * 100.0f + v.z);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float2 coord = float2(float(1u + (c % 2u)) / 4.0f, float(1u + (c / 2u)) / 4.0f);
    float4 gz = t2.gather(lin, coord, int2(0), component::z);
    float4 gx = t2.gather(lin, coord, int2(0), component::x);
    o[0] = uint(gz.x + gz.y + gz.z + gz.w);
    o[1] = uint(gx.x + gx.y + gx.z + gx.w);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    write_pattern(t1, c);
    t1.fence();
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++)
        sum += t1.read(uint2(i + c, 2u * i)).x;
    o[0] = sum;
    o[1] = t1.read(uint2(c, 0u)).x + t1.read(uint2(c + 3u, 6u)).x;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    write_column(t1, c);
    t1.fence();
    Pair r = read_column(t1, c);
    o[0] = r.x;
    o[1] = r.y;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint col = 0u;
    uint y = 0u;
    while (y < 8u) {
        col += t0.read(uint2(c, y)).x;
        y++;
    }
    uint row = 0u;
    uint x = 0u;
    while (x < 8u) {
        row += t0.read(uint2(x, 7u - c)).x;
        x++;
    }
    o[0] = col;
    o[1] = row;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 p = t2.read(uint2(0u, c));
    float4 r = t2.read(uint2(3u, c));
    o[0] = (all(p <= r) ? 100u : 0u) + (all(p < r) ? 10u : 0u) + uint(p.z);
    o[1] = (all(r <= p) ? 100u : 0u) + (all(r < p) ? 10u : 0u) + uint(r.z);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint m = 0xffffffffu;
    uint n = 0xffffffffu;
    for (uint dy = 0u; dy < 4u; dy++)
        for (uint dx = 0u; dx < 4u; dx++)
            m = min(m, t0.read(uint2(c + dx, 1u + dy)).x);
    for (uint dy = 0u; dy < 4u; dy++)
        for (uint dx = 0u; dx < 4u; dx++)
            n = min(n, t0.read(uint2(4u - c + dx, 4u + dy)).x);
    o[0] = m;
    o[1] = n;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    t1.write(uint4(b[c] + 5000u, 0u, 0u, 1u), uint2(c, 3u));
    for (uint i = 0u; i < 4u; i++)
        t1.write(uint4(1000u * (i + 1u) + c, 0u, 0u, 1u), uint2(i, 5u));
    t1.fence();
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++)
        sum += t1.read(uint2(i, 5u)).x;
    o[0] = t1.read(uint2(c, 3u)).x;
    o[1] = sum;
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

// tex4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{47017u,1007u},{19017u,1107u},{55017u,1207u},{27017u,1307u}}},
{"q02",{{130u,3u},{170u,7u},{130u,3u},{170u,7u}}},
{"q03",{{628u,4u},{0u,0u},{7u,1u},{114u,2u}}},
{"q04",{{9256u,8u},{15656u,8u},{2407u,1u},{0u,0u}}},
{"q05",{{7u,0u},{707u,7u},{5607u,56u},{6307u,63u}}},
{"q06",{{18070u,10u},{19070u,10u},{20070u,10u},{21070u,10u}}},
{"q07",{{12228u,4u},{12628u,4u},{13028u,4u},{13428u,4u}}},
{"q08",{{349u,36u},{449u,36u},{549u,36u},{649u,36u}}},
{"q09",{{10428u,2u},{10828u,3u},{11228u,4u},{11628u,5u}}},
{"q10",{{1607u,11u},{1707u,11u},{1807u,11u},{1907u,11u}}},
{"q11",{{4407u,55u},{4507u,155u},{4607u,255u},{4707u,99u}}},
{"q12",{{963u,0u},{261u,1u},{963u,0u},{261u,1u}}},
{"q13",{{9514u,3100u},{8814u,2200u},{8114u,1300u},{7414u,400u}}},
{"q14",{{507u,30u},{1307u,31u},{2107u,32u},{2907u,33u}}},
{"q15",{{628u,4u},{1028u,4u},{1428u,4u},{1828u,4u}}},
{"q16",{{3642u,31u},{8442u,32u},{13242u,33u},{18042u,34u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct CoordWeight { uint2 coord; uint weight; };
struct TwoTexels { uint x; uint y; };

constant ushort2 kOffsets[4] = { ushort2(0, 0), ushort2(1, 0), ushort2(0, 1), ushort2(1, 1) };

static TwoTexels read_two(texture2d<uint> t, uint2 p, uint2 q) {
    TwoTexels r;
    r.x = t.read(p).x;
    r.y = t.read(q).x;
    return r;
}

static void write_t1(texture2d<uint, access::read_write> t, uint2 p, uint v) {
    t.write(uint4(v, 0u, 0u, 1u), p);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = t0.read(uint2(2u + c, 1u)).x;
    uint idx = v % 64u;
    o[0] = b[idx];
    o[1] = v;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = 100u + i * 10u;
    uint idx = t0.read(uint2(1u + c, 2u)).x % 8u;
    o[0] = v[idx];
    o[1] = idx;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint n = t3.read(uint2(c, 1u), 1u).x % 5u;
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += t0.read(uint2(i, 0u)).x;
    o[0] = sum;
    o[1] = n;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sum = 0u;
    uint count = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint v = t0.read(uint2(i, 1u + c)).x;
        if (v > 2500u) break;
        sum += v;
        count++;
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = 0u;
    switch (c) {
        case 0u: v = t0.read(uint2(0u, 0u)).x; break;
        case 1u: v = t0.read(uint2(7u, 0u)).x; break;
        case 2u: v = t0.read(uint2(0u, 7u)).x; break;
        default: v = t0.read(uint2(7u, 7u)).x; break;
    }
    o[0] = v;
    o[1] = v / 100u;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    CoordWeight items[4];
    for (uint i = 0u; i < 4u; i++) {
        items[i].coord = uint2(i + c, i);
        items[i].weight = i + 1u;
    }
    uint sum = 0u;
    uint weights = 0u;
    for (uint i = 0u; i < 4u; i++) {
        sum += t0.read(items[i].coord).x * items[i].weight;
        weights += items[i].weight;
    }
    o[0] = sum;
    o[1] = weights;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 base = uint2(2u + c, 3u);
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint2 p = base + uint2(kOffsets[i]);
        sum += t0.read(p).x;
    }
    o[0] = sum;
    o[1] = 4u;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    device uint *p = reinterpret_cast<device uint *>(s);
    p[0] = t0.read(uint2(1u + c, 0u)).x;
    p[1] = t3.read(uint2(2u, 1u), 2u).x;
    p[2] = uint(round(t2.read(uint2(1u, 2u)).z * 4.0f));
    o[0] = p[0] + p[1] + p[2];
    o[1] = p[2];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint x = 2u + c;
    uint sum = 0u;
    uint steps = 0u;
    while (steps < 4u) {
        uint v = t0.read(uint2(x, 3u)).x;
        sum += v;
        x = (v / 100u) % 8u;
        steps++;
    }
    o[0] = sum;
    o[1] = x;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(b[1u + c] % 8u, b[10u] % 8u);
    t1.write(uint4(t0.read(uint2(c, 2u)).x, 0u, 0u, 1u), p);
    t1.fence();
    o[0] = t1.read(p).x;
    o[1] = p.x * 10u + p.y;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = t0.read(uint2(4u + c, 5u)).x;
    s[0] = uchar(v & 255u);
    s[1] = uchar((v >> 8u) & 255u);
    s[2] = uchar((v >> 16u) & 255u);
    s[3] = uchar((v >> 24u) & 255u);
    ushort w = *reinterpret_cast<device ushort *>(s);
    o[0] = uint(w);
    o[1] = uint(s[0]);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = ((c % 2u == 0u) ? t0.read(uint2(1u, 1u)).x : t3.read(uint2(1u, 1u), 2u).x)
         + uint(round(t2.read(uint2(2u, 3u)).z * 4.0f));
    o[1] = c % 2u;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    TwoTexels r = read_two(t0, uint2(c, 4u), uint2(7u, 7u - c));
    o[0] = r.x + r.y;
    o[1] = r.y - r.x;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    write_t1(t1, uint2(3u, c), t0.read(uint2(5u, c)).x);
    t1.fence();
    o[0] = t1.read(uint2(3u, c)).x;
    o[1] = 30u + c;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 4u; i++) {
        uint cur = t1.read(uint2(2u, 2u)).x;
        t1.write(uint4(cur + t0.read(uint2(i + c, 0u)).x, 0u, 0u, 1u), uint2(2u, 2u));
        t1.fence();
    }
    o[0] = t1.read(uint2(2u, 2u)).x;
    o[1] = 4u;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 p = uint2(0u, c);
    uint sum = 0u;
    for (uint j = 0u; j < 2u; j++) {
        p.y = c + j;
        for (uint i = 0u; i < 3u; i++) {
            p.x = i + 1u;
            sum += t0.read(p).x;
        }
    }
    o[0] = sum;
    o[1] = p.x * 10u + p.y;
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

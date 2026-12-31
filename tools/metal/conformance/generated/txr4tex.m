// txr4tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2337u,523u},{4454u,110u},{4564u,523u},{6681u,110u}}},
{"q02",{{6321u,176u},{7142u,7601u},{12670u,176u},{13505u,7601u}}},
{"q03",{{20098u,561u},{33138u,923u},{41589u,923u},{51447u,561u}}},
{"q04",{{5739u,733u},{8490u,370u},{14229u,733u},{16980u,370u}}},
{"q05",{{2370u,611u},{3630u,163u},{5070u,611u},{6530u,163u}}},
{"q06",{{248u,932u},{296u,510u},{396u,932u},{444u,510u}}},
{"q07",{{2162u,21u},{2176u,202u},{4324u,21u},{4338u,202u}}},
{"q08",{{4535u,406u},{9070u,406u},{13605u,406u},{18140u,406u}}},
{"q09",{{2124u,30u},{5648u,201u},{4464u,30u},{8104u,201u}}},
{"q10",{{15652u,2781u},{19066u,8139u},{23784u,3913u},{27300u,1351u}}},
{"q11",{{6531u,612u},{11365u,163u},{12688u,614u},{17740u,165u}}},
{"q12",{{412u,1121u},{1855u,312u},{2267u,1123u},{3710u,314u}}},
{"q13",{{13451u,417u},{15476u,142u},{21207u,417u},{23241u,142u}}},
{"q14",{{6030u,520u},{7642u,251u},{9851u,522u},{13263u,253u}}},
{"q15",{{1058u,2256u},{1665u,5622u},{2320u,2256u},{3029u,5622u}}},
{"q16",{{1718u,123u},{2260u,210u},{3522u,123u},{4278u,210u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Su { texture2d<uint> tex; uint x; uint y; uint k; };
struct Sf { texture2d<float> tex; uint x; uint y; uint k; };
struct Sa { texture2d_array<uint> tex; uint x; uint y; uint layer; uint k; };
struct Sw { texture2d<uint, access::read_write> tex; uint x; uint y; uint k; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 1u, 0u, 3u};
    Su q = {t0, 5u, 2u, 10u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 3u; i++) {
        acc += p.tex.read(uint2(p.x, p.y)).x + p.k;
        Su tmp = p; p = q; q = tmp;
    }
    o[0] = acc;
    o[1] = p.x * 100u + p.y * 10u + q.k;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> p = t0;
    texture2d<uint> q = t0;
    uint px = 0u; uint py = 1u; uint qx = 7u; uint qy = 6u;
    uint acc = 0u;
    for (uint i = 0u; i < c + 2u; i++) {
        acc += p.read(uint2(px, py)).x + i * 7u;
        texture2d<uint> tmp = p; p = q; q = tmp;
        uint tx = px; px = qx; qx = tx;
        uint ty = py; py = qy; qy = ty;
    }
    o[0] = acc;
    o[1] = px * 1000u + py * 100u + qx * 10u + qy;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 2u, 3u, 5u};
    Su q = {t0, 6u, 1u, 9u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 4u; i++) {
        acc += p.tex.read(uint2(p.x, p.y)).x * (i + 1u) + p.k;
        if ((i & 1u) == 0u) { Su tmp = p; p = q; q = tmp; }
    }
    o[0] = acc;
    o[1] = p.k * 100u + q.x * 10u + q.y;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 3u, 3u, 4u};
    Su q = {t0, 0u, 7u, 12u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 1u; i++) {
        Su tmp = p; p = q; q = tmp;
        acc += p.tex.read(uint2(p.x, p.y)).x + p.k * 11u;
    }
    o[0] = acc;
    o[1] = p.y * 100u + q.y * 10u + q.x;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sw p = {t1, 1u, 1u, 30u};
    Sw q = {t1, 6u, 3u, 70u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 3u; i++) {
        p.tex.write(uint4(1000u + i * 100u + p.k, 0u, 0u, 0u), uint2(p.x, p.y));
        Sw tmp = p; p = q; q = tmp;
        acc += p.tex.read(uint2(p.x, p.y)).x + p.k;
    }
    o[0] = acc;
    o[1] = p.x * 100u + q.x * 10u + q.y;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sf p = {t2, 1u, 2u, 5u};
    Sf q = {t2, 3u, 0u, 9u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 3u; i++) {
        float4 v = p.tex.read(uint2(p.x, p.y));
        acc += uint(v.z) * 10u + uint(v.x) * 3u + uint(v.y) + p.k;
        Sf tmp = p; p = q; q = tmp;
    }
    o[0] = acc;
    o[1] = p.k * 100u + p.x * 10u + q.y;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sa p = {t3, 1u, 0u, 0u, 4u};
    Sa q = {t3, 2u, 3u, 2u, 8u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 2u; i++) {
        acc += p.tex.read(uint2(p.x, p.y), p.layer).x * 10u + p.k;
        Sa tmp = p; p = q; q = tmp;
    }
    o[0] = acc;
    o[1] = p.layer * 100u + q.layer * 10u + p.x;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 4u, 0u, 2u};
    Su q = {t0, 1u, 5u, 6u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 1u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            acc += p.tex.read(uint2(p.x, p.y)).x + p.k + j * 13u;
            Su tmp = p; p = q; q = tmp;
        }
    }
    o[0] = acc;
    o[1] = p.x * 100u + p.y * 10u + q.k;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 7u, 0u, 1u};
    Su q = {t0, 0u, 2u, 20u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 3u; i++) {
        acc += p.tex.read(uint2(p.x, p.y)).x + i * p.k;
        if (i < c) { Su tmp = p; p = q; q = tmp; }
    }
    o[0] = acc;
    o[1] = p.k * 10u + q.k;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 0u, 4u, 3u};
    Su q = {t0, 5u, 5u, 7u};
    uint acc = 0u;
    for (uint i = 0u; i < c + 4u; i++) {
        acc += p.tex.read(uint2(p.x, p.y)).x + p.k;
        p.x = (p.x + 1u) & 7u;
        p.k += 2u;
        Su tmp = p; p = q; q = tmp;
    }
    o[0] = acc;
    o[1] = p.x * 1000u + p.k * 100u + q.x * 10u + q.k;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 6u, 6u, 9u};
    Su q = {t0, 2u, 1u, 4u};
    uint acc = 0u;
    uint i = 0u;
    while (i < c + 2u) {
        acc += p.tex.read(uint2((p.x + i) & 7u, p.y)).x + p.k * (i + 1u);
        Su tmp = p; p = q; q = tmp;
        i++;
    }
    o[0] = acc;
    o[1] = p.y * 100u + q.y * 10u + i;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Sf p = {t2, 0u, 1u, 2u};
    Sf q = {t2, 2u, 3u, 11u};
    uint acc = 0u;
    uint i = 0u;
    do {
        float4 v = p.tex.read(uint2(p.x, p.y));
        acc += uint(v.z) * 100u + uint(v.y) * 10u + uint(v.x) + p.k;
        Sf tmp = p; p = q; q = tmp;
        i++;
    } while (i < c + 1u);
    o[0] = acc;
    o[1] = p.k * 100u + q.k * 10u + i;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Su p = {t0, 1u, 7u, 6u};
    Su q = {t0, 4u, 2u, 3u};
    uint acc = 0u;
    for (uint i = c + 3u; i > 0u; i--) {
        acc += p.tex.read(uint2(p.x, p.y)).x + i * p.k;
        Su tmp = p; p = q; q = tmp;
    }
    o[0] = acc;
    o[1] = p.x * 100u + q.x * 10u + q.y;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> p = t0;
    texture2d<uint> q = t0;
    uint pk = 2u; uint qk = 5u;
    uint acc = 0u;
    for (uint i = 0u; i < c + 3u; i++) {
        acc += p.read(uint2((pk + i) & 7u, (pk * 3u + i) & 7u)).x + pk;
        texture2d<uint> tmp = p; p = q; q = tmp;
        uint tk = pk; pk = qk; qk = tk;
    }
    o[0] = acc;
    o[1] = pk * 100u + qk * 10u + c;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint, access::read_write> p = t1;
    texture2d<uint, access::read_write> q = t1;
    uint px = 2u; uint py = 2u; uint qx = 5u; uint qy = 6u;
    uint acc = 0u;
    for (uint i = 0u; i < c + 2u; i++) {
        q.write(uint4(500u + i * 50u + qx, 0u, 0u, 0u), uint2(qx, qy));
        texture2d<uint, access::read_write> tmp = p; p = q; q = tmp;
        uint tx = px; px = qx; qx = tx;
        uint ty = py; py = qy; qy = ty;
        acc += p.read(uint2(px, py)).x + i;
    }
    o[0] = acc;
    o[1] = px * 1000u + py * 100u + qx * 10u + qy;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d_array<uint> p = t3;
    texture2d_array<uint> q = t3;
    uint px = 3u; uint py = 1u; uint pl = 1u;
    uint qx = 0u; uint qy = 2u; uint ql = 2u;
    uint acc = 0u;
    for (uint i = 0u; i < c + 4u; i++) {
        acc += p.read(uint2(px, py), pl).x * (i + 1u) + pl * 7u;
        texture2d_array<uint> tmp = p; p = q; q = tmp;
        uint tx = px; px = qx; qx = tx;
        uint ty = py; py = qy; qy = ty;
        uint tl = pl; pl = ql; ql = tl;
    }
    o[0] = acc;
    o[1] = pl * 100u + ql * 10u + px;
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

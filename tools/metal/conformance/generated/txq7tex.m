// txq7tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{5221u,226u},{1414u,151u},{5522u,76u},{1213u,221u}}},
{"q02",{{6022u,470u},{5922u,370u},{6422u,771u},{5722u,762u}}},
{"q03",{{6737u,2063u},{1821u,2014u},{4937u,2045u},{6037u,60u}}},
{"q04",{{1614u,28u},{4122u,89u},{5722u,129u},{5622u,128u}}},
{"q05",{{5121u,621u},{5322u,641u},{5522u,661u},{5622u,671u}}},
{"q06",{{6537u,27u},{6437u,26u},{4637u,24u},{6235u,24u}}},
{"q07",{{5252u,106u},{4352u,86u},{3449u,66u},{3249u,55u}}},
{"q08",{{2518u,1314u},{6422u,1328u},{5422u,1342u},{2721u,1355u}}},
{"q09",{{4219u,15u},{1213u,71u},{6222u,137u},{3822u,184u}}},
{"q10",{{3737u,33u},{2737u,33u},{6337u,33u},{6337u,33u}}},
{"q11",{{1614u,603u},{710u,700u},{810u,701u},{910u,702u}}},
{"q12",{{3419u,136u},{4422u,98u},{3922u,141u},{510u,103u}}},
{"q13",{{6422u,99u},{6422u,99u},{3222u,87u},{5622u,96u}}},
{"q14",{{4567u,206u},{1431u,82u},{6267u,247u},{5467u,247u}}},
{"q15",{{11250u,42u},{4850u,18u},{11453u,47u},{6856u,34u}}},
{"q16",{{810u,701u},{5422u,561u},{2418u,721u},{6422u,771u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Dim { uint w; uint h; };
struct Coord { ushort2 p; uint layer; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = int2(int(a[c * 3u + 1u]) % 9 - 1, int(a[c * 5u + 2u]) % 10 - 2) + int2(2, 1);
    int2 cp = clamp(ip, int2(0, 0), int2(7, 7));
    ushort2 p = ushort2(ushort(cp.x), ushort(cp.y));
    uint2 q = uint2(uint(p.x), uint(p.y));
    uint layer = clamp(b[c + 1u] % 7u, 0u, 2u);
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x;
    o[1] = q.x * 10u + q.y + layer * 100u;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort2 base = ushort2(ushort(a[10u + c] % 8u), ushort(a[20u + c] % 8u));
    ushort2 p = min(base + ushort2(ushort(3), ushort(2)), ushort2(ushort(7), ushort(7)));
    uint2 q = uint2(p);
    int li = clamp(int(b[3u + c] % 9u) - 3, 0, 2);
    o[0] = t3.read(min(q, uint2(3u, 3u)), uint(li)).x + t0.read(q).x;
    o[1] = uint(p.x) * 100u + uint(p.y) * 10u + uint(li);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 raw = uint2(b[c] % 11u, b[c + 4u] % 12u);
    uint2 q0 = min(raw + uint2(1u, 0u), uint2(7u, 7u));
    ushort2 p = ushort2(q0);
    int2 ip = int2(int(p.x), int(p.y));
    uint2 q = uint2(ip);
    uint layer = clamp((b[c + 2u] / 1000u) % 5u, 0u, 2u);
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x * 2u;
    o[1] = q.x + q.y * 8u + layer * 1000u;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = int2(int(a[30u + c]) - 250, int(c) * 3 - 4) + int2(260, 5);
    int2 cp = clamp(ip, int2(1, 0), int2(7, 6));
    uint2 q = uint2(uint(cp.x), uint(cp.y));
    ushort2 p = ushort2(ushort(q.x), ushort(q.y));
    uint layer = clamp(b[8u + c] % 6u, 0u, 2u);
    o[0] = t3.read(min(uint2(p), uint2(3u, 3u)), layer).x + t0.read(q).x;
    o[1] = uint(p.y) * 20u + uint(p.x) + layer;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Coord co;
    int x = int(a[40u + c * 2u]) % 12 - 3 + 2;
    int y = int(b[c + 6u] % 10u) - 2 + 1;
    co.p = ushort2(ushort(clamp(x, 0, 7)), ushort(clamp(y, 0, 7)));
    co.layer = clamp(b[c + 12u] % 8u, 0u, 2u);
    uint2 q = uint2(uint(co.p.x), uint(co.p.y));
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), co.layer).x;
    o[1] = q.y * 100u + q.x * 10u + co.layer;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort2 p = min(ushort2(ushort(a[50u + c] % 9u), ushort(a[60u + c] % 9u)) + ushort2(ushort(1), ushort(4)), ushort2(ushort(7), ushort(7)));
    uint2 q = uint2(p);
    uint layer = clamp(b[c + 10u], 0u, 2u);
    uint layer2 = clamp(int(b[c + 1u] % 7u) - 4, 0, 2);
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x + t3.read(min(q, uint2(3u, 3u)), uint(layer2)).x;
    o[1] = layer * 10u + uint(layer2) + q.x;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = int2(int(a[70u + c]) % 8, int(a[80u + c]) % 8) + int2(1, -1);
    int2 cp = clamp(ip, int2(0, 0), int2(7, 7));
    ushort2 p = ushort2(ushort(cp.x), ushort(cp.y));
    uint2 q = min(uint2(uint(p.y), uint(p.x)) + uint2(2u, 0u), uint2(7u, 7u));
    uint layer = uint(clamp(int(b[c + 15u] % 11u) - 5, 0, 2));
    o[0] = t3.read(min(q, uint2(3u, 3u)), layer).x * 3u + t0.read(q).x;
    o[1] = q.x * 7u + q.y * 13u + layer;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort ux = ushort(int(a[90u + c]) + 300);
    ushort uy = ushort(int(a[100u + c]) + 700);
    ushort2 p = ushort2(ushort(uint(ux) % 9u), ushort(uint(uy) % 10u));
    uint2 q = min(uint2(p) + uint2(1u, 1u), uint2(7u, 7u));
    uint layer = clamp(b[c + 20u] % 7u, 1u, 2u);
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x;
    o[1] = uint(ux) + uint(uy) + layer;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 cp = clamp(int2(int(c) * 2 - 1, int(a[110u + c]) % 11 - 2) + int2(1, 2), int2(0, 0), int2(7, 7));
    uint2 q = uint2(cp);
    uint layer = clamp(b[c + 25u] % 9u, 0u, 2u);
    uint v = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x;
    t1.write(uint4(v, 0u, 0u, 0u), q);
    o[0] = t1.read(q).x;
    o[1] = q.x * 30u + q.y + layer * 5u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort2 p = ushort2(ushort(a[120u + c] % 9u), ushort(a[130u + c] % 8u));
    uint2 q = clamp(uint2(p) + uint2(2u, 3u), uint2(0u, 0u), uint2(7u, 7u));
    uint2 q3 = min(q, uint2(3u, 3u));
    uint layer = clamp(int(b[c + 30u] % 8u) - 2, 0, 2);
    o[0] = t0.read(q).x + t3.read(q3, uint(layer)).x + uint(t2.read(q3).z);
    o[1] = q3.x * 10u + q3.y + uint(layer) * 100u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = int2(int(a[140u + c]) % 5, int(a[150u + c]) % 5);
    for (uint i = 0u; i < 3u; i++) { ip = ip + int2(2, -1); ip = clamp(ip, int2(0, 0), int2(7, 7)); }
    ushort2 p = ushort2(ushort(ip.x), ushort(ip.y));
    uint2 q = uint2(uint(p.x), uint(p.y));
    uint layer = clamp((b[c + 35u] / 1000u) % 4u, 0u, 2u);
    o[0] = t3.read(min(q, uint2(3u, 3u)), layer).x + t0.read(q).x;
    o[1] = uint(ip.x) * 100u + uint(ip.y) + layer;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = (c % 2u == 0u) ? int2(int(a[160u + c]) % 9 - 1, 3) : int2(2, int(a[170u + c]) % 10 - 2);
    int2 cp = clamp(ip + int2(1, 1), int2(0, 0), int2(7, 7));
    uint2 q = uint2(cp);
    ushort2 p = ushort2(q);
    uint layer = clamp(b[c + 40u] % 6u, 0u, 2u);
    o[0] = t0.read(uint2(p)).x + t3.read(min(q, uint2(3u, 3u)), layer).x;
    o[1] = q.x + q.y * 9u + layer * 50u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint2 raw = uint2(b[c + 45u] % 13u, a[180u + c] % 12u);
    uint2 q = max(min(raw + uint2(0u, 2u), uint2(7u, 7u)), uint2(1u, 2u));
    int2 ip = int2(q);
    ushort2 p = ushort2(ushort(ip.x), ushort(ip.y));
    uint layer = clamp(int(b[c + 5u] % 10u) - 6, 0, 2);
    o[0] = t3.read(min(uint2(p), uint2(3u, 3u)), uint(layer)).x + t0.read(q).x;
    o[1] = q.x * 11u + q.y * 3u + uint(layer);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    ushort2 base = ushort2(ushort(a[190u + c] % 10u), ushort(a[200u + c] % 10u));
    ushort2 p = clamp(base + ushort2(ushort(2), ushort(1)), ushort2(ushort(1), ushort(0)), ushort2(ushort(6), ushort(7)));
    uint2 q = uint2(uint(p.x), uint(p.y));
    uint layer = clamp(b[c + 50u] % 7u, 0u, 2u);
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x * 4u;
    o[1] = uint(p.x) * 40u + uint(p.y) + layer;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = int2(int(c) - 3, int(a[210u + c]) % 13 - 6) + int2(2, 4);
    int2 cp = clamp(ip, int2(0, 0), int2(7, 7));
    uint2 q = uint2(cp);
    int li = clamp(int(b[c + 55u] % 5u) - 4, 0, 2);
    o[0] = t0.read(q).x * 2u + t3.read(min(q, uint2(3u, 3u)), uint(li)).x * 3u;
    o[1] = q.x * 5u + q.y * 6u + uint(li) * 70u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int2 ip = int2(int(a[220u + c]) % 11 - 2, int(a[230u + c]) % 11 - 3) + int2(3, 2);
    int2 cp = clamp(ip, int2(0, 0), int2(7, 7));
    ushort2 p = ushort2(ushort(cp.x), ushort(cp.y));
    uint2 q0 = uint2(p);
    int2 ip2 = int2(int(q0.x), int(q0.y));
    uint2 q = min(uint2(ip2) + uint2(1u, 0u), uint2(7u, 7u));
    uint layer = clamp(b[c + 58u] % 8u, 0u, 2u);
    s[0] = uchar(q.x);
    s[1] = uchar(q.y);
    o[0] = t0.read(q).x + t3.read(min(q, uint2(3u, 3u)), layer).x;
    o[1] = uint(s[0]) * 100u + uint(s[1]) * 10u + layer;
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

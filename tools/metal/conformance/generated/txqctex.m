// txqctex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{807u,1051u},{907u,1051u},{1007u,1051u},{1107u,1061u}}},
{"q02",{{217u,2493u},{1017u,2493u},{1817u,2493u},{2617u,2493u}}},
{"q03",{{2607u,3493u},{2707u,3493u},{2807u,3493u},{2907u,3493u}}},
{"q04",{{9638u,4476u},{9938u,4476u},{10238u,4476u},{10538u,4476u}}},
{"q05",{{105316359u,6631u},{111870059u,6731u},{118423759u,6831u},{124977459u,6931u}}},
{"q06",{{576531u,6476u},{1399051u,6476u},{2286107u,6476u},{3108627u,6476u}}},
{"q07",{{507037899u,7503u},{519383599u,7347u},{531729299u,7457u},{544074999u,7567u}}},
{"q08",{{506u,8034u},{1546u,8138u},{2586u,8242u},{626u,8046u}}},
{"q09",{{819u,9476u},{929u,9476u},{1039u,9476u},{1149u,9476u}}},
{"q10",{{46899u,10276u},{16926u,10276u},{61306u,10276u},{26657u,10276u}}},
{"q11",{{27132118u,4255u},{131991318u,4255u},{236850518u,4255u},{341709718u,4255u}}},
{"q12",{{513678748u,9803u},{2905386796u,10123u},{1035877820u,10443u},{3478048332u,10763u}}},
{"q13",{{1796u,4255u},{956u,4255u},{1391u,4255u},{1061u,4255u}}},
{"q14",{{72589049u,14289u},{79148949u,14189u},{85708849u,14099u},{92268749u,14255u}}},
{"q15",{{13108u,3552u},{113917u,3552u},{214727u,3552u},{59536u,3552u}}},
{"q16",{{3555881u,30255u},{7522669u,30255u},{11554993u,30255u},{15521781u,30255u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c, 1u)).x;
    device uint *p = (device uint *)s;
    *p = v;
    uint r = uint(s[0]) | (uint(s[1]) << 8) | (uint(s[2]) << 16) | (uint(s[3]) << 24);
    o[0] = r;
    o[1] = (r == v ? 1000u : 0u) + uint(s[1]) * 10u + (s[4] == 0xEEu ? 1u : 0u) + uint(a[0]) + b[0];
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(2u, c)).x;
    for (uint i = 0u; i < 4u; i++) { s[8u + i] = uchar(v >> (8u * i)); }
    device uint *p = (device uint *)(s + 8);
    uint r = *p;
    o[0] = r + uint(a[1]);
    o[1] = (r == v ? 2000u : 0u) + uint(s[7]) + uint(s[12]) + b[1] % 100u;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c + 2u, 3u)).x;
    device ushort *p = (device ushort *)(s + 4);
    *p = ushort(v);
    uint r = uint(s[4]) | (uint(s[5]) << 8);
    o[0] = r;
    o[1] = (r == (v & 65535u) ? 3000u : 0u) + uint(s[3]) + uint(s[6]) + uint(a[2]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c, 4u)).x;
    s[2] = uchar(v);
    s[3] = uchar(v >> 8);
    device ushort *p = (device ushort *)(s + 2);
    uint r = uint(*p);
    o[0] = r * 3u + b[2] % 1000u;
    o[1] = (r == (v & 65535u) ? 4000u : 0u) + uint(s[1]) + uint(s[4]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c, 0u)).x;
    uint w = t0.read(uint2(c, 2u)).x;
    device ushort *p = (device ushort *)s;
    device ushort *q = (device ushort *)(s + 2);
    *p = ushort(v);
    *q = ushort(w);
    device uint *r = (device uint *)s;
    uint x = *r;
    o[0] = x;
    o[1] = (x == ((w << 16) | v) ? 5000u : 0u) + (x >> 16) + uint(a[3]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(5u, c)).x * 70001u;
    device uint *p = (device uint *)(s + 12);
    *p = v;
    device ushort *q = (device ushort *)(s + 12);
    device ushort *r = (device ushort *)(s + 14);
    uint lo = uint(*q);
    uint hi = uint(*r);
    o[0] = lo + hi * 1000u;
    o[1] = ((lo | (hi << 16)) == v ? 6000u : 0u) + uint(s[11]) + uint(s[16]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c + 1u, 5u)).x * 123457u;
    device ushort *p = (device ushort *)(s + 16);
    device ushort *q = (device ushort *)(s + 18);
    *p = ushort(v);
    *q = ushort(v >> 16);
    device uint *r = (device uint *)(s + 16);
    uint x = *r;
    o[0] = x;
    o[1] = (x == v ? 7000u : 0u) + uint(s[16]) + uint(s[19]) * 10u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t3.read(uint2(3u, c), c % 3u).x;
    s[9] = uchar(v);
    o[0] = uint(s[9]) * 10u + uint(s[8]) + uint(s[10]);
    o[1] = (uint(s[9]) == (v & 255u) ? 8000u : 0u) + v + uint(a[4]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    float4 f = t2.read(uint2(c, 2u));
    uint v = uint(f.z * 100.0f + f.x * 10.0f + f.y);
    device ushort *p = (device ushort *)(s + 20);
    *p = ushort(v);
    uint r = uint(s[20]) | (uint(s[21]) << 8);
    o[0] = r + b[3] % 100u;
    o[1] = (r == v ? 9000u : 0u) + uint(s[19]) + uint(s[22]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(7u, c)).x * 99991u;
    t1.write(uint4(v, 0u, 0u, 0u), uint2(c, 3u));
    uint z = t1.read(uint2(0u, 0u)).x;
    device uint *p = (device uint *)(s + 24);
    *p = v;
    s[28] = uchar(z);
    device ushort *q = (device ushort *)(s + 24);
    device ushort *r = (device ushort *)(s + 26);
    o[0] = uint(*q) ^ uint(*r);
    o[1] = (z == 0u ? 10000u : 0u) + uint(s[28]) + uint(s[29]) + uint(a[5]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    for (uint i = 0u; i < 4u; i++) {
        uint v = t0.read(uint2(i, c)).x;
        device ushort *p = (device ushort *)(s + 2u * i);
        *p = ushort(v);
    }
    device uint *p = (device uint *)s;
    device uint *q = (device uint *)(s + 4);
    uint m = 0u;
    for (uint i = 0u; i < 4u; i++) {
        device ushort *r = (device ushort *)(s + 2u * i);
        if (uint(*r) == t0.read(uint2(i, c)).x) { m++; }
    }
    o[0] = *p + *q;
    o[1] = m * 1000u + uint(s[8]) + b[4] % 100u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint v = t0.read(uint2(c, i)).x;
        s[i] = uchar(v);
        sum += uint(s[i]);
    }
    device uint *p = (device uint *)s;
    device uint *q = (device uint *)(s + 4);
    o[0] = *p + *q * 3u;
    o[1] = sum * 10u + uint(s[8]) + uint(a[6]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    for (uint i = 0u; i < 4u; i++) {
        uint v = t0.read(uint2(i + c, c)).x * 31337u;
        device uint *p = (device uint *)(s + 4u * i);
        *p = v;
    }
    uint sum = 0u;
    uint m = 0u;
    for (uint i = 0u; i < 16u; i++) { sum += uint(s[i]); }
    for (uint i = 0u; i < 4u; i++) {
        uint v = t0.read(uint2(i + c, c)).x * 31337u;
        uint r = uint(s[4u * i]) | (uint(s[4u * i + 1u]) << 8) | (uint(s[4u * i + 2u]) << 16) | (uint(s[4u * i + 3u]) << 24);
        if (r == v) { m++; }
    }
    o[0] = sum;
    o[1] = m * 1000u + uint(s[16]) + b[5] % 100u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c, 6u)).x * 65599u;
    uint w = t0.read(uint2(c + 3u, 1u)).x;
    device uint *p = (device uint *)(s + 4);
    *p = v;
    device ushort *q = (device ushort *)(s + 6);
    *q = ushort(w);
    uint r = *p;
    o[0] = r;
    o[1] = (r == ((v & 65535u) | (w << 16)) ? 14000u : 0u) + uint(s[4]) + uint(s[7]) * 10u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(1u, c)).x;
    device ushort *p = (device ushort *)(s + 6);
    *p = ushort(v);
    s[9] = uchar(v >> 3);
    device uint *q = (device uint *)(s + 12);
    *q = v * 3u + 17u;
    uint gaps = (s[8] == 0xEEu ? 1u : 0u) + (s[10] == 0xEEu ? 1u : 0u) + (s[11] == 0xEEu ? 1u : 0u);
    uint r = uint(s[6]) | (uint(s[7]) << 8);
    o[0] = r + uint(s[9]) * 1000u + (*q >> 8);
    o[1] = gaps * 1000u + (r == v ? 500u : 0u) + uint(a[7]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]])
{
    uint v = t0.read(uint2(c, 7u)).x * 27183u;
    uint w = t3.read(uint2(c, 3u), 2u).x;
    float4 f = t2.read(uint2(3u, c));
    uint u = uint(f.z * 10.0f + f.x);
    device uint *p = (device uint *)s;
    *p = v;
    device ushort *q = (device ushort *)(s + 4);
    *q = ushort(w);
    s[6] = uchar(u);
    s[7] = uchar(u >> 8);
    device ushort *r = (device ushort *)s;
    device ushort *t = (device ushort *)(s + 6);
    uint m = (uint(*r) == (v & 65535u) ? 1u : 0u) + ((uint(s[4]) | (uint(s[5]) << 8)) == w ? 1u : 0u) + (uint(*t) == u ? 1u : 0u);
    o[0] = uint(*r) + uint(s[4]) * 1000u + uint(*t) * 100000u;
    o[1] = m * 10000u + uint(s[8]) + b[6] % 100u;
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

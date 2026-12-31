// txq8tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{807u,862u},{640u,2207u},{2607u,788u},{1306u,2007u}}},
{"q02",{{9256u,1540u},{15656u,8324u},{13200u,25656u},{13624u,27256u}}},
{"q03",{{25256u,2782u},{8116u,11828u},{25256u,4870u},{8116u,19028u}}},
{"q04",{{50856u,47656u},{39048u,41256u},{27240u,34856u},{15432u,28456u}}},
{"q05",{{195u,6307u},{946u,1259u},{243u,6307u},{1136u,1259u}}},
{"q06",{{1107u,25256u},{5828u,27956u},{15455u,25256u},{13828u,31332u}}},
{"q07",{{15616u,17052u},{24104u,45852u},{32592u,74652u},{41080u,103452u}}},
{"q08",{{207u,922u},{1094u,5407u},{1395u,4707u},{5507u,1395u}}},
{"q09",{{9716u,34808u},{17588u,35792u},{25460u,36776u},{33332u,37760u}}},
{"q10",{{5028u,60u},{11828u,60u},{18352u,54u},{14684u,54u}}},
{"q11",{{8722u,4473u},{7118u,6300u},{10522u,4473u},{8396u,6300u}}},
{"q12",{{99528u,7428u},{85992u,10228u},{72456u,13028u},{58920u,15828u}}},
{"q13",{{2017u,4804u},{13048u,41256u},{3331u,6468u},{9102u,2856u}}},
{"q14",{{28056u,5284u},{5992u,25256u},{5048u,25256u},{23256u,5284u}}},
{"q15",{{28u,74652u},{28u,103452u},{28u,132252u},{28u,161052u}}},
{"q16",{{12886u,3628u},{16455u,7596u},{20024u,11564u},{23593u,15532u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
class Src {
public:
    texture2d<uint> p;
    texture2d<uint, access::read_write> q;
    uint sel;
    Src(texture2d<uint> a_, texture2d<uint, access::read_write> b_, uint s_) : p(a_), q(b_), sel(s_) {}
    uint at(uint x, uint y) const { uint2 co = uint2(x & 7u, y & 7u); return sel == 0u ? p.read(co).x : q.read(co).x; }
    uint rowsum(uint y) const { uint r = 0u; for (uint i = 0u; i < 8u; i++) r += at(i, y); return r; }
    uint colsum(uint x) const { uint r = 0u; for (uint i = 0u; i < 8u; i++) r += at(x, i); return r; }
    uint diag(uint d) const { uint r = 0u; for (uint i = 0u; i < 8u; i++) r += at(i, i + d); return r; }
    uint box(uint x, uint y) const { return at(x, y) + at(x + 1u, y) + at(x, y + 1u) + at(x + 1u, y + 1u); }
    uint wrow(uint y) const { uint r = 0u; for (uint i = 0u; i < 8u; i++) r += (i + 1u) * at(i, y); return r; }
    uint cnt(uint lim) const { uint r = 0u; for (uint i = 0u; i < 64u; i++) if (at(i & 7u, i >> 3u) > lim) r += 1u; return r; }
    uint mx() const { uint r = 0u; for (uint i = 0u; i < 64u; i++) r = max(r, at(i & 7u, i >> 3u)); return r; }
    uint dims() const { return sel == 0u ? p.get_width() * 100u + p.get_height() : q.get_width() * 100u + q.get_height(); }
};
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 37u + 11u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = c & 1u;
    o[0] = arr[j].at(c, c + 1u);
    o[1] = arr[j ^ 1u].at(7u - c, 2u);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((x * 8u + y) * 53u + 7u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (c >> 1u) & 1u;
    o[0] = arr[j].rowsum(c + 1u);
    o[1] = arr[1u - j].colsum(c * 2u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 29u + 101u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = uint(a[c * 17u + 3u]) & 1u;
    o[0] = arr[j].diag(c);
    o[1] = arr[j ^ 1u].box(c, c + 2u);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((63u - (y * 8u + x)) * 41u + 5u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = b[c + 2u] & 1u;
    o[0] = arr[j].wrow(c + 3u);
    o[1] = arr[j ^ 1u].rowsum(7u - c);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 17u + uint(a[x + y * 8u]), 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (c + 1u) & 1u;
    o[0] = arr[j].cnt(2000u + c * 500u) + arr[j].at(c, 1u);
    o[1] = arr[j ^ 1u].mx();
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((x * y + x + y) * 211u + 13u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = uint(a[100u + c]) & 1u;
    o[0] = arr[j].box(c * 2u, c);
    o[1] = arr[j ^ 1u].diag(c + 3u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 61u + c * 1000u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = b[c * 3u + 1u] & 1u;
    o[0] = arr[j].colsum(c + 4u);
    o[1] = arr[j ^ 1u].wrow(c);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4(((x ^ y) * 8u + x) * 43u + 19u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (c ^ (c >> 1u)) & 1u;
    o[0] = arr[j].at(uint(a[c + 9u]) & 7u, c * 2u);
    o[1] = arr[j ^ 1u].at(c + 5u, uint(a[c + 20u]) & 7u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 23u + 777u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = uint(a[c * 31u + 7u] >> 3u) & 1u;
    o[0] = arr[j].rowsum(c) + arr[j ^ 1u].rowsum(c);
    o[1] = arr[j].colsum(c + 1u) + arr[j ^ 1u].colsum(c + 1u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((x * 3u + y * 5u) * 131u + 3u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (b[c + 10u] >> 4u) & 1u;
    o[0] = arr[j].box(c, c * 2u + 1u);
    o[1] = arr[j ^ 1u].cnt(1000u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 71u + 31u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = c & 1u;
    o[0] = arr[j].mx() + arr[j].dims() + arr[j].at(c, c + 2u);
    o[1] = arr[j ^ 1u].mx() - arr[j ^ 1u].at(0u, 0u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((7u - x + y * 8u) * 47u + 23u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (c + uint(a[50u + c])) & 1u;
    o[0] = arr[j].wrow(7u - c);
    o[1] = arr[j ^ 1u].box(6u - c, c + 1u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 13u + b[x] / 100u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = uint(a[200u + c * 7u]) & 1u;
    o[0] = arr[j].at(c + 2u, 6u - c) * 3u + arr[j ^ 1u].at(c, c);
    o[1] = arr[j].rowsum(c + 5u);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4(((x + 2u * y) & 63u) * 59u + 41u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (c >> 1u) ^ (c & 1u);
    o[0] = arr[j].colsum(7u - c * 2u);
    o[1] = arr[j ^ 1u].diag(7u - c);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((y * 8u + x) * 83u + 17u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = b[c * 5u + 4u] & 1u;
    o[0] = arr[j].cnt(3000u);
    o[1] = arr[j ^ 1u].wrow(c + 2u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint y = 0u; y < 8u; y++) for (uint x = 0u; x < 8u; x++) t1.write(uint4((x * 8u + (7u - y)) * 31u + 97u, 0u, 0u, 0u), uint2(x, y));
    t1.fence();
    Src arr[2] = { Src(t0, t1, 0u), Src(t0, t1, 1u) };
    uint j = (uint(a[c + 1u]) + c) & 1u;
    o[0] = arr[j].box(c + 1u, c + 3u) + arr[j ^ 1u].at(3u, c);
    o[1] = arr[j ^ 1u].colsum(c * 2u + 1u);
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

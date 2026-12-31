// txrctex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1730u,2039u},{2842u,3951u},{3954u,5863u},{5066u,7775u}}},
{"q02",{{10200u,5094u},{18210u,6003u},{26220u,6912u},{34230u,7821u}}},
{"q03",{{9199u,5534u},{11215u,7434u},{13232u,9334u},{15249u,11234u}}},
{"q04",{{9550u,5820u},{11550u,6883u},{13550u,7946u},{15550u,9009u}}},
{"q05",{{5671u,16136u},{7578u,17013u},{9485u,17893u},{11392u,18773u}}},
{"q06",{{5658u,3911u},{5958u,4011u},{6258u,3311u},{6558u,3411u}}},
{"q07",{{11229u,1629u},{12329u,2586u},{13429u,3543u},{14529u,4500u}}},
{"q08",{{982u,1214u},{2059u,2306u},{3136u,3398u},{4213u,4491u}}},
{"q09",{{14790u,1826u},{26004u,3427u},{37218u,5028u},{48432u,6629u}}},
{"q10",{{5844u,8211u},{7902u,10111u},{9960u,12011u},{12019u,13911u}}},
{"q11",{{14563u,4134u},{16770u,8277u},{18377u,6899u},{18584u,6839u}}},
{"q12",{{24855u,3383u},{26637u,4381u},{28411u,5378u},{28869u,6229u}}},
{"q13",{{29145u,3427u},{30295u,4282u},{31345u,5227u},{32495u,6082u}}},
{"q14",{{34801u,9211u},{36554u,10399u},{38601u,11317u},{40354u,5306u}}},
{"q15",{{40026u,6780u},{41135u,7773u},{42244u,8767u},{43353u,9761u}}},
{"q16",{{11356u,6475u},{9540u,5775u},{11502u,5075u},{9687u,3575u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Rw { texture2d<uint, access::read_write> tex; uint k; };
struct Ro { texture2d<uint> tex; uint k; };
struct Pair { Rw rw; Ro ro; uint k; };
struct Outer { Pair p; uint k; };
struct Cell { Rw rw; Ro ro; uint x; uint y; uint k; };
struct RwM {
    texture2d<uint, access::read_write> tex;
    texture2d<uint> ro;
    uint k;
    void put(uint x, uint y, uint v) { tex.write(uint4(v, 0u, 0u, 0u), uint2(x & 7u, y & 7u)); }
    void fenceIt() { threadgroup_barrier(mem_flags::mem_texture); }
    uint get(uint x, uint y) const { return tex.read(uint2(x & 7u, y & 7u)).x; }
    uint getRo(uint x, uint y) const { return ro.read(uint2(x & 7u, y & 7u)).x; }
};
__attribute__((noinline)) void fenceTex() { threadgroup_barrier(mem_flags::mem_texture); }
__attribute__((noinline)) void putRw(thread Rw &v, uint x, uint y, uint val) { v.tex.write(uint4(val + v.k, 0u, 0u, 0u), uint2(x & 7u, y & 7u)); }
__attribute__((noinline)) uint getRw(thread const Rw &v, uint x, uint y) { return v.tex.read(uint2(x & 7u, y & 7u)).x; }
__attribute__((noinline)) uint getRo(thread const Ro &v, uint x, uint y) { return v.tex.read(uint2(x & 7u, y & 7u)).x + v.k; }
__attribute__((noinline)) uint putFenceGet(thread Rw &v, thread const Ro &r, uint x, uint y, uint val) {
    putRw(v, x, y, val + getRo(r, x, y));
    fenceTex();
    return getRw(v, x, y);
}
__attribute__((noinline)) uint pairStep(thread Pair &p, uint x, uint y, uint val) {
    putRw(p.rw, x, y, val + getRo(p.ro, y, x) + p.k);
    fenceTex();
    return getRw(p.rw, x, y) + getRo(p.ro, x, y);
}
__attribute__((noinline)) uint writeRowRead(thread Rw &v, thread const Ro &r, uint y, uint base) {
    for (uint i = 0u; i < 4u; i++) putRw(v, i + base, y, getRo(r, i, y) + i * 3u);
    fenceTex();
    uint s = 0u;
    for (uint i = 0u; i < 4u; i++) s += getRw(v, i + base, y) * (i + 1u);
    return s;
}
__attribute__((noinline)) void bumpCell(thread Cell &e, uint dx, uint dy) {
    e.x = (e.x + dx) & 7u;
    e.y = (e.y + dy) & 7u;
    e.k += dx * 10u + dy;
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, c * 5u + 1u }; Ro r = { t0, 2u };
    uint x = putFenceGet(v, r, c + 1u, 2u, b[c] + uint(a[c]));
    o[0] = x; o[1] = getRw(v, c + 1u, 2u) + getRo(r, 3u, c);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, 7u }; Ro r = { t0, c };
    o[0] = writeRowRead(v, r, c + 1u, c);
    o[1] = getRw(v, c, c + 1u) + getRo(r, c + 2u, 5u) + uint(a[10u + c]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, 3u }; Ro r = { t0, 0u };
    uint acc = 0u;
    for (uint i = 0u; i < 3u; i++) putRw(v, i * 2u + c, i + 1u, getRo(r, i + c, 6u - i) + b[i + c]);
    fenceTex();
    for (uint i = 0u; i < 3u; i++) acc += getRw(v, i * 2u + c, i + 1u) / (i + 1u);
    o[0] = acc; o[1] = getRw(v, c, 1u) + getRo(r, 7u, c);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Pair p = { { t1, 11u }, { t0, 4u }, c * 100u };
    o[0] = pairStep(p, c + 2u, 3u, b[5u + c]);
    o[1] = pairStep(p, 1u, c + 4u, uint(a[20u + c]) * 9u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Outer u = { { { t1, 1u }, { t0, 2u }, 30u }, c * 7u + 5u };
    uint x = pairStep(u.p, 2u + c, 2u, b[c + 2u] + u.k);
    putRw(u.p.rw, 6u, c, x / 10u + getRo(u.p.ro, c, 6u));
    fenceTex();
    o[0] = x; o[1] = getRw(u.p.rw, 6u, c) * 3u + u.k;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Cell e = { { t1, 0u }, { t0, 1u }, c, 1u, 40u };
    uint acc = 0u;
    for (uint i = 0u; i < 3u; i++) {
        putRw(e.rw, e.x, e.y, e.k + getRo(e.ro, e.x, e.y) + i * 17u);
        fenceTex();
        acc += getRw(e.rw, e.x, e.y);
        bumpCell(e, 2u, 1u);
    }
    o[0] = acc; o[1] = e.k + getRo(e.ro, e.x, e.y);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, 5u }; Rw w = { t1, 9u }; Ro r = { t0, 0u };
    putRw(v, c + 3u, 4u, b[8u + c] + getRo(r, c, 4u));
    fenceTex();
    uint x = getRw(w, c + 3u, 4u);
    putRw(w, 0u, c, x / 7u + getRo(r, 0u, c));
    fenceTex();
    o[0] = x; o[1] = getRw(v, 0u, c) + w.k;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, 2u }; Ro r = { t0, 3u };
    uint x = putFenceGet(v, r, 4u, c + 1u, 500u + c * 31u);
    putRw(v, 4u, c + 1u, x / 3u + getRo(r, 4u, c));
    fenceTex();
    uint y = getRw(v, 4u, c + 1u);
    putRw(v, 5u, c + 1u, y + uint(a[c + 30u]));
    fenceTex();
    o[0] = y; o[1] = getRw(v, 5u, c + 1u) + x / 100u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, c }; Ro r = { t0, 6u };
    for (uint i = 0u; i < 4u; i++) putRw(v, i + c, 7u - i, getRo(r, i, i + c) + i * 13u);
    fenceTex();
    uint acc = 0u;
    for (uint i = 0u; i < 4u; i++) acc += getRw(v, 3u - i + c, 4u + i) * (i + 2u);
    o[0] = acc; o[1] = getRw(v, c, 7u) + getRo(r, 2u, c + 2u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Pair p = { { t1, 4u }, { t0, 8u }, 60u };
    uint acc = 0u;
    for (uint i = 0u; i < 3u; i++) acc += pairStep(p, i + c, i * 2u + 1u, b[i * 3u + c]) / (i + 2u);
    o[0] = acc; o[1] = getRw(p.rw, c + 2u, 5u) + getRo(p.ro, c, 0u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, 12u }; Ro r = { t0, 0u };
    uint x = (c & 1u) ? 6u - c : c + 1u;
    uint y = (c < 2u) ? c + 3u : 7u - c;
    uint val = putFenceGet(v, r, x, y, b[12u + c] + uint(a[40u + c]));
    putRw(v, y, x, val / 5u + getRo(r, y, x));
    fenceTex();
    o[0] = val; o[1] = getRw(v, y, x) + x * 100u + y;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw v = { t1, 0u }; Ro r = { t0, 15u };
    uint seed = uint(a[c * 17u]) * 4u + uint(t2.read(uint2(c, c & 1u)).z) + t3.read(uint2(c, 1u), c % 3u).x;
    uint x = putFenceGet(v, r, c * 2u, 6u, seed + b[20u + c]);
    o[0] = x; o[1] = getRw(v, c * 2u, 6u) / 9u + getRo(r, 6u, c);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Rw vs[2] = { { t1, 20u }, { t1, 70u } };
    Ro r = { t0, 1u };
    uint idx = c & 1u;
    putRw(vs[idx], c + 1u, 5u, b[25u + c] + getRo(r, c + 1u, 5u));
    fenceTex();
    uint x = getRw(vs[1u - idx], c + 1u, 5u);
    putRw(vs[1u - idx], 7u, c, x / 11u + getRo(r, 7u, c));
    fenceTex();
    o[0] = x; o[1] = getRw(vs[idx], 7u, c);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Pair ps[2] = { { { t1, 3u }, { t0, 10u }, 100u }, { { t1, 30u }, { t0, 20u }, 200u } };
    uint idx = (c + 1u) & 1u;
    uint x = pairStep(ps[idx], c + 4u, 1u, b[30u + c]);
    uint y = pairStep(ps[1u - idx], 2u, c + 5u, x / 13u + uint(a[50u + c]));
    o[0] = x; o[1] = y;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    RwM m = { t1, t0, c * 9u + 2u };
    m.put(c + 2u, 6u, b[35u + c] + m.getRo(c + 2u, 6u) + m.k);
    m.fenceIt();
    uint x = m.get(c + 2u, 6u);
    m.put(1u, c, x / 6u + m.getRo(1u, c));
    m.fenceIt();
    o[0] = x; o[1] = m.get(1u, c) + m.k;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Cell e = { { t1, 6u }, { t0, 2u }, 1u + c, 7u - c, 80u };
    uint acc = 0u;
    for (uint i = 0u; i < 4u; i++) {
        putRw(e.rw, e.x, e.y, acc / (i + 1u) + getRo(e.ro, e.x, e.y) + e.k + b[i + c * 2u] / 100u);
        fenceTex();
        acc += getRw(e.rw, e.x, e.y) / (i + 1u);
        bumpCell(e, 1u, 2u);
    }
    o[0] = acc; o[1] = getRo(e.ro, e.x, e.y) + e.k + uint(s[0]);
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

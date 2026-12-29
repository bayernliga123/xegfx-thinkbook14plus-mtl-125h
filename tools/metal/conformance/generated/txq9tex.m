// txq9tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{12112u,28139u},{19140u,28154u},{27768u,28169u},{37996u,28184u}}},
{"q02",{{1035u,227u},{2535u,1304u},{4035u,2381u},{5535u,3458u}}},
{"q03",{{13570u,6307u},{16588u,6308u},{19908u,6309u},{23530u,6310u}}},
{"q04",{{45215u,866u},{55242u,1273u},{66270u,1780u},{66270u,2387u}}},
{"q05",{{2149u,707u},{4570u,1010u},{7891u,1313u},{12112u,1616u}}},
{"q06",{{27108u,28153u},{35408u,37153u},{43708u,46153u},{52008u,55153u}}},
{"q07",{{6314u,3000u},{6315u,3011u},{6316u,3022u},{6317u,3033u}}},
{"q08",{{1106u,1082u},{3016u,2032u},{4926u,2982u},{6836u,3932u}}},
{"q09",{{3663u,3663u},{7272u,7272u},{10881u,10881u},{14490u,14490u}}},
{"q10",{{7842u,15938u},{9642u,16938u},{11442u,17938u},{13242u,18938u}}},
{"q11",{{1542u,876u},{2856u,877u},{4570u,878u},{6684u,879u}}},
{"q12",{{3663u,4528u},{9963u,5506u},{16263u,7366u},{22563u,5859u}}},
{"q13",{{23524u,198u},{24624u,1105u},{25724u,2012u},{26824u,2919u}}},
{"q14",{{2781u,3000u},{3081u,3001u},{3381u,3002u},{3681u,3003u}}},
{"q15",{{202048u,202048u},{202048u,202112u},{202048u,202176u},{202048u,202240u}}},
{"q16",{{3663u,20719u},{6685u,23234u},{10607u,25849u},{15429u,28564u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

template <typename T>
uint sum(T tex, uint n) {
    uint r = 0u;
    for (uint i = 0u; i < n; i++) {
        r += tex.read(uint2(i & 7u, (i >> 3) & 7u)).x;
    }
    return r;
}

template <int N>
uint sum_n(texture2d<uint> tex, uint base) {
    uint r = 0u;
    for (int i = 0; i < N; i++) {
        uint k = base + uint(i);
        r += tex.read(uint2(k & 7u, (k >> 3) & 7u)).x;
    }
    return r;
}

template <int N, typename T>
uint sum_nt(T tex, uint base) {
    uint r = 0u;
    for (int i = 0; i < N; i++) {
        uint k = base + uint(i);
        r += tex.read(uint2(k & 7u, (k >> 3) & 7u)).x;
    }
    return r;
}

template <typename T>
uint corner(T tex) {
    return tex.read(uint2(0u, 0u)).x + tex.read(uint2(tex.get_width() - 1u, tex.get_height() - 1u)).x;
}

template <typename T>
uint read_xy(T tex, uint x, uint y) {
    return tex.read(uint2(x & 7u, y & 7u)).x;
}

template <typename U>
U add3(U x, U y, U z) {
    return x + y + z;
}

template <int N>
uint scaled(uint x) {
    return x * uint(N) + uint(N * N);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 8u; i++) t1.write(uint4(b[i] + c, 0u, 0u, 0u), uint2(i, i));
    o[0] = sum(t0, 16u + c * 4u);
    o[1] = sum(t1, 64u) + uint(a[c]);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 16u; i++) t1.write(uint4(i * 10u + c, 0u, 0u, 0u), uint2(i & 7u, i >> 3));
    o[0] = sum_n<5>(t0, c * 3u);
    o[1] = sum_nt<7>(t1, c) + b[c];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    auto f = [&](uint k) { return t0.read(uint2(k & 7u, (k >> 3) & 7u)).x + c; };
    uint r = 0u;
    for (uint i = 0u; i < 10u + c; i++) r += f(i * 3u);
    o[0] = r;
    o[1] = f(63u) + sum(t1, 8u);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    auto put = [&](uint i, uint v) { t1.write(uint4(v, 0u, 0u, 0u), uint2(i & 7u, (i >> 3) & 7u)); };
    for (uint i = 0u; i < 12u; i++) put(i + c, b[i] + i);
    o[0] = sum(t1, 10u + c * 2u);
    o[1] = sum(t0, 4u + c) + uint(s[0]);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint n = 4u + (uint(a[c * 5u]) & 15u);
    t1.write(uint4(n * 100u, 0u, 0u, 0u), uint2(c, 0u));
    o[0] = sum(t0, n);
    o[1] = sum(t1, 8u) + n;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    o[0] = sum_n<1>(t0, c) + 2u * sum_n<2>(t0, c + 8u) + 3u * sum_n<13>(t0, c * 2u);
    for (uint i = 0u; i < 8u; i++) t1.write(uint4(b[i + c], 0u, 0u, 0u), uint2(i, 1u));
    o[1] = sum_nt<1>(t1, 8u) + sum_nt<8>(t1, 8u);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    t1.write(uint4(1000u + c, 0u, 0u, 0u), uint2(0u, 0u));
    t1.write(uint4(2000u + c * 10u, 0u, 0u, 0u), uint2(7u, 7u));
    o[0] = corner(t0) + c;
    o[1] = corner(t1);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint v = read_xy(t0, c + 2u, c + 1u);
    o[0] = add3<uint>(v, b[c], uint(a[10u + c])) + scaled<3>(c);
    o[1] = uint(add3<int>(int(v), int(c) - 2, 7)) + scaled<7>(uint(a[c]));
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    auto copy_one = [&t0, &t1, c](uint i) {
        uint v = t0.read(uint2(i & 7u, (i >> 3) & 7u)).x + c;
        t1.write(uint4(v, 0u, 0u, 0u), uint2(i & 7u, (i >> 3) & 7u));
        return v;
    };
    uint r = 0u;
    for (uint i = 0u; i < 9u; i++) r += copy_one(i + c * 4u);
    o[0] = r;
    o[1] = sum(t1, 32u);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    auto outer = [&](uint k) {
        auto inner = [&](uint j) { return t0.read(uint2(j & 7u, (j >> 3) & 7u)).x; };
        return inner(k) + inner(k + 1u) + inner(k + 8u);
    };
    o[0] = outer(c * 5u) + outer(20u + c);
    o[1] = outer(40u) + b[c + 3u];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    auto f = [&](uint n) { return sum(t0, n); };
    auto g = [&](uint n) { return sum(t1, n); };
    t1.write(uint4(555u + c, 0u, 0u, 0u), uint2(2u, 0u));
    o[0] = f(6u + c * 2u);
    o[1] = g(8u) + f(3u);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 24u; i++) t1.write(uint4(i * i + c, 0u, 0u, 0u), uint2(i & 7u, i >> 3));
    o[0] = sum_nt<9>(t0, c * 7u);
    o[1] = sum_nt<9>(t1, c * 7u) + sum_nt<24>(t1, 0u);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    t1.write(uint4(b[20u + c], 0u, 0u, 0u), uint2(3u, 4u));
    o[0] = read_xy(t0, 3u + c, 4u) + read_xy(t1, 3u, 4u);
    o[1] = read_xy(t0, c, c) + read_xy(t1, 0u, 0u) + uint(a[100u + c]);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint cnt = 0u;
    auto f = [&](uint k) {
        cnt += 1u;
        return t0.read(uint2(k & 7u, (k >> 3) & 7u)).x + cnt * 10u;
    };
    uint r = f(c) + f(c + 9u) + f(c + 18u);
    o[0] = r;
    o[1] = cnt * 1000u + sum(t1, 4u) + c;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    for (uint i = 0u; i < 64u; i++) {
        uint v = t0.read(uint2(i & 7u, i >> 3)).x;
        t1.write(uint4(v + c, 0u, 0u, 0u), uint2((i + 1u) & 7u, ((i + 1u) >> 3) & 7u));
    }
    o[0] = sum(t0, 64u);
    o[1] = sum(t1, 64u);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    auto f = [&t0, &t1, c](uint n) {
        t1.write(uint4(sum(t0, n) + c, 0u, 0u, 0u), uint2(0u, 0u));
        return sum_nt<4>(t1, 0u) + sum_n<4>(t0, n);
    };
    o[0] = f(5u + c * 3u);
    o[1] = f(11u + c) + uint(a[c + 50u]) + b[c + 10u];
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

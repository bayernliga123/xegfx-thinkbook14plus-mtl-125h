// txr3tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1710u,117u},{520u,1297u},{138u,2328u},{32u,5724u}}},
{"q02",{{4060u,188u},{4632u,90u},{4404u,4252u},{4280u,69u}}},
{"q03",{{1200u,2015u},{1213u,2819u},{1226u,3923u},{1239u,4727u}}},
{"q04",{{161u,17u},{262u,4414u},{874u,56u},{4307u,101u}}},
{"q05",{{1307u,271u},{952u,2709u},{290u,87u},{3019u,2949u}}},
{"q06",{{3737u,219u},{2952u,145u},{2273u,1407u},{5569u,48u}}},
{"q07",{{3828u,1463u},{1044u,2495u},{570u,10925u},{406u,4097u}}},
{"q08",{{1692u,714u},{1698u,2314u},{1704u,3914u},{1710u,5514u}}},
{"q09",{{1014u,1907u},{1672u,2007u},{1115u,2107u},{1121u,2207u}}},
{"q10",{{5782u,8715u},{6105u,429u},{5982u,425u},{6196u,538u}}},
{"q11",{{1814u,128u},{14u,183u},{162u,5514u},{359u,24u}}},
{"q12",{{72u,3620u},{161u,4733u},{266u,2846u},{71u,3959u}}},
{"q13",{{4724u,17u},{4703u,265u},{5138u,166u},{6025u,4814u}}},
{"q14",{{1800u,13035u},{1805u,13535u},{1810u,14035u},{1815u,14535u}}},
{"q15",{{6307u,754u},{778u,193u},{162u,258u},{115u,6295u}}},
{"q16",{{7777u,9273u},{7825u,1906u},{7728u,2747u},{16025u,3801u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Seed { uint x; uint y; uint mode; };
class Picker {
public:
    Picker(texture2d<uint> p_, texture2d<uint, access::read_write> q_, texture2d<float> r_, texture2d_array<uint> arr_, uint mode_, uint base_)
        : p(p_), q(q_), r(r_), arr(arr_), mode(mode_ & 3u), base(base_) {}
    Picker(texture2d<uint> p_, texture2d<uint, access::read_write> q_, texture2d<float> r_, texture2d_array<uint> arr_, thread const Seed &sd)
        : p(p_), q(q_), r(r_), arr(arr_), mode(sd.mode & 3u), base(sd.x + sd.y) {}
    __attribute__((noinline)) uint read_at(uint x, uint y) const thread {
        if (mode == 0u) { return p.read(uint2(x & 7u, y & 7u)).x; }
        if (mode == 1u) { return q.read(uint2(x & 7u, y & 7u)).x; }
        if (mode == 2u) {
            float4 v = r.read(uint2(x & 3u, y & 3u));
            return uint(v.z) * 10u + uint(v.x) * 3u + uint(v.y);
        }
        return arr.read(uint2(x & 3u, y & 3u), (x + y + base) % 3u).x;
    }
    __attribute__((noinline)) uint read_at(uint k) const thread {
        return read_at(k & 7u, (k >> 3u) & 7u) + mode * 7u;
    }
    __attribute__((noinline)) uint peek() const thread {
        return read_at(base, base + 3u) + mode * 17u;
    }
    __attribute__((noinline)) uint sum_row(uint y) const thread {
        uint sum = 0u;
        for (uint i = 0u; i < 4u; i++) { sum += read_at(i + base, y); }
        return sum;
    }
    __attribute__((noinline)) uint sum_diag() const thread {
        uint sum = 0u;
        for (uint i = 0u; i < 4u; i++) { sum += read_at(i + base, i + 1u); }
        return sum;
    }
    __attribute__((noinline)) uint width_of() const thread {
        if (mode == 0u) { return p.get_width(); }
        if (mode == 1u) { return q.get_width(); }
        if (mode == 2u) { return r.get_width(); }
        return arr.get_width();
    }
    __attribute__((noinline)) uint height_of() const thread {
        if (mode == 0u) { return p.get_height(); }
        if (mode == 1u) { return q.get_height(); }
        if (mode == 2u) { return r.get_height(); }
        return arr.get_height();
    }
    __attribute__((noinline)) uint mode_now() const thread { return mode; }
    __attribute__((noinline)) void choose(uint m) thread { mode = m & 3u; }
    __attribute__((noinline)) void advance() thread { mode = (mode + 1u) & 3u; }
    __attribute__((noinline)) void set_base(uint v) thread { base = v; }
    __attribute__((noinline)) void put(uint x, uint y, uint v) thread {
        q.write(uint4(v, 0u, 0u, 0u), uint2(x & 7u, y & 7u));
    }
private:
    texture2d<uint> p;
    texture2d<uint, access::read_write> q;
    texture2d<float> r;
    texture2d_array<uint> arr;
    uint mode;
    uint base;
};
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, c * 2u);
    pk.put(c + 1u, 2u, 500u + c * 10u);
    o[0] = pk.read_at(c + 1u, 2u) + uint(a[c]);
    pk.choose(c + 1u);
    o[1] = pk.read_at(3u, c) + pk.mode_now() * 100u + b[c];
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, 0u, c);
    pk.put(2u, c + 1u, 640u + c);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        pk.choose(i + c);
        sum += pk.read_at(i, c + i);
    }
    o[0] = sum;
    pk.choose(c + 2u);
    o[1] = pk.peek() + uint(a[c + 4u]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, 1u, c);
    pk.put(c + 1u, 2u, 500u + c * 10u);
    pk.put(2u, c, 700u + c * 3u);
    o[0] = pk.read_at(c + 1u, 2u) + pk.read_at(2u, c);
    pk.choose(0u);
    o[1] = pk.read_at(c + 1u, 2u) + pk.read_at(2u, c);
    pk.choose(3u);
    o[1] += pk.read_at(1u, c);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, uint(a[c]) & 3u, b[c] & 7u);
    pk.put(3u, c + 2u, 810u + c * 7u);
    o[0] = pk.read_at(3u, c + 2u) + pk.mode_now() * 50u;
    pk.choose(uint(a[c + 2u]) & 3u);
    o[1] = pk.read_at(c + 2u, 1u) + pk.peek();
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, 1u);
    Picker pr(t0, t1, t2, t3, c + 1u, 5u);
    pk.put(4u, c, 900u + c * 11u);
    o[0] = pk.read_at(4u, c) + pr.read_at(4u, c);
    pk.choose(pr.mode_now());
    pr.choose(c + 3u);
    o[1] = pk.read_at(c, 3u) + pr.read_at(c, 3u) + uint(a[c + 8u]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, c);
    pk.put(1u, c + 3u, 430u + c * 13u);
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += pk.read_at(i + c, i);
        pk.advance();
    }
    o[0] = sum;
    pk.set_base(c + 4u);
    o[1] = pk.peek() + pk.mode_now() * 31u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, c);
    for (uint i = 0u; i < 4u; i++) { pk.put(i + c, c + 1u, 200u + i * 40u + c); }
    o[0] = pk.sum_row(c + 1u);
    pk.choose(c + 2u);
    o[1] = pk.sum_row(2u) + pk.width_of() * 10u + b[c + 1u];
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, 1u, 0u);
    for (uint i = 0u; i < 6u; i++) { pk.put(i, c, 100u * i + 25u + c); }
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) { sum += pk.read_at(i + c * 8u); }
    o[0] = sum;
    pk.choose(0u);
    o[1] = pk.read_at(c * 8u + 2u) + pk.read_at(c * 8u + 5u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, 0u, c + 1u);
    pk.put(2u, c, 760u + c * 5u);
    uint v = pk.read_at(c, 1u);
    pk.choose(v / 100u);
    o[0] = pk.read_at(2u, c) + v;
    pk.choose((v % 4u) + 1u);
    o[1] = pk.read_at(c + 3u, 2u) + pk.mode_now() * 60u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, c);
    pk.put(1u, 1u, 111u + c);
    pk.put(2u, 2u, 222u + c);
    uint sum = 0u;
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            pk.choose(x + y + c);
            sum += pk.read_at(x, y);
        }
    }
    o[0] = sum;
    pk.choose(c);
    o[1] = pk.sum_diag() + uint(a[c + 12u]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, 2u);
    pk.put(5u, c, 550u + c * 9u);
    o[0] = pk.read_at(c * 4u + 5u) + pk.read_at(13u + c);
    pk.advance();
    pk.advance();
    o[1] = pk.read_at(c * 4u + 5u) + pk.peek();
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, 3u, c);
    o[0] = pk.read_at(1u, 2u) + pk.peek();
    pk.set_base(c + 1u);
    o[1] = pk.read_at(1u, 2u) * 10u;
    pk.choose(2u);
    o[1] += pk.read_at(c, 3u);
    pk.choose(0u);
    o[1] += pk.read_at(c, 3u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Seed sd = {c + 1u, 2u, c};
    Picker pk(t0, t1, t2, t3, sd);
    pk.put(sd.x, sd.y, 680u + c * 6u);
    o[0] = pk.read_at(sd.x, sd.y) + b[c + 3u];
    pk.choose(sd.mode + 1u);
    o[1] = pk.peek() + pk.read_at(sd.y, sd.x);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, 1u, c);
    uint sum = 0u;
    uint sum2 = 0u;
    for (uint i = 0u; i < 5u; i++) {
        pk.put(i + c, 3u, 300u + i * 30u + c);
        pk.choose(1u);
        sum += pk.read_at(i + c, 3u);
        pk.choose(0u);
        sum2 += pk.read_at(i + c, 3u);
    }
    o[0] = sum;
    o[1] = sum2 + pk.mode_now();
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, c + 1u);
    pk.put(7u, 7u, 777u + c);
    pk.put(6u, 7u, 666u + c);
    o[0] = pk.read_at(pk.width_of() - 1u, pk.height_of() - 1u);
    pk.choose(c + 1u);
    o[1] = pk.read_at(pk.width_of() - 2u, pk.height_of() - 1u) + pk.width_of() * 10u + pk.height_of();
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Picker pk(t0, t1, t2, t3, c, 0u);
    pk.put(2u, 2u, 888u + c);
    uint sum = 0u;
    uint i = 0u;
    while (i < 5u) {
        pk.choose(uint(a[i + c]) & 3u);
        pk.set_base(i + c);
        sum += pk.read_at(uint(a[i + c]) & 7u, i + c);
        sum += pk.peek();
        i++;
    }
    o[0] = sum;
    pk.choose(c);
    pk.set_base(c);
    o[1] = pk.sum_diag() + pk.sum_row(c) + b[c];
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

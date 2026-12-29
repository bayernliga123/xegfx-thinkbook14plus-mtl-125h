// txq4tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{25292u,3348u},{21802u,2648u},{23112u,2748u},{24422u,2848u}}},
{"q02",{{7734u,9220u},{3866u,8215u},{5224u,10826u},{2366u,9817u}}},
{"q03",{{13566u,724u},{13073u,1624u},{12580u,2524u},{12087u,3424u}}},
{"q04",{{27084u,1707u},{36685u,2507u},{27086u,3307u},{36687u,4107u}}},
{"q05",{{43023u,21493u},{65023u,32493u},{61423u,30693u},{78623u,39293u}}},
{"q06",{{22652u,23599u},{33967u,32792u},{22854u,23645u},{28862u,30145u}}},
{"q07",{{6433u,4000u},{6834u,4001u},{11141u,5002u},{8472u,3003u}}},
{"q08",{{11013u,238u},{12462u,238u},{13911u,238u},{15360u,238u}}},
{"q09",{{2351398559u,2507u},{2631151975u,2707u},{3117343791u,2907u},{3606761207u,3107u}}},
{"q10",{{23058u,3606u},{26187u,1417u},{49316u,3052u},{43645u,2239u}}},
{"q11",{{13681u,8486u},{82569u,44220u},{259021u,130532u},{490625u,247616u}}},
{"q12",{{105368u,1607u},{101368u,1707u},{98168u,1807u},{100568u,1907u}}},
{"q13",{{1708u,3524u},{5501u,4524u},{8750u,4724u},{11999u,5724u}}},
{"q14",{{476881184u,2535u},{726152752u,4091u},{3784092944u,3599u},{880050144u,8963u}}},
{"q15",{{18549u,3507000u},{34449u,6007000u},{19949u,2107000u},{24649u,4607000u}}},
{"q16",{{16558u,4317u},{16660u,4517u},{17562u,4717u},{16564u,4117u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = c * 10u + 1u;
    uint last = 0u;
    for (uint r = 0u; r < 6u; r++) {
        uint x = (r * 3u + c) & 7u;
        uint y = (r * 5u + 1u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v * (r + 1u);
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc + v, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last + uint(a[3]) + b[1];
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 7u;
    uint last = 0u;
    for (uint r = 0u; r < 5u + c; r++) {
        uint x = (((r + 1u) >> 1) * 2u + c * 3u) & 7u;
        uint y = (((r + 1u) >> 1) + 2u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc ^= v + r * 17u;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(v + 1000u + r, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last * 2u + c;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = uint(a[c]);
    uint last = 0u;
    for (uint r = 0u; r < 8u; r++) {
        uint x = uint(a[r * 4u + c]) & 7u;
        uint y = uint(a[r * 7u + 2u]) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + r;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc, 0u, 0u, 0u), uint2((x + 3u) & 7u, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last + b[c];
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 100u + c;
    uint last = 0u;
    for (uint r = 0u; r < 6u; r++) {
        uint x = (r * 3u + 1u) & 7u;
        uint y = (c + r * 2u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        uint w = use1 ? t1.read(uint2((x + 1u) & 7u, y)).x : cur0.read(uint2((x + 1u) & 7u, y)).x;
        acc += v + 2u * w;
        last = w;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(v + w + 50u, 0u, 0u, 0u), uint2(x, y));
            t1.write(uint4(w + 9u, 0u, 0u, 0u), uint2((x + 1u) & 7u, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 0u;
    uint last = 0u;
    for (uint r = 0u; r < 7u; r++) {
        uint x = (((r + 1u) >> 1) + c * 2u) & 7u;
        uint y = (((r + 1u) >> 1) * 3u + c) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + (use1 ? t1.get_width() : cur0.get_width()) + (use1 ? t1.get_height() : cur0.get_height()) * r;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc + 3u, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last + (use1 ? t1.get_width() : cur0.get_width());
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = b[5] + c;
    uint last = 0u;
    for (uint r = 0u; r < 8u; r++) {
        uint x = (r * 5u + c) & 7u;
        uint y = (r * 3u + 4u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(v * 2u + 1u, 0u, 0u, 0u), uint2(x, y));
            t1.write(uint4(v + 700u, 0u, 0u, 0u), uint2(y, x));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last ^ acc;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 3u;
    uint big = 0u;
    for (uint r = 0u; r < 6u + c; r++) {
        uint x = (r * 4u + c + 1u) & 7u;
        uint y = (r * 6u + 2u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        if (v > 500u) {
            acc += v;
            big += 1u;
        } else {
            acc += v * 3u + 1u;
        }
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc + big * 100u, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = big * 1000u + c;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = b[c];
    uint last = 0u;
    for (uint r = 0u; r < 7u; r++) {
        uint x = (b[r] + c) & 7u;
        uint y = (b[r + 8u] >> 3) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + uint(a[r + c]);
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc ^ 0x5a5au, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last + uint(s[0]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 0x1234u + c;
    uint last = 0u;
    for (uint r = 0u; r < 8u; r++) {
        uint x = (r * 7u + c * 2u) & 7u;
        uint y = (r * 2u + 5u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc = ((acc << 3) | (acc >> 29)) + v;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc & 0xffffu, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = c + 2u;
    for (uint r = 0u; r < 6u; r++) {
        uint x = (r * 3u + 2u + c) & 7u;
        uint y = (r * 5u + c) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v * (c + 2u);
        s[r] = uchar(acc);
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc + uint(a[r]), 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += uint(s[i]) * (i + 1u);
    }
    o[0] = acc;
    o[1] = sum;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 11u;
    uint last = 0u;
    uint r = 0u;
    while (r < 5u + c * 2u) {
        uint x = (((r + 1u) >> 1) * 6u + 3u) & 7u;
        uint y = (((r + 1u) >> 1) + c * 2u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + r * r;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(v + acc, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
        r += 1u;
    }
    o[0] = acc;
    o[1] = last + r * 100u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 0u;
    uint last = 0u;
    for (uint r = 0u; r < 8u; r++) {
        uint x = (7u - r + c) & 7u;
        uint y = (7u - ((r * 3u) & 7u)) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v * (8u - r);
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(9000u - v + c, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = uint(a[10u + c]);
    uint last = 0u;
    for (uint r = 0u; r < 6u; r++) {
        uint x = (c * 2u + r) & 7u;
        uint y = c & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + uint(a[r * 9u + c]);
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(uint(a[r * 5u]) * 10u + v, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last + b[3];
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 5381u + c;
    uint last = 0u;
    for (uint r = 0u; r < 9u; r++) {
        uint x = (((r + 1u) >> 1) * 3u + c * 5u) & 7u;
        uint y = (((r + 1u) >> 1) * 7u + 1u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc = acc * 33u ^ v;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc % 10000u, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = 0u;
    uint prev = 0u;
    uint last = 0u;
    for (uint r = 0u; r < 7u; r++) {
        uint x = (r * 2u + 1u + c) & 7u;
        uint y = (r * 4u + c * 3u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + prev;
        prev = last;
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(prev + v + 44u, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = prev * 1000u + last;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> cur0 = t0;
    bool use1 = false;
    uint acc = t3.read(uint2(c & 3u, 1u), c % 3u).x + uint(t2.read(uint2(c & 3u, 2u)).z);
    uint last = 0u;
    for (uint r = 0u; r < 6u; r++) {
        uint x = (r * 5u + c * 2u + 2u) & 7u;
        uint y = (r * 3u + 6u) & 7u;
        uint v = use1 ? t1.read(uint2(x, y)).x : cur0.read(uint2(x, y)).x;
        acc += v + t3.get_array_size();
        last = v;
        if ((r & 1u) == 0u) {
            cur0 = t0;
            use1 = false;
        } else {
            t1.write(uint4(acc + 123u, 0u, 0u, 0u), uint2(x, y));
            use1 = true;
        }
    }
    o[0] = acc;
    o[1] = last + uint(a[1]);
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

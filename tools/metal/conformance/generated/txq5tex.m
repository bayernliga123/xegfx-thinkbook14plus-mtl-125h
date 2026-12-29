// txq5tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2595u,7652u},{3595u,10862u},{4595u,14072u},{5595u,17282u}}},
{"q02",{{2782u,1464u},{7782u,4274u},{12782u,7084u},{3382u,1814u}}},
{"q03",{{5772u,28753u},{1073u,5067u},{2774u,13629u},{4475u,22191u}}},
{"q04",{{4428u,944u},{8028u,1878u},{11628u,2812u},{15228u,3746u}}},
{"q05",{{5151u,35082u},{851u,5041u},{2151u,14104u},{3451u,23167u}}},
{"q06",{{6149u,2214u},{9449u,3456u},{10349u,3570u},{13649u,4812u}}},
{"q07",{{3115u,25431u},{5615u,53016u},{2515u,18825u},{5815u,55218u}}},
{"q08",{{5458u,984u},{11458u,2079u},{17458u,3174u},{23458u,4269u}}},
{"q09",{{1415u,15723u},{2515u,30047u},{2815u,33915u},{3915u,48239u}}},
{"q10",{{22480u,3133u},{4080u,735u},{36880u,5113u},{18480u,2715u}}},
{"q11",{{4432u,69847u},{1027u,12034u},{3230u,49445u},{5433u,86856u}}},
{"q12",{{8403u,1036u},{30903u,3766u},{53403u,6496u},{18303u,2354u}}},
{"q13",{{2951u,49577u},{651u,5867u},{4751u,83813u},{2451u,40103u}}},
{"q14",{{1134u,187u},{11134u,1376u},{21134u,2565u},{31134u,3754u}}},
{"q15",{{3723u,80765u},{2023u,41622u},{323u,2479u},{5023u,110640u}}},
{"q16",{{11212u,1074u},{35212u,3504u},{49612u,4566u},{73612u,6996u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Dim { uint w; uint h; };
struct Res { uint w; uint h; uint v; uint q; };
texture2d<uint> p01(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 0:
            return u;
        case 1:
        case 2:
            return v;
        case 3:
        case 4:
            return t0;
        default:
            return t0;
    }
}
texture2d<uint> p02(texture2d<uint> t0, texture2d<uint> u, uint sel) {
    switch (sel) {
        case 1:
        case 2:
            return u;
        case 3:
            return t0;
        case 4:
        case 5:
            return u;
        default:
            return t0;
    }
}
texture2d<uint> p03(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, texture2d<uint> w, uint sel) {
    switch (sel) {
        case 0:
        case 2:
            return w;
        case 3:
        case 5:
            return u;
        case 6:
            return v;
        default:
            return t0;
    }
}
texture2d<uint> p04(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 2:
            return v;
        case 3:
        case 4:
            return t0;
        case 6:
        case 7:
            return u;
        default:
            return t0;
    }
}
texture2d<uint> p05(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 0:
        case 1:
            return u;
        case 3:
            return t0;
        case 4:
        case 6:
            return v;
        default:
            return t0;
    }
}
texture2d<uint> p06(texture2d<uint> t0, texture2d<uint> u, uint sel) {
    switch (sel) {
        case 3:
        case 4:
            return t0;
        case 5:
        case 6:
            return u;
        case 7:
            return t0;
        default:
            return t0;
    }
}
texture2d<uint> p07(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, texture2d<uint> w, uint sel) {
    switch (sel) {
        case 1:
            return v;
        case 3:
        case 4:
            return w;
        case 5:
        case 7:
            return t0;
        default:
            return t0;
    }
}
texture2d<uint> p08(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 0:
        case 3:
            return v;
        case 4:
        case 5:
            return u;
        case 6:
            return t0;
        default:
            return t0;
    }
}
texture2d<uint> p09(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 4:
            return u;
        case 5:
        case 6:
            return v;
        case 7:
        case 8:
            return t0;
        default:
            return t0;
    }
}
texture2d<uint> p10(texture2d<uint> t0, texture2d<uint> u, uint sel) {
    switch (sel) {
        case 0:
        case 2:
            return u;
        case 4:
            return u;
        case 6:
        case 8:
            return t0;
        default:
            return t0;
    }
}
texture2d<uint> p11(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, texture2d<uint> w, uint sel) {
    switch (sel) {
        case 5:
        case 6:
            return u;
        case 7:
        case 8:
            return w;
        case 9:
            return v;
        default:
            return t0;
    }
}
texture2d<uint> p12(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 1:
            return t0;
        case 2:
        case 4:
            return v;
        case 7:
        case 8:
            return u;
        default:
            return t0;
    }
}
texture2d<uint> p13(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 6:
        case 7:
            return v;
        case 8:
            return t0;
        case 9:
        case 10:
            return u;
        default:
            return t0;
    }
}
texture2d<uint> p14(texture2d<uint> t0, texture2d<uint> u, uint sel) {
    switch (sel) {
        case 2:
        case 4:
            return u;
        case 5:
        case 7:
            return t0;
        case 9:
            return u;
        default:
            return t0;
    }
}
texture2d<uint> p15(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, texture2d<uint> w, uint sel) {
    switch (sel) {
        case 0:
            return w;
        case 4:
        case 5:
            return t0;
        case 8:
        case 9:
            return u;
        default:
            return t0;
    }
}
texture2d<uint> p16(texture2d<uint> t0, texture2d<uint> u, texture2d<uint> v, uint sel) {
    switch (sel) {
        case 3:
        case 5:
            return u;
        case 6:
        case 9:
            return v;
        case 10:
            return t0;
        default:
            return t0;
    }
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p01(t0, t0, t0, (c));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c * 2u + 1u) % w;
    uint y = (c + 3u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + w * 10u + h;
    o[1] = tx.x * 3u + x * 100u + y * 10u + e.q;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p02(t0, t0, (c + 1u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c + 5u) % w;
    uint y = (c * 3u + 1u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 2u + w + h * 20u;
    o[1] = tx.x + x * 10u + y * 100u + e.q * 7u;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p03(t0, t0, t0, t0, (c * 2u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (uint(a[10]) + c) % w;
    uint y = (uint(a[20]) + c * 2u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + w * h + x;
    o[1] = tx.x * 5u + y * 31u + e.q;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p04(t0, t0, t0, (c + 2u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (b[3] + c) % w;
    uint y = (b[4] + c) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 4u + w * 100u;
    o[1] = tx.x + (x + y) * 17u + e.q * 3u;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p05(t0, t0, t0, (c ^ 1u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c * 5u + 2u) % w;
    uint y = (c * 2u + 6u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + w * 7u + h * 11u;
    o[1] = tx.x * 7u + x * 13u + y + e.q;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p06(t0, t0, (c + 3u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (uint(a[7]) + c * 3u) % w;
    uint y = (uint(a[9]) + c) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 3u + w * h * 2u;
    o[1] = tx.x + x * 41u + y * 19u + e.q * 5u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p07(t0, t0, t0, t0, (c * 3u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c + 7u) % w;
    uint y = (c * 4u + 2u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + w * 100u + h;
    o[1] = tx.x * 11u + x + y * 23u + e.q;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p08(t0, t0, t0, ((c + 1u) * 2u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (b[9] + c * 2u) % w;
    uint y = (b[10] + c) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 6u + w + h;
    o[1] = tx.x + x * 29u + y * 37u + e.q * 11u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p09(t0, t0, t0, (c + 4u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c * 3u + 4u) % w;
    uint y = (c + 1u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + (w + h) * 13u;
    o[1] = tx.x * 13u + x * 7u + y * 3u + e.q;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p10(t0, t0, (c * 2u + 1u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (uint(a[31]) + c) % w;
    uint y = (uint(a[32]) + c * 5u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 8u + w * 3u;
    o[1] = tx.x + x * 43u + y * 47u + e.q * 13u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p11(t0, t0, t0, t0, (c + 5u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c * 6u + 1u) % w;
    uint y = (c * 3u + 5u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + w * h * 5u + y;
    o[1] = tx.x * 17u + x * 2u + y * 5u + e.q;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p12(t0, t0, t0, ((c ^ 3u) + 1u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (b[15] + c) % w;
    uint y = (b[16] + c * 3u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 9u + h * 30u;
    o[1] = tx.x + x * 53u + y * 59u + e.q * 17u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p13(t0, t0, t0, (c + 6u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c + 2u) % w;
    uint y = (c * 5u + 3u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + w * 21u + h * 22u;
    o[1] = tx.x * 19u + x * 11u + y * 7u + e.q;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p14(t0, t0, (c * 3u + 2u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (uint(a[50]) + c * 2u) % w;
    uint y = (uint(a[51]) + c) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 10u + w * h;
    o[1] = tx.x + x * 61u + y * 67u + e.q * 19u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p15(t0, t0, t0, t0, (c * 4u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (c * 7u + 3u) % w;
    uint y = (c * 6u + 4u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v + (w * w + h) * 3u;
    o[1] = tx.x * 23u + x * 17u + y * 13u + e.q;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    texture2d<uint> r = p16(t0, t0, t0, (c + 7u));
    Dim d;
    d.w = r.get_width();
    d.h = r.get_height();
    uint w = d.w;
    uint h = d.h;
    uint x = (b[21] + c * 4u) % w;
    uint y = (b[22] + c * 2u) % h;
    uint4 tx = r.read(uint2(x, y));
    Res e;
    e.w = w; e.h = h; e.v = tx.x; e.q = tx.w;
    o[0] = e.v * 12u + w * 40u + h;
    o[1] = tx.x + x * 71u + y * 73u + e.q * 23u;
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

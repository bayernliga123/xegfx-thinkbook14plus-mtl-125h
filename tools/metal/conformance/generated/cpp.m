// cpp: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{90u,443u},{1097u,460u},{2104u,477u},{3111u,494u}}},
{"q02",{{44u,546u},{2044u,560u},{4044u,574u},{6044u,588u}}},
{"q03",{{2130u,17u},{2200u,1017u},{2270u,2017u},{2340u,3017u}}},
{"q04",{{156u,93u},{370u,200u},{584u,307u},{798u,414u}}},
{"q05",{{1034u,3017u},{6051u,4017u},{14068u,5017u},{25085u,6017u}}},
{"q06",{{173u,19u},{180u,1020u},{187u,2021u},{194u,3022u}}},
{"q07",{{113u,230u},{135u,200u},{157u,170u},{179u,140u}}},
{"q08",{{154u,110u},{172u,221u},{190u,332u},{208u,443u}}},
{"q09",{{1582780489u,870u},{1700681552u,940u},{1818582615u,1010u},{1936483678u,1080u}}},
{"q10",{{171000u,4294967291u},{181100u,4294967290u},{191200u,4294967289u},{201300u,4294967288u}}},
{"q11",{{2723u,158u},{2870u,165u},{3017u,172u},{3164u,179u}}},
{"q12",{{137u,313u},{1137u,440u},{2137u,567u},{3137u,694u}}},
{"q13",{{95u,168u},{143u,223u},{186u,273u},{235u,329u}}},
{"q14",{{17u,23u},{1017u,1023u},{2017u,2023u},{3017u,3023u}}},
{"q15",{{174u,320u},{202u,362u},{230u,404u},{258u,446u}}},
{"q16",{{172u,177u},{197u,185u},{222u,193u},{247u,201u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

template <typename T>
static T add_pair(T x, T y) { return T(x + y); }

template <typename T>
struct Box {
    T v;
    T twice() const { return T(v + v); }
};

static void swap_u(thread uint &x, thread uint &y) {
    uint t = x;
    x = y;
    y = t;
}

struct Trio { uint x; uint y; uint z; };

static Trio make_trio(uint v) {
    Trio t;
    t.x = v;
    t.y = v + 10u;
    t.z = v + 20u;
    return t;
}

static void sum_device(device uint *p, uint n, thread uint &out) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += p[i];
    out = sum;
}

struct Pair {
    uint x;
    uint y;
    Pair(uint x_, uint y_) : x(x_), y(y_) {}
    Pair operator+(Pair other) const { return Pair(x + other.x, y + other.y); }
};

enum class Mode : uint { A = 0u, B = 1u, C = 2u, D = 3u };

union U { uint u; uchar4 v; };

struct Bits { uint a : 5; uint b : 11; int c : 16; };

static uint sum_array(array<uint, 6> arr) {
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) sum += arr[i] * (i + 1u);
    return sum;
}

template <uint N>
struct Factorial { static constexpr constant uint value = N * Factorial<N - 1u>::value; };

template <>
struct Factorial<0u> { static constexpr constant uint value = 1u; };

static uint first_over(uint limit) {
    for (uint i = 0u; i < 10u; i++) {
        uint v = i * i + 3u;
        if (v > limit) return v;
    }
    return 999u;
}

static void write_at(thread uint *p, uint v) {
    p[0] = v;
    p[1] = v + 5u;
}

struct Inner { uint x; uint y; };
struct Outer { Inner in; uint z; };

static Outer make_outer(uint v) {
    Outer r;
    r.in.x = v;
    r.in.y = v + 2u;
    r.z = v + 4u;
    return r;
}

static uint pick(uint x, uint y = 7u) { return x + y; }
static int pick(int x) { return x - 3; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = add_pair<uint>(b[c], uint(a[10u + c]));
    o[1] = uint(add_pair<ushort>(ushort(a[20u + c]), ushort(300u + c * 10u)));
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Box<uint> bx;
    bx.v = b[c] + 5u;
    Box<ushort> by;
    by.v = ushort(200u + uint(a[10u + c]));
    o[0] = bx.twice();
    o[1] = uint(by.twice());
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[c];
    uint y = uint(a[30u + c]) * 10u;
    swap_u(x, y);
    o[0] = x;
    o[1] = y;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Trio t = make_trio(uint(a[10u + c]) + c * 100u);
    o[0] = t.x + t.y;
    o[1] = t.z;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *p = (device uint *)s;
    for (uint i = 0u; i < 8u; i++) p[i] = b[c + i];
    uint total = 0u;
    sum_device(p, 2u + c, total);
    o[0] = total;
    o[1] = p[3];
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p(uint(a[10u + c]), c + 2u);
    Pair q(100u, b[c]);
    Pair r = p + q;
    o[0] = r.x;
    o[1] = r.y;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constexpr const uint tab[8] = {10u, 25u, 40u, 55u, 70u, 85u, 100u, 115u};
    o[0] = tab[2u + c] + uint(a[10u + c]);
    o[1] = tab[7u - c] * 2u;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0u;
    switch (Mode(c)) {
        case Mode::A: x = 11u; break;
        case Mode::B: x = 22u; break;
        case Mode::C: x = 33u; break;
        case Mode::D: x = 44u; break;
    }
    o[0] = x + uint(a[20u + c]);
    o[1] = x * 10u + c;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    U u;
    u.u = uint(a[10u + c]) | (uint(a[11u + c]) << 8) |
          (uint(a[12u + c]) << 16) | (uint(a[13u + c]) << 24);
    o[0] = u.u;
    uchar4 bytes = as_type<uchar4>(u.u);
    o[1] = uint(bytes.x) + uint(bytes.y) * 2u + uint(bytes.z) * 3u + uint(bytes.w) * 4u;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Bits bf;
    bf.a = 17u + c;
    bf.b = 1000u + c * 100u;
    bf.c = -5 - int(c);
    o[0] = bf.a * 10000u + bf.b;
    o[1] = uint(bf.c);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    array<uint, 6> arr;
    for (uint i = 0u; i < 6u; i++) arr[i] = uint(a[10u + c + i]) + i * 10u;
    o[0] = sum_array(arr);
    o[1] = arr[5];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = Factorial<5u>::value + b[c];
    o[1] = Factorial<5u>::value * (c + 2u) + uint(a[10u + c]);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint total = 0u;
    for (uint j = 0u; j < 3u; j++) total += first_over(20u + c * 15u + j * 5u);
    o[0] = total;
    o[1] = total + uint(a[10u + c]);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[8];
    for (uint i = 0u; i < 8u; i++) arr[i] = i + 1u;
    write_at(arr + 2u + c, b[c]);
    o[0] = arr[2u + c];
    o[1] = arr[3u + c] + arr[0];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[6];
    for (uint i = 0u; i < 6u; i++) arr[i] = uint(a[10u + c + i]) * 2u;
    const thread uint &r = arr[2u + c];
    o[0] = r;
    o[1] = r + arr[0];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer t = make_outer(uint(a[10u + c]));
    t.in.x += pick(c * 10u);
    t.in.y += uint(pick(int(c) + 20));
    t.z += pick(100u, c);
    o[0] = t.in.x + t.in.y;
    o[1] = t.z;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

// cpp3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{40u,74u},{47u,1074u},{54u,2074u},{61u,3074u}}},
{"q02",{{30u,83u},{31u,93u},{32u,103u},{33u,113u}}},
{"q03",{{285u,59u},{295u,60u},{305u,61u},{315u,62u}}},
{"q04",{{127u,38u},{234u,1038u},{138u,2038u},{100u,3038u}}},
{"q05",{{110u,4466u},{112u,4666u},{114u,4866u},{116u,5066u}}},
{"q06",{{43124u,17905u},{43124u,17906u},{43124u,17907u},{43124u,17908u}}},
{"q07",{{66u,1000u},{68u,1001u},{70u,1002u},{72u,1003u}}},
{"q08",{{36u,2211u},{43u,2212u},{50u,2213u},{57u,2214u}}},
{"q09",{{55u,80u},{58u,84u},{61u,88u},{64u,92u}}},
{"q11",{{514u,521u},{521u,522u},{528u,523u},{535u,524u}}},
{"q12",{{1017u,59u},{2017u,59u},{225u,1059u},{235u,1059u}}},
{"q13",{{60017u,224u},{61017u,231u},{62017u,238u},{63017u,245u}}},
{"q14",{{381u,1008u},{382u,1108u},{383u,1208u},{384u,1308u}}},
{"q16",{{160u,4200u},{1167u,4201u},{2174u,4202u},{3181u,4203u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

template<uint N>
struct ValueBox {
    static constant constexpr uint value = N * 10u + 7u;
};

uint vsum() { return 0u; }
template<typename T, typename... Rest>
uint vsum(T first, Rest... rest) { return uint(first) + vsum(rest...); }

constexpr uint arr_size(uint n) { return n * 3u + 1u; }

enum class Mode : uint { Add = 0, Mul = 1, Xor = 2, Sub = 3 };

struct Mat2 {
    uint m00, m01, m10, m11;
    Mat2 operator+(Mat2 r) {
        return Mat2{m00 + r.m00, m01 + r.m01, m10 + r.m10, m11 + r.m11};
    }
    Mat2 operator*(uint k) {
        return Mat2{m00 * k, m01 * k, m10 * k, m11 * k};
    }
};

struct Desc {
    bool operator()(uint x, uint y) { return x > y; }
};
template<typename Cmp>
void sort_values(thread uint *v, uint n, Cmp cmp) {
    for (uint i = 0u; i < n; i++)
        for (uint j = 0u; j + 1u < n - i; j++)
            if (cmp(v[j + 1u], v[j])) {
                uint t = v[j]; v[j] = v[j + 1u]; v[j + 1u] = t;
            }
}

template<typename T>
struct Pick { enum : uint { value = 11u }; };
template<typename T>
struct Pick<thread T*> { enum : uint { value = 22u }; };

struct Counter {
    uint start = 40u;
    uint step = 3u;
    uint n;
    Counter(uint count) : n(count) {}
    Counter(uint count, uint s) : step(s), n(count) {}
    uint total() { return start + step * n; }
};

struct Shape {
    uint base;
    uint doubled() { return base * 2u; }
};


namespace cfg {
    constant uint kBase = 500u;
    constant uint kStep = 7u;
    uint scale(uint x) { return x * kStep + kBase; }
}

union Payload {
    uint u;
    float f;
};
struct Variant {
    uint tag;
    Payload p;
};

template<uint N>
bool in_range(uint i) { return i < N; }

uint bump_sum8(thread array<uint, 8> &v, uint d) {
    v[7] += d;
    uint sum = 0u;
    for (uint i = 0u; i < uint(v.size()); i++) sum += v[i];
    return sum;
}




kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = ValueBox<3>::value + uint(a[c]);
    o[1] = ValueBox<5>::value + b[c];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = vsum(a[0], a[1], b[0], c);
    o[1] = vsum(1u, 2u, 3u, 4u, a[10], c * 10u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[arr_size(3u)];
    uint sum = 0u;
    for (uint i = 0u; i < arr_size(3u); i++) { v[i] = i * i + c; sum += v[i]; }
    o[0] = sum;
    o[1] = v[arr_size(2u)] + uint(sizeof(v) / sizeof(v[0]));
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Mode mode = Mode(c);
    uint x = 100u + uint(a[2]);
    uint r = 0u;
    switch (mode) {
        case Mode::Add: r = x + 10u; break;
        case Mode::Mul: r = x * 2u; break;
        case Mode::Xor: r = x ^ 255u; break;
        case Mode::Sub: r = x - 17u; break;
    }
    o[0] = r;
    o[1] = uint(mode) * 1000u + uint(a[5]);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Mat2 x{1u, 2u, 3u, 4u};
    Mat2 y{10u, 20u + c, 30u, 40u + c};
    Mat2 d = (x + y) * 2u;
    o[0] = d.m00 + d.m11;
    o[1] = d.m01 * 100u + d.m10;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[6] = {uint(a[3]), b[2] - 2000u, 5u + c, 40u, 9u, 31u};
    sort_values(v, 6u, Desc());
    o[0] = v[0] * 1000u + v[1] * 100u + v[2];
    o[1] = v[3] * 1000u + v[4] * 100u + v[5];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint base = 10u + c;
    uint acc = uint(a[4]);
    auto add = [base, &acc](uint x) { acc += base + x; };
    base = 1000u;
    add(uint(a[1]));
    add(5u);
    o[0] = acc;
    o[1] = base + c;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = Pick<uint>::value + Pick<thread uint*>::value + uint(a[c]);
    o[1] = Pick<thread float*>::value * 100u + Pick<int>::value + c;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Counter x(5u + c);
    Counter y(4u, 10u + c);
    o[0] = x.total();
    o[1] = y.total();
}



kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = cfg::scale(c + 2u);
    o[1] = cfg::scale(uint(a[0])) + c;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Variant v;
    if (c < 2u) {
        v.tag = 0u;
        v.p.u = b[c + 1u];
    } else {
        v.tag = 1u;
        v.p.f = float(20u + c) + 0.5f;
    }
    o[0] = v.tag == 0u ? v.p.u : uint(v.p.f * 10.0f);
    o[1] = v.tag * 1000u + uint(a[8]);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = in_range<64>(60u + c) ? b[60u + c] : 0u;
    o[1] = (in_range<256>(250u + c) ? uint(a[250u + c]) : 0u)
         + (in_range<64>(64u + c) ? 1000u : 7u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    array<uint, 8> v;
    v[0] = uint(a[0]); v[1] = uint(a[1]); v[2] = uint(a[2]); v[3] = uint(a[3]);
    v[4] = b[0]; v[5] = 100u; v[6] = 200u; v[7] = c;
    o[0] = bump_sum8(v, 10u);
    o[1] = v[7] * 100u + uint(v.size());
}



kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    using Big = metal::conditional_t<sizeof(uint) == 4, uint, ushort>;
    using Small = metal::conditional_t<sizeof(uint) == 2, uint, ushort>;
    Big x = Big(b[c]);
    Small y = Small(a[20u + c]);
    o[0] = uint(x) + uint(y);
    o[1] = uint(sizeof(Big)) * 1000u + uint(sizeof(Small)) * 100u + c;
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

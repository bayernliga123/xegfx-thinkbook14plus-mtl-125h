// ptrfn: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{33051u,550u},{36051u,552u},{39051u,554u},{42051u,556u}}},
{"q02",{{20230u,20656u},{21237u,21677u},{22244u,22698u},{23251u,23719u}}},
{"q03",{{40017u,8017u},{39017u,8017u},{38017u,9017u},{37017u,11017u}}},
{"q04",{{61034u,153051u},{63034u,147051u},{65034u,141051u},{67034u,135051u}}},
{"q05",{{26074u,70190u},{30074u,80190u},{34074u,90190u},{38074u,100190u}}},
{"q06",{{12017u,13044u},{13017u,14051u},{14017u,15058u},{15017u,16065u}}},
{"q07",{{10u,45017u},{13u,43017u},{16u,41017u},{19u,39017u}}},
{"q08",{{30517u,3090u},{29518u,4097u},{28519u,5104u},{27520u,6111u}}},
{"q09",{{20117u,34017u},{22127u,34037u},{24137u,34057u},{26147u,34077u}}},
{"q10",{{52068u,126051u},{56068u,123051u},{60068u,120051u},{64068u,117051u}}},
{"q11",{{78051u,26068u},{81051u,26072u},{84051u,26076u},{87051u,26080u}}},
{"q12",{{89034u,500u},{91034u,550u},{93034u,600u},{95034u,650u}}},
{"q13",{{48194u,48480u},{51201u,51501u},{54208u,54522u},{57215u,57543u}}},
{"q14",{{806u,400u},{62u,422u},{342u,444u},{622u,466u}}},
{"q15",{{38068u,30017u},{46068u,35017u},{54068u,40017u},{62068u,45017u}}},
{"q16",{{126368u,348436u},{126371u,344439u},{126374u,340442u},{126377u,336445u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };
struct Holder { uint head; uint v[4]; };

__attribute__((noinline)) static uint sum_dev(device const uint *p, uint n) {
    uint total = 0u;
    for (uint i = 0u; i < n; i++) total += p[i];
    return total;
}

__attribute__((noinline)) static void two_results(thread uint *out, uint x, uint y) {
    out[0] = x + y;
    out[1] = x + 3u * y;
}

__attribute__((noinline)) static device const uint &larger_ref(device const uint *p, uint i, uint j) {
    if (p[i] >= p[j]) return p[i];
    return p[j];
}

__attribute__((noinline)) static uint sum_shifted(device const uint *p, uint off, uint n) {
    return sum_dev(p + off, n);
}

__attribute__((noinline)) static uint elem_plus(device const uint *p, uint add) {
    return p[0] + add;
}

__attribute__((noinline)) static void store_le(device uchar *p, uint v) {
    p[0] = uchar(v & 255u);
    p[1] = uchar((v >> 8u) & 255u);
    p[2] = uchar((v >> 16u) & 255u);
    p[3] = uchar((v >> 24u) & 255u);
}

__attribute__((noinline)) static uint load_le(device const uchar *p) {
    return uint(p[0]) | (uint(p[1]) << 8u) | (uint(p[2]) << 16u) | (uint(p[3]) << 24u);
}

__attribute__((noinline)) static uint first_at_least(device const uint *p, uint n, uint threshold) {
    for (uint i = 0u; i < n; i++) {
        if (p[i] >= threshold) return i;
    }
    return n;
}

__attribute__((noinline)) static void swap_pair(thread Pair *p, thread Pair *q) {
    Pair t = *p;
    *p = *q;
    *q = t;
}

__attribute__((noinline)) static uint holder_at(thread Holder *h, uint idx) {
    return h->head + h->v[idx];
}

__attribute__((noinline)) static uint holder_at_dev(device const Holder *h, uint idx) {
    return h->head + h->v[idx];
}

__attribute__((noinline)) static uint stack_walk(device const uint *p, uint start, uint depth) {
    uint stack[8];
    uint sp = 0u;
    uint idx = start;
    for (uint d = 0u; ; d++) {
        stack[sp] = idx;
        sp++;
        if (d == depth) break;
        idx += 2u;
    }
    uint total = 0u;
    while (sp > 0u) {
        sp--;
        total += p[stack[sp]];
    }
    return total;
}

template <typename P>
__attribute__((noinline)) static uint sum_any(P p, uint n) {
    uint total = 0u;
    for (uint i = 0u; i < n; i++) total += uint(p[i]);
    return total;
}

__attribute__((noinline)) static uint dev_at(device const uint *p, uint idx) {
    return p[idx];
}

__attribute__((noinline)) static uint thread_at(thread uint *p, uint idx) {
    return p[idx];
}

__attribute__((noinline)) static uint sum_bytes(device const uchar *p, uint n) {
    uint total = 0u;
    for (uint i = 0u; i < n; i++) total += uint(p[i]);
    return total;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 4u; i++) store_le(s + 4u * i, 200u + 50u * i + c);
    o[0] = sum_dev(b + 10u + c, 3u);
    o[1] = sum_dev((device const uint *)(s + 4), 2u);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint r[2];
    two_results(r, b[20u + c], uint(a[30u + c]));
    o[0] = r[0];
    o[1] = r[1];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = larger_ref(b, 15u + c, 40u - c);
    o[1] = larger_ref(b, 5u + 2u * c, 8u);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = sum_shifted(b, 30u + c, 2u);
    o[1] = sum_shifted(b, 50u - 2u * c, 3u);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 5u + c;
    uint total = 0u;
    uint weighted = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint v = elem_plus(p, i);
        total += v;
        weighted += (i + 1u) * v;
        p++;
    }
    o[0] = total;
    o[1] = weighted;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    store_le(s + 16, b[12u + c]);
    store_le(s + 20, b[13u + c] + uint(a[40u + c]));
    o[0] = load_le(s + 16);
    o[1] = load_le(s + 20);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i1 = first_at_least(b + 10, 20u, 20000u + 3000u * c);
    uint i2 = first_at_least(b + 30, 20u, 45000u - 2000u * c);
    o[0] = i1;
    o[1] = b[30u + i2];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair x = {b[3u + c], uint(a[10u + c])};
    Pair y = {b[30u - c], 500u + c};
    swap_pair(&x, &y);
    o[0] = x.x + x.y;
    o[1] = y.x + y.y;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Holder h = {100u + 10u * c, {b[20u + c], b[21u + c], b[22u + c], b[23u + c]}};
    store_le(s, 1000u + 20u * c);
    for (uint i = 0u; i < 4u; i++) store_le(s + 4u + 4u * i, b[30u + c + i]);
    o[0] = holder_at(&h, c);
    o[1] = holder_at_dev((device const Holder *)s, 3u - c);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = stack_walk(b, 10u + c, 3u);
    o[1] = stack_walk(b, 40u - c, 2u);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint t[4];
    for (uint i = 0u; i < 4u; i++) t[i] = b[5u + i] + c;
    o[0] = sum_any(b + 25u + c, 3u);
    o[1] = sum_any(t, 4u);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint t[4] = {100u + 10u * c, 200u + 20u * c, 300u + 30u * c, 400u + 40u * c};
    o[0] = dev_at(b, 44u + c) + dev_at(b, 45u + c);
    o[1] = thread_at(t, c) + thread_at(t, 3u - c);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 15u + c;
    uint total = 0u;
    for (uint i = 0u; i < 3u; i++) {
        total += elem_plus(p, 0u);
        p++;
    }
    uint r[2];
    two_results(r, total, uint(a[20u + c]));
    o[0] = r[0];
    o[1] = r[1];
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    store_le(s + 32, 0x01020304u + c);
    o[0] = sum_bytes(a + 100u + 10u * c, 4u);
    o[1] = sum_bytes(s + 32, 4u) + sum_bytes(a + 200u + c, 3u);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = sum_shifted(b, 8u + 2u * c, 4u);
    uint i = first_at_least(b, 64u, 30000u + 5000u * c);
    o[1] = larger_ref(b, i, 20u);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair x = {b[6u + c], 100u + c};
    Pair y = {b[9u + c], 200u + 2u * c};
    swap_pair(&x, &y);
    uint t[3] = {x.x, y.x, x.y + y.y};
    uint r[2];
    two_results(r, sum_any(t, 3u), sum_dev(b + 55u - c, 2u));
    o[0] = r[0];
    o[1] = r[1];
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

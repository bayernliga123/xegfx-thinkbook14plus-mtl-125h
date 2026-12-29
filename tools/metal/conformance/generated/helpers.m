// helpers: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{103u,203u},{110u,210u},{117u,217u},{124u,224u}}},
{"q02",{{2017u,1018u},{3017u,2018u},{4017u,3018u},{5017u,4018u}}},
{"q03",{{5u,77u},{15u,78u},{25u,79u},{35u,80u}}},
{"q04",{{10u,40u},{21u,31u},{32u,22u},{43u,13u}}},
{"q05",{{4u,6u},{11u,21u},{18u,36u},{25u,51u}}},
{"q06",{{8u,200u},{15u,202u},{22u,204u},{29u,206u}}},
{"q07",{{60u,3u},{67u,10u},{74u,17u},{81u,24u}}},
{"q08",{{6u,15u},{7u,16u},{8u,17u},{9u,18u}}},
{"q09",{{17u,21034u},{1034u,21034u},{3051u,21034u},{6068u,21034u}}},
{"q10",{{27u,21u},{41u,23u},{55u,25u},{69u,27u}}},
{"q11",{{5u,99u},{109u,99u},{213u,99u},{317u,99u}}},
{"q12",{{222u,444u},{222u,333u},{111u,333u},{111u,333u}}},
{"q13",{{43u,40u},{50u,50u},{57u,60u},{64u,70u}}},
{"q14",{{5000u,0u},{5000u,1000u},{5000u,2000u},{5000u,3000u}}},
{"q15",{{17u,30017u},{11017u,30017u},{2017u,20017u},{13017u,20017u}}},
{"q16",{{11u,5u},{25u,7u},{39u,9u},{53u,11u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };
struct Box { uint v; uint w; };

__attribute__((noinline)) static uint h_thread(thread uint *p, uint add) {
    return *p + add;
}
__attribute__((noinline)) static uint h_device(device const uint *p, uint idx) {
    return p[idx];
}
__attribute__((noinline)) static uint h_device_ref(device const uint &r) {
    return r + 1u;
}
__attribute__((noinline)) static uint h_constant(constant uint *p) {
    return *p * 10u + 5u;
}
__attribute__((noinline)) static uint h_constant_ref(constant uint &r) {
    return r + 77u;
}
__attribute__((noinline)) static uint h_threadgroup(threadgroup uint *p, uint idx) {
    return p[idx];
}
__attribute__((noinline)) static uint h_threadgroup_ref(threadgroup uint &r) {
    return r;
}
__attribute__((noinline)) static Pair h_pair(uint x, uint y) {
    Pair p;
    p.x = x + 1u;
    p.y = x * 2u + y;
    return p;
}
__attribute__((noinline)) static void h_two(thread uint &x, thread uint &y) {
    x += 5u;
    y *= 2u;
}
__attribute__((noinline)) static uint h_box_copy(Box bx, uint d) {
    bx.v += d;
    return bx.v + bx.w;
}
__attribute__((noinline)) static uint h_sum_thread(thread uint *p, uint n) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += p[i];
    return sum;
}
__attribute__((noinline)) static uint h_sum_device(device const uint *p, uint n) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += p[i];
    return sum;
}
__attribute__((noinline)) static uint h_inner(uint x) {
    return x + 10u;
}
__attribute__((noinline)) static uint h_outer(uint x) {
    return h_inner(x) * 2u + 1u;
}
__attribute__((noinline)) static uint h_find(thread uint *p, uint n, uint target) {
    for (uint i = 0u; i < n; i++) {
        if (p[i] == target) return i;
    }
    return 99u;
}
__attribute__((noinline)) static bool h_gt(uint v, uint thr) {
    return v > thr;
}
template <typename T>
__attribute__((noinline)) static T h_add_t(T x, T y) {
    return x + y;
}
__attribute__((noinline)) static uint h_diff(device const uint *p, device const uint *q) {
    return *q - *p;
}
__attribute__((noinline)) static uint h_pick(device const uint *p, device const uint *q, bool use_q) {
    device const uint *r = use_q ? q : p;
    return *r;
}
__attribute__((noinline)) static uint h_chain3(uint z) {
    return z + 3u;
}
__attribute__((noinline)) static uint h_chain2(uint y) {
    return h_chain3(y * 2u);
}
__attribute__((noinline)) static uint h_chain1(uint x) {
    return h_chain2(x + 1u);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = uint(a[c]);
    o[0] = h_thread(&x, 100u);
    o[1] = h_thread(&x, 200u);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_device(b, c + 2u);
    o[1] = h_device_ref(b[c + 1u]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_constant(&c);
    o[1] = h_constant_ref(c);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[4];
    for (uint i = 0u; i < 4u; i++) tg[i] = 10u * (i + 1u) + c;
    o[0] = h_threadgroup(tg, c);
    o[1] = h_threadgroup_ref(tg[3u - c]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p = h_pair(uint(a[c]), c);
    o[0] = p.x;
    o[1] = p.y;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = uint(a[c]);
    uint y = 100u + c;
    h_two(x, y);
    o[0] = x;
    o[1] = y;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Box bx;
    bx.v = uint(a[c]);
    bx.w = 50u;
    o[0] = h_box_copy(bx, 7u);
    o[1] = bx.v;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[5] = {1u + c, 2u, 3u, 4u, 5u};
    o[0] = h_sum_thread(arr, 3u);
    o[1] = h_sum_thread(arr, 5u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_sum_device(b, c + 1u);
    o[1] = h_sum_device(b + 10u, 2u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_outer(uint(a[c]));
    o[1] = h_outer(c);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[6] = {5u, 9u, 13u, 17u, 21u, 25u};
    uint target = 5u + 4u * c;
    o[0] = h_find(arr, 6u, target) * 100u + target;
    o[1] = h_find(arr, 6u, 100u + c);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_gt(uint(a[c]), 15u) ? 111u : 222u;
    o[1] = h_gt(uint(a[c + 1u]), 15u) ? 333u : 444u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_add_t<uint>(uint(a[c]), 40u);
    o[1] = uint(h_add_t<float>(float(c) + 1.5f, 2.5f) * 10.0f);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_diff(b + c, b + c + 5u);
    o[1] = h_diff(b, b + c);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_pick(b + c, b + 10u + c, (c & 1u) != 0u);
    o[1] = h_pick(b + 20u, b + 30u, c < 2u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = h_chain1(uint(a[c]));
    o[1] = h_chain1(c);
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

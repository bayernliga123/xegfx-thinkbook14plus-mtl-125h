// locptr: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10u,53u},{40u,60u},{87u,50u},{124u,50u}}},
{"q02",{{3u,10u},{7u,10u},{12u,9u},{16u,9u}}},
{"q03",{{3001u,13104u},{3001u,14104u},{3001u,15104u},{13101u,6004u}}},
{"q04",{{173u,500u},{101u,690u},{102u,807u},{103u,924u}}},
{"q05",{{110011u,20002u},{11001u,120013u},{112011u,20004u},{13001u,120015u}}},
{"q06",{{153u,70u},{170u,70u},{30u,227u},{40u,234u}}},
{"q07",{{507u,43210u},{501u,43280u},{509u,43210u},{503u,50210u}}},
{"q08",{{40u,60u},{90u,60u},{90u,120u},{160u,120u}}},
{"q09",{{110020u,30040u},{10121u,30040u},{10020u,132040u},{10020u,30143u}}},
{"q10",{{19u,100u},{50u,100u},{30u,151u},{40u,172u}}},
{"q11",{{10u,1010u},{201u,2201u},{12u,1012u},{203u,2203u}}},
{"q12",{{110u,20u},{11u,121u},{112u,22u},{13u,123u}}},
{"q13",{{1110u,20u},{1010u,120u},{110u,1020u},{10u,1120u}}},
{"q14",{{60u,100u},{11u,151u},{62u,102u},{13u,153u}}},
{"q15",{{4u,2u},{4u,6u},{9u,6u},{9u,12u}}},
{"q16",{{8464u,171000u},{8564u,171100u},{72200u,7664u},{72300u,7764u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };

static thread uint *larger_u(thread uint *p, thread uint *q) {
    return *p > *q ? p : q;
}
static thread float *larger_f(thread float *p, thread float *q) {
    return *p > *q ? p : q;
}
static thread uint4 *larger_v(thread uint4 *p, thread uint4 *q) {
    return (*p).x > (*q).x ? p : q;
}
static void bump2(thread uint *p, uint d) {
    *p += d;
    *p += d * 2u;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 10u + c * 30u;
    uint y = 50u;
    thread uint *p = larger_u(&x, &y);
    *p += uint(a[c]);
    o[0] = x;
    o[1] = y;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = 1.5f + float(c) * 2.0f;
    float y = 4.5f;
    thread float *p = larger_f(&x, &y);
    *p += 0.5f;
    o[0] = uint(x * 2.0f);
    o[1] = uint(y * 2.0f);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 x = uint4(10u + c * 20u, 1u, 2u, 3u);
    uint4 y = uint4(50u, 4u, 5u, 6u);
    thread uint4 *p = larger_v(&x, &y);
    (*p).y += 100u;
    (*p).w += c + 7u;
    o[0] = x.y + x.w * 1000u;
    o[1] = y.y + y.w * 1000u;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 100u + c;
    uint y = 200u + c * 10u;
    uint z = 300u + c * 100u;
    thread uint *p = &x;
    if (c >= 1u) p = &y;
    if (c >= 3u) p = &z;
    *p += uint(a[10u + c]);
    o[0] = x;
    o[1] = y + z;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p = {10u + c, 1u};
    Pair q = {20u, 2u + c};
    thread Pair *r = (c & 1u) ? &q : &p;
    r->x += 100u;
    r->y += 10u;
    o[0] = p.x * 1000u + p.y;
    o[1] = q.x * 1000u + q.y;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair t = {10u + c * 10u, 70u};
    thread uint *p = c < 2u ? &t.x : &t.y;
    *p += uint(a[20u + c]);
    o[0] = t.x;
    o[1] = t.y;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 500u + c;
    uint arr[4] = {10u, 20u, 30u, 40u};
    thread uint *p = (c & 1u) ? &arr[c] : &x;
    *p += 7u;
    o[0] = x;
    o[1] = arr[0] + arr[1] * 10u + arr[2] * 100u + arr[3] * 1000u;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0u;
    uint y = 0u;
    thread uint *p = &x;
    thread uint *q = &y;
    for (uint i = 0u; i < 4u + c; i++) {
        *p += (i + 1u) * 10u;
        thread uint *tmp = p;
        p = q;
        q = tmp;
    }
    o[0] = x;
    o[1] = y;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint w = 10u;
    uint x = 20u;
    uint y = 30u;
    uint z = 40u;
    thread uint *p = &w;
    switch (c) {
        case 0u: p = &w; break;
        case 1u: p = &x; break;
        case 2u: p = &y; break;
        case 3u: p = &z; break;
    }
    *p += 100u + c;
    o[0] = w * 1000u + x;
    o[1] = y * 1000u + z;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 10u + c * 10u;
    uint y = 100u;
    thread uint *p = c < 2u ? &x : &y;
    bump2(p, uint(a[c]));
    o[0] = x;
    o[1] = y;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 10u + c;
    uint y = 200u + c;
    thread uint *p = (c & 1u) ? &y : &x;
    uint before = *p;
    x += 1000u;
    y += 2000u;
    uint after = *p;
    o[0] = before;
    o[1] = after;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arrA[4] = {10u, 11u, 12u, 13u};
    uint arrB[4] = {20u, 21u, 22u, 23u};
    thread uint *p = (c & 1u) ? arrB : arrA;
    p[c] += 100u;
    o[0] = arrA[c];
    o[1] = arrB[c];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 10u;
    uint y = 20u;
    thread uint *p = (c & 1u) ? &y : &x;
    thread uint *q = c < 2u ? &x : &y;
    *p += 100u;
    *q += 1000u;
    o[0] = x;
    o[1] = y;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 10u + c;
    uint y = 100u + c;
    thread uint &r = (c & 1u) ? y : x;
    r += 50u;
    o[0] = x;
    o[1] = y;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0u;
    uint y = 0u;
    for (uint i = 0u; i < 10u; i++) {
        thread uint *p = (i & 1u) ? &y : &x;
        *p += i + 1u;
        if (i == 2u + c) break;
    }
    o[0] = x;
    o[1] = y;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short x = short(32000 + int(c) * 100);
    short y = short(31000 + int(c) * 100);
    thread short *p = c < 2u ? &x : &y;
    *p += short(2000);
    o[0] = uint(int(x) + 40000);
    o[1] = uint(int(y) + 40000) + (p == &x ? 100000u : 0u);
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

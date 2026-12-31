// helperptr: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{9759u,13357u},{1017u,0u},{9759u,13357u},{1017u,0u}}},
{"q02",{{171u,200u},{43876u,200u},{11206756u,200u},{2868904036u,200u}}},
{"q03",{{1000u,1882u},{1000u,23248u},{1000u,5900240u},{1000u,1509951440u}}},
{"q04",{{111u,500u},{111u,501u},{111u,502u},{111u,503u}}},
{"q05",{{300u,7500u},{301u,7401u},{302u,7302u},{303u,7503u}}},
{"q06",{{5017u,6017u},{7017u,8017u},{9017u,10017u},{11017u,12017u}}},
{"q07",{{2017u,0u},{3017u,1u},{4017u,2u},{2017u,0u}}},
{"q08",{{6034u,46034u},{8034u,48034u},{10034u,50034u},{12034u,52034u}}},
{"q09",{{94u,101u},{101u,108u},{108u,115u},{115u,122u}}},
{"q10",{{3017u,4017u},{4017u,5017u},{5017u,6017u},{6017u,7017u}}},
{"q11",{{1200u,100u},{1205u,101u},{1202u,100u},{1204u,101u}}},
{"q12",{{3017u,50u},{4017u,60u},{5017u,70u},{6017u,80u}}},
{"q13",{{100u,101u},{201u,202u},{102u,103u},{203u,200u}}},
{"q14",{{2017u,38u},{3017u,52u},{4017u,66u},{5017u,80u}}},
{"q15",{{222u,222u},{901u,222u},{222u,222u},{903u,222u}}},
{"q16",{{11017u,21034u},{12017u,33051u},{13017u,46068u},{14017u,60085u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S { uint x; ushort y; uchar z; uchar w; uint v[3]; };
struct N { uint tag; S s[2]; };
struct T { uchar3 c; packed_uchar3 d; ushort e; };
struct packed_like { packed_float3 p; float q; };
struct PtrPair { device const uint *p; device const uchar *q; };

constant S table[2] = {
    {100u, ushort(200), uchar(30), uchar(40), {1000u, 1001u, 1002u}},
    {101u, ushort(201), uchar(31), uchar(41), {1003u, 1004u, 1005u}}
};

static device const ushort *pick_y(device const S *x, device const S *y, uint c) {
    if (c & 1u) {
        return &y[0].y;
    }
    return &x[0].y;
}

static void put_byte_thread(thread uchar *p, uint k, uchar v) {
    p[k] = v;
}

static void put_byte_threadgroup(threadgroup uchar *p, uint k, uchar v) {
    p[k] = v;
}

static void swap_ptrs(thread device S * &p, thread device S * &q) {
    device S *t = p;
    p = q;
    q = t;
}

static void tweak(thread S &t, uint c) {
    t.y = ushort(300u + c);
    t.v[c % 3u] = 7000u + c;
}

static device const uint *step_ptr(device const uint *p, uint n) {
    return p + n;
}

static uint larger_member(device const S *p, uint k, thread uint &idx) {
    if (p->v[k] > p->v[0]) {
        idx = k;
        return p->v[k];
    }
    idx = 0u;
    return p->v[0];
}

static uint read_at(device const uint *p) {
    return p[0] + p[2];
}

static uint read_offset(device const uint *p, uint c) {
    return read_at(p + c + 2u);
}

static device const uchar *add_one_1(device const uchar *p) {
    return p + 1;
}

static device const uchar *add_one_2(device const uchar *p) {
    return add_one_1(p + 1);
}

static device const uchar *add_one_3(device const uchar *p) {
    return add_one_2(p + 1);
}

static device const uint *walk_until(device const uint *p, uint limit) {
    while (*p <= limit) {
        ++p;
    }
    return p;
}

static uint table_read(constant S *t, uint idx, uint c) {
    return t[idx].v[c % 3u] + uint(t[idx].y);
}

template <typename T>
static T load_idx(device const T *p, uint i) {
    return p[i];
}

template <typename T>
static T load_idx(thread const T *p, uint i) {
    return p[i];
}

static threadgroup uint *choose_tg(threadgroup uint *x, threadgroup uint *y, uint c) {
    return (c & 1u) ? y : x;
}

static PtrPair make_pair(device const uint *p, device const uchar *q, uint c) {
    PtrPair r;
    r.p = p + c;
    r.q = q + 2u * c;
    return r;
}

static void copy_tg(threadgroup uint *dst, device const uint *src, uint n) {
    for (uint i = 0u; i < n; ++i) {
        dst[i] = src[i];
    }
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const ushort *p = pick_y((device const S *)a, (device const S *)b, c);
    o[0] = uint(p[0]);
    o[1] = uint(p[1]);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint arr[4] = {100u, 200u, 300u, 400u};
    put_byte_thread((thread uchar *)arr, c, uchar(171));
    o[0] = arr[0];
    o[1] = arr[1];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint arr[4];
    arr[0] = 1000u;
    arr[1] = 2000u;
    arr[2] = 3000u;
    arr[3] = 4000u;
    put_byte_threadgroup((threadgroup uchar *)arr, 4u + c, uchar(90));
    o[0] = arr[0];
    o[1] = arr[1];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S *p = (device S *)s;
    device S *q = (device S *)(s + 32);
    p->x = 111u;
    q->x = 222u;
    swap_ptrs(p, q);
    p->x = 500u + c;
    o[0] = q->x;
    o[1] = p->x;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S t = {};
    t.x = 10u;
    t.y = ushort(20);
    t.z = uchar(30);
    t.w = uchar(40);
    t.v[0] = 100u;
    t.v[1] = 200u;
    t.v[2] = 300u;
    tweak(t, c);
    o[0] = uint(t.y);
    o[1] = t.v[0] + t.v[1] + t.v[2];
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = step_ptr(&b[5], 2u * c);
    o[0] = p[0];
    o[1] = p[1];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint idx = 99u;
    o[0] = larger_member((device const S *)b, c % 3u, idx);
    o[1] = idx;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = read_offset(b, c);
    o[1] = read_offset(b, c + 20u);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = add_one_3(a + 10u + c);
    o[0] = uint(p[0]);
    o[1] = uint(p[1]);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = walk_until(b, 2500u + 1000u * c);
    o[0] = p[0];
    o[1] = p[1];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint idx = c & 1u;
    o[0] = table_read(table, idx, c);
    o[1] = table[idx].x;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint local[4] = {50u, 60u, 70u, 80u};
    o[0] = load_idx(b, c + 3u);
    o[1] = load_idx(&local[0], c);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg0[4];
    threadgroup uint tg1[4];
    for (uint i = 0u; i < 4u; ++i) {
        tg0[i] = 100u + i;
        tg1[i] = 200u + i;
    }
    threadgroup uint *p = choose_tg(&tg0[0], &tg1[0], c);
    o[0] = p[c];
    o[1] = p[(c + 1u) & 3u];
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PtrPair pair = make_pair(b, a, c);
    o[0] = pair.p[2];
    o[1] = uint(pair.q[5]);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *p1 = (device uint *)s;
    device uint *p2 = (device uint *)(s + 16);
    p1[0] = 111u;
    p2[0] = 222u;
    device uint *q = (c & 1u) ? p1 : p2;
    p1[0] = 900u + c;
    o[0] = q[0];
    o[1] = p2[0];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[8];
    uint n = c + 2u;
    copy_tg(&tg[0], b + 10, n);
    uint sum = 0u;
    for (uint i = 0u; i < n; ++i) {
        sum += tg[i];
    }
    o[0] = tg[n - 1u];
    o[1] = sum;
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

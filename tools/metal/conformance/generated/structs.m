// structs: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10133u,5090u},{10146u,6097u},{10159u,7104u},{10172u,8111u}}},
{"q02",{{10472u,20926u},{10504u,20954u},{10536u,20982u},{10568u,21010u}}},
{"q03",{{1010u,10024u},{2015u,11026u},{1020u,12024u},{2025u,13026u}}},
{"q04",{{4u,1802u},{1010u,1814u},{2024u,1794u},{3030u,1822u}}},
{"q05",{{692084u,4724u},{696089u,4725u},{700094u,4726u},{704099u,4727u}}},
{"q06",{{39u,10044u},{4039u,14044u},{8039u,18044u},{12039u,22044u}}},
{"q07",{{2061u,564u},{3194u,580u},{4327u,596u},{5460u,612u}}},
{"q08",{{20117u,1777u},{21218u,1782u},{22319u,1787u},{23420u,1792u}}},
{"q09",{{80134u,40227u},{82135u,41229u},{84136u,42231u},{86137u,43233u}}},
{"q10",{{86361768u,13353u},{86361769u,13354u},{86361770u,13355u},{86361771u,13356u}}},
{"q11",{{285u,11400u},{300u,11501u},{315u,11602u},{330u,11703u}}},
{"q12",{{3167u,50020u},{7174u,51024u},{11181u,52028u},{19188u,53036u}}},
{"q13",{{102005u,306125u},{112208u,295825u},{122411u,285525u},{132614u,275225u}}},
{"q14",{{15128u,222999u},{15128u,223999u},{15128u,224999u},{15128u,225999u}}},
{"q15",{{60321u,92371651u},{61342u,93442358u},{62363u,94513065u},{63128u,93023772u}}},
{"q16",{{4172u,10994u},{5544u,11337u},{5124u,11424u},{1120u,10231u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct TagPacked { uchar tag; packed_float3 p; ushort n; };
struct BoolHalf { bool flag; half h; uint v; };
struct KeyVal { uint key; uint val; };
struct Item { uint x; uint y; };
struct Inner { uint v[4]; };
struct Outer { uint head; Inner inner; uint tail; };
struct Aligned { alignas(16) uint x; alignas(16) uint y; uchar z; };
struct MatBox { float3x3 m; uint tail; };
enum class Mode : uchar { Idle = 3, Run = 7, Stop = 11, Fault = 19 };
struct ModeBox { Mode mode; uint v; uchar tag; };
struct Color565 { ushort bits; ushort spare; };
struct Trail { uint head; uchar tail[3]; uchar end; };

static Item make_item(uint seed) {
    Item r;
    r.x = seed;
    r.y = seed * 3u + 1u;
    return r;
}
static uint by_ref(thread const Item &x) {
    return x.x * 2u + x.y;
}
static uint by_ptr(thread Item *p) {
    p->y += 5u;
    return p->x + p->y;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TagPacked t;
    t.tag = a[10u + c];
    t.p = packed_float3(float(10u + c), float(20u + 2u * c), float(30u + 3u * c));
    t.n = ushort(b[5u + c]);
    device TagPacked *q = reinterpret_cast<device TagPacked *>(s);
    *q = t;
    o[0] = uint(q->tag) + uint(q->p.x) + uint(q->p.y) + uint(q->p.z)
         + ((s[20] == 0xEE && s[21] == 0xEE) ? 10000u : 0u);
    o[1] = uint(q->n) + uint(q->tag);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 4u; i++) {
        packed_short3 v(short(int(a[20u + i * 3u + c]) - 120),
                        short(i * 10u + c), short(50u - i));
        thread uchar *src = reinterpret_cast<thread uchar *>(&v);
        for (uint k = 0u; k < 6u; k++) s[1u + i * 7u + k] = src[k];
        packed_uchar3 u(a[40u + i + c], uchar(10u + i), uchar(190u - 5u * i));
        thread uchar *usrc = reinterpret_cast<thread uchar *>(&u);
        for (uint k = 0u; k < 3u; k++) s[33u + i * 5u + k] = usrc[k];
    }
    int acc = 0;
    uint uacc = 0u;
    for (uint i = 0u; i < 4u; i++) {
        packed_short3 v;
        thread uchar *dst = reinterpret_cast<thread uchar *>(&v);
        for (uint k = 0u; k < 6u; k++) dst[k] = s[1u + i * 7u + k];
        acc += int(v.x) + int(v.y) + int(v.z);
        packed_uchar3 u;
        thread uchar *udst = reinterpret_cast<thread uchar *>(&u);
        for (uint k = 0u; k < 3u; k++) udst[k] = s[33u + i * 5u + k];
        uacc += uint(u.x) + uint(u.y) + uint(u.z);
    }
    o[0] = uint(acc) + ((s[0] == 0xEE && s[7] == 0xEE && s[14] == 0xEE &&
                         s[21] == 0xEE && s[28] == 0xEE) ? 10000u : 0u);
    o[1] = uacc + ((s[32] == 0xEE && s[36] == 0xEE && s[51] == 0xEE) ? 20000u : 0u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    BoolHalf t;
    t.flag = ((c & 1u) == 0u);
    t.h = half(2.5f + float(c));
    t.v = b[10u + c];
    *reinterpret_cast<device BoolHalf *>(s) = t;
    device BoolHalf &r = *reinterpret_cast<device BoolHalf *>(s);
    o[0] = (r.flag ? 1000u : 2000u) + uint(float(r.h) * 4.0f) + c;
    o[1] = r.v + (r.flag ? 7u : 9u);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint keys[8] = {5u, 1u, 7u, 3u, 0u, 6u, 2u, 4u};
    threadgroup KeyVal arr[8];
    for (uint i = 0u; i < 8u; i++) {
        arr[i].key = keys[(i + c) & 7u];
        arr[i].val = arr[i].key * 10u + i;
    }
    for (uint pass = 0u; pass < 7u; pass++) {
        for (uint j = 0u; j < 7u - pass; j++) {
            if (arr[j].key > arr[j + 1u].key) {
                KeyVal tmp = arr[j];
                arr[j] = arr[j + 1u];
                arr[j + 1u] = tmp;
            }
        }
    }
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += (i + 1u) * arr[i].val;
    o[0] = arr[c].key * 1000u + arr[c].val;
    o[1] = sum;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *reinterpret_cast<device uint4 *>(s) =
        uint4(b[c], b[c + 4u], 0x01020304u + c, 0xA0B0C0D0u);
    ushort v[8]; for (uint k = 0; k < 8; k++) v[k] = reinterpret_cast<device ushort *>(s)[k];
    uchar4 x = *reinterpret_cast<device uchar4 *>(s + 8);
    uchar4 y = *reinterpret_cast<device uchar4 *>(s + 12);
    o[0] = uint(v[0]) + 2u * uint(v[1]) + 3u * uint(v[2]) + 4u * uint(v[3])
         + 5u * uint(v[4]) + 6u * uint(v[5]) + 7u * uint(v[6]) + 8u * uint(v[7]);
    o[1] = uint(x.x) + 2u * uint(x.y) + 3u * uint(x.z) + 4u * uint(x.w)
         + 5u * uint(y.x) + 6u * uint(y.y) + 7u * uint(y.z) + 8u * uint(y.w);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const Item *items = reinterpret_cast<device const Item *>(b);
    Item t = items[c];
    t.y = t.x + 5u;
    device Item *q = reinterpret_cast<device Item *>(s + 16);
    *q = t;
    o[0] = q->x + q->y;
    o[1] = q->y * 2u + ((s[15] == 0xEE && s[24] == 0xEE) ? 10000u : 0u);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item arr[4];
    for (uint i = 0u; i < 4u; i++) arr[i] = make_item(20u + 10u * i + c);
    device Item *q = reinterpret_cast<device Item *>(s);
    *q = arr[c];
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) sum += arr[i].x + arr[i].y;
    o[0] = q->x * 100u + q->y;
    o[1] = sum;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer t;
    t.head = b[20u + c];
    for (uint i = 0u; i < 4u; i++) t.inner.v[i] = 100u * (i + 1u) + c;
    t.tail = 777u + c;
    device Outer *q = reinterpret_cast<device Outer *>(s);
    *q = t;
    uint sum = q->tail;
    for (uint i = 0u; i < 4u; i++) sum += q->inner.v[i];
    o[0] = q->head + q->inner.v[c];
    o[1] = sum;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item t;
    t.x = b[40u + c];
    t.y = 100u + c;
    uint r = by_ref(t);
    uint p = by_ptr(&t);
    o[0] = r;
    o[1] = p + t.y;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Aligned t;
    t.x = 0x11223344u + c;
    t.y = 0x55667788u;
    t.z = uchar(0x99u + c);
    *reinterpret_cast<device Aligned *>(s) = t;
    o[0] = uint(s[0]) + uint(s[3]) * 100u + uint(s[16]) * 10000u
         + uint(s[19]) * 1000000u;
    o[1] = uint(s[20]) + uint(sizeof(Aligned)) * 100u
         + (s[48] == 0xEE ? 10000u : 0u);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    MatBox t;
    t.m = float3x3(float3(float(1u + c), 2.0f, 3.0f),
                   float3(4.0f, float(5u + c), 6.0f),
                   float3(7.0f, 8.0f, float(9u + c)));
    t.tail = 500u + c;
    device MatBox *q = reinterpret_cast<device MatBox *>(s);
    *q = t;
    device float *f = reinterpret_cast<device float *>(s);
    o[0] = uint(f[0] + 2.0f * f[1] + 3.0f * f[2]
              + 4.0f * f[4] + 5.0f * f[5] + 6.0f * f[6]
              + 7.0f * f[8] + 8.0f * f[9] + 9.0f * f[10]);
    o[1] = q->tail + uint(f[10]) * 100u + (s[64] == 0xEE ? 10000u : 0u);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Mode modes[4] = {Mode::Idle, Mode::Run, Mode::Stop, Mode::Fault};
    ModeBox t;
    t.mode = modes[c];
    t.v = b[50u + c];
    t.tag = a[60u + c];
    device ModeBox *q = reinterpret_cast<device ModeBox *>(s);
    *q = t;
    o[0] = uint(uchar(q->mode)) * 1000u + uint(q->tag);
    o[1] = q->v + uint(uchar(q->mode));
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Color565 first;
    first.bits = ushort(((10u + c) << 11) | ((20u + 2u * c) << 5) | (5u + 3u * c));
    first.spare = ushort(50u + c);
    Color565 second;
    second.bits = ushort(((30u - c) << 11) | ((60u - 3u * c) << 5) | (25u - c));
    second.spare = ushort(100u + c);
    device Color565 *q = reinterpret_cast<device Color565 *>(s);
    q[0] = first;
    q[1] = second;
    uint bits0 = uint(q[0].bits);
    uint bits1 = uint(q[1].bits);
    o[0] = ((bits0 >> 11) & 31u) * 10000u + ((bits0 >> 5) & 63u) * 100u
         + (bits0 & 31u);
    o[1] = ((bits1 >> 11) & 31u) * 10000u + ((bits1 >> 5) & 63u) * 100u
         + (bits1 & 31u) + uint(q[1].spare);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Item *q = reinterpret_cast<device Item *>(s);
    Item first;
    first.x = b[5];
    first.y = 111u;
    Item second;
    second.x = 222u;
    second.y = 333u;
    q[0] = first;
    q[1] = second;
    q[1].x += c;
    q[1].y = 999u;
    o[0] = q[0].x + q[0].y + ((q[0].x == b[5] && q[0].y == 111u) ? 10000u : 0u);
    o[1] = q[1].x * 1000u + q[1].y;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Trail t;
    t.head = b[60u + c];
    for (uint i = 0u; i < 3u; i++) t.tail[i] = a[70u + i * 5u + c];
    t.end = uchar(0x5Au + c);
    device Trail *q = reinterpret_cast<device Trail *>(s);
    *q = t;
    o[0] = q->head + uint(q->tail[0]) + uint(q->tail[1]) + uint(q->tail[2]);
    o[1] = uint(q->end) * 1000000u + uint(q->tail[0]) * 10000u
         + uint(q->tail[1]) * 100u + uint(q->tail[2]);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 7u; i++) s[101u + i] = a[90u + c * 7u + i];
    for (uint i = 0u; i < 7u; i++) s[201u + i] = s[101u + i];
    uint weighted = 0u;
    uint sum = 0u;
    for (uint i = 0u; i < 7u; i++) {
        weighted += (i + 1u) * uint(s[201u + i]);
        sum += uint(s[201u + i]);
    }
    o[0] = weighted;
    o[1] = sum + ((s[100] == 0xEE && s[108] == 0xEE &&
                   s[200] == 0xEE && s[208] == 0xEE) ? 10000u : 0u);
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

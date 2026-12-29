// help3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{78u,2024u},{85u,3024u},{92u,4024u},{99u,5024u}}},
{"q02",{{586u,1480u},{614u,1550u},{642u,1620u},{670u,1690u}}},
{"q03",{{1020u,213u},{2020u,230u},{3020u,247u},{4020u,264u}}},
{"q04",{{27u,44u},{238u,1255u},{41u,2058u},{238u,3255u}}},
{"q05",{{23067u,310u},{41057u,194u},{59047u,334u},{11501u,218u}}},
{"q06",{{37u,87115897u},{44u,105011594u},{51u,122907291u},{58u,140802988u}}},
{"q07",{{4016u,38100u},{5017u,45101u},{6018u,52102u},{7019u,59103u}}},
{"q08",{{232007u,13u},{252207u,21u},{272407u,29u},{292607u,37u}}},
{"q09",{{123u,120u},{135u,131u},{147u,142u},{159u,153u}}},
{"q10",{{1040u,104u},{1041u,204u},{1042u,304u},{1043u,404u}}},
{"q11",{{3412532u,122u},{20189755u,130u},{36966978u,138u},{53744201u,146u}}},
{"q12",{{10500u,5500u},{11500u,5510u},{12500u,5520u},{13500u,5530u}}},
{"q13",{{178u,185u},{190u,180u},{197u,180u},{204u,180u}}},
{"q14",{{20200u,237u},{30300u,1347u},{40400u,2457u},{10100u,3127u}}},
{"q15",{{1216u,615u},{1418u,918u},{1620u,1221u},{1822u,1524u}}},
{"q16",{{1069547520u,8u},{1073741824u,10u},{1075838976u,12u},{1077936128u,14u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };
struct ArrBox { uint v[4]; };
struct Inner { uint x; ushort y; ushort z; };
struct Outer { Inner in; uint tail; };
struct Item { uint key; uint val; };
struct Row { uint x; uint y; };
struct Counter {
    uint n;
    uint step;
    void add(uint k) { n += k * step; }
    uint total() const { return n + step; }
};
struct Vec {
    int x;
    int y;
    Vec operator+(Vec o) const { return Vec{x + o.x, y + o.y}; }
    Vec operator*(int k) const { return Vec{x * k, y * k}; }
};

constant Row kRows[4] = {{10u, 100u}, {20u, 200u}, {30u, 300u}, {40u, 400u}};

static void updatePair(device Pair *p, uint dx, uint dy) {
    p->x += dx;
    p->y += dy;
}
static ArrBox makeBox(uint base) {
    ArrBox r;
    for (uint i = 0; i < 4u; i++) r.v[i] = base + i * i;
    return r;
}
static void bump(thread uint &x, uint d) { x += d; }
static uint readAt(device const uchar *p, uint idx) { return uint(p[idx]); }
static uint readNeg(device const uchar *p, int off) { return uint(p[off]); }
template <typename T>
static T twicePlus(T x, T y) { return T(x * T(2) + y); }
static bool itemLess(Item x, Item y) { return x.key < y.key; }
static thread uint *largerPtr(thread uint *x, thread uint *y) {
    return (*x >= *y) ? x : y;
}
static constant Row &rowAt(uint i) { return kRows[i & 3u]; }
static void swapArr(thread uint (&x)[4], thread uint (&y)[4]) {
    for (uint i = 0; i < 4u; i++) {
        uint t = x[i];
        x[i] = y[i];
        y[i] = t;
    }
}
static void putByte(device uchar *p, uint i, uchar v) { p[i] = v; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Pair *p = reinterpret_cast<device Pair *>(s);
    p->x = uint(a[10u + c]);
    p->y = b[2u + c];
    updatePair(p, 5u, 7u);
    o[0] = p->x;
    o[1] = p->y;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ArrBox box = makeBox(uint(a[20u + c]));
    o[0] = box.v[0] + box.v[1] + box.v[2] + box.v[3];
    o[1] = box.v[0] + 2u * box.v[1] + 3u * box.v[2] + 4u * box.v[3];
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p;
    p.x = b[1u + c];
    p.y = uint(a[30u + c]);
    bump(p.x, 3u);
    bump(p.y, c * 10u);
    o[0] = p.x;
    o[1] = p.y;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v;
    if (c & 1u) v = readAt(s, 5u);
    else v = readAt(a, 40u + c);
    o[0] = v;
    o[1] = v + b[c];
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 50u + c * 10u;
    o[0] = readNeg(p, -10) + readNeg(p, -1) * 256u;
    o[1] = readNeg(p, 0) + readNeg(p, -20);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint vals[7] = {5u, 3u, 8u, 1u, 4u, 7u, 9u};
    int left[7] = {1, 3, 5, -1, -1, -1, -1};
    int right[7] = {2, 4, 6, -1, -1, -1, -1};
    int stack[7];
    int sp = 0;
    stack[sp++] = 0;
    uint sum = 0u;
    uint acc = 0u;
    while (sp > 0) {
        int node = stack[--sp];
        sum += vals[node] + c;
        acc = acc * 16u + vals[node] + c;
        if (right[node] >= 0) stack[sp++] = right[node];
        if (left[node] >= 0) stack[sp++] = left[node];
    }
    o[0] = sum;
    o[1] = acc;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer src;
    src.in.x = b[3u + c];
    src.in.y = ushort(a[5u + c]);
    src.in.z = ushort(100u + c);
    src.tail = 999u + c;
    device Outer *dst = reinterpret_cast<device Outer *>(s);
    *dst = src;
    Outer back = *dst;
    o[0] = back.in.x + back.tail;
    o[1] = uint(back.in.y) * 1000u + uint(back.in.z);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint u = twicePlus<uint>(10u + c, 3u);
    ushort h = twicePlus<ushort>(ushort(1000u + c * 100u), ushort(7));
    float f = twicePlus<float>(1.5f + float(c), 0.25f);
    o[0] = u * 10000u + uint(h);
    o[1] = uint(f * 4.0f);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Counter ctr;
    ctr.n = uint(a[15u + c]);
    ctr.step = 3u + c;
    ctr.add(4u);
    o[0] = ctr.total();
    o[1] = ctr.n;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x[4] = {1u + c, 2u, 3u, 4u};
    uint y[4] = {10u, 20u, 30u, 40u + c};
    swapArr(x, y);
    o[0] = x[0] * 100u + x[3];
    o[1] = y[0] * 100u + y[3];
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *wp = reinterpret_cast<device uint *>(s);
    *wp = 0u;
    device uchar *bp = reinterpret_cast<device uchar *>(wp);
    putByte(bp, 0u, a[7u + c]);
    putByte(bp, 1u, uchar(0x12));
    putByte(bp, 2u, uchar(0x34));
    putByte(bp, 3u, uchar(c));
    o[0] = *wp;
    o[1] = uint(s[0]) + uint(s[1]) + uint(s[2]) + uint(s[3]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item items[5] = {{30u, 300u}, {10u + c, 100u + c * 10u}, {50u, 500u}, {20u, 200u}, {40u, 400u}};
    for (uint i = 0; i < 4u; i++) {
        for (uint j = 0; j + 1u < 5u - i; j++) {
            if (itemLess(items[j + 1u], items[j])) {
                Item t = items[j];
                items[j] = items[j + 1u];
                items[j + 1u] = t;
            }
        }
    }
    uint w = 0u;
    for (uint i = 0; i < 5u; i++) w += (i + 1u) * items[i].val;
    o[0] = items[0].key * 1000u + items[4].val;
    o[1] = w;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = uint(a[25u + c]);
    uint y = 180u;
    thread uint *p = largerPtr(&x, &y);
    *p += 5u;
    o[0] = x;
    o[1] = y;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant Row &r = rowAt(c + 1u);
    o[0] = r.x * 1000u + r.y;
    o[1] = r.x + r.y + b[c];
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Vec u{int(2u + c), 3};
    Vec v{4, int(5u + c)};
    Vec w = (u + v) * 2;
    o[0] = uint(w.x * 100 + w.y);
    o[1] = uint((u * 3).x * 100 + (v * 3).y);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float f = 1.5f + float(c) * 0.5f;
    uint bits = 0x40000000u + c * 0x00200000u;
    float g = as_type<float>(bits);
    o[0] = as_type<uint>(f);
    o[1] = uint(g * 4.0f);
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

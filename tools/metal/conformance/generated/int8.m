// int8: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{504u,248213u},{532u,20220u},{560u,48227u},{588u,76234u}}},
{"q02",{{32017u,235519u},{33017u,334519u},{34017u,333519u},{35017u,132519u}}},
{"q03",{{4294967239u,981u},{4294967246u,995u},{4294967253u,1009u},{4294967260u,1023u}}},
{"q04",{{10456u,31106u},{10484u,31176u},{10512u,31246u},{10540u,31316u}}},
{"q05",{{466980681u,1848u},{584881744u,1834u},{702782807u,1820u},{820683870u,1806u}}},
{"q06",{{1001u,654377u},{1001u,654877u},{1001u,655377u},{1001u,655877u}}},
{"q07",{{292u,4105001u},{640u,2053001u},{1392u,1026001u},{3008u,513001u}}},
{"q08",{{4291507296u,134081u},{4290827296u,543041u},{4290105296u,532001u},{4289341296u,100961u}}},
{"q09",{{74934794u,836091u},{169943705u,980846u},{270118616u,1125643u},{375459527u,1270482u}}},
{"q10",{{55365u,55366120u},{55900u,55901127u},{56435u,56436134u},{56970u,56971141u}}},
{"q11",{{28587u,234211u},{41240u,252201u},{50612u,270191u},{37488u,288181u}}},
{"q12",{{5551u,160213u},{5354u,170220u},{5354u,170227u},{5453u,170234u}}},
{"q13",{{3369439049u,2527551771u},{3386676816u,2544789538u},{3403914583u,2562027305u},{3421152350u,2579265072u}}},
{"q14",{{128230u,240900u},{128997u,239900u},{129764u,238900u},{64995u,237901u}}},
{"q15",{{17305517u,95010092u},{18006517u,88840085u},{18707517u,78840078u},{19408517u,68840071u}}},
{"q16",{{100909u,49195511u},{100816u,49205396u},{100751u,49355295u},{100714u,49645208u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Uchar3Box {
    uchar3 v;
    uchar tail;
};

struct ShortBox {
    short v[4];
    ushort tag;
};

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar x = a[30 + c];
    uchar y = a[40 + c];
    uchar z = a[50 + c];
    uchar w = a[60 + c];
    uint sum = uint(x + y + z + w);
    uchar wrapped = uchar(x + y + z + w);
    o[0] = sum;
    o[1] = uint(wrapped) * 1000u + uint(x);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int wide = 30000 + int(b[2 + c]);
    short v = short(wide);
    short w = short(-30000 - int(b[c]));
    o[0] = uint(ushort(v));
    o[1] = uint(ushort(w)) + (w < 0 ? 200000u : 0u) + (v < 0 ? 100000u : 0u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    char x = char(a[28 + c]);
    char y = char(a[5 + c]);
    o[0] = uint(int(x));
    o[1] = uint(int(x) + int(y) + 1000);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 v = ushort4(ushort(1000u + uint(a[10 + c])), ushort(2000u + uint(a[20 + c])),
                        ushort(3000u + uint(a[30 + c])), ushort(4000u + uint(a[40 + c])));
    o[0] = uint(v.x) + uint(v.y) + uint(v.z) + uint(v.w);
    o[1] = uint(v.x) + 2u * uint(v.y) + 3u * uint(v.z) + 4u * uint(v.w);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 p = uchar4(a[10 + c], a[20 + c], a[30 + c], a[40 + c]);
    uint packed = as_type<uint>(p);
    uchar4 r = as_type<uchar4>(packed ^ 0xFF00FF00u);
    o[0] = packed;
    o[1] = uint(r.x) + 2u * uint(r.y) + 3u * uint(r.z) + 4u * uint(r.w);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short x = short(-100 - int(c) * 50);
    uint u = b[c];
    bool lt_signed = int(x) < int(u);
    bool lt_unsigned = uint(x) < u;
    bool direct = x < u;
    short y = short(500 + int(a[15 + c]));
    bool y_lt = y < b[1 + c];
    o[0] = (lt_signed ? 1000u : 0u) + (lt_unsigned ? 100u : 0u) + (direct ? 10u : 0u) + (y_lt ? 1u : 0u);
    o[1] = uint(ushort(x)) * 10u + u;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort v = ushort(0x8000u + uint(a[10 + c]));
    ushort left = ushort(v << (2u + c));
    ushort right = ushort(v >> (3u + c));
    o[0] = uint(left);
    o[1] = uint(right) * 1000u + uint(v >> 15);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short x = short(1000 + int(a[10 + c]) * 10);
    short y = short(-2000 - int(c) * 300);
    int prod = int(x) * int(y);
    short wrapped = short(prod);
    o[0] = uint(prod);
    o[1] = uint(ushort(wrapped)) * 10u + (y < 0 ? 1u : 0u);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 100000u + b[c] * 123u;
    uint y = 200u + uint(a[25 + c]) * 3u;
    o[0] = mul24(x, y);
    o[1] = mad24(y, 1000u + c, x);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort x = ushort(60000u + uint(a[10 + c]) * 10u);
    ushort y = ushort(50000u + c * 1000u);
    ushort h = hadd(x, y);
    ushort r = rhadd(x, ushort(y + 1));
    uchar hx = hadd(a[30 + c], a[40 + c]);
    o[0] = uint(h);
    o[1] = uint(r) * 1000u + uint(hx);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort v = ushort(0x1234u + uint(a[10 + c]) * 257u);
    ushort r = rotate(v, ushort(5u + c));
    ushort back = rotate(r, ushort(11u - c));
    o[0] = uint(r);
    o[1] = uint(back) * 10u + (back == v ? 1u : 0u);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[30 + c], a[45 + c], a[60 + c], a[75 + c]);
    uchar4 p = popcount(v);
    o[0] = uint(p.x) * 1000u + uint(p.y) * 100u + uint(p.z) * 10u + uint(p.w);
    o[1] = uint(p.x + p.y + p.z + p.w) * 10000u + uint(v.x);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Uchar3Box *p = (device Uchar3Box *)s;
    p[0].v = uchar3(a[10 + c], a[20 + c], a[30 + c]);
    p[0].tail = uchar(200u + c);
    p[1].v = uchar3(a[40 + c], a[50 + c], a[60 + c]);
    p[1].tail = uchar(150u + c);
    o[0] = uint(s[0]) | (uint(s[1]) << 8) | (uint(s[2]) << 16) | (uint(s[4]) << 24);
    o[1] = uint(s[8]) | (uint(s[9]) << 8) | (uint(s[10]) << 16) | (uint(s[12]) << 24);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ShortBox *p = (device ShortBox *)s;
    p->v[0] = short(-1000 - int(c) * 100);
    p->v[1] = short(2000 + int(a[10 + c]));
    p->v[2] = short(30000 + int(b[c]));
    p->v[3] = short(-int(a[20 + c]) * 20);
    p->tag = ushort(0xBEEFu - c);
    int sum = int(p->v[0]) + int(p->v[1]) + int(p->v[2]) + int(p->v[3]);
    o[0] = uint(sum + 100000);
    o[1] = uint(s[8]) * 1000u + uint(s[9]) * 10u + uint(ushort(p->v[2]) >> 15);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort x = ushort(1000u + uint(a[10 + c]) * 10u);
    ushort y = ushort(500u + b[5 + c]);
    ushort z = ushort(3000u + uint(a[50 + c]) * 5u);
    int lo = min3(int(x), int(y), int(z));
    int hi = max3(int(x), int(y), int(z));
    short sx = short(-500 - int(c) * 100);
    short sy = short(200 - int(a[15 + c]));
    short sz = short(-100 - int(b[c]));
    int los = min3(int(sx), int(sy), int(sz));
    int his = max3(int(sx), int(sy), int(sz));
    o[0] = uint(lo) * 10000u + uint(hi);
    o[1] = uint(los + 10000) * 10000u + uint(his + 10000);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 x = int4(int(a[10 + c]) - 100, int(a[20 + c]) - 100, int(a[30 + c]) - 100, int(a[40 + c]) - 100);
    int4 y = int4(3 + int(c), -2, 5, -7 + int(c));
    int4 prod = x * y;
    int dot_hand = x.x * y.x + x.y * y.y + x.z * y.z + x.w * y.w;
    o[0] = uint(dot_hand + 100000);
    o[1] = uint(prod.x + 5000) * 10000u + uint(prod.w + 5000);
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

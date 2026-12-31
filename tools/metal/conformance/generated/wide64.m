// wide64: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{560106456u,6347317u},{1479421522u,6348801u},{2398736588u,6350285u},{3318051654u,6351769u}}},
{"q02",{{4294954968u,4294907278u},{4294955968u,4294907277u},{4294956968u,4294907276u},{4294957968u,4294907275u}}},
{"q03",{{3514930778u,720600068u},{1134303001u,3044656594u},{2004305791u,2596071121u},{2529775313u,3445519708u}}},
{"q04",{{1050u,1001u},{2030u,3u},{4060u,1002u},{4060u,2002u}}},
{"q05",{{2175647292u,243105280u},{2021665502u,3342692296u},{1867683578u,1638272192u},{1713701521u,1975342312u}}},
{"q06",{{506407360u,1652513311u},{1896537608u,887805696u},{3286667856u,123098081u},{381830808u,3653357763u}}},
{"q07",{{4095904616u,979465839u},{3220002355u,86786362u},{2327323134u,3505851397u},{1434709193u,2613237712u}}},
{"q08",{{27017u,9000u},{24017u,10000u},{21017u,11000u},{18017u,12000u}}},
{"q09",{{2384461824u,70120u},{1990197248u,169327u},{2293235712u,334334u},{1062207488u,581941u}}},
{"q10",{{87170u,171272u},{127170u,235272u},{167170u,299272u},{207170u,363272u}}},
{"q11",{{190712u,320279911u},{200313u,51848551u},{210212u,857159015u},{200215u,588760423u}}},
{"q12",{{1756164405u,2042626084u},{3512328810u,4101636168u},{2729690325u,3941073041u},{1164413355u,3652714787u}}},
{"q13",{{2745237034u,515071u},{4073577435u,525054u},{1106950540u,536037u},{2435290941u,546020u}}},
{"q14",{{300171u,310170u},{310170u,310171u},{310170u,320171u},{310170u,330171u}}},
{"q15",{{1568669697u,1701u},{1568669698u,101702u},{1568669700u,201704u},{1568669704u,301708u}}},
{"q16",{{7073u,34569u},{7234u,48113u},{7395u,47129u},{7556u,46241u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Wide {
    ulong v;
    uint tag;
};

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong acc = 0;
    for (uint i = 0u; i < 4u; i++) {
        uint x = (b[30u + i] << 12u) ^ uint(a[16u + i * 3u]);
        uint y = (b[50u + i] << 10u) + c * 12345u + i;
        acc += ulong(x) * ulong(y);
    }
    o[0] = uint(acc);
    o[1] = uint(acc >> 32u);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long v = long(b[c]) - long(ulong(b[60] + c) << 32u) - 12345;
    ulong bits = ulong(v);
    o[0] = uint(bits);
    o[1] = uint(bits >> 32u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(0x9ABCDEF0u + b[c]) << 32u) | ulong(0x12345670u + b[c]);
    ulong left = v << (c + 30u);
    ulong right = v >> (c + 30u);
    long sv = long(v);
    ulong ar = ulong(sv >> (c + 30u));
    o[0] = uint(left >> 32u) ^ uint(right) ^ uint(ar >> 32u);
    o[1] = uint(left) ^ uint(ar);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = (ulong(b[40] + c) << 32u) | ulong(12345u);
    ulong y = (ulong(b[40] + 1u) << 32u) | ulong(12345u);
    ulong diff = x > y ? x - y : y - x;
    o[0] = (x < y ? 1000u : 0u) + (x == y ? 2000u : 0u) + (x > y ? 4000u : 0u)
         + (x <= y ? 10u : 0u) + (x >= y ? 20u : 0u) + (x != y ? 40u : 0u);
    o[1] = uint(diff >> 32u) * 1000u + (x < y ? 1u : (x > y ? 2u : 3u));
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0xF1234567u - c * 0x11111111u + b[1];
    uint y = 0x89ABCDEFu + b[2u + c];
    uint hi = mulhi(x, y);
    ulong prod = ulong(x) * ulong(y);
    o[0] = hi;
    o[1] = uint(prod) ^ (hi == uint(prod >> 32u) ? 0xA5A50000u : 0u);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong state = (ulong(b[7]) << 32u) | ulong(b[c]);
    ulong mult = (ulong(0x5851F42Du) << 32u) | ulong(0x4C957F2Du);
    ulong inc = (ulong(0x14057B7Eu) << 32u) | ulong(0xF767814Fu);
    for (uint i = 0u; i < 5u; i++) {
        state = state * mult + inc;
    }
    o[0] = uint(state);
    o[1] = uint(state >> 32u);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long off = long(b[5]) - 4966 + long(c) * 29;
    device const uchar *p = a + off;
    o[0] = uint(p[0]) | (uint(p[5]) << 8u) | (uint(p[-10]) << 16u) | (uint(p[20]) << 24u);
    o[1] = uint(p[1]) | (uint(p[2]) << 8u) | (uint(p[-1]) << 16u) | (uint(p[30]) << 24u);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 32;
    int idx = -(5 + int(c) * 3);
    int j = -10 - int(c);
    o[0] = p[idx];
    o[1] = p[-1] - p[j];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    size_t n = size_t(20u + c * 7u);
    ulong acc = 0;
    size_t cnt = 0;
    for (size_t i = n; i > size_t(0); --i) {
        acc += (ulong(b[i]) << 20u) * ulong(i);
        cnt++;
    }
    o[0] = uint(acc);
    o[1] = uint(acc >> 32u) * 100u + uint(cnt);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 v = reinterpret_cast<device const uint4 *>(b)[2u + c];
    ulong2 w = as_type<ulong2>(v);
    o[0] = uint(w.x) * 3u + uint(w.x >> 32u) * 7u;
    o[1] = uint(w.y) * 5u + uint(w.y >> 32u) * 11u;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(0x01234567u + (c << 28u)) << 32u) | ulong(0x12345000u + (c << 12u));
    o[0] = uint(popcount(v)) * 10000u + uint(clz(v)) * 100u + uint(ctz(v));
    o[1] = uint(v >> 32u) ^ uint(v);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(0x89ABCDEFu + b[c]) << 32u) | ulong(0x01234567u);
    ulong r = rotate(v, ulong(c + 13u));
    o[0] = uint(r);
    o[1] = uint(r >> 32u);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(b[50u + c]) << 32u) | ulong(b[20]);
    ulong q = v / ulong(97u);
    ulong rem = v % ulong(97u);
    o[0] = uint(q);
    o[1] = uint(q >> 32u) * 1000u + uint(rem);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = (ulong(b[30u + c]) << 32u) | ulong(0xFFFFFFFFu);
    ulong y = ulong(b[31]) << 32u;
    ulong lo = min(x, y);
    ulong hi = max(x, y);
    o[0] = uint(lo >> 32u) * 10u + (uint(lo) == 0xFFFFFFFFu ? 1u : 0u);
    o[1] = uint(hi >> 32u) * 10u + (uint(hi) == 0xFFFFFFFFu ? 1u : 0u);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong v = (ulong(1u) << 60u) | (ulong(1u) << (37u + c));
    float f = float(v);
    float diff = f - float(ulong(1u) << 60u);
    o[0] = as_type<uint>(f);
    o[1] = uint(diff / float(ulong(1u) << 37u)) + b[c] * 100u;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Wide *p = reinterpret_cast<device Wide *>(s);
    for (uint i = 0u; i < 4u; i++) {
        p[i].v = (ulong(b[40u + i]) << 32u) | ulong(a[10u + i * 7u]);
        p[i].tag = 7000u + i * 111u + c;
    }
    device Wide *q = reinterpret_cast<device Wide *>(s + c * 16u);
    o[0] = uint(q->v) + q->tag;
    o[1] = uint(q->v >> 32u) ^ q->tag;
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

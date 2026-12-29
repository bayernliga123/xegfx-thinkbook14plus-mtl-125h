// intops: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{87u,113u},{94u,120u},{101u,127u},{108u,4294967174u}}},
{"q02",{{4294936879u,35119u},{4294949896u,48136u},{4294964913u,63153u},{14634u,14634u}}},
{"q03",{{1110u,2147481631u},{1111u,2147380631u},{1112u,2147279631u},{1113u,2147178631u}}},
{"q04",{{4171412363u,2023928715u},{4294460548u,7881860u},{4294965222u,30694u},{4294967287u,119u}}},
{"q05",{{4252085149u,494u},{4256195149u,496u},{4259395149u,398u},{4261955149u,296u}}},
{"q06",{{3828514384u,3087438090u},{3813616097u,2919339042u},{3804466715u,2755896606u},{3801066237u,2597110784u}}},
{"q07",{{3291543713u,1505136900u},{2989253622u,1907427991u},{2652963531u,2343719082u},{2282673440u,2814010173u}}},
{"q08",{{1618745583u,2698259271u},{892897551u,2011993206u},{243592519u,1478813141u},{1818314135u,1098719076u}}},
{"q09",{{1100u,255u},{1101u,256u},{1102u,257u},{1103u,258u}}},
{"q10",{{263454852u,23148816u},{3069837335u,827336993u},{520913140u,22292530u},{3829547107u,292562755u}}},
{"q11",{{2781024251u,222222u},{2781085387u,4294713554u},{2785000995u,27027u},{2817751611u,4294823664u}}},
{"q12",{{1183250466u,2398539769u},{1128108323u,4019387567u},{4287140257u,3741207601u},{608751852u,1059075578u}}},
{"q13",{{2909765632u,2032764631u},{3027664896u,2098299631u},{3145564167u,2147450880u},{3263137294u,2147450880u}}},
{"q14",{{3899150001u,7582705u},{3699150001u,119928383u},{3499150001u,232274061u},{3299150001u,344619739u}}},
{"q15",{{3407616u,13486848u},{859045632u,869124915u},{1714683648u,1724762982u},{2570321664u,2580401049u}}},
{"q16",{{320034u,4227860432u},{514036u,4223681088u},{130053u,4219487408u},{710040u,4211098912u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar u = a[20 + c];
    char ch = char(a[30 + c]);
    o[0] = uint(uchar(uint(u) + 200u));
    o[1] = uint(int(char(int(ch) - 100)));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short x = short(b[5 + c]);
    short y = short(7u + c);
    short p = short(int(x) * int(y));
    o[0] = uint(int(p));
    o[1] = uint(ushort(p));
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int neg = -int(b[2 + c]);
    uint big = 0x80000000u + c * 100000u;
    o[0] = (uint(neg) > big ? 1000u : 0u) + (int(big) < neg ? 100u : 0u) + (big > 2000000000u ? 10u : 0u) + c;
    o[1] = uint(neg) - big;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = b[10 + c] & 31u;
    int x = -int(b[20 + c]) * 12345;
    o[0] = uint(x >> int(n));
    o[1] = uint(x) >> n;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = -int(b[30 + c]);
    int y = 7 + int(c);
    int m = -2147483647 - 1;
    o[0] = uint((x / y) * 10000 + m / (1000000 + int(c)));
    o[1] = uint(((x % y) + 16) * 32 + ((m % (7 + int(c))) + 16));
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = -int(b[10 + c]) * 100000;
    int y = 2000000000 - int(c) * 123456789;
    o[0] = uint(mulhi(x, y));
    o[1] = mulhi(uint(x), 0xF0000000u - c * 100000000u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = int(b[5 + c]) * 1000 + 123;
    o[0] = uint(mad24(x, -200 - int(c) * 17, int(b[1 + c])));
    o[1] = mul24(uint(x), 300u + c * 17u);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = (ulong(b[20 + c]) << 32) | ulong(b[30 + c]);
    ulong p = x * ulong(1234567u + c * 76543u);
    o[0] = uint(p >> 33);
    o[1] = uint(p);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int neg = -int(b[3 + c]) * 100000;
    long x = long(neg);
    long y = (long(1) << 40) + (long(c) << 32);
    o[0] = (x < long(0) ? 1000u : 0u) + (y > long(0xFFFFFFFFu) ? 100u : 0u) + (x + y > y ? 10u : 0u) + c;
    o[1] = uint((y + x) >> 32);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (0x80000000u >> c) | (b[7 + c] << (c + 1u));
    ushort h = ushort((uint(a[40 + c]) << 8) | uint(a[41 + c]));
    uchar u = a[50 + c];
    o[0] = reverse_bits(x) ^ (uint(reverse_bits(h)) << 16) ^ uint(reverse_bits(u)) ^ uint(popcount(u));
    o[1] = uint(clz(x)) | (uint(ctz(x)) << 4) | (uint(popcount(x)) << 8) | (uint(clz(h)) << 12) | (uint(ctz(h)) << 16) | (uint(popcount(h)) << 20) | (uint(clz(u)) << 24) | (uint(ctz(u)) << 28);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0xA5C33C5Au ^ b[15 + c];
    uint off = 3u + c * 5u;
    o[0] = insert_bits(x, 0x1FFu - c, off, 9u);
    o[1] = uint(extract_bits(int(x), off, 9u) * 1000 + int(extract_bits(x, off, 9u)));
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0x12345678u ^ b[25 + c];
    uint n = 5u + c * 7u;
    int y = -int(b[35 + c]) * 12345;
    o[0] = rotate(x, n);
    o[1] = uint(rotate(y, int(n) + 1));
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar au = addsat(a[10 + c], uchar(100));
    uchar su = subsat(a[10 + c], uchar(80));
    char ac = addsat(char(a[80 + c]), char(60));
    char sc = subsat(char(a[30 + c]), char(100));
    short ash = addsat(short(b[5 + c]), short(26000));
    short ssh = subsat(short(-int(b[5 + c])), short(26000));
    o[0] = (uint(au) << 24) | (uint(uchar(ac)) << 16) | (uint(uchar(sc)) << 8) | uint(su);
    o[1] = (uint(ushort(ash)) << 16) | uint(ushort(ssh));
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[12 + c] * 100000u;
    uint y = 3000000001u - c * 100000000u;
    int ix = -int(b[12 + c]) * 100000;
    int iy = 1000000000 + int(c) * 12345678;
    o[0] = hadd(x, y) + absdiff(x, y);
    o[1] = rhadd(x, y) + absdiff(ix, iy);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 v = float4(0.0f, 1.0f, 0.2f, float(c) * 0.2f);
    uint p = pack_float_to_unorm4x8(v);
    float4 w = unpack_unorm4x8_to_float(p);
    uchar4 bytes = as_type<uchar4>(p);
    ushort2 halves = as_type<ushort2>(p);
    o[0] = p;
    o[1] = (pack_float_to_unorm4x8(w) ^ as_type<uint>(uchar4(bytes.w, bytes.z, bytes.y, bytes.x))) + uint(halves.x);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 x = uint4(b[c], b[c + 4u], b[c + 8u], b[c + 12u]);
    uint4 y = uint4(100000u, 200000u, 300000u, 400000u) + c;
    bool4 cond = bool4((c & 1u) == 0u, c < 2u, (a[100u + c] & 1u) == 0u, c == 3u);
    uint4 sel = select(x, y, cond);
    ulong fb = as_type<ulong>(float2(1.0f, -2.0f + 0.5f * float(c)));
    float2 f = as_type<float2>(fb);
    half2 h = as_type<half2>(as_type<uint>(half2(half(c), 1.0h)));
    o[0] = sel.x + sel.y + sel.z + sel.w;
    o[1] = uint(fb >> 32) + uint(f.y * -1000.0f) + as_type<uint>(h) + uint(float(h.x) * 100.0f);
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

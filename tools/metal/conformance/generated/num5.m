// num5: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{134809866u,36u},{252253969u,64u},{369698072u,92u},{487142175u,120u}}},
{"q02",{{987917u,47u},{1316369u,59u},{1644821u,71u},{1973273u,83u}}},
{"q03",{{79u,3u},{76u,12u},{73u,21u},{70u,30u}}},
{"q04",{{265u,135004417u},{2064u,135006216u},{3863u,135008015u},{5662u,135009814u}}},
{"q05",{{13u,17u},{41u,41u},{99u,77u},{199u,125u}}},
{"q06",{{11531u,283u},{13316u,388u},{15101u,493u},{16886u,598u}}},
{"q07",{{1759u,1758u},{2326u,2325u},{2893u,2892u},{3460u,3459u}}},
{"q08",{{100u,17u},{104u,201u},{109u,136u},{114u,21u}}},
{"q09",{{18u,630u},{24u,840u},{30u,1050u},{36u,1260u}}},
{"q10",{{456738206u,1229719627u},{1403999866u,173905757u},{1949204815u,227893396u},{4010478371u,2262651100u}}},
{"q11",{{3848375536u,574019727u},{1824968721u,841262137u},{4096529202u,1108504546u},{2073122387u,1375746956u}}},
{"q12",{{4098u,18u},{83892227u,32u},{268509187u,52u},{453060611u,71u}}},
{"q13",{{33685763u,1u},{50528771u,3u},{67437573u,1u},{84280581u,3u}}},
{"q14",{{510274632u,510274632u},{2666179784u,2666179784u},{1578789928u,1578789928u},{3734695080u,3734695080u}}},
{"q15",{{199428u,1049864u},{265221u,543248u},{331014u,316448u},{396807u,256064u}}},
{"q16",{{86u,8u},{84u,5u},{81u,9u},{79u,6u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Complex { float re; float im; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x4 m(float4(1, 2, 0, 1), float4(0, 1, 3, 0), float4(2, 0, 1, 1), float4(1, 1, 0, 2));
    float4 r = m * float4(float(a[c]), 2, 3, 1);
    o[0] = uint(r.x) | (uint(r.y) << 8) | (uint(r.z) << 16) | (uint(r.w) << 24);
    o[1] = uint(r.x + r.y + r.z + r.w);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3x3 ma(float3(1, 2, 0), float3(0, 3, 1), float3(2, 1, 1));
    float3x3 mb(float3(2, 1, 0), float3(1, 0, 2), float3(0, 2, 1));
    float3 r = (transpose(ma) * mb) * float3(float(c + 1), 1, 2);
    o[0] = uint(r.x) | (uint(r.y) << 8) | (uint(r.z) << 16);
    o[1] = uint(r.x + r.y + r.z);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Complex z = {float(1 + c), 2.0f};
    Complex f[3] = {{2.0f, -1.0f}, {0.0f, 3.0f}, {1.0f, 1.0f}};
    for (uint k = 0; k < 3; k++) {
        Complex w = {z.re * f[k].re - z.im * f[k].im, z.re * f[k].im + z.im * f[k].re};
        z = w;
    }
    o[0] = uint(int(z.re) + 100);
    o[1] = uint(int(z.im));
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Complex x0 = {float(a[c]), 0.0f};
    Complex x1 = {1.0f, 0.0f};
    Complex x2 = {2.0f, 0.0f};
    Complex x3 = {3.0f, 0.0f};
    Complex e0 = {x0.re + x2.re, 0.0f};
    Complex e1 = {x0.re - x2.re, 0.0f};
    Complex d0 = {x1.re + x3.re, 0.0f};
    Complex d1 = {x1.re - x3.re, 0.0f};
    Complex tw[4] = {{1.0f, 0.0f}, {0.0f, -1.0f}, {-1.0f, 0.0f}, {0.0f, 1.0f}};
    Complex t1 = {tw[1].re * d1.re - tw[1].im * d1.im, tw[1].re * d1.im + tw[1].im * d1.re};
    Complex t2 = {tw[2].re * d0.re - tw[2].im * d0.im, tw[2].re * d0.im + tw[2].im * d0.re};
    Complex t3 = {tw[3].re * d1.re - tw[3].im * d1.im, tw[3].re * d1.im + tw[3].im * d1.re};
    Complex X0 = {e0.re + d0.re, e0.im + d0.im};
    Complex X1 = {e1.re + t1.re, e1.im + t1.im};
    Complex X2 = {e0.re + t2.re, e0.im + t2.im};
    Complex X3 = {e1.re + t3.re, e1.im + t3.im};
    o[0] = uint(int(X0.re)) | (uint(int(X2.re)) << 8);
    o[1] = uint(int(X1.re)) | (uint(int(X3.re)) << 8) | (uint(int(X1.im) + 10) << 16) | (uint(int(X3.im) + 10) << 24);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = float(c + 2);
    float coeff[4] = {2.0f, -3.0f, 5.0f, -1.0f};
    float dcoeff[3] = {6.0f, -6.0f, 5.0f};
    float p = 0.0f;
    float d = 0.0f;
    for (uint k = 0; k < 4; k++) p = p * x + coeff[k];
    for (uint k = 0; k < 3; k++) d = d * x + dcoeff[k];
    o[0] = uint(p);
    o[1] = uint(d);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float y = 0.0f;
    float mid = 0.0f;
    for (uint k = 0; k < 8; k++) {
        y = 0.5f * y + float(a[k + c]);
        if (k == 3) mid = y;
    }
    o[0] = uint(y * 128.0f);
    o[1] = uint(mid * 8.0f);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = 794 + 256 * int(c);
    int y = 567;
    o[0] = uint((x * y + 128) >> 8);
    o[1] = uint((x * y) >> 8);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = b[c + 10];
    uint x = n;
    uint y = (x + 1) / 2;
    while (y < x) {
        x = y;
        y = (x + n / x) / 2;
    }
    o[0] = x;
    o[1] = n - x * x;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint u = 126 + 42 * c;
    uint v = 90 + 30 * c;
    uint x = u;
    uint y = v;
    while (y != 0) {
        uint t = x % y;
        x = y;
        y = t;
    }
    o[0] = x;
    o[1] = u / x * v;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong mod = 4294967291u;
    ulong bases[2] = {(ulong)(12345u + c), (ulong)98765u};
    uint exps[2] = {6789u, 1234u + c};
    ulong res[2] = {0, 0};
    for (uint k = 0; k < 2; k++) {
        ulong r = 1;
        ulong base = bases[k] % mod;
        uint e = exps[k];
        while (e > 0) {
            if (e & 1u) r = r * base % mod;
            base = base * base % mod;
            e >>= 1;
        }
        res[k] = r;
    }
    o[0] = uint(res[0]);
    o[1] = uint(res[1]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint aLo = 0x9abcdef0u + c;
    uint aHi = 0x12345678u;
    uint bLo = 0x87654321u;
    uint bHi = 0x0fedcba9u;
    ulong ll = (ulong)aLo * (ulong)bLo;
    ulong lh = (ulong)aLo * (ulong)bHi;
    ulong hl = (ulong)aHi * (ulong)bLo;
    ulong prod = ll + ((lh + hl) << 32);
    o[0] = uint(prod);
    o[1] = uint(prod >> 32);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float t = float(c) * 0.25f;
    uint cl = uint(clamp(t + 0.5f, 0.25f, 0.75f) * 4.0f);
    uint mx = uint(mix(16.0f, 48.0f, t));
    uint st = uint(step(0.5f, t));
    uint sm = uint(smoothstep(0.0f, 1.0f, t) * 32.0f);
    o[0] = cl | (mx << 8) | (st << 16) | (sm << 24);
    o[1] = cl + mx + st + sm;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = float(c) * 1.5f - 2.75f;
    o[0] = uint(int(sign(x)) + 4) | (uint(int(floor(x)) + 4) << 8) | (uint(int(ceil(x)) + 4) << 16) | (uint(int(trunc(x)) + 4) << 24);
    o[1] = uint(fract(x) * 4.0f);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0x12345678u + c * 0x01010101u;
    uint r = 0;
    for (uint k = 0; k < 32; k++) r = (r << 1) | ((x >> k) & 1u);
    o[0] = r;
    o[1] = reverse_bits(x);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (1u << (3u + c)) | (1u << (20u - c)) | (0x5u << (8u + c)) | (((1u << c) - 1u) << 14u);
    o[0] = uint(popcount(x)) | (uint(clz(x)) << 8) | (uint(ctz(x)) << 16);
    o[1] = x;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = -100 - 17 * int(c);
    int y = 7;
    o[0] = uint(x / y + 100);
    o[1] = uint(x % y + 10);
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

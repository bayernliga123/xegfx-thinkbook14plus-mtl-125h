// mw6buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{11945u,223u},{22417u,461u},{18041u,187u},{20065u,425u}}},
{"q02",{{14038u,139u},{12786u,1142u},{11766u,2161u},{10018u,3160u}}},
{"q03",{{3142u,10879u},{3477u,11403u},{3044u,12951u},{3379u,13475u}}},
{"q04",{{1205u,366u},{2305u,60u},{3405u,266u},{4505u,472u}}},
{"q05",{{45215u,19037u},{100215u,41044u},{155215u,63051u},{210215u,85058u}}},
{"q06",{{990340u,111247u},{970340u,109254u},{950340u,107261u},{930340u,105268u}}},
{"q07",{{2602112u,71239u},{2628608u,73398u},{2630624u,75493u},{2640480u,77460u}}},
{"q08",{{152595u,69309u},{330696u,14283u},{245885u,90841u},{292146u,35815u}}},
{"q09",{{169360u,42294u},{156117u,19677u},{158874u,29060u},{129631u,6443u}}},
{"q10",{{198270u,33080u},{210270u,34157u},{222270u,35234u},{234270u,36055u}}},
{"q11",{{5281u,630u},{8441u,1434u},{9553u,702u},{10921u,226u}}},
{"q12",{{28164u,15044u},{64964u,32251u},{101764u,49458u},{138564u,66665u}}},
{"q13",{{112899u,72155u},{163129u,82162u},{198031u,92169u},{278197u,102176u}}},
{"q14",{{21767u,348u},{23162u,26u},{23789u,216u},{24928u,406u}}},
{"q15",{{116424u,1641u},{320170u,103365u},{326796u,73761u},{332910u,44157u}}},
{"q16",{{19782u,36896u},{53861u,33577u},{54404u,30002u},{88227u,26683u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Box { uint v[16]; ushort w[16]; uchar u[16]; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint step = c + 1u; device const uchar *p = a + c; uint sum = 0u;
    for (uint i = 0u; i < 16u; i++) { sum += uint(*p) * (i + 1u); p += step; }
    o[0] = sum + b[2u]; o[1] = uint(*p) + uint(*(p - 1));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 20u + c * 3u; device uchar *q = s + c;
    for (uint i = 0u; i < 24u; i++) { *q++ = uchar(*p++ ^ uchar(i * 5u + c)); }
    uint sum = 0u; device uchar *r = s + c;
    for (uint i = 0u; i < 24u; i++) { sum += uint(*r++) << (i & 3u); }
    o[0] = sum; o[1] = uint(*p) + uint(s[c + 23u]) + b[c];
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint step = c + 1u; device const uchar *p = a + 120u + c; uint sum = 0u;
    for (uint i = 0u; i < 18u; i++) { sum += uint(*p) + i * 7u; p -= step; }
    p += 1; o[0] = sum; o[1] = uint(*p) * 3u + uint(*(p + 2)) + b[10u + c];
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uchar t[64];
    for (uint i = 0u; i < 64u; i++) t[i] = uchar(a[i + c] + uchar(i));
    uint step = c + 2u; thread uchar *p = t + 1u; uint sum = 0u;
    for (uint i = 0u; i < 12u; i++) { sum += uint(*p); p += step; }
    p -= 1; o[0] = sum + b[c]; o[1] = uint(*p) + uint(*(p - 3));
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint step = c + 1u; device const uint *p = b + c; uint sum = 0u;
    for (uint i = 0u; i < 10u; i++) { sum += *p + i; p += step; }
    o[0] = sum; o[1] = *p + *(p - 1) + uint(a[c]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 40u - c; uint sum = 0u;
    for (uint i = 0u; i < 20u; i++) { sum += *p++; }
    p -= 1; uint last = *p; p -= 7;
    o[0] = sum; o[1] = last + *p + uint(a[30u + c]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[32];
    for (uint i = 0u; i < 32u; i++) t[i] = b[i + c] ^ (i * 12345u);
    thread uint *p = t + 28u; uint sum = 0u;
    for (uint i = 0u; i < 14u; i++) { sum += *p; p -= 2; }
    p += 1; o[0] = sum; o[1] = *p + *(p + 4) + uint(a[c * 9u]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread ushort t[40];
    for (uint i = 0u; i < 40u; i++) t[i] = ushort(uint(a[2u * i + c]) | (uint(a[2u * i + 1u + c]) << 8));
    uint step = c + 1u; thread ushort *p = t + c; uint sum = 0u;
    for (uint i = 0u; i < 9u; i++) { sum += uint(*p); p += step; }
    o[0] = sum; o[1] = uint(*p) + uint(*(p - 1)) + b[3u + c];
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort *w = reinterpret_cast<device ushort *>(s);
    device ushort *p = w;
    for (uint i = 0u; i < 48u; i++) { *p++ = ushort(b[i & 15u] + i * 257u + c); }
    uint step = c + 2u; device ushort *q = w + 47u; uint sum = 0u;
    for (uint i = 0u; i < 9u; i++) { sum += uint(*q); q -= step; }
    o[0] = sum; o[1] = uint(*q) + uint(*(q + 1)) + uint(a[50u + c]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = reinterpret_cast<device uint *>(s);
    device uint *p = w + c;
    for (uint i = 0u; i < 12u; i++) { *p = b[i * 3u + c] + i; p += 2; }
    device uint *q = w + c; uint sum = 0u;
    for (uint i = 0u; i < 12u; i++) { sum += *q; q += 2; }
    o[0] = sum; o[1] = *(q - 2) + uint(a[7u + c * 11u]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint step = c + 1u; device const uchar *p = a + c; device const uchar *q = a + 140u - c; uint sum = 0u;
    for (uint i = 0u; i < 16u; i++) { sum += uint(*p) * 3u + uint(*q); p += step; q -= step; }
    o[0] = sum + b[c]; o[1] = uint(*p) + uint(*q) * 5u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[36]; thread uint u[36];
    for (uint i = 0u; i < 36u; i++) { t[i] = b[i] + c * 100u; u[i] = 0u; }
    thread uint *p = t + c; thread uint *q = u + 35u - c; uint step = c + 1u;
    for (uint i = 0u; i < 8u; i++) { *q = *p + i; p += step; q -= step; }
    uint sum = 0u; thread uint *r = u;
    for (uint i = 0u; i < 36u; i++) sum += *r++;
    o[0] = sum; o[1] = *p + *(q + step) + uint(a[c]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 2u + c; device const uint *q = b + 60u - c; uint step = c + 2u; uint sum = 0u;
    for (uint i = 0u; i < 10u; i++) { sum += *p ^ (*q >> 3); p += step; q -= 1; }
    o[0] = sum; o[1] = *p + *q + uint(a[90u + c]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint step = c + 1u; device const uchar *p = a + 10u; device uchar *q = s + 200u;
    for (uint i = 0u; i < 14u; i++) { *q = uchar(*p + uchar(i + c)); p += step; q -= 3; }
    uint sum = 0u; device uchar *r = s + 200u;
    for (uint i = 0u; i < 14u; i++) { sum += uint(*r); r -= 3; }
    o[0] = sum + b[20u + c]; o[1] = uint(*p) + uint(*(r + 3));
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread ushort t[48]; thread ushort u[48];
    for (uint i = 0u; i < 48u; i++) { t[i] = ushort(uint(a[i + c * 2u]) * 257u + i); u[i] = ushort(0u); }
    thread ushort *p = t + 47u; thread ushort *q = u + c; uint step = c + 1u;
    for (uint i = 0u; i < 11u; i++) { *q = ushort(*p + ushort(i)); p -= step; q += 2; }
    uint sum = 0u; thread ushort *r = u + c;
    for (uint i = 0u; i < 11u; i++) { sum += uint(*r); r += 2; }
    o[0] = sum; o[1] = uint(*p) + uint(*(q - 2)) + b[c];
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread Box box;
    for (uint i = 0u; i < 16u; i++) { box.v[i] = b[i + c] + i; box.w[i] = ushort(uint(a[i * 3u + c]) * 131u); box.u[i] = a[100u + i + c]; }
    thread uint *p = box.v; thread ushort *q = box.w + 15u; thread uchar *r = box.u + c; uint step = c + 1u; uint sum = 0u;
    for (uint i = 0u; i < 3u; i++) { sum += *p + uint(*q) + uint(*r); p += step; q -= step; r += 2; }
    o[0] = sum; o[1] = *p + uint(*q) + uint(*r) + uint(s[0]);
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

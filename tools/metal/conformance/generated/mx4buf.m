// mx4buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{13011u,19703u},{13070u,19686u},{13061u,19689u},{13136u,19608u}}},
{"q02",{{26302u,56639u},{32450u,73043u},{30518u,64751u},{36546u,69139u}}},
{"q03",{{21955u,2390u},{21906u,2220u},{21857u,2203u},{21808u,2238u}}},
{"q04",{{58330u,6641u},{58337u,6593u},{58344u,6710u},{58351u,6822u}}},
{"q05",{{19467u,11331u},{19339u,11445u},{19379u,11431u},{19483u,11417u}}},
{"q06",{{41230u,16055u},{41216u,20031u},{47418u,15403u},{47472u,19443u}}},
{"q07",{{12413u,3307u},{15031u,3287u},{12461u,3282u},{15107u,3294u}}},
{"q08",{{55578u,7399u},{54583u,7399u},{53592u,7374u},{60777u,7381u}}},
{"q09",{{104293u,211233u},{104157u,211667u},{104293u,211261u},{104349u,211247u}}},
{"q10",{{34992u,642424u},{36009u,642686u},{36994u,642884u},{38043u,643082u}}},
{"q11",{{8517u,6320u},{8582u,6274u},{8631u,6300u},{8312u,6254u}}},
{"q12",{{60232u,21416u},{61264u,21676u},{58328u,21844u},{58464u,19040u}}},
{"q13",{{38457u,33471u},{38506u,33450u},{38583u,33477u},{38632u,33500u}}},
{"q14",{{57554u,19130u},{59325u,16885u},{64500u,16600u},{65375u,18187u}}},
{"q15",{{12136u,5699u},{11027u,5778u},{11454u,5778u},{11881u,5779u}}},
{"q16",{{61898u,23759u},{60886u,23752u},{59870u,23733u},{58722u,23726u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct P2 { uint x; uint y; };
struct P3 { uint x; uint y; uint z; };
struct W2 { ushort x; ushort y; uint z; };
struct B3 { uchar x; uchar y; ushort z; uint w; };
struct I2 { int x; int y; };
struct V2 { uint2 v; uint tag; };
struct Nest { P2 inr; uint tag; };
struct HoldP2 { P2 v[4]; uint tail; };
struct HoldP3 { P3 v[3]; uint tail; };
struct HoldW2 { W2 v[5]; uint tail; };
struct HoldB3 { B3 v[6]; uint tail; };
struct HoldI2 { I2 v[4]; uint tail; };
struct HoldV2 { V2 v[4]; uint tail; };
struct HoldNest { Nest v[4]; uint tail; };
struct HoldP3Wide { P3 v[5]; uint tail; };
__attribute__((noinline)) uint h_p2(thread P2 *p, uint seed) {
    uint r = p[0].x + p[1].y * 3u + p[3].y * 5u + seed;
    p[0].y += r & 255u;
    p[1].x ^= seed + 17u;
    p[3].x = r ^ 0x5a5au;
    return r;
}
__attribute__((noinline)) uint h_p3(thread P3 *p, uint seed) {
    uint r = p[0].z + p[1].x * 7u + p[2].y * 11u + seed;
    p[0].x += seed;
    p[1].z = r & 1023u;
    p[2].z ^= r >> 3;
    return r;
}
__attribute__((noinline)) uint h_w2(thread W2 *p, uint seed) {
    uint r = uint(p[0].x) + uint(p[1].y) * 3u + p[4].z + seed;
    p[0].y = ushort(uint(p[0].y) + (r & 63u));
    p[1].x = ushort(uint(p[1].x) ^ (seed & 255u));
    p[4].x = ushort(r);
    return r;
}
__attribute__((noinline)) uint h_b3(thread B3 *p, uint seed) {
    uint r = uint(p[0].x) + uint(p[1].z) * 3u + p[5].w + seed;
    p[0].y = uchar(uint(p[0].y) + (r & 31u));
    p[1].x = uchar(uint(p[1].x) ^ (seed & 63u));
    p[5].z = ushort(r >> 2);
    return r;
}
__attribute__((noinline)) uint h_i2(thread I2 *p, uint seed) {
    int r = p[0].x + p[1].y * 3 + p[2].y * 5 + int(seed & 31u);
    p[0].y += r & 63;
    p[1].x -= int(seed & 15u);
    p[2].x = r ^ 12345;
    return uint(r + 100000);
}
__attribute__((noinline)) uint h_v2(thread V2 *p, uint seed) {
    uint r = p[0].v.x + p[1].v.y * 3u + p[3].tag * 7u + seed;
    p[0].v.y += r & 127u;
    p[1].tag ^= seed + 9u;
    p[3].v.x = r ^ 0x1234u;
    return r;
}
__attribute__((noinline)) uint h_nest(thread Nest *p, uint seed) {
    uint r = p[0].inr.x + p[1].tag * 3u + p[2].inr.y * 9u + seed;
    p[0].tag += r & 255u;
    p[1].inr.y ^= seed + 33u;
    p[2].tag = r ^ 0x77u;
    return r;
}
__attribute__((noinline)) uint h_p2_far(thread P2 *p, uint seed) {
    uint r = p[0].y + p[1].x * 13u + p[7].x * 3u + seed;
    p[0].x += seed * 2u + 1u;
    p[1].y = r & 4095u;
    p[7].y ^= r >> 4;
    return r;
}
__attribute__((noinline)) uint h_p3_far(thread P3 *p, uint seed) {
    uint r = p[0].y + p[1].z * 5u + p[4].z * 3u + seed;
    p[0].z ^= seed + 77u;
    p[1].y += r & 511u;
    p[4].x = r ^ 0x99u;
    return r;
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    P2 arr[4];
    for (uint i = 0u; i < 4u; i++) { arr[i].x = uint(a[10u + i + c]) + b[5u + i]; arr[i].y = uint(a[30u + i]) ^ (b[20u + i] & 255u); }
    uint r = h_p2((thread P2 *)(&arr), uint(a[50u + c]) + c);
    o[0] = r + arr[0].y * 3u + arr[1].x;
    o[1] = arr[3].x ^ arr[2].y ^ uint(s[0]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldP2 h;
    for (uint i = 0u; i < 4u; i++) { h.v[i].x = b[8u + i + c] & 4095u; h.v[i].y = uint(a[40u + i * 3u]); }
    h.tail = b[30u + c];
    uint r = h_p2((thread P2 *)(&h), uint(a[60u + c]) * 2u + 1u);
    o[0] = r ^ h.v[0].y ^ h.tail;
    o[1] = h.v[1].x + h.v[3].x * 3u + uint(s[1]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    P3 arr[3];
    for (uint i = 0u; i < 3u; i++) { arr[i].x = uint(a[11u + i * 5u + c]); arr[i].y = b[12u + i] & 2047u; arr[i].z = uint(a[70u + i]) + c * 10u; }
    uint r = h_p3((thread P3 *)(&arr), b[40u + c] & 255u);
    o[0] = r + arr[0].x * 7u + arr[1].z;
    o[1] = arr[2].z ^ arr[2].x ^ uint(s[2]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldP3 h;
    for (uint i = 0u; i < 3u; i++) { h.v[i].x = b[3u + i] & 1023u; h.v[i].y = uint(a[21u + i + c]); h.v[i].z = uint(a[80u + i * 2u]); }
    h.tail = uint(a[90u + c]) + b[50u];
    uint r = h_p3((thread P3 *)(&h.v), uint(a[33u + c]) + 5u);
    o[0] = r ^ h.v[1].z ^ h.tail;
    o[1] = h.v[0].x + h.v[2].z * 5u + uint(s[3]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    W2 arr[5];
    for (uint i = 0u; i < 5u; i++) { arr[i].x = ushort(uint(a[14u + i + c]) + i * 100u); arr[i].y = ushort(b[6u + i] & 4095u); arr[i].z = b[25u + i] & 8191u; }
    uint r = h_w2((thread W2 *)(&arr), uint(a[55u + c]));
    o[0] = r + uint(arr[0].y) * 3u + uint(arr[1].x);
    o[1] = uint(arr[4].x) ^ arr[4].z ^ arr[2].z ^ uint(s[4]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldW2 h;
    for (uint i = 0u; i < 5u; i++) { h.v[i].x = ushort(b[9u + i + c] & 2047u); h.v[i].y = ushort(uint(a[44u + i])); h.v[i].z = uint(a[100u + i]) * 7u; }
    h.tail = b[44u + c];
    thread HoldW2 *hp = &h;
    uint r = h_w2((thread W2 *)hp, uint(a[66u + c]) + 3u);
    o[0] = r ^ uint(h.v[0].y) ^ h.tail;
    o[1] = uint(h.v[1].x) + uint(h.v[4].x) * 5u + uint(s[5]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    B3 arr[6];
    for (uint i = 0u; i < 6u; i++) { arr[i].x = a[15u + i + c]; arr[i].y = a[35u + i]; arr[i].z = ushort(b[7u + i] & 4095u); arr[i].w = b[28u + i] & 16383u; }
    uint r = h_b3((thread B3 *)(&arr), uint(a[77u + c]));
    o[0] = r + uint(arr[0].y) * 11u + uint(arr[1].x);
    o[1] = uint(arr[5].z) ^ arr[5].w ^ uint(arr[3].z) ^ uint(s[6]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldB3 h;
    for (uint i = 0u; i < 6u; i++) { h.v[i].x = a[18u + i * 2u]; h.v[i].y = a[48u + i + c]; h.v[i].z = ushort(uint(a[110u + i]) * 3u); h.v[i].w = b[15u + i] & 8191u; }
    h.tail = b[55u + c];
    thread B3 (*pa)[6] = &h.v;
    uint r = h_b3((thread B3 *)pa, uint(a[88u + c]) + 7u);
    o[0] = r ^ uint(h.v[0].y) ^ h.tail;
    o[1] = uint(h.v[1].x) + uint(h.v[5].z) * 7u + uint(s[7]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    I2 arr[4];
    for (uint i = 0u; i < 4u; i++) { arr[i].x = int(a[20u + i + c]) - 100; arr[i].y = int(b[10u + i] & 127u) - 60; }
    uint r = h_i2((thread I2 *)(&arr), uint(a[99u + c]));
    o[0] = r + uint(arr[0].y + 1000) * 3u + uint(arr[1].x + 1000);
    o[1] = uint(arr[2].x + 200000) ^ uint(arr[3].y + 1000) ^ uint(s[8]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldI2 h;
    for (uint i = 0u; i < 4u; i++) { h.v[i].x = int(a[25u + i * 3u]) - 120; h.v[i].y = int(a[65u + i + c]) - 90; }
    h.tail = b[35u + c] & 65535u;
    uint r1 = h_i2((thread I2 *)(&h), uint(a[105u + c]));
    uint r2 = h_i2((thread I2 *)(&h), uint(b[45u + c] & 63u));
    o[0] = r1 ^ r2 ^ h.tail;
    o[1] = uint(h.v[0].y + 2000) + uint(h.v[2].x + 200000) * 3u + uint(s[9]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    V2 arr[4];
    for (uint i = 0u; i < 4u; i++) { arr[i].v = uint2(uint(a[12u + i + c]), b[18u + i] & 2047u); arr[i].tag = uint(a[52u + i]) + i * 17u; }
    uint r = h_v2((thread V2 *)(&arr), uint(a[115u + c]));
    o[0] = r + arr[0].v.y * 3u + arr[1].tag;
    o[1] = arr[3].v.x ^ arr[2].v.y ^ uint(s[10]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldV2 h;
    for (uint i = 0u; i < 4u; i++) { h.v[i].v = uint2(b[22u + i] & 4095u, uint(a[42u + i])); h.v[i].tag = uint(a[82u + i + c]); }
    h.tail = b[58u + c];
    thread V2 (*pa)[4] = &h.v;
    uint r = h_v2((thread V2 *)pa, uint(a[125u + c]) + 11u);
    o[0] = r ^ h.v[0].v.y ^ h.tail;
    o[1] = h.v[1].tag + h.v[3].v.x * 3u + uint(s[11]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Nest arr[4];
    for (uint i = 0u; i < 4u; i++) { arr[i].inr.x = uint(a[16u + i + c]); arr[i].inr.y = b[26u + i] & 4095u; arr[i].tag = uint(a[56u + i]) * 5u; }
    uint r = h_nest((thread Nest *)(&arr), uint(a[135u + c]));
    o[0] = r + arr[0].tag * 3u + arr[1].inr.y;
    o[1] = arr[2].tag ^ arr[3].inr.x ^ uint(s[12]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldNest h;
    for (uint i = 0u; i < 4u; i++) { h.v[i].inr.x = b[32u + i] & 2047u; h.v[i].inr.y = uint(a[46u + i]); h.v[i].tag = uint(a[86u + i + c]); }
    h.tail = b[60u + c];
    uint r = h_nest((thread Nest *)(&h.v), uint(a[145u + c]) + 13u);
    o[0] = r ^ h.v[0].tag ^ h.tail;
    o[1] = h.v[1].inr.y + h.v[2].tag * 7u + uint(s[13]);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    P2 arr[8];
    for (uint i = 0u; i < 8u; i++) { arr[i].x = uint(a[22u + i * 2u + c]); arr[i].y = b[14u + i] & 8191u; }
    thread P2 (*pa)[8] = &arr;
    uint r = h_p2_far((thread P2 *)pa, uint(a[155u + c]));
    o[0] = r + arr[0].x * 9u + arr[1].y;
    o[1] = arr[7].y ^ arr[7].x ^ arr[4].y ^ uint(s[14]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HoldP3Wide h;
    for (uint i = 0u; i < 5u; i++) { h.v[i].x = uint(a[28u + i + c]); h.v[i].y = b[36u + i] & 4095u; h.v[i].z = uint(a[68u + i * 3u]) * 3u; }
    h.tail = b[62u - c];
    uint r1 = h_p3_far((thread P3 *)(&h), uint(a[165u + c]));
    uint r2 = h_p3_far((thread P3 *)(&h.v), uint(a[175u + c]) + 19u);
    o[0] = r1 ^ r2 ^ h.tail ^ h.v[0].z;
    o[1] = h.v[1].y + h.v[4].x * 3u + h.v[4].z + uint(s[15]);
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

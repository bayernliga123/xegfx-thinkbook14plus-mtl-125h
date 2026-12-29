// mw3buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{908289u,1676850u},{1000338u,2126850u},{1016387u,1976850u},{1032436u,1826850u}}},
{"q02",{{486786u,1033808u},{717565u,1495598u},{949134u,1728669u},{444001u,1266879u}}},
{"q03",{{403556u,1878425u},{303451u,2203425u},{406618u,2203425u},{476785u,1228425u}}},
{"q04",{{826982u,1020835u},{881577u,1283354u},{852172u,1025873u},{885767u,1158392u}}},
{"q05",{{247874u,1388950u},{246035u,1536779u},{268516u,1684608u},{243125u,1832437u}}},
{"q06",{{11239u,15999061u},{10717u,15538520u},{9223u,15077655u},{9189u,14682386u}}},
{"q07",{{10706u,9140u},{11561u,10148u},{14208u,11156u},{8687u,8132u}}},
{"q08",{{54190u,1744850u},{53536u,1744850u},{52882u,2194850u},{54020u,2044850u}}},
{"q09",{{744589u,1584833u},{657673u,1286833u},{685965u,1137833u},{683049u,1435833u}}},
{"q10",{{12707u,15781u},{14166u,17055u},{14785u,8089u},{14964u,4499u}}},
{"q11",{{555984u,2204613u},{527655u,2287650u},{499326u,2370687u},{470997u,2453724u}}},
{"q12",{{515286u,803306u},{553156u,924506u},{581042u,1045706u},{598512u,682106u}}},
{"q13",{{495709u,1196165u},{517903u,955779u},{520181u,1196165u},{566414u,1316358u}}},
{"q14",{{238690u,2178850u},{287782u,2478850u},{239946u,2328850u},{310798u,2628850u}}},
{"q15",{{1276167u,1618850u},{1302482u,1768850u},{1327517u,1918850u},{1327832u,1918850u}}},
{"q16",{{61264u,1690020u},{64760u,2092743u},{65696u,1959114u},{69192u,1962837u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct CellU { uint4 v; uint tag; };
struct CellS { ushort4 v; ushort tag; ushort pad; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(b[j], b[j + 16u], b[j + 32u], b[j + 48u]);
    uint i = 1u + (uint(a[11u + c * 29u]) & 3u);
    p[i].z = b[40u + c * 5u] + uint(a[90u + c]);
    o[0] = p[i].x * 3u + p[i].y * 5u + p[i].z * 7u + p[i].w * 11u;
    o[1] = p[i - 1u].x + p[i - 1u].w * 13u + p[i + 1u].y * 17u + p[i + 1u].z * 19u + i * 100000u;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(uint(a[j * 9u]), uint(a[j * 9u + 3u]) * 10u, b[j + 8u], b[j + 24u]);
    uint i = 2u + ((b[3u + c * 7u] >> 4u) & 3u);
    p[i].xw = uint2(b[50u + c], uint(a[150u + c * 11u]) * 257u + 9u);
    o[0] = p[i].x * 7u + p[i].y * 3u + p[i].z * 5u + p[i].w * 11u;
    o[1] = p[i - 1u].z * 13u + p[i + 1u].x * 17u + p[i + 1u].w * 19u + i * 200000u;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(b[j + 4u], b[j + 20u], b[j + 36u], b[j + 52u]);
    uint i = 1u + ((uint(a[30u + c * 19u]) >> 3u) & 3u);
    p[i].y = uint(a[70u + c * 13u]) * 31u + c * 1000u;
    p[i].w = p[i].y * 3u + p[i].x;
    o[0] = p[i].x + p[i].y * 9u + p[i].z * 4u + p[i].w * 6u;
    o[1] = p[i - 1u].y * 11u + p[i + 1u].w * 13u + p[i + 1u].x + i * 300000u;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort4 *p = (device ushort4 *)s;
    for (uint j = 0u; j < 16u; j++) p[j] = ushort4(ushort(b[j]), ushort(b[j + 16u]), ushort(b[j + 32u]), ushort(b[j + 48u]));
    uint i = 2u + ((uint(a[5u + c * 17u]) >> 2u) & 3u);
    p[i].y = ushort(uint(a[120u + c * 7u]) * 31u + c * 1000u);
    o[0] = uint(p[i].x) * 3u + uint(p[i].y) * 5u + uint(p[i].z) * 7u + uint(p[i].w) * 11u;
    o[1] = uint(s[i * 8u + 2u]) + uint(s[i * 8u + 3u]) * 256u + uint(p[i - 1u].w) * 13u + uint(p[i + 1u].x) * 17u + i * 100000u;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort4 *p = (device ushort4 *)s;
    for (uint j = 0u; j < 16u; j++) p[j] = ushort4(ushort(uint(a[j * 7u]) * 17u), ushort(b[j + 8u]), ushort(b[j + 24u]), ushort(b[j + 40u]));
    uint i = 3u + ((b[6u + c * 9u] >> 5u) & 3u);
    p[i].wz = ushort2(ushort(40000u + c * 111u), ushort(uint(a[180u + c * 9u]) * 19u));
    o[0] = uint(p[i].x) * 11u + uint(p[i].y) * 7u + uint(p[i].z) * 5u + uint(p[i].w) * 3u;
    o[1] = uint(p[i - 1u].x) * 13u + uint(p[i - 1u].z) + uint(p[i + 1u].y) * 17u + uint(p[i + 1u].w) * 19u + i * 100000u;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uchar4 *p = (device uchar4 *)s;
    for (uint j = 0u; j < 32u; j++) p[j] = uchar4(a[j], a[j + 32u], a[j + 64u], a[j + 96u]);
    uint i = 3u + ((b[2u + c * 11u] >> 3u) & 7u);
    p[i].x = uchar(uint(a[200u + c * 7u]) ^ 90u);
    o[0] = uint(p[i].x) * 3u + uint(p[i].y) * 5u + uint(p[i].z) * 7u + uint(p[i].w) * 11u + i * 1000u;
    o[1] = uint(s[i * 4u]) + uint(s[i * 4u + 1u]) * 256u + uint(s[i * 4u + 2u]) * 65536u + uint(p[i - 1u].w) * 13u + uint(p[i + 1u].y) * 17u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uchar4 *p = (device uchar4 *)s;
    for (uint j = 0u; j < 32u; j++) p[j] = uchar4(a[j + 128u], a[j + 160u], a[j + 192u], a[j + 224u]);
    uint i = 4u + ((uint(a[44u + c * 23u]) >> 4u) & 7u);
    p[i].zyx = uchar3(uchar(10u + c * 40u), uchar(uint(a[60u + c * 15u]) + 5u), uchar(200u - c * 30u));
    o[0] = uint(p[i].x) * 11u + uint(p[i].y) * 7u + uint(p[i].z) * 5u + uint(p[i].w) * 3u + i * 1000u;
    o[1] = uint(p[i - 1u].x) * 13u + uint(p[i - 1u].z) * 17u + uint(p[i + 1u].y) * 19u + uint(p[i + 1u].w) * 23u;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(b[j + 2u], b[j + 18u], b[j + 34u], b[j + 50u]);
    uint i = 1u + ((b[9u + c * 13u] >> 6u) & 3u);
    p[i].wzyx = uint4(1000u + c, 2000u + uint(a[33u + c * 21u]), 3000u + c * 7u, 4000u + uint(a[99u + c * 3u]));
    o[0] = p[i].x * 3u + p[i].y * 5u + p[i].z * 7u + p[i].w * 11u;
    o[1] = p[i - 1u].x * 13u + p[i - 1u].y + p[i + 1u].z * 17u + p[i + 1u].w * 19u + i * 100000u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort4 *p = (device ushort4 *)s;
    for (uint j = 0u; j < 16u; j++) p[j] = ushort4(ushort(b[j]), ushort(b[j + 16u]), ushort(b[j + 32u]), ushort(b[j + 48u]));
    uint i = 2u + ((uint(a[77u + c * 11u]) >> 1u) & 3u);
    p[i].x = ushort(uint(a[140u + c * 17u]) * 23u + 7u);
    p[i].z = ushort(uint(p[i].x) + uint(p[i].y) + c * 500u);
    o[0] = uint(p[i].x) * 5u + uint(p[i].y) * 3u + uint(p[i].z) * 11u + uint(p[i].w) * 7u;
    o[1] = uint(p[i - 1u].y) * 13u + uint(p[i + 1u].x) * 17u + uint(p[i + 1u].z) * 19u + i * 100000u;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uchar4 *p = (device uchar4 *)s;
    for (uint j = 0u; j < 32u; j++) p[j] = uchar4(a[j * 3u], a[j * 3u + 1u], a[j * 3u + 2u], a[j + 100u]);
    uint i = 5u + ((b[14u + c * 10u] >> 4u) & 7u);
    p[i].yw = uchar2(uchar(30u + c * 50u), uchar(uint(a[210u + c * 5u]) ^ 60u));
    o[0] = uint(p[i].x) * 3u + uint(p[i].y) * 11u + uint(p[i].z) * 5u + uint(p[i].w) * 7u + i * 1000u;
    o[1] = uint(p[i - 1u].y) * 13u + uint(p[i - 1u].w) * 17u + uint(p[i + 1u].x) * 19u + uint(p[i + 1u].z) * 23u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(b[j + 6u], b[j + 22u], b[j + 38u], b[j + 54u]);
    uint i = 1u + ((b[20u + c * 9u] / 1000u) & 3u);
    p[i].w = uint(a[55u + c * 31u]) * 101u + 7u;
    p[i + 1u].x = p[i].w + p[i].y;
    o[0] = p[i].x * 3u + p[i].y * 5u + p[i].z * 7u + p[i].w * 11u;
    o[1] = p[i - 1u].w * 13u + p[i + 1u].x * 17u + p[i + 1u].y + p[i + 1u].z * 19u + i * 100000u;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device CellU *p = (device CellU *)s;
    for (uint j = 0u; j < 6u; j++) { p[j].v = uint4(b[j], b[j + 16u], b[j + 32u], b[j + 48u]); p[j].tag = 7000u + j * 100u; }
    uint i = 1u + (uint(a[18u + c * 27u]) & 3u);
    p[i].v.z = b[45u + c * 4u] + 3u;
    p[i].v.xw = uint2(uint(a[160u + c * 13u]) * 13u, 9000u + c * 111u);
    o[0] = p[i].v.x * 3u + p[i].v.y * 5u + p[i].v.z * 7u + p[i].v.w * 11u + p[i].tag;
    o[1] = p[i - 1u].tag * 13u + p[i - 1u].v.w + p[i + 1u].v.y * 17u + p[i + 1u].tag * 19u + i * 100000u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device CellS *p = (device CellS *)s;
    for (uint j = 0u; j < 10u; j++) { p[j].v = ushort4(ushort(b[j + 3u]), ushort(b[j + 19u]), ushort(b[j + 35u]), ushort(b[j + 51u])); p[j].tag = ushort(500u + j * 10u); p[j].pad = ushort(900u + j); }
    uint i = 2u + ((b[8u + c * 12u] >> 7u) & 3u);
    p[i].v.wz = ushort2(ushort(30000u + c * 1000u), ushort(uint(a[88u + c * 19u]) * 29u));
    p[i].tag = ushort(600u + c * 17u + i);
    o[0] = uint(p[i].v.x) * 3u + uint(p[i].v.y) * 5u + uint(p[i].v.z) * 7u + uint(p[i].v.w) * 11u + uint(p[i].tag) * 13u;
    o[1] = uint(p[i - 1u].tag) * 17u + uint(p[i - 1u].v.x) + uint(p[i + 1u].v.z) * 19u + uint(p[i + 1u].pad) * 23u + i * 100000u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(b[j + 10u], b[j + 26u], b[j + 42u], b[j + 56u]);
    uint i = 1u + ((uint(a[25u + c * 15u]) >> 2u) & 3u);
    for (uint j = 0u; j < 3u; j++) { p[i + j].y = uint(a[100u + c * 20u + j * 7u]) * 17u + j * 1000u; p[i + j].w = p[i + j].y + p[i + j].x; }
    o[0] = p[i].y * 3u + p[i + 1u].y * 5u + p[i + 2u].y * 7u + p[i].w + p[i + 2u].w * 11u;
    o[1] = p[i - 1u].x * 13u + p[i - 1u].y + p[i + 3u].z * 17u + p[i + 3u].w * 19u + i * 100000u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    for (uint j = 0u; j < 8u; j++) p[j] = uint4(b[j + 5u], b[j + 21u], b[j + 37u], b[j + 53u]);
    uint i = 2u + ((uint(a[63u + c * 21u]) >> 5u) & 3u);
    p[i].xz = p[i - 1u].yw;
    p[i].y = p[i + 1u].z + uint(a[130u + c * 9u]);
    o[0] = p[i].x * 3u + p[i].y * 5u + p[i].z * 7u + p[i].w * 11u;
    o[1] = p[i - 1u].x * 13u + p[i - 1u].y * 17u + p[i + 1u].z * 19u + p[i + 1u].w + i * 100000u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort4 *p = (device ushort4 *)s;
    for (uint j = 0u; j < 16u; j++) p[j] = ushort4(ushort(b[j]), ushort(b[j + 16u]), ushort(b[j + 32u]), ushort(b[j + 48u]));
    uint i = 3u + ((uint(a[91u + c * 13u]) >> 3u) & 3u);
    p[i].wxyz = ushort4(ushort(1000u + c * 100u), ushort(2000u + uint(a[40u + c * 17u])), ushort(3000u + c * 300u), ushort(4000u + uint(a[170u + c * 11u])));
    p[i + 1u].y = ushort(uint(p[i].w) + uint(p[i].x));
    o[0] = uint(p[i].x) * 3u + uint(p[i].y) * 5u + uint(p[i].z) * 7u + uint(p[i].w) * 11u;
    o[1] = uint(p[i - 1u].w) * 13u + uint(p[i + 1u].x) + uint(p[i + 1u].y) * 17u + uint(p[i + 1u].z) * 19u + i * 100000u;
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

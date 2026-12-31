// mw4buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{606144u,875247056u},{11935704u,2766842408u},{23264272u,350559872u},{8927560u,2216989144u}}},
{"q02",{{137002u,1505529u},{138109u,1995637u},{139216u,2485745u},{140323u,415853u}}},
{"q03",{{60149909u,350732784u},{23141790u,2217200712u},{51927527u,4096052128u},{14919408u,1684527096u}}},
{"q04",{{3387716u,269045105u},{1206020u,2155458680u},{2929572u,4041875975u},{747908u,1616485966u}}},
{"q05",{{915428u,8300788u},{879283u,13200651u},{909186u,11700770u},{939089u,10200889u}}},
{"q06",{{9444u,21000200u},{33486u,11500201u},{57528u,2000202u},{81570u,18100203u}}},
{"q07",{{533828u,534190u},{990449u,544837u},{1447070u,555812u},{1903691u,566799u}}},
{"q08",{{10124931u,2963973573u},{21531930u,538544526u},{7148721u,2424991063u},{18555720u,16470560u}}},
{"q09",{{1407173u,875537872u},{13736969u,2761844872u},{401229u,336573664u},{12730769u,2222850936u}}},
{"q10",{{4903719u,100188u},{3802712u,91195u},{2701777u,82202u},{1600714u,73209u}}},
{"q11",{{134823u,246062u},{246645u,257023u},{358467u,268048u},{444689u,279073u}}},
{"q12",{{1605273u,383519u},{2094618u,386679u},{1535387u,385647u},{2024732u,388679u}}},
{"q13",{{7109124u,1953329741u},{18716372u,3839749749u},{4532900u,1414359453u},{16205684u,3300779461u}}},
{"q14",{{2290354340u,22005432u},{4176772348u,7605543u},{1751380052u,18805654u},{3637798060u,4405765u}}},
{"q15",{{20597671u,1040067u},{21298455u,1041074u},{21999431u,1042081u},{22700471u,1043088u}}},
{"q16",{{273062u,5308765u},{268932u,7808790u},{272994u,7108815u},{272960u,6408840u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S1 { uchar x; ushort y; uint z; };
struct S2 { uint z; uchar x; ushort y; };
struct S3 { ushort y; uchar x; uint z; uchar w; };
struct S4 { uchar v[5]; ushort y; uint z; };
struct S5 { char x; short y; int z; };
struct S6 { uint v[3]; uchar x; ushort y; };
struct S7 { ushort v[4]; uchar x; uint z; };
struct Inr { uchar x; ushort y; uint z; };
struct Outer { uchar tag; Inr inr; ushort tail; };
struct S8 { uchar x; uint z; uchar y; ushort w; };
constant S1 kS1[4] = { {11, 1001, 70001}, {22, 2002, 80002}, {33, 3003, 90003}, {44, 4004, 100004} };
constant S2 kS2 = { 123456, 77, 5432 };
constant S3 kS3[4] = { {1111, 21, 210001, 31}, {2222, 42, 220002, 62}, {3333, 63, 230003, 93}, {4444, 84, 240004, 124} };
constant S4 kS4 = { {5, 15, 25, 35, 45}, 6789, 345678 };
constant S6 kS6 = { {10001, 20002, 30003}, 99, 8765 };
constant S7 kS7[4] = { {{101, 202, 303, 404}, 51, 510001}, {{505, 606, 707, 808}, 62, 520002}, {{909, 1010, 1111, 1212}, 73, 530003}, {{1313, 1414, 1515, 1616}, 84, 540004} };
constant Outer kOut = { 200, {90, 4321, 987654}, 7654 };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S1 t = *(device const S1 *)(a + 16u * c);
    t.x = uchar(uint(t.x) + 3u + c);
    t.y = ushort(uint(t.y) ^ (b[c] & 1023u));
    t.z = t.z + b[c + 4u];
    *(device S1 *)s = t;
    thread S1 u = *(device S1 *)s;
    o[0] = uint(u.x) * 100000u + uint(u.y);
    o[1] = u.z ^ (uint(u.x) << 16);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S2 t = kS2;
    t.x = uchar(uint(t.x) + uint(a[10u + c * 7u]));
    t.y = ushort(uint(t.y) + 100u * c + uint(a[50u + c]));
    t.z = t.z + b[c + 8u];
    *(device S2 *)(s + 16) = t;
    thread S2 u = *(device S2 *)(s + 16);
    o[0] = u.z + uint(u.y);
    o[1] = uint(u.x) * 10000u + uint(u.y) + c;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S3 t = *(device const S3 *)(a + 32u + 16u * c);
    t.y = ushort(uint(t.y) + 17u + c);
    t.x = uchar(uint(t.x) ^ 0x5Au);
    t.z = t.z + b[c + 12u];
    t.w = uchar(uint(t.w) + uint(t.x));
    *(device S3 *)s = t;
    thread S3 u = *(device S3 *)s;
    u.z = u.z ^ (uint(u.y) << 8);
    u.w = uchar(uint(u.w) + 1u + c);
    *(device S3 *)(s + 16) = u;
    thread S3 v = *(device S3 *)(s + 16);
    o[0] = uint(v.y) * 1000u + uint(v.x) * 10u + uint(v.w);
    o[1] = v.z;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S4 t = *(device const S4 *)(a + 64u + 16u * c);
    for (uint i = 0u; i < 5u; i++) t.v[i] = uchar(uint(t.v[i]) + i * 3u + c);
    t.y = ushort(uint(t.y) ^ (b[c] & 511u));
    t.z = t.z + b[c + 16u];
    *(device S4 *)s = t;
    thread S4 u = *(device S4 *)s;
    uint tot = 0u;
    for (uint i = 0u; i < 5u; i++) tot += uint(u.v[i]) * (i + 1u);
    o[0] = tot * 1000u + uint(u.y);
    o[1] = u.z ^ tot;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S5 t = *(device const S5 *)(a + 128u + 16u * c);
    t.x = char((int(t.x) & 63) - 20 + int(c));
    t.y = short((int(t.y) & 1023) - 500 + int(a[20u + c]));
    t.z = (t.z & 1048575) + int(b[c + 20u]);
    *(device S5 *)s = t;
    thread S5 u = *(device S5 *)s;
    o[0] = uint(u.z) + uint(int(u.y) + 1000);
    o[1] = uint(int(u.x) + 100) * 100000u + uint(int(u.y) + 1000);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S6 t = *(device const S6 *)(b + 4u * c);
    for (uint i = 0u; i < 3u; i++) t.v[i] = t.v[i] + uint(a[30u + i + c]) + i;
    t.x = uchar(uint(t.x) + 9u + c);
    t.y = ushort(uint(t.y) + 200u + c);
    *(device S6 *)s = t;
    thread S6 u = *(device S6 *)s;
    o[0] = u.v[0] + u.v[1] * 2u + u.v[2] * 3u;
    o[1] = uint(u.x) * 100000u + uint(u.y);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S7 t = kS7[c];
    for (uint i = 0u; i < 4u; i++) t.v[i] = ushort(uint(t.v[i]) + uint(a[40u + i * 3u + c]));
    t.x = uchar(uint(t.x) + uint(a[90u + c]));
    t.z = t.z + b[c + 24u];
    *(device S7 *)s = t;
    thread S7 u = *(device S7 *)s;
    o[0] = uint(u.v[0]) + uint(u.v[1]) * 10u + uint(u.v[2]) * 100u + uint(u.v[3]) * 1000u;
    o[1] = u.z ^ uint(u.x);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread Outer t = *(device const Outer *)(a + 160u + 16u * c);
    t.tag = uchar(uint(t.tag) + 1u + c);
    t.inr.x = uchar(uint(t.inr.x) ^ 0x33u);
    t.inr.y = ushort(uint(t.inr.y) + 300u + c);
    t.inr.z = t.inr.z + b[c + 28u];
    t.tail = ushort(uint(t.tail) + uint(a[15u + c]));
    *(device Outer *)s = t;
    thread Outer u = *(device Outer *)s;
    o[0] = uint(u.tag) * 100000u + uint(u.inr.x) * 1000u + uint(u.tail);
    o[1] = u.inr.z + uint(u.inr.y);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S1 arr[3];
    arr[0] = *(device const S1 *)(a + 16u * c);
    arr[1] = kS1[c];
    arr[2] = arr[0];
    arr[2].x = uchar(uint(arr[2].x) + uint(arr[1].x));
    arr[2].y = ushort(uint(arr[2].y) + uint(arr[1].y));
    arr[2].z = arr[2].z + arr[1].z + b[c + 32u];
    *(device S1 *)s = arr[2];
    *(device S1 *)(s + 16) = arr[1];
    thread S1 u = *(device S1 *)s;
    thread S1 v = *(device S1 *)(s + 16);
    o[0] = uint(u.x) * 100000u + uint(u.y) + uint(v.x);
    o[1] = u.z ^ v.z;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S1 t = kS1[3u - c];
    t.z = t.z + uint(a[60u + c]) + b[c];
    *(device S1 *)s = t;
    *(device S1 *)(s + 32) = *(device S1 *)s;
    thread S1 u = *(device S1 *)(s + 32);
    u.x = uchar(uint(u.x) + 5u);
    u.y = ushort(uint(u.y) ^ 0x123u);
    *(device S1 *)(s + 48) = u;
    thread S1 v = *(device S1 *)(s + 48);
    o[0] = uint(v.x) * 100000u + uint(v.y);
    o[1] = v.z + c;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device S3 *)s = kS3[c];
    thread S3 t = *(device S3 *)s;
    t.y = ushort(uint(t.y) + uint(a[70u + c]));
    t.x = uchar(uint(t.x) + 2u + c);
    t.z = t.z + b[c + 36u];
    t.w = uchar(uint(t.w) ^ uint(a[80u + c]));
    *(device S3 *)(s + 16) = t;
    thread S3 u = *(device S3 *)(s + 16);
    o[0] = uint(u.y) * 100u + uint(u.x);
    o[1] = u.z + uint(u.w);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device S4 *)s = kS4;
    thread S4 t = *(device S4 *)s;
    for (uint i = 0u; i < 5u; i++) t.v[i] = uchar(uint(t.v[i]) + uint(a[100u + i + c]));
    t.y = ushort(uint(t.y) + 10u * c);
    t.z = t.z ^ b[c + 40u];
    *(device S4 *)(s + 16) = t;
    thread S4 u = *(device S4 *)(s + 16);
    uint tot = 0u;
    for (uint i = 0u; i < 5u; i++) tot += uint(u.v[i]) << (i * 4u);
    o[0] = tot + uint(u.y);
    o[1] = u.z;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S8 t = *(device const S8 *)(a + 192u + 16u * c);
    for (uint i = 0u; i < 3u; i++) {
        t.x = uchar(uint(t.x) + i + c);
        t.z = t.z + b[c + i] + i;
        t.y = uchar(uint(t.y) ^ (i * 17u));
        t.w = ushort(uint(t.w) + 40u + i);
        *(device S8 *)s = t;
        t = *(device S8 *)s;
    }
    o[0] = uint(t.x) * 100000u + uint(t.y) * 1000u + uint(t.w);
    o[1] = t.z;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S2 t = *(device const S2 *)(a + 16u + 16u * c);
    uint saved = t.z;
    uchar savedx = t.x;
    t = kS2;
    t.z = t.z + saved + b[c + 44u];
    t.x = uchar(uint(t.x) + uint(savedx));
    t.y = ushort(uint(t.y) + c * 111u);
    *(device S2 *)s = t;
    thread S2 u = *(device S2 *)s;
    o[0] = u.z;
    o[1] = uint(u.x) * 100000u + uint(u.y);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread Outer t = kOut;
    t.tag = uchar(uint(t.tag) + uint(a[110u + c]));
    t.inr.x = uchar(uint(t.inr.x) + c);
    t.inr.y = ushort(uint(t.inr.y) + uint(a[120u + c]));
    t.inr.z = t.inr.z + b[c + 48u];
    t.tail = ushort(uint(t.tail) ^ (b[c] & 255u));
    *(device Outer *)s = t;
    *(device Outer *)(s + 32) = *(device Outer *)s;
    thread Outer u = *(device Outer *)(s + 32);
    o[0] = uint(u.tag) * 100000u + uint(u.inr.x) * 1000u + uint(u.tail);
    o[1] = u.inr.z + uint(u.inr.y);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread S6 t = kS6;
    for (uint i = 0u; i < 3u; i++) t.v[i] = t.v[i] + b[c + 52u + i] + uint(a[130u + i + c]);
    t.x = uchar(uint(t.x) + uint(a[140u + c]));
    t.y = ushort(uint(t.y) + 25u * c);
    *(device S6 *)s = t;
    thread S6 u = *(device S6 *)s;
    u.v[1] = u.v[1] ^ u.v[0];
    u.x = uchar(uint(u.x) ^ 0x0Fu);
    *(device S6 *)(s + 32) = u;
    thread S6 v = *(device S6 *)(s + 32);
    o[0] = v.v[0] + v.v[1] + v.v[2];
    o[1] = uint(v.x) * 100000u + uint(v.y);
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

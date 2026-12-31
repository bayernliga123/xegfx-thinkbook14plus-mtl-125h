// mw2buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1134558944u,2687045663u},{4212829581u,3581579039u},{395470759u,173264491u},{2496394809u,1060171371u}}},
{"q02",{{2538732196u,2122893811u},{3126156823u,3626404241u},{2373033127u,2310803259u},{1519451252u,3722393633u}}},
{"q03",{{484300557u,2100661959u},{3131135677u,1016592495u},{2385643877u,2261188887u},{1107664531u,1177119423u}}},
{"q04",{{4280202491u,2175898691u},{1479309976u,3222898700u},{2127814944u,2185411421u},{1721235006u,1147793446u}}},
{"q05",{{1121498113u,2388621459u},{702838216u,942210202u},{646973605u,377166121u},{2120416864u,3225722160u}}},
{"q06",{{21863041u,3538266064u},{1246401554u,251361740u},{3772414687u,3262870636u},{4218483274u,3125275032u}}},
{"q07",{{2426348866u,2654894433u},{3596565331u,83674005u},{964380297u,317500157u},{730330130u,788001569u}}},
{"q08",{{2496714415u,2514082887u},{3553804874u,7267182u},{129842379u,1795418773u},{3603908746u,3583816380u}}},
{"q09",{{4218077944u,1135229647u},{621613050u,1282874770u},{2715868256u,1618796373u},{1310883333u,1766187288u}}},
{"q10",{{1989475800u,1630216982u},{3934240040u,2976943310u},{1329546361u,1357399762u},{722815450u,608506402u}}},
{"q11",{{4017769795u,1619743960u},{2255443115u,649378822u},{166464365u,1810970196u},{2053653828u,2668272346u}}},
{"q12",{{3931070576u,767737730u},{997780062u,1926921319u},{2329638452u,2571760956u},{445720204u,776679969u}}},
{"q13",{{1631430526u,2045846404u},{2453840292u,3985334026u},{86729106u,3078756752u},{3913490382u,723277078u}}},
{"q14",{{4237767219u,452678283u},{2022213717u,239463100u},{479861285u,262884557u},{2510091120u,810870270u}}},
{"q15",{{595322507u,427417532u},{241064341u,2762277486u},{1587353247u,1024750268u},{1624463183u,611211726u}}},
{"q16",{{1665040620u,2138466377u},{3332412235u,2244647267u},{2272744297u,2594503161u},{694104365u,2700676363u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct P3 { uchar tag; packed_uchar3 v; uchar tail; };
struct P24 { uchar tag; packed_uchar2 v; packed_char4 w; uchar tail; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 10u + c * 17u;
    s[0] = uchar(a[k] ^ 0x5Au);
    uchar2 v = uchar2(a[k + 1u], a[k + 2u]);
    *(device packed_uchar2 *)(s + 1) = packed_uchar2(v.x, v.y);
    s[3] = uchar(b[c] & 255u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 5u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 5u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 30u + c * 19u;
    s[2] = uchar(a[k] + 1u);
    uchar3 v = uchar3(a[k + 1u], a[k + 2u], a[k + 3u]);
    *(device packed_uchar3 *)(s + 3) = packed_uchar3(v.x, v.y, v.z);
    s[6] = uchar(a[k + 4u] ^ 0xA5u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 8u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 8u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 50u + c * 23u;
    s[4] = uchar(b[3u + c] & 255u);
    uchar4 v = uchar4(a[k], a[k + 1u], a[k + 2u], a[k + 3u]);
    *(device packed_uchar4 *)(s + 5) = packed_uchar4(v.x, v.y, v.z, v.w);
    s[9] = uchar(a[k + 4u] + 7u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 2u; i <= 11u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 11u + 1u; i > 2u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 70u + c * 29u;
    s[6] = uchar(a[k] ^ 0x3Cu);
    char4 v = char4(char(a[k + 1u]), char(a[k + 2u]), char(a[k + 3u]), char(a[k + 4u]));
    *(device packed_char4 *)(s + 7) = packed_char4(v.x, v.y, v.z, v.w);
    s[11] = uchar(a[k + 5u]);
    uint h = 2166136261u + c * 97u;
    for (uint i = 4u; i <= 13u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 13u + 1u; i > 4u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 90u + c * 31u;
    s[8] = uchar(a[k] + 3u);
    *(device packed_uchar3 *)(s + 9) = packed_uchar3(uchar(b[10u + c] & 255u), a[k + 1u], a[k + 2u]);
    s[12] = uchar(a[k + 3u] ^ 0xC3u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 6u; i <= 14u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 14u + 1u; i > 6u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 110u + c * 13u;
    s[0] = uchar(a[k]);
    *(device packed_uchar2 *)(s + 1) = packed_uchar2(a[k + 1u], a[k + 2u]);
    *(device packed_uchar2 *)(s + 3) = packed_uchar2(a[k + 3u], uchar(b[20u + c] & 255u));
    s[5] = uchar(a[k + 4u] ^ 0x69u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 7u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 7u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 130u + c * 11u;
    s[0] = uchar(a[k] ^ 0x96u);
    *(device packed_uchar4 *)(s + 1) = packed_uchar4(a[k + 1u], a[k + 2u], a[k + 3u], a[k + 4u]);
    s[3] = uchar(a[k + 5u] + c);
    s[5] = uchar(a[k + 6u]);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 7u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 7u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 150u + c * 7u;
    s[12] = uchar(b[30u + c] & 255u);
    *(device packed_uchar3 *)(s + 13) = packed_uchar3(a[k], a[k + 1u], a[k + 2u]);
    s[13] = uchar(a[k + 3u] ^ 0xF0u);
    s[16] = uchar(a[k + 4u]);
    uint h = 2166136261u + c * 97u;
    for (uint i = 10u; i <= 18u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 18u + 1u; i > 10u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 170u + c * 5u;
    s[0] = uchar(a[k]);
    P3 p; p.tag = uchar(a[k + 1u] ^ 0x0Fu);
    p.v = packed_uchar3(a[k + 2u], a[k + 3u], a[k + 4u]);
    p.tail = uchar(b[40u + c] & 255u);
    *(device P3 *)(s + 1) = p;
    s[6] = uchar(a[k + 5u]);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 8u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 8u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 190u + c * 3u;
    s[2] = uchar(a[k] + 9u);
    P24 p; p.tag = uchar(a[k + 1u]);
    p.v = packed_uchar2(a[k + 2u], a[k + 3u]);
    p.w = packed_char4(char(a[k + 4u]), char(a[k + 5u]), char(a[k + 6u]), char(a[k + 7u]));
    p.tail = uchar(a[k + 8u] ^ 0x55u);
    *(device P24 *)(s + 3) = p;
    s[11] = uchar(b[50u + c] & 255u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 13u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 13u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 20u + c * 37u;
    for (uint i = 0u; i < 4u; i++) {
        uint off = 1u + i * 4u;
        s[off - 1u] = uchar(a[k + i * 3u] ^ uchar(i * 17u));
        *(device packed_uchar3 *)(s + off) = packed_uchar3(a[k + i * 3u + 1u], a[k + i * 3u + 2u], uchar(b[i + c] & 255u));
    }
    s[16] = uchar(a[k + 12u]);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 18u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 18u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 40u + c * 41u;
    for (uint i = 0u; i < 4u; i++) {
        uint off = 1u + i * 6u;
        s[off - 1u] = uchar(a[k + i * 4u] + uchar(i));
        *(device packed_uchar4 *)(s + off) = packed_uchar4(a[k + i * 4u + 1u], a[k + i * 4u + 2u], a[k + i * 4u + 3u], uchar(b[5u + i + c] & 255u));
        s[off + 4u] = uchar(a[k + i * 4u] ^ 0xAAu);
    }
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 25u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 25u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 60u + c * 43u;
    s[10] = uchar(a[k]);
    uchar4 v = uchar4(a[k + 1u], a[k + 2u], a[k + 3u], a[k + 4u]);
    *(device packed_uchar4 *)(s + 11) = packed_uchar4(v.w, v.z, v.y, v.x);
    s[15] = uchar(b[15u + c] & 255u);
    uint h = 2166136261u + c * 97u;
    for (uint i = 8u; i <= 17u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 17u + 1u; i > 8u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 80u + c * 47u;
    s[14] = uchar(a[k] ^ 0x77u);
    char4 v = char4(char(0u - uint(a[k + 1u])), char(a[k + 2u] ^ 128u), char(127u - c), char(0u - 1u - c));
    *(device packed_char4 *)(s + 15) = packed_char4(v.x, v.y, v.z, v.w);
    s[19] = uchar(a[k + 3u]);
    uint h = 2166136261u + c * 97u;
    for (uint i = 12u; i <= 21u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 21u + 1u; i > 12u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 80u + c * 53u;
    s[0] = uchar(a[k]);
    *(device packed_uchar4 *)(s + 1) = packed_uchar4(a[k + 1u], a[k + 2u], a[k + 3u], a[k + 4u]);
    *(device packed_uchar2 *)(s + 3) = packed_uchar2(uchar(b[25u + c] & 255u), a[k + 5u]);
    s[5] = uchar(a[k + 6u] ^ 0x2Du);
    uint h = 2166136261u + c * 97u;
    for (uint i = 0u; i <= 7u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 7u + 1u; i > 0u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint k = 20u + c * 59u;
    s[252] = uchar(a[k] ^ 0xD2u);
    *(device packed_uchar3 *)(s + 253) = packed_uchar3(a[k + 1u], a[k + 2u], uchar(b[60u + c] & 255u));
    uint h = 2166136261u + c * 97u;
    for (uint i = 250u; i <= 255u; i++) { h = (h ^ uint(s[i])) * 16777619u; h ^= h >> 13; }
    uint g = 12345u + c;
    for (uint i = 255u + 1u; i > 250u; i--) { g = g * 31u + uint(s[i - 1u]) + i; }
    o[0] = h; o[1] = g;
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

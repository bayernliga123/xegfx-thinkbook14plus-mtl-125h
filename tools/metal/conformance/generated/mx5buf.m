// mx5buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{472233036u,4007424829u},{472282756u,1842400557u},{472331708u,1250471453u},{472382196u,2451593485u}}},
{"q02",{{47692191u,592124025u},{77087408u,1837960409u},{56085448u,3480327310u},{68703456u,235304057u}}},
{"q03",{{3161754368u,3216361203u},{696850456u,3740689408u},{2885355312u,4265017101u},{1610341336u,494377599u}}},
{"q04",{{1024838u,846910666u},{1095216u,507061096u},{1190906u,932454438u},{1242212u,1137457924u}}},
{"q05",{{950618u,659276817u},{1003124u,1287198755u},{1055630u,1740555741u},{1108136u,3374469983u}}},
{"q06",{{78329360u,27756u},{116094944u,42148u},{103593904u,56540u},{90962304u,70932u}}},
{"q07",{{2444763800u,394541768u},{2444681176u,1019494072u},{2445535128u,1644446376u},{2444795736u,2168735384u}}},
{"q08",{{201535592u,3568408683u},{268706400u,2877181577u},{201620312u,1473850156u},{268726096u,4174543067u}}},
{"q09",{{2581064u,682470551u},{1960744u,2069974081u},{1471496u,3475132283u},{1686248u,4156481733u}}},
{"q10",{{506767647u,3129928114u},{506851601u,3631718214u},{506935811u,871535618u},{507019509u,997701174u}}},
{"q11",{{3057270u,1183589794u},{2993259u,2873641198u},{3569248u,2082957578u},{3313237u,1915067222u}}},
{"q12",{{9048658u,1584117120u},{9438240u,925962468u},{9763818u,1447589440u},{9178520u,336199372u}}},
{"q13",{{4294709596u,262020u},{4294706196u,210876u},{4294704588u,225268u},{4294702980u,239660u}}},
{"q14",{{1522780476u,137847544u},{1523643596u,95811856u},{1523401308u,103910696u},{1523167212u,112206400u}}},
{"q15",{{1204968u,2133913424u},{1107488u,1435993168u},{1072216u,3155332432u},{1102736u,3195860048u}}},
{"q16",{{2583509168u,68915872u},{2584197680u,72663120u},{2584886448u,76147712u},{2585574704u,80091568u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S1 { uchar x; ushort y; uint z; uchar w[3]; };
struct S2 { ushort x; uchar y; uchar z; uint w; ushort v[3]; };
struct S3 { uint x; uchar y[5]; ushort z; };
struct S4 { uchar x[4]; ushort y; uchar z; uint w; };
struct S5 { ushort x[3]; uchar y; uint z; uchar w; };
struct S6 { uchar x; uint y; ushort z[2]; uchar w; };
struct S7 { uint x[2]; uchar y; ushort z; };
struct S8 { ushort x; uint y[2]; uchar z[3]; };
struct S9 { char x; short y; int z; uchar w[2]; };
struct Inner { uchar x; ushort y; uint z; };
struct Outer { ushort tag; Inner inr; uchar v[3]; uint tail; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S1 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = a[(i * 11u + c * 17u) & 255u];
        arr[i].y = ushort(b[(i * 5u + c) & 63u] + i * 257u);
        arr[i].z = b[(i * 7u + c * 3u) & 63u] ^ (i * 0x01010101u);
        for (uint j = 0u; j < 3u; j++) arr[i].w[j] = a[(i * 13u + j * 29u + c) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint k = (7u - i + c) & 7u;
        r0 += arr[k].z + uint(arr[k].y) * 3u + uint(arr[k].x);
        r1 = r1 * 33u + uint(arr[k].w[i % 3u]) + uint(arr[(k + 1u) & 7u].x);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S2 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = ushort(a[(i * 19u + c) & 255u] * 257u + i);
        arr[i].y = a[(i * 23u + c * 7u) & 255u];
        arr[i].z = a[(i * 31u + 5u) & 255u];
        arr[i].w = b[(i * 9u + c) & 63u] * 3u + i;
        for (uint j = 0u; j < 3u; j++) arr[i].v[j] = ushort(b[(i + j * 11u + c) & 63u] + j);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint base = ((i + c) & 7u) * uint(sizeof(S2));
        r0 += uint(bp[base]) + uint(bp[base + 2u]) * 256u + uint(bp[base + 4u]) * 65536u + uint(bp[base + 9u]) * 7u;
        r1 = r1 * 31u + uint(arr[i].v[(i + c) % 3u]) + uint(bp[base + 14u]) + uint(bp[base + 15u]) * 3u;
    }
    o[0] = r0; o[1] = r1;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S3 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = b[(i * 3u + c * 13u) & 63u] ^ 0xA5A50000u;
        for (uint j = 0u; j < 5u; j++) arr[i].y[j] = a[(i * 17u + j * 41u + c) & 255u];
        arr[i].z = ushort(b[(i * 11u + c) & 63u]);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *wp = reinterpret_cast<threadgroup uint *>(&arr[0]);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint base = ((i * 3u + c) & 7u) * 3u;
        r0 ^= wp[base] + wp[base + 1u] * 3u;
        r1 += wp[base + 2u] + uint(arr[i].z) * 5u + uint(arr[i].y[(i + c) % 5u]);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S4 arr[6];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 6u; i++) {
        uint base = i * uint(sizeof(S4));
        for (uint j = 0u; j < 4u; j++) bp[base + j] = a[(i * 27u + j * 37u + c * 3u) & 255u];
        uint yv = b[(i * 7u + c) & 63u] + i * 100u;
        bp[base + 4u] = uchar(yv); bp[base + 5u] = uchar(yv >> 8u);
        bp[base + 6u] = a[(i * 43u + c) & 255u];
        uint wv = b[(i * 13u + c * 5u) & 63u] ^ (i * 0x11111111u);
        bp[base + 8u] = uchar(wv); bp[base + 9u] = uchar(wv >> 8u);
        bp[base + 10u] = uchar(wv >> 16u); bp[base + 11u] = uchar(wv >> 24u);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 6u; i++) {
        uint k = (i + c + 2u) % 6u;
        r0 += arr[k].w + uint(arr[k].y) * 9u + uint(arr[k].z);
        r1 = r1 * 17u + uint(arr[k].x[i % 4u]) + uint(arr[k].x[(i + 1u) % 4u]) * 256u;
    }
    o[0] = r0; o[1] = r1;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S5 arr[6];
    threadgroup uint *wp = reinterpret_cast<threadgroup uint *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)) / 4u; i++) wp[i] = 0u;
    for (uint i = 0u; i < 6u; i++) {
        uint x0 = uint(ushort(b[(i * 3u + c) & 63u]));
        uint x1 = uint(ushort(b[(i * 5u + 1u + c) & 63u] + 7u));
        uint x2 = uint(ushort(a[(i * 21u + c) & 255u] * 131u));
        uint yv = uint(a[(i * 29u + c * 11u) & 255u]);
        wp[i * 4u] = x0 | (x1 << 16u);
        wp[i * 4u + 1u] = x2 | (yv << 16u);
        wp[i * 4u + 2u] = b[(i * 17u + c) & 63u] * 5u + i;
        wp[i * 4u + 3u] = uint(a[(i * 47u + c) & 255u]);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 6u; i++) {
        uint k = (5u - i + c) % 6u;
        r0 += arr[k].z + uint(arr[k].x[0]) + uint(arr[k].x[2]) * 3u;
        r1 = r1 * 29u + uint(arr[k].x[1]) + uint(arr[k].y) * 256u + uint(arr[k].w);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S6 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = a[(i * 13u + c * 19u) & 255u];
        arr[i].y = b[(i * 7u + c) & 63u] + 0x01000000u * i;
        arr[i].z[0] = ushort(b[(i * 11u + c) & 63u]);
        arr[i].z[1] = ushort(a[(i * 37u + c) & 255u] * 257u);
        arr[i].w = a[(i * 53u + c) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint base = ((i + 3u + c) & 7u) * uint(sizeof(S6));
        r0 += uint(bp[base]) + uint(bp[base + 4u]) * 256u + uint(bp[base + 8u]) * 65536u + uint(bp[base + 12u]) * 3u;
        r1 += uint(bp[base + 1u]) + uint(bp[base + 2u]) * 3u + uint(bp[base + 3u]) * 5u
            + uint(bp[base + 13u]) * 7u + uint(bp[base + 14u]) * 11u + uint(bp[base + 15u]) * 13u
            + uint(arr[i].z[1]);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S7 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x[0] = b[(i * 9u + c) & 63u] ^ 0x12340000u;
        arr[i].x[1] = b[(i * 15u + c * 7u) & 63u] * 7u;
        arr[i].y = a[(i * 59u + c) & 255u];
        arr[i].z = ushort(b[(i * 21u + c) & 63u] + i);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *wp = reinterpret_cast<threadgroup uint *>(&arr[0]);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint base = ((i + c) & 7u) * 3u;
        r0 += wp[base] ^ (wp[base + 1u] << 1u);
        r1 += wp[base + 2u] + uint(arr[i].y) * 17u;
    }
    o[0] = r0; o[1] = r1;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S8 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = ushort(a[(i * 61u + c) & 255u] * 3u + i);
        arr[i].y[0] = b[(i * 5u + c * 9u) & 63u];
        arr[i].y[1] = b[(i * 25u + c) & 63u] ^ (i * 0x01000100u);
        for (uint j = 0u; j < 3u; j++) arr[i].z[j] = a[(i * 67u + j * 71u + c) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint k = (i + 3u + c) & 7u;
        r0 += arr[k].y[i & 1u] + uint(arr[k].x) * 11u;
        r1 = r1 * 37u + uint(arr[k].z[(i + c) % 3u]) + uint(arr[(k + 5u) & 7u].z[0]);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S1 src[6];
    threadgroup S1 dst[6];
    threadgroup uchar *sp = reinterpret_cast<threadgroup uchar *>(&src[0]);
    threadgroup uchar *dp = reinterpret_cast<threadgroup uchar *>(&dst[0]);
    for (uint i = 0u; i < uint(sizeof(src)); i++) { sp[i] = uchar(0); dp[i] = uchar(0xEE); }
    for (uint i = 0u; i < 6u; i++) {
        src[i].x = a[(i * 73u + c) & 255u];
        src[i].y = ushort(b[(i * 27u + c) & 63u]);
        src[i].z = b[(i * 31u + c * 3u) & 63u] * 11u;
        for (uint j = 0u; j < 3u; j++) src[i].w[j] = a[(i * 79u + j * 83u + c) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = 0u; i < uint(sizeof(src)); i++) dp[i] = sp[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 6u; i++) {
        uint k = (i + c) % 6u;
        r0 += dst[k].z + uint(dst[k].y) + uint(dst[k].x) * 256u;
        r1 = r1 * 41u + uint(dst[k].w[i % 3u]) + uint(dp[k * uint(sizeof(S1)) + 1u]);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S2 src[6];
    threadgroup S2 dst[6];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&src[0]);
    for (uint i = 0u; i < uint(sizeof(src)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 6u; i++) {
        src[i].x = ushort(b[(i * 33u + c) & 63u]);
        src[i].y = a[(i * 89u + c) & 255u];
        src[i].z = a[(i * 97u + c * 5u) & 255u];
        src[i].w = b[(i * 37u + c) & 63u] ^ 0x5A5A0000u;
        for (uint j = 0u; j < 3u; j++) src[i].v[j] = ushort(a[(i * 101u + j * 103u + c) & 255u] * 257u);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *sw = reinterpret_cast<threadgroup uint *>(&src[0]);
    threadgroup uint *dw = reinterpret_cast<threadgroup uint *>(&dst[0]);
    for (uint i = 0u; i < uint(sizeof(src)) / 4u; i++) dw[i] = sw[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uchar *dp = reinterpret_cast<threadgroup uchar *>(&dst[0]);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 6u; i++) {
        uint k = (i * 5u + c) % 6u;
        r0 += dst[k].w + uint(dst[k].x) * 13u + uint(dp[k * uint(sizeof(S2)) + 3u]);
        r1 = r1 * 43u + uint(dst[k].v[i % 3u]) + uint(dst[k].y);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S3 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = b[(i * 39u + c) & 63u] * 13u + i;
        for (uint j = 0u; j < 5u; j++) arr[i].y[j] = a[(i * 107u + j * 109u + c) & 255u];
        arr[i].z = ushort(b[(i * 41u + c * 7u) & 63u]);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup S3 *p = &arr[c + 1u];
    uint r0 = p->x + uint(p[-1].z) * 3u + uint(p[1].y[4]);
    uint r1 = uint(p[2].y[0]) * 256u + uint(p[-1].y[2]);
    for (uint i = 0u; i < 8u; i++) {
        p = &arr[(i * 3u + c) & 7u];
        threadgroup uchar *ep = reinterpret_cast<threadgroup uchar *>(p);
        r0 += p->x ^ uint(ep[9]);
        r1 = r1 * 47u + uint(p->z) + uint(ep[4u + (i % 5u)]);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S4 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        for (uint j = 0u; j < 4u; j++) arr[i].x[j] = a[(i * 113u + j * 127u + c) & 255u];
        arr[i].y = ushort(b[(i * 43u + c) & 63u] + i * 17u);
        arr[i].z = a[(i * 131u + c * 13u) & 255u];
        arr[i].w = b[(i * 47u + c) & 63u] ^ (i * 0x00010001u);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint idx = uint(a[10u + c * 37u]) & 7u;
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        r0 += arr[idx].w + uint(arr[idx].y) * 19u;
        r1 = r1 * 53u + uint(arr[idx].x[i & 3u]) + uint(arr[(idx + 1u) & 7u].z);
        idx = (idx + uint(arr[idx].x[0]) + c + 1u) & 7u;
    }
    o[0] = r0; o[1] = r1;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S9 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = char(int(a[(i * 137u + c) & 255u]) - 128);
        arr[i].y = short(int(b[(i * 49u + c) & 63u] & 0x7FFFu) - 20000);
        arr[i].z = int(b[(i * 51u + c * 11u) & 63u]) - 40000;
        arr[i].w[0] = a[(i * 139u + c) & 255u];
        arr[i].w[1] = a[(i * 149u + c * 3u) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int t0 = 0; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint k = (i + c + 4u) & 7u;
        t0 += arr[k].z + int(arr[k].y) * 3 + int(arr[k].x) * 257;
        uint base = k * uint(sizeof(S9));
        int xb = int(bp[base]); if (xb >= 128) xb -= 256;
        r1 += uint(xb + 128) * 256u + uint(bp[base + 8u]) + uint(bp[base + 10u]) * 7u;
    }
    o[0] = uint(t0); o[1] = r1;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Outer arr[6];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 6u; i++) {
        arr[i].tag = ushort(b[(i * 53u + c) & 63u]);
        arr[i].inr.x = a[(i * 151u + c) & 255u];
        arr[i].inr.y = ushort(a[(i * 157u + c) & 255u] * 257u + i);
        arr[i].inr.z = b[(i * 55u + c * 7u) & 63u] * 17u;
        for (uint j = 0u; j < 3u; j++) arr[i].v[j] = a[(i * 163u + j * 167u + c) & 255u];
        arr[i].tail = b[(i * 57u + c) & 63u] ^ 0x0F0F0F0Fu;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *wp = reinterpret_cast<threadgroup uint *>(&arr[0]);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 6u; i++) {
        uint k = (i + c + 1u) % 6u;
        r0 += arr[k].inr.z + arr[k].tail + uint(arr[k].tag) * 23u;
        r1 += wp[k * 5u] + wp[k * 5u + 3u] * 3u + uint(arr[k].v[i % 3u]) + uint(bp[k * uint(sizeof(Outer)) + 15u]);
    }
    o[0] = r0; o[1] = r1;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S6 arr[8];
    threadgroup uchar *bp = reinterpret_cast<threadgroup uchar *>(&arr[0]);
    for (uint i = 0u; i < uint(sizeof(arr)); i++) bp[i] = uchar(0);
    for (uint i = 0u; i < 8u; i++) {
        arr[i].x = a[(i * 173u + c) & 255u];
        arr[i].y = b[(i * 59u + c) & 63u];
        arr[i].z[0] = ushort(b[(i * 61u + c) & 63u]);
        arr[i].z[1] = ushort(b[(i * 63u + c * 3u) & 63u] + 5u);
        arr[i].w = a[(i * 179u + c) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *wp = reinterpret_cast<threadgroup uint *>(&arr[0]);
    for (uint i = 0u; i < 8u; i++) {
        uint k = (i + c) & 7u;
        wp[k * 4u] = uint(a[(i * 181u + c) & 255u]);
        wp[k * 4u + 1u] ^= 0x0000FFFFu + i;
        bp[k * uint(sizeof(S6)) + 12u] = a[(i * 191u + c * 17u) & 255u];
        bp[k * uint(sizeof(S6)) + 9u] ^= uchar(0x5A);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        r0 += arr[i].y + uint(arr[i].x) * 256u + uint(arr[i].w);
        r1 = r1 * 59u + uint(arr[i].z[0]) + uint(arr[i].z[1]) * 3u;
    }
    o[0] = r0; o[1] = r1;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S8 src[8];
    threadgroup S5 dst[8];
    threadgroup uchar *sp = reinterpret_cast<threadgroup uchar *>(&src[0]);
    threadgroup uchar *dp = reinterpret_cast<threadgroup uchar *>(&dst[0]);
    for (uint i = 0u; i < uint(sizeof(src)); i++) { sp[i] = uchar(0); dp[i] = uchar(0xEE); }
    for (uint i = 0u; i < 8u; i++) {
        src[i].x = ushort(b[(i * 17u + c * 19u) & 63u]);
        src[i].y[0] = b[(i * 23u + c) & 63u] * 19u;
        src[i].y[1] = b[(i * 29u + c * 7u) & 63u] ^ 0x33330000u;
        for (uint j = 0u; j < 3u; j++) src[i].z[j] = a[(i * 193u + j * 197u + c) & 255u];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = 0u; i < uint(sizeof(src)); i++) dp[i] = sp[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *wp = reinterpret_cast<threadgroup uint *>(&dst[0]);
    uint r0 = 0u; uint r1 = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint k = (i * 5u + c) & 7u;
        r0 += dst[k].z + uint(dst[k].x[0]) * 29u + uint(dst[k].y) * 256u;
        r1 += wp[k * 4u + 3u] + uint(dst[k].x[1]) + uint(dst[k].x[2]) * 3u + uint(dst[k].w);
    }
    o[0] = r0; o[1] = r1;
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

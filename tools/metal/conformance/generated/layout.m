// layout: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2u,103u},{12u,113u},{22u,123u},{32u,103u}}},
{"q02",{{2u,19u},{6u,23u},{10u,27u},{14u,19u}}},
{"q03",{{33u,38u},{34u,40u},{35u,42u},{36u,44u}}},
{"q04",{{4u,3u},{5u,6u},{6u,9u},{4u,3u}}},
{"q05",{{30u,13u},{30u,23u},{30u,33u},{30u,43u}}},
{"q06",{{131073000u,0u},{131073001u,1u},{131073002u,0u},{131073003u,1u}}},
{"q07",{{492824u,161608u},{492824u,161608u},{492824u,161608u},{492824u,161608u}}},
{"q08",{{2u,132u},{12u,132u},{22u,132u},{32u,132u}}},
{"q09",{{2u,3u},{12u,13u},{22u,23u},{32u,33u}}},
{"q10",{{3221241344u,1140865024u},{3221241344u,1157642240u},{3221241344u,1174419456u},{3221241344u,1191196672u}}},
{"q11",{{50991384u,54u},{522595636u,166u},{994199888u,278u},{1465804140u,390u}}},
{"q12",{{3010u,402u},{3111u,402u},{3212u,402u},{3313u,402u}}},
{"q13",{{15u,107u},{25u,207u},{35u,307u},{45u,107u}}},
{"q14",{{4u,180u},{15u,195u},{26u,210u},{7u,225u}}},
{"q15",{{3u,12u},{2u,9u},{3u,15u},{3u,12u}}},
{"q16",{{1001u,61166u},{1011u,61166u},{1021u,61166u},{1031u,61166u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct M { float4x4 m; float3x3 n; packed_float3 p; float w; };
struct L { uchar tag; float3 dir; ushort2 uv; bool on; };
struct T { half4 h; ushort3 k; uchar4 c; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M *mp = (device M *)s;
    mp->m = float4x4(float4(1.0f, 2.0f, 3.0f, 4.0f), float4(11.0f, 12.0f, 13.0f, 14.0f), float4(21.0f, 22.0f, 23.0f, 24.0f), float4(31.0f, 32.0f, 33.0f, 34.0f));
    mp->n = float3x3(float3(101.0f, 102.0f, 103.0f), float3(111.0f, 112.0f, 113.0f), float3(121.0f, 122.0f, 123.0f));
    mp->p = packed_float3(201.0f, 202.0f, 203.0f);
    mp->w = 204.0f;
    device float *f = (device float *)s;
    o[0] = uint(f[c * 4u + 1u]);
    o[1] = uint(f[16u + (c % 3u) * 4u + 2u]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device float *f = (device float *)s;
    for (uint i = 0u; i < 32u; i++) {
        if (i != 19u && i != 23u && i != 27u) { f[i] = float(i + 1u); }
    }
    device M *mp = (device M *)s;
    o[0] = uint(mp->m[c][1]);
    o[1] = uint(mp->n[c % 3u][2]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x4 m = float4x4(float4(1.0f, 2.0f, 3.0f, 4.0f), float4(5.0f, 6.0f, 7.0f, 8.0f), float4(9.0f, 10.0f, 11.0f, 12.0f), float4(13.0f, 14.0f, 15.0f, 16.0f));
    float4 r = m * float4(float(c + 1u), 2.0f, 1.0f, 1.0f);
    o[0] = uint(r.x);
    o[1] = uint(r.y);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3x3 n = float3x3(float3(1.0f, 2.0f, 3.0f), float3(4.0f, 5.0f, 6.0f), float3(7.0f, 8.0f, 9.0f));
    float3x3 t = transpose(n);
    o[0] = uint(t[c % 3u][1]);
    o[1] = uint(t[2][c % 3u]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x4 m(1.0f);
    m[c] = float4(10.0f, 20.0f, 30.0f, 40.0f);
    o[0] = uint(m[c][2]);
    o[1] = uint(m[0][0] + m[1][1] + m[2][2] + m[3][3]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device L *lp = (device L *)s;
    lp->tag = uchar(9);
    lp->dir = float3(1.0f, 2.0f, 3.0f);
    lp->uv = ushort2(ushort(1000u + c), ushort(2000));
    lp->on = ((c & 1u) != 0u);
    o[0] = uint(s[32]) | (uint(s[33]) << 8u) | (uint(s[34]) << 16u) | (uint(s[35]) << 24u);
    o[1] = uint(s[36]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = uint(sizeof(L)) * 10000u + uint(sizeof(M)) * 100u + uint(sizeof(T));
    o[1] = uint(alignof(L)) * 10000u + uint(alignof(M)) * 100u + uint(alignof(T));
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device packed_float3 *p = (device packed_float3 *)s;
    for (uint i = 0u; i < 4u; i++) {
        p[i] = packed_float3(float(i * 10u + 1u), float(i * 10u + 2u), float(i * 10u + 3u));
    }
    device float *f = (device float *)(s + 48);
    *f = 99.0f;
    o[0] = uint(p[c].y);
    o[1] = uint(*f) + uint(p[3].z);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device float3 *p = (device float3 *)s;
    for (uint i = 0u; i < 4u; i++) {
        p[i] = float3(float(i * 10u + 1u), float(i * 10u + 2u), float(i * 10u + 3u));
    }
    device float *f = (device float *)s;
    o[0] = uint(p[c].y);
    o[1] = uint(f[c * 4u + 2u]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device T *tp = (device T *)s;
    tp->h = half4(half(1.5f), half(-2.0f), half(0.5f), half(4.0f + float(c)));
    tp->k = ushort3(ushort(11), ushort(22), ushort(33));
    tp->c = uchar4(uchar(1), uchar(2), uchar(3), uchar(4));
    device ushort *u = (device ushort *)s;
    o[0] = uint(u[0]) | (uint(u[1]) << 16u);
    o[1] = uint(u[2]) | (uint(u[3]) << 16u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar4 *p = (device const uchar4 *)(a + 4u * c);
    uchar4 v = (*p).wzyx;
    o[0] = uint(v.x) | (uint(v.y) << 8u) | (uint(v.z) << 16u) | (uint(v.w) << 24u);
    o[1] = uint(v.x) + uint(v.y) + uint(v.z) + uint(v.w);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *p = (device uint4 *)s;
    *p = uint4(1u, 2u, 3u, 4u);
    (*p).xz = uint2(10u + c, 30u + c);
    o[0] = p->x + p->z * 100u;
    o[1] = p->y + p->w * 100u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device float4 *p = (device float4 *)s;
    *p = float4(10.0f, 20.0f, 30.0f, 40.0f);
    float old = (*p)[c];
    (*p)[c] = old + 5.0f;
    uint3 t = uint3(100u, 200u, 300u);
    t[c % 3u] += 7u;
    o[0] = uint((*p)[c]);
    o[1] = t[c % 3u];
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint g[3][5];
    uint sum = 0u;
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 5; j++) {
            g[i][j] = uint(i * 10 + j) + c;
            sum += g[i][j];
        }
    }
    o[0] = g[c % 3u][4];
    o[1] = sum;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool t[8];
    for (int i = 0; i < 8; i++) {
        t[i] = ((uint(i) + c) % 3u == 0u);
    }
    uint count = 0u;
    uint weighted = 0u;
    for (int i = 0; i < 8; i++) {
        if (t[i]) { count += 1u; weighted += uint(i + 1); }
    }
    o[0] = count;
    o[1] = weighted;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device packed_ushort3 *p = (device packed_ushort3 *)(s + 2);
    for (uint i = 0u; i < 4u; i++) {
        p[i] = packed_ushort3(ushort(1000u + i * 10u), ushort(1001u + i * 10u), ushort(1002u + i * 10u));
    }
    o[0] = uint(p[c].y);
    o[1] = uint(s[1]) | (uint(s[26]) << 8u);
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

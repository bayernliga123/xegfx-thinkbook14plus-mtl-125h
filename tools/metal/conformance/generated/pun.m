// pun: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{833u,264u},{854u,285u},{875u,306u},{896u,327u}}},
{"q02",{{21723u,125178u},{21744u,130575u},{21765u,135972u},{21786u,141369u}}},
{"q03",{{1170u,58u},{1180u,78u},{1190u,98u},{1200u,118u}}},
{"q04",{{11030u,6150u},{11040u,6200u},{11050u,6250u},{11060u,6300u}}},
{"q05",{{595u,18575u},{610u,20075u},{625u,21575u},{640u,23075u}}},
{"q06",{{240u,511u},{330u,529u},{340u,539u},{270u,541u}}},
{"q07",{{3718u,4549u},{3724u,4615u},{3430u,4642u},{3736u,4747u}}},
{"q08",{{1268u,3004u},{1304u,3040u},{1340u,3076u},{1376u,3112u}}},
{"q09",{{839u,2619u},{867u,2647u},{895u,2675u},{923u,2703u}}},
{"q10",{{6743u,4458u},{7718u,4510u},{8695u,4564u},{3896u,4326u}}},
{"q11",{{673059850u,740365835u},{757143052u,824449037u},{841226254u,908532239u},{925309456u,723391501u}}},
{"q12",{{1065549824u,1082327040u},{1074003968u,1090781184u},{1082458112u,1065680896u},{1090912256u,1074135040u}}},
{"q13",{{10032000u,11032100u},{11042101u,12042201u},{12052202u,13052302u},{13062303u,10062003u}}},
{"q14",{{200103u,403300u},{403301u,201104u},{202105u,403302u},{403303u,203106u}}},
{"q15",{{24875u,15336u},{24929u,15606u},{24953u,15837u},{24947u,16029u}}},
{"q16",{{973u,301u},{994u,322u},{1015u,343u},{1036u,364u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct A { uint k; ushort v; };
struct B { ushort x; uchar y; uchar z; };
struct C { float f; uint i; };
struct D { uchar4 c; ushort2 u; uint w; };
struct E { ushort a; ushort b; ushort c; };
struct F { D d[3]; uint tag; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    uint ks[6] = {42u, 7u, 29u, 13u, 58u, 21u};
    uint vs[6] = {10u, 11u, 12u, 13u, 14u, 15u};
    A arr[6];
    for (uint i = 0u; i < 6u; i++) { arr[i].k = ks[i] + c + seed; arr[i].v = ushort(vs[i] + c); }
    for (uint i = 0u; i < 6u; i++) {
        uint m = i;
        for (uint j = i + 1u; j < 6u; j++) if (arr[j].k < arr[m].k) m = j;
        if (m != i) { A t = arr[i]; arr[i] = arr[m]; arr[m] = t; }
    }
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 6u; i++) { x += arr[i].k * (i + 1u); y += uint(arr[i].v) * (i + 1u); }
    o[0] = x; o[1] = y;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    B arr[6];
    for (uint i = 0u; i < 6u; i++) {
        arr[i].x = ushort(1000u + 10u * i + c + seed);
        arr[i].y = uchar(20u + i + c);
        arr[i].z = uchar(30u + 2u * i + c);
    }
    B t = arr[c]; arr[c] = arr[c + 2u]; arr[c + 2u] = t;
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 6u; i++) {
        x += uint(arr[i].x) * (i + 1u);
        y += (uint(arr[i].y) * 256u + uint(arr[i].z)) * (i + 1u);
    }
    o[0] = x; o[1] = y;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    C arr[4];
    for (uint i = 0u; i < 4u; i++) {
        arr[i].f = float(seed + i) - 1.5f + float(c);
        arr[i].i = 100u + 10u * i + c + seed;
    }
    C t = arr[0];
    for (uint i = 0u; i < 3u; i++) arr[i] = arr[i + 1u];
    arr[3] = t;
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 4u; i++) { x += arr[i].i * (i + 1u); y += uint(arr[i].f * 2.0f) * (i + 1u); }
    o[0] = x; o[1] = y;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    D arr[4];
    for (uint i = 0u; i < 4u; i++) {
        arr[i].c = uchar4(uchar(10u + i + seed), uchar(20u + i), uchar(30u + i), uchar(40u + i + c));
        arr[i].u = ushort2(ushort(100u + i + c), ushort(200u + i));
        arr[i].w = 1000u + 100u * i + c + seed;
    }
    for (uint i = 0u; i < 2u; i++) { D t = arr[i]; arr[i] = arr[3u - i]; arr[3u - i] = t; }
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 4u; i++) {
        x += arr[i].w * (i + 1u);
        y += (uint(arr[i].c.x) + uint(arr[i].c.y) * 2u + uint(arr[i].c.z) * 3u + uint(arr[i].c.w) * 4u
              + uint(arr[i].u.x) + uint(arr[i].u.y)) * (i + 1u);
    }
    o[0] = x; o[1] = y;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    uint av[5] = {10u, 11u, 12u, 13u, 14u};
    uint bv[5] = {50u, 20u, 40u, 10u, 30u};
    uint cv[5] = {70u, 71u, 72u, 73u, 74u};
    E arr[5];
    for (uint i = 0u; i < 5u; i++) {
        arr[i].a = ushort(av[i] + c);
        arr[i].b = ushort(bv[i] + seed + c);
        arr[i].c = ushort(cv[i]);
    }
    for (uint i = 1u; i < 5u; i++) {
        E key = arr[i];
        int j = int(i) - 1;
        while (j >= 0 && arr[j].b > key.b) { arr[j + 1] = arr[j]; j--; }
        arr[j + 1] = key;
    }
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 5u; i++) {
        x += uint(arr[i].b) * (i + 1u);
        y += (uint(arr[i].a) * 100u + uint(arr[i].c)) * (i + 1u);
    }
    o[0] = x; o[1] = y;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    threadgroup A t[4];
    for (uint i = 0u; i < 4u; i++) { t[i].k = 10u * (i + 1u) + seed + c; t[i].v = ushort(50u + i + c); }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    A tmp = t[c]; t[c] = t[3u - c]; t[3u - c] = tmp;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 4u; i++) { x += t[i].k * (i + 1u); y += uint(t[i].v) * (i + 1u); }
    o[0] = x; o[1] = y;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    threadgroup D t[3];
    for (uint i = 0u; i < 3u; i++) {
        t[i].c = uchar4(uchar(seed + i), uchar(2u + i), uchar(3u + i), uchar(4u + i + c));
        t[i].u = ushort2(ushort(300u + i), ushort(400u + i + c));
        t[i].w = 500u + 100u * i + seed + c;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint i1 = c % 3u, i2 = (c + 1u) % 3u;
    D tmp = t[i1]; t[i1] = t[i2]; t[i2] = tmp;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 3u; i++) {
        x += t[i].w * (i + 1u);
        y += (uint(t[i].c.x) + uint(t[i].c.w) * 10u + uint(t[i].u.x) + uint(t[i].u.y)) * (i + 1u);
    }
    o[0] = x; o[1] = y;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    uint ks[8] = {35u, 10u, 45u, 20u, 5u, 40u, 25u, 30u};
    A arr[8];
    for (uint i = 0u; i < 8u; i++) { arr[i].k = ks[i] + seed + c; arr[i].v = ushort(80u + i + c); }
    uint pivot = arr[7].k;
    int i = -1;
    for (uint j = 0u; j < 7u; j++) {
        if (arr[j].k < pivot) {
            i++;
            A t = arr[i]; arr[i] = arr[j]; arr[j] = t;
        }
    }
    { A t = arr[i + 1]; arr[i + 1] = arr[7]; arr[7] = t; }
    uint x = 0u, y = 0u;
    for (uint n = 0u; n < 8u; n++) { x += arr[n].k * (n + 1u); y += uint(arr[n].v) * (n + 1u); }
    o[0] = x; o[1] = y;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    uint ks[7] = {5u, 50u, 40u, 30u, 45u, 35u, 20u};
    A arr[7];
    for (uint i = 0u; i < 7u; i++) { arr[i].k = ks[i] + seed + c; arr[i].v = ushort(90u + i + c); }
    uint i = 0u;
    while (true) {
        uint l = 2u * i + 1u;
        if (l >= 7u) break;
        uint child = l;
        if (l + 1u < 7u && arr[l + 1u].k > arr[l].k) child = l + 1u;
        if (arr[i].k >= arr[child].k) break;
        A t = arr[i]; arr[i] = arr[child]; arr[child] = t;
        i = child;
    }
    uint x = 0u, y = 0u;
    for (uint n = 0u; n < 7u; n++) { x += arr[n].k * (n + 1u); y += uint(arr[n].v) * (n + 1u); }
    o[0] = x; o[1] = y;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    A arr[6];
    for (uint i = 0u; i < 6u; i++) { arr[i].k = 100u + 10u * i + seed; arr[i].v = ushort(200u + i); }
    A tmp = arr[c];
    tmp.k += 1000u + c;
    tmp.v = ushort(uint(tmp.v) + 50u + c);
    arr[(c + 3u) % 6u] = tmp;
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 6u; i++) { x += arr[i].k * (i + 1u); y += uint(arr[i].v) * (i + 1u); }
    o[0] = x; o[1] = y;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    uint w[4];
    for (uint i = 0u; i < 4u; i++)
        w[i] = as_type<uint>(uchar4(uchar(seed + 7u + i + c), uchar(20u + 2u * i),
                                    uchar(30u + 3u * i), uchar(40u + 4u * i + c)));
    o[0] = w[c];
    o[1] = w[(c + 1u) & 3u];
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    float f[4];
    for (uint i = 0u; i < 4u; i++)
        f[i] = as_type<float>(0x3F800000u + i * 0x00800000u + (seed + c) * 0x00010000u);
    o[0] = as_type<uint>(f[c]);
    o[1] = as_type<uint>(f[(c + 2u) & 3u]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    uint w[4];
    for (uint i = 0u; i < 4u; i++)
        w[i] = as_type<uint>(ushort2(ushort(1000u + 100u * i + seed + c), ushort(2000u + 100u * i + c)));
    ushort2 p = as_type<ushort2>(w[c]);
    ushort2 r = as_type<ushort2>(w[(c + 1u) & 3u]);
    o[0] = uint(p.x) * 10000u + uint(p.y);
    o[1] = uint(r.x) * 10000u + uint(r.y);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    ulong qv[2];
    qv[0] = as_type<ulong>(uint2(100u + seed + c, 200u + c));
    qv[1] = as_type<ulong>(uint2(300u + c, 400u + seed));
    uint idx = c & 1u;
    ulong v = qv[idx];
    ulong v2 = qv[1u - idx];
    o[0] = uint(v) + uint(v >> 32u) * 1000u;
    o[1] = uint(v2) + uint(v2 >> 32u) * 1000u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    F fs[2];
    for (uint i = 0u; i < 2u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            fs[i].d[j].c = uchar4(uchar(seed + i * 10u + j), uchar(20u + j),
                                  uchar(30u + i), uchar(40u + j + c));
            fs[i].d[j].u = ushort2(ushort(100u + 10u * i + j), ushort(200u + j + c));
            fs[i].d[j].w = 1000u + 100u * i + 10u * j + seed + c;
        }
        fs[i].tag = 700u + i + c;
    }
    uint fi = c & 1u, j1 = c % 3u, j2 = (c + 2u) % 3u;
    D t = fs[fi].d[j1]; fs[fi].d[j1] = fs[fi].d[j2]; fs[fi].d[j2] = t;
    uint x = 0u, y = 0u;
    for (uint i = 0u; i < 2u; i++) {
        x += fs[i].tag * (i + 1u);
        for (uint j = 0u; j < 3u; j++) {
            uint n = i * 3u + j + 1u;
            x += fs[i].d[j].w * n;
            y += (uint(fs[i].d[j].c.x) + uint(fs[i].d[j].c.w) * 10u
                  + uint(fs[i].d[j].u.x) + uint(fs[i].d[j].u.y)) * n;
        }
    }
    o[0] = x; o[1] = y;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint seed = uint(a[0]);
    A left[3], right[3], merged[6];
    for (uint i = 0u; i < 3u; i++) {
        left[i].k = 10u + 20u * i + seed + c;
        left[i].v = ushort(11u + 2u * i + c);
        right[i].k = 20u + 20u * i + seed + c;
        right[i].v = ushort(12u + 2u * i + c);
    }
    uint i = 0u, j = 0u, k = 0u;
    while (i < 3u && j < 3u) {
        if (left[i].k <= right[j].k) merged[k++] = left[i++];
        else merged[k++] = right[j++];
    }
    while (i < 3u) merged[k++] = left[i++];
    while (j < 3u) merged[k++] = right[j++];
    uint x = 0u, y = 0u;
    for (uint n = 0u; n < 6u; n++) { x += merged[n].k * (n + 1u); y += uint(merged[n].v) * (n + 1u); }
    o[0] = x; o[1] = y;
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

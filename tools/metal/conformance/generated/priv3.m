// priv3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{821u,90u},{2045u,1108u},{3269u,2126u},{4493u,3144u}}},
{"q02",{{15879u,811u},{21879u,4811u},{27879u,8811u},{33879u,12811u}}},
{"q03",{{2908u,310u},{2995u,311u},{3082u,312u},{3169u,283u}}},
{"q04",{{273u,88u},{322u,90u},{371u,192u},{420u,94u}}},
{"q05",{{20467u,740u},{25469u,6741u},{30471u,12742u},{35473u,18743u}}},
{"q06",{{2820u,732u},{4185u,893u},{5550u,1082u},{6915u,1299u}}},
{"q07",{{231u,103u},{264u,1217u},{297u,2331u},{330u,3445u}}},
{"q08",{{575u,712u},{587u,4627u},{599u,8739u},{585u,12851u}}},
{"q09",{{3375u,2193u},{3690u,2027u},{4005u,1861u},{4320u,1695u}}},
{"q10",{{1485u,177u},{1770u,386u},{2055u,595u},{2340u,804u}}},
{"q11",{{1611u,1127u},{1637u,1124u},{1663u,1121u},{1689u,1118u}}},
{"q12",{{1508u,123003u},{1548u,124017u},{1588u,125031u},{1628u,126045u}}},
{"q13",{{4u,1016u},{4u,1011u},{4u,1016u},{4u,1015u}}},
{"q14",{{195u,3u},{197u,704u},{199u,1405u},{201u,2106u}}},
{"q15",{{459959u,4089u},{571959u,7089u},{683959u,10089u},{795959u,13089u}}},
{"q16",{{2800u,12u},{3738u,1067u},{4690u,2122u},{5656u,3177u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct HeadArr { uint head; uint v[8]; };
struct TwoArr { uint x[6]; uint y[6]; };
struct ItemArr { uint v[4]; uint tag; };
struct PtrBox { uint head; uint v[6]; };
struct NestedInner { uint v[5]; uint tag; };
struct NestedOuter { uint head; NestedInner inner; };
struct F3Box { float3 v[4]; uint tag; };
struct RetBox { uint v[6]; uint tag; };
struct HalfBox { half v[8]; uint tag; };

static void fill_ptr(thread uint *p, uint c, uint base) {
    for (uint i = 0u; i < 6u; i++) p[i] = base + i * 7u + c;
    p[c + 1u] += 100u;
}

static RetBox make_ret(uint c, uint base) {
    RetBox r;
    for (uint i = 0u; i < 6u; i++) r.v[i] = base + i * 11u;
    r.v[c + 2u] = 999u + c;
    r.tag = 60u + c;
    return r;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HeadArr x;
    x.head = b[c];
    for (uint i = 0u; i < 8u; i++) x.v[i] = uint(a[i + c * 4u]) + i * 3u;
    x.v[c + 2u] += 500u;
    thread uint *p = x.v;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += *p++;
    o[0] = x.head + sum;
    o[1] = x.head + x.v[7u - c];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TwoArr x;
    for (uint i = 0u; i < 6u; i++) x.x[i] = b[i + c];
    for (uint i = 0u; i < 6u; i++) x.y[i] = x.x[i];
    x.y[c] += 777u;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) sum += x.y[i];
    o[0] = sum;
    o[1] = x.y[c] + x.x[c];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ItemArr items[3];
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 4u; j++)
            items[i].v[j] = uint(a[i * 4u + j + c]) + i * 100u + j * 10u;
        items[i].tag = i * 10u + c;
    }
    items[c % 3u].v[c] += 1000u;
    uint sum = 0u;
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 4u; j++) sum += items[i].v[j];
        sum += items[i].tag;
    }
    o[0] = sum;
    o[1] = items[2].v[3u - c] + items[c % 3u].tag;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PtrBox x;
    x.head = 50u + c;
    fill_ptr(&x.v[0], c, uint(a[c]));
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) sum += x.v[i];
    o[0] = x.head + sum;
    o[1] = x.head + x.v[5u - c];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    NestedOuter x;
    x.head = 9u + c;
    x.inner.tag = 40u + c;
    for (uint i = 0u; i < 5u; i++) x.inner.v[i] = b[i * 2u + c];
    x.inner.v[c] += 333u;
    uint sum = 0u;
    for (uint i = 0u; i < 5u; i++) sum += x.inner.v[i];
    o[0] = x.head + x.inner.tag + sum;
    o[1] = x.inner.v[c] * 2u + x.inner.tag;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort v[10];
    for (uint i = 0u; i < 10u; i++)
        v[i] = ushort(uint(a[i + c * 3u]) * (i + 2u));
    thread ushort *p = v;
    uint sum = 0u;
    for (uint i = 0u; i < 10u; i++) sum += uint(*p++);
    o[0] = sum;
    o[1] = uint(v[9u - c]) + uint(v[c]);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    F3Box x;
    for (uint i = 0u; i < 4u; i++)
        x.v[i] = float3(float(i * 10u + c), float(a[i + c]), float(i + 1u) * 0.5f);
    x.tag = 7u + c;
    x.v[c].y += 100.0f;
    uint sum = x.tag;
    for (uint i = 0u; i < 4u; i++)
        sum += uint(x.v[i].x) + uint(x.v[i].y) + uint(x.v[i].z * 2.0f);
    o[0] = sum;
    o[1] = uint(x.v[c].x) * 100u + uint(x.v[c].y);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[4];
    for (uint i = 0u; i < 4u; i++)
        v[i] = 0x01020304u + i * 0x10101010u + c;
    thread uchar *p = reinterpret_cast<thread uchar *>(v);
    p[1u + c] = uchar(200u + c);
    p[15u - c] = a[c];
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++) sum += uint(p[i]);
    o[0] = sum;
    o[1] = (v[c] >> 8u) & 0xffffu;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[9];
    for (uint i = 0u; i < 9u; i++) v[i] = uint(a[i + c]) + i * 20u;
    uint sum = 0u;
    uint w = 1u;
    for (thread uint *p = &v[8]; ; p--) {
        sum += *p * w;
        w += 1u;
        if (p == v) break;
    }
    o[0] = sum;
    o[1] = v[c] + v[8u - c] * 10u;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[16];
    for (uint i = 0u; i < 16u; i++) v[i] = uint(a[i + c]) + i * 5u;
    thread uint *p = v + c;
    uint sum = 0u;
    for (uint i = 0u; i < 5u; i++) {
        sum += *p * (i + 1u);
        if (i < 4u) p += 3;
    }
    o[0] = sum;
    o[1] = v[c + 12u] + v[c] * 10u;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    RetBox x = make_ret(c, uint(a[c + 10u]));
    x.v[c] += 44u;
    uint sum = x.tag;
    for (uint i = 0u; i < 6u; i++) sum += x.v[i];
    o[0] = sum;
    o[1] = x.v[c + 2u] + x.v[5u - c];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v[5];
    for (uint i = 0u; i < 5u; i++)
        v[i] = uchar4(a[i + c], uchar(i * 10u + c), uchar(50u + i), uchar(200u - i));
    v[c].z = uchar(123u + c);
    uint sum = 0u;
    for (uint i = 0u; i < 5u; i++)
        sum += uint(v[i].x) + uint(v[i].y) + uint(v[i].z) + uint(v[i].w);
    o[0] = sum;
    o[1] = uint(v[c].z) * 1000u + uint(v[c].x);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool f[8];
    for (uint i = 0u; i < 8u; i++) f[i] = (uint(a[i + c * 2u]) & 1u) != 0u;
    f[c] = true;
    f[7u - c] = false;
    uint count = 0u;
    uint weighted = 0u;
    for (uint i = 0u; i < 8u; i++) {
        if (f[i]) {
            count += 1u;
            weighted += i + 1u;
        }
    }
    o[0] = count;
    o[1] = weighted + (f[c] ? 1000u : 0u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HalfBox x;
    for (uint i = 0u; i < 8u; i++)
        x.v[i] = half(float(i) * 1.5f + float(c) * 0.25f);
    x.v[c + 3u] = half(10.5f);
    x.tag = 3u + c;
    float sum = 0.0f;
    for (uint i = 0u; i < 8u; i++) sum += float(x.v[i]);
    o[0] = uint(sum * 4.0f) + x.tag;
    o[1] = uint(float(x.v[c]) * 4.0f) * 100u + x.tag;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[9];
    for (uint i = 0u; i < 9u; i++) v[i] = b[i + c];
    v[c] += 55u;
    thread uint *lo = v;
    thread uint *hi = &v[8];
    uint sum = 0u;
    while (lo < hi) {
        sum += *lo + *hi * 2u;
        lo++;
        hi--;
    }
    sum += *lo * 100u;
    o[0] = sum;
    o[1] = v[4] + v[c];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ring[7];
    for (uint i = 0u; i < 7u; i++) ring[i] = uint(a[i + c * 5u]) + i * 13u;
    uint head = c;
    for (uint k = 0u; k < 14u; k++) {
        ring[head] += k + 1u;
        head = (head + 1u) % 7u;
    }
    uint sum = 0u;
    for (uint i = 0u; i < 7u; i++) sum += ring[i] * (i + 1u);
    o[0] = sum;
    o[1] = head * 1000u + ring[head];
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

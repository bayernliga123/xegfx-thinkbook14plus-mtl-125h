// nullp: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{30051u,15017u},{12017u,2985u},{32051u,14987u},{14017u,2955u}}},
{"q02",{{7833u,713u},{11424u,714u},{61166u,1115u},{18606u,716u}}},
{"q03",{{45111u,30017u},{46111u,29018u},{47111u,28019u},{77u,3u}}},
{"q04",{{4100u,5027u},{31127u,34051u},{32137u,34058u},{4130u,5048u}}},
{"q05",{{56119u,7097u},{51102u,6097u},{45085u,5097u},{38068u,4097u}}},
{"q06",{{33051u,30111u},{21034u,21222u},{23034u,21111u},{25034u,21111u}}},
{"q07",{{23017u,24184u},{24017u,25184u},{25017u,26184u},{26017u,27184u}}},
{"q08",{{212u,301u},{1195u,285u},{2178u,269u},{3161u,253u}}},
{"q09",{{126128127u,1269u},{127128127u,1271u},{128128127u,1275u},{128128127u,1283u}}},
{"q10",{{909u,58u},{909u,157u},{808u,453u},{909u,751u}}},
{"q11",{{24120u,1063u},{25128u,1413u},{26136u,1791u},{27144u,2141u}}},
{"q12",{{87u,246u},{137u,274u},{187u,302u},{237u,330u}}},
{"q13",{{142u,11191u},{180u,13215u},{223u,14239u},{0u,7u}}},
{"q14",{{4290677850u,675u},{4288377675u,600u},{4286077500u,525u},{4283777325u,450u}}},
{"q15",{{3008226u,102157u},{3108226u,102164u},{3208226u,102171u},{3308226u,102178u}}},
{"q16",{{4173882378u,558u},{4291322925u,600u},{4206918196u,616u},{4207378747u,637u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct PtrBox {
    device const uint *p;
    uint n;
};

static uint read_or_zero(const device uint *p, uint i) {
    return p == nullptr ? 0u : p[i];
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = nullptr;
    if ((c & 1u) == 0u) p = b + 10;
    o[0] = b[8 + c] + (p != nullptr ? p[0] : 1000u) + (p != nullptr ? p[2] : 2000u);
    o[1] = (p != nullptr ? p[5] : 3000u) ^ (c * 17u);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uchar *p = nullptr;
    if (c != 2u) p = s + 16 + c * 4u;
    uint val = uint(a[20 + c]);
    if (p != nullptr) {
        p[0] = uchar(val + 10u);
        p[1] = uchar(val * 2u);
    }
    o[0] = uint(s[16 + c * 4u]) + 256u * uint(s[17 + c * 4u]);
    o[1] = (p != nullptr ? 500u + c : 900u + c) + uint(a[30]);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = nullptr;
    if (c < 3u) p = b + 20;
    o[0] = read_or_zero(p, c) + read_or_zero(p, 5u) + 77u;
    o[1] = read_or_zero(nullptr, 0u) + read_or_zero(p, 10u - c) + c;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PtrBox box;
    box.p = nullptr;
    if (c == 1u || c == 2u) box.p = b + 30;
    box.n = 100u + c * 10u;
    o[0] = box.p != nullptr ? box.p[c] + box.n : 4000u + box.n;
    o[1] = (box.p != nullptr ? box.p[4] : 5000u) + uint(a[40 + c]);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 5 + c;
    device const uint *end = b + 12;
    uint sum = 0u;
    uint n = 0u;
    while (p != end) {
        sum += *p;
        p++;
        n++;
    }
    o[0] = sum;
    o[1] = n * 1000u + uint(a[50]);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 8 + c;
    device const uint *q = b + 15;
    uint acc = 0u;
    uint n = 0u;
    while (p < q) {
        acc += *p;
        p += 3;
        n++;
    }
    o[0] = acc;
    o[1] = n * 10000u + (p != q ? 111u : 222u) + ((b + 8 + c) != (b + 8) ? 1000u : 0u);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 20 + c;
    ulong addr = reinterpret_cast<ulong>(p);
    device const uint *q = reinterpret_cast<device const uint *>(addr + 12ul);
    o[0] = *q;
    o[1] = q[1] + uint(a[60]);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint w[2] = {0xA1B2C3D4u, 0x10203040u};
    thread uchar *bp = reinterpret_cast<thread uchar *>(w) + c;
    uint pick = uint(reinterpret_cast<ulong>(bp) & 3ul);
    o[0] = uint(bp[0]) + pick * 1000u;
    o[1] = uint(reinterpret_cast<thread uchar *>(&w[1])[pick]) + uint(a[70]);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 v[2];
    v[0] = float4(1.5f, -2.25f, 3.0f, 0.5f + float(c));
    v[1] = as_type<float4>(uint4(0x40800000u, 0xBE800000u, 0x3F800000u, 0x40000000u + (c << 23)));
    uint4 u[2];
    u[0] = as_type<uint4>(v[0]);
    u[1] = as_type<uint4>(v[1]);
    o[0] = ((u[0].x >> 23) & 255u) + ((u[0].y >> 23) & 255u) * 1000u + ((u[0].w >> 23) & 255u) * 1000000u;
    o[1] = ((u[1].z >> 23) & 255u) + uint(v[1].x * 10.0f + v[1].z * 100.0f + v[1].w) + (v[1].y < 0.0f ? 1000u : 0u);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint tab[8] = {101u, 202u, 303u, 404u, 505u, 606u, 707u, 808u};
    int idx = clamp(int(c) * 3 - 2, 0, 7);
    int idx2 = clamp(10 - int(c) * 4, 0, 7);
    o[0] = tab[idx] + tab[idx2];
    o[1] = uint(idx * 100 + idx2) + uint(a[80]);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint f[16];
    uint total = 0u;
    for (int i = 0; i < 16; i++) {
        uint acc = 0u;
        acc += 1u * uint(a[16 + int(c) + clamp(i - 2, 0, 15)]);
        acc += 2u * uint(a[16 + int(c) + clamp(i - 1, 0, 15)]);
        acc += 3u * uint(a[16 + int(c) + clamp(i, 0, 15)]);
        acc += 2u * uint(a[16 + int(c) + clamp(i + 1, 0, 15)]);
        acc += 1u * uint(a[16 + int(c) + clamp(i + 2, 0, 15)]);
        f[i] = acc;
        total += acc;
    }
    o[0] = total;
    o[1] = f[c * 5u];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint p00 = uint(a[64 + c]);
    uint p10 = uint(a[68 + c]);
    uint p01 = uint(a[80 + c]);
    uint p11 = uint(a[84 + c]);
    uint fx = 64u * c;
    uint fy = 192u - 64u * c;
    uint top = p00 * (256u - fx) + p10 * fx;
    uint bottom = p01 * (256u - fx) + p11 * fx;
    o[0] = (top * (256u - fy) + bottom * fy) >> 16;
    o[1] = (top >> 8) + (bottom >> 8);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint g[16] = {0u, 1u, 4u, 9u, 16u, 25u, 36u, 49u, 64u, 81u, 100u, 121u, 144u, 169u, 196u, 225u};
    uint x = uint(a[100 + c * 40u]);
    uint pos = x >> 4;
    uint frac = x & 15u;
    o[0] = g[pos] + (((g[pos + 1u] - g[pos]) * frac) >> 4);
    o[1] = x + pos * 1000u;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 src = uchar4(uchar(10u + 5u * c), uchar(20u + 5u * c), uchar(30u + 5u * c), uchar(51u + 51u * c));
    uchar4 dst = uchar4(uchar(100u), uchar(150u), uchar(200u), uchar(255u));
    uint4 sv = uint4(src);
    uint4 dv = uint4(dst);
    uint inv = 255u - sv.w;
    uint4 out = sv + (dv * inv + 127u) / 255u;
    o[0] = out.x | (out.y << 8) | (out.z << 16) | (out.w << 24);
    o[1] = out.x + out.y + out.z + out.w;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 v = uint4(10u, 20u, 30u, 40u);
    for (uint i = 0u; i < 4u; i++) {
        uint4 w = uint4(i * 100u + c * 10u, i * 7u + 5u, 999u, 888u);
        v.zx = w.xy;
        v.y += w.y;
        v.w += v.x;
    }
    o[0] = v.x + v.y * 100u + v.z * 10000u;
    o[1] = v.w * 1000u + v.y + uint(a[120 + c]);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 p = uchar4(a[5 + c], a[15 + c], a[25 + c], a[35 + c]);
    uchar4 q = uchar4(uchar(10u), uchar(100u), uchar(200u), uchar(250u));
    bool4 cond = p > uchar4(uchar(40u), uchar(115u), uchar(185u), uchar(200u));
    uchar4 sel = select(q, p, cond);
    uint4 u = uint4(sel);
    o[0] = u.x | (u.y << 8) | (u.z << 16) | (u.w << 24);
    o[1] = u.x + u.y + u.z + u.w;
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

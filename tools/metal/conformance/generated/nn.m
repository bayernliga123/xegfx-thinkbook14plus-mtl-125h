// nn: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{970u,3358u},{1012u,3484u},{1822u,2842u},{1608u,2712u}}},
{"q02",{{10272u,101224u},{10072u,100324u},{9928u,99676u},{9840u,99280u}}},
{"q03",{{1609u,7420u},{648u,2747u},{1221u,5345u},{1428u,6683u}}},
{"q04",{{10569u,107095u},{9643u,92374u},{10082u,102803u},{10167u,96248u}}},
{"q05",{{99000u,101736u},{99056u,102816u},{99112u,102872u},{99168u,102928u}}},
{"q06",{{66u,3u},{192u,3u},{255u,0u},{188u,3u}}},
{"q07",{{5u,248u},{0u,140u},{4u,247u},{0u,135u}}},
{"q08",{{1043u,1042u},{1000u,999u},{971u,970u},{963u,969u}}},
{"q09",{{1904u,5840u},{1872u,5456u},{2096u,5456u},{1808u,4944u}}},
{"q10",{{2439740266u,13868u},{926057071u,12784u},{1027180883u,12724u},{1128304792u,13432u}}},
{"q11",{{9973u,99876u},{9973u,99589u},{9991u,100097u},{10027u,100633u}}},
{"q12",{{183u,2942u},{200u,3374u},{191u,3142u},{164u,2610u}}},
{"q13",{{235803154u,1077027858u},{235672084u,1077028372u},{235737619u,1077028115u},{252449044u,1076962580u}}},
{"q14",{{11357u,2273u},{10660u,2164u},{11243u,1287u},{10290u,1946u}}},
{"q15",{{8967u,52836u},{9771u,30188u},{11231u,14068u},{9395u,4060u}}},
{"q16",{{9861u,100047u},{9902u,100538u},{9949u,99549u},{9993u,100951u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Acc4 { float4 a; float4 b; float4 c; float4 d; };
struct Pair { int x; int y; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint px = 2u + c;
    uint py = 3u;
    int v0 = int(a[(py - 1u) * 8u + px - 1u]);
    int v1 = int(a[(py - 1u) * 8u + px]);
    int v2 = int(a[(py - 1u) * 8u + px + 1u]);
    int v3 = int(a[py * 8u + px - 1u]);
    int v4 = int(a[py * 8u + px]);
    int v5 = int(a[py * 8u + px + 1u]);
    int v6 = int(a[(py + 1u) * 8u + px - 1u]);
    int v7 = int(a[(py + 1u) * 8u + px]);
    int v8 = int(a[(py + 1u) * 8u + px + 1u]);
    int p0 = v0;
    int p1 = -2 * v1;
    int p2 = 3 * v2;
    int p3 = 0 * v3;
    int p4 = 5 * v4;
    int p5 = -v5;
    int p6 = 2 * v6;
    int p7 = v7;
    int p8 = -3 * v8;
    o[0] = uint(p0 + p1 + p2 + p3 + p4 + p5 + p6 + p7 + p8);
    o[1] = uint(abs(p0) + abs(p1) + abs(p2) + abs(p3) + abs(p4) + abs(p5) + abs(p6) + abs(p7) + abs(p8));
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Acc4 acc;
    acc.a = float4(0.0f);
    acc.b = float4(0.0f);
    acc.c = float4(0.0f);
    acc.d = float4(0.0f);
    for (uint k = 0u; k < 4u; k++) {
        float vk = float(int(b[k + c] % 7u) - 3);
        float4 top = float4(float(int(a[k] & 7u) - 3) * 0.5f, float(int(a[8u + k] & 7u) - 3) * 0.5f, float(int(a[16u + k] & 7u) - 3) * 0.5f, float(int(a[24u + k] & 7u) - 3) * 0.5f);
        float4 bottom = float4(float(int(a[32u + k] & 7u) - 3) * 0.5f, float(int(a[40u + k] & 7u) - 3) * 0.5f, float(int(a[48u + k] & 7u) - 3) * 0.5f, float(int(a[56u + k] & 7u) - 3) * 0.5f);
        acc.a += top * vk;
        acc.b += bottom * vk;
    }
    for (uint k = 4u; k < 8u; k++) {
        float vk = float(int(b[k + c] % 7u) - 3);
        float4 top = float4(float(int(a[k] & 7u) - 3) * 0.5f, float(int(a[8u + k] & 7u) - 3) * 0.5f, float(int(a[16u + k] & 7u) - 3) * 0.5f, float(int(a[24u + k] & 7u) - 3) * 0.5f);
        float4 bottom = float4(float(int(a[32u + k] & 7u) - 3) * 0.5f, float(int(a[40u + k] & 7u) - 3) * 0.5f, float(int(a[48u + k] & 7u) - 3) * 0.5f, float(int(a[56u + k] & 7u) - 3) * 0.5f);
        acc.c += top * vk;
        acc.d += bottom * vk;
    }
    float4 yTop = acc.a + acc.c;
    float4 yBottom = acc.b + acc.d;
    float sum = yTop.x + yTop.y + yTop.z + yTop.w + yBottom.x + yBottom.y + yBottom.z + yBottom.w;
    float weighted = yTop.x + 2.0f * yTop.y + 3.0f * yTop.z + 4.0f * yTop.w + 5.0f * yBottom.x + 6.0f * yBottom.y + 7.0f * yBottom.z + 8.0f * yBottom.w;
    o[0] = uint(sum * 2.0f + 10000.0f);
    o[1] = uint(weighted * 2.0f + 100000.0f);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 hA = uint4(0u);
    uint4 hB = uint4(0u);
    for (uint t = 0u; t < 16u; t++) {
        uint gb = t * 8u + c * 17u;
        uint xb = t * 8u + c * 29u;
        uint4 gA = uint4(uint(a[(gb + 0u) & 127u]), uint(a[(gb + 1u) & 127u]), uint(a[(gb + 2u) & 127u]), uint(a[(gb + 3u) & 127u]));
        uint4 gB = uint4(uint(a[(gb + 4u) & 127u]), uint(a[(gb + 5u) & 127u]), uint(a[(gb + 6u) & 127u]), uint(a[(gb + 7u) & 127u]));
        uint4 xA = uint4(uint(a[128u + ((xb + 0u) & 127u)]), uint(a[128u + ((xb + 1u) & 127u)]), uint(a[128u + ((xb + 2u) & 127u)]), uint(a[128u + ((xb + 3u) & 127u)]));
        uint4 xB = uint4(uint(a[128u + ((xb + 4u) & 127u)]), uint(a[128u + ((xb + 5u) & 127u)]), uint(a[128u + ((xb + 6u) & 127u)]), uint(a[128u + ((xb + 7u) & 127u)]));
        hA = (gA * hA + (uint4(256u) - gA) * xA) >> uint4(8u);
        hB = (gB * hB + (uint4(256u) - gB) * xB) >> uint4(8u);
    }
    o[0] = hA.x + hA.y + hA.z + hA.w + hB.x + hB.y + hB.z + hB.w;
    o[1] = hA.x + 2u * hA.y + 3u * hA.z + 4u * hA.w + 5u * hB.x + 6u * hB.y + 7u * hB.z + 8u * hB.w;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x1 = 0;
    int x2 = 0;
    int y1 = 0;
    int y2 = 0;
    int sum = 0;
    int weighted = 0;
    for (uint n = 0u; n < 16u; n++) {
        int x = int(a[16u + c * 16u + n]) - 128;
        int acc = 128 * x + 64 * x1 + 32 * x2 + 64 * y1 - 32 * y2;
        int y = acc >= 0 ? (acc >> 8) : -((-acc) >> 8);
        sum += y;
        weighted += y * int(n + 1u);
        x2 = x1;
        x1 = x;
        y2 = y1;
        y1 = y;
    }
    o[0] = uint(sum + 10000);
    o[1] = uint(weighted + 100000);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int re[8];
    int im[8];
    for (uint k = 0u; k < 8u; k++) {
        re[k] = int(a[k * 4u + c]) - 128;
        im[k] = int(a[64u + k * 4u + c]) - 128;
    }
    for (uint len = 2u; len <= 8u; len *= 2u) {
        uint halfLen = len / 2u;
        int oldRe[8];
        int oldIm[8];
        for (uint k = 0u; k < 8u; k++) {
            oldRe[k] = re[k];
            oldIm[k] = im[k];
        }
        for (uint base = 0u; base < 8u; base += len) {
            for (uint j = 0u; j < halfLen; j++) {
                int tr = 1;
                int ti = 0;
                if (len == 4u && j == 1u) { tr = 0; ti = -1; }
                if (len == 8u && j == 1u) { tr = 0; ti = -1; }
                if (len == 8u && j == 2u) { tr = -1; ti = 0; }
                if (len == 8u && j == 3u) { tr = 0; ti = 1; }
                int ur = oldRe[base + j];
                int ui = oldIm[base + j];
                int vr0 = oldRe[base + j + halfLen];
                int vi0 = oldIm[base + j + halfLen];
                int vr = tr * vr0 - ti * vi0;
                int vi = tr * vi0 + ti * vr0;
                re[base + j] = ur + vr;
                im[base + j] = ui + vi;
                re[base + j + halfLen] = ur - vr;
                im[base + j + halfLen] = ui - vi;
            }
        }
    }
    int sumRe = 0;
    int weightedIm = 0;
    for (uint k = 0u; k < 8u; k++) {
        sumRe += re[k];
        weightedIm += im[k] * int(k + 1u);
    }
    o[0] = uint(sumRe + 100000);
    o[1] = uint(weightedIm + 100000);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint top = 2u * c;
    uint left = 2u * c;
    uint v0 = uint(a[top * 8u + left]);
    uint v1 = uint(a[top * 8u + left + 1u]);
    uint v2 = uint(a[(top + 1u) * 8u + left]);
    uint v3 = uint(a[(top + 1u) * 8u + left + 1u]);
    uint best = v0;
    uint index = 0u;
    if (v1 > best) { best = v1; index = 1u; }
    if (v2 > best) { best = v2; index = 2u; }
    if (v3 > best) { best = v3; index = 3u; }
    o[0] = best;
    o[1] = index;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint bestIndex = 0u;
    uint best = (b[0] + c * 123u) % 251u;
    for (uint k = 1u; k < 16u; k++) {
        uint score = (b[k] + c * 123u) % 251u;
        if (score > best) {
            best = score;
            bestIndex = k;
        }
    }
    o[0] = bestIndex;
    o[1] = best;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half acc = half(0);
    half accWeighted = half(0);
    for (uint k = 0u; k < 4u; k++) {
        half4 x = half4(half(int(a[c * 16u + k * 4u + 0u] & 7u) - 3) * half(0.5f), half(int(a[c * 16u + k * 4u + 1u] & 7u) - 3) * half(0.5f), half(int(a[c * 16u + k * 4u + 2u] & 7u) - 3) * half(0.5f), half(int(a[c * 16u + k * 4u + 3u] & 7u) - 3) * half(0.5f));
        half4 y = half4(half(int(b[k * 4u + c + 0u] % 7u) - 3), half(int(b[k * 4u + c + 1u] % 7u) - 3), half(int(b[k * 4u + c + 2u] % 7u) - 3), half(int(b[k * 4u + c + 3u] % 7u) - 3));
        acc += dot(x, y);
        accWeighted += dot(x, y.yxwz);
    }
    o[0] = uint(float(acc) * 2.0f + 1000.0f);
    o[1] = uint(float(accWeighted) * 2.0f + 1000.0f);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int s0 = 0;
    int s1 = 0;
    int s2 = 0;
    int s3 = 0;
    int q0 = 0;
    int q1 = 0;
    int q2 = 0;
    int q3 = 0;
    for (uint base = 0u; base < 16u; base += 4u) {
        int x0 = int(a[base * 8u + c * 2u]);
        int x1 = int(a[(base + 1u) * 8u + c * 2u]);
        int x2 = int(a[(base + 2u) * 8u + c * 2u]);
        int x3 = int(a[(base + 3u) * 8u + c * 2u]);
        s0 += x0;
        s1 += x1;
        s2 += x2;
        s3 += x3;
        q0 += x0 * x0;
        q1 += x1 * x1;
        q2 += x2 * x2;
        q3 += x3 * x3;
    }
    int sum = s0 + s1 + s2 + s3;
    int sumSquares = q0 + q1 + q2 + q3;
    o[0] = uint(sum);
    o[1] = uint((16 * sumSquares - sum * sum) / 256);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint px = 2u + c;
    uint py = 3u;
    uint i0 = (py - 1u) * 8u + px - 1u;
    uint i1 = (py - 1u) * 8u + px;
    uint i2 = (py - 1u) * 8u + px + 1u;
    uint i3 = py * 8u + px - 1u;
    uint i4 = py * 8u + px;
    uint i5 = py * 8u + px + 1u;
    uint i6 = (py + 1u) * 8u + px - 1u;
    uint i7 = (py + 1u) * 8u + px;
    uint i8 = (py + 1u) * 8u + px + 1u;
    int4 v0 = int4(int(a[i0]), int(a[i0 + 64u]), int(a[i0 + 128u]), int(a[i0 + 192u]));
    int4 v1 = int4(int(a[i1]), int(a[i1 + 64u]), int(a[i1 + 128u]), int(a[i1 + 192u]));
    int4 v2 = int4(int(a[i2]), int(a[i2 + 64u]), int(a[i2 + 128u]), int(a[i2 + 192u]));
    int4 v3 = int4(int(a[i3]), int(a[i3 + 64u]), int(a[i3 + 128u]), int(a[i3 + 192u]));
    int4 v4 = int4(int(a[i4]), int(a[i4 + 64u]), int(a[i4 + 128u]), int(a[i4 + 192u]));
    int4 v5 = int4(int(a[i5]), int(a[i5 + 64u]), int(a[i5 + 128u]), int(a[i5 + 192u]));
    int4 v6 = int4(int(a[i6]), int(a[i6 + 64u]), int(a[i6 + 128u]), int(a[i6 + 192u]));
    int4 v7 = int4(int(a[i7]), int(a[i7 + 64u]), int(a[i7 + 128u]), int(a[i7 + 192u]));
    int4 v8 = int4(int(a[i8]), int(a[i8 + 64u]), int(a[i8 + 128u]), int(a[i8 + 192u]));
    int4 p0 = v0 * int4(1, 0, 2, -1);
    int4 p1 = v1 * int4(0, 2, 1, 1);
    int4 p2 = v2 * int4(-1, 1, 0, 2);
    int4 p3 = v3 * int4(2, -1, 1, 0);
    int4 p4 = v4 * int4(3, 3, 3, 3);
    int4 p5 = v5 * int4(1, 0, -1, 2);
    int4 p6 = v6 * int4(0, 1, 2, -1);
    int4 p7 = v7 * int4(-2, 0, 1, 1);
    int4 p8 = v8 * int4(1, 2, -1, 0);
    int4 y = p0 + p1 + p2 + p3 + p4 + p5 + p6 + p7 + p8;
    o[0] = uint(clamp(y.x, 0, 2040) >> 3) | (uint(clamp(y.y, 0, 2040) >> 3) << 8u) | (uint(clamp(y.z, 0, 2040) >> 3) << 16u) | (uint(clamp(y.w, 0, 2040) >> 3) << 24u);
    o[1] = uint(y.x + y.y + y.z + y.w + 10000);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int multiplier = 37 + int(c) * 29;
    int part[4] = {0, 0, 0, 0};
    int weightedPart[4] = {0, 0, 0, 0};
    for (uint k = 0u; k < 16u; k++) {
        int x = int(a[k * 11u + c * 3u]) - 128;
        int product = x * multiplier;
        int y = product >= 0 ? ((product + 128) >> 8) : -(((-product) + 128) >> 8);
        part[k & 3u] += y;
        weightedPart[k & 3u] += y * int(k + 1u);
    }
    o[0] = uint(part[0] + part[1] + part[2] + part[3] + 10000);
    o[1] = uint(weightedPart[0] + weightedPart[1] + weightedPart[2] + weightedPart[3] + 100000);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int v[32];
    for (uint k = 0u; k < 32u; k++) {
        v[k] = int(a[k * 5u + c * 11u]) % 13;
    }
    for (uint offset = 1u; offset < 32u; offset *= 2u) {
        int old[32];
        for (uint k = 0u; k < 32u; k++) {
            old[k] = v[k];
        }
        for (uint k = 0u; k < 32u; k++) {
            if (k >= offset) {
                v[k] = old[k] + old[k - offset];
            }
        }
    }
    for (uint k = 0u; k < 32u; k++) {
        s[k] = uchar(v[k] & 255);
        s[32u + k] = uchar((v[k] >> 8) & 255);
    }
    int total = 0;
    for (uint k = 0u; k < 32u; k++) {
        total += int(s[k]) | (int(s[32u + k]) << 8);
    }
    o[0] = uint(v[31]);
    o[1] = uint(total);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int h0 = 0;
    int h1 = 0;
    int h2 = 0;
    int h3 = 0;
    for (uint k = 0u; k < 64u; k++) {
        uint value = uint(a[k * 2u + c]) ^ uint(a[128u + k]);
        uint bin = value >> 6u;
        if (bin == 0u) {
            h0++;
        } else if (bin == 1u) {
            h1++;
        } else if (bin == 2u) {
            h2++;
        } else {
            h3++;
        }
    }
    int cum0 = h0;
    int cum1 = cum0 + h1;
    int cum2 = cum1 + h2;
    int cum3 = cum2 + h3;
    s[0] = uchar(h0);
    s[1] = uchar(h1);
    s[2] = uchar(h2);
    s[3] = uchar(h3);
    s[4] = uchar(cum0);
    s[5] = uchar(cum1);
    s[6] = uchar(cum2);
    s[7] = uchar(cum3);
    o[0] = uint(s[0]) | (uint(s[1]) << 8u) | (uint(s[2]) << 16u) | (uint(s[3]) << 24u);
    o[1] = uint(s[4]) | (uint(s[5]) << 8u) | (uint(s[6]) << 16u) | (uint(s[7]) << 24u);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint d = 2u + c;
    uint center = 16u;
    int x0 = int(a[(center - 2u * d) * 6u + c]);
    int x1 = int(a[(center - d) * 6u + c]);
    int x2 = int(a[center * 6u + c]);
    int x3 = int(a[(center + d) * 6u + c]);
    int x4 = int(a[(center + 2u * d) * 6u + c]);
    int p0 = 3 * x0;
    int p1 = -2 * x1;
    int p2 = 5 * x2;
    int p3 = x3;
    int p4 = -4 * x4;
    o[0] = uint(p0 + p1 + p2 + p3 + p4 + 10000);
    o[1] = uint(abs(p0) + abs(p1) + abs(p2) + abs(p3) + abs(p4));
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 qv = int4(int(a[c * 4u + 0u]) - 128, int(a[c * 4u + 1u]) - 128, int(a[c * 4u + 2u]) - 128, int(a[c * 4u + 3u]) - 128);
    int4 kv = int4(int((b[c * 4u + 0u] >> 4u) & 15u) - 8, int((b[c * 4u + 1u] >> 4u) & 15u) - 8, int((b[c * 4u + 2u] >> 4u) & 15u) - 8, int((b[c * 4u + 3u] >> 4u) & 15u) - 8);
    int score = qv.x * kv.x + qv.y * kv.y + qv.z * kv.z + qv.w * kv.w;
    Pair norms;
    norms.x = qv.x * qv.x + qv.y * qv.y + qv.z * qv.z + qv.w * qv.w;
    norms.y = kv.x * kv.x + kv.y * kv.y + kv.z * kv.z + kv.w * kv.w;
    o[0] = uint(score + 10000);
    o[1] = uint(norms.x + norms.y);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int table[9] = {-240, -200, -140, -70, 0, 70, 140, 200, 240};
    int part[4] = {0, 0, 0, 0};
    int weightedPart[4] = {0, 0, 0, 0};
    for (uint k = 0u; k < 8u; k++) {
        uint u = uint(a[k * 23u + c * 5u]);
        uint segment = u >> 5u;
        uint fraction = u & 31u;
        int y = table[segment] + (((table[segment + 1u] - table[segment]) * int(fraction) + 16) >> 5);
        part[k & 3u] += y;
        weightedPart[k & 3u] += y * int(k + 1u);
    }
    o[0] = uint(part[0] + part[1] + part[2] + part[3] + 10000);
    o[1] = uint(weightedPart[0] + weightedPart[1] + weightedPart[2] + weightedPart[3] + 100000);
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

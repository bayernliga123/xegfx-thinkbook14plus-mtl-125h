// ds2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4548u,3672u},{4800u,3924u},{5504u,3012u},{3964u,3264u}}},
{"q02",{{21728u,20704u},{21664u,21056u},{21504u,20928u},{21824u,20896u}}},
{"q03",{{135u,7204u},{87u,5950u},{136u,7914u},{112u,7234u}}},
{"q04",{{12324u,28374u},{12870u,28451u},{11674u,29253u},{12220u,29330u}}},
{"q05",{{9210u,33400u},{9595u,33455u},{8587u,30010u},{8972u,30065u}}},
{"q06",{{12304u,8412u},{12076u,10543u},{12107u,9273u},{12047u,8141u}}},
{"q07",{{5664u,53u},{5769u,51u},{5801u,53u},{6032u,53u}}},
{"q08",{{298u,6934u},{478u,5014u},{442u,6750u},{574u,5198u}}},
{"q09",{{1222u,818u},{1150u,890u},{1142u,898u},{1038u,1002u}}},
{"q10",{{292u,300u},{1192u,303u},{2244u,406u},{3144u,210u}}},
{"q11",{{4u,1601u},{3u,1226u},{4u,1735u},{3u,1366u}}},
{"q12",{{43u,2144u},{53u,2634u},{41u,2016u},{46u,2432u}}},
{"q13",{{23u,576u},{26u,866u},{18u,654u},{24u,638u}}},
{"q14",{{70u,192u},{85u,230u},{100u,318u},{115u,344u}}},
{"q15",{{808u,536u},{802u,488u},{815u,536u},{706u,540u}}},
{"q16",{{4289u,817u},{2262u,515u},{1090u,98u},{6413u,1081u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Frag { uint depth; uint col; };
struct Item { uint key; uint val; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Frag list[8];
    int count = 0;
    for (int f = 0; f < 8; f++) {
        Frag fr;
        fr.depth = uint(a[20 + f * 5 + int(c)]);
        fr.col = uint(a[100 + f * 7 + int(c)]);
        int pos = count;
        while (pos > 0 && list[pos - 1].depth > fr.depth) {
            list[pos] = list[pos - 1];
            pos--;
        }
        list[pos] = fr;
        count++;
    }
    uint blend = 0, wdepth = 0;
    for (int i = 0; i < 8; i++) {
        blend += list[i].col * uint(i + 1);
        wdepth += list[i].depth * uint(8 - i);
    }
    o[0] = blend;
    o[1] = wdepth;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float u[4][4] = {{2.0f, 2.0f, 0.0f, 0.0f},
                      {0.0f, 4.0f, 2.0f, 0.0f},
                      {0.0f, 0.0f, 2.0f, 2.0f},
                      {0.0f, 0.0f, 0.0f, 4.0f}};
    float m[4][8];
    for (int i = 0; i < 4; i++) {
        int src = (i + int(c)) & 3;
        for (int j = 0; j < 4; j++) {
            m[i][j] = u[src][j];
            m[i][4 + j] = (j == i) ? 1.0f : 0.0f;
        }
    }
    for (int col = 0; col < 4; col++) {
        int piv = col;
        float best = m[col][col] < 0.0f ? -m[col][col] : m[col][col];
        for (int r = col + 1; r < 4; r++) {
            float av = m[r][col] < 0.0f ? -m[r][col] : m[r][col];
            if (av > best) { best = av; piv = r; }
        }
        if (piv != col) {
            for (int j = 0; j < 8; j++) {
                float t = m[col][j]; m[col][j] = m[piv][j]; m[piv][j] = t;
            }
        }
        float div = m[col][col];
        for (int j = 0; j < 8; j++) m[col][j] /= div;
        for (int r = 0; r < 4; r++) {
            if (r != col) {
                float factor = m[r][col];
                for (int j = 0; j < 8; j++) m[r][j] -= factor * m[col][j];
            }
        }
    }
    int s0 = 20000, s1 = 20000;
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            int k = i * 4 + j;
            int v = int(round(m[i][4 + j] * 16.0f));
            s0 += v * (k + 1) * (k + 3);
            s1 += v * (16 - k) * (k + 2);
        }
    }
    o[0] = uint(s0);
    o[1] = uint(s1);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    const int pairs[36][2] = {
        {0,1},{0,2},{0,3},{0,4},{0,5},{0,6},{0,7},{0,8},
        {1,2},{1,3},{1,4},{1,5},{1,6},{1,7},{1,8},
        {2,3},{2,4},{2,5},{2,6},{2,7},{2,8},
        {3,4},{3,5},{3,6},{3,7},{3,8},
        {4,5},{4,6},{4,7},{4,8},
        {5,6},{5,7},{5,8},
        {6,7},{6,8},
        {7,8}};
    uint v[9];
    for (int i = 0; i < 9; i++)
        v[i] = (uint(a[30 + i * 9 + int(c)]) * uint(a[120 + i * 5 + int(c)])) & 255u;
    for (int p = 0; p < 36; p++) {
        int x = pairs[p][0], y = pairs[p][1];
        if (v[x] > v[y]) { uint t = v[x]; v[x] = v[y]; v[y] = t; }
    }
    uint sum = 0;
    for (int i = 0; i < 9; i++) sum += v[i] * uint(i + 1);
    o[0] = v[4];
    o[1] = sum;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[12];
    for (int i = 0; i < 12; i++) v[i] = uint(a[5 + i * 11 + int(c)]);
    uint swaps = 0;
    for (int p = 0; p < 11; p++) {
        for (int i = 0; i < 11 - p; i++) {
            if (v[i] > v[i + 1]) {
                uint t = v[i]; v[i] = v[i + 1]; v[i + 1] = t;
                swaps++;
            }
        }
    }
    uint sum = 0;
    for (int i = 0; i < 12; i++) sum += v[i] * uint(i + 1);
    o[0] = sum;
    o[1] = swaps * 1000u + v[0] * 10u + v[11];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item items[10];
    for (int i = 0; i < 10; i++) {
        items[i].key = uint(a[40 + i * 13 + int(c)]);
        items[i].val = uint(i + 1) * 100u + c;
    }
    for (int i = 0; i < 10; i++) {
        int mn = i;
        for (int j = i + 1; j < 10; j++)
            if (items[j].key < items[mn].key) mn = j;
        Item t = items[i]; items[i] = items[mn]; items[mn] = t;
    }
    uint sk = 0, sv = 0;
    for (int i = 0; i < 10; i++) {
        sk += items[i].key * uint(i + 1);
        sv += items[i].val * uint(i + 1);
    }
    o[0] = sk;
    o[1] = sv;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    const int kern[5] = {1, -2, 3, -1, 2};
    int x[16];
    for (int i = 0; i < 16; i++) x[i] = int(a[i * 3 + int(c)]) % 13;
    int s0 = 10000, s1 = 0;
    for (int i = 0; i < 16; i++) {
        int y = 0;
        for (int t = 0; t < 5; t++) {
            int idx = i + t - 2;
            if (idx >= 0 && idx < 16) y += x[idx] * kern[t];
        }
        s0 += y * (i + 1);
        s1 += y * y;
    }
    o[0] = uint(s0);
    o[1] = uint(s1);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[6][6];
    for (int i = 0; i < 6; i++)
        for (int j = 0; j < 6; j++)
            m[i][j] = uint(a[(i * 6 + j) * 2 + int(c)]) % 11u;
    uint total = 0, mx = 0;
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            uint box = 0;
            for (int di = 0; di < 3; di++)
                for (int dj = 0; dj < 3; dj++)
                    box += m[i + di][j + dj];
            total += box * uint(i * 4 + j + 1);
            if (box > mx) mx = box;
        }
    }
    o[0] = total;
    o[1] = mx;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint pref[17];
    pref[0] = 0;
    for (int i = 0; i < 16; i++)
        pref[i + 1] = pref[i] + uint(a[i * 4 + int(c)]) % 6u + 1u;
    uint total = 0;
    for (int t = 0; t < 8; t++) {
        uint query = c * 8u + uint(t * 6 + 3);
        int lo = 1, hi = 16, ans = 17;
        while (lo <= hi) {
            int mid = (lo + hi) / 2;
            if (pref[mid] >= query) { ans = mid; hi = mid - 1; }
            else lo = mid + 1;
        }
        total += uint(ans) * uint(t + 1);
    }
    uint psum = 0;
    for (int i = 0; i < 17; i++) psum += pref[i];
    o[0] = total;
    o[1] = pref[16] * 100u + psum;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    const int table[16] = {3,0,7,1,9,4,12,5,14,2,11,6,15,8,13,10};
    int perm[16], inv[16];
    for (int i = 0; i < 16; i++) perm[i] = (table[i] + int(c)) & 15;
    for (int i = 0; i < 16; i++) inv[perm[i]] = i;
    uint s0 = 0, s1 = 0;
    for (int i = 0; i < 16; i++) {
        s0 += uint(inv[i]) * uint(i + 1);
        s1 += uint(perm[i]) * uint(16 - i);
    }
    o[0] = s0;
    o[1] = s1;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    const int perm[16] = {1,2,0,4,5,3,7,8,9,6,11,10,13,14,15,12};
    const int starts[4] = {0, 3, 6, 10};
    int start = starts[c];
    int cur = start, ret = 0;
    uint total = 0;
    for (int step = 1; step <= 24; step++) {
        cur = perm[cur];
        total += uint(cur) * uint(step);
        if (cur == start && ret == 0) ret = step;
    }
    o[0] = total;
    o[1] = uint(ret * 100 + cur);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint s1[8], s2[8];
    for (int i = 0; i < 8; i++) {
        s1[i] = uint(a[i * 6 + int(c) * 19]) % 5u;
        s2[i] = uint(a[50 + i * 9 + int(c) * 23]) % 5u;
    }
    int dp[9][9];
    for (int i = 0; i < 9; i++)
        for (int j = 0; j < 9; j++) dp[i][j] = 0;
    for (int i = 1; i < 9; i++) {
        for (int j = 1; j < 9; j++) {
            if (s1[i - 1] == s2[j - 1]) dp[i][j] = dp[i - 1][j - 1] + 1;
            else dp[i][j] = dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1];
        }
    }
    int sum = 0;
    for (int i = 0; i < 9; i++) sum += dp[i][8] * (i + 1);
    for (int j = 0; j < 9; j++) sum += dp[8][j] * (j + 1) * 10;
    o[0] = uint(dp[8][8]);
    o[1] = uint(sum);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int dp[11];
    for (int cap = 0; cap < 11; cap++) dp[cap] = 0;
    for (int i = 0; i < 8; i++) {
        int w = int(a[i * 8 + int(c)]) % 3 + 1;
        int v = int(a[80 + i * 5 + int(c)]) % 13 + 1;
        for (int cap = 10; cap >= w; cap--) {
            int cand = dp[cap - w] + v;
            if (cand > dp[cap]) dp[cap] = cand;
        }
    }
    int sum = 0;
    for (int cap = 0; cap < 11; cap++) sum += dp[cap] * (cap + 1);
    o[0] = uint(dp[10]);
    o[1] = uint(sum);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar cur[8][8], nxt[8][8];
    for (int i = 0; i < 8; i++)
        for (int j = 0; j < 8; j++)
            cur[i][j] = (uint(a[(i * 8 + j) * 3 + int(c)]) % 5u < 2u) ? uchar(1) : uchar(0);
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8; j++) {
            int n = 0;
            for (int di = -1; di <= 1; di++) {
                for (int dj = -1; dj <= 1; dj++) {
                    if (di == 0 && dj == 0) continue;
                    int ii = i + di, jj = j + dj;
                    if (ii >= 0 && ii < 8 && jj >= 0 && jj < 8)
                        n += int(cur[ii][jj]);
                }
            }
            nxt[i][j] = (n == 3 || (cur[i][j] != 0 && n == 2)) ? uchar(1) : uchar(0);
        }
    }
    uint pop = 0, wsum = 0;
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8; j++) {
            pop += uint(nxt[i][j]);
            wsum += uint(nxt[i][j]) * uint(i * 8 + j + 1);
        }
    }
    o[0] = pop;
    o[1] = wsum;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int L[5][5], xt[5], rhs[5], y[5];
    for (int i = 0; i < 5; i++) xt[i] = i + 2 + int(c);
    for (int i = 0; i < 5; i++) {
        for (int j = 0; j < 5; j++) {
            if (i == j) L[i][j] = 2;
            else if (j < i) L[i][j] = ((i + j + int(c)) & 1) + 1;
            else L[i][j] = 0;
        }
    }
    for (int i = 0; i < 5; i++) {
        int sum = 0;
        for (int j = 0; j < 5; j++) sum += L[i][j] * xt[j];
        rhs[i] = sum;
    }
    for (int i = 0; i < 5; i++) {
        int sum = rhs[i];
        for (int j = 0; j < i; j++) sum -= L[i][j] * y[j];
        y[i] = sum / L[i][i];
    }
    int s0 = 0, s1 = 0;
    for (int i = 0; i < 5; i++) {
        s0 += y[i] * (i + 1);
        s1 += rhs[i] * (5 - i);
    }
    o[0] = uint(s0);
    o[1] = uint(s1);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint hist[16];
    for (int i = 0; i < 16; i++) hist[i] = 0;
    uint mx = 0, mb = 0;
    for (int i = 0; i < 64; i++) {
        uint bin = ((uint(a[i]) * uint(a[i + 70 + int(c)])) >> 4) & 15u;
        hist[bin]++;
        if (hist[bin] > mx) { mx = hist[bin]; mb = bin; }
    }
    uint sum = 0;
    for (int i = 0; i < 16; i++) sum += hist[i] * uint(i + 1);
    o[0] = mx * 100u + mb;
    o[1] = sum;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint A[3][3], B[3][3], C[3][3], AB[3][3], ABC[3][3];
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            int k = i * 3 + j;
            A[i][j] = uint(a[k * 5 + int(c) * 17]) % 5u;
            B[i][j] = uint(a[40 + k * 7 + int(c) * 11]) % 5u;
            C[i][j] = uint(a[90 + k * 3 + int(c) * 29]) % 5u;
        }
    }
    for (int i = 0; i < 3; i++)
        for (int j = 0; j < 3; j++) {
            uint sum = 0;
            for (int k = 0; k < 3; k++) sum += A[i][k] * B[k][j];
            AB[i][j] = sum;
        }
    for (int i = 0; i < 3; i++)
        for (int j = 0; j < 3; j++) {
            uint sum = 0;
            for (int k = 0; k < 3; k++) sum += AB[i][k] * C[k][j];
            ABC[i][j] = sum;
        }
    uint s0 = 0, s1 = 0;
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            int k = i * 3 + j;
            s0 += ABC[i][j] * uint(k + 1);
            s1 += AB[i][j] * uint(9 - k);
        }
    }
    o[0] = s0;
    o[1] = s1;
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

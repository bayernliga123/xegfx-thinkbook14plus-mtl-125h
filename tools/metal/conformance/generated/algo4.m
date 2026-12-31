// algo4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{421477791u,888u},{2787362224u,2680u},{3969193111u,1656u},{2981506849u,2168u}}},
{"q02",{{2608860657u,233937792u},{4018147057u,250736512u},{328142577u,250680207u},{982454257u,267467407u}}},
{"q03",{{3032u,11306u},{6115u,10251u},{9252u,9202u},{12443u,8159u}}},
{"q04",{{403769859u,875374111u},{1346978363u,1818582615u},{2290186867u,2761791119u},{3233395371u,3704999623u}}},
{"q05",{{285870083u,3017u},{302844166u,3168u},{319818249u,3320u},{336792587u,3477u}}},
{"q06",{{1412567040u,17185u},{268501008u,16u},{1048832u,256u},{0u,0u}}},
{"q07",{{14032u,163680u},{11840u,111344u},{14576u,160064u},{15840u,189648u}}},
{"q08",{{723920164u,100665636u},{606545437u,100668965u},{623126294u,100671270u},{640230411u,100672551u}}},
{"q09",{{2909u,650066321u},{2409u,360011742u},{2809u,70065073u},{3209u,770010494u}}},
{"q10",{{252u,31039u},{84u,163187u},{84u,233257u},{84u,47071u}}},
{"q11",{{57961497u,4225762197u},{51024241u,275539889u},{439016267u,1548439537u},{2821405977u,3682646407u}}},
{"q12",{{53u,496u},{67u,591u},{62u,480u},{66u,575u}}},
{"q13",{{31635u,54649u},{47696u,19696u},{30767u,50023u},{42988u,15070u}}},
{"q14",{{16909059u,1300276u},{84215045u,1700243u},{84281095u,1300352u},{16843009u,1700631u}}},
{"q15",{{151587081u,84216073u},{151587081u,151586053u},{84216073u,151587081u},{151586053u,151587081u}}},
{"q16",{{5000u,85u},{5005u,75u},{5001u,70u},{5002u,80u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Pair { uint x; uint y; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint crc = 0xFFFFFFFFu;
    uint total = 0u;
    for (uint i = 0u; i < 16u; ++i) {
        uint byteVal = uint(a[c * 16u + i]);
        total += byteVal;
        crc ^= byteVal;
        for (uint bit = 0u; bit < 8u; ++bit) {
            uint mask = 0u - (crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    o[0] = crc ^ 0xFFFFFFFFu;
    o[1] = total;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint av = 1u;
    uint bv = 0u;
    for (uint i = 0u; i < 32u; ++i) {
        av = (av + uint(a[c * 32u + i])) % 65521u;
        bv = (bv + av) % 65521u;
    }
    o[0] = (bv << 16) | av;
    o[1] = (av << 16) | bv;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[16];
    for (uint i = 0u; i < 16u; ++i) arr[i] = i * i * 3u + c * 2u + 5u;
    uint target = arr[3u + c * 3u];
    uint lo = 0u;
    uint hi = 16u;
    while (lo < hi) {
        uint mid = (lo + hi) / 2u;
        if (arr[mid] < target) lo = mid + 1u; else hi = mid;
    }
    uint found = lo;
    uint target2 = arr[10u - c] + 1u;
    lo = 0u;
    hi = 16u;
    while (lo < hi) {
        uint mid = (lo + hi) / 2u;
        if (arr[mid] < target2) lo = mid + 1u; else hi = mid;
    }
    o[0] = found * 1000u + target;
    o[1] = lo * 1000u + target2;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; ++i) v[i] = uint(a[c * 8u + i]);
    for (uint phase = 0u; phase < 11u; ++phase) {
        uint root = 0u;
        uint heapEnd = 8u;
        if (phase < 4u) {
            root = 3u - phase;
        } else {
            uint heapSize = 12u - phase;
            uint tmp = v[0];
            v[0] = v[heapSize - 1u];
            v[heapSize - 1u] = tmp;
            root = 0u;
            heapEnd = heapSize - 1u;
        }
        uint r = root;
        while (true) {
            uint child = 2u * r + 1u;
            if (child >= heapEnd) break;
            if (child + 1u < heapEnd && v[child] < v[child + 1u]) ++child;
            if (v[r] >= v[child]) break;
            uint tmp = v[r];
            v[r] = v[child];
            v[child] = tmp;
            r = child;
        }
    }
    o[0] = v[0] | (v[1] << 8) | (v[2] << 16) | (v[3] << 24);
    o[1] = v[4] | (v[5] << 8) | (v[6] << 16) | (v[7] << 24);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint leftRun[6];
    uint rightRun[6];
    uint merged[12];
    for (uint i = 0u; i < 6u; ++i) {
        leftRun[i] = i * 10u + c * 3u + (uint(a[i]) % 5u);
        rightRun[i] = i * 10u + 5u + c + (uint(a[20u + i]) & 3u);
    }
    uint li = 0u;
    uint ri = 0u;
    for (uint i = 0u; i < 12u; ++i) {
        if (ri >= 6u || (li < 6u && leftRun[li] <= rightRun[ri])) {
            merged[i] = leftRun[li];
            ++li;
        } else {
            merged[i] = rightRun[ri];
            ++ri;
        }
    }
    uint weighted = 0u;
    for (uint i = 0u; i < 12u; ++i) weighted += merged[i] * (i + 1u);
    o[0] = merged[0] | (merged[1] << 8) | (merged[2] << 16) | (merged[3] << 24);
    o[1] = weighted;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint pat[12] = {1u, 2u, 3u, 1u, 2u, 3u, 1u, 2u, 1u, 2u, 3u, 1u};
    uint pi[12];
    pat[0] += c;
    pi[0] = 0u;
    for (uint i = 1u; i < 12u; ++i) {
        uint j = pi[i - 1u];
        while (j > 0u && pat[i] != pat[j]) j = pi[j - 1u];
        if (pat[i] == pat[j]) ++j;
        pi[i] = j;
    }
    uint packedLo = 0u;
    uint packedHi = 0u;
    for (uint i = 0u; i < 8u; ++i) packedLo |= pi[i] << (4u * i);
    for (uint i = 8u; i < 12u; ++i) packedHi |= pi[i] << (4u * (i - 8u));
    o[0] = packedLo;
    o[1] = packedHi;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ma[16];
    uint mb[16];
    uint mc[16];
    for (uint i = 0u; i < 16u; ++i) {
        ma[i] = uint(a[c * 13u + i]) & 15u;
        mb[i] = uint(a[64u + c * 11u + i]) & 7u;
    }
    for (uint i = 0u; i < 4u; ++i) {
        for (uint j = 0u; j < 4u; ++j) {
            uint acc = 0u;
            for (uint k = 0u; k < 4u; ++k) acc += ma[i * 4u + k] * mb[k * 4u + j];
            mc[i * 4u + j] = acc;
        }
    }
    uint w1 = 0u;
    uint w2 = 0u;
    for (uint i = 0u; i < 16u; ++i) {
        w1 += mc[i] * (i + 1u);
        w2 += mc[i] * (i + 1u) * (i + 1u);
    }
    o[0] = w1;
    o[1] = w2;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint runVal[16];
    uint runCnt[16];
    uint nruns = 0u;
    for (uint i = 0u; i < 48u; ++i) {
        uint val = uint(a[c * 48u + i]) >> 6;
        if (nruns == 0u || runVal[nruns - 1u] != val) {
            runVal[nruns] = val;
            runCnt[nruns] = 1u;
            ++nruns;
        } else {
            runCnt[nruns - 1u] += 1u;
        }
    }
    uint packedLo = 0u;
    uint packedHi = 0u;
    for (uint i = 0u; i < 4u; ++i) {
        if (i < nruns) packedLo |= (runVal[i] | (runCnt[i] << 2)) << (8u * i);
    }
    for (uint i = 4u; i < 7u; ++i) {
        if (i < nruns) packedHi |= (runVal[i] | (runCnt[i] << 2)) << (8u * (i - 4u));
    }
    packedHi |= nruns << 24;
    o[0] = packedLo;
    o[1] = packedHi;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[10u + c * 10u] * 12345u + uint(a[100u + c]);
    uint digitSum = 0u;
    uint digits = 0u;
    uint rev = 0u;
    while (x > 0u) {
        uint digit = x % 10u;
        digitSum += digit;
        ++digits;
        rev = rev * 10u + digit;
        x /= 10u;
    }
    o[0] = digitSum * 100u + digits;
    o[1] = rev;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x0 = (uint(a[10u + c * 10u]) + 20u) * 84u;
    uint y0 = (uint(a[50u + c * 10u]) + 20u) * 84u;
    uint x = x0;
    uint y = y0;
    while (y != 0u) {
        uint t = x % y;
        x = y;
        y = t;
    }
    o[0] = x;
    o[1] = (x0 / x) * 1000u + (y0 / x);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint state = (b[c * 11u] << 16) ^ uint(a[c]);
    uint acc = 0u;
    for (uint i = 0u; i < 10u; ++i) {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        acc ^= state;
    }
    o[0] = state;
    o[1] = acc;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint table[16];
    for (uint i = 0u; i < 16u; ++i) {
        uint val = i;
        uint cnt = 0u;
        while (val != 0u) {
            cnt += val & 1u;
            val >>= 1;
        }
        table[i] = cnt;
    }
    uint total = 0u;
    uint weighted = 0u;
    for (uint i = 0u; i < 16u; ++i) {
        uint byteVal = uint(a[c * 16u + i]);
        uint pc = table[byteVal & 15u] + table[byteVal >> 4];
        total += pc;
        weighted += pc * (i + 1u);
    }
    o[0] = total;
    o[1] = weighted;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p;
    p.x = uint(a[30u + c * 17u]);
    p.y = uint(a[90u + c * 17u]);
    uint code = 0u;
    for (uint i = 0u; i < 8u; ++i) {
        code |= ((p.x >> i) & 1u) << (2u * i);
        code |= ((p.y >> i) & 1u) << (2u * i + 1u);
    }
    o[0] = code;
    o[1] = (p.x << 8) | p.y;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint pos = 0u;
    for (uint i = 0u; i < 6u; ++i) {
        uint val = uint(a[c * 6u + i]) & 7u;
        uint cnt = (uint(a[50u + c * 6u + i]) & 3u) + 1u;
        for (uint j = 0u; j < cnt; ++j) {
            s[pos] = uchar(val);
            ++pos;
        }
    }
    uint weighted = 0u;
    for (uint i = 0u; i < pos; ++i) weighted += uint(s[i]) * (i + 1u);
    o[0] = uint(s[0]) | (uint(s[1]) << 8) | (uint(s[2]) << 16) | (uint(s[3]) << 24);
    o[1] = weighted + pos * 100000u;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint hist[8];
    for (uint i = 0u; i < 8u; ++i) hist[i] = 0u;
    for (uint i = 0u; i < 64u; ++i) hist[uint(a[c * 64u + i]) >> 5] += 1u;
    o[0] = hist[0] | (hist[1] << 8) | (hist[2] << 16) | (hist[3] << 24);
    o[1] = hist[4] | (hist[5] << 8) | (hist[6] << 16) | (hist[7] << 24);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint curStart = 0u;
    uint curLen = 1u;
    uint bestStart = 0u;
    uint bestLen = 1u;
    uint prev = uint(a[c * 13u]) & 31u;
    for (uint i = 1u; i < 32u; ++i) {
        uint val = uint(a[c * 13u + i]) & 31u;
        if (val > prev) {
            ++curLen;
        } else {
            curStart = i;
            curLen = 1u;
        }
        if (curLen > bestLen) {
            bestLen = curLen;
            bestStart = curStart;
        }
        prev = val;
    }
    uint total = 0u;
    for (uint i = 0u; i < bestLen; ++i) total += uint(a[c * 13u + bestStart + i]) & 31u;
    o[0] = bestLen * 1000u + bestStart;
    o[1] = total;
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

// mybbuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{708599u,129980u},{708608u,138220u},{608730u,323828u},{608350u,330019u}}},
{"q02",{{307948u,336233u},{407866u,167396u},{408193u,169930u},{8220u,124613u}}},
{"q03",{{608431u,309641u},{808319u,215442u},{408436u,169390u},{608448u,330423u}}},
{"q04",{{408441u,301190u},{208002u,209234u},{208764u,217892u},{508316u,113913u}}},
{"q05",{{108071u,181764u},{508093u,240342u},{108146u,193649u},{308154u,357607u}}},
{"q06",{{508634u,234663u},{408688u,164576u},{408756u,171160u},{208741u,279297u}}},
{"q07",{{408323u,155389u},{808270u,214008u},{8362u,118300u},{608335u,330100u}}},
{"q08",{{308377u,335001u},{308462u,342228u},{208409u,273076u},{508383u,254016u}}},
{"q09",{{1008429u,105798u},{108387u,188177u},{208389u,272242u},{908402u,306430u}}},
{"q10",{{208704u,259160u},{408673u,163857u},{9154u,118106u},{208796u,279504u}}},
{"q11",{{308373u,121622u},{508223u,311708u},{108266u,208429u},{408252u,233626u}}},
{"q12",{{508231u,185602u},{8306u,110023u},{108461u,236324u},{408427u,345853u}}},
{"q13",{{608378u,310392u},{208384u,264387u},{808453u,222618u},{708436u,152101u}}},
{"q14",{{208241u,257697u},{308253u,341735u},{208376u,271199u},{508343u,252658u}}},
{"q15",{{808372u,208594u},{808433u,215587u},{808455u,222467u},{8358u,125508u}}},
{"q16",{{208782u,257962u},{908799u,293195u},{108990u,194092u},{1408789u,180235u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { half h[8]; short t[8]; short tag; };
struct S02 { half h[5]; short t[7]; short tag; };
struct S03 { half h[12]; short t[6]; short tag; };
struct In04 { half h[6]; short t[6]; };
struct S04 { In04 inr; half g[4]; short code[5]; };
struct S05 { half h[9]; short t[9]; short tag; };
struct S06 { half h[7]; short t[11]; short tag; };
struct S07 { half h[10]; short t[5]; short tag; };
struct S08 { half h[6]; short t[12]; short tag; };
struct S09 { half h[11]; short t[8]; short tag; };
struct S10 { half h[8]; short t[10]; short tag; };
struct S11 { half h[9]; half g[5]; short t[7]; };
struct S12 { short t[10]; short u[6]; half h[7]; };
struct S13 { half h[9]; short t[6]; short tag; };
struct S14 { half h[8]; short t[9]; short tag; };
struct S15 { half h[10]; short t[10]; short tag; };
struct S16 { half h[16]; short t[13]; short tag; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S01 st;
    st.tag = short(int(b[(c + 1u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 8u; i++) {
        st.h[i] = half(int(a[(i * 5u + 3u + c * 17u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 8u; i++) {
        st.t[i] = short(int(a[(i * 7u + 11u + c * 29u) & 255u]) - 128 + int(b[(i * 3u + c + 1u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[1u & 63u] & 7u) + uint(int(st.tag) + 64)) % 8u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 10u; step++) {
        idx = (idx + uint(int(st.t[idx % 8u]) + 4096)) % 8u;
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 8u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.5);
        sacc += int(st.t[j]) + int(st.h[idx] * half(2));
        st.h[j % 8u] = st.h[j % 8u] * half(0.5) + half(0.25);
        st.t[idx % 8u] = short(int(st.t[idx % 8u]) + int(st.h[idx] * half(2)));
        idx = (j + uint(int(st.t[j]) + 4096)) % 8u;
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 8u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 8u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S02 st;
    st.tag = short(int(b[(c + 2u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 5u; i++) {
        st.h[i] = half(int(a[(i * 9u + 1u + c * 13u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 7u; i++) {
        st.t[i] = short(int(a[(i * 11u + 5u + c * 31u) & 255u]) - 128 + int(b[(i * 3u + c + 2u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[2u & 63u] & 7u) + uint(int(st.tag) + 64)) % 5u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 12u; step++) {
        idx = (uint(int(st.h[idx] * half(2)) + 64) + step) % 5u;
        uint j = (uint(int(st.t[idx % 7u]) + 4096) + idx) % 7u;
        acc += st.h[idx] * half(0.5) - half(int(st.t[j]) & 7) * half(0.25);
        sacc += int(st.t[j]) * 2 - int(st.h[idx] * half(2));
        st.t[j] = short(int(st.t[j]) - int(st.h[idx] * half(4)));
        st.h[idx] = st.h[idx] * half(0.5) - half(0.5);
        idx = (idx + uint(int(st.t[j]) + 4096)) % 5u;
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 5u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 7u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S03 st;
    st.tag = short(int(b[(c + 3u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 12u; i++) {
        st.h[i] = half(int(a[(i * 3u + 19u + c * 7u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 6u; i++) {
        st.t[i] = short(int(a[(i * 13u + 2u + c * 41u) & 255u]) - 128 + int(b[(i * 3u + c + 3u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[3u & 63u] & 7u) + uint(int(st.tag) + 64)) % 12u;
    half acc = half(0);
    int sacc = 0;

    uint j = (c + 1u) % 6u;
    for (uint step = 0u; step < 11u; step++) {
        j = (j + uint(int(st.h[idx] * half(2)) + 64)) % 6u;
        idx = (idx + 12u - 1u - (uint(int(st.t[j]) + 4096) % 12u)) % 12u;
        acc += st.h[idx] * half(0.25) + half((int(st.t[j]) >> 2) & 15) * half(0.25);
        sacc += int(st.t[j]) - int(st.h[idx] * half(2)) * 3;
        st.h[(idx + j) % 12u] = st.h[(idx + j) % 12u] * half(0.5) + st.h[idx] * half(0.25);
        st.t[(j + idx) % 6u] = short(int(st.t[(j + idx) % 6u]) + int(st.h[idx] * half(2)));
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 12u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 6u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S04 st;
    for (uint i = 0u; i < 6u; i++) {
        st.inr.h[i] = half(int(a[(i * 7u + 4u + c * 19u) & 255u] & 31u) - 16) * half(0.5);
        st.inr.t[i] = short(int(a[(i * 13u + 9u + c * 23u) & 255u]) - 128 + int(b[(i + c) & 63u] % 71u));
    }
    for (uint i = 0u; i < 4u; i++) { st.g[i] = half(int(a[(i * 17u + 2u + c * 5u) & 255u] & 15u) - 8) * half(0.25); }
    for (uint i = 0u; i < 5u; i++) { st.code[i] = short(int(b[(i * 4u + c + 4u) & 63u] % 401u) - 200); }
    uint idx = (c + uint(int(st.code[0]) + 4096)) % 6u;
    half acc = half(0);
    int sacc = 0;
    for (uint step = 0u; step < 12u; step++) {
        idx = (idx + uint(int(st.inr.t[idx]) + 4096)) % 6u;
        uint j = uint(int(st.inr.h[idx] * half(2)) + 64) % 4u;
        uint k = (uint(int(st.g[j] * half(4)) + 64) + idx) % 5u;
        acc += st.inr.h[idx] * half(0.25) + st.g[j] + half(int(st.code[k]) & 15) * half(0.25);
        sacc += int(st.inr.t[idx]) + int(st.code[k]);
        st.g[j] = st.g[j] * half(0.5) + st.inr.h[idx] * half(0.25);
        st.code[k] = short(int(st.code[k]) + int(st.inr.h[idx] * half(2)));
        idx = (uint(int(st.g[j] * half(4)) + 64) + k) % 6u;
    }
    half hsum = half(0);
    int tsum = 0;
    for (uint i = 0u; i < 6u; i++) { hsum += st.inr.h[i] * half(0.25); tsum += int(st.inr.t[i]); }
    for (uint i = 0u; i < 4u; i++) { hsum += st.g[i]; }
    for (uint i = 0u; i < 5u; i++) { tsum += int(st.code[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 7u + c) & 255u]) * 1000u + uint(s[1]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S05 st;
    st.tag = short(int(b[(c + 5u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 9u; i++) {
        st.h[i] = half(int(a[(i * 11u + 6u + c * 23u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 9u; i++) {
        st.t[i] = short(int(a[(i * 5u + 17u + c * 37u) & 255u]) - 128 + int(b[(i * 3u + c + 5u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[5u & 63u] & 7u) + uint(int(st.tag) + 64)) % 9u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 10u; step++) {
        idx = (uint(int(st.h[idx] * half(2)) + 64) + step) % 9u;
        uint j = (uint(int(st.t[idx % 9u]) + 4096) + idx) % 9u;
        acc += st.h[idx] * half(0.5) - half(int(st.t[j]) & 7) * half(0.25);
        sacc += int(st.t[j]) * 2 - int(st.h[idx] * half(2));
        st.t[j] = short(int(st.t[j]) - int(st.h[idx] * half(4)));
        st.h[idx] = st.h[idx] * half(0.5) - half(0.5);
        idx = (idx + uint(int(st.t[j]) + 4096)) % 9u;
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 9u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 9u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S06 st;
    st.tag = short(int(b[(c + 6u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 7u; i++) {
        st.h[i] = half(int(a[(i * 13u + 8u + c * 29u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 11u; i++) {
        st.t[i] = short(int(a[(i * 17u + 3u + c * 43u) & 255u]) - 128 + int(b[(i * 3u + c + 6u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[6u & 63u] & 7u) + uint(int(st.tag) + 64)) % 7u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 13u; step++) {
        idx = (idx + uint(int(st.t[idx % 11u]) + 4096)) % 7u;
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 11u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.5);
        sacc += int(st.t[j]) + int(st.h[idx] * half(2));
        st.h[j % 7u] = st.h[j % 7u] * half(0.5) + half(0.25);
        st.t[idx % 11u] = short(int(st.t[idx % 11u]) + int(st.h[idx] * half(2)));
        idx = (j + uint(int(st.t[j]) + 4096)) % 7u;
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 7u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 11u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S07 st;
    st.tag = short(int(b[(c + 7u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 10u; i++) {
        st.h[i] = half(int(a[(i * 7u + 14u + c * 11u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 5u; i++) {
        st.t[i] = short(int(a[(i * 19u + 7u + c * 47u) & 255u]) - 128 + int(b[(i * 3u + c + 7u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[7u & 63u] & 7u) + uint(int(st.tag) + 64)) % 10u;
    half acc = half(0);
    int sacc = 0;

    uint j = (c + 1u) % 5u;
    for (uint step = 0u; step < 12u; step++) {
        j = (j + uint(int(st.h[idx] * half(2)) + 64)) % 5u;
        idx = (idx + 10u - 1u - (uint(int(st.t[j]) + 4096) % 10u)) % 10u;
        acc += st.h[idx] * half(0.25) + half((int(st.t[j]) >> 2) & 15) * half(0.25);
        sacc += int(st.t[j]) - int(st.h[idx] * half(2)) * 3;
        st.h[(idx + j) % 10u] = st.h[(idx + j) % 10u] * half(0.5) + st.h[idx] * half(0.25);
        st.t[(j + idx) % 5u] = short(int(st.t[(j + idx) % 5u]) + int(st.h[idx] * half(2)));
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 10u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 5u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S08 st;
    st.tag = short(int(b[(c + 8u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 6u; i++) {
        st.h[i] = half(int(a[(i * 17u + 2u + c * 31u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 12u; i++) {
        st.t[i] = short(int(a[(i * 3u + 21u + c * 53u) & 255u]) - 128 + int(b[(i * 3u + c + 8u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[8u & 63u] & 7u) + uint(int(st.tag) + 64)) % 6u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 11u; step++) {
        if (st.h[idx] > half(0)) {
            idx = (idx + uint(int(st.t[idx % 12u]) + 4096)) % 6u;
        } else {
            idx = (uint(int(st.h[idx] * half(-2)) + 64) + c) % 6u;
        }
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 12u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.25);
        sacc += int(st.t[j]) + int(st.h[idx] * half(2)) * 5;
        st.t[j] = short(int(st.t[j]) + int(st.h[idx] * half(2)));
        st.h[idx] = st.h[idx] * half(0.5) + half(0.75);
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 6u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 12u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S09 st;
    st.tag = short(int(b[(c + 9u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 11u; i++) {
        st.h[i] = half(int(a[(i * 19u + 10u + c * 37u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 8u; i++) {
        st.t[i] = short(int(a[(i * 23u + 4u + c * 59u) & 255u]) - 128 + int(b[(i * 3u + c + 9u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[9u & 63u] & 7u) + uint(int(st.tag) + 64)) % 11u;
    half acc = half(0);
    int sacc = 0;

    uint j = (c + 1u) % 8u;
    for (uint step = 0u; step < 10u; step++) {
        j = (j + uint(int(st.h[idx] * half(2)) + 64)) % 8u;
        idx = (idx + 11u - 1u - (uint(int(st.t[j]) + 4096) % 11u)) % 11u;
        acc += st.h[idx] * half(0.25) + half((int(st.t[j]) >> 2) & 15) * half(0.25);
        sacc += int(st.t[j]) - int(st.h[idx] * half(2)) * 3;
        st.h[(idx + j) % 11u] = st.h[(idx + j) % 11u] * half(0.5) + st.h[idx] * half(0.25);
        st.t[(j + idx) % 8u] = short(int(st.t[(j + idx) % 8u]) + int(st.h[idx] * half(2)));
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 11u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 8u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S10 st;
    st.tag = short(int(b[(c + 10u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 8u; i++) {
        st.h[i] = half(int(a[(i * 23u + 12u + c * 41u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 10u; i++) {
        st.t[i] = short(int(a[(i * 29u + 6u + c * 61u) & 255u]) - 128 + int(b[(i * 3u + c + 10u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[10u & 63u] & 7u) + uint(int(st.tag) + 64)) % 8u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 14u; step++) {
        idx = (idx + uint(int(st.t[idx % 10u]) + 4096)) % 8u;
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 10u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.5);
        sacc += int(st.t[j]) + int(st.h[idx] * half(2));
        st.h[j % 8u] = st.h[j % 8u] * half(0.5) + half(0.25);
        st.t[idx % 10u] = short(int(st.t[idx % 10u]) + int(st.h[idx] * half(2)));
        idx = (j + uint(int(st.t[j]) + 4096)) % 8u;
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 8u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 10u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S11 st;
    for (uint i = 0u; i < 9u; i++) { st.h[i] = half(int(a[(i * 9u + 7u + c * 27u) & 255u] & 31u) - 16) * half(0.5); }
    for (uint i = 0u; i < 5u; i++) { st.g[i] = half(int(a[(i * 21u + 3u + c * 9u) & 255u] & 31u) - 16) * half(0.25); }
    for (uint i = 0u; i < 7u; i++) { st.t[i] = short(int(b[(i * 5u + c + 11u) & 63u] % 601u) - 300); }
    uint idx = (c * 3u + 1u) % 9u;
    half acc = half(0);
    int sacc = 0;
    for (uint step = 0u; step < 13u; step++) {
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 5u;
        uint k = (uint(int(st.g[j] * half(4)) + 64) + idx) % 7u;
        acc += st.h[idx] * half(0.25) + st.g[j] * half(0.5) + half(int(st.t[k]) & 7) * half(0.5);
        sacc += int(st.t[k]) + int(st.g[j] * half(4));
        st.g[j] = st.g[j] * half(0.5) + half(0.25);
        st.t[k] = short(int(st.t[k]) - int(st.h[idx] * half(2)));
        idx = (uint(int(st.t[k]) + 4096) + j) % 9u;
    }
    half hsum = half(0);
    int tsum = 0;
    for (uint i = 0u; i < 9u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 5u; i++) { hsum += st.g[i]; }
    for (uint i = 0u; i < 7u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 13u + c) & 255u]) * 1000u + uint(s[2]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S12 st;
    for (uint i = 0u; i < 10u; i++) { st.t[i] = short(int(a[(i * 11u + 15u + c * 33u) & 255u]) - 128); }
    for (uint i = 0u; i < 6u; i++) { st.u[i] = short(int(b[(i * 7u + c + 12u) & 63u] % 801u) - 400); }
    for (uint i = 0u; i < 7u; i++) { st.h[i] = half(int(a[(i * 15u + 1u + c * 21u) & 255u] & 63u) - 32) * half(0.25); }
    uint idx = (c + 2u) % 7u;
    half acc = half(0);
    int sacc = 0;
    for (uint step = 0u; step < 12u; step++) {
        uint j = uint(int(st.h[idx] * half(4)) + 128) % 10u;
        uint k = (uint(int(st.t[j]) + 4096) + idx) % 6u;
        acc += st.h[idx] * half(0.5) + half(int(st.u[k]) & 15) * half(0.25);
        sacc += int(st.t[j]) + int(st.u[k]);
        st.u[k] = short(int(st.u[k]) + int(st.h[idx] * half(4)));
        st.h[idx] = st.h[idx] * half(0.5) + half(0.25);
        idx = (uint(int(st.u[k]) + 4096) + j) % 7u;
    }
    half hsum = half(0);
    int tsum = 0;
    for (uint i = 0u; i < 7u; i++) { hsum += st.h[i]; }
    for (uint i = 0u; i < 10u; i++) { tsum += int(st.t[i]); }
    for (uint i = 0u; i < 6u; i++) { tsum += int(st.u[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 17u + c) & 255u]) * 1000u + uint(s[3]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S13 st;
    st.tag = short(int(b[(c + 13u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 9u; i++) {
        st.h[i] = half(int(a[(i * 29u + 18u + c * 43u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 6u; i++) {
        st.t[i] = short(int(a[(i * 31u + 9u + c * 67u) & 255u]) - 128 + int(b[(i * 3u + c + 13u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[13u & 63u] & 7u) + uint(int(st.tag) + 64)) % 9u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 12u; step++) {
        if (st.h[idx] > half(0)) {
            idx = (idx + uint(int(st.t[idx % 6u]) + 4096)) % 9u;
        } else {
            idx = (uint(int(st.h[idx] * half(-2)) + 64) + c) % 9u;
        }
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 6u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.25);
        sacc += int(st.t[j]) + int(st.h[idx] * half(2)) * 5;
        st.t[j] = short(int(st.t[j]) + int(st.h[idx] * half(2)));
        st.h[idx] = st.h[idx] * half(0.5) + half(0.75);
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 9u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 6u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S14 st;
    st.tag = short(int(b[(c + 14u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 8u; i++) {
        st.h[i] = half(int(a[(i * 31u + 20u + c * 47u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 9u; i++) {
        st.t[i] = short(int(a[(i * 37u + 13u + c * 71u) & 255u]) - 128 + int(b[(i * 3u + c + 14u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[14u & 63u] & 7u) + uint(int(st.tag) + 64)) % 8u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 11u; step++) {
        half hv = clamp(st.h[idx], half(-4), half(4));
        idx = (uint(int(hv * half(2)) + 64) + uint(int(st.t[idx % 9u]) + 4096)) % 8u;
        uint j = uint(int(max(st.h[idx], half(-2)) * half(2)) + 64) % 9u;
        acc += min(st.h[idx], half(3)) * half(0.5) + half(int(st.t[j]) & 7) * half(0.5);
        sacc += int(st.t[j]) + int(hv * half(2));
        st.h[j % 8u] = clamp(st.h[j % 8u] * half(0.5) + half(1), half(-6), half(6));
        st.t[idx % 9u] = short(int(st.t[idx % 9u]) - int(hv * half(2)));
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 8u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 9u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S15 st;
    st.tag = short(int(b[(c + 15u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 10u; i++) {
        st.h[i] = half(int(a[(i * 37u + 22u + c * 53u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 10u; i++) {
        st.t[i] = short(int(a[(i * 41u + 15u + c * 73u) & 255u]) - 128 + int(b[(i * 3u + c + 15u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[15u & 63u] & 7u) + uint(int(st.tag) + 64)) % 10u;
    half acc = half(0);
    int sacc = 0;

    uint step = 0u;
    while (step < 16u) {
        idx = (idx + uint(int(st.t[idx % 10u]) + 4096) + step) % 10u;
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 10u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.25);
        sacc += int(st.t[j]) - int(st.h[idx] * half(2));
        st.h[idx] = st.h[idx] * half(0.5) - half(0.25);
        st.t[j] = short(int(st.t[j]) + int(st.h[idx] * half(4)));
        step += 1u;
        if (step > 3u && st.h[idx] == half(0) && (int(st.t[j]) & 3) == 0) { break; }
    }
    sacc += int(step) * 17;

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 10u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 10u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S16 st;
    st.tag = short(int(b[(c + 16u) & 63u] % 61u) - 30);
    for (uint i = 0u; i < 16u; i++) {
        st.h[i] = half(int(a[(i * 41u + 24u + c * 59u) & 255u] & 31u) - 16) * half(0.5);
    }
    for (uint i = 0u; i < 13u; i++) {
        st.t[i] = short(int(a[(i * 43u + 17u + c * 79u) & 255u]) - 128 + int(b[(i * 3u + c + 16u) & 63u] % 89u));
    }
    uint idx = (c * 2u + uint(b[16u & 63u] & 7u) + uint(int(st.tag) + 64)) % 16u;
    half acc = half(0);
    int sacc = 0;

    for (uint step = 0u; step < 18u; step++) {
        idx = (idx + uint(int(st.t[idx % 13u]) + 4096)) % 16u;
        uint j = uint(int(st.h[idx] * half(2)) + 64) % 13u;
        acc += st.h[idx] * half(0.25) + half(int(st.t[j]) & 15) * half(0.5);
        sacc += int(st.t[j]) + int(st.h[idx] * half(2));
        st.h[j % 16u] = st.h[j % 16u] * half(0.5) + half(0.25);
        st.t[idx % 13u] = short(int(st.t[idx % 13u]) + int(st.h[idx] * half(2)));
        idx = (j + uint(int(st.t[j]) + 4096)) % 16u;
    }

    half hsum = half(0);
    int tsum = int(st.tag);
    for (uint i = 0u; i < 16u; i++) { hsum += st.h[i] * half(0.25); }
    for (uint i = 0u; i < 13u; i++) { tsum += int(st.t[i]); }
    o[0] = uint(int(acc * half(8)) + int(hsum * half(8)) + 8192) + idx * 100000u;
    o[1] = uint(sacc + tsum + 100000) + uint(a[(idx * 11u + c) & 255u]) * 1000u + uint(s[0]);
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

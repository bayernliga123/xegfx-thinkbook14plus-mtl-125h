// ml: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10041005u,10111018u},{10071026u,10141047u},{10070990u,10130986u},{10521009u,10651028u}}},
{"q02",{{10331023u,223233u},{9401110u,310140u},{9960981u,181196u},{10190971u,171219u}}},
{"q03",{{101082103u,20088u},{100103082u,20334u},{99115088u,19995u},{89109112u,19665u}}},
{"q04",{{94106101u,9530u},{94106095u,9753u},{94094089u,9925u},{94094082u,10046u}}},
{"q05",{{19050u,26630u},{19570u,24402u},{20346u,23198u},{21378u,23018u}}},
{"q06",{{95102095u,101092125u},{99117100u,95095102u},{108074110u,98107088u},{95100098u,110101092u}}},
{"q07",{{1095u,1008u},{1100u,992u},{1116u,994u},{1116u,1014u}}},
{"q08",{{518500u,10090u},{488488u,9904u},{506502u,10036u},{506476u,9958u}}},
{"q09",{{45494u,49806u},{45034u,48066u},{45086u,45814u},{41298u,47402u}}},
{"q10",{{1572u,1236108u},{1476u,1253836u},{915u,932697u},{1163u,950409u}}},
{"q11",{{256272u,8336u},{240272u,8696u},{256272u,8288u},{240272u,9032u}}},
{"q12",{{306u,240u},{298u,236u},{322u,242u},{282u,240u}}},
{"q13",{{4104u,706u},{8196u,805u},{8194u,804u},{16385u,903u}}},
{"q14",{{250229u,504u},{236215u,403u},{243222u,403u},{250229u,403u}}},
{"q15",{{3596u,37126u},{3609u,36546u},{3601u,35709u},{3568u,34595u}}},
{"q16",{{12408u,32230u},{14536u,33245u},{16544u,34261u},{18296u,33276u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Pair { int v; uint idx; };
constant int LW[32] = {2,-1,1,0, -1,2,0,1, 1,1,-1,0, 0,-1,1,1, -2,1,0,1, 1,-2,1,0, 3,-2,1,-1, -2,3,-1,1};
constant int LB[8] = {1,-1,4,3,0,1,0,-1};
constant int GW[24] = {2,-1,1,0, -1,2,0,1, 1,2,-1,0, 2,-1,0,-1, 3,-2,1,-1, -2,3,-1,1};
constant int GB[6] = {0,1,1,0,0,-1};

// LSTM step, 2 units, 3 steps, fixed-point gates (input, forget, output, cell candidate)
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int h[2] = {0, 0};
    int cell[2] = {0, 0};
    for (uint t = 0u; t < 3u; t++) {
        int x[2];
        x[0] = int(uint(a[16u + t * 8u + c]) % 12u) - 6;
        x[1] = int(uint(a[40u + t * 8u + c]) % 10u) - 5;
        int gate[4][2] = {{0,0},{0,0},{0,0},{0,0}};
        int cand[2] = {0, 0};
        for (uint g = 0u; g < 4u; g++) {
            for (uint u = 0u; u < 2u; u++) {
                uint base = (g * 2u + u) * 4u;
                int pre = LB[g * 2u + u] + LW[base] * x[0] + LW[base + 1u] * x[1]
                        + (LW[base + 2u] * h[0] + LW[base + 3u] * h[1]) / 8;
                if (g < 3u) gate[g][u] = clamp(128 + pre * 8, 0, 255);
                else cand[u] = clamp(pre * 8, -120, 120);
            }
        }
        for (uint u = 0u; u < 2u; u++) {
            cell[u] = gate[1][u] * cell[u] / 256 + gate[0][u] * cand[u] / 256;
            h[u] = gate[2][u] * clamp(cell[u], -127, 127) / 256;
        }
    }
    o[0] = uint(h[0] + 1000) + uint(h[1] + 1000) * 10000u;
    o[1] = uint(cell[0] + 1000) + uint(cell[1] + 1000) * 10000u;
}

// GRU step, 2 units, 3 steps, fixed-point update/reset/candidate gates
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int h[2] = {0, 0};
    for (uint t = 0u; t < 3u; t++) {
        int x[2];
        x[0] = int(uint(a[24u + t * 8u + c]) % 12u) - 6;
        x[1] = int(uint(a[48u + t * 8u + c]) % 9u) - 4;
        int gate[2][2] = {{0,0},{0,0}};
        for (uint g = 0u; g < 2u; g++) {
            for (uint u = 0u; u < 2u; u++) {
                uint base = (g * 2u + u) * 4u;
                int pre = GB[g * 2u + u] + GW[base] * x[0] + GW[base + 1u] * x[1]
                        + (GW[base + 2u] * h[0] + GW[base + 3u] * h[1]) / 16;
                gate[g][u] = clamp(128 + pre * 8, 0, 255);
            }
        }
        int rh[2];
        rh[0] = gate[1][0] * h[0] / 256;
        rh[1] = gate[1][1] * h[1] / 256;
        int cand[2] = {0, 0};
        for (uint u = 0u; u < 2u; u++) {
            uint base = (4u + u) * 4u;
            int pre = GB[4u + u] + GW[base] * x[0] + GW[base + 1u] * x[1]
                    + (GW[base + 2u] * rh[0] + GW[base + 3u] * rh[1]) / 16;
            cand[u] = clamp(pre * 8, -120, 120);
        }
        for (uint u = 0u; u < 2u; u++) {
            int z = gate[0][u];
            h[u] = ((256 - z) * h[u] + z * cand[u]) / 256;
        }
    }
    o[0] = uint(h[0] + 1000) + uint(h[1] + 1000) * 10000u;
    o[1] = uint(h[0] + 200) * 1000u + uint(h[1] + 200);
}

// Matrix multiply 6x5 by 5x3, block size 4, trailing rows/columns
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int cm[18] = {0};
    for (uint bi = 0u; bi < 6u; bi += 4u) {
        for (uint bj = 0u; bj < 3u; bj += 4u) {
            for (uint bk = 0u; bk < 5u; bk += 4u) {
                for (uint i = bi; i < min(bi + 4u, 6u); i++) {
                    for (uint j = bj; j < min(bj + 4u, 3u); j++) {
                        for (uint k = bk; k < min(bk + 4u, 5u); k++) {
                            int av = int(b[i * 5u + k] % 7u) - 3;
                            int bv = int(uint(a[10u + c + k * 3u + j]) % 9u) - 4;
                            cm[i * 3u + j] += av * bv;
                        }
                    }
                }
            }
        }
    }
    int wsum = 0;
    for (uint i = 0u; i < 18u; i++) wsum += cm[i] * int(i + 1u);
    o[0] = uint(cm[0] + 100) + uint(cm[8] + 100) * 1000u + uint(cm[17] + 100) * 1000000u;
    o[1] = uint(wsum + 20000);
}

// Transposed matrix multiply: (5x4)^T by 5x3 gives 4x3
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int cm[12] = {0};
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            int sum = 0;
            for (uint k = 0u; k < 5u; k++) {
                int av = int(uint(a[30u + c + k * 4u + i]) % 9u) - 4;
                int bv = int(b[20u + k * 3u + j] % 7u) - 3;
                sum += av * bv;
            }
            cm[i * 3u + j] = sum;
        }
    }
    int wsum = 0;
    for (uint i = 0u; i < 12u; i++) wsum += cm[i] * int(i + 1u);
    o[0] = uint(cm[0] + 100) + uint(cm[5] + 100) * 1000u + uint(cm[11] + 100) * 1000000u;
    o[1] = uint(wsum + 10000);
}

// Row-major to column-major copy, strides from c, through scratch s
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint srcStride = 5u + c;
    uint dstStride = 4u + c;
    for (uint r = 0u; r < 4u; r++) {
        for (uint col = 0u; col < 5u; col++) {
            s[col * dstStride + r] = a[100u + r * srcStride + col];
        }
    }
    uint o0 = 0u;
    uint o1 = 0u;
    for (uint r = 0u; r < 4u; r++) {
        for (uint col = 0u; col < 5u; col++) {
            uint v = uint(s[col * dstStride + r]);
            o0 += v * (r * 5u + col + 1u);
            o1 += v * (col * 4u + r + 1u);
        }
    }
    o[0] = o0;
    o[1] = o1;
}

// Batch of two 3x3 matrix-vector products
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int y[2][3] = {{0,0,0},{0,0,0}};
    for (uint p = 0u; p < 2u; p++) {
        for (uint i = 0u; i < 3u; i++) {
            int sum = 0;
            for (uint j = 0u; j < 3u; j++) {
                int mv = int(b[p * 9u + i * 3u + j] % 7u) - 3;
                int xv = int(uint(a[70u + c + p * 3u + j]) % 9u) - 4;
                sum += mv * xv;
            }
            y[p][i] = sum;
        }
    }
    o[0] = uint(y[0][0] + 100) + uint(y[0][1] + 100) * 1000u + uint(y[0][2] + 100) * 1000000u;
    o[1] = uint(y[1][0] + 100) + uint(y[1][1] + 100) * 1000u + uint(y[1][2] + 100) * 1000000u;
}

// Half-precision accumulate, all values exact in half
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half acc = half(0.0f);
    half acc2 = half(0.0f);
    for (uint i = 0u; i < 16u; i++) {
        int n = int(uint(a[80u + i + c]) % 9u) - 4;
        half v = half(float(n) * 0.5f);
        half w = half(float(int(i % 3u) - 1));
        acc += v * v;
        acc2 += v * w;
    }
    o[0] = uint(float(acc) * 4.0f + 1000.0f);
    o[1] = uint(float(acc2) * 2.0f + 1000.0f);
}

// Winograd F(2,3) 1-D transform on integers, checked against direct form
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int d[4];
    int g[3];
    for (uint i = 0u; i < 4u; i++) d[i] = int(uint(a[100u + c + i * 2u]) % 11u) - 5;
    for (uint i = 0u; i < 3u; i++) g[i] = 2 * (int(b[40u + c + i] % 7u) - 3);
    int y0d = d[0] * g[0] + d[1] * g[1] + d[2] * g[2];
    int y1d = d[1] * g[0] + d[2] * g[1] + d[3] * g[2];
    int m0 = (d[0] - d[2]) * g[0];
    int m1 = (d[1] + d[2]) * ((g[0] + g[1] + g[2]) / 2);
    int m2 = (-d[1] + d[2]) * ((g[0] - g[1] + g[2]) / 2);
    int m3 = (d[1] - d[3]) * g[2];
    int y0 = m0 + m1 + m2;
    int y1 = m1 - m2 - m3;
    int diff = (y0 >= y0d ? y0 - y0d : y0d - y0) + (y1 >= y1d ? y1 - y1d : y1d - y1);
    o[0] = uint(y0 + 500) + uint(y1 + 500) * 1000u;
    o[1] = uint(y0d * 3 + y1d * 5 + diff * 100000 + 10000);
}

// Depth-to-space, 4 channels (r=2), 2x3 to 4x6, through scratch s
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint h = 0u; h < 2u; h++) {
        for (uint w = 0u; w < 3u; w++) {
            for (uint dy = 0u; dy < 2u; dy++) {
                for (uint dx = 0u; dx < 2u; dx++) {
                    uint ch = dy * 2u + dx;
                    uint oh = h * 2u + dy;
                    uint ow = w * 2u + dx;
                    s[oh * 6u + ow] = a[90u + c + ch * 6u + h * 3u + w];
                }
            }
        }
    }
    uint o0 = 0u;
    uint o1 = 0u;
    for (uint i = 0u; i < 24u; i++) {
        o0 += uint(s[i]) * (i + 1u);
        o1 += uint(s[i]) * (24u - i);
    }
    o[0] = o0;
    o[1] = o1;
}

// Strided slice of an 8x8 tile: rows from c step 2, columns from 1 step 3
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint total = 0u;
    uint wsum = 0u;
    uint n = 0u;
    for (uint r = c; r < 8u; r += 2u) {
        for (uint col = 1u; col < 8u; col += 3u) {
            uint v = uint(a[100u + r * 8u + col]);
            total += v;
            wsum += v * (r * 8u + col + 1u);
            n += 1u;
        }
    }
    o[0] = total;
    o[1] = wsum + n * 100000u;
}

// Gather from b with indices taken from a
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint total = 0u;
    uint wsum = 0u;
    for (uint i = 0u; i < 16u; i++) {
        uint idx = uint(a[180u + i * 2u + c]) % 32u;
        total += b[idx];
        wsum += (b[idx] % 997u) * (i + 1u);
    }
    o[0] = total;
    o[1] = wsum;
}

// Scatter-add into scratch s (12 buckets, zeroed first)
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint j = 0u; j < 12u; j++) s[j] = uchar(0u);
    for (uint i = 0u; i < 24u; i++) {
        uint idx = uint(a[200u + i + c]) % 12u;
        uint val = uint(a[120u + i * 5u]) % 3u + 1u;
        s[idx] = uchar(uint(s[idx]) + val);
    }
    uint o0 = 0u;
    uint o1 = 0u;
    for (uint j = 0u; j < 12u; j++) {
        o0 += uint(s[j]) * (j + 1u);
        o1 += uint(s[j]) * uint(s[j]);
    }
    o[0] = o0;
    o[1] = o1;
}

// One-hot encode of two classes into scratch s
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint cls = uint(a[240u + c]) % 8u;
    uint cls2 = (uint(a[248u + c]) >> 4) % 8u;
    for (uint i = 0u; i < 8u; i++) s[i] = uchar(i == cls ? 1u : 0u);
    uint o0 = (1u << cls2) * 256u;
    uint o1 = (cls2 + 3u) * 100u;
    for (uint i = 0u; i < 8u; i++) {
        o0 += uint(s[i]) << i;
        o1 += uint(s[i]) * (i + 3u);
    }
    o[0] = o0;
    o[1] = o1;
}

// Top-2 selection over 16 values, earliest index wins ties
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair top1 = {-1, 0u};
    Pair top2 = {-1, 0u};
    for (uint i = 0u; i < 16u; i++) {
        int v = int(a[130u + i * 3u + c]);
        if (v > top1.v) {
            top2 = top1;
            top1.v = v;
            top1.idx = i;
        } else if (v > top2.v) {
            top2.v = v;
            top2.idx = i;
        }
    }
    o[0] = uint(top1.v) * 1000u + uint(top2.v);
    o[1] = top1.idx * 100u + top2.idx;
}

// Running mean with integer division over 20 values
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint total = 0u;
    uint means = 0u;
    uint wmeans = 0u;
    for (uint i = 0u; i < 20u; i++) {
        total += uint(a[60u + i + c]);
        uint mean = total / (i + 1u);
        means += mean;
        wmeans += mean * (i + 1u);
    }
    o[0] = means;
    o[1] = wmeans;
}

// Quantise (scale 8, round to nearest, clamp) and dequantise round trip
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int o0 = 0;
    int err = 0;
    int qsum = 0;
    for (uint i = 0u; i < 16u; i++) {
        int v = int(b[30u + i + c] % 201u) - 100;
        int q = v >= 0 ? (v + 4) / 8 : -((-v + 4) / 8);
        q = clamp(q, -12, 12);
        int deq = q * 8;
        o0 += (deq + 128) * int(i + 1u);
        err += v >= deq ? v - deq : deq - v;
        qsum += q + 20;
    }
    o[0] = uint(o0);
    o[1] = uint(err * 1000 + qsum);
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

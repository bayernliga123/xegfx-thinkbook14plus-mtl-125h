// grid: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{24068u,28068u},{28072u,32072u},{32076u,36076u},{36080u,24080u}}},
{"q02",{{85u,114u},{260u,135u},{435u,156u},{85u,177u}}},
{"q03",{{10085u,15051u},{35085u,18051u},{60085u,21051u},{10085u,24051u}}},
{"q04",{{10u,320u},{120u,230u},{230u,110u},{310u,20u}}},
{"q05",{{145u,90u},{163u,121u},{181u,110u},{199u,120u}}},
{"q06",{{8017u,17u},{13017u,5017u},{10017u,2017u},{15017u,7017u}}},
{"q07",{{100u,20u},{111u,121u},{122u,222u},{133u,323u}}},
{"q08",{{12051u,57051u},{51051u,18051u},{18051u,51051u},{57051u,12051u}}},
{"q09",{{3017u,4017u},{3018u,5018u},{3019u,6019u},{3020u,7020u}}},
{"q10",{{20u,52u},{47u,82u},{50u,112u},{38u,106u}}},
{"q11",{{6068u,8017u},{6108u,9027u},{6148u,10037u},{6188u,11047u}}},
{"q12",{{17u,10017u},{4018u,8018u},{8019u,3019u},{9020u,1020u}}},
{"q13",{{3u,3u},{69u,38u},{198u,73u},{390u,108u}}},
{"q14",{{10085u,15017u},{35085u,11017u},{60085u,7017u},{85085u,3017u}}},
{"q15",{{3051u,2017u},{7034u,4017u},{26068u,8017u},{30051u,11017u}}},
{"q16",{{102u,401u},{222u,415u},{342u,429u},{462u,443u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct ShortBox {
    short v[2][3];
};

struct Cell {
    uint x[3];
};

constant uint kTable[4][3] = {
    {10u, 20u, 30u},
    {110u, 120u, 130u},
    {210u, 220u, 230u},
    {310u, 320u, 330u}
};

static void transpose4(thread uint (&m)[4][4]) {
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            uint t = m[i][j];
            m[i][j] = m[j][i];
            m[j][i] = t;
        }
    }
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[4][4];
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 4u; j++)
            m[i][j] = b[i * 4u + j] + c;
    uint sum0 = 0u;
    uint sum1 = 0u;
    for (uint i = 0u; i < 4u; i++) {
        sum0 += m[i][c];
        sum1 += m[i][(c + 1u) % 4u];
    }
    o[0] = sum0;
    o[1] = sum1;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar m[3][5];
    for (uint i = 0u; i < 3u; i++)
        for (uint j = 0u; j < 5u; j++)
            m[i][j] = a[i * 5u + j];
    uint sum0 = 0u;
    uint sum1 = 0u;
    for (uint j = 0u; j < 5u; j++)
        sum0 += uint(m[c % 3u][j]);
    for (uint i = 0u; i < 3u; i++)
        sum1 += uint(m[i][c]);
    o[0] = sum0;
    o[1] = sum1;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup ushort m[3][5];
    for (uint i = 0u; i < 3u; i++)
        for (uint j = 0u; j < 5u; j++)
            m[i][j] = ushort(b[i * 5u + j]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum0 = 0u;
    uint sum1 = 0u;
    for (uint j = 0u; j < 5u; j++)
        sum0 += uint(m[c % 3u][j]);
    for (uint i = 0u; i < 3u; i++)
        sum1 += uint(m[i][c]);
    o[0] = sum0;
    o[1] = sum1;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = kTable[c][c % 3u];
    o[1] = kTable[3u - c][(c + 1u) % 3u];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ShortBox x;
    for (uint i = 0u; i < 2u; i++)
        for (uint j = 0u; j < 3u; j++)
            x.v[i][j] = short(int(i * 3u + j) * 7 - 10 + int(c) * 3);
    ShortBox y = x;
    y.v[c % 2u][c % 3u] = short(int(y.v[c % 2u][c % 3u]) + 100);
    int sum = 0;
    for (uint i = 0u; i < 2u; i++)
        for (uint j = 0u; j < 3u; j++)
            sum += int(y.v[i][j]);
    o[0] = uint(sum);
    o[1] = uint(int(y.v[c % 2u][c % 3u]));
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[4][4];
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 4u; j++)
            m[i][j] = b[i * 4u + j];
    thread uint (*row)[4] = &m[1u + (c & 1u)];
    row++;
    o[0] = (*row)[c];
    row--;
    row--;
    o[1] = (*row)[c];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[4][4];
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 4u; j++)
            m[i][j] = i * 100u + j * 10u + c;
    transpose4(m);
    o[0] = m[c][1];
    o[1] = m[2][c];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[2][3][4];
    for (uint i = 0u; i < 2u; i++)
        for (uint j = 0u; j < 3u; j++)
            for (uint k = 0u; k < 4u; k++)
                m[i][j][k] = b[i * 12u + j * 4u + k];
    uint sum0 = 0u;
    uint sum1 = 0u;
    for (uint j = 0u; j < 3u; j++) {
        sum0 += m[c % 2u][j][c];
        sum1 += m[1u - (c % 2u)][j][3u - c];
    }
    o[0] = sum0;
    o[1] = sum1;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint flat[12];
    for (uint t = 0u; t < 12u; t++)
        flat[t] = b[t] + c;
    uint rowStart = 1u * 4u + 0u;
    thread uint *p = flat + rowStart;
    o[0] = p[-1];
    o[1] = p[c];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint A[3][3];
    uint B[3][3];
    uint P[3][3];
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            A[i][j] = i + j + 1u;
            B[i][j] = i + j + 1u + c;
        }
    }
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            uint sum = 0u;
            for (uint k = 0u; k < 3u; k++)
                sum += A[i][k] * B[k][j];
            P[i][j] = sum;
        }
    }
    o[0] = P[c % 3u][(c + 1u) % 3u];
    o[1] = P[2][c % 3u] + P[0][2];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint row[3][4];
    for (uint i = 0u; i < 3u; i++)
        for (uint j = 0u; j < 4u; j++)
            row[(i + c) % 3u][j] = b[i * 4u + j] + c * 10u;
    uint sum = 0u;
    for (uint j = 0u; j < 4u; j++)
        sum += row[c % 3u][j];
    o[0] = sum;
    o[1] = row[(2u + c) % 3u][c];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell cells[4];
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 3u; j++)
            cells[i].x[j] = b[i * 3u + j] + c;
    o[0] = cells[c].x[c % 3u];
    o[1] = cells[3u - c].x[(c + 1u) % 3u];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint r = 0u; r < 4u; r++) {
        uint start = r * (r + 1u) / 2u;
        for (uint j = 0u; j <= r; j++)
            s[start + j] = a[r * 4u + j];
    }
    uint start = c * (c + 1u) / 2u;
    uint sum = 0u;
    for (uint j = 0u; j <= c; j++)
        sum += uint(s[start + j]);
    o[0] = sum;
    o[1] = uint(s[start + c]);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint (*rows)[5] = reinterpret_cast<device const uint (*)[5]>(b);
    uint sum = 0u;
    for (uint j = 0u; j < 5u; j++)
        sum += rows[c][j];
    o[0] = sum;
    o[1] = rows[3u - c][c];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint starts[5] = {0u, 3u, 5u, 9u, 12u};
    uint flat[12];
    for (uint t = 0u; t < 12u; t++)
        flat[t] = b[t];
    uint sum = 0u;
    for (uint t = starts[c]; t < starts[c + 1u]; t++)
        sum += flat[t];
    o[0] = sum;
    o[1] = flat[starts[c + 1u] - 1u];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[4][4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            bool border = (i == 0u || i == 3u || j == 0u || j == 3u);
            m[i][j] = border ? (i * 4u + j + 1u + c * 10u) : 100u;
        }
    }
    uint sumBorder = 0u;
    uint sumInner = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            if (i == 0u || i == 3u || j == 0u || j == 3u)
                sumBorder += m[i][j];
            else
                sumInner += m[i][j];
        }
    }
    o[0] = sumBorder;
    o[1] = sumInner + m[c][0];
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

// rows: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1362312u,12068u},{1242312u,16068u},{1138312u,20068u},{1050312u,24068u}}},
{"q02",{{1362312u,12068u},{1242312u,16068u},{1138312u,20068u},{1050312u,24068u}}},
{"q03",{{70357u,14051u},{224476u,28051u},{456612u,42051u},{240765u,20051u}}},
{"q04",{{70357u,14051u},{224476u,28051u},{456612u,42051u},{240765u,20051u}}},
{"q05",{{145928u,8043u},{133088u,7615u},{121960u,7187u},{112544u,6759u}}},
{"q06",{{145928u,8043u},{133088u,7615u},{121960u,7187u},{112544u,6759u}}},
{"q07",{{573326u,20051u},{507326u,17051u},{453326u,14051u},{411326u,11051u}}},
{"q08",{{573326u,20051u},{507326u,17051u},{453326u,14051u},{411326u,11051u}}},
{"q09",{{165935u,41068u},{210935u,40068u},{245935u,39068u},{270935u,38068u}}},
{"q10",{{165935u,41068u},{210935u,40068u},{245935u,39068u},{270935u,38068u}}},
{"q11",{{51905041u,155322427u},{86377503u,189794889u},{120849965u,224267351u},{155322427u,258739813u}}},
{"q12",{{51905041u,155322427u},{86377503u,189794889u},{120849965u,224267351u},{155322427u,258739813u}}},
{"q13",{{130170u,719000u},{130450u,719002u},{130730u,719004u},{131010u,719006u}}},
{"q14",{{130170u,719000u},{130450u,719002u},{130730u,719004u},{131010u,719006u}}},
{"q15",{{69141272u,138086196u},{138086196u,207031121u},{207031120u,69141274u},{69141272u,138086199u}}},
{"q16",{{69141272u,138086196u},{138086196u,207031121u},{207031120u,69141274u},{69141272u,138086199u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S { ushort a[4]; ushort b; ushort c; };

// threadgroup [4][4] float, flat read through &m[0][0]
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = float(b[r * 4u + j]);
    threadgroup float *p = &m[0][0];
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++)
        sum += uint(p[(i + c) & 15u]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(p[c]) * 3u + uint(p[12u + c]);
}

// thread [4][4] float, flat read through &m[0][0]
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = float(b[r * 4u + j]);
    thread float *p = &m[0][0];
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++)
        sum += uint(p[(i + c) & 15u]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(p[c]) * 3u + uint(p[12u + c]);
}

// threadgroup [4][4] float, from &m[r][0] running into the next row
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = float(b[r * 4u + j]);
    uint r = c % 3u;
    uint n = 6u + c;
    threadgroup float *p = &m[r][0];
    uint sum = 0u;
    for (uint i = 0u; i < n; i++)
        sum += uint(p[i]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(p[4]) + uint(p[n - 1u]) * 2u;
}

// thread [4][4] float, from &m[r][0] running into the next row
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = float(b[r * 4u + j]);
    uint r = c % 3u;
    uint n = 6u + c;
    thread float *p = &m[r][0];
    uint sum = 0u;
    for (uint i = 0u; i < n; i++)
        sum += uint(p[i]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(p[4]) + uint(p[n - 1u]) * 2u;
}

// threadgroup array of metal::array<float, 4>, read flat
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup array<float, 4> rows[4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            rows[r][j] = float(uint(a[r * 4u + j]) + (r * 4u + j) * 100u);
    threadgroup float *p = &rows[0][0];
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++)
        sum += uint(p[(i + c) & 15u]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(p[15u - c]) * 5u + uint(p[c]);
}

// thread array of metal::array<float, 4>, read flat
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    array<float, 4> rows[4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            rows[r][j] = float(uint(a[r * 4u + j]) + (r * 4u + j) * 100u);
    thread float *p = &rows[0][0];
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++)
        sum += uint(p[(i + c) & 15u]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(p[15u - c]) * 5u + uint(p[c]);
}

// threadgroup float3[4], lanes through float* with stride 4
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float3 v[4];
    for (uint i = 0u; i < 4u; i++)
        v[i] = float3(float(b[i * 3u]), float(b[i * 3u + 1u]), float(b[i * 3u + 2u]));
    threadgroup float *p = (threadgroup float *)&v[0];
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++)
        for (uint lane = 0u; lane < 3u; lane++) {
            uint t = i * 3u + lane;
            sum += uint(p[i * 4u + lane]) * (((t + c) % 12u) + 1u);
        }
    o[0] = sum;
    o[1] = uint(p[c * 4u + 2u]) + uint(p[(3u - c) * 4u]) * 2u;
}

// thread float3[4], lanes through float* with stride 4
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3 v[4];
    for (uint i = 0u; i < 4u; i++)
        v[i] = float3(float(b[i * 3u]), float(b[i * 3u + 1u]), float(b[i * 3u + 2u]));
    thread float *p = (thread float *)&v[0];
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++)
        for (uint lane = 0u; lane < 3u; lane++) {
            uint t = i * 3u + lane;
            sum += uint(p[i * 4u + lane]) * (((t + c) % 12u) + 1u);
        }
    o[0] = sum;
    o[1] = uint(p[c * 4u + 2u]) + uint(p[(3u - c) * 4u]) * 2u;
}

// threadgroup [2][2][3] float, backwards with negative index from &m[1][1][0]
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float m[2][2][3];
    for (uint i = 0u; i < 2u; i++)
        for (uint j = 0u; j < 2u; j++)
            for (uint k = 0u; k < 3u; k++)
                m[i][j][k] = float(b[(i * 2u + j) * 3u + k]);
    threadgroup float *p = &m[1][1][0];
    uint sum = 0u;
    for (uint t = 0u; t < 10u; t++) {
        int idx = -int(t);
        sum += uint(p[idx]) * (((t + c) % 10u) + 1u);
    }
    o[0] = sum;
    o[1] = uint(p[-1 - int(c)]) + uint(p[2]) * 3u;
}

// thread [2][2][3] float, backwards with negative index from &m[1][1][0]
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float m[2][2][3];
    for (uint i = 0u; i < 2u; i++)
        for (uint j = 0u; j < 2u; j++)
            for (uint k = 0u; k < 3u; k++)
                m[i][j][k] = float(b[(i * 2u + j) * 3u + k]);
    thread float *p = &m[1][1][0];
    uint sum = 0u;
    for (uint t = 0u; t < 10u; t++) {
        int idx = -int(t);
        sum += uint(p[idx]) * (((t + c) % 10u) + 1u);
    }
    o[0] = sum;
    o[1] = uint(p[-1 - int(c)]) + uint(p[2]) * 3u;
}

// threadgroup [4][4] ushort, read as uint at a run-time even index
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup ushort m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = ushort(uint(a[r * 4u + j]) + (r * 4u + j) * 256u);
    threadgroup ushort *flat = &m[0][0];
    uint idx = 2u * c + 2u;
    o[0] = *((threadgroup uint *)(flat + idx));
    o[1] = *((threadgroup uint *)(flat + ((idx + 6u) & 14u)));
}

// thread [4][4] ushort, read as uint at a run-time even index
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = ushort(uint(a[r * 4u + j]) + (r * 4u + j) * 256u);
    thread ushort *flat = &m[0][0];
    uint idx = 2u * c + 2u;
    o[0] = *((thread uint *)(flat + idx));
    o[1] = *((thread uint *)(flat + ((idx + 6u) & 14u)));
}

// threadgroup S, a[4] copied as two uint and compared; b, c stay sentinel
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup S src;
    threadgroup S dst;
    for (uint i = 0u; i < 4u; i++) {
        src.a[i] = ushort(1000u * (i + 1u) + uint(a[c * 4u + i]));
        dst.a[i] = ushort(9000u + i);
    }
    src.b = ushort(5000u + c);
    src.c = ushort(6000u + c);
    dst.b = ushort(7000u);
    dst.c = ushort(8000u);
    threadgroup uint *sp = (threadgroup uint *)&src;
    threadgroup uint *dp = (threadgroup uint *)&dst;
    dp[0] = sp[0];
    dp[1] = sp[1];
    uint ok = (dst.a[0] == src.a[0] && dst.a[1] == src.a[1] &&
               dst.a[2] == src.a[2] && dst.a[3] == src.a[3] &&
               dst.b == ushort(7000u) && dst.c == ushort(8000u)) ? 1u : 0u;
    o[0] = uint(dst.a[0]) + uint(dst.a[1]) * 2u + uint(dst.a[2]) * 3u +
           uint(dst.a[3]) * 4u + ok * 100000u;
    o[1] = uint(dst.b) * 100u + uint(dst.c) + uint(src.b) + uint(src.c);
}

// thread S, a[4] copied as two uint and compared; b, c stay sentinel
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S src;
    S dst;
    for (uint i = 0u; i < 4u; i++) {
        src.a[i] = ushort(1000u * (i + 1u) + uint(a[c * 4u + i]));
        dst.a[i] = ushort(9000u + i);
    }
    src.b = ushort(5000u + c);
    src.c = ushort(6000u + c);
    dst.b = ushort(7000u);
    dst.c = ushort(8000u);
    thread ushort2 *sp = (thread ushort2 *)&src;
    thread ushort2 *dp = (thread ushort2 *)&dst;
    dp[0] = sp[0];
    dp[1] = sp[1];
    uint ok = (dst.a[0] == src.a[0] && dst.a[1] == src.a[1] &&
               dst.a[2] == src.a[2] && dst.a[3] == src.a[3] &&
               dst.b == ushort(7000u) && dst.c == ushort(8000u)) ? 1u : 0u;
    o[0] = uint(dst.a[0]) + uint(dst.a[1]) * 2u + uint(dst.a[2]) * 3u +
           uint(dst.a[3]) * 4u + ok * 100000u;
    o[1] = uint(dst.b) * 100u + uint(dst.c) + uint(src.b) + uint(src.c);
}

// threadgroup [4][4] ushort, last of a row and first of next in one uint load
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup ushort m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = ushort(uint(a[r * 4u + j]) + (r * 4u + j) * 256u);
    uint r = c % 3u;
    uint r2 = (r + 1u) % 3u;
    o[0] = *((threadgroup uint *)&m[r][3]);
    o[1] = *((threadgroup uint *)&m[r2][3]) + c;
}

// thread [4][4] ushort, last of a row and first of next in one uint load
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort m[4][4];
    for (uint r = 0u; r < 4u; r++)
        for (uint j = 0u; j < 4u; j++)
            m[r][j] = ushort(uint(a[r * 4u + j]) + (r * 4u + j) * 256u);
    uint r = c % 3u;
    uint r2 = (r + 1u) % 3u;
    o[0] = *((thread uint *)&m[r][3]);
    o[1] = *((thread uint *)&m[r2][3]) + c;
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

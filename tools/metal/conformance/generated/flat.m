// flat: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{5017u,14017u},{8017u,11017u},{11017u,8017u},{14017u,5017u}}},
{"q02",{{3017u,8017u},{5017u,6017u},{7017u,4017u},{9017u,2017u}}},
{"q03",{{4017u,10017u},{6017u,8017u},{8017u,6017u},{10017u,4017u}}},
{"q04",{{4017u,9017u},{6017u,7017u},{8017u,5017u},{10017u,3017u}}},
{"q05",{{6017u,13017u},{8017u,11017u},{10017u,9017u},{12017u,7017u}}},
{"q06",{{5017u,10017u},{7017u,8017u},{9017u,6017u},{11017u,4017u}}},
{"q07",{{24u,45u},{31u,38u},{38u,31u},{45u,24u}}},
{"q08",{{5017u,13017u},{8017u,10017u},{11017u,7017u},{14017u,4017u}}},
{"q09",{{3017u,7017u},{4017u,6017u},{5017u,5017u},{6017u,4017u}}},
{"q10",{{50017u,55017u},{51017u,56017u},{52017u,57017u},{53017u,58017u}}},
{"q11",{{8017u,8017u},{10017u,6017u},{12017u,4017u},{14017u,2017u}}},
{"q12",{{1017u,10017u},{2017u,11017u},{3017u,12017u},{4017u,13017u}}},
{"q13",{{5017u,8017u},{8017u,6017u},{11017u,4017u},{14017u,2017u}}},
{"q14",{{40017u,45017u},{41017u,46017u},{42017u,47017u},{43017u,48017u}}},
{"q15",{{1017u,4017u},{2017u,5017u},{3017u,6017u},{4017u,7017u}}},
{"q16",{{8017u,38u},{9017u,31u},{10017u,24u},{11017u,17u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Holder { uint head; uint2 v[4]; };
static uint read_thread(thread float *p, uint offset) { return uint(p[offset]); }
static uint read_threadgroup(threadgroup uint *p, uint offset) { return p[offset]; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 x[4]; threadgroup float4 y[4];
    for (uint r = 0u; r < 4u; r++) {
        x[r] = float4(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]), float(b[r * 4u + 3u]));
        y[r] = float4(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]), float(b[r * 4u + 3u]));
    }
    thread float *p = reinterpret_cast<thread float *>(&x[0]);
    threadgroup float *q = reinterpret_cast<threadgroup float *>(&y[0]);
    o[0] = uint(p[5u + 3u * c]);
    o[1] = uint(q[14u - 3u * c]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint2 x[5]; threadgroup uint2 y[5];
    for (uint r = 0u; r < 5u; r++) {
        x[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
        y[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
    }
    thread uint *p = reinterpret_cast<thread uint *>(&x[0]);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(&y[0]);
    o[0] = p[3u + 2u * c];
    o[1] = q[8u - 2u * c];
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3 x[3]; threadgroup float3 y[3];
    for (uint r = 0u; r < 3u; r++) {
        x[r] = float3(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]));
        y[r] = float3(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]));
    }
    thread float *p = reinterpret_cast<thread float *>(&x[0]);
    threadgroup float *q = reinterpret_cast<threadgroup float *>(&y[0]);
    o[0] = uint(p[4u + 2u * c]);
    o[1] = uint(q[10u - 2u * c]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    packed_float3 x[4]; threadgroup packed_float3 y[4];
    for (uint r = 0u; r < 4u; r++) {
        x[r] = packed_float3(float(b[r * 3u]), float(b[r * 3u + 1u]), float(b[r * 3u + 2u]));
        y[r] = packed_float3(float(b[r * 3u]), float(b[r * 3u + 1u]), float(b[r * 3u + 2u]));
    }
    thread float *p = reinterpret_cast<thread float *>(&x[0]);
    threadgroup float *q = reinterpret_cast<threadgroup float *>(&y[0]);
    o[0] = uint(p[4u + 2u * c]);
    o[1] = uint(q[9u - 2u * c]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x[3][5]; threadgroup uint y[3][5];
    for (uint r = 0u; r < 3u; r++) for (uint col = 0u; col < 5u; col++) {
        x[r][col] = b[r * 5u + col];
        y[r][col] = b[r * 5u + col];
    }
    thread uint *p = &x[0][0];
    threadgroup uint *q = &y[0][0];
    o[0] = p[6u + 2u * c];
    o[1] = q[13u - 2u * c];
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 x[3]; threadgroup ushort4 y[3];
    for (uint r = 0u; r < 3u; r++) {
        x[r] = ushort4(ushort(b[r * 4u]), ushort(b[r * 4u + 1u]), ushort(b[r * 4u + 2u]), ushort(b[r * 4u + 3u]));
        y[r] = ushort4(ushort(b[r * 4u]), ushort(b[r * 4u + 1u]), ushort(b[r * 4u + 2u]), ushort(b[r * 4u + 3u]));
    }
    thread ushort *p = reinterpret_cast<thread ushort *>(&x[0]);
    threadgroup ushort *q = reinterpret_cast<threadgroup ushort *>(&y[0]);
    o[0] = uint(p[5u + 2u * c]);
    o[1] = uint(q[10u - 2u * c]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half2 x[4]; threadgroup half2 y[4];
    for (uint r = 0u; r < 4u; r++) {
        x[r] = half2(half(float(a[r * 2u])), half(float(a[r * 2u + 1u])));
        y[r] = half2(half(float(a[r * 2u])), half(float(a[r * 2u + 1u])));
    }
    thread half *p = reinterpret_cast<thread half *>(&x[0]);
    threadgroup half *q = reinterpret_cast<threadgroup half *>(&y[0]);
    o[0] = uint(p[3u + c]);
    o[1] = uint(q[6u - c]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x4 x = float4x4(float4(float(b[0]), float(b[1]), float(b[2]), float(b[3])),
                          float4(float(b[4]), float(b[5]), float(b[6]), float(b[7])),
                          float4(float(b[8]), float(b[9]), float(b[10]), float(b[11])),
                          float4(float(b[12]), float(b[13]), float(b[14]), float(b[15])));
    threadgroup float4x4 y;
    y = float4x4(float4(float(b[0]), float(b[1]), float(b[2]), float(b[3])),
                 float4(float(b[4]), float(b[5]), float(b[6]), float(b[7])),
                 float4(float(b[8]), float(b[9]), float(b[10]), float(b[11])),
                 float4(float(b[12]), float(b[13]), float(b[14]), float(b[15])));
    thread float *p = reinterpret_cast<thread float *>(&x);
    threadgroup float *q = reinterpret_cast<threadgroup float *>(&y);
    o[0] = uint(p[5u + 3u * c]);
    o[1] = uint(q[13u - 3u * c]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Holder x; threadgroup Holder y;
    x.head = b[63]; y.head = b[62];
    for (uint r = 0u; r < 4u; r++) {
        x.v[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
        y.v[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
    }
    thread uint *p = reinterpret_cast<thread uint *>(&x.v[0]);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(&y.v[0]);
    o[0] = p[3u + c];
    o[1] = q[7u - c];
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint2 x[5]; threadgroup uint2 y[5];
    for (uint r = 0u; r < 5u; r++) {
        x[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
        y[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
    }
    thread uint *p = reinterpret_cast<thread uint *>(&x[0]);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(&y[0]);
    uint i = 3u + 2u * c;
    p[i] = b[50u + c];
    o[0] = x[i / 2u][i % 2u];
    uint j = 8u - 2u * c;
    q[j] = b[55u + c];
    o[1] = y[j / 2u][j % 2u];
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 x[4]; threadgroup uint2 y[5];
    for (uint r = 0u; r < 4u; r++)
        x[r] = float4(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]), float(b[r * 4u + 3u]));
    for (uint r = 0u; r < 5u; r++)
        y[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
    thread float *p = reinterpret_cast<thread float *>(&x[1]);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(&y[1]);
    uint i = 6u + 2u * c;
    o[0] = uint(p[i - 2u]);
    i = 8u - 2u * c;
    o[1] = q[i - 2u];
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x[3][5]; threadgroup uint y[3][5];
    for (uint r = 0u; r < 3u; r++) for (uint col = 0u; col < 5u; col++) {
        x[r][col] = b[r * 5u + col];
        y[r][col] = b[r * 5u + col];
    }
    thread uint *p = &x[0][0];
    threadgroup uint *q = &y[0][0];
    for (uint t = 0u; t < 3u; t++) p[9u + c + t] = p[c + t];
    o[0] = p[10u + c];
    for (uint t = 0u; t < 3u; t++) q[t] = q[9u + c + t];
    o[1] = q[1];
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 x[4]; threadgroup uint2 y[5];
    for (uint r = 0u; r < 4u; r++)
        x[r] = float4(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]), float(b[r * 4u + 3u]));
    for (uint r = 0u; r < 5u; r++)
        y[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
    thread float *p = reinterpret_cast<thread float *>(&x[0]);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(&y[0]);
    o[0] = read_thread(p, 5u + 3u * c);
    o[1] = read_threadgroup(q, 8u - 2u * c);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3 x[3]; threadgroup packed_float3 y[4];
    for (uint r = 0u; r < 3u; r++)
        x[r] = float3(float(b[r * 4u]), float(b[r * 4u + 1u]), float(b[r * 4u + 2u]));
    for (uint r = 0u; r < 4u; r++)
        y[r] = packed_float3(float(b[r * 3u]), float(b[r * 3u + 1u]), float(b[r * 3u + 2u]));
    thread float *p = reinterpret_cast<thread float *>(&x[0]);
    threadgroup float *q = reinterpret_cast<threadgroup float *>(&y[0]);
    uint i = 4u + 2u * c;
    p[i] = float(b[40u + c]);
    o[0] = uint(x[i / 4u][i % 4u]);
    uint j = 9u - 2u * c;
    q[j] = float(b[45u + c]);
    uint col = j % 3u;
    o[1] = uint(col == 0u ? y[j / 3u].x : (col == 1u ? y[j / 3u].y : y[j / 3u].z));
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x4 x = float4x4(float4(float(b[0]), float(b[1]), float(b[2]), float(b[3])),
                          float4(float(b[4]), float(b[5]), float(b[6]), float(b[7])),
                          float4(float(b[8]), float(b[9]), float(b[10]), float(b[11])),
                          float4(float(b[12]), float(b[13]), float(b[14]), float(b[15])));
    threadgroup Holder y;
    y.head = b[62];
    for (uint r = 0u; r < 4u; r++)
        y.v[r] = uint2(b[r * 2u], b[r * 2u + 1u]);
    thread float *p = reinterpret_cast<thread float *>(&x);
    threadgroup uint *q = reinterpret_cast<threadgroup uint *>(&y.v[0]);
    for (uint t = 0u; t < 3u; t++) p[9u + c + t] = p[c + t];
    o[0] = uint(p[10u + c]);
    for (uint t = 0u; t < 2u; t++) q[t] = q[3u + c + t];
    o[1] = q[1];
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 x[3]; threadgroup half2 y[4];
    for (uint r = 0u; r < 3u; r++)
        x[r] = ushort4(ushort(b[r * 4u]), ushort(b[r * 4u + 1u]), ushort(b[r * 4u + 2u]), ushort(b[r * 4u + 3u]));
    for (uint r = 0u; r < 4u; r++)
        y[r] = half2(half(float(a[r * 2u])), half(float(a[r * 2u + 1u])));
    thread ushort *p = reinterpret_cast<thread ushort *>(&x[1]);
    threadgroup half *q = reinterpret_cast<threadgroup half *>(&y[1]);
    uint i = 6u + c;
    o[0] = uint(p[i - 2u]);
    i = 5u - c;
    o[1] = uint(q[i - 2u]);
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

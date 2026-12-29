// mathpt: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{37u,7517u},{1808u,6178u},{4407u,4407u},{6178u,1808u}}},
{"q02",{{714u,814u},{813u,812u},{912u,1012u},{1111u,1010u}}},
{"q03",{{75u,40u},{50u,30u},{25u,20u},{0u,10u}}},
{"q04",{{10u,0u},{132u,1u},{154u,11u},{164u,11u}}},
{"q05",{{1030u,40u},{1140u,51u},{1250u,62u},{1360u,73u}}},
{"q06",{{710u,2051010u},{10810u,2051010u},{20910u,2051010u},{31010u,3051010u}}},
{"q07",{{812u,713u},{1010u,911u},{911u,713u},{812u,911u}}},
{"q08",{{325u,675u},{475u,525u},{625u,375u},{775u,225u}}},
{"q09",{{62506u,40u},{62507u,80u},{62508u,160u},{62509u,320u}}},
{"q10",{{803u,32u},{1604u,64u},{3205u,128u},{6406u,256u}}},
{"q11",{{230u,101u},{320u,121u},{415u,141u},{512u,161u}}},
{"q13",{{1005u,71509u},{11005u,71511u},{21005u,71513u},{31005u,71515u}}},
{"q14",{{510u,1302u},{1010u,1704u},{1510u,2106u},{2010u,2508u}}},
{"q15",{{65535u,65504u},{65535u,65472u},{65535u,65440u},{65535u,65408u}}},
{"q16",{{10203040u,0u},{1203040u,10u},{1020340u,10u},{1020304u,11u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half x = half(-1.5f + float(c));
    half y = half(2.5f - float(c));
    o[0] = uint(((((int(round(x)) + 2) * 6 + (int(rint(x)) + 2)) * 6 + (int(trunc(x)) + 2)) * 6 + (int(floor(x)) + 2)) * 6 + (int(ceil(x)) + 2));
    o[1] = uint(((((int(round(y)) + 2) * 6 + (int(rint(y)) + 2)) * 6 + (int(trunc(y)) + 2)) * 6 + (int(floor(y)) + 2)) * 6 + (int(ceil(y)) + 2));
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float2 v = float2(-2.5f + float(c), 3.5f - float(c));
    float2 r = round(v);
    float2 ri = rint(v);
    o[0] = uint(int(r.x) + 10) * 100u + uint(int(r.y) + 10);
    o[1] = uint(int(ri.x) + 10) * 100u + uint(int(ri.y) + 10);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = -(1.25f + 0.25f * float(c));
    float y = float(4u - c);
    o[0] = uint(fract(x) * 100.0f);
    o[1] = uint(y) * 10u + uint(fract(y) * 4.0f);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = 0.25f * float(c + 1u);
    float y = float(c) - 1.0f;
    o[0] = uint(step(0.5f, x)) * 100u + uint(smoothstep(0.0f, 1.0f, x) * 64.0f);
    o[1] = uint(smoothstep(0.0f, 1.0f, y) * 10.0f) + uint(step(0.0f, y));
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = 10.0f + float(c);
    float y = 30.0f + 10.0f * float(c);
    o[0] = uint(mix(x, y, 0.0f)) * 100u + uint(mix(x, y, 1.0f));
    o[1] = uint(mix(x, y, 0.5f) * 2.0f);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int4 v = clamp(int4(int(c) - 5, int(c), int(c) + 7, 100), int4(0), int4(10));
    uint4 u = clamp(uint4(c, 5u, 20u, 255u), uint4(2u), uint4(10u));
    o[0] = ((uint(v.x) * 100u + uint(v.y)) * 100u + uint(v.z)) * 100u + uint(v.w);
    o[1] = ((u.x * 100u + u.y) * 100u + u.z) * 100u + u.w;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = 5.0f + float(c);
    float y = 5.5f + float(c);
    o[0] = uint((int(fmod(-x, 3.0f)) + 10) * 100 + (int(fmod(x, -3.0f)) + 10));
    o[1] = uint((int(fmod(-y, 2.0f) * 2.0f) + 10) * 100 + (int(fmod(y, -2.0f) * 2.0f) + 10));
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = 3.25f + 1.5f * float(c);
    thread float i;
    float f = modf(x, i);
    thread float i2;
    float f2 = modf(-x, i2);
    o[0] = uint(int(i) * 100 + int(f * 100.0f));
    o[1] = uint(int((f2 + i2) * 100.0f) + 1000);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = float(40u << c);
    thread int e;
    float m = frexp(x, e);
    o[0] = uint(int(m * 1000.0f) * 100 + e);
    o[1] = uint(int(ldexp(m, e)));
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int n = int(c) + 3;
    float y = float(8u << c);
    o[0] = uint(int(rint(exp2(float(n)))) * 100 + int(rint(log2(y))));
    o[1] = uint(int(rint(pow(2.0f, float(n + 2)))));
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float r = float(c) + 2.0f;
    float x = r * r;
    float r2 = 10.0f + 2.0f * float(c);
    float y = r2 * r2;
    o[0] = uint(int(rint(sqrt(x))) * 100 + int(rint(rsqrt(x) * 60.0f)));
    o[1] = uint(int(rint(sqrt(y))) * 10 + int(rint(rsqrt(y) * r2)));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float mz = -0.0f * float(c + 1u);
    float pz = 0.0f * float(c + 1u);
    float neg = -float(c + 1u);
    float pos = float(c + 1u);
    o[0] = as_type<uint>(copysign(pos, mz));
    o[1] = uint(((((int(sign(mz)) + 1) * 3 + (int(sign(pz)) + 1)) * 3 + (int(sign(neg)) + 1)) * 3 + (int(sign(pos)) + 1)) * 3 + (int(sign(-float(c))) + 1))
         + (as_type<uint>(fabs(mz)) >> 31) * 1000u
         + (as_type<uint>(-mz) >> 31) * 10000u;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int mn = min3(int(c), 10, 5);
    int mx = max3(int(c), 10, 5);
    int md = median3(int(c), 10, 5);
    float fmn = min3(-1.5f, 2.5f, float(c) - 0.5f);
    float fmx = max3(-1.5f, 2.5f, float(c) - 0.5f);
    float fmd = median3(-1.5f, 2.5f, float(c) - 0.5f);
    o[0] = uint(mn * 10000 + mx * 100 + md);
    o[1] = uint((int(fmn * 2.0f) + 10) * 10000 + (int(fmx * 2.0f) + 10) * 100 + (int(fmd * 2.0f) + 10));
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float k = float(c + 1u);
    float3 v = float3(3.0f * k, 4.0f * k, 0.0f);
    float3 p = float3(float(c), 0.0f, 0.0f);
    float3 q = float3(float(c) + 6.0f, 8.0f, 0.0f);
    o[0] = uint(int(rint(length(v))) * 100 + int(rint(distance(p, q))));
    o[1] = uint(int(dot(float3(1.0f, float(c), 2.0f), float3(3.0f, 4.0f, 5.0f))) * 100
              + int(cross(float3(k, 0.0f, 0.0f), float3(0.0f, 2.0f, 0.0f)).z));
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = 70000.0f + 1000.0f * float(c);
    o[0] = uint(ushort(clamp(x, 0.0f, 65535.0f)))
         + uint(ushort(clamp(-float(c + 1u), 0.0f, 65535.0f)));
    o[1] = uint(65504.0h - half(float(32 * int(c))));
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool4 cond = bool4(c >= 1u, c >= 2u, c >= 2u, c >= 3u);
    int4 v = select(int4(10, 20, 30, 40), int4(1, 2, 3, 4), cond);
    o[0] = ((uint(v.x) * 100u + uint(v.y)) * 100u + uint(v.z)) * 100u + uint(v.w);
    o[1] = uint(any(cond)) * 10u + uint(all(cond));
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

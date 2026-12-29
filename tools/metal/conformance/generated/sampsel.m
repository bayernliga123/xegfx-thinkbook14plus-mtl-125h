// sampsel: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static int pick(int k, uint32_t c) { switch (k) { case 0: return c&1; case 1: return c&1; case 2: return (c>>1)&1; case 3: return (c&1)?((c&2)?2:1):0; case 4: return (c&4)?((c&1)?3:2):((c&2)?1:0); case 5: return c&1; case 6: return c&3; case 7: return 0; case 8: return c&1; case 9: return c&1; case 10: return c&1; case 11: return c&1; case 12: return c&1; case 13: return c&1; case 14: return c&1; case 15: return c&1; case 16: return c&1; case 17: return c&1; case 18: return c&1; case 19: return c&1; case 20: return c&1; case 21: return c&1; case 22: return c&3; case 23: return c&1; } return 0; }
static const char *T[] = {"01","02","03","04","05","06","07","08","09","10","11","12","13","14","15","16","17","18","19","20","21","22","23","24"};
int main(void) { alarm(60); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void x01(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s0; o[0] = t0.sample(smp, p);
}
kernel void r01(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s0, p); o[1] = t0.sample(s1, p);
}
kernel void x02(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? a0 : s0; o[0] = t0.sample(smp, p);
}
kernel void r02(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s0, p); o[1] = t0.sample(a0, p);
}
kernel void x03(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 2u) ? a1 : a0; o[0] = t0.sample(smp, p);
}
kernel void r03(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(a0, p); o[1] = t0.sample(a1, p);
}
kernel void x04(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? ((c & 2u) ? s1 : s2) : s0; o[0] = t0.sample(smp, p);
}
kernel void r04(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s0, p); o[1] = t0.sample(s2, p); o[2] = t0.sample(s1, p);
}
kernel void x05(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 4u) ? ((c & 1u) ? s1 : a1) : ((c & 2u) ? s2 : a0); o[0] = t0.sample(smp, p);
}
kernel void r05(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(a0, p); o[1] = t0.sample(s2, p); o[2] = t0.sample(a1, p); o[3] = t0.sample(s1, p);
}
kernel void x06(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = s0; if (c & 1u) { w[0] = c; smp = s1; } else { w[1] = c; smp = s2; } o[0] = t0.sample(smp, p);
}
kernel void r06(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s2, p); o[1] = t0.sample(s1, p);
}
kernel void x07(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = s0; switch (c & 3u) { case 0: w[0] = 1; smp = s1; break; case 1: w[1] = 2; smp = a0; break; case 2: w[2] = 3; smp = s2; break; default: w[3] = 4; } o[0] = t0.sample(smp, p);
}
kernel void r07(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s1, p); o[1] = t0.sample(a0, p); o[2] = t0.sample(s2, p); o[3] = t0.sample(s0, p);
}
kernel void x08(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = a0; float4 acc = 0; for (uint i = 0; i < 4; i++) { acc += t0.sample(smp, p + float(i) * 0.3f); if ((c >> i) & 1u) { w[i] = i; smp = s1; } else if (i == 2) smp = s2; } o[0] = acc;
}
kernel void r08(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    uint smp = 0; float4 acc = 0; for (uint i = 0; i < 4; i++) { float2 u = p + float(i) * 0.3f; float4 v[3] = { t0.sample(a0, u), t0.sample(s1, u), t0.sample(s2, u) }; acc += v[smp]; if ((c >> i) & 1u) smp = 1; else if (i == 2) smp = 2; } o[0] = acc;
}
kernel void x09(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.sample(smp, p, level(1.0f));
}
kernel void r09(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s2, p, level(1.0f)); o[1] = t0.sample(s1, p, level(1.0f));
}
kernel void x10(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.sample(smp, p, gradient2d(float2(0.5f,0.0f), float2(0.0f,0.5f)));
}
kernel void r10(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s2, p, gradient2d(float2(0.5f,0.0f), float2(0.0f,0.5f))); o[1] = t0.sample(s1, p, gradient2d(float2(0.5f,0.0f), float2(0.0f,0.5f)));
}
kernel void x11(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.sample(smp, p, min_lod_clamp(1.0f));
}
kernel void r11(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s2, p, min_lod_clamp(1.0f)); o[1] = t0.sample(s1, p, min_lod_clamp(1.0f));
}
kernel void x12(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.sample(smp, p, int2(1,0));
}
kernel void r12(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s2, p, int2(1,0)); o[1] = t0.sample(s1, p, int2(1,0));
}
kernel void x13(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.sample(smp, p, level(0.0f), int2(-1,1));
}
kernel void r13(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s2, p, level(0.0f), int2(-1,1)); o[1] = t0.sample(s1, p, level(0.0f), int2(-1,1));
}
kernel void x14(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.gather(smp, p);
}
kernel void r14(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.gather(s2, p); o[1] = t0.gather(s1, p);
}
kernel void x15(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s2; o[0] = t0.gather(smp, p, int2(1,1), component::y);
}
kernel void r15(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.gather(s2, p, int2(1,1), component::y); o[1] = t0.gather(s1, p, int2(1,1), component::y);
}
kernel void x16(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? m1 : m0; o[0] = float4(dp.sample_compare(smp, q, 0.5f));
}
kernel void r16(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = float4(dp.sample_compare(m0, q, 0.5f)); o[1] = float4(dp.sample_compare(m1, q, 0.5f));
}
kernel void x17(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? m1 : m0; o[0] = float4(dp.sample_compare(smp, q, 0.5f, level(0)));
}
kernel void r17(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = float4(dp.sample_compare(m0, q, 0.5f, level(0))); o[1] = float4(dp.sample_compare(m1, q, 0.5f, level(0)));
}
kernel void x18(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? m1 : m0; o[0] = dp.gather_compare(smp, q, 0.5f);
}
kernel void r18(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = dp.gather_compare(m0, q, 0.5f); o[1] = dp.gather_compare(m1, q, 0.5f);
}
kernel void x19(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    texture2d<float> tex = (c & 1u) ? t1 : t0; o[0] = tex.sample(s1, p);
}
kernel void r19(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s1, p); o[1] = t1.sample(s1, p);
}
kernel void x20(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    texture2d<float> tex = (c & 1u) ? t1 : t0; o[0] = tex.read(uint2(c & 3u, 1u));
}
kernel void r20(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.read(uint2(c & 3u, 1u)); o[1] = t1.read(uint2(c & 3u, 1u));
}
kernel void x21(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    texture2d<float> tex = t0; if (c & 1u) { w[0] = c; tex = t1; } else { w[1] = c; } o[0] = tex.sample(s1, p);
}
kernel void r21(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s1, p); o[1] = t1.sample(s1, p);
}
kernel void x22(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    texture2d<float> tex = t0; if (c & 1u) { w[0] = c; tex = t1; } else { w[1] = c; } o[0] = tex.read(uint2(c & 3u, 2u));
}
kernel void r22(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.read(uint2(c & 3u, 2u)); o[1] = t1.read(uint2(c & 3u, 2u));
}
kernel void x23(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    texture2d<float> tex = (c & 1u) ? t1 : t0; sampler smp = (c & 2u) ? s1 : s0; o[0] = tex.sample(smp, p);
}
kernel void r23(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s0, p); o[1] = t1.sample(s0, p); o[2] = t0.sample(s1, p); o[3] = t1.sample(s1, p);
}
kernel void x24(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    sampler smp = (c & 1u) ? s1 : s0; o[0] = t0.sample(smp, p) + t1.sample(smp, q) * 10.0f;
}
kernel void r24(device float4 *o [[buffer(0)]], constant uint &c [[buffer(1)]], device uint *w [[buffer(2)]], texture2d<float> t0 [[texture(0)]], texture2d<float> t1 [[texture(1)]], depth2d<float> dp [[texture(2)]], texture2d<float, access::write> wt [[texture(3)]], sampler a0 [[sampler(0)]], sampler a1 [[sampler(1)]]) {
    constexpr sampler s0(filter::nearest, address::clamp_to_edge);
    constexpr sampler s1(filter::linear, address::repeat);
    constexpr sampler s2(filter::linear, address::clamp_to_zero);
    constexpr sampler s3(filter::nearest, address::mirrored_repeat);
    constexpr sampler m0(filter::nearest, compare_func::less);
    constexpr sampler m1(filter::linear, address::repeat, compare_func::greater);
    float2 p = float2(float(c) * 0.21f + 1.02f, 0.30f + float(c) * 0.11f);
    float2 q = float2(float(c) * 0.13f + 0.11f, 0.42f);
    o[0] = t0.sample(s0, p) + t1.sample(s0, q) * 10.0f; o[1] = t0.sample(s1, p) + t1.sample(s1, q) * 10.0f;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> o = [d newBufferWithLength:256 options:0], w = [d newBufferWithLength:64 options:0];
    id<MTLTexture> t[4];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatDepth32Float : MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:i < 2];
        D.usage = i == 3 ? MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; if (i == 2) D.storageMode = MTLStorageModePrivate; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 2; i++) for (int m = 0; m < 3; m++) { float px[64]; int s = 4 >> m;
        for (int k = 0; k < s * s * 4; k++) px[k] = (float)((k * 7 + i * 13 + m * 29) % 31);
        [t[i] replaceRegion:MTLRegionMake2D(0,0,s,s) mipmapLevel:m withBytes:px bytesPerRow:s * 16]; }
    { float z[16]; for (int k = 0; k < 16; k++) z[k] = (k * 5 % 16) / 16.0f; id<MTLBuffer> zb = [d newBufferWithBytes:z length:64 options:0];
      id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
      [b copyFromBuffer:zb sourceOffset:0 sourceBytesPerRow:16 sourceBytesPerImage:64 sourceSize:MTLSizeMake(4,4,1) toTexture:t[2] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
      [b endEncoding]; [cb commit]; [cb waitUntilCompleted]; }
    id<MTLSamplerState> sm[2];
    for (int i = 0; i < 2; i++) { MTLSamplerDescriptor *D = [MTLSamplerDescriptor new]; D.sAddressMode = D.tAddressMode = i ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeMirrorRepeat;
        D.minFilter = D.magFilter = i ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear; D.mipFilter = MTLSamplerMipFilterNearest; sm[i] = [d newSamplerStateWithDescriptor:D]; }
    for (int k = 0; k < (int)(sizeof T / sizeof *T); k++) {
        id<MTLComputePipelineState> p[2];
        for (int v = 0; v < 2; v++) p[v] = [d newComputePipelineStateWithFunction:[l newFunctionWithName:[NSString stringWithFormat:@"%c%s", v ? 'r' : 'x', T[k]]] error:&e];
        if (!p[0] || !p[1]) { bad++; printf("FAIL k%s pipeline %s: %s\n", T[k], p[0] ? "ref" : "x", e.localizedDescription.UTF8String); continue; }
        int fails = 0, differ = 0; float first[4];
        for (uint32_t c = 0; c < 8; c++) { float got[2][16];
            for (int v = 0; v < 2; v++) { memset(o.contents, 0, 256);
                id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p[v]];
                [x setBuffer:o offset:0 atIndex:0]; [x setBytes:&c length:4 atIndex:1]; [x setBuffer:w offset:0 atIndex:2]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
                for (int i = 0; i < 2; i++) [x setSamplerState:sm[i] atIndex:i];
                [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted]; memcpy(got[v], o.contents, 64); }
            float *want = got[1] + 4 * pick(k, c); n++;
            if (memcmp(got[0], want, 16)) { bad++; if (!fails++) printf("FAIL k%s c=%u got %g %g %g %g want %g %g %g %g\n", T[k], c, got[0][0], got[0][1], got[0][2], got[0][3], want[0], want[1], want[2], want[3]); }
            if (!c) memcpy(first, got[0], 16); else differ |= memcmp(first, got[0], 16) != 0; }
        printf("%s k%s%s\n", fails ? "BAD " : "ok  ", T[k], differ ? "" : " (constant)");
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

// txq6tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{574197u,106153908u},{591297u,110798308u},{608397u,115442708u},{625497u,120087108u}}},
{"q02",{{438544u,104761048u},{543144u,124543448u},{647744u,144325848u},{752344u,164108248u}}},
{"q03",{{173499u,49521588u},{238299u,74148788u},{303099u,98775988u},{367899u,123403188u}}},
{"q04",{{114644u,21789888u},{188244u,46417088u},{261844u,71044288u},{335444u,95671488u}}},
{"q05",{{17595u,4073080u},{43350u,10872804u},{23201u,6637448u},{17993u,4201010u}}},
{"q06",{{24088u,6283922u},{18250u,4500946u},{46612u,11953170u},{25944u,6873680u}}},
{"q07",{{344u,128u},{25844u,6280064u},{13844u,3324800u},{1500u,369408u}}},
{"q08",{{590u,144552u},{14566u,3223080u},{28710u,6424616u},{2054u,390952u}}},
{"q09",{{905773u,161883028u},{956473u,186270228u},{1007173u,210657428u},{1057873u,235044628u}}},
{"q10",{{1151320u,205328568u},{1202320u,233891768u},{1253320u,262454968u},{1304320u,291018168u}}},
{"q11",{{43981u,13713516u},{19498u,3522140u},{58615u,13688764u},{46462u,14614754u}}},
{"q12",{{44250u,11429172u},{40300u,7005382u},{48352u,15264614u},{43314u,10833988u}}},
{"q13",{{242362u,21790158u},{418594u,54325658u},{594826u,86861158u},{701333u,95906388u}}},
{"q14",{{22866u,3531328u},{42826u,6486720u},{1618u,206784u},{21010u,3162048u}}},
{"q15",{{186379u,18268922u},{498835u,53119942u},{886891u,114592962u},{1274515u,176148568u}}},
{"q16",{{287338u,57907400u},{493950u,126851114u},{700422u,195793866u},{839080u,255500360u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sn, float2((float(c) + 1.5f) / 8.0f, 0.3125f));
    uint4 h = t0.gather(sn, float2((float(c) + 3.0f) / 8.0f, 0.625f), int2(0, 0), component::x);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 8u + v[1] * 13u + v[2] * 16u + v[3] * 22u + w[0] * 22u + w[1] * 25u + w[2] * 30u + w[3] * 35u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 3u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sp, float2(float(c) + 2.0f, 4.0f));
    uint4 h = t0.gather(sp, float2(5.5f, float(c) + 1.5f), int2(0, 0), component::x);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 9u + v[1] * 15u + v[2] * 19u + v[3] * 27u + w[0] * 25u + w[1] * 27u + w[2] * 31u + w[3] * 39u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 4u;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sn, float2(0.0f, (float(c) + 2.5f) / 8.0f));
    uint4 h = t0.gather(sn, float2((float(c) + 4.5f) / 8.0f, 0.5625f), int2(0, 0), component::w);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 10u + v[1] * 17u + v[2] * 22u + v[3] * 32u + w[0] * 28u + w[1] * 29u + w[2] * 32u + w[3] * 43u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 5u;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sp, float2(8.0f, float(c) + 1.0f));
    uint4 h = t0.gather(sp, float2(float(c) + 0.5f, 6.5f), int2(0, 0), component::y);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 11u + v[1] * 19u + v[2] * 25u + v[3] * 37u + w[0] * 31u + w[1] * 31u + w[2] * 33u + w[3] * 47u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 6u;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sn, float2((float(c) + 0.5f) / 4.0f, 0.375f), c % 3u);
    uint4 h = t3.gather(sn, float2((float(c % 2u) + 1.0f) / 4.0f, 0.75f), (c + 1u) % 3u, int2(0, 0), component::x);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 12u + v[1] * 21u + v[2] * 28u + v[3] * 42u + w[0] * 34u + w[1] * 33u + w[2] * 34u + w[3] * 51u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 7u;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sp, float2(float(c) + 1.0f, 2.0f), (c + 2u) % 3u);
    uint4 h = t3.gather(sp, float2(0.5f, float(c) + 0.5f), c % 3u, int2(0, 0), component::x);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 13u + v[1] * 23u + v[2] * 31u + v[3] * 47u + w[0] * 37u + w[1] * 35u + w[2] * 35u + w[3] * 55u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 8u;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sn, float2(0.0f, (float(c) + 0.5f) / 4.0f), (2u * c) % 3u);
    uint4 h = t3.gather(sn, float2(0.5f, (float(c) + 1.0f) / 4.0f), (c + 1u) % 3u, int2(0, 0), component::z);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 14u + v[1] * 25u + v[2] * 34u + v[3] * 52u + w[0] * 40u + w[1] * 37u + w[2] * 36u + w[3] * 59u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 9u;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sp, float2(4.0f, float(c)), c % 3u);
    uint4 h = t3.gather(sp, float2(float(c) + 0.5f, 2.5f), (c + 2u) % 3u, int2(0, 0), component::w);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 15u + v[1] * 27u + v[2] * 37u + v[3] * 57u + w[0] * 43u + w[1] * 39u + w[2] * 37u + w[3] * 63u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 10u;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sn, float2((float(c) + 2.0f) / 8.0f, (6.0f - float(c)) / 8.0f), int2(0, 0), component::x);
    uint4 h = t0.gather(sn, float2(0.8125f, (float(c) + 0.5f) / 8.0f));
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 16u + v[1] * 29u + v[2] * 40u + v[3] * 62u + w[0] * 46u + w[1] * 41u + w[2] * 38u + w[3] * 67u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 11u;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sp, float2(float(c) + 2.5f, 6.5f - float(c)), int2(0, 0), component::x);
    uint4 h = t0.gather(sp, float2(1.0f, float(c) + 2.0f));
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 17u + v[1] * 31u + v[2] * 43u + v[3] * 67u + w[0] * 49u + w[1] * 43u + w[2] * 39u + w[3] * 71u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 12u;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sn, float2((float(c) + 1.0f) / 4.0f, 0.25f), c % 3u, int2(0, 0), component::x);
    uint4 h = t3.gather(sn, float2(0.625f, (float(c) + 0.5f) / 4.0f), (c + 2u) % 3u);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 18u + v[1] * 33u + v[2] * 46u + v[3] * 72u + w[0] * 52u + w[1] * 45u + w[2] * 40u + w[3] * 75u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 13u;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sp, float2(3.5f - float(c), float(c) + 0.5f), (c + 1u) % 3u, int2(0, 0), component::x);
    uint4 h = t3.gather(sp, float2(2.0f, 4.0f - float(c)), (2u * c + 1u) % 3u);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 19u + v[1] * 35u + v[2] * 49u + v[3] * 77u + w[0] * 55u + w[1] * 47u + w[2] * 41u + w[3] * 79u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 14u;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sn, float2(1.0f, (float(c) + 0.5f) / 8.0f));
    uint4 h = t3.gather(sn, float2((float(c) + 1.0f) / 4.0f, 0.0f), c % 3u);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 20u + v[1] * 37u + v[2] * 52u + v[3] * 82u + w[0] * 58u + w[1] * 49u + w[2] * 42u + w[3] * 83u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 15u;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sp, float2(0.0f, 4.0f - float(c)), (c + 1u) % 3u);
    uint4 h = t0.gather(sp, float2(float(c) + 1.5f, 3.5f), int2(0, 0), component::w);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 21u + v[1] * 39u + v[2] * 55u + v[3] * 87u + w[0] * 61u + w[1] * 51u + w[2] * 43u + w[3] * 87u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 16u;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sp(coord::pixel, address::clamp_to_edge, filter::nearest);
    uint4 g = t0.gather(sp, float2(float(c) + 0.5f, 2.0f * float(c) + 0.5f));
    uint4 h = t3.gather(sp, float2(3.0f - float(c), float(c) + 1.0f), (c + 2u) % 3u, int2(0, 0), component::x);
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 22u + v[1] * 41u + v[2] * 58u + v[3] * 92u + w[0] * 64u + w[1] * 53u + w[2] * 44u + w[3] * 91u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 17u;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sn(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint4 g = t3.gather(sn, float2((3.5f - float(c)) / 4.0f, (float(c) + 0.5f) / 4.0f), c % 3u, int2(0, 0), component::x);
    uint4 h = t0.gather(sn, float2((7.0f - float(c)) / 8.0f, (float(c) + 1.0f) / 8.0f));
    uint v[4];
    v[0] = g.x; v[1] = g.y; v[2] = g.z; v[3] = g.w;
    uint w[4];
    w[0] = h.x; w[1] = h.y; w[2] = h.z; w[3] = h.w;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            if (v[j] < v[i]) { uint t = v[i]; v[i] = v[j]; v[j] = t; }
            if (w[j] < w[i]) { uint t = w[i]; w[i] = w[j]; w[j] = t; }
        }
    }
    o[0] = v[0] * 23u + v[1] * 43u + v[2] * 61u + v[3] * 97u + w[0] * 67u + w[1] * 55u + w[2] * 45u + w[3] * 95u;
    o[1] = ((v[0] * 31u + v[1]) * 31u + v[2]) * 31u + v[3] + (((w[0] * 17u + w[1]) * 17u + w[2]) * 17u + w[3]) * 18u;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    id<MTLTexture> t[4]; uint32_t px[64]; __fp16 hp[64];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatRGBA16Float : MTLPixelFormatR32Uint width:i < 2 ? 8 : 4 height:i < 2 ? 8 : 4 mipmapped:NO];
        if (i == 3) { D.textureType = MTLTextureType2DArray; D.arrayLength = 3; } D.usage = i == 1 ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 64; i++) px[i] = i * 100 + 7; [t[0] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t[2] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    for (int z = 0; z < 3; z++) { for (int i = 0; i < 16; i++) px[i] = z * 100 + i; [t[3] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 slice:z withBytes:px bytesPerRow:16 bytesPerImage:64]; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256); memset(px, 0, sizeof px); [t[1] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

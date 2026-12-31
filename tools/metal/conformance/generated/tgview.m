// tgview: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{403769859u,1346978363u},{875374111u,1818582615u},{1346978363u,2290186867u},{1818582615u,2761791119u}}},
{"q02",{{3358759241u,2354073950u},{3007146327u,2672251230u},{2655533413u,2990428510u},{2303920499u,3308605790u}}},
{"q03",{{462366497u,153044u},{815607537u,169065u},{1168848577u,185086u},{1522089617u,201107u}}},
{"q04",{{73u,12u},{87u,26u},{101u,40u},{115u,54u}}},
{"q05",{{310u,232u},{338u,242u},{366u,252u},{394u,262u}}},
{"q06",{{30017u,20017u},{32017u,22017u},{34017u,24017u},{36017u,26017u}}},
{"q07",{{7017u,26017u},{14018u,19018u},{21019u,12019u},{28020u,5020u}}},
{"q08",{{20160u,10090u},{21167u,11097u},{22174u,12104u},{23181u,13111u}}},
{"q09",{{15017u,17u},{14117u,1117u},{13217u,2217u},{12317u,3317u}}},
{"q10",{{228u,904u},{351u,1016u},{495u,1128u},{660u,1240u}}},
{"q11",{{90404u,50907u},{50805u,50809u},{40905u,90507u},{50709u,40405u}}},
{"q12",{{28136u,60136u},{45153u,68136u},{65170u,76136u},{88187u,84136u}}},
{"q13",{{220u,1116u},{500u,1228u},{780u,1340u},{1060u,1452u}}},
{"q14",{{66650129u,590946129u},{263261129u,787557129u},{459872129u,984168129u},{656483129u,1180779129u}}},
{"q15",{{15017u,8034u},{16017u,14034u},{17017u,20034u},{18017u,26034u}}},
{"q16",{{20017u,3017u},{22017u,23017u},{24017u,4017u},{26017u,24017u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Mixed {
    ushort h;
    uchar x;
    uchar y;
};

struct Pair {
    uint x;
    uint y;
};

static uint sum_tg(threadgroup uint *p, uint n) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) {
        sum += p[i];
    }
    return sum;
}

static uint sum_uchar(threadgroup uchar *p, uint offset, uint n) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) {
        sum += uint(p[offset + i]);
    }
    return sum;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uchar tg[16];
    for (uint i = 0u; i < 16u; i++) {
        tg[i] = a[4u * c + i];
    }
    threadgroup uint *p = reinterpret_cast<threadgroup uint *>(tg);
    o[0] = p[0];
    o[1] = p[2];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[4];
    threadgroup uchar4 *p = reinterpret_cast<threadgroup uchar4 *>(tg);
    for (uint i = 0u; i < 4u; i++) {
        p[i] = uchar4(a[10u + i + c],
                      uchar(b[5u + i + c] & 255u),
                      uchar(50u + i * 10u + c),
                      uchar(200u - i * 20u - c));
    }
    o[0] = tg[c];
    o[1] = tg[3u - c];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Mixed tg[4];
    for (uint i = 0u; i < 4u; i++) {
        tg[i].h = ushort(b[10u + i + c]);
        tg[i].x = a[20u + i + c];
        tg[i].y = a[40u + 2u * i + c];
    }
    uint d = (c + 1u) & 3u;
    tg[d] = tg[c];
    o[0] = uint(tg[d].h) | (uint(tg[d].x) << 16u) | (uint(tg[d].y) << 24u);
    o[1] = uint(tg[d].h) + uint(tg[d].x) * 1000u + uint(tg[d].y);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float4 tg[4];
    for (uint i = 0u; i < 4u; i++) {
        tg[i] = float4(float(a[i + c]),
                       float(a[10u + i + c]) * 0.5f,
                       float(i + c) + 1.5f,
                       float(b[i + c] & 15u));
    }
    threadgroup float *p = reinterpret_cast<threadgroup float *>(tg);
    o[0] = uint(p[c * 4u + 1u] * 2.0f);
    o[1] = uint(p[(3u - c) * 4u + 2u] * 2.0f + p[c * 4u]);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup float3 tg[4];
    for (uint i = 0u; i < 4u; i++) {
        tg[i] = float3(float(a[30u + i + c]),
                       float(i * 3u + c) + 0.5f,
                       float(a[50u + i + c]) * 0.25f);
    }
    threadgroup float *p = reinterpret_cast<threadgroup float *>(tg);
    o[0] = uint(p[c * 4u] + p[c * 4u + 2u] * 4.0f);
    o[1] = uint(p[(3u - c) * 4u + 1u] * 2.0f + p[c * 4u]);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup ulong tg[4];
    for (uint i = 0u; i < 4u; i++) {
        tg[i] = (ulong(b[20u + i + c]) << 32u) | ulong(b[30u + i + c]);
    }
    threadgroup uint2 *p = reinterpret_cast<threadgroup uint2 *>(tg);
    uint2 v = p[c];
    o[0] = v.x;
    o[1] = v.y;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[4][8];
    for (uint r = 0u; r < 4u; r++) {
        for (uint col = 0u; col < 8u; col++) {
            tg[r][col] = b[r * 8u + col] + c;
        }
    }
    o[0] = tg[c][7u - c];
    o[1] = tg[3u - c][c + 2u];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup Pair tg[2];
    tg[0].x = b[10u + c];
    tg[0].y = uint(a[10u + c]);
    tg[1].x = b[20u + c];
    tg[1].y = uint(a[20u + c]);
    Pair tmp = tg[0];
    tg[0] = tg[1];
    tg[1] = tmp;
    o[0] = tg[0].x + tg[0].y;
    o[1] = tg[1].x + tg[1].y;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[16];
    for (uint i = 0u; i < 16u; i++) {
        tg[i] = b[i] + c * 100u;
    }
    for (uint i = 0u; i < 8u; i++) {
        uint tmp = tg[i];
        tg[i] = tg[15u - i];
        tg[15u - i] = tmp;
    }
    o[0] = tg[c];
    o[1] = tg[15u - c];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[16];
    for (uint i = 0u; i < 16u; i++) {
        tg[i] = uint(a[i + c]) + 1u;
    }
    for (uint i = 1u; i < 16u; i++) {
        tg[i] += tg[i - 1u];
    }
    o[0] = tg[7u + c];
    o[1] = tg[15];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint hist[8];
    for (uint i = 0u; i < 8u; i++) {
        hist[i] = 0u;
    }
    for (uint i = 0u; i < 48u; i++) {
        uint bin = uint(a[i + c * 10u]) >> 5u;
        hist[bin] = hist[bin] + 1u;
    }
    o[0] = hist[c] * 10000u + hist[(c + 3u) & 7u] * 100u + hist[(c + 5u) & 7u];
    o[1] = hist[7u - c] * 10000u + hist[(c + 1u) & 7u] * 100u + hist[(c + 2u) & 7u];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[16];
    for (uint i = 0u; i < 16u; i++) {
        tg[i] = b[i + c];
    }
    o[0] = sum_tg(tg, 8u + c);
    o[1] = sum_tg(tg + 4u, 8u);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uchar tg[32];
    for (uint i = 0u; i < 32u; i++) {
        tg[i] = a[i + c];
    }
    o[0] = sum_uchar(tg, c * 4u, 8u);
    o[1] = sum_uchar(tg, 16u + c, 8u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup ushort tg[16];
    for (uint i = 0u; i < 16u; i++) {
        tg[i] = ushort(b[i + c]);
    }
    threadgroup uint *p = reinterpret_cast<threadgroup uint *>(tg);
    o[0] = p[c];
    o[1] = p[4u + c];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[16];
    for (uint i = 0u; i < 16u; i++) {
        tg[i] = b[i + 2u * c];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = tg[15u - c];
    o[1] = tg[c] + tg[8u + c];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint2 tg[4];
    for (uint i = 0u; i < 4u; i++) {
        tg[i] = uint2(b[i + c], b[20u + i + c]);
    }
    threadgroup uint *p = reinterpret_cast<threadgroup uint *>(tg);
    o[0] = p[2u * c + 1u];
    o[1] = p[6u - c];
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

// num6: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4294954793u,4294967295u},{4294960982u,4294967295u},{4294964107u,4294967295u},{4294965686u,4294967295u}}},
{"q02",{{305419913u,2300193604u},{3513369672u,1150097052u},{3851494213u,575048651u},{1150097552u,287524388u}}},
{"q03",{{32u,320u},{1212u,42u},{816u,52u},{820u,62u}}},
{"q04",{{2147693512u,304062474u},{2160038511u,304062475u},{2172383511u,304062476u},{2184728510u,304062476u}}},
{"q05",{{4294953008u,4294967295u},{4294954669u,4294967295u},{4294955961u,4294967294u},{4294956995u,4294967289u}}},
{"q06",{{4294967057u,1983u},{4294967295u,983u},{4294967295u,0u},{4294967295u,0u}}},
{"q07",{{100017u,4294917279u},{101017u,4294916279u},{102017u,4294915279u},{103017u,4294914279u}}},
{"q08",{{3232u,7788u},{4343u,6677u},{5454u,5566u},{6565u,4455u}}},
{"q09",{{375u,375u},{500u,125u},{625u,875u},{750u,625u}}},
{"q10",{{4294962313u,2983u},{4294963313u,1983u},{4294964313u,983u},{4294965313u,4294967279u}}},
{"q11",{{4294967196u,80u},{4294967246u,10u},{140u,0u},{110u,50u}}},
{"q12",{{1983u,4294967023u},{983u,4294966023u},{17u,4294965023u},{1017u,4294964023u}}},
{"q13",{{4294967024u,268435471u},{268420201u,268436472u},{536842674u,268437472u},{805267147u,268438472u}}},
{"q14",{{102030u,0u},{112029u,8u},{122028u,16u},{132027u,24u}}},
{"q15",{{10200u,30040u},{100021u,300041u},{100022u,32042u},{100023u,300400u}}},
{"q16",{{2399141888u,2281701376u},{1325400064u,2680160256u},{788529152u,2279604224u},{520093696u,2479882240u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    int x = -100000 - int(b[c]);
    o[0] = uint(x >> (3 + int(c)));
    o[1] = uint(x >> 31);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint x = 0x12345678u + b[c];
    o[0] = rotate(x, c * 10u);
    o[1] = rotate(x, 31u - c);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint x = (c == 0u) ? 0u : (0x00F0F0F0u >> (c * 4u));
    uint y = (c == 0u) ? 0u : ((1u << (c + 3u)) | 0x80000000u);
    o[0] = popcount(x) * 100u + clz(x);
    o[1] = ctz(y) * 10u + popcount(y);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint x = 0xFFFFFFFFu - c;
    uint y = 0x80000000u + b[c] * 12345u;
    o[0] = mulhi(x, y);
    o[1] = mulhi(0x12345678u + c, 0xFEDCBA98u - c);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    int x = -100000 - int(b[c]);
    int d = 7 + int(c);
    o[0] = uint(x / d);
    o[1] = uint(x % d);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    o[0] = addsat(0xFFFFFF00u, b[c]);
    o[1] = subsat(2000u, b[c]);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    float f = 100000.0f + float(b[c]) + 0.75f;
    float g = -50000.25f - float(b[c]);
    o[0] = uint(int(f));
    o[1] = uint(int(g));
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    float x = 2.5f + float(c);
    float y = -2.5f - float(c);
    o[0] = uint(int(round(x)) * 1000 + int(floor(x)) * 100 + int(ceil(x)) * 10 + int(trunc(x)));
    o[1] = uint((int(round(y)) + 10) * 1000 + (int(floor(y)) + 10) * 100 + (int(ceil(y)) + 10) * 10 + (int(trunc(y)) + 10));
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    float x = 123.375f + float(c) * 0.125f;
    float y = -10.625f - float(c) * 0.25f;
    o[0] = uint(fract(x) * 1000.0f);
    o[1] = uint(fract(y) * 1000.0f);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    int x = -5000 + int(b[c]);
    int y = 3000 - int(b[c]);
    o[0] = uint(min(x, y));
    o[1] = uint(max(x, y));
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    int lo = -100 + int(c) * 50;
    int hi = 200 - int(c) * 30;
    int v = int(b[c]) - 1500;
    int w = 80 - int(c) * 70;
    o[0] = uint(clamp(v, lo, hi));
    o[1] = uint(clamp(w, lo, hi));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    o[0] = absdiff(b[c], 2000u);
    o[1] = absdiff(0xFFFFFF00u, b[c]);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    ulong p = ulong(0xFFFFFFF0u + c) * ulong(0x10000000u + b[c]);
    o[0] = uint(p);
    o[1] = uint(p >> 32);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    float x = 10.0f + float(c);
    float y = 30.0f - float(c);
    o[0] = uint(mix(x, y, 0.0f) * 10000.0f + mix(x, y, 0.5f) * 100.0f + mix(x, y, 1.0f));
    o[1] = uint(mix(-16.0f, 16.0f, float(c) * 0.25f) + 16.0f);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint4 v = uint4(10u + c, 20u + c, 30u + c, 40u + c);
    uint4 w = uint4(100u, 200u, 300u, 400u);
    bool4 mask = bool4(c == 0u, c >= 1u, (c & 1u) == 0u, c < 3u);
    uint4 r = select(w, v, mask);
    o[0] = r.x * 1000u + r.y;
    o[1] = r.z * 1000u + r.w;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint x = (1u << c) | 0x000000F0u;
    o[0] = reverse_bits(x);
    o[1] = reverse_bits(b[c]);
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

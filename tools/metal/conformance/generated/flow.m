// flow: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{103u,77u},{100u,1057u},{157u,2157u},{134u,3097u}}},
{"q02",{{6222u,8u},{5221u,7u},{8332u,10u},{7322u,9u}}},
{"q03",{{173u,1019u},{492u,3020u},{555u,5021u},{874u,7022u}}},
{"q04",{{85u,5u},{123u,6u},{168u,7u},{220u,8u}}},
{"q05",{{530u,700u},{585u,900u},{1023u,1400u},{1023u,1400u}}},
{"q06",{{480u,300u},{570u,400u},{660u,500u},{750u,600u}}},
{"q07",{{2545u,3919u},{2678u,3820u},{2545u,3919u},{2678u,3820u}}},
{"q08",{{20u,144u},{41u,153u},{31u,159u},{45u,167u}}},
{"q09",{{24u,1210u},{42u,2120u},{62u,3130u},{82u,4140u}}},
{"q10",{{22731u,2u},{22830u,3u},{23820u,4u},{33720u,0u}}},
{"q11",{{7u,238u},{45u,1038u},{90u,2038u},{142u,3038u}}},
{"q12",{{16640u,20u},{16896u,24u},{17152u,28u},{17408u,32u}}},
{"q13",{{0u,15360u},{2u,15362u},{2u,15362u},{4u,15364u}}},
{"q14",{{8070808u,708u},{8080909u,809u},{10091010u,910u},{10101110u,1110u}}},
{"q15",{{8101010u,100u},{11111111u,100u},{12141414u,100u},{12171414u,100u}}},
{"q16",{{1024u,1024u},{2047u,2047u},{2048u,2048u},{2048u,2049u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

static bool bump(thread uint &n) { n += 1u; return true; }
static uint add_to(thread uint &n, uint v) { n += v; return v; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0u;
    switch (c) {
        case 0u: x += 10u;
        case 1u: x += 20u; break;
        case 2u: x += 30u;
        default: x += 40u; break;
    }
    o[0] = x + uint(a[10u + c]);
    o[1] = x * 2u + b[c];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u, i = 0u;
    bool done = false;
    for (; i < 12u && !done; ++i) {
        switch ((i + c) & 3u) {
            case 0u: sum += 1u; break;
            case 1u: continue;
            case 2u: sum += 10u; break;
            default:
                sum += 100u;
                if (i >= 6u) done = true;
                break;
        }
        sum += 1000u;
    }
    o[0] = sum;
    o[1] = i;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint target = 10u + c * 17u;
    for (uint i = 0u; i < 8u; ++i) {
        for (uint j = 0u; j < 8u; ++j) {
            if (i * 8u + j == target) {
                o[0] = uint(a[target]) + i * 100u;
                o[1] = b[i] + j;
                return;
            }
        }
    }
    o[0] = 999u;
    o[1] = 999u;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint limit = 3u + c, i = 0u, sum = 0u;
    do {
        sum += uint(a[i]);
        ++i;
        if (i == 2u) limit += 3u;
        if (i == 5u) limit -= 1u;
    } while (i < limit);
    o[0] = sum;
    o[1] = i;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u, v = 0u, i = 0u;
    for (; i < 20u; ++i) {
        sum += uint(a[i]);
        if (i == 5u) { v = 900u; break; }
        if (i == 2u + c * 2u) { v = 500u; break; }
    }
    o[0] = sum + v;
    o[1] = i * 100u + v;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[6] = {10u, 20u, 30u, 40u, 50u, 60u};
    uint sel = c + 2u;
    if (sel == 0u) v[0] = 100u;
    else if (sel == 1u) v[1] = 200u;
    else if (sel == 2u) v[2] = 300u;
    else if (sel == 3u) v[3] = 400u;
    else if (sel == 4u) v[4] = 500u;
    else v[5] = 600u;
    o[0] = v[0] + v[1] + v[2] + v[3] + v[4] + v[5];
    o[1] = v[sel];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 10;
    uint idx = 30u, sum = 0u;
    for (uint i = 0u; i < 6u; ++i) {
        if ((i + c) & 1u) {
            uint old = uint(p - a);
            p = a + idx;
            idx = old;
        }
        sum += uint(*p) * 2u + uint(a[idx]);
        p += 1;
        idx += 2u;
    }
    o[0] = sum;
    o[1] = uint(p - a) * 100u + idx;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 0u;
    bool x = (c > 0u) && bump(n);
    bool y = (c > 1u) || bump(n);
    bool z = (c == 3u) && bump(n);
    bool w = (c == 0u) || bump(n);
    o[0] = n * 10u + (x ? 1u : 0u) + (y ? 2u : 0u) + (z ? 4u : 0u) + (w ? 8u : 0u);
    o[1] = n + uint(a[20u + c]);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 0u;
    uint x = (c < 2u) ? ((c == 0u) ? add_to(n, 10u) : add_to(n, 20u))
                      : ((c == 2u) ? add_to(n, 30u) : add_to(n, 40u));
    uint y = (x > 15u) ? add_to(n, 1u) : add_to(n, 2u);
    o[0] = x + y + n;
    o[1] = n * 100u + x;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint state = c, sum = 0u;
    for (uint step = 0u; step < 12u; ++step) {
        switch (state) {
            case 0u: sum += 1u;     state = 1u; break;
            case 1u: sum += 10u;    state = 2u; break;
            case 2u: sum += 100u;   state = 3u; break;
            case 3u: sum += 1000u;  state = 4u; break;
            default: sum += 10000u; state = 0u; break;
        }
        sum += uint(a[step]);
    }
    o[0] = sum;
    o[1] = state;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 7u, i = 0u;
    for (; i < c; ++i) {
        s[i] = a[5u + i];
        sum += uint(a[5u + i]);
    }
    o[0] = sum;
    o[1] = uint(s[0]) + i * 1000u;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half h = half(1.5f) + half(float(c)) * half(0.25f);
    h = h * half(2.0f) - half(0.5f);
    o[0] = uint(as_type<ushort>(h));
    o[1] = uint(h * half(8.0f));
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float f = 1.0f + float(2u * c + 1u) * (1.0f / 2048.0f);
    half h = half(f);
    float g = float(h);
    o[0] = uint((g - 1.0f) * 1024.0f);
    o[1] = uint(as_type<ushort>(h));
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = -2.5f + float(c);
    int p0 = int(rint(x)) + 10;
    int p1 = int(floor(x)) + 10;
    int p2 = int(ceil(x)) + 10;
    int p3 = int(trunc(x)) + 10;
    o[0] = uint(((p0 * 100 + p1) * 100 + p2) * 100 + p3);
    o[1] = uint((int(round(x)) + 10) * 100 + (int(x) + 10));
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float x = -0.5f + float(c) * 0.75f;
    int p0 = int(fmin(x, 0.5f) * 4.0f) + 10;
    int p1 = int(fmax(x, 0.0f) * 4.0f) + 10;
    int p2 = int(clamp(x, 0.0f, 1.0f) * 4.0f) + 10;
    int p3 = int(saturate(x) * 4.0f) + 10;
    float nanv = as_type<float>(0x7fc00000u);
    o[0] = uint(((p0 * 100 + p1) * 100 + p2) * 100 + p3);
    o[1] = (isnan(nanv) ? 100u : 0u) + (isnan(x) ? 10u : 0u);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int vals[4] = {1024, 2047, 2048, 2049};
    int v = vals[c];
    o[0] = uint(int(half(v)));
    o[1] = uint(v);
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

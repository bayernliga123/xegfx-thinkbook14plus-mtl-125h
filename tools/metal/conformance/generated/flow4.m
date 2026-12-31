// flow4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{418u,101u},{498u,111u},{1533u,200u},{1683u,210u}}},
{"q02",{{730u,10u},{1071u,14u},{1095u,15u},{1168u,16u}}},
{"q03",{{3453u,3u},{3516u,3u},{3495u,3u},{3474u,3u}}},
{"q04",{{120119u,7u},{63102u,6u},{69102u,6u},{75102u,6u}}},
{"q05",{{5827u,305u},{8667u,405u},{9971u,505u},{12299u,605u}}},
{"q06",{{0u,0u},{1u,0u},{437u,5u},{546u,6u}}},
{"q07",{{462u,7u},{511u,7u},{560u,7u},{609u,7u}}},
{"q08",{{10u,120u},{1000u,121u},{4017u,213u},{3000u,123u}}},
{"q09",{{116u,17u},{217u,31u},{113u,31u},{103u,31u}}},
{"q10",{{106u,62u},{109u,90u},{112u,118u},{115u,146u}}},
{"q11",{{73u,10u},{143u,20u},{213u,30u},{27u,40u}}},
{"q12",{{34u,2u},{318u,8u},{336u,7u},{329u,7u}}},
{"q13",{{345u,10u},{418u,11u},{498u,12u},{585u,13u}}},
{"q14",{{403u,4u},{110u,1u},{317u,3u},{1023u,9u}}},
{"q15",{{228u,3u},{258u,2u},{228u,0u},{218u,2u}}},
{"q16",{{56204u,512u},{51225u,612u},{45253u,712u},{38288u,812u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };
struct Machine { uint state; uint score; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint i = 0u;
    bool found = false;
    for (; i < 100u; i++) {
        sum += uint(a[i]);
        if (c < 2u && i == 10u + c) { found = true; break; }
        if (i == 18u + c) { break; }
    }
    Pair r{sum, i * 10u + (found ? 1u : 0u)};
    o[0] = r.x;
    o[1] = r.y;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u;
    uint sum = 0u;
    uint count = 0u;
    do {
        i++;
        if (i % (c + 2u) == 0u) continue;
        sum += uint(a[i]);
        count++;
    } while (i < 20u);
    o[0] = sum;
    o[1] = count;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint hits = 0u;
    for (uint i = 0u; i < 12u; i++) {
        switch ((i + c) % 4u) {
            case 0u:
                sum += uint(a[i]);
                // fall through
            case 1u:
                sum += 10u;
                break;
            case 2u:
                sum += 100u;
                hits++;
                break;
            default:
                sum += 1000u;
                break;
        }
    }
    o[0] = sum;
    o[1] = hits;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint count = 0u;
    for (uint step = 1u, i = c; i < 64u; i += step, step *= 2u) {
        sum += b[i];
        count++;
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint outer = 0u;
    uint inner = 0u;
    bool done = false;
    for (uint i = 0u; i < 16u; i++) {
        if (done) break;
        for (uint j = 0u; j < 16u; j++) {
            sum += uint(a[i * 16u + j]);
            if (i == 3u + c && j == 5u) {
                done = true;
                outer = i;
                inner = j;
                break;
            }
        }
    }
    o[0] = sum;
    o[1] = outer * 100u + inner;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = c > 1u ? c + 3u : 0u;
    uint sum = 0u;
    uint count = 0u;
    for (uint i = 0u; i < n; i++) {
        sum += uint(a[10u + i]);
        count++;
    }
    o[0] = sum + c;
    o[1] = count;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + c;
    device const uchar *end = a + 20u + c;
    uint sum = 0u;
    uint count = 0u;
    while (p < end) {
        sum += uint(*p);
        count++;
        p += 3;
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = 10u + c;
    o[1] = 20u + c;
    if (c > 0u) {
        if (c > 1u) {
            if (c == 2u) {
                o[0] = 2000u + b[c];
                o[1] = uint(a[30]);
                return;
            }
            o[0] = 3000u;
        } else {
            o[0] = 1000u;
        }
    }
    o[1] += 100u;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0u;
    uint y = 0u;
    bool r1 = (c > 0u) && (++x > 0u);
    bool r2 = (c == 3u) || (++y > 0u);
    bool r3 = (c < 2u) && (++x > 0u);
    o[0] = x * 100u + y * 10u + (r1 ? 1u : 0u) + (r2 ? 2u : 0u) + (r3 ? 4u : 0u);
    o[1] = uint(a[x + y + c]);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u;
    uint t = 0u;
    uint v = (i = c + 2u, t += uint(a[i]), i *= 3u, t += uint(a[i]), i + 100u);
    o[0] = v;
    o[1] = t;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v = b[c] < 100u ? 10u
           : b[c] < 1500u ? 20u
           : b[c] < 2500u ? 30u
           : b[c] < 3500u ? 40u
           : 50u;
    o[0] = uint(a[v]);
    o[1] = v;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v = b[c];
    uint sum = 0u;
    uint count = 0u;
    uint pos = 0u;
    while (v != 0u) {
        if ((v & 1u) != 0u) {
            sum += uint(a[pos]);
            count++;
        }
        v >>= 1u;
        pos++;
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint count = 0u;
    for (uint i = 10u + c; i > 0u; i--) {
        sum += uint(a[i - 1u]);
        count++;
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v = 0u;
    switch (uint(a[c]) % 5u) {
        case 0u:
            v = 100u;
            break;
        default:
            v = 999u;
            break;
        case 2u:
            v = 300u;
            break;
        case 3u:
            v = 400u;
            break;
    }
    o[0] = v + uint(a[c]);
    o[1] = v / 100u;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Machine m{0u, 0u};
    for (uint step = 0u; step < 12u; step++) {
        uint inp = uint(a[step + c]) & 3u;
        switch (m.state) {
            case 0u:
                m.state = inp == 0u ? 1u : 2u;
                break;
            case 1u:
                m.state = (1u + inp) & 3u;
                break;
            case 2u:
                m.state = inp < 2u ? 3u : 0u;
                break;
            default:
                m.state = (inp + 3u) & 3u;
                break;
        }
        m.score += m.state * 10u + inp;
    }
    o[0] = m.score;
    o[1] = m.state;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u;
    uint sum = 0u;
    for (; i < 5u + c; i++) {
        sum += uint(a[i]);
    }
    uint mid = i;
    for (; i < 12u; i++) {
        sum += b[i];
    }
    o[0] = sum;
    o[1] = mid * 100u + i;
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

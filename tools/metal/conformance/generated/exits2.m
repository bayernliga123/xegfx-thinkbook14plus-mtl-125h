// exits2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1234u,51u},{2090u,1107u},{3202u,2019u},{4314u,3031u}}},
{"q02",{{18u,16u},{1019u,1019u},{2020u,2018u},{3021u,3021u}}},
{"q03",{{474u,12474u},{554u,13554u},{641u,14641u},{735u,15735u}}},
{"q04",{{952u,7199u},{795u,6185u},{837u,6192u},{879u,6199u}}},
{"q05",{{21119u,707u},{28136u,808u},{36153u,909u},{45170u,1010u}}},
{"q06",{{39156u,10u},{35170u,10u},{30191u,10u},{24219u,10u}}},
{"q07",{{1000u,1000u},{6017u,6018u},{1000u,1002u},{8017u,8020u}}},
{"q08",{{15u,24u},{20u,34u},{25u,44u},{50u,144u}}},
{"q09",{{228u,6u},{315u,7u},{416u,8u},{531u,9u}}},
{"q10",{{24056u,3u},{27056u,3u},{30056u,3u},{33056u,3u}}},
{"q11",{{36u,8u},{45u,9u},{55u,10u},{66u,11u}}},
{"q12",{{100u,0u},{117u,11u},{1117u,12u},{1134u,22u}}},
{"q13",{{12437u,3008u},{12444u,9u},{12510u,1010u},{22627u,3011u}}},
{"q14",{{612u,8u},{783u,9u},{975u,10u},{1188u,11u}}},
{"q15",{{11u,33u},{30u,90u},{310u,930u},{4010u,12030u}}},
{"q16",{{7u,2u},{5007u,3u},{5000u,3u},{105000u,7u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };

static uint find_pair(device const uchar *a, uint c) {
    for (uint i = 0u; i < 8u; i++)
        for (uint j = 0u; j < 8u; j++)
            if (i * 2u + j == 9u + c * 2u)
                return i * 1000u + j * 10u + uint(a[i * 16u + j]);
    return 9999u;
}

static Pair classify(device const uint *b, uint c) {
    if (c == 0u) return Pair{b[0], 1u};
    else if (c == 1u) return Pair{b[1], 2u};
    else if (c == 2u) return Pair{b[2], 3u};
    return Pair{b[3], 4u};
}

static bool keep(uint n, uint c) { return n < 6u + c; }

static bool bump(thread uint &x, thread uint &y, uint c) {
    x += 7u + c;
    y += 3u;
    return x < y;
}

static uint add_to(thread uint &x, uint d) {
    x += d;
    return x;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint r = find_pair(a, c);
    o[0] = r;
    o[1] = b[c] + r % 100u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p = classify(b, c);
    o[0] = p.x + p.y;
    o[1] = p.x ^ p.y;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u, acc = 0u;
    for (; i < 20u; i++) {
        if (i == 3u + c) continue;
        if (i == 12u + c) break;
        acc += uint(a[i]);
    }
    o[0] = acc;
    o[1] = i * 1000u + acc;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 0u, acc = 0u, v = 0u;
    do {
        v = uint(a[10u + n * 3u + c]);
        acc += v;
        n++;
    } while (v < 180u && n < 10u);
    o[0] = acc;
    o[1] = n * 1000u + v;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint bound = 5u + c, acc = 0u, i = 0u;
    for (; i < bound; i++) {
        acc += b[i];
        if (i == 2u) bound += 3u;
        if (i == 6u) bound -= 1u;
    }
    o[0] = acc;
    o[1] = bound * 100u + i;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u, acc = 0u;
    while (i < 4u + c) { acc += uint(a[i]); i++; }
    while (i < 10u) { acc += b[i]; i++; }
    o[0] = acc;
    o[1] = i;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v = 1000u;
    if ((uint(a[20u + c]) & 1u) == 0u) v = b[5u + c];
    o[0] = v;
    o[1] = v + c;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool done = false;
    uint acc = 0u, fi = 0u, fj = 0u, fk = 0u;
    for (uint i = 0u; i < 5u && !done; i++)
        for (uint j = 0u; j < 5u && !done; j++)
            for (uint k = 0u; k < 5u; k++) {
                acc++;
                if (i + j + k == 6u + c) {
                    fi = i; fj = j; fk = k; done = true; break;
                }
            }
    o[0] = acc;
    o[1] = fi * 100u + fj * 10u + fk;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 0u, acc = 0u;
    while (keep(n, c)) {
        acc += uint(a[n * 2u]);
        n++;
    }
    o[0] = acc;
    o[1] = n;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 10u + c, y = 50u;
    bool f1 = bump(x, y, c);
    bool f2 = bump(x, y, c);
    o[0] = x * 1000u + y;
    o[1] = (f1 ? 1u : 0u) + (f2 ? 2u : 0u);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint st[16];
    uint sp = 0u, n = 8u + c, acc = 0u;
    while (n > 0u) { st[sp++] = n; n--; }
    uint pushes = sp;
    while (sp > 0u) { sp--; acc += st[sp]; }
    o[0] = acc;
    o[1] = pushes;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = c, pos = 0u, acc = 100u, cnt = 0u;
    while (x != 0u) {
        if ((x & 1u) != 0u) { acc += b[pos]; cnt++; }
        x >>= 1u;
        pos++;
    }
    o[0] = acc;
    o[1] = cnt * 10u + pos;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint state = 0u, acc = 0u, steps = 8u + c;
    for (uint step = 0u; step < steps; step++) {
        switch (state) {
            case 0u: acc += uint(a[step]); state = 1u; break;
            case 1u: acc += 100u; state = 2u;
            case 2u: acc += b[step]; state = 3u; break;
            default: acc += 7u; state = 0u; break;
        }
    }
    o[0] = acc;
    o[1] = state * 1000u + steps;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i, acc;
    for (i = 0u, acc = 0u; i < 8u + c; acc += uint(a[i * 3u]), i++) {}
    o[0] = acc;
    o[1] = i;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v = 10u;
    uint r = c == 0u ? add_to(v, 1u) :
             c == 1u ? add_to(v, 20u) :
             c == 2u ? add_to(v, 300u) : add_to(v, 4000u);
    o[0] = r;
    o[1] = v * 2u + r;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 0u, y = 0u;
    bool p = (c >= 1u) && (add_to(x, 5u) > 0u);
    bool q = (c >= 2u) || (add_to(y, 7u) > 0u);
    bool r = (c == 3u) && (add_to(x, 100u) > 0u);
    o[0] = x * 1000u + y;
    o[1] = (p ? 1u : 0u) + (q ? 2u : 0u) + (r ? 4u : 0u);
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

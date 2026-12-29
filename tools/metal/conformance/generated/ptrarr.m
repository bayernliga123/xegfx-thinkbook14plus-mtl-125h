// ptrarr: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{403769859u,1346978363u},{1017u,3017u},{1346978363u,2290186867u},{3017u,5017u}}},
{"q02",{{1346978363u,2761791119u},{2017u,5017u},{1818582615u,3233395371u},{1346978363u,2761791119u}}},
{"q03",{{66u,33u},{606u,304u},{6006u,3005u},{7070u,24u}}},
{"q04",{{403770876u,875374128u},{875376128u,1346979380u},{1346981380u,1818584632u},{1818586632u,2290189884u}}},
{"q05",{{10085u,40255u},{15085u,55255u},{20085u,70255u},{25085u,85255u}}},
{"q06",{{1017u,403769859u},{1346978363u,1017u},{3017u,1346978363u},{2290186867u,3017u}}},
{"q07",{{285426472u,1884654450u},{1211794224u,3771076690u},{2155004472u,1362532402u},{3098214976u,3248955410u}}},
{"q08",{{1017u,1346978363u},{2017u,1818582615u},{1818582615u,4017u},{2290186867u,5017u}}},
{"q09",{{403769859u,1818582615u},{17u,3017u},{1346978363u,2761791119u},{8017u,11017u}}},
{"q10",{{454232835u,993209123u},{1397441339u,1936417627u},{2340649843u,2879626131u},{3283858347u,3822834635u}}},
{"q11",{{2017u,875374111u},{1346978363u,6017u},{7017u,2290186867u},{2761791119u,1017u}}},
{"q12",{{1034u,2051u},{5034u,8051u},{9034u,14051u},{13034u,20051u}}},
{"q13",{{403769859u,2290186867u},{1017u,5017u},{1346978363u,3233395371u},{3017u,7017u}}},
{"q14",{{1001700u,601700u},{1382380u,822380u},{1763060u,1043060u},{2143740u,1263740u}}},
{"q15",{{2017u,3017u},{1818582615u,2290186867u},{4017u,5017u},{2761791119u,3233395371u}}},
{"q16",{{110u,1140u},{1201u,1612u},{132u,1364u},{1403u,1836u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct TwoPtr {
    device uint *p;
    device uint *q;
};

struct Span {
    device const uint *p;
    uint n;
};

struct Item {
    uint x;
    uint y;
};

constant uint TAB0[4] = {11u, 22u, 33u, 44u};
constant uint TAB1[4] = {101u, 202u, 303u, 404u};
constant uint TAB2[4] = {1001u, 2002u, 3003u, 4004u};
constant uint TAB3[4] = {7u, 70u, 700u, 7000u};

static uint2 sum_two(TwoPtr t, uint i) {
    return uint2(t.p[i] + t.q[i + 1u], t.p[i + 1u] + t.q[i]);
}

static device const uint *pick_ptr(device const uint *p0, device const uint *p1, uint i) {
    device const uint *arr[4] = {p0, p1, p0 + 2, p1 + 8};
    return arr[i];
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *aw = reinterpret_cast<device uint *>(const_cast<device uchar *>(a));
    device uint *bw = const_cast<device uint *>(b);
    device uint *p[2] = {aw, bw};
    uint i = c & 1u;
    o[0] = p[i][c];
    o[1] = p[i][c + 2u];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *aw = reinterpret_cast<device uint *>(const_cast<device uchar *>(a));
    device uint *bw = const_cast<device uint *>(b);
    device uint *a4 = reinterpret_cast<device uint *>(const_cast<device uchar *>(a + 4));
    device uint *p[3] = {aw, bw, a4};
    uint i = c % 3u;
    o[0] = p[i][2];
    o[1] = p[i][5];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    const constant uint *tabs[4] = {&TAB0[0], &TAB1[0], &TAB2[0], &TAB3[0]};
    o[0] = tabs[c][1] + tabs[c][3];
    o[1] = tabs[c][0] * 3u + c;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TwoPtr t;
    t.p = reinterpret_cast<device uint *>(const_cast<device uchar *>(a));
    t.q = const_cast<device uint *>(b);
    uint2 r = sum_two(t, c);
    o[0] = r.x;
    o[1] = r.y;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Span sp;
    sp.p = b + c;
    sp.n = 5u;
    uint sum = 0u;
    uint weighted = 0u;
    for (uint i = 0u; i < sp.n; i++) {
        sum += sp.p[i];
        weighted += (i + 1u) * sp.p[i];
    }
    o[0] = sum;
    o[1] = weighted;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *aw = reinterpret_cast<device uint *>(const_cast<device uchar *>(a));
    device uint *bw = const_cast<device uint *>(b);
    device uint *p[2] = {aw, bw};
    device uint *tmp = p[0];
    p[0] = p[1];
    p[1] = tmp;
    uint i = c & 1u;
    o[0] = p[i][c + 1u];
    o[1] = p[1u - i][c];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *aw = reinterpret_cast<device const uint *>(a);
    device const uint *p[4] = {aw, b, aw + 8, b + 20};
    uint sum = 0u;
    uint weighted = 0u;
    for (uint i = 0u; i < 4u; i++) {
        sum += p[i][c];
        weighted += (i + 1u) * p[i][c + 1u];
    }
    o[0] = sum;
    o[1] = weighted;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *aw = reinterpret_cast<device const uint *>(a);
    device const uint *p[2];
    if (c < 2u) {
        p[0] = b + c;
        p[1] = aw + c;
    } else {
        p[0] = aw + c;
        p[1] = b + c;
    }
    o[0] = p[0][1];
    o[1] = p[1][2];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *aw = reinterpret_cast<device const uint *>(a);
    device const uint *chosen = pick_ptr(aw, b, c);
    o[0] = chosen[0];
    o[1] = chosen[3];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uchar *p[4] = {s, s + 16, s + 32, s + 48};
    device uchar *chosen = p[c];
    for (uint i = 0u; i < 8u; i++) {
        chosen[i] = uchar(a[c * 8u + i] + uchar(i));
    }
    uint base = c * 16u;
    o[0] = uint(s[base]) | (uint(s[base + 1u]) << 8u) |
           (uint(s[base + 2u]) << 16u) | (uint(s[base + 3u]) << 24u);
    o[1] = uint(s[base + 4u]) | (uint(s[base + 5u]) << 8u) |
           (uint(s[base + 6u]) << 16u) | (uint(s[base + 7u]) << 24u);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *aw = reinterpret_cast<device const uint *>(a);
    device const uint *src[4] = {b, aw, b + 5, aw + 3};
    device const uint *dst[4];
    for (uint i = 0u; i < 4u; i++) {
        dst[i] = src[i];
    }
    o[0] = dst[c][2];
    o[1] = dst[(c + 1u) & 3u][1];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const Item *base = reinterpret_cast<device const Item *>(b);
    device const Item *items[4] = {base, base + 1, base + 2, base + 3};
    device const Item *chosen = items[c];
    o[0] = chosen->x + chosen->y;
    o[1] = chosen->y * 2u + chosen->x;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *aw = reinterpret_cast<device const uint *>(a);
    device const uint *p[2] = {aw, b};
    device const uint *chosen = (c & 1u) ? p[1] : p[0];
    o[0] = chosen[c];
    o[1] = chosen[c + 4u];
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *w[4] = {b, b + 4, b + 8, b + 12};
    uint dot[4] = {0u, 0u, 0u, 0u};
    for (uint g = 0u; g < 4u; g++) {
        for (uint j = 0u; j < 4u; j++) {
            dot[g] += w[g][j] * (j + 1u + c);
        }
    }
    o[0] = dot[0] + 2u * dot[1] + 3u * dot[2] + 4u * dot[3];
    o[1] = 4u * dot[0] + 3u * dot[1] + 2u * dot[2] + dot[3];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *aw = reinterpret_cast<device const uint *>(a);
    device const uint *p[2] = {b, aw};
    device const uint *chosen = p[c & 1u];
    for (uint i = 0u; i < c + 2u; i++) {
        chosen++;
    }
    o[0] = chosen[0];
    o[1] = chosen[1];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg0[8];
    threadgroup uint tg1[8];
    for (uint i = 0u; i < 8u; i++) {
        tg0[i] = 100u + i * 10u + c;
        tg1[i] = 1000u + i * 100u + c;
    }
    threadgroup uint *p[2] = {&tg0[0], &tg1[0]};
    uint i = c & 1u;
    o[0] = p[i][c + 1u];
    o[1] = p[i][c + 4u] + p[1u - i][c];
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

// slots: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{17u,1017u},{1017u,2017u},{12017u,13017u},{13017u,14017u}}},
{"q02",{{17u,20017u},{21017u,1017u},{2017u,22017u},{23017u,3017u}}},
{"q03",{{30017u,30017u},{20017u,21017u},{10017u,12017u},{17u,3017u}}},
{"q04",{{5017u,15017u},{16017u,5017u},{7017u,15017u},{18017u,5017u}}},
{"q05",{{126102u,3017u},{132102u,4017u},{138102u,5017u},{144102u,6017u}}},
{"q06",{{71u,249u},{334u,225u},{342u,201u},{350u,177u}}},
{"q07",{{6068u,404017u},{14068u,406017u},{22068u,408017u},{30068u,410017u}}},
{"q08",{{10034u,12u},{32034u,23u},{24034u,31u},{16034u,12u}}},
{"q09",{{5024u,15124u},{6024u,16124u},{7024u,17124u},{8024u,18124u}}},
{"q10",{{30017u,31017u},{999u,3017u},{32017u,33017u},{33017u,34017u}}},
{"q11",{{10017u,20017u},{11017u,21017u},{12017u,22017u},{13017u,23017u}}},
{"q12",{{21017u,1017u},{2017u,11017u},{13017u,21017u},{24017u,1017u}}},
{"q13",{{231u,24u},{273u,31u},{315u,38u},{357u,45u}}},
{"q14",{{20553u,87u},{1017u,0u},{24151u,101u},{3017u,0u}}},
{"q15",{{1034u,17u},{63034u,31017u},{5034u,2017u},{67034u,33017u}}},
{"q16",{{40017u,45017u},{41017u,46017u},{42017u,47017u},{43017u,48017u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Ptr1 { device const uint *p; };
struct Ptr2 { device const uint *p; device const uint *q; };
struct UPtr { device const uchar *p; };
struct Cursor { device const uint *p; uint n; };

static uint advance_cursor(thread Cursor &cur) {
    uint v = *cur.p;
    cur.p++;
    cur.n++;
    return v;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Ptr1 x;
    x.p = b + c;
    if (c >= 2u) x.p = b + 10u + c;
    o[0] = *x.p;
    o[1] = x.p[1];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Ptr2 x;
    x.p = b + c;
    x.q = b + 20u + c;
    if ((c & 1u) != 0u) {
        device const uint *t = x.p;
        x.p = x.q;
        x.q = t;
    }
    o[0] = *x.p;
    o[1] = *x.q;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *ps[4] = {b, b + 10u, b + 20u, b + 30u};
    uint idx = uint(a[c]) & 3u;
    o[0] = *ps[idx];
    o[1] = ps[idx][c];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *ps[2] = {b + 5u, b + 15u};
    uint idx = (b[c] / 1000u) & 1u;
    o[0] = ps[idx][c];
    o[1] = *ps[1u - idx];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + c;
    device const uint *q = b + 40u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += *p;
        p++;
        device const uint *t = p;
        p = q;
        q = t;
    }
    o[0] = sum;
    o[1] = *p;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += uint(*p);
        p++;
        if (i == 3u) p = (device const uchar *)b + c * 4u;
    }
    o[0] = sum;
    o[1] = uint(*p);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cursor cur;
    cur.p = b + c * 2u;
    cur.n = 0u;
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) sum += advance_cursor(cur);
    o[0] = sum;
    o[1] = cur.n * 100000u + *cur.p;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cursor cs[3];
    for (uint i = 0u; i < 3u; i++) {
        cs[i].p = b + i * 10u + c;
        cs[i].n = i;
    }
    uint idx = c % 3u;
    uint nxt = (idx + 1u) % 3u;
    o[0] = advance_cursor(cs[idx]) + advance_cursor(cs[nxt]);
    o[1] = cs[idx].n * 10u + cs[nxt].n;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cursor orig;
    orig.p = b + 5u + c;
    orig.n = 7u;
    Cursor copy = orig;
    copy.p += 10u;
    copy.n += 100u;
    o[0] = *orig.p + orig.n;
    o[1] = *copy.p + copy.n;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = nullptr;
    if (c != 1u) p = b + 30u + c;
    o[0] = (p == nullptr) ? 999u : *p;
    if (p == nullptr) p = b + 2u;
    o[1] = p[1];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Ptr2 x;
    x.p = b;
    x.q = b + 50u;
    for (uint i = 0u; i < 4u; i++) {
        if (i == c) x.p = b + 10u + i;
        if (i == 2u) x.q = b + 20u + c;
    }
    o[0] = *x.p;
    o[1] = *x.q;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *ps[3] = {b + 1u, b + 11u, b + 21u};
    uint idx = b[c] % 3u;
    o[0] = ps[idx][c];
    o[1] = *ps[(idx + 1u) % 3u];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 16u; i++) s[i] = uchar(a[i] + 1u);
    device const uchar *p = a + c;
    device const uchar *q = s + 8u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += uint(*p);
        p++;
        device const uchar *t = p;
        p = q;
        q = t;
    }
    o[0] = sum;
    o[1] = uint(*p);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    UPtr x;
    x.p = a + 10u + c;
    if ((c & 1u) != 0u) x.p = (device const uchar *)b + c * 4u;
    o[0] = uint(x.p[0]) + uint(x.p[1]) * 256u;
    o[1] = uint(x.p[2]);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cursor cs[2];
    cs[0].p = b + c;
    cs[0].n = 0u;
    cs[1].p = b + 30u + c;
    cs[1].n = 0u;
    uint idx = c & 1u;
    Cursor copy = cs[idx];
    o[0] = advance_cursor(copy) + advance_cursor(copy);
    o[1] = *cs[idx].p + cs[idx].n;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Ptr1 x;
    x.p = nullptr;
    uint tries = 0u;
    for (uint i = 0u; i < 4u; i++) {
        tries++;
        if (x.p == nullptr && i == c) x.p = b + 40u + i;
    }
    o[0] = *x.p;
    o[1] = tries * 1000u + x.p[1];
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

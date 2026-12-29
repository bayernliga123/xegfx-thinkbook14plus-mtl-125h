// walk: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{28136u,8017u},{36136u,9017u},{44136u,10017u},{52136u,11017u}}},
{"q02",{{333u,129u},{375u,136u},{417u,143u},{459u,150u}}},
{"q03",{{90085u,15017u},{95085u,16017u},{100085u,17017u},{105085u,18017u}}},
{"q04",{{696u,13315u},{1320u,16899u},{2236u,20483u},{3500u,24067u}}},
{"q05",{{69102u,26034u},{75102u,28034u},{81102u,30034u},{87102u,32034u}}},
{"q06",{{187985u,5700u},{151268u,47017u},{189985u,5700u},{153268u,47017u}}},
{"q07",{{50400u,1000u},{49236u,2101u},{50472u,3202u},{47708u,4303u}}},
{"q08",{{54153u,910017u},{75170u,1012017u},{99187u,1114017u},{126204u,1216017u}}},
{"q09",{{175357u,71017u},{196357u,72017u},{217357u,73017u},{238357u,74017u}}},
{"q10",{{96u,4059u},{155u,5073u},{228u,6087u},{315u,7101u}}},
{"q11",{{960u,13230u},{966u,13231u},{972u,13232u},{978u,13233u}}},
{"q12",{{7u,59u},{14u,115u},{21u,171u},{28u,227u}}},
{"q13",{{1766u,64145u},{1465u,65062u},{2316u,66000u},{2572u,67000u}}},
{"q14",{{48204u,8025u},{60204u,9026u},{72204u,10027u},{84204u,11028u}}},
{"q15",{{18068u,7017u},{34068u,11017u},{29554u,7666u},{206068u,54017u}}},
{"q16",{{25160u,2432u},{26288u,2533u},{27293u,2634u},{28182u,2735u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Cursor {
    device const uint *p;
    uint n;
};

__attribute__((noinline)) static uint advance_cursor(thread Cursor &cur) {
    uint v = *cur.p;
    cur.p++;
    cur.n++;
    return v;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += *p++;
    o[0] = sum;
    o[1] = *p;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + c;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += uint(*p);
        p += 3;
    }
    o[0] = sum;
    o[1] = uint(*p);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 20u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 5u; i++) {
        sum += *p;
        p--;
    }
    o[0] = sum;
    o[1] = *p;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 8u + 2u * c;
    for (uint i = 0u; i < n; i++) s[i] = a[i];
    device uchar *lo = s;
    device uchar *hi = s + n - 1u;
    while (lo < hi) {
        uchar t = *lo;
        *lo = *hi;
        *hi = t;
        lo++;
        hi--;
    }
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += uint(s[i]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(s[0]) * 256u + uint(s[n - 1u]);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + c;
    device const uint *q = b + 20u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += *p;
        device const uint *t = p;
        p = q;
        q = t;
        p++;
    }
    o[0] = sum;
    o[1] = *p + *q;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    for (uint i = 0u; i < 16u; i++) w[i] = 5000u + 100u * i;
    device const uint *p = b + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += *p;
        if ((a[c + i] & 1u) == 0u) p = w + i;
        else p = b + 40u + i;
    }
    o[0] = sum;
    o[1] = *p;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *nodes = (device uint *)s;
    for (uint i = 0u; i < 8u; i++) {
        nodes[2u * i] = 1000u + 100u * i + c;
        nodes[2u * i + 1u] = (i + 3u) & 7u;
    }
    uint idx = c;
    device uint *p = nodes + 2u * idx;
    uint sum = 0u;
    for (uint step = 0u; step < 8u; step++) {
        sum += p[0] * (step + 1u);
        idx = p[1];
        p = nodes + 2u * idx;
    }
    o[0] = sum;
    o[1] = idx * 1000u + p[0];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *start = b + 2u + c;
    device const uint *end = b + 11u + 2u * c;
    int count = int(end - start);
    device const uint *p = start;
    uint sum = 0u;
    for (int i = 0; i < count; i++) sum += *p++;
    o[0] = sum;
    o[1] = *(p - 1) + uint(count) * 100000u;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cursor cur;
    cur.p = b + 5u + c;
    cur.n = 0u;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) sum += advance_cursor(cur) * (i + 1u);
    o[0] = sum;
    o[1] = cur.n * 10000u + *cur.p;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[12];
    for (uint i = 0u; i < 12u; i++) v[i] = uint(a[2u * i]);
    uint target = 59u + 14u * c;
    thread uint *p = &v[0];
    thread uint *end = p + 12;
    uint sum = 0u;
    while (p < end) {
        if (*p == target) break;
        sum += *p;
        p++;
    }
    o[0] = sum;
    o[1] = uint(p - &v[0]) * 1000u + *p;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[16];
    threadgroup uint *p = &tg[0];
    for (uint i = 0u; i < 16u; i++) {
        *p = 100u + 10u * i + c;
        p++;
    }
    p = &tg[1];
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += *p;
        p += 2;
    }
    o[0] = sum;
    o[1] = uint(p - &tg[0]) * 1000u + *p;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar target = uchar(52u + 49u * c);
    device const uchar *p = a;
    while (*p != target) p++;
    o[0] = uint(p - a);
    o[1] = uint(*p) + uint(p - a);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *base = (device const uchar *)b;
    device const uchar *p = (device const uchar *)(b + 10) + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += uint(*p) * (i + 1u);
        p += 3;
    }
    o[0] = sum;
    o[1] = uint(p - base) * 1000u + uint(*p);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + c;
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        device const uint *q = p;
        for (uint j = 0u; j < 3u; j++) sum += *q++;
        p += 2;
    }
    o[0] = sum;
    o[1] = *p + uint(p - b);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *w = (device uint *)s;
    for (uint i = 0u; i < 16u; i++) w[i] = 7000u + 111u * i;
    device const uint *p;
    switch (c) {
        case 0u: p = b + 3; break;
        case 1u: p = b + 7; break;
        case 2u: p = w + 2; break;
        default: p = b + 50; break;
    }
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++) sum += *p++;
    o[0] = sum;
    o[1] = *p;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 32u; i++) s[i] = a[i];
    device uchar *src = s + 16u + c;
    device uchar *dst = s + 8u + c;
    uint n = 0u;
    do {
        *dst++ = *src++;
        n++;
    } while (n < 16u);
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++) sum += uint(s[8u + c + i]) * (i + 1u);
    o[0] = sum;
    o[1] = uint(dst - s) * 100u + uint(src - s);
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

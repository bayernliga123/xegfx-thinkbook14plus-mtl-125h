// spans: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{464u,99u},{476u,100u},{488u,101u},{500u,102u}}},
{"q02",{{40017u,10017u},{39017u,11017u},{38017u,12017u},{37017u,13017u}}},
{"q03",{{5017u,6017u},{20017u,21018u},{35017u,36019u},{5017u,6020u}}},
{"q04",{{600u,700u},{700u,800u},{800u,900u},{900u,1000u}}},
{"q05",{{108136u,13017u},{116136u,14017u},{124136u,15017u},{132136u,16017u}}},
{"q06",{{20017u,178u},{22017u,192u},{24017u,206u},{26017u,220u}}},
{"q07",{{86068u,23017u},{90068u,24017u},{94068u,25017u},{98068u,26017u}}},
{"q08",{{108136u,8u},{116136u,8u},{124136u,8u},{132136u,8u}}},
{"q09",{{51034u,27017u},{18102u,9201u},{51034u,27017u},{18106u,9203u}}},
{"q10",{{166068u,44u},{170068u,45u},{174068u,46u},{178068u,47u}}},
{"q11",{{1025u,200u},{1035u,301u},{1045u,402u},{1055u,503u}}},
{"q12",{{50117u,51317u},{51217u,52417u},{52317u,53517u},{53417u,54617u}}},
{"q13",{{172136u,24u},{180136u,25u},{188136u,26u},{196136u,27u}}},
{"q14",{{92136u,23000u},{100136u,23000u},{108136u,23000u},{116136u,23000u}}},
{"q15",{{279153u,30017u},{288153u,31017u},{297153u,32017u},{306153u,33017u}}},
{"q16",{{225u,2u},{215u,3u},{205u,4u},{235u,5u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct TwoPtr {
    device uchar *p;
    device uchar *q;
};

struct Span {
    device const uint *p;
    uint n;
    uint sum() const {
        uint acc = 0u;
        for (uint i = 0u; i < n; i++) acc += p[i];
        return acc;
    }
};

struct Iter {
    device const uint *p;
    device const uint *end;
    bool done() const { return p >= end; }
    uint next() { return *p++; }
};

struct Item {
    uint x;
    uint y;
};

struct Node {
    uchar val;
    uchar next;
};

constant uint kTable[8] = {100u, 200u, 300u, 400u, 500u, 600u, 700u, 800u};

static uint fill_two(thread TwoPtr &t, uint c) {
    uint acc = 0u;
    for (uint i = 0u; i < 4u; i++) {
        t.p[i] = uchar(10u + c + i);
        t.q[i] = uchar(100u + 2u * c + 3u * i);
        acc += uint(t.p[i]) + uint(t.q[i]);
    }
    return acc;
}

static void swap_ptr(thread device const uint *&x, thread device const uint *&y) {
    device const uint *tmp = x;
    x = y;
    y = tmp;
}

static void advance_ptr(thread device uint *&p, uint n) {
    p += n;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TwoPtr t{s + 16u, s + 64u};
    o[0] = fill_two(t, c);
    o[1] = uint(t.q[3]) - uint(t.p[0]);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 10u + c;
    device const uint *q = b + 40u - c;
    swap_ptr(p, q);
    o[0] = *p;
    o[1] = *q;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *ptrs[3] = {b + 5u, b + 20u, b + 35u};
    device const uint *p = ptrs[c % 3u];
    o[0] = p[0];
    o[1] = p[1] + c;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *p = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 6u; i++) p[i] = 500u + 100u * i;
    advance_ptr(p, c + 1u);
    o[0] = *p;
    o[1] = p[1];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *lo = b + 10u + c;
    device const uint *hi = b + 18u + c;
    uint acc = 0u;
    while (lo < hi) {
        acc += *lo + *(hi - 1);
        lo++;
        hi--;
    }
    o[0] = acc;
    o[1] = *(lo - 1);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 30u + 2u * c;
    device const uint *q = b + 10u;
    uint d = uint(p - q);
    o[0] = b[d];
    o[1] = uint(a[d + 5u]);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Span sp{b + 20u + c, 4u};
    o[0] = sp.sum();
    o[1] = sp.p[sp.n - 1u];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Span stack[16];
    uint top = 0u;
    stack[top++] = Span{b + 10u + c, 8u};
    uint acc = 0u;
    uint leaves = 0u;
    while (top > 0u) {
        Span cur = stack[--top];
        if (cur.n == 1u) {
            acc += cur.p[0];
            leaves++;
        } else {
            uint h = cur.n / 2u;
            stack[top++] = Span{cur.p, h};
            stack[top++] = Span{cur.p + h, cur.n - h};
        }
    }
    o[0] = acc;
    o[1] = leaves;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *sw = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 4u; i++) sw[8u + i] = 9000u + 100u * i + c;
    device const uint *p = ((c & 1u) == 0u) ? (b + 25u) : (reinterpret_cast<device const uint *>(s) + 8u);
    o[0] = p[0] + p[1];
    o[1] = p[2];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Iter it{b + 40u + c, b + 44u + c};
    uint acc = 0u;
    while (!it.done()) acc += it.next();
    o[0] = acc;
    o[1] = uint(it.p - b);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Item *items = reinterpret_cast<device Item *>(s);
    for (uint i = 0u; i < 6u; i++) {
        items[i].x = 100u * i + c;
        items[i].y = 1000u + 10u * i;
    }
    device uint *py = &items[2u + c].y;
    *py += 5u;
    o[0] = *py;
    o[1] = items[2u + c].x;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *tp = kTable + c;
    device const uint * const dp = b + 50u + c;
    o[0] = tp[0] + dp[0];
    o[1] = tp[2] + dp[1];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + 20u + c;
    uint acc = 0u;
    for (uint i = 0u; i < 8u; i++) {
        acc += *p;
        if ((i & 1u) == 1u) p++;
    }
    o[0] = acc;
    o[1] = uint(p - b);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Span x{b + c, 4u};
    Span y{b + 20u + c, 4u};
    device uint *merged = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 4u; i++) {
        merged[2u * i] = x.p[i];
        merged[2u * i + 1u] = y.p[i];
    }
    uint acc = 0u;
    for (uint i = 0u; i < 8u; i++) acc += merged[i];
    o[0] = acc;
    o[1] = merged[7] - merged[0];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *start = b + 30u + c;
    device const uint *p = start;
    uint acc = 0u;
    for (uint i = 0u; i < 9u; i++) {
        acc += *p;
        p++;
        if ((i + 1u) % 3u == 0u) p = start;
    }
    o[0] = acc;
    o[1] = *p;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Node *nodes = reinterpret_cast<device Node *>(s);
    for (uint i = 0u; i < 8u; i++) {
        nodes[i].val = uchar(20u + 5u * i);
        nodes[i].next = uchar((i + 3u) & 7u);
    }
    uint idx = c;
    uint acc = 0u;
    for (uint step = 0u; step < 6u; step++) {
        acc += uint(nodes[idx].val);
        idx = uint(nodes[idx].next);
    }
    o[0] = acc;
    o[1] = idx;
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

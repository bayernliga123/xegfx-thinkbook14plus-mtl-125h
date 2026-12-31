// optional: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{73u,700u},{80u,701u},{87u,702u},{94u,703u}}},
{"q02",{{17u,222u},{112u,1022u},{2017u,224u},{114u,3022u}}},
{"q03",{{400u,50u},{401u,51u},{157u,62u},{164u,63u}}},
{"q04",{{213u,17u},{555u,601u},{227u,2017u},{234u,3017u}}},
{"q05",{{38u,17u},{45u,1017u},{802u,902u},{59u,3017u}}},
{"q06",{{216u,200u},{230u,201u},{244u,202u},{258u,203u}}},
{"q07",{{108u,321u},{115u,322u},{122u,323u},{129u,324u}}},
{"q08",{{17u,1003u},{1017u,1010u},{2017u,1017u},{3017u,1024u}}},
{"q09",{{21u,28u},{1021u,35u},{2021u,42u},{3021u,49u}}},
{"q10",{{5017u,97u},{6017u,104u},{7017u,111u},{8017u,118u}}},
{"q11",{{1000u,2000u},{10u,1017u},{17u,2017u},{24u,3017u}}},
{"q12",{{174u,87u},{190u,95u},{206u,103u},{713u,703u}}},
{"q13",{{10017u,10018u},{11017u,11018u},{444u,447u},{13017u,13018u}}},
{"q14",{{2000u,238u},{2001u,238u},{1002u,90u},{1003u,90u}}},
{"q15",{{167u,3003u},{175u,3004u},{183u,3005u},{191u,3006u}}},
{"q16",{{6000u,6001u},{1017u,244u},{2017u,251u},{3017u,2u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct PtrBox {
    device const uchar *p;
    uint tag;
};

struct Maybe {
    bool has;
    uint v;
};

struct Item {
    uint x;
    uint y;
};

constant bool kUseB = true;
constant bool kExtra = false;

static uint read_or(device const uchar *p, uint fallback) {
    return (p != nullptr) ? uint(*p) : fallback;
}

static void set_opt(device uint *out, uint v) {
    if (out != nullptr) *out = v;
}

static void write_if_present(device const uchar *p, device uint *o, uint v) {
    if (p == nullptr) return;
    o[0] = uint(*p);
    o[1] = v;
}

static uint peek_or(device const uchar *p = nullptr) {
    return (p != nullptr) ? uint(*p) : 321u;
}

template<bool UseB>
static uint pick_val(device const uchar *pa, device const uint *pb, uint c) {
    if (UseB) return pb[c];
    return uint(pa[c]);
}

static uint inner_check(device const uchar *p, uint c) {
    if (p == nullptr) return 700u + c;
    return uint(*p) + c;
}

static uint outer_check(device const uchar *p, uint c) {
    if (p == nullptr) return inner_check(p, c) + 10u;
    return inner_check(p, c) * 2u;
}

static bool mark(device uchar *s) {
    s[0] = uchar(0x5A);
    return true;
}

static uint pass_through(device const uint *, device uchar *,
                         device const uchar *pa, uint c) {
    return uint(pa[60u + c]) + c;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = read_or(a + 10u + c, 900u);
    o[1] = read_or(nullptr, 700u + c);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = 111u + c;
    o[1] = 222u + c;
    device uint *p1 = nullptr;
    device uint *p2 = nullptr;
    if ((c & 1u) == 0u) p1 = o;
    else p2 = o + 1u;
    set_opt(p1, b[c]);
    set_opt(p2, b[c] + 5u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PtrBox box;
    box.p = nullptr;
    box.tag = 50u + c;
    if (c >= 2u) box.p = a + 20u + c;
    o[0] = (box.p != nullptr) ? uint(*box.p) : 400u + c;
    o[1] = box.tag + ((box.p != nullptr) ? 10u : 0u);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = nullptr;
    if (c != 1u) p = a + 30u + c;
    o[0] = (p != nullptr) ? uint(*p) : 555u;
    o[1] = (p != nullptr) ? b[c] : 600u + c;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = 800u + c;
    o[1] = 900u + c;
    device const uchar *p = nullptr;
    if (c != 2u) p = a + 5u + c;
    write_if_present(p, o, b[c]);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *arr[4];
    arr[0] = a + 10u + c;
    arr[1] = a + 20u + c;
    arr[2] = nullptr;
    arr[3] = a + 30u + c;
    uint sum = 0u;
    uint count = 0u;
    for (uint i = 0u; i < 4u; i++) {
        if (arr[i] == nullptr) break;
        sum += uint(*arr[i]);
        count += 1u;
    }
    o[0] = sum;
    o[1] = count * 100u + c;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = peek_or(a + 15u + c);
    o[1] = peek_or() + c;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = pick_val<true>(a, b, c);
    o[1] = pick_val<false>(a, b, c) + 1000u;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    if constexpr (sizeof(uint) == 4u) o[0] = b[c] + 4u;
    else o[0] = 999u;
    if constexpr (sizeof(Item) == 8u) o[1] = uint(a[40u + c]) + 1u;
    else o[1] = 888u;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    if (kUseB) o[0] = b[5u + c];
    else o[0] = uint(a[c]);
    o[1] = kUseB ? uint(a[50u + c]) : 0u;
    if (kExtra) o[1] += 10000u;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + c;
    device const uint *q = b + c;
    o[0] = (p == a) ? 1000u : uint(*p);
    o[1] = (q == b) ? 2000u : *q;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = nullptr;
    if (c != 3u) p = a + 12u + c;
    o[0] = outer_check(p, c);
    o[1] = inner_check(p, c);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Maybe m;
    m.has = (c != 2u);
    m.v = b[10u + c];
    o[0] = m.has ? m.v : 444u;
    o[1] = m.has ? m.v + 1u : 445u + c;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = nullptr;
    if (c >= 2u) p = a + c;
    bool ok = (p != nullptr) && mark(s);
    o[0] = ok ? 1000u + c : 2000u + c;
    o[1] = uint(s[0]);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = pass_through(b, s, a, c);
    o[1] = uint(a[0]) + 3000u + c;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item item;
    item.x = b[c];
    item.y = uint(a[70u + c]);
    thread Item *tp = nullptr;
    if (c != 0u) tp = &item;
    o[0] = (tp != nullptr) ? tp->x : 6000u;
    o[1] = (tp != nullptr) ? tp->y : 6001u + c;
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

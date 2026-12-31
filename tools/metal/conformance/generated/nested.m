// nested: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{20u,2014u},{1027u,3007u},{2034u,0u},{3041u,993u}}},
{"q02",{{3838u,109u},{4839u,98u},{5840u,87u},{6841u,76u}}},
{"q03",{{106u,114u},{459u,135u},{812u,128u},{45u,121u}}},
{"q04",{{10295u,33517u},{11302u,33510u},{12309u,33503u},{10316u,33496u}}},
{"q05",{{4017u,14020u},{5017u,15027u},{6017u,16034u},{7017u,17041u}}},
{"q06",{{61u,33u},{63u,34u},{65u,35u},{67u,36u}}},
{"q07",{{31u,8008u},{38u,8708u},{45u,9408u},{52u,10108u}}},
{"q08",{{125u,9500u},{177u,8501u},{222u,7502u},{260u,6503u}}},
{"q09",{{2175u,345u},{2175u,582u},{2175u,750u},{2175u,765u}}},
{"q10",{{2864395135u,251183u},{2864395391u,251439u},{2864395647u,251695u},{2864395903u,251951u}}},
{"q11",{{25u,63u},{35u,94u},{45u,125u},{55u,156u}}},
{"q12",{{167u,280u},{304u,370u},{581u,560u},{818u,750u}}},
{"q13",{{329u,329u},{329u,1329u},{319u,1319u},{371u,3371u}}},
{"q14",{{2563u,34896u},{320u,1090u},{1064u,12322u},{2181u,127361u}}},
{"q15",{{20u,4014u},{4048u,1986u},{2034u,3000u},{3041u,993u}}},
{"q16",{{41330u,240u},{41338u,254u},{41332u,254u},{41340u,268u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pt { uint x; uint y; };
struct Small { ushort u; uchar v; };
struct Mix { uchar b4[4]; uint w[3]; };
struct Outer { Pt p[2]; Mix m; uint tag; };
struct PtrBox { device const uint *p; uint off; };
struct Rule { uint base; uint mul; };

constexpr constant Rule RULES[8] = {
    {10u, 2u}, {20u, 3u}, {30u, 5u}, {40u, 7u},
    {50u, 11u}, {60u, 13u}, {70u, 17u}, {80u, 19u}
};

class Counter {
    uint v;
public:
    Counter(uint v0) : v(v0) {}
    uint get() const { return v; }
    void inc() { v += 1u; }
    Counter operator+(uint d) const { return Counter(v + d); }
    Counter operator+(Counter other) const { return Counter(v + other.v); }
    thread Counter &operator+=(uint d) { v += d; return *this; }
};

struct BitReader {
    device const uchar *p;
    uint pos;
    uint read(uint n) {
        uint v = 0u;
        for (uint i = 0u; i < n; i++) {
            uint bp = pos + i;
            v |= ((uint(p[bp >> 3]) >> (bp & 7u)) & 1u) << i;
        }
        pos += n;
        return v;
    }
};

static array<Pt, 4> make_pts(uint seed) {
    array<Pt, 4> r;
    for (uint i = 0u; i < 4u; i++) {
        r[i].x = seed + i * 10u;
        r[i].y = seed + i;
    }
    return r;
}

static uint sum_pts(array<Pt, 4> arr, uint idx) {
    return arr[idx].x * 100u + arr[idx].y;
}

struct CbAdd {
    uint operator()(uint x, uint k) const { return x + k * 10u; }
};
struct CbMul {
    uint operator()(uint x, uint k) const { return x * (k + 2u); }
};
template <typename F>
static uint apply_cb(F f, uint x, uint k) { return f(x, k) + 1u; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    array<Pt, 4> p;
    for (uint i = 0u; i < 4u; i++) { p[i].x = uint(a[i]); p[i].y = b[i]; }
    o[0] = p[c].x + p[c].y;
    o[1] = p[(c + 2u) & 3u].y - p[c].x;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    array<Pt, 4> p = make_pts(uint(a[5]));
    o[0] = sum_pts(p, c);
    o[1] = p[3u - c].x + p[3u - c].y;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Small g[3][4];
    for (uint i = 0u; i < 3u; i++)
        for (uint j = 0u; j < 4u; j++) {
            g[i][j].u = ushort(a[i * 4u + j]);
            g[i][j].v = uchar(a[20u + i * 4u + j] & 15u);
        }
    uint row = c % 3u;
    uint col = (c + 1u) % 4u;
    o[0] = uint(g[row][col].u) * 10u + uint(g[row][col].v);
    o[1] = uint(g[0][c].u) + uint(g[1][(c + 1u) & 3u].u) + uint(g[2][(c + 2u) & 3u].u);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Mix m;
    for (uint i = 0u; i < 4u; i++) m.b4[i] = a[10u + i];
    for (uint i = 0u; i < 3u; i++) m.w[i] = b[10u + i];
    Mix n = m;
    n.b4[c] = uchar(200u);
    n.w[c % 3u] += 5u;
    o[0] = uint(n.b4[c]) + n.w[c % 3u] + uint(m.b4[c]);
    o[1] = uint(n.b4[0]) + uint(n.b4[1]) + uint(n.b4[2]) + uint(n.b4[3])
         + n.w[0] + n.w[1] + n.w[2];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PtrBox box;
    box.p = b + c;
    box.off = 4u;
    o[0] = box.p[box.off];
    box.p += 10u;
    o[1] = box.p[box.off] + uint(a[c]);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Counter ctr(uint(a[2]) + c);
    ctr += 10u;
    ctr.inc();
    Counter ctr2 = ctr + 5u;
    o[0] = (ctr + ctr2).get();
    o[1] = ctr2.get();
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ring[8] = {0u};
    uint head = 0u, tail = 0u, count = 0u;
    for (uint i = 0u; i < 12u + c; i++) {
        ring[tail] = uint(a[i]);
        tail = (tail + 1u) & 7u;
        if (count < 8u) count += 1u;
        else head = (head + 1u) & 7u;
    }
    o[0] = ring[head];
    o[1] = ring[(head + count - 1u) & 7u] * 100u + count;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint st[16];
    uint sp = 0u;
    for (uint i = 0u; i < 10u; i++) st[sp++] = uint(a[i]);
    uint popped = 0u;
    for (uint i = 0u; i < c + 2u; i++) popped += st[--sp];
    st[sp++] = 500u + c;
    o[0] = popped;
    o[1] = st[sp - 1u] + sp * 1000u;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint p[5][5];
    for (uint i = 0u; i < 5u; i++)
        for (uint j = 0u; j < 5u; j++) p[i][j] = uint(a[i * 5u + j]);
    for (uint i = 0u; i < 5u; i++)
        for (uint j = 0u; j < 5u; j++) {
            if (i > 0u) p[i][j] += p[i - 1u][j];
            if (j > 0u) p[i][j] += p[i][j - 1u];
            if (i > 0u && j > 0u) p[i][j] -= p[i - 1u][j - 1u];
        }
    o[0] = p[4][4];
    o[1] = p[c + 1u][4u - c];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *su = (device uint *)s;
    device ushort *sh = (device ushort *)s;
    device uchar *sb = s;
    su[0] = 0x11223344u + (c << 8);
    sh[1] = ushort(0xAABBu);
    sb[0] = uchar(0x7Fu);
    o[0] = su[0];
    o[1] = uint(sh[0]) + uint(sb[10]) * 1000u;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = apply_cb(CbAdd(), uint(a[3]), c);
    o[1] = apply_cb(CbMul(), uint(a[4]), c);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint idx = 2u + c;
    o[0] = RULES[idx].base * RULES[idx].mul + uint(a[idx]);
    o[1] = RULES[7u - c].base + RULES[c].mul * 100u;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint state = c;
    uint total = 0u;
    for (uint i = 0u; i < 6u; i++) {
        switch (state) {
            case 0u:
                total += uint(a[i]);
                state = 1u;
                break;
            case 1u:
                total += 10u;
                // fallthrough
            case 2u:
                total += uint(a[i]) * 2u;
                state = 3u;
                break;
            case 3u:
                total += 100u;
                state = 0u;
                break;
            default:
                total += 1u;
                state = 0u;
                break;
        }
    }
    o[0] = total;
    o[1] = state * 1000u + total;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    BitReader br;
    br.p = a;
    br.pos = c * 3u;
    o[0] = br.read(12u);
    br.pos = 5u + c * 5u;
    o[1] = br.read(17u);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    array<array<Pt, 3>, 2> g;
    for (uint i = 0u; i < 2u; i++)
        for (uint j = 0u; j < 3u; j++) {
            g[i][j].x = uint(a[i * 3u + j]);
            g[i][j].y = b[i * 3u + j];
        }
    o[0] = g[c & 1u][c % 3u].x + g[c & 1u][c % 3u].y;
    o[1] = g[1u - (c & 1u)][(c + 1u) % 3u].y - g[c & 1u][c % 3u].x;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer outer;
    for (uint i = 0u; i < 2u; i++) { outer.p[i].x = uint(a[30u + i]); outer.p[i].y = b[30u + i]; }
    for (uint i = 0u; i < 4u; i++) outer.m.b4[i] = a[40u + i];
    for (uint i = 0u; i < 3u; i++) outer.m.w[i] = b[40u + i];
    outer.tag = 7u;
    Outer copy = outer;
    copy.p[c & 1u].x += 100u;
    copy.m.w[1] += c;
    o[0] = copy.p[c & 1u].x + copy.m.w[1];
    o[1] = outer.p[c & 1u].x + uint(outer.m.b4[c]);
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

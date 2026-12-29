// loc5: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{6156u,204u},{6408u,564u},{6660u,924u},{6912u,1284u}}},
{"q02",{{6425u,571143u},{6950u,499285u},{7475u,427427u},{4928u,355313u}}},
{"q03",{{9829u,247281315u},{3960u,54088122u},{6795u,117151185u},{9630u,180214248u}}},
{"q04",{{15102u,2527u},{21102u,2674u},{27102u,2821u},{33102u,2968u}}},
{"q05",{{1601u,223023u},{938u,230030u},{1043u,237037u},{636u,244044u}}},
{"q06",{{2858u,230017u},{2516u,301017u},{2686u,372017u},{2600u,443017u}}},
{"q07",{{846u,4101u},{888u,5248u},{930u,6395u},{972u,7542u}}},
{"q08",{{3446u,261u},{3516u,406u},{2818u,295u},{2888u,440u}}},
{"q09",{{437455877u,909060129u},{555356940u,1026961192u},{673258003u,1144862255u},{791159066u,1262763318u}}},
{"q10",{{10u,2147484928u},{10u,134217792u},{10u,41943044u},{10u,2621441u}}},
{"q11",{{1356u,146356u},{1412u,312211u},{1468u,499059u},{1524u,706900u}}},
{"q12",{{700u,7u},{500u,1006u},{300u,2005u},{100u,3004u}}},
{"q13",{{10u,88043u},{10u,95050u},{110u,102057u},{110u,109064u}}},
{"q14",{{77452u,249225u},{76224u,156256u},{75252u,319287u},{74536u,270318u}}},
{"q15",{{3573u,158623u},{4220u,165637u},{4867u,172651u},{5514u,179665u}}},
{"q16",{{228u,176u},{463u,10175u},{705u,20174u},{954u,30173u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Item { uint key; ushort tag; };
struct ArrBox { uint v[5]; uint n; };
struct Arr6 { uint v[6]; };
struct VecScalar { float3 v; uint k; };

static ArrBox make_box(device const uchar *a, uint c) {
    ArrBox x;
    for (uint i = 0; i < 5; i++) x.v[i] = uint(a[20 + c * 5 + i]) + i * 100;
    x.n = 5;
    return x;
}

static void fill_item(thread Item &it, uint key, ushort tag) {
    it.key = key;
    it.tag = tag;
}

static uint sum_ref(thread uint (&arr)[6], uint c) {
    arr[c] += 500;
    uint total = 0;
    for (uint i = 0; i < 6; i++) total += arr[i] * (i + 1);
    return total;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item items[8];
    for (uint i = 0; i < 8; i++) {
        items[i].key = uint(a[10 + i * 3 + c]);
        items[i].tag = ushort(i + 1 + c * 10);
    }
    for (uint i = 1; i < 8; i++) {
        Item tmp = items[i];
        int j = int(i) - 1;
        while (j >= 0 && items[j].key > tmp.key) {
            items[j + 1] = items[j];
            j--;
        }
        items[j + 1] = tmp;
    }
    uint r0 = 0, r1 = 0;
    for (uint i = 0; i < 8; i++) {
        r0 += items[i].key * (i + 1);
        r1 += uint(items[i].tag) * (i + 1);
    }
    o[0] = r0; o[1] = r1;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ArrBox x = make_box(a, c);
    uint r0 = 0;
    for (uint i = 0; i < x.n; i++) r0 += x.v[i] * (i + 1);
    o[0] = r0;
    o[1] = x.v[c] + x.v[4 - c] * 1000;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[3][3];
    for (uint r = 0; r < 3; r++)
        for (uint col = 0; col < 3; col++)
            m[r][col] = uint(a[30 + c * 9 + r * 3 + col]) + (r * 3 + col) * 10;
    for (uint r = 0; r < 3; r++)
        for (uint col = r + 1; col < 3; col++) {
            uint tmp = m[r][col]; m[r][col] = m[col][r]; m[col][r] = tmp;
        }
    for (uint r = 0; r < 3; r++) {
        uint tmp = m[r][0]; m[r][0] = m[r][2]; m[r][2] = tmp;
    }
    uint r0 = 0;
    for (uint r = 0; r < 3; r++)
        for (uint col = 0; col < 3; col++)
            r0 += m[r][col] * (r * 3 + col + 1);
    o[0] = r0;
    o[1] = m[0][0] + m[1][1] * 1000 + m[2][2] * 1000000;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x[6], y[6];
    for (uint i = 0; i < 6; i++) {
        x[i] = uint(a[50 + i + c]);
        y[i] = b[i + c];
    }
    for (uint i = 0; i < 6; i++) {
        uint tmp = x[i]; x[i] = y[i]; y[i] = tmp;
    }
    uint r0 = 0, r1 = 0;
    for (uint i = 0; i < 6; i++) {
        r0 += x[i];
        r1 += y[i] * (i + 1);
    }
    o[0] = r0; o[1] = r1;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ring[5] = {0u, 0u, 0u, 0u, 0u};
    uint head = 0;
    for (uint i = 0; i < 9; i++) {
        ring[head] = uint(a[60 + i * 2 + c]);
        head = (head + 1) % 5;
    }
    uint r0 = 0;
    for (uint i = 0; i < 5; i++) r0 += ring[(head + i) % 5] * (i + 1);
    o[0] = r0;
    o[1] = ring[head] * 1000 + ring[(head + 4) % 5];
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3 v[4];
    for (uint i = 0; i < 4; i++)
        v[i] = float3(float(a[70 + i * 2 + c]), float(i * 10 + c), float(100 - i));
    v[c].z = float(b[c]);
    uint r0 = 0;
    for (uint i = 0; i < 4; i++)
        r0 += (uint(v[i].x) + uint(v[i].y) * 10) * (i + 1);
    o[0] = r0;
    o[1] = uint(v[c].z) + uint(v[3].x) * 10000;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Arr6 x;
    for (uint i = 0; i < 6; i++) x.v[i] = uint(a[90 + i + c]) + i;
    Arr6 y = x;
    y.v[c] += 1000;
    uint r0 = 0, r1 = 0;
    for (uint i = 0; i < 6; i++) {
        r0 += x.v[i];
        r1 += y.v[i] * (i + 1);
    }
    o[0] = r0; o[1] = r1;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item items[4];
    for (uint i = 0; i < 4; i++)
        fill_item(items[i], uint(a[100 + i * 4 + c]) + i * 100, ushort(i + 5 + c));
    uint r0 = 0, r1 = 0;
    for (uint i = 0; i < 4; i++) {
        r0 += items[i].key * (i + 1);
        r1 += uint(items[i].tag) * (i + 1);
    }
    o[0] = r0;
    o[1] = r1 + items[c].key;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar buf[8];
    for (uint i = 0; i < 8; i++) buf[i] = a[110 + i + c];
    o[0] = *((thread uint *)buf);
    o[1] = *((thread uint *)buf + 1);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint bits[4] = {0u, 0u, 0u, 0u};
    for (uint i = 0; i < 10; i++) {
        uint p = uint(a[120 + i * 3 + c]) & 127u;
        bits[p >> 5] |= 1u << (p & 31u);
    }
    uint r0 = 0;
    for (uint i = 0; i < 4; i++) r0 += popcount(bits[i]);
    o[0] = r0;
    o[1] = bits[c];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint pref[9];
    pref[0] = 0;
    for (uint i = 0; i < 8; i++) pref[i + 1] = pref[i] + uint(a[130 + i + c]);
    o[0] = pref[8];
    o[1] = pref[c + 1] * 1000 + pref[8 - c];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint idx[8];
    for (uint i = 0; i < 8; i++) idx[i] = uint(a[140 + i + c]) & 7u;
    uint p = c;
    for (uint i = 0; i < 5; i++) p = idx[p];
    uint q = 7 - c;
    for (uint i = 0; i < 3; i++) q = idx[q];
    o[0] = p * 100 + q;
    o[1] = idx[p] * 1000 + idx[q];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    VecScalar x, y;
    x.v = float3(float(a[150 + c]), float(a[151 + c]), float(a[152 + c]));
    x.k = b[c];
    y.v = float3(float(a[185 + c]), float(a[190 + c]), float(a[195 + c]));
    y.k = b[3 - c];
    o[0] = (x.k > y.k ? 100u : 0u) + (x.v.x > y.v.x ? 10u : 0u) + (x.v.y > y.v.y ? 1u : 0u);
    o[1] = uint(x.v.z) + uint(y.v.z) * 1000 + (x.k == y.k ? 500000u : 0u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint m[3][4][2];
    for (uint i = 0; i < 3; i++)
        for (uint j = 0; j < 4; j++)
            for (uint k = 0; k < 2; k++)
                m[i][j][k] = uint(a[170 + ((i * 4 + j) * 2 + k) + c]) + i * 100 + j * 10 + k;
    uint r0 = 0, flat = 0;
    for (uint i = 0; i < 3; i++)
        for (uint j = 0; j < 4; j++)
            for (uint k = 0; k < 2; k++)
                r0 += m[i][j][k] * (++flat);
    o[0] = r0;
    o[1] = m[c % 3][3][1] * 1000 + m[2][c][0];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x[6];
    for (uint i = 0; i < 6; i++) x[i] = uint(a[200 + i + c]);
    o[0] = sum_ref(x, c);
    o[1] = x[c] + x[5] * 1000;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint st[6];
    int sp = 0;
    for (uint i = 0; i < 6; i++) st[sp++] = uint(a[210 + i + c]);
    uint popped = 0;
    for (uint i = 0; i < c + 1; i++) popped += st[--sp];
    st[sp++] = b[c];
    o[0] = popped;
    o[1] = st[sp - 1] * 10 + uint(sp);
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

// larr: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{11u,223u},{49u,164u},{140u,202u},{90u,134u}}},
{"q02",{{13017u,21017u},{14017u,22017u},{10017u,23017u},{11017u,24017u}}},
{"q03",{{12017u,9017u},{16017u,13017u},{20017u,17017u},{24017u,21017u}}},
{"q04",{{533u,668u},{697u,614u},{605u,469u},{513u,233u}}},
{"q05",{{2107u,229128u},{75122u,170115u},{111102u,148137u},{155138u,118103u}}},
{"q06",{{2454918357u,2252802249u},{2505447384u,2438075348u},{2555976411u,2623348447u},{2606505438u,2808621546u}}},
{"q07",{{286u,138u},{427u,55u},{54u,426u},{195u,343u}}},
{"q08",{{30017u,14039u},{2017u,16039u},{32017u,10039u},{17u,12039u}}},
{"q09",{{8017u,4017u},{19017u,15017u},{30017u,18017u},{9017u,29017u}}},
{"q10",{{5144u,6195u},{6201u,7252u},{7258u,8309u},{8315u,9366u}}},
{"q11",{{35017u,17u},{31017u,6017u},{27017u,12017u},{23017u,18017u}}},
{"q12",{{89u,5000u},{187u,6000u},{29u,7000u},{127u,8000u}}},
{"q13",{{4622u,2286297873u},{5930u,147087921u},{7238u,411846177u},{8547u,294175779u}}},
{"q14",{{6054u,1000u},{4180u,7007u},{2050u,5006u},{176u,3005u}}},
{"q15",{{303u,304u},{302u,404u},{302u,203u},{202u,303u}}},
{"q16",{{17u,17u},{9017u,5017u},{18017u,10017u},{27017u,15017u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct KV { uint k; ushort v; };
struct WithArr { uint x; uint v[4]; ushort y; };

static void reverse8(thread uint *p) {
    for (uint i = 0u; i < 4u; i++) {
        uint t = p[i];
        p[i] = p[7u - i];
        p[7u - i] = t;
    }
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = uint(a[10u + c * 13u + i * 29u]);
    for (uint i = 1u; i < 8u; i++) {
        uint key = v[i];
        uint j = i;
        while (j > 0u && v[j - 1u] > key) {
            v[j] = v[j - 1u];
            j--;
        }
        v[j] = key;
    }
    o[0] = v[c];
    o[1] = v[7u - c];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ring[5];
    for (uint i = 0u; i < 5u; i++) ring[i] = b[10u + i];
    uint head = c + 1u;
    ring[head] = b[20u + c];
    head = (head + 1u) % 5u;
    ring[head] = b[21u + c];
    head = (head + 1u) % 5u;
    o[0] = ring[head];
    o[1] = ring[(head + 4u) % 5u];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint st[8];
    for (uint i = 0u; i < 8u; i++) st[i] = 0u;
    uint sp = 0u;
    uint pushes = 5u + c;
    for (uint i = 0u; i < pushes; i++) {
        st[sp] = b[i * 3u + c];
        sp++;
    }
    sp--;
    o[0] = st[sp];
    sp--;
    o[1] = st[sp];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint p[16];
    p[0] = uint(a[c]);
    for (uint i = 1u; i < 16u; i++) p[i] = p[i - 1u] + uint(a[i * 11u + c]);
    o[0] = p[8u + c] - p[3u + c];
    o[1] = p[15] - p[10u + c];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    KV arr[6];
    for (uint i = 0u; i < 6u; i++) {
        arr[i].k = uint(a[50u + i * 23u + c]);
        arr[i].v = ushort(100u + i * 7u + c);
    }
    for (uint i = 0u; i < 5u; i++) {
        for (uint j = 0u; j + 1u < 6u - i; j++) {
            if (arr[j].k > arr[j + 1u].k) {
                KV t = arr[j];
                arr[j] = arr[j + 1u];
                arr[j + 1u] = t;
            }
        }
    }
    o[0] = arr[c].k * 1000u + uint(arr[c].v);
    o[1] = arr[5u - c].k * 1000u + uint(arr[5u - c].v);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar u[16];
    for (uint i = 0u; i < 16u; i++) u[i] = a[30u + i * 9u + c];
    uint w[4];
    w[0] = as_type<uint>(uchar4(u[0], u[1], u[2], u[3]));
    w[1] = as_type<uint>(uchar4(u[4], u[5], u[6], u[7]));
    w[2] = as_type<uint>(uchar4(u[8], u[9], u[10], u[11]));
    w[3] = as_type<uint>(uchar4(u[12], u[13], u[14], u[15]));
    o[0] = w[c];
    o[1] = w[3u - c];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4 rows[4];
    for (uint i = 0u; i < 4u; i++) {
        rows[i] = float4(float(a[20u + i * 8u + c]),
                         float(a[21u + i * 8u + c]) + 0.5f,
                         float(a[22u + i * 8u + c]),
                         float(a[23u + i * 8u + c]) + 0.5f);
    }
    o[0] = uint(rows[c][c] * 2.0f);
    o[1] = uint(rows[3u - c][(c + 2u) & 3u] * 2.0f);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x[4];
    uint y[4];
    for (uint i = 0u; i < 4u; i++) {
        x[i] = b[i];
        y[i] = b[10u + i];
    }
    thread uint *p = ((c & 1u) == 0u) ? x : y;
    p[(c + 1u) & 3u] = b[30u + c];
    p[(c + 2u) & 3u] += 5u;
    o[0] = x[(c + 1u) & 3u];
    o[1] = x[(c + 2u) & 3u] + y[(c + 2u) & 3u];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint g[4][4];
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 4u; j++)
            g[i][j] = b[(i * 4u + j) * 2u + c];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = i + 1u; j < 4u; j++) {
            uint t = g[i][j];
            g[i][j] = g[j][i];
            g[j][i] = t;
        }
    }
    o[0] = g[c][(c + 1u) & 3u];
    o[1] = g[(c + 2u) & 3u][c];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    WithArr orig;
    orig.x = b[5u + c];
    for (uint i = 0u; i < 4u; i++) orig.v[i] = uint(a[40u + i * 7u + c]);
    orig.y = ushort(100u + c);
    WithArr copy = orig;
    copy.x += 1000u;
    copy.v[c] += 50u;
    copy.y = ushort(uint(copy.y) + 1u);
    o[0] = orig.x + orig.v[c] + uint(orig.y);
    o[1] = copy.x + copy.v[c] + uint(copy.y);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[8];
    for (uint i = 0u; i < 8u; i++) arr[i] = b[i * 5u + c];
    reverse8(arr);
    o[0] = arr[c];
    o[1] = arr[7u - c];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[12];
    for (uint i = 0u; i < 12u; i++) arr[i] = 0u;
    uint count = 0u;
    for (uint i = 0u; i < 12u; i++) {
        if (i == 5u + c) break;
        arr[i] = uint(a[70u + i * 13u + c]);
        count++;
    }
    o[0] = arr[count - 1u];
    o[1] = count * 1000u + arr[count];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint bits[2];
    bits[0] = 0u;
    bits[1] = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uint p = (i * 9u + c * 5u) & 63u;
        bits[p >> 5u] |= 1u << (p & 31u);
    }
    uint t1 = (c * 5u + 18u) & 63u;
    uint t2 = (c * 7u + 3u) & 63u;
    uint test1 = (bits[t1 >> 5u] >> (t1 & 31u)) & 1u;
    uint test2 = (bits[t2 >> 5u] >> (t2 & 31u)) & 1u;
    o[0] = (t1 * 64u + t2) * 4u + test1 * 2u + test2;
    o[1] = bits[0] ^ bits[1];
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint table[8];
    bool used[8];
    for (uint i = 0u; i < 8u; i++) {
        table[i] = 0u;
        used[i] = false;
    }
    for (uint i = 0u; i < 6u; i++) {
        uint key = uint(a[100u + i * 17u + c]);
        uint h = key & 7u;
        for (uint t = 0u; t < 8u; t++) {
            uint slot = (h + t) & 7u;
            if (!used[slot]) {
                used[slot] = true;
                table[slot] = key;
                break;
            }
        }
    }
    uint target = uint(a[100u + (1u + c) * 17u + c]);
    uint foundSlot = 0u;
    uint h = target & 7u;
    for (uint t = 0u; t < 8u; t++) {
        uint slot = (h + t) & 7u;
        if (!used[slot]) break;
        if (table[slot] == target) {
            foundSlot = slot;
            break;
        }
    }
    uint absent = 1000u + c;
    uint absentSlot = 0u;
    uint probes = 0u;
    h = absent & 7u;
    for (uint t = 0u; t < 8u; t++) {
        uint slot = (h + t) & 7u;
        probes++;
        absentSlot = slot;
        if (!used[slot]) break;
    }
    o[0] = foundSlot * 1000u + target;
    o[1] = probes * 1000u + absentSlot;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort hist[8];
    for (uint i = 0u; i < 8u; i++) hist[i] = ushort(0);
    for (uint i = 0u; i < 24u; i++) {
        uint bin = (uint(a[5u + i * 3u + c]) >> 1u) & 7u;
        hist[bin] = ushort(uint(hist[bin]) + 1u);
    }
    o[0] = uint(hist[c]) * 100u + uint(hist[(c + 3u) & 7u]);
    o[1] = uint(hist[7u - c]) * 100u + uint(hist[(c + 5u) & 7u]);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint arr[8];
    for (uint i = 0u; i < 8u; i++) arr[i] = b[i * 4u + c];
    uint i = c;
    uint j = (c * 2u) & 7u;
    uint t = arr[i];
    arr[i] = arr[j];
    arr[j] = t;
    o[0] = arr[i];
    o[1] = arr[j];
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

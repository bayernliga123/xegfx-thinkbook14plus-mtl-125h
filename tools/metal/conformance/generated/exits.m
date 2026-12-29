// exits: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{30u,30017u},{37u,37017u},{44u,44017u},{51u,51017u}}},
{"q02",{{1954u,19u},{2020u,20u},{2303u,21u},{2380u,21u}}},
{"q03",{{515u,20034u},{815u,23034u},{1115u,26034u},{1415u,29034u}}},
{"q04",{{17u,16017u},{18u,17017u},{19u,18017u},{20u,19017u}}},
{"q05",{{10u,10u},{20u,20u},{30u,30u},{555u,32u}}},
{"q06",{{1188u,11u},{1265u,11u},{1115u,10u},{1185u,10u}}},
{"q07",{{17u,5u},{28u,6u},{39u,3u},{50u,6u}}},
{"q08",{{5988u,245u},{6240u,245u},{5256u,221u},{5508u,221u}}},
{"q09",{{3100u,6u},{3263u,6u},{3318u,5u},{3818u,6u}}},
{"q10",{{112u,2598u},{201u,2593u},{34u,1820u},{123u,2071u}}},
{"q11",{{18u,4u},{60u,3u},{6u,4u},{72u,3u}}},
{"q12",{{4u,760u},{4u,720u},{4u,680u},{4u,640u}}},
{"q13",{{20u,20017u},{29u,29017u},{40u,40017u},{50u,50017u}}},
{"q14",{{25u,22u},{40u,33u},{53u,44u},{66u,55u}}},
{"q15",{{14u,52u},{12u,52u},{15u,160u},{18u,88u}}},
{"q16",{{2004u,24u},{2535u,26u},{3122u,28u},{3538u,29u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Acc { uint sum; uint count; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint target = (30u + 7u * c) * 1000u + 17u;
    uint i = 0u;
    for (; i < 64u; i++) {
        if (b[i] == target) break;
    }
    o[0] = i;
    o[1] = b[i];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Acc acc = {0u, 0u};
    for (uint i = 0u; i < 29u + c; i++) {
        if ((i + c) % 3u == 0u) continue;
        acc.sum += uint(a[i]);
        acc.count++;
    }
    o[0] = acc.sum;
    o[1] = acc.count;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint target = (20u + 3u * c) * 1000u + 34u;
    bool found = false;
    uint fi = 0u;
    uint fj = 0u;
    for (uint i = 0u; i < 16u && !found; i++) {
        for (uint j = 0u; j < 16u; j++) {
            if (b[i] + b[j] == target) {
                fi = i;
                fj = j;
                found = true;
                break;
            }
        }
    }
    o[0] = fi * 100u + fj;
    o[1] = b[fi] + b[fj];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint limit = (15u + c) * 1000u + 17u;
    uint i = c;
    uint v = 0u;
    do {
        v = b[i];
        i++;
    } while (v <= limit);
    o[0] = i;
    o[1] = v;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar target = uchar(((10u + 10u * c) * 7u + 3u) & 255u);
    uint result = 777u;
    uint i = 0u;
    for (; i < 64u; i++) {
        if (i == 32u) {
            result = 555u;
            break;
        }
        if (a[i] == target) {
            result = i;
            break;
        }
    }
    o[0] = result;
    o[1] = i;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 32u; i++) s[i] = uchar(255u);
    for (uint i = 0u; i < 29u; i++) s[i] = uchar(i + 3u);
    uint node = c;
    uint sum = 0u;
    uint count = 0u;
    while (node != 255u) {
        sum += uint(a[node]);
        count++;
        node = uint(s[node]);
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint target = (17u + 11u * c) * 1000u + 17u;
    int lo = 0;
    int hi = 63;
    int mid = 0;
    uint steps = 0u;
    while (lo <= hi) {
        mid = (lo + hi) / 2;
        steps++;
        if (b[mid] == target) break;
        else if (b[mid] < target) lo = mid + 1;
        else hi = mid - 1;
    }
    o[0] = uint(mid);
    o[1] = steps;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = uint(a[i * 5u + c]);
    for (uint i = 1u; i < 8u; i++) {
        uint key = v[i];
        int j = int(i) - 1;
        while (j >= 0 && v[j] > key) {
            v[j + 1] = v[j];
            j--;
        }
        v[j + 1] = key;
    }
    uint weighted = 0u;
    for (uint i = 0u; i < 8u; i++) weighted += (i + 1u) * v[i];
    o[0] = weighted;
    o[1] = v[7] - v[0];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint twos = 0u;
    for (uint i = 0u; i < 23u; i++) {
        uint x = uint(a[i + c]);
        switch (x & 3u) {
            case 0u: sum += x; break;
            case 1u: sum += 2u * x; break;
            case 2u: sum += 3u * x; twos++; break;
            default: sum += x / 2u; break;
        }
    }
    o[0] = sum;
    o[1] = twos;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[0] = uchar(10u + c);
    uint sum = uint(s[0]);
    for (uint i = 1u; i < 21u; i++) {
        s[i] = uchar(uint(s[i - 1u]) * 3u + uint(a[i]) + c);
        sum += uint(s[i]);
    }
    o[0] = uint(s[20]);
    o[1] = sum;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 1440u - 240u * c;
    uint y = 378u + 42u * c;
    uint steps = 0u;
    while (y != 0u) {
        uint r = x % y;
        x = y;
        y = r;
        steps++;
    }
    o[0] = x;
    o[1] = steps;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint state = 0u;
    uint count = 0u;
    uint score = 0u;
    for (uint i = 0u; i < 32u; i++) {
        uint x = uint(a[i + c]);
        switch (state) {
            case 0u:
                if ((x & 7u) == 6u) state = 1u;
                break;
            case 1u:
                if ((x & 7u) == 5u) state = 2u;
                else state = 0u;
                break;
            default:
                count++;
                score += i;
                state = 0u;
                break;
        }
    }
    o[0] = count;
    o[1] = score * 10u + state;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint limit = (20u + 10u * c) * 1000u + 17u;
    int found = -1;
    for (int i = 63; i >= 0; i--) {
        if (i % 3 == 0) continue;
        if (b[i] <= limit) {
            found = i;
            break;
        }
    }
    o[0] = uint(found);
    o[1] = b[found];
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar target = a[21u + 11u * c];
    bool found = false;
    uint fr = 0u;
    uint fc = 0u;
    uint steps = 0u;
    for (uint row = 0u; row < 8u && !found; row++) {
        for (uint col = 0u; col < 8u; col++) {
            steps++;
            if (a[row * 8u + col] == target) {
                fr = row;
                fc = col;
                found = true;
                break;
            }
        }
    }
    o[0] = fr * 10u + fc;
    o[1] = steps;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 11u + 6u * c;
    uint steps = 0u;
    uint maxv = n;
    while (n != 1u) {
        if ((n & 1u) == 0u) n /= 2u;
        else n = 3u * n + 1u;
        steps++;
        if (n > maxv) maxv = n;
    }
    o[0] = steps;
    o[1] = maxv;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint limit = 2000u + 500u * c;
    uint sum = 0u;
    uint i = 0u;
    while (i < 64u) {
        sum += uint(a[i + c]);
        i++;
        if (sum > limit) break;
    }
    o[0] = sum;
    o[1] = i;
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

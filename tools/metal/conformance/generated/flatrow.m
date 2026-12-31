// flatrow: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2017u,5017u},{8017u,11017u},{14017u,17017u},{20017u,23017u}}},
{"q02",{{7017u,11017u},{13017u,17017u},{19017u,23017u},{1017u,5017u}}},
{"q03",{{14017u,8017u},{15017u,9017u},{16017u,10017u},{17017u,11017u}}},
{"q04",{{4017u,5017u},{7017u,8017u},{10017u,11017u},{13017u,14017u}}},
{"q05",{{60136u,28068u},{92136u,44068u},{124136u,60068u},{156136u,76068u}}},
{"q06",{{65170u,13034u},{105170u,21034u},{145170u,29034u},{185170u,37034u}}},
{"q07",{{17u,5017u},{6017u,11017u},{12017u,17017u},{18017u,23017u}}},
{"q08",{{52136u,13017u},{60136u,14017u},{68136u,15017u},{76136u,16017u}}},
{"q09",{{21051u,14000u},{24051u,14000u},{27051u,14000u},{30051u,14000u}}},
{"q10",{{65085u,3017u},{60085u,2017u},{55085u,1017u},{50085u,17u}}},
{"q11",{{18051u,10000u},{21051u,12000u},{24051u,14000u},{27051u,16000u}}},
{"q12",{{84136u,7017u},{92136u,8017u},{100136u,9017u},{84136u,10017u}}},
{"q13",{{15102u,51102u},{51102u,87102u},{87102u,123102u},{123102u,15102u}}},
{"q14",{{60102u,15102u},{66102u,51102u},{72102u,87102u},{78102u,123102u}}},
{"q15",{{12051u,6017u},{27051u,11017u},{42051u,16017u},{57051u,21017u}}},
{"q16",{{51102u,15102u},{87102u,51102u},{123102u,87102u},{15102u,123102u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Pair { uint x; uint y; };

static uint row_sum(thread uint *base, uint row) {
    uint sum = 0u;
    for (uint col = 0u; col < 6u; col++) sum += base[row * 6u + col];
    return sum;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    thread uint *p = t;
    p += c * 6u;
    p += 2u;
    o[0] = *p;
    p += 3u;
    o[1] = *p;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup uint *p = t;
    p += ((c + 1u) & 3u) * 6u;
    p += 1u;
    o[0] = *p;
    p += 4u;
    o[1] = *p;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint col = 8u + c; // 8..11, crosses from row 1 into row 2
    o[0] = t[1u * 6u + col];
    o[1] = t[1u * 6u + (2u + c)];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ushort *u = reinterpret_cast<device ushort *>(s); // flat u[24] ushort
    for (uint i = 0u; i < 24u; i++) u[i] = ushort(b[i]);
    device uchar *p = reinterpret_cast<device uchar *>(u); // flat byte view p[48]
    uint byte_offset = (4u + c * 3u) * 2u;
    o[0] = uint(p[byte_offset]) | (uint(p[byte_offset + 1u]) << 8u);
    o[1] = uint(p[byte_offset + 2u]) | (uint(p[byte_offset + 3u]) << 8u);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint start = 4u + c * 4u; // window of 8 slides over row ends
    uint sum = 0u;
    uint even_sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += t[start + i];
        if ((i & 1u) == 0u) even_sum += t[start + i];
    }
    o[0] = sum;
    o[1] = even_sum;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    thread uint d[24]; // flat d[24]
    for (uint i = 0u; i < 24u; i++) { t[i] = b[i]; d[i] = 0u; }
    uint start = 2u + c * 4u; // copy of 10 starts in one row, ends in the next
    for (uint i = 0u; i < 10u; i++) d[i] = t[start + i];
    uint sum = 0u;
    for (uint i = 0u; i < 10u; i++) sum += d[i];
    o[0] = sum;
    o[1] = d[0] + d[9];
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    int row = int(c);
    o[0] = t[(row + 1) * 6 + (0 - 6)];
    o[1] = t[(row + 1) * 6 + (5 - 6)];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    int idx = int(c);
    uint sum = 0u;
    uint last = 0u;
    for (uint k = 0u; k < 8u; k++) {
        last = t[idx];
        sum += last;
        idx += ((k & 1u) == 0u) ? 7 : -5; // zigzag
    }
    o[0] = sum;
    o[1] = last;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint sum = 0u;
    uint last = 0u;
    for (uint k = 0u; k < 3u; k++) {
        last = t[c + k * 7u]; // diagonal, step 7
        sum += last;
    }
    o[0] = sum;
    o[1] = last - t[c];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    int idx = 23 - int(c); // from the last element, negative step
    uint sum = 0u;
    uint last = 0u;
    for (uint k = 0u; k < 5u; k++) {
        last = t[idx];
        sum += last;
        idx -= 5;
    }
    o[0] = sum;
    o[1] = last;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint stride = 5u + c; // 5, 6, 7, 8
    uint sum = 0u;
    uint last = 0u;
    for (uint k = 0u; k < 3u; k++) {
        last = t[1u + k * stride];
        sum += last;
    }
    o[0] = sum;
    o[1] = last - t[1];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint sum = 0u;
    uint last = 0u;
    for (uint k = 0u; k < 8u; k++) {
        last = t[(20u + c + k * 5u) % 24u]; // wrap modulo 24
        sum += last;
    }
    o[0] = sum;
    o[1] = last;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    o[0] = row_sum(t, c);
    o[1] = row_sum(t, (c + 1u) & 3u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint idx = 0u; // one shared running index
    uint picked = 0u;
    uint row_total = 0u;
    for (uint row = 0u; row < 4u; row++) {
        for (uint col = 0u; col < 6u; col++) {
            if ((idx % 4u) == c) picked += t[idx];
            if (row == c) row_total += t[idx];
            idx++;
        }
    }
    o[0] = picked;
    o[1] = row_total;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Pair *p = reinterpret_cast<device Pair *>(s); // flat p[12] Pair
    for (uint i = 0u; i < 12u; i++) { p[i].x = b[i * 2u]; p[i].y = b[i * 2u + 1u]; }
    device uint *w = reinterpret_cast<device uint *>(p); // flat w[24] uint words
    uint start = 3u + c * 5u;
    o[0] = w[start] + w[start + 1u] + w[start + 2u];
    o[1] = w[start + 3u];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    thread uint t[24]; // flat t[24], 4 rows of 6
    for (uint i = 0u; i < 24u; i++) t[i] = b[i];
    uint other = (c + 1u) & 3u;
    for (uint k = 0u; k < 6u; k++) { // swap two rows by a flat loop
        uint tmp = t[c * 6u + k];
        t[c * 6u + k] = t[other * 6u + k];
        t[other * 6u + k] = tmp;
    }
    uint sum0 = 0u;
    uint sum1 = 0u;
    for (uint k = 0u; k < 6u; k++) {
        sum0 += t[c * 6u + k];
        sum1 += t[other * 6u + k];
    }
    o[0] = sum0;
    o[1] = sum1;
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

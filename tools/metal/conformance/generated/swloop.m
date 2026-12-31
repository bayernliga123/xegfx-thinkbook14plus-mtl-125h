// swloop: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{276u,16u},{282u,26u},{276u,24u},{270u,22u}}},
{"q02",{{12072u,4u},{12068u,4u},{12080u,4u},{12076u,4u}}},
{"q03",{{11344u,11u},{11344u,11u},{11344u,11u},{14455u,14u}}},
{"q04",{{2142u,3u},{4231u,3u},{4242u,4u},{5242u,4u}}},
{"q05",{{1033u,3u},{1046u,4u},{1060u,5u},{1075u,6u}}},
{"q06",{{346u,3u},{364u,3u},{445u,4u},{346u,3u}}},
{"q07",{{8888u,8u},{4444u,4u},{3333u,3u},{2222u,2u}}},
{"q08",{{28u,30u},{31u,30u},{23u,10u},{22u,20u}}},
{"q09",{{223u,7u},{332u,8u},{333u,9u},{334u,10u}}},
{"q10",{{25u,2u},{27u,91u},{25u,4u},{27u,93u}}},
{"q11",{{2226u,2u},{2242u,2u},{2339u,2u},{3246u,3u}}},
{"q12",{{30870u,26068u},{32760u,27076u},{34650u,28084u},{36540u,29092u}}},
{"q13",{{217u,615u},{367u,519u},{271u,654u},{925u,654u}}},
{"q14",{{200u,2u},{301u,3u},{155u,4u},{190u,5u}}},
{"q15",{{345u,2u},{418u,3u},{498u,0u},{585u,1u}}},
{"q16",{{472u,5u},{473u,5u},{474u,5u},{475u,5u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Pair { uint x; uint y; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, n = 0u;
    for (uint i = 0u; i < 12u; i++) {
        switch ((i + c) % 6u) {
        case 0: acc += 10u + i; n += i; break;
        case 1: for (uint j = 0u; j < 3u; j++) { acc += j + 1u; n++; } break;
        case 2: acc += 100u; break;
        case 3: for (uint j = 0u; j < 2u; j++) { acc += i + j; n++; } break;
        case 4: acc += 5u; break;
        default: acc += 1u; break;
        }
    }
    o[0] = acc; o[1] = n;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, skipped = 0u;
    for (uint i = 0u; i < 16u; i++) {
        switch ((i + c) % 4u) {
        case 0: skipped++; continue;
        case 1: acc += i; break;
        case 2: acc += 10u; break;
        default: acc += 1u; break;
        }
        acc += 1000u;
    }
    o[0] = acc; o[1] = skipped;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, steps = 0u;
    bool stop = false;
    for (uint i = 0u; i < 20u; i++) {
        steps = i;
        switch (i % 3u) {
        case 0: acc += 1u; break;
        case 1: acc += 10u; break;
        default:
            if (i >= 9u + c) stop = true; else acc += 100u;
            break;
        }
        if (stop) break;
        acc += 1000u;
    }
    o[0] = acc; o[1] = steps;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, hits = 0u;
    for (uint i = 0u; i < 6u + c; i++) {
        switch ((i + c) % 4u) {
        case 0: acc += 1u; hits++; [[fallthrough]];
        case 1: acc += 10u; break;
        case 2: acc += 100u; hits++; [[fallthrough]];
        default: acc += 1000u; break;
        }
    }
    o[0] = acc; o[1] = hits;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u;
    for (uint i = 0u; i < 10u; i++) {
        switch (i == 3u + c ? 1u : 0u) {
        case 1: o[0] = acc + 1000u; o[1] = i; return;
        default: acc += i + 10u; break;
        }
    }
    o[0] = acc; o[1] = 99u;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, cnt = 0u;
    for (uint i = 0u; i < 10u; i++) {
        switch ((i + c) % 3u) {
        case 0:
            switch (i % 2u) {
            case 0: acc += 1u; break;
            default: acc += 2u; break;
            }
            break;
        case 1:
            switch ((i / 3u) % 2u) {
            case 0: acc += 10u; break;
            default: acc += 20u; break;
            }
            break;
        default: acc += 100u; cnt++; break;
        }
    }
    o[0] = acc; o[1] = cnt;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, steps = 0u;
    for (uint i = 0u; i < 8u; i++) {
        steps++;
        for (uint j = 0u; j < 4u; j++) {
            switch ((j + c) % 4u) {
            case 0: acc += 1u; break;
            case 1: acc += 10u; break;
            case 2: i += c; acc += 100u; break;
            default: acc += 1000u; break;
            }
        }
    }
    o[0] = acc; o[1] = steps;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u, code = 0u;
    for (uint i = 0u; i < 7u + c; i++) {
        switch ((i + c) % 5u) {
        case 0:
            if (i > 7u) { o[0] = acc; o[1] = 10u; return; }
            acc += 1u; break;
        case 1:
            if (acc > 20u) { o[0] = acc; o[1] = 20u; return; }
            acc += 10u; break;
        default: acc += 2u; break;
        }
    }
    code = 30u;
    o[0] = acc; o[1] = code;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u, acc = 0u, cnt = 0u;
    do {
        switch ((i + c) % 3u) {
        case 0: acc += 1u; break;
        case 1: acc += 10u; break;
        default: acc += 100u; break;
        }
        i++; cnt++;
    } while (i < 7u + c);
    o[0] = acc; o[1] = cnt;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = 0u;
    for (uint i = 0u; i < 6u; i++) {
        switch ((i + c) % 3u) {
        case 0: acc += 2u; break;
        case 1: acc += 3u; break;
        default: acc += 5u; break;
        }
    }
    switch (c % 2u) {
    case 0: o[0] = simd_sum(acc + 5u); o[1] = simd_sum(c + 2u); break;
    default: o[0] = acc + 7u; o[1] = 90u + c; break;
    }
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[1];
    uint acc = 0u;
    for (uint i = 0u; i < 9u; i++) {
        switch ((i + c) % 4u) {
        case 0: acc += 1u; break;
        case 1: acc += 10u; break;
        case 2: acc += 100u; break;
        default: acc += 1000u; break;
        }
    }
    tg[0] = acc;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    o[0] = tg[0] + uint(a[c]); o[1] = tg[0] / 1000u;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint A[5][7], B[7][6], C[5][6];
    for (uint r = 0u; r < 5u; r++)
        for (uint k = 0u; k < 7u; k++) A[r][k] = (r + 1u) * (k + 2u) + c;
    for (uint k = 0u; k < 7u; k++)
        for (uint col = 0u; col < 6u; col++) B[k][col] = (k + 1u) + col * 2u;
    for (uint r = 0u; r < 5u; r++)
        for (uint col = 0u; col < 6u; col++) C[r][col] = 0u;
    for (uint br = 0u; br < 4u; br += 2u)
        for (uint bc = 0u; bc < 4u; bc += 2u)
            for (uint r = br; r < br + 2u; r++)
                for (uint col = bc; col < bc + 2u; col++)
                    for (uint k = 0u; k < 7u; k++) C[r][col] += A[r][k] * B[k][col];
    // handle trailing rows
    for (uint r = 4u; r < 5u; r++)
        for (uint col = 0u; col < 6u; col++)
            for (uint k = 0u; k < 7u; k++) C[r][col] += A[r][k] * B[k][col];
    // handle trailing columns
    for (uint r = 0u; r < 4u; r++)
        for (uint col = 4u; col < 6u; col++)
            for (uint k = 0u; k < 7u; k++) C[r][col] += A[r][k] * B[k][col];
    uint sum = 0u;
    for (uint r = 0u; r < 5u; r++)
        for (uint col = 0u; col < 6u; col++) sum += C[r][col];
    o[0] = sum; o[1] = C[4][5] * 10u + C[0][0];
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair p; p.x = 1u + c; p.y = 2u;
    for (uint i = 0u; i < 16u; i++) {
        uint gate = (i + c) % 4u;
        switch (gate) {
        case 0: p.x = p.x * 2u + 1u; break;
        case 1: p.y = p.y + p.x; break;
        case 2: p.x = p.x + p.y; break;
        default: p.y = p.y * 2u + 3u; p.x = p.x / 2u + 1u; break;
        }
    }
    o[0] = p.x; o[1] = p.y;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v = b[2u + c] / 1000u, acc = 0u;
    switch (v) {
    case 0: acc = 1u; break;
    case 1: acc = 101u; break;
    case 2: acc = 200u + c; break;
    case 3: acc = 300u + c; break;
    default:
        for (uint j = 0u; j < 5u; j++) acc += uint(a[j + c]);
        break;
    }
    o[0] = acc; o[1] = v;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 10u + c, acc = 0u, i = 0u;
    for (; i + 3u < n; i += 4u)
        acc += uint(a[i]) + uint(a[i + 1u]) + uint(a[i + 2u]) + uint(a[i + 3u]);
    uint tail = n - i;
    switch (tail) {
    case 3: acc += uint(a[i + 2u]); [[fallthrough]];
    case 2: acc += uint(a[i + 1u]); [[fallthrough]];
    case 1: acc += uint(a[i]); [[fallthrough]];
    default: break;
    }
    o[0] = acc; o[1] = tail;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar txt[14] = {'1','2',',','7',';','3','0','4',',','9','9',';','5', uchar('0' + c)};
    uint state = 0u, cur = 0u, sum = 0u, cnt = 0u;
    for (uint i = 0u; i < 14u; i++) {
        bool digit = txt[i] >= '0' && txt[i] <= '9';
        switch (state) {
        case 0:
            if (digit) { cur = uint(txt[i] - '0'); state = 1u; }
            break;
        case 1:
            if (digit) {
                cur = cur * 10u + uint(txt[i] - '0');
            } else {
                sum += cur; cnt++; cur = 0u;
                state = txt[i] == ';' ? 2u : 0u;
            }
            break;
        default:
            if (digit) { cur = uint(txt[i] - '0'); state = 1u; }
            else state = 0u;
            break;
        }
    }
    if (state == 1u) { sum += cur; cnt++; }
    o[0] = sum; o[1] = cnt;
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

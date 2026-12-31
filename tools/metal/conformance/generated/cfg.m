// cfg: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{105u,1u},{209u,2u},{310u,3u},{1390u,0u}}},
{"q02",{{102u,20021u},{201u,31032u},{300u,42043u},{307u,53054u}}},
{"q03",{{730u,10u},{1071u,14u},{1095u,15u},{1168u,16u}}},
{"q04",{{312u,1504u},{445u,1905u},{409u,1805u},{378u,1705u}}},
{"q05",{{4253u,4u},{5352u,5u},{6353u,6u},{6363u,6u}}},
{"q06",{{415u,1110u},{676u,1413u},{1000u,1716u},{1387u,2019u}}},
{"q07",{{738u,100u},{739u,110u},{740u,120u},{741u,130u}}},
{"q08",{{220u,169221u},{279u,162204u},{345u,154187u},{418u,145170u}}},
{"q09",{{868u,11u},{2339u,22u},{3810u,33u},{5281u,44u}}},
{"q10",{{11000u,14u},{11110u,15u},{110u,11u},{110u,11u}}},
{"q11",{{1000u,2000u},{1571u,2571u},{1002u,2002u},{1503u,2503u}}},
{"q12",{{85u,5u},{10085u,5u},{315u,7u},{40u,5u}}},
{"q13",{{82u,41u},{217u,72u},{885u,153u},{1530u,204u}}},
{"q14",{{9u,16u},{20u,88u},{10u,40u},{26u,100u}}},
{"q15",{{10u,6u},{23u,3u},{36u,6u},{999u,6u}}},
{"q16",{{6060u,348u},{6258u,348u},{7347u,348u},{8247u,348u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Acc {
    uint sum;
    uint count;
};

static uint find_pair(device const uint *b, uint c, thread uint &steps) {
    uint target = (20u + c * 11u) * 1000u + 17u;
    for (uint i = 0u; i < 8u; i++) {
        for (uint j = 0u; j < 8u; j++) {
            steps++;
            uint k = i * 8u + j;
            if (b[k] == target) {
                return k;
            }
        }
    }
    return 999u;
}

static bool step_le(thread uint &i, thread uint &calls, uint limit) {
    calls++;
    i++;
    return i <= limit;
}

static bool bump(thread uint &n, uint add) {
    n += add;
    return true;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint val = 0u;
    uint exit_code = 0u;
    for (uint i = 0u; i < 20u; i++) {
        if (c == 0u && i == 5u) { val = 100u + i; exit_code = 1u; break; }
        if (c == 1u && i == 9u) { val = 200u + i; exit_code = 2u; break; }
        if (c == 2u && a[i] == 73u) { val = 300u + i; exit_code = 3u; break; }
        val += uint(a[i]);
    }
    o[0] = val;
    o[1] = exit_code;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool found = false;
    uint fi = 0u;
    uint fj = 0u;
    for (uint i = 0u; i < 8u; i++) {
        for (uint j = 0u; j < 8u; j++) {
            if (i * 8u + j == 10u + c * 7u) {
                fi = i;
                fj = j;
                found = true;
                break;
            }
        }
        if (found) {
            break;
        }
    }
    uint steps = 0u;
    uint k = find_pair(b, c, steps);
    o[0] = fi * 100u + fj;
    o[1] = k * 1000u + steps;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Acc acc = {0u, 0u};
    uint i = 0u;
    do {
        i++;
        if (i % (c + 2u) == 0u) {
            continue;
        }
        acc.sum += uint(a[i]);
        acc.count++;
    } while (i < 20u);
    o[0] = acc.sum;
    o[1] = acc.count;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint hits = 0u;
    uint count = 0u;
    bool done = false;
    for (uint i = 0u; i < 30u; i++) {
        switch ((i + c) % 5u) {
            case 0u:
                continue;
            case 1u:
                sum += 1u;
                break;
            case 2u:
                sum += uint(a[i]);
                break;
            case 3u:
                hits++;
                if (i >= 18u) {
                    done = true;
                }
                break;
            default:
                sum += 10u;
                break;
        }
        count++;
        if (done) {
            break;
        }
    }
    o[0] = sum;
    o[1] = count * 100u + hits;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint defaults = 0u;
    for (uint i = 0u; i < 9u + c; i++) {
        switch ((i + c) % 4u) {
            case 0u:
                sum += 1u;
                // fallthrough
            case 1u:
                sum += 10u;
                break;
            case 2u:
                sum += 100u;
                // fallthrough into default
            default:
                defaults++;
                sum += 1000u;
                break;
        }
    }
    o[0] = sum;
    o[1] = defaults;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u;
    uint calls = 0u;
    uint sum = 0u;
    uint count = 0u;
    while (step_le(i, calls, 10u + c * 3u)) {
        sum += uint(a[i]);
        count++;
    }
    o[0] = sum;
    o[1] = calls * 100u + count;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 10u + c;
    uint sum = 500u + c + uint(s[0]);
    uint count = 0u;
    while (i < 10u) {
        sum += uint(a[i]);
        count++;
        i++;
    }
    for (uint j = 20u; j < 10u; j++) {
        sum += b[j];
        count++;
    }
    o[0] = sum;
    o[1] = i * 10u + count;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u;
    uint sum = 0u;
    while (i < 8u + c) {
        sum += uint(a[i]);
        i++;
    }
    uint j = i - 1u;
    uint sum2 = 0u;
    while (j < 20u) {
        sum2 += b[j];
        j++;
    }
    o[0] = sum;
    o[1] = sum2;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = uint(a[10u + c * 5u]);
    uint v;
    uint branch;
    if (x < 80u) {
        v = x + 1u;
        branch = 1u;
    } else if (x < 120u) {
        v = x + 2u;
        branch = 2u;
    } else if (x < 160u) {
        v = x + 3u;
        branch = 3u;
    } else {
        v = x + 4u;
        branch = 4u;
    }
    uint y = uint(a[5u + c * 7u]);
    if (y < 80u) {
        v += 10u;
        branch += 10u;
    } else if (y < 120u) {
        v += 20u;
        branch += 20u;
    } else if (y < 180u) {
        v += 30u;
        branch += 30u;
    } else {
        v += 40u;
        branch += 40u;
    }
    v = v * 10u + branch;
    v += b[c];
    o[0] = v;
    o[1] = branch;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint calls = 0u;
    bool r1 = (c >= 1u) && bump(calls, 10u);
    bool r2 = (c == 0u) || bump(calls, 100u);
    bool r3 = (c < 2u) && bump(calls, 1000u);
    bool r4 = (c >= 2u) || bump(calls, 10000u);
    o[0] = calls;
    o[1] = (r1 ? 1u : 0u) | (r2 ? 2u : 0u) | (r3 ? 4u : 0u) | (r4 ? 8u : 0u);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    o[0] = 1000u + c;
    o[1] = 2000u + c;
    if (c % 2u == 0u) {
        return;
    }
    o[0] += 500u;
    o[1] += 500u;
    if (c == 3u) {
        return;
    }
    o[0] += 70u;
    o[1] += 70u;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint count = 0u;
    switch (c) {
        case 0u: {
            for (uint i = 0u; i < 5u; i++) {
                sum += uint(a[i]);
                count++;
            }
            break;
        }
        case 1u: {
            for (uint i = 0u; i < 5u; i++) {
                sum += b[i];
                count++;
            }
            break;
        }
        case 2u: {
            uint i = 0u;
            while (i < 7u) {
                sum += uint(a[i * 2u]);
                count++;
                i++;
            }
            break;
        }
        default: {
            for (uint i = 10u; i > 5u; i--) {
                sum += i;
                count++;
            }
            break;
        }
    }
    o[0] = sum;
    o[1] = count;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = 0u;
    uint sum = 0u;
    uint reason = 0u;
    while (true) {
        i++;
        sum += uint(a[i]);
        if (c == 0u && i == 4u) { reason = 1u; break; }
        if (c == 1u && sum > 200u) { reason = 2u; break; }
        if (c == 2u && a[i] == 108u) { reason = 3u; break; }
        if (i >= 20u) { reason = 4u; break; }
    }
    o[0] = sum;
    o[1] = i * 10u + reason;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = 12u + c * 7u;
    uint steps = 0u;
    uint peak = n;
    while (n != 1u && steps < 200u) {
        if (n % 2u == 0u) {
            n /= 2u;
        } else {
            n = 3u * n + 1u;
        }
        steps++;
        if (n > peak) {
            peak = n;
        }
    }
    o[0] = steps;
    o[1] = peak;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint target = (10u + c * 13u) * 1000u + 17u;
    if (c == 3u) {
        target += 500u;
    }
    uint lo = 0u;
    uint hi = 63u;
    uint probes = 0u;
    uint found = 999u;
    while (lo <= hi) {
        uint mid = (lo + hi) / 2u;
        probes++;
        if (b[mid] == target) {
            found = mid;
            break;
        } else if (b[mid] < target) {
            lo = mid + 1u;
        } else {
            if (mid == 0u) {
                break;
            }
            hi = mid - 1u;
        }
    }
    o[0] = found;
    o[1] = probes;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint state = c;
    uint score = 0u;
    uint transitions = 0u;
    for (uint i = 0u; i < 48u; i++) {
        uint ch = uint(a[i]);
        switch (state) {
            case 0u:
                if (ch % 3u == 0u) {
                    state = 1u;
                } else if (ch % 3u == 1u) {
                    state = 2u;
                } else {
                    state = 0u;
                }
                score += 1u;
                break;
            case 1u:
                state = (ch % 4u == 0u) ? 3u : 0u;
                score += 10u;
                break;
            case 2u:
                if (ch % 5u == 0u) {
                    state = 3u;
                } else if (ch % 2u == 0u) {
                    state = 1u;
                } else {
                    state = 2u;
                }
                score += 100u;
                break;
            default:
                state = (ch % 2u == 0u) ? 0u : 2u;
                score += 1000u;
                break;
        }
        transitions++;
        s[i] = uchar(state);
    }
    o[0] = score;
    o[1] = state * 100u + transitions;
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

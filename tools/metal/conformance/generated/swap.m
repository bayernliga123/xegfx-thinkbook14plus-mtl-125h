// swap: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4224u,15280u},{4276u,17069u},{4328u,18858u},{4380u,20647u}}},
{"q02",{{25251u,14917u},{28251u,15917u},{31251u,16917u},{34251u,17917u}}},
{"q03",{{6348u,4360190u},{6633u,4819973u},{4614u,5280012u},{4899u,5740051u}}},
{"q04",{{88485u,49834u},{93485u,51834u},{98485u,53834u},{103485u,55834u}}},
{"q05",{{3205u,118778u},{3420u,114400u},{3855u,122372u},{4094u,116974u}}},
{"q06",{{41468u,418017u},{44268u,419017u},{49468u,420017u},{52268u,421017u}}},
{"q07",{{144204u,24034u},{168238u,24034u},{192272u,24034u},{216306u,24034u}}},
{"q08",{{8350u,46969u},{9085u,56969u},{9715u,66969u},{10240u,76969u}}},
{"q09",{{28085u,18034u},{66102u,35034u},{122119u,56034u},{199136u,81034u}}},
{"q10",{{13486u,27471u},{14116u,29270u},{12442u,31069u},{13072u,32868u}}},
{"q11",{{71028u,30502u},{79140u,32530u},{87378u,34302u},{94978u,36074u}}},
{"q12",{{21295u,3360u},{26962u,1326u},{36048u,1892u},{42760u,2458u}}},
{"q13",{{4072u,21136u},{4076u,23433u},{4080u,25730u},{4084u,28027u}}},
{"q14",{{23580u,11340u},{23660u,11370u},{23740u,11400u},{23820u,11430u}}},
{"q15",{{399610u,606u},{431678u,606u},{467429u,606u},{506697u,606u}}},
{"q16",{{243975u,39991u},{261965u,41790u},{279955u,43589u},{297945u,45388u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct UPtrPair { device const uchar *p; device const uchar *q; };
struct PtrPair { device const uint *p; device const uint *q; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 12u; i++) s[10u + i] = uchar(200u - 3u * i);
    UPtrPair pair;
    pair.p = a + c;
    pair.q = s + 10u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += uint(*pair.p) * (i + 1u);
        pair.p++;
        pair.q++;
        device const uchar *t = pair.p;
        pair.p = pair.q;
        pair.q = t;
    }
    o[0] = sum;
    o[1] = uint(*pair.p) * 256u + uint(*pair.q);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *su = (device uint *)s;
    for (uint i = 0u; i < 12u; i++) su[i] = 5000u + 100u * i;
    PtrPair pair;
    pair.p = b + c;
    pair.q = su;
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) {
        sum += *pair.p;
        pair.p += 2u;
        pair.q += 1u;
        device const uint *t = pair.p;
        pair.p = pair.q;
        pair.q = t;
    }
    o[0] = sum;
    o[1] = *pair.p + *pair.q;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 12u; i++) {
        s[20u + i] = uchar(90u + 5u * i);
        s[32u + i] = uchar(150u + 5u * i);
    }
    device const uchar *p = a + c;
    device const uchar *q = s + 20u + c;
    device const uchar *r = a + 100u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 9u; i++) {
        sum += uint(*p) * (i + 1u);
        p++;
        q++;
        r++;
        device const uchar *t = p;
        p = q;
        q = r;
        r = t;
    }
    o[0] = sum;
    o[1] = uint(*p) * 65536u + uint(*q) * 256u + uint(*r);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *su = (device uint *)s;
    for (uint i = 0u; i < 12u; i++) su[i] = 9000u - 400u * i;
    device const uint *p = b + c;
    device const uint *q = su + 1u;
    device const uint *r = b + 30u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 7u; i++) {
        sum += *p;
        p++;
        q++;
        r++;
        device const uint *t = r;
        r = q;
        q = p;
        p = t;
    }
    o[0] = sum;
    o[1] = *p + *q + *r;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 12u; i++) {
        s[20u + i] = uchar(40u + 5u * i);
        s[32u + i] = uchar(100u + 5u * i);
    }
    device const uchar *p = a + c;
    device const uchar *q = s + 20u + c;
    uint sum = 0u;
    uint swaps = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uint v = uint(*p);
        sum += v * (i + 1u);
        p++;
        q++;
        if ((v & 1u) != 0u) {
            device const uchar *t = p;
            p = q;
            q = t;
            swaps++;
        }
    }
    o[0] = sum;
    o[1] = swaps * 10000u + uint(*p) * 256u + uint(*q);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *su = (device uint *)s;
    for (uint i = 0u; i < 12u; i++) su[i] = 3000u + 700u * i;
    device const uint *p = b + c;
    device const uint *q = su + 2u;
    uint sum = 0u;
    uint swaps = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += *p;
        p++;
        q++;
        if ((uint(a[40u + i + c]) & 1u) != 0u) {
            device const uint *t = p;
            p = q;
            q = t;
            swaps++;
        }
    }
    o[0] = sum;
    o[1] = swaps * 100000u + *p + *q;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *p = b + c;
    device const uint *q = b + 24u - c;
    uint sum = 0u;
    for (uint i = 0u; i < 6u + c; i++) {
        sum += *p + *q;
        p++;
        q--;
    }
    o[0] = sum;
    o[1] = *p + *q;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *p = a + 2u + c;
    device const uchar *q = a + 17u - c;
    uint sum = 0u;
    uint swaps = 0u;
    for (uint i = 0u; i < 10u; i++) {
        sum += uint(*p) * 16u + uint(*q);
        p++;
        q--;
        if (p > q) {
            device const uchar *t = p;
            p = q;
            q = t;
            swaps++;
        }
    }
    o[0] = sum;
    o[1] = swaps * 10000u + uint(*p) * 256u + uint(*q);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *cur = b + c;
    device const uint *prev = cur;
    uint sum = 0u;
    for (uint i = 0u; i < 5u + c; i++) {
        sum += (*cur - *prev) + *cur;
        prev = cur;
        cur += 2u + c;
    }
    o[0] = sum;
    o[1] = *prev + *cur;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar *cur = a + 120u + c;
    device const uchar *prev = cur;
    uint sum = 0u;
    for (uint i = 0u; i < 9u; i++) {
        sum += (uint(*prev) + uint(*cur)) * (i + 1u);
        prev = cur;
        cur -= 4u;
    }
    o[0] = sum;
    o[1] = uint(*prev) * 256u + uint(*cur);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg[24];
    for (uint i = 0u; i < 12u; i++) {
        tg[i] = b[i] + uint(a[i + c]);
        tg[12u + i] = b[12u + i] + uint(a[30u + i + c]);
    }
    threadgroup uint *cur = tg + c;
    threadgroup uint *prev = cur;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += *cur + (*cur - *prev);
        prev = cur;
        cur += 2u;
    }
    o[0] = sum;
    o[1] = *prev + *cur;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint loc[24];
    for (uint i = 0u; i < 12u; i++) {
        loc[i] = uint(a[50u + i + c]) * 10u + i;
        loc[12u + i] = uint(a[80u + i + c]) * 10u + 12u + i;
    }
    thread uint *cur = loc + 1u + c;
    thread uint *prev = cur;
    uint sum = 0u;
    for (uint i = 0u; i < 5u + c; i++) {
        sum += *cur * (i + 1u);
        prev = cur;
        cur += 2u;
    }
    o[0] = sum;
    o[1] = *prev + *cur;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uchar tg[32];
    for (uint i = 0u; i < 12u; i++) {
        tg[i] = uchar(10u + 9u * i);
        tg[16u + i] = uchar(200u - 7u * i);
    }
    threadgroup uchar *p = tg + c;
    threadgroup uchar *q = tg + 16u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += uint(*p) * (i + 1u);
        p++;
        q++;
        threadgroup uchar *t = p;
        p = q;
        q = t;
    }
    o[0] = sum;
    o[1] = uint(*p) * 256u + uint(*q);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint loc[36];
    for (uint i = 0u; i < 12u; i++) {
        loc[i] = 100u + 10u * i;
        loc[12u + i] = 1000u + 10u * i;
        loc[24u + i] = 10000u + 10u * i;
    }
    thread uint *p = loc + c;
    thread uint *q = loc + 12u + c;
    thread uint *r = loc + 24u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        sum += *p;
        p++;
        q++;
        r++;
        thread uint *t = p;
        p = q;
        q = r;
        r = t;
    }
    o[0] = sum;
    o[1] = *p + *q + *r;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *su = (device uint *)s;
    for (uint i = 0u; i < 8u; i++) su[i] = 700u + 1700u * i;
    device const uint *p = b + c;
    device const uint *pe = b + c + 6u;
    device const uint *q = su;
    device const uint *qe = su + 6u;
    uint sum = 0u;
    uint taken_b = 0u;
    uint taken_s = 0u;
    for (uint i = 0u; i < 12u; i++) {
        uint v;
        if (q == qe || (p != pe && *p < *q)) {
            v = *p;
            p++;
            taken_b++;
        } else {
            v = *q;
            q++;
            taken_s++;
        }
        sum += v * (i + 1u);
    }
    o[0] = sum;
    o[1] = taken_b * 100u + taken_s;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 12u; i++) {
        s[10u + i] = uchar(20u + 7u * i);
        s[22u + i] = uchar(104u + 7u * i);
    }
    device const uchar *p = a + 90u + c;
    device const uchar *q = s + 10u + c;
    uint sum = 0u;
    for (uint i = 0u; i < 10u; i++) {
        sum += uint(*p) * 256u + uint(*q);
        p -= 2u;
        q += 3u;
        device const uchar *t = p;
        p = q;
        q = t;
    }
    o[0] = sum;
    o[1] = uint(*p) * 256u + uint(*q);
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

// half4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{93u,98u},{137u,142u},{181u,186u},{128u,133u}}},
{"q02",{{20u,27u},{31u,38u},{26u,33u},{37u,44u}}},
{"q03",{{7u,13u},{21u,20u},{35u,27u},{49u,34u}}},
{"q04",{{91u,1068u},{105u,1075u},{119u,1082u},{133u,1089u}}},
{"q05",{{7u,10u},{8u,12u},{9u,14u},{10u,16u}}},
{"q06",{{40u,10u},{40u,10u},{47u,17u},{50u,20u}}},
{"q07",{{16711680u,4u},{16711935u,5u},{16776960u,6u},{16777215u,7u}}},
{"q08",{{1073757184u,12u},{1073758208u,22u},{1073758720u,32u},{1073759232u,42u}}},
{"q09",{{716u,7u},{710u,12u},{704u,17u},{698u,22u}}},
{"q10",{{45u,10u},{55u,11u},{66u,12u},{78u,13u}}},
{"q11",{{22u,44u},{22u,44u},{11u,33u},{11u,33u}}},
{"q12",{{24u,12u},{38u,26u},{52u,40u},{66u,54u}}},
{"q13",{{2u,5u},{3u,5u},{4u,5u},{5u,5u}}},
{"q14",{{1u,3u},{2u,10u},{3u,17u},{3u,24u}}},
{"q15",{{3u,143u},{10u,150u},{17u,157u},{18u,164u}}},
{"q16",{{123u,6u},{456u,16u},{789u,26u},{123u,9u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct HalfBox {
    half v[4];
};

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half sum = half(a[c]) + half(a[10u + c]) + half(b[c] % 97u);
    o[0] = uint(sum);
    o[1] = uint(sum + half(5));
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half4 v = half4(half(a[c] & 15u), half(2), half(3), half(4));
    half4 w = half4(half(1), half(2), half(3), half(c + 1u));
    half d = dot(v, w);
    o[0] = uint(d);
    o[1] = uint(d + half(7));
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half h = half(a[c]) + half(0.5f);
    float f = float(h);
    o[0] = uint(f * 2.0f);
    o[1] = uint(f + 10.0f);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device half *hp = reinterpret_cast<device half *>(s);
    hp[0] = half(a[c]) + half(20);
    hp[1] = half(a[5u + c]) + half(30);
    o[0] = uint(hp[0] + hp[1]);
    o[1] = uint(hp[1]) + (s[4] == 0xEEu ? 1000u : 0u);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half2x2 m = half2x2(half2(half(1), half(2)), half2(half(3), half(4)));
    half2 v = half2(half(c + 1u), half(2));
    half2 r = m * v;
    o[0] = uint(r.x);
    o[1] = uint(r.y);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half y = clamp(half(a[c]), half(10), half(20));
    half z = mix(y, half(30), half(0.5f));
    o[0] = uint(z * half(2));
    o[1] = uint(y);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half4 v = half4(half(c & 1u), half((c >> 1u) & 1u), half(1), half(0));
    uint p = pack_half_to_unorm4x8(v);
    half4 u = unpack_unorm4x8_to_half(p);
    o[0] = p;
    o[1] = uint(u.x + u.y * half(2) + u.z * half(4) + u.w * half(8));
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half2 h = half2(half(c + 1u), half(2));
    uint u = as_type<uint>(h);
    half2 r = as_type<half2>(u);
    o[0] = u;
    o[1] = uint(r.x * half(10) + r.y);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half3 u = half3(half(c + 1u), half(2), half(3));
    half3 v = half3(half(4), half(5), half(6));
    half3 w = cross(u, v);
    o[0] = uint(int(w.x) + 10) * 100u + uint(int(w.y) + 10);
    o[1] = uint(int(w.z) + 10);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half i = half(0);
    half sum = half(0);
    for (; i < half(10u + c); i += half(1)) {
        sum += i;
    }
    o[0] = uint(sum);
    o[1] = uint(i);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half x = select(half(11), half(22), c < 2u);
    half y = select(half(44), half(33), a[c] > 10u);
    o[0] = uint(x);
    o[1] = uint(y);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HalfBox box;
    box.v[0] = half(a[c]);
    box.v[1] = half(a[c + 1u]);
    box.v[2] = half(5);
    box.v[3] = half(6);
    o[0] = uint(box.v[0] + box.v[1] + box.v[2] + box.v[3]);
    o[1] = uint(box.v[0] * half(2) + box.v[3]);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half x = half(2.5f) + half(c);
    o[0] = uint(floor(x));
    o[1] = uint(fract(x) * half(10));
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half x = half(a[c]);
    uint r = 4u;
    if (x < half(5)) {
        r = 1u;
    } else if (x < half(15)) {
        r = 2u;
    } else if (x < half(25)) {
        r = 3u;
    }
    o[0] = r;
    o[1] = uint(x);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half x = half(a[c]);
    half y = half(a[20u + c]);
    half z = half(15u + c);
    o[0] = uint(min(min(x, y), z));
    o[1] = uint(max(max(x, y), z));
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half3x3 m = half3x3(half3(half(1), half(2), half(3)),
                         half3(half(4), half(5), half(6)),
                         half3(half(7), half(8), half(9)));
    half3 col = m[c % 3u];
    o[0] = uint(col.x * half(100) + col.y * half(10) + col.z);
    o[1] = uint(col.x + col.y + col.z + half(c));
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

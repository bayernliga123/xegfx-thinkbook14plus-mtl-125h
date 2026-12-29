// tables2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10u,58u},{113u,129u},{37u,19u},{148u,100u}}},
{"q02",{{37u,58u},{129u,113u},{37u,58u},{129u,113u}}},
{"q03",{{10u,19u},{113u,129u},{202u,203u},{203u,200u}}},
{"q04",{{71u,83u},{83u,97u},{206u,207u},{207u,208u}}},
{"q05",{{19u,10u},{202u,201u},{148u,129u},{204u,203u}}},
{"q06",{{3331u,26u},{12063u,84u},{4871u,24u},{15145u,84u}}},
{"q07",{{8u,2u},{16u,6u},{56u,26u},{48u,30u}}},
{"q08",{{30u,70u},{110u,150u},{70u,30u},{150u,110u}}},
{"q09",{{1001u,22u},{1001u,23u},{2000u,30u},{2000u,31u}}},
{"q10",{{66u,10u},{390u,113u},{66u,37u},{390u,148u}}},
{"q11",{{124u,71u},{185u,83u},{814u,206u},{818u,207u}}},
{"q12",{{308u,939u},{306u,757u},{308u,939u},{306u,757u}}},
{"q13",{{10u,1u},{29u,2u},{66u,3u},{124u,4u}}},
{"q14",{{2000u,210u},{2147u,132u},{7474u,239u},{8584u,206u}}},
{"q15",{{71u,10u},{83u,19u},{97u,37u},{109u,58u}}},
{"q16",{{10u,19u},{113u,113u},{37u,19u},{148u,113u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct E { uint id; ushort k; uchar f[2]; };

constant uint ta[8] = {10u, 19u, 37u, 58u, 71u, 83u, 97u, 109u};
constant uint tb[4] = {100u, 113u, 129u, 148u};
constant uint tc[16] = {200u, 201u, 202u, 203u, 204u, 205u, 206u, 207u,
                        208u, 209u, 210u, 211u, 212u, 213u, 214u, 215u};
constant uchar ua[8] = {uchar(3), uchar(5), uchar(7), uchar(11),
                        uchar(13), uchar(17), uchar(19), uchar(23)};
constant uchar ub[8] = {uchar(29), uchar(31), uchar(37), uchar(41),
                        uchar(43), uchar(47), uchar(53), uchar(59)};
constant half ha[4] = {0.5h, 1.5h, 2.5h, 3.5h};
constant half hb[4] = {4.5h, 5.5h, 6.5h, 7.5h};
constant float4 fa[2] = {float4(1.0f, 2.0f, 3.0f, 4.0f),
                         float4(5.0f, 6.0f, 7.0f, 8.0f)};
constant float4 fb[3] = {float4(9.0f, 10.0f, 11.0f, 12.0f),
                         float4(13.0f, 14.0f, 15.0f, 16.0f),
                         float4(17.0f, 18.0f, 19.0f, 20.0f)};
constant E ea[3] = {{1000u, ushort(10), {uchar(20), uchar(21)}},
                    {1001u, ushort(11), {uchar(22), uchar(23)}},
                    {1002u, ushort(12), {uchar(24), uchar(25)}}};
constant E eb[2] = {{2000u, ushort(20), {uchar(30), uchar(31)}},
                    {2001u, ushort(21), {uchar(32), uchar(33)}}};

static uint sum3(constant uint *p) { return p[0] + p[1] + p[2]; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = (c & 1u) ? tb : ta;
    o[0] = p[c];
    o[1] = p[3u - c];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = (c & 1u) ? &tb[1] : &ta[2];
    o[0] = p[c & 1u];
    o[1] = p[1u - (c & 1u)];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = (c == 0u) ? ta : ((c == 1u) ? tb : tc);
    o[0] = p[c];
    o[1] = p[(c + 1u) & 3u];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p;
    if (c < 2u) {
        p = ta;
    } else {
        p = tc;
    }
    o[0] = p[c + 4u];
    o[1] = p[c + 5u];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p;
    switch (c) {
        case 0u: p = ta; break;
        case 1u: p = tc; break;
        case 2u: p = tb; break;
        default: p = tc; break;
    }
    o[0] = p[c + 1u];
    o[1] = p[c];
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uchar *p = (c & 1u) ? ub : ua;
    o[0] = uint(p[c]) | (uint(p[c + 4u]) << 8u);
    o[1] = uint(p[7u - c]) + uint(p[c]);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant half *p = (c < 2u) ? ha : hb;
    o[0] = uint((p[c] + p[(c + 1u) & 3u]) * 4.0h);
    o[1] = uint(p[c] * 4.0h);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant float4 *p = (c & 1u) ? fb : fa;
    o[0] = uint(dot(p[c >> 1u], float4(1.0f, 2.0f, 3.0f, 4.0f)));
    o[1] = uint(dot(p[1u - (c >> 1u)], float4(1.0f, 2.0f, 3.0f, 4.0f)));
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant E *p = (c < 2u) ? &ea[1] : &eb[0];
    o[0] = p->id;
    o[1] = uint(p->f[c & 1u]);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = (c & 1u) ? tb : ta;
    o[0] = sum3(p + (c & 1u));
    o[1] = p[c];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = (c < 2u) ? ta : tc;
    uint sum = 0u;
    for (uint i = 0u; i < 4u; ++i) {
        sum += p[c + i];
    }
    o[0] = sum;
    o[1] = p[c + 4u];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint sum = 0u;
    uint weighted = 0u;
    for (uint i = 0u; i < 4u; ++i) {
        constant uint *p = ((i + c) & 1u) ? tb : ta;
        sum += p[i];
        weighted += (i + 1u) * p[i];
    }
    o[0] = sum;
    o[1] = weighted;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = ta;
    constant uint *end = ta + c + 1u;
    uint sum = 0u;
    while (p != end) {
        sum += *p;
        ++p;
    }
    o[0] = sum;
    o[1] = uint(p - ta);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    bool odd = (c & 1u) != 0u;
    constant uint *p = odd ? ta : tc;
    constant uint *q = odd ? tb : ta;
    o[0] = p[c] * q[c];
    o[1] = p[c] + q[c];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = ((b[c] & 4u) != 0u) ? tb : ta;
    o[0] = p[c + 4u];
    o[1] = p[c];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *p = ((c & 1u) ? tb : ta) + 1u;
    o[1] = *p;
    p += c;
    p -= 1u;
    o[0] = *p;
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

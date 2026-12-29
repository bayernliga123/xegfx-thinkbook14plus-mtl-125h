// rot: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1049722129u,4294947279u},{2230518258u,4289587199u},{428217221u,2852126719u},{1380730442u,402653094u}}},
{"q02",{{9381665u,15395458u},{5943442u,3663013u},{14283054u,8185995u},{2724653u,11407256u}}},
{"q03",{{1049722129u,1115259129u},{2230518258u,1636098374u},{428217221u,2294893129u},{1380730442u,2974691724u}}},
{"q04",{{1192330323u,2229356129u},{1207616382u,294818963u},{1067792044u,851785926u},{3727281211u,2227867852u}}},
{"q05",{{3279078258u,3881649309u},{3410152258u,3746523886u},{3541226258u,56955190u},{3672300258u,1693220034u}}},
{"q06",{{2962368289u,2574053678u},{3726988818u,1303435570u},{3058482116u,659931446u},{1620809417u,334080314u}}},
{"q07",{{2371690313u,870021808u},{2295159456u,1960045082u},{624880733u,98524141u},{61754098u,1109445479u}}},
{"q08",{{2099444258u,2705113212u},{4076991108u,1889743042u},{3262161712u,294818963u},{1688544452u,1662608028u}}},
{"q09",{{2544727540u,1419608685u},{2028318165u,2672325970u},{1450743725u,4068755615u},{2388228325u,2361565500u}}},
{"q10",{{3733442191u,2413725646u},{3223371808u,2197848832u},{1631609152u,25493893u},{3759267857u,503389697u}}},
{"q11",{{2316553223u,3526337064u},{664276884u,2489718862u},{407770276u,1309975704u},{2358567704u,2559349987u}}},
{"q12",{{1693602615u,1941711182u},{1941711182u,2887233957u},{2887233957u,58234378u},{58234378u,3659072043u}}},
{"q13",{{4046098588u,2638201152u},{1194666222u,4081736082u},{2638201152u,2258781095u},{4081736082u,3702316025u}}},
{"q14",{{3592737187u,1140811922u},{437191224u,1860957213u},{1560275359u,3322877478u},{3333683819u,1351027923u}}},
{"q15",{{523890829u,1077413168u},{706917792u,2224237165u},{2517837308u,2840154759u},{3269243105u,2613684082u}}},
{"q16",{{552888203u,3292166038u},{3001513171u,2540207352u},{3873959435u,3443420270u},{1846739507u,2132633347u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (b[16 + c] << 16u) | b[32 + c];
    int y = -int(b[20 + c]);
    o[0] = rotate(x, c);
    o[1] = uint(rotate(y, int(c * 8u)));
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort u = ushort(b[10 + c]);
    uchar v = a[20 + c];
    ushort u2 = ushort(b[30 + c]);
    uchar v2 = a[30 + c];
    o[0] = uint(rotate(u, ushort(c * 4u))) | (uint(rotate(v, uchar(c * 2u))) << 16u);
    o[1] = uint(rotate(u2, ushort(1u + c))) | (uint(rotate(v2, uchar(7u - c))) << 16u);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint2 x = uint2((b[16 + c] << 16u) | b[32 + c],
                    (b[17 + c] << 16u) | b[33 + c]);
    uint2 r = rotate(x, uint2(c, c * 8u));
    o[0] = r.x;
    o[1] = r.y;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint3 x = uint3((b[16 + c] << 16u) | b[32 + c],
                    (b[17 + c] << 16u) | b[33 + c],
                    (b[18 + c] << 16u) | b[34 + c]);
    uint3 r = rotate(x, uint3(c, 8u + c, 16u + c));
    o[0] = r.x ^ r.y;
    o[1] = r.z;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 x = uint4((b[16 + c] << 16u) | b[32 + c],
                    (b[17 + c] << 16u) | b[33 + c],
                    (b[18 + c] << 16u) | b[34 + c],
                    (b[19 + c] << 16u) | b[35 + c]);
    uint4 r = rotate(x, uint4(0u, c, 16u, 31u - c));
    o[0] = r.x + r.z;
    o[1] = r.y ^ r.w;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 x = ushort4(ushort(b[10 + c]), ushort(b[11 + c]),
                        ushort(b[12 + c]), ushort(b[13 + c]));
    ushort4 r = rotate(x, ushort4(ushort(c), ushort(4u + c),
                                  ushort(8u), ushort(15u - c)));
    o[0] = uint(r.x) | (uint(r.y) << 16u);
    o[1] = uint(r.z) | (uint(r.w) << 16u);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 x = uchar4(a[10 + c], a[20 + c], a[30 + c], a[40 + c]);
    uchar4 r = rotate(x, uchar4(uchar(c), uchar(1u + c),
                                uchar(4u), uchar(7u - c)));
    uchar4 y = uchar4(a[50 + c], a[60 + c], a[70 + c], a[80 + c]);
    uchar4 t = rotate(y, uchar4(uchar(7u - c), uchar(4u),
                                uchar(1u + c), uchar(c)));
    o[0] = uint(r.x) | (uint(r.y) << 8u) | (uint(r.z) << 16u) | (uint(r.w) << 24u);
    o[1] = uint(t.x) | (uint(t.y) << 8u) | (uint(t.z) << 16u) | (uint(t.w) << 24u);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (b[16 + c] << 16u) | b[32 + c];
    uint y = (b[17 + c] << 16u) | b[33 + c];
    uint n = 1u + (uint(a[50 + c]) & 30u);
    o[0] = (x << n) | (x >> (32u - n));
    o[1] = (y >> n) | (y << (32u - n));
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v0 = uint(a[60 + c]);
    uint v1 = uint(a[61 + c]);
    uint v2 = uint(a[62 + c]);
    uint v3 = uint(a[63 + c]);
    uint n8 = 1u + (uint(a[70 + c]) & 6u);
    uint m8 = 8u - n8;
    uint u0 = b[14 + c];
    uint u1 = b[15 + c];
    uint n16 = 1u + (uint(a[90 + c]) & 14u);
    o[0] = (((v0 << n8) | (v0 >> (8u - n8))) & 255u)
         | ((((v1 >> n8) | (v1 << (8u - n8))) & 255u) << 8u)
         | ((((v2 << m8) | (v2 >> (8u - m8))) & 255u) << 16u)
         | ((((v3 >> m8) | (v3 << (8u - m8))) & 255u) << 24u);
    o[1] = (((u0 << n16) | (u0 >> (16u - n16))) & 65535u)
         | ((((u1 >> n16) | (u1 << (16u - n16))) & 65535u) << 16u);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong hi = ulong((b[16 + c] << 16u) | b[32 + c]);
    ulong lo = ulong((b[17 + c] << 16u) | b[33 + c]);
    ulong x = (hi << 32u) | lo;
    uint n = 1u + (uint(a[80 + c]) % 63u);
    ulong left = (x << n) | (x >> (64u - n));
    ulong right = (x >> n) | (x << (64u - n));
    o[0] = uint(left ^ (left >> 32u));
    o[1] = uint(right ^ (right >> 32u));
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint hi = (b[16 + c] << 16u) | b[32 + c];
    uint lo = (b[17 + c] << 16u) | b[33 + c];
    uint n = 1u + (b[5 + c] % 31u);
    o[0] = (hi << n) | (lo >> (32u - n));
    o[1] = (lo >> n) | (hi << (32u - n));
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint h = (b[16 + c] << 16u) | b[32 + c];
    h ^= h >> 16u;
    h *= 0x85ebca6bu;
    h ^= h >> 13u;
    h *= 0xc2b2ae35u;
    h ^= h >> 16u;
    uint h2 = (b[17 + c] << 16u) | b[33 + c];
    h2 ^= h2 >> 16u;
    h2 *= 0x85ebca6bu;
    h2 ^= h2 >> 13u;
    h2 *= 0xc2b2ae35u;
    h2 ^= h2 >> 16u;
    o[0] = h;
    o[1] = h2;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint acc = (b[16 + c] << 16u) | b[32 + c];
    uint in = (b[17 + c] << 16u) | b[33 + c];
    acc += in * 0x85ebca77u;
    acc = rotate(acc, 13u);
    acc *= 0xc2b2ae3du;
    uint acc2 = (b[18 + c] << 16u) | b[34 + c];
    uint in2 = (b[19 + c] << 16u) | b[35 + c];
    acc2 += in2 * 0x85ebca77u;
    acc2 = rotate(acc2, 13u);
    acc2 *= 0xc2b2ae3du;
    o[0] = acc;
    o[1] = acc2;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x0 = (b[16 + c] << 16u) | b[32 + c];
    uint x1 = (b[17 + c] << 16u) | b[33 + c];
    uint x2 = (b[18 + c] << 16u) | b[34 + c];
    uint x3 = (b[19 + c] << 16u) | b[35 + c];
    x0 += x1; x3 ^= x0; x3 = rotate(x3, 16u);
    x2 += x3; x1 ^= x2; x1 = rotate(x1, 12u);
    x0 += x1; x3 ^= x0; x3 = rotate(x3, 8u);
    x2 += x3; x1 ^= x2; x1 = rotate(x1, 7u);
    o[0] = x0 ^ x2;
    o[1] = x1 ^ x3;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v0 = (b[16 + c] << 16u) | b[32 + c];
    uint v1 = (b[17 + c] << 16u) | b[33 + c];
    uint v2 = (b[18 + c] << 16u) | b[34 + c];
    uint v3 = (b[19 + c] << 16u) | b[35 + c];
    uint v4 = (b[20 + c] << 16u) | b[36 + c];
    uint v5 = (b[21 + c] << 16u) | b[37 + c];
    uint v6 = (b[22 + c] << 16u) | b[38 + c];
    uint v7 = (b[23 + c] << 16u) | b[39 + c];
    uint w = (b[48 + c] << 16u) | b[52 + c];
    uint s1 = rotate(v4, 26u) ^ rotate(v4, 21u) ^ rotate(v4, 7u);
    uint ch = (v4 & v5) ^ (~v4 & v6);
    uint t1 = v7 + s1 + ch + 0x428a2f98u + w;
    uint s0 = rotate(v0, 30u) ^ rotate(v0, 19u) ^ rotate(v0, 10u);
    uint maj = (v0 & v1) ^ (v0 & v2) ^ (v1 & v2);
    uint t2 = s0 + maj;
    o[0] = t1 + t2;
    o[1] = v3 + t1;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (b[16 + c] << 16u) | b[32 + c];
    for (uint i = 0u; i < 8u; i++) {
        x = rotate(x, i + c);
        x += b[i + c];
        x ^= uint(a[100u + i + c]);
    }
    uint y = (b[17 + c] << 16u) | b[33 + c];
    for (uint i = 0u; i < 8u; i++) {
        uint n = 1u + ((i * 5u + c * 3u) & 30u);
        y = (y << n) | (y >> (32u - n));
        y += b[8u + i + c];
    }
    o[0] = x;
    o[1] = y;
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

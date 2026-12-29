// wide: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1933230945u,1933225963u},{2064303945u,2064299963u},{2195376945u,2195373963u},{2326449945u,2326447963u}}},
{"q02",{{615459909u,88277u},{941945669u,77342u},{4114638789u,66872u},{1543604677u,56869u}}},
{"q03",{{99858788u,1621u},{92900716u,5845u},{87927944u,3969u},{84279952u,4833u}}},
{"q04",{{9432102u,4294965645u},{13969649u,4294965346u},{23184501u,4294966862u},{51351237u,4294966350u}}},
{"q05",{{1901329308u,1576360289u},{1978356976u,1657394289u},{2056884705u,1740428289u},{2136912495u,1825462289u}}},
{"q06",{{2445750545u,1497336306u},{2545787835u,1576371306u},{2647825186u,1657406306u},{2751862598u,1740441306u}}},
{"q07",{{749477558u,1576383972u},{3581926437u,1657419834u},{2276403085u,1740455758u},{1127874800u,1825491743u}}},
{"q08",{{1639464479u,4279573256u},{766509086u,2750873538u},{3127749120u,1978629037u},{3209594349u,1073698052u}}},
{"q09",{{21003006u,25016003u},{20004005u,18017005u},{18005004u,24018001u},{21006003u,24019001u}}},
{"q10",{{826570578u,576235612u},{918638578u,648305612u},{1014706578u,724375612u},{1114774578u,804445612u}}},
{"q11",{{397026841u,5151502u},{3780403707u,4973026u},{1715950189u,4822084u},{1552139619u,4692725u}}},
{"q12",{{2569225258u,10587736u},{2697863200u,11113544u},{2826505238u,11639352u},{2955147276u,12165160u}}},
{"q13",{{998309000u,900000223u},{898309000u,898310415u},{798309000u,798320415u},{698309000u,698330415u}}},
{"q14",{{3563452738u,4270490382u},{3771994534u,2198375190u},{272517906u,448563535u},{4106018014u,412144960u}}},
{"q15",{{1780857365u,4160594725u},{1423753032u,1083332260u},{1110773570u,4166483955u},{888053497u,4226445562u}}},
{"q16",{{1362444501u,4247326301u},{2362448508u,952363005u},{3362452515u,1952367005u},{67489226u,2952371006u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Wide { ulong lo; ulong hi; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = ((ulong)((b[50 + c] << 16u) | b[20 + c]) << 32u) | (ulong)((b[55 + c] << 16u) | b[35 + c]);
    ulong y = ((ulong)((b[45 + c] << 16u) | b[25 + c]) << 32u) | (ulong)((b[40 + c] << 16u) | b[30 + c]);
    ulong r = x + y - (ulong)b[15 + c];
    o[0] = (uint)r;
    o[1] = (uint)(r >> 32u);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long x = ((long)b[12 + c] - 50000l) * 1000003l;
    long y = (long)b[20 + c] - 30000l;
    ulong r = (ulong)(x * y + x - y);
    o[0] = (uint)r;
    o[1] = (uint)(r >> 32u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = (ulong)b[20 + c] * (ulong)b[30 + c] * 1000ul + (ulong)b[40 + c];
    ulong d = (ulong)b[6 + c];
    o[0] = (uint)(x / d);
    o[1] = (uint)(x % d);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long x = -((long)b[15 + c] * (long)b[25 + c] * 100l + (long)b[35 + c]);
    long d = (long)b[7 + c] - 11000l;
    o[0] = (uint)(int)(x / d);
    o[1] = (uint)(int)(x % d);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (b[50 + c] << 16u) | b[20 + c];
    uint y = (b[45 + c] << 16u) | b[25 + c];
    int ix = -int(b[40 + c] << 15u);
    int iy = int(b[35 + c] << 15u);
    ulong big_x = ((ulong)b[45 + c] << 32u) | (ulong)b[25 + c];
    ulong big_y = ((ulong)b[35 + c] << 32u) | (ulong)b[15 + c];
    o[0] = mulhi(x, y) + (uint)mulhi(ix, iy);
    o[1] = (uint)mulhi(big_x, big_y);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = (b[52 + c] << 16u) | b[22 + c];
    uint y = (b[47 + c] << 16u) | b[27 + c];
    uint mad_hi_u = mulhi(x, y) + b[30 + c];
    ulong big_x = ((ulong)b[44 + c] << 32u) | (ulong)b[24 + c];
    ulong big_y = ((ulong)b[34 + c] << 32u) | (ulong)b[14 + c];
    ulong mad_hi_ul = mulhi(big_x, big_y) + (ulong)b[10 + c];
    o[0] = mad_hi_u;
    o[1] = (uint)mad_hi_ul;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x0 = (b[50 + c] << 16u) | b[20 + c];
    uint x1 = (b[45 + c] << 16u) | b[25 + c];
    uint y0 = (b[40 + c] << 16u) | b[30 + c];
    uint y1 = (b[35 + c] << 16u) | b[15 + c];
    ulong p0 = (ulong)x0 * (ulong)y0;
    ulong p1 = (ulong)x0 * (ulong)y1;
    ulong p2 = (ulong)x1 * (ulong)y0;
    ulong p3 = (ulong)x1 * (ulong)y1;
    ulong carry = (p0 >> 32u) + (ulong)(uint)p1 + (ulong)(uint)p2;
    Wide w;
    w.lo = p0 + ((p1 + p2) << 32u);
    w.hi = p3 + (p1 >> 32u) + (p2 >> 32u) + (carry >> 32u);
    o[0] = (uint)w.hi;
    o[1] = (uint)(w.hi >> 32u);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = ((ulong)b[30 + c] << 32u) | (ulong)b[40 + c];
    long y = -((long)b[20 + c] << 40u);
    uint n1 = c * 21u;
    uint n2 = 63u - c * 21u;
    uint n3 = (uint)a[10 + c] & 63u;
    ulong r = (x << n1) ^ (x >> n2) ^ (x << n3) ^ (x >> n3) ^ (ulong)(y >> (n3 + 1u));
    o[0] = (uint)r;
    o[1] = (uint)(r >> 32u);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong base = ((ulong)b[20 + c] << 40u) ^ ((ulong)b[30 + c] << 16u) ^ (ulong)(b[40 + c] | 1u);
    uint t = ((uint)a[30 + c] & 7u) + 1u;
    ulong x = base << t;
    ulong y = (x >> 13u) ^ ((ulong)b[45 + c] << 20u);
    o[0] = (uint)popcount(x) * 1000000u + (uint)clz(x) * 1000u + (uint)ctz(x);
    o[1] = (uint)popcount(y) * 1000000u + (uint)clz(y) * 1000u + (uint)ctz(y);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong2 v = ulong2(((ulong)b[20 + c] << 32u) | (ulong)b[30 + c],
                      ((ulong)b[25 + c] << 32u) | (ulong)b[35 + c]);
    ulong2 w = ulong2((ulong)b[10 + c], (ulong)b[15 + c]);
    ulong2 r = v * w + v - w;
    ulong2 t = r.yx;
    ulong sum = r.x + t.x;
    o[0] = (uint)sum;
    o[1] = (uint)(sum >> 32u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong3 v = ulong3(((ulong)b[20 + c] << 32u) | (ulong)b[30 + c],
                      ((ulong)b[25 + c] << 32u) | (ulong)b[35 + c],
                      ((ulong)b[15 + c] << 32u) | (ulong)b[40 + c]);
    ulong3 w = ulong3((ulong)b[10 + c], (ulong)b[12 + c], (ulong)b[14 + c]);
    ulong3 m = ulong3(1000003ul, 1000033ul, 999983ul);
    ulong3 r = (v / w) * m + v % w;
    ulong3 t = r.zyx;
    ulong sum = t.x + t.y + t.z;
    o[0] = (uint)sum;
    o[1] = (uint)(sum >> 32u);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float f = float(b[20 + c]) * 0.5f + float(a[10 + c]) * 0.25f;
    ulong u = ulong(f * 4.0f);
    long l = long(f);
    int i = int(-f);
    uint ui = uint(f);
    float g = float((ulong)b[30 + c]) + float(l);
    ulong r = (u << 40u) | ((ulong)(l * 1000l - (long)i + (long)(ui & 15u)) << 8u) | (ulong)(ui & 255u);
    r += ((ulong)uint(g * 8.0f) << 32u);
    o[0] = (uint)r;
    o[1] = (uint)(r >> 32u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    long x = (long)b[10 + c] - 20000l;
    long y = (long)b[30 + c] - 20000l;
    long z = (long)b[20 + c] - 20000l;
    long mn = min(x, y);
    long mx = max(x, y);
    uint cmp = (x < y ? 1u : 0u) | (y < z ? 2u : 0u) | (z > x ? 4u : 0u) |
               (x == y ? 8u : 0u) | (y >= z ? 16u : 0u) | (x <= z ? 32u : 0u) |
               (z > 1000l ? 64u : 0u) | (abs(x) < 9000l ? 128u : 0u);
    o[0] = (uint)abs(mn) * 100000u + (uint)clamp(y, -9000l, 9000l);
    o[1] = (uint)abs(clamp(x, -9000l, 9000l)) * 100000u +
           (uint)clamp(z, -9000l, 9000l) * 10u + cmp;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong state = (((ulong)b[20 + c] << 32u) | (ulong)b[30 + c]) ^ (ulong)a[40 + c];
    for (uint i = 0u; i < 8u + c; i++) {
        state = state * 6364136223846793005ul + 1442695040888963407ul;
    }
    o[0] = (uint)state;
    o[1] = (uint)(state >> 32u);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong z = (((ulong)b[25 + c] << 32u) | (ulong)b[35 + c]) +
              0x9E3779B97F4A7C15ul * (ulong)(c + 1u);
    z = (z ^ (z >> 30u)) * 0xBF58476D1CE4E5B9ul;
    z = (z ^ (z >> 27u)) * 0x94D049BB133111EBul;
    z = z ^ (z >> 31u);
    o[0] = (uint)z;
    o[1] = (uint)(z >> 32u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong x = ((ulong)b[30 + c] << 32u) | (ulong)b[40 + c];
    uint2 parts = as_type<uint2>(x);
    uint2 swapped = uint2(parts.y, parts.x);
    ulong y = as_type<ulong>(swapped);
    ulong z = y + x * 1000003ul + (ulong)a[50 + c];
    device ulong *sp = (device ulong *)(s + 16u);
    *sp = z;
    o[0] = (uint)s[16] | ((uint)s[17] << 8u) | ((uint)s[18] << 16u) | ((uint)s[19] << 24u);
    o[0] += ((uint)s[24] - 0xEEu) * 12345u;
    o[1] = (uint)s[20] | ((uint)s[21] << 8u) | ((uint)s[22] << 16u) | ((uint)s[23] << 24u);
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

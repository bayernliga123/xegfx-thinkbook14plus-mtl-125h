// consts: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4u,104u},{4u,104u},{4u,104u},{4u,104u}}},
{"q02",{{4u,68u},{4u,49u},{4u,104u},{4u,171u}}},
{"q03",{{7u,10017u},{8u,11017u},{9u,12017u},{10u,13017u}}},
{"q04",{{12u,47u},{12u,47u},{12u,47u},{12u,47u}}},
{"q05",{{28u,27u},{92u,3u},{28u,27u},{35u,3u}}},
{"q06",{{35u,65u},{65u,92u},{92u,15u},{15u,14u}}},
{"q07",{{19017u,20017u},{9017u,10017u},{19017u,20017u},{9017u,10017u}}},
{"q08",{{6051u,3u},{10068u,4u},{15085u,5u},{21102u,6u}}},
{"q09",{{32u,3u},{124u,4u},{189u,5u},{224u,6u}}},
{"q10",{{111u,444u},{111u,444u},{222u,444u},{222u,333u}}},
{"q11",{{11u,14u},{21u,25u},{31u,36u},{11u,14u}}},
{"q12",{{10u,45u},{120u,75u},{230u,105u},{310u,45u}}},
{"q13",{{13u,6u},{17u,60u},{21u,600u},{25u,6000u}}},
{"q14",{{1u,40u},{20u,300u},{300u,2u},{4u,10u}}},
{"q15",{{17u,46u},{29u,46u},{107u,73u},{157u,135u}}},
{"q16",{{5017u,8017u},{6017u,9017u},{7017u,10017u},{8017u,11017u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S { uint x; ushort y; uchar z; uchar w; uint v[3]; };
constant uint tab[8] = {3, 14, 15, 92, 65, 35, 89, 79};
constant uint tab2[8] = {27, 18, 28, 18, 28, 45, 90, 45};
constant S stab[3] = {
    {10u, ushort(11), uchar(12), uchar(13), {14u, 15u, 16u}},
    {20u, ushort(21), uchar(22), uchar(23), {24u, 25u, 26u}},
    {30u, ushort(31), uchar(32), uchar(33), {34u, 35u, 36u}}
};
constant uchar utab[8] = {5, 9, 13, 17, 21, 25, 29, 33};
constant ushort3 vtab[4] = {
    ushort3(ushort(1), ushort(2), ushort(3)),
    ushort3(ushort(10), ushort(20), ushort(30)),
    ushort3(ushort(100), ushort(200), ushort(300)),
    ushort3(ushort(1000), ushort(2000), ushort(3000))
};
constant uint grid[3][4] = {{1, 2, 3, 4}, {10, 20, 30, 40}, {100, 200, 300, 400}};
static uint pick(constant uint *p, uint i) { return p[i] + p[i + 1]; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = &tab[6]; constant uint *q = &tab[2]; o[0] = uint(int(p - q)); o[1] = *p + *q; }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = &tab[c + 4]; constant uint *q = &tab[c]; o[0] = uint(int(p - q)); o[1] = *p + *q; }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { device const uint *p = &b[c + 10]; device const uint *q = &b[3]; o[0] = uint(int(p - q)); o[1] = *p; }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uchar *p = (constant uchar *)&stab[1].v[2]; constant uchar *q = (constant uchar *)&stab[1].y; o[0] = uint(int(p - q)); o[1] = uint(*p) + uint(*q); }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = (c & 1u) ? tab : tab2; o[0] = p[c + 2]; o[1] = p[0]; }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = &tab[5]; p -= c; o[0] = *p; o[1] = p[-1]; }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { device const uint *p = (c & 1u) ? &b[10] : &b[20]; o[0] = p[-1]; o[1] = p[0]; }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { device const uint *p = &b[c + 4]; device const uint *end = &b[1]; uint sum = 0; uint n = 0; while (p != end) { --p; sum += *p; ++n; } o[0] = sum; o[1] = n; }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { constant uint *p = tab; constant uint *q = &tab[c + 3]; uint sum = 0; while (p != q) { sum += *p; ++p; } o[0] = sum; o[1] = uint(int(p - tab)); }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { device const uint *p = &b[c]; device const uint *q = &b[2]; o[0] = (p < q) ? 111u : 222u; o[1] = (q < p) ? 333u : 444u; }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = uint(stab[c % 3u].y); o[1] = stab[c % 3u].v[c % 3u]; }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S t = stab[c % 3u]; t.x += 100u * c; o[0] = t.x; o[1] = t.v[0] + t.v[1] + t.v[2]; }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = uint(utab[c + 2]); o[1] = uint(vtab[c].x) + uint(vtab[c].y) + uint(vtab[c].z); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = grid[c % 3u][c]; o[1] = grid[(c + 1u) % 3u][3u - c]; }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = pick(tab, c); o[1] = pick(tab2, c + 2); }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { int k = int(c) - 3; device const uint *p = b + 8; o[0] = p[k]; o[1] = p[k + 3]; }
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

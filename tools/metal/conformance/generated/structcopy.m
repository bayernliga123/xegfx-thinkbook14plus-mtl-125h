// structcopy: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{403769859u,336398079u},{403769859u,336398079u},{403769859u,336398079u},{403769859u,336398079u}}},
{"q02",{{2761791119u,3704999623u},{10017u,3704999623u},{2761791119u,3704999623u},{10017u,3704999623u}}},
{"q03",{{808002075u,1279606327u},{808002075u,1279606327u},{808002075u,1279606327u},{808002075u,1279606327u}}},
{"q04",{{100u,1202u},{101u,1206u},{100u,1202u},{101u,1206u}}},
{"q05",{{0u,2017u},{0u,3017u},{0u,4017u},{0u,5017u}}},
{"q06",{{0u,238u},{0u,238u},{0u,238u},{0u,238u}}},
{"q07",{{4109231839u,740630039u},{269026043u,4109231839u},{740630039u,269026043u},{4109231839u,740630039u}}},
{"q08",{{2761791119u,403769859u},{2761791119u,403769859u},{2761791119u,403769859u},{2761791119u,403769859u}}},
{"q09",{{3704999623u,1346978363u},{3704999623u,1346978363u},{3704999623u,1346978363u},{3704999623u,1346978363u}}},
{"q10",{{35u,29u},{2035u,1029u},{4035u,2029u},{6035u,3029u}}},
{"q11",{{403769859u,403869859u},{403769859u,403869859u},{403769859u,403869859u},{403769859u,403869859u}}},
{"q12",{{1936023127u,2525987194u},{1936023127u,2525987194u},{1936023127u,2525987194u},{1936023127u,2525987194u}}},
{"q13",{{1069547520u,1073741824u},{1075838976u,1073741824u},{1080033280u,1073741824u},{1083179008u,1073741824u}}},
{"q14",{{2761791119u,2222814831u},{808002075u,269026043u},{3166023335u,4176603875u},{2761791119u,2222814831u}}},
{"q15",{{403769859u,1346978363u},{403769859u,1346978363u},{1212234291u,2155442795u},{1212234291u,2155442795u}}},
{"q16",{{875374111u,2761791119u},{875374111u,2761791119u},{875374111u,2761791119u},{875374111u,2761791119u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S { uint x; ushort y; uchar z; uchar w; uint v[3]; };
struct N { uint tag; S s[2]; };
struct T { uchar3 c; packed_uchar3 d; ushort e; };
struct packed_like { packed_float3 p; float q; };
constant S table[2] = {{100u, 200, 30, 40, {1000u, 1001u, 1002u}}, {101u, 201, 31, 41, {1003u, 1004u, 1005u}}};
static S make_s(uint x) { S t = {}; t.x = x; t.y = ushort(x + 1u); t.z = 7; t.w = 8; t.v[0] = x + 10u; t.v[1] = x + 11u; t.v[2] = x + 12u; return t; }
static uint mutate_s(S t) { t.x += 100000u; t.v[0] += 7u; return t.x; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { N n; n = ((device const N *)a)[0]; ((device N *)s)[0] = n; o[0] = ((device N *)s)[0].tag; o[1] = ((device N *)s)[0].s[1].v[1]; }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { threadgroup S tile[2]; S t; t = ((device const S *)a)[1]; tile[0] = t; S u = t; u.x = b[10]; tile[1] = u; ((device S *)s)[2] = tile[c & 1u]; o[0] = ((device S *)s)[2].x; o[1] = ((device S *)s)[2].v[0]; }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { ((device S *)s)[1] = ((device const S *)a)[2]; o[0] = ((device S *)s)[1].x; o[1] = uint(((device S *)s)[1].y) | (uint(((device S *)s)[1].z) << 16) | (uint(((device S *)s)[1].w) << 24); }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S t; t = table[c & 1u]; o[0] = t.x; o[1] = t.v[2] + uint(t.y); }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S t = {}; t.v[1] = b[c + 2u]; ((device S *)s)[0] = t; o[0] = ((device S *)s)[0].x + uint(((device S *)s)[0].y) + uint(((device S *)s)[0].z) + uint(((device S *)s)[0].w) + ((device S *)s)[0].v[0] + ((device S *)s)[0].v[2]; o[1] = ((device S *)s)[0].v[1]; }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { device S *p = (device S *)s; p[0] = ((device const S *)a)[0]; p[0] = S{}; o[0] = p[0].x + p[0].v[2]; o[1] = s[sizeof(S)]; }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S t; t = ((device const S *)a)[3]; ((device S *)s)[0] = t; o[0] = ((device S *)s)[0].v[c % 3u]; o[1] = ((device S *)s)[0].v[(c + 2u) % 3u]; }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S x = ((device const S *)a)[0]; S y = ((device const S *)a)[1]; S tmp = x; x = y; y = tmp; o[0] = x.x; o[1] = y.x; }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { threadgroup S tile[2]; tile[0] = ((device const S *)a)[0]; tile[1] = ((device const S *)a)[1]; S tmp = tile[0]; tile[0] = tile[1]; tile[1] = tmp; o[0] = tile[0].v[0]; o[1] = tile[1].v[0]; }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { ((device S *)s)[3] = make_s(b[c]); o[0] = ((device S *)s)[3].x + uint(((device S *)s)[3].y); o[1] = ((device S *)s)[3].v[2]; }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S t = ((device const S *)a)[0]; uint changed = mutate_s(t); o[0] = t.x; o[1] = changed; }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { T t; t = ((device const T *)a)[1]; ((device T *)s)[0] = t; device T *p = (device T *)s; o[0] = uint(p[0].c.x) | (uint(p[0].c.y) << 8) | (uint(p[0].c.z) << 16) | (uint(p[0].d.x) << 24); o[1] = uint(p[0].d.y) | (uint(p[0].d.z) << 8) | (uint(p[0].e) << 16); }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { packed_like t; t.p = packed_float3(1.0f, 2.0f, 3.0f); t.q = 1.5f + float(c); ((device packed_like *)s)[0] = t; o[0] = as_type<uint>(((device packed_like *)s)[0].q); o[1] = as_type<uint>(((device packed_like *)s)[0].p.y); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { for (uint k = 0; k < 3u; k++) { ((device S *)s)[k] = ((device const S *)a)[k + 1u]; } o[0] = ((device S *)s)[c % 3u].x; o[1] = ((device S *)s)[(c + 1u) % 3u].v[1]; }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { S t = ((device const S *)a)[0]; if (c > 1u) { t = ((device const S *)a)[4]; } ((device S *)s)[0] = t; o[0] = ((device S *)s)[0].x; o[1] = ((device S *)s)[0].v[0]; }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { N n = ((device const N *)a)[0]; n.s[1] = n.s[0]; o[0] = n.s[1].x; o[1] = n.s[1].v[2]; }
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

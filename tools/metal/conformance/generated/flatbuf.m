// flatbuf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{5017u,10017u},{6017u,11017u},{7017u,12017u},{8017u,13017u}}},
{"q02",{{2050u,2080u},{2060u,2090u},{2070u,2100u},{2080u,2110u}}},
{"q03",{{35u,60u},{40u,65u},{45u,70u},{50u,75u}}},
{"q04",{{3100u,3200u},{3110u,3210u},{3120u,3220u},{3130u,3230u}}},
{"q05",{{300u,400u},{325u,425u},{350u,450u},{375u,475u}}},
{"q06",{{560u,620u},{570u,630u},{580u,640u},{590u,650u}}},
{"q07",{{4550u,4780u},{4560u,4790u},{4570u,4800u},{4580u,4810u}}},
{"q08",{{50u,90u},{60u,100u},{70u,110u},{80u,120u}}},
{"q09",{{1110u,1210u},{1120u,1220u},{1130u,1230u},{1140u,1240u}}},
{"q10",{{35u,50u},{40u,55u},{45u,60u},{50u,65u}}},
{"q11",{{6030u,6040u},{6140u,6150u},{6250u,6260u},{6360u,6370u}}},
{"q12",{{14120u,14060u},{14140u,14080u},{14160u,14100u},{14180u,14120u}}},
{"q13",{{90u,170u},{110u,190u},{130u,210u},{150u,230u}}},
{"q14",{{8000u,8080u},{8010u,8090u},{8020u,8100u},{8030u,8110u}}},
{"q15",{{140u,150u},{160u,170u},{180u,190u},{200u,210u}}},
{"q16",{{5017u,8017u},{6017u,9017u},{7017u,10017u},{8017u,11017u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct S { uint n; uint2 v[6]; };
struct M { float4 r[4]; };
struct Grid { uint m[3][4]; };
struct Packed { packed_float3 v[4]; uint tail; };
struct Shorts { ushort4 v[4]; uint tail; };
struct Elem { uint id; uint2 v[4]; };
struct Arr { Elem e[4]; };

constant uint2 T[6] = {uint2(10u, 20u), uint2(30u, 40u), uint2(50u, 60u),
                       uint2(70u, 80u), uint2(90u, 100u), uint2(110u, 120u)};
constant uint G[3][5] = {{1000u, 1010u, 1020u, 1030u, 1040u},
                         {1100u, 1110u, 1120u, 1130u, 1140u},
                         {1200u, 1210u, 1220u, 1230u, 1240u}};
constant float4 K[3] = {float4(1.0f, 1.5f, 2.0f, 2.5f),
                        float4(3.0f, 3.5f, 4.0f, 4.5f),
                        float4(5.0f, 5.5f, 6.0f, 6.5f)};
constant S CS = {55u, {uint2(100u, 110u), uint2(120u, 130u), uint2(140u, 150u),
                       uint2(160u, 170u), uint2(180u, 190u), uint2(200u, 210u)}};

static uint sum_dev(device uint *p, uint i) { return p[i] + p[i + 2u]; }
static uint sum_const(constant uint *p, uint i) { return p[i] + p[i + 1u]; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S *p = reinterpret_cast<device const S *>(b);
    device const uint *f = reinterpret_cast<device const uint *>(&p->v[0]);
    uint i = 3u + c;
    o[0] = f[i];
    o[1] = f[8u + c];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S *p = reinterpret_cast<device S *>(s);
    p->n = 77u;
    for (uint r = 0u; r < 6u; r++) p->v[r] = uint2(2000u + 20u * r, 2010u + 20u * r);
    device uint *f = reinterpret_cast<device uint *>(&p->v[0]);
    uint i = 5u + c;
    o[0] = f[i];
    o[1] = f[i + 3u];
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M *p = reinterpret_cast<device M *>(s);
    for (uint r = 0u; r < 4u; r++)
        p->r[r] = float4(0.5f + 2.0f * float(r), 1.0f + 2.0f * float(r),
                         1.5f + 2.0f * float(r), 2.0f + 2.0f * float(r));
    device float *f = reinterpret_cast<device float *>(&p->r[0]);
    uint i = 6u + c;
    o[0] = uint(f[i] * 10.0f);
    o[1] = uint(f[i + 5u] * 10.0f);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Grid *p = reinterpret_cast<device Grid *>(s);
    for (uint r = 0u; r < 3u; r++)
        for (uint col = 0u; col < 4u; col++) p->m[r][col] = 3000u + 100u * r + 10u * col;
    device uint *f = &p->m[0][0];
    uint i = 4u + c;
    o[0] = f[i];
    o[1] = f[8u + c];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Packed *p = reinterpret_cast<device Packed *>(s);
    for (uint r = 0u; r < 4u; r++)
        p->v[r] = packed_float3(2.0f + 0.75f * float(r), 2.25f + 0.75f * float(r),
                                2.5f + 0.75f * float(r));
    p->tail = 99u;
    device float *f = reinterpret_cast<device float *>(&p->v[0]);
    uint i = 4u + c;
    o[0] = uint(f[i] * 100.0f);
    o[1] = uint(f[i + 4u] * 100.0f);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Shorts *p = reinterpret_cast<device Shorts *>(s);
    for (uint r = 0u; r < 4u; r++)
        p->v[r] = ushort4(ushort(500u + 40u * r), ushort(510u + 40u * r),
                          ushort(520u + 40u * r), ushort(530u + 40u * r));
    p->tail = 88u;
    device ushort *f = reinterpret_cast<device ushort *>(&p->v[0]);
    uint i = 6u + c;
    o[0] = uint(f[i]);
    o[1] = uint(f[i + 6u]);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S *p = reinterpret_cast<device S *>(s);
    p->n = 66u;
    for (uint r = 0u; r < 6u; r++) p->v[r] = uint2(4000u + 20u * r, 4010u + 20u * r);
    device uint *f = reinterpret_cast<device uint *>(&p->v[0]);
    uint i = 5u + c;
    f[i] += 500u;
    f[i + 3u] += 700u;
    o[0] = p->v[i / 2u][i % 2u];
    o[1] = p->v[(i + 3u) / 2u][(i + 3u) % 2u];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *f = reinterpret_cast<constant uint *>(&T[0]);
    uint i = 4u + c;
    o[0] = f[i];
    o[1] = f[i + 4u];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *f = &G[0][0];
    uint i = 6u + c;
    o[0] = f[i];
    o[1] = f[i + 5u];
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant float *f = reinterpret_cast<constant float *>(&K[0]);
    uint i = 5u + c;
    o[0] = uint(f[i] * 10.0f);
    o[1] = uint(f[i + 3u] * 10.0f);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Arr *p = reinterpret_cast<device Arr *>(s);
    for (uint k = 0u; k < 4u; k++) {
        p->e[k].id = 900u + k;
        for (uint r = 0u; r < 4u; r++)
            p->e[k].v[r] = uint2(6000u + 100u * k + 20u * r, 6010u + 100u * k + 20u * r);
    }
    device uint *f = reinterpret_cast<device uint *>(&p->e[c].v[0]);
    uint i = 3u + c;
    o[0] = f[i];
    o[1] = f[i + 1u];
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S *p = reinterpret_cast<device S *>(s);
    p->n = 44u;
    for (uint r = 0u; r < 6u; r++) p->v[r] = uint2(7000u + 20u * r, 7010u + 20u * r);
    device uint *f = reinterpret_cast<device uint *>(&p->v[0]);
    uint i = 5u + c;
    o[0] = sum_dev(f, i);
    o[1] = sum_dev(f, 2u + c);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *f = reinterpret_cast<constant uint *>(&T[0]);
    uint i = 3u + c;
    o[0] = sum_const(f, i);
    o[1] = sum_const(f, i + 4u);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Grid *p = reinterpret_cast<device Grid *>(s);
    for (uint r = 0u; r < 3u; r++)
        for (uint col = 0u; col < 4u; col++) p->m[r][col] = 8000u + 40u * r + 10u * col;
    device uint *f = &p->m[1][0];
    int i = int(c) - 4;
    o[0] = f[i];
    o[1] = f[i + 8];
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    constant uint *f = reinterpret_cast<constant uint *>(&CS.v[0]);
    uint i = 4u + 2u * c;
    o[0] = f[i];
    o[1] = f[i + 1u];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const Grid *p = reinterpret_cast<device const Grid *>(b);
    device const uint *f = &p->m[0][0];
    uint i = 5u + c;
    o[0] = f[i];
    o[1] = f[i + 3u];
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

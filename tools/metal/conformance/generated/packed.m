// packed: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{259u,4017u},{387u,7017u},{515u,10017u},{643u,13017u}}},
{"q02",{{7012u,2005u},{10011u,2006u},{13010u,2007u},{16009u,2008u}}},
{"q03",{{667330u,3017u},{879441u,6017u},{1091552u,9017u},{1303663u,12017u}}},
{"q04",{{3049u,7034u},{4040u,13034u},{5031u,19034u},{6022u,25034u}}},
{"q05",{{13u,2665u},{45u,2669u},{809u,2673u},{25u,2677u}}},
{"q06",{{7u,13335u},{83u,13339u},{403u,13343u},{8003u,13347u}}},
{"q07",{{2224u,1007u},{3323u,2007u},{4422u,3007u},{5521u,4007u}}},
{"q08",{{1069039204u,3093312440u},{1069039973u,3093312440u},{1069040486u,3093312440u},{1069040871u,3093312440u}}},
{"q09",{{3233395371u,3704999623u},{4176603875u,336398079u},{808002075u,1279606327u},{1751210579u,2222814831u}}},
{"q10",{{9521667u,894u},{9982218u,978u},{10442769u,1062u},{10903320u,1146u}}},
{"q11",{{101050u,20051u},{1052u,20151u},{101054u,20253u},{1056u,20353u}}},
{"q12",{{305419664u,12856u},{305419665u,13112u},{305419666u,13368u},{305419667u,13624u}}},
{"q13",{{1555u,24u},{1557u,260u},{1559u,202u},{1561u,24u}}},
{"q14",{{1333u,782u},{1335u,819u},{1337u,1180u},{1339u,785u}}},
{"q15",{{4006u,166u},{4406u,182u},{4806u,198u},{5206u,214u}}},
{"q16",{{1993068039u,3238018306u},{1988873735u,3271572738u},{1987825159u,3296738562u},{1985728007u,3313515778u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct PF { packed_float3 p; float w; };
struct BoolBox { uint x; bool flag; uchar tail; uint y; };
struct ArrBox { float3 v[3]; uint tail; };
__attribute__((noinline)) static float3x3 tweak_mat(float3x3 m, uint k) {
    m[k % 3u] += float3(1.0f, 10.0f, 100.0f);
    m[2][k % 3u] += 0.5f;
    return m;
}
__attribute__((noinline)) static void write_vec(device uint4 &v, uint base) {
    v = uint4(base, base + 1u, base + 2u, base + 3u);
}
__attribute__((noinline)) static void write_vec_thread(thread float4 &v, float base) {
    v = float4(base, base + 0.25f, base + 0.5f, base + 0.75f);
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device packed_float3 *arr = (device packed_float3 *)s;
    for (uint i = 0u; i < 8u; i++)
        arr[i] = packed_float3(float(i + 1u), float(2u * i + 3u), float(4u * i) + 0.5f);
    packed_float3 v = arr[c + 1u];
    device const packed_float3 *bp = (device const packed_float3 *)b;
    o[0] = uint(v.x * 100.0f + v.y * 10.0f + v.z * 2.0f);
    o[1] = as_type<uint>(bp[c + 1u].y);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const packed_int3 *bp = (device const packed_int3 *)b;
    packed_int3 v = bp[c + 2u];
    device packed_int3 *arr = (device packed_int3 *)s;
    arr[c] = packed_int3(v.x, -int(c) - 5, v.z - v.y);
    packed_int3 w = arr[c];
    o[0] = uint(w.x + w.y + w.z);
    o[1] = uint(w.z * 2 - w.y);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device packed_uchar3 *arr = (device packed_uchar3 *)(s + 1);
    for (uint i = 0u; i < 8u; i++)
        arr[i] = packed_uchar3(a[i * 3u], a[i * 3u + 1u], uchar(i * 10u + c));
    packed_uchar3 v = arr[c + 3u];
    device const packed_uchar3 *bp = (device const packed_uchar3 *)b;
    packed_uchar3 w = bp[4u * (c + 1u)];
    o[0] = uint(v.x) * 10000u + uint(v.y) * 100u + uint(v.z);
    o[1] = uint(w.x) | (uint(w.y) << 8) | (uint(w.z) << 16);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device packed_short3 *arr = (device packed_short3 *)(s + 2);
    for (uint i = 0u; i < 8u; i++)
        arr[i] = packed_short3(short(i * 100u + 7u), short(0 - int(i * 10u + 3u)), short(1000u + i));
    packed_short3 v = arr[c + 2u];
    device const packed_short3 *bp = (device const packed_short3 *)b;
    packed_short3 w = bp[2u * c + 2u];
    o[0] = uint(int(v.x) * 10 + int(v.z) + int(v.y));
    o[1] = uint(int(w.x) + int(w.y) * 100000 + int(w.z));
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3x3 m;
    m[0] = float3(1.0f, 2.0f, 3.0f);
    m[1] = float3(10.0f, 20.0f, 30.0f);
    m[2] = float3(100.0f, 200.0f, 300.0f);
    uint i = c % 3u;
    uint j = (c + 2u) % 3u;
    m[i][j] += float(c) + 0.25f;
    *(device float3x3 *)(s + 16) = m;
    float3x3 r = *(device float3x3 *)(s + 16);
    float3 t = r[0] + r[1] + r[2];
    o[0] = uint(r[i][j] * 4.0f);
    o[1] = uint((t.x + t.y + t.z) * 4.0f);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float4x2 m;
    m[0] = float2(1.0f, 2.0f);
    m[1] = float2(10.0f, 20.0f);
    m[2] = float2(100.0f, 200.0f);
    m[3] = float2(1000.0f, 2000.0f);
    m[3][0] += float(c);
    uint i = c;
    uint j = c % 2u;
    m[i][j] += 0.75f;
    *(device float4x2 *)(s + 8) = m;
    float4x2 r = *(device float4x2 *)(s + 8);
    float2 t = r[0] + r[1] + r[2] + r[3];
    o[0] = uint(r[i][j] * 4.0f);
    o[1] = uint((t.x + t.y) * 4.0f);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device PF *arr = (device PF *)s;
    for (uint i = 0u; i < 6u; i++) {
        PF tmp;
        tmp.p = packed_float3(float(i + 1u), float(i * 10u) + 2.5f, float(100u - i));
        tmp.w = float(i * 1000u + 7u);
        arr[i] = tmp;
    }
    PF v = arr[c + 1u];
    arr[c + 3u] = v;
    PF w = arr[c + 3u];
    o[0] = uint(w.p.x * 1000.0f + w.p.y * 10.0f + w.p.z);
    o[1] = uint(w.w);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device half4 *)s = half4(half(1.5f + float(c)), half(-2.25f), half(0.5f), half(8.0f));
    uint2 hu = *(device uint2 *)s;
    *(device short4 *)(s + 16) = short4(short(100u + c), short(-200), short(3000), short(-4000));
    uint2 su = *(device uint2 *)(s + 16);
    o[0] = hu.x ^ su.x;
    o[1] = hu.y ^ su.y;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint off = 8u * (c + 3u);
    uint2 v = *(device const uint2 *)(a + off);
    o[0] = v.x;
    o[1] = v.y;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar3 v = uchar3(a[c], a[c + 10u], a[c + 20u]);
    *(device uchar3 *)(s + 4) = v;
    uchar3 v2 = *(device uchar3 *)(s + 4);
    float3 f = float3(v2) + float3(0.5f, 1.25f, 2.75f);
    uchar3 w = uchar3(f);
    o[0] = uint(w.x) | (uint(w.y) << 8) | (uint(w.z) << 16);
    o[1] = uint((f.x + f.y + f.z) * 4.0f);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device BoolBox *boxes = (device BoolBox *)s;
    boxes[c].x = 1000u + c;
    boxes[c].flag = (c % 2u == 0u);
    boxes[c].tail = uchar(50u + c);
    boxes[c].y = 2000u + 10u * c;
    BoolBox v = boxes[c];
    o[0] = v.x + (v.flag ? 100000u : 0u) + uint(v.tail);
    o[1] = v.y * 10u + uint(s[12u * c + 4u]) + uint(s[12u * c + 5u]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    *(device ulong *)(s + 8) = (ulong(0x12345678u) << 32) | ulong(1000u + c);
    *(device long *)(s + 24) = -((long(c + 2u) << 40) + 12345L);
    ulong u = *(device ulong *)(s + 8);
    long v = *(device long *)(s + 24);
    ulong vb = as_type<ulong>(v);
    o[0] = uint(u >> 32) ^ uint(u);
    o[1] = uint(vb >> 32) ^ uint(vb);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float3x3 m;
    m[0] = float3(1.0f, 2.0f, 3.0f);
    m[1] = float3(10.0f, 20.0f, 30.0f);
    m[2] = float3(100.0f, 200.0f, 300.0f);
    m[0][0] += float(c);
    float3x3 r = tweak_mat(m, c);
    *(device float3x3 *)(s + 16) = r;
    float3x3 q = *(device float3x3 *)(s + 16);
    float3 t = q[0] + q[1] + q[2];
    o[0] = uint((t.x + t.y + t.z) * 2.0f);
    o[1] = uint(q[c % 3u][(c + 1u) % 3u] * 2.0f);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device ArrBox *p = (device ArrBox *)s;
    p->v[0] = float3(1.0f, 2.0f, 3.0f);
    p->v[1] = float3(10.0f, 20.0f, 30.0f);
    p->v[2] = float3(100.0f, 200.0f, 300.0f);
    p->v[0] += float3(float(c), 0.0f, 0.0f);
    p->v[c % 3u] += float3(0.0f, 0.5f, 0.0f);
    p->tail = 777u + c;
    ArrBox q = *p;
    float3 t = q.v[0] + q.v[1] + q.v[2];
    o[0] = uint((t.x + t.y + t.z) * 2.0f);
    o[1] = *(device uint *)(s + 48) + uint(q.v[c % 3u].y * 2.0f);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    write_vec(*(device uint4 *)(s + 32), 1000u + 100u * c);
    uint4 v = *(device uint4 *)(s + 32);
    float4 f;
    write_vec_thread(f, 10.0f + float(c));
    o[0] = v.x + v.y + v.z + v.w;
    o[1] = uint((f.x + f.y + f.z + f.w) * 4.0f);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint2 uv = uint2(0x89ABCDEFu, 1000u + c);
    ulong u = as_type<ulong>(uv);
    uint2 uv2 = as_type<uint2>(u ^ (ulong(c) << 32));
    float2 fv = float2(2.5f + float(c), -0.75f);
    ulong fu = as_type<ulong>(fv);
    float2 fv2 = as_type<float2>(fu);
    half2 hv = half2(half(1.25f), half(-2.5f - float(c)));
    uint hu = as_type<uint>(hv);
    half2 hv2 = as_type<half2>(hu);
    o[0] = uv2.x ^ uv2.y ^ uint(fu) ^ uint(fu >> 32);
    o[1] = hu ^ uint((fv2.x - fv2.y) * 4.0f) ^ uint((float(hv2.x) - float(hv2.y)) * 4.0f);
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

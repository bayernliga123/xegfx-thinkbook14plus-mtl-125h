// mixed: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1577219u,875374111u},{5261627u,1818582615u},{8946035u,2761791119u},{12630443u,3704999623u}}},
{"q02",{{4176603875u,1314303u},{808002075u,4998455u},{1751210579u,8682863u},{2694419083u,12367271u}}},
{"q03",{{1346978363u,1818582615u},{4176603875u,336398079u},{2694419083u,3166023335u},{1212234291u,1683838543u}}},
{"q04",{{521210371u,1346978363u},{1936023127u,2761791119u},{3350835883u,4176603875u},{453838591u,1279606327u}}},
{"q05",{{3240099840u,2779054318u},{3210739712u,2779054319u},{3217031168u,2779054320u},{3208642560u,2779054321u}}},
{"q06",{{2290186867u,10327695u},{3233395371u,14012103u},{4176603875u,853759u},{808002075u,4537911u}}},
{"q07",{{4008635905u,4008636142u},{4008635904u,4008636142u},{4008635905u,4008636142u},{4008635905u,4008636142u}}},
{"q08",{{403769859u,875374111u},{1818582615u,2761791119u},{3233395371u,3704999623u},{336398079u,1279606327u}}},
{"q09",{{875374111u,2425385072u},{3704999623u,2962264176u},{2222814831u,2427498640u},{3637627587u,2425401520u}}},
{"q10",{{1577219u,875374349u},{5261627u,1818582853u},{8946035u,2761791357u},{12630443u,3704999861u}}},
{"q11",{{4176603875u,3940808945u},{808002075u,572207145u},{1751210579u,1515415649u},{2694419083u,2458624153u}}},
{"q12",{{241620u,81216u},{241621u,81217u},{241622u,81218u},{241623u,81219u}}},
{"q13",{{1346978363u,2290186867u},{3704999623u,336398079u},{1751210579u,2694419083u},{4109231839u,740630039u}}},
{"q14",{{17u,3994170528u},{1017u,3994236321u},{2017u,3994302114u},{3017u,3994367907u}}},
{"q15",{{1432765406u,10161u},{1432765150u,11162u},{1432764882u,12163u},{1432764626u,13164u}}},
{"q16",{{2260978570u,4008758014u},{4163553662u,4008823551u},{2070530658u,4008889084u},{4204316494u,4008954621u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct M1 { uchar x; ushort y; uint z; };
struct M2 { uint z; uchar x; ushort y; };
struct M3 { uchar x; ulong w; uint z; };
struct M4 { uchar3 v; uchar t; uint z; };
struct M5 { packed_float3 p; uint z; };
struct M6 { short2 v; ushort y; uchar x; };
struct M7 { bool f; uchar x; ushort y; uint z; };
struct M8 { uchar arr[3]; uchar t; uint vals[2]; };
struct Inner { ushort y; uchar x; uchar t; };
struct Outer { uint head; Inner in[3]; uint tail; };
struct Big { ulong w; uchar x; ushort y; uint z; };
struct Mega { uchar x; ushort y; uint z; ulong w; uchar3 v; packed_float3 p; short2 q; bool f; uchar arr[2]; ushort tail; };
static uint outer_mid(device const Outer &r) {
    return uint(r.in[1].y) | (uint(r.in[1].x) << 16) | (uint(r.in[1].t) << 24);
}
static M2 make_m2(uint z, uint c) {
    M2 m;
    m.z = z;
    m.x = uchar(0xA0u + c);
    m.y = ushort(0x1234u + c * 0x0101u);
    return m;
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M1 *p = reinterpret_cast<device const M1 *>(a);
    o[0] = uint(p[c].x) | (uint(p[c].y) << 8);
    o[1] = p[c].z;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M2 *p = reinterpret_cast<device const M2 *>(a);
    uint i = 4u + c;
    o[0] = p[i].z;
    o[1] = uint(p[i].x) | (uint(p[i].y) << 8);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M3 *p = reinterpret_cast<device const M3 *>(a);
    o[0] = uint(p[c].w);
    o[1] = uint(p[c].w >> 32);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M4 *p = reinterpret_cast<device const M4 *>(a);
    o[0] = uint(p[c].v.x) | (uint(p[c].v.y) << 8) | (uint(p[c].v.z) << 16) | (uint(p[c].t) << 24);
    o[1] = p[c].z;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M5 *p = reinterpret_cast<device M5 *>(s);
    p[c].p = packed_float3(1.0f + float(c), -2.5f, 0.25f + 0.5f * float(c));
    p[c].z = 0xA5A50000u + c;
    o[0] = as_type<uint>(p[c].p.x) ^ as_type<uint>(p[c].p.y) ^ as_type<uint>(p[c].p.z);
    o[1] = p[c].z + uint(s[c * 16u + 16u]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M6 *p = reinterpret_cast<device const M6 *>(a);
    uint i = 2u + c;
    o[0] = uint(ushort(p[i].v.x)) | (uint(ushort(p[i].v.y)) << 16);
    o[1] = uint(p[i].y) | (uint(p[i].x) << 16);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M7 *p = reinterpret_cast<device M7 *>(s);
    p[c].f = (c != 1u);
    device const uint *raw = reinterpret_cast<device const uint *>(s);
    o[0] = raw[2u * c];
    o[1] = raw[2u * c + 1u];
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M8 *p = reinterpret_cast<device const M8 *>(a);
    o[0] = uint(p[c].arr[0]) | (uint(p[c].arr[1]) << 8) | (uint(p[c].arr[2]) << 16) | (uint(p[c].t) << 24);
    o[1] = p[c].vals[c & 1u];
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const Outer *p = reinterpret_cast<device const Outer *>(a);
    uint j = c % 3u;
    o[0] = uint(p[c].in[j].y) | (uint(p[c].in[j].x) << 16) | (uint(p[c].in[j].t) << 24);
    o[1] = p[c].head ^ p[c].tail;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M1 *src = reinterpret_cast<device const M1 *>(a);
    device M1 *dst = reinterpret_cast<device M1 *>(s);
    dst[4u + c] = src[c];
    dst[9] = dst[4u + c];
    o[0] = uint(dst[9].x) | (uint(dst[9].y) << 8);
    o[1] = dst[9].z + uint(s[80]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *u = reinterpret_cast<device const uint *>(a);
    uint v = u[8u + 2u * c];
    ushort2 h = as_type<ushort2>(v);
    o[0] = v;
    o[1] = (uint(h.x) << 16) | uint(h.y);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const M3 *p = reinterpret_cast<device const M3 *>(a);
    device const M5 *q = reinterpret_cast<device const M5 *>(a);
    device const Outer *r = reinterpret_cast<device const Outer *>(a);
    uint d1 = uint(reinterpret_cast<device const uchar *>(&p[c].w) - reinterpret_cast<device const uchar *>(&p[c]));
    uint d2 = uint(reinterpret_cast<device const uchar *>(&q[c].z) - reinterpret_cast<device const uchar *>(&q[c]));
    uint d3 = uint(reinterpret_cast<device const uchar *>(&r[c].tail) - reinterpret_cast<device const uchar *>(&r[c]));
    o[0] = uint(sizeof(M3) * 10000u + sizeof(Big) * 100u + sizeof(Outer) + c);
    o[1] = d1 * 10000u + d2 * 100u + d3 + c;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const Outer *p = reinterpret_cast<device const Outer *>(a);
    o[0] = outer_mid(p[c]);
    o[1] = p[c].tail;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device M2 *p = reinterpret_cast<device M2 *>(s);
    p[2u + c] = make_m2(b[c], c);
    o[0] = p[2u + c].z;
    o[1] = uint(p[2u + c].x) | (uint(p[2u + c].y) << 8) | (uint(s[(2u + c) * 8u + 8u]) << 24);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Big *p = reinterpret_cast<device Big *>(s);
    p[c].w = 0x1122334455667788ULL + ulong(c);
    p[c].x = uchar(0x90u + c);
    p[c].y = ushort(0x3456u + c * 0x0101u);
    p[c].z = b[10u + c];
    o[0] = uint(p[c].w) ^ uint(p[c].y);
    o[1] = p[c].z + uint(p[c].x);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Mega *p = reinterpret_cast<device Mega *>(s);
    p[c].x = uchar(0x30u + c);
    p[c].y = ushort(0xBEEFu - c);
    p[c].z = b[c];
    p[c].w = 0x0123456789ABCDEFULL + ulong(c);
    p[c].v = uchar3(uchar(1u + c), uchar(2u + c), uchar(3u + c));
    p[c].p = packed_float3(0.5f, 1.5f + float(c), -0.25f);
    p[c].q = short2(short(-3 - int(c)), short(7 + int(c)));
    p[c].f = (c != 2u);
    p[c].arr[0] = uchar(0xF0u + c);
    p[c].arr[1] = uchar(0x0Fu - c);
    p[c].tail = ushort(0xCAFEu ^ c);
    uint chk = p[c].z ^ uint(p[c].w) ^ uint(p[c].w >> 32);
    chk ^= as_type<uint>(p[c].p.x) ^ as_type<uint>(p[c].p.y) ^ as_type<uint>(p[c].p.z);
    chk ^= uint(p[c].v.x) | (uint(p[c].v.y) << 8) | (uint(p[c].v.z) << 16) | (uint(p[c].x) << 24);
    chk ^= uint(ushort(p[c].q.x)) | (uint(ushort(p[c].q.y)) << 16);
    chk ^= uint(p[c].y) | (uint(p[c].arr[1]) << 16) | (p[c].f ? 0x80000000u : 0u);
    o[0] = chk;
    o[1] = uint(p[c].tail) | (uint(p[c].arr[0]) << 16) | (uint(s[c * 48u + 48u]) << 24);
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

// mx7buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2222814831u,808002075u},{269026043u,3637627587u},{2627047047u,1212234291u},{673258003u,4041859803u}}},
{"q02",{{2694419083u,3637627587u},{673258003u,2088070759u},{2963907227u,3907115731u},{942746147u,2357558903u}}},
{"q03",{{58589u,40626u},{47795u,33437u},{37001u,47836u},{54991u,40647u}}},
{"q04",{{176u,2764u},{200u,13582u},{184u,15108u},{208u,25926u}}},
{"q05",{{2559675011u,1616466507u},{3570255551u,673258003u},{2627047047u,1683838543u},{3637627587u,3166023335u}}},
{"q06",{{4294953667u,4294957265u},{25693u,4294934649u},{4294945443u,4294949041u},{17469u,24665u}}},
{"q07",{{90u,118u},{58u,23u},{4294967168u,86u},{54u,19u}}},
{"q08",{{19248u,21165u},{41920u,40003u},{25305u,27222u},{42226u,46060u}}},
{"q09",{{1791u,8731u},{55505u,764u},{47281u,54479u},{35459u,46256u}}},
{"q10",{{177u,6322u},{191u,5468u},{61u,1042u},{26u,1707u}}},
{"q11",{{3637627587u,4109231839u},{1212234291u,2155442795u},{3570255551u,4041859803u},{1616466507u,2559675011u}}},
{"q12",{{2694419083u,2222814831u},{4041859803u,3570255551u},{1077490219u,605885967u},{2424930939u,1953326687u}}},
{"q13",{{2694419083u,622266618u},{269026043u,1952864330u},{4041859803u,3300370842u},{1616466507u,352778474u}}},
{"q14",{{31360u,16016u},{38751u,44351u},{64542u,63342u},{20797u,26397u}}},
{"q15",{{9u,828165u},{205u,20714u},{1u,204965u},{53u,1037114u}}},
{"q16",{{673258003u,3570255551u},{3031279263u,2088070759u},{1549094471u,134347507u},{3907115731u,2963907227u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { uint v[4]; uint tail; };
struct S02 { uint v[6]; ushort tail; ushort pad; };
struct S03 { ushort v[8]; uint tail; };
struct S04 { uchar v[12]; uint tail; };
struct S05 { int v[4]; int tail; };
struct S06 { short v[6]; uint tail; };
struct S07 { char v[10]; ushort tail; };
struct S08 { uint v[3]; uint tail; uint extra; };
struct S09 { ushort v[5]; ushort tail; uint extra; };
struct S10 { uchar v[7]; uchar tail; ushort extra; uint last; };
struct S11 { float v[4]; uint tail; };
struct S12 { ulong v[2]; uint tail; uint pad; };
struct S13 { uint2 v[2]; uint tail; uint pad; };
struct S14 { ushort v[8]; ushort tail; ushort pad; };
struct S15 { uchar v[16]; uint tail; };
struct S16 { int v[5]; short tail; short pad; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S01 *p = (device const S01 *)a;
    for (uint i = 0u; i < 2u + c; i++) { p++; }
    uint idx = (uint(a[9u + c]) + c + (b[c] & 3u)) & 3u;
    o[0] = p->v[idx];
    o[1] = p->v[(idx + 1u + (c & 1u)) & 3u];
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S02 *p = (device const S02 *)a;
    for (uint i = 0u; i < 2u; i++) { p += 1u + c; }
    uint idx = (uint(a[20u + c]) + c + b[2u + c]) % 6u;
    o[0] = p->v[idx];
    o[1] = p->v[(idx + 2u + (c & 1u)) % 6u];
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S03 *p = (device const S03 *)a;
    for (uint i = 0u; i < 5u; i++) {
        if (((uint(a[i * 3u + c]) + i + c) & 1u) == 0u) { p += 1u; } else { p += 2u; }
    }
    uint idx = (uint(a[30u + c]) + c + (b[c] >> 3u)) & 7u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 3u + (c & 1u)) & 7u]) + uint(a[40u + c]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S04 *base = (device S04 *)s;
    for (uint i = 0u; i < 8u; i++) {
        for (uint j = 0u; j < 12u; j++) { base[i].v[j] = uchar(uint(a[i * 12u + j]) + b[i & 7u] + j * 11u); }
        base[i].tail = b[i] + i;
    }
    device S04 *p = base;
    p += 1u;
    for (uint i = 0u; i < 1u + c; i++) { ++p; }
    uint idx = (uint(a[5u + c]) + c * 3u) % 12u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 5u + (c & 1u)) % 12u]) * 257u + uint(p->v[(idx + 1u) % 12u]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S05 *p = (device const S05 *)a;
    p += 8u;
    for (uint i = 0u; i < 2u + c; i++) { p -= 1u; }
    uint idx = (uint(a[50u + c]) + (b[4u + c] >> 5u)) & 3u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 2u + (c & 1u)) & 3u]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S06 *p = (device const S06 *)a;
    for (uint i = 0u; i < 4u; i++) { p += (i < c) ? 2u : 1u; }
    uint idx = (uint(a[60u + c]) + c * 2u + (b[c] & 7u)) % 6u;
    o[0] = uint(int(p->v[idx]));
    o[1] = uint(int(p->v[(idx + 1u + (c & 1u)) % 6u]));
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S07 *p = (device const S07 *)a;
    for (uint i = 0u; i < 3u + c; i++) { p += 1u + (i & 1u); }
    uint idx = (uint(a[70u + c]) + c + (b[6u + c] >> 2u)) % 10u;
    o[0] = uint(int(p->v[idx]));
    o[1] = uint(int(p->v[(idx + 4u + (c & 1u)) % 10u]));
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S08 *base = (device S08 *)s;
    for (uint i = 0u; i < 10u; i++) {
        for (uint j = 0u; j < 3u; j++) { base[i].v[j] = b[i * 3u + j] + uint(a[i * 7u + j]) * 131u; }
        base[i].tail = i * 17u;
        base[i].extra = b[i];
    }
    device S08 *p = base;
    for (uint i = 0u; i < 1u + c; i++) { p += 2u; }
    uint idx = (uint(a[80u + c]) + c) % 3u;
    o[0] = p->v[idx];
    o[1] = p->v[(idx + 1u + (c & 1u)) % 3u];
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S09 *p = (device const S09 *)a;
    for (uint i = 0u; i < 2u; i++) {
        for (uint j = 0u; j < 1u + c; j++) { p++; }
    }
    uint idx = (uint(a[90u + c]) + (b[8u + c] >> 4u)) % 5u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 2u + (c & 1u)) % 5u]) + c;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S10 *p = (device const S10 *)a;
    for (uint i = 0u; i < 5u; i++) { p += 1u + ((b[i + c] >> (i + 2u)) & 1u); }
    uint idx = (uint(a[100u + c]) + c * 2u) % 7u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 3u + (c & 1u)) % 7u]) * 31u + uint(p->v[(idx + 1u) % 7u]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S11 *p = (device const S11 *)a;
    for (uint i = 0u; i < 3u + c; i++) { p = p + 1u; }
    uint idx = (uint(a[110u + c]) + c + (b[c] >> 6u)) & 3u;
    o[0] = as_type<uint>(p->v[idx]);
    o[1] = as_type<uint>(p->v[(idx + 1u + (c & 1u)) & 3u]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S12 *p = (device const S12 *)a;
    for (uint i = 0u; i < 1u + c; i++) { p += 2u; }
    uint idx = (uint(a[120u + c]) + c) & 1u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[1u - idx] >> 32u);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S13 *p = (device const S13 *)a;
    for (uint i = 0u; i < 2u + c; i++) { p++; }
    uint idx = (uint(a[130u + c]) + c + (b[10u + c] >> 3u)) & 1u;
    o[0] = p->v[idx].x;
    o[1] = p->v[idx].y + p->v[1u - idx].x;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device S14 *base = (device S14 *)s;
    for (uint i = 0u; i < 9u; i++) {
        for (uint j = 0u; j < 8u; j++) { base[i].v[j] = ushort(b[i * 4u + (j & 3u)] + uint(a[i * 9u + j]) * 257u + j); }
        base[i].tail = ushort(i);
        base[i].pad = ushort(b[i]);
    }
    device S14 *p = base;
    for (uint i = 0u; i < 4u; i++) { p += (i < c) ? 2u : 1u; }
    uint idx = (uint(a[140u + c]) + c * 3u) & 7u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 1u + (c & 1u)) & 7u]);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S15 *p = (device const S15 *)a;
    for (uint i = 0u; i < 3u + c; i++) { p++; }
    p += c;
    uint idx = (uint(a[150u + c]) + c * 5u + (b[c] & 15u)) & 15u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 7u + (c & 1u)) & 15u]) * 4099u + uint(p->v[(idx + 2u) & 15u]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const S16 *p = (device const S16 *)a;
    p += 6u;
    for (uint i = 0u; i < 2u + c; i++) { p -= 1u; }
    for (uint i = 0u; i < c; i++) { p += 2u; }
    uint idx = (uint(a[160u + c]) + c + (b[12u + c] >> 5u)) % 5u;
    o[0] = uint(p->v[idx]);
    o[1] = uint(p->v[(idx + 2u + (c & 1u)) % 5u]);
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

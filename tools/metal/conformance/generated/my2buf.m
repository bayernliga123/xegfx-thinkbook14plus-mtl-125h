// my2buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{49275u,22086u},{50310u,22094u},{49335u,22098u},{50370u,22114u}}},
{"q02",{{77940u,871u},{78544u,878u},{79148u,533u},{79752u,756u}}},
{"q03",{{81202u,12075u},{82402u,12199u},{83602u,12323u},{84802u,12447u}}},
{"q04",{{53833u,27455u},{44254u,33482u},{48791u,38405u},{35244u,44560u}}},
{"q05",{{32773u,16045u},{32797u,16051u},{32821u,16057u},{32845u,16063u}}},
{"q06",{{121220u,4100u},{129221u,4118u},{137222u,4136u},{145223u,4154u}}},
{"q07",{{100563u,10353u},{100466u,10323u},{100369u,10293u},{100272u,10263u}}},
{"q08",{{60257u,25660u},{60265u,25663u},{60273u,25662u},{60281u,25657u}}},
{"q09",{{38562u,21526u},{38571u,21530u},{38580u,21534u},{38589u,21538u}}},
{"q10",{{86870u,12423u},{86898u,12437u},{86926u,12451u},{86954u,12465u}}},
{"q11",{{144487u,32042u},{144519u,32042u},{144551u,32042u},{144327u,32034u}}},
{"q12",{{27266u,5015u},{27481u,5245u},{27696u,5475u},{27911u,5705u}}},
{"q13",{{23132u,207u},{23142u,202u},{23152u,201u},{23162u,196u}}},
{"q14",{{74285u,4965u},{62215u,8984u},{74369u,4943u},{62299u,11490u}}},
{"q15",{{169511u,31062u},{169519u,31061u},{169527u,31048u},{169535u,31047u}}},
{"q16",{{1229645u,89234u},{1352350u,89389u},{1471055u,89544u},{1591360u,89699u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Cell { uint v[3]; uint tag; };
struct Wide { uint v[4]; ushort tag; ushort pad; };
struct Small { ushort v[4]; uchar tag; uchar pad[3]; };
struct Byte { uchar v[5]; uchar tag; ushort w; };
struct Mix { int v[3]; int tag; };
struct Pair { uint v[2]; uint w[2]; };
struct Deep { Cell v[2]; uint tag; };
struct Nest { uint head; Cell v[2]; uint tail; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell l[8];
    for (uint i = 0; i < 8; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = b[i * 3 + j] + uint(a[i * 5 + j]) + c * 11u; l[i].tag = b[30 + i] ^ (c + i); }
    thread Cell *q = l + 5;
    uint x = q[-1].v[c & 1u] + (*(q - 3)).tag;
    q[-2].v[1] = x + uint(a[40 + c]);
    o[0] = l[3].v[1] + q[-4].v[2];
    o[1] = (*(q - 1)).v[0] ^ l[1].tag ^ uint(s[9]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell l[8];
    for (uint i = 0; i < 8; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = b[i + j * 8] + uint(a[10 + i * 3 + j]) * (c + 2u); l[i].tag = 100u + i * 17u + c; }
    thread Cell *q = l + 7;
    uint x = 0; uint y = 0;
    for (uint i = 0; i < 4; i++) { x += q[-1].v[2] + q->tag; y ^= (*(q - 1)).v[0] + i; if (i < 3) q -= 2; }
    o[0] = x; o[1] = y + uint(a[70 + c]) + uint(s[3]);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Wide l[7];
    for (uint i = 0; i < 7; i++) { for (uint j = 0; j < 4; j++) l[i].v[j] = b[5 + i * 4 + j] + c * 100u + j; l[i].tag = ushort(300u + i * 31u + c); l[i].pad = ushort(i + 7u); }
    thread Wide *q = l + 6;
    q[-1].v[3] = b[50 + c] + uint(a[21]);
    q[-3].tag = ushort(uint(q[-3].tag) + uint(a[30 + c]) + 1000u);
    (*(q - 5)).v[0] += q[-2].v[1];
    o[0] = l[5].v[3] + l[1].v[0];
    o[1] = uint(l[3].tag) * 3u + q[-6].v[2] + uint(s[12]);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell l[10];
    for (uint i = 0; i < 10; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = b[i * 2 + j] ^ (uint(a[i * 7 + j]) << (j + 1)); l[i].tag = i * 1000u + c * 13u; }
    thread Cell *q = l + 5 + c;
    uint x = q[-1].v[0] + q[-2 - int(c)].tag + (*(q - 4)).v[2];
    q[-3].v[c & 1u] = x ^ b[60];
    o[0] = l[2 + c].v[c & 1u];
    o[1] = x + q[1].v[1] + uint(s[20 + c]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Small l[9];
    for (uint i = 0; i < 9; i++) { for (uint j = 0; j < 4; j++) l[i].v[j] = ushort(b[i + j] + uint(a[i * 4 + j]) * 3u + c); l[i].tag = uchar(20u + i * 9u + c); for (uint j = 0; j < 3; j++) l[i].pad[j] = uchar(i + j); }
    thread Small *q = l + 8;
    uint x = 0;
    for (uint i = 0; i < 4; i++) { q[-1].v[3] = ushort(uint(q[-1].v[3]) + uint(a[50 + i + c])); x += uint(q[-1].v[0]) + uint(q->tag); if (i < 3) q -= 2; }
    o[0] = x + uint(l[7].v[3]) + uint(l[1].v[3]);
    o[1] = uint((*(q - 1)).v[2]) * 5u + uint(q[1].tag) + uint(s[5]);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Byte l[8];
    for (uint i = 0; i < 8; i++) { for (uint j = 0; j < 5; j++) l[i].v[j] = uchar(uint(a[i * 9 + j]) + i * 7u + c); l[i].tag = uchar(200u - i * 11u); l[i].w = ushort(b[10 + i] + c); }
    thread Byte *q = l + 6;
    q[-2].v[4] = uchar(uint(q[-2].v[4]) + uint(a[80 + c]));
    (*(q - 4)).tag = uchar(uint((*(q - 4)).tag) ^ uint(a[90]));
    o[0] = uint(l[4].v[4]) * 1000u + uint(l[2].tag) + uint(q[-1].w);
    o[1] = uint(q[-6].v[0]) + uint(q[-3].v[2]) * 17u + uint(s[1]);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Mix l[8];
    for (uint i = 0; i < 8; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = int(b[i * 3 + j] & 1023u) - int(i * 200u) - int(c * 30u) + int(a[i + j]); l[i].tag = int(i) * 111 - 300; }
    thread Mix *q = l + 7;
    q[-3].v[1] += q[-1].tag - int(a[33 + c]);
    int x = (*(q - 6)).v[2] + q[-2].v[0] + l[4].v[1];
    o[0] = uint(x + 100000);
    o[1] = uint(q[-7].tag + 1000) * 7u + uint(q[-4].v[2] + 5000) + uint(s[8]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair l[8];
    for (uint i = 0; i < 8; i++) { for (uint j = 0; j < 2; j++) { l[i].v[j] = b[i * 2 + j] + c; l[i].w[j] = b[20 + i * 2 + j] ^ uint(a[i * 6 + j]); } }
    thread Pair *q = l + 5;
    q[-1].w[0] += q[-2].v[1];
    q[-4].v[0] = (*(q - 3)).w[1] + uint(a[44 + c]);
    o[0] = l[4].w[0] + l[1].v[0];
    o[1] = q[-5].w[1] ^ q[2].v[0] ^ uint(s[15]);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Deep l[6];
    for (uint i = 0; i < 6; i++) { for (uint k = 0; k < 2; k++) { for (uint j = 0; j < 3; j++) l[i].v[k].v[j] = b[i * 6 + k * 3 + j] + uint(a[i * 11 + k + j]) + c; l[i].v[k].tag = i * 100u + k * 10u + c; } l[i].tag = 9000u + i; }
    thread Deep *q = l + 5;
    q[-1].v[1].v[2] += q[-2].v[0].tag;
    (*(q - 4)).v[0].v[1] = q[-3].tag + uint(a[60 + c]);
    o[0] = l[4].v[1].v[2] + l[1].v[0].v[1];
    o[1] = q[-5].v[1].tag * 3u + q[-2].v[1].v[0] + uint(s[6]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Nest l[7];
    for (uint i = 0; i < 7; i++) { l[i].head = b[i] + c * 7u; for (uint k = 0; k < 2; k++) { for (uint j = 0; j < 3; j++) l[i].v[k].v[j] = b[10 + i * 6 + k * 3 + j] ^ uint(a[i * 13 + j]); l[i].v[k].tag = i + k * 50u; } l[i].tail = 500u + i * 19u; }
    thread Nest *q = l + 5;
    uint x = 0;
    for (uint i = 0; i < 3; i++) { x += q[-1].v[1].v[2] + q[-1].tail; q[-1].head += uint(a[20 + i + c]); if (i < 2) q -= 2; }
    o[0] = x + l[4].head + l[0].head;
    o[1] = (*(q - 1)).v[0].v[0] + q[1].head + uint(s[11]);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell l[9];
    for (uint i = 0; i < 9; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = b[3 + i * 3 + j] + j * 100u; l[i].tag = i; }
    thread Cell *q = l + 8;
    for (uint i = 0; i < 4; i++) { q[-1].v[0] += uint(a[30 + i * 4 + c]) + i * 1000u; q[-1].tag = 700u + i + c; if (i < 3) q -= 2; }
    uint x = 0; for (uint i = 0; i < 9; i++) x += l[i].v[0] + l[i].tag;
    o[0] = x;
    o[1] = l[7].v[0] ^ l[1].v[0] ^ uint(s[2]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Wide l[9];
    for (uint i = 0; i < 9; i++) { for (uint j = 0; j < 4; j++) l[i].v[j] = b[i * 4 + j] + uint(a[i + j * 20]) * (c + 1u); l[i].tag = ushort(i * 40u + 5u); l[i].pad = ushort(i); }
    thread Wide *q = l + 8;
    thread Wide *r = l + 3;
    q[-5].v[2] += r[-1].v[0];
    r[-2].tag = ushort(uint(q[-7].tag) + uint(a[55 + c]));
    o[0] = r[0].v[2] + l[1].v[1];
    o[1] = uint(l[1].tag) * 9u + (*(q - 8)).v[3] + uint(s[18]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell l[10];
    for (uint i = 0; i < 10; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = b[i + j * 10] + c * 3u; l[i].tag = 40u + i; }
    thread Cell *q = l + 9;
    int d1 = int(q - l);
    int d2 = int((q - 3) - l);
    q[-d2].v[1] += uint(d1) * 1000u + uint(a[66 + c]);
    o[0] = l[3].v[1] + uint(d1 * 100 + d2);
    o[1] = q[-9].v[0] ^ q[-1].tag ^ uint(s[4]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pair l[8];
    for (uint i = 0; i < 8; i++) { for (uint j = 0; j < 2; j++) { l[i].v[j] = b[8 + i * 2 + j] + c * 21u; l[i].w[j] = b[30 + i * 2 + j] + uint(a[i * 8 + j]); } }
    thread Pair *q = l + 6;
    if ((c & 1u) != 0u) q -= 3; else q -= 1;
    q[-1].w[1] += q[1].v[0];
    uint x = (*(q - 2)).v[1] + q[-1].w[1];
    o[0] = x;
    o[1] = l[1].w[0] ^ l[4].w[1] ^ l[2].w[1] ^ uint(s[7]);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell l[10];
    for (uint i = 0; i < 10; i++) { for (uint j = 0; j < 3; j++) l[i].v[j] = b[i * 3 + j] ^ (uint(a[i * 10 + j]) << 2); l[i].tag = i * 3u + c; }
    thread Cell *q = l + 9;
    uint x = 0; uint y = 0;
    for (int i = 0; i < 6; i++) { x += q[-i].v[i % 3] + q[-i].tag; if ((i & 1) == 0) q[-i].v[2] += uint(a[40 + i] + c); y ^= q[-i].v[2]; }
    o[0] = x + l[9].v[2] + l[5].v[2];
    o[1] = y + (*(q - 9)).v[1] + uint(s[13]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Byte l[7];
    for (uint i = 0; i < 7; i++) { for (uint j = 0; j < 5; j++) l[i].v[j] = uchar(uint(a[i * 15 + j]) + i * 3u + c * 5u); l[i].tag = uchar(10u + i); l[i].w = ushort(b[20 + i]); }
    thread Byte *q = l + 6;
    thread uchar *p = q[-2].v + 4;
    p[-3] = uchar(uint(p[-3]) + uint(a[100 + c]));
    p[-4] = uchar(uint(p[0]) ^ uint(q[-5].tag));
    s[10] = p[-3]; s[11] = l[4].v[0]; s[12] = (*(q - 1)).v[2];
    o[0] = uint(s[10]) * 10000u + uint(s[11]) * 100u + uint(s[12]);
    o[1] = uint(q[-6].w) + uint(p[-1]) * 31u + uint(b[63]);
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

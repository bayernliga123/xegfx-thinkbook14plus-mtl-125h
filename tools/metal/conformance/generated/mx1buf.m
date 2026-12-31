// mx1buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4008639281u,116204u},{4008642384u,118267u},{4008645199u,120330u},{4008648302u,122393u}}},
{"q02",{{4008585375u,15705576u},{4008587375u,15708288u},{4008638591u,15711056u},{4008636847u,15713640u}}},
{"q03",{{3889441269u,34877u},{4146414792u,60876u},{4147387291u,25723u},{109393518u,51878u}}},
{"q04",{{1253124527u,3882851104u},{1805733183u,115349055u},{2291295183u,428648082u},{2843969247u,951876177u}}},
{"q05",{{61793374u,23541u},{61808444u,26978u},{61823962u,31760u},{61839096u,35390u}}},
{"q06",{{1096908834u,13536591u},{1280323818u,7336442u},{1463769614u,9088901u},{1647184598u,2888752u}}},
{"q07",{{3347883u,50172818u},{1177394u,17151243u},{15800505u,240131460u},{13630016u,207109885u}}},
{"q08",{{4008675159u,292200u},{4008676159u,293303u},{4008677159u,290198u},{4008678159u,327829u}}},
{"q09",{{248081510u,539875u},{119086050u,550629u},{246087358u,561879u},{117083642u,572601u}}},
{"q10",{{10212251u,70951u},{9624455u,251418u},{9822943u,189233u},{9234891u,30692u}}},
{"q11",{{61593142u,255120u},{61603810u,246938u},{61614478u,246952u},{61625146u,246994u}}},
{"q12",{{4008453693u,408079u},{4008449173u,404974u},{4008559597u,410093u},{4008545829u,415436u}}},
{"q13",{{4008682107u,57060u},{4008688511u,58866u},{4008694915u,60640u},{4008701319u,62446u}}},
{"q14",{{4290769186u,14176u},{4290793256u,17045u},{4290817326u,19913u},{4290841396u,22782u}}},
{"q15",{{4286637877u,4294516696u},{4200997u,467753u},{4294905301u,4294464134u},{4290634181u,523223u}}},
{"q16",{{3150289121u,2241700003u},{3150366967u,1047557333u},{3150548305u,1983704197u},{3150626407u,2919308179u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct U32First { uint f; ushort m; uchar t; uchar u; };
struct U16First { ushort f; ushort m; uint t; };
struct U8First { uchar f; uchar m; ushort w; uint t; };
struct I32First { int f; short m; char t; char u; };
struct I16First { short f; char m; char n; int t; };
struct I8First { char f; char m; short w; int t; };
struct WideFirst { uint f; uint m; ushort w; uchar t; uchar u; };
struct NarrowFirst { ushort f; uchar m; uchar n; uint t; ushort w; ushort z; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U32First *p = (device U32First *)(s + 16u + c * 16u);
    *(device uchar *)p = a[10u + c];
    p->m = ushort(b[5u + c] ^ 0x1234u);
    p->t = a[30u + c];
    p->u = uchar(a[40u + c] + c * 17u);
    o[0] = p->f + uint(p->m) * 3u + b[2u];
    o[1] = (p->f >> 16) + uint(p->t) * 257u + uint(p->u) * 11u;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device WideFirst *p = (device WideFirst *)(s + 32u + c * 16u);
    *(device ushort *)p = ushort(b[7u + c] ^ 0x5a5au);
    p->m = b[9u + c] * 3u + 1u;
    p->w = ushort(uint(a[50u + c]) * 257u + c);
    p->t = a[60u + c];
    p->u = uchar(a[70u + c] ^ 0x3cu);
    o[0] = p->f ^ p->m;
    o[1] = (p->f >> 8) + uint(p->w) + uint(p->t) * 131u + uint(p->u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U32First *p = (device U32First *)(s + 48u + c * 16u);
    p->f = b[11u + c] * 2654435761u + uint(a[80u + c]);
    uint x = uint(*(device uchar *)p);
    p->m = ushort(b[13u + c] + x);
    p->t = uchar(x + a[90u + c]);
    p->u = uchar(x ^ a[100u + c]);
    o[0] = p->f + x * 1000003u + uint(p->m);
    o[1] = x * 257u + uint(p->t) * 17u + uint(p->u) + b[3u];
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device WideFirst *p = (device WideFirst *)(s + 64u + c * 16u);
    p->f = b[15u + c] * 2246822519u ^ 0x9e3779b9u;
    uint x = uint(*(device ushort *)p);
    p->m = b[17u + c] + x;
    p->w = ushort(x ^ b[19u + c]);
    p->t = uchar(x + a[110u + c]);
    p->u = uchar((x >> 8) + a[120u + c]);
    o[0] = p->f ^ p->m ^ x;
    o[1] = x * 65599u + uint(p->w) + uint(p->t) * 31u + uint(p->u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U16First *p = (device U16First *)(s + 16u + c * 16u);
    *(device uchar *)p = a[21u + c];
    p->m = ushort(b[21u + c] ^ 0x4321u);
    p->t = b[23u + c] * 7u + uint(a[130u + c]);
    o[0] = uint(p->f) * 1009u + uint(p->m) + p->t;
    o[1] = uint(p->f >> 8) + uint(p->m) * 3u + (p->t >> 4);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U16First *p = (device U16First *)(s + 32u + c * 16u);
    *(device uint *)p = b[25u + c] * 3266489917u ^ 0x85ebca6bu;
    p->m = ushort(b[27u + c] + uint(a[140u + c]) * 257u);
    p->t = b[29u + c] ^ uint(a[150u + c]);
    o[0] = uint(p->f) + uint(p->m) * 65537u + p->t;
    o[1] = uint(p->f) * 257u + uint(p->m) + (p->t >> 8);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U16First *p = (device U16First *)(s + 48u + c * 16u);
    p->f = ushort(b[31u + c] * 40503u + uint(a[160u + c]));
    uint x = uint(*(device uchar *)p);
    p->m = ushort(x * 257u + b[33u + c]);
    p->t = b[35u + c] + x * 1000003u;
    o[0] = uint(p->f) + x * 65599u + uint(p->m);
    o[1] = x + uint(p->m) * 3u + p->t;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device NarrowFirst *p = (device NarrowFirst *)(s + 64u + c * 16u);
    p->f = ushort(b[37u + c] ^ 0xbeefu);
    uint x = *(device uint *)p;
    p->m = a[170u + c];
    p->n = uchar(a[180u + c] + c * 29u);
    p->t = b[39u + c] + (x >> 16);
    p->w = ushort(x + b[41u + c]);
    p->z = ushort((x >> 8) ^ b[43u + c]);
    o[0] = x ^ p->t ^ uint(p->f);
    o[1] = uint(p->m) * 257u + uint(p->n) + uint(p->w) * 3u + uint(p->z) * 5u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U8First *p = (device U8First *)(s + 16u + c * 16u);
    *(device ushort *)p = ushort(b[45u + c] * 251u + uint(a[190u + c]));
    p->m = a[200u + c];
    p->w = ushort(b[47u + c] ^ 0x77aau);
    p->t = b[49u + c] * 11u + uint(p->f);
    o[0] = uint(p->f) * 1000003u + uint(p->m) * 257u + uint(p->w);
    o[1] = p->t + uint(p->f) + uint(p->w >> 8);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U8First *p = (device U8First *)(s + 32u + c * 16u);
    *(device uint *)p = b[51u + c] * 668265263u ^ 0xc2b2ae35u;
    p->m = uchar(a[210u + c] ^ 0x5au);
    p->w = ushort(b[53u + c] + uint(a[220u + c]) * 131u);
    p->t = b[55u + c] ^ uint(p->f) * 257u;
    o[0] = uint(p->f) + uint(p->m) * 65537u + uint(p->w);
    o[1] = p->t ^ uint(p->w) ^ uint(p->f) * 1009u;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U8First *p = (device U8First *)(s + 48u + c * 16u);
    p->f = a[15u + c];
    uint x = uint(*(device ushort *)p);
    p->m = uchar(x + a[25u + c]);
    p->w = ushort(x ^ b[8u + c]);
    p->t = b[10u + c] + x * 3u;
    o[0] = x * 1009u + uint(p->f) + uint(p->m) * 257u;
    o[1] = uint(p->w) + p->t + (x >> 8);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U8First *p = (device U8First *)(s + 64u + c * 16u);
    p->f = uchar(a[35u + c] + c * 41u);
    uint x = *(device uint *)p;
    p->m = a[45u + c];
    p->w = ushort((x >> 16) ^ b[12u + c]);
    p->t = b[14u + c] * 13u + uint(p->f);
    o[0] = x ^ p->t;
    o[1] = uint(p->f) * 257u + uint(p->m) + uint(p->w) * 7u;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device I32First *p = (device I32First *)(s + 16u + c * 16u);
    *(device uchar *)p = a[55u + c];
    p->m = short(int(a[65u + c] & 127u) * 257 - 9000);
    p->t = char(int(a[75u + c] & 63u) - 32);
    p->u = char(int(a[85u + c] & 31u) - 16);
    o[0] = uint(p->f) + uint(int(p->m)) * 3u + b[16u + c];
    o[1] = uint(int(p->t)) * 257u + uint(int(p->u)) + (uint(p->f) >> 16);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device I16First *p = (device I16First *)(s + 32u + c * 16u);
    *(device uchar *)p = a[95u + c];
    p->m = char(int(a[105u + c] & 63u) - 20);
    p->n = char(int(a[115u + c] & 31u) - 7);
    p->t = int(b[18u + c]) * 17 - 12345;
    o[0] = uint(int(p->f)) * 1009u + uint(int(p->m)) + uint(p->t);
    o[1] = uint(int(p->f)) + uint(int(p->n)) * 257u + uint(p->t >> 4);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device I8First *p = (device I8First *)(s + 48u + c * 16u);
    *(device ushort *)p = ushort(b[20u + c] * 131u + uint(a[125u + c]));
    p->m = char(int(a[135u + c] & 63u) - 31);
    p->w = short(int(b[22u + c] & 8191u) - 4000);
    p->t = int(b[24u + c]) * 19 - 777;
    o[0] = uint(int(p->f)) * 65599u + uint(int(p->m)) + uint(int(p->w));
    o[1] = uint(p->t) ^ uint(int(p->f)) ^ uint(int(p->w)) * 3u;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device U32First *arr = (device U32First *)(s + 16u + c * 32u);
    uint sum = 0u;
    uint acc = b[4u + c];
    for (uint i = 0u; i < 4u; i++) {
        if (((i + c) & 1u) == 0u) {
            *(device uchar *)&arr[i] = a[145u + c * 4u + i];
        } else {
            *(device ushort *)&arr[i] = ushort(b[26u + c * 4u + i] ^ 0x6b6bu);
        }
        arr[i].m = ushort(b[40u + c * 4u + i] + i * 257u);
        arr[i].t = a[165u + c * 4u + i];
        arr[i].u = uchar(a[185u + c * 4u + i] + i * 13u);
        sum += arr[i].f + uint(arr[i].m) * (i + 3u);
        acc = acc * 33u + (arr[i].f >> 8) + uint(arr[i].t) * 17u + uint(arr[i].u);
    }
    o[0] = sum + b[1u];
    o[1] = acc ^ sum;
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

// mw8buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{118017u,218018u},{139017u,239018u},{160017u,4018u},{181017u,25018u}}},
{"q02",{{2101u,2059u},{5776u,5814u},{12063u,12009u},{24529u,24439u}}},
{"q03",{{36124u,10742u},{31303u,5921u},{26226u,844u},{21149u,61303u}}},
{"q04",{{23000u,63181u},{67000u,187181u},{120000u,320181u},{560000u,249461u}}},
{"q05",{{21550u,19750u},{31350u,24650u},{15550u,16850u},{25350u,21650u}}},
{"q06",{{38766u,333766u},{40000u,335000u},{41234u,336234u},{60000u,355000u}}},
{"q07",{{74330u,56410u},{88174u,42606u},{102018u,28802u},{115862u,14998u}}},
{"q08",{{37348u,70117u},{33015u,65782u},{28682u,61451u},{24349u,57116u}}},
{"q09",{{23027051u,2939396u},{3748051u,9260396u},{10003515u,15515860u},{16324515u,21836860u}}},
{"q10",{{270017u,620117u},{2090017u,1700117u},{1350017u,220117u},{610017u,1300117u}}},
{"q11",{{11099u,211119u},{22111u,222131u},{33122u,233142u},{44133u,244153u}}},
{"q12",{{1022238u,1123538u},{1345550u,1446850u},{1668606u,1769906u},{1991918u,2093231u}}},
{"q13",{{21735u,83835u},{57735u,47835u},{68135u,37435u},{78535u,27035u}}},
{"q14",{{17405017u,4105017u},{3405017u,16405017u},{15005017u,3105017u},{1005017u,15405017u}}},
{"q15",{{108068u,160541u},{124068u,164541u},{140068u,168541u},{156068u,172541u}}},
{"q16",{{8014000u,5521777u},{14019900u,11527677u},{20023000u,17530777u},{26029000u,23536777u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct U8 { uchar v[8]; uint tag; };
struct U16 { uchar v[16]; uint tag; };
struct W8 { ushort v[8]; uint tag; };
struct W16 { ushort v[16]; uint tag; };
struct C8 { char v[8]; int tag; };
struct H12 { short v[12]; int tag; };
struct PairU { uchar v[6]; ushort w[6]; uint tag; };
struct InnerU { uchar v[8]; };
struct OuterU { uint head; InnerU inr; ushort tail; };
struct TwoU { uchar v[5]; uchar w[7]; uint tag; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    U8 x; x.tag = b[3];
    for (uint i = 0u; i < 8u; i++) x.v[i] = a[10u + i * 3u];
    U8 y = x;
    uint idx = c + 2u;
    y.v[idx] = uchar(uint(y.v[idx]) + 100u);
    y.tag = y.tag + 1u;
    o[0] = uint(x.v[idx]) * 1000u + x.tag;
    o[1] = uint(y.v[idx]) * 1000u + y.tag;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    U16 x = {{3, 17, 42, 90, 128, 200, 255, 64, 33, 77, 111, 150, 190, 220, 5, 99}, 1234u};
    U16 y = x;
    uint idx = 15u - c * 3u;
    y.v[idx] = uchar(uint(x.v[idx]) ^ 0x5Au);
    o[0] = uint(x.v[idx]) + uint(x.v[c]) * 256u + x.tag;
    o[1] = uint(y.v[idx]) + uint(y.v[c]) * 256u + y.tag;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    W8 x; x.tag = 77u;
    for (uint i = 0u; i < 8u; i++) x.v[i] = ushort(b[i * 5u + 1u] + uint(a[i * 11u]));
    W8 y; y = x;
    uint idx = 7u - c;
    y.v[idx] = ushort(uint(y.v[idx]) + 40000u);
    o[0] = uint(x.v[idx]) + x.tag;
    o[1] = uint(y.v[idx]) + y.tag * 3u;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    W16 x = {{1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000, 20000, 30000, 40000, 50000, 60000, 65535}, 9u};
    W16 y = x;
    uint idx = c * 4u + 1u;
    y.v[idx] = ushort(uint(y.v[idx]) * 3u + 7u);
    y.v[idx + 1u] = ushort(uint(y.v[idx + 1u]) + 111u);
    o[0] = uint(x.v[idx]) * 10u + uint(x.v[idx + 1u]);
    o[1] = uint(y.v[idx]) * 10u + uint(y.v[idx + 1u]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    C8 x; x.tag = -50;
    for (uint i = 0u; i < 8u; i++) x.v[i] = char(int(a[20u + i * 7u]) - 128);
    C8 y = x;
    uint idx = c * 2u;
    y.v[idx] = char(int(y.v[idx]) / 2 - 10);
    o[0] = uint(int(x.v[idx]) + 200) * 100u + uint(x.tag + 100);
    o[1] = uint(int(y.v[idx]) + 200) * 100u + uint(y.tag + 100);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    H12 x = {{-30000, -20000, -10000, -1234, -1, 0, 1, 1234, 10000, 20000, 30000, 32767}, -7};
    H12 y = x;
    uint idx = 3u + c * 2u;
    y.v[idx] = short(int(y.v[idx]) - 5000);
    o[0] = uint(int(x.v[idx]) + 40000);
    o[1] = uint(int(y.v[idx]) + 40000) + uint(y.tag + 10) * 100000u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar t[8] = {10, 30, 50, 70, 90, 110, 130, 150};
    U8 x; x.tag = b[0];
    for (uint i = 0u; i < 8u; i++) x.v[i] = uchar(uint(t[i]) + uint(a[i + 40u]));
    U8 y = x;
    uint idx = c + 4u;
    y.v[idx] = uchar(255u - uint(y.v[idx]));
    o[0] = uint(x.v[idx]) * 512u + uint(t[idx]);
    o[1] = uint(y.v[idx]) * 512u + uint(t[idx]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort t[8] = {1111, 2222, 3333, 4444, 5555, 6666, 7777, 8888};
    W8 x; x.tag = 5u;
    for (uint i = 0u; i < 8u; i++) x.v[i] = ushort(uint(t[i]) + b[i + 8u]);
    W8 y = x;
    uint idx = 6u - c;
    y.v[idx] = ushort(uint(y.v[idx]) ^ 0x8001u);
    o[0] = uint(x.v[idx]) + uint(t[idx]) * 2u;
    o[1] = uint(y.v[idx]) + uint(t[idx]) * 2u;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PairU x; x.tag = 31u;
    for (uint i = 0u; i < 6u; i++) { x.v[i] = a[60u + i * 9u]; x.w[i] = ushort(b[i * 7u + 2u] * 3u); }
    PairU y = x;
    uint idx = c + 1u;
    y.v[idx] = uchar(uint(y.v[idx]) + 55u);
    y.w[idx] = ushort(uint(y.w[idx]) + 12345u);
    o[0] = uint(x.v[idx]) * 100000u + uint(x.w[idx]);
    o[1] = uint(y.v[idx]) * 100000u + uint(y.w[idx]);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    OuterU x; x.head = b[10]; x.tail = ushort(4321u);
    for (uint i = 0u; i < 8u; i++) x.inr.v[i] = a[100u + i * 13u];
    OuterU y = x;
    uint idx = 2u * c + 1u;
    y.inr.v[idx] = uchar(uint(y.inr.v[idx]) * 2u + 9u);
    y.head = y.head + 100u;
    o[0] = uint(x.inr.v[idx]) * 10000u + x.head;
    o[1] = uint(y.inr.v[idx]) * 10000u + y.head;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TwoU x = {{11, 22, 33, 44, 55}, {66, 77, 88, 99, 111, 122, 133}, 8u};
    TwoU y = x;
    uint idx = c;
    y.v[idx] = uchar(uint(y.v[idx]) + 200u);
    y.w[idx + 3u] = uchar(uint(y.w[idx + 3u]) + 20u);
    o[0] = uint(x.v[idx]) * 1000u + uint(x.w[idx + 3u]);
    o[1] = uint(y.v[idx]) * 1000u + uint(y.w[idx + 3u]);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    U16 x; x.tag = 0u;
    for (uint i = 0u; i < 16u; i++) x.v[i] = uchar(uint(a[i * 15u + 5u]) + i * 7u);
    U16 y; y = x;
    uint idx = 12u - c * 2u;
    for (uint i = 0u; i < 4u; i++) y.v[idx - i] = uchar(uint(y.v[idx - i]) + 10u + i);
    o[0] = uint(x.v[idx]) * 10000u + uint(x.v[idx - 3u]) * 100u + uint(x.v[c]);
    o[1] = uint(y.v[idx]) * 10000u + uint(y.v[idx - 3u]) * 100u + uint(y.v[c]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    W16 x; x.tag = b[20];
    for (uint i = 0u; i < 16u; i++) x.v[i] = ushort(b[i * 3u] + uint(a[i * 6u + 2u]) * 100u);
    W16 y = x;
    uint idx = c * 5u;
    y.v[idx] = ushort(65535u - uint(y.v[idx]));
    x.v[idx] = ushort(uint(x.v[idx]) + 1u);
    o[0] = uint(x.v[idx]) + x.tag;
    o[1] = uint(y.v[idx]) + y.tag;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    U8 x = {{uchar(a[1]), uchar(a[21]), uchar(a[41]), uchar(a[61]), uchar(a[81]), uchar(a[101]), uchar(a[121]), uchar(a[141])}, b[5]};
    U8 y = x;
    uint idx = 3u - c;
    y.v[idx] = uchar(uint(y.v[idx]) + uint(a[200u + c]));
    o[0] = uint(x.v[idx]) * 100000u + x.tag;
    o[1] = uint(y.v[idx]) * 100000u + y.tag;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    W8 x = {{ushort(b[1]), ushort(b[9]), ushort(b[17]), ushort(b[25]), ushort(b[33]), ushort(b[41]), ushort(b[49]), ushort(b[57])}, 64u};
    W8 y; y = x;
    uint idx = c + 3u;
    y.v[idx] = ushort(uint(y.v[idx]) / 2u + 30000u);
    o[0] = uint(x.v[idx]) * 3u + uint(x.v[7u - idx]);
    o[1] = uint(y.v[idx]) * 3u + uint(y.v[7u - idx]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    char t[8] = {-100, -70, -40, -10, 20, 50, 80, 110};
    short u[8] = {-9000, -6000, -3000, -100, 100, 3000, 6000, 9000};
    C8 x; x.tag = 12;
    H12 z; z.tag = -3;
    for (uint i = 0u; i < 8u; i++) { x.v[i] = t[i]; z.v[i] = u[i]; }
    for (uint i = 8u; i < 12u; i++) z.v[i] = short(int(i) * 1000);
    C8 y = x;
    H12 w = z;
    uint idx = 1u + c * 2u;
    y.v[idx] = char(int(y.v[idx]) - 25);
    w.v[idx] = short(int(w.v[idx]) + 7777);
    o[0] = uint(int(x.v[idx]) + 150) * 100000u + uint(int(z.v[idx]) + 20000);
    o[1] = uint(int(y.v[idx]) + 150) * 100000u + uint(int(w.v[idx]) + 20000);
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

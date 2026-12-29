// mw1buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{616178631u,15458189u},{2055371407u,2248389u},{3494629975u,5947133u},{638921247u,9645877u}}},
{"q02",{{981227389u,56018559u},{3855938925u,18707271u},{183564637u,47714575u},{3032675405u,10403031u}}},
{"q03",{{990929786u,1849780645u},{3901395162u,433329485u},{184969018u,1027350005u},{3069833626u,3905865885u}}},
{"q04",{{995071598u,15206177u},{2443593502u,2011769u},{3898826190u,5725905u},{1059091582u,9440041u}}},
{"q05",{{990929786u,1849778933u},{3901395162u,433327773u},{184969018u,1027348293u},{3069833626u,3905864173u}}},
{"q06",{{263418298u,616143469u},{991034642u,1335773253u},{1718650986u,2055403037u},{2446267330u,2775032821u}}},
{"q07",{{2415193233u,791106u},{998741817u,29604642u},{1592827873u,58610690u},{176310921u,21298402u}}},
{"q08",{{2775036555u,7556488u},{1358585395u,14982760u},{1952605659u,5434696u},{536154499u,12860968u}}},
{"q09",{{621416595u,56043245u},{2776506543u,18724761u},{643339979u,47790405u},{513999847u,10406129u}}},
{"q10",{{630424578u,12189633u},{3539421970u,15918161u},{2080615458u,2738145u},{2704924466u,6400881u}}},
{"q11",{{1336424519u,10417449u},{4216378855u,24968761u},{516935815u,39454281u},{3396890151u,54005593u}}},
{"q12",{{1375505614u,11021183u},{4279260206u,1539911u},{543944078u,8901391u},{3454409454u,16328663u}}},
{"q13",{{1017861674u,31437578u},{2557123242u,46983498u},{4096384810u,62529418u},{1340613546u,11949514u}}},
{"q14",{{280484640u,3875861u},{3190950016u,11303133u},{1733353184u,1821861u},{2359388480u,9183341u}}},
{"q15",{{1341086200u,56019330u},{4215798736u,18707042u},{517824680u,47713090u},{3392537216u,10400802u}}},
{"q16",{{1024831684u,13139679u},{3862202148u,3662407u},{218870916u,11020143u},{3097024740u,1542615u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort2 v = *reinterpret_cast<device const ushort2 *>(a + 8u * c);
    ushort2 w = *reinterpret_cast<device const ushort2 *>(a + 32u + 8u * c);
    *reinterpret_cast<device packed_ushort2 *>(s + 2) = packed_ushort2(v.x, v.y);
    *reinterpret_cast<device packed_ushort2 *>(s + 6) = packed_ushort2(w.x, w.y);
    ushort2 m = *reinterpret_cast<device const ushort2 *>(s + 4);
    o[0] = uint(m.x) * 100003u + uint(m.y) + b[c];
    o[1] = uint(m.y) * 257u + uint(s[0]) * 17u + uint(s[1]) + uint(s[10]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort3 v = *reinterpret_cast<device const ushort3 *>(a + 16u * c);
    ushort3 w = *reinterpret_cast<device const ushort3 *>(a + 64u + 16u * c);
    *reinterpret_cast<device packed_ushort3 *>(s + 2) = packed_ushort3(v.x, v.y, v.z);
    *reinterpret_cast<device packed_ushort3 *>(s + 8) = packed_ushort3(w.x, w.y, w.z);
    packed_ushort3 m = *reinterpret_cast<device const packed_ushort3 *>(s + 6);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 101u + uint(m.z);
    o[1] = uint(m.z) * 1009u + uint(m.x) + uint(s[0]) + b[4u + c];
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 v = *reinterpret_cast<device const ushort4 *>(a + 16u * c);
    ushort4 w = *reinterpret_cast<device const ushort4 *>(a + 80u + 16u * c);
    *reinterpret_cast<device packed_ushort4 *>(s + 2) = packed_ushort4(v.x, v.y, v.z, v.w);
    *reinterpret_cast<device packed_ushort4 *>(s + 10) = packed_ushort4(w.x, w.y, w.z, w.w);
    packed_ushort4 m = *reinterpret_cast<device const packed_ushort4 *>(s + 6);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(m.w) * 100003u + uint(m.x) + uint(s[1]) * 31u + b[8u + c];
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    packed_ushort3 v = *reinterpret_cast<device const packed_ushort3 *>(a + 2u + 8u * c);
    packed_ushort3 w = *reinterpret_cast<device const packed_ushort3 *>(a + 66u + 8u * c);
    *reinterpret_cast<device packed_ushort3 *>(s + 6) = packed_ushort3(v.x, v.y, v.z);
    *reinterpret_cast<device packed_ushort3 *>(s + 12) = packed_ushort3(w.x, w.y, w.z);
    ushort4 m = *reinterpret_cast<device const ushort4 *>(s + 8);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(m.w) * 257u + uint(m.y) + uint(s[0]) + uint(s[18]) * 13u + b[c];
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short4 v = *reinterpret_cast<device const short4 *>(a + 16u * c);
    short4 w = *reinterpret_cast<device const short4 *>(a + 80u + 16u * c);
    *reinterpret_cast<device packed_short4 *>(s + 2) = packed_short4(v.x, v.y, v.z, v.w);
    *reinterpret_cast<device packed_short4 *>(s + 10) = packed_short4(w.x, w.y, w.z, w.w);
    packed_short4 m = *reinterpret_cast<device const packed_short4 *>(s + 6);
    o[0] = uint(ushort(m.x)) * 100003u + uint(ushort(m.y)) * 1009u + uint(ushort(m.z)) * 101u + uint(ushort(m.w));
    o[1] = uint(ushort(m.w)) * 100003u + uint(ushort(m.x)) + uint(s[0]) * 7u + b[12u + c];
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint at = 2u + 8u * c;
    ushort2 v = *reinterpret_cast<device const ushort2 *>(a + 4u * c);
    ushort2 w = *reinterpret_cast<device const ushort2 *>(a + 40u + 4u * c);
    *reinterpret_cast<device packed_ushort2 *>(s + at) = packed_ushort2(v.x, v.y);
    *reinterpret_cast<device packed_ushort2 *>(s + at + 4u) = packed_ushort2(w.x, w.y);
    packed_ushort4 m = *reinterpret_cast<device const packed_ushort4 *>(s + at);
    ushort2 n = *reinterpret_cast<device const ushort2 *>(s + at + 2u);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(n.x) * 100003u + uint(n.y) + uint(s[0]) + b[16u + c];
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort3 v = *reinterpret_cast<device const ushort3 *>(a + 8u + 16u * c);
    ushort3 w = *reinterpret_cast<device const ushort3 *>(a + 72u + 16u * c);
    *reinterpret_cast<device packed_ushort3 *>(s + 6) = packed_ushort3(v.x, v.y, v.z);
    *reinterpret_cast<device packed_ushort3 *>(s + 12) = packed_ushort3(w.x, w.y, w.z);
    packed_ushort2 m = *reinterpret_cast<device const packed_ushort2 *>(s + 10);
    o[0] = uint(m.x) * 100003u + uint(m.y) + b[20u + c];
    o[1] = uint(m.y) * 1009u + uint(s[5]) * 17u + uint(s[18]) + uint(v.x);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 v = *reinterpret_cast<device const ushort4 *>(a + 8u + 16u * c);
    ushort4 w = *reinterpret_cast<device const ushort4 *>(a + 88u + 16u * c);
    *reinterpret_cast<device packed_ushort4 *>(s + 6) = packed_ushort4(v.x, v.y, v.z, v.w);
    *reinterpret_cast<device packed_ushort4 *>(s + 14) = packed_ushort4(w.x, w.y, w.z, w.w);
    ushort2 m = *reinterpret_cast<device const ushort2 *>(s + 12);
    o[0] = uint(m.x) * 100003u + uint(m.y) + b[24u + c];
    o[1] = uint(m.y) * 257u + uint(s[0]) * 3u + uint(s[22]) + uint(v.w);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort2 v = *reinterpret_cast<device const ushort2 *>(a + 12u * c);
    ushort3 w = *reinterpret_cast<device const ushort3 *>(a + 64u + 16u * c);
    *reinterpret_cast<device packed_ushort2 *>(s + 2) = packed_ushort2(v.x, v.y);
    *reinterpret_cast<device packed_ushort3 *>(s + 6) = packed_ushort3(w.x, w.y, w.z);
    packed_ushort3 m = *reinterpret_cast<device const packed_ushort3 *>(s + 4);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 101u + uint(m.z);
    o[1] = uint(m.z) * 1009u + uint(m.x) + uint(s[12]) * 19u + b[28u + c];
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort3 v = *reinterpret_cast<device const ushort3 *>(a + 16u * c);
    ushort2 w = *reinterpret_cast<device const ushort2 *>(a + 96u + 8u * c);
    *reinterpret_cast<device packed_ushort3 *>(s + 2) = packed_ushort3(v.x, v.y, v.z);
    *reinterpret_cast<device packed_ushort2 *>(s + 8) = packed_ushort2(w.x, w.y);
    packed_ushort4 m = *reinterpret_cast<device const packed_ushort4 *>(s + 4);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(m.w) * 257u + uint(m.x) + uint(s[0]) + b[32u + c];
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short4 v = *reinterpret_cast<device const short4 *>(a + 16u * c);
    ushort2 w = *reinterpret_cast<device const ushort2 *>(a + 112u + 8u * c);
    *reinterpret_cast<device packed_short4 *>(s + 6) = packed_short4(v.x, v.y, v.z, v.w);
    *reinterpret_cast<device packed_ushort2 *>(s + 14) = packed_ushort2(w.x, w.y);
    packed_ushort3 m = *reinterpret_cast<device const packed_ushort3 *>(s + 12);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 101u + uint(m.z);
    o[1] = uint(m.z) * 1009u + uint(m.x) + uint(s[5]) * 11u + b[36u + c];
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 v = *reinterpret_cast<device const ushort4 *>(a + 16u * c);
    short4 w = *reinterpret_cast<device const short4 *>(a + 128u + 16u * c);
    *reinterpret_cast<device packed_ushort4 *>(s + 10) = packed_ushort4(v.x, v.y, v.z, v.w);
    *reinterpret_cast<device packed_short4 *>(s + 18) = packed_short4(w.x, w.y, w.z, w.w);
    ushort4 m = *reinterpret_cast<device const ushort4 *>(s + 16);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(m.w) * 257u + uint(m.x) + uint(s[9]) * 23u + b[40u + c];
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort2 v = *reinterpret_cast<device const ushort2 *>(a + 8u * c);
    ushort2 w = *reinterpret_cast<device const ushort2 *>(a + 48u + 8u * c);
    ushort2 p = ushort2(ushort(uint(v.x) + b[c]), ushort(uint(v.y) + b[4u + c]));
    ushort2 q = ushort2(ushort(uint(w.x) + b[8u + c]), ushort(uint(w.y) + b[12u + c]));
    *reinterpret_cast<device packed_ushort2 *>(s + 6) = packed_ushort2(p.x, p.y);
    *reinterpret_cast<device packed_ushort2 *>(s + 10) = packed_ushort2(q.x, q.y);
    ushort2 m = *reinterpret_cast<device const ushort2 *>(s + 8);
    o[0] = uint(m.x) * 100003u + uint(m.y);
    o[1] = uint(m.y) * 1009u + uint(m.x) + uint(s[0]) + uint(s[14]) * 29u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort3 v = *reinterpret_cast<device const ushort3 *>(a + 16u * c);
    ushort3 w = *reinterpret_cast<device const ushort3 *>(a + 80u + 16u * c);
    *reinterpret_cast<device packed_ushort3 *>(s + 2) = packed_ushort3(v.z, v.y, v.x);
    *reinterpret_cast<device packed_ushort3 *>(s + 8) = packed_ushort3(w.z, w.y, w.x);
    packed_ushort4 m = *reinterpret_cast<device const packed_ushort4 *>(s + 6);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(m.w) * 257u + uint(m.x) + uint(s[14]) + b[44u + c];
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 2u; i++) {
        ushort4 v = *reinterpret_cast<device const ushort4 *>(a + 16u * c + 64u * i);
        *reinterpret_cast<device packed_ushort4 *>(s + 2u + 8u * i) = packed_ushort4(v.x, v.y, v.z, v.w);
    }
    packed_ushort3 m = *reinterpret_cast<device const packed_ushort3 *>(s + 8);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 101u + uint(m.z) + b[48u + c];
    o[1] = uint(m.z) * 1009u + uint(m.x) + uint(s[0]) * 5u + uint(s[18]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint at = (c & 1u) == 0u ? 2u : 6u;
    ushort3 v = *reinterpret_cast<device const ushort3 *>(a + 16u * c);
    short4 w = *reinterpret_cast<device const short4 *>(a + 96u + 16u * c);
    *reinterpret_cast<device packed_ushort3 *>(s + at) = packed_ushort3(v.x, v.y, v.z);
    *reinterpret_cast<device packed_short4 *>(s + at + 6u) = packed_short4(w.x, w.y, w.z, w.w);
    packed_ushort4 m = *reinterpret_cast<device const packed_ushort4 *>(s + at + 4u);
    o[0] = uint(m.x) * 100003u + uint(m.y) * 1009u + uint(m.z) * 101u + uint(m.w);
    o[1] = uint(m.w) * 257u + uint(m.x) + at * 1000u + b[52u + c];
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

// txr2tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{17802780u,26273127u},{18872904u,26283128u},{19943028u,26293129u},{21013152u,26303130u}}},
{"q02",{{17562056u,42405840u},{25322832u,42415841u},{33083608u,42425842u},{42124512u,42435843u}}},
{"q03",{{6230823u,9611163u},{7450945u,9621164u},{8671067u,9631165u},{7330933u,9641166u}}},
{"q04",{{1050205u,2370537u},{2130313u,2380538u},{3210121u,2390539u},{1290229u,2400540u}}},
{"q05",{{11371537u,7201320u},{11541554u,7221322u},{11711571u,7241324u},{9321332u,7261326u}}},
{"q06",{{26283028u,34325032u},{27423142u,34335033u},{28563256u,34345034u},{29702570u,34355035u}}},
{"q07",{{17424142u,50445444u},{18504250u,50455445u},{19584358u,50465446u},{20664466u,50475447u}}},
{"q08",{{18241774u,42674567u},{19311881u,42684568u},{20381988u,42694569u},{21452095u,42704570u}}},
{"q09",{{17362136u,25524952u},{18432243u,25534953u},{19502350u,25544954u},{20571657u,25554955u}}},
{"q10",{{15762376u,40434043u},{17972597u,40444044u},{20182818u,40454045u},{18392639u,40464046u}}},
{"q11",{{10601093u,51355336u},{18671903u,51365337u},{26742713u,51375338u},{34813523u,51385339u}}},
{"q12",{{27003200u,12614461u},{35074207u,12624462u},{43144814u,12632063u},{51215821u,12642064u}}},
{"q13",{{34843696u,21492240u},{35913772u,21502243u},{36983848u,21512246u},{38053924u,21522249u}}},
{"q14",{{1430244u,10011411u},{5880790u,10021412u},{10331336u,10031413u},{14781478u,10041414u}}},
{"q15",{{1281028u,1460046u},{2811181u,1470047u},{1341034u,1480048u},{2871187u,1490049u}}},
{"q16",{{11564356u,28463846u},{19325132u,28473947u},{27085908u,28484048u},{37400540u,28494149u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Su { texture2d<uint> tex; uint x; uint y; uint k; };
struct Sf { texture2d<float> tex; uint x; uint y; uint k; };
struct Sa { texture2d_array<uint> tex; uint x; uint y; uint layer; uint k; };
struct Sw { texture2d<uint, access::read_write> tex; uint x; uint y; uint k; };
struct Sv { texture2d<uint> tex; uint2 p; uint k; };
struct Sr { texture2d<uint> tex; uint v[3]; uint k; };
struct Si { texture2d<uint> tex; int x; int y; int k; };
struct Inner { uint x; uint y; };
struct Sn { texture2d<uint> tex; Inner in; uint k; };
struct Sd { texture2d<uint> tex; texture2d<float> ftex; uint x; uint y; uint k; };
[[noinline]] uint pickU(Su s) { return s.tex.read(uint2(s.x & 7u, s.y & 7u)).x + s.k; }
[[noinline]] uint pickUr(thread Su &s) { return s.tex.read(uint2(s.x & 7u, s.y & 7u)).x + s.k; }
[[noinline]] uint pickF(Sf s) { float4 v = s.tex.read(uint2(s.x & 3u, s.y & 3u)); return uint(v.x) + uint(v.y) * 10u + uint(v.z) * 100u + s.k; }
[[noinline]] uint pickA(Sa s) { return s.tex.read(uint2(s.x & 3u, s.y & 3u), s.layer % 3u).x + s.k; }
[[noinline]] uint pickW(Sw s) { return s.tex.read(uint2(s.x & 7u, s.y & 7u)).x + s.k; }
[[noinline]] uint pickV(Sv s) { return s.tex.read(uint2(s.p.x & 7u, s.p.y & 7u)).x + s.k; }
[[noinline]] uint pickR(Sr s) { return s.tex.read(uint2(s.v[0] & 7u, s.v[1] & 7u)).x + s.v[2] + s.k; }
[[noinline]] uint pickI(Si s) { return s.tex.read(uint2(uint(s.x) & 7u, uint(s.y) & 7u)).x + uint(s.k); }
[[noinline]] uint pickN(Sn s) { return s.tex.read(uint2(s.in.x & 7u, s.in.y & 7u)).x + s.k; }
[[noinline]] uint pickD(Sd s) { return s.tex.read(uint2(s.x & 7u, s.y & 7u)).x + uint(s.ftex.read(uint2(s.x & 3u, s.y & 3u)).z) * 100u + s.k; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[10u + c]); Su p = { t0, c + 1u, 2u, av }; Su d = p; d.k += 1000u + c * 17u; Su arr[3] = { { t0, 1u, 1u, 10u }, { t0, 2u, 3u, 20u + c }, { t0, 4u, 5u, 30u } }; Su e = arr[1]; e.k += 500u; o[0] = pickU(p) * 10000u + pickU(d); o[1] = pickU(arr[1]) * 10000u + pickU(e);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = b[c + 4u] & 127u; Su p = { t0, 1u, c + 2u, av }; Su d = p; d.x += 3u; Su arr[3] = { { t0, 0u, 6u, 11u }, { t0, 3u, 3u, 22u }, { t0, 2u, 5u, 33u + c } }; Su e = arr[2]; e.y += 2u; o[0] = pickU(p) * 10000u + pickU(d); o[1] = pickU(arr[2]) * 10000u + pickU(e);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[30u + c * 3u]); Sf p = { t2, c, 1u, av }; Sf d = p; d.k += 200u; Sf arr[3] = { { t2, 1u, 2u, 40u + c }, { t2, 3u, 0u, 50u }, { t2, 2u, 3u, 60u } }; Sf e = arr[0]; e.x += 2u; o[0] = pickF(p) * 10000u + pickF(d); o[1] = pickF(arr[0]) * 10000u + pickF(e);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[50u + c]); Sa p = { t3, c & 3u, 2u, c % 3u, av }; Sa d = p; d.layer = (d.layer + 1u) % 3u; Sa arr[3] = { { t3, 0u, 1u, 0u, 10u }, { t3, 2u, 2u, 1u, 20u }, { t3, 3u, 1u, 2u, 30u + c } }; Sa e = arr[2]; e.k += 300u; o[0] = pickA(p) * 10000u + pickA(d); o[1] = pickA(arr[2]) * 10000u + pickA(e);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[70u + c]); Sw p = { t1, c + 1u, 2u, av }; Sw d = p; d.k += 400u; d.tex.write(uint4(900u + c * 10u, 0u, 0u, 0u), uint2(d.x, d.y)); Sw arr[3] = { { t1, 5u, 5u, 10u }, { t1, 6u, 1u, 20u + c }, { t1, 0u, 7u, 30u } }; Sw e = arr[1]; e.k += 600u; e.tex.write(uint4(700u + c, 0u, 0u, 0u), uint2(e.x, e.y)); o[0] = pickW(p) * 10000u + pickW(d); o[1] = pickW(arr[1]) * 10000u + pickW(e);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[90u + c * 2u]); Sv p = { t0, uint2(c + 1u, 3u), av }; Sv d = p; d.p.x += 4u; Sv arr[3] = { { t0, uint2(1u, 6u), 15u }, { t0, uint2(2u, 4u), 25u + c }, { t0, uint2(5u, 0u), 35u } }; Sv e = arr[1]; e.p.y += 2u; o[0] = pickV(p) * 10000u + pickV(d); o[1] = pickV(arr[1]) * 10000u + pickV(e);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[110u + c]); Sr p = { t0, { c + 1u, 2u, 30u + c }, av }; Sr d = p; d.v[1] += 3u; Sr arr[3] = { { t0, { 0u, 1u, 5u }, 10u }, { t0, { 3u, 4u, 6u }, 20u }, { t0, { 2u, 6u, 7u + c }, 30u } }; Sr e = arr[2]; e.v[2] += 400u; o[0] = pickR(p) * 10000u + pickR(d); o[1] = pickR(arr[2]) * 10000u + pickR(e);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int av = 100 + int(a[130u + c] & 63u); Si p = { t0, int(c) + 1, 2, av }; Si d = p; d.k -= 50; Si arr[3] = { { t0, 6, 1, 40 }, { t0, 2, 5, 60 + int(c) }, { t0, 4, 4, 80 } }; Si e = arr[1]; e.x += 3; o[0] = pickI(p) * 10000u + pickI(d); o[1] = pickI(arr[1]) * 10000u + pickI(e);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[150u + c]); Sn p = { t0, { c + 1u, 2u }, av }; Sn d = p; d.in.x += 4u; Sn arr[3] = { { t0, { 1u, 3u }, 45u + c }, { t0, { 5u, 5u }, 55u }, { t0, { 0u, 7u }, 65u } }; Sn e = arr[0]; e.in.y += 3u; o[0] = pickN(p) * 10000u + pickN(d); o[1] = pickN(arr[0]) * 10000u + pickN(e);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[170u + c * 3u]); Sd p = { t0, t2, c + 1u, 1u, av }; Sd d = p; d.k += 800u; Sd arr[3] = { { t0, t2, 0u, 2u, 12u }, { t0, t2, 4u, 6u, 24u }, { t0, t2, 2u, 3u, 36u + c } }; Sd e = arr[2]; e.x += 2u; o[0] = pickD(p) * 10000u + pickD(d); o[1] = pickD(arr[2]) * 10000u + pickD(e);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[190u + c]); Su p = { t0, 2u, c + 1u, av }; Su d = p; for (uint i = 0u; i < 3u; i++) { d.k += 10u + c + i; } Su arr[3] = { { t0, 7u, 0u, 14u }, { t0, 3u, 6u, 28u + c }, { t0, 1u, 4u, 42u } }; Su e = arr[1]; for (uint i = 0u; i < 2u; i++) { e.k += 100u + i; } o[0] = pickUr(p) * 10000u + pickUr(d); o[1] = pickU(arr[1]) * 10000u + pickU(e);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[210u + c]); Su p = { t0, 1u, c + 3u, av }; Su d = p; if ((c & 1u) != 0u) { d.k += 700u; } else { d.x += 5u; } Su arr[3] = { { t0, 2u, 2u, 18u }, { t0, 6u, 3u, 36u }, { t0, 4u, 1u, 54u + c } }; Su e = arr[2]; if (c < 2u) { e.y += 4u; } else { e.k += 800u; } o[0] = pickU(p) * 10000u + pickU(d); o[1] = pickU(arr[2]) * 10000u + pickU(e);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[230u + c]); Su p = { t0, c + 2u, 4u, av }; Su d = p; d.k = b[c + 10u] & 511u; Su arr[3] = { { t0, 0u, 0u, 21u }, { t0, 5u, 2u, 42u + c }, { t0, 3u, 7u, 63u } }; Su e = arr[1]; e.k = e.k * 3u + 7u; o[0] = pickU(p) * 10000u + pickU(d); o[1] = pickU(arr[1]) * 10000u + pickU(e);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[20u + c * 5u]); Sf p = { t2, 0u, c & 3u, av }; Sf d = p; d.x += c + 1u; Sf arr[3] = { { t2, 2u, 1u, 70u }, { t2, 1u, 2u, 80u + c }, { t2, 3u, 3u, 90u } }; Sf e = arr[1]; e.y += 1u; o[0] = pickF(p) * 10000u + pickF(d); o[1] = pickF(arr[1]) * 10000u + pickF(e);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = uint(a[40u + c * 7u]); Sa p = { t3, 1u, c & 3u, (c + 1u) % 3u, av }; Sa d = p; d.k += 900u; Sa arr[4] = { { t3, 0u, 0u, 0u, 5u }, { t3, 1u, 1u, 1u, 15u }, { t3, 2u, 2u, 2u, 25u }, { t3, 3u, 2u, 1u, 35u + c } }; Sa e = arr[3]; e.layer = (e.layer + 2u) % 3u; o[0] = pickA(p) * 10000u + pickA(d); o[1] = pickA(arr[3]) * 10000u + pickA(e);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint av = b[c + 20u] & 255u; Su p = { t0, 3u, c + 1u, av }; Su d = p; d.y += 4u; Su arr[4] = { { t0, 1u, 0u, 9u }, { t0, 2u, 1u, 19u }, { t0, 3u, 2u, 29u }, { t0, 4u, 3u, 39u + c } }; Su e = arr[3]; e.k += 1000u + c * 100u; o[0] = pickU(p) * 10000u + pickU(d); o[1] = pickU(arr[3]) * 10000u + pickU(e);
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    id<MTLTexture> t[4]; uint32_t px[64]; __fp16 hp[64];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatRGBA16Float : MTLPixelFormatR32Uint width:i < 2 ? 8 : 4 height:i < 2 ? 8 : 4 mipmapped:NO];
        if (i == 3) { D.textureType = MTLTextureType2DArray; D.arrayLength = 3; } D.usage = i == 1 ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 64; i++) px[i] = i * 100 + 7; [t[0] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t[2] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    for (int z = 0; z < 3; z++) { for (int i = 0; i < 16; i++) px[i] = z * 100 + i; [t[3] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 slice:z withBytes:px bytesPerRow:16 bytesPerImage:64]; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256); memset(px, 0, sizeof px); [t[1] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

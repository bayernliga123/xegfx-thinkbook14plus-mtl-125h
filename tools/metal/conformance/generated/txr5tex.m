// txr5tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{6299u,12834u},{8900u,14341u},{11501u,15848u},{14102u,17355u}}},
{"q02",{{8922u,19337u},{17459u,7274u},{17196u,10411u},{6533u,19948u}}},
{"q03",{{4787u,5395u},{7388u,7396u},{9989u,9397u},{12590u,11398u}}},
{"q04",{{4395u,7396u},{1550u,10002u},{1661u,12604u},{5816u,15210u}}},
{"q05",{{4195u,6382u},{4195u,15948u},{2861u,10050u},{2861u,13748u}}},
{"q06",{{20879u,15456u},{8376u,14330u},{16819u,17858u},{8642u,25206u}}},
{"q07",{{22622u,12820u},{13258u,21989u},{20694u,31158u},{4930u,8327u}}},
{"q08",{{5945u,6792u},{2878u,5325u},{5411u,9458u},{8744u,14391u}}},
{"q09",{{95086u,60676u},{59712u,10376u},{84990u,17676u},{58120u,24976u}}},
{"q10",{{15185u,7847u},{5445u,11588u},{11585u,10249u},{7847u,5588u}}},
{"q11",{{13955u,22558u},{9069u,14167u},{19629u,30668u},{10099u,14611u}}},
{"q12",{{22622u,9234u},{13460u,6167u},{18332u,6056u},{17470u,7189u}}},
{"q13",{{11373u,20915u},{15473u,31848u},{21973u,43581u},{9273u,48914u}}},
{"q14",{{27412u,21757u},{20851u,12595u},{33490u,16233u},{36529u,23071u}}},
{"q15",{{23180u,90485u},{19714u,80184u},{21312u,84003u},{8512u,27032u}}},
{"q16",{{19631u,53330u},{40010u,77207u},{60200u,60049u},{87646u,79120u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Inner { texture2d<uint> tex; uint x; uint y; uint k; };
struct Outer { Inner a; Inner b; uint k; };
__attribute__((noinline)) uint rd(thread const Inner &inn) { return inn.tex.read(uint2(inn.x & 7u, inn.y & 7u)).x + inn.k * 11u; }
__attribute__((noinline)) uint rdOuter(thread const Outer &ou) { return rd(ou.a) + rd(ou.b) * 3u + ou.k * 101u; }
__attribute__((noinline)) void bumpInner(thread Inner &inn, uint d) { inn.x = (inn.x + d) & 7u; inn.y = (inn.y + d * 2u) & 7u; inn.k += d * 3u; }
__attribute__((noinline)) void bumpOuter(thread Outer &ou, uint d) { bumpInner(ou.a, d); bumpInner(ou.b, d + 1u); ou.k += d * 5u; }
__attribute__((noinline)) Inner makeInner(texture2d<uint> t, uint x, uint y, uint k) { Inner inn = {t, x, y, k}; return inn; }
__attribute__((noinline)) Outer makeOuter(texture2d<uint> t, uint c) { Outer ou = {{t, c, 1u, 2u}, {t, 3u, c + 1u, 4u}, c + 5u}; return ou; }
__attribute__((noinline)) Inner pickInner(thread const Outer &ou, bool f) { return f ? ou.a : ou.b; }
__attribute__((noinline)) void mixRefs(thread Outer &ou, thread Inner &inn, uint d) { bumpInner(inn, d); ou.k += inn.k; bumpInner(ou.b, d + 2u); }
__attribute__((noinline)) void swapInners(thread Outer &ou) { Inner tmp = ou.a; ou.a = ou.b; ou.b = tmp; ou.k += 1u; }
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = {{t0, c, 2u, 3u}, {t0, 5u, c + 1u, 4u}, c + 6u}; o[0] = rdOuter(ou); o[1] = rd(ou.a) * 7u + rd(ou.b) + uint(a[c]); }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = {{t0, 1u, c, 2u}, {t0, c + 2u, 6u, 1u}, 3u}; bumpOuter(ou, c + 1u); o[0] = rdOuter(ou); bumpInner(ou.b, 2u); o[1] = rdOuter(ou) + b[c]; }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c); o[0] = rdOuter(ou); swapInners(ou); o[1] = rdOuter(ou) + rd(ou.a); }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c + 1u); Inner inn = pickInner(ou, (c & 1u) == 0u); bumpInner(inn, c + 2u); o[0] = rd(inn); o[1] = rdOuter(ou) + inn.k; }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = {{t0, 0u, c + 3u, 5u}, {t0, 7u, c, 2u}, c}; thread Inner *p = ((c & 1u) != 0u) ? &ou.b : &ou.a; bumpInner(*p, c + 1u); o[0] = rd(*p); o[1] = rdOuter(ou); }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer arr[2] = {{{t0, c, 0u, 1u}, {t0, 2u, 3u, c}, 4u}, {{t0, 6u, c + 1u, 2u}, {t0, c + 4u, 5u, 3u}, c + 7u}}; bumpOuter(arr[c & 1u], c + 1u); o[0] = rdOuter(arr[0]); o[1] = rdOuter(arr[1]); }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c); mixRefs(ou, ou.a, c + 1u); o[0] = rdOuter(ou); o[1] = rd(ou.a) * 5u + ou.k; }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = {{t0, c + 1u, 4u, 2u}, {t0, 3u, c, 6u}, 1u}; Inner cp = ou.b; bumpInner(cp, c + 3u); o[0] = rd(cp) + rd(ou.b); ou.a = cp; o[1] = rdOuter(ou); }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c + 2u); uint acc = 0u; for (uint i = 0u; i < 4u; i++) { bumpOuter(ou, ((i + c) & 3u) + 1u); acc += rdOuter(ou); } o[0] = acc; o[1] = rd(ou.a) + rd(ou.b) * 9u; }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer arr[2] = {makeOuter(t0, c), makeOuter(t0, c + 3u)}; bumpInner(arr[c & 1u].b, c + 2u); swapInners(arr[(c + 1u) & 1u]); o[0] = rdOuter(arr[0]); o[1] = rdOuter(arr[1]); }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, 1u); if ((c & 1u) != 0u) { ou.a = makeInner(t0, c + 4u, 2u, c + 8u); } else { ou.b = makeInner(t0, 1u, c + 5u, c + 3u); } ou.k += c * 4u; o[0] = rdOuter(ou); o[1] = rd(ou.a) * 2u + rd(ou.b) * 5u; }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c); Inner inn = pickInner(ou, c >= 2u); bumpInner(inn, 1u); ou.b = inn; bumpOuter(ou, c + 1u); o[0] = rdOuter(ou); o[1] = rd(inn) + rd(ou.b); }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = {{t0, c, c + 2u, 1u}, {t0, c + 5u, 1u, 7u}, c + 2u}; swapInners(ou); bumpInner(ou.a, c + 1u); swapInners(ou); o[0] = rdOuter(ou); o[1] = rd(ou.a) * 11u + rd(ou.b); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c + 1u); Outer cp = ou; bumpOuter(cp, c + 1u); o[0] = rdOuter(cp) + rdOuter(ou); ou = cp; bumpInner(ou.a, 1u); o[1] = rdOuter(ou); }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = {{t0, 2u, c + 1u, 4u}, {t0, c + 3u, 7u, 1u}, c + 9u}; bumpInner(((c & 2u) != 0u) ? ou.b : ou.a, c + 2u); o[0] = rdOuter(ou); o[1] = rd(ou.a) * 3u + rd(ou.b) * 13u; }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) { Outer ou = makeOuter(t0, c); uint acc = 0u; for (uint i = 0u; i < c + 2u; i++) { swapInners(ou); bumpInner(ou.a, i + 1u); acc += rdOuter(ou); } o[0] = acc; o[1] = rd(ou.a) + rd(ou.b) * 17u + ou.k; }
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

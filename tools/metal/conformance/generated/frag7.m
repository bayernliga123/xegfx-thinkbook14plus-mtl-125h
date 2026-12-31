// frag7: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{70u,80u},{71u,82u},{72u,84u},{73u,86u}}},
{"q02",{{110u,22u},{143u,66u},{176u,110u},{209u,154u}}},
{"q03",{{79u,60u},{89u,60u},{99u,60u},{109u,60u}}},
{"q04",{{10u,93u},{111u,222u},{30u,107u},{33u,44u}}},
{"q05",{{5u,17u},{15u,18u},{25u,19u},{35u,20u}}},
{"q06",{{3u,7u},{30u,70u},{300u,700u},{3000u,7000u}}},
{"q07",{{143u,240u},{150u,254u},{157u,268u},{164u,282u}}},
{"q08",{{15u,12u},{34u,31u},{37u,10u},{12u,33u}}},
{"q09",{{206u,501u},{207u,501u},{208u,501u},{209u,501u}}},
{"q10",{{42u,50u},{62u,75u},{44u,50u},{62u,85u}}},
{"q11",{{19u,90u},{30u,200u},{38u,240u},{47u,280u}}},
{"q12",{{54u,6u},{166u,10u},{278u,14u},{390u,18u}}},
{"q13",{{100u,109u},{103u,139u},{106u,169u},{109u,199u}}},
{"q14",{{1024u,100u},{1024u,101u},{1024u,102u},{1024u,103u}}},
{"q15",{{0u,0u},{0u,50u},{7u,150u},{10u,200u}}},
{"q16",{{200u,167u},{201u,174u},{202u,181u},{203u,188u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
struct TwoCol { uint2 first; uint2 second; };
struct Cfg { uint base; uint mul; };
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
constant ushort4 kTab[4] = { ushort4(1, 2, 3, 4), ushort4(10, 20, 30, 40), ushort4(100, 200, 300, 400), ushort4(1000, 2000, 3000, 4000) };
constant Cfg kCfg = { 100u, 3u };
static TwoCol make_two(uint seed) { TwoCol r; r.first = uint2(seed * 2u + 1u, seed + 10u); r.second = uint2(seed + 100u, seed * 3u); return r; }
static uint cfg_apply(constant Cfg &cfg, uint v) { return cfg.base + v * cfg.mul; }
fragment uint2 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint px = uint(round(in.pos.x * 4)) / 4u; uint py = uint(round(in.pos.y * 4)) / 4u; uint2 cols[4] = { uint2(10, 20), uint2(30, 40), uint2(50, 60), uint2(70, 80) }; uint2 col = cols[(px + py) & 3u]; return uint2(col.x + c, col.y + 2u * c); }
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { TwoCol tc = make_two(c + in.id); return uint2(tc.first.x + tc.second.x, tc.first.y + tc.second.y); }
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint nx = uint(round(in.n.x * 4)) / 4u; uint nz = uint(round(in.n.z * 4)) / 4u; uint wq = uint(round(in.w * 4)); uint accx = 0u; uint accy = 0u; for (uint i = 0u; i < 4u; i++) { uint weight = i + 1u; accx += weight * (nx + i + c); accy += weight * (nz + 2u * i); } return uint2(accx + wq, accy); }
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { if (c == 1u) { return uint2(111, 222); } if (c == 3u) { return uint2(33, 44); } return uint2(10u + c * 10u, 20u + uint(a[10u + c])); }
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint2 r; switch (c) { case 0u: r = uint2(5u, b[2] % 100u); break; case 1u: r = uint2(15u, b[3] % 100u + 1u); break; case 2u: r = uint2(25u, b[4] % 100u + 2u); break; default: r = uint2(35u, b[5] % 100u + 3u); break; } return r; }
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { ushort4 v = kTab[c]; return uint2(uint(v.x) + uint(v.y), uint(v.z) + uint(v.w)); }
fragment uint2 q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint packed = uint(a[20u + c]) | (uint(a[30u + c]) << 8u) | (uint(a[40u + c]) << 16u); return uint2(packed & 255u, ((packed >> 8u) & 255u) + ((packed >> 16u) & 255u)); }
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint tx = (c + 1u) & 3u; uint ty = (c * 2u + 1u) & 3u; float4 tex = t.read(uint2(tx, ty)); return uint2(uint(tex.x) * 10u + uint(tex.z), uint(tex.y) * 10u + b[tx] % 7u); }
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint tx = uint(round(in.uv.x * 4)) / 4u; uint ty = uint(round(in.uv.y * 4)) / 4u; float4 tex = t.read(uint2(tx % 4u, ty % 4u)); return uint2(tx * 100u + uint(tex.z) + c, ty * 100u + uint(tex.y)); }
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint2 x = uint2(40u + c, 50u); uint2 y = uint2(60u, 70u + c * 5u); thread uint2 *p = ((c & 1u) == 0u) ? &x : &y; (*p).x += 2u; return *p; }
fragment uint2 q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint v = c == 0u ? 10u : c == 1u ? 20u : c == 2u ? 30u : 40u; uint w = in.id > 20u ? (c == 3u ? 7u : 8u) : (c == 0u ? 9u : 10u); return uint2(v + w, v * w); }
fragment uint2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint s1 = 0u; uint s2 = 0u; for (uint i = 0u; i < 4u; i++) { s1 += uint(a[c * 4u + i]); s2 += b[c + i] / 1000u; } return uint2(s1, s2); }
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { return uint2(cfg_apply(kCfg, c), cfg_apply(kCfg, in.id)); }
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint px = uint(round(in.pos.x * 4)) / 4u; uint py = uint(round(in.pos.y * 4)) / 4u; uint mask = 1u << ((py * 8u + px) & 31u); return uint2(mask, ((mask >> 10u) & 1u) * 100u + c); }
fragment uint2 q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { int x = clamp(int(a[10u + c]) - 80, 0, 10); int y = clamp(int(c) * 100 - 50, 0, 200); return uint2(uint(x), uint(y)); }
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) { uint px = uint(round(in.pos.x * 4)) / 4u; if (px == 0u) { discard_fragment(); } return uint2(200u + c, uint(a[60u + c])); }
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], out = [d newBufferWithLength:4096 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG32Uint width:8 height:8 mipmapped:NO]; D.usage = MTLTextureUsageRenderTarget; D.storageMode = MTLStorageModePrivate;
    id<MTLTexture> rt = [d newTextureWithDescriptor:D]; D.pixelFormat = MTLPixelFormatDepth32Float; id<MTLTexture> z = [d newTextureWithDescriptor:D];
    D.pixelFormat = MTLPixelFormatRGBA16Float; D.width = D.height = 4; D.usage = MTLTextureUsageShaderRead; D.storageMode = MTLStorageModeShared; id<MTLTexture> t = [d newTextureWithDescriptor:D];
    __fp16 hp[64]; for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    MTLDepthStencilDescriptor *S = [MTLDepthStencilDescriptor new]; S.depthCompareFunction = MTLCompareFunctionLessEqual; S.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:S];
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        MTLRenderPipelineDescriptor *P = [MTLRenderPipelineDescriptor new]; P.vertexFunction = [l newFunctionWithName:@"vs"]; P.fragmentFunction = [l newFunctionWithName:@(T[k].n)];
        P.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint; P.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:P error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(out.contents, 0xff, 4096);
            MTLRenderPassDescriptor *R = [MTLRenderPassDescriptor renderPassDescriptor]; R.colorAttachments[0].texture = rt; R.colorAttachments[0].loadAction = MTLLoadActionClear; R.colorAttachments[0].clearColor = MTLClearColorMake(77, 88, 0, 0);
            R.colorAttachments[0].storeAction = MTLStoreActionStore; R.depthAttachment.texture = z; R.depthAttachment.loadAction = MTLLoadActionClear; R.depthAttachment.clearDepth = 1; R.depthAttachment.storeAction = MTLStoreActionDontCare;
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:R]; [x setRenderPipelineState:p]; [x setDepthStencilState:ds];
            [x setVertexBytes:&c length:4 atIndex:3]; [x setFragmentBuffer:a offset:0 atIndex:0]; [x setFragmentBuffer:b offset:0 atIndex:1]; [x setFragmentBytes:&c length:4 atIndex:3]; [x setFragmentTexture:t atIndex:0];
            [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [x endEncoding];
            id<MTLBlitCommandEncoder> y = [cb blitCommandEncoder]; [y copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(8,8,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048]; [y endEncoding];
            [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)((char *)out.contents + 256 * 5) + 2 * 2; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

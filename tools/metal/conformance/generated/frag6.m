// frag6: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{110u,225u},{120u,235u},{130u,245u},{140u,255u}}},
{"q02",{{30u,53u},{31u,54u},{32u,55u},{33u,56u}}},
{"q03",{{143u,213u},{150u,221u},{157u,229u},{164u,237u}}},
{"q04",{{96u,120u},{92u,121u},{88u,122u},{84u,123u}}},
{"q05",{{60u,204u},{80u,206u},{100u,208u},{120u,210u}}},
{"q06",{{4u,4u},{14u,5u},{24u,6u},{34u,7u}}},
{"q07",{{8u,8u},{9u,13u},{10u,18u},{11u,23u}}},
{"q08",{{30u,45u},{50u,68u},{70u,91u},{90u,114u}}},
{"q09",{{100u,130u},{111u,120u},{222u,210u},{233u,200u}}},
{"q10",{{38u,21u},{21u,38u},{27u,42u},{26u,21u}}},
{"q11",{{38u,97u},{45u,105u},{52u,113u},{59u,121u}}},
{"q12",{{10u,20u},{30u,41u},{50u,62u},{70u,83u}}},
{"q13",{{11u,23u},{12u,24u},{30u,42u},{40u,52u}}},
{"q14",{{113u,20u},{130u,31u},{154u,42u},{254u,43u}}},
{"q15",{{31u,10u},{31u,14u},{31u,18u},{31u,22u}}},
{"q16",{{124u,28u},{125u,108u},{126u,188u},{127u,268u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
struct FOut { uint2 col [[color(0)]]; };
struct Material { uint base; uint mul; uint add; };
constant Material kMaterials[4] = { {10u, 2u, 1u}, {20u, 3u, 2u}, {30u, 4u, 3u}, {40u, 5u, 4u} };
constant uint kBufA[4] = {100u, 110u, 120u, 130u};
constant uint kBufB[4] = {200u, 210u, 220u, 230u};
constant uint kMatBuf[16] = {1u, 2u, 3u, 1u, 2u, 1u, 1u, 3u, 1u, 4u, 2u, 2u, 3u, 2u, 1u, 1u};
static uint2 buildColour(thread const VOut &in, uint c) {
    return uint2(uint(round(in.uv.x * 4.0f)) * 3u + c,
                 uint(round(in.uv.y * 4.0f)) * 2u + uint(round(in.w * 4.0f)) + c);
}
static void maybeDiscard(uint c, float x) {
    if (c == 99u && x < 0.0f) discard_fragment();
}
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
fragment FOut q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    FOut o;
    o.col.x = 100u + uint(round(in.uv.x * 4.0f)) + c * 10u;
    o.col.y = 200u + uint(round(in.uv.y * 4.0f)) + in.id;
    return o;
}
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return buildColour(in, c);
}
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    maybeDiscard(c, in.uv.x);
    return uint2(uint(a[20u + c]), uint(a[30u + c]) + c);
}
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint sum = 0u;
    uint cnt = 0u;
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            if (x == c) continue;
            sum += uint(t.read(uint2(x, y)).z);
            cnt++;
        }
    }
    return uint2(sum, cnt * 10u + c);
}
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 cols[8] = {uint2(10u, 100u), uint2(20u, 101u), uint2(30u, 102u), uint2(40u, 103u),
                     uint2(50u, 104u), uint2(60u, 105u), uint2(70u, 106u), uint2(80u, 107u)};
    return cols[c] + cols[c + 4u];
}
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 dx = dfdx(in.uv);
    float2 dy = dfdy(in.uv);
    return uint2(uint(round(dx.x * 4.0f)) + c * 10u,
                 uint(round(dy.y * 4.0f)) + uint(round((dx.y + dy.x) * 4.0f)) + c);
}
fragment uint2 q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return uint2(uint(round(fwidth(in.uv.x) * 4.0f)) + uint(round(fwidth(in.uv.y) * 4.0f)) + c,
                 uint(round(fwidth(in.uv.x + in.uv.y) * 4.0f)) + c * 5u);
}
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Material m = kMaterials[c];
    return uint2(m.base + m.mul * uint(round(in.uv.x * 4.0f)),
                 m.add + m.mul * uint(round(in.uv.y * 4.0f)));
}
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    constant uint *p = (c < 2u) ? kBufA : kBufB;
    return uint2(p[c] + c, p[3u - c]);
}
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint k = c * 4u;
    float2x2 m = float2x2(float2(float(kMatBuf[k]), float(kMatBuf[k + 1u])),
               float2(float(kMatBuf[k + 2u]), float(kMatBuf[k + 3u])));
    float2 r = m * in.uv;
    return uint2(uint(round(r.x * 2.0f)), uint(round(r.y * 2.0f)));
}
fragment uint2 q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint packed = (uint(a[50u + c]) << 16u) | uint(a[5u + c]);
    return uint2(packed & 0xffffu, (packed >> 16u) + c);
}
fragment uint2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    switch (c) {
        case 0u:
            switch (in.id % 2u) {
                case 0u: return uint2(1u, 2u);
                default: return uint2(10u, 20u);
            }
        case 1u:
            switch (c + 1u) {
                case 2u: return uint2(30u, 41u);
                default: return uint2(3u, 4u);
            }
        case 2u:
            switch (in.id % 3u) {
                case 2u: return uint2(50u, 62u);
                default: return uint2(5u, 6u);
            }
        default:
            switch (uint(round(in.w * 4.0f))) {
                case 9u: return uint2(70u, 83u);
                default: return uint2(7u, 8u);
            }
    }
}
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint u = uint(round(in.uv.x * 4.0f));
    uint v = uint(round(in.uv.y * 4.0f));
    if (c == 0u) return uint2(u + 1u, v + 1u);
    if (c == 1u) return uint2(u + 2u, v + 2u);
    if (c >= 2u) return uint2(u + c * 10u, v + c * 10u);
    return uint2(0u, 0u);
}
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint i = 0u;
    uint sum = 0u;
    while (true) {
        if (i == c + 2u) { sum += 100u; break; }
        if (i == 4u) { sum += 200u; break; }
        sum += uint(a[i]);
        i++;
    }
    return uint2(sum, i * 10u + c);
}
fragment uint2 q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 v = float4(in.uv.x, in.uv.y, in.w, float(c));
    float4 w = v.yxwz;
    float4 u = w.zwxy;
    return uint2(uint(round(u.y * 4.0f)) + uint(round(u.z * 4.0f)),
                 uint(round(u.w * 4.0f)) + uint(round(u.x * 4.0f)));
}
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint u = uint(round(in.uv.x * 4.0f));
    uint v = uint(round(in.uv.y * 4.0f));
    uint x = ((u << 3u) ^ (v << 1u)) + c;
    uint y = ((in.id << 4u) | uint(round(in.w * 4.0f))) >> 1u;
    return uint2(x / 1u, y / 1u);
}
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

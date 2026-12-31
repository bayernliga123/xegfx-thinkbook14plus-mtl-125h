// frag1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1009u,22u},{1009u,22u},{1009u,22u},{1009u,22u}}},
{"q02",{{3017u,3u},{13017u,13u},{23017u,23u},{33017u,33u}}},
{"q03",{{17u,3u},{1017u,10u},{77u,88u},{3017u,24u}}},
{"q04",{{22u,17u},{22u,1017u},{22u,2017u},{22u,3017u}}},
{"q05",{{40u,4u},{40u,4u},{40u,4u},{40u,4u}}},
{"q06",{{8u,4u},{8u,4u},{8u,4u},{8u,4u}}},
{"q07",{{24u,0u},{24u,0u},{24u,0u},{24u,0u}}},
{"q08",{{102u,9u},{102u,9u},{102u,9u},{102u,9u}}},
{"q09",{{12u,9u},{12u,9u},{12u,9u},{12u,9u}}},
{"q10",{{608u,38u},{608u,38u},{608u,38u},{608u,38u}}},
{"q11",{{4017u,73u},{5017u,80u},{6017u,87u},{7017u,94u}}},
{"q12",{{9u,17u},{9u,1017u},{9u,2017u},{9u,3017u}}},
{"q13",{{6068u,3u},{91238u,13u},{276408u,23u},{561578u,33u}}},
{"q14",{{10u,3u},{22u,13u},{9u,23u},{32u,33u}}},
{"q15",{{10093u,8u},{10103u,8u},{10113u,8u},{10123u,8u}}},
{"q16",{{162u,4u},{162u,4u},{162u,4u},{162u,4u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
struct FOut { uint2 col [[color(0)]]; float dep [[depth(any)]]; };
constexpr sampler kNearest(coord::normalized, address::clamp_to_edge, filter::nearest);
constexpr sampler kLinear(coord::normalized, address::clamp_to_edge, filter::linear);
static uint helper_vout(VOut v) {
    return uint(round(v.uv.x * 4.0f)) * 1000u + uint(round(v.w * 4.0f)) * 10u + v.id;
}
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
fragment uint2 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return uint2(uint(round(in.uv.x * 4.0f)) * 100u + uint(round(in.w * 4.0f)), uint(round(in.uv.y * 4.0f)));
}
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return uint2(b[in.id], in.id);
}
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    if (c == 2u) discard_fragment();
    return uint2(b[c], uint(a[c]));
}
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    if (in.uv.x < 2.0f) discard_fragment();
    return uint2(uint(round(in.uv.y * 4.0f)), b[c]);
}
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 dx = dfdx(in.uv);
    float2 dy = dfdy(in.uv);
    return uint2(uint(round(dx.x * 4.0f)) * 10u + uint(round(dx.y * 4.0f)),
                 uint(round(dy.x * 4.0f)) * 10u + uint(round(dy.y * 4.0f)));
}
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return uint2(uint(round(fwidth(in.uv.x * 2.0f) * 4.0f)),
                 uint(round(fwidth(in.uv.y) * 4.0f)));
}
fragment uint2 q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float v = in.uv.x * in.uv.x;
    return uint2(uint(round(dfdx(v) * 4.0f)), uint(round(dfdy(v) * 4.0f)));
}
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 tex = t.read(uint2(in.pos.xy) / 2u);
    return uint2(uint(tex.x) * 100u + uint(tex.y), uint(tex.z));
}
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 tex = t.sample(kNearest, in.uv / 8.0f);
    return uint2(uint(tex.x) * 10u + uint(tex.y), uint(tex.z));
}
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 coord = float2(in.uv.x * 0.2f, (in.uv.y - 0.5f) / 8.0f);
    float4 tex = t.sample(kLinear, coord, level(0.0f));
    return uint2(uint(round(tex.x * 4.0f)) * 100u + uint(round(tex.y * 4.0f)),
                 uint(round(tex.z * 4.0f)));
}
fragment FOut q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    FOut r;
    r.col = uint2(b[c + 4u], uint(a[c + 10u]));
    r.dep = 0.25f;
    return r;
}
fragment FOut q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    FOut r;
    r.col = uint2(uint(round(in.w * 4.0f)), b[c]);
    r.dep = (in.pos.x < 2.0f) ? 2.0f : 0.5f;
    return r;
}
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint sum = 0u;
    for (uint k = 0u; k <= in.id; k++) sum += b[k];
    return uint2(sum, in.id);
}
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint v = 0u;
    switch (c) {
        case 0u: v = uint(round(in.uv.x * 4.0f)); break;
        case 1u: v = uint(round(in.uv.y * 4.0f)); break;
        case 2u: v = uint(round(in.w * 4.0f)); break;
        case 3u: v = uint(round(in.n.x * 4.0f)) + uint(round(in.n.z * 4.0f)); break;
        default: v = 0u; break;
    }
    return uint2(v, in.id);
}
fragment uint2 q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return uint2(helper_vout(in), uint(round(in.n.y * 4.0f)));
}
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float d0 = dot(in.n, in.n);
    float3 nn = normalize(in.n);
    return uint2(uint(round(d0 * 4.0f)), uint(round(dot(nn, nn) * 4.0f)));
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

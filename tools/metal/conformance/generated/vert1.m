// vert1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{10u,23u},{10u,23u},{10u,23u},{10u,23u}}},
{"q02",{{2017u,3017u},{13017u,14017u},{24017u,25017u},{35017u,36017u}}},
{"q03",{{17u,10017u},{1017u,11017u},{2017u,12017u},{3017u,13017u}}},
{"q04",{{15u,28u},{15u,28u},{15u,28u},{15u,28u}}},
{"q05",{{52u,94u},{52u,94u},{52u,94u},{52u,94u}}},
{"q06",{{17u,1017u},{17u,1017u},{17u,1017u},{17u,1017u}}},
{"q07",{{8u,21u},{19u,21u},{30u,21u},{41u,21u}}},
{"q08",{{80u,21u},{91u,21u},{102u,21u},{113u,21u}}},
{"q09",{{27u,251u},{27u,251u},{27u,251u},{27u,251u}}},
{"q10",{{17u,0u},{1034u,1u},{3051u,2u},{6068u,3u}}},
{"q11",{{21u,44u},{21u,44u},{21u,44u},{21u,44u}}},
{"q12",{{13u,26u},{13u,26u},{13u,26u},{13u,26u}}},
{"q13",{{110u,223u},{110u,223u},{110u,223u},{110u,223u}}},
{"q14",{{96u,544u},{96u,544u},{96u,544u},{96u,544u}}},
{"q15",{{57u,139u},{57u,139u},{57u,139u},{57u,139u}}},
{"q16",{{124u,166u},{124u,166u},{124u,166u},{124u,166u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }
constant float2 kPos[3] = { float2(0, 0), float2(2, 0), float2(0, 2) };
constexpr sampler kNearest(coord::normalized, address::clamp_to_edge, filter::nearest);
static VOut make_out(VIn in) {
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = in.col.xy + uint2(100, 200);
    o.f = in.p * 32;
    return o;
}
static void fill_out(thread VOut *o, float2 p) {
    (*o).pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1);
    (*o).r = uint2(60, 70);
    (*o).f = float2(64, 96);
}
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = in.col.xy;
    o.f = in.p * 32;
    return o;
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(b[in.inst], b[in.inst + 1]);
    o.f = float2(0, 0);
    return o;
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(b[i], b[i + 10]);
    o.f = float2(0, 0);
    return o;
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float2 p = kPos[v];
    o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1);
    o.r = uint2(v + 5, v + 6);
    o.f = p * 32;
    return o;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float4x4 m = float4x4(float4(2, 0, 0, 0), float4(0, -2, 0, 0), float4(0, 0, 1, 0), float4(-1, 1, 0.5, 1));
    o.pos = m * float4(in.p, 0, 1);
    o.r = uint2(20, 30);
    o.f = float2(32, 64);
    return o;
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float u = float(b[1] - b[0]) / 500.0f;
    float4x4 m = float4x4(float4(u, 0, 0, 0), float4(0, -u, 0, 0), float4(0, 0, 1, 0), float4(float(b[0]) - 18.0f, float(b[0]) - 16.0f, 0.5f, 1));
    o.pos = m * float4(in.p, 0, 1);
    o.r = uint2(b[0], b[1]);
    o.f = float2(0, 0);
    return o;
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float4 tex = t.read(uint2(c, 2));
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(uint(tex.x) * 10 + uint(tex.z), uint(tex.y) * 10 + uint(tex.w));
    o.f = float2(0, 0);
    return o;
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float4 tex = t.sample(kNearest, float2((float(c) + 0.5f) / 4.0f, 2.5f / 4.0f), level(0));
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(uint(tex.z) * 10 + uint(tex.x), uint(tex.y) * 10 + uint(tex.w));
    o.f = float2(0, 0);
    return o;
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(0, 0);
    o.f = float2(float((-in.s.x * 32) / 100), float(in.s.y * 32));
    return o;
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    uint sum = 0;
    for (uint k = 0; k <= c; k++) sum += b[k];
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(sum, c);
    o.f = float2(0, 0);
    return o;
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    switch (v) {
        case 0: o.r = uint2(11, 22); o.f = float2(0, 0); break;
        case 1: o.r = uint2(33, 44); o.f = float2(64, 0); break;
        default: o.r = uint2(55, 66); o.f = float2(0, 64); break;
    }
    return o;
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float2 ps[3] = { float2(0, 0), float2(2, 0), float2(0, 2) };
    float2 p = ps[v];
    o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1);
    o.r = uint2(3, 4);
    o.f = p * 32;
    return o;
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return make_out(in);
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    uint w = uint(a[0]) | (uint(a[1]) << 8) | (uint(a[2]) << 16) | (uint(a[3]) << 24);
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(0, 0);
    o.f = float2(float(w & 255u) * 32, float((w >> 16) & 255u) * 32);
    return o;
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    float4x4 mA = float4x4(float4(-4, 0, 0, 0), float4(0, 4, 0, 0), float4(0, 0, 1, 0), float4(-4, 4, 2, 1));
    float4x4 mB = float4x4(float4(4, 0, 0, 0), float4(0, -4, 0, 0), float4(0, 0, 1, 0), float4(0, 0, 0, 1));
    float4x4 m = 0.25f * mA + 0.75f * mB;
    o.pos = m * float4(in.p, 0, 1);
    o.r = uint2(25, 75);
    o.f = float2(32, 64);
    return o;
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    fill_out(&o, in.p);
    return o;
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
    MTLVertexDescriptor *V = [MTLVertexDescriptor vertexDescriptor]; MTLVertexFormat vf[] = {MTLVertexFormatFloat2, MTLVertexFormatUChar4, MTLVertexFormatShort2, MTLVertexFormatUInt}; int vo[] = {0, 8, 12, 0};
    for (int i = 0; i < 4; i++) { V.attributes[i].format = vf[i]; V.attributes[i].offset = vo[i]; V.attributes[i].bufferIndex = i == 3 ? 5 : 4; }
    V.layouts[4].stride = 16; V.layouts[5].stride = 4; V.layouts[5].stepFunction = MTLVertexStepFunctionPerInstance;
    struct { float p[2]; uint8_t c[4]; int16_t s[2]; } vb[3]; for (int i = 0; i < 3; i++) { vb[i].p[0] = (i << 1) & 2; vb[i].p[1] = i & 2; for (int j = 0; j < 4; j++) vb[i].c[j] = i * 10 + j; vb[i].s[0] = -100 * i; vb[i].s[1] = i + 7; }
    uint32_t ib[8]; for (int i = 0; i < 8; i++) ib[i] = i * 11 + 2;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        MTLRenderPipelineDescriptor *P = [MTLRenderPipelineDescriptor new]; P.vertexFunction = [l newFunctionWithName:@(T[k].n)]; P.fragmentFunction = [l newFunctionWithName:@"fs"]; P.vertexDescriptor = V;
        P.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint; P.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:P error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(out.contents, 0xff, 4096);
            MTLRenderPassDescriptor *R = [MTLRenderPassDescriptor renderPassDescriptor]; R.colorAttachments[0].texture = rt; R.colorAttachments[0].loadAction = MTLLoadActionClear; R.colorAttachments[0].clearColor = MTLClearColorMake(77, 88, 0, 0);
            R.colorAttachments[0].storeAction = MTLStoreActionStore; R.depthAttachment.texture = z; R.depthAttachment.loadAction = MTLLoadActionClear; R.depthAttachment.clearDepth = 1; R.depthAttachment.storeAction = MTLStoreActionDontCare;
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:R]; [x setRenderPipelineState:p]; [x setDepthStencilState:ds];
            [x setVertexBytes:&c length:4 atIndex:3]; [x setVertexBuffer:a offset:0 atIndex:0]; [x setVertexBuffer:b offset:0 atIndex:1]; [x setVertexTexture:t atIndex:0]; [x setVertexBytes:vb length:sizeof vb atIndex:4]; [x setVertexBytes:ib length:sizeof ib atIndex:5]; [x setFragmentBuffer:a offset:0 atIndex:0]; [x setFragmentBuffer:b offset:0 atIndex:1]; [x setFragmentBytes:&c length:4 atIndex:3]; [x setFragmentTexture:t atIndex:0];
            [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:c]; [x endEncoding];
            id<MTLBlitCommandEncoder> y = [cb blitCommandEncoder]; [y copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(8,8,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048]; [y endEncoding];
            [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)((char *)out.contents + 256 * 5) + 2 * 2; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

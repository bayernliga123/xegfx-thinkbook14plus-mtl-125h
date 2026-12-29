// vert4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{30u,137u},{31u,137u},{32u,137u},{33u,137u}}},
{"q02",{{2017u,5017u},{3017u,6017u},{4017u,7017u},{5017u,8017u}}},
{"q03",{{266u,241u},{98u,73u},{122u,97u},{210u,185u}}},
{"q04",{{3019u,17u},{3130u,94u},{3241u,171u},{3352u,248u}}},
{"q05",{{80u,90u},{90u,70u},{100u,50u},{110u,30u}}},
{"q06",{{81u,245u},{81u,252u},{81u,259u},{81u,266u}}},
{"q07",{{110u,254u},{130u,239u},{107u,274u},{150u,294u}}},
{"q08",{{14u,10u},{17u,11u},{20u,12u},{23u,13u}}},
{"q09",{{127u,55u},{128u,56u},{129u,57u},{130u,58u}}},
{"q10",{{85u,50u},{123u,60u},{168u,70u},{220u,80u}}},
{"q11",{{10u,32u},{11u,32u},{12u,32u},{13u,32u}}},
{"q12",{{32u,68u},{33u,69u},{66u,102u},{67u,103u}}},
{"q13",{{227u,4u},{33u,5u},{96u,5u},{158u,5u}}},
{"q14",{{11u,31u},{18u,38u},{25u,45u},{32u,52u}}},
{"q15",{{55u,81u},{56u,81u},{57u,81u},{58u,81u}}},
{"q16",{{327871u,196u},{786630u,210u},{1245389u,224u},{1704148u,238u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }
static void fill_out(thread VOut &out, float2 p, uint2 r, float2 f) {
    out.pos = float4(p.x * 2.0f - 1.0f, 1.0f - p.y * 2.0f, 0.5f, 1.0f);
    out.r = r;
    out.f = f;
}
constant int2 kCorners[4] = {int2(10, 20), int2(30, 5), int2(7, 40), int2(50, 60)};
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float scale = 2.0f * float(a[v + 4] - a[v + 3]) / float(a[v + 2] - a[v + 1]);
    VOut out;
    out.pos = float4(in.p.x * scale - 1.0f, 1.0f - in.p.y * scale, 0.5f, 1.0f);
    out.r = uint2(uint(a[v * 4]) + c, uint(a[10 + v]));
    out.f = float2(32.0f * float(v), 64.0f);
    return out;
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint packed = b[2 + c] | (b[5 + c] << 16);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(packed & 0xffffu, (packed >> 16) & 0xffffu);
    out.f = float2(0.0f);
    return out;
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint idx = b[10 + c] % 64u;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(a[idx]), uint(a[idx + 1]));
    out.f = float2(32.0f, 0.0f);
    return out;
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint base = b[3];
    uint offset = i * 100u + in.inst;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(base + offset, uint(a[in.inst]));
    out.f = float2(0.0f);
    return out;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2x2 m = float2x2(float2(2.0f + float(c), 1.0f), float2(3.0f, 4.0f - float(c)));
    float2 res = m * float2(10.0f, 20.0f);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(res);
    out.f = float2(0.0f);
    return out;
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut out;
    fill_out(out, in.p, uint2(b[7 + c] % 1000u, uint(a[30 + c])), float2(64.0f, 32.0f));
    return out;
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int2 off = kCorners[(v + c) & 3u];
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(int2(100, 200) + off + in.s);
    out.f = float2(0.0f, 32.0f * float(v));
    return out;
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 bone0 = float2(12.0f + 4.0f * float(c), 8.0f);
    float2 bone1 = float2(20.0f, 16.0f + 4.0f * float(c));
    float2 skinned = 0.75f * bone0 + 0.25f * bone1;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(skinned);
    out.f = float2(0.0f);
    return out;
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint val = 0u;
    switch (v) {
        case 0u: val = 100u + c; break;
        case 1u: val = 200u; break;
        default: val = 300u; break;
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(val, in.col[1] + c);
    out.f = float2(32.0f * float(v), 64.0f * float(v));
    return out;
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint n = 5u + c;
    uint sum = 0u;
    for (uint k = 0u; k < n; k++) {
        sum += uint(a[k]);
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(sum, n * 10u);
    out.f = float2(0.0f);
    return out;
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 pts[3] = {float2(0.0f, 0.0f), float2(2.0f, 0.0f), float2(0.0f, 2.0f)};
    float2 p = pts[v];
    VOut out;
    out.pos = float4(p.x * 2.0f - 1.0f, 1.0f - p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(p * 32.0f) + uint2(c, 10u);
    out.f = p * 32.0f;
    return out;
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const uint *table = (c < 2u) ? b : b + 32;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(table[c] / 1000u, table[4 + c] / 1000u);
    out.f = float2(32.0f, 64.0f);
    return out;
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint packed = b[20 + c];
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(extract_bits(packed, 4, 8), extract_bits(packed, 12, 8));
    out.f = float2(0.0f);
    return out;
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int nx = int(char(a[60 + c]));
    int ny = int(char(a[70 + c]));
    float2 n = float2(float(nx), float(ny)) * (1.0f / 128.0f);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(n * 128.0f + float2(100.0f, 50.0f));
    out.f = float2(0.0f);
    return out;
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 corner = uint2(v & 1u, (v >> 1) & 1u);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(50u, 70u) + corner * 100u + uint2(c, 0u);
    out.f = float2(corner) * 32.0f;
    return out;
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint lo = uint(a[100 + c]);
    uint hi = uint(a[110 + c]);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2((hi << 16) | lo, lo + hi);
    out.f = float2(0.0f);
    return out;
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

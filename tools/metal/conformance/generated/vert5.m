// vert5: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1034u,4022u},{5035u,6029u},{9036u,8036u},{13037u,10043u}}},
{"q02",{{3211u,12u},{3213u,23u},{3215u,34u},{3217u,45u}}},
{"q03",{{174u,18u},{454u,23u},{734u,28u},{1014u,33u}}},
{"q04",{{74u,38u},{103u,40u},{90u,20u},{119u,22u}}},
{"q05",{{139u,17u},{146u,18u},{324u,26u},{331u,27u}}},
{"q06",{{13u,11u},{38u,26u},{63u,41u},{88u,56u}}},
{"q07",{{570u,318u},{591u,347u},{612u,376u},{633u,405u}}},
{"q08",{{1812u,1742u},{2092u,2022u},{2372u,2302u},{348u,1046u}}},
{"q09",{{12u,16u},{28u,35u},{28u,38u},{44u,57u}}},
{"q10",{{29u,97u},{612u,873u},{73u,153u},{662u,937u}}},
{"q11",{{223u,65u},{671u,209u},{1119u,353u},{1567u,497u}}},
{"q12",{{323u,248u},{891u,262u},{179u,277u},{645u,291u}}},
{"q13",{{198u,214u},{225u,29u},{132u,36u},{151u,491u}}},
{"q14",{{10u,81u},{29u,93u},{48u,110u},{67u,127u}}},
{"q15",{{42u,14u},{51u,17u},{60u,20u},{69u,23u}}},
{"q16",{{11u,262u},{38u,300u},{65u,338u},{92u,376u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }
struct Item { uint x; uint y; };
struct Bone { float2 offset; uint weight; };
struct Inner { uint2 r; float2 f; };
struct Outer { Inner inner; uint tag; };
static VOut make_out(float2 p, uint2 r, float2 f) {
    VOut o;
    o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1);
    o.r = r;
    o.f = f;
    return o;
}
static uint combine(uint x, uint y, uint z) { return x * 3u + y * 5u + z; }
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const Item *items = reinterpret_cast<device const Item *>(b);
    uint2 r = uint2(items[c].x + items[c].y, items[c + 2u].x + uint(a[c]));
    return make_out(in.p, r, float2(float(c), 2.0f));
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 r = uint2(in.col.x + in.col.y * 10u + in.col.z * 100u + in.col.w * 1000u + c, uint(in.s.y) + in.inst);
    return make_out(in.p, r, float2(float(c + 1u), 3.0f));
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Bone bones[4];
    for (uint k = 0u; k < 4u; k++) {
        bones[k].offset = float2(float(k), float(k * 2u));
        bones[k].weight = uint(a[c * 4u + k]);
    }
    uint2 r = uint2(0u, 0u);
    for (uint k = 0u; k < 4u; k++) {
        r.x += bones[k].weight * (k + 1u);
        r.y += uint(bones[k].offset.x + bones[k].offset.y) + c;
    }
    return make_out(in.p, r, float2(4.0f, float(c)));
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 corners[4] = { float2(0.0f, 0.0f), float2(2.0f, 0.0f), float2(0.0f, 2.0f), float2(2.0f, 2.0f) };
    VOut o;
    o.pos = float4(in.p.x * 2 - 1, 1 - in.p.y * 2, 0.5, 1);
    o.r = uint2(uint(corners[c].x * 10.0f + corners[c].y) + uint(a[10u + c]),
                uint(corners[(c + 2u) & 3u].x + corners[(c + 2u) & 3u].y * 10.0f) + (b[c] % 100u));
    o.f = corners[c] + float2(1.0f, 1.0f);
    return o;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    if (c < 2u) {
        return make_out(in.p, uint2(uint(a[5u + c]) + 100u, b[c] % 1000u), float2(1.0f, float(c)));
    }
    return make_out(in.p, uint2(uint(a[15u + c]) + 200u, (b[c] % 1000u) + 7u), float2(2.0f, float(c)));
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 r;
    switch (i) {
        case 0u: r = uint2(uint(a[0]) + 10u, uint(a[1])); break;
        case 1u: r = uint2(uint(a[2]) + 20u, uint(a[3]) + 1u); break;
        case 2u: r = uint2(uint(a[4]) + 30u, uint(a[5]) + 2u); break;
        default: r = uint2(uint(a[6]) + 40u, uint(a[7]) + 3u); break;
    }
    return make_out(in.p, r, float2(float(i), 1.0f));
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint packed = uint(a[20u + c]) | (uint(a[30u + c]) << 8u) | (uint(a[40u + c]) << 16u) | (uint(a[50u + c]) << 24u);
    uint2 r = uint2((packed & 255u) + ((packed >> 8u) & 255u) * 2u,
                    ((packed >> 16u) & 255u) + ((packed >> 24u) & 255u) * 3u);
    return make_out(in.p, r, float2(1.0f, float(c)));
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uchar4 q = uchar4(a[60u + c * 4u], a[61u + c * 4u], a[62u + c * 4u], a[63u + c * 4u]);
    uint2 r = uint2(uint(q.x) + uint(q.y) * 2u + uint(q.z) * 3u + uint(q.w) * 4u,
                    uint(q.w) + uint(q.z) * 2u + uint(q.y) * 3u + uint(q.x) * 4u);
    return make_out(in.p, r, float2(2.0f, 2.0f));
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2x2 mats[2] = { float2x2(float2(1.0f, 2.0f), float2(3.0f, 4.0f)),
                         float2x2(float2(5.0f, 6.0f), float2(7.0f, 8.0f)) };
    float2 vec = mats[c & 1u] * float2(float(c + 1u), 2.0f) + mats[1u - (c & 1u)] * float2(1.0f, float(c));
    return make_out(in.p, uint2(uint(vec.x), uint(vec.y)), float2(0.0f, float(c)));
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uchar s[8];
    uchar a_copy[8];
    for (uint k = 0u; k < 8u; k++) {
        s[k] = uchar(uint(a[100u + k]) + c);
        a_copy[k] = a[110u + k];
    }
    thread uchar *p = ((c & 1u) != 0u) ? s : a_copy;
    uint2 r = uint2(uint(p[c]) + uint(p[c + 1u]) * 2u, uint(p[c + 2u]) + uint(p[c + 3u]) * 3u);
    return make_out(in.p, r, float2(float(c), 0.0f));
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint sum = 0u;
    uint weighted = 0u;
    for (uint k = 0u; k < 8u; k++) {
        sum += uint(a[c * 8u + k]);
        weighted += (b[c * 4u + (k & 3u)] / 1000u) * (k + 1u);
    }
    return make_out(in.p, uint2(sum, weighted), float2(3.0f, 1.0f));
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint word = uint(a[70u + c]) | (uint(a[80u + c]) << 8u) | (uint(a[90u + c]) << 16u);
    uint lo = extract_bits(word, 0u, 5u);
    uint mid = extract_bits(word, 5u, 7u);
    uint hi = extract_bits(word, 12u, 4u);
    uint rest = extract_bits(word, 16u, 8u);
    return make_out(in.p, uint2(lo + mid * 10u, hi + rest * 2u), float2(float(c), 3.0f));
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 r = uint2(uint(a[10u + c]) ^ uint(a[20u + c]) ^ (c * 37u) ^ (v << 8u) ^ in.col.w,
                    ((b[c] ^ b[c + 4u]) % 1000u) ^ uint(a[30u + c]));
    return make_out(in.p, r, float2(1.0f, 1.0f));
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint x = c == 0u ? uint(a[1]) : c == 1u ? uint(a[2]) + 10u : c == 2u ? uint(a[3]) + 20u : uint(a[4]) + 30u;
    uint y = c < 1u ? uint(a[11]) : c < 2u ? uint(a[12]) + 5u : c < 3u ? uint(a[13]) + 15u : uint(a[14]) + 25u;
    return make_out(in.p, uint2(x, y), float2(float(c * 2u), 1.0f));
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Outer outer;
    outer.inner.r = uint2(uint(a[40u + c]) + 10u, b[c + 2u] / 1000u);
    outer.inner.f = float2(float(c), 2.0f);
    outer.tag = c + 5u;
    Outer copy = outer;
    copy.inner.r.x += copy.tag;
    copy.inner.r.y += copy.tag * 2u;
    return make_out(in.p, copy.inner.r, copy.inner.f);
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint x = combine(uint(a[c]), b[c] / 1000u, c);
    uint y = combine(uint(a[c + 10u]), uint(t.read(uint2(c, 2u)).z), in.inst);
    return make_out(in.p, uint2(x, y), float2(2.0f, float(c + 1u)));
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

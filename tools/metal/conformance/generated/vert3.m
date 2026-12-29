// vert3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{15u,22u},{19u,33u},{23u,44u},{27u,55u}}},
{"q02",{{17u,50u},{29u,50u},{41u,50u},{53u,50u}}},
{"q03",{{5u,11u},{37u,11u},{5u,59u},{37u,59u}}},
{"q04",{{5u,19u},{21u,19u},{37u,19u},{53u,19u}}},
{"q05",{{403u,28u},{410u,28u},{417u,28u},{424u,28u}}},
{"q06",{{69u,59u},{85u,53u},{59u,72u},{43u,48u}}},
{"q07",{{136u,233u},{264u,237u},{392u,241u},{520u,245u}}},
{"q08",{{259u,85u},{275u,85u},{291u,85u},{307u,85u}}},
{"q09",{{37u,58u},{121u,142u},{205u,226u},{289u,310u}}},
{"q10",{{51u,76u},{59u,76u},{67u,76u},{75u,76u}}},
{"q11",{{129u,237u},{150u,237u},{171u,237u},{192u,237u}}},
{"q12",{{25u,51u},{30u,26u},{42u,22u},{182u,170u}}},
{"q13",{{71u,14u},{83u,28u},{95u,42u},{107u,56u}}},
{"q14",{{74u,546u},{148u,377u},{131u,428u},{187u,359u}}},
{"q15",{{96u,51u},{120u,55u},{144u,59u},{168u,63u}}},
{"q16",{{66u,2u},{37u,37u},{8u,72u},{107u,75u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }
struct SoA { float xs[4]; float ys[4]; uint ids[4]; };
float2 soaPoint(thread const SoA &s, uint idx) { return float2(s.xs[idx], s.ys[idx]); }
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4x4 bones[4] = {
        float4x4(float4(1, 0, 0, 0), float4(0, 1, 0, 0), float4(0, 0, 1, 0), float4(float(b[4] / 1000u), 0, 0, 1)),
        float4x4(float4(1, 0, 0, 0), float4(0, 1, 0, 0), float4(0, 0, 1, 0), float4(0, float(b[8] / 1000u), 0, 1)),
        float4x4(float4(1, 0, 0, 0), float4(0, 1, 0, 0), float4(0, 0, 1, 0), float4(0, 0, float(b[12] / 1000u), 1)),
        float4x4(float4(1, 0, 0, 0), float4(0, 1, 0, 0), float4(0, 0, 1, 0), float4(float(b[8] / 1000u), float(b[8] / 1000u), float(b[4] / 1000u), 1))
    };
    float3 p = float3(float(c * 4u), 4.0f, 8.0f);
    float3 skinned = float3(0.0f);
    for (uint k = 0; k < 4u; k++) {
        uint idx = (in.col[3] + k) & 3u;
        skinned += 0.25f * (bones[idx] * float4(p, 1.0f)).xyz;
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(skinned.x), uint(skinned.y + skinned.z));
    out.f = float2(skinned.z, float(in.inst));
    return out;
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 deltas[3] = { float3(4, 0, 8), float3(0, 6, 2), float3(8, 4, 0) };
    float weights[3] = { float(c), 2.0f, 1.0f };
    float3 result = float3(float(in.col[1]), float(in.s.y), 4.0f);
    for (uint k = 0; k < 3u; k++) result += weights[k] * deltas[k];
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(result.x), uint(result.y));
    out.f = float2(result.z, float((in.col[0] / 10u) * 32u));
    return out;
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint col = i % 2u;
    uint row = i / 2u;
    float2 origin = float2(float(col * 16u), float(row * 24u));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(col * 16u, row * 24u);
    out.f = origin + in.p * 16.0f;
    return out;
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint bx = v & 1u;
    uint by = (v >> 1u) & 1u;
    float2 centre = float2(float((b[c] / 1000u) * 8u), 4.0f);
    float2 corner = float2(float(bx * 32u), float(by * 32u));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(centre.x), uint(centre.y));
    out.f = centre + corner;
    return out;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint table[3] = { b[12] / 1000u, b[5] / 1000u, b[9] / 1000u };
    uint idx = table[v];
    uint pulled = uint(a[idx + c]);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(pulled, idx);
    out.f = float2(float(idx * 32u), float((idx & 3u) * 32u));
    return out;
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 enc[4] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(-1, 0) };
    float2 e = enc[(v + c) & 3u];
    float3 n = float3(e.x, e.y, 1.0f - abs(e.x) - abs(e.y));
    if (n.z < 0.0f) {
        float nx = (1.0f - abs(n.y)) * (n.x >= 0.0f ? 1.0f : -1.0f);
        float ny = (1.0f - abs(n.x)) * (n.y >= 0.0f ? 1.0f : -1.0f);
        n.x = nx;
        n.y = ny;
    }
    n = normalize(n);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(round((n.x + 2.0f) * 16.0f)), uint(round((n.y + 2.0f) * 8.0f)));
    out.f = float2((n.x + 1.0f) * 32.0f, (n.y + 1.0f) * 32.0f);
    return out;
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float s45 = 0.70710678f;
    float4 quat = float4(0.0f, 0.0f, s45, s45);
    float3 p = float3(float(c * 4u + 4u), float(in.s.y + 1), 2.0f);
    float3 rot = round(p + 2.0f * cross(quat.xyz, cross(quat.xyz, p) + quat.w * p));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(rot.x + 16.0f), uint(rot.y));
    out.f = float2(rot.y * 32.0f, (rot.x + 16.0f) * 32.0f);
    return out;
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 centre = float3(128.0f + float(c * 8u), 128.0f, 0.0f);
    float3 right = normalize(float3(3.0f, 4.0f, 0.0f));
    float3 up = float3(-right.y, right.x, 0.0f);
    float2 local = float2(in.p.x - 1.0f, in.p.y - 1.0f);
    float3 world = round(centre + right * (local.x * 80.0f) + up * (local.y * 80.0f));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(world.x), uint(world.y));
    out.f = world.xy;
    return out;
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uchar4 packed = uchar4(a[c * 4u], a[c * 4u + 1u], a[c * 4u + 2u], a[c * 4u + 3u]);
    float4 col = float4(packed) / 255.0f;
    uint4 back = uint4(round(col * 255.0f));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(back.x + back.z, back.y + back.w);
    out.f = float2(float(back.z), float(back.w));
    return out;
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    half3 h = half3(half(float(c) + 0.5f), half(2.5f), half(4.0f));
    ushort3 u = ushort3(ushort((in.col[0] / 10u) * 32u + 10u), ushort(20u), ushort(30u));
    float3 pos = float3(h) * 4.0f + float3(u);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(pos.x), uint(pos.y));
    out.f = float2(pos.x, pos.z);
    return out;
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(100u + c * 10u + in.inst + v, 200u + v);
    out.f = float2(float(v * 32u), float((2u - v) * 32u));
    return out;
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 p = in.p * 32.0f;
    float2 tr;
    switch (i) {
        case 0u: tr = p * 0.5f + float2(10.0f, 20.0f); break;
        case 1u: tr = float2(p.y, p.x) + float2(4.0f, 8.0f); break;
        case 2u: tr = p + float2(16.0f, 0.0f); break;
        default: tr = float2(96.0f, 96.0f) - p; break;
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(tr.x), uint(tr.y));
    out.f = tr;
    return out;
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 dirs[4] = { float3(0, 0, 5), float3(3, 0, 4), float3(0, 4, 3), float3(0, 0, -5) };
    float inten[4] = { 10.0f + 5.0f * float(c), 20.0f + 5.0f * float(c), 30.0f + 5.0f * float(c), 40.0f + 5.0f * float(c) };
    float3 point = float3(float(c), 0.0f, 0.0f);
    float3 normal = float3(0.0f, 0.0f, 1.0f);
    float diffuse = 0.0f;
    float second = 0.0f;
    for (uint k = 0; k < 4u; k++) {
        float3 toLight = (point + dirs[k]) - point;
        float dist = length(toLight);
        float ndotl = max(dot(normal, toLight / dist), 0.0f);
        diffuse += ndotl * inten[k];
        if (ndotl > 0.0f) second += inten[k] / dist;
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(round(diffuse)), uint(round(second)));
    out.f = float2(float(v * 32u), float(in.inst));
    return out;
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    SoA s;
    s.xs[0] = 4.0f; s.xs[1] = 8.0f; s.xs[2] = 16.0f; s.xs[3] = 32.0f;
    s.ys[0] = 40.0f; s.ys[1] = 30.0f; s.ys[2] = 20.0f; s.ys[3] = 10.0f;
    s.ids[0] = 100u; s.ids[1] = 200u; s.ids[2] = 300u; s.ids[3] = 400u;
    uint idx = (v + c) & 3u;
    float2 pt = soaPoint(s, idx);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(pt.x), uint(pt.y) + s.ids[idx] / 100u);
    out.f = float2(pt.x * 8.0f, pt.y * 16.0f);
    return out;
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 cp[4];
    cp[0] = float2(float(b[0] / 1000u) * 8.0f, 0.0f);
    cp[1] = float2(float(b[2] / 1000u) * 8.0f, float(b[4] / 1000u) * 8.0f);
    cp[2] = float2(float(b[6] / 1000u) * 8.0f, float(b[4] / 1000u) * 8.0f);
    cp[3] = float2(float(b[8] / 1000u) * 8.0f, 0.0f);
    float tt = 0.5f;
    float uu = 1.0f - tt;
    float2 point = uu * uu * uu * cp[0] + 3.0f * uu * uu * tt * cp[1] + 3.0f * uu * tt * tt * cp[2] + tt * tt * tt * cp[3];
    point += float2(float(c * 8u), float(c * 4u));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(round(point.x)), uint(round(point.y)));
    out.f = float2(point.x * 2.0f, float(v * 32u));
    return out;
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint tile = c * 3u + 2u;
    uint col = tile % 4u;
    uint row = tile / 4u;
    constexpr sampler smp(coord::pixel, address::clamp_to_edge, filter::nearest);
    float4 tex = t.sample(smp, float2(float(col) + 0.5f, float(row) + 0.5f));
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(tile, uint(round(tex.z)));
    out.f = float2(float(col * 32u), float(row * 32u));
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

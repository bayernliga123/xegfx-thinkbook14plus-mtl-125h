// vert2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{20u,11u},{27u,10u},{25u,28u},{43u,12u}}},
{"q02",{{27u,18u},{22u,17u},{26u,18u},{17u,30u}}},
{"q03",{{100u,104u},{114u,91u},{135u,78u},{52u,61u}}},
{"q04",{{276u,211u},{313u,119u},{342u,200u},{370u,341u}}},
{"q05",{{51u,93u},{74u,157u},{92u,221u},{115u,285u}}},
{"q06",{{51u,65u},{46u,74u},{45u,69u},{49u,69u}}},
{"q07",{{112u,213u},{119u,224u},{126u,235u},{133u,246u}}},
{"q08",{{356u,249u},{373u,250u},{134u,228u},{151u,252u}}},
{"q09",{{41u,32u},{30u,153u},{19u,18u},{56u,195u}}},
{"q10",{{80u,149u},{102u,185u},{117u,221u},{139u,257u}}},
{"q11",{{830u,376u},{270u,714u},{891u,398u},{41u,813u}}},
{"q12",{{154u,109u},{158u,111u},{164u,113u},{172u,115u}}},
{"q13",{{148u,369u},{149u,380u},{150u,391u},{151u,402u}}},
{"q14",{{41u,409u},{94u,415u},{147u,421u},{36u,407u}}},
{"q15",{{601u,368u},{601u,380u},{889u,458u},{341u,363u}}},
{"q16",{{125u,67u},{218u,101u},{116u,170u},{352u,74u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }
struct Quad { uint x; uint y; uint z; uint w; };
struct Entry { uint x; uint y; float f; };
constant Entry kEntries[4] = { {120u, 45u, 3.0f}, {200u, 70u, 5.0f}, {90u, 130u, 2.0f}, {310u, 25u, 7.0f} };
void fillInner(thread VOut &out, uint seed) {
    out.r = uint2(seed + 10u, (seed * 2u) % 300u);
    out.f = float2(float(seed % 7u), 9.0f);
}
void fillOuter(thread VOut &out, uint seed, float2 p) {
    out.pos = float4(p.x * 2.0f - 1.0f, 1.0f - p.y * 2.0f, 0.5f, 1.0f);
    fillInner(out, seed);
}
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4x4 bones[4];
    for (uint j = 0u; j < 4u; ++j) {
        uint base = j * 8u;
        bones[j] = float4x4(float4(float(b[base] % 5u), 0.0f, 0.0f, 0.0f),
                            float4(0.0f, float(b[base + 1u] % 7u), 0.0f, 0.0f),
                            float4(0.0f, 0.0f, float(b[base + 2u] % 3u + 1u), 0.0f),
                            float4(float(b[base + 3u] % 11u), float(b[base + 4u] % 13u), 0.0f, 1.0f));
    }
    uint idx = uint(a[10u + c]) & 3u;
    float4 x = bones[idx] * float4(2.0f, 3.0f, 5.0f, 1.0f);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(x.x + x.z), uint(x.y));
    out.f = float2(x.z, bones[idx][0][0] + bones[idx][1][1]);
    return out;
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 p0 = float3(float(uint(a[20u + c]) & 24u), float(uint(a[30u + c]) & 24u), float(uint(a[40u + c]) & 24u));
    float3 p1 = float3(float(uint(a[50u + c]) & 24u), float(uint(a[60u + c]) & 24u), float(uint(a[70u + c]) & 24u));
    float3 p2 = float3(float(uint(a[80u + c]) & 24u), float(uint(a[90u + c]) & 24u), float(uint(a[100u + c]) & 24u));
    float wa = float(c + 1u) * 0.125f;
    float wb = 0.375f;
    float wc = 1.0f - wa - wb;
    float3 m = p0 * wa + p1 * wb + p2 * wc;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(m.x), uint(m.y));
    out.f = float2(m.z, wa * 32.0f);
    return out;
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const Quad *q = reinterpret_cast<device const Quad *>(b + 4u + c * 4u);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(q->x % 97u + q->z % 89u, q->y % 83u + q->w % 79u);
    out.f = float2(float(q->x % 7u), float(q->w % 5u));
    return out;
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const uint *p = (c & 1u) ? (b + 20u + c) : (b + 5u + c);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(p[0] % 251u + p[2] % 241u, p[1] % 239u + p[4] % 233u);
    out.f = float2(float(p[5] % 9u), float(p[6] % 7u));
    return out;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint limit = 1000u * (10u + 7u * c) + 500u;
    uint found = 63u;
    for (uint k = 0u; k < 64u; ++k) {
        if (b[k] > limit) { found = k; break; }
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(found * 3u + b[found] % 100u, found + uint(a[found + c]));
    out.f = float2(float(found % 5u), float(c + 2u));
    return out;
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 x = float3(float(uint(a[40u + c]) % 9u + 2u), float(uint(a[50u + c]) % 5u + 1u), float(uint(a[60u + c]) % 11u + 3u));
    float4 q = float4(0.0f, 1.0f, 0.0f, 0.0f);
    float3 tt = 2.0f * cross(q.xyz, x);
    float3 rot = x + q.w * tt + cross(q.xyz, tt);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(50.0f + rot.x), uint(60.0f + rot.z + rot.y));
    out.f = float2(x.y, x.x + x.z);
    return out;
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 corner = uint2((v << 1u) & 2u, v & 2u);
    VOut out;
    out.pos = float4(float(corner.x) * 2.0f - 1.0f, 1.0f - float(corner.y) * 2.0f, 0.5f, 1.0f);
    out.r = uint2(100u + corner.x * 30u + (c + 1u) * 7u, 200u + corner.y * 40u + in.inst);
    out.f = float2(float(corner.x * 16u), float(corner.y * 16u));
    return out;
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(111u + c * 10u, 222u + c);
    out.f = float2(3.0f, 4.0f);
    if (c == 2u) { return out; }
    out.r += uint2(uint(a[70u + c]), b[12u + c] % 100u);
    out.f += float2(5.0f, 6.0f);
    return out;
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut arr[4];
    for (uint j = 0u; j < 4u; ++j) {
        arr[j].pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
        arr[j].r = uint2(b[j * 3u + c] % 500u + j * 10u, uint(a[j * 20u + c]) + j);
        arr[j].f = float2(float(j * 2u + c), float(j + 1u));
    }
    return arr[uint(a[5u + c]) & 3u];
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint seed = uint(a[80u + c]) + b[15u + c] % 100u + in.inst;
    VOut out;
    fillOuter(out, seed, in.p);
    return out;
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint h = (v * 374761393u) ^ ((c + 3u) * 668265263u) ^ (in.inst * 97u);
    h ^= h >> 13u;
    h *= 1274126177u;
    h ^= h >> 16u;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(h % 1000u, (h >> 10u) % 1000u);
    out.f = float2(float(((h >> 7u) & 3u) * 32u), float(((h >> 13u) & 3u) * 32u));
    return out;
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3x3 m = float3x3(float3(float(2u + c), 1.0f, 0.0f), float3(-1.0f, 3.0f, 1.0f), float3(0.0f, 2.0f, -2.0f));
    float3 n = float3(float(c + 1u), 2.0f, -1.0f);
    float3 x = m * n;
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(uint(100.0f + x.x), uint(100.0f + x.y));
    out.f = float2(50.0f + x.z, float(c + 4u));
    return out;
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint packed = in.col.x | (in.col.y << 8u) | (in.col.z << 16u) | (in.col.w << 24u);
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(((packed >> 8u) & 255u) * 10u + ((packed >> 24u) & 255u) + c,
                  ((packed >> 16u) & 255u) * 100u + (packed & 255u) + in.inst);
    out.f = float2(float(in.col.x * 16u), float(in.col.z * 16u));
    return out;
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint w = t.get_width();
    uint h = t.get_height();
    float4 tex = t.read(uint2(c, (c + 1u) & 3u));
    VOut out;
    out.pos = float4((in.p.x * 8.0f - 4.0f) / float(w), (4.0f - in.p.y * 8.0f) / float(h), 0.5f, 1.0f);
    out.r = uint2(uint(tex.z * 10.0f + tex.x), w * 100u + h + uint(tex.y));
    out.f = float2(tex.x + tex.y, tex.z);
    return out;
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint xs[6] = { uint(a[c]), uint(a[17u + c]), uint(a[34u + c]), uint(a[51u + c]), uint(a[68u + c]), uint(a[85u + c]) };
    uint ys[6] = { b[c] % 97u, b[9u + c] % 97u, b[18u + c] % 97u, b[27u + c] % 97u, b[36u + c] % 97u, b[45u + c] % 97u };
    uint acc1 = 0u;
    uint acc2 = 0u;
    for (uint j = 0u; j < 6u; ++j) {
        acc1 += xs[j] + ys[j] * 3u;
        acc2 += (xs[j] % 13u) * (j + 1u) + ys[5u - j];
    }
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(acc1 % 1000u, acc2 % 1000u);
    out.f = float2(float(acc1 % 7u), float(acc2 % 5u));
    return out;
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Entry e = kEntries[c];
    VOut out;
    out.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    out.r = uint2(e.x + in.inst, e.y + uint(a[90u + c]) % 50u);
    out.f = float2(e.f, float(c * 2u + 1u));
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

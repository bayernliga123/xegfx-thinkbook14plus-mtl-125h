// frag3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{19012008u,520u},{19012008u,521u},{19012008u,522u},{19012008u,523u}}},
{"q02",{{16711935u,1916u},{4294902015u,1916u},{16711935u,1916u},{4294902015u,1916u}}},
{"q03",{{1065353216u,4686u},{1065353216u,14686u},{1065353216u,24686u},{1065353216u,34686u}}},
{"q04",{{21612u,816u},{21612u,1116u},{21612u,1416u},{21612u,1716u}}},
{"q05",{{1100u,120u},{1100u,121u},{1100u,122u},{1100u,123u}}},
{"q06",{{9783u,8870u},{9783u,8871u},{9783u,8872u},{9783u,8873u}}},
{"q07",{{610u,39943u},{611u,39943u},{612u,39943u},{613u,39943u}}},
{"q08",{{879u,67234u},{880u,67235u},{881u,67236u},{882u,67237u}}},
{"q09",{{222u,40u},{222u,41u},{222u,42u},{222u,43u}}},
{"q10",{{1030u,1010u},{1030u,1011u},{1034u,1012u},{1034u,1013u}}},
{"q11",{{7u,122102u},{9u,92103u},{11u,62104u},{13u,32105u}}},
{"q12",{{1212u,6u},{1212u,14u},{1212u,22u},{1212u,30u}}},
{"q13",{{997u,99838u},{995u,99858u},{993u,99878u},{991u,99898u}}},
{"q14",{{867u,305420920u},{866u,305421176u},{865u,305421432u},{864u,305421688u}}},
{"q15",{{2147483649u,1408u},{1073741825u,1412u},{536870913u,1416u},{268435457u,1220u}}},
{"q16",{{7361u,25u},{8061u,1025u},{8761u,2025u},{9461u,3025u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
fragment uint2 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float xq = float(uint(round(in.uv.x * 4.0f))) / 4.0f;
    float yq = float(uint(round(in.uv.y * 4.0f))) / 4.0f;
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    half h1 = half(xq);
    half h2 = half(wq);
    uint x = uint(round(float(h1 + h2) * 4.0f)) * 1000000u + uint(round(float(h1 - h2) * 4.0f)) * 10000u + uint(round(float(h1 * half(2.0f)) * 4.0f)) * 100u + uint(round(float(h1 / half(1.25f)) * 4.0f));
    half hy = half(yq);
    uint u = uint(hy);
    half back = half(u);
    uint y = (u * 10u + uint(round(float(hy - back) * 4.0f))) * 10u + c;
    return uint2(x, y);
}
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    half4 col = half4(half(1.0f), half(0.0f), half(1.0f), half(float(c & 1u)));
    uint x = pack_float_to_unorm4x8(float4(col));
    float4 un = unpack_unorm4x8_to_float(0xFFC08040u);
    uint y = uint(round(un.x * 255.0f)) + uint(round(un.y * 255.0f)) * 2u + uint(round(un.z * 255.0f)) * 3u + uint(round(un.w * 255.0f)) * 4u;
    return uint2(x, y);
}
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    float f = wq - 1.25f;
    uint bits = as_type<uint>(f);
    float fback = as_type<float>(bits);
    uint x = bits + uint(round(fback * 4.0f)) - 4u;
    ushort2 sv = ushort2(ushort(4660), ushort(c));
    uint sp = as_type<uint>(sv);
    ushort2 sback = as_type<ushort2>(sp);
    half2 hv = half2(half(0.5f), half(1.5f));
    uint hb = as_type<uint>(hv);
    half2 hback = as_type<half2>(hb);
    uint y = uint(sback.x) + uint(sback.y) * 10000u + uint(round(float(hback.x) * 4.0f)) * 10u + uint(round(float(hback.y) * 4.0f));
    return uint2(x, y);
}
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float xq = float(uint(round(in.uv.x * 4.0f))) / 4.0f;
    float yq = float(uint(round(in.uv.y * 4.0f))) / 4.0f;
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    uint x = uint(round(saturate(xq - 2.0f) * 4.0f)) * 10000u + uint(round(clamp(yq, 0.0f, 4.0f) * 4.0f)) * 100u + uint(round(clamp(wq, 3.0f, 4.0f) * 4.0f));
    uint y = uint(round(mix(float(c), 8.0f, 0.25f) * 4.0f)) * 100u + uint(round(mix(2.0f, 6.0f, 0.5f) * 4.0f));
    return uint2(x, y);
}
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float xq = float(uint(round(in.uv.x * 4.0f))) / 4.0f;
    float yq = float(uint(round(in.uv.y * 4.0f))) / 4.0f;
    uint x = uint(step(2.5f, xq)) * 1000u + uint(step(5.5f, yq)) * 100u + uint(step(2.75f, xq)) * 10u + uint(smoothstep(2.5f, 5.5f, xq));
    uint y = uint(smoothstep(0.5f, 2.5f, xq)) * 100u + uint(round(smoothstep(1.5f, 3.5f, xq) * 4.0f)) * 10u + c;
    return uint2(x, y);
}
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    float v = -wq;
    uint x = uint(sign(v) + 10.0f) * 1000u + uint(floor(v) + 10.0f) * 100u + uint(ceil(v) + 10.0f) * 10u + uint(round(wq + 0.5f));
    uint y = uint(trunc(v) + 10.0f) * 1000u + uint(round(v) + 10.0f) * 100u + uint(round(-(wq + 0.5f)) + 10.0f) * 10u + c;
    return uint2(x, y);
}
fragment uint2 q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float yq = float(uint(round(in.uv.y * 4.0f))) / 4.0f;
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    uint x = uint(round(fmod(yq, 2.0f) * 4.0f)) * 100u + uint(round(fract(wq) * 4.0f)) * 10u + c;
    uint y = uint(round((fmod(-yq, 2.0f) + 1000.0f) * 4.0f)) * 10u + uint(round(fract(-wq) * 4.0f));
    return uint2(x, y);
}
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    char ch = char(char(125 + int(c)) + char(10));
    short sh = short(short(32760 + int(c)) + short(10));
    uint x = uint(int(ch) + 1000);
    uint y = uint(int(sh) + 100000);
    return uint2(x, y);
}
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float xq = float(uint(round(in.uv.x * 4.0f))) / 4.0f;
    float yq = float(uint(round(in.uv.y * 4.0f))) / 4.0f;
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    half3 src = half3(half(xq - 1.5f), half(wq - 1.75f), half(0.0f));
    half3 dst = half3(half(0.0f), half(wq - 1.75f), half(yq - 4.5f));
    half alpha = half(0.5f);
    half3 out = src * alpha + dst * (half(1.0f) - alpha);
    half out_a = alpha + half(1.0f) * (half(1.0f) - alpha);
    uint x = uint(round(float(out.x) * 4.0f)) * 100u + uint(round(float(out.y) * 4.0f)) * 10u + uint(round(float(out.z) * 4.0f));
    uint y = uint(round(float(out_a) * 4.0f)) * 10u + c;
    return uint2(x, y);
}
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 sel = select(float4(0.0f), float4(1.0f, 2.0f, 3.0f, 4.0f), bool4(in.uv.x > 2.0f, in.uv.y > 6.0f, in.w > 2.0f, c > 1u));
    uint x = uint(sel.x) * 1000u + uint(sel.y) * 100u + uint(sel.z) * 10u + uint(sel.w);
    uint y = uint(any(in.uv > float2(2.0f, 6.0f))) * 1000u + uint(all(in.uv > float2(2.0f, 6.0f))) * 100u + uint(all(in.uv < float2(3.0f, 6.0f))) * 10u + c;
    return uint2(x, y);
}
fragment uint2 q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 u = float3(float(uint(round(in.w * 4.0f))) - 8.0f, float(uint(round(in.uv.x * 4.0f))) - 8.0f, float(uint(round(in.n.z * 4.0f))) - 7.0f);
    float3 v = float3(4.0f, float(c), 1.0f);
    float3 cr = cross(u, v);
    uint x = uint(dot(u, v));
    uint y = uint(int(cr.x) + 10) * 10000u + uint(int(cr.y) + 10) * 100u + uint(int(cr.z) + 10);
    return uint2(x, y);
}
fragment uint2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float xq = float(uint(round(in.uv.x * 4.0f))) / 4.0f;
    float yq = float(uint(round(in.uv.y * 4.0f))) / 4.0f;
    float wq = float(uint(round(in.w * 4.0f))) / 4.0f;
    float nzq = float(uint(round(in.n.z * 4.0f))) / 4.0f;
    float3x3 m = float3x3(float3(xq - 1.5f, 0.0f, float(c)), float3(0.0f, yq - 2.5f, wq - 1.25f), float3(nzq - 0.5f, 0.0f, wq - 1.25f));
    float3 v = float3(nzq - 0.5f, wq - 1.25f, 0.5f);
    float3 r = m * v;
    uint x = uint(round(r.x * 4.0f)) * 100u + uint(round(r.y * 4.0f));
    uint y = uint(round(r.z * 4.0f));
    return uint2(x, y);
}
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int v = -int(in.id) - 14;
    uint x = uint(v / 5 + 1000);
    uint y = uint(v % 5 + 1000) * 100u + uint(v / -5) * 10u + uint(v % -5 + 10);
    return uint2(x, y);
}
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint base = 0x12345678u;
    uint x = extract_bits(base, 8u, 8u) * 10u + extract_bits(base, 4u + c * 4u, 4u);
    uint y = insert_bits(base, 10u + c, 8u, 4u);
    return uint2(x, y);
}
fragment uint2 q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint v = (1u << c) | 0x80000000u;
    uint x = reverse_bits(v);
    uint y = uint(popcount(0x12345678u ^ (1u << c))) * 100u + uint(clz(0x00F00000u >> (c * 4u)));
    return uint2(x, y);
}
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::nearest);
    float4 tex = t.sample(s, float2(0.625f, 0.375f));
    uint x = uint(a[10u + c]) * 100u + uint(round(tex.z)) * 10u + uint(round(tex.y));
    uint y = b[c] + uint(round(tex.x * 4.0f));
    return uint2(x, y);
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

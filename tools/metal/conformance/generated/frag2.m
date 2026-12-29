// frag2: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{379u,727u},{1407u,793u},{77u,88u},{77u,88u}}},
{"q02",{{5205u,567u},{6212u,598u},{77u,88u},{8226u,660u}}},
{"q03",{{65u,401u},{1065u,408u},{2065u,415u},{3065u,422u}}},
{"q04",{{137u,256u},{1137u,263u},{2029u,86u},{3029u,93u}}},
{"q05",{{33u,27u},{1217u,74u},{2041u,49u},{3297u,168u}}},
{"q06",{{12017u,62u},{13073u,89u},{14073u,96u},{15073u,103u}}},
{"q07",{{3237u,6089u},{5058u,152u},{7135u,2239u},{1188u,4070u}}},
{"q08",{{97u,117u},{11268u,12032u},{145u,185u},{13040u,10052u}}},
{"q09",{{5017u,7138u},{6017u,8145u},{22017u,24152u},{23017u,25159u}}},
{"q10",{{5225u,5246u},{3215u,3306u},{9239u,9400u},{5229u,5460u}}},
{"q11",{{313u,626u},{307u,615u},{288u,578u},{282u,567u}}},
{"q12",{{45109u,45331u},{16099u,16210u},{49123u,49345u},{18113u,18224u}}},
{"q13",{{950u,230u},{988u,218u},{1026u,303u},{1064u,388u}}},
{"q14",{{1000u,1200u},{976u,1201u},{816u,1202u},{656u,1203u}}},
{"q15",{{40017u,2169u},{41017u,1106u},{52017u,2183u},{53017u,1120u}}},
{"q16",{{77u,279u},{1077u,286u},{2077u,293u},{3077u,44u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
struct Box { uint v[4]; uint add; };
struct ColOut { uint2 col [[color(0)]]; float depth [[depth(any)]]; };
uint discardHelper(device const uchar *a, device const uint *b, uint c) {
    if (c == 2u) discard_fragment();
    return uint(a[24u + c]) + (b[6u + c] % 1000u);
}
uint boxSum(thread Box &box, uint idx) {
    box.v[idx % 4u] += box.add;
    return box.v[0] + box.v[1] + box.v[2] + box.v[3];
}
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
fragment uint2 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint s = 0u;
    for (uint i = 0u; i < 4u; i++) {
        s += uint(a[8u + i * 3u + c]);
        if (i == c && c >= 2u) discard_fragment();
    }
    return uint2(s + b[c], s * 2u + in.id);
}
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint v = discardHelper(a, b, c);
    return uint2(v + b[5u + c], v * 3u + in.id);
}
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float v = 0.0f;
    for (uint i = 0u; i < 4u; i++) v += in.uv.x * float(i + 1u) + in.w + in.n.x * 0.5f;
    return uint2(uint(round(dfdx(v) * 4.0f)) + b[c],
                 uint(round((v + dfdy(v)) * 4.0f)) + uint(a[30u + c]));
}
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float dx = dfdx(in.n.z * 3.0f + in.uv.y);
    float dy = dfdy(in.n.x * 2.0f + in.w);
    if (c < 2u) return uint2(uint(round(dx * 4.0f)) * 10u + b[c],
                             uint(round(dy * 4.0f)) + uint(a[35u + c]));
    return uint2(uint(round(dx * 4.0f)) + b[c],
                 uint(round(dy * 4.0f)) * 10u + uint(a[35u + c]));
}
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    constexpr sampler smp(address::clamp_to_edge, filter::nearest);
    float4 tex = t.sample(smp, float2((float(c) + 0.5f) * 0.25f, 0.375f));
    if ((c & 1u) == 0u) return uint2(uint(round(tex.z * 4.0f)) + b[c],
                                     uint(round(tex.x * 4.0f)) + uint(a[40u + c]));
    return uint2(uint(round(tex.z * 4.0f)) * 10u + b[c],
                 uint(round(tex.x * 4.0f)) * 10u + uint(a[40u + c]));
}
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    constexpr sampler smp(address::clamp_to_edge, filter::nearest);
    float4 tex;
    if (c >= 1u) tex = t.sample(smp, float2(0.625f, 0.875f),
                                gradient2d(float2(0.25f, 0.0f), float2(0.0f, 0.25f)));
    else tex = t.sample(smp, float2(0.125f, 0.125f),
                        gradient2d(float2(0.25f, 0.0f), float2(0.0f, 0.25f)));
    return uint2(uint(round(tex.z * 4.0f)) + b[12u + c],
                 uint(round(tex.x * 4.0f)) + uint(round(tex.y * 4.0f)) + uint(a[45u + c]));
}
fragment uint2 q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint arr[8];
    for (uint i = 0u; i < 8u; i++) arr[i] = uint(a[16u + i * 5u + c]) + b[i];
    uint idx = in.id % 8u;
    return uint2(arr[idx], arr[(idx + 3u) % 8u] + in.id);
}
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint x[4];
    uint y[4];
    for (uint i = 0u; i < 4u; i++) {
        x[i] = uint(a[50u + i + c]) + i * 10u;
        y[i] = b[10u + i] + uint(a[70u + i + c]);
    }
    thread uint *p = ((c & 1u) != 0u) ? &y[0] : &x[0];
    return uint2(p[c], p[(c + 1u) & 3u] + in.id);
}
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const uint *p = (c < 2u) ? (b + 5u) : (b + 20u);
    return uint2(p[c], p[c + 2u] + uint(a[90u + c]));
}
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint s = uint(a[100u + c]);
    switch (c) {
        case 0u: s += b[2]; [[fallthrough]];
        case 1u: s += b[3]; break;
        case 2u: s += b[4]; [[fallthrough]];
        case 3u: s += b[5]; break;
        default: s += 999u; break;
    }
    return uint2(s, s + in.id * 7u);
}
fragment uint2 q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint i = 0u;
    uint s = 0u;
    while (i < 12u) {
        i++;
        if (i == 3u + c) continue;
        if (i == 9u) break;
        s += uint(a[110u + i]) + (b[i] % 13u);
    }
    return uint2(s, s * 2u + c);
}
fragment uint2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint s = b[15u + c] + uint(a[120u + c]);
    if ((c & 1u) != 0u) return uint2(s, s + 111u);
    s += b[30u + c];
    return uint2(s, s + 222u);
}
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Box box;
    for (uint i = 0u; i < 4u; i++) box.v[i] = uint(a[130u + i * 4u + c]) + (b[i + 2u] % 97u);
    box.add = c * 10u + 5u;
    uint s = boxSum(box, c);
    return uint2(s, box.v[c] + in.id);
}
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint counter = 0u;
    uint s = 0u;
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            counter++;
            if ((i + j + c) % 3u == 0u) continue;
            s += uint(a[140u + counter + c]) + counter * 3u;
        }
    }
    return uint2(s, counter * 100u + c);
}
fragment ColOut q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    ColOut r;
    if (c < 2u) {
        r.col.x = b[40u + c];
        r.depth = 0.25f;
    } else {
        r.col.x = b[50u + c];
        r.depth = 0.75f;
    }
    if ((c & 1u) != 0u) r.col.y = uint(a[160u + c]) + 1000u;
    else r.col.y = uint(a[170u + c]) + 2000u;
    return r;
}
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int px = int(uint(round(in.uv.x * 4.0f)) / 4u);
    int py = int(uint(round(in.uv.y * 4.0f)) / 4u);
    int cx = clamp(px, 0, 3);
    int cy = clamp(py, 0, 3);
    float4 l = t.read(uint2(uint(clamp(px - 1, 0, 3)), uint(cy)));
    float4 r = t.read(uint2(uint(clamp(px + 1, 0, 3)), uint(cy)));
    float4 u = t.read(uint2(uint(cx), uint(clamp(py - 1, 0, 3))));
    float4 d = t.read(uint2(uint(cx), uint(clamp(py + 1, 0, 3))));
    float m = max(max(l.z, r.z), max(u.z, d.z));
    return uint2(uint(round(m * 4.0f)) + b[c],
                 uint(round((l.x + r.x + u.y + d.y) * 4.0f)) + uint(a[180u + c]));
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

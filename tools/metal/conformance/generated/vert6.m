// vert6: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{31847u,35381u},{60631u,64165u},{23623u,27157u},{52407u,55941u}}},
{"q02",{{6275u,1694u},{2098u,2461u},{4214u,300u},{6271u,1211u}}},
{"q03",{{52003u,5678u},{36515u,4094u},{20003u,2510u},{3491u,926u}}},
{"q04",{{3181u,34u},{8313u,74u},{13477u,160u},{20641u,292u}}},
{"q05",{{1019u,513u},{1293u,982u},{1311u,939u},{1329u,1056u}}},
{"q06",{{13534u,41889u},{109534u,9233u},{77534u,105857u},{45534u,73201u}}},
{"q07",{{194u,256u},{201u,256u},{208u,256u},{215u,256u}}},
{"q08",{{5044u,213u},{8076u,584u},{11108u,523u},{14140u,542u}}},
{"q09",{{21098u,2320u},{33147u,3645u},{46196u,4321u},{60245u,5372u}}},
{"q10",{{481u,1002u},{33737u,1143u},{2129u,1284u},{35385u,145u}}},
{"q11",{{32889u,27u},{100224u,1027u},{167559u,2027u},{234894u,3027u}}},
{"q12",{{1338u,929u},{1341u,1325u},{1346u,1721u},{1353u,2117u}}},
{"q13",{{1044u,313u},{11076u,347u},{501u,20044u},{313u,381u}}},
{"q14",{{5660u,191303u},{3285u,264306u},{1940u,81155u},{3287u,154260u}}},
{"q15",{{19758u,19244u},{21654u,16798484u},{23486u,33577468u},{24966u,50356452u}}},
{"q16",{{15401u,2219u},{19686u,223u},{23430u,787u},{27686u,1351u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VIn { float2 p [[attribute(0)]]; uint4 col [[attribute(1)]]; int2 s [[attribute(2)]]; uint inst [[attribute(3)]]; };
struct VOut { float4 pos [[position]]; uint2 r [[flat]]; float2 f; };
fragment uint2 fs(VOut in [[stage_in]]) { return in.r + uint2(round(in.f)); }
struct InstEntry { uint base; uint mul; uint add; };
constant InstEntry kInst[4] = {{3u, 2u, 100u}, {7u, 3u, 200u}, {11u, 5u, 300u}, {17u, 7u, 400u}};
struct PackedPos { packed_float3 p; uint tag; };
static void setPos(thread VOut &o, VIn in) { o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f); }
static void setVals(thread VOut &o, uint x, uint y, float2 f) { o.r = uint2(x, y); o.f = f; }
vertex VOut q01(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint base = 16u + c * 16u + v * 4u;
    ushort ux = ushort(uint(a[base]) | (uint(a[base + 1u]) << 8u));
    ushort uy = ushort(uint(a[base + 2u]) | (uint(a[base + 3u]) << 8u));
    ushort px = ushort(in.p.x * 128.0f);
    ushort py = ushort(in.p.y * 128.0f);
    float2 up = float2(float(px), float(py)) * (1.0f / 128.0f);
    VOut o;
    o.pos = float4(up.x * 2.0f - 1.0f, 1.0f - up.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(uint(ux), uint(uy));
    o.f = float2(float((uint(ux) & 31u) * 32u), float((uint(uy) & 31u) * 32u));
    return o;
}
vertex VOut q02(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint base = 32u + c * 12u + v * 4u;
    uint pk = uint(a[base]) | (uint(a[base + 1u]) << 8u) | (uint(a[base + 2u]) << 16u) | (uint(a[base + 3u]) << 24u);
    int x = int(pk & 1023u); if (x >= 512) x -= 1024;
    int y = int((pk >> 10u) & 1023u); if (y >= 512) y -= 1024;
    int z = int((pk >> 20u) & 1023u); if (z >= 512) z -= 1024;
    uint w = pk >> 30u;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(uint(x + 512) + w * 2000u, uint(y + 512) * 2u + uint(z + 512));
    o.f = float2(float(w * 32u), float((v + c) * 32u));
    return o;
}
vertex VOut q03(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const ushort *au = reinterpret_cast<device const ushort *>(a);
    ushort raw = au[40u + c * 8u + v];
    uint idx = uint(raw) & 63u;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(b[idx], idx * 100u + uint(a[uint(raw) & 255u]));
    o.f = float2(float(idx * 32u), float((uint(raw) & 31u) * 32u));
    return o;
}
vertex VOut q04(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    InstEntry e = kInst[i & 3u];
    uint idx = e.base + v + c;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(b[idx] + e.add, e.mul * in.inst + idx);
    o.f = float2(float(e.mul * 32u), float(v * 32u));
    return o;
}
vertex VOut q05(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    PackedPos bp;
    bp.p = packed_float3(float3(float(b[c + v] & 255u), float(a[50u + c * 4u + v]), float(in.col[1] + c)));
    bp.tag = 700u + c * 10u + v;
    float3 pp = float3(bp.p);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(uint(pp.x) + bp.tag, uint(pp.y) * 3u + uint(pp.z));
    o.f = float2(pp.z * 32.0f, float((uint(pp.y) & 31u) * 32u));
    return o;
}
vertex VOut q06(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint base = 64u + c * 16u;
    uchar4 bones[3] = {uchar4(a[base], a[base + 1u], a[base + 2u], a[base + 3u]),
                       uchar4(a[base + 4u], a[base + 5u], a[base + 6u], a[base + 7u]),
                       uchar4(a[base + 8u], a[base + 9u], a[base + 10u], a[base + 11u])};
    uchar4 bi = bones[v];
    uint s1 = b[uint(bi.x) & 63u] + b[uint(bi.y) & 63u];
    uint s2 = b[uint(bi.z) & 63u] + b[uint(bi.w) & 63u];
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(s1, s2 + uint(bi.x));
    o.f = float2(float((uint(bi.x) & 31u) * 32u), float((uint(bi.w) & 31u) * 32u));
    return o;
}
vertex VOut q07(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint2 pal[4] = {uint2(100u, 200u), uint2(300u, 400u), uint2(500u, 600u), uint2(700u, 800u)};
    uint sel = ((v & 1u) << 1u) | ((v >> 1u) & 1u);
    uint2 colr = pal[sel];
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = colr + uint2(uint(a[10u + c]), in.col[2]);
    o.f = float2(float(sel * 32u), float(v * 64u));
    return o;
}
vertex VOut q08(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    VOut o;
    setPos(o, in);
    uint bytev = uint(a[80u + c * 4u + v]);
    setVals(o, b[5u + c * 3u + v], bytev * 2u + in.inst,
            float2(float((v + c) * 32u), float((bytev & 15u) * 32u)));
    return o;
}
vertex VOut q09(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint n = i + 2u;
    uint sumB = 0u;
    uint sumA = 0u;
    for (uint k = 0u; k < n; k++) {
        sumB += b[10u + v + k];
        sumA += uint(a[20u + c * 8u + v * 2u + k]);
    }
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(sumB, sumA + n * 1000u);
    o.f = float2(float(n * 32u), float(v * 32u));
    return o;
}
vertex VOut q10(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const uint *src = ((c & 1u) == 0u) ? b : (b + 32u);
    device const uchar *srcA = (v == 2u) ? (a + 128u) : (a + 64u);
    uint val = src[v * 2u + c];
    uint bytev = uint(srcA[c * 4u + v]);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(val, bytev * 5u + c);
    o.f = float2(float((val & 31u) * 32u), float(v * 32u));
    return o;
}
vertex VOut q11(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 tex = t.read(uint2(c, v));
    uint lo = uint(a[90u + c]) | (uint(a[91u + c]) << 8u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(lo | (uint(tex.z) << 16u), b[c + v] + uint(in.s.y) + in.col[3]);
    o.f = float2(0.0f);
    return o;
}
vertex VOut q12(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 row0 = float3(1.0f, float(c), 2.0f);
    float3 row1 = float3(0.0f, 3.0f, float(v));
    float3 row2 = float3(4.0f, 0.0f, 1.0f);
    float3x3 m = transpose(float3x3(row0, row1, row2));
    float3 vec = float3(float(in.col[0] + 1u), float(c + 2u), float(v + 3u));
    float3 res = m * vec;
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(uint(res.x), uint(res.y) * 100u + uint(res.z));
    o.f = float2(res.z * 32.0f, float((uint(res.y) & 31u) * 32u));
    return o;
}
vertex VOut q13(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint x = 0u;
    uint y = 0u;
    switch ((c + v) % 5u) {
        case 0u: x = b[c + 1u]; y = uint(a[20u + v]) * 2u; break;
        case 1u: x = b[10u + c] + v; y = uint(a[30u + c]) + 100u; break;
        case 2u: x = uint(a[40u + c + v]) * 10u; y = b[20u + v]; break;
        case 3u: x = in.inst * 7u + v; y = uint(a[50u + c]) * 3u; break;
        case 4u: x = b[30u + c] - v * 100u; y = in.col[1] * 11u + c; break;
        default: x = 999u; y = 888u; break;
    }
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(x, y);
    o.f = float2(float(((c + v) % 5u) * 32u), float(v * 32u));
    return o;
}
vertex VOut q14(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint arr[6];
    for (uint k = 0u; k < 6u; k++) arr[k] = uint(a[100u + c * 8u + k]) + k * 10u;
    uint shift = (c + v) % 6u;
    uint rot[6];
    for (uint k = 0u; k < 6u; k++) rot[k] = arr[(k + shift) % 6u];
    uint weighted = 0u;
    for (uint k = 0u; k < 6u; k++) weighted += rot[k] * (k + 1u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(weighted, rot[0] * 1000u + rot[5]);
    o.f = float2(float((rot[1] & 31u) * 32u), float(shift * 32u));
    return o;
}
vertex VOut q15(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint ins = uint(a[120u + c + v]);
    uint packed = insert_bits(b[c + v], ins, 8u, 8u);
    uint packed2 = insert_bits(packed, v + c, 24u, 4u);
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(packed, packed2);
    o.f = float2(float((ins & 31u) * 32u), float(v * 32u));
    return o;
}
vertex VOut q16(VIn in [[stage_in]], uint v [[vertex_id]], uint i [[instance_id]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint start = 15u + c * 4u + v;
    uint minB = b[start];
    uint minA = uint(a[140u + c * 8u + v]);
    for (uint k = 1u; k < 6u; k++) {
        minB = min(minB, b[start + k]);
        minA = min(minA, uint(a[140u + c * 8u + v + k]));
    }
    VOut o;
    o.pos = float4(in.p.x * 2.0f - 1.0f, 1.0f - in.p.y * 2.0f, 0.5f, 1.0f);
    o.r = uint2(minB, minA * 10u + start);
    o.f = float2(float((minA & 31u) * 32u), float(v * 64u));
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

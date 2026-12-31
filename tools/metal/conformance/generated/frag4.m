// frag4: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{145u,156u},{57u,68u},{145u,156u},{57u,68u}}},
{"q02",{{12u,20u},{22u,21u},{32u,22u},{42u,23u}}},
{"q03",{{17u,100u},{27u,101u},{37u,102u},{47u,103u}}},
{"q04",{{10034u,12034u},{18034u,20034u},{26034u,28034u},{34034u,36034u}}},
{"q05",{{26119u,70u},{25119u,71u},{24119u,72u},{23119u,73u}}},
{"q06",{{7u,12u},{27u,122u},{47u,232u},{67u,342u}}},
{"q07",{{120u,203u},{131u,215u},{142u,227u},{153u,239u}}},
{"q08",{{10u,100u},{20u,200u},{300u,30u},{400u,40u}}},
{"q09",{{2563u,106161u},{9759u,113357u},{16955u,120553u},{24151u,127749u}}},
{"q10",{{6068u,3017u},{16068u,7017u},{26068u,11017u},{36068u,15017u}}},
{"q11",{{12051u,39051u},{15051u,42051u},{18051u,45051u},{21051u,48051u}}},
{"q12",{{1396u,1271u},{1406u,1271u},{1407u,1271u},{1416u,1271u}}},
{"q13",{{13u,327u},{9u,214u},{22u,449u},{23u,337u}}},
{"q14",{{45u,1u},{56u,2u},{57u,2u},{58u,2u}}},
{"q15",{{106u,101u},{136u,112u},{166u,123u},{196u,131u}}},
{"q16",{{12017u,312u},{10017u,310u},{8017u,8u},{9017u,109u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
constant float4 kMat[4] = {float4(1, 2, 3, 4), float4(5, 6, 7, 8), float4(9, 10, 11, 12), float4(13, 14, 15, 16)};
constant uint kGrid[4][4] = {{10, 11, 12, 13}, {20, 21, 22, 23}, {30, 31, 32, 33}, {40, 41, 42, 43}};
struct Light { uint intensity; uint color; };
struct Scene { Light lights[4]; uint ambient; };
struct Block { uint kind; uint pad; uint2 v; };
struct Material { uint albedo; uint roughness; uint metalness; };
static Material makeMaterial(uint c) { Material m; m.albedo = 100 + c * 10; m.roughness = 20 + c; m.metalness = 3; return m; }
static void tweakMaterial(thread Material &m, uint c) { m.albedo += m.roughness; m.metalness += c * 2; }
constant uint kTableA[4] = {10, 20, 30, 40};
constant uint kTableB[4] = {100, 200, 300, 400};
static uint pickTable(bool flag, uint idx) { return flag ? kTableB[idx] : kTableA[idx]; }
fragment uint2 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 v = kMat[in.id % 4];
    return uint2(uint(round(v.x)) * 10 + uint(round(v.z)), uint(round(v.y)) * 10 + uint(round(v.w)));
}
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint px = uint(round(in.uv.x * 4.0f)) >> 2;
    uint py = uint(round(in.uv.y * 4.0f)) >> 2;
    return uint2(kGrid[c][px], kGrid[py & 3][c]);
}
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Scene scene;
    scene.ambient = 7;
    for (uint i = 0; i < 4; i++) { scene.lights[i].intensity = (i + 1) * 10; scene.lights[i].color = 100 + i; }
    return uint2(scene.lights[c].intensity + scene.ambient, scene.lights[c].color);
}
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const Block *blocks = reinterpret_cast<device const Block *>(b);
    Block blk = blocks[c + 1];
    return uint2(blk.kind + blk.v.x, blk.pad + blk.v.y);
}
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint sum = 0; uint count = 0;
    for (uint i = 0; i < 8; i++) { if (i == c + 2) continue; sum += b[i]; count++; }
    return uint2(sum, count * 10 + c);
}
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint grid[4][4];
    for (uint r = 0; r < 4; r++) for (uint col = 0; col < 4; col++) grid[r][col] = r * 10 + col + 1;
    thread uint *row = &grid[c][0];
    return uint2(row[2] + row[3], row[0] * 10 + row[1]);
}
fragment uint2 q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    Material m = makeMaterial(c);
    tweakMaterial(m, c);
    return uint2(m.albedo, m.roughness * 10 + m.metalness);
}
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    return uint2(pickTable(c >= 2, c), pickTable(c < 2, c));
}
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint o = c * 4;
    uint packed = uint(a[o]) | (uint(a[o + 1]) << 8) | (uint(a[o + 2]) << 16) | (uint(a[o + 3]) << 24);
    return uint2(packed & 65535, (packed >> 16) + (packed > b[c] ? 100000 : 0));
}
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    device const uint *p = b + c;
    uint sum = 0;
    for (uint i = 0; i < 4; i++) { sum += *p; p += c + 1; }
    return uint2(sum, *(p - (c + 1)));
}
fragment uint2 q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint3 v = uint3(b[c], b[c + 4], b[c + 8]);
    packed_uint3 p = *reinterpret_cast<device const packed_uint3 *>(b + c + 12);
    return uint2(v.x + v.y + v.z, p.x + p.y + p.z);
}
fragment uint2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 f = float4(float(c + 1), 0.5f, 1.0f, -2.0f);
    uint4 u = as_type<uint4>(f);
    return uint2(((u.x >> 23) & 255) * 10 + ((u.y >> 23) & 255) + ((u.x >> 22) & 1), ((u.z >> 23) & 255) * 10 + (u.w >> 31));
}
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint stack[4]; uint sp = 0;
    stack[sp++] = 5; stack[sp++] = 9; stack[sp++] = 13;
    if (c & 1) sp--;
    if (c & 2) stack[sp++] = 20 + c;
    uint sum = 0;
    for (uint i = 0; i < sp; i++) sum += stack[i];
    return uint2(stack[sp - 1], sp * 100 + sum);
}
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float4 texels[4] = {t.read(uint2(0, 0)), t.read(uint2(1, 0)), t.read(uint2(0, 1)), t.read(uint2(1, 1))};
    uint mask = c + 5; uint sumZ = 0; uint sumXY = 0;
    for (uint i = 0; i < 4; i++) { if ((mask >> i) & 1) { sumZ += uint(round(texels[i].z)); sumXY += uint(round(texels[i].x + texels[i].y)); } }
    return uint2(sumZ * 10 + mask, sumXY);
}
fragment uint2 q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float3 arr[4];
    for (uint i = 0; i < 4; i++) arr[i] = float3(float(i * 10 + 1), float(i * 10 + 2), float(i * 10 + 3));
    arr[c][c % 3] += 100.0f;
    return uint2(uint(round(arr[c].x + arr[c].y + arr[c].z)), uint(round(arr[c][c % 3])));
}
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint bestIdx = 10 - c; uint best = b[bestIdx]; uint pos = 0;
    uint idx1 = 3 + c * 2; if (b[idx1] > best) { best = b[idx1]; bestIdx = idx1; pos = 1; }
    uint idx2 = 7; if (b[idx2] > best) { best = b[idx2]; bestIdx = idx2; pos = 2; }
    uint idx3 = 12 - c * 2; if (b[idx3] > best) { best = b[idx3]; bestIdx = idx3; pos = 3; }
    return uint2(best, pos * 100 + bestIdx);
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

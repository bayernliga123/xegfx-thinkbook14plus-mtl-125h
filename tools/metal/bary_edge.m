// [[barycentric_coord]] at the limits: up to 31 varyings (right or refused, never wrong), vertex numbers that a float cannot hold, tessellated patches
#import <Metal/Metal.h>
static id<MTLDevice> d; static id<MTLCommandQueue> q; static int bad, cnt;
// the setup unit starts at the right angle, so the cases with another first corner are the ones that need the order put right
// 32 x 32 target; three vertices A(0,0) B(32,0) C(0,32) in pixels; the fragment compares with the weights that follow from its position
static NSString *const head = @"#include <metal_stdlib>\nusing namespace metal;\nstatic float4 at(uint j) { return float4(j == 1 ? 1 : -1, j == 2 ? -1 : 1, 0, 1); }\n"
"static float3 want(float2 p) { return float3(1 - (p.x + p.y) / 32, p.x / 32, p.y / 32); }\n";
static uint32_t *draw(NSString *src, void (^set)(id<MTLRenderCommandEncoder>), MTLRenderPipelineDescriptor *r, NSString **why) {
    static uint32_t out[1024 * 4]; NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:[head stringByAppendingString:src] options:nil error:&e]; if (!l) { *why = e.localizedDescription; return 0; }
    r.vertexFunction = [l newFunctionWithName:@"vs"]; r.fragmentFunction = [l newFunctionWithName:@"fs"]; r.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Uint;
    id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:r error:&e]; if (!p) { *why = [@"REFUSED " stringByAppendingString:e.localizedDescription]; return 0; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:32 height:32 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> t = [d newTextureWithDescriptor:td]; id<MTLBuffer> o = [d newBufferWithLength:sizeof out options:0]; id<MTLCommandBuffer> cb = [q commandBuffer];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0); rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> en = [cb renderCommandEncoderWithDescriptor:rp]; [en setRenderPipelineState:p]; set(en); [en endEncoding];
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(32, 32, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:16384]; [b endEncoding];
    [cb commit]; [cb waitUntilCompleted]; if (cb.error) { *why = cb.error.localizedDescription; return 0; } memcpy(out, o.contents, sizeof out); return out; }
static void check(NSString *name, uint32_t *v, NSString *why, int least) {
    cnt++; if (!v) { BOOL ref = [why hasPrefix:@"REFUSED"]; bad += !ref; printf("%s %s: %.160s\n", ref ? "refused" : "FAIL", name.UTF8String, why.UTF8String); return; }
    int seen = 0, w = 0, f = -1; for (int i = 0; i < 1024; i++) if (v[i * 4 + 3]) { seen++; if (v[i * 4]) { w++; if (f < 0) f = i; } }
    if (w || seen < least) { bad++; printf("FAIL %s: %d of %d wrong, first at %d %d\n", name.UTF8String, w, seen, f % 32, f / 32); } else printf("ok   %s (%d pixels)\n", name.UTF8String, seen); }
int main() { @autoreleasepool { setvbuf(stdout, 0, _IONBF, 0); d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue];
    for (int m = 0; m < 3; m++) for (int n = 13; n <= 31; n += n == 17 ? 10 : 1) { // m: 0 smooth, 1 flat, 2 smooth and primitive_id
        NSMutableString *s = [NSMutableString stringWithString:@"struct V { float4 p [[position]];"]; for (int i = 0; i < n; i++) [s appendFormat:@" float4 a%d%s;", i, m == 1 ? " [[flat]]" : ""];
        [s appendString:@" };\nvertex V vs(uint i [[vertex_id]]) { V v; uint j = (i + 1) % 3; v.p = at(j); float2 x = float2(j == 1 ? 32 : 0, j == 2 ? 32 : 0);"]; for (int i = 0; i < n; i++) [s appendFormat:m == 1 ? @" v.a%d = float4(%d, i, 1, 2);" : @" v.a%d = float4(%d, x, 2);", i, i + 3];
        [s appendFormat:@" return v; }\nfragment uint4 fs(V v [[stage_in]], float3 b [[barycentric_coord]]%s) { uint bad = any(abs(b - want(v.p.xy).yzx) > 1e-5f);", m == 2 ? ", uint pid [[primitive_id]]" : ""];
        for (int i = 0; i < n; i++) [s appendFormat:m == 1 ? @" bad += any(v.a%d != float4(%d, 0, 1, 2));" : @" bad += any(abs(v.a%d - float4(%d, v.p.xy, 2)) > 1e-3f);", i, i + 3];
        [s appendFormat:@" return uint4(bad%s, 0, 0, 1); }\n", m == 2 ? " + pid" : ""]; NSString *why = nil;
        uint32_t *v = draw(s, ^(id<MTLRenderCommandEncoder> en) { [en drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }, [MTLRenderPipelineDescriptor new], &why);
        check([NSString stringWithFormat:@"%d varyings, form %d", n, m], v, why, 480); }
    static const uint32_t big[][3] = { { 65535, 65536, 65537 }, { 131072, 65536, 196608 }, { 16777216, 16777217, 16777218 }, { 0x7fffffff, 0x80000000, 0x80000001 }, { 0xfffffffc, 0xfffffffd, 0xfffffffe }, { 5, 0x40000005, 0x80000005 } };
    for (int k = 0; k < 6; k++) for (int r = 0; r < 3; r++) { uint32_t ix[4] = { big[k][0], big[k][1], big[k][2], r }; id<MTLBuffer> b = [d newBufferWithBytes:ix length:16 options:0]; NSString *why = nil;
        uint32_t *v = draw(@"vertex float4 vs(uint i [[vertex_id]], constant uint4 &ix [[buffer(0)]]) { return at(((i == ix.x ? 0 : i == ix.y ? 1 : 2) + ix.w) % 3); }\nfragment uint4 fs(float4 p [[position]], float3 b [[barycentric_coord]], constant uint4 &ix [[buffer(0)]]) { float3 w = want(p.xy); w = float3(w[ix.w], w[(ix.w + 1) % 3], w[(ix.w + 2) % 3]); return uint4(any(abs(b - w) > 1e-5f), 0, 0, 1); }\n",
            ^(id<MTLRenderCommandEncoder> en) { [en setVertexBuffer:b offset:0 atIndex:0]; [en setFragmentBuffer:b offset:0 atIndex:0]; [en drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt32 indexBuffer:b indexBufferOffset:0]; }, [MTLRenderPipelineDescriptor new], &why);
        check([NSString stringWithFormat:@"vertices %u %u %u, first corner %d", ix[0], ix[1], ix[2], r], v, why, 480); }
    // which corner of a tessellated triangle is first is up to the tessellator: only weights that add up to 1 and lie between 0 and 1
    MTLRenderPipelineDescriptor *t = [MTLRenderPipelineDescriptor new]; t.maxTessellationFactor = 16; t.tessellationFactorStepFunction = MTLTessellationFactorStepFunctionConstant; t.tessellationOutputWindingOrder = MTLWindingClockwise; NSString *why = nil;
    __fp16 fa[4] = { 5, 4, 3, 6 }; id<MTLBuffer> fb = [d newBufferWithBytes:fa length:8 options:0];
    uint32_t *v = draw(@"[[patch(triangle, 3)]] vertex float4 vs(float3 u [[position_in_patch]]) { return at(0) * u.x + at(1) * u.y + at(2) * u.z; }\nfragment uint4 fs(float4 p [[position]], float3 b [[barycentric_coord]]) { return uint4(any(b < -1e-4f) || any(b > 1.0001f) || abs(b.x + b.y + b.z - 1) > 1e-5f, 0, 0, 1); }\n",
        ^(id<MTLRenderCommandEncoder> en) { [en setTessellationFactorBuffer:fb offset:0 instanceStride:0]; [en drawPatches:3 patchStart:0 patchCount:1 patchIndexBuffer:nil patchIndexBufferOffset:0 instanceCount:1 baseInstance:0]; }, t, &why);
    check(@"tessellated patch", v, why, 480);
    printf("DONE %d checks, %d bad\n", cnt, bad); return bad != 0; } }

// vertex_layouts: one attribute read with many strides, offsets and step functions, the way browsers set them up: a stride of 4 with an offset far beyond it
// (constant step, rate 0), strides up to 64 KB (Metal's feature table names no limit), instances with a rate, buffers that end with the last value. Four
// vertices by four instances, one pixel each. Then the draws that number their vertices in another way: a first vertex, indices, a base vertex and instance.
#import <Metal/Metal.h>
static id<MTLDevice> d; static id<MTLCommandQueue> q; static int cases, fails;
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float4 p [[position]]; float s [[point_size]]; uint4 v [[flat]]; };\n"
"constant uint2 z [[function_constant(0)]];\n"
"static V at(uint i, uint n, uint4 v) { i -= z.x; n -= z.y; return { float4(-1 + (2 * float(i) + 1) / 4, 1 - (2 * float(n) + 1) / 4, 0.5, 1), 1, v }; }\n"
"struct A { int2 a [[attribute(0)]]; }; vertex V vi(A in [[stage_in]], uint i [[vertex_id]], uint n [[instance_id]]) { return at(i, n, uint4(as_type<uint2>(in.a), 1, 0)); }\n"
"struct B { uint4 a [[attribute(0)]]; }; vertex V vu(B in [[stage_in]], uint i [[vertex_id]], uint n [[instance_id]]) { return at(i, n, in.a); }\n"
"struct C { float2 a [[attribute(0)]]; }; vertex V vf(C in [[stage_in]], uint i [[vertex_id]], uint n [[instance_id]]) { return at(i, n, uint4(uint2(in.a * 65535 + 0.5), 1, 0)); }\n"
"struct D { float4 a [[attribute(0)]]; }; vertex V vc(D in [[stage_in]], uint i [[vertex_id]], uint n [[instance_id]]) { return at(i, n, as_type<uint4>(in.a)); }\n"
"fragment uint4 f(V in [[stage_in]]) { return in.v; }\n";
typedef struct { const char *name, *fn; MTLVertexFormat f; int size; } Fmt;
static void decode(const Fmt *m, const uint8_t *b, uint32_t o[4]) {
    if (m->fn[1] == 'c') { float v[4] = { 0, 0, 0, 1 }; const int32_t *a = (const int32_t *)b; const uint32_t *c = (const uint32_t *)b; for (int k = 0; k < m->size / 4; k++) v[k] = m->f == MTLVertexFormatInt2 ? (float)a[k] : (float)c[k]; memcpy(o, v, 16); return; }
    const int16_t *s = (const int16_t *)b; const uint16_t *u = (const uint16_t *)b; const uint32_t *w = (const uint32_t *)b; const int32_t *iw = (const int32_t *)b;
    o[0] = o[1] = o[2] = 0; o[3] = 1;
    switch (m->f) {
        case MTLVertexFormatShort: o[0] = (uint32_t)(int32_t)s[0]; o[2] = 1; o[3] = 0; break;
        case MTLVertexFormatShort2: o[0] = (uint32_t)(int32_t)s[0]; o[1] = (uint32_t)(int32_t)s[1]; o[2] = 1; o[3] = 0; break;
        case MTLVertexFormatInt2: o[0] = (uint32_t)iw[0]; o[1] = (uint32_t)iw[1]; o[2] = 1; o[3] = 0; break;
        case MTLVertexFormatUChar: o[0] = b[0]; break;
        case MTLVertexFormatUShort2: o[0] = u[0]; o[1] = u[1]; break;
        case MTLVertexFormatUChar4: for (int k = 0; k < 4; k++) o[k] = b[k]; break;
        case MTLVertexFormatUInt4: for (int k = 0; k < 4; k++) o[k] = w[k]; break;
        case MTLVertexFormatUShortNormalized: o[0] = u[0]; o[2] = 1; o[3] = 0; break;
        default: o[0] = u[0]; o[1] = u[1]; o[2] = 1; o[3] = 0; break;
    }
}
static int how; // 0 draw, 1 first vertex 5 and base instance 2, 2 indices with base vertex 3 and base instance 1, 3 the same from an indirect buffer, 4 two bindings
static void one(id<MTLLibrary> lib, const Fmt *m, NSUInteger stride, NSUInteger off, MTLVertexStepFunction step, NSUInteger rate, BOOL shared) { @autoreleasepool {
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; const uint32_t zero[2] = { how == 1 ? 5 : how == 2 || how == 3 ? 3 : 0, how == 1 ? 2 : how == 2 || how == 3 ? 1 : 0 }; MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new]; [fc setConstantValue:zero type:MTLDataTypeUInt2 atIndex:0]; p.vertexFunction = [lib newFunctionWithName:@(m->fn) constantValues:fc error:0]; p.fragmentFunction = [lib newFunctionWithName:@"f"];
    p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Uint; p.inputPrimitiveTopology = MTLPrimitiveTopologyClassPoint; NSError *e = nil;
    p.vertexDescriptor.attributes[0].format = m->f; p.vertexDescriptor.attributes[0].offset = off; p.vertexDescriptor.attributes[0].bufferIndex = 3;
    p.vertexDescriptor.layouts[3].stride = stride; p.vertexDescriptor.layouts[3].stepFunction = step; p.vertexDescriptor.layouts[3].stepRate = rate; cases++;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:p error:&e];
    static const char *H[] = { "", ", first vertex and instance", ", indexed", ", indexed indirect", ", at an offset of the binding" }; char name[200]; snprintf(name, sizeof name, "%-12s stride %5lu offset %5lu %s rate %lu%s", m->name, (unsigned long)stride, (unsigned long)off,
        step == MTLVertexStepFunctionConstant ? "constant" : step == MTLVertexStepFunctionPerInstance ? "instance" : "vertex  ", (unsigned long)rate, H[how]);
    if (!ps) { printf("FAIL %s: no pipeline: %.120s\n", name, e.localizedDescription.UTF8String); fails++; return; }
    const NSUInteger v0 = how == 1 ? 5 : how == 2 || how == 3 ? 3 : 0, n0 = how == 1 ? 2 : how == 2 || how == 3 ? 1 : 0, at = how == 4 ? 4096 : 0;
    // the value of an instance: base instance + instance / rate
    const NSUInteger last = step == MTLVertexStepFunctionConstant ? 0 : step == MTLVertexStepFunctionPerInstance ? n0 + 3 / rate : v0 + 3, len = at + off + last * stride + m->size;
    NSMutableData *raw = [NSMutableData dataWithLength:(len + 3) & ~3u]; uint8_t *b = raw.mutableBytes; memset(b, 0xEE, raw.length);
    for (NSUInteger k = 0; k <= last; k++) for (int j = 0; j < m->size; j++) b[at + off + k * stride + j] = (uint8_t)(37 * k + 11 * j + 5);
    id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:shared ? MTLResourceStorageModeShared : MTLResourceStorageModeManaged];
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:4 height:4 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate;
    id<MTLTexture> x = [d newTextureWithDescriptor:t]; id<MTLBuffer> out = [d newBufferWithLength:4 * 256 options:MTLResourceStorageModeShared];
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = x; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> en = [c renderCommandEncoderWithDescriptor:r];
    [en setRenderPipelineState:ps]; [en setVertexBuffer:vb offset:at atIndex:3];
    const uint16_t ix[5] = { 9, 0, 1, 2, 3 }; const MTLDrawIndexedPrimitivesIndirectArguments arg = { 4, 4, 1, (int32_t)v0, (uint32_t)n0 }; id<MTLBuffer> ib = [d newBufferWithBytes:ix length:sizeof ix options:0], ab = [d newBufferWithBytes:&arg length:sizeof arg options:0];
    if (how == 2) [en drawIndexedPrimitives:MTLPrimitiveTypePoint indexCount:4 indexType:MTLIndexTypeUInt16 indexBuffer:ib indexBufferOffset:2 instanceCount:4 baseVertex:v0 baseInstance:n0];
    else if (how == 3) [en drawIndexedPrimitives:MTLPrimitiveTypePoint indexType:MTLIndexTypeUInt16 indexBuffer:ib indexBufferOffset:0 indirectBuffer:ab indirectBufferOffset:0];
    else [en drawPrimitives:MTLPrimitiveTypePoint vertexStart:v0 vertexCount:4 instanceCount:4 baseInstance:n0];
    [en endEncoding];
    id<MTLBlitCommandEncoder> bl = [c blitCommandEncoder]; [bl copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(4, 4, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:1024]; [bl endEncoding];
    [c commit]; [c waitUntilCompleted]; int bad = 0; char what[200] = "";
    for (int n = 0; n < 4; n++) for (int i = 0; i < 4; i++) {
        NSUInteger k = step == MTLVertexStepFunctionConstant ? 0 : step == MTLVertexStepFunctionPerInstance ? n0 + n / rate : v0 + i; uint32_t w[4]; decode(m, b + at + off + k * stride, w);
        const uint32_t *g = (const uint32_t *)((const uint8_t *)out.contents + n * 256 + i * 16);
        if (memcmp(g, w, 16) && !bad++) snprintf(what, sizeof what, "vertex %d instance %d got %x %x %x %x, expected %x %x %x %x", i, n, g[0], g[1], g[2], g[3], w[0], w[1], w[2], w[3]);
    }
    if (bad || c.error) { fails++; printf("FAIL %s: %d of 16 wrong, %s; error %ld\n", name, bad, what, (long)c.error.code); }
} }
int main(void) { @autoreleasepool {
    d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; id<MTLLibrary> lib = [d newLibraryWithSource:src options:nil error:&e]; if (!lib) { puts(e.localizedDescription.UTF8String); return 1; }
    const Fmt F[] = { { "short", "vi", MTLVertexFormatShort, 2 }, { "short2", "vi", MTLVertexFormatShort2, 4 }, { "int2", "vi", MTLVertexFormatInt2, 8 }, { "uchar", "vu", MTLVertexFormatUChar, 1 }, { "ushort2", "vu", MTLVertexFormatUShort2, 4 },
        { "uchar4", "vu", MTLVertexFormatUChar4, 4 }, { "uint4", "vu", MTLVertexFormatUInt4, 16 }, { "ushort norm", "vf", MTLVertexFormatUShortNormalized, 2 }, { "ushort2 norm", "vf", MTLVertexFormatUShort2Normalized, 4 },
        { "int2 float", "vc", MTLVertexFormatInt2, 8 }, { "uint4 float", "vc", MTLVertexFormatUInt4, 16 } }; // integers of 32 bits read as floats
    for (size_t k = 0; k < sizeof F / sizeof *F; k++) {
        const NSUInteger O[] = { 0, 4, 8, 1024, 2048 - 16, 2048 - (NSUInteger)(F[k].size + 3) / 4 * 4 };
        for (int o = 0; o < 6; o++) one(lib, F + k, 4, O[o], MTLVertexStepFunctionConstant, 0, o & 1);
        const NSUInteger S[] = { 16, 20, 256, 1024, 2044, 2048, 2052, 4092, 4096, 4100, 8192, 32768, 65532 };
        for (int s = 0; s < 13; s++) for (int o = 0; o < 3; o++) { NSUInteger off = o == 0 ? 0 : o == 1 ? S[s] - (NSUInteger)(F[k].size + 3) / 4 * 4 : S[s] / 8 * 4; if (off + F[k].size > S[s]) continue;
            one(lib, F + k, S[s], off, MTLVertexStepFunctionPerVertex, 1, o & 1); one(lib, F + k, S[s], off, MTLVertexStepFunctionPerInstance, 1 + s % 3, !(o & 1)); }
        const NSUInteger P[] = { 2048, 2052, 4096, 32764, 65532 }; for (int o = 0; o < 5; o++) one(lib, F + k, 4, P[o], MTLVertexStepFunctionConstant, 0, o & 1); // an offset beyond 2047
        for (how = 1; how < 5; how++) for (int s = 0; s < 3; s++) { static const NSUInteger T[] = { 32, 4096, 8200 }; for (int o = 0; o < 2; o++) { const NSUInteger off = o ? T[s] - 16 : 4; one(lib, F + k, T[s], off, MTLVertexStepFunctionPerVertex, 1, o); one(lib, F + k, T[s], off, MTLVertexStepFunctionPerInstance, 1 + s, !o); } }
        how = 0;
    }
    printf("DONE %d cases, %d FAIL\n", cases, fails); return fails != 0;
} }

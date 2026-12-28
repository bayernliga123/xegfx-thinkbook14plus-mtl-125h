// More first uses of textures in reused memory: every colour format, blits into one level or slice, views, kernels, argument buffers, command buffers that are never committed. Where nothing was written there must be zeros. usage: reuse_zero_uses [dry]
#import <Metal/Metal.h>
#include <stdio.h>
static id<MTLDevice> D; static id<MTLCommandQueue> Q; static id<MTLBuffer> Out, Pat, Zero; static id<MTLTexture> Anchor; static int bad, total;
static void run(void (^f)(id<MTLCommandBuffer>)) { id<MTLCommandBuffer> cb = [Q commandBuffer]; f(cb); [cb commit]; [cb waitUntilCompleted]; if (cb.error) { bad++; printf("error %s\n", cb.error.description.UTF8String); } }
static MTLTextureDescriptor *desc(MTLTextureType ty, MTLPixelFormat f, int w, int h, int d, int layers, int mips, MTLStorageMode s, MTLTextureUsage u) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor new]; t.textureType = ty; t.pixelFormat = f; t.width = w; t.height = h; t.depth = d; t.arrayLength = layers; t.mipmapLevelCount = mips; t.storageMode = s; t.usage = u; return t; }
static void dirty(void) { @autoreleasepool { NSMutableArray *a = [NSMutableArray new]; MTLTextureDescriptor *d = desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 512, 480, 1, 1, 1, MTLStorageModePrivate, MTLTextureUsageShaderRead);
    run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; for (int i = 0; i < 12; i++) { id<MTLTexture> t = [D newTextureWithDescriptor:d]; [a addObject:t];
        [e copyFromBuffer:Pat sourceOffset:0 sourceBytesPerRow:2048 sourceBytesPerImage:2048 * 480 sourceSize:MTLSizeMake(512, 480, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; } [e endEncoding]; });
    [a removeAllObjects]; } }
static void check(const char *what, const char *n, size_t c) { total++; if (c) { bad++; if (bad < 80) printf("%s, %s: %zu bytes wrong\n", what, n, c); } }
// Bytes of level l, slice s that differ from v; RGBA8 only.
static size_t differs(id<MTLTexture> t, int l, int s, uint8_t v) { const int w = MAX(1, (int)t.width >> l), h = MAX(1, (int)t.height >> l), z = MAX(1, (int)t.depth >> l); const size_t row = ((size_t)w * 4 + 255) & ~(size_t)255; memset(Out.contents, 0x11, row * h * z);
    run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromTexture:t sourceSlice:s sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, z) toBuffer:Out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * h]; [e endEncoding]; });
    size_t c = 0; const uint8_t *p = Out.contents; for (int k = 0; k < z; k++) for (int y = 0; y < h; y++) for (int x = 0; x < w * 4; x++) c += p[(size_t)k * row * h + y * row + x] != v; return c; }
static void clearpass(id<MTLCommandBuffer> cb, id<MTLTexture> t, int l, int s, MTLLoadAction a, double v) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = t; r.colorAttachments[0].level = l; r.colorAttachments[0].slice = s;
    r.colorAttachments[0].loadAction = a; r.colorAttachments[0].storeAction = MTLStoreActionStore; r.colorAttachments[0].clearColor = MTLClearColorMake(v, v, v, v); [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; }
static void blit(id<MTLCommandBuffer> cb, id<MTLTexture> t, int l, int s, int w, int h) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromBuffer:Pat sourceOffset:0 sourceBytesPerRow:1024 sourceBytesPerImage:1024 * h sourceSize:MTLSizeMake(w, h, 1) toTexture:t destinationSlice:s destinationLevel:l destinationOrigin:MTLOriginMake(0, 0, 0)]; [e endEncoding]; }
int main(int argc, char **argv) { @autoreleasepool { const int dry = argc > 1 && !strcmp(argv[1], "dry"); setvbuf(stdout, NULL, _IONBF, 0); D = MTLCreateSystemDefaultDevice(); Q = [D newCommandQueue];
    Out = [D newBufferWithLength:16 << 20 options:0]; Pat = [D newBufferWithLength:4 << 20 options:0]; memset(Pat.contents, 0xAB, Pat.length); Zero = [D newBufferWithLength:1 << 20 options:0];
    if (dry) { setenv("XG_DRY_RUN", "1", 1); memset(Out.contents, 0xAB, 256); run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e fillBuffer:Out range:NSMakeRange(0, 256) value:7]; [e endEncoding]; });
        if (*(uint8_t *)Out.contents != 0xAB) { printf("refused: this Mesa executes in spite of XG_DRY_RUN\n"); return 3; } fprintf(stderr, "DRY RUN PROVED\n"); }
    Anchor = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 16, 16, 1, 1, 1, MTLStorageModePrivate, MTLTextureUsageShaderRead)];
    const MTLTextureUsage RT = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    // every colour format the driver takes, as a texture and as a target, with and without levels
    static const short FL[] = { 1, 10, 11, 12, 13, 14, 20, 22, 23, 24, 25, 30, 31, 32, 33, 34, 40, 41, 42, 43, 53, 54, 55, 60, 62, 63, 64, 65, 70, 71, 72, 73, 74, 80, 81, 90, 91, 92, 93, 94, 103, 104, 105, 110, 112, 113, 114, 115, 123, 124, 125,
        130, 131, 132, 133, 134, 135, 140, 141, 142, 143, 150, 151, 152, 153, 170, 172, 174, 176, 178, 179, 180, 181, 182, 183, 186, 187, 188, 189, 190, 192, 193, 194, 195, 196, 197, 198, 199, 200, 204, 205, 206, 207, 208, 210, 211, 212, 213, 214, 215, 216, 217, 218, 240, 241, 552, 553, 554, 555 };
    int fm = 0; for (unsigned fi = 0; fi < sizeof FL / sizeof FL[0]; fi++) { @autoreleasepool { const int f = FL[fi]; int took = 0;
        for (int k = 0; k < 6; k++) { dirty(); char n[64]; snprintf(n, sizeof n, "format %d kind %d", f, k); id<MTLTexture> t = [D newTextureWithDescriptor:desc(MTLTextureType2D, f, 128, 64, 1, 1, k & 1 ? 5 : 1, MTLStorageModePrivate, k & 2 ? RT : MTLTextureUsageShaderRead)]; if (!t) continue; took = 1;
            // 4, 5: zeros copied into level 0 only: the smaller levels hold zeros too, made by the driver from level 0 or as in a new texture
            if (k > 3) { const int bc = f >= 130 && f < 240; const size_t row = bc ? (f <= 131 || f == 140 || f == 141 || f == 170 || f == 172 || (f >= 180 && f <= 183) ? 256 : 512) : 2048; run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
                [e copyFromBuffer:Zero sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * 64 sourceSize:MTLSizeMake(128, 64, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [e endEncoding]; }); }
            size_t c = 0; for (int l = 0; l < (k & 1 ? 5 : 1); l++) { const int w = 128 >> l, h = 64 >> l; const size_t row = (size_t)w * 16 < 256 ? 256 : (size_t)w * 16; memset(Out.contents, 0, row * h);
                run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:Out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * h]; [e endEncoding]; });
                const uint8_t *p = Out.contents; for (size_t i = 0; i < row * h; i++) c += p[i] != 0; }
            check(k > 3 ? "zeros into level 0" : "read first", n, c); } fm += took; } }
    printf("%d formats\n", fm); fprintf(stderr, "case formats done\n");
    NSError *er = nil; id<MTLLibrary> L = [D newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; kernel void part(texture2d<float, access::write> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { t.write(float4(1), p); }\n"
        "struct A { texture2d<float> t [[id(0)]]; }; kernel void sum(device uint *o [[buffer(0)]], texture2d<float> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { o[p.y * 64 + p.x] = any(t.read(p) != 0); }\n"
        "kernel void sumarg(device uint *o [[buffer(0)]], constant A &a [[buffer(1)]], uint2 p [[thread_position_in_grid]]) { o[p.y * 64 + p.x] = any(a.t.read(p) != 0); }\n"
        "struct V { float4 p [[position]]; }; vertex V vs(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) }; }\n"
        "struct T { float4 a [[color(0)]], b [[color(1)]]; }; fragment T two(V v [[stage_in]]) { return { float4(1), float4(1) }; }" options:nil error:&er];
    if (!L) { printf("library: %s\n", er.description.UTF8String); return 2; }
    id<MTLComputePipelineState> part = [D newComputePipelineStateWithFunction:[L newFunctionWithName:@"part"] error:&er], sum = [D newComputePipelineStateWithFunction:[L newFunctionWithName:@"sum"] error:&er], sumarg = [D newComputePipelineStateWithFunction:[L newFunctionWithName:@"sumarg"] error:&er];
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [L newFunctionWithName:@"vs"]; pd.fragmentFunction = [L newFunctionWithName:@"two"]; pd.colorAttachments[0].pixelFormat = pd.colorAttachments[1].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> two = [D newRenderPipelineStateWithDescriptor:pd error:&er]; if (!two) { printf("pipeline: %s\n", er.description.UTF8String); return 2; }
    const MTLStorageMode M[] = { MTLStorageModePrivate, MTLStorageModeShared, MTLStorageModeManaged }; const char *MN[] = { "private", "shared", "managed" };
    for (int m = 0; m < (dry ? 1 : 3); m++) for (int rt = 0; rt < 2; rt++) { @autoreleasepool { const MTLTextureUsage u = rt ? RT : MTLTextureUsageShaderRead; char n[64]; snprintf(n, sizeof n, "%s%s", MN[m], rt ? " target" : ""); id<MTLTexture> t;
        // a blit into one level, one slice, a smaller part
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 256, 256, 1, 1, 9, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { blit(cb, t, 2, 0, 64, 64); });
        for (int l = 0; l < 9; l++) check("blit into level 2", n, differs(t, l, 0, l == 2 ? 0xAB : 0));
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2DArray, MTLPixelFormatRGBA8Unorm, 100, 90, 1, 6, 1, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { blit(cb, t, 0, 3, 100, 90); });
        for (int s = 0; s < 6; s++) check("blit into slice 3", n, differs(t, 0, s, s == 3 ? 0xAB : 0));
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureTypeCube, MTLPixelFormatRGBA8Unorm, 64, 64, 1, 1, 1, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { blit(cb, t, 0, 5, 64, 64); });
        for (int s = 0; s < 6; s++) check("blit into face 5", n, differs(t, 0, s, s == 5 ? 0xAB : 0));
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType3D, MTLPixelFormatRGBA8Unorm, 64, 64, 4, 1, 1, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { blit(cb, t, 0, 0, 64, 64); }); check("blit into plane 0 of 4", n, differs(t, 0, 0, 0xAB) == 64 * 64 * 4 * 3 ? 0 : 1);
        // level 0, then generateMipmaps
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 8, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { blit(cb, t, 0, 0, 128, 128); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e generateMipmapsForTexture:t]; [e endEncoding]; });
        for (int l = 0; l < 8; l++) check("generateMipmaps", n, differs(t, l, 0, 0xAB));
        // all levels by blits of one command buffer, last level first
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 8, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { for (int l = 7; l >= 0; l--) blit(cb, t, l, 0, 128 >> l, 128 >> l); });
        for (int l = 0; l < 8; l++) check("all levels by blits", n, differs(t, l, 0, 0xAB));
        // views made before the first use: read, written, drawn through; other format, other levels
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 4, M[m], u | MTLTextureUsagePixelFormatView)]; id<MTLTexture> v = [t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB]; check("read through a view", n, differs(v, 0, 0, 0)); check("read after the view", n, differs(t, 3, 0, 0));
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 4, M[m], u | MTLTextureUsagePixelFormatView)]; v = [t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(1, 2) slices:NSMakeRange(0, 1)]; run(^(id<MTLCommandBuffer> cb) { blit(cb, v, 0, 0, 64, 64); });
        for (int l = 0; l < 4; l++) check("blit through a view of level 1", n, differs(t, l, 0, l == 1 ? 0xAB : 0));
        if (rt) { dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 4, M[m], u | MTLTextureUsagePixelFormatView)]; v = [t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(1, 2) slices:NSMakeRange(0, 1)];
            run(^(id<MTLCommandBuffer> cb) { clearpass(cb, v, 1, 0, MTLLoadActionClear, 1); }); for (int l = 0; l < 4; l++) check("pass through a view", n, differs(t, l, 0, l == 2 ? 0xFF : 0));
            for (int q = 0; q < 3; q++) { const int W = q == 0 ? 48 : 128; dirty(); t = [D newTextureWithDescriptor:desc(q == 2 ? MTLTextureType2DArray : MTLTextureType2D, MTLPixelFormatRGBA8Unorm, W, W, 1, q == 2 ? 3 : 1, 1, M[m], u)]; run(^(id<MTLCommandBuffer> cb) { clearpass(cb, t, 0, q == 2 ? 1 : 0, MTLLoadActionDontCare, 0); });
                for (int s = 0; s < (q == 2 ? 3 : 1); s++) check(q == 0 ? "DontCare 48x48" : q == 1 ? "DontCare 128x128" : "DontCare in an array", n, differs(t, 0, s, 0)); }
            // two levels of one texture in one pass, the first cleared, the second loaded and drawn into; q 1: a target that an earlier one of the same kind left behind
            for (int q = 0; q < 2; q++) { MTLTextureDescriptor *td = desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 4, M[m], u); dirty(); if (q) @autoreleasepool { id<MTLTexture> old = [D newTextureWithDescriptor:td]; run(^(id<MTLCommandBuffer> cb) { for (int l = 0; l < 4; l++) clearpass(cb, old, l, 0, MTLLoadActionClear, .5); }); }
                t = [D newTextureWithDescriptor:td]; run(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; for (int i = 0; i < 2; i++) { r.colorAttachments[i].texture = t; r.colorAttachments[i].level = i; r.colorAttachments[i].loadAction = i ? MTLLoadActionLoad : MTLLoadActionClear; r.colorAttachments[i].storeAction = MTLStoreActionStore; }
                    r.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1); id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:r]; [e setRenderPipelineState:two]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; });
                for (int l = 0; l < 4; l++) check(q ? "two levels in one pass, pooled target" : "two levels in one pass", n, differs(t, l, 0, l < 2 ? 0xFF : 0)); }
            // two levels in two passes of one command buffer, then in two command buffers
            for (int q = 0; q < 2; q++) { dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 8, M[m], u)]; if (q) { run(^(id<MTLCommandBuffer> cb) { clearpass(cb, t, 0, 0, MTLLoadActionClear, 1); }); run(^(id<MTLCommandBuffer> cb) { clearpass(cb, t, 1, 0, MTLLoadActionClear, 1); }); } else run(^(id<MTLCommandBuffer> cb) { clearpass(cb, t, 0, 0, MTLLoadActionClear, 1); clearpass(cb, t, 1, 0, MTLLoadActionClear, 1); });
                for (int l = 0; l < 8; l++) check(q ? "levels in two command buffers" : "levels in two passes", n, differs(t, l, 0, l < 2 ? 0xFF : 0)); } }
        // a kernel writes a corner; a kernel reads it as a binding and through an argument buffer
        dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 1, M[m], u | MTLTextureUsageShaderWrite)];
        run(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:part]; [e setTexture:t atIndex:0]; [e dispatchThreads:MTLSizeMake(32, 32, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; });
        check("a kernel writes a corner", n, differs(t, 0, 0, 0) == 32 * 32 * 4 ? 0 : 1);
        for (int z = 0; z < 4; z++) for (int q = 0; q < 2; q++) { dirty(); MTLTextureDescriptor *sd = desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 64, 64, 1, 1, 1, M[m], u | (z > 1 ? MTLTextureUsagePixelFormatView : 0)); const MTLTextureSwizzleChannels sw = MTLTextureSwizzleChannelsMake(MTLTextureSwizzleBlue, MTLTextureSwizzleGreen, MTLTextureSwizzleRed, MTLTextureSwizzleAlpha);
            if (z == 1) sd.swizzle = sw; t = [D newTextureWithDescriptor:sd]; if (z == 2) t = [t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1) swizzle:sw]; if (z == 3) t = [t newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm]; memset(Out.contents, 0x55, 64 * 64 * 4);
            id<MTLArgumentEncoder> ae = [[L newFunctionWithName:@"sumarg"] newArgumentEncoderWithBufferIndex:1]; id<MTLBuffer> ab = [D newBufferWithLength:ae.encodedLength options:0]; [ae setArgumentBuffer:ab offset:0]; [ae setTexture:t atIndex:0];
            run(^(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:q ? sumarg : sum]; [e setBuffer:Out offset:0 atIndex:0]; if (q) { [e setBuffer:ab offset:0 atIndex:1]; [e useResource:t usage:MTLResourceUsageRead]; } else [e setTexture:t atIndex:0];
                [e dispatchThreads:MTLSizeMake(64, 64, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; });
            size_t c = 0; const uint32_t *p = Out.contents; for (int i = 0; i < 4096; i++) c += p[i] != 0; char w[96]; snprintf(w, sizeof w, "a kernel reads %s%s", (const char *[]){ "it", "one with a swizzle", "a swizzled view", "a view of another format" }[z], q ? " through an argument buffer" : ""); check(w, n, c); }
        // a command buffer that is never committed used it first
        for (int q = 0; q < 3; q++) { if (q == 2 && !rt) continue; dirty(); t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 1, M[m], u)]; @autoreleasepool { id<MTLCommandBuffer> cb = [Q commandBuffer]; if (q == 2) clearpass(cb, t, 0, 0, MTLLoadActionClear, 1); else blit(cb, t, 0, 0, q ? 128 : 64, 128); cb = nil; }
            const size_t c = differs(t, 0, 0, 0); if (q) printf("(limit) %s in a command buffer that is never committed, %s: %zu bytes\n", q == 1 ? "a full blit" : "a clear pass", n, c); else check("a part blitted, never committed", n, c); }
        // four textures of one command buffer: written whole, in part, read, not at all
        dirty(); { id<MTLTexture> a[4]; for (int i = 0; i < 4; i++) a[i] = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 128, 1, 1, 1, M[m], u)]; id<MTLTexture> a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3];
            run(^(id<MTLCommandBuffer> cb) { blit(cb, a0, 0, 0, 128, 128); blit(cb, a1, 0, 0, 128, 64); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromTexture:a2 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 128, 1) toTexture:a0 destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(64, 0, 0)]; [e endEncoding]; });
            check("four textures: whole, then half from an unwritten one", n, differs(a0, 0, 0, 0xAB) == 128 * 64 * 4 ? 0 : 1); check("four textures: a half", n, differs(a1, 0, 0, 0) == 128 * 64 * 4 ? 0 : 1); check("four textures: read", n, differs(a2, 0, 0, 0)); check("four textures: unused", n, differs(a3, 0, 0, 0)); }
        } }
    printf("%d of %d checks wrong: %s\n", bad, total, bad ? "FAIL" : "PASS"); return bad != 0; } }

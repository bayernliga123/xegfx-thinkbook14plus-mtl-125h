// A texture made in memory that another texture had before must hold zeros until something is written. Every format, type, level, slice, storage
// mode; also after a write to a part of it, two command buffers encoded in the other order, and uploads from several threads.
// Full writes must stay, and what was drawn into a surface must survive an upload to a part of it. usage: reuse_zero [dry]   (dry: with a Mesa that only prints the commands, private textures only)
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <stdio.h>
#include <unistd.h>
static id<MTLDevice> D; static id<MTLCommandQueue> Q; static id<MTLBuffer> Out, Pat; static id<MTLTexture> Anchor; static int bad, total;
static void run(void (^f)(id<MTLCommandBuffer>)) { id<MTLCommandBuffer> cb = [Q commandBuffer]; f(cb); [cb commit]; [cb waitUntilCompleted]; if (cb.error) printf("error %s\n", cb.error.description.UTF8String); }
static MTLTextureDescriptor *desc(MTLTextureType ty, MTLPixelFormat f, int w, int h, int d, int layers, int mips, int samples, MTLStorageMode s, MTLTextureUsage u) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor new]; t.textureType = ty; t.pixelFormat = f; t.width = w; t.height = h; t.depth = d; t.arrayLength = layers;
    t.mipmapLevelCount = mips; t.sampleCount = samples; t.storageMode = s; t.usage = u; return t; }
// Fills the pool of small textures with 0xAB and gives all of it back.
static void dirty(void) { @autoreleasepool {
    NSMutableArray *a = [NSMutableArray new];
    MTLTextureDescriptor *d = desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 512, 480, 1, 1, 1, 1, MTLStorageModePrivate, MTLTextureUsageShaderRead);
    run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        for (int i = 0; i < 12; i++) { id<MTLTexture> t = [D newTextureWithDescriptor:d]; [a addObject:t];
            [e copyFromBuffer:Pat sourceOffset:0 sourceBytesPerRow:2048 sourceBytesPerImage:2048 * 480 sourceSize:MTLSizeMake(512, 480, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; }
        [e endEncoding]; });
    [a removeAllObjects]; } }
typedef struct { const char *name; MTLPixelFormat f; int bpp, block; MTLBlitOption opt; int depth; } fmt;
static size_t nonzero(size_t n) { const uint8_t *p = Out.contents; size_t c = 0; for (size_t i = 0; i < n; i++) c += p[i] != 0; return c; }
// Bytes that are not zero in level l, all slices.
static size_t scan(id<MTLTexture> t, fmt f, int l, int s0) {
    const int w = MAX(1, (int)t.width >> l), h = MAX(1, (int)t.height >> l), z = MAX(1, (int)t.depth >> l), n = (int)t.arrayLength * (t.textureType == MTLTextureTypeCube ? 6 : 1);
    const size_t row = ((size_t)(w + f.block - 1) / f.block * f.bpp + 255) & ~(size_t)255, img = row * ((h + f.block - 1) / f.block); size_t c = 0;
    for (int s = s0; s < n; s++) { memset(Out.contents, 0, img * z);
        run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromTexture:t sourceSlice:s sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, z) toBuffer:Out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:img options:f.opt];
            [e endEncoding]; });
        c += nonzero(img * z); }
    return c; }
static void check(const char *what, const char *name, size_t c) { total++; if (c) { bad++; if (bad <= 60 || !strncmp(what, "still", 5)) printf("%s, %s: %zu bytes wrong\n", what, name, c); } }
int main(int argc, char **argv) { @autoreleasepool { const int dry = argc > 1 && !strcmp(argv[1], "dry");
    setvbuf(stdout, NULL, _IONBF, 0);
    D = MTLCreateSystemDefaultDevice(); Q = [D newCommandQueue];
    Out = [D newBufferWithLength:8 << 20 options:MTLResourceStorageModeShared]; Pat = [D newBufferWithLength:4 << 20 options:MTLResourceStorageModeShared]; memset(Pat.contents, 0xAB, Pat.length);
    if (dry) { setenv("XG_DRY_RUN", "1", 1); memset(Out.contents, 0xAB, 256); run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e fillBuffer:Out range:NSMakeRange(0, 256) value:7]; [e endEncoding]; });
        if (*(uint8_t *)Out.contents != 0xAB) { printf("refused: this Mesa executes in spite of XG_DRY_RUN\n"); return 3; } fprintf(stderr, "DRY RUN PROVED\n"); }
    Anchor = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 16, 16, 1, 1, 1, 1, MTLStorageModePrivate, MTLTextureUsageShaderRead)];
    static const fmt F[] = { { "RGBA8", MTLPixelFormatRGBA8Unorm, 4, 1 }, { "BGRA8 sRGB", MTLPixelFormatBGRA8Unorm_sRGB, 4, 1 }, { "R8", MTLPixelFormatR8Unorm, 1, 1 }, { "A8", MTLPixelFormatA8Unorm, 1, 1 }, { "RG16F", MTLPixelFormatRG16Float, 4, 1 },
        { "RGBA16F", MTLPixelFormatRGBA16Float, 8, 1 }, { "RGBA32U", MTLPixelFormatRGBA32Uint, 16, 1 }, { "RGB10A2", MTLPixelFormatRGB10A2Unorm, 4, 1 }, { "RG11B10F", MTLPixelFormatRG11B10Float, 4, 1 },
        { "BC1", MTLPixelFormatBC1_RGBA, 8, 4 }, { "BC7", MTLPixelFormatBC7_RGBAUnorm, 16, 4 }, { "D32", MTLPixelFormatDepth32Float, 4, 1, 0, 1 }, { "D16", MTLPixelFormatDepth16Unorm, 2, 1, 0, 1 }, { "S8", MTLPixelFormatStencil8, 1, 1, 0, 1 },
        { "D32S8 depth", MTLPixelFormatDepth32Float_Stencil8, 4, 1, MTLBlitOptionDepthFromDepthStencil, 1 }, { "D32S8 stencil", MTLPixelFormatDepth32Float_Stencil8, 1, 1, MTLBlitOptionStencilFromDepthStencil, 1 } };
    static const struct { const char *name; MTLTextureType ty; int w, h, d, layers, mips; } S[] = { { "2D", MTLTextureType2D, 200, 180, 1, 1, 1 }, { "2D small", MTLTextureType2D, 20, 12, 1, 1, 1 }, { "2D levels", MTLTextureType2D, 256, 256, 1, 1, 9 },
        { "array", MTLTextureType2DArray, 128, 96, 1, 5, 3 }, { "cube", MTLTextureTypeCube, 64, 64, 1, 1, 7 }, { "3D", MTLTextureType3D, 64, 48, 12, 1, 3 }, { "1D", MTLTextureType1D, 512, 1, 1, 1, 1 } };
    const MTLStorageMode M[] = { MTLStorageModePrivate, MTLStorageModeShared, MTLStorageModeManaged }; const char *MN[] = { "private", "shared", "managed" };
    for (int m = 0; m < (dry ? 1 : 3); m++) for (unsigned s = 0; s < sizeof S / sizeof S[0]; s++) for (unsigned f = 0; f < sizeof F / sizeof F[0]; f++) for (int rt = 0; rt < 2; rt++) { @autoreleasepool {
        const BOOL flat = S[s].ty == MTLTextureType3D || S[s].ty == MTLTextureType1D;
        if ((F[f].depth && flat) || (F[f].block > 1 && (rt || flat)) || (F[f].depth && !rt)) continue;
        if (rt && S[s].ty == MTLTextureType1D) continue;
        char n[96]; snprintf(n, sizeof n, "%s %s %s%s", S[s].name, F[f].name, MN[m], rt ? " target" : "");
        MTLTextureDescriptor *d = desc(S[s].ty, F[f].f, S[s].w, S[s].h, S[s].d, S[s].layers, S[s].mips, 1, M[m], MTLTextureUsageShaderRead | (rt ? MTLTextureUsageRenderTarget : 0));
        dirty();
        id<MTLTexture> a = [D newTextureWithDescriptor:d], b = [D newTextureWithDescriptor:d], p = [D newTextureWithDescriptor:d], w = [D newTextureWithDescriptor:d];
        if (!a || !b || !p || !w) { printf("%s: no texture\n", n); bad++; continue; }
        size_t c = 0; for (int l = 0; l < S[s].mips; l++) c += scan(a, F[f], l, 0); check("read first", n, c);
        const int bl = F[f].block; const size_t row = (size_t)(S[s].w + bl - 1) / bl * F[f].bpp, img = row * ((S[s].h + bl - 1) / bl);
        if (M[m] != MTLStorageModePrivate && !F[f].depth) {
            memset(Out.contents, 0x77, img); [b getBytes:Out.contents bytesPerRow:row bytesPerImage:img fromRegion:MTLRegionMake3D(0, 0, 0, S[s].w, S[s].h, 1) mipmapLevel:0 slice:0]; check("getBytes first", n, nonzero(img));
            [p replaceRegion:MTLRegionMake3D(0, 0, 0, 4, S[s].h > 4 ? 4 : 1, 1) mipmapLevel:0 slice:0 withBytes:Pat.contents bytesPerRow:row bytesPerImage:img];
            c = scan(p, F[f], 0, 0); check("a corner written", n, c > (size_t)(16 / bl / bl) * F[f].bpp ? c : 0);
            [w replaceRegion:MTLRegionMake3D(0, 0, 0, S[s].w, S[s].h, S[s].d) mipmapLevel:0 slice:0 withBytes:Pat.contents bytesPerRow:row bytesPerImage:img];
            size_t rest = 0; for (int l = 1; l < S[s].mips; l++) rest += F[f].bpp == 4 && S[s].ty == MTLTextureType2D ? 0 : scan(w, F[f], l, 0); // the driver itself fills the levels of a 2D texture
            if (S[s].layers > 1 || S[s].ty == MTLTextureTypeCube) rest += scan(w, F[f], 0, 1);
            if (F[f].bpp != 1 || S[s].mips == 1) check("the rest after level 0", n, rest);
            c = scan(w, F[f], 0, 0); check("level 0 stays", n, c == img * S[s].d ? 0 : c ? (c > img * S[s].d ? c : img * S[s].d - c) : 1);
        } else if (rt) {
            // a pass clears one level of one slice; the rest must be zero
            run(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; const int l = S[s].mips > 1;
                if (F[f].depth) { const BOOL st = F[f].f == MTLPixelFormatStencil8 || F[f].opt == MTLBlitOptionStencilFromDepthStencil;
                    if (st) { r.stencilAttachment.texture = w; r.stencilAttachment.level = l; r.stencilAttachment.loadAction = MTLLoadActionClear; r.stencilAttachment.storeAction = MTLStoreActionStore; r.stencilAttachment.clearStencil = 0; }
                    else { r.depthAttachment.texture = w; r.depthAttachment.level = l; r.depthAttachment.loadAction = MTLLoadActionClear; r.depthAttachment.storeAction = MTLStoreActionStore; r.depthAttachment.clearDepth = 0; } }
                else { r.colorAttachments[0].texture = w; r.colorAttachments[0].level = l; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; r.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0); }
                [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; });
            fmt g = F[f]; c = 0; for (int l = 0; l < S[s].mips; l++) c += scan(w, g, l, 0);
            if (g.opt) { g.opt = g.opt == MTLBlitOptionDepthFromDepthStencil ? MTLBlitOptionStencilFromDepthStencil : MTLBlitOptionDepthFromDepthStencil; g.bpp = g.bpp == 4 ? 1 : 4; for (int l = 0; l < S[s].mips; l++) c += scan(w, g, l, 0); }
            check("the rest after a pass", n, c);
            // loadAction Load on a new texture
            run(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
                if (F[f].depth) { MTLRenderPassAttachmentDescriptor *x = F[f].f == MTLPixelFormatStencil8 ? (id)r.stencilAttachment : (id)r.depthAttachment; x.texture = b; x.loadAction = MTLLoadActionLoad; x.storeAction = MTLStoreActionStore; }
                else { r.colorAttachments[0].texture = b; r.colorAttachments[0].loadAction = MTLLoadActionLoad; r.colorAttachments[0].storeAction = MTLStoreActionStore; }
                [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; });
            check("loaded by a pass", n, scan(b, F[f], 0, 0));
        } } }
    // multisample targets: Load, then resolve
    for (int m = 0; m < 2; m++) for (int k = 2; k <= 4; k += 2) { @autoreleasepool { dirty();
        id<MTLTexture> a = [D newTextureWithDescriptor:desc(MTLTextureType2DMultisample, MTLPixelFormatRGBA8Unorm, 128, 100, 1, 1, 1, k, m ? MTLStorageModeShared : MTLStorageModePrivate, MTLTextureUsageRenderTarget)];
        id<MTLTexture> r1 = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 128, 100, 1, 1, 1, 1, MTLStorageModePrivate, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead)];
        run(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = a; r.colorAttachments[0].resolveTexture = r1; r.colorAttachments[0].loadAction = MTLLoadActionLoad;
            r.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; });
        check("multisample", m ? "shared" : "private", scan(r1, F[0], 0, 0)); } }
    // encoded first, committed last: must see what the other command buffer wrote
    for (int m = 0; m < 3; m++) for (int part = 0; part < 2; part++) { @autoreleasepool { dirty();
        const int W = 128, H = 128, w = part ? 64 : 128; const size_t row = 512;
        id<MTLTexture> t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, W, H, 1, 1, 1, 1, M[m], MTLTextureUsageShaderRead)];
        id<MTLCommandBuffer> late = [Q commandBuffer]; id<MTLBlitCommandEncoder> e = [late blitCommandEncoder];
        [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:Out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * H]; [e endEncoding];
        run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> g = [cb blitCommandEncoder];
            [g copyFromBuffer:Pat sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * H sourceSize:MTLSizeMake(w, H, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [g endEncoding]; });
        [late commit]; [late waitUntilCompleted];
        size_t c = 0; const uint8_t *p = Out.contents; for (int y = 0; y < H; y++) for (size_t x = 0; x < row; x++) c += p[y * row + x] != (x < (size_t)w * 4 ? 0xAB : 0);
        check(part ? "other order, a part" : "other order", MN[m], c); } }
    // four threads write a quarter each of new textures
    for (int k = 0; k < 40; k++) { @autoreleasepool { if (!(k % 8)) dirty();
        const int W = 256, H = 256; const size_t row = 1024; id<MTLTexture> t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, W, H, 1, 1, 1, 1, MTLStorageModeShared, MTLTextureUsageShaderRead)];
        dispatch_apply(4, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { [t replaceRegion:MTLRegionMake2D(i % 2 * 128, i / 2 * 128, 128, k & 1 ? 128 : 100) mipmapLevel:0 withBytes:Pat.contents bytesPerRow:row]; });
        memset(Out.contents, 0x55, row * H); [t getBytes:Out.contents bytesPerRow:row fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];
        size_t c = 0; const uint8_t *p = Out.contents; for (int y = 0; y < H; y++) for (size_t x = 0; x < row; x++) c += p[y * row + x] != (y % 128 < (k & 1 ? 128 : 100) ? 0xAB : 0);
        check("four threads", "256x256", c); } }
    // a surface the driver keeps in an image of its own (odd row length): drawn, then a corner uploaded: the drawing stays around the corner
    for (int k = 0; k < 8; k++) { @autoreleasepool { dirty(); const int W = 100, H = 80; const size_t row = 512;
        IOSurfaceRef sf = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth:@(W), (id)kIOSurfaceHeight:@(H), (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfaceBytesPerRow:@(k & 1 ? 448 : W * 4 + 2), (id)kIOSurfacePixelFormat:@((unsigned)'BGRA')});
        id<MTLTexture> t = sf ? [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatBGRA8Unorm, W, H, 1, 1, 1, 1, k & 2 ? MTLStorageModeManaged : MTLStorageModeShared, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget) iosurface:sf plane:0] : nil;
        if (!t) { printf("surface: no texture\n"); bad++; if (sf) CFRelease(sf); continue; }
        run(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = t; r.colorAttachments[0].loadAction = MTLLoadActionClear;
            r.colorAttachments[0].storeAction = MTLStoreActionStore; r.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1); [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; });
        for (int j = 0; j < 1 + (k >> 2); j++) [t replaceRegion:MTLRegionMake2D(j * 16, 0, 16, 16) mipmapLevel:0 withBytes:Pat.contents bytesPerRow:64];
        run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:Out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * H]; [e endEncoding]; });
        size_t c = 0; const uint8_t *p = Out.contents; for (int y = 0; y < H; y++) for (int x = 0; x < W * 4; x++) c += p[y * row + x] != (y < 16 && x < 64 * (1 + (k >> 2)) ? 0xAB : 0xFF);
        check("a surface drawn, then a corner uploaded", k & 1 ? "even rows" : "odd rows", c); t = nil; CFRelease(sf); } }
    // the clear must not keep a texture alive: every first use, then let go
    for (int k = 0; k < 5; k++) for (int m = 0; m < 3; m++) { __weak id gone = nil; if (M[m] == MTLStorageModePrivate && k < 2) continue;
        @autoreleasepool { dirty(); id<MTLTexture> t = [D newTextureWithDescriptor:desc(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, 256, 256, 1, 1, k == 1 ? 9 : 1, 1, M[m], MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget)]; gone = t;
            if (k < 2) for (int l = 0; l < (k ? 9 : 1); l++) [t replaceRegion:MTLRegionMake2D(0, 0, k ? 256 >> l : 16, k ? 256 >> l : 16) mipmapLevel:l withBytes:Pat.contents bytesPerRow:1024];
            else if (k < 4) run(^(id<MTLCommandBuffer> cb) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; const int n = k == 2 ? 256 : 16;
                [e copyFromBuffer:Pat sourceOffset:0 sourceBytesPerRow:1024 sourceBytesPerImage:1024 * n sourceSize:MTLSizeMake(n, n, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [e endEncoding]; });
            else run(^(id<MTLCommandBuffer> cb) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = t; r.colorAttachments[0].loadAction = MTLLoadActionLoad;
                r.colorAttachments[0].storeAction = MTLStoreActionStore; [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; }); }
        for (int w = 0; w < 100 && gone; w++) usleep(10000);
        const char *K[] = { "still alive after a corner upload", "still alive after uploads to all levels", "still alive after a full blit", "still alive after a corner blit", "still alive after a Load pass" };
        check(K[k], MN[m], gone != nil); }
    printf("%d of %d checks wrong: %s\n", bad, total, bad ? "FAIL" : "PASS"); return bad != 0; } }

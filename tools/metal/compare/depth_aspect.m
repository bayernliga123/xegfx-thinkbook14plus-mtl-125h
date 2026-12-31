// depth_aspect: copies between depth/stencil textures and buffers with every blit option, also options that name a part the format does not have a second one of
// ("depth from depth-stencil" on a texture with depth only: browsers do that). Formats x options x layer/level x private/shared buffer, both directions.
#import <Metal/Metal.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; int cases = 0, fails = 0;
    const struct { const char *n; MTLPixelFormat f; int depth, stencil; } F[] = { { "depth16", MTLPixelFormatDepth16Unorm, 2, 0 }, { "depth32f", MTLPixelFormatDepth32Float, 4, 0 }, { "stencil8", MTLPixelFormatStencil8, 0, 1 }, { "depth32f+s8", MTLPixelFormatDepth32Float_Stencil8, 4, 1 } };
    for (int f = 0; f < 4; f++) for (int part = 0; part < 2; part++) for (int named = 0; named < 2; named++) for (int size = 0; size < 3; size++) for (int layer = 0; layer < 2; layer++) for (int level = 0; level < 2; level++) @autoreleasepool {
        if (part ? !F[f].stencil : !F[f].depth) continue; if (!named && F[f].depth && F[f].stencil) continue; // both parts at once have their own layout
        const NSUInteger W[] = { 2, 8, 65 }, w = MAX(1u, W[size] >> level), bpp = part ? 1 : F[f].depth, row = (w * bpp + 255) & ~255ull; const MTLBlitOption opt = !named ? MTLBlitOptionNone : part ? MTLBlitOptionStencilFromDepthStencil : MTLBlitOptionDepthFromDepthStencil;
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:F[f].f width:W[size] height:W[size] mipmapped:NO]; t.mipmapLevelCount = 2; t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate; t.textureType = MTLTextureType2DArray; t.arrayLength = 2; id<MTLTexture> x = [d newTextureWithDescriptor:t];
        for (int way = 0; way < 2; way++) { cases++; // 0: cleared by a pass, then read; 1: written from a buffer with the option, then read
            id<MTLBuffer> out = [d newBufferWithLength:row * w options:MTLResourceStorageModePrivate], sh = [d newBufferWithLength:row * w options:MTLResourceStorageModeShared], in = [d newBufferWithLength:row * w options:MTLResourceStorageModeShared]; memset(sh.contents, 0xEE, row * w);
            for (NSUInteger y = 0; y < w; y++) for (NSUInteger c = 0; c < w; c++) { uint8_t *p = (uint8_t *)in.contents + y * row + c * bpp; if (part) *p = (uint8_t)(3 + y * 7 + c); else if (bpp == 2) *(uint16_t *)p = (uint16_t)(1000 + y * 131 + c * 7); else *(float *)p = (float)(y * w + c) / 8192.0f; }
            id<MTLCommandBuffer> c = [q commandBuffer]; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
            if (F[f].depth) { r.depthAttachment.texture = x; r.depthAttachment.slice = layer; r.depthAttachment.level = level; r.depthAttachment.loadAction = MTLLoadActionClear; r.depthAttachment.storeAction = MTLStoreActionStore; r.depthAttachment.clearDepth = 1; }
            if (F[f].stencil) { r.stencilAttachment.texture = x; r.stencilAttachment.slice = layer; r.stencilAttachment.level = level; r.stencilAttachment.loadAction = MTLLoadActionClear; r.stencilAttachment.storeAction = MTLStoreActionStore; r.stencilAttachment.clearStencil = 0x5A; }
            [[c renderCommandEncoderWithDescriptor:r] endEncoding]; id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
            if (way) [b copyFromBuffer:in sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * w sourceSize:MTLSizeMake(w, w, 1) toTexture:x destinationSlice:layer destinationLevel:level destinationOrigin:MTLOriginMake(0, 0, 0) options:opt];
            [b copyFromTexture:x sourceSlice:layer sourceLevel:level sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, w, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * w options:opt];
            [b copyFromBuffer:out sourceOffset:0 toBuffer:sh destinationOffset:0 size:row * w]; [b endEncoding]; [c commit]; [c waitUntilCompleted];
            int bad = 0; char first[80] = ""; for (NSUInteger y = 0; y < w; y++) for (NSUInteger k = 0; k < w; k++) { const uint8_t *g = (uint8_t *)sh.contents + y * row + k * bpp, *e = (uint8_t *)in.contents + y * row + k * bpp; const float one = 1; const uint16_t full = 65535; const uint8_t st = 0x5A; const void *want = way ? (const void *)e : part ? (const void *)&st : bpp == 2 ? (const void *)&full : (const void *)&one;
                if (memcmp(g, want, bpp)) { if (!bad++) { uint32_t gv = 0, wv = 0; memcpy(&gv, g, bpp); memcpy(&wv, want, bpp); snprintf(first, sizeof first, "at %lu,%lu got %#x, expected %#x", (unsigned long)k, (unsigned long)y, gv, wv); } } }
            if (bad || c.error) { fails++; printf("FAIL %-11s %s, %s, %lux%lu layer %d level %d, %s: %d wrong, %s; error %ld\n", F[f].n, part ? "stencil" : "depth", named ? "option named" : "no option", (unsigned long)W[size], (unsigned long)W[size], layer, level, way ? "written from a buffer" : "cleared", bad, first, (long)c.error.code); }
        } }
    printf("DONE %d cases, %d FAIL\n", cases, fails); return fails != 0;
} }

// Random first uses and writes of small textures from several threads, each with a queue of its own; the memory is reused all the time. Every byte is compared
// with a model on the CPU (zeros until written). The driver fills the smaller levels after a full write to level 0 until somebody wrote one of them or a shader may: textures with levels
// here allow shader writes or get their first write into a smaller level. usage: stress [seed] [textures for each thread] [threads]
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
static id<MTLDevice> D; static _Atomic int bad, made; static _Atomic long opsdone;
typedef struct { MTLPixelFormat f; int bpp, bl; int rt; } fmt; static const fmt F[] = { { MTLPixelFormatRGBA8Unorm, 4, 1, 1 }, { MTLPixelFormatR8Unorm, 1, 1, 1 }, { MTLPixelFormatRGBA16Float, 8, 1, 0 }, { MTLPixelFormatBC1_RGBA, 8, 4, 0 }, { MTLPixelFormatBC7_RGBAUnorm, 16, 4, 0 }, { MTLPixelFormatRGBA32Uint, 16, 1, 0 }, { MTLPixelFormatRG16Uint, 4, 1, 0 } };
static unsigned rnd(unsigned long long *s) { *s = *s * 6364136223846793005ull + 1442695040888963407ull; return (unsigned)(*s >> 33); }
static int R(unsigned long long *s, int a, int b) { return a + (int)(rnd(s) % (unsigned)(b - a + 1)); }
static void worker(int me, unsigned long long seed, int n) { @autoreleasepool { unsigned long long s = seed * 1000003 + me * 7919 + 1; for (int i = 0; i < 9; i++) rnd(&s); id<MTLCommandQueue> Q = [D newCommandQueue]; id<MTLBuffer> up = [D newBufferWithLength:4 << 20 options:0], out = [D newBufferWithLength:4 << 20 options:0]; uint8_t *src = malloc(4 << 20);
    for (int it = 0; it < n && !(bad > 20); it++) @autoreleasepool { const fmt f = F[R(&s, 0, 6)]; const int array = R(&s, 0, 3) == 0, layers = array ? R(&s, 2, 4) : 1; int w = R(&s, 1, 90) * 4, h = R(&s, 1, 70) * 4; if (R(&s, 0, 5) == 0) { w = R(&s, 1, 8) * 4; h = R(&s, 1, 8) * 4; }
        const int fill = f.bpp == 4 && f.f == MTLPixelFormatRGBA8Unorm; int mips = !array && (fill || f.f == MTLPixelFormatR8Unorm) ? 1 : R(&s, 0, 1) ? 1 : R(&s, 1, 3); while (f.bl > 1 && mips > 1 && ((w >> (mips - 1)) % 4 || (h >> (mips - 1)) % 4)) mips--; while (mips > 1 && (!(w >> (mips - 1)) || !(h >> (mips - 1)))) mips--;
        const MTLStorageMode sm = (MTLStorageMode[]){ MTLStorageModePrivate, MTLStorageModeShared, MTLStorageModeManaged }[R(&s, 0, 2)];
        MTLTextureDescriptor *d = [MTLTextureDescriptor new]; d.textureType = array ? MTLTextureType2DArray : MTLTextureType2D; d.pixelFormat = f.f; d.width = w; d.height = h; d.arrayLength = layers; d.mipmapLevelCount = mips; d.storageMode = sm; d.usage = MTLTextureUsageShaderRead | (f.rt && R(&s, 0, 1) ? MTLTextureUsageRenderTarget : 0);
        const int sw = mips > 1 && f.bl == 1 && R(&s, 0, 1); if (sw) d.usage |= MTLTextureUsageShaderWrite;
        id<MTLTexture> t = [D newTextureWithDescriptor:d]; if (!t) { printf("no texture\n"); bad++; continue; } made++;
        uint8_t *m[3][4]; size_t row[3], rows[3]; for (int l = 0; l < mips; l++) { row[l] = (size_t)((w >> l) + f.bl - 1) / f.bl * f.bpp; rows[l] = ((h >> l) + f.bl - 1) / f.bl; for (int a = 0; a < layers; a++) m[l][a] = calloc(row[l], rows[l]); }
        char hist[400] = ""; id<MTLCommandBuffer> cb = nil, last = nil; int ops = R(&s, 0, 4); size_t uo = 0;
        for (int o = 0; o < ops; o++) { opsdone++; const int l = !o && mips > 1 && !sw ? R(&s, 1, mips - 1) : R(&s, 0, mips - 1), a = R(&s, 0, layers - 1), lw = w >> l, lh = h >> l; int whole = R(&s, 0, 2) == 0; int x = 0, y = 0, cw = lw, ch = lh;
            if (!whole) { x = R(&s, 0, (lw - 1) / f.bl) * f.bl; y = R(&s, 0, (lh - 1) / f.bl) * f.bl; cw = R(&s, 1, (lw - x + f.bl - 1) / f.bl) * f.bl; ch = R(&s, 1, (lh - y + f.bl - 1) / f.bl) * f.bl; if (cw > lw - x) cw = lw - x; if (ch > lh - y) ch = lh - y; }
            const size_t br = (size_t)(cw + f.bl - 1) / f.bl * f.bpp, bh = (ch + f.bl - 1) / f.bl; int k = R(&s, 0, 3); if (k == 0 && sm == MTLStorageModePrivate) k = 1; if (k >= 2 && !(d.usage & MTLTextureUsageRenderTarget)) k = 1;
            uint8_t v = (uint8_t)R(&s, 1, 255); int used = 1;
            if (k == 0) { if (cb) { [cb commit]; last = cb; cb = nil; } [last waitUntilCompleted]; for (size_t i = 0; i < br * bh; i++) src[i] = (uint8_t)(v + i * 7); [t replaceRegion:MTLRegionMake2D(x, y, cw, ch) mipmapLevel:l slice:a withBytes:src bytesPerRow:br bytesPerImage:br * bh];
                for (size_t r = 0; r < bh; r++) memcpy(m[l][a] + (y / f.bl + r) * row[l] + x / f.bl * f.bpp, src + r * br, br); }
            else if (k == 1) { const size_t al = (br + 255) & ~(size_t)255, need = al * bh; if (uo + need > up.length) { used = 0; } else { if (!cb) cb = [Q commandBuffer]; uint8_t *p = (uint8_t *)up.contents + uo; for (size_t r = 0; r < bh; r++) { for (size_t i = 0; i < br; i++) p[r * al + i] = (uint8_t)(v + r * 3 + i); memcpy(m[l][a] + (y / f.bl + r) * row[l] + x / f.bl * f.bpp, p + r * al, br); }
                id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromBuffer:up sourceOffset:uo sourceBytesPerRow:al sourceBytesPerImage:need sourceSize:MTLSizeMake(cw, ch, 1) toTexture:t destinationSlice:a destinationLevel:l destinationOrigin:MTLOriginMake(x, y, 0)]; [e endEncoding]; uo = (uo + need + 255) & ~(size_t)255; } }
            else { if (!cb) cb = [Q commandBuffer]; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = t; r.colorAttachments[0].level = l; r.colorAttachments[0].slice = a; r.colorAttachments[0].storeAction = MTLStoreActionStore; r.colorAttachments[0].loadAction = k == 2 ? MTLLoadActionClear : MTLLoadActionLoad;
                r.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1); [[cb renderCommandEncoderWithDescriptor:r] endEncoding]; if (k == 2) memset(m[l][a], 0xFF, row[l] * rows[l]); }
            snprintf(hist + strlen(hist), sizeof hist - strlen(hist), " %s%s l%d s%d %d,%d %dx%d;", used ? "" : "(skipped) ", (const char *[]){ "upload", "blit", "clear", "load" }[k], l, a, x, y, cw, ch);
            if (cb && R(&s, 0, 2) == 0) { [cb commit]; last = cb; cb = nil; }
            if (R(&s, 0, 9) == 0) { id<MTLCommandBuffer> z = [Q commandBuffer]; id<MTLBlitCommandEncoder> e = [z blitCommandEncoder]; [e copyFromTexture:t sourceSlice:a sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(lw, lh, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:(row[l] + 255) & ~(size_t)255 destinationBytesPerImage:0]; [e endEncoding]; z = nil; } }  // never committed
        if (cb) { [cb commit]; last = cb; } [last waitUntilCompleted];
        for (int l = 0; l < mips; l++) for (int a = 0; a < layers; a++) { const size_t al = (row[l] + 255) & ~(size_t)255; size_t c = 0, first = 0; const uint8_t *p; size_t pr;
            if (sm != MTLStorageModePrivate && R(&s, 0, 1)) { [t getBytes:src bytesPerRow:row[l] bytesPerImage:row[l] * rows[l] fromRegion:MTLRegionMake2D(0, 0, w >> l, h >> l) mipmapLevel:l slice:a]; p = src; pr = row[l]; }
            else { id<MTLCommandBuffer> z = [Q commandBuffer]; id<MTLBlitCommandEncoder> e = [z blitCommandEncoder]; [e copyFromTexture:t sourceSlice:a sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w >> l, h >> l, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:al destinationBytesPerImage:al * rows[l]]; [e endEncoding]; [z commit]; [z waitUntilCompleted]; p = out.contents; pr = al; }
            for (size_t r = 0; r < rows[l]; r++) for (size_t i = 0; i < row[l]; i++) if (p[r * pr + i] != m[l][a][r * row[l] + i]) { if (!c) first = r * row[l] + i; c++; }
            if (c) { bad++; printf("thread %d texture %d: format %d %dx%d levels %d slices %d storage %d usage %d, level %d slice %d: %zu bytes wrong, first at %zu;%s\n", me, it, (int)f.f, w, h, mips, layers, (int)sm, (int)d.usage, l, a, c, first, hist); } }
        for (int l = 0; l < mips; l++) for (int a = 0; a < layers; a++) free(m[l][a]); }
    free(src); } }
int main(int c, char **v) { @autoreleasepool { setvbuf(stdout, NULL, _IONBF, 0); D = MTLCreateSystemDefaultDevice(); const unsigned long long seed = c > 1 ? atoll(v[1]) : 1; const int n = c > 2 ? atoi(v[2]) : 250, th = c > 3 ? atoi(v[3]) : 6;
    dispatch_apply(th, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { worker((int)i, seed, n); });
    printf("seed %llu: %d textures, %ld writes, %d wrong: %s\n", seed, made, opsdone, bad, bad ? "FAIL" : "PASS"); return bad != 0; } }

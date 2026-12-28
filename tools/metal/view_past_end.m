// A linear texture over a buffer may run past the end of that buffer (WindowServer and iconservicesagent do that). What it shows there must be
// zeros, never bytes of a buffer that was released before. Buffers of our own (spare page) in shared, managed and private memory, larger
// overruns and no-copy buffers (stand-in).
#import <Metal/Metal.h>
#include <stdio.h>
#include <sys/mman.h>
static id<MTLDevice> D; static id<MTLCommandQueue> Q; static id<MTLBuffer> Out; static int bad, total;
static void fill(id<MTLBuffer> b, uint8_t v) { if (b.storageMode == MTLStorageModePrivate) { id<MTLCommandBuffer> cb = [Q commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e fillBuffer:b range:NSMakeRange(0, b.length) value:v]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; }
    else { memset(b.contents, v, b.length); if (b.storageMode == MTLStorageModeManaged) [b didModifyRange:NSMakeRange(0, b.length)]; } }
static void dirty(MTLResourceOptions o) { @autoreleasepool { NSMutableArray *a = [NSMutableArray new];
    for (int i = 0; i < 48; i++) { id<MTLBuffer> b = [D newBufferWithLength:(64 << 10) << (i % 5) options:o]; fill(b, 0xAB); [a addObject:b]; } } }
static void one(const char *what, id<MTLBuffer> b, size_t off, int w, int h, size_t bpr) { @autoreleasepool {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO]; d.storageMode = b.storageMode; d.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> t = [b newTextureWithDescriptor:d offset:off bytesPerRow:bpr]; total++;
    if (!t) { bad++; printf("%s: no texture\n", what); return; }
    const size_t row = (size_t)w * 4; memset(Out.contents, 0, row * h);
    id<MTLCommandBuffer> cb = [Q commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:Out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * h];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    size_t old = 0, lost = 0, past = 0; const uint8_t *p = Out.contents;
    for (int y = 0; y < h; y++) for (size_t x = 0; x < row; x++) { const size_t at = off + y * bpr + x; const uint8_t v = p[y * row + x]; if (at < b.length) lost += v != 0x5A; else { past++; old += v != 0; } }
    if (!past) { bad++; printf("%s: the test does not run past the end\n", what); }
    if (old || lost || cb.error) { bad++; printf("%s: %zu of %zu bytes past the end are old, %zu bytes of the buffer are wrong\n", what, old, past, lost); } } }
int main(void) { @autoreleasepool { setvbuf(stdout, NULL, _IONBF, 0); D = MTLCreateSystemDefaultDevice(); Q = [D newCommandQueue]; Out = [D newBufferWithLength:8 << 20 options:MTLResourceStorageModeShared];
    static const size_t L[] = { 16384, 65536, 262144, 1 << 20 };
    for (int r = 0; r < 3; r++) for (unsigned k = 0; k < sizeof L / sizeof L[0]; k++) { char n[96];
        for (int kind = 0; kind < 5; kind++) for (int o = 0; o < 2; o++) { const MTLResourceOptions so = kind == 3 ? MTLResourceStorageModePrivate : kind == 4 ? MTLResourceStorageModeManaged : MTLResourceStorageModeShared; dirty(so); @autoreleasepool {
            void *m = NULL; id<MTLBuffer> b;
            if (kind == 2) { m = mmap(NULL, L[k], PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); b = [D newBufferWithBytesNoCopy:m length:L[k] options:MTLResourceStorageModeShared deallocator:nil]; }
            else b = [D newBufferWithLength:L[k] options:so];
            if (!b) { printf("no buffer\n"); return 1; }
            fill(b, 0x5A);
            const size_t off = o ? 4096 : 0, bpr = 1024, over = kind == 1 ? 9216 : 4096; const int h = (int)((L[k] - off + over) / bpr);
            snprintf(n, sizeof n, "%s, %zu bytes, offset %zu, round %d", (const char *[]){ "one page over", "nine KB over", "no-copy, one page over", "private, one page over", "managed, one page over" }[kind], L[k], off, r);
            one(n, b, off, 256, h, bpr); b = nil; if (m) munmap(m, L[k]); } } }
    printf("%d of %d checks wrong: %s\n", bad, total, bad ? "FAIL" : "PASS"); return bad != 0; } }

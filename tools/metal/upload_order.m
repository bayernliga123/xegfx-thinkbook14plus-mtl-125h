// The CPU writes a texture after a command buffer that uses it was encoded and before it is committed: the command buffer must see it.
#define CASE "upload_order"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
static int bad, ran;
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; dry();
    static uint32_t A[65536], B[65536]; for (int i = 0; i < 65536; i++) { A[i] = 0xff000000u | i * 7; B[i] = 0xff800000u | i * 5; }
    id<MTLBuffer> src = [dev newBufferWithBytes:B length:sizeof B options:MTLResourceStorageModeShared]; REQUIRE(src);
    static const char *hn[] = { "all by the CPU, copied out", "left half by the CPU, right half by the buffer", "level 0 by the CPU, level 1 by the buffer", "all by the CPU twice", "left half by the CPU, the buffer loads it in a pass" };
    for (int usage = 0; usage < 2; usage++) for (int size = 16; size <= 256; size *= 4) for (int how = 0; how < 5; how++) { if (how == 4 && !usage) continue; for (int after = 0; after < 2; after++) @autoreleasepool {
        int wrong = 0; uint32_t w1 = 0, g1 = 0;
        for (int r = 0; r < (getenv("DRY") ? 1 : 8); r++) @autoreleasepool {
            MTLTextureDescriptor *d = target(size, size); d.storageMode = MTLStorageModeShared; if (!usage) d.usage = MTLTextureUsageShaderRead; if (how == 2) d.mipmapLevelCount = 2;
            id<MTLTexture> t = texture(d); id<MTLBuffer> out = shared(size * size * 4 + 65536); const NSUInteger row = MAX(256, size * 4), h = size / 2;
            void (^cpu)(void) = ^{
                if (how == 3) [t replaceRegion:MTLRegionMake2D(0, 0, size, size) mipmapLevel:0 withBytes:B bytesPerRow:size * 4];
                [t replaceRegion:MTLRegionMake2D(0, 0, how == 1 || how == 4 ? h : size, size) mipmapLevel:0 withBytes:A bytesPerRow:size * 4]; };
            if (!after) cpu();
            id<MTLCommandBuffer> a = command(queue);
            if (how == 4) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionLoad; p.colorAttachments[0].storeAction = MTLStoreActionStore; [[a renderCommandEncoderWithDescriptor:p] endEncoding]; }
            id<MTLBlitCommandEncoder> e = [a blitCommandEncoder];
            if (how == 1) [e copyFromBuffer:src sourceOffset:0 sourceBytesPerRow:size * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(h, size, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(h, 0, 0)];
            if (how == 2) [e copyFromBuffer:src sourceOffset:0 sourceBytesPerRow:size * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(h, h, 1) toTexture:t destinationSlice:0 destinationLevel:1 destinationOrigin:MTLOriginMake(0, 0, 0)];
            [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(how == 4 ? h : size, size, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:0];
            [e endEncoding]; if (after) cpu(); finish(a);
            for (int y = 0; y < size; y++) for (int x = 0; x < (how == 4 ? h : size); x++) { uint32_t v = ((uint32_t *)((char *)out.contents + y * row))[x], w = how == 1 && x >= h ? B[y * size + x - h] : A[y * size + x]; if (v != w && !wrong++) { w1 = w; g1 = v; } }
        }
        printf("%s %s, %d %s, %s", wrong ? "FAIL" : "PASS", hn[how], size, usage ? "target" : "read only", after ? "after encoding" : "control: before encoding"); if (wrong) printf(": %d px, %08x expected, %08x found", wrong, w1, g1); printf("\n"); ran++; bad += wrong != 0;
    } }
    printf("DONE upload_order: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

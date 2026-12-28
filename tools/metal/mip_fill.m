// A copy into level 0 must leave the other levels alone, whichever command buffer was encoded first. One line per case.
#define CASE "mip_fill"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
enum { RED = 0xff0000ff, GREEN = 0xff00ff00, BLUE = 0xffff0000 };
static id<MTLBuffer> src; static int bad, ran;
static void fill(id<MTLCommandBuffer> cb, id<MTLTexture> t, int level, uint32_t c) {
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = t; p.colorAttachments[0].level = level; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake((c & 255) / 255.0, (c >> 8 & 255) / 255.0, (c >> 16 & 255) / 255.0, 1);
    [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
}
static void up(id<MTLCommandBuffer> cb, id<MTLTexture> t, int level, size_t from) {   // buffer: red at 0, green at 64 KB
    int s = (int)t.width >> level; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromBuffer:src sourceOffset:from sourceBytesPerRow:512 sourceBytesPerImage:512 * s sourceSize:MTLSizeMake(s, s, 1) toTexture:t destinationSlice:0 destinationLevel:level destinationOrigin:MTLOriginMake(0,0,0)];
    [e endEncoding];
}
static void check3(const char *name, int size, id<MTLTexture> t, int levels, const uint32_t *w) {
    id<MTLBuffer> out = shared(65536 * 4); id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    for (int l = 0; l < levels; l++) [b copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(size >> l, size >> l, 1) toBuffer:out destinationOffset:65536 * l destinationBytesPerRow:512 destinationBytesPerImage:0];
    [b endEncoding]; finish(cb); NSMutableString *s = [NSMutableString new];
    for (int l = 0; l < levels; l++) { int wrong = 0; uint32_t f = 0; for (int y = 0; y < size >> l; y++) for (int x = 0; x < size >> l; x++) { uint32_t v = ((uint32_t *)out.contents)[16384 * l + y * 128 + x]; if (v != w[l] && !wrong++) f = v; }
        if (wrong) [s appendFormat:@" level %d: %08x expected, %08x found (%d px);", l, w[l], f, wrong]; }
    printf("%s %s, %d%s\n", s.length ? "FAIL" : "PASS", name, size, s.UTF8String); ran++; bad += s.length != 0;
}
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; dry();
    src = shared(131072); for (int i = 0; i < 32768; i++) ((uint32_t *)src.contents)[i] = i < 16384 ? RED : GREEN;
    for (int size = 32; size <= 128; size *= 4) for (int how = 0; how < 3; how++) for (int order = 0; order < 4; order++) @autoreleasepool {
        // how 0: levels 1, 2 by passes; 1: by copies; 2: the texture is a pure ShaderRead one, levels by copies
        MTLTextureDescriptor *d = target(size, size); d.mipmapLevelCount = 3; if (how == 2) d.usage = MTLTextureUsageShaderRead;
        id<MTLTexture> t = texture(d); id<MTLCommandBuffer> a = command(queue), b = command(queue);
        void (^A)(void) = ^{ up(a, t, 0, 0); }, (^B)(void) = ^{ if (how) { up(b, t, 1, 65536); up(b, t, 2, 65536); } else { fill(b, t, 1, GREEN); fill(b, t, 2, BLUE); } };
        // b runs first, except in order 0
        if (order == 0) { [a enqueue]; [b enqueue]; A(); B(); [a commit]; [b commit]; }
        if (order == 1) { [b enqueue]; [a enqueue]; B(); A(); [b commit]; [a commit]; }
        if (order == 2) { [b enqueue]; [a enqueue]; A(); B(); [a commit]; [b commit]; }
        if (order == 3) { A(); B(); [b commit]; [a commit]; }
        waitFor(a); waitFor(b);
        static const char *hn[] = { "passes", "copies", "copies, ShaderRead only" }, *on[] = { "control: a b as encoded", "control: b a as encoded", "enqueue b a, encode a first", "encode a first, commit b a" };
        check3([NSString stringWithFormat:@"%s, %s", hn[how], on[order]].UTF8String, size, t, 3, (uint32_t[]){ RED, GREEN, how ? GREEN : BLUE });
    }
    printf("DONE mip_fill: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

// Like mip_order for depth targets: levels filled by command buffers that run in another order than they were encoded; levels nobody fills are zero.
#define CASE "depth_order"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) { (void)model; (void)check; }
static void fill(id<MTLCommandBuffer> cb, id<MTLTexture> t, int l, float v) {
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.depthAttachment.texture = t; p.depthAttachment.level = l; p.depthAttachment.loadAction = v < 0 ? MTLLoadActionLoad : MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionStore; p.depthAttachment.clearDepth = v;
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; REQUIRE(e); [e endEncoding]; }
int main(int argc, char **argv) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18); (void)execute;
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; dry(); int bad = 0, ran = 0; id<MTLBuffer> out = shared(512 * 1024);
    static const char *W[] = { "control: commit a b", "commit b a", "enqueue b a, commit a b", "enqueue a b, encode b first" };
    for (int size = 32; size <= 128; size *= 4) for (int levels = 4; levels > 0; levels -= 3) for (int reuse = 0; reuse < 2; reuse++) for (int o = 0; o < 4; o++) @autoreleasepool {
        MTLTextureDescriptor *d = target(size, size); d.pixelFormat = MTLPixelFormatDepth32Float; d.mipmapLevelCount = levels;
        if (reuse) @autoreleasepool { id<MTLCommandBuffer> cb = command(queue); for (int i = 0; i < 8; i++) { id<MTLTexture> t = texture(d); for (int l = 0; l < levels; l++) fill(cb, t, l, 1); } finish(cb); }
        id<MTLTexture> t = texture(d); id<MTLCommandBuffer> a = command(queue), b = command(queue); if (o == 2) { [b enqueue]; [a enqueue]; } if (o == 3) { [a enqueue]; [b enqueue]; }
        void (^A)(void) = ^{ fill(a, t, 0, levels > 1 ? 0.25 : -1); }, (^B)(void) = ^{ if (levels > 1) { fill(b, t, 1, 0.5); fill(b, t, 2, 0.75); } else fill(b, t, 0, 0.5); };
        if (o == 3) { B(); A(); } else { A(); B(); }
        if (o == 1) { [b commit]; [a commit]; } else { [a commit]; [b commit]; } waitFor(a); waitFor(b);
        const float w4[] = { 0.25, 0.5, 0.75, 0 }, w1[] = { 0.5 }; const float *w = levels > 1 ? w4 : w1; NSMutableString *s = [NSMutableString new];
        for (int l = 0; l < levels; l++) { const int px = size >> l; memset(out.contents, 0xcd, out.length); id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(px,px,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:1024 * px]; [e endEncoding]; finish(cb);
            int wrong = 0; float first = 0; for (int y = 0; y < px; y++) for (int x = 0; x < px; x++) { const float v = ((float *)((char *)out.contents + y * 1024))[x]; if (v != w[l] && !wrong++) first = v; }
            if (wrong) [s appendFormat:@" level %d: %g expected, %g found (%d of %d);", l, w[l], first, wrong, px * px]; }
        ran++; bad += s.length != 0; printf("%s %s, %d levels, %d %s%s\n", s.length ? "FAIL" : "PASS", W[o], levels, size, reuse ? "reused memory" : "first textures", s.UTF8String);
    }
    printf("DONE depth_order: %d of %d cases failed\n", bad, ran); return bad != 0; } }

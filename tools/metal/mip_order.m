// Command buffers run in the order of commit (or enqueue), not in the order in which they were encoded. What one of them draws into a level
// of a new texture must be there, whichever of them was encoded first. One line per case; argument: only the cases that contain it.
#define CASE "mip_order"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
static int bad, ran; static const char *only;
enum { RED = 0xff0000ff, GREEN = 0xff00ff00, BLUE = 0xffff0000 };   // as RGBA8 words
static NSMutableArray *keep;

static MTLTextureDescriptor *desc(int size, int levels, BOOL writes) {
    MTLTextureDescriptor *d = target(size, size);
    d.mipmapLevelCount = levels;
    if (writes) d.usage |= MTLTextureUsageShaderWrite;
    return d;
}
static id<MTLRenderCommandEncoder> begin(id<MTLCommandBuffer> cb, id<MTLTexture> t, int level, MTLLoadAction load, uint32_t c) {
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = t; p.colorAttachments[0].level = level;
    p.colorAttachments[0].loadAction = load; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake((c & 255) / 255.0, (c >> 8 & 255) / 255.0, (c >> 16 & 255) / 255.0, (c >> 24) / 255.0);
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; REQUIRE(e);
    return e;
}
static void fill(id<MTLCommandBuffer> cb, id<MTLTexture> t, int level, uint32_t c) { [begin(cb, t, level, MTLLoadActionClear, c) endEncoding]; }
static void check_levels(NSString *name, id<MTLTexture> t, int levels, const uint32_t *w) {   // every pixel of every level
    id<MTLBuffer> out = shared(256 * 256 * 4);
    NSMutableString *s = [NSMutableString new];
    for (int l = 0; l < levels; l++) {
        int px = MAX(1, (int)t.width >> l), row = 1024;
        memset(out.contents, 0xcd, out.length);
        id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
        [b copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(px,px,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:0];
        [b endEncoding]; finish(cb);
        int wrong = 0; uint32_t first = 0;
        for (int y = 0; y < px; y++) for (int x = 0; x < px; x++) {
            uint32_t v = ((uint32_t *)((char *)out.contents + y * row))[x];
            if (v != w[l] && !wrong++) first = v;
        }
        if (wrong) [s appendFormat:@" level %d: %08x expected, %08x found (%d of %d);", l, w[l], first, wrong, px * px];
    }
    printf("%s %s%s\n", s.length ? "FAIL" : "PASS", name.UTF8String, s.UTF8String); ran++; bad += s.length != 0;
}
static id<MTLTexture> fresh(int size, int levels, BOOL writes, BOOL reuse) {   // reuse: first draw into 24 textures of this kind, drop them
    MTLTextureDescriptor *d = desc(size, levels, writes);
    if (reuse) {
        poison(d);
        @autoreleasepool { [keep addObjectsFromArray:anchors]; }
        anchors = nil; finish(command(queue)); usleep(20000);
    }
    return texture(d);
}
static id<MTLRenderPipelineState> writer;
static void size_cases(int size, BOOL reuse) {
    NSString *tail = [NSString stringWithFormat:@"%d %s", size, reuse ? "reused memory" : "first textures"];
#define RUN(n) @autoreleasepool { NSString *name = [NSString stringWithFormat:@"%s, %@", n, tail]; if (!only || [name containsString:@(only)])
#define END }
    for (int order = 0; order < 4; order++) {   // 0: commit as encoded (control); 1: commit b, a; 2: enqueue b, a, commit a, b; 3: enqueue a, b (control), commit b, a
        static const char *what[] = { "control: three levels, commit a b", "three levels, commit b a", "three levels, enqueue b a", "control: three levels, enqueue a b, commit b a" };
        RUN(what[order]) {
            id<MTLTexture> t = fresh(size, 4, NO, reuse);
            id<MTLCommandBuffer> a = command(queue), b = command(queue);
            fill(a, t, 0, RED); fill(b, t, 1, GREEN); fill(b, t, 2, BLUE);
            if (order == 2) { [b enqueue]; [a enqueue]; }
            if (order == 3) { [a enqueue]; [b enqueue]; }
            if (order == 0 || order == 2) { [a commit]; [b commit]; } else { [b commit]; [a commit]; }
            waitFor(a); waitFor(b);
            check_levels(name, t, 4, (uint32_t[]){ RED, GREEN, BLUE, 0 });
        } END
    }
    for (int order = 0; order < 2; order++)   // engines: enqueued in order, encoded by several threads, here the later one first
        RUN(order ? "enqueue a b, encode b first, commit b a" : "enqueue a b, encode b first, commit a b") {
            id<MTLTexture> t = fresh(size, 4, NO, reuse);
            id<MTLCommandBuffer> a = command(queue), b = command(queue);
            [a enqueue]; [b enqueue];
            fill(b, t, 1, GREEN); fill(b, t, 2, BLUE); fill(a, t, 0, RED);
            if (order) { [b commit]; [a commit]; } else { [a commit]; [b commit]; }
            waitFor(a); waitFor(b);
            check_levels(name, t, 4, (uint32_t[]){ RED, GREEN, BLUE, 0 });
        } END
    RUN("a fills a level that b, which runs first, copies") {
        id<MTLTexture> t = fresh(size, 4, NO, reuse); id<MTLTexture> c = texture(desc(size, 1, NO));
        id<MTLCommandBuffer> a = command(queue), b = command(queue);
        fill(a, t, 0, RED); fill(a, t, 1, GREEN);
        id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
        [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(size,size,1) toTexture:c destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
        [e endEncoding]; [b commit]; [a commit]; waitFor(a); waitFor(b);
        check_levels(name, c, 1, (uint32_t[]){ 0 });
        check_levels([name stringByAppendingString:@", the levels"], t, 4, (uint32_t[]){ RED, GREEN, 0, 0 });
    } END
    RUN("one buffer fills all levels") {
        id<MTLTexture> t = fresh(size, 4, NO, reuse); id<MTLCommandBuffer> a = command(queue);
        fill(a, t, 0, RED); fill(a, t, 1, GREEN); fill(a, t, 2, BLUE); fill(a, t, 3, RED); finish(a);
        check_levels(name, t, 4, (uint32_t[]){ RED, GREEN, BLUE, RED });
    } END
    for (int order = 0; order < 2; order++)   // a only loads what b, which runs first, has drawn
        RUN(order ? "one level, a loads it, commit b a" : "control: one level, a loads it, commit a b") {
            id<MTLTexture> t = fresh(size, 1, NO, reuse);
            id<MTLCommandBuffer> a = command(queue), b = command(queue);
            [begin(a, t, 0, MTLLoadActionLoad, 0) endEncoding]; fill(b, t, 0, GREEN);
            if (order) { [b commit]; [a commit]; } else { [a commit]; [b commit]; }
            waitFor(a); waitFor(b);
            check_levels(name, t, 1, (uint32_t[]){ GREEN });
        } END
    RUN("a pass on level 1 writes level 2 from its shader") {
        id<MTLTexture> t = fresh(size, 4, YES, reuse);
        id<MTLCommandBuffer> a = command(queue);
        fill(a, t, 0, RED);
        id<MTLTexture> v = [t newTextureViewWithPixelFormat:RGBA textureType:MTLTextureType2D levels:NSMakeRange(2,1) slices:NSMakeRange(0,1)]; REQUIRE(v);
        id<MTLRenderCommandEncoder> e = begin(a, t, 1, MTLLoadActionClear, 0);
        [e setRenderPipelineState:writer]; [e setFragmentTexture:v atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        finish(a);
        check_levels(name, t, 4, (uint32_t[]){ RED, GREEN, BLUE, 0 });
    } END
    RUN("two queues with an event") {
        id<MTLCommandQueue> q2 = [dev newCommandQueue]; id<MTLEvent> ev = [dev newEvent];
        id<MTLTexture> t = fresh(size, 4, NO, reuse);
        id<MTLCommandBuffer> a = command(queue), b = command(q2);
        fill(a, t, 0, RED); [a encodeSignalEvent:ev value:1];
        [b encodeWaitForEvent:ev value:1]; fill(b, t, 1, GREEN); [b encodeSignalEvent:ev value:2];
        [a encodeWaitForEvent:ev value:2]; fill(a, t, 2, BLUE);
        [b commit]; [a commit]; waitFor(a); waitFor(b);
        check_levels(name, t, 4, (uint32_t[]){ RED, GREEN, BLUE, 0 });
    } END
    RUN("five levels, one buffer each, encoded by five threads") {
        int rounds = getenv("DRY") ? 2 : 50, wrong = 0; NSMutableString *s = [NSMutableString new];
        id<MTLBuffer> out = shared(4096); id<MTLTexture> t0 = fresh(size, 5, NO, reuse); (void)t0;
        for (int r = 0; r < rounds; r++) @autoreleasepool {
            id<MTLTexture> t = texture(desc(size, 5, NO)); NSMutableArray *cbs = [NSMutableArray new];
            for (int l = 0; l < 5; l++) { id<MTLCommandBuffer> c = command(queue); [c enqueue]; [cbs addObject:c]; }
            dispatch_apply(5, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t l) { @autoreleasepool { fill(cbs[l], t, (int)l, 0xff000000u + 0x10 * (l + 1)); [cbs[l] commit]; } });
            for (id c in cbs) waitFor(c);
            id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            for (int l = 0; l < 5; l++) [b copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(1,1,1) toBuffer:out destinationOffset:l * 256 destinationBytesPerRow:256 destinationBytesPerImage:0];
            [b endEncoding]; finish(cb);
            for (int l = 0; l < 5; l++) { uint32_t v = ((uint32_t *)out.contents)[l * 64], w = 0xff000000u + 0x10 * (l + 1); if (v != w && !wrong++) [s appendFormat:@" round %d level %d: %08x expected, %08x found", r, l, w, v]; }
        }
        printf("%s %s: %d of %d levels wrong%s\n", wrong ? "FAIL" : "PASS", name.UTF8String, wrong, rounds * 5, s.UTF8String); ran++; bad += wrong != 0;
    } END
}
static int run(int argc, char **argv) {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    only = argc > 1 ? argv[1] : NULL; keep = [NSMutableArray new];
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; REQUIRE(queue); dry();
    id<MTLLibrary> lib = library(TRIANGLE @"fragment float4 fs(float4 p [[position]], texture2d<float, access::write> out [[texture(0)]]) {\n"
        " uint2 at = uint2(p.xy) / 2; out.write(float4(0, 0, 1, 1), at); return float4(0, 1, 0, 1); }\n");
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
    p.vertexFunction = [lib newFunctionWithName:@"vs"]; p.fragmentFunction = [lib newFunctionWithName:@"fs"]; p.colorAttachments[0].pixelFormat = RGBA;
    writer = render(p);
    static const int sizes[] = { 32, 128 };
    for (int reuse = 0; reuse < 2; reuse++) for (int i = 0; i < 2; i++) size_cases(sizes[i], reuse);
    printf("DONE mip_order: %d of %d cases failed\n", bad, ran);
    return bad != 0;
}
int main(int argc, char **argv) { @autoreleasepool { return run(argc, argv); } }

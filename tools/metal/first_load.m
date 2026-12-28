// Command buffer a loads a new target and stores it, b clears it; b runs first, whichever was encoded first. Every kind of target:
// colour, depth, depth with stencil, stencil alone; 1 or 4 samples; 1 or 2 slices (b clears each slice in a pass of its own); clear values
// 0, 1 and 0.5 (the GPU has a short cut for 0 and 1). One line per case. ROUNDS=n, KEEP=1: every texture stays alive (memory nobody had before).
#define CASE "first_load"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
enum { COL, DEP, DST, STC, DSS, KINDS };   // DSS: the stencil of a packed texture
static const char *kn[] = { "colour", "depth32", "depth32+stencil8", "stencil8", "stencil of depth32+stencil8" };
static const MTLPixelFormat kf[] = { MTLPixelFormatRGBA8Unorm, MTLPixelFormatDepth32Float, MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatStencil8, MTLPixelFormatDepth32Float_Stencil8 };
static MTLRenderPassDescriptor *pass(id<MTLTexture> t, int kind, int slice, BOOL clear, float v) {
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; MTLLoadAction l = clear ? MTLLoadActionClear : MTLLoadActionLoad;
    if (kind == COL) { p.colorAttachments[0].texture = t; p.colorAttachments[0].slice = slice; p.colorAttachments[0].loadAction = l; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].clearColor = MTLClearColorMake(v, v, v, v); }
    if (kind == DEP || kind == DST || kind == DSS) { p.depthAttachment.texture = t; p.depthAttachment.slice = slice; p.depthAttachment.loadAction = l; p.depthAttachment.storeAction = MTLStoreActionStore; p.depthAttachment.clearDepth = v; }
    if (kind == DST || kind == STC || kind == DSS) { p.stencilAttachment.texture = t; p.stencilAttachment.slice = slice; p.stencilAttachment.loadAction = l; p.stencilAttachment.storeAction = MTLStoreActionStore; p.stencilAttachment.clearStencil = (uint32_t)(v * 254); }
    return p;
}
static NSUInteger top;   // HEAP=1: each target in a placement heap, behind the one before
static id<MTLTexture> heaped(id<MTLHeap> h, MTLTextureDescriptor *d) { MTLSizeAndAlign a = [dev heapTextureSizeAndAlignWithDescriptor:d]; top = (top + a.align - 1) / a.align * a.align; REQUIRE(top + a.size <= h.size); id<MTLTexture> t = [h newTextureWithDescriptor:d offset:top]; top += a.size; return t; }
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; dry(); int bad = 0, ran = 0;
    const int rounds = getenv("DRY") ? 1 : getenv("ROUNDS") ? atoi(getenv("ROUNDS")) : 3; NSMutableArray *keep = getenv("KEEP") ? [NSMutableArray new] : nil;
    MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.type = MTLHeapTypePlacement; hd.storageMode = MTLStorageModePrivate; hd.size = 192 << 20; id<MTLHeap> heap = getenv("HEAP") ? [dev newHeapWithDescriptor:hd] : nil; if (getenv("HEAP")) REQUIRE(heap);
    static const char *mn[] = { "control", "load encoded first", "two threads" };
    for (int kind = 0; kind < KINDS; kind++) for (int samples = 1; samples <= 4; samples += 3) for (int slices = 1; slices <= 2; slices++) for (int size = 32; size <= 128; size *= 4) for (int vi = 0; vi < 3; vi++) for (int mode = 0; mode < 3; mode++) {
        if (samples > 1 && (kind == STC || kind == DSS || (kind != COL && slices > 1))) continue;   // a resolve of these is not what this program is about
        const float v = vi == 2 ? 0.5 : vi; int wrong = 0; uint32_t got1 = 0, want1 = 0;
        for (int r = 0; r < rounds; r++) @autoreleasepool {
            MTLTextureDescriptor *d = target(size, size); d.pixelFormat = kf[kind]; d.arrayLength = slices; d.textureType = samples > 1 ? slices > 1 ? MTLTextureType2DMultisampleArray : MTLTextureType2DMultisample : slices > 1 ? MTLTextureType2DArray : MTLTextureType2D; d.sampleCount = samples;
            id<MTLTexture> t = heap ? heaped(heap, d) : texture(d), res = nil; REQUIRE(t); [keep addObject:t];
            if (samples > 1) { MTLTextureDescriptor *q = target(size, size); q.pixelFormat = kf[kind]; q.arrayLength = slices; q.textureType = slices > 1 ? MTLTextureType2DArray : MTLTextureType2D; res = texture(q); }
            id<MTLCommandBuffer> a = command(queue), b = command(queue); [b enqueue]; [a enqueue];
            void (^B)(void) = ^{ for (int s = 0; s < slices; s++) [[b renderCommandEncoderWithDescriptor:pass(t, kind, s, YES, v)] endEncoding]; [b commit]; };
            void (^A)(void) = ^{ for (int s = 0; s < slices; s++) { MTLRenderPassDescriptor *p = pass(t, kind, s, NO, 0);
                if (res && kind == COL) { p.colorAttachments[0].resolveTexture = res; p.colorAttachments[0].resolveSlice = s; p.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve; }
                if (res && kind != COL) { p.depthAttachment.resolveTexture = res; p.depthAttachment.storeAction = MTLStoreActionStoreAndMultisampleResolve; }
                [[a renderCommandEncoderWithDescriptor:p] endEncoding]; } [a commit]; };
            if (mode == 0) { B(); A(); } else if (mode == 1) { A(); B(); } else dispatch_apply(2, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { @autoreleasepool { if (i) A(); else B(); } });
            waitFor(a); waitFor(b); id<MTLTexture> from = res ?: t;
            const BOOL st = kind == STC || kind == DSS; const int bpp = st ? 1 : 4, row = 1024; id<MTLBuffer> out = shared(row * size * slices); id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            for (int s = 0; s < slices; s++) [e copyFromTexture:from sourceSlice:s sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(size,size,1) toBuffer:out destinationOffset:s * row * size destinationBytesPerRow:row destinationBytesPerImage:row * size options:kind == DST ? MTLBlitOptionDepthFromDepthStencil : kind == DSS ? MTLBlitOptionStencilFromDepthStencil : MTLBlitOptionNone];
            [e endEncoding]; finish(cb); uint32_t w; if (kind == COL) w = vi == 2 ? 0x80808080u : vi ? ~0u : 0; else if (st) w = (uint32_t)(v * 254); else memcpy(&w, &v, 4);
            for (int y = 0; y < size * slices; y++) for (int x = 0; x < size; x++) { uint32_t g = 0; memcpy(&g, (char *)out.contents + y * row + x * bpp, bpp); if (g != w && !(kind == COL && vi == 2 && g == 0x7f7f7f7fu) && !wrong++) { got1 = g; want1 = w; } }
        }
        ran++; bad += wrong != 0; printf("%s %s, %d samples, %d slices, %dpx, clear %g, %s", wrong ? "FAIL" : "PASS", kn[kind], samples, slices, size, v, mn[mode]); if (wrong) printf(": %d px in %d rounds, %08x expected, %08x found", wrong, rounds, want1, got1); printf("\n");
    }
    printf("DONE first_load: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

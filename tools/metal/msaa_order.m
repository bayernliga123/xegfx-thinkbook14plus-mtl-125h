// b clears a multisample target (or depth) and stores it, a loads it; b runs first, whichever was encoded first. One line per case.
#define CASE "msaa_order"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
static int bad, ran;
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; dry();
    id<MTLLibrary> lib = library(TRIANGLE @"fragment float4 fs(float4 p [[position]]) { return float4(0, 0, 1, 1); }\n");
    const int rounds = getenv("DRY") ? 1 : getenv("ROUNDS") ? atoi(getenv("ROUNDS")) : 12;
    for (int samples = 1; samples <= 4; samples += 3) { MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [lib newFunctionWithName:@"vs"]; pd.fragmentFunction = [lib newFunctionWithName:@"fs"]; pd.colorAttachments[0].pixelFormat = RGBA; pd.rasterSampleCount = samples;
    id<MTLRenderPipelineState> ps = render(pd);
    for (int size = 32; size <= 256; size *= 2) for (int draw = 0; draw < 2; draw++) for (int mode = 0; mode < 3; mode++) @autoreleasepool {   // mode 0 control, 1 a encoded first, 2 two threads
        int wrong = 0; uint32_t first = 0, w0 = 0; int fr = 0;
        for (int r = 0; r < rounds; r++) @autoreleasepool {
            MTLTextureDescriptor *d = target(size, size); if (samples > 1) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = samples; }
            id<MTLTexture> t = texture(d); if (getenv("KEEP")) { static NSMutableArray *k; if (!k) k = [NSMutableArray new]; [k addObject:t]; } id<MTLTexture> res = texture(target(size, size)); id<MTLCommandBuffer> a = command(queue), b = command(queue); [b enqueue]; [a enqueue];
            uint32_t c = 0xff000000u | (53 + r * 7) | (178 - r * 5) << 8 | (202 - r) << 16;
            void (^B)(void) = ^{ MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
                p.colorAttachments[0].clearColor = MTLClearColorMake((c & 255) / 255.0, (c >> 8 & 255) / 255.0, (c >> 16 & 255) / 255.0, 1);
                id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:p]; if (draw) { [e setRenderPipelineState:ps]; [e setScissorRect:(MTLScissorRect){ 0, 0, size / 2, size / 2 }]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } [e endEncoding]; [b commit]; };
            void (^A)(void) = ^{ MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionLoad; p.colorAttachments[0].storeAction = MTLStoreActionStore;
                if (samples > 1) { p.colorAttachments[0].resolveTexture = res; p.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve; }
                [[a renderCommandEncoderWithDescriptor:p] endEncoding]; [a commit]; };
            if (mode == 0) { B(); A(); } else if (mode == 1) { A(); B(); } else dispatch_apply(2, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { @autoreleasepool { if (i) A(); else B(); } });
            waitFor(a); waitFor(b);
            id<MTLBuffer> out = shared(size * size * 4 + 256 * 256); id<MTLCommandBuffer> cb = command(queue); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; NSUInteger row = MAX(256, size * 4);
            [e copyFromTexture:samples > 1 ? res : t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(size,size,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:0]; [e endEncoding]; finish(cb);
            int here = 0; for (int y = 0; y < size; y++) for (int x = 0; x < size; x++) { uint32_t v = ((uint32_t *)((char *)out.contents + y * row))[x], w = draw && x < size / 2 && y < size / 2 ? 0xffff0000u : c; if (v != w && !here++ && !wrong) { first = v; w0 = w; } }
            wrong += here; fr += here != 0;
        }
        static const char *mn[] = { "control: as run", "the load encoded first", "two threads" };
        printf("%s %d samples %dpx, %s, %s", wrong ? "FAIL" : "PASS", samples, size, draw ? "clear and draw" : "clear", mn[mode]); if (wrong) printf(": %d of %d rounds, %d px, %08x expected, %08x found", fr, rounds, wrong, w0, first); printf("\n"); ran++; bad += wrong != 0;
    } }
    printf("DONE msaa_order: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

// A 4x depth texture and a buffer share a range of a placement heap. The buffer is filled, and one command buffer reads it and then gives the range to the texture
// (copied whole from another texture). A driver that prepares the texture at the start of that command buffer writes over the buffer before it is read.
#define CASE "ms_turn"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
int main(void) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; dry();
    int bad = 0, ran = 0;
    for (int fmt = 0; fmt < 2; fmt++) for (int used = 0; used < 2; used++) for (int S = 64; S <= 512; S *= 2) @autoreleasepool {
        MTLTextureDescriptor *d = target(S, S); d.pixelFormat = fmt ? MTLPixelFormatDepth16Unorm : MTLPixelFormatDepth32Float; d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4;
        id<MTLTexture> c = [dev newTextureWithDescriptor:d]; d.hazardTrackingMode = MTLHazardTrackingModeUntracked;
        MTLSizeAndAlign sa = [dev heapTextureSizeAndAlignWithDescriptor:d];
        MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.type = MTLHeapTypePlacement; hd.storageMode = MTLStorageModePrivate; hd.size = sa.size; hd.hazardTrackingMode = MTLHazardTrackingModeUntracked;
        id<MTLHeap> h = [dev newHeapWithDescriptor:hd]; REQUIRE(h);
        id<MTLBuffer> b = [h newBufferWithLength:sa.size options:MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeUntracked offset:0]; id<MTLTexture> t = [h newTextureWithDescriptor:d offset:0]; REQUIRE(b && t);
        id<MTLBuffer> out = shared(sa.size); id<MTLFence> f = [dev newFence];
        void (^clear)(id<MTLCommandBuffer>, id<MTLTexture>) = ^(id<MTLCommandBuffer> cb, id<MTLTexture> x) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.depthAttachment.texture = x; p.depthAttachment.loadAction = MTLLoadActionClear;
            p.depthAttachment.storeAction = MTLStoreActionStore; p.depthAttachment.clearDepth = 0.5; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; [e updateFence:f afterStages:MTLRenderStageFragment]; [e endEncoding]; };
        id<MTLCommandBuffer> one = command(queue); clear(one, c); if (used) clear(one, t);
        id<MTLBlitCommandEncoder> e = [one blitCommandEncoder]; [e waitForFence:f]; [e fillBuffer:b range:NSMakeRange(0, sa.size) value:0x5a]; [e updateFence:f]; [e endEncoding]; [one commit];
        id<MTLCommandBuffer> two = command(queue); e = [two blitCommandEncoder]; [e waitForFence:f]; [e copyFromBuffer:b sourceOffset:0 toBuffer:out destinationOffset:0 size:sa.size]; [e updateFence:f]; [e endEncoding];
        e = [two blitCommandEncoder]; [e waitForFence:f]; [e copyFromTexture:c toTexture:t]; [e endEncoding]; [two commit]; waitFor(one); waitFor(two);
        unsigned k = 0; for (size_t i = 0; i < sa.size; i++) k += ((uint8_t *)out.contents)[i] != 0x5a;
        ran++; bad += k != 0; printf("%s depth%d 4x %d, texture %s: %u bytes of the buffer changed\n", k ? "FAIL" : "PASS", fmt ? 16 : 32, S, used ? "used before" : "new", k);
    }
    printf("DONE ms_turn: %d of %d cases failed\n", bad, ran); return bad != 0;
} }

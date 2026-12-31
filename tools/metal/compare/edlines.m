// What does MPSImageEDLines find in simple shapes, and does it list a line more than once?
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <math.h>
enum { W = 256 };
static float src[W * W];
static float shape(int k, int x, int y) {
    if (k == 0) return x >= 60 && x < 200 && y >= 80 && y < 170;                       // a rectangle
    if (k == 1) return fabs((x - 128) - (y - 128) * 0.5) < 12 && y > 40 && y < 216;    // a slanted bar
    if (k == 2) return y >= 100 && x + y < 300 && x - y > -60;                         // a triangle
    return 0;                                                                          // nothing
}
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue];
    if (!d || !MPSSupportsMTLDevice(d)) { printf("ask no MPS here\nDONE\n"); return 0; }
    static const char *names[] = { "rectangle", "bar", "triangle", "nothing" };
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:W height:W mipmapped:NO]; t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    for (int k = 0; k < 4; k++) for (int detail = 1; detail <= 4; detail *= 4) for (int merge = 0; merge < 2; merge++) {
        for (int y = 0; y < W; y++) for (int x = 0; x < W; x++) src[y * W + x] = shape(k, x, y);
        id<MTLTexture> a = [d newTextureWithDescriptor:t]; [a replaceRegion:MTLRegionMake2D(0, 0, W, W) mipmapLevel:0 withBytes:src bytesPerRow:W * 4];
        MPSImageEDLines *l = [[MPSImageEDLines alloc] initWithDevice:d gaussianSigma:1.0 minLineLength:32 maxLines:64 detailRatio:detail gradientThreshold:0.2 lineErrorThreshold:0.05 mergeLocalityThreshold:merge ? 0.0025 : 0.0];
        id<MTLBuffer> b = [d newBufferWithLength:4096 options:MTLResourceStorageModeShared]; memset(b.contents, 0xee, 4096);
        id<MTLCommandBuffer> cb = [q commandBuffer]; [l encodeToCommandBuffer:cb sourceTexture:a destinationTexture:nil endpointBuffer:b endpointOffset:0]; [cb commit]; [cb waitUntilCompleted];
        const uint32_t n = *(const uint32_t *)b.contents; const unsigned short *p = (const unsigned short *)b.contents + 2; unsigned different = 0;
        NSMutableArray *list = [NSMutableArray new];
        for (uint32_t i = 0; i < n && i < 64; i++) { NSString *s = [NSString stringWithFormat:@"(%d,%d)-(%d,%d)", p[4 * i], p[4 * i + 1], p[4 * i + 2], p[4 * i + 3]]; if (![list containsObject:s]) { [list addObject:s]; different++; } }
        printf("ask %s detail %d merge %d: %u lines, %u different: %s%s\n", names[k], detail, merge, n, different, [[list subarrayWithRange:NSMakeRange(0, MIN(list.count, 8u))] componentsJoinedByString:@" "].UTF8String, cb.error ? " ERROR" : "");
    }
    printf("DONE\n"); } return 0; }

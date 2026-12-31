// image_filters: MPS image filters that loop on the GPU (Canny, distance transform, line finder), checked against shapes with a known answer
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
enum { W = 256 }; static float src[W * W], out[W * W]; static int bad;
static void report(BOOL ok, NSString *what) { bad += !ok; printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String); fflush(stdout); }
int main(void) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; MTLRegion all = MTLRegionMake2D(0, 0, W, W);
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:W height:W mipmapped:NO];
  t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; t.storageMode = MTLStorageModeShared;
  id<MTLTexture> a = [d newTextureWithDescriptor:t], b = [d newTextureWithDescriptor:t];
  void (^run)(void (^)(id<MTLCommandBuffer>)) = ^(void (^f)(id<MTLCommandBuffer>)) { [a replaceRegion:all mipmapLevel:0 withBytes:src bytesPerRow:W * 4];
    id<MTLCommandBuffer> cb = [q commandBuffer]; f(cb); [cb commit]; [cb waitUntilCompleted]; if (cb.error) report(NO, cb.error.localizedDescription); [b getBytes:out bytesPerRow:W * 4 fromRegion:all mipmapLevel:0]; };

  for (int y = 0; y < W; y++) for (int x = 0; x < W; x++) src[y * W + x] = hypot(x - 128, y - 128) < 80;
  MPSImageCanny *c = [[MPSImageCanny alloc] initWithDevice:d]; c.highThreshold = 0.4; c.lowThreshold = 0.2;
  for (int fast = 1; fast >= 0; fast--) { c.useFastMode = fast; run(^(id<MTLCommandBuffer> cb) { [c encodeToCommandBuffer:cb sourceTexture:a destinationTexture:b]; });
    int on = 0, far = 0; for (int y = 0; y < W; y++) for (int x = 0; x < W; x++) if (out[y * W + x] > 0.5) { on++; far += fabs(hypot(x - 128, y - 128) - 80) > 3; }
    report(on > 300 && far == 0, [NSString stringWithFormat:@"canny fast=%d: %d edge pixels, %d away from the circle", fast, on, far]); }

  for (int i = 0; i < W * W; i++) src[i] = i == 60 * W + 100;
  MPSImageEuclideanDistanceTransform *u = [[MPSImageEuclideanDistanceTransform alloc] initWithDevice:d]; run(^(id<MTLCommandBuffer> cb) { [u encodeToCommandBuffer:cb sourceTexture:a destinationTexture:b]; });
  double m = 0; for (int y = 0; y < W; y++) for (int x = 0; x < W; x++) m = fmax(m, fabs(out[y * W + x] - hypot(x - 100, y - 60))); report(m < 0.05, [NSString stringWithFormat:@"distance transform: largest error %g", m]);

  // the four edges of a rectangle; the first word is the number of lines, then x0 y0 x1 y1 as 16-bit numbers
  for (int y = 0; y < W; y++) for (int x = 0; x < W; x++) src[y * W + x] = x >= 60 && x < 200 && y >= 80 && y < 170;
  for (int with = 0; with < 2; with++) {
    MPSImageEDLines *l = [[MPSImageEDLines alloc] initWithDevice:d gaussianSigma:1.0 minLineLength:32 maxLines:64 detailRatio:4 gradientThreshold:0.2 lineErrorThreshold:0.05 mergeLocalityThreshold:0.0025];
    id<MTLBuffer> e = [d newBufferWithLength:4096 options:MTLResourceStorageModeShared]; run(^(id<MTLCommandBuffer> cb) { [l encodeToCommandBuffer:cb sourceTexture:a destinationTexture:with ? b : nil endpointBuffer:e endpointOffset:0]; });
    const uint32_t *n = e.contents; const unsigned short *z = (const unsigned short *)(n + 1); NSMutableString *s = [NSMutableString string];
    for (unsigned i = 0; i < n[0] && i < 12; i++) [s appendFormat:@" (%d,%d)-(%d,%d)", z[4 * i], z[4 * i + 1], z[4 * i + 2], z[4 * i + 3]];
    report(n[0] >= 4 && n[0] <= 8, [NSString stringWithFormat:@"line finder%s: %u lines%@", with ? " with a picture" : "", n[0], s]); }
  printf("DONE %d fail\n", bad); } return bad != 0; }

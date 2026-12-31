// bc_region: the other ways into and out of block compressed mips whose size is no multiple of the block: from a buffer, to a buffer, from the CPU, to the CPU.
// A size may be given in pixels (15x8 of level 2 of 60x32) or in whole blocks (16x8). Slice 1 of an array; the rest of the level has to stay as it was.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static id<MTLDevice> d; static id<MTLCommandQueue> q; static int bad, all;
enum { FromBuffer, ToBuffer, FromCPU, ToCPU }; static const char *way[] = {"buffer>texture", "texture>buffer", "cpu>texture", "texture>cpu"};
static unsigned char val(int i) { return (unsigned char)(i * 37 + 11) | 1; }
static void run(const char *n, MTLPixelFormat f, int B, int k, int l, int whole) { all++; MTLTextureDescriptor *x = [MTLTextureDescriptor new]; x.textureType = MTLTextureType2DArray; x.arrayLength = 2; x.pixelFormat = f; x.width = 60; x.height = 32; x.mipmapLevelCount = 6; x.usage = MTLTextureUsageShaderRead;
  x.storageMode = d.hasUnifiedMemory ? MTLStorageModeShared : MTLStorageModeManaged; id<MTLTexture> t = [d newTextureWithDescriptor:x]; int pw = MAX(1, 60 >> l), ph = MAX(1, 32 >> l), bw = (pw + 3) / 4, bh = (ph + 3) / 4, row = bw * B, size = row * bh, W = whole ? bw * 4 : pw, H = whole ? bh * 4 : ph;
  id<MTLBuffer> in = [d newBufferWithLength:size options:0], o = [d newBufferWithLength:size options:0]; unsigned char *p = in.contents, *r = o.contents; for (int i = 0; i < size; i++) p[i] = val(i); unsigned char *cpu = calloc(1, size); id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLBlitCommandEncoder> e;
  if (k == FromCPU) [t replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:l slice:1 withBytes:p bytesPerRow:row bytesPerImage:size];
  e = [c blitCommandEncoder]; if (k != FromCPU) [e copyFromBuffer:in sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:size sourceSize:k == FromBuffer ? MTLSizeMake(W, H, 1) : MTLSizeMake(pw, ph, 1) toTexture:t destinationSlice:1 destinationLevel:l destinationOrigin:MTLOriginMake(0, 0, 0)];
  if (k == ToCPU) { if (t.storageMode == MTLStorageModeManaged) [e synchronizeResource:t]; } else [e copyFromTexture:t sourceSlice:1 sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:k == ToBuffer ? MTLSizeMake(W, H, 1) : MTLSizeMake(pw, ph, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:size];
  [e endEncoding]; [c commit]; [c waitUntilCompleted]; if (k == ToCPU) { [t getBytes:cpu bytesPerRow:row bytesPerImage:size fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:l slice:1]; r = cpu; }
  int wrong = 0, zero = 0; for (int i = 0; i < size; i++) if (r[i] != val(i)) { wrong++; zero += !r[i]; } printf("%s %s %s level %d size %dx%d of %dx%d | %d of %d bytes wrong, %d zero, error %ld\n", wrong ? "FAIL" : "PASS", way[k], n, l, W, H, pw, ph, wrong, size, zero, (long)c.error.code); bad += !!wrong; free(cpu); }
int main(void) { @autoreleasepool { setvbuf(stdout, 0, _IOLBF, 0); d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; if (!d.supportsBCTextureCompression) { puts("SKIP no BC formats"); return 0; }
  for (int k = 0; k < 4; k++) for (int l = 0; l < 6; l++) for (int w = 0; w < 2; w++) { run("bc1", MTLPixelFormatBC1_RGBA, 8, k, l, w); run("bc7", MTLPixelFormatBC7_RGBAUnorm, 16, k, l, w); } printf("DONE  %d cases, %d FAIL\n", all, bad); } }

// run <out dir> <file.metal>...: kernel k(o, c, b, t0, t1, w), 16 threads, c = 0..3; writes <out dir>/<name>.txt with "c i value" lines
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
int main(int n, char **v) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue];
  for (int f = 2; f < n; f++) @autoreleasepool {
    NSString *p = @(v[f]), *name = p.lastPathComponent.stringByDeletingPathExtension; NSError *e = nil;
    NSMutableString *out = [NSMutableString string];
    NSString *src = [NSString stringWithContentsOfFile:p encoding:4 error:nil];
    MTLCompileOptions *co = [MTLCompileOptions new]; co.languageVersion = MTLLanguageVersion3_1;
    id<MTLLibrary> lib = [d newLibraryWithSource:src options:co error:&e];
    if (!lib) { printf("%s: COMPILE %s\n", name.UTF8String, [e.localizedDescription substringToIndex:MIN(900, e.localizedDescription.length)].UTF8String); continue; }
    MTLComputePipelineReflection *rf = nil;
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] options:MTLPipelineOptionArgumentInfo reflection:&rf error:&e];
    if (!ps) { printf("%s: REFUSED %s\n", name.UTF8String, [e.localizedDescription substringToIndex:MIN(260, e.localizedDescription.length)].UTF8String); continue; }
    for (uint32_t c = 0; c < 4; c++) {
      id<MTLBuffer> o = [d newBufferWithLength:4096 options:0], b = [d newBufferWithLength:65536 options:0];
      uint32_t *w = b.contents; for (uint32_t i = 0; i < 16384; i++) w[i] = i * 2654435761u;
      memset(o.contents, 0xee, 4096);
      id<MTLTexture> t[3];
      for (int k = 0; k < 3; k++) {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:8 height:8 mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; t[k] = [d newTextureWithDescriptor:td];
        uint32_t x[64]; for (uint32_t i = 0; i < 64; i++) x[i] = 1000 * (k + 1) + i;
        [t[k] replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:x bytesPerRow:32];
      }
      id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
      [ce setComputePipelineState:ps]; [ce setBuffer:o offset:0 atIndex:0]; [ce setBytes:&c length:4 atIndex:1]; [ce setBuffer:b offset:0 atIndex:2];
      // A test with an argument buffer at 3 or 4 gets the same three textures through an encoder.
      for (NSNumber *at in @[@3, @4]) {
        BOOL used = NO; for (MTLArgument *a in rf.arguments) if (a.type == MTLArgumentTypeBuffer && a.index == at.unsignedIntegerValue) used = YES;
        if (!used) continue;
        id<MTLArgumentEncoder> ae = [[lib newFunctionWithName:@"k"] newArgumentEncoderWithBufferIndex:at.unsignedIntegerValue];
        id<MTLBuffer> ab = [d newBufferWithLength:ae.encodedLength * 4 options:0]; NSUInteger el = ae.encodedLength;
        for (int r = 0; r < 4; r++) { [ae setArgumentBuffer:ab offset:el * r];
          for (int k = 0; k < 3; k++) @try { [ae setTexture:t[(k + r) % 3] atIndex:k]; } @catch (id x) {} }
        for (int k = 0; k < 3; k++) [ce useResource:t[k] usage:MTLResourceUsageRead | MTLResourceUsageWrite];
        [ce setBuffer:ab offset:0 atIndex:at.unsignedIntegerValue];
      }
      for (int k = 0; k < 3; k++) [ce setTexture:t[k] atIndex:k];
      [ce dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; [ce endEncoding]; [cb commit]; [cb waitUntilCompleted];
      if (cb.error) printf("%s: GPU ERROR %s\n", name.UTF8String, cb.error.localizedDescription.UTF8String);
      uint32_t *r = o.contents; for (int i = 0; i < 16; i++) [out appendFormat:@"%u %d %u\n", c, i, r[i]];
    }
    [out writeToFile:[NSString stringWithFormat:@"%s/%@.txt", v[1], name] atomically:NO encoding:4 error:nil];
  }
} return 0; }

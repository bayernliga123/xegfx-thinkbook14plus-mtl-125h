// srgbw: a kernel writes one constant into a texture whose own format or whose view is linear or sRGB, directly or through an argument buffer,
// into level 0 or 1 and slice 0 or 1. Prints one line per case: ok, LOST (still the fill value) or the bytes.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
int main(void) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
  id<MTLLibrary> lib = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
    "struct A { texture2d<float, access::write> t; };\nstruct B { texture2d_array<float, access::write> t; };\n"
    "kernel void d2(texture2d<float, access::write> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { t.write(float4(0.25, 0.5, 0.75, 1), p); }\n"
    "kernel void a2(constant A &a [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { a.t.write(float4(0.25, 0.5, 0.75, 1), p); }\n"
    "kernel void d3(texture2d_array<float, access::write> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { t.write(float4(0.25, 0.5, 0.75, 1), p, 1); }\n"
    "kernel void a3(constant B &a [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { a.t.write(float4(0.25, 0.5, 0.75, 1), p, 1); }\n" options:nil error:&e];
  if (!lib) { puts(e.description.UTF8String); return 1; }
  struct { const char *n; MTLPixelFormat f; int srgb, bgr; } F[] = {{"rgba8", MTLPixelFormatRGBA8Unorm, 0, 0}, {"rgba8s", MTLPixelFormatRGBA8Unorm_sRGB, 1, 0}, {"bgra8", MTLPixelFormatBGRA8Unorm, 0, 1}, {"bgra8s", MTLPixelFormatBGRA8Unorm_sRGB, 1, 1}};
  const int lin[4] = {64, 128, 191, 255}, enc[4] = {137, 188, 225, 255}; int bad = 0, n = 0;
  for (int p = 0; p < 4; p++) for (int v = 0; v < 4; v++) { if (F[p].bgr != F[v].bgr) continue;
    for (int shape = 0; shape < 3; shape++) for (int arg = 0; arg < 2; arg++) for (int heap = 0; heap < 2; heap++) { @autoreleasepool {   // shape 0: one level, 1: level 1 of 2, 2: slice 1 of 3
      MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:F[p].f width:16 height:16 mipmapped:NO];
      if (shape == 1) t.mipmapLevelCount = 2; if (shape == 2) { t.textureType = MTLTextureType2DArray; t.arrayLength = 3; }
      t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | (p != v ? MTLTextureUsagePixelFormatView : 0); t.storageMode = MTLStorageModePrivate;
      id<MTLTexture> x; if (heap) { MTLHeapDescriptor *h = [MTLHeapDescriptor new]; h.size = 1 << 20; h.storageMode = MTLStorageModePrivate; h.hazardTrackingMode = MTLHazardTrackingModeTracked; x = [[d newHeapWithDescriptor:h] newTextureWithDescriptor:t]; } else x = [d newTextureWithDescriptor:t];
      id<MTLTexture> w = x; if (p != v || shape == 1) w = [x newTextureViewWithPixelFormat:F[v].f textureType:t.textureType levels:NSMakeRange(shape == 1, 1) slices:NSMakeRange(0, t.arrayLength)];
      int s = shape == 1 ? 8 : 16; id<MTLBuffer> fill = [d newBufferWithLength:4096 options:0], out = [d newBufferWithLength:4096 options:0]; memset(fill.contents, 7, 4096);
      id<MTLFunction> fn = [lib newFunctionWithName:shape == 2 ? (arg ? @"a3" : @"d3") : (arg ? @"a2" : @"d2")]; id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:fn error:&e];
      id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
      [b copyFromBuffer:fill sourceOffset:0 sourceBytesPerRow:s * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(s, s, 1) toTexture:x destinationSlice:shape == 2 destinationLevel:shape == 1 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
      id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:ps];
      if (arg) { id<MTLArgumentEncoder> a = [fn newArgumentEncoderWithBufferIndex:0]; id<MTLBuffer> ab = [d newBufferWithLength:a.encodedLength options:0]; [a setArgumentBuffer:ab offset:0]; [a setTexture:w atIndex:0]; [c setBuffer:ab offset:0 atIndex:0]; [c useResource:w usage:MTLResourceUsageWrite]; }
      else [c setTexture:w atIndex:0];
      [c dispatchThreads:MTLSizeMake(s, s, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [c endEncoding];
      b = [cb blitCommandEncoder]; [b copyFromTexture:x sourceSlice:shape == 2 sourceLevel:shape == 1 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(s, s, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:s * 4 destinationBytesPerImage:0]; [b endEncoding];
      [cb commit]; [cb waitUntilCompleted]; const uint8_t *r = out.contents; const int *want = F[v].srgb ? enc : lin; int ok = 1;
      for (int i = 0; i < s * s; i++) for (int k = 0; k < 4; k++) { int j = F[v].bgr && k < 3 ? 2 - k : k; if (abs(r[i * 4 + k] - want[j]) > 1) ok = 0; }
      n++; if (!ok) { bad++; printf("%s %-6s view %-6s %-8s %s %s: %d %d %d %d\n", r[0] == 7 && r[1] == 7 ? "LOST " : "WRONG", F[p].n, F[v].n, shape == 0 ? "1 level" : shape == 1 ? "level 1" : "slice 1", arg ? "argument" : "direct  ", heap ? "heap" : "own ", r[0], r[1], r[2], r[3]); } } } }
  printf("TOTAL %d cases, %d wrong\n", n, bad); return bad != 0; } }

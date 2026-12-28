// render memoryBarrier: a fragment shader fills a buffer slowly, a barrier, then the vertex shader of the next draw reads it.
// clang -fobjc-arc -framework Metal -framework Foundation sync_test.m -o sync_test
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
static NSString *S = @"#include <metal_stdlib>\nusing namespace metal;\n"
"vertex float4 vq(uint v [[vertex_id]]) { return float4(v==1?3.:-1., v==2?3.:-1., 0, 1); }\n"
"fragment float4 fw(float4 p [[position]], device uint *b [[buffer(0)]], constant uint &n [[buffer(1)]]) {\n"
"  uint x = uint(p.x) + uint(p.y)*256; uint h = x; for (uint i = 0; i < n; i++) h = h*1664525u + 1013904223u;\n"
"  b[x] = (h == 0x12345678u) ? 8u : 7u; return float4(0.5); }\n"
"struct V { float4 p [[position]]; float s [[point_size]]; uint v [[flat]]; };\n"
"vertex V vr(uint v [[vertex_id]], device const uint *b [[buffer(0)]]) { V o; uint x = v % 256, y = v / 256;\n"
"  o.p = float4((x+.5)/128.-1., 1.-(y+.5)/128., 0, 1); o.s = 1; o.v = b[65535 - v]; return o; }\n"
"fragment float4 fr(V i [[stage_in]]) { return i.v == 7u ? float4(1,1,1,1) : float4(0,0,0,1); }\n";
int main(void) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
  id<MTLLibrary> l = [d newLibraryWithSource:S options:nil error:&e]; if (!l) { printf("lib %s\n", e.description.UTF8String); return 2; }
  id<MTLRenderPipelineState> p[2];
  for (int i = 0; i < 2; i++) { MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
    r.vertexFunction = [l newFunctionWithName:i ? @"vr" : @"vq"]; r.fragmentFunction = [l newFunctionWithName:i ? @"fr" : @"fw"];
    r.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; if (i) r.inputPrimitiveTopology = MTLPrimitiveTopologyClassPoint;
    p[i] = [d newRenderPipelineStateWithDescriptor:r error:&e]; if (!p[i]) { printf("pipe %s\n", e.description.UTF8String); return 2; } }
  id<MTLCommandQueue> q = [d newCommandQueue]; int fail = 0;
  const char *names[] = { "no barrier (control, may be wrong)", "scope Buffers", "scope Buffers|RenderTargets", "resources [buffer]", "resources [buffer, attachment]", "scope Buffers|Textures" };
  for (int m = 0; m < 6; m++) { long bad = 0;
    for (int rep = 0; rep < 5; rep++) {
      id<MTLBuffer> b = [d newBufferWithLength:65536*4 options:MTLResourceStorageModeShared]; memset(b.contents, 0, b.length);
      id<MTLBuffer> o = [d newBufferWithLength:65536*4 options:MTLResourceStorageModeShared];
      MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:256 height:256 mipmapped:NO];
      td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate; id<MTLTexture> t = [d newTextureWithDescriptor:td];
      MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = t;
      rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
      id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> en = [cb renderCommandEncoderWithDescriptor:rp]; uint32_t n = 3000;
      [en setRenderPipelineState:p[0]]; [en setFragmentBuffer:b offset:0 atIndex:0]; [en setFragmentBytes:&n length:4 atIndex:1];
      [en drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
      const MTLRenderStages F = MTLRenderStageFragment, V = MTLRenderStageVertex;
      if (m == 1) [en memoryBarrierWithScope:MTLBarrierScopeBuffers afterStages:F beforeStages:V];
      if (m == 2) [en memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeRenderTargets afterStages:F beforeStages:V];
      if (m == 3) { id<MTLResource> r[] = { b }; [en memoryBarrierWithResources:r count:1 afterStages:F beforeStages:V]; }
      if (m == 4) { id<MTLResource> r[] = { b, t }; [en memoryBarrierWithResources:r count:2 afterStages:F beforeStages:V]; }
      if (m == 5) [en memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeTextures afterStages:F beforeStages:V];
      [en setRenderPipelineState:p[1]]; [en setVertexBuffer:b offset:0 atIndex:0];
      [en drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:65536]; [en endEncoding];
      id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
      [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(256,256,1) toBuffer:o destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:1024*256];
      [bl endEncoding]; [cb commit]; [cb waitUntilCompleted];
      if (cb.error) { printf("%s\n", cb.error.description.UTF8String); return 2; }
      const uint32_t *w = o.contents; for (int i = 0; i < 65536; i++) bad += w[i] != 0xffffffffu; }
    printf("%-36s wrong %ld of %d\n", names[m], bad, 5*65536); if (m && bad) fail = 1; }
  puts(fail ? "FAIL" : "PASS"); return fail; } }

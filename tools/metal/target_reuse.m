// A render target made after another one was dropped must not show what that one held: first use by Load, sampling, blit, compute, a
// format view, a partial pass, a partial copy, a mip level no pass wrote. Then: do 100 targets made and dropped in turn cost kernel
// objects? (counted when R/wsfps/io.dylib is loaded).
#import <Metal/Metal.h>
#include <dlfcn.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLRenderPipelineState> ps; static id<MTLComputePipelineState> cs; static id<MTLSamplerState> smp; static int bad;
static id<MTLTexture> target(int w, int h, int mips, MTLPixelFormat f, MTLTextureUsage more) {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.mipmapLevelCount = mips;
  d.storageMode = MTLStorageModePrivate; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | more; return [dev newTextureWithDescriptor:d]; }
static MTLRenderPassDescriptor *pass(id<MTLTexture> t, int level, MTLLoadAction a, MTLClearColor c) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
  r.colorAttachments[0].texture = t; r.colorAttachments[0].level = level; r.colorAttachments[0].loadAction = a; r.colorAttachments[0].clearColor = c; r.colorAttachments[0].storeAction = MTLStoreActionStore; return r; }
static MTLRenderPassDescriptor *dpass(id<MTLTexture> t, MTLLoadAction a, double v) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
  r.depthAttachment.texture = t; r.depthAttachment.loadAction = a; r.depthAttachment.clearDepth = v; r.depthAttachment.storeAction = MTLStoreActionStore; return r; }
static BOOL isdepth(MTLPixelFormat f) { return f == MTLPixelFormatDepth32Float; }
static void run(id<MTLCommandBuffer> cb) { [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) { printf("FAIL command buffer: %s\n", cb.error.localizedDescription.UTF8String); bad++; } }
static void dirty(int w, int h, int mips, MTLPixelFormat f, MTLTextureUsage more) { @autoreleasepool {   // several, so that every kind of pool has one
  for (int k = 0; k < 3; k++) @autoreleasepool { id<MTLTexture> t = target(w, h, mips, f, more), t2 = target(w, h, mips, f, more); id<MTLCommandBuffer> cb = [q commandBuffer];
    for (int m = 0; m < mips; m++) for (id<MTLTexture> x in @[t, t2]) [[cb renderCommandEncoderWithDescriptor:isdepth(f) ? dpass(x, MTLLoadActionClear, .75) : pass(x, m, MTLLoadActionClear, MTLClearColorMake(1, 1, 1, 1))] endEncoding];
    run(cb); } } usleep(3000); }
static id<MTLBuffer> out;
static void readback(id<MTLCommandBuffer> cb, id<MTLTexture> t, int level) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; int w = MAX(1, t.width >> level), h = MAX(1, t.height >> level);
  [b copyFromTexture:t sourceSlice:0 sourceLevel:level sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:w * 4 destinationBytesPerImage:w * 4 * h]; [b endEncoding]; }
static void expect(const char *what, int w, int h, int x0, uint32_t left, uint32_t right) { const uint32_t *p = out.contents; long n = 0; int fx = 0, fy = 0; uint32_t v = 0;
  for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (p[y * w + x] != (x < x0 ? left : right)) { if (!n++) { fx = x; fy = y; v = p[y * w + x]; } }
  if (n) { bad++; printf("FAIL %s: %ld of %d pixels, first %d,%d = %08x\n", what, n, w * h, fx, fy, v); } else printf("PASS %s\n", what); }
#define NAME(s) [NSString stringWithFormat:@"%s %dx%d levels %d", s, w, h, mips].UTF8String
int main(void) { @autoreleasepool { setvbuf(stdout, 0, _IOLBF, 0); dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError *e = nil;
  id<MTLLibrary> l = [dev newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; struct V { float4 p [[position]]; float2 u; };"
    "vertex V vs(uint v [[vertex_id]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); return { float4(p * 2 - 1, 0, 1), p }; }"
    "fragment float4 fs(V i [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant float &lod [[buffer(0)]]) { return t.sample(s, i.u, level(lod)); }"
    "kernel void cs(texture2d<float> t [[texture(0)]], device uint *o [[buffer(0)]], constant uint2 &a [[buffer(1)]], uint2 g [[thread_position_in_grid]]) { o[g.y * a.x + g.x] = pack_float_to_unorm4x8(t.read(g, a.y)); }" options:nil error:&e];
  if (!l) { printf("FAIL library %s\n", e.localizedDescription.UTF8String); return 1; }
  MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [l newFunctionWithName:@"vs"]; pd.fragmentFunction = [l newFunctionWithName:@"fs"]; pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
  ps = [dev newRenderPipelineStateWithDescriptor:pd error:&e]; cs = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"cs"] error:&e]; MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.mipFilter = MTLSamplerMipFilterNearest; smp = [dev newSamplerStateWithDescriptor:sd];
  out = [dev newBufferWithLength:1600 * 1024 * 4 options:MTLResourceStorageModeShared]; const MTLPixelFormat F = MTLPixelFormatRGBA8Unorm; const MTLClearColor green = MTLClearColorMake(0, 1, 0, 1); const uint32_t G = 0xff00ff00;
  const int S[][3] = {{256, 128, 1}, {256, 128, 3}, {1600, 1024, 1}, {1600, 1024, 2}};
  for (int s = 0; s < 4; s++) { const int w = S[s][0], h = S[s][1], mips = S[s][2], w1 = w / 2, h1 = h / 2;
#define FRESH(more) dirty(w, h, mips, F, more); id<MTLTexture> t = target(w, h, mips, F, more); id<MTLCommandBuffer> cb = [q commandBuffer]; memset(out.contents, 0xAB, out.length)
    @autoreleasepool { FRESH(0); [[cb renderCommandEncoderWithDescriptor:pass(t, 0, MTLLoadActionLoad, green)] endEncoding]; readback(cb, t, 0); run(cb); expect(NAME("load"), w, h, 0, 0, 0); }
    @autoreleasepool { FRESH(0); readback(cb, t, 0); run(cb); expect(NAME("blit read"), w, h, 0, 0, 0); }
    @autoreleasepool { FRESH(0); [[cb renderCommandEncoderWithDescriptor:pass(t, 0, MTLLoadActionDontCare, green)] endEncoding]; readback(cb, t, 0); run(cb); expect(NAME("don't care"), w, h, 0, 0, 0); }
    for (int m = 0; m < mips; m++) @autoreleasepool { FRESH(0); uint32_t a[2] = {(uint32_t)w >> m, (uint32_t)m}; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:cs]; [c setTexture:t atIndex:0]; [c setBuffer:out offset:0 atIndex:0]; [c setBytes:a length:8 atIndex:1];
      [c dispatchThreads:MTLSizeMake(w >> m, h >> m, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [c endEncoding]; run(cb); expect(NAME("compute read"), w >> m, h >> m, 0, 0, 0); }
    for (int view = 0; view < 2; view++) @autoreleasepool { FRESH(view ? MTLTextureUsagePixelFormatView : 0); id<MTLTexture> o = target(w, h, 1, F, MTLTextureUsageShaderWrite); float lod = 0; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:pass(o, 0, MTLLoadActionClear, green)];
      [r setRenderPipelineState:ps]; [r setFragmentTexture:view ? [t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB] : t atIndex:0]; [r setFragmentSamplerState:smp atIndex:0]; [r setFragmentBytes:&lod length:4 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [r endEncoding];
      readback(cb, o, 0); run(cb); expect(NAME(view ? "sampled view" : "sampled"), w, h, 0, 0, 0); }
    @autoreleasepool { FRESH(0); MTLRenderPassDescriptor *p = pass(t, 0, MTLLoadActionClear, green); p.renderTargetWidth = w1; p.renderTargetHeight = h; [[cb renderCommandEncoderWithDescriptor:p] endEncoding]; readback(cb, t, 0); run(cb); expect(NAME("clear, area of the left half"), w, h, w, G, 0); }
    @autoreleasepool { FRESH(0); memset(out.contents, 0x55, out.length); id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromBuffer:out sourceOffset:0 sourceBytesPerRow:w * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(w1, h, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
      readback(cb, t, 0); run(cb); expect(NAME("copy into the left half"), w, h, w1, 0x55555555, 0); }
    @autoreleasepool { FRESH(0); memset(out.contents, 0x55, out.length); id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromBuffer:out sourceOffset:0 sourceBytesPerRow:w * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(w, h, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
      readback(cb, t, 0); run(cb); expect(NAME("whole copy"), w, h, w, 0x55555555, 0); }
    for (int m = 1; m < mips; m++) for (int how = 0; how < 3; how++) @autoreleasepool { FRESH(0); id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:pass(t, 0, MTLLoadActionClear, green)]; [r endEncoding];
      if (how == 1) { run(cb); cb = [q commandBuffer]; } if (how == 2 && m + 1 < mips) [[cb renderCommandEncoderWithDescriptor:pass(t, m + 1, MTLLoadActionClear, green)] endEncoding];
      id<MTLTexture> o = target(w >> m, h >> m, 1, F, MTLTextureUsageShaderWrite); float lod = m; r = [cb renderCommandEncoderWithDescriptor:pass(o, 0, MTLLoadActionClear, green)];
      [r setRenderPipelineState:ps]; [r setFragmentTexture:t atIndex:0]; [r setFragmentSamplerState:smp atIndex:0]; [r setFragmentBytes:&lod length:4 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [r endEncoding];
      readback(cb, o, 0); run(cb); expect(NAME(how == 1 ? "level no pass wrote, next buffer" : "level no pass wrote"), w >> m, h >> m, 0, 0, 0);
      cb = [q commandBuffer]; readback(cb, t, 0); run(cb); expect(NAME("level 0 beside it"), w, h, w, G, 0); }
    if (mips > 1) for (int a = 0; a < 2; a++) @autoreleasepool { FRESH(0); for (int m = 0; m < mips; m++) [[cb renderCommandEncoderWithDescriptor:pass(t, m, m && a ? MTLLoadActionDontCare : MTLLoadActionClear, green)] endEncoding]; readback(cb, t, 1); run(cb); expect(NAME(a ? "second level, don't care" : "all levels in turn"), w1, h1, a ? 0 : w1, G, 0); }
    if (mips == 1) @autoreleasepool { dirty(w, h, 1, MTLPixelFormatDepth32Float, 0); id<MTLTexture> t = target(w, h, 1, MTLPixelFormatDepth32Float, 0); memset(out.contents, 0xAB, out.length); id<MTLCommandBuffer> cb = [q commandBuffer];
      [[cb renderCommandEncoderWithDescriptor:dpass(t, MTLLoadActionLoad, 0)] endEncoding]; readback(cb, t, 0); run(cb); expect(NAME("depth load"), w, h, 0, 0, 0); }
  }
  void (*mark)(int, int) = dlsym(RTLD_DEFAULT, "io_mark"); int (*made)(void) = dlsym(RTLD_DEFAULT, "io_made");
  if (mark && made) for (int s = 0; s < 4; s++) { for (int k = -20; k < 100; k++) @autoreleasepool { if (!k) mark(0, 0); id<MTLTexture> t = target(S[s][0], S[s][1], S[s][2], F, 0); id<MTLCommandBuffer> cb = [q commandBuffer];
      for (int m = 0; m < S[s][2]; m++) [[cb renderCommandEncoderWithDescriptor:pass(t, m, MTLLoadActionClear, green)] endEncoding]; run(cb); }
    const int n = made(); if (n > 10) bad++; printf("%s %d kernel objects for 100 targets of %dx%d with %d levels\n", n > 10 ? "FAIL" : "PASS", n, S[s][0], S[s][1], S[s][2]); }
  printf(bad ? "%d FAILED\n" : "ALL RIGHT\n", bad); return bad != 0; } }

// A 4x resolve that belongs to the render pass gives what a resolve at the end of the encoder gives, also when the encoder leaves the pass and draws on.
// Left half red (first draw), right half green (last draw), the rest of the target blue (clear). PASS or FAIL for every case.
#import <Metal/Metal.h>
static id<MTLDevice> d; static id<MTLLibrary> l; static id<MTLCommandQueue> q; static int bad;
static id<MTLTexture> T(int type, int f, int w, int mips, int n, int s) { MTLTextureDescriptor *t = [MTLTextureDescriptor new]; t.textureType = type; t.pixelFormat = f; t.width = t.height = w; t.mipmapLevelCount = mips; t.sampleCount = s;
  if (type == MTLTextureType3D) t.depth = n; else t.arrayLength = n; t.storageMode = MTLStorageModePrivate; t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; return [d newTextureWithDescriptor:t]; }
static id<MTLRenderPipelineState> P(NSString *f, int n, int s) { MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"v"]; p.fragmentFunction = [l newFunctionWithName:f]; p.rasterSampleCount = s;
  for (int i = 0; i < n; i++) p.colorAttachments[i].pixelFormat = 70; NSError *e; id r = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!r) printf("FAIL pipeline %s\n", e.localizedDescription.UTF8String); return r; }
// Three pixels of one level and slice: left, right, and (fill) one that no draw covers
static void look(id<MTLCommandBuffer> k, id<MTLTexture> t, int level, int slice, int z, id<MTLBuffer> b, int off) { int w = MAX(1, (int)t.width >> level); id<MTLBlitCommandEncoder> e = [k blitCommandEncoder];
  const int x[3] = { w / 8, w - 1 - w / 8, w / 2 }; for (int i = 0; i < 3; i++) [e copyFromTexture:t sourceSlice:slice sourceLevel:level sourceOrigin:MTLOriginMake(x[i], i == 2 ? w - 1 : 1, z) sourceSize:MTLSizeMake(1, 1, 1) toBuffer:b destinationOffset:off + i * 256 destinationBytesPerRow:256 destinationBytesPerImage:256]; [e endEncoding]; }
int main(void) { @autoreleasepool { setbuf(stdout, 0); d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e;
  l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; struct O2 { float4 a [[color(0)]]; float4 b [[color(1)]]; };\n"
    "vertex float4 v(uint i [[vertex_id]]) { return float4(float((i << 1) & 2) * 2 - 1, float(i & 2) * 2 - 1, .5, 1); }\nfragment float4 r() { return float4(1, 0, 0, 1); }\nfragment float4 g() { return float4(0, 1, 0, 1); }\n"
    "fragment O2 r2() { return { float4(1, 0, 0, 1), float4(1, 0, 0, 1) }; }\nfragment O2 g2() { return { float4(0, 1, 0, 1), float4(0, 1, 0, 1) }; }\n"
    "fragment float4 fetch(float4 c [[color(0)]]) { return float4(c.r, 1 - c.g, 0, 1); }\nfragment float4 old(float4 p [[position]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(p.xy)); }\n" options:nil error:&e];
  if (!l) { printf("FAIL %s\n", e.localizedDescription.UTF8String); return 1; }
  id r = P(@"r", 1, 4), g = P(@"g", 1, 4), r2 = P(@"r2", 2, 4), g2 = P(@"g2", 2, 4), old = P(@"old", 1, 4);
  static const struct { const char *n; int type, mips, nl, level, slice, z, two, unknown, brk, store, small, empty, old; } c[] = {
    { "plain", 2, 1, 1 }, { "store and resolve", 2, 1, 1, .store = 1 }, { "level 2", 2, 3, 1, .level = 2 }, { "slice 3", 3, 1, 5, .slice = 3 }, { "level and slice", 3, 2, 3, .level = 1, .slice = 2 },
    { "plane 5 of a volume", 7, 1, 8, .z = 5 }, { "plane 2, level 1", 7, 2, 8, .level = 1, .z = 2 }, { "two targets, both", 2, 1, 1, .two = 3 }, { "two targets, only the second", 2, 1, 1, .two = 2 }, { "two targets, only the first", 2, 1, 1, .two = 1 },
    { "decided late", 2, 1, 1, .unknown = 1 }, { "decided late, no resolve", 2, 1, 1, .unknown = 2 }, { "left by a barrier", 2, 1, 1, .brk = 1 }, { "left by a second pipeline shape", 2, 1, 1, .brk = 2 }, { "left by a query", 2, 1, 1, .brk = 3 },
    { "level, left by a barrier", 2, 3, 1, .level = 1, .brk = 1 }, { "resolve texture larger", 2, 1, 1, .small = 1 }, { "no draw", 2, 1, 1, .empty = 1 }, { "resolve texture read by the last draw", 2, 1, 1, .old = 1 }, { "the same, bound before the first draw", 2, 1, 1, .old = 2 } };
  for (int i = 0; i < (int)(sizeof c / sizeof *c); i++) @autoreleasepool { const int W = 64; id<MTLTexture> m[2], t[2]; id<MTLBuffer> b = [d newBufferWithLength:4096 options:0], vb = [d newBufferWithLength:64 options:0];
    id<MTLCommandBuffer> k = [q commandBuffer]; MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; const int nc = c[i].two ? 2 : 1, tw = (c[i].small ? 2 * W : W) << c[i].level;
    for (int j = 0; j < nc; j++) { m[j] = T(4, 70, W, 1, 1, 4); t[j] = T(c[i].type, 70, tw, c[i].mips, c[i].nl, 1);
      // every level, slice and plane starts yellow
      for (int lv = 0; lv < c[i].mips; lv++) for (int s = 0; s < (c[i].type == 7 ? MAX(1, c[i].nl >> lv) : c[i].nl); s++) { MTLRenderPassDescriptor *f = [MTLRenderPassDescriptor new]; f.colorAttachments[0].texture = t[j]; f.colorAttachments[0].level = lv;
        if (c[i].type == 7) f.colorAttachments[0].depthPlane = s; else f.colorAttachments[0].slice = s; f.colorAttachments[0].loadAction = MTLLoadActionClear; f.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 0, 1); f.colorAttachments[0].storeAction = MTLStoreActionStore; [[k renderCommandEncoderWithDescriptor:f] endEncoding]; }
      MTLRenderPassColorAttachmentDescriptor *a = p.colorAttachments[j]; a.texture = m[j]; a.loadAction = MTLLoadActionClear; a.clearColor = MTLClearColorMake(0, 0, 1, 1); const int res = !c[i].two || (c[i].two >> j & 1);
      a.storeAction = c[i].unknown ? MTLStoreActionUnknown : !res ? MTLStoreActionStore : c[i].store ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionMultisampleResolve;
      if (res) { a.resolveTexture = t[j]; a.resolveLevel = c[i].level; if (c[i].type == 7) a.resolveDepthPlane = c[i].z; else a.resolveSlice = c[i].slice; } }
    if (c[i].brk == 3) p.visibilityResultBuffer = vb;
    id<MTLRenderCommandEncoder> x = [k renderCommandEncoderWithDescriptor:p]; const MTLScissorRect L = { 0, 0, W / 4, W }, R = { W - W / 4, 0, W / 4, W };
    if (!c[i].empty) { if (c[i].old == 2) [x setFragmentTexture:t[0] atIndex:0]; [x setRenderPipelineState:nc == 2 ? r2 : r]; if (c[i].brk == 3) [x setVisibilityResultMode:MTLVisibilityResultModeCounting offset:0]; [x setScissorRect:L]; [x drawPrimitives:3 vertexStart:0 vertexCount:3];
      if (c[i].brk == 1) [x memoryBarrierWithScope:MTLBarrierScopeRenderTargets afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageFragment];
      if (c[i].brk == 2) { id s = P(@"fetch", 1, 4); if (s) { [x setRenderPipelineState:s]; [x setScissorRect:R]; [x drawPrimitives:3 vertexStart:0 vertexCount:3]; } }
      if (c[i].brk == 3) [x setVisibilityResultMode:MTLVisibilityResultModeCounting offset:8];
      if (c[i].old) { if (c[i].old == 1) [x setFragmentTexture:t[0] atIndex:0]; [x setRenderPipelineState:old]; } else [x setRenderPipelineState:nc == 2 ? g2 : g];
      [x setScissorRect:R]; [x drawPrimitives:3 vertexStart:0 vertexCount:3]; }
    if (c[i].unknown) [x setColorStoreAction:c[i].unknown == 1 ? MTLStoreActionMultisampleResolve : MTLStoreActionStore atIndex:0]; [x endEncoding];
    for (int j = 0; j < nc; j++) look(k, t[j], c[i].level, c[i].type == 7 ? 0 : c[i].slice, c[i].z, b, j * 1024);
    if (c[i].mips > 1 || c[i].nl > 1) look(k, t[0], c[i].mips > 1 ? !c[i].level ? 1 : 0 : 0, 0, 0, b, 2048);   // a neighbour keeps its yellow
    [k commit]; [k waitUntilCompleted]; int ok = k.status == 4; char got[200] = "";
    for (int j = 0; j < nc; j++) { const int res = c[i].unknown == 2 ? 0 : !c[i].two || (c[i].two >> j & 1); for (int n = 0; n < 3; n++) { const uint32_t v = *(uint32_t *)((char *)b.contents + j * 1024 + n * 256);
      const uint32_t Y = 0xff00ffff, B = 0xffff0000, big = c[i].small && n, want = !res ? Y : big ? Y : c[i].empty || n == 2 ? B : n == 0 ? c[i].small ? B : 0xff0000ff : c[i].old ? Y : 0xff00ff00; ok &= v == want; sprintf(got + strlen(got), " %08x%s", v, v == want ? "" : "!"); } }
    if (c[i].mips > 1 || c[i].nl > 1) for (int n = 0; n < 3; n++) { const uint32_t v = *(uint32_t *)((char *)b.contents + 2048 + n * 256); ok &= v == 0xff00ffff; if (v != 0xff00ffff) sprintf(got + strlen(got), " neighbour %08x", v); }
    printf("%s %s: status %ld%s\n", ok ? "PASS" : "FAIL", c[i].n, (long)k.status, got); bad |= !ok; }
  return bad; } }

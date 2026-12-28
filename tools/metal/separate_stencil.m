// Depth and stencil in two textures: every depth format and sample count, levels, slices, layers, load, store and resolve.
// Two passes: the first writes depth 0.3 and stencil 9 on the left half, the second loads both and draws only where depth is EQUAL and stencil is 9.
// separate_stencil [dry] [case ...]   dry = nothing is executed (needs a Mesa build that prints the commands and does not submit them)
#import <Metal/Metal.h>
#define F(x) MTLPixelFormat##x
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 p [[position]]; uint l [[render_target_array_index]]; };\n"
"vertex V vs(uint v [[vertex_id]], uint i [[instance_id]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); return { float4(p * 2 - 1, 0.3, 1), i }; }\n"
"fragment float4 fs() { return float4(0, 1, 0, 1); }\n"
"kernel void rd(depth2d<float> d [[texture(0)]], texture2d<uint> s [[texture(1)]], device float4 *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) { o[g.y * 64 + g.x] = float4(d.read(g), float(s.read(g).x), 0, 0); }\n";
typedef struct { const char *n; int d, s, samp, level, slice, layers, filt; } C;
#define ROW(N, f, st) { N ".1", f, st, 1 }, { N ".2", f, st, 2 }, { N ".4", f, st, 4 }, { N ".8", f, st, 8 }, { N ".1.level", f, st, 1, 1 }, { N ".1.slice", f, st, 1, 0, 2 }, { N ".1.layers", f, st, 1, 0, 1, 2 }, \
  { N ".4.slice", f, st, 4, 0, 2 }, { N ".4.layers", f, st, 4, 0, 1, 2 }, { N ".4.min", f, st, 4, 0, 0, 0, 1 }, { N ".4.max", f, st, 4, 0, 0, 0, 2 }
static const C cases[] = { ROW("packed", F(Depth32Float_Stencil8), 0), ROW("d32", F(Depth32Float), F(Stencil8)), ROW("d32s8", F(Depth32Float_Stencil8), F(Stencil8)),
  ROW("two", F(Depth32Float_Stencil8), F(Depth32Float_Stencil8)), ROW("d16", F(Depth16Unorm), F(Stencil8)) };
static id<MTLDevice> dev; static id<MTLLibrary> lib; static BOOL dry; static int failed;
static id<MTLTexture> tex(int f, int samp, int level, int slices) {
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:64 << level height:64 << level mipmapped:NO];
  t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView; t.storageMode = MTLStorageModePrivate; t.sampleCount = samp; t.arrayLength = slices; t.mipmapLevelCount = level + 1;
  t.textureType = samp > 1 ? (slices > 1 ? MTLTextureType2DMultisampleArray : MTLTextureType2DMultisample) : slices > 1 ? MTLTextureType2DArray : MTLTextureType2D; return [dev newTextureWithDescriptor:t]; }
static void run(const C *c) { @autoreleasepool {
  fprintf(stderr, "case %s\n", c->n); NSError *e = nil; const int L = c->layers ?: 1, slices = c->slice || c->layers ? 4 : 1, sf = c->s ?: c->d;
  if (c->samp > 1 && ![dev supportsTextureSampleCount:c->samp]) { printf("PASS %s (no such sample count)\n", c->n); return; }
  id<MTLTexture> d = tex(c->d, c->samp, c->level, slices), s = c->s ? tex(c->s, c->samp, c->level, slices) : d, k = tex(F(RGBA8Unorm), c->samp, 0, L), kr = c->samp > 1 ? tex(F(RGBA8Unorm), 1, 0, L) : k;
  id<MTLTexture> dr = c->samp > 1 ? tex(c->d, 1, c->level, slices) : d, sr = c->samp > 1 ? (c->s ? tex(c->s, 1, c->level, slices) : dr) : s;
  MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:@"vs"]; p.fragmentFunction = [lib newFunctionWithName:@"fs"]; p.inputPrimitiveTopology = MTLPrimitiveTopologyClassTriangle;
  p.colorAttachments[0].pixelFormat = F(RGBA8Unorm); p.depthAttachmentPixelFormat = c->d; p.stencilAttachmentPixelFormat = sf; p.rasterSampleCount = c->samp;
  id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:p error:&e]; id<MTLComputePipelineState> rd = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"rd"] error:&e];
  if (!ps || !rd) { printf("FAIL %s: no pipeline: %s\n", c->n, e.localizedDescription.UTF8String); failed = 1; return; }
  id<MTLCommandQueue> q = [dev newCommandQueue]; id<MTLCommandBuffer> b = nil;
  for (int n = 0; n < 2; n++) {
    b = [q commandBuffer]; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
    r.colorAttachments[0].texture = k; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1); r.colorAttachments[0].storeAction = MTLStoreActionStore;
    r.depthAttachment.texture = d; r.stencilAttachment.texture = s; r.depthAttachment.level = r.stencilAttachment.level = c->level; r.depthAttachment.slice = r.stencilAttachment.slice = c->slice; if (c->layers) r.renderTargetArrayLength = L;
    r.depthAttachment.loadAction = r.stencilAttachment.loadAction = n ? MTLLoadActionLoad : MTLLoadActionClear; r.depthAttachment.clearDepth = 0.5; r.stencilAttachment.clearStencil = 3; r.depthAttachment.storeAction = r.stencilAttachment.storeAction = MTLStoreActionStore;
    if (n && c->samp > 1) { r.colorAttachments[0].resolveTexture = kr; r.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; r.depthAttachment.resolveTexture = dr; r.stencilAttachment.resolveTexture = sr;
      r.depthAttachment.resolveLevel = r.stencilAttachment.resolveLevel = c->level; r.depthAttachment.resolveSlice = r.stencilAttachment.resolveSlice = c->slice; r.depthAttachment.storeAction = r.stencilAttachment.storeAction = MTLStoreActionMultisampleResolve;
      r.depthAttachment.depthResolveFilter = c->filt; if (c->filt) r.stencilAttachment.stencilResolveFilter = MTLMultisampleStencilResolveFilterDepthResolvedSample; }
    MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new]; z.depthWriteEnabled = !n; z.depthCompareFunction = n ? MTLCompareFunctionEqual : MTLCompareFunctionLess; MTLStencilDescriptor *f = [MTLStencilDescriptor new];
    f.stencilCompareFunction = n ? MTLCompareFunctionEqual : MTLCompareFunctionAlways; f.depthStencilPassOperation = n ? MTLStencilOperationKeep : MTLStencilOperationReplace; z.frontFaceStencil = z.backFaceStencil = f;
    id<MTLRenderCommandEncoder> x = [b renderCommandEncoderWithDescriptor:r]; [x setRenderPipelineState:ps]; [x setDepthStencilState:[dev newDepthStencilStateWithDescriptor:z]]; [x setStencilReferenceValue:9];
    if (!n) [x setScissorRect:(MTLScissorRect){0, 0, 32, 64}]; [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:L]; [x endEncoding]; if (!n) { [b commit]; [b waitUntilCompleted]; } }
  id<MTLBuffer> kb = [dev newBufferWithLength:64 * 64 * 4 * L options:MTLResourceStorageModeShared], o = [dev newBufferWithLength:64 * 64 * 16 * L options:MTLResourceStorageModeShared];
  for (int l = 0; l < L; l++) { id<MTLBlitCommandEncoder> y = [b blitCommandEncoder]; [y copyFromTexture:kr sourceSlice:l sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 64, 1) toBuffer:kb destinationOffset:64 * 64 * 4 * l destinationBytesPerRow:256 destinationBytesPerImage:64 * 256]; [y endEncoding];
    id<MTLTexture> dv = [dr newTextureViewWithPixelFormat:c->d textureType:MTLTextureType2D levels:NSMakeRange(c->level, 1) slices:NSMakeRange(c->slice + l, 1)];
    id<MTLTexture> sv = [sr newTextureViewWithPixelFormat:sf == F(Depth32Float_Stencil8) ? F(X32_Stencil8) : sf textureType:MTLTextureType2D levels:NSMakeRange(c->level, 1) slices:NSMakeRange(c->slice + l, 1)];
    id<MTLComputeCommandEncoder> x = [b computeCommandEncoder]; [x setComputePipelineState:rd]; [x setTexture:dv atIndex:0]; [x setTexture:sv atIndex:1]; [x setBuffer:o offset:64 * 64 * 16 * l atIndex:0]; [x dispatchThreads:MTLSizeMake(64, 64, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [x endEncoding]; }
  [b commit]; [b waitUntilCompleted]; fprintf(stderr, "end %s\n", c->n); if (dry) return;
  int bk = 0, bd = 0, bs = 0; const uint32_t *kp = kb.contents; const float *op = o.contents; const float tol = c->d == F(Depth16Unorm) ? 1.0f / 65535 : 1e-6f;
  for (int i = 0; i < 64 * 64 * L; i++) { BOOL left = i % 64 < 32; bk += kp[i] != (left ? 0xFF00FF00u : 0xFFFF0000u); bd += fabsf(op[i * 4] - (left ? 0.3f : 0.5f)) > tol; bs += op[i * 4 + 1] != (left ? 9 : 3); }
  BOOL ok = b.status == MTLCommandBufferStatusCompleted && !(bk | bd | bs); failed |= !ok;
  printf("%s %s: wrong pixels: colour %d depth %d stencil %d%s\n", ok ? "PASS" : "FAIL", c->n, bk, bd, bs, b.error ? b.error.localizedDescription.UTF8String : ""); fflush(stdout); } }
int main(int n, char **v) { @autoreleasepool {
  dev = MTLCreateSystemDefaultDevice(); NSError *e = nil; int a = 1; if (n > 1 && !strcmp(v[1], "dry")) { dry = YES; a = 2; }
  lib = [dev newLibraryWithSource:src options:nil error:&e]; if (!lib) { printf("FAIL no library: %s\n", e.localizedDescription.UTF8String); return 1; }
  if (dry) { setenv("XG_DRY_RUN", "1", 1); id<MTLBuffer> f = [dev newBufferWithLength:256 options:MTLResourceStorageModeShared]; memset(f.contents, 0xAB, 256); id<MTLCommandBuffer> g = [[dev newCommandQueue] commandBuffer];
    id<MTLBlitCommandEncoder> h = [g blitCommandEncoder]; [h fillBuffer:f range:NSMakeRange(0, 256) value:7]; [h endEncoding]; [g commit]; [g waitUntilCompleted];
    if (*(unsigned char *)f.contents != 0xAB) { printf("refused: this Mesa executes in spite of XG_DRY_RUN\n"); return 3; } fprintf(stderr, "DRY RUN PROVED\n"); }
  for (unsigned i = 0; i < sizeof cases / sizeof *cases; i++) { BOOL sel = a >= n; for (int j = a; j < n; j++) sel |= !strcmp(v[j], cases[i].n); if (sel) run(&cases[i]); }
  return failed; } }

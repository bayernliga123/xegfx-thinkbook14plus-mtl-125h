// A render pass that is left without a pipeline because none could be built for it keeps what was drawn, and nothing crashes.
// no_pipeline_in_pass [dry|gpu [case ...]]; the failed build is made by a dictionary in the driver's pipeline object that answers "could not be built" for every pass.
#import <Metal/Metal.h>
#import <objc/runtime.h>
typedef struct { const char *n; int samp; } C;
static const C cases[] = { { "plain", 1 }, { "barrier", 1 }, { "barrier.targets", 1 }, { "barrier.twice", 1 }, { "depth.ms", 1 }, { "viewports", 1 }, { "viewports.barrier", 1 } };
@interface NoFit : NSMutableDictionary @end
@implementation NoFit
- (NSUInteger)count { return 0; } - (id)objectForKey:(id)k { return [NSNull null]; } - (id)objectForKeyedSubscript:(id)k { return [NSNull null]; }
- (NSEnumerator *)keyEnumerator { return @[].objectEnumerator; } - (void)setObject:(id)o forKey:(id)k {} - (void)setObject:(id)o forKeyedSubscript:(id)k {} - (void)removeObjectForKey:(id)k {}
@end
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\nvertex float4 vs(uint v [[vertex_id]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); return float4(p * 2 - 1, 0.25, 1); }\n"
"struct O2 { float4 a [[color(0)]]; float4 b [[color(1)]]; };\nfragment float4 f1() { return float4(1, 0, 0, 1); }\nfragment O2 f2() { return { float4(0, 1, 0, 1), float4(0, 1, 0, 1) }; }\n";
int main(int n, char **v) { @autoreleasepool {
  setvbuf(stdout, NULL, _IOLBF, 0); id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; int dry = n > 1 && !strcmp(v[1], "dry"), fails = 0;
  if (dry) { setenv("XG_DRY_RUN", "1", 1); id<MTLBuffer> f = [d newBufferWithLength:256 options:0]; memset(f.contents, 0xAB, 256); id<MTLCommandBuffer> g = [[d newCommandQueue] commandBuffer]; id<MTLBlitCommandEncoder> h = [g blitCommandEncoder]; [h fillBuffer:f range:NSMakeRange(0, 256) value:7]; [h endEncoding]; [g commit]; [g waitUntilCompleted];
    if (*(unsigned char *)f.contents != 0xAB) { printf("refused: this Mesa executes\n"); return 3; } fprintf(stderr, "DRY RUN PROVED\n"); }
  id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; id<MTLRenderPipelineState> (^P)(int, int, int) = ^(int two, int depth, int s) { MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vs"];
    if (!depth) { p.fragmentFunction = [l newFunctionWithName:two ? @"f2" : @"f1"]; p.colorAttachments[0].pixelFormat = 70; if (two) p.colorAttachments[1].pixelFormat = 70; } else p.depthAttachmentPixelFormat = 252; p.rasterSampleCount = s; NSError *x; return [d newRenderPipelineStateWithDescriptor:p error:&x]; };
  for (unsigned i = 0; i < sizeof cases / sizeof *cases; i++) { const char *c = cases[i].n; int sel = n < 3; for (int j = 2; j < n; j++) sel |= !strcmp(v[j], c); if (!sel) continue; fprintf(stderr, "case %s\n", c);
    id<MTLRenderPipelineState> good = P(0, 0, 1), none = P(1, 0, 1), zp = P(0, 1, 4); Ivar iv = class_getInstanceVariable([(id)none class], "_passVariants"); if (!good || !none || !zp || !iv) { printf("FAIL %s: no pipelines, or not this driver\n", c); fails++; continue; }
    object_setIvarWithStrongDefault(none, iv, [NoFit new]);
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:70 width:64 height:64 mipmapped:NO]; t.usage = 5; t.storageMode = 2; id<MTLTexture> a = [d newTextureWithDescriptor:t]; t.pixelFormat = 252; t.textureType = MTLTextureType2DMultisample; t.sampleCount = 4; id<MTLTexture> z = [d newTextureWithDescriptor:t];
    id<MTLCommandBuffer> k = [[d newCommandQueue] commandBuffer];
    if (!strcmp(c, "depth.ms")) { MTLRenderPassDescriptor *q = [MTLRenderPassDescriptor new]; q.depthAttachment.texture = z; q.depthAttachment.loadAction = 2; q.depthAttachment.storeAction = 1; q.depthAttachment.clearDepth = 1; id<MTLRenderCommandEncoder> x = [k renderCommandEncoderWithDescriptor:q]; MTLDepthStencilDescriptor *s = [MTLDepthStencilDescriptor new]; s.depthCompareFunction = 7; s.depthWriteEnabled = YES;
      [x setRenderPipelineState:zp]; [x setDepthStencilState:[d newDepthStencilStateWithDescriptor:s]]; [x drawPrimitives:3 vertexStart:0 vertexCount:3]; [x endEncoding]; }
    MTLRenderPassDescriptor *q = [MTLRenderPassDescriptor new]; q.colorAttachments[0].texture = a; q.colorAttachments[0].loadAction = 2; q.colorAttachments[0].storeAction = 1; q.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLRenderCommandEncoder> x = [k renderCommandEncoderWithDescriptor:q]; [x setRenderPipelineState:good]; [x setScissorRect:(MTLScissorRect){0, 0, 8, 64}]; [x drawPrimitives:3 vertexStart:0 vertexCount:3];
    [x setRenderPipelineState:none]; [x setScissorRect:(MTLScissorRect){32, 0, 8, 64}]; [x drawPrimitives:3 vertexStart:0 vertexCount:3];
    MTLViewport w[2] = { { 0, 0, 64, 64, 0, 1 }, { 0, 0, 32, 32, 0, 1 } }; MTLRenderStages S = MTLRenderStageFragment;
    if (!strcmp(c, "barrier") || !strcmp(c, "barrier.twice")) [x memoryBarrierWithScope:MTLBarrierScopeBuffers afterStages:S beforeStages:MTLRenderStageVertex];
    if (!strcmp(c, "barrier.targets")) [x memoryBarrierWithScope:MTLBarrierScopeRenderTargets | MTLBarrierScopeTextures afterStages:S beforeStages:S];
    if (!strcmp(c, "barrier.twice")) { [x drawPrimitives:3 vertexStart:0 vertexCount:3]; [x setRenderPipelineState:none]; [x memoryBarrierWithScope:MTLBarrierScopeTextures afterStages:S beforeStages:S]; }
    if (!strcmp(c, "depth.ms")) [x setFragmentTexture:z atIndex:0];
    if (!strncmp(c, "viewports", 9)) [x setViewports:w count:2];
    if (!strcmp(c, "viewports.barrier")) [x memoryBarrierWithScope:MTLBarrierScopeBuffers afterStages:S beforeStages:MTLRenderStageVertex];
    if (!strncmp(c, "viewports", 9)) [x setViewport:w[0]];
    [x setRenderPipelineState:good]; [x setScissorRect:(MTLScissorRect){16, 0, 8, 64}]; [x drawPrimitives:3 vertexStart:0 vertexCount:3]; [x endEncoding];
    id<MTLBuffer> b = [d newBufferWithLength:64 * 256 options:0]; id<MTLBlitCommandEncoder> y = [k blitCommandEncoder]; [y copyFromTexture:a sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 64, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:64 * 256]; [y endEncoding]; [k commit]; [k waitUntilCompleted];
    const unsigned *p = (unsigned *)b.contents + 64 * 40; int ok = k.status == 4 && p[4] == 0xff0000ff && p[20] == 0xff0000ff && p[12] == 0xffff0000 && p[36] == 0xffff0000;
    printf("%s %s: status %ld, before %08x, after %08x, not drawn %08x %08x\n", dry ? "dry" : ok ? "PASS" : "FAIL", c, (long)k.status, p[4], p[20], p[12], p[36]); fprintf(stderr, "end %s status %ld\n", c, (long)k.status); fails += !ok && !dry; }
  return fails != 0; } }

// render barriers inside one pass: each names several things, and everything it names must be seen by the draws after it.
// clang -fobjc-arc -framework Metal -framework Foundation barrier_scopes.m -o barrier_scopes ; barrier_scopes [name]
#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
static NSString *S = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float4 p [[position]]; float v [[flat]]; };\n"
"vertex V vq(uint v [[vertex_id]], constant float &z [[buffer(0)]]) { return V{float4(v==1?3.:-1., v==2?3.:-1., z, 1), 0}; }\n"
"fragment float4 fc(V i [[stage_in]], constant float &c [[buffer(0)]]) { return float4(c/255.); }\n"
"struct O2 { float4 a [[color(0)]]; float4 b [[color(1)]]; };\n"
"fragment O2 fc2(V i [[stage_in]], constant float &c [[buffer(0)]]) { return O2{float4(c/255.), float4((c+20)/255.)}; }\n"
// reads the pixel d to the left/above of this one
"fragment float4 fr(V i [[stage_in]], texture2d<float> t [[texture(0)]], constant int2 &d [[buffer(0)]]) { return t.read(uint2(int2(i.p.xy)-d)) + 10./255.; }\n"
"fragment O2 fr2(V i [[stage_in]], texture2d<float> t [[texture(0)]], constant int2 &d [[buffer(0)]]) { float4 c = t.read(uint2(int2(i.p.xy)-d)) + 10./255.; return O2{c, c}; }\n"
"fragment float4 fd(V i [[stage_in]], depth2d<float> t [[texture(0)]], constant int2 &d [[buffer(0)]]) { return float4(t.read(uint2(int2(i.p.xy)-d))); }\n"
"struct A { texture2d<float> t [[id(0)]]; };\n"
"fragment float4 fa(V i [[stage_in]], constant A &a [[buffer(1)]], constant int2 &d [[buffer(0)]]) { return a.t.read(uint2(int2(i.p.xy)-d)) + 10./255.; }\n"
"vertex V vt(uint v [[vertex_id]], texture2d<float> t [[texture(0)]], constant uint2 &at [[buffer(0)]]) { return V{float4(v==1?3.:-1., v==2?3.:-1., 0, 1), t.read(at).x + 10.f/255.f}; }\n"
"fragment float4 fv(V i [[stage_in]]) { return float4(i.v); }\n"
"fragment float4 fw(V i [[stage_in]], texture2d<float, access::write> t [[texture(0)]], constant uint &n [[buffer(0)]]) {\n"
"  uint2 x = uint2(i.p.xy); uint h = x.x; for (uint k = 0; k < n; k++) h = h*1664525u + 1013904223u; t.write(float4(h == 0x12345678u ? 0.5 : 1.), 255 - x); return float4(0.2); }\n";
static id<MTLDevice> d; static id<MTLLibrary> l; static id<MTLCommandQueue> q;
static id<MTLRenderPipelineState> pso(NSString *v, NSString *f, int ncol, BOOL depth) {
  MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; NSError *e = nil;
  r.vertexFunction = [l newFunctionWithName:v]; r.fragmentFunction = [l newFunctionWithName:f];
  for (int i = 0; i < ncol; i++) r.colorAttachments[i].pixelFormat = MTLPixelFormatRGBA8Unorm;
  if (depth) r.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
  id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:r error:&e]; if (!p) { printf("pipe %s\n", e.description.UTF8String); exit(2); } return p; }
static id<MTLTexture> tex(MTLPixelFormat f, MTLTextureUsage u) {
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:256 height:256 mipmapped:NO];
  t.usage = u; t.storageMode = MTLStorageModePrivate; return [d newTextureWithDescriptor:t]; }
static id<MTLRenderCommandEncoder> E;
static void rect(int x, int y) { [E setScissorRect:(MTLScissorRect){ x * 64, y * 64, 64, 64 }]; }   // the target is 4 x 4 squares
static void fill(id<MTLRenderPipelineState> p, float c, float z, int x, int y) { [E setRenderPipelineState:p]; [E setVertexBytes:&z length:4 atIndex:0]; [E setFragmentBytes:&c length:4 atIndex:0]; rect(x, y); [E drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
static void rd(id<MTLRenderPipelineState> p, int fx, int fy, int x, int y) { int32_t o[2] = { (x - fx) * 64, (y - fy) * 64 }; float z = 0; [E setRenderPipelineState:p]; [E setVertexBytes:&z length:4 atIndex:0]; [E setFragmentBytes:o length:8 atIndex:0]; rect(x, y); [E drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
#define SC(s) [E memoryBarrierWithScope:(s) afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageVertex | MTLRenderStageFragment]
enum { B = MTLBarrierScopeBuffers, T = MTLBarrierScopeTextures, RT = MTLBarrierScopeRenderTargets };
int main(int ac, char **av) { @autoreleasepool {
  d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; l = [d newLibraryWithSource:S options:nil error:&e]; if (!l) { printf("lib %s\n", e.description.UTF8String); return 2; }
  const char *names[] = { "one", "two-colours", "B-then-RT", "stale-rect", "stale-rect-no-draw-between", "stale-rect-after-res", "depth", "argbuf", "argbuf-second", "vertex", "vertex-second", "texture+RT", "RT-RT", "late-bind-two", "scissored-break", "depth-race", "bound-then-B" };
  int fails = 0;
  for (int m = 0; m < (int)(sizeof names / sizeof *names); m++) for (int round = 0; round < (m == 15 ? 30 : 1); round++) @autoreleasepool { if (ac > 1 && strcmp(av[1], names[m])) continue;
    const BOOL two = m == 1 || m == 13, dep = m == 6 || m == 15; const MTLTextureUsage U = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> t = tex(MTLPixelFormatRGBA8Unorm, U), t1 = tex(MTLPixelFormatRGBA8Unorm, U), ds = tex(MTLPixelFormatDepth32Float, U), w = tex(MTLPixelFormatRGBA8Unorm, MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite);
    id<MTLRenderPipelineState> pc = pso(@"vq", two ? @"fc2" : @"fc", two ? 2 : 1, dep), pr = pso(@"vq", two ? @"fr2" : @"fr", two ? 2 : 1, dep);
    id<MTLBuffer> o = [d newBufferWithLength:65536*4 options:MTLResourceStorageModeShared], dummy = [d newBufferWithLength:256 options:MTLResourceStorageModeShared];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new];
    for (int i = 0; i < (two ? 2 : 1); i++) { rp.colorAttachments[i].texture = i ? t1 : t; rp.colorAttachments[i].loadAction = MTLLoadActionClear; rp.colorAttachments[i].storeAction = MTLStoreActionStore; rp.colorAttachments[i].clearColor = MTLClearColorMake(200/255., 200/255., 200/255., 200/255.); }
    if (dep) { rp.depthAttachment.texture = ds; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = MTLStoreActionStore; }
    id<MTLCommandBuffer> cb = [q commandBuffer]; E = [cb renderCommandEncoderWithDescriptor:rp];
    int want[16]; for (int i = 0; i < 16; i++) want[i] = 200;
#define W(x, y, v) want[(y) * 4 + (x)] = (v)
    if (m == 0) { fill(pc, 100, 0, 0, 0); SC(RT); [E setFragmentTexture:t atIndex:0]; rd(pr, 0, 0, 1, 1); W(0,0,100); W(1,1,110); SC(RT); rd(pr, 1, 1, 2, 2); W(2,2,120); }
    if (m == 1) { fill(pc, 100, 0, 0, 0); SC(RT); [E setFragmentTexture:t atIndex:0]; rd(pr, 0, 0, 1, 1); W(0,0,100); W(1,1,110); }
    if (m == 2) { fill(pc, 100, 0, 0, 0); SC(B); SC(RT); [E setFragmentTexture:t atIndex:0]; rd(pr, 0, 0, 1, 1); W(0,0,100); W(1,1,110); }
    if (m >= 3 && m <= 5) { fill(pc, 100, 0, 0, 0); SC(RT); [E setFragmentTexture:t atIndex:0]; rd(pr, 0, 0, 1, 0); W(0,0,100); W(1,0,110);
      fill(pc, 150, 0, 0, 1); W(0,1,150);
      if (m == 5) { id<MTLResource> r[] = { dummy }; [E memoryBarrierWithResources:r count:1 afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageVertex]; } else SC(B);
      if (m != 4) { fill(pc, 180, 0, 0, 2); W(0,2,180); }
      SC(RT); rd(pr, 0, 1, 1, 1); W(1,1,160); if (m != 4) { rd(pr, 0, 2, 1, 2); W(1,2,190); } }
    if (m == 6) { MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthCompareFunction = MTLCompareFunctionAlways; dd.depthWriteEnabled = YES; [E setDepthStencilState:[d newDepthStencilStateWithDescriptor:dd]];
      fill(pc, 100, 0.4, 0, 0); W(0,0,100); fill(pc, 90, 0.6, 1, 0); W(1,0,90); SC(RT);
      dd.depthWriteEnabled = NO; [E setDepthStencilState:[d newDepthStencilStateWithDescriptor:dd]]; [E setFragmentTexture:ds atIndex:0];
      id<MTLRenderPipelineState> pd = pso(@"vq", @"fd", 1, YES); rd(pd, 0, 0, 0, 1); W(0,1,102); rd(pd, 1, 0, 1, 1); W(1,1,153); rd(pd, 2, 0, 2, 1); W(2,1,255); }
    if (m == 7 || m == 8) { id<MTLArgumentEncoder> ae = [[l newFunctionWithName:@"fa"] newArgumentEncoderWithBufferIndex:1]; id<MTLBuffer> ab = [d newBufferWithLength:ae.encodedLength options:0];
      [ae setArgumentBuffer:ab offset:0]; [ae setTexture:t atIndex:0]; id<MTLRenderPipelineState> pa = pso(@"vq", @"fa", 1, NO);
      fill(pc, 100, 0, 0, 0); W(0,0,100); SC(RT); [E useResource:t usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; [E setFragmentBuffer:ab offset:0 atIndex:1]; rd(pa, 0, 0, 1, 1); W(1,1,110);
      if (m == 8) { SC(RT); rd(pa, 1, 1, 2, 2); W(2,2,120); } }
    if (m == 9 || m == 10) { id<MTLRenderPipelineState> pv = pso(@"vt", @"fv", 1, NO); uint32_t at[2] = { 20, 20 };
      fill(pc, 100, 0, 0, 0); W(0,0,100); SC(RT); [E setRenderPipelineState:pv]; [E setVertexTexture:t atIndex:0]; [E setVertexBytes:at length:8 atIndex:0]; rect(1, 1); [E drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; W(1,1,110);
      if (m == 10) { SC(RT); at[0] = at[1] = 84; [E setVertexBytes:at length:8 atIndex:0]; rect(2, 2); [E drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; W(2,2,120); } }
    if (m == 11) { uint32_t n = 3000; float z = 0; [E setRenderPipelineState:pso(@"vq", @"fw", 1, NO)]; [E setVertexBytes:&z length:4 atIndex:0]; [E setFragmentTexture:w atIndex:0]; [E setFragmentBytes:&n length:4 atIndex:0]; [E drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
      for (int i = 0; i < 16; i++) want[i] = 51; SC(T | RT); rd(pr, 0, 0, 1, 1); W(1,1,265 > 255 ? 255 : 265); }
    if (m == 12) { fill(pc, 100, 0, 0, 0); SC(RT); SC(RT); SC(RT); [E setFragmentTexture:t atIndex:0]; rd(pr, 0, 0, 1, 1); W(0,0,100); W(1,1,110); }
    if (m == 13) { fill(pc, 100, 0, 0, 0); SC(B | RT); fill(pc, 50, 0, 1, 0); SC(B | RT); [E setFragmentTexture:t1 atIndex:0]; rd(pr, 1, 0, 1, 1); W(0,0,100); W(1,0,50); W(1,1,80); }
    if (m == 14) { [E setFragmentTexture:t atIndex:0]; rd(pr, 3, 3, 1, 1); W(1,1,210); fill(pc, 100, 0, 0, 0); W(0,0,100); fill(pc, 60, 0, 3, 3); W(3,3,60); SC(B | RT); rd(pr, 0, 0, 2, 0); W(2,0,110); fill(pc, 70, 0, 0, 3); W(0,3,70); SC(B); SC(B | RT); rd(pr, 0, 3, 2, 3); W(2,3,80); rd(pr, 3, 3, 2, 2); W(2,2,70); }
    if (m == 15) { MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES; [E setDepthStencilState:[d newDepthStencilStateWithDescriptor:dd]];
      for (int k = 0; k <= 400; k++) for (int x = 0; x < 4; x++) fill(pc, 100, 0.9 - k * 0.00125, x, 0);
      SC(RT); dd.depthWriteEnabled = NO; dd.depthCompareFunction = MTLCompareFunctionAlways; [E setDepthStencilState:[d newDepthStencilStateWithDescriptor:dd]]; [E setFragmentTexture:ds atIndex:0];
      id<MTLRenderPipelineState> pd = pso(@"vq", @"fd", 1, YES); for (int x = 0; x < 4; x++) { W(x,0,100); rd(pd, 3 - x, 0, x, 3); W(x,3,102); } }
    if (m == 16) { fill(pc, 100, 0, 0, 0); W(0,0,100); [E setFragmentTexture:t atIndex:0]; SC(B); SC(RT); rd(pr, 0, 0, 1, 1); W(1,1,110); }
    [E endEncoding]; id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(256,256,1) toBuffer:o destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:1024*256];
    [bl endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%-28s ERROR %s\n", names[m], cb.error.description.UTF8String); fails++; continue; }
    const uint8_t *p = o.contents; long bad = 0; char first[80] = "";
    for (int y = 0; y < 256; y++) for (int x = 0; x < 256; x++) { const int g = p[(y * 256 + x) * 4], n = want[y / 64 * 4 + x / 64]; if (abs(g - n) > 1 && !bad++) snprintf(first, sizeof first, " first at %d,%d got %d want %d", x, y, g, n); }
    if (m == 15 && !bad && round < 29) continue;
    printf("%-28s wrong %ld%s\n", names[m], bad, first); fails += bad != 0; }
  printf("%s %d bad\n", fails ? "FAIL" : "PASS", fails); return fails != 0; } }

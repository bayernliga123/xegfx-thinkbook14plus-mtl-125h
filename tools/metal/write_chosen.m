// write_chosen.m: a kernel writes textures that it picks at run time from an argument buffer: args[i].tex.write() and args.items[i].tex.write().
//   clang -fobjc-arc -framework Metal -framework Foundation write_chosen.m -o write_chosen
#import <Metal/Metal.h>
enum { N = 24, W = 16 };
static NSString *S = @"#include <metal_stdlib>\nusing namespace metal;\n"
 "struct One { texture2d<float, access::write> tex; uint tag; };\n"
 "struct Many { One items[24]; };\n"
 "kernel void rows(constant One *args [[buffer(0)]], uint2 p [[thread_position_in_grid]], uint g [[thread_index_in_threadgroup]]) {\n"
 "  uint i = (p.x + p.y * 16u) % 24u; for (uint k = 0; k < 24u; k++) { uint n = (i + k) % 24u; args[n].tex.write(float4(float(args[n].tag), float(p.x), float(p.y), 1.0f), p); } }\n"
 "kernel void inside(constant Many &args [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {\n"
 "  uint i = (p.x * 7u + p.y) % 24u; for (uint k = 0; k < 24u; k++) { uint n = (i + k) % 24u; args.items[n].tex.write(float4(float(args.items[n].tag), float(p.y), float(p.x), 2.0f), p); } }\n";
struct One { MTLResourceID tex; uint32_t tag, pad; };
int main(void) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, all = 0;
  id<MTLLibrary> l = [d newLibraryWithSource:S options:nil error:&e]; if (!l) { puts(e.localizedDescription.UTF8String); return 1; }
  for (int kind = 0; kind < 2; kind++) {
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:kind ? @"inside" : @"rows"] error:&e];
    if (!p) { printf("FAIL %s: no pipeline: %s\n", kind ? "inside" : "rows", e.localizedDescription.UTF8String); bad++; all++; continue; }
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:W height:W mipmapped:NO]; t.usage = MTLTextureUsageShaderWrite; t.storageMode = MTLStorageModeShared;
    NSMutableArray<id<MTLTexture>> *T = [NSMutableArray new]; id<MTLBuffer> a = [d newBufferWithLength:N * sizeof(struct One) options:0]; struct One *r = a.contents;
    for (int i = 0; i < N; i++) { [T addObject:[d newTextureWithDescriptor:t]]; r[i].tex = T[i].gpuResourceID; r[i].tag = 100 + i * 3; }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:p]; [c setBuffer:a offset:0 atIndex:0];
    for (id<MTLTexture> x in T) [c useResource:x usage:MTLResourceUsageWrite];
    [c dispatchThreads:MTLSizeMake(W, W, 1) threadsPerThreadgroup:MTLSizeMake(4, 4, 1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted];
    if (cb.error) { printf("FAIL %s: %s\n", kind ? "inside" : "rows", cb.error.localizedDescription.UTF8String); bad++; all++; continue; }
    for (int i = 0; i < N; i++) { static float o[W * W][4]; [T[i] getBytes:o bytesPerRow:W * 16 fromRegion:MTLRegionMake2D(0, 0, W, W) mipmapLevel:0]; int w = 0;
      for (int y = 0; y < W; y++) for (int x = 0; x < W; x++) { float *v = o[y * W + x]; if (v[0] != 100 + i * 3 || v[1] != (kind ? y : x) || v[2] != (kind ? x : y) || v[3] != (kind ? 2 : 1)) w++; }
      all++; if (w) { bad++; printf("FAIL %s texture %d: %d of %d pixels\n", kind ? "inside" : "rows", i, w, W * W); } }
  }
  printf("DONE %d checks, %d bad\n", all, bad); return bad != 0; } }

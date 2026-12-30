// first_use.m: what a program pays at its first dispatch must not come back in the next process, and a library file that changed must be read again.
//   clang -fobjc-arc -framework Metal -framework Foundation first_use.m -o first_use
//   first_use            first process: right results
//   first_use second     same store again: right results, and no kernel is compiled (each dispatch below 100 ms)
//   first_use file <dir> two libraries written to the same path one after the other: each load gives the functions of the file as it is now
// A pixel sampler and a threadgroup length are built into the kernel's module while the program encodes; offset 2 of a half buffer needs another one.
#import <Metal/Metal.h>
#include <time.h>
enum { N = 256, STEPS = 60 };
static int bad; static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static void check(NSString *n, BOOL ok, double ms) { printf("%s %s %.1f ms\n", ok ? "PASS" : "FAIL", n.UTF8String, ms); bad += !ok; }
static NSString *source(void) { NSMutableString *b = [NSMutableString new];
    for (int i = 0; i < STEPS; i++) [b appendFormat:@"  for (uint j = 0; j < 4 + (i & 3); j++) l[x] += float((x * %du + j) & 7u);\n  threadgroup_barrier(mem_flags::mem_threadgroup);\n", i * 2 + 3];
    return [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void f(device float *o [[buffer(0)]], const device half *h [[buffer(1)]], threadgroup float *l [[threadgroup(0)]], texture2d<float> t [[texture(0)]],\n"
        "  sampler s [[sampler(0)]], uint i [[thread_position_in_grid]], uint x [[thread_index_in_threadgroup]]) {\n  l[x] = float(h[i]);\n%@  o[i] = l[x] + t.sample(s, float2(1.5, 0.5)).x * 1000.0f;\n}\n", b]; }
static int file(id<MTLDevice> d, NSString *dir) { NSString *p = [dir stringByAppendingPathComponent:@"first_use.metallib"]; NSError *e = nil;
    for (int k = 0; k < 6; k++) { NSString *name = k & 1 ? @"kb" : @"ka"; MTLCompileOptions *o = [MTLCompileOptions new]; o.libraryType = MTLLibraryTypeDynamic; o.installName = @"@rpath/x.metallib";
        id<MTLLibrary> l = [d newLibraryWithSource:[NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void %@(device uint *o [[buffer(0)]]) { o[0] = 7; }\n", name] options:o error:&e];
        id<MTLDynamicLibrary> y = l ? [d newDynamicLibrary:l error:&e] : nil; if (![y serializeToURL:[NSURL fileURLWithPath:p] error:&e]) { printf("SKIP file: cannot write a library: %s\n", e.localizedDescription.UTF8String); return 0; }
        for (int again = 0; again < 2; again++) { double t = now(); id<MTLLibrary> r = k % 3 ? [d newLibraryWithURL:[NSURL fileURLWithPath:p] error:&e] : [d newLibraryWithFile:p error:&e]; t = now() - t;
            check([NSString stringWithFormat:@"file %d load %d has %@", k, again, name], [r.functionNames isEqualToArray:@[name]], t); } }
    return bad != 0; }
int main(int c, char **v) { @autoreleasepool { id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; if (c > 2) return file(d, @(v[2]));
    const BOOL second = c > 1; id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLFunction> f = [[d newLibraryWithSource:source() options:nil error:&e] newFunctionWithName:@"f"]; if (!f) { printf("FAIL compile %s\n", e.description.UTF8String); return 1; }
    id<MTLTexture> t = [d newTextureWithDescriptor:[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:4 height:1 mipmapped:NO]]; float px[4] = { 1, 2, 3, 4 }; [t replaceRegion:MTLRegionMake2D(0, 0, 4, 1) mipmapLevel:0 withBytes:px bytesPerRow:16];
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.normalizedCoordinates = NO; id<MTLSamplerState> s = [d newSamplerStateWithDescriptor:sd];
    id<MTLBuffer> o = [d newBufferWithLength:N * 4 options:0], h = [d newBufferWithLength:N * 2 + 2 options:0]; for (int i = 0; i <= N; i++) ((__fp16 *)h.contents)[i] = i;
    for (int size = 64; size >= 32; size /= 2) for (int off = 0; off < 2; off++) { memset(o.contents, 0, N * 4);
        const double t0 = now(); id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:f error:&e]; id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> en = [cb computeCommandEncoder];
        [en setComputePipelineState:ps]; [en setBuffer:o offset:0 atIndex:0]; [en setBuffer:h offset:off * 2 atIndex:1]; [en setThreadgroupMemoryLength:256 atIndex:0]; [en setTexture:t atIndex:0]; [en setSamplerState:s atIndex:0];
        [en dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(size, 1, 1)]; [en endEncoding]; [cb commit]; [cb waitUntilCompleted]; const double ms = now() - t0; int wrong = 0;
        for (int i = 0; i < N; i++) { float a = i + off; for (int k = 0; k < STEPS; k++) for (int j = 0; j < 4 + (i & 3); j++) a += ((i % size) * (k * 2 + 3) + j) & 7; wrong += ((float *)o.contents)[i] != a + 2000; }
        check([NSString stringWithFormat:@"group %d offset %d, %d wrong", size, off * 2, wrong], !wrong && (!second || ms < 100), ms); } }
    return bad != 0; }

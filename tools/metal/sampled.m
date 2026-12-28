// sampled <kind> <alive> <used> [buffers]: kernel time per command buffer while <alive> textures exist that a shader has sampled once (so each has its slot in
// the heap), and each command buffer samples <used> of them; kind: tex (private 256x256) or surf (IOSurface 256x256). The picture is checked.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <sys/resource.h>
#include <libproc.h>
#include <unistd.h>
static void now(double *u, double *s, double *i) { struct rusage_info_v4 r; proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&r); struct rusage g; getrusage(RUSAGE_SELF, &g);
    *u = g.ru_utime.tv_sec * 1e6 + g.ru_utime.tv_usec; *s = g.ru_stime.tv_sec * 1e6 + g.ru_stime.tv_usec; *i = r.ri_instructions / 1e3; }
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 p [[position]]; };\n"
"vertex V vs(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) }; }\n"
"fragment float4 fs(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.p.xy / 256.0); }\n";
int main(int c, char **v) { setlinebuf(stdout); @autoreleasepool {
    const int surf = !strcmp(v[1], "surf"), n = atoi(v[2]), used = atoi(v[3]), N = c > 4 ? atoi(v[4]) : 400; NSError *e = nil; int bad = 0;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e];
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [l newFunctionWithName:@"vs"]; pd.fragmentFunction = [l newFunctionWithName:@"fs"]; pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:pd error:&e]; if (!ps) { printf("FAIL %s\n", e.localizedDescription.UTF8String); return 1; }
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:256 height:256 mipmapped:NO]; t.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    NSMutableArray<id<MTLTexture>> *a = [NSMutableArray new]; t.storageMode = MTLStorageModePrivate; id<MTLTexture> out = [d newTextureWithDescriptor:t]; id<MTLBuffer> back = [d newBufferWithLength:256 * 256 * 4 options:0]; __block int errs = 0;
    MTLRenderPassDescriptor *(^pass)(id<MTLTexture>, uint32_t) = ^(id<MTLTexture> x, uint32_t col) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = x; p.colorAttachments[0].loadAction = MTLLoadActionClear;
        p.colorAttachments[0].clearColor = MTLClearColorMake((col & 255) / 255.0, (col >> 8 & 255) / 255.0, 0.25, 1); p.colorAttachments[0].storeAction = MTLStoreActionStore; return p; };
    id<MTLCommandBuffer> (^draw)(int, int) = ^(int first, int count) { id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:pass(out, 0)]; [r setRenderPipelineState:ps];
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; [r setFragmentSamplerState:[d newSamplerStateWithDescriptor:sd] atIndex:0];
        for (int k = 0; k < count; k++) { [r setFragmentTexture:a[(first + k) % n] atIndex:0]; [r setScissorRect:(MTLScissorRect){ k % 32 * 8, k / 32 % 32 * 8, 8, 8 }]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
        [r endEncoding]; return cb; };
    for (int i = 0; i < n; i++) @autoreleasepool { id<MTLTexture> x;
        if (surf) { IOSurfaceRef s = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth:@256, (id)kIOSurfaceHeight:@256, (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')}); t.storageMode = MTLStorageModeManaged; x = [d newTextureWithDescriptor:t iosurface:s plane:0]; CFRelease(s); }
        else { t.storageMode = MTLStorageModePrivate; x = [d newTextureWithDescriptor:t]; }
        [a addObject:x]; id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:pass(x, i)] endEncoding]; [cb commit]; }
    for (int i = 0; i < n; i += 64) { id<MTLCommandBuffer> cb = draw(i, MIN(64, n - i)); [cb commit]; [cb waitUntilCompleted]; }      // each sampled once
    double u0, s0, i0, u1, s1, i1; now(&u0, &s0, &i0);
    for (int k = 0; k < N; k++) @autoreleasepool { id<MTLCommandBuffer> cb = draw(k * 7, used); const int last = k == N - 1;
        if (last) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:out sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(256, 256, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:0]; [b endEncoding]; }
        [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) errs++; }
    now(&u1, &s1, &i1); const uint32_t *g = back.contents;
    for (int k = 0; k < used && k < 1024; k++) { const uint32_t i = ((N - 1) * 7 + k) % n, want = 0xff000000u | (i & 255) << 16 | (i >> 8 & 255) << 8 | 64, got = g[(k / 32 * 8 + 4) * 256 + k % 32 * 8 + 4]; if (got != want && bad++ < 4) printf("FAIL cell %d: %08x, expected %08x\n", k, got, want); }
    printf("%s %-4s %5d alive, %3d sampled: per command buffer user %.0f us, system %.0f us, %.0f thousand instructions; %d wrong, %d errors\n", bad || errs ? "FAIL" : "PASS", v[1], n, used, (u1 - u0) / N, (s1 - s0) / N, (i1 - i0) / N, bad, errs); return bad || errs;
} }

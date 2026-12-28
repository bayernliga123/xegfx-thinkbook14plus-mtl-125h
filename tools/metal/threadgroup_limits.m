// Compute: what a dispatch asks for against the limits. What the GPU cannot hand out (more than 64 KB of threadgroup memory, more than 1024 threads in a group) must not run. PASS or FAIL for every case.
// threadgroup_limits [dry [case ...]|gpu <case ...>]; without arguments everything. NEVER run mem.128k, mem.16m, static.* above 60k on a driver before 3b9bb66: it sends them to the GPU with an invalid size.
#import <Metal/Metal.h>
typedef struct { const char *n; const char *fn; unsigned tw, th, td, gx, gy, gz, tgmem; int kind, want; } C; // want: threads that ran, 0 = refused or empty, -1 = Metal does not define it; kind 0 threadgroups, 1 threads, 2 indirect
static const C cases[] = {
  { "ok", "k", 64,1,1, 4,1,1, .want=256 },
  { "mem.32k", "km", 64,1,1, 4,1,1, 32768, .want=256 },
  { "mem.64k", "km", 64,1,1, 4,1,1, 65536, .want=256 },
  { "mem.128k", "km", 64,1,1, 4,1,1, 131072, .want=0 },
  { "mem.16m", "km", 64,1,1, 4,1,1, 16777216, .want=0 },
  { "mem.none", "km", 64,1,1, 4,1,1, 0, .want=-1 },
  { "mem.odd", "km", 64,1,1, 4,1,1, 40000, .want=256 },
  { "static.32k", "ks32", 64,1,1, 4,1,1, .want=256 },
  { "static.60k", "ks60", 64,1,1, 4,1,1, .want=256 },
  { "static.128k", "ks128", 64,1,1, 4,1,1, .want=0 },
  { "static.plus", "ksm", 64,1,1, 4,1,1, 40000, .want=0 },
  { "tg.1024", "k", 1024,1,1, 4,1,1, .want=4096 },
  { "tg.2048", "k", 2048,1,1, 4,1,1, .want=0 },
  { "tg.1024x2", "k", 1024,2,1, 4,1,1, .want=0 },
  { "tg.huge", "k", 65536,65536,1, 1,1,1, .want=0 },
  { "tg.zero", "k", 0,1,1, 4,1,1, .want=0 },
  { "tg.reqd", "kr", 8,8,1, 4,1,1, .want=256 },
  { "grid.zero", "k", 64,1,1, 0,1,1, .want=0 },
  { "grid.70000y", "k", 1,1,1, 1,70000,1, .want=70000 },
  { "threads.odd", "k", 100,3,1, 1001,7,1, 0, 1, .want=7007 },
  { "ind.zero", "k", 64,1,1, 0,0,0, 0, 2, .want=0 },
  { "ind.ok", "k", 64,1,1, 4,1,1, 0, 2, .want=256 },
  { "ind.tg", "k", 4096,1,1, 4,1,1, 0, 2, .want=0 },
};
static const char *src = "#include <metal_stdlib>\nusing namespace metal;\n"
"kernel void k(device atomic_uint *o [[buffer(0)]], uint3 p [[thread_position_in_grid]]) { atomic_fetch_add_explicit(o, 1, memory_order_relaxed); }\n"
"kernel void kr(device atomic_uint *o [[buffer(0)]], uint3 p [[thread_position_in_grid]], uint i [[thread_index_in_threadgroup]]) { atomic_fetch_add_explicit(o, 1 + (i > 63), memory_order_relaxed); }\n"
"kernel void km(device atomic_uint *o [[buffer(0)]], threadgroup uint *t [[threadgroup(0)]], uint i [[thread_index_in_threadgroup]]) { t[i] = i; threadgroup_barrier(mem_flags::mem_threadgroup); atomic_fetch_add_explicit(o, t[63 - i] + i == 63, memory_order_relaxed); }\n"
"#define S(N, K) kernel void N(device atomic_uint *o [[buffer(0)]], uint i [[thread_index_in_threadgroup]]) { threadgroup uint t[K]; t[i * (K / 64)] = i; threadgroup_barrier(mem_flags::mem_threadgroup); atomic_fetch_add_explicit(o, t[(63 - i) * (K / 64)] + i == 63, memory_order_relaxed); }\n"
"S(ks32, 8192) S(ks60, 15360) S(ks128, 32768)\n"
"kernel void ksm(device atomic_uint *o [[buffer(0)]], threadgroup uint *u [[threadgroup(0)]], uint i [[thread_index_in_threadgroup]]) { threadgroup uint t[8192]; t[i] = i; u[i] = i; threadgroup_barrier(mem_flags::mem_threadgroup); atomic_fetch_add_explicit(o, t[63 - i] + u[i] == 63, memory_order_relaxed); }\n";
int main(int n, char **v) { @autoreleasepool {
  setvbuf(stdout, NULL, _IOLBF, 0); id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; int dry = n > 1 && !strcmp(v[1], "dry"), fails = 0; if (!dry && n > 1 && (n < 3 || strcmp(v[1], "gpu"))) { printf("refused\n"); return 2; }
  if (dry) { setenv("XG_DRY_RUN", "1", 1); id<MTLBuffer> f = [d newBufferWithLength:256 options:0]; memset(f.contents, 0xAB, 256); id<MTLCommandBuffer> g = [[d newCommandQueue] commandBuffer]; id<MTLBlitCommandEncoder> h = [g blitCommandEncoder]; [h fillBuffer:f range:NSMakeRange(0, 256) value:7]; [h endEncoding]; [g commit]; [g waitUntilCompleted];
    if (*(unsigned char *)f.contents != 0xAB) { printf("refused: this Mesa executes\n"); return 3; } fprintf(stderr, "DRY RUN PROVED\n"); }
  id<MTLLibrary> l = [d newLibraryWithSource:@(src) options:nil error:&e]; if (!l) { printf("no library %s\n", e.localizedDescription.UTF8String); return 1; } fprintf(stderr, "limit %lu\n", (unsigned long)d.maxThreadgroupMemoryLength);
  for (unsigned i = 0; i < sizeof cases / sizeof *cases; i++) { const C *c = &cases[i]; int sel = n < 3; for (int j = 2; j < n; j++) sel |= !strcmp(v[j], c->n); if (!sel) continue; fprintf(stderr, "case %s\n", c->n);
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(c->fn)] error:&e]; if (!p) { fails += c->want > 0; printf("%s %-12s no pipeline: %s\n", c->want > 0 ? "FAIL" : "PASS", c->n, e.localizedDescription.UTF8String); fprintf(stderr, "end %s none\n", c->n); continue; }
    id<MTLBuffer> o = [d newBufferWithLength:256 options:0]; memset(o.contents, 0, 256); unsigned *w = o.contents; w[16] = c->gx; w[17] = c->gy; w[18] = c->gz; id<MTLCommandBuffer> k = [[d newCommandQueue] commandBuffer]; id<MTLComputeCommandEncoder> x = [k computeCommandEncoder];
    [x setComputePipelineState:p]; [x setBuffer:o offset:0 atIndex:0]; if (c->tgmem) [x setThreadgroupMemoryLength:c->tgmem atIndex:0]; MTLSize t = MTLSizeMake(c->tw, c->th, c->td), g = MTLSizeMake(c->gx, c->gy, c->gz);
    if (c->kind == 1) [x dispatchThreads:g threadsPerThreadgroup:t]; else if (c->kind == 2) [x dispatchThreadgroupsWithIndirectBuffer:o indirectBufferOffset:64 threadsPerThreadgroup:t]; else [x dispatchThreadgroups:g threadsPerThreadgroup:t];
    [x endEncoding]; [k commit]; [k waitUntilCompleted]; int good = c->want < 0 || (w[0] == c->want && (k.status == 4 || !c->want)); fails += !dry && !good; printf("%s %-12s status %ld %s | static %lu count %u\n", dry ? "case" : good ? "PASS" : "FAIL", c->n, (long)k.status, k.error ? k.error.localizedDescription.UTF8String : "", (unsigned long)p.staticThreadgroupMemoryLength, w[0]); fprintf(stderr, "end %s status %ld\n", c->n, (long)k.status); }
  return fails != 0; } }

// Indirect command buffers that the GPU writes or changes: exact pixels and buffer words. Run without SPY.
#import <Metal/Metal.h>
#include <stdio.h>
#define N 16
static id<MTLDevice> d; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static id<MTLRenderPipelineState> ps, ps2, psMS; static id<MTLComputePipelineState> enc, encC, encD, rng, add, addAll, copyK;
static id<MTLBuffer> cells, vals, ib; static id<MTLTexture> tx; static int checks, bad; static id<MTLArgumentEncoder> ae;
static NSString *src = @"#include <metal_stdlib>\n#include <metal_command_buffer>\nusing namespace metal;\n"
"struct O { float4 p [[position]]; uint b [[flat]]; };\n"
"vertex O vs(uint v [[vertex_id]], uint b [[base_instance]], device const uint *cell [[buffer(0)]]) {\n"
"  float2 c = float2(v == 1 || v == 2 || v == 4, v == 2 || v == 4 || v == 5); O o; o.p = float4((float(*cell) + c.x) / 8 - 1, c.y * 2 - 1, 0.5, 1); o.b = b; return o; }\n"
"fragment uint fs(O i [[stage_in]], device const uint *v [[buffer(0)]]) { return *v + 1000 * i.b; }\n"
"fragment uint fs2(O i [[stage_in]], device const uint *v [[buffer(0)]]) { return *v + 1000 * i.b + 500000; }\n"
"struct A { command_buffer cb [[id(0)]]; render_pipeline_state ps [[id(1)]]; device uint *cells [[id(2)]]; device uint *vals [[id(3)]]; device uint *ib [[id(4)]]; compute_pipeline_state cs [[id(5)]]; };\n"
// bits: 1 pipeline, 2 buffers, 4 indexed, 8 skip odd slots (reset), 16 only the base instance changes with the value << 8
"kernel void enc(device const A &a [[buffer(0)]], constant uint &m [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
"  render_command c(a.cb, i); if ((m & 8) && (i & 1)) { c.reset(); return; }\n"
"  if (m & 1) c.set_render_pipeline_state(a.ps); if (m & 2) { c.set_vertex_buffer(a.cells + i, 0); c.set_fragment_buffer(a.vals + i, 0); }\n"
"  uint b = m >> 8; if ((m & 32) && i >= 6) { c.draw_indexed_primitives(primitive_type::triangle, i & 1 ? 6 : 0, (device uint *)nullptr, i & 1 ? 0 : 1, 0, b); return; }\n"
"  if (m & 4) c.draw_indexed_primitives(primitive_type::triangle, 6, a.ib, 1, 0, b); else c.draw_primitives(primitive_type::triangle, 0, 6, 1, b); }\n"
"kernel void copyK(device const A &a [[buffer(0)]], uint i [[thread_position_in_grid]]) { render_command to(a.cb, i + 8), from(a.cb, i); to.copy_command(from); from.reset(); }\n"
"kernel void encC(device const A &a [[buffer(0)]], uint i [[thread_position_in_grid]]) { compute_command c(a.cb, i); c.set_compute_pipeline_state(a.cs);\n"
"  c.set_kernel_buffer(a.vals + i * 8, 0); c.concurrent_dispatch_threads(uint3(i + 1, 1, 1), uint3(4, 1, 1)); }\n"
"kernel void encD(device const A &a [[buffer(0)]], uint i [[thread_position_in_grid]]) { compute_command c(a.cb, i); c.set_barrier(); c.concurrent_dispatch_threadgroups(uint3(2, 1, 1), uint3(4, 1, 1)); }\n"
"kernel void rng(device uint *r [[buffer(0)]]) { r[0] = 3; r[1] = 5; }\n"
"kernel void add(device uint *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = o[i] * 3 + 7; }\n"
"kernel void addAll(device const uint *s [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = s[i] + 1; }\n";
static void ok(const char *n, BOOL v, NSString *why) { checks++; bad += !v; printf("%s %s%s%s\n", v ? "PASS" : "FAIL", n, v ? "" : ": ", v ? "" : why.UTF8String); }
static id<MTLIndirectCommandBuffer> icb(BOOL pipe, BOOL bufs, NSUInteger n) {
    MTLIndirectCommandBufferDescriptor *x = [MTLIndirectCommandBufferDescriptor new];
    x.commandTypes = MTLIndirectCommandTypeDraw | MTLIndirectCommandTypeDrawIndexed; x.inheritPipelineState = !pipe; x.inheritBuffers = !bufs;
    x.maxVertexBufferBindCount = bufs ? 1 : 0; x.maxFragmentBufferBindCount = bufs ? 1 : 0;
    return [d newIndirectCommandBufferWithDescriptor:x maxCommandCount:n options:MTLResourceStorageModePrivate]; }
static id<MTLBuffer> args(id<MTLIndirectCommandBuffer> b, id<MTLComputePipelineState> cs) {
    id<MTLBuffer> a = [d newBufferWithLength:ae.encodedLength options:0]; [ae setArgumentBuffer:a offset:0];
    [ae setIndirectCommandBuffer:b atIndex:0]; [ae setRenderPipelineState:ps atIndex:1]; [ae setBuffer:cells offset:0 atIndex:2]; [ae setBuffer:vals offset:0 atIndex:3];
    [ae setBuffer:ib offset:0 atIndex:4]; if (cs) [ae setComputePipelineState:cs atIndex:5]; return a; }
static void encode(id<MTLCommandBuffer> c, id<MTLIndirectCommandBuffer> b, id<MTLBuffer> a, uint32_t m, NSUInteger n) {
    id<MTLComputeCommandEncoder> e = [c computeCommandEncoder]; [e setComputePipelineState:enc]; [e setBuffer:a offset:0 atIndex:0]; [e setBytes:&m length:4 atIndex:1];
    [e useResource:b usage:MTLResourceUsageWrite]; [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [e endEncoding]; }
static MTLRenderPassDescriptor *pass(BOOL load) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = tx;
    p.colorAttachments[0].loadAction = load ? MTLLoadActionLoad : MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(9, 0, 0, 0); p.colorAttachments[0].storeAction = MTLStoreActionStore; return p; }
static void use(id<MTLRenderCommandEncoder> e) { id<MTLResource> r[] = { cells, vals, ib }; [e useResources:r count:3 usage:MTLResourceUsageRead stages:MTLRenderStageVertex | MTLRenderStageFragment]; }
static id<MTLRenderCommandEncoder> begin(id<MTLCommandBuffer> c, BOOL load) { id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:pass(load)]; [e setRenderPipelineState:ps]; use(e); return e; }
static void bind(id<MTLRenderCommandEncoder> e, NSUInteger i) { [e setVertexBuffer:cells offset:4 * i atIndex:0]; [e setFragmentBuffer:vals offset:4 * i atIndex:0]; }
static NSString *done(id<MTLCommandBuffer> c) { [c commit]; [c waitUntilCompleted]; return c.status == MTLCommandBufferStatusCompleted ? nil : c.error.localizedDescription ?: @"error"; }
static void pix(const char *n, id<MTLCommandBuffer> c, NSUInteger (^want)(NSUInteger)) {
    NSString *e = done(c); if (e) { ok(n, NO, e); return; }
    uint32_t p[N * 4]; [tx getBytes:p bytesPerRow:N * 4 fromRegion:MTLRegionMake2D(0, 0, N, 4) mipmapLevel:0];
    for (NSUInteger y = 0; y < 4; y++) for (NSUInteger i = 0; i < N; i++) if (p[y * N + i] != want(i)) { ok(n, NO, [NSString stringWithFormat:@"pixel %lu is %u, want %lu", (unsigned long)i, p[y * N + i], (unsigned long)want(i)]); return; }
    ok(n, YES, nil); }
static id<MTLComputePipelineState> cps(NSString *n, BOOL i) { MTLComputePipelineDescriptor *x = [MTLComputePipelineDescriptor new]; x.computeFunction = [lib newFunctionWithName:n]; x.supportIndirectCommandBuffers = i;
    NSError *e = nil; id p = [d newComputePipelineStateWithDescriptor:x options:0 reflection:nil error:&e]; if (!p) printf("pipeline %s: %s\n", n.UTF8String, e.localizedDescription.UTF8String); return p; }
static void cpuSlot(id<MTLIndirectCommandBuffer> b, NSUInteger s, NSUInteger cell, NSUInteger base) { id<MTLIndirectRenderCommand> c = [b indirectRenderCommandAtIndex:s];
    [c setVertexBuffer:cells offset:4 * cell atIndex:0]; [c setFragmentBuffer:vals offset:4 * cell atIndex:0]; [c drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:1 baseInstance:base]; }
int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0); d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil;
    lib = [d newLibraryWithSource:src options:nil error:&e]; if (!lib) { printf("MSL %s\n", e.localizedDescription.UTF8String); return 1; }
    MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new]; rd.vertexFunction = [lib newFunctionWithName:@"vs"]; rd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    rd.colorAttachments[0].pixelFormat = MTLPixelFormatR32Uint; rd.supportIndirectCommandBuffers = YES; ps = [d newRenderPipelineStateWithDescriptor:rd error:&e];
    rd.fragmentFunction = [lib newFunctionWithName:@"fs2"]; ps2 = [d newRenderPipelineStateWithDescriptor:rd error:&e];
    enc = cps(@"enc", NO); encC = cps(@"encC", NO); encD = cps(@"encD", NO); copyK = cps(@"copyK", NO); rng = cps(@"rng", NO); add = cps(@"add", YES); addAll = cps(@"addAll", YES);
    if (!ps || !ps2 || !enc || !encC || !encD || !copyK) { printf("DONE 1 checks, 1 bad (no pipelines)\n"); return 1; }
    ae = [[lib newFunctionWithName:@"enc"] newArgumentEncoderWithBufferIndex:0];
    cells = [d newBufferWithLength:256 options:0]; vals = [d newBufferWithLength:1024 options:0]; ib = [d newBufferWithLength:64 options:0];
    for (uint32_t i = 0; i < N; i++) { ((uint32_t *)cells.contents)[i] = i; ((uint32_t *)vals.contents)[i] = 100 + i; } for (uint32_t i = 0; i < 6; i++) ((uint32_t *)ib.contents)[i] = i;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:N height:4 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    tx = [d newTextureWithDescriptor:td]; const NSRange all = NSMakeRange(0, N);
#define T @autoreleasepool
#define CB id<MTLCommandBuffer> c = [q commandBuffer]
#define ICB(p, b) id<MTLIndirectCommandBuffer> x = icb(p, b, N); id<MTLBuffer> a = args(x, nil)
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("same command buffer: draws", c, ^(NSUInteger i) { return 100 + i; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 7 | 2 << 8, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("same command buffer: indexed, base instance", c, ^(NSUInteger i) { return 2100 + i; }); }
    T { ICB(YES, YES); id<MTLCommandBuffer> c0 = [q commandBuffer]; encode(c0, x, a, 3, N); [c0 commit]; CB; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("earlier command buffer, not waited for", c, ^(NSUInteger i) { return 100 + i; }); }
    T { ICB(YES, YES); id<MTLCommandBuffer> c0 = [q commandBuffer]; encode(c0, x, a, 3, N); done(c0); CB; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("earlier command buffer, finished", c, ^(NSUInteger i) { return 100 + i; }); }
    T { ICB(YES, YES); id<MTLCommandBuffer> c0 = [q commandBuffer]; CB; [c0 enqueue]; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; encode(c0, x, a, 3, N); [c0 commit]; pix("earlier in the queue, encoded later", c, ^(NSUInteger i) { return 100 + i; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLBuffer> n = [d newBufferWithLength:64 options:0]; ((uint32_t *)n.contents)[8] = 2; ((uint32_t *)n.contents)[9] = 4; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x indirectBuffer:n indirectBufferOffset:32]; [r endEncoding];
        pix("range from a CPU buffer", c, ^(NSUInteger i) { return i >= 2 && i < 6 ? 100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLBuffer> n = [d newBufferWithLength:64 options:MTLResourceStorageModePrivate]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:rng]; [k setBuffer:n offset:16 atIndex:0]; [k dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [k endEncoding];
        id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x indirectBuffer:n indirectBufferOffset:16]; [r endEncoding]; pix("range written by the GPU in a private buffer", c, ^(NSUInteger i) { return i >= 3 && i < 8 ? 100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b resetCommandsInBuffer:x withRange:NSMakeRange(4, 6)]; [b optimizeIndirectCommandBuffer:x withRange:all]; [b endEncoding];
        id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("blit reset between", c, ^(NSUInteger i) { return i >= 4 && i < 10 ? (NSUInteger)9 : 100 + i; }); }
    T { CB; ICB(YES, YES); id<MTLIndirectCommandBuffer> y = icb(YES, YES, N); encode(c, x, a, 3, N); id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyIndirectCommandBuffer:x sourceRange:NSMakeRange(8, 8) destination:y destinationIndex:2]; [b resetCommandsInBuffer:x withRange:all]; [b endEncoding];
        id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:y withRange:all]; [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("blit copy, then the source is reset", c, ^(NSUInteger i) { return i >= 8 ? 100 + i : (NSUInteger)9; }); }
    T { CB; id<MTLIndirectCommandBuffer> x = icb(NO, YES, N), y = icb(NO, YES, N); for (int i = 0; i < N; i++) cpuSlot(x, i, i, 1); id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyIndirectCommandBuffer:x sourceRange:all destination:y destinationIndex:0]; [b resetCommandsInBuffer:x withRange:NSMakeRange(0, 8)]; [b endEncoding];
        id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:y withRange:all]; [r endEncoding]; pix("blit copy of CPU commands", c, ^(NSUInteger i) { return 1100 + i; });
        for (int round = 0; round < 2; round++) { CB; r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("  and the reset half stays empty", c, ^(NSUInteger i) { return i < 8 ? (NSUInteger)9 : 1100 + i; }); } }
    T { id<MTLIndirectCommandBuffer> x = icb(NO, YES, N); CB; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; for (int i = 0; i < N; i++) cpuSlot(x, i, i, 3); pix("CPU fills an empty buffer after the execute, before commit", c, ^(NSUInteger i) { return 3100 + i; }); }
    T { CB; ICB(YES, YES); for (int k = 1; k <= 2; k++) { encode(c, x, a, 3 | (k * 2) << 8 | (k == 2 ? 8 : 0), N); id<MTLRenderCommandEncoder> r = begin(c, k == 2); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; }
        pix("executed twice with a change between", c, ^(NSUInteger i) { return i & 1 ? 2100 + i : 4100 + i; }); }
    T { CB; ICB(NO, NO); encode(c, x, a, 0, 4); id<MTLRenderCommandEncoder> r = begin(c, NO); [r setRenderPipelineState:ps2]; for (int i = 0; i < 4; i++) { bind(r, i * 3); [r executeCommandsInBuffer:x withRange:NSMakeRange(i, 1)]; } [r endEncoding];
        pix("pipeline and buffers inherited (Chrome's multi-draw)", c, ^(NSUInteger i) { return i % 3 == 0 && i < 12 ? 500100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLRenderCommandEncoder> r = begin(c, NO); bind(r, 15); [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:1 baseInstance:7]; [r setScissorRect:(MTLScissorRect){ 0, 0, 12, 4 }]; uint32_t v = 77; 
        [r executeCommandsInBuffer:x withRange:NSMakeRange(4, 12)]; [r setRenderPipelineState:ps2]; bind(r, 5); [r setFragmentBytes:&v length:4 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:1 baseInstance:1]; [r endEncoding];
        pix("draws before and after, scissor, setBytes", c, ^(NSUInteger i) { return i == 15 ? (NSUInteger)7115 : i == 5 ? (NSUInteger)501077 : i >= 4 && i < 12 ? 100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, 8); id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:copyK]; [k setBuffer:a offset:0 atIndex:0]; [k useResource:x usage:MTLResourceUsageWrite]; [k dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [k endEncoding];
        id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:NSMakeRange(8, 8)]; [r endEncoding]; pix("copy_command and reset in the shader", c, ^(NSUInteger i) { return i < 4 ? 100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLParallelRenderCommandEncoder> p = [c parallelRenderCommandEncoderWithDescriptor:pass(NO)]; id<MTLRenderCommandEncoder> r[2] = { [p renderCommandEncoder], [p renderCommandEncoder] };
        for (int k = 1; k >= 0; k--) { [r[k] setRenderPipelineState:ps]; use(r[k]); [r[k] executeCommandsInBuffer:x withRange:NSMakeRange(k * 8 + 1, 6)]; [r[k] endEncoding]; } [p endEncoding];
        pix("two children of a parallel encoder", c, ^(NSUInteger i) { return (i & 7) >= 1 && (i & 7) < 7 ? 100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); id<MTLBuffer> pa = [d newBufferWithLength:a.length options:MTLResourceStorageModePrivate]; id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromBuffer:a sourceOffset:0 toBuffer:pa destinationOffset:0 size:a.length]; [b endEncoding];
        encode(c, x, pa, 3, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("argument buffer in private memory", c, ^(NSUInteger i) { return 100 + i; }); }
    T { CB; id<MTLIndirectCommandBuffer> x = icb(NO, YES, N); for (int i = 0; i < N; i++) cpuSlot(x, i, i, 0); id<MTLBuffer> a = args(x, nil); encode(c, x, a, 5 << 8, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding];
        pix("buffers from the CPU, draw from the GPU", c, ^(NSUInteger i) { return 5100 + i; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:pass(NO)]; [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; NSString *w = done(c); ok("a buffer nobody declared is an error", w != nil, @"completed"); if (w) printf("     %s\n", w.UTF8String); }
    T { CB; ICB(YES, YES); id<MTLBuffer> none = ib; ib = nil; a = args(x, nil); ib = none; id<MTLIndirectRenderCommand> k = [x indirectRenderCommandAtIndex:2]; [k drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:0 indexType:MTLIndexTypeUInt32 indexBuffer:[d newBufferWithLength:16 options:0] indexBufferOffset:0 instanceCount:1 baseVertex:0 baseInstance:0];
        [k reset]; encode(c, x, a, 3, 2); cpuSlot(x, 5, 5, 0); [[x indirectRenderCommandAtIndex:4] drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:0 instanceCount:1 baseInstance:0]; [[x indirectRenderCommandAtIndex:4] setRenderPipelineState:ps]; [[x indirectRenderCommandAtIndex:5] setRenderPipelineState:ps];
        id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("empty draws, CPU and GPU slots mixed", c, ^(NSUInteger i) { return i < 2 || i == 5 ? 100 + i : (NSUInteger)9; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3 | 32, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("draws of count 0 without an index buffer", c, ^(NSUInteger i) { return i < 6 ? 100 + i : (NSUInteger)9; }); }
    T { id<MTLHeap> h; MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.size = 1 << 20; hd.storageMode = MTLStorageModeShared; h = [d newHeapWithDescriptor:hd]; id<MTLBuffer> c1 = cells, v1 = vals, i1 = ib; cells = [h newBufferWithLength:256 options:0]; vals = [h newBufferWithLength:1024 options:0]; ib = [h newBufferWithLength:64 options:0];
        memcpy(cells.contents, c1.contents, 256); memcpy(vals.contents, v1.contents, 1024); memcpy(ib.contents, i1.contents, 64); CB; ICB(YES, YES); encode(c, x, a, 7, N); id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:pass(NO)]; [r useHeap:h stages:MTLRenderStageVertex | MTLRenderStageFragment];
        [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("buffers known through useHeap only", c, ^(NSUInteger i) { return 100 + i; }); cells = c1; vals = v1; ib = i1; }
    T { id<MTLSharedEvent> ev = [d newSharedEvent]; id<MTLCommandQueue> q2 = [d newCommandQueue]; ICB(YES, YES); CB; [c encodeWaitForEvent:ev value:2]; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; [c commit];
        id<MTLCommandBuffer> c2 = [q2 commandBuffer]; [c2 encodeWaitForEvent:ev value:1]; encode(c2, x, a, 3, N); [c2 encodeSignalEvent:ev value:2]; [c2 commit]; usleep(20000); ev.signaledValue = 1; 
        [c waitUntilCompleted]; pix("two queues and a shared event", [q commandBuffer], ^(NSUInteger i) { return 100 + i; }); }
    T { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLBuffer> vb = [d newBufferWithLength:64 options:0]; memset(vb.contents, 0xee, 64); MTLRenderPassDescriptor *p = pass(NO); p.visibilityResultBuffer = vb; id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:p]; [r setRenderPipelineState:ps]; use(r); bind(r, 0);
        [r setVisibilityResultMode:MTLVisibilityResultModeCounting offset:8]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6]; [r executeCommandsInBuffer:x withRange:NSMakeRange(0, 5)]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
        [r setVisibilityResultMode:MTLVisibilityResultModeCounting offset:16]; bind(r, 9); [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6]; [r endEncoding]; NSString *w = done(c); const uint64_t *o = vb.contents;
        ok("visibility counts across the execute", !w && o[1] == 28 && o[2] == 4, w ?: [NSString stringWithFormat:@"%llu %llu, want 28 4", o[1], o[2]]); }
    T { CB; id<MTLBuffer> o = vals; vals = [d newBufferWithLength:1024 options:0]; MTLIndirectCommandBufferDescriptor *xd = [MTLIndirectCommandBufferDescriptor new]; xd.commandTypes = MTLIndirectCommandTypeConcurrentDispatchThreads; xd.maxKernelBufferBindCount = 1; xd.inheritPipelineState = NO; xd.inheritBuffers = NO;
        id<MTLIndirectCommandBuffer> x = [d newIndirectCommandBufferWithDescriptor:xd maxCommandCount:8 options:MTLResourceStorageModePrivate]; id<MTLBuffer> a = args(x, add), out = [d newBufferWithLength:256 options:0]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder];
        [k setComputePipelineState:encC]; [k setBuffer:a offset:0 atIndex:0]; [k useResource:x usage:MTLResourceUsageWrite]; [k dispatchThreads:MTLSizeMake(8, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [k memoryBarrierWithScope:MTLBarrierScopeBuffers];
        [k useResource:vals usage:MTLResourceUsageRead | MTLResourceUsageWrite]; [k executeCommandsInBuffer:x withRange:NSMakeRange(0, 8)]; [k memoryBarrierWithScope:MTLBarrierScopeBuffers]; [k executeCommandsInBuffer:x withRange:NSMakeRange(0, 8)]; [k memoryBarrierWithScope:MTLBarrierScopeBuffers];
        [k setComputePipelineState:addAll]; [k setBuffer:vals offset:0 atIndex:0]; [k setBuffer:out offset:0 atIndex:1]; [k dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(8, 1, 1)]; [k endEncoding]; NSString *w = done(c);
        for (uint32_t i = 0; !w && i < 64; i++) { uint32_t want = (i & 7) <= i / 8 ? 29 : 1; if (((uint32_t *)out.contents)[i] != want) w = [NSString stringWithFormat:@"word %u is %u, want %u", i, ((uint32_t *)out.contents)[i], want]; }
        ok("dispatches of exact threads, encoded and run twice in one compute pass", !w, w); vals = o; }
    T { CB; MTLIndirectCommandBufferDescriptor *xd = [MTLIndirectCommandBufferDescriptor new]; xd.commandTypes = MTLIndirectCommandTypeConcurrentDispatch; xd.inheritPipelineState = YES; xd.inheritBuffers = YES; id<MTLIndirectCommandBuffer> x = [d newIndirectCommandBufferWithDescriptor:xd maxCommandCount:3 options:0];
        id<MTLBuffer> a = args(x, add), o = [d newBufferWithLength:64 options:0]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:encD]; [k setBuffer:a offset:0 atIndex:0]; [k useResource:x usage:MTLResourceUsageWrite]; [k dispatchThreads:MTLSizeMake(3, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [k endEncoding];
        k = [c computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent]; [k setComputePipelineState:add]; [k setBuffer:o offset:0 atIndex:0]; [k executeCommandsInBuffer:x withRange:NSMakeRange(0, 3)]; [k endEncoding]; NSString *w = done(c); const uint32_t *p = o.contents;
        for (int i = 0; !w && i < 16; i++) if (p[i] != (i < 8 ? 91 : 0)) w = [NSString stringWithFormat:@"word %d is %u", i, p[i]]; ok("barriers between inherited dispatches", !w, w); }
    T { for (int k = 0; k < 2; k++) { CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; } CB; ICB(YES, YES); encode(c, x, a, 3, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; pix("command buffers dropped without commit", c, ^(NSUInteger i) { return 100 + i; }); }
    T { NSMutableArray *l = [NSMutableArray new]; ICB(YES, YES); for (int k = 0; k < 40; k++) { CB; encode(c, x, a, 3 | k << 8, N); id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; [c commit]; [l addObject:c]; } for (id<MTLCommandBuffer> c in l) [c waitUntilCompleted]; pix("40 frames in flight, one indirect buffer", [q commandBuffer], ^(NSUInteger i) { return 39100 + i; }); }
    // last: this case switches the process to late replay
    T { id<MTLIndirectCommandBuffer> x = icb(NO, YES, N); for (int k = 0; k < 2; k++) { for (int i = 0; i < N; i++) { [[x indirectRenderCommandAtIndex:i] reset]; cpuSlot(x, i, i, 1); } CB; id<MTLRenderCommandEncoder> r = begin(c, NO); [r executeCommandsInBuffer:x withRange:all]; [r endEncoding]; cpuSlot(x, 3, 3, 8);
        if (k == 0) { NSString *w = done(c); uint32_t p[N]; [tx getBytes:p bytesPerRow:N * 4 fromRegion:MTLRegionMake2D(0, 0, N, 1) mipmapLevel:0]; ok("CPU change between execute and commit: right or an error", w || p[3] == 8103, @"stale picture"); printf("     %s\n", w ? w.UTF8String : "right"); }
        else pix("  the second time", c, ^(NSUInteger i) { return i == 3 ? (NSUInteger)8103 : 1100 + i; }); } }
    printf("DONE %d checks, %d bad\n", checks, bad); return bad != 0; } }

// loopq: the completion loop with several queues at once. Long work on one queue, short command buffers on two others, bursts that share one submission, events between queues and from the CPU.
// loopq [iterations of the long work, 4000000 is about 10 ms].
// Checks: every command buffer completes without an error, handlers of a queue come in order, the numbers in the buffers are right, nothing is late (time from commit to the handler of the short ones is printed).
#import <Metal/Metal.h>
#include <stdatomic.h>
static int fails; static void ok(int c, NSString *n) { printf("%s %s\n", c ? "PASS" : "FAIL", n.UTF8String); if (!c) fails++; }
static double ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
int main(int ac, char **av) { @autoreleasepool { uint32_t LONG = ac > 1 ? atoi(av[1]) : 300000; setlinebuf(stdout); id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
  id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; kernel void add(device uint *b [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { uint x = i + b[i]; for (uint k = 0; k < n; k++) x = x * 1664525u + 1013904223u; b[i] = b[i] + 1u + (x & n & 0x80000000u); }" options:nil error:&e];
  id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"add"] error:&e]; if (!p) { printf("no pipeline %s\n", e.description.UTF8String); return 1; }
  enum { N = 4096 }; id<MTLBuffer> (^buf)(void) = ^{ id<MTLBuffer> b = [d newBufferWithLength:N * 4 options:0]; memset(b.contents, 0, N * 4); return b; };
  void (^enc)(id<MTLCommandBuffer>, id<MTLBuffer>, uint32_t) = ^(id<MTLCommandBuffer> c, id<MTLBuffer> b, uint32_t n) { id<MTLComputeCommandEncoder> x = [c computeCommandEncoder]; [x setComputePipelineState:p]; [x setBuffer:b offset:0 atIndex:0]; [x setBytes:&n length:4 atIndex:1]; [x dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [x endEncoding]; };
  int (^all)(id<MTLBuffer>, uint32_t) = ^(id<MTLBuffer> b, uint32_t v) { uint32_t *q = b.contents; for (int i = 0; i < N; i++) if (q[i] != v) return 0; return 1; };
  { // 1. one long queue, two short ones from threads of their own, bursts of 1 to 8 command buffers
    id<MTLCommandQueue> lq = [d newCommandQueue]; id<MTLBuffer> lb = buf(); __block _Atomic int stop = 0, errs = 0; dispatch_group_t g = dispatch_group_create(); __block int longs = 0;
    dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{ while (!atomic_load(&stop)) @autoreleasepool { id<MTLCommandBuffer> c = [lq commandBuffer]; enc(c, lb, LONG); [c commit]; [c waitUntilCompleted]; if (c.status != MTLCommandBufferStatusCompleted) atomic_fetch_add(&errs, 1); longs++; } });
    static double lat[2][4000]; static int nl[2]; __block _Atomic int bad = 0; dispatch_group_t s = dispatch_group_create();
    for (int t = 0; t < 2; t++) dispatch_group_async(s, dispatch_get_global_queue(0, 0), ^{ id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLBuffer> b = buf(); uint32_t total = 0; __block _Atomic int next = 0; double end = ms() + 4000; dispatch_group_t h = dispatch_group_create(); int idx = 0;
        while (ms() < end && nl[t] < 3900) @autoreleasepool { int burst = 1 + (idx * 7 + t) % 8; id<MTLCommandBuffer> last = nil; for (int k = 0; k < burst; k++) { id<MTLCommandBuffer> c = [q commandBuffer]; enc(c, b, 16); int me = idx++; double t0 = ms(); dispatch_group_enter(h);
                [c addCompletedHandler:^(id<MTLCommandBuffer> x) { double dt = ms() - t0; if (atomic_fetch_add(&next, 1) != me || x.status != MTLCommandBufferStatusCompleted || x.error) atomic_fetch_add(&bad, 1); lat[t][nl[t]++] = dt; dispatch_group_leave(h); }]; [c commit]; last = c; total++; }
            [last waitUntilCompleted]; if (!all(b, total)) atomic_fetch_add(&bad, 1); usleep(300 + idx % 5 * 700); }
        dispatch_group_wait(h, DISPATCH_TIME_FOREVER); });
    dispatch_group_wait(s, DISPATCH_TIME_FOREVER); atomic_store(&stop, 1); dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    ok(!bad && !errs && all(lb, longs), [NSString stringWithFormat:@"queues: %d + %d short command buffers in order while %d long ones ran (%d bad, %d errors)", nl[0], nl[1], longs, bad, errs]);
    for (int t = 0; t < 2; t++) { qsort(lat[t], nl[t], 8, cmp); printf("  queue %d: commit to handler median %.2f ms, 90 %% %.2f, 99 %% %.2f, worst %.2f\n", t, lat[t][nl[t] / 2], lat[t][nl[t] * 9 / 10], lat[t][nl[t] * 99 / 100], lat[t][nl[t] - 1]); } }
  { // 2. a chain over two queues by shared event, and a third queue that waits for the CPU while others are in flight
    id<MTLSharedEvent> ev = [d newSharedEvent], cpu = [d newSharedEvent]; id<MTLCommandQueue> a = [d newCommandQueue], b = [d newCommandQueue], w = [d newCommandQueue]; id<MTLBuffer> x = buf(), y = buf(); id<MTLCommandBuffer> cw = [w commandBuffer]; [cw encodeWaitForEvent:cpu value:1]; enc(cw, y, 16); [cw commit]; id<MTLCommandBuffer> last = nil; int n = 200;
    for (int i = 0; i < n; i++) { id<MTLCommandBuffer> c = [(i & 1 ? b : a) commandBuffer]; if (i) [c encodeWaitForEvent:ev value:i]; enc(c, x, i % 16 ? 16 : 20000); [c encodeSignalEvent:ev value:i + 1]; [c commit]; last = c; if (i == n / 2) { ok(cw.status < MTLCommandBufferStatusCompleted && ((uint32_t *)y.contents)[0] == 0, @"event: the command buffer that waits for the CPU has not run"); cpu.signaledValue = 1; } }
    double t0 = ms(); [cw waitUntilCompleted]; double t1 = ms(); [last waitUntilCompleted]; ok(cw.status == MTLCommandBufferStatusCompleted && all(y, 1), [NSString stringWithFormat:@"event: released by the CPU, done after %.1f ms", t1 - t0]); ok(last.status == MTLCommandBufferStatusCompleted && all(x, n) && ev.signaledValue == n, [NSString stringWithFormat:@"event: chain of %d over two queues", n]); }
  { // 3. eight queues at once, one command buffer each, uneven lengths, 60 rounds
    NSMutableArray *qs = NSMutableArray.new, *bs = NSMutableArray.new; for (int i = 0; i < 8; i++) { [qs addObject:[d newCommandQueue]]; [bs addObject:buf()]; } int bad = 0; for (int r = 0; r < 60; r++) @autoreleasepool { NSMutableArray *cs = NSMutableArray.new; for (int i = 0; i < 8; i++) { id<MTLCommandBuffer> c = [qs[i] commandBuffer]; enc(c, bs[i], 16u << (i + r) % 8 * 2); [c commit]; [cs addObject:c]; } for (id<MTLCommandBuffer> c in cs) { [c waitUntilCompleted]; if (c.status != MTLCommandBufferStatusCompleted || c.GPUEndTime < c.GPUStartTime) bad++; } for (int i = 0; i < 8; i++) if (!all(bs[i], r + 1)) bad++; }
    ok(!bad, [NSString stringWithFormat:@"eight queues, 60 rounds (%d bad)", bad]); }
  printf("%s\n", fails ? "FAILED" : "ALL PASS"); return fails; } }

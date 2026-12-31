// surface_lock.m: does IOSurfaceLock() show the newest frame the GPU was given, and for how long does it wait?
//
// Build: clang -fobjc-arc -O1 -framework Metal -framework IOSurface -framework Foundation surface_lock.m -o surface_lock
// Run:   ./surface_lock [frames per case, default 30]      one line per case, ends within 60 seconds on any GPU
//
// Every frame is one command buffer: a shader first keeps the GPU busy for about 15 ms (measured, then scaled to the GPU),
// after that the frame's own colour goes into an IOSurface. The colour is read from the result of the busy shader, so no GPU
// can write it earlier. The program locks the surface while the GPU is still busy and looks at the pixels.
//
// PASS = the lock showed the newest frame that was finished or scheduled when the lock was called, and it came back in time.
// A stale read of a frame that was committed but not yet scheduled is counted and shown, but it is no FAIL.
// The exit code is 0 when all cases ran, whatever they found.
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <spawn.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>

enum { W = 256, H = 256, MAXN = 200 };
static const double kTarget = 15, kCaseLimit = 3500, kStall = 500, kHelpAfter = 3000;   // all in ms

static NSString *const kSource = @
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"static float4 color(uint t) { return float4((t >> 16) & 255u, (t >> 8) & 255u, t & 255u, 255u) / 255.0f; }\n"
// a xorshift generator never reaches 0, but no compiler knows that: the tag depends on the whole loop
"kernel void busy(device uint *out [[buffer(0)]], constant uint2 &a [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
"  uint x = a.x | 1u; for (uint n = 0; n < a.y; n++) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; }\n"
"  if (i == 0) out[0] = (x == 0u) ? 0u : a.x; }\n"
"kernel void spread(device const uint *in [[buffer(0)]], device uint *px [[buffer(1)]], uint i [[thread_position_in_grid]]) { px[i] = in[0] | 0xff000000u; }\n"
"kernel void store(device const uint *in [[buffer(0)]], texture2d<float, access::write> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) { t.write(color(in[0]), p); }\n"
"kernel void fetch(device const uint *in [[buffer(0)]], device uint *got [[buffer(1)]], constant uint2 *at [[buffer(2)]], texture2d<float, access::read> t [[texture(0)]], uint i [[thread_position_in_grid]]) {\n"
"  if (i > 2 || in[0] == 0u) return; uint4 c = uint4(round(t.read(at[i]) * 255.0f)); got[i] = c.a << 24 | c.r << 16 | c.g << 8 | c.b; }\n"
"vertex float4 vs(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }\n"
"fragment float4 fs(device const uint *in [[buffer(0)]]) { return color(in[0]); }\n";

static id<MTLDevice> D; static id<MTLCommandQueue> Q, Q2; static id<MTLTexture> T; static IOSurfaceRef S;
static id<MTLComputePipelineState> pBusy, pSpread, pStore, pFetch; static id<MTLRenderPipelineState> pDraw;
static id<MTLBuffer> bTag, bPixels, bGot;
static uint32_t gLoops = 20000, gFrame; static int gFrames = 30, gCases, gFails; static uint64_t gStart;
static const uint32_t kAt[3][2] = {{3, 2}, {W / 2, H / 2 + 9}, {W - 2, H - 2}};   // the first in the cleared half, the others in the drawn one

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static uint32_t tagOf(uint32_t n) { return (n * 0x9E3779u) & 0xffffffu; }   // different in every byte from frame to frame
static uint32_t nextTag(void) { return tagOf(++gFrame); }
static int isRecent(uint32_t v) { for (uint32_t n = gFrame; n && n + 6 > gFrame; n--) if (v == (tagOf(n) | 0xff000000u)) return 1; return 0; }

typedef enum { Draw, Compute, Blit } How;
typedef struct { int n, stale, odd, refused, unscheduled, unfinished, helped, bad; IOReturn rc; double lock[MAXN], busy[MAXN]; } Stat;

// ---- GPU work ----
static void groups(id<MTLComputeCommandEncoder> e, int w, int h) { [e dispatchThreadgroups:MTLSizeMake(w / 8, h / 8, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; }
static void encodeBusy(id<MTLCommandBuffer> c, uint32_t tag, uint32_t loops) {
  uint32_t a[2] = {tag, loops}; id<MTLComputeCommandEncoder> e = [c computeCommandEncoder];
  [e setComputePipelineState:pBusy]; [e setBuffer:bTag offset:0 atIndex:0]; [e setBytes:a length:8 atIndex:1]; groups(e, 8, 8); [e endEncoding];
}
static void encodeWrite(id<MTLCommandBuffer> c, How how, uint32_t tag) {
  if (how == Draw) {   // upper half: cleared; lower half: drawn
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = T;
    p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake((tag >> 16 & 255) / 255., (tag >> 8 & 255) / 255., (tag & 255) / 255., 1);
    id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:pDraw]; [e setFragmentBuffer:bTag offset:0 atIndex:0]; [e setViewport:(MTLViewport){0, H / 2, W, H / 2, 0, 1}];
    [e setScissorRect:(MTLScissorRect){0, H / 2, W, H / 2}]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    return;
  }
  id<MTLComputeCommandEncoder> e = [c computeCommandEncoder]; [e setBuffer:bTag offset:0 atIndex:0];
  if (how == Compute) { [e setComputePipelineState:pStore]; [e setTexture:T atIndex:0]; groups(e, W, H); [e endEncoding]; return; }
  [e setComputePipelineState:pSpread]; [e setBuffer:bPixels offset:0 atIndex:1]; [e dispatchThreadgroups:MTLSizeMake(W * H / 64, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding];
  id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
  [b copyFromBuffer:bPixels sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:W * H * 4 sourceSize:MTLSizeMake(W, H, 1) toTexture:T destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding];
}
static void encodeFetch(id<MTLCommandBuffer> c) {
  id<MTLComputeCommandEncoder> e = [c computeCommandEncoder]; [e setComputePipelineState:pFetch]; [e setBuffer:bTag offset:0 atIndex:0]; [e setBuffer:bGot offset:0 atIndex:1];
  [e setBytes:kAt length:sizeof kAt atIndex:2]; [e setTexture:T atIndex:0]; groups(e, 8, 8); [e endEncoding];
}
static double gpuTime(id<MTLCommandBuffer> c, double wall) { double t = (c.GPUEndTime - c.GPUStartTime) * 1e3; return t > 0.001 && t < wall * 1.5 + 1 ? t : wall; }
// Waits for the end and keeps the busy time near its target: the clock of a GPU changes while the program runs.
static void finish(id<MTLCommandBuffer> c, double begun, Stat *s) {
  [c waitUntilCompleted]; double ms = gpuTime(c, now() - begun); if (c.status == MTLCommandBufferStatusError) s->bad++;
  s->busy[s->n] = ms; if (ms < 10 || ms > 25) gLoops = fmin(fmax(gLoops * fmin(fmax(kTarget / fmax(ms, .01), .4), 1.5), 100), 2e9);
}
static void calibrate(void) {
  for (int i = 0; i < 14; i++) @autoreleasepool {
    double ms = 1e9; for (int k = 0; k < 3; k++) { double t = now(); id<MTLCommandBuffer> c = [Q commandBuffer]; encodeBusy(c, 1, gLoops); [c commit]; [c waitUntilCompleted]; ms = fmin(ms, gpuTime(c, now() - t)); }
    if (ms > kTarget * .85 && ms < kTarget * 1.2) return;
    gLoops = fmin(fmax(gLoops * fmin(fmax(kTarget / fmax(ms, .01), .1), 6), 100), 2e9);
  }
}

// ---- the CPU side ----
static void look(IOSurfaceRef s, uint32_t v[3]) { for (int i = 0; i < 3; i++) v[i] = *(volatile uint32_t *)((char *)IOSurfaceGetBaseAddress(s) + kAt[i][1] * IOSurfaceGetBytesPerRow(s) + kAt[i][0] * 4); }
static void judge(const uint32_t v[3], uint32_t want, int unscheduled, Stat *s) {
  int fresh = 0, odd = 0; for (int i = 0; i < 3; i++) { fresh += v[i] == (want | 0xff000000u); odd += !isRecent(v[i]); }
  if (fresh == 3) return;
  s->stale++; s->odd += odd > 0; s->unscheduled += unscheduled;
}
static void lockRead(uint32_t options, uint32_t want, int unscheduled, Stat *s) {
  uint32_t v[3]; double t = now(); IOReturn rc = IOSurfaceLock(S, options, NULL); s->lock[s->n] = now() - t;
  if (rc) { s->refused++; s->rc = rc; return; }
  look(S, v); IOSurfaceUnlock(S, options, NULL); judge(v, want, unscheduled, s);
}
static void fill(uint32_t tag) { char *p = IOSurfaceGetBaseAddress(S); size_t rb = IOSurfaceGetBytesPerRow(S); for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) ((uint32_t *)(p + y * rb))[x] = tag | 0xff000000u; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
static double median(double *v, int n) { if (!n) return 0; qsort(v, n, sizeof *v, cmp); return v[n / 2]; }
static void report(const char *name, Stat *s, int pass) {
  gCases++; gFails += !pass; double lm = median(s->lock, s->n), bm = median(s->busy, s->n);
  printf("%s  %-52s stale %d/%d  lock median %.2f ms  largest %.2f ms | GPU busy %.1f ms, unfinished at the lock %d/%d", pass ? "PASS" : "FAIL", name, s->stale, s->n, lm, s->n ? s->lock[s->n - 1] : 0, bm, s->unfinished, s->n);
  if (s->unscheduled) printf(", stale but not yet scheduled %d", s->unscheduled);
  if (s->odd) printf(", pixels of no known frame %d", s->odd);
  if (s->refused) printf(", refused %d (0x%x)", s->refused, s->rc);
  if (s->helped) printf(", STALLED: came back only after the event was set from outside after %.0f s", kHelpAfter / 1e3);
  if (s->bad) printf(", command buffer errors %d", s->bad);
  printf("\n"); fflush(stdout);
}

typedef enum { AtCommit, AtScheduled, AtCompleted } When;
static void caseRead(const char *name, How how, When when, uint32_t options, int inFlight) {
  Stat s = {0}; { uint32_t first = nextTag(); id<MTLCommandBuffer> c = [Q commandBuffer]; encodeBusy(c, first, 1); encodeWrite(c, how, first); [c commit]; [c waitUntilCompleted]; }
  for (double t0 = now(); s.n < gFrames && now() - t0 < kCaseLimit; s.n++) @autoreleasepool {
    uint32_t tag = 0; id<MTLCommandBuffer> c = nil; double t = now();
    for (int k = 0; k < inFlight; k++) { tag = nextTag(); c = [Q commandBuffer]; encodeBusy(c, tag, gLoops); encodeWrite(c, how, tag); [c commit]; }
    if (when == AtScheduled) [c waitUntilScheduled]; if (when == AtCompleted) [c waitUntilCompleted];
    MTLCommandBufferStatus st = c.status; s.unfinished += st < MTLCommandBufferStatusCompleted;
    lockRead(options, tag, st < MTLCommandBufferStatusScheduled, &s); finish(c, t, &s);
  }
  report(name, &s, s.n && s.stale == s.unscheduled && !s.bad && (!s.refused || (options & kIOSurfaceLockAvoidSync)));   // AvoidSync may refuse
}

// ---- a second process that locks the same surface ----
typedef struct { IOReturn rc; uint32_t v[3]; double ms; } Reply;
static int reader(IOSurfaceID sid) {
  IOSurfaceRef s = IOSurfaceLookup(sid); char x;
  if (!s) { mach_port_array_t p = NULL; mach_msg_type_number_t n = 0; if (mach_ports_lookup(mach_task_self(), &p, &n) == KERN_SUCCESS) for (unsigned i = 0; i < n && !s; i++) if (p[i]) s = IOSurfaceLookupFromMachPort(p[i]); }
  while (read(0, &x, 1) == 1) {
    Reply r = {.rc = -1}; if (s) { double t = now(); r.rc = IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL); r.ms = now() - t; if (!r.rc) { look(s, r.v); IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL); } }
    if (write(1, &r, sizeof r) != sizeof r) break;
  }
  return 0;
}
static void caseProcess(const char *name) {
  extern char **environ; char self[4096], sid[16]; uint32_t len = sizeof self; int in[2], out[2]; pid_t pid = 0; Stat s = {0};
  mach_port_t port = IOSurfaceCreateMachPort(S); mach_ports_register(mach_task_self(), &port, 1);
  snprintf(sid, sizeof sid, "%u", IOSurfaceGetID(S)); _NSGetExecutablePath(self, &len); pipe(in); pipe(out);
  posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa); posix_spawn_file_actions_adddup2(&fa, in[0], 0); posix_spawn_file_actions_adddup2(&fa, out[1], 1);
  posix_spawn_file_actions_addclose(&fa, in[1]); posix_spawn_file_actions_addclose(&fa, out[0]);
  char *av[] = {self, "reader", sid, NULL}; int ok = !posix_spawn(&pid, self, &fa, NULL, av, environ); close(in[0]); close(out[1]);
  Reply first; char go = 1; ok = ok && write(in[1], &go, 1) == 1 && read(out[0], &first, sizeof first) == sizeof first && first.rc != -1;   // it runs and has the surface
  for (double t0 = now(); ok && s.n < gFrames && now() - t0 < kCaseLimit; s.n++) @autoreleasepool {
    uint32_t tag = nextTag(); double t = now(); id<MTLCommandBuffer> c = [Q commandBuffer]; encodeBusy(c, tag, gLoops); encodeWrite(c, Draw, tag); [c commit]; [c waitUntilScheduled];
    s.unfinished += c.status < MTLCommandBufferStatusCompleted; Reply r; ok = write(in[1], &go, 1) == 1 && read(out[0], &r, sizeof r) == sizeof r && r.rc != -1; if (!ok) { [c waitUntilCompleted]; break; }
    s.lock[s.n] = r.ms; if (r.rc) { s.refused++; s.rc = r.rc; } else judge(r.v, tag, 0, &s);
    finish(c, t, &s);
  }
  close(in[1]); close(out[0]); if (pid) waitpid(pid, NULL, 0);
  if (!ok) { printf("SKIP  %-52s the second process could not open the surface\n", name); return; }
  report(name, &s, s.n && !s.stale && !s.bad && !s.refused);
}

// ---- a later command buffer waits for an event that the locking thread sets after its lock ----
// If the lock waits for that later write too, nobody sets the event. A helper sets it after 3 seconds, so this never hangs.
static void lockThenSignal(id<MTLSharedEvent> ev, uint64_t v, uint32_t want, Stat *s) {
  dispatch_semaphore_t back = dispatch_semaphore_create(0); dispatch_group_t g = dispatch_group_create(); __block int helped = 0;
  dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ if (dispatch_semaphore_wait(back, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kHelpAfter * 1e6)))) { helped = 1; ev.signaledValue = v; } });
  lockRead(kIOSurfaceLockReadOnly, want, 0, s); dispatch_semaphore_signal(back); dispatch_group_wait(g, DISPATCH_TIME_FOREVER); ev.signaledValue = v; s->helped += helped;
}
static void caseEvent(const char *name, int inHandler, id<MTLCommandQueue> later, int waitApart) {   // waitApart: the wait stands in a buffer of its own in between
  Stat s = {0}, *sp = &s; id<MTLSharedEvent> ev = [D newSharedEvent]; int slow = 0;
  for (double t0 = now(); s.n < gFrames && now() - t0 < kCaseLimit && !s.helped; s.n++) @autoreleasepool {
    uint32_t a = nextTag(), b = nextTag(); uint64_t v = s.n + 1; double t = now(); dispatch_semaphore_t done = dispatch_semaphore_create(0);
    id<MTLCommandBuffer> A = [Q commandBuffer], B = [later commandBuffer]; encodeBusy(A, a, gLoops); encodeWrite(A, Draw, a);
    if (inHandler) [A addCompletedHandler:^(id<MTLCommandBuffer> finished) { (void)finished; lockThenSignal(ev, v, a, sp); dispatch_semaphore_signal(done); }];
    id<MTLCommandBuffer> gate = waitApart ? [later commandBuffer] : B; [gate encodeWaitForEvent:ev value:v]; if (waitApart) encodeBusy(gate, b, 1);
    encodeBusy(B, b, 1); encodeWrite(B, Draw, b); [A commit]; if (waitApart) [gate commit]; [B commit];
    if (inHandler) dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    else { [A waitUntilScheduled]; s.unfinished += A.status < MTLCommandBufferStatusCompleted; lockThenSignal(ev, v, a, &s); }
    slow += s.lock[s.n] > kStall; finish(A, t, &s); [B waitUntilCompleted]; s.bad += B.status == MTLCommandBufferStatusError;
    uint32_t p[3]; IOSurfaceLock(S, kIOSurfaceLockReadOnly, NULL); look(S, p); IOSurfaceUnlock(S, kIOSurfaceLockReadOnly, NULL); if (p[0] != (b | 0xff000000u) || p[2] != p[0]) s.bad++;   // the later frame arrives in the end
  }
  report(name, &s, s.n && !s.stale && !s.helped && !slow && !s.bad && !s.refused);
}

// The frame waits for an event; the event is set, the buffer is scheduled, then comes the lock.
static void caseReleased(const char *name) {
  Stat s = {0}; id<MTLSharedEvent> ev = [D newSharedEvent];
  for (double t0 = now(); s.n < gFrames && now() - t0 < kCaseLimit; s.n++) @autoreleasepool {
    uint32_t tag = nextTag(); double t = now(); id<MTLCommandBuffer> c = [Q commandBuffer]; [c encodeWaitForEvent:ev value:s.n + 1]; encodeBusy(c, tag, gLoops); encodeWrite(c, Draw, tag); [c commit];
    ev.signaledValue = s.n + 1; [c waitUntilScheduled]; MTLCommandBufferStatus st = c.status; s.unfinished += st < MTLCommandBufferStatusCompleted;
    lockRead(kIOSurfaceLockReadOnly, tag, st < MTLCommandBufferStatusScheduled, &s); finish(c, t, &s);
  }
  report(name, &s, s.n && s.stale == s.unscheduled && !s.bad && !s.refused);
}

// ---- lock for writing ----
typedef enum { Idle, WhileGpuWrites, WhileGpuReads } Busy;
static void caseWrite(const char *name, Busy busy) {
  Stat s = {0};
  for (double t0 = now(); s.n < gFrames && now() - t0 < kCaseLimit; s.n++) @autoreleasepool {
    uint32_t gpu = nextTag(), cpu = nextTag(); double t = now(); id<MTLCommandBuffer> c = [Q commandBuffer]; memset(bGot.contents, 0, 12);
    if (busy == WhileGpuReads) {   // the frame is there; the GPU reads it only after the busy part
      encodeBusy(c, gpu, 1); encodeWrite(c, Draw, gpu); [c commit]; [c waitUntilCompleted]; c = [Q commandBuffer]; encodeBusy(c, gpu, gLoops); encodeFetch(c);
    } else { encodeBusy(c, gpu, gLoops); encodeWrite(c, Draw, gpu); }
    [c commit]; if (busy == Idle) [c waitUntilCompleted]; else [c waitUntilScheduled];
    s.unfinished += c.status < MTLCommandBufferStatusCompleted; double l = now(); IOReturn rc = IOSurfaceLock(S, 0, NULL); s.lock[s.n] = now() - l;
    if (rc) { s.refused++; s.rc = rc; finish(c, t, &s); continue; }
    fill(cpu); IOSurfaceUnlock(S, 0, NULL); finish(c, t, &s);
    if (busy != WhileGpuReads) { id<MTLCommandBuffer> r = [Q commandBuffer]; encodeFetch(r); [r commit]; [r waitUntilCompleted]; }
    judge(bGot.contents, busy == WhileGpuReads ? gpu : cpu, 0, &s);
  }
  report(name, &s, s.n && !s.stale && !s.bad && !s.refused);
}

int main(int argc, char **argv) { @autoreleasepool {
  if (argc == 3 && !strcmp(argv[1], "reader")) return reader((IOSurfaceID)strtoul(argv[2], NULL, 10));
  signal(SIGPIPE, SIG_IGN); gStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); if (argc > 1) gFrames = MAX(1, MIN(MAXN, atoi(argv[1])));
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 57 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ printf("STOP  time limit of 57 s, %d cases ran\n", gCases); fflush(stdout); _exit(3); });
  D = MTLCreateSystemDefaultDevice() ?: MTLCopyAllDevices().firstObject; if (!D) { printf("SKIP  no Metal device\n"); return 0; }
  NSError *e = nil; id<MTLLibrary> l = [D newLibraryWithSource:kSource options:nil error:&e]; if (!l) { printf("SKIP  shader: %s\n", e.description.UTF8String); return 0; }
  id<MTLComputePipelineState> (^cp)(NSString *) = ^(NSString *n) { return [D newComputePipelineStateWithFunction:[l newFunctionWithName:n] error:NULL]; };
  pBusy = cp(@"busy"); pSpread = cp(@"spread"); pStore = cp(@"store"); pFetch = cp(@"fetch");
  MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new]; rd.vertexFunction = [l newFunctionWithName:@"vs"]; rd.fragmentFunction = [l newFunctionWithName:@"fs"]; rd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  pDraw = [D newRenderPipelineStateWithDescriptor:rd error:&e];
  Q = [D newCommandQueue]; Q2 = [D newCommandQueue]; bTag = [D newBufferWithLength:256 options:MTLResourceStorageModePrivate]; bPixels = [D newBufferWithLength:W * H * 4 options:MTLResourceStorageModePrivate]; bGot = [D newBufferWithLength:256 options:MTLResourceStorageModeShared];
  S = IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(H), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA'), @"IOSurfaceIsGlobal": @YES});
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
  T = [D newTextureWithDescriptor:td iosurface:S plane:0]; if (!pBusy || !pSpread || !pStore || !pFetch || !pDraw || !T) { printf("SKIP  set-up failed\n"); return 0; }
  calibrate();
  printf("GPU: %s, %s memory, macOS %s, %d frames per case, busy loop %u\n", D.name.UTF8String, D.hasUnifiedMemory ? "unified" : "separate", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String, gFrames, gLoops); fflush(stdout);
  const uint32_t RO = kIOSurfaceLockReadOnly, AS = kIOSurfaceLockReadOnly | kIOSurfaceLockAvoidSync;
  caseRead("control: draw, lock after waitUntilCompleted", Draw, AtCompleted, RO, 1);
  caseRead("a  draw, lock after waitUntilScheduled", Draw, AtScheduled, RO, 1);
  caseRead("a2 two frames in flight, after waitUntilScheduled", Draw, AtScheduled, RO, 2);
  caseRead("b  draw, lock directly after commit", Draw, AtCommit, RO, 1);
  caseProcess("c  draw, lock in a second process, scheduled");
  caseRead("d1 compute write, lock after waitUntilScheduled", Compute, AtScheduled, RO, 1);
  caseRead("d2 blit write, lock after waitUntilScheduled", Blit, AtScheduled, RO, 1);
  caseRead("e1 draw, AvoidSync lock after waitUntilScheduled", Draw, AtScheduled, AS, 1);
  caseRead("e2 draw, AvoidSync lock after waitUntilCompleted", Draw, AtCompleted, AS, 1);
  caseEvent("f1 handler locks, later buffer waits for it", 1, Q, 0);
  caseEvent("f2 the same, later buffer in another queue", 1, Q2, 0);
  caseEvent("f3 thread locks a scheduled frame, later one waits", 0, Q, 0);
  caseEvent("f4 like f1, the wait in a buffer between the two", 1, Q, 1);
  caseReleased("f5 frame waited for an event, lock when scheduled");
  caseWrite("g1 CPU writes under a lock, GPU reads it", Idle);
  caseWrite("g2 CPU writes while a GPU write is scheduled", WhileGpuWrites);
  caseWrite("h  CPU writes while a GPU read is scheduled", WhileGpuReads);
  printf("DONE  %d cases, %d FAIL, %.1f s\n", gCases, gFails, (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - gStart) / 1e9);
  return 0;
} }

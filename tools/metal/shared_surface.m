// shared_surface <group>: when does a CPU read of a shared surface show an old picture? Every expected pixel is computed on the CPU.
// groups: cg metal two ci dir misc.  A case is read twice: at once, and again 200 ms later (the control: the same draw, read late).
#import <Metal/Metal.h>
#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreText/CoreText.h>
#import <IOSurface/IOSurface.h>
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <mach/mach_time.h>
#include <spawn.h>
#include <unistd.h>
extern char **environ;
extern CGContextRef CGIOSurfaceContextCreate(IOSurfaceRef, size_t, size_t, size_t, size_t, CGColorSpaceRef, CGBitmapInfo);
extern CGContextRef CGIOSurfaceContextCreateWithOptions(IOSurfaceRef, size_t, size_t, size_t, size_t, CGColorSpaceRef, CGBitmapInfo, CFDictionaryRef);
extern CGImageRef CGIOSurfaceContextCreateImage(CGContextRef);
#include <dlfcn.h>
static void (*flushQueue)(CGContextRef);
static int np, nf, nk;
#define PASS(...) do { np++; printf("PASS " __VA_ARGS__); puts(""); fflush(stdout); } while (0)
#define FAIL(...) do { nf++; printf("FAIL " __VA_ARGS__); puts(""); fflush(stdout); } while (0)
#define SKIP(...) do { nk++; printf("SKIP " __VA_ARGS__); puts(""); fflush(stdout); } while (0)
#define INFO(...) do { printf("INFO " __VA_ARGS__); puts(""); fflush(stdout); } while (0)
static double ms(void) { static mach_timebase_info_data_t t; if (!t.denom) mach_timebase_info(&t); return mach_absolute_time() * (double)t.numer / t.denom / 1e6; }
static IOSurfaceRef mk(int w, int h, uint32_t fmt, int bpe, size_t row, BOOL global) {
    NSMutableDictionary *d = [@{ (id)kIOSurfaceWidth:@(w), (id)kIOSurfaceHeight:@(h), (id)kIOSurfaceBytesPerElement:@(bpe), (id)kIOSurfacePixelFormat:@(fmt) } mutableCopy];
    if (row) d[(id)kIOSurfaceBytesPerRow] = @(row);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (global) d[(id)kIOSurfaceIsGlobal] = @YES;
#pragma clang diagnostic pop
    return IOSurfaceCreate((__bridge CFDictionaryRef)d);
}
static void put(IOSurfaceRef s, const uint32_t *px, int w, int h) { IOSurfaceLock(s, 0, NULL); for (int y = 0; y < h; y++) memcpy((char *)IOSurfaceGetBaseAddress(s) + y * IOSurfaceGetBytesPerRow(s), px + y * w, w * 4); IOSurfaceUnlock(s, 0, NULL); }
static void fillv(uint32_t *p, int n, uint32_t v) { for (int i = 0; i < n; i++) p[i] = v; }
// wrong pixels, and how many of them still show the picture before the last draw
static int tol; // largest allowed difference per channel; 0 except for the 12 blurs, whose half-float weights lose a little each time
static BOOL same(uint32_t a, uint32_t b) { if (a == b) return YES; for (int k = 0; k < 32; k += 8) if (abs((int)(a >> k & 255) - (int)(b >> k & 255)) > tol) return NO; return YES; }
typedef struct { int wrong, old; kern_return_t kr; double lock_ms; uint32_t first; int at; } cmp_t;
static cmp_t rd(IOSurfaceRef s, const uint32_t *want, const uint32_t *before, int w, int h, uint32_t opt) {
    cmp_t r = { 0, 0, 0, 0, 0, -1 }; uint32_t *c = malloc(w * h * 4); double t = ms();
    r.kr = IOSurfaceLock(s, opt, NULL); r.lock_ms = ms() - t;
    if (r.kr) { free(c); r.wrong = -1; return r; }
    for (int y = 0; y < h; y++) memcpy(c + y * w, (char *)IOSurfaceGetBaseAddress(s) + y * IOSurfaceGetBytesPerRow(s), w * 4);
    IOSurfaceUnlock(s, opt, NULL);
    for (int i = 0; i < w * h; i++) if (!same(c[i], want[i])) { if (!r.wrong++) { r.first = c[i]; r.at = i; } if (before && c[i] == before[i]) r.old++; }
    free(c); return r;
}
// verdict: promised = 1 the read at once must be right; 0 = no promise by Apple, reported only
static void judge(const char *name, cmp_t a, cmp_t b, int promised, int n) {
    if (b.wrong) { FAIL("%s still wrong after 200 ms: %d of %d, first at %d is %08x", name, b.wrong, n, b.at, b.first); return; }
    if (a.kr) { if (promised) FAIL("%s lock returned %#x", name, a.kr); else INFO("%s lock returned %#x (kIOReturnCannotLock is %#x)", name, a.kr, kIOReturnCannotLock); return; }
    if (!a.wrong) PASS("%s (lock took %.2f ms)", name, a.lock_ms);
    else if (promised) FAIL("%s at once %d of %d pixels wrong, %d of them the OLD picture, 200 ms later 0; lock took %.2f ms", name, a.wrong, n, a.old, a.lock_ms);
    else INFO("%s at once %d of %d wrong (%d old), later 0; not promised by Apple; lock took %.2f ms", name, a.wrong, n, a.old, a.lock_ms);
}
static BOOL driverLoaded(void) { for (uint32_t i = 0; i < _dyld_image_count(); i++) if (strstr(_dyld_get_image_name(i), "NVMTLDriver")) return YES; return NO; }
#define W 512
#define H 512
// ---------------------------------------------------------------- cg
enum { FILL, CLEAR, STROKE, IMAGE, TEXT, NOPS }; static const char *opn[] = { "fill", "clear", "stroke", "image", "text" };
static void hline(uint32_t *e, int x0, int x1, int y0, int y1, uint32_t v) { for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) e[y * W + x] = v; } // rows from the top
static void drawOp(CGContextRef c, int op) {
    CGContextSetRGBFillColor(c, 0, 1, 0, 1); CGContextSetRGBStrokeColor(c, 0, 0, 1, 1); // y counts from the bottom
    if (op == FILL) CGContextFillRect(c, CGRectMake(32, 64, 300, 200));
    if (op == CLEAR) CGContextClearRect(c, CGRectMake(32, 64, 300, 200));
    if (op == STROKE) { CGContextSetLineWidth(c, 8); CGContextMoveToPoint(c, 20, 100); CGContextAddLineToPoint(c, 400, 100); CGContextStrokePath(c); }
    if (op == IMAGE) { uint32_t t[4] = { 0xff102030, 0xff405060, 0xff708090, 0xffa0b0c0 }; CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef b = CGBitmapContextCreate(t, 2, 2, 8, 8, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host); CGImageRef i = CGBitmapContextCreateImage(b);
        CGContextSetInterpolationQuality(c, kCGInterpolationNone); CGContextDrawImage(c, CGRectMake(64, 64, 256, 256), i); CGImageRelease(i); CGContextRelease(b); CGColorSpaceRelease(cs); }
    if (op == TEXT) { CTFontRef f = CTFontCreateWithName(CFSTR("Helvetica"), 72, NULL); NSAttributedString *s = [[NSAttributedString alloc] initWithString:@"Surface" attributes:@{ (id)kCTFontAttributeName:(__bridge id)f, (id)kCTForegroundColorFromContextAttributeName:@YES }];
        CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s); CGContextSetTextPosition(c, 40, 200); CTLineDraw(l, c); CFRelease(l); CFRelease(f); }
}
static void wantOp(uint32_t *e, int op) {
    if (op == FILL) hline(e, 32, 332, H - 264, H - 64, 0xff00ff00);
    if (op == CLEAR) hline(e, 32, 332, H - 264, H - 64, 0);
    if (op == STROKE) hline(e, 20, 400, H - 104, H - 96, 0xff0000ff);
    if (op == IMAGE) { hline(e, 64, 192, H - 320, H - 192, 0xff102030); hline(e, 192, 320, H - 320, H - 192, 0xff405060); hline(e, 64, 192, H - 192, H - 64, 0xff708090); hline(e, 192, 320, H - 192, H - 64, 0xffa0b0c0); }
}
static int ink(const uint32_t *p) { int n = 0; for (int i = 0; i < W * H; i++) if (p[i] != 0xffff0000) n++; return n; }
static int inkS(IOSurfaceRef s, double *t) { uint32_t *c = malloc(W * H * 4); double a = ms(); IOSurfaceLock(s, 1, NULL); *t = ms() - a; for (int y = 0; y < H; y++) memcpy(c + y * W, (char *)IOSurfaceGetBaseAddress(s) + y * IOSurfaceGetBytesPerRow(s), W * 4); IOSurfaceUnlock(s, 1, NULL); int n = ink(c); free(c); return n; }
static CGContextRef bmp(uint32_t *m) { CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CGContextRef c = CGBitmapContextCreate(m, W, H, 8, W * 4, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host); CGColorSpaceRelease(cs); return c; }
static CGContextRef ctx(IOSurfaceRef s, int kind) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CGBitmapInfo bi = kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host; CGContextRef c;
    if (kind == 0) c = CGIOSurfaceContextCreate(s, W, H, 8, 32, cs, bi);
    else { NSDictionary *o = kind == 2 ? @{ @"useWebKitBehavior":@YES } : nil; c = CGIOSurfaceContextCreateWithOptions(s, W, H, 8, 32, cs, bi, (__bridge CFDictionaryRef)o); }
    CGColorSpaceRelease(cs); return c;
}
static void cg(void) {
    static const char *kn[] = { "Create", "WithOptions", "WebKitBehavior" }; enum { FLUSH, LOCKONLY, QUEUE, AVOID, IMG, THREAD, NSY }; static const char *sn[] = { "flush", "no flush", "FlushQueue", "flush+AvoidSync", "flush+CreateImage", "flush, other thread" };
    uint32_t *want = malloc(W * H * 4), *before = malloc(W * H * 4);
    for (int k = 0; k < 3; k++) for (int sy = 0; sy < NSY; sy++) for (int op = 0; op < NOPS; op++) @autoreleasepool {
        if (k && sy != FLUSH && sy != QUEUE) continue;
        if (!flushQueue) *(void **)&flushQueue = dlsym(RTLD_DEFAULT, "CGIOSurfaceContextFlushQueue"); if (sy == QUEUE && !flushQueue) { if (!op) SKIP("cg %s FlushQueue: not in this CoreGraphics", kn[k]); continue; }
        IOSurfaceRef s = mk(W, H, 'BGRA', 4, 0, NO); CGContextRef c = ctx(s, k); char nmb[128], *nm = nmb; snprintf(nmb, sizeof nmb, "cg %s %s %s", kn[k], opn[op], sn[sy]);
        if (!c) { SKIP("%s no context", nm); CFRelease(s); continue; }
        // the old picture: red, finished for certain
        CGContextSetRGBFillColor(c, 1, 0, 0, 1); CGContextFillRect(c, CGRectMake(0, 0, W, H)); CGContextFlush(c); usleep(60000);
        fillv(before, W * H, 0xffff0000); memcpy(want, before, W * H * 4); wantOp(want, op);
        // some work before the last draw, as a page has: 60 fills with the same red
        CGContextSetRGBFillColor(c, 1, 0, 0, 1); for (int i = 0; i < 60; i++) CGContextFillRect(c, CGRectMake(0, 0, W, H));
        drawOp(c, op); CGImageRef im = NULL;
        if (sy == QUEUE) flushQueue(c); else if (sy != LOCKONLY) CGContextFlush(c);
        if (sy == IMG) im = CGIOSurfaceContextCreateImage(c);
        const int prom = sy != LOCKONLY && sy != AVOID && sy != QUEUE;
        if (op == TEXT) { double t1, t2; int a = inkS(s, &t1); usleep(200000); int b = inkS(s, &t2); // control: the same draw in a CPU bitmap
            uint32_t *m = malloc(W * H * 4); CGContextRef bc = bmp(m); CGContextSetRGBFillColor(bc, 1, 0, 0, 1); CGContextFillRect(bc, CGRectMake(0, 0, W, H)); drawOp(bc, op); CGContextFlush(bc); int e = ink(m); CGContextRelease(bc); free(m);
            if (abs(b - e) > e / 5) { if (sy == LOCKONLY) INFO("%s: not drawn without a flush (%d ink)", nm, b); else FAIL("%s ink %d after 200 ms, CPU %d", nm, b, e); }
            else if (a == b) PASS("%s ink %d, CPU %d (lock %.2f ms)", nm, a, e, t1); else if (prom) FAIL("%s ink at once %d, 200 ms later %d, CPU %d, lock took %.2f ms", nm, a, b, e, t1); else INFO("%s ink at once %d, later %d", nm, a, b);
        } else {
            __block cmp_t a; if (sy == THREAD) { dispatch_semaphore_t q = dispatch_semaphore_create(0); dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ a = rd(s, want, before, W, H, 1); dispatch_semaphore_signal(q); }); dispatch_semaphore_wait(q, DISPATCH_TIME_FOREVER); }
            else a = rd(s, want, before, W, H, sy == AVOID ? 3 : 1);
            usleep(200000); cmp_t b = rd(s, want, before, W, H, 1);
            if (sy == LOCKONLY && b.wrong) INFO("%s: the draw does not arrive without a flush (%d wrong)", nm, b.wrong); else judge(nm, a, b, prom, W * H);
            if (im) { uint32_t *m = calloc(W * H, 4); CGContextRef bc = bmp(m); CGContextSetBlendMode(bc, kCGBlendModeCopy); CGContextDrawImage(bc, CGRectMake(0, 0, W, H), im); CGContextFlush(bc); int bad = 0; for (int i = 0; i < W * H; i++) bad += m[i] != want[i]; if (bad) FAIL("%s image pixels wrong %d", nm, bad); else PASS("%s image pixels", nm); CGContextRelease(bc); free(m); }
        }
        if (im) CGImageRelease(im); CGContextRelease(c); CFRelease(s);
    }
    INFO("our Metal driver is loaded in this process: %s", driverLoaded() ? "yes" : "NO (CG drew on the CPU)"); free(want); free(before);
}
// ---------------------------------------------------------------- metal
static id<MTLDevice> dev; static id<MTLCommandQueue> cq; static id<MTLComputePipelineState> pSlow, pFill, pRead; static uint32_t loops = 20000;
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"kernel void slow(device uint *b [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { uint x = i + b[i]; for (uint k = 0; k < n; k++) x = x * 1664525u + 1013904223u + (x >> 13); b[i] = x; }\n"
"kernel void fill(texture2d<float, access::write> t [[texture(0)]], constant float4 &c [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { t.write(c, p); }\n"
"kernel void rdk(texture2d<float> t [[texture(0)]], device uint *b [[buffer(0)]], constant uint &w [[buffer(1)]], uint2 p [[thread_position_in_grid]]) { b[p.y * w + p.x] = pack_float_to_unorm4x8(t.read(p).bgra); }\n";
static id<MTLBuffer> junk;
static void slow(id<MTLCommandBuffer> cb) { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pSlow]; [e setBuffer:junk offset:0 atIndex:0]; [e setBytes:&loops length:4 atIndex:1]; [e dispatchThreads:MTLSizeMake(65536, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; }
static void msetup(void) {
    dev = MTLCreateSystemDefaultDevice(); cq = [dev newCommandQueue]; NSError *e = nil; id<MTLLibrary> l = [dev newLibraryWithSource:src options:nil error:&e]; if (!l) { FAIL("library %s", e.description.UTF8String); exit(1); }
    pSlow = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"slow"] error:nil]; pFill = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"fill"] error:nil]; pRead = [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"rdk"] error:nil];
    junk = [dev newBufferWithLength:65536 * 4 options:MTLResourceStorageModePrivate]; double t = 0;
    for (int i = 0; i < 4; i++) { id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); [cb commit]; [cb waitUntilCompleted]; t = (cb.GPUEndTime - cb.GPUStartTime) * 1e3; if (t > 0.05) loops = (uint32_t)MIN(4000000.0, MAX(100.0, loops * 25.0 / t)); }
    INFO("GPU %s, slow work about 25 ms (%u loops, last %.1f ms)", dev.name.UTF8String, loops, t);
}
static id<MTLTexture> tex(IOSurfaceRef s, MTLPixelFormat f, int w, int h, int plane) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget; d.storageMode = MTLStorageModeManaged; return [dev newTextureWithDescriptor:d iosurface:s plane:plane]; }
enum { RENDER, BLIT, COMPUTE }; static const char *wn[] = { "render", "blit", "compute" };
static void enc(id<MTLCommandBuffer> cb, id<MTLTexture> t, int how, int w, int h) {
    if (how == RENDER) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 0, 1); [[cb renderCommandEncoderWithDescriptor:p] endEncoding]; }
    if (how == BLIT) { id<MTLBuffer> b = [dev newBufferWithLength:w * h * 4 options:0]; fillv(b.contents, w * h, 0xff00ff00); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:w * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(w, h, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [e endEncoding]; }
    if (how == COMPUTE) { float c[4] = { 0, 1, 0, 1 }; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pFill]; [e setTexture:t atIndex:0]; [e setBytes:c length:16 atIndex:0]; [e dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; }
}
static void metal(void) {
    msetup(); uint32_t *want = malloc(W * H * 4), *before = malloc(W * H * 4); fillv(want, W * H, 0xff00ff00); fillv(before, W * H, 0xffff0000);
    enum { NOTCOMMITTED, COMMITTED, SCHEDULED, COMPLETED, SCHED_AVOID }; static const char *sn[] = { "not committed", "committed only", "scheduled", "completed", "scheduled+AvoidSync" };
    for (int how = 0; how < 3; how++) for (int sy = 0; sy < 5; sy++) for (int row = 0; row < 2; row++) @autoreleasepool {
        IOSurfaceRef s = mk(W, H, 'BGRA', 4, row ? W * 4 + 16 : 0, NO); put(s, before, W, H); id<MTLTexture> t = tex(s, MTLPixelFormatBGRA8Unorm, W, H, 0); char nm[160]; int l = snprintf(nm, sizeof nm, "metal %s %s row %zu", wn[how], sn[sy], IOSurfaceGetBytesPerRow(s));
        if (!t) { SKIP("%s no texture", nm); CFRelease(s); continue; }
        id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); enc(cb, t, how, W, H); if (sy != NOTCOMMITTED) [cb commit]; if (sy == SCHEDULED || sy == SCHED_AVOID) [cb waitUntilScheduled]; if (sy == COMPLETED) [cb waitUntilCompleted];
        int st0 = (int)cb.status; cmp_t a = rd(s, want, before, W, H, sy == SCHED_AVOID ? 3 : 1); snprintf(nm + l, sizeof nm - l, " [status %d before the lock, %d after the read; 2 committed 3 scheduled 4 completed]", st0, (int)cb.status);
        if (sy == NOTCOMMITTED) [cb commit]; usleep(200000); cmp_t b = rd(s, want, before, W, H, 1); judge(nm, a, b, sy == SCHEDULED || sy == COMPLETED, W * H); CFRelease(s);
    }
    free(want); free(before);
}
// ---------------------------------------------------------------- two processes: the child draws, says "scheduled" or "flushed", the parent locks at once
static int child(char **argv) { // child <surface id> <what>
    IOSurfaceRef s = IOSurfaceLookup((IOSurfaceID)atoi(argv[2])); int what = atoi(argv[3]); char c = s ? 'k' : 'n'; id<MTLTexture> t = nil; CGContextRef g = NULL; freopen("/dev/null", "w", stdout);
    if (s && what < 3) { msetup(); t = tex(s, MTLPixelFormatBGRA8Unorm, W, H, 0); } else if (s) { g = ctx(s, 2); CGContextSetRGBFillColor(g, 1, 0, 0, 1); CGContextFillRect(g, CGRectMake(0, 0, W, H)); CGContextFlush(g); usleep(60000); }
    write(3, &c, 1); if (!s) return 1; read(4, &c, 1);
    if (t) { id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); enc(cb, t, what, W, H); [cb commit]; [cb waitUntilScheduled]; c = 'd'; write(3, &c, 1); read(4, &c, 1); }
    else { CGContextSetRGBFillColor(g, 1, 0, 0, 1); for (int i = 0; i < 60; i++) CGContextFillRect(g, CGRectMake(0, 0, W, H)); drawOp(g, FILL); CGContextFlush(g); c = 'd'; write(3, &c, 1); read(4, &c, 1); }
    return 0;
}
static void two(const char *self) {
    uint32_t *want = malloc(W * H * 4), *before = malloc(W * H * 4); fillv(before, W * H, 0xffff0000); static const char *n2[] = { "metal render", "metal blit", "metal compute", "cg fill" };
    for (int what = 0; what < 4; what++) for (int rep = 0; rep < 4; rep++) @autoreleasepool {
        IOSurfaceRef s = mk(W, H, 'BGRA', 4, 0, YES); put(s, before, W, H); if (what < 3) fillv(want, W * H, 0xff00ff00); else { memcpy(want, before, W * H * 4); wantOp(want, FILL); }
        int a[2], b[2]; pipe(a); pipe(b); posix_spawn_file_actions_t f; posix_spawn_file_actions_init(&f); int r1 = fcntl(a[1], F_DUPFD, 20), r2 = fcntl(b[0], F_DUPFD, 20); posix_spawn_file_actions_adddup2(&f, r1, 3); posix_spawn_file_actions_adddup2(&f, r2, 4); posix_spawn_file_actions_addclose(&f, r1); posix_spawn_file_actions_addclose(&f, r2);
        char id[16], w[4]; snprintf(id, sizeof id, "%u", IOSurfaceGetID(s)); snprintf(w, sizeof w, "%d", what); char *av[] = { (char *)self, "child", id, w, NULL }; pid_t p = 0; int e = posix_spawn(&p, self, &f, NULL, av, environ); posix_spawn_file_actions_destroy(&f);
        close(r1); close(r2); close(a[1]); close(b[0]); char c = 0; char nm[96]; snprintf(nm, sizeof nm, "two processes, %s, %s %d", n2[what], rep < 3 ? "lock, run" : "AvoidSync, run", rep + 1);
        if (e || read(a[0], &c, 1) != 1 || c != 'k') { SKIP("%s child %d answer %c", nm, e, c ? c : '-'); } else {
            write(b[1], "g", 1); read(a[0], &c, 1); cmp_t x = rd(s, want, before, W, H, rep < 3 ? 1 : 3); usleep(200000); cmp_t y = rd(s, want, before, W, H, 1); write(b[1], "q", 1); judge(nm, x, y, rep < 3, W * H); }
        close(a[0]); close(b[1]); if (p) waitpid(p, NULL, 0); CFRelease(s);
    }
    free(want); free(before);
}
// ---------------------------------------------------------------- Core Image
static void ci(void) {
    msetup(); CIContext *gpu = [CIContext contextWithMTLDevice:dev options:@{ kCIContextWorkingColorSpace:[NSNull null] }], *sw = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer:@YES, kCIContextWorkingColorSpace:[NSNull null] }];
    uint32_t *want = malloc(W * H * 4), *before = malloc(W * H * 4); fillv(before, W * H, 0xffff0000); fillv(want, W * H, 0xff00ff00); CGRect R = CGRectMake(0, 0, W, H);
    CIImage *green = [[CIImage imageWithColor:[CIColor colorWithRed:0 green:1 blue:0 alpha:1]] imageByCroppingToRect:R];
    // a heavy picture that still ends in plain green: many blurs of plain green, clamped at the edge
    CIImage *heavy = green; for (int i = 0; i < 12; i++) heavy = [[[heavy imageByClampingToExtent] imageByApplyingFilter:@"CIGaussianBlur" withInputParameters:@{ @"inputRadius":@40 }] imageByCroppingToRect:R];
    static const char *n[] = { "render:toIOSurface", "render:toCVPixelBuffer", "startTaskToRender IOSurface, not waited", "startTaskToRender, waited", "software render:toIOSurface" };
    for (int k = 0; k < 5; k++) for (int hv = 0; hv < 2; hv++) @autoreleasepool {
        CVPixelBufferRef pb = NULL; CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey:@{}, (id)kCVPixelBufferMetalCompatibilityKey:@YES }, &pb); IOSurfaceRef s = CVPixelBufferGetIOSurface(pb); put(s, before, W, H);
        CIImage *im = hv ? heavy : green; CIContext *c = k == 4 ? sw : gpu; NSError *er = nil; char nm[128]; snprintf(nm, sizeof nm, "ci %s %s", n[k], hv ? "12 blurs" : "plain colour"); double t0 = ms(); tol = hv ? 4 : 0;
        if (k == 0 || k == 4) [c render:im toIOSurface:s bounds:R colorSpace:nil]; else if (k == 1) [c render:im toCVPixelBuffer:pb bounds:R colorSpace:nil];
        else { CIRenderDestination *d = [[CIRenderDestination alloc] initWithIOSurface:(__bridge IOSurface *)s]; d.colorSpace = nil; CIRenderTask *t = [c startTaskToRender:im toDestination:d error:&er]; if (k == 3) [t waitUntilCompletedAndReturnError:&er]; }
        double t1 = ms() - t0; cmp_t a = rd(s, want, before, W, H, 1); usleep(200000); cmp_t b = rd(s, want, before, W, H, 1); judge(nm, a, b, k != 2, W * H); INFO("  the call itself took %.2f ms", t1); CVPixelBufferRelease(pb);
    }
    free(want); free(before);
}
// ---------------------------------------------------------------- the other direction
static int bufbad(id<MTLBuffer> b, uint32_t v, int n) { int bad = 0; const uint32_t *p = b.contents; for (int i = 0; i < n; i++) bad += p[i] != v; return bad; }
static void encRead(id<MTLCommandBuffer> cb, id<MTLTexture> t, id<MTLBuffer> o, int how) { uint32_t w = W;
    if (how) { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pRead]; [e setTexture:t atIndex:0]; [e setBuffer:o offset:0 atIndex:0]; [e setBytes:&w length:4 atIndex:1]; [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; }
    else { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:0]; [e endEncoding]; } }
static void dir(void) {
    msetup(); uint32_t *px = malloc(W * H * 4); static const char *rn[] = { "blit", "sampled in a kernel" };
    for (int row = 0; row < 2; row++) for (int how = 0; how < 2; how++) @autoreleasepool {
        IOSurfaceRef s = mk(W, H, 'BGRA', 4, row ? W * 4 + 16 : 0, NO); fillv(px, W * H, 0xff112233); put(s, px, W, H); id<MTLTexture> t = tex(s, MTLPixelFormatBGRA8Unorm, W, H, 0); id<MTLBuffer> o = [dev newBufferWithLength:W * H * 4 options:0]; char nm[128]; int worst = 0;
        for (uint32_t i = 0; i < 24; i++) @autoreleasepool { uint32_t v = 0xff000000 | (i * 0x0a0b0d + 0x10); fillv(px, W * H, v); put(s, px, W, H); id<MTLCommandBuffer> cb = [cq commandBuffer]; encRead(cb, t, o, how); [cb commit]; [cb waitUntilCompleted]; int b = bufbad(o, v, W * H); if (b > worst) worst = b; }
        snprintf(nm, sizeof nm, "CPU writes, GPU reads at once (%s), 24 rounds, row %zu", rn[how], IOSurfaceGetBytesPerRow(s)); if (worst) FAIL("%s wrong %d", nm, worst); else PASS("%s", nm);
        // GPU still reads the old picture, CPU locks for writing
        fillv(px, W * H, 0xff445566); put(s, px, W, H); id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); encRead(cb, t, o, how); [cb commit]; [cb waitUntilScheduled]; fillv(px, W * H, 0xff0000ee); double t0 = ms(); IOSurfaceLock(s, 0, NULL); double lk = ms() - t0; IOSurfaceUnlock(s, 0, NULL); BOOL use = IOSurfaceIsInUse(s); put(s, px, W, H); BOOL running = cb.status != MTLCommandBufferStatusCompleted; [cb waitUntilCompleted];
        int b = bufbad(o, 0xff445566, W * H); if (b) INFO("CPU writes while the GPU still reads (%s), row %zu: %d pixels of the reader changed under it, lock took %.2f ms, reader was running %d, IOSurfaceIsInUse said %d", rn[how], IOSurfaceGetBytesPerRow(s), b, lk, running, use); else PASS("CPU writes while the GPU still reads (%s), row %zu, lock took %.2f ms, in use %d", rn[how], IOSurfaceGetBytesPerRow(s), lk, use);
        CFRelease(s);
    }
    // GPU write, CPU partial write under a lock at once, both must be in the end picture
    for (int row = 0; row < 2; row++) @autoreleasepool { IOSurfaceRef s = mk(W, H, 'BGRA', 4, row ? W * 4 + 16 : 0, NO); fillv(px, W * H, 0xffff0000); put(s, px, W, H); id<MTLTexture> t = tex(s, MTLPixelFormatBGRA8Unorm, W, H, 0); id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); enc(cb, t, RENDER, W, H); [cb commit]; [cb waitUntilScheduled];
        IOSurfaceLock(s, 0, NULL); for (int y = 0; y < 16; y++) fillv((uint32_t *)((char *)IOSurfaceGetBaseAddress(s) + y * IOSurfaceGetBytesPerRow(s)), W, 0xff0000ff); IOSurfaceUnlock(s, 0, NULL); usleep(200000);
        uint32_t *w = malloc(W * H * 4); fillv(w, W * H, 0xff00ff00); fillv(w, W * 16, 0xff0000ff); cmp_t r = rd(s, w, NULL, W, H, 1); if (r.wrong) FAIL("GPU draws, CPU then writes 16 rows under a lock, row %zu: %d pixels wrong (the CPU's rows are %d), first %08x", IOSurfaceGetBytesPerRow(s), r.wrong, W * 16, r.first); else PASS("GPU draws, CPU then writes 16 rows, row %zu", IOSurfaceGetBytesPerRow(s)); free(w); CFRelease(s); }
    free(px);
}
// ---------------------------------------------------------------- the rest
static void planar(uint32_t fmt, const char *nm, int bits10, int w, int h) { @autoreleasepool {
    CVPixelBufferRef pb = NULL; CVPixelBufferCreate(NULL, w, h, fmt, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey:@{}, (id)kCVPixelBufferMetalCompatibilityKey:@YES }, &pb); if (!pb) { SKIP("planes %s not made", nm); return; }
    CVMetalTextureCacheRef tc = NULL; CVMetalTextureCacheCreate(NULL, NULL, dev, NULL, &tc); int badAt = 0, badLate = 0, n = 0;
    CVPixelBufferLockBaseAddress(pb, 0); for (int p = 0; p < 2; p++) memset(CVPixelBufferGetBaseAddressOfPlane(pb, p), 0x11, CVPixelBufferGetBytesPerRowOfPlane(pb, p) * CVPixelBufferGetHeightOfPlane(pb, p)); CVPixelBufferUnlockBaseAddress(pb, 0);
    id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); NSMutableArray *keep = [NSMutableArray new]; static const float col[2][2] = { { .2f, 0 }, { .4f, .8f } };
    for (int p = 0; p < 2; p++) { CVMetalTextureRef ct = NULL; MTLPixelFormat f = bits10 ? (p ? MTLPixelFormatRG16Unorm : MTLPixelFormatR16Unorm) : (p ? MTLPixelFormatRG8Unorm : MTLPixelFormatR8Unorm);
        CVMetalTextureCacheCreateTextureFromImage(NULL, tc, pb, (__bridge CFDictionaryRef)@{ (id)kCVMetalTextureUsage:@(MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead) }, f, CVPixelBufferGetWidthOfPlane(pb, p), CVPixelBufferGetHeightOfPlane(pb, p), p, &ct); if (!ct) { SKIP("planes %s no texture for plane %d", nm, p); CVPixelBufferRelease(pb); CFRelease(tc); return; }
        [keep addObject:CFBridgingRelease(ct)]; MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = CVMetalTextureGetTexture(ct); rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore; rp.colorAttachments[0].clearColor = MTLClearColorMake(col[p][0], col[p][1], 0, 1); [[cb renderCommandEncoderWithDescriptor:rp] endEncoding]; }
    [cb commit]; [cb waitUntilScheduled];
    for (int late = 0; late < 2; late++) { if (late) usleep(200000); int bad = 0; n = 0; CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        for (int p = 0; p < 2; p++) for (size_t y = 0; y < CVPixelBufferGetHeightOfPlane(pb, p); y++) { const uint8_t *r = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, p) + y * CVPixelBufferGetBytesPerRowOfPlane(pb, p); for (size_t x = 0; x < CVPixelBufferGetWidthOfPlane(pb, p) * (p + 1); x++, n++) { double e = col[p][p ? x & 1 : 0] * (bits10 ? 65535 : 255), g = bits10 ? ((const uint16_t *)r)[x] : r[x]; bad += fabs(e - g) > 1; } }
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly); if (late) badLate = bad; else badAt = bad; }
    if (badLate) FAIL("planes %s %dx%d still wrong after 200 ms: %d of %d", nm, w, h, badLate, n); else if (badAt) FAIL("planes %s %dx%d scheduled, at once %d of %d values wrong, 200 ms later 0", nm, w, h, badAt, n); else PASS("planes %s %dx%d", nm, w, h);
    [keep removeAllObjects]; CVPixelBufferRelease(pb); CFRelease(tc); } }
static void misc(void) {
    msetup();
    // every width and row length, read after the end of the GPU work: is the place of each pixel right?
    int sz[][2] = { { 1, 1 }, { 1, 7 }, { 3, 2 }, { 17, 5 }, { 63, 63 }, { 65, 64 }, { 129, 33 }, { 257, 255 }, { 1001, 77 } }; int extra[] = { 0, 4, 16, 60, 64, 4096 };
    for (unsigned i = 0; i < sizeof sz / sizeof *sz; i++) for (unsigned x = 0; x < 6; x++) for (int how = 0; how < 3; how++) @autoreleasepool { int w = sz[i][0], h = sz[i][1]; IOSurfaceRef s = mk(w, h, 'BGRA', 4, extra[x] ? w * 4 + extra[x] : 0, NO); char nm[96]; if (!s) { if (!how) SKIP("size %dx%d row +%d not made", w, h, extra[x]); continue; } snprintf(nm, sizeof nm, "size %dx%d row %zu %s", w, h, IOSurfaceGetBytesPerRow(s), wn[how]);
        uint32_t *px = malloc(w * h * 4); fillv(px, w * h, 0xffff0000); put(s, px, w, h); id<MTLTexture> t = tex(s, MTLPixelFormatBGRA8Unorm, w, h, 0); if (!t) { SKIP("%s no texture", nm); free(px); CFRelease(s); continue; }
        id<MTLCommandBuffer> cb = [cq commandBuffer]; enc(cb, t, how, w, h); [cb commit]; [cb waitUntilCompleted]; fillv(px, w * h, 0xff00ff00); cmp_t r = rd(s, px, NULL, w, h, 1); if (r.wrong) FAIL("%s wrong %d", nm, r.wrong); else PASS("%s", nm); free(px); CFRelease(s); }
    planar(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, "420v", 0, 640, 360); planar(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, "420f", 0, 642, 362); planar(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, "x420", 1, 640, 360); planar(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, "420v", 0, 130, 34);
    // seed: a finished GPU write must change it; a read-only lock must not
    @autoreleasepool { IOSurfaceRef s = mk(W, H, 'BGRA', 4, 0, NO); id<MTLTexture> t = tex(s, MTLPixelFormatBGRA8Unorm, W, H, 0); uint32_t a = IOSurfaceGetSeed(s); id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); enc(cb, t, RENDER, W, H); [cb commit]; [cb waitUntilScheduled]; uint32_t b = IOSurfaceGetSeed(s); BOOL use = IOSurfaceIsInUse(s); [cb waitUntilCompleted]; uint32_t c = IOSurfaceGetSeed(s); BOOL use2 = IOSurfaceIsInUse(s); IOSurfaceLock(s, 1, NULL); IOSurfaceUnlock(s, 1, NULL); uint32_t d = IOSurfaceGetSeed(s); IOSurfaceLock(s, 0, NULL); IOSurfaceUnlock(s, 0, NULL); uint32_t e = IOSurfaceGetSeed(s);
        INFO("seed before %u, scheduled %u, completed %u, after a read-only lock %u, after a write lock %u; in use while drawn %d, after %d", a, b, c, d, e, use, use2); if (c == a) FAIL("seed does not change after a finished GPU write"); else PASS("seed changes after a finished GPU write"); if (d != c) FAIL("read-only lock changed the seed"); else PASS("read-only lock keeps the seed"); if (e == d) FAIL("write lock keeps the seed"); else PASS("write lock changes the seed");
        usleep(50000); IOSurfaceIncrementUseCount(s); if (!IOSurfaceIsInUse(s)) FAIL("use count"); else PASS("use count up"); IOSurfaceDecrementUseCount(s); if (IOSurfaceIsInUse(s)) FAIL("in use after the last decrement"); else PASS("use count down");
        uint32_t old = 9; IOSurfaceSetPurgeable(s, kIOSurfacePurgeableVolatile, &old); uint32_t o2 = 9; IOSurfaceSetPurgeable(s, kIOSurfacePurgeableNonVolatile, &o2); if (old == 0 && (o2 == 1 || o2 == 2)) PASS("purgeable state %u -> %u", old, o2); else FAIL("purgeable state %u -> %u", old, o2); CFRelease(s); }
    // pool: a surface the GPU still writes comes back from the pool; the late write must not land on the CPU's new picture
    @autoreleasepool { CVPixelBufferPoolRef pool = NULL; CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey:@W, (id)kCVPixelBufferHeightKey:@H, (id)kCVPixelBufferIOSurfacePropertiesKey:@{}, (id)kCVPixelBufferMetalCompatibilityKey:@YES }, &pool); int same = 0, bad = 0; uint32_t *px = malloc(W * H * 4); IOSurfaceID last = 0;
        for (int i = 0; i < 10; i++) @autoreleasepool { CVPixelBufferRef pb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb); IOSurfaceRef s = CVPixelBufferGetIOSurface(pb); if (IOSurfaceGetID(s) == last) same++; last = IOSurfaceGetID(s); uint32_t v = 0xff000000 | (i + 1) * 0x050607; fillv(px, W * H, v); put(s, px, W, H); usleep(40000); cmp_t r = rd(s, px, NULL, W, H, 1); bad += r.wrong != 0;
            @autoreleasepool { id<MTLTexture> t = tex(s, MTLPixelFormatBGRA8Unorm, W, H, 0); id<MTLCommandBuffer> cb = [cq commandBuffer]; slow(cb); enc(cb, t, RENDER, W, H); [cb commit]; [cb waitUntilScheduled]; } CVPixelBufferRelease(pb); }
        if (bad) FAIL("pool: %d of 10 new CPU pictures overwritten by an older GPU write (the same surface came back at once %d times)", bad, same); else PASS("pool reuse, same surface came back %d times", same); free(px); CVPixelBufferPoolRelease(pool); }
    // lossless compressed formats, if offered
    uint32_t cf[] = { '&BGA', '&8v0', '&xv0' }; for (int i = 0; i < 3; i++) @autoreleasepool { CVPixelBufferRef pb = NULL; CVReturn r = CVPixelBufferCreate(NULL, 256, 256, cf[i], (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey:@{} }, &pb); SKIP("compressed %c%c%c%c %s (%d), CVIsCompressedPixelFormatAvailable %d", cf[i] >> 24, cf[i] >> 16 & 255, cf[i] >> 8 & 255, cf[i] & 255, pb ? "is made" : "not offered", r, CVIsCompressedPixelFormatAvailable(cf[i])); if (pb) CVPixelBufferRelease(pb); }
}
int main(int argc, char **argv) { @autoreleasepool {
    if (argc > 3 && !strcmp(argv[1], "child")) return child(argv);
    const char *g = argc > 1 ? argv[1] : "cg"; if (!strcmp(g, "cg")) cg(); else if (!strcmp(g, "metal")) metal(); else if (!strcmp(g, "two")) two(argv[0]); else if (!strcmp(g, "ci")) ci(); else if (!strcmp(g, "dir")) dir(); else if (!strcmp(g, "misc")) misc(); else return 2;
    printf("DONE %d pass, %d fail, %d skip\n", np, nf, nk); return nf != 0; } }

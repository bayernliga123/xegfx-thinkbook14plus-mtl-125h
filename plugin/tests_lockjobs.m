// CPU stand-ins. Only the generated headers contain driver code.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <os/lock.h>
#include <stdatomic.h>
#include "gfx.h"

static const char *test;
static int failures;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %s: %s\n", test, #x); failures++; } } while (0)
enum { Max = 320, Tag = 0xabcd0001u };
typedef struct {
    unsigned writes, reads, seen, packets, starts, ends, submits, seeds, locks;
    int submitError, fenceError;
    BOOL ready, done, publish, seedError, refused, stale, off, unmarked;
} Plan;
static Plan plans[3];
static _Thread_local BOOL completion;
static dispatch_semaphore_t entered, finished;
static int overlap;
static _Thread_local int cbHeld;      // depth of nvmtl_cb_lock on this thread
static void (^duringStart)(void), (^duringCopy)(void);     // the kernel has moved the seeds, the driver has not seen its answer
static uint32_t sid(Plan *p, unsigned i) { return 0x81230001u + (p-plans)*Max + i; }

@interface Surface : NSObject {
@public Plan *plan, *also; uint32_t number, seed, pixel;   // also: a later buffer that writes it too
}
@end
@implementation Surface @end
#define SURF(s) ((__bridge Surface *)(s))
#define IOSurfaceGetID(s) SURF(s)->number
#define IOSurfaceGetSeed(s) SURF(s)->seed
#define IOSurfaceGetBaseAddress(s) ((void *)&SURF(s)->pixel)
#define IOSurfaceGetBaseAddressOfPlane(s,p) IOSurfaceGetBaseAddress(s)
#define IOSurfaceGetBytesPerRowOfPlane(s,p) 4u
#define IOSurfaceGetHeightOfPlane(s,p) 1u
#define IOSurfaceGetAllocSize(s) 4u
enum { kIOSurfaceLockReadOnly=1, kIOSurfaceLockAvoidSync=2 };
typedef int IOReturn;
static int IOSurfaceLock(IOSurfaceRef s, int flags, uint32_t *seed) {
    CHECK(!completion || SURF(s)->plan->off);
    SURF(s)->plan->locks++;
    return 0;
}
static int IOSurfaceUnlock(IOSurfaceRef s, int flags, uint32_t *seed) {
    CHECK(!completion || SURF(s)->plan->off);
    if (seed) *seed = ++SURF(s)->seed;
    return 0;
}
static NSMutableDictionary<NSNumber *, Surface *> *surfaces;
#define IOConnectCallScalarMethod modelCall
static _Atomic unsigned g_xgdr_mark = 19;
static int IOConnectCallScalarMethod(unsigned conn, unsigned selector, const uint64_t *in,
                                    unsigned words, uint64_t *out, unsigned *nout) {
    unsigned op = in[0]&255, n = in[0]>>8&255, w = in[0]>>16&255, job = in[0]>>32;
    CHECK(conn == 19 && selector == 4 && *nout == 1);
    CHECK(n <= 28 && w <= n && words == 1+(n+1)/2);
    if (n > 28 || words != 1+(n+1)/2) return 1;
    if (op == 7 && job) {
        CHECK(!n && job-Tag < 3);
        if (job-Tag >= 3) return 1;
        Plan *p = plans + (job-Tag);
        CHECK((p->done || !strcmp(test, "nocopy")) && !p->ends && p->starts == 1);
        if (p->publish) CHECK(p->seeds == p->writes);
        p->ends++;
        *out = 1u<<31;
        return 0;
    }
    CHECK(n && (op == 6 || (op == 7 && n == 1 && !w)));
    if (!n) return 1;
    Surface *first = surfaces[@((uint32_t)in[1])];
    CHECK(first != nil);
    if (!first) return 1;
    Plan *p = first->plan;
    if (first->also && (op == 7 ? p->ends : p->starts && p->seen == p->writes+p->reads)) p = first->also;
    if (op == 7) {
        CHECK(completion && p->done && !p->ends && p->publish);
        CHECK(first->pixel == 42);
        p->seeds++;
        if (p->seedError) return 1;
        if (p->off) { *out = 0; return 0; }
        if (p->unmarked) { *out = 1u<<31; return 0; }
        first->seed++;
        *out = 0x80000001u;
        return 0;
    }
    unsigned key = Tag + (p-plans);
    CHECK(p->ready && !p->submits && !p->ends);
    CHECK(!cbHeld);   // the start can wait for the GPU: every commit of the program would stand with it
    CHECK(job == (p->packets ? key : 0));
    CHECK(n == MIN(28u, p->writes+p->reads-p->seen));
    CHECK(w == (p->seen < p->writes ? MIN(n, p->writes-p->seen) : 0));
    p->packets++;
    if (p->refused && job) { *out = 0; return 0; }
    if (!job) p->starts++;
    for (unsigned k=0; k<n; k++) {
        unsigned idNum = in[1+k/2] >> (32*(k%2));
        Surface *s = surfaces[@(idNum)];
        CHECK(idNum == sid(p, p->seen) || s->also == p);
        if (s && k < w) s->seed++;
        p->seen++;
    }
    if (duringStart) duringStart();
    *out = key;
    return 0;
}

typedef struct { Plan *owner; } nvmtl_inflight;
typedef struct { Plan *cb; int counter_recording; } nvk_cmdbuf;
typedef int nvmtl_host_copy_bindings;
@class NVMTLTexture, NVMTLCommandBuffer;
@interface NVMTLBuffer : NSObject {
@public int _hostPtr, _hostImmutable, _aheadInflight; os_unfair_lock _hostSyncLock;
}
@end
@interface NVMTLCommandQueue : NSObject {
@public NSMutableArray *_reservations, *_foldedWaits, *_heldBuffers; int _hasGpuPriority, _gpuPriority;
}
@end
@implementation NVMTLCommandQueue @end
@interface NVMTLIcbRun : NSObject { @public NVMTLCommandQueue *_queue; } @end
@interface NVMTLQueueReservation : NSObject { @public __weak NVMTLCommandBuffer *buffer; } @end
@implementation NVMTLQueueReservation @end
@interface NVMTLSurfaceUse : NSObject { @public NSMutableArray *_surfs; } @end
@implementation NVMTLSurfaceUse
- (void)add:(void *)s { if (!_surfs) _surfs = [NSMutableArray new]; if (![_surfs containsObject:(__bridge id)s]) [_surfs addObject:(__bridge id)s]; }
@end
@implementation NVMTLBuffer @end
@implementation NVMTLIcbRun @end
#include "part.h"
@interface NVMTLSurfaceSeed : NSObject { @public unsigned gpuLocks; BOOL stalled; } @end
@implementation NVMTLSurfaceSeed @end
@interface NVMTLTexture : NSObject {
@public NVMTLTexture *_parent; IOSurfaceRef _surf, _y422Surf;
    uint32_t _surfSid, _surfSeed, _surfGen, _y422Seed, _raw, _plane, _y422Plane;
    _Atomic uint64_t _selfWriteTag;
    BOOL _isDrawable, _hostImg, _xescaleTiled, _xescaleNeedsReadback, _wsInternalCompanion,
         _fbo, _wsScanoutPinned, _surfSynced, _vramOn, _y422Synced;
    _Atomic uint32_t _gpuWrites;
    struct { unsigned w,h,bpp; } _i;
    struct { void *map; } _y422Raw;
}
@end
@interface NVMTLTexture ()
- (BOOL)nvmtlSurfaceCopyable;
- (BOOL)nvmtlY422SurfaceIn;
- (void)nvmtlSurfaceInFor:(NVMTLCommandBuffer *)cb;
@end
@interface NVMTLCommandBuffer : NSObject {
@public NVMTLCommandQueue *_queue; NSMutableArray *_parts; NSArray *_surfDirty, *_presentations;
    NSUInteger _nextPart, _nextSubmit; NVMTLSurfaceUse *_surfUse; NSError *_cbError; NSMutableSet<NVMTLTexture *> *_surfCopied; BOOL _surfDeferred;
    NSSet *_surfOverwrites; uint32_t _sampledForeign[256], _nSampledForeign, _sampledForeignLast; uint64_t _sampledForeignBloom;
    BOOL _executionDone, _partsRetiring, _committed, _commitMarking, _allPartsForeignMarked,
         _recordingUnavailable, _held, _uncappedHostPresent, _cgWait, _deferPresent, _gpuTimingInvalid, _lockArm;
    uint32_t _nForeignMarked, _foreignMarked[256], _foreignWriteId; os_unfair_lock _foreignLock;
    id _reservation; NSCondition *_completionCondition; int _cbstatus, _rep; uint64_t _wsCommitNs, _writeOrder;
    struct { int presents, foreignReady; } _dirtyMap;
}
- (void)nvmtlFinishExecution:(NSError *)err;
@end

#define NVMTL_RELEASE 1
#define nvlog(...) ((void)0)
#define nvtrace(...) ((void)0)
#define nvmtl_vk_vendor() 0x8086
#define nvmtl_is_windowserver() NO
#define nvmtl_vk_foreign_surf_ready() YES
static BOOL noJobs;   // the kernel has stopped taking them
#define nvmtl_vk_foreign_surf_caps() (noJobs ? 0 : (1u<<20)|(1u<<19)|(1u<<18))
#define nvmtl_vk_foreign_surf_wait(...) 0
#define nvmtl_vk_foreign_surf_wait_and_mark(...) 0
#define nvmtl_vk_foreign_surf_mark(...) 0
#define nvmtl_noseed() NO
#define nvmtl_y422_row_bytes(w) (4*(w))
#define nvmtl_vk_image_upload_barrier(i) ((void)0)
#define nvmtl_surface_sync(r) (r)
#define nvmtl_vk_surface_dirty_try(...) 0
#define nvmtl_vk_surface_dirty(...) 0
#define nvmtl_vram_tag_bump(...) 0
#define nvmtl_vram_gen(...) 0
#define nvmtl_vram_tag_set(...) ((void)0)
#define nvmtl_surface_remark_later(...) ((void)0)
#define nvmtl_surface_host_xfer(...) 1
#define nvmtl_vk_image_read(q,i,base,row) (*(uint32_t *)(base)=42,0)
static char nvmtl_seed_key;
// Run deferred seed work deterministically after completion has returned.
static dispatch_block_t deferred;
#define dispatch_async(q,...) do { (void)(q); deferred = (__VA_ARGS__); } while (0)
static pthread_mutex_t cbMutex = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
#define nvmtl_cb_lock() (pthread_mutex_lock(&cbMutex), cbHeld++)
#define nvmtl_cb_unlock() (cbHeld--, pthread_mutex_unlock(&cbMutex))
#define nvmtl_vram_tag_current(...) NO
static unsigned long long g_surfin_skip, g_surfin_copy;
static BOOL nvmtl_surface_jobs(void);
#include "writers.h"
static int nvmtl_surface_pages_in(NVMTLTexture *r) {
    if (!strcmp(test, "nocopy")) return -1;
    r->_raw = SURF(r->_surf)->pixel;
    void (^once)(void) = duringCopy; duringCopy = nil;
    if (once) once();
    return 0;
}
#include "jobs.h"
#ifdef LEGACY
#define nvmtlSurfaceRefresh self
static NSArray *nvmtl_images_live;
static void nvmtl_surface_in_for_cb(NVMTLCommandBuffer *cb, NVMTLTexture *t) {}
#else
@interface NVMTLTexture ()
- (BOOL)nvmtlSurfaceRefresh;
@end
#endif
#undef dispatch_async
#ifdef LEGACY
static int nvmtl_vk_surface_lock_arm(uint32_t *ids, unsigned n) {
    for (unsigned i=0; i<n; i++) {
        Surface *s = surfaces[@(ids[i])];
        CHECK(s->plan->ready);
    }
    return 0;
}
#endif
@implementation NVMTLTexture
- (BOOL)nvmtlSurfaceCopyable { return YES; }
- (BOOL)nvmtlY422SurfaceIn { return YES; }
- (void)nvmtlSurfaceInFor:(NVMTLCommandBuffer *)cb {}
- (BOOL)nvmtlY422Upload:(int)start rows:(int)rows { return YES; }
- (void)nvmtlSurfaceOutRecordSeed:(uint32_t)seed { _surfSeed = seed; }
#include "publish.h"
@end

static NSMutableArray *nvmtl_pending_buffers, *nvmtl_quarantined_parts;
static _Atomic unsigned gsub_inflight, gsub_peak, gsub_ahead, g_ahead_running, gSkipEmpty;
static unsigned nvmtl_pump_generation;
static pthread_mutex_t g_ahead_submit_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_submitting_wait_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_submitting_wait_cnd = PTHREAD_COND_INITIALIZER;
#define nvmtl_ws_part_foreign_release(p) ((void)0)
#define nvmtl_vk_cmd_abandon(c) ((c)->cb=NULL)
#define nvmtl_folded_waits_open(q) NO
#define nvmtl_evfold_promised(e) 0u
#define nvmtl_evfold_on() YES
#define nvmtl_evfold_census(...) ((void)0)
#define nvmtl_evfold_promise_part(p) ((void)0)
#define nvmtl_evfold_unpromise_part(p) ((void)0)
#define nvmtl_gsub_census() ((void)0)
#define nvmtl_gsub_cap() 8u
#define nvmtl_skip_empty_on() YES
#define nvmtl_now_media_time() 1.0
#define nvmtl_prepare_submission_copies(p) ((void)0)
#define nvmtl_buffer_sync_in(b) ((void)(b))
#define nvmtl_ws_part_foreign_wait_and_acquire(p) YES
#define nvmtl_foreign_mark_part_if_needed(c,p) YES
#define nvmtl_mips_submitting(p) ((void)0)
#define nvmtl_mips_submitted(p) ((void)0)
#define nvmtl_vk_device_removed() YES
#define nvmtl_device_removed_error() [NSError errorWithDomain:@"lost" code:1 userInfo:nil]
#define nvmtl_gsub_ahead_on() YES
#define nvmtl_gsub_ahead_try_or_kick() ((void)0)
#define nvmtl_ws_part_landed(cb,i,set) (NSArray *)((NVMTLSubmissionPart *)(cb)->_parts[i])->surfaces
#define nvmtl_ws_part_release_after_out(...) ((void)0)
#define nvmtl_foreign_part_release_after_out(...) ((void)0)
#define nvmtl_ws_publish_settled(set,c) ((void)(set), YES)
#define nvmtl_submission_readonly_slots(p) 0
#define nvmtl_submission_copies(...) ((NSArray *)nil)
#define nvmtl_submission_needs_copyback(c,b,r) ((void)(r),NO)
#define nvmtl_buffer_sync_out(b) ((void)(b))
#define MTLCommandBufferErrorDomain @"submit"
#define MTLCommandBufferErrorInternal 1
#define MTLCommandBufferStatusCommitted 2
#define nvmtl_flush_held_queue_locked(q) NO
#define nvmtl_async_commit_on() YES
#define nvmtl_pump_buffers_ex(k) ((void)0)
#define nvmtl_ahead_kick() ((void)0)
#define nvmtl_pump_buffers() ((void)0)
#define nvmtl_ep_enter() 1
#define nvmtl_ws_mark_pending(cb) YES

static nvmtl_inflight *nvmtl_vk_inflight_new(void) { return calloc(1, sizeof(nvmtl_inflight)); }
#define nvmtl_vk_inflight_free(f) free(f)
static int nvmtl_vk_submit_begin(nvk_cmdbuf *cmd, nvmtl_inflight *f) {
    Plan *p = cmd->cb;
    CHECK(p->ready && !p->submits && !p->ends);
    CHECK(p->starts == !!(p->writes+p->reads));
    CHECK(p->seen == (p->refused ? 28 : p->writes+p->reads));
    p->submits++;
    if (overlap && p == plans+1) {
        dispatch_semaphore_signal(entered);
        dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
        CHECK(plans->ends == 1 && !p->ends);
    }
    if (f) f->owner = p;
    if (p->submitError) p->done = YES;
    return p->submitError;
}
static int nvmtl_vk_submit_begin_batch(nvk_cmdbuf **cmds, nvmtl_inflight **fs, unsigned n) {
    int rc = 0;
    for (unsigned i=0; i<n; i++) rc |= nvmtl_vk_submit_begin(cmds[i],fs[i]);
    return rc;
}
static int nvmtl_vk_submit_finish(nvmtl_inflight *f) {
    Plan *p = f->owner;
    CHECK(!p->done && !p->ends);
    p->done = YES;
    if (p->fenceError) free(f);
    return p->fenceError;
}
static int nvmtl_vk_submit_wait(nvk_cmdbuf *cmd) {
    int rc = nvmtl_vk_submit_begin(cmd, NULL);
    cmd->cb->done = YES;
    return rc ?: cmd->cb->fenceError;
}

@implementation NVMTLCommandBuffer
- (void)nvmtlRecordKernelStart:(double)t {}
- (void)nvmtlRecordKernelEnd:(double)t {}
- (void)nvmtlMarkScheduled {}
- (void)nvmtlDeferPresent {}
- (void)nvmtlCollectDeviceTiming:(nvk_cmdbuf *)cmd {}
- (NSError *)nvmtlIcbDue { return nil; }
- (void)nvmtlSealPartWithSignal:(id)e value:(uint64_t)v restart:(BOOL)b {}
#include "events.h"
@end
#include "dealloc.h"

@interface Event : NSObject
@property uint64_t signaledValue;
@end
@implementation Event @end

static NSMutableArray<NVMTLTexture *> *kept;   // the images of a case, after their buffer let go of them
static BOOL among(const char *names) { char word[32]; snprintf(word, sizeof word, " %s ", test); return strstr(names, word) != NULL; }
static BOOL apart(void) { return among(" apart apart-single apart-batch apart-front "); }                            // two textures of one plane: two images
static BOOL copied(void) { return apart() || among(" copy cleared late gate midcopy twice unmarked failed nocopy switched parts later-fails "); }   // the image is a copy of the surface
static BOOL asked(void) { return among(" late gate midcopy nocopy switched "); }                       // and the buffer needs what is in it
static NVMTLCommandBuffer *buffer(NVMTLCommandQueue *q, Plan *p) {
    NVMTLCommandBuffer *cb = [NVMTLCommandBuffer new];
    cb->_queue = q;
    cb->_parts = [NSMutableArray new];
    if (!p) return cb;
    NVMTLSubmissionPart *part = [NVMTLSubmissionPart new];
    part->commands.cb = p;
    part->encoders = 1;
    [cb->_parts addObject:part];
    NSMutableArray *outputs = [NSMutableArray new];
    if (p->reads || !strcmp(test,"alias")) {
        cb->_surfUse = [NVMTLSurfaceUse new];
        cb->_surfUse->_surfs = [NSMutableArray new];
    }
    for (unsigned i=0; i<p->writes+p->reads; i++) {
        Surface *s = [Surface new];
        s->plan = p; s->number = sid(p,i); s->seed = 7;
        surfaces[@(s->number)] = s;
        if (i >= p->writes) { [cb->_surfUse->_surfs addObject:s]; continue; }
        NVMTLTexture *t = [NVMTLTexture new];
        t->_i.w = t->_i.h = 1; t->_i.bpp = 4;
        t->_surfSeed = p->stale ? 5 : 7;
        t->_selfWriteTag = (1ull<<32) | t->_surfSeed;
        if (!strcmp(test,"gate422")) {
            t->_y422Surf = (__bridge void *)s; t->_y422Raw.map = &t->_raw; t->_y422Seed = 7; t->_y422Synced = YES;
            part->y422Outputs = cb->_surfCopied = [NSMutableSet setWithObject:t];
            [kept addObject:t];
            continue;
        }
        if (!strcmp(test,"copy") && i == 1) {
            t->_y422Surf = (__bridge void *)s;
            t->_raw = 42; t->_y422Raw.map = &t->_raw; t->_y422Seed = 7;
            part->y422Outputs = [NSSet setWithObject:t];
            [kept addObject:t];
            continue;
        }
        t->_surf = (__bridge void *)s;
        t->_hostImg = !copied();
        if (t->_hostImg) s->pixel = 42;
        else { t->_surfSynced = !p->stale; [kept addObject:t]; }
        if (asked()) cb->_surfCopied = [NSMutableSet setWithObject:t];
        [outputs addObject:t];
        if (!strcmp(test,"alias")) {
            NVMTLTexture *view = [NVMTLTexture new];
            view->_parent = t;
            [outputs insertObject:view atIndex:0];
            [cb->_surfUse->_surfs addObject:s];
        }
    }
    // Keep packet order deterministic while exercising the same fast enumeration.
    part->surfaces = (id)outputs;
    return cb;
}
static void drain(NVMTLCommandBuffer *cb) {
    completion = YES;
    while (!cb->_executionDone) {
        if ([cb nvmtlAdvancePartAllowBlocking:YES nowNs:0] != 1) { CHECK(NO); break; }
    }
    completion = NO;
}
static void *complete(void *arg) {
    @autoreleasepool {
        dispatch_semaphore_wait(entered, DISPATCH_TIME_FOREVER);
        drain((__bridge NVMTLCommandBuffer *)arg);
        dispatch_semaphore_signal(finished);
    }
    return NULL;
}
static void ahead(void) {
    pthread_mutex_lock(&g_ahead_submit_mtx);
    nvmtl_gsub_ahead_pass1();
    pthread_mutex_unlock(&g_ahead_submit_mtx);
}
static BOOL is(const char *name) { return !strcmp(test,name); }
static void cpuWrites(Plan *p, uint32_t pixel) { Surface *s = surfaces[@(sid(p,0))]; s->pixel = pixel; s->seed++; }
static unsigned run(void) {
    NVMTLCommandQueue *q = [NVMTLCommandQueue new];
    Plan *a = plans, *b = plans+1;
    a->writes = 1;
    if (is("empty") || is("read")) a->writes = 0;
    if (is("read") || is("mixed")) a->reads = 1;
    if (is("chunks")) { a->writes = 31; a->reads = 30; }
    if (is("large")) { a->writes = 257; a->reads = 1; }
    if (is("partial")) { a->reads = 29; a->refused = YES; }
    if (is("copy")) a->writes = 2;
    a->seedError = is("seed-failure");
    a->off = is("off");
    a->unmarked = is("unmarked");
    a->stale = is("stale") || is("cleared");   // cleared: the CPU changed the surface, and the buffer overwrites all of it
    if (is("reject") || is("batch-reject") || is("sync-reject")) a->submitError = -1;
    if (is("lost") || is("release-lost") || is("retire") || is("failed")) a->fenceError = -2;
    a->publish = !a->submitError && !a->fenceError && !is("abandon") && !is("nocopy");
    NVMTLCommandBuffer *cb = buffer(q,a);
    NVMTLCommandBuffer *prior = nil;
    Event *event = [Event new];
    if (is("earlier") || is("enqueue")) {
        prior = buffer(q,NULL);
        [prior nvmtlReserveQueue];
    }
    if (among(" own earlier sync gate gate422 ")) {
        NVMTLSubmissionPart *wait = [NVMTLSubmissionPart new];
        wait->waitEvent = event; wait->value = 1;
        [(prior ?: cb)->_parts insertObject:wait atIndex:0];
        if (prior) [prior nvmtlSubmitWithEvents];
    }
    const BOOL held = prior || among(" own sync gate gate422 ");   // by the program: the kernel must not hear of the job before that ends
    a->ready = !held;
    if (is("twice")) duringStart = ^{ surfaces[@(sid(a,0))]->seed++; };   // a job of another queue that writes the same surface starts as well
    if (is("late")) cpuWrites(a, 42);
    if (is("midcopy")) {
        cpuWrites(a, 41);
        duringCopy = ^{ cpuWrites(a, 42); };
    }
    const BOOL batch = is("batch") || is("batch-reject");
    NVMTLCommandBuffer *next = nil;
    if (apart() || is("later-fails")) {   // b writes the same surface, through its own texture (apart) or through that of a
        b->writes = 1; b->publish = apart(); b->ready = YES; b->fenceError = apart() ? 0 : -2;
        next = buffer(q, b);
        NVMTLTexture *t = ((NSArray *)(id)((NVMTLSubmissionPart *)cb->_parts[0])->surfaces)[0], *u = ((NSArray *)(id)((NVMTLSubmissionPart *)next->_parts[0])->surfaces)[0];
        if (apart()) { u->_surf = t->_surf; next->_surfCopied = [NSMutableSet setWithObject:u]; next->_surfDeferred = YES; }
        else { ((NVMTLSubmissionPart *)next->_parts[0])->surfaces = (id)@[t]; [kept removeObject:u]; }
        SURF(t->_surf)->also = b;
        if (is("apart-single")) ((NVMTLSubmissionPart *)next->_parts[0])->nSampledForeign = 1;   // not in a batch
        [cb nvmtlSubmitWithEvents];
        if (!is("apart-batch")) ahead();
        if (is("apart-front")) { q = [NVMTLCommandQueue new]; next->_queue = q; }   // no buffer of its queue is before it
        [next nvmtlSubmitWithEvents];
        ahead();
        CHECK(a->submits == 1 && b->submits == !apart());
        if (is("apart-front")) CHECK([next nvmtlAdvancePartAllowBlocking:YES nowNs:0] == 0 && !b->submits);
        drain(cb); [nvmtl_pending_buffers removeObjectIdenticalTo:cb]; [cb->_queue->_reservations removeObjectIdenticalTo:cb->_reservation];
        if (apart()) { ahead(); CHECK(b->submits == 1 && u->_raw == 42); }   // what a wrote
        else CHECK(!t->_surfSynced);                                          // not settled: b still writes it
        drain(next);
        CHECK(!nvmtl_images_live.count);
        if (!apart()) { CHECK(!t->_surfSynced && nvmtl_quarantined_parts.count == 1); return 1; }   // b left nothing of worth
        return 2;
    }
    if (is("parts")) {   // the buffer overwrites the surface and reads it in a later part: the CPU may write in between
        NVMTLTexture *t = ((NSArray *)(id)((NVMTLSubmissionPart *)cb->_parts[0])->surfaces)[0];
        cb->_surfOverwrites = [NSMutableSet setWithObject:t];
        nvmtl_surface_in_for_cb(cb, t);
        CHECK([cb->_surfCopied containsObject:t] && cb->_surfDeferred);
    }
    if (is("switched")) { cb->_surfDeferred = YES; cpuWrites(a, 42); }
    if (is("nocopy")) cpuWrites(a, 42);
    if (is("reverse") || is("behind-error") || is("marking")) {   // enqueued behind cb, committed before it
        [cb nvmtlReserveQueue];
        *b = *a; b->ready = NO;
        next = buffer(q,b);
        [next nvmtlSubmitWithEvents];
        CHECK(!b->starts); b->ready = YES;
    }
    if (is("behind-error")) { cb->_cbError = nvmtl_device_removed_error(); a->ready = NO; }
    if (is("marking")) next->_commitMarking = YES;   // its commit still runs on another thread
    [cb nvmtlSubmitWithEvents];
    if (next) CHECK(b->starts == 1);
    if (is("marking")) next->_commitMarking = NO;
    if (is("behind-error")) {   // the buffer with the error never runs, the one behind it does
        CHECK(!a->starts); cb->_executionDone = YES; [nvmtl_pending_buffers removeObjectIdenticalTo:cb]; [q->_reservations removeObjectIdenticalTo:cb->_reservation];
        ahead(); drain(next); plans[0] = *b;
        return 1;
    }
    if (batch) {   // held back for a moment (commitAndHold), then flushed: its job starts with the batch
        *b = *a; b->reads = 1; b->ready = YES; b->packets = b->starts = b->seen = 0;
        next = buffer(q,b);
        [next nvmtlReserveQueue]; next->_committed = next->_allPartsForeignMarked = YES;
        [nvmtl_pending_buffers addObject:next];
    }
    if (!held && !is("empty")) CHECK(a->starts == 1);   // a lock right after the commit waits for it
    if (held) {
        ahead();
        CHECK(!a->packets && !a->submits);
        if (is("enqueue")) { a->ready = YES; [prior nvmtlSubmitWithEvents]; CHECK(a->starts == 1); }
        else { if (is("gate") || is("gate422")) cpuWrites(a, 42); event.signaledValue = 1; }
    }
    a->ready = YES;
    if (is("sync") || is("sync-reject")) { drain(cb); return 1; }
    if (is("reject")) ((NVMTLSubmissionPart *)cb->_parts.lastObject)->nSampledForeign = 1;
    if (is("switched")) noJobs = YES;
    ahead();
    noJobs = NO;
    if (is("nocopy")) {   // the image does not hold what the surface holds: the part fails, and the GPU never gets it
        CHECK(!a->submits && a->ends == 1 && ((NVMTLSubmissionPart *)cb->_parts.lastObject)->aheadFailed);
        a->submits = 1; a->done = YES; a->publish = NO;
        drain(cb);
        CHECK(!((NVMTLTexture *)kept[0])->_gpuWrites);
        return 1;
    }
    if (is("switched")) CHECK(((NVMTLTexture *)kept[0])->_raw == 42);
    CHECK(a->submits == 1 && a->ends == !!a->submitError);
    duringStart = nil;
    if (batch) CHECK(b->submits == 1 && b->ends == !!b->submitError);
    if (is("release-lost") || is("abandon")) {
        [nvmtl_pending_buffers removeAllObjects];
        cb = nil; q = nil;
        return 1;
    }
    if (is("release")) {
        cb = nil; q = nil;
        CHECK(!a->done && !a->ends);
        drain(nvmtl_pending_buffers.firstObject);
        return 1;
    }
    if (is("retire")) {
        completion = YES;
        [cb nvmtlFinishExecution:nvmtl_device_removed_error()];
        completion = NO;
        CHECK(nvmtl_quarantined_parts.count == 1 && a->ends == 1);
        return 1;
    }
    if (is("overlap")) {
        overlap = 1;
        entered = dispatch_semaphore_create(0); finished = dispatch_semaphore_create(0);
        pthread_t thread;
        CHECK(!pthread_create(&thread,NULL,complete,(__bridge void *)cb));
        b->writes = 1; b->publish = YES;
        next = buffer(q,b);
        b->ready = YES;
        [next nvmtlSubmitWithEvents];
        ahead();
        CHECK(!pthread_join(thread,NULL));
        drain(next);
        overlap = 0;
        return 2;
    }
    NVMTLSubmissionPart *part = cb->_parts.lastObject;
    for (NVMTLTexture *t in part->surfaces) if (!t->_parent) {
        unsigned expected = a->stale ? 5 : 8;
        if (t->_hostImg) { CHECK(t->_surfSeed == expected && t->_selfWriteTag == ((1ull<<32)|expected)); continue; }
        if (asked()) CHECK(t->_raw == 42);   // the CPU's pixels came first
        // While the GPU writes it nothing is copied over it: not with a seed that moves late, not with one that others move, not at the question of a later buffer.
        SURF(t->_surf)->seed += 3; SURF(t->_surf)->pixel = 13;
        (void)[t nvmtlSurfaceRefresh];
        CHECK(t->_gpuWrites == 1 && t->_raw != 13);
    }
    for (NVMTLTexture *t in part->y422Outputs) CHECK(t->_raw == 42 && t->_gpuWrites == 1);
    if (prior) drain(prior);
    drain(cb);
    if (next) drain(next);
    CHECK(a->ends == a->starts);
    if (is("lost") || is("failed")) CHECK(nvmtl_quarantined_parts.count == 1);
    for (NVMTLTexture *t in kept) CHECK(!t->_gpuWrites && t->_surfSynced + t->_y422Synced == !a->fenceError);   // a failed write leaves nothing of worth
    return 1+!!next;
}
int main(int argc, char **argv) {
    alarm(8);
    const char *cases[] = {"empty","one","read","mixed","alias","chunks","partial","large",
        "own","earlier","enqueue","reject","batch","batch-reject","sync","sync-reject","lost",
        "retire","release","abandon","release-lost","overlap","copy","stale","cleared","late","gate","gate422","midcopy","twice","failed","reverse","behind-error","marking","seed-failure","off","unmarked","nocopy","switched","parts","later-fails","apart","apart-single","apart-batch","apart-front"};
    unsigned ran = 0;
    for (unsigned i=0; i<sizeof(cases)/sizeof(*cases); i++) {
        test = cases[i];
        if (argc>1 && !is(argv[1])) continue;
        int before = failures;
        memset(plans,0,sizeof plans);
        unsigned n;
        @autoreleasepool {
            surfaces = [NSMutableDictionary new]; kept = [NSMutableArray new];
            n = run();
            nvmtl_pending_buffers = nil;
            nvmtl_quarantined_parts = nil;
        }
        CHECK(!gsub_inflight);
        for (unsigned j=0; j<n; j++) {
            Plan *p = plans+j;
            CHECK(p->submits == 1 && p->done);
            CHECK(p->starts == !!(p->writes+p->reads) && p->ends == p->starts);
            CHECK(p->locks == (p->off ? p->writes : 0));
            if (p->publish) CHECK(p->seeds == p->writes);
        }
        CHECK(!!deferred == (plans->seedError || plans->unmarked));
        if (deferred) {
            deferred();
            deferred = nil;

            CHECK(plans->locks == 1);
        }
        surfaces = nil; kept = nil; nvmtl_surface_writers = nil; duringStart = duringCopy = nil;
        printf("%s %s\n", failures == before ? "PASS" : "FAIL", test);
        ran++;
    }
    return !ran || failures != 0;
}

/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

@interface NVMTLQueueReservation : NSObject { @public __weak NVMTLCommandBuffer *buffer; _Atomic BOOL earlyQueued; } @end
@implementation NVMTLQueueReservation @end
// An executeCommandsInBuffer that waits in a part of its own: NVMTLIndirectRun.m
@interface NVMTLIcbRun : NSObject {
@public
    id _enc; NVMTLCommandBuffer *_cb;    // the twin encoder, and the command buffer it records in, which is never committed
    NVMTLIndirectCommandBuffer *_icb; NSRange _range;
    NVMTLBuffer *_rangeMem;              // where the GPU copied the range to, nil when the call named it
    NVMTLCommandQueue *_queue; unsigned _encoder, _barriers;
}
@end
@implementation NVMTLIcbRun
@end
@interface NVMTLSubmissionPart : NSObject {
@public
    nvk_cmdbuf commands;
    NVMTLIcbRun *icbRun;                 // its commands are not recorded yet
    NSSet *resources, *writeResources, *surfaces, *y422Outputs;
    NSArray *scratch;
    id waitEvent, signalEvent;
    uint64_t value;
    unsigned encoders;
    NSArray *signals;
    NSSet<NVMTLTexture *> *mipFills, *mipWrites;   // see nvmtl_mips_owe
    nvmtl_inflight *inflight;
    int aheadFailed;
    BOOL waitFolded;
    BOOL aheadEmpty;
    BOOL claimed;
    BOOL countedAheadCopies;
    _Atomic int submitting;
    NSArray<NVMTLBuffer *> *copyInputs;
    BOOL copyInputsPrepared, hasHostCopies;
    nvmtl_host_copy_bindings copyBindings;
    uint32_t sampledForeign[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nSampledForeign;
    uint32_t wsForeignHeld[NVMTL_WS_FOREIGN_HOLD_MAX];
    uint32_t nWsForeignHeld;
    BOOL wsForeignHeldReadOnly;
    _Atomic int foreignInputsReady;
    uint64_t submittedNs;
    uint32_t lockJob;                    // see nvmtl_lock_job_start
    BOOL jobAsked;                       // at the commit
    NSMutableArray<NVMTLTexture *> *imagesLive;   // see nvmtl_images_submitting
}
@end
static pthread_mutex_t g_ahead_submit_mtx = PTHREAD_MUTEX_INITIALIZER;
static _Atomic int g_ahead_rescan;
static _Atomic int g_ahead_running;
static pthread_mutex_t g_submitting_wait_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  g_submitting_wait_cnd = PTHREAD_COND_INITIALIZER;
static _Atomic unsigned gsub_inflight;
static _Atomic unsigned long long gsub_ahead, gsub_peak;
static NSMutableArray *nvmtl_quarantined_parts;
static _Atomic int g_held_cb_count;
static NSHashTable<NVMTLCommandQueue *> *g_held_queues;

BOOL nvmtl_has_held_queues(void) {
    return atomic_load_explicit(&g_held_cb_count, memory_order_acquire) > 0;
}
static dispatch_queue_t nvmtl_present_queue(void) {
    static dispatch_queue_t presentQ;
    static dispatch_once_t presentOnce;
    dispatch_once(&presentOnce, ^{
        presentQ = dispatch_queue_create("com.nvmtl.present",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    });
    return presentQ;
}
static void nvmtl_ws_part_foreign_release(NVMTLSubmissionPart *part) {
    if (!part) return;
    const uint32_t n = __atomic_exchange_n(&part->nWsForeignHeld, 0u, __ATOMIC_ACQ_REL);
    if (!n) return;
    const BOOL isRO = part->wsForeignHeldReadOnly;
    uint32_t failed[NVMTL_WS_FOREIGN_HOLD_MAX];
    uint32_t nFail = 0u;
    const int rc = isRO
        ? nvmtl_vk_foreign_surf_release_ro(part->wsForeignHeld, n, failed, &nFail)
        : nvmtl_vk_foreign_surf_release(part->wsForeignHeld, n, failed, &nFail);
    if (rc < 0 && nFail > 0u) {
        /* Per-chunk retry already ran inside dispatcher; restore ONLY unconfirmed SIDs so
         * chunk 1 is never double-decremented if chunk 2 failed transport (r71 B01). */
        if (nFail > NVMTL_WS_FOREIGN_HOLD_MAX) nFail = NVMTL_WS_FOREIGN_HOLD_MAX;
        memcpy(part->wsForeignHeld, failed, nFail * sizeof(uint32_t));
        uint32_t expected = 0u;
        (void)__atomic_compare_exchange_n(&part->nWsForeignHeld, &expected, nFail, false,
                                          __ATOMIC_RELEASE, __ATOMIC_RELAXED);
    } else {
        part->wsForeignHeldReadOnly = NO;
    }
}
static int nvmtl_gsub_finish(NVMTLSubmissionPart *part) {
    nvmtl_inflight *const f = part->inflight;
    part->inflight = NULL;
    const int r = nvmtl_vk_submit_finish(f);
    nvmtl_ws_part_foreign_release(part);
    atomic_fetch_sub(&gsub_inflight, 1);
    if (r == 0) nvmtl_vk_inflight_free(f);
    return r;
}
@interface NVMTLPendingSurfaceWrite : NSObject {
@public __weak NVMTLCommandBuffer *buffer; __weak NVMTLTexture *texture; uint32_t seed;
}
@end
@implementation NVMTLPendingSurfaceWrite @end
// Queue keys and command-buffer references are weak. An abandoned recording is
// never registered; completion removes committed entries without retaining VRAM.
static NSMapTable *nvmtl_surface_writers;
static uint64_t nvmtl_write_order;   // the order of nvmtl_pending_buffers, under the same lock
// <wtl>
// surface id and plane in one tagged NSNumber: no allocation on the per-bind path (it was a formatted string)
static id nvmtl_surface_writer_key(NVMTLTexture *t) {
    return @(((unsigned long long)IOSurfaceGetID(t->_surf) << 8) | ((unsigned long long)t->_plane & 0xff));
}
// </wtl>
static BOOL nvmtl_surface_copied(NVMTLTexture *t) { return t->_y422Surf || (t->_surf && !t->_hostImg && !t->_xescaleTiled); }   // its image is not the pages of the surface
static BOOL nvmtl_surface_pending_write(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    if (!cb || !t || !t->_surf) return NO;
    nvmtl_cb_lock();
    BOOL found = NO;
    id key = nvmtl_surface_writer_key(t);   // <wtl>
    for (id queue in nvmtl_surface_writers.keyEnumerator) {
        NSDictionary *writes = [nvmtl_surface_writers objectForKey:queue];
        NVMTLPendingSurfaceWrite *write = writes[key];
        NVMTLCommandBuffer *writer = write ? write->buffer : nil;
        NVMTLTexture *backing = write ? write->texture : nil;
        const BOOL sameBacking = backing && (backing == t || (backing->_vramOn && t->_vramOn));
        if (writer && writer != cb && sameBacking && write->seed == IOSurfaceGetSeed(t->_surf)) { found = YES; break; }
    }
    nvmtl_cb_unlock();
    return found;
}
// This and the next one: without the kernel's jobs. With them nothing is copied before nvmtl_images_submitting.
static void nvmtl_surface_register_writes(NVMTLCommandBuffer *cb) {
    if (nvmtl_surface_jobs()) return;
    nvmtl_cb_lock();
    if (!nvmtl_surface_writers) nvmtl_surface_writers = [NSMapTable weakToStrongObjectsMapTable];
    NSMutableDictionary *writes = [nvmtl_surface_writers objectForKey:cb->_queue];
    for (NVMTLSubmissionPart *part in cb->_parts) for (NVMTLTexture *t in part->surfaces) {
        if (!t->_surf || !nvmtl_surface_copied(t)) continue;
        if (!writes) { writes = [NSMutableDictionary new]; [nvmtl_surface_writers setObject:writes forKey:cb->_queue]; }
        NVMTLPendingSurfaceWrite *write = [NVMTLPendingSurfaceWrite new];
        write->buffer = cb; write->texture = t; write->seed = IOSurfaceGetSeed(t->_surf);
        writes[nvmtl_surface_writer_key(t)] = write;
    }
    nvmtl_cb_unlock();
}
// A copy of CPU pixels into an image that this buffer writes, begun before the write was registered, ends before the GPU gets the buffer.
static void nvmtl_surface_settle_copies(NVMTLCommandBuffer *cb) {
    if (nvmtl_surface_jobs()) return;
    for (NVMTLSubmissionPart *part in cb->_parts) for (NVMTLTexture *t in part->surfaces)
        if (nvmtl_surface_copied(t)) @synchronized (nvmtl_surface_sync(t)) {}
}
// WindowServer frame completion, with NVAccel's nvSurfGpuEscape: each surface a WindowServer command buffer renders is
// marked pending when it commits and ready when the GPU has finished it, and the swap waits for that in the kernel, off
// WindowServer's thread (NVIDIA completes flips on the display's flip event, never in the compositor). The marks go
// through NVK's surface escape because WindowServer's sandbox denies sysctl writes. A mark the kernel does not take (an
// older NVAccel, debug.nvaccel_surface_gpu_on=0) keeps WindowServer's own wait; that answer is re-read every second.
static _Atomic int nvmtl_ws_marks_on = -1;
static _Atomic uint64_t nvmtl_ws_marks_checked;
static BOOL nvmtl_ws_kernel_waits(void) {
    static _Atomic int ws = -1;
    int v = atomic_load_explicit(&ws, memory_order_relaxed);
    if (v < 0) {
        v = (getprogname() && !strcmp(getprogname(), "WindowServer") && !getenv("NVMTL_WS_WAIT_COMPLETION")) ? 1 : 0;
        atomic_store_explicit(&ws, v, memory_order_relaxed);
    }
    if (!v) return NO;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (atomic_load(&nvmtl_ws_marks_on) < 0 || now - atomic_load(&nvmtl_ws_marks_checked) > 1000000000ull) {
        const int on = nvmtl_vk_surface_gpu_mark(0, 0) == 0;   // surface 0: a probe the kernel answers and ignores
        if (on != atomic_exchange(&nvmtl_ws_marks_on, on))
            nvlog("WindowServer frame completion: %s", on ? "the swap waits in NVAccel (no composite wait here)" : "waiting for each composite here");
        atomic_store(&nvmtl_ws_marks_checked, now);
    }
    return atomic_load(&nvmtl_ws_marks_on) == 1;
}
static const void *const nvmtl_ws_marks_key = &nvmtl_ws_marks_key;
static void nvmtl_ws_mark(uint32_t sid, BOOL pending) {
    uint32_t rc = nvmtl_vk_surface_gpu_mark(sid, pending);
    if (rc != 0u && !pending) {
        /* Retry ready release once on transient Selector 1 error so gSurfPend never wedges (r73). */
        rc = nvmtl_vk_surface_gpu_mark(sid, 0);
        if (rc != 0u) {
            static unsigned nRelFail;
            if (nRelFail++ < 8u)
                nvlog("WindowServer marks: ready mark failed for surface %u (rc=%#x)", sid, rc);
        }
    }
}
// Marking WindowServer's surfaces newest in VRAM at commit is only safe when NVAccel's page-off waits for a pending
// surface (NVAccelSurfaceWait). Without that wait a CPU lock or a copied present pages the surface off while the GPU
// is still drawing it: blank window panes, a torn band, a Dock without its icons. Such an accelerator (a package that
// pairs this plugin with an older one) keeps the ordering it was built for: the surface is marked newest after the GPU
// has finished, and the pending marks are released when the whole command buffer has. Read once per process.
static BOOL nvmtl_ws_surface_wait(void) {
    static int on = -1;
    if (on < 0) {
        on = nvmtl_vk_accel_surface_wait() ? 1 : 0;
        nvlog("WindowServer surfaces: %s", on ? "marked newest in VRAM at commit (NVAccel's page-off waits for the GPU)"
                                              : "marked newest after the GPU finishes (NVAccel's page-off does not wait)");
    }
    return on == 1;
}
// What one WindowServer command buffer holds: the surfaces it marked pending in the kernel, and the textures whose shared
// VRAM its commit marked newest. early is fixed at commit (nvmtl_ws_surface_wait): the marks are released part by part.
@interface NVMTLSurfaceHolds : NSObject { @public NSMutableSet *ids; NSSet *dirtied; BOOL early; uint64_t t0; } @end
@implementation NVMTLSurfaceHolds @end
// A texture whose part has landed while its surface is still held, published by the holder that releases it last.
// dirtied: the commit marked its VRAM newest, so publication is bookkeeping only (nvmtlSurfaceOutDirtied:).
@interface NVMTLDeferredPublication : NSObject { @public NVMTLTexture *texture; BOOL dirtied; __weak NVMTLCommandBuffer *owner; } @end
@implementation NVMTLDeferredPublication @end
// The kernel keeps one pending bit per surface, with no owner. WindowServer commits overlapping command buffers that
// write the same surface, so the holders are counted here and the kernel mark is released only when the last of them has
// finished with it; an older command buffer finishing first would otherwise release a surface the newer one still writes.
// With the early ordering nothing is published while its surface is still held. A dirtied texture's bookkeeping would
// call the surface current with another write in flight; a full publication (a private copy, or a texture whose commit
// mark was refused) locks the surface, and that lock's page-off would wait for a mark only this completion thread can
// release. Those textures wait in nvmtl_ws_deferred for the holder that releases the surface last.
// The lock is its own, never the command-buffer class lock, and nothing that can wait for the accelerator runs under it:
// a page-off waiting for a mark holds the accelerator lock, and the release it waits for must always get through.
static NSCountedSet *nvmtl_ws_pending_holds;
static NSMutableDictionary<NSNumber *, NSMutableArray<NVMTLDeferredPublication *> *> *nvmtl_ws_deferred;
/* Coalesced Selector 1 pending-rect tracking per active WindowServer surface hold epoch (NV-2 / r70 G1).
 * Protected by nvmtl_ws_cond(); slots beyond 32 fail safe to issuing Selector 1 unconditionally.
 * Confirmed state (valid/sentBands/isFull) is published ONLY after Selector 1 returns 0 and gen matches. */
#define NVMTL_WS_SENT_SLOTS 32u
static uint32_t g_ws_sent_gen = 0u;
static struct {
    uint32_t sid;
    nvmtl_ws_sent_dirty sent;
} nvmtl_ws_sent_table[NVMTL_WS_SENT_SLOTS];
static nvmtl_ws_sent_dirty *nvmtl_ws_sent_slot_find(uint32_t sid) {
    if (!sid) return NULL;
    for (uint32_t i = 0u; i < NVMTL_WS_SENT_SLOTS; i++) {
        if (nvmtl_ws_sent_table[i].sid == sid) return &nvmtl_ws_sent_table[i].sent;
    }
    return NULL;
}
static nvmtl_ws_sent_dirty *nvmtl_ws_sent_slot_get(uint32_t sid) {
    if (!sid) return NULL;
    uint32_t emptyIdx = NVMTL_WS_SENT_SLOTS;
    for (uint32_t i = 0u; i < NVMTL_WS_SENT_SLOTS; i++) {
        if (nvmtl_ws_sent_table[i].sid == sid) return &nvmtl_ws_sent_table[i].sent;
        if (nvmtl_ws_sent_table[i].sid == 0u && emptyIdx == NVMTL_WS_SENT_SLOTS) emptyIdx = i;
    }
    if (emptyIdx < NVMTL_WS_SENT_SLOTS) {
        nvmtl_ws_sent_table[emptyIdx].sid = sid;
        memset(&nvmtl_ws_sent_table[emptyIdx].sent, 0, sizeof(nvmtl_ws_sent_table[emptyIdx].sent));
        nvmtl_ws_sent_table[emptyIdx].sent.gen = ++g_ws_sent_gen;
        return &nvmtl_ws_sent_table[emptyIdx].sent;
    }
    return NULL;
}
static void nvmtl_ws_sent_slot_clear(uint32_t sid) {
    if (!sid) return;
    for (uint32_t i = 0u; i < NVMTL_WS_SENT_SLOTS; i++) {
        if (nvmtl_ws_sent_table[i].sid == sid) {
            if (nvmtl_ws_sent_table[i].sent.inFlight == 0u) {
                nvmtl_ws_sent_table[i].sid = 0u;
                memset(&nvmtl_ws_sent_table[i].sent, 0, sizeof(nvmtl_ws_sent_table[i].sent));
            } else {
                const uint32_t infl = nvmtl_ws_sent_table[i].sent.inFlight;
                memset(&nvmtl_ws_sent_table[i].sent, 0, sizeof(nvmtl_ws_sent_table[i].sent));
                nvmtl_ws_sent_table[i].sent.inFlight = infl;
                nvmtl_ws_sent_table[i].sent.gen = ++g_ws_sent_gen;
            }
            return;
        }
    }
}
static void nvmtl_ws_sent_slot_recycle_if_idle(uint32_t sid) {
    if (!sid) return;
    for (uint32_t i = 0u; i < NVMTL_WS_SENT_SLOTS; i++) {
        if (nvmtl_ws_sent_table[i].sid == sid && nvmtl_ws_sent_table[i].sent.inFlight == 0u) {
            nvmtl_ws_sent_table[i].sid = 0u;
            memset(&nvmtl_ws_sent_table[i].sent, 0, sizeof(nvmtl_ws_sent_table[i].sent));
            return;
        }
    }
}
static NSCondition *nvmtl_ws_cond(void) {
    static NSCondition *cond; static dispatch_once_t once;
    dispatch_once(&once, ^{ cond = [NSCondition new]; });
    return cond;
}
static void nvmtl_ws_defer(NVMTLCommandBuffer *owner, NVMTLTexture *t, BOOL dirtied, uint32_t sid) {
    NSCondition *c = nvmtl_ws_cond();
    [c lock];
    if (!nvmtl_ws_deferred) nvmtl_ws_deferred = [NSMutableDictionary new];
    NSMutableArray *waiting = nvmtl_ws_deferred[@(sid)];
    if (!waiting) nvmtl_ws_deferred[@(sid)] = waiting = [NSMutableArray new];
    // a texture written again keeps only its latest place in the order: published at its earlier place, a private
    // copy written between the two would be copied out after it and leave the older pixels current
    for (NSUInteger i = 0; i < waiting.count; i++) if (((NVMTLDeferredPublication *)waiting[i])->texture == t) { [waiting removeObjectAtIndex:i]; break; }
    NVMTLDeferredPublication *d = [NVMTLDeferredPublication new];
    d->texture = t; d->dirtied = dirtied; d->owner = owner;
    [waiting addObject:d];
    [c unlock];
}
// One holder lets go of a surface. The last one releases the kernel mark and moves the textures waiting for it to settled.
static void nvmtl_ws_release(NVMTLSurfaceHolds *holds, uint32_t sid, NSMutableArray *settled) {
    NSNumber *n = @(sid);
    NSCondition *c = nvmtl_ws_cond();
    [c lock];
    if (![holds->ids containsObject:n]) { [c unlock]; return; }
    [holds->ids removeObject:n];
    [nvmtl_ws_pending_holds removeObject:n];
    if ([nvmtl_ws_pending_holds countForObject:n]) { [c unlock]; return; }
    nvmtl_ws_sent_slot_clear(sid);
    nvmtl_ws_mark(sid, NO);
    NSArray *waiting = nvmtl_ws_deferred[n];
    if (waiting) { [settled addObjectsFromArray:waiting]; [nvmtl_ws_deferred removeObjectForKey:n]; }
    [c broadcast];
    [c unlock];
}
// Publishes what was waiting, after the marks are released. Returns NO when one of cb's own textures could not be
// published (its command buffer fails, as before); another command buffer's has already completed, so that is logged.
static BOOL nvmtl_ws_publish_settled(NSArray *settled, NVMTLCommandBuffer *cb) {
    BOOL ok = YES;
    for (NVMTLDeferredPublication *d in settled) {
        if (d->dirtied ? [d->texture nvmtlSurfaceOutDirtied:YES] : [d->texture nvmtlSurfaceOut]) continue;
        if (cb && d->owner == cb) ok = NO;
        else nvlog("WindowServer surface %u: publication after its last write refused", (unsigned)IOSurfaceGetID(d->texture->_surf));
    }
    return ok;
}
// Commit, OUTSIDE the command-buffer class lock and before the pending-write records are stamped: the surfaces this
// command buffer writes are marked pending in the kernel before commit returns, so WindowServer's swap that follows finds
// the marks; with the early ordering their shared VRAM is first marked newest.
// A normal IOSurfaceLock waits for GPU work still in flight on the surface (only kIOSurfaceLockAvoidSync skips that),
// and WindowServer relies on it: a window capture locks the surface it is still drawing (SkyLight's
// do_finish_and_clear_capture_state). The VRAM copy was marked newest only after the GPU finished, so a lock that came
// first found the system copy current and read zeros (black screenshots, blank Dock thumbnails, black lock screen).
// Marked here, the lock pages the surface off, and the page-off waits for the pending mark to clear.
// The VRAM mark takes the accelerator lock, which a page-off waiting for a pending surface holds until the completion
// thread releases that surface. So it runs outside the class lock (the completion thread takes that one between command
// buffers), and before this command buffer's own pending marks: with those in first, a page-off of a surface this
// command buffer writes would wait for it, and it cannot complete while its commit waits here. Either way only the
// kernel's 100 ms bound would end the wait, and the page-off would then copy unfinished pixels.
// The VRAM mark moves the IOSurface seed, so the pending-write records are stamped after it
// (nvmtl_surface_register_writes): a record stamped before the move matched nothing, every frame's read of the surface
// still in flight took the CPU path (page-off, wait, 8 MB upload) on the compositor's thread, and a 144 Hz desktop ran
// at 90 frames a second.
static BOOL nvmtl_is_windowserver(void) {
    static _Atomic int ws = -1;
    int v = atomic_load_explicit(&ws, memory_order_relaxed);
    if (v < 0) {
        v = (getprogname() && !strcmp(getprogname(), "WindowServer")) ? 1 : 0;
        atomic_store_explicit(&ws, v, memory_order_relaxed);
    }
    return v == 1;
}
static uint64_t nvmtl_evfold_promised(id event);
// Must be called with nvmtl_cb_lock() held so part->waitFolded and nvmtl_evfold_promised are atomic (P0-04).
static BOOL nvmtl_folded_waits_open(NVMTLCommandQueue *q);
static BOOL nvmtl_part_has_unmet_wait_locked(NVMTLSubmissionPart *part) {
    if (part && part->icbRun) return nvmtl_folded_waits_open(part->icbRun->_queue);
    if (!part || !part->waitEvent || part->waitFolded) return NO;
    const uint64_t have = [part->waitEvent respondsToSelector:@selector(signaledValue)]
        ? ((uint64_t(*)(id,SEL))objc_msgSend)(part->waitEvent, @selector(signaledValue)) : 0;
    if (have >= part->value) return NO;
    return nvmtl_evfold_promised(part->waitEvent) < part->value;
}
static BOOL nvmtl_part_has_unmet_wait(NVMTLSubmissionPart *part) {
    if (!part || !part->waitEvent) return NO;
    nvmtl_cb_lock();
    const BOOL unmet = nvmtl_part_has_unmet_wait_locked(part);
    nvmtl_cb_unlock();
    return unmet;
}
static BOOL nvmtl_foreign_sid_contains(const uint32_t *buf, uint32_t count, uint32_t sid) {
    for (uint32_t i = 0u; i < count; i++) {
        if (buf[i] == sid) return YES;
    }
    return NO;
}
static BOOL nvmtl_foreign_mark_pending(NVMTLCommandBuffer *cb) {
    if (!cb || cb->_recordingUnavailable || nvmtl_is_windowserver() || nvmtl_vk_vendor() != 0x8086) return YES;
    uint32_t sids[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t n = 0;
    BOOL hitDeferredBoundary = NO;
    BOOL deferredHasOutputs = NO;
    BOOL overflow = NO;
    nvmtl_cb_lock();
    for (NVMTLSubmissionPart *part in cb->_parts) {
        if (![part isKindOfClass:[NVMTLSubmissionPart class]]) continue;
        /* Stop marking outputs at any unmet wait OR any part that samples foreign inputs (P0-03):
         * deferring output marking to submit-time guarantees input waits ALWAYS precede
         * output acquisition, eliminating cross-process A(out X, in Y)/B(out Y, in X) AB-BA cycles. */
        if (!hitDeferredBoundary && (nvmtl_part_has_unmet_wait_locked(part) || part->nSampledForeign > 0)) {
            hitDeferredBoundary = YES;
        }
        for (NVMTLTexture *t in part->surfaces) {
            if (!t->_surf) continue;
            if (hitDeferredBoundary) { deferredHasOutputs = YES; break; }
            const uint32_t sid = t->_surfSid ? t->_surfSid : (t->_surfSid = (uint32_t)IOSurfaceGetID(t->_surf));
            if (sid && !nvmtl_foreign_sid_append(sids, &n, NVMTL_FOREIGN_BUF_SIDS, sid) &&
                !nvmtl_foreign_sid_contains(sids, n, sid)) {
                overflow = YES;
            }
        }
        if (deferredHasOutputs) break;
    }
    if (!deferredHasOutputs) {
        for (NVMTLTexture *t in cb->_surfDirty) {
            if (!t->_surf) continue;
            if (hitDeferredBoundary) { deferredHasOutputs = YES; break; }
            const uint32_t sid = t->_surfSid ? t->_surfSid : (t->_surfSid = (uint32_t)IOSurfaceGetID(t->_surf));
            if (sid && !nvmtl_foreign_sid_append(sids, &n, NVMTL_FOREIGN_BUF_SIDS, sid) &&
                !nvmtl_foreign_sid_contains(sids, n, sid)) {
                overflow = YES;
            }
        }
    }
    nvmtl_cb_unlock();
    n = nvmtl_foreign_sids_dedup_sort(sids, n);
    if (!n) {
        const BOOL allMarked = (!deferredHasOutputs && !overflow);
        if (allMarked) cb->_allPartsForeignMarked = YES;
        return allMarked;
    }
    if (n > NVMTL_FOREIGN_MAX_SIDS) {
        /* Pre-wait across all chunks before acquiring chunk 0; abort if pre-wait fails (P1-02). */
        const int preRc = nvmtl_vk_foreign_surf_wait(sids, n);
        if (preRc != NVMTL_FOREIGN_STATUS_OK) return NO;
    }
    uint32_t leaked[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nLeaked = 0u;
    const int rc = nvmtl_vk_foreign_surf_wait_and_mark(sids, n, leaked, &nLeaked);
    if (rc == NVMTL_FOREIGN_STATUS_OK) {
        uint32_t extra[NVMTL_FOREIGN_BUF_SIDS];
        uint32_t nExtra = 0;
        os_unfair_lock_lock(&cb->_foreignLock);
        uint32_t curN = cb->_nForeignMarked;
        for (uint32_t k = 0; k < n; k++) {
            if (!nvmtl_foreign_sid_append(cb->_foreignMarked, &curN, NVMTL_FOREIGN_BUF_SIDS, sids[k]) &&
                !nvmtl_foreign_sid_contains(cb->_foreignMarked, curN, sids[k]))
                extra[nExtra++] = sids[k];
        }
        __atomic_store_n(&cb->_nForeignMarked, curN, __ATOMIC_RELEASE);
        os_unfair_lock_unlock(&cb->_foreignLock);
        if (nExtra > 0) (void)nvmtl_vk_foreign_surf_mark(extra, nExtra, 0);
        const BOOL allMarked = (!deferredHasOutputs && !overflow && nExtra == 0u);
        if (allMarked) cb->_allPartsForeignMarked = YES;
        return allMarked;
    }
    if (nLeaked > 0u) {
        /* Retain any SIDs whose rollback failed so completion/dealloc cleans them up (P1-C). */
        os_unfair_lock_lock(&cb->_foreignLock);
        uint32_t curN = cb->_nForeignMarked;
        for (uint32_t k = 0; k < nLeaked; k++)
            (void)nvmtl_foreign_sid_append(cb->_foreignMarked, &curN, NVMTL_FOREIGN_BUF_SIDS, leaked[k]);
        __atomic_store_n(&cb->_nForeignMarked, curN, __ATOMIC_RELEASE);
        os_unfair_lock_unlock(&cb->_foreignLock);
    }
    return NO;
}
// The kernel makes CPU locks of a surface wait for the jobs that use it. It hears of a job at the commit, or right before the GPU
// gets it if the program still holds the buffer back (nvmtl_lock_jobs_at_commit). Core Graphics keeps its own wait (_cgWait) either way. Not in here: the
// work of WindowServer, and layer drawables, which no program locks. The reads are those of the whole command buffer.
static void nvmtl_lock_job_start(NVMTLCommandBuffer *cb, NVMTLSubmissionPart *part) {
    if (part->lockJob || !nvmtl_surface_jobs()) return;
    const NSUInteger count = part->surfaces.count + part->y422Outputs.count + (cb->_surfUse ? cb->_surfUse->_surfs.count : 0);
    if (!count) return;
    // A job can span more surfaces than the separate foreign-mark table.
    uint32_t localSids[NVMTL_FOREIGN_BUF_SIDS], localSeeds[NVMTL_FOREIGN_BUF_SIDS], n = 0;
    __unsafe_unretained NVMTLTexture *localOwn[NVMTL_FOREIGN_BUF_SIDS];
    const uint32_t cap = (uint32_t)MIN(count, UINT32_MAX);
    void *storage = cap > NVMTL_FOREIGN_BUF_SIDS ? malloc(cap * (sizeof(*localOwn) + 2 * sizeof(uint32_t))) : NULL;
    __unsafe_unretained NVMTLTexture **own = storage ? (__unsafe_unretained NVMTLTexture **)storage : localOwn;
    uint32_t *before = storage ? (uint32_t *)(void *)(own + cap) : localSeeds;
    uint32_t *sids = storage ? before + cap : localSids;
    const uint32_t limit = storage ? cap : NVMTL_FOREIGN_BUF_SIDS;
    for (NVMTLTexture *t in part->surfaces) {
        NVMTLTexture *r = t->_parent ? t->_parent : t;
        if (!r->_surf || r->_isDrawable || !nvmtl_foreign_sid_append(sids, &n, limit, (uint32_t)IOSurfaceGetID(r->_surf))) continue;
        own[n - 1] = r;
        before[n - 1] = IOSurfaceGetSeed(r->_surf);
    }
    for (NVMTLTexture *t in part->y422Outputs) {
        if (!t->_y422Surf || !nvmtl_foreign_sid_append(sids, &n, limit, (uint32_t)IOSurfaceGetID(t->_y422Surf))) continue;
        own[n - 1] = t;
        before[n - 1] = IOSurfaceGetSeed(t->_y422Surf);
    }
    const uint32_t written = n;
    if (cb->_surfUse) for (id s in cb->_surfUse->_surfs)
        nvmtl_foreign_sid_append(sids, &n, limit, (uint32_t)IOSurfaceGetID((__bridge IOSurfaceRef)s));
    if (n) part->lockJob = nvmtl_vk_surface_job_start(sids, n, written);
    // The start gave each written surface a new seed. That is our own write, no reason to copy the surface in again.
    if (part->lockJob) for (uint32_t k = 0; k < written; k++) @synchronized (own[k]->_y422Surf ? own[k] : nvmtl_surface_sync(own[k])) {
        NVMTLTexture *r = own[k];
        if (r->_y422Surf) { if (r->_y422Seed == before[k] && IOSurfaceGetSeed(r->_y422Surf) == before[k] + 1u) r->_y422Seed = before[k] + 1u; continue; }
        if (IOSurfaceGetSeed(r->_surf) != before[k] + 1u) continue;
        if (r->_surfSeed != before[k]) continue;
        r->_surfSeed = before[k] + 1u;
        uint64_t tag = 1ull << 32 | before[k];
        atomic_compare_exchange_strong(&r->_selfWriteTag, &tag, 1ull << 32 | (before[k] + 1u));
    }
    if (storage) free(storage);
}
// A program that commits and then locks a surface expects what the GPU made of it, so the kernel hears of the jobs before the commit
// returns. Not while something that only the program can do stands before this buffer - an open event, or a buffer that was enqueued
// and not committed: a lock that waited for that could wait for its own thread.
static void nvmtl_lock_jobs_at_commit(NVMTLCommandBuffer *cb, BOOL runs) {   // runs: no error in it. With one it still frees those behind it
    if (!nvmtl_surface_jobs()) return;
    // The buffers that were enqueued behind this one and committed before it are free now as well. Nothing submits them before this one is pending.
    NSMutableArray<NSArray *> *ready = [NSMutableArray new];
    BOOL behind = NO;
    nvmtl_cb_lock();
    for (NVMTLQueueReservation *r in cb->_queue->_reservations) {
        NVMTLCommandBuffer *b = r->buffer;
        if (!b) continue;
        BOOL held = !b->_committed;
        for (NSUInteger i = b->_nextPart; i < b->_parts.count && !held; i++) held = nvmtl_part_has_unmet_wait_locked(b->_parts[i]);   // the finished ones are gone
        if (held) break;
        if (b == cb ? runs : behind && !b->_cbError && !b->_recordingUnavailable) for (NVMTLSubmissionPart *part in b->_parts) if (part->commands.cb && !part->jobAsked) { part->jobAsked = YES; [ready addObject:@[b, part]]; }
        behind |= b == cb;
    }
    nvmtl_cb_unlock();
    for (NSArray *e in ready) nvmtl_lock_job_start(e[0], e[1]);
}
// The images that the GPU writes now and that are copies of a surface. Two textures of one plane are two such images: what the GPU writes into one of
// them, the other can only take in after the copy out. So a part that uses the other one waits for that.
static NSMutableArray<NVMTLTexture *> *nvmtl_images_live;
static os_unfair_lock nvmtl_images_live_lock = OS_UNFAIR_LOCK_INIT;   // nothing else is locked under it
static uint64_t nvmtl_surface_plane(NVMTLTexture *t) {
    return (uint64_t)IOSurfaceGetID(t->_y422Surf ?: t->_surf) << 8 | ((t->_y422Surf ? t->_y422Plane : t->_plane) & 0xff);
}
static BOOL nvmtl_images_apart(NVMTLTexture *written, NVMTLCommandBuffer *cb, NVMTLSubmissionPart *part) {
    for (int i = 0; i < 3; i++) for (NVMTLTexture *t in i == 0 ? (id)cb->_surfCopied : i == 1 ? (id)part->surfaces : (id)part->y422Outputs) {
        NVMTLTexture *r = t->_parent ? t->_parent : t;
        if (r != written && nvmtl_surface_copied(r) && nvmtl_surface_plane(r) == nvmtl_surface_plane(written)) return YES;
    }
    return NO;
}
static BOOL nvmtl_images_busy(NVMTLCommandBuffer *cb, NVMTLSubmissionPart *part) {
    BOOL busy = NO;
    os_unfair_lock_lock(&nvmtl_images_live_lock);
    for (NVMTLTexture *w in nvmtl_images_live) if ((busy = nvmtl_images_apart(w, cb, part))) break;
    os_unfair_lock_unlock(&nvmtl_images_live_lock);
    return busy;
}
// before is not submitted yet either: both in one batch would be too early for cb.
static BOOL nvmtl_images_behind(NVMTLSubmissionPart *before, NVMTLCommandBuffer *cb, NVMTLSubmissionPart *part) {
    if (!cb->_surfDeferred && !nvmtl_surface_jobs()) return NO;
    for (int i = 0; i < 2; i++) for (NVMTLTexture *t in i ? (id)before->y422Outputs : (id)before->surfaces) {
        NVMTLTexture *w = t->_parent ? t->_parent : t;
        if (nvmtl_surface_copied(w) && nvmtl_images_apart(w, cb, part)) return YES;
    }
    return NO;
}
// Right before the GPU gets a part, in the order of the submissions. The kernel has heard of its job, so no CPU write can come in between any more: an image
// that is a copy of a surface takes the pages in now if they are newer. While the GPU writes such an image, nothing is newer than the image, whatever the seed
// says: other jobs move it too, and that of a surface that the kernel cannot mark moves late.
// 0, or the result of a submission that failed: with old pixels in an image, its copy out would put them over those of the CPU.
static int nvmtl_images_submitting(NVMTLCommandBuffer *cb, NVMTLSubmissionPart *part) {
    if (part->imagesLive || !(cb->_surfDeferred || nvmtl_surface_jobs())) return 0;
    for (NVMTLTexture *t in cb->_surfCopied) if (![t nvmtlSurfaceRefresh]) { nvlog("surface copy: the image was not filled, its command buffer fails"); return -1; }
    for (int i = 0; i < 2; i++) for (NVMTLTexture *t in i ? part->y422Outputs : part->surfaces) {
        NVMTLTexture *r = t->_parent ? t->_parent : t;
        if (!nvmtl_surface_copied(r)) continue;
        @synchronized (r->_y422Surf ? r : nvmtl_surface_sync(r)) {
            atomic_fetch_add(&r->_gpuWrites, 1);
            if (r->_y422Surf) r->_y422Synced = NO; else r->_surfSynced = NO;   // until it is copied out: a write that fails leaves nothing of worth
        }
        if (!part->imagesLive) part->imagesLive = [NSMutableArray new];
        [part->imagesLive addObject:r];
    }
    os_unfair_lock_lock(&nvmtl_images_live_lock);
    if (!nvmtl_images_live) nvmtl_images_live = [NSMutableArray new];
    [nvmtl_images_live addObjectsFromArray:part->imagesLive];
    os_unfair_lock_unlock(&nvmtl_images_live_lock);
    return 0;
}
// After everything the CPU copies for this part. A part that never finishes ends its job too, with its last reference.
static void nvmtl_lock_job_end(NVMTLSubmissionPart *part) {
    if (part->imagesLive) {   // before CPU locks go on
        os_unfair_lock_lock(&nvmtl_images_live_lock);
        for (NVMTLTexture *t in part->imagesLive) {
            atomic_fetch_sub(&t->_gpuWrites, 1);
            const NSUInteger i = [nvmtl_images_live indexOfObjectIdenticalTo:t];   // once per part that writes it
            if (i != NSNotFound) [nvmtl_images_live removeObjectAtIndex:i];
        }
        os_unfair_lock_unlock(&nvmtl_images_live_lock);
        part->imagesLive = nil;   // not under the lock: it may be the last reference to an image
    }
    if (part->lockJob) (void)nvmtl_vk_surface_job_end(part->lockJob, NULL, 0, NULL);
    part->lockJob = 0;
}
static BOOL nvmtl_foreign_mark_part_if_needed(NVMTLCommandBuffer *cb, NVMTLSubmissionPart *part) {
    if (!cb || cb->_recordingUnavailable || nvmtl_is_windowserver() || nvmtl_vk_vendor() != 0x8086 || !part || !part->surfaces.count) return YES;
    uint32_t cand[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nCand = 0;
    BOOL overflow = NO;
    for (NVMTLTexture *t in part->surfaces) {
        if (!t->_surf) continue;
        const uint32_t sid = t->_surfSid ? t->_surfSid : (t->_surfSid = (uint32_t)IOSurfaceGetID(t->_surf));
        if (sid && !nvmtl_foreign_sid_append(cand, &nCand, NVMTL_FOREIGN_BUF_SIDS, sid) &&
            !nvmtl_foreign_sid_contains(cand, nCand, sid)) {
            overflow = YES;
        }
    }
    if (!nCand) return !overflow;
    uint32_t need[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nNeed = 0;
    os_unfair_lock_lock(&cb->_foreignLock);
    if (cb->_executionDone) {
        os_unfair_lock_unlock(&cb->_foreignLock);
        return YES;
    }
    const uint32_t curN0 = cb->_nForeignMarked;
    const uint32_t capLeft = (curN0 < NVMTL_FOREIGN_BUF_SIDS) ? (NVMTL_FOREIGN_BUF_SIDS - curN0) : 0u;
    for (uint32_t i = 0; i < nCand; i++) {
        const uint32_t sid = cand[i];
        BOOL already = NO;
        for (uint32_t j = 0; j < curN0; j++) {
            if (cb->_foreignMarked[j] == sid) { already = YES; break; }
        }
        if (!already) {
            if (nNeed < capLeft) need[nNeed++] = sid;
            else overflow = YES; /* 256-entry capacity exhausted (P1-3): force _deferPresent. */
        }
    }
    os_unfair_lock_unlock(&cb->_foreignLock);
    nNeed = nvmtl_foreign_sids_dedup_sort(need, nNeed);
    if (!nNeed) return !overflow;
    if (nNeed > NVMTL_FOREIGN_MAX_SIDS) {
        int preRc = nvmtl_vk_foreign_surf_wait(need, nNeed);
        if (preRc == NVMTL_FOREIGN_STATUS_TIMEOUT) preRc = nvmtl_vk_foreign_surf_wait(need, nNeed);
        if (preRc != NVMTL_FOREIGN_STATUS_OK) {
            static unsigned nPreFail;
            if (nPreFail++ < 8u) nvlog("foreign-surf: multi-chunk output pre-wait failed (rc=%d)", preRc);
            return NO;
        }
    }
    uint32_t leaked[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nLeaked = 0u;
    int rc = nvmtl_vk_foreign_surf_wait_and_mark(need, nNeed, leaked, &nLeaked);
    if (rc == NVMTL_FOREIGN_STATUS_TIMEOUT && nLeaked == 0u) {
        rc = nvmtl_vk_foreign_surf_wait_and_mark(need, nNeed, leaked, &nLeaked);
    }
    if (rc != NVMTL_FOREIGN_STATUS_OK) {
        if (nLeaked > 0u) {
            os_unfair_lock_lock(&cb->_foreignLock);
            if (cb->_executionDone) {
                os_unfair_lock_unlock(&cb->_foreignLock);
                (void)nvmtl_vk_foreign_surf_mark(leaked, nLeaked, 0);
            } else {
                uint32_t curN = cb->_nForeignMarked;
                for (uint32_t k = 0; k < nLeaked; k++)
                    (void)nvmtl_foreign_sid_append(cb->_foreignMarked, &curN, NVMTL_FOREIGN_BUF_SIDS, leaked[k]);
                __atomic_store_n(&cb->_nForeignMarked, curN, __ATOMIC_RELEASE);
                os_unfair_lock_unlock(&cb->_foreignLock);
            }
        }
        static unsigned nOutFail;
        if (nOutFail++ < 8u) nvlog("foreign-surf: submit-time output mark failed (rc=%d, leaked=%u)", rc, nLeaked);
        return NO;
    }
    uint32_t extra[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nExtra = 0;
    os_unfair_lock_lock(&cb->_foreignLock);
    if (cb->_executionDone) {
        os_unfair_lock_unlock(&cb->_foreignLock);
        (void)nvmtl_vk_foreign_surf_mark(need, nNeed, 0);
        return YES;
    }
    uint32_t curN = cb->_nForeignMarked;
    for (uint32_t k = 0; k < nNeed; k++) {
        if (!nvmtl_foreign_sid_append(cb->_foreignMarked, &curN, NVMTL_FOREIGN_BUF_SIDS, need[k]) &&
            !nvmtl_foreign_sid_contains(cb->_foreignMarked, curN, need[k]))
            extra[nExtra++] = need[k];
    }
    __atomic_store_n(&cb->_nForeignMarked, curN, __ATOMIC_RELEASE);
    os_unfair_lock_unlock(&cb->_foreignLock);
    if (nExtra > 0) (void)nvmtl_vk_foreign_surf_mark(extra, nExtra, 0);
    return (!overflow && nExtra == 0u);
}
static void nvmtl_foreign_part_release_after_out(NVMTLCommandBuffer *cb, NSUInteger index) {
    if (!cb || __atomic_load_n(&cb->_nForeignMarked, __ATOMIC_ACQUIRE) == 0u) return;
    uint32_t toRelease[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t nRel = 0u;
    /* Lock order: nvmtl_cb_lock() -> cb->_foreignLock (P0-04).
     * Atomically inspects later parts' waitFolded/submitting/inflight state and removes
     * releasable SIDs from _foreignMarked so submit-ahead can never fold a wait and reuse
     * a hold that is simultaneously being released underneath it. */
    nvmtl_cb_lock();
    if (index < cb->_parts.count) {
        NVMTLSubmissionPart *part = cb->_parts[index];
        if ([part isKindOfClass:[NVMTLSubmissionPart class]] && part->surfaces.count) {
            uint32_t cand[NVMTL_FOREIGN_BUF_SIDS];
            uint32_t nCand = 0u;
            for (NVMTLTexture *t in part->surfaces) {
                if (!t->_surf) continue;
                const uint32_t sid = (uint32_t)IOSurfaceGetID(t->_surf);
                if (!sid) continue;
                BOOL later = NO;
                for (NSUInteger i = index + 1; i < cb->_parts.count && !later; i++) {
                    NVMTLSubmissionPart *next = cb->_parts[i];
                    if (![next isKindOfClass:[NVMTLSubmissionPart class]]) continue;
                    /* Gate hold retention on foreignInputsReady (P1-A): while next is still waiting
                     * on its foreign inputs (submitting==1, foreignInputsReady==0), release our prior
                     * output hold so we never hold output X while next waits on input Y. */
                    const BOOL inputsDone = (next->nSampledForeign == 0) ||
                        (atomic_load_explicit(&next->foreignInputsReady, memory_order_acquire) != 0);
                    const BOOL nextActive = (next->inflight != NULL) ||
                        ((atomic_load_explicit(&next->submitting, memory_order_acquire) != 0) && inputsDone);
                    if (!nextActive && (nvmtl_part_has_unmet_wait_locked(next) || !inputsDone)) break;
                    for (NVMTLTexture *other in next->surfaces) {
                        if (other->_surf && (uint32_t)IOSurfaceGetID(other->_surf) == sid) { later = YES; break; }
                    }
                }
                if (!later) nvmtl_foreign_sid_append(cand, &nCand, NVMTL_FOREIGN_BUF_SIDS, sid);
            }
            if (nCand) {
                os_unfair_lock_lock(&cb->_foreignLock);
                uint32_t curN = cb->_nForeignMarked;
                nRel = nvmtl_foreign_take_ready_subset(cb->_foreignMarked, &curN, cand, nCand, toRelease, NVMTL_FOREIGN_BUF_SIDS);
                __atomic_store_n(&cb->_nForeignMarked, curN, __ATOMIC_RELEASE);
                os_unfair_lock_unlock(&cb->_foreignLock);
            }
        }
    }
    nvmtl_cb_unlock();
    if (nRel) {
        uint32_t failed[NVMTL_FOREIGN_BUF_SIDS];
        uint32_t nFail = 0u;
        if (nvmtl_vk_foreign_surf_release(toRelease, nRel, failed, &nFail) < 0 && nFail > 0u) {
            os_unfair_lock_lock(&cb->_foreignLock);
            uint32_t rN = cb->_nForeignMarked;
            for (uint32_t k = 0; k < nFail; k++)
                (void)nvmtl_foreign_sid_append(cb->_foreignMarked, &rN, NVMTL_FOREIGN_BUF_SIDS, failed[k]);
            __atomic_store_n(&cb->_nForeignMarked, rN, __ATOMIC_RELEASE);
            os_unfair_lock_unlock(&cb->_foreignLock);
        }
    }
}
static void nvmtl_foreign_mark_ready(NVMTLCommandBuffer *cb) {
    if (!cb || __atomic_load_n(&cb->_nForeignMarked, __ATOMIC_ACQUIRE) == 0u) return;
    uint32_t toRelease[NVMTL_FOREIGN_BUF_SIDS];
    uint32_t n = 0u;
    os_unfair_lock_lock(&cb->_foreignLock);
    n = cb->_nForeignMarked;
    if (n > NVMTL_FOREIGN_BUF_SIDS) n = NVMTL_FOREIGN_BUF_SIDS;
    if (n) memcpy(toRelease, cb->_foreignMarked, n * sizeof(uint32_t));
    __atomic_store_n(&cb->_nForeignMarked, 0u, __ATOMIC_RELEASE);
    os_unfair_lock_unlock(&cb->_foreignLock);
    if (n) {
        uint32_t failed[NVMTL_FOREIGN_BUF_SIDS];
        uint32_t nFail = 0u;
        if (nvmtl_vk_foreign_surf_release(toRelease, n, failed, &nFail) < 0 && nFail > 0u) {
            os_unfair_lock_lock(&cb->_foreignLock);
            uint32_t rN = cb->_nForeignMarked;
            for (uint32_t k = 0; k < nFail; k++)
                (void)nvmtl_foreign_sid_append(cb->_foreignMarked, &rN, NVMTL_FOREIGN_BUF_SIDS, failed[k]);
            __atomic_store_n(&cb->_nForeignMarked, rN, __ATOMIC_RELEASE);
            os_unfair_lock_unlock(&cb->_foreignLock);
        }
    }
}
static BOOL nvmtl_ws_part_foreign_wait_and_acquire(NVMTLSubmissionPart *part) {
    if (!part || !part->nSampledForeign) return YES;
    uint32_t rawN = part->nSampledForeign;
    if (rawN > NVMTL_FOREIGN_BUF_SIDS) rawN = NVMTL_FOREIGN_BUF_SIDS;
    if (!nvmtl_is_windowserver() || nvmtl_vk_vendor() != 0x8086) {
        uint32_t sids[NVMTL_FOREIGN_BUF_SIDS];
        memcpy(sids, part->sampledForeign, rawN * sizeof(uint32_t));
        const uint32_t nSids = nvmtl_foreign_sids_dedup_sort(sids, rawN);
        if (!nSids) return YES;
        int wrc = nvmtl_vk_foreign_surf_wait(sids, nSids);
        if (wrc == NVMTL_FOREIGN_STATUS_TIMEOUT) wrc = nvmtl_vk_foreign_surf_wait(sids, nSids);
        return wrc == NVMTL_FOREIGN_STATUS_OK;
    }
    /* Select the frontmost <= 48 sampled tiles FIRST in original draw order, THEN sort canonically (P1-03). */
    uint32_t hcRaw = 0;
    const uint32_t *hpRaw = nvmtl_ws_foreign_hold_slice(part->sampledForeign, rawN, &hcRaw);
    if (!hpRaw || !hcRaw) {
        uint32_t sids[NVMTL_FOREIGN_BUF_SIDS];
        memcpy(sids, part->sampledForeign, rawN * sizeof(uint32_t));
        const uint32_t nSids = nvmtl_foreign_sids_dedup_sort(sids, rawN);
        if (!nSids) return YES;
        int wrc = nvmtl_vk_foreign_surf_wait(sids, nSids);
        if (wrc == NVMTL_FOREIGN_STATUS_TIMEOUT) wrc = nvmtl_vk_foreign_surf_wait(sids, nSids);
        return wrc == NVMTL_FOREIGN_STATUS_OK;
    }
    BOOL prefixOk = YES;
    if (rawN > hcRaw) {
        uint32_t preSids[NVMTL_FOREIGN_BUF_SIDS];
        const uint32_t preRaw = rawN - hcRaw;
        memcpy(preSids, part->sampledForeign, preRaw * sizeof(uint32_t));
        const uint32_t nPre = nvmtl_foreign_sids_dedup_sort(preSids, preRaw);
        if (nPre && nvmtl_vk_foreign_surf_wait(preSids, nPre) != NVMTL_FOREIGN_STATUS_OK)
            prefixOk = NO;
    }
    uint32_t heldSorted[NVMTL_WS_FOREIGN_HOLD_MAX];
    const uint32_t copyN = hcRaw > NVMTL_WS_FOREIGN_HOLD_MAX ? NVMTL_WS_FOREIGN_HOLD_MAX : hcRaw;
    memcpy(heldSorted, hpRaw, copyN * sizeof(uint32_t));
    const uint32_t hc = nvmtl_foreign_sids_dedup_sort(heldSorted, copyN);
    if (!hc) return prefixOk;
    /* When hc > 28 (multi-chunk 29..48 SIDs, P2-02), pre-wait WAIT_READY across all chunks BEFORE
     * WAIT_AND_MARK; bounded retry on timeout and abort acquisition on persistent failure (P1-02 / P1-B). */
    if (hc > NVMTL_FOREIGN_MAX_SIDS) {
        int preRc = nvmtl_vk_foreign_surf_wait(heldSorted, hc);
        if (preRc == NVMTL_FOREIGN_STATUS_TIMEOUT) preRc = nvmtl_vk_foreign_surf_wait(heldSorted, hc);
        if (preRc != NVMTL_FOREIGN_STATUS_OK) {
            static unsigned nWsPreFail;
            if (nWsPreFail++ < 8u) nvlog("foreign-surf: WS multi-chunk pre-wait failed (rc=%d)", preRc);
            return NO;
        }
    }
    /* Single atomic READ_ONLY WAIT_AND_MARK (r73): concurrent WS readers never block each other,
     * non-OK NEVER records phantom wsForeignHeld, and any failed-rollback SIDs are retained for cleanup (P1-C). */
    int usedRO = 0;
    uint32_t leaked[NVMTL_WS_FOREIGN_HOLD_MAX];
    uint32_t nLeaked = 0u;
    int rc = nvmtl_vk_foreign_surf_wait_and_mark_ro(heldSorted, hc, &usedRO, leaked, &nLeaked);
    if (rc == NVMTL_FOREIGN_STATUS_TIMEOUT && nLeaked == 0u) {
        rc = nvmtl_vk_foreign_surf_wait_and_mark_ro(heldSorted, hc, &usedRO, leaked, &nLeaked);
    }
    if (rc == NVMTL_FOREIGN_STATUS_OK) {
        part->wsForeignHeldReadOnly = usedRO ? YES : NO;
        memcpy(part->wsForeignHeld, heldSorted, hc * sizeof(uint32_t));
        __atomic_store_n(&part->nWsForeignHeld, hc, __ATOMIC_RELEASE);
        return prefixOk;
    }
    if (nLeaked > 0u) {
        const uint32_t keep = nLeaked > NVMTL_WS_FOREIGN_HOLD_MAX ? NVMTL_WS_FOREIGN_HOLD_MAX : nLeaked;
        part->wsForeignHeldReadOnly = usedRO ? YES : NO;
        memcpy(part->wsForeignHeld, leaked, keep * sizeof(uint32_t));
        __atomic_store_n(&part->nWsForeignHeld, keep, __ATOMIC_RELEASE);
    }
    if (rc == NVMTL_FOREIGN_STATUS_CAP_REJECTED || (rc < 0 && nLeaked == 0u)) {
        /* Capacity rejected or transport fallback -> non-marking wait so we still order behind producers. */
        const int wrc = nvmtl_vk_foreign_surf_wait(heldSorted, hc);
        return prefixOk && (wrc == NVMTL_FOREIGN_STATUS_OK);
    }
    static unsigned nWsAcqFail;
    if (nWsAcqFail++ < 8u) nvlog("foreign-surf: WS wait_and_mark degraded (rc=%d, leaked=%u)", rc, nLeaked);
    return NO;
}
static int nvmtl_ws_companion_nat_size(NVMTLTexture *t, uint32_t *outW, uint32_t *outH);
static BOOL nvmtl_ws_mark_pending(NVMTLCommandBuffer *cb) {
    if (!nvmtl_ws_kernel_waits()) return YES;
    const uint64_t cbId = cb->_cbDirtyId;
    NSMutableSet *ids = nil;
    NSMutableDictionary<NSNumber *, NSNumber *> *packedBySid = nil;
    NSMutableDictionary<NSNumber *, NSNumber *> *bandsBySid = nil;
    NSMutableDictionary<NSNumber *, NSNumber *> *dimsBySid = nil;
    NSMutableSet *seenTextures = cb->_parts.count > 1 ? [NSMutableSet new] : nil;
    for (NVMTLSubmissionPart *part in cb->_parts) {
        if (![part isKindOfClass:[NVMTLSubmissionPart class]]) continue;
        for (NVMTLTexture *t in part->surfaces) if (t->_surf) {
            if (seenTextures) {
                if ([seenTextures containsObject:t]) continue;
                [seenTextures addObject:t];
            }
            const uint32_t sid = (uint32_t)IOSurfaceGetID(t->_surf);
            if (!sid) continue;
            NSNumber *key = @(sid);
            const BOOL seenBefore = ids && [ids containsObject:key];
            if (!ids) ids = [NSMutableSet new];
            [ids addObject:key];
            NVMTLTexture *r = t->_parent ? t->_parent : t;
            const nvmtl_cb_dirty_entry *e = nvmtl_cb_dirty_map_find(&cb->_dirtyMap, (__bridge const void *)r);
            const uint64_t pd = (cbId && e && e->wsOwner == cbId && !e->wsStickyFull) ? e->wsPacked : 0u;
            const uint64_t bm = (cbId && e && e->wsOwner == cbId && !e->wsStickyFull) ? e->wsBandMask : 0ULL;
            uint32_t mw = r->_i.w, mh = r->_i.h;
            nvmtl_ws_companion_nat_size(r, &mw, &mh);
            if (!seenBefore) {
                if (pd) {
                    if (!packedBySid) packedBySid = [NSMutableDictionary new];
                    packedBySid[key] = @(pd);
                }
                if (bm && bm != ~0ULL) {
                    if (!bandsBySid) bandsBySid = [NSMutableDictionary new];
                    bandsBySid[key] = @(bm);
                }
                if ((pd || (bm && bm != ~0ULL)) && mw && mh && mw <= 0xffffu && mh <= 0xffffu) {
                    if (!dimsBySid) dimsBySid = [NSMutableDictionary new];
                    dimsBySid[key] = @(((uint64_t)mw << 16) | (uint64_t)mh);
                }
            } else {
                if (packedBySid && packedBySid[key]) {
                    const uint64_t prev = packedBySid[key].unsignedLongLongValue;
                    if (!pd || !prev) {
                        [packedBySid removeObjectForKey:key];
                    } else {
                        uint32_t ax0 = 0, ay0 = 0, ax1 = 0, ay1 = 0;
                        uint32_t bx0 = 0, by0 = 0, bx1 = 0, by1 = 0;
                        uint32_t ux0 = 0, uy0 = 0, ux1 = 0, uy1 = 0;
                        if (nvmtl_unpack_dirty_rect(prev, &ax0, &ay0, &ax1, &ay1) &&
                            nvmtl_unpack_dirty_rect(pd, &bx0, &by0, &bx1, &by1) &&
                            nvmtl_align_partial_rect((int32_t)(ax0 < bx0 ? ax0 : bx0),
                                                     (int32_t)(ay0 < by0 ? ay0 : by0),
                                                     (int32_t)(ax1 > bx1 ? ax1 : bx1),
                                                     (int32_t)(ay1 > by1 ? ay1 : by1),
                                                     mw, mh, &ux0, &uy0, &ux1, &uy1)) {
                            const uint64_t merged = nvmtl_pack_dirty_rect(ux0, uy0, ux1, uy1);
                            if (merged) packedBySid[key] = @(merged);
                            else [packedBySid removeObjectForKey:key];
                        } else {
                            [packedBySid removeObjectForKey:key];
                        }
                    }
                }
                if (bandsBySid && bandsBySid[key]) {
                    const uint64_t prevB = bandsBySid[key].unsignedLongLongValue;
                    if (!bm || bm == ~0ULL || !prevB || prevB == ~0ULL) {
                        [bandsBySid removeObjectForKey:key];
                    } else {
                        uint64_t mergedB = prevB | bm;
                        if (mergedB == ~0ULL) [bandsBySid removeObjectForKey:key];
                        else bandsBySid[key] = @(mergedB);
                    }
                }
            }
        }
    }
    if (!ids) return YES;
    NVMTLSurfaceHolds *holds = [NVMTLSurfaceHolds new];
    holds->ids = ids;
    BOOL early = nvmtl_ws_surface_wait();
    holds->t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);   // <wsmark> commit time, for the diagnostics in mark_ready
    NSMutableSet *dirtied = nil;
    if (early && nvmtl_vk_vendor() == 0x10de) {
        // <nullmoth-3.0 #566> One kernel mark per surface plane per commit.
        dirtied = [NSMutableSet new];
        NSMutableDictionary<NSNumber *, NSNumber *> *marked = [NSMutableDictionary new];
        for (NVMTLSubmissionPart *part in cb->_parts) {
            if (![part isKindOfClass:[NVMTLSubmissionPart class]]) continue;
            for (NVMTLTexture *t in part->surfaces) {
                if (!t->_surf || !t->_vramOn) continue;
                const uint32_t sid = (uint32_t)IOSurfaceGetID(t->_surf), plane = (uint32_t)t->_plane;
                NSNumber *key = @(((uint64_t)sid << 8) | (plane & 0xffu)), *done = marked[key];
                if (!done) { done = @(nvmtl_vk_surface_dirty(sid, plane)); marked[key] = done; }
                if (!done.intValue) [dirtied addObject:t];
            }
        }
        holds->dirtied = dirtied;
    }
    // Only use deferred publication when there are actual NVK shared-VRAM surfaces (_vramOn).
    // On Intel ANV (!t->_vramOn), keeping early=NO guarantees nvmtlSurfaceOut finishes BEFORE nvmtl_ws_mark(sid, NO).
    holds->early = early && dirtied.count > 0;
    typedef struct { uint32_t sid; uint32_t gen; uint32_t sw; uint32_t sh; uint64_t sendPd; uint64_t sendBands; uint8_t hasSlot; } nvmtl_ws_mark_item;
    nvmtl_ws_mark_item stackMarks[16];
    const NSUInteger idCount = ids.count;
    nvmtl_ws_mark_item *marks = (idCount > 16u) ? (nvmtl_ws_mark_item *)malloc(idCount * sizeof(*marks)) : stackMarks;
    const NSUInteger markCap = marks ? (idCount > 16u ? idCount : 16u) : 16u;
    if (!marks) marks = stackMarks;
    NSUInteger nMarks = 0u;
    BOOL markOk = YES;
    NSCondition *c = nvmtl_ws_cond();
    [c lock];
    if (!nvmtl_ws_pending_holds) nvmtl_ws_pending_holds = [NSCountedSet new];
    for (NSNumber *n in ids) {
        const uint32_t sid = n.unsignedIntValue;
        const uint32_t prevCount = (uint32_t)[nvmtl_ws_pending_holds countForObject:n];
        [nvmtl_ws_pending_holds addObject:n];
        const uint64_t pd = packedBySid ? packedBySid[n].unsignedLongLongValue : 0u;
        const uint64_t bm = bandsBySid ? bandsBySid[n].unsignedLongLongValue : 0ULL;
        const uint64_t dim = dimsBySid ? dimsBySid[n].unsignedLongLongValue : 0u;
        const uint32_t sw = (uint32_t)((dim >> 16) & 0xffffu);
        const uint32_t sh = (uint32_t)(dim & 0xffffu);
        uint64_t sendPd = pd;
        uint64_t sendBands = bm;
        nvmtl_ws_sent_dirty *sent = nvmtl_ws_sent_slot_get(sid);
        if (nvmtl_ws_pending_plan_bands(prevCount, sent, pd, bm, sw, sh, &sendPd, &sendBands)) {
            if (nMarks < markCap) {
                uint32_t gen = 0u;
                uint8_t hasSlot = 0u;
                if (sent) {
                    sent->inFlight++;
                    gen = sent->gen;
                    hasSlot = 1u;
                }
                marks[nMarks++] = (nvmtl_ws_mark_item){ sid, gen, sw, sh, sendPd, sendBands, hasSlot };
            } else {
                markOk = NO;
                nvmtl_ws_sent_slot_clear(sid);
            }
        }
    }
    [c unlock];
    objc_setAssociatedObject(cb, nvmtl_ws_marks_key, holds, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    /* Issue Selector 1 OUTSIDE nvmtl_ws_cond() (r70): nvSurfGpuEscape -> xfScanoutHoldWait(A)
     * may sleep waiting for the live frontbuffer to flip surface B, whose completion thread
     * must acquire nvmtl_ws_cond() in nvmtl_ws_release(B) without AB-BA-CA deadlock.
     * Confirmed sent state is published ONLY after Selector 1 returns 0 (r70 G1). */
    for (NSUInteger i = 0u; i < nMarks; i++) {
        const uint32_t mr = nvmtl_vk_surface_gpu_mark_rect_bands(marks[i].sid, 1, marks[i].sendPd, marks[i].sendBands);
        if (mr != 0u) {
            markOk = NO;
            static unsigned nMarkFail;
            if (nMarkFail++ < 8u)
                nvlog("WindowServer marks: pending mark failed for surface %u (rc=%#x)", marks[i].sid, mr);
        }
        [c lock];
        nvmtl_ws_sent_dirty *slot = marks[i].hasSlot ? nvmtl_ws_sent_slot_find(marks[i].sid) : NULL;
        if (slot && slot->inFlight > 0u) slot->inFlight--;
        const NSUInteger liveHolds = [nvmtl_ws_pending_holds countForObject:@(marks[i].sid)];
        if (mr == 0u) {
            if (slot && liveHolds > 0u) {
                nvmtl_ws_pending_confirm_bands(slot, marks[i].gen, marks[i].sendPd, marks[i].sendBands, marks[i].sw, marks[i].sh);
            }
        } else {
            nvmtl_ws_sent_slot_clear(marks[i].sid);
        }
        if (liveHolds == 0u) nvmtl_ws_sent_slot_recycle_if_idle(marks[i].sid);
        [c unlock];
    }
    if (marks != stackMarks) free(marks);
    return markOk;
}
// The GPU has finished part index of cb. Without the early ordering, returns every texture of the part for nvmtlSurfaceOut
// and keeps the marks until the end of the command buffer (nvmtl_ws_mark_ready), as before. With it, returns nothing:
// this command buffer's mark on a surface is released after the last of its parts that writes the surface, and settled
// receives what the releases freed, to be published after them (a CPU lock waiting in the page-off for a mark holds the
// surface's lock, which publication takes). Released earlier, the swap or a capture would read the surface with a later
// part's write still in flight.
static NSArray *nvmtl_ws_part_landed(NVMTLCommandBuffer *cb, NSUInteger index, NSMutableArray *settled) {
    NVMTLSubmissionPart *part = cb->_parts[index];
    NVMTLSurfaceHolds *holds = objc_getAssociatedObject(cb, nvmtl_ws_marks_key);
    NSMutableArray *publish = [NSMutableArray new];
    if (!holds || !holds->early) { for (NVMTLTexture *t in part->surfaces) [publish addObject:t]; return publish; }
    NSMutableArray *last = [NSMutableArray new];
    for (NVMTLTexture *t in part->surfaces) {
        if (!t->_surf) { [publish addObject:t]; continue; }
        const uint32_t sid = (uint32_t)IOSurfaceGetID(t->_surf);
        // deferred before the release below, so the release that turns out to be the last one publishes it
        nvmtl_ws_defer(cb, t, [holds->dirtied containsObject:t], sid);
        BOOL later = NO;
        for (NSUInteger i = index + 1; i < cb->_parts.count && !later; i++) {
            NVMTLSubmissionPart *next = cb->_parts[i];
            if (![next isKindOfClass:[NVMTLSubmissionPart class]]) continue;
            for (NVMTLTexture *other in next->surfaces) if (other->_surf && (uint32_t)IOSurfaceGetID(other->_surf) == sid) { later = YES; break; }
        }
        if (!later) [last addObject:@(sid)];
    }
    for (NSNumber *n in last) nvmtl_ws_release(holds, n.unsignedIntValue, settled);
    return publish;
}
// On Intel ANV (!holds->early), release each surface's kernel hold as soon as its final writing part has
// finished nvmtlSurfaceOut, rather than keeping xeflip blocked across later non-scanout parts.
static void nvmtl_ws_part_release_after_out(NVMTLCommandBuffer *cb, NSUInteger index, NSMutableArray *settled) {
    NVMTLSurfaceHolds *holds = objc_getAssociatedObject(cb, nvmtl_ws_marks_key);
    if (!holds || holds->early || index >= cb->_parts.count) return;
    NVMTLSubmissionPart *part = cb->_parts[index];
    if (![part isKindOfClass:[NVMTLSubmissionPart class]]) return;
    NSMutableSet *last = nil;
    for (NVMTLTexture *t in part->surfaces) {
        if (!t->_surf) continue;
        const uint32_t sid = (uint32_t)IOSurfaceGetID(t->_surf);
        BOOL later = NO;
        for (NSUInteger i = index + 1; i < cb->_parts.count && !later; i++) {
            NVMTLSubmissionPart *next = cb->_parts[i];
            if (![next isKindOfClass:[NVMTLSubmissionPart class]]) continue;
            for (NVMTLTexture *other in next->surfaces)
                if (other->_surf && (uint32_t)IOSurfaceGetID(other->_surf) == sid) { later = YES; break; }
        }
        if (!later) {
            if (!last) last = [NSMutableSet new];
            [last addObject:@(sid)];
        }
    }
    for (NSNumber *n in last) nvmtl_ws_release(holds, n.unsignedIntValue, settled);
}
// <wsmark> 2026-11-03 14:55, Intel: 305 swaps timed out (100 ms) waiting for a ready mark and the Dock vanished. How long
// a composite takes from commit to its release here, and how many holds stay open: a late completion shows as slow
// releases, a leaked hold as a count that only grows. One summary line every 5 s, the first 16 slow ones in full.
static void nvmtl_ws_mark_diag(NVMTLSurfaceHolds *holds) {
#if NVMTL_RELEASE
    (void)holds;
#else
    static _Atomic uint64_t last, n, slow, worst;
    static _Atomic unsigned slowLogged;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), dt = holds->t0 && now > holds->t0 ? now - holds->t0 : 0;
    atomic_fetch_add(&n, 1);
    for (uint64_t w = atomic_load(&worst); dt > w && !atomic_compare_exchange_weak(&worst, &w, dt); ) ;
    if (dt > 50000000ull) {
        atomic_fetch_add(&slow, 1);
        if (atomic_fetch_add(&slowLogged, 1) < 16) {
            NSCondition *c = nvmtl_ws_cond();
            [c lock]; NSArray *ids = holds->ids.allObjects; [c unlock];
            nvlog("WindowServer marks: composite released %llu ms after its commit, surfaces %s", dt / 1000000ull,
                  [[ids componentsJoinedByString:@","] UTF8String] ?: "?");
        }
    }
    uint64_t l = atomic_load(&last);
    if (now - l < 5000000000ull || !atomic_compare_exchange_strong(&last, &l, now)) return;
    unsigned open = 0, distinct = 0, top = 0; uint32_t topId = 0;
    NSCondition *c = nvmtl_ws_cond();
    [c lock];
    for (NSNumber *k in nvmtl_ws_pending_holds) {
        const unsigned cnt = (unsigned)[nvmtl_ws_pending_holds countForObject:k];
        distinct++; open += cnt;
        if (cnt > top) { top = cnt; topId = k.unsignedIntValue; }
    }
    [c unlock];
    nvlog("WindowServer marks: %llu composites, %llu over 50 ms, worst %llu ms; open holds %u on %u surface(s), most %u on %#x",
          (unsigned long long)atomic_load(&n), (unsigned long long)atomic_load(&slow), (unsigned long long)(atomic_load(&worst) / 1000000ull),
          open, distinct, top, topId);
#endif
}
// <wsmark> Where a WindowServer composite's time goes (2026-11-03 15:44: ~34 ms each, the ~30 frames/s cap): commit ->
// the GPU starts (the plugin's own work and the queue ahead), the GPU's span over all parts (device timestamps on
// CLOCK_UPTIME_RAW), the GPU's end -> this completion. A summary every 5 s, the first 8 composites over 50 ms in full.
static void nvmtl_ws_frame_diag(NVMTLCommandBuffer *cb, double gs, double ge, NSUInteger parts, BOOL failed) {
#if NVMTL_RELEASE
    (void)cb; (void)gs; (void)ge; (void)parts; (void)failed;
#else
    static int ws = -1; if (ws < 0) ws = getprogname() && !strcmp(getprogname(), "WindowServer");
    if (!ws || failed || !cb->_wsCommitNs) return;
    static _Atomic uint64_t n, untimed, qSum, gSum, dSum, tSum, pSum, qMax, gMax, dMax, tMax, last;
    static _Atomic unsigned logged;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), c = cb->_wsCommitNs;
    const uint64_t total = now > c ? (now - c) / 1000 : 0;   // us
    atomic_fetch_add(&n, 1); atomic_fetch_add(&tSum, total); atomic_fetch_add(&pSum, parts);
    for (uint64_t m = atomic_load(&tMax); total > m && !atomic_compare_exchange_weak(&tMax, &m, total); ) ;
    uint64_t q = 0, g = 0, dn = 0;
    if (gs > 0 && ge >= gs) {
        const uint64_t a = (uint64_t)(gs * 1e9), b = (uint64_t)(ge * 1e9);
        q = a > c ? (a - c) / 1000 : 0; g = (b - a) / 1000; dn = now > b ? (now - b) / 1000 : 0;
        atomic_fetch_add(&qSum, q); atomic_fetch_add(&gSum, g); atomic_fetch_add(&dSum, dn);
        for (uint64_t m = atomic_load(&qMax); q > m && !atomic_compare_exchange_weak(&qMax, &m, q); ) ;
        for (uint64_t m = atomic_load(&gMax); g > m && !atomic_compare_exchange_weak(&gMax, &m, g); ) ;
        for (uint64_t m = atomic_load(&dMax); dn > m && !atomic_compare_exchange_weak(&dMax, &m, dn); ) ;
    } else atomic_fetch_add(&untimed, 1);
    if (total > 50000 && atomic_fetch_add(&logged, 1) < 8)
        nvlog("WindowServer frame: %llu ms = commit->GPU start %llu ms + GPU %llu ms + GPU end->done %llu ms, %lu part(s)%s",
              total / 1000, q / 1000, g / 1000, dn / 1000, (unsigned long)parts, gs > 0 ? "" : " (no GPU timing)");
    uint64_t l = atomic_load(&last);
    if (!l) { atomic_compare_exchange_strong(&last, &l, now); return; }
    if (now - l < 5000000000ull || !atomic_compare_exchange_strong(&last, &l, now)) return;
    const uint64_t k = atomic_exchange(&n, 0), u = atomic_exchange(&untimed, 0), t = k > u ? k - u : 0;
    const uint64_t ts = atomic_exchange(&tSum, 0), qs = atomic_exchange(&qSum, 0), gsu = atomic_exchange(&gSum, 0),
                   ds = atomic_exchange(&dSum, 0), ps = atomic_exchange(&pSum, 0);
    const uint64_t tm = atomic_exchange(&tMax, 0), qm = atomic_exchange(&qMax, 0), gm = atomic_exchange(&gMax, 0), dm = atomic_exchange(&dMax, 0);
    if (!k) return;
    nvlog("WindowServer frames (5 s): %llu, avg %.1f ms (max %.1f) = commit->GPU %.1f (max %.1f) + GPU %.1f (max %.1f) + "
          "end->done %.1f (max %.1f) ms; %.1f parts each; %llu without GPU timing",
          k, ts / 1000.0 / k, tm / 1000.0, t ? qs / 1000.0 / t : 0, qm / 1000.0, t ? gsu / 1000.0 / t : 0, gm / 1000.0,
          t ? ds / 1000.0 / t : 0, dm / 1000.0, (double)ps / k, u);
#endif
}
// The command buffer has finished (or failed): every hold it still has is released, and what was waiting is published.
static void nvmtl_ws_mark_ready(NVMTLCommandBuffer *cb) {
    NVMTLSurfaceHolds *holds = objc_getAssociatedObject(cb, nvmtl_ws_marks_key);
    if (!holds) return;
    nvmtl_ws_mark_diag(holds);   // <wsmark>
    NSCondition *c = nvmtl_ws_cond(); [c lock]; NSArray *ids = holds->ids.allObjects; [c unlock];
    NSMutableArray *settled = [NSMutableArray new];
    for (NSNumber *n in ids) nvmtl_ws_release(holds, n.unsignedIntValue, settled);
    objc_setAssociatedObject(cb, nvmtl_ws_marks_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    (void)nvmtl_ws_publish_settled(settled, nil);
}
static void nvmtl_surface_finish_writes(NVMTLCommandBuffer *cb) {
    nvmtl_ws_mark_ready(cb);
    nvmtl_foreign_mark_ready(cb);
    if (!nvmtl_surface_writers) return;
    nvmtl_cb_lock();
    if (nvmtl_surface_writers.count) {
        NSMutableDictionary *writes = [nvmtl_surface_writers objectForKey:cb->_queue];
        if (writes) {
            for (id key in [writes.allKeys copy]) {   // <wtl>
                NVMTLPendingSurfaceWrite *write = writes[key];
                if (!write->buffer || write->buffer == cb) [writes removeObjectForKey:key];
            }
            if (!writes.count) [nvmtl_surface_writers removeObjectForKey:cb->_queue];
        }
    }
    nvmtl_cb_unlock();
}

@implementation NVMTLSubmissionPart
- (void)dealloc {
    if (inflight) {
        nvlog("commit: G-SUB BUG - a part submitted ahead reached dealloc unfinished; finishing it now");
        if (nvmtl_gsub_finish(self) != 0) {
            (void)CFBridgingRetain(resources); (void)CFBridgingRetain(surfaces); (void)CFBridgingRetain(scratch);
            memset(&commands, 0, sizeof commands);
        }
    }
    nvmtl_ws_part_foreign_release(self);
    nvmtl_lock_job_end(self);
    if (commands.cb) nvmtl_vk_cmd_abandon(&commands);
}
@end

static NSMutableArray<NVMTLCommandBuffer *> *nvmtl_pending_buffers;
static BOOL nvmtl_pumping;
static uint64_t nvmtl_pump_generation;
static void nvmtl_pump_buffers(void);
static void nvmtl_pump_buffers_ex(BOOL kickAhead);
static BOOL nvmtl_async_commit_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_ASYNC_COMMIT"); on = !(e && e[0] == '0');
        nvlog("commit: %s (NVMTL_ASYNC_COMMIT=%s)", on ? "ASYNC (default) - execution worker, submit ahead, queue capacity enforced" : "synchronous (NVMTL_ASYNC_COMMIT=0)", e ? e : "unset"); }
    return on;
}
static _Atomic unsigned long long gSkipEmpty;
static int nvmtl_skip_empty_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_SKIP_EMPTY"); on = !(e && e[0] == '0');
        nvlog("commit: empty submission parts %s (NVMTL_SKIP_EMPTY=%s)", on ? "are NOT submitted" : "are submitted as before b78", e ? e : "unset"); }
    return on;
}

@interface NVMTLScaleCompanion : NSObject {
@public
    IOSurfaceRef _compSurf;
    NVMTLTexture *_compTex;
    uint32_t _srcSid;
    uint32_t _dstSid;
    uint32_t _natW;
    uint32_t _natH;
    uint32_t _compositedFrames;
    uint64_t _wakeEpoch;
    BOOL _isScanout;
}
@end
@implementation NVMTLScaleCompanion
- (void)dealloc {
    if (_srcSid) nvmtl_vk_scale_ctl(_srcSid, 0, NULL);
    if (_compSurf) { CFRelease(_compSurf); _compSurf = NULL; }
}
@end

static _Atomic uint64_t g_nvmtl_display_wake_epoch;
static os_unfair_lock g_ws_scale_qlock = OS_UNFAIR_LOCK_INIT;
static uint64_t g_ws_scale_last_query_ns = 0;
static uint64_t g_ws_scale_retry_after_ns = 0;

uint64_t nvmtl_display_wake_epoch(void) {
    return atomic_load_explicit(&g_nvmtl_display_wake_epoch, memory_order_acquire);
}

void nvmtl_ws_on_display_wake(void) {
    const uint64_t ep = atomic_fetch_add_explicit(&g_nvmtl_display_wake_epoch, 1u, memory_order_acq_rel) + 1u;
    NSCondition *c = nvmtl_ws_cond();
    [c lock];
    memset(nvmtl_ws_sent_table, 0, sizeof(nvmtl_ws_sent_table));
    [c unlock];
    os_unfair_lock_lock(&g_ws_scale_qlock);
    g_ws_scale_last_query_ns = 0;
    g_ws_scale_retry_after_ns = 0;
    os_unfair_lock_unlock(&g_ws_scale_qlock);
    nvlog("xescale: display wake epoch %llu (reset companion re-registration, full first-frame CLWB, sent table)",
          (unsigned long long)ep);
}

static char kNVMTLScaleCompanionKey;
static int nvmtl_ws_companion_nat_size(NVMTLTexture *t, uint32_t *outW, uint32_t *outH) {
    if (t && t->_xescaleTiled) {
        NVMTLScaleCompanion *comp = objc_getAssociatedObject(t, &kNVMTLScaleCompanionKey);
        if (comp && comp->_natW && comp->_natH) {
            if (outW) *outW = comp->_natW;
            if (outH) *outH = comp->_natH;
            return 1;
        }
    }
    return 0;
}
static BOOL nvmtl_ws_query_hdmi_online_locked(void) {
    static io_service_t sHdmiSvc = IO_OBJECT_NULL;
    if (sHdmiSvc == IO_OBJECT_NULL) {
        CFMutableDictionaryRef match = IOServiceMatching("XeGfxHDMIFramebuffer");
        if (match) {
            sHdmiSvc = IOServiceGetMatchingService(kIOMainPortDefault, match);
        }
    }
    if (sHdmiSvc == IO_OBJECT_NULL) return NO;
    CFTypeRef prop = IORegistryEntryCreateCFProperty(sHdmiSvc, CFSTR("XIFBOnline"), kCFAllocatorDefault, 0);
    if (!prop) {
        IOObjectRelease(sHdmiSvc);
        sHdmiSvc = IO_OBJECT_NULL;
        return NO;
    }
    BOOL online = (CFGetTypeID(prop) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)prop));
    CFRelease(prop);
    return online;
}
BOOL nvmtl_ws_query_hdmi_online(void) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;   /* texture creation asks from any thread */
    os_unfair_lock_lock(&lock);
    const BOOL online = nvmtl_ws_query_hdmi_online_locked();
    os_unfair_lock_unlock(&lock);
    return online;
}

static void nvmtl_ws_populate_xescale_host(NVMTLCommandBuffer *cb, NVMTLTexture *r, uint32_t srcSid) {
    if (!cb || !r || !r->_surf || !r->_xescaleTiled) return;
    if (r->_hostState == 0) {
        const size_t row = IOSurfaceGetBytesPerRow(r->_surf);
        const size_t sh = IOSurfaceGetHeight(r->_surf);
        void *base = IOSurfaceGetBaseAddress(r->_surf);
        if (!base && IOSurfaceLock(r->_surf, kIOSurfaceLockAvoidSync, NULL) == kIOReturnSuccess) {
            base = IOSurfaceGetBaseAddress(r->_surf);
            IOSurfaceUnlock(r->_surf, kIOSurfaceLockAvoidSync, NULL);
        }
        if (base && row >= (size_t)r->_i.w * 4u && (row & 3u) == 0 && sh >= r->_i.h &&
            !nvmtl_vk_surface_host_import(base, IOSurfaceGetAllocSize(r->_surf), &r->_hostBuf)) {
            r->_hostState = 1;
        }
    }
    BOOL copiedInline = NO;
    if (r->_hostState == 1 && r->_hostBuf.buf) {
        const size_t row = IOSurfaceGetBytesPerRow(r->_surf);
        if (row >= (size_t)r->_i.w * 4u && row <= UINT32_MAX &&
            nvmtl_vk_cmd_copy_image_to_buffer_layer(&cb->_c, [r nvi], 0, 0, r->_i.w, r->_i.h,
                                                    &r->_hostBuf, 0, (uint32_t)row, 0) == 0) {
            copiedInline = YES;
            static unsigned nCap;
            if (nCap++ < 8)
                nvlog("xescale: populated scaled IOSurface %u (%ux%u, row %zu) for capture/HDMI",
                      srcSid, r->_i.w, r->_i.h, row);
        }
    }
    r->_xescaleNeedsReadback = !copiedInline;
}

static void nvmtl_ws_scale_dirty_surfaces(NVMTLCommandBuffer *cb) {
    static int ws = -1;
    if (ws < 0) ws = (getprogname() && !strcmp(getprogname(), "WindowServer") && nvmtl_vk_vendor() == 0x8086) ? 1 : 0;
    if (!ws || !cb || !cb->_c.cb || !cb->_surfDirty.count) return;

    static uint32_t sNatW = 0, sNatH = 0, sScaledW = 0, sScaledH = 0;
    static BOOL sHdmiOnline = NO;
    static uint64_t sSeenGen = 0;

    const uint64_t curGen = atomic_load_explicit(&g_nvmtl_ws_surf_gen, memory_order_relaxed);
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    os_unfair_lock_lock(&g_ws_scale_qlock);
    BOOL needQuery = (sNatW == 0) || (curGen != sSeenGen) || (g_ws_scale_last_query_ns == 0) ||
                     (now >= g_ws_scale_last_query_ns && (now - g_ws_scale_last_query_ns) > 250000000ull);
    if (needQuery && g_ws_scale_retry_after_ns && now < g_ws_scale_retry_after_ns) {
        needQuery = NO;
    }
    if (needQuery) {
        sHdmiOnline = nvmtl_ws_query_hdmi_online();
        uint64_t info = 0;
        if (nvmtl_vk_scale_ctl(0, 0, &info) == 0) {
            const uint32_t nw = (uint32_t)((info >> 48) & 0xffffu);
            const uint32_t nh = (uint32_t)((info >> 32) & 0xffffu);
            const uint32_t sw = (uint32_t)((info >> 16) & 0xffffu);
            const uint32_t sh = (uint32_t)(info & 0xffffu);
            if (sNatW != 0 && ((nw && nw != sNatW) || (nh && nh != sNatH) || sw != sScaledW || sh != sScaledH)) {
                atomic_fetch_add_explicit(&g_nvmtl_display_wake_epoch, 1u, memory_order_acq_rel);
            }
            if (nw && nh) { sNatW = nw; sNatH = nh; }
            sScaledW = sw;
            sScaledH = sh;
            sSeenGen = curGen;
            g_ws_scale_last_query_ns = now;
            g_ws_scale_retry_after_ns = 0;
        } else {
            /* Transient IOKit/sleep-wake failure: retry after 1s rather than latching off permanently. */
            g_ws_scale_retry_after_ns = now + 1000000000ull;
        }
    }
    const uint32_t natW = sNatW, natH = sNatH, scaledW = sScaledW, scaledH = sScaledH;
    const BOOL hdmiOnline = sHdmiOnline;
    os_unfair_lock_unlock(&g_ws_scale_qlock);
    if (!natW || !natH) return;
    const BOOL nativeMode = (!scaledW || !scaledH || (scaledW == natW && scaledH == natH));
    const uint64_t curWakeEpoch = atomic_load_explicit(&g_nvmtl_display_wake_epoch, memory_order_acquire);

    NSArray<NVMTLTexture *> *snap = [cb->_surfDirty allObjects];
    const int noPartialComp = nvmtl_no_partial_companion();
    const uint64_t cbId = nvmtl_cb_dirty_id(cb);
    for (NVMTLTexture *t in snap) {
        NVMTLTexture *r = t->_parent ? t->_parent : t;
        if (!r->_surf || r->_plane != 0 || r->_i.bpp != 4) continue;
        nvmtl_cb_dirty_entry *re = nvmtl_cb_dirty_map_get_or_add(&cb->_dirtyMap, (__bridge const void *)r);
        /* Prune 0-draw MTLLoadActionLoad / untouched useResource surfaces so they never emit
         * spurious pd=0 full marks that poison gWsDirtyTable to sticky-full (r57 Bug B). */
        if (re && !re->cbTouched && !r->_wsInternalCompanion) {
            [cb->_surfDirty removeObject:t];
            continue;
        }
        /* Re-validate per-surface wake epoch: force full CLWB and re-register companion after wake. */
        if (r->_wsWakeEpoch != curWakeEpoch) {
            r->_wsWakeEpoch = curWakeEpoch;
            __atomic_store_n(&r->_wsNativeFrames, 0u, __ATOMIC_RELAXED);
            os_unfair_lock_lock(&r->_wsBgLock);
            r->_wsBg.valid = 0u;
            r->_wsBg.prev_valid = 0u;
            r->_wsBg.prev_bands = 0ULL;
            os_unfair_lock_unlock(&r->_wsBgLock);
            if (r->_wsCompSurf && r->_wsCompSid) {
                const uint32_t cDstSid = (uint32_t)IOSurfaceGetID(r->_wsCompSurf);
                uint64_t regOut = 1;
                if (cDstSid) (void)nvmtl_vk_scale_ctl(r->_wsCompSid, cDstSid, &regOut);
            }
        }
        /* Resolve partial dirty rect + 64-bit vertical row-band mask via Clear-Background Invariant (0 stale pixels, r57/r61). */
        int32_t rDx0 = 0, rDy0 = 0, rDx1 = 0, rDy1 = 0;
        uint64_t rBandMask = 0ULL;
        BOOL rDirtyValid = NO;
        if (re && r->_i.w > 0u && r->_i.h > 0u) {
            os_unfair_lock_lock(&r->_wsBgLock);
            rDirtyValid = nvmtl_ws_clear_bg_resolve_bands(
                &r->_wsBg,
                re->cbDirtyFull ? 1 : 0, re->cbClearValid ? 1 : 0, re->cbClearColor,
                re->cbDirtyValid ? 1 : 0, re->dx0, re->dy0, re->dx1, re->dy1,
                re->cbBandMask, r->_i.w, r->_i.h, &rDx0, &rDy0, &rDx1, &rDy1, &rBandMask) != 0;
            os_unfair_lock_unlock(&r->_wsBgLock);
        }
        if (nativeMode) {
            if (!r->_xescaleTiled) {
                /* Seal partial dirty rect + row-band mask ONLY for scanout-eligible WindowServer
                 * surfaces (r70) so offscreen bpp==4 layers stop polluting the 64-slot gWsDirtyTable. */
                if (re && nvmtl_ws_is_scanout_eligible_native(
                        r->_wsInternalCompanion ? 1 : 0,
                        0 /* an HDMI companion is copied whole: no dirty rects, and no permanent pin */,
                        r->_i.w, r->_i.h, natW, natH)) {
                    uint32_t frames = __atomic_load_n(&r->_wsNativeFrames, __ATOMIC_RELAXED);
                    const uint32_t prevFrames = frames;
                    const BOOL wasSameCb = (re->wsOwner == cbId);
                    const uint8_t wasSticky = wasSameCb ? re->wsStickyFull : 0u;
                    const uint64_t prevBands = (wasSameCb && !wasSticky) ? re->wsBandMask : 0ULL;
                    nvmtl_ws_native_dirty_seal(
                        &re->wsOwner, &re->wsPacked, &re->wsStickyFull, &frames,
                        cbId, cbId, rDirtyValid ? 0 : 1, rDirtyValid ? 1 : 0,
                        rDx0, rDy0, rDx1, rDy1,
                        r->_i.w, r->_i.h, noPartialComp);
                    const uint64_t mergedBands = (prevBands && prevBands != ~0ULL) ? (prevBands | rBandMask) : rBandMask;
                    if (!wasSticky && !noPartialComp && rDirtyValid && frames > 4u &&
                        rBandMask != 0ULL && rBandMask != ~0ULL && mergedBands != ~0ULL &&
                        __builtin_popcountll(mergedBands) <= NVMTL_WS_PARTIAL_BAND_MAX) {
                        re->wsOwner = cbId;
                        re->wsStickyFull = 0u;
                        re->wsBandMask = mergedBands;
                        if (!re->wsPacked) {
                            re->wsPacked = nvmtl_pack_tight_band_bounds(rDx0, rDy0, rDx1, rDy1, r->_i.w, r->_i.h, NULL, NULL, NULL, NULL);
                        }
                    } else {
                        re->wsBandMask = 0ULL;
                        if (wasSameCb && prevBands != 0ULL) re->wsStickyFull = 1u;
                    }
                    if (frames != prevFrames) __atomic_store_n(&r->_wsNativeFrames, frames, __ATOMIC_RELAXED);
                    if (frames >= 4u) r->_wsScanoutPinned = YES;
                }
                continue;
            }
            if (r->_i.w != natW || r->_i.h != natH) {
                if (hdmiOnline) nvmtl_ws_populate_xescale_host(cb, r, (uint32_t)IOSurfaceGetID(r->_surf));
                else r->_xescaleNeedsReadback = NO;
                continue;
            }
        } else {
            if (r->_i.w != scaledW || r->_i.h != scaledH) {
                if (r->_xescaleTiled) {
                    if (hdmiOnline) nvmtl_ws_populate_xescale_host(cb, r, (uint32_t)IOSurfaceGetID(r->_surf));
                    else r->_xescaleNeedsReadback = NO;
                }
                if (!r->_xescaleTiled && re && nvmtl_ws_is_scanout_eligible_native(
                        r->_wsInternalCompanion ? 1 : 0,
                        0 /* an HDMI companion is copied whole: no dirty rects, and no permanent pin */,
                        r->_i.w, r->_i.h, natW, natH)) {
                    uint32_t frames = __atomic_load_n(&r->_wsNativeFrames, __ATOMIC_RELAXED);
                    const uint32_t prevFrames = frames;
                    const BOOL wasSameCb = (re->wsOwner == cbId);
                    const uint8_t wasSticky = wasSameCb ? re->wsStickyFull : 0u;
                    const uint64_t prevBands = (wasSameCb && !wasSticky) ? re->wsBandMask : 0ULL;
                    nvmtl_ws_native_dirty_seal(
                        &re->wsOwner, &re->wsPacked, &re->wsStickyFull, &frames,
                        cbId, cbId, rDirtyValid ? 0 : 1, rDirtyValid ? 1 : 0,
                        rDx0, rDy0, rDx1, rDy1,
                        r->_i.w, r->_i.h, noPartialComp);
                    const uint64_t mergedBands = (prevBands && prevBands != ~0ULL) ? (prevBands | rBandMask) : rBandMask;
                    if (!wasSticky && !noPartialComp && rDirtyValid && frames > 4u &&
                        rBandMask != 0ULL && rBandMask != ~0ULL && mergedBands != ~0ULL &&
                        __builtin_popcountll(mergedBands) <= NVMTL_WS_PARTIAL_BAND_MAX) {
                        re->wsOwner = cbId;
                        re->wsStickyFull = 0u;
                        re->wsBandMask = mergedBands;
                        if (!re->wsPacked) {
                            re->wsPacked = nvmtl_pack_tight_band_bounds(rDx0, rDy0, rDx1, rDy1, r->_i.w, r->_i.h, NULL, NULL, NULL, NULL);
                        }
                    } else {
                        re->wsBandMask = 0ULL;
                        if (wasSameCb && prevBands != 0ULL) re->wsStickyFull = 1u;
                    }
                    if (frames != prevFrames) __atomic_store_n(&r->_wsNativeFrames, frames, __ATOMIC_RELAXED);
                    if (frames >= 4u) r->_wsScanoutPinned = YES;
                }
                continue;
            }
        }
        const uint32_t srcSid = (uint32_t)IOSurfaceGetID(r->_surf);
        if (!srcSid) continue;

        NVMTLScaleCompanion *comp = objc_getAssociatedObject(r, &kNVMTLScaleCompanionKey);
        if (!comp || comp->_natW != natW || comp->_natH != natH || comp->_srcSid != srcSid || !comp->_compTex) {
            const size_t row = ((size_t)natW * 4u + 63u) & ~(size_t)63u;
            const size_t alloc = (row * (size_t)natH + 4095u) & ~(size_t)4095u;
            NSDictionary *props = @{
                (__bridge NSString *)kIOSurfaceWidth: @(natW),
                (__bridge NSString *)kIOSurfaceHeight: @(natH),
                (__bridge NSString *)kIOSurfaceBytesPerElement: @4,
                (__bridge NSString *)kIOSurfaceBytesPerRow: @(row),
                (__bridge NSString *)kIOSurfaceAllocSize: @(alloc),
                (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241u)
            };
            IOSurfaceRef cs = IOSurfaceCreate((__bridge CFDictionaryRef)props);
            if (!cs) continue;
            MTLPixelFormat pfmt = (r->_fmt == MTLPixelFormatBGRA8Unorm_sRGB) ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatBGRA8Unorm;
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pfmt width:natW height:natH mipmapped:NO];
            td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            NVMTLDevice *dev = (NVMTLDevice *)r.device;
            NVMTLTexture *ct = nil;
            if (dev) {
                ct = (NVMTLTexture *)[dev nvmtlNewUncachedSurfaceTexture:td surface:cs plane:0];
            }
            if (!ct) { CFRelease(cs); continue; }
            ct->_wsInternalCompanion = YES;
            const uint32_t dstSid = (uint32_t)IOSurfaceGetID(cs);
            uint64_t regOut = 1;
            if (!dstSid || nvmtl_vk_scale_ctl(srcSid, dstSid, &regOut) != 0 || regOut != 0) {
                CFRelease(cs);
                continue;
            }
            comp = [NVMTLScaleCompanion new];
            comp->_compSurf = cs;
            comp->_compTex = ct;
            comp->_srcSid = srcSid;
            comp->_dstSid = dstSid;
            comp->_natW = natW;
            comp->_natH = natH;
            comp->_wakeEpoch = curWakeEpoch;
            objc_setAssociatedObject(r, &kNVMTLScaleCompanionKey, comp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            nvlog("xescale: paired WindowServer surface %u (%ux%u) -> companion %u (%ux%u, %s)",
                  srcSid, r->_i.w, r->_i.h, dstSid, natW, natH,
                  (r->_i.w == natW && r->_i.h == natH && r->_i.fmt == [ct nvi]->fmt) ? "1:1 copy detile" : "VK_FILTER_LINEAR");
        } else if (comp->_wakeEpoch != curWakeEpoch) {
            /* Re-register companion scanout pair after display wake/mode change and force full refresh. */
            uint64_t regOut = 1;
            if (comp->_srcSid && comp->_dstSid &&
                nvmtl_vk_scale_ctl(comp->_srcSid, comp->_dstSid, &regOut) == 0 && regOut == 0) {
                comp->_wakeEpoch = curWakeEpoch;
            }
            comp->_compositedFrames = 0u;
        }
        re = NULL;
        nvmtl_cb_dirty_entry *ce = nvmtl_cb_dirty_map_get_or_add(&cb->_dirtyMap, (__bridge const void *)comp->_compTex);
        if (ce) ce->cbTouched = 1u;
        if (ce && ce->wsOwner != cbId && comp->_compositedFrames < 0xffffffffu) {
            comp->_compositedFrames++;
        }
        if (comp->_compositedFrames >= 4) {
            comp->_isScanout = YES;
            r->_wsScanoutPinned = YES;
        }
        // ScreenCaptureKit / replayd allocates a fresh IOSurface per screenshot (_compositedFrames < 4)
        // or a multi-consumer capture ring (!is_fbo && !is_drawable && useCount > 2).
        // CoreDisplay::DisplayPipe::Commit always calls IOSurfaceIncrementUseCount on WindowServer's own
        // scanout swapchain (useCount 1..2), so IOSurfaceIsInUse() alone misclassified 99.8% of scanout
        // frames as capture surfaces and forced full-screen blit + 33MB host copy + full CLWB (r55).
        const int hasHostAccess = (r->_hostState == 1 || IOSurfaceGetBaseAddress(r->_surf) != NULL) ? 1 : 0;
        const int32_t surfUseCount = hasHostAccess ? IOSurfaceGetUseCount(r->_surf) : 0;
        const BOOL isCaptureSurface = nvmtl_ws_is_capture_surface_v2(
            comp->_isScanout ? 1 : 0, hasHostAccess, r->_fbo ? 1 : 0, r->_isDrawable ? 1 : 0,
            surfUseCount, comp->_dstSid != 0u ? 1 : 0) != 0;
        const BOOL canPartial = rDirtyValid &&
                                comp->_compositedFrames > 4 && !isCaptureSurface && !noPartialComp;
        uint64_t packedDirty = 0;
        uint64_t copiedBands = 0ULL;
        int copyRc;
        if (r->_i.w == natW && r->_i.h == natH && r->_i.fmt == [comp->_compTex nvi]->fmt) {
            uint32_t ax0 = 0, ay0 = 0, ax1 = 0, ay1 = 0;
            if (canPartial &&
                nvmtl_align_partial_rect(rDx0, rDy0, rDx1, rDy1, natW, natH, &ax0, &ay0, &ax1, &ay1)) {
                copyRc = nvmtl_vk_cmd_copy_image(&cb->_c, [r nvi], ax0, ay0, [comp->_compTex nvi], ax0, ay0, ax1 - ax0, ay1 - ay0);
                if (copyRc == 0) {
                    packedDirty = nvmtl_pack_dirty_rect(ax0, ay0, ax1, ay1);
                    copiedBands = nvmtl_band_mask_for_rows((int32_t)ay0, (int32_t)ay1, natH);
                }
            } else if (canPartial && rBandMask != 0ULL && rBandMask != ~0ULL &&
                       __builtin_popcountll(rBandMask) <= NVMTL_WS_PARTIAL_BAND_MAX) {
                /* Disjoint dirty row-bands (e.g. menu bar + dock): copy ONLY the exact set band runs
                 * clipped horizontally to tight 16px-aligned [tx0..tx1) so companion linear pixels AND
                 * XeGfxAccel CLWB match with 0 stale pixels (r61/r74). */
                uint32_t tx0 = 0u, ty0 = 0u, tx1 = natW, ty1 = natH;
                const uint64_t tightPd = nvmtl_pack_tight_band_bounds(rDx0, rDy0, rDx1, rDy1, natW, natH, &tx0, &ty0, &tx1, &ty1);
                if (tx1 <= tx0 || tx1 > natW) { tx0 = 0u; tx1 = natW; }
                nvk_rect bandRects[NVMTL_DIRTY_MAX];
                uint32_t nRuns = 0;
                BOOL tooManyRuns = NO;
                uint32_t b = 0;
                while (b < 64u) {
                    while (b < 64u && !(rBandMask & (1ULL << b))) b++;
                    if (b >= 64u) break;
                    uint32_t bStart = b;
                    while (b + 1u < 64u && (rBandMask & (1ULL << (b + 1u)))) b++;
                    uint32_t bEnd = b++;
                    if (nRuns >= NVMTL_DIRTY_MAX) { tooManyRuns = YES; break; }
                    uint32_t ry0 = 0, ry1 = 0;
                    nvmtl_band_run_rows(bStart, bEnd, natH, &ry0, &ry1);
                    if (ry1 > ry0) {
                        bandRects[nRuns++] = (nvk_rect){ (int32_t)tx0, (int32_t)ry0, tx1 - tx0, ry1 - ry0 };
                    }
                }
                if (!tooManyRuns && nRuns > 0u) {
                    copyRc = nvmtl_vk_cmd_copy_image_rects(&cb->_c, [r nvi], [comp->_compTex nvi], bandRects, nRuns);
                    if (copyRc == 0) {
                        copiedBands = rBandMask;
                        if (nRuns == 1u) {
                            const uint32_t cy0 = (uint32_t)bandRects[0].y;
                            const uint32_t cy1 = cy0 + bandRects[0].h;
                            if (!(tx0 == 0u && cy0 == 0u && tx1 == natW && cy1 == natH))
                                packedDirty = nvmtl_pack_dirty_rect(tx0, cy0, tx1, cy1);
                        } else {
                            packedDirty = tightPd;
                        }
                    }
                } else {
                    copyRc = nvmtl_vk_cmd_copy_image(&cb->_c, [r nvi], 0, 0, [comp->_compTex nvi], 0, 0, natW, natH);
                }
            } else {
                copyRc = nvmtl_vk_cmd_copy_image(&cb->_c, [r nvi], 0, 0, [comp->_compTex nvi], 0, 0, natW, natH);
            }
        } else {
            uint32_t sx0 = 0, sy0 = 0, sx1 = 0, sy1 = 0;
            uint32_t dx0 = 0, dy0 = 0, dx1 = 0, dy1 = 0;
            uint32_t cx0 = 0, cy0 = 0, cx1 = 0, cy1 = 0;
            if (canPartial &&
                nvmtl_align_scaled_partial_rect(rDx0, rDy0, rDx1, rDy1,
                                                r->_i.w, r->_i.h, natW, natH,
                                                &sx0, &sy0, &sx1, &sy1,
                                                &dx0, &dy0, &dx1, &dy1,
                                                &cx0, &cy0, &cx1, &cy1)) {
                copyRc = nvmtl_vk_cmd_blit_image_scaled_rect(&cb->_c, [r nvi], sx0, sy0, sx1, sy1,
                                                             [comp->_compTex nvi], dx0, dy0, dx1, dy1);
                if (copyRc == 0) {
                    packedDirty = nvmtl_pack_dirty_rect(cx0, cy0, cx1, cy1);
                    copiedBands = nvmtl_band_mask_for_rows((int32_t)cy0, (int32_t)cy1, natH);
                }
            } else {
                copyRc = nvmtl_vk_cmd_blit_image_scaled(&cb->_c, [r nvi], r->_i.w, r->_i.h, [comp->_compTex nvi], natW, natH);
            }
        }
        if (copyRc == 0) {
            if (ce) {
                if (copiedBands && copiedBands != ~0ULL && !packedDirty) {
                    if (ce->wsOwner != cbId) { ce->wsOwner = cbId; ce->wsPacked = 0u; ce->wsStickyFull = 0u; ce->wsBandMask = copiedBands; }
                    else if (!ce->wsStickyFull) ce->wsBandMask |= copiedBands;
                } else {
                    nvmtl_ws_dirty_merge_part(&ce->wsOwner, &ce->wsPacked,
                                              &ce->wsStickyFull, cbId, packedDirty, natW, natH);
                    ce->wsBandMask = (!ce->wsStickyFull && copiedBands && copiedBands != ~0ULL) ? copiedBands : 0ULL;
                }
            }
            re = nvmtl_cb_dirty_map_get_or_add(&cb->_dirtyMap, (__bridge const void *)r);
            if (re) {
                if (copiedBands && copiedBands != ~0ULL && !packedDirty) {
                    if (re->wsOwner != cbId) { re->wsOwner = cbId; re->wsPacked = 0u; re->wsStickyFull = 0u; re->wsBandMask = copiedBands; }
                    else if (!re->wsStickyFull) re->wsBandMask |= copiedBands;
                } else {
                    nvmtl_ws_dirty_merge_part(&re->wsOwner, &re->wsPacked,
                                              &re->wsStickyFull, cbId, packedDirty, natW, natH);
                    re->wsBandMask = (!re->wsStickyFull && copiedBands && copiedBands != ~0ULL) ? copiedBands : 0ULL;
                }
            }
            nvmtl_retain_resource(cb, comp->_compTex);
            if (cb->_writeResources) [cb->_writeResources addObject:comp->_compTex];
            [cb->_surfDirty addObject:comp->_compTex];
        }
        if (nvmtl_ws_xescale_needs_host_copy(r->_xescaleTiled ? 1 : 0, isCaptureSurface ? 1 : 0, hdmiOnline ? 1 : 0)) {
            nvmtl_ws_populate_xescale_host(cb, r, srcSid);
        } else {
            r->_xescaleNeedsReadback = NO;
        }
    }
}

static NSError *nvmtl_device_removed_error(void)
{
    return [NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorDeviceRemoved
        userInfo:@{NSLocalizedDescriptionKey: @"The GPU stopped accepting work."}];
}

@implementation NVMTLCommandBuffer (EventSubmission)
- (void)nvmtlReserveQueue {
    if (_reservation) return;
    NVMTLQueueReservation *r = [NVMTLQueueReservation new]; r->buffer = self;
    _reservation = r;
    if (!_queue->_reservations) _queue->_reservations = [NSMutableArray new];
    [_queue->_reservations addObject:r];
}
- (void)nvmtlReleaseReservation {
    if (_reservation) [_queue->_reservations removeObjectIdenticalTo:_reservation];
    _reservation = nil;
}
- (void)nvmtlSealPartWithSignal:(id)event value:(uint64_t)value restart:(BOOL)restart {
    if (!_parts) _parts = [NSMutableArray new];
    nvmtl_g79_flush(self);
    nvmtl_rt_zero_pending(self);
    if (_c.cb && _surfDirty.count) {
        nvmtl_ws_scale_dirty_surfaces(self);
        nvmtl_vk_cmd_surface_flush(&_c);
    }
    NVMTLSubmissionPart *part = [NVMTLSubmissionPart new];
    part->commands = _c;
    memset(&_c, 0, sizeof(_c));
    part->resources = [(NVMTLResSet *)_resources nvmtlTakeAll];
    part->writeResources = _writeResources ? [_writeResources nvmtlTakeAll] : nil;
    part->surfaces = [_surfDirty copy];
    part->y422Outputs = _y422Outputs; _y422Outputs = nil;
    part->nSampledForeign = 0;
    if (_nSampledForeign) {
        for (uint32_t i = 0; i < _nSampledForeign; i++) {
            const uint32_t sid = _sampledForeign[i];
            BOOL dirtySelf = NO;
            for (NVMTLTexture *dt in _surfDirty) {
                const uint32_t dsid = dt->_surf ? (dt->_surfSid ? dt->_surfSid : (dt->_surfSid = (uint32_t)IOSurfaceGetID(dt->_surf))) : 0u;
                if (dsid == sid) { dirtySelf = YES; break; }
            }
            if (!dirtySelf) {
                nvmtl_foreign_sid_append(part->sampledForeign, &part->nSampledForeign, NVMTL_FOREIGN_BUF_SIDS, sid);
            }
        }
        _nSampledForeign = 0;
        _sampledForeignLast = 0;
        _sampledForeignBloom = 0;
    }
    part->scratch = [_scratch copy]; part->signalEvent = event; part->value = value;
    part->encoders = _nEnc - _nEncSealed; _nEncSealed = _nEnc;
    nvmtl_vk_get_host_copy_bindings(&part->commands, part->encoders, &part->copyBindings);
    if (_g79Sig.count) { part->signals = [_g79Sig copy]; [_g79Sig removeAllObjects]; }
    part->mipFills = _mipFills.count ? _mipFills : nil; part->mipWrites = _mipWrites; _mipFills = _mipWrites = nil;   // nil: nothing is due, the part may share a submission
    [_parts addObject:part];
    [_surfDirty removeAllObjects]; [_scratch removeAllObjects];
    // The repeated-setBytes cache points at ring chunks without owning them; the part now owns those chunks and frees
    // them when it completes, which can happen while this command buffer is still being encoded. A cache entry that
    // outlived its chunk was bound and retained again by the next identical setBytes, and the compute encoder's binding
    // table later released a freed object (mediaanalysisd under MPS convolution, endEncoding / .cxx_destruct).
    memset(_g79BRing, 0, sizeof _g79BRing); memset(_g79BLen, 0, sizeof _g79BLen);
    _e78Ring = nil; _e78RingOff = 0;
    // Recording goes on after this seal, and the encoders' binding tables still name these resources by raw Vulkan
    // handle: a later dispatch snapshots them again without rebinding. The command buffer keeps holding them until it
    // completes, as Metal's do. WAS: only the part held them, so a texture the app had released died when that part
    // completed and the next dispatch wrote its destroyed image view (NVK abort in get_sampled_image_view_desc under
    // nvk_UpdateDescriptorSets: mediaanalysisd, Safari, wallpapers).
    if (restart) for (id o in (NVMTLResSet *)part->resources) [(NVMTLResSet *)_resources addObject:o];
    if (restart && _nEnc != _nEnd && _writeResources) {
        for (id o in (NVMTLResSet *)part->writeResources) [_writeResources addObject:o];
    }
    if (restart && nvmtl_vk_cmd_begin(&_queue->_q, &_c)) {
        _recordingUnavailable = YES;
        _cbError = nvmtl_vk_device_removed() ? nvmtl_device_removed_error() :
            [NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorOutOfMemory
                userInfo:@{NSLocalizedDescriptionKey:@"Could not allocate recording after event boundary"}];
    }
    // An encoder spanning the split is absent from the next part's count.
    if (restart && _nEnc != _nEnd) _c.host_copy_untracked = 1;
}
// Evaluated at commit after the final seal (when _presentations is complete): see nvmtl_surface_delays_scheduled.
- (void)nvmtlEvaluateSurfaceWaitLocked {
    const uint32_t vendor = nvmtl_vk_vendor();
    const int presents = _presentations.count > 0;
    const int ws = nvmtl_is_windowserver() ? 1 : 0, ready = nvmtl_vk_foreign_surf_ready();
    _dirtyMap.presents = presents;
    _dirtyMap.foreignReady = ready;
    for (NVMTLSubmissionPart *part in _parts) {
        if (![part isKindOfClass:[NVMTLSubmissionPart class]]) continue;
        for (NVMTLTexture *s in part->surfaces) {
            NVMTLTexture *r = s->_parent ? s->_parent : s;
            if (!r->_surf || !nvmtl_surface_delays_scheduled(vendor, ws, r->_isDrawable, presents, r->_hostImg ? 1 : 0, ready)) continue;
            _cgWait = YES;
            return;
        }
    }
}
- (void)nvmtlRecordWait:(id)event value:(uint64_t)value {
    if (!event || _committed || _recordingUnavailable) return;
    if (nvmtl_g79_on(NVMTL_G79_EV)) {
        BOOL self_ = NO;
        for (NSArray *p in _g79Promised) if (p[0] == event && [p[1] unsignedLongLongValue] >= value) { self_ = YES; break; }
        BOOL held = !self_ && [event respondsToSelector:@selector(signaledValue)]
            && ((uint64_t(*)(id,SEL))objc_msgSend)(event, @selector(signaledValue)) >= value;
        if (self_ || held) {
            if (_g79C2C && nvmtl_g79_on(NVMTL_G79_WFOLD)) { _g79Owed = YES; nvmtl_g79_count(G79C_WAITFOLD); }
            else if (_c.cb) { nvmtl_vk_cmd_barrier(&_c); _g79Owed = NO; _g79C2C = NO; }
            nvmtl_g79_count(self_ ? G79C_WAITSELF : G79C_WAITHELD);
            return;
        }
        nvmtl_g79_count(G79C_WAITSPLIT);
    }
    [self nvmtlSealPartWithSignal:nil value:0 restart:YES];
    NVMTLSubmissionPart *part = [NVMTLSubmissionPart new];
    part->waitEvent = event; part->value = value; [_parts addObject:part];
}
- (void)nvmtlRecordSignal:(id)event value:(uint64_t)value {
    if (!event || _committed || _recordingUnavailable) return;
    if (nvmtl_g79_on(NVMTL_G79_EV)) {
        if (!_g79Sig) _g79Sig = [NSMutableArray new];
        if (!_g79Promised) _g79Promised = [NSMutableArray new];
        [_g79Sig addObject:@[event, @(value)]]; [_g79Promised addObject:@[event, @(value)]];
        nvmtl_g79_count(G79C_SIGRIDE);
        return;
    }
    [self nvmtlSealPartWithSignal:event value:value restart:YES];
}
// Queues retire independently. Take one strong reference at a time and never
// sleep under the pump lock or wait on callbacks (which can be on this queue).
static void nvmtl_wait_earlier_writers(NVMTLCommandBuffer *cb) {
    uint64_t before = cb->_writeOrder;
    for (;;) {
        NVMTLCommandBuffer *writer = nil;
        nvmtl_cb_lock();
        for (NSUInteger i = nvmtl_pending_buffers.count; i > 0; i--) {
            NVMTLCommandBuffer *other = nvmtl_pending_buffers[i - 1];
            if (nvmtl_earlier_surface_writer(&cb->_dirtyMap, before, &other->_dirtyMap, other->_writeOrder)) {
                writer = other;
                break;
            }
        }
        nvmtl_cb_unlock();
        if (!writer) return;
        [writer->_completionCondition lock];
        while (!writer->_executionDone) [writer->_completionCondition wait];
        [writer->_completionCondition unlock];
        before = writer->_writeOrder;
    }
}
static char nvmtl_callback_queue_key;
// Called with the condition held. Handlers run in the order they were added; those of Core Graphics leave the row only when they must wait.
- (NSArray *)nvmtlScheduledHandlersInOrder {
    if (!_cgScheduledHandlers || _cgWait) return _scheduledHandlers;
    NSMutableArray *all = _scheduledHandlers ? [_scheduledHandlers mutableCopy] : [NSMutableArray new];
    [all insertObjects:_cgScheduledHandlers atIndexes:_cgOrder];
    _cgScheduledHandlers = nil;
    return all;
}
- (void)nvmtlDispatchHandlers:(NSArray *)handlers scheduled:(BOOL)scheduled afterWriters:(BOOL)afterWriters {
    if (!handlers.count) return;
    dispatch_queue_t order;
    dispatch_queue_t target;
    // the class, not the queue: apps may hold @synchronized(queue) while they wait for this command buffer
    @synchronized ([NVMTLCommandQueue class]) {
        if (!_queue->_callbackOrderQueue) {
            _queue->_callbackOrderQueue = dispatch_queue_create("com.nvmtl.command-callbacks",
                dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
            dispatch_queue_set_specific(_queue->_callbackOrderQueue, &nvmtl_callback_queue_key,
                                        (__bridge void *)_queue->_callbackOrderQueue, NULL);
        }
        order = _queue->_callbackOrderQueue;
        target = _queue->_completionQueue;
    }
    if (!_callbackGroup) _callbackGroup = dispatch_group_create();
    if (scheduled && !_scheduledGroup) _scheduledGroup = dispatch_group_create();
    dispatch_group_t cbGrp = _callbackGroup;
    dispatch_group_t schGrp = scheduled ? _scheduledGroup : nil;
    dispatch_group_t presGrp = (scheduled || afterWriters) ? nil : _presentGroup;
    for (NSUInteger i = 0; i < handlers.count; ++i) {
        dispatch_group_enter(cbGrp);
        if (schGrp) dispatch_group_enter(schGrp);
    }
    dispatch_async(order, ^{
        if (afterWriters) nvmtl_wait_earlier_writers(self);
        if (presGrp) dispatch_group_wait(presGrp, DISPATCH_TIME_FOREVER);
        void (^run)(void) = ^{
            for (MTLCommandBufferHandler handler in handlers) {
                handler(self);
                if (schGrp) dispatch_group_leave(schGrp);
                dispatch_group_leave(cbGrp);
            }
        };
        if (target) dispatch_sync(target, run);
        else run();
    });
}
static inline CFTimeInterval nvmtl_now_media_time(void) {
    return (CFTimeInterval)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}
- (void)nvmtlRecordKernelStart:(CFTimeInterval)t {
    [_completionCondition lock];
    if (_legacyKernelStart == 0.0) _legacyKernelStart = t;
    [_completionCondition unlock];
}
- (void)nvmtlRecordKernelEnd:(CFTimeInterval)t {
    [_completionCondition lock];
    if (_legacyKernelStart == 0.0) _legacyKernelStart = t;
    if (t >= _legacyKernelStart) _legacyKernelEnd = t;
    else if (_legacyKernelEnd < _legacyKernelStart) _legacyKernelEnd = _legacyKernelStart;
    [_completionCondition unlock];
}
- (void)nvmtlMarkScheduled {
    // Reservations order early presents even if an earlier buffer must present at completion.
    NVMTLQueueReservation *turn = nil;
    if (_uncappedHostPresent && _queue && nvmtl_async_commit_on()) {
        nvmtl_cb_lock();
        for (NVMTLQueueReservation *r in _queue->_reservations) {
            if (r == _reservation) { turn = r; break; }
            if (r->buffer && !atomic_load_explicit(&r->earlyQueued, memory_order_acquire)) break;
        }
        nvmtl_cb_unlock();
    }
    NSArray<dispatch_block_t> *earlyPresents = nil;
    dispatch_group_t earlyGrp = nil;
    NS_VALID_UNTIL_END_OF_SCOPE NSArray *called = nil;   // what a handler holds must not die under the lock: its dealloc may ask this buffer
    [_completionCondition lock];
    if (!_wasScheduled) {
        const CFTimeInterval now = nvmtl_now_media_time();
        if (_legacyKernelStart == 0.0) _legacyKernelStart = now;
        if (_legacyKernelEnd < _legacyKernelStart) _legacyKernelEnd = now;
        /* Uncapped CAMetalLayer (displaySyncEnabled=NO) early present (r74): once all parts are
         * foreign-marked in XGDR Selector 4 and submitted to GuC via pvkQueueSubmit, dispatch
         * [drawable present] onto com.nvmtl.present bounded by _presentInflight < 3 and
         * ewmaGpuMs <= 16.0 so CAImageQueue recycles the triple-buffer slot without a 5.4-6.1 ms
         * nextDrawable stall while WindowServer still waits on Selector 4 until GPU completion. */
        if (turn && !_deferPresent && !_cbError && _presentations.count > 0 &&
            nvmtl_async_commit_on() && !nvmtl_is_windowserver() &&
            nvmtl_vk_vendor() == 0x8086 && nvmtl_vk_foreign_surf_ready() &&
            atomic_load_explicit(&_queue->_ewmaGpuUs, memory_order_relaxed) <= 16000u) {
            int cur = atomic_load_explicit(&_queue->_presentInflight, memory_order_relaxed);
            while (cur < 3) {
                if (atomic_compare_exchange_weak_explicit(&_queue->_presentInflight, &cur, cur + 1,
                                                          memory_order_acq_rel, memory_order_relaxed)) {
                    earlyPresents = [_presentations copy];
                    [_presentations removeAllObjects];
                    earlyGrp = dispatch_group_create();
                    dispatch_group_enter(earlyGrp);
                    _presentGroup = earlyGrp;
                    __atomic_store_n(&_earlyPresentInflight, YES, __ATOMIC_RELEASE);
                    break;
                }
            }
        }
        if (earlyPresents && earlyGrp) {
            dispatch_async(nvmtl_present_queue(), ^{
                @autoreleasepool {
                    for (dispatch_block_t action in earlyPresents) action();
                }
                dispatch_group_leave(earlyGrp);
            });
            atomic_store_explicit(&turn->earlyQueued, YES, memory_order_release);
        }
        _wasScheduled = YES; _cbstatus = MTLCommandBufferStatusScheduled;
        called = [self nvmtlScheduledHandlersInOrder];
        [self nvmtlDispatchHandlers:called scheduled:YES afterWriters:NO];
        _scheduledHandlers = nil;
        [_completionCondition broadcast];
    }
    [_completionCondition unlock];
}
- (void)nvmtlCollectDeviceTiming:(nvk_cmdbuf *)commands {
    if (!_hostStartNs) _hostStartNs = commands->timing.host_before_ns;
    _hostEndNs = commands->timing.host_after_ns;
    if (!commands->timing.valid) { _gpuTimingInvalid = YES; return; }
    if (!_gpuTimingSeen) { _gpuTiming = commands->timing; _gpuTimingSeen = YES; }
    else {
        _gpuTiming.end_tick = commands->timing.end_tick;
        _gpuTiming.host_after_ns = commands->timing.host_after_ns;
    }
}
- (void)nvmtlFinishExecution:(NSError *)error {
    // <wtl>
    // The ahead pass can run on another thread (nvmtl_ahead_kick). Close the parts to it first, so it cannot submit a
    // part this loop has already passed: that part's fence and its in-flight slot would never come back.
    nvmtl_cb_lock(); _partsRetiring = YES; nvmtl_cb_unlock();
    // </wtl>
    for (NSUInteger i = _nextPart; i < _parts.count; i++) {
        NVMTLSubmissionPart *p = _parts[i];
        if (![p isKindOfClass:[NVMTLSubmissionPart class]]) continue;
        if (atomic_load_explicit(&p->submitting, memory_order_acquire)) {
            pthread_mutex_lock(&g_submitting_wait_mtx);
            while (atomic_load_explicit(&p->submitting, memory_order_acquire))
                pthread_cond_wait(&g_submitting_wait_cnd, &g_submitting_wait_mtx);
            pthread_mutex_unlock(&g_submitting_wait_mtx);
        }
        if (!p->inflight) {
            nvmtl_ws_part_foreign_release(p);
            if (p->countedAheadCopies) {
                nvmtl_cb_lock();
                if (p->countedAheadCopies) {
                    p->countedAheadCopies = NO;
                    for (NVMTLBuffer *buffer in p->copyInputs) {
                        if (buffer->_hostPtr && buffer->_aheadInflight > 0) buffer->_aheadInflight--;
                    }
                }
                nvmtl_cb_unlock();
            }
            nvmtl_lock_job_end(p);
            continue;
        }
        int result = nvmtl_gsub_finish(p);
        nvmtl_lock_job_end(p);
        if (p->countedAheadCopies) {
            nvmtl_cb_lock();
            if (p->countedAheadCopies) {
                p->countedAheadCopies = NO;
                for (NVMTLBuffer *buffer in p->copyInputs) {
                    if (buffer->_hostPtr && buffer->_aheadInflight > 0) buffer->_aheadInflight--;
                }
            }
            nvmtl_cb_unlock();
        }
        if (!result) [self nvmtlCollectDeviceTiming:&p->commands];
        else _gpuTimingInvalid = YES;
        if (result == -2) {
            nvmtl_cb_lock();
            if (!nvmtl_quarantined_parts) nvmtl_quarantined_parts = [NSMutableArray new];
            [nvmtl_quarantined_parts addObject:p];
            if (_surfUse) [nvmtl_quarantined_parts addObject:_surfUse];   // the GPU may still read them
            nvmtl_cb_unlock();
        }
    }
    double deviceStart = 0, deviceEnd = 0;
    if (!error && _gpuTimingSeen && !_gpuTimingInvalid) {
        if (nvmtl_vk_interval_seconds(&_gpuTiming, &deviceStart, &deviceEnd) == 0 &&
            _queue && deviceEnd >= deviceStart) {
            const double durUsD = (deviceEnd - deviceStart) * 1e6;
            const uint32_t sampleUs = durUsD >= (double)UINT32_MAX ? UINT32_MAX : (uint32_t)durUsD;
            const uint32_t prevUs = atomic_load_explicit(&_queue->_ewmaGpuUs, memory_order_relaxed);
            const uint32_t nextUs = prevUs ? ((prevUs * 7u + sampleUs) >> 3) : sampleUs;
            atomic_store_explicit(&_queue->_ewmaGpuUs, nextUs, memory_order_relaxed);
        }
    }
    if (!error && deviceEnd <= 0) {
        // No usable pair of clocks (after a wake, or under load): the time between submission and completion. A finished buffer never reports 0.
        if (!_hostEndNs) _hostEndNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (!_hostStartNs || _hostStartNs > _hostEndNs) _hostStartNs = _hostEndNs;
        deviceStart = _hostStartNs / 1e9; deviceEnd = _hostEndNs / 1e9;
    }
    nvmtl_ws_frame_diag(self, deviceStart, deviceEnd, _parts.count, error != nil);   // <wsmark>
    // Release foreign & WS surface holds before invoking deferred [drawable present] so WindowServer never
    // wakes up on a still-marked-pending synced drawable, and release any early-present inflight token now
    // that foreign marks are cleared (r73 / r74).
    nvmtl_surface_finish_writes(self);
    _surfUse = nil;
    if (__atomic_exchange_n(&_earlyPresentInflight, NO, __ATOMIC_ACQ_REL) && _queue) {
        atomic_fetch_sub_explicit(&_queue->_presentInflight, 1, memory_order_acq_rel);
    }
    NSArray<dispatch_block_t> *presents = nil;
    dispatch_group_t presentGrp = nil;
    const BOOL asyncPresent = nvmtl_async_commit_on();
    for (NSArray *r in _icbRanges)
        if (!error && memcmp((const uint8_t *)[(id<MTLBuffer>)r[0] contents] + [r[1] unsignedLongValue], [(NSData *)r[2] bytes], [(NSData *)r[2] length]))
            error = [NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                userInfo:@{ NSLocalizedDescriptionKey: [r[3] stringByAppendingString:@" was written after the commands were encoded; this is not supported"] }];
    _icbRanges = nil;
    [_completionCondition lock];
    if (!error && _presentations.count) {
        presents = [_presentations copy];
        if (asyncPresent) {
            presentGrp = dispatch_group_create();
            dispatch_group_enter(presentGrp);
            _presentGroup = presentGrp;
        }
    }
    [_presentations removeAllObjects];
    _present = nil;
    [_completionCondition unlock];
    if (presents.count) {
        if (asyncPresent && presentGrp) {
            dispatch_async(nvmtl_present_queue(), ^{
                @autoreleasepool {
                    for (dispatch_block_t action in presents) action();
                }
                dispatch_group_leave(presentGrp);
            });
        } else {
            for (dispatch_block_t action in presents) action();
        }
    }
    NS_VALID_UNTIL_END_OF_SCOPE NSArray *called = nil, *waited = nil;
    [_completionCondition lock];
    // A failed submission or an empty tail can finish without nvmtlMarkScheduled.
    if (!_wasScheduled) {
        _wasScheduled = YES;
        called = [self nvmtlScheduledHandlersInOrder];
        [self nvmtlDispatchHandlers:called scheduled:YES afterWriters:NO];
        _scheduledHandlers = nil;
    }
    _gpuStart = deviceStart; _gpuEnd = deviceEnd;
    if (_legacyKernelStart == 0.0) _legacyKernelStart = nvmtl_now_media_time();
    if (_legacyKernelEnd < _legacyKernelStart) _legacyKernelEnd = _legacyKernelStart;
    _cbError = error; _cbstatus = error ? MTLCommandBufferStatusError : MTLCommandBufferStatusCompleted;
    _executionDone = YES;
    if (_cgScheduledHandlers) {
        // Keep these out of the ordinary scheduled group. Completion still joins them.
        waited = _cgScheduledHandlers;
        [self nvmtlDispatchHandlers:waited scheduled:NO
            afterWriters:nvmtl_cg_waits_for_writes(YES, _cgWait, error != nil)];
        _cgScheduledHandlers = nil;
    }
    [_completionCondition broadcast];
    [_completionCondition unlock];
    nvmtl_cb_lock();
    [_parts removeAllObjects];
    // A late CG wait needs the IDs only while earlier writers can still be pending.
    if (!_cgWait || nvmtl_pending_buffers.firstObject == self) nvmtl_cb_dirty_map_free(&_dirtyMap);
    nvmtl_cb_unlock();
    // A finished command buffer lets go of everything only its GPU work needed: the setBytes ring and the scratch
    // buffers it filled, and any resources still listed on it. Apple's command buffers do the same. An app's
    // autorelease pool can keep thousands of finished command buffers alive during a long loop (Geekbench 7 does),
    // and holding these until the command buffer itself died filled VRAM until allocations were refused.
    [_scratch removeAllObjects]; _e78Ring = nil; _e78RingOff = 0; memset(_g79BRing, 0, sizeof _g79BRing);
    [(NVMTLResSet *)_resources removeAllObjects]; [_writeResources removeAllObjects]; [_stTwins removeAllObjects];
    // Applications may retain completed command buffers. Pending overwrite
    // bookkeeping must not keep their IOSurfaces and VRAM alive indefinitely.
    [_surfOverwrites removeAllObjects]; _surfOverwrites = nil; _surfCopied = nil;
    if (!error) nvmtl_res2_cb_done(self);
    [self nvmtlReleaseCapacity];
}
- (void)nvmtlFinishCallbacks {
    NS_VALID_UNTIL_END_OF_SCOPE NSArray *handlers = nil;
    [_completionCondition lock];
    // Detach under the registration lock so late additions get a separate list.
    handlers = _handlers; _handlers = nil;
    [self nvmtlDispatchHandlers:handlers scheduled:NO afterWriters:NO];
    _completionReady = YES;
    [_completionCondition broadcast]; [_completionCondition unlock];
}
static unsigned nvmtl_gsub_cap(void) {
    static int cap = -1;
    if (cap < 0) { const char *e = getenv("NVMTL_GSUB_INFLIGHT"); int v = e ? atoi(e) : (nvmtl_vk_vendor() == 0x8086 ? 128 : 16);
        const int hi = (nvmtl_vk_vendor() == 0x8086) ? 256 : 32;
        cap = v < 1 ? 1 : v > hi ? hi : v;
        nvlog("commit: G-SUB submit-ahead %s, at most %d parts in flight (NVMTL_GSUB_INFLIGHT=%s)",
              nvmtl_async_commit_on() && nvmtl_g79_on(NVMTL_G79_SUB) ? "ON" : "off", cap, e ? e : "unset"); }
    return (unsigned)cap;
}
static BOOL nvmtl_gsub_ahead_on(void) { return nvmtl_async_commit_on() && nvmtl_g79_on(NVMTL_G79_SUB) && nvmtl_gsub_cap(); }
static NSMapTable *nvmtl_evfold_submitted;
static _Atomic unsigned long long gEvFold, gEvFoldEmpty;
static BOOL nvmtl_evfold_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_EVFOLD"); on = !(e && e[0] == '0');
        nvlog("commit: sub1 EVFOLD %s - an event wait whose signal is already in the channel %s (NVMTL_EVFOLD=%s)",
              on ? "ON" : "off", on ? "is ordered by the channel, no CPU hold" : "is held until the CPU reads the signal", e ? e : "unset"); }
    return on;
}
static uint64_t nvmtl_evfold_promised(id event) {
    return event ? [[nvmtl_evfold_submitted objectForKey:event] unsignedLongLongValue] : 0;
}
static void nvmtl_evfold_promise(id event, uint64_t value) {
    if (!event || !nvmtl_evfold_on()) return;
    if (!nvmtl_evfold_submitted) nvmtl_evfold_submitted = [NSMapTable weakToStrongObjectsMapTable];
    if (value > nvmtl_evfold_promised(event)) [nvmtl_evfold_submitted setObject:@(value) forKey:event];
}
static BOOL nvmtl_part_has_cpu_writebacks(NVMTLSubmissionPart *part) {
    for (NVMTLBuffer *buffer in part->copyInputs) {
        if (buffer->_shadow.map) return YES;
    }
    for (NVMTLTexture *t in part->surfaces) {
        NVMTLTexture *r = t->_parent ? t->_parent : t;
        if (r->_surf && !(r->_hostImg || (r->_xescaleTiled && !r->_xescaleNeedsReadback))) return YES;
    }
    return NO;
}
static void nvmtl_evfold_promise_part(NVMTLSubmissionPart *part) {
    if (nvmtl_part_has_cpu_writebacks(part)) return;
    if (part->signalEvent) nvmtl_evfold_promise(part->signalEvent, part->value);
    for (NSArray *s in part->signals) nvmtl_evfold_promise(s[0], [s[1] unsignedLongLongValue]);
}
static void nvmtl_evfold_rollback_event(id event) {
    if (!event || !nvmtl_evfold_submitted) return;
    uint64_t actual = 0;
    if ([event respondsToSelector:@selector(signaledValue)]) {
        actual = ((uint64_t (*)(id, SEL))objc_msgSend)(event, @selector(signaledValue));
    }
    if (actual) [nvmtl_evfold_submitted setObject:@(actual) forKey:event];
    else [nvmtl_evfold_submitted removeObjectForKey:event];
}
static void nvmtl_evfold_unpromise_part(NVMTLSubmissionPart *part) {
    if (!nvmtl_evfold_submitted) return;
    if (part->signalEvent) nvmtl_evfold_rollback_event(part->signalEvent);
    for (NSArray *s in part->signals) nvmtl_evfold_rollback_event(s[0]);
}
static void nvmtl_evfold_census(_Atomic unsigned long long *c, const char *what) {
    const unsigned long long k = atomic_fetch_add(c, 1) + 1;
    if (!(k & (k - 1))) nvlog("commit: sub1 EVFOLD %llu %s", k, what);
}
static void nvmtl_gsub_census(void) {
    const unsigned long long k = atomic_load(&gsub_ahead);
    if (k & (k - 1)) return;
    uint64_t s[9]; nvmtl_vk_gsub_nvk_stats(s, 9);
    nvlog("commit: G-SUB %llu parts submitted ahead, peak %llu in flight | NVK %s submits %llu acquires %llu cpuwaits %llu slotwaits %llu fifowaits %llu deferred %llu reaped %llu waits %llu",
          k, (unsigned long long)atomic_load(&gsub_peak), s[0] == ~0ull ? "G-SUB ABSENT" : s[0] ? "async" : "SYNC (NVRM_ASYNC=0)",
          (unsigned long long)s[1], (unsigned long long)s[2], (unsigned long long)s[3], (unsigned long long)s[4],
          (unsigned long long)s[5], (unsigned long long)s[6], (unsigned long long)s[7], (unsigned long long)s[8]);
}
// A texture over a copy-backed buffer must refresh the same bytes as a direct
// buffer binding. Keep direct managed-buffer writeback and copy each backing once.
static NSArray<NVMTLBuffer *> *nvmtl_submission_copies(NSSet *resources, BOOL writtenOnly) {
    NSMutableSet<NVMTLBuffer *> *copies = nil;
    for (id resource in resources) {
        NVMTLBuffer *buffer = nil;
        if ([resource isKindOfClass:[NVMTLBuffer class]]) buffer = resource;
        else if ([resource isKindOfClass:[NVMTLTexture class]]) {
            NVMTLTexture *texture = resource;
            if (writtenOnly && !nvmtl_usage_wants_storage(texture->_usage) &&
                !(texture->_usage & MTLTextureUsageRenderTarget)) continue;
            buffer = texture->_backBuf ?: (texture->_parent ? texture->_parent->_backBuf : nil);
        }
        if (!buffer || (!buffer->_hostPtr && !buffer->_shadow.map)) continue;
        if (!copies) copies = [NSMutableSet new];
        [copies addObject:buffer];
    }
    return copies.allObjects;
}
static uint32_t nvmtl_submission_readonly_slots(NVMTLSubmissionPart *part) {
    return nvmtl_compute_readonly_slots_for_resources(part->resources, part->copyBindings.count);
}
static void nvmtl_prepare_submission_copies(NVMTLSubmissionPart *part) {
    if (part->copyInputsPrepared) return;
    // A sealed part's membership and its buffers' backing modes do not change.
    // The ahead pass can retry a held part many times: discover its upload
    // backings once, but refresh their bytes only when it actually submits.
    part->copyInputs = nvmtl_submission_copies(part->resources, NO);
    for (NVMTLBuffer *buffer in part->copyInputs) {
        if (buffer->_hostPtr) { part->hasHostCopies = YES; break; }
    }
    part->copyInputsPrepared = YES;
}
- (void)nvmtlDeferPresent {
    [_completionCondition lock];
    _deferPresent = YES;
    [_completionCondition unlock];
}
// A wait that the ahead pass left to the channel is over for the GPU's later work, but not yet for the CPU, which reads
// indirect commands. Called under nvmtl_cb_lock().
static BOOL nvmtl_folded_waits_open(NVMTLCommandQueue *q) {
    for (NSUInteger i = q->_foldedWaits.count; i-- > 0;) {
        NSArray *w = q->_foldedWaits[i];
        if (((uint64_t(*)(id,SEL))objc_msgSend)(w[0], @selector(signaledValue)) >= [w[1] unsignedLongLongValue]) [q->_foldedWaits removeObjectAtIndex:i];
    }
    return q->_foldedWaits.count > 0;
}
// Around the submission of a part: from now on a later one makes no level that this one writes; the levels it asks for come after it.
static void nvmtl_mips_submitting(NVMTLSubmissionPart *part) { for (NVMTLTexture *t in part->mipWrites) t->_mipsWritten = YES; part->mipWrites = nil; }
static void nvmtl_mips_submitted(NVMTLSubmissionPart *part) { for (NVMTLTexture *t in part->mipFills) nvmtl_mips_owe(t); part->mipFills = nil; }
// Always called with g_ahead_submit_mtx held (and WITHOUT nvmtl_cb_lock()).
static BOOL nvmtl_submit_ahead_cb(NVMTLCommandBuffer *cb) {
    for (;;) {
        NVMTLSubmissionPart *part = nil;
        nvmtl_inflight *f = NULL;
        int decision = 0; /* 0 = submit, 1 = return NO, 2 = return YES, 3 = continue */
        nvmtl_cb_lock();
        // a commit still putting its kernel marks in (nvmtlSubmitWithEvents) must not reach the GPU before them
        if (cb->_executionDone || cb->_partsRetiring || cb->_cbError || !cb->_committed || cb->_commitMarking) {
            decision = 1;
        } else {
            if (cb->_nextSubmit < cb->_nextPart) cb->_nextSubmit = cb->_nextPart;
            if (cb->_nextSubmit >= cb->_parts.count) {
                decision = 2;
            } else if (atomic_load(&gsub_inflight) >= nvmtl_gsub_cap()) {
                decision = 1;
            } else {
                part = cb->_parts[cb->_nextSubmit];
                if (![part isKindOfClass:[NVMTLSubmissionPart class]]) {
                    decision = 1;
                } else if (part->claimed || atomic_load_explicit(&part->submitting, memory_order_acquire)) {
                    decision = 1;
                } else if (part->waitEvent) {
                    const uint64_t haveEv = [part->waitEvent respondsToSelector:@selector(signaledValue)]
                        ? ((uint64_t(*)(id,SEL))objc_msgSend)(part->waitEvent, @selector(signaledValue)) : 0ull;
                    if (haveEv < part->value && (!nvmtl_evfold_on() || nvmtl_evfold_promised(part->waitEvent) < part->value)) {
                        decision = 1;
                    } else {
                        if (haveEv < part->value && cb->_queue) {
                            if (cb->_queue->_foldedWaits.count > 16) (void)nvmtl_folded_waits_open(cb->_queue);
                            if (!cb->_queue->_foldedWaits) cb->_queue->_foldedWaits = [NSMutableArray new];
                            [cb->_queue->_foldedWaits addObject:@[part->waitEvent, @(part->value)]];
                        }
                        part->waitFolded = YES; cb->_nextSubmit++; nvmtl_evfold_census(&gEvFold, "event waits ordered by the channel (no CPU hold)");
                        decision = 3;
                    }
                } else if (!part->commands.cb || part->commands.counter_recording) {
                    // Counter writes must finish CPU conversion before later parts can read them.
                    decision = 1;
                } else if (!part->encoders && !part->resources.count && !part->surfaces.count && !part->scratch.count && nvmtl_skip_empty_on()) {
                    if (!nvmtl_evfold_on() || cb->_nextSubmit + 1 >= cb->_parts.count) {
                        decision = 1;
                    } else {
                        const CFTimeInterval kNow = nvmtl_now_media_time();
                        [cb nvmtlRecordKernelStart:kNow];
                        [cb nvmtlRecordKernelEnd:kNow];
                        /* Do NOT call nvmtlMarkScheduled on intermediate empty part (r70 G4):
                         * later wait-event / render parts of cb are still unsubmitted. */
                        nvmtl_vk_cmd_abandon(&part->commands);
                        part->aheadEmpty = YES; cb->_nextSubmit++;
                        nvmtl_evfold_promise_part(part);
                        nvmtl_evfold_census(&gEvFoldEmpty, "empty split parts retired by the ahead pass");
                        decision = 3;
                    }
                } else {
                    nvmtl_prepare_submission_copies(part);
                    static int hold = -1;
                    if (hold < 0) {
                        const char *e = getenv("NVMTL_GSUB_HOSTPTR_LIFT");
                        const int intel = nvmtl_vk_vendor() == 0x8086;
                        hold = e ? ((e[0] && e[0] != '0') ? 0 : 1) : (intel ? 0 : 1);
                    }
                    if (hold && part->hasHostCopies) {
                        decision = 1;
                    } else if (!hold && part->hasHostCopies) {
                        /* Do not submit part N+1 ahead while an earlier ahead-submitted part still
                         * references the same mutable host-backed buffer (prevents sync_in clobbering
                         * GPU reads/writes before part N's sync_out). */
                        for (NVMTLBuffer *buffer in part->copyInputs) {
                            if (!buffer->_hostPtr) continue;
                            os_unfair_lock_lock(&buffer->_hostSyncLock);
                            const BOOL immutable = buffer->_hostImmutable;
                            os_unfair_lock_unlock(&buffer->_hostSyncLock);
                            if (!immutable && buffer->_aheadInflight > 0) { decision = 1; break; }
                        }
                    }
                    if (nvmtl_images_busy(cb, part)) decision = 1;
                    if (decision == 0) {
                        f = nvmtl_vk_inflight_new();
                        if (!f) {
                            decision = 1;
                        } else {
                            if (part->hasHostCopies) {
                                for (NVMTLBuffer *buffer in part->copyInputs) {
                                    if (buffer->_hostPtr) buffer->_aheadInflight++;
                                }
                                part->countedAheadCopies = YES;
                            }
                            atomic_store_explicit(&part->submitting, 1, memory_order_release);
                        }
                    }
                }
            }
        }
        nvmtl_cb_unlock();
        if (decision == 1) return NO;
        if (decision == 2) return YES;
        if (decision == 3) continue;

        // Host copies and kernel execbuf ioctl run OUTSIDE nvmtl_cb_lock so [cb commit] never stalls.
        // Mark Scheduled only AFTER pvkQueueSubmit succeeds on the final part so CAMetalLayer / clients never observe
        // Scheduled before the batch actually enters the kernel DRM queue.
        for (NVMTLBuffer *buffer in part->copyInputs) nvmtl_buffer_sync_in(buffer);
        const BOOL needForeignWait = (part->nSampledForeign > 0) ||
            (part->surfaces.count > 0 && !cb->_allPartsForeignMarked &&
             !nvmtl_is_windowserver() && nvmtl_vk_vendor() == 0x8086);
        if (needForeignWait) {
            /* Release g_ahead_submit_mtx across blocking Selector 4 waits so other Metal queues
             * submit to GuC without stalling; part->submitting==1 preserves FIFO on this queue (r73).
             * Lock order: wait on foreign inputs BEFORE publishing foreignInputsReady & marking outputs (P1-A/P1-B). */
            atomic_store_explicit(&g_ahead_running, 0, memory_order_seq_cst);
            pthread_mutex_unlock(&g_ahead_submit_mtx);
            BOOL inputOk = YES;
            if (part->nSampledForeign > 0)
                inputOk = nvmtl_ws_part_foreign_wait_and_acquire(part);
            nvmtl_cb_lock();
            atomic_store_explicit(&part->foreignInputsReady, 1, memory_order_release);
            nvmtl_cb_unlock();
            const BOOL outputOk = nvmtl_foreign_mark_part_if_needed(cb, part);
            if (!outputOk || !inputOk) {
                [cb nvmtlDeferPresent];
            }
            pthread_mutex_lock(&g_ahead_submit_mtx);
            atomic_store_explicit(&g_ahead_running, 1, memory_order_seq_cst);
        } else {
            atomic_store_explicit(&part->foreignInputsReady, 1, memory_order_release);
        }
        [cb nvmtlRecordKernelStart:nvmtl_now_media_time()];
        nvmtl_mips_submitting(part);
        nvmtl_lock_job_start(cb, part);
        const int r = nvmtl_images_submitting(cb, part) ?: nvmtl_vk_submit_begin(&part->commands, f);
        if (!r) { nvmtl_mips_submitted(part); [cb nvmtlRecordKernelEnd:nvmtl_now_media_time()]; }
        else { nvmtl_ws_part_foreign_release(part); nvmtl_lock_job_end(part); }

        BOOL failed = NO, markSched = NO;
        nvmtl_cb_lock();
        cb->_nextSubmit++;
        if (r) {
            nvmtl_vk_inflight_free(f);
            part->aheadFailed = r;
            if (part->countedAheadCopies) {
                part->countedAheadCopies = NO;
                for (NVMTLBuffer *buffer in part->copyInputs) {
                    if (buffer->_hostPtr && buffer->_aheadInflight > 0) buffer->_aheadInflight--;
                }
            }
            failed = YES;
        } else {
            part->inflight = f;
            part->submittedNs = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
            nvmtl_evfold_promise_part(part);
            markSched = (cb->_nextSubmit >= cb->_parts.count);
            const unsigned long long n = atomic_fetch_add(&gsub_inflight, 1) + 1;
            if (n > atomic_load(&gsub_peak)) atomic_store(&gsub_peak, n);
            atomic_fetch_add(&gsub_ahead, 1);
            nvmtl_gsub_census();
        }
        ++nvmtl_pump_generation;
        nvmtl_cb_unlock();
        pthread_mutex_lock(&g_submitting_wait_mtx);
        atomic_store_explicit(&part->submitting, 0, memory_order_release);
        pthread_cond_broadcast(&g_submitting_wait_cnd);
        pthread_mutex_unlock(&g_submitting_wait_mtx);
        if (markSched) [cb nvmtlMarkScheduled];
        if (failed) return NO;
    }
}
static void nvmtl_gsub_ahead_pass1(void);
static void nvmtl_ahead_kick(void);
/* Non-blocking Dekker handoff drain loop for submit-ahead (r56):
 * Eliminates 100% of __psynch_mutexwait stalls on nvmtl.ahead & WindowServer main thread
 * while guaranteeing zero lost wakeups across concurrent commits and completions. */
static void nvmtl_gsub_ahead_drain_locked(void) {
    for (;;) {
        atomic_store_explicit(&g_ahead_running, 1, memory_order_seq_cst);
        for (;;) {
            atomic_store_explicit(&g_ahead_rescan, 0, memory_order_seq_cst);
            for (int round = 0; round < 64; round++) {
                const unsigned long long before = atomic_load(&gEvFold);
                nvmtl_gsub_ahead_pass1();
                if (atomic_load(&gEvFold) == before) break;
            }
            if (atomic_load_explicit(&g_ahead_rescan, memory_order_seq_cst) == 0) break;
        }
        atomic_store_explicit(&g_ahead_running, 0, memory_order_seq_cst);
        pthread_mutex_unlock(&g_ahead_submit_mtx);
        if (atomic_load_explicit(&g_ahead_rescan, memory_order_seq_cst) == 0) break;
        if (pthread_mutex_trylock(&g_ahead_submit_mtx) != 0) break;
    }
}
static void nvmtl_gsub_ahead_try_run(void) {
    atomic_store_explicit(&g_ahead_rescan, 1, memory_order_seq_cst);
    if (pthread_mutex_trylock(&g_ahead_submit_mtx) != 0) return;
    nvmtl_gsub_ahead_drain_locked();
}
static void nvmtl_gsub_ahead_try_or_kick(void) {
    atomic_store_explicit(&g_ahead_rescan, 1, memory_order_seq_cst);
    if (pthread_mutex_trylock(&g_ahead_submit_mtx) != 0) {
        if (atomic_load_explicit(&g_ahead_running, memory_order_seq_cst) == 0)
            nvmtl_ahead_kick();
        return;
    }
    nvmtl_gsub_ahead_drain_locked();
}
// Coalesce up to 8 consecutive single/final-part ready CBs on one queue into a single
// nvmtl_vk_submit_begin_batch -> pvkQueueSubmit call (r74: commitAndHold & multi-CB commit bursts).
// Falls back seamlessly to nvmtl_submit_ahead_cb for multi-part, event-folded, or foreign-waiting CBs.
static void nvmtl_submit_ahead_queue_chain(NSArray<NVMTLCommandBuffer *> *cbs) {
    const NSUInteger total = cbs.count;
    NSUInteger idx = 0;
    const BOOL isWs = nvmtl_is_windowserver();
    const BOOL isIntel = nvmtl_vk_vendor() == 0x8086;
    static int hold = -1;
    if (hold < 0) {
        const char *e = getenv("NVMTL_GSUB_HOSTPTR_LIFT");
        hold = e ? ((e[0] && e[0] != '0') ? 0 : 1) : (isIntel ? 0 : 1);
    }
    while (idx < total) {
        NVMTLCommandBuffer *batchCb[8];
        NVMTLSubmissionPart *batchPart[8];
        nvk_cmdbuf *batchCmd[8];
        nvmtl_inflight *batchInf[8];
        uint32_t batchN = 0;
        BOOL fallbackSingle = NO;
        BOOL stopQueue = NO;

        nvmtl_cb_lock();
        const unsigned cap = nvmtl_gsub_cap();
        while (idx < total && batchN < 8u) {
            if (atomic_load(&gsub_inflight) + batchN >= cap) { stopQueue = (batchN == 0); break; }
            NVMTLCommandBuffer *cb = cbs[idx];
            if (cb->_executionDone || cb->_partsRetiring || cb->_cbError || !cb->_committed || cb->_commitMarking) {
                stopQueue = (batchN == 0);
                break;
            }
            if (cb->_nextSubmit < cb->_nextPart) cb->_nextSubmit = cb->_nextPart;
            if (cb->_nextSubmit >= cb->_parts.count) { idx++; continue; }
            if (cb->_nextSubmit + 1u < cb->_parts.count) { fallbackSingle = (batchN == 0); break; }
            NVMTLSubmissionPart *part = cb->_parts[cb->_nextSubmit];
            if (![part isKindOfClass:[NVMTLSubmissionPart class]] ||
                part->claimed || atomic_load_explicit(&part->submitting, memory_order_acquire) ||
                part->waitEvent || !part->commands.cb || part->commands.counter_recording) {
                fallbackSingle = (batchN == 0);
                break;
            }
            const BOOL needForeign = (part->nSampledForeign > 0) ||
                (part->surfaces.count > 0 && !cb->_allPartsForeignMarked && !isWs && isIntel);
            if (needForeign) { fallbackSingle = (batchN == 0); break; }

            nvmtl_prepare_submission_copies(part);
            if (hold && part->hasHostCopies) { stopQueue = (batchN == 0); break; }
            BOOL hostBusy = NO;
            if (!hold && part->hasHostCopies) {
                for (NVMTLBuffer *buffer in part->copyInputs) {
                    if (!buffer->_hostPtr) continue;
                    os_unfair_lock_lock(&buffer->_hostSyncLock);
                    const BOOL immutable = buffer->_hostImmutable;
                    os_unfair_lock_unlock(&buffer->_hostSyncLock);
                    if (!immutable && buffer->_aheadInflight > 0) { hostBusy = YES; break; }
                }
            }
            hostBusy |= nvmtl_images_busy(cb, part);
            for (uint32_t k = 0; k < batchN && !hostBusy; k++) hostBusy = nvmtl_images_behind(batchPart[k], cb, part);
            if (hostBusy) { stopQueue = (batchN == 0); break; }
            nvmtl_inflight *f = nvmtl_vk_inflight_new();
            if (!f) { stopQueue = (batchN == 0); break; }
            if (part->hasHostCopies) {
                for (NVMTLBuffer *buffer in part->copyInputs) {
                    if (buffer->_hostPtr) buffer->_aheadInflight++;
                }
                part->countedAheadCopies = YES;
            }
            atomic_store_explicit(&part->submitting, 1, memory_order_release);
            batchCb[batchN] = cb;
            batchPart[batchN] = part;
            batchCmd[batchN] = &part->commands;
            batchInf[batchN] = f;
            batchN++;
            idx++;
            if (part->mipFills) break;   // due before the next command buffer
        }
        nvmtl_cb_unlock();

        if (batchN > 0) {
            int copied = 0;
            for (uint32_t k = 0; k < batchN; k++) {
                for (NVMTLBuffer *buffer in batchPart[k]->copyInputs) nvmtl_buffer_sync_in(buffer);
                nvmtl_mips_submitting(batchPart[k]);
                nvmtl_lock_job_start(batchCb[k], batchPart[k]);
                copied = copied ?: nvmtl_images_submitting(batchCb[k], batchPart[k]);
                atomic_store_explicit(&batchPart[k]->foreignInputsReady, 1, memory_order_release);
            }
            const CFTimeInterval tStart = nvmtl_now_media_time();
            for (uint32_t k = 0; k < batchN; k++) [batchCb[k] nvmtlRecordKernelStart:tStart];
            const int r = copied ? copied : (batchN == 1u)
                ? nvmtl_vk_submit_begin(batchCmd[0], batchInf[0])
                : nvmtl_vk_submit_begin_batch(batchCmd, batchInf, batchN);
            const CFTimeInterval tEnd = !r ? nvmtl_now_media_time() : tStart;
            if (!r) {
                nvmtl_mips_submitted(batchPart[batchN - 1]);
                for (uint32_t k = 0; k < batchN; k++) [batchCb[k] nvmtlRecordKernelEnd:tEnd];
            } else for (uint32_t k = 0; k < batchN; k++) nvmtl_lock_job_end(batchPart[k]);
            BOOL markSched[8] = { NO };
            BOOL anyFailed = (r != 0);
            const uint64_t subNs = !r ? clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) : 0ull;
            nvmtl_cb_lock();
            for (uint32_t k = 0; k < batchN; k++) {
                NVMTLCommandBuffer *cb = batchCb[k];
                NVMTLSubmissionPart *part = batchPart[k];
                nvmtl_inflight *f = batchInf[k];
                cb->_nextSubmit++;
                if (r) {
                    nvmtl_vk_inflight_free(f);
                    part->aheadFailed = r;
                    if (part->countedAheadCopies) {
                        part->countedAheadCopies = NO;
                        for (NVMTLBuffer *buffer in part->copyInputs) {
                            if (buffer->_hostPtr && buffer->_aheadInflight > 0) buffer->_aheadInflight--;
                        }
                    }
                } else {
                    part->inflight = f;
                    part->submittedNs = subNs;
                    nvmtl_evfold_promise_part(part);
                    markSched[k] = (cb->_nextSubmit >= cb->_parts.count);
                    const unsigned long long n = atomic_fetch_add(&gsub_inflight, 1) + 1;
                    if (n > atomic_load(&gsub_peak)) atomic_store(&gsub_peak, n);
                    atomic_fetch_add(&gsub_ahead, 1);
                    nvmtl_gsub_census();
                }
            }
            ++nvmtl_pump_generation;
            nvmtl_cb_unlock();
            pthread_mutex_lock(&g_submitting_wait_mtx);
            for (uint32_t k = 0; k < batchN; k++) {
                atomic_store_explicit(&batchPart[k]->submitting, 0, memory_order_release);
            }
            pthread_cond_broadcast(&g_submitting_wait_cnd);
            pthread_mutex_unlock(&g_submitting_wait_mtx);
            for (uint32_t k = 0; k < batchN; k++) {
                if (markSched[k]) [batchCb[k] nvmtlMarkScheduled];
            }
            if (anyFailed) break;
            continue;
        }
        if (stopQueue) break;
        if (fallbackSingle) {
            if (!nvmtl_submit_ahead_cb(cbs[idx])) break;
            idx++;
            continue;
        }
        break;
    }
}

static void nvmtl_gsub_ahead_pass1(void) {
    nvmtl_cb_lock();
    if (!nvmtl_pending_buffers.count) {
        nvmtl_cb_unlock();
        return;
    }
    NSMutableArray *queueChains = [NSMutableArray new];
    NSMutableArray<NVMTLCommandQueue *> *queueOrder = [NSMutableArray new];
    for (NVMTLCommandBuffer *cb in nvmtl_pending_buffers) {
        NVMTLCommandQueue *q = cb->_queue;
        if (!q || [queueOrder containsObject:q]) continue;
        [queueOrder addObject:q];
        NSMutableArray *cbs = [NSMutableArray new];
        for (NVMTLQueueReservation *r in q->_reservations) {
            NVMTLCommandBuffer *b = r->buffer;
            if (b) [cbs addObject:b];
        }
        if (cbs.count) [queueChains addObject:cbs];
        else [queueOrder removeLastObject];
    }
    nvmtl_cb_unlock();
    const NSUInteger nq = queueChains.count;
    if (nq > 1) {
        /* Submit higher-GPU-priority Metal queues (lower _gpuPriority rank) first (r56). */
        for (NSUInteger i = 1; i < nq; i++) {
            NVMTLCommandQueue *qi = queueOrder[i];
            NSArray *ci = queueChains[i];
            const uint32_t ri = nvmtl_mtl_gpu_priority_rank(qi->_hasGpuPriority ? qi->_gpuPriority : 1u);
            NSUInteger j = i;
            while (j > 0) {
                NVMTLCommandQueue *qp = queueOrder[j - 1];
                const uint32_t rp = nvmtl_mtl_gpu_priority_rank(qp->_hasGpuPriority ? qp->_gpuPriority : 1u);
                if (rp <= ri) break;
                queueOrder[j] = qp;
                queueChains[j] = queueChains[j - 1];
                j--;
            }
            queueOrder[j] = qi;
            queueChains[j] = ci;
        }
    }
    for (NSArray *cbs in queueChains) {
        nvmtl_submit_ahead_queue_chain(cbs);
    }
}
// Returns: 1 = advanced/progress, 0 = not ready (e.g. unmet waitEvent),
// -1 = skipped because part->submitting!=0 (non-blocking Phase 3),
// -2 = skipped because part->inflight is fresh & unsignaled (non-blocking Phase 3, P1-2).
- (int)nvmtlAdvancePartAllowBlocking:(BOOL)allowBlocking nowNs:(uint64_t)nowNs {
    if (_executionDone) return 0;
    if (_cbError) { [self nvmtlFinishExecution:_cbError]; return 1; }
    if (_nextPart >= _parts.count) { [self nvmtlFinishExecution:nil]; return 1; }
    NVMTLSubmissionPart *part = _parts[_nextPart];
    if (part->icbRun) {
        nvmtl_cb_lock(); const BOOL open = nvmtl_folded_waits_open(_queue); nvmtl_cb_unlock();
        if (open && !nvmtl_vk_device_removed()) return 0;
        NSError *e = open ? nvmtl_device_removed_error() : [self nvmtlIcbDue];
        if (e) [self nvmtlFinishExecution:e];
        else if (nvmtl_gsub_ahead_on()) nvmtl_gsub_ahead_try_or_kick();
        return 1;
    }
    BOOL ahead = NO;   // claimed atomically under nvmtl_cb_lock() (P1-2)
    for (;;) {
        BOOL waitSubmitting = NO;
        nvmtl_cb_lock();
        if (atomic_load_explicit(&part->submitting, memory_order_acquire)) {
            if (!allowBlocking) {
                nvmtl_cb_unlock();
                return -1;
            }
            waitSubmitting = YES;
        } else if (!allowBlocking && part->inflight &&
                   !(part->submittedNs && nowNs > part->submittedNs && (nowNs - part->submittedNs) >= 2000000000ull)) {
            nvmtl_cb_unlock();
            return -2;
        } else {
            ahead = part->inflight || part->aheadFailed;
            part->claimed = YES;
        }
        nvmtl_cb_unlock();
        if (!waitSubmitting) break;
        pthread_mutex_lock(&g_submitting_wait_mtx);
        while (atomic_load_explicit(&part->submitting, memory_order_acquire))
            pthread_cond_wait(&g_submitting_wait_cnd, &g_submitting_wait_mtx);
        pthread_mutex_unlock(&g_submitting_wait_mtx);
    }
    if (part->waitEvent && !ahead && !part->waitFolded) {
        if (![part->waitEvent respondsToSelector:@selector(signaledValue)]) {
            [self nvmtlFinishExecution:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                userInfo:@{NSLocalizedDescriptionKey:@"Cannot wait on an event from another backend"}]];
            return YES;
        }
        uint64_t have = ((uint64_t(*)(id,SEL))objc_msgSend)(part->waitEvent,@selector(signaledValue));
        if (have < part->value) {
            // A lost device can no longer deliver the promised signal.
            if (nvmtl_vk_device_removed()) { [self nvmtlFinishExecution:nvmtl_device_removed_error()]; return YES; }
            nvmtl_cb_lock(); part->claimed = NO; nvmtl_cb_unlock();
            return NO;
        }
    }
    if (!ahead && part->commands.cb && nvmtl_images_busy(self, part)) { nvmtl_cb_lock(); part->claimed = NO; nvmtl_cb_unlock(); return 0; }
    if (!ahead && part->commands.cb && !part->encoders && !part->resources.count && !part->surfaces.count && !part->scratch.count && nvmtl_skip_empty_on()) {
        const CFTimeInterval kNow = nvmtl_now_media_time();
        [self nvmtlRecordKernelStart:kNow];
        [self nvmtlRecordKernelEnd:kNow];
        if (_nextPart + 1 >= _parts.count) [self nvmtlMarkScheduled];
        nvmtl_vk_cmd_abandon(&part->commands);
        const unsigned long long k = atomic_fetch_add(&gSkipEmpty, 1);
        if (!k || ((k + 1) & 0xFFF) == 0) nvlog("commit: %llu empty submission parts NOT submitted (no encoder, no resources) - each WAS a full submit + wait", k + 1);
    }
    if (part->commands.cb || ahead) {
        if (part->inflight && _nextPart + 1 >= _parts.count) [self nvmtlMarkScheduled];
        int result;
        if (part->inflight) result = nvmtl_gsub_finish(part);
        else if (part->aheadFailed) result = part->aheadFailed;
        else {
            nvmtl_prepare_submission_copies(part);
            for (NVMTLBuffer *buffer in part->copyInputs) nvmtl_buffer_sync_in(buffer);
            /* Lock order (r73 / P1-A / P1-B): wait on foreign inputs BEFORE marking foreign outputs. */
            BOOL inputOk = YES;
            if (part->nSampledForeign > 0)
                inputOk = nvmtl_ws_part_foreign_wait_and_acquire(part);
            nvmtl_cb_lock();
            atomic_store_explicit(&part->foreignInputsReady, 1, memory_order_release);
            nvmtl_cb_unlock();
            const BOOL outputOk = nvmtl_foreign_mark_part_if_needed(self, part);
            if (!outputOk || !inputOk) {
                [self nvmtlDeferPresent];
            }
            const CFTimeInterval kSubmit = nvmtl_now_media_time();
            [self nvmtlRecordKernelStart:kSubmit];
            [self nvmtlRecordKernelEnd:kSubmit];
            nvmtl_mips_submitting(part);
            nvmtl_lock_job_start(self, part);
            result = nvmtl_images_submitting(self, part) ?: nvmtl_vk_submit_wait(&part->commands);
            if (!result) nvmtl_mips_submitted(part);
            nvmtl_ws_part_foreign_release(part);
        }
        if (result == 0 && _nextPart + 1 >= _parts.count) [self nvmtlMarkScheduled];
        if (result == -2) {
            nvmtl_cb_lock();
            if (!nvmtl_quarantined_parts) nvmtl_quarantined_parts = [NSMutableArray new];
            [nvmtl_quarantined_parts addObject:part];
            if (_surfUse) [nvmtl_quarantined_parts addObject:_surfUse];   // the GPU may still read them
            nvmtl_cb_unlock();
        }
        if (result == 0) [self nvmtlCollectDeviceTiming:&part->commands];
        BOOL published = result == 0;
        if (published) {
            // the GPU has finished this part: its surfaces' kernel marks are released (nvmtl_ws_part_landed) before the
            // surface work below, which takes the surface's own lock
            NSMutableArray *settled = [NSMutableArray new];
            NSArray *toPublish = nvmtl_ws_part_landed(self, _nextPart, settled);
            BOOL wsEarlyZeroCopyRelease = NO;
            if (nvmtl_is_windowserver() && nvmtl_vk_vendor() == 0x8086 && toPublish.count > 0) {
                wsEarlyZeroCopyRelease = YES;
                for (NVMTLTexture *texture in toPublish) {
                    NVMTLTexture *r = texture->_parent ? texture->_parent : texture;
                    if (r->_surf && !r->_hostImg && !(r->_xescaleTiled && !r->_xescaleNeedsReadback)) {
                        wsEarlyZeroCopyRelease = NO;
                        break;
                    }
                }
            }
            if (wsEarlyZeroCopyRelease) {
                /* GPU fence already completed and all surfaces in this part are zero-copy:
                 * release xeflip's surface_gpu_waits BEFORE IOSurfaceLock(AvoidSync) seed bumps (r53). */
                nvmtl_ws_part_release_after_out(self, _nextPart, settled);
            }
            BOOL clientEarlyZeroCopyForeignRelease = NO;
            if (!nvmtl_is_windowserver() && nvmtl_vk_vendor() == 0x8086 && toPublish.count > 0 &&
                __atomic_load_n(&_nForeignMarked, __ATOMIC_ACQUIRE) > 0u) {
                clientEarlyZeroCopyForeignRelease = YES;
                for (NVMTLTexture *texture in toPublish) {
                    NVMTLTexture *r = texture->_parent ? texture->_parent : texture;
                    if (r->_surf && !r->_hostImg) {
                        clientEarlyZeroCopyForeignRelease = NO;
                        break;
                    }
                }
            }
            if (clientEarlyZeroCopyForeignRelease) {
                /* GPU fence already completed and all client surfaces in this part are zero-copy _hostImg:
                 * release foreign holds BEFORE IOSurfaceLock(AvoidSync) seed bumps so WindowServer wakes immediately (r73). */
                for (NVMTLTexture *texture in toPublish) {
                    NVMTLTexture *r = texture->_parent ? texture->_parent : texture;
                    if (r->_surf) nvmtl_vk_image_upload_barrier(&r->_i);
                }
                nvmtl_foreign_part_release_after_out(self, _nextPart);
            }
            /* Deduplicate IOSurfaceLock/Unlock(kIOSurfaceLockAvoidSync) seed bumps per unique root IOSurfaceID
             * per command buffer (r56): multi-plane (NV12/P010) and multi-part CBs bump each IOSurface at most once. */
            const int isWsProc = nvmtl_is_windowserver() ? 1 : 0;
            const int partSignals = (part->signalEvent != nil || part->signals.count > 0) ? 1 : 0;
            const int hasLaterParts = (_nextPart + 1 < _parts.count) ? 1 : 0;
            uint32_t bumpedSids[32];
            uint32_t bumpedSeeds[32];
            uint32_t nBumpedSids = 0u;
            for (NVMTLTexture *texture in toPublish) {
                NVMTLTexture *r = texture->_parent ? texture->_parent : texture;
                const BOOL isZeroCopy = r->_surf && (r->_hostImg || (r->_xescaleTiled && !r->_xescaleNeedsReadback));
                if (isZeroCopy) {
                    const uint32_t sid = r->_surfSid ? r->_surfSid : (r->_surfSid = (uint32_t)IOSurfaceGetID(r->_surf));
                    int alreadyBumpedIdx = -1;
                    for (uint32_t bi = 0u; bi < nBumpedSids; bi++) {
                        if (bumpedSids[bi] == sid && sid != 0u) { alreadyBumpedIdx = (int)bi; break; }
                    }
                    if (alreadyBumpedIdx >= 0) {
                        [texture nvmtlSurfaceOutRecordSeed:bumpedSeeds[alreadyBumpedIdx]];
                        continue;
                    }
                    int hasLaterSameSid = 0;
                    if (hasLaterParts && !partSignals && sid != 0u) {
                        for (NSUInteger pi = _nextPart + 1; pi < _parts.count && !hasLaterSameSid; pi++) {
                            NVMTLSubmissionPart *np = _parts[pi];
                            if (![np isKindOfClass:[NVMTLSubmissionPart class]]) continue;
                            for (NVMTLTexture *other in np->surfaces) {
                                NVMTLTexture *oroot = other->_parent ? other->_parent : other;
                                if (!oroot->_surf) continue;
                                const uint32_t osid = oroot->_surfSid ? oroot->_surfSid : (oroot->_surfSid = (uint32_t)IOSurfaceGetID(oroot->_surf));
                                if (osid == sid) { hasLaterSameSid = 1; break; }
                            }
                        }
                    }
                    static int drawSeedEnv = -1;
                    if (drawSeedEnv < 0) {
                        const char *e = getenv("NVMTL_DRAWABLE_SEED");
                        drawSeedEnv = (e && *e && *e != '0') ? 1 : 0;
                    }
                    const int skipDrawableSeed = nvmtl_client_drawable_skip_seed_bump(
                        drawSeedEnv, isWsProc, r->_hostImg ? 1 : 0, r->_isDrawable ? 1 : 0, r->_fbo ? 1 : 0);
                    const int shouldBump = nvmtl_zero_copy_should_bump_seed(
                        skipDrawableSeed, r->_wsInternalCompanion ? 1 : 0, isWsProc,
                        r->_xescaleTiled ? 1 : 0, r->_xescaleNeedsReadback ? 1 : 0,
                        r->_wsScanoutPinned ? 1 : 0, hasLaterSameSid, partSignals);
                    uint32_t outSeed = 0u;
                    const uint32_t prevN = nBumpedSids;
                    if (![texture nvmtlSurfaceOutDirtied:NO bumpSeed:(shouldBump != 0) outSeed:&outSeed]) published = NO;
                    else if (shouldBump && sid != 0u &&
                             nvmtl_seed_dedup_try_mark(bumpedSids, &nBumpedSids, 32u, sid) &&
                             nBumpedSids > prevN) {
                        bumpedSeeds[prevN] = outSeed;
                    }
                } else {
                    if (![texture nvmtlSurfaceOut]) published = NO;
                }
            }
            if (published) {
                if (!wsEarlyZeroCopyRelease)
                    nvmtl_ws_part_release_after_out(self, _nextPart, settled);
                if (!clientEarlyZeroCopyForeignRelease)
                    nvmtl_foreign_part_release_after_out(self, _nextPart);
            }
            if (!nvmtl_ws_publish_settled(settled, self)) published = NO;
            for (NVMTLTexture *t in part->y422Outputs) if (![t nvmtlY422SurfaceCopy:YES]) published = NO;
            // the written copy-backed buffers are a subset of the part's copy inputs, prepared before every submission
            if (part->copyInputs.count) {
                const uint32_t readonly = nvmtl_submission_readonly_slots(part);
                for (NVMTLBuffer *buffer in nvmtl_submission_copies(part->resources, YES))
                    if (nvmtl_submission_needs_copyback(&part->copyBindings, buffer, readonly))
                        nvmtl_buffer_sync_out(buffer);
            }
        }
        nvmtl_lock_job_end(part);
        if (part->countedAheadCopies) {
            nvmtl_cb_lock();
            if (part->countedAheadCopies) {
                part->countedAheadCopies = NO;
                for (NVMTLBuffer *buffer in part->copyInputs) {
                    if (buffer->_hostPtr && buffer->_aheadInflight > 0) buffer->_aheadInflight--;
                }
            }
            nvmtl_cb_unlock();
        }
        if (!published) {
            nvmtl_cb_lock();
            nvmtl_evfold_unpromise_part(part);
            nvmtl_cb_unlock();
            [self nvmtlFinishExecution:result == -2 && nvmtl_vk_device_removed() ? nvmtl_device_removed_error() :
                [NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                userInfo:@{NSLocalizedDescriptionKey:result ? @"GPU event segment submission failed" : @"Could not publish event segment writes"}]];
            return YES;
        }
    }
    if (part->signalEvent) {
        if (![part->signalEvent respondsToSelector:@selector(setSignaledValue:)]) {
            [self nvmtlFinishExecution:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                userInfo:@{NSLocalizedDescriptionKey:@"Cannot signal an event from another backend"}]];
            return YES;
        }
        ((void(*)(id,SEL,uint64_t))objc_msgSend)(part->signalEvent,@selector(setSignaledValue:),part->value);
    }
    for (NSArray *s in part->signals) {
        id event = s[0];
        if (![event respondsToSelector:@selector(setSignaledValue:)]) {
            [self nvmtlFinishExecution:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                userInfo:@{NSLocalizedDescriptionKey:@"Cannot signal an event from another backend"}]];
            return YES;
        }
        ((void(*)(id,SEL,uint64_t))objc_msgSend)(event, @selector(setSignaledValue:), [s[1] unsignedLongLongValue]);
    }
    nvmtl_cb_lock(); _parts[_nextPart++] = [NSNull null]; nvmtl_cb_unlock();   // <wtl>
    if (_nextPart == _parts.count) { nvtrace("COMPLETE cb %p t=%llu", (__bridge void *)self, (unsigned long long)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000));
        [self nvmtlFinishExecution:nil]; }
    return 1;
}
- (BOOL)nvmtlAdvancePart {
    return [self nvmtlAdvancePartAllowBlocking:YES nowNs:0ull] > 0;
}
static BOOL nvmtl_flush_held_queue_locked(NVMTLCommandQueue *q) {
    if (!q || !q->_heldBuffers.count) return NO;
    const NSUInteger n = q->_heldBuffers.count;
    if (!nvmtl_pending_buffers) nvmtl_pending_buffers = [NSMutableArray new];
    for (NVMTLCommandBuffer *cb in q->_heldBuffers) {
        cb->_held = NO;
        [nvmtl_pending_buffers addObject:cb];
    }
    [q->_heldBuffers removeAllObjects];
    if (g_held_queues) [g_held_queues removeObject:q];
    atomic_fetch_sub_explicit(&g_held_cb_count, (int)n, memory_order_acq_rel);
    ++nvmtl_pump_generation;
    return YES;
}
static void nvmtl_pump_buffers_ex(BOOL kickAhead);
void nvmtl_flush_held_queue(NVMTLCommandQueue *q) {
    if (!q) return;
    nvmtl_cb_lock();
    const BOOL flushed = nvmtl_flush_held_queue_locked(q);
    nvmtl_cb_unlock();
    if (flushed) {
        if (nvmtl_async_commit_on() && nvmtl_gsub_ahead_on()) {
            nvmtl_pump_buffers_ex(NO);
            nvmtl_ahead_kick();
        } else {
            nvmtl_pump_buffers_ex(YES);
        }
    }
}
void nvmtl_flush_all_held_queues(void) {
    if (!nvmtl_has_held_queues()) return;
    BOOL anyFlushed = NO;
    nvmtl_cb_lock();
    if (g_held_queues.count) {
        NSArray<NVMTLCommandQueue *> *qs = g_held_queues.allObjects;
        for (NVMTLCommandQueue *q in qs) {
            if (nvmtl_flush_held_queue_locked(q)) anyFlushed = YES;
        }
    }
    nvmtl_cb_unlock();
    if (anyFlushed) {
        if (nvmtl_async_commit_on() && nvmtl_gsub_ahead_on()) {
            nvmtl_pump_buffers_ex(NO);
            nvmtl_ahead_kick();
        } else {
            nvmtl_pump_buffers_ex(YES);
        }
    }
}
void nvmtl_retain_queue_sets(NVMTLCommandBuffer *cb);
- (void)nvmtlCommitAndHold {
    if (_icbUses || _icbRuns) { [self commit]; return; }
    nvmtl_retain_queue_sets(self);   // as in commit
    [_surfUse arm];
    static int noHold = -1;
    if (noHold < 0) {
        const char *e = getenv("NVMTL_NO_COMMIT_HOLD");
        noHold = (e && *e && *e != '0') ? 1 : 0;
    }
    if (noHold || !nvmtl_async_commit_on() || !nvmtl_gsub_ahead_on() ||
        _presentations.count > 0 || _surfDirty.count > 0 || _g79Sig.count > 0 || _nSampledForeign > 0) {
        [self commit];
        return;
    }
    BOOL fallbackCommit = NO;
    BOOL flushNow = NO;
    NVMTLCommandQueue *q = _queue;
    nvmtl_cb_lock();
    if (_committed) { nvmtl_cb_unlock(); return; }
    if (!q || _cbError || _recordingUnavailable ||
        _presentations.count > 0 || _surfDirty.count > 0 || _g79Sig.count > 0 || _nSampledForeign > 0) {
        fallbackCommit = YES;
    } else {
        for (NVMTLSubmissionPart *p in _parts) {
            if (![p isKindOfClass:[NVMTLSubmissionPart class]]) continue;
            if (p->surfaces.count || p->nSampledForeign > 0 || p->waitEvent || p->signalEvent || p->signals.count) {
                fallbackCommit = YES;
                break;
            }
        }
    }
    if (!fallbackCommit) {
        [self nvmtlReserveQueue];
        _committed = YES;
        _held = YES;
        _wsCommitNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (!__atomic_load_n(&_rep, __ATOMIC_ACQUIRE)) __atomic_store_n(&_rep, nvmtl_ep_enter(), __ATOMIC_RELEASE);
        [_completionCondition lock]; _cbstatus = MTLCommandBufferStatusCommitted; [_completionCondition unlock];
        [self nvmtlSealPartWithSignal:nil value:0 restart:NO];
        [self nvmtlEvaluateSurfaceWaitLocked];
        if (!q->_heldBuffers) q->_heldBuffers = [NSMutableArray new];
        [q->_heldBuffers addObject:self];
        if (!g_held_queues) g_held_queues = [NSHashTable weakObjectsHashTable];
        [g_held_queues addObject:q];
        atomic_fetch_add_explicit(&g_held_cb_count, 1, memory_order_release);
        flushNow = (q->_heldBuffers.count >= 8u);
    }
    nvmtl_cb_unlock();
    if (fallbackCommit) {
        [self commit];
        return;
    }
    if (flushNow) {
        nvmtl_flush_held_queue(q);
        return;
    }
    int expected = 0;
    if (atomic_compare_exchange_strong_explicit(&q->_holdTimerArmed, &expected, 1,
                                                memory_order_acq_rel, memory_order_relaxed)) {
        __weak NVMTLCommandQueue *wq = q;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250000ll),
                       dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            NVMTLCommandQueue *sq = wq;
            if (!sq) return;
            atomic_store_explicit(&sq->_holdTimerArmed, 0, memory_order_release);
            nvmtl_flush_held_queue(sq);
        });
    }
}
- (void)nvmtlSubmitWithEvents {
    BOOL skipForeign = NO;
    BOOL deferForeign = NO;
    nvmtl_cb_lock();
    if (_committed) {
        const BOOL flushed = (_held && _queue) ? nvmtl_flush_held_queue_locked(_queue) : NO;
        nvmtl_cb_unlock();
        if (flushed && nvmtl_async_commit_on() && nvmtl_gsub_ahead_on()) {
            nvmtl_pump_buffers_ex(NO);
            nvmtl_ahead_kick();
        } else {
            nvmtl_pump_buffers();
        }
        return;
    }
    if (_queue && _queue->_heldBuffers.count) (void)nvmtl_flush_held_queue_locked(_queue);
    [self nvmtlReserveQueue];
    _committed = YES; _commitMarking = YES;
    _wsCommitNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);   // <wsmark>
    if (!__atomic_load_n(&_rep, __ATOMIC_ACQUIRE)) __atomic_store_n(&_rep, nvmtl_ep_enter(), __ATOMIC_RELEASE);
    [_completionCondition lock]; _cbstatus = MTLCommandBufferStatusCommitted; [_completionCondition unlock];
    if (!_recordingUnavailable) {
        [self nvmtlSealPartWithSignal:nil value:0 restart:NO];
        [self nvmtlEvaluateSurfaceWaitLocked];
    }
    skipForeign = (_cbError != nil || _recordingUnavailable);
    deferForeign = !skipForeign && _uncappedHostPresent && !_cgWait &&
                   !nvmtl_is_windowserver() && nvmtl_vk_vendor() == 0x8086 &&
                   nvmtl_vk_foreign_surf_ready() && nvmtl_async_commit_on() && nvmtl_gsub_ahead_on();
    if (deferForeign) _allPartsForeignMarked = NO;
    nvmtl_cb_unlock();
    // the commit's kernel marks can wait for the accelerator lock, so they go in outside nvmtl_cb_lock (see
    // nvmtl_ws_mark_pending). This command buffer is committed and holds its queue reservation, but nothing submits it
    // (_commitMarking stops the submit-ahead pass) or completes it (it is not pending yet) before its marks are in.
    const BOOL wsMarkOk = skipForeign ? YES : nvmtl_ws_mark_pending(self);
    const BOOL foreignOk = (skipForeign || deferForeign) ? YES : nvmtl_foreign_mark_pending(self);
    nvmtl_surface_register_writes(self);
    nvmtl_surface_settle_copies(self);
    nvmtl_lock_jobs_at_commit(self, !skipForeign);
    nvmtl_cb_lock();
    _deferPresent = !wsMarkOk || !foreignOk;
    _commitMarking = NO;
    _writeOrder = ++nvmtl_write_order;
    if (!nvmtl_pending_buffers) nvmtl_pending_buffers = [NSMutableArray new];
    [nvmtl_pending_buffers addObject:self];
    nvmtl_cb_unlock();
    nvmtl_pump_buffers();
}
- (void)nvmtlSubmitInlineAndPump {
    BOOL skipForeign = NO;
    BOOL deferForeign = NO;
    nvmtl_cb_lock();
    if (_committed) {
        const BOOL wasHeld = _held && _queue != nil;
        if (wasHeld) (void)nvmtl_flush_held_queue_locked(_queue);
        nvmtl_cb_unlock();
        if (wasHeld) {
            if (nvmtl_async_commit_on() && nvmtl_gsub_ahead_on()) {
                nvmtl_pump_buffers_ex(NO);
                nvmtl_ahead_kick();
            } else {
                nvmtl_pump_buffers_ex(YES);
            }
        }
        return;
    }
    if (_queue && _queue->_heldBuffers.count) (void)nvmtl_flush_held_queue_locked(_queue);
    [self nvmtlReserveQueue];
    _committed = YES; _commitMarking = YES;
    _wsCommitNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!__atomic_load_n(&_rep, __ATOMIC_ACQUIRE)) __atomic_store_n(&_rep, nvmtl_ep_enter(), __ATOMIC_RELEASE);
    [_completionCondition lock]; _cbstatus = MTLCommandBufferStatusCommitted; [_completionCondition unlock];
    if (!_recordingUnavailable) {
        [self nvmtlSealPartWithSignal:nil value:0 restart:NO];
        [self nvmtlEvaluateSurfaceWaitLocked];
    }
    skipForeign = (_cbError != nil || _recordingUnavailable);
    /* For _uncappedHostPresent, defer nvmtl_foreign_mark_pending off the app's commit thread onto
     * nvmtl.ahead (nvmtl_submit_ahead_cb right before pvkQueueSubmit + nvmtlMarkScheduled, r74). */
    deferForeign = !skipForeign && _uncappedHostPresent && !_cgWait &&
                   !nvmtl_is_windowserver() && nvmtl_vk_vendor() == 0x8086 &&
                   nvmtl_vk_foreign_surf_ready() && nvmtl_async_commit_on() && nvmtl_gsub_ahead_on();
    if (deferForeign) _allPartsForeignMarked = NO;
    nvmtl_cb_unlock();
    const BOOL wsMarkOk = skipForeign ? YES : nvmtl_ws_mark_pending(self);
    const BOOL foreignOk = (skipForeign || deferForeign) ? YES : nvmtl_foreign_mark_pending(self);
    nvmtl_surface_register_writes(self);
    nvmtl_surface_settle_copies(self);
    nvmtl_lock_jobs_at_commit(self, !skipForeign);
    nvmtl_cb_lock();
    _deferPresent = !wsMarkOk || !foreignOk;
    _commitMarking = NO;
    _writeOrder = ++nvmtl_write_order;
    if (!nvmtl_pending_buffers) nvmtl_pending_buffers = [NSMutableArray new];
    [nvmtl_pending_buffers addObject:self];
    nvmtl_cb_unlock();
    if (nvmtl_async_commit_on() && nvmtl_gsub_ahead_on()) {
        /* Arm nvmtl.execution reaper FIRST so nvmtl_pumping==YES before submit-ahead or nvmtl.ahead
         * runs, preventing lost kicks and fence-reaper starvation if submit-ahead blocks on foreign wait (r73). */
        nvmtl_pump_buffers_ex(NO);
        if (deferForeign) nvmtl_ahead_kick();
        else nvmtl_gsub_ahead_try_or_kick();
    } else {
        nvmtl_pump_buffers_ex(YES);
    }
}
- (BOOL)nvmtlHasPresentations {
    return _presentations.count > 0 || __atomic_load_n(&_earlyPresentInflight, __ATOMIC_ACQUIRE);
}
// Called under nvmtl_cb_lock(). Inspects whether this CB is at the head of its queue and
// ready to advance non-blockingly, has an inflight fence to poll/wait on (with per-fence watchdog),
// is currently submitting on another thread, or has an actionable non-inflight part (P1-04/P1-05/P1-D).
- (BOOL)nvmtlProbeHarvestLocked:(BOOL *)outReadyNow
                       inflight:(const nvmtl_inflight **)outInflight
          actionableNonInflight:(BOOL *)outActionable
                     submitting:(BOOL *)outSubmitting
                          nowNs:(uint64_t)nowNs {
    *outReadyNow = NO;
    *outInflight = NULL;
    if (_executionDone) return NO;
    NSMutableArray *reservations = _queue->_reservations;
    while (reservations.count && !((NVMTLQueueReservation *)reservations.firstObject)->buffer)
        [reservations removeObjectAtIndex:0];
    if (reservations.firstObject != _reservation) return NO;
    if (_cbError || _nextPart >= _parts.count) {
        *outReadyNow = YES;
        return YES;
    }
    NVMTLSubmissionPart *p = _parts[_nextPart];
    if ([p isKindOfClass:[NVMTLSubmissionPart class]]) {
        if (atomic_load_explicit(&p->submitting, memory_order_acquire)) {
            /* Actively being submitted on another thread; do NOT force blocking fallback (P1-05 / P1-D). */
            *outSubmitting = YES;
        } else if (p->aheadFailed) {
            *outReadyNow = YES;
        } else if (p->inflight) {
            /* Per-fence watchdog (2 s, P1-04): hand wedged fence to nvmtl_vk_submit_finish even if
             * other queues keep making progress, without disturbing legitimate <2 s compute jobs. */
            if (p->submittedNs && nowNs > p->submittedNs && (nowNs - p->submittedNs) >= 2000000000ull) {
                *outReadyNow = YES;
            } else {
                *outInflight = p->inflight;
            }
        } else if (nvmtl_part_has_unmet_wait_locked(p)) {
            /* Blocked on external waitEvent; do NOT force blocking fallback on other queues (P1-05). */
        } else {
            *outActionable = YES;
        }
    } else {
        *outActionable = YES;
    }
    return YES;
}
// Called under nvmtl_cb_lock(). True when CB's head part has an active submission or inflight fence
// so nvmtl.execution must NOT clear nvmtl_pumping and exit prematurely (P1-1).
- (BOOL)nvmtlHasActiveSubmissionOrInflightLocked {
    if (_executionDone || _cbError || _nextPart >= _parts.count) return NO;
    NVMTLSubmissionPart *p = _parts[_nextPart];
    if (![p isKindOfClass:[NVMTLSubmissionPart class]]) return NO;
    return (atomic_load_explicit(&p->submitting, memory_order_acquire) != 0) || (p->inflight != NULL);
}
@end

static void nvmtl_pump_buffers_sync(void) {
    NSMutableArray *finished = nil;
    nvmtl_cb_lock();
    if (nvmtl_pumping) { nvmtl_cb_unlock(); return; }
    nvmtl_pumping = YES;
    BOOL progress;
    do {
        progress = NO;
        for (NVMTLCommandBuffer *cb in [nvmtl_pending_buffers copy]) {
            NSMutableArray *reservations = cb->_queue->_reservations;
            while (reservations.count && !((NVMTLQueueReservation *)reservations.firstObject)->buffer)
                [reservations removeObjectAtIndex:0];
            if (reservations.firstObject != cb->_reservation) continue;
            if ([cb nvmtlAdvancePart]) progress = YES;
            if (cb->_executionDone) {
                [cb nvmtlReleaseReservation];
                [nvmtl_pending_buffers removeObjectIdenticalTo:cb];
                if (!finished) finished = [NSMutableArray new];
                [finished addObject:cb];
            }
        }
    } while (progress);
    nvmtl_pumping = NO;
    nvmtl_cb_unlock();
    for (NVMTLCommandBuffer *cb in finished) [cb nvmtlFinishCallbacks];
}

static BOOL nvmtl_commit_ahead_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_COMMIT_AHEAD"); on = !(e && e[0] == '0');
        nvlog("commit: submit-ahead %s (NVMTL_COMMIT_AHEAD=%s)", on ? "also runs at commit while the worker waits" : "runs on the worker only", e ? e : "unset"); }
    return on;
}
// <wtl>
// Non-blocking submit-ahead kick (r56): sets g_ahead_rescan first; if another thread already holds g_ahead_submit_mtx
// (g_ahead_running != 0), that holder will drain our work before unlocking with zero context switch and zero
// __psynch_mutexwait on nvmtl.ahead.
static atomic_int nvmtl_ahead_state; // 0 idle, 1 running, 2 running and asked again
static void nvmtl_ahead_kick(void) {
    static dispatch_once_t once; static dispatch_queue_t ahead;
    dispatch_once(&once, ^{ ahead = dispatch_queue_create("nvmtl.ahead", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0)); });
    atomic_store_explicit(&g_ahead_rescan, 1, memory_order_seq_cst);
    if (atomic_load_explicit(&g_ahead_running, memory_order_seq_cst) != 0) return;
    if (atomic_exchange_explicit(&nvmtl_ahead_state, 2, memory_order_acq_rel) != 0) return;
    dispatch_async(ahead, ^{
        do {
            atomic_store_explicit(&nvmtl_ahead_state, 1, memory_order_release);
            @autoreleasepool {
                BOOL active;
                nvmtl_cb_lock(); active = nvmtl_pumping; nvmtl_cb_unlock();
                if (active) nvmtl_gsub_ahead_try_run();
            }
            int running = 1;
            if (atomic_compare_exchange_strong_explicit(&nvmtl_ahead_state, &running, 0,
                                                        memory_order_acq_rel, memory_order_acquire)) break;
        } while (1);
    });
}
// </wtl>
static void nvmtl_pump_buffers_ex(BOOL kickAhead) {
    static dispatch_once_t once; static dispatch_queue_t worker;
    const BOOL async = nvmtl_async_commit_on();
    if (async) dispatch_once(&once, ^{ worker = dispatch_queue_create("nvmtl.execution", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0)); });
    if (!async) { nvmtl_vk_clock_refresh(); nvmtl_pump_buffers_sync(); return; }
    nvmtl_cb_lock();
    if (!nvmtl_pending_buffers.count) { nvmtl_cb_unlock(); return; }
    ++nvmtl_pump_generation;
    if (nvmtl_pumping) {
        nvmtl_cb_unlock();
        // the worker may be blocked on an earlier part; without this the commit is scheduled only after that wait
        if (kickAhead && nvmtl_gsub_ahead_on()) nvmtl_ahead_kick();   // <wtl>
        return;
    }
    nvmtl_pumping = YES;
    nvmtl_cb_unlock();
    if (nvmtl_gsub_ahead_on()) nvmtl_ahead_kick();
    dispatch_async(worker, ^{
        unsigned consecutiveHarvestWithActionable = 0u;
        BOOL askEach = NO;   // a wait over several fences ended: find out which one signalled
        for (;;) { @autoreleasepool {
            /* Always kick dedicated nvmtl.ahead (both WS and client processes, r74) so
             * nvmtl.execution stays 100% dedicated to fast fence reaping & Selector 4 release
             * and never stalls inside nvmtl_submit_ahead_cb / pvkQueueSubmit. */
            if (nvmtl_gsub_ahead_on()) {
                nvmtl_ahead_kick();
            }
            NSMutableArray *batch = [NSMutableArray arrayWithCapacity:8];
            uint64_t generation;
            nvmtl_cb_lock();
            generation = nvmtl_pump_generation;
            for (NVMTLCommandBuffer *cand in nvmtl_pending_buffers) {
                if (cand->_executionDone || !cand->_queue) {
                    [batch addObject:cand];
                    continue;
                }
                NSMutableArray *res = cand->_queue->_reservations;
                while (res.count && !((NVMTLQueueReservation *)res.firstObject)->buffer)
                    [res removeObjectAtIndex:0];
                if (res.firstObject == cand->_reservation)
                    [batch addObject:cand];
            }
            nvmtl_cb_unlock();
            if (batch.count > 1) {
                /* Process higher GPU priority queues first, preferring presenting (UI/CAMetalLayer) CBs on tie (r56/r73). */
                for (NSUInteger i = 1; i < batch.count; i++) {
                    NVMTLCommandBuffer *cbi = batch[i];
                    const uint32_t ri = nvmtl_mtl_gpu_priority_rank(cbi->_queue && cbi->_queue->_hasGpuPriority ? cbi->_queue->_gpuPriority : 1u);
                    const uint32_t pi = [cbi nvmtlHasPresentations] ? 0u : 1u;
                    NSUInteger j = i;
                    while (j > 0) {
                        NVMTLCommandBuffer *cbp = batch[j - 1];
                        const uint32_t rp = nvmtl_mtl_gpu_priority_rank(cbp->_queue && cbp->_queue->_hasGpuPriority ? cbp->_queue->_gpuPriority : 1u);
                        const uint32_t pp = [cbp nvmtlHasPresentations] ? 0u : 1u;
                        if (rp < ri || (rp == ri && pp <= pi)) break;
                        batch[j] = cbp;
                        j--;
                    }
                    batch[j] = cbi;
                }
            }
            nvmtl_vk_clock_refresh_async();
            BOOL progress = NO;
            /* Phase 1 (r73): Out-of-order signaled CB harvest across independent queues (preserving strict
             * within-queue FIFO via reservations.firstObject) so fast UI/CAMetalLayer CBs retire & present
             * immediately instead of HoL-blocking behind slow compute/CoreImage CBs on another queue. */
            const uint64_t nowNs = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
            const nvmtl_inflight *pendingInflight[64];
            uint32_t nPendingInflight = 0u;
            BOOL hasActionableNonInflight = NO;
            BOOL hasSubmitting = NO;
            /* Nothing to do but wait for fences: Phase 2 at once, without a question per fence first. The wait returns
             * at once when one has signalled, and every question is two ioctls. */
            if (!askEach) {
                BOOL onlyFences = YES;
                nvmtl_cb_lock();
                for (NVMTLCommandBuffer *cb in batch) {
                    BOOL readyNow = NO;
                    const nvmtl_inflight *f = NULL;
                    if (![cb nvmtlProbeHarvestLocked:&readyNow inflight:&f actionableNonInflight:&hasActionableNonInflight
                                          submitting:&hasSubmitting nowNs:nowNs]) continue;
                    if (readyNow || hasActionableNonInflight || nPendingInflight == 64u || (f && nvmtl_vk_submit_seen(f))) { onlyFences = NO; break; }
                    if (f) pendingInflight[nPendingInflight++] = f;
                }
                nvmtl_cb_unlock();
                if (onlyFences && nPendingInflight > 0u) {
                    const int wrc = nvmtl_vk_submit_wait_any(pendingInflight, nPendingInflight, 2000000ull);
                    askEach = wrc != 0 && !nvmtl_vk_submit_seen(pendingInflight[0]);
                    continue;
                }
                nPendingInflight = 0u;
                hasActionableNonInflight = hasSubmitting = NO;
            }
            askEach = NO;
            for (NVMTLCommandBuffer *cb in batch) {
                BOOL eligible = NO;
                BOOL readyNow = NO;
                const nvmtl_inflight *probeF = NULL;
                nvmtl_cb_lock();
                eligible = [cb nvmtlProbeHarvestLocked:&readyNow
                                              inflight:&probeF
                                 actionableNonInflight:&hasActionableNonInflight
                                            submitting:&hasSubmitting
                                                 nowNs:nowNs];
                nvmtl_cb_unlock();
                if (!eligible) continue;
                if (probeF) {
                    if (nvmtl_vk_submit_poll_signaled(probeF)) {
                        readyNow = YES;
                    } else if (nPendingInflight < 64u) {
                        pendingInflight[nPendingInflight++] = probeF;
                    }
                }
                if (!readyNow) continue;
                if ([cb nvmtlAdvancePart]) progress = YES;
                BOOL fireCallbacks = NO;
                nvmtl_cb_lock();
                if (cb->_executionDone) {
                    [cb nvmtlReleaseReservation];
                    [nvmtl_pending_buffers removeObjectIdenticalTo:cb];
                    fireCallbacks = YES;
                }
                nvmtl_cb_unlock();
                if (fireCallbacks) [cb nvmtlFinishCallbacks];
                if (nvmtl_gsub_ahead_on() && atomic_load(&gsub_inflight) < nvmtl_gsub_cap()) {
                    BOOL moreQueued = NO;
                    nvmtl_cb_lock();
                    moreQueued = nvmtl_pending_buffers.count > atomic_load(&gsub_inflight);
                    nvmtl_cb_unlock();
                    if (moreQueued) {
                        nvmtl_ahead_kick();
                    }
                }
            }
            if (progress) {
                /* Bound consecutive Phase 1 restarts when actionable Phase 3 work is waiting so
                 * continuous fast-queue harvests can never starve unsubmitted parts (P1-E). */
                if (!hasActionableNonInflight) {
                    consecutiveHarvestWithActionable = 0u;
                    continue;
                }
                if (++consecutiveHarvestWithActionable < 4u) continue;
            }
            consecutiveHarvestWithActionable = 0u;
            /* Phase 2 (r73 / P1-04 / P1-05): When inflight fences exist and no unsubmitted part needs
             * immediate synchronous submission, wait on ANY eligible fence in a 2 ms slice so a faster
             * queue or newly committed UI CB wakes immediately without HoL-blocking on a slow compute CB. */
            BOOL waitAnyErr = NO;
            if (!progress && nPendingInflight > 0u && !hasActionableNonInflight) {
                const int wrc = nvmtl_vk_submit_wait_any(pendingInflight, nPendingInflight, 2000000ull);
                if (wrc >= 0) continue;
                waitAnyErr = YES;
            }
            /* Phase 3: Advance actionable non-inflight parts (or error/watchdog fences); atomic
             * check-and-claim inside nvmtlAdvancePartAllowBlocking: eliminates check-to-claim race
             * and updates hasSubmitting/sawFreshInflight so nvmtl_pumping never exits prematurely (P1-1/P1-2). */
            BOOL sawFreshInflight = NO;
            for (NVMTLCommandBuffer *cb in batch) {
                BOOL eligible;
                nvmtl_cb_lock();
                NSMutableArray *reservations = cb->_queue->_reservations;
                while (reservations.count && !((NVMTLQueueReservation *)reservations.firstObject)->buffer)
                    [reservations removeObjectAtIndex:0];
                eligible = reservations.firstObject == cb->_reservation;
                nvmtl_cb_unlock();
                if (!eligible) continue;
                const int adv = [cb nvmtlAdvancePartAllowBlocking:waitAnyErr nowNs:nowNs];
                if (adv == -1) { hasSubmitting = YES; continue; }
                if (adv == -2) { sawFreshInflight = YES; continue; }
                if (adv > 0) progress = YES;
                BOOL fireCallbacks = NO;
                nvmtl_cb_lock();
                if (cb->_executionDone) {
                    [cb nvmtlReleaseReservation];
                    [nvmtl_pending_buffers removeObjectIdenticalTo:cb];
                    fireCallbacks = YES;
                }
                nvmtl_cb_unlock();
                if (fireCallbacks) [cb nvmtlFinishCallbacks];
                /* Refill submit-ahead pipeline immediately when a completed part frees an in-flight
                 * slot so >32-tile scroll bursts stay pipelined instead of draining to 0 (r52). */
                if (nvmtl_gsub_ahead_on() && atomic_load(&gsub_inflight) < nvmtl_gsub_cap()) {
                    BOOL moreQueued = NO;
                    nvmtl_cb_lock();
                    moreQueued = nvmtl_pending_buffers.count > atomic_load(&gsub_inflight);
                    nvmtl_cb_unlock();
                    if (moreQueued) {
                        nvmtl_ahead_kick();
                    }
                }
                if (adv > 0 && batch.count > 1) break;
            }
            if (!progress && nPendingInflight > 0u && !waitAnyErr) {
                /* Never exit nvmtl_pumping while inflight fences remain pending; propagate wait_any error (P1-05 / P2). */
                const int wrc = nvmtl_vk_submit_wait_any(pendingInflight, nPendingInflight, 2000000ull);
                if (wrc < 0) {
                    /* Device lost: next pass Phase 1 poll sees != VK_TIMEOUT and retires with error immediately. */
                    continue;
                }
                continue;
            }
            if (!progress && sawFreshInflight) {
                /* A part transitioned to inflight after Phase 1: re-loop to collect & wait on its fence (P1-1). */
                continue;
            }
            if (!progress && hasSubmitting) {
                /* Wait briefly on g_submitting_wait_cnd so nvmtl_pumping never exits while a part is submitting (P1-D/P1-1). */
                struct timespec rel = { 0, 2000000l };
                pthread_mutex_lock(&g_submitting_wait_mtx);
                pthread_cond_timedwait_relative_np(&g_submitting_wait_cnd, &g_submitting_wait_mtx, &rel);
                pthread_mutex_unlock(&g_submitting_wait_mtx);
                continue;
            }
            nvmtl_cb_lock();
            if (!progress && generation == nvmtl_pump_generation) {
                BOOL stillActive = NO;
                for (NVMTLCommandBuffer *cb in nvmtl_pending_buffers) {
                    if ([cb nvmtlHasActiveSubmissionOrInflightLocked]) { stillActive = YES; break; }
                }
                if (stillActive) {
                    nvmtl_cb_unlock();
                    continue;
                }
                nvmtl_pumping = NO;
                nvmtl_cb_unlock();
                return;
            }
            nvmtl_cb_unlock();
        } }
    });
}
static void nvmtl_pump_buffers(void) {
    nvmtl_pump_buffers_ex(YES);
}

static uint64_t nvmtl_event_read(NSCondition *condition, uint64_t *storage) {
    [condition lock]; uint64_t value = *storage; [condition unlock]; return value;
}
static void nvmtl_event_signal(id event, NSCondition *condition, uint64_t *storage,
                              NSMutableArray *notifications, uint64_t value) {
    NSMutableArray *ready = [NSMutableArray new];
    [condition lock];
    if (value > *storage) *storage = value;
    value = *storage;
    for (NSArray *notification in notifications)
        if ([notification[1] unsignedLongLongValue] <= value) [ready addObject:notification];
    [notifications removeObjectsInArray:ready];
    [condition broadcast]; [condition unlock];
    for (NSArray *notification in ready) {
        MTLSharedEventListener *listener = notification[0];
        MTLSharedEventNotificationBlock block = notification[2];
        dispatch_queue_t q = listener.dispatchQueue ?: dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        dispatch_async(q, ^{ block(event, value); });
    }
    nvmtl_pump_buffers();
}
static void nvmtl_event_notify(id event, NSCondition *condition, uint64_t *storage,
                              NSMutableArray *notifications, MTLSharedEventListener *listener,
                              uint64_t wanted, MTLSharedEventNotificationBlock block) {
    if (!listener || !block) return;
    [condition lock]; uint64_t value = *storage;
    if (value < wanted) [notifications addObject:@[listener, @(wanted), [block copy]]];
    [condition unlock];
    if (value >= wanted) {
        dispatch_queue_t q = listener.dispatchQueue ?: dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        dispatch_async(q, ^{ block(event, value); });
    }
}
static BOOL nvmtl_event_wait(NSCondition *condition, uint64_t *storage, uint64_t wanted, uint64_t milliseconds) {
    NSDate *deadline = milliseconds == UINT64_MAX ? nil : [NSDate dateWithTimeIntervalSinceNow:(double)milliseconds / 1000.0];
    [condition lock];
    while (*storage < wanted) {
        if (!milliseconds) break;
        if (deadline) { if (![condition waitUntilDate:deadline]) break; }
        else [condition wait];
    }
    BOOL done = *storage >= wanted; [condition unlock]; return done;
}

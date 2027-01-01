#include <sys/sysctl.h>
/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#include <sys/stat.h>
#import <QuartzCore/QuartzCore.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

void nvlog(const char *fmt, ...);
void nvlog_raw(const char *fmt, ...);

#import "NVMTLObjects.h"
#include "nvmtl_logic_op.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#import <objc/runtime.h>
#import <objc/message.h>
static int nvmtl_trace_on(void);
static void nvtrace_emit(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
// Guard the call site: converting NSString arguments on every draw is expensive
// even when the trace writer immediately returns without emitting anything.
#define nvtrace(...) do { if (nvmtl_trace_on()) nvtrace_emit(__VA_ARGS__); } while (0)
static unsigned nvmtl_xe_live_mask_r(int raw);
static NVMTLTexture *nvmtl_self_snap(NVMTLTexture *root, BOOL make);
static unsigned long long nvmtl_global_trace_id(id o) {
    static char key; static unsigned long long next = 1;
    @synchronized (o) {
        NSNumber *n = objc_getAssociatedObject(o, &key);
        if (!n) { n = @(__atomic_fetch_add(&next, 1, __ATOMIC_RELAXED)); objc_setAssociatedObject(o, &key, n, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return n.unsignedLongLongValue;
    }
}
@protocol NVMTLFunctionConstantInit
- (instancetype)initWithName:(NSString *)name type:(NSUInteger)type index:(NSUInteger)index required:(BOOL)required;
@end
static MTLDataType nvmtl_air_fc_type(NSString *t) {
    static NSDictionary *base; static dispatch_once_t once;
    dispatch_once(&once, ^{ base = @{ @"float": @(MTLDataTypeFloat), @"half": @(MTLDataTypeHalf), @"bfloat": @(MTLDataTypeBFloat),
        @"int": @(MTLDataTypeInt), @"uint": @(MTLDataTypeUInt), @"short": @(MTLDataTypeShort), @"ushort": @(MTLDataTypeUShort),
        @"char": @(MTLDataTypeChar), @"uchar": @(MTLDataTypeUChar), @"bool": @(MTLDataTypeBool),
        @"long": @(MTLDataTypeLong), @"ulong": @(MTLDataTypeULong) }; });
    NSNumber *b = base[t];
    if (b) return (MTLDataType)b.unsignedIntegerValue;
    unichar last = t.length > 1 ? [t characterAtIndex:t.length - 1] : 0;
    if (last >= '2' && last <= '4' && (b = base[[t substringToIndex:t.length - 1]]))
        return (MTLDataType)(b.unsignedIntegerValue + (NSUInteger)(last - '1'));
    return MTLDataTypeNone;
}
#include <CommonCrypto/CommonDigest.h>

#define NVMTL_SET_VERTEX   0u
#define NVMTL_SET_FRAGMENT 1u

@class NVMTLBuffer;
static void nvmtl_buffer_sync_in(NVMTLBuffer *b);
static void nvmtl_host_alias_free(NVMTLBuffer *b);
static int nvmtl_host_readable(NVMTLBuffer *b);
static void *nvmtl_host_alias_locked(NVMTLBuffer *b);
@class NVMTLCommandBuffer;
static void nvmtl_buffer_sync_out(NVMTLBuffer *b);
static void nvbt(const char *tag, int *count, int max) {
    if (*count >= max) return; (*count)++;
    NSArray *syms = [NSThread callStackSymbols];   // taken before the log lock so a slow symbolication never holds it
    FILE *f = nvmtl_log_begin(); if (!f) return;
    fprintf(f, "pid %d NVMTL: BT %s #%d (%lu frames)\n", getpid(), tag, *count, (unsigned long)syms.count);
    for (NSUInteger i = 1; i < syms.count && i < 14; i++) fprintf(f, "pid %d NVMTL:    %s\n", getpid(), [syms[i] UTF8String]);
    nvmtl_log_end(f);
}
static int g_bt_status, g_bt_enqueue, g_bt_handler, g_bt_release, g_bt_commit;

#pragma mark - buffer
static NSArray *nvmtl_vertex_attributes_for(NVMTLFunction *fn);
#include <os/lock.h>
static os_unfair_lock gManagedLock = OS_UNFAIR_LOCK_INIT;
static NSHashTable *gManagedDirty;
static _Atomic int gManagedAny;
static __thread int gManagedInFlush;
static os_unfair_lock gPurgeLock = OS_UNFAIR_LOCK_INIT;
static NSHashTable *gPurgeVol;
static _Atomic uint64_t gPurgeAsks;
extern void (*nvmtl_purge_report_hook)(const char *why);
static void nvmtl_purge_report(const char *why);

static _Atomic uint64_t gRes2Tick;
static void nvmtl_res2_note_use(NVMTLTexture *t);
static uint64_t nvmtl_res2_evict(uint64_t want);
static void nvmtl_res2_reap(void);
extern uint64_t (*nvmtl_res2_evict_hook)(uint64_t want);
extern void *(*nvmtl_cube_faces_hook)(void *tex);
extern void *(*nvmtl_level_view_hook)(void *tex, uint32_t level);
static void *nvmtl_level_view(void *tex, uint32_t level) { return tex ? [(__bridge NVMTLTexture *)tex nvLevelView:level] : NULL; }
static void *nvmtl_cube_faces_view(void *tex) { return tex ? [(__bridge NVMTLTexture *)tex nvCubeFaces] : NULL; }
__attribute__((constructor)) static void nvmtl_conf_knobs(void)
{
    static _Atomic int s_done;
    if (atomic_exchange_explicit(&s_done, 1, memory_order_acq_rel)) return;
    nvmtl_uma_reap_hook = nvmtl_res2_reap;
    nvmtl_cube_faces_hook = nvmtl_cube_faces_view;
    nvmtl_level_view_hook = nvmtl_level_view;
#if NVMTL_RELEASE
    { extern char **environ; char *names[256]; unsigned n = 0;
      const int ugid = issetugid();
      for (char **e = environ; e && *e && n < 256; e++)
          if (!strncmp(*e, "NVMTL_", 6) || !strncmp(*e, "NVK_", 4) || !strncmp(*e, "NAK_", 4) || !strncmp(*e, "NVRM_", 5)) {
              const char *eq = strchr(*e, '='); if (!eq) continue;
              const size_t klen = (size_t)(eq - *e);
              /* Preserve r59 cache control, emergency kill-switch, and non-setugid staged ICD/xlate overrides. */
              if ((klen == 18 && !memcmp(*e, "NVMTL_LEGACY_CACHE", 18)) ||
                  (klen == 13 && !memcmp(*e, "NVMTL_FSCACHE", 13)) ||
                  (klen == 13 && !memcmp(*e, "NVMTL_RECIPES", 13)) ||
                  (klen == 20 && !memcmp(*e, "NVMTL_FSCACHE_RW_DIR", 20)) ||
                  (klen == 20 && !memcmp(*e, "NVMTL_FSCACHE_MAX_MB", 20)) ||
                  (klen == 22 && !memcmp(*e, "NVMTL_SYSTEM_CACHE_DIR", 22)) ||
                  (!ugid && klen == 13 && !memcmp(*e, "NVMTL_ICD_LIB", 13)) ||
                  (!ugid && klen == 15 && !memcmp(*e, "NVMTL_XLATE_LIB", 15)))
                  continue;
              names[n] = strndup(*e, klen); if (names[n]) n++; }
      for (unsigned i = 0; i < n; i++) { unsetenv(names[i]); free(names[i]); } }
#endif
    unsigned forgot = 0;
    { const char *rec = getenv("NVMTL_CONF_SET");
      if (rec && *rec) { char *dup = strdup(rec), *save = NULL;
          for (char *kv = dup ? strtok_r(dup, ";", &save) : NULL; kv; kv = strtok_r(NULL, ";", &save)) {
              char *eq = strchr(kv, '='); if (!eq) continue; *eq = 0;
              const char *now = getenv(kv);
              if (now && !strcmp(now, eq + 1)) { unsetenv(kv); forgot++; }
          }
          free(dup); }
      unsetenv("NVMTL_CONF_SET"); }
    char recbuf[2048]; size_t recn = 0; recbuf[0] = 0;
    FILE *f = fopen("/Library/GPUBundles/nvmtl/nvrm610.conf", "r");
    if (!f) { if (forgot) nvlog("conf: forgot %u inherited knob(s); no conf file", forgot); return; }
    char line[512];
    unsigned took = 0;
    while (fgets(line, sizeof line, f)) {
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '#' || *p == '\n' || !*p) continue;
        char *eq = strchr(p, '=');
        if (!eq) continue;
        *eq = 0;
        char *key = p, *val = eq + 1;
        char *end = key + strlen(key);
        while (end > key && (end[-1] == ' ' || end[-1] == '\t')) *--end = 0;
        end = val + strlen(val);
        while (end > val && (end[-1] == '\n' || end[-1] == '\r' || end[-1] == ' ' || end[-1] == '\t')) *--end = 0;
        // NVMTL_* covers NVMTL_ANGLE_METAL, NVMTL_YUV422, NVMTL_FCWARM, NVMTL_FCWARM_WORKERS, NVMTL_FCWARM_JOIN_SEC, etc.; INTEL_DEBUG & MESA_*: ANV A/Bs and cache
        if (strncmp(key, "NVMTL_", 6) && strncmp(key, "NVK_", 4) && strncmp(key, "NVRM_", 5) &&
            strncmp(key, "MESA_", 5) && strncmp(key, "XEVDEC_", 7) && strncmp(key, "ANV_", 4) &&
            strcmp(key, "INTEL_DEBUG")) continue;
        if (getenv(key)) continue;
        if (setenv(key, val, 0) == 0) { took++;
            int k = snprintf(recbuf + recn, sizeof recbuf - recn, "%s%s=%s", recn ? ";" : "", key, val);
            if (k > 0 && (size_t)k < sizeof recbuf - recn) recn += (size_t)k; else recbuf[recn] = 0; }
    }
    fclose(f);
    if (recn) setenv("NVMTL_CONF_SET", recbuf, 1);
    if (took || forgot) nvlog("conf: %u knob(s) read from /Library/GPUBundles/nvmtl/nvrm610.conf, %u inherited conf knob(s) forgotten first (the environment still wins)", took, forgot);
}
static int nvmtl_dontcare_clears(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_DONTCARE_CLEARS"); on = (e && *e && *e != '0') ? 1 : 0; }
    return on;
}
static inline int nvmtl_load_keeps(MTLLoadAction a) {
    return a == MTLLoadActionLoad || (a == MTLLoadActionDontCare && !nvmtl_dontcare_clears());
}
static void nvmtl_res3_note_use(NVMTLBuffer *b);
static inline void nvmtl_res3_wait_move(int *rs) { while (__atomic_load_n(rs, __ATOMIC_ACQUIRE) == 2) sched_yield(); }
static void nvmtl_res2_kick(int scan);
static _Atomic int gRes2Scan;
static Class gNVMTLTexClass;
static nvmtl_resref_waiter gResRefWaiter = NVMTL_RESREF_WAITER_INIT;
static void nvmtl_resref_wait_zero(int *refs, const char *what) {
    if (nvmtl_resref_wait_zero_ns(&gResRefWaiter, refs, 10000000000ull) != 0) {
        nvlog("waitUntilComplete (%s) gave up after 10 s - %d command buffer(s) still name it",
              what ? what : "?", __atomic_load_n(refs, __ATOMIC_ACQUIRE));
    }
}
static inline void nvmtl_resref(id o, int d) {
    if (!gNVMTLTexClass) gNVMTLTexClass = [NVMTLTexture class];
    if (![o isKindOfClass:gNVMTLTexClass]) {
        static Class BC; if (!BC) BC = [NVMTLBuffer class];
        if (object_getClass(o) != BC) return;
        NVMTLBuffer *b = o;
        const int v = nvmtl_resref_adjust_and_wake(&gResRefWaiter, &b->_resRefs, d);
        if (d > 0) { __atomic_store_n(&b->_useEp, nvmtl_ep_now(), __ATOMIC_RELEASE); nvmtl_res3_wait_move(&b->_rstate); nvmtl_res3_note_use(b); }
        else if (v == 0 && __atomic_load_n(&b->_wantOn, __ATOMIC_ACQUIRE)) nvmtl_res2_kick(1);
        return;
    }
    NVMTLTexture *t = o; if (t->_parent) t = t->_parent;
    const int v = nvmtl_resref_adjust_and_wake(&gResRefWaiter, &t->_resRefs, d);
    if (d > 0) { __atomic_store_n(&t->_useEp, nvmtl_ep_now(), __ATOMIC_RELEASE); nvmtl_res3_wait_move(&t->_rstate);
                 nvmtl_res2_note_use(t); }
    else if (v == 0 && __atomic_load_n(&t->_wantOn, __ATOMIC_ACQUIRE)) nvmtl_res2_kick(1);
}
static inline void nvmtl_writeref(id o, int d) {
    if (!gNVMTLTexClass) gNVMTLTexClass = [NVMTLTexture class];
    if (![o isKindOfClass:gNVMTLTexClass]) {
        static Class BC; if (!BC) BC = [NVMTLBuffer class];
        if (object_getClass(o) != BC && ![o isKindOfClass:BC]) return;
        NVMTLBuffer *b = o;
        (void)nvmtl_resref_adjust_and_wake(&gResRefWaiter, &b->_writeRefs, d);
        return;
    }
    NVMTLTexture *t = o; if (t->_parent) t = t->_parent;
    (void)nvmtl_resref_adjust_and_wake(&gResRefWaiter, &t->_writeRefs, d);
    NVMTLBuffer *bb = t->_backBuf;
    if (bb) (void)nvmtl_resref_adjust_and_wake(&gResRefWaiter, &bb->_writeRefs, d);
}
static inline void nvmtl_setref(id o, int d, BOOL writeOnly) {
    if (writeOnly) nvmtl_writeref(o, d);
    else nvmtl_resref(o, d);
}
// A Metal object is equal only to itself, so the set hashes and compares pointers: NSMutableSet sends -hash and
// -isEqual: to every object it probes, two message sends per lookup on every bind of every draw (addObject: was the
// top plugin leaf on a game's render-encoding threads). CFRetain/CFRelease keep the set's ownership unchanged.
static NSMutableSet *nvmtl_identity_set(NSUInteger cap) {
    CFSetCallBacks cb = kCFTypeSetCallBacks; cb.equal = NULL; cb.hash = NULL;
    return (__bridge_transfer NSMutableSet *)CFSetCreateMutable(kCFAllocatorDefault, (CFIndex)cap, &cb);
}
@implementation NVMTLResSet
- (instancetype)init { if ((self = [super init])) _s = nvmtl_identity_set(0); return self; }
- (instancetype)initWithCapacity:(NSUInteger)n { if ((self = [super init])) _s = nvmtl_identity_set(n); return self; }
- (instancetype)initForTransfer { return [super init]; }
// 10-07 (a user's crash report, RTX 5060 Ti): Hackintool died in -[__NSSetM member:] under -addObject:, called
// from setFragmentTexture on CoreAnimation's async-render workqueue thread. NSMutableSet is not thread-safe and nothing
// here serialised it, so every operation now holds _lk. Enumeration hands out a snapshot, never the live set.
- (NSUInteger)count { os_unfair_lock_lock(&_lk); NSUInteger n = _s.count; os_unfair_lock_unlock(&_lk); return n; }
- (id)member:(id)o { os_unfair_lock_lock(&_lk); id m = [_s member:o]; os_unfair_lock_unlock(&_lk); return m; }
- (NSArray *)nvmtlSnapshot { os_unfair_lock_lock(&_lk); NSArray *a = _s.allObjects; os_unfair_lock_unlock(&_lk); return a ?: @[]; }
- (NSEnumerator *)objectEnumerator { return [[self nvmtlSnapshot] objectEnumerator]; }
// for-in runs only over a command buffer part's own copy (one thread), never over a set still being encoded into
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)st objects:(id __unsafe_unretained [])b count:(NSUInteger)n {
    return [_s countByEnumeratingWithState:st objects:b count:n]; }
// _mru: objects added lately, each in the set until it is removed (the set retains it, so its address cannot be reused
// while it is listed). Encoders add the same few buffers, pipelines and samplers draw after draw (Apple's GL rebinds its
// vertex, index and uniform buffers for every draw), and a hit skips the set's hash lookup.
- (void)addObject:(id)o NVMTL_BORROWED { nvmtl_resset_add(self, o); }
- (void)removeObject:(id)o { if (!o) return; os_unfair_lock_lock(&_lk); id member = [_s member:o];
    if (member) { [_s removeObject:member]; const void *mp = (__bridge const void *)member; const unsigned sl = nvmtl_mru_slot(mp);
        if (_mru[sl] == mp) __atomic_store_n(&_mru[sl], NULL, __ATOMIC_RELAXED); }
    const BOOL tw = _tracksWrites;
    os_unfair_lock_unlock(&_lk); if (member) nvmtl_setref(member, -1, tw); }
// Clearing, copying and sealing never go through -allObjects. That array is autoreleased into the CALLER's pool, and
// these run on the app's own commit thread: Geekbench 7 never drains that pool, so every resource a command buffer had
// ever touched stayed alive, and Super Resolution filled VRAM with 9 MB MPS buffers until allocations were refused.
// The sets below are owned (+1) and released at the end of scope.
- (void)removeAllObjects {
    if (!self.count) return; // Final seal normally moved every member under the same lock.
    NSMutableSet *fresh = nvmtl_identity_set(0), *old;
    os_unfair_lock_lock(&_lk);
    for (unsigned i = 0; i < 64; i++) __atomic_store_n(&_mru[i], NULL, __ATOMIC_RELAXED);
    old = _s; _s = fresh; const BOOL tw = _tracksWrites; os_unfair_lock_unlock(&_lk);
    for (id o in old) nvmtl_setref(o, -1, tw); }
- (id)copyWithZone:(NSZone *)z {
    const BOOL tw = _tracksWrites;
    if (!tw) atomic_fetch_add(&gRes2Tick, 1);
    NVMTLResSet *c = [[NVMTLResSet alloc] initForTransfer];
    c->_tracksWrites = tw;
    os_unfair_lock_lock(&_lk); NSMutableSet *m = [_s mutableCopy]; os_unfair_lock_unlock(&_lk);
    c->_s = m;
    for (id o in m) nvmtl_setref(o, 1, tw);
    return c; }
- (id)mutableCopyWithZone:(NSZone *)z { return [self copyWithZone:z]; }
// Moves every member into a new set and empties this one in a single locked step. Sealing a submission part used to
// copy and then clear in two steps, so a resource another thread bound in between was released by the clear without
// being in the part: the command buffer stopped holding it while the GPU work still used it. Membership moves to one
// new owner, so each resource's residency count is unchanged; the new set's -dealloc gives it back.
- (NVMTLResSet *)nvmtlTakeAll {
    const BOOL tw = _tracksWrites;
    if (!tw) atomic_fetch_add(&gRes2Tick, 1);
    NVMTLResSet *taken = [[NVMTLResSet alloc] initForTransfer]; taken->_tracksWrites = tw;
    os_unfair_lock_lock(&_lk);
    for (unsigned i = 0; i < 64; i++) __atomic_store_n(&_mru[i], NULL, __ATOMIC_RELAXED);
    taken->_s = _s; _s = nil; os_unfair_lock_unlock(&_lk);
    return taken; }
- (void)dealloc { const BOOL tw = _tracksWrites; for (id o in _s) nvmtl_setref(o, -1, tw); }
@end
__attribute__((noinline, visibility("hidden")))
void nvmtl_resset_add_slow(__unsafe_unretained NVMTLResSet *set, __unsafe_unretained id o) {
    os_unfair_lock_lock(&set->_lk);
    // nvmtlTakeAll leaves no set behind: only a restart or a late add needs a new one
    if (!set->_s) set->_s = nvmtl_identity_set(0);
    id member = [set->_s member:o];
    const BOOL had = member != nil;
    if (!had) { [set->_s addObject:o]; member = o; }
    // An equal object need not be the object retained by NSMutableSet. Cache only the retained member's address.
    const void *mp = (__bridge const void *)member;
    __atomic_store_n(&set->_mru[nvmtl_mru_slot(mp)], mp, __ATOMIC_RELAXED);
    const BOOL tw = set->_tracksWrites;
    os_unfair_lock_unlock(&set->_lk);
    if (!had) nvmtl_setref(o, 1, tw);
}

static BOOL nvmtl_purge_eligible(NVMTLTexture *t) {
    return !t->_parent && !t->_viewParent && !t->_backBuf && !t->_heap && !t->_subHeap && !t->_surf && !t->_vramOn && !t->_ownView
        && !t->_shareable && !t->_resid && !__atomic_load_n(&t->_nviews, __ATOMIC_ACQUIRE) && t->_i.img && !t->_i.placed
        && t->_i.usage && !t->_i.vfl && t->_i.samples <= 1 && !(t->_i.usage & 0x20u )
        // a swizzled sampling view (MTLTextureDescriptor.swizzle) is made against this VkImage; re-homing the memory
        // recreates the image and would leave that view pointing at the destroyed one
        && !t->_swzView && !t->_y422;
}
static uint64_t nvmtl_purge_reclaim(uint64_t need) {
    NSArray *all = nil;
    os_unfair_lock_lock(&gPurgeLock); all = gPurgeVol.count ? gPurgeVol.allObjects : nil; os_unfair_lock_unlock(&gPurgeLock);
    if (!all.count) return 0;
    uint64_t freed = 0; unsigned n = 0, busy = 0, inel = 0, fail = 0;
    for (int pass = 0; pass < 2 && freed < need; pass++)
        for (id o in all) {
            if (freed >= need) break;
            if (![o isKindOfClass:[NVMTLTexture class]]) continue;
            NVMTLTexture *t = o;
            uint32_t st = pass ? MTLPurgeableStateVolatile : MTLPurgeableStateEmpty;
            if (__atomic_load_n(&t->_purge, __ATOMIC_ACQUIRE) != st || t->_i.sysmem) continue;
            if (!nvmtl_purge_eligible(t)) { inel++; continue; }
            int z = 0; if (!__atomic_compare_exchange_n(&t->_rstate, &z, 2, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) continue;
            uint32_t want = st;
            if (!__atomic_compare_exchange_n(&t->_purge, &want, (uint32_t)MTLPurgeableStateEmpty, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
                __atomic_store_n(&t->_rstate, 0, __ATOMIC_RELEASE); continue; }
            int rc = -1, isBusy = 0, isInel = 0;
            uint64_t was = 0;
            @synchronized (t) {
                if (__atomic_load_n(&t->_resRefs, __ATOMIC_ACQUIRE)) isBusy = 1;
                else if (t->_resid || __atomic_load_n(&t->_nviews, __ATOMIC_ACQUIRE)) isInel = 1;
                else {
                    was = t->_i.alloc;
                    if (t->_cubeFaces) { nvmtl_vk_image_view_destroy(t->_cubeFaces); t->_cubeFaces = NULL; }
                    [t nvmtlDropLevelViews];
                    rc = nvmtl_vk_image_reback(&t->_i, 1, t->_i.a8);
                }
            }
            if (isBusy || isInel) {
                if (isBusy) busy++; else inel++;
                uint32_t e = MTLPurgeableStateEmpty;
                __atomic_compare_exchange_n(&t->_purge, &e, st, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
                __atomic_store_n(&t->_rstate, 0, __ATOMIC_RELEASE); continue; }
            if (rc == 0) {
                freed += was; n++; __atomic_store_n(&t->_rstate, 1, __ATOMIC_RELEASE);
            } else {
                fail++; uint32_t e = MTLPurgeableStateEmpty;
                __atomic_compare_exchange_n(&t->_purge, &e, st, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
                __atomic_store_n(&t->_rstate, 0, __ATOMIC_RELEASE); }
        }
    uint64_t s[6]; nvmtl_vk_res1_stats(s);
    nvlog("residency (res1): the wall is %llu MB short -> purged %u textures, %llu MB of VRAM given back (Empty/Volatile -> system memory, "
          "contents discarded as Metal allows); %u in use by a command buffer, %u not movable, %u rebuild failed; ever: %llu purged "
          "(%llu MB), %llu paged back on (%llu MB), %llu page-ons refused, %llu wall calls",
          (unsigned long long)(need >> 20), n, (unsigned long long)(freed >> 20), busy, inel, fail,
          (unsigned long long)s[0], (unsigned long long)s[3], (unsigned long long)s[1], (unsigned long long)s[4],
          (unsigned long long)s[2], (unsigned long long)s[5]);
    return freed;
}
extern uint64_t (*nvmtl_reclaim_hook)(uint64_t need);
static int nvmtl_res1_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_NO_PURGE_RECLAIM"); on = !(e && e[0] == '1');
        /* shortcut: UMA has no non-DEVICE_LOCAL spill memory type and relies on XNU's unified VM pager/compressor */
        if (on && nvmtl_vk_init() == 0 && !nvmtl_vk_has_sysmem_spill()) on = 0;
        nvlog("residency (res1): purge under VRAM pressure %s (NVMTL_NO_PURGE_RECLAIM=%s)", on ? "ON" : "OFF", e ? e : "unset"); }
    return on;
}

#define NVMTL_EPN 256
static _Atomic uint64_t gRes2Epoch = 1, gRes2Drained;
static _Atomic int gRes2EpLive[NVMTL_EPN];
static uint64_t nvmtl_ep_enter(void) { const uint64_t e = atomic_load(&gRes2Epoch); atomic_fetch_add(&gRes2EpLive[e % NVMTL_EPN], 1); return e; }
static _Atomic unsigned gGraveN;
static void nvmtl_res2_cb_done(NVMTLCommandBuffer *cb) {
    const uint64_t e = __atomic_exchange_n(&cb->_rep, 0, __ATOMIC_ACQ_REL);
    if (!e) return;
    atomic_fetch_sub(&gRes2EpLive[e % NVMTL_EPN], 1);
    if (atomic_load(&gGraveN) || atomic_load(&gRes2Scan)) nvmtl_res2_kick(0);
}
static void nvmtl_ep_drain(void) {
    const uint64_t cur = atomic_load(&gRes2Epoch); uint64_t d = atomic_load(&gRes2Drained);
    while (d + 1 < cur && atomic_load(&gRes2EpLive[(d + 1) % NVMTL_EPN]) == 0) d++;
    atomic_store(&gRes2Drained, d);
}
uint64_t nvmtl_ep_now(void) { return atomic_load(&gRes2Epoch); }
uint64_t nvmtl_ep_drained(void) { nvmtl_ep_drain(); return atomic_load(&gRes2Drained); }
static BOOL nvmtl_ep_room(void) { return atomic_load(&gRes2Epoch) + 2 - atomic_load(&gRes2Drained) < NVMTL_EPN; }
void nvmtl_ep_step(void) { if (nvmtl_ep_room()) atomic_fetch_add(&gRes2Epoch, 1); }
typedef struct { nvk_image img; void *extra_view; uint64_t ep; } nvmtl_grave;
static os_unfair_lock gGraveLock = OS_UNFAIR_LOCK_INIT;
static nvmtl_grave *gGrave; static unsigned gGraveCap; static uint64_t gGraveBytes, gGraveVram, gGraveFreed;
static void nvmtl_res2_reap(void) {
    nvmtl_ep_drain();
    const uint64_t d = atomic_load(&gRes2Drained);
    os_unfair_lock_lock(&gGraveLock);
    unsigned n = atomic_load(&gGraveN), k = 0;
    for (unsigned j = 0; j < n; j++) {
        if (gGrave[j].ep <= d) {
            gGraveBytes -= gGrave[j].img.alloc; if (!gGrave[j].img.sysmem) gGraveVram -= gGrave[j].img.alloc;
            if (gGrave[j].extra_view) nvmtl_vk_image_view_destroy(gGrave[j].extra_view);
            nvmtl_vk_image_free_backing(&gGrave[j].img); gGraveFreed++;
        } else gGrave[k++] = gGrave[j];
    }
    atomic_store(&gGraveN, k);
    os_unfair_lock_unlock(&gGraveLock);
}
static void nvmtl_grave_put(const nvk_image *old, void *extra_view) {
    os_unfair_lock_lock(&gGraveLock);
    unsigned n = atomic_load(&gGraveN);
    if (n == gGraveCap) { unsigned c = gGraveCap ? gGraveCap * 2 : 64; nvmtl_grave *g = realloc(gGrave, c * sizeof *g); if (g) { gGrave = g; gGraveCap = c; } }
    if (n < gGraveCap) {
        gGrave[n].img = *old; gGrave[n].extra_view = extra_view; gGrave[n].ep = atomic_load(&gRes2Epoch);
        gGraveBytes += old->alloc; if (!old->sysmem) gGraveVram += old->alloc;
        atomic_store(&gGraveN, n + 1);
    } else { nvk_image leak = *old; (void)leak; (void)extra_view;
        nvlog("residency (res2): graveyard realloc FAILED - an old %llu MB backing is LEAKED, not freed in use", (unsigned long long)(old->alloc >> 20)); }
    os_unfair_lock_unlock(&gGraveLock);
}
static int gRes2On = -1; static uint64_t gRes2Cold, gRes2Hot, gRes2Margin;
static int nvmtl_res2_on(void) {
    if (gRes2On < 0) {
        const char *e = getenv("NVMTL_NO_RES2"), *c = getenv("NVMTL_RES2_COLD"), *h = getenv("NVMTL_RES2_HOT"), *m = getenv("NVMTL_RES2_MARGIN_MB");
        gRes2Cold = c && *c ? strtoull(c, NULL, 10) : 600;
        gRes2Hot = h && *h ? strtoull(h, NULL, 10) : 120;
        gRes2Margin = (m && *m ? strtoull(m, NULL, 10) : 256) << 20;
        gRes2On = !(e && e[0] == '1');
        /* shortcut: UMA has no non-DEVICE_LOCAL spill memory type and relies on XNU's unified VM pager/compressor */
        if (gRes2On && nvmtl_vk_init() == 0 && !nvmtl_vk_has_sysmem_spill()) gRes2On = 0;
        nvlog("residency (res2): LRU page-off/page-on %s (NVMTL_NO_RES2=%s) - cold %llu ticks, hot %llu ticks, margin %llu MB",
              gRes2On ? "ON" : "OFF", e ? e : "unset", (unsigned long long)gRes2Cold, (unsigned long long)gRes2Hot, (unsigned long long)(gRes2Margin >> 20));
    }
    return gRes2On;
}
static BOOL nvmtl_res2_movable(NVMTLTexture *t) {
    return !t->_parent && !t->_viewParent && !t->_backBuf && !t->_heap && !t->_subHeap && !t->_surf && !t->_vramOn && !t->_ownView
        && !t->_shareable && !__atomic_load_n(&t->_nviews, __ATOMIC_ACQUIRE) && t->_i.img && !t->_i.placed && t->_i.usage
        && !t->_i.vfl && t->_i.samples <= 1 && !(t->_i.usage & 0x20u );
}
static os_unfair_lock gRes2RegLock = OS_UNFAIR_LOCK_INIT;
static NSHashTable *gRes2Reg;
extern void (*nvmtl_res2_pressure_hook)(uint64_t want);
static _Atomic uint64_t gRes2Want;
static void nvmtl_res2_pressure(uint64_t want) {
    uint64_t w = atomic_load(&gRes2Want); while (want > w && !atomic_compare_exchange_weak(&gRes2Want, &w, want)) {}
    nvmtl_res2_kick(1);
}
static void nvmtl_res2_note_use(NVMTLTexture *t) {
    __atomic_store_n(&t->_lastUse, atomic_load(&gRes2Tick), __ATOMIC_RELAXED);
    if (!__atomic_load_n(&t->_lruReg, __ATOMIC_ACQUIRE)) {
        int z = 0;
        if (__atomic_compare_exchange_n(&t->_lruReg, &z, 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE) && nvmtl_res2_on() && nvmtl_res2_movable(t)) {
            os_unfair_lock_lock(&gRes2RegLock);
            if (!gRes2Reg) gRes2Reg = [NSHashTable weakObjectsHashTable];
            [gRes2Reg addObject:t];
            os_unfair_lock_unlock(&gRes2RegLock);
            if (!nvmtl_res2_pressure_hook) nvmtl_res2_pressure_hook = nvmtl_res2_pressure;
            if (!nvmtl_res2_evict_hook) nvmtl_res2_evict_hook = nvmtl_res2_evict;
        }
    }
    if (t->_i.sysmem && !__atomic_load_n(&t->_rstate, __ATOMIC_ACQUIRE) && !__atomic_load_n(&t->_wantOn, __ATOMIC_ACQUIRE)
        && __atomic_load_n(&t->_lruReg, __ATOMIC_ACQUIRE) && nvmtl_res2_on() && nvmtl_res2_movable(t))
        __atomic_store_n(&t->_wantOn, 1, __ATOMIC_RELEASE);
}
static dispatch_queue_t gRes2Q; static _Atomic int gRes2Pending, gRes2Scan; static _Atomic uint64_t gRes2LastNs;
static void nvmtl_res2_pass(void);
static os_unfair_lock gRes2PassLock = OS_UNFAIR_LOCK_INIT;
static __thread int gRes2InPass;
static uint64_t gRes2EvictCalls, gRes2EvictBytes;
static _Atomic int gRes2Force;
static void nvmtl_res2_pass_guarded(int from_worker) {
    if (gRes2InPass) return;
    if (!os_unfair_lock_trylock(&gRes2PassLock)) {
        if (from_worker) { nvmtl_res2_kick(1); return; }
        const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); int got = 0;
        while (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0 < 30000000ull) { usleep(200); if (os_unfair_lock_trylock(&gRes2PassLock)) { got = 1; break; } }
        if (!got) { static unsigned said; if (said++ < 4) nvlog("residency (res2): allocating thread waited 30 ms for the pager and gave up - this allocation spills"); return; }
    }
    gRes2InPass = 1;
    nvmtl_res2_pass();
    gRes2InPass = 0;
    os_unfair_lock_unlock(&gRes2PassLock);
}
static uint64_t nvmtl_res2_evict(uint64_t want) {
    const int force = (int)(want >> 63); want &= ~(1ull << 63);
    if (gRes2On != 1 || !want || gRes2InPass) return 0;
    if (force) atomic_store(&gRes2Force, 1);
    const uint64_t before = nvmtl_vk_vram_free_now();
    uint64_t w = atomic_load(&gRes2Want);
    do { if (want <= w) break; } while (!atomic_compare_exchange_weak(&gRes2Want, &w, want));
    atomic_store(&gRes2Scan, 1);
    @autoreleasepool { nvmtl_res2_pass_guarded(0); }
    uint64_t after = nvmtl_vk_vram_free_now();
    static _Atomic uint64_t blindUntil;
    if (after <= before && gGraveVram && clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) >= atomic_load(&blindUntil)) {
        const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        while (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0 < 16000000ull) {
            usleep(1000); nvmtl_res2_reap(); after = nvmtl_vk_vram_free_now();
            if (after > before) break;
        }
        if (after <= before) { atomic_store(&blindUntil, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 250000000ull);
            static unsigned said; if (said++ < 4 || said % 256 == 0)
                nvlog("residency (res2): waited 16 ms for %llu MB of evicted VRAM to drain and it did not - this allocation spills (%u)",
                      (unsigned long long)(gGraveVram >> 20), said); }
    }
    const uint64_t freed = after > before ? after - before : 0;
    gRes2EvictCalls++; gRes2EvictBytes += freed;
    return freed;
}
static void nvmtl_res2_kick(int scan) {
    if (gRes2On != 1) return;
    if (scan) atomic_store(&gRes2Scan, 1);
    int z = 0; if (!atomic_compare_exchange_strong(&gRes2Pending, &z, 1)) return;
    static dispatch_once_t once; dispatch_once(&once, ^{ gRes2Q = dispatch_queue_create("nvmtl.residency", DISPATCH_QUEUE_SERIAL); });
    const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), last = atomic_load(&gRes2LastNs);
    const int64_t wait = last && now - last < 16000000ull ? (int64_t)(16000000ull - (now - last)) : 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, wait), gRes2Q, ^{
        atomic_store(&gRes2Pending, 0);
        @autoreleasepool { nvmtl_res2_pass_guarded(1); }
        atomic_store(&gRes2LastNs, clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW));
    });
}
extern int nvmtl_vk_mig_batch_begin(void); extern int nvmtl_vk_mig_batch_end(void);
static int gRes2Batching;
typedef struct { __unsafe_unretained NVMTLTexture *t; nvk_image old; void *extra_view; } nvmtl_pend_t;
static nvmtl_pend_t *gPend; static unsigned gPendN, gPendCap; static uint64_t gBatchN, gBatchMoves;
static void nvmtl_grave_put(const nvk_image *old, void *extra_view);
static void nvmtl_res2_batch_end(void);
static void nvmtl_res2_pend(NVMTLTexture *t, const nvk_image *old, void *extra_view) {
    if (gPendN == gPendCap) { unsigned c = gPendCap ? gPendCap * 2 : 128; nvmtl_pend_t *n = realloc(gPend, c * sizeof *n); if (n) { gPend = n; gPendCap = c; } }
    if (gPendN < gPendCap) { gPend[gPendN].t = t; gPend[gPendN].old = *old; gPend[gPendN].extra_view = extra_view; gPendN++; }
    else { nvmtl_res2_batch_end(); nvmtl_grave_put(old, extra_view); __atomic_store_n(&t->_rstate, 0, __ATOMIC_RELEASE); }
    if (gPendN >= 128) { nvmtl_res2_batch_end(); nvmtl_vk_mig_batch_begin(); }
}
static void nvmtl_res2_batch_end(void) {
    (void)nvmtl_vk_mig_batch_end();
    for (unsigned k = 0; k < gPendN; k++) { nvmtl_grave_put(&gPend[k].old, gPend[k].extra_view); __atomic_store_n(&gPend[k].t->_rstate, 0, __ATOMIC_RELEASE); }
    if (gPendN) { gBatchN++; gBatchMoves += gPendN;
        static unsigned said; if (said++ < 4 || said % 256 == 0) nvlog("residency (res2): evict-batch %llu: %u textures copied in ONE submission (%llu moves in %llu batches)",
            (unsigned long long)gBatchN, gPendN, (unsigned long long)gBatchMoves, (unsigned long long)gBatchN); }
    gPendN = 0;
}
static nvmtl_heap_views nvmtl_texture_heap_views(NVMTLTexture *t) {
    if (t->_tbView) return (nvmtl_heap_views){ NULL, NULL, t->_tbView, t->_tbStorage ? t->_tbView : NULL };
    // Even a refused storage format needs a low index, so its write lands on the dummy.
    return (nvmtl_heap_views){ .sample = [t nvsampleview],
        .storage = t->_stex && nvmtl_usage_wants_storage(t->_usage) ? [t nvview] : NULL,
        .write_usage = nvmtl_usage_wants_storage(t->_usage) };
}
static int nvmtl_res2_move(NVMTLTexture *t, int to_sys) {
    int z = 0; if (!__atomic_compare_exchange_n(&t->_rstate, &z, 2, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) return 1;
    int r = 1, held = 0;
    @synchronized (t) {
        if (!t->_swzView && !t->_levelViews && !__atomic_load_n(&t->_resRefs, __ATOMIC_ACQUIRE) && !__atomic_load_n(&t->_nviews, __ATOMIC_ACQUIRE) && __atomic_load_n(&t->_useEp, __ATOMIC_ACQUIRE) <= atomic_load(&gRes2Drained)) {
            nvk_image old; memset(&old, 0, sizeof old);
            r = nvmtl_vk_image_migrate(&t->_i, to_sys, t->_i.a8, &old);
            if (r == 0) {
                void *oldCube = t->_cubeFaces; t->_cubeFaces = NULL;
                const uint64_t trid = __atomic_load_n(&t->_resid, __ATOMIC_ACQUIRE);
                if (trid & (1ull << 62)) nvmtl_vk_bindless_rewrite((uint32_t)trid, nvmtl_texture_heap_views(t));
                if (gRes2Batching) { nvmtl_res2_pend(t, &old, oldCube); held = 1; }
                else nvmtl_grave_put(&old, oldCube);
            }
        }
    }
    if (!held) __atomic_store_n(&t->_rstate, 0, __ATOMIC_RELEASE);
    return r;
}
static Class gNVMTLBufClass;
static BOOL nvmtl_res3_movable(NVMTLBuffer *b) {
    if (!gNVMTLBufClass) gNVMTLBufClass = [NVMTLBuffer class];
    return object_getClass(b) == gNVMTLBufClass && b->_storage == MTLStorageModePrivate && b->_b.sparse && b->_b.buf && b->_b.mem
        && !b->_b.map && !b->_heap && !b->_subHeap && !b->_hostPtr && !b->_shadow.buf && !__atomic_load_n(&b->_texSeen, __ATOMIC_ACQUIRE) && !b->_nbpk && !b->_subPlaced
        && !b->_b.pool && !b->_b.placed && !b->_b.imported && !b->_b.bar1 && !b->_b.moff;
}
static void nvmtl_res3_note_use(NVMTLBuffer *b) {
    __atomic_store_n(&b->_lastUse, atomic_load(&gRes2Tick), __ATOMIC_RELAXED);
    if (!b->_b.sparse) return;
    if (!__atomic_load_n(&b->_lruReg, __ATOMIC_ACQUIRE)) {
        int z = 0;
        if (__atomic_compare_exchange_n(&b->_lruReg, &z, 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE) && nvmtl_res2_on() && nvmtl_res3_movable(b)) {
            os_unfair_lock_lock(&gRes2RegLock);
            if (!gRes2Reg) gRes2Reg = [NSHashTable weakObjectsHashTable];
            [gRes2Reg addObject:b];
            os_unfair_lock_unlock(&gRes2RegLock);
            if (!nvmtl_res2_pressure_hook) nvmtl_res2_pressure_hook = nvmtl_res2_pressure;
            if (!nvmtl_res2_evict_hook) nvmtl_res2_evict_hook = nvmtl_res2_evict;
        }
    }
    if (b->_b.sysmem && !__atomic_load_n(&b->_rstate, __ATOMIC_ACQUIRE) && !__atomic_load_n(&b->_wantOn, __ATOMIC_ACQUIRE)
        && __atomic_load_n(&b->_lruReg, __ATOMIC_ACQUIRE) && nvmtl_res2_on() && nvmtl_res3_movable(b))
        __atomic_store_n(&b->_wantOn, 1, __ATOMIC_RELEASE);
}
static int nvmtl_res3_move(NVMTLBuffer *b, int to_sys) {
    int z = 0; if (!__atomic_compare_exchange_n(&b->_rstate, &z, 2, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) return 1;
    int r = 1;
    if (!__atomic_load_n(&b->_resRefs, __ATOMIC_ACQUIRE) && __atomic_load_n(&b->_useEp, __ATOMIC_ACQUIRE) <= atomic_load(&gRes2Drained))
        r = nvmtl_vk_buffer_migrate(&b->_b, to_sys);
    __atomic_store_n(&b->_rstate, 0, __ATOMIC_RELEASE);
    return r;
}
static inline BOOL r2_tex(id o) { return [o isKindOfClass:gNVMTLTexClass]; }
static inline int *r2_rst(id o)  { if (r2_tex(o)) { NVMTLTexture *t = o; return &t->_rstate; }  NVMTLBuffer *b = o; return &b->_rstate; }
static inline int *r2_refs(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return &t->_resRefs; } NVMTLBuffer *b = o; return &b->_resRefs; }
static inline int *r2_want(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return &t->_wantOn; }  NVMTLBuffer *b = o; return &b->_wantOn; }
static inline uint64_t *r2_useEp(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return &t->_useEp; } NVMTLBuffer *b = o; return &b->_useEp; }
static inline uint64_t *r2_last(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return &t->_lastUse; } NVMTLBuffer *b = o; return &b->_lastUse; }
static inline uint32_t r2_purge(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return __atomic_load_n(&t->_purge, __ATOMIC_ACQUIRE); }
                                        NVMTLBuffer *b = o; return __atomic_load_n(&b->_purge, __ATOMIC_ACQUIRE); }
static inline int r2_sys(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return t->_i.sysmem != 0; } NVMTLBuffer *b = o; return b->_b.sysmem != 0; }
static inline uint64_t r2_alloc(id o) { if (r2_tex(o)) { NVMTLTexture *t = o; return t->_i.alloc; } NVMTLBuffer *b = o; return b->_b.alloc; }
static inline BOOL r2_movable(id o) { return r2_tex(o) ? (((NVMTLTexture *)o)->_i.img && nvmtl_res2_movable(o)) : nvmtl_res3_movable(o); }
static inline int r2_move(id o, int to_sys) { return r2_tex(o) ? nvmtl_res2_move(o, to_sys) : nvmtl_res3_move(o, to_sys); }
static void nvmtl_res2_pass(void) {
    nvmtl_res2_reap();
    if (!atomic_exchange(&gRes2Scan, 0)) return;
    NSArray *all = nil;
    os_unfair_lock_lock(&gRes2RegLock); all = gRes2Reg.count ? gRes2Reg.allObjects : nil; os_unfair_lock_unlock(&gRes2RegLock);
    const uint64_t want = atomic_exchange(&gRes2Want, 0);
    if (!all.count) return;
    if (!gNVMTLTexClass) gNVMTLTexClass = [NVMTLTexture class];
    if (!nvmtl_ep_room()) { nvlog("residency (res2): PAUSED - a command buffer from %llu epochs ago has not completed; nothing moves until it does",
                                  (unsigned long long)(atomic_load(&gRes2Epoch) - atomic_load(&gRes2Drained))); return; }
    const uint64_t tick = atomic_load(&gRes2Tick);
    NSMutableArray *cold = [NSMutableArray new], *hot = [NSMutableArray new];
    const uint64_t drained = atomic_load(&gRes2Drained); unsigned undrained = 0;
    for (id o in all) {
        if (__atomic_load_n(r2_rst(o), __ATOMIC_ACQUIRE) || !r2_movable(o)) continue;
        if (__atomic_load_n(r2_useEp(o), __ATOMIC_ACQUIRE) > drained) { undrained++; continue; }
        const uint32_t ps = r2_purge(o);
        const uint64_t lu = __atomic_load_n(r2_last(o), __ATOMIC_RELAXED);
        if (!r2_sys(o)) {
            if (lu + (want ? 0 : gRes2Cold) <= tick && (ps == 0 || ps == MTLPurgeableStateNonVolatile) && !__atomic_load_n(r2_refs(o), __ATOMIC_ACQUIRE)) [cold addObject:o];
        } else if (__atomic_load_n(r2_want(o), __ATOMIC_ACQUIRE) || lu + gRes2Hot >= tick) [hot addObject:o];
    }
    [cold sortUsingComparator:^NSComparisonResult(id a, id b) { uint64_t x = *r2_last(a), y = *r2_last(b); return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame; }];
    [hot sortUsingComparator:^NSComparisonResult(id a, id b) { uint64_t x = *r2_last(a), y = *r2_last(b); return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame; }];
    unsigned on = 0, off = 0, onB = 0, offB = 0, busy = 0, noroom = 0; uint64_t onM = 0, offM = 0;
    const uint64_t coldest = cold.count ? tick - *r2_last(cold[0]) : 0;
    NSUInteger ci = 0;
    for (id t in (want ? @[] : hot)) {
        if (__atomic_load_n(r2_refs(t), __ATOMIC_ACQUIRE)) { busy++; continue; }
        const uint64_t need = r2_alloc(t);
        if (!nvmtl_vk_vram_room(need)) {
            uint64_t pending = 0;
            while (ci < cold.count && pending < need + gRes2Margin) {
                id v = cold[ci++];
                if (*r2_last(v) + gRes2Cold > *r2_last(t)) continue;
                const uint64_t a = r2_alloc(v); const BOOL vb = !r2_tex(v);
                if (r2_move(v, 1) == 0) { off++; offB += vb; offM += a; pending += a; }
            }
            noroom++;
            continue;
        }
        const uint64_t a = r2_alloc(t); const BOOL tb = !r2_tex(t);
        if (r2_move(t, 0) == 0) { on++; onB += tb; onM += a; __atomic_store_n(r2_want(t), 0, __ATOMIC_RELEASE); }
    }
    if (want) {
        const uint64_t target = nvmtl_vk_vram_headroom() + gRes2Margin + want;
        if (nvmtl_vk_mig_batch_begin() == 0) gRes2Batching = 1;
        { static unsigned said; if (said++ < 16 || said % 1024 == 0)
            nvlog("residency (res2): pressure pass wants %llu MB - registry %lu, victims left %lu of %lu, "
                  "stranded %lu, undrained %u, in use %u, free %llu MB + graveyard %llu MB vs target %llu MB",
                  (unsigned long long)(want >> 20), (unsigned long)all.count,
                  (unsigned long)(cold.count > ci ? cold.count - ci : 0), (unsigned long)cold.count,
                  (unsigned long)hot.count, undrained, busy,
                  (unsigned long long)(nvmtl_vk_vram_free_now() >> 20),
                  (unsigned long long)(gGraveVram >> 20), (unsigned long long)(target >> 20)); }
        const int force = atomic_exchange(&gRes2Force, 0);
        const uint64_t f0 = nvmtl_vk_vram_free_now() + gGraveVram, cap = force ? want + gRes2Margin : (target > f0 ? target - f0 : 0); uint64_t movedM = 0;
        while (ci < cold.count && movedM < cap && (force || nvmtl_vk_vram_free_now() + gGraveVram < target)) {
            id v = cold[ci++]; const uint64_t a = r2_alloc(v); const BOOL vb = !r2_tex(v);
            if (r2_move(v, 1) == 0) { off++; offB += vb; offM += a; movedM += a; }
        }
        if (gRes2Batching) { nvmtl_res2_batch_end(); gRes2Batching = 0; }
    }
    if (on || off) {
        if (nvmtl_ep_room()) atomic_fetch_add(&gRes2Epoch, 1);
        uint64_t s[5], s3[6]; nvmtl_vk_res2_stats(s); nvmtl_vk_res3_stats(s3);
        nvlog("residency (res2): paged ON %u (%llu MB, %u buffers), paged OFF %u (%llu MB, %u buffers, coldest idle %llu ticks); %u in use, %u waiting for room; "
              "graveyard %u (%llu MB, %llu MB VRAM) freed %llu; free VRAM %llu MB; ever: textures off %llu (%llu MB) on %llu (%llu MB), %llu copy failures; "
              "buffers off %llu (%llu MB) on %llu (%llu MB), %llu stable-address buffers made (%llu in system memory at birth)",
              on, (unsigned long long)(onM >> 20), onB, off, (unsigned long long)(offM >> 20), offB, (unsigned long long)coldest, busy, noroom,
              atomic_load(&gGraveN), (unsigned long long)(gGraveBytes >> 20), (unsigned long long)(gGraveVram >> 20), (unsigned long long)gGraveFreed,
              (unsigned long long)(nvmtl_vk_vram_free_now() >> 20),
              (unsigned long long)s[0], (unsigned long long)s[2], (unsigned long long)s[1], (unsigned long long)s[3], (unsigned long long)s[4],
              (unsigned long long)s3[2], (unsigned long long)s3[4], (unsigned long long)s3[3], (unsigned long long)s3[5],
              (unsigned long long)s3[0], (unsigned long long)s3[1]);
    }
    if (noroom) { atomic_store(&gRes2Scan, 1); if (off) nvmtl_res2_kick(1); }
    if (undrained) { if (!(on || off) && nvmtl_ep_room()) atomic_fetch_add(&gRes2Epoch, 1); atomic_store(&gRes2Scan, 1); }
}

static void nvmtl_purge_track(id r, MTLPurgeableState s) {
    if (s != MTLPurgeableStateVolatile && s != MTLPurgeableStateEmpty && s != MTLPurgeableStateNonVolatile) return;
    os_unfair_lock_lock(&gPurgeLock);
    if (s == MTLPurgeableStateNonVolatile) { [gPurgeVol removeObject:r]; }
    else {
        if (!gPurgeVol) gPurgeVol = [NSHashTable weakObjectsHashTable];
        [gPurgeVol addObject:r];
        atomic_fetch_add(&gPurgeAsks, 1);
        nvmtl_purge_report_hook = nvmtl_purge_report;
        if (!nvmtl_reclaim_hook && nvmtl_res1_on()) nvmtl_reclaim_hook = nvmtl_purge_reclaim;
    }
    os_unfair_lock_unlock(&gPurgeLock);
}

static void nvmtl_purge_report(const char *why) {
    uint64_t nvol = 0, nemp = 0, bvol = 0, bemp = 0;
    NSArray *all = nil;
    os_unfair_lock_lock(&gPurgeLock);
    all = gPurgeVol.allObjects;
    os_unfair_lock_unlock(&gPurgeLock);
    for (id r in all) {
        uint32_t st = 0; uint64_t bytes = 0;
        if ([r isKindOfClass:[NVMTLTexture class]]) { NVMTLTexture *t = r; st = t->_purge; bytes = t->_i.alloc; }
        else if ([r isKindOfClass:[NVMTLBuffer class]]) { NVMTLBuffer *b = r; st = b->_purge; bytes = b->_b.alloc; }
        else continue;
        if (st == MTLPurgeableStateEmpty) { nemp++; bemp += bytes; }
        else if (st == MTLPurgeableStateVolatile) { nvol++; bvol += bytes; }
    }
    nvlog("purgeable at the %s spill: %llu Volatile holding %llu MB, %llu Empty holding %llu MB, of %llu asks ever"
          " - still marked after the res1 consumer ran (buffers, views, bindless or in-use textures): %llu MB Empty",
          why, (unsigned long long)nvol, (unsigned long long)(bvol >> 20),
          (unsigned long long)nemp, (unsigned long long)(bemp >> 20),
          (unsigned long long)atomic_load(&gPurgeAsks), (unsigned long long)(bemp >> 20));
}
static void nvmtl_pre_release(void *held) { @autoreleasepool { (void)CFBridgingRelease(held); } }
static void nvmtl_managed_flush(void) {
    if (!atomic_load(&gManagedAny) || gManagedInFlush) return;
    gManagedInFlush = 1;
    NSMutableArray *todo = [NSMutableArray new];
    os_unfair_lock_lock(&gManagedLock);
    for (NVMTLBuffer *b in gManagedDirty.allObjects) {
        if (b->_dirtyHi > b->_dirtyLo) [todo addObject:@[b, @(b->_dirtyLo), @(b->_dirtyHi)]];
        b->_dirtyLo = b->_dirtyHi = 0;
    }
    [gManagedDirty removeAllObjects]; atomic_store(&gManagedAny, 0);
    os_unfair_lock_unlock(&gManagedLock);
    if (todo.count && nvmtl_vk_pre_open()) {
        for (NSArray *t in todo) {
            NVMTLBuffer *b = t[0]; NSUInteger lo = [t[1] unsignedIntegerValue], n = [t[2] unsignedIntegerValue] - lo;
            if (nvmtl_vk_pre_copy(&b->_shadow, lo, &b->_b, lo, n))
                nvlog("managed: upload of %lu bytes at %lu FAILED - the GPU keeps the old bytes", (unsigned long)n, (unsigned long)lo);
        }
        nvmtl_pre_release_hook = nvmtl_pre_release;
        nvmtl_vk_pre_hold((__bridge_retained void *)todo);
    } else
    for (NSArray *t in todo) {
        NVMTLBuffer *b = t[0]; NSUInteger lo = [t[1] unsignedIntegerValue], n = [t[2] unsignedIntegerValue] - lo;
        if (nvmtl_vk_copy_buffer(nvmtl_device_queue(), &b->_shadow, lo, &b->_b, lo, n))
            nvlog("managed: upload of %lu bytes at %lu FAILED - the GPU keeps the old bytes", (unsigned long)n, (unsigned long)lo);
    }
    gManagedInFlush = 0;
}
static void nvmtl_presubmit(void);
static void nvmtl_managed_mark(NVMTLBuffer *b, NSUInteger lo, NSUInteger hi) {
    os_unfair_lock_lock(&gManagedLock);
    if (!gManagedDirty) gManagedDirty = [NSHashTable weakObjectsHashTable];
    if (b->_dirtyHi <= b->_dirtyLo) { b->_dirtyLo = lo; b->_dirtyHi = hi; }
    else { b->_dirtyLo = MIN(b->_dirtyLo, lo); b->_dirtyHi = MAX(b->_dirtyHi, hi); }
    @autoreleasepool { [gManagedDirty addObject:b]; } atomic_store(&gManagedAny, 1);
    nvmtl_pre_submit_hook = nvmtl_presubmit;
    os_unfair_lock_unlock(&gManagedLock);
}
static os_unfair_lock gZeroLock = OS_UNFAIR_LOCK_INIT;
static NSHashTable *gZeroOwed, *gMipsOwed;
static _Atomic int gZeroAny;
static __thread int gZeroInFlush;
static _Atomic unsigned long long gZeroHostN, gZeroHostB, gZeroGpuN, gZeroGpuB;
static int nvmtl_zero_mode(void) {
    static int m = -1;
    if (m < 0) { const char *e = getenv("NVMTL_ZERO_FILL");
        m = !e ? 2 : (e[0] == '0' ? 0 : (strcmp(e, "host") == 0 ? 1 : 2));
        nvlog("zero-fill: new buffers %s (NVMTL_ZERO_FILL=%s)", m == 2 ? "are cleared - CPU-mapped by memset, Private by a GPU fill before the next submission"
              : m == 1 ? "are cleared only where the CPU maps them - Private keeps what VRAM held" : "are NOT cleared - they hold what the memory held", e ? e : "unset"); }
    return m;
}
static void nvmtl_zero_census(void) {
    nvlog("zero-fill census: %llu CPU-mapped buffers (%llu bytes) cleared by memset, %llu Private (%llu bytes) by the GPU",
          (unsigned long long)gZeroHostN, (unsigned long long)gZeroHostB, (unsigned long long)gZeroGpuN, (unsigned long long)gZeroGpuB);
}
// Clears a Private buffer, or a texture whose memory was another texture's; c: NULL in the prologue of a submission. Returns the bytes.
static size_t nvmtl_zero_one(nvk_cmdbuf *c, id x) {
    if ([x isKindOfClass:[NVMTLTexture class]]) {
        nvk_image *i = &((NVMTLTexture *)x)->_i;
        i->stale = 0;
        if (nvmtl_vk_zero_image(c, i) == 0) return i->alloc;
        nvlog("zero-fill: a texture could not be cleared - it holds what its memory held"); return 0;
    }
    nvk_buffer *b = &((NVMTLBuffer *)x)->_b; const size_t w = b->size;
    return b->buf && w && (c ? nvmtl_vk_cmd_fill_buffer(c, b, 0, w, 0) : nvmtl_vk_pre_fill(b, 0, w, 0)) == 0 ? w : 0;
}
static size_t nvmtl_mips_one(nvk_cmdbuf *c, NVMTLTexture *t) {
    if (nvmtl_vk_fill_mipmaps(c, &t->_i)) nvlog("the smaller levels of a texture could not be made");
    return 0;
}
static void nvmtl_zero_flush(void) {
    if (!atomic_load(&gZeroAny) || gZeroInFlush) return;
    gZeroInFlush = 1;
    os_unfair_lock_lock(&gZeroLock);
    NSMutableArray *todo = [NSMutableArray new];
    for (id x in gZeroOwed.allObjects)   // its own upload may have cleared a texture
        if (![x isKindOfClass:[NVMTLTexture class]] || ((NVMTLTexture *)x)->_i.stale == 2) [todo addObject:x];
    const NSUInteger clears = todo.count;
    for (NVMTLTexture *t in gMipsOwed.allObjects) if (!t->_mipsWritten) [todo addObject:t];
    [gZeroOwed removeAllObjects]; [gMipsOwed removeAllObjects]; atomic_store(&gZeroAny, 0);
    os_unfair_lock_unlock(&gZeroLock);
    nvk_cmdbuf c; unsigned n = 0; size_t bytes = 0; NSUInteger at = 0;
    if (todo.count && nvmtl_vk_pre_open()) {
        for (id x in todo) { const size_t w = at++ < clears ? nvmtl_zero_one(NULL, x) : nvmtl_mips_one(NULL, x); n += w != 0; bytes += w; }
        nvmtl_pre_release_hook = nvmtl_pre_release;
        nvmtl_vk_pre_hold((__bridge_retained void *)todo);
        const unsigned long long k = atomic_fetch_add(&gZeroGpuN, n); gZeroGpuB += bytes;
        if (n && (!k || (k >> 12) != ((k + n) >> 12))) nvmtl_zero_census();
    } else if (todo.count && nvmtl_vk_cmd_begin(nvmtl_device_queue(), &c) == 0) {
        for (id x in todo) { const size_t w = at++ < clears ? nvmtl_zero_one(&c, x) : nvmtl_mips_one(&c, x); n += w != 0; bytes += w; }
        if (nvmtl_vk_submit_wait(&c)) nvlog("zero-fill: GPU clear of %u Private buffers (%zu bytes) FAILED - they hold what VRAM held", n, bytes);
        else { const unsigned long long k = atomic_fetch_add(&gZeroGpuN, n); gZeroGpuB += bytes;
               if (n && (!k || (k >> 12) != ((k + n) >> 12))) nvmtl_zero_census(); }
    } else if (todo.count) nvlog("zero-fill: no command buffer for %lu Private clears - they hold what VRAM held", (unsigned long)todo.count);
    gZeroInFlush = 0;
}
static void nvmtl_presubmit(void) { @autoreleasepool { nvmtl_zero_flush(); } @autoreleasepool { nvmtl_managed_flush(); } }
static int nvmtl_mzero_on(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_MANAGED_EAGER_ZERO"); on = !(e && e[0] == '1');
        nvlog("zero-fill: managed buffers %s (NVMTL_MANAGED_EAGER_ZERO=%s)", on ? "clear their VRAM copy on the GPU before the next submit and their CPU copy on first CPU touch"
              : "memset their CPU copy at creation and upload it (old)", e ? e : "unset"); }
    return on;
}
// Zeros before the next submission, whichever command buffer that is: every use of `x` comes after it.
static void nvmtl_zero_owe(id x) {
    os_unfair_lock_lock(&gZeroLock);
    if (!gZeroOwed) gZeroOwed = [NSHashTable weakObjectsHashTable];
    @autoreleasepool { [gZeroOwed addObject:x]; }
    atomic_store(&gZeroAny, 1);
    nvmtl_pre_submit_hook = nvmtl_presubmit;
    os_unfair_lock_unlock(&gZeroLock);
}
/* Core Animation copies only level 0 of the mipmapped texture it draws a Dock badge digit into and samples it trilinear: the
 * levels nobody wrote are made from level 0. Metal leaves them undefined, and a command buffer that is encoded later may write
 * them and run earlier. So a copy only notes its texture. The levels are made in the prologue of the first submission after
 * the copy's, if no submitted command wrote one; a render or compute encoder that follows in the same command buffer
 * starts a new part for it. */
// Not in a heap: its memory may belong to another resource later in the same command buffer. There the levels are made with the copy, and a write counts when it is encoded.
static BOOL nvmtl_mips_at_once(NVMTLTexture *t) { return t->_heap || t->_subHeap; }
static BOOL nvmtl_mips_filled_after(NVMTLCommandBuffer *cb, NVMTLTexture *t) { return !t->_mipsWritten && ![cb->_mipWrites containsObject:t]; }
static void nvmtl_mips_written(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    t = t->_parent ?: t;
    if (t->_i.mips <= 1 || t->_mipsWritten) return;
    if (nvmtl_mips_at_once(t)) { t->_mipsWritten = YES; return; }
    [cb->_mipFills removeObject:t];
    if (!cb->_mipWrites) cb->_mipWrites = [NSMutableSet new];
    [cb->_mipWrites addObject:t];
}
void nvmtl_mips_owe(NVMTLTexture *t) {
    if (t->_mipsWritten) return;
    os_unfair_lock_lock(&gZeroLock);
    if (!gMipsOwed) gMipsOwed = [NSHashTable weakObjectsHashTable];
    @autoreleasepool { [gMipsOwed addObject:t]; }
    atomic_store(&gZeroAny, 1);
    nvmtl_pre_submit_hook = nvmtl_presubmit;
    os_unfair_lock_unlock(&gZeroLock);
}
static void nvmtl_zero_new_buffer(NVMTLBuffer *b, NSUInteger len) {
    const int m = nvmtl_zero_mode();
    if (!m || !b || !len) return;
    const int mz = b->_shadow.map && m >= 2 && b->_b.buf && !b->_b.map && nvmtl_mzero_on();
    if (mz) __atomic_store_n(&b->_zshadow, 1, __ATOMIC_RELEASE);
    if (b->_shadow.map && !mz) {
        memset(b->_shadow.map, 0, len); nvmtl_managed_mark(b, 0, MIN((NSUInteger)b->_b.size, len));
    } else if (b->_b.map && !mz) {
        memset(b->_b.map, 0, len);
    } else {
        if (m >= 2 && b->_b.buf) nvmtl_zero_owe(b);
        return;
    }
    const unsigned long long k = atomic_fetch_add(&gZeroHostN, 1); gZeroHostB += len;
    if (!k || ((k + 1) & 0xFFF) == 0) nvmtl_zero_census();
}
#define NVMTL_BUFPARK 4
static _Atomic uint64_t gBTNew, gBTRecycled, gBTParked, gBTEvicted;
static void nvmtl_buftex_census(const char *what) {
    const uint64_t n = atomic_load(&gBTNew) + atomic_load(&gBTRecycled);
    if (n & (n - 1)) return;
    nvlog("buffer texture (%s): %llu new, %llu recycled, %llu parked, %llu evicted", what,
          (unsigned long long)atomic_load(&gBTNew), (unsigned long long)atomic_load(&gBTRecycled),
          (unsigned long long)atomic_load(&gBTParked), (unsigned long long)atomic_load(&gBTEvicted));
}
static int nvmtl_bpark_take(NVMTLBuffer *b, const uint32_t *key, nvk_image *out) {
    int got = -1;
    os_unfair_lock_lock(&b->_bpl);
    for (uint32_t k = b->_nbpk; k-- > 0; ) {
        nvmtl_park_t *p = &b->_bpk[k];
        if (memcmp(p->key, key, sizeof p->key)) continue;
        *out = p->img; memmove(p, p + 1, (size_t)(b->_nbpk - k - 1) * sizeof *p); b->_nbpk--; got = 0; break;
    }
    os_unfair_lock_unlock(&b->_bpl);
    return got;
}
static void nvmtl_bpark_put(NVMTLBuffer *b, nvk_image *img, const uint32_t *key) {
    nvk_image ev; int evict = 0, parked = 0;
    os_unfair_lock_lock(&b->_bpl);
    if (!b->_bpk) b->_bpk = calloc(NVMTL_BUFPARK, sizeof *b->_bpk);
    if (b->_bpk) {
        if (b->_nbpk == NVMTL_BUFPARK) { ev = b->_bpk[0].img; evict = 1;
            memmove(&b->_bpk[0], &b->_bpk[1], (NVMTL_BUFPARK - 1) * sizeof *b->_bpk); b->_nbpk--; }
        nvmtl_park_t *p = &b->_bpk[b->_nbpk++]; p->img = *img; memcpy(p->key, key, sizeof p->key); p->off = p->len = 0;
        parked = 1;
    }
    os_unfair_lock_unlock(&b->_bpl);
    if (parked) { memset(img, 0, sizeof *img); atomic_fetch_add(&gBTParked, 1); }
    if (evict) {
        NVMTLHeapLate *late = nvmtl_heap_late(b->_heap ?: b->_subHeap);
        if (late) late->_img[0] = ev; else nvmtl_vk_image_destroy(&ev);
        atomic_fetch_add(&gBTEvicted, 1); }
}
static NVMTLTexture *nvmtl_texbuf_make(NVMTLBuffer *b, MTLTextureDescriptor *d, NSUInteger offset)
{
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    extern nvk_queue *nvmtl_device_queue(void);
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (!b || !d || !d.width || d.width > UINT32_MAX || nvmtl_pixfmt_public(d.pixelFormat, &vkf, &bpp, &a8) || a8 || !bpp) {
        nvlog("texture buffer: format %lu width %lu is not carried -> nil", (unsigned long)d.pixelFormat, (unsigned long)d.width); return nil; }
    const size_t range = (size_t)d.width * bpp;
    NVMTLTexture *t = [NVMTLTexture new]; int st = 0;
    if (nvmtl_vk_texel_view_create(&b->_b, offset, range, vkf, nvmtl_usage_wants_storage((uint64_t)d.usage), &t->_tbAlias, &t->_tbView, &st)) {
        nvlog("texture buffer: %lu x fmt %lu at offset %lu of a %zu-byte buffer -> nil (reason above)", (unsigned long)d.width,
              (unsigned long)d.pixelFormat, (unsigned long)offset, b->_b.size); return nil; }
    t->_tbStorage = st != 0;
    t->_i.w = (uint32_t)d.width; t->_i.h = 1; t->_i.fmt = vkf; t->_i.bpp = bpp; t->_i.mtl_type = 9; t->_i.mips = 1; t->_i.layers = 1; t->_i.samples = 1;
    t->_q = nvmtl_device_queue(); t->_fmt = d.pixelFormat; t->_mips = 1; t->_usage = d.usage; t->_stex = NO;
    t->_backBuf = b; t->_backOff = offset; t->_backBPR = range;
    __atomic_store_n(&b->_texSeen, YES, __ATOMIC_RELEASE);
    nvlog("texture buffer: %lu texels fmt %lu (VkFormat %u, %s) at offset %lu -> %p", (unsigned long)d.width, (unsigned long)d.pixelFormat, vkf,
          st ? "read/write" : "read", (unsigned long)offset, (__bridge void *)t);
    return t;
}
@implementation NVMTLBuffer
- (IOSurfaceRef)iosurface { return (__bridge IOSurfaceRef)_bufferSurface; }
- (id<MTLTexture>)newTiledTextureWithDescriptor:(MTLTextureDescriptor *)d offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bpr {
    id<MTLTexture> t = [self newTextureWithDescriptor:d offset:offset bytesPerRow:bpr];
    if (t || !d) return t;
    void *base = [self contents];
    size_t sliceBytes = 0, endOff = 0;
    if (!base || d.textureType != MTLTextureType2D ||
        __builtin_mul_overflow((size_t)bpr, (size_t)d.height, &sliceBytes) ||
        __builtin_add_overflow((size_t)offset, sliceBytes, &endOff) ||
        endOff > _b.size) {
        nvlog("newTiledTextureWithDescriptor: %lux%lu bpr %lu off %lu: no linear view and no CPU copy (buffer %lu B) -> nil",
              (unsigned long)d.width, (unsigned long)d.height, (unsigned long)bpr, (unsigned long)offset, (unsigned long)_b.size);
        return nil; }
    // A one-time copy goes stale when the caller rewrites the bytes in place (the cursor's clear square on Intel, I-119),
    // so read-only views get a buffer of our own that is refilled from the caller's bytes at every submission.
    if (!nvmtl_usage_wants_storage(d.usage) && !(d.usage & MTLTextureUsageRenderTarget) && !getenv("NVMTL_NO_TILED_RESYNC")) {
        NVMTLBuffer *s = [NVMTLBuffer new];
        const size_t n = MIN(sliceBytes, _b.size - (size_t)offset);
        if (s && !nvmtl_vk_buffer_create(n, 1, &s->_b) && s->_b.map) {
            s->_storage = MTLStorageModeShared;
            memcpy(s->_b.map, (char *)base + offset, n);
            s->_hostPtr = (char *)base + offset; s->_hostLen = n;
            NVMTLBuffer *src = self;   // the caller's bytes live as long as the stand-in does
            s->_hostDealloc = ^(void *p, NSUInteger l) { (void)p; (void)l; (void)src; };
            // the copy below only ever filled level 0 of slice 0, so a single-level view loses nothing
            MTLTextureDescriptor *sd = [d copy]; sd.mipmapLevelCount = 1; sd.sampleCount = 1; sd.arrayLength = 1; sd.depth = 1;
            id<MTLTexture> v = [s newTextureWithDescriptor:sd offset:0 bytesPerRow:bpr];
            { static int said; if (said++ < 4) nvlog("newTiledTextureWithDescriptor: linear view refused (fmt %lu %lux%lu bpr %lu off %lu, buffer %lu B, usage 0x%lx, "
                  "mips %lu samples %lu array %lu depth %lu storage %lu, src storage %lu) -> %s",
                  (unsigned long)d.pixelFormat, (unsigned long)d.width, (unsigned long)d.height, (unsigned long)bpr, (unsigned long)offset,
                  (unsigned long)_b.size, (unsigned long)d.usage, (unsigned long)d.mipmapLevelCount, (unsigned long)d.sampleCount,
                  (unsigned long)d.arrayLength, (unsigned long)d.depth, (unsigned long)d.storageMode, (unsigned long)_storage,
                  v ? "view of a stand-in resynced at every submission" : "stand-in view also REFUSED, copied texture"); }
            if (v) return v;
        }
    }
    MTLTextureDescriptor *cd = [d copy]; cd.storageMode = MTLStorageModeShared;
    id<MTLTexture> c = [[self device] newTextureWithDescriptor:cd];
    if (c) [c replaceRegion:MTLRegionMake2D(0, 0, d.width, d.height) mipmapLevel:0 withBytes:(char *)base + offset bytesPerRow:bpr];
    { static int said; if (!said++) nvlog("newTiledTextureWithDescriptor: linear view refused -> copied texture (%lux%lu bpr %lu; said once)",
                                          (unsigned long)d.width, (unsigned long)d.height, (unsigned long)bpr); }
    return c;
}
- (id<MTLTexture>)newLinearTextureWithDescriptor:(MTLTextureDescriptor *)d offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bpr bytesPerImage:(NSUInteger)bpi {
    (void)bpi;
    return [self newTextureWithDescriptor:d offset:offset bytesPerRow:bpr];
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bpr {
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    if (!d) return nil;
    if (d.textureType == MTLTextureTypeTextureBuffer) return nvmtl_texbuf_make(self, d, offset);
    size_t w = d.width, h = d.height;
    // Zero-copy linear buffer alias when the caller asks for mipmapLevelCount > 1 on a flat buffer (e.g. WindowServer's
    // 108x108 mips=7 CoreUI icon/shadow strips): the buffer holds only level 0 at [offset .. offset + bpr*h], so clamping
    // the view to single-level aliases directly onto self->_b without allocating a stand-in or resyncing every submit!
    size_t aliasBytes = 0, aliasEnd = 0;
    if (d.textureType == MTLTextureType2D && d.mipmapLevelCount > 1 && d.sampleCount <= 1 && d.arrayLength <= 1 && d.depth <= 1
        && w > 0 && h > 0 && !(bpr % 32)
        && !__builtin_mul_overflow((size_t)bpr, h, &aliasBytes)
        && !__builtin_add_overflow((size_t)offset, aliasBytes, &aliasEnd)
        && aliasEnd <= _b.size) {
        MTLTextureDescriptor *sd = [d copy];
        sd.mipmapLevelCount = 1;
        id<MTLTexture> direct = [self newTextureWithDescriptor:sd offset:offset bytesPerRow:bpr];
        if (direct) return direct;
    }
    if (d.textureType != MTLTextureType2D || d.mipmapLevelCount > 1 || d.sampleCount > 1 || d.arrayLength > 1 || d.depth > 1
        || !w || !h || w > UINT32_MAX || h > UINT32_MAX) {
        nvlog("buffer newTextureWithDescriptor:offset:%lu bytesPerRow:%lu: type %lu %zux%zu (mips %lu, samples %lu, array %lu, depth %lu) "
              "is not built - only a 2D single-level linear view -> nil (REFUSED)", (unsigned long)offset, (unsigned long)bpr, (unsigned long)d.textureType,
              w, h, (unsigned long)d.mipmapLevelCount, (unsigned long)d.sampleCount, (unsigned long)d.arrayLength, (unsigned long)d.depth);
        return nil; }
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt_public(d.pixelFormat, &vkf, &bpp, &a8)) {
        nvlog("buffer newTextureWithDescriptor: pixelFormat %lu has no VkFormat -> nil (REFUSED)", (unsigned long)d.pixelFormat); return nil; }
    NVMTLTexture *t = [NVMTLTexture new];
    static int noRecycle = -1; if (noRecycle < 0) { noRecycle = getenv("NVMTL_NO_BUFTEX_RECYCLE") != NULL;
        nvlog("buffer texture: dres R3 recycle %s", noRecycle ? "OFF (NVMTL_NO_BUFTEX_RECYCLE)" : "ON"); }
    const int wantStex = nvmtl_usage_wants_storage((uint64_t)d.usage);
    const int wantRt = nvmtl_usage_wants_rt((uint64_t)d.usage);
    const uint32_t bkey[12] = { 2, (uint32_t)w, (uint32_t)h, vkf, bpp, (uint32_t)a8, (uint32_t)wantStex,
        (uint32_t)wantRt, (uint32_t)offset, (uint32_t)((uint64_t)offset >> 32), (uint32_t)bpr, (uint32_t)((uint64_t)bpr >> 32) };
    const BOOL brec = !noRecycle && _nbpk && nvmtl_bpark_take(self, bkey, &t->_i) == 0;
    if (!brec && nvmtl_vk_image_create_buffer_alias((uint32_t)w, (uint32_t)h, vkf, bpp, a8, wantStex,
                                           wantRt, &_b, offset, bpr, &t->_i)) {
        const size_t cdxCPUCapacity = _hostPtr && _hostLen < _b.size ? _hostLen : _b.size;
        // CDX read-only compatibility view: preserve the hardware pitch requirement,
        // repack rows into a private aligned backing, and resync on every submission.
        // Only the exact observed BGRA8 single-level, CPU-visible shader-read case.
        if (d.pixelFormat == MTLPixelFormatBGRA8Unorm && d.usage == MTLTextureUsageShaderRead
            && bpr && (bpr % 32) && bpr >= w * 4 && offset <= cdxCPUCapacity
            && h - 1 <= (SIZE_MAX - w * 4) / bpr
            && bpr * (h - 1) + w * 4 <= cdxCPUCapacity - offset && [self contents]
            && bpr <= SIZE_MAX - 255) {
            const size_t pitch = (bpr + 255) & ~(size_t)255;
            if (h <= SIZE_MAX / pitch) {
                NVMTLBuffer *sb = [NVMTLBuffer new];
                if (sb && !nvmtl_vk_buffer_create(pitch * h, 1, &sb->_b) && sb->_b.map) {
                    sb->_storage = MTLStorageModeShared;
                    sb->_rowSource = self; sb->_rowSourceOff = offset;
                    sb->_hostPtr = (char *)[self contents] + offset;
                    sb->_hostLen = bpr * (h - 1) + w * 4;
                    sb->_rowHostPitch = bpr; sb->_rowGPUPitch = pitch;
                    sb->_rowBytes = w * 4; sb->_rowCount = h;
                    memset(sb->_b.map, 0, pitch * h); nvmtl_buffer_sync_in(sb);
                    id<MTLTexture> v = [sb newTextureWithDescriptor:d offset:0 bytesPerRow:pitch];
                    if (v) { static unsigned said; if (said++ < 8) nvlog("CDX pitched readonly view: %zux%zu row %lu -> %zu, resync every submission", w, h, (unsigned long)bpr, pitch); return v; }
                }
            }
        }
        // <wtl> WindowServer's Terminal strips and iconservicesagent's icons ask for views that run past the end of their
        // buffer (mostly NoCopy, so no spare page): give those a stand-in sized to the view, refilled from the caller's bytes
        // at every submission it is used in (and copied back when written)
        size_t tailRows = 0, lastRow = 0, viewSpan = 0, need = 0, standinSize = 0;
        const BOOL standinMathOk =
            !__builtin_mul_overflow((size_t)bpr, h - 1u, &tailRows) &&
            !__builtin_mul_overflow(w, (size_t)bpp, &lastRow) &&
            !__builtin_add_overflow(tailRows, lastRow, &viewSpan) &&
            !__builtin_add_overflow((size_t)offset, viewSpan, &need) &&
            viewSpan <= SIZE_MAX - 4095u;
        if (standinMathOk) standinSize = (viewSpan + 4095u) & ~(size_t)4095u;
        if (standinMathOk && need > _b.size && (size_t)offset < _b.size &&
            standinSize >= (_b.size - (size_t)offset) && [self contents] && !getenv("NVMTL_NO_BUFTEX_STANDIN")) {
            NVMTLBuffer *sb = [NVMTLBuffer new];
            if (sb && !nvmtl_vk_buffer_create(standinSize, 1, &sb->_b) && sb->_b.map &&
                sb->_b.size >= (_b.size - (size_t)offset)) {
                sb->_storage = MTLStorageModeShared;
                sb->_hostPtr = (char *)[self contents] + offset; sb->_hostLen = _b.size - (size_t)offset;
                memcpy(sb->_b.map, sb->_hostPtr, sb->_hostLen); memset((char *)sb->_b.map + sb->_hostLen, 0, standinSize - sb->_hostLen);
                NVMTLBuffer *src = self;   // the caller's bytes live as long as the stand-in does
                sb->_hostDealloc = ^(void *p, NSUInteger l) { (void)p; (void)l; (void)src; };
                id<MTLTexture> v = [sb newTextureWithDescriptor:d offset:0 bytesPerRow:bpr];
                { static int said; if (said++ < 8) nvlog("buffer texture: %zux%zu pitch %lu runs %zu B past the %zu-byte buffer (usage 0x%lx) -> %s",
                      w, h, (unsigned long)bpr, need - _b.size, _b.size, (unsigned long)d.usage, v ? "view of a stand-in resynced at every submission" : "stand-in view also REFUSED"); }
                if (v) return v;
            }
        }
        // </wtl>
        nvlog("buffer newTextureWithDescriptor:offset:%lu bytesPerRow:%lu (%zux%zu fmt %lu, buffer %lu B, storage %lu) -> nil (reason above)",
              (unsigned long)offset, (unsigned long)bpr, w, h, (unsigned long)d.pixelFormat, (unsigned long)_b.size, (unsigned long)_storage);
        return nil; }
    t->_q = nvmtl_device_queue();
    t->_fmt = d.pixelFormat; t->_mips = 1;
    t->_stex = t->_i.storage && nvmtl_vk_storage_format(vkf) == vkf;
    t->_ropt |= (MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift;
    t->_usage = d.usage;
    t->_isDrawable = nvmtl_desc_is_drawable(d);
    __atomic_store_n(&_texSeen, YES, __ATOMIC_RELEASE);
    t->_backBuf = self; t->_backOff = offset; t->_backBPR = bpr;
    t->_bparkable = !noRecycle; memcpy(t->_pkey, bkey, sizeof bkey);
    atomic_fetch_add(brec ? &gBTRecycled : &gBTNew, 1); nvmtl_buftex_census(brec ? "recycled" : "new");
    nvmtl_texture_desc_swizzle(t, d);
    nvlog("buffer %p newTextureWithDescriptor:offset:%lu bytesPerRow:%lu -> %p (%zux%zu fmt %lu usage 0x%lx, storage %lu)", (__bridge void *)self,
          (unsigned long)offset, (unsigned long)bpr, (__bridge void *)t, w, h, (unsigned long)d.pixelFormat, (unsigned long)d.usage, (unsigned long)_storage);
    return t; }
- (void)setResponsibleProcess:(int)pid { static int said; if (!said++) nvlog("setResponsibleProcess: pid %d on a buffer - per-process attribution is not kept; nothing to set (said once)", pid); }
- (instancetype)initStandinWithDevice:(id)device bytesNoCopy:(void *)bytes length:(NSUInteger)length deallocator:(void (^)(void *, NSUInteger))deallocator {
    id d = device ? device : (id)gNVMTLMainDevice;
    id buf = [d newBufferWithBytesNoCopy:bytes length:length options:MTLResourceStorageModeShared deallocator:deallocator];
    { static int said; if (!said++) nvlog("initStandin: %lu-byte client-storage stand-in -> %s (said once)", (unsigned long)length,
                                          buf ? "a no-copy buffer over the caller's pages" : "nil (newBufferWithBytesNoCopy refused, reason above)"); }
    return buf;
}
- (NSUInteger)allocatedSize { return (NSUInteger)_b.size; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (MTLCPUCacheMode)cpuCacheMode { NVMTLBuffer *r = self; return nvmtl_res_cache(r->_heap ? r->_heap : r->_subHeap, r->_ropt); }
- (MTLHazardTrackingMode)hazardTrackingMode { NVMTLBuffer *r = self; return nvmtl_res_hazard(r->_heap ? r->_heap : r->_subHeap, r->_ropt); }
- (MTLResourceOptions)resourceOptions { return ((MTLResourceOptions)[self storageMode] << MTLResourceStorageModeShift) | (MTLResourceOptions)[self cpuCacheMode]
                                            | ((MTLResourceOptions)[self hazardTrackingMode] << MTLResourceHazardTrackingModeShift); }
- (BOOL)isAliasable { @synchronized (self) { return _aliased; } }
- (void)makeAliasable {
    NVMTLHeap *h = nil; NSUInteger c = 0, o = 0; BOOL p = NO;
    @synchronized (self) {
        if (!_subHeap || _aliased) return;
        h = _subHeap; c = _subCharge; _subCharge = 0; _aliased = YES;
        p = _subPlaced; o = _heapOffset; _subPlaced = NO;
    }
    if (c) { if (p) [h nvmtlGiveRange:o length:c]; [h nvmtlReleaseSubAllocation:c]; }
}
- (id<MTLBuffer>)remoteStorageBuffer { return nil; }
- (id<MTLBuffer>)newRemoteBufferViewForDevice:(id<MTLDevice>)d { return nil; }
- (kern_return_t)setOwnerWithIdentity:(task_id_token_t)t { return nvmtl_owner_check(t); }
- (uint64_t)gpuAddress { return nvmtl_vk_buffer_address(&_b); }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s {
    if (_heap || _subHeap || _hostPtr) return MTLPurgeableStateNonVolatile;
    MTLPurgeableState prev = nvmtl_purge(&_purge, s);
    nvmtl_purge_track(self, s);
    return prev;
}
- (void)addDebugMarker:(NSString *)m range:(NSRange)r {}
- (void)removeAllDebugMarkers {}
void nvmtl_vk_buffer_retire(nvk_buffer *b);
- (void)dealloc {
    void *deallocPtr = _hostPtr ?: (_shadow.map ?: _b.map);
    NSUInteger deallocLen = (NSUInteger)(_hostLen ?: (_shadow.size ?: _b.size));
    if (_b.buf && nvmtl_trace_on()) nvtrace("BUFFREE 0x%llx len %zu", (unsigned long long)nvmtl_vk_buffer_address(&_b), _b.size);
    NVMTLHeap *hp = _heap ?: _subHeap;
    for (uint32_t k = 0; k < _nbpk; k++) {
        NVMTLHeapLate *late = nvmtl_heap_late(hp);
        if (late) late->_img[0] = _bpk[k].img; else nvmtl_vk_image_destroy(&_bpk[k].img); }
    NVMTLHeapLate *late = _b.placed ? nil : nvmtl_heap_late(hp);   // a placed buffer owns no memory
    if (late) { late->_buf[0] = _b; late->_buf[1] = _shadow; memset(&_b, 0, sizeof _b); memset(&_shadow, 0, sizeof _shadow); }
    free(_bpk); _bpk = NULL; _nbpk = 0;
    if (_isRingChunk && _b.buf) {
        if (!nvmtl_vk_ring_chunk_push(&_b)) nvmtl_vk_buffer_retire(&_b);
    } else {
        nvmtl_vk_buffer_retire(&_b);
    }
    if (_shadow.buf) nvmtl_vk_buffer_retire(&_shadow);
    nvmtl_host_alias_free(self);   // <xegfx> before the deallocator: the caller may free the pages there
    if (_subHeap) { NVMTLHeap *h = _subHeap; NSUInteger c = _subCharge; _subHeap = nil; _subCharge = 0;
                    if (_subPlaced && c) { _subPlaced = NO; [h nvmtlGiveRange:_heapOffset length:c]; }
                    [h nvmtlReleaseSubAllocation:c]; }
    if (_hostDealloc) { void (^d)(void *, NSUInteger) = _hostDealloc; _hostDealloc = nil;
                        d(deallocPtr, deallocLen); } }
- (MTLStorageMode)storageMode { return _storage; }
- (void *)contents { nvmtl_buf_settle(self); return _shadow.map ? _shadow.map : (_hostPtr ? _hostPtr : _b.map); }
- (id<MTLHeap>)heap { return _heap ?: _subHeap; }
- (NSUInteger)heapOffset { return _heapOffset; }
- (NSUInteger)length { return _b.size; }
- (void)didModifyRange:(NSRange)r {
    nvmtl_buf_settle(self);
    if (_shadow.map) {
        if (r.location >= _b.size) return;
        NSUInteger n = MIN(r.length, _b.size - r.location);
        if (n) nvmtl_managed_mark(self, r.location, r.location + n);
        return;
    }
    if (!_hostPtr) return;
    if (_rowSource) { nvmtl_buffer_sync_in(self); return; }
    if (!r.length) return;
    os_unfair_lock_lock(&_hostSyncLock);
    const size_t lim = _b.size < _hostLen ? _b.size : _hostLen;
    if (!_hostPtr || !_b.map || !lim || _hostImmutable || (size_t)r.location >= lim) {
        os_unfair_lock_unlock(&_hostSyncLock);
        return;
    }
    if (!_hostAlias && !nvmtl_host_readable(self)) {
        os_unfair_lock_unlock(&_hostSyncLock);
        return;
    }
    char *host = (char *)nvmtl_host_alias_locked(self);
    if (!host) {
        os_unfair_lock_unlock(&_hostSyncLock);
        return;
    }
    const size_t off = (size_t)r.location;
    const size_t rem = lim - off;
    const size_t n = (size_t)r.length < rem ? (size_t)r.length : rem;
    const uint64_t t0 = nvmtl_perf_now();
    if (n) {
        memcpy((char *)_b.map + off, host + off, n);
        if (_syncSnap) memcpy((char *)_syncSnap + off, host + off, n);
    }
    os_unfair_lock_unlock(&_hostSyncLock);
    if (n) nvmtl_perf_note(NVP_SYNCIN, t0, n);
}
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
@end

#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
static int nvmtl_no_partial_companion(void) {
    static int off = -1;
    if (off < 0) {
        const char *e = getenv("NVMTL_NO_PARTIAL_COMPANION");
        off = (e && e[0] && e[0] != '0') ? 1 : 0;
    }
    return off;
}
static inline uint64_t nvmtl_cb_dirty_id(NVMTLCommandBuffer *cb) {
    if (!cb) return 0u;
    uint64_t cid = cb->_cbDirtyId;
    if (!cid) {
        static _Atomic uint64_t seq;
        cid = atomic_fetch_add_explicit(&seq, 1u, memory_order_relaxed) + 1u;
        cb->_cbDirtyId = cid;
    }
    return cid;
}
static nvmtl_cb_dirty_entry *nvmtl_surf_dirty_entry(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    if (!cb || !t) return NULL;
    NVMTLTexture *r = t->_parent ? t->_parent : t;
    if (!r->_surf) return NULL;
    (void)nvmtl_cb_dirty_id(cb);
    const BOOL firstInPart = !(cb->_surfDirty && [cb->_surfDirty containsObject:r]);
    if (!cb->_surfDirty) cb->_surfDirty = [NSMutableSet new];
    [cb->_surfDirty addObject:r];
    nvmtl_cb_dirty_entry *e = nvmtl_cb_dirty_map_get_or_add(&cb->_dirtyMap, (__bridge const void *)r);
    if (!e) {
        [cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorOutOfMemory
            userInfo:@{NSLocalizedDescriptionKey:@"Could not record the written surface"}]];
        return NULL;
    }
    if (firstInPart) {
        e->surfaceID = r->_surfSid;
        e->drawable = r->_isDrawable;
        e->hostImg = !!r->_hostImg;
        e->cbDirtyFull = nvmtl_no_partial_companion() ? 1u : 0u;
        e->cbDirtyValid = 0u;
        e->cbTouched = 0u;
        e->cbClearValid = 0u;
        e->cbBandMask = 0ULL;
        e->dx0 = e->dy0 = e->dx1 = e->dy1 = 0;
    }
    return e;
}
static void nvmtl_surf_dirty(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    (void)nvmtl_surf_dirty_entry(cb, t);
}
static void nvmtl_surf_dirty_full(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    nvmtl_cb_dirty_entry *e = nvmtl_surf_dirty_entry(cb, t);
    if (e) { e->cbTouched = 1u; e->cbDirtyFull = 1u; }
}
static void nvmtl_surf_dirty_clear(NVMTLCommandBuffer *cb, NVMTLTexture *t, const double clear4[4]) {
    nvmtl_cb_dirty_entry *e = nvmtl_surf_dirty_entry(cb, t);
    if (!e) return;
    e->cbTouched = 1u;
    if (e->cbDirtyFull || !clear4) { e->cbDirtyFull = 1u; return; }
    float norm[4];
    const float clear4f[4] = { (float)clear4[0], (float)clear4[1], (float)clear4[2], (float)clear4[3] };   // surfaces have no 32-bit integer formats
    nvmtl_ws_norm_clear_color(clear4f, norm);
    if (!e->cbClearValid) {
        memcpy(e->cbClearColor, norm, sizeof(norm));
        e->cbClearValid = 1u;
    } else if (memcmp(e->cbClearColor, norm, sizeof(norm)) != 0) {
        e->cbDirtyFull = 1u;
    }
}
static void nvmtl_surf_dirty_accum(NVMTLCommandBuffer *cb, NVMTLTexture *t, int32_t x0, int32_t y0, int32_t x1, int32_t y1) {
    if (!cb || !t) return;
    if (x1 <= x0 || y1 <= y0) return;
    nvmtl_cb_dirty_entry *e = nvmtl_surf_dirty_entry(cb, t);
    if (!e) return;
    e->cbTouched = 1u;
    if (e->cbDirtyFull) return;
    NVMTLTexture *r = t->_parent ? t->_parent : t;
    if (r->_i.h > 0u) e->cbBandMask |= nvmtl_band_mask_for_rows(y0, y1, r->_i.h);
    if (!e->cbDirtyValid) {
        e->dx0 = x0; e->dy0 = y0; e->dx1 = x1; e->dy1 = y1;
        e->cbDirtyValid = 1u;
    } else {
        if (x0 < e->dx0) e->dx0 = x0;
        if (y0 < e->dy0) e->dy0 = y0;
        if (x1 > e->dx1) e->dx1 = x1;
        if (y1 > e->dy1) e->dy1 = y1;
    }
}
static void nvmtl_surf_dirty_region(NVMTLCommandBuffer *cb, NVMTLTexture *t,
                                    uint32_t dstLevel, uint32_t dstSlice,
                                    MTLOrigin origin, MTLSize size) {
    if (!cb || !t) return;
    NVMTLTexture *r = t->_parent ? t->_parent : t;
    if (!r->_surf) return;
    int32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    if (nvmtl_blit_dirty_rect_bounds([r nvi]->mtl_type, dstLevel, dstSlice,
                                     (uint64_t)origin.x, (uint64_t)origin.y, (uint64_t)origin.z,
                                     (uint64_t)size.width, (uint64_t)size.height, (uint64_t)size.depth,
                                     &x0, &y0, &x1, &y1)) {
        nvmtl_surf_dirty_accum(cb, r, x0, y0, x1, y1);
    } else {
        nvmtl_surf_dirty_full(cb, r);
    }
}
static void nvmtl_retain_resource(NVMTLCommandBuffer *cb, id resource);
static void nvmtl_retain_write(NVMTLCommandBuffer *cb, id resource);
// Only kernel bindings can request a shader curve. Sampling always keeps the original view.
static void *nvmtl_storage_view_for(NVMTLCommandBuffer *cb, NVMTLTexture *t, BOOL writes, BOOL *twin, BOOL *curve) {
    *twin = NO;
    if (curve) *curve = NO;
    if (!t || !nvmtl_usage_wants_storage(t->_usage)) return NULL;
    if (t->_stex) return [t nvview];
    if (t->_fmt == MTLPixelFormatA8Unorm) return NULL;  // An R8 twin would store red.
    if ((curve || writes) && nvmtl_srgb8(t->_fmt) && [t nvi]->storage) {
        if (!curve) return NULL;
        void *view = [t nvLevelView:0];
        *curve = view != NULL;
        if (!view && writes)
            [cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                userInfo:@{NSLocalizedDescriptionKey: @"Cannot create the linear storage view for an sRGB texture"}]];
        return view;
    }

    // Only whole 2D images can use a copy. Cached IOSurface wrappers share the backing's copy.
    if (!writes || !cb || cb->_c.in_rp || t->_ownView) return NULL;
    NVMTLTexture *root = t->_parent ?: t;
    if (root->_parent) return NULL;
    nvk_image *im = [root nvi];
    if (!im || !im->img || !im->w || !im->h || (im->mips ? im->mips : 1) > 1 || (im->layers ? im->layers : 1) > 1
        || im->mtl_type != 2 || (im->samples ? im->samples : 1) > 1 || im->bw > 1) return NULL;
    // Created once per texture; two command buffers may encode the same texture on different threads at once.
    @synchronized (root) {
        if (!root->_stTwin.img) {
            if (root->_stTwinTried) return NULL;
            root->_stTwinTried = YES;
            // Narrow sRGB formats and tilings without a storage alias still need blit conversion.
            const int srgb = nvmtl_vk_srgb_format(im->fmt);
            if (nvmtl_vk_image_create_typed(im->w, im->h, srgb ? 97u : im->fmt, srgb ? 8u : im->bpp, 0, 1, 1, 2, 1, &root->_stTwin) || !root->_stTwin.storage) {
                if (root->_stTwin.img) nvmtl_vk_image_destroy(&root->_stTwin);
                memset(&root->_stTwin, 0, sizeof root->_stTwin);
                nvlog("storage twin: VkFormat %u %ux%u cannot be a storage image in optimal tiling either - shader writes to it are LOST", im->fmt, im->w, im->h);
                return NULL;
            }
            static int said; if (said++ < 4) nvlog("storage twin: %ux%u VkFormat %u%s is written through an optimal-tiled storage copy", im->w, im->h, im->fmt, root->_surf ? " (IOSurface)" : "");
        }
    }
    if (!cb->_stTwins) cb->_stTwins = [NSMutableSet new];
    if (![cb->_stTwins containsObject:root]) {
        if (root->_stTwin.fmt != im->fmt ? nvmtl_vk_cmd_blit_image_2d(&cb->_c, im, &root->_stTwin, im->w, im->h)
                                         : nvmtl_vk_cmd_copy_image_sub(&cb->_c, im, 0, 0, 0, 0, &root->_stTwin, 0, 0, 0, 0, im->w, im->h)) return NULL;
        if (nvmtl_vk_cmd_prepare_sampled_image(&cb->_c, im, 0)) return NULL;
        [cb->_stTwins addObject:root];
        nvmtl_retain_resource(cb, root);
        nvmtl_retain_write(cb, root);
    }
    if (nvmtl_vk_cmd_prepare_sampled_image(&cb->_c, &root->_stTwin, 1)) return NULL;
    *twin = YES;
    return root->_stTwin.view;
}
NSDictionary *nvmtl_function_reflection(NVMTLFunction *function);
static int nvmtl_function_write_tex_mask(NVMTLFunction *fn, uint64_t outMask[2]) {
    if (!fn) { outMask[0] = outMask[1] = 0ull; return -1; }
    int8_t st = __atomic_load_n(&fn->_writeTexState, __ATOMIC_ACQUIRE);
    if (st == 0) {
        @synchronized (fn) {
            st = __atomic_load_n(&fn->_writeTexState, __ATOMIC_RELAXED);
            if (st == 0) {
                uint64_t m[2] = { 0ull, 0ull };
                NSArray *bindings = nvmtl_function_reflection(fn)[@"bindings"];
                if ([bindings isKindOfClass:[NSArray class]]) {
                    for (NSDictionary *b in bindings) {
                        if (![b isKindOfClass:[NSDictionary class]]) continue;
                        NSString *kind = b[@"kind"], *access = b[@"access"];
                        if (![kind isKindOfClass:[NSString class]]) continue;
                        BOOL isTex = [kind isEqualToString:@"Texture"] || [kind isEqualToString:@"TextureArray"];
                        if ([kind isEqualToString:@"StorageImage"]
                            || (isTex && [access isKindOfClass:[NSString class]]
                                && ([access isEqualToString:@"Storage"]
                                    || [access isEqualToString:@"ReadWrite"]
                                    || [access isEqualToString:@"WriteOnly"]))) {
                            unsigned long idx = [b[@"metal_index"] unsignedLongValue];
                            unsigned long count = 1ul;
                            if ([kind isEqualToString:@"TextureArray"]) {
                                NSDictionary *desc = b[@"descriptor"];
                                NSNumber *cnt = [desc isKindOfClass:[NSDictionary class]] ? desc[@"count"] : nil;
                                count = [cnt isKindOfClass:[NSNumber class]] ? cnt.unsignedLongValue : NVMTL_CTEX_SLOTS;
                            }
                            for (unsigned long k = 0; k < count && idx + k < NVMTL_CTEX_SLOTS; k++) {
                                unsigned long slot = idx + k;
                                m[slot >> 6] |= 1ull << (slot & 63u);
                            }
                        }
                    }
                    st = 1;
                } else {
                    st = -1;
                }
                fn->_writeTexMask[0] = m[0];
                fn->_writeTexMask[1] = m[1];
                __atomic_store_n(&fn->_writeTexState, st, __ATOMIC_RELEASE);
            }
        }
    }
    outMask[0] = fn->_writeTexMask[0];
    outMask[1] = fn->_writeTexMask[1];
    return (int)st;
}
static BOOL nvmtl_function_writes_texture(NVMTLFunction *fn, NSUInteger index) {
    if (!fn) return NO;
    if (index < NVMTL_CTEX_SLOTS) {
        uint64_t m[2] = { 0ull, 0ull };
        if (nvmtl_function_write_tex_mask(fn, m) <= 0) return NO;
        return (m[index >> 6] & (1ull << (index & 63u))) != 0ull;
    }
    NSArray *bindings = nvmtl_function_reflection(fn)[@"bindings"];
    if (![bindings isKindOfClass:[NSArray class]]) return NO;
    for (NSDictionary *b in bindings) {
        if (![b isKindOfClass:[NSDictionary class]] || [b[@"metal_index"] unsignedLongValue] != index) continue;
        NSString *kind = b[@"kind"], *access = b[@"access"];
        if (![kind isKindOfClass:[NSString class]] || [kind hasPrefix:@"Embedded"] || [kind isEqualToString:@"Buffer"] || [kind isEqualToString:@"Sampler"]
            || [kind isEqualToString:@"StaticSampler"]) continue;
        if ([kind isEqualToString:@"StorageImage"] || ([access isKindOfClass:[NSString class]] && ([access isEqualToString:@"Storage"] || [access isEqualToString:@"ReadWrite"] || [access isEqualToString:@"WriteOnly"]))) return YES;
    }
    return NO;
}
// `fn`: the kernel just dispatched. A texture it does not write stays as it is: its memory can belong to another resource of the heap by now.
static void nvmtl_storage_twins_out(NVMTLCommandBuffer *cb, NVMTLFunction *fn) {
    uint64_t writes[2];
    if (nvmtl_function_write_tex_mask(fn, writes) <= 0) writes[0] = writes[1] = ~0ull;   // not known: any copy that is bound now
    for (NVMTLTexture *t in cb->_stTwins) {
        if (!nvmtl_vk_twin_written(&cb->_c, NVMTL_SET_VERTEX, t->_stTwin.view, writes)) continue;
        nvk_image *im = [t nvi];
        if (t->_stTwin.fmt != im->fmt ? nvmtl_vk_cmd_blit_image_2d(&cb->_c, &t->_stTwin, im, im->w, im->h)
                                      : nvmtl_vk_cmd_copy_image_sub(&cb->_c, &t->_stTwin, 0, 0, 0, 0, im, 0, 0, 0, 0, im->w, im->h)) {
            nvlog("storage twin: copy back to the %ux%u texture FAILED", im->w, im->h); continue; }
        nvmtl_vk_cmd_prepare_sampled_image(&cb->_c, &t->_stTwin, 1);
        nvmtl_surf_dirty_full(cb, t);
    }
}
static int g_trace_lines;
static int g_trace_bigonly, g_trace_mute;
static int nvmtl_trace_on(void) {
#if NVMTL_RELEASE
    return 0;   // the request files are refused in release builds (nvmtl_rel_access), so tracing never turns on
#endif
    static uint64_t next; static int on;
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    static int cap = 2500;
    if (now >= next) { next = now + 250000000ull; int was = on; on = access("/tmp/nvmtl-trace-request", F_OK) == 0;
        g_trace_bigonly = on && access("/tmp/nvmtl-trace-big", F_OK) == 0; if (!g_trace_bigonly) g_trace_mute = 0;
        if (on && !was) { g_trace_lines = 0; cap = access("/tmp/nvmtl-trace-huge", F_OK) == 0 ? 600000 : access("/tmp/nvmtl-trace-long", F_OK) == 0 ? 20000 : 2500; } }
    return on && !g_trace_mute && g_trace_lines < cap;
}
static int nvtrace_scope(uint32_t w, uint32_t h) { int was = g_trace_mute; g_trace_mute = 0; (void)nvmtl_trace_on();
    g_trace_mute = g_trace_bigonly && (w < 1000 || h < 100); return was; }
// What WindowServer draws, one line per pass and draw: /tmp/nvmtl-ws-<pid>.txt while /Library/GPUBundles/nvmtl/ws-trace
// exists (only root can create it). Asked once per WindowServer commit, at most four times a second.
static _Atomic int g_ws_trace = -1;   // the file, -1 while off
static void nvmtl_ws_trace_poll(void) {
    static os_unfair_lock l = OS_UNFAIR_LOCK_INIT; static uint64_t next; const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (now < next || !os_unfair_lock_trylock(&l)) return;
    next = now + 250000000ull;
    const BOOL want = access("/Library/GPUBundles/nvmtl/ws-trace", F_OK) == 0;
    if (want && g_ws_trace < 0) { char p[64]; snprintf(p, sizeof p, "/tmp/nvmtl-ws-%d.txt", (int)getpid());
        g_ws_trace = open(p, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600); }
    else if (!want && g_ws_trace >= 0) g_ws_trace = -1;   // shortcut: the file stays open, a draw may still be writing; one per trace run
    os_unfair_lock_unlock(&l);
}
static void nvmtl_ws_trace(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void nvmtl_ws_trace(const char *fmt, ...) {
    static _Atomic int lines; const int fd = g_ws_trace;
    if (fd < 0 || atomic_fetch_add(&lines, 1) > 600000) return;
    char b[600]; int k = snprintf(b, sizeof b, "%.4f %x ", clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9, (unsigned)pthread_mach_thread_np(pthread_self()));
    va_list a; va_start(a, fmt); int n = vsnprintf(b + k, sizeof b - 1 - (size_t)k, fmt, a); va_end(a);
    if (n < 0) return;
    k = k + n > (int)sizeof b - 2 ? (int)sizeof b - 2 : k + n; b[k++] = '\n'; (void)!write(fd, b, (size_t)k);
}
// Who asked for this pass or draw: the call stack is written once (line S), later lines name it by number.
static unsigned nvmtl_ws_trace_stack(void) {
    static os_unfair_lock l = OS_UNFAIR_LOCK_INIT; static uint64_t seen[1024]; static unsigned n; static int owner = -1;
    void *f[40]; const int k = backtrace(f, 40); uint64_t h = 1469598103934665603ull;
    for (int i = 2; i < k; i++) h = (h ^ (uint64_t)f[i]) * 1099511628211ull;
    os_unfair_lock_lock(&l);
    if (owner != g_ws_trace) { owner = g_ws_trace; n = 0; }   // a new file starts over
    unsigned i = 0; while (i < n && seen[i] != h) i++;
    const BOOL fresh = i == n && n < 1024; if (fresh) seen[n++] = h;
    os_unfair_lock_unlock(&l);
    if (fresh) { char b[560]; int o = 0;
        for (int j = 2; j < k && o < 520; j++) { Dl_info d; const char *im = dladdr(f[j], &d) && d.dli_fname ? strrchr(d.dli_fname, '/') : NULL;
            if (im) o += snprintf(b + o, sizeof b - (size_t)o, " %.3s+%lx", im + 1, (unsigned long)((char *)f[j] - (char *)d.dli_fbase)); }
        b[o < (int)sizeof b ? o : (int)sizeof b - 1] = 0; nvmtl_ws_trace("S%u%s", i, b); }
    return i;
}
static void nvtrace_emit(const char *fmt, ...) {
    if (!nvmtl_trace_on()) return;
    char p[96]; snprintf(p, sizeof p, "/tmp/nvmtl-trace-%d.txt", (int)getpid());
    int fd = open(p, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) { static int said; if (!said++) nvlog("G15 trace: cannot open %s (errno %d)", p, errno); return; }
    char b[700]; va_list a; va_start(a, fmt); int n = vsnprintf(b, sizeof b - 1, fmt, a); va_end(a);
    if (n < 0) n = 0; if (n > (int)sizeof b - 2) n = (int)sizeof b - 2;
    b[n++] = '\n'; if (write(fd, b, (size_t)n) != n) { static int said2; if (!said2++) nvlog("G15 trace: short write (errno %d)", errno); }
    close(fd); g_trace_lines++;
}
static void nvtrace_floats(const char *what, unsigned long idx, unsigned long off, const void *map, int nf) {
    if (!nvmtl_trace_on()) return;
    if (!map) { nvtrace("%s[%lu] off %lu (not CPU-visible)", what, idx, off); return; }
    const float *f = (const float *)((const char *)map + off); char s[420]; int k = 0;
    for (int i = 0; i < nf && k < (int)sizeof s - 16; i++) k += snprintf(s + k, sizeof s - (size_t)k, " %.3g", f[i]);
    nvtrace("%s[%lu] off %lu:%s", what, idx, off, s);
}
static void nvmtl_nonzero(const void *base, size_t row, size_t rowValid, uint32_t h, unsigned *nz, unsigned *n) {
    *nz = *n = 0; if (!base || !rowValid || !h) return;
    size_t take = rowValid < 256 ? rowValid : 256; uint32_t step = h > 16 ? h / 16 : 1;
    for (uint32_t y = 0; y < h; y += step) { const unsigned char *p = (const unsigned char *)base + (size_t)y * row;
        for (size_t x = 0; x < take; x++) { *nz += p[x] != 0; (*n)++; } }
}
// A full overwrite of a single 8-bit RGBA/BGRA subresource cannot consume the previous CPU contents.
// Keep all partial updates, views, arrays, volumes, compressed and multisample images
// on SurfaceIn: their untouched bytes still have to be preserved.
static BOOL nvmtl_surface_full_overwrite(NVMTLTexture *t, MTLRegion r, NSUInteger level, NSUInteger slice) {
    if (!t || !t->_surf || t->_parent || t->_viewParent || t->_tbView || t->_baseLevel || t->_baseSlice || level || slice)
        return NO;
    const nvk_image *i = &t->_i;
    if (i->bpp != 4 || (t->_fmt != MTLPixelFormatBGRA8Unorm && t->_fmt != MTLPixelFormatBGRA8Unorm_sRGB
        && t->_fmt != MTLPixelFormatRGBA8Unorm && t->_fmt != MTLPixelFormatRGBA8Unorm_sRGB)) return NO;
    return i->mtl_type == MTLTextureType2D && i->mips == 1 && i->layers == 1 && i->samples <= 1
        && i->bw <= 1 && i->bh <= 1 && !r.origin.x && !r.origin.y && !r.origin.z
        && r.size.width == i->w && r.size.height == i->h && r.size.depth == 1;
}
// A recorded overwrite only defines contents for subsequent commands in this
// command buffer. Do not promote global Seed/generation state before it executes:
// an abandoned command buffer must leave SurfaceIn able to restore CPU contents.
static void nvmtl_surface_overwrite_recorded(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    if (!cb || !t) return;
    NVMTLTexture *r = t->_parent ? t->_parent : t;
    if (!r->_surf) return;
    if (!cb->_surfOverwrites) cb->_surfOverwrites = [NSMutableSet new];
    [cb->_surfOverwrites addObject:r];
}
static BOOL nvmtl_surface_pending_write(NVMTLCommandBuffer *cb, NVMTLTexture *t);
static BOOL nvmtl_surface_jobs(void);
@implementation NVMTLSurfaceUse
- (void)add:(IOSurfaceRef)surf {
    if ([_surfs containsObject:(__bridge id)surf]) return;
    if (!_surfs) _surfs = [NSMutableSet new];
    [_surfs addObject:(__bridge id)surf];
    if (_armed) IOSurfaceIncrementUseCount(surf);
}
- (void)arm {
    if (_armed) return;
    _armed = YES;
    for (id surf in _surfs) IOSurfaceIncrementUseCount((__bridge IOSurfaceRef)surf);
}
- (void)dealloc { if (_armed) for (id surf in _surfs) IOSurfaceDecrementUseCount((__bridge IOSurfaceRef)surf); }
@end
static void nvmtl_surface_copy_used(NVMTLCommandBuffer *cb, NVMTLTexture *r) {
    if (!cb || [cb->_surfCopied containsObject:r]) return;
    if (r->_y422Surf) { if (!cb->_surfUse) cb->_surfUse = [NVMTLSurfaceUse new]; [cb->_surfUse add:r->_y422Surf]; }   // a CPU write waits for it: the next copy goes into the same image
    if (!cb->_surfCopied) cb->_surfCopied = [NSMutableSet new];
    [cb->_surfCopied addObject:r];
}
static void nvmtl_surface_in_for_cb(NVMTLCommandBuffer *cb, NVMTLTexture *t) {
    if (!t) return;
    NVMTLTexture *r = t->_parent ? t->_parent : t;
    if (r->_y422Surf) {
        nvmtl_surface_copy_used(cb, r);
        if (cb && nvmtl_surface_jobs()) cb->_surfDeferred = YES; else [r nvmtlY422SurfaceIn];
        return;
    }
    if (!r->_surf) return;
    if (cb && !r->_wsScanoutPinned) {   /* scanout: nvmtl_ws_is_capture_surface counts its uses */
        if (!cb->_surfUse) cb->_surfUse = [NVMTLSurfaceUse new];
        [cb->_surfUse add:r->_surf];
    }
    static int is_intel = -1;
    static int is_ws = -1;
    if (is_intel < 0) {
        is_intel = (nvmtl_vk_vendor() == 0x8086) ? 1 : 0;
        is_ws = (getprogname() && !strcmp(getprogname(), "WindowServer")) ? 1 : 0;
    }
    const uint32_t sid = is_intel ? (r->_surfSid ? r->_surfSid : (r->_surfSid = (uint32_t)IOSurfaceGetID(r->_surf))) : 0u;
    if (nvmtl_should_track_foreign_sample(is_intel ? 0x8086u : 0u, r->_xescaleTiled ? 1 : 0) &&
        cb && sid != 0u && !(cb->_surfDirty && [cb->_surfDirty containsObject:r])) {
        BOOL skipSelf = NO;
        if (!is_ws && r->_hostImg) {
            const uint64_t selfTag = atomic_load_explicit(&r->_selfWriteTag, memory_order_acquire);
            if ((selfTag >> 32) != 0ull) {
                const uint32_t curSeed = IOSurfaceGetSeed(r->_surf);
                if (nvmtl_should_skip_self_foreign_sample(is_ws, 1, selfTag, curSeed)) {
                    skipSelf = YES;
                } else {
                    atomic_store_explicit(&r->_selfWriteTag, 0ull, memory_order_relaxed);
                }
            }
        }
        if (!skipSelf) {
            nvmtl_foreign_sid_append_fast(cb->_sampledForeign, &cb->_nSampledForeign, NVMTL_FOREIGN_BUF_SIDS,
                                          &cb->_sampledForeignLast, &cb->_sampledForeignBloom, sid);
        }
    }
    if (r->_hostImg) { r->_surfSynced = YES; return; }
    // Also for an image that this buffer has overwritten: the CPU may write the surface between two parts of the buffer.
    if (cb && !r->_xescaleTiled && nvmtl_surface_jobs()) { nvmtl_surface_copy_used(cb, r); cb->_surfDeferred = YES; return; }   // nvmtl_images_submitting
    if (cb && [cb->_surfOverwrites containsObject:r]) return;
    // A prior committed buffer defines this GPU backing's contents.
    // Importing the old CPU surface here would run ahead of this buffer and
    // overwrite that earlier GPU write. Queue order or the application's event supplies the dependency.
    if (nvmtl_surface_pending_write(cb, r)) return;
    if (is_intel && sid && !r->_hostImg && !r->_xescaleTiled &&
        !(cb && cb->_surfOverwrites && [cb->_surfOverwrites containsObject:r]) &&
        (!r->_surfSynced || IOSurfaceGetSeed(r->_surf) != r->_surfSeed)) {
        (void)nvmtl_vk_foreign_surf_wait(&sid, 1);
    }
    [t nvmtlSurfaceInFor:cb];
}
static BOOL nvmtl_heap_storage(NVMTLTexture *t) {
    return (t->_stex || t->_tbStorage) && nvmtl_usage_wants_storage(t->_usage) && nvmtl_vk_heap_written();
}
// A layout transition alone cannot order consecutive GENERAL uses, or buffer views.
static void nvmtl_finish_heap_writes(NVMTLCommandBuffer *cb) {
    if (cb && cb->_c.heap_writes) {
        nvmtl_vk_cmd_barrier(&cb->_c);
        cb->_c.heap_writes = 0;
    }
}
static inline void nvmtl_use_resource_sync_ex(NVMTLCommandBuffer *cb, id<MTLResource> r, MTLResourceUsage u, NVMTLTexture *const *colRoots, const nvk_pass *pass) {
    if (!cb || !r || ![(id)r isKindOfClass:[NVMTLTexture class]]) return;
    NVMTLTexture *nt = (NVMTLTexture *)r;
    if (nt->_usage & MTLTextureUsageShaderAtomic) {
        // Indirect atomic accesses need both the old texels and writeback.
        if (!(u & MTLResourceUsageWrite)) nvmtl_retain_write(cb, nt);
        if (!pass) cb->_c.host_copy_untracked = 1;
        u |= MTLResourceUsageRead | MTLResourceUsageWrite;
    }
    NVMTLTexture *root = nt->_parent ? nt->_parent : nt;
    const BOOL storage = nvmtl_heap_storage(nt);
    // Even a write-only shader may leave pixels untouched. Import before recording the transition.
    if (root->_surf && (storage || !u || (u & (MTLResourceUsageRead | MTLResourceUsageSample))))
        nvmtl_surface_in_for_cb(cb, nt);
    if (storage) {
        // Both heap image descriptors use GENERAL, even on a sampled-only use.
        // The render encoder handles any pass suspension in nvmtlPrepareTexture.
        if (!pass && !nt->_tbView) nvmtl_vk_cmd_prepare_sampled_image(&cb->_c, [nt nvi], 1);
        if (u & MTLResourceUsageWrite) {
            cb->_c.heap_writes = 1;
            root->_rtFresh = NO;
            if (nt->_baseLevel) nvmtl_mips_written(cb, nt);
        }
    }
    if (!root->_surf) return;
    if (u & MTLResourceUsageWrite) {
        BOOL isPassColorBase = NO;
        if (!storage && colRoots && pass) {
            for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
                if (colRoots[i] == root && pass->col_level[i] == 0u && pass->col_layer[i] == 0u) {
                    isPassColorBase = YES;
                    break;
                }
            }
        }
        if (isPassColorBase) nvmtl_surf_dirty(cb, nt);
        else nvmtl_surf_dirty_full(cb, nt);
    }
}
static inline void nvmtl_use_resource_sync(NVMTLCommandBuffer *cb, id<MTLResource> r, MTLResourceUsage u) {
    nvmtl_use_resource_sync_ex(cb, r, u, NULL, NULL);
}
static unsigned nvmtl_surf_id(NVMTLTexture *t) { NVMTLTexture *r = (t && t->_parent) ? t->_parent : t; return (r && r->_surf) ? (unsigned)IOSurfaceGetID(r->_surf) : 0u; }
static int nvmtl_noseed(void) {
#if NVMTL_RELEASE
    return 0;
#else
    static uint64_t next; static int on; uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (now >= next) { next = now + 250000000ull; int was = on; on = access("/tmp/nvmtl-noseed", F_OK) == 0;
        if (on && !was) nvlog("G17 EXPERIMENT ON: surface-out writes under a read-only lock, the IOSurface seed does not move");
        if (!on && was) nvlog("G17 experiment off: surface-out bumps the seed again"); }
    return on;
#endif
}
// Every local wrapper of a live SID retains the same counter. Neither the
// registry nor the counter keeps a surface alive after its last reference.
@interface NVMTLSurfaceSeed : NSObject {
@public NSHashTable *surfaces;
    uint32_t gpuLocks;
    BOOL stalled;
}
@end
@implementation NVMTLSurfaceSeed
@end

static char nvmtl_seed_key;
static NSMapTable *nvmtl_seeds;

void nvmtl_track_surface(IOSurfaceRef surface) {
    id obj = (__bridge id)surface;
    if (objc_getAssociatedObject(obj, &nvmtl_seed_key)) return;
    NSNumber *sid = @(IOSurfaceGetID(surface));
    @synchronized ([NVMTLSurfaceSeed class]) {
        if (!nvmtl_seeds) nvmtl_seeds = [NSMapTable strongToWeakObjectsMapTable];
        NVMTLSurfaceSeed *state = [nvmtl_seeds objectForKey:sid];
        if (!state) {
            state = [NVMTLSurfaceSeed new];
            state->surfaces = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
            [nvmtl_seeds setObject:state forKey:sid];
        }
        [state->surfaces addObject:obj];
        objc_setAssociatedObject(obj, &nvmtl_seed_key, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

int nvmtl_ws_cpu_seed(uint32_t sid, uint32_t *raw, uint32_t *seed) {
    NVMTLSurfaceSeed *state;
    id obj;
    @synchronized ([NVMTLSurfaceSeed class]) {
        state = [nvmtl_seeds objectForKey:@(sid)];
        obj = state ? state->surfaces.anyObject : nil;
    }
    if (!obj || nvmtl_noseed()) return 0;
    @synchronized (state) {
        if (state->stalled) return 0;
        *raw = IOSurfaceGetSeed((__bridge IOSurfaceRef)obj);
        *seed = nvmtl_cpu_write_number(*raw, state->gpuLocks);
    }
    return 1;
}

static void nvmtl_census(const char *what, uint32_t w, uint32_t h, int surf) {
    // <wtl>
    static struct { const char *what; uint32_t w, h; int surf; } seen[48]; static int n; static os_unfair_lock lk = OS_UNFAIR_LOCK_INIT;
    if (__atomic_load_n(&n, __ATOMIC_RELAXED) == 48) return;   // full: every later pass skips the lock
    os_unfair_lock_lock(&lk);
    for (int i = 0; i < n; i++) if (seen[i].what == what && seen[i].w == w && seen[i].h == h && seen[i].surf == surf) { os_unfair_lock_unlock(&lk); return; }
    if (n == 48) { os_unfair_lock_unlock(&lk); return; }
    seen[n].what = what; seen[n].w = w; seen[n].h = h; seen[n].surf = surf; __atomic_store_n(&n, n + 1, __ATOMIC_RELAXED);
    os_unfair_lock_unlock(&lk);
    // </wtl>
    nvlog("G14 census: %s %ux%u iosurface=%d (first time in this process)", what, w, h, surf);
}
static void nvmtl_frame_dump(const char *tag, const void *base, size_t row, uint32_t w, uint32_t h);
static void nvmtl_surface_cpu_dump(NVMTLTexture *rt) {
#if NVMTL_RELEASE
    (void)rt;
    return;
#else
    // Plain textures have no surface to dump. The diagnostic file poll needs
    // only an approximate clock, not an exact timestamp on every texture bind.
    if (!rt || !rt->_surf) return;
    static uint64_t next; static int on;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW_APPROX);
    if (now >= next) { next = now + 250000000ull; on = access("/tmp/nvmtl-dump-request", F_OK) == 0; }
    if (!on || IOSurfaceGetBytesPerElement(rt->_surf) != 4 || IOSurfaceGetPlaneCount(rt->_surf) > 1) return;
    if (IOSurfaceLock(rt->_surf, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) { static int said; if (!said++) nvlog("G16 cpu dump: IOSurfaceLock failed"); return; }
    char tag[24]; snprintf(tag, sizeof tag, "cpu%u-", (unsigned)IOSurfaceGetID(rt->_surf));
    nvmtl_frame_dump(tag, IOSurfaceGetBaseAddress(rt->_surf), IOSurfaceGetBytesPerRow(rt->_surf), (uint32_t)IOSurfaceGetWidth(rt->_surf), (uint32_t)IOSurfaceGetHeight(rt->_surf));
    IOSurfaceUnlock(rt->_surf, kIOSurfaceLockReadOnly, NULL);
#endif
}
static void nvmtl_frame_dump(const char *tag, const void *base, size_t row, uint32_t w, uint32_t h) {
#if NVMTL_RELEASE
    (void)tag; (void)base; (void)row; (void)w; (void)h;
    return;
#else
    if ((uint64_t)w * h < 1024 || access("/tmp/nvmtl-dump-request", F_OK)) return;
    static struct { char tag[24]; uint32_t w, h; uint64_t last; } slot[32]; static int nslot;
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); int k, go = 0;
    @synchronized([NSObject class]) {
        for (k = 0; k < nslot; k++) if (slot[k].w == w && slot[k].h == h && !strncmp(slot[k].tag, tag, sizeof slot[k].tag - 1)) break;
        if (k == nslot && nslot < 32) { snprintf(slot[k].tag, sizeof slot[k].tag, "%s", tag); slot[k].w = w; slot[k].h = h; slot[k].last = 0; nslot++; }
        if (k < nslot && (!slot[k].last || now - slot[k].last >= 2000000000ull)) { slot[k].last = now; go = 1; }
    }
    if (!go) return;
    char dst[400], tmp[416]; const char *dir = "/tmp"; int fd = -1;
    for (int pass = 0; pass < 2 && fd < 0; pass++) {
        if (pass) { const char *t = getenv("TMPDIR"); if (!t || !*t || (errno != EPERM && errno != EACCES)) break; dir = t; }
        size_t dl = strlen(dir); const char *sep = (dl && dir[dl - 1] == '/') ? "" : "/";
        snprintf(dst, sizeof dst, "%s%snvmtl-frame-%d-%.23s%ux%u.bgra", dir, sep, (int)getpid(), tag, w, h); snprintf(tmp, sizeof tmp, "%s.tmp", dst);
        fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    }
    if (fd < 0) { static int said; if (!said++) nvlog("G13 frame dump: cannot open %s (errno %d)", tmp, errno); return; }
    uint32_t hdr[4] = { 0x3146564e , w, h, (uint32_t)row };
    int ok = write(fd, hdr, sizeof hdr) == (ssize_t)sizeof hdr && write(fd, base, row * h) == (ssize_t)(row * h);
    close(fd);
    if (ok && rename(tmp, dst) == 0) { static int told; if (!told++) nvlog("G13 frame dump: %ux%u written to %s", w, h, dst); }
    else { unlink(tmp); static int said2; if (!said2++) nvlog("G13 frame dump: write FAILED (errno %d)", errno); }
#endif
}
static void nvmtl_blit_dump(NVMTLTexture *d) {
#if NVMTL_RELEASE
    (void)d;
    return;
#else
    nvk_image *i = [d nvi]; if (!i || i->w < 1000 || i->h < 100 || i->bpp != 4) return;
    static uint64_t last; uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if ((last && now - last < 2000000000ull) || access("/tmp/nvmtl-dump-request", F_OK)) return;
    last = now; size_t row = (size_t)i->w * 4; void *px = malloc(row * i->h);
    if (!px) { nvlog("G17 blit dump: malloc FAILED"); return; }
    if (nvmtl_vk_image_read(d->_q, i, px, row)) nvlog("G17 blit dump: readback FAILED");
    else { char tag[24]; snprintf(tag, sizeof tag, "blit%u-", nvmtl_surf_id(d)); nvmtl_frame_dump(tag, px, row, i->w, i->h); }
    free(px);
#endif
}
#pragma mark - texture
static _Atomic unsigned long long nvmtl_tex_objs_made, nvmtl_tex_objs_gone;
unsigned long long nvmtl_tex_objs_live(void) {
    unsigned long long made = nvmtl_tex_objs_made, gone = nvmtl_tex_objs_gone;
    return made > gone ? made - gone : 0;
}
unsigned long long nvmtl_tex_objs_released(void) { return nvmtl_tex_objs_gone; }
@implementation NVMTLHostBuf
- (void)dealloc {
    if (_buf.buf || _buf.mem) {
        nvmtl_vk_buffer_destroy(&_buf);
        memset(&_buf, 0, sizeof _buf);
    }
}
@end
// A 1D texture has one row, and its callers may pass 0 for the row and image pitches.
static NSUInteger nvmtl_1d_row(NVMTLTexture *t, MTLRegion r, NSUInteger row) {
    const MTLTextureType type = t.textureType;
    return !row && (type == MTLTextureType1D || type == MTLTextureType1DArray) ? r.size.width * [t nvi]->bpp : row;
}
/* A render target from the pool still holds what its last owner drew, a small texture what was in its part of a shared
 * block; a new texture holds zeros. nvmtl_rt_taken and nvmtl_tex_made mark it stale. A use that overwrites all of it
 * (nvmtl_rt_pass, nvmtl_rt_copy) claims it as it is; anything else asks for the image through nvi first, and it is
 * cleared before the first submission that follows (_i.stale). So is a target with mip levels of which a pass fills one:
 * which command buffer runs first is not known while they are encoded. Depth, stencil and formats in blocks get a new
 * image instead, and their other levels wait in _rtPending. */
static inline NVMTLTexture *nvmtl_rt_root(id<MTLTexture> x) { NVMTLTexture *t = (NVMTLTexture *)x; return t->_parent ?: t; }
static os_unfair_lock gRtLock = OS_UNFAIR_LOCK_INIT;
static _Atomic int gRtStale;   // stale textures a render pass can have (_rtStale 1); 2: never a target, not counted
void nvmtl_rt_taken(NVMTLTexture *t, BOOL reused) {
    t->_rtBytes = t->_i.alloc;
    nvmtl_vk_rt_pool_live((int64_t)t->_rtBytes);
    if (reused && !t->_rtStale) { t->_i.stale = t->_i.bw <= 1; atomic_fetch_add(&gRtStale, 1); __atomic_store_n(&t->_rtStale, 1, __ATOMIC_RELEASE); }
}
// Samples, depth and stencil have compression data that every transition from UNDEFINED resets, with what was drawn. Which
// command buffer runs first is not known while they are encoded, so new memory too is cleared before the first submission,
// unless its first pass clears it. DontCare is no such pass: nothing touches an attachment that its pipelines do not name.
static BOOL nvmtl_first_use_resets(NVMTLTexture *t) { return t->_i.samples > 1 || (t->_i.usage & VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT); }
void nvmtl_tex_made(NVMTLTexture *t) {
    if (nvmtl_first_use_resets(t)) t->_i.stale = 1;
    else if (!nvmtl_zero_mode()) return;
    if (!t->_i.stale || t->_rtStale) return;
    const int target = t->_xescaleTiled || (t->_usage & MTLTextureUsageRenderTarget);
    if (target) atomic_fetch_add(&gRtStale, 1);
    __atomic_store_n(&t->_rtStale, target ? 1 : 2, __ATOMIC_RELEASE);
}
static BOOL nvmtl_rt_claim(NVMTLTexture *t, BOOL overwritten) {
    os_unfair_lock_lock(&gRtLock);
    const BOOL mine = t->_rtStale != 0;
    if (mine) {
        if (t->_i.stale) {   // no submitted command has used the image
            // Another thread may load it before the pass that overwrites it is recorded: the layout after that pass, not UNDEFINED.
            t->_i.layout = !overwritten ? nvmtl_vk_image_zero_layout(&t->_i) : !nvmtl_first_use_resets(t) ? VK_IMAGE_LAYOUT_UNDEFINED
                         : t->_i.usage & VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT ? VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
            t->_i.stale = overwritten ? 0 : 2; if (!overwritten) nvmtl_zero_owe(t);
        } else if (!overwritten) {
            if (nvmtl_vk_rt_pool_renew(&t->_i, t->_isDepthPool, t->_depthAspect)) nvlog("render target: no new image, the old pixels stay");
            t->_rtBytes = t->_i.alloc;
        }
        if (t->_rtStale == 1) atomic_fetch_sub(&gRtStale, 1);
        __atomic_store_n(&t->_rtStale, 0, __ATOMIC_RELEASE);
    }
    os_unfair_lock_unlock(&gRtLock);
    return mine;
}
/* Between two encoders, or before the recording ends. */
void nvmtl_rt_zero_pending(NVMTLCommandBuffer *cb) {
    if (!cb->_rtPending.count) return;
    for (NVMTLTexture *t in cb->_rtPending) { nvmtl_vk_cmd_zero_levels(&cb->_c, &t->_i, t->_rtLevels); t->_rtLevels = 0; }
    [cb->_rtPending removeAllObjects];
}
static void nvmtl_rt_copy(id<MTLTexture> dst, NSUInteger level, NSUInteger slice, MTLSize size, MTLOrigin at) {
    NVMTLTexture *t = (NVMTLTexture *)dst;
    if (t && !t->_parent && __atomic_load_n(&t->_rtStale, __ATOMIC_ACQUIRE) && !t->_depthAspect && t->_i.mips == 1 && t->_i.layers == 1 && t->_i.samples <= 1
        && !level && !slice && !at.x && !at.y && !at.z && size.width == t->_i.w && size.height == t->_i.h && size.depth == 1) nvmtl_rt_claim(t, YES);
}
static void nvmtl_rt_pass(NVMTLCommandBuffer *cb, MTLRenderPassDescriptor *d) {
    if (!cb->_rtPending.count && !atomic_load(&gRtStale)) return;
    struct { __unsafe_unretained NVMTLTexture *t; uint32_t level; BOOL over, area; } use[NVMTL_NCOL * 2 + 1];
    unsigned n = 0;
    const BOOL one = d.renderTargetArrayLength <= 1;
    NSUInteger w = d.renderTargetWidth ?: NSUIntegerMax, h = d.renderTargetHeight ?: NSUIntegerMax;
    const Class tc = [NVMTLTexture class];
#define USE(x, l, o, a) do { NVMTLTexture *u = (NVMTLTexture *)(x); use[n].t = u; use[n].level = (uint32_t)(l); use[n].area = (a); use[n++].over = (o); } while (0)
#define AREA(x, l) do { w = MIN(w, MAX(1u, (x).width >> (l))); h = MIN(h, MAX(1u, (x).height >> (l))); } while (0)
    for (unsigned i = 0; i < NVMTL_NCOL; i++) {
        MTLRenderPassColorAttachmentDescriptor *a = d.colorAttachments[i];
        id<MTLTexture> t = a.texture, r = t ? a.resolveTexture : nil;
        if ((t && ![(id)t isKindOfClass:tc]) || (r && ![(id)r isKindOfClass:tc])) return;
        if (!t) continue;
        AREA(t, a.level);
        USE(t, a.level, one && !a.slice && !a.depthPlane
            && (a.loadAction == MTLLoadActionClear || (a.loadAction == MTLLoadActionDontCare && !nvmtl_first_use_resets(nvmtl_rt_root(t)) && (nvmtl_rt_root(t)->_rtFresh || nvmtl_rt_root(t)->_i.stale == 1))), NO);   // DontCare is a clear at the first use, a load later; a clear covers the whole level
        if (r) USE(r, a.resolveLevel, one && !a.resolveSlice && !a.resolveDepthPlane && (a.storeAction == MTLStoreActionMultisampleResolve
                                      || a.storeAction == MTLStoreActionStoreAndMultisampleResolve), YES);
    }
    MTLRenderPassDepthAttachmentDescriptor *da = d.depthAttachment; MTLRenderPassStencilAttachmentDescriptor *sa = d.stencilAttachment;
    id<MTLTexture> dt = da.texture, st = sa.texture;
    if ((dt && ![(id)dt isKindOfClass:tc]) || (st && ![(id)st isKindOfClass:tc])) return;
    if (dt) AREA(dt, da.level);
    if (st) AREA(st, sa.level);
    if (dt == st || !dt || !st) {   // a packed format needs both aspects, a pair of two textures is copied together: neither is claimed
        NVMTLTexture *ds = (NVMTLTexture *)(dt ?: st);
        const uint32_t aspects = ds ? nvmtl_rt_root(ds)->_depthAspect : 0;
        if (ds) USE(ds, dt ? da.level : sa.level, one && (dt == st || (aspects & (aspects - 1)) == 0)
                    && (!dt || da.loadAction == MTLLoadActionClear) && (!st || sa.loadAction == MTLLoadActionClear)
                    && !(dt ? da.slice : sa.slice), YES);
    }
#undef USE
#undef AREA
    for (unsigned k = 0; k < n; k++) {   // does the pass write every pixel of the level?
        NVMTLTexture *t = use[k].t;
        if (use[k].level >= t.mipmapLevelCount || (use[k].area && (w < MAX(1u, t.width >> use[k].level) || h < MAX(1u, t.height >> use[k].level)))) use[k].over = NO;
        if (t->_parent) { use[k].level += t->_baseLevel; use[k].t = t->_parent; }
    }
    for (NSUInteger p = cb->_rtPending.count; p-- > 0; ) {
        NVMTLTexture *t = cb->_rtPending[p]; BOOL hit = NO, loads = NO;
        for (unsigned k = 0; k < n; k++) if (use[k].t == t) { if (use[k].over) { t->_rtLevels &= ~(1u << use[k].level); hit = YES; } else loads = YES; }
        if (!hit || loads) { nvmtl_vk_cmd_zero_levels(&cb->_c, &t->_i, t->_rtLevels); t->_rtLevels = 0; }
        if (!t->_rtLevels) [cb->_rtPending removeObjectAtIndex:p];
    }
    for (unsigned k = 0; k < n; k++) {
        NVMTLTexture *t = use[k].t;
        if (!__atomic_load_n(&t->_rtStale, __ATOMIC_ACQUIRE)) continue;
        uint32_t left = (uint32_t)((1ull << t->_i.mips) - 1);
        if (t->_i.layers == 1 && (t->_i.mips == 1 || !t->_depthAspect))   // else a level has more than the pass, or nvmtl_vk_cmd_zero_levels, clears
        for (unsigned j = k; j < n; j++) if (use[j].t == t) {
            if (!use[j].over) { left = (uint32_t)((1ull << t->_i.mips) - 1); break; }   // the pass loads another level
            left &= ~(1u << use[j].level);
        }
        // Of several levels the pass fills one, and a command buffer encoded later can fill another and run earlier: a clear in
        // this one would come after it. An image that nothing has used yet is cleared whole before the first submission instead.
        const BOOL some = left != (uint32_t)((1ull << t->_i.mips) - 1) && (!left || !t->_i.stale);
        if (!nvmtl_rt_claim(t, some) || !some) continue;
        t->_rtFresh = YES;   // DontCare clears
        if (!left) continue;
        t->_rtLevels = left;
        if (!cb->_rtPending) cb->_rtPending = [NSMutableArray new];
        [cb->_rtPending addObject:t];
        nvmtl_retain_write(cb, t);   // its levels are cleared later, also when the pass stops at another attachment
    }
}
@implementation NVMTLTexture
+ (instancetype)alloc { nvmtl_tex_objs_made++; return [super alloc]; }
- (void)setResponsibleProcess:(int)pid { static int said; if (!said++) nvlog("setResponsibleProcess: pid %d on a texture - per-process attribution is not kept; nothing to set (said once)", pid); }
- (unsigned long long)protectionOptions { return 0; }
- (uint64_t)uniqueIdentifier {
    const BOOL distinctView = _parent != nil && (_fmt != _parent->_fmt || _baseLevel != 0u || _baseSlice != 0u || _hasSwz || _ownView != NULL);
    NVMTLTexture *r = (_parent && !distinctView) ? _parent : self;
    uint64_t uid = atomic_load_explicit(&r->_uniqueId, memory_order_relaxed);
    if (!uid) {
        static _Atomic uint64_t g_tex_uid;
        uint64_t fresh = atomic_fetch_add_explicit(&g_tex_uid, 1u, memory_order_relaxed) + 1u;
        uint64_t zero = 0u;
        if (atomic_compare_exchange_strong_explicit(&r->_uniqueId, &zero, fresh, memory_order_acq_rel, memory_order_relaxed))
            uid = fresh;
        else
            uid = zero;
    }
    return uid;
}
- (void)didModifyData {
    NVMTLTexture *r = _parent ? _parent : self;
    if (r->_surf && !r->_hostImg) r->_surfSynced = NO;
}
- (NSUInteger)rotation { return 0; }
- (BOOL)isCompressed { nvk_image *i = [self nvinfo]; return (i && (i->bw > 1u || i->bh > 1u)) ? YES : NO; }
- (NSUInteger)compressionFootprint { return 0; }
- (NSUInteger)allocatedSize { nvk_image *i = [self nvinfo]; if (i->alloc) return (NSUInteger)i->alloc;
    NSUInteger l = i->layers ? i->layers : 1, m = i->mips ? i->mips : 1, bpp = i->bpp ? i->bpp : 4, bw = i->bw ? i->bw : 1, bh = i->bh ? i->bh : 1, tot = 0;
    for (NSUInteger k = 0; k < m; k++) { NSUInteger w = i->w >> k ? i->w >> k : 1, h = i->h >> k ? i->h >> k : 1; tot += ((w + bw - 1) / bw) * ((h + bh - 1) / bh) * bpp; }
    return tot * l; }
- (MTLResourceID)gpuResourceID {
    uint64_t r = __atomic_load_n(&_resid, __ATOMIC_ACQUIRE);
    if (!r) {
        @synchronized (self) {
            r = __atomic_load_n(&_resid, __ATOMIC_RELAXED);
            if (!r) {
                r = nvmtl_resid_for_texture(self);
                // Only textures with IDs are reachable indirectly. Include views and buffer aliases.
                if ((_stex || _tbStorage) && nvmtl_usage_wants_storage(_usage) && nvmtl_vk_heap_extended()) {
                    NVMTLTexture *root = _parent ?: self;
                    NVMTLBuffer *b = root->_backBuf;
                    NVMTLHeap *h = root->_heap ?: root->_subHeap ?: (b ? b->_heap ?: b->_subHeap : nil);
                    if (h) {
                        os_unfair_lock_lock(&h->_buffersLock);
                        if (!h->_heapTextures) h->_heapTextures = [NSHashTable weakObjectsHashTable];
                        [h->_heapTextures addObject:self];
                        os_unfair_lock_unlock(&h->_buffersLock);
                    }
                }
                __atomic_store_n(&_resid, r, __ATOMIC_RELEASE);
            }
        }
    }
    MTLResourceID rid; rid._impl = r; return rid;
}
extern int nvmtl_depthfmt_public(MTLPixelFormat, uint32_t *, uint32_t *);
enum { NVMTL_ASPECT_COLOUR = 1, NVMTL_ASPECT_DEPTH = 2, NVMTL_ASPECT_STENCIL = 4 };   // VkImageAspectFlagBits
- (nvk_image *)nvinfo { return _parent ? [_parent nvinfo] : &_i; }   // size and format only: asks for no contents
- (nvk_image *)nvi {
    if (_parent) return [_parent nvi];
    if (__builtin_expect(__atomic_load_n(&_rtStale, __ATOMIC_ACQUIRE), 0)) nvmtl_rt_claim(self, NO);
    return &_i;
}
// The image for a view of it, made before the first use: a stale image is cleared later, never replaced.
- (nvk_image *)nvimg { NVMTLTexture *r = _parent ?: self; return r->_i.stale ? &r->_i : [r nvi]; }
- (void *)nvview {
    if (_fmt == MTLPixelFormatA8Unorm) return [self nvLevelView:0];
    nvk_image *image = [self nvi];
    if (image->fmt == VK_FORMAT_D16_UNORM_S8_UINT || image->fmt == VK_FORMAT_D24_UNORM_S8_UINT || image->fmt == VK_FORMAT_D32_SFLOAT_S8_UINT) {
        uint32_t format = 0, aspect = 0;
        nvmtl_depthfmt_public(self.pixelFormat, &format, &aspect);
        if (aspect != VK_IMAGE_ASPECT_STENCIL_BIT) {
            @synchronized(self) {
                if (!_sampledDepthView && nvmtl_vk_image_view_create_range_aspect(image, image->fmt, 0, VK_IMAGE_ASPECT_DEPTH_BIT, _baseLevel, (uint32_t)self.mipmapLevelCount, _baseSlice, _parent ? _viewSlices : image->layers, (uint32_t)self.textureType, &_sampledDepthView)) return NULL;
                return _sampledDepthView;
            }
        }
    }
    return _ownView ? _ownView : image->view;
}
// The same texture can be fetched as a 2D array and sampled as a cube by different pipelines.
- (void *)nvCubeFaces {
    if ((_parent ? _viewType : _i.mtl_type) != MTLTextureTypeCube) return NULL;
    NVMTLTexture *root = _parent ? _parent : self;
    @synchronized (root) {
        if (!_cubeFaces) {
            extern int nvmtl_pixfmt_public(MTLPixelFormat, uint32_t *, uint32_t *, int *);
            extern int nvmtl_depthfmt_public(MTLPixelFormat, uint32_t *, uint32_t *);
            uint32_t fmt, bpp, aspect;
            int a8, rc;
            const uint32_t levels = (uint32_t)self.mipmapLevelCount;
            if (!nvmtl_depthfmt_public(_fmt, &fmt, &aspect)) {
                a8 = 0; rc = 0;
                if (aspect & NVMTL_ASPECT_DEPTH) aspect = NVMTL_ASPECT_DEPTH;
            } else { rc = nvmtl_pixfmt_public(_fmt, &fmt, &bpp, &a8); aspect = NVMTL_ASPECT_COLOUR; }
            const uint8_t sw[] = {_swz.red, _swz.green, _swz.blue, _swz.alpha};
            if (!rc) rc = _hasSwz ? nvmtl_vk_image_view_create_range_swz([self nvi], fmt, a8, aspect, _baseLevel, levels, _baseSlice, 6, MTLTextureType2DArray, sw, &_cubeFaces)
                                  : nvmtl_vk_image_view_create_range_aspect([self nvi], fmt, a8, aspect, _baseLevel, levels, _baseSlice, 6, MTLTextureType2DArray, &_cubeFaces);
            if (rc) {
                _cubeFaces = NULL;
                return NULL;
            }
        }
        return _cubeFaces;
    }
}
// One mip level as a storage image, for a shader that writes a level it computes. NULL when the texture has no such level.
- (void *)nvLevelView:(uint32_t)level {
    if ((!_stex && !nvmtl_srgb8(_fmt)) || level >= NVK_LEVEL_VIEWS || level >= self.mipmapLevelCount) return NULL;
    NVMTLTexture *root = _parent ? _parent : self;
    @synchronized (root) {
        if (!_levelViews && !(_levelViews = calloc(NVK_LEVEL_VIEWS, sizeof *_levelViews))) return NULL;
        if (!_levelViews[level]) {
            nvk_image *im = [self nvi];
            uint32_t fmt, bpp; int a8;
            const uint32_t type = (uint32_t)self.textureType;
            const uint32_t slices = _parent ? _viewSlices : type == MTLTextureType3D ? 1 : (im->layers ?: 1);
            if (nvmtl_pixfmt_public(_fmt, &fmt, &bpp, &a8)) return NULL;
            fmt = a8 ? VK_FORMAT_A8_UNORM_KHR : nvmtl_vk_storage_format(fmt);
            if (!_stex && !nvmtl_vk_view_storage(im, fmt)) return NULL;
            if (nvmtl_vk_image_view_create_range(im, fmt, 0, _baseLevel + level, 1, _baseSlice, slices, type, &_levelViews[level])) {
                nvlog("texture level %u: no storage view - shader writes to it are LOST", level);
                _levelViews[level] = NULL;
            }
        }
        return _levelViews[level];
    }
}
- (void)nvmtlDropLevelViews {
    for (uint32_t i = 0; _levelViews && i < NVK_LEVEL_VIEWS; i++) if (_levelViews[i]) nvmtl_vk_image_view_destroy(_levelViews[i]);
    free(_levelViews); _levelViews = NULL;
}
- (void *)nvsampleview {
    nvk_image *im = [self nvi];
    if (_swzView) return _swzView;
    if (im->fmt < VK_FORMAT_D16_UNORM_S8_UINT || im->fmt > VK_FORMAT_D32_SFLOAT_S8_UINT)
        return _ownView ? _ownView : im->view;
    return [self nvview];
}
/* MTLTextureDescriptor.swizzle applies when the texture is sampled or read, not to attachments or shader writes, so it
 * gets a view of its own for the sampled binds and the identity view stays for everything else. IconServices hands
 * gray + alpha image layers over as RG8 with swizzle (r, r, r, g); with the swizzle dropped, alpha landed in green. */
void nvmtl_texture_desc_swizzle(NVMTLTexture *t, MTLTextureDescriptor *d) {
    if (!t || !d || ![d respondsToSelector:@selector(swizzle)]) return;
    const MTLTextureSwizzleChannels sw = d.swizzle;
    if (sw.red == MTLTextureSwizzleRed && sw.green == MTLTextureSwizzleGreen && sw.blue == MTLTextureSwizzleBlue && sw.alpha == MTLTextureSwizzleAlpha) return;
    t->_swz = sw; t->_hasSwz = YES;
    if (d.textureType == MTLTextureTypeTextureBuffer || t->_tbView) {
        nvlog("texture swizzle %u,%u,%u,%u on texture type %lu (samples %lu) is not applied", sw.red, sw.green, sw.blue, sw.alpha,
              (unsigned long)d.textureType, (unsigned long)d.sampleCount); return; }
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    const uint8_t s4[4] = { (uint8_t)sw.red, (uint8_t)sw.green, (uint8_t)sw.blue, (uint8_t)sw.alpha };
    uint32_t aspect = NVMTL_ASPECT_COLOUR, da = 0;
    int fmtBad = t->_y422 ? (vkf = 37u, bpp = 4u, a8 = 0, 0) : nvmtl_pixfmt_public(d.pixelFormat, &vkf, &bpp, &a8);
    if (!t->_y422 && !nvmtl_depthfmt_public(d.pixelFormat, &vkf, &da)) { fmtBad = 0; a8 = 0; aspect = da & NVMTL_ASPECT_DEPTH ? NVMTL_ASPECT_DEPTH : NVMTL_ASPECT_STENCIL; }
    if (fmtBad ||
        nvmtl_vk_image_view_create_range_swz([t nvimg], vkf, a8, aspect, 0, 0, 0, 0, (uint32_t)d.textureType, s4, &t->_swzView)) {
        t->_swzView = NULL;
        nvlog("texture swizzle FAILED: no swizzled view for format %lu - samples keep the identity mapping", (unsigned long)d.pixelFormat); return; }
    { static int said; if (said++ < 8) nvlog("texture swizzle: format %lu samples r,g,b,a <- %u,%u,%u,%u", (unsigned long)d.pixelFormat, s4[0], s4[1], s4[2], s4[3]); }
}
- (id<MTLHeap>)heap { return _heap ?: _subHeap; }
- (NSUInteger)heapOffset { return _heapOffset; }
- (void)dealloc {
    NVMTLTexture *root = _parent ?: self; NVMTLBuffer *hb = root->_backBuf;
    NVMTLHeapLate *late = nvmtl_heap_late(root->_heap ?: root->_subHeap ?: (hb ? hb->_heap ?: hb->_subHeap : nil));
    if (late) {
        late->_views[0] = _cubeFaces; late->_views[1] = _sampledDepthView; late->_views[2] = _ownView; late->_views[3] = _swzView;
        _cubeFaces = _sampledDepthView = _ownView = _swzView = NULL;
        late->_levelViews = _levelViews; _levelViews = NULL;
        late->_tbView = _tbView; late->_tbAlias = _tbAlias; _tbView = _tbAlias = NULL;
        late->_resid = _resid; _resid = 0;
        if (!_parent && !(_parkable && _subHeap) && !(_bparkable && hb)) { late->_img[0] = _i; memset(&_i, 0, sizeof _i); }
        late->_img[1] = _stTwin; memset(&_stTwin, 0, sizeof _stTwin);
    }
    if (_resid) nvmtl_resid_texture_gone(_resid);
    if (_cubeFaces) nvmtl_vk_image_view_destroy(_cubeFaces);
    [self nvmtlDropLevelViews];
    if (_sampledDepthView) nvmtl_vk_image_view_destroy(_sampledDepthView);
    nvmtl_tex_objs_gone++;
    if (_tbView || _tbAlias) { nvmtl_vk_texel_view_destroy(_tbAlias, _tbView); _tbView = _tbAlias = NULL; }
    if (_swzView) nvmtl_vk_image_view_destroy(_swzView);
    if (_ownView) nvmtl_vk_image_view_destroy(_ownView);
    if (!_parent && _parkable && _subHeap && _i.img) nvmtl_heap_park(_subHeap, &_i, _pkey, _heapOffset, _pkLen);
    if (!_parent && _bparkable && _backBuf && _i.img) nvmtl_bpark_put(_backBuf, &_i, _pkey);
    if (_rtBytes) nvmtl_vk_rt_pool_live(-(int64_t)_rtBytes);
    if (_rtStale == 1) atomic_fetch_sub(&gRtStale, 1);
    if (!_parent && _rtPoolable && !_viewParent && !_surf && !_heap && !_subHeap && !_backBuf
        && !_tbView && !_tbAlias && !_stTwin.img && !_vramOn && !_hostState && !_xescaleTiled
        && _i.placed != 1 && !_i.sysmem && !_i.vfl && !_resid) {   // 2: small, in a shared slab; its range stays with it
        if (nvmtl_vk_rt_pool_put(&_i, _isDepthPool, _depthAspect) != 0)
            nvmtl_vk_image_destroy(&_i);
    } else if (!_parent) {
        nvmtl_vk_image_destroy(&_i);
    }
    if (_stTwin.img) nvmtl_vk_image_destroy(&_stTwin);
    if (_y422Raw.buf) nvmtl_vk_buffer_destroy(&_y422Raw);
    if (_y422Surf) { CFRelease(_y422Surf); _y422Surf = NULL; }
    if (!_parent && _vramOn) { nvmtl_vk_buffer_destroy(&_vramBuf); _vramOn = NO; }
    const BOOL imported = !_parent && _hostState > 0;
    if (imported) {
        if (_hostBufOwner) {
            _hostBufOwner = nil;
            memset(&_hostBuf, 0, sizeof _hostBuf);
        } else {
            nvmtl_vk_buffer_destroy(&_hostBuf);
        }
        _hostState = 0;
    }
    if (!_parent && _wsCompSid) { nvmtl_vk_scale_ctl(_wsCompSid, 0, NULL); _wsCompSid = 0; }
    if (!_parent && _wsCompSurf) { if (imported) nvmtl_vk_surface_release_late(_wsCompSurf); else CFRelease(_wsCompSurf); _wsCompSurf = NULL; }
    if (_surfOwned && _surf) { if (imported) nvmtl_vk_surface_release_late(_surf); else CFRelease(_surf); }
    if (_subHeap) { NVMTLHeap *h = _subHeap; NSUInteger c = _subCharge; _subHeap = nil; _subCharge = 0;
                    if (_subPlaced && c) { _subPlaced = NO; [h nvmtlGiveRange:_heapOffset length:c]; }
                    [h nvmtlReleaseSubAllocation:c]; }
}
- (BOOL)nvmtlSurfaceCopyable {
    size_t rowBytes = (size_t)_i.w * _i.bpp;
    size_t surfaceBytes = IOSurfaceGetWidthOfPlane(_surf, (uint32_t)_plane)
                        * IOSurfaceGetBytesPerElementOfPlane(_surf, (uint32_t)_plane);
    // The copy must also end inside the surface's allocation. Two Tahoe machines crashed in the row copy at a page
    // boundary while width, height and bytes per row all passed; the plane's rows can describe more memory than the
    // surface owns.
    const size_t bpr = IOSurfaceGetBytesPerRowOfPlane(_surf, (uint32_t)_plane);
    const uintptr_t b0 = (uintptr_t)IOSurfaceGetBaseAddress(_surf), bp = (uintptr_t)IOSurfaceGetBaseAddressOfPlane(_surf, (uint32_t)_plane);
    const size_t alloc = IOSurfaceGetAllocSize(_surf);
    const BOOL inAlloc = b0 && bp >= b0 && _i.h && bp - b0 <= alloc
        && (size_t)(_i.h - 1) <= (alloc - (bp - b0) - MIN(rowBytes, alloc - (bp - b0))) / (bpr ? bpr : 1)
        && rowBytes <= alloc - (bp - b0);
    if (_i.bpp && rowBytes <= surfaceBytes
        && IOSurfaceGetHeightOfPlane(_surf, (uint32_t)_plane) >= _i.h
        && bpr >= rowBytes && inAlloc) return YES;
    if (_i.bpp && !inAlloc) {
        static int saidAlloc; if (saidAlloc++ < 4) nvlog("G13 surface %p plane %lu NOT synced: %u rows of %zu B from plane offset %zu pass the surface's %zu-byte allocation",
            (void *)_surf, (unsigned long)_plane, _i.h, bpr, (size_t)(bp - b0), alloc);
        return NO;
    }
    static int said; if (said++ < 4) nvlog("G13 surface %p plane %lu NOT synced: image %ux%u bpp %u, surface bytesPerElement %zu — its pixels stay on one side",
        (void *)_surf, (unsigned long)_plane, _i.w, _i.h, _i.bpp, IOSurfaceGetBytesPerElementOfPlane(_surf, (uint32_t)_plane));
    return NO;
}
// IOSurface locking wires memory and updates its seed; it does not serialize
// this process's GPU readback and CPU import. Every wrapper of one plane must
// use the same monitor, including wrappers of shared family VRAM.
static id nvmtl_surface_sync(NVMTLTexture *t) {
    static char key;
    static NSMapTable *monitors;
    @synchronized ([NVMTLTexture class]) {
        id monitor = objc_getAssociatedObject(t, &key);
        if (!monitor) {
            if (!monitors) monitors = [NSMapTable strongToWeakObjectsMapTable];
            NSArray *surface = @[@(IOSurfaceGetID(t->_surf)), @(t->_plane)];
            monitor = [monitors objectForKey:surface];
            if (!monitor) { monitor = [NSObject new]; [monitors setObject:monitor forKey:surface]; }
            objc_setAssociatedObject(t, &key, monitor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return monitor;
    }
}
// <wtl>
// Intel/AMD: the GPU copies straight between the image and the surface's own pages (imported once per texture);
// -1 falls back to the staged copy. Called with the surface locked.
static int nvmtl_surface_host_xfer(NVMTLTexture *r, size_t row, int to_image) {
    // a plane of a multi-plane surface copies on the GPU too: off below is the plane's own offset, row its bytesPerRow
    if (r->_hostState < 0 || !nvmtl_vk_surface_host_on() || (IOSurfaceGetPlaneCount(r->_surf) > 1 && getenv("NVMTL_NO_PLANE_ALIAS"))) return -1;
    void *b0 = IOSurfaceGetBaseAddress(r->_surf);
    if (!r->_hostState) {
        if (nvmtl_vk_surface_host_import(b0, IOSurfaceGetAllocSize(r->_surf), &r->_hostBuf)) {
            r->_hostState = -1; static unsigned nr; if (nr++ < 6) nvlog("surface host import refused (%ux%u surface %u) - staged copies", r->_i.w, r->_i.h, (unsigned)IOSurfaceGetID(r->_surf));
            return -1; }
        r->_hostState = 1;
    }
    const size_t off = (uintptr_t)IOSurfaceGetBaseAddressOfPlane(r->_surf, (uint32_t)r->_plane) - (uintptr_t)b0;
    const int rc = nvmtl_vk_image_xfer_host(r->_q, &r->_i, &r->_hostBuf, off, row, to_image);
    static unsigned n; if (n++ < 6 || n % 2000 == 0) nvlog("surface %s through host import #%u: %ux%u surface %u rc %d", to_image ? "in" : "out", n, r->_i.w, r->_i.h, (unsigned)IOSurfaceGetID(r->_surf), rc);
    return rc;
}
// </wtl>

// NVMTL_SURFIN_UPLOAD=cpu: surface-in copies with the CPU (nvmtl_vk_image_write) instead of importing the pages
static bool nvmtl_surfin_import(void) {
    static int on = -1;
    if (on < 0) { const char *u = getenv("NVMTL_SURFIN_UPLOAD"); on = !(u && !strcmp(u, "cpu")); }
    return on;
}
// The kernel makes a CPU lock of a surface wait for the GPU jobs that use it. The completion thread reports the end of these jobs,
// so it must never lock a surface: it would wait for itself. It reaches the pages without a lock, and the kernel gives the surface
// its new seed.
static BOOL nvmtl_surface_jobs(void) {
    static int ws = -1;
    if (ws < 0) ws = getprogname() && !strcmp(getprogname(), "WindowServer");
    return !ws && (nvmtl_vk_foreign_surf_caps() & NVMTL_FOREIGN_CAP_LOCK_JOBS) != 0;
}
static uint32_t nvmtl_surface_new_seed(IOSurfaceRef surf) {
    bool failed = false;
    const uint32_t sid = (uint32_t)IOSurfaceGetID(surf), done = nvmtl_vk_surface_job_end(0, &sid, 1, &failed);
    if (!(done >> 31) && !failed) {   // switched off since: no lock waits
        if (IOSurfaceLock(surf, 0, NULL) == kIOReturnSuccess) IOSurfaceUnlock(surf, 0, NULL);
    } else if (!(done & 1u)) {        // no answer, or a surface that the kernel cannot mark (purgeable, for example): a lock on a thread that may wait
        static dispatch_queue_t queue; static dispatch_once_t once;
        dispatch_once(&once, ^{ queue = dispatch_queue_create("nvmtl.surface-seed", DISPATCH_QUEUE_SERIAL); });
        id keep = (__bridge id)surf;
        dispatch_async(queue, ^{
            if (IOSurfaceLock((__bridge IOSurfaceRef)keep, 0, NULL) == kIOReturnSuccess) IOSurfaceUnlock((__bridge IOSurfaceRef)keep, 0, NULL);
        });
    }
    return IOSurfaceGetSeed(surf);
}
// A 4:2:2 texture wrapping an IOSurface plane (video frames): the surface's packed rows are copied and decoded whenever the
// seed changes. Publish GPU writes only after their submission part has landed.
// After a copy out: is the image what the surface holds? Not while a later part writes it: that one may fail. The part that copies still counts itself.
static BOOL nvmtl_surface_settled(NVMTLTexture *t) { return atomic_load(&t->_gpuWrites) <= 1; }
static BOOL nvmtl_y422_current(NVMTLTexture *t) { return atomic_load(&t->_gpuWrites) || (t->_y422Synced && IOSurfaceGetSeed(t->_y422Surf) == t->_y422Seed); }
- (BOOL)nvmtlY422SurfaceIn { return [self nvmtlY422SurfaceCopy:NO]; }
- (BOOL)nvmtlY422SurfaceCopy:(BOOL)out { return [self nvmtlY422Pages:out unlocked:out && nvmtl_surface_jobs()]; }
- (BOOL)nvmtlY422Pages:(BOOL)out unlocked:(BOOL)jobs {
    uint32_t seed = 0, flags = out ? 0 : kIOSurfaceLockReadOnly;
    if (!out && nvmtl_y422_current(self)) return YES;
    // Before the monitor: the lock can wait for a job that ends after its own copy out.
    if (!jobs && IOSurfaceLock(_y422Surf, flags, &seed) != kIOReturnSuccess) return NO;
    @synchronized (self) {
        if (!out && nvmtl_y422_current(self)) { if (!jobs) IOSurfaceUnlock(_y422Surf, flags, NULL); return YES; }
        if (!out && jobs) seed = IOSurfaceGetSeed(_y422Surf);   // before the copy: a write meanwhile shows at the next question
        uint8_t *base = IOSurfaceGetBaseAddressOfPlane(_y422Surf, (uint32_t)_y422Plane);
        const size_t row = IOSurfaceGetBytesPerRowOfPlane(_y422Surf, (uint32_t)_y422Plane), span = nvmtl_y422_row_bytes(_i.w);
        const size_t rows = IOSurfaceGetHeightOfPlane(_y422Surf, (uint32_t)_y422Plane);
        const uintptr_t b0 = (uintptr_t)IOSurfaceGetBaseAddress(_y422Surf), bp = (uintptr_t)base;
        const size_t alloc = IOSurfaceGetAllocSize(_y422Surf);
        const BOOL inAlloc = !b0 || !alloc || (bp >= b0 && _i.h && bp - b0 <= alloc
            && span <= alloc - (bp - b0)
            && (size_t)(_i.h - 1) <= (alloc - (bp - b0) - span) / (row ? row : 1));
        const BOOL ok = base && row >= span && rows >= _i.h && inAlloc;
        if (ok) {
            for (uint32_t y = 0; y < _i.h; y++) {
                uint8_t *raw = (uint8_t *)_y422Raw.map + y * span;
                if (out) memcpy(base + y * row, raw, span);
                else memcpy(raw, base + y * row, span);
            }
        }
        if (jobs && out) seed = nvmtl_surface_new_seed(_y422Surf);
        else if (!jobs && IOSurfaceUnlock(_y422Surf, flags, &seed) != kIOReturnSuccess) return NO;
        if (!ok) return NO;
        if (!out && ![self nvmtlY422Upload:0 rows:_i.h]) return NO;
        _y422Seed = seed;
        _y422Synced = nvmtl_surface_settled(self);
        return YES;
    }
}
// The image holds what the surface holds: nothing to copy in. Under the monitor of the surface; *vgen is what a copy made now records.
static BOOL nvmtl_surface_in_current(NVMTLTexture *r, uint32_t *vgen) {
    const uint32_t now = IOSurfaceGetSeed(r->_surf);
    *vgen = r->_vramOn ? 0 : nvmtl_vram_gen(r->_surf, r->_plane);
    if (atomic_load(&r->_gpuWrites)) return YES;   // the GPU writes it: nothing is newer
    if (r->_surfSynced && now == r->_surfSeed && (r->_vramOn || *vgen == r->_surfGen)) return YES;
    if (!r->_vramOn || !nvmtl_vram_tag_current(r->_surf, r->_plane, now)) return NO;
    r->_surfSeed = now; r->_surfSynced = YES; g_surfin_skip++;
    static unsigned ns; if (ns++ < 6 || ns % 2000 == 0) nvlog("item 7: surface-in SKIPPED (shared VRAM current at seed %u): %llu skipped, %llu copied", now, g_surfin_skip, g_surfin_copy);
    return YES;
}
static int nvmtl_surface_pages_in(NVMTLTexture *r) {
    void *base = IOSurfaceGetBaseAddressOfPlane(r->_surf, (uint32_t)r->_plane);
    const size_t row = IOSurfaceGetBytesPerRowOfPlane(r->_surf, (uint32_t)r->_plane);
    if (!base || !row) return -1;
    // <wtl> Intel/AMD: the surface's pages are imported once per texture; NVIDIA imports them per upload
    int rc = nvmtl_surface_host_xfer(r, row, 1);
    if (rc && nvmtl_vk_vendor() == 0x10de && nvmtl_surfin_import()) {
        const size_t off = (size_t)((uint8_t *)base - (uint8_t *)IOSurfaceGetBaseAddress(r->_surf));
        rc = nvmtl_vk_image_write_host(r->_q, &r->_i, base, row, IOSurfaceGetAllocSize(r->_surf) - off);
    }
    if (rc) rc = nvmtl_vk_image_write(r->_q, &r->_i, base, row);
    // </wtl>
#if !NVMTL_RELEASE
    if (!rc && r->_i.bpp == 4) { char tag[24]; snprintf(tag, sizeof tag, "in%u-", (unsigned)IOSurfaceGetID(r->_surf)); nvmtl_frame_dump(tag, base, row, r->_i.w, r->_i.h); }
#endif
    return rc;
}
// On the thread that hands a job to the GPU, right before the kernel hears of it. That thread may also be the one that ends the jobs, and a lock
// waits for them: the pages are read as they are, and a CPU write meanwhile shows in the seed.
// NO: a copy failed, and the image does not hold what the surface holds.
- (BOOL)nvmtlSurfaceRefresh {
    if (_y422Surf) { for (int i = 0; i < 4 && !nvmtl_y422_current(self); i++) if (![self nvmtlY422Pages:NO unlocked:YES]) return NO; return YES; }
    @synchronized (nvmtl_surface_sync(self)) {
        uint32_t vgen;
        for (int i = 0; i < 4 && !nvmtl_surface_in_current(self, &vgen); i++) {
            const uint32_t seed = IOSurfaceGetSeed(_surf);
            if (![self nvmtlSurfaceCopyable]) return YES;
            if (nvmtl_surface_pages_in(self)) return NO;
            _surfSeed = seed; _surfSynced = YES; _surfGen = vgen; g_surfin_copy++;
        }
    }
    return YES;
}
- (void)nvmtlSurfaceIn { [self nvmtlSurfaceInFor:nil]; }
- (void)nvmtlSurfaceInFor:(NVMTLCommandBuffer *)cb {
    if (_y422Surf) { [self nvmtlY422SurfaceIn]; return; }
    NVMTLTexture *r = _parent ? _parent : self;
    if (!r->_surf) return;
    if (r->_hostImg || r->_xescaleTiled) {
        const uint32_t seed = IOSurfaceGetSeed(r->_surf);
        if (r->_surfSynced && seed != r->_surfSeed) {
            os_unfair_lock_lock(&r->_wsBgLock);
            r->_wsBg.valid = 0u;
            r->_wsBg.prev_valid = 0u;
            os_unfair_lock_unlock(&r->_wsBgLock);
        }
        r->_surfSeed = seed; r->_surfSynced = YES; return;
    }   // CPU writes are already in the image
    uint32_t vgen;
    @synchronized (nvmtl_surface_sync(r)) { if (nvmtl_surface_in_current(r, &vgen) || ![r nvmtlSurfaceCopyable]) return; }
    // Without the monitor: the lock can wait for a job that ends after its own copy out, and that copy takes the monitor.
    uint32_t seed = 0;
    if (IOSurfaceLock(r->_surf, kIOSurfaceLockReadOnly, &seed) != kIOReturnSuccess) { nvlog("G13 surface-in: IOSurfaceLock FAILED"); return; }
    @synchronized (nvmtl_surface_sync(r)) {
    // Ask again: another thread, or the job that the lock waited for, may have made the image current meanwhile, or an earlier buffer that
    // writes it was committed (nvmtl_surface_settle_copies). This copy would undo what the GPU wrote.
    if (nvmtl_surface_in_current(r, &vgen) || nvmtl_surface_pending_write(cb, r)) {
        IOSurfaceUnlock(r->_surf, kIOSurfaceLockReadOnly, NULL);
        return;
    }
    const int rc = nvmtl_surface_pages_in(r);
    IOSurfaceUnlock(r->_surf, kIOSurfaceLockReadOnly, NULL);
    if (rc) { nvlog("G13 surface-in: upload FAILED (%ux%u) — retried at the next use", r->_i.w, r->_i.h); return; }
    r->_surfSeed = seed; r->_surfSynced = YES; r->_surfGen = vgen;
    g_surfin_copy++; if (r->_vramOn) nvmtl_vram_tag_set(r->_surf, r->_plane, seed);
    static unsigned n; if (n++ < 6 || n % 2000 == 0) nvlog("G13 surface-in #%u: %ux%u surface %p seed %u uploaded", n, r->_i.w, r->_i.h, (void *)r->_surf, seed);
    }
}
- (BOOL)nvmtlSurfaceOut { return [self nvmtlSurfaceOutDirtied:NO bumpSeed:YES outSeed:NULL]; }
- (BOOL)nvmtlSurfaceOutDirtied:(BOOL)dirtied { return [self nvmtlSurfaceOutDirtied:dirtied bumpSeed:YES outSeed:NULL]; }
- (void)nvmtlSurfaceOutRecordSeed:(uint32_t)seed {
    NVMTLTexture *r = _parent ? _parent : self;
    if (!r->_surf) return;
    r->_surfSeed = seed ? seed : IOSurfaceGetSeed(r->_surf);
    r->_surfSynced = YES;
    atomic_store_explicit(&r->_selfWriteTag, (1ull << 32) | (uint64_t)r->_surfSeed, memory_order_release);
}
// A re-mark after the commit's (nvmtlSurfaceOutDirtied:) that found the accelerator lock taken is retried here, off the
// completion thread: a CPU lock that paged the surface off between the commit's two marks would otherwise leave its
// unfinished copy current until the surface is drawn again. Each retry is again a try that never waits for the lock,
// right after checking that the seed has not moved (a CPU write, or a newer commit marked it again): a mark that waited
// for the lock could land after a CPU write that came in meanwhile and make the older VRAM current over it. 50 tries,
// 2 ms apart; the texture then follows the seed the mark left.
static void nvmtl_surface_remark_later(NVMTLTexture *r, uint32_t seed) {
    static dispatch_queue_t queue; static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("nvmtl.surface-remark", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        int marked = 1;
        for (int i = 0; i < 50 && marked > 0; i++) {
            if (i) usleep(2000);
            if (IOSurfaceGetSeed(r->_surf) != seed) return;
            marked = nvmtl_vk_surface_dirty_try((uint32_t)IOSurfaceGetID(r->_surf), (uint32_t)r->_plane);
        }
        if (marked) return;
        @synchronized (nvmtl_surface_sync(r)) {
            if (r->_surfSeed != seed) return;
            const uint32_t now = IOSurfaceGetSeed(r->_surf);
            r->_surfSeed = now; r->_surfGen = nvmtl_vram_tag_bump(r->_surf, r->_plane, now);
        }
    });
}
// dirtied: the commit already marked this surface's shared VRAM newest in the kernel (WindowServer, with an accelerator
// whose page-off waits for the GPU). It is marked again in case a CPU lock paged it off since, but only if the accelerator
// lock is free: a page-off waiting for another surface's pending GPU write holds that lock until the write is released,
// by the same completion thread that would be blocked here. Taken, the commit's mark stands and the re-mark is retried
// off this thread (nvmtl_surface_remark_later).
- (BOOL)nvmtlSurfaceOutDirtied:(BOOL)dirtied bumpSeed:(BOOL)bumpSeed outSeed:(uint32_t *)outSeed {
    NVMTLTexture *r = _parent ? _parent : self;
    if (!r->_surf) return YES;
    nvmtl_vk_image_upload_barrier(&r->_i);
    if (r->_hostImg || (r->_xescaleTiled && !r->_xescaleNeedsReadback)) {   // the GPU wrote the surface's pages (or companion scanout); avoid-sync lock bumps the seed without deadlocking on performTransaction
        if (r->_wsInternalCompanion) {
            r->_surfSynced = YES;
            if (outSeed) *outSeed = r->_surfSeed;
            return YES;
        }
        uint32_t seed = 0;
        if (bumpSeed && !nvmtl_noseed() && nvmtl_surface_jobs()) { seed = nvmtl_surface_new_seed(r->_surf); bumpSeed = NO; }
        if (bumpSeed && !nvmtl_noseed()) {
            NVMTLSurfaceSeed *state = objc_getAssociatedObject((__bridge id)r->_surf, &nvmtl_seed_key);
            @synchronized (state) {
                const uint32_t before = IOSurfaceGetSeed(r->_surf);
                if (IOSurfaceLock(r->_surf, kIOSurfaceLockAvoidSync, NULL) == kIOReturnSuccess) {
                    if (IOSurfaceUnlock(r->_surf, kIOSurfaceLockAvoidSync, &seed) == kIOReturnSuccess && state) {
                        const uint32_t delta = IOSurfaceGetSeed(r->_surf) - before;
                        if (delta == 1u) ++state->gpuLocks;
                        // A stalled count cannot distinguish writes for this surface lifetime.
                        if (!delta) state->stalled = YES;
                    }
                }
            }
        }
        r->_surfSeed = seed ? seed : IOSurfaceGetSeed(r->_surf); r->_surfSynced = YES;
        atomic_store_explicit(&r->_selfWriteTag, (1ull << 32) | (uint64_t)r->_surfSeed, memory_order_release);
        if (outSeed) *outSeed = r->_surfSeed;
        return YES;
    }
    @synchronized (nvmtl_surface_sync(r)) {
    nvtrace("SURFOUT surf %u %ux%u vramOn %d t=%llu", (unsigned)IOSurfaceGetID(r->_surf), r->_i.w, r->_i.h, (int)r->_vramOn,
            (unsigned long long)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000));
    const int marked = !r->_vramOn ? -1 : dirtied ? nvmtl_vk_surface_dirty_try((uint32_t)IOSurfaceGetID(r->_surf), (uint32_t)r->_plane)
                                                   : nvmtl_vk_surface_dirty((uint32_t)IOSurfaceGetID(r->_surf), (uint32_t)r->_plane);
    if (r->_vramOn && (dirtied || !marked)) {
        uint32_t seed = IOSurfaceGetSeed(r->_surf);
        r->_surfSeed = seed; r->_surfSynced = YES;
    atomic_store_explicit(&r->_selfWriteTag, (1ull << 32) | (uint64_t)seed, memory_order_release);
        r->_surfGen = nvmtl_vram_tag_bump(r->_surf, r->_plane, seed);
        if (dirtied && marked > 0) nvmtl_surface_remark_later(r, seed);
        static unsigned nd; if (nd++ < 6 || nd % 5000 == 0) nvlog("surface-out -> dirty, no copy (%ux%u surface %u seed %u, #%u)", r->_i.w, r->_i.h, (unsigned)IOSurfaceGetID(r->_surf), seed, nd);
        if (outSeed) *outSeed = seed;
        return YES;
    }
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    uint32_t lockopt = nvmtl_noseed() ? kIOSurfaceLockReadOnly : (!r->_vramOn ? kIOSurfaceLockAvoidSync : 0);
    const BOOL jobs = nvmtl_surface_jobs();
    if (!jobs && IOSurfaceLock(r->_surf, lockopt, NULL) != kIOReturnSuccess) { nvlog("G13 surface-out: IOSurfaceLock FAILED"); return NO; }
    void *base = IOSurfaceGetBaseAddressOfPlane(r->_surf, (uint32_t)r->_plane);
    size_t row = IOSurfaceGetBytesPerRowOfPlane(r->_surf, (uint32_t)r->_plane);
    if (![r nvmtlSurfaceCopyable]) {
        if (!(base && row && r->_i.bpp && row >= (size_t)r->_i.w * r->_i.bpp && (size_t)r->_i.h * row <= IOSurfaceGetAllocSize(r->_surf))) {
            if (!jobs) IOSurfaceUnlock(r->_surf, lockopt, NULL);
            return YES;
        }
    }
    int rc = !(base && row) ? -1 : !nvmtl_surface_host_xfer(r, row, 0) ? 0 : nvmtl_vk_image_read(r->_q, &r->_i, base, row);
#if !NVMTL_RELEASE
    if (!rc && r->_i.bpp == 4) { char tag[24]; snprintf(tag, sizeof tag, "out%u-", (unsigned)IOSurfaceGetID(r->_surf)); nvmtl_frame_dump(tag, base, row, r->_i.w, r->_i.h); }
#endif
    uint32_t seed = 0; IOReturn unlocked = kIOReturnSuccess;
    if (!jobs) unlocked = IOSurfaceUnlock(r->_surf, lockopt, &seed);
    else if (!nvmtl_noseed()) seed = nvmtl_surface_new_seed(r->_surf);
    if (lockopt & kIOSurfaceLockReadOnly) seed = IOSurfaceGetSeed(r->_surf);
    if (rc || unlocked != kIOReturnSuccess) { nvlog("G13 surface-out: readback FAILED (%ux%u)", r->_i.w, r->_i.h); return NO; }
    r->_surfSeed = seed; r->_surfSynced = nvmtl_surface_settled(r);
    atomic_store_explicit(&r->_selfWriteTag, (1ull << 32) | (uint64_t)seed, memory_order_release);
    r->_surfGen = r->_vramOn ? r->_surfGen : nvmtl_vram_gen(r->_surf, r->_plane);
    if (r->_vramOn && !(lockopt & kIOSurfaceLockReadOnly)) nvmtl_vram_tag_set(r->_surf, r->_plane, seed);
    static unsigned n; if (n++ < 6 || n % 2000 == 0) nvlog("G13 surface-out #%u: %ux%u surface %p seed %u, %.2f ms", n, r->_i.w, r->_i.h,
        (void *)r->_surf, seed, (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6);
    if (outSeed) *outSeed = seed;
    return YES;
    }
}
- (NSUInteger)width  { return MAX(1u, [self nvinfo]->w >> _baseLevel); }
- (NSUInteger)height { return MAX(1u, [self nvinfo]->h >> _baseLevel); }
- (NSUInteger)depth  { nvk_image *i = [self nvinfo]; return i->mtl_type == 7 ? MAX(1u, i->layers >> _baseLevel) : 1; }
- (NSUInteger)mipmapLevelCount { if (_parent) return _mips ? _mips : 1; uint32_t m = [self nvinfo]->mips; return m ? m : 1; }
- (id<MTLTexture>)parentTexture { return _viewParent; }
- (id<MTLResource>)rootResource { return _viewParent ? (id<MTLResource>)_viewParent : (id<MTLResource>)_backBuf; }
- (kern_return_t)setOwnerWithIdentity:(task_id_token_t)t { return nvmtl_owner_check(t); }
- (NSUInteger)parentRelativeLevel { return _relativeLevel; }
- (NSUInteger)parentRelativeSlice { return _relativeSlice; }
- (NSUInteger)arrayLength { uint32_t l = _parent ? _viewSlices : ([self nvinfo]->layers ?: 1), t = (uint32_t)[self textureType]; return t == 6 ? l / 6 : (t == 1 || t == 3 || t == 8) ? l : 1; }
- (NSUInteger)sampleCount { return [self nvinfo]->samples > 1 ? [self nvinfo]->samples : 1; }
- (MTLTextureType)textureType { return (MTLTextureType)(_parent ? _viewType : [self nvinfo]->mtl_type); }
- (MTLPixelFormat)pixelFormat { return _fmt ? _fmt : MTLPixelFormatRGBA8Unorm; }
- (IOSurfaceRef)iosurface { return _shareable ? NULL : _surf; }
- (NSUInteger)iosurfacePlane { return _plane; }
- (MTLStorageMode)storageMode { NVMTLTexture *r = _parent ? _parent : self; if (r->_shareable) return MTLStorageModePrivate;
    NVMTLHeap *hp = r->_heap ? r->_heap : r->_subHeap; return hp ? hp->_storage : (MTLStorageMode)((r->_ropt >> MTLResourceStorageModeShift) & 0xF); }
- (BOOL)isFramebufferOnly { NVMTLTexture *r = _parent ? _parent : self; return r->_fbo; }
- (BOOL)isDrawable { return _isDrawable; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (MTLCPUCacheMode)cpuCacheMode { NVMTLTexture *r = _parent ? _parent : self; return nvmtl_res_cache(r->_heap ? r->_heap : r->_subHeap, r->_ropt); }
- (MTLHazardTrackingMode)hazardTrackingMode { NVMTLTexture *r = _parent ? _parent : self; return nvmtl_res_hazard(r->_heap ? r->_heap : r->_subHeap, r->_ropt); }
- (MTLResourceOptions)resourceOptions { return ((MTLResourceOptions)[self storageMode] << MTLResourceStorageModeShift) | (MTLResourceOptions)[self cpuCacheMode]
                                            | ((MTLResourceOptions)[self hazardTrackingMode] << MTLResourceHazardTrackingModeShift); }
- (BOOL)isAliasable { @synchronized (self) { return _aliased; } }
- (void)makeAliasable {
    NVMTLHeap *h = nil; NSUInteger c = 0, o = 0; BOOL p = NO;
    @synchronized (self) {
        if (!_subHeap || _aliased) return;
        h = _subHeap; c = _subCharge; _subCharge = 0; _aliased = YES;
        p = _subPlaced; o = _heapOffset; _subPlaced = NO;
    }
    if (c) { if (p) [h nvmtlGiveRange:o length:c]; [h nvmtlReleaseSubAllocation:c]; }
}
- (MTLTextureUsage)usage { return (MTLTextureUsage)nvmtl_resolved_texture_usage((uint64_t)_usage, _hasSwz ? 1 : 0); }
- (id<MTLBuffer>)buffer { return _backBuf ? (_backBuf->_rowSource ?: _backBuf) : _parent ? [_parent buffer] : nil; }
- (NSUInteger)bufferOffset { return _backBuf ? (_backBuf->_rowSource ? _backBuf->_rowSourceOff : _backOff) : _parent ? [_parent bufferOffset] : 0; }
- (NSUInteger)bufferBytesPerRow { return _backBuf ? (_backBuf->_rowSource ? _backBuf->_rowHostPitch : _backBPR) : _parent ? [_parent bufferBytesPerRow] : 0; }
- (BOOL)isShareable { return _shareable; }
- (MTLTextureSwizzleChannels)swizzle { return _hasSwz ? _swz : MTLTextureSwizzleChannelsMake(MTLTextureSwizzleRed, MTLTextureSwizzleGreen, MTLTextureSwizzleBlue, MTLTextureSwizzleAlpha); }
- (BOOL)isSparse { NVMTLTexture *r = _parent ? _parent : self; return (r->_heap && r->_heap->_type == MTLHeapTypeSparse) || (r->_subHeap && r->_subHeap->_type == MTLHeapTypeSparse); }
- (uint32_t)swizzleKey { MTLTextureSwizzleChannels c = [self swizzle]; return (uint32_t)c.red | (uint32_t)c.green << 8 | (uint32_t)c.blue << 16 | (uint32_t)c.alpha << 24; }
- (BOOL)allowGPUOptimizedContents { return !(_parent ?: self)->_noGpuOpt; }
- (MTLTextureCompressionType)compressionType { return MTLTextureCompressionTypeLossless; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s {
    if (_parent || _viewParent || _backBuf || _heap || _subHeap) return MTLPurgeableStateNonVolatile;
    MTLPurgeableState prev = nvmtl_purge(&_purge, s);
    nvmtl_purge_track(self, s);
    if (s == MTLPurgeableStateNonVolatile) {
        int one = 1;
        if (__atomic_compare_exchange_n(&_rstate, &one, 2, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            int r = 1;
            @synchronized (self) {
                if (!_resid && !__atomic_load_n(&_resRefs, __ATOMIC_ACQUIRE) && !__atomic_load_n(&_nviews, __ATOMIC_ACQUIRE)) {
                    if (_cubeFaces) { nvmtl_vk_image_view_destroy(_cubeFaces); _cubeFaces = NULL; }
                    [self nvmtlDropLevelViews];
                    r = nvmtl_vk_image_reback(&_i, 0, _i.a8);
                }
            }
            nvlog("residency (res1): a purged %ux%u texture was made NonVolatile -> %s", _i.w, _i.h,
                  r == 0 ? "paged back onto the card" : r == 1 ? "stays in system memory (the wall or a command buffer said no)" : "rebuild FAILED - stays in system memory");
            __atomic_store_n(&_rstate, 0, __ATOMIC_RELEASE);
        }
    }
    return prev;
}
- (void)addDebugMarker:(NSString *)m range:(NSRange)r {}
- (void)removeAllDebugMarkers {}
- (id)newSharedTextureHandle {
    if (!_shareable || !_surf) return nil;
    if (![MTLSharedTextureHandle instancesRespondToSelector:@selector(initWithIOSurface:label:)]) {
        static int said; if (!said++) nvlog("newSharedTextureHandle: MTLSharedTextureHandle has no -initWithIOSurface:label: on this OS - nil (apps1)");
        return nil; }
    MTLSharedTextureHandle *h = [[MTLSharedTextureHandle alloc] initWithIOSurface:_surf label:_label];
    if (!h) { static int said; if (said++ < 4) nvlog("newSharedTextureHandle: Metal refused surface %u (its kMetalRegistryID names no live device) - nil (apps1)",
                                                   IOSurfaceGetID(_surf)); }
    return h;
}
- (id<MTLTexture>)remoteStorageTexture { return nil; }
- (id<MTLTexture>)newRemoteTextureViewForDevice:(id<MTLDevice>)d {
    return nil; }
// An app's region, level and slice are 64-bit; the copy path below takes 32-bit. A value that does not fit
// describes no texture, and narrowing it produces a DIFFERENT region that then passes every bounds check that
// follows: an origin of 2^32 reads as 0, so the copy lands at the start of the texture instead of being
// refused. The texture-buffer paths also add origin and width together, which wraps for an origin near 2^64
// and would memcpy far outside the buffer. Apple raises an exception on a region like this; refuse it here,
// before anything is narrowed.
static BOOL nvmtl_region_fits(MTLRegion r, NSUInteger level, NSUInteger slice) {
    return r.origin.x <= UINT32_MAX && r.origin.y <= UINT32_MAX && r.origin.z <= UINT32_MAX
        && r.size.width <= UINT32_MAX && r.size.height <= UINT32_MAX && r.size.depth <= UINT32_MAX
        && level <= UINT32_MAX && slice <= UINT32_MAX;
}
// ---- GBGR422 / BGRG422 (nvmtl_yuv422.h): the image is decoded RGBA8, _y422Raw holds the packed bytes the app wrote
- (BOOL)nvmtlY422Upload:(uint32_t)y0 rows:(uint32_t)n {
    const uint32_t w = _i.w; if (!w || !n) return NO;
    const size_t rb = nvmtl_y422_row_bytes(w);
    uint8_t *rgba = malloc((size_t)w * 4 * n); if (!rgba) { nvlog("4:2:2 upload: out of memory"); return NO; }
    // Reconstruct chroma across pair boundaries, clamping only at row edges.
    const uint8_t *src = (const uint8_t *)_y422Raw.map + (size_t)y0 * rb;
    for (size_t i = 0; i < n; ++i)
        nvmtl_y422_decode_row(_y422, src + i * rb, w, rgba + i * w * 4);
    int rc = nvmtl_vk_image_write_region_level_layer(_q, [self nvi], rgba, (size_t)w * 4, 0, y0, w, n, 0, 0);
    free(rgba);
    if (rc) nvlog("4:2:2 upload FAILED");
    return rc == 0;
}
// YES when the region is a whole-pair, in-bounds rectangle of this texture's single level and slice
- (BOOL)nvmtlY422Region:(MTLRegion)r level:(NSUInteger)level slice:(NSUInteger)slice what:(const char *)what {
    if (level || slice || r.origin.z || r.size.depth > 1 || r.origin.x > _i.w || r.size.width > _i.w - r.origin.x || r.origin.y > _i.h || r.size.height > _i.h - r.origin.y
        || !nvmtl_y422_region_ok((uint32_t)r.origin.x, (uint32_t)r.size.width)) {
        nvlog("%s: 4:2:2 region (%lu,%lu %lux%lu level %lu slice %lu) is outside the texture or not whole pairs - REFUSED", what, (unsigned long)r.origin.x, (unsigned long)r.origin.y,
              (unsigned long)r.size.width, (unsigned long)r.size.height, (unsigned long)level, (unsigned long)slice);
        return NO; }
    return YES;
}
- (void)nvmtlY422Replace:(MTLRegion)r withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row {
    if (!bytes || !r.size.width || !r.size.height) return;
    const size_t rb = nvmtl_y422_row_bytes(_i.w), span = (size_t)r.size.width * 2u;
    if (row < span) { nvlog("replaceRegion: 4:2:2 bytesPerRow %lu is less than the %zu bytes of a row of the region - REFUSED", (unsigned long)row, span); return; }
    for (NSUInteger y = 0; y < r.size.height; y++)
        memcpy((uint8_t *)_y422Raw.map + (size_t)(r.origin.y + y) * rb + (size_t)r.origin.x * 2u, (const uint8_t *)bytes + y * row, span);
    [self nvmtlY422Upload:(uint32_t)r.origin.y rows:(uint32_t)r.size.height];
}
- (void)nvmtlY422Get:(MTLRegion)r into:(void *)bytes bytesPerRow:(NSUInteger)row {
    if (_y422Surf) [self nvmtlY422SurfaceIn];
    const size_t rb = nvmtl_y422_row_bytes(_i.w), span = (size_t)r.size.width * 2u;
    if (!bytes || row < span) return;
    for (NSUInteger y = 0; y < r.size.height; y++)
        memcpy((uint8_t *)bytes + y * row, (const uint8_t *)_y422Raw.map + (size_t)(r.origin.y + y) * rb + (size_t)r.origin.x * 2u, span);
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level {
    [self getBytes:bytes bytesPerRow:row bytesPerImage:0 fromRegion:region mipmapLevel:level slice:0];
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)img
      fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice {
    row = nvmtl_1d_row(self, region, row);
    if (!nvmtl_region_fits(region, level, slice)) { nvlog("getBytes:slice: the region does not fit the copy path — REFUSED"); return; }
    if (_y422) { if ([self nvmtlY422Region:region level:level slice:slice what:"getBytes"]) [self nvmtlY422Get:region into:bytes bytesPerRow:row]; return; }
    if (_tbView) {
        if (!bytes || level || slice || region.origin.y || region.origin.z || region.size.height != 1 || region.size.depth != 1) return;
        uint8_t *src = (uint8_t *)[(id<MTLBuffer>)_backBuf contents];
        if (!src || region.origin.x > _i.w || region.size.width > _i.w - region.origin.x) { nvlog("getBytes: texture buffer is not CPU-visible or the region is outside it"); return; }
        memcpy(bytes, src + _backOff + region.origin.x * _i.bpp, region.size.width * _i.bpp); return; }
    if (level >= [self mipmapLevelCount]) { nvlog("getBytes: mip level %lu — this texture has %lu", (unsigned long)level, (unsigned long)[self mipmapLevelCount]); return; }
    [self nvmtlSurfaceIn];
    nvmtl_census("getBytes", (uint32_t)region.size.width, (uint32_t)region.size.height, _surf != NULL);
    nvk_image *im = [self nvi]; BOOL vol = im->mtl_type == 7; NSUInteger nz = vol ? (region.size.depth ? region.size.depth : 1) : 1;
    if (vol && (slice || region.origin.z + nz > MAX((NSUInteger)1, self.depth >> level))) return;
    NSUInteger per = img;
    if ((!img && __builtin_mul_overflow(row, region.size.height, &per)) || (nz > 1 && per > SIZE_MAX / nz)) return;
    int rc = 0;
    for (NSUInteger zi = 0; zi < nz && !rc; zi++)
        rc = nvmtl_vk_image_read_region_level_layer(_q, im, (uint8_t *)bytes + zi * per, row, (uint32_t)region.origin.x, (uint32_t)region.origin.y,
                                                    (uint32_t)region.size.width, (uint32_t)region.size.height, (uint32_t)level + _baseLevel, (uint32_t)(vol ? region.origin.z + zi : slice + _baseSlice));
    if (rc) nvlog("texture getBytes:slice: readback FAILED");
}
// The same as nvmtl_mips_owe for an upload by the CPU, which is a submission of its own.
static void nvmtl_mip_autofill(NVMTLTexture *t, const void *bytes, size_t row, MTLRegion region, NSUInteger level) {
    NVMTLTexture *r = t->_parent ?: t;
    if (level + t->_baseLevel > 0) { r->_mipsWritten = YES; return; }
    NSUInteger mips = t.mipmapLevelCount; if (mips <= 1 || r->_mipsWritten || t->_parent || !bytes || !row || nvmtl_usage_shader_writes(t->_usage)) return;
    nvk_image *im = [t nvi]; if (!im) return; uint32_t w = im->w, h = im->h;
    if (im->mtl_type != 2 || im->bw > 1 || (im->layers ? im->layers : 1) > 1 || w > 2048 || h > 2048) return;
    if (region.origin.x || region.origin.y || region.size.width != w || region.size.height != h) return;
    unsigned bpp; switch (t.pixelFormat) {
        case MTLPixelFormatA8Unorm: case MTLPixelFormatR8Unorm: case MTLPixelFormatR8Unorm_sRGB: bpp = 1; break;
        case MTLPixelFormatRG8Unorm: case MTLPixelFormatRG8Unorm_sRGB: bpp = 2; break;
        case MTLPixelFormatRGBA8Unorm: case MTLPixelFormatRGBA8Unorm_sRGB: case MTLPixelFormatBGRA8Unorm: case MTLPixelFormatBGRA8Unorm_sRGB: bpp = 4; break;
        default: return; }
    if (bpp != im->bpp) return;
    size_t cap = (size_t)((w + 1) / 2) * ((h + 1) / 2) * bpp; uint8_t *cur = malloc(cap), *nxt = malloc(cap);
    if (!cur || !nxt) { free(cur); free(nxt); return; }
    const uint8_t *src = bytes; size_t srow = row; uint32_t sw = w, sh = h;
    for (NSUInteger l = 1; l < mips; l++) {
        uint32_t dw = sw > 1 ? sw / 2 : 1, dh = sh > 1 ? sh / 2 : 1;
        for (uint32_t y = 0; y < dh; y++) for (uint32_t x = 0; x < dw; x++) {
            uint32_t x0 = 2 * x, x1 = 2 * x + 1 < sw ? 2 * x + 1 : x0, y0 = 2 * y, y1 = 2 * y + 1 < sh ? 2 * y + 1 : y0;
            const uint8_t *p00 = src + (size_t)y0 * srow + (size_t)x0 * bpp, *p01 = src + (size_t)y0 * srow + (size_t)x1 * bpp;
            const uint8_t *p10 = src + (size_t)y1 * srow + (size_t)x0 * bpp, *p11 = src + (size_t)y1 * srow + (size_t)x1 * bpp;
            uint8_t *d = nxt + ((size_t)y * dw + x) * bpp;
            for (unsigned c = 0; c < bpp; c++) d[c] = (uint8_t)((p00[c] + p01[c] + p10[c] + p11[c] + 2) / 4); }
        if (nvmtl_vk_image_write_region_level_layer(t->_q, im, nxt, (size_t)dw * bpp, 0, 0, dw, dh, (uint32_t)l, t->_baseSlice)) break;
        uint8_t *tmp = cur; cur = nxt; nxt = tmp; src = cur; srow = (size_t)dw * bpp; sw = dw; sh = dh;
    }
    free(cur); free(nxt);
}
static BOOL nvmtl_replace_host_iosurf_direct(NVMTLTexture *self, MTLRegion region, NSUInteger level, NSUInteger slice,
                                             const void *bytes, NSUInteger row) {
    NVMTLTexture *r = self->_parent ? self->_parent : self;
    if (!bytes || !r->_hostImg || !r->_surf) return NO;
    nvk_image *im = [self nvi];
    if (!im || im->mtl_type != 2 || im->bw > 1 || im->bh > 1) return NO;
    if (level + self->_baseLevel != 0 || slice + self->_baseSlice != 0) return NO;
    if (region.origin.z != 0 || region.size.depth > 1) return NO;
    const size_t bpp = im->bpp ? im->bpp : 4;
    if (region.origin.x > im->w || region.size.width > im->w - region.origin.x ||
        region.origin.y > im->h || region.size.height > im->h - region.origin.y) return NO;
    const size_t copyBytes = (size_t)region.size.width * bpp;
    if (!copyBytes || row < copyBytes) return NO;
    nvmtl_vk_image_upload_barrier(im);
    const BOOL jobs = nvmtl_surface_jobs();
    if (!jobs && IOSurfaceLock(r->_surf, kIOSurfaceLockAvoidSync, NULL) != kIOReturnSuccess) return NO;
    const BOOL multi = IOSurfaceGetPlaneCount(r->_surf) > 1;
    uint8_t *base = (uint8_t *)(multi ? IOSurfaceGetBaseAddressOfPlane(r->_surf, (uint32_t)r->_plane)
                                      : IOSurfaceGetBaseAddress(r->_surf));
    const size_t drow = multi ? IOSurfaceGetBytesPerRowOfPlane(r->_surf, (uint32_t)r->_plane)
                              : IOSurfaceGetBytesPerRow(r->_surf);
    const size_t sh = multi ? IOSurfaceGetHeightOfPlane(r->_surf, (uint32_t)r->_plane)
                            : IOSurfaceGetHeight(r->_surf);
    BOOL ok = NO;
    if (base && drow >= (size_t)im->w * bpp && im->h <= sh) {
        for (NSUInteger ry = 0; ry < region.size.height; ry++) {
            memcpy(base + (size_t)(region.origin.y + ry) * drow + (size_t)region.origin.x * bpp,
                   (const uint8_t *)bytes + (size_t)ry * row, copyBytes);
        }
        ok = YES;
    }
    uint32_t seed = 0;
    if (!jobs) IOSurfaceUnlock(r->_surf, kIOSurfaceLockAvoidSync, &seed);
    else if (ok) seed = nvmtl_surface_new_seed(r->_surf);
    if (ok) {
        r->_rtFresh = NO;
        r->_surfSeed = seed ? seed : IOSurfaceGetSeed(r->_surf);
        r->_surfSynced = YES;
        atomic_store_explicit(&r->_selfWriteTag, (1ull << 32) | (uint64_t)r->_surfSeed, memory_order_release);
    }
    return ok;
}
// Will the upload be taken? A row that is too short is refused, and then the texture must hold zeros.
static inline BOOL nvmtl_replace_ok(NVMTLTexture *t, MTLRegion r, const void *bytes, NSUInteger row) {
    const NSUInteger bw = t->_i.bw ?: 1;
    return bytes && row >= (r.size.width + bw - 1) / bw * (t->_i.bpp ?: 4);
}
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row {
    if (nvmtl_replace_ok(self, region, bytes, row)) nvmtl_rt_copy(self, level, 0, region.size, region.origin);
    row = nvmtl_1d_row(self, region, row);
    if (!nvmtl_region_fits(region, level, 0)) { nvlog("replaceRegion: the region does not fit the copy path — REFUSED"); return; }
    if (_y422) { if ([self nvmtlY422Region:region level:level slice:0 what:"replaceRegion"]) [self nvmtlY422Replace:region withBytes:bytes bytesPerRow:row]; return; }
    if (level >= [self mipmapLevelCount]) { nvlog("replaceRegion: mip level %lu — this texture has %lu", (unsigned long)level, (unsigned long)[self mipmapLevelCount]); return; }
    if (_tbView || region.size.depth > 1 || region.origin.z) { [self replaceRegion:region mipmapLevel:level slice:0 withBytes:bytes bytesPerRow:row bytesPerImage:0]; return; }
    { int was = nvtrace_scope([self nvi]->w, [self nvi]->h);
      if (nvmtl_trace_on() && [self nvi]->bw <= 1) { unsigned nz, nn; size_t valid = (size_t)region.size.width * [self nvi]->bpp; if (row && valid > row) valid = row;
        nvmtl_nonzero(bytes, row, valid, (uint32_t)region.size.height, &nz, &nn);
        nvtrace("REPLACE %lux%lu at %lu,%lu level %lu row %lu -> tex %ux%u surf %u | nonzero %u/%u sampled bytes", (unsigned long)region.size.width,
            (unsigned long)region.size.height, (unsigned long)region.origin.x, (unsigned long)region.origin.y, (unsigned long)level, (unsigned long)row,
            [self nvi]->w, [self nvi]->h, nvmtl_surf_id(self), nz, nn); }
      g_trace_mute = was; }
    if (nvmtl_replace_host_iosurf_direct(self, region, level, 0, bytes, row)) {
        nvmtl_mip_autofill(self, bytes, row, region, level);
        return;
    }
    if (!bytes || row < (size_t)_i.w * (_i.bpp ? _i.bpp : 4) || !nvmtl_surface_full_overwrite(self, region, level, 0)) [self nvmtlSurfaceIn];
    if (nvmtl_vk_image_write_region_level_layer(_q, [self nvi], (const uint8_t *)bytes, row, (uint32_t)region.origin.x, (uint32_t)region.origin.y,
                                                (uint32_t)region.size.width, (uint32_t)region.size.height, (uint32_t)level + _baseLevel, _baseSlice))
        nvlog("replaceRegion: upload FAILED");
    else {
        NVMTLTexture *root = self->_parent ?: self;
        root->_rtFresh = NO;
        if (root->_surf && !root->_hostImg && !(root->_xescaleTiled && !root->_xescaleNeedsReadback))
            [self nvmtlSurfaceOut];
        nvmtl_mip_autofill(self, bytes, row, region, level);
    }
}
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice
            withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)img {
    if (nvmtl_replace_ok(self, region, bytes, row)) nvmtl_rt_copy(self, level, slice, region.size, region.origin);
    row = nvmtl_1d_row(self, region, row);
    if (!nvmtl_region_fits(region, level, slice)) { nvlog("replaceRegion:slice: the region does not fit the copy path — REFUSED"); return; }
    if (_y422) { if ([self nvmtlY422Region:region level:level slice:slice what:"replaceRegion"]) [self nvmtlY422Replace:region withBytes:bytes bytesPerRow:row]; return; }
    if (_tbView) {
        if (!bytes || level || slice || region.origin.y || region.origin.z || region.size.height != 1 || region.size.depth != 1) return;
        id<MTLBuffer> bb = (id<MTLBuffer>)_backBuf; uint8_t *dst = (uint8_t *)[bb contents];
        if (!dst || region.origin.x > _i.w || region.size.width > _i.w - region.origin.x) { nvlog("replaceRegion: texture buffer is not CPU-visible or the region is outside it"); return; }
        const NSUInteger at = _backOff + region.origin.x * _i.bpp, len = region.size.width * _i.bpp; memcpy(dst + at, bytes, len);
        if (bb.storageMode == MTLStorageModeManaged) [bb didModifyRange:NSMakeRange(at, len)];
        return; }
    if (level >= [self mipmapLevelCount]) { nvlog("replaceRegion: mip level %lu — this texture has %lu", (unsigned long)level, (unsigned long)[self mipmapLevelCount]); return; }
    nvk_image *im = [self nvi]; BOOL vol = im->mtl_type == 7;
    if (!vol && nvmtl_replace_host_iosurf_direct(self, region, level, slice, bytes, row)) {
        nvmtl_mip_autofill(self, bytes, row, region, level);
        return;
    }
    if (!bytes || row < (size_t)_i.w * (_i.bpp ? _i.bpp : 4) || !nvmtl_surface_full_overwrite(self, region, level, slice)) [self nvmtlSurfaceIn];
    NSUInteger nz = vol ? (region.size.depth ? region.size.depth : 1) : 1;
    if (!vol && (region.size.depth > 1 || region.origin.z)) { nvlog("replaceRegion:slice: depth %lu@z%lu on a non-3D texture — REFUSED", (unsigned long)region.size.depth, (unsigned long)region.origin.z); return; }
    if (vol && (slice || region.origin.z + nz > MAX((NSUInteger)1, self.depth >> level))) return;
    NSUInteger per = img;
    if ((!img && __builtin_mul_overflow(row, region.size.height, &per)) || (nz > 1 && per > SIZE_MAX / nz)) return;
    int rc = 0;
    for (NSUInteger zi = 0; zi < nz && !rc; zi++)
        rc = nvmtl_vk_image_write_region_level_layer(_q, im, (const uint8_t *)bytes + zi * per, row, (uint32_t)region.origin.x, (uint32_t)region.origin.y,
                                                     (uint32_t)region.size.width, (uint32_t)region.size.height, (uint32_t)level + _baseLevel, (uint32_t)(vol ? region.origin.z + zi : slice + _baseSlice));
    if (rc) nvlog("replaceRegion:slice: upload FAILED");
    else {
        NVMTLTexture *root = self->_parent ?: self;
        root->_rtFresh = NO;
        if (root->_surf && !root->_hostImg && !(root->_xescaleTiled && !root->_xescaleNeedsReadback))
            [self nvmtlSurfaceOut];
        if (!vol) nvmtl_mip_autofill(self, bytes, row, region, level);
    }
}
// A view of a texture buffer is another texel-buffer view of the same bytes. Apple's GL asks for one whenever a buffer
// texture is sampled through a sampler of another type (Minecraft 26's R8Sint/R32Float buffer textures), every draw
// until it gets one.
static NVMTLTexture *nvmtl_texbuf_view(NVMTLTexture *t, MTLPixelFormat f) {
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (!t->_backBuf || nvmtl_pixfmt_public(f, &vkf, &bpp, &a8) || a8 || !bpp || !t->_backBPR || t->_backBPR % bpp) {
        nvlog("newTextureView: texture-buffer view as format %lu is not carried -> nil", (unsigned long)f); return nil; }
    MTLTextureDescriptor *d = [MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:f width:t->_backBPR / bpp
                                                                            resourceOptions:[t->_backBuf resourceOptions] usage:t->_usage];
    return nvmtl_texbuf_make(t->_backBuf, d, t->_backOff);
}
// The swizzled view of a depth or stencil texture serves the sampled binds only; _ownView stays without a swizzle for attachments.
static void nvmtl_depth_view_swizzle(NVMTLTexture *v, uint32_t vkf, uint32_t aspects, const uint8_t e4[4]) {
    if (nvmtl_vk_image_view_create_range_swz([v nvimg], vkf, 0, aspects & NVMTL_ASPECT_DEPTH ? NVMTL_ASPECT_DEPTH : NVMTL_ASPECT_STENCIL, v->_baseLevel, v->_mips, v->_baseSlice, v->_viewSlices, v->_viewType, e4, &v->_swzView)) {
        v->_swzView = NULL; nvlog("newTextureView:swizzle: no swizzled view of depth format %u - the view keeps the identity mapping", vkf); return; }
    v->_swz = MTLTextureSwizzleChannelsMake((MTLTextureSwizzle)e4[0], (MTLTextureSwizzle)e4[1], (MTLTextureSwizzle)e4[2], (MTLTextureSwizzle)e4[3]); v->_hasSwz = YES;
}
- (id<MTLTexture>)nvmtlViewWithFormat:(MTLPixelFormat)f levels:(NSRange)levels effectiveSwizzle:(const uint8_t *)effSwz {
    if (!levels.length || levels.location >= self.mipmapLevelCount || levels.length > self.mipmapLevelCount - levels.location) return nil;
    uint8_t e4[4] = { 2u, 3u, 4u, 5u };
    if (effSwz) {
        memcpy(e4, effSwz, sizeof(e4));
    } else if (_hasSwz) {
        e4[0] = (uint8_t)_swz.red; e4[1] = (uint8_t)_swz.green; e4[2] = (uint8_t)_swz.blue; e4[3] = (uint8_t)_swz.alpha;
    }
    const BOOL isIdentity = nvmtl_swizzle_is_identity(e4) != 0;
    if ([self nvimg]->mtl_type == 9) {
        if (!isIdentity) {
            static int said; if (!said++) nvlog("newTextureView:swizzle: a texture buffer cannot be swizzled -> nil (said once)");
            return nil;
        }
        return nvmtl_texbuf_view(self, f);
    }
    NVMTLTexture *v = [NVMTLTexture new];
    { NVMTLTexture *vp_ = _parent ? _parent : self; __atomic_fetch_add(&vp_->_nviews, 1, __ATOMIC_ACQ_REL); }  v->_parent = _parent ? _parent : self; v->_usage = _usage;
    v->_q = _q; v->_fmt = f; v->_surf = _surf; v->_plane = _plane; v->_isDrawable = _isDrawable;
    v->_mips = (uint32_t)levels.length;
    v->_viewParent = self; v->_relativeLevel = (uint32_t)levels.location;
    v->_viewType = (uint32_t)self.textureType;
    v->_viewSlices = _parent ? _viewSlices : (v->_viewType == 7 ? 1 : ([self nvimg]->layers ?: 1));
    v->_baseSlice = _baseSlice; v->_baseLevel = _baseLevel + (uint32_t)levels.location;
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    extern int nvmtl_depthfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *aspect);
    uint32_t dvk = 0, dasp = 0;
    if (nvmtl_depthfmt_public(f, &dvk, &dasp) == 0) {
        if (nvmtl_vk_image_view_create_range_aspect([v nvimg], dvk, 0, dasp, v->_baseLevel, v->_mips, v->_baseSlice, v->_viewSlices, v->_viewType, &v->_ownView)) { nvlog("newTextureView: depth/stencil view FAILED (format %lu)", (unsigned long)f); return nil; }
        if (!isIdentity) nvmtl_depth_view_swizzle(v, dvk, dasp, e4);
        v->_stex = NO;
        nvlog("newTextureView: depth/stencil view format %lu aspect %u -> %p", (unsigned long)f, dasp, (__bridge void *)v);
        return v;
    }
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt_public(f, &vkf, &bpp, &a8)) return nil;
    if (vkf != [v nvimg]->fmt && bpp != [v nvimg]->bpp) {
        nvlog("newTextureView: pixel format %lu is %u B per element, its texture's is %u B - nil", (unsigned long)f, bpp, [v nvimg]->bpp); return nil; }
    v->_stex = nvmtl_vk_view_storage([v nvimg], a8 ? VK_FORMAT_A8_UNORM_KHR : vkf);
    if (!isIdentity) {
        if (nvmtl_vk_image_view_create_range_swz([v nvimg], vkf, a8, NVMTL_ASPECT_COLOUR, v->_baseLevel, v->_mips, v->_baseSlice, v->_viewSlices, v->_viewType, e4, &v->_ownView) == 0) {
            void *storage = NULL;
            if (v->_stex && !a8) {
                v->_stex = !nvmtl_vk_image_view_create_range([v nvimg], vkf, 0, v->_baseLevel, v->_mips, v->_baseSlice, v->_viewSlices, v->_viewType, &storage);
                if (v->_stex) { v->_swzView = v->_ownView; v->_ownView = storage; }
            }
            v->_swz = MTLTextureSwizzleChannelsMake((MTLTextureSwizzle)e4[0], (MTLTextureSwizzle)e4[1], (MTLTextureSwizzle)e4[2], (MTLTextureSwizzle)e4[3]);
            v->_hasSwz = YES;
            nvlog("newTextureView:swizzle: par1 view %p maps r,g,b,a <- %u,%u,%u,%u", (__bridge void *)v, e4[0], e4[1], e4[2], e4[3]);
            return v;
        }
        nvlog("newTextureView:swizzle: par1 the swizzled view could not be built (format %lu) — the view keeps the identity mapping", (unsigned long)f);
    }
    if (nvmtl_vk_image_view_create_range([v nvimg], vkf, a8, v->_baseLevel, v->_mips, v->_baseSlice, v->_viewSlices, v->_viewType, &v->_ownView)) {
        nvlog("newTextureView: view create FAILED"); return nil;
    }
    return v;
}
- (id<MTLTexture>)nvmtlViewWithFormat:(MTLPixelFormat)f levels:(NSRange)levels {
    return [self nvmtlViewWithFormat:f levels:levels effectiveSwizzle:NULL];
}
int nvmtl_vk_cmd_attachment_view_fmt(nvk_cmdbuf *c, nvk_image *img, int depth, uint32_t level, uint32_t slice, uint32_t vkfmt, int a8,
                                     void **out, uint32_t *w, uint32_t *h);
static uint32_t nvmtl_tex_attach_vkfmt(NVMTLTexture *t, int *a8) {
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    uint32_t vk = 0, bpp = 0; *a8 = 0;
    if (!t->_fmt || nvmtl_pixfmt_public(t->_fmt, &vk, &bpp, a8)) { *a8 = 0; return 0; }
    return vk;
}
// A view that names no swizzle has none: it reads the stored channels, whatever its source does (Apple silicon, tools/metal/compare/view_inherits.m).
static const uint8_t nvmtl_plain_swizzle[4] = { 2u, 3u, 4u, 5u };
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)f {
    return [self nvmtlViewWithFormat:f levels:NSMakeRange(0, [self mipmapLevelCount]) effectiveSwizzle:nvmtl_plain_swizzle];
}
- (id<MTLTexture>)nvmtlNewTextureViewWithPixelFormat:(MTLPixelFormat)f textureType:(MTLTextureType)tt
                                              levels:(NSRange)levels slices:(NSRange)slices
                                    effectiveSwizzle:(const uint8_t *)effSwz {
    NSUInteger availableSlices = self.textureType == MTLTextureTypeCube ? 6 : self.textureType == MTLTextureTypeCubeArray ? self.arrayLength * 6 : self.arrayLength;
    if (!levels.length || levels.location >= self.mipmapLevelCount || levels.length > self.mipmapLevelCount - levels.location ||
        !slices.length || slices.location >= availableSlices || slices.length > availableSlices - slices.location) return nil;
    uint8_t e4[4] = { 2u, 3u, 4u, 5u };
    if (effSwz) {
        memcpy(e4, effSwz, sizeof(e4));
    } else if (_hasSwz) {
        e4[0] = (uint8_t)_swz.red; e4[1] = (uint8_t)_swz.green; e4[2] = (uint8_t)_swz.blue; e4[3] = (uint8_t)_swz.alpha;
    }
    const BOOL isIdentity = nvmtl_swizzle_is_identity(e4) != 0;
    if (tt == MTLTextureType2D && !slices.location && slices.length <= 1 && [self nvimg]->mtl_type == 2) return [self nvmtlViewWithFormat:f levels:levels effectiveSwizzle:e4];
    if (tt == MTLTextureType2DMultisample && !slices.location && slices.length <= 1 && [self nvimg]->mtl_type == 4) return [self nvmtlViewWithFormat:f levels:levels effectiveSwizzle:e4];
    if (tt == MTLTextureTypeTextureBuffer || [self nvimg]->mtl_type == 9) {
        if (!isIdentity) {
            static int said; if (!said++) nvlog("newTextureView:swizzle: a texture buffer cannot be swizzled -> nil (said once)");
            return nil;
        }
        return tt == MTLTextureTypeTextureBuffer && [self nvimg]->mtl_type == 9 ? nvmtl_texbuf_view(self, f) : nil;
    }
    if (tt == MTLTextureType3D && [self nvimg]->mtl_type == 7 && !slices.location) slices = NSMakeRange(0, 1);
    if (!nvmtl_texture_view_type_supported([self nvimg]->mtl_type, tt, slices.length)) { nvlog("newTextureView: textureType %lu of a %u-typed texture — not carried", (unsigned long)tt, [self nvimg]->mtl_type); return nil; }
    NVMTLTexture *v = [NVMTLTexture new];
    { NVMTLTexture *vp_ = _parent ? _parent : self; __atomic_fetch_add(&vp_->_nviews, 1, __ATOMIC_ACQ_REL); }  v->_parent = _parent ? _parent : self; v->_usage = _usage;  v->_q = _q; v->_fmt = f; v->_surf = _surf; v->_plane = _plane; v->_isDrawable = _isDrawable; v->_mips = (uint32_t)levels.length;
    v->_viewParent = self; v->_relativeLevel = (uint32_t)levels.location; v->_relativeSlice = (uint32_t)slices.location;
    v->_viewType = (uint32_t)tt; v->_viewSlices = (uint32_t)slices.length;
    v->_baseSlice = _baseSlice + (uint32_t)slices.location; v->_baseLevel = _baseLevel + (uint32_t)levels.location;
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    extern int nvmtl_depthfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *aspect);
    uint32_t depthFormat = 0, depthAspect = 0;
    if (!nvmtl_depthfmt_public(f, &depthFormat, &depthAspect)) {
        if (depthFormat != [v nvimg]->fmt || nvmtl_vk_image_view_create_range_aspect([v nvimg], depthFormat, 0, depthAspect, v->_baseLevel, v->_mips, v->_baseSlice, v->_viewSlices, (uint32_t)tt, &v->_ownView)) return nil;
        if (!isIdentity) nvmtl_depth_view_swizzle(v, depthFormat, depthAspect, e4);
        v->_stex = NO;
        return v;
    }
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt_public(f, &vkf, &bpp, &a8)) return nil;
    if (vkf != [v nvimg]->fmt && bpp != [v nvimg]->bpp) {
        nvlog("newTextureView: pixel format %lu is %u B per element, its texture's is %u B - nil", (unsigned long)f, bpp, [v nvimg]->bpp); return nil; }
    uint32_t nslices = (uint32_t)slices.length;
    v->_stex = nvmtl_vk_view_storage([v nvimg], a8 ? VK_FORMAT_A8_UNORM_KHR : vkf);
    if (!isIdentity) {
        if (nvmtl_vk_image_view_create_range_swz([v nvimg], vkf, a8, NVMTL_ASPECT_COLOUR, v->_baseLevel, v->_mips, v->_baseSlice, nslices, (uint32_t)tt, e4, &v->_ownView) == 0) {
            void *storage = NULL;
            if (v->_stex && !a8) {
                v->_stex = !nvmtl_vk_image_view_create_range([v nvimg], vkf, 0, v->_baseLevel, v->_mips, v->_baseSlice, nslices, (uint32_t)tt, &storage);
                if (v->_stex) { v->_swzView = v->_ownView; v->_ownView = storage; }
            }
            v->_swz = MTLTextureSwizzleChannelsMake((MTLTextureSwizzle)e4[0], (MTLTextureSwizzle)e4[1], (MTLTextureSwizzle)e4[2], (MTLTextureSwizzle)e4[3]);
            v->_hasSwz = YES;
            nvlog("newTextureView:swizzle: par1 view %p maps r,g,b,a <- %u,%u,%u,%u", (__bridge void *)v, e4[0], e4[1], e4[2], e4[3]);
            return v;
        }
        nvlog("newTextureView:swizzle: par1 the swizzled view could not be built (format %lu) — the view keeps the identity mapping", (unsigned long)f);
    }
    if (nvmtl_vk_image_view_create_range([v nvimg], vkf, a8, v->_baseLevel, v->_mips, v->_baseSlice, nslices, (uint32_t)tt, &v->_ownView)) { nvlog("newTextureView: typed view FAILED"); return nil; }
    return v;
}
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)f textureType:(MTLTextureType)tt
                                         levels:(NSRange)levels slices:(NSRange)slices {
    return [self nvmtlNewTextureViewWithPixelFormat:f textureType:tt levels:levels slices:slices effectiveSwizzle:nvmtl_plain_swizzle];
}
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)f textureType:(MTLTextureType)tt
                                         levels:(NSRange)levels slices:(NSRange)slices
                                        swizzle:(MTLTextureSwizzleChannels)sw {
    // The swizzle of the view takes the place of the one of its source (Apple silicon: 250 of 250 pairs in tools/metal/compare/view_of_view.m).
    const uint8_t s4[4] = { (uint8_t)sw.red, (uint8_t)sw.green, (uint8_t)sw.blue, (uint8_t)sw.alpha };
    return [self nvmtlNewTextureViewWithPixelFormat:f textureType:tt levels:levels slices:slices effectiveSwizzle:s4];
}
- (id<MTLTexture>)newTextureViewWithDescriptor:(id)desc {
    if (!desc) return nil;
    MTLPixelFormat pf = [desc respondsToSelector:@selector(pixelFormat)]
                      ? ((MTLPixelFormat (*)(id, SEL))objc_msgSend)(desc, @selector(pixelFormat))
                      : self.pixelFormat;
    if (pf == MTLPixelFormatInvalid) pf = self.pixelFormat;
    MTLTextureType tt = [desc respondsToSelector:@selector(textureType)]
                      ? ((MTLTextureType (*)(id, SEL))objc_msgSend)(desc, @selector(textureType))
                      : self.textureType;
    NSRange levels = NSMakeRange(0, self.mipmapLevelCount);
    SEL selLevelRange = sel_registerName("levelRange");
    SEL selLevels = sel_registerName("levels");
    if ([desc respondsToSelector:selLevelRange]) levels = ((NSRange (*)(id, SEL))objc_msgSend)(desc, selLevelRange);
    else if ([desc respondsToSelector:selLevels]) levels = ((NSRange (*)(id, SEL))objc_msgSend)(desc, selLevels);
    if (!levels.length) levels = NSMakeRange(0, self.mipmapLevelCount);
    NSUInteger availSlices = self.textureType == MTLTextureTypeCube ? 6
                           : self.textureType == MTLTextureTypeCubeArray ? self.arrayLength * 6 : self.arrayLength;
    NSRange slices = NSMakeRange(0, availSlices);
    SEL selSliceRange = sel_registerName("sliceRange");
    SEL selSlices = sel_registerName("slices");
    if ([desc respondsToSelector:selSliceRange]) slices = ((NSRange (*)(id, SEL))objc_msgSend)(desc, selSliceRange);
    else if ([desc respondsToSelector:selSlices]) slices = ((NSRange (*)(id, SEL))objc_msgSend)(desc, selSlices);
    if (!slices.length) slices = NSMakeRange(0, availSlices);
    MTLTextureSwizzleChannels sw = MTLTextureSwizzleChannelsDefault;
    if ([desc respondsToSelector:@selector(swizzle)]) {
        sw = ((MTLTextureSwizzleChannels (*)(id, SEL))objc_msgSend)(desc, @selector(swizzle));
    }
    return [self newTextureViewWithPixelFormat:pf textureType:tt levels:levels slices:slices swizzle:sw];
}
- (MTLTextureSparseTier)sparseTextureTier { return (MTLTextureSparseTier)0; }
- (NSUInteger)firstMipmapInTail { return 0; }
- (NSUInteger)tailSizeInBytes { return 0; }
@end

NSArray<NSDictionary *> *nvmtl_argbuf_fields(NVMTLFunction *function, NSUInteger ownerBufferIndex);
NSArray<NSDictionary *> *nvmtl_air_argbuf_layout(NVMTLFunction *fn, NSUInteger bufferIndex, NSUInteger *size, NSUInteger *align);
NSArray<NSDictionary *> *nvmtl_air_argbuf_struct(NSDictionary *nodes, NSString *line, NSUInteger bufferIndex, NSUInteger *size, NSUInteger *align);
BOOL nvmtl_needs_visible_link(NSString *air, NSString *why);
void nvmtl_fc_expect_link(int on);
NSData *nvmtl_translate_with_fc(NSString *air, NSString *stage, const uint32_t *idx, const uint32_t *sizes,
                                const uint8_t *const *payloads, size_t n, NSString **err);
NSData *nvmtl_translate_with_fc_cached(NSString *air, NSString *stage, NSString *name, NSDictionary *constants,
                                       const uint32_t *idx, const uint32_t *sizes,
                                       const uint8_t *const *payloads, size_t n, NSString **err);

#pragma mark - library / function
id gNVMTLMainDevice = nil;

extern NSData *nvmtl_translate_samplers(NVMTLFunction *, NSDictionary *, uint32_t, NSString **);
extern NSData *nvmtl_translate_variant(NVMTLFunction *, NSDictionary *, NSDictionary *, NSString **);
// <wtl>
// facts about a module's text that newFunctionWithName asks for on every call; kept on the text (NVMTLLibraryLoad.m)
uint32_t nvmtl_air_text_flags(NSString *ll);
static inline uint8_t nvmtl_lib_mtlb_type_tag(NSDictionary *airs, NSString *name) {
    if (!airs || !name.length) return 0u;
    SEL sel = @selector(mtlbTypeTagForKey:);
    return [airs respondsToSelector:sel] ? ((uint8_t (*)(id, SEL, id))objc_msgSend)(airs, sel, name) : 0u;
}
BOOL nvmtl_air_analysis_cacheable(NSString *ll);
static char gNVMTLEntrySpvAssoc;
// </wtl>
@interface NVMTLCIBinding : NSObject { @public NSString *_name; NVMTLType *_t; } @end
@implementation NVMTLCIBinding
- (NSString *)name { return _name ?: @""; }
- (NSUInteger)type { return 18; }
- (MTLBindingAccess)access { return MTLBindingAccessReadOnly; }
- (NSUInteger)index { return 0; }
- (BOOL)isUsed { return YES; }
- (BOOL)isActive { return YES; }
- (BOOL)isArgument { return NO; }
- (NSUInteger)arrayLength { return 1; }
- (id)dataTypeDescription { return _t; }
- (MTLDataType)dataType { return _t ? _t->_dataType : MTLDataTypeNone; }
- (NSString *)description { return [NSString stringWithFormat:@"<CI binding %@ dataType %lu>", _name, (unsigned long)self.dataType]; }
@end
@interface NVMTLCIStructType : NVMTLStructType { @public NSString *_typeName; } @end
@implementation NVMTLCIStructType
- (NSString *)typeName { return _typeName ?: @""; }
@end
static NSString *nvmtl_ci_trim(NSString *t) { return [t stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"!\" "]]; }
#include "nvmtl_ci_stitch_args.h"
@interface NVMTLCIStitchBinding : NVMTLCIBinding { @public NSUInteger _bt; } @end
@implementation NVMTLCIStitchBinding
- (NSUInteger)type { return _bt; }
- (BOOL)isUsed { return NO; }
- (BOOL)isActive { return NO; }
@end
static MTLDataType nvmtl_datatype_for_air_name(NSString *t);
static char nvmtl_ci_key;
static NSString *nvmtl_ci_body(NSDictionary *nodes, NSString *ref) { return [ref isKindOfClass:[NSString class]] ? nodes[ref] : nil; }
static NSArray *nvmtl_ci_refs(NSString *body) {
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *p in [body componentsSeparatedByString:@","]) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([t hasPrefix:@"!"] && ![t hasPrefix:@"!\""]) [out addObject:t];
    }
    return out;
}
static NSDictionary *nvmtl_ci_entry(NVMTLFunction *fn)
{
    if (!fn || ![fn->_stage isEqualToString:@"visible"]) return nil;
    @synchronized (fn) {
        id have = objc_getAssociatedObject(fn, &nvmtl_ci_key);
        if (have) return have == [NSNull null] ? nil : have;
        NSDictionary *found = nil;
        NSString *ll = nvmtl_fn_air(fn), *fname = fn->_fname;
        if (ll.length && fname.length && [ll rangeOfString:@"\n!air.ci = "].location != NSNotFound) {
            NSMutableDictionary *nodes = [NSMutableDictionary new]; NSString *list = nil;
            for (NSString *line in [ll componentsSeparatedByString:@"\n"]) {
                if (![line hasPrefix:@"!"]) continue;
                NSRange eq = [line rangeOfString:@" = !{"]; if (eq.location == NSNotFound || ![line hasSuffix:@"}"]) continue;
                NSString *body = [line substringWithRange:NSMakeRange(NSMaxRange(eq), line.length - NSMaxRange(eq) - 1)];
                NSString *key = [line substringToIndex:eq.location];
                if ([key isEqualToString:@"!air.ci"]) list = body; else nodes[key] = body;
            }
            NSString *head = [NSString stringWithFormat:@"ptr @%@,", fname];
            for (NSString *ref in nvmtl_ci_refs(list ?: @"")) {
                NSString *entry = nodes[ref]; if (![entry hasPrefix:head]) continue;
                NSArray *parts = nvmtl_ci_refs([entry substringFromIndex:head.length]);
                if (parts.count < 2) break;
                NSString *retBody = nvmtl_ci_body(nodes, parts[0]);
                if (retBody && !nvmtl_ci_quoted(retBody, @"air.arg_type_name")) retBody = nvmtl_ci_body(nodes, nvmtl_ci_refs(retBody).firstObject);
                NVMTLType *ret = [NVMTLType new];
                NSString *rtn = retBody ? nvmtl_ci_quoted(retBody, @"air.arg_type_name") : nil;
                ret->_dataType = rtn ? nvmtl_datatype_for_air_name(rtn) : MTLDataTypeFloat4;
                NSMutableArray *args = [NSMutableArray new]; NSMutableString *say = [NSMutableString new];
                for (NSString *aref in nvmtl_ci_refs(nvmtl_ci_body(nodes, parts[1]) ?: @"")) {
                    NSString *ab = nodes[aref]; if (!ab) continue;
                    NSString *tn = nvmtl_ci_quoted(ab, @"air.arg_type_name") ?: @"";
                    BOOL builtin = [ab rangeOfString:@"!\"air.ci_builtin\""].location != NSNotFound;
                    NVMTLCIBinding *b = [NVMTLCIBinding new]; b->_t = [NVMTLType new];
                    b->_name = nvmtl_ci_quoted(ab, @"air.arg_name") ?: [NSString stringWithFormat:@"arg%lu", (unsigned long)args.count];
                    MTLDataType dt = nvmtl_datatype_for_air_name(tn);
                    if (!builtin && dt != MTLDataTypeTexture && dt != MTLDataTypeSampler) dt = MTLDataTypePointer;
                    b->_t->_dataType = dt;
                    [args addObject:b]; [say appendFormat:@" %@:%@=%lu", b->_name, tn, (unsigned long)dt];
                }
                found = @{ @"args": args, @"ret": ret };
                nvlog("CI REFL %s: functionType 4, returns %lu, %lu argument(s)%s", fname.UTF8String, (unsigned long)ret->_dataType, (unsigned long)args.count, say.UTF8String);
                break;
            }
        }
        objc_setAssociatedObject(fn, &nvmtl_ci_key, found ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return found;
    }
}
static char nvmtl_ci_stitch_key;
static NSDictionary *nvmtl_ci_stitch_entry(NVMTLFunction *fn)
{
    if (!fn || ![fn->_stage isEqualToString:@"visible"]) return nil;
    @synchronized (fn) {
        id have = objc_getAssociatedObject(fn, &nvmtl_ci_stitch_key);
        if (have) return have == [NSNull null] ? nil : have;
        NSDictionary *found = nil;
        NSString *ll = nvmtl_fn_air(fn), *fname = fn->_fname;
        if (ll.length && fname.length && [ll rangeOfString:@"\n!air.visible = "].location != NSNotFound
            && [ll rangeOfString:@"!\"air.stitching_info\""].location != NSNotFound) {
            NSMutableDictionary *nodes = [NSMutableDictionary new]; NSString *list = nil;
            for (NSString *line in [ll componentsSeparatedByString:@"\n"]) {
                if (![line hasPrefix:@"!"]) continue;
                NSRange eq = [line rangeOfString:@" = !{"]; if (eq.location == NSNotFound || ![line hasSuffix:@"}"]) continue;
                NSString *body = [line substringWithRange:NSMakeRange(NSMaxRange(eq), line.length - NSMaxRange(eq) - 1)];
                NSString *key = [line substringToIndex:eq.location];
                if ([key isEqualToString:@"!air.visible"]) list = body; else nodes[key] = body;
            }
            NSString *head = [NSString stringWithFormat:@"ptr @%@,", fname];
            for (NSString *ref in nvmtl_ci_refs(list ?: @"")) {
                NSString *entry = nodes[ref]; if (![entry hasPrefix:head]) continue;
                NSArray *parts = nvmtl_ci_refs([entry substringFromIndex:head.length]);
                if (parts.count < 3) break;
                NSString *outs = nvmtl_ci_body(nodes, parts[0]), *ins = nvmtl_ci_body(nodes, parts[1]), *si = nvmtl_ci_body(nodes, parts[2]);
                if (![si hasPrefix:@"!\"air.stitching_info\""]) break;
                NSString *ob = nvmtl_ci_body(nodes, nvmtl_ci_refs(outs ?: @"").firstObject);
                NVMTLType *ret = [NVMTLType new];
                NSString *rtn = ob ? nvmtl_ci_quoted(ob, @"air.arg_type_name") : nil;
                ret->_dataType = rtn ? nvmtl_datatype_for_air_name(rtn) : MTLDataTypeFloat4;
                NSArray *inRefs = nvmtl_ci_refs(ins ?: @""), *siRefs = nvmtl_ci_refs(si);
                NSMutableArray *args = [NSMutableArray new]; NSMutableString *say = [NSMutableString new];
                for (NSUInteger k = 1; k < siRefs.count; k++) {
                    NSString *sa = nvmtl_ci_body(nodes, siRefs[k]);
                    if (![sa hasPrefix:@"!\"air.stitching_argument\""]) continue;
                    NSArray *sp = [sa componentsSeparatedByString:@", "];
                    NSString *nm = sp.count >= 3 ? [sp[2] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"!\" "]] : nil;
                    NSString *st = nvmtl_ci_body(nodes, sp.count >= 2 ? [sp[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] : nil);
                    NSString *tt = nvmtl_ci_body(nodes, nvmtl_ci_refs(st ?: @"").firstObject);
                    NVMTLCIStitchBinding *b = [NVMTLCIStitchBinding new]; b->_t = [NVMTLType new];
                    b->_name = nm.length ? nm : [NSString stringWithFormat:@"arg%lu", (unsigned long)args.count];
                    if ([tt hasPrefix:@"!\"air.struct_type\""]) {
                        b->_bt = 29;
                        NVMTLCIStructType *T = [NVMTLCIStructType new]; T->_dataType = MTLDataTypeStruct;
                        NSArray *tp = [tt componentsSeparatedByString:@", "];
                        T->_typeName = tp.count >= 5 ? nvmtl_ci_trim(tp[4]) : @"";
                        NSString *fl = tp.count >= 6 ? nvmtl_ci_body(nodes, nvmtl_ci_wtrim(tp[5])) : nil;
                        NSMutableArray *ms = [NSMutableArray array];
                        for (NSString *fr in nvmtl_ci_refs(fl ?: @"")) {
                            NSString *fb = nvmtl_ci_body(nodes, fr); if (![fb hasPrefix:@"!\"air.record_field\""]) continue;
                            NSArray *fp = [fb componentsSeparatedByString:@", "];
                            NVMTLStructMember *m = [NVMTLStructMember new];
                            m->_offset = fp.count > 1 ? (NSUInteger)[[fp[1] stringByReplacingOccurrencesOfString:@"i32 " withString:@""] integerValue] : 0;
                            m->_name = fp.count > 4 ? nvmtl_ci_trim(fp[4]) : @"";
                            m->_dataType = nvmtl_ci_air_dtype(nodes, fp.count > 3 ? nvmtl_ci_wtrim(fp[3]) : nil);
                            m->_argIndex = ms.count; [ms addObject:m];
                        }
                        T->_members = ms; b->_t = T;
                    }
                    else {
                        NSString *tn = nvmtl_ci_stitch_arg_type_name(nodes, inRefs, nm);
                        b->_bt = 18; b->_t->_dataType = tn ? nvmtl_datatype_for_air_name(tn) :
                            nvmtl_ci_air_dtype(nodes, nvmtl_ci_refs(st ?: @"").firstObject);
                    }
                    [args addObject:b]; [say appendFormat:@" %@:%lu/%lu", b->_name, (unsigned long)b->_bt, (unsigned long)b->_t->_dataType];
                }
                found = @{ @"args": args, @"ret": ret };
                nvlog("CI STITCH REFL %s: functionType 5, returns %lu, %lu argument(s)%s", fname.UTF8String, (unsigned long)ret->_dataType, (unsigned long)args.count, say.UTF8String);
                break;
            }
        }
        objc_setAssociatedObject(fn, &nvmtl_ci_stitch_key, found ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return found;
    }
}
static NSArray<NSDictionary *> *nvmtl_air_fc_rows(NSString *air, NSUInteger *rows) {
    return nvmtl_air_fc_rows_ex(air, nvmtl_air_analysis_cacheable(air), rows);
}
static NVMTLArgumentEncoder *nvmtl_argenc_new(NSArray *fields, NSUInteger size, NSUInteger align) {
    NVMTLArgumentEncoder *e = [NVMTLArgumentEncoder new];
    e->_fields = fields; e->_fieldByIndex = nvmtl_index_argument_fields(fields);
    e->_airSize = size; e->_airAlign = align;
    nvmtl_argenc_prebuild(e);
    return e;
}
@implementation NVMTLFunction
- (NSDictionary<NSString *, MTLFunctionConstant *> *)functionConstantsDictionary {
    static char key;
    NSDictionary *cached = objc_getAssociatedObject(self, &key);
    if (cached) return cached;
    NSMutableDictionary *d = [NSMutableDictionary new];
    Class ci = NSClassFromString(@"MTLFunctionConstantInternal");
    NSString *ll = nvmtl_fn_air(self);
    if (!ll.length) {
        static int said; if (!said++) nvlog("functionConstantsDictionary: \"%s\" has no retained AIR - answering EMPTY (said once)", _fname.UTF8String ?: "?");
    } else if (!ci || ![ci instancesRespondToSelector:@selector(initWithName:type:index:required:)]) {
        static int said; if (!said++) nvlog("functionConstantsDictionary: this Metal has no MTLFunctionConstantInternal initWithName:type:index:required: - answering EMPTY (said once)");
    } else {
        NSUInteger rows = 0;
        NSArray<NSDictionary *> *ms = nvmtl_air_fc_rows(ll, &rows);
        if (rows != ms.count) { static int said; if (!said++) nvlog("functionConstantsDictionary: \"%s\" has %lu MTL_FC_INIT rows, %lu in the measured shape - the AIR row moved; the rest are NOT answered (said once)", _fname.UTF8String ?: "?", (unsigned long)rows, (unsigned long)ms.count); }
        for (NSDictionary *r in ms) {
            NSString *ty = r[@"type"], *nm = r[@"name"];
            NSUInteger ix = [r[@"index"] unsignedIntegerValue];
            BOOL req = [r[@"required"] boolValue];
            MTLDataType dt = nvmtl_air_fc_type(ty);
            if (dt == MTLDataTypeNone) { static int said; if (!said++) nvlog("functionConstantsDictionary: AIR type \"%s\" (constant %s) has no MTLDataType mapping - answered as None (said once)", ty.UTF8String, nm.UTF8String); }
            id c = [(id<NVMTLFunctionConstantInit>)[ci alloc] initWithName:nm type:(NSUInteger)dt index:ix required:req];
            if (c) d[nm] = c;
        }
    }
    NSDictionary *out = [d copy];
    objc_setAssociatedObject(self, &key, out, OBJC_ASSOCIATION_RETAIN);
    return out;
}
- (MTLFunctionOptions)options { return _options; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (const void *)bitCodeHash {
    if (!_codeHashed) {
        NSMutableData *d = [NSMutableData data];
        [d appendData:[(_fname ?: @"") dataUsingEncoding:NSUTF8StringEncoding]];
        if (_airBitcode.length && !_isLinked && !_hashSpirv) {
            [d appendData:_airBitcode];
        } else {
            NSString *ll = _air.length ? _air : (!_hashSpirv ? nvmtl_fn_air(self) : nil);
            if (ll.length)          [d appendData:[ll dataUsingEncoding:NSUTF8StringEncoding]];
            else if (_spirv.length) [d appendData:_spirv];
        }
        if (_fc.count)           [d appendData:[[_fc description] dataUsingEncoding:NSUTF8StringEncoding]];
        CC_SHA256(d.bytes, (CC_LONG)d.length, _codeHash);
        _codeHashed = YES;
    }
    return _codeHash;
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)index {
    // The AIR layout names every member (constants and nested structs too) with Metal's [[id]] and offset; the
    // translator's fields add any resource the AIR walk did not reach.
    NSUInteger airSize = 0, airAlign = 0;
    NSMutableArray *fields = [nvmtl_air_argbuf_layout(self, index, &airSize, &airAlign) mutableCopy];
    NSMutableSet *ids = [NSMutableSet set]; for (NSDictionary *f in fields) [ids addObject:f[@"argument_index"]];
    for (NSDictionary *f in nvmtl_argbuf_fields(self, index)) if (![ids containsObject:@([f[@"argument_index"] unsignedLongValue])]) [fields addObject:f];
    if (!fields.count && !airSize) { nvlog("newArgumentEncoderWithBufferIndex:%lu — %s declares no argument buffer there", (unsigned long)index, _fname.UTF8String); return nil; }
    return nvmtl_argenc_new(fields, airSize, airAlign);
}
- (NSArray<MTLVertexAttribute *> *)vertexAttributes { return (NSArray<MTLVertexAttribute *> *)nvmtl_vertex_attributes_for(self); }
- (NSArray<MTLAttribute *> *)stageInputAttributes { return (NSArray<MTLAttribute *> *)nvmtl_vertex_attributes_for(self); }
// The SPIR-V is made with the pipeline; before that the answer is in the function's reflection.
- (NSDictionary *)nvmtlTessellation {
    if (![_stage isEqualToString:@"vertex"]) return nil;
    NSDictionary *t = nvmtl_function_reflection(self)[@"tessellation"];
    return [t isKindOfClass:[NSDictionary class]] ? t : nil;
}
- (MTLPatchType)patchType {
    NSString *domain = [self nvmtlTessellation][@"domain"];
    if ([domain isKindOfClass:[NSString class]]) return [domain isEqualToString:@"Triangle"] ? MTLPatchTypeTriangle : MTLPatchTypeQuad;
    uint32_t pt = 0, n = 0; return nvmtl_spirv_tess_info(_spirv.bytes, _spirv.length, &pt, &n) ? (MTLPatchType)pt : MTLPatchTypeNone;
}
- (NSInteger)patchControlPointCount {
    NSDictionary *tr = [self nvmtlTessellation];
    uint32_t pt = 0, n = 0; if (!nvmtl_spirv_tess_info(_spirv.bytes, _spirv.length, &pt, &n) && !tr) return -1;
    NSNumber *k = [tr[@"control_point_count"] isKindOfClass:[NSNumber class]] ? tr[@"control_point_count"] : nil;
    return k.integerValue > 0 ? k.integerValue : (NSInteger)n;
}
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)index reflection:(MTLAutoreleasedArgument *)reflection {
    if (reflection) *reflection = (MTLArgument *)nvmtl_argument_for_buffer(self, index);
    id<MTLArgumentEncoder> e = [self newArgumentEncoderWithBufferIndex:index];
    nvlog("newArgumentEncoderWithBufferIndex:%lu reflection: -> %p (%s)", (unsigned long)index, (__bridge void *)e, _fname.UTF8String);
    return e;
}
- (NSString *)name { return _specName.length ? _specName : _fname; }
- (MTLFunctionType)functionType {
    if ([_stage isEqualToString:@"visible"]) {
        if (_mtlbTypeTag == 7) return MTLFunctionTypeIntersection;
        if (_mtlbTypeTag == 6) return (MTLFunctionType)4;
        if (_mtlbTypeTag == 5 || _mtlbTypeTag == 4) return MTLFunctionTypeVisible;
        NSString *ll = nvmtl_fn_air(self);
        if (ll.length && [ll rangeOfString:@"!air.intersection = "].location != NSNotFound) {
            __block BOOL isect = NO; NSString *key = [NSString stringWithFormat:@"ptr @%@,", _fname];
            [ll enumerateLinesUsingBlock:^(NSString *l, BOOL *stop) {
                if ([l hasPrefix:@"!"] && [l rangeOfString:key].location != NSNotFound &&
                    ([l rangeOfString:@"!\"air.bounding_box\""].location != NSNotFound || [l rangeOfString:@"!\"air.triangle\""].location != NSNotFound)) { isect = YES; *stop = YES; } }];
            if (isect) return MTLFunctionTypeIntersection;
        }
        return nvmtl_ci_entry(self) ? (MTLFunctionType)4 : MTLFunctionTypeVisible;
    }
    if ([_stage isEqualToString:@"kernel"] || [_stage isEqualToString:@"compute"]) return MTLFunctionTypeKernel;
    if ([_stage isEqualToString:@"fragment"]) return MTLFunctionTypeFragment;
    if ([_stage isEqualToString:@"mesh"]) return MTLFunctionTypeMesh;
    if ([_stage isEqualToString:@"object"]) return MTLFunctionTypeObject;
    return MTLFunctionTypeVertex;
}
- (NSArray *)arguments { return (nvmtl_ci_entry(self) ?: nvmtl_ci_stitch_entry(self))[@"args"]; }
- (id)returnType { return (nvmtl_ci_entry(self) ?: nvmtl_ci_stitch_entry(self))[@"ret"]; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
@end
static MTLDataType nvmtl_datatype_for_air_name(NSString *t);
@implementation NVMTLType
- (MTLDataType)dataType { return _dataType; }
@end
@implementation NVMTLVertexAttribute
- (NSString *)name { return _name ?: @""; }
- (NSUInteger)attributeIndex { return _index; }
- (MTLDataType)attributeType { return _dataType; }
- (BOOL)isActive { return YES; }
- (BOOL)isPatchData { return _patch; }
- (BOOL)isPatchControlPointData { return _controlPoint; }
@end
static NSArray *nvmtl_vertex_attributes_for(NVMTLFunction *fn) {
    NSDictionary *refl = nvmtl_function_reflection(fn);
    NSMutableArray *out = [NSMutableArray new];
    for (NSDictionary *a in refl[@"vertex_attributes"]) {
        if (![a isKindOfClass:[NSDictionary class]]) continue;
        NVMTLVertexAttribute *v = [NVMTLVertexAttribute new];
        v->_index = [a[@"location"] unsignedLongValue];
        v->_name = [a[@"name"] isKindOfClass:[NSString class]] ? a[@"name"] : [NSString stringWithFormat:@"attribute%lu", (unsigned long)v->_index];
        v->_dataType = [a[@"type_name"] isKindOfClass:[NSString class]] ? nvmtl_datatype_for_air_name(a[@"type_name"]) : MTLDataTypeFloat4;
        [out addObject:v];
    }
    NSDictionary *tess = [refl[@"tessellation"] isKindOfClass:[NSDictionary class]] ? refl[@"tessellation"] : nil;
    for (NSString *kind in @[@"control_point_attributes", @"patch_attributes"])
        for (NSDictionary *a in tess[kind]) {
            if (![a isKindOfClass:[NSDictionary class]]) continue;
            NVMTLVertexAttribute *v = [NVMTLVertexAttribute new];
            v->_index = [a[@"location"] unsignedLongValue];
            v->_name = [a[@"name"] isKindOfClass:[NSString class]] ? a[@"name"] : [NSString stringWithFormat:@"attribute%lu", (unsigned long)v->_index];
            v->_dataType = [a[@"type_name"] isKindOfClass:[NSString class]] ? nvmtl_datatype_for_air_name(a[@"type_name"]) : MTLDataTypeFloat4;
            v->_controlPoint = [kind hasPrefix:@"control"]; v->_patch = !v->_controlPoint;
            [out addObject:v];
        }
    return out;
}
@implementation NVMTLTextureReferenceType
- (MTLDataType)dataType { return _dataType; }
- (MTLDataType)textureDataType { return _texDataType; }
- (MTLTextureType)textureType { return _texType; }
- (MTLBindingAccess)access { return _access; }
- (BOOL)isDepthTexture { return _depth; }
@end
@implementation NVMTLStructType
- (MTLDataType)dataType { return _dataType; }
- (NSArray *)members { return _members ?: @[]; }
- (id)memberByName:(NSString *)n { for (NVMTLStructMember *m in _members) if ([m->_name isEqualToString:n]) return m; return nil; }
@end
@implementation NVMTLPointerType
- (MTLDataType)dataType { return _dataType; }
- (MTLDataType)elementType { return _elem; }
- (MTLBindingAccess)access { return _access; }
- (NSUInteger)alignment { return _align ?: 16; }
- (NSUInteger)dataSize { return _size; }
- (BOOL)elementIsArgumentBuffer { return _isArgBuf; }
- (BOOL)elementIsIndirectArgumentBuffer { return _isArgBuf; }
- (id)elementStructType { return _elemStruct; }
- (id)elementArrayType { return nil; }
@end
@implementation NVMTLArrayType
- (MTLDataType)dataType { return _dataType; }
- (NSUInteger)arrayLength { return _length; }
- (NSUInteger)stride { return _stride; }
- (NSUInteger)argumentIndexStride { return _argStride; }
- (MTLDataType)elementType { return _elem; }
- (id)elementStructType { return _elemStruct; }
- (id)elementArrayType { return _elemArray; }
- (id)elementTextureReferenceType { return _texRef; }
- (id)elementPointerType { return _ptr; }
@end
@implementation NVMTLStructMember
- (NSString *)name { return _name ?: @""; }
- (NSUInteger)offset { return _offset; }
- (MTLDataType)dataType { return _dataType; }
- (NSUInteger)argumentIndex { return _argIndex; }
- (id)structType { return _struct; }
- (id)arrayType { return _array; }
- (id)textureReferenceType { return _texRef; }
- (id)pointerType { return _ptr; }
- (NSString *)description { return [NSString stringWithFormat:@"<member %@ id %lu off %lu type %lu>", _name, (unsigned long)_argIndex, (unsigned long)_offset, (unsigned long)_dataType]; }
@end
@implementation NVMTLArgument
- (NSString *)name { return _name ?: @""; }
- (MTLArgumentType)type { return _type; }
- (MTLBindingAccess)access { return _access; }
- (NSUInteger)index { return _index; }
- (BOOL)isActive { return _active; }
- (BOOL)isUsed { return _active; }
- (BOOL)isArgument { return YES; }
- (NSUInteger)arrayLength { return _arrayLength ?: 1; }
- (NSUInteger)bufferAlignment { return _bufAlign ?: 16; }
- (NSUInteger)bufferDataSize { return _bufSize; }
- (MTLDataType)bufferDataType { return _bufDataType; }
- (id)bufferStructType { return _bufStruct; }
- (id)bufferPointerType { return _bufPtr; }
- (MTLTextureType)textureType { return _texType; }
- (MTLDataType)textureDataType { return _texDataType; }
- (BOOL)isDepthTexture { return _depth; }
- (NSUInteger)threadgroupMemoryAlignment { return 16; }
- (NSUInteger)threadgroupMemoryDataSize { return 0; }
- (NSString *)description { return [NSString stringWithFormat:@"<arg %@ type %lu index %lu size %lu members %lu>", _name, (unsigned long)_type, (unsigned long)_index, (unsigned long)_bufSize, (unsigned long)[_bufStruct members].count]; }
@end
@interface NVMTLBufferArgument : NVMTLArgument <MTLBufferBinding> @end
@implementation NVMTLBufferArgument @end
@interface NVMTLTextureArgument : NVMTLArgument <MTLTextureBinding> @end
@implementation NVMTLTextureArgument @end
@interface NVMTLObjectArgument : NVMTLArgument <MTLBinding> @end   // a function table or an acceleration structure
@implementation NVMTLObjectArgument @end
@interface NVMTLThreadgroupArgument : NVMTLArgument <MTLThreadgroupBinding> @end
@implementation NVMTLThreadgroupArgument
- (NSUInteger)threadgroupMemoryAlignment { return _bufAlign; }
- (NSUInteger)threadgroupMemoryDataSize { return _bufSize; }
@end
@interface NVMTLStageInArgument : NVMTLBufferArgument @end
@implementation NVMTLStageInArgument
- (BOOL)isArgument { return NO; }
@end
@implementation NVMTLRenderPipelineReflection
- (NSArray *)vertexArguments { return _v ?: @[]; }
- (NSArray *)fragmentArguments { return _f ?: @[]; }
- (NSArray *)tileArguments { return @[]; }
- (NSArray *)vertexBindings { return _v ?: @[]; }
- (NSArray *)fragmentBindings { return _f ?: @[]; }
- (NSArray *)tileBindings { return @[]; }
- (NSArray *)objectBindings { return _o ?: @[]; }
- (NSArray *)meshBindings { return _m ?: @[]; }
@end
@implementation NVMTLComputePipelineReflection
- (NSArray *)arguments { return _a ?: @[]; }
- (NSArray *)bindings { return _a ?: @[]; }
@end

static MTLDataType nvmtl_datatype_for_air_name(NSString *t) {
    if (!t.length) return MTLDataTypeNone;
    if ([t hasPrefix:@"texture"] || [t hasPrefix:@"depth"]) return MTLDataTypeTexture;
    if ([t isEqualToString:@"sampler"]) return MTLDataTypeSampler;
    static NSDictionary *tab; static dispatch_once_t once;
    dispatch_once(&once, ^{ tab = @{
        @"float": @(MTLDataTypeFloat), @"float2": @(MTLDataTypeFloat2), @"float3": @(MTLDataTypeFloat3), @"float4": @(MTLDataTypeFloat4),
        @"float2x2": @(MTLDataTypeFloat2x2), @"float3x3": @(MTLDataTypeFloat3x3), @"float4x4": @(MTLDataTypeFloat4x4), @"float3x4": @(MTLDataTypeFloat3x4), @"float4x3": @(MTLDataTypeFloat4x3),
        @"half": @(MTLDataTypeHalf), @"half2": @(MTLDataTypeHalf2), @"half3": @(MTLDataTypeHalf3), @"half4": @(MTLDataTypeHalf4),
        @"int": @(MTLDataTypeInt), @"int2": @(MTLDataTypeInt2), @"int3": @(MTLDataTypeInt3), @"int4": @(MTLDataTypeInt4),
        @"uint": @(MTLDataTypeUInt), @"uint2": @(MTLDataTypeUInt2), @"uint3": @(MTLDataTypeUInt3), @"uint4": @(MTLDataTypeUInt4),
        @"short": @(MTLDataTypeShort), @"ushort": @(MTLDataTypeUShort), @"char": @(MTLDataTypeChar), @"uchar": @(MTLDataTypeUChar), @"bool": @(MTLDataTypeBool),
        @"long": @(MTLDataTypeLong), @"ulong": @(MTLDataTypeULong) }; });
    NSNumber *n = tab[t];
    if (n) return (MTLDataType)n.integerValue;
    if ([t hasSuffix:@"*"] || [t hasPrefix:@"device "] || [t hasPrefix:@"constant "]) return MTLDataTypePointer;
    return MTLDataTypeStruct;
}
static MTLBindingAccess nvmtl_access_for(id a) {
    NSString *s = [a isKindOfClass:[NSString class]] ? a : nil;
    if ([s isEqualToString:@"ReadWrite"] || [s isEqualToString:@"Storage"]) return MTLBindingAccessReadWrite;
    if ([s isEqualToString:@"WriteOnly"]) return MTLBindingAccessWriteOnly;
    return MTLBindingAccessReadOnly;
}
static MTLTextureType nvmtl_textype_for_shape(id shape) {
    NSString *s = [shape isKindOfClass:[NSString class]] ? shape : [shape description];
    if (!s.length) return MTLTextureType2D;
    if ([s rangeOfString:@"CubeArray"].location != NSNotFound) return MTLTextureTypeCubeArray;
    if ([s rangeOfString:@"Cube"].location != NSNotFound) return MTLTextureTypeCube;
    if ([s rangeOfString:@"3D"].location != NSNotFound || [s rangeOfString:@"3d"].location != NSNotFound || [s rangeOfString:@"Three"].location != NSNotFound) return MTLTextureType3D;
    if ([s rangeOfString:@"1D"].location != NSNotFound || [s rangeOfString:@"1d"].location != NSNotFound || [s rangeOfString:@"One"].location != NSNotFound)
        return [s rangeOfString:@"Array"].location != NSNotFound ? MTLTextureType1DArray : MTLTextureType1D;
    if ([s rangeOfString:@"Multisample"].location != NSNotFound || [s rangeOfString:@"MS"].location != NSNotFound) return MTLTextureType2DMultisample;
    return [s rangeOfString:@"Array"].location != NSNotFound ? MTLTextureType2DArray : MTLTextureType2D;
}
static BOOL nvmtl_binding_active(NSDictionary *b) { id acc = b[@"access"]; return !([acc isKindOfClass:[NSString class]] && [acc isEqualToString:@"Unused"]); }
static NVMTLArgument *nvmtl_build_buffer_argument(NVMTLFunction *fn, NSUInteger index, NSDictionary *binding, NSDictionary *refl, NSDictionary *names) {
    NVMTLArgument *a = [NVMTLBufferArgument new];
    a->_type = MTLArgumentTypeBuffer; a->_index = index; a->_active = nvmtl_binding_active(binding); a->_arrayLength = 1; a->_bufAlign = 16;
    NSString *key = [NSString stringWithFormat:@"buffer:%lu", (unsigned long)index];
    a->_name = names[@"args"][key] ?: [NSString stringWithFormat:@"buffer%lu", (unsigned long)index];
    if (a->_active && fn && fn->_spirv.length &&
        ((index == 1 && [a->_name isEqualToString:@"__printf_buffer"]) ||
         (index == 2 && [a->_name isEqualToString:@"__image_order_data_type_table"]))) {
        if (!nvmtl_spirv_set0_binding_used(fn->_spirv.bytes, fn->_spirv.length, (uint32_t)index))
            a->_active = NO;
    }
    a->_access = nvmtl_access_for(binding[@"access"]);
    if (a->_access == MTLBindingAccessWriteOnly) a->_access = MTLBindingAccessReadWrite;   /* AIR has only read and read_write for buffers */
    id ds = binding[@"declared_size"]; a->_bufSize = [ds isKindOfClass:[NSNumber class]] ? [ds unsignedLongValue] : 0;
    NSMutableArray *members = [NSMutableArray new];
    NSDictionary *memberNames = names[@"members"], *types = names[@"types"];
    NSString *bufKeyPrefix = [NSString stringWithFormat:@"%lu:", (unsigned long)index];
    NSMutableDictionary *kindAt = [NSMutableDictionary new];
    for (NSDictionary *b in refl[@"bindings"]) {
        NSDictionary *src = b[@"embedded_source"]; if (![src isKindOfClass:[NSDictionary class]]) continue;
        if ([src[@"buffer_index"] unsignedLongValue] != index) continue;
        kindAt[src[@"field_offset"]] = [b[@"kind"] isEqualToString:@"EmbeddedArgBufferSampler"] ? @"sampler" : @"texture";
    }
    NSUInteger end = 0;
    for (NSDictionary *f0 in refl[@"argument_buffer_fields"]) {
        if ([f0[@"buffer_index"] unsignedLongValue] != index) continue;
        NVMTLStructMember *m = [NVMTLStructMember new];
        m->_offset = [f0[@"field_offset"] unsignedLongValue]; m->_argIndex = [f0[@"argument_index"] unsignedLongValue];
        NSString *mk = [bufKeyPrefix stringByAppendingFormat:@"%lu", (unsigned long)m->_argIndex];
        m->_name = memberNames[mk] ?: [NSString stringWithFormat:@"field%lu", (unsigned long)m->_argIndex];
        NSString *tn = types[mk]; NSString *kind = kindAt[f0[@"field_offset"]];
        if ([kind isEqualToString:@"sampler"]) m->_dataType = MTLDataTypeSampler;
        else if ([kind isEqualToString:@"texture"]) m->_dataType = MTLDataTypeTexture;
        else if ([f0[@"resource_buffer_index"] isKindOfClass:[NSNumber class]]) m->_dataType = MTLDataTypePointer;
        else m->_dataType = tn ? nvmtl_datatype_for_air_name(tn) : MTLDataTypePointer;
        if (m->_dataType == MTLDataTypeTexture) { m->_texRef = [NVMTLTextureReferenceType new]; m->_texRef->_dataType = MTLDataTypeTexture; m->_texRef->_texDataType = MTLDataTypeFloat;
            m->_texRef->_texType = [tn rangeOfString:@"cube"].location != NSNotFound ? MTLTextureTypeCube : [tn rangeOfString:@"3d"].location != NSNotFound ? MTLTextureType3D
                                 : [tn rangeOfString:@"2d_array"].location != NSNotFound ? MTLTextureType2DArray : MTLTextureType2D;
            m->_texRef->_depth = [tn hasPrefix:@"depth"]; }
        if (m->_dataType == MTLDataTypePointer) { m->_ptr = [NVMTLPointerType new]; m->_ptr->_dataType = MTLDataTypePointer; m->_ptr->_elem = MTLDataTypeStruct; m->_ptr->_align = 16; }
        NSUInteger e = m->_offset + (m->_dataType == MTLDataTypeFloat4x4 ? 64 : m->_dataType == MTLDataTypeFloat3x3 ? 48 : 8);
        if (e > end) end = e;
        [members addObject:m];
    }
    BOOL indirect = kindAt.count || members.count;
    NSArray *airPlain = [names[@"plain"] isKindOfClass:[NSDictionary class]] ? names[@"plain"][@(index)] : nil;
    if (!members.count && [airPlain isKindOfClass:[NSArray class]] && airPlain.count) {
        for (NSDictionary *am in airPlain) {
            NVMTLStructMember *m = [NVMTLStructMember new];
            m->_offset = [am[@"off"] unsignedLongValue]; m->_name = am[@"name"];
            m->_dataType = nvmtl_datatype_for_air_name(am[@"type"]);
            if (m->_dataType == MTLDataTypeNone) m->_dataType = MTLDataTypeStruct;
            NSUInteger e = m->_offset + [am[@"size"] unsignedLongValue]; if (e > end) end = e;
            [members addObject:m];
        }
    }
    if (!members.count && [binding[@"type_layout"] isKindOfClass:[NSDictionary class]]) {
        NSArray *ms = binding[@"type_layout"][@"Struct"];
        NSUInteger i = 0;
        for (NSDictionary *am in ms) {
            if (![am isKindOfClass:[NSDictionary class]]) continue;
            NVMTLStructMember *m = [NVMTLStructMember new];
            m->_offset = [am[@"offset"] unsignedLongValue];
            NSString *mk = [bufKeyPrefix stringByAppendingFormat:@"%lu", (unsigned long)i];
            m->_name = memberNames[mk] ?: [NSString stringWithFormat:@"m%lu", (unsigned long)i];
            NSString *tn = types[mk]; m->_dataType = tn ? nvmtl_datatype_for_air_name(tn) : MTLDataTypeFloat;
            [members addObject:m]; i++;
        }
    }
    if (members.count) {
        [members sortUsingComparator:^NSComparisonResult(NVMTLStructMember *x, NVMTLStructMember *y) { return x->_offset < y->_offset ? NSOrderedAscending : x->_offset > y->_offset ? NSOrderedDescending : NSOrderedSame; }];
        a->_bufDataType = MTLDataTypeStruct;
        a->_bufStruct = [NVMTLStructType new]; a->_bufStruct->_dataType = MTLDataTypeStruct; a->_bufStruct->_members = members;
        if (!a->_bufSize) a->_bufSize = end;
    } else {
        NSString *tn = names[@"types"][key];
        a->_bufDataType = tn ? nvmtl_datatype_for_air_name(tn) : MTLDataTypeStruct;
        if (a->_bufDataType == MTLDataTypeTexture || a->_bufDataType == MTLDataTypeSampler) a->_bufDataType = MTLDataTypeStruct;
    }
    a->_bufPtr = [NVMTLPointerType new]; a->_bufPtr->_dataType = MTLDataTypePointer; a->_bufPtr->_elem = a->_bufDataType; a->_bufPtr->_access = a->_access;
    a->_bufPtr->_align = 16; a->_bufPtr->_size = a->_bufSize; a->_bufPtr->_isArgBuf = indirect; a->_bufPtr->_elemStruct = a->_bufStruct;
    return a;
}
// Alignment, size, access, use, struct layout and texture type as the AIR metadata of the entry point states them.
static NSArray *nvmtl_air_tokens(NSString *node) {
    NSRange br = [node rangeOfString:@"!{"]; if (br.location == NSNotFound) return @[];
    NSMutableArray *out = [NSMutableArray new]; BOOL q = NO; NSUInteger start = br.location + 2;
    for (NSUInteger i = start; i < node.length; i++) {
        unichar c = [node characterAtIndex:i];
        if (c == '"') q = !q;
        if (q || (c != ',' && c != '}')) continue;
        NSString *t = [[node substringWithRange:NSMakeRange(start, i - start)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) [out addObject:t];
        start = i + 1;
        if (c == '}') break;
    }
    return out;
}
static NSString *nvmtl_air_string(NSString *t) {
    return [t hasPrefix:@"!\""] && t.length >= 3 ? [t substringWithRange:NSMakeRange(2, t.length - 3)] : nil;
}
static NSString *nvmtl_air_value(NSArray *tok, NSString *key) {
    NSUInteger i = [tok indexOfObject:[NSString stringWithFormat:@"!\"%@\"", key]];
    return i == NSNotFound || i + 1 >= tok.count ? nil : tok[i + 1];
}
static NSInteger nvmtl_air_int(NSString *t) { return [t hasPrefix:@"i32 "] ? [t substringFromIndex:4].integerValue : -1; }
static MTLDataType nvmtl_air_scalar_type(NSString *t) {
    if ([t hasPrefix:@"packed_"]) t = [t substringFromIndex:7];
    static const struct { const char *n; MTLDataType t; } base[] = {
        { "float", MTLDataTypeFloat }, { "half", MTLDataTypeHalf }, { "int", MTLDataTypeInt }, { "uint", MTLDataTypeUInt }, { "short", MTLDataTypeShort },
        { "ushort", MTLDataTypeUShort }, { "char", MTLDataTypeChar }, { "uchar", MTLDataTypeUChar }, { "bool", MTLDataTypeBool },
        { "long", MTLDataTypeLong }, { "ulong", MTLDataTypeULong } };
    const char *s = t.UTF8String ?: "";
    for (size_t i = 0; i < sizeof base / sizeof *base; i++) {
        size_t n = strlen(base[i].n); if (strncmp(s, base[i].n, n)) continue;
        const char *r = s + n;
        if (!*r) return base[i].t;
        if (*r >= '2' && *r <= '4' && !r[1]) return base[i].t + (*r - '1');
        if (i < 2 && *r >= '2' && *r <= '4' && r[1] == 'x' && r[2] >= '2' && r[2] <= '4' && !r[3])   // matrices follow the four vectors
            return (i ? MTLDataTypeHalf2x2 : MTLDataTypeFloat2x2) + (*r - '2') * 3 + (r[2] - '2');
    }
    return MTLDataTypeNone;
}
// Metal's objects that are neither a buffer, a texture nor a sampler: what a binding and what a struct member of each kind is called
static BOOL nvmtl_air_object(NSArray *tok, MTLBindingType *binding, MTLDataType *data) {
    static const struct { const char *n; MTLBindingType b; MTLDataType d; } kinds[] = {
        { "visible_function_table", MTLBindingTypeVisibleFunctionTable, MTLDataTypeVisibleFunctionTable },
        { "intersection_function_table", MTLBindingTypeIntersectionFunctionTable, MTLDataTypeIntersectionFunctionTable },
        { "primitive_acceleration_structure", MTLBindingTypePrimitiveAccelerationStructure, MTLDataTypePrimitiveAccelerationStructure },
        { "instance_acceleration_structure", MTLBindingTypeInstanceAccelerationStructure, MTLDataTypeInstanceAccelerationStructure },
        // the rest stands only in argument buffers
        { "command_buffer", MTLBindingTypeBuffer, MTLDataTypeIndirectCommandBuffer }, { "render_pipeline_state", MTLBindingTypeBuffer, MTLDataTypeRenderPipeline },
        { "compute_pipeline_state", MTLBindingTypeBuffer, MTLDataTypeComputePipeline }, { "depth_stencil_state", MTLBindingTypeBuffer, (MTLDataType)139 } };
    for (NSString *t in tok) {
        if (![t hasPrefix:@"!\"air."]) continue;
        const char *s = t.UTF8String + 6;
        for (size_t i = 0; i < sizeof kinds / sizeof *kinds; i++) {
            const size_t n = strlen(kinds[i].n);
            if (!strncmp(s, kinds[i].n, n) && s[n] == '"') { *binding = kinds[i].b; *data = kinds[i].d; return YES; }
        }
    }
    return NO;
}
static MTLBindingAccess nvmtl_air_access(NSArray *tok) {
    return [tok containsObject:@"!\"air.read_write\""] ? MTLBindingAccessReadWrite
         : [tok containsObject:@"!\"air.write\""] ? MTLBindingAccessWriteOnly : MTLBindingAccessReadOnly;
}
// "texture2d_array<half, sample>", or array<...> of one
static NVMTLTextureReferenceType *nvmtl_air_texture(NSString *type) {
    static NSDictionary *shapes; static dispatch_once_t once;
    dispatch_once(&once, ^{ shapes = @{ @"texture1d": @(MTLTextureType1D), @"texture1d_array": @(MTLTextureType1DArray),
        @"texture2d": @(MTLTextureType2D), @"texture2d_array": @(MTLTextureType2DArray), @"texture2d_ms": @(MTLTextureType2DMultisample),
        @"texture2d_ms_array": @(MTLTextureType2DMultisampleArray), @"texturecube": @(MTLTextureTypeCube), @"texturecube_array": @(MTLTextureTypeCubeArray),
        @"texture3d": @(MTLTextureType3D), @"texture_buffer": @(MTLTextureTypeTextureBuffer), @"depth2d": @(MTLTextureType2D),
        @"depth2d_array": @(MTLTextureType2DArray), @"depth2d_ms": @(MTLTextureType2DMultisample), @"depth2d_ms_array": @(MTLTextureType2DMultisampleArray),
        @"depthcube": @(MTLTextureTypeCube), @"depthcube_array": @(MTLTextureTypeCubeArray) }; });
    if ([type hasPrefix:@"array<"]) type = [type substringFromIndex:6];
    NSRange open = [type rangeOfString:@"<"]; if (open.location == NSNotFound) return nil;
    NSString *shape = [type substringToIndex:open.location], *rest = [type substringFromIndex:open.location + 1];
    if (!shapes[shape]) return nil;
    NVMTLTextureReferenceType *t = [NVMTLTextureReferenceType new]; t->_dataType = MTLDataTypeTexture;
    t->_texType = [shapes[shape] unsignedIntegerValue]; t->_depth = [shape hasPrefix:@"depth"];
    t->_texDataType = nvmtl_air_scalar_type([rest componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",>"]].firstObject);
    return t;
}
static NVMTLStructType *nvmtl_air_struct(NSMutableDictionary *nodes, NSString *ref);
// a resource of an argument buffer: its kind, argument index and array length are in the node of its own
static BOOL nvmtl_air_resource(NSMutableDictionary *nodes, NSString *ref, NSString *type, NSInteger size, NSInteger count, NVMTLStructMember *m) {
    NSArray *tok = nvmtl_air_tokens(nodes[ref]);
    NSUInteger at = [tok indexOfObject:@"!\"air.location_index\""];
    if (at == NSNotFound || at + 2 >= tok.count) return NO;
    m->_argIndex = nvmtl_air_int(tok[at + 1]);
    // a C array states its length in the struct tuple, array<> in the resource's node
    if (count <= 0) { count = MAX(nvmtl_air_int(tok[at + 2]), 1); size /= count; }
    MTLDataType kind; MTLBindingType asBinding;
    if ([tok containsObject:@"!\"air.indirect_constant\""]) return YES;
    else if ([tok containsObject:@"!\"air.sampler\""]) kind = MTLDataTypeSampler;
    else if ([tok containsObject:@"!\"air.texture\""]) {
        kind = MTLDataTypeTexture;
        m->_texRef = nvmtl_air_texture(type); if (!m->_texRef) return NO;
        m->_texRef->_access = nvmtl_air_access(tok);
    } else if ([tok containsObject:@"!\"air.buffer\""] || [tok containsObject:@"!\"air.indirect_buffer\""]) {
        kind = MTLDataTypePointer;
        NVMTLPointerType *p = [NVMTLPointerType new]; p->_dataType = MTLDataTypePointer; p->_access = nvmtl_air_access(tok);
        p->_size = MAX(nvmtl_air_int(nvmtl_air_value(tok, @"air.arg_type_size")), 0);
        p->_align = MAX(nvmtl_air_int(nvmtl_air_value(tok, @"air.arg_type_align_size")), 0);
        NSString *info = nvmtl_air_value(tok, @"air.struct_type_info");
        p->_elemStruct = info ? nvmtl_air_struct(nodes, info) : nil;
        p->_elem = info ? MTLDataTypeStruct : nvmtl_air_scalar_type(type);
        p->_isArgBuf = [tok containsObject:@"!\"air.indirect_buffer\""];
        m->_ptr = p;
    } else if (!nvmtl_air_object(tok, &asBinding, &kind)) return NO;
    if (count > 1) {
        NVMTLArrayType *a = [NVMTLArrayType new]; a->_dataType = MTLDataTypeArray;
        a->_length = count; a->_stride = size; a->_elem = kind;
        a->_texRef = m->_texRef; a->_ptr = m->_ptr;
        m->_array = a; m->_texRef = nil; m->_ptr = nil; kind = MTLDataTypeArray;
    }
    m->_dataType = kind;
    return YES;
}
// one member or element: its data type, and its struct or array type
static MTLDataType nvmtl_air_element(NSMutableDictionary *nodes, NSString *type, NSString *ref, NVMTLStructType **st, NVMTLArrayType **ar) {
    if (ref && ([type isEqualToString:@"metal::array"] || [type hasPrefix:@"metal::array<"])) {
        NVMTLStructMember *e = nvmtl_air_struct(nodes, ref).members.firstObject;
        if (!e) return MTLDataTypeNone;
        NVMTLArrayType *a = e->_array;
        if (!a) { a = [NVMTLArrayType new]; a->_dataType = MTLDataTypeArray; a->_length = 1; a->_elem = e->_dataType; a->_elemStruct = e->_struct; }
        *ar = a;
        return MTLDataTypeArray;
    }
    if (ref) { *st = nvmtl_air_struct(nodes, ref); return MTLDataTypeStruct; }
    return nvmtl_air_scalar_type(type);
}
static NVMTLStructType *nvmtl_air_struct(NSMutableDictionary *nodes, NSString *ref) {
    // Each struct is built once. A pointer back to a struct that is still being built (a tree node) has no struct type:
    // following it took a step for every path, 8^16 for a node with eight pointers.
    NSString *built = [@"struct " stringByAppendingString:ref];
    if (nodes[built]) return nodes[built] == NSNull.null ? nil : nodes[built];
    nodes[built] = NSNull.null;
    NSArray *tok = nvmtl_air_tokens(nodes[ref]);
    if (!tok.count) return nil;
    NSMutableArray *members = [NSMutableArray new]; NSString *nested = nil; NSUInteger span = 0;
    for (NSUInteger i = 0; i < tok.count; ) {
        if ([tok[i] isEqualToString:@"!\"air.struct_type_info\""] && i + 1 < tok.count) { nested = tok[i + 1]; i += 2; continue; }
        if (i + 4 >= tok.count || nvmtl_air_int(tok[i]) < 0 || !nvmtl_air_string(tok[i + 3])) { i++; continue; }
        NVMTLStructMember *m = [NVMTLStructMember new];
        // Only a member of an argument buffer has an argument index; it is read below. Counting plain members told RealityKit
        // that every constant struct is an argument buffer, and it wrote through an encoder that does not exist.
        m->_offset = nvmtl_air_int(tok[i]); m->_name = nvmtl_air_string(tok[i + 4]);
        NSInteger size = nvmtl_air_int(tok[i + 1]), count = nvmtl_air_int(tok[i + 2]);
        NVMTLStructType *st = nil; NVMTLArrayType *ar = nil;
        MTLDataType t = nvmtl_air_element(nodes, nvmtl_air_string(tok[i + 3]), nested, &st, &ar);
        if (t == MTLDataTypeNone) t = MTLDataTypeStruct;
        if (count > 0) {
            NVMTLArrayType *a = [NVMTLArrayType new]; a->_dataType = MTLDataTypeArray;
            a->_length = count; a->_stride = size; a->_elem = t; a->_elemStruct = st; a->_elemArray = ar;
            m->_dataType = MTLDataTypeArray; m->_array = a;
        } else {
            m->_dataType = t; m->_struct = st; m->_array = ar;
        }
        nested = nil; i += 5;
        if (i + 1 < tok.count && [tok[i] isEqualToString:@"!\"air.indirect_argument\""]) {
            // Inline structs carry an integer ID. Their array stride includes any gaps in child IDs.
            NSInteger arg = nvmtl_air_int(tok[i + 1]);
            if (arg >= 0) m->_argIndex = arg;
            else if (!nvmtl_air_resource(nodes, tok[i + 1], nvmtl_air_string(tok[i - 2]), size, count, m)) return nil;
            NSUInteger stride = st && st->_argSpan ? st->_argSpan : 1;
            if (m->_array) m->_array->_argStride = stride;
            span = MAX(span, m->_argIndex + stride * (m->_array ? m->_array->_length : 1));
            i += 2;
        }
        [members addObject:m];
    }
    NVMTLStructType *s = [NVMTLStructType new]; s->_dataType = MTLDataTypeStruct; s->_members = members;
    s->_argSpan = span; nodes[built] = s;
    return s;
}
// The metadata nodes of the entry's arguments and of all they refer to; `list` names the argument list. They are kept in
// the cache: the text of a module needs LLVM, which a process whose pipelines are all cached does not load otherwise.
static NSMutableDictionary *nvmtl_air_argument_nodes(NVMTLFunction *fn, NSString **list) {
    NSMutableDictionary *nodes = [NSMutableDictionary new];
    nvmtl_fsc_t *fsc = nvmtl_fscache_active() ? nvmtl_fsc_global() : NULL;
    uint8_t key[32]; const BOOL keyed = fsc && nvmtl_fn_refl_key(fn, key);
    if (keyed) {
        CC_SHA256_CTX c; CC_SHA256_Init(&c); CC_SHA256_Update(&c, "ARG2", 4); CC_SHA256_Update(&c, key, 32); CC_SHA256_Final(key, &c);
        nvmtl_fsc_slice_t sl = {0}; NSString *text = nil;
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_LIB_INDEX, key, &sl)) {
            text = [[NSString alloc] initWithBytes:sl.data length:sl.size encoding:NSUTF8StringEncoding];
            nvmtl_fsc_release(&sl);
        }
        if (text) {
            NSArray *lines = [text componentsSeparatedByString:@"\n"];
            *list = lines[0];
            for (NSString *line in lines) { NSRange eq = [line rangeOfString:@" = !{"]; if (eq.location != NSNotFound) nodes[[line substringToIndex:eq.location]] = line; }
            return nodes;
        }
    }
    NSString *ll = nvmtl_fn_argument_air(fn); if (!ll.length || !fn->_fname.length) return nodes;
    NSString *entry = nil, *needle = [NSString stringWithFormat:@"@%@, ", fn->_fname];
    NSMutableDictionary *all = [NSMutableDictionary new];
    for (NSString *line in [ll componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:@"!"]) continue;
        NSRange eq = [line rangeOfString:@" = !{"]; if (eq.location == NSNotFound) continue;
        all[[line substringToIndex:eq.location]] = line;
        if (!entry && [line containsString:needle]) entry = line;
    }
    // !{<function type>* @name, !outputs, !inputs}: a typed function pointer has commas of its own, so read from the name on
    NSArray *after = entry ? [[entry substringFromIndex:NSMaxRange([entry rangeOfString:needle])] componentsSeparatedByString:@", "] : nil;
    *list = after.count < 2 ? @"" : [after[1] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"} "]];
    NSMutableArray *text = [NSMutableArray arrayWithObject:*list], *open = [NSMutableArray arrayWithObject:*list];
    while (open.count) {
        NSString *ref = open.lastObject, *line = all[ref]; [open removeLastObject];
        if (!line || nodes[ref]) continue;
        nodes[ref] = line; [text addObject:line];
        for (NSString *t in nvmtl_air_tokens(line)) if (t.length > 1 && [t characterAtIndex:0] == '!' && isdigit([t characterAtIndex:1])) [open addObject:t];
    }
    if (keyed && !fn->_argsRaw) {
        NSData *d = [[[text componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_LIB_INDEX, key, d.bytes, d.length, NVMTL_FSC_PUT_ASYNC);
    }
    return nodes;
}
// "buffer:3", "threadgroup:0", "texture:1" -> what the metadata says about that argument
static NSDictionary *nvmtl_air_arguments(NVMTLFunction *fn) {
    NSString *inputs = nil; NSMutableDictionary *nodes = nvmtl_air_argument_nodes(fn, &inputs);
    NSMutableDictionary *out = [NSMutableDictionary new];
    if (!inputs) return out;
    for (NSString *ref in nvmtl_air_tokens(nodes[inputs])) {
        NSArray *tok = nvmtl_air_tokens(nodes[ref]);
        BOOL buffer = [tok containsObject:@"!\"air.buffer\""] || [tok containsObject:@"!\"air.indirect_buffer\""];
        BOOL texture = [tok containsObject:@"!\"air.texture\""];
        NSUInteger at = [tok indexOfObject:@"!\"air.location_index\""];
        MTLBindingType object = MTLBindingTypeBuffer; MTLDataType asMember;
        if (at == NSNotFound || at + 2 >= tok.count) continue;
        if (!buffer && !texture && (!nvmtl_air_object(tok, &object, &asMember) || object == MTLBindingTypeBuffer)) continue;
        BOOL tg = buffer && nvmtl_air_int(nvmtl_air_value(tok, @"air.address_space")) == 3;
        NSMutableDictionary *a = [NSMutableDictionary new];
        if (object != MTLBindingTypeBuffer) a[@"object"] = @(object);
        if ([tok containsObject:@"!\"air.indirect_buffer\""]) a[@"indirect"] = @YES;
        a[@"count"] = @(MAX(nvmtl_air_int(tok[at + 2]), 1));
        a[@"used"] = @(![tok containsObject:@"!\"air.arg_unused\""]);
        a[@"access"] = @(nvmtl_air_access(tok));
        a[@"name"] = nvmtl_air_string(nvmtl_air_value(tok, @"air.arg_name")) ?: @"";
        NSString *type = nvmtl_air_string(nvmtl_air_value(tok, @"air.arg_type_name")) ?: @"";
        if (object != MTLBindingTypeBuffer) {
        } else if (texture) {
            NVMTLTextureReferenceType *t = nvmtl_air_texture(type);
            if (t) { a[@"shape"] = @(t->_texType); a[@"depth"] = @(t->_depth); a[@"data"] = @(t->_texDataType); }
        } else {
            NSInteger size = nvmtl_air_int(nvmtl_air_value(tok, @"air.arg_type_size")), align = nvmtl_air_int(nvmtl_air_value(tok, @"air.arg_type_align_size"));
            if (size >= 0) a[@"size"] = @(size);
            if (align > 0) a[@"align"] = @(align);
            NSString *info = nvmtl_air_value(tok, @"air.struct_type_info");
            NVMTLStructType *st = info ? nvmtl_air_struct(nodes, info) : nil;
            if (st) a[@"struct"] = st;
            MTLDataType data = info ? MTLDataTypeStruct : nvmtl_air_scalar_type(type);
            if (data != MTLDataTypeNone) a[@"data"] = @(data);
        }
        out[[NSString stringWithFormat:@"%s:%ld", texture ? "texture" : tg ? "threadgroup" : "buffer", (long)nvmtl_air_int(tok[at + 1])]] = a;
    }
    if (fn->_linkedFrom) [nvmtl_air_arguments(fn->_linkedFrom) enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSDictionary *a, BOOL *stop) { if (a[@"object"]) out[key] = a; }];
    return out;
}
static void nvmtl_air_apply(NVMTLArgument *a, NSDictionary *air) {
    if (!air) return;
    if (![air[@"used"] boolValue]) a->_active = NO;
    a->_access = [air[@"access"] unsignedIntegerValue];
    if ([air[@"name"] length]) a->_name = air[@"name"];   // the name table is keyed by index, which threadgroup memory shares
    if (a->_type == MTLArgumentTypeTexture) {
        if (air[@"shape"]) { a->_texType = [air[@"shape"] unsignedIntegerValue]; a->_depth = [air[@"depth"] boolValue]; }
        if ([air[@"data"] unsignedIntegerValue]) a->_texDataType = [air[@"data"] unsignedIntegerValue];
        a->_arrayLength = [air[@"count"] unsignedIntegerValue];
        return;
    }
    if (air[@"align"]) a->_bufAlign = [air[@"align"] unsignedIntegerValue];
    if (air[@"size"]) a->_bufSize = [air[@"size"] unsignedIntegerValue];
    NVMTLPointerType *p = a->_bufPtr; if (!p) return;
    if (air[@"indirect"]) p->_isArgBuf = YES;
    if (air[@"data"]) a->_bufDataType = [air[@"data"] unsignedIntegerValue];
    if (air[@"struct"] || a->_bufDataType != MTLDataTypeStruct) a->_bufStruct = air[@"struct"];
    p->_access = a->_access; p->_align = a->_bufAlign; p->_size = a->_bufSize; p->_elem = a->_bufDataType; p->_elemStruct = a->_bufStruct;
}
NSArray<NVMTLArgument *> *nvmtl_arguments_for_function(NVMTLFunction *fn)
{
    if (!fn || ![(id)fn isKindOfClass:[NVMTLFunction class]]) return @[];
    @synchronized (fn) {
        if (fn->_arguments) return fn->_arguments;
        NSDictionary *refl = nvmtl_function_reflection(fn);
        NSDictionary *names = nvmtl_air_names(fn) ?: @{ @"args": @{}, @"members": @{}, @"types": @{} };
        NSDictionary *air = nvmtl_air_arguments(fn);
        NSMutableArray *out = [NSMutableArray new];
        NSMutableSet *seenBuf = [NSMutableSet new];
        // What an argument encoder is made from. A binding may outlive its function, and the function owns its bindings: not the function itself.
        NVMTLFunction *src = [NVMTLFunction new];
        src->_fname = fn->_fname; src->_stage = fn->_stage; src->_air = fn->_air; src->_airBitcode = fn->_airBitcode; src->_fc = fn->_fc;
        src->_refl = fn->_refl; src->_hashSpirv = fn->_hashSpirv; src->_lib = fn->_lib;
        // tables and acceleration structures: the AIR knows them, the translator's list calls them buffers or leaves them out
        [air enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSDictionary *o, BOOL *stop) {
            if (!o[@"object"]) return;
            NVMTLArgument *a = [NVMTLObjectArgument new];
            a->_type = [o[@"object"] unsignedIntegerValue]; a->_index = [key componentsSeparatedByString:@":"][1].integerValue;
            a->_active = YES; a->_arrayLength = [o[@"count"] unsignedIntegerValue]; a->_src = src;
            nvmtl_air_apply(a, o);
            [seenBuf addObject:@(a->_index)]; [out addObject:a];
        }];
        [out sortUsingComparator:^NSComparisonResult(NVMTLArgument *x, NVMTLArgument *y) { return x->_index < y->_index ? -1 : x->_index > y->_index; }];
        for (NSDictionary *b in refl[@"bindings"]) {
            if (![b isKindOfClass:[NSDictionary class]]) continue;
            if (![b[@"param_index"] isKindOfClass:[NSNumber class]]) continue;
            NSString *kind = b[@"kind"]; NSUInteger idx = [b[@"metal_index"] unsignedLongValue];
            if ([kind isEqualToString:@"Buffer"]) {
                if ([seenBuf containsObject:@(idx)]) continue;
                NSString *key = [NSString stringWithFormat:@"buffer:%lu", (unsigned long)idx];
                // threadgroup memory has its own index space and is added below
                if (!air[key] && air[[NSString stringWithFormat:@"threadgroup:%lu", (unsigned long)idx]]) continue;
                [seenBuf addObject:@(idx)];
                NVMTLArgument *a = nvmtl_build_buffer_argument(fn, idx, b, refl, names);
                nvmtl_air_apply(a, air[key]);
                a->_src = src;
                [out addObject:a];
            } else if ([kind isEqualToString:@"Texture"] || [kind isEqualToString:@"TextureArray"] || [kind isEqualToString:@"StorageImage"]) {
                NVMTLArgument *a = [NVMTLTextureArgument new]; a->_type = MTLArgumentTypeTexture; a->_index = idx; a->_active = nvmtl_binding_active(b);
                a->_name = names[@"args"][[NSString stringWithFormat:@"texture:%lu", (unsigned long)idx]] ?: [NSString stringWithFormat:@"texture%lu", (unsigned long)idx];
                a->_access = [kind isEqualToString:@"StorageImage"] ? MTLBindingAccessReadWrite : nvmtl_access_for(b[@"access"]);
                a->_texType = nvmtl_textype_for_shape(b[@"texture_shape"]); a->_texDataType = MTLDataTypeFloat;
                id loc = b[@"descriptor"]; a->_arrayLength = [loc isKindOfClass:[NSDictionary class]] && [loc[@"count"] unsignedLongValue] > 1 ? [loc[@"count"] unsignedLongValue] : 1;
                nvmtl_air_apply(a, air[[NSString stringWithFormat:@"texture:%lu", (unsigned long)idx]]);
                [out addObject:a];
            } else if ([kind isEqualToString:@"Sampler"]) {
                NVMTLArgument *a = [NVMTLArgument new]; a->_type = MTLArgumentTypeSampler; a->_index = idx; a->_active = nvmtl_binding_active(b); a->_arrayLength = 1;
                a->_name = names[@"args"][[NSString stringWithFormat:@"sampler:%lu", (unsigned long)idx]] ?: [NSString stringWithFormat:@"sampler%lu", (unsigned long)idx];
                [out addObject:a];
            }
        }
        for (NSString *key in air) {
            if (![key hasPrefix:@"threadgroup:"]) continue;
            NSDictionary *t = air[key];
            NVMTLArgument *a = [NVMTLThreadgroupArgument new];
            a->_type = MTLArgumentTypeThreadgroupMemory; a->_index = [key substringFromIndex:12].integerValue; a->_arrayLength = 1;
            a->_name = t[@"name"]; a->_access = [t[@"access"] unsignedIntegerValue]; a->_active = [t[@"used"] boolValue];
            a->_bufAlign = [t[@"align"] unsignedIntegerValue]; a->_bufSize = [t[@"size"] unsignedIntegerValue];
            [out addObject:a];
        }
        [out sortUsingComparator:^NSComparisonResult(NVMTLArgument *x, NVMTLArgument *y) {
            if (x->_type != y->_type) return x->_type < y->_type ? NSOrderedAscending : NSOrderedDescending;
            return x->_index < y->_index ? NSOrderedAscending : x->_index > y->_index ? NSOrderedDescending : NSOrderedSame; }];
        NSMutableString *s = [NSMutableString new];
        for (NVMTLArgument *a in out) [s appendFormat:@" %@(%lu)=%@%@", a->_type == MTLArgumentTypeBuffer ? @"buffer" : a->_type == MTLArgumentTypeTexture ? @"texture" : a->_type == MTLArgumentTypeSampler ? @"sampler" : @"threadgroup",
                                       (unsigned long)a->_index, a->_name, a->_bufStruct ? [NSString stringWithFormat:@"[%lu members, %lu B]", (unsigned long)a->_bufStruct->_members.count, (unsigned long)a->_bufSize] : @""];
        nvlog("REFL %s (%s): %lu argument(s)%s", fn->_fname.UTF8String ?: "?", fn->_stage.UTF8String ?: "?", (unsigned long)out.count, s.UTF8String);
        fn->_arguments = out;
        return out;
    }
}
NVMTLArgument *nvmtl_argument_for_buffer(NVMTLFunction *fn, NSUInteger index)
{
    for (NVMTLArgument *a in nvmtl_arguments_for_function(fn)) if (a->_type == MTLArgumentTypeBuffer && a->_index == index) return a;
    return nil;
}
static NSArray *nvmtl_stage_in_arguments(MTLRenderPipelineDescriptor *d)
{
    MTLVertexDescriptor *vd = d.vertexDescriptor; if (!vd || !d.vertexFunction || ![(id)d.vertexFunction isKindOfClass:[NVMTLFunction class]]) return @[];
    NSMutableSet *used = [NSMutableSet set];
    for (NSDictionary *va in nvmtl_function_reflection((NVMTLFunction *)d.vertexFunction)[@"vertex_attributes"])
        if ([va isKindOfClass:[NSDictionary class]] && [va[@"location"] isKindOfClass:[NSNumber class]]) [used addObject:va[@"location"]];
    NSMutableIndexSet *bufs = [NSMutableIndexSet indexSet], *live = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < 31; i++) {
        MTLVertexAttributeDescriptor *at = vd.attributes[i]; if (at.format == MTLVertexFormatInvalid) continue;
        [bufs addIndex:at.bufferIndex]; if ([used containsObject:@(i)]) [live addIndex:at.bufferIndex];
    }
    NSMutableArray *out = [NSMutableArray array]; __block NSUInteger n = 0;
    [bufs enumerateIndexesUsingBlock:^(NSUInteger bi, BOOL *stop) {
        NVMTLStageInArgument *a = [NVMTLStageInArgument new];
        a->_type = MTLArgumentTypeBuffer; a->_index = bi; a->_active = [live containsIndex:bi]; a->_arrayLength = 1; a->_bufAlign = 4;
        a->_access = MTLBindingAccessReadOnly; a->_bufSize = vd.layouts[bi].stride; a->_bufDataType = MTLDataTypeStruct;
        a->_name = [NSString stringWithFormat:@"vertexBuffer.%lu", (unsigned long)n++];
        [out addObject:a];
    }];
    return out;
}
id nvmtl_render_reflection(MTLRenderPipelineDescriptor *d)
{
    NVMTLRenderPipelineReflection *r = [NVMTLRenderPipelineReflection new];
    r->_v = [nvmtl_stage_in_arguments(d) arrayByAddingObjectsFromArray:nvmtl_arguments_for_function((NVMTLFunction *)d.vertexFunction)];
    r->_f = nvmtl_arguments_for_function((NVMTLFunction *)d.fragmentFunction);
    return r;
}
void nvmtl_gl_tag_compute_reflection(id r, id fn);
id nvmtl_compute_reflection(id<MTLFunction> fn)
{
    NVMTLComputePipelineReflection *r = [NVMTLComputePipelineReflection new];
    r->_a = nvmtl_arguments_for_function((NVMTLFunction *)fn);
    nvmtl_gl_tag_compute_reflection(r, fn);
    return r;
}

NSDictionary *nvmtl_index_argument_fields(NSArray *fields) {
    NSMutableDictionary *index = [NSMutableDictionary new];
    for (NSDictionary *field in fields) {
        NSNumber *key = @([field[@"argument_index"] unsignedLongValue]);
        if (!index[key]) index[key] = field;
    }
    return [index copy];
}
void nvmtl_argenc_prebuild(NVMTLArgumentEncoder *e) {
    if (!e) return;
    NSUInteger end = 0, mx = 0;
    const BOOL hasFields = e->_fields.count > 0;
    for (NSDictionary *f in e->_fields) {
        const NSUInteger fo = [f[@"field_offset"] unsignedLongValue];
        const NSUInteger sz = [f[@"size"] unsignedLongValue] ?: 8u;   // a uint[2] ends at 8, not 12
        if (fo + sz > end) end = fo + sz;
        const NSUInteger a = [f[@"argument_index"] unsignedLongValue];
        if (a > mx) mx = a;
    }
    e->_encodedLength = MAX(end, e->_airSize) ?: 8u;
    if (hasFields && !e->_offAt && mx <= 65536u) {
        int64_t *o = (int64_t *)malloc((mx + 1u) * sizeof *o);
        if (o) {
            for (NSUInteger k = 0; k <= mx; k++) o[k] = -1;
            for (NSDictionary *fd in e->_fields) {
                const NSUInteger a = [fd[@"argument_index"] unsignedLongValue];
                if (o[a] < 0) o[a] = (int64_t)[fd[@"field_offset"] unsignedLongValue];
            }
            e->_offN = mx + 1u;
            e->_offAt = o;
        }
    }
}
static id<MTLBuffer> nvmtl_function_table_buffer(id table, BOOL intersection);
@implementation NVMTLArgumentEncoder
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSUInteger)encodedLength {
    if (_encodedLength) return _encodedLength;
    NSUInteger end = 0;
    for (NSDictionary *f in _fields) {
        NSUInteger e = [f[@"field_offset"] unsignedLongValue] + 8;
        if (e > end) end = e;
    }
    _encodedLength = MAX(end, _airSize) ?: 8;
    return _encodedLength;
}
- (NSUInteger)alignment { return _airAlign ?: 8; }
- (void)setArgumentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off { _dst = (NVMTLBuffer *)b; _dstOffset = off; nvtrace("AE argbuf %p off %lu (%lu fields)", (__bridge void *)b, (unsigned long)off, (unsigned long)_fields.count); }
- (void)setArgumentBuffer:(id<MTLBuffer>)b startOffset:(NSUInteger)off arrayElement:(NSUInteger)i {
    [self setArgumentBuffer:b offset:off + i * [self encodedLength]];
}
- (void)dealloc { free(_offAt); _offAt = NULL; }
- (id<MTLArgumentEncoder>)newArgumentEncoderForBufferAtIndex:(NSUInteger)index {
    NSDictionary *f = _fieldByIndex[@(index)]; if (!f[@"leaf"]) return nil;
    NSUInteger size = 0, align = 0; NSArray *fields = nvmtl_air_argbuf_struct(f[@"nodes"], f[@"leaf"], index, &size, &align);
    return fields.count || size ? nvmtl_argenc_new(fields, size, align) : nil;
}
- (int64_t)nvmtlOffsetAt:(NSUInteger)index {
    if (_offAt) return (index < _offN) ? _offAt[index] : -1;
    NSDictionary *f = _fieldByIndex[@(index)];
    return f ? (int64_t)[f[@"field_offset"] unsignedLongValue] : -1;
}
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off atIndex:(NSUInteger)index {
    NVMTLBuffer *nb = (NVMTLBuffer *)b;
    void *dstCpu = _dst ? nvmtl_buf_cpu(_dst) : NULL;
    if (!dstCpu) { nvlog("argument encoder: no argument buffer set (or it is not host-visible)"); return; }
    const int64_t foSigned = [self nvmtlOffsetAt:index];
    if (foSigned < 0) { nvlog("argument encoder: this function has no [[id(%lu)]] field — REFUSED", (unsigned long)index); return; }
    // The binding path checks the offset against the buffer length (nvmtl_vk_bind_buffer); this path
    // computes an address the shader will dereference, so it has to check the same thing.
    if (nb && off > nb->_b.size) {
        nvlog("argument encoder: offset %lu is past the %zu-byte buffer at [[id(%lu)]] - REFUSED",
              (unsigned long)off, nb->_b.size, (unsigned long)index);
        return;
    }
    uint64_t addr = nb ? nvmtl_vk_buffer_address(&nb->_b) + off : 0;
    const NSUInteger fieldOffset = (NSUInteger)foSigned;
    const size_t size = _dst->_b.size;
    if (_dstOffset > size || fieldOffset > size - _dstOffset || 8 > size - _dstOffset - fieldOffset) {
        nvlog("argument encoder: field offset %lu+%lu does not fit %zu bytes — REFUSED", (unsigned long)_dstOffset, (unsigned long)fieldOffset, size); return;
    }
    NSUInteger at = _dstOffset + fieldOffset;
    memcpy((uint8_t *)dstCpu + at, &addr, 8);
}
- (void)nvmtlSetTable:(id)t intersection:(BOOL)intersection atIndex:(NSUInteger)i {
    id<MTLBuffer> b = nvmtl_function_table_buffer(t, intersection);
    if (t && !b) { nvlog("argument encoder: foreign or wrong function table type - REFUSED"); return; }
    [self setBuffer:b offset:0 atIndex:i];
}
- (BOOL)nvmtlValidTableRange:(NSRange)r {
    if (r.length > _fields.count || r.length > NSUIntegerMax - r.location) return NO;
    for (NSUInteger k = 0; k < r.length; k++)
        if ([self nvmtlOffsetAt:r.location + k] < 0) return NO;
    return YES;
}
- (void)setVisibleFunctionTable:(id<MTLVisibleFunctionTable>)t atIndex:(NSUInteger)i {
    [self nvmtlSetTable:t intersection:NO atIndex:i];
}
- (void)setVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __unsafe_unretained [])ts withRange:(NSRange)r {
    if (![self nvmtlValidTableRange:r]) { nvlog("argument encoder: invalid visible table range - REFUSED"); return; }
    for (NSUInteger k = 0; k < r.length; k++) [self setVisibleFunctionTable:ts ? ts[k] : nil atIndex:r.location + k];
}
- (void)setIntersectionFunctionTable:(id<MTLIntersectionFunctionTable>)t atIndex:(NSUInteger)i {
    [self nvmtlSetTable:t intersection:YES atIndex:i];
}
- (void)setIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __unsafe_unretained [])ts withRange:(NSRange)r {
    if (![self nvmtlValidTableRange:r]) { nvlog("argument encoder: invalid intersection table range - REFUSED"); return; }
    for (NSUInteger k = 0; k < r.length; k++) [self setIntersectionFunctionTable:ts ? ts[k] : nil atIndex:r.location + k];
}
- (void)setAccelerationStructure:(id<MTLAccelerationStructure>)as atIndex:(NSUInteger)index { [self nvmtlPutHandle:as ? as.gpuResourceID._impl : 0 atIndex:index what:"AccelerationStructure"]; }
- (void)setBuffers:(const id<MTLBuffer> __unsafe_unretained [])bs offsets:(const NSUInteger *)offs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:bs[k] offset:offs ? offs[k] : 0 atIndex:r.location + k];
}
- (void)setTexture:(id<MTLTexture>)t atIndex:(NSUInteger)index {
    void *dstCpu = _dst ? nvmtl_buf_cpu(_dst) : NULL;
    if (!dstCpu) { nvlog("argument encoder: setTexture: no argument buffer set (or it is not host-visible)"); return; }
    const int64_t foSigned = [self nvmtlOffsetAt:index];
    if (foSigned < 0) { nvlog("argument encoder: setTexture:atIndex:%lu — this function has no [[id(%lu)]] field — REFUSED", (unsigned long)index, (unsigned long)index); return; }
    uint64_t handle = t ? [t gpuResourceID]._impl : 0;
    const NSUInteger fieldOffset = (NSUInteger)foSigned;
    const size_t size = _dst->_b.size;
    if (_dstOffset > size || fieldOffset > size - _dstOffset || 8 > size - _dstOffset - fieldOffset) {
        nvlog("argument encoder: field offset %lu+%lu does not fit %zu bytes — REFUSED", (unsigned long)_dstOffset, (unsigned long)fieldOffset, size); return;
    }
    NSUInteger at = _dstOffset + fieldOffset;
    memcpy((uint8_t *)dstCpu + at, &handle, 8);
    nvtrace("AE tex id %lu -> %p+%lu handle 0x%llx", (unsigned long)index, (__bridge void *)_dst, (unsigned long)at, (unsigned long long)handle);
}
- (void)setTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTexture:t ? t[k] : nil atIndex:r.location + k]; }
- (void)setSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)index {
    void *dstCpu = _dst ? nvmtl_buf_cpu(_dst) : NULL;
    if (!dstCpu) { nvlog("argument encoder: setSamplerState: no argument buffer set (or it is not host-visible)"); return; }
    const int64_t foSigned = [self nvmtlOffsetAt:index];
    if (foSigned < 0) { nvlog("argument encoder: setSamplerState:atIndex:%lu — this function has no [[id(%lu)]] field — REFUSED", (unsigned long)index, (unsigned long)index); return; }
    uint64_t handle = s ? [s gpuResourceID]._impl : 0;
    const NSUInteger fieldOffset = (NSUInteger)foSigned;
    const size_t size = _dst->_b.size;
    if (_dstOffset > size || fieldOffset > size - _dstOffset || 8 > size - _dstOffset - fieldOffset) {
        nvlog("argument encoder: field offset %lu+%lu does not fit %zu bytes — REFUSED", (unsigned long)_dstOffset, (unsigned long)fieldOffset, size); return;
    }
    NSUInteger at = _dstOffset + fieldOffset;
    memcpy((uint8_t *)dstCpu + at, &handle, 8);
    nvtrace("AE samp id %lu -> %p+%lu handle 0x%llx", (unsigned long)index, (__bridge void *)_dst, (unsigned long)at, (unsigned long long)handle);
}
- (void)setSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setSamplerState:s ? s[k] : nil atIndex:r.location + k]; }
- (void)nvmtlPutHandle:(uint64_t)h atIndex:(NSUInteger)index what:(const char *)what {
    void *dstCpu = _dst ? nvmtl_buf_cpu(_dst) : NULL;
    if (!dstCpu) { nvlog("argument encoder: set%s: no argument buffer set (or it is not host-visible)", what); return; }
    const int64_t foSigned = [self nvmtlOffsetAt:index];
    if (foSigned < 0) { nvlog("argument encoder: set%s:atIndex:%lu — this function has no [[id(%lu)]] field — REFUSED", what, (unsigned long)index, (unsigned long)index); return; }
    const size_t size = _dst->_b.size; const NSUInteger fo = (NSUInteger)foSigned;
    if (_dstOffset > size || fo > size - _dstOffset || 8 > size - _dstOffset - fo) {
        nvlog("argument encoder: %s field at %lu+%lu is past the argument buffer (%zu bytes)", what, (unsigned long)_dstOffset, (unsigned long)fo, size); return; }
    memcpy((uint8_t *)dstCpu + _dstOffset + fo, &h, 8);
    nvtrace("AE %s id %lu -> %p+%lu handle 0x%llx", what, (unsigned long)index, (__bridge void *)_dst, (unsigned long)(_dstOffset + fo), (unsigned long long)h);
}
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)p atIndex:(NSUInteger)i { [self nvmtlPutHandle:p ? p.gpuResourceID._impl : 0 atIndex:i what:"RenderPipelineState"]; }
- (void)setRenderPipelineStates:(const id<MTLRenderPipelineState> __unsafe_unretained [])p withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setRenderPipelineState:p ? p[k] : nil atIndex:r.location + k]; }
- (void)setComputePipelineState:(id<MTLComputePipelineState>)p atIndex:(NSUInteger)i { [self nvmtlPutHandle:p ? p.gpuResourceID._impl : 0 atIndex:i what:"ComputePipelineState"]; }
- (void)setComputePipelineStates:(const id<MTLComputePipelineState> __unsafe_unretained [])p withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setComputePipelineState:p ? p[k] : nil atIndex:r.location + k]; }
- (void)setDepthStencilState:(id<MTLDepthStencilState>)s atIndex:(NSUInteger)i { [self nvmtlPutHandle:s ? ((NVMTLDepthStencilState *)s).gpuResourceID._impl : 0 atIndex:i what:"DepthStencilState"]; }
- (void)setDepthStencilStates:(const id<MTLDepthStencilState> __unsafe_unretained [])s withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setDepthStencilState:s ? s[k] : nil atIndex:r.location + k]; }
- (void)setIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)icb atIndex:(NSUInteger)index {
    [self nvmtlPutHandle:icb ? icb.gpuResourceID._impl : 0 atIndex:index what:"IndirectCommandBuffer"];
}
- (void)setIndirectCommandBuffers:(const id<MTLIndirectCommandBuffer> __unsafe_unretained [])b withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setIndirectCommandBuffer:b ? b[k] : nil atIndex:r.location + k]; }
- (void *)constantDataAtIndex:(NSUInteger)index {
    void *dstCpu = _dst ? nvmtl_buf_cpu(_dst) : NULL;
    if (!dstCpu) return NULL;
    const int64_t foSigned = [self nvmtlOffsetAt:index];
    if (foSigned < 0) return NULL;
    const NSUInteger fieldOffset = (NSUInteger)foSigned;
    const size_t size = _dst->_b.size;
    if (_dstOffset >= size || fieldOffset >= size - _dstOffset) return NULL;
    return (uint8_t *)dstCpu + _dstOffset + fieldOffset;
}
@end

extern NSData *nvmtl_compile_library_entry(NSData *, NSString *, NSString *, NSString *, NSString **);
static BOOL nvmtl_mtlb_dynamic(NSData *raw, NSString **nameOut, NSArray<NSString *> **importsOut);
BOOL nvmtl_mtlb_is_dylib(NSData *raw) {
    const uint8_t *b = raw.bytes;
    return raw.length >= 0x58 && !memcmp(b, "MTLB", 4) && b[0x0A] == 2;   // the MTLB file type
}
@implementation NVMTLLibrary
- (MTLLibraryType)type { return nvmtl_mtlb_is_dylib(_raw) ? MTLLibraryTypeDynamic : MTLLibraryTypeExecutable; }
- (NSString *)installName {
    NSString *name = nil;
    if (nvmtl_mtlb_is_dylib(_raw)) nvmtl_mtlb_dynamic(_raw, &name, NULL);
    return name;
}
- (NSData *)nvmtlEntrySpirv:(NSString *)name error:(NSError **)error {
    @synchronized(self) {
        NSData *cached = _compiledFns[name];
        if (cached) return cached;
    }

    NSData *air = _fns[name];
    NSString *stage = _stages[name];
    // <wtl>
    // The library index hands every library made from the same file the same bitcode objects, so the entry's SPIR-V is
    // kept on its bitcode: a library made again (VideoToolbox makes one per transfer) neither hashes nor reads it again.
    NSData *known = air ? objc_getAssociatedObject(air, &gNVMTLEntrySpvAssoc) : nil;
    NSString *ll = (known || nvmtl_fscache_active()) ? nil : _airs[name];
    NSString *why = nil;
    NSData *spv = known ?: nvmtl_compile_library_entry(air, ll, stage, name, &why);
    // </wtl>
    if (!spv) {
        if (error) *error = [NSError errorWithDomain:@"NVMTL" code:3
                                           userInfo:@{NSLocalizedDescriptionKey:why ?: @"entry translation failed"}];
        return nil;
    }
    if (!known && air) objc_setAssociatedObject(air, &gNVMTLEntrySpvAssoc, spv, OBJC_ASSOCIATION_RETAIN);   // <wtl>

    @synchronized(self) {
        NSData *won = _compiledFns[name];
        if (won) return won;
        if (!_compiledFns) _compiledFns = [NSMutableDictionary new];
        _compiledFns[name] = spv;
    }
    return spv;
}
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (id<MTLFunction>)newFunctionWithName:(NSString *)name {
    NSData *air = [_fns objectForKey:name];
    NSString *stage = _stages[name];
    if (!air && !stage && !_airs[name]) { nvlog("library: no function \"%s\" (this library holds %lu, externs %lu)", name.UTF8String, (unsigned long)(_fns.count + _airs.count), (unsigned long)_externs.count); return nil; }
    const uint8_t mtlbTag = nvmtl_lib_mtlb_type_tag(_airs, name);
    if (air && ([stage isEqualToString:@"mesh"] || [stage isEqualToString:@"object"])) {
        NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fname = name; f->_stage = stage;
        f->_airBitcode = air; f->_mtlbTypeTag = mtlbTag; f->_lib = self; return f;
    }
    const uint32_t af = air ? (nvmtl_fscache_active() ? nvmtl_air_bitcode_flags(air) : nvmtl_air_text_flags(_airs[name])) : 0;
    if (air && (af & NVMTL_AIRF_DYLD_TABLE)) {
        nvlog("library: \"%s\" was compiled against a dynamic library - DEFERRED to pipeline creation", name.UTF8String);
        NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fname = name; f->_stage = (stage ?: @"");
        f->_airBitcode = air; f->_airFlags = af; f->_mtlbTypeTag = mtlbTag; f->_lib = self; f->_needsLink = YES; return f;
    }
    if (air && (af & (NVMTL_AIRF_ISECT_TABLE | NVMTL_AIRF_VFT_TABLE))) {
        nvlog("library: \"%s\" takes a function table - DEFERRED to pipeline creation", name.UTF8String);
        NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fname = name; f->_stage = (stage ?: @"");
        f->_airBitcode = air; f->_airFlags = af; f->_mtlbTypeTag = mtlbTag; f->_lib = self; f->_needsLink = YES; return f;
    }
    if (air && nvmtl_fscache_active()) {
        /* True zero-dlopen warm path: attach raw bitcode slice without decoding .ll or loading libLLVM/libnvmtl_translate!
         * SPIR-V is resolved lazily only on a cold PSO miss (or populated from RAM if already compiled). */
        NSData *ramSpv = nil;
        @synchronized(self) { ramSpv = _compiledFns[name]; }
        if (!ramSpv) ramSpv = objc_getAssociatedObject(air, &gNVMTLEntrySpvAssoc);
        NVMTLFunction *f = [NVMTLFunction new];
        f->_spirv = ramSpv;
        f->_fname = name;
        f->_stage = (stage ?: @"");
        f->_airBitcode = air;
        f->_airFlags = af;
        f->_mtlbTypeTag = mtlbTag;
        f->_lib = self;
        return f;
    }
    NSData *spv = air;
    if (spv) { NSError *te = nil; NSData *es = [self nvmtlEntrySpirv:name error:&te];
        if (!es && _airs[name] && nvmtl_needs_visible_link(_airs[name], te.localizedDescription)) {
            nvlog("library: \"%s\" calls a visible function (by reference or table) - DEFERRED to pipeline creation", name.UTF8String);
            NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fname = name; f->_stage = (stage ?: @"");
            f->_air = _airs[name]; f->_airBitcode = air; f->_airFlags = af; f->_mtlbTypeTag = mtlbTag; f->_lib = self; f->_needsLink = YES; return f;
        }
        if (!es && _airs[name] && ([te.localizedDescription rangeOfString:@"`air.constant`"].location != NSNotFound || [name hasPrefix:@"__entry_"])) {
            nvlog("library: \"%s\" has a by-value (air.constant) parameter - DEFERRED to newFunctionWithPluginData (OpenCL via AMOGL)", name.UTF8String);
            NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fname = name; f->_stage = (stage ?: @"kernel");
            f->_air = _airs[name]; f->_airBitcode = air; f->_airFlags = af; f->_mtlbTypeTag = mtlbTag; f->_lib = self; return f;
        }
        spv = es; if (!spv) return nil; }
    NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = spv; f->_fname = name; f->_stage = (stage ?: @"");
    f->_airBitcode = air; f->_airFlags = af; f->_mtlbTypeTag = mtlbTag;
    if (!nvmtl_fscache_active()) f->_air = _airs[name];
    f->_lib = self; return f;
}
static size_t nvmtl_fc_width(NSUInteger dataType)
{
    const struct { NSUInteger base; size_t bytes; } families[] = {
        {MTLDataTypeFloat,4},{MTLDataTypeHalf,2},{MTLDataTypeInt,4},{MTLDataTypeUInt,4},
        {MTLDataTypeShort,2},{MTLDataTypeUShort,2},{MTLDataTypeChar,1},{MTLDataTypeUChar,1},
        {MTLDataTypeBool,1},{MTLDataTypeLong,8},{MTLDataTypeULong,8}};
    for(size_t i=0;i<sizeof(families)/sizeof(families[0]);i++)
        if(dataType>=families[i].base && dataType<=families[i].base+3)
            return families[i].bytes*(dataType-families[i].base+1);
    switch (dataType) {
        case MTLDataTypeBool:  case MTLDataTypeChar:  case MTLDataTypeUChar:  return 1;
        case MTLDataTypeShort: case MTLDataTypeUShort: case MTLDataTypeHalf:  return 2;
        case MTLDataTypeInt:   case MTLDataTypeUInt:  case MTLDataTypeFloat:  return 4;
        case MTLDataTypeLong:  case MTLDataTypeULong:                          return 8;
        default: return 0;
    }
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)cv error:(NSError **)error {
    if (error) *error = nil;
    NSData *spv = [_fns objectForKey:name];
    if (!spv && ([_stages[name] isEqualToString:@"visible"] || _airs[name])) {
        if (cv) {
            nvlog("library: visible function \"%s\" asked with constant values — carried on the function",
                  name.UTF8String);
            SEL sel = NSSelectorFromString(@"newIndexedConstantArray");
            NSArray *vals = [cv respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(cv, sel) : nil;
            SEL namedSel = NSSelectorFromString(@"newNamedConstantArray");
            NSArray *named = [cv respondsToSelector:namedSel] ? ((id (*)(id, SEL))objc_msgSend)(cv, namedSel) : nil;
            if (named.count) {
                NSString *air = _airs[name];
                if (air) {
                NSMutableDictionary *indices = [NSMutableDictionary new];
                for (NSDictionary *m in nvmtl_air_fc_rows(air, NULL))
                    indices[m[@"name"]] = m[@"index"];
                MTLFunctionConstantValues *merged = [MTLFunctionConstantValues new];
                for (id v in named) {
                    Ivar ni = class_getInstanceVariable([v class], "_name"), ti = class_getInstanceVariable([v class], "_dataType"), di = class_getInstanceVariable([v class], "_data");
                    if (!ni || !ti || !di) continue;
                    NSString *key = object_getIvar(v, ni); NSNumber *index = indices[key];
                    if (!index) continue;
                    const uint8_t *base = (const uint8_t *)(__bridge void *)v;
                    NSUInteger type = *(const NSUInteger *)(base + ivar_getOffset(ti));
                    const void *data = *(const void *const *)(base + ivar_getOffset(di));
                    if (!data || !nvmtl_fc_width(type)) continue;
                    [merged setConstantValue:data type:type atIndex:index.unsignedIntegerValue];
                }
                for (id v in vals) {
                    Ivar ii = class_getInstanceVariable([v class], "_index"), ti = class_getInstanceVariable([v class], "_dataType"), di = class_getInstanceVariable([v class], "_data");
                    if (!ii || !ti || !di) continue;
                    const uint8_t *base = (const uint8_t *)(__bridge void *)v;
                    [merged setConstantValue:*(const void *const *)(base + ivar_getOffset(di)) type:*(const NSUInteger *)(base + ivar_getOffset(ti)) atIndex:*(const NSUInteger *)(base + ivar_getOffset(ii))];
                }
                vals = ((id (*)(id, SEL))objc_msgSend)(merged, sel);
                }
            }
            NSMutableDictionary *vfc = [NSMutableDictionary new];
            for (id v in vals) {
                Ivar ii = class_getInstanceVariable([v class], "_index"), it = class_getInstanceVariable([v class], "_dataType"), id_ = class_getInstanceVariable([v class], "_data");
                if (!ii || !it || !id_) continue;
                const uint8_t *base = (const uint8_t *)(__bridge void *)v;
                NSUInteger index = *(const NSUInteger *)(base + ivar_getOffset(ii));
                NSUInteger dtype = *(const NSUInteger *)(base + ivar_getOffset(it));
                const uint8_t *data = *(const uint8_t *const *)(base + ivar_getOffset(id_));
                size_t w = nvmtl_fc_width(dtype);
                if (!w || !data) continue;
                NSMutableArray *bytes = [NSMutableArray new];
                for (size_t j = 0; j < w; j++) [bytes addObject:@(data[j])];
                vfc[[@(index) stringValue]] = bytes;
            }
            NVMTLFunction *vf = (NVMTLFunction *)[self newFunctionWithName:name];
            if ([vf isKindOfClass:[NVMTLFunction class]]) {
                vf->_fcv = cv;
                if (vfc.count) vf->_fc = [vfc copy];
            }
            return vf;
        }
        return [self newFunctionWithName:name];
    }
    if (!spv) { nvlog("library: no function \"%s\" (this library holds %lu, externs %lu)", name.UTF8String,
                      (unsigned long)(_fns.count + _airs.count), (unsigned long)_externs.count);
        if (error) *error = [NSError errorWithDomain:@"NVMTL" code:1 userInfo:@{NSLocalizedDescriptionKey: @"no such function"}];
        return nil; }
    NSArray *vals = nil;
    SEL sel = NSSelectorFromString(@"newIndexedConstantArray");
    if (cv && [cv respondsToSelector:sel]) vals = ((id (*)(id, SEL))objc_msgSend)(cv, sel);
    SEL namedSel=NSSelectorFromString(@"newNamedConstantArray");
    NSArray *named=(cv && [cv respondsToSelector:namedSel]) ? ((id(*)(id,SEL))objc_msgSend)(cv,namedSel) : nil;
    if(named.count) {
        NSString *air=_airs[name];
        if(!air){if(error)*error=[NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey:@"named constants require retained AIR"}];return nil;}
        NSMutableDictionary *indices=[NSMutableDictionary new];
        for (NSDictionary *m in nvmtl_air_fc_rows(air, NULL))
            indices[m[@"name"]] = m[@"index"];
        MTLFunctionConstantValues *merged=[MTLFunctionConstantValues new];
        NSUInteger applied=0;
        for(id v in named) {
            Ivar ni=class_getInstanceVariable([v class],"_name"),ti=class_getInstanceVariable([v class],"_dataType"),di=class_getInstanceVariable([v class],"_data");
            if(!ni || !ti || !di){if(error)*error=[NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey:@"unrecognized named-constant representation"}];return nil;}
            NSString *key=object_getIvar(v,ni);NSNumber *index=indices[key];
            if(!index)continue;
            const uint8_t *base=(const uint8_t *)(__bridge void *)v;
            NSUInteger type=*(const NSUInteger *)(base+ivar_getOffset(ti));
            const void *data=*(const void *const *)(base+ivar_getOffset(di));
            if(!data || !nvmtl_fc_width(type)){if(error)*error=[NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey:@"unsupported named-constant type"}];return nil;}
            [merged setConstantValue:data type:type atIndex:index.unsignedIntegerValue];applied++;
        }
        for(id v in vals) {
            Ivar ii=class_getInstanceVariable([v class],"_index"),ti=class_getInstanceVariable([v class],"_dataType"),di=class_getInstanceVariable([v class],"_data");
            if(!ii || !ti || !di){if(error)*error=[NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey:@"unrecognized indexed-constant representation"}];return nil;}
            const uint8_t *base=(const uint8_t *)(__bridge void *)v;
            [merged setConstantValue:*(const void *const *)(base+ivar_getOffset(di)) type:*(const NSUInteger *)(base+ivar_getOffset(ti)) atIndex:*(const NSUInteger *)(base+ivar_getOffset(ii))];
        }
        vals=((id(*)(id,SEL))objc_msgSend)(merged,sel);
        nvlog("named constants: %s applied %lu of %lu, merged %lu",name.UTF8String,(unsigned long)applied,(unsigned long)named.count,(unsigned long)vals.count);
    }
    if (vals.count == 0 && ([_stages[name] isEqualToString:@"mesh"] || [_stages[name] isEqualToString:@"object"]) && _airs[name]) {
        nvlog("newFunctionWithName:constantValues: \"%s\" is a %s function - %zu constant(s) DEFERRED to the mesh pipeline",
              name.UTF8String, [_stages[name] UTF8String], (size_t)0);
        if (error) *error = nil;
        NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fc = nil; f->_fname = name; f->_stage = _stages[name];
        f->_air = _airs[name]; f->_lib = self; f->_fcv = cv; return f;
    }
    if (vals.count == 0) {
        if (nvmtl_fscache_active()) {
            NVMTLFunction *f0 = (NVMTLFunction *)[self newFunctionWithName:name];
            if (f0) f0->_fcv = cv;
            return f0;
        }
        spv = [self nvmtlEntrySpirv:name error:error]; if (!spv) return nil;
        NVMTLFunction *f0 = [NVMTLFunction new];
        f0->_spirv = spv; f0->_fname = name; f0->_stage = (_stages[name] ?: @""); f0->_air = _airs[name]; f0->_airBitcode = [_fns objectForKey:name]; f0->_lib = self; f0->_fcv = cv;
        nvlog("newFunctionWithName:constantValues: \"%s\" - no constants, unspecialized module (%lu B)",
              name.UTF8String, (unsigned long)spv.length);
        return f0;
    }
    NSUInteger capacity = vals.count;
        __attribute__((objc_precise_lifetime)) NSMutableData *packed = nvmtl_fc_storage(capacity);
        uint32_t *idx = packed.mutableBytes, *sz = idx ? idx + capacity : NULL;
        const uint8_t **pay = sz ? (const uint8_t **)(sz + capacity) : NULL;
        (void)pay; size_t n = 0;
    if (!packed) { if(error)*error=[NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey:@"function constant storage allocation failed"}]; return nil; }
    for (id v in vals) {
        Ivar ii = class_getInstanceVariable([v class], "_index");
        Ivar it = class_getInstanceVariable([v class], "_dataType");
        Ivar id_ = class_getInstanceVariable([v class], "_data");
        if (!ii || !it || !id_) { nvlog("function constants: MTLIndexedConstantValue has no _index/_dataType/_data"); vals = nil; break; }
        const uint8_t *base = (const uint8_t *)(__bridge void *)v;
        NSUInteger index = *(const NSUInteger *)(base + ivar_getOffset(ii));
        NSUInteger dtype = *(const NSUInteger *)(base + ivar_getOffset(it));
        const uint8_t *data = *(const uint8_t *const *)(base + ivar_getOffset(id_));
        size_t w = nvmtl_fc_width(dtype);
        if (!w || !data) { nvlog("function constants: index %lu has data type %lu, which this driver does not encode", (unsigned long)index, (unsigned long)dtype);
            if (error) *error = [NSError errorWithDomain:@"NVMTL" code:2 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"function constant %lu: unsupported data type %lu", (unsigned long)index, (unsigned long)dtype]}];
            return nil; }
        idx[n] = (uint32_t)index; sz[n] = (uint32_t)w; pay[n] = data; n++;
    }
    NSString *e = nil;
    NSMutableDictionary *constants=[NSMutableDictionary new];
    for(size_t k=0;k<n;k++){NSMutableArray *bytes=[NSMutableArray new];for(uint32_t j=0;j<sz[k];j++)[bytes addObject:@(pay[k][j])];constants[[@(idx[k]) stringValue]]=bytes;}
    if (([_stages[name] isEqualToString:@"mesh"] || [_stages[name] isEqualToString:@"object"]) && _airs[name]) {
        nvlog("newFunctionWithName:constantValues: \"%s\" is a %s function - %zu constant(s) DEFERRED to the mesh pipeline",
              name.UTF8String, [_stages[name] UTF8String], n);
        if (error) *error = nil;
        NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fc = [constants copy]; f->_fname = name; f->_stage = _stages[name];
        f->_air = _airs[name]; f->_lib = self; f->_fcv = cv; return f;
    }
    if (nvmtl_fscache_active()) {
        NVMTLFunction *f = [NVMTLFunction new];
        f->_spirv = nil;
        f->_fc = [constants copy];
        f->_fname = name;
        f->_stage = (_stages[name] ?: @"");
        f->_airBitcode = spv;
        f->_airFlags = nvmtl_air_bitcode_flags(spv);
        f->_mtlbTypeTag = nvmtl_lib_mtlb_type_tag(_airs, name);
        f->_lib = self;
        f->_fcv = cv;
        if (f->_airFlags & (NVMTL_AIRF_DYLD_TABLE | NVMTL_AIRF_ISECT_TABLE | NVMTL_AIRF_VFT_TABLE)) f->_needsLink = YES;
        return f;
    }
    nvmtl_fc_expect_link(1);
    NSData *spec = nvmtl_translate_with_fc_cached(_airs[name], _stages[name], name, constants, idx, sz, pay, n, &e);
    nvmtl_fc_expect_link(0);
    if (!spec && _airs[name] && nvmtl_needs_visible_link(_airs[name], e)) {
        nvlog("newFunctionWithName:constantValues: \"%s\" has visible-function references - DEFERRED to pipeline creation (%zu constant(s))", name.UTF8String, n);
        if (error) *error = nil;
        NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = nil; f->_fc = [constants copy]; f->_fname = name; f->_stage = (_stages[name] ?: @"");
        f->_air = _airs[name]; f->_airBitcode = spv; f->_lib = self; f->_fcv = cv; f->_needsLink = YES; return f;
    }
    if (!spec) {
        nvlog("newFunctionWithName:constantValues: \"%s\" — %s", name.UTF8String, e.UTF8String ?: "specialization failed");
        if (error) *error = [NSError errorWithDomain:@"NVMTL" code:3 userInfo:@{NSLocalizedDescriptionKey: e ?: @"specialization failed"}];
        return nil;
    }
    nvlog("newFunctionWithName:constantValues: \"%s\" specialized with %zu constant(s)", name.UTF8String, n);
    NVMTLFunction *f = [NVMTLFunction new]; f->_spirv = spec; f->_fc = [constants copy]; f->_fname = name; f->_stage = (_stages[name] ?: @""); f->_air = _airs[name]; f->_airBitcode = spv; f->_lib = self; f->_fcv = cv; return f;
}
- (void)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)cv
          completionHandler:(void (^)(id<MTLFunction>, NSError *))handler {
    if (!handler) return;
    NSString *nameCopy = [name copy];
    MTLFunctionConstantValues *cvCopy = [cv copy];
    void (^hCopy)(id<MTLFunction>, NSError *) = [handler copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *err = nil;
        id<MTLFunction> f = [self newFunctionWithName:nameCopy constantValues:cvCopy error:&err];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ hCopy(f, err); });
    }}];
}
- (id<MTLFunction>)newFunctionWithDescriptor:(id)desc error:(NSError **)error {
    if (error) *error = nil;
    if (!desc) {
        if (error) *error = [NSError errorWithDomain:@"NVMTL" code:1
                             userInfo:@{NSLocalizedDescriptionKey: @"newFunctionWithDescriptor: nil descriptor"}];
        nvlog("newFunctionWithDescriptor: nil descriptor");
        return nil;
    }
    NSString *name = [desc respondsToSelector:@selector(name)] ? [desc name] : nil;
    NSString *spec = [desc respondsToSelector:@selector(specializedName)] ? [desc specializedName] : nil;
    id cv = [desc respondsToSelector:@selector(constantValues)] ? [desc constantValues] : nil;
    if (![name isKindOfClass:[NSString class]] || !name.length) {
        if (error) *error = [NSError errorWithDomain:@"NVMTL" code:2
                             userInfo:@{NSLocalizedDescriptionKey: @"newFunctionWithDescriptor: descriptor has no name"}];
        nvlog("newFunctionWithDescriptor: %s has no usable name", object_getClassName(desc));
        return nil;
    }
    nvlog("newFunctionWithDescriptor: \"%s\"%s%s%s", name.UTF8String,
          spec.length ? " specializedName \"" : "", spec.length ? spec.UTF8String : "", spec.length ? "\"" : "");
    id<MTLFunction> f = cv ? [self newFunctionWithName:name constantValues:(MTLFunctionConstantValues *)cv error:error]
                           : [self newFunctionWithName:name];
    if ([(id)f isKindOfClass:[NVMTLFunction class]]) {
        NVMTLFunction *nf = (NVMTLFunction *)f;
        if (spec.length) { nf->_specName = [spec copy]; nf->_stageKeyValid = NO; }
        NSArray *archives = [desc respondsToSelector:@selector(binaryArchives)] ? [desc binaryArchives] : nil;
        if (archives.count && !nf->_spirv.length) {
            uint8_t sk[32];
            NSData *arcSpv = nil;
            if (nvmtl_fn_stage_key(nf, sk) && nvmtl_archive_fetch_function_spv(archives, sk, &arcSpv) && arcSpv.length)
                nf->_spirv = arcSpv;
        }
        nf->_options = [desc respondsToSelector:@selector(options)] ? [(MTLFunctionDescriptor *)desc options] : MTLFunctionOptionNone;
        if ((nf->_options & (1u << 2)) && archives.count && !nvmtl_archive_lists(archives, nvmtl_archive_function_key(nf))) {   // MTLFunctionOptionFailOnBinaryArchiveMiss
            if (error) *error = nvmtl_archive_miss_error([NSString stringWithFormat:@"function \"%@\"", name]);
            return nil;
        }
    }
    if (cv) return f;
    if (!f && error)
        *error = [NSError errorWithDomain:@"NVMTL" code:3
                  userInfo:@{NSLocalizedDescriptionKey:
                             [NSString stringWithFormat:@"this library has no function named %@", name]}];
    return f;
}
- (void)newFunctionWithDescriptor:(id)desc completionHandler:(void (^)(id<MTLFunction>, NSError *))handler {
    if (!handler) return;
    id descCopy = [desc respondsToSelector:@selector(copyWithZone:)] ? [desc copy] : desc;
    void (^hCopy)(id<MTLFunction>, NSError *) = [handler copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *err = nil;
        id<MTLFunction> f = [self newFunctionWithDescriptor:descCopy error:&err];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ hCopy(f, err); });
    }}];
}
- (id<MTLFunction>)newIntersectionFunctionWithDescriptor:(MTLIntersectionFunctionDescriptor *)desc error:(NSError **)error { return [self newFunctionWithDescriptor:desc error:error]; }
- (void)newIntersectionFunctionWithDescriptor:(MTLIntersectionFunctionDescriptor *)desc completionHandler:(void (^)(id<MTLFunction>, NSError *))handler {
    [self newFunctionWithDescriptor:desc completionHandler:handler]; }
- (NSArray<NSString *> *)externFunctionNames {
    NSSet<NSString *> *x = nvmtl_mtlb_extern_names(_raw);
    return x.count ? x.allObjects : (_externs ?: @[]);
}

- (NSArray<NSString *> *)functionNames {
    NSMutableSet<NSString *> *s = [NSMutableSet setWithArray:_fns.allKeys];
    [s addObjectsFromArray:_airs.allKeys];
    [s minusSet:nvmtl_mtlb_extern_names(_raw)];
    return s.allObjects;
}

- (id)newExternFunctionWithName:(NSString *)name {
    if (![nvmtl_mtlb_extern_names(_raw) containsObject:name]) {
        nvlog("newExternFunctionWithName: \"%s\" is not an extern function of this library (%lu are)", name.UTF8String,
              (unsigned long)nvmtl_mtlb_extern_names(_raw).count);
        return nil;
    }
    id twin;
    @synchronized (self) { twin = [(id)gNVMTLMainDevice nvmtlAppleTwinOf:self]; }
    id f = [twin respondsToSelector:@selector(newExternFunctionWithName:)] ? [twin newExternFunctionWithName:name] : nil;
    if (!f) nvlog("newExternFunctionWithName: \"%s\" - the Apple twin %s it; answering nil (CI reports the kernel missing)",
                  name.UTF8String, twin ? "refused" : "could not be built for");
    return f;
}
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)err {
    if (err) *err = nil;
    if (!url || !_raw.length) {
        if (err) *err = [NSError errorWithDomain:MTLLibraryErrorDomain code:MTLLibraryErrorInternal
                                        userInfo:@{NSLocalizedDescriptionKey: @"serializeToURL: library has no serializable bytes"}];
        return NO;
    }
    return [_raw writeToURL:url options:NSDataWritingAtomic error:err];
}
@end

#define NVMTL_RESID_PIPE (1ull << 61)
static NSMapTable<NSNumber *, id> *gResidObj;   // weak objects: what an indirect command that a shader wrote names by its id
static os_unfair_lock gResidObjLock = OS_UNFAIR_LOCK_INIT;
static uint64_t nvmtl_resid_pipe(id o, uint64_t *slot) {
    static uint64_t seq;
    @synchronized (o) {
        if (!*slot) {
            const uint64_t id_ = __atomic_add_fetch(&seq, 1, __ATOMIC_RELAXED) | NVMTL_RESID_PIPE;
            os_unfair_lock_lock(&gResidObjLock);
            if (!gResidObj) gResidObj = [NSMapTable strongToWeakObjectsMapTable];
            [gResidObj setObject:o forKey:@(id_)];
            os_unfair_lock_unlock(&gResidObjLock);
            *slot = id_;
        }
    }
    return *slot;
}
static id nvmtl_resid_object(uint64_t id_) {
    os_unfair_lock_lock(&gResidObjLock);
    id o = [gResidObj objectForKey:@(id_)];
    os_unfair_lock_unlock(&gResidObjLock);
    return o;
}
static uint64_t nvmtl_pipe_unique_id(uint64_t *slot) {
    static _Atomic uint64_t seq;
    uint64_t v = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    if (!v) {
        uint64_t next = atomic_fetch_add_explicit(&seq, 1, memory_order_relaxed) + 1;
        if (__atomic_compare_exchange_n(slot, &v, next, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) v = next;
    }
    return v;
}

#pragma mark - pipeline state
@implementation NVMTLRenderPipelineState
- (void)dealloc { nvmtl_vk_pipeline_destroy(&_p); }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { return 1024; }
- (NSUInteger)threadExecutionWidth { return 32; }
- (BOOL)threadgroupSizeMatchesTileSize { return NO; }
- (NSString *)label { return _descriptor.label; }
- (BOOL)supportIndirectCommandBuffers { return _descriptor.supportIndirectCommandBuffers; }
- (MTLResourceID)gpuResourceID {
    MTLResourceID r; r._impl = _descriptor.supportIndirectCommandBuffers ? nvmtl_resid_pipe(self, &_resid) : 0; return r; }
- (NSUInteger)allocatedSize { return _p.pipe ? 4096u : 0u; }
- (NSUInteger)uniqueIdentifier { return (NSUInteger)nvmtl_pipe_unique_id(&_uniqueId); }
- (NSUInteger)imageblockSampleLength { return 0; }
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)d { return 0; }
- (MTLShaderValidation)shaderValidation { return MTLShaderValidationDisabled; }
@end

#pragma mark - encoder
NVMTL_BORROWED static void nvmtl_retain_resource(NVMTLCommandBuffer *cb, id resource) {
    if (!resource) return;
    if (!cb->_resources) cb->_resources = [NVMTLResSet new];
    nvmtl_resset_add((NVMTLResSet *)cb->_resources, resource);
}
static void nvmtl_retain_heaps(NVMTLCommandBuffer *cb, const id<MTLHeap> __unsafe_unretained *hs, NSUInteger n) {
    if (cb && hs) for (NSUInteger i = 0; i < n; i++) {
        NVMTLHeap *h = (NVMTLHeap *)hs[i];
        if (!h || [cb->_resources member:h]) continue;
        NVMTLHeapUse *u = [NVMTLHeapUse new]; u->_heap = h;
        os_unfair_lock_lock(&h->_fl);
        if (!h->_uses) h->_uses = [NSHashTable weakObjectsHashTable];
        [h->_uses addObject:u];
        os_unfair_lock_unlock(&h->_fl);
        nvmtl_retain_resource(cb, u); nvmtl_retain_resource(cb, h);
    }
}
// Snapshot under the heap lock, then prepare outside it. Lifetime is per command
// buffer, but every encoder needs to prepare the resources again.
static void nvmtl_use_heaps(NVMTLCommandBuffer *cb, const id<MTLHeap> __unsafe_unretained *heaps, NSUInteger n,
                            id<MTLCommandEncoder> encoder) {
    nvmtl_retain_heaps(cb, heaps, n);
    if (!cb || !heaps || !nvmtl_vk_heap_written()) return;
    for (NSUInteger i = 0; i < n; ++i) {
        NVMTLHeap *h = (NVMTLHeap *)heaps[i];
        if (!h) continue;
        os_unfair_lock_lock(&h->_buffersLock);
        NSArray *textures = h->_heapTextures.allObjects;
        os_unfair_lock_unlock(&h->_buffersLock);
        for (NVMTLTexture *t in textures)
            [(id)encoder useResource:t usage:MTLResourceUsageRead | MTLResourceUsageWrite];
    }
}
/* A residency set declares its heaps for every command buffer that can use the set: what the app frees in them stays until those complete. */
static void nvmtl_retain_set_heaps(NVMTLCommandBuffer *cb, id<MTLResidencySet> r) {
    if (![r isKindOfClass:[NVMTLResidencySet class]]) return;
    NVMTLResidencySet *s = (NVMTLResidencySet *)r;
    NSArray *heaps = nil;
    @synchronized (s) { if (s->_heaps.count) heaps = [s->_heaps copy]; }
    for (id<MTLHeap> h in heaps) { id<MTLHeap> __unsafe_unretained one = h; nvmtl_retain_heaps(cb, &one, 1); }
}
void nvmtl_retain_queue_sets(NVMTLCommandBuffer *cb) {
    NVMTLCommandQueue *q = cb->_queue;
    if (!q) return;
    NSArray *sets = nil;
    @synchronized (q) { if (q->_sets.count) sets = [q->_sets copy]; }
    for (NVMTLResidencySet *r in sets) nvmtl_retain_set_heaps(cb, r);
}
// For a resource that is known not to be a texture view: no class check.
static inline void nvmtl_retain_write_object(__unsafe_unretained NVMTLCommandBuffer *cb, __unsafe_unretained id resource) {
    if (!cb || !resource) return;
    if (!cb->_writeResources) {
        cb->_writeResources = [NVMTLResSet new];
        cb->_writeResources->_tracksWrites = YES;
    }
    __unsafe_unretained NVMTLResSet *writes = cb->_writeResources;
    nvmtl_resset_add(writes, resource);
}
NVMTL_BORROWED static void nvmtl_retain_write(NVMTLCommandBuffer *cb, id resource) {
    if (!cb || !resource) return;
    __unsafe_unretained id kept = resource;
    if ([resource isKindOfClass:[NVMTLTexture class]]) {
        __unsafe_unretained NVMTLTexture *t = (NVMTLTexture *)resource;
        if (t->_parent) kept = t->_parent;
    }
    nvmtl_retain_write_object(cb, kept);
}

@implementation NVMTLCounter
- (NSString *)name { return MTLCommonCounterTimestamp; }
@end
@implementation NVMTLCounterSet
- (NSString *)name { return MTLCommonCounterSetTimestamp; }
- (NSArray *)counters { return _counters; }
@end
id<MTLCounterSet> nvmtl_timestamp_counter_set(void)
{
    static NVMTLCounterSet *set; static dispatch_once_t once;
    dispatch_once(&once, ^{ NVMTLCounterSet *s = [NVMTLCounterSet new]; s->_counters = @[[NVMTLCounter new]]; set = s; });
    return set;
}
@implementation NVMTLCounterSampleBuffer
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label ?: @""; }
- (NSUInteger)sampleCount { return _count; }
- (NSData *)resolveCounterRange:(NSRange)r {
    if (!r.length || r.location > _count || r.length > _count - r.location) {
        nvlog("resolveCounterRange: %lu+%lu is outside this buffer's %lu samples - nil", (unsigned long)r.location, (unsigned long)r.length, (unsigned long)_count);
        return nil;
    }
    NSMutableData *d = [NSMutableData dataWithLength:r.length * 8];
    if (nvmtl_vk_ts_read(_pool, (uint32_t)r.location, (uint32_t)r.length, d.mutableBytes)) { nvlog("resolveCounterRange: read FAILED - nil"); return nil; }
    return d;
}
- (void)dealloc { nvmtl_vk_ts_pool_destroy(_pool); _pool = NULL; }
@end
static void nvmtl_counter_recording_failed(NVMTLCommandBuffer *cb)
{
    cb->_c.counter_error = 1;
    [cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain
        code:MTLCommandBufferErrorInternal userInfo:@{NSLocalizedDescriptionKey:@"Counter recording failed"}]];
}
static void nvmtl_sample_counter(NVMTLCommandBuffer *cb, id sb, NSUInteger i, id who, BOOL barrier)
{
    static int said_foreign, said_range, said_fail;
    if (![sb isKindOfClass:[NVMTLCounterSampleBuffer class]]) {
        if (said_foreign++ < 4) nvlog("%s sampleCountersInBuffer: %s is not a sample buffer this device made - not sampled", object_getClassName(who), sb ? object_getClassName(sb) : "nil");
        nvmtl_counter_recording_failed(cb); return;
    }
    NVMTLCounterSampleBuffer *b = sb;
    if (i >= b->_count) {
        if (said_range++ < 4) nvlog("%s sampleCountersInBuffer: index %lu is past the buffer's %lu samples - not sampled", object_getClassName(who), (unsigned long)i, (unsigned long)b->_count);
        nvmtl_counter_recording_failed(cb); return;
    }
    if (!cb->_resources) cb->_resources = [NVMTLResSet new];
    [cb->_resources addObject:b];
    if (nvmtl_vk_cmd_ts_write(&cb->_c, b->_pool, (uint32_t)i, barrier)) {
        nvmtl_counter_recording_failed(cb);
        if (said_fail++ < 4) nvlog("%s sampleCountersInBuffer: index %lu - recording failed", object_getClassName(who), (unsigned long)i);
    }
}

unsigned nvmtl_apps1_resolve_miss, nvmtl_apps1_resolve_extra, nvmtl_apps1_ds_resolve_miss;
@interface NVMTLRenderCommandEncoder () { unsigned _groupDepth, _dumpDepth; NSString *_dumpName; BOOL _dumpPso; id _dumpTex[64]; }
- (void)nvmtlDumpBoundFragmentBuffers;
@end
@interface NVMTLRenderCommandEncoder ()
- (void)nvmtlPrepareTexture:(NVMTLTexture *)t;
- (void)nvmtlReadsTarget:(NVMTLTexture *)t;
@end
static void nvmtl_icb_used(NVMTLCommandBuffer *cb, NVMTLIndirectCommandBuffer *b, NSRange r);
@implementation NVMTLRenderCommandEncoder
- (NSUInteger)tileWidth { return 0; }
- (NSUInteger)tileHeight { return 0; }
- (unsigned long long)globalTraceObjectID { return nvmtl_global_trace_id(self); }
static NSMutableDictionary *g_sampvar; static pthread_mutex_t g_sampvar_lock = PTHREAD_MUTEX_INITIALIZER;
extern unsigned char *CC_SHA256(const void *data, uint32_t len, unsigned char *md);
static char kNVMTLSampvarAir;
static NSString *nvmtl_air_digest(NVMTLFunction *f) {
    if (!f) return @"-";
    NSString *h = objc_getAssociatedObject(f, &kNVMTLSampvarAir); if (h) return h;
    unsigned char md[32];
    if (!nvmtl_fn_bitcode_hash(f, md)) {
        NSString *ll = nvmtl_fn_air(f);
        NSData *u = [ll dataUsingEncoding:NSUTF8StringEncoding];
        CC_SHA256(u.bytes, (uint32_t)u.length, md);
    }
    NSMutableString *x = [NSMutableString stringWithCapacity:64]; for (int i = 0; i < 32; i++) [x appendFormat:@"%02x", md[i]];
    objc_setAssociatedObject(f, &kNVMTLSampvarAir, x, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return x;
}
static NSString *nvmtl_sampvar_key(MTLRenderPipelineDescriptor *d, NVMTLFunction *vf, NVMTLFunction *ff, NSData *skey) {
    static int off = -1; if (off < 0) off = getenv("NVMTL_NO_SAMPVAR") != NULL;
    if (off || !d || !vf) return nil;
    if (!vf->_air && !vf->_airBitcode.length && !vf->_lib) return nil;
    if (ff && !ff->_air && !ff->_airBitcode.length && !ff->_lib) return nil;
    MTLRenderPipelineDescriptor *c = [d copy]; c.vertexFunction = nil; c.fragmentFunction = nil; c.label = @"";
    for (MTLLinkedFunctions *lf in @[c.vertexLinkedFunctions ?: (id)[NSNull null], c.fragmentLinkedFunctions ?: (id)[NSNull null]]) {
        if ((id)lf == [NSNull null]) continue;
        if (lf.functions.count || lf.binaryFunctions.count || lf.groups.count || lf.privateFunctions.count) return nil;
    }
    NSString *ds = c.description; NSRange nl = [ds rangeOfString:@"\n"];
    if (nl.location != NSNotFound) ds = [ds substringFromIndex:nl.location];
    static NSRegularExpression *addr; static dispatch_once_t once;
    dispatch_once(&once, ^{ addr = [NSRegularExpression regularExpressionWithPattern:@"0x[0-9a-fA-F]+" options:0 error:NULL]; });
    ds = [addr stringByReplacingMatchesInString:ds options:0 range:NSMakeRange(0, ds.length) withTemplate:@"@"];
    if (d.vertexDescriptor) {
        NSMutableString *layout = [NSMutableString string];
        nvk_vertex_input vin = {0};
        if (!nvmtl_vertex_layout(d.vertexDescriptor, &vin, layout)) return nil;
        ds = [ds stringByAppendingString:layout];
    }
    if (nvmtl_logic_operation_enabled(d)) ds = [ds stringByAppendingFormat:@"|logic=%lu", (unsigned long)d.logicOperation];
    if (nvmtl_samples_off(d)) ds = [ds stringByAppendingFormat:@"|off=%x", nvmtl_samples_off(d)];
    NSString *sk = [[NSString alloc] initWithData:skey encoding:NSUTF8StringEncoding] ?: @"";
    return [NSString stringWithFormat:@"%@|%@|%@|%@||%@|%@|%@|%@||%@||%@", nvmtl_air_digest(vf), vf->_fname, vf->_stage, vf->_fc ?: @{},
            nvmtl_air_digest(ff), ff ? ff->_fname : @"", ff ? ff->_stage : @"", ff ? (ff->_fc ?: @{}) : @{}, sk, ds];
}
static id nvmtl_sampvar_get(NSString *k) {
    if (!k) return nil;
    pthread_mutex_lock(&g_sampvar_lock); id e = g_sampvar[k]; pthread_mutex_unlock(&g_sampvar_lock);
    if (e) nvlog("sampvar: device cache HIT - a new pipeline state of the same shaders + samplers + descriptor reuses its variant");
    return e;
}
static void nvmtl_sampvar_put(NSString *k, id ps, NVMTLFunction *vf, NVMTLFunction *ff) {
    if (!k || !ps) return;
    pthread_mutex_lock(&g_sampvar_lock);
    if (!g_sampvar) g_sampvar = [NSMutableDictionary new];
    if (g_sampvar.count >= 1024) { [g_sampvar removeAllObjects]; nvlog("sampvar: device cache reached 1024 variants - cleared"); }
    g_sampvar[k] = ps;
    pthread_mutex_unlock(&g_sampvar_lock);
}
/* A pipeline that came from the shader store never translated its function, so nobody has noticed yet that it calls visible functions. */
BOOL nvmtl_fn_must_link(NVMTLFunction *fn) {
    if (fn && !fn->_isLinked && !fn->_needsLink && !fn->_spirv.length) (void)nvmtl_fn_ensure_spirv(fn, NULL);
    return fn && fn->_needsLink;
}
/* The pipeline of `base` with the states of its samplers built in (vS and fS, normalised; skey is the two as JSON). svPsoKey: its key in the
 * shader store, or NULL. Used where the program draws, and by NVMTLRecipe.m ahead of that: whoever comes second waits for the first. */
static void nvmtl_rcp_note_render(MTLRenderPipelineDescriptor *d, BOOL multi, uint32_t unit, NSData *skey, const uint8_t *key);
static id nvmtl_sampler_variant_build(NVMTLRenderPipelineState *base, BOOL multi, NSDictionary *vS, NSDictionary *fS, const uint8_t *svPsoKey, NSData *skey, NSString **whyOut) {
    NVMTL_COMPILE_OF_PROGRAM;
    const BOOL hasSvPsoKey = svPsoKey != NULL;
    NVMTLFunction *vf=base->_linkedVert?:(id)base->_descriptor.vertexFunction,*ff=base->_linkedFrag?:(id)base->_descriptor.fragmentFunction;
    NSString *why=nil; NVMTLRenderPipelineState *selected=nil;
    nvmtl_fsc_inflight_t *ift = hasSvPsoKey && nvmtl_fsc_global() ? nvmtl_fsc_inflight_table(nvmtl_fsc_global()) : NULL;
    nvmtl_fsc_inflight_token_t tok = {0};
    if (ift && nvmtl_fsc_inflight_begin(ift, NVMTL_FSC_REC_PSO_BINARY, svPsoKey, &tok, NULL, NULL) == NVMTL_FSC_INFLIGHT_DONE) {
        BOOL have = NO;
        selected = [(NVMTLDevice *)gNVMTLMainDevice nvmtlTryReplaySamplerVariant:base->_descriptor multiViewport:multi anyOffset:base->_anyUnit samplerKey:skey outKey:NULL hasKey:&have];
        if (selected) return selected;
    }
    if (vf && !vf->_isLinked && (nvmtl_fn_must_link(vf) || nvmtl_linked_functions_has_any(base->_descriptor.vertexLinkedFunctions) || base->_descriptor.vertexPreloadedLibraries.count)) {
        NSError *le = nil;
        id<MTLFunction> lv = nvmtl_link_stage(vf, base->_descriptor.vertexLinkedFunctions, base->_descriptor.vertexPreloadedLibraries, &le);
        if ([lv isKindOfClass:[NVMTLFunction class]]) { vf = (NVMTLFunction *)lv; base->_linkedVert = vf; }
    }
    if (ff && !ff->_isLinked && (nvmtl_fn_must_link(ff) || nvmtl_linked_functions_has_any(base->_descriptor.fragmentLinkedFunctions) || base->_descriptor.fragmentPreloadedLibraries.count)) {
        NSError *le = nil;
        id<MTLFunction> lfr = nvmtl_link_stage(ff, base->_descriptor.fragmentLinkedFunctions, base->_descriptor.fragmentPreloadedLibraries, &le);
        if ([lfr isKindOfClass:[NVMTLFunction class]]) { ff = (NVMTLFunction *)lfr; base->_linkedFrag = ff; }
    }
    NSData *v=nvmtl_translate_samplers(vf,vS,0,&why),*f=(!v)?nil:(ff?nvmtl_translate_samplers(ff,fS,base->_a8mask,&why):[NSData data]);
    if(v && f) {
        (void)nvmtl_function_reflection(vf);
        if (ff) (void)nvmtl_function_reflection(ff);
        NVMTLFunction *vs=[NVMTLFunction new],*fs=ff?[NVMTLFunction new]:nil;
        vs->_spirv=v;vs->_fname=vf->_fname;vs->_stage=vf->_stage;
        vs->_airBitcode=vf->_airBitcode;vs->_air=vf->_air;vs->_lib=vf->_lib;vs->_fc=vf->_fc;vs->_isLinked=vf->_isLinked;vs->_hashSpirv=YES;
        @synchronized(vf){vs->_refl=vf->_refl;vs->_airNames=vf->_airNames;vs->_arguments=vf->_arguments;vs->_embedded=vf->_embedded;}
        if(fs){
            fs->_spirv=f;fs->_fname=ff->_fname;fs->_stage=ff->_stage;
            /* Do not copy _airBitcode/_air/_lib onto the lowered fragment clone (r70):
             * fs->_spirv already includes both pixel-coordinate sampler lowering (fS) AND
             * base->_a8mask; keeping AIR/lib nil prevents nvmtlBuildRenderPSO: from
             * re-translating from raw AIR with states=nil and wiping sampler lowering. */
            fs->_fc=ff->_fc;fs->_isLinked=ff->_isLinked;fs->_hashSpirv=YES;
            @synchronized(ff){fs->_refl=ff->_refl;fs->_airNames=ff->_airNames;fs->_arguments=ff->_arguments;fs->_embedded=ff->_embedded;}
        }
        MTLRenderPipelineDescriptor *desc=[base->_descriptor copy];desc.vertexFunction=vs;desc.fragmentFunction=fs;
        desc.vertexLinkedFunctions=nil;desc.fragmentLinkedFunctions=nil;
        desc.vertexPreloadedLibraries=@[];desc.fragmentPreloadedLibraries=@[];
        NSError *error=nil;
        NSData *svBlob = nil;
        selected=(id)[(NVMTLDevice *)gNVMTLMainDevice nvmtlBuildRenderPSO:desc multiViewport:multi anyOffset:base->_anyUnit options:MTLPipelineOptionNone captureBlob:(hasSvPsoKey ? &svBlob : NULL) outKey:NULL error:&error];
        if(!selected)why=error.description;
        else {
            if (hasSvPsoKey && svBlob.length && nvmtl_fsc_global()) {
                (void)nvmtl_fsc_put(nvmtl_fsc_global(), NVMTL_FSC_REC_PSO_BINARY, svPsoKey, svBlob.bytes, svBlob.length,
                                    NVMTL_FSC_PUT_ASYNC | NVMTL_FSC_PUT_REPLACE);
                nvmtl_rcp_note_render(base->_descriptor, multi, base->_anyUnit, skey, svPsoKey);
            }
        }
    }
    if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, selected ? 0 : -1, NULL);
    if (whyOut) *whyOut = why;
    return selected;
}
static NSDictionary *nvmtl_pixel_sampler_norm(NSDictionary *m) {
    static int off = -1; if (off < 0) off = getenv("NVMTL_NO_SAMPKEY") != NULL;
    if (off || !m.count) return m ?: @{};
    NSMutableDictionary *o = [NSMutableDictionary dictionaryWithCapacity:m.count];
    for (NSString *k in m) { NSMutableDictionary *st = [m[k] mutableCopy]; st[@"lod_max_clamp"] = @65504.0f; o[k] = st; }
    return o;
}
static BOOL nvmtl_pixel_sampler_update(NSMutableDictionary *states, NSString *index, NSDictionary *state) {
    NSDictionary *old = states[index];
    if (old == state || [old isEqual:state]) return NO;
    if (state) states[index] = state; else [states removeObjectForKey:index];
    return YES;
}
static NSString *const kNVMTLSampIdxStr[16] = {
    @"0", @"1", @"2", @"3", @"4", @"5", @"6", @"7",
    @"8", @"9", @"10", @"11", @"12", @"13", @"14", @"15"
};
- (void)nvmtlEnsureSamplerDicts {
    if (!_vertexSamplers) {
        _vertexSamplers = [NSMutableDictionary new];
        for (unsigned k = 0; k < 16; k++) if (_vPixDict[k]) _vertexSamplers[kNVMTLSampIdxStr[k]] = _vPixDict[k];
    }
    if (!_fragmentSamplers) {
        _fragmentSamplers = [NSMutableDictionary new];
        for (unsigned k = 0; k < 16; k++) if (_fPixDict[k]) _fragmentSamplers[kNVMTLSampIdxStr[k]] = _fPixDict[k];
    }
}
- (void)nvmtlStartCustomSamplers {
    _pixClampCustom = YES;
    _vertexSamplers = nil; _fragmentSamplers = nil; _pixelSamplerKey = nil;   /* left from an earlier draw; binds since then changed only _vPixDict and _fPixDict */
    [self nvmtlEnsureSamplerDicts];
}
- (NVMTLRenderPipelineState *)nvmtlSamplerPipelineFor:(NVMTLRenderPipelineState *)base {
    const BOOL multi = _vpCount > 1;
    NVMTLRenderPipelineState *selected=base;
    static int memo = -1;
    if (memo < 0) { const char *e = getenv("NVMTL_NO_SV_MEMO"); memo = !(e && *e && *e != '0'); }
    const BOOL canFast = !_pixClampCustom && memo;
    if (canFast) {
        if (_svFastValid && _svFor == base && _svSel &&
            !memcmp(_svFastV, _vPixId, sizeof _vPixId) && !memcmp(_svFastF, _fPixId, sizeof _fPixId))
            return _svSel == [NSNull null] ? nil : _svSel;
        os_unfair_lock_lock(&base->_svLock);
        for (uint8_t k = 0; k < base->_svFastN; k++) {
            const nvmtl_sv_fast_t *fe = &base->_svFast[k];
            if (!memcmp(fe->v, _vPixId, sizeof _vPixId) && !memcmp(fe->f, _fPixId, sizeof _fPixId)) {
                id hit = fe->sel;
                os_unfair_lock_unlock(&base->_svLock);
                _svFor = base; _svKey = nil; _svSel = hit; _svFastValid = YES;   /* the choice was not made by key */
                memcpy(_svFastV, _vPixId, sizeof _vPixId); memcpy(_svFastF, _fPixId, sizeof _fPixId);
                return hit == [NSNull null] ? nil : hit;
            }
        }
        os_unfair_lock_unlock(&base->_svLock);
        _vertexSamplers = nil; _fragmentSamplers = nil;   /* nil, not empty: the refill below only fills missing dictionaries */
        [self nvmtlEnsureSamplerDicts];
        _pixelSamplerKey = nil;
    }
    {
        NSDictionary *vS=nil,*fS=nil;
        if (!_pixelSamplerKey) {
            NSDictionary *vertex=_vertexSamplers ?: @{}, *fragment=_fragmentSamplers ?: @{};
            for (NSArray *entry in _pixelSamplerKeys) {
                if ([entry[0] isEqual:vertex] && [entry[1] isEqual:fragment]) { _pixelSamplerKey=entry[2]; break; }
            }
            if (!_pixelSamplerKey) {
                vS=nvmtl_pixel_sampler_norm(vertex); fS=nvmtl_pixel_sampler_norm(fragment);
                _pixelSamplerKey=[NSJSONSerialization dataWithJSONObject:@[vS,fS] options:NSJSONWritingSortedKeys error:NULL];
                if (!_pixelSamplerKeys) _pixelSamplerKeys=[NSMutableArray new];
                if (_pixelSamplerKeys.count == 8) [_pixelSamplerKeys removeObjectAtIndex:0];
                [_pixelSamplerKeys addObject:@[[vertex copy],[fragment copy],_pixelSamplerKey]];
            }
        }
        NSData *key=_pixelSamplerKey;
        if (memo && _svSel && _svFor==base && _svKey==key) return _svSel==[NSNull null] ? nil : _svSel;
        _svFor=base; _svKey=key; _svSel=nil; _svFastValid=NO;
        @synchronized(base) {
            if(!base->_samplerVariants) base->_samplerVariants=[NSMutableDictionary new];
            id cached=base->_samplerVariants[key];
            if(cached==[NSNull null]) {
                _svSel=cached;
                if (canFast) {
                    os_unfair_lock_lock(&base->_svLock);
                    uint8_t idx = base->_svFastN < 4 ? base->_svFastN++ : (base->_svFastNext++ & 3);
                    memcpy(base->_svFast[idx].v, _vPixId, sizeof _vPixId);
                    memcpy(base->_svFast[idx].f, _fPixId, sizeof _fPixId);
                    base->_svFast[idx].sel = cached;
                    os_unfair_lock_unlock(&base->_svLock);
                    memcpy(_svFastV, _vPixId, sizeof _vPixId); memcpy(_svFastF, _fPixId, sizeof _fPixId); _svFastValid = YES;
                }
                return nil;
            }
            selected=cached;
            if(!selected) {
                if (!vS) vS=nvmtl_pixel_sampler_norm(_vertexSamplers);
                if (!fS) fS=nvmtl_pixel_sampler_norm(_fragmentSamplers);
                NVMTLFunction *vf=base->_linkedVert?:(id)base->_descriptor.vertexFunction,*ff=base->_linkedFrag?:(id)base->_descriptor.fragmentFunction;
                NSString *why=nil;
                NSString *gk=nvmtl_sampvar_key(base->_descriptor,vf,ff,key);
                if (multi) gk = [gk stringByAppendingString:@"|multiViewport"];
                if (base->_anyUnit) gk = [gk stringByAppendingFormat:@"|any%u", base->_anyUnit];
                selected=nvmtl_sampvar_get(gk);
                uint8_t svPsoKey[32] = {0}; BOOL hasSvPsoKey = NO;
                if (!selected && nvmtl_fscache_active() && key.length) {
                    selected = [(NVMTLDevice *)gNVMTLMainDevice nvmtlTryReplaySamplerVariant:base->_descriptor multiViewport:multi anyOffset:base->_anyUnit samplerKey:key outKey:svPsoKey hasKey:&hasSvPsoKey];
                    if (selected) nvmtl_sampvar_put(gk, selected, vf, ff);
                }
                if (!selected) {
                    selected = nvmtl_sampler_variant_build(base, multi, vS, fS, hasSvPsoKey ? svPsoKey : NULL, key, &why);
                    if (selected) nvmtl_sampvar_put(gk, selected, base->_linkedVert ?: vf, base->_linkedFrag ?: ff);
                }
                if(!selected){nvlog("pixel sampler specialization REFUSED %s: %s",base->_fname.UTF8String,why.UTF8String);base->_samplerVariants[key]=[NSNull null];_svSel=[NSNull null];return nil;}
                base->_samplerVariants[key]=selected;
                nvlog("pixel sampler variant built: %s / %s",base->_vname.UTF8String,base->_fname.UTF8String);
            }
        }
        if (canFast && selected) {
            os_unfair_lock_lock(&base->_svLock);
            uint8_t idx = base->_svFastN < 4 ? base->_svFastN++ : (base->_svFastNext++ & 3);
            memcpy(base->_svFast[idx].v, _vPixId, sizeof _vPixId);
            memcpy(base->_svFast[idx].f, _fPixId, sizeof _fPixId);
            base->_svFast[idx].sel = selected;
            os_unfair_lock_unlock(&base->_svLock);
            memcpy(_svFastV, _vPixId, sizeof _vPixId); memcpy(_svFastF, _fPixId, sizeof _fPixId); _svFastValid = YES;
        }
    }
    _svSel=selected;
    return selected;
}
// Two threads may fill the same field at once, as before: both store the same object.
static __attribute__((noinline)) void *nvmtl_pipeline_fn_fill(__unsafe_unretained NVMTLRenderPipelineState *ps, unsigned stage) {
    NVMTLFunction *fn = (NVMTLFunction *)(stage ? ps->_descriptor.fragmentFunction : ps->_descriptor.vertexFunction);
    if (!fn) return NULL;
    if (stage) ps->_fragFnCached = fn; else ps->_vertFnCached = fn;
    return (__bridge void *)fn;
}
// void *: an object result would be retained and autoreleased on return. The pipeline owns the function.
static inline void *nvmtl_pipeline_fn(__unsafe_unretained NVMTLRenderPipelineState *ps, unsigned stage) {
    __unsafe_unretained NVMTLFunction *fn;
    if (stage) fn = ps->_fragFnCached; else fn = ps->_vertFnCached;
    return fn ? (__bridge void *)fn : nvmtl_pipeline_fn_fill(ps, stage);
}
NVMTL_BORROWED static uint32_t nvmtl_render_readonly(NVMTLRenderPipelineState *ps, unsigned stage) {
    __unsafe_unretained NVMTLFunction *fn = (__bridge NVMTLFunction *)nvmtl_pipeline_fn(ps, stage);
    // Apple GL 4.1 Core exposes only vertex and uniform buffers.
    return [fn isKindOfClass:[NVMTLFunction class]] && fn->_appleGL ? UINT32_MAX : ps->_p.render_readonly[stage];
}
static BOOL nvmtl_bind_selected(__unsafe_unretained NVMTLRenderCommandEncoder *e, __unsafe_unretained NVMTLRenderPipelineState *ps,
                                __unsafe_unretained NVMTLRenderPipelineState *selected) {
    __unsafe_unretained NVMTLCommandBuffer *cb = e->_cb;
    if (selected != ps && (!nvmtl_vk_pipeline_compatible(&e->_passSig, &selected->_p) ||
        selected->_p.tess != e->_passTess || !!selected->_p.fetch_mask != cb->_c.pass_input_att))
        return [e nvmtlSamplePositionError:@"incompatible render pipeline variant"];
    if (!cb->_resources) cb->_resources = [NVMTLResSet new];
    __unsafe_unretained NVMTLResSet *resources = (NVMTLResSet *)cb->_resources;
    nvmtl_resset_add(resources, selected);
    const BOOL emitArray = e->_vpCount > 1 && (e->_multiViewportDirty || cb->_c.graphics_pipeline != selected->_p.pipe);
    nvmtl_vk_cmd_bind_pipeline(&cb->_c, &selected->_p);
    if (emitArray) {
        nvmtl_vk_cmd_set_viewports_and_scissors(&cb->_c, e->_vps, e->_vpCount, e->_scs, e->_scCount);
        e->_multiViewportDirty = NO;
    }
    __unsafe_unretained NVMTLFunction *vf = (__bridge NVMTLFunction *)nvmtl_pipeline_fn(ps, 0);
    __unsafe_unretained NVMTLFunction *ff = (__bridge NVMTLFunction *)nvmtl_pipeline_fn(ps, 1);
    if (!nvmtl_bind_embedded(cb, NVMTL_SET_VERTEX,   vf, e->_vbufAt, e->_vbufOff)) return NO;
    if (!nvmtl_bind_embedded(cb, NVMTL_SET_FRAGMENT, ff, e->_fbufAt, e->_fbufOff)) return NO;
    nvmtl_vk_cmd_bind_set(&cb->_c, &selected->_p);
    return YES;
}
// Viewport arrays, odd buffer offsets, large strides and patched samplers need another pipeline than the one that was set.
// unit is used as given with one viewport; with several it is asked again for the multi-viewport pipeline.
static __attribute__((noinline)) BOOL nvmtl_bind_variant(__unsafe_unretained NVMTLRenderCommandEncoder *e, uint32_t unit) {
    NVMTLRenderPipelineState *ps = e->_ps;
    NVMTLRenderPipelineState *selected = ps;
    if (e->_vpCount > 1) {
        @synchronized (ps) {
            if (!ps->_multiViewportPSO) {
                NSError *error = nil;
                ps->_multiViewportPSO = (id)[(NVMTLDevice *)gNVMTLMainDevice nvmtlBuildRenderPSO:ps->_descriptor
                    multiViewport:YES anyOffset:0 options:MTLPipelineOptionNone captureBlob:NULL outKey:NULL error:&error];
                if (!ps->_multiViewportPSO) return [e nvmtlSamplePositionError:error.localizedDescription ?: @"cannot build viewport array pipeline"];
            }
            selected = ps->_multiViewportPSO;
        }
        unit = nvmtl_vk_any_offset_unit(&e->_cb->_c, &selected->_p);
    }
    const uint32_t large = e->_vstrideLarge & selected->_p.vin_dyn & ~selected->_p.vin_pull;
    if (unit | large) {
        NVMTLRenderPipelineState *base = selected;
        const unsigned slot = large ? 2 + unit : unit - 1;
        @synchronized (base) {
            selected = base->_inputPSO[slot];
            if (!selected) {
                MTLRenderPipelineDescriptor *d = base->_descriptor;
                if (large) {
                    // One variant covers all large strides. The draw supplies the actual strides.
                    d = [d copy];
                    for (uint32_t m = base->_p.vin_dyn; m; m &= m - 1)
                        d.vertexDescriptor.layouts[__builtin_ctz(m)].stride = nvmtl_vk_vertex_stride_limit() + 1u;
                }
                NSError *error = nil;
                selected = base->_inputPSO[slot] = (id)[(NVMTLDevice *)gNVMTLMainDevice nvmtlBuildRenderPSO:d
                    multiViewport:e->_vpCount > 1 anyOffset:unit options:MTLPipelineOptionNone captureBlob:NULL outKey:NULL error:&error];
                if (!selected) return [e nvmtlSamplePositionError:error.localizedDescription ?: @"cannot build a pipeline for these buffer offsets and strides"];
            }
        }
    }
    if (e->_pixClampCustom ? (e->_vertexSamplers.count || e->_fragmentSamplers.count) : ((e->_vPixMask | e->_fPixMask) != 0)) {
        selected = [e nvmtlSamplerPipelineFor:selected];
        if (!selected) return NO;
    }
    return nvmtl_bind_selected(e, ps, selected);
}
static BOOL nvmtl_bind_sampler_pipeline(__unsafe_unretained NVMTLRenderCommandEncoder *e) {
    __unsafe_unretained NVMTLRenderPipelineState *ps = e->_ps;
    if (!ps) return NO;
    if (e->_vpCount > 1) return nvmtl_bind_variant(e, 0);
    __unsafe_unretained NVMTLCommandBuffer *cb = e->_cb;
    const uint32_t unit = nvmtl_vk_any_offset_unit(&cb->_c, &ps->_p);
    const uint32_t large = e->_vstrideLarge & ps->_p.vin_dyn & ~ps->_p.vin_pull;
    if ((unit | large) ||
        (e->_pixClampCustom ? (e->_vertexSamplers.count || e->_fragmentSamplers.count) : ((e->_vPixMask | e->_fPixMask) != 0)))
        return nvmtl_bind_variant(e, unit);
    return nvmtl_bind_selected(e, ps, ps);
}
- (BOOL)nvmtlBindSamplerPipeline { return nvmtl_bind_sampler_pipeline(self); }
- (BOOL)nvmtlSamplePositionError:(NSString *)message {
    _refused = YES;
    nvlog("%s", message.UTF8String);
    [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain
        code:MTLCommandBufferErrorInternal userInfo:@{NSLocalizedDescriptionKey:message}]];
    return NO;
}
// The packed image a pass draws into when depth and stencil are two images.
static NVMTLTexture *nvmtl_depth_pair(NVMTLCommandBuffer *cb, uint32_t w, uint32_t h, uint32_t fmt, uint32_t samples, uint32_t layers) {
    NVMTLTexture *pair = [NVMTLTexture new];
    if (nvmtl_vk_depth_create_full(w, h, fmt, VK_IMAGE_ASPECT_DEPTH_BIT | VK_IMAGE_ASPECT_STENCIL_BIT, samples, layers > 1 ? (samples > 1 ? 8 : 3) : 2, layers, 1, &pair->_i)) return nil;
    nvmtl_retain_resource(cb, pair);
    return pair;
}
static BOOL nvmtl_copy_aspect_layers(NVMTLCommandBuffer *cb, BOOL stencil, nvk_image *src, uint32_t sl, uint32_t ss, nvk_image *dst, uint32_t dl, uint32_t ds,
                                     uint32_t w, uint32_t h, uint32_t layers) {
    int rc = 0;
    nvmtl_vk_copy_aspect_override(stencil ? VK_IMAGE_ASPECT_STENCIL_BIT : VK_IMAGE_ASPECT_DEPTH_BIT, 0);
    for (uint32_t l = 0; l < layers && !rc; ++l) rc = nvmtl_vk_cmd_copy_image_sub(&cb->_c, src, sl, ss + l, 0, 0, dst, dl, ds + l, 0, 0, w, h);
    nvmtl_vk_copy_aspect_override(0, 0);
    return !rc;
}
- (BOOL)nvmtlCopySeparateAspects:(BOOL)store {
    for (unsigned i = 0; i < 2; i++) {
        MTLRenderPassAttachmentDescriptor *a = i ? (MTLRenderPassAttachmentDescriptor *)_stencilResolve : _depthResolve;
        if (store ? a.storeAction == MTLStoreActionDontCare || a.storeAction == MTLStoreActionMultisampleResolve : !nvmtl_load_keeps(a.loadAction)) continue;
        NVMTLTexture *t = (NVMTLTexture *)a.texture;
        uint32_t level = t->_baseLevel + (uint32_t)a.level, slice = t->_baseSlice + (uint32_t)a.slice;
        if (store ? !nvmtl_copy_aspect_layers(_cb, i, _pass.ds, 0, 0, [t nvi], level, slice, _pass.ds->w, _pass.ds->h, _pass.layers)
                  : !nvmtl_copy_aspect_layers(_cb, i, [t nvi], level, slice, _pass.ds, 0, 0, _pass.ds->w, _pass.ds->h, _pass.layers))
            return [self nvmtlSamplePositionError:@"Failed to transfer depth/stencil aspect"];
    }
    return YES;
}
// renderTargetArrayLength, but not more slices than every attachment has. An attachment that starts outside its texture is refused later.
static uint32_t nvmtl_pass_layers(MTLRenderPassDescriptor *d) {
    NSUInteger n = MIN(d.renderTargetArrayLength, (NSUInteger)UINT32_MAX);
    for (unsigned i = 0; i < NVMTL_NCOL + 2u; i++) {
        MTLRenderPassAttachmentDescriptor *a = i < NVMTL_NCOL ? d.colorAttachments[i] : i == NVMTL_NCOL ? (id)d.depthAttachment : (id)d.stencilAttachment;
        NVMTLTexture *t = (NVMTLTexture *)a.texture;
        if (![t isKindOfClass:[NVMTLTexture class]]) continue;
        const nvk_image *img = [t nvi];
        const NSUInteger level = t->_baseLevel + a.level, layers = img->layers ? img->layers : 1, first = t->_baseSlice + (img->mtl_type == 7 ? a.depthPlane : a.slice);
        const NSUInteger have = img->mtl_type != 7 ? layers : level < 32 ? MAX(layers >> level, 1ul) : 1;
        if (first < have) n = MIN(n, have - first);
    }
    return (uint32_t)n;
}
- (BOOL)nvmtlBuildPass:(MTLRenderPassDescriptor *)d {
    NVMTLCommandBuffer *cb = _cb;
    memset(&_pass, 0, sizeof _pass); cb->_c.depth_view = NULL;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) _colRoots[i] = nil;
    MTLSamplePosition sample[8];
    NSUInteger sampleCount = [d getSamplePositions:NULL count:0];
    if (sampleCount && sampleCount <= 8) [d getSamplePositions:sample count:sampleCount];
    if (sampleCount == 1) return [self nvmtlSamplePositionError:@"sample positions: custom single-sample pattern is not a Metal descriptor contract"];
    if (sampleCount > 8) return [self nvmtlSamplePositionError:@"sample positions: more than eight positions; pass refused"];
    if (sampleCount) {
        _pass.sample_pattern.count = (uint32_t)sampleCount;
        for (NSUInteger i = 0; i < sampleCount; ++i)
            _pass.sample_pattern.position[i] = (nvmtl_sample_position){ sample[i].x, sample[i].y };
        if (!nvmtl_sample_pattern_valid(&_pass.sample_pattern)) return [self nvmtlSamplePositionError:@"sample positions: invalid positions; pass refused"];
    }
    MTLRenderPassDepthAttachmentDescriptor *da = d.depthAttachment; MTLRenderPassStencilAttachmentDescriptor *sa = d.stencilAttachment;
    _pass.depth_store_options = (uint32_t)da.storeActionOptions;
    if (da.storeAction == MTLStoreActionCustomSampleDepthStore)
        _pass.depth_store_options |= MTLStoreActionOptionCustomSamplePositions;
    _pass.stencil_store_options = (uint32_t)sa.storeActionOptions;
    if (sa.texture && _pass.stencil_store_options)
        return [self nvmtlSamplePositionError:@"sample positions: stencil store options are illegal"];
    if ((_pass.depth_store_options | _pass.stencil_store_options) & ~MTLStoreActionOptionCustomSamplePositions)
        return [self nvmtlSamplePositionError:@"sample positions: unknown depth/stencil store options"];

    if (!cb->_resources) cb->_resources = [NVMTLResSet new];
    uint32_t load = 0, load_dontcare = 0, w = UINT32_MAX, h = UINT32_MAX; BOOL any = NO, anySurf = NO;
    const BOOL dontCareClears = nvmtl_dontcare_clears() != 0;
    MTLRenderPassColorAttachmentDescriptorArray *colors = d.colorAttachments;
    const uint32_t NL = d.renderTargetArrayLength > 1 ? nvmtl_pass_layers(d) : 1u;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        MTLRenderPassColorAttachmentDescriptor *ca = colors[i];
        id<MTLTexture> tx = ca.texture;
        if (!tx) continue;
        if (![(id)tx isKindOfClass:[NVMTLTexture class]]) { nvlog("encoder: apps2 colour %u is a %s, not our texture — pass REFUSED", i, object_getClassName(tx)); return NO; }
        NVMTLTexture *t = (NVMTLTexture *)tx; uint32_t cw = 0, ch = 0;
        uint32_t zslice = [t nvi]->mtl_type == 7 ? (uint32_t)ca.depthPlane : (uint32_t)ca.slice;
        if (ca.depthPlane && [t nvi]->mtl_type != 7) { static int said;
            if (said++ < 4) nvlog("encoder: apps2 colour %u sets depthPlane %lu on a texture of type %u, which is not 3D — depthPlane IGNORED, its slice %lu is used", i, (unsigned long)ca.depthPlane, [t nvi]->mtl_type, (unsigned long)ca.slice); }
        int ta8 = 0; uint32_t tvk = nvmtl_tex_attach_vkfmt(t, &ta8);
        nvk_image *ti = [t nvi];
        if (t->_parent && t->_ownView && !t->_hasSwz && !ta8 && !ca.level && !zslice && NL <= 1 &&
            t->_mips <= 1 && t->_viewSlices <= 1 && ti->mtl_type != 7 &&
            t->_baseLevel < (ti->mips ? ti->mips : 1u) && t->_baseSlice < (ti->layers ? ti->layers : 1u)) {
            _pass.colview[i] = t->_ownView;
            cw = (ti->w >> t->_baseLevel) ? (ti->w >> t->_baseLevel) : 1u;
            ch = (ti->h >> t->_baseLevel) ? (ti->h >> t->_baseLevel) : 1u;
        } else {
            if (nvmtl_vk_cmd_attachment_view_n(&cb->_c, ti, 0, t->_baseLevel + (uint32_t)ca.level, t->_baseSlice + zslice, NL, tvk, ta8, &_pass.colview[i], &cw, &ch)) return NO;
        }
        _colPixfmt[i] = t.pixelFormat;
        _pass.col[i] = [t nvi]; _pass.colw[i] = cw; _pass.colh[i] = ch;
        _pass.col_level[i] = t->_baseLevel + (uint32_t)ca.level; _pass.col_layer[i] = t->_baseSlice + zslice;
        if (_pass.col_level[i]) nvmtl_mips_written(cb, t);
        _pass.colfmt[i] = tvk;
        MTLClearColor cc = ca.clearColor;   // an A8 target keeps Metal's alpha in its red lane, its clear too
        _pass.clear[i][0] = ta8 ? cc.alpha : cc.red; _pass.clear[i][1] = cc.green; _pass.clear[i][2] = cc.blue; _pass.clear[i][3] = cc.alpha;
        NVMTLTexture *rtRoot = t->_parent ?: t;
        _colRoots[i] = rtRoot;
        nvmtl_retain_write(cb, rtRoot);
        if (rtRoot->_surf) anySurf = YES;
        const BOOL freshColorDontCare = rtRoot->_rtFresh && ca.loadAction == MTLLoadActionDontCare;
        const BOOL msaaColorDontCare = !dontCareClears && ti->samples > 1 && ca.loadAction == MTLLoadActionDontCare && !freshColorDontCare;
        if (msaaColorDontCare) {
            load_dontcare |= NVMTL_LOAD_COLOUR(i);
        } else if (freshColorDontCare) {
            _pass.clear[i][0] = _pass.clear[i][1] = _pass.clear[i][2] = _pass.clear[i][3] = 0.0f;
        } else if (nvmtl_load_keeps(ca.loadAction)) {
            load |= NVMTL_LOAD_COLOUR(i);
        }
        rtRoot->_rtFresh = NO;
        if (cw < w) w = cw;
        if (ch < h) h = ch;
        any = YES;
        if (i) {
            [cb->_resources addObject:t];
            NVMTLTexture *sr = t->_parent ? t->_parent : t;
            if (sr->_surf) {
                if (ca.loadAction == MTLLoadActionClear) nvmtl_surface_overwrite_recorded(cb, sr);
                else nvmtl_surface_in_for_cb(cb, sr);
            }
        }
        if (rtRoot->_surf && nvmtl_pass_color_dirty_full(load, i, _pass.col_level[i], _pass.col_layer[i])) {
            if (i == 0u && _pass.col_level[0] == 0u && _pass.col_layer[0] == 0u &&
                ca.loadAction == MTLLoadActionClear && !freshColorDontCare) {
                nvmtl_surf_dirty_clear(cb, rtRoot, _pass.clear[0]);
            } else {
                nvmtl_surf_dirty_full(cb, rtRoot);
            }
        }
        if (ca.resolveTexture) _colorResolve[i] = [ca copy];
    }
    id<MTLTexture> dtx = da.texture ? da.texture : sa.texture;
    if (dtx) {
        if (![(id)dtx isKindOfClass:[NVMTLTexture class]]) { nvlog("encoder: apps2 depth/stencil is a %s, not our texture — pass REFUSED", object_getClassName(dtx)); return NO; }
        MTLRenderPassAttachmentDescriptor *which = da.texture ? (MTLRenderPassAttachmentDescriptor *)da : (MTLRenderPassAttachmentDescriptor *)sa;
        NVMTLTexture *dt = (NVMTLTexture *)dtx; uint32_t dw = 0, dh = 0;
        nvmtl_retain_write(cb, dt);
        if (nvmtl_vk_cmd_attachment_view_n(&cb->_c, [dt nvi], 1, dt->_baseLevel + (uint32_t)which.level, dt->_baseSlice + (uint32_t)which.slice, NL, 0, 0, &_pass.dsview, &dw, &dh)) return NO;
        {
            MTLStoreAction dsa = da.storeAction, ssa = sa.storeAction;
            NVMTLTexture *dRoot = dt->_parent ?: dt;
            _pass.ds_read = dt.sampleCount > 1 && (dRoot->_heap || dRoot->_subHeap) && (dt->_resid || dRoot->_resid) &&
                ((da.texture && dsa != MTLStoreActionDontCare && dsa != MTLStoreActionMultisampleResolve) ||
                 (sa.texture && ssa != MTLStoreActionDontCare && ssa != MTLStoreActionMultisampleResolve));
            if (da.resolveTexture || sa.resolveTexture) {
                _depthResolve = [da copy];
                _stencilResolve = [sa copy];
            }
        }
        _pass.ds = [dt nvi];
        _depthAttached = da.texture != nil;
        _stencilAttached = sa.texture != nil;   // often a view of the depth texture
        _pass.ds_level = dt->_baseLevel + (uint32_t)which.level;
        _pass.ds_layer = dt->_baseSlice + (uint32_t)which.slice;
        uint32_t packed = nvmtl_pass_depth_format(_pass.ds->fmt, sa.texture.pixelFormat);
        NVMTLTexture *st = [(id)sa.texture isKindOfClass:[NVMTLTexture class]] ? (NVMTLTexture *)sa.texture : nil;
        // Two packed textures, slices or levels need the pair as well: the pass would use the stencil beside the depth.
        const BOOL apart = da.texture && st && ([st nvi] != [dt nvi] || st->_baseLevel + (uint32_t)sa.level != _pass.ds_level ||
                                                st->_baseSlice + (uint32_t)sa.slice != _pass.ds_layer);
        if (apart && st.sampleCount == dt.sampleCount && packed >= VK_FORMAT_D16_UNORM_S8_UINT && packed <= VK_FORMAT_D32_SFLOAT_S8_UINT) {
            uint32_t sw = 0, sh = 0;
            void *view = NULL;
            if (nvmtl_vk_cmd_attachment_view_n(&cb->_c, [st nvi], 1, st->_baseLevel + (uint32_t)sa.level,
                st->_baseSlice + (uint32_t)sa.slice, NL, 0, 0, &view, &sw, &sh)) return NO;
            dw = MIN(dw, sw); dh = MIN(dh, sh);
            NVMTLTexture *pair = nvmtl_depth_pair(cb, dw, dh, packed, (uint32_t)dt.sampleCount, NL);
            if (!pair) return [self nvmtlSamplePositionError:@"Failed to allocate combined depth/stencil attachment"];
            _aspectCopy = YES;
            _pass.ds = &pair->_i; _pass.dsview = pair->_i.view; _pass.ds_level = _pass.ds_layer = 0;
            _pass.layers = NL;
            _depthResolve = [da copy]; _stencilResolve = [sa copy];
            _stencilAttached = YES;
            st->_rtFresh = NO;
            if (![self nvmtlCopySeparateAspects:NO]) return NO;
        }
        /* Vulkan binds both aspects of a packed image even when Metal names only one. */
        if (_pass.ds->fmt >= VK_FORMAT_D16_UNORM_S8_UINT && _pass.ds->fmt <= VK_FORMAT_D32_SFLOAT_S8_UINT) {
            if (!_depthAttached) load |= NVMTL_LOAD_DEPTH;
            if (!_stencilAttached) load |= NVMTL_LOAD_STENCIL;
        }
        if (sa.texture) { [cb->_resources addObject:sa.texture]; nvmtl_retain_write(cb, sa.texture); }
        if (dw < w) w = dw;
        if (dh < h) h = dh;
        any = YES;
        const BOOL dropDepthDontCare = !dontCareClears && (dt->_rtFresh || [dt nvi]->samples > 1 || nvmtl_angle_chrome_family());
        if (da.texture) {
            if (dropDepthDontCare && da.loadAction == MTLLoadActionDontCare) load_dontcare |= NVMTL_LOAD_DEPTH;
            else if (nvmtl_load_keeps(da.loadAction)) load |= NVMTL_LOAD_DEPTH;
        }
        if (sa.texture) {
            if (dropDepthDontCare && sa.loadAction == MTLLoadActionDontCare) load_dontcare |= NVMTL_LOAD_STENCIL;
            else if (nvmtl_load_keeps(sa.loadAction)) load |= NVMTL_LOAD_STENCIL;
        }
        dt->_rtFresh = NO;
    }
    _pass.clear_depth = (da.texture && da.loadAction == MTLLoadActionDontCare && !((load | load_dontcare) & NVMTL_LOAD_DEPTH)) ? 1.0f : (float)da.clearDepth;
    _pass.clear_stencil = (sa.texture && sa.loadAction == MTLLoadActionDontCare && !((load | load_dontcare) & NVMTL_LOAD_STENCIL)) ? 0u : sa.clearStencil;
    if (!any) {
        // A pass with no attachments: the fragment shader writes through images or buffers only, sized by the descriptor's
        // renderTargetWidth/Height (Blender Eevee's shadow pages, 8192x8192 with image atomics). Vulkan draws it as a render
        // pass with no attachments and a framebuffer of that size. Refusing it crashed Blender on its first shadowed frame
        // (#152). Metal requires the size for such a pass, so a pass without one is still refused.
        if (!d.renderTargetWidth || !d.renderTargetHeight) {
            nvlog("encoder: apps2 a render pass with no attachments and no renderTargetWidth/Height — pass REFUSED"); return NO; }
        w = (uint32_t)d.renderTargetWidth; h = (uint32_t)d.renderTargetHeight;
        static int said; if (said++ < 4) nvlog("encoder: render pass with no attachments, %ux%u (writes through images/buffers only)", w, h);
    }
    if (d.renderTargetWidth && d.renderTargetWidth < w) w = (uint32_t)d.renderTargetWidth;
    if (d.renderTargetHeight && d.renderTargetHeight < h) h = (uint32_t)d.renderTargetHeight;
    _pass.load = _load = load;
    _pass.load_dontcare = load_dontcare;
    _pass.store_discard = 0; // Any physical pass can be resumed with LOAD_ALL.
    _pass.track_dirty = anySurf ? 1u : 0u;
    _pass.w = w; _pass.h = h; _pass.layers = NL;
    { static uint32_t seen[16]; static unsigned nseen;
      const uint32_t shape = (uint32_t)colors[0].loadAction
                           | ((uint32_t)(da.texture ? da.loadAction + 1 : 0) << 4)
                           | ((uint32_t)(sa.texture ? sa.loadAction + 1 : 0) << 8)
                           | (load << 12);
      unsigned k = 0; for (; k < nseen; k++) if (seen[k] == shape) break;
      if (k == nseen && nseen < 16) {
        seen[nseen++] = shape;
        nvlog("encoder: dontcare pass shape — colour0 load action %lu, depth %s action %lu, stencil %s action %lu, load bits 0x%x (DontCare %s)",
              (unsigned long)colors[0].loadAction,
              da.texture ? "present" : "absent", (unsigned long)da.loadAction,
              sa.texture ? "present" : "absent", (unsigned long)sa.loadAction,
              load, nvmtl_dontcare_clears() ? "CLEARS (old behaviour)" : "keeps, as on Apple");
      } }
    cb->_c.depth_view = _pass.dsview;
    return YES;
}
- (void)nvmtlSuspendPass {
    if (_visActive) {
        [self nvmtlCloseVisibility];
        _visPending = YES;
    }
    nvmtl_vk_cmd_leave_render(&_cb->_c);
}
- (BOOL)nvmtlBeginPassLoad:(uint32_t)load {
    if (_refused || !_ps) return NO;
    uint32_t keep = _pass.load; _pass.load = load;
    _pass.force_general = (_pass.force_general & ~1u) | (_selfTexDirect ? 1u : 0u);
    if (_snap) _pass.track_dirty = 1u;
    _pass.keep_dirty = _snapReady;
    int rc = nvmtl_vk_cmd_begin_pass(&_cb->_c, &_pass, &_ps->_p);
    _pass.load = keep;
    if (rc == 0) {
        [self nvmtlBeginVisibility];
        _cb->_c.self_tex = _selfTexDirect ? 1 : 0;
        _cb->_c.self_tex_slots[0] = _selfTexDirectSlots[0];
        _cb->_c.self_tex_slots[1] = _selfTexDirectSlots[1];
    }
    return rc == 0;
}
- (void)nvmtlApplyDepthStencil {
    if (!_begun || !_ps || !_ps->_p.has_depth) return;
    nvmtl_vk_cmd_set_depth(&_cb->_c, _depthAttached && _ds, _depthAttached && _ds && _ds->_write, _ds ? _ds->_compare : 7);
    if (!_ps->_p.has_stencil) return;
    static const uint32_t off[6] = { 7, 0, 0, 0, 0xff, 0xff };
    const int stEn = (_stencilAttached && _ds && _ds->_stencil) ? 1 : 0;
    nvmtl_vk_cmd_set_stencil(&_cb->_c, stEn, _ds ? _ds->_sf : off, _ds ? _ds->_sb : off);
    if (stEn && !_hasRef) { nvmtl_vk_cmd_set_stencil_ref(&_cb->_c, 0, 0); _hasRef = YES; }
}
// Metal without validation takes a pipeline that names attachments, formats or a sample count the pass does not have. The GPU
// must not: what is not bound is not declared, and what is bound is declared as it is. Such a pass draws with a second pipeline
// built for it; every other pipeline comes back unchanged.
- (NVMTLRenderPipelineState *)nvmtlFitPipeline:(NVMTLRenderPipelineState *)p {
    uint8_t fix[NVMTL_NCOL + 1]; uint32_t samples;
    if (!nvmtl_vk_pass_misfit(&_pass, &p->_p, fix, &samples)) return p;
    if (p == _fitFor) return _fit;
    MTLRenderPipelineDescriptor *d = [p->_descriptor copy];
    d.binaryArchives = nil;
    if (d.rasterSampleCount != samples) d.rasterSampleCount = samples;
    for (unsigned i = 0; i < NVMTL_NCOL; i++) if (fix[i]) d.colorAttachments[i].pixelFormat = fix[i] == 1 ? _colPixfmt[i] : MTLPixelFormatInvalid;
    if (fix[NVMTL_NCOL]) d.depthAttachmentPixelFormat = d.stencilAttachmentPixelFormat = MTLPixelFormatInvalid;
    NSMutableString *key = [NSMutableString stringWithFormat:@"%u %lu", samples, (unsigned long)d.depthAttachmentPixelFormat];
    for (unsigned i = 0; i < NVMTL_NCOL; i++) [key appendFormat:@" %lu", (unsigned long)d.colorAttachments[i].pixelFormat];
    @synchronized (p) {
        id fit = p->_passVariants[key];
        if (!fit) {
            NSError *error = nil;
            fit = [(NVMTLDevice *)gNVMTLMainDevice nvmtlBuildRenderPSO:d multiViewport:NO anyOffset:0 options:MTLPipelineOptionNone captureBlob:NULL outKey:NULL error:&error];
            nvlog("encoder: pipeline %s does not fit its pass (samples %u, attachments %s): %s", p->_fname.UTF8String ?: "?", samples, key.UTF8String,
                  fit ? "drawn with one that does" : error.localizedDescription.UTF8String ?: "none could be built");
            if (fit) nvmtl_render_keep_mesh(fit, p);
            if (!p->_passVariants) p->_passVariants = [NSMutableDictionary new];
            p->_passVariants[key] = fit ?: [NSNull null];
        }
        _fitFor = p; _fit = fit == [NSNull null] ? nil : fit;
        return _fit;
    }
}
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)ps {
    // NVMTL_DUMP_PSO=<text>: the first encoder that sets a pipeline whose label contains it has the fragment buffers bound
    // at its end dumped, as NVMTL_DUMP_GROUP does, for apps that label pipelines but push no debug groups (diagnostic)
    // <wtl>
    // The same pipeline again inside a begun pass (Apple's GL renderer sets it before every draw) changes nothing.
    // NVMTL_NO_PSO_SKIP=1 (nvrm610.conf) sets it every time again, to A/B a text glitch reported against this
    static int skip = -1;
    if (skip < 0) { const char *e = getenv("NVMTL_NO_PSO_SKIP"); skip = !(e && *e && *e != '0'); }
    if (skip && ps && (NVMTLRenderPipelineState *)ps == _ps && _begun && !(_cb->_c.pt_open && _cb->_c.pt_pool)) return;
    // </wtl>
#if !NVMTL_RELEASE
    { static const char *want; static int once; static _Atomic int armed; if (!once) { once = 1; want = getenv("NVMTL_DUMP_PSO"); }
      NSString *lbl = want ? (ps.label.length ? ps.label : ((NVMTLRenderPipelineState *)ps)->_fname) : nil;   // <wtl>
      if (want && !strcmp(want, "?") && lbl) { static NSMutableSet *seen; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
          pthread_mutex_lock(&mu); if (!seen) seen = [NSMutableSet new]; BOOL n = ![seen containsObject:lbl]; if (n) [seen addObject:lbl];
          pthread_mutex_unlock(&mu); if (n) nvlog("NVMTL_DUMP_PSO: pipeline label %s", lbl.UTF8String); }
      if (want && *want && lbl && strstr(lbl.UTF8String ?: "", want) && !atomic_exchange(&armed, 1)) { _dumpPso = YES; _dumpName = [lbl copy]; } }
#endif
    { NVMTLRenderPipelineState *p_ = (NVMTLRenderPipelineState *)ps;
      if (p_ && nvmtl_trace_on()) {
          extern int nvmtl_vk_pipeline_stats(void *pipe, char *out, size_t n);
          uint32_t hv = 0, hf = 0;
          for (int s = 0; s < 2; s++) {
              id f = s ? p_->_descriptor.fragmentFunction : p_->_descriptor.vertexFunction;
              if (![f isKindOfClass:[NVMTLFunction class]]) continue;
              NSData *d = ((NVMTLFunction *)f)->_spirv; if (!d.length) continue;
              uint32_t h = 2166136261u; const uint8_t *b = d.bytes; for (NSUInteger i = 0; i < d.length; i++) { h ^= b[i]; h *= 16777619u; }
              if (s) hf = h; else hv = h;
              static NSMutableSet *saved; static os_unfair_lock sl = OS_UNFAIR_LOCK_INIT; BOOL fresh = NO;
              os_unfair_lock_lock(&sl); if (!saved) saved = [NSMutableSet new]; if (![saved containsObject:@(h)]) { [saved addObject:@(h)]; fresh = YES; } os_unfair_lock_unlock(&sl);
              if (fresh) { NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/nvmtl/pstat"];
                  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
                  NSString *pth = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%08x.%s.spv", h, s ? "frag" : "vert"]];
                  if (![[NSFileManager defaultManager] fileExistsAtPath:pth]) [d writeToFile:pth atomically:YES]; }
          }
          char st[600]; nvmtl_vk_pipeline_stats(p_->_p.pipe, st, sizeof st);
          nvtrace("PSO %p %s / %s vs %08x fs %08x | %s", (__bridge void *)ps, p_->_vname.UTF8String ?: "?", p_->_fname.UTF8String ?: "?", hv, hf, st);
      } }
    NVMTLRenderPipelineState *p = (NVMTLRenderPipelineState *)ps;
    if (!p) { nvlog("encoder: nil render pipeline refused"); return; }
    if (_refused) return;
    p = [self nvmtlFitPipeline:p];
    if (!p) { _ps = nil; return; }   // the draws that follow must not use the pipeline before it
    if (skip && p == _ps && _begun && !(_cb->_c.pt_open && _cb->_c.pt_pool)) return;
    // Buffers may precede the PSO or survive a switch to a writable shader.
    if (_ps != p) {
        uint32_t vr = nvmtl_render_readonly(p, 0), fr = nvmtl_render_readonly(p, 1);
        for (unsigned i = 0; i < NVMTL_NBUFAT; ++i) {
            if (_vbufAt[i] && !(vr & (1u << i))) nvmtl_retain_write(_cb, _vbufAt[i]);
            if (_fbufAt[i] && !(fr & (1u << i))) nvmtl_retain_write(_cb, _fbufAt[i]);
        }
    }
    _ps = p;
    nvmtl_retain_resource(_cb, p);
    uint32_t savedReopenLoad = 0;
    BOOL hasReopenLoad = NO;
    if (_begun && _cb->_c.in_rp) {
        /* Reopen the physical VkRenderPass on demand with LOAD_ALL if a later PSO in this encoder
         * changes subpass pInputAttachments (fetch_mask != 0 vs 0) or _selfTexDirect needs GENERAL (r74). */
        const uint8_t wantInputAtt = (p->_p.ncol > 0 && p->_p.fetch_mask != 0) ? 1u : 0u;
        const uint8_t wantFetch = (wantInputAtt || _selfTexDirect) ? 1u : 0u;
        if (!nvmtl_vk_pipeline_compatible(&_passSig, &p->_p) || p->_p.tess != _passTess || wantInputAtt != _cb->_c.pass_input_att || (wantFetch && !_cb->_c.pass_fetch)) {
            [self nvmtlAccumPassDirtyBounds];
            savedReopenLoad = _pass.load;
            hasReopenLoad = YES;
            [self nvmtlSuspendPass];
            _begun = NO;
            _pass.load |= NVMTL_LOAD_ALL;
        }
    }
    if (!_begun) {
        if (_refused) { if (hasReopenLoad) _pass.load = savedReopenLoad; return; }
        [self nvmtlEnsureSelfSnapForDraw];
        _pass.force_general = (_pass.force_general & ~1u) | (_selfTexDirect ? 1u : 0u);
        if (_snap) _pass.track_dirty = 1u;
        _pass.keep_dirty = _snapReady;
        if (!_passStarted) [self nvmtlAttachResolves];
        const int beginRc = nvmtl_vk_cmd_begin_pass(&_cb->_c, &_pass, &p->_p);
        if (!_passStarted) { _passStarted = YES; memset(_pass.res, 0, sizeof _pass.res); memset(_pass.resview, 0, sizeof _pass.resview); }
        if (hasReopenLoad) _pass.load = savedReopenLoad;
        if (beginRc) {
            nvlog("encoder: begin render FAILED — nothing is recorded for this pipeline");
            [self nvmtlSamplePositionError:@"cannot begin requested render pass"];
            return; }
        /* Restore direct self-sampling state across pass begin / nvmtlRenderPassBarrier restart (r71). */
        _cb->_c.self_tex = _selfTexDirect ? 1 : 0;
        _cb->_c.self_tex_slots[0] = _selfTexDirectSlots[0];
        _cb->_c.self_tex_slots[1] = _selfTexDirectSlots[1];
        _begun = YES; [self nvmtlBeginVisibility]; _passTess = p->_p.tess; _passFmt = p->_p.cfmt; _passDepth = p->_p.has_depth; _passSamples = p->_p.samples; nvmtl_vk_pipeline_sig(&p->_p, &_passSig);
        nvmtl_vk_cmd_set_cull(&_cb->_c, _cull);
        [self nvmtlApplyViewportScissor];
        [self nvmtlApplyDepthStencil];
    } else {
        nvmtl_vk_cmd_bind_pipeline(&_cb->_c, &p->_p);
        static int told; if (!told++) nvlog("G12 a second pipeline was bound inside one encoder (first time in this process)");
    }
    if (_cb->_c.pt_open && _cb->_c.pt_pool) {
        static const char kPtHash = 0; NSNumber *hn = objc_getAssociatedObject(p, &kPtHash);
        if (!hn) {
            uint32_t hv = 0, hf = 0;
            for (int s = 0; s < 2; s++) {
                id f = s ? p->_descriptor.fragmentFunction : p->_descriptor.vertexFunction;
                if (![f isKindOfClass:[NVMTLFunction class]]) continue;
                NSData *d = ((NVMTLFunction *)f)->_spirv; if (!d.length) continue;
                uint32_t h = 2166136261u; const uint8_t *b = d.bytes; for (NSUInteger i = 0; i < d.length; i++) { h ^= b[i]; h *= 16777619u; }
                if (s) hf = h; else hv = h;
                NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/nvmtl/pstat"];
                NSString *pth = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%08x.%s.spv", h, s ? "frag" : "vert"]];
                if (![[NSFileManager defaultManager] fileExistsAtPath:pth]) {
                    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
                    [d writeToFile:pth atomically:YES]; }
            }
            hn = @(((uint64_t)hv << 32) | hf);
            objc_setAssociatedObject(p, &kPtHash, hn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            extern int nvmtl_vk_pipeline_stats(void *pipe, char *out, size_t n);
            char st[600]; nvmtl_vk_pipeline_stats(p->_p.pipe, st, sizeof st);
            nvlog("ptpso: vs %08x fs %08x | %s", hv, hf, st);
        }
        extern void nvmtl_vk_pt_note(nvk_cmdbuf *c, uint32_t fs);
        nvmtl_vk_pt_note(&_cb->_c, (uint32_t)(hn.unsignedLongLongValue & 0xffffffffu));
    }
}
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off atIndex:(NSUInteger)i NVMTL_BORROWED {
    __unsafe_unretained NVMTLBuffer *nb = (NVMTLBuffer *)b;
    __unsafe_unretained NVMTLCommandBuffer *cb = _cb;
    if (!nb) {
        if (i < NVMTL_NBUFAT) { _vbufAt[i] = nil; _vbufOff[i] = 0; _vbufBase[i] = 0; }
        if (nvmtl_vk_bind_buffer(&cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, NULL, 0)) nvlog("setVertexBuffer: nil unbind FAILED at index %lu", (unsigned long)i);
        return;
    }
    if (!cb->_resources) cb->_resources = [NVMTLResSet new];
    __unsafe_unretained NVMTLResSet *resources = (NVMTLResSet *)cb->_resources;
    nvmtl_resset_add(resources, nb);
    if (i < NVMTL_NBUFAT) {
        __unsafe_unretained NVMTLRenderPipelineState *ps = _ps;
        if (ps && !(nvmtl_render_readonly(ps, 0) & (1u << i))) nvmtl_retain_write_object(cb, nb);
        if (_vbufAt[i] != nb) _vbufAt[i] = nb;
        _vbufOff[i] = off; _vbufBase[i] = 0;
    }
    nvtrace_floats("VB", (unsigned long)i, (unsigned long)off, nb->_b.map, 24);
    if (nvmtl_vk_bind_buffer(&cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, &nb->_b, off)) nvlog("setVertexBuffer: bind FAILED");
}
- (void)setVertexAccelerationStructure:(id<MTLAccelerationStructure>)as atBufferIndex:(NSUInteger)i { [self setVertexBuffer:(id<MTLBuffer>)as offset:0 atIndex:i];
    NVMTLAccelerationStructure *a = (NVMTLAccelerationStructure *)as;
    if (a && [(id)a isKindOfClass:[NVMTLAccelerationStructure class]] && a->_uid.buf && _cb) nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 31, &a->_uid, 0); }
- (void)setFragmentAccelerationStructure:(id<MTLAccelerationStructure>)as atBufferIndex:(NSUInteger)i { [self setFragmentBuffer:(id<MTLBuffer>)as offset:0 atIndex:i];
    NVMTLAccelerationStructure *a = (NVMTLAccelerationStructure *)as;
    if (a && [(id)a isKindOfClass:[NVMTLAccelerationStructure class]] && a->_uid.buf && _cb) nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_FRAGMENT, 31, &a->_uid, 0); }
- (void)setFragmentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off atIndex:(NSUInteger)i NVMTL_BORROWED {
    __unsafe_unretained NVMTLBuffer *nb = (NVMTLBuffer *)b;
    __unsafe_unretained NVMTLCommandBuffer *cb = _cb;
    if (!nb) {
        if (i < NVMTL_NBUFAT) { _fbufAt[i] = nil; _fbufOff[i] = 0; _fbufBase[i] = 0; }
        if (nvmtl_vk_bind_buffer(&cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, NULL, 0)) nvlog("setFragmentBuffer: nil unbind FAILED at index %lu", (unsigned long)i);
        return;
    }
    if (!cb->_resources) cb->_resources = [NVMTLResSet new];
    __unsafe_unretained NVMTLResSet *resources = (NVMTLResSet *)cb->_resources;
    nvmtl_resset_add(resources, nb);
    if (i < NVMTL_NBUFAT) {
        __unsafe_unretained NVMTLRenderPipelineState *ps = _ps;
        if (ps && !(nvmtl_render_readonly(ps, 1) & (1u << i))) nvmtl_retain_write_object(cb, nb);
        if (_fbufAt[i] != nb) _fbufAt[i] = nb;
        _fbufOff[i] = off; _fbufBase[i] = 0;
    }
    nvtrace_floats("FB", (unsigned long)i, (unsigned long)off, nb->_b.map, 16);
    if (nvmtl_vk_bind_buffer(&cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, &nb->_b, off)) nvlog("setFragmentBuffer: bind FAILED");
}
static void *nvmtl_bytes_ring_raw(__unsafe_unretained NVMTLCommandBuffer *cb, NSUInteger len, size_t *off);   // defined beside nvmtl_bytes_ring

static inline void nvmtl_bind_bytes_slice(__unsafe_unretained NVMTLRenderCommandEncoder *e, __unsafe_unretained NVMTLCommandBuffer *cb,
                                          __unsafe_unretained NVMTLBuffer *nb, size_t roff, BOOL ring,
                                          const void *bytes, NSUInteger len, NSUInteger i, uint32_t set) {
    if (nb->_b.map) memcpy((uint8_t *)nb->_b.map + roff, bytes, len);
    // A vertex pull must stop at this slice, even if more setBytes data follows on the ring.
    nvk_buffer slice = nb->_b;
    if (set == NVMTL_SET_VERTEX) slice.size = roff + len;
    if (nvmtl_vk_bind_buffer(&cb->_c, set, (uint32_t)i, &slice, roff)) nvlog("setBytes: bind FAILED");
    nvtrace_floats(set == NVMTL_SET_VERTEX ? "VBYTES" : "FBYTES", (unsigned long)i, 0, len >= 4 ? bytes : NULL, (int)(len / 4 > 24 ? 24 : len / 4));
    if (!ring) {
        if (!cb->_scratch) cb->_scratch = [NSMutableArray new];
        [cb->_scratch addObject:nb];
    }
    if (i >= NVMTL_NBUFAT) return;
    if (set == NVMTL_SET_VERTEX) {
        if (e->_vbufAt[i] != nb) e->_vbufAt[i] = nb;
        e->_vbufOff[i] = e->_vbufBase[i] = roff;
    } else if (set == NVMTL_SET_FRAGMENT) {
        if (e->_fbufAt[i] != nb) e->_fbufAt[i] = nb;
        e->_fbufOff[i] = e->_fbufBase[i] = roff;
    }
}
// No ring, or the data is too long for it: a buffer of its own.
static __attribute__((noinline)) void nvmtl_bind_bytes_alone(__unsafe_unretained NVMTLRenderCommandEncoder *e, const void *bytes,
                                                             NSUInteger len, NSUInteger i, uint32_t set) {
    NVMTLBuffer *nb = [NVMTLBuffer new];
    if (nvmtl_vk_buffer_create(len < 16 ? 16 : len, 1, &nb->_b)) { nvlog("setBytes: buffer create FAILED"); return; }
    __unsafe_unretained NVMTLCommandBuffer *cb = e->_cb;
    nvmtl_bind_bytes_slice(e, cb, nb, 0, NO, bytes, len, i, set);
}
static void nvmtl_bind_bytes(__unsafe_unretained NVMTLRenderCommandEncoder *e, const void *bytes, NSUInteger len, NSUInteger i, uint32_t set) {
    __unsafe_unretained NVMTLCommandBuffer *cb = e->_cb;
    size_t roff = 0;
    __unsafe_unretained NVMTLBuffer *nb = (__bridge NVMTLBuffer *)nvmtl_bytes_ring_raw(cb, len, &roff);
    if (!nb) { nvmtl_bind_bytes_alone(e, bytes, len, i, set); return; }
    nvmtl_bind_bytes_slice(e, cb, nb, roff, YES, bytes, len, i, set);
}
- (void)nvmtlBindBytes:(const void *)bytes length:(NSUInteger)len atIndex:(NSUInteger)i set:(uint32_t)set { nvmtl_bind_bytes(self, bytes, len, i, set); }
- (void)setVertexBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i { nvmtl_bind_bytes(self, b, l, i, NVMTL_SET_VERTEX); }
- (void)setFragmentBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i { nvmtl_bind_bytes(self, b, l, i, NVMTL_SET_FRAGMENT); }
- (void)setVertexTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i {
    NVMTLTexture *nt = (NVMTLTexture *)t;
    if (!nt) {
        if (i < NVMTL_CTEX_SLOTS) {
            nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, NULL, NULL);
            nvmtl_vk_bind_storage_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, NULL, NULL, 0);
        }
        return;
    }
    nvmtl_retain_resource(_cb, nt);
    if (nvmtl_usage_wants_storage(nt->_usage)) nvmtl_retain_write(_cb, nt);
    nvmtl_surface_in_for_cb(_cb, nt);
    if (nvmtl_heap_storage(nt)) _cb->_c.heap_writes = 1;
    [self nvmtlPrepareTexture:nt]; [self nvmtlReadsTarget:nt];
    if (nt->_usage & MTLTextureUsageShaderAtomic) nvmtl_surf_dirty_full(_cb, nt);
    if (nt->_tbView) nvmtl_vk_bind_texel_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, nt->_tbView, nt->_tbStorage);
    else {
    if (nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, [nt nvsampleview], nvmtl_cube_token(nt))) nvlog("setVertexTexture: bind FAILED");
    nvmtl_vk_bind_storage_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, nt->_stex ? [nt nvview] : NULL, nvmtl_level_token(nt), 0);
    }
}
- (void)setFragmentTexture:(id<MTLTexture>)t atTextureIndex:(NSUInteger)ti samplerState:(id<MTLSamplerState>)s atSamplerIndex:(NSUInteger)si {
    [self setFragmentTexture:t atIndex:ti];
    [self setFragmentSamplerState:s atIndex:si];
}
- (void)setVertexTexture:(id<MTLTexture>)t atTextureIndex:(NSUInteger)ti samplerState:(id<MTLSamplerState>)s atSamplerIndex:(NSUInteger)si {
    [self setVertexTexture:t atIndex:ti];
    [self setVertexSamplerState:s atIndex:si];
}
- (void)useResidencySet:(id<MTLResidencySet>)r {}
- (void)useResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n {}
- (void)setFragmentSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i {
    NVMTLSamplerState *ns = (NVMTLSamplerState *)s;
    if (i >= 16 || nvmtl_vk_bind_sampler(&_cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, ns ? &ns->_s : NULL)) {
        nvlog("setFragmentSamplerState: invalid index or bind failure"); return;
    }
    NSDictionary *ps = ns ? ns->_pixelState : nil;
    uint16_t pid = ps ? ns->_pixelId : 0;
    if (ps && !pid && !_pixClampCustom) [self nvmtlStartCustomSamplers];
    _fPixDict[i] = ps;
    if (!_pixClampCustom) {
        if (_fPixId[i] != pid) {
            _fPixId[i] = pid;
            if (pid) _fPixMask |= (uint16_t)(1u << i); else _fPixMask &= (uint16_t)~(1u << i);
            _svFastValid = NO;
        }
    } else {
        [self nvmtlEnsureSamplerDicts];
        if (nvmtl_pixel_sampler_update(_fragmentSamplers, kNVMTLSampIdxStr[i], ps)) _pixelSamplerKey = nil;
    }
    nvtrace("FRAGMENT SAMPLER[%lu] pixel=%d bound=%d",(unsigned long)i,ps!=nil,ns!=nil);
    if(ns) { if (!_cb->_resources) _cb->_resources=[NVMTLResSet new];[_cb->_resources addObject:ns]; }
}
- (void)setVertexSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i {
    NVMTLSamplerState *ns = (NVMTLSamplerState *)s;
    if (i >= 16 || nvmtl_vk_bind_sampler(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, ns ? &ns->_s : NULL)) {
        nvlog("setVertexSamplerState: invalid index or bind failure"); return;
    }
    NSDictionary *ps = ns ? ns->_pixelState : nil;
    uint16_t pid = ps ? ns->_pixelId : 0;
    if (ps && !pid && !_pixClampCustom) [self nvmtlStartCustomSamplers];
    _vPixDict[i] = ps;
    if (!_pixClampCustom) {
        if (_vPixId[i] != pid) {
            _vPixId[i] = pid;
            if (pid) _vPixMask |= (uint16_t)(1u << i); else _vPixMask &= (uint16_t)~(1u << i);
            _svFastValid = NO;
        }
    } else {
        [self nvmtlEnsureSamplerDicts];
        if (nvmtl_pixel_sampler_update(_vertexSamplers, kNVMTLSampIdxStr[i], ps)) _pixelSamplerKey = nil;
    }
    nvtrace("VERTEX SAMPLER[%lu] pixel=%d bound=%d",(unsigned long)i,ps!=nil,ns!=nil);
    if(ns) { if (!_cb->_resources) _cb->_resources=[NVMTLResSet new];[_cb->_resources addObject:ns]; }
}
static char kNVMTLSnapViewsKey;
static NVMTLTexture *nvmtl_snap_view_for(NVMTLTexture *snap, NVMTLTexture *nt) {
    if (!snap || !nt || nt->_tbView || nt->_baseLevel || nt->_baseSlice || [nt textureType] != MTLTextureType2D)
        return nil;
    const MTLPixelFormat fmt = nt.pixelFormat;
    if (fmt == snap.pixelFormat && !nt->_hasSwz) return snap;
    const MTLTextureSwizzleChannels sw = nt.swizzle;
    const uint64_t key = ((uint64_t)fmt << 16) | ((uint64_t)(sw.red & 0xf) << 12) |
                         ((uint64_t)(sw.green & 0xf) << 8) | ((uint64_t)(sw.blue & 0xf) << 4) | (uint64_t)(sw.alpha & 0xf);
    @synchronized (snap) {
        NSMutableDictionary *views = objc_getAssociatedObject(snap, &kNVMTLSnapViewsKey);
        NVMTLTexture *v = views ? views[@(key)] : nil;
        if (v) return v;
        v = (NVMTLTexture *)[snap newTextureViewWithPixelFormat:fmt textureType:MTLTextureType2D
                                                         levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1) swizzle:sw];
        if (v) {
            if (!views) {
                views = [NSMutableDictionary new];
                objc_setAssociatedObject(snap, &kNVMTLSnapViewsKey, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            views[@(key)] = v;
        }
        return v;
    }
}
static inline float nvmtl_lin_to_srgb(float c) {
    if (!(c > 0.0f)) return 0.0f;
    if (c >= 1.0f) return 1.0f;
    return (c <= 0.0031308f) ? (c * 12.92f) : (1.055f * powf(c, 1.0f / 2.4f) - 0.055f);
}
static inline float nvmtl_srgb_to_lin(float c) {
    if (!(c > 0.0f)) return 0.0f;
    if (c >= 1.0f) return 1.0f;
    return (c <= 0.04045f) ? (c / 12.92f) : powf((c + 0.055f) / 1.055f, 2.4f);
}
- (void)nvmtlAccumPassDirtyBounds {
    if (!_cb || !_begun) return;
    const nvk_cmdbuf *c = &_cb->_c;
    if (c->dr_state == 0) return;
    if (c->dr_state != 1) {
        for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
            NVMTLTexture *root = _colRoots[i];
            if (root && root->_surf) nvmtl_surf_dirty_full(_cb, root);
        }
        return;
    }
    const int32_t x0 = c->dr_x0, y0 = c->dr_y0, x1 = c->dr_x1, y1 = c->dr_y1;
    if (x1 <= x0 || y1 <= y0) return;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) {
        NVMTLTexture *root = _colRoots[i];
        if (!root || !root->_surf) continue;
        if (c->dr_count > 0u && c->dr_count <= NVMTL_DIRTY_MAX) {
            for (uint32_t r = 0; r < c->dr_count; r++) {
                const int32_t rx0 = c->dr_rects[r].x, ry0 = c->dr_rects[r].y;
                const int32_t rx1 = rx0 + (int32_t)c->dr_rects[r].w, ry1 = ry0 + (int32_t)c->dr_rects[r].h;
                nvmtl_surf_dirty_accum(_cb, root, rx0, ry0, rx1, ry1);
            }
        } else {
            nvmtl_surf_dirty_accum(_cb, root, x0, y0, x1, y1);
        }
    }
}
static inline BOOL nvmtl_tex_subresource_overlaps(NVMTLTexture *nt, uint32_t attLevel, uint32_t attLayer, uint32_t attLayers) {
    const nvk_image *ni = [nt nvi];
    const uint32_t nMips = nt->_parent ? (nt->_mips ? nt->_mips : 1u) : (ni->mips ? ni->mips : 1u);
    const uint32_t nSlices = nt->_parent ? (nt->_viewSlices ? nt->_viewSlices : 1u) : (ni->layers ? ni->layers : 1u);
    const uint32_t lv0 = nt->_baseLevel;
    const uint32_t sl0 = nt->_baseSlice;
    const uint32_t al = attLayers ? attLayers : 1u;
    return (attLevel >= lv0 && attLevel < lv0 + nMips) && (attLayer < sl0 + nSlices) && (sl0 < attLayer + al);
}
- (void)nvmtlFallbackSnapSlotsToDirect {
    _snap = nil;
    for (uint32_t w = 0; w < 2; w++) {
        uint64_t bits = _selfTexSnapSlots[w];
        while (bits) {
            const uint32_t slot = (w << 6) + (uint32_t)__builtin_ctzll(bits);
            bits &= bits - 1;
            if (_selfTexSnapOrigView[slot]) {
                (void)nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_FRAGMENT, slot, _selfTexSnapOrigView[slot], NULL);
                _selfTexSnapOrigView[slot] = NULL;
            }
        }
        _selfTexDirectSlots[w] |= _selfTexSnapSlots[w];
        _selfTexSnapSlots[w] = 0;
    }
    _selfTexDirect = (_selfTexDirectSlots[0] != 0 || _selfTexDirectSlots[1] != 0);
    _cb->_c.self_tex = _selfTexDirect ? 1 : 0;
    _cb->_c.self_tex_slots[0] = _selfTexDirectSlots[0];
    _cb->_c.self_tex_slots[1] = _selfTexDirectSlots[1];
}
- (void)nvmtlEnsurePassGeneralForSelfTex {
    if (!_selfTexDirect || !_begun || !_cb->_c.in_rp || _cb->_c.pass_fetch || !_ps) return;
    [self nvmtlAccumPassDirtyBounds];
    NVMTLRenderPipelineState *saved = _ps;
    const uint32_t oldLoad = _pass.load;
    [self nvmtlSuspendPass];
    _begun = NO;
    _pass.force_general |= 1u;
    _pass.load |= NVMTL_LOAD_ALL;
    [self setRenderPipelineState:saved];
    if (_begun) _pass.load = oldLoad;
}
- (void)nvmtlSnapshotIsCurrent {
    _snapReady = YES; _snapMark = _segDraws;
    (void)nvmtl_vk_snapshot_dirty_rects(&_cb->_c, NULL, 0, NULL);
}
- (void)nvmtlEnsureSelfSnapForDraw {
    if (__builtin_expect(_selfTexDirect && !_cb->_c.pass_fetch, 0)) [self nvmtlEnsurePassGeneralForSelfTex];
    /* Decouple RT0 snapshot init from _selfTexDirect on other MRT attachments (r71 P1-02). */
    if ((_selfTexSnapSlots[0] == 0 && _selfTexSnapSlots[1] == 0) || _snapReady || !_snap || !_target) return;
    if (_refused) return;
    NVMTLTexture *root = _target->_parent ?: _target;
    if ([root nvi]->samples > 1 || [root nvi]->layers > 1 || [root nvi]->mips > 1
        || [root nvi]->fmt != [_snap nvi]->fmt
        || [root nvi]->w != [_snap nvi]->w || [root nvi]->h != [_snap nvi]->h) return;
    if (!_begun) {
        int rc;
        if (_snapInitialLoad || _segDraws) {   // also a pass that is only interrupted: its draws are in the target
            rc = nvmtl_vk_cmd_copy_image(&_cb->_c, [root nvi], 0, 0, [_snap nvi], 0, 0, [root nvi]->w, [root nvi]->h);
        } else {
            double scv[4] = { _pass.clear[0][0], _pass.clear[0][1], _pass.clear[0][2], _pass.clear[0][3] };
            const int passSrgb = nvmtl_vk_srgb_format(_pass.colfmt[0]);
            const int snapSrgb = nvmtl_vk_srgb_format([_snap nvi]->fmt);
            if (passSrgb && !snapSrgb) {
                scv[0] = nvmtl_lin_to_srgb(scv[0]); scv[1] = nvmtl_lin_to_srgb(scv[1]); scv[2] = nvmtl_lin_to_srgb(scv[2]);
            } else if (!passSrgb && snapSrgb) {
                scv[0] = nvmtl_srgb_to_lin(scv[0]); scv[1] = nvmtl_srgb_to_lin(scv[1]); scv[2] = nvmtl_srgb_to_lin(scv[2]);
            }
            rc = nvmtl_vk_cmd_clear_image(&_cb->_c, [_snap nvi], scv);
        }
        if (!rc) [self nvmtlSnapshotIsCurrent];
        else [self nvmtlFallbackSnapSlotsToDirect];
    } else if (_cb->_c.in_rp && _ps) {
        [self nvmtlAccumPassDirtyBounds];
        NVMTLRenderPipelineState *saved = _ps;
        const uint32_t oldLoad = _pass.load;
        [self nvmtlSuspendPass]; _begun = NO;
        int rc;
        if (_segDraws == 0 && !_snapInitialLoad && _pass.w == [root nvi]->w && _pass.h == [root nvi]->h) {
            double scv[4] = { _pass.clear[0][0], _pass.clear[0][1], _pass.clear[0][2], _pass.clear[0][3] };
            const int passSrgb = nvmtl_vk_srgb_format(_pass.colfmt[0]);
            const int snapSrgb = nvmtl_vk_srgb_format([_snap nvi]->fmt);
            if (passSrgb && !snapSrgb) {
                scv[0] = nvmtl_lin_to_srgb(scv[0]); scv[1] = nvmtl_lin_to_srgb(scv[1]); scv[2] = nvmtl_lin_to_srgb(scv[2]);
            } else if (!passSrgb && snapSrgb) {
                scv[0] = nvmtl_srgb_to_lin(scv[0]); scv[1] = nvmtl_srgb_to_lin(scv[1]); scv[2] = nvmtl_srgb_to_lin(scv[2]);
            }
            rc = nvmtl_vk_cmd_clear_image(&_cb->_c, [_snap nvi], scv);
        } else {
            rc = nvmtl_vk_cmd_copy_image(&_cb->_c, [root nvi], 0, 0, [_snap nvi], 0, 0, [root nvi]->w, [root nvi]->h);
        }
        if (!rc) [self nvmtlSnapshotIsCurrent];
        else [self nvmtlFallbackSnapSlotsToDirect];
        _pass.load |= NVMTL_LOAD_ALL;
        [self setRenderPipelineState:saved];
        if (_begun) _pass.load = oldLoad;
    }
}
- (void)nvmtlClearFragmentTextureAtIndex:(NSUInteger)i {
    if (i < 128) {
        _selfTexSnapSlots[i >> 6] &= ~(1ULL << (i & 63));
        _selfTexSnapOrigView[i] = NULL;
        _selfTexDirectSlots[i >> 6] &= ~(1ULL << (i & 63));
        (void)nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, NULL, NULL);
        (void)nvmtl_vk_bind_storage_view(&_cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, NULL, NULL, 0);
    }
    _selfTexDirect = (_selfTexDirectSlots[0] != 0 || _selfTexDirectSlots[1] != 0);
    _cb->_c.self_tex = _selfTexDirect ? 1 : 0;
    _cb->_c.self_tex_slots[0] = _selfTexDirectSlots[0];
    _cb->_c.self_tex_slots[1] = _selfTexDirectSlots[1];
}
- (void)setFragmentTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i {
#if !NVMTL_RELEASE
    if (i < 64) _dumpTex[i] = t;
#endif
    NVMTLTexture *nt = (NVMTLTexture *)t;
    if (!nt) {
        [self nvmtlClearFragmentTextureAtIndex:i];
        return;
    }
    if (i < 128) {
        _selfTexSnapSlots[i >> 6] &= ~(1ULL << (i & 63));
        _selfTexSnapOrigView[i] = NULL;
        _selfTexDirectSlots[i >> 6] &= ~(1ULL << (i & 63));
    }
    { static unsigned left; static int armed; const unsigned m = nvmtl_xe_live_mask_r(1);
      if (!(m & 128)) armed = 0; else if (!armed) { armed = 1; left = 400; }
      if ((m & 128) && left && _target && getprogname() && !strcmp(getprogname(), "WindowServer")) { left--;
          NVMTLTexture *r = nt->_parent ?: nt;
          nvlog_raw("xe-pass ftex %lu: tgt %ux%u <- %ux%u fmt %lu (parent fmt %lu, vk %u) surf %u view %d mips %u", (unsigned long)i, [(_target->_parent ?: _target) nvi]->w,
                [(_target->_parent ?: _target) nvi]->h, [r nvi]->w, [r nvi]->h, (unsigned long)nt->_fmt, (unsigned long)r->_fmt, [nt nvi]->fmt, r->_surf ? (unsigned)IOSurfaceGetID(r->_surf) : 0u, nt->_parent != nil, nt->_mips); } }
    nvmtl_retain_resource(_cb, nt);
    if (nvmtl_usage_wants_storage(nt->_usage)) nvmtl_retain_write(_cb, nt);
    nvmtl_surface_cpu_dump(nt->_parent ? nt->_parent : nt);
    nvmtl_surface_in_for_cb(_cb, nt);
    if (nvmtl_heap_storage(nt)) _cb->_c.heap_writes = 1;
    [self nvmtlPrepareTexture:nt];
    if (_pass.ds && [nt->_parent ?: nt nvi] == _pass.ds) [self nvmtlReadsTarget:nt];
    if (nt->_usage & MTLTextureUsageShaderAtomic) nvmtl_surf_dirty_full(_cb, nt);
    // Defer snapshot copy/clear until a draw actually executes while a self-sampled target slot is bound,
    // so passes that never self-sample pay zero copies and zero render-pass splits.
    NVMTLTexture *ntRoot = nt->_parent ?: nt;
    NVMTLTexture *tgtRoot = _target ? (_target->_parent ?: _target) : nil;
    const BOOL overlapsTgt = tgtRoot && ntRoot == tgtRoot
        && nvmtl_tex_subresource_overlaps(nt, _pass.col_level[0], _pass.col_layer[0], _pass.layers);
    BOOL directSelfTex = NO;
    if (overlapsTgt && !(nvmtl_xe_live_mask_r(1) & 256)) {
        const BOOL fullTarget = !_target->_baseLevel && !_target->_baseSlice && !_pass.col_level[0] && !_pass.col_layer[0];
        const BOOL fullSample = !nt->_tbView && !nt->_baseLevel && !nt->_baseSlice && [nt textureType] == MTLTextureType2D;
        NVMTLTexture *root = tgtRoot;
        BOOL subOk = YES;
        for (unsigned k = 1; k < NVMTL_NCOL; ++k)
            if (_pass.col[k] && _pass.col[k]->samples > 1) subOk = NO;
        if (!_snap && fullTarget && fullSample && subOk
            && _passSamples <= 1 && !_visBuf && !_visActive
            && [root nvi]->samples <= 1 && [root nvi]->layers <= 1 && [root nvi]->mips <= 1) {
            NVMTLTexture *made = nvmtl_self_snap(root, YES);
            if (made && [root nvi]->fmt == [made nvi]->fmt && [root nvi]->w == [made nvi]->w && [root nvi]->h == [made nvi]->h) {
                if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
                [_cb->_resources addObject:made];
                nvmtl_retain_write(_cb, made);
                _snap = made;
                _pass.track_dirty = 1u;
                if (_begun && _cb->_c.in_rp && !_cb->_c.track_dirty) {
                    _cb->_c.track_dirty = 1u;
                    if (_segDraws > 0) { _cb->_c.dr_state = 2; _cb->_c.dr_count = 0; }
                }
            }
        }
        NVMTLTexture *sv = (_snap && fullTarget && fullSample) ? nvmtl_snap_view_for(_snap, nt) : nil;
        if (sv && i < 128) {
            _selfTexSnapOrigView[i] = [nt nvsampleview];
            nvmtl_retain_resource(_cb, sv);
            nt = sv;
            _selfTexSnapSlots[i >> 6] |= (1ULL << (i & 63));
        } else {
            directSelfTex = YES;
        }
    } else if (overlapsTgt) {
        directSelfTex = YES;
    } else {
        for (unsigned k = 0; k < NVMTL_NCOL; ++k) {
            if (_colRoots[k] && _colRoots[k] == ntRoot
                && nvmtl_tex_subresource_overlaps(nt, _pass.col_level[k], _pass.col_layer[k], _pass.layers)) {
                directSelfTex = YES;
                break;
            }
        }
    }
    if (directSelfTex && i < 128) _selfTexDirectSlots[i >> 6] |= (1ULL << (i & 63));
    _selfTexDirect = (_selfTexDirectSlots[0] != 0 || _selfTexDirectSlots[1] != 0);
    _cb->_c.self_tex = _selfTexDirect ? 1 : 0;
    _cb->_c.self_tex_slots[0] = _selfTexDirectSlots[0];
    _cb->_c.self_tex_slots[1] = _selfTexDirectSlots[1];
    if (g_ws_trace >= 0 && i < 16) { _wtTex[i][0] = nvmtl_surf_id(nt); _wtTex[i][1] = [nt nvi]->w; _wtTex[i][2] = [nt nvi]->h; }
    { NVMTLTexture *rt = nt->_parent ? nt->_parent : nt; nvtrace("FTEX[%lu] %ux%u surf %u view %d", (unsigned long)i, [nt nvi]->w, [nt nvi]->h,
        rt->_surf ? (unsigned)IOSurfaceGetID(rt->_surf) : 0u, nt->_parent != nil); }
    if (nt->_tbView) nvmtl_vk_bind_texel_view(&_cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, nt->_tbView, nt->_tbStorage);
    else {
    if (nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, [nt nvsampleview], nvmtl_cube_token(nt))) nvlog("setFragmentTexture: bind FAILED");
    nvmtl_vk_bind_storage_view(&_cb->_c, NVMTL_SET_FRAGMENT, (uint32_t)i, nt->_stex ? [nt nvview] : NULL, nvmtl_level_token(nt), 0);
    if (!nt->_stex && nvmtl_usage_shader_writes(nt->_usage)) {
        // a fragment shader writing a texture that has no storage view writes the dummy: say which texture, once per shape
        // OpenGL rebinds every texture before each draw, and its textures carry ShaderWrite: this runs thousands of times
        // a frame, so the shape is a packed integer in a small table, with no string or object made per bind.
        static uint64_t seen[64]; static int nseen; static os_unfair_lock sl = OS_UNFAIR_LOCK_INIT;
        const uint64_t k = ((uint64_t)nt.pixelFormat << 40) ^ ((uint64_t)nt->_usage << 8) ^ (uint64_t)nt.textureType ^ 0x8000000000000000ull;
        BOOL fresh = YES;
        os_unfair_lock_lock(&sl);
        for (int q = 0; q < nseen; q++) if (seen[q] == k) { fresh = NO; break; }
        if (fresh && nseen < 64) seen[nseen++] = k; else if (fresh) fresh = NO;   // a full table says nothing more
        os_unfair_lock_unlock(&sl);
        if (fresh) nvlog("setFragmentTexture: texture %lu allows shader writes but has no storage view (pixelFormat %lu, usage 0x%lx, type %lu, image storage %u) - a fragment write to it goes to the dummy",
                         (unsigned long)i, (unsigned long)nt.pixelFormat, (unsigned long)nt->_usage, (unsigned long)nt.textureType, [nt nvi]->storage);
    }
    }
}
- (void)nvmtlXePassDraw:(NSUInteger)n {
    // xe-live bit 128: the pipeline and blend of each WindowServer draw, to follow the software cursor's save and restore
    static unsigned left; static int armed; const unsigned m = nvmtl_xe_live_mask_r(1);
    if (!(m & 128)) { armed = 0; return; } if (!armed) { armed = 1; left = 400; }
    if (!left || !_target || !getprogname() || strcmp(getprogname(), "WindowServer")) return; left--;
    NVMTLTexture *t = _target->_parent ?: _target;
    nvlog_raw("xe-pass draw tgt %ux%u surf %u n %lu fs %s blend %s", [t nvi]->w, [t nvi]->h, t->_surf ? (unsigned)IOSurfaceGetID(t->_surf) : 0u,
          (unsigned long)n, _ps ? _ps->_fname.UTF8String : "-", _ps ? _ps->_blend.UTF8String : "-");
    // bit 4096 adds the first floats of vertex buffers 0-2 and fragment buffers 0-1 as the CPU sees them at encode time (I-119)
    if (!(m & 4096) || n > 48) return;
    for (int set = 0; set < 2; set++) for (int i = 0; i < (set ? 2 : 3); i++) {
        NVMTLBuffer *b = set ? _fbufAt[i] : _vbufAt[i]; const NSUInteger off = set ? _fbufOff[i] : _vbufOff[i];
        const unsigned char *c = b ? (const unsigned char *)[b contents] : NULL;
        if (!c || off >= b->_b.size) continue;
        const size_t nf = MIN((size_t)24, (b->_b.size - off) / 4); const float *f = (const float *)(c + off);
        char line[600]; int k = snprintf(line, sizeof line, "xe-pass  %s%d +%lu:", set ? "fb" : "vb", i, (unsigned long)off);
        for (size_t j = 0; j < nf && k < (int)sizeof line - 16; j++) k += snprintf(line + k, sizeof line - k, " %.4g", f[j]);
        nvlog_raw("%s", line);
    }
}
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count
         instanceCount:(NSUInteger)instances baseInstance:(NSUInteger)baseInstance {
    if (!_begun) { nvlog("encoder: draw with no pipeline set"); return; }
    [self nvmtlEnsureSelfSnapForDraw];
    if (!_begun) return;
    [self nvmtlXePassDraw:count];
    if (![self nvmtlBindSamplerPipeline]) return;
    nvtrace("DRAW type %u | vs %s | fs %s | blend %s", (unsigned)type, _ps ? _ps->_vname.UTF8String : "-", _ps ? _ps->_fname.UTF8String : "-", _ps ? _ps->_blend.UTF8String : "-");
    if (nvmtl_trace_on()) { char bufs_[600]; nvmtl_vk_trace_buffers(&_cb->_c, bufs_, sizeof bufs_); nvtrace("  BUFS%s", bufs_); }
    if (nvmtl_vk_cmd_set_topology(&_cb->_c, (unsigned)type)) return;
    if ([self nvmtlVertexInputs]) return;
    if (g_ws_trace >= 0) [self nvmtlTraceDraw:count index:nil offset:0 wide:NO base:0];
    nvtrace("  direct start %lu count %lu instances %lu", (unsigned long)start, (unsigned long)count, (unsigned long)instances);
    nvmtl_vk_cmd_draw(&_cb->_c, (uint32_t)start, (uint32_t)count, (uint32_t)instances, (uint32_t)baseInstance);
    _segDraws++;
}
- (int)nvmtlVertexInputs {
    if (_ps && _ps->_p.tess) { static int said; if (said++ < 8) nvlog("tess: a primitive draw on a tessellation pipeline (%s) — NOT drawn "
        "(Metal requires drawPatches:)", _ps->_vname.UTF8String ?: "?"); return -1; }
    if (!_ps || !_ps->_p.vin_mask) return 0;
    nvtrace("  VIN%s", _ps->_vdesc.UTF8String ?: " ?");
    int r = nvmtl_vk_cmd_vertex_inputs(&_cb->_c, &_ps->_p, _vstride, _vstrideSet);
    if (r) nvtrace("  NOT DRAWN: a vertex buffer the descriptor names is not bound, or its dynamic stride is unset or too large");
    return r;
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)c instanceCount:(NSUInteger)i {
    [self drawPrimitives:t vertexStart:s vertexCount:c instanceCount:i baseInstance:0];
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)c {
    [self drawPrimitives:t vertexStart:s vertexCount:c instanceCount:1 baseInstance:0];
}
- (void)setTessellationFactorBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset instanceStride:(NSUInteger)instanceStride {
    NVMTLBuffer *nb = (NVMTLBuffer *)buffer;
    if (nb && ![(id)nb isKindOfClass:[NVMTLBuffer class]]) { nvlog("setTessellationFactorBuffer: not our buffer (%s) — ignored", object_getClassName(buffer)); nb = nil; }
    if (nb) nvmtl_retain_resource(_cb, nb);
    _tfb = nb; _tfbOff = offset; _tfbStride = instanceStride;
}
- (void)setTessellationFactorScale:(float)scale { _tfScale = scale; _tfScaleSet = YES; }
- (BOOL)nvmtlTessAddress:(id<MTLBuffer>)buf offset:(NSUInteger)off align:(uint64_t)al what:(const char *)what out:(uint64_t *)out {
    *out = 0; if (!buf) return YES;
    if (![(id)buf isKindOfClass:[NVMTLBuffer class]]) { nvlog("tess draw: the %s is not our buffer (%s) — NOT drawn", what, object_getClassName(buf)); return NO; }
    NVMTLBuffer *nb = (NVMTLBuffer *)buf;
    if (off >= nb->_b.size) { nvlog("tess draw: %s offset %lu is outside its %zu bytes — NOT drawn", what, (unsigned long)off, nb->_b.size); return NO; }
    nvmtl_retain_resource(_cb, nb);
    uint64_t a = nvmtl_vk_buffer_address(&nb->_b);
    if (!a) { nvlog("tess draw: the %s has no device address — NOT drawn", what); return NO; }
    a += off;
    if (a & (al - 1)) { nvlog("tess draw: the %s at offset %lu is not %llu-byte aligned — NOT drawn", what, (unsigned long)off, (unsigned long long)al); return NO; }
    *out = a; return YES;
}
- (void)nvmtlPatches:(NSUInteger)n start:(NSUInteger)start count:(NSUInteger)count pib:(id<MTLBuffer>)pib pibOff:(NSUInteger)pibOff
                cpib:(id<MTLBuffer>)cpib cpibOff:(NSUInteger)cpibOff indexed:(BOOL)indexed instances:(NSUInteger)instances
                base:(NSUInteger)base indirect:(id<MTLBuffer>)ind indOff:(NSUInteger)indOff {
    if (!_begun) { nvlog("encoder: patch draw with no pipeline set"); return; }
    [self nvmtlEnsureSelfSnapForDraw];
    if (!_begun) return;
    if (!_ps || !_ps->_p.tess) { nvlog("tess draw: the pipeline (%s) has no post-tessellation vertex function — NOT drawn", _ps ? _ps->_vname.UTF8String : "-"); return; }
    // tess_n 0: the function reads no control points, so any number goes
    if (_ps->_p.tess_n && n != _ps->_p.tess_n) { nvlog("tess draw: %lu control points per patch, %s takes %u — NOT drawn", (unsigned long)n, _ps->_vname.UTF8String ?: "?", _ps->_p.tess_n); return; }
    if (!_tfb) { nvlog("tess draw: no tessellation factor buffer is set — NOT drawn"); return; }
    if (indexed != (_ps->_p.tess_cpidx != 0)) { nvlog("tess draw: a%s draw on a pipeline whose tessellationControlPointIndexType is %u — NOT drawn",
        indexed ? "n indexed" : " non-indexed", _ps->_p.tess_cpidx); return; }
    if (indexed && !cpib) { nvlog("tess draw: drawIndexedPatches: with no control-point index buffer — NOT drawn"); return; }
    if (_tfbStride & 3) { nvlog("tess draw: factor instanceStride %lu is not a multiple of 4 — NOT drawn", (unsigned long)_tfbStride); return; }
    uint64_t fac = 0, cpx = 0, pix = 0, ia = 0;
    if (![self nvmtlTessAddress:_tfb offset:_tfbOff align:4 what:"tessellation factor buffer" out:&fac] ||
        ![self nvmtlTessAddress:pib offset:pibOff align:4 what:"patch index buffer" out:&pix] ||
        ![self nvmtlTessAddress:cpib offset:cpibOff align:(_ps->_p.tess_cpidx == 1 ? 2 : 4) what:"control-point index buffer" out:&cpx] ||
        ![self nvmtlTessAddress:ind offset:indOff align:4 what:"indirect patch-draw buffer" out:&ia]) return;
    if (![self nvmtlBindSamplerPipeline]) return;
    nvtrace("DRAW patches %lu cp | vs %s | fs %s | blend %s", (unsigned long)n, _ps->_vname.UTF8String, _ps->_fname.UTF8String, _ps->_blend.UTF8String);
    if (nvmtl_trace_on()) { char bufs_[600]; nvmtl_vk_trace_buffers(&_cb->_c, bufs_, sizeof bufs_); nvtrace("  BUFS%s", bufs_); }
    if (ind) nvtrace("  indirect patches @%lu, pib %s", (unsigned long)indOff, pib ? "yes" : "no");
    else nvtrace("  patches start %lu count %lu instances %lu base %lu, pib %s", (unsigned long)start, (unsigned long)count,
                 (unsigned long)instances, (unsigned long)base, pib ? "yes" : "no");
    if (nvmtl_vk_cmd_draw_patches(&_cb->_c, &_ps->_p, fac, (uint32_t)_tfbStride, _tfScaleSet ? _tfScale : 1.0f, cpx, pix, (uint32_t)start,
                                  (uint32_t)count, (uint32_t)instances, (uint32_t)base, ind ? &((NVMTLBuffer *)ind)->_b : NULL, indOff))
        nvtrace("  NOT DRAWN: a vertex buffer the tessellation pipeline pulls is not bound");
    else _segDraws++;
}
- (void)drawPatches:(NSUInteger)n patchStart:(NSUInteger)start patchCount:(NSUInteger)count patchIndexBuffer:(id<MTLBuffer>)pib
    patchIndexBufferOffset:(NSUInteger)pibOff instanceCount:(NSUInteger)instances baseInstance:(NSUInteger)base {
    [self nvmtlPatches:n start:start count:count pib:pib pibOff:pibOff cpib:nil cpibOff:0 indexed:NO instances:instances base:base indirect:nil indOff:0];
}
- (void)drawPatches:(NSUInteger)n patchIndexBuffer:(id<MTLBuffer>)pib patchIndexBufferOffset:(NSUInteger)pibOff
     indirectBuffer:(id<MTLBuffer>)ind indirectBufferOffset:(NSUInteger)indOff {
    if (!ind) { nvlog("drawPatches:indirectBuffer: nil"); return; }
    [self nvmtlPatches:n start:0 count:0 pib:pib pibOff:pibOff cpib:nil cpibOff:0 indexed:NO instances:0 base:0 indirect:ind indOff:indOff];
}
- (void)drawIndexedPatches:(NSUInteger)n patchStart:(NSUInteger)start patchCount:(NSUInteger)count patchIndexBuffer:(id<MTLBuffer>)pib
    patchIndexBufferOffset:(NSUInteger)pibOff controlPointIndexBuffer:(id<MTLBuffer>)cpib controlPointIndexBufferOffset:(NSUInteger)cpibOff
             instanceCount:(NSUInteger)instances baseInstance:(NSUInteger)base {
    [self nvmtlPatches:n start:start count:count pib:pib pibOff:pibOff cpib:cpib cpibOff:cpibOff indexed:YES instances:instances base:base indirect:nil indOff:0];
}
- (void)drawIndexedPatches:(NSUInteger)n patchIndexBuffer:(id<MTLBuffer>)pib patchIndexBufferOffset:(NSUInteger)pibOff
    controlPointIndexBuffer:(id<MTLBuffer>)cpib controlPointIndexBufferOffset:(NSUInteger)cpibOff
             indirectBuffer:(id<MTLBuffer>)ind indirectBufferOffset:(NSUInteger)indOff {
    if (!ind) { nvlog("drawIndexedPatches:indirectBuffer: nil"); return; }
    [self nvmtlPatches:n start:0 count:0 pib:pib pibOff:pibOff cpib:cpib cpibOff:cpibOff indexed:YES instances:0 base:0 indirect:ind indOff:indOff];
}
- (void)nvmtlVisibilityError:(NSString *)message {
    nvlog("%s", message.UTF8String);
    [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain
        code:MTLCommandBufferErrorInternal userInfo:@{NSLocalizedDescriptionKey: message}]];
}
- (void)nvmtlCloseVisibility {
    if (_visActive) {
        nvmtl_vk_cmd_end_occlusion(&_cb->_c, _visSlot);
        if (!_visRecords) _visRecords = [NSMutableArray new];
        [_visRecords addObject:@[@(_visSlot), @(_visOffset)]];
        _visActive = NO;
    } else if (_visPending) {
        if (!_visRecords) _visRecords = [NSMutableArray new];
        [_visRecords addObject:@[@(UINT32_MAX), @(_visOffset)]];
    }
    _visPending = NO;
}
- (void)nvmtlBeginVisibility {
    if (!_visPending || !_begun) return;
    uint32_t query;
    if (nvmtl_vk_cmd_alloc_occlusion(&_cb->_c, &query) ||
        nvmtl_vk_cmd_begin_occlusion(&_cb->_c, query)) {
        [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: query allocation failed at offset %zu - pass refused", (size_t)_visOffset]];
        _refused = YES; return;
    }
    _visSlot = query; _visActive = YES; _visPending = NO;
}
- (void)setVisibilityResultMode:(MTLVisibilityResultMode)mode offset:(NSUInteger)offset {
    [self nvmtlCloseVisibility];
    if (mode == MTLVisibilityResultModeDisabled) return;
    if (!_visBuf || (offset & 7) || offset > _visBuf->_b.size ||
        _visBuf->_b.size - offset < sizeof(uint64_t) || offset > 262144) {
        [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: invalid byte offset %zu", (size_t)offset]]; return;
    }
    _visOffset = offset; _visPending = YES;
    [self nvmtlBeginVisibility];
}
// One-sample depth is written through to its surface. The surface of multisampled depth is valid only after a transition
// that resolves the hierarchical depth buffer, 1.4 ms for a full screen: done where a shader is given the texture.
- (void)nvmtlPrepareTexture:(NVMTLTexture *)t {
    nvk_image *im = [t nvi];
    const BOOL storage = nvmtl_heap_storage(t);
    if (storage) {
        if (t->_tbView) return;
        uint32_t targets = 0;
        for (unsigned i = 0; i < NVMTL_NCOL; ++i)
            if (_pass.col[i] == im) targets |= NVMTL_GENERAL_COLOR(i);
        if (targets) {
            if (!(targets & ~_pass.force_general)) return;
            _pass.force_general |= targets;
            if (!_begun) return;
        } else if (nvmtl_vk_storage_ready(&_cb->_c, im)) return;
    } else if (im == _pass.ds || !nvmtl_ms_depth_unresolved(&_cb->_c, im)) return;
    const BOOL resume = _begun && _cb->_c.in_rp;
    if (resume) { [self nvmtlAccumPassDirtyBounds]; [self nvmtlSuspendPass]; _begun = NO; }
    (void)nvmtl_vk_cmd_prepare_sampled_image(&_cb->_c, im, storage);
    if (!resume) return;
    const uint32_t oldLoad = _pass.load;
    _pass.load |= NVMTL_LOAD_ALL;
    if (_ps) [self setRenderPipelineState:_ps];
    if (_begun) _pass.load = oldLoad;
}
// An attachment that this pass reads without a snapshot (depth, vertex stage, argument buffer): the snapshot stands in for colour target 0 in the fragment slots only.
- (void)nvmtlReadsTarget:(NVMTLTexture *)t {
    NVMTLTexture *root = t->_parent ?: t;
    BOOL target = (_target && root == (_target->_parent ?: _target)) || (_pass.ds && [root nvi] == _pass.ds);
    for (unsigned i = 0; i < NVMTL_NCOL && !target; i++) target = _colRoots[i] == root;
    if (!target) return;
    _readsTarget = YES;
    if (_targetMark > _barMark) [self nvmtlRenderPassBarrier];   // the barrier came before the texture was named
}
// The depth format of a packed one: Depth32Float_Stencil8 resolves its depth into Depth32Float and back.
static uint32_t nvmtl_depth_part(uint32_t f) { return f >= VK_FORMAT_D16_UNORM_S8_UINT ? f - (VK_FORMAT_D16_UNORM_S8_UINT - VK_FORMAT_D16_UNORM) : f; }
// Vulkan has one depth/stencil resolve view. Resolve each selected aspect to its own subresource.
- (void)nvmtlResolveDepthStencil {
    if ((!_depthResolve && !_stencilResolve) || _pass.ds->samples <= 1) return;
    NVMTLTexture *resolved = nil;   // of a pair: both aspects in one image, so a stencil filter can follow the depth
    for (unsigned stencil = 0; stencil < 2; ++stencil) {
        MTLRenderPassAttachmentDescriptor *a = stencil ? (MTLRenderPassAttachmentDescriptor *)_stencilResolve : _depthResolve;
        if (!a.texture || (a.storeAction != MTLStoreActionMultisampleResolve && a.storeAction != MTLStoreActionStoreAndMultisampleResolve)) continue;
        NVMTLTexture *r = (NVMTLTexture *)a.resolveTexture;
        NVMTLTexture *src = (NVMTLTexture *)a.texture;
        if (![r isKindOfClass:[NVMTLTexture class]] || r.sampleCount != 1 ||
            (stencil ? [r nvi]->fmt != [src nvi]->fmt : nvmtl_depth_part([r nvi]->fmt) != nvmtl_depth_part(_pass.ds->fmt)) || a.resolveLevel >= r.mipmapLevelCount || a.resolveSlice > UINT32_MAX - r->_baseSlice ||
            (r->_parent && a.resolveSlice + _pass.layers > r->_viewSlices) || ![src isKindOfClass:[NVMTLTexture class]] ||
            (!_aspectCopy && ([src nvi] != _pass.ds || a.level + src->_baseLevel != _pass.ds_level || a.slice + src->_baseSlice != _pass.ds_layer))) {
            nvlog("encoder: %s resolve left out: its texture does not match the attachment", stencil ? "stencil" : "depth"); continue;
        }
        nvk_pass ps = { .w = _pass.w, .h = _pass.h, .layers = _pass.layers, .load = NVMTL_LOAD_ALL,
            .ds = _pass.ds, .dsview = _pass.dsview, .ds_level = _pass.ds_level, .ds_layer = _pass.ds_layer,
            .dres = [r nvi], .dres_level = r->_baseLevel + (uint32_t)a.resolveLevel,
            .dres_layer = r->_baseSlice + (uint32_t)a.resolveSlice, .sample_pattern = _pass.sample_pattern };
        uint32_t w, h;
        if (nvmtl_vk_cmd_attachment_view_n(&_cb->_c, ps.dres, 1, ps.dres_level, ps.dres_layer, ps.layers,
                                           0, 0, &ps.dresview, &w, &h)) {
            nvlog("encoder: %s resolve left out: no such slice or level", stencil ? "stencil" : "depth"); continue;
        }
        ps.w = MIN(ps.w, w); ps.h = MIN(ps.h, h);
        if (_aspectCopy) {
            if (!resolved && !(resolved = nvmtl_depth_pair(_cb, _pass.w, _pass.h, _pass.ds->fmt, 1, _pass.layers))) {
                [self nvmtlSamplePositionError:@"Failed to allocate combined depth/stencil resolve target"]; return;
            }
            ps.dres = &resolved->_i; ps.dresview = resolved->_i.view; ps.dres_level = ps.dres_layer = 0;
        }
        if (!stencil) ps.dresmode = 1u + (uint32_t)_depthResolve.depthResolveFilter;
        else {
            ps.sresmode = 1;
            if (_stencilResolve.stencilResolveFilter == MTLMultisampleStencilResolveFilterDepthResolvedSample)
                ps.stencil_depth_filter = (uint32_t)_depthResolve.depthResolveFilter;
        }
        NVMTLTexture *root = r->_parent ?: r;
        if (root->_surf) nvmtl_surface_in_for_cb(_cb, root);
        nvmtl_vk_cmd_barrier(&_cb->_c);
        const uint32_t level = r->_baseLevel + (uint32_t)a.resolveLevel;
        if (nvmtl_vk_cmd_resolve_stencil(&_cb->_c, &ps) ||
            (resolved && !nvmtl_copy_aspect_layers(_cb, stencil, &resolved->_i, 0, 0, [r nvi], level, r->_baseSlice + (uint32_t)a.resolveSlice, ps.w, ps.h, ps.layers))) {
            [self nvmtlSamplePositionError:@"Depth/stencil resolve failed"]; return;
        }
        [_cb->_resources addObject:r];
        nvmtl_retain_write(_cb, root);
        root->_rtFresh = r->_rtFresh = NO;
        if (level) nvmtl_mips_written(_cb, root);
        if (root->_surf) nvmtl_surf_dirty_full(_cb, root);
    }
}
// a heap texture in an argument buffer is not named again before it is read
static void nvmtl_pass_ds_readable(nvk_cmdbuf *c, const nvk_pass *ps) {
    if (ps->ds_read && ps->ds) (void)nvmtl_vk_cmd_prepare_sampled_image(c, ps->ds, 0);
}
- (void)endEncoding {
    _over = YES;
    _svFor=nil; _svKey=nil; _svSel=nil;   // <wtl> nothing of this encoder outlives it
    _cb->_nEnd++;
#if !NVMTL_RELEASE
    if (_dumpPso) { _dumpPso = NO; [self nvmtlDumpBoundFragmentBuffers]; }
#endif
    [self nvmtlCloseVisibility];
    uint32_t resolved = 0;
    if (_begun) {
        [self nvmtlAccumPassDirtyBounds];
        resolved = _cb->_c.pass_resolved;
        nvmtl_vk_cmd_end_render(&_cb->_c);
        if (!_refused && _pass.ds) [self nvmtlResolveDepthStencil];
        nvmtl_pass_ds_readable(&_cb->_c, &_pass);
    }
    if (_cb->_c.parked_tex_active[0]) nvmtl_vk_parked_textures_keep(&_cb->_c, NVMTL_SET_VERTEX, NULL);
    if (_cb->_c.parked_tex_active[1]) nvmtl_vk_parked_textures_keep(&_cb->_c, NVMTL_SET_FRAGMENT, NULL);
    nvmtl_vk_parked_samplers_keep(&_cb->_c, NVMTL_SET_VERTEX, 0);
    nvmtl_vk_parked_samplers_keep(&_cb->_c, NVMTL_SET_FRAGMENT, 0);
    _selfTexSnapSlots[0] = 0;
    _selfTexSnapSlots[1] = 0;
    memset(_selfTexSnapOrigView, 0, sizeof _selfTexSnapOrigView);
    _selfTexDirect = NO;
    _selfTexDirectSlots[0] = 0;
    _selfTexDirectSlots[1] = 0;
    _cb->_c.self_tex = 0;
    _cb->_c.self_tex_slots[0] = 0;
    _cb->_c.self_tex_slots[1] = 0;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) _colRoots[i] = nil;
    [self nvmtlResolveVisibility];
    if (!_begun && !_refused) [self nvmtlEmptyPass];
    if (!_refused && _aspectCopy) [self nvmtlCopySeparateAspects:YES];
    if (!_refused) [self nvmtlResolveColors:resolved];
    nvmtl_finish_heap_writes(_cb);
}
// Writes the results counted so far. An offset written before by this encoder gets the sum.
- (void)nvmtlResolveVisibility {
    // Most encoders record no visibility results and need no grouping storage.
    if (_visRecords.count) {
        NSMutableDictionary *groups = [NSMutableDictionary new];
        BOOL needScratch = NO;
        for (NSArray *record in _visRecords) {
            NSNumber *offset = record[1];
            NSMutableArray *queries = groups[offset];
            if (!queries) { queries = [NSMutableArray new]; groups[offset] = queries; }
            [queries addObject:record[0]];
            if (queries.count > 1) needScratch = YES;
        }
        // Accumulate: what the buffer holds at an offset is one more term of that offset's sum.
        const NSUInteger old = _visAccumulate || _visWritten ? 1u : 0u;
        if (old) { needScratch = YES; nvmtl_vk_cmd_barrier(&_cb->_c); }
        NVMTLBuffer *scratch = nil;
        if (needScratch) {
            scratch = [NVMTLBuffer new];
            if (nvmtl_vk_buffer_create((_visRecords.count + old * groups.count) * 8, 0, &scratch->_b)) {
                [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: accumulation scratch allocation failed"]]; scratch = nil;
            } else {
                if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new];
                [_cb->_scratch addObject:scratch];
            }
        }
        size_t cursor = 0;
        for (NSNumber *key in groups) {
            NSArray *queries = groups[key]; size_t offset = key.unsignedLongLongValue;
            const BOOL old = _visAccumulate || [_visWritten containsObject:key];
            const BOOL sum = old || queries.count > 1;
            if (sum && !scratch) continue;
            nvk_buffer *dst = sum ? &scratch->_b : &_visBuf->_b;
            size_t first = cursor;
            if (old && nvmtl_vk_cmd_copy_buffer(&_cb->_c, &_visBuf->_b, offset, &scratch->_b, cursor++ * 8, 8))
                [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: reading the earlier result failed at offset %zu", offset]];
            for (NSNumber *value in queries) {
                uint32_t query = value.unsignedIntValue;
                size_t out = sum ? cursor++ * 8 : offset;
                if (query == UINT32_MAX) {
                    if (nvmtl_vk_cmd_write_word(&_cb->_c, dst, out, 0) ||
                        nvmtl_vk_cmd_write_word(&_cb->_c, dst, out + 4, 0))
                        [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: empty result write failed at offset %zu", out]];
                } else if (nvmtl_vk_cmd_copy_occlusion(&_cb->_c, query, 1, dst, out))
                    [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: result copy failed at offset %zu", out]];
            }
            if (sum && nvmtl_vk_cmd_sum_occlusion(&_cb->_c, &scratch->_b, first,
                                                  (uint32_t)(cursor - first), &_visBuf->_b, offset))
                [self nvmtlVisibilityError:[NSString stringWithFormat:@"visibility: accumulation failed at offset %zu", offset]];
        }
        nvmtl_vk_cmd_barrier(&_cb->_c);   // the results may be read by the next command
    }
    _visRecords = nil;
}
/* Puts the resolve of colour i, when its store action asks for one, at place k of a pass. Returns its texture, or nil
   when there is nothing to resolve. */
- (NVMTLTexture *)nvmtlResolveTarget:(unsigned)i into:(nvk_pass *)ps at:(unsigned)k {
    MTLRenderPassColorAttachmentDescriptor *a = _colorResolve[i];
    if (a.storeAction != MTLStoreActionMultisampleResolve && a.storeAction != MTLStoreActionStoreAndMultisampleResolve) return nil;
    NVMTLTexture *r = (NVMTLTexture *)a.resolveTexture;
    if (_pass.col[i]->samples <= 1) return nil;   // nothing to resolve; the drawing itself is good
    if (![r isKindOfClass:[NVMTLTexture class]] || r.sampleCount != 1) {
        nvlog("encoder: colour %u resolve left out: no single-sample texture for it", i); return nil;
    }
    nvk_image *img = [r nvi];
    int a8 = 0;
    const uint32_t fmt = nvmtl_tex_attach_vkfmt(r, &a8);
    BOOL volume = img->mtl_type == MTLTextureType3D;
    NSUInteger slice = volume ? a.resolveDepthPlane : a.resolveSlice;
    if (a.resolveLevel >= r.mipmapLevelCount || slice > UINT32_MAX - r->_baseSlice ||
        (!volume && r->_parent && slice + ps->layers > r->_viewSlices) ||
        nvmtl_vk_cmd_attachment_view_n(&_cb->_c, img, 0, r->_baseLevel + (uint32_t)a.resolveLevel,
            r->_baseSlice + (uint32_t)slice, ps->layers, fmt, a8, &ps->resview[k], &ps->resw[k], &ps->resh[k])) {
        nvlog("encoder: colour %u resolve left out: no such slice or level", i); return nil;
    }
    ps->res[k] = img; ps->resfmt[k] = fmt;
    return r;
}
- (void)nvmtlResolveWritten:(NVMTLTexture *)r level:(NSUInteger)level {
    NVMTLTexture *root = r->_parent ?: r;
    [_cb->_resources addObject:r];
    nvmtl_retain_write(_cb, root);
    root->_rtFresh = r->_rtFresh = NO;
    if (r->_baseLevel || level) nvmtl_mips_written(_cb, root);
}
/* A resolve known when the drawing starts belongs to that render pass: a pass of its own costs about a tenth more, on the
   CPU and on the GPU. When the encoder has to leave the render pass, nvmtlSuspendPass drops the resolve and
   nvmtlResolveColors does it at the end: until then a shader reads the old picture from the resolve texture. Vulkan cannot
   drop it, our Mesa can; with another one every resolve waits. Shared surfaces, and a texture smaller than the pass, wait too. */
- (void)nvmtlAttachResolves {
    if (!nvmtl_vk_can_drop_resolves()) return;
    for (unsigned i = 0; i < NVMTL_NCOL; ++i) {
        if (!_colorResolve[i] || !_pass.col[i]) continue;
        NVMTLTexture *t = (NVMTLTexture *)_colorResolve[i].resolveTexture;
        if (![t isKindOfClass:[NVMTLTexture class]] || (t->_parent ?: t)->_surf) continue;
        NVMTLTexture *r = [self nvmtlResolveTarget:i into:&_pass at:i];
        if (!r) continue;
        if (_pass.resw[i] < _pass.w || _pass.resh[i] < _pass.h) { _pass.res[i] = NULL; _pass.resview[i] = NULL; continue; }
        [self nvmtlResolveWritten:r level:_colorResolve[i].resolveLevel];
    }
}
// Suspensions store MSAA samples. What the last render pass has not resolved gets a pass of its own.
- (void)nvmtlResolveColors:(uint32_t)done {
    for (unsigned i = 0; i < NVMTL_NCOL; ++i) {
        if (!_colorResolve[i] || (done & (1u << i))) continue;
        nvk_pass ps = { .w = _pass.w, .h = _pass.h, .layers = _pass.layers, .load = NVMTL_LOAD_ALL,
                        .sample_pattern = _pass.sample_pattern };
        ps.col[0] = _pass.col[i]; ps.colview[0] = _pass.colview[i]; ps.colfmt[0] = _pass.colfmt[i];
        ps.colw[0] = _pass.colw[i]; ps.colh[0] = _pass.colh[i];
        ps.col_level[0] = _pass.col_level[i]; ps.col_layer[0] = _pass.col_layer[i];
        NVMTLTexture *r = [self nvmtlResolveTarget:i into:&ps at:0];
        if (!r) continue;
        MTLRenderPassColorAttachmentDescriptor *a = _colorResolve[i];
        ps.w = MIN(ps.w, ps.resw[0]); ps.h = MIN(ps.h, ps.resh[0]);
        NVMTLTexture *root = r->_parent ?: r;
        BOOL overwrite = nvmtl_surface_full_overwrite(r, MTLRegionMake2D(0, 0, ps.w, ps.h), a.resolveLevel,
                                                      ps.res[0]->mtl_type == MTLTextureType3D ? a.resolveDepthPlane : a.resolveSlice);
        if (root->_surf && !overwrite) nvmtl_surface_in_for_cb(_cb, root);
        nvmtl_vk_cmd_barrier(&_cb->_c);
        if (nvmtl_vk_cmd_empty_pass(&_cb->_c, &ps)) {
            [self nvmtlSamplePositionError:@"Color resolve failed"]; return;
        }
        [self nvmtlResolveWritten:r level:a.resolveLevel];
        if (overwrite) nvmtl_surface_overwrite_recorded(_cb, root);
        if (root->_surf) nvmtl_surf_dirty_full(_cb, root);
    }
}
// a pass without a draw still clears and resolves
- (void)nvmtlEmptyPass {
    int kind = nvmtl_vk_pass_kind(&_pass);
    switch (kind) {
        case 1:
        case 2:
            if (kind == 2 && nvmtl_vk_cmd_empty_pass(&_cb->_c, &_pass))
                [self nvmtlSamplePositionError:@"Empty render pass failed"];
            if (!_refused && _pass.ds) [self nvmtlResolveDepthStencil];
            nvmtl_pass_ds_readable(&_cb->_c, &_pass);
            return;
        default: break;
    }
    if (_load & 1u) { static int said; if (!said++) nvlog("encoder: a Load pass with no draws — target left untouched"); return; }
    if (_target && nvmtl_vk_cmd_clear_image(&_cb->_c, [_target nvi], _pass.clear[0]))   // not _clear: DontCare at the first use means zeros
        nvlog("encoder: clear-only pass FAILED");
    else if (_target) {
        if (_pass.col_level[0] == 0u && _pass.col_layer[0] == 0u) {
            nvmtl_surf_dirty_clear(_cb, _target, _pass.clear[0]);
        } else {
            nvmtl_surf_dirty_full(_cb, _target);
        }
        nvlog("encoder: clear-only pass (%.2f %.2f %.2f %.2f)", _clear[0], _clear[1], _clear[2], _clear[3]);
    }
}
// the Vulkan dynamic state a Metal render encoder starts with, whatever this command buffer recorded before
static void nvmtl_render_default_state(nvk_cmdbuf *c) {
    const float defaultBlend[4] = { 0, 0, 0, 0 };
    nvmtl_vk_cmd_set_blend_color(c, defaultBlend);
    nvmtl_vk_cmd_set_line_width(c, 1.0f);
    (void)nvmtl_vk_cmd_set_polygon_mode(c, 0);
    c->restart_off = 0;
    nvmtl_vk_cmd_set_depth_bias(c, 0.0f, 0.0f, 0.0f);
    nvmtl_vk_cmd_set_provoking_last(c, 0);
    (void)nvmtl_vk_cmd_set_depth_clip(c, 1);
}
static inline nvk_rect nvmtl_clamp_scissor(NSUInteger x, NSUInteger y, NSUInteger w, NSUInteger h) {
    // Clamp only to Vulkan's int32 offset+extent ceiling, independent of _pass.w/_pass.h.
    int32_t rx = x > (NSUInteger)INT32_MAX ? INT32_MAX : (int32_t)x;
    int32_t ry = y > (NSUInteger)INT32_MAX ? INT32_MAX : (int32_t)y;
    uint32_t maxw = (uint32_t)(INT32_MAX - rx), maxh = (uint32_t)(INT32_MAX - ry);
    return (nvk_rect){ rx, ry, w > maxw ? maxw : (uint32_t)w, h > maxh ? maxh : (uint32_t)h };
}
- (void)nvmtlApplyViewportScissor {
    // A static-count bind invalidates the count state. Emit arrays after binding the draw variant.
    if (_vpCount > 1) { _multiViewportDirty = YES; return; }
    if (_hasVP) nvmtl_vk_cmd_set_viewport(&_cb->_c, _vp[0], _vp[1], _vp[2], _vp[3], _vp[4], _vp[5]);
    if (_hasSC) nvmtl_vk_cmd_set_scissor(&_cb->_c, (int32_t)_sc[0], (int32_t)_sc[1], _sc[2], _sc[3]);
}
- (void)nvmtlResetViewportScissor {
    if (!_hasVP && !_hasSC) return;
    if (_begun && _vpCount > 1 && _ps) nvmtl_vk_cmd_bind_pipeline(&_cb->_c, &_ps->_p);
    _hasVP = NO; _hasSC = NO; _vpCount = 0; _scCount = 0; _multiViewportDirty = NO;
    memset(_vp, 0, sizeof _vp); memset(_sc, 0, sizeof _sc);
    if (_begun) {
        nvmtl_vk_cmd_set_viewport(&_cb->_c, 0.0f, 0.0f, (float)_pass.w, (float)_pass.h, 0.0f, 1.0f);
        nvmtl_vk_cmd_set_scissor(&_cb->_c, 0, 0, _pass.w, _pass.h);
    }
}
// Metal starts every child of a parallel encoder with the default state; one real encoder replays them in turn.
// Pass-wide state (_cb, attachments, _pass/_passSig, _visBuf/_visRecords, _ps while begun) survives.
- (void)nvmtlStartChild {
    [self setDepthStencilState:nil];
    _hasRef = NO;
    [self setCullMode:MTLCullModeNone];
    [self setFrontFacingWinding:MTLWindingClockwise];
    [self nvmtlResetViewportScissor];
    [self nvmtlCloseVisibility];
    _visSlot = 0; _visOffset = 0;
    _vertexSamplers = nil; _fragmentSamplers = nil;
    _pixelSamplerKey = nil; _pixelSamplerKeys = nil;
    _svFor = nil; _svKey = nil; _svSel = nil;
    _vPixMask = 0; _fPixMask = 0;
    memset(_vPixId, 0, sizeof _vPixId); memset(_fPixId, 0, sizeof _fPixId);
    memset(_svFastV, 0, sizeof _svFastV); memset(_svFastF, 0, sizeof _svFastF);
    for (unsigned i = 0; i < 16; i++) { _vPixDict[i] = nil; _fPixDict[i] = nil; }
    _pixClampCustom = NO; _svFastValid = NO;
    _tfb = nil; _tfbOff = 0; _tfbStride = 0; _tfScale = 0.0f; _tfScaleSet = NO;
    _vstrideLarge = _vstrideSet = 0; memset(_vstride, 0, sizeof _vstride);
    _selfTexSnapSlots[0] = 0; _selfTexSnapSlots[1] = 0;
    memset(_selfTexSnapOrigView, 0, sizeof _selfTexSnapOrigView);
    _selfTexDirect = NO; _selfTexDirectSlots[0] = 0; _selfTexDirectSlots[1] = 0;
    _cb->_c.self_tex = 0; _cb->_c.self_tex_slots[0] = 0; _cb->_c.self_tex_slots[1] = 0;
    memset(_wtTex, 0, sizeof _wtTex);
    _groupDepth = 0; _dumpDepth = 0; _dumpName = nil; _dumpPso = NO; _cb->_c.skip_group = 0;
    nvmtl_render_default_state(&_cb->_c);
}
- (void)setViewport:(MTLViewport)v {
    nvtrace("VP %.4g %.4g %.4g %.4g z %.3g %.3g", v.originX, v.originY, v.width, v.height, v.znear, v.zfar);
    const BOOL wasMulti = (_vpCount > 1);
    const float x = (float)v.originX, y = (float)v.originY, w = (float)v.width, h = (float)v.height, zn = (float)v.znear, zf = (float)v.zfar;
    _vp[0] = x; _vp[1] = y; _vp[2] = w; _vp[3] = h; _vp[4] = zn; _vp[5] = zf; _hasVP = YES;
    _vpCount = 1;
    if (!_begun) return;
    if (wasMulti && _ps) nvmtl_vk_cmd_bind_pipeline(&_cb->_c, &_ps->_p);
    nvmtl_vk_cmd_set_viewport(&_cb->_c, x, y, w, h, zn, zf);
    if (__builtin_expect(wasMulti, 0)) {
        if (_hasSC) nvmtl_vk_cmd_set_scissor(&_cb->_c, (int32_t)_sc[0], (int32_t)_sc[1], _sc[2], _sc[3]);
        else nvmtl_vk_cmd_set_scissor(&_cb->_c, 0, 0, _pass.w, _pass.h);
    }
}
- (void)setViewports:(const MTLViewport *)v count:(NSUInteger)n {
    if (!v || !n) return;
    if (n == 1) { [self setViewport:v[0]]; return; }
    if (nvmtl_vk_multi_viewport()) {
        nvtrace("VP %.4g %.4g %.4g %.4g z %.3g %.3g", v[0].originX, v[0].originY, v[0].width, v[0].height, v[0].znear, v[0].zfar);
        const uint32_t cap = nvmtl_vk_max_viewports();
        const uint32_t m = n > cap ? cap : (uint32_t)n;
        for (uint32_t i = 0; i < m; i++) {
            const float x = (float)v[i].originX, y = (float)v[i].originY, w = (float)v[i].width, h = (float)v[i].height;
            _vps[i] = (nvk_viewport){ x, y, w, h, (float)v[i].znear, (float)v[i].zfar };
        }
        _vp[0] = _vps[0].x; _vp[1] = _vps[0].y; _vp[2] = _vps[0].w; _vp[3] = _vps[0].h; _vp[4] = _vps[0].zn; _vp[5] = _vps[0].zf;
        _hasVP = YES; _vpCount = (uint8_t)m;
        _multiViewportDirty = YES;
        return;
    }
    [self setViewport:v[0]];
}
- (void)setScissorRects:(const MTLScissorRect *)r count:(NSUInteger)n {
    if (!r || !n) return;
    if (n == 1) { [self setScissorRect:r[0]]; return; }
    if (nvmtl_vk_multi_viewport()) {
        nvtrace("SC %lu %lu %lu %lu", (unsigned long)r[0].x, (unsigned long)r[0].y, (unsigned long)r[0].width, (unsigned long)r[0].height);
        { static unsigned left; static int armed; const unsigned m = nvmtl_xe_live_mask_r(1);
          if (!(m & 128)) armed = 0; else if (!armed) { armed = 1; left = 400; }
          if ((m & 128) && left && getprogname() && !strcmp(getprogname(), "WindowServer")) { left--;
              nvlog_raw("xe-pass scissor %lu %lu %lu %lu", (unsigned long)r[0].x, (unsigned long)r[0].y, (unsigned long)r[0].width, (unsigned long)r[0].height); } }
        const uint32_t cap = nvmtl_vk_max_viewports();
        const uint32_t m = n > cap ? cap : (uint32_t)n;
        for (uint32_t i = 0; i < m; i++) _scs[i] = nvmtl_clamp_scissor(r[i].x, r[i].y, r[i].width, r[i].height);
        _sc[0] = (uint32_t)_scs[0].x; _sc[1] = (uint32_t)_scs[0].y; _sc[2] = _scs[0].w; _sc[3] = _scs[0].h;
        _hasSC = YES; _scCount = (uint8_t)m;
        if (!_begun) return;
        if (_vpCount > 1) { _multiViewportDirty = YES; return; }
        nvmtl_vk_cmd_set_scissor(&_cb->_c, _scs[0].x, _scs[0].y, _scs[0].w, _scs[0].h);
        return;
    }
    [self setScissorRect:r[0]];
}
- (void)setScissorRect:(MTLScissorRect)r {
    nvtrace("SC %lu %lu %lu %lu", (unsigned long)r.x, (unsigned long)r.y, (unsigned long)r.width, (unsigned long)r.height);
    { static unsigned left; static int armed; const unsigned m = nvmtl_xe_live_mask_r(1);
      if (!(m & 128)) armed = 0; else if (!armed) { armed = 1; left = 400; }
      if ((m & 128) && left && getprogname() && !strcmp(getprogname(), "WindowServer")) { left--;
          nvlog_raw("xe-pass scissor %lu %lu %lu %lu", (unsigned long)r.x, (unsigned long)r.y, (unsigned long)r.width, (unsigned long)r.height); } }
    const nvk_rect sc = nvmtl_clamp_scissor(r.x, r.y, r.width, r.height);
    _sc[0] = (uint32_t)sc.x; _sc[1] = (uint32_t)sc.y; _sc[2] = sc.w; _sc[3] = sc.h; _hasSC = YES;
    _scs[0] = sc; _scCount = 1;
    if (!_begun) return;
    if (_vpCount > 1) { _multiViewportDirty = YES; return; }
    nvmtl_vk_cmd_set_scissor(&_cb->_c, sc.x, sc.y, sc.w, sc.h);
}
- (void)setCullMode:(MTLCullMode)mode {
    const int next = (_cull & 4) | (mode == MTLCullModeFront ? 1 : mode == MTLCullModeBack ? 2 : 0);
    if (next == _cull) return;
    _cull = next;
    if (_begun) nvmtl_vk_cmd_set_cull(&_cb->_c, _cull);
}
- (void)setFrontFacingWinding:(MTLWinding)w {
    const int next = (_cull & 3) | (w == MTLWindingCounterClockwise ? 4 : 0);
    if (next == _cull) return;
    _cull = next;
    if (_begun) nvmtl_vk_cmd_set_cull(&_cb->_c, _cull);
}
- (void)nvmtlReplay:(NVMTLIndirectCommand *)c {
    if (c->_ps) [self setRenderPipelineState:c->_ps];
    if (c->_hasCull) [self setCullMode:c->_cull];
    if (c->_hasWinding) [self setFrontFacingWinding:c->_winding];
    if (c->_hasFill) [self setTriangleFillMode:c->_fill];
    if (c->_hasClip) [self setDepthClipMode:c->_clip];
    if (c->_ds) [self setDepthStencilState:c->_ds];
    if (c->_hasBias) [self setDepthBias:c->_bias slopeScale:c->_slope clamp:c->_clamp];
    for (NSArray *e in c->_vbufs) {
        if (e.count > 3) [self setVertexBuffer:e[0] offset:[e[1] unsignedLongValue] attributeStride:[e[3] unsignedLongValue] atIndex:[e[2] unsignedLongValue]];
        else [self setVertexBuffer:e[0] offset:[e[1] unsignedLongValue] atIndex:[e[2] unsignedLongValue]]; }
    for (NSArray *e in c->_fbufs) [self setFragmentBuffer:e[0] offset:[e[1] unsignedLongValue] atIndex:[e[2] unsignedLongValue]];
    for (NSArray *e in c->_obufs) [self setObjectBuffer:e[0] offset:[e[1] unsignedLongValue] atIndex:[e[2] unsignedLongValue]];
    for (NSArray *e in c->_mbufs) [self setMeshBuffer:e[0] offset:[e[1] unsignedLongValue] atIndex:[e[2] unsignedLongValue]];
    for (NSNumber *k in c->_otgLens) [self setObjectThreadgroupMemoryLength:[c->_otgLens[k] unsignedLongValue] atIndex:k.unsignedLongValue];
    if (c->_barrier) [self memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeTextures afterStages:MTLRenderStageFragment beforeStages:MTLRenderStageVertex];
    if (c->_kind == NVI_MESH_GROUPS) [self drawMeshThreadgroups:c->_grid threadsPerObjectThreadgroup:c->_otg threadsPerMeshThreadgroup:c->_tg];
    else if (c->_kind == NVI_MESH_THREADS) [self drawMeshThreads:c->_grid threadsPerObjectThreadgroup:c->_otg threadsPerMeshThreadgroup:c->_tg];
    else if (c->_kind == NVI_PATCHES) {   // the command names its own factor buffer; the encoder's stays set for the draws after this one
        NVMTLBuffer *tfb = _tfb; const NSUInteger off = _tfbOff, stride = _tfbStride;
        [self setTessellationFactorBuffer:c->_tfb offset:c->_tfbOff instanceStride:c->_tfbStride];
        [self nvmtlPatches:c->_patchN start:c->_start count:c->_count pib:c->_pib pibOff:c->_pibOff cpib:c->_ibuf cpibOff:c->_ioff
                   indexed:c->_indexed instances:c->_instances base:c->_baseInstance indirect:nil indOff:0];
        _tfb = tfb; _tfbOff = off; _tfbStride = stride;
    } else if (c->_indexed)
        [self drawIndexedPrimitives:c->_type indexCount:c->_count indexType:c->_itype indexBuffer:c->_ibuf
                  indexBufferOffset:c->_ioff instanceCount:c->_instances baseVertex:c->_baseVertex baseInstance:c->_baseInstance];
    else
        [self drawPrimitives:c->_type vertexStart:c->_start vertexCount:c->_count
               instanceCount:c->_instances baseInstance:c->_baseInstance];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)icb withRange:(NSRange)r {
    NVMTLIndirectCommandBuffer *b = (NVMTLIndirectCommandBuffer *)icb;
    if (!b) { nvlog("executeCommandsInBuffer: nil"); return; }
    if ([b nvmtlMustWait:r]) { [self nvmtlExecuteLater:b range:r from:nil offset:0]; return; }
    nvmtl_icb_used(_cb, b, r);
    [self nvmtlReplay:b range:r];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)icb indirectBuffer:(id<MTLBuffer>)buf indirectBufferOffset:(NSUInteger)off {
    if (!icb || !buf) { nvlog("executeCommandsInBuffer:indirectBuffer: nil"); return; }
    [self nvmtlExecuteLater:(NVMTLIndirectCommandBuffer *)icb range:NSMakeRange(0, 0) from:(NVMTLBuffer *)buf offset:off];
}
- (void)setDepthClipMode:(MTLDepthClipMode)mode {
    if (nvmtl_vk_cmd_set_depth_clip(&_cb->_c, mode == MTLDepthClipModeClip))
        nvlog("setDepthClipMode:%lu REFUSED — dynamic depth clamping is unavailable on this device",
              (unsigned long)mode);
}
- (void)setTriangleFillMode:(MTLTriangleFillMode)mode {
    if (nvmtl_vk_cmd_set_polygon_mode(&_cb->_c, mode == MTLTriangleFillModeLines))
        nvlog("setTriangleFillMode:%lu REFUSED — VK_EXT_extended_dynamic_state3 is not enabled on this device",
              (unsigned long)mode);
}
- (void)setDepthStencilState:(id<MTLDepthStencilState>)s {
    if ((NVMTLDepthStencilState *)s == _ds) return;
    _ds = (NVMTLDepthStencilState *)s;
    [self nvmtlApplyDepthStencil];
}
// CoreAnimation's vertices: 48 bytes at index 1, position at 0, two texture coordinates at 16 and 24
- (void)nvmtlTraceDraw:(NSUInteger)count index:(NVMTLBuffer *)b offset:(NSUInteger)off wide:(BOOL)wide base:(NSInteger)base {
    char t[160] = "", v[300] = ""; int k = 0; const uint8_t *col = NULL; float pj[4] = { 0 };
    for (int i = 0; i < 16 && k < 120; i++) if (_wtTex[i][1] > 1) k += snprintf(t + k, sizeof t - (size_t)k, " t%d=%u:%ux%u", i, _wtTex[i][0], _wtTex[i][1], _wtTex[i][2]);
    NVMTLBuffer *vb = _vbufAt[1];
    if (b && b->_b.map && vb && vb->_b.map && _ps && !strncmp(_ps->_vname.UTF8String ?: "", "fixed_vert", 10)) {
        float lo[6], hi[6]; NSUInteger n = 0;
        for (NSUInteger q = 0; q < count && q < 600; q++) {
            const size_t at = off + q * (wide ? 4 : 2); if (at + 4 > b->_b.size) break;
            const uint8_t *ip = (const uint8_t *)b->_b.map + at; const NSInteger ix = base + (wide ? (NSInteger)*(const uint32_t *)ip : *(const uint16_t *)ip);
            const size_t vo = _vbufOff[1] + (size_t)ix * 48; if (ix < 0 || vo + 48 > vb->_b.size) continue;
            const float *f = (const float *)((const uint8_t *)vb->_b.map + vo); const float x[6] = { f[0] / f[3], f[1] / f[3], f[4], f[5], f[6], f[7] };
            if (!col) col = (const uint8_t *)(f + 8);
            for (int c = 0; c < 6; c++) { if (!n || x[c] < lo[c]) lo[c] = x[c]; if (!n || x[c] > hi[c]) hi[c] = x[c]; } n++;
        }
        NVMTLBuffer *mb = _vbufAt[2];
        if (mb && mb->_b.map && _vbufOff[2] + 64 <= mb->_b.size) { const float *m = (const float *)((const uint8_t *)mb->_b.map + _vbufOff[2]); pj[0] = m[0]; pj[1] = m[5]; pj[2] = m[12]; pj[3] = m[13]; }
        if (n) snprintf(v, sizeof v, " col %02x%02x%02x%02x pj %.6f %.6f %.3f %.3f xy %.1f %.1f %.1f %.1f uv %.3f %.3f %.3f %.3f uv2 %.3f %.3f %.3f %.3f", col[0], col[1], col[2], col[3], pj[0], pj[1], pj[2], pj[3], lo[0], lo[1], hi[0], hi[1], lo[2], lo[3], hi[2], hi[3], lo[4], lo[5], hi[4], hi[5]);
    }
    nvmtl_ws_trace("D s%u %s %s n%lu sc %u %u %u %u%s%s", nvmtl_ws_trace_stack(), _ps ? _ps->_vname.UTF8String : "-", _ps ? _ps->_fname.UTF8String : "-", (unsigned long)count, _sc[0], _sc[1], _sc[2], _sc[3], t, v);
}
static __attribute__((noinline)) void nvmtl_trace_bufs(__unsafe_unretained NVMTLRenderCommandEncoder *e) {
    char bufs_[600]; nvmtl_vk_trace_buffers(&e->_cb->_c, bufs_, sizeof bufs_); nvtrace("  BUFS%s", bufs_);
}
static void nvmtl_draw_indexed(__unsafe_unretained NVMTLRenderCommandEncoder *e, MTLPrimitiveType type, NSUInteger count, MTLIndexType it,
                               __unsafe_unretained NVMTLBuffer *b, NSUInteger off, NSUInteger instances,
                               NSInteger baseVertex, NSUInteger baseInstance) {
    if (!e->_begun) { nvlog("drawIndexedPrimitives with no pipeline set"); return; }
    [e nvmtlEnsureSelfSnapForDraw];
    if (!e->_begun) return;
    [e nvmtlXePassDraw:count];
    if (!b) { nvlog("drawIndexedPrimitives with no index buffer"); return; }
    __unsafe_unretained NVMTLCommandBuffer *cb = e->_cb;
    nvmtl_retain_resource(cb, b);
    if (!nvmtl_bind_sampler_pipeline(e)) return;
    __unsafe_unretained NVMTLRenderPipelineState *ps = e->_ps;
    nvtrace("DRAW type %u | vs %s | fs %s | blend %s", (unsigned)type, ps ? ps->_vname.UTF8String : "-", ps ? ps->_fname.UTF8String : "-", ps ? ps->_blend.UTF8String : "-");
    if (nvmtl_trace_on()) nvmtl_trace_bufs(e);
    if (nvmtl_vk_cmd_set_topology(&cb->_c, (unsigned)type)) return;
    if ([e nvmtlVertexInputs]) return;
    if (g_ws_trace >= 0) [e nvmtlTraceDraw:count index:b offset:off wide:it == MTLIndexTypeUInt32 base:baseVertex];
    nvtrace("  indexed count %lu u32 %d off %lu instances %lu baseVertex %ld", (unsigned long)count, it == MTLIndexTypeUInt32, (unsigned long)off, (unsigned long)instances, (long)baseVertex);
    nvmtl_vk_cmd_draw_indexed(&cb->_c, &b->_b, off, (uint32_t)count, it == MTLIndexTypeUInt32,
                              (uint32_t)instances, (int32_t)baseVertex, (uint32_t)baseInstance);
    e->_segDraws++;
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it
                  indexBuffer:(id<MTLBuffer>)ib indexBufferOffset:(NSUInteger)off
                instanceCount:(NSUInteger)instances baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance NVMTL_BORROWED {
    nvmtl_draw_indexed(self, type, count, it, (NVMTLBuffer *)ib, off, instances, baseVertex, baseInstance);
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)t indexCount:(NSUInteger)n indexType:(MTLIndexType)it
                  indexBuffer:(id<MTLBuffer>)ib indexBufferOffset:(NSUInteger)off instanceCount:(NSUInteger)i NVMTL_BORROWED {
    nvmtl_draw_indexed(self, t, n, it, (NVMTLBuffer *)ib, off, i, 0, 0);
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)t indexCount:(NSUInteger)n indexType:(MTLIndexType)it
                  indexBuffer:(id<MTLBuffer>)ib indexBufferOffset:(NSUInteger)off NVMTL_BORROWED {
    nvmtl_draw_indexed(self, t, n, it, (NVMTLBuffer *)ib, off, 1, 0, 0);
}

- (void)setStencilReferenceValue:(uint32_t)ref { nvmtl_vk_cmd_set_stencil_ref(&_cb->_c, ref, ref); _hasRef = YES; }
- (void)setStencilFrontReferenceValue:(uint32_t)f backReferenceValue:(uint32_t)b { nvmtl_vk_cmd_set_stencil_ref(&_cb->_c, f, b); _hasRef = YES; }
- (void)setDepthBias:(float)bias slopeScale:(float)slope clamp:(float)clamp { nvmtl_vk_cmd_set_depth_bias(&_cb->_c, bias, slope, clamp); }
- (void)setBlendColorRed:(float)r green:(float)g blue:(float)b alpha:(float)a {
    float rgba[4] = { r, g, b, a }; nvmtl_vk_cmd_set_blend_color(&_cb->_c, rgba);
}
// An offset at or behind the end of a buffer leaves its slot empty. A good offset after it means that buffer, so it is bound again.
static int nvmtl_buffer_offset(NVMTLCommandBuffer *cb, uint32_t set, NSUInteger i, NVMTLBuffer *b, NSUInteger off) {
    if (!nvmtl_vk_bind_buffer_offset(&cb->_c, set, (uint32_t)i, off)) return 0;
    return b && !b->_isRingChunk && off < b->_b.size ? nvmtl_vk_bind_buffer(&cb->_c, set, (uint32_t)i, &b->_b, off) : -1;
}
- (void)setVertexBufferOffset:(NSUInteger)off atIndex:(NSUInteger)i {
    nvtrace("VBOFF[%lu] -> %lu", (unsigned long)i, (unsigned long)off);
    if (i < NVMTL_NBUFAT && _vbufAt[i]) { if (_vbufAt[i]->_isRingChunk) off += _vbufBase[i]; _vbufOff[i] = off; }   // setBytes: counted from its own bytes
    if (nvmtl_buffer_offset(_cb, NVMTL_SET_VERTEX, i, i < NVMTL_NBUFAT ? _vbufAt[i] : nil, off))
        nvlog("setVertexBufferOffset: nothing bound at vertex index %lu", (unsigned long)i);
}
- (void)nvmtlVertexStride:(NSUInteger)st atIndex:(NSUInteger)i {
    if (i >= NVMTL_NVIN) { nvlog("apps-dyn: attributeStride at vertex buffer index %lu is outside [0,%d) — ignored", (unsigned long)i, NVMTL_NVIN); return; }
    _vstrideLarge &= ~(1u << i);
    if (st == MTLAttributeStrideStatic) { _vstrideSet &= ~(1u << i); return; }
    if (st > UINT32_MAX) { nvlog("apps-dyn: attributeStride %lu at vertex buffer index %lu does not fit — the index keeps NO stride", (unsigned long)st, (unsigned long)i);
        _vstrideSet &= ~(1u << i); return; }
    if (st > nvmtl_vk_vertex_stride_limit()) _vstrideLarge |= 1u << i;
    _vstride[i] = (uint32_t)st; _vstrideSet |= 1u << i;
    nvtrace("VBSTRIDE[%lu] -> %lu", (unsigned long)i, (unsigned long)st);
}
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    [self setVertexBuffer:b offset:off atIndex:i]; [self nvmtlVertexStride:st atIndex:i]; }
- (void)setVertexBufferOffset:(NSUInteger)off attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    [self setVertexBufferOffset:off atIndex:i]; [self nvmtlVertexStride:st atIndex:i]; }
- (void)setVertexBuffers:(const id<MTLBuffer> __unsafe_unretained [])bufs offsets:(const NSUInteger *)offs
        attributeStrides:(const NSUInteger *)sts withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++)
        [self setVertexBuffer:bufs ? bufs[k] : nil offset:offs ? offs[k] : 0 attributeStride:sts ? sts[k] : MTLAttributeStrideStatic atIndex:r.location + k]; }
- (void)setVertexBytes:(const void *)b length:(NSUInteger)l attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    [self setVertexBytes:b length:l atIndex:i]; [self nvmtlVertexStride:st atIndex:i]; }
- (void)setFragmentBufferOffset:(NSUInteger)off atIndex:(NSUInteger)i {
    nvtrace("FBOFF[%lu] -> %lu", (unsigned long)i, (unsigned long)off);
    if (i < NVMTL_NBUFAT && _fbufAt[i]) { if (_fbufAt[i]->_isRingChunk) off += _fbufBase[i]; _fbufOff[i] = off; }
    if (nvmtl_buffer_offset(_cb, NVMTL_SET_FRAGMENT, i, i < NVMTL_NBUFAT ? _fbufAt[i] : nil, off))
        nvlog("setFragmentBufferOffset: nothing bound at fragment index %lu", (unsigned long)i);
}
- (void)setVertexBuffers:(const id<MTLBuffer> __unsafe_unretained [])bufs offsets:(const NSUInteger *)offs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVertexBuffer:bufs ? bufs[k] : nil offset:offs ? offs[k] : 0 atIndex:r.location + k];
}
- (void)setFragmentBuffers:(const id<MTLBuffer> __unsafe_unretained [])bufs offsets:(const NSUInteger *)offs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFragmentBuffer:bufs ? bufs[k] : nil offset:offs ? offs[k] : 0 atIndex:r.location + k];
}
- (void)setVertexTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVertexTexture:t ? t[k] : nil atIndex:r.location + k];
}
- (void)setFragmentTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFragmentTexture:t ? t[k] : nil atIndex:r.location + k];
}
- (void)setVertexSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])ss withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVertexSamplerState:ss ? ss[k] : nil atIndex:r.location + k];
}
- (void)setFragmentSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])ss withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFragmentSamplerState:ss ? ss[k] : nil atIndex:r.location + k];
}
- (void)setFragmentSamplerState:(id<MTLSamplerState>)ss lodMinClamp:(float)lo lodMaxClamp:(float)hi atIndex:(NSUInteger)i {
    [self setFragmentSamplerState:nvmtl_sampler_with_clamp(ss, lo, hi) atIndex:i];
    if (i < 16 && _fPixDict[i]) {
        if (!_pixClampCustom) [self nvmtlStartCustomSamplers];
        NSString *key = kNVMTLSampIdxStr[i];
        NSMutableDictionary *state = [_fragmentSamplers[key] mutableCopy];
        state[@"lod_min_clamp"] = @(fminf(fmaxf(lo, 0), FLT_MAX)); state[@"lod_max_clamp"] = @(fminf(fmaxf(hi, 0), FLT_MAX));
        if (nvmtl_pixel_sampler_update(_fragmentSamplers, key, state)) _pixelSamplerKey = nil;
    }
}
- (void)setVertexSamplerState:(id<MTLSamplerState>)ss lodMinClamp:(float)lo lodMaxClamp:(float)hi atIndex:(NSUInteger)i {
    [self setVertexSamplerState:nvmtl_sampler_with_clamp(ss, lo, hi) atIndex:i];
    if (i < 16 && _vPixDict[i]) {
        if (!_pixClampCustom) [self nvmtlStartCustomSamplers];
        NSString *key = kNVMTLSampIdxStr[i];
        NSMutableDictionary *state = [_vertexSamplers[key] mutableCopy];
        state[@"lod_min_clamp"] = @(fminf(fmaxf(lo, 0), FLT_MAX)); state[@"lod_max_clamp"] = @(fminf(fmaxf(hi, 0), FLT_MAX));
        if (nvmtl_pixel_sampler_update(_vertexSamplers, key, state)) _pixelSamplerKey = nil;
    }
}
- (void)setFragmentSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])ss lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r {
    for(NSUInteger k=0;k<r.length;k++) [self setFragmentSamplerState:ss ? ss[k] : nil lodMinClamp:lo ? lo[k] : 0.0f lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location+k];
}
- (void)setVertexSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])ss lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r {
    for(NSUInteger k=0;k<r.length;k++) [self setVertexSamplerState:ss ? ss[k] : nil lodMinClamp:lo ? lo[k] : 0.0f lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location+k];
}
- (void)nvmtlUseResource:(id<MTLResource>)r usage:(MTLResourceUsage)u {
    nvmtl_retain_resource(_cb, r);
    if (u & MTLResourceUsageWrite) nvmtl_retain_write(_cb, r);
    nvmtl_use_resource_sync_ex(_cb, r, u, _colRoots, &_pass);
    if ([(id)r isKindOfClass:[NVMTLTexture class]]) {
        [self nvmtlPrepareTexture:(NVMTLTexture *)r];
        [self nvmtlReadsTarget:(NVMTLTexture *)r];
    }
}
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)u { [self nvmtlUseResource:r usage:u]; }
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)u stages:(MTLRenderStages)st {
    [self nvmtlUseResource:r usage:u];
    nvtrace("USERES %s %p usage %lu stages %lu", object_getClassName(r), (__bridge void *)r, (unsigned long)u, (unsigned long)st);
}
- (void)useResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n usage:(MTLResourceUsage)u {
    for (NSUInteger i = 0; i < n; ++i) [self nvmtlUseResource:r[i] usage:u];
}
- (void)useResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n usage:(MTLResourceUsage)u stages:(MTLRenderStages)st {
    for (NSUInteger i = 0; i < n; ++i) [self nvmtlUseResource:r[i] usage:u];
    nvtrace("USERES x%lu usage %lu stages %lu", (unsigned long)n, (unsigned long)u, (unsigned long)st);
}
- (void)useHeaps:(const id<MTLHeap> __unsafe_unretained [])h count:(NSUInteger)n { nvmtl_use_heaps(_cb, h, n, self); }
- (void)useHeaps:(const id<MTLHeap> __unsafe_unretained [])h count:(NSUInteger)n stages:(MTLRenderStages)st { nvmtl_use_heaps(_cb, h, n, self); }
- (void)useHeap:(id<MTLHeap>)h { nvmtl_use_heaps(_cb, &h, 1, self); }
- (void)useHeap:(id<MTLHeap>)h stages:(MTLRenderStages)st { nvmtl_use_heaps(_cb, &h, 1, self); }
- (void)sampleCountersInBuffer:(id)sb atSampleIndex:(NSUInteger)i withBarrier:(BOOL)b { nvmtl_sample_counter(_cb, sb, i, self, b); }
- (void)nvmtlRenderPassBarrier {
    _cb->_icbBarriers++;
    if (!_begun || !_cb->_c.in_rp) {
        nvmtl_vk_cmd_barrier(&_cb->_c);
        return;
    }
    if (_segDraws == _barMark) return;   // nothing drawn since the last full barrier; the pass's external dependency covers earlier encoders
    /* Vulkan forbids ALL_COMMANDS -> ALL_COMMANDS vkCmdPipelineBarrier inside an active VkRenderPass;
     * end the physical pass, emit the full barrier, and resume with LOAD_ALL (r61). */
    [self nvmtlAccumPassDirtyBounds];
    NVMTLRenderPipelineState *saved = _ps;
    const uint32_t oldLoad = _pass.load;
    [self nvmtlSuspendPass]; _begun = NO;
    nvmtl_vk_cmd_barrier(&_cb->_c);
    _pass.load |= NVMTL_LOAD_ALL;
    if (saved) [self setRenderPipelineState:saved];
    if (_begun) _pass.load = oldLoad;
    _barMark = _segDraws;
}
// A render target barrier. `mem`: the same call also covers buffers or textures, which need a full barrier whatever happens to the snapshot.
- (void)nvmtlTargetBarrierWithMemory:(BOOL)mem {
    // <xegfx> WindowServer reaches this every frame: the three CDX lines are rate-limited downstream (samwu07)
    { static unsigned said; if (said++ < 8) nvlog("CDX barrier route: snap %d ready %d draws %u begun %d depth %d samples %u", _snap != nil, _snapReady, _segDraws, _begun, _passDepth, _passSamples); }
    if (!_begun || !_cb->_c.in_rp || _segDraws == _snapMark) {
        if (mem) [self nvmtlRenderPassBarrier];
        return;
    }
    // Restrict this correction to the observed single-colour, single-sample
    // snapshot path. Preserve all other existing barrier paths for separate work.
    BOOL subOk = YES, anyOtherCol = NO;
    for (unsigned i = 1; i < NVMTL_NCOL; ++i) {
        if (_pass.col[i]) {
            anyOtherCol = YES;
            if (_pass.col[i]->samples > 1) subOk = NO;
        }
    }
    if (!_target || !_ps || !subOk
        || _passSamples > 1 || _visBuf || _visActive
        || _target->_baseLevel || _target->_baseSlice
        || _pass.col_level[0] || _pass.col_layer[0]) {
        [self nvmtlRenderPassBarrier]; return;
    }
    if (!_snapReady) {
        if (mem || anyOtherCol || _selfTexDirect || _readsTarget) [self nvmtlRenderPassBarrier];
        else _targetMark = _segDraws;   // nobody reads the target yet: nvmtlReadsTarget: pays when somebody does
        return;
    }
    if (!_snap) { [self nvmtlRenderPassBarrier]; return; }
    NVMTLTexture *root = _target->_parent ?: _target;
    if ([root nvi]->samples > 1 || [root nvi]->layers > 1 || [root nvi]->mips > 1 || [root nvi]->fmt != [_snap nvi]->fmt
        || [root nvi]->w != [_snap nvi]->w || [root nvi]->h != [_snap nvi]->h) {
        [self nvmtlRenderPassBarrier]; return;
    }
    // A pre-pass snapshot cannot satisfy a read-after-write barrier. End the
    // physical Vulkan pass, refresh that same snapshot across up to NVMTL_DIRTY_MAX
    // disjoint dirty rects in one batched copy, and resume with LOAD.
    [self nvmtlAccumPassDirtyBounds];
    nvk_rect rects[NVMTL_DIRTY_MAX];
    uint32_t nrects = 0;
    int st = 2;
    if (nvmtl_region_on()) {
        st = nvmtl_vk_snapshot_dirty_rects(&_cb->_c, rects, NVMTL_DIRTY_MAX, &nrects);
        if (st == 0) { _snapMark = _segDraws; if (mem) [self nvmtlRenderPassBarrier]; return; }
    } else {
        (void)nvmtl_vk_snapshot_dirty_rects(&_cb->_c, NULL, 0, NULL);
    }
    if (st != 1 || nrects == 0) {
        rects[0] = (nvk_rect){ 0, 0, [root nvi]->w, [root nvi]->h };
        nrects = 1;
    }
    NVMTLRenderPipelineState *saved = _ps;
    const uint32_t oldLoad = _pass.load;
    [self nvmtlSuspendPass]; _begun = NO;
    int rc = nvmtl_vk_cmd_copy_image_rects(&_cb->_c, [root nvi], [_snap nvi], rects, nrects);
    if (mem || _selfTexDirect || _readsTarget) { nvmtl_vk_cmd_barrier(&_cb->_c); _barMark = _segDraws; _cb->_icbBarriers++; }
    _snapMark = _segDraws;
    _pass.load |= NVMTL_LOAD_ALL;
    [self setRenderPipelineState:saved];
    if (_begun) _pass.load = oldLoad;
    if (rc || !_begun) { [self nvmtlSamplePositionError:@"texture barrier: snapshot refresh/resume failed"]; return; }
    { static unsigned n; if (n++ < 8 || n % 5000 == 0) nvlog("CDX texture barrier refreshed current snapshot (%u rect(s)) and resumed LOAD [%u so far]", nrects, n); }
}
- (void)textureBarrier { [self nvmtlTargetBarrierWithMemory:NO]; }
- (void)updateFence:(id<MTLFence>)f afterStages:(MTLRenderStages)st {}
- (void)waitForFence:(id<MTLFence>)f beforeStages:(MTLRenderStages)st {
    (void)f; (void)st;
    /* MTLFence orders work across passes/encoders (already ordered by VkRenderPass external subpass
     * dependencies dep0/dep1); do NOT split an active VkRenderPass with EndRenderPass+ALL_COMMANDS (r74). */
    if (!_begun || !_cb->_c.in_rp) {
        nvmtl_vk_cmd_barrier(&_cb->_c);
    } else if (_selfTexDirect) {
        [self nvmtlTargetBarrierWithMemory:NO];
    }
}
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope afterStages:(MTLRenderStages)a beforeStages:(MTLRenderStages)b { { static unsigned said; if (said++ < 8) nvlog("CDX render barrier scope %lu", (unsigned long)scope); } if (scope & MTLBarrierScopeRenderTargets) [self nvmtlTargetBarrierWithMemory:(scope & ~(MTLBarrierScope)MTLBarrierScopeRenderTargets) != 0]; else [self nvmtlRenderPassBarrier]; }
- (void)memoryBarrierWithResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n afterStages:(MTLRenderStages)a beforeStages:(MTLRenderStages)b {
    BOOL hitsRT = NO, other = NO;
    if (r && n && _begun) {
        NVMTLTexture *tRoot = _target ? (_target->_parent ?: _target) : nil;
        for (NSUInteger k = 0; k < n; k++) {
            id res = r[k];
            if (![(id)res isKindOfClass:[NVMTLTexture class]]) { other = YES; continue; }
            NVMTLTexture *rr = ((NVMTLTexture *)res)->_parent ?: (NVMTLTexture *)res;
            BOOL target = rr == tRoot;
            for (unsigned i = 0; i < NVMTL_NCOL && !target; i++) target = _colRoots[i] == rr;
            if (target) hitsRT = YES; else other = YES;
        }
    }
    if (hitsRT) [self nvmtlTargetBarrierWithMemory:other];
    else [self nvmtlRenderPassBarrier];
}
- (void)drawPrimitives:(MTLPrimitiveType)type indirectBuffer:(id<MTLBuffer>)buf indirectBufferOffset:(NSUInteger)off {
    NVMTLBuffer *nb = (NVMTLBuffer *)buf;
    if (!nb) { nvlog("drawPrimitives:indirectBuffer: nil"); return; }
    nvmtl_retain_resource(_cb, nb);
    if (!_begun) { nvlog("drawPrimitives:indirectBuffer: no render pass"); return; }
    [self nvmtlEnsureSelfSnapForDraw];
    if (!_begun) return;
    if (![self nvmtlBindSamplerPipeline]) return;
    nvtrace("DRAW type %u | vs %s | fs %s | blend %s", (unsigned)type, _ps ? _ps->_vname.UTF8String : "-", _ps ? _ps->_fname.UTF8String : "-", _ps ? _ps->_blend.UTF8String : "-");
    if (nvmtl_trace_on()) { char bufs_[600]; nvmtl_vk_trace_buffers(&_cb->_c, bufs_, sizeof bufs_); nvtrace("  BUFS%s", bufs_); }
    if (nvmtl_vk_cmd_set_topology(&_cb->_c, (unsigned)type)) return;
    if ([self nvmtlVertexInputs]) return;
    nvmtl_vk_cmd_draw_indirect(&_cb->_c, &nb->_b, off);
    _segDraws++;
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexType:(MTLIndexType)it indexBuffer:(id<MTLBuffer>)idx
          indexBufferOffset:(NSUInteger)ioff indirectBuffer:(id<MTLBuffer>)buf indirectBufferOffset:(NSUInteger)off {
    NVMTLBuffer *ni = (NVMTLBuffer *)idx, *nb = (NVMTLBuffer *)buf;
    if (!ni || !nb) { nvlog("drawIndexedPrimitives:indirectBuffer: nil"); return; }
    nvmtl_retain_resource(_cb, ni);
    nvmtl_retain_resource(_cb, nb);
    if (!_begun) { nvlog("drawIndexedPrimitives:indirectBuffer: no render pass"); return; }
    [self nvmtlEnsureSelfSnapForDraw];
    if (!_begun) return;
    if (![self nvmtlBindSamplerPipeline]) return;
    nvtrace("DRAW type %u | vs %s | fs %s | blend %s", (unsigned)type, _ps ? _ps->_vname.UTF8String : "-", _ps ? _ps->_fname.UTF8String : "-", _ps ? _ps->_blend.UTF8String : "-");
    if (nvmtl_trace_on()) { char bufs_[600]; nvmtl_vk_trace_buffers(&_cb->_c, bufs_, sizeof bufs_); nvtrace("  BUFS%s", bufs_); }
    if (nvmtl_vk_cmd_set_topology(&_cb->_c, (unsigned)type)) return;
    if ([self nvmtlVertexInputs]) return;
    nvmtl_vk_cmd_draw_indexed_indirect(&_cb->_c, &ni->_b, ioff, it == MTLIndexTypeUInt32, &nb->_b, off);
    _segDraws++;
}
- (void)pushDebugGroup:(NSString *)g {
    nvtrace("GROUP %s", g.UTF8String ?: "?");
    // NVMTL_SKIP_GROUP=<text>: draws inside a debug group whose name contains it are not recorded (finds a hanging shader)
    static const char *skip; static int once; if (!once) { once = 1; skip = getenv("NVMTL_SKIP_GROUP"); }
    _groupDepth++;
    if (skip && *skip && !_cb->_c.skip_group && strstr(g.UTF8String ?: "", skip)) { _cb->_c.skip_group = _groupDepth; nvlog("NVMTL_SKIP_GROUP: skipping %s", g.UTF8String); }
#if !NVMTL_RELEASE
    // NVMTL_DUMP_GROUP=<text>: the first time a debug group containing it opens, the fragment buffers bound at that moment
    // are copied out after this command buffer completes, up to 64 KB each, to $TMPDIR/dump-f<index>.bin (diagnostic)
    static const char *dump; static int donce; static _Atomic int dumped; if (!donce) { donce = 1; dump = getenv("NVMTL_DUMP_GROUP"); }
    if (dump && *dump && strstr(g.UTF8String ?: "", dump) && !atomic_exchange(&dumped, 1)) { _dumpDepth = _groupDepth; _dumpName = [g copy]; }
#endif
}
#if !NVMTL_RELEASE
// dump-f<i>.bin and dump-v<i>.bin: the buffers from their offset on; dump-t<i>-<type>-<format>-<w>x<h>.bin: level 0 of a texture,
// every slice, rows without padding
- (void)nvmtlDumpBoundFragmentBuffers {
    {
        NSMutableDictionary *bound = [NSMutableDictionary new], *tex = [NSMutableDictionary new]; NSString *name = _dumpName;
        for (NSUInteger i = 0; i < NVMTL_NBUFAT; i++) {
            if (_fbufAt[i]) bound[[NSString stringWithFormat:@"f%lu", (unsigned long)i]] = @[_fbufAt[i], @(_fbufOff[i])];
            if (_vbufAt[i]) bound[[NSString stringWithFormat:@"v%lu", (unsigned long)i]] = @[_vbufAt[i], @(_vbufOff[i])];
        }
        for (NSUInteger i = 0; i < 64; i++) if (_dumpTex[i]) tex[@(i)] = _dumpTex[i];
        for (NSUInteger i = 0; i < NVMTL_NCOL; i++) {   // 100 + n: what the pass drew into colour target n
            id t = _colorResolve[i].resolveTexture ?: (id)_colRoots[i]; if (t) tex[@(100 + i)] = t; }
        [_cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
            if (done.status != MTLCommandBufferStatusCompleted) return;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                id<MTLDevice> dev = done.device; id<MTLCommandQueue> q = [dev newCommandQueue]; id<MTLCommandBuffer> cb = [q commandBuffer];
                id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder]; NSMutableDictionary *outs = [NSMutableDictionary new];
                for (NSString *k in bound) { NVMTLBuffer *b = bound[k][0]; NSUInteger off = [bound[k][1] unsignedLongValue];
                    if (off >= b.length) continue; NSUInteger n = MIN(b.length - off, (NSUInteger)262144);
                    id<MTLBuffer> o = [dev newBufferWithLength:n options:MTLResourceStorageModeShared];
                    [be copyFromBuffer:b sourceOffset:off toBuffer:o destinationOffset:0 size:n]; outs[k] = o; }
                for (NSNumber *k in tex) { id<MTLTexture> t = tex[k]; const uint32_t bpp = [(NVMTLTexture *)t nvi]->bpp;
                    const NSUInteger w = t.width, h = t.height, faces = (t.textureType == MTLTextureTypeCube ? 6 : 1) * t.arrayLength;
                    nvlog("NVMTL_DUMP_GROUP: texture %lu type %lu format %lu %lux%lux%lu levels %lu slices %lu bpp %u '%s'", k.unsignedLongValue, (unsigned long)t.textureType, (unsigned long)t.pixelFormat,
                          (unsigned long)w, (unsigned long)h, (unsigned long)t.depth, (unsigned long)t.mipmapLevelCount, (unsigned long)faces, bpp, t.label.UTF8String ?: "");
                    if (!bpp || t.textureType == MTLTextureTypeTextureBuffer || t.sampleCount > 1 || w * h * bpp * faces > (32u << 20)) continue;
                    id<MTLBuffer> o = [dev newBufferWithLength:w * h * bpp * faces options:MTLResourceStorageModeShared];
                    for (NSUInteger s = 0; s < faces; s++)
                        [be copyFromTexture:t sourceSlice:s sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1)
                                   toBuffer:o destinationOffset:s * w * h * bpp destinationBytesPerRow:w * bpp destinationBytesPerImage:w * h * bpp];
                    outs[[NSString stringWithFormat:@"t%@-%lu-%lu-%lux%lu", k, (unsigned long)t.textureType, (unsigned long)t.pixelFormat, (unsigned long)w, (unsigned long)h]] = o; }
                [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
                for (NSString *k in outs) { id<MTLBuffer> o = outs[k];
                    NSString *path = [NSTemporaryDirectory() stringByAppendingFormat:@"dump-%@.bin", k];
                    [[NSData dataWithBytes:o.contents length:o.length] writeToFile:path atomically:YES]; }
                nvlog("NVMTL_DUMP_GROUP: %lu buffer(s) and texture(s) of '%s' written to %s (command buffer status %ld)", (unsigned long)outs.count,
                      name.UTF8String, NSTemporaryDirectory().UTF8String, (long)done.status);
            });
        }];
    }
}
#endif
- (void)popDebugGroup {
#if !NVMTL_RELEASE
    if (_dumpDepth && _dumpDepth == _groupDepth) { [self nvmtlDumpBoundFragmentBuffers]; _dumpDepth = 0; }
#endif
    if (_cb->_c.skip_group == _groupDepth) _cb->_c.skip_group = 0; if (_groupDepth) _groupDepth--; }
- (void)insertDebugSignpost:(NSString *)s {}
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSString *)label { return _label; }
- (id<MTLDevice>)device { id<MTLDevice> d = _cb ? [_cb device] : nil; return d ? d : (id<MTLDevice>)gNVMTLMainDevice; }
- (void)setColorStoreAction:(MTLStoreAction)a atIndex:(NSUInteger)i {
    if (i < NVMTL_NCOL) _colorResolve[i].storeAction = a;
}
- (void)setDepthStoreAction:(MTLStoreAction)a {
    if (a == MTLStoreActionCustomSampleDepthStore) _pass.depth_store_options |= MTLStoreActionOptionCustomSamplePositions;
    _depthResolve.storeAction = a;
}
- (void)setStencilStoreAction:(MTLStoreAction)a {
    _stencilResolve.storeAction = a;
}
- (void)setColorStoreActionOptions:(MTLStoreActionOptions)x atIndex:(NSUInteger)i {
    if (x & ~MTLStoreActionOptionCustomSamplePositions) [self nvmtlSamplePositionError:@"unknown color store options"];
    (void)i;
}
- (void)setDepthStoreActionOptions:(MTLStoreActionOptions)x {
    _pass.depth_store_options = (uint32_t)x;
    if (x & ~MTLStoreActionOptionCustomSamplePositions) [self nvmtlSamplePositionError:@"unknown depth store options"];
}
- (void)setStencilStoreActionOptions:(MTLStoreActionOptions)x {
    _pass.stencil_store_options = (uint32_t)x;
    if (x) [self nvmtlSamplePositionError:@"stencil store options are illegal"];
}
@end

@implementation NVMTLFence
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
@end

static _Atomic uint64_t gHAPlaced, gHAGiven, gHALive, gHAFallback, gHABacked, gHABackedBytes;
static int nvmtl_heap_grow(NVMTLHeap *h) {
    if (h->_nfr < h->_cfr) return 0;
    uint32_t nc = h->_cfr ? h->_cfr * 2 : 8;
    NSUInteger *n = realloc(h->_fr, (size_t)nc * 2 * sizeof(NSUInteger));
    if (!n) return -1;
    h->_fr = n; h->_cfr = nc; return 0;
}
static NSUInteger nvmtl_heap_take(NVMTLHeap *h, NSUInteger size, NSUInteger al) {
    NSUInteger got = NSUIntegerMax;
    if (!al) al = 1;
    os_unfair_lock_lock(&h->_fl);
    for (uint32_t i = 0; i < h->_nfr; i++) {
        NSUInteger ro = h->_fr[2 * i], rl = h->_fr[2 * i + 1], o = (ro + al - 1) / al * al;
        if (o < ro || o + size < o || o + size > ro + rl) continue;
        NSUInteger lo = o - ro, hi = ro + rl - (o + size);
        if (lo && hi) {
            if (nvmtl_heap_grow(h)) break;
            memmove(&h->_fr[2 * (i + 1)], &h->_fr[2 * i], (size_t)(h->_nfr - i) * 2 * sizeof(NSUInteger));
            h->_fr[2 * i + 1] = lo; h->_fr[2 * (i + 1)] = o + size; h->_fr[2 * (i + 1) + 1] = hi; h->_nfr++;
        } else if (lo) h->_fr[2 * i + 1] = lo;
        else if (hi) { h->_fr[2 * i] = o + size; h->_fr[2 * i + 1] = hi; }
        else { memmove(&h->_fr[2 * i], &h->_fr[2 * (i + 1)], (size_t)(h->_nfr - i - 1) * 2 * sizeof(NSUInteger)); h->_nfr--; }
        got = o; break;
    }
    os_unfair_lock_unlock(&h->_fl);
    return got;
}
static const char *nvmtl_heap_give(NVMTLHeap *h, NSUInteger o, NSUInteger n) {
    const char *why = NULL;
    os_unfair_lock_lock(&h->_fl);
    uint32_t i = 0; while (i < h->_nfr && h->_fr[2 * i] < o) i++;
    int hasP = i > 0, hasN = i < h->_nfr;
    if (!n || o + n < o || o + n > h->_size) why = "outside the heap";
    else if (hasP && h->_fr[2 * (i - 1)] + h->_fr[2 * (i - 1) + 1] > o) why = "overlaps the free range before it (a double give)";
    else if (hasN && o + n > h->_fr[2 * i]) why = "overlaps the free range after it (a double give)";
    else {
        int mP = hasP && h->_fr[2 * (i - 1)] + h->_fr[2 * (i - 1) + 1] == o, mN = hasN && o + n == h->_fr[2 * i];
        if (mP && mN) { h->_fr[2 * (i - 1) + 1] += n + h->_fr[2 * i + 1];
                        memmove(&h->_fr[2 * i], &h->_fr[2 * (i + 1)], (size_t)(h->_nfr - i - 1) * 2 * sizeof(NSUInteger)); h->_nfr--; }
        else if (mP) h->_fr[2 * (i - 1) + 1] += n;
        else if (mN) { h->_fr[2 * i] = o; h->_fr[2 * i + 1] += n; }
        else if (nvmtl_heap_grow(h)) why = "the free list could not grow (the range stays out of circulation)";
        else { memmove(&h->_fr[2 * (i + 1)], &h->_fr[2 * i], (size_t)(h->_nfr - i) * 2 * sizeof(NSUInteger));
               h->_fr[2 * i] = o; h->_fr[2 * i + 1] = n; h->_nfr++; }
    }
    os_unfair_lock_unlock(&h->_fl);
    return why;
}
static int nvmtl_heap_take_at_locked(NVMTLHeap *h, NSUInteger o, NSUInteger size) {
    if (!size || o + size < o) return -1;
    for (uint32_t i = 0; i < h->_nfr; i++) {
        NSUInteger ro = h->_fr[2 * i], rl = h->_fr[2 * i + 1];
        if (ro > o) break;
        if (o + size > ro + rl) continue;
        NSUInteger lo = o - ro, hi = ro + rl - (o + size);
        if (lo && hi) {
            if (nvmtl_heap_grow(h)) return -1;
            memmove(&h->_fr[2 * (i + 1)], &h->_fr[2 * i], (size_t)(h->_nfr - i) * 2 * sizeof(NSUInteger));
            h->_fr[2 * i + 1] = lo; h->_fr[2 * (i + 1)] = o + size; h->_fr[2 * (i + 1) + 1] = hi; h->_nfr++;
        } else if (lo) h->_fr[2 * i + 1] = lo;
        else if (hi) { h->_fr[2 * i] = o + size; h->_fr[2 * i + 1] = hi; }
        else { memmove(&h->_fr[2 * i], &h->_fr[2 * (i + 1)], (size_t)(h->_nfr - i - 1) * 2 * sizeof(NSUInteger)); h->_nfr--; }
        return 0;
    }
    return -1;
}
#define NVMTL_HEAPPARK 8
static _Atomic uint64_t gHTPlaced, gHTRecycled, gHTParked, gHTEvicted, gHTFallback, gHTMisfit;
static void nvmtl_heaptex_census(const char *what) {
    const uint64_t n = atomic_load(&gHTPlaced) + atomic_load(&gHTRecycled) + atomic_load(&gHTFallback);
    if (n & (n - 1)) return;
    nvlog("heap texture (%s): %llu placed new, %llu recycled, %llu parked, %llu evicted, %llu took the legacy fresh path, %llu misfit",
          what, (unsigned long long)atomic_load(&gHTPlaced), (unsigned long long)atomic_load(&gHTRecycled),
          (unsigned long long)atomic_load(&gHTParked), (unsigned long long)atomic_load(&gHTEvicted),
          (unsigned long long)atomic_load(&gHTFallback), (unsigned long long)atomic_load(&gHTMisfit));
}
static int nvmtl_heap_unpark(NVMTLHeap *h, const uint32_t *key, nvk_image *out, NSUInteger *off, NSUInteger *len) {
    int got = -1;
    os_unfair_lock_lock(&h->_fl);
    for (uint32_t k = h->_npk; k-- > 0; ) {
        nvmtl_park_t *p = &h->_pk[k];
        if (memcmp(p->key, key, sizeof p->key) || nvmtl_heap_take_at_locked(h, p->off, p->len)) continue;
        *out = p->img; *off = p->off; *len = p->len;
        memmove(p, p + 1, (size_t)(h->_npk - k - 1) * sizeof *p); h->_npk--; got = 0; break;
    }
    os_unfair_lock_unlock(&h->_fl);
    return got;
}
static void nvmtl_heap_park(NVMTLHeap *h, nvk_image *img, const uint32_t *key, NSUInteger off, NSUInteger len) {
    nvk_image ev; int evict = 0, parked = 0;
    os_unfair_lock_lock(&h->_fl);
    if (!h->_pk) h->_pk = calloc(NVMTL_HEAPPARK, sizeof *h->_pk);
    if (h->_pk) {
        if (h->_npk == NVMTL_HEAPPARK) { ev = h->_pk[0].img; evict = 1;
            memmove(&h->_pk[0], &h->_pk[1], (NVMTL_HEAPPARK - 1) * sizeof *h->_pk); h->_npk--; }
        nvmtl_park_t *p = &h->_pk[h->_npk++]; p->img = *img; memcpy(p->key, key, sizeof p->key); p->off = off; p->len = len;
        parked = 1;
    }
    os_unfair_lock_unlock(&h->_fl);
    if (parked) { memset(img, 0, sizeof *img); atomic_fetch_add(&gHTParked, 1); }
    if (evict) {
        NVMTLHeapLate *late = nvmtl_heap_late(h);
        if (late) late->_img[0] = ev; else nvmtl_vk_image_destroy(&ev);
        atomic_fetch_add(&gHTEvicted, 1); }
}
static void nvmtl_heap_census(const char *what) {
    nvlog("heap alias (%s): %llu placed, %llu given back, %llu live = %llu MB bound in %llu backed heaps of %llu MB;"
          " %llu took the legacy fresh path", what,
          (unsigned long long)atomic_load(&gHAPlaced), (unsigned long long)atomic_load(&gHAGiven),
          (unsigned long long)(atomic_load(&gHAPlaced) - atomic_load(&gHAGiven)), (unsigned long long)(atomic_load(&gHALive) >> 20),
          (unsigned long long)atomic_load(&gHABacked), (unsigned long long)(atomic_load(&gHABackedBytes) >> 20),
          (unsigned long long)atomic_load(&gHAFallback));
}
void nvmtl_heap_back(NVMTLHeap *h, NSUInteger size, int shared) {
    if (nvmtl_vk_heap_create(size, shared, &h->_hm)) {
        nvlog("heap alias: an automatic %s heap of %lu bytes got no memory of its own - its resources take the legacy fresh path",
              shared ? "shared" : "private", (unsigned long)size);
        return;
    }
    h->_fl = OS_UNFAIR_LOCK_INIT; h->_nfr = 0; h->_cfr = 0; h->_fr = NULL;
    if (nvmtl_heap_grow(h)) { nvmtl_vk_heap_destroy(&h->_hm); nvlog("heap alias: no free list for a %lu-byte heap - legacy path", (unsigned long)size); return; }
    h->_fr[0] = 0; h->_fr[1] = size; h->_nfr = 1; h->_backed = YES;
    atomic_fetch_add(&gHABacked, 1); atomic_fetch_add(&gHABackedBytes, size);
}
@implementation NVMTLHeapLate
- (void)dealloc {
    if (_resid) nvmtl_resid_texture_gone(_resid);
    if (_tbView || _tbAlias) nvmtl_vk_texel_view_destroy(_tbAlias, _tbView);
    for (int i = 3; i >= 0; --i) nvmtl_vk_image_view_destroy(_views[i]);
    for (int i = 0; _levelViews && i < NVK_LEVEL_VIEWS; i++) nvmtl_vk_image_view_destroy(_levelViews[i]);
    free(_levelViews);
    for (int i = 0; i < 2; i++) { nvmtl_vk_image_destroy(&_img[i]); nvmtl_vk_buffer_retire(&_buf[i]); }
}
@end
@implementation NVMTLHeapUse
- (void)dealloc { _late = nil; }   // before the heap's memory
@end
// nil: no command buffer in flight declared the heap, the caller destroys at once
static NVMTLHeapLate *nvmtl_heap_late(NVMTLHeap *h) {
    if (!h) return nil;
    NVMTLHeapLate *l = nil;
    @autoreleasepool {
        os_unfair_lock_lock(&h->_fl);
        NS_VALID_UNTIL_END_OF_SCOPE NSArray<NVMTLHeapUse *> *uses = h->_uses.allObjects;   // a use that dies here must not do so under the lock
        if (uses.count) l = [NVMTLHeapLate new];
        for (NVMTLHeapUse *u in uses) { if (!u->_late) u->_late = [NSMutableArray new]; [u->_late addObject:l]; }
        os_unfair_lock_unlock(&h->_fl);
    }
    return l;
}
@implementation NVMTLHeap
- (void)nvmtlGiveRange:(NSUInteger)off length:(NSUInteger)len {
    const char *why = nvmtl_heap_give(self, off, len);
    if (why) { nvlog("heap alias: range %lu+%lu NOT given back - %s", (unsigned long)off, (unsigned long)len, why); return; }
    atomic_fetch_add(&gHAGiven, 1); atomic_fetch_sub(&gHALive, len);
}
- (void)nvmtlNoteBuffer:(NVMTLBuffer *)b {   // an indirect command names a buffer by its address, and useHeap: is all that covers it
    os_unfair_lock_lock(&_buffersLock);
    if (!_buffers) _buffers = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    [_buffers addObject:b];
    os_unfair_lock_unlock(&_buffersLock);
}
- (id<MTLBuffer>)nvmtlPlacedBuffer:(NSUInteger)len options:(MTLResourceOptions)opt charge:(NSUInteger)charge {
    MTLStorageMode sm = (MTLStorageMode)((opt >> MTLResourceStorageModeShift) & 0xF);
    if (sm != _storage) {
        static int said; if (said++ < 2) nvlog("heap alias: a storage-%d buffer from a storage-%d heap - legacy path", (int)sm, (int)_storage);
        return nil;
    }
    NSUInteger al = [_dev heapBufferSizeAndAlignWithLength:len options:opt].align;
    NSUInteger off = nvmtl_heap_take(self, charge, al);
    if (off == NSUIntegerMax) {
        nvlog("heap alias: no free range of %lu (align %lu) in a %lu-byte heap with %lu charged - legacy path",
              (unsigned long)charge, (unsigned long)al, (unsigned long)_size, (unsigned long)_used);
        return nil;
    }
    NVMTLBuffer *b = [NVMTLBuffer new];
    b->_storage = sm;
    b->_ropt = opt & ((MTLResourceOptions)0xF | ((MTLResourceOptions)0x3 << MTLResourceHazardTrackingModeShift));
    if (nvmtl_vk_buffer_create_placed(len, &_hm, off, &b->_b)) {
        const char *why = nvmtl_heap_give(self, off, charge);
        nvlog("heap alias: bind of %lu at %lu FAILED - legacy path%s%s", (unsigned long)len, (unsigned long)off, why ? "; range kept out: " : "", why ? why : "");
        return nil;
    }
    b->_subHeap = self; b->_subCharge = charge; b->_subPlaced = YES; b->_heapOffset = off;
    os_unfair_lock_lock(&_fl); _used += charge; os_unfair_lock_unlock(&_fl);
    atomic_fetch_add(&gHAPlaced, 1); atomic_fetch_add(&gHALive, charge);
    nvmtl_heap_census("placed");
    return b;
}
- (unsigned long long)protectionOptions { return 0; }
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSUInteger)size { return _size; }
- (NSUInteger)usedSize {
    os_unfair_lock_lock(&_fl);
    NSUInteger u = _used;
    os_unfair_lock_unlock(&_fl);
    return u;
}
- (NSUInteger)currentAllocatedSize { return _size; }
- (MTLStorageMode)storageMode { return _storage; }
- (MTLCPUCacheMode)cpuCacheMode { return _cache; }
- (MTLHeapType)type { return _type; }
- (MTLHazardTrackingMode)hazardTrackingMode { return _hazard == MTLHazardTrackingModeTracked ? MTLHazardTrackingModeTracked : MTLHazardTrackingModeUntracked; }
- (MTLResourceOptions)resourceOptions { return ((MTLResourceOptions)_storage << MTLResourceStorageModeShift) | (MTLResourceOptions)_cache
                                            | ((MTLResourceOptions)[self hazardTrackingMode] << MTLResourceHazardTrackingModeShift); }
- (NSUInteger)allocatedSize { return _size; }
- (void)dealloc { for (uint32_t k = 0; k < _npk; k++) nvmtl_vk_image_destroy(&_pk[k].img);
                  free(_pk); _pk = NULL; _npk = 0;
                  nvmtl_vk_heap_destroy(&_hm); free(_fr); _fr = NULL; }
// A range of a placement heap goes to a new resource. YES: no resource had any of it before.
- (BOOL)nvmtlPlace:(NSUInteger)len at:(NSUInteger)off {
    const NSRange r = NSMakeRange(off, MAX(len, 1ul));
    os_unfair_lock_lock(&_fl);
    if (!_placed) _placed = [NSMutableIndexSet new];
    const BOOL first = ![_placed intersectsIndexesInRange:r];
    [_placed addIndexesInRange:r];
    os_unfair_lock_unlock(&_fl);
    return first;
}
/* As nvmtl_tex_made, but at once: resources of a heap may share memory, and a clear that waits for the first use could come
 * after the use of another one. Where another resource was, only the app knows whose turn it is: as before, the first
 * command buffer that is encoded prepares the image. */
- (void)nvmtlPlacedTexture:(NVMTLTexture *)t descriptor:(MTLTextureDescriptor *)d {
    if (![self nvmtlPlace:[_dev heapTextureSizeAndAlignWithDescriptor:d].size at:t->_heapOffset] || _storage != MTLStorageModePrivate || !nvmtl_first_use_resets(t)) return;
    nvmtl_tex_made(t); nvmtl_rt_claim(t, NO);
}
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)len options:(MTLResourceOptions)opt offset:(NSUInteger)off {
    if (_type != MTLHeapTypePlacement) { nvlog("heap newBufferWithLength:offset: on a non-placement heap"); return nil; }
    NVMTLBuffer *b = [NVMTLBuffer new];
    b->_storage = (MTLStorageMode)((opt >> MTLResourceStorageModeShift) & 0xF);
    b->_ropt = opt & ((MTLResourceOptions)0xF | ((MTLResourceOptions)0x3 << MTLResourceHazardTrackingModeShift));
    if (nvmtl_vk_buffer_create_placed(len, &_hm, off, &b->_b)) { nvlog("heap newBufferWithLength:%lu offset:%lu FAILED", (unsigned long)len, (unsigned long)off); return nil; }
    b->_heap = self; b->_heapOffset = off;
    [self nvmtlPlace:len at:off];
    os_unfair_lock_lock(&_fl); if (off + len > _used) _used = off + len; os_unfair_lock_unlock(&_fl);
    [self nvmtlNoteBuffer:b];
    nvlog("heap newBufferWithLength:%lu offset:%lu -> %p", (unsigned long)len, (unsigned long)off, (__bridge void *)b);
    return b;
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d offset:(NSUInteger)off {
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    extern int nvmtl_depthfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *aspect);
    extern nvk_queue *nvmtl_device_queue(void);
    if (_type != MTLHeapTypePlacement) { nvlog("heap newTextureWithDescriptor:offset: on a non-placement heap"); return nil; }
    if (!d || !d.width || !d.height || d.width > UINT32_MAX || d.height > UINT32_MAX ||
        !d.arrayLength || d.arrayLength > UINT32_MAX / 6 || !d.depth || d.depth > UINT32_MAX ||
        !d.mipmapLevelCount || d.mipmapLevelCount > 32 || ![_dev supportsTextureSampleCount:d.sampleCount]) return nil;
    const uint32_t type = (uint32_t)d.textureType, samples = (uint32_t)d.sampleCount;
    const uint32_t layers = nvmtl_vk_layers_for_desc(type, (uint32_t)d.arrayLength, (uint32_t)d.depth);
    if ((samples > 1) != (type == 4 || type == 8) ||
        (samples > 1 && (d.mipmapLevelCount != 1 || d.depth != 1 || (type == 4 && d.arrayLength != 1)))) return nil;
    NVMTLTexture *t = [NVMTLTexture new];
    t->_ropt = (MTLResourceOptions)d.cpuCacheMode | ((MTLResourceOptions)d.hazardTrackingMode << MTLResourceHazardTrackingModeShift)
             | ((MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift);
    t->_fbo = nvmtl_desc_fbo(d); t->_noGpuOpt = !d.allowGPUOptimizedContents;
    t->_fmt = d.pixelFormat; t->_mips = (uint32_t)(d.mipmapLevelCount ? d.mipmapLevelCount : 1);
    t->_usage = d.usage;
    t->_isDrawable = nvmtl_desc_is_drawable(d);
    uint32_t dvk = 0, dasp = 0;
    if (nvmtl_depthfmt_public(d.pixelFormat, &dvk, &dasp) == 0) {
        if ((type != 2 && type != 3 && type != 4 && type != 5 && type != 6 && type != 8) ||
            nvmtl_vk_depth_create_ex_placed((uint32_t)d.width, (uint32_t)d.height, dvk, dasp, samples, type, layers, t->_mips, &_hm, off, &t->_i)) { nvlog("heap depth texture FAILED (format %lu offset %lu)", (unsigned long)d.pixelFormat, (unsigned long)off); return nil; }
        t->_q = nvmtl_device_queue(); t->_heap = self; t->_heapOffset = off; [self nvmtlPlacedTexture:t descriptor:d];
        nvlog("heap newTextureWithDescriptor: %lux%lu DEPTH offset:%lu -> %p", (unsigned long)d.width, (unsigned long)d.height, (unsigned long)off, (__bridge void *)t);
        nvmtl_texture_desc_swizzle(t, d);
        return t;
    }
    uint32_t vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_pixfmt_public(d.pixelFormat, &vkf, &bpp, &a8)) return nil;
    int wantStex = nvmtl_usage_wants_storage((uint64_t)d.usage);
    // Without own views a 3D texture shares its contents with the 2D one that MoltenVK lays over it: only the texture itself knows a fast clear colour.
    if (nvmtl_vk_image_create_typed_placed((uint32_t)d.width, (uint32_t)d.height, vkf, bpp, a8, (uint32_t)d.mipmapLevelCount, nvmtl_image_made_for(type == 7 ? 0 : d.usage, wantStex),
                                            type, layers, samples, &_hm, off, &t->_i)) {
        nvlog("heap newTextureWithDescriptor: %lux%lu offset:%lu FAILED", (unsigned long)d.width, (unsigned long)d.height, (unsigned long)off); return nil; }
    t->_q = nvmtl_device_queue(); t->_stex = t->_i.storage && nvmtl_vk_storage_format(vkf) == vkf; t->_heap = self; t->_heapOffset = off; [self nvmtlPlacedTexture:t descriptor:d];
    nvmtl_texture_desc_swizzle(t, d);
    nvlog("heap newTextureWithDescriptor: %lux%lu%s offset:%lu -> %p", (unsigned long)d.width, (unsigned long)d.height, t->_stex ? " +storage" : "", (unsigned long)off, (__bridge void *)t);
    return t;
}
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s { return nvmtl_purge(&_purge, s); }
- (void)nvmtlReleaseSubAllocation:(NSUInteger)bytes {
    os_unfair_lock_lock(&_fl);
    if (bytes > _used) {
        NSUInteger cur = _used;
        _used = 0;
        os_unfair_lock_unlock(&_fl);
        nvlog("heap release %lu but only %lu charged - accounting underflow, clamped to 0", (unsigned long)bytes, (unsigned long)cur);
        return;
    }
    _used -= bytes;
    os_unfair_lock_unlock(&_fl);
}
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)a {
    os_unfair_lock_lock(&_fl);
    NSUInteger u = _used;
    os_unfair_lock_unlock(&_fl);
    NSUInteger left = _size > u ? _size - u : 0;
    return (a > 1 && left % a) ? left - (left % a) : left;
}
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)len options:(MTLResourceOptions)opt {
    NSUInteger charge = [_dev heapBufferSizeAndAlignWithLength:len options:opt].size;
    if (charge < len) charge = len;
    if (charge > [self maxAvailableSizeWithAlignment:0]) { nvlog("heap newBufferWithLength:%lu (charge %lu) — only %lu left of %lu", (unsigned long)len, (unsigned long)charge, (unsigned long)[self maxAvailableSizeWithAlignment:0], (unsigned long)_size); return nil; }
    if (_backed) { id<MTLBuffer> pb = [self nvmtlPlacedBuffer:len options:opt charge:charge]; if (pb) { [self nvmtlNoteBuffer:(NVMTLBuffer *)pb]; return pb; }
                   atomic_fetch_add(&gHAFallback, 1); nvmtl_heap_census("fallback"); }
    gZeroSkip = 1; id<MTLBuffer> b = [_dev newBufferWithLength:len options:opt]; gZeroSkip = 0;
    if (!b) return nil;
    if (![(id)b isKindOfClass:[NVMTLBuffer class]]) {
        static int said; if (said++ < 2) nvlog("heap sub-allocation is a %s, not ours — UNCHARGED, usedSize will under-report", [NSStringFromClass([(id)b class]) UTF8String]);
        return b;
    }
    NVMTLBuffer *nb = (NVMTLBuffer *)b; nb->_subHeap = self; nb->_subCharge = charge;
    os_unfair_lock_lock(&_fl); _used += charge; os_unfair_lock_unlock(&_fl);
    [self nvmtlNoteBuffer:nb];
    return b;
}
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)size {
    NSUInteger charge = [_dev heapAccelerationStructureSizeAndAlignWithSize:size].size;
    if (charge < size) charge = size;
    if (charge > [self maxAvailableSizeWithAlignment:0]) { nvlog("heap newAccelerationStructureWithSize:%lu (charge %lu) - only %lu left of %lu", (unsigned long)size, (unsigned long)charge, (unsigned long)[self maxAvailableSizeWithAlignment:0], (unsigned long)_size); return nil; }
    id<MTLAccelerationStructure> as = [_dev newAccelerationStructureWithSize:size];
    if (!as) return nil;
    if (![(id)as isKindOfClass:[NVMTLAccelerationStructure class]]) {
        static int said; if (said++ < 2) nvlog("heap structure is a %s, not ours - UNCHARGED, usedSize will under-report", [NSStringFromClass([(id)as class]) UTF8String]);
        return as;
    }
    NVMTLAccelerationStructure *na = (NVMTLAccelerationStructure *)as; na->_subHeap = self; na->_subCharge = charge;
    os_unfair_lock_lock(&_fl); _used += charge; os_unfair_lock_unlock(&_fl);
    nvlog("heap newAccelerationStructureWithSize:%lu (charge %lu) -> %p", (unsigned long)size, (unsigned long)charge, (__bridge void *)na);
    return as;
}
- (id<MTLAccelerationStructure>)newAccelerationStructureWithDescriptor:(MTLAccelerationStructureDescriptor *)desc {
    MTLAccelerationStructureSizes s = [_dev accelerationStructureSizesWithDescriptor:desc];
    return s.accelerationStructureSize ? [self newAccelerationStructureWithSize:s.accelerationStructureSize] : nil;
}
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)size offset:(NSUInteger)off {
    if (_type != MTLHeapTypePlacement) { nvlog("heap newAccelerationStructureWithSize:offset: on a non-placement heap"); return nil; }
    if (nvmtl_vk_init() || !nvmtl_vk_rt_available()) { nvlog("heap newAccelerationStructureWithSize:offset: no ray tracing on this NVK"); return nil; }
    if (off & 255) { nvlog("heap newAccelerationStructureWithSize:%lu offset:%lu - offset is not 256-aligned (heapAccelerationStructureSizeAndAlign says 256) - REFUSED", (unsigned long)size, (unsigned long)off); return nil; }
    const size_t len = size < 256 ? 256 : size;
    NVMTLAccelerationStructure *a = [NVMTLAccelerationStructure new];
    a->_storage = MTLStorageModePrivate;
    if (nvmtl_vk_buffer_create_placed(len, &_hm, off, &a->_b)) { nvlog("heap newAccelerationStructureWithSize:%lu offset:%lu FAILED", (unsigned long)size, (unsigned long)off); return nil; }
    a->_heap = self; a->_heapOffset = off;
    [self nvmtlPlace:len at:off];
    os_unfair_lock_lock(&_fl); if (off + len > _used) _used = off + len; os_unfair_lock_unlock(&_fl);
    nvlog("heap newAccelerationStructureWithSize:%lu offset:%lu -> %p", (unsigned long)size, (unsigned long)off, (__bridge void *)a);
    return a;
}
- (id<MTLAccelerationStructure>)newAccelerationStructureWithDescriptor:(MTLAccelerationStructureDescriptor *)desc offset:(NSUInteger)off {
    MTLAccelerationStructureSizes s = [_dev accelerationStructureSizesWithDescriptor:desc];
    return s.accelerationStructureSize ? [self newAccelerationStructureWithSize:s.accelerationStructureSize offset:off] : nil;
}
- (id<MTLTexture>)nvmtlPlacedTexture:(MTLTextureDescriptor *)d charge:(NSUInteger)charge align:(NSUInteger)al {
    extern int nvmtl_pixfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *bpp, int *a8);
    extern int nvmtl_depthfmt_public(MTLPixelFormat f, uint32_t *vk, uint32_t *aspect);
    extern nvk_queue *nvmtl_device_queue(void);
    static int noPlace = -1, noRecycle = -1;
    if (noPlace < 0) { noPlace = getenv("NVMTL_NO_HEAPTEX_PLACE") != NULL; noRecycle = getenv("NVMTL_NO_HEAPTEX_RECYCLE") != NULL;
        nvlog("heap texture: dres R1 placement %s, recycle %s", noPlace ? "OFF (NVMTL_NO_HEAPTEX_PLACE)" : "ON",
              noRecycle ? "OFF (NVMTL_NO_HEAPTEX_RECYCLE)" : "ON"); }
    if (noPlace) return nil;
    if (_storage != MTLStorageModePrivate || d.storageMode != MTLStorageModePrivate
        || d.textureType == MTLTextureType2DMultisample || d.sampleCount > 1
        || !d.width || !d.height || d.width > UINT32_MAX || d.height > UINT32_MAX) return nil;
    uint32_t dvk = 0, dasp = 0, vkf = 0, bpp = 0; int a8 = 0;
    if (nvmtl_depthfmt_public(d.pixelFormat, &dvk, &dasp) == 0 || nvmtl_pixfmt_public(d.pixelFormat, &vkf, &bpp, &a8)) return nil;
    const uint32_t w = (uint32_t)d.width, hh = (uint32_t)d.height, mips = (uint32_t)(d.mipmapLevelCount ? d.mipmapLevelCount : 1);
    const uint32_t type = (uint32_t)d.textureType, layers = nvmtl_vk_layers_for_desc(type, (uint32_t)d.arrayLength, (uint32_t)d.depth);
    const int madeFor = nvmtl_image_made_for(d.usage, nvmtl_usage_wants_storage((uint64_t)d.usage));
    const uint32_t key[12] = { 1, w, hh, vkf, bpp, (uint32_t)a8, mips, (uint32_t)madeFor, type, layers, 0, 0 };
    NVMTLTexture *t = [NVMTLTexture new];
    NSUInteger off = 0, len = charge; BOOL rec = NO;
    if (!noRecycle && _npk && nvmtl_heap_unpark(self, key, &t->_i, &off, &len) == 0) {
        rec = YES; t->_i.layout = 0;
    } else {
        off = nvmtl_heap_take(self, charge, al);
        if (off == NSUIntegerMax) {
            static int said; if (said++ < 4) nvlog("heap texture: no free range of %lu (align %lu) in a %lu-byte heap with %lu charged - legacy path",
                                                   (unsigned long)charge, (unsigned long)al, (unsigned long)_size, (unsigned long)_used);
            return nil; }
        if (nvmtl_vk_image_create_typed_placed(w, hh, vkf, bpp, a8, mips, madeFor, type, layers, 1, &_hm, off, &t->_i)
            || !nvmtl_vk_image_placed_fits(&t->_i, charge)) {
            if (t->_i.img) { nvmtl_vk_image_destroy(&t->_i); atomic_fetch_add(&gHTMisfit, 1); }
            const char *why = nvmtl_heap_give(self, off, charge);
            nvlog("heap texture: %ux%u fmt %lu at %lu NOT placed - legacy path%s%s", w, hh, (unsigned long)d.pixelFormat, (unsigned long)off,
                  why ? "; range kept out: " : "", why ? why : "");
            return nil; }
    }
    t->_ropt = (MTLResourceOptions)d.cpuCacheMode | ((MTLResourceOptions)d.hazardTrackingMode << MTLResourceHazardTrackingModeShift)
             | ((MTLResourceOptions)d.storageMode << MTLResourceStorageModeShift);
    t->_fmt = d.pixelFormat; t->_mips = mips; t->_usage = d.usage;
    t->_q = nvmtl_device_queue(); t->_stex = t->_i.storage && nvmtl_vk_storage_format(vkf) == vkf;
    t->_subHeap = self; t->_subCharge = len; t->_subPlaced = YES; t->_heapOffset = off;
    t->_parkable = !noRecycle; memcpy(t->_pkey, key, sizeof key); t->_pkLen = len;
    os_unfair_lock_lock(&_fl); _used += len; os_unfair_lock_unlock(&_fl);
    atomic_fetch_add(&gHAPlaced, 1); atomic_fetch_add(&gHALive, len);
    atomic_fetch_add(rec ? &gHTRecycled : &gHTPlaced, 1); nvmtl_heaptex_census(rec ? "recycled" : "placed");
    // automatic heaps land here, not in -newTextureWithDescriptor:offset:; without this the descriptor's swizzle was lost
    nvmtl_texture_desc_swizzle(t, d);
    return t;
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d {
    if (!d) return nil;
    MTLSizeAndAlign sa = [_dev heapTextureSizeAndAlignWithDescriptor:d];
    NSUInteger charge = sa.size;
    if (_backed && charge) { id<MTLTexture> pt = [self nvmtlPlacedTexture:d charge:charge align:sa.align]; if (pt) return pt;
                             atomic_fetch_add(&gHTFallback, 1); nvmtl_heaptex_census("fallback"); }
    if (!charge) charge = d.width * d.height * 4;
    id<MTLTexture> t = [_dev newTextureWithDescriptor:d];
    if (!t) return nil;
    if (![(id)t isKindOfClass:[NVMTLTexture class]]) {
        static int said; if (said++ < 2) nvlog("heap sub-allocation is a %s, not ours — UNCHARGED, usedSize will under-report", [NSStringFromClass([(id)t class]) UTF8String]);
        return t;
    }
    NVMTLTexture *nt = (NVMTLTexture *)t; nt->_subHeap = self; nt->_subCharge = charge;
    os_unfair_lock_lock(&_fl); _used += charge; os_unfair_lock_unlock(&_fl);
    return t;
}
@end

@implementation NVMTLDepthStencilState
- (NSString *)label { return _label; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (void)setLabel:(NSString *)l {}
- (MTLResourceID)gpuResourceID { MTLResourceID r; r._impl = nvmtl_resid_pipe(self, &_resid); return r; }
- (BOOL)readsDepth { return _compare != 7 || _write; }
- (BOOL)writesDepth { return _write != 0; }
- (BOOL)readsStencil { return _stencil != 0; }
- (BOOL)writesStencil { if (!_stencil) return NO; for (int k = 1; k <= 3; k++) if ((_sf[k] && _sf[5]) || (_sb[k] && _sb[5])) return YES; return NO; }
@end

/* The same sampler with the LOD range of one binding. Equal states share one VkSampler, so a bind per draw is cheap.
 * Samplers with pixel coordinates come back unchanged: their range is part of the shader variant. */
NVMTLSamplerState *nvmtl_sampler_with_clamp(id<MTLSamplerState> sampler, float lo, float hi) {
    NVMTLSamplerState *s = (NVMTLSamplerState *)sampler;
    if (!s || !s->_s.full_state) return s;
    nvmtl_sampler_desc desc = s->_s.desc;
    desc.lod_min = fminf(fmaxf(lo, 0), FLT_MAX); desc.lod_max = fminf(fmaxf(hi, desc.lod_min), FLT_MAX);   // Vulkan wants min <= max
    if (desc.lod_min == s->_s.desc.lod_min && desc.lod_max == s->_s.desc.lod_max) return s;
    // The hardware has 8 fraction bits and level 14 is the last one: ranges it cannot tell apart share a VkSampler, whose number is limited.
    desc.lod_min = roundf(fminf(desc.lod_min, 14) * 256) / 256; desc.lod_max = roundf(fminf(desc.lod_max, 14) * 256) / 256;
    NVMTLSamplerState *clamped = [NVMTLSamplerState new];
    if (nvmtl_vk_sampler_create_desc(&desc, &clamped->_s)) { nvlog("sampler LOD clamp failed - bound without it"); return s; }
    clamped->_label = s->_label;
    return clamped;
}
@implementation NVMTLSamplerState
- (MTLResourceID)gpuResourceID {
    uint64_t r = __atomic_load_n(&_resid, __ATOMIC_ACQUIRE);
    if (!r) {
        @synchronized (self) {
            r = __atomic_load_n(&_resid, __ATOMIC_RELAXED);
            if (!r) {
                r = nvmtl_resid_for_sampler(self);
                __atomic_store_n(&_resid, r, __ATOMIC_RELEASE);
            }
        }
    }
    MTLResourceID rid; rid._impl = r; return rid;
}
- (void)dealloc { nvmtl_vk_sampler_destroy(&_s); nvmtl_vk_sampler_destroy(&_argS); nvmtl_ep_step(); }
- (NSString *)label { return _label; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
@end

#pragma mark - compute / blit
@implementation NVMTLComputePipelineState
- (void)dealloc { nvmtl_vk_pipeline_destroy(&_p); }
- (BOOL)supportIndirectCommandBuffers { return _icb; }
- (MTLResourceID)gpuResourceID {
    MTLResourceID r; r._impl = _icb ? nvmtl_resid_pipe(self, &_resid) : 0; return r; }
- (NSUInteger)allocatedSize { return _p.layout ? 4096u : 0u; }
- (NSUInteger)uniqueIdentifier { return (NSUInteger)nvmtl_pipe_unique_id(&_uniqueId); }
- (MTLComputePipelineReflection *)reflection {
    if (!_reflection && _function) _reflection = nvmtl_compute_reflection(_function);
    return _reflection;
}
- (MTLSize)requiredThreadsPerThreadgroup {
    @synchronized (self) {   // the descriptor's, or what the kernel itself states; looked up only when asked, it takes the AIR text
        if (!_required.width && !_requiredKnown) _required = nvmtl_air_required_tg(_origFunction ?: _function);
        _requiredKnown = YES;
        return _required;
    }
}
- (NSUInteger)imageblockMemoryLengthForDimensions:(MTLSize)d { return 0; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (MTLShaderValidation)shaderValidation { return MTLShaderValidationDisabled; }
static NSUInteger nvmtl_env_uint(NSString *k, NSUInteger dflt) {
    NSString *s = [[NSProcessInfo processInfo] environment][k];
    return s.length ? (NSUInteger)s.integerValue : dflt;
}
static NSUInteger nvmtl_compute_maxt(void) { static NSUInteger v; if (!v) v = nvmtl_env_uint(@"NVMTL_MAXT", 1024); return v; }
- (NSUInteger)maxTotalThreadsPerThreadgroup { NSUInteger v = nvmtl_compute_maxt(), n = _attrT ?: _askT; return n && n < v ? n : v; }
- (NSUInteger)threadExecutionWidth { static NSUInteger v; if (!v) v = nvmtl_env_uint(@"NVMTL_TEW", 32); return v; }
- (NSUInteger)staticThreadgroupMemoryLength {
    @synchronized (self) {
        if (!_tgStatic) _tgStatic = @(nvmtl_air_static_tg(_function));
        return _tgStatic.unsignedIntegerValue;
    }
}
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l {}
@end

#import "NVMTLIndirect.m"

enum { NVMTL_E78_H3 = 1, NVMTL_E78_H4 = 2, NVMTL_E78_H5 = 4, NVMTL_E78_P1 = 8, NVMTL_E78_H7 = 16 };
enum { E78C_ENC, E78C_DISP, E78C_FULL, E78C_NARROW, E78C_NONE, E78C_ENDFULL, E78C_SETNEW, E78C_SETREUSE, E78C_WRITES,
       E78C_RING, E78C_RINGBYTES, E78C_RINGCHUNK, E78C_BYTESOLD, E78C_VARHIT, E78C_VARMISS, E78C_CONC, E78C_N };
static uint64_t g_e78c[E78C_N];
static int g_e78_off = -1, g_e78_census = -1;
static int nvmtl_enc78_on(int row) {
    int off = __atomic_load_n(&g_e78_off, __ATOMIC_RELAXED);
    if (off < 0) {
        const char *e = getenv("NVMTL_ENC78_OFF"); off = 0;
        if (e) {
            if (strstr(e, "all")) off = 31;
            if (strstr(e, "h3")) off |= NVMTL_E78_H3;
            if (strstr(e, "h4")) off |= NVMTL_E78_H4;
            if (strstr(e, "h5")) off |= NVMTL_E78_H5;
            if (strstr(e, "p1")) off |= NVMTL_E78_P1;
            if (strstr(e, "h7")) off |= NVMTL_E78_H7;
            nvlog("denc: NVMTL_ENC78_OFF=%s -> rows off 0x%x", e, off);
        }
        __atomic_store_n(&g_e78_off, off, __ATOMIC_RELAXED);
    }
    return !(off & row);
}
static void nvmtl_enc78_count(int k, uint64_t n) { if (k >= 0 && k < E78C_N) __atomic_fetch_add(&g_e78c[k], n, __ATOMIC_RELAXED); }
static void nvmtl_enc78_census(void) {
    if (g_e78_census < 0) { const char *e = getenv("NVMTL_ENC78_CENSUS"); g_e78_census = e ? atoi(e) : 0; }
    uint64_t n = __atomic_add_fetch(&g_e78c[E78C_ENC], 1, __ATOMIC_RELAXED);
    if (!g_e78_census || (g_e78_census < 2 && (n & (n - 1)))) return;
    uint64_t v[E78C_N]; for (int k = 0; k < E78C_N; k++) v[k] = __atomic_load_n(&g_e78c[k], __ATOMIC_RELAXED);
    fprintf(stderr, "ENC78 enc %llu disp %llu full %llu narrow %llu none %llu endfull %llu setnew %llu setreuse %llu writes %llu "
            "ring %llu ringbytes %llu ringchunk %llu bytesold %llu varhit %llu varmiss %llu conc %llu rowsoff 0x%x\n",
            v[E78C_ENC], v[E78C_DISP], v[E78C_FULL], v[E78C_NARROW], v[E78C_NONE], v[E78C_ENDFULL], v[E78C_SETNEW],
            v[E78C_SETREUSE], v[E78C_WRITES], v[E78C_RING], v[E78C_RINGBYTES], v[E78C_RINGCHUNK], v[E78C_BYTESOLD],
            v[E78C_VARHIT], v[E78C_VARMISS], v[E78C_CONC], g_e78_off < 0 ? 0 : g_e78_off);
}
void nvmtl_vk_cmd_barrier_c2c(nvk_cmdbuf *c);
@interface NVMTLCommandBuffer () { @public NVMTLBuffer *_e78Ring; size_t _e78RingOff; } @end
@interface NVMTLCommandBuffer () { @public unsigned _xeKinds; } @end
@interface NVMTLCommandBuffer () { @public __unsafe_unretained NVMTLTexture *_xePrevT; } @end
@interface NVMTLCommandBuffer () { @public BOOL _g79Owed, _g79C2C; NSMutableArray *_g79Sig, *_g79Promised; } @end
enum { NVMTL_G79_DUPIDX = 32, NVMTL_G79_DUPMAX = 64 };
@interface NVMTLCommandBuffer () { @public __unsafe_unretained NVMTLBuffer *_g79BRing[NVMTL_G79_DUPIDX]; size_t _g79BOff[NVMTL_G79_DUPIDX];
    uint32_t _g79BLen[NVMTL_G79_DUPIDX]; uint8_t _g79B[NVMTL_G79_DUPIDX][NVMTL_G79_DUPMAX]; } @end
enum { NVMTL_G79_BAR = 1, NVMTL_G79_ENC = 2, NVMTL_G79_EV = 4, NVMTL_G79_DUP = 8, NVMTL_G79_WFOLD = 16, NVMTL_G79_SUB = 32 };
enum { G79C_ENCNARROW, G79C_ENCFULL, G79C_BARLAZY, G79C_BARFOLD, G79C_OWEDPAID, G79C_SIGRIDE, G79C_WAITSELF, G79C_WAITHELD, G79C_WAITSPLIT, G79C_BYTESDUP, G79C_WAITFOLD, G79C_ENDS, G79C_N };
static uint64_t g_g79c[G79C_N];
static int g_g79_off = -1;
static int nvmtl_g79_on(int row) {
    int off = __atomic_load_n(&g_g79_off, __ATOMIC_RELAXED);
    if (off < 0) {
        const char *e = getenv("NVMTL_G79_OFF"); off = 0;
        if (e) {
            if (strstr(e, "all")) off = 63;
            if (strstr(e, "bar")) off |= NVMTL_G79_BAR;
            if (strstr(e, "enc")) off |= NVMTL_G79_ENC;
            if (strstr(e, "ev")) off |= NVMTL_G79_EV;
            if (strstr(e, "dup")) off |= NVMTL_G79_DUP;
            if (strstr(e, "wfold")) off |= NVMTL_G79_WFOLD;
            if (strstr(e, "sub")) off |= NVMTL_G79_SUB;
            nvlog("gsub: NVMTL_G79_OFF=%s -> rows off 0x%x", e, off);
        }
        __atomic_store_n(&g_g79_off, off, __ATOMIC_RELAXED);
    }
    return !(off & row);
}
static void nvmtl_g79_count(int k) { __atomic_fetch_add(&g_g79c[k], 1, __ATOMIC_RELAXED); }
static void nvmtl_g79_census(void) {
    static int on = -1; if (on < 0) { const char *e = getenv("NVMTL_G79_CENSUS"); on = e ? atoi(e) : 0; }
    uint64_t n = __atomic_add_fetch(&g_g79c[G79C_ENDS], 1, __ATOMIC_RELAXED);
    if (!on || (on < 2 && (n & (n - 1)))) return;
    fprintf(stderr, "G79 ends %llu encnarrow %llu encfull %llu barlazy %llu barfold %llu owedpaid %llu sigride %llu waitself %llu "
            "waitheld %llu waitsplit %llu bytesdup %llu waitfold %llu rowsoff 0x%x\n",
            n, g_g79c[G79C_ENCNARROW], g_g79c[G79C_ENCFULL], g_g79c[G79C_BARLAZY], g_g79c[G79C_BARFOLD], g_g79c[G79C_OWEDPAID],
            g_g79c[G79C_SIGRIDE], g_g79c[G79C_WAITSELF], g_g79c[G79C_WAITHELD], g_g79c[G79C_WAITSPLIT],
            g_g79c[G79C_BYTESDUP], g_g79c[G79C_WAITFOLD], g_g79_off < 0 ? 0 : g_g79_off);
}
static void nvmtl_g79_flush(NVMTLCommandBuffer *cb) {
    if (!cb) return;
    if (cb->_g79Owed) { nvmtl_vk_cmd_barrier(&cb->_c); cb->_g79Owed = NO; nvmtl_g79_count(G79C_OWEDPAID); }
    cb->_g79C2C = NO;
}
@interface NVMTLComputeCommandEncoder () {
@public
    NSData *_e78Key;
    uint64_t _srgbBound[2], _srgbWritten[2];
    NVMTLComputePipelineState *_e78VarFor, *_e78VarSel;
    NSMutableDictionary<NSNumber *, NSNumber *> *_cStrides; NVMTLComputePipelineState *_psDyn;   // the pipeline as set, when its stage_in strides are dynamic
    NSUInteger _e78NDisp; BOOL _e78Concurrent, _e78Loose;
    BOOL _g79Bar;
}
@end
enum { NVMTL_E78_RING = 64 * 1024, NVMTL_E78_RING_MAX = 16 * 1024 };
static __attribute__((noinline)) BOOL nvmtl_bytes_ring_refill(__unsafe_unretained NVMTLCommandBuffer *cb) {
    NVMTLBuffer *r = [NVMTLBuffer new];
    if (nvmtl_vk_ring_chunk_pop(NVMTL_E78_RING, &r->_b) != 0) {
        if (nvmtl_vk_buffer_create(NVMTL_E78_RING, 1, &r->_b) || !r->_b.map) {
            static int said; if (!said++) nvlog("denc: setBytes ring chunk create failed - per-call buffers instead");
            return NO;
        }
    }
    r->_isRingChunk = YES;
    if (!cb->_scratch) cb->_scratch = [NSMutableArray new];
    [cb->_scratch addObject:r];
    cb->_e78Ring = r;
    nvmtl_enc78_count(E78C_RINGCHUNK, 1);
    return YES;
}
// void *: an object result would be retained and autoreleased on return. cb->_scratch owns the chunk.
static void *nvmtl_bytes_ring_raw(__unsafe_unretained NVMTLCommandBuffer *cb, NSUInteger len, size_t *off) {
    size_t need = len < 16 ? 16 : len;
    if (!cb || need > NVMTL_E78_RING_MAX || !nvmtl_enc78_on(NVMTL_E78_H4)) return NULL;
    size_t align = nvmtl_vk_ssbo_align();
    if (align < 16) align = 16;
    size_t at = (cb->_e78RingOff + align - 1) & ~(size_t)(align - 1);
    __unsafe_unretained NVMTLBuffer *r = cb->_e78Ring;
    if (!r || at + need > r->_b.size) {
        if (!nvmtl_bytes_ring_refill(cb)) return NULL;
        r = cb->_e78Ring; at = 0;
    }
    cb->_e78RingOff = at + need; *off = at;
    return (__bridge void *)r;
}
NVMTL_BORROWED static NVMTLBuffer *nvmtl_bytes_ring(NVMTLCommandBuffer *cb, NSUInteger len, size_t *off) {
    return (__bridge NVMTLBuffer *)nvmtl_bytes_ring_raw(cb, len, off);
}

#include "nvconv_lib.h"
@interface NVMTLComputeCommandEncoder () { @public uint8_t _nvcKP[528]; uint32_t _nvcKPLen; uint8_t _nvcCP[272]; uint32_t _nvcCPLen; BOOL _nvcIn; } @end
static id<MTLComputePipelineState> g_nvc_ps[7];
#define NVC_CMP 6
#define NVC_NVAR 5
static NSMutableDictionary *g_nvc_state;
static pthread_mutex_t g_nvc_lk = PTHREAD_MUTEX_INITIALIZER;
static _Atomic unsigned long g_nvc_ran, g_nvc_verified, g_nvc_refused, g_nvc_skips;
static inline BOOL nvmtl_nvc_skip_should_log(unsigned long *kOut) {
    if (atomic_load_explicit(&g_nvc_skips, memory_order_relaxed) >= 16) return NO;
    const unsigned long k = atomic_fetch_add_explicit(&g_nvc_skips, 1, memory_order_relaxed) + 1;
    if (k > 16) return NO;
    if (kOut) *kOut = k;
    return YES;
}
#define NVC_SKIP(why) do { unsigned long k_ = 0; if (nvmtl_nvc_skip_should_log(&k_)) nvlog("nvconv: not taken - %s (%lu)", why, k_); return 0; } while (0)
static BOOL nvmtl_nvconv_ready(id<MTLDevice> dev) {
    static int on = -1;
    if (on >= 0) return on;
    pthread_mutex_lock(&g_nvc_lk);
    if (on < 0) {
        const char *e = getenv("NVMTL_NVCONV"); on = !(e && e[0] == '0');
        if (on) {
            NSError *err = nil;
            dispatch_data_t dd = dispatch_data_create(nvconv_metallib, nvconv_metallib_len, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
            id<MTLLibrary> lib = [dev newLibraryWithData:dd error:&err];
            NSString *names[7] = { @"nvconv3_b", @"nvconv3_s", @"nvconv4_b", @"nvconv4_s", @"nvconv5_b", @"nvconv5_s", @"nvconv_cmp" };
            for (int i = 0; i < 7 && on; i++) {
                id<MTLFunction> f = [lib newFunctionWithName:names[i]];
                g_nvc_ps[i] = f ? [dev newComputePipelineStateWithFunction:f error:&err] : nil;
                if (!g_nvc_ps[i]) { on = 0; nvlog("nvconv: %s did not build (%s) - MPS's conv stays everywhere", names[i].UTF8String, err.description.UTF8String); }
            }
            g_nvc_state = [NSMutableDictionary new];
        }
        nvlog("nvconv: verified MPS-conv fast path %s (NVMTL_NVCONV=%s)", on ? "ON" : "OFF", e ? e : "unset");
    }
    pthread_mutex_unlock(&g_nvc_lk);
    return on;
}
static void nvmtl_nvconv_run(NVMTLComputeCommandEncoder *e, id<MTLComputePipelineState> ps, MTLSize grid, uint32_t variant) {
    NVMTLComputePipelineState *saved = e->_ps; NSMutableDictionary *savedTG = e->_tgLen; uint32_t savedTGMask = e->_cTgMask;
    e->_ps = (NVMTLComputePipelineState *)ps; e->_tgLen = nil; e->_cTgMask = 0; e->_nvcIn = YES;
    [e setBytes:&variant length:4 atIndex:30];
    [e dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    e->_nvcIn = NO; e->_ps = saved; e->_tgLen = savedTG; e->_cTgMask = savedTGMask;
}
static int nvmtl_nvconv_try(NVMTLComputeCommandEncoder *e, MTLSize grid, MTLSize tg) {
    if (e->_nvcIn || !e->_ps || !e->_ps->_function || ![e->_ps->_function->_fname isEqualToString:@"ndArrayConvolution2D"]) return 0;
    const uint32_t nar = e->_nvcKPLen == 368 ? 3 : e->_nvcKPLen == 448 ? 4 : e->_nvcKPLen == 528 ? 5 : 0;
    if (!nar || e->_nvcCPLen != 272) {
        unsigned long k_ = 0;
        if (nvmtl_nvc_skip_should_log(&k_)) {
            char why[200]; const uint32_t *w = (const uint32_t *)e->_nvcKP;
            snprintf(why, sizeof why, "parameter blocks %u / %u bytes (first array sizes %u,%u,%u,%u, second %u,%u,%u,%u)", e->_nvcKPLen, e->_nvcCPLen,
                     w[4], w[5], w[6], w[7], w[24], w[25], w[26], w[27]);
            nvlog("nvconv: not taken - %s (%lu)", why, k_);
        }
        return 0;
    }
    id<MTLDevice> dev = [e->_cb device];
    if (!nvmtl_nvconv_ready(dev)) return 0;
    const uint32_t *kp = (const uint32_t *)e->_nvcKP, *cp = (const uint32_t *)e->_nvcCP;
    const uint32_t cin = cp[32], cout = cp[33], kw = cp[34], kh = cp[35], groups = cp[36], batch = cp[37], sw = cp[38], sh = cp[39], dw = cp[40], dh = cp[41];
    if (groups != 1 || !cin || !cout || !kw || !kh || !batch || !sw || !sh || !dw || !dh) NVC_SKIP("groups/dims");
    for (uint32_t a = 0; a < nar; a++) if (kp[a * 20] | kp[a * 20 + 1] | kp[a * 20 + 2] | kp[a * 20 + 3]) NVC_SKIP("array offset");
    const uint32_t ob = (nar - 1) * 20;
    if (kp[4] != cin || kp[5] != sw || kp[6] != sh || kp[7] != batch || kp[8] != 1) NVC_SKIP("input descriptor");
    if (kp[24] != cout || kp[25] != cin || kp[26] != kw || kp[27] != kh || kp[28] != 1) NVC_SKIP("weights descriptor");
    if (kp[ob + 4] != cout || kp[ob + 5] != dw || kp[ob + 6] != dh || kp[ob + 7] != batch) NVC_SKIP("output sizes");
    if (kp[ob + 8] != 1 || (dw > 1 && kp[ob + 9] != cout) || (dh > 1 && kp[ob + 10] != cout * dw) || (batch > 1 && kp[ob + 11] != cout * dw * dh)) {
        unsigned long k_ = 0;
        if (nvmtl_nvc_skip_should_log(&k_)) {
            char why[160]; snprintf(why, sizeof why, "output strides %u,%u,%u,%u for cout %u x %u x %u (sizes %u,%u,%u,%u)",
                                    kp[ob + 8], kp[ob + 9], kp[ob + 10], kp[ob + 11], cout, dw, dh, kp[ob + 4], kp[ob + 5], kp[ob + 6], kp[ob + 7]);
            nvlog("nvconv: not taken - %s (%lu)", why, k_);
        }
        return 0; }
    if (nar >= 4 && (kp[44] != cout || kp[48] != 1)) NVC_SKIP("bias descriptor");
    if (nar == 5 && (kp[64] != cout || kp[65] != dw || kp[66] != dh || kp[67] != batch || kp[68] != 1 || (dw > 1 && kp[69] != cout) || (dh > 1 && kp[70] != cout * dw)))
        NVC_SKIP("residual descriptor");
    NVMTLBuffer *bi = e->_cBufAt[0], *bw = e->_cBufAt[1], *bo = (nar - 1 < NVMTL_NBUFAT) ? e->_cBufAt[nar - 1] : nil;
    NVMTLBuffer *bb = nar >= 4 ? e->_cBufAt[2] : nil, *br = nar == 5 ? e->_cBufAt[3] : nil;
    if (!bi || !bw || !bo || (nar >= 4 && !bb) || (nar == 5 && !br)) NVC_SKIP("buffer slot unbound");
    #define NVC_ROOM(buf, offv, need) ([(id<MTLBuffer>)(buf) length] >= (offv) + (uint64_t)(need) * 4)
    const uint64_t nin = (uint64_t)(cin - 1) * kp[8] + (uint64_t)(sw - 1) * kp[9] + (uint64_t)(sh - 1) * kp[10] + (uint64_t)(batch - 1) * kp[11] + 1;
    const uint64_t nwt = (uint64_t)(cout - 1) * kp[28] + (uint64_t)(cin - 1) * kp[29] + (uint64_t)(kw - 1) * kp[30] + (uint64_t)(kh - 1) * kp[31] + 1;
    const uint64_t nout = (uint64_t)cout * dw * dh * batch;
    if (!NVC_ROOM(bi, e->_cBufOff[0], nin) || !NVC_ROOM(bw, e->_cBufOff[1], nwt) || !NVC_ROOM(bo, e->_cBufOff[nar - 1], nout) || (bb && !NVC_ROOM(bb, e->_cBufOff[2], cout)) || (br && !NVC_ROOM(br, e->_cBufOff[3], nout)) || nout > 0xffffffffull) NVC_SKIP("buffer too short for f32");
    #undef NVC_ROOM
    const uint64_t M = (uint64_t)batch * dh * dw;
    const BOOL small = ((M + 127) / 128) * ((cout + 63) / 64) < 60;
    id<MTLComputePipelineState> ours = g_nvc_ps[(nar - 3) * 2 + (small ? 1 : 0)];
    const MTLSize og = small ? MTLSizeMake((M + 63) / 64, (cout + 31) / 32, 1) : MTLSizeMake((M + 127) / 128, (cout + 63) / 64, 1);
    NSMutableData *key = [NSMutableData dataWithBytes:&e->_ps length:sizeof(void *)];
    for (uint32_t a = 0; a < nar; a++) [key appendBytes:kp + a * 20 + 4 length:8 * 4];
    [key appendBytes:cp + 32 length:18 * 4];
    pthread_mutex_lock(&g_nvc_lk); NSNumber *st = g_nvc_state[key]; if (!st) g_nvc_state[key] = @0; pthread_mutex_unlock(&g_nvc_lk);
    if (st.intValue > 0) { nvmtl_nvconv_run(e, ours, og, (uint32_t)(st.intValue - 1)); g_nvc_ran++; return 1; }
    if (st) { static _Atomic unsigned long pend; if (st.intValue == 0 && ++pend <= 8) nvlog("nvconv: still pending (%lu)", (unsigned long)pend); return 0; }
    e->_nvcIn = YES; [e dispatchThreadgroups:grid threadsPerThreadgroup:tg]; e->_nvcIn = NO;
    id<MTLBuffer> outBuf = bo; const NSUInteger outOff = e->_cBufOff[nar - 1];
    id<MTLBuffer> res = [dev newBufferWithLength:32 + 48 options:MTLResourceStorageModeShared];
    memset(res.contents, 0, 32 + 48);
    const uint32_t n = (uint32_t)nout;
    for (uint32_t v = 0; v < NVC_NVAR; v++) {
        id<MTLBuffer> scratch = [dev newBufferWithLength:(NSUInteger)nout * 4 options:MTLResourceStorageModePrivate];
        [e setBuffer:scratch offset:0 atIndex:nar - 1];
        nvmtl_nvconv_run(e, ours, og, v);
        NVMTLComputePipelineState *saved = e->_ps; NSMutableDictionary *savedTG = e->_tgLen; uint32_t savedTGMask = e->_cTgMask;
        e->_ps = (NVMTLComputePipelineState *)g_nvc_ps[NVC_CMP]; e->_tgLen = nil; e->_cTgMask = 0; e->_nvcIn = YES;
        [e setBuffer:outBuf offset:outOff atIndex:5]; [e setBuffer:scratch offset:0 atIndex:6]; [e setBuffer:res offset:v * 4 atIndex:7];
        [e setBytes:&n length:4 atIndex:8]; [e setBuffer:res offset:32 atIndex:9];
        [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        e->_nvcIn = NO; e->_ps = saved; e->_tgLen = savedTG; e->_cTgMask = savedTGMask;
    }
    [e setBuffer:outBuf offset:outOff atIndex:nar - 1];
    char shape[96]; snprintf(shape, sizeof shape, "%ux%ux%u -> %u k%ux%u s%u,%u form %u", sw, sh, cin, cout, kw, kh, cp[46], cp[47], nar);
    NSString *sh_ = @(shape);
    { static _Atomic unsigned long issued; const unsigned long k = ++issued; if (k <= 96) nvlog("nvconv: verifying %s (%lu issued)", shape, k); }
    [e->_cb addCompletedHandler:^(id<MTLCommandBuffer> cb) {
        if (cb.status != MTLCommandBufferStatusCompleted) {
            pthread_mutex_lock(&g_nvc_lk); [g_nvc_state removeObjectForKey:key]; pthread_mutex_unlock(&g_nvc_lk);
            return;
        }
        const uint32_t *r = (const uint32_t *)res.contents; int pick = 0;
        for (int v = 0; v < NVC_NVAR && !pick; v++) if (r[v] == 0) pick = v + 1;
        pthread_mutex_lock(&g_nvc_lk); g_nvc_state[key] = @(pick ? pick : -1); pthread_mutex_unlock(&g_nvc_lk);
        if (pick) { const unsigned long k = ++g_nvc_verified; if (k <= 64 || !(k & (k - 1))) nvlog("nvconv: VERIFIED %s epilogue %d (%lu so far)", sh_.UTF8String, pick - 1, k); }
        else { const unsigned long k = ++g_nvc_refused; const float *sp = (const float *)(r + 8);
            if (k <= 64 || !(k & (k - 1))) nvlog("nvconv: REFUSED %s - mismatches %u/%u/%u/%u/%u of %u, MPS keeps it (%lu so far); MPS/ours(prelu) %g/%g %g/%g %g/%g %g/%g", sh_.UTF8String,
                                                  r[0], r[1], r[2], r[3], r[4], n, k, sp[0], sp[1], sp[2], sp[3], sp[4], sp[5], sp[6], sp[7]); }
    }];
    return 1;
}

/* The SPIR-V of a kernel with sampler states and threadgroup lengths built in. The pipeline's own function stays as it is (other encoders
 * read it without a lock): *linked is the function with its visible functions. A link failure is passed on, never translated without them. */
static NSData *nvmtl_compute_sampler_spirv(NVMTLFunction *fn, MTLLinkedFunctions *lf, NSArray *libs, NSDictionary *samplers, NSDictionary *tg, NVMTLFunction **linked, NSString **why) {
    if (fn && !fn->_isLinked && (nvmtl_fn_must_link(fn) || nvmtl_linked_functions_has_any(lf) || libs.count)) {
        NSError *le = nil;
        id<MTLFunction> l = nvmtl_link_stage(fn, lf, libs, &le);
        if (![l isKindOfClass:[NVMTLFunction class]]) { *why = le.localizedDescription ?: @"nvmtl_link_stage failed"; return nil; }
        fn = (NVMTLFunction *)l;
    }
    if (linked) *linked = fn;
    return fn ? nvmtl_translate_variant(fn, samplers, tg, why) : nil;
}
extern BOOL nvmtl_embeds_nothing(NVMTLFunction *);
static uint32_t *nvmtl_srgb_spirv(const uint32_t *, size_t, const uint64_t [2], size_t *);
static void nvmtl_srgb_slots(const nvk_cmdbuf *, const uint64_t [2], uint64_t [2]);
static NSData *nvmtl_srgb_key(const uint64_t slots[2]) {
    const uint64_t key[] = { 0x3242475253ull, slots[0], slots[1] }; // SRGB2 includes storage reads
    return [NSData dataWithBytes:key length:sizeof key];
}
static NSData *nvmtl_srgb_module(NSData *source, NSData *key) {
    if (!source || source.length % 4) return nil;
    uint64_t slots[2]; [key getBytes:slots range:NSMakeRange(8, sizeof slots)];
    size_t n;
    uint32_t *words = nvmtl_srgb_spirv(source.bytes, source.length / 4, slots, &n);
    if (words) return [NSData dataWithBytesNoCopy:words length:n*4 freeWhenDone:YES];
    nvlog("sRGB: cannot trace the storage accesses of this kernel - it runs with the linear views, its values are not converted");
    return source;
}
// Both the in-process and stored pipeline keys include the sampler JSON or the sRGB slot mask.
static NVMTLComputePipelineState *nvmtl_compute_sampler_variant(NVMTLComputePipelineState *base, NSDictionary *samplers, NSDictionary *tg, NSData *skey, BOOL srgb, NSString **why) {
    NVMTLComputePipelineState *ps = [NVMTLComputePipelineState new];
    NVMTLFunction *f = base->_function; MTLLinkedFunctions *lf = base->_linkedFunctions; NSArray *libs = base->_preloadedLibraries;
    // A curve variant specializes the already selected sampler/threadgroup pipeline.
    NSData *(^make)(void) = srgb ? base->_variantMake : NULL;
    NSData *source = srgb ? base->_variantSpirv : nil;
    ps->_variantMake = ^{
        NSString *w = nil;
        NSData *module = source ?: (make ? make() : nvmtl_compute_sampler_spirv(f, lf, libs, samplers, tg, NULL, &w));
        return srgb ? nvmtl_srgb_module(module, skey) : module;
    };
    ps->_function = f;
    ps->_p.ag_owner = (__bridge const void *)ps;
    nvmtl_fsc_t *fsc = nvmtl_fscache_active() && nvmtl_vk_pipeline_binary_active() && base->_p.has_pso_key && skey ? nvmtl_fsc_global() : NULL;
    uint8_t key[32];
    if (fsc) {
        CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
        CC_SHA256_Update(&ctx, "CSMP1", 5); CC_SHA256_Update(&ctx, base->_p.pso_key, 32); CC_SHA256_Update(&ctx, skey.bytes, (CC_LONG)skey.length);
        CC_SHA256_Final(key, &ctx);
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_PSO_BINARY, key, &sl)) {
            const int bad = nvmtl_vk_replay_compute_pso_binary(sl.data, sl.size, key, &ps->_p);
            nvmtl_fsc_release(&sl);
            if (!bad) { ps->_p.ag_owner = (__bridge const void *)ps; return ps; }
        }
    }
    NVMTLFunction *linked = f;
    NSData *spirv = srgb ? ps->_variantMake() : nvmtl_compute_sampler_spirv(f, lf, libs, samplers, tg, &linked, why);
    if (!spirv) return nil;
    ps->_function = linked; ps->_variantSpirv = spirv;
    uint8_t *rec = NULL; size_t recLen = 0;
    if (nvmtl_vk_compute_pipeline_create_cap(spirv.bytes, spirv.length, fsc ? key : NULL, NULL, &ps->_p, &rec, &recLen)) {
        *why = @"Vulkan compute pipeline creation failed"; return nil;
    }
    ps->_p.ag_owner = (__bridge const void *)ps;
    // A stored pipeline comes back with the function as it was before linking: not when linking added bindings of its own. The base may
    // have linked it already (then linked == f), and comes from the store unlinked in the next process.
    if (fsc && rec && ((linked == f && !f->_isLinked) || nvmtl_embeds_nothing(linked)))
        (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_PSO_BINARY, key, rec, recLen, NVMTL_FSC_PUT_ASYNC | NVMTL_FSC_PUT_REPLACE);
    free(rec);
    return ps;
}

@implementation NVMTLComputeCommandEncoder
- (unsigned long long)globalTraceObjectID { return nvmtl_global_trace_id(self); }
// Strides for the stage_in layouts that were built with MTLBufferLayoutStrideDynamic; the dispatch picks the pipeline for them.
- (void)nvmtlStride:(NSUInteger)st atIndex:(NSUInteger)i {
    if (i >= 31 || st == MTLAttributeStrideStatic) return;
    if (!_cStrides) _cStrides = [NSMutableDictionary new];
    _cStrides[@(i)] = @(st);
}
- (BOOL)nvmtlPickStrides {
    NVMTLComputePipelineState *ps = nvmtl_compute_with_strides(_psDyn, _cStrides);
    if (!ps) {
        [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
            userInfo:@{ NSLocalizedDescriptionKey: @"a compute stage_in layout with a dynamic stride has no usable attributeStride" }]];
        return NO;
    }
    if (ps != _ps) { _ps = ps; _e78Key = nil; _e78VarSel = nil; nvmtl_retain_resource(_cb, ps); }
    return YES;
}
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    [self nvmtlStride:st atIndex:i]; [self setBuffer:b offset:o atIndex:i]; }
- (void)setBufferOffset:(NSUInteger)o attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    [self nvmtlStride:st atIndex:i]; [self setBufferOffset:o atIndex:i]; }
- (void)setBuffers:(const id<MTLBuffer> __unsafe_unretained [])bs offsets:(const NSUInteger *)offs attributeStrides:(const NSUInteger *)sts withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:bs ? bs[k] : nil offset:offs ? offs[k] : 0 attributeStride:sts ? sts[k] : MTLAttributeStrideStatic atIndex:r.location + k]; }
- (void)setBytes:(const void *)bytes length:(NSUInteger)len attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    [self nvmtlStride:st atIndex:i]; [self setBytes:bytes length:len atIndex:i]; }
- (void)useHeaps:(const id<MTLHeap> __unsafe_unretained [])hs count:(NSUInteger)n {
    if (n && _cb) _cb->_c.host_copy_untracked = 1;
    nvmtl_use_heaps(_cb, hs, n, self);
}
- (void)setSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++)
        [self setSamplerState:s ? s[k] : nil lodMinClamp:lo ? lo[k] : 0.0f lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location + k]; }
- (MTLDispatchType)dispatchType { return _e78Concurrent ? MTLDispatchTypeConcurrent : MTLDispatchTypeSerial; }
- (void)nvmtlSyncLegacyForSass {
    if (!_bufAt) _bufAt = [NSMutableDictionary new];
    [_bufAt removeAllObjects];
    uint32_t bm = _cBufMask;
    while (bm) {
        uint32_t i = (uint32_t)__builtin_ctz(bm);
        bm &= bm - 1u;
        if (_cBufAt[i]) {
            if (_cBufInlineMask & (1u << i))
                _bufAt[@(i)] = @[_cBufAt[i], @(_cBufOff[i]), @(_cBufInlineLen[i]), @(_cBufInlineBase[i])];
            else
                _bufAt[@(i)] = @[_cBufAt[i], @(_cBufOff[i])];
        }
    }
    if (_cTgMask) {
        if (!_tgLen) _tgLen = [NSMutableDictionary new];
        uint32_t tm = _cTgMask;
        while (tm) {
            uint32_t i = (uint32_t)__builtin_ctz(tm);
            tm &= tm - 1u;
            _tgLen[[NSString stringWithFormat:@"%u", i]] = @(_cTgLen[i]);
        }
    }
}
- (NVMTLComputePipelineState *)nvmtlSamplerPipeline {
    if (!_ps) return nil;
    if (_psDyn && ![self nvmtlPickStrides]) return nil;
    NVMTLComputePipelineState *selected = _ps;
    const BOOL needsVariant = (_cSampMask != 0) || (_cTgMask != 0) || _samplers.count || _tgLen.count;
    if (needsVariant && _e78VarSel && _e78VarFor == _ps && nvmtl_enc78_on(NVMTL_E78_H5)) {
        selected = _e78VarSel; nvmtl_enc78_count(E78C_VARHIT, 1);
    } else if (needsVariant) {
        NSMutableDictionary *sDict = _samplers ? [_samplers mutableCopy] : [NSMutableDictionary new];
        uint16_t sm = _cSampMask;
        while (sm) {
            uint32_t i = (uint32_t)__builtin_ctz(sm);
            sm &= (uint16_t)(sm - 1u);
            if (_cSampDict[i]) sDict[[NSString stringWithFormat:@"%u", i]] = _cSampDict[i];
        }
        NSMutableDictionary *tgDict = _tgLen ? [_tgLen mutableCopy] : [NSMutableDictionary new];
        uint32_t tm = _cTgMask;
        while (tm) {
            uint32_t i = (uint32_t)__builtin_ctz(tm);
            tm &= tm - 1u;
            tgDict[[NSString stringWithFormat:@"%u", i]] = @(_cTgLen[i]);
        }
        if (!_e78Key || !nvmtl_enc78_on(NVMTL_E78_H5))
            _e78Key = [NSJSONSerialization dataWithJSONObject:@{@"s": sDict, @"tg": tgDict} options:NSJSONWritingSortedKeys error:NULL];
        NSData *key = _e78Key;
        nvmtl_enc78_count(E78C_VARMISS, 1);
        @synchronized (_ps) {
            if (!_ps->_samplerVariants) _ps->_samplerVariants = [NSMutableDictionary new];
            id cached = _ps->_samplerVariants[key];
            if (cached == [NSNull null]) return nil;
            selected = cached;
            if (!selected) {
                NSString *why = nil;
                selected = nvmtl_compute_sampler_variant(_ps, sDict, tgDict, key, NO, &why);
                if (!selected) {
                    nvlog("compute pixel sampler specialization REFUSED %s: %s",
                          _ps->_function->_fname.UTF8String ?: "?", why.UTF8String ?: "?");
                    _ps->_samplerVariants[key] = [NSNull null];
                    return nil;
                }
                _ps->_samplerVariants[key] = selected;
                nvlog("compute pixel sampler variant built: %s", _ps->_function->_fname.UTF8String ?: "?");
            }
        }
        _e78VarFor = _ps; _e78VarSel = selected;
    }
    // The setter already retained the base state. Only a selected variant or
    // an internal convolution pipeline assigned directly needs another hold.
    if (selected != _ps || _nvcIn) nvmtl_retain_resource(_cb, selected);
    if (!nvmtl_bind_embedded(_cb, NVMTL_SET_VERTEX, (selected && selected->_function) ? selected->_function : _ps->_function, _cBufAt, _cBufOff)) return nil;
    if (_srgbWritten[0] | _srgbWritten[1] | _cb->_c.srgb_embedded[0] | _cb->_c.srgb_embedded[1]) {
        uint64_t slots[2];
        nvmtl_srgb_slots(&_cb->_c, _srgbWritten, slots);
        if (!(slots[0] | slots[1])) return selected;
        NSData *key = nvmtl_srgb_key(slots);
        @synchronized (selected) {
            if (!selected->_samplerVariants) selected->_samplerVariants = [NSMutableDictionary new];
            NVMTLComputePipelineState *variant = selected->_samplerVariants[key];
            if (!variant) {
                NSString *why = nil;
                variant = nvmtl_compute_sampler_variant(selected, nil, nil, key, YES, &why);
                if (!variant) {
                    [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                        userInfo:@{NSLocalizedDescriptionKey: why ?: @"sRGB storage variant failed"}]];
                    return nil;
                }
                selected->_samplerVariants[key] = variant;
            }
            nvmtl_retain_resource(_cb, variant);
            return variant;
        }
    }
    return selected;
}
static int nvmtl_zprobe_on(void);
- (void)nvmtlUpdateSrgbWrites {
    uint64_t writes[2];
    if (nvmtl_function_write_tex_mask(_ps ? _ps->_function : nil, writes) < 0 && _ps) {
        // Without reflection the module itself must resolve the candidate bindings.
        uint32_t n = MIN(128u, _ps->_p.stex_hi[0]);
        writes[0] = n >= 64 ? UINT64_MAX : (1ull << n) - 1;
        writes[1] = n <= 64 ? 0 : UINT64_MAX >> (128 - n);
    }
    for (unsigned w = 0; w < 2; w++) _srgbWritten[w] = _srgbBound[w] & writes[w];
}
- (void)setComputePipelineState:(id<MTLComputePipelineState>)ps {
    _ps = (NVMTLComputePipelineState *)ps; nvmtl_retain_resource(_cb, ps);
    _psDyn = _ps && _ps->_dynDesc ? _ps : nil;
    if (_srgbBound[0] | _srgbBound[1]) [self nvmtlUpdateSrgbWrites];
    for (NSNumber *slot in _unwritten.allKeys)
        if (nvmtl_function_writes_texture(_ps ? _ps->_function : nil, slot.unsignedIntegerValue)) [self setTexture:_unwritten[slot] atIndex:slot.unsignedIntegerValue];
    if (ps && nvmtl_zprobe_on())
        nvlog("ZENC setPipeline %s  tew=%lu maxT=%lu staticTG=%lu",
              _ps && _ps->_function ? _ps->_function->_fname.UTF8String : "?",
              (unsigned long)[ps threadExecutionWidth], (unsigned long)[ps maxTotalThreadsPerThreadgroup],
              (unsigned long)[ps staticThreadgroupMemoryLength]);
}
- (void)setTexture:(id<MTLTexture>)t atTextureIndex:(NSUInteger)ti samplerState:(id<MTLSamplerState>)s atSamplerIndex:(NSUInteger)si {
    [self setTexture:t atIndex:ti];
    [self setSamplerState:s atIndex:si];
}
- (void)useResidencySet:(id<MTLResidencySet>)r {}
- (void)useResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n {}
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off atIndex:(NSUInteger)i {
    NVMTLBuffer *nb = (NVMTLBuffer *)b;
    if (!nb) {
        if (i < NVMTL_NBUFAT) {
            _cBufAt[i] = nil; _cBufOff[i] = 0; _cBufInlineLen[i] = 0; _cBufInlineBase[i] = 0;
            _cBufMask &= ~(1u << i); _cBufInlineMask &= ~(1u << i);
        }
        if (_bufAt) [_bufAt removeObjectForKey:@(i)];   // the binding table must not keep the previous resource
        size_t zoff = 0;
        NVMTLBuffer *zb = nvmtl_bytes_ring(_cb, 16, &zoff);
        const BOOL zring = zb != nil;
        if (!zring) {
            zb = [NVMTLBuffer new];
            if (nvmtl_vk_buffer_create(16, 1, &zb->_b)) { nvlog("compute setBuffer: nil at %lu - zero buffer create FAILED", (unsigned long)i); return; }
        }
        if (zb->_b.map) memset((uint8_t *)zb->_b.map + zoff, 0, 16);
        if (nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, &zb->_b, zoff)) nvlog("compute setBuffer: nil at %lu - bind FAILED", (unsigned long)i);
        if (!zring) {
            if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new];
            [_cb->_scratch addObject:zb];
        }
        if (nvmtl_zprobe_on()) nvlog("ZENC setBuffer  idx %-3lu len 0        off 0  (nil -> zero-filled)", (unsigned long)i);
        return;
    }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:nb];
    if (i < NVMTL_NBUFAT) {
        _cBufAt[i] = nb; _cBufOff[i] = off; _cBufInlineLen[i] = 0; _cBufInlineBase[i] = 0;
        _cBufMask |= (1u << i); _cBufInlineMask &= ~(1u << i);
    } else {
        if (!_bufAt) _bufAt = [NSMutableDictionary new];
        _bufAt[@(i)] = @[nb, @(off)];
    }
    if (nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, &nb->_b, off))
        nvlog("compute setBuffer: bind FAILED");
    else if (i < NVMTL_NBUFAT && nvmtl_shared_host_copy(nb))
        nvmtl_vk_note_host_copy_binding(&_cb->_c, nb->_b.buf, (uint32_t)i);
    if (nvmtl_zprobe_on()) {
        static const char *ZH = "0123456789abcdef";
        char hx[96]; size_t hn = 0;
        size_t cap = nb->_b.size < 32 ? nb->_b.size : 32;
        if (nb->_b.map) for (size_t k = 0; k < cap; k++) {
            uint8_t byte = ((const uint8_t *)nb->_b.map)[k];
            hx[hn++] = ZH[byte >> 4]; hx[hn++] = ZH[byte & 15];
        }
        hx[hn] = 0;
        nvlog("ZENC setBuffer  idx %-3lu len %-8lu off %lu  %s%s", (unsigned long)i,
              (unsigned long)[(id<MTLBuffer>)b length], (unsigned long)off,
              nb->_b.map ? "bytes " : "NO HOST MAP (private - bytes unreadable from here)", hx);
    }
}
- (void)setAccelerationStructure:(id<MTLAccelerationStructure>)as atBufferIndex:(NSUInteger)i {
    [self setBuffer:(id<MTLBuffer>)as offset:0 atIndex:i];
    NVMTLAccelerationStructure *a = (NVMTLAccelerationStructure *)as;
    if (a && [(id)a isKindOfClass:[NVMTLAccelerationStructure class]] && a->_uid.buf && _cb)
        nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 31, &a->_uid, 0);
}
- (void)setBytes:(const void *)bytes length:(NSUInteger)len atIndex:(NSUInteger)i {
    if (i == 23 && len <= sizeof _nvcKP && bytes) { memcpy(_nvcKP, bytes, len); _nvcKPLen = (uint32_t)len; }
    else if (i == 29 && len == sizeof _nvcCP && bytes) { memcpy(_nvcCP, bytes, len); _nvcCPLen = (uint32_t)len; }
    size_t roff = 0;
    const BOOL dupable = _cb && bytes && len && len <= NVMTL_G79_DUPMAX && i < NVMTL_G79_DUPIDX && nvmtl_g79_on(NVMTL_G79_DUP);
    if (dupable && _cb->_g79BRing[i] && _cb->_g79BLen[i] == len && !memcmp(_cb->_g79B[i], bytes, len)) {
        if (nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, &_cb->_g79BRing[i]->_b, _cb->_g79BOff[i])) nvlog("compute setBytes: bind FAILED");
        // The binding table follows the binding: kernels run from compiled machine code read their buffer
        // addresses from it, and a stale entry hands the GPU an address that belongs to nothing.
        if (i < NVMTL_NBUFAT) {
            _cBufAt[i] = _cb->_g79BRing[i]; _cBufOff[i] = _cb->_g79BOff[i];
            _cBufInlineLen[i] = len; _cBufInlineBase[i] = _cb->_g79BOff[i];
            _cBufMask |= (1u << i); _cBufInlineMask |= (1u << i);
        } else {
            if (!_bufAt) _bufAt = [NSMutableDictionary new];
            _bufAt[@(i)] = @[_cb->_g79BRing[i], @(_cb->_g79BOff[i]), @(len), @(_cb->_g79BOff[i])];
        }
        nvmtl_g79_count(G79C_BYTESDUP);
        return;
    }
    NVMTLBuffer *nb = nvmtl_bytes_ring(_cb, len, &roff);
    BOOL ring = nb != nil;
    if (!ring) {
        nb = [NVMTLBuffer new];
        if (nvmtl_vk_buffer_create(len < 16 ? 16 : len, 1, &nb->_b)) { nvlog("compute setBytes: create FAILED"); return; }
        nvmtl_enc78_count(E78C_BYTESOLD, 1);
    } else { nvmtl_enc78_count(E78C_RING, 1); nvmtl_enc78_count(E78C_RINGBYTES, len); }
    if (nb->_b.map) memcpy((uint8_t *)nb->_b.map + roff, bytes, len);
    if (dupable) {
        _cb->_g79BRing[i] = ring && nb->_b.map ? nb : nil; _cb->_g79BOff[i] = roff; _cb->_g79BLen[i] = (uint32_t)len;
        memcpy(_cb->_g79B[i], bytes, len);
    }
    if (i < NVMTL_NBUFAT) {
        _cBufAt[i] = nb; _cBufOff[i] = roff; _cBufInlineLen[i] = len; _cBufInlineBase[i] = roff;
        _cBufMask |= (1u << i); _cBufInlineMask |= (1u << i);
    } else {
        if (!_bufAt) _bufAt = [NSMutableDictionary new];
        _bufAt[@(i)] = @[nb, @(roff), @(len), @(roff)];   // buffer, offset, inline length, base
    }
    if (nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, &nb->_b, roff)) nvlog("compute setBytes: bind FAILED");
    if (nvmtl_zprobe_on()) {
        const uint32_t *zw = (const uint32_t *)bytes; char zb[220]; int zo = 0;
        for (NSUInteger k = 0; (k + 1) * 4 <= len && k < 13 && zo < 190; k++)
            zo += snprintf(zb + zo, sizeof zb - (size_t)zo, "%08x ", zw[k]);
        zb[zo] = 0;
        nvlog("ZENC setBytes   idx %-3lu len %-4lu map %s words: %s", (unsigned long)i,
              (unsigned long)len, nb->_b.map ? "yes" : "NO", zb);
    }
    if (ring) return;
    if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new];
    [_cb->_scratch addObject:nb];
}

#define NVMTL_ZPROBE_MAX 64
#define NVMTL_ZDISP_MAX 400
static NSMutableArray *g_zprobe;
static int nvmtl_zprobe_on(void) {
    static int on = -1;
    if (on < 0) on = NVMTL_RELEASE ? 0 : ([[NSProcessInfo processInfo] environment][@"NVMTL_ZPROBE"] ? 1 : 0);
    return on;
}
static void nvmtl_zprobe_dispatch(const char *kernel, const uint32_t *t, const uint32_t *l) {
    if (!nvmtl_zprobe_on()) return;
    static unsigned seq = 0;
    if (seq >= NVMTL_ZDISP_MAX) return;
    seq++;
    nvlog("ZDISP #%u %s threads %ux%ux%u local %ux%ux%u", seq, kernel ? kernel : "(no pipeline set)",
          t[0], t[1], t[2], l[0], l[1], l[2]);
}
static void nvmtl_zprobe_record(NVMTLTexture *t, const char *kernel, unsigned idx, unsigned stex) {
    if (!nvmtl_zprobe_on() || !t) return;
    @synchronized ([NVMTLTexture class]) {
        if (!g_zprobe) g_zprobe = [NSMutableArray new];
        if (g_zprobe.count >= NVMTL_ZPROBE_MAX) return;
        [g_zprobe addObject:@[t, @(kernel ?: "(no pipeline set)"), @(idx), @(stex)]];
    }
}
static void nvmtl_zprobe_drain(void) {
    if (!nvmtl_zprobe_on()) return;
    NSArray *snap = nil;
    @synchronized ([NVMTLTexture class]) { snap = g_zprobe; g_zprobe = nil; }
    for (NSArray *e in snap) {
        NVMTLTexture *t = e[0];
        const char *kn = [e[1] UTF8String];
        unsigned idx = [e[2] unsignedIntValue], stex = [e[3] unsignedIntValue];
        nvk_image *im = [t nvi];
        if (!im || !im->w || !im->h || !im->bpp) { nvlog("ZPROBE %s tex(%u) stex=%u: %p has no image - SKIPPED (a fact about the probe, not about the pixels)", kn, idx, stex, (__bridge void *)t); continue; }
        uint32_t rw = im->w > 256 ? 256 : im->w, rh = im->h > 256 ? 256 : im->h;
        size_t row = (size_t)rw * im->bpp;
        NSMutableData *md = [NSMutableData dataWithLength:row * rh];
        if (!md) continue;
        [t getBytes:md.mutableBytes bytesPerRow:row fromRegion:MTLRegionMake2D(0, 0, rw, rh) mipmapLevel:0];
        unsigned nz = 0, nn = 0;
        nvmtl_nonzero(md.mutableBytes, row, row, rh, &nz, &nn);
        nvlog("ZPROBE %s tex(%u) stex=%u: %p %ux%u x%u slice(s) bpp %u storage %u -> NONZERO %u/%u bytes in %ux%u of slice 0",
              kn, idx, stex, (__bridge void *)t, im->w, im->h, im->layers, im->bpp, im->storage, nz, nn, rw, rh);
    }
}
- (void)nvmtlComputeNoteWrites:(const nvk_pipeline *)cp {
    const uint32_t ro = cp ? cp->compute_readonly_slots : 0u;
    uint32_t bm = _cBufMask & ~_cBufInlineMask & ~ro;
    while (bm) {
        const uint32_t slot = (uint32_t)__builtin_ctz(bm);
        bm &= bm - 1u;
        if (_cBufAt[slot]) nvmtl_retain_write(_cb, _cBufAt[slot]);
    }
    if (_bufAt.count) {
        for (NSNumber *k in _bufAt) {
            NSArray *entry = _bufAt[k];
            if (entry.count == 2) nvmtl_retain_write(_cb, entry[0]);
        }
    }
}
- (void)nvmtlComputeMarkDirtySurfaces {
    if ((_cSurfMask[0] | _cSurfMask[1]) == 0ull) return;
    uint64_t wmask[2] = { 0ull, 0ull };
    const int rstate = nvmtl_function_write_tex_mask(_ps ? _ps->_function : nil, wmask);
    for (uint32_t w = 0; w < 2u; w++) {
        uint64_t m = _cSurfMask[w];
        while (m) {
            const uint32_t b = (uint32_t)__builtin_ctzll(m);
            m &= m - 1ull;
            const uint32_t idx = (w << 6) | b;
            NVMTLTexture *st = _cSurfTex[idx];
            if (!st) continue;
            if (nvmtl_compute_slot_should_dirty((uint64_t)st->_usage, st->_stex ? 1 : 0,
                    (st->_tbView && st->_tbStorage) ? 1 : 0, rstate, idx, wmask)) {
                nvmtl_surf_dirty_full(_cb, st);
                nvmtl_retain_write(_cb, st);
            }
        }
    }
}
- (void)setTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i {
    NVMTLTexture *nt = (NVMTLTexture *)t;
    if (_unwritten) [_unwritten removeObjectForKey:@(i)];
    if (i < NVMTL_CTEX_SLOTS) {
        _srgbBound[i >> 6] &= ~(1ull << (i & 63));
        _srgbWritten[i >> 6] &= ~(1ull << (i & 63));
    }
    if (nvmtl_sass_tables_wanted()) {
        if (nt) { if (!_sassTextures) _sassTextures = [NSMutableDictionary new]; _sassTextures[@(i)] = nt; }
        else if (_sassTextures) [_sassTextures removeObjectForKey:@(i)];
    }
    if (!nt) {
        if (i < NVMTL_CTEX_SLOTS) {
            nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, NULL, NULL);
            nvmtl_vk_bind_storage_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, NULL, NULL, 0);
            const uint64_t bit = 1ull << (i & 63u);
            if (_cSurfMask[i >> 6] & bit) {
                _cSurfTex[i] = nil;
                _cSurfMask[i >> 6] &= ~bit;
            }
        }
        return;
    }
    if (nt->_parent && nt->_baseLevel) nvmtl_mips_written(_cb, nt);
    if (nvmtl_zprobe_on())
        nvmtl_zprobe_record(nt, _ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL, (unsigned)i, nt->_stex ? 1u : 0u);
    nvmtl_retain_resource(_cb, nt);
    nvmtl_surface_in_for_cb(_cb, nt);
    {
        NVMTLTexture *surfRoot = nt->_parent ? nt->_parent : nt;
        if (i < NVMTL_CTEX_SLOTS) {
            const uint64_t bit = 1ull << (i & 63u);
            if (surfRoot->_surf) {
                _cSurfTex[i] = nt;
                _cSurfMask[i >> 6] |= bit;
            } else if (_cSurfMask[i >> 6] & bit) {
                _cSurfTex[i] = nil;
                _cSurfMask[i >> 6] &= ~bit;
            }
        } else if (surfRoot->_surf && nvmtl_usage_wants_storage((uint64_t)nt->_usage) &&
                   (nt->_stex || (nt->_tbView && nt->_tbStorage))) {
            nvmtl_surf_dirty_full(_cb, nt);
        }
    }
    if (nt->_tbView) {
        if (nt->_tbStorage) nvmtl_retain_write(_cb, nt);
        nvmtl_vk_bind_texel_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, nt->_tbView, nt->_tbStorage);
    } else {
    const BOOL fnWrites = nvmtl_function_writes_texture(_ps ? _ps->_function : nil, i);
    BOOL twin, curve;
    void *view = nvmtl_storage_view_for(_cb, nt, fnWrites, &twin, &curve);
    if (nvmtl_vk_cmd_prepare_sampled_image(&_cb->_c, [nt nvi], nt->_stex || curve)) { nvlog("compute setTexture: image layout preparation refused"); return; }
    if (nvmtl_vk_bind_texture_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, [nt nvsampleview], nvmtl_cube_token(nt))) nvlog("compute setTexture: bind FAILED");
    if (curve && i < NVMTL_CTEX_SLOTS) {
        _srgbBound[i >> 6] |= 1ull << (i & 63);
        [self nvmtlUpdateSrgbWrites];
    }
    const BOOL stWrite = nt->_stex || curve || fnWrites;
    if (stWrite) (nt->_parent ?: nt)->_rtFresh = NO;
    if (fnWrites || curve || (nt->_stex && nvmtl_usage_wants_storage(nt->_usage)))
        nvmtl_retain_write(_cb, nt);
    nvmtl_vk_bind_storage_view(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, view, nvmtl_level_token(nt), twin);
    // A later pipeline may need a copy or a retry of a failed linear view.
    if (!stWrite && i < NVMTL_CTEX_SLOTS && nvmtl_storage_wrapper_allows_write(nt->_usage, nt->_ownView != NULL,
            nvmtl_srgb8(nt->_fmt) && [nt nvi]->storage)) {
        if (!_unwritten) _unwritten = [NSMutableDictionary new];
        _unwritten[@(i)] = nt;
    }
    }
}
- (void)nvmtlE78Barrier:(BOOL)indirect {
    int kind;
    if (indirect) {
        if (!_e78NDisp) {
            kind = (_cb->_g79C2C && nvmtl_g79_on(NVMTL_G79_ENC)) ? 3 : 0;
            nvmtl_g79_count(kind ? G79C_ENCNARROW : G79C_ENCFULL);
        } else if (nvmtl_enc78_on(NVMTL_E78_P1)) {
            kind = 3;
        } else {
            kind = 0;
        }
    }
    else if (!_e78NDisp) {
        kind = _cb->_g79C2C && nvmtl_g79_on(NVMTL_G79_ENC) ? 1 : 0;
        nvmtl_g79_count(kind ? G79C_ENCNARROW : G79C_ENCFULL);
    }
    else if (_e78Concurrent && nvmtl_enc78_on(NVMTL_E78_H7)) {
        kind = _g79Bar ? 1 : 2;
        if (_g79Bar) nvmtl_g79_count(G79C_BARFOLD);
    }
    else if (nvmtl_enc78_on(NVMTL_E78_P1)) kind = 1;
    else kind = 0;
    _g79Bar = NO;
    _e78NDisp++;
    if (kind == 0) nvmtl_vk_cmd_barrier(&_cb->_c);
    else if (kind == 1) nvmtl_vk_cmd_barrier_c2c(&_cb->_c);
    else if (kind == 3) nvmtl_vk_cmd_barrier_c2c_indirect(&_cb->_c);
    if (kind) _e78Loose = YES;
    nvmtl_enc78_count(E78C_DISP, 1); nvmtl_enc78_count(kind == 3 ? E78C_NARROW : E78C_FULL + kind, 1);
    if (_e78Concurrent) nvmtl_enc78_count(E78C_CONC, 1);
}
- (void)dispatchThreadgroups:(MTLSize)grid threadsPerThreadgroup:(MTLSize)tg {
    if (_ps && _ps->_sassKernel && !(_srgbWritten[0] | _srgbWritten[1])) {
        int ran = nvmtl_sass_dispatch(self, grid, tg, 0, !_ps->_sassOnly);
        if (ran) { if (ran > 0) { [self nvmtlComputeNoteWrites:&_ps->_p]; [self nvmtlComputeMarkDirtySurfaces]; if (_cb->_stTwins.count) nvmtl_storage_twins_out(_cb, _ps->_function); } return; }
    }
    if (!_nvcIn && nvmtl_nvconv_try(self, grid, tg)) {
        _cb->_c.host_copy_untracked = 1;
        [self nvmtlComputeNoteWrites:NULL];
        [self nvmtlComputeMarkDirtySurfaces];
        return;
    }
    NVMTLComputePipelineState *selected = [self nvmtlSamplerPipeline];
    if (!selected) { nvlog("dispatch with no valid compute sampler pipeline"); return; }
    uint32_t l[3] = { (uint32_t)tg.width, (uint32_t)tg.height, (uint32_t)tg.depth };
    uint32_t t[3] = { (uint32_t)(grid.width * tg.width), (uint32_t)(grid.height * tg.height), (uint32_t)(grid.depth * tg.depth) };
    if (nvmtl_vk_tg_reject(l, t, _ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL, selected->_p.lin)) return;
    if (nvmtl_zprobe_on())
        nvmtl_zprobe_dispatch(_ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL, t, l);
    if (nvmtl_trace_on()) { char bufs_[600]; nvmtl_vk_trace_buffers(&_cb->_c, bufs_, sizeof bufs_);
        nvtrace("DISPATCH %s | threads %ux%ux%u tg %ux%ux%u", (_ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL) ?: "-", t[0], t[1], t[2], l[0], l[1], l[2]);
        nvtrace("  BUFS%s", bufs_); }
    [self nvmtlE78Barrier:NO];
    if (nvmtl_vendor_dispatch_sass(selected, &_cb->_c, t, l) != 0) nvmtl_vk_cmd_dispatch_threads(&_cb->_c, &selected->_p, t, l);
    [self nvmtlComputeNoteWrites:&selected->_p];
    [self nvmtlComputeMarkDirtySurfaces];
    if (_cb->_stTwins.count) nvmtl_storage_twins_out(_cb, _ps->_function);
}
- (void)dispatchThreads:(MTLSize)threads threadsPerThreadgroup:(MTLSize)tg {
    if (_ps && _ps->_sassKernel && !(_srgbWritten[0] | _srgbWritten[1])) {
        int ran = nvmtl_sass_dispatch(self, threads, tg, 1, !_ps->_sassOnly);
        if (ran) { if (ran > 0) { [self nvmtlComputeNoteWrites:&_ps->_p]; [self nvmtlComputeMarkDirtySurfaces]; if (_cb->_stTwins.count) nvmtl_storage_twins_out(_cb, _ps->_function); } return; }
    }
    NVMTLComputePipelineState *selected = [self nvmtlSamplerPipeline];
    if (!selected) { nvlog("dispatch with no valid compute sampler pipeline"); return; }
    uint32_t l[3] = { (uint32_t)tg.width, (uint32_t)tg.height, (uint32_t)tg.depth };
    uint32_t t[3] = { (uint32_t)threads.width, (uint32_t)threads.height, (uint32_t)threads.depth };
    if (nvmtl_vk_tg_reject(l, t, _ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL, selected->_p.lin)) return;
    if (nvmtl_zprobe_on())
        nvmtl_zprobe_dispatch(_ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL, t, l);
    if (nvmtl_trace_on()) { char bufs_[600]; nvmtl_vk_trace_buffers(&_cb->_c, bufs_, sizeof bufs_);
        nvtrace("DISPATCH %s | threads %ux%ux%u tg %ux%ux%u", (_ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL) ?: "-", t[0], t[1], t[2], l[0], l[1], l[2]);
        nvtrace("  BUFS%s", bufs_); }
    [self nvmtlE78Barrier:NO];
    if (nvmtl_vendor_dispatch_sass(selected, &_cb->_c, t, l) != 0) nvmtl_vk_cmd_dispatch_threads(&_cb->_c, &selected->_p, t, l);
    [self nvmtlComputeNoteWrites:&selected->_p];
    [self nvmtlComputeMarkDirtySurfaces];
    if (_cb->_stTwins.count) nvmtl_storage_twins_out(_cb, _ps->_function);
}
- (void)setBufferOffset:(NSUInteger)off atIndex:(NSUInteger)i {
    if (i < NVMTL_NBUFAT) {
        if (_cBufAt[i]) { off += _cBufInlineBase[i]; _cBufOff[i] = off; _cBufInlineMask &= ~(1u << i); }   // base is 0 unless setBytes
    } else if (_bufAt) {
        NSArray *b = _bufAt[@(i)];
        if (b.count > 3) { off += [b[3] unsignedIntegerValue]; _bufAt[@(i)] = @[b[0], @(off), b[2], b[3]]; }
        else if (b) _bufAt[@(i)] = @[b[0], @(off)];
    }
    if (nvmtl_buffer_offset(_cb, NVMTL_SET_VERTEX, i, i < NVMTL_NBUFAT ? _cBufAt[i] : nil, off))
        nvlog("compute setBufferOffset: nothing bound at index %lu", (unsigned long)i);
}
- (void)setStageInRegion:(MTLRegion)r {
    const uint32_t region[6] = { (uint32_t)r.origin.x, (uint32_t)r.origin.y, (uint32_t)r.origin.z,
                                 (uint32_t)r.size.width, (uint32_t)r.size.height, (uint32_t)r.size.depth };
    memcpy(_cb->_c.si_region, region, sizeof region); _cb->_c.si_set = 1;
}
- (void)setStageInRegionWithIndirectBuffer:(id<MTLBuffer>)buf indirectBufferOffset:(NSUInteger)off {
    MTLStageInRegionIndirectArguments a;
    if ([_cb nvmtlReadNow:buf offset:off length:sizeof a into:&a what:@"setStageInRegionWithIndirectBuffer: the region"])
        [self setStageInRegion:MTLRegionMake3D(a.stageInOrigin[0], a.stageInOrigin[1], a.stageInOrigin[2], a.stageInSize[0], a.stageInSize[1], a.stageInSize[2])];
}
- (void)setThreadgroupMemoryLength:(NSUInteger)len atIndex:(NSUInteger)i {
    if (nvmtl_zprobe_on()) nvlog("ZENC tgMemory   idx %-3lu length %lu", (unsigned long)i, (unsigned long)len);
    if (i < 32) {
        NSUInteger was = (_cTgMask & (1u << i)) ? _cTgLen[i] : 0;
        if (len) { _cTgLen[i] = len; _cTgMask |= (1u << i); }
        else { _cTgLen[i] = 0; _cTgMask &= ~(1u << i); }
        if (was != len) { _e78Key = nil; _e78VarSel = nil; }
        return;
    }
    if (!_tgLen) _tgLen = [NSMutableDictionary new];
    NSString *k = [NSString stringWithFormat:@"%lu", (unsigned long)i];
    NSUInteger was = [_tgLen[k] unsignedIntegerValue];
    if (len) _tgLen[k] = @(len);
    else     [_tgLen removeObjectForKey:k];
    if (was != len) { _e78Key = nil; _e78VarSel = nil; }
}
- (void)nvmtlReplay:(NVMTLIndirectCommand *)c {
    if (c->_cps) [self setComputePipelineState:c->_cps];
    for (NSArray *e in c->_kbufs) {
        if (e.count > 3) [self setBuffer:e[0] offset:[e[1] unsignedLongValue] attributeStride:[e[3] unsignedLongValue] atIndex:[e[2] unsignedLongValue]];
        else [self setBuffer:e[0] offset:[e[1] unsignedLongValue] atIndex:[e[2] unsignedLongValue]]; }
    if (c->_hasIb) [self setImageblockWidth:c->_ibW height:c->_ibH];
    for (NSNumber *k in c->_tgLens) [self setThreadgroupMemoryLength:[c->_tgLens[k] unsignedLongValue] atIndex:k.unsignedLongValue];
    if (c->_hasRegion) [self setStageInRegion:c->_region];
    if (c->_barrier && _e78Concurrent)   // a serial encoder has a barrier between any two dispatches: nvmtlE78Barrier
        [self memoryBarrierWithScope:MTLBarrierScopeBuffers];
    if (c->_exactThreads) [self dispatchThreads:c->_grid threadsPerThreadgroup:c->_tg];
    else [self dispatchThreadgroups:c->_grid threadsPerThreadgroup:c->_tg];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)icb withRange:(NSRange)r {
    NVMTLIndirectCommandBuffer *b = (NVMTLIndirectCommandBuffer *)icb;
    if (!b) { nvlog("compute executeCommandsInBuffer: nil"); return; }
    if ([b nvmtlMustWait:r]) { [self nvmtlExecuteLater:b range:r from:nil offset:0]; return; }
    _cb->_c.host_copy_untracked = 1;
    nvmtl_icb_used(_cb, b, r);
    [self nvmtlReplay:b range:r];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)icb indirectBuffer:(id<MTLBuffer>)buf indirectBufferOffset:(NSUInteger)off {
    if (!icb || !buf) { nvlog("compute executeCommandsInBuffer:indirectBuffer: nil"); return; }
    [self nvmtlExecuteLater:(NVMTLIndirectCommandBuffer *)icb range:NSMakeRange(0, 0) from:(NVMTLBuffer *)buf offset:off];
}
- (void)setSamplerState:(id<MTLSamplerState>)ss atIndex:(NSUInteger)i {
    NVMTLSamplerState *ns = (NVMTLSamplerState *)ss;
    if (nvmtl_sass_tables_wanted()) {
        if (ns) { if (!_sassSamplers) _sassSamplers = [NSMutableDictionary new]; _sassSamplers[@(i)] = ns; }
        else if (_sassSamplers) [_sassSamplers removeObjectForKey:@(i)];
    }
    if (i < 16) {
        NSDictionary *was = _cSampDict[i];
        NSDictionary *now = ns ? ns->_pixelState : nil;
        if (now) { _cSampDict[i] = now; _cSampMask |= (uint16_t)(1u << i); }
        else { _cSampDict[i] = nil; _cSampMask &= (uint16_t)~(1u << i); }
        if (was != now && ![was isEqual:now]) { _e78Key = nil; _e78VarSel = nil; }
    } else if ((ns && ns->_pixelState) || _samplers) {
        if (!_samplers) _samplers = [NSMutableDictionary new];
        NSString *key = [NSString stringWithFormat:@"%lu", (unsigned long)i];
        id was = _samplers[key], now = ns ? ns->_pixelState : nil;
        if (ns && ns->_pixelState) _samplers[key] = ns->_pixelState;
        else [_samplers removeObjectForKey:key];
        if (was != now && ![was isEqual:now]) { _e78Key = nil; _e78VarSel = nil; }
    }
    nvmtl_retain_resource(_cb, ns);
    if (nvmtl_vk_bind_sampler(&_cb->_c, NVMTL_SET_VERTEX, (uint32_t)i, ns ? &ns->_s : NULL)) nvlog("compute setSamplerState: bind FAILED");
}
- (void)setSamplerState:(id<MTLSamplerState>)ss lodMinClamp:(float)lo lodMaxClamp:(float)hi atIndex:(NSUInteger)i {
    [self setSamplerState:nvmtl_sampler_with_clamp(ss, lo, hi) atIndex:i];
}
- (void)setBuffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)offs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:b ? b[k] : nil offset:offs ? offs[k] : 0 atIndex:r.location + k];
}
- (void)setTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setTexture:t ? t[k] : nil atIndex:r.location + k];
}
- (void)setSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])ss withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setSamplerState:ss ? ss[k] : nil atIndex:r.location + k];
}
- (void)dispatchThreadgroupsWithIndirectBuffer:(id<MTLBuffer>)buf indirectBufferOffset:(NSUInteger)off
                         threadsPerThreadgroup:(MTLSize)tg {
    NVMTLBuffer *nb = (NVMTLBuffer *)buf;
    if (!nb) { nvlog("dispatchThreadgroupsWithIndirectBuffer: nil"); return; }
    nvmtl_retain_resource(_cb, nb);
    // a pipeline with only compiled machine code has no Vulkan pipeline to run an indirect dispatch on
    if (_ps && _ps->_sassOnly) {
        [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
            userInfo:@{ NSLocalizedDescriptionKey: @"Indirect dispatch is not available for this kernel" }]];
        return;
    }
    NVMTLComputePipelineState *selected = [self nvmtlSamplerPipeline];
    if (!selected) { nvlog("indirect dispatch with no valid compute sampler pipeline"); return; }
    uint32_t l[3] = { (uint32_t)tg.width, (uint32_t)tg.height, (uint32_t)tg.depth };
    if (nvmtl_vk_tg_reject(l, NULL, _ps && _ps->_function ? _ps->_function->_fname.UTF8String : NULL, selected->_p.lin)) return;
    [self nvmtlE78Barrier:YES];
    nvmtl_vk_cmd_dispatch_indirect_tg(&_cb->_c, &selected->_p, &nb->_b, off, l);
    [self nvmtlComputeNoteWrites:&selected->_p];
    [self nvmtlComputeMarkDirtySurfaces];
    if (_cb->_stTwins.count) nvmtl_storage_twins_out(_cb, _ps->_function);
}
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)u {
    if (u & MTLResourceUsageWrite) {
        _cb->_c.host_copy_untracked = 1;
        nvmtl_retain_write(_cb, r);
    }
    nvmtl_retain_resource(_cb, r);
    if ([(id)r isKindOfClass:[NVMTLTexture class]] && nvmtl_ms_depth_unresolved(&_cb->_c, [(NVMTLTexture *)r nvi]))
        (void)nvmtl_vk_cmd_prepare_sampled_image(&_cb->_c, [(NVMTLTexture *)r nvi], 0);
    nvmtl_use_resource_sync(_cb, r, u);
}
- (void)useResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n usage:(MTLResourceUsage)u {
    for (NSUInteger i = 0; i < n; i++) [self useResource:r[i] usage:u];
}
- (void)useHeap:(id<MTLHeap>)h {
    nvmtl_use_heaps(_cb, &h, 1, self);
    _cb->_c.host_copy_untracked = 1;
}
- (void)sampleCountersInBuffer:(id)sb atSampleIndex:(NSUInteger)i withBarrier:(BOOL)b { nvmtl_sample_counter(_cb, sb, i, self, b); }
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope {
    if (nvmtl_g79_on(NVMTL_G79_BAR)) { _g79Bar = YES; nvmtl_g79_count(G79C_BARLAZY); } else nvmtl_vk_cmd_barrier(&_cb->_c); }
- (void)updateFence:(id<MTLFence>)f {}
- (void)waitForFence:(id<MTLFence>)f { nvmtl_vk_cmd_barrier(&_cb->_c); }
- (void)memoryBarrierWithResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n {
    if (nvmtl_g79_on(NVMTL_G79_BAR)) { _g79Bar = YES; nvmtl_g79_count(G79C_BARLAZY); } else nvmtl_vk_cmd_barrier(&_cb->_c); }
- (void)pushDebugGroup:(NSString *)g { nvtrace("GROUP %s", g.UTF8String ?: "?"); }
- (void)popDebugGroup {}
- (void)insertDebugSignpost:(NSString *)sp {}
- (void)endEncoding {
    _over = YES;
    [_cb nvmtlReportRefusedOffset];
    if (_cb->_c.parked_tex_active[0]) nvmtl_vk_parked_textures_keep(&_cb->_c, NVMTL_SET_VERTEX, NULL);
    nvmtl_vk_parked_samplers_keep(&_cb->_c, NVMTL_SET_VERTEX, 0);
    if (nvmtl_g79_on(NVMTL_G79_ENC)) {
        if (_e78NDisp) { _cb->_g79C2C = YES; if (_e78Loose || _g79Bar) _cb->_g79Owed = YES; }
        _e78Loose = NO; _g79Bar = NO;
    } else if (_e78Loose || _g79Bar) { nvmtl_vk_cmd_barrier(&_cb->_c); _e78Loose = NO; _g79Bar = NO; nvmtl_enc78_count(E78C_ENDFULL, 1); }
    nvmtl_finish_heap_writes(_cb);
    nvmtl_g79_census();
    [_cb->_stTwins removeAllObjects];   // the next encoder copies each twin in again
    _cb->_nEnd++; nvmtl_enc78_census();
    // The command buffer holds every resource until the GPU is done; the encoder's own binding tables are dead after
    // this point, as in Apple's encoders. WAS: kept until dealloc, which MPS defers to the completion handler; by then
    // Espresso had recycled the objects they named and .cxx_destruct released freed memory (mediaanalysisd, issue #107).
    for (uint32_t w = 0; w < 2u; w++) {
        uint64_t m = _cSurfMask[w];
        _cSurfMask[w] = 0ull;
        while (m) {
            const uint32_t b = (uint32_t)__builtin_ctzll(m);
            m &= m - 1ull;
            _cSurfTex[(w << 6) | b] = nil;
        }
    }
    uint32_t bm = _cBufMask; _cBufMask = 0; _cBufInlineMask = 0;
    while (bm) { uint32_t i = (uint32_t)__builtin_ctz(bm); bm &= bm - 1u; _cBufAt[i] = nil; }
    uint16_t sm = _cSampMask; _cSampMask = 0;
    while (sm) { uint32_t i = (uint32_t)__builtin_ctz(sm); sm &= (uint16_t)(sm - 1u); _cSampDict[i] = nil; }
    _cTgMask = 0;
    _unwritten = nil; _bufAt = nil; _samplers = nil; _tgLen = nil; _e78Key = nil;
}
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSString *)label { return _label; }
- (id<MTLDevice>)device { id<MTLDevice> d = _cb ? [_cb device] : nil; return d ? d : (id<MTLDevice>)gNVMTLMainDevice; }
@end

static NSUInteger nvmtl_texture_slice_count(NVMTLTexture *t) {
    MTLTextureType type = t.textureType;
    return type == MTLTextureTypeCube ? 6 : type == MTLTextureTypeCubeArray ? t.arrayLength * 6 : t.arrayLength;
}
static NSUInteger nvmtl_matching_mip(NVMTLTexture *t, NVMTLTexture *base) {
    for (NSUInteger m = 0; m < t.mipmapLevelCount; m++)
        if (MAX((NSUInteger)1, t.width >> m) == base.width && MAX((NSUInteger)1, t.height >> m) == base.height &&
            MAX((NSUInteger)1, t.depth >> m) == base.depth) return m;
    return NSNotFound;
}
static NVMTLTexture *nvmtl_y422_texture(id tex) {
    if (![tex isKindOfClass:[NVMTLTexture class]]) return nil;
    NVMTLTexture *t = tex;
    t = t->_parent ?: t;
    return t->_y422 ? t : nil;
}
@implementation NVMTLBlitCommandEncoder
- (void)nvmtlY422Error:(NSString *)message {
    [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain
        code:MTLCommandBufferErrorInternal userInfo:@{NSLocalizedDescriptionKey:message}]];
}
- (void)nvmtlY422Copy:(NVMTLTexture *)s from:(MTLOrigin)so to:(NVMTLTexture *)d at:(MTLOrigin)to
                 size:(MTLSize)size buffer:(NVMTLBuffer *)b offset:(NSUInteger)off row:(NSUInteger)row {
    _didRealOp = YES;
    if ((!s && !d) || !size.width || !size.height || size.depth != 1 ||
        (s && ![s nvmtlY422Region:(MTLRegion){so,size} level:0 slice:0 what:"blit source"]) ||
        (d && ![d nvmtlY422Region:(MTLRegion){to,size} level:0 slice:0 what:"blit destination"]) ||
        (s && d && s->_y422 != d->_y422) ||
        (s == d && so.x < to.x + size.width && to.x < so.x + size.width &&
                   so.y < to.y + size.height && to.y < so.y + size.height)) {
        [self nvmtlY422Error:@"Invalid packed 4:2:2 region or format"]; return;
    }
    const size_t span = size.width * 2;
    if ((!s || !d) && (![b isKindOfClass:[NVMTLBuffer class]] || !b->_b.buf ||
        row < span || off > b.length || span > b.length - off || size.height - 1 > (b.length - off - span) / row)) {
        [self nvmtlY422Error:@"Invalid packed 4:2:2 buffer or pitch"]; return;
    }
    if (s && s->_y422Surf) nvmtl_surface_copy_used(_cb, s);
    if (d && d->_y422Surf) nvmtl_surface_copy_used(_cb, d);
    if (!nvmtl_surface_jobs() && ((s && s->_y422Surf && ![s nvmtlY422SurfaceIn]) || (d && d->_y422Surf && ![d nvmtlY422SurfaceIn]))) {
        [self nvmtlY422Error:@"Cannot read packed 4:2:2 surface"]; return;
    }
    nvmtl_retain_resource(_cb, s); nvmtl_retain_resource(_cb, d); nvmtl_retain_resource(_cb, b);
    nvmtl_retain_write(_cb, d ? (id)d : b);
    size_t sr = s ? nvmtl_y422_row_bytes(s->_i.w) : row, dr = d ? nvmtl_y422_row_bytes(d->_i.w) : row;
    size_t src = s ? so.y * sr + so.x * 2 : off, dst = d ? to.y * dr + to.x * 2 : off;
    if (nvmtl_vk_cmd_copy_rows(&_cb->_c, s ? &s->_y422Raw : &b->_b, src, sr,
                               d ? &d->_y422Raw : &b->_b, dst, dr, span, size.height)) {
        [self nvmtlY422Error:@"Packed 4:2:2 copy failed"]; return;
    }
    if (!d) return;
    // Decode complete rows so a partial update also refreshes adjacent chroma.
    uint32_t w = d->_i.w, rows = MIN(size.height, 128u);
    NVMTLBuffer *tmp = [NVMTLBuffer new];
    if (nvmtl_vk_buffer_create((size_t)w * rows * 4, 1, &tmp->_b)) {
        [self nvmtlY422Error:@"Cannot allocate 4:2:2 decode buffer"]; return;
    }
    nvmtl_retain_resource(_cb, tmp);
    for (uint32_t y = 0; y < size.height; y += rows) {
        uint32_t n = MIN(rows, size.height - y);
        if (nvmtl_vk_cmd_y422_convert(&_cb->_c, &d->_y422Raw, (to.y + y) * dr, dr, &tmp->_b, w, n, d->_y422) ||
            nvmtl_vk_cmd_copy_buffer_to_image_layer(&_cb->_c, &tmp->_b, 0, w * 4, [d nvi], 0, to.y + y, w, n, 0)) {
            [self nvmtlY422Error:@"Packed 4:2:2 decode failed"]; return;
        }
    }
    d->_rtFresh = NO;
    if (d->_y422Surf) {
        if (!_cb->_y422Outputs) _cb->_y422Outputs = [NSMutableSet new];
        [_cb->_y422Outputs addObject:d];
    }
}
- (unsigned long long)globalTraceObjectID { return nvmtl_global_trace_id(self); }
- (void)copyFromBuffer:(id<MTLBuffer>)src sourceOffset:(NSUInteger)so toBuffer:(id<MTLBuffer>)dst
     destinationOffset:(NSUInteger)dof size:(NSUInteger)size {
    _didRealOp = YES;
    NVMTLBuffer *s = (NVMTLBuffer *)src, *d = (NVMTLBuffer *)dst;
    if (!s || !d) { nvlog("blit copyFromBuffer: nil"); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:s];
    [_cb->_resources addObject:d];
    nvmtl_retain_write(_cb, d);
    if (nvmtl_vk_cmd_copy_buffer(&_cb->_c, &s->_b, so, &d->_b, dof, size)) nvlog("blit copyFromBuffer: FAILED");
}
- (void)fillBuffer:(id<MTLBuffer>)buf range:(NSRange)range value:(uint8_t)value {
    _didRealOp = YES;
    NVMTLBuffer *b = (NVMTLBuffer *)buf;
    if (!b) { nvlog("blit fillBuffer: nil buffer"); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:b];
    nvmtl_retain_write(_cb, b);
    if (nvmtl_vk_cmd_fill_buffer(&_cb->_c, &b->_b, range.location, range.length, value))
        nvlog("blit fillBuffer: FAILED");
}
- (void)copyFromTexture:(id<MTLTexture>)src sourceSlice:(NSUInteger)ss sourceLevel:(NSUInteger)sl
           sourceOrigin:(MTLOrigin)so sourceSize:(MTLSize)size toTexture:(id<MTLTexture>)dst
       destinationSlice:(NSUInteger)ds destinationLevel:(NSUInteger)dl destinationOrigin:(MTLOrigin)dof {
    _didRealOp = YES;
    NVMTLTexture *ys = nvmtl_y422_texture(src), *yd = nvmtl_y422_texture(dst);
    if (ys || yd) {
        if (!ys || !yd || ss || ds || sl || dl) [self nvmtlY422Error:@"Invalid packed 4:2:2 texture copy"];
        else [self nvmtlY422Copy:ys from:so to:yd at:dof size:size buffer:nil offset:0 row:0];
        return;
    }
    NVMTLTexture *s = (NVMTLTexture *)src, *d = (NVMTLTexture *)dst;
    if (d && dl + d->_baseLevel > 0) nvmtl_mips_written(_cb, d);
    if (!s || !d) { nvlog("blit copyFromTexture: nil"); return; }
    (d->_parent ?: d)->_rtFresh = NO;
    if (sl >= s.mipmapLevelCount || dl >= d.mipmapLevelCount || ss >= nvmtl_texture_slice_count(s) || ds >= nvmtl_texture_slice_count(d)) {
        nvlog("blit copyFromTexture: subresource outside view"); return;
    }
    nvmtl_rt_copy(d, dl, ds, size, dof);
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:s];
    [_cb->_resources addObject:d];
    nvmtl_retain_write(_cb, d);
    { int was = nvtrace_scope([d nvi]->w, [d nvi]->h);
      if (g_ws_trace >= 0) nvmtl_ws_trace("B s%u tex %ux%u surf %u (%lu,%lu %lux%lu) -> tex %ux%u surf %u (%lu,%lu)", nvmtl_ws_trace_stack(), [s nvi]->w, [s nvi]->h, nvmtl_surf_id(s), (unsigned long)so.x,
          (unsigned long)so.y, (unsigned long)size.width, (unsigned long)size.height, [d nvi]->w, [d nvi]->h, nvmtl_surf_id(d), (unsigned long)dof.x, (unsigned long)dof.y);
      nvtrace("BLIT tex %ux%u surf %u (%lu,%lu %lux%lu) -> tex %ux%u surf %u (%lu,%lu)", [s nvi]->w, [s nvi]->h, nvmtl_surf_id(s), (unsigned long)so.x,
          (unsigned long)so.y, (unsigned long)size.width, (unsigned long)size.height, [d nvi]->w, [d nvi]->h, nvmtl_surf_id(d), (unsigned long)dof.x, (unsigned long)dof.y);
      g_trace_mute = was; }
    nvmtl_surface_in_for_cb(_cb, s);
    const BOOL overwrite = [s nvi] != [d nvi] && (!s->_surf || !d->_surf || IOSurfaceGetID(s->_surf) != IOSurfaceGetID(d->_surf))
        && nvmtl_surface_full_overwrite(d, (MTLRegion){dof, size}, dl, ds);
    if (!overwrite) nvmtl_surface_in_for_cb(_cb, d);
    nvmtl_surf_dirty_region(_cb, d, (uint32_t)dl + d->_baseLevel, (uint32_t)ds + d->_baseSlice, dof, size);
    if (nvmtl_vk_cmd_copy_image_sub3(&_cb->_c, [s nvi], (uint32_t)sl + s->_baseLevel, (uint32_t)ss + s->_baseSlice, (uint32_t)so.x, (uint32_t)so.y, (uint32_t)so.z,
                                [d nvi], (uint32_t)dl + d->_baseLevel, (uint32_t)ds + d->_baseSlice, (uint32_t)dof.x, (uint32_t)dof.y, (uint32_t)dof.z,
                                (uint32_t)size.width, (uint32_t)size.height, (uint32_t)(size.depth ? size.depth : 1)))
        nvlog("blit copyFromTexture: FAILED");
    else if (overwrite) nvmtl_surface_overwrite_recorded(_cb, d);
}
- (void)sampleCountersInBuffer:(id)sb atSampleIndex:(NSUInteger)i withBarrier:(BOOL)b { _didRealOp = YES; nvmtl_sample_counter(_cb, sb, i, self, b); }
- (void)resolveCounters:(id)sb inRange:(NSRange)r destinationBuffer:(id<MTLBuffer>)dst destinationOffset:(NSUInteger)off {
    _didRealOp = YES;
    NVMTLBuffer *b = (NVMTLBuffer *)dst;
    if (![b isKindOfClass:[NVMTLBuffer class]] || !r.length || off > b.length || r.length > (b.length - off) / 8) {
        nvmtl_counter_recording_failed(_cb); return;
    }
    // The producer fence publishes converted ticks before this copy, even for a private destination.
    if (_cb->_c.counter_recording) {
        [_cb nvmtlSealPartWithSignal:nil value:0 restart:YES];
        if (_cb->_recordingUnavailable) return;
    }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:b];
    nvmtl_retain_write(_cb, b);
    NVMTLCounterSampleBuffer *s = [sb isKindOfClass:[NVMTLCounterSampleBuffer class]] ? sb : nil;
    if (!s || r.location > s->_count || r.length > s->_count - r.location) {
        nvlog("resolveCounters: %s, range %lu+%lu of %lu samples - not resolved", s ? "range outside the buffer" : "not a sample buffer this device made",
              (unsigned long)r.location, (unsigned long)r.length, s ? (unsigned long)s->_count : 0ul);
        nvmtl_counter_recording_failed(_cb); return;
    }
    [_cb->_resources addObject:s];
    if (nvmtl_vk_cmd_ts_resolve(&_cb->_c, s->_pool, (uint32_t)r.location, (uint32_t)r.length, &b->_b, off))
        nvmtl_counter_recording_failed(_cb);
}
- (void)generateMipmapsForTexture:(id<MTLTexture>)tex {
    _didRealOp = YES;
    if (nvmtl_y422_texture(tex)) { [self nvmtlY422Error:@"Packed 4:2:2 textures have no mipmaps"]; return; }
    NVMTLTexture *t = (NVMTLTexture *)tex;
    if (!t) { nvlog("generateMipmapsForTexture: nil"); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:t];
    nvmtl_retain_write(_cb, t);
    { int was = nvtrace_scope([t nvi]->w, [t nvi]->h); nvtrace("MIPS tex %ux%u surf %u", [t nvi]->w, [t nvi]->h, nvmtl_surf_id(t)); g_trace_mute = was; }
    nvmtl_mips_written(_cb, t);
    nvmtl_surface_in_for_cb(_cb, t); nvmtl_surf_dirty_full(_cb, t);
    if (nvmtl_vk_cmd_image_gen_mipmaps_range(&_cb->_c, [t nvi], t->_baseLevel, (uint32_t)t.mipmapLevelCount,
                                             t->_baseSlice, t->_parent ? t->_viewSlices : [t nvi]->layers)) nvlog("generateMipmapsForTexture: FAILED");
}
- (void)copyFromTexture:(id<MTLTexture>)src sourceSlice:(NSUInteger)ss sourceLevel:(NSUInteger)sl toTexture:(id<MTLTexture>)dst
       destinationSlice:(NSUInteger)ds destinationLevel:(NSUInteger)dl sliceCount:(NSUInteger)nslices levelCount:(NSUInteger)nlevels {
    if (!nslices || !nlevels) return;
    if ((nvmtl_y422_texture(src) || nvmtl_y422_texture(dst)) &&
        (!src || !dst || ss || ds || sl || dl || nslices != 1 || nlevels != 1)) {
        [self nvmtlY422Error:@"Invalid packed 4:2:2 subresource range"]; return;
    }
    NVMTLTexture *s = (NVMTLTexture *)src, *d = (NVMTLTexture *)dst;
    if (!s || !d) { nvlog("blit copyFromTexture:sliceCount: nil"); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:s]; [_cb->_resources addObject:d];
    for (NSUInteger k = 0; k < nslices; k++)
        for (NSUInteger l = 0; l < nlevels; l++) {
            if (sl + l >= s.mipmapLevelCount || dl + l >= d.mipmapLevelCount) { nvlog("blit sliceCount: mip outside view"); return; }
            NSUInteger w = MAX((NSUInteger)1, s.width >> (sl + l)), h = MAX((NSUInteger)1, s.height >> (sl + l));
            NSUInteger dp = s.textureType == MTLTextureType3D ? MAX((NSUInteger)1, s.depth >> (sl + l)) : 1;
            [self copyFromTexture:s sourceSlice:ss + k sourceLevel:sl + l sourceOrigin:MTLOriginMake(0,0,0)
                      sourceSize:MTLSizeMake(w,h,dp) toTexture:d destinationSlice:ds + k destinationLevel:dl + l destinationOrigin:MTLOriginMake(0,0,0)];
        }
}
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)t {}
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)t slice:(NSUInteger)s level:(NSUInteger)l {}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)t {}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)t slice:(NSUInteger)s level:(NSUInteger)l {}
- (void)resetCommandsInBuffer:(id<MTLIndirectCommandBuffer>)icb withRange:(NSRange)r {
    if (![(id)icb isKindOfClass:[NVMTLIndirectCommandBuffer class]]) {
        nvlog("blit resetCommandsInBuffer: a %s is not our indirect command buffer — ignored", object_getClassName(icb)); return; }
    NVMTLIndirectCommandBuffer *b = (NVMTLIndirectCommandBuffer *)icb;
    const NSUInteger n = b->_cmds.count;
    if (r.location >= n || !r.length) return;
    if (r.length > n - r.location) r.length = n - r.location;
    _didRealOp = YES;
    NVMTLBuffer *m = [b nvmtlWrittenBy:_cb];
    if (!m) return;
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (nvmtl_vk_cmd_fill_buffer(&_cb->_c, &m->_b, r.location * sizeof(nvmtl_icb_record), r.length * sizeof(nvmtl_icb_record), 0))
        nvmtl_icb_error(_cb, @"the GPU reset of an indirect command buffer could not be recorded");
    nvmtl_vk_cmd_barrier(&_cb->_c);
}
- (void)copyIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)src sourceRange:(NSRange)r destination:(id<MTLIndirectCommandBuffer>)dst destinationIndex:(NSUInteger)di {
    if (![(id)src isKindOfClass:[NVMTLIndirectCommandBuffer class]] || ![(id)dst isKindOfClass:[NVMTLIndirectCommandBuffer class]]) {
        nvlog("blit copyIndirectCommandBuffer: not our indirect command buffers — ignored"); return; }
    NVMTLIndirectCommandBuffer *s = (NVMTLIndirectCommandBuffer *)src, *d = (NVMTLIndirectCommandBuffer *)dst;
    if (!r.length) return;
    if (r.location + r.length > s->_cmds.count || di + r.length > d->_cmds.count) {
        nvlog("blit copyIndirectCommandBuffer: range [%lu,+%lu) -> %lu is outside the buffers (%lu / %lu slots) — ignored", (unsigned long)r.location,
              (unsigned long)r.length, (unsigned long)di, (unsigned long)s->_cmds.count, (unsigned long)d->_cmds.count); return; }
    _didRealOp = YES;
    NVMTLBuffer *from = [s nvmtlMemory], *to = [d nvmtlWrittenBy:_cb];
    if (!from || !to) { nvmtl_icb_error(_cb, @"no memory for the copy of an indirect command buffer"); return; }
    nvmtl_icb_share_held(s, d);
    nvmtl_retain_resource(_cb, from);
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (nvmtl_vk_cmd_copy_buffer(&_cb->_c, &from->_b, r.location * sizeof(nvmtl_icb_record), &to->_b, di * sizeof(nvmtl_icb_record), r.length * sizeof(nvmtl_icb_record)))
        nvmtl_icb_error(_cb, @"the GPU copy of an indirect command buffer could not be recorded");
    nvmtl_vk_cmd_barrier(&_cb->_c);
}
- (void)optimizeIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)icb withRange:(NSRange)r {}
// MTLBlitCommandEncoder.h: a mip of one texture matches level 0 of the other; all levels and slices both have are copied.
// The header counts slices with arrayLength, which is 1 for a cube; the faces are counted here, so that no face is left out.
- (void)copyFromTexture:(id<MTLTexture>)src toTexture:(id<MTLTexture>)dst {
    if ((nvmtl_y422_texture(src) || nvmtl_y422_texture(dst)) &&
        (!src || !dst || src.width != dst.width || src.height != dst.height || src.pixelFormat != dst.pixelFormat)) {
        [self nvmtlY422Error:@"Incompatible packed 4:2:2 textures"]; return;
    }
    NVMTLTexture *s = (NVMTLTexture *)src, *d = (NVMTLTexture *)dst;
    if (!s || !d) { nvlog("blit copyFromTexture:toTexture: nil"); return; }
    NSUInteger sl = nvmtl_matching_mip(s, d), dl = 0;
    if (sl == NSNotFound) { sl = 0; dl = nvmtl_matching_mip(d, s); }
    if (dl == NSNotFound) { nvlog("blit copyFromTexture:toTexture: no mip of one texture has the size of the other - nothing copied"); return; }
    [self copyFromTexture:s sourceSlice:0 sourceLevel:sl toTexture:d destinationSlice:0 destinationLevel:dl
               sliceCount:MIN(nvmtl_texture_slice_count(s), nvmtl_texture_slice_count(d))
               levelCount:MIN(s.mipmapLevelCount - sl, d.mipmapLevelCount - dl)];
}
- (void)copyFromBuffer:(id<MTLBuffer>)src sourceOffset:(NSUInteger)so sourceBytesPerRow:(NSUInteger)row
   sourceBytesPerImage:(NSUInteger)img sourceSize:(MTLSize)size toTexture:(id<MTLTexture>)dst
      destinationSlice:(NSUInteger)ds destinationLevel:(NSUInteger)dl destinationOrigin:(MTLOrigin)dof {
    _didRealOp = YES;
    NVMTLTexture *packed = nvmtl_y422_texture(dst);
    if (packed) {
        if (ds || dl) [self nvmtlY422Error:@"Invalid packed 4:2:2 subresource"];
        else [self nvmtlY422Copy:nil from:MTLOriginMake(0,0,0) to:packed at:dof
                         size:size buffer:(NVMTLBuffer *)src offset:so row:row];
        return;
    }
    NVMTLBuffer *b = (NVMTLBuffer *)src; NVMTLTexture *t = (NVMTLTexture *)dst;
    if (!b || !t) { nvlog("blit copyFromBuffer:toTexture: nil"); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:b];
    [_cb->_resources addObject:t];
    nvmtl_retain_write(_cb, t);
    const nvk_image *in = [t nvinfo];
    const BOOL fills = !dl && in->mtl_type != 7 && !t->_parent && !nvmtl_first_use_resets(t) && t.mipmapLevelCount > 1 && nvmtl_mips_filled_after(_cb, t) && !nvmtl_usage_shader_writes(t->_usage)
                       && !dof.x && !dof.y && size.width == in->w && size.height == in->h && in->bw <= 1;   // the smaller levels are filled later
    nvmtl_rt_copy(t, dl, ds, size, dof);
    { nvk_image *ti = [t nvi]; uint32_t tl = (uint32_t)nvmtl_texture_slice_count(t), tm = (uint32_t)t.mipmapLevelCount; BOOL vol = ti->mtl_type == 7;
      if (ds >= tl || dl >= tm || ((dof.x | dof.y | size.width | size.height | row) >> 32) || (vol ? (dof.z + size.depth > MAX((NSUInteger)1, t.depth >> dl)) : (size.depth != 1 || dof.z))) {
          nvlog("blit copyFromBuffer:toTexture: slice %lu/%u level %lu/%u depth %lu@z%lu — outside this texture", (unsigned long)ds, tl, (unsigned long)dl, tm, (unsigned long)size.depth, (unsigned long)dof.z); return; } }
    { int was = nvtrace_scope([t nvi]->w, [t nvi]->h);
      if (nvmtl_trace_on() && [t nvi]->bw <= 1) { unsigned nz = 0, nn = 0; size_t valid = (size_t)size.width * [t nvi]->bpp; if (row && valid > row) valid = row;
        if (b->_b.map && size.height && so + (size_t)(size.height - 1) * row + valid <= b->_b.size)
            nvmtl_nonzero((const char *)b->_b.map + so, row, valid, (uint32_t)size.height, &nz, &nn);
        nvtrace("BLIT buf len %lu off %lu row %lu (%lux%lu) -> tex %ux%u surf %u (%lu,%lu) | nonzero %u/%u sampled bytes", (unsigned long)b->_b.size, (unsigned long)so,
            (unsigned long)row, (unsigned long)size.width, (unsigned long)size.height, [t nvi]->w, [t nvi]->h, nvmtl_surf_id(t), (unsigned long)dof.x, (unsigned long)dof.y, nz, nn); }
      g_trace_mute = was; }
    const BOOL overwrite = nvmtl_surface_full_overwrite(t, (MTLRegion){dof, size}, dl, ds);
    if (!overwrite) nvmtl_surface_in_for_cb(_cb, t);
    nvmtl_surf_dirty_region(_cb, t, (uint32_t)dl + t->_baseLevel, (uint32_t)ds + t->_baseSlice, dof, size);
    { BOOL vol = [t nvi]->mtl_type == 7; NSUInteger nz = vol ? (size.depth ? size.depth : 1) : 1; NSUInteger per = img ? img : row * size.height; int rc = 0;
      for (NSUInteger zi = 0; zi < nz && !rc; zi++)
          rc = nvmtl_vk_cmd_copy_buffer_to_image_level_layer(&_cb->_c, &b->_b, so + zi * per, (uint32_t)row, [t nvi],
                                      (uint32_t)dof.x, (uint32_t)dof.y, (uint32_t)size.width, (uint32_t)size.height, (uint32_t)dl + t->_baseLevel, (uint32_t)(vol ? dof.z + zi : ds + t->_baseSlice));
      if (rc) nvlog("blit copyFromBuffer:toTexture: FAILED (level %lu slice %lu)", (unsigned long)dl, (unsigned long)ds);
      else if (overwrite) nvmtl_surface_overwrite_recorded(_cb, t);
      { NVMTLTexture *r = t->_parent ?: t;
        r->_rtFresh = NO;
        if (dl + t->_baseLevel > 0) nvmtl_mips_written(_cb, r);
        else if (!rc && fills && nvmtl_mips_at_once(t)) { if (nvmtl_vk_cmd_image_gen_mipmaps(&_cb->_c, [t nvi])) nvlog("blit copyFromBuffer:toTexture: mip generation FAILED"); }
        else if (!rc && fills) { if (!_cb->_mipFills) _cb->_mipFills = [NSMutableSet new]; [_cb->_mipFills addObject:t]; } } }
}
/// The part of a depth-stencil texture that a copy with options takes, and its bytes per texel in the buffer: 16 bit depth keeps its two.
static void nvmtl_copy_part(id<MTLTexture> t, MTLBlitOption opt) {
    const BOOL depth = (opt & MTLBlitOptionDepthFromDepthStencil) != 0, stencil = !depth && (opt & MTLBlitOptionStencilFromDepthStencil);
    nvmtl_vk_copy_aspect_override(depth ? 2u : stencil ? 4u : 0u, depth ? (t.pixelFormat == MTLPixelFormatDepth16Unorm ? 2u : 4u) : stencil ? 1u : 0u);
}
- (void)copyFromBuffer:(id<MTLBuffer>)src sourceOffset:(NSUInteger)so sourceBytesPerRow:(NSUInteger)row
   sourceBytesPerImage:(NSUInteger)img sourceSize:(MTLSize)size toTexture:(id<MTLTexture>)dst
      destinationSlice:(NSUInteger)ds destinationLevel:(NSUInteger)dl destinationOrigin:(MTLOrigin)dof
               options:(MTLBlitOption)opt {
    if (opt && nvmtl_y422_texture(dst)) { [self nvmtlY422Error:@"Invalid packed 4:2:2 blit options"]; return; }
    if (opt & ~(MTLBlitOptionDepthFromDepthStencil | MTLBlitOptionStencilFromDepthStencil))
        nvlog("blit copyFromBuffer:toTexture:options:%lu — only the depth/stencil options are implemented", (unsigned long)opt);
    nvmtl_copy_part(dst, opt);
    [self copyFromBuffer:src sourceOffset:so sourceBytesPerRow:row sourceBytesPerImage:img sourceSize:size
               toTexture:dst destinationSlice:ds destinationLevel:dl destinationOrigin:dof];
    nvmtl_vk_copy_aspect_override(0, 0);
}
- (void)copyFromTexture:(id<MTLTexture>)src sourceSlice:(NSUInteger)ss sourceLevel:(NSUInteger)sl
           sourceOrigin:(MTLOrigin)so sourceSize:(MTLSize)size toBuffer:(id<MTLBuffer>)dst
      destinationOffset:(NSUInteger)dof destinationBytesPerRow:(NSUInteger)row
destinationBytesPerImage:(NSUInteger)img {
    _didRealOp = YES;
    NVMTLTexture *packed = nvmtl_y422_texture(src);
    if (packed) {
        if (ss || sl) [self nvmtlY422Error:@"Invalid packed 4:2:2 subresource"];
        else [self nvmtlY422Copy:packed from:so to:nil at:MTLOriginMake(0,0,0)
                         size:size buffer:(NVMTLBuffer *)dst offset:dof row:row];
        return;
    }
    NVMTLTexture *t = (NVMTLTexture *)src; NVMTLBuffer *b = (NVMTLBuffer *)dst;
    if (!t || !b) { nvlog("blit copyFromTexture:toBuffer: nil"); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:t];
    [_cb->_resources addObject:b];
    nvmtl_retain_write(_cb, b);
    { nvk_image *ti = [t nvi]; uint32_t tl = (uint32_t)nvmtl_texture_slice_count(t), tm = (uint32_t)t.mipmapLevelCount; BOOL vol = ti->mtl_type == 7;
      if (ss >= tl || sl >= tm || ((so.x | so.y | size.width | size.height | row) >> 32) || (vol ? (so.z + size.depth > MAX((NSUInteger)1, t.depth >> sl)) : (size.depth != 1 || so.z))) {
          nvlog("blit copyFromTexture:toBuffer: slice %lu/%u level %lu/%u depth %lu@z%lu — outside this texture", (unsigned long)ss, tl, (unsigned long)sl, tm, (unsigned long)size.depth, (unsigned long)so.z); return; } }
    nvmtl_surface_in_for_cb(_cb, t);
    nvmtl_census("copy texture->buffer", [t nvi]->w, [t nvi]->h, t->_surf != NULL);
    { int was = nvtrace_scope([t nvi]->w, [t nvi]->h);
      nvtrace("BLIT tex %ux%u surf %u (%lu,%lu %lux%lu) -> buf len %lu off %lu row %lu", [t nvi]->w, [t nvi]->h, nvmtl_surf_id(t), (unsigned long)so.x, (unsigned long)so.y,
          (unsigned long)size.width, (unsigned long)size.height, (unsigned long)b->_b.size, (unsigned long)dof, (unsigned long)row);
      g_trace_mute = was; }
    { BOOL vol = [t nvi]->mtl_type == 7; NSUInteger nz = vol ? (size.depth ? size.depth : 1) : 1; NSUInteger per = img ? img : row * size.height; int rc = 0;
      for (NSUInteger zi = 0; zi < nz && !rc; zi++)
          rc = nvmtl_vk_cmd_copy_image_to_buffer_level_layer(&_cb->_c, [t nvi], (uint32_t)so.x, (uint32_t)so.y,
                                      (uint32_t)size.width, (uint32_t)size.height, &b->_b, dof + zi * per, (uint32_t)row, (uint32_t)sl + t->_baseLevel, (uint32_t)(vol ? so.z + zi : ss + t->_baseSlice));
      if (rc) nvlog("blit copyFromTexture:toBuffer: FAILED (level %lu slice %lu)", (unsigned long)sl, (unsigned long)ss); }
}
- (void)copyFromTexture:(id<MTLTexture>)src sourceSlice:(NSUInteger)ss sourceLevel:(NSUInteger)sl
           sourceOrigin:(MTLOrigin)so sourceSize:(MTLSize)size toBuffer:(id<MTLBuffer>)dst
      destinationOffset:(NSUInteger)dof destinationBytesPerRow:(NSUInteger)row
destinationBytesPerImage:(NSUInteger)img options:(MTLBlitOption)opt {
    if (opt && nvmtl_y422_texture(src)) { [self nvmtlY422Error:@"Invalid packed 4:2:2 blit options"]; return; }
    if (opt & ~(MTLBlitOptionDepthFromDepthStencil | MTLBlitOptionStencilFromDepthStencil))
        nvlog("blit copyFromTexture:toBuffer:options:%lu — only the depth/stencil options are implemented", (unsigned long)opt);
    nvmtl_copy_part(src, opt);
    [self copyFromTexture:src sourceSlice:ss sourceLevel:sl sourceOrigin:so sourceSize:size toBuffer:dst
        destinationOffset:dof destinationBytesPerRow:row destinationBytesPerImage:img];
    nvmtl_vk_copy_aspect_override(0, 0);
}
- (void)updateFence:(id<MTLFence>)f {}
- (void)waitForFence:(id<MTLFence>)f { _didRealOp = YES; nvmtl_vk_cmd_barrier(&_cb->_c); }
- (void)pushDebugGroup:(NSString *)g { nvtrace("GROUP %s", g.UTF8String ?: "?"); }
- (void)popDebugGroup {}
- (void)insertDebugSignpost:(NSString *)s {}
- (void)synchronizeResource:(id<MTLResource>)r {
    if (!r) return;
    if ([(id)r isKindOfClass:[NVMTLBuffer class]]) {
        NVMTLBuffer *b = (NVMTLBuffer *)r;
        // On coherent Intel UMA without sysmem spill, directly-mapped HOST_COHERENT buffers
        // require no shadow copy or extra GPU barrier once prior queue work finishes its fence.
        if (!nvmtl_vk_has_sysmem_spill() && nvmtl_vk_vendor() == 0x8086 &&
            !b->_shadow.map && !b->_hostPtr && b->_b.map != NULL) {
            _didNoopSync = YES;
            return;
        }
        _didRealOp = YES;
        if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
        [_cb->_resources addObject:r];
        if (b->_shadow.map) {
            __atomic_store_n(&b->_zshadow, 0, __ATOMIC_RELEASE);
            if (nvmtl_vk_cmd_copy_buffer(&_cb->_c, &b->_b, 0, &b->_shadow, 0, b->_b.size))
                [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                    userInfo:@{NSLocalizedDescriptionKey:@"Cannot encode managed buffer synchronization"}]];
        } else {
            nvmtl_vk_cmd_barrier(&_cb->_c);
        }
        return;
    }
    _didRealOp = YES;
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:r];
    if ([(id)r isKindOfClass:[NVMTLTexture class]]) {
        NVMTLTexture *t = (NVMTLTexture *)r;
        NVMTLTexture *root = t->_parent ?: t;
        nvmtl_vk_image_upload_barrier(&root->_i);
        NVMTLBuffer *bb = t->_backBuf ? t->_backBuf : (t->_parent ? t->_parent->_backBuf : nil);
        if (bb && bb->_shadow.map) {
            [_cb->_resources addObject:bb];
            __atomic_store_n(&bb->_zshadow, 0, __ATOMIC_RELEASE);
            if (nvmtl_vk_cmd_copy_buffer(&_cb->_c, &bb->_b, 0, &bb->_shadow, 0, bb->_b.size))
                [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
                    userInfo:@{NSLocalizedDescriptionKey:@"Cannot encode managed buffer-texture synchronization"}]];
        } else {
            nvmtl_vk_cmd_barrier(&_cb->_c);
        }
    }
}
- (void)synchronizeTexture:(id<MTLTexture>)t slice:(NSUInteger)s level:(NSUInteger)l { [self synchronizeResource:t]; }
- (void)useResidencySet:(id<MTLResidencySet>)r {}
- (void)useResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n {}
// The encoder lets go of its command buffer when encoding ends, as Metal's own encoders do. An app's autorelease pool
// can keep an ended encoder alive for a long time (a benchmark loop that never drains), and a strong reference here kept
// every such command buffer, and every buffer it used, alive with it: VRAM filled until allocations were refused.
- (void)endEncoding {
    if (_cb) {
        if (_didNoopSync && !_didRealOp && _cb->_parts.count == 0 && _cb->_nEnc > _cb->_nEncSealed) {
            _cb->_nEnc--;
            if (_cb->_nEnc == 0) _cb->_xeKinds &= ~1u;
        } else {
            _cb->_nEnd++;
        }
        _cb = nil;
    }
}
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSString *)label { return _label; }
- (id<MTLDevice>)device { id<MTLDevice> d = _cb ? [_cb device] : nil; return d ? d : (id<MTLDevice>)gNVMTLMainDevice; }
@end

#pragma mark - command buffer / queue
// Is the caller Core Graphics? A bitmap context on an IOSurface is drawn by CA::OGL::MetalContext in QuartzCore, and that is
// what calls waitUntilScheduled for CGContextFlush. By address, whatever the order the libraries were loaded in; 0.15 us.
extern const void *dyld_image_header_containing_address(const void *addr);
extern const char *dyld_image_path_containing_address(const void *addr);
static BOOL nvmtl_called_by_cg(const void *ra) {
    static _Atomic(const void *) known[2], other;   // the last images seen; the two never leave the shared cache
    const void *image = dyld_image_header_containing_address(ra);
    if (!image || image == atomic_load(&other)) return NO;
    if (image == atomic_load(&known[0]) || image == atomic_load(&known[1])) return YES;
    const char *path = dyld_image_path_containing_address(ra);
    if (path && !strcmp(path, "/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics")) atomic_store(&known[0], image);
    else if (path && !strcmp(path, "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore")) atomic_store(&known[1], image);
    else { atomic_store(&other, image); return NO; }
    return YES;
}
#import "NVMTLEventSync.m"
#import "NVMTLIndirectRun.m"
@implementation NVMTLCommandBuffer
// Never a lock on the command buffer itself: apps may hold @synchronized(commandBuffer) around -waitUntilCompleted
// (Unity 6 does), and this runs on the execution queue that completes it. Vampire Survivors hung on its first frame
// (1.14.2-1.14.4, sample from a user: the execution queue in objc_sync_enter here, Unity's thread in waitUntilCompleted).
- (void)nvmtlReleaseCapacity {
    if (__atomic_exchange_n(&_capacityHeld, NO, __ATOMIC_ACQ_REL)) dispatch_semaphore_signal(_queue->_capacity);
}
- (void)nvmtlRecordEncodingError:(NSError *)error { if (!_cbError) _cbError = error; }
// Values that the GPU should read when it gets there, but that this driver needs while encoding: they are read now. What the
// CPU cannot read fails here; what is written later fails at completion (nvmtlFinishExecution) instead of being wrong in silence.
- (BOOL)nvmtlReadNow:(id<MTLBuffer>)buf offset:(NSUInteger)off length:(NSUInteger)len into:(void *)out what:(NSString *)what {
    const uint8_t *p = (const uint8_t *)buf.contents;
    if (!p || buf.length < len || off > buf.length - len) {
        [self nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
            userInfo:@{ NSLocalizedDescriptionKey: [what stringByAppendingString:@" is in a buffer that the CPU cannot read; this is not supported"] }]];
        return NO;
    }
    memcpy(out, p + off, len);
    if (!_icbRanges) _icbRanges = [NSMutableArray new];
    [_icbRanges addObject:@[buf, @(off), [NSData dataWithBytes:out length:len], what]];
    return YES;
}
- (void)nvmtlReportRefusedOffset {
    if (!_c.offset_refused) return;
    _c.offset_refused = 0;
    [self nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
        userInfo:@{NSLocalizedDescriptionKey: @"cannot build a kernel for these buffer offsets"}]];
}
- (void)setProtectionOptions:(unsigned long long)o { if (o) { static int said; if (!said++) nvlog("setProtectionOptions: 0x%llx asked - no protected-content path; protectionOptions stays 0 (said once)", o); } }
- (unsigned long long)globalTraceObjectID { return nvmtl_global_trace_id(self); }
- (BOOL)retainedReferences { return !_unretained; }   // what the app asked for; every reference is held either way
- (MTLCommandBufferErrorOption)errorOptions { return _errorOptions; }
- (id<MTLLogContainer>)logs { return nil; }
- (unsigned long long)protectionOptions { return 0; }
- (instancetype)init {
    if ((self = [super init])) {
        _completionCondition = [NSCondition new];
        // Made here, never lazily: two threads encoding into one command buffer could each find it nil and store
        // their own set, and the set that lost was freed with the resources only it held (and under the other
        // thread's addObject:).
        _resources = [NVMTLResSet new];
        _writeResources = [NVMTLResSet new];
        _writeResources->_tracksWrites = YES;
    }
    return self;
}
- (void)useResidencySet:(id<MTLResidencySet>)r { nvmtl_retain_resource(self, r); nvmtl_retain_set_heaps(self, r); }
- (void)useResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n { if (r) for (NSUInteger i = 0; i < n; i++) [self useResidencySet:r[i]]; }
- (NSMutableDictionary *)userDictionary {
    nvmtl_cb_lock();
    if (!_userDictionary) _userDictionary = [NSMutableDictionary new];
    NSMutableDictionary *d = _userDictionary;
    nvmtl_cb_unlock();
    return d;
}
// What follows can sample a texture whose smaller levels are due: they are made before the next part.
- (BOOL)nvmtlShaderEncoder {
    if (_mipFills.count && !_recordingUnavailable) [self nvmtlSealPartWithSignal:nil value:0 restart:YES];
    return !_recordingUnavailable;
}
- (id<MTLParallelRenderCommandEncoder>)parallelRenderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)d {
    if (![self nvmtlShaderEncoder]) return nil;
    nvmtl_g79_flush(self);
    nvmtl_rt_pass(self, d);
    NVMTLParallelRenderCommandEncoder *p = [NVMTLParallelRenderCommandEncoder new];
    _nEnc++;
    p->_cb = self; p->_desc = [d copy]; p->_subs = [NSMutableArray new]; p->_lock = [NSLock new];
    MTLSamplePosition copiedSample[8]; NSUInteger copiedCount = [d getSamplePositions:NULL count:0];
    if (copiedCount && copiedCount <= 8) [d getSamplePositions:copiedSample count:copiedCount];
    if (copiedCount <= 8) [p->_desc setSamplePositions:copiedSample count:copiedCount];

    nvlog("parallelRenderCommandEncoderWithDescriptor: -> %p (sub-encoders record, endEncoding replays into one pass)", (__bridge void *)p);
    return p;
}
- (id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)d {
    if (![self nvmtlShaderEncoder]) return nil;
    nvmtl_g79_flush(self);
    _xeKinds |= 4;
    nvmtl_rt_pass(self, d);
    nvmtl_vk_encoder_begin(&_c);
    NVMTLRenderCommandEncoder *e = [NVMTLRenderCommandEncoder new];
    _nEnc++;
    MTLRenderPassColorAttachmentDescriptor *color = d.colorAttachments[0];
    e->_cb = self; e->_target = (NVMTLTexture *)color.texture;
    // I-119 probe, xe-live bit 2048 with /tmp/nvmtl-dump-request: when a WindowServer pass on a display surface follows
    // a pass on a small private target (the backdrop blur cache), dump that target as the earlier passes left it.
    { static unsigned seq; const unsigned m = nvmtl_xe_live_mask_r(1);
      if (!(m & 2048)) seq = 0;
      else if (e->_target && getprogname() && !strcmp(getprogname(), "WindowServer")) {
        NVMTLTexture *p = _xePrevT, *r = e->_target->_parent ?: e->_target;
        if (p && !p->_surf && r->_surf && [p nvi]->bpp == 4 && [p nvi]->w <= 1024 && [p nvi]->h <= 512 && seq < 60
            && access("/tmp/nvmtl-dump-request", F_OK) == 0) {
            nvk_image *pi = [p nvi]; const uint32_t w = pi->w, h = pi->h;
            const unsigned n = seq++, sid = (unsigned)IOSurfaceGetID(r->_surf);
            __block nvk_buffer hb = {0};
            if (!nvmtl_vk_buffer_create((size_t)w * h * 4, 1, &hb) && hb.map
                && !nvmtl_vk_cmd_copy_image_to_buffer_layer(&_c, pi, 0, 0, w, h, &hb, 0, w * 4, 0)) {
                [self addCompletedHandler:^(id<MTLCommandBuffer> b) {
                    char f[96]; snprintf(f, sizeof f, "/tmp/nvmtl-blur-%d-%03u-s%u-%ux%u.bgra", (int)getpid(), n, sid, w, h);
                    int fd = b.status == MTLCommandBufferStatusCompleted ? open(f, O_WRONLY | O_CREAT | O_TRUNC, 0644) : -1;
                    if (fd >= 0) { (void)!write(fd, hb.map, (size_t)w * h * 4); close(fd); }
                    nvmtl_vk_buffer_destroy(&hb); }];
            } else if (hb.buf) nvmtl_vk_buffer_destroy(&hb);
        }
      }
      if (e->_target) _xePrevT = e->_target->_parent ?: e->_target; }
    // I-119 cursor square: bit 128 in xe-live logs WindowServer's render passes (400 lines each time it is set).
    { static unsigned left; static int armed; const unsigned m = nvmtl_xe_live_mask_r(1);
      if (!(m & 128)) armed = 0; else if (!armed) { armed = 1; left = 400; }
      if ((m & 128) && left && e->_target && getprogname() && !strcmp(getprogname(), "WindowServer")) { left--;
          NVMTLTexture *r = e->_target->_parent ?: e->_target;
          nvlog_raw("xe-pass %ux%u surf %u load %lu store %lu clear %.2f/%.2f/%.2f/%.2f fmt %lu view %d", [r nvi]->w, [r nvi]->h,
                r->_surf ? (unsigned)IOSurfaceGetID(r->_surf) : 0u, (unsigned long)color.loadAction,
                (unsigned long)color.storeAction, color.clearColor.red, color.clearColor.green,
                color.clearColor.blue, color.clearColor.alpha, (unsigned long)e->_target.pixelFormat,
                e->_target->_parent != nil); } }
    // A target WindowServer samples inside its own pass: on Apple GPUs that read returns the pass's starting pixels
    // (tile memory), so give those draws a copy of the target taken before the pass begins.
    if (e->_target) nvmtl_surface_cpu_dump(e->_target->_parent ?: e->_target);   // the final display surface is never sampled
    if (!_resources) _resources = [NVMTLResSet new];
    if (e->_target) [_resources addObject:e->_target];
    id<MTLTexture> depth = d.depthAttachment.texture;
    if (depth) [_resources addObject:depth];
    e->_visBuf = (NVMTLBuffer *)d.visibilityResultBuffer;
    if (@available(macOS 26.0, *)) e->_visAccumulate = d.visibilityResultType == MTLVisibilityResultTypeAccumulate;
    if (e->_visBuf) { [_resources addObject:e->_visBuf]; nvmtl_retain_write(self, e->_visBuf); }
    if (e->_target) { NVMTLTexture *sr = e->_target->_parent ? e->_target->_parent : e->_target;
        nvmtl_census("render target", [sr nvi]->w, [sr nvi]->h, sr->_surf != NULL);
        (void)nvtrace_scope([sr nvi]->w, [sr nvi]->h);
        if (g_ws_trace >= 0) nvmtl_ws_trace("P s%u %ux%u surf %u load %lu", nvmtl_ws_trace_stack(), [sr nvi]->w, [sr nvi]->h, nvmtl_surf_id(sr), (unsigned long)color.loadAction);
        nvtrace("PASS target %ux%u surf %u view %d load %lu store %lu clear (%.3g %.3g %.3g %.3g) depth %d", [sr nvi]->w, [sr nvi]->h,
            sr->_surf ? (unsigned)IOSurfaceGetID(sr->_surf) : 0u, e->_target->_parent != nil, (unsigned long)color.loadAction,
            (unsigned long)color.storeAction, color.clearColor.red, color.clearColor.green,
            color.clearColor.blue, color.clearColor.alpha, depth != nil);
        if (sr->_surf) {
            if (color.loadAction == MTLLoadActionClear) nvmtl_surface_overwrite_recorded(self, sr);
            else nvmtl_surface_in_for_cb(self, sr);
        } }
    nvmtl_render_default_state(&_c);
    MTLClearColor cc = color.clearColor;
    BOOL ca8 = e->_target && e->_target.pixelFormat == MTLPixelFormatA8Unorm;   // alpha lives in the red lane
    e->_clear[0] = ca8 ? cc.alpha : cc.red; e->_clear[1] = cc.green; e->_clear[2] = cc.blue; e->_clear[3] = cc.alpha;
    if (![e nvmtlBuildPass:d]) { e->_refused = YES; return e; }
    e->_snapInitialLoad = (e->_pass.load & NVMTL_LOAD_COLOUR(0)) != 0;
    e->_snapReady = NO;
    e->_selfTexSnapSlots[0] = 0;
    e->_selfTexSnapSlots[1] = 0;
    memset(e->_selfTexSnapOrigView, 0, sizeof e->_selfTexSnapOrigView);
    e->_selfTexDirect = NO;
    e->_selfTexDirectSlots[0] = 0;
    e->_selfTexDirectSlots[1] = 0;
    e->_segDraws = e->_snapMark = e->_barMark = e->_targetMark = 0; e->_readsTarget = NO;
    return e;
}
- (void)nvmtlRecordDrawable:(id<MTLDrawable>)drawable immediate:(BOOL)immediate presentation:(dispatch_block_t)action {
    if (!drawable || _committed || _recordingUnavailable) return;
    {
        extern void nvmtl_vk_submit_wait_stats(uint64_t *total_ns, uint64_t *waits);
        static int off = -1;
        if (off < 0) { const char *e = getenv("NVMTL_NO_FPS"); off = NVMTL_RELEASE ? 1 : (e && *e && *e != '0') ? 1 : 0; }
        if (!off) {
            static _Atomic uint64_t frames, t0, lastn, lastwns, lastwaits;
            const uint64_t n = atomic_fetch_add(&frames, 1) + 1;
            const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
            uint64_t t = atomic_load(&t0);
            if (!t) atomic_store(&t0, now);
            else if (now - t >= 2000000000ull) {
                uint64_t wns = 0, waits = 0;
                nvmtl_vk_submit_wait_stats(&wns, &waits);
                const uint64_t dn = n - atomic_load(&lastn);
                const uint64_t dwns = wns - atomic_load(&lastwns);
                const uint64_t dwaits = waits - atomic_load(&lastwaits);
                const double secs = (double)(now - t) / 1e9;
                nvlog("fps: %.2f over %.1f s (%llu frames, %llu total); CPU blocked on the GPU %.1f%% of wall "
                      "across %llu submits (%.2f ms each, %.1f submits per frame)",
                      (double)dn / secs, secs, (unsigned long long)dn, (unsigned long long)n,
                      100.0 * (double)dwns / (double)(now - t), (unsigned long long)dwaits,
                      dwaits ? (double)dwns / (double)dwaits / 1e6 : 0.0,
                      dn ? (double)dwaits / (double)dn : 0.0);
                {
                    static FILE *ff; static long fbytes;
                    if (!ff) { char fp[512]; const char *td = getenv("TMPDIR"); snprintf(fp, sizeof fp, "%s/nvmtl-fps-%d.log", td && *td ? td : "/tmp", (int)getpid()); ff = fopen(fp, "a"); }
                    if (ff && fbytes < (1 << 20)) {
                        time_t tt = time(NULL); struct tm lt; localtime_r(&tt, &lt);
                        fbytes += fprintf(ff, "%02d:%02d:%02d fps %.2f frames %llu gpuwait %.1f%% submits/frame %.1f\n", lt.tm_hour, lt.tm_min, lt.tm_sec,
                                          (double)dn / secs, (unsigned long long)dn, 100.0 * (double)dwns / (double)(now - t), dn ? (double)dwaits / (double)dn : 0.0);
                        fflush(ff);
                    }
                }
                atomic_store(&t0, now); atomic_store(&lastn, n);
                atomic_store(&lastwns, wns); atomic_store(&lastwaits, waits);
            }
        }
    }
    if ([drawable respondsToSelector:@selector(texture)]) {
        // Encoders writing drawable.texture already mark _surfDirty with exact partial/full bounds;
        // skipping nvmtl_surf_dirty here stops present-only CBs from overwriting partial CLWB rects.
        _present = (NVMTLTexture *)[(id<CAMetalDrawable>)drawable texture];
    }
    static int noEarlyPres = -1;
    if (noEarlyPres < 0) {
        const char *e = getenv("NVMTL_NO_EARLY_PRESENT");
        noEarlyPres = (e && *e && *e != '0') ? 1 : 0;
    }
    BOOL thisUncappedHost = NO;
    if (immediate && !noEarlyPres && _present) {
        NVMTLTexture *pr = _present->_parent ? _present->_parent : _present;
        if (pr->_hostImg) {
            const SEL layerSel = sel_registerName("layer");
            const SEL dsyncSel = sel_registerName("displaySyncEnabled");
            if ([drawable respondsToSelector:layerSel]) {
                id layer = ((id (*)(id, SEL))objc_msgSend)(drawable, layerSel);
                if (layer && [layer respondsToSelector:dsyncSel] &&
                    !((BOOL (*)(id, SEL))objc_msgSend)(layer, dsyncSel)) {
                    thisUncappedHost = YES;
                }
            }
        }
    }
    _uncappedHostPresent = (_nPresent == 0) ? thisUncappedHost : (_uncappedHostPresent && thisUncappedHost);
    if (!_presentations) _presentations = [NSMutableArray new];
    [_presentations addObject:[action copy]];
    _nPresent++;
}
- (void)presentDrawable:(id<MTLDrawable>)drawable {
    [self nvmtlRecordDrawable:drawable immediate:YES presentation:^{ [drawable present]; }];
}
- (void)presentDrawable:(id<MTLDrawable>)drawable atTime:(CFTimeInterval)t {
    [self nvmtlRecordDrawable:drawable immediate:NO presentation:^{ [drawable presentAtTime:t]; }];
}
- (void)presentDrawable:(id<MTLDrawable>)drawable afterMinimumDuration:(CFTimeInterval)d {
    [self nvmtlRecordDrawable:drawable immediate:NO presentation:^{ [drawable presentAfterMinimumDuration:d]; }];
}

- (void)pushDebugGroup:(NSString *)g { nvtrace("GROUP %s", g.UTF8String ?: "?"); }
- (void)popDebugGroup {}
- (void)encodeSignalEvent:(id<MTLEvent>)e value:(uint64_t)v {
    if (_queue && nvmtl_has_held_queues()) nvmtl_flush_held_queue(_queue);
    [self nvmtlRecordSignal:e value:v];
}
static void nvmtl_encode_wait(NVMTLCommandBuffer *cb, id<MTLEvent> e, uint64_t v) {
    [cb nvmtlRecordWait:e value:v];
    if ([(id)e isKindOfClass:[NVMTLSharedEvent class]]) [(NVMTLSharedEvent *)e nvmtlExpect:v];
}
- (void)encodeWaitForEvent:(id<MTLEvent>)e value:(uint64_t)v { nvmtl_encode_wait(self, e, v); }
// The wait itself, without the time limit. It must not call the method above: frame capture replaces that one with a call of this one.
- (void)encodeWaitForEvent:(id<MTLEvent>)e value:(uint64_t)v timeout:(uint32_t)t { nvmtl_encode_wait(self, e, v); }
// SkyLight names the IOSurface of a window shot "CaptureSurface" (behind its label prefix), then locks and copies it
// without waiting on Metal. Our lock does not wait for the GPU either, so the top part of the shot was missing.
static BOOL nvmtl_ws_is_shot(NVMTLTexture *t) {
    NVMTLTexture *r = t->_parent ? t->_parent : t;
    if (!r->_surf) return NO;
    if (!r->_wsShot) {
        CFTypeRef n = IOSurfaceCopyValue(r->_surf, CFSTR("IOSurfaceName"));
        r->_wsShot = n && CFGetTypeID(n) == CFStringGetTypeID() && CFStringHasSuffix((CFStringRef)n, CFSTR("CaptureSurface")) ? 1 : -1;
        if (n) CFRelease(n);
    }
    return r->_wsShot > 0;
}
// Asked before submission: the completion thread empties _parts.
static BOOL nvmtl_ws_writes_shot(NVMTLCommandBuffer *cb) {
    if (!nvmtl_is_windowserver()) return NO;
    for (NVMTLTexture *t in cb->_surfDirty) if (nvmtl_ws_is_shot(t)) return YES;
    BOOL shot = NO;
    nvmtl_cb_lock();
    for (NVMTLSubmissionPart *p in cb->_parts)
        if ([p isKindOfClass:[NVMTLSubmissionPart class]]) for (NVMTLTexture *t in p->surfaces) shot |= nvmtl_ws_is_shot(t);
    nvmtl_cb_unlock();
    return shot;
}
static void nvmtl_ws_wait_shot(NVMTLCommandBuffer *cb) {
    NSDate *dl = [NSDate dateWithTimeIntervalSinceNow:0.1];
    [cb->_completionCondition lock];
    while (!cb->_executionDone && [cb->_completionCondition waitUntilDate:dl]) {}
    const BOOL done = cb->_executionDone;
    [cb->_completionCondition unlock];
    if (!done) { static _Atomic unsigned n; if (atomic_fetch_add(&n, 1) < 8) nvlog("WindowServer window shot: GPU not done after 100 ms"); }
}
// Submission publishes _cgWait. The caller drops the condition before looking at other queues.
static BOOL nvmtl_wait_scheduled_locked(NVMTLCommandBuffer *cb, BOOL cg) {
    while (!cb->_wasScheduled && !cb->_executionDone) [cb->_completionCondition wait];
    if (!nvmtl_cg_waits_for_writes(cg, cb->_cgWait, cb->_cbstatus == MTLCommandBufferStatusError)) return NO;
    while (!cb->_executionDone) [cb->_completionCondition wait];
    return cb->_cbstatus != MTLCommandBufferStatusError;
}
// The display-pipe swap follows this call immediately in WindowServer. NVAccel
// cannot order that swap after an NVK fence, so wait for the pixels to finish
// before allowing the surface to become scanout. Other applications keep the
// normal submission-only contract.
- (BOOL)commitAndWaitUntilSubmitted {
    [_surfUse arm];
    const BOOL ws = nvmtl_is_windowserver();
    if (ws) nvmtl_ws_trace_poll();
    const BOOL shot = nvmtl_ws_writes_shot(self);
    [self nvmtlSubmitInlineAndPump];
    // nvmtl_ws_kernel_waits: the swap waits for this composite in NVAccel instead (nvmtl_ws_mark_pending at commit).
    // Wait directly on _completionCondition (NOT waitUntilScheduled/waitUntilCompleted, which wait on
    // _scheduledGroup/_callbackGroup and can self-deadlock if a serial completion queue invokes
    // commitAndWaitUntilSubmitted with a handler on that same queue, r71 P1-05 / B02).
    const BOOL waitDone = ws && !nvmtl_ws_kernel_waits();
    const BOOL cg = nvmtl_called_by_cg(__builtin_return_address(0));
    BOOL prior = NO;
    [_completionCondition lock];
    if (waitDone) {
        while (!_executionDone) [_completionCondition wait];
    } else {
        prior = nvmtl_wait_scheduled_locked(self, cg);
    }
    const BOOL ok = (!_cbError && _cbstatus != MTLCommandBufferStatusError);
    [_completionCondition unlock];
    if (prior) nvmtl_wait_earlier_writers(self);
    if (shot && !waitDone) nvmtl_ws_wait_shot(self);
    return ok;
}
// I-119 bisect: WindowServer waits for the command buffers whose encoder kinds match the mask in this file (1 blit,
// 2 compute, 4 render, 8 every one; 16 applies it to other processes, 32 to them only), re-read while it runs, so a
// wait can be toggled without restarting WindowServer.
static inline unsigned nvmtl_xe_live_mask_r(int raw) {
#if NVMTL_RELEASE
    (void)raw;
    return 0;
#else
    static _Atomic unsigned mask; static _Atomic uint64_t checked; static long mt = -1;
    static int ws = -1; if (ws < 0) ws = getprogname() && !strcmp(getprogname(), "WindowServer");
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (now - atomic_load(&checked) > 250000000ull) {
        atomic_store(&checked, now);
        struct stat st; unsigned m = 0; int fresh = 1;
        if (stat("/Library/GPUBundles/nvmtl/xe-live", &st) == 0) {
            if ((long)st.st_mtime == mt) fresh = 0;
            else { mt = (long)st.st_mtime; FILE *f = fopen("/Library/GPUBundles/nvmtl/xe-live", "r");
                   if (f) { if (fscanf(f, "%u", &m) != 1) m = 0; fclose(f); } }
        } else mt = -1;
        if (fresh && m != atomic_exchange(&mask, m)) nvlog("xe-live wait mask %u", m);
    }
    const unsigned m = atomic_load(&mask);
    if (raw) return m;
    if (ws ? (m & 32) : !(m & 48)) return 0;
    return m;
#endif
}
static unsigned nvmtl_xe_live_raw(void) { return nvmtl_xe_live_mask_r(1); }
// The pre-pass copy of each target that was sampled inside its own pass, made the first time that happens.
static NVMTLTexture *nvmtl_self_snap(NVMTLTexture *root, BOOL make) {
    static NSMapTable *map; static os_unfair_lock lk = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&lk);
    if (!map) map = [NSMapTable weakToStrongObjectsMapTable];
    NVMTLTexture *snap = [map objectForKey:root];
    os_unfair_lock_unlock(&lk);
    if (snap || !make) return snap;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:root.pixelFormat width:[root nvi]->w height:[root nvi]->h mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView; td.storageMode = MTLStorageModePrivate;
    snap = (NVMTLTexture *)[root.device newTextureWithDescriptor:td];
    if (!snap) return nil;
    nvlog("self-sampled target %ux%u fmt %lu: later passes read a copy taken before the pass", [root nvi]->w, [root nvi]->h, (unsigned long)root.pixelFormat);
    os_unfair_lock_lock(&lk); if (![map objectForKey:root]) [map setObject:snap forKey:root]; os_unfair_lock_unlock(&lk);
    return snap;
}
static unsigned nvmtl_xe_live_mask(void) { return nvmtl_xe_live_mask_r(0); }
// I-119: cross-process IOSurface coherency on Intel ANV now relies on inline vkQueueSubmit + equal FIFO priority
// + PIPE_CONTROL flush (nvmtl_vk_cmd_surface_flush) without CPU stalls; opt-in debug wait via NVMTL_XE_APP_WAIT=1.
static int nvmtl_xe_app_wait(void) {
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_XE_APP_WAIT");
        on = e ? (e[0] != '0') : 0;
    }
    return on;
}
// I-119 probe (xe-live bit 1024): a panel copy (debug.nvaccel_iop_ok) between a WindowServer render commit and its GPU
// completion means the kernel may have copied a frame the GPU was still drawing.
static void nvmtl_xe_race_watch(NVMTLCommandBuffer *cb) {
#if NVMTL_RELEASE
    (void)cb;
#else
    static int ws = -1; if (ws < 0) ws = getprogname() && !strcmp(getprogname(), "WindowServer");
    if (!ws || !(cb->_xeKinds & 4) || !(nvmtl_xe_live_raw() & 1024)) return;
    int64_t c0 = 0; size_t l = sizeof c0;
    if (sysctlbyname("debug.nvaccel_iop_ok", &c0, &l, NULL, 0)) return;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> b) {
        static _Atomic unsigned long total, raced; int64_t c1 = 0; size_t l1 = sizeof c1;
        if (sysctlbyname("debug.nvaccel_iop_ok", &c1, &l1, NULL, 0)) return;
        const unsigned long r = atomic_fetch_add(&raced, c1 != c0) + (c1 != c0), t = atomic_fetch_add(&total, 1) + 1;
        if (t % 100 == 0) nvlog_raw("xe-race %lu/%lu render CBs saw a panel copy before they finished (mask %u)", r, t, nvmtl_xe_live_raw());
    }];
#endif
}
- (void)commit {
    nvmtl_retain_queue_sets(self);   // again: a heap may have joined a set since the buffer was made
    if (_icbUses || _icbRuns) [self nvmtlIcbCommit];
    if (nvmtl_is_windowserver()) nvmtl_ws_trace_poll();
    [_surfUse arm];
    BOOL surf = _surfDirty.count > 0;
    if (!surf) for (NVMTLSubmissionPart *p in _parts) if ([p isKindOfClass:[NVMTLSubmissionPart class]] && p->surfaces.count) { surf = YES; break; }
    BOOL hasUnmetWait = NO;
    if (surf && _parts.count) {
        nvmtl_cb_lock();
        for (NVMTLSubmissionPart *p in _parts) {
            if (![p isKindOfClass:[NVMTLSubmissionPart class]] || !p->waitEvent) continue;
            uint64_t have = [p->waitEvent respondsToSelector:@selector(signaledValue)]
                ? ((uint64_t(*)(id,SEL))objc_msgSend)(p->waitEvent, @selector(signaledValue)) : 0;
            if (have < p->value && nvmtl_evfold_promised(p->waitEvent) < p->value) { hasUnmetWait = YES; break; }
        }
        nvmtl_cb_unlock();
    }
    nvmtl_xe_race_watch(self);
    static int inlineSurf = -1;
    if (inlineSurf < 0) {
        const char *e = getenv("NVMTL_INLINE_SURFACE_SUBMIT");
        inlineSurf = e ? (e[0] != '0') : (nvmtl_vk_vendor() == 0x8086);
    }
    const BOOL shot = surf && !hasUnmetWait && nvmtl_ws_writes_shot(self);
    if (surf && !hasUnmetWait && inlineSurf) [self nvmtlSubmitInlineAndPump];
    else [self nvmtlSubmitWithEvents];
    if (shot) nvmtl_ws_wait_shot(self);
    { const unsigned m = nvmtl_xe_live_mask();
      if (m && ((m & 8) || (_xeKinds & m))) {
          [self waitUntilCompleted];
      } else if (nvmtl_xe_app_wait() && !(nvmtl_xe_live_raw() & 64) && surf && !hasUnmetWait && !_presentations.count && (_xeKinds & 4)) {
          // Wait only for GPU write completion without waiting on _callbackGroup to avoid Skia/Dawn mutex deadlocks.
          NSDate *dl = [NSDate dateWithTimeIntervalSinceNow:0.25];
          [_completionCondition lock];
          while (!_executionDone && [_completionCondition waitUntilDate:dl]) {}
          [_completionCondition unlock];
      }
    }
    // NVMTL_DEBUG_WAIT_EACH=1: every command buffer is waited for and its completion traced, so a GPU hang is pinned to
    // the command buffer (and the debug groups traced before it) that never finished. A diagnostic: it serialises the app.
    static int each = -1; if (each < 0) { const char *e = getenv("NVMTL_DEBUG_WAIT_EACH"); each = e && e[0] == '1'; }
    if (each) { static _Atomic unsigned long n; const unsigned long k = ++n; nvtrace("CB commit #%lu %s", k, _label.UTF8String ?: "");
        [self waitUntilCompleted]; nvtrace("CB done #%lu status %ld", k, (long)self.status); }
}
- (id<MTLComputeCommandEncoder>)computeCommandEncoder {
    if (![self nvmtlShaderEncoder]) return nil;
    if (_c.compute_encoders == UINT16_MAX) _c.host_copy_untracked = 1;
    else _c.compute_encoders++;
    _xeKinds |= 2;
    nvmtl_rt_zero_pending(self);
    nvmtl_vk_encoder_begin(&_c);
    _c.si_set = 0;
    NVMTLComputeCommandEncoder *e = [NVMTLComputeCommandEncoder new]; e->_cb = self; _nEnc++; return e;
}
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(MTLDispatchType)t {
    NVMTLComputeCommandEncoder *e = (NVMTLComputeCommandEncoder *)[self computeCommandEncoder];
    if (e) e->_e78Concurrent = t == MTLDispatchTypeConcurrent;
    return e;
}
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDescriptor:(MTLComputePassDescriptor *)d {
    return [self computeCommandEncoderWithDispatchType:d ? d.dispatchType : MTLDispatchTypeSerial]; }
- (id<MTLBlitCommandEncoder>)blitCommandEncoderWithDescriptor:(MTLBlitPassDescriptor *)d { return [self blitCommandEncoder]; }
// Without sparse mappings the blit encoder already implements the resource-state fence operations.
- (id<MTLResourceStateCommandEncoder>)resourceStateCommandEncoder { return (NVMTLBlitCommandEncoder *)[self blitCommandEncoder]; }
- (id<MTLResourceStateCommandEncoder>)resourceStateCommandEncoderWithDescriptor:(MTLResourceStatePassDescriptor *)d { return [self resourceStateCommandEncoder]; }
- (id<MTLBlitCommandEncoder>)blitCommandEncoder {
    if (_recordingUnavailable) return nil;
    nvmtl_g79_flush(self);
    _xeKinds |= 1;
    nvmtl_rt_zero_pending(self);
    NVMTLBlitCommandEncoder *e = [NVMTLBlitCommandEncoder new]; e->_cb = self; _nEnc++; return e;
}
- (id<MTLAccelerationStructureCommandEncoder>)accelerationStructureCommandEncoder {
    if (_recordingUnavailable) return nil;
    nvmtl_g79_flush(self);
    NVMTLAccelerationStructureCommandEncoder *e = [NVMTLAccelerationStructureCommandEncoder new]; e->_cb = self; _nEnc++; return e;
}
- (id<MTLAccelerationStructureCommandEncoder>)accelerationStructureCommandEncoderWithDescriptor:(MTLAccelerationStructurePassDescriptor *)d { return [self accelerationStructureCommandEncoder]; }
- (void)addCompletedHandler:(MTLCommandBufferHandler)h {
    if (!h) return;
    [_completionCondition lock];
    if (!_handlers) _handlers = [NSMutableArray new];
    [_handlers addObject:[h copy]]; _nHandlers++;
    [_completionCondition unlock];
}
- (void)addScheduledHandler:(MTLCommandBufferHandler)h {
    if (!h) return;
    [_completionCondition lock];
    if (nvmtl_called_by_cg(__builtin_return_address(0))) {
        if (!_cgScheduledHandlers) { _cgScheduledHandlers = [NSMutableArray new]; _cgOrder = [NSMutableIndexSet new]; }
        [_cgOrder addIndex:_scheduledHandlers.count + _cgScheduledHandlers.count];
        [_cgScheduledHandlers addObject:[h copy]];
    } else {
        if (!_scheduledHandlers) _scheduledHandlers = [NSMutableArray new];
        [_scheduledHandlers addObject:[h copy]];
    }
    [_completionCondition unlock];
}
- (void)enqueue {
    nvmtl_cb_lock();
    _nEnqueue++; [self nvmtlReserveQueue];
    [_completionCondition lock];
    if (_cbstatus == MTLCommandBufferStatusNotEnqueued) _cbstatus = MTLCommandBufferStatusEnqueued;
    [_completionCondition unlock];
    nvmtl_cb_unlock();
}
- (void)dealloc {
    if (__atomic_exchange_n(&_earlyPresentInflight, NO, __ATOMIC_ACQ_REL) && _queue) {
        atomic_fetch_sub_explicit(&_queue->_presentInflight, 1, memory_order_acq_rel);
    }
    nvmtl_ws_mark_ready(self);
    nvmtl_foreign_mark_ready(self);
    nvmtl_cb_dirty_map_free(&_dirtyMap);
    nvmtl_res2_cb_done(self);
    if (!_committed && _c.cb) nvmtl_vk_cmd_abandon(&_c);
    [self nvmtlReleaseCapacity];
    nvmtl_cb_lock();
    [self nvmtlReleaseReservation];
    nvmtl_pump_buffers();
    nvmtl_cb_unlock();
    // Dropped without a commit: Apple's drivers call the handlers right here, on this thread, scheduled ones first, with the status as it is.
    // Programs that count their frames in flight with a semaphore stop without it. An enqueued buffer calls none.
    if (!_committed && _cbstatus == MTLCommandBufferStatusNotEnqueued) @autoreleasepool {   // a handler may autorelease this buffer: the pool ends before it does
        for (MTLCommandBufferHandler h in [[self nvmtlScheduledHandlersInOrder] copy]) h(self);
        for (MTLCommandBufferHandler h in [_handlers copy]) h(self);
    }
}
- (CFTimeInterval)GPUStartTime {
    [_completionCondition lock];
    CFTimeInterval value = _executionDone && !_cbError ? _gpuStart : 0;
    [_completionCondition unlock]; return value;
}
- (CFTimeInterval)GPUEndTime {
    [_completionCondition lock];
    CFTimeInterval value = _executionDone && !_cbError ? _gpuEnd : 0;
    [_completionCondition unlock]; return value;
}
- (CFTimeInterval)kernelStartTime {
    [_completionCondition lock];
    CFTimeInterval value = _legacyKernelStart;
    [_completionCondition unlock]; return value;
}
- (CFTimeInterval)kernelEndTime {
    [_completionCondition lock];
    CFTimeInterval value = _legacyKernelEnd;
    [_completionCondition unlock]; return value;
}
- (void)waitUntilCompleted {
    if (_queue && (_held || nvmtl_has_held_queues())) nvmtl_flush_held_queue(_queue);
    _nWait++; [_completionCondition lock];
    while (!_completionReady) [_completionCondition wait];
    dispatch_group_t pgrp = _presentGroup;
    dispatch_group_t grp = _callbackGroup;
    [_completionCondition unlock];
    if (pgrp) dispatch_group_wait(pgrp, DISPATCH_TIME_FOREVER);
    if (grp) dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);
}
- (void)waitUntilScheduled {
    if (_queue && (_held || nvmtl_has_held_queues())) nvmtl_flush_held_queue(_queue);
    const BOOL cg = nvmtl_called_by_cg(__builtin_return_address(0));
    _nWait++; [_completionCondition lock];
    const BOOL prior = nvmtl_wait_scheduled_locked(self, cg);
    dispatch_group_t grp = (cg && _cgWait) ? nil : _scheduledGroup;
    [_completionCondition unlock];
    if (prior) nvmtl_wait_earlier_writers(self);
    if (grp) {
        // A scheduled handler can itself wait here, including on a custom serial target.
        void *here = dispatch_get_specific(&nvmtl_callback_queue_key);
        if (here && (here == (__bridge void *)_queue->_callbackOrderQueue ||
                     here == (__bridge void *)_queue->_completionQueue)) return;
        dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);
    }
}
- (MTLCommandBufferStatus)status {
    if (_held && _queue) nvmtl_flush_held_queue(_queue);
    [_completionCondition lock]; MTLCommandBufferStatus s = _cbstatus; [_completionCondition unlock]; return s;
}
- (NSError *)error { [_completionCondition lock]; NSError *e = _cbError; [_completionCondition unlock]; return e; }
- (id<MTLCommandQueue>)commandQueue { return _queue; }
- (id<MTLDevice>)device { return _queue ? [_queue device] : nil; }
- (void)setLabel:(NSString *)l { _nLabel++; _label = [l copy]; }
- (NSString *)label { return _label; }
@end

@implementation NVMTLCommandQueue
- (NSUInteger)getGPUPriority { return _hasGpuPriority ? _gpuPriority : 1; }
- (NSUInteger)getBackgroundGPUPriority { return _hasBgGpuPriority ? _bgGpuPriority : 2; }
- (void)setSubmissionQueue:(id)q { static int said; if (!said++) nvlog("setSubmissionQueue: %s ignored - this backend has no submission queue (said once)", q ? "a queue" : "nil"); }
- (BOOL)setGPUPriority:(NSUInteger)priority offset:(unsigned short)offset {
    (void)offset;
    _gpuPriority = priority;
    _hasGpuPriority = YES;
    nvmtl_vk_queue_set_priority(&_q, (uint32_t)priority);
    return YES;
}
- (BOOL)setGPUPriority:(NSUInteger)priority {
    return [self setGPUPriority:priority offset:0];
}
- (BOOL)setBackgroundGPUPriority:(NSUInteger)priority offset:(unsigned short)offset {
    (void)offset;
    _bgGpuPriority = priority;
    _hasBgGpuPriority = YES;
    return YES;
}
- (BOOL)setBackgroundGPUPriority:(NSUInteger)priority {
    return [self setBackgroundGPUPriority:priority offset:0];
}
- (void)finish {
    if (nvmtl_has_held_queues()) nvmtl_flush_held_queue(self);
    NVMTLCommandBuffer *last = nil;
    nvmtl_cb_lock();
    for (NSInteger i = (NSInteger)_reservations.count - 1; i >= 0; i--) {
        NVMTLQueueReservation *r = _reservations[(NSUInteger)i];
        NVMTLCommandBuffer *cb = r ? r->buffer : nil;
        if (cb && cb->_committed) { last = cb; break; }
    }
    nvmtl_cb_unlock();
    if (last) [last waitUntilCompleted];
}
- (void)addResidencySet:(id<MTLResidencySet>)r {
    if (![r isKindOfClass:[NVMTLResidencySet class]]) return;
    @synchronized (self) { if (!_sets) _sets = [NSMutableArray new]; if ([_sets indexOfObjectIdenticalTo:r] == NSNotFound) [_sets addObject:(NVMTLResidencySet *)r]; }
}
- (void)addResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n { if (r) for (NSUInteger i = 0; i < n; i++) [self addResidencySet:r[i]]; }
- (void)removeResidencySet:(id<MTLResidencySet>)r { if (r) @synchronized (self) { [_sets removeObjectIdenticalTo:(NVMTLResidencySet *)r]; } }
- (void)removeResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n { if (r) for (NSUInteger i = 0; i < n; i++) [self removeResidencySet:r[i]]; }
- (void)useResidencySet:(id<MTLResidencySet>)r {}
- (void)useResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n {}
- (void)dealloc { nvmtl_vk_queue_destroy(&_q); }
- (id<MTLCommandBuffer>)commandBuffer {
    dispatch_semaphore_t cap = nil;
    if (nvmtl_async_commit_on()) {
        @synchronized ([NVMTLCommandQueue class]) { if (!_capacity) _capacity = dispatch_semaphore_create(_capacityCount ? _capacityCount : 64); cap = _capacity; }
        dispatch_semaphore_wait(cap, DISPATCH_TIME_FOREVER);
    }
    NVMTLCommandBuffer *cb = [NVMTLCommandBuffer new];
    if (!cb) { if (cap) dispatch_semaphore_signal(cap); return nil; }
    cb->_queue = self; cb->_capacityHeld = cap != nil;
    nvmtl_retain_queue_sets(cb);
    if (nvmtl_vk_cmd_begin(&_q, &cb->_c)) {
        if (nvmtl_vk_device_removed()) {
            cb->_recordingUnavailable = YES;
            [cb nvmtlRecordEncodingError:nvmtl_device_removed_error()];
            return cb;
        }
        // The refusal above distinguishes a failed backend start from a recording allocation failure.
        nvlog("queue: command buffer begin FAILED in %s - the caller gets nil", getprogname());
        return nil;
    }
    return cb;
}
- (id<MTLCommandBuffer>)commandBufferWithUnretainedReferences {
    NVMTLCommandBuffer *cb = (NVMTLCommandBuffer *)[self commandBuffer];
    if (cb) cb->_unretained = YES;
    return cb;
}
- (id<MTLCommandBuffer>)commandBufferWithDescriptor:(MTLCommandBufferDescriptor *)d {
    if (d && [d respondsToSelector:@selector(logState)] && [d logState]) {
        static int said;
        if (!said++) nvlog("commandBufferWithDescriptor: an MTLLogState was set - shader logging is not implemented, its messages are dropped");
    }
    NVMTLCommandBuffer *cb = (NVMTLCommandBuffer *)[self commandBuffer];
    if (cb && d) { cb->_unretained = !d.retainedReferences; cb->_errorOptions = d.errorOptions; }
    return cb;
}
- (void)insertDebugCaptureBoundary {}
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSString *)label { return _label; }
- (id<MTLDevice>)device { return _dev; }
- (id)completionQueue { return _completionQueue; }
- (void)setCompletionQueue:(id)q {
    if (q) dispatch_queue_set_specific(q, &nvmtl_callback_queue_key, (__bridge void *)q, NULL);
    _completionQueue = q;
}
- (NSUInteger)maxCommandBufferCount { return nvmtl_async_commit_on() && _capacityCount ? _capacityCount : 64; }
@end

#pragma mark - residency + events (2026-09-21, honest no-op objects)
@implementation NVMTLResidencySet
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label; }
// Metal's own set has a lock, and apps add and remove from several threads.
- (uint64_t)allocatedSize { uint64_t s = 0; for (id<MTLAllocation> a in self.allAllocations) s += [a allocatedSize]; return s; }
- (void)requestResidency {}
- (void)endResidency {}
- (void)addAllocation:(id<MTLAllocation>)a {
    if (!a) return;
    @synchronized (self) {
        [_allocs addObject:a];
        if ([(id)a isKindOfClass:[NVMTLHeap class]]) { if (!_heaps) _heaps = [NSMutableArray new]; [_heaps addObject:a]; }
    }
}
- (void)addAllocations:(const id<MTLAllocation> __unsafe_unretained [])a count:(NSUInteger)n { for (NSUInteger i = 0; i < n; i++) [self addAllocation:a[i]]; }
- (void)removeAllocation:(id<MTLAllocation>)a {
    if (!a) return;
    @synchronized (self) {
        [_allocs removeObject:a];
        if ([(id)a isKindOfClass:[NVMTLHeap class]]) [_heaps removeObject:a];
    }
}
- (void)removeAllocations:(const id<MTLAllocation> __unsafe_unretained [])a count:(NSUInteger)n { for (NSUInteger i = 0; i < n; i++) [self removeAllocation:a[i]]; }
- (void)removeAllAllocations { @synchronized (self) { [_allocs removeAllObjects]; [_heaps removeAllObjects]; } }
- (BOOL)containsAllocation:(id<MTLAllocation>)a { if (!a) return NO; @synchronized (self) { return [_allocs containsObject:a]; } }
- (NSArray<id<MTLAllocation>> *)allAllocations { @synchronized (self) { return _allocs.allObjects; } }
- (NSUInteger)allocationCount { @synchronized (self) { return _allocs.count; } }
- (void)commit {}
@end
@implementation NVMTLEvent
- (instancetype)init { if ((self = [super init])) _condition = [NSCondition new]; return self; }
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (uint64_t)signaledValue { return nvmtl_event_read(_condition, &_value); }
- (void)setSignaledValue:(uint64_t)v { nvmtl_event_signal(self, _condition, &_value, nil, v); }
@end
@implementation NVMTLSharedEvent
- (instancetype)init { if ((self = [super init])) { _condition = [NSCondition new]; _notifications = [NSMutableArray new]; } return self; }
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
// Once this event has a handle, Metal's own event object (_shared) carries the value between processes.
- (id)nvmtlShared { [_condition lock]; id s = _shared; [_condition unlock]; return s; }
- (uint64_t)signaledValue {
    [_condition lock]; id<MTLSharedEvent> s = _shared; const uint64_t mine = _value; [_condition unlock];
    return s ? MAX(mine, s.signaledValue) : mine;
}
- (void)setSignaledValue:(uint64_t)v {
    id<MTLSharedEvent> s = [self nvmtlShared];
    if (s && s.signaledValue < v) s.signaledValue = v;
    nvmtl_event_signal(self, _condition, &_value, _notifications, v);
}
// Passes the next change made by another process on to this event, on which the waits, notifications and command buffers of this
// process hang, and goes on while somebody here waits for a higher value. Not longer: the system keeps the event and a mach port
// for as long as a notification is outstanding.
static void nvmtl_shared_event_follow(NVMTLSharedEvent *e, uint64_t seen) {
    static MTLSharedEventListener *listener; static dispatch_once_t once;
    dispatch_once(&once, ^{ listener = [[MTLSharedEventListener alloc] initWithDispatchQueue:dispatch_queue_create("nvmtl.sharedevent", DISPATCH_QUEUE_SERIAL)]; });
    [(id<MTLSharedEvent>)e->_shared notifyListener:listener atValue:seen + 1 block:^(id<MTLSharedEvent> from, uint64_t value) {
        const uint64_t now = MAX(from.signaledValue, value);
        nvmtl_event_signal(e, e->_condition, &e->_value, e->_notifications, now);
        [e->_condition lock]; const BOOL more = e->_following = now < e->_expected; [e->_condition unlock];
        if (more) nvmtl_shared_event_follow(e, now);
    }];
}
// Somebody in this process waits for `v`.
- (void)nvmtlExpect:(uint64_t)v {
    [_condition lock];
    _expected = MAX(_expected, v);
    const uint64_t seen = _value; const BOOL start = _shared && !_following && seen < _expected;
    if (start) _following = YES;
    [_condition unlock];
    if (start) nvmtl_shared_event_follow(self, seen);
}
static BOOL nvmtl_shared_event_attach(NVMTLSharedEvent *e, id<MTLSharedEvent> shared) {
    if (!shared) return NO;
    [e->_condition lock];
    if (!e->_shared) {
        if (shared.signaledValue < e->_value) shared.signaledValue = e->_value;
        else e->_value = shared.signaledValue;
        e->_shared = shared;
    }
    [e->_condition unlock];
    [e nvmtlExpect:0];   // for those who wait already
    return YES;
}
NVMTLSharedEvent *nvmtl_shared_event_import(id<MTLDevice> dev, id shared) {
    NVMTLSharedEvent *e = [NVMTLSharedEvent new]; e->_dev = dev;
    if (!nvmtl_shared_event_attach(e, shared)) return nil;
    e->_label = [((id<MTLSharedEvent>)shared).label copy];
    return e;
}
- (BOOL)supportsRollback { return NO; }   // a lower value than the current one is ignored
- (id)IOSurfaceSharedEvent {
    id s = [self nvmtlShared]; if (s) return s;
    Class c = NSClassFromString(@"_MTLSharedEvent");
    if (![c instancesRespondToSelector:@selector(initWithOptions:)]) return nil;
    s = ((id (*)(id, SEL, NSInteger))objc_msgSend)([c alloc], @selector(initWithOptions:), 0);
    if (s && _label) ((id<MTLSharedEvent>)s).label = _label;
    nvmtl_shared_event_attach(self, s);
    return [self nvmtlShared];
}
- (MTLSharedEventHandle *)newSharedEventHandle {
    id s = [self IOSurfaceSharedEvent];
    if (!s || ![MTLSharedEventHandle instancesRespondToSelector:@selector(initWithSharedEvent:)]) { nvlog("newSharedEventHandle: Metal made no shareable event -> nil"); return nil; }
    return ((id (*)(id, SEL, id))objc_msgSend)([MTLSharedEventHandle alloc], @selector(initWithSharedEvent:), s);
}
- (void)notifyListener:(MTLSharedEventListener *)l atValue:(uint64_t)v block:(MTLSharedEventNotificationBlock)b {
    nvmtl_event_notify(self, _condition, &_value, _notifications, l, v, b);
    [self nvmtlExpect:v];
}
- (BOOL)waitUntilSignaledValue:(uint64_t)v timeoutMS:(uint64_t)ms {
    id<MTLSharedEvent> s = [self nvmtlShared];
    if (s) return [s waitUntilSignaledValue:v timeoutMS:ms];
    [self nvmtlExpect:v];   // the event may get its handle during the wait
    return nvmtl_event_wait(_condition, &_value, v, ms);
}
@end

typedef enum : uint8_t {
    NVP_INV = 0, NVP_PIPE, NVP_DS, NVP_VBUF, NVP_FBUF, NVP_VTEX, NVP_FTEX, NVP_VSAMP, NVP_FSAMP,
    NVP_CULL, NVP_WIND, NVP_FILL, NVP_SREF, NVP_SREF2, NVP_VIEWPORT, NVP_SCISSOR, NVP_DEPTHBIAS, NVP_BLENDCOL,
    NVP_DRAWIDX, NVP_DRAWIDX5, NVP_DRAW, NVP_DRAW3, NVP_USERES, NVP_USERES3, NVP_VBYTES, NVP_FBYTES,
    NVP_VOFF, NVP_FOFF, NVP_DEPTHCLIP, NVP_VIEWPORTS, NVP_SCISSORS, NVP_OBYTES, NVP_MBYTES
} nvp_kind;
typedef struct {
    nvp_kind kind;
    uint32_t i0, i1, i2;
    uint64_t u0, u1, u2, u3, u4, u5;
    double   f0, f1, f2, f3, f4, f5;
    void    *o0;
    const void *p0;
} nvp_cmd;
// What the pass does anyway: one copy of each vertex, colour output n in attachment n. A parallel sub-encoder checks when
// it records, because the caller's array and map may change before the replay.
static BOOL nvmtl_amplification_off(NSUInteger n, const MTLVertexAmplificationViewMapping *m) {
    return n == 1 && (!m || (!m->viewportArrayIndexOffset && !m->renderTargetArrayIndexOffset));
}
static BOOL nvmtl_color_map_identity(MTLLogicalToPhysicalColorAttachmentMap *m) {
    for (NSUInteger i = 0; m && i < NVMTL_NCOL; i++) if ([m getPhysicalIndexForLogicalIndex:i] != i) return NO;
    return YES;
}
@interface NVMTLRenderCommandEncoder (NVMTLRefusals)
- (void)nvmtlRefuseAmplification:(NSUInteger)n;
- (void)nvmtlRefuseColorMap;
@end
@interface NVMTLDeferredRenderCommandEncoder : NSProxy { @public __weak NVMTLParallelRenderCommandEncoder *_owner; NSMutableArray *_inv, *_keep; BOOL _ended; NSString *_label; nvp_cmd *_cmds; uint32_t _ncmd, _capcmd; }
@end
@implementation NVMTLDeferredRenderCommandEncoder
static int nvp_fast_off(void) {
    static int off = -1;
    if (off < 0) { const char *e = getenv("NVMTL_NO_PARFAST"); off = (e && *e && *e != '0') ? 1 : 0; }
    return off;
}
- (nvp_cmd *)nvpPush:(nvp_kind)k {
    if (_ncmd == _capcmd) {
        uint32_t cap = _capcmd ? _capcmd * 2 : 256;
        nvp_cmd *p = (nvp_cmd *)realloc(_cmds, (size_t)cap * sizeof(nvp_cmd));
        if (!p) return NULL;
        _cmds = p; _capcmd = cap;
    }
    nvp_cmd *c = &_cmds[_ncmd++];
    memset(c, 0, sizeof *c);
    c->kind = k;
    return c;
}
- (void)nvpKeep:(id)o {
    if (!o) return;
    if (!_keep) _keep = [NSMutableArray new];
    [_keep addObject:o];
}
#define NVP_BEGIN(K) if (nvp_fast_off()) { [(id)self nvpForwardSlow:_cmd]; return; } \
                     @synchronized (self) { nvp_cmd *c = [self nvpPush:(K)]; if (!c) return;
#define NVP_END      }
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)p {
    if (nvp_fast_off()) { [self nvpSlowObj:@selector(setRenderPipelineState:) obj:p]; return; }
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_PIPE]; if (!c) return; [self nvpKeep:p]; c->o0 = (__bridge void *)p; }
}
- (void)setDepthStencilState:(id<MTLDepthStencilState>)d {
    if (nvp_fast_off()) { [self nvpSlowObj:@selector(setDepthStencilState:) obj:d]; return; }
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_DS]; if (!c) return; [self nvpKeep:d]; c->o0 = (__bridge void *)d; }
}
- (void)nvpBind:(nvp_kind)k obj:(id)o u0:(uint64_t)u0 idx:(uint64_t)i {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:k]; if (!c) return; [self nvpKeep:o]; c->o0 = (__bridge void *)o; c->u0 = u0; c->u1 = i; }
}
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { [self nvpBind:NVP_VBUF obj:b u0:o idx:i]; }
- (void)setFragmentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { [self nvpBind:NVP_FBUF obj:b u0:o idx:i]; }
- (void)setVertexBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i { [self nvpBind:NVP_VOFF obj:nil u0:o idx:i]; }
- (void)setFragmentBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i { [self nvpBind:NVP_FOFF obj:nil u0:o idx:i]; }
- (void)setVertexTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { [self nvpBind:NVP_VTEX obj:t u0:0 idx:i]; }
- (void)setFragmentTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { [self nvpBind:NVP_FTEX obj:t u0:0 idx:i]; }
- (void)setVertexSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { [self nvpBind:NVP_VSAMP obj:s u0:0 idx:i]; }
- (void)setFragmentSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { [self nvpBind:NVP_FSAMP obj:s u0:0 idx:i]; }
- (void)setFragmentTexture:(id<MTLTexture>)t atTextureIndex:(NSUInteger)ti samplerState:(id<MTLSamplerState>)s atSamplerIndex:(NSUInteger)si {
    [self setFragmentTexture:t atIndex:ti];
    [self setFragmentSamplerState:s atIndex:si];
}
- (void)setVertexTexture:(id<MTLTexture>)t atTextureIndex:(NSUInteger)ti samplerState:(id<MTLSamplerState>)s atSamplerIndex:(NSUInteger)si {
    [self setVertexTexture:t atIndex:ti];
    [self setVertexSamplerState:s atIndex:si];
}
- (void)useResidencySet:(id<MTLResidencySet>)r {}
- (void)useResidencySets:(const id<MTLResidencySet> __unsafe_unretained [])r count:(NSUInteger)n {}
- (void)nvpScalar:(nvp_kind)k u0:(uint64_t)a u1:(uint64_t)b {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:k]; if (!c) return; c->u0 = a; c->u1 = b; }
}
- (void)setCullMode:(MTLCullMode)m { [self nvpScalar:NVP_CULL u0:(uint64_t)m u1:0]; }
- (void)setFrontFacingWinding:(MTLWinding)w { [self nvpScalar:NVP_WIND u0:(uint64_t)w u1:0]; }
- (void)setTriangleFillMode:(MTLTriangleFillMode)f { [self nvpScalar:NVP_FILL u0:(uint64_t)f u1:0]; }
- (void)setDepthClipMode:(MTLDepthClipMode)m { [self nvpScalar:NVP_DEPTHCLIP u0:(uint64_t)m u1:0]; }
- (void)setStencilReferenceValue:(uint32_t)r { [self nvpScalar:NVP_SREF u0:r u1:0]; }
- (void)setStencilFrontReferenceValue:(uint32_t)f backReferenceValue:(uint32_t)b { [self nvpScalar:NVP_SREF2 u0:f u1:b]; }
- (void)setViewport:(MTLViewport)v {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_VIEWPORT]; if (!c) return;
        c->f0 = v.originX; c->f1 = v.originY; c->f2 = v.width; c->f3 = v.height; c->f4 = v.znear; c->f5 = v.zfar; }
}
- (void)setScissorRect:(MTLScissorRect)r {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_SCISSOR]; if (!c) return;
        c->u0 = r.x; c->u1 = r.y; c->u2 = r.width; c->u3 = r.height; }
}
- (void)setDepthBias:(float)b slopeScale:(float)s clamp:(float)cl {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_DEPTHBIAS]; if (!c) return; c->f0 = b; c->f1 = s; c->f2 = cl; }
}
- (void)setBlendColorRed:(float)r green:(float)g blue:(float)b alpha:(float)a {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_BLENDCOL]; if (!c) return; c->f0 = r; c->f1 = g; c->f2 = b; c->f3 = a; }
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)t indexCount:(NSUInteger)n indexType:(MTLIndexType)it
                  indexBuffer:(id<MTLBuffer>)ib indexBufferOffset:(NSUInteger)ibo instanceCount:(NSUInteger)ic
                   baseVertex:(NSInteger)bv baseInstance:(NSUInteger)bi {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_DRAWIDX]; if (!c) return; [self nvpKeep:ib];
        c->i0 = (uint32_t)t; c->i1 = (uint32_t)it; c->o0 = (__bridge void *)ib;
        c->u0 = n; c->u1 = ibo; c->u2 = ic; c->u3 = (uint64_t)bv; c->u4 = bi; }
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)t indexCount:(NSUInteger)n indexType:(MTLIndexType)it
                  indexBuffer:(id<MTLBuffer>)ib indexBufferOffset:(NSUInteger)ibo {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_DRAWIDX5]; if (!c) return; [self nvpKeep:ib];
        c->i0 = (uint32_t)t; c->i1 = (uint32_t)it; c->o0 = (__bridge void *)ib; c->u0 = n; c->u1 = ibo; }
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)n
         instanceCount:(NSUInteger)ic baseInstance:(NSUInteger)bi {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_DRAW]; if (!c) return;
        c->i0 = (uint32_t)t; c->u0 = s; c->u1 = n; c->u2 = ic; c->u3 = bi; }
}
- (void)drawPrimitives:(MTLPrimitiveType)t vertexStart:(NSUInteger)s vertexCount:(NSUInteger)n {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_DRAW3]; if (!c) return; c->i0 = (uint32_t)t; c->u0 = s; c->u1 = n; }
}
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)u {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_USERES]; if (!c) return; [self nvpKeep:r]; c->o0 = (__bridge void *)r; c->u0 = u; }
}
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)u stages:(MTLRenderStages)st {
    @synchronized (self) { nvp_cmd *c = [self nvpPush:NVP_USERES3]; if (!c) return; [self nvpKeep:r]; c->o0 = (__bridge void *)r; c->u0 = u; c->u1 = st; }
}
- (void)setViewports:(const MTLViewport *)v count:(NSUInteger)n {
    if (!v || !n) return;
    const NSUInteger m = MIN(n, nvmtl_vk_max_viewports());
    [self nvmtlRecordBytes:NVP_VIEWPORTS bytes:v length:m * sizeof *v index:0];
}
- (void)setScissorRects:(const MTLScissorRect *)r count:(NSUInteger)n {
    if (!r || !n) return;
    const NSUInteger m = MIN(n, nvmtl_vk_max_viewports());
    [self nvmtlRecordBytes:NVP_SCISSORS bytes:r length:m * sizeof *r index:0];
}
- (void)nvmtlRecordBytes:(nvp_kind)kind bytes:(const void *)b length:(NSUInteger)l index:(NSUInteger)i {
    NSData *d = [NSData dataWithBytes:b length:l];
    @synchronized (self) {
        [self nvpKeep:d];
        nvp_cmd *c = [self nvpPush:kind];
        if (!c) return;
        c->p0 = d.bytes; c->u0 = l; c->u1 = i;
    }
}
// NSInvocation retains object arguments but borrows array storage until replay.
#define NVP_MESH_INPUTS(Stage, BytesKind) \
- (void)set##Stage##Bytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i { [self nvmtlRecordBytes:BytesKind bytes:b length:l index:i]; } \
- (void)set##Stage##Buffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [(id)self set##Stage##Buffer:b[k] offset:o[k] atIndex:r.location + k]; } \
- (void)set##Stage##Textures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [(id)self set##Stage##Texture:t[k] atIndex:r.location + k]; } \
- (void)set##Stage##SamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [(id)self set##Stage##SamplerState:s[k] atIndex:r.location + k]; } \
- (void)set##Stage##SamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [(id)self set##Stage##SamplerState:s[k] lodMinClamp:lo[k] lodMaxClamp:hi[k] atIndex:r.location + k]; }
NVP_MESH_INPUTS(Object, NVP_OBYTES)
NVP_MESH_INPUTS(Mesh, NVP_MBYTES)
#undef NVP_MESH_INPUTS
- (void)setVertexBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i { [self nvmtlRecordBytes:NVP_VBYTES bytes:b length:l index:i]; }
- (void)setFragmentBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i { [self nvmtlRecordBytes:NVP_FBYTES bytes:b length:l index:i]; }
- (void)setVertexBytes:(const void *)b length:(NSUInteger)l attributeStride:(NSUInteger)st atIndex:(NSUInteger)i {
    SEL sel = @selector(setVertexBytes:length:attributeStride:atIndex:); NSData *d = [NSData dataWithBytes:b length:l];
    NSMethodSignature *m = [NVMTLRenderCommandEncoder instanceMethodSignatureForSelector:sel]; if (!m) return;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:m]; inv.selector = sel;
    const void *p = d.bytes; [inv setArgument:&p atIndex:2]; [inv setArgument:&l atIndex:3]; [inv setArgument:&st atIndex:4]; [inv setArgument:&i atIndex:5];
    @synchronized (self) {
        nvp_cmd *c = [self nvpPush:NVP_INV];
        if (!c) return;
        [self nvpKeep:d];
        [_inv addObject:inv];
    }
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s {
    NSMethodSignature *m = [NVMTLRenderCommandEncoder instanceMethodSignatureForSelector:s];
    if (!m) { nvlog("parallel sub-encoder: %s is not a render-encoder selector — recorded as a no-op", sel_getName(s)); m = [NSMethodSignature signatureWithObjCTypes:"v@:"]; }
    return m;
}
- (void)forwardInvocation:(NSInvocation *)inv {
    if (![NVMTLRenderCommandEncoder instancesRespondToSelector:inv.selector]) return;
    [inv retainArguments];
    @synchronized (self) {
        [_inv addObject:inv];
        nvp_cmd *c = [self nvpPush:NVP_INV]; (void)c;
        if (inv.selector == @selector(endEncoding)) _ended = YES;
    }
    { static const char *seen[48]; static unsigned n; const char *s = sel_getName(inv.selector);
      unsigned k = 0; for (; k < n; k++) if (seen[k] == s) break;
      if (k == n && n < 48) { seen[n++] = s; nvlog("parallel sub-encoder: %s still goes through NSInvocation", s); } }
}
- (void)nvpSlowObj:(SEL)sel obj:(id)o {
    NSMethodSignature *m = [NVMTLRenderCommandEncoder instanceMethodSignatureForSelector:sel]; if (!m) return;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:m]; inv.selector = sel;
    [inv setArgument:&o atIndex:2];
    [self forwardInvocation:inv];
}
- (void)dealloc { free(_cmds); _cmds = NULL; }
- (BOOL)respondsToSelector:(SEL)s { return [NVMTLRenderCommandEncoder instancesRespondToSelector:s]; }
- (BOOL)conformsToProtocol:(Protocol *)p { return [NVMTLRenderCommandEncoder conformsToProtocol:p]; }
- (id<MTLDevice>)device { return gNVMTLMainDevice; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (void)setVertexBuffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexBuffer:b ? b[k] : nil offset:o ? o[k] : 0 atIndex:r.location + k]; }
- (void)setVertexBuffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o attributeStrides:(const NSUInteger *)s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexBuffer:b ? b[k] : nil offset:o ? o[k] : 0 attributeStride:s ? s[k] : MTLAttributeStrideStatic atIndex:r.location + k]; }
- (void)setFragmentBuffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setFragmentBuffer:b ? b[k] : nil offset:o ? o[k] : 0 atIndex:r.location + k]; }
- (void)setVertexTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexTexture:t ? t[k] : nil atIndex:r.location + k]; }
- (void)setFragmentTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setFragmentTexture:t ? t[k] : nil atIndex:r.location + k]; }
- (void)setVertexSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexSamplerState:s ? s[k] : nil atIndex:r.location + k]; }
- (void)setFragmentSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setFragmentSamplerState:s ? s[k] : nil atIndex:r.location + k]; }
- (void)useResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n usage:(MTLResourceUsage)u { for (NSUInteger i = 0; i < n; i++) [(id)self useResource:r[i] usage:u]; }
- (void)useResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n usage:(MTLResourceUsage)u stages:(MTLRenderStages)st { for (NSUInteger i = 0; i < n; i++) [(id)self useResource:r[i] usage:u stages:st]; }
- (void)useHeaps:(const id<MTLHeap> __unsafe_unretained [])h count:(NSUInteger)n { for (NSUInteger i = 0; i < n; i++) [(id)self useHeap:h[i]]; }
- (void)useHeaps:(const id<MTLHeap> __unsafe_unretained [])h count:(NSUInteger)n stages:(MTLRenderStages)st { for (NSUInteger i = 0; i < n; i++) [(id)self useHeap:h[i] stages:st]; }
- (void)setVertexSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexSamplerState:s ? s[k] : nil lodMinClamp:lo ? lo[k] : 0.0f lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location + k]; }
- (void)setFragmentSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setFragmentSamplerState:s ? s[k] : nil lodMinClamp:lo ? lo[k] : 0.0f lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location + k]; }
- (void)setVertexVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __unsafe_unretained [])ts withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexVisibleFunctionTable:ts ? ts[k] : nil atBufferIndex:r.location + k]; }
- (void)setFragmentVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __unsafe_unretained [])ts withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setFragmentVisibleFunctionTable:ts ? ts[k] : nil atBufferIndex:r.location + k]; }
- (void)setVertexIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __unsafe_unretained [])ts withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setVertexIntersectionFunctionTable:ts ? ts[k] : nil atBufferIndex:r.location + k]; }
- (void)setFragmentIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __unsafe_unretained [])ts withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setFragmentIntersectionFunctionTable:ts ? ts[k] : nil atBufferIndex:r.location + k]; }
- (void)setTileBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i {}
- (void)setTileBuffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setTileBuffer:b ? b[k] : nil offset:o ? o[k] : 0 atIndex:r.location + k]; }
- (void)setTileTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setTileTexture:t ? t[k] : nil atIndex:r.location + k]; }
- (void)setTileSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setTileSamplerState:s ? s[k] : nil atIndex:r.location + k]; }
- (void)setTileSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setTileSamplerState:s ? s[k] : nil lodMinClamp:lo ? lo[k] : 0 lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location + k]; }
- (void)setTileVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __unsafe_unretained [])t withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setTileVisibleFunctionTable:t ? t[k] : nil atBufferIndex:r.location + k]; }
- (void)setTileIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __unsafe_unretained [])t withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [(id)self setTileIntersectionFunctionTable:t ? t[k] : nil atBufferIndex:r.location + k]; }
- (void)setVertexAmplificationCount:(NSUInteger)n viewMappings:(const MTLVertexAmplificationViewMapping *)m { if (!nvmtl_amplification_off(n, m)) [(id)self nvmtlRefuseAmplification:n]; }
- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)m { if (!nvmtl_color_map_identity(m)) [(id)self nvmtlRefuseColorMap]; }
- (void)memoryBarrierWithResources:(const id<MTLResource> __unsafe_unretained [])r count:(NSUInteger)n afterStages:(MTLRenderStages)a beforeStages:(MTLRenderStages)b {
    SEL sel = @selector(memoryBarrierWithResources:count:afterStages:beforeStages:);
    NSMethodSignature *m = [NVMTLRenderCommandEncoder instanceMethodSignatureForSelector:sel]; if (!m) return;
    NSData *d = (r && n) ? [NSData dataWithBytes:r length:n * sizeof(id)] : nil;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:m]; inv.selector = sel;
    const void *p = d ? d.bytes : NULL;
    [inv setArgument:&p atIndex:2]; [inv setArgument:&n atIndex:3]; [inv setArgument:&a atIndex:4]; [inv setArgument:&b atIndex:5];
    @synchronized (self) {
        nvp_cmd *c = [self nvpPush:NVP_INV];
        if (!c) return;
        if (d) { [self nvpKeep:d]; for (NSUInteger k = 0; k < n; k++) [self nvpKeep:r[k]]; }
        [_inv addObject:inv];
    }
}
@end
extern void nvmtl_mesh_forget(NVMTLRenderCommandEncoder *e);
@implementation NVMTLParallelRenderCommandEncoder
- (id<MTLRenderCommandEncoder>)renderCommandEncoder {
    NVMTLDeferredRenderCommandEncoder *s = [NVMTLDeferredRenderCommandEncoder alloc];
    s->_owner = self; s->_inv = [NSMutableArray new];
    [_lock lock]; [_subs addObject:s]; [_lock unlock];
    return (id<MTLRenderCommandEncoder>)s;
}
- (void)endEncoding {
    if (_ended) { nvlog("parallel encoder: endEncoding twice"); return; }
    _ended = YES;
    [_lock lock]; NSArray *subs = [_subs copy]; [_subs removeAllObjects]; [_lock unlock];
    NVMTLRenderCommandEncoder *real = (NVMTLRenderCommandEncoder *)[_cb renderCommandEncoderWithDescriptor:_desc];
    NSUInteger n = 0, dropped = 0;
    for (NVMTLDeferredRenderCommandEncoder *s in subs) {
        if (!s->_ended) dropped++;
        [real nvmtlStartChild];
        nvmtl_vk_encoder_begin(&_cb->_c);
        @synchronized (s) {
            NSUInteger invi = 0;
            @autoreleasepool {
                for (uint32_t ci = 0; ci < s->_ncmd; ci++) {
                    const nvp_cmd *c = &s->_cmds[ci];
                    switch (c->kind) {
                    case NVP_INV: {
                        if (invi >= s->_inv.count) break;
                        NSInvocation *inv = s->_inv[invi++];
                        if (inv.selector == @selector(endEncoding)) break;
                        [inv invokeWithTarget:real]; inv.target = nil; n++;
                        break; }
                    case NVP_PIPE:   [real setRenderPipelineState:(__bridge id)c->o0]; n++; break;
                    case NVP_DS:     [real setDepthStencilState:(__bridge id)c->o0]; n++; break;
                    case NVP_VBUF:   [real setVertexBuffer:(__bridge id)c->o0 offset:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_FBUF:   [real setFragmentBuffer:(__bridge id)c->o0 offset:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_VOFF:   [real setVertexBufferOffset:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_FOFF:   [real setFragmentBufferOffset:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_VTEX:   [real setVertexTexture:(__bridge id)c->o0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_FTEX:   [real setFragmentTexture:(__bridge id)c->o0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_VSAMP:  [real setVertexSamplerState:(__bridge id)c->o0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_FSAMP:  [real setFragmentSamplerState:(__bridge id)c->o0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_CULL:   [real setCullMode:(MTLCullMode)c->u0]; n++; break;
                    case NVP_WIND:   [real setFrontFacingWinding:(MTLWinding)c->u0]; n++; break;
                    case NVP_FILL:   [real setTriangleFillMode:(MTLTriangleFillMode)c->u0]; n++; break;
                    case NVP_DEPTHCLIP: [real setDepthClipMode:(MTLDepthClipMode)c->u0]; n++; break;
                    case NVP_SREF:   [real setStencilReferenceValue:(uint32_t)c->u0]; n++; break;
                    case NVP_SREF2:  [real setStencilFrontReferenceValue:(uint32_t)c->u0 backReferenceValue:(uint32_t)c->u1]; n++; break;
                    case NVP_VIEWPORTS: [real setViewports:(const MTLViewport *)c->p0 count:(NSUInteger)(c->u0 / sizeof(MTLViewport))]; n++; break;
                    case NVP_SCISSORS:  [real setScissorRects:(const MTLScissorRect *)c->p0 count:(NSUInteger)(c->u0 / sizeof(MTLScissorRect))]; n++; break;
                    case NVP_VIEWPORT: {
                        MTLViewport v = { c->f0, c->f1, c->f2, c->f3, c->f4, c->f5 };
                        [real setViewport:v]; n++; break; }
                    case NVP_SCISSOR: {
                        MTLScissorRect r = { (NSUInteger)c->u0, (NSUInteger)c->u1, (NSUInteger)c->u2, (NSUInteger)c->u3 };
                        [real setScissorRect:r]; n++; break; }
                    case NVP_DEPTHBIAS: [real setDepthBias:(float)c->f0 slopeScale:(float)c->f1 clamp:(float)c->f2]; n++; break;
                    case NVP_BLENDCOL:  [real setBlendColorRed:(float)c->f0 green:(float)c->f1 blue:(float)c->f2 alpha:(float)c->f3]; n++; break;
                    case NVP_DRAWIDX:
                        [real drawIndexedPrimitives:(MTLPrimitiveType)c->i0 indexCount:(NSUInteger)c->u0
                                          indexType:(MTLIndexType)c->i1 indexBuffer:(__bridge id)c->o0
                                  indexBufferOffset:(NSUInteger)c->u1 instanceCount:(NSUInteger)c->u2
                                         baseVertex:(NSInteger)c->u3 baseInstance:(NSUInteger)c->u4]; n++; break;
                    case NVP_DRAWIDX5:
                        [real drawIndexedPrimitives:(MTLPrimitiveType)c->i0 indexCount:(NSUInteger)c->u0
                                          indexType:(MTLIndexType)c->i1 indexBuffer:(__bridge id)c->o0
                                  indexBufferOffset:(NSUInteger)c->u1]; n++; break;
                    case NVP_DRAW:
                        [real drawPrimitives:(MTLPrimitiveType)c->i0 vertexStart:(NSUInteger)c->u0
                                 vertexCount:(NSUInteger)c->u1 instanceCount:(NSUInteger)c->u2
                                baseInstance:(NSUInteger)c->u3]; n++; break;
                    case NVP_DRAW3:
                        [real drawPrimitives:(MTLPrimitiveType)c->i0 vertexStart:(NSUInteger)c->u0
                                 vertexCount:(NSUInteger)c->u1]; n++; break;
                    case NVP_USERES:  [real useResource:(__bridge id)c->o0 usage:(MTLResourceUsage)c->u0]; n++; break;
                    case NVP_USERES3: [real useResource:(__bridge id)c->o0 usage:(MTLResourceUsage)c->u0 stages:(MTLRenderStages)c->u1]; n++; break;
                    case NVP_OBYTES:  [real setObjectBytes:c->p0 length:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_MBYTES:  [real setMeshBytes:c->p0 length:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_VBYTES:  [real setVertexBytes:c->p0 length:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    case NVP_FBYTES:  [real setFragmentBytes:c->p0 length:(NSUInteger)c->u0 atIndex:(NSUInteger)c->u1]; n++; break;
                    }
                    if ((ci & 0xff) == 0xff) {  }
                }
            }
            free(s->_cmds); s->_cmds = NULL; s->_ncmd = s->_capcmd = 0;
            [s->_inv removeAllObjects]; [s->_keep removeAllObjects]; s->_owner = nil;
        }
        if (real) {
            if (_cb->_c.parked_tex_active[0]) nvmtl_vk_parked_textures_keep(&_cb->_c, NVMTL_SET_VERTEX, NULL);
            if (_cb->_c.parked_tex_active[1]) nvmtl_vk_parked_textures_keep(&_cb->_c, NVMTL_SET_FRAGMENT, NULL);
            nvmtl_vk_parked_samplers_keep(&_cb->_c, NVMTL_SET_VERTEX, 0);
            nvmtl_vk_parked_samplers_keep(&_cb->_c, NVMTL_SET_FRAGMENT, 0);
            for (uint32_t i = 0; i < NVMTL_NBUFAT; i++) {
                real->_vbufAt[i] = nil; real->_vbufOff[i] = 0; real->_vbufBase[i] = 0;
                real->_fbufAt[i] = nil; real->_fbufOff[i] = 0; real->_fbufBase[i] = 0;
            }
            nvmtl_mesh_forget(real);
        }
    }
    [real endEncoding];
    nvlog("parallel encoder %p: replayed %lu call(s) from %lu sub-encoder(s)%s", (__bridge void *)self, (unsigned long)n, (unsigned long)subs.count,
          dropped ? " (some sub-encoders were never ended)" : "");
}
- (id<MTLDevice>)device { return gNVMTLMainDevice; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (void)setColorStoreAction:(MTLStoreAction)a atIndex:(NSUInteger)i { _desc.colorAttachments[i].storeAction = a; }
- (void)setDepthStoreAction:(MTLStoreAction)a { _desc.depthAttachment.storeAction = a; }
- (void)setStencilStoreAction:(MTLStoreAction)a { _desc.stencilAttachment.storeAction = a; }
- (void)setColorStoreActionOptions:(MTLStoreActionOptions)o atIndex:(NSUInteger)i { _desc.colorAttachments[i].storeActionOptions = o; }
- (void)setDepthStoreActionOptions:(MTLStoreActionOptions)o { _desc.depthAttachment.storeActionOptions = o; }
- (void)setStencilStoreActionOptions:(MTLStoreActionOptions)o {
    if (o) [_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain
        code:MTLCommandBufferErrorInternal userInfo:@{NSLocalizedDescriptionKey:@"stencil store options are illegal"}]];
    _desc.stencilAttachment.storeActionOptions = o;
}
- (void)insertDebugSignpost:(NSString *)s {}
- (void)pushDebugGroup:(NSString *)g { nvtrace("GROUP %s", g.UTF8String ?: "?"); }
- (void)popDebugGroup {}
@end

uint32_t nvmtl_geoms_from_descriptor(id desc, nvmtl_geom *out, uint32_t max, int *instance, uint32_t *instance_count, NSMutableSet *track)
{
    *instance = 0; *instance_count = 0;
    if ([desc isKindOfClass:[MTLInstanceAccelerationStructureDescriptor class]]) {
        *instance = 1; *instance_count = (uint32_t)((MTLInstanceAccelerationStructureDescriptor *)desc).instanceCount; return 0;
    }
    if (![desc isKindOfClass:[MTLPrimitiveAccelerationStructureDescriptor class]]) {
        nvlog("acceleration structure: %s is not carried (primitive and instance descriptors are)", NSStringFromClass([desc class]).UTF8String); return 0;
    }
    NSArray *gs = ((MTLPrimitiveAccelerationStructureDescriptor *)desc).geometryDescriptors; uint32_t n = 0;
    for (MTLAccelerationStructureGeometryDescriptor *g in gs) {
        if (n >= max) { nvlog("acceleration structure: more than %u geometries — the rest are dropped", max); break; }
        nvmtl_geom *o = &out[n]; memset(o, 0, sizeof *o); o->opaque = g.opaque ? 1 : 0;
        if ([g isKindOfClass:[MTLAccelerationStructureTriangleGeometryDescriptor class]]) {
            MTLAccelerationStructureTriangleGeometryDescriptor *t = (MTLAccelerationStructureTriangleGeometryDescriptor *)g;
            NVMTLBuffer *vb = (NVMTLBuffer *)t.vertexBuffer;
            if (!vb) { nvlog("acceleration structure: triangle geometry without a vertex buffer — dropped"); continue; }
            if (track) [track addObject:vb];
            o->vertices = nvmtl_vk_buffer_address(&vb->_b) + t.vertexBufferOffset; o->stride = (uint32_t)(t.vertexStride ? t.vertexStride : 12);
            o->count = (uint32_t)t.triangleCount;
            MTLAttributeFormat f = [t respondsToSelector:@selector(vertexFormat)] ? t.vertexFormat : MTLAttributeFormatFloat3;
            switch (f) {
            case MTLAttributeFormatFloat3: o->vertex_format = 106; break;
            case MTLAttributeFormatHalf3:  o->vertex_format = 90; break;
            case MTLAttributeFormatFloat2: o->vertex_format = 103; break;
            case MTLAttributeFormatHalf2:  o->vertex_format = 83; break;
            default: nvlog("acceleration structure: vertex format %lu is not carried — read as float3", (unsigned long)f); o->vertex_format = 106; break;
            }
            NVMTLBuffer *ib = (NVMTLBuffer *)t.indexBuffer;
            if (ib) { if (track) [track addObject:ib]; o->indices = nvmtl_vk_buffer_address(&ib->_b) + t.indexBufferOffset;
                      o->index_type = t.indexType == MTLIndexTypeUInt16 ? 0 : 1; o->max_vertex = 0xFFFFFF; }
            else { o->index_type = 1000165000u ; o->max_vertex = o->count ? o->count * 3 - 1 : 0; }
        } else if ([g isKindOfClass:[MTLAccelerationStructureBoundingBoxGeometryDescriptor class]]) {
            MTLAccelerationStructureBoundingBoxGeometryDescriptor *b = (MTLAccelerationStructureBoundingBoxGeometryDescriptor *)g;
            NVMTLBuffer *bb = (NVMTLBuffer *)b.boundingBoxBuffer;
            if (!bb) { nvlog("acceleration structure: box geometry without a buffer — dropped"); continue; }
            if (track) [track addObject:bb];
            o->is_boxes = 1; o->boxes = nvmtl_vk_buffer_address(&bb->_b) + b.boundingBoxBufferOffset;
            o->box_stride = (uint32_t)(b.boundingBoxStride ? b.boundingBoxStride : 24); o->count = (uint32_t)b.boundingBoxCount;
        } else {
            nvlog("acceleration structure: geometry %s is not carried (motion / curves) — dropped", NSStringFromClass([g class]).UTF8String); continue;
        }
        n++;
    }
    return n;
}

@implementation NVMTLAccelerationStructure
- (NSUInteger)size { return _b.size; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s { return MTLPurgeableStateNonVolatile; }
- (MTLResourceID)gpuResourceID { MTLResourceID r; r._impl = _as.addr ? _as.addr : nvmtl_vk_buffer_address(&_b); return r; }
- (BOOL)nvmtlEnsureCreated:(int)instance {
    if (_as.as) {
        if (_as.instance != instance) { nvlog("acceleration structure: built as %s before, now as %s — REFUSED", _as.instance ? "instances" : "primitives", instance ? "instances" : "primitives"); return NO; }
        return YES;
    }
    if (nvmtl_vk_accel_create(&_b, _b.size, instance, &_as)) { nvlog("acceleration structure: create FAILED"); return NO; }
    nvlog("acceleration structure %p: %s, %zu bytes at %llx", (__bridge void *)self, instance ? "instances" : "primitives", _b.size, (unsigned long long)_as.addr);
    return YES;
}
- (void)dealloc {
    nvmtl_vk_accel_destroy(&_as);
    NVMTLHeapLate *late = _uid.buf ? nvmtl_heap_late(_heap ?: _subHeap) : nil;
    if (late) { late->_buf[0] = _uid; memset(&_uid, 0, sizeof _uid); }
    if (_uid.buf) nvmtl_vk_buffer_destroy(&_uid);
#if !__has_feature(objc_arc)
    [super dealloc];
#endif
}
@end

@implementation NVMTLAccelerationStructureCommandEncoder
- (id<MTLDevice>)device { return _cb->_queue->_dev; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (void)endEncoding { if (_cb) { _cb->_nEnd++; _cb = nil; } }   // lets go of the command buffer, as the blit encoder does
- (void)nvmtlTrack:(id)r { if (!r) return; if (!_cb->_resources) _cb->_resources = [NVMTLResSet new]; [_cb->_resources addObject:r]; }
- (void)buildAccelerationStructure:(id<MTLAccelerationStructure>)as descriptor:(MTLAccelerationStructureDescriptor *)desc
                     scratchBuffer:(id<MTLBuffer>)scratch scratchBufferOffset:(NSUInteger)soff {
    NVMTLAccelerationStructure *dst = (NVMTLAccelerationStructure *)as; NVMTLBuffer *sc = (NVMTLBuffer *)scratch;
    if (!dst || !sc) { nvlog("build acceleration structure: nil %s", dst ? "scratch" : "structure"); return; }
    [self nvmtlTrack:dst]; [self nvmtlTrack:sc];
    nvmtl_retain_write(_cb, dst); nvmtl_retain_write(_cb, sc);
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    nvmtl_geom geoms[NVMTL_MAX_GEOMS]; int instance = 0; uint32_t icount = 0;
    uint32_t n = nvmtl_geoms_from_descriptor(desc, geoms, NVMTL_MAX_GEOMS, &instance, &icount, _cb->_resources);
    uint64_t scratch_addr = (nvmtl_vk_buffer_address(&sc->_b) + soff + 255ull) & ~255ull;
    if (![dst nvmtlEnsureCreated:instance]) return;
    if (!instance && [desc isKindOfClass:[MTLPrimitiveAccelerationStructureDescriptor class]]) {
        NSArray *gd = ((MTLPrimitiveAccelerationStructureDescriptor *)desc).geometryDescriptors; uint32_t add = 0;
        if (gd.count) {
            const NSUInteger o0 = [(MTLAccelerationStructureGeometryDescriptor *)gd[0] intersectionFunctionTableOffset]; BOOL same = YES, affine = YES;
            for (NSUInteger g = 0; g < gd.count; g++) {
                const NSUInteger o = [(MTLAccelerationStructureGeometryDescriptor *)gd[g] intersectionFunctionTableOffset];
                same = same && o == o0; affine = affine && o == o0 + g; }
            if (o0 > 0x7FFFFF || (!same && !affine))
                nvlog("build acceleration structure: geometry intersection function table offsets (first %lu, %lu geometries) are neither equal nor base + index - the slot reads the instance offset alone", (unsigned long)o0, (unsigned long)gd.count);
            else add = (uint32_t)o0 | (same ? 0u : 0x800000u);
        }
        dst->_iftAdd = add;
    }
    uint64_t inst_addr = 0;
    if (instance) {
        MTLInstanceAccelerationStructureDescriptor *idesc = (MTLInstanceAccelerationStructureDescriptor *)desc;
        NVMTLBuffer *ib = (NVMTLBuffer *)idesc.instanceDescriptorBuffer;
        if (!ib || !nvmtl_buf_cpu(ib)) { nvlog("build acceleration structure: instance descriptors %s", ib ? "not host-visible" : "nil"); return; }
        const MTLAccelerationStructureInstanceDescriptorType itype = idesc.instanceDescriptorType;
        if (itype != MTLAccelerationStructureInstanceDescriptorTypeDefault && itype != MTLAccelerationStructureInstanceDescriptorTypeUserID &&
            itype != MTLAccelerationStructureInstanceDescriptorTypeIndirect) {
            nvlog("build acceleration structure: instance descriptor type %lu is not carried (Default, UserID and Indirect are)", (unsigned long)itype); return; }
        const uint32_t natural = itype == MTLAccelerationStructureInstanceDescriptorTypeDefault ? 64 : itype == MTLAccelerationStructureInstanceDescriptorTypeUserID ? 68 : 72;
        NSArray *blases = idesc.instancedAccelerationStructures; uint32_t nas = 0;
        NSMutableData *addrData = [NSMutableData dataWithLength:blases.count * 8], *iftData = [NSMutableData dataWithLength:blases.count * 4];
        uint64_t *addrs = addrData.mutableBytes; uint32_t *iftAdds = iftData.mutableBytes;
        if (blases.count && (!addrs || !iftAdds)) { nvlog("build acceleration structure: no memory for %lu structures", (unsigned long)blases.count); return; }
        for (NVMTLAccelerationStructure *b in blases) { iftAdds[nas] = b->_iftAdd; addrs[nas++] = b->_as.addr; [self nvmtlTrack:b]; }
        NVMTLBuffer *vk = [NVMTLBuffer new];
        size_t bytes = (size_t)(icount ? icount : 1) * (64 + 4);
        if (nvmtl_vk_buffer_create(bytes, 1, &vk->_b) || !vk->_b.map) { nvlog("build acceleration structure: instance conversion buffer FAILED"); return; }
        uint32_t stride = (uint32_t)(idesc.instanceDescriptorStride ? idesc.instanceDescriptorStride : natural);
        if (stride < natural || idesc.instanceDescriptorBufferOffset + (size_t)(icount ? icount - 1 : 0) * stride + natural > ib->_b.size) {
            nvlog("build acceleration structure: %u instances of stride %u at %lu overrun the %zu-byte descriptor buffer - REFUSED", icount, stride,
                  (unsigned long)idesc.instanceDescriptorBufferOffset, ib->_b.size); return; }
        const size_t uidOff = (size_t)(icount ? icount : 1) * 64, uidBytes = (size_t)(icount ? icount : 1) * 4;
        memset((uint8_t *)vk->_b.map + uidOff, 0, uidBytes);
        nvmtl_vk_convert_instances((const uint8_t *)nvmtl_buf_cpu(ib) + idesc.instanceDescriptorBufferOffset, stride, icount, addrs, nas, vk->_b.map,
                                   itype == MTLAccelerationStructureInstanceDescriptorTypeIndirect ? 3u : (uint32_t)itype,
                                   (uint32_t *)((uint8_t *)vk->_b.map + uidOff), iftAdds);
        if (dst->_uid.size < uidBytes) {
            if (dst->_uid.buf) { NVMTLBuffer *old = [NVMTLBuffer new]; old->_b = dst->_uid; if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new]; [_cb->_scratch addObject:old]; }
            memset(&dst->_uid, 0, sizeof dst->_uid);
            if (nvmtl_vk_buffer_create(uidBytes, 0, &dst->_uid)) { nvlog("build acceleration structure: userID side table (%zu B) FAILED - user_instance_id reads 0", uidBytes); memset(&dst->_uid, 0, sizeof dst->_uid); }
        }
        if (dst->_uid.buf && nvmtl_vk_cmd_copy_buffer(&_cb->_c, &vk->_b, uidOff, &dst->_uid, 0, uidBytes))
            nvlog("build acceleration structure: userID side table copy FAILED");
        if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new];
        [_cb->_scratch addObject:vk];
        [self nvmtlTrack:ib]; inst_addr = nvmtl_vk_buffer_address(&vk->_b);
    }
    if (nvmtl_vk_cmd_build_accel(&_cb->_c, &dst->_as, geoms, n, inst_addr, icount, scratch_addr)) nvlog("build acceleration structure: FAILED");
    else nvlog("build acceleration structure %p: %s (%u %s)", (__bridge void *)dst, instance ? "instances" : "primitives", instance ? icount : n, instance ? "instances" : "geometries");
}
- (void)refitAccelerationStructure:(id<MTLAccelerationStructure>)src descriptor:(MTLAccelerationStructureDescriptor *)d
                       destination:(id<MTLAccelerationStructure>)dst scratchBuffer:(id<MTLBuffer>)s scratchBufferOffset:(NSUInteger)o {
    [self buildAccelerationStructure:(dst ? dst : src) descriptor:d scratchBuffer:s scratchBufferOffset:o];
}
- (void)refitAccelerationStructure:(id<MTLAccelerationStructure>)src descriptor:(MTLAccelerationStructureDescriptor *)d
                       destination:(id<MTLAccelerationStructure>)dst scratchBuffer:(id<MTLBuffer>)s scratchBufferOffset:(NSUInteger)o
                           options:(MTLAccelerationStructureRefitOptions)opts {
    [self buildAccelerationStructure:(dst ? dst : src) descriptor:d scratchBuffer:s scratchBufferOffset:o];
}
- (void)copyAccelerationStructure:(id<MTLAccelerationStructure>)src toAccelerationStructure:(id<MTLAccelerationStructure>)dst {
    NVMTLAccelerationStructure *s = (NVMTLAccelerationStructure *)src, *d = (NVMTLAccelerationStructure *)dst;
    if (!s || !d || !s->_as.as) { nvlog("copy acceleration structure: %s", s && d ? "source never built" : "nil"); return; }
    if (![d nvmtlEnsureCreated:s->_as.instance]) return;
    [self nvmtlTrack:s]; [self nvmtlTrack:d];
    nvmtl_retain_write(_cb, d);
    if (nvmtl_vk_cmd_copy_accel(&_cb->_c, &s->_as, &d->_as)) nvlog("copy acceleration structure: FAILED");
    if (s->_uid.buf) {
        if (d->_uid.size < s->_uid.size) {
            if (d->_uid.buf) { NVMTLBuffer *old = [NVMTLBuffer new]; old->_b = d->_uid; if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new]; [_cb->_scratch addObject:old]; }
            memset(&d->_uid, 0, sizeof d->_uid);
            if (nvmtl_vk_buffer_create(s->_uid.size, 0, &d->_uid)) { nvlog("copy acceleration structure: side table FAILED"); memset(&d->_uid, 0, sizeof d->_uid); }
        }
        if (d->_uid.buf && nvmtl_vk_cmd_copy_buffer(&_cb->_c, &s->_uid, 0, &d->_uid, 0, s->_uid.size)) nvlog("copy acceleration structure: side table copy FAILED");
    }
}
- (void)copyAndCompactAccelerationStructure:(id<MTLAccelerationStructure>)src toAccelerationStructure:(id<MTLAccelerationStructure>)dst {
    [self copyAccelerationStructure:src toAccelerationStructure:dst];
}
- (void)writeCompactedAccelerationStructureSize:(id<MTLAccelerationStructure>)as toBuffer:(id<MTLBuffer>)buf offset:(NSUInteger)off {
    [self writeCompactedAccelerationStructureSize:as toBuffer:buf offset:off sizeDataType:MTLDataTypeUInt];
}
- (void)writeCompactedAccelerationStructureSize:(id<MTLAccelerationStructure>)as toBuffer:(id<MTLBuffer>)buf offset:(NSUInteger)off sizeDataType:(MTLDataType)t {
    NVMTLAccelerationStructure *a = (NVMTLAccelerationStructure *)as; NVMTLBuffer *b = (NVMTLBuffer *)buf;
    if (!a || !b) { nvlog("writeCompactedAccelerationStructureSize: nil"); return; }
    nvmtl_retain_write(_cb, b);
    const uint64_t v = a->_b.size; const size_t n = t == MTLDataTypeULong ? 8 : 4;
    if (off > b->_b.size || b->_b.size - off < n) { nvlog("writeCompactedAccelerationStructureSize: %zu bytes at %lu is past the %zu-byte buffer - REFUSED", n, (unsigned long)off, b->_b.size); return; }
    if (off & 3) {
        if (!nvmtl_buf_cpu(b)) { nvlog("writeCompactedAccelerationStructureSize: offset %lu is not 4-aligned and the buffer is not host-visible - REFUSED", (unsigned long)off); return; }
        static int said; if (said++ < 2) nvlog("writeCompactedAccelerationStructureSize: offset %lu is not 4-aligned - written from the CPU at encode time (unordered)", (unsigned long)off);
        memcpy((uint8_t *)nvmtl_buf_cpu(b) + off, &v, n);
        if (b->_shadow.map) [b didModifyRange:NSMakeRange(off, n)];
        return;
    }
    [self nvmtlTrack:b];
    if (nvmtl_vk_cmd_write_word(&_cb->_c, &b->_b, off, (uint32_t)v) ||
        (n == 8 && nvmtl_vk_cmd_write_word(&_cb->_c, &b->_b, off + 4, (uint32_t)(v >> 32))))
        nvlog("writeCompactedAccelerationStructureSize: GPU write at %lu FAILED", (unsigned long)off);
}
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)u { [self nvmtlTrack:r]; }
- (void)useResources:(const id<MTLResource> __unsafe_unretained [])rs count:(NSUInteger)n usage:(MTLResourceUsage)u { for (NSUInteger i = 0; i < n; i++) [self nvmtlTrack:rs[i]]; }
- (void)useHeap:(id<MTLHeap>)h { nvmtl_retain_heaps(_cb, &h, 1); }
- (void)useHeaps:(const id<MTLHeap> __unsafe_unretained [])hs count:(NSUInteger)n { nvmtl_retain_heaps(_cb, hs, n); }
- (void)updateFence:(id<MTLFence>)f {}
- (void)waitForFence:(id<MTLFence>)f {}
- (void)insertDebugSignpost:(NSString *)s {}
- (void)pushDebugGroup:(NSString *)s {}
- (void)popDebugGroup {}
- (void)sampleCountersInBuffer:(id<MTLCounterSampleBuffer>)b atSampleIndex:(NSUInteger)i withBarrier:(BOOL)w { nvmtl_sample_counter(_cb, b, i, self, w); }
@end

// <xegfx>
// 2026-11-05 22:49: WindowServer crashed in the memcpy below: it had unmapped the pages behind a no-copy buffer that was
// still alive (135168 bytes, "not in any region"). The same unmapping lost the device on 11-04 and 11-05 (see
// xemesa/hostptr-mesa.patch). A real driver has its own hold on those pages; here a copied buffer only has the address.
// So look before each copy. Once the pages are gone the buffer keeps its last bytes for good, because the address may
// come back as someone else's memory. A copy-back also skips pages it may not write: read-only no-copy buffers are
// exactly the ones that get copied. The check is one system call per region, far less than the copy it guards.
static int nvmtl_host_range_ok(const void *ptr, size_t size, vm_prot_t need)
{
    mach_vm_address_t a = (mach_vm_address_t)(uintptr_t)ptr; const mach_vm_address_t end = a + size;
    while (a < end) {
        mach_vm_address_t ra = a; mach_vm_size_t rs = 0; vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj = MACH_PORT_NULL;
        if (mach_vm_region(mach_task_self(), &ra, &rs, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS) return 0;
        if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
        if (ra > a || (info.protection & need) != need) return 0;
        a = ra + rs;
    }
    return 1;
}
static int nvmtl_host_readable(NVMTLBuffer *b)
{
    if (b->_hostGone) return 0;
    if (nvmtl_host_range_ok(b->_hostPtr, b->_hostLen, VM_PROT_READ)) return 1;
    b->_hostGone = YES;
    static unsigned n; if (n++ < 8 || n % 1000 == 0)
        nvlog("buffer: the caller unmapped the %zu bytes at %p behind a live no-copy buffer; it keeps its last bytes [%u so far]", b->_hostLen, b->_hostPtr, n);
    return 0;
}
// 2026-11-20 14:36: the check above was not enough. WindowServer's main thread freed an 18.7 MB Core Animation buffer
// (CA::Render::Shmem, mach_vm_deallocate) while this queue was in the middle of copying from it: the pages passed the
// check and were gone a moment later. So the copies no longer read through the caller's address at all. The first one
// maps the same pages a second time into our own range (mach_vm_remap, no copy, shared); a later unmap by the caller
// leaves our mapping and its pages in place, so a copy can never fault. The remap is atomic: it either takes the pages
// or fails because they are already gone. Our mapping lives as long as the buffer. Caller writes reach us (same pages).
static int nvmtl_syncin_diff_on(void)
{
    static int on = -1;
    if (on < 0) {
        const char *e = getenv("NVMTL_NO_SYNCIN_DIFF");
        on = !(e && e[0] && e[0] != '0');
    }
    return on;
}
static int nvmtl_host_proven_immutable(const void *ptr, size_t size)
{
    mach_vm_address_t a = (mach_vm_address_t)(uintptr_t)ptr;
    const mach_vm_address_t end = a + size;
    while (a < end) {
        mach_vm_address_t ra = a; mach_vm_size_t rs = 0;
        vm_region_basic_info_data_64_t binfo;
        mach_msg_type_number_t bcnt = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t obj = MACH_PORT_NULL;
        if (mach_vm_region(mach_task_self(), &ra, &rs, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&binfo, &bcnt, &obj) != KERN_SUCCESS) return 0;
        if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
        if (ra > a || (binfo.protection & VM_PROT_WRITE) || (binfo.max_protection & VM_PROT_WRITE)) return 0;
        mach_vm_address_t ea = a; mach_vm_size_t ers = 0;
        vm_region_extended_info_data_t einfo;
        mach_msg_type_number_t ecnt = VM_REGION_EXTENDED_INFO_COUNT;
        obj = MACH_PORT_NULL;
        if (mach_vm_region(mach_task_self(), &ea, &ers, VM_REGION_EXTENDED_INFO, (vm_region_info_t)&einfo, &ecnt, &obj) != KERN_SUCCESS) return 0;
        if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
        if (ea > a || (einfo.share_mode != SM_PRIVATE && einfo.share_mode != SM_COW)) return 0;
        a = (ra + rs < ea + ers) ? (ra + rs) : (ea + ers);
    }
    return 1;
}
static void *nvmtl_host_alias_locked(NVMTLBuffer *b)
{
    if (b->_hostAlias) return (void *)(uintptr_t)b->_hostAlias;
    if (b->_hostGone || b->_hostImmutable || !b->_hostPtr || !b->_hostLen) return NULL;
    if (!b->_rowSource && nvmtl_syncin_diff_on() && nvmtl_host_proven_immutable(b->_hostPtr, b->_hostLen)) {
        b->_hostImmutable = YES;
        return NULL;
    }
    const mach_vm_address_t src = (mach_vm_address_t)(uintptr_t)b->_hostPtr, pg = src & ~(mach_vm_address_t)vm_page_mask;
    const mach_vm_size_t len = ((src + b->_hostLen + vm_page_mask) & ~(mach_vm_address_t)vm_page_mask) - pg;
    mach_vm_address_t a = 0; vm_prot_t cur = 0, max = 0;
    const kern_return_t kr = mach_vm_remap(mach_task_self(), &a, len, 0, VM_FLAGS_ANYWHERE, mach_task_self(), pg, FALSE,
                                           &cur, &max, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS || !(cur & VM_PROT_READ)) {
        if (kr == KERN_SUCCESS) mach_vm_deallocate(mach_task_self(), a, len);
        b->_hostGone = YES;
        static unsigned n; if (n++ < 8 || n % 1000 == 0)
            nvlog("buffer: the %zu bytes at %p behind a live no-copy buffer could not be mapped (%d); it keeps its last bytes [%u so far]", b->_hostLen, b->_hostPtr, kr, n);
        return NULL;
    }
    b->_hostAliasLen = len; b->_hostAliasProt = cur;
    b->_hostAlias = a + (src - pg);
    static unsigned n; if (n++ < 4) nvlog("buffer: %zu caller bytes at %p mapped again at %p for the copies", b->_hostLen, b->_hostPtr, (void *)(uintptr_t)b->_hostAlias);
    return (void *)(uintptr_t)b->_hostAlias;
}
static void nvmtl_host_alias_free(NVMTLBuffer *b)
{
    if (!b) return;
    os_unfair_lock_lock(&b->_hostSyncLock);
    if (b->_syncSnap) { free(b->_syncSnap); b->_syncSnap = NULL; }
    const uint64_t alias = b->_hostAlias;
    const uint64_t aliasLen = b->_hostAliasLen;
    b->_hostAlias = 0; b->_hostAliasLen = 0;
    os_unfair_lock_unlock(&b->_hostSyncLock);
    if (!alias) return;
    mach_vm_deallocate(mach_task_self(), alias & ~(uint64_t)vm_page_mask, aliasLen);
}
// </xegfx>
static void nvmtl_buffer_sync_in(NVMTLBuffer *b)
{
    if (!b) return;
    os_unfair_lock_lock(&b->_hostSyncLock);
    if (!b->_hostPtr || !b->_b.map || !b->_hostLen || b->_hostImmutable) {
        os_unfair_lock_unlock(&b->_hostSyncLock);
        return;
    }
    if (!b->_hostAlias && !nvmtl_host_readable(b)) {
        os_unfair_lock_unlock(&b->_hostSyncLock);
        return;
    }
    char *host = (char *)nvmtl_host_alias_locked(b);   // the caller's bytes through our own mapping (see above)
    if (!host) {
        os_unfair_lock_unlock(&b->_hostSyncLock);
        return;
    }
    const uint64_t t0 = nvmtl_perf_now();
    size_t copied = 0;
    if (!nvmtl_syncin_diff_on()) {
        if (b->_rowSource) {
            for (size_t y = 0; y < b->_rowCount; ++y)
                memcpy((char *)b->_b.map + y * b->_rowGPUPitch, host + y * b->_rowHostPitch, b->_rowBytes);
            copied = b->_rowCount * b->_rowBytes;
        } else {
            memcpy(b->_b.map, host, b->_hostLen);
            copied = b->_hostLen;
        }
    } else if (b->_rowSource) {   // _hostPtr is the source's contents + _rowSourceOff, so row y starts at host + y * pitch
        const size_t snapLen = b->_rowCount * b->_rowBytes;
        if (!b->_syncSnap && snapLen) {
            b->_syncSnap = malloc(snapLen);
            if (b->_syncSnap) {
                for (size_t y = 0; y < b->_rowCount; ++y) {
                    const char *src = host + y * b->_rowHostPitch;
                    memcpy((char *)b->_syncSnap + y * b->_rowBytes, src, b->_rowBytes);
                    memcpy((char *)b->_b.map + y * b->_rowGPUPitch, src, b->_rowBytes);
                }
                os_unfair_lock_unlock(&b->_hostSyncLock);
                nvmtl_perf_note(NVP_SYNCIN, t0, snapLen);
                return;
            }
        }
        for (size_t y = 0; y < b->_rowCount; ++y) {
            char *dst = (char *)b->_b.map + y * b->_rowGPUPitch;
            const char *src = host + y * b->_rowHostPitch;
            char *snap = b->_syncSnap ? (char *)b->_syncSnap + y * b->_rowBytes : NULL;
            if (!snap || memcmp(snap, src, b->_rowBytes) != 0) {
                if (snap) memcpy(snap, src, b->_rowBytes);
                memcpy(dst, src, b->_rowBytes);
                copied += b->_rowBytes;
            }
        }
    } else {
        char *dst = (char *)b->_b.map;
        size_t len = b->_hostLen;
        if (!b->_syncSnap && len) {
            b->_syncSnap = malloc(len);
            if (b->_syncSnap) {
                memcpy(b->_syncSnap, host, len);
                memcpy(dst, host, len);
                os_unfair_lock_unlock(&b->_hostSyncLock);
                nvmtl_perf_note(NVP_SYNCIN, t0, len);
                return;
            }
        }
        char *snap = (char *)b->_syncSnap;
        if (!snap) {
            memcpy(dst, host, len);
            copied = len;
        } else if (memcmp(snap, host, len) != 0) {
            size_t off = 0;
            while (off < len) {
                size_t chunk = len - off > 16384 ? 16384 : len - off;
                if (memcmp(snap + off, host + off, chunk) != 0) {
                    memcpy(snap + off, host + off, chunk);
                    memcpy(dst + off, host + off, chunk);
                    copied += chunk;
                }
                off += chunk;
            }
        }
    }
    os_unfair_lock_unlock(&b->_hostSyncLock);
    nvmtl_perf_note(NVP_SYNCIN, t0, copied);
}

static void nvmtl_buffer_sync_out(NVMTLBuffer *b)
{
    if (b && b->_shadow.map) {
        if (b->_syncOut) { b->_syncOut = 0; __atomic_store_n(&b->_zshadow, 0, __ATOMIC_RELEASE);
            if (nvmtl_vk_copy_buffer(nvmtl_device_queue(), &b->_b, 0, &b->_shadow, 0, b->_b.size)) nvlog("commit: managed sync-out of %zu bytes FAILED", b->_b.size); }
        return;
    }
    if (!b) return;
    os_unfair_lock_lock(&b->_hostSyncLock);
    if (!b->_hostPtr || !b->_b.map || !b->_hostLen) {
        os_unfair_lock_unlock(&b->_hostSyncLock);
        return;
    }
    if (b->_hostGone || (!b->_hostAlias && !nvmtl_host_range_ok(b->_hostPtr, b->_hostLen, VM_PROT_READ | VM_PROT_WRITE))) {
        os_unfair_lock_unlock(&b->_hostSyncLock);
        return;
    }
    char *host = (char *)nvmtl_host_alias_locked(b);
    if (!host || !(b->_hostAliasProt & VM_PROT_WRITE)) {   // read-only caller pages: nothing to copy back into
        os_unfair_lock_unlock(&b->_hostSyncLock);
        return;
    }
    const uint64_t t0 = nvmtl_perf_now();
    size_t copied = 0;
    if (!nvmtl_syncin_diff_on()) {
        if (b->_rowSource) {
            for (size_t y = 0; y < b->_rowCount; ++y)
                memcpy(host + y * b->_rowHostPitch, (char *)b->_b.map + y * b->_rowGPUPitch, b->_rowBytes);
            copied = b->_rowCount * b->_rowBytes;
        } else {
            memcpy(host, b->_b.map, b->_hostLen);
            copied = b->_hostLen;
        }
    } else if (b->_rowSource) {
        for (size_t y = 0; y < b->_rowCount; ++y)
            memcpy(host + y * b->_rowHostPitch, (char *)b->_b.map + y * b->_rowGPUPitch, b->_rowBytes);
        if (b->_syncSnap) free(b->_syncSnap), b->_syncSnap = NULL;
        copied = b->_rowCount * b->_rowBytes;
    } else {
        memcpy(host, b->_b.map, b->_hostLen);
        if (b->_syncSnap) memcpy(b->_syncSnap, host, b->_hostLen);
        copied = b->_hostLen;
    }
    os_unfair_lock_unlock(&b->_hostSyncLock);
    nvmtl_perf_note(NVP_SYNCOUT, t0, copied);
}

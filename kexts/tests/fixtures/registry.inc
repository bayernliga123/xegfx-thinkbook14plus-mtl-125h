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

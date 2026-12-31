#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include "plugin.h"

#define NVMTL_RELEASE 1
#define IOSurfaceRef void *
enum { kIOSurfaceLockAvoidSync = 1 };
static uint32_t raw, increment;
static uint32_t IOSurfaceGetID(void *s) { return 7; }
static uint32_t IOSurfaceGetSeed(void *s) { return raw; }
static int IOSurfaceLock(void *s, int flags, uint32_t *seed) { return 0; }
static int IOSurfaceUnlock(void *s, int flags, uint32_t *seed) {
    raw += increment;
    *seed = raw;
    return 0;
}
#include "registry.inc"

static void bump(id wrapper, uint32_t delta) {
    struct { void *_surf; } texture = {(__bridge void *)wrapper}, *r = &texture;
    BOOL bumpSeed = YES;
    uint32_t seed = 0;
    increment = delta;
#include "bump.inc"
}

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %d %s\n", __LINE__, #x); return 1; } } while (0)
int main(void) {
    uint32_t sampled, cpu;
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) NSObject *a = [NSObject new], *b = [NSObject new];
        nvmtl_track_surface((__bridge void *)a);
        nvmtl_track_surface((__bridge void *)b);
        bump(a, 1);
        CHECK(nvmtl_ws_cpu_seed(7, &sampled, &cpu) && sampled == 1 && cpu == 0);
        bump(b, 2); // An intervening CPU write makes this increment ambiguous.
        CHECK(nvmtl_ws_cpu_seed(7, &sampled, &cpu) && sampled == 3 && cpu == 2);
        bump(a, 0);
        CHECK(!nvmtl_ws_cpu_seed(7, &sampled, &cpu));
        bump(b, 1);
        CHECK(!nvmtl_ws_cpu_seed(7, &sampled, &cpu));
    }
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) NSObject *fresh = [NSObject new];
        nvmtl_track_surface((__bridge void *)fresh);
        bump(fresh, 1);
        CHECK(nvmtl_ws_cpu_seed(7, &sampled, &cpu) && sampled == 5 && cpu == 4);
    }
}

// lockjobs_test.cpp [case]: see lockjobs_test.py. The .inc files are cut from the kext, jobs.h is xeflip_lock_jobs.h.
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stddef.h>
#include <sys/wait.h>
#include <unistd.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <map>
#include <memory>
#include <functional>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>
#define NMX_XEGFX 1
#define APPLE_KEXT_OVERRIDE override
typedef int SInt32; typedef long long SInt64; typedef void *event_t; typedef int IOReturn; typedef void *task_t; typedef const void *thread_t; typedef void *proc_t;
enum { kIOReturnSuccess = 0, kIOReturnBadArgument = 1, kIOReturnNoMemory = 2, kMicrosecondScale = 1000, THREAD_UNINT = 0 };

// ---- kernel ----
static std::atomic<uint64_t> skew{0};   // the clock of the model can jump
static uint64_t mach_absolute_time() { return (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count() + skew; }
static void absolutetime_to_nanoseconds(uint64_t a, uint64_t *n) { *n = a; }
static void clock_interval_to_deadline(uint32_t i, uint32_t s, uint64_t *d) { *d = mach_absolute_time() + (uint64_t)i * s; }
struct IOLock { std::mutex m; std::condition_variable c; uint64_t wakes = 0; };
static IOLock *IOLockAlloc() { return new IOLock; }
static void IOLockFree(IOLock *l) { delete l; }
static void IOLockLock(IOLock *l) { l->m.lock(); }
static void IOLockUnlock(IOLock *l) { l->m.unlock(); }
static bool IOLockTryLock(IOLock *l) { return l->m.try_lock(); }
static void IOLockWakeup(IOLock *l, event_t, bool) { l->wakes++; l->c.notify_all(); }
static void IOLockSleepDeadline(IOLock *l, event_t, uint64_t end, int)
{
    std::unique_lock<std::mutex> u(l->m, std::adopt_lock);
    const uint64_t before = l->wakes;
    while (l->wakes == before && mach_absolute_time() < end) l->c.wait_for(u, std::chrono::microseconds(300));
    u.release();
}
static bool OSCompareAndSwapPtr(void *a, void *b, void *volatile *p) { return __sync_bool_compare_and_swap(p, a, b); }
static SInt64 OSAddAtomic64(SInt64 v, volatile SInt64 *p) { return __atomic_fetch_add(p, v, __ATOMIC_RELAXED); }
static void OSIncrementAtomic(volatile SInt32 *p) { __atomic_fetch_add(p, 1, __ATOMIC_RELAXED); }
static void OSDecrementAtomic(volatile SInt32 *p) { __atomic_fetch_sub(p, 1, __ATOMIC_RELAXED); }
static std::atomic<int> lines{0};
#define ALOG(...) (lines++, printf("  log: " __VA_ARGS__), printf("\n"))
static thread_local const char *self = "app";
static void proc_selfname(char *b, int n) { snprintf(b, (size_t)n, "%s", self); }
static thread_local bool dying = false;
static proc_t current_proc() { return nullptr; }
static int proc_exiting(proc_t) { return dying; }
static thread_local char me;
static thread_t current_thread() { return &me; }
static task_t current_task() { return nullptr; }
struct Request { int *newptr; };
#define SYSCTL_HANDLER_ARGS (void *oidp, void *arg1, int, Request *req)
static int sysctl_handle_int(void *, int *v, int, Request *req) { *v = *req->newptr; return 0; }

// ---- the parts of the kext that are not under test ----
#include "xeflip_foreign_sync.h"
#include "jobs.h"
struct IOExternalMethodArguments { const uint64_t *scalarInput; uint32_t scalarInputCount; uint64_t *scalarOutput; uint32_t scalarOutputCount; };
static int gForeignSurfOn = 1, gForeignSurfStaleMs = 200, gDisplayModeChanging, gForeignSurfWaitMaxUs;
static uint32_t gXfSleeping, gXeSystemSleeping, gDisplayModeEpoch, gHdmiCopySid;
static volatile uint32_t gForeignSurfActive;
static XfForeignSurfTable gForeignTable;
static IOLock *gForeignSurfLock = new IOLock;
static SInt64 gCntForeignSurfMarks, gCntForeignSurfWaits, gCntForeignSurfWaitUs, gCntForeignSurfTimeouts, gCntForeignSurfExpired, gCntForeignSurfCapDrop, gCntForeignSurfDeadlocks;
static IOLock *xfForeignLock() { return gForeignSurfLock; }
static uint32_t nvXeHeadFrameUs(unsigned head) { return head == 3 ? 16667 : 11111; }
static uint64_t nvXeUs(uint64_t t0) { return (mach_absolute_time() - t0) / 1000u; }
static void nvXeGtOnForeignWait(int) {}
static bool nvrm_uid_privileged(uint32_t) { return false; }
static uint32_t kauth_getuid() { return 501; }
static void nvXeAccelWillSleep(void *, const char *) {}
static void nvXeLockJobsDrop(uint64_t client);

// ---- IOKit objects, with the fields at the offsets that the kext reads ----
#define OSDynamicCast(T, p) dynamic_cast<T *>(p)
static std::atomic<int> objects{0}, unlockedCounts{0};
struct OSObject {
    std::atomic<int> refs{1};
    OSObject() { objects++; }
    virtual ~OSObject() { objects--; }
    virtual void retain() { refs++; }
    virtual void release() { if (--refs == 0) delete this; }
};
struct OSDictionary : OSObject {};
struct IOService : OSObject {
    static OSDictionary *serviceMatching(const char *) { return new OSDictionary; }
    static IOService *waitForMatchingService(OSDictionary *, uint64_t) { static IOService root; root.retain(); return &root; }
};
static void _ZN22IOGraphicsAccelerator29lock_busyEv(void *) {}
static void _ZN22IOGraphicsAccelerator211unlock_busyEv(void *) {}
struct IOGraphicsAccelerator2 {
    virtual void acceleratorDidLock(const char *, int) {}
    virtual void acceleratorWillUnlock(const char *, int) {}
    unsigned char pad[0x80]{};
    IOLock *lock = new IOLock;
    SInt32 busy = 0;
    unsigned char pad2[0x178 - 0x94]{};
    uint32_t id = 0x1234;
};
static thread_t gAccelLockOwner;
struct NVAccel : IOGraphicsAccelerator2 {
#include "callbacks.inc"
};
static NVAccel accel;
struct NVAccelRef { NVAccel *p = &accel; };
struct IOAccelEvent {} event_;
// The family counts resources without atomics and takes the last one out of a list of the accelerator: only with its lock.
struct IOAccelResource2 : OSObject {
    void counted() { if (__atomic_load_n(&gAccelLockOwner, __ATOMIC_RELAXED) != current_thread()) unlockedCounts++; }
    void retain() override { counted(); OSObject::retain(); }
    void release() override { counted(); OSObject::release(); }
    uint32_t flags = 0, unused = 0;
    unsigned char type = 0xc0, pad[27]{};
    unsigned short *valid = bits, bits[8]{};
    unsigned char pad2[0xe0 - 0x48]{};
    void *cache = nullptr;
    virtual IOAccelEvent *gartEvent() { return &event_; }
};
struct NVResource : IOAccelResource2 { IOAccelEvent *gartEvent() override; };
struct Surface;
struct Cache : OSObject {
    Surface *surface;
    void *accel;
    OSObject *resource = nullptr;
    bool orphan = false, mayBeOrphan = false;
    void release() override;
};
// IOSurface 393.5.11 as far as a lock is concerned
struct Surface : OSObject {
    uint32_t sid = 0;
    std::mutex m;
    std::condition_variable c;
    unsigned char pad[0x228 - 0x80]{};
    std::atomic<uint32_t> readers{0}, writers{0};
    int syncing = 0;
    Cache *current = nullptr;
    std::vector<Cache *> caches;
    std::atomic<uint32_t> seed{0};
    uint32_t unlockSeed = 0;
    int clients = 1;                    // programs that have it open
    int misused = 0;                    // made current while the CPU had it locked for writing: the kernel logs an error
    std::atomic<int> picture{0};        // what the GPU has drawn
    std::mutex *lock() { return &m; }
    void forget(Cache *c)
    {
        if (current == c) current = nullptr;
        for (size_t i = 0; i < caches.size(); i++) if (caches[i] == c) { caches.erase(caches.begin() + (long)i); break; }
    }
};
void Cache::release()
{
    Surface *s = surface;
    s->retain();
    std::unique_lock<std::mutex> u(s->m);
    if (mayBeOrphan && !orphan && s->clients && refs == 1) {    // the surface keeps a complete cache while a program has it open
        orphan = true;
        s->release();
    } else if (--refs == 0) {                                   // free()
        if (resource) { ((IOAccelResource2 *)resource)->cache = nullptr; resource->release(); }
        if (!orphan) { s->forget(this); s->release(); }
        delete this;
    }
    u.unlock();
    s->release();
}
static std::mutex surfacesLock;
static std::map<uint32_t, Surface *> surfaces;
static Surface *surface(uint32_t sid)
{
    std::lock_guard<std::mutex> g(surfacesLock);
    Surface *&s = surfaces[sid];
    if (!s) { s = new Surface; s->sid = sid; }
    return s;
}
static void _ZN9IOSurface12clientRetainEv(void *p) { std::lock_guard<std::mutex> g(((Surface *)p)->m); ((Surface *)p)->clients++; }
static bool _ZN9IOSurface13clientReleaseEv(void *p) { std::lock_guard<std::mutex> g(((Surface *)p)->m); return !--((Surface *)p)->clients; }
static void accelRelease(Cache *c);
static void _ZN9IOSurface28prune_orphaned_device_cachesEv(void *p)
{
    Surface *s = (Surface *)p;
    std::vector<Cache *> gone;
    {
        std::lock_guard<std::mutex> g(s->m);
        for (Cache *c : s->caches) if (c->orphan) gone.push_back(c);
        for (Cache *c : gone) s->forget(c);
    }
    for (Cache *c : gone) accelRelease(c);
}
static void closeSurface(uint32_t sid)         // IOSurfaceClient::free() of the only program
{
    Surface *s;
    {
        std::lock_guard<std::mutex> g(surfacesLock);
        s = surfaces[sid];
        surfaces.erase(sid);
    }
    if (_ZN9IOSurface13clientReleaseEv(s)) _ZN9IOSurface28prune_orphaned_device_cachesEv(s);
    s->release();
}
static void *_ZN13IOSurfaceRoot13lookupSurfaceEjP4task(void *, uint32_t sid, task_t)
{
    std::lock_guard<std::mutex> g(surfacesLock);
    const auto i = surfaces.find(sid);
    if (i == surfaces.end()) return nullptr;
    i->second->retain();
    return i->second;
}
static uint32_t _ZNK9IOSurface12getSurfaceIDEv(void *s) { return ((Surface *)s)->sid; }
static void *_ZN9IOSurface25deviceCacheForAcceleratorEPvjj(void *p, void *a, unsigned id, unsigned plane)
{
    Surface *s = (Surface *)p;
    std::lock_guard<std::mutex> g(s->m);
    assert(id == accel.id && plane == 0);
    for (Cache *c : s->caches) if (c->accel == a) {
        if (c->orphan) s->retain(); else c->retain();
        c->orphan = false;
        return c;
    }
    Cache *c = new Cache;
    s->retain();
    c->surface = s;
    c->accel = a;
    s->caches.push_back(c);
    return c;
}
static void *_ZN22IOGraphicsAccelerator223deviceCacheForIOSurfaceEP9IOSurfacej(void *a, void *p, unsigned plane)
{
    assert(gAccelLockOwner == current_thread());
    Cache *c = (Cache *)_ZN9IOSurface25deviceCacheForAcceleratorEPvjj(p, a, accel.id, plane);
    c->mayBeOrphan = true;
    if (!c->resource) {
        NVResource *r = new NVResource;
        r->cache = c;
        __atomic_store_n(&c->resource, (OSObject *)r, __ATOMIC_RELEASE);
    }
    return c;
}
static std::function<void()> onNew;     // what another thread does meanwhile, once
static void _ZN20IOSurfaceDeviceCache10setCurrentEv(void *p)
{
    if (onNew) std::exchange(onNew, nullptr)();
    Cache *c = (Cache *)p;
    Surface *s = c->surface;
    std::lock_guard<std::mutex> g(s->m);
    if (s->current && s->current != c) return;
    if (s->seed != s->unlockSeed) s->misused++;
    s->seed++;
    s->unlockSeed++;
    s->current = c;
}

#include "settings.inc"
#include "period.inc"
#include "family.inc"
#include "selector.inc"
#include "root.inc"
#include "cache.inc"
#include "event.inc"
#include "sleep.inc"

enum { ReadOnly = 1, AvoidSync = 2, CannotLock = (int)0xe00002cc };
static void ask(Cache *c) { if (c->resource) ((IOAccelResource2 *)c->resource)->gartEvent(); }
static void accelRelease(Cache *c) { nvFamLock(&accel, false); c->release(); nvFamUnlock(&accel); }
static void pageOff(Cache *c)
{
    nvFamLock(&accel, false);
    if (c->resource) { c->resource->retain(); c->resource->release(); }
    nvFamUnlock(&accel);
}
static int lockSurface(Surface *s, int options, uint32_t *seed)
{
    std::unique_lock<std::mutex> u(s->m);
    const bool write = !(options & ReadOnly);
    if ((options & AvoidSync) && s->current) return CannotLock;
    (write ? s->writers : s->readers)++;
    s->c.wait(u, [&] { return !s->syncing; });
    if (Cache *c = s->current) {
        c->retain();
        s->current = nullptr;
        s->syncing++;
        u.unlock();
        pageOff(c);
        ask(c);
        accelRelease(c);
        u.lock();
        s->syncing--;
        s->c.notify_all();
    } else if (write && !s->caches.empty()) {
        const std::vector<Cache *> all = s->caches;
        for (Cache *c : all) c->retain();
        u.unlock();
        for (Cache *c : all) { ask(c); accelRelease(c); }
        u.lock();
    }
    if (write) s->seed++;
    *seed = s->seed;
    return 0;
}
static void unlockSurface(Surface *s, int options)
{
    std::lock_guard<std::mutex> g(s->m);
    if (options & ReadOnly) s->readers--;
    else { s->writers--; s->unlockSeed++; }
}

// ---- the test ----
static const char *caseName;
static void check(bool ok, const char *what)
{
    printf("%s %s: %s\n", ok ? "PASS" : "FAIL", caseName, what);
    fflush(stdout);
    if (!ok) _exit(1);      // some thread may wait for ever
}
template <class F> static bool soon(F f)
{
    const auto end = std::chrono::steady_clock::now() + std::chrono::milliseconds(1500);    // well before the limit of a wait
    do { if (f()) return true; std::this_thread::sleep_for(std::chrono::microseconds(500)); } while (std::chrono::steady_clock::now() < end);
    return f();
}
static uint32_t locked(const uint32_t *p) { IOLock *l = xfLockJobsLock(); IOLockLock(l); const uint32_t v = *p; IOLockUnlock(l); return v; }
static uint64_t call(uint64_t client, uint32_t op, const std::vector<uint32_t> &sids, uint32_t writes = 0, uint32_t job = 0)
{
    uint64_t in[15] = { op | (uint64_t)sids.size() << 8 | (uint64_t)writes << 16 | (uint64_t)job << 32 }, out = 99;
    for (size_t k = 0; k < sids.size(); k++) in[1 + k / 2] |= (uint64_t)sids[k] << (k % 2 ? 32 : 0);
    IOExternalMethodArguments a = { in, (uint32_t)(1 + (sids.size() + 1) / 2), &out, 1 };
    assert(!nvXeForeignSurfCtl(&a, client, client));
    return out;
}
struct Job {                // what the driver does around a submission
    uint64_t client;
    std::vector<uint32_t> written;
    uint32_t handle;
    Job(uint64_t client, std::vector<uint32_t> written, std::vector<uint32_t> read = {}) : client(client), written(written)
    {
        std::vector<uint32_t> all = written;
        all.insert(all.end(), read.begin(), read.end());
        for (uint32_t s : all) surface(s);
        handle = (uint32_t)call(client, XF_FOREIGN_OP_JOB_START, all, (uint32_t)written.size());
    }
    uint32_t end()          // the GPU has finished
    {
        for (uint32_t s : written) surface(s)->picture++;
        return (uint32_t)call(client, XF_FOREIGN_OP_JOB_END, written, 0, handle);
    }
};
struct Locker {
    std::atomic<bool> back{false};
    int picture = -1, rc = -1;
    uint32_t seed = 0;
    std::thread t;
    Locker(Surface *s, int options = ReadOnly, const char *name = "app", bool dies = false) : t([=] {
        self = name;
        dying = dies;
        rc = lockSurface(s, options, &seed);
        picture = s->picture;
        if (!rc) unlockSurface(s, options);
        back = true;
    }) {}
    ~Locker() { t.join(); }
    bool returns() { return soon([&] { return back.load(); }); }
};
static bool waiting(uint32_t n = 1) { return soon([&] { return locked(&gLockJobs.waiters) == n; }); }
static void setSwitch(int v) { Request r{&v}; assert(!nvlock_wait_sysctl(nullptr, nullptr, 0, &r)); }
static bool offered() { uint64_t in = XF_FOREIGN_OP_PROBE | XF_FOREIGN_FLAG_READ_ONLY, out = 0; IOExternalMethodArguments a{&in, 1, &out, 1}; assert(!nvXeForeignSurfCtl(&a, 7, 7)); return out & XF_FOREIGN_CAP_LOCK_JOBS; }
static void later(uint64_t ns) { skew += ns; }

static void testScheduled()
{
    Surface *s = surface(10);
    Job j(7, {10});
    check(j.handle != 0, "a job is taken");
    Locker l(s);
    check(waiting() && !l.back, "a lock for reading waits for a job that writes");
    j.end();
    check(l.returns() && l.picture == 1, "and returns the finished picture");
    Locker w(s, 0);
    check(w.returns(), "no wait without a job");
    check(gCntLockWaits == 1 && gCntLockWaitUs > 0 && gCntLockWaitMaxUs == gCntLockWaitUs && !gLockJobsUsed, "counters");
}
static void testTwo()
{
    Job a(7, {10}), b(7, {10});
    Locker l(surface(10));
    check(waiting(), "waits");
    a.end();
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
    check(!l.back, "still waits after the first of two jobs");
    b.end();
    check(l.returns() && l.picture == 2, "returns after the second");
}
static void testLater()
{
    Job a(7, {10});
    Locker l(surface(10));
    check(waiting(), "waits for the job that was there");
    Job b(7, {10});     // for example held back until the program is told that `a` is done
    a.end();
    check(l.returns() && l.picture == 1, "but not for one that comes later");
    Locker second(surface(10));
    check(waiting() && !second.back, "a later lock waits for that one");
    b.end();
    check(second.returns() && second.picture == 2, "and sees it");
}
static void testWrite()
{
    Job j(7, {}, {10});
    Locker l(surface(10), 0);
    check(waiting() && !l.back, "a lock for writing waits for a job that reads");
    j.end();
    check(l.returns(), "and returns after it");
    Job w(7, {10});
    Locker l2(surface(10), 0);
    check(waiting() && !l2.back, "and for a job that writes");
    w.end();
    check(l2.returns() && !surface(10)->misused, "and returns after that");
}
static void testRead()
{
    Job w(7, {10});
    w.end();
    Job r(7, {}, {10});
    Locker l(surface(10));
    check(l.returns(), "a lock for reading does not wait for a job that reads");
    r.end();
}
static void testMany()
{
    std::vector<uint32_t> w, r, same;
    for (uint32_t i = 0; i < 20; i++) (i < 9 ? w : r).push_back(100 + i);
    Job big(7, w, r);
    surface(10), surface(11);
    const uint32_t more = (uint32_t)call(7, XF_FOREIGN_OP_JOB_START, {10, 11}, 1, big.handle);
    check(big.handle && more == big.handle && gLockJobsUsed == 22, "20 surfaces and two more in one job");
    Locker l(surface(108)), l2(surface(119), 0), l3(surface(10));
    check(waiting(3), "all of them make a lock wait");
    big.end();
    check(l.returns() && l2.returns() && l3.returns() && !gLockJobsUsed && !gLockJobs.used, "one end is the end of all");
    for (uint32_t i = 1000; same.size() < 3; i++) if (xfJobsBucket(&gLockJobs, i) == xfJobsBucket(&gLockJobs, 1000)) same.push_back(i);
    Job a(7, {same[0]}), b(7, {same[1]}), c(7, {same[2]});
    b.end();
    Locker la(surface(same[0])), lc(surface(same[2]));
    check(waiting(2), "surfaces that share a bucket stay apart");
    a.end();
    c.end();
    check(la.returns() && lc.returns() && !gLockJobs.used, "and end one by one");
}
static void testSeed()
{
    Surface *s = surface(10);
    uint32_t before = s->seed;
    Job j(7, {10}, {11});
    check(s->seed == before + 1 && surface(11)->seed == 0, "the start changes the seed of what is written, not of what is read");
    Locker l(s);
    check(waiting(), "waits");
    check(j.end() == ((1u << 31) | 1u) && s->seed == before + 2, "the end changes it again");
    check(l.returns() && l.seed == s->seed && s->seed == s->unlockSeed && !s->misused, "the lock returns the last one");
}
static void testSecond()
{
    Surface *s = surface(10);
    Job j(7, {10});
    Locker a(s);
    check(waiting(), "waits");
    Locker b(s);
    check(soon([&] { return s->readers == 2; }) && !b.back, "a second lock stands behind the first");
    j.end();
    check(a.returns() && b.returns() && a.picture == 1 && b.picture == 1, "both see the finished picture");
}
static void testAvoid()
{
    Job j(7, {10});
    uint32_t seed;
    check(lockSurface(surface(10), AvoidSync, &seed) == CannotLock, "a lock that must not wait is refused while the GPU draws");
    j.end();
    check(lockSurface(surface(10), AvoidSync, &seed) == CannotLock, "and until somebody has locked the new picture");
}
static void testBusy()
{
    Job first(7, {10}, {11});
    first.end();
    nvFamLock(&accel, false);       // a flip that waits for the GPU
    std::atomic<bool> done{false};
    std::thread t([&] { Job j(7, {10}, {11}); j.end(); done = true; });
    check(soon([&] { return done.load(); }), "jobs start and end while somebody holds the accelerator lock");
    nvFamUnlock(&accel);
    t.join();
}
static void testWindow()
{
    Job j(7, {10});
    Locker w(surface(10), ReadOnly, "WindowServer");
    check(w.returns() && w.picture == 0 && !gCntLockLost && gCntLockWaits == 1, "WindowServer does not miss a refresh");
    Locker again(surface(10), ReadOnly, "WindowServer");
    check(again.returns() && gCntLockWaits == 1, "and waits once for a job, not in every frame");
    j.end();
    Locker l(surface(10));
    check(l.returns() && l.picture == 1, "the end of the job makes every lock ask again");
    Job two(7, {10, 11});
    const auto waits = gCntLockWaits;
    Locker first(surface(10), ReadOnly, "WindowServer");
    check(first.returns() && gCntLockWaits == waits + 1, "a job with two surfaces: one wait");
    Locker second(surface(11), ReadOnly, "WindowServer");
    check(second.returns() && gCntLockWaits == waits + 1, "and none for its second surface");
    two.end();
}
static void testServer()
{
    self = "WindowServer";
    Job j(9, {10});
    check(!j.handle && !gLockJobs.used, "WindowServer's own jobs are not in the list");
    self = "app";
}
static void testDestroyed()
{
    Surface *s = surface(10);
    Job j(7, {10});
    Cache *c = s->caches[0];
    std::atomic<bool> done{false};
    std::thread t([&] { ask(c); done = true; });
    check(soon([&] { return done.load(); }), "a surface that goes away waits for nobody");
    j.end();
    t.join();
}
static void testAccelerator()
{
    Surface *s = surface(10);
    Job j(7, {10});
    std::atomic<bool> done{false};
    std::thread t([&] { s->readers++; nvFamLock(&accel, false); ask(s->caches[0]); nvFamUnlock(&accel); s->readers--; done = true; });
    check(soon([&] { return done.load(); }), "nobody waits with the accelerator lock");
    j.end();
    t.join();
}
static void testExiting()
{
    Job j(7, {10});
    Locker l(surface(10), ReadOnly, "app", true);
    check(l.returns(), "a program that ends does not wait");
    j.end();
}
static void testLimit()
{
    Job j(7, {10}), behind(7, {10});    // nobody ends them
    Locker l(surface(10));
    check(waiting() && !lines, "waits");
    later(XF_JOBS_LIMIT_NS);
    check(l.returns() && gCntLockWaitLimit == 1, "until the limit");
    check(gCntLockLost == 1 && lines == 1, "one line in the log");
    Locker next(surface(10));
    check(next.returns(), "no later lock waits for this job, nor for the one behind it");
    check(gLockWait && offered(), "one lost job changes nothing else");
}
static void testSlow()
{
    for (int i = 0; i < 5; i++) {
        Job j(7, {10});
        Locker l(surface(10));
        check(waiting(), "waits");
        later(XF_JOBS_LIMIT_NS);
        check(l.returns() && gCntLockLost == 1, "limit");
        j.end();
        check(!gCntLockLost && !gLockJobs.overdue && !gLockJobs.used, "the end came after all");
    }
    check(gLockWait == 1, "slow jobs do not switch the waiting off");
}
static void lose(uint32_t sid)  // the end of the job on this surface does not come
{
    IOLockLock(gLockJobsLock);
    nvXeLockJobLost(gLockJobsLock, xfJobsBlocking(&gLockJobs, sid, ~0ull, 1, 0), mach_absolute_time());
    IOLockUnlock(gLockJobsLock);
}
static void testThird()
{
    std::vector<std::unique_ptr<Job>> jobs;
    for (uint32_t i = 0; i < 4; i++) jobs.emplace_back(new Job(7, {10 + i}));
    Job b(8, {20});
    Locker own(surface(13)), other(surface(20));
    check(waiting(2), "wait");
    for (uint32_t i = 0; i < 3; i++) { check(!own.back, "goes on waiting"); lose(10 + i); }
    check(own.returns() && lines == 3 && gCntLockLost == 3, "after the third lost job nobody waits for this program");
    check(!other.back && gLockWait == 1 && offered(), "but still for the others");
    check(!Job(7, {14}).handle, "it gets no new job in");
    jobs[0]->end();
    Job again(7, {14});
    check(gCntLockLost == 2 && again.handle, "one end came after all: it does again");
    b.end();
    check(other.returns(), "the others work");
    nvXeForeignSurfClientClose(7);
    check(!gLockJobs.used && !gLockJobs.overdue && !gLockJobsUsed, "a closed client leaves nothing behind");
}
static void testGiveUp()
{
    std::vector<std::unique_ptr<Job>> jobs;
    Job last(4, {13});
    Locker other(surface(13));
    check(waiting(), "waits");
    for (uint32_t i = 0; i < 9; i++) {
        check(gLockWait == 1 && offered() && !other.back, "on");
        jobs.emplace_back(new Job(1 + i / 3, {20 + i}));
        lose(20 + i);
    }
    check(!gLockWait && !offered() && lines == 9, "three programs with three lost jobs each switch the waiting off");
    check(other.returns(), "whoever waits goes on");
    check(gCntLockLost == 9 && !gLockJobs.used && !gLockJobsUsed, "the counters stay, the list is empty");
    Job j(7, {10});
    check(!j.handle && !j.end() && !last.end(), "the driver is told to do without");
    Locker l(surface(10));
    check(l.returns(), "no lock waits any more");
}
static void testForgotten()
{
    Job lost(7, {10});
    later(XF_JOBS_LIMIT_NS + 1);
    for (int i = 0; i < 8; i++) { Job j(8, {20}); j.end(); }
    check(!gCntLockLost, "a job may take longer than the limit when nobody waits");
    later(XF_JOBS_DEAD_NS);
    for (int i = 0; i < 8; i++) { Job j(8, {20}); j.end(); }
    check(gCntLockLost == 1 && lines == 1, "a job that nobody ended is found without a waiter");
    Locker l(surface(10));
    check(l.returns(), "and holds nobody");
    Job old(7, {30});
    later(XF_JOBS_DEAD_NS + 1);
    Locker l2(surface(30));
    check(l2.returns() && gCntLockLost == 2, "the first lock that meets one does not wait for it");
}
static void testBehind()
{
    Job a(7, {10}), behind(7, {10});
    Locker l(surface(10));
    check(waiting(), "waits");
    later(XF_JOBS_LIMIT_NS);
    check(l.returns() && gCntLockLost == 1, "limit");
    later(XF_JOBS_DEAD_NS);
    for (int i = 0; i < 8; i++) { Job j(8, {20}); j.end(); }
    check(gCntLockLost == 2 && gLockJobs.used == 2, "the job behind a lost one is not forgotten either");
}
static void testOnce()
{
    Job a(7, {10, 11, 12});
    Locker l(surface(10));
    check(waiting(), "waits");
    later(XF_JOBS_LIMIT_NS);
    check(l.returns() && gLockJobs.overdue == 1, "limit");
    check(!call(7, XF_FOREIGN_OP_JOB_START, {10}, 1, a.handle), "a lost job takes no more surfaces");
    later(XF_JOBS_DEAD_NS);
    for (int i = 0; i < 8; i++) { Job j(8, {20}); j.end(); }
    check(gLockJobs.overdue == 1 && gCntLockLost == 1, "a job with several surfaces counts once");
    a.end();
    check(!gLockJobs.overdue && !gCntLockLost && !gLockJobs.used, "and is gone with its end");
}
static void moment() { std::this_thread::sleep_for(std::chrono::milliseconds(20)); }
static void testPrepare()
{
    surface(10), surface(11);
    std::unique_ptr<Job> j;
    std::atomic<bool> done{false};
    nvFamLock(&accel, false);       // a flip waits for the GPU
    std::thread t([&] { j.reset(new Job(7, {10})); });
    moment();
    check(!locked(&gLockJobs.used), "a start that waits for the accelerator has nothing in the list yet");
    nvFamUnlock(&accel);
    t.join();
    check(j->handle && gLockJobs.used == 1, "then it has");
    nvFamLock(&accel, false);
    std::thread e([&] { call(7, XF_FOREIGN_OP_JOB_END, {10, 11}, 0, j->handle); done = true; });
    check(soon([&] { return done.load(); }) && !gLockJobs.used, "an end never waits for the accelerator");
    nvFamUnlock(&accel);
    e.join();
}
static void testMeanwhile()
{
    surface(10);
    std::unique_ptr<Job> j;
    nvFamLock(&accel, false);
    std::thread t([&] { j.reset(new Job(7, {10})); });
    moment();
    sleepCall();
    nvFamUnlock(&accel);
    t.join();
    check(!j->handle && !gLockJobs.used, "no job comes in after sleep has emptied the list");
}
static void testForeign()
{
    surface(10), surface(11);
    const uint32_t h = (uint32_t)call(7, XF_FOREIGN_OP_JOB_START, {10, 999, 11}, 2);
    check(h && gLockJobs.used == 2 && gCntLockRefused == 1, "a surface that the program cannot open is not in the list");
    Locker r(surface(11)), l(surface(10));
    check(r.returns() && waiting() && !l.back, "the others keep what they are, written or read");
    call(7, XF_FOREIGN_OP_JOB_END, {10}, 0, h);
    check(l.returns(), "works");
}
static void testNameless()
{
    surface(10), surface(11);
    uint64_t in[3] = { XF_FOREIGN_OP_JOB_START | 3u << 8 | 1u << 16, 10ull << 32, 11ull }, out = 99;   // no name, 10, 11: one is written
    IOExternalMethodArguments a = { in, 3, &out, 1 };
    check(nvXeForeignSurfCtl(&a, 7, 7) && !gLockJobs.used, "a surface without a name does not make a read one a written one");
}
static void testHeld()
{
    Surface *s = surface(10);
    Job j(7, {10});
    OSObject *r = s->caches[0]->resource;
    const int resourceRefs = r->refs;
    Locker l(s);
    check(waiting() && r->refs == resourceRefs, "a wait leaves the count of the resource alone");
    j.end();
    check(l.returns() && r->refs == resourceRefs, "so does its end");
}
// The program closes the surface while its jobs start and end: the last one cleans up, with the accelerator lock.
static void testClosed()
{
    { Job warm(7, {10}); warm.end(); }      // what exists once for all
    const int before = objects;
    for (uint32_t k = 0; k < 300; k++) {
        const uint32_t sid = 100 + k;
        surface(sid);
        std::atomic<int> ready{0};
        uint32_t h = 0;
        if (k % 3) h = (uint32_t)call(7, XF_FOREIGN_OP_JOB_START, {sid}, 1);
        const auto go = [&] { ready++; while (ready < 2) ; };
        std::thread t([&] { go(); if (k % 2) std::this_thread::yield(); closeSurface(sid); });
        go();
        if (!h) h = (uint32_t)call(7, XF_FOREIGN_OP_JOB_START, {sid}, 1);
        if (h) call(7, XF_FOREIGN_OP_JOB_END, {sid}, 0, h);
        t.join();
    }
    check(objects == before, "surfaces, caches and resources are all gone");
    check(!gLockJobs.used, "and no job is left");
    // the same, step by step: closed between the start of the work on the cache and its end
    surface(50);
    { Job j(7, {50}); j.end(); }
    struct XfLockSurf s;
    check(nvXeLockCache(50, true, &s), "a surface that is open");
    closeSurface(50);
    nvXeLockCacheNew(&s);
    nvXeLockCacheDone(&s);
    check(objects == before, "closed in between: gone as well");
}
// IOSurfaceLock() keeps the client of the program while it waits, IOSurfaceBindAccel() only the surface: closed during the wait.
static void testGone()
{
    Surface *s = surface(10);
    s->retain();
    Job j(7, {10});
    Cache *c = s->caches[0];
    c->retain();                // IOSurface::synchronize_device_caches()
    s->current = nullptr;
    s->readers++;
    closeSurface(10);
    self = "WindowServer";      // gives up after a frame, and the job still runs
    ask(c);
    self = "app";
    check(gCntLockWaits == 1, "waits although the surface is closed meanwhile");
    check(!s->current, "and the surface does not get back a cache that it has let go of");
    accelRelease(c);
    s->readers--;
    s->release();
    j.end();
}
static void testFirst()
{
    Job j(7, {10, 11});
    nvFamLock(&accel, false);           // a flip waits for the GPU
    onNew = [] { closeSurface(10); };   // the program closes a surface while its job ends: the end has to clean up
    std::thread t([&] { j.end(); });
    check(soon([&] { return !locked(&gLockJobs.used); }), "a job leaves the list before its end waits for the accelerator");
    nvFamUnlock(&accel);
    t.join();
}
static void testClient()
{
    Job a(7, {10}), b(7, {11}, {12}), c(8, {13});
    Locker l(surface(10)), other(surface(13));
    check(waiting(2), "wait");
    nvXeForeignSurfClientClose(7);
    check(l.returns() && gLockJobs.used == 1 && gLockJobsUsed == 1, "the jobs of a program end with it");
    check(!other.back, "those of another program do not");
    c.end();
    check(other.returns() && !gCntLockLost, "no job counts as lost");
}
static void testSleep()
{
    for (int i = 0; i < 2; i++) {
        Job a(7, {10}), b(8, {11});
        Locker l(surface(10));
        check(waiting(), "waits");
        if (i) sleepCall(); else sleepMessage(nullptr);
        check(l.returns() && !gLockJobs.used && !gLockJobsUsed, "sleep ends all waits and empties the list");
        Job none(7, {10});
        check(!none.handle, "no job is taken while the machine goes to sleep");
        gXeSystemSleeping = 0;
        Job next(7, {10});
        a.end();
        Locker l2(surface(10));
        check(next.handle && waiting() && !l2.back, "a late end from before the sleep does not touch a new job");
        next.end();
        check(l2.returns() && !gLockJobs.used, "works again");
    }
}
static void testStranger()
{
    Job a(7, {10});
    call(8, XF_FOREIGN_OP_JOB_END, {}, 0, a.handle);
    check(gLockJobs.used == 1 && !call(8, XF_FOREIGN_OP_JOB_START, {11}, 1, a.handle), "nobody ends or extends the job of another program");
    a.end();
    Job b(7, {10});
    check((b.handle & 0xffff) == (a.handle & 0xffff) && b.handle != a.handle, "same place, new handle");
    call(7, XF_FOREIGN_OP_JOB_END, {}, 0, a.handle);
    check(gLockJobs.used == 1, "an old handle ends nothing");
    b.end();
    for (uint32_t h : {0u, 1u, 0xffffu, 0xffffffffu, 0x10400u}) call(7, XF_FOREIGN_OP_JOB_END, {}, 0, h);
    check(!gLockJobs.used, "nor do made-up handles");
}
static void testFull()
{
    std::vector<uint32_t> all;
    for (uint32_t i = 0; i < 28; i++) all.push_back(200 + i);
    std::vector<std::unique_ptr<Job>> jobs;
    while (jobs.size() < 100) { jobs.emplace_back(new Job(7, all)); if (!jobs.back()->handle) break; }
    const uint32_t used = gLockJobs.used;
    check(jobs.size() == XF_JOBS_SLOTS / 28 + 1 && used == XF_JOBS_SLOTS / 28 * 28 && gCntLockRefused == 1, "a full list takes no job in part");
    for (auto &j : jobs) j->end();
    check(!gLockJobs.used, "and empties again");
    for (int i = 0; i < 5000; i++) { Job j(7, {10, 11}, {12}); j.end(); }
    check(gLockJobs.top <= XF_JOBS_SLOTS && !gLockJobs.used, "places are used again");
}
static void testOff()
{
    Job a(7, {10});
    Locker l(surface(10));
    check(waiting(), "waits");
    setSwitch(0);
    check(l.returns() && !offered(), "the switch ends all waits");
    Job b(7, {10});
    check(!b.handle && !b.end() && !gLockJobs.used, "off: no job is taken, the driver is told so");
    setSwitch(1);
    Job c(7, {10});
    Locker l2(surface(10));
    check(offered() && c.handle && waiting(), "on again");
    c.end();
    check(l2.returns(), "works");
}

static void counted() { check(!unlockedCounts, "resources are counted with the accelerator lock only"); }
int main(int argc, char **argv)
{
    static const struct { const char *name; void (*run)(); } cases[] = {
        {"scheduled", testScheduled}, {"two", testTwo}, {"later", testLater}, {"write", testWrite}, {"read", testRead}, {"many", testMany},
        {"seed", testSeed}, {"second", testSecond}, {"avoid", testAvoid}, {"busy", testBusy}, {"window", testWindow}, {"nameless", testNameless}, {"server", testServer},
        {"destroyed", testDestroyed}, {"accelerator", testAccelerator}, {"exiting", testExiting}, {"limit", testLimit}, {"slow", testSlow},
        {"third", testThird}, {"forgotten", testForgotten}, {"client", testClient}, {"sleep", testSleep}, {"stranger", testStranger},
        {"full", testFull}, {"off", testOff}, {"giveup", testGiveUp}, {"behind", testBehind}, {"once", testOnce},
        {"prepare", testPrepare}, {"meanwhile", testMeanwhile}, {"foreign", testForeign}, {"held", testHeld}, {"closed", testClosed}, {"gone", testGone}, {"first", testFirst},
    };
    setvbuf(stdout, nullptr, _IOLBF, 0);
    if (gLockWait) { puts("FAIL default: the wait is off until somebody switches it on"); return 1; }
    gLockWait = 1;
    static_assert(offsetof(IOGraphicsAccelerator2, lock) == 0x88 && offsetof(IOGraphicsAccelerator2, id) == 0x178, "accelerator");
    static_assert(offsetof(IOAccelResource2, flags) == 0xc && offsetof(IOAccelResource2, type) == 0x14 && offsetof(IOAccelResource2, valid) == 0x30 &&
                  offsetof(IOAccelResource2, cache) == 0xe0, "resource");
    static_assert(offsetof(Cache, surface) == 0x10 && offsetof(Cache, accel) == 0x18 && offsetof(Cache, resource) == 0x20, "cache");
    static_assert(offsetof(Surface, readers) == 0x228 && offsetof(Surface, writers) == 0x22c, "surface");
    if (argc > 1) {
        for (auto &c : cases) if (!strcmp(c.name, argv[1])) { caseName = c.name; c.run(); counted(); return 0; }
        return 2;
    }
    for (auto &c : cases) {         // every case starts with an empty kernel
        const pid_t p = fork();
        if (!p) { caseName = c.name; c.run(); counted(); fflush(stdout); _exit(0); }
        int st = 1;
        waitpid(p, &st, 0);
        if (st) { printf("FAIL %s: exit status %#x\n", c.name, st); return 1; }
    }
    printf("%zu cases\n", sizeof cases / sizeof *cases);
    return 0;
}

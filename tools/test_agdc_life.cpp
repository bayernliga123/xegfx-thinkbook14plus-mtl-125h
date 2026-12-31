// Runs the real nvrm-agdc.cpp. Other threads are played by callbacks at the points where they could get in between.
#include "mock_agdc.h"
#include <random>
#include <sys/wait.h>
#include <unistd.h>
int gLive, gLocks; std::function<void(const char *)> gAt; std::function<void()> gUnlocked; OSBoolean *kOSBooleanTrue = new OSBoolean; void *gIODTPlane;
bool gAutoarm; char mockVersion[128] = "Darwin Kernel Version 25.6.0: Mon Oct 12 00:33:09 PDT 2026; root:xnu-12377.161.15.701.48~2/RELEASE_X86_64"; unsigned OSMetaClass::size = 0x110;
static std::string logged;
void IOLog(const char *f, ...) { char b[512]; va_list a; va_start(a, f); vsnprintf(b, sizeof b, f, a); va_end(a); logged += b; }
static void at(const char *p) { if (gAt) { auto f = gAt; gAt = nullptr; f(p); gAt = f; } }
void IOSleep(unsigned) { at("sleep"); }
extern "C" int thread_call_enter_delayed(thread_call *c, uint64_t) { return thread_call_enter(c); }
extern "C" void clock_interval_to_deadline(uint32_t, uint32_t, uint64_t *r) { *r = 1; }
#include "nvrm-agdc.cpp"
#define CHECK(c) do { if (!(c)) FAIL("line %d: %s", __LINE__, #c); } while (0)

bool AppleGraphicsDeviceControl::start(IOService *) { at("object start"); return true; }
void AppleGraphicsDeviceControl::stop(IOService *) {}
IOReturn AppleGraphicsDeviceControl::message(UInt32, IOService *, void *) { return 0; }
bool AppleGraphicsDeviceControl::terminate(IOOptionBits) { at("terminate"); return true; }
IOReturn AppleGraphicsDeviceControl::newUserClient(task_t, void *, UInt32, OSDictionary *, IOUserClient **) { return 0; }
IOReturn AppleGraphicsDeviceControl::vendor_doDeviceAttribute(unsigned, unsigned long *, unsigned long, unsigned long *, unsigned long *, AGDCClientState_t *) { return 0; }
#define R(n) void AppleGraphicsDeviceControl::_RESERVEDAppleGraphicsDeviceControl##n() {}
R(0) R(1) R(2) R(3) R(4) R(5) R(6) R(7)

static IOService *pciDev, *fbDev; static std::vector<IOService *> registry;
OSObject *OSIterator::getNextObject() { return i < v.size() ? v[i++] : nullptr; }
void OSIterator::free() { for (auto *s : v) s->release(); delete this; }
OSIterator *IOService::getMatchingServices(OSDictionary *d) {
    at("matching"); auto *it = new OSIterator;
    for (auto *s : registry) if (d->cls == "IOFramebuffer" || s->m->cls == d->cls) { s->retain(); it->v.push_back(s); }
    return it;
}
static void hardware() {
    pciDev = new IOService; pciDev->m->cls = "IOPCIDevice"; auto *v = new OSData; v->b.assign("\x86\x80\0\0", 4); pciDev->m->props["vendor-id"] = v;
    fbDev = new IOService; fbDev->m->cls = "IONDRVFramebuffer"; fbDev->m->provider = pciDev; fbDev->m->props["IOFBDependentIndex"] = new OSNumber; registry = { fbDev };
}
// OSKext::unload: not while instances exist, then the kmod's stop function, which may refuse.
static bool unloaded; static bool unload() { return unloaded = !gLive && _stop(nullptr, nullptr) == KERN_SUCCESS; }
static NVDAGDCLoader *load() { auto *l = OSTypeAlloc(NVDAGDCLoader); CHECK(l->start(pciDev)); return l; }
static void unloadService(NVDAGDCLoader *l) { l->stop(pciDev); l->release(); }
static void turnOn() { sysctl_req r = { 1, &r }; CHECK(nvrmfb_agdc_sysctl(&sysctl__debug_xegfx_agdc, nullptr, 0, &r) == 0); }
// The kernel's side of a thread call: off the queue first, then, some time later, the function.
static bool dequeue() { if (!gAgdcCall || !gAgdcCall->pending) return false; gAgdcCall->pending = false; return true; }
static int inside; static void runWorker() { CHECK(!unloaded); inside++; nvdaAgdcWork(nullptr, nullptr); inside--; }
// Once a worker was queued the kext stays: nobody can tell when the last instructions of the worker are done. The rest is given back.
static void balanced() { CHECK(!gLive && !unload() && !gAgdcPending && !gAgdcCall->freed && gLocks == 2); CHECK(pciDev->refs == 1 && fbDev->refs == 1); }
static IOReturn ask980(NVDADeviceControl *d) { NVAGDCGPUCapability c; unsigned long n = sizeof c; return d->vendor_doDeviceAttribute(0x980, nullptr, 0, (unsigned long *)&c, &n, (IOExternalMethodArguments *)nullptr); }

static void plainLife() {
    hardware(); auto *l = load(); turnOn(); CHECK(dequeue()); runWorker(); CHECK(gAgdcState == 1 && gAgdc && ask980(gAgdc) == 0);
    CHECK(!unload()); unloadService(l); CHECK(!gAgdc); balanced();
}
static void neverUsed() {   // no worker was ever queued: the unload is allowed
    hardware(); auto *l = load(); CHECK(!gAgdcCall && !unload()); unloadService(l); CHECK(unload() && gLocks == 0 && pciDev->refs == 1 && fbDev->refs == 1);
}
static void lastInstructions() {   // the worker has counted itself down and given the lock back, but has not returned
    hardware(); auto *l = load(); turnOn(); CHECK(dequeue()); bool done = false;
    gUnlocked = [&] { if (!gAgdcPending) { done = true; if (l) { auto *x = l; l = nullptr; unloadService(x); } CHECK(!unload()); } };
    runWorker(); gUnlocked = nullptr; CHECK(done && !gAgdc); balanced();
}
static void notStartedYet() {   // off the queue, the function has not begun
    hardware(); auto *l = load(); turnOn(); CHECK(dequeue()); unloadService(l); CHECK(!unload()); runWorker(); CHECK(!gAgdc); balanced();
}
static void inTheMiddle(const char *where) {   // stop() comes while the worker is at this point
    hardware(); auto *l = load(); turnOn(); CHECK(dequeue()); bool done = false;
    gAt = [&](const char *p) { if (!done && !strcmp(p, where) && !(gAgdcTableLock->held)) { done = true; unloadService(l); CHECK(!unload()); } };
    runWorker(); gAt = nullptr; CHECK(done && !gAgdc); balanced();
}
static void heldObject() {   // a client keeps the object after stop(); the framebuffer leaves the registry
    hardware(); auto *l = load(); turnOn(); CHECK(dequeue()); runWorker(); auto *d = gAgdc; d->retain(); unloadService(l);
    CHECK(pciDev->refs > 1 && fbDev->refs > 1);
    registry.clear(); fbDev->release(); CHECK(ask980(d) == 0); CHECK(!unload());
    unsigned long buf[64] = {}, n = sizeof(NVAGDCLinkConfig); gAgdcK5 = 1;
    d->vendor_doDeviceAttribute(0x921, buf, n, buf, &n, (IOExternalMethodArguments *)nullptr);
    d->release(); CHECK(fbDev->dead && pciDev->refs == 1); CHECK(!unload());
}
static void commandWaits() {   // a command holds the table lock while stop() runs
    hardware(); auto *l = load(); turnOn(); CHECK(dequeue()); runWorker(); auto *d = gAgdc; d->retain(); bool done = false;
    gAt = [&](const char *p) { if (!done && gAgdcTableLock->held) { done = true; CHECK(!gAgdcTableLock->freed);
        IOLock *t = gAgdcTableLock; t->held = false; unloadService(l); CHECK(!unload() && !t->freed); t->held = true; } };
    CHECK(ask980(d) == 0); gAt = nullptr; CHECK(done); d->release(); balanced();
}
static void retryPending() {   // no framebuffer yet: the retry sits in the queue
    hardware(); registry.clear(); auto *l = load(); turnOn(); CHECK(dequeue()); runWorker(); CHECK(gAgdcCall->pending); unloadService(l); balanced();
}
static unsigned seed;
static void randomLife() {
    std::mt19937 r(seed); hardware(); NVDAGDCLoader *l = nullptr; int off = 0; std::vector<NVDADeviceControl *> held;
    std::function<void(int)> op = [&](int depth) {
        switch (r() % 8) {
        case 0: if (!l) { gAutoarm = r() & 1; unloaded = false; l = load(); } break;
        case 1: if (l) { auto *x = l; l = nullptr; unloadService(x); } break;
        case 2: if (l) turnOn(); break;
        case 3: if (dequeue()) off++; break;
        case 4: if (off && !unloaded) { off--; runWorker(); } break;
        case 5: if (gAgdc && held.size() < 3) { gAgdc->retain(); held.push_back(gAgdc); } break;
        case 6: if (!held.empty()) { auto *d = held.back(); if (r() & 1) { held.pop_back(); d->release(); } else if (!gAgdcTableLock->held) CHECK(ask980(d) == 0); } break;
        case 7: if (r() % 4 == 0) { const bool ok = unload(); if (ok) CHECK(!off && !inside && held.empty() && !gLocks && pciDev->refs == 1 && fbDev->refs == 1); } break;
        }
        if (r() % 16 == 0) { if (registry.empty()) registry = { fbDev }; else registry.clear(); }
    };
    gAt = [&](const char *) { if (!gAgdcTableLock->held && r() % 2) for (int i = r() % 4; i > 0; i--) op(1); };
    for (int i = 0; i < 5000; i++) op(0);
    gAt = nullptr; if (l) unloadService(l); while (off) { off--; runWorker(); } while (dequeue()) runWorker(); for (auto *d : held) d->release();
    if (gAgdcCall) balanced(); else CHECK(unloaded || unload());
}
static void layout() {
    #define V(x) "Darwin Kernel Version 25.6.0: root:xnu-" x "RELEASE_X86_64"
    struct { unsigned size; const char *kernel; bool starts; const char *text; } k[] = {
        { 0x110, V("99~1/"), true, "fits" }, { 0x118, V("12377.161.15.701.48~2/"), true, "differs: AppleGraphicsDeviceControl 0x118 0x110" },
        { 0x118, V("12377.161.15.701.48~20/"), false, "differs: AppleGraphicsDeviceControl 0x118 0x110" },
        { 0x118, "xnu-12377.161.15.701.48~2", false, "differs: AppleGraphicsDeviceControl 0x118 0x110" },
        { 0, V("99~1/"), false, "differs: AppleGraphicsDeviceControl 0 0x110" } };
    hardware();
    for (auto &c : k) {
        OSMetaClass::size = c.size; strlcpy(mockVersion, c.kernel, sizeof mockVersion); logged.clear(); pciDev->m->str.clear();
        auto *l = OSTypeAlloc(NVDAGDCLoader); CHECK(l->start(pciDev) == c.starts); CHECK((c.starts ? l : pciDev)->m->str["XeGfxLayout"] == c.text);
        CHECK((c.size == 0x110) == (logged.find("differs") == std::string::npos));
        if (c.starts) l->stop(pciDev); l->release();
    }
}
static int bad;
static void run(const char *n, std::function<void()> f) {
    fflush(stdout); pid_t c = fork(); if (!c) { alarm(5); f(); fflush(stdout); _Exit(0); }
    int st; waitpid(c, &st, 0); const bool ok = WIFEXITED(st) && !WEXITSTATUS(st); bad += !ok; printf("%s %s%s\n", ok ? "ok  " : "FAIL", n, WIFSIGNALED(st) ? " (signal)" : "");
}
int main() {
    run("start, answer, stop, unload", plainLife); run("worker off the queue, not begun", notStartedYet);
    run("never used, unload", neverUsed); run("unload during the last instructions of the worker", lastInstructions);
    for (const char *w : { "matching", "object start" }) run((std::string("stop during the worker: ") + w).c_str(), [w] { inTheMiddle(w); });
    run("object held by a client", heldObject); run("command inside during stop", commandWaits); run("retry in the queue", retryPending);
    for (seed = 1; seed <= 30; seed++) run(("random, seed " + std::to_string(seed)).c_str(), randomLife);
    run("class size", layout);
    puts(bad ? "FAIL" : "test_agdc_life: PASS"); return bad != 0;
}

#!/bin/bash
# Taking the kext away: the boot guard's timer never fires into code that is gone, and an HDMI manager that starts while the panel's
# driver stops is ended exactly once, by either side. All of it comes from the source.   test_intelfb_unload.sh [source folder]
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; F=$FB/intelfb.cpp
sed -n '/^static thread_call_t gGuardCall;/,/^\/\/ <probe>/p' "$F" > "$T/guard.inc"
sed -n '/^extern "C" kern_return_t _stop(kmod_info_t \*ki, void \*d)  *{/p' "$F" > "$T/stop.inc"
sed -n '/^        xifbGuardArm();/p;/^        static thread_call_t tc;/,/^        if (tc)/p' "$F" > "$T/arm.inc"
sed -n '/^    void hdmiEnd() {/,/^    }/p;/^    IOReturn hdmiReady(/,/^    }/p' "$F" > "$T/own.inc"
awk '/^    void stop\(IOService/{p=1} p&&/^        IONDRVFramebuffer::stop/{exit} p&&(/fTrialStarted/||/^        if \(fHdmiMgr\)/){q=1} q' "$F" > "$T/end.inc"
awk '/^        if \(!OSCompareAndSwap\(0, 1, &fTrialStarted\)\)/{p=1} p&&/^    }/{exit} p' "$F" > "$T/init.inc"
for f in stop arm end init; do [ -s "$T/$f.inc" ] || { echo "FAIL the source has no $f part"; exit 1; }; done
cat > "$T/t.cpp" <<'CPP'
#undef NDEBUG
#include <assert.h>
#include <atomic>
#include <functional>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <thread>
// ---- the timer: one thread call, as XNU keeps it ----
using thread_call_param_t = void *; struct Call { void (*f)(void *, void *); bool pending; }; using thread_call_t = Call *;
static Call theCall; static int calls; enum { kSecondScale };
static thread_call_t thread_call_allocate(void (*f)(void *, void *), void *) { theCall = {f, false}; calls++; return &theCall; }
static bool thread_call_enter_delayed(thread_call_t c, uint64_t) { const bool was = c->pending; c->pending = true; return was; }
static bool thread_call_cancel(thread_call_t c) { const bool was = c->pending; c->pending = false; return was; }
static bool thread_call_free(thread_call_t c) { if (c->pending) return false; calls--; return true; }
static void clock_interval_to_deadline(unsigned, int, uint64_t *d) { *d = 1; }
static std::function<void()> meanwhile; static int cleared;
static void xifbGuardClear() { ++cleared; if (meanwhile) meanwhile(); }
struct kmod_info_t; using kern_return_t = int; enum { KERN_SUCCESS, KERN_FAILURE = 5 };
#include "guard.inc"
#include "stop.inc"
static void fire() { theCall.pending = false; theCall.f(nullptr, nullptr); }
static void arm() {
#include "arm.inc"
}
// ---- the manager ----
using IOReturn = int; using UInt32 = uint32_t; enum { kIOReturnSuccess, kIOReturnError, kIOReturnNotReady, kIOReturnNoMemory };
static bool OSCompareAndSwap(UInt32 a, UInt32 b, volatile UInt32 *p) { return __atomic_compare_exchange_n(p, &a, b, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
struct IOLock {}; static IOLock *IOLockAlloc() { static IOLock l; return &l; }
static std::atomic<int> live, ends, wrong; static volatile uint32_t regs, *gRegs;
static void *IOMalloc(size_t n) { ++live; return malloc(n); } static void IOFree(void *p, size_t) { --live; free(p); }
struct IOService {}; static std::function<void()> inStart; static bool startOk, sticks;
namespace HdmiB { struct HdmiManager { bool threadRunning, quarantined, on; struct { bool pinned; } surface;
    void initDefaults() {}
    bool startManager(void *, IOService *, IOLock *) { on = startOk; quarantined = sticks; if (inStart) inStart(); return startOk; }
    bool shutdown() { if (!on && !quarantined) ++wrong; on = false; ++ends; return !quarantined; } }; }
struct Fb {
    volatile uint32_t *fR = &regs; volatile UInt32 fTrialStarted = 0; HdmiB::HdmiManager *fHdmiMgr = nullptr; IOLock *fGmbusLock = nullptr;
    void setProperty(const char *, unsigned long long, int) {}
#include "own.inc"
    void stop() {
#include "end.inc"
    }
    IOReturn init(IOService *gpu) {
#include "init.inc"
    }
};
static int bad;
static void check(const char *what, bool ok) { if (!ok) { ++bad; printf("FAIL %s\n", what); } }
int main() {
    arm(); check("a kext that goes away takes its timer along", _stop(nullptr, nullptr) == KERN_SUCCESS && !theCall.pending);
    if (theCall.pending) theCall.pending = false;
    arm(); int during = -1; meanwhile = [&] { during = _stop(nullptr, nullptr); }; fire(); meanwhile = nullptr;
    check("the kext stays while the timer's function runs", during == KERN_FAILURE);
    check("and goes afterwards, with nothing left", _stop(nullptr, nullptr) == KERN_SUCCESS && !calls && cleared == 1);
    check("a second time does no harm", _stop(nullptr, nullptr) == KERN_SUCCESS);
    IOService gpu;
    for (int when = 0; when < 3; when++) for (int ok = 0; ok < 2; ok++) for (int stick = 0; stick < 2; stick++) {
        Fb f; live = ends = wrong = 0; startOk = ok; sticks = stick;
        if (when == 0) f.stop();
        inStart = when == 1 ? std::function<void()>([&] { f.stop(); }) : nullptr;
        const IOReturn r = f.init(&gpu); inStart = nullptr;
        if (when == 2) f.stop();
        char what[96]; snprintf(what, sizeof what, "stop %s the start, start %s%s", when == 0 ? "before" : when == 1 ? "during" : "after", ok ? "works" : "fails", stick ? ", manager must stay" : "");
        const bool made = when != 0, kept = made && stick;
        check(what, ends == (made && (ok || stick)) && !wrong && live == kept && !!f.fHdmiMgr == kept && (when == 2 || r != kIOReturnSuccess));
        const int e = ends; check("nothing starts after the stop", f.init(&gpu) != kIOReturnSuccess && ends == e);
        if (f.fHdmiMgr) free(f.fHdmiMgr);
    }
    startOk = true; sticks = false;
    for (int i = 0; i < 3000; i++) { Fb f; live = ends = wrong = 0; std::thread a([&] { f.init(&gpu); }), b([&] { if (i % 3) std::this_thread::yield(); f.stop(); }); a.join(); b.join();
        if (live || f.fHdmiMgr || ends > 1 || wrong) { check("two threads", false); break; } }
    if (!bad) puts("PASS timer and HDMI manager end with the driver");
    return bad != 0;
}
CPP
clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -I"$T" -o "$T/t" "$T/t.cpp" && "$T/t"

#!/bin/bash
# The VBL timer of the HDMI head, taken from the source, on a model of pipe B and of IOGraphics (handleVBL, updateVBL).
# test_intelfb_hdmivbl.sh [source folder]
set -euo pipefail
FB="${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}"; T="$(mktemp -d "${TMPDIR:-/tmp}/intelfb_hdmivbl.XXXXXX")"; trap 'rm -rf "$T"' EXIT
S="$FB/HdmiFramebuffer.hpp"
{ sed -n '/^    struct Irq {/,/^    Irq fVbl, fConnect;/p' "$S"
  for f in 'void fire(' 'static bool irqOwnedBySelf(' 'bool enterVblMmio(' 'void leaveVblMmio(' 'static void vblFire(' 'uint64_t vblTick(' \
           'void wakeVblThread(' 'void stopVblNow(' 'void setVblWantedLocked(' 'void ensureVblArmed(' 'void armVbl(' 'bool active() const' \
           'IOReturn registerForInterruptType(' 'IOReturn unregisterInterrupt(' 'IOReturn setInterruptState('; do
      awk -v f="    $f" 'index($0, f) == 1 { on = 1 } on { print } on && /^    }/ { exit }' "$S"
  done
  /usr/bin/grep -E '^    bool (vblWanted|fVblWanted)' "$S" || true; } | sed 's/ override//; s/XeGfxHDMIFramebuffer/Fb/g' > "$T/vbl.inc"
cat > "$T/t.cpp" <<'E'
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <functional>
#include <map>
#include <random>
#include <vector>
#include "HdmiStateMachine.hpp"
#include "VblLogic.hpp"
typedef int IOReturn; typedef unsigned IOSelect, UInt32; typedef void *IOThread, *event_t, *thread_call_param_t;
enum { kIOReturnSuccess, kIOReturnUnsupported, kIOReturnBusy, kIOReturnBadArgument, kIOFBVBLInterruptType = 'vbl ', kIOFBConnectInterruptType = 'dci ',
       THREAD_UNINT, kMillisecondScale, THREAD_CALL_PRIORITY_HIGH, THREAD_CALL_OPTIONS_ONCE };
struct OSObject { void retain() {} void release() {} }; typedef void (*IOFBInterruptProc)(OSObject *, void *);
// Time only moves in waits. What other threads do is an event at a time; it runs inside the wait that passes that time.
static uint64_t now_; static std::multimap<uint64_t, std::function<void()>> events;
static void advance(uint64_t to) {
    while (!events.empty() && events.begin()->first <= to) {
        auto e = events.begin(); if (e->first > now_) now_ = e->first;
        auto f = e->second; events.erase(e); f();
    }
    if (to > now_) now_ = to;
}
static uint64_t mach_absolute_time() { return now_; }
static void nanoseconds_to_absolutetime(uint64_t n, uint64_t *a) { *a = n; }
static void clock_interval_to_deadline(unsigned ms, int, uint64_t *d) { *d = now_ + ms * 1000000ull; }
static uint64_t spun; static void IODelay(unsigned us) { spun += us; advance(now_ + us * 1000ull); }
struct IOLock { bool held = false; };
static void IOLockLock(IOLock *l) { assert(!l->held); l->held = true; } static void IOLockUnlock(IOLock *l) { assert(l->held); l->held = false; }
static bool woken; static void IOLockWakeup(IOLock *l, event_t, bool) { assert(l->held); woken = true; }
static void IOLockSleepDeadline(IOLock *l, event_t, uint64_t d, int) {
    IOLockUnlock(l); woken = false;
    while (!woken && now_ < d) advance(events.empty() || events.begin()->first > d ? d : events.begin()->first);
    IOLockLock(l); }
static IOThread IOThreadSelf() { static int t; return &t; }
struct Call { void (*fn)(void *, void *); void *p; uint64_t due = 0; bool running = false; }; typedef Call *thread_call_t;
static Call *thread_call_allocate_with_options(void (*f)(void *, void *), void *p, int, int) { return new Call{f, p}; }
static void thread_call_enter_delayed(Call *c, uint64_t d) { c->due = d > now_ ? d : now_ + 1; }
static bool thread_call_cancel(Call *c) { const bool was = c->due; c->due = 0; return was; }

static uint64_t period = 16666667; static bool barDead;                          // pipe B at 4K60: 2250 lines, 2160 visible
static uint64_t edgeBefore(uint64_t t) { return t / period * period; }            // vertical blank n starts at n * period
static uint32_t xr(uint32_t r) {
    if (barDead) return 0xffffffffu;
    now_ += 300;                                                                  // an MMIO read
    if (r == 0x71040u) return 5000u + (uint32_t)(now_ / period);
    if (r == 0x71000u) return (uint32_t)((now_ % period) * 2250 / period + 2160) % 2250;
    return 0xc0000000u; }
static const uint32_t *gRegs = (const uint32_t *)8;
namespace HdmiB { struct ModeTiming { uint16_t vActive = 2160, vTotal = 2250; }; static uint64_t modeFrameNs(const ModeTiming &) { return period; }
                  enum class HdmiEvent { NotifyPending, NotifyDropped, NotifySent, IrqRegister, IrqUnregister, IrqEnable }; }
struct Fb : OSObject {
    IOLock a, b, c, d, *fGateLock = &a, *fStateLock = &b, *fPresentLock = &c, *fVblSleepLock = &d;
    int fIrqDrainEvent = 0, fVblEvent = 0, fDrainEvent = 0; struct { void seen() {} } fNotice;
    struct { bool online = false, modeSwitching = false, stopping = false, slotsReady = true; unsigned inFlight = 0; } fGate;
    uint32_t fVblMmio = 0, fOnlineAtomic = 0; volatile bool fAbortFlip = false, fStopping = false, fVblNeedResync = true, fVblScheduled = false;
    thread_call_t fVblTimer = nullptr; HdmiB::VblPhaseLock fVblLock; HdmiB::ModeTiming fActiveMode;
    uint64_t fVblPollAbs = 0, fVblEarlyAbs = 0, fVblEdgeAbs = 0; uint32_t fVblVVis = 0, fVblVTot = 0;
    void note(HdmiB::HdmiEvent, uint32_t = 0, uint32_t = 0) {}
#include "vbl.inc"
    void online(bool on) { fGate.online = on; fOnlineAtomic = on; if (on) { fVblNeedResync = true; ensureVblArmed(); } else stopVblNow(); }
};
static uint64_t runs, calls, worst; static std::vector<uint64_t> stamps; static bool registered, enabledNow; static std::function<void()> onVbl;
static void handler(OSObject *, void *) {
    assert(registered); calls++; stamps.push_back(now_);
    const uint64_t late = now_ - edgeBefore(now_); if (late > worst) worst = late;
    if (onVbl) onVbl(); }
static void run(Fb &f, uint64_t until) {
    while (now_ < until) {
        uint64_t next = until; if (f.fVblTimer->due && f.fVblTimer->due < next) next = f.fVblTimer->due;
        if (!events.empty() && events.begin()->first < next) next = events.begin()->first;
        advance(next);
        if (f.fVblTimer->due && f.fVblTimer->due <= now_) { f.fVblTimer->due = 0; runs++; f.fVblTimer->fn(f.fVblTimer->p, nullptr); }
    } }
static bool bad; static void say(bool ok, const char *what, double v, const char *unit) { printf("%s %s: %.3f %s\n", ok ? "PASS" : "FAIL", what, v, unit); bad |= !ok; }
static void reset() { runs = calls = worst = spun = 0; stamps.clear(); events.clear(); onVbl = nullptr; barDead = false; }
int main() {
    const uint64_t ms = 1000000, s = 1000 * ms; void *ref = nullptr;
    {   // IOGraphics with its throttle: one refresh, off 50 us later, on again after 5 s
        static Fb f; reset(); now_ = 3 * s + 12345; f.armVbl(); f.online(true);
        onVbl = [] { events.emplace(now_ + 50000, [] { f.setInterruptState(&f.fVbl, 0); }); events.emplace(now_ + 5000000000ull, [] { f.setInterruptState(&f.fVbl, 1); }); };
        registered = true; assert(!f.registerForInterruptType(kIOFBVBLInterruptType, handler, &f, nullptr, &ref));
        const uint64_t t0 = now_; run(f, t0 + 600 * s);
        say(calls >= 118 && calls <= 121, "throttled: refreshes delivered in 10 minutes", (double)calls, "(want about 120)");
        say(worst < 150000, "throttled: the time IOGraphics keeps for 5 s is off by at most", worst / 1e3, "us (want < 150)");
        say(runs < 600, "throttled: timer runs per second", runs / 600., "(want < 1)");
        say(spun < 600 * 1000, "throttled: busy waiting per second", spun / 600e3, "ms (want < 1)");
        // the cable goes out while the interrupt is on, or off, and comes back
        for (int k = 0; k < 40; k++) { run(f, now_ + 777 * ms + k * 61 * ms); f.online(false); run(f, now_ + 300 * ms); f.online(true); }
        calls = 0; run(f, now_ + 20 * s); say(calls >= 3, "throttled: still delivered after 40 cable changes", (double)calls, "in 20 s");
        assert(!f.unregisterInterrupt(&f.fVbl)); registered = false; run(f, now_ + s); runs = 0; run(f, now_ + 10 * s);
        say(runs == 0, "nobody registered: timer runs", (double)runs, "(want 0)");
    }
    {   // no throttle: every refresh, as before
        static Fb f; reset(); f.armVbl(); f.online(true); registered = true; assert(!f.registerForInterruptType(kIOFBVBLInterruptType, handler, &f, nullptr, &ref));
        run(f, now_ + 60 * s); say(calls >= 3598 && calls <= 3601, "not throttled: refreshes in 60 s", (double)calls, "(want 3600)");
        say(worst < 150000, "not throttled: worst delay after the edge", worst / 1e3, "us (want < 150)");
        barDead = true; run(f, now_ + s); runs = 0; run(f, now_ + s); say(runs <= 25, "registers unreadable: timer runs per second", (double)runs, "(want <= 25)");
        barDead = false; calls = 0; run(f, now_ + s); say(calls >= 56, "registers back: refreshes in 1 s", (double)calls, "(want >= 56)");
    }
    {   // switched off and on at any moment, also in the middle of a run: the next edge but one at the latest, never while off
        static Fb f; reset(); f.armVbl(); f.online(true); registered = enabledNow = true; assert(!f.registerForInterruptType(kIOFBVBLInterruptType, handler, &f, nullptr, &ref));
        std::mt19937_64 g(59); uint64_t slow = 0, wrong = 0, lateWorst = 0; const int n = 200000;
        for (int i = 0; i < n; i++) {
            const uint64_t off = now_ + g() % (3 * period), on = off + g() % (i % 3 ? 2 * period : 200000), a = on + 2 * period + 3 * ms;
            uint64_t seen = 0;
            events.emplace(off, [] { f.setInterruptState(&f.fVbl, 0); enabledNow = false; });
            events.emplace(on, [] { enabledNow = true; f.setInterruptState(&f.fVbl, 1); });
            stamps.clear(); worst = 0; onVbl = [&] { if (!enabledNow) wrong++; if (now_ >= on && !seen) seen = now_; };
            run(f, a); if (!seen) slow++; if (worst > lateWorst) lateWorst = worst;
        }
        say(slow == 0, "200000 random off/on: next refresh missing after 2 frames", (double)slow, "times"); say(wrong == 0, "delivered while off", (double)wrong, "times");
        say(lateWorst < 150000, "worst delay after the edge", lateWorst / 1e3, "us (want < 150)");
    }
    return bad;
}
E
xcrun clang++ -std=c++17 -O1 -g -Wall -Wno-unused -Wno-multichar -fsanitize=address,undefined -fno-sanitize-recover=all -I "$T" -I "$FB" "$T/t.cpp" -o "$T/t"
"$T/t"

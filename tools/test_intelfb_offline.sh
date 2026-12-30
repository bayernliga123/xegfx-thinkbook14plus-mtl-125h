#!/bin/bash
# HdmiManager::finishD3DeferredCleanupLocked and XeGfxHDMIFramebuffer::markOnlineGate, taken from the source, on fake hardware.
# test_intelfb_offline.sh [source folder]
set -euo pipefail
FB="${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}"; T="$(mktemp -d "${TMPDIR:-/tmp}/intelfb_offline.XXXXXX")"; trap 'rm -rf "$T"' EXIT
fn() { sed -n "/^    void $2(/,/^    }/p" "$FB/$1"; }
{ fn Reserved.hpp releaseIdleBootWellsLocked; fn Reserved.hpp finishD3DeferredCleanupLocked; } > "$T/mgr.inc"
{ fn HdmiFramebuffer.hpp markOnlineGate; sed -n '/^    IOReturn setDisplayMode(/,/^    }/p' "$FB/HdmiFramebuffer.hpp" | sed 's/ override//; s/HdmiB::ModeTiming/Mode/'; } > "$T/gate.inc"
{ fn HdmiFramebuffer.hpp stopVblNow; echo 'void stopTimer() {'; sed -n '/^    if (fVblSleepLock && fVblTimer) {/,/^    }/p' "$FB/HdmiFramebuffer.hpp"; echo '}'; } > "$T/timer.inc"
cat > "$T/t.cpp" <<'E'
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <map>
static std::map<uint32_t, uint32_t> regs; static bool gRegs = true;
static uint32_t xr(uint32_t r) { return regs[r]; }
static void xw(uint32_t r, uint32_t v) {
    if (r == 0x45404u) for (unsigned b = 0x8000u; b; b >>= 2) if (!(v & b)) v &= ~(b >> 1);   // state follows request
    regs[r] = v; }
static bool waitMask(unsigned r, unsigned m, unsigned v, unsigned) { return (xr(r) & m) == v; }
static bool connected() { return false; }
static constexpr uint32_t power = 0x45404u, fuse = 0x42000u; static unsigned expectedPower;
namespace HdmiB { using ::xr; using ::xw; using ::power; using ::fuse; using ::waitMask; using ::connected; using ::expectedPower; }
#include "PowerB.hpp"
using HdmiB::Wells;
constexpr uint32_t kExternalSlot0 = 0x10000000u, kExternalSlot1 = 0x14000000u;
static bool ownScanout(uint32_t v) { v &= ~0xfffu; return v == kExternalSlot0 || v == kExternalSlot1; }
struct LinkEngine { unsigned hdrExitLeft = 0; int savedAudio = 0; bool stAudioDirty = false, stages = false; uint32_t savedTimers[2]; struct { uint32_t curFrameMs; } plane;
    bool hasActiveStages() const { return stages; } bool tearDown(bool) { return false; } };
struct Surface { bool pinned = true; bool release(bool keep) { pinned = keep; return !keep; } };
struct Gate { bool through = true; bool presentsDone() { return through; } };
struct Mgr { Gate g, *fb = &g; bool d3DeferredCleanup = true, quarantined = false; LinkEngine engine; Surface surface; unsigned diag = 0;
    bool mmioBusDead() { return false; } void stopHdcpLocked() {} void publishDiagLocked(unsigned v) { diag = v; }
#include "mgr.inc"
};
struct Mode { int w; };
typedef int IOLock; static void (*beforeLock)(IOLock *); static int kOSBooleanTrue;
static void IOLockLock(IOLock *l) { if (auto f = beforeLock) f(l); ++*l; } static void IOLockUnlock(IOLock *l) { --*l; }
typedef int IOReturn, IODisplayModeID, IOIndex; enum { kIOReturnSuccess, kIOReturnUnsupported, kIOReturnError };
struct Fb { IOLock l = 0, p = 0, *fStateLock = &l, *fPresentLock = &p; int switchedTo = -1;
    bool active() const { return fOnlineAtomic; } unsigned currentModeIdx() { return fCurModeIdx; }
    bool copyModeAt(unsigned i, Mode &m) { if (i >= fModeCount) return false; m = fModes[i]; return true; }
    bool invokeModeSwitch(unsigned i, const Mode &) { switchedTo = int(i); return true; }
    Mode fModes[2] = {{1920}, {3840}}, fActiveMode{0}; unsigned fModeCount = 2, fCurModeIdx = 0; int timing = 0;
    bool fHdrTold = true, fResumeHdr = true, fAbortFlip = true, fVblNeedResync = false; uint32_t fOnlineAtomic = 0; struct { bool modeSwitching; void markOnline() {} } fGate;
    void setProperty(const char *, int) {} void setAudioReady(bool) {} void ensureVblArmed() {} void publishTimingPropsLocked(const Mode &m) { timing = m.w; }
#include "gate.inc"
};
typedef int *thread_call_t; typedef void *event_t; enum { THREAD_UNINT, kMillisecondScale };
static void IOLockWakeup(IOLock *, event_t, bool) {} static void IOLockSleepDeadline(IOLock *, event_t, uint64_t, int) {} static void IOSleep(int) {}
static void clock_interval_to_deadline(int, int, uint64_t *) {}
static void (*whileFreeing)(); static bool thread_call_cancel(thread_call_t t) { ++*t; return true; }
static bool thread_call_free(thread_call_t t) { delete t; whileFreeing(); return true; }
struct Timer { IOLock l = 0, *fVblSleepLock = &l; thread_call_t fVblTimer = new int(0); int fVblEvent = 0; bool fVblScheduled = true;
#include "timer.inc"
} timer;
int main() {
    // the monitor thread takes the output offline while stop() frees the timer; ASan reports a cancel of the freed one
    whileFreeing = [] { timer.stopVblNow(); };
    timer.stopTimer(); assert(!timer.fVblTimer); puts("PASS a freed timer is out of reach");
    Mgr m; m.engine.hdrExitLeft = 7; m.engine.stages = true; regs[power] = 0x3c0fu;
    m.finishD3DeferredCleanupLocked(); assert(m.engine.hdrExitLeft == 7);
    printf("%s wells after the deferred cleanup: %#x want 0xc03\n", regs[power] == 0xc03u ? "PASS" : "FAIL", regs[power]);
    bool bad = regs[power] != 0xc03u || m.quarantined;
    // still scanning our memory: everything stays as it is
    Mgr q; q.engine.stages = true; regs[power] = 0x3c0fu; regs[0x71180u] = 0x80000000u;
    q.finishD3DeferredCleanupLocked(); assert(q.quarantined && q.surface.pinned && regs[power] == 0x3c0fu);
    // a frame of the GPU is still under way: nothing is touched, asked again later
    Mgr w; w.engine.stages = true; w.g.through = false; regs[0x71180u] = 0; regs[power] = 0x3c0fu; w.finishD3DeferredCleanupLocked();
    const bool waits = w.d3DeferredCleanup && w.surface.pinned && regs[power] == 0x3c0fu; w.g.through = true; w.finishD3DeferredCleanupLocked();
    printf("%s cleanup waits for a late frame\n", waits && !w.d3DeferredCleanup && !w.surface.pinned ? "PASS" : "FAIL"); bad |= !waits || w.surface.pinned;
    Fb f; f.fCurModeIdx = 1; f.fActiveMode = f.fModes[1]; f.timing = 3840;   // setDisplayMode() while the output was still offline
    f.markOnlineGate(0, false);
    printf("%s mode after going online: %d timing %d want 1920\n", f.fActiveMode.w == 1920 && f.timing == 1920 ? "PASS" : "FAIL", f.fActiveMode.w, f.timing);
    // the output goes online just before setDisplayMode() takes the lock: a real switch, not a note for later
    static Fb r; static bool open; beforeLock = [](IOLock *) { beforeLock = nullptr; r.markOnlineGate(0, false); };
    const bool set = r.setDisplayMode(2, 0) == kIOReturnSuccess && r.switchedTo == 1 && r.fActiveMode.w == 1920 && r.timing == 1920;
    // and nobody gets in between the mode and the online flag
    static Fb g; beforeLock = [](IOLock *l) { if (l == g.fPresentLock) open = !*g.fStateLock; }; g.markOnlineGate(0, false); beforeLock = nullptr;
    Fb o; const bool later = o.setDisplayMode(2, 0) == kIOReturnSuccess && o.switchedTo == -1 && o.fActiveMode.w == 3840;
    printf("%s mode chosen at the moment of going online\n", set && !open && later ? "PASS" : "FAIL"); bad |= !set || open || !later;
    printf("%s a mode set while offline is SDR\n", o.fHdrTold || o.fResumeHdr ? "FAIL" : "PASS"); bad |= o.fHdrTold || o.fResumeHdr;
    return bad || f.fActiveMode.w != 1920 || f.timing != 1920;
}
E
xcrun clang++ -std=c++17 -O1 -g -Wall -Wno-unused -fsanitize=address,undefined -fno-sanitize-recover=all -I "$T" -I "$FB" "$T/t.cpp" -o "$T/t"
"$T/t"

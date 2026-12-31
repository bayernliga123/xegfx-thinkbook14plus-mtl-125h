#include <cassert>
#include <cstdio>
#include <strings.h>
#include "HdmiStateMachine.hpp"

// Model the interval between PLANE_SURF and SURFLIVE with a failed HDR transaction.
static unsigned armed, live, picture[2];
static bool stall;
static unsigned xr(unsigned reg) { return 0x1000u << (reg == 0x7119c ? armed : live); }
namespace HdmiB {
constexpr unsigned kExternalSlot0 = 0x1000, kExternalSlot1 = 0x2000, kHdrOffset = 128;
struct ModeTiming { unsigned hActive, vActive, preferred; };
unsigned modeStride(unsigned w) { return w * 4; }
struct Plane {
    unsigned curFrameMs = 17;
    static bool flipTo(unsigned slot, unsigned, bool, void *, bool *written) {
        armed = slot;
        *written = true;
        if (!stall) live = slot;
        return !stall;
    }
};
struct Direct { bool copyFront(int, unsigned) { return false; } } gDirect;
struct HdmiManager {
    int hwLock, sinkCaps;
    bool stopping = false, quarantined = false;
    struct { LinkState state = LinkState::Connected; } sm;
    struct { struct { int map; } slots[2]; } surface;
    struct {
        Plane plane;
        bool hdrActive = false, hdrDirty = false;
        bool isUp() { return true; }
        bool setHdr(bool, int) { assert(!picture[live]); return false; }
        bool isAudioReady() { return false; }
    } engine;
    void keepSourceLocked() {}
    bool handleModeSwitch(unsigned, ModeTiming) { return false; }
};
}
using event_t = void *;
static constexpr int kMillisecondScale = 0, THREAD_UNINT = 0, kOSBooleanFalse = 0, gRegs = 1;
static void IOLockLock(int) {}
static void IOLockUnlock(int) {}
static void clock_interval_to_deadline(int, int, uint64_t *) {}

struct XeGfxHDMIFramebuffer {
    HdmiB::PresentGate fGate;
    int fPresentLock = 1, fStateLock = 1, fDrainEvent = 0;
    unsigned fVblMmio = 0, fModeCount = 1, fCurModeIdx = 0, fHdrRequest = ~0u;
    bool fAbortFlip = false, fVblNeedResync = false, fTwins = true;
    bool fHdrShown = false, fResumeHdr = false, fHdrTold = false;
    HdmiB::ModeTiming fModes[1] = {{640,480,0}};
    void setProperty(const char *, int) {}
    void wakeVblThread() {}
    void ensureVblArmed() {}
    void setAudioReady(bool) {}
    void checkHdrLocked() {}
    bool showHdrLocked(bool) { return true; }
    bool active() { return true; }
    bool clearSlot(unsigned slot) { assert(slot != live); picture[slot] = 0; return true; }
    bool finishDuringDrain = false;
    void IOLockSleepDeadline(int, event_t, uint64_t, int) {
        if (finishDuringDrain) fGate.finishCompletion(true, false, 1);
    }
    bool switchHdr(void *, unsigned, const HdmiB::ModeTiming &);
#include "drain.inc"
};
#include "switch.inc"

int main()
{
    HdmiB::HdmiManager mgr{};
    for (unsigned last = 0; last < 2; ++last) {
        XeGfxHDMIFramebuffer fb;
        auto &g = fb.fGate;
        g.markOnline();
        live = 1 - last;
        armed = last;
        picture[live] = 1;
        picture[last] = 2;
        g.pendingFlip = true;
        g.pendingSlot = last;
        assert(!fb.switchHdr(&mgr, HdmiB::kHdrOffset, fb.fModes[0]));
        assert(live == last && picture[live] == 2 && !g.pendingFlip);
        stall = true;
        armed = 1 - live;
        picture[armed] = 3;
        assert(!fb.switchHdr(&mgr, HdmiB::kHdrOffset, fb.fModes[0]));
        assert(g.pendingFlip && g.pendingSlot == armed && picture[armed] == 3);
        stall = false;
    }

    for (int scenario = 0; scenario < 3; ++scenario) {
        const bool offline = scenario == 0;
        XeGfxHDMIFramebuffer fb;
        auto &g = fb.fGate;
        g.markOnline();
        unsigned slot;
        uint64_t cookie;
        bool allowed;
        assert(g.beginPresent(0, slot, cookie));
        assert(g.claimCompletion(cookie, false, allowed, slot) && allowed && slot == 1);
        // SURF=1, LIVE=0. Drain races the owner before finishCompletion.
        if (offline) g.bumpGenerationOffline();
        else {
            fb.finishDuringDrain = scenario == 2;
            assert(fb.beginModeSwitchDrain() == fb.finishDuringDrain);
            fb.cancelModeSwitch(false);
        }
        if (!fb.finishDuringDrain) g.finishCompletion(true, false, slot);
        assert(!g.inFlight && !g.committing && !g.activeCookie);
        if (offline) { assert(!g.pendingFlip); continue; }
        if (g.beginPresent(0, slot, cookie)) {
            printf("pending slot %u reused before latch\n", slot);
            return 1;
        }
        assert(g.beginPresent(1, slot, cookie) && slot == 0);
        assert(!g.claimCompletion(cookie - 1, true, allowed, slot) && g.inFlight);
    }
}

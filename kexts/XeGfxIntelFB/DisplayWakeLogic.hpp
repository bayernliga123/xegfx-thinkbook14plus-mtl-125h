// DisplayWakeLogic.hpp -- Pure freestanding sleep/wake state-machine helpers for XeGfxIntelFB 0.9.38.
// Covers:
//   1. XeGfxHDMIFramebuffer 3-state IOFramebuffer power transitions (fixes r56 WindowServer
//      _extEntry -> sleepGate 40s watchdog deadlock after DarkWake -> FullWake AND r57
//      IOFramebuffer::setAttributeExt "framebuffer gated?" panic).
//   2. Pipe A eDP panel power sequencer (PP_CONTROL), backlight PWM enable/freq recovery,
//      and Plane 1A scanout surface selection across Display Sleep and System S0ix.
// Zero floating-point / SSE; shared by XeGfxIntelFB.kext and host ASan+UBSan unit tests.
#pragma once
#include <stdint.h>

namespace XifbWake {

static constexpr uint32_t kPpUnlockKey       = 0xABCD0000u;
static constexpr uint32_t kPpKeyMask         = 0xFFFF0000u;
static constexpr uint32_t kPpPanelPowerOn    = (1u << 0);
static constexpr uint32_t kPpBlcEnable       = (1u << 2);
static constexpr uint32_t kPpForceVdd        = (1u << 3);
static constexpr uint32_t kPpRequiredWake    = kPpPanelPowerOn | kPpBlcEnable;
static constexpr uint32_t kPpStatusOnBit     = (1u << 31);

static constexpr uint32_t kBlPwmEnableBit        = (1u << 31);
static constexpr uint32_t kTransEnableBit        = (1u << 31);
static constexpr uint32_t kTransStateBit         = (1u << 30);
static constexpr uint32_t kPlaneEnableBit        = (1u << 31);
static constexpr uint32_t kGopFallbackSurf       = 0xFF000000u;
static constexpr uint32_t kRelocatedFallbackSurf = 0x80000000u;
static constexpr uint32_t kGucGgttTopBase        = 0xFEE00000u;

struct HdmiPowerState {
    uint32_t ordinal = 0u;
    bool initialized = false;
    bool systemSleeping = false;
};

struct HdmiPowerPlan {
    bool notifyWillSleep    = false; // handleEvent(kIOFBNotifyWillSleep, nullptr)
    bool notifyWillPowerOff = false; // handleEvent(kIOFBNotifyWillPowerOff, (void *)1)
    bool notifyDidPowerOn   = false; // handleEvent(kIOFBNotifyDidPowerOn, (void *)1)
    bool notifyDidWake      = false; // handleEvent(kIOFBNotifyDidWake, didWakePowerOn ? (void *)1 : nullptr)
    bool didWakePowerOn     = false; // true when entering state 2 -> calls wakeupGate(&this->0x188) + sets +0x199 bit 0x20
    bool callPowerChange    = false;
    bool powerOn            = false;
    bool systemSleep        = false;
};

// Plan Apple IOFramebuffer 3-state transitions (0=OFF, 1=DOZE/CLAMPED, 2=ON) invoked from
// IOFramebuffer::systemWork() via setAttribute('pwrs' -> 'powr', ordinal) on controller->fWorkLoop.
// Crucially (verified against Tahoe 25G342 IOGraphicsFamily disasm):
//   - Entering state 2 ALWAYS emits handleEvent(kIOFBNotifyDidWake /* 4 */, (void *)1), which sets
//     bit 0x20 at +0x199, calls wakeupGate(&this->0x188), restores FB, and updates VBL so _extEntry()
//     never deadlocks, followed by handleEvent(kIOFBNotifyDidPowerOn /* 8 */, (void *)1).
//   - DarkWake clamp (0 -> 1) emits handleEvent(kIOFBNotifyDidWake, nullptr) without touching HDMI MMIO
//     or releasing the power-off gate prematurely, and keeps systemSleeping=true so the subsequent
//     FullWake (1 -> 2) passes systemSleep=true to exit HdmiManager LinkState::Sleeping AND releases sleepGate.
//   - Subclass setAttribute(kIOPowerAttribute, value) MUST return kIOReturnSuccess directly and NEVER
//     call IOFramebuffer::setAttribute(kIOPowerAttribute, value), which tail-calls setAttributeExt() and
//     panics ("framebuffer gated?") when controller->fWorkLoop is held without gIOFBGlobalWorkLoop.
static inline HdmiPowerPlan planHdmiPowerChange(HdmiPowerState &st, uint32_t rawOrdinal)
{
    HdmiPowerPlan p = {};
    const uint32_t target = (rawOrdinal >= 2u) ? 2u : rawOrdinal;
    const uint32_t prev = st.ordinal;
    const bool wasInit = st.initialized;

    if (wasInit && target == prev)
        return p;

    if (target == 0u) {
        p.notifyWillSleep = true;
        p.notifyWillPowerOff = (!wasInit || prev >= 2u);
        p.callPowerChange = true;
        p.powerOn = false;
        p.systemSleep = true;
        st.systemSleeping = true;
    } else if (target == 1u) {
        if (wasInit && prev == 0u) {
            // Sleep -> DarkWake clamped: deliver DidWake(nullptr), keep HDMI asleep until FullWake (state 2).
            p.notifyDidWake = true;
            p.didWakePowerOn = false;
        } else if (!wasInit || prev >= 2u) {
            // Active -> Display Off / Power Clamped.
            p.notifyWillPowerOff = true;
            p.callPowerChange = true;
            p.powerOn = false;
            p.systemSleep = false;
        }
    } else {
        // target == 2u (Full Power On): ALWAYS emit DidWake((void *)1) to call wakeupGate(&this->0x188)
        // and set +0x199 bit 0x20, then DidPowerOn((void *)1).
        const bool exitingSleep = st.systemSleeping || (!wasInit);
        p.callPowerChange = true;
        p.powerOn = true;
        p.systemSleep = exitingSleep;
        p.notifyDidWake = true;
        p.didWakePowerOn = true;
        p.notifyDidPowerOn = true;
        st.systemSleeping = false;
    }

    st.ordinal = target;
    st.initialized = true;
    return p;
}

// Compute the PP_CONTROL (0xC7204) value needed to ensure panel power + eDP backlight enable are active.
// Returns true iff a write is required and stores the unlocked register value in *outVal.
static inline bool computePpControlWakeWrite(uint32_t curPpCtl, uint32_t savedPpCtl, uint32_t *outVal)
{
    if (curPpCtl == 0xFFFFFFFFu)
        return false;
    if ((curPpCtl & kPpRequiredWake) == kPpRequiredWake)
        return false;
    const uint32_t base = (curPpCtl != 0u) ? curPpCtl : ((savedPpCtl != 0xFFFFFFFFu) ? savedPpCtl : 0u);
    if (outVal)
        *outVal = (base & ~kPpKeyMask) | kPpUnlockKey | kPpRequiredWake;
    return true;
}

// Compute BXT_BLC_PWM_CTL (0xC8250) and BXT_BLC_PWM_FREQ (0xC8254) recovery values when setting
// non-zero backlight brightness after S0ixStandby / DC6 disabled PWM_ENABLE or cleared FREQ.
// Returns false if BAR0 is dead (0xFFFFFFFF) or no valid non-zero PWM frequency is available.
static inline bool computeBlPwmWakeValues(uint32_t curCtl, uint32_t curFreq,
                                          uint32_t savedCtl, uint32_t savedFreq,
                                          bool *writeFreqOut, uint32_t *freqOut,
                                          bool *writeCtlOut, uint32_t *ctlOut)
{
    if (curCtl == 0xFFFFFFFFu || curFreq == 0xFFFFFFFFu)
        return false;
    uint32_t useFreq = curFreq;
    bool needFreq = false;
    if (useFreq == 0u) {
        if (savedFreq == 0u || savedFreq == 0xFFFFFFFFu)
            return false;
        useFreq = savedFreq;
        needFreq = true;
    }
    const bool needCtl = ((curCtl & kBlPwmEnableBit) == 0u);
    uint32_t useCtl = curCtl;
    if (needCtl) {
        const uint32_t base = (savedCtl != 0u && savedCtl != 0xFFFFFFFFu) ? savedCtl : curCtl;
        useCtl = base | kBlPwmEnableBit;
    }
    if (writeFreqOut) *writeFreqOut = needFreq;
    if (freqOut)      *freqOut = useFreq;
    if (writeCtlOut)  *writeCtlOut = needCtl;
    if (ctlOut)       *ctlOut = useCtl;
    return true;
}

static inline bool isValidPlane1ASurf(uint32_t surf, bool fbRelocated)
{
    if (surf == 0xFFFFFFFFu)
        return false;
    const uint32_t aligned = surf & ~0xFFFu;
    if (aligned == 0u || aligned == 0xFFFFF000u)
        return false;
    // Once XeGfx Stage 4 relocates boot VRAM GGTT PTEs 0xFF000000 -> 0x80000000 (`xegfx-fbmove`),
    // [0xFEE00000, 4 GiB) belongs to i915 GUC_GGTT_TOP / cursor PTEs and must never be scanned out.
    if (fbRelocated && aligned >= kGucGgttTopBase)
        return false;
    return true;
}

// Select a safe non-zero Plane 1A scanout surface address when re-enabling Plane 1A on wake.
// When `fbRelocated` (`xegfx-fbmove` on GFX0) is true, prefers relocated `0x80000000u` over stale `0xFF000000u`.
static inline uint32_t choosePlane1AWakeSurf(uint32_t curSurf, uint32_t savedSurf, bool fbRelocated = false)
{
    if (isValidPlane1ASurf(curSurf, fbRelocated))
        return curSurf;
    if (isValidPlane1ASurf(savedSurf, fbRelocated))
        return savedSurf;
    return fbRelocated ? kRelocatedFallbackSurf : kGopFallbackSurf;
}

} // namespace XifbWake

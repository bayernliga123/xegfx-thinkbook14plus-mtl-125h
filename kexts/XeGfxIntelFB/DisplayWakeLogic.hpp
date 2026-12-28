// DisplayWakeLogic.hpp -- Pure freestanding sleep/wake state-machine helpers for XeGfxIntelFB 0.9.38.
// Covers:
//   1. XeGfxHDMIFramebuffer 3-state IOFramebuffer power transitions.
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
    uint32_t ordinal = 2u;          // Apple's drivers start fully on, so the first call with 2 posts nothing
    bool initialized = false;
    bool systemSleeping = false;
};

struct HdmiPowerPlan {              // events in the order they are posted; the power change sits before DidPowerOff / DidWake
    bool notifyWillPowerOff = false;
    bool notifyWillPowerOn  = false;
    bool callPowerChange    = false;
    bool notifyDidPowerOff  = false;
    bool notifyDidWake      = false; // handleEvent(kIOFBNotifyDidWake, (void *)1): opens the server gate, delivers 4(1) then 4(0)
    bool notifyDidPowerOn   = false;
    bool powerOn            = false;
    bool systemSleep        = false;
};

// Plan the 3-state power transitions (0=OFF, 1=DOZE/CLAMPED, 2=ON) that IOFramebuffer::systemWork() hands to
// setAttribute(kIOPowerAttribute). The events are exactly those of Apple's IONDRVFramebuffer::ndrvSetPowerState
// (IOGraphics-600), because IOAcceleratorFamily2 keeps one nesting count over all framebuffers:
//   - IOFramebuffer itself posts WillSleep(0) and WillSleep(1) to every framebuffer before each system sleep, also before
//     the sleep that ends a DarkWake. The driver answers each with one DidWake(1) when it leaves state 0, DarkWake included.
//   - Up to 0.9.50 a DarkWake got only DidWake(0). The count never returned to 0, displayModeDidChange never came and every
//     later frame was refused: a black desktop with a live cursor (2026-12-24). The gate stayed shut too (the r56 hang).
// The HDMI link itself stays asleep in a DarkWake: systemSleeping holds until state 2, which passes systemSleep=true.
// setAttribute(kIOPowerAttribute) MUST NOT call IOFramebuffer::setAttribute: setAttributeExt() panics ("framebuffer gated?").
static inline HdmiPowerPlan planHdmiPowerChange(HdmiPowerState &st, uint32_t rawOrdinal)
{
    HdmiPowerPlan p = {};
    const uint32_t target = (rawOrdinal >= 2u) ? 2u : rawOrdinal;
    const uint32_t prev = st.ordinal;
    const bool first = !st.initialized;

    if (!first && target == prev)
        return p;

    p.notifyWillPowerOff = p.notifyDidPowerOff = (prev == 2u && target != 2u);
    p.notifyWillPowerOn  = p.notifyDidPowerOn  = (prev != 2u && target == 2u);
    p.notifyDidWake      = (prev == 0u);
    p.callPowerChange    = !(prev == 0u && target == 1u);
    p.powerOn            = (target == 2u);
    p.systemSleep        = p.callPowerChange && (target == 0u || (target == 2u && (st.systemSleeping || first)));

    if (target != 1u)
        st.systemSleeping = (target == 0u);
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

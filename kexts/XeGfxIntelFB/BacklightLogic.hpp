// Pure 2-field backlight state-transition logic shared between XeGfxIntelFB.kext and host unit tests.
#pragma once
#include <stdint.h>

static constexpr uint32_t kXifbBlMax  = 1024u;
static constexpr uint32_t kXifbBlLMax = 65536u;

enum class XifbBlKey : uint8_t {
    Unknown = 0,
    Brightness,        // gIODisplayBrightnessKey (IODisplay animated fades / display sleep)
    BrightnessProbe,   // gIODisplayBrightnessProbeKey (user slider / Fn+F5 / Fn+F6 target)
    Linear,            // gIODisplayLinearBrightnessKey / UsableLinear / LinearProbe
};

enum class XifbBlAction : uint8_t {
    NotHandled = 0,    // return false (key is not ours)
    NoOp,              // return true, leave hardware PWM untouched
    SetZero,           // call xifbBlSetZero()
    SetPwm,            // call xifbBlSet(pwmValue)
    WakeRestorePwm,    // log wake restore and call xifbBlSet(pwmValue)
};

struct XifbBlDecision {
    XifbBlAction action;
    uint32_t     pwmValue;
};

struct XifbBlState {
    uint32_t lastNonZeroBl = kXifbBlMax;
    bool     blDark        = false;
};

static inline uint32_t xifbBlClamp(uint32_t v)
{
    return v > kXifbBlMax ? kXifbBlMax : v;
}

static inline void xifbBlInitDisplay(XifbBlState &st, int currentHwBl)
{
    st.lastNonZeroBl = currentHwBl > 0 ? xifbBlClamp((uint32_t)currentHwBl) : kXifbBlMax;
    st.blDark        = (currentHwBl == 0);
}

static inline XifbBlDecision xifbBlApplyIntegerSet(XifbBlState &st, XifbBlKey key, uint32_t value)
{
    if (key == XifbBlKey::BrightnessProbe) {
        if (value > 0) {
            const uint32_t v = xifbBlClamp(value);
            st.lastNonZeroBl = v;
            st.blDark        = false;
            return { XifbBlAction::SetPwm, v };
        }
        st.blDark = true;
        return { XifbBlAction::SetZero, 0u };
    }

    if (key == XifbBlKey::Brightness) {
        if (value > 0) {
            const uint32_t v = xifbBlClamp(value);
            // Do NOT overwrite st.lastNonZeroBl: IODisplay fade-out writes descending
            // "brightness" steps (e.g. 700 -> 300 -> 1 -> 0) before display sleep.
            st.blDark = false;
            return { XifbBlAction::SetPwm, v };
        }
        st.blDark = true;
        return { XifbBlAction::SetZero, 0u };
    }

    if (key == XifbBlKey::Linear) {
        if (value == 0) {
            st.blDark = true;
            return { XifbBlAction::SetZero, 0u };
        }
        if (st.blDark && value > 0) {
            uint32_t v = st.lastNonZeroBl
                ? st.lastNonZeroBl
                : (uint32_t)(((uint64_t)value * kXifbBlMax) / kXifbBlLMax);
            if (!v) v = kXifbBlMax / 2u;
            v = xifbBlClamp(v);
            st.blDark = false;
            return { XifbBlAction::WakeRestorePwm, v };
        }
        return { XifbBlAction::NoOp, 0u };
    }

    return { XifbBlAction::NotHandled, 0u };
}

// Commit proposed state transition only after the hardware write result is known.
// If turning backlight ON failed (e.g. BAR0 still in D3 / 0xFFFFFFFF during early wake),
// keep live.blDark = true so subsequent linear-brightness or wake-restore retries succeed
// instead of permanently locking out the backlight as NoOp!
static inline void xifbBlCommitAfterHw(XifbBlState &live, const XifbBlState &proposed,
                                       XifbBlAction action, bool hwOk)
{
    if (action == XifbBlAction::SetPwm || action == XifbBlAction::WakeRestorePwm) {
        live.lastNonZeroBl = proposed.lastNonZeroBl;
        if (hwOk)
            live.blDark = proposed.blDark;
        else
            live.blDark = true;
    } else if (action == XifbBlAction::SetZero) {
        live.blDark = true;
    }
}

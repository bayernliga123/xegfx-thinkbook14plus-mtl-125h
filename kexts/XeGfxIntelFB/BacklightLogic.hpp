// The light of the built-in panel: pure logic, shared by XeGfxIntelFB.kext and the host tests.
#pragma once
#include <stdint.h>

// There is one level, on a linear scale from 0 to 65536: the duty cycle of the panel's PWM. macOS has two names for it. "linear-brightness" is the
// level itself, "brightness" (0 to 1024) is the place of the slider. The two "probe" keys light nothing: CoreDisplay writes one of them and reads the
// other one back at once, which is how it converts between the scales, for the slider and for automatic brightness alike. Then it writes
// "linear-brightness". "dsyp" is the panel's power: off, dimmed before display sleep, on. A panel without "dsyp" gets brightness 255 for "on".
static constexpr uint32_t kXifbBlUserMax = 1024u;
static constexpr uint32_t kXifbBlMax     = 65536u;
static constexpr uint32_t kXifbBlDim     = kXifbBlMax / 1024u;
static constexpr uint8_t  kXifbBlOff = 0, kXifbBlDimmed = 1, kXifbBlOn = 2;   // kIODisplayPowerState...

enum class XifbBlKey : uint8_t { None, User, Linear, UserProbe, LinearProbe, Power };

struct XifbBlState {
    uint32_t level = kXifbBlMax;   // the last level above 0 that was asked for: the panel comes back with it
    bool     dark  = false;        // the slider is at the bottom
    uint8_t  power = kXifbBlOn;
};

struct XifbBlStep {
    bool      ours;                // false: not a key of this panel
    bool      light;               // write xifbBlOut() to the PWM
    XifbBlKey pair;                // this key gets pairValue in the display's parameters, None: no other key changes
    uint32_t  pairValue;
};

// Slider to level: a square law, since a step that is hardly seen at full light is a big one in the dark.
static inline uint32_t xifbBlLevel(uint32_t user)
{
    if (user >= kXifbBlUserMax) return kXifbBlMax;
    const uint32_t v = user * user / 16u;   // 1024 * 1024 / 16 = 65536
    return user && !v ? 1u : v;
}

// Level to slider: the place whose level is nearest. 0 only for level 0.
static inline uint32_t xifbBlUser(uint32_t level)
{
    if (level >= kXifbBlMax) return kXifbBlUserMax;
    uint32_t lo = 0, hi = kXifbBlUserMax;
    while (lo < hi) {
        const uint32_t m = (lo + hi) / 2u;
        if (xifbBlLevel(m) < level) lo = m + 1u; else hi = m;
    }
    return lo > 1u && xifbBlLevel(lo) - level > level - xifbBlLevel(lo - 1u) ? lo - 1u : lo;
}

// 1 to 100 percent of the period: a panel that is on never goes black.
static inline uint32_t xifbBlDuty(uint32_t level, uint32_t period)
{
    if (!level) return 0u;
    if (level > kXifbBlMax) level = kXifbBlMax;
    const uint32_t d = (uint32_t)(((uint64_t)period * (kXifbBlMax + 99ull * level) + 50u * kXifbBlMax) / (100ull * kXifbBlMax));
    return d ? d : 1u;
}

static inline uint32_t xifbBlFromDuty(uint32_t duty, uint32_t period)
{
    if (!duty || !period) return 0u;
    if (duty >= period) return kXifbBlMax;
    const uint64_t x = ((uint64_t)duty * 100u * kXifbBlMax + period / 2u) / period;
    const uint64_t v = x <= kXifbBlMax ? 1u : (x - kXifbBlMax + 49u) / 99u;
    return v ? (uint32_t)v : 1u;
}

static inline uint32_t xifbBlOut(const XifbBlState &s)
{
    if (s.dark || s.power == kXifbBlOff) return 0u;
    return s.power == kXifbBlDimmed && s.level > kXifbBlDim ? kXifbBlDim : s.level;
}

// A 0 is the user's only while the panel is on. One that comes with the panel dimmed or off is a fade: the panel comes back with its level.
static inline void xifbBlDark(XifbBlState &s, uint32_t v)
{
    if (v) s.dark = false;
    else if (s.power == kXifbBlOn) s.dark = true;
}

static inline XifbBlStep xifbBlSetKey(XifbBlState &s, XifbBlKey key, uint32_t v)
{
    switch (key) {
    case XifbBlKey::User:
        // IODisplay writes every parameter again from time to time; the same place must not round the level.
        if (v && v != xifbBlUser(s.level)) s.level = xifbBlLevel(v);
        xifbBlDark(s, v);
        return { true, true, XifbBlKey::Linear, v ? s.level : 0u };
    case XifbBlKey::Linear:
        if (v > kXifbBlMax) v = kXifbBlMax;
        if (v) s.level = v;
        xifbBlDark(s, v);
        return { true, true, XifbBlKey::User, xifbBlUser(v) };
    case XifbBlKey::UserProbe:
        return { true, false, XifbBlKey::LinearProbe, xifbBlLevel(v) };
    case XifbBlKey::LinearProbe:
        return { true, false, XifbBlKey::UserProbe, xifbBlUser(v) };
    case XifbBlKey::Power:
        s.power = v < kXifbBlOn ? (uint8_t)v : kXifbBlOn;
        return { true, true, XifbBlKey::None, 0u };
    default:
        return { false, false, XifbBlKey::None, 0u };
    }
}

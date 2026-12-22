#pragma once
#include "HdmiMode.hpp"

namespace HdmiB {

constexpr uint32_t power = 0x45404u, fuse = 0x42000u;
constexpr uint32_t pipeB = 0x71008u, funcB = 0x61400u, ddiB = 0x64100u, portB = 0x64104u;
constexpr uint32_t pm0 = 0x45230u, pm1 = 0x45234u, holdClock = 0x80000000u;
constexpr uint32_t clockB = 0x641e0u, refRequest = 1u << 29, refAck = 1u << 28;
constexpr uint32_t freqB = 0x64130u, pclkB = 0x641e0u;

struct Timing { uint32_t offset, value; };

static constexpr uint32_t pair(unsigned low, unsigned high) {
    return ((high - 1u) << 16) | (low - 1u);
}

static inline void buildTranscoderTimings(const ModeTiming &m, Timing out[7]) {
    // Display 14: VBLANK_START is unused (set to 1 as verified on boot25..32).
    out[0] = {0x61000u, pair(m.hActive, m.hTotal)};
    out[1] = {0x61004u, pair(m.hActive, m.hTotal)};
    out[2] = {0x61008u, pair(m.hSyncStart, m.hSyncEnd)};
    out[3] = {0x6100cu, pair(m.vActive, m.vTotal)};
    out[4] = {0x61010u, pair(1u, m.vTotal)};
    out[5] = {0x61014u, pair(m.vSyncStart, m.vSyncEnd)};
    out[6] = {0x6101cu, pair(m.vActive, m.hActive)};
}

static inline uint32_t transDdiFuncValue(const ModeTiming &m) {
    // DVI-compatible TMDS, full RGB 8 bpc, Port B (bit 28), 4 lanes (0x6), mode-accurate H/V sync polarity.
    return 0x91000006u | (m.hSyncPos ? 0x10000u : 0u) | (m.vSyncPos ? 0x20000u : 0u);
}

static bool poll(uint32_t reg, uint32_t mask, uint32_t expected) {
    for (int i = 0; i < 200; ++i) {
        uint32_t v = xr(reg);
        if (v == 0xffffffffu) return false;
        if ((v & mask) == expected) return true;
        IODelay(10);
    }
    return false;
}

static bool waitMask(unsigned reg, unsigned mask, unsigned value, unsigned ms) {
    for (unsigned i = 0; i <= ms; ++i) {
        unsigned v = xr(reg);
        if (v != 0xffffffffu && (v & mask) == value) return true;
        if (i < ms) IOSleep(1);
    }
    return false;
}

static unsigned expectedPower = 0xfc0fu;

static bool idleB() {
    return !(xr(0x71008u) & 0xc0000000u) && !(xr(0x61400u) & 0x80000000u) &&
           !(xr(0x71180u) & 0x80000000u) && xr(0x46144u) == 0u && xr(0x64100u) == 0x80u;
}

static unsigned activePlane() {
    if (xr(0x71080u) & 0x8000003fu) return 0x71080u;
    for (unsigned i = 0; i < 7u; ++i)
        if (xr(0x71180u + i * 256u) & 0x80000000u) return 0x71180u + i * 256u;
    return 0u;
}

// Pipe A eDP 90 Hz invariant: never disturb internal panel power, transcoder, DDI, or CDCLK.
static bool panelOK() {
    return xr(power) == expectedPower && xr(0x70008u) == 0xc0000000u && xr(0x60400u) == 0x8a010006u &&
           xr(0x640e0u) == 0xf0008400u && xr(0x46000u) == 0x380264u && !xr(0x45504u);
}

static bool pmIdle() {
    return waitMask(pm1, 1u << 31, 0u, 10u) && waitMask(0x46440u, 1u << 26, 0u, 10u);
}

static bool demand(unsigned a, unsigned b, unsigned x, unsigned y, bool *submittedOut = nullptr) {
    if (submittedOut) *submittedOut = false;
    if (!pmIdle() || xr(pm0) != a || xr(pm1) != b) return false;
    if (a == x && b == y) return true;
    xw(pm0, x);
    xw(pm1, y);
    if (xr(pm0) != x || xr(pm1) != y) {
        if (pmIdle()) {
            if (x != a && xr(pm0) == x) xw(pm0, a);
            if (y != b && xr(pm1) == y) xw(pm1, b);
        }
        return false;
    }
    if (submittedOut) *submittedOut = true;
    xw(pm1, y | 0x80000000u);
    return pmIdle() && xr(pm0) == x && xr(pm1) == y;
}

} // namespace HdmiB

#pragma once
#include "HdmiMode.hpp"

namespace HdmiB {

constexpr uint32_t power = 0x45404u, fuse = 0x42000u;
constexpr uint32_t pipeB = 0x71008u, funcB = 0x61400u, ddiB = 0x64100u, portB = 0x64104u;
constexpr uint32_t pm0 = 0x45230u, pm1 = 0x45234u, holdClock = 0x80000000u;
constexpr uint32_t clockB = 0x641e0u, refRequest = 1u << 29, refAck = 1u << 28;
constexpr uint32_t freqB = 0x64130u, pclkB = 0x641e0u;
constexpr uint32_t dipCtlB = 0x61200u, dipAviDataB = 0x61220u;
constexpr uint32_t dipAviEnable = 1u << 12;
constexpr uint32_t dipEnableMask =
    (1u << 28) | (1u << 23) | (1u << 20) | (1u << 16) | (1u << 12) | (1u << 8) | (1u << 4) | (1u << 0);

// Meteor Lake Display 14 HDMI Audio registers & bitmasks (verified against i915 intel_audio_regs.h & intel_audio.c).
constexpr uint32_t audTsCdclkM = 0x65ea0u, audTsCdclkMEn = 1u << 31, audTsCdclkN = 0x65ea4u;
constexpr uint32_t audTsCdclkMVal = 60u, audTsCdclkNVal = 768u; // CDCLK 307200 * 60 / 24000 = 768
constexpr uint32_t audFreqCntrl = 0x65900u, audFreqGen12 = 0x8010u; // AUD_FREQ_8T | PULLCLKS(0) | BCLK_96M
constexpr uint32_t audPinBufCtl = 0x48414u, audPinBufEnable = 1u << 31;
constexpr uint32_t audPinEldCpVld = 0x650c0u;
constexpr uint32_t audEldValidB = 1u << 4, audOutputEnableB = 1u << 6; // Transcoder B = 1
constexpr uint32_t audCfgB = 0x65100u, audMCtsEnableB = 0x65128u;
constexpr uint32_t audEdidDataB = 0x65150u, audDipEldCtrlB = 0x651b4u;
constexpr uint32_t audCfgNValueIndex = 1u << 29, audCfgNProgEnable = 1u << 28;
constexpr uint32_t audCfgUpperNMask = 0xffu << 20, audCfgPixelClockMask = 0xfu << 16;
constexpr uint32_t audCfgLowerNMask = 0xfffu << 4, audCfgDisableNcts = 1u << 3;
constexpr uint32_t audCfgNMask = audCfgUpperNMask | audCfgLowerNMask;
constexpr uint32_t audMCtsClearMask = (1u << 21) | (1u << 20);
constexpr uint32_t audEldAddrMask = 0x1fu << 5; // IBX/HSW ELD_ACCESS_ADDRESS bits [9:5]

// Matches i915 intel_audio.c hdmi_audio_clock[] (fallback = 1 = 25.2 MHz default per bspec).
static inline uint32_t hdmiAudPixelClockField(uint32_t pclkKhz) {
    struct Entry { uint32_t khz; uint32_t idx; };
    static constexpr Entry kClocks[] = {
        {25175u, 0u},  {25200u, 1u},  {27000u, 2u},  {27027u, 3u},
        {54000u, 4u},  {54054u, 5u},  {74176u, 6u},  {74250u, 7u},
        {148352u, 8u}, {148500u, 9u}, {296703u, 10u}, {297000u, 11u},
        {593407u, 12u}, {594000u, 13u},
    };
    for (const auto &e : kClocks)
        if (e.khz == pclkKhz) return e.idx << 16;
    return 1u << 16;
}

// 48 kHz 24 bpp HDMI ACR N value (i915 hdmi_aud_ncts_24bpp + HDMI 1.4b/2.0 Table 7-2/7-3).
// Non-CEA integer-kHz clocks (e.g. 241500 kHz) use N = 128 * 48000 / 1000 = 6144 -> exact integer CTS = pclkKhz.
static inline uint32_t hdmiAudN48k(uint32_t pclkKhz) {
    switch (pclkKhz) {
    case 25175u:  return 6864u;
    case 74176u:  return 11648u;
    case 148352u: return 5824u;
    case 296703u: return 5824u;
    case 297000u: return 5120u;
    case 593407u: return 5824u;
    case 594000u: return 6144u;
    default:      return 6144u;
    }
}

static inline uint32_t hdmiAudConfigValue(uint32_t pclkKhz) {
    // Use a fixed 48 kHz N until we can sync with the audio stream rate.
    const uint32_t n = hdmiAudN48k(pclkKhz);
    return audCfgNProgEnable |
           hdmiAudPixelClockField(pclkKhz) |
           (((n >> 12) & 0xffu) << 20) |
           ((n & 0xfffu) << 4);
}

static inline bool audioPipeActive() {
    const uint32_t pipe = xr(pipeB);
    return pipe != 0xffffffffu && (pipe & 0xc0000000u) == 0xc0000000u;
}

static inline bool waitVblanks(unsigned count, unsigned frameMs = 17u) {
    if (!count) return true;
    if (!audioPipeActive()) return false;
    unsigned maxWaitMs = frameMs * (count + 2u);
    if (maxWaitMs < 40u) maxWaitMs = 40u;
    if (maxWaitMs > 120u) maxWaitMs = 120u;
    const uint32_t before = xr(0x71040u);
    if (before == 0xffffffffu) return false;
    for (unsigned i = 0u; i < maxWaitMs; ++i) {
        IOSleep(1);
        if (!audioPipeActive()) return false;
        const uint32_t cur = xr(0x71040u);
        if (cur == 0xffffffffu) return false;
        const uint32_t delta = cur - before;
        if (delta >= count && delta < 32u) return true;
    }
    return false;
}

struct Timing { uint32_t offset, value; };

static constexpr uint32_t pair(unsigned low, unsigned high) {
    return ((high - 1u) << 16) | (low - 1u);
}

static inline void buildTranscoderTimings(const ModeTiming &m, Timing out[7]) {
    out[0] = {0x61000u, pair(m.hActive, m.hTotal)};
    out[1] = {0x61004u, pair(m.hActive, m.hTotal)};
    out[2] = {0x61008u, pair(m.hSyncStart, m.hSyncEnd)};
    out[3] = {0x6100cu, pair(m.vActive, m.vTotal)};
    out[4] = {0x61010u, pair(m.vActive, m.vTotal)};
    out[5] = {0x61014u, pair(m.vSyncStart, m.vSyncEnd)};
    out[6] = {0x6101cu, pair(m.vActive, m.hActive)};
}

static inline uint32_t transDdiFuncValue(const ModeTiming &m, bool hdmiMode = false, bool highTmds = false) {
    // Port B (bit 28), 8 bpc, 4 lanes (0x6), HDMI (0<<24) or DVI (1<<24), mode-accurate H/V sync polarity.
    uint32_t v = (hdmiMode ? 0x90000006u : 0x91000006u) |
                 (m.hSyncPos ? 0x10000u : 0u) | (m.vSyncPos ? 0x20000u : 0u);
    if (hdmiMode && highTmds) v |= (1u << 0) | (1u << 4); // HDMI_SCRAMBLING | HIGH_TMDS_CHAR_RATE
    return v;
}

static inline void buildAviInfoFrame(const ModeTiming &m, uint32_t out[8]) {
    const uint8_t vic = matchCtaVic(m);
    uint8_t picAspect = 0u;
    if ((uint32_t)m.hActive * 9u == (uint32_t)m.vActive * 16u) picAspect = 2u;
    else if ((uint32_t)m.hActive * 3u == (uint32_t)m.vActive * 4u) picAspect = 1u;
    uint8_t pb[17] = {};
    pb[0] = 0x82u; // AVI InfoFrame type
    pb[1] = 0x02u; // Version 2
    pb[2] = 0x0du; // Payload length = 13
    pb[3] = 0x00u; // Checksum placeholder
    pb[4] = 0x12u; // RGB (0<<5) | ActiveFormatPresent (1<<4) | Underscan/NoOverscan (2)
    pb[5] = (uint8_t)((picAspect << 4) | 0x08u); // Colorimetry=Default | PictureAspect | ActiveAspect=Same
    pb[6] = 0x88u; // ITC=1 | EC=0 | QuantizationRange=Full(2<<2) | SC=0
    pb[7] = (uint8_t)(vic & 0x7fu);
    pb[8] = 0x00u; // YQ=0 | CN=0 (Graphics) | PR=0
    uint8_t sum = 0u;
    for (unsigned i = 0; i < 17u; ++i) sum = (uint8_t)(sum + pb[i]);
    pb[3] = (uint8_t)(0u - sum);
    // HSW/MTL DIP buffer inserts a reserved/ECC byte at position 3 (DW0[31:24]).
    out[0] = (uint32_t)pb[0] | ((uint32_t)pb[1] << 8) | ((uint32_t)pb[2] << 16);
    out[1] = (uint32_t)pb[3] | ((uint32_t)pb[4] << 8) | ((uint32_t)pb[5] << 16) | ((uint32_t)pb[6] << 24);
    out[2] = (uint32_t)pb[7] | ((uint32_t)pb[8] << 8) | ((uint32_t)pb[9] << 16) | ((uint32_t)pb[10] << 24);
    out[3] = (uint32_t)pb[11] | ((uint32_t)pb[12] << 8) | ((uint32_t)pb[13] << 16) | ((uint32_t)pb[14] << 24);
    out[4] = (uint32_t)pb[15] | ((uint32_t)pb[16] << 8);
    out[5] = out[6] = out[7] = 0u;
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

static bool idleBBadReg(uint32_t &regOut, uint32_t &gotOut) {
    uint32_t v;
    if ((v = xr(0x71008u)) & 0xc0000000u) { regOut = 0x71008u; gotOut = v; return true; }
    if ((v = xr(0x61400u)) & 0x80000000u) { regOut = 0x61400u; gotOut = v; return true; }
    if ((v = xr(0x71180u)) & 0x80000000u) { regOut = 0x71180u; gotOut = v; return true; }
    if ((v = xr(0x46144u)) != 0u)         { regOut = 0x46144u; gotOut = v; return true; }
    if ((v = xr(0x64100u)) != 0x80u)      { regOut = 0x64100u; gotOut = v; return true; }
    return false;
}

static bool idleB() {
    uint32_t r = 0u, g = 0u;
    return !idleBBadReg(r, g);
}

static unsigned activePlane() {
    if (xr(0x71080u) & 0x8000003fu) return 0x71080u;
    for (unsigned i = 0; i < 7u; ++i)
        if (xr(0x71180u + i * 256u) & 0x80000000u) return 0x71180u + i * 256u;
    return 0u;
}

// Pipe A eDP 90 Hz invariant: never disturb internal panel power, transcoder, DDI, or CDCLK.
static bool panelBadReg(uint32_t &regOut, uint32_t &gotOut) {
    uint32_t v;
    if ((v = xr(power)) != expectedPower)     { regOut = power;    gotOut = v; return true; }
    if ((v = xr(0x70008u)) != 0xc0000000u)    { regOut = 0x70008u; gotOut = v; return true; }
    if ((v = xr(0x60400u)) != 0x8a010006u)    { regOut = 0x60400u; gotOut = v; return true; }
    if (((v = xr(0x640e0u)) & ~3u) != 0xf0008400u) { regOut = 0x640e0u; gotOut = v; return true; }
    if ((v = xr(0x46000u)) != 0x380264u)      { regOut = 0x46000u; gotOut = v; return true; }
    if ((v = xr(0x45504u)) != 0u)             { regOut = 0x45504u; gotOut = v; return true; }
    return false;
}

static bool panelOK() {
    uint32_t r = 0u, g = 0u;
    return !panelBadReg(r, g);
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

#pragma once
#include "HdmiMode.hpp"

namespace HdmiB {

constexpr uint32_t power = 0x45404u, fuse = 0x42000u;
constexpr uint32_t pipeB = 0x71008u, funcB = 0x61400u, ddiB = 0x64100u, portB = 0x64104u;
constexpr uint32_t pm0 = 0x45230u, pm1 = 0x45234u, holdClock = 0x80000000u;
constexpr uint32_t clockB = 0x641e0u, refRequest = 1u << 29, refAck = 1u << 28;
constexpr uint32_t freqB = 0x64130u, pclkB = 0x641e0u;
constexpr uint32_t dipCtlB = 0x61200u, dipAviDataB = 0x61220u;
constexpr uint32_t dipDrmDataB = 0x61440u, dipDrmEnable = 1u << 28;
constexpr uint32_t dipVsDataB = 0x61260u, dipVsEnable = 1u << 8;
constexpr uint32_t dipAviEnable = 1u << 12;
constexpr uint32_t dipEnableMask =
    (1u << 28) | (1u << 23) | (1u << 20) | (1u << 16) | (1u << 12) | (1u << 8) | (1u << 4) | (1u << 0);

// Meteor Lake Display 14 HDMI Audio registers & bitmasks (verified against i915 intel_audio_regs.h & intel_audio.c).
constexpr uint32_t audTsCdclkM = 0x65ea0u, audTsCdclkMEn = 1u << 31, audTsCdclkN = 0x65ea4u;
constexpr uint32_t audTsCdclkMVal = 60u;
constexpr uint32_t cdclkCtl = 0x46000u;
static inline unsigned cdclkKhz(uint32_t cdclkValue) {
    // i915 intel_cdclk.c, MTL rates (also EdpStart.hpp): CDCLK_CTL encodes nearest half MHz minus two.
    constexpr unsigned rates[] = {172800, 192000, 307200, 480000, 556800, 652800};
    for (unsigned khz : rates)
        if ((cdclkValue & 0x7ffu) == (khz - 750u) / 500u) return khz;
    return 0u;
}
static inline unsigned pixelLimitKhz(unsigned cdclk) {
    return 2u * cdclk; // i915 intel_cdclk.c: two pixels per CDCLK cycle on MTL.
}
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

static inline void programOutputCsc(bool narrow) {
    if (narrow) {
        // i915 ilk_csc_matrix_limited_range, packed by icl_update_output_csc.
        constexpr uint32_t gain = (235u - 16u) << 4, black = 16u << 4;
        for (unsigned i = 0; i < 3; ++i) xw(0x49168u + 4 * i, 0u);
        xw(0x49150u, gain << 16); // RY/GY
        xw(0x49154u, 0u);         // BY
        xw(0x49158u, gain);       // RU/GU
        xw(0x4915cu, 0u);         // BU
        xw(0x49160u, 0u);         // RV/GV
        xw(0x49164u, gain << 16); // BV
        for (unsigned i = 0; i < 3; ++i) xw(0x49174u + 4 * i, black);
    }
    xw(0x49128u, narrow ? 1u << 30 : 0u); // PIPE_CSC_MODE_B arms the output stage last.
}

static inline void buildAviInfoFrame(const ModeTiming &m, uint32_t out[8], bool hdr = false,
                                     bool vendorVic = false, bool hdmi2 = true, uint64_t listedVics = 0u,
                                     bool narrow = false) {
    uint8_t vic = vendorVic ? 0u : matchCtaVic(m);
    // An HDMI 1.4 display knows VIC 1 to 64 and the ones it lists itself (Linux vic_for_avi_infoframe).
    const bool known = hdmi2 || vic <= 64u || (vic <= 128u && ((listedVics >> (vic - 65u)) & 1u));
    if (!known || (vic > 64u && hdmiVicFromCta(vic, m.pclkKhz))) vic = 0u;
    uint8_t picAspect = 0u;
    if ((uint32_t)m.hActive * 9u == (uint32_t)m.vActive * 16u) picAspect = 2u;
    else if ((uint32_t)m.hActive * 3u == (uint32_t)m.vActive * 4u) picAspect = 1u;
    else if (m.hActive == 720u) picAspect = 2u; // VIC 3 and 18
    uint8_t pb[17] = {};
    pb[0] = 0x82u; // AVI InfoFrame type
    pb[1] = 0x02u; // Version 2
    pb[2] = 0x0du; // Payload length = 13
    pb[3] = 0x00u; // Checksum placeholder
    pb[4] = 0x12u; // RGB (0<<5) | ActiveFormatPresent (1<<4) | Underscan/NoOverscan (2)
    pb[5] = (uint8_t)((picAspect << 4) | 0x08u); // Colorimetry=Default | PictureAspect | ActiveAspect=Same
    pb[6] = narrow ? 0x84u : 0x88u; // ITC=1, Q=1 (limited) or 2 (full)
    if (hdr) {
        pb[5] |= 3u << 6; // extended colorimetry
        pb[6] |= 6u << 4; // BT.2020 RGB, preserve Q and ITC
    }
    pb[7] = (uint8_t)(vic & 0x7fu);
    pb[8] = !narrow && hdmi2 ? 0x40u : 0u;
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

static inline bool buildVendorInfoFrame(uint8_t hdmiVic, uint32_t out[8]) {
    if (!hdmiVic || hdmiVic > 4u) {
        for (unsigned i = 0; i < 8u; ++i) out[i] = 0u;
        return false;
    }
    // HDMI 1.4b extended resolution. As for AVI, DW0's high byte is reserved for ECC.
    const uint8_t checksum = (uint8_t)(0u - (0x81u + 1u + 5u + 0x03u + 0x0cu + 0x20u + hdmiVic));
    out[0] = 0x00050181u;
    out[1] = 0x000c0300u | checksum;
    out[2] = 0x20u | ((uint32_t)hdmiVic << 8);
    out[3] = out[4] = out[5] = out[6] = out[7] = 0u;
    return true;
}

// Type 0x87, version 1, length 26, ECC hole, checksum and an all-zero SDR payload.
static constexpr uint32_t sdrExit[8] = {0x001a0187u, 0x5eu};

static inline void packDrmInfoFrame(const uint16_t xy[8], uint32_t maximum, uint32_t minimum,
                                    uint16_t maxCLL, uint16_t maxFALL, uint32_t out[8]) {
    // Intel reserves byte 3 for ECC. DB1 = ST 2084, DB2 = metadata type 1 (code 0).
    uint8_t bytes[32] = {0x87, 1, 26, 0, 0, 2};
    auto put = [&](unsigned pos, uint32_t value) {
        bytes[pos] = (uint8_t)value;
        bytes[pos + 1] = (uint8_t)(value >> 8);
    };
    for (unsigned i = 0; i < 8; ++i) put(7 + 2 * i, xy[i]);
    put(23, maximum > 65535u ? 65535u : maximum);
    put(25, minimum > 65535 ? 65535 : minimum);
    put(27, maxCLL);
    put(29, maxFALL);
    uint8_t sum = 0;
    for (uint8_t b : bytes) sum += b;
    bytes[4] = (uint8_t)(0u - sum);
    for (unsigned i = 0; i < 8; ++i) {
        const uint8_t *b = bytes + 4 * i;
        out[i] = (uint32_t)b[0] | ((uint32_t)b[1] << 8) | ((uint32_t)b[2] << 16) | ((uint32_t)b[3] << 24);
    }
}

static inline void buildDrmInfoFrame(const SinkCaps &caps, uint32_t out[8]) {
    // Sink average is not content MaxFALL. Both content levels stay unknown.
    packDrmInfoFrame(caps.chromaticity, caps.maxNits(), caps.minNitsE4(), 0, 0, out);
}

static inline void writeDip(uint32_t reg, const uint32_t words[8]) {
    // The header transfers the whole packet to the transcoder clock domain.
    for (unsigned i = 1; i < 8; ++i) xw(reg + 4 * i, words[i]);
    xw(reg, words[0]);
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

// Display 14 DDI B must be idle (bit 7), with no clock route or enabled plane.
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

// Captured under hwLock at every start while the panel is lit, compared until that link is taken down. Never learn from a failed check.
struct PanelBaseline {
    unsigned pipe, func, buf, clock, cd, pll, wells;

    bool bad(uint32_t &reg, uint32_t &got, unsigned raised = 0) {
        const unsigned pw = xr(power);
        // HDMI can release boot PW_2/B/C. All other well pairs belong to firmware.
        const unsigned fixed = pw & ~0xf00cu;
        auto fail = [&](unsigned r, unsigned v) { reg = r; got = v; return true; };
        if ((raised && pw != raised) || (pipe && fixed != wells)) return fail(power, pw);
        const unsigned dc = xr(0x45504);
        if (dc) return fail(0x45504, dc);
        constexpr unsigned psr[] = {0x60800, 0x60900};
        for (unsigned r : psr) {
            const unsigned v = xr(r);
            if (v & 0x80000000u) return fail(r, v);
        }
        const unsigned p = xr(0x70008), f = xr(0x60400), b = xr(0x64000);
        const unsigned c = xr(0x640e0), d = xr(cdclkCtl), l = xr(0x46070);
        // PIPECONF enabled and active, TRANS_DDI_FUNC_CTL enabled on port A in DP SST mode.
        if (p == ~0u || (p >> 30) != 3 || (pipe && p != pipe)) return fail(0x70008, p);
        const unsigned width = f & 14;
        if (f >> 24 != 0x8a || (width != 0 && width != 2 && width != 6) ||
            (f & 0x400000) || (pipe && f != func)) return fail(0x60400, f);
        if (b == ~0u || !(b & 0x80000000u) || (pipe && b != buf))
            return fail(0x64000, b);
        const unsigned route = xr(0x46140);
        if (route != 0x10000000) return fail(0x46140, route);
        // EdpStart::plan: lane reversal selects the other C10 PLL and reference handshake.
        const unsigned locked = b & 0x10000 ? 0x0f008500u : 0xf0008400u;
        if ((c & 0xff00f500u) != locked || (pipe && c != clock)) return fail(0x640e0, c);
        if (!cdclkKhz(d) || (pipe && d != cd)) return fail(cdclkCtl, d);
        if ((l & 0xc0c00000u) != 0xc0000000u || !(l & 255) || (pipe && l != pll))
            return fail(0x46070, l);
        if (!pipe) *this = {p, f, b, c, d, l, fixed};
        return false;
    }
};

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

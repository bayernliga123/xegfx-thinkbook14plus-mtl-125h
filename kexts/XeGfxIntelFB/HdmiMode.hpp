#pragma once
#include <stddef.h>
#include <stdint.h>

namespace HdmiB {

inline uint32_t gSourceTmdsKhz = 0; // Set before publishing XIFBHDMIRequested. Zero means platform limit.
static constexpr uint32_t kMaxPclkKhz = 594000u;
static constexpr uint32_t kMaxEdidBlocks = 4u;
static constexpr uint32_t kMaxEdidBytes = kMaxEdidBlocks * 128u;
static constexpr uint32_t kMaxModes = 32u;
static constexpr uint32_t kExternalSlot0 = 0x30000000u;
static constexpr uint32_t kExternalSlot1 = 0x32000000u;
static constexpr uint32_t kExternalSlotBytes = 0x02000000u; // 32 MiB per slot (fits 3840x2160x4 = 33,177,600 B)
static constexpr uint32_t kExternalTotalBytes = 0x04000000u; // 64 MiB total [0x30000000, 0x34000000)
static constexpr uint32_t kNvK5TimingTag = 0x4b350001u;

struct ModeTiming {
    uint32_t pclkKhz;        // exact table/mode pixel clock in kHz
    uint16_t hActive;
    uint16_t hSyncStart;
    uint16_t hSyncEnd;
    uint16_t hTotal;
    uint16_t vActive;
    uint16_t vSyncStart;
    uint16_t vSyncEnd;
    uint16_t vTotal;
    uint8_t  hSyncPos;       // 1 = positive, 0 = negative
    uint8_t  vSyncPos;       // 1 = positive, 0 = negative
    uint8_t  preferred;      // 1 = preferred startup mode
    uint8_t  reserved;
    uint32_t refreshMilliHz; // exact (pclkKhz * 1,000,000) / (hTotal * vTotal)
};

struct C10PllEntry {
    uint32_t clockKhz;
    uint8_t  pll[20];
    uint8_t  cmn;
    uint8_t  tx;
};

static inline uint32_t modeStride(uint32_t w) {
    return (w * 4u + 63u) & ~63u;
}

static inline uint32_t modeFrameBytes(uint32_t w, uint32_t h) {
    const uint64_t raw = (uint64_t)modeStride(w) * (uint64_t)h;
    if (raw == 0 || raw > kExternalSlotBytes) return 0u;
    const uint64_t aligned = (raw + 4095ull) & ~4095ull;
    return aligned <= kExternalSlotBytes ? (uint32_t)aligned : 0u;
}

static inline uint32_t calcRefreshMilliHz(uint32_t pclkKhz, uint32_t hTotal, uint32_t vTotal) {
    const uint64_t denom = (uint64_t)hTotal * (uint64_t)vTotal;
    if (!denom || !pclkKhz) return 0u;
    return (uint32_t)(((uint64_t)pclkKhz * 1000000ull + denom / 2ull) / denom);
}

static inline uint64_t modeFrameNs(const ModeTiming &m) {
    if (!m.pclkKhz || !m.hTotal || !m.vTotal) return 16666667ull;
    const uint64_t pixels = (uint64_t)m.hTotal * (uint64_t)m.vTotal;
    return (pixels * 1000000ull + (uint64_t)m.pclkKhz / 2ull) / (uint64_t)m.pclkKhz;
}

static inline uint32_t modeRefreshFixed16(const ModeTiming &m) {
    const uint32_t mhz = m.refreshMilliHz ? m.refreshMilliHz : calcRefreshMilliHz(m.pclkKhz, m.hTotal, m.vTotal);
    return (uint32_t)(((uint64_t)mhz * 65536ull + 500ull) / 1000ull);
}

static inline ModeTiming default1080p60() {
    ModeTiming m = {};
    m.pclkKhz = 148500u;
    m.hActive = 1920u; m.hSyncStart = 2008u; m.hSyncEnd = 2052u; m.hTotal = 2200u;
    m.vActive = 1080u; m.vSyncStart = 1084u; m.vSyncEnd = 1089u; m.vTotal = 1125u;
    m.hSyncPos = 1u; m.vSyncPos = 1u; m.preferred = 1u;
    m.refreshMilliHz = 60000u;
    return m;
}

static inline void fillNvrmTiming(const ModeTiming &m, uint32_t out[13]) {
    out[0]  = kNvK5TimingTag;
    out[1]  = m.pclkKhz * 1000u;
    out[2]  = m.hActive;
    out[3]  = m.hSyncStart;
    out[4]  = m.hSyncEnd;
    out[5]  = m.hTotal;
    out[6]  = m.vActive;
    out[7]  = m.vSyncStart;
    out[8]  = m.vSyncEnd;
    out[9]  = m.vTotal;
    out[10] = m.refreshMilliHz ? m.refreshMilliHz : calcRefreshMilliHz(m.pclkKhz, m.hTotal, m.vTotal);
    out[11] = m.hSyncPos ? 1u : 0u;
    out[12] = m.vSyncPos ? 1u : 0u;
}

// Verbatim Meteor Lake C10 HDMI TMDS PLL tables from Linux i915 intel_cx0_phy.c.
static constexpr C10PllEntry kMtlC10HdmiTables[] = {
    {25200u,  {0x04,0x00,0xb2,0x00,0x00,0x00,0x00,0x00,0x20,0x01,0x00,0x00,0x00,0x00,0x00,0x0d,0x06,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {27000u,  {0x34,0x00,0xc0,0x00,0x00,0x00,0x00,0x00,0x20,0x01,0x00,0x00,0x80,0x00,0x00,0x0d,0x06,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {27027u,  {0x34,0x00,0xc0,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xcc,0x9c,0xcb,0xcc,0x0d,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {28320u,  {0x04,0x00,0xcc,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x00,0x00,0x00,0x0d,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {30240u,  {0x04,0x00,0xdc,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x00,0x00,0x00,0x0d,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {31500u,  {0xf4,0x00,0x62,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0xa0,0x00,0x00,0x0c,0x09,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {36000u,  {0xc4,0x00,0x76,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x00,0x00,0x00,0x0c,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {40000u,  {0xb4,0x00,0x86,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0x55,0x55,0x55,0x0c,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {49500u,  {0x74,0x00,0xae,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x20,0x00,0x00,0x0c,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {50000u,  {0x74,0x00,0xb0,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xaa,0x2a,0xa9,0xaa,0x0c,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {57284u,  {0x34,0x00,0xce,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x77,0x57,0x77,0x77,0x0c,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {58000u,  {0x34,0x00,0xd0,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0xd5,0x55,0x55,0x0c,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {65000u,  {0xf4,0x00,0x66,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0xb5,0x55,0x55,0x0b,0x09,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {71000u,  {0xf4,0x00,0x72,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0xf5,0x55,0x55,0x0b,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {74176u,  {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x44,0x44,0x44,0x44,0x0b,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {74250u,  {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0x01,0x00,0x00,0x58,0x00,0x00,0x0b,0x06,0x0f,0x85,0x23}, 0x01u, 0x10u},
    {75000u,  {0xf4,0x00,0x7c,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x20,0x00,0x00,0x0b,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {78750u,  {0xb4,0x00,0x84,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x08,0x00,0x00,0x0b,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {85500u,  {0xb4,0x00,0x92,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x10,0x00,0x00,0x0b,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {88750u,  {0x74,0x00,0x98,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xaa,0x72,0xa9,0xaa,0x0b,0x09,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {106500u, {0x34,0x00,0xbc,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0xf0,0x00,0x00,0x0b,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {108000u, {0x34,0x00,0xc0,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x80,0x00,0x00,0x0b,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {115500u, {0x34,0x00,0xd0,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x50,0x00,0x00,0x0b,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {119000u, {0x34,0x00,0xd6,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0xf5,0x55,0x55,0x0b,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {135000u, {0xf4,0x00,0x6c,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x50,0x00,0x00,0x0a,0x09,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {138500u, {0xf4,0x00,0x70,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xaa,0x22,0xa9,0xaa,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {147160u, {0xf4,0x00,0x78,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0xa5,0x55,0x55,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {148352u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x44,0x44,0x44,0x44,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {148500u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0x01,0x00,0x00,0x58,0x00,0x00,0x0a,0x06,0x0f,0x85,0x23}, 0x01u, 0x10u},
    {154000u, {0xb4,0x00,0x80,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0x35,0x55,0x55,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {162000u, {0xb4,0x00,0x88,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x60,0x00,0x00,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {167000u, {0xb4,0x00,0x8c,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xaa,0xfa,0xa9,0xaa,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {197802u, {0x74,0x00,0xae,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x99,0x05,0x98,0x99,0x0a,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {198000u, {0x74,0x00,0xae,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x20,0x00,0x00,0x0a,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {209800u, {0x34,0x00,0xba,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0x45,0x55,0x55,0x0a,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {241500u, {0x34,0x00,0xda,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0xc8,0x00,0x00,0x0a,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {262750u, {0xf4,0x00,0x68,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xaa,0x6c,0xa9,0xaa,0x09,0x09,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {268500u, {0xf4,0x00,0x6a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0xec,0x00,0x00,0x09,0x09,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {296703u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x33,0x44,0x33,0x33,0x09,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {297000u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x00,0x58,0x00,0x00,0x09,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {319750u, {0xb4,0x00,0x86,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0xaa,0x44,0xa9,0xaa,0x09,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {497750u, {0x34,0x00,0xe2,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0x9f,0x55,0x55,0x09,0x08,0xcf,0x84,0x23}, 0x01u, 0x10u},
    {592000u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x55,0x15,0x55,0x55,0x08,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {593407u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0xff,0xff,0x3b,0x44,0xba,0xbb,0x08,0x08,0x8f,0x84,0x23}, 0x01u, 0x10u},
    {594000u, {0xf4,0x00,0x7a,0x00,0x00,0x00,0x00,0x00,0x20,0x01,0x00,0x00,0x58,0x00,0x00,0x08,0x06,0x0f,0x85,0x23}, 0x01u, 0x10u},
};

constexpr unsigned kHdrOffset = 0x100u;
static_assert(kMaxModes < kHdrOffset, "HDR mode IDs must be disjoint");

// CTA-861 luminance in Q24 cd/m². Keep the fraction for the minimum calculation.
static inline uint64_t luminanceQ24(unsigned code) {
    if (!code || code > 255u) return 0;
    // 2^(1/32), 2^(2/32), ... 2^(16/32), rounded to Q24.
    constexpr uint32_t factors[] = {17144589, 17520007, 18295684, 19951585, 23726566};
    uint64_t n = 1u << 24;
    for (unsigned i = 0; i < 5; ++i)
        if (code & (1u << i)) n = (n * factors[i] + (1u << 23)) >> 24;
    return (50u * n) << (code / 32);
}

struct SinkCaps {
    uint8_t eotf = 0, staticMetadata = 0, dc420 = 0;
    bool bt2020Rgb = false, bt2020Ycc = false, bt2020Cycc = false;
    uint8_t maxCode = 0, avgCode = 0, minCode = 0;
    uint16_t chromaticity[8] = {}; // R, G, B, white x/y in units of 0.00002
    uint32_t linkLimitKhz() const {
        if (!hasHdmi) return 165000u;   // DVI 1.0: one link carries no more (i915 hdmi_port_clock_limit)
        uint32_t limit = scdc ? kMaxPclkKhz : 340000u;
        if (gSourceTmdsKhz && gSourceTmdsKhz < limit) limit = gSourceTmdsKhz;
        return maxTmdsKhz < limit ? maxTmdsKhz : limit;
    }
    bool hdr10() const { return hasHdmi && (eotf & 4u) && (staticMetadata & 1u) && bt2020Rgb; }   // we send BT.2020 as RGB
    uint32_t maxNits() const { return (uint32_t)((luminanceQ24(maxCode) + (1u << 23)) >> 24); }
    uint32_t avgNits() const { return (uint32_t)((luminanceQ24(avgCode) + (1u << 23)) >> 24); }
    uint32_t minNitsE4() const {
        // Lmax * (code/255)^2 / 100, in units of 0.0001 cd/m².
        constexpr uint64_t div = 255ull * 255 << 24;
        return (luminanceQ24(maxCode) * minCode * minCode * 100 + div / 2) / div;
    }
    bool hasHdmi = false;
    bool hdmiForum = false;
    bool y420 = false;
    bool isHdmi2() const { return scdc || y420 || dc420; }
    bool hdrOptIn = false; // Preserve legacy SDR AVI bytes unless HDR was requested.
    bool rgbQuantSelectable = false;
    uint64_t listedVics = 0; // VIC 65 (bit 0) to 128 in the video data blocks
    bool hasHdmiVsdb = false; // HDMI Licensing OUI 00-0C-03, and the display knows vendor InfoFrames.
    bool scdc = false;
    uint32_t maxTmdsKhz = 300000u;
    bool hasBasicAudio = false;
    uint8_t ceaRev = 0u;
    uint8_t sadBytes[15] = {}; // up to 5 x 3-byte CTA-861 Short Audio Descriptors
    uint8_t sadCount = 0u;
    uint8_t speakerAlloc = 0u; // CTA-861 Speaker Allocation byte 0 (tag == 4)
    uint8_t mfgId[2] = {};     // Base EDID bytes 8..9
    uint8_t prodCode[2] = {};  // Base EDID bytes 10..11
    char monitorName[16] = {}; // From base EDID 0xfc descriptor (up to 16 bytes)
    uint8_t monitorNameLen = 0u;
};

// Strict i915 C10 PLL lookup.
// allowDtdQuant: EDID DTD pixel clocks are quantized to 10 kHz, so accept |delta| <= 10 kHz only for DTDs.
static inline const C10PllEntry *findC10Pll(uint32_t pclkKhz, bool allowDtdQuant = false) {
    if (!pclkKhz || pclkKhz > kMaxPclkKhz) return nullptr;
    for (const auto &e : kMtlC10HdmiTables) {
        if (e.clockKhz == pclkKhz) return &e;
    }
    if (!allowDtdQuant) return nullptr;
    const C10PllEntry *best = nullptr;
    uint32_t bestDelta = 11u;
    for (const auto &e : kMtlC10HdmiTables) {
        const uint32_t d = e.clockKhz > pclkKhz ? (e.clockKhz - pclkKhz) : (pclkKhz - e.clockKhz);
        if (d < bestDelta) { bestDelta = d; best = &e; }
    }
    return best;
}

// Mirrors i915 intel_c10pll_calc_port_clock (refclk = 38400 kHz) for verification/unit-testing.
static inline uint32_t c10CalcPortClock(const C10PllEntry &e) {
    const uint32_t refclk = 38400u;
    uint32_t fracQuot = 0, fracRem = 0, fracDen = 1;
    if (e.pll[0] & 0x10u) { // C10_PLL0_FRACEN
        fracQuot = ((uint32_t)e.pll[12] << 8) | e.pll[11];
        fracRem  = ((uint32_t)e.pll[14] << 8) | e.pll[13];
        fracDen  = ((uint32_t)e.pll[10] << 8) | e.pll[9];
        if (!fracDen) fracDen = 1u;
    }
    const uint32_t mult = ((((uint32_t)(e.pll[3] & 0x03u) << 8) | e.pll[2]) >> 1) + 16u;
    const uint32_t txClkDiv = e.pll[15] & 0x07u; // C10_PLL15_TXCLKDIV_MASK bits 2:0
    const uint32_t hdmiDiv  = (e.pll[15] >> 3) & 0x07u; // C10_PLL15_HDMIDIV_MASK bits 5:3
    const uint64_t remTerm = ((uint64_t)refclk * fracRem + fracDen / 2u) / fracDen;
    const uint64_t num = (uint64_t)refclk * (((uint64_t)mult << 16) + fracQuot) + remTerm;
    const uint64_t den = 10ull << (txClkDiv + 16u);
    uint64_t clk = (num + den / 2ull) / den;
    if (hdmiDiv) clk *= 2ull;
    return (uint32_t)clk;
}

static inline bool validEdidBlockChecksum(const uint8_t *blk) {
    uint8_t sum = 0;
    for (unsigned i = 0; i < 128u; ++i) sum = (uint8_t)(sum + blk[i]);
    return sum == 0u;
}

// Validate 128B..512B EDID safely. Returns true if at least block 0 is valid, sets *validBlocksOut (1..4).
static inline bool validEdid(const uint8_t *e, unsigned len, unsigned *validBlocksOut = nullptr) {
    if (validBlocksOut) *validBlocksOut = 0u;
    if (!e || len < 128u || (len & 127u) != 0u || len > kMaxEdidBytes) return false;
    if (e[0] != 0x00u || e[7] != 0x00u) return false;
    for (unsigned i = 1u; i <= 6u; ++i)
        if (e[i] != 0xffu) return false;
    if (!validEdidBlockChecksum(e)) return false;
    const unsigned availBlocks = len / 128u;
    unsigned declaredBlocks = (unsigned)e[126] + 1u;
    if (declaredBlocks > availBlocks) declaredBlocks = availBlocks;
    if (declaredBlocks > kMaxEdidBlocks) declaredBlocks = kMaxEdidBlocks;
    unsigned good = 1u;
    for (unsigned b = 1u; b < declaredBlocks; ++b) {
        if (!validEdidBlockChecksum(e + b * 128u)) return false;
        ++good;
    }
    if (good > 1u && good < availBlocks) {
        // Only the first data block of CTA extension one can extend the count.
        const uint8_t *cta = e + 128u;
        const unsigned cnt = cta[4] & 31u;
        if (cta[0] == 2u && cta[1] >= 3u && cta[2] <= 127u && cta[2] >= 5u + cnt &&
            (cta[4] >> 5) == 7u && cnt >= 2u && cta[5] == 0x78u) {
            while (good <= cta[6] && good < availBlocks && validEdidBlockChecksum(e + good * 128u))
                ++good;
        }
    }
    if (validBlocksOut) *validBlocksOut = good;
    return true;
}

static inline unsigned readEdidBlock(const uint8_t *e, unsigned edidLen, int index, unsigned block,
                                     uint8_t *dst, size_t capacity) {
    if (index != 0 || !e || !dst || !capacity || block == 0u) return 0u;
    unsigned validBlocks = 0u;
    if (!validEdid(e, edidLen, &validBlocks) || block > validBlocks) return 0u;
    const unsigned n = capacity < 128u ? (unsigned)capacity : 128u;
    const uint8_t *src = e + (block - 1u) * 128u;
    for (unsigned i = 0; i < n; ++i) dst[i] = src[i];
    return n;
}

static inline bool modeValid(const ModeTiming &m, bool allowDtdQuant = false) {
    if (m.hActive < 640u || m.hActive > 4096u || m.vActive < 480u || m.vActive > 2160u) return false;
    if ((m.hActive & 1u) || (m.vActive & 1u)) return false;
    if (m.hSyncStart <= m.hActive || m.hSyncEnd <= m.hSyncStart || m.hTotal <= m.hSyncEnd) return false;
    if (m.vSyncStart <= m.vActive || m.vSyncEnd <= m.vSyncStart || m.vTotal <= m.vSyncEnd) return false;
    if (!modeFrameBytes(m.hActive, m.vActive)) return false;
    const C10PllEntry *pll = findC10Pll(m.pclkKhz, allowDtdQuant);
    return pll && (!gSourceTmdsKhz || pll->clockKhz <= gSourceTmdsKhz);
}

static inline bool addModeUnique(ModeTiming *out, unsigned &count, unsigned maxModes,
                                 ModeTiming m, bool allowDtdQuant, uint32_t maxPclkKhz = kMaxPclkKhz) {
    if (count >= maxModes) return false;
    const C10PllEntry *pll = findC10Pll(m.pclkKhz, allowDtdQuant);
    if (!pll || pll->clockKhz > maxPclkKhz) return false;
    m.pclkKhz = pll->clockKhz;
    if (!modeValid(m, false)) return false;
    m.refreshMilliHz = calcRefreshMilliHz(m.pclkKhz, m.hTotal, m.vTotal);
    if (m.refreshMilliHz < 23000u || m.refreshMilliHz > 145000u) return false;
    // 60 and 59.94 Hz are two rates (CTA-861, 1000/1001), 59.89 and 59.90 Hz two timings of one: nearer than half that step.
    for (unsigned i = 0; i < count; ++i) {
        const uint32_t a = out[i].refreshMilliHz, b = m.refreshMilliHz;
        if (out[i].hActive == m.hActive && out[i].vActive == m.vActive && (a > b ? a - b : b - a) * 2002u < b)
            return false;
    }
    out[count++] = m;
    return true;
}

static inline bool parseDtd(const uint8_t *d, ModeTiming &m) {
    const uint32_t pclk10 = (uint32_t)d[0] | ((uint32_t)d[1] << 8);
    if (!pclk10) return false;
    if (d[17] & 0x80u) return false; // interlaced rejected
    const uint16_t ha = (uint16_t)(d[2] | ((d[4] & 0xf0u) << 4));
    const uint16_t hb = (uint16_t)(d[3] | ((d[4] & 0x0fu) << 8));
    const uint16_t va = (uint16_t)(d[5] | ((d[7] & 0xf0u) << 4));
    const uint16_t vb = (uint16_t)(d[6] | ((d[7] & 0x0fu) << 8));
    const uint16_t hso = (uint16_t)(d[8] | ((d[11] & 0xc0u) << 2));
    const uint16_t hsp = (uint16_t)(d[9] | ((d[11] & 0x30u) << 4));
    const uint16_t vso = (uint16_t)((d[10] >> 4) | ((d[11] & 0x0cu) << 2));
    const uint16_t vsp = (uint16_t)((d[10] & 0x0fu) | ((d[11] & 0x03u) << 4));
    if (!ha || !va || !hb || !vb || !hsp || !vsp) return false;
    m = {};
    m.pclkKhz    = pclk10 * 10u;
    m.hActive    = ha;
    m.hSyncStart = (uint16_t)(ha + hso);
    m.hSyncEnd   = (uint16_t)(ha + hso + hsp);
    m.hTotal     = (uint16_t)(ha + hb);
    m.vActive    = va;
    m.vSyncStart = (uint16_t)(va + vso);
    m.vSyncEnd   = (uint16_t)(va + vso + vsp);
    m.vTotal     = (uint16_t)(va + vb);
    // Digital separate sync bits [4:3] == 0b11 -> bit 2 = VSync+, bit 1 = HSync+
    if ((d[17] & 0x18u) == 0x18u) {
        m.vSyncPos = (d[17] & 0x04u) ? 1u : 0u;
        m.hSyncPos = (d[17] & 0x02u) ? 1u : 0u;
    } else {
        m.hSyncPos = 1u; m.vSyncPos = 1u;
    }
    return true;
}

// Standard progressive CTA-861 VIC timings with exact MTL C10 HDMI PLL tables.
static inline bool ctaVicTiming(uint8_t vic, ModeTiming &m) {
    m = {};
    switch (vic) {
    case 1:   // 640x480@60
        m = {25200u, 640, 656, 752, 800, 480, 490, 492, 525, 0, 0, 0, 0, 0}; return true;
    case 2: case 3: // 720x480@60
        m = {27000u, 720, 736, 798, 858, 480, 489, 495, 525, 0, 0, 0, 0, 0}; return true;
    case 4:   // 1280x720@60
        m = {74250u, 1280, 1390, 1430, 1650, 720, 725, 730, 750, 1, 1, 0, 0, 0}; return true;
    case 16:  // 1920x1080@60
        m = {148500u, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 17: case 18: // 720x576@50
        m = {27000u, 720, 732, 796, 864, 576, 581, 586, 625, 0, 0, 0, 0, 0}; return true;
    case 19:  // 1280x720@50
        m = {74250u, 1280, 1720, 1760, 1980, 720, 725, 730, 750, 1, 1, 0, 0, 0}; return true;
    case 31:  // 1920x1080@50
        m = {148500u, 1920, 2448, 2492, 2640, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 32:  // 1920x1080@24
        m = {74250u, 1920, 2558, 2602, 2750, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 33:  // 1920x1080@25
        m = {74250u, 1920, 2448, 2492, 2640, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 34:  // 1920x1080@30
        m = {74250u, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 63:  // 1920x1080@120
        m = {297000u, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 64:  // 1920x1080@100
        m = {297000u, 1920, 2448, 2492, 2640, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true;
    case 90:  // 2560x1080@60
        m = {198000u, 2560, 2808, 2852, 3000, 1080, 1084, 1089, 1100, 1, 1, 0, 0, 0}; return true;
    case 93:  // 3840x2160@24
        m = {297000u, 3840, 5116, 5204, 5500, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 94:  // 3840x2160@25
        m = {297000u, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 95:  // 3840x2160@30
        m = {297000u, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 96:  // 3840x2160@50
        m = {594000u, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 97:  // 3840x2160@60
        m = {594000u, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 98:  // 4096x2160@24
        m = {297000u, 4096, 5116, 5204, 5500, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 99:  // 4096x2160@25
        m = {297000u, 4096, 5064, 5152, 5280, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 100: // 4096x2160@30
        m = {297000u, 4096, 4184, 4272, 4400, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 101: // 4096x2160@50
        m = {594000u, 4096, 5064, 5152, 5280, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    case 102: // 4096x2160@60
        m = {594000u, 4096, 4184, 4272, 4400, 2160, 2168, 2178, 2250, 1, 1, 0, 0, 0}; return true;
    default:
        return false;
    }
}

static inline uint8_t matchCtaVic(const ModeTiming &m) {
    if (!m.pclkKhz) return 0u;
    static constexpr uint8_t kVics[] = {
        1, 3, 4, 16, 18, 19, 31, 32, 33, 34, 63, 64, 90, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102
    };
    for (uint8_t vic : kVics) {
        ModeTiming ref;
        if (!ctaVicTiming(vic, ref) ||
            ref.hActive != m.hActive || ref.hTotal != m.hTotal ||
            ref.vActive != m.vActive || ref.vTotal != m.vTotal)
            continue;
        if (ref.hSyncStart != m.hSyncStart || ref.hSyncEnd != m.hSyncEnd ||
            ref.vSyncStart != m.vSyncStart || ref.vSyncEnd != m.vSyncEnd ||
            ref.hSyncPos != m.hSyncPos || ref.vSyncPos != m.vSyncPos)
            continue;
        const uint32_t period = 1000000000u / m.pclkKhz;
        if (period == 1000000000u / ref.pclkKhz) return vic;
        const uint32_t total = (uint32_t)ref.hTotal * ref.vTotal;
        const uint32_t hz = ref.pclkKhz * 1000u;
        if (((hz + total / 2u) / total) % 6u) continue;
        // Only 720x480 is listed at the lower of the two rates.
        const uint32_t other = hz % total ? (ref.pclkKhz * 1001u + 500u) / 1000u : (hz + 500u) / 1001u;
        if (period == 1000000000u / other) return vic;
    }
    return 0u;
}

static inline bool narrowRgb(const SinkCaps &caps, const ModeTiming &m) {
    return caps.hasHdmi && !caps.rgbQuantSelectable && matchCtaVic(m) > 1u;
}

static inline uint8_t hdmiVicFromCta(uint8_t vic, uint32_t khz) {
    // HDMI 1.4b extended resolutions: only UHD 24 and 30 have fractional variants.
    switch (vic) {
    case 93: return 3u;
    case 94: return 2u;
    case 95: return 1u;
    case 98: return khz && 1000000000u / khz == 1000000000u / 297000u ? 4u : 0u;
    default: return 0u;
    }
}

static inline uint8_t matchHdmiVic(const ModeTiming &m) {
    return hdmiVicFromCta(matchCtaVic(m), m.pclkKhz);
}

static inline SinkCaps parseSinkCaps(const uint8_t *e, unsigned len) {
    SinkCaps caps = {};
    uint32_t hfMaxKhz = 0u, legacyMaxKhz = 0u;
    bool video = false;
    unsigned validBlocks = 0u;
    if (!validEdid(e, len, &validBlocks)) return caps;
    for (unsigned i = 0; i < 8; ++i) {
        unsigned xy = ((unsigned)e[27 + i] << 2) | ((e[25 + i / 4] >> (6 - 2 * (i % 4))) & 3u);
        caps.chromaticity[i] = (uint16_t)((xy * 50000u + 512u) / 1024u);
    }
    unsigned lumCount = 0;
    caps.mfgId[0] = e[8];
    caps.mfgId[1] = e[9];
    caps.prodCode[0] = e[10];
    caps.prodCode[1] = e[11];

    // Base EDID 0xfc Display Product Name descriptor (up to 13 ASCII bytes, LF-terminated).
    for (unsigned slot = 0u; slot < 4u; ++slot) {
        const uint8_t *d = e + 54u + slot * 18u;
        if (d[0] == 0u && d[1] == 0u && d[2] == 0u && d[3] == 0xfcu && d[4] == 0u) {
            caps.monitorNameLen = 0u;
            for (unsigned k = 0u; k < 13u; ++k) {
                const uint8_t ch = d[5u + k];
                if (ch == 0x0au || ch == 0x00u) break;
                caps.monitorName[k] = (char)ch;
                caps.monitorNameLen = (uint8_t)(k + 1u);
            }
            break;
        }
    }

    for (unsigned b = 1u; b < validBlocks; ++b) {
        const uint8_t *ext = e + b * 128u;
        if (ext[0] != 0x02u || ext[1] < 3u) continue;
        if (!caps.ceaRev) caps.ceaRev = ext[1];
        if (ext[3] & 0x40u) caps.hasBasicAudio = true; // CTA-861 Basic Audio flag
        const unsigned dtdOff = ext[2];
        if (dtdOff < 4u || dtdOff > 127u) continue;
        for (unsigned i = 4u; i < dtdOff;) {
            const unsigned tag = ext[i] >> 5;
            const unsigned cnt = ext[i] & 31u;
            ++i;
            if (cnt > dtdOff - i) break;
            const uint8_t *p = ext + i;
            if ((tag == 3u && cnt >= 6u && p[0] == 0xd8u && p[1] == 0x5du && p[2] == 0xc4u) ||
                (tag == 7u && cnt >= 7u && p[0] == 0x79u)) {
                // HDMI Forum: a vendor block or the data block 0x79 (HDMI 2.1), the same fields after three bytes (Linux 115fcf5899f7)
                caps.hasHdmi = caps.hdmiForum = true;
                if (cnt >= 7u) caps.dc420 |= p[6] & 7u;
                if (p[5] & 0x80u) caps.scdc = true;
                // The rate counts above 340 MHz only (Linux drm_parse_hdmi_forum_scds); up to there the HDMI 1.4 block has it.
                if (p[4] * 5000u > 340000u && p[4] * 5000u > hfMaxKhz) hfMaxKhz = p[4] * 5000u;
            } else if (tag == 7u && cnt && (p[0] == 0x0eu || p[0] == 0x0fu)) {
                // Y420VDB lists VICs. A Y420 capability map without a bitmap covers all SVDs.
                if (p[0] == 0x0fu && cnt == 1u) caps.y420 = true;
                for (unsigned j = 1; j < cnt; ++j) caps.y420 |= p[j] != 0;
            } else if (tag == 7u && cnt >= 3 && cnt <= 6 && p[0] == 6) {
                // Merge capabilities, but keep luminance codes from a single PQ descriptor.
                if (((p[1] & 4) > (caps.eotf & 4)) ||
                    ((p[1] & 4) == (caps.eotf & 4) && cnt > lumCount)) {
                    lumCount = cnt;
                    caps.maxCode = cnt >= 4 ? p[3] : 0;
                    caps.avgCode = cnt >= 5 ? p[4] : 0;
                    caps.minCode = cnt >= 6 ? p[5] : 0;
                }
                caps.eotf |= p[1];
                caps.staticMetadata |= p[2];
            } else if (tag == 7u && cnt == 3 && p[0] == 5) {
                caps.bt2020Rgb |= (p[1] & 0x80) != 0;
                caps.bt2020Ycc |= (p[1] & 0x40) != 0;
                caps.bt2020Cycc |= (p[1] & 0x20) != 0;
            } else if (tag == 7u && cnt == 2u && p[0] == 0u) {
                caps.rgbQuantSelectable |= (p[1] & 0x40u) != 0u; // VCDB QS
            } else if (tag == 2u) {
                for (unsigned j = 0u; j < cnt; ++j) // 129 to 192 are VIC 1 to 64 with the native flag
                    if (p[j] >= 65u && p[j] <= 128u) caps.listedVics |= 1ull << (p[j] - 65u);
            } else if (tag == 1u) {
                // CTA-861 Audio Data Block: 3-byte Short Audio Descriptors (up to 15B / 5 SADs).
                for (unsigned j = 0u; j + 3u <= cnt; j += 3u) {
                    const uint8_t *sad = ext + i + j;
                    if (((sad[0] >> 3) & 0x0fu) == 1u) caps.hasBasicAudio = true; // Format 1 = LPCM
                    if (caps.sadCount < 5u) {
                        const unsigned dst = (unsigned)caps.sadCount * 3u;
                        caps.sadBytes[dst]     = sad[0];
                        caps.sadBytes[dst + 1] = sad[1];
                        caps.sadBytes[dst + 2] = sad[2];
                        ++caps.sadCount;
                    }
                }
            } else if (tag == 4u) {
                // CTA-861 Speaker Allocation Data Block.
                if (cnt >= 1u) caps.speakerAlloc = (uint8_t)(ext[i] & 0x7fu);
            } else if (tag == 3u) {
                const uint8_t *pay = ext + i;
                if (cnt >= 3u && pay[0] == 0x03u && pay[1] == 0x0cu && pay[2] == 0x00u) {
                    caps.hasHdmi = true;
                    // Linux drm_parse_hdmi_vsdb_video: from HDMI 1.4 on, told by HDMI_Video_present or the Forum block.
                    if (cnt >= 8u && (pay[7] & 0x20u)) video = true;
                    caps.hasHdmiVsdb = true;
                    if (cnt >= 7u && pay[6] * 5000u > legacyMaxKhz) legacyMaxKhz = pay[6] * 5000u;
                }
            }
            i += cnt;
        }
    }
    caps.hasHdmiVsdb = caps.hasHdmiVsdb && (caps.hdmiForum || video);
    if (hfMaxKhz) caps.maxTmdsKhz = hfMaxKhz; // Forum limit supersedes legacy VSDB in either order.
    else if (legacyMaxKhz) caps.maxTmdsKhz = legacyMaxKhz;
    return caps;
}

// Build compact CTA-861 ELD buffer (matching Linux drm_edid_to_eld / drm_eld.h).
// Returns total ELD byte length (multiple of 4, in [20, 52], always fits in 64B and Intel 84B HW ELD buffer).
static inline unsigned buildEld(const SinkCaps &caps, uint8_t out[64]) {
    for (unsigned i = 0u; i < 64u; ++i) out[i] = 0u;
    const uint8_t mnl = caps.monitorNameLen <= 16u ? caps.monitorNameLen : 16u;
    const uint8_t sadCount = caps.sadCount <= 5u ? caps.sadCount : 5u;
    const uint8_t ceaVer = (caps.ceaRev >= 3u) ? 3u : (uint8_t)(caps.ceaRev & 7u);
    const unsigned baselineBytes = 16u + (unsigned)mnl + (unsigned)sadCount * 3u;
    const unsigned baselineDwords = (baselineBytes + 3u) / 4u;

    out[0]  = (uint8_t)(2u << 3);                       // DRM_ELD_VER_CEA861D
    out[2]  = (uint8_t)baselineDwords;                  // DRM_ELD_BASELINE_ELD_LEN (dwords)
    out[4]  = (uint8_t)((ceaVer << 5) | (mnl & 0x1fu)); // DRM_ELD_CEA_EDID_VER_MNL
    out[5]  = (uint8_t)((sadCount << 4) | 0u);          // DRM_ELD_SAD_COUNT | CONN_TYPE_HDMI(0)
    out[6]  = 0u;                                       // DRM_ELD_AUD_SYNCH_DELAY
    out[7]  = (uint8_t)(caps.speakerAlloc & 0x7fu);     // DRM_ELD_SPEAKER
    out[16] = caps.mfgId[0];
    out[17] = caps.mfgId[1];
    out[18] = caps.prodCode[0];
    out[19] = caps.prodCode[1];
    for (unsigned i = 0u; i < mnl; ++i) out[20u + i] = (uint8_t)caps.monitorName[i];
    for (unsigned i = 0u; i < (unsigned)sadCount * 3u; ++i)
        out[20u + mnl + i] = caps.sadBytes[i];
    return 4u + baselineDwords * 4u;
}

// Well-known VESA DMT/CVT-RB timings matching exact MTL C10 HDMI PLL tables.
static inline bool standardTimingLookup(uint16_t w, uint16_t h, uint8_t hz, ModeTiming &m) {
    m = {};
    if (w == 640 && h == 480 && hz == 60)   { m = {25200u, 640, 656, 752, 800, 480, 490, 492, 525, 0, 0, 0, 0, 0}; return true; }
    if (w == 800 && h == 600 && hz == 60)   { m = {40000u, 800, 840, 968, 1056, 600, 601, 605, 628, 1, 1, 0, 0, 0}; return true; }
    if (w == 1024 && h == 768 && hz == 60)  { m = {65000u, 1024, 1048, 1184, 1344, 768, 771, 777, 806, 0, 0, 0, 0, 0}; return true; }
    if (w == 1024 && h == 768 && hz == 75)  { m = {78750u, 1024, 1040, 1136, 1312, 768, 769, 772, 800, 1, 1, 0, 0, 0}; return true; }
    if (w == 1280 && h == 720 && hz == 60)  { m = {74250u, 1280, 1390, 1430, 1650, 720, 725, 730, 750, 1, 1, 0, 0, 0}; return true; }
    if (w == 1280 && h == 800 && hz == 60)  { m = {71000u, 1280, 1328, 1360, 1440, 800, 803, 809, 823, 1, 0, 0, 0, 0}; return true; }
    if (w == 1280 && h == 1024 && hz == 60) { m = {108000u, 1280, 1328, 1440, 1688, 1024, 1025, 1028, 1066, 1, 1, 0, 0, 0}; return true; }
    if (w == 1280 && h == 1024 && hz == 75) { m = {135000u, 1280, 1296, 1440, 1688, 1024, 1025, 1028, 1066, 1, 1, 0, 0, 0}; return true; }
    if (w == 1366 && h == 768 && hz == 60)  { m = {85500u, 1366, 1436, 1579, 1792, 768, 771, 774, 798, 1, 1, 0, 0, 0}; return true; }
    if (w == 1440 && h == 900 && hz == 60)  { m = {106500u, 1440, 1520, 1672, 1904, 900, 903, 909, 934, 0, 1, 0, 0, 0}; return true; }
    if (w == 1600 && h == 900 && hz == 60)  { m = {108000u, 1600, 1624, 1704, 1800, 900, 901, 904, 1000, 1, 1, 0, 0, 0}; return true; }
    if (w == 1600 && h == 1200 && hz == 60) { m = {162000u, 1600, 1664, 1856, 2160, 1200, 1201, 1204, 1250, 1, 1, 0, 0, 0}; return true; }
    if (w == 1680 && h == 1050 && hz == 60) { m = {119000u, 1680, 1728, 1760, 1840, 1050, 1053, 1059, 1080, 1, 0, 0, 0, 0}; return true; }
    if (w == 1920 && h == 1080 && hz == 60) { m = {148500u, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 0}; return true; }
    if (w == 1920 && h == 1200 && hz == 60) { m = {154000u, 1920, 1968, 2000, 2080, 1200, 1203, 1209, 1235, 1, 0, 0, 0, 0}; return true; }
    if (w == 2560 && h == 1440 && hz == 60) { m = {241500u, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1481, 1, 0, 0, 0, 0}; return true; }
    if (w == 2560 && h == 1600 && hz == 60) { m = {268500u, 2560, 2608, 2640, 2720, 1600, 1603, 1609, 1646, 1, 0, 0, 0, 0}; return true; }
    return false;
}

// Parse all C10-supported progressive modes from a 128B..512B EDID (up to 594 MHz when HF-VSDB + SCDC present).
// Returns count (0 if invalid or no supported mode). Sets *defaultIdxOut to best >=50 Hz mode (or 0).
static inline unsigned parseEdidModes(const uint8_t *e, unsigned len,
                                      ModeTiming *out, unsigned maxModes,
                                      unsigned *defaultIdxOut = nullptr,
                                      SinkCaps *capsOut = nullptr, uint32_t sourceLimitKhz = kMaxPclkKhz) {
    if (defaultIdxOut) *defaultIdxOut = 0u;
    if (capsOut) *capsOut = {};
    if (!out || !maxModes) return 0u;
    unsigned validBlocks = 0u;
    if (!validEdid(e, len, &validBlocks)) return 0u;

    const SinkCaps caps = parseSinkCaps(e, len);
    if (capsOut) *capsOut = caps;
    const uint32_t maxAllowedPclkKhz = sourceLimitKhz < caps.linkLimitKhz() ? sourceLimitKhz : caps.linkLimitKhz();

    unsigned count = 0u;
    // 1. Base EDID Detailed Timing Descriptors (bytes 54..125, 4 slots)
    for (unsigned slot = 0; slot < 4u; ++slot) {
        ModeTiming m;
        if (parseDtd(e + 54u + slot * 18u, m))
            addModeUnique(out, count, maxModes, m, true, maxAllowedPclkKhz);
    }

    // 2. CTA-861 Extension block(s): DTDs first, then SVD VICs
    for (unsigned b = 1u; b < validBlocks; ++b) {
        const uint8_t *ext = e + b * 128u;
        // CTA-861: DTDs start in revision 1, the Data Block Collection in revision 3.
        if (ext[0] != 0x02u || !ext[1]) continue;
        const unsigned dtdOff = ext[2];
        if (dtdOff < 4u || dtdOff > 127u) continue;
        for (unsigned off = dtdOff; off + 18u <= 127u; off += 18u) {
            ModeTiming m;
            if (parseDtd(ext + off, m))
                addModeUnique(out, count, maxModes, m, true, maxAllowedPclkKhz);
        }
        if (ext[1] < 3u) continue;
        for (unsigned i = 4u; i < dtdOff;) {
            const unsigned tag = ext[i] >> 5;
            const unsigned cnt = ext[i] & 31u;
            ++i;
            if (cnt > dtdOff - i) break;
            if (tag == 2u) {
                for (unsigned j = 0; j < cnt; ++j) {
                    const uint8_t svd = ext[i + j];
                    // CTA-861: native flag (bit 7) applies only to SVD 129..192; 193..255 are extended VICs.
                    const uint8_t vic = (svd >= 129u && svd <= 192u) ? (uint8_t)(svd & 0x7fu) : svd;
                    ModeTiming m;
                    if (ctaVicTiming(vic, m))
                        addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);
                }
            }
            i += cnt;
        }
    }

    // 3. Base EDID Standard Timings (bytes 38..53, 8 entries)
    for (unsigned s = 0; s < 8u; ++s) {
        const uint8_t b0 = e[38u + s * 2u], b1 = e[39u + s * 2u];
        if (b0 == 0x01u && b1 == 0x01u) continue;
        if (b0 == 0x00u && b1 == 0x00u) continue;
        const uint16_t w = (uint16_t)(((unsigned)b0 + 31u) * 8u);
        uint16_t h = 0u;
        switch (b1 >> 6) {
        case 0: h = (uint16_t)((w * 10u) / 16u); break;
        case 1: h = (uint16_t)((w * 3u) / 4u);   break;
        case 2: h = (uint16_t)((w * 4u) / 5u);   break;
        case 3: h = (uint16_t)((w * 9u) / 16u);  break;
        }
        const uint8_t hz = (uint8_t)((b1 & 0x3fu) + 60u);
        ModeTiming m;
        if (standardTimingLookup(w, h, hz, m))
            addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);
    }

    // 4. Base EDID Established Timings (bytes 35..36)
    const uint8_t est1 = e[35], est2 = e[36];
    ModeTiming m;
    if ((est2 & 0x01u) && standardTimingLookup(1280, 1024, 75, m)) addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);
    if ((est2 & 0x02u) && standardTimingLookup(1024, 768, 75, m))  addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);
    if ((est2 & 0x08u) && standardTimingLookup(1024, 768, 60, m))  addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);
    if ((est1 & 0x01u) && standardTimingLookup(800, 600, 60, m))   addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);
    if ((est1 & 0x20u) && standardTimingLookup(640, 480, 60, m))   addModeUnique(out, count, maxModes, m, false, maxAllowedPclkKhz);

    // No HDMI block and nothing that a single link carries: the display's own timing after all, better than no picture.
    if (!count && !caps.hasHdmi && parseDtd(e + 54u, m))
        addModeUnique(out, count, maxModes, m, true, sourceLimitKhz < 300000u ? sourceLimitKhz : 300000u);
    if (!count) return 0u;

    // Pick startup default: prefer first DTD if >= 50 Hz; else highest-pixel >= 50 Hz mode; else index 0.
    unsigned bestIdx = 0u;
    if (out[0].refreshMilliHz < 50000u) {
        uint64_t bestPixels = 0u;
        for (unsigned i = 0; i < count; ++i) {
            if (out[i].refreshMilliHz >= 50000u) {
                const uint64_t px = (uint64_t)out[i].hActive * (uint64_t)out[i].vActive;
                if (px > bestPixels) { bestPixels = px; bestIdx = i; }
            }
        }
    }
    for (unsigned i = 0; i < count; ++i) out[i].preferred = (i == bestIdx) ? 1u : 0u;
    if (defaultIdxOut) *defaultIdxOut = bestIdx;
    return count;
}

// Backwards-compatible helper: true if EDID is valid and yields >= 1 supported C10 mode.
static inline bool supportsAnyMode(const uint8_t *e, unsigned n) {
    ModeTiming tmp[kMaxModes];
    return parseEdidModes(e, n, tmp, kMaxModes) > 0u;
}

} // namespace HdmiB

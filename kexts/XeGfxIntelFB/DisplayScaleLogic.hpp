// DisplayScaleLogic.hpp -- Pure freestanding C++17/20 display scaling, EDID DTD physical-mm,
// detailed-timing validation, 64B-aligned stride, committed mode-state isolation, and system-aperture
// gating helpers for XeGfxIntelFB 0.9.42 (macOS Tahoe 26.7.3, ThinkBook 14+ 2560x1600 @ 90.001 Hz eDP).
// Zero XNU headers, zero floating-point / SSE / XMM; shared by XeGfxIntelFB.kext and host
// ASan+UBSan / TSan / Fast Anything V3 / 100x formal-mutation verification suites.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace XifbScale {

static constexpr uint32_t kMinScaledW        = 640u;
static constexpr uint32_t kMinScaledH        = 480u;
static constexpr uint32_t kMaxScaledW        = 4096u;
static constexpr uint32_t kMaxScaledH        = 4096u;
static constexpr uint32_t kMaxScaledModes    = 256u;

// CoreDisplay (Tahoe 26.7.3 IOFBBuildModeList 0x7ff805360b5f + IOFBInstallMode 0x7ff805363780)
// programmable detailed-timing mode ID format:
//   modeId = 0x80000000u | (seed & 0x7000u) | idx
// where `seed` cycles 0x1000 -> 0x2000 -> ... -> 0x7000 -> 0x0000 across mode-list rebuilds
// (HDMI hotplug / wake / mirror toggle) and `idx` is in [0, kMaxScaledModes) = [0, 256).
static constexpr uint32_t kModeIdSignBit     = 0x80000000u;
static constexpr uint32_t kModeIdBase        = 0x80001000u;
static constexpr uint32_t kModeIdSeedMask    = 0x00007000u;
static constexpr uint32_t kModeIdSlotMask    = 0x000003ffu;
static constexpr uint32_t kModeIdStartup     = 0xc0000000u;
static constexpr uint32_t kModeIdReservedMin = 0xfffffff0u;
static constexpr uint32_t kModeIndexMask     = 0xffu;

// Matches AppleIntelICLLPGraphicsFramebuffer (MacBookPro16,2):
// kIOScaleCanUpSamplePixels (0x02) | kIOScaleCanDownSamplePixels (0x04) | kIOScaleCanScaleInterlaced (0x08).
// Intentionally omits kIOScaleStretchOnly (0x01) and kIOScaleCanRotate (0x20).
static constexpr uint32_t kScalerFeatures    = 0x0eu;
static constexpr uint32_t kRowAlignBytes     = 64u;

// Reference ThinkBook 14+ 2024 built-in eDP (0x51a1:0x07e7, TL145ADMP010) hardware wire constants.
static constexpr uint32_t kNativePanelW      = 2560u;
static constexpr uint32_t kNativePanelH      = 1600u;
static constexpr uint32_t kNativePclkHz      = 409310000u;
static constexpr uint32_t kNativeHTotal      = 2720u;
static constexpr uint32_t kNativeVTotal      = 1672u;
static constexpr uint32_t kNativeHz16        = 0x005a003fu;
static constexpr uint64_t kNativePeriodNs    = 11110991ull;

enum class TimingCheckResult : uint8_t {
    RejectInvalidWire   = 0,
    RejectInvalidScaled = 1,
    AcceptNativeWire    = 2,
    AcceptScaled        = 3,
};

// Decode an 18-byte EDID 1.4 Detailed Timing Descriptor (DTD), extracting exact 12-bit physical
// image dimensions in millimeters:
//   mmW = d[12] | ((d[14] & 0xf0) << 4)
//   mmH = d[13] | ((d[14] & 0x0f) << 8)
static inline bool parseEdidDtd(const uint8_t *d,
                                uint32_t *outClkHz,
                                uint32_t *outHa, uint32_t *outVa,
                                uint32_t *outHTot, uint32_t *outVTot,
                                uint16_t *outMmW, uint16_t *outMmH)
{
    if (!d)
        return false;
    const uint32_t rawClk = (uint32_t)d[0] | ((uint32_t)d[1] << 8);
    if (rawClk == 0u)
        return false; // Monitor descriptor block (00 00 00 xx), not a DTD.
    const uint32_t clkHz = rawClk * 10000u;
    const uint32_t ha = (uint32_t)d[2] | (((uint32_t)d[4] & 0xf0u) << 4);
    const uint32_t hb = (uint32_t)d[3] | (((uint32_t)d[4] & 0x0fu) << 8);
    const uint32_t va = (uint32_t)d[5] | (((uint32_t)d[7] & 0xf0u) << 4);
    const uint32_t vb = (uint32_t)d[6] | (((uint32_t)d[7] & 0x0fu) << 8);
    const uint32_t hsw = (uint32_t)d[9] | (((uint32_t)d[11] & 0x30u) << 4);
    const uint32_t vsw = ((uint32_t)d[10] & 0x0fu) | (((uint32_t)d[11] & 0x03u) << 4);
    if (!ha || !va || !hb || !vb || !hsw || !vsw)
        return false;
    const uint16_t mmW = (uint16_t)((uint32_t)d[12] | (((uint32_t)d[14] & 0xf0u) << 4));
    const uint16_t mmH = (uint16_t)((uint32_t)d[13] | (((uint32_t)d[14] & 0x0fu) << 8));
    if (outClkHz) *outClkHz = clkHz;
    if (outHa)    *outHa    = ha;
    if (outVa)    *outVa    = va;
    if (outHTot)  *outHTot  = ha + hb;
    if (outVTot)  *outVTot  = va + vb;
    if (outMmW)   *outMmW   = mmW;
    if (outMmH)   *outMmH   = mmH;
    return true;
}

// Extract physical active image size in millimeters from raw 128B/256B EDID:
//   1. Prefer the exact 12-bit DTD physical size (312 x 195 mm on 51a1:07e7) from the DTD closest
//      to `targetHz16` (16.16 fixed-point refresh rate, or first valid DTD if targetHz16 == 0).
//   2. Fall back to Basic Display Parameters edid[21]*10 x edid[22]*10 iff both bytes are non-zero.
static inline bool extractEdidImageMm(const uint8_t *edid, size_t len, uint32_t targetHz16,
                                      uint16_t *outMmW, uint16_t *outMmH)
{
    if (!edid || len < 128u)
        return false;

    uint16_t bestMmW = 0u;
    uint16_t bestMmH = 0u;
    uint32_t bestDiff = ~0u;
    bool foundDtdMm = false;

    auto inspectDtd = [&](const uint8_t *d) {
        uint32_t clkHz = 0u, ha = 0u, va = 0u, hTot = 0u, vTot = 0u;
        uint16_t mmW = 0u, mmH = 0u;
        if (!parseEdidDtd(d, &clkHz, &ha, &va, &hTot, &vTot, &mmW, &mmH))
            return;
        if (mmW == 0u || mmH == 0u)
            return;
        const uint64_t totPx = (uint64_t)hTot * (uint64_t)vTot;
        if (totPx == 0ull)
            return;
        const uint32_t hz16 = (uint32_t)(((uint64_t)clkHz << 16) / totPx);
        const uint32_t diff = targetHz16
            ? ((hz16 > targetHz16) ? (hz16 - targetHz16) : (targetHz16 - hz16))
            : 0u;
        if (!foundDtdMm || (targetHz16 != 0u && diff < bestDiff)) {
            bestDiff   = diff;
            bestMmW    = mmW;
            bestMmH    = mmH;
            foundDtdMm = true;
        }
    };

    for (size_t i = 0u; i < 4u; ++i)
        inspectDtd(edid + 54u + 18u * i);

    if (len >= 256u && edid[128] == 0x02u) {
        const size_t dtdStart = (size_t)edid[130];
        if (dtdStart >= 4u && dtdStart <= 127u) {
            for (size_t off = dtdStart; off + 18u <= 127u; off += 18u)
                inspectDtd(edid + 128u + off);
        }
    }

    if (foundDtdMm) {
        if (outMmW) *outMmW = bestMmW;
        if (outMmH) *outMmH = bestMmH;
        return true;
    }

    if (edid[21] != 0u && edid[22] != 0u) {
        if (outMmW) *outMmW = (uint16_t)((uint32_t)edid[21] * 10u);
        if (outMmH) *outMmH = (uint16_t)((uint32_t)edid[22] * 10u);
        return true;
    }
    return false;
}

// Overflow-safe 64-byte-aligned 32bpp row pitch: `(width * 4 + 63) & ~63`.
// Rejects width == 0 and any width whose aligned byte stride exceeds UINT32_MAX.
static inline bool computeAlignedPitch(uint32_t width, uint32_t *outPitch)
{
    if (width == 0u)
        return false;
    const uint64_t rawBytes = (uint64_t)width * 4ull;
    if (rawBytes > 0xffffffffull - 63ull)
        return false;
    const uint64_t aligned = (rawBytes + 63ull) & ~63ull;
    if (aligned > 0xffffffffull)
        return false;
    if (outPitch)
        *outPitch = (uint32_t)aligned;
    return true;
}

// Overflow-safe 64-byte-aligned surface byte footprint for arbitrary 32-bit dimensions (including 8192x8192+).
static inline bool computeSurfaceBytes(uint32_t width, uint32_t height,
                                       uint32_t *outPitch, uint64_t *outBytes)
{
    uint32_t pitch = 0u;
    if (height == 0u || !computeAlignedPitch(width, &pitch))
        return false;
    const uint64_t totalBytes = (uint64_t)pitch * (uint64_t)height;
    if (outPitch) *outPitch = pitch;
    if (outBytes) *outBytes = totalBytes;
    return true;
}

static inline bool isValidScaledDims(uint32_t hScaled, uint32_t vScaled,
                                     uint32_t maxW = kMaxScaledW,
                                     uint32_t maxH = kMaxScaledH)
{
    if (hScaled < kMinScaledW || vScaled < kMinScaledH)
        return false;
    if (hScaled > maxW || vScaled > maxH)
        return false;
    if (((hScaled | vScaled) & 1u) != 0u)
        return false;
    return computeAlignedPitch(hScaled, nullptr);
}

// Unified validator for detailed timing requests across validateDetailedTiming, setDetailedTimings,
// cscSetDetailedTiming, and cscSetScaler:
//   - Physical eDP wire timing (hActive x vActive) MUST stay locked at native (2560 x 1600).
//   - If hScaled == 0 && vScaled == 0, accepts as native unscaled wire timing iff native dims are valid.
//   - Otherwise requires both hScaled and vScaled non-zero, even, and within [640..maxW] x [480..maxH].
static inline TimingCheckResult evaluateDetailedTimingRequest(uint32_t hActive, uint32_t vActive,
                                                              uint32_t hScaled, uint32_t vScaled,
                                                              uint32_t nativeW, uint32_t nativeH,
                                                              uint32_t maxW = kMaxScaledW,
                                                              uint32_t maxH = kMaxScaledH)
{
    if (nativeW == 0u || nativeH == 0u || hActive != nativeW || vActive != nativeH)
        return TimingCheckResult::RejectInvalidWire;
    if (hScaled == 0u && vScaled == 0u) {
        return isValidScaledDims(hActive, vActive, maxW, maxH)
            ? TimingCheckResult::AcceptNativeWire
            : TimingCheckResult::RejectInvalidScaled;
    }
    if (hScaled == 0u || vScaled == 0u)
        return TimingCheckResult::RejectInvalidScaled;
    return isValidScaledDims(hScaled, vScaled, maxW, maxH)
        ? TimingCheckResult::AcceptScaled
        : TimingCheckResult::RejectInvalidScaled;
}

static inline bool validateScaledTiming(uint32_t hActive, uint32_t vActive,
                                        uint32_t hScaled, uint32_t vScaled,
                                        uint32_t nativeW, uint32_t nativeH,
                                        uint32_t maxW = kMaxScaledW,
                                        uint32_t maxH = kMaxScaledH)
{
    return evaluateDetailedTimingRequest(hActive, vActive, hScaled, vScaled,
                                         nativeW, nativeH, maxW, maxH) == TimingCheckResult::AcceptScaled;
}

static inline int32_t encodeScaledModeId(uint32_t idx, uint32_t seedBits = 0x1000u)
{
    return (int32_t)(kModeIdSignBit | (seedBits & kModeIdSeedMask) | (idx & kModeIndexMask));
}

// Strict domain check (Tahoe 26.7.3 CoreDisplay IOFBBuildModeList 0x7ff805360b5f):
// accepts ONLY `0x80000000 | (seed & 0x7000) | idx` with `idx < kMaxScaledModes` (bits 30..15 == 0,
// bits 11..8 == 0); rejects >= 0, 0x80008000+, 0x90001000, 0x800003e8, 0xc0000000, and 0xfffffff0+.
static inline bool isProgrammableModeId(int32_t modeId)
{
    const uint32_t u = (uint32_t)modeId;
    if ((u & ~(kModeIdSeedMask | kModeIdSlotMask)) != kModeIdSignBit)
        return false;
    return (u & kModeIdSlotMask) < kMaxScaledModes;
}

static inline bool decodeScaledModeIndex(int32_t modeId, uint32_t count, uint32_t *outIdx)
{
    if (!isProgrammableModeId(modeId))
        return false;
    const uint32_t idx = ((uint32_t)modeId) & kModeIdSlotMask;
    if (idx >= count || idx >= kMaxScaledModes)
        return false;
    if (outIdx)
        *outIdx = idx;
    return true;
}

static inline bool lookupScaledMode(int32_t modeId,
                                    const uint16_t *scaledW,
                                    const uint16_t *scaledH,
                                    uint32_t count,
                                    uint32_t *outW,
                                    uint32_t *outH)
{
    if (!scaledW || !scaledH)
        return false;
    uint32_t idx = 0u;
    if (!decodeScaledModeIndex(modeId, count, &idx))
        return false;
    const uint16_t w = scaledW[idx];
    const uint16_t h = scaledH[idx];
    if (w == 0u || h == 0u)
        return false;
    if (outW) *outW = (uint32_t)w;
    if (outH) *outH = (uint32_t)h;
    return true;
}

static inline bool isNonNativeScaled(uint32_t sw, uint32_t sh,
                                     uint32_t nativeW, uint32_t nativeH)
{
    if (sw == 0u || sh == 0u)
        return false;
    if (nativeW == 0u || nativeH == 0u)
        return true;
    return (sw != nativeW) || (sh != nativeH);
}

static inline uint64_t packScaledModeProperty(uint32_t sw, uint32_t sh,
                                              uint32_t nativeW, uint32_t nativeH)
{
    if (!isNonNativeScaled(sw, sh, nativeW, nativeH))
        return 0ull;
    return (((uint64_t)(sw & 0xffffu)) << 16) | (uint64_t)(sh & 0xffffu);
}

// Verify native boot console scanout mapping readiness (`nvScanoutInfo` & `setDisplayMode` P1-02 gate).
static inline bool isConsoleScanoutReady(bool stopping, bool hasMap, bool hasKva,
                                         uint64_t phys, uint64_t size,
                                         uint32_t width, uint32_t height, uint32_t pitch)
{
    if (stopping || !hasMap || !hasKva || phys == 0ull)
        return false;
    if (width == 0u || height == 0u || (uint64_t)pitch < (uint64_t)width * 4ull)
        return false;
    const uint64_t minSize = (uint64_t)pitch * (uint64_t)height;
    return minSize > 0ull && size >= minSize;
}

// Non-native scaled modes may ONLY be entered when both XeGfxAccel IOP is armed AND the native
// console scanout descriptor (`nvScanoutInfo`) is mapped and live.
static inline bool canEnterNonNativeScaledMode(bool accelArmed, bool consoleScanoutReady)
{
    return accelArmed && consoleScanoutReady;
}

// Compatibility helper for transition-level aperture checks (preserves 7-arg signature).
static inline bool shouldHideSystemAperture(bool isSystemAperture,
                                            bool accelArmed,
                                            bool currentModeIsScaled,
                                            uint32_t sw, uint32_t sh,
                                            uint32_t nativeW, uint32_t nativeH)
{
    return isSystemAperture && accelArmed && currentModeIsScaled &&
           isNonNativeScaled(sw, sh, nativeW, nativeH);
}

// Once a non-native scaled mode is committed (`activeModeIsScaled == true`), keep kIOFBSystemAperture
// hidden (`nullptr`) unconditionally until a native mode is restored, so transient
// XIFBAccelArmed changes can never expose the 16,384,000-byte stolen-memory aperture to >2560x1600 modes.
static inline bool shouldHideCommittedAperture(bool isSystemAperture,
                                               bool activeModeIsScaled,
                                               uint32_t activeW, uint32_t activeH,
                                               uint32_t nativeW, uint32_t nativeH)
{
    return isSystemAperture && activeModeIsScaled &&
           isNonNativeScaled(activeW, activeH, nativeW, nativeH);
}

// Atomic enumeration table + committed active-mode state:
//   - Enumeration table (`scaledW`, `scaledH`, `scaledCount`) is updated ONLY after superclass
//     `IONDRVFramebuffer::setDetailedTimings` succeeds (zero partial/failed mutation).
//   - Committed active mode dimensions (`activeIsScaled`, `activeW`, `activeH`) are latched in
//     `commitMode()` independently of the enumeration table, so mutating or clearing the table
//     cannot corrupt cursor scaling, `getCurrentDisplayMode`, or `getApertureRange` mid-mode.
struct ModeTableState {
    uint16_t scaledW[kMaxScaledModes] = {};
    uint16_t scaledH[kMaxScaledModes] = {};
    uint8_t  scaledRate[kMaxScaledModes] = {};           // place in the list of refresh rates
    uint32_t scaledCount = 0u;

    int32_t  curMode = 0;
    int32_t  curDepth = 0;
    bool     activeIsScaled = false;
    uint16_t activeW = 0u;
    uint16_t activeH = 0u;
    uint8_t  activeRate = 0u;

    void installTable(const uint16_t *newW, const uint16_t *newH, uint32_t newCount, const uint8_t *newRate = nullptr)
    {
        const uint32_t cap = (newCount > kMaxScaledModes) ? kMaxScaledModes : newCount;
        for (uint32_t i = 0u; i < kMaxScaledModes; ++i) {
            scaledW[i] = (newW && i < cap) ? newW[i] : 0u;
            scaledH[i] = (newH && i < cap) ? newH[i] : 0u;
            scaledRate[i] = (newRate && i < cap) ? newRate[i] : 0u;
        }
        scaledCount = cap;
    }

    bool lookupEnumerated(int32_t modeId, uint32_t *outW, uint32_t *outH) const
    {
        return lookupScaledMode(modeId, scaledW, scaledH, scaledCount, outW, outH);
    }

    // Geometry/info query resolver:
    // When `modeId` matches the currently committed scaled mode (`activeIsScaled && modeId == curMode`),
    // return the latched `(activeW, activeH)` first so `getPixelInformation`,
    // `getInformationForDisplayMode`, `getTimingInfoForDisplayMode`, `getPixelFormatsForDisplayMode`,
    // and `connectFlags` remain consistent with `getCurrentDisplayMode()`, `getApertureRange()`, and
    // cursor scaling even after `setDetailedTimings` rotates `CoreDisplay`'s seed or clears the table.
    // Non-active mode IDs delegate to `lookupEnumerated`, and `setDisplayMode` calls `lookupEnumerated`
    // directly when resolving the target of a mode switch.
    bool queryScaledDims(int32_t modeId, uint32_t *outW, uint32_t *outH) const
    {
        if (activeIsScaled && modeId == curMode && activeW != 0u && activeH != 0u) {
            if (outW) *outW = (uint32_t)activeW;
            if (outH) *outH = (uint32_t)activeH;
            return true;
        }
        return lookupEnumerated(modeId, outW, outH);
    }

    // The refresh rate of a mode queryScaledDims() knows, by the same order: the committed mode first, then the table.
    // tableOnly: as lookupEnumerated(), for the target of a mode switch.
    bool queryRate(int32_t modeId, uint8_t *outRate, bool tableOnly = false) const
    {
        uint32_t idx = 0u;
        if (!tableOnly && activeIsScaled && modeId == curMode) { *outRate = activeRate; return true; }
        if (!lookupEnumerated(modeId, nullptr, nullptr) || !decodeScaledModeIndex(modeId, scaledCount, &idx)) return false;
        *outRate = scaledRate[idx];
        return true;
    }

    bool getActiveScaledDims(uint32_t *outW, uint32_t *outH) const
    {
        if (!activeIsScaled || activeW == 0u || activeH == 0u)
            return false;
        if (outW) *outW = (uint32_t)activeW;
        if (outH) *outH = (uint32_t)activeH;
        return true;
    }

    void commitMode(int32_t modeId, int32_t depth, bool isScaled, uint32_t sw, uint32_t sh, uint8_t rate = 0u)
    {
        activeRate = rate;
        curMode  = modeId;
        curDepth = depth;
        if (isScaled && sw != 0u && sh != 0u) {
            activeIsScaled = true;
            activeW        = (uint16_t)sw;
            activeH        = (uint16_t)sh;
        } else {
            activeIsScaled = false;
            activeW        = 0u;
            activeH        = 0u;
        }
    }
};

} // namespace XifbScale

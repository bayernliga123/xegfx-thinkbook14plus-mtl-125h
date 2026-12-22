// CursorLogic.hpp -- Pure freestanding Intel Display v14 (Meteor Lake Xe-LPD+) hardware cursor
// state-machine & pixel helpers for XeGfxIntelFB 0.9.42.
// Covers:
//   1. Dynamic 64x64 (0x27) / 128x128 (0x22) / 256x256 (0x23) ARGB_AX mode selection without
//      legacy SNB/IVB MCURSOR_TRICKLE_FEED_DISABLE (bit 14).
//   2. Wait-free 4-slot quad-buffering inside the existing 64 GGTT pages [0xfffa0000, 0xfffdffff]
//      using hardware CUR_SURFLIVE_A (0x700ac) + armed/prevArmed exclusion for all dim <= 128 cursors.
//   3. Straight-to-premultiplied 0xAARRGGBB conversion ((c * a * 0x8081u) >> 23, a==0 -> 0, a==255 -> c,
//      clamped <= a, matching AppleIntelICLLP 0x1421c5ea / 0x1421caa2 for IOFramebuffer::convertCursorImage)
//      + 16.8 integer 2x2 bilinear resampling stepping by exact (dst * sw) / nw + clamped-hotspot rounding.
//   4. Clean Intel disable register sequence (CUR_FBC_CTL=0, CUR_CTL=0, CUR_POS=0, CUR_BASE=0).
// Zero floating-point / SSE; shared by XeGfxIntelFB.kext and host ASan+UBSan / TSan unit tests.
#pragma once
#include <stdint.h>

namespace XifbCursor {

static constexpr uint32_t kSmallDim        = 64u;
static constexpr uint32_t kSlotDim         = 128u;
static constexpr uint32_t kMaxDim          = 256u;
static constexpr uint32_t kNumSlots        = 4u;
static constexpr uint32_t kSlotStrideBytes = 65536u;       // 16 pages (64 KiB) per slot
static constexpr uint32_t kTotalBytes      = 262144u;      // 64 pages (256 KiB), matches FBR_CUR_PAGES
static constexpr uint32_t kTotalPages      = 64u;
static constexpr uint32_t kGgttBase        = 0xfffa0000u;
static constexpr uint32_t kGgttEnd         = kGgttBase + kTotalBytes; // 0xfffe0000u

// Intel Display v14 (Meteor Lake) Pipe A cursor register offsets (intel_cursor_regs.h)
static constexpr uint32_t kRegCurCtl       = 0x70080u;
static constexpr uint32_t kRegCurBase      = 0x70084u;
static constexpr uint32_t kRegCurPos       = 0x70088u;
static constexpr uint32_t kRegCurFbcCtl    = 0x700a0u;
static constexpr uint32_t kRegCurSurflive  = 0x700acu;

// MCURSOR_MODE_* (Display v14: NO MCURSOR_TRICKLE_FEED_DISABLE bit 14, which is SNB/IVB only)
static constexpr uint32_t kModeDisable     = 0x00u;
static constexpr uint32_t kMode64Argb      = 0x27u; // MCURSOR_MODE_64_ARGB_AX  (16 KiB)
static constexpr uint32_t kMode128Argb     = 0x22u; // MCURSOR_MODE_128_ARGB_AX (64 KiB)
static constexpr uint32_t kMode256Argb     = 0x23u; // MCURSOR_MODE_256_ARGB_AX (256 KiB)

struct ModeSpec {
    uint32_t dim;
    uint32_t ctl;
    uint32_t bytes;
    bool quadBuffered;
};

static inline ModeSpec selectMode(uint32_t w, uint32_t h)
{
    const uint32_t mx = (w > h) ? w : h;
    if (mx <= kSmallDim)
        return { kSmallDim, kMode64Argb, kSmallDim * kSmallDim * 4u, true };
    if (mx <= kSlotDim)
        return { kSlotDim, kMode128Argb, kSlotDim * kSlotDim * 4u, true };
    return { kMaxDim, kMode256Argb, kMaxDim * kMaxDim * 4u, false };
}

static inline uint32_t slotGgtt(uint32_t slot)
{
    return kGgttBase + (slot & (kNumSlots - 1u)) * kSlotStrideBytes;
}

static inline uint32_t slotOffsetBytes(uint32_t slot)
{
    return (slot & (kNumSlots - 1u)) * kSlotStrideBytes;
}

// Decode a raw CUR_SURFLIVE_A register value into a slot index [0..3], or -1 if disabled / outside range.
static inline int slotOfGgtt(uint32_t rawSurflive)
{
    if (rawSurflive == 0xffffffffu)
        return -1;
    const uint32_t aligned = rawSurflive & ~0xfffu;
    if (aligned < kGgttBase || aligned >= kGgttEnd)
        return -1;
    const uint32_t off = aligned - kGgttBase;
    if ((off % kSlotStrideBytes) != 0u)
        return -1;
    return (int)(off / kSlotStrideBytes);
}

struct SlotPlan {
    uint32_t slot;
    uint32_t ggttAddr;
    uint32_t offsetBytes;
    uint32_t startPage;
    uint32_t pageCount;
    bool needDisableQuiesce;
};

// Deterministically select a free cursor slot guaranteed disjoint from live DMA (CUR_SURFLIVE_A),
// pending armed slot (CUR_BASE_A), and previous armed slot.
// For dim <= 128 (4 slots of 64 KiB inside [0xfffa0000, 0xfffdffff]):
//   - Pigeonhole principle: |{liveSlot, armedSlot, prevArmedSlot}| <= 3 < 4 => ALWAYS wait-free!
//   - Exception: if a 256x256 cursor (which spans all 64 pages 0..3 at 0xfffa0000) is still live or
//     active (`was256Active`), requests `needDisableQuiesce = true` so caller disables hardware cursor
//     and confirms CUR_SURFLIVE_A unlatched before writing into the overlapping GGTT window.
// For dim == 256 (full 64 pages at 0xfffa0000):
//   - Always uses slot 0 (0xfffa0000, 64 pages) and requests `needDisableQuiesce = true` whenever any
//     HW cursor is live/armed so caller quiesces DMA before overwriting the shared 256 KiB backing buffer.
static inline SlotPlan pickSlot(const ModeSpec &mode, uint32_t rawSurflive,
                                int armedSlot, int prevArmedSlot,
                                bool was256Active, bool curOn)
{
    const int liveSlot = slotOfGgtt(rawSurflive);
    const uint32_t modePages = mode.bytes >> 12;

    if (!mode.quadBuffered) {
        const bool busy = curOn || (liveSlot >= 0);
        return { 0u, kGgttBase, 0u, 0u, kTotalPages, busy };
    }

    const bool leaving256 = was256Active && (curOn || liveSlot == 0);
    const uint32_t start = (armedSlot >= 0 && armedSlot < (int)kNumSlots)
        ? (((uint32_t)armedSlot + 1u) & (kNumSlots - 1u))
        : 0u;

    uint32_t chosen = start;
    bool found = false;
    for (uint32_t step = 0u; step < kNumSlots; ++step) {
        const uint32_t cand = (start + step) & (kNumSlots - 1u);
        const int ic = (int)cand;
        if (ic == liveSlot || ic == armedSlot || ic == prevArmedSlot)
            continue;
        if (leaving256 && cand == 0u)
            continue;
        chosen = cand;
        found = true;
        break;
    }
    if (!found) {
        for (uint32_t step = 0u; step < kNumSlots; ++step) {
            const uint32_t cand = (start + step) & (kNumSlots - 1u);
            const int ic = (int)cand;
            if (ic == liveSlot || ic == armedSlot)
                continue;
            chosen = cand;
            break;
        }
    }

    const uint32_t off = slotOffsetBytes(chosen);
    return { chosen, slotGgtt(chosen), off, off >> 12, modePages, leaving256 };
}

// Return true iff hardware has confirmed DMA is no longer referencing [kGgttBase, kGgttEnd)
// (requires live BAR0 MMIO; returns false on 0xffffffff so callers quarantine or defer safely).
static inline bool isHardwareQuiesced(uint32_t rawTransConf, uint32_t rawCurCtl, uint32_t rawCurSurflive)
{
    if (rawTransConf == 0xffffffffu || rawCurCtl == 0xffffffffu || rawCurSurflive == 0xffffffffu)
        return false;
    const bool pipeOn = (rawTransConf & 0x80000000u) != 0u;
    if (!pipeOn)
        return true;
    const bool ctlOff = (rawCurCtl & 0x3fu) == 0u;
    const bool surfOff = slotOfGgtt(rawCurSurflive) < 0;
    return ctlOff && surfOff;
}

// Enforce the Intel ARGB_AX premultiplied invariant (A==0 -> 0, R/G/B <= A) on already-premultiplied pixels.
static inline uint32_t sanitizePremulArgb(uint32_t p)
{
    const uint32_t a = p >> 24;
    if (a == 0u)
        return 0u;
    if (a == 255u)
        return p;
    uint32_t r = (p >> 16) & 0xffu;
    uint32_t g = (p >> 8) & 0xffu;
    uint32_t b = p & 0xffu;
    if (r > a) r = a;
    if (g > a) g = a;
    if (b > a) b = a;
    return (a << 24) | (r << 16) | (g << 8) | b;
}

static inline uint32_t cleanStraightArgb(uint32_t p)
{
    return (p >> 24) ? p : 0u;
}

// IOFramebuffer::convertCursorImage (Tahoe 26.7.3 0x14cf9541) un-premultiplies StdFBShmem_t pixels
// with 0 < A < 255 into straight ARGB via (C * 255) / A. Re-premultiply for Intel Display v14
// MCURSOR_MODE_*_ARGB_AX via (C * A * 0x8081u) >> 23 (exact floor((C * A) / 255) matching
// AppleIntelICLLPGraphicsFramebuffer 0x1421c5ea / 0x1421caa2), zeroing A==0 and clamping <= A.
static inline uint32_t premultiplyStraightArgb(uint32_t p)
{
    const uint32_t a = p >> 24;
    if (a == 0u)
        return 0u;
    if (a == 255u)
        return p;
    const uint32_t r = (p >> 16) & 0xffu;
    const uint32_t g = (p >> 8) & 0xffu;
    const uint32_t b = p & 0xffu;
    uint32_t pr = (r * a * 0x8081u) >> 23;
    uint32_t pg = (g * a * 0x8081u) >> 23;
    uint32_t pb = (b * a * 0x8081u) >> 23;
    if (pr > a) pr = a;
    if (pg > a) pg = a;
    if (pb > a) pb = a;
    return (a << 24) | (pr << 16) | (pg << 8) | pb;
}

// Pure 16.8 integer 2x2 bilinear interpolation in straight-alpha space followed by exact
// ARGB_AX re-premultiplication ((c * a * 0x8081u) >> 23). Zeroes A==0 inputs before blending
// so transparent RGB noise never bleeds into semi-transparent neighbors.
static inline uint32_t bilerpStraightToPremul(uint32_t p00, uint32_t p01,
                                              uint32_t p10, uint32_t p11,
                                              uint32_t tx, uint32_t ty)
{
    p00 = cleanStraightArgb(p00);
    p01 = cleanStraightArgb(p01);
    p10 = cleanStraightArgb(p10);
    p11 = cleanStraightArgb(p11);
    if ((p00 | p01 | p10 | p11) == 0u)
        return 0u;

    const uint32_t fx1 = tx & 0xffu;
    const uint32_t fy1 = ty & 0xffu;
    if (fx1 == 0u && fy1 == 0u)
        return premultiplyStraightArgb(p00);

    const uint32_t fx0 = 256u - fx1;
    const uint32_t fy0 = 256u - fy1;
    const uint32_t w00 = fx0 * fy0;
    const uint32_t w01 = fx1 * fy0;
    const uint32_t w10 = fx0 * fy1;
    const uint32_t w11 = fx1 * fy1;

    const uint32_t a = (w00 * (p00 >> 24) + w01 * (p01 >> 24) +
                        w10 * (p10 >> 24) + w11 * (p11 >> 24) + 32768u) >> 16;
    if (a == 0u)
        return 0u;
    const uint32_t r = (w00 * ((p00 >> 16) & 0xffu) + w01 * ((p01 >> 16) & 0xffu) +
                        w10 * ((p10 >> 16) & 0xffu) + w11 * ((p11 >> 16) & 0xffu) + 32768u) >> 16;
    const uint32_t g = (w00 * ((p00 >> 8) & 0xffu) + w01 * ((p01 >> 8) & 0xffu) +
                        w10 * ((p10 >> 8) & 0xffu) + w11 * ((p11 >> 8) & 0xffu) + 32768u) >> 16;
    const uint32_t b = (w00 * (p00 & 0xffu) + w01 * (p01 & 0xffu) +
                        w10 * (p10 & 0xffu) + w11 * (p11 & 0xffu) + 32768u) >> 16;
    return premultiplyStraightArgb((a << 24) | (r << 16) | (g << 8) | b);
}

static inline void computeScaledDims(uint32_t rawW, uint32_t rawH,
                                     uint32_t logicalW, uint32_t logicalH,
                                     uint32_t nativeW, uint32_t nativeH,
                                     uint32_t *outW, uint32_t *outH)
{
    uint32_t dw = rawW;
    uint32_t dh = rawH;
    if (logicalW && logicalH && nativeW && nativeH &&
        (logicalW != nativeW || logicalH != nativeH)) {
        const uint64_t uw = ((uint64_t)rawW * (uint64_t)nativeW + (uint64_t)(logicalW / 2u)) / (uint64_t)logicalW;
        const uint64_t uh = ((uint64_t)rawH * (uint64_t)nativeH + (uint64_t)(logicalH / 2u)) / (uint64_t)logicalH;
        dw = (uw == 0ull) ? 1u : ((uw > (uint64_t)kMaxDim) ? kMaxDim : (uint32_t)uw);
        dh = (uh == 0ull) ? 1u : ((uh > (uint64_t)kMaxDim) ? kMaxDim : (uint32_t)uh);
    }
    if (outW) *outW = dw;
    if (outH) *outH = dh;
}

// Resample straight-alpha cursor buffer `src` (rawW x rawH, stride `srcStridePx` pixels) into
// hardware cursor plane slot `dst` (dim x dim, stride `dim` pixels) in premultiplied ARGB_AX format.
// Uses exact 16.8 step `(dstCoord * 256 * logical) / native` (or `(dstCoord * 256 * raw) / dw` if
// clamped at kMaxDim=256 so 256x256 Accessibility cursors are never cropped) and zeroes all padding.
static inline void resampleCursorPlane(const uint32_t *src, uint32_t srcStridePx,
                                       uint32_t rawW, uint32_t rawH,
                                       uint32_t logicalW, uint32_t logicalH,
                                       uint32_t nativeW, uint32_t nativeH,
                                       uint32_t *dst, uint32_t dim,
                                       uint32_t *outDw = nullptr, uint32_t *outDh = nullptr)
{
    if (!dst || dim == 0u)
        return;
    if (!src || rawW == 0u || rawH == 0u || srcStridePx < rawW) {
        for (uint32_t i = 0u; i < dim * dim; ++i)
            dst[i] = 0u;
        if (outDw) *outDw = 0u;
        if (outDh) *outDh = 0u;
        return;
    }
    if (rawW > kMaxDim) rawW = kMaxDim;
    if (rawH > kMaxDim) rawH = kMaxDim;

    const bool scaled = (logicalW != 0u && logicalH != 0u && nativeW != 0u && nativeH != 0u) &&
                        (logicalW != nativeW || logicalH != nativeH);
    uint32_t dw = rawW;
    uint32_t dh = rawH;
    bool clampedW = false;
    bool clampedH = false;
    if (scaled) {
        const uint64_t uw = ((uint64_t)rawW * (uint64_t)nativeW + (uint64_t)(logicalW / 2u)) / (uint64_t)logicalW;
        const uint64_t uh = ((uint64_t)rawH * (uint64_t)nativeH + (uint64_t)(logicalH / 2u)) / (uint64_t)logicalH;
        clampedW = (uw > (uint64_t)kMaxDim);
        clampedH = (uh > (uint64_t)kMaxDim);
        dw = (uw == 0ull) ? 1u : (clampedW ? kMaxDim : (uint32_t)uw);
        dh = (uh == 0ull) ? 1u : (clampedH ? kMaxDim : (uint32_t)uh);
    }
    if (dw > dim) dw = dim;
    if (dh > dim) dh = dim;
    if (outDw) *outDw = dw;
    if (outDh) *outDh = dh;

    if (!scaled) {
        for (uint32_t y = 0u; y < dim; ++y) {
            uint32_t *drow = dst + (uint64_t)y * dim;
            if (y < dh) {
                const uint32_t *srow = src + (uint64_t)y * srcStridePx;
                for (uint32_t x = 0u; x < dw; ++x)
                    drow[x] = premultiplyStraightArgb(srow[x]);
                for (uint32_t x = dw; x < dim; ++x)
                    drow[x] = 0u;
            } else {
                for (uint32_t x = 0u; x < dim; ++x)
                    drow[x] = 0u;
            }
        }
        return;
    }

    const uint64_t xNum = clampedW ? (uint64_t)rawW : (uint64_t)logicalW;
    const uint64_t xDen = clampedW ? (uint64_t)dw   : (uint64_t)nativeW;
    const uint64_t yNum = clampedH ? (uint64_t)rawH : (uint64_t)logicalH;
    const uint64_t yDen = clampedH ? (uint64_t)dh   : (uint64_t)nativeH;

    for (uint32_t y = 0u; y < dim; ++y) {
        uint32_t *drow = dst + (uint64_t)y * dim;
        if (y < dh) {
            const uint32_t fy = (uint32_t)(((uint64_t)y * 256ull * yNum) / yDen);
            const uint32_t y0 = fy >> 8;
            const uint32_t ty = fy & 0xffu;
            if (y0 >= rawH) {
                for (uint32_t x = 0u; x < dim; ++x)
                    drow[x] = 0u;
                continue;
            }
            const uint32_t *row0 = src + (uint64_t)y0 * srcStridePx;
            const uint32_t *row1 = (y0 + 1u < rawH) ? (src + (uint64_t)(y0 + 1u) * srcStridePx) : nullptr;
            for (uint32_t x = 0u; x < dw; ++x) {
                const uint32_t fx = (uint32_t)(((uint64_t)x * 256ull * xNum) / xDen);
                const uint32_t x0 = fx >> 8;
                const uint32_t tx = fx & 0xffu;
                if (x0 >= rawW) {
                    drow[x] = 0u;
                    continue;
                }
                const uint32_t p00 = row0[x0];
                const uint32_t p01 = (x0 + 1u < rawW) ? row0[x0 + 1u] : 0u;
                const uint32_t p10 = row1 ? row1[x0] : 0u;
                const uint32_t p11 = (row1 && (x0 + 1u < rawW)) ? row1[x0 + 1u] : 0u;
                drow[x] = bilerpStraightToPremul(p00, p01, p10, p11, tx, ty);
            }
            for (uint32_t x = dw; x < dim; ++x)
                drow[x] = 0u;
        } else {
            for (uint32_t x = 0u; x < dim; ++x)
                drow[x] = 0u;
        }
    }
}

static inline void computeScaledPos(int32_t x, int32_t y,
                                    uint16_t hotX, uint16_t hotY,
                                    uint32_t logicalW, uint32_t logicalH,
                                    uint32_t nativeW, uint32_t nativeH,
                                    int32_t *outX, int32_t *outY,
                                    uint32_t rawW = 0u, uint32_t rawH = 0u)
{
    int32_t hwX = x;
    int32_t hwY = y;
    if (logicalW && logicalH && nativeW && nativeH &&
        (logicalW != nativeW || logicalH != nativeH)) {
        const int64_t locX = (int64_t)x + (int64_t)hotX;
        const int64_t locY = (int64_t)y + (int64_t)hotY;

        int64_t hwHotX = ((int64_t)hotX * (int64_t)nativeW + (int64_t)(logicalW / 2u)) / (int64_t)logicalW;
        int64_t hwHotY = ((int64_t)hotY * (int64_t)nativeH + (int64_t)(logicalH / 2u)) / (int64_t)logicalH;
        if (rawW > 0u) {
            const uint32_t cRawW = (rawW > kMaxDim) ? kMaxDim : rawW;
            const uint64_t uw = ((uint64_t)cRawW * (uint64_t)nativeW + (uint64_t)(logicalW / 2u)) / (uint64_t)logicalW;
            const uint32_t dw = (uw == 0ull) ? 1u : ((uw > (uint64_t)kMaxDim) ? kMaxDim : (uint32_t)uw);
            if (uw > (uint64_t)kMaxDim)
                hwHotX = ((int64_t)hotX * (int64_t)kMaxDim + (int64_t)(cRawW / 2u)) / (int64_t)cRawW;
            if (hwHotX < 0) hwHotX = 0;
            if (hwHotX >= (int64_t)dw) hwHotX = (int64_t)(dw - 1u);
        }
        if (rawH > 0u) {
            const uint32_t cRawH = (rawH > kMaxDim) ? kMaxDim : rawH;
            const uint64_t uh = ((uint64_t)cRawH * (uint64_t)nativeH + (uint64_t)(logicalH / 2u)) / (uint64_t)logicalH;
            const uint32_t dh = (uh == 0ull) ? 1u : ((uh > (uint64_t)kMaxDim) ? kMaxDim : (uint32_t)uh);
            if (uh > (uint64_t)kMaxDim)
                hwHotY = ((int64_t)hotY * (int64_t)kMaxDim + (int64_t)(cRawH / 2u)) / (int64_t)cRawH;
            if (hwHotY < 0) hwHotY = 0;
            if (hwHotY >= (int64_t)dh) hwHotY = (int64_t)(dh - 1u);
        }

        const int64_t hwLocX = (locX >= 0)
            ? ((locX * (int64_t)nativeW + (int64_t)(logicalW / 2u)) / (int64_t)logicalW)
            : -(((-locX) * (int64_t)nativeW + (int64_t)(logicalW / 2u)) / (int64_t)logicalW);
        const int64_t hwLocY = (locY >= 0)
            ? ((locY * (int64_t)nativeH + (int64_t)(logicalH / 2u)) / (int64_t)logicalH)
            : -(((-locY) * (int64_t)nativeH + (int64_t)(logicalH / 2u)) / (int64_t)logicalH);

        hwX = (int32_t)(hwLocX - hwHotX);
        hwY = (int32_t)(hwLocY - hwHotY);
    }
    if (outX) *outX = hwX;
    if (outY) *outY = hwY;
}

static inline uint32_t encodePos(int32_t hwX, int32_t hwY)
{
    int32_t cx = hwX;
    int32_t cy = hwY;
    if (cx < -4095) cx = -4095;
    if (cx >  4095) cx =  4095;
    if (cy < -4095) cy = -4095;
    if (cy >  4095) cy =  4095;
    const uint32_t xField = (cx < 0)
        ? ((1u << 15) | ((uint32_t)(-cx) & 0x1fffu))
        : ((uint32_t)cx & 0x1fffu);
    const uint32_t yField = (cy < 0)
        ? ((1u << 31) | (((uint32_t)(-cy) & 0x1fffu) << 16))
        : (((uint32_t)cy & 0x1fffu) << 16);
    return xField | yField;
}

struct RegCommit {
    uint32_t fbcCtl;
    uint32_t ctl;
    uint32_t pos;
    uint32_t base;
    bool writeFbc;
    bool writeCtl;
};

// Build Intel Display v14 cursor MMIO sequence (CUR_FBC_CTL -> CUR_CTL -> CUR_POS -> CUR_BASE).
// Disabling ALWAYS writes CUR_FBC_CTL=0, CUR_CTL=0, CUR_POS=0, CUR_BASE=0 so CUR_SURFLIVE_A
// unlatches cleanly on next VBlank with zero frozen ghost cursor under Metal windowed cursors.
static inline RegCommit buildRegCommit(bool on, uint32_t modeCtl, uint32_t baseGgtt,
                                       int32_t hwX, int32_t hwY,
                                       bool prevOn, uint32_t prevCtl, bool forceCtl)
{
    if (!on || modeCtl == kModeDisable || baseGgtt == 0u) {
        const bool needCtl = prevOn || (prevCtl != kModeDisable) || forceCtl;
        return { 0u, kModeDisable, 0u, 0u, needCtl, needCtl };
    }
    const bool needCtl = (!prevOn) || (prevCtl != modeCtl) || forceCtl;
    return { 0u, modeCtl, encodePos(hwX, hwY), baseGgtt, needCtl, needCtl };
}

} // namespace XifbCursor

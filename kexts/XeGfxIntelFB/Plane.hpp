#pragma once
#include "HdmiMode.hpp"

// Pipe B, double-buffered linear XRGB8888 plane (Slot 0 = 0x30000000, Slot 1 = 0x32000000).
// GGTT 64 MiB reservation [0x30000000, 0x34000000) belongs to XeGfx 0.0.53 stage 7.
namespace HdmiB {

constexpr unsigned externalBase = kExternalSlot0;
constexpr unsigned externalSlot1 = kExternalSlot1;
constexpr unsigned externalSlotBytes = kExternalSlotBytes;

static inline unsigned planeWm0Blocks(unsigned stride) {
    const unsigned blocksPerLine = (stride + 511u) / 512u;
    unsigned blocks = blocksPerLine * 4u + 2u; // 62 @ 1080p (stride 7680), 82 @ 1440p, 122 @ 4K30
    if (blocks < 32u) blocks = 32u;
    if (blocks > 400u) blocks = 400u; // DDB allocation is 2006 blocks [0, 2006)
    return blocks;
}

static inline unsigned planeWm0Reg(unsigned stride) {
    return 0x80000000u | (4u << 14) | (planeWm0Blocks(stride) & 0xfffu);
}

static inline unsigned planeWmSagvLines(unsigned stride) {
    const unsigned blocksPerLine = (stride + 511u) / 512u;
    unsigned lines = 52u; // wm0 (4 lines) + 48 lines SAGV margin (within +32..64 lines)
    if (blocksPerLine > 0u) {
        const unsigned maxLines = 1900u / blocksPerLine; // keep strictly < 2006 DDB blocks
        if (lines > maxLines) lines = maxLines;
    }
    if (lines < 4u) lines = 4u;
    return lines;
}

static inline unsigned planeWmSagvBlocks(unsigned stride) {
    const unsigned blocksPerLine = (stride + 511u) / 512u;
    unsigned blocks = blocksPerLine * planeWmSagvLines(stride) + 2u;
    const unsigned wm0 = planeWm0Blocks(stride);
    if (blocks < wm0) blocks = wm0;
    if (blocks > 1950u) blocks = 1950u; // strictly < 2006 DDB blocks [0, 2006)
    return blocks;
}

static inline unsigned planeWmSagvReg(unsigned stride) {
    return 0x80000000u | ((planeWmSagvLines(stride) & 0x1fffu) << 14) | (planeWmSagvBlocks(stride) & 0xfffu);
}

static inline unsigned planeWmTransReg(unsigned stride) {
    return (planeWm0Blocks(stride) * 2u + 13u) & 0xfffu; // 0x89 @ 1080p, 0xb1 @ 1440p, 0x101 @ 4K30
}

struct Plane {
    static constexpr unsigned colorCtl = 0x711cc, gammaDisable = 1u << 13; // i915 PLANE_COLOR_PLANE_GAMMA_DISABLE
    static constexpr unsigned kSetupCount = 11u;

    struct RegVal { unsigned offset, value; };
    RegVal activeSetup[kSetupCount] = {};
    unsigned saved[kSetupCount] = {};
    unsigned count = 0, blocked = 0, got = 0, live = 0, restored = 0;
    unsigned curWidth = 0, curHeight = 0, curStride = 0, curFrameMs = 17u;

    static void buildSetup(const ModeTiming &m, unsigned initialSurf, RegVal out[kSetupCount]) {
        const unsigned stride = modeStride(m.hActive);
        const unsigned wm0 = planeWm0Reg(stride);
        const unsigned wmSagv = planeWmSagvReg(stride);
        const unsigned wmTrans = planeWmTransReg(stride);
        const unsigned sizeReg = (((unsigned)m.vActive - 1u) << 16) | ((unsigned)m.hActive - 1u);
        out[0]  = {0x7127c, 0x07d50000u};    // PLANE_BUF_CFG_1_B: DDB [0, 2006) on Slice 3/4
        out[1]  = {0x71240, wm0};            // PLANE_WM_1_B_0
        out[2]  = {0x71258, wmSagv};         // PLANE_WM_SAGV_1_B (+48 lines SAGV margin, < 2006 blocks)
        out[3]  = {0x71268, wmTrans};        // PLANE_WM_TRANS_1_B
        out[4]  = {0x71188, stride / 64u};   // PLANE_STRIDE_1_B (12-bit mask preserves [31:12])
        out[5]  = {0x7118c, 0u};             // PLANE_POS_1_B
        out[6]  = {0x71190, sizeReg};        // PLANE_SIZE_1_B
        out[7]  = {0x711a4, 0u};             // PLANE_OFFSET_1_B
        out[8]  = {colorCtl, gammaDisable};  // PLANE_COLOR_CTL_1_B bit 13 set (fb32 fix)
        out[9]  = {0x71180, 0x84000008u};    // PLANE_CTL_1_B: linear XRGB8888 enable
        out[10] = {0x7119c, initialSurf};    // PLANE_SURF_1_B
    }

    bool program(unsigned reg, unsigned target, unsigned current) {
        // i915 PLANE_STRIDE__MASK is bits 11:0; PLANE_COLOR_CTL only touches bit 13 (gammaDisable).
        const unsigned mask = (reg == 0x71188u) ? 0xfffu : (reg == colorCtl ? gammaDisable : ~0u);
        if (current != ~0u) {
            xw(reg, (current & ~mask) | (target & mask));
            current = xr(reg);
            if (current != ~0u && !((current ^ target) & mask)) return true;
        }
        if (!blocked) { blocked = reg; got = current; }
        return false;
    }

    bool frames(unsigned frameMs = 34u) {
        const unsigned maxWaitMs = frameMs * 4u < 80u ? 80u : (frameMs * 4u > 200u ? 200u : frameMs * 4u);
        const unsigned before = xr(0x71040);
        for (unsigned i = 0; i < maxWaitMs; ++i) {
            IOSleep(1);
            if (xr(0x71008) == 0xffffffffu) return false;
            const unsigned delta = xr(0x71040) - before;
            if (delta >= 2u && delta < 16u) return true;
        }
        return false;
    }

    bool enable(const ModeTiming &m, unsigned initialSurf = kExternalSlot0) {
        blocked = 0; got = 0; live = 0; restored = 0;
        if (count) return false;
        if (initialSurf != kExternalSlot0 && initialSurf != kExternalSlot1) return false;
        if (!modeValid(m, false)) return false;
        if ((xr(0x4438c) & 0x80000000u) || xr(0x71008) != 0xc0000000u ||
            (xr(0x71180) & 0x80000000u) || xr(0x7119c) || xr(0x711ac))
            return false;
        constexpr unsigned slices[] = {0x45008, 0x44fe8, 0x44300, 0x44304};
        for (unsigned r : slices) {
            const unsigned v = xr(r);
            if ((v & 0xc0000000u) != 0xc0000000u || v == 0xffffffffu) return false;
        }
        buildSetup(m, initialSurf, activeSetup);
        curWidth = m.hActive;
        curHeight = m.vActive;
        curStride = modeStride(m.hActive);
        const uint64_t fns = modeFrameNs(m);
        curFrameMs = (unsigned)((fns + 999999ull) / 1000000ull);
        if (curFrameMs < 8u) curFrameMs = 8u;

        for (unsigned idx = 0; idx < kSetupCount; ++idx) {
            const unsigned reg = activeSetup[idx].offset;
            const unsigned old = xr(reg);
            if (old == 0xffffffffu) { blocked = reg; got = old; return false; }
            saved[count++] = old;
            if (!program(reg, activeSetup[idx].value, old)) return false;
        }
        if (!frames(curFrameMs)) { blocked = 0x71040; got = xr(blocked); return false; }
        live = xr(0x711ac);
        const unsigned color = xr(colorCtl);
        if (color == ~0u || !(color & gammaDisable)) { blocked = colorCtl; got = color; return false; }
        if ((live & ~0xfffu) != initialSurf) { blocked = 0x711ac; got = live; return false; }
        return true;
    }

    // Atomic double-buffer page-flip via PLANE_SURF_1_B (0x7119c) with optional bounded latch wait on 0x711ac.
    // Sets *writtenOut = true ONLY if 0x7119c was actually written (so unissued flips never jam pendingFlip).
    static bool flipTo(unsigned slot, unsigned frameMs, bool waitLatch,
                       const volatile bool *abortFlag = nullptr, bool *writtenOut = nullptr) {
        if (writtenOut) *writtenOut = false;
        if (slot > 1u) return false;
        const unsigned target = (slot == 1u) ? kExternalSlot1 : kExternalSlot0;
        if ((xr(0x71008) & 0xc0000000u) != 0xc0000000u) return false;
        if (!(xr(0x71180) & 0x80000000u)) return false;
        const unsigned cur = xr(0x7119c);
        if (cur == 0xffffffffu) return false;
        xw(0x7119c, target | (cur & 0xfffu));
        if (writtenOut) *writtenOut = true;
        if (!waitLatch) return true;
        unsigned maxMs = frameMs * 2u + 20u;
        if (maxMs < 50u) maxMs = 50u;
        if (maxMs > 150u) maxMs = 150u;
        for (unsigned i = 0; i <= maxMs; ++i) {
            if (abortFlag && *abortFlag) return false;
            if ((xr(0x71008) & 0xc0000000u) != 0xc0000000u) return false;
            const unsigned liveAddr = xr(0x711ac);
            if (liveAddr == 0xffffffffu) return false;
            if ((liveAddr & ~0xfffu) == target) return true;
            if (i < maxMs) IOSleep(1);
        }
        const unsigned finalLive = xr(0x711ac);
        return finalLive != 0xffffffffu && (finalLive & ~0xfffu) == target;
    }

    bool disable() {
        if (!count) { restored = 1; return true; }
        if (count >= kSetupCount - 1u) {
            xw(0x71180, 0u);
            xw(0x7119c, 0u);
            if (!frames(curFrameMs)) return false;
            if (xr(0x71180) & 0x80000000u) return false;
            const unsigned curLive = xr(0x711ac) & ~0xfffu;
            if (curLive == kExternalSlot0 || curLive == kExternalSlot1) return false;
        }
        bool ok = true;
        while (count) {
            const unsigned i = --count;
            const unsigned reg = activeSetup[i].offset;
            if (!program(reg, saved[i], xr(reg))) ok = false;
        }
        restored = ok ? 1u : 0u;
        return ok;
    }
};

} // namespace HdmiB

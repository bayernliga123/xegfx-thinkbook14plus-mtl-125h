#pragma once
#include "HdmiMode.hpp"
#include "DirectScan.hpp"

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
    return 0x80000000u | (planeWm0Blocks(stride) + 14u);
}

struct Plane {
    static constexpr unsigned xrgb8888 = 0x84000008u, xrgb2101010 = 0x82000008u;
    static constexpr unsigned colorCtl = 0x711cc, gammaDisable = 1u << 13; // i915 PLANE_COLOR_PLANE_GAMMA_DISABLE
    static constexpr unsigned mbusDboxCtlB = 0x7103cu;                     // i915 _PIPEB_MBUS_DBOX_CTL
    // i915 skl_watermark.c pipe_mbus_dbox_ctl() for MTL Display 14.00 (unjoined MBUS, Pipe B sole pipe in Bank 1):
    // B2B_MAX(16) | B2B_DELAY(1) | REGULATE_B2B_EN | BW_8CREDITS_MTL(3) | B_CREDIT(0xA) | I_CREDIT(2) | A_CREDIT(8)
    static constexpr unsigned mbusDboxMtlPipeB =
        (16u << 20) | (1u << 17) | (1u << 16) | (3u << 14) | (0xau << 8) | (2u << 5) | 8u; // 0x0103ca48u
    static constexpr unsigned mbusDboxMask =
        (0x1fu << 20) | (0x7u << 17) | (1u << 16) | (0x3u << 14) | (0x1fu << 8) | (0x7u << 5) | 0xfu; // 0x01ffdfefu
    static constexpr unsigned kSetupCount = 13u;

    struct RegVal { unsigned offset, value; };
    RegVal activeSetup[kSetupCount] = {};
    unsigned saved[kSetupCount] = {};
    uint32_t enabledDbufMask = 0u;
    uint32_t savedDbuf[2] = {};
    unsigned count = 0, blocked = 0, got = 0, live = 0, restored = 0;
    unsigned curWidth = 0, curHeight = 0, curStride = 0, curFrameMs = 17u;

    static void buildSetup(const ModeTiming &m, unsigned initialSurf, RegVal out[kSetupCount]) {
        const unsigned stride = modeStride(m.hActive);
        const unsigned wm0 = planeWm0Reg(stride);
        const unsigned wmSagv = planeWmSagvReg(stride);
        const unsigned wmTrans = planeWmTransReg(stride);
        const unsigned sizeReg = (((unsigned)m.vActive - 1u) << 16) | ((unsigned)m.hActive - 1u);
        out[0]  = {mbusDboxCtlB, mbusDboxMtlPipeB}; // PIPE_MBUS_DBOX_CTL_B (MTL Display 14.00)
        out[1]  = {0x7127c, 0x07d50000u};           // PLANE_BUF_CFG_1_B: DDB [0, 2006) on Slice 3/4
        out[2]  = {0x71240, wm0};                   // PLANE_WM_1_B_0
        out[3]  = {0x71258, wmSagv};                // PLANE_WM_SAGV_1_B (+48 lines SAGV margin, < 2006 blocks)
        out[4]  = {0x71268, wmTrans};               // PLANE_WM_TRANS_1_B (PLANE_WM_EN set)
        out[5]  = {0x7125c, 0x80000000u | (planeWmSagvBlocks(stride) + 14u)}; // PLANE_WM_SAGV_TRANS_1_B
        out[6]  = {0x71188, stride / 64u};          // PLANE_STRIDE_1_B (12-bit mask preserves [31:12])
        out[7]  = {0x7118c, 0u};                    // PLANE_POS_1_B
        out[8]  = {0x71190, sizeReg};               // PLANE_SIZE_1_B
        out[9]  = {0x711a4, 0u};                    // PLANE_OFFSET_1_B
        out[10] = {colorCtl, gammaDisable};         // PLANE_COLOR_CTL_1_B bit 13 set (fb32 fix)
        out[11] = {0x71180, xrgb8888};           // PLANE_CTL_1_B: linear XRGB8888 enable
        out[12] = {0x7119c, initialSurf};           // PLANE_SURF_1_B
    }

    bool program(unsigned reg, unsigned target, unsigned current) {
        // Preserve reserved bits on PIPE_MBUS_DBOX_CTL_B, PLANE_STRIDE [31:12], and PLANE_COLOR_CTL outside bit 13.
        const unsigned mask = (reg == mbusDboxCtlB) ? mbusDboxMask :
                              (reg == 0x71188u) ? 0xfffu :
                              (reg == colorCtl ? gammaDisable : ~0u);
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

    // Unjoined MTL assigns A and B separate two-slice banks. Joining or sharing needs a panel modeset.
    bool bufferReady(const ModeTiming &m) {
        auto refuse = [&](unsigned r, unsigned v) { blocked = r; got = v; return false; };
        const unsigned mbus = xr(0x4438c);
        if (mbus & 0x80000000u) return refuse(0x4438c, mbus);
        constexpr unsigned other[] = {0x72008, 0x73008};
        for (unsigned r : other) {
            const unsigned v = xr(r);
            if (v & 0xc0000000u) return refuse(r, v);
        }
        const unsigned ddb = xr(0x7027c), start = ddb & 8191, end = (ddb >> 16) & 8191;
        if (!end || end < start || end >= 2048) return refuse(0x7027c, ddb);
        constexpr unsigned slices[] = {0x45008, 0x44fe8, 0x44300, 0x44304};
        for (unsigned i = 0; i < 4; ++i) {
            const unsigned v = xr(slices[i]), state = v >> 30;
            if (v == ~0u || (state && state != 3) ||
                (i >= start / 1024 && i <= end / 1024 && state != 3))
                return refuse(slices[i], v);
        }
        // A live or pending surface cannot be replaced even if its plane is disabled.
        constexpr unsigned surfaces[] = {0x7119c, 0x711ac};
        for (unsigned r : surfaces) {
            const unsigned v = xr(r);
            if (v) return refuse(r, v);
        }
        // EdpStart::watermarks, linear 32 bpp. Keep the existing margins only if they cover firmware latency.
        const unsigned base = xr(0x45780), sagv = xr(0x4578c);
        const unsigned us = (base & 8191) ? base & 8191 : 6;
        const unsigned stride = modeStride(m.hActive);
        auto fits = [&](unsigned latency, unsigned lines, unsigned blocks) {
            const uint64_t pixels = uint64_t(latency) * m.pclkKhz; // microseconds times kHz, in thousandths of a pixel
            const unsigned line = m.hTotal * 1000u;
            const unsigned need = (pixels + line - 1) / line;
            return need <= lines && need * ((stride + 511) / 512 + 1) + 1 <= blocks && blocks + 14 < 2006;
        };
        if (!fits(us, 4, planeWm0Blocks(stride))) return refuse(0x45780, base);
        if (!fits(us + (sagv & 8191), planeWmSagvLines(stride), planeWmSagvBlocks(stride)))
            return refuse(0x4578c, sagv);
        return true;
    }

    bool enable(const ModeTiming &m, unsigned initialSurf = kExternalSlot0) {
        blocked = 0; got = 0; live = 0; restored = 0;
        if (count) return false;
        if (initialSurf != kExternalSlot0 && initialSurf != kExternalSlot1) return false;
        if (!modeValid(m, false)) return false;
        if (!bufferReady(m)) return false;
        if (xr(0x71008) != 0xc0000000u) { blocked = 0x71008u; got = xr(0x71008u); return false; }
        if (xr(0x71180) & 0x80000000u) { blocked = 0x71180u; got = xr(0x71180u); return false; }
        // S2/S3 may be powered off after S0ix/DC5; enable per i915 gen9_dbuf_slice_set and restore on disable().
        constexpr unsigned extSlices[] = {0x44300u, 0x44304u};
        for (unsigned si = 0; si < 2u; ++si) {
            const unsigned r = extSlices[si];
            const unsigned v = xr(r);
            if (v == 0xffffffffu) { blocked = r; got = v; return false; }
            if ((v & 0xc0000000u) != 0xc0000000u) {
                savedDbuf[si] = v;
                unsigned nv = v | 0x80000000u;
                if ((nv & 0x00f80000u) == 0u) nv |= 0x00400000u; // DBUF_TRACKER_STATE_SERVICE(8)
                xw(r, nv);
                (void)xr(r);
                enabledDbufMask |= (1u << si);
                bool up = false;
                for (unsigned t = 0; t < 200u; ++t) {
                    if ((xr(r) & 0xc0000000u) == 0xc0000000u) { up = true; break; }
                    IODelay(10);
                }
                if (!up) { blocked = r; got = xr(r); return false; }
            }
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
        return flipToAddress((slot == 1u) ? kExternalSlot1 : kExternalSlot0, frameMs, waitLatch, abortFlag, writtenOut);
    }

    static bool flipToAddress(unsigned target, unsigned frameMs, bool waitLatch,
                              const volatile bool *abortFlag = nullptr, bool *writtenOut = nullptr) {
        if (writtenOut) *writtenOut = false;
        if (!ownScanout(target)) return false;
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
        if (!count && !enabledDbufMask) { restored = 1; return true; }
        if (count >= kSetupCount - 1u) {
            xw(0x71180, 0u);
            xw(0x7119c, 0u);
            if (!frames(curFrameMs)) return false;
            if (xr(0x71180) & 0x80000000u) return false;
            if (ownScanout(xr(0x711ac))) return false;
        }
        bool ok = true;
        while (count) {
            const unsigned i = --count;
            const unsigned reg = activeSetup[i].offset;
            if (!program(reg, saved[i], xr(reg))) ok = false;
        }
        constexpr unsigned extSlices[] = {0x44300u, 0x44304u};
        for (unsigned si = 0; si < 2u; ++si) {
            if (!(enabledDbufMask & (1u << si))) continue;
            const unsigned r = extSlices[si];
            xw(r, savedDbuf[si] & ~0x80000000u);
            (void)xr(r);
            bool down = false;
            for (unsigned t = 0; t < 200u; ++t) {
                if (!(xr(r) & 0x40000000u)) { down = true; break; }
                IODelay(10);
            }
            if (down) enabledDbufMask &= ~(1u << si);
            else ok = false;
        }
        restored = ok ? 1u : 0u;
        return ok;
    }
};

} // namespace HdmiB

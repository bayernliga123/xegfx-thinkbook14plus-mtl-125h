#pragma once
#include "PipeB.hpp"
#include "PowerB.hpp"
#include "Plane.hpp"
#include "C10Read.hpp"

// Symmetric Pipe B + C10 PHY + DDI B + Plane 1B hardware bring-up and tear-down engine.
// Supports any C10-verified HDMI mode without touching CDCLK or Pipe A eDP.
namespace HdmiB {

struct LinkEngine {
    static constexpr unsigned kC10Count = 28u;
    static constexpr unsigned kTxCount  = 18u;
    static constexpr unsigned kTransCfgCount = 5u;
    static constexpr unsigned kTransTimCount = 7u;

    Wells wells;
    PanelBaseline panel{};
    Plane plane;
    ModeTiming activeMode = {};
    uint32_t activePclkKhz = 0u;
    unsigned linkCdclkKhz = 0u;

    // Stage tracking for exact reverse-order tear-down (even on mid-bring-up failure).
    bool stWells    = false;
    bool stRef      = false;
    bool stLane     = false;
    bool stPm       = false;
    bool stPllSnap  = false;
    bool stPllProg  = false;
    bool stPllLock  = false;
    bool stD2D      = false;
    bool stTx       = false;
    bool stWidth    = false;
    bool stRoute    = false;
    bool stTrans    = false;
    bool stDip      = false;
    bool stFunc     = false;
    bool stPipe     = false;
    bool stDdi      = false;
    bool stPlane    = false;
    bool stAudio    = false;
    bool stAudioDirty = false;
    bool activeHdmiMode = false;
    bool activeHighTmds = false;

    // Saved register snapshots
    uint32_t portBBase = 0;
    uint32_t savedClockB = 0;
    uint32_t savedBuf3 = 0u;
    uint32_t savedDipCtl = 0u;
    uint32_t savedTimers[2] = {};
    uint32_t pmBefore0 = 0u, pmBefore1 = 0u, pmReq0 = 0u, pmReq1 = 0u;
    struct AudioSnapshot {
        uint32_t tsN, tsM, freq, pinBuf, pinEld, cfgB, mCtsB, dipEldB;
    } savedAudio = {};
    uint8_t  c10Orig[kC10Count] = {};
    uint8_t  txOrig[kTxCount] = {};
    Timing   savedTrans[kTransCfgCount + kTransTimCount] = {};
    unsigned savedTransCount = 0u;

    // Diagnostics
    uint32_t failedStep = 0u, failedReg = 0u, failedGot = 0u, cleanupFlags = 0u, mismatch = 0u;

    static unsigned c10AddrAt(unsigned i) {
        if (i < 20u) return 0xc00u + i;
        constexpr unsigned rest[] = {0xc20u, 0xc30u, 0xd02u, 0xd02u, 0x402u, 0x602u, 0x402u, 0x602u};
        return rest[i - 20u];
    }

    bool transfer(unsigned lane, unsigned addr, Op op, uint8_t &v, bool restoring, bool tx = false) {
        uint32_t raw = 0u;
        const uint32_t expPortB = portBBase | 0x30000080u;
        LaneResult st = ReadFailed;
        for (unsigned i = 0; i < 3u && st == ReadFailed; ++i)   // three tries, as i915 __intel_cx0_read and __intel_cx0_write
            st = message(lane, raw, addr, op, op == Read ? 0u : v, restoring, tx, expPortB, wells.expectedPower);
        if (st != ReadOK) {
            if (!failedReg) { failedReg = (lane << 16) | addr; failedGot = raw; }
            return false;
        }
        if (op == Read) v = (uint8_t)(raw >> 16);
        return true;
    }

    bool control(unsigned lane, uint8_t bits, bool restore) {
        return transfer(lane, 0xc70u, Write, bits, restore);
    }

    bool c10Image(const C10PllEntry *pll, bool write, bool restoring) {
        for (unsigned i = 0; i < kC10Count; ++i) {
            if (write && i == 24u) {
                if (!control(0u, 7u, restoring) || !control(0u, 6u, restoring)) return false;
            }
            const unsigned lane = (i == 23u || i >= 26u) ? 1u : 0u;
            uint8_t v = c10Orig[i];
            if (write && !restoring) {
                if (i < 20u) v = (i >= 4u && i <= 8u) ? 0u : pll->pll[i]; // i915 intel_c10pll_update_pll: SSC off clears pll[4..8]
                else if (i == 20u) v = pll->cmn;
                else if (i == 21u) v = pll->tx;
                else v = (uint8_t)(v & (i < 24u ? 0xfcu : 0xbfu));
            }
            const Op op = !write ? Read : ((i < 20u && (i % 4u)) ? Stage : Write);
            if (!transfer(lane, c10AddrAt(i), op, v, restoring)) return false;
            if (!write && !restoring) c10Orig[i] = v;
            if (!write && restoring && c10Orig[i] != v) mismatch |= (1u << i);
        }
        return !write || (control(0u, 7u, restoring) && control(1u, 5u, restoring));
    }

    static bool changeState(unsigned state) {
        const uint32_t v = xr(buf2);
        if ((v & (resetBits | laneState | update)) || !busReady()) return false;
        const uint32_t select = (v & ~0x00ff0000u) | (state << 16);
        xw(buf2, select);
        if ((xr(buf2) & 0xf3ff0000u) != (state << 16)) return false;
        xw(buf2, select | update);
        return poll(buf2, update, 0u);
    }

    static constexpr unsigned kTxRegs[9] = {0xc23u, 0xc31u, 0xd71u, 0xd80u, 0xd81u, 0xd82u, 0xd90u, 0xd91u, 0xd92u};
    // i915 MTL C10 HDMI preset 9 (swing 62/0/0).
    static constexpr uint8_t  kTxBits[9] = {0xa0u, 0xc0u, 5u, 0u, 62u, 0u, 0u, 62u, 0u};
    static constexpr uint8_t  kTxMask[9] = {0xe0u, 0xe0u, 5u, 63u, 63u, 63u, 63u, 63u, 63u};

    uint8_t txValue(unsigned i, bool restore) const {
        const uint8_t v = txOrig[i];
        return restore ? v : (uint8_t)((v & ~kTxMask[i % 9u]) | kTxBits[i % 9u]);
    }

    bool checkTx(bool save, bool restore, bool live) {
        bool ok = true;
        for (unsigned i = 0; i < kTxCount; ++i) {
            uint8_t v = 0u;
            if (!transfer(i / 9u, kTxRegs[i % 9u], Read, v, restore && !save, live)) return false;
            if (save) txOrig[i] = v;
            else if (v != txValue(i, restore)) ok = false;
        }
        return ok;
    }

    bool writeTx(bool restore, bool live = true) {
        for (unsigned lane = 0; lane < 2u; ++lane) {
            uint8_t ctrl = lane ? 4u : 6u;
            if (!transfer(lane, 0xc70u, Write, ctrl, restore, live)) return false;
        }
        constexpr unsigned order[] = {0u, 1u, 3u, 4u, 5u, 6u, 7u, 8u, 2u};
        for (unsigned j : order) {
            for (unsigned lane = 0; lane < 2u; ++lane) {
                uint8_t v = txValue(lane * 9u + j, restore);
                if (!transfer(lane, kTxRegs[j], j ? Write : Stage, v, restore, live)) return false;
            }
        }
        for (unsigned lane = 0; lane < 2u; ++lane) {
            uint8_t ctrl = lane ? 5u : 7u;
            if (!transfer(lane, 0xc70u, Write, ctrl, restore, live)) return false;
        }
        return checkTx(false, restore, live);
    }

    static bool reopen() {
        uint32_t v = xr(buf2);
        if ((v & update) || v == 0xffffffffu || !idleB() || xr(pclkB) != 0x8400u) return false;
        xw(buf2, v | resetBits);
        if (!poll(buf2, resetBits | laneState, resetBits | laneState)) return false;
        xw(pclkB, 0x20008400u);
        if (!poll(pclkB, 0xffffffffu, 0x30008400u) || !busReady()) return false;
        v = xr(buf2);
        if ((v & 0xf30000f0u) != 0xf0000020u) return false;
        xw(buf2, (v & ~0xff0000u) | 0x220000u);
        v = xr(buf2);
        if ((v & 0xf3ff00f0u) != 0xf0220020u) return false;
        xw(buf2, v | update);
        if (!poll(buf2, update, 0u) || !inReset(xr(buf2))) return false;
        v = xr(buf2);
        if (!inReset(v)) return false;
        xw(buf2, v & ~resetBits);
        for (unsigned i = 0; i < 1500u; ++i) {
            if ((xr(buf2) & (resetBits | laneState | update)) == 0u) {
                return changeState(0x22u) && laneMatches(xr(buf2), 0u);
            }
            IODelay(10);
        }
        return false;
    }

    bool isUp() const { return stPlane && !(cleanupFlags & holdClock); }
    bool isAudioReady() const { return stAudio && isUp(); }
    bool isClockHeld() const { return (cleanupFlags & holdClock) != 0u; }
    bool hasActiveStages() const {
        return stWells || stRef || stLane || stPm || stPllSnap || stPllProg || stPllLock ||
               stD2D || stTx || stWidth || stRoute || stTrans || stDip || stFunc || stPipe || stDdi ||
               stPlane || stAudio || isClockHeld() || cleanupFlags != 0u;
    }

    // Meteor Lake Display 14 Pipe B HDMI audio bring-up (after PIPECONF_B + DDI_BUF_CTL_B, gated on hdmiMode && hasBasicAudio).
    bool enableAudio(const ModeTiming &m, const SinkCaps &caps) {
        if (stAudioDirty || !stPipe || !stDdi || !audioPipeActive()) return false;
        savedAudio.tsN     = xr(audTsCdclkN);
        savedAudio.tsM     = xr(audTsCdclkM);
        savedAudio.freq    = xr(audFreqCntrl);
        savedAudio.pinBuf  = xr(audPinBufCtl);
        savedAudio.pinEld  = xr(audPinEldCpVld);
        savedAudio.cfgB    = xr(audCfgB);
        savedAudio.mCtsB   = xr(audMCtsEnableB);
        savedAudio.dipEldB = xr(audDipEldCtrlB);
        if (savedAudio.tsN == 0xffffffffu || savedAudio.tsM == 0xffffffffu ||
            savedAudio.freq == 0xffffffffu || savedAudio.pinBuf == 0xffffffffu ||
            savedAudio.pinEld == 0xffffffffu || savedAudio.cfgB == 0xffffffffu ||
            savedAudio.mCtsB == 0xffffffffu || savedAudio.dipEldB == 0xffffffffu)
            return false;

        stAudioDirty = true;

        // 1. Display 14 global audio clock & iDisp pin buffer (BCLK 96 MHz)
        xw(audTsCdclkM, savedAudio.tsM & ~audTsCdclkMEn);
        xw(audTsCdclkN, linkCdclkKhz * audTsCdclkMVal / 24000u); // i915 get_aud_ts_cdclk_m_n
        xw(audTsCdclkM, audTsCdclkMVal | audTsCdclkMEn);
        xw(audFreqCntrl, audFreqGen12);
        xw(audPinBufCtl, savedAudio.pinBuf | audPinBufEnable);

        // 2. Assert AUDIO_OUTPUT_ENABLE(TRANS_B) with ELD_VALID cleared, wait 1 vblank
        xw(audPinEldCpVld, (savedAudio.pinEld & ~audEldValidB) | audOutputEnableB);
        if (!waitVblanks(1u, plane.curFrameMs) || !audioPipeActive()) return false;

        // 3. Program HW ELD buffer for Transcoder B and assert AUDIO_ELD_VALID(1)
        uint8_t eld[64] = {};
        const unsigned eldBytes = buildEld(caps, eld);
        const unsigned eldDwords = eldBytes / 4u;
        const uint32_t ctrl = xr(audDipEldCtrlB);
        if (ctrl == 0xffffffffu) return false;
        const unsigned hwBufDwords = (ctrl >> 10) & 0x1fu;
        if (!eldDwords || hwBufDwords < eldDwords) return false;
        const unsigned padDwords = (hwBufDwords > eldDwords && hwBufDwords <= 21u) ? hwBufDwords : eldDwords;
        xw(audDipEldCtrlB, ctrl & ~audEldAddrMask);
        for (unsigned i = 0u; i < padDwords; ++i) {
            uint32_t dw = 0u;
            if (i < eldDwords) {
                dw = (uint32_t)eld[i * 4u] |
                     ((uint32_t)eld[i * 4u + 1u] << 8) |
                     ((uint32_t)eld[i * 4u + 2u] << 16) |
                     ((uint32_t)eld[i * 4u + 3u] << 24);
            }
            xw(audEdidDataB, dw);
        }
        const uint32_t ctrlAfter = xr(audDipEldCtrlB);
        if (ctrlAfter == 0xffffffffu) return false;
        xw(audDipEldCtrlB, ctrlAfter & ~audEldAddrMask);
        const uint32_t vldNow = xr(audPinEldCpVld);
        if (vldNow == 0xffffffffu) return false;
        constexpr uint32_t readyBits = audOutputEnableB | audEldValidB;
        xw(audPinEldCpVld, vldNow | readyBits);

        // 4. Program HSW_AUD_CFG(1) (HDMI mode + PIXEL_CLOCK_HDMI + 48 kHz N) & clear manual CTS bits
        uint32_t cfg = xr(audCfgB);
        if (cfg == 0xffffffffu) return false;
        cfg &= ~(audCfgNValueIndex | audCfgPixelClockMask | audCfgNProgEnable | audCfgNMask | audCfgDisableNcts);
        cfg |= hdmiAudConfigValue(m.pclkKhz);
        xw(audCfgB, cfg);

        uint32_t mcts = xr(audMCtsEnableB);
        if (mcts == 0xffffffffu) return false;
        mcts &= ~audMCtsClearMask;
        xw(audMCtsEnableB, mcts);
        const uint32_t posted = xr(audPinEldCpVld);
        if (posted == 0xffffffffu || (posted & readyBits) != readyBits) return false;
        stAudio = true;
        return true;
    }

    // Reverse Display 14 HDMI audio tear-down BEFORE PIPECONF_B off; never blocks PW_2 lowering to 0x0c03.
    void disableAudio() {
        stAudio = false;
        if (!stAudioDirty) return;
        bool restored = false;
        const uint32_t f = xr(fuse);

        // Only access 0x65xxx registers when PW_2 (fuse bit 25) is powered on (avoids unclaimed MMIO after S0ix/D3 reset).
        const bool pw2Up = f != 0xffffffffu && (f & (1u << 25)) && xr(pipeB) != 0xffffffffu;
        if (pw2Up) {
            // 1. Disable audio timestamps (N_PROG_ENABLE=1, N=0, HDMI mode)
            uint32_t cfg = xr(audCfgB);
            if (cfg != 0xffffffffu) {
                cfg &= ~(audCfgNValueIndex | audCfgUpperNMask | audCfgLowerNMask);
                cfg |= audCfgNProgEnable;
                xw(audCfgB, cfg);
            }

            // 2. Clear AUDIO_ELD_VALID(1), wait 2 vblanks while Pipe B is still active, clear AUDIO_OUTPUT_ENABLE(1)
            uint32_t vld = xr(audPinEldCpVld);
            if (vld != 0xffffffffu) xw(audPinEldCpVld, vld & ~audEldValidB);
            if (audioPipeActive())
                (void)waitVblanks(2u, plane.curFrameMs);
            vld = xr(audPinEldCpVld);
            if (vld != 0xffffffffu) xw(audPinEldCpVld, vld & ~(audOutputEnableB | audEldValidB));

            // 3. Restore saved Transcoder B & PW_2 Display 14 audio registers cleanly before PW_2 drops
            const uint32_t fNow = xr(fuse);
            if (fNow != 0xffffffffu && (fNow & (1u << 25)) && xr(pipeB) != 0xffffffffu) {
                xw(audMCtsEnableB, savedAudio.mCtsB);
                xw(audCfgB, savedAudio.cfgB);
                xw(audDipEldCtrlB, savedAudio.dipEldB);
                const uint32_t curVld = xr(audPinEldCpVld);
                if (curVld != 0xffffffffu) {
                    xw(audPinEldCpVld, (curVld & ~(audOutputEnableB | audEldValidB)) |
                                       (savedAudio.pinEld & (audOutputEnableB | audEldValidB)));
                }
                xw(audFreqCntrl, savedAudio.freq);
                xw(audTsCdclkM, savedAudio.tsM & ~audTsCdclkMEn);
                xw(audTsCdclkN, savedAudio.tsN);
                if (savedAudio.tsM & audTsCdclkMEn) xw(audTsCdclkM, savedAudio.tsM);
                const uint32_t posted = xr(audPinEldCpVld);
                restored = curVld != 0xffffffffu && posted != 0xffffffffu &&
                           !((posted ^ savedAudio.pinEld) & (audOutputEnableB | audEldValidB));
            }
        }
        // Restore AUD_PIN_BUF_CTL enable bit (PG0/PW_1 domain) cleanly
        const uint32_t curPinBuf = xr(audPinBufCtl);
        if (curPinBuf != 0xffffffffu) {
            xw(audPinBufCtl, (curPinBuf & ~audPinBufEnable) | (savedAudio.pinBuf & audPinBufEnable));
            const uint32_t posted = xr(audPinBufCtl);
            if (restored && posted != 0xffffffffu && !((posted ^ savedAudio.pinBuf) & audPinBufEnable))
                stAudioDirty = false;
        }
    }

    static constexpr unsigned exitPolls = 20;
    unsigned hdrExitLeft = 0;

    // Only the active HDMI link owns this snapshot. A modeset can reset MISC
    // to zero without adding it to savedTrans, so restore it even on teardown.
    bool hdrActive = false, hdrDirty = false;
    uint32_t sdrMisc = 0, sdrDip = 0, sdrDrm[8] = {};
    static constexpr uint32_t pipeMiscB = 0x71030u;
    static constexpr uint32_t ditherMask = 0x1fcu; // truncate, BPC, dither enable/type

    bool inBlank() const {
        uint32_t line = xr(0x71000u) & 0xfffff;
        return line >= activeMode.vActive && line < activeMode.vTotal;
    }

    bool waitBlank() const {
        // Sleep through active video, then poll near the edge, including short CVT blanks.
        for (unsigned us = 0; us < plane.curFrameMs * 3000u; ) {
            uint32_t line = xr(0x71000u) & 0xfffff;
            if (line >= activeMode.vTotal) return false;
            if (line >= activeMode.vActive) {
                if (line - activeMode.vActive <= (activeMode.vTotal - activeMode.vActive) / 2u)
                    return audioPipeActive() && connected();
            } else if ((activeMode.vActive - line) * (uint64_t)activeMode.hTotal >
                       activeMode.pclkKhz * 2ull) {
                IOSleep(1);
                us += 1000;
                continue;
            }
            IODelay(10);
            us += 10;
        }
        return false;
    }

    bool saveSdr(uint32_t dip) {
        sdrMisc = xr(pipeMiscB);
        sdrDip = dip;
        if (sdrMisc == ~0u || (dip & (dipAviEnable | dipDrmEnable)) != dipAviEnable) return false;
        for (unsigned i = 0; i < 8; ++i) {
            sdrDrm[i] = xr(dipDrmDataB + i * 4);
            if (sdrDrm[i] == ~0u) return false;
        }
        return true;
    }

    void pollHdrExit() {
        if (!hdrExitLeft || --hdrExitLeft) return;
        xw(dipCtlB, sdrDip);
        writeDip(dipDrmDataB, sdrDrm);
    }

    bool programHdr(bool on, const SinkCaps &caps, const uint32_t *metadata = nullptr) {
        uint32_t avi[8], drm[8];
        const bool narrow = narrowRgb(caps, activeMode);
        buildAviInfoFrame(activeMode, avi, on, (sdrDip & dipVsEnable) != 0u, caps.isHdmi2(), caps.listedVics, narrow);
        if (on && !metadata) buildDrmInfoFrame(caps, drm);
        const unsigned left = on ? 0 : hdrActive ? exitPolls : hdrExitLeft;
        const uint32_t *packet = on ? (metadata ? metadata : drm) : left ? sdrExit : sdrDrm;
        const uint32_t planeCtl = on ? Plane::xrgb2101010 : Plane::xrgb8888;
        const uint32_t misc = on ? (sdrMisc & ~ditherMask) | (1u << 4) : sdrMisc;
        const uint32_t dip = on || left ? sdrDip | dipDrmEnable : sdrDip;
        const uint32_t surf = xr(0x7119cu);
        if (!ownScanout(surf) || !waitBlank()) return false;
        hdrDirty = true;
        xw(dipCtlB, dip & ~(dipAviEnable | dipDrmEnable));
        writeDip(dipAviDataB, avi);
        writeDip(dipDrmDataB, packet);
        xw(pipeMiscB, misc);
        xw(0x71180u, planeCtl);
        xw(0x7119cu, surf); // latch the new format on the same buffer
        xw(dipCtlB, dip);
        if (!inBlank() || !waitVblanks(1, plane.curFrameMs) ||
            xr(dipCtlB) != dip || xr(pipeMiscB) != misc || xr(0x71180u) != planeCtl ||
            xr(0x7119cu) != surf || (xr(0x711acu) & ~4095u) != (surf & ~4095u)) return false;
        for (unsigned i = 0; i < 8; ++i)
            if (xr(dipAviDataB + i * 4) != avi[i] || xr(dipDrmDataB + i * 4) != packet[i]) return false;
        hdrExitLeft = left;
        hdrActive = on;
        hdrDirty = false;
        return true;
    }

    bool setHdr(bool on, const SinkCaps &caps, const uint32_t *metadata = nullptr) {
        if (!isUp() || !activeHdmiMode || !stDip || hdrDirty || (on && !caps.hdr10())) return false;
        if (on == hdrActive) return true;
        // Re-entering HDR during the exit must keep the original SDR snapshot.
        if (on && (xr(0x71180u) != Plane::xrgb8888 || (!hdrExitLeft && !saveSdr(xr(dipCtlB))))) return false;
        if (programHdr(on, caps, metadata)) return true;
        if (hdrActive || hdrDirty) {
            hdrDirty = true; // failed recovery must trigger normal unhealthy-link handling
            (void)programHdr(false, caps);
        }
        return false;
    }

    // Checks live hardware health while running (Pipe A intact, Pipe B + DDI B + Plane 1B active on an owned surface).
    bool hwHealthy() {
        if (!isUp()) return false;
        unsigned reg, got;
        if (panel.bad(reg, got, wells.expectedPower)) return false;
        if (xr(pipeB) != 0xc0000000u) return false;
        if (xr(portB) != (portBBase | 0x30000006u)) return false;
        if (hdrDirty || xr(0x71180u) != (hdrActive ? Plane::xrgb2101010 : Plane::xrgb8888)) return false;
        // Without these the display reports "no signal" although pipe and plane go on: port PLL on and locked, DDI on and not idle.
        if ((xr(pclkB) & 0xc0000000u) != 0xc0000000u || (xr(ddiB) & 0x80000080u) != 0x80000000u) return false;
        return ownScanout(xr(0x711acu));
    }

    // No link is up here. A new reference for every start: the panel may have changed since the last one.
    bool panelReady() {
        panel = {};
        const unsigned pw = xr(power);
        if (!Wells::sane(pw)) { failedReg = power; failedGot = pw; }
        else if (!panel.bad(failedReg, failedGot)) return true;
        failedStep = 3;
        return false;
    }

    bool bringUp(const ModeTiming &m, unsigned initialSurf = kExternalSlot0,
                 bool hdmiMode = false, bool highTmds = false,
                 const SinkCaps *audioCaps = nullptr) {
        if (hasActiveStages()) return false;
        failedStep = 0u; failedReg = 0u; failedGot = 0u; cleanupFlags = 0u; mismatch = 0u;

        const C10PllEntry *pll = findC10Pll(m.pclkKhz, false);
        if (!pll || !modeValid(m, false) || (highTmds && !hdmiMode)) { failedStep = 1u; return false; }

        if (!panelReady()) return false;
        // 1. Power Wells (PW_2 + PW_B)
        if (!connected() || !wells.raise()) {
            failedStep = 1u; failedReg = power; failedGot = xr(power);
            wells.lower(false);
            return false;
        }
        stWells = true;
        if (!poll(fuse, 1u << 25, 1u << 25) || !poll(fuse, 1u << 20, 1u << 20)) {
            failedStep = 2u; failedReg = fuse; failedGot = xr(fuse); tearDown(true); return false;
        }
        // A deferred audio snapshot must survive PW_2 loss without pinning scanout.
        if (stAudioDirty) {
            disableAudio();
            if (stAudioDirty) { failedStep = 2u; tearDown(true); return false; }
        }
        const unsigned cdclkValue = xr(cdclkCtl);
        linkCdclkKhz = cdclkKhz(cdclkValue);
        if (m.pclkKhz > pixelLimitKhz(linkCdclkKhz)) {
            failedStep = 3u; failedReg = cdclkCtl; failedGot = cdclkValue; tearDown(true); return false;
        }
        if (panel.bad(failedReg, failedGot, wells.expectedPower) || idleBBadReg(failedReg, failedGot)) {
            failedStep = 3u; tearDown(true); return false;
        }
        if (unsigned ap = activePlane()) {
            failedStep = 3u; failedReg = ap; failedGot = xr(ap); tearDown(true); return false;
        }
        // Per i915 intel_cx0_phy_lane_reset: wait for SOC_PHY_READY (bit 24) after PW_2/DC5 cycle.
        (void)poll(portB, 1u << 24, 1u << 24);
        const uint32_t pb1 = xr(portB);
        if (pb1 == 0xffffffffu || !(pb1 & (1u << 24)) || !(pb1 & 0x80u) ||
            (pb1 & ((1u << 29) | (1u << 28) | 0x0eu))) {
            failedStep = 3u; failedReg = portB; failedGot = pb1; tearDown(true); return false;
        }
        portBBase = pb1 & ~0x80u;

        uint32_t b2 = xr(buf2);
        if (b2 == 0xffffffffu || (b2 & update)) {
            failedStep = 3u; failedReg = buf2; failedGot = b2; tearDown(true); return false;
        }
        const uint32_t clk0 = xr(clockB);
        if (clk0 & ~3u) {
            failedStep = 3u; failedReg = clockB; failedGot = clk0; tearDown(true); return false;
        }
        savedClockB = clk0 & 3u;
        const uint32_t fq0 = xr(freqB);
        if (fq0 != 0u) {
            failedStep = 3u; failedReg = freqB; failedGot = fq0; tearDown(true); return false;
        }

        // Only clear and restore understood inactive transcoder fields. Check before any B write.
        constexpr unsigned cfgRegs[kTransCfgCount]    = {pipeB, funcB, 0x61404u, 0x71030u, 0x71034u};
        constexpr unsigned cfgAllowed[kTransCfgCount] = {0xe00000u, 0x73000eu, 7u, 0x0db009fcu, 0xc0000000u};
        constexpr unsigned miscB = 0x71030u;

        unsigned initCfg[kTransCfgCount] = {};
        for (unsigned i = 0; i < kTransCfgCount; ++i) {
            initCfg[i] = xr(cfgRegs[i]);
            if (initCfg[i] & ~cfgAllowed[i]) {
                failedStep = 26u; failedReg = cfgRegs[i]; failedGot = initCfg[i]; tearDown(true); return false;
            }
        }
        constexpr unsigned readable[] = {0x6410c, timer, timer + 4, m2p, m2p + 4, p2m, p2m + 4, dipCtlB};
        for (unsigned r : readable) {
            if (xr(r) == ~0u) {
                failedStep = 6; failedReg = r; failedGot = ~0u; tearDown(true); return false;
            }
        }
        if (!pmIdle()) {
            failedStep = 12; failedReg = xr(pm1) >> 31 ? pm1 : 0x46440;
            failedGot = xr(failedReg); tearDown(true); return false;
        }
        const unsigned a = pmBefore0 = xr(pm0), b = pmBefore1 = xr(pm1);
        const unsigned needMhz = (pll->clockKhz + 999u) / 1000u;
        // PMDEMAND must describe a live panel (pipe, PHY, DBUF and PLL counts).
        const bool badA = a == ~0u || !(a & 192u) || !(a & 7u) || !(a & 48u);
        if (badA || !(b & 7u) || (b >> 31) || needMhz > 600u) {
            failedStep = 12u; failedReg = badA ? pm0 : pm1; failedGot = badA ? a : b; tearDown(true); return false;
        }
        if (!plane.bufferReady(m)) {
            failedStep = 33; failedReg = plane.blocked; failedGot = plane.got; tearDown(true); return false;
        }
        if ((b2 & (resetBits | laneState)) != (resetBits | laneState)) {
            xw(buf2, (b2 & ~update) | resetBits);
            if (!poll(buf2, resetBits | laneState, resetBits | laneState)) {
                failedStep = 3u; failedReg = buf2; failedGot = xr(buf2); tearDown(true); return false;
            }
        }
        // Display 14 B clock states: mux 0x8400, REF request/ack 0x30000000, PLL enable/lock 0xc0000000.
        // 2. Reference clock request on Port B (MAXPCLK, forward clock ungated, no SSC)
        constexpr uint32_t mux = (8u << 12) | (1u << 10);
        xw(clockB, mux);
        if (xr(clockB) != mux || !connected()) {
            failedStep = 4u; failedReg = clockB; failedGot = xr(clockB);
            xw(clockB, 1u << 10); (void)xr(clockB); xw(clockB, savedClockB);
            tearDown(true);
            return false;
        }
        stRef = true;
        xw(clockB, mux | refRequest);
        bool refLocked = false;
        for (unsigned i = 0; i < 20u; ++i) {
            if (xr(clockB) == (mux | refRequest | refAck)) { refLocked = true; break; }
            IODelay(1);
        }
        if (!refLocked) { failedStep = 5u; failedReg = clockB; failedGot = xr(clockB); tearDown(true); return false; }

        // 3. C10 PHY lane reset exit & MsgBus readiness (mirrors i915 intel_cx0_phy_lane_reset + setup_powerdown)
        const uint32_t psr = xr(0x60800u), psr2 = xr(0x60900u);
        savedBuf3 = xr(0x6410cu);
        savedTimers[0] = xr(timer); savedTimers[1] = xr(timer + 4u);
        if (((psr | psr2) & 0x80000000u) || !busReady() ||
            savedBuf3 == 0xffffffffu || savedTimers[0] == 0xffffffffu || savedTimers[1] == 0xffffffffu) {
            failedStep = 6u;
            failedReg = ((psr | psr2) & 0x80000000u) ? 0x60800u : (!busIdle() ? m2p : 0x6410cu);
            failedGot = xr(failedReg);
            tearDown(true);
            return false;
        }
        xw(timer, 0xa000u); xw(timer + 4u, 0xa000u);
        stLane = true;
        uint32_t v = xr(buf2);
        if (xr(timer) != 0xa000u || xr(timer + 4u) != 0xa000u ||
            (v & (resetBits | laneState | update)) != (resetBits | laneState) || !busReady()) {
            failedStep = 7u; failedReg = buf2; failedGot = v; tearDown(true); return false;
        }
        v = (v & ~0x00ff0000u) | 0x00220000u; // LANE0/1_POWERDOWN_NEW_STATE = CX0_P2_STATE_RESET (0x2)
        xw(buf2, v);
        xw(buf2, v | update);
        if (!poll(buf2, update, 0u)) {
            failedStep = 7u; failedReg = buf2; failedGot = xr(buf2); tearDown(true); return false;
        }
        // intel_cx0_setup_powerdown: POWER_STATE_READY = CX0_P2_STATE_READY (0x20), CTL3 ACTIVE = P0 / stagger = 0.
        v = xr(buf2);
        if ((v & 0xf0u) != 0x20u) xw(buf2, (v & ~0xf0u) | 0x20u);
        if (savedBuf3 & 0x0000ff0fu) xw(0x6410cu, savedBuf3 & ~0x0000ff0fu);

        v = xr(buf2);
        if ((v & (resetBits | laneState | update)) != (resetBits | laneState) ||
            (v & 0x00ff00f0u) != 0x00220020u) {
            failedStep = 8u; failedReg = buf2; failedGot = v; tearDown(true); return false;
        }
        xw(buf2, v & ~resetBits);
        bool laneReady = false;
        for (unsigned i = 0; i < 1500u; ++i) {
            if ((xr(buf2) & (resetBits | laneState | update)) == 0u) { laneReady = true; break; }
            IODelay(10);
        }
        if (!laneReady || !changeState(0x22u) || !laneMatches(xr(buf2), 0u)) {
            failedStep = 9u; failedReg = buf2; failedGot = xr(buf2); tearDown(true); return false;
        }
        uint32_t r0 = 0u, r1 = 0u;
        if (message(0u, r0) != ReadOK || message(1u, r1) != ReadOK || r0 != 0xa0000000u || r1 != 0xa0000000u) {
            failedStep = 10u; tearDown(true); return false;
        }

        // 4. PMDEMAND (2 pipes, 2 PHYs, 3 PLLs)
        if (!pmIdle() || panel.bad(failedReg, failedGot, wells.expectedPower) || !idleB() || activePlane() || !connected()) {
            failedStep = 11u; tearDown(true); return false;
        }
        unsigned x = ((a & 192u) == 64u) ? (a + 64u) : a;
        if ((a & 7u) == 1u) ++x;
        x |= 48u; // the plane has all four DBUF slices on; the field ends at 3 (intel_pmdemand_program_dbuf)
        const unsigned curDdiclk = (b >> 8) & 2047u;
        const unsigned reqDdiclk = needMhz > curDdiclk ? needMhz : curDdiclk;
        unsigned y = ((b & 7u) < 3u) ? ((b & ~7u) | 3u) : b;
        y = (y & ~(2047u << 8)) | ((reqDdiclk & 2047u) << 8);
        // i915 intel_pmdemand.c: round CDCLK up to MHz and keep any higher request.
        const unsigned cdMhz = (linkCdclkKhz + 999u) / 1000u;
        if (cdMhz > (b >> 20)) y = (y & ~(2047u << 20)) | (cdMhz << 20);
        pmReq0 = x; pmReq1 = y;
        bool pmSubmitted = false;
        if (!demand(a, b, x, y, &pmSubmitted)) {
            if (pmSubmitted) stPm = true;
            failedStep = 13u; tearDown(true); return false;
        }
        stPm = true;

        // 5. C10 PLL snapshot, program, and lock for pll->clockKhz
        if (!control(0u, 4u, false) || !control(1u, 4u, false)) {
            stPllSnap = true;
            failedStep = 14u; tearDown(true); return false;
        }
        stPllSnap = true;
        if (!c10Image(pll, false, false) || !c10Image(pll, false, true) ||
            !checkTx(true, false, false) || !checkTx(false, true, false) || mismatch ||
            !connected() || xr(power) != wells.expectedPower || xr(portB) != (portBBase | 0x80u)) {
            if (!failedReg) { failedReg = portB; failedGot = xr(portB); }
            failedStep = 15u; tearDown(true); return false;
        }
        stPllProg = true;
        if (!c10Image(pll, true, false)) { failedStep = 16u; tearDown(true); return false; }

        if (!idleB() || !connected() || xr(freqB) != 0u || xr(pclkB) != 0x30008400u ||
            panel.bad(failedReg, failedGot, wells.expectedPower)) {
            failedStep = 17u; if (!failedReg) { failedReg = pclkB; failedGot = xr(pclkB); } tearDown(true); return false;
        }
        xw(freqB, pll->clockKhz);
        if (xr(freqB) != pll->clockKhz) {
            xw(freqB, 0u);
            failedStep = 18u; failedReg = freqB; failedGot = xr(freqB); tearDown(true); return false;
        }
        stPllLock = true;
        xw(pclkB, 0xa0008400u);
        bool pllLocked = false;
        for (unsigned i = 0; i < 320u; ++i) {
            if (xr(pclkB) == 0xf0008400u) { pllLocked = true; break; }
            IODelay(10);
        }
        if (!pllLocked) { failedStep = 19u; failedReg = pclkB; failedGot = xr(pclkB); tearDown(true); return false; }

        // 6. C10 PHY P0/P2 toggle (Wa_13013502646), D2D link enable, TX preset 9, width, route
        const bool p0OK = changeState(0u);
        const uint32_t p0v = xr(buf2);
        const bool p2OK = changeState(0x22u);
        const uint32_t p2v = xr(buf2);
        if (!p0OK || !p2OK || (p0v & 0xf3fffff0u) != 0x20u || (p2v & 0xf3fffff0u) != 0x222220u ||
            !connected() || !idleB() || xr(power) != wells.expectedPower || xr(pclkB) != 0xf0008400u ||
            xr(portB) != (portBBase | 0x80u)) {
            failedStep = 20u; failedReg = buf2; failedGot = p2v; tearDown(true); return false;
        }
        xw(portB, portBBase | 0x20000080u);
        if (!poll(portB, 0xffffffffu, portBBase | 0x30000080u)) {
            xw(portB, portBBase | 0x80u);
            failedStep = 21u; failedReg = portB; failedGot = xr(portB); tearDown(true); return false;
        }
        stD2D = true;

        if (!checkTx(false, true, true) || !connected()) {
            failedStep = 22u; tearDown(true); return false;
        }
        stTx = true;
        if (!writeTx(false)) {
            failedStep = 22u; tearDown(true); return false;
        }
        if (!idleB() || !connected() || xr(portB) != (portBBase | 0x30000080u) || xr(power) != wells.expectedPower ||
            xr(pclkB) != 0xf0008400u || xr(0x45504u) != 0u) {
            failedStep = 23u; failedReg = portB; failedGot = xr(portB); tearDown(true); return false;
        }
        xw(portB, portBBase | 0x20000086u);
        if (xr(portB) != (portBBase | 0x30000086u) || !idleB() || !connected()) {
            xw(portB, portBBase | 0x20000080u);
            failedStep = 24u; failedReg = portB; failedGot = xr(portB); tearDown(true); return false;
        }
        stWidth = true;

        xw(0x46144u, 0x20000000u);
        if (xr(0x46144u) != 0x20000000u) {
            xw(0x46144u, 0u);
            failedStep = 25u; tearDown(true); return false;
        }
        stRoute = true;

        // 7. Transcoder B dynamic timings, TRANS_DDI_FUNC_CTL_B, PIPECONF_B, DDI_BUF_CTL_B
        Timing tim[kTransTimCount];
        buildTranscoderTimings(m, tim);
        savedTransCount = 0u;
        for (unsigned i = 0; i < kTransTimCount; ++i) {
            const unsigned old = xr(tim[i].offset);
            if (old == 0xffffffffu) { failedStep = 27u; tearDown(true); return false; }
            savedTrans[savedTransCount++] = {tim[i].offset, old};
        }
        for (unsigned i = 0; i < kTransCfgCount; ++i) {
            if (xr(cfgRegs[i]) != initCfg[i]) { failedStep = 28u; tearDown(true); return false; }
            if (initCfg[i]) savedTrans[savedTransCount++] = {cfgRegs[i], initCfg[i]};
        }
        stTrans = true;
        for (unsigned i = 0; i < savedTransCount; ++i) {
            const unsigned reg = savedTrans[i].offset;
            unsigned target = (i < kTransTimCount) ? tim[i].value : 0u;
            if (reg == miscB) target = savedTrans[i].value & (1u << 24); // preserve firmware bit, clear old BPC
            xw(reg, target);
            if (xr(reg) != target) {
                savedTransCount = i + 1u;
                failedStep = 29u; failedReg = reg; failedGot = xr(reg);
                tearDown(true);
                return false;
            }
        }

        bool narrow = false;
        if (!hdmiMode || !audioCaps || !audioCaps->hdr10()) hdrExitLeft = 0;
        if (hdmiMode) {
            savedDipCtl = xr(dipCtlB);
            if (savedDipCtl == 0xffffffffu) {
                failedStep = 29u; failedReg = dipCtlB; failedGot = savedDipCtl;
                tearDown(true);
                return false;
            }
            const uint32_t dipBase = savedDipCtl & ~dipEnableMask;
            const uint8_t hdmiVic = audioCaps && audioCaps->hasHdmiVsdb ? matchHdmiVic(m) : 0u;
            const uint32_t videoDip = dipBase | dipAviEnable | (hdmiVic ? dipVsEnable : 0u);
            if (hdrExitLeft && !saveSdr(videoDip)) {
                failedStep = 29u; tearDown(true); return false;
            }
            xw(dipCtlB, dipBase);
            uint32_t avi[8];
            narrow = audioCaps && narrowRgb(*audioCaps, m);
            buildAviInfoFrame(m, avi, false, hdmiVic != 0u, audioCaps && (audioCaps->hdrOptIn ? audioCaps->isHdmi2() : audioCaps->hdmiForum),
                              audioCaps ? audioCaps->listedVics : 0u, narrow);
            for (unsigned i = 0; i < 8u; ++i) xw(dipAviDataB + i * 4u, avi[i]);
            if (hdmiVic) {
                uint32_t vendor[8];
                buildVendorInfoFrame(hdmiVic, vendor);
                writeDip(dipVsDataB, vendor);
            }
            if (hdrExitLeft) writeDip(dipDrmDataB, sdrExit);
            xw(dipCtlB, videoDip | (hdrExitLeft ? dipDrmEnable : 0u));
            (void)xr(dipCtlB);
            stDip = true;
        }

        programOutputCsc(narrow);
        const uint32_t funcTarget = transDdiFuncValue(m, hdmiMode, highTmds);
        xw(funcB, funcTarget);
        stFunc = true;
        if (xr(funcB) != funcTarget || !connected()) { failedStep = 30u; tearDown(true); return false; }

        xw(pipeB, 0x80000000u);
        stPipe = true;
        if (!waitMask(pipeB, 0xc0000000u, 0xc0000000u, 60u) || !connected() || panel.bad(failedReg, failedGot, wells.expectedPower) || activePlane()) {
            failedStep = 31u; tearDown(true); return false;
        }

        xw(ddiB, 0x80000006u);
        stDdi = true;
        if (!waitMask(portB, 128u, 0u, 10u) || !connected() ||
            xr(ddiB) != 0x80000006u || xr(portB) != (portBBase | 0x30000006u)) {
            failedStep = 32u; failedReg = portB; failedGot = xr(portB); tearDown(true); return false;
        }

        // 8. Plane 1B enable on Slot 0
        if (!plane.enable(m, initialSurf)) {
            failedStep = 33u; failedReg = plane.blocked; failedGot = plane.got;
            stPlane = true; // allow plane.disable() to restore partial writes
            tearDown(true);
            return false;
        }
        stPlane = true;
        activeMode = m;
        activePclkKhz = pll->clockKhz;
        activeHdmiMode = hdmiMode;
        activeHighTmds = highTmds;

        // 9. Meteor Lake Display 14 HDMI audio enable (after PIPECONF_B + DDI_BUF_CTL_B, gated on hdmiMode && hasBasicAudio)
        if (hdmiMode && audioCaps && audioCaps->hasBasicAudio) {
            (void)enableAudio(m, *audioCaps);
        }
        return true;
    }

    // Exact reverse-order tear-down. Safe to call after partial bringUp, unplug, sleep, or mode-switch.
    bool tearDown(bool releaseBootWells = true) {
        cleanupFlags &= holdClock; // preserve holdClock if previously latched; re-verify other stages
        // 9. Display 14 HDMI audio tear-down FIRST (while PIPECONF_B is still active for 2-vblank mute drain)
        disableAudio();
        // 8. Plane 1B
        if (stPlane) {
            if (!plane.disable()) {
                cleanupFlags |= 32768u | holdClock;
                return false;
            }
            stPlane = false;
        }
        // 7. Pipe B -> TRANS_DDI_FUNC_CTL_B -> DDI_BUF_CTL_B -> saved timings
        if (stPipe) {
            xw(pipeB, 0u);
            if (!waitMask(pipeB, 0xc0000000u, 0u, 100u)) {
                cleanupFlags |= holdClock;
                return false;
            }
            stPipe = false;
        }
        if (stFunc) {
            xw(funcB, 0u);
            if (xr(funcB) != 0u) {
                cleanupFlags |= holdClock;
                return false;
            }
            stFunc = false;
        }
        if (hdrActive || hdrDirty || (stDip && hdrExitLeft)) {
            xw(dipCtlB, sdrDip & ~dipAviEnable);
            writeDip(dipDrmDataB, sdrDrm);
            xw(pipeMiscB, sdrMisc);
            if (xr(pipeMiscB) != sdrMisc) cleanupFlags |= 8192u;
            hdrActive = hdrDirty = false;
        }
        if (stDip) {
            xw(dipCtlB, savedDipCtl);
            (void)xr(dipCtlB);
            stDip = false;
        }
        if (stDdi) {
            xw(ddiB, 6u);
            if (!waitMask(portB, 128u, 128u, 10u)) { cleanupFlags |= holdClock; return false; }
            xw(ddiB, 0u);
            if (!waitMask(ddiB, 0xffffffffu, 128u, 10u)) { cleanupFlags |= holdClock; return false; }
            stDdi = false;
        }
        if (stTrans) {
            while (savedTransCount) {
                const Timing &r = savedTrans[--savedTransCount];
                xw(r.offset, r.value);
                if (xr(r.offset) != r.value) cleanupFlags |= 8192u;
            }
            stTrans = false;
        }
        // 6. Route -> Port Width -> TX preset -> D2D link
        if (stRoute) {
            xw(0x46144u, 0u);
            if (xr(0x46144u)) cleanupFlags |= 512u;
            stRoute = false;
        }
        if (stWidth) {
            xw(portB, portBBase | 0x20000080u);
            if (!poll(portB, 0xffffffffu, portBBase | 0x30000080u)) cleanupFlags |= 1024u;
            stWidth = false;
        }
        bool txRestored = !stTx;
        if (stTx) {
            txRestored = writeTx(true, true);
            if (!txRestored) cleanupFlags |= 2048u;
            stTx = false;
        }
        if (stD2D) {
            xw(portB, portBBase | 0x80u);
            if (!poll(portB, 0xffffffffu, portBBase | 0x80u)) cleanupFlags |= 256u;
            stD2D = false;
        }
        // 5. C10 PLL disable -> reopen MsgBus -> restore original C10 & TX -> clear 0xc70
        if (stPllLock) {
            if (!changeState(0x99u)) cleanupFlags |= 1u;
            xw(pclkB, 0x8400u);
            xw(freqB, 0u);
            if (!poll(pclkB, 0xffffffffu, 0x8400u) || xr(freqB)) cleanupFlags |= 2u;
            stPllLock = false;
            if (!reopen()) {
                cleanupFlags |= 4u;
            } else {
                if (!txRestored && writeTx(true, false)) {
                    txRestored = true;
                    cleanupFlags &= ~2048u;
                }
            }
        }
        if (stPllProg && !(cleanupFlags & 4u)) {
            mismatch = 0u;
            if (!control(0u, 4u, true) || !control(1u, 4u, true) || !c10Image(nullptr, true, true))
                cleanupFlags |= 8u;
            if (!control(0u, 4u, true) || !control(1u, 4u, true) || !c10Image(nullptr, false, true) || mismatch != 0u)
                cleanupFlags |= 16u;
            if (!(cleanupFlags & (8u | 16u))) stPllProg = false;
        }
        if (stPllSnap && !(cleanupFlags & 4u)) {
            if (!txRestored && !checkTx(false, true, false)) cleanupFlags |= 4096u;
            for (unsigned lane = 0; lane < 2u; ++lane) {
                uint8_t v = 0u;
                if (!control(lane, 0u, true) || !transfer(lane, 0xc70u, Read, v, true) || v)
                    cleanupFlags |= (32u << lane);
            }
            if (!(cleanupFlags & (4096u | 32u | 64u))) stPllSnap = false;
        }
        // 4. PMDEMAND restore
        if (stPm) {
            if (!idleB() || (xr(pclkB) & 0x80000000u)) {
                cleanupFlags |= 16384u;
            } else if (pmIdle()) {
                const unsigned cur0 = xr(pm0), cur1 = xr(pm1);
                // Release HDMI resources without lowering a shared CDCLK request.
                const unsigned restore1 = (cur1 >> 20) > (pmBefore1 >> 20)
                    ? (pmBefore1 & ~(2047u << 20)) | (cur1 & (2047u << 20)) : pmBefore1;
                if (cur0 == pmBefore0 && cur1 == restore1) {
                    stPm = false;
                } else if (demand(cur0, cur1, pmBefore0, restore1) &&
                           xr(pm0) == pmBefore0 && xr(pm1) == restore1) {
                    stPm = false;
                } else {
                    cleanupFlags |= 16384u;
                }
            } else {
                cleanupFlags |= 16384u;
            }
        }
        // 3. C10 PHY lane reset & timers restore
        if (stLane) {
            uint32_t v = xr(buf2);
            if (v != 0xffffffffu) xw(buf2, (v & ~update) | resetBits);
            if (!poll(buf2, resetBits | laneState, resetBits | laneState)) cleanupFlags |= 65536u;
            else stLane = false;
            if (savedBuf3 & 0x0000ff0fu) xw(0x6410cu, savedBuf3);
            xw(timer, savedTimers[0]);
            xw(timer + 4u, savedTimers[1]);
        }
        // 2. Reference clock release & boot SSC restore
        if (stRef) {
            constexpr uint32_t mux = (8u << 12) | (1u << 10);
            xw(clockB, mux);
            (void)poll(clockB, 0xffffffffu, mux);
            xw(clockB, 1u << 10);
            (void)xr(clockB);
            xw(clockB, savedClockB);
            if (xr(clockB) != savedClockB) cleanupFlags |= 131072u;
            else stRef = false;
        }
        // 1. Release acquired wells.
        if (stWells && !isClockHeld()) {
            if (!wells.lower(releaseBootWells)) cleanupFlags |= 262144u;
            else stWells = false;
        }
        activePclkKhz = 0u;
        activeHdmiMode = false;
        activeHighTmds = false;
        return cleanupFlags == 0u && !hasActiveStages();
    }
};

} // namespace HdmiB

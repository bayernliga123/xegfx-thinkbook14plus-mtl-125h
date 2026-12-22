#pragma once
#include "PipeB.hpp"
#include "PowerB.hpp"
#include "Plane.hpp"
#include "C10Read.hpp"

// Symmetric Pipe B + C10 PHY + DDI B + Plane 1B hardware bring-up and tear-down engine.
// Supports any C10-verified HDMI mode <= 300 MHz without touching CDCLK (307.2 MHz) or Pipe A eDP (90 Hz).
namespace HdmiB {

struct LinkEngine {
    static constexpr unsigned kC10Count = 28u;
    static constexpr unsigned kTxCount  = 18u;
    static constexpr unsigned kTransCfgCount = 5u;
    static constexpr unsigned kTransTimCount = 7u;

    Wells wells;
    Plane plane;
    ModeTiming activeMode = {};
    uint32_t activePclkKhz = 0u;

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
    bool stFunc     = false;
    bool stPipe     = false;
    bool stDdi      = false;
    bool stPlane    = false;

    // Saved register snapshots
    uint32_t savedTimers[2] = {0x100u, 0x100u};
    uint32_t pmBefore0 = 0u, pmBefore1 = 0u, pmReq0 = 0u, pmReq1 = 0u;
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
        LaneResult st = message(lane, raw, addr, op, op == Read ? 0u : v, restoring, tx);
        if (st != ReadOK) {
            if (!failedReg) { failedReg = (lane << 16) | addr; failedGot = raw; }
            if (!restoring || st != ReadFailed || !busIdle() ||
                message(lane, raw, addr, op, op == Read ? 0u : v, true, tx) != ReadOK)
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
        if ((v & (resetBits | laneState | update)) || !busIdle()) return false;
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
        if (!poll(pclkB, 0xffffffffu, 0x30008400u) || !busIdle()) return false;
        v = xr(buf2);
        if ((v & 0xf30000ffu) != 0xf0000020u) return false;
        xw(buf2, (v & ~0xff0000u) | 0x220000u);
        v = xr(buf2);
        if ((v & 0xf3ff00ffu) != 0xf0220020u) return false;
        xw(buf2, v | update);
        if (!poll(buf2, update, 0u) || !inReset(xr(buf2))) return false;
        v = xr(buf2);
        if (!inReset(v)) return false;
        xw(buf2, v & ~resetBits);
        uint32_t polls = 0u;
        for (unsigned i = 0; i < 1500u; ++i) {
            if (laneMatches(xr(buf2), 0u)) return applyP2(0u, polls);
            IODelay(10);
        }
        return false;
    }

    bool isUp() const { return stPlane && !(cleanupFlags & holdClock); }
    bool isClockHeld() const { return (cleanupFlags & holdClock) != 0u; }
    bool hasActiveStages() const {
        return stWells || stRef || stLane || stPm || stPllSnap || stPllProg || stPllLock ||
               stD2D || stTx || stWidth || stRoute || stTrans || stFunc || stPipe || stDdi ||
               stPlane || isClockHeld() || cleanupFlags != 0u;
    }

    // Checks live hardware health while running (Pipe A intact, Pipe B + DDI B + Plane 1B active on Slot 0 or 1).
    bool hwHealthy() const {
        if (!isUp()) return false;
        if (!panelOK()) return false;
        if (xr(pipeB) != 0xc0000000u) return false;
        if (xr(portB) != 0x31f09006u) return false;
        if (xr(0x71180u) != 0x84000008u) return false;
        const unsigned live = xr(0x711acu) & ~0xfffu;
        return live == kExternalSlot0 || live == kExternalSlot1;
    }

    bool bringUp(const ModeTiming &m, unsigned initialSurf = kExternalSlot0) {
        if (hasActiveStages()) return false;
        failedStep = 0u; failedReg = 0u; failedGot = 0u; cleanupFlags = 0u; mismatch = 0u;

        const C10PllEntry *pll = findC10Pll(m.pclkKhz, false);
        if (!pll || !modeValid(m, false)) { failedStep = 1u; return false; }

        // 1. Power Wells (PW_2 + PW_B)
        if (!connected() || !wells.raise()) {
            failedStep = 1u;
            wells.lower(false);
            return false;
        }
        stWells = true;
        if (!poll(fuse, 1u << 25, 1u << 25) || !poll(fuse, 1u << 20, 1u << 20)) {
            failedStep = 2u; tearDown(true); return false;
        }
        if (!panelOK() || !idleB() || activePlane() || xr(portB) != 0x01f09080u ||
            !inReset(xr(buf2)) || xr(clockB) != 2u || xr(freqB) != 0u) {
            failedStep = 3u; tearDown(true); return false;
        }

        // 2. Reference clock request on Port B (MAXPCLK, forward clock ungated, no SSC)
        constexpr uint32_t mux = (8u << 12) | (1u << 10);
        xw(clockB, mux);
        if (xr(clockB) != mux || !connected()) {
            failedStep = 4u;
            xw(clockB, 1u << 10); (void)xr(clockB); xw(clockB, 2u);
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
        if (!refLocked) { failedStep = 5u; tearDown(true); return false; }

        // 3. C10 PHY lane reset exit & MsgBus readiness
        const uint32_t psr = xr(0x60800u), psr2 = xr(0x60900u);
        savedTimers[0] = xr(timer); savedTimers[1] = xr(timer + 4u);
        if (((psr | psr2) & 0x80000000u) || xr(0x6410cu) != 0u || !busIdle() ||
            (savedTimers[0] != 0x100u && savedTimers[0] != 0u) ||
            (savedTimers[1] != 0x100u && savedTimers[1] != 0u)) {
            failedStep = 6u; tearDown(true); return false;
        }
        xw(timer, 0xa000u); xw(timer + 4u, 0xa000u);
        stLane = true;
        uint32_t polls = 0u;
        if (xr(timer) != 0xa000u || xr(timer + 4u) != 0xa000u || !applyP2(resetBits | laneState, polls)) {
            failedStep = 7u; tearDown(true); return false;
        }
        uint32_t v = xr(buf2);
        if (!inReset(v)) { failedStep = 8u; tearDown(true); return false; }
        xw(buf2, v & ~resetBits);
        bool laneReady = false;
        for (unsigned i = 0; i < 1500u; ++i) {
            if (laneMatches(xr(buf2), 0u)) { laneReady = true; break; }
            IODelay(10);
        }
        if (!laneReady || !applyP2(0u, polls) || !laneMatches(xr(buf2), 0u)) {
            failedStep = 9u; tearDown(true); return false;
        }
        uint32_t r0 = 0u, r1 = 0u;
        if (message(0u, r0) != ReadOK || message(1u, r1) != ReadOK || r0 != 0xa0000000u || r1 != 0xa0000000u) {
            failedStep = 10u; tearDown(true); return false;
        }

        // 4. PMDEMAND (2 pipes, 2 PHYs, 3 PLLs; CDCLK stays 308 MHz untouched)
        if (!pmIdle() || !panelOK() || !idleB() || activePlane() || !connected()) {
            failedStep = 11u; tearDown(true); return false;
        }
        const unsigned a = pmBefore0 = xr(pm0), b = pmBefore1 = xr(pm1);
        const unsigned needMhz = (pll->clockKhz + 999u) / 1000u;
        if (a == 0xffffffffu || (b >> 31) || ((b >> 8) & 2047u) < needMhz || (b >> 20) != 308u ||
            !(a & 192u) || !(a & 7u) || !(b & 7u) || !(a & 48u)) {
            failedStep = 12u; tearDown(true); return false;
        }
        unsigned x = ((a & 192u) == 64u) ? (a + 64u) : a;
        if ((a & 7u) == 1u) ++x;
        unsigned y = ((b & 7u) < 3u) ? ((b & ~7u) | 3u) : b;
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
            !connected() || xr(power) != expectedPower || xr(portB) != 0x01f09080u) {
            failedStep = 15u; tearDown(true); return false;
        }
        stPllProg = true;
        if (!c10Image(pll, true, false)) { failedStep = 16u; tearDown(true); return false; }

        if (!idleB() || !connected() || xr(freqB) != 0u || xr(pclkB) != 0x30008400u ||
            xr(0x46000u) != 0x380264u || xr(0x640e0u) != 0xf0008400u || xr(0x45504u) != 0u) {
            failedStep = 17u; tearDown(true); return false;
        }
        xw(freqB, pll->clockKhz);
        if (xr(freqB) != pll->clockKhz) {
            xw(freqB, 0u);
            failedStep = 18u; tearDown(true); return false;
        }
        stPllLock = true;
        xw(pclkB, 0xa0008400u);
        bool pllLocked = false;
        for (unsigned i = 0; i < 320u; ++i) {
            if (xr(pclkB) == 0xf0008400u) { pllLocked = true; break; }
            IODelay(10);
        }
        if (!pllLocked) { failedStep = 19u; tearDown(true); return false; }

        // 6. C10 PHY P0/P2 toggle (Wa_13013502646), D2D link enable, TX preset 9, width, route
        const bool p0OK = changeState(0u);
        const uint32_t p0v = xr(buf2);
        const bool p2OK = changeState(0x22u);
        const uint32_t p2v = xr(buf2);
        if (!p0OK || !p2OK || (p0v & 0xf3ffffffu) != 0x20u || (p2v & 0xf3ffffffu) != 0x222220u ||
            !connected() || !idleB() || xr(power) != expectedPower || xr(pclkB) != 0xf0008400u ||
            xr(portB) != 0x01f09080u) {
            failedStep = 20u; tearDown(true); return false;
        }
        xw(portB, 0x21f09080u);
        if (!poll(portB, 0xffffffffu, 0x31f09080u)) {
            xw(portB, 0x01f09080u);
            failedStep = 21u; tearDown(true); return false;
        }
        stD2D = true;

        if (!checkTx(false, true, true) || !connected()) {
            failedStep = 22u; tearDown(true); return false;
        }
        stTx = true;
        if (!writeTx(false)) {
            failedStep = 22u; tearDown(true); return false;
        }
        if (!idleB() || !connected() || xr(portB) != 0x31f09080u || xr(power) != expectedPower ||
            xr(pclkB) != 0xf0008400u || xr(0x45504u) != 0u) {
            failedStep = 23u; tearDown(true); return false;
        }
        xw(portB, 0x21f09086u);
        if (xr(portB) != 0x31f09086u || !idleB() || !connected()) {
            xw(portB, 0x21f09080u);
            failedStep = 24u; tearDown(true); return false;
        }
        stWidth = true;

        xw(0x46144u, 0x20000000u);
        if (xr(0x46144u) != 0x20000000u) {
            xw(0x46144u, 0u);
            failedStep = 25u; tearDown(true); return false;
        }
        stRoute = true;

        // 7. Transcoder B dynamic timings, TRANS_DDI_FUNC_CTL_B, PIPECONF_B, DDI_BUF_CTL_B
        constexpr unsigned cfgRegs[kTransCfgCount]    = {pipeB, funcB, 0x61404u, 0x71030u, 0x71034u};
        constexpr unsigned cfgAllowed[kTransCfgCount] = {0xe00000u, 0x73000eu, 7u, 0x0cb009fcu, 0xc0000000u};
        constexpr unsigned miscB = 0x71030u, bootMisc = 0x01000080u;

        unsigned initCfg[kTransCfgCount] = {};
        for (unsigned i = 0; i < kTransCfgCount; ++i) {
            initCfg[i] = xr(cfgRegs[i]);
            if (cfgRegs[i] == miscB && initCfg[i] == bootMisc) continue;
            if (initCfg[i] & ~cfgAllowed[i]) { failedStep = 26u; failedReg = cfgRegs[i]; failedGot = initCfg[i]; tearDown(true); return false; }
        }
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
            if (reg == miscB && savedTrans[i].value == bootMisc) target = bootMisc & ~0xe0u;
            xw(reg, target);
            if (xr(reg) != target) {
                savedTransCount = i + 1u;
                failedStep = 29u; failedReg = reg; failedGot = xr(reg);
                tearDown(true);
                return false;
            }
        }

        const uint32_t funcTarget = transDdiFuncValue(m);
        xw(funcB, funcTarget);
        stFunc = true;
        if (xr(funcB) != funcTarget || !connected()) { failedStep = 30u; tearDown(true); return false; }

        xw(pipeB, 0x80000000u);
        stPipe = true;
        if (!waitMask(pipeB, 0xc0000000u, 0xc0000000u, 60u) || !connected() || !panelOK() || activePlane()) {
            failedStep = 31u; tearDown(true); return false;
        }

        xw(ddiB, 0x80000006u);
        stDdi = true;
        if (!waitMask(portB, 128u, 0u, 10u) || !connected() ||
            xr(ddiB) != 0x80000006u || xr(portB) != 0x31f09006u) {
            failedStep = 32u; tearDown(true); return false;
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
        return true;
    }

    // Exact reverse-order tear-down. Safe to call after partial bringUp, unplug, sleep, or mode-switch.
    bool tearDown(bool releaseBootWells = true) {
        cleanupFlags &= holdClock; // preserve holdClock if previously latched; re-verify other stages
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
            xw(portB, 0x21f09080u);
            if (!poll(portB, 0xffffffffu, 0x31f09080u)) cleanupFlags |= 1024u;
            stWidth = false;
        }
        bool txRestored = !stTx;
        if (stTx) {
            txRestored = writeTx(true, true);
            if (!txRestored) cleanupFlags |= 2048u;
            stTx = false;
        }
        if (stD2D) {
            xw(portB, 0x01f09080u);
            if (!poll(portB, 0xffffffffu, 0x01f09080u)) cleanupFlags |= 256u;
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
                if (cur0 == pmBefore0 && cur1 == pmBefore1) {
                    stPm = false;
                } else if (demand(cur0, cur1, pmBefore0, pmBefore1) &&
                           xr(pm0) == pmBefore0 && xr(pm1) == pmBefore1) {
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
            xw(clockB, 2u);
            if (xr(clockB) != 2u) cleanupFlags |= 131072u;
            else stRef = false;
        }
        // 1. Power Wells lower -> 0x0c03 (PC10=99%)
        if (stWells && !isClockHeld()) {
            if (!wells.lower(releaseBootWells)) cleanupFlags |= 262144u;
            else stWells = false;
            expectedPower = xr(power);
        }
        activePclkKhz = 0u;
        return cleanupFlags == 0u && !hasActiveStages();
    }
};

} // namespace HdmiB

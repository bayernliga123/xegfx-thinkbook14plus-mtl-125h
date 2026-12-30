#pragma once
#include "LinkEngine.hpp"
#include "SinkWatch.hpp"

// Double-buffered GGTT scanout surface + persistent HDMI hotplug / sleep-wake / mode-switch manager.
namespace HdmiB {

struct DoubleSurface {
    struct Slot {
        IOBufferMemoryDescriptor *mem = nullptr;
        IOMemoryMap *map = nullptr;
        bool ownsMem = false;
        bool ownsMap = false;
        bool borrowedBase = false; // true when retaining fb->baseMemory() (skip complete() on release)
        uint64_t *saved = nullptr;
        uint64_t *pte = nullptr;
        volatile uint64_t *table = nullptr;
        unsigned pages = 0u;
        unsigned written = 0u;
    };

    Slot slots[2] = {};
    uint32_t frameBytes = 0u;
    bool pinned = false; // true if hardware or unverified PTEs keep slots quarantined

    static void flushTlb() {
        xw(0x101008u, 1u);
        (void)xr(0x101008u);
        xw(0xcee8u, 1u);
    }

    bool prepareSlot(unsigned idx, unsigned ggttBase, uint32_t bytes, XeGfxHDMIFramebuffer *fb) {
        Slot &s = slots[idx];
        const unsigned pages = bytes / 4096u;
        if (!pages || pages > (kExternalSlotBytes / 4096u)) return false;

        if (idx == 0u && fb && fb->baseMemory() && fb->baseMap() && bytes <= fb->baseBytes()) {
            // Retain both base descriptor and map so quarantined surfaces remain alive even if fb frees!
            s.mem = fb->baseMemory();
            s.map = fb->baseMap();
            s.mem->retain();
            s.map->retain();
            s.ownsMem = true;
            s.ownsMap = true;
            s.borrowedBase = true;
        } else {
            s.mem = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(
                kernel_task, kIODirectionInOut, bytes, 0x7ffffff000ull);
            if (!s.mem || s.mem->prepare() != kIOReturnSuccess) {
                OSSafeReleaseNULL(s.mem);
                return false;
            }
            s.ownsMem = true;
            s.borrowedBase = false;
            // Map WB (kIOMapDefaultCache) matching XNU physmap (zero PAT WC/WB alias) and drain via CLWB+SFENCE.
            s.map = s.mem->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapDefaultCache);
            if (s.map) s.ownsMap = true;
            if (!s.map || s.map->getLength() < bytes || !s.map->getVirtualAddress()) return false;
        }

        bzero((void *)s.map->getVirtualAddress(), bytes);
        XifbCache::flushRange((void *)s.map->getVirtualAddress(), bytes);

        s.pages = pages;
        s.saved = (uint64_t *)IOMalloc(pages * sizeof(uint64_t));
        s.pte   = (uint64_t *)IOMalloc(pages * sizeof(uint64_t));
        if (!s.saved || !s.pte) return false;
        s.table = (volatile uint64_t *)(gRegs + 0x800000u / 4u) + (ggttBase >> 12);

        unsigned p = 0u;
        while (p < pages) {
            IOByteCount segLen = 0;
            uint64_t pa = s.mem->getPhysicalSegment((IOByteCount)p * 4096u, &segLen, kIOMemoryMapperNone);
            if (!pa || segLen < 4096u || (pa & ~0x7ffffff000ull)) return false;
            unsigned segPages = (unsigned)(segLen >> 12);
            if (segPages > pages - p) segPages = pages - p;
            for (unsigned k = 0; k < segPages; ++k, ++p) {
                const uint64_t pagePa = pa + ((uint64_t)k << 12);
                if (pagePa & ~0x7ffffff000ull) return false;
                s.pte[p] = pagePa | 1ull | (1ull << 53); // Present + PAT index 2 (uncached scanout)
                s.saved[p] = s.table[p];
                if (s.saved[p] == ~0ull) return false;
            }
        }
        return true;
    }

    static constexpr unsigned kPanelRegs[3] = {0x7019cu, 0x701acu, 0x70084u};

    bool prepareAndBind(const ModeTiming &m, XeGfxHDMIFramebuffer *fb) {
        if (pinned) return false;
        const uint32_t bytes = modeFrameBytes(m.hActive, m.vActive);
        if (!bytes || (fb && bytes > fb->baseBytes())) return false;
        frameBytes = bytes;
        if (!prepareSlot(0u, kExternalSlot0, bytes, fb) ||
            !prepareSlot(1u, kExternalSlot1, bytes, fb)) {
            (void)release(false);
            return false;
        }
        constexpr unsigned guardLo = kExternalSlot0 - 0x1800000u;
        constexpr unsigned guardHi = kExternalSlot0 + kExternalTotalBytes;
        for (unsigned reg : kPanelRegs) {
            const unsigned v = xr(reg) & 0xfffff000u;
            if (v >= guardLo && v < guardHi) {
                (void)release(false);
                return false;
            }
        }
        for (unsigned idx = 0; idx < 2u; ++idx) {
            Slot &s = slots[idx];
            for (unsigned i = 0; i < s.pages; ++i) {
                if (s.table[i] != s.saved[i]) { (void)release(false); return false; }
                s.table[i] = s.pte[i];
                s.written = i + 1u;
            }
        }
        flushTlb();
        for (unsigned idx = 0; idx < 2u; ++idx) {
            Slot &s = slots[idx];
            for (unsigned i = 0; i < s.pages; ++i)
                if (s.table[i] != s.pte[i]) { (void)release(false); return false; }
        }
        return true;
    }

    // Restores GGTT PTEs and frees backing memory ONLY when !keepPinned AND restore verification passes.
    // On keepPinned or restore failure, preserves ALL retained backing memory & metadata (pinned = true).
    bool release(bool keepPinned) {
        if (keepPinned) {
            pinned = true;
            return false;
        }
        (void)gDirect.dropAll();   // the output is off; a surface that cannot be let go keeps only its own range
        bool needFlush = false;
        for (unsigned idx = 0; idx < 2u; ++idx) {
            Slot &s = slots[idx];
            if (s.written && s.table && s.pte && s.saved) {
                for (unsigned i = 0; i < s.written; ++i)
                    if (s.table[i] == s.pte[i]) s.table[i] = s.saved[i];
                needFlush = true;
            }
        }
        bool restoreOk = true;
        if (needFlush) {
            flushTlb();
            for (unsigned idx = 0; idx < 2u; ++idx) {
                Slot &s = slots[idx];
                if (s.written && s.table && s.saved) {
                    for (unsigned i = 0; i < s.written; ++i) {
                        if (s.table[i] != s.saved[i]) {
                            restoreOk = false;
                            break;
                        }
                    }
                }
            }
        }
        if (!restoreOk) {
            pinned = true;
            return false;
        }
        for (unsigned idx = 0; idx < 2u; ++idx) {
            Slot &s = slots[idx];
            s.written = 0u;
            if (s.saved) { IOFree(s.saved, s.pages * sizeof(uint64_t)); s.saved = nullptr; }
            if (s.pte)   { IOFree(s.pte,   s.pages * sizeof(uint64_t)); s.pte = nullptr; }
            if (s.ownsMap) { OSSafeReleaseNULL(s.map); } else s.map = nullptr;
            if (s.ownsMem) {
                if (s.mem && !s.borrowedBase) s.mem->complete();
                OSSafeReleaseNULL(s.mem);
            } else s.mem = nullptr;
            s.ownsMap = false; s.ownsMem = false; s.borrowedBase = false;
            s.pages = 0u; s.table = nullptr;
        }
        frameBytes = 0u;
        pinned = false;
        return true;
    }
};

struct HdmiManager {
    IOService *panel = nullptr;
    IOService *gpu = nullptr;
    XeGfxHDMIFramebuffer *fb = nullptr;
    IOLock *hwLock = nullptr;
    IOLock *wakeLock = nullptr;
    int wakeEvent = 0;
    bool wakePending = false;
    IOLock *gmbusLock = nullptr;
    IOLock *hdcpLock = nullptr;
    IOService *resident = nullptr;
    bool noHdcp = false;
    uint64_t hdcpGen = 0;
    HdmiHdcp::Machine hdcp;

    static uint64_t nowMs(void *) {
        uint64_t ns = 0;
        absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
        return ns / 1000000u;
    }

    static int gscCall(void *ctx, XgHdcpGscReq *req) {
        auto *mgr = static_cast<HdmiManager *>(ctx);
        if (!mgr->resident) {
            OSDictionary *match = IOService::serviceMatching("XeGfxResident");
            if (!match) return -1;
            OSIterator *it = IOService::getMatchingServices(match);
            match->release();
            if (!it) return -1;
            mgr->resident = OSDynamicCast(IOService, it->getNextObject());
            if (mgr->resident) mgr->resident->retain();
            it->release();
            if (!mgr->resident) return -1;
        }
        IOReturn rc = mgr->resident->callPlatformFunction("XeGfxHdcpGsc", false, req, nullptr, nullptr, nullptr);
        if (rc == kIOReturnOffline || rc == kIOReturnNotAttached || rc == kIOReturnUnsupported) {
            OSSafeReleaseNULL(mgr->resident);
            return -1;
        }
        return rc == kIOReturnSuccess ? req->status : -1;
    }

    void publishHdcp() {
        fb->setProperty("XIFBHDCPState", (unsigned long long)hdcp.state, 32);
        fb->setProperty("XIFBHDCPType", (unsigned long long)hdcp.type, 32);
        fb->setProperty("XIFBHDCPFwStatus", (unsigned long long)hdcp.fwStatus, 32);
        if (hdcp.failInfo[0]) fb->setProperty("XIFBHDCPFail", hdcp.failInfo, sizeof(hdcp.failInfo));
    }

    // Strict lock order: hwLock -> hdcpLock -> gmbusLock.
    void stopHdcpLocked() {
        const uint64_t nextGen = __atomic_add_fetch(&hdcpGen, 1u, __ATOMIC_RELEASE);
        IOLockLock(hdcpLock);
        hdcp.startGen = nextGen;
        if (!noHdcp && hdcp.state != HdmiHdcp::Disabled) {
            (void)hdcp.stop();
        }
        hdcp.state = HdmiHdcp::Disabled;
        hdcp.type = 0;
        hdcp.fwStatus = 0;
        hdcp.failCount = 0;
        hdcp.due = 0;
        if (!noHdcp) publishHdcp();
        IOLockUnlock(hdcpLock);
    }

    void abortHdcpDeadBusLocked() {
        const uint64_t nextGen = __atomic_add_fetch(&hdcpGen, 1u, __ATOMIC_RELEASE);
        IOLockLock(hdcpLock);
        hdcp.session = false;
        hdcp.signalling = false;
        hdcp.encryption = false;
        hdcp.chicken = false;
        hdcp.startGen = nextGen;
        hdcp.state = HdmiHdcp::Disabled;
        hdcp.type = 0;
        hdcp.fwStatus = 0;
        hdcp.failCount = 0;
        hdcp.due = 0;
        if (!noHdcp) publishHdcp();
        IOLockUnlock(hdcpLock);
    }

    uint64_t serviceHdcp() {
        uintptr_t limit = 7;
        fb->getAttribute(kIOFBLimitHDCPAttribute, &limit);
        const auto prev = hdcp.state;
        const auto fw = hdcp.fwStatus;
        const auto type = hdcp.type;
        const auto failures = hdcp.failInfo[0];
        hdcp.step(false, (unsigned)limit);
        if (prev != hdcp.state || fw != hdcp.fwStatus || type != hdcp.type || failures != hdcp.failInfo[0])
            publishHdcp();
        return hdcp.state == HdmiHdcp::Disabled || hdcp.state == HdmiHdcp::Unsupported ?
               ~uint64_t(0) : hdcp.due;
    }

    volatile bool stopping = false;
    volatile bool threadRunning = false;
    bool monitorGo = false;  // under wakeLock: startManager is complete, the monitor may touch the hardware
    volatile bool panelHold = false;   // PanelLink.inc restarts the panel's link: start nothing
    bool quarantined = false;
    bool d3DeferredCleanup = false;
    bool monitorSleeping = false;
    uint64_t publishSeq = 0u;

    static inline bool mmioBusDead() {
        return !gRegs || (xr(0x71008u) == 0xffffffffu && xr(0x71180u) == 0xffffffffu);
    }

    HotplugStateMachine sm;
    LinkEngine engine;
    DoubleSurface surface;

    uint8_t lastEdid[kMaxEdidBytes] = {};
    unsigned lastEdidLen = 0u;
    uint8_t edidTries = 0u;                         // reads left after a pulse of the plug pin
    ModeTiming parsedModes[kMaxModes] = {};
    unsigned parsedModeCount = 0u;
    SinkCaps sinkCaps = {};
    bool scdcActive = false;

    bool setScdcLocked(bool enable) {
        if (!gmbusLock) return false;
        IOLockLock(gmbusLock);
        const bool ok = setSinkScrambling(enable);
        IOLockUnlock(gmbusLock);
        scdcActive = enable || !ok;
        return ok;
    }

    // HDMI 2.0, 6.1.3.1: after the scrambled signal starts, ask for up to 200 ms whether the display descrambles it. Some displays
    // do not come up without it (i915 b7d51d65e4f1, intel_hdmi_poll_for_scrambling_enable). Returns the value for the event log.
    uint32_t waitScramblingLocked() {
        if (!engine.activeHighTmds) return 0u;
        const uint64_t start = nowMs(nullptr);
        for (;;) {
            uint8_t s = 0u;
            IOLockLock(gmbusLock);
            const bool ok = scdcRead(0x21u, s);
            IOLockUnlock(gmbusLock);
            const uint64_t ms = nowMs(nullptr) - start;
            if (ok && (s & 1u)) return (uint32_t)ms + 1u;
            if (ms >= 200u || !connected()) return 0xffffu;
            IOSleep(1);
        }
    }

    struct PendingPublish {
        bool valid = false;
        bool offline = false;
        bool fireConnect = false;
        uint64_t seq = 0u;
        uint8_t edid[kMaxEdidBytes] = {};
        unsigned edidLen = 0u;
        ModeTiming modes[kMaxModes] = {};
        unsigned modeCount = 0u;
        unsigned activeIdx = 0u;
    };

    static constexpr uint32_t shotplug = 0xc4030u;   // SHOTPLUG_CTL_DDI: port B enable bit 7, pulse seen bits 5:4 (i915_reg.h)
    static constexpr uint32_t sdeimr = 0xc4004u;
    SinkWatch sinkWatch;
    // PLL, port clock, PHY lanes, port, DDI, transcoder, clock select, pipe, plane, power wells, DC state, pipe status (bit 31 underrun)
    static constexpr uint32_t kSource[12] = {pclkB, freqB, buf2, portB, ddiB, funcB, 0x46144u, pipeB, 0x71180u, power, 0x45504u, 0x71058u};
    uint32_t sourceRef[12] = {};
    static uint32_t sourceReg(unsigned i) {   // bit 9: HDCP; PIPE_STATUS: only the four underrun bits
        return xr(kSource[i]) & (kSource[i] == funcB ? ~(1u << 9) : kSource[i] == 0x71058u ? 0x9c000000u : ~0u);
    }
    void keepSourceLocked() { for (unsigned i = 0; i < 12u; ++i) sourceRef[i] = sourceReg(i); }
    void noteSourceLocked(bool always) {
        uint32_t mask = 0u, reg = 0u, got = 0u;
        for (unsigned i = 0; i < 12u; ++i) {
            const uint32_t v = sourceReg(i);
            if (v == sourceRef[i]) continue;
            if (!mask) { reg = kSource[i]; got = v; }
            mask |= 1u << i;
        }
        if (mask || always) (void)note(HdmiEvent::Source, mask, reg, got);
    }
    int lastHpd = -1;
    uint32_t lastPin = 0u;

    // hwLock held, except in commitPublishUnlocked(), where the state is only for the reader of the log.
    bool note(HdmiEvent ev, uint32_t a = 0u, uint32_t b = 0u, uint32_t c = 0u) {
        return fb && fb->noteEvent(ev, (uint8_t)sm.state, a, b, c);
    }

    static const char *refusal(unsigned reg, unsigned code) {
        switch (reg) {
        case power: return "panel wells missing, unstable or changed";
        case fuse: return "well distribution not ready";
        case 0x45504: return "DC states allowed";
        case 0x60800: case 0x60900: return "panel PSR enabled";
        case 0x70008: return "pipe A inactive or changed";
        case 0x60400: case 0x64000: case 0x46140: return "expected live DP SST on A, unchanged lanes and route";
        case 0x640e0: return "panel PLL or reference unlocked or changed";
        case cdclkCtl: case 0x46070: return "invalid, insufficient or changed CDCLK";
        case pm0: case pm1: case 0x46440: return "invalid or busy PMDEMAND";
        case clockB: case freqB: case 0x46144: return "B clock or route not idle";
        case portB: case buf2: return "PHY B not ready or busy";
        case 0x4438c: return "joined or unreadable MBUS needs panel reallocation";
        case 0x72008: case 0x73008: return "other pipe may share DBUF";
        case 0x7027c: return "panel DDB outside bank 0";
        case 0x45008: case 0x44fe8: case 0x44300: case 0x44304: return "DBUF slice unavailable or unstable";
        case 0x45780: case 0x4578c: return "watermark cannot cover memory latency";
        case 0x7119c: case 0x711ac: return "B surface still in use";
        case 0x71180: return "plane B already enabled";
        case ddiB: return "DDI B not idle";
        case pipeB: case funcB: case 0x61404: case 0x71030: case 0x71034: return "active or unsupported B configuration";
        default: return code == 2 ? "no usable mode within clock and memory limits" :
                        code == 3 ? "GGTT allocation or panel overlap" :
                        code == 1 ? "EDID read failed" : "link unavailable or register check failed";
        }
    }

    void noteFailLocked(unsigned code, uint32_t reg = 0u, uint32_t got = 0u) {
        const unsigned step = code == 4u ? engine.failedStep : 0u;
        if (step) { reg = engine.failedReg; got = engine.failedGot; }
        if (note(HdmiEvent::LinkFail, step << 8 | code, reg, got))
            IOLog("XeGfxIntelFB: HDMI refused: %s (code %u step %u reg %#x = %#x)\n",
                  refusal(reg, code), code, step, reg, got);
    }

    void noteDownLocked(DownReason why, uint32_t reg = 0u, uint32_t got = 0u) {
        (void)note(HdmiEvent::LinkDown, (uint32_t)why | (quarantined ? 0x100u : 0u) | (d3DeferredCleanup ? 0x200u : 0u), reg, got);
        IOLog("XeGfxIntelFB: HDMI link down: reason %u (1 unplugged 2 unhealthy 3 stalled 4 power 5 stop) reg %#x = %#x\n",
              (unsigned)why, reg, got);
    }

    // Awake and hwLock held. The pulse bits show a plug that was shorter than the time between two polls.
    void noteHpdLocked(bool high) {
        uint32_t pin = xr(shotplug);
        const uint32_t level = xr(hpd);
        if ((int)high != lastHpd) {
            (void)note(high ? HdmiEvent::HpdHigh : HdmiEvent::HpdLow, level, pin);
            if (high || sm.state != LinkState::Connected)
                IOLog("XeGfxIntelFB: HDMI hot plug pin %s (%#x, %#x)\n", high ? "high" : "low", level, pin);
        } else if (((pin ^ lastPin) & 0xf0u) || (pin & 0x30u)) {
            (void)note(HdmiEvent::Pin, level, pin);
        }
        if (pin != 0xffffffffu && (pin & 0x30u)) sm.onPlugPulse();
        // Seen low by one poll only, the link is still up: also a pulse.
        const bool pulse = high && sm.state == LinkState::Connected && (lastHpd == 0 || (pin & 0x30u));
        if (pulse) { sinkWatch.pulse(nowMs(nullptr)); edidTries = 20u; }
        if (sm.state == LinkState::Connected && (pulse || (!high && lastHpd == 1))) noteSourceLocked(true);   // before any teardown
        // The pulse bits stay until written back as 1; those of the other ports are written as 0 and stay. Without the enable
        // bit nothing is latched; it is set only while the interrupt is masked, because nobody would answer it.
        if (pin != 0xffffffffu && ((pin & 0x30u) || (!(pin & 0x80u) && (xr(sdeimr) & (1u << 17))))) {
            xw(shotplug, (pin & ~0x3333u) | 0x80u | (pin & 0x30u));
            pin = xr(shotplug);
        }
        sinkWatch.pin(high, nowMs(nullptr));
        lastHpd = high;
        lastPin = pin;
    }

    // hwLock held, link up. A display that changes its EDID (a switch box, another input setting) says so with a short pulse of the
    // plug pin, HDMI 1.4b 8.5; Linux reads and compares after every plug event (drm_probe_helper.c). No answer proves nothing,
    // the display may be starting: ask again. A block may get lost, and a switch box may still be putting its EDID together: another
    // EDID counts when it was read twice, both times the same.
    bool sinkReplacedLocked() {
        if (!edidTries) return false;
        --edidTries;
        uint8_t edid[2][kMaxEdidBytes];
        unsigned len[2] = {};
        for (unsigned i = 0u; i < 2u; ++i) {
            IOLockLock(gmbusLock);
            const Result r = readEdid(edid[i], sizeof(edid[i]), len[i]);
            IOLockUnlock(gmbusLock);
            if (r != Ok) return false;
            if (len[i] == lastEdidLen && !bcmp(edid[i], lastEdid, len[i])) { edidTries = 0u; return false; }
        }
        return len[0] == len[1] && !bcmp(edid[0], edid[1], len[0]);
    }

    // The signal runs: both bits in one write, so that a display that still has them notices nothing.
    bool rewriteScdcLocked() {
        IOLockLock(gmbusLock);
        const bool ok = scdcWrite(0x20u, 3u);
        IOLockUnlock(gmbusLock);
        return ok;
    }

    SinkSample readSinkLocked() {
        SinkSample s;
        IOLockLock(gmbusLock);
        const bool got20 = scdcRead(0x20u, s.config), got21 = got20 && scdcRead(0x21u, s.scrambler), got40 = got21 && scdcRead(0x40u, s.flags);
        IOLockUnlock(gmbusLock);
        if (!got21) s.scrambler = 0u;               // a failed read may leave anything there
        if (!got40) s.flags = 0u;
        s.ok = got40 || (got20 && (s.config & 3u) != 3u);     // wrong settings say enough, not every display answers the status registers
        if (got21 && !s.ok) sinkWatch.status(s.scrambler & 1u, false);
        return s;
    }

    // Awake, hwLock held, link up. Returns true when the display has lost the link settings.
    bool sinkLostLocked(uint64_t now) {
        if (!scdcActive || engine.activePclkKhz <= 340000u || now < sinkWatch.due) return false;
        const SinkSample s = readSinkLocked();
        const bool lost = sinkWatch.sample(now, s);
        (void)note(HdmiEvent::Sink, (uint32_t)s.config | (uint32_t)s.scrambler << 8 | (uint32_t)s.flags << 16 | (s.ok ? 1u << 24 : 0u), sinkWatch.relinks);
        noteSourceLocked(!s.ok || sinkWatch.bad || lost);
        if (sinkWatch.rewrite) {
            const bool ok = rewriteScdcLocked();
            (void)note(HdmiEvent::Relink, ok ? 5u : 6u);
        }
        return lost;
    }

    void unhealthyRegLocked(uint32_t &reg, uint32_t &got) {
        reg = got = 0u;
        if (!engine.isUp() || engine.panel.bad(reg, got, engine.wells.expectedPower)) return;
        reg = xr(pipeB) != 0xc0000000u ? pipeB : xr(0x71180u) != (engine.hdrActive ? Plane::xrgb2101010 : Plane::xrgb8888) ? 0x71180u :
              (xr(pclkB) & 0xc0000000u) != 0xc0000000u ? pclkB : (xr(ddiB) & 0x80000080u) != 0x80000000u ? ddiB : portB;
        got = xr(reg);
    }

    void initDefaults() {
        engine.plane.curFrameMs = 17u;
        sm.state = LinkState::Disconnected;
    }

    void setMonitorSleeping(bool sleeping) {
        if (!wakeLock) return;
        IOLockLock(wakeLock);
        monitorSleeping = sleeping;
        wakePending = true;
        IOLockWakeup(wakeLock, (event_t)&wakeEvent, true);
        IOLockUnlock(wakeLock);
    }

    void finishD3DeferredCleanupLocked() {
        if (!d3DeferredCleanup || mmioBusDead() || !fb->presentsDone()) return;
        bool engOk = true;
        if (engine.hasActiveStages()) {
            stopHdcpLocked();
            engOk = engine.tearDown(true);
            if (!engOk && !mmioBusDead()) {
                const bool hwAlreadyOff =
                    !(xr(0x71008u) & 0xc0000000u) && !(xr(0x71180u) & 0x80000000u) &&
                    !ownScanout(xr(0x711acu));
                if (hwAlreadyOff) {
                    const auto audio = engine.savedAudio;
                    const bool dirty = engine.stAudioDirty;
                    const unsigned exitLeft = engine.hdrExitLeft;
                    engine = LinkEngine{};
                    engine.hdrExitLeft = exitLeft;
                    engine.savedAudio = audio;
                    engine.stAudioDirty = dirty;
                    engine.plane.curFrameMs = 17u;
                    engOk = true;
                }
            }
        }
        if (mmioBusDead()) return;
        const bool hwActive = (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u) ||
                              ownScanout(xr(0x711acu));
        const bool keepPinned = !engOk || engine.hasActiveStages() || hwActive;
        const bool surfOk = surface.release(keepPinned);
        d3DeferredCleanup = false;
        quarantined = (keepPinned || !surfOk);
        releaseIdleBootWellsLocked();   // refuses while the surface is still pinned
        publishDiagLocked(quarantined ? 0x100u : 0u);
    }

    void wakeMonitor() {
        if (!wakeLock) return;
        IOLockLock(wakeLock);
        wakePending = true;
        IOLockWakeup(wakeLock, (event_t)&wakeEvent, true);
        IOLockUnlock(wakeLock);
    }

    void publishDiagLocked(unsigned outcome) {
        if (!panel) return;
        const bool alive = !mmioBusDead();
        const uint32_t f = alive ? xr(fuse) : 0xffffffffu;
        const bool pw2Up = alive && f != 0xffffffffu && ((f & (1u << 25)) != 0u);
        const bool pwBUp = alive && f != 0xffffffffu && ((f & (1u << 20)) != 0u);
        unsigned trace[] = {
            outcome, engine.wells.initial, engine.wells.acquired, engine.wells.finalState,
            engine.failedStep, engine.failedReg, engine.failedGot, engine.plane.live,
            engine.plane.restored, alive ? xr(power) : 0xffffffffu, alive ? xr(0x4438cu) : 0xffffffffu,
            engine.cleanupFlags, engine.activePclkKhz, (unsigned)sm.state, quarantined ? 1u : 0u,
            alive ? xr(0x44418u) : 0xffffffffu,        // GEN8_DE_PIPE_IIR(PIPE_B), bit 31 = FIFO underrun
            pwBUp ? xr(0x7103cu) : (alive ? 0u : 0xffffffffu) // PIPE_MBUS_DBOX_CTL_B (PW_B gated)
        };
        panel->setProperty("XIFBHDMIBPlane", trace, sizeof(trace));
        unsigned aud[] = {
            engine.isAudioReady() ? 1u : 0u,
            sinkCaps.hasBasicAudio ? 1u : 0u,
            pw2Up ? xr(audTsCdclkM) : (alive ? 0u : 0xffffffffu),
            pw2Up ? xr(audTsCdclkN) : (alive ? 0u : 0xffffffffu),
            pw2Up ? xr(audFreqCntrl) : (alive ? 0u : 0xffffffffu),
            alive ? xr(audPinBufCtl) : 0xffffffffu,
            pw2Up ? xr(audPinEldCpVld) : (alive ? 0u : 0xffffffffu),
            pw2Up ? xr(audCfgB) : (alive ? 0u : 0xffffffffu),
            pw2Up ? xr(audMCtsEnableB) : (alive ? 0u : 0xffffffffu),
            pw2Up ? xr(audDipEldCtrlB) : (alive ? 0u : 0xffffffffu)
        };
        panel->setProperty("XIFBHDMIBAudio", aud, sizeof(aud));
    }

    void releaseIdleBootWellsLocked() {
        if (quarantined || surface.pinned || engine.hasActiveStages() || !gRegs) return;
        Wells w;
        w.initial = xr(power);
        (void)w.lower(true);
    }

    void commitPublishUnlocked(const PendingPublish &pub) {
        if (!pub.valid || !fb) return;
        if (pub.offline) {
            if (!fb->publishModeListSerialized(nullptr, 0u, nullptr, 0u, 0u, true, pub.seq)) {
                (void)note(HdmiEvent::PublishDropped, 1u, 0u, (uint32_t)pub.seq);
                return;
            }
            (void)note(HdmiEvent::Offline, 0u, 0u, (uint32_t)pub.seq);
            bool fireOff = pub.fireConnect;
            if (fireOff && hwLock && pub.seq) {
                IOLockLock(hwLock);
                fireOff = (!stopping && pub.seq == publishSeq);
                IOLockUnlock(hwLock);
            }
            if (fireOff) fb->notifyConnect();
            return;
        }
        // Check freshness before workloop mode-list update, then re-verify under hwLock before opening gate!
        if (hwLock) {
            IOLockLock(hwLock);
            const bool freshBefore = (!stopping && pub.seq == publishSeq && sm.state == LinkState::Connected);
            IOLockUnlock(hwLock);
            if (!freshBefore) { (void)note(HdmiEvent::PublishDropped, 2u, 0u, (uint32_t)pub.seq); return; }
        }
        if (!fb->publishModeListSerialized(pub.edid, pub.edidLen, pub.modes, pub.modeCount, pub.activeIdx, false, pub.seq)) {
            (void)note(HdmiEvent::PublishDropped, 3u, 0u, (uint32_t)pub.seq);
            return;
        }
        bool enabledOnline = false;
        if (hwLock) {
            IOLockLock(hwLock);
            if (!stopping && pub.seq == publishSeq && sm.state == LinkState::Connected && !quarantined) {
                fb->markOnlineGate(pub.activeIdx, engine.isAudioReady());
                enabledOnline = true;
                (void)note(HdmiEvent::Online, pub.activeIdx, engine.isAudioReady(), (uint32_t)pub.seq);
            } else {
                (void)note(HdmiEvent::PublishDropped, 4u, 0u, (uint32_t)pub.seq);
            }
            IOLockUnlock(hwLock);
        }
        if (enabledOnline && pub.fireConnect) fb->notifyConnect();
    }

    // Must be called under hwLock. Populates pubOut for serialized workloop publish AFTER hwLock release!
    bool bringUpCableLocked(bool allowConnectNotify, PendingPublish &pubOut) {
        pubOut = {};
        (void)note(HdmiEvent::Attempt);
        if (quarantined || surface.pinned || engine.hasActiveStages() || !gRegs || !fb || !connected()) {
            noteFailLocked(5u, (quarantined ? 1u : 0u) | (surface.pinned ? 2u : 0u) | (engine.hasActiveStages() ? 4u : 0u));
            return false;
        }

        // Lit by the firmware, not by us: a start would fail on it and lock our buffers for the whole boot. It can be gone after a sleep.
        constexpr unsigned outputs[] = {pipeB, 0x71180u, ddiB};
        for (unsigned r : outputs) {
            const unsigned v = xr(r);
            if (v & (r == pipeB ? 0xc0000000u : 0x80000000u)) {
                noteFailLocked(5u, r, v);
                return false;
            }
        }

        if (!engine.panelReady()) { releaseIdleBootWellsLocked(); noteFailLocked(4u); return false; }
        uint8_t sink[kMaxEdidBytes] = {};
        unsigned edidLen = 0u;
        IOLockLock(gmbusLock);
        const Result er = readEdid(sink, sizeof(sink), edidLen);
        IOLockUnlock(gmbusLock);
        // Retry on the monitor's normal polls, after dropping hwLock.
        const bool answered = er == Ok && edidLen >= 128u;
        sm.onEdidRead(answered);
        if (panel) panel->setProperty("XIFBHDMIBStatus", (unsigned long long)er, 32);
        (void)note(HdmiEvent::Edid, (uint32_t)er, edidLen);
        if (!answered) {
            if (panel) {
                unsigned gmb[] = {xr(ctl), xr(cmd), xr(status), xr(ctl + 16u), xr(ctl + 32u), xr(gpio)};
                panel->setProperty("XIFBHDMIBGmbus", gmb, sizeof(gmb));
            }
            releaseIdleBootWellsLocked();
            publishDiagLocked(1u);
            noteFailLocked(1u, (uint32_t)er);
            return false;
        }
        if (panel) panel->setProperty("XIFBHDMIBEDID", sink, edidLen);

        ModeTiming rawModes[kMaxModes] = {};
        unsigned rawDef = 0u;
        SinkCaps caps = {};
        const unsigned cdReg = xr(cdclkCtl), cd = cdclkKhz(cdReg);
        const unsigned rawCount = parseEdidModes(sink, edidLen, rawModes, kMaxModes, &rawDef, &caps, pixelLimitKhz(cd));

        caps.hdrOptIn = xifbHdrEnabled();

        // Sleep pauses the countdown. Only the same display can finish it on wake.
        if (engine.hdrExitLeft && (edidLen != lastEdidLen || bcmp(sink, lastEdid, edidLen)))
            engine.hdrExitLeft = 0;

        // Filter modes strictly against immutable contiguous aperture capacity so pixel geometry <= aperture.
        ModeTiming modes[kMaxModes] = {};
        unsigned mcount = 0u;
        unsigned defIdx = 0u;
        const uint32_t maxCap = fb->baseBytes();
        for (unsigned i = 0; i < rawCount; ++i) {
            const uint32_t fbBytes = modeFrameBytes(rawModes[i].hActive, rawModes[i].vActive);
            if (!fbBytes || fbBytes > maxCap) continue;
            if (i == rawDef) defIdx = mcount;
            modes[mcount++] = rawModes[i];
        }
        if (!mcount) {
            releaseIdleBootWellsLocked();
            publishDiagLocked(2u);
            noteFailLocked(2u, cd ? 0u : cdclkCtl, cd ? 0u : cdReg);
            return false;
        }
        if (defIdx >= mcount) defIdx = 0u;

        if (!caps.scdc) scdcActive = false; // A replacement legacy sink cannot accept SCDC cleanup.
        auto tryCandidate = [&](unsigned idx) -> unsigned {
            const ModeTiming &cand = modes[idx];
            engine.failedStep = 0u;   // the sink may refuse before the engine starts
            const bool wantHighTmds = caps.hasHdmi && caps.scdc && cand.pclkKhz > 340000u;
            if ((wantHighTmds || scdcActive) && !setScdcLocked(wantHighTmds)) return 4u;
            if (!surface.prepareAndBind(cand, fb)) {
                if (wantHighTmds && connected()) (void)setScdcLocked(false);
                if (surface.pinned) quarantined = true;
                else releaseIdleBootWellsLocked();
                return 3u;
            }
            if (!engine.bringUp(cand, kExternalSlot0, caps.hasHdmi, wantHighTmds, &caps)) {
                if (wantHighTmds && connected()) (void)setScdcLocked(false);
                const bool keepPinned = engine.hasActiveStages() || (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
                if (!surface.release(keepPinned) || keepPinned) quarantined = true;
                else releaseIdleBootWellsLocked();
                return 4u;
            }
            return 0u;
        };

        unsigned failCode = tryCandidate(defIdx);
        if (failCode) noteFailLocked(failCode);
        if (failCode != 0u && modes[defIdx].pclkKhz > 340000u &&
            !quarantined && !surface.pinned && !engine.hasActiveStages() && connected()) {
            // Safe fallback to best <= 300 MHz mode if 4K60 SCDC/link bring-up fails.
            unsigned fbIdx = mcount;
            uint64_t bestPx50 = 0u, bestPxAny = 0u;
            unsigned fbIdxAny = mcount;
            for (unsigned i = 0; i < mcount; ++i) {
                if (modes[i].pclkKhz > 300000u) continue;
                const uint64_t px = (uint64_t)modes[i].hActive * (uint64_t)modes[i].vActive;
                if (modes[i].refreshMilliHz >= 50000u && px > bestPx50) { bestPx50 = px; fbIdx = i; }
                if (px > bestPxAny) { bestPxAny = px; fbIdxAny = i; }
            }
            if (fbIdx == mcount) fbIdx = fbIdxAny;
            if (fbIdx < mcount) {
                defIdx = fbIdx;
                failCode = tryCandidate(defIdx);
                if (failCode) noteFailLocked(failCode);
            }
        }
        if (failCode != 0u) {
            publishDiagLocked(failCode);
            return false;
        }
        for (unsigned i = 0; i < mcount; ++i) modes[i].preferred = (i == defIdx) ? 1u : 0u;
        const ModeTiming &chosen = modes[defIdx];
        sinkCaps = caps;
        const uint32_t scrambled = waitScramblingLocked();
        const uint32_t display = SinkWatch::displayKey(sink);
        const bool newPlug = sinkWatch.unplugged || sinkWatch.displayId != display;
        sinkWatch.linkUp(nowMs(nullptr), newPlug, display);
        if (!newPlug) sinkWatch.acquire(nowMs(nullptr));
        sinkWatch.status(scrambled && scrambled != 0xffffu, false);
        keepSourceLocked();
        (void)note(HdmiEvent::LinkUp, chosen.hActive << 16 | chosen.vActive, chosen.pclkKhz, scrambled);
        IOLog("XeGfxIntelFB: HDMI link up: %ux%u, %u kHz\n", (unsigned)chosen.hActive, (unsigned)chosen.vActive, (unsigned)chosen.pclkKhz);

        bcopy(sink, lastEdid, edidLen);
        lastEdidLen = edidLen;
        edidTries = 0u;
        for (unsigned i = 0; i < mcount; ++i) parsedModes[i] = modes[i];
        parsedModeCount = mcount;

        fb->bindActiveSlots(
            chosen,
            surface.slots[0].mem, surface.slots[0].map,
            surface.slots[1].mem, surface.slots[1].map,
            surface.frameBytes);

        if (panel) {
            unsigned state[] = {xr(power), xr(0x711acu), xr(pipeB), xr(portB), xr(0x71040u), chosen.hActive, chosen.vActive, chosen.pclkKhz};
            panel->setProperty("XIFBHDMIBDesktop", state, sizeof(state));
        }
        publishDiagLocked(0u);

        pubOut.valid = true;
        pubOut.offline = false;
        pubOut.fireConnect = allowConnectNotify;
        pubOut.seq = ++publishSeq;
        bcopy(sink, pubOut.edid, edidLen);
        pubOut.edidLen = edidLen;
        for (unsigned i = 0; i < mcount; ++i) pubOut.modes[i] = modes[i];
        pubOut.modeCount = mcount;
        pubOut.activeIdx = defIdx;
        return true;
    }

    // Must be called under hwLock. Caller invokes commitPublishUnlocked(pubOut) AFTER hwLock release!
    void tearDownLocked(bool releaseBootWells, bool allowConnectNotify, PendingPublish &pubOut) {
        pubOut = {};
        if (!fb) return;

        const bool busDeadBefore = mmioBusDead();
        if (busDeadBefore) abortHdcpDeadBusLocked();
        else stopHdcpLocked();

        if (!fb->beginOfflineDrain()) {
            // The GPU may still write a late frame (a long job, a reset): the memory stays, the monitor thread takes the link down afterwards.
            surface.pinned = true;
            d3DeferredCleanup = true;
            ++publishSeq;
            sinkCaps = {};
            fb->finishOfflineSlots();
            publishDiagLocked(0x300u);
            pubOut.valid = true;
            pubOut.offline = true;
            pubOut.fireConnect = allowConnectNotify;
            pubOut.seq = publishSeq;
            return;
        }

        bool engOk = true;
        if (!busDeadBefore && engine.hasActiveStages()) {
            engOk = engine.tearDown(releaseBootWells);
        }
        if (!busDeadBefore && !mmioBusDead() && scdcActive && connected()) {
            (void)setScdcLocked(false);
        }
        if (busDeadBefore || mmioBusDead()) {
            // GFX0 is in PCI D3/DC6 (BAR0 reads 0xffffffff): keep DMA pinned temporarily and finish
            // cleanup on D0 wake rather than permanently locking quarantined=true until reboot.
            if (engine.hasActiveStages() || surface.frameBytes || surface.pinned) {
                (void)surface.release(true);
                d3DeferredCleanup = true;
            } else {
                d3DeferredCleanup = false;
                quarantined = false;
            }
            ++publishSeq;
            sinkCaps = {};
            fb->finishOfflineSlots();
            publishDiagLocked(d3DeferredCleanup ? 0x200u : 0u);
            pubOut.valid = true;
            pubOut.offline = true;
            pubOut.fireConnect = allowConnectNotify;
            pubOut.seq = publishSeq;
            return;
        }
        const bool hwActive = (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u) ||
                              ownScanout(xr(0x711acu));
        const bool keepPinned = !engOk || engine.hasActiveStages() || hwActive;
        const bool surfOk = surface.release(keepPinned);
        if (keepPinned || !surfOk) quarantined = true;
        else { quarantined = false; d3DeferredCleanup = false; }

        ++publishSeq;
        sinkCaps = {};
        fb->finishOfflineSlots();
        publishDiagLocked(quarantined ? 0x100u : 0u);
        pubOut.valid = true;
        pubOut.offline = true;
        pubOut.fireConnect = allowConnectNotify;
        pubOut.seq = publishSeq;
    }

    // The link is up again after a relink or a mode switch, for the plug that is there already.
    void linkBackLocked(bool relink) {
        const uint32_t scrambled = waitScramblingLocked();
        if (relink) (void)note(HdmiEvent::Relink, 2u, scrambled);
        sm.onBringUpResult(true, xr(0x71040u));
        sinkWatch.linkUp(nowMs(nullptr), false);
        if (!relink) sinkWatch.acquire(nowMs(nullptr));
        sinkWatch.status(scrambled && scrambled != 0xffffu, false);
        keepSourceLocked();
    }

    // relink: the current mode once more, without a word to macOS, because the display has lost the link settings.
    bool handleModeSwitch(unsigned newModeIdx, const ModeTiming &expected, bool relink = false) {
        if (!hwLock || !fb || !gRegs) return false;
        PendingPublish pub;
        bool switched = false;

        IOLockLock(hwLock);
        const bool endHdr = !relink && newModeIdx < kHdrOffset && engine.hdrActive;
        newModeIdx &= ~kHdrOffset;
        if (relink) newModeIdx = fb->currentModeIdx();   // WindowServer may have switched since the sample
        // shutdown() sets `stopping` without a lock and then waits for this function: a link started now would only be torn down again.
        if (stopping || quarantined || sm.state != LinkState::Connected || newModeIdx >= parsedModeCount || !connected()) {
            IOLockUnlock(hwLock);
            return false;
        }
        const ModeTiming target = parsedModes[newModeIdx];
        // The list may be another display's by now. 1080p at 50 and at 60 Hz have the same clock.
        if (!relink && (target.hActive != expected.hActive || target.vActive != expected.vActive || target.pclkKhz != expected.pclkKhz ||
                        target.refreshMilliHz != expected.refreshMilliHz)) {
            IOLockUnlock(hwLock);
            return false;
        }
        const unsigned prevIdx = fb->currentModeIdx();
        const ModeTiming prevMode = prevIdx < parsedModeCount ? parsedModes[prevIdx] : target;

        stopHdcpLocked();
        wakeMonitor();
        sm.state = LinkState::ModeSwitching;
        // The monitor dropped hwLock and a present may have delayed us. Confirm loss before touching the picture.
        if (!fb->beginModeSwitchDrain(relink) || stopping ||
            (relink && (!engine.activeHighTmds || !connected() || !sinkWatch.lostLink(readSinkLocked(), sinkWatch.pendingDark)))) {
            // Nothing has been touched yet: the output goes on as it was. The late frame belongs to the generation before and is not shown.
            fb->cancelModeSwitch(engine.isAudioReady());
            sm.state = LinkState::Connected;
            if (relink) (void)note(HdmiEvent::Relink, 4u);
            IOLockUnlock(hwLock);
            return false;
        }

        // A relink keeps both buffers and shows the last frame again: macOS is not told, so WindowServer sends no new frame
        // until something changes on that screen, and cleared buffers would stay black until then.
        const bool keep = relink && engine.activeMode.hActive == target.hActive && engine.activeMode.vActive == target.vActive;
        const unsigned shown = keep && (xr(0x7119cu) & ~0xfffu) == kExternalSlot1 ? kExternalSlot1 : kExternalSlot0;
        // Relink starts in SDR. Keep the PQ picture for restoreHdrLocked.
        const unsigned first = keep && engine.hdrActive ? shown ^ kExternalSlot0 ^ kExternalSlot1 : shown;
        // WindowServer's own surface may be on the screen: it goes into the buffer that is shown after the relink.
        const DirectScan::Buf *front = keep ? gDirect.front() : nullptr;
        const uint32_t pictureBytes = modeStride(target.hActive) * target.vActive;
        if (front && surface.slots[0].map && surface.slots[0].map->getLength() >= pictureBytes &&
            front->map->getLength() >= pictureBytes) {
            void *to = (void *)surface.slots[0].map->getVirtualAddress();
            memcpy(to, (const void *)front->map->getVirtualAddress(), pictureBytes);
            XifbCache::flushRange(to, pictureBytes);
        }
        if (relink) sinkWatch.recordAttempt(nowMs(nullptr));
        const bool engDownOk = engine.tearDown(false);
        if (scdcActive && connected()) (void)setScdcLocked(false);
        const bool keepPinned = !engDownOk || engine.hasActiveStages() ||
                                (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
        if (keepPinned || (!keep && !surface.release(false))) {
            surface.pinned = true;
            quarantined = true;
            sm.state = LinkState::Disconnected;
            ++publishSeq;
            fb->finishOfflineSlots();
            pub.valid = true; pub.offline = true; pub.fireConnect = true; pub.seq = publishSeq;
            IOLockUnlock(hwLock);
            commitPublishUnlocked(pub);
            return false;
        }

        // If setup fails before bringUp, the fallback can be the first actual start.
        bool chargeRelink = relink;
        auto startLink = [&](const ModeTiming &mode, bool highTmds) {
            if (first != shown && !fb->clearSlot(first == kExternalSlot1)) return false;
            if (chargeRelink) sinkWatch.relinkStarted();
            chargeRelink = false;
            return engine.bringUp(mode, first, sinkCaps.hasHdmi, highTmds, &sinkCaps);
        };
        if (endHdr) engine.hdrExitLeft = engine.exitPolls;
        const bool wantHighTmds = sinkCaps.hasHdmi && sinkCaps.scdc && target.pclkKhz > 340000u;
        bool ok = ((!wantHighTmds && !scdcActive) || setScdcLocked(wantHighTmds)) &&
                  (keep || surface.prepareAndBind(target, fb)) &&
                  startLink(target, wantHighTmds);
        if (!ok) {
            if (scdcActive && connected()) (void)setScdcLocked(false);
            const bool failPin = engine.hasActiveStages() || (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
            if (failPin || (!keep && !surface.release(false))) {
                (void)surface.release(true);
                quarantined = true;
                sm.onBringUpResult(false, 0u);
                ++publishSeq;
                fb->finishOfflineSlots();
                pub.valid = true; pub.offline = true; pub.fireConnect = true; pub.seq = publishSeq;
                IOLockUnlock(hwLock);
                commitPublishUnlocked(pub);
                return false;
            }
            if (endHdr) engine.hdrExitLeft = 0;
            const bool prevHighTmds = sinkCaps.hasHdmi && sinkCaps.scdc && prevMode.pclkKhz > 340000u;
            if (connected() && ((!prevHighTmds && !scdcActive) || setScdcLocked(prevHighTmds)) &&
                (keep || surface.prepareAndBind(prevMode, fb)) &&
                startLink(prevMode, prevHighTmds)) {
                fb->bindActiveSlots(
                    prevMode,
                    surface.slots[0].mem, surface.slots[0].map,
                    surface.slots[1].mem, surface.slots[1].map,
                    surface.frameBytes);
                fb->markOnlineGate(prevIdx, engine.isAudioReady());
                linkBackLocked(relink);
                publishDiagLocked(0u);
                IOLockUnlock(hwLock);
                return relink;
            }
            if (scdcActive && connected()) (void)setScdcLocked(false);
            const bool rbPin = engine.hasActiveStages() || (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
            if (!surface.release(rbPin) || rbPin) quarantined = true;
            else releaseIdleBootWellsLocked();
            sm.onBringUpResult(false, 0u);
            ++publishSeq;
            fb->finishOfflineSlots();
            pub.valid = true; pub.offline = true; pub.fireConnect = true; pub.seq = publishSeq;
            IOLockUnlock(hwLock);
            commitPublishUnlocked(pub);
            return false;
        }

        fb->bindActiveSlots(
            target,
            surface.slots[0].mem, surface.slots[0].map,
            surface.slots[1].mem, surface.slots[1].map,
            surface.frameBytes);
        fb->markOnlineGate(newModeIdx, engine.isAudioReady());
        linkBackLocked(relink);
        if (panel) {
            unsigned state[] = {xr(power), xr(0x711acu), xr(pipeB), xr(portB), xr(0x71040u), target.hActive, target.vActive, target.pclkKhz};
            panel->setProperty("XIFBHDMIBDesktop", state, sizeof(state));
        }
        publishDiagLocked(0u);
        switched = true;
        IOLockUnlock(hwLock);
        return switched;
    }

    void relinkUnlocked() {
        IOLog("XeGfxIntelFB: HDMI: the display lost its link settings, bringing the link up again (%u)\n",
              (unsigned)sinkWatch.relinks + 1u);
        (void)note(HdmiEvent::Relink, 1u);
        const bool ok = handleModeSwitch(0u, ModeTiming{}, true);
        if (!ok) (void)note(HdmiEvent::Relink, 3u);
        IOLog("XeGfxIntelFB: HDMI: link %s\n", ok ? "up again" : "NOT up again");
    }

    void handlePowerChange(bool powerOn, bool systemSleep) {
        if (!hwLock || !fb) return;
        PendingPublish pub;
        IOLockLock(hwLock);
        if (systemSleep) {
            if (!powerOn) {
                if (sm.state == LinkState::Sleeping) {
                    IOLockUnlock(hwLock);
                    return;
                }
                StateAction act = sm.onPowerOff();
                if (act.doTearDown || engine.hasActiveStages()) {
                    tearDownLocked(true, act.notifyDisconnect, pub);
                } else {
                    stopHdcpLocked();
                    releaseIdleBootWellsLocked();
                }
            } else {
                (void)sm.onPowerOn();
            }
        } else {
            // Never touch MMIO or exit LinkState::Sleeping from a display-power callback!
            if (sm.state == LinkState::Sleeping) {
                IOLockUnlock(hwLock);
                return;
            }
            if (!powerOn) {
                const bool wasConnected = (sm.state == LinkState::Connected || sm.state == LinkState::ModeSwitching);
                StateAction act = sm.onDisplayPowerOff(wasConnected);
                if (act.doTearDown || engine.hasActiveStages()) {
                    tearDownLocked(true, act.notifyDisconnect, pub);
                } else {
                    stopHdcpLocked();
                    releaseIdleBootWellsLocked();
                }
            } else {
                (void)sm.onDisplayPowerOn();
            }
        }
        if (pub.valid) noteDownLocked(DownReason::Power);
        (void)note(HdmiEvent::LinkPower, powerOn, systemSleep);
        const bool isSleeping = (sm.state == LinkState::Sleeping);
        IOLockUnlock(hwLock);
        commitPublishUnlocked(pub);
        setMonitorSleeping(isSleeping);
    }

    static bool modeSwitchHook(void *ctx, unsigned modeIdx, const ModeTiming &expected) {
        return static_cast<HdmiManager *>(ctx)->handleModeSwitch(modeIdx, expected);
    }

    static void powerChangeHook(void *ctx, bool powerOn, bool systemSleep) {
        static_cast<HdmiManager *>(ctx)->handlePowerChange(powerOn, systemSleep);
    }

    static void monitorThread(void *arg) {
        auto *mgr = static_cast<HdmiManager *>(arg);
        uint64_t nextPoll = 0;
        IOLockLock(mgr->wakeLock);
        while (!mgr->monitorGo && !mgr->stopping)
            IOLockSleep(mgr->wakeLock, (event_t)&mgr->wakeEvent, THREAD_UNINT);
        IOLockUnlock(mgr->wakeLock);
        while (!mgr->stopping) {
            PendingPublish pub;
            bool relink = false;
            IOLockLock(mgr->hwLock);
            // Skip ALL MMIO reads while Sleeping or quarantined (preserves PC10=99%).
            const bool awake = !mgr->stopping && !mgr->panelHold && gRegs && mgr->sm.state != LinkState::Sleeping;
            // HDCP's 1 ms polls must not advance the HPD debounce or frame-stall counters.
            if (awake && nowMs(nullptr) >= nextPoll) {
                if (mgr->d3DeferredCleanup && !mgr->mmioBusDead()) {
                    mgr->finishD3DeferredCleanupLocked();
                }
                if (!mgr->quarantined && !mgr->d3DeferredCleanup && !mgr->mmioBusDead()) {
                    const bool hpdHigh = connected();
                    const bool healthy = mgr->engine.hwHealthy();
                    const uint32_t fc = healthy ? xr(0x71040u) : 0u;
                    mgr->noteHpdLocked(hpdHigh);
                    const bool replaced = hpdHigh && healthy && mgr->sm.state == LinkState::Connected && mgr->sinkReplacedLocked();
                    const DownReason why = !hpdHigh || replaced ? DownReason::Hpd : !healthy ? DownReason::Unhealthy : DownReason::Stalled;
                    uint32_t reg = 0u, got = 0u;
                    if (mgr->sm.state == LinkState::Connected) {
                        if (why == DownReason::Unhealthy) mgr->unhealthyRegLocked(reg, got);
                        if (why == DownReason::Stalled) { reg = 0x71040u; got = fc; }
                    }
                    StateAction act = replaced ? mgr->sm.onDisconnect() : mgr->sm.onPoll(hpdHigh, healthy, fc);
                    if ((why == DownReason::Unhealthy && mgr->sm.unhealthyStreak == 1u) ||
                        (why == DownReason::Stalled && mgr->sm.stallStreak == 1u))
                        (void)mgr->note(HdmiEvent::Suspect, (uint32_t)why, reg, why == DownReason::Unhealthy ? got : 0u);
                    if (act.doTearDown) {
                        mgr->tearDownLocked(act.releaseBootWells, act.notifyDisconnect, pub);
                        if (why == DownReason::Hpd) mgr->engine.hdrExitLeft = 0;
                        mgr->noteDownLocked(why, reg, got);
                    } else if (act.doBringUp) {
                        bool ok = mgr->bringUpCableLocked(true, pub);
                        mgr->sm.onBringUpResult(ok, ok ? xr(0x71040u) : 0u);
                    } else if (hpdHigh && healthy && mgr->sm.state == LinkState::Connected) {
                        mgr->engine.pollHdrExit();
                        relink = mgr->sinkLostLocked(nowMs(nullptr));
                    }
                }
            }
            const uint64_t now = nowMs(nullptr);
            if (now >= nextPoll) {
                const bool idle = mgr->sm.state == LinkState::Disconnected &&
                    !mgr->sm.retryCooldown && !mgr->sm.hpdHighStreak;
                nextPoll = now + (idle ? 1000u : 100u);
            }
            const bool run = awake && !mgr->noHdcp && !mgr->quarantined && !mgr->d3DeferredCleanup &&
                mgr->sm.state == LinkState::Connected && !mgr->sm.unhealthyStreak && !relink && mgr->engine.isUp() && connected();
            if (run) IOLockLock(mgr->hdcpLock);
            IOLockUnlock(mgr->hwLock);
            uint64_t next = nextPoll;
            if (run) {
                uint64_t due = mgr->serviceHdcp();
                IOLockUnlock(mgr->hdcpLock);
                if (due < next) next = due;
            }
            mgr->fb->publishEvents();   // before the work loop is needed, so that a wait there can be seen
            mgr->commitPublishUnlocked(pub);
            if (relink) mgr->relinkUnlocked();
            if (awake) mgr->fb->repeatNotice();
            mgr->fb->publishEvents();

            IOLockLock(mgr->wakeLock);
            if (!mgr->stopping && !mgr->wakePending) {
                if (mgr->monitorSleeping) {
                    IOLockSleep(mgr->wakeLock, (event_t)&mgr->wakeEvent, THREAD_UNINT);
                } else {
                    uint64_t dl = 0;
                    nanoseconds_to_absolutetime(next * 1000000ull, &dl);
                    if (dl > mach_absolute_time())
                        IOLockSleepDeadline(mgr->wakeLock, (event_t)&mgr->wakeEvent, dl, THREAD_UNINT);
                }
            }
            mgr->wakePending = false;
            IOLockUnlock(mgr->wakeLock);
        }
        IOLockLock(mgr->wakeLock);
        mgr->threadRunning = false;
        IOLockWakeup(mgr->wakeLock, (event_t)&mgr->wakeEvent, true);
        IOLockUnlock(mgr->wakeLock);
        IOExitThread();
    }

    // Returns true iff monitor joined cleanly and manager/locks are safe to free (false -> caller must intentionally retain).
    bool shutdown() {
        stopping = true;
        // Always drain & detach framebuffer hooks FIRST so no new callbacks can enter manager regardless of join status.
        if (fb) fb->clearHooksAndDrain();

        if (wakeLock) {
            IOLockLock(wakeLock);
            monitorSleeping = false;
            IOLockWakeup(wakeLock, (event_t)&wakeEvent, true);
            for (unsigned i = 0; i < 1000u && threadRunning; ++i) {
                uint64_t dl = 0;
                clock_interval_to_deadline(5, kMillisecondScale, &dl);
                IOLockSleepDeadline(wakeLock, (event_t)&wakeEvent, dl, THREAD_UNINT);
            }
            IOLockUnlock(wakeLock);
        }
        if (threadRunning) return false; // retain manager, locks, panel & gpu refs intact (ZERO UAF)

        PendingPublish pub;
        if (hwLock) {
            IOLockLock(hwLock);
            ++publishSeq;
            if (engine.hasActiveStages() || surface.frameBytes || (fb && fb->active())) {
                tearDownLocked(true, false, pub);
                noteDownLocked(DownReason::Shutdown);
            }
            IOLockUnlock(hwLock);
        }
        commitPublishUnlocked(pub);

        OSSafeReleaseNULL(resident);
        if (quarantined || surface.pinned) return false;

        if (fb) {
            if (gpu) {
                fb->terminate(kIOServiceSynchronous);
                fb->detach(gpu);
            }
            fb->release();
            fb = nullptr;
        }
        if (wakeLock) { IOLockFree(wakeLock); wakeLock = nullptr; }
        if (hdcpLock) { IOLockFree(hdcpLock); hdcpLock = nullptr; }
        if (hwLock)   { IOLockFree(hwLock);   hwLock = nullptr; }
        OSSafeReleaseNULL(panel);
        OSSafeReleaseNULL(gpu);
        return true;
    }

    bool startManager(IOService *ownerPanel, IOService *providerGpu, IOLock *busLock) {
        if (!ownerPanel || !providerGpu || !gRegs) return false;
        ownerPanel->retain();
        providerGpu->retain();
        panel = ownerPanel;
        gpu = providerGpu;
        noHdcp = PE_parse_boot_argn("-xifbnohdcp", nullptr, 0);
        hdcp.host = {
            this,
            [](void *ctx, uint8_t r, uint8_t *p, uint32_t n) {
                auto *mgr = static_cast<HdmiManager *>(ctx);
                if (mgr->stopping || !mgr->hdcp.current()) return false;
                IOLockLock(mgr->gmbusLock);
                bool ok = !mgr->stopping && mgr->hdcp.current() && hdcpRead(r, p, n);
                mgr->hdcp.gmbus = hdcpGmbus;
                IOLockUnlock(mgr->gmbusLock);
                return ok;
            },
            [](void *ctx, uint8_t r, const uint8_t *p, uint32_t n) {
                auto *mgr = static_cast<HdmiManager *>(ctx);
                if (mgr->stopping || !mgr->hdcp.current()) return false;
                IOLockLock(mgr->gmbusLock);
                bool ok = !mgr->stopping && mgr->hdcp.current() && hdcpWrite(r, p, n);
                mgr->hdcp.gmbus = hdcpGmbus;
                IOLockUnlock(mgr->gmbusLock);
                return ok;
            },
            gscCall,
            [](void *, uint32_t r) { return gRegs ? xr(r) : 0xffffffffu; },
            [](void *, uint32_t r, uint32_t v) { if (gRegs) xw(r, v); },
            nowMs,
            [](void *, uint32_t us) { IODelay(us); },
            [](void *ctx) { return __atomic_load_n(&static_cast<HdmiManager *>(ctx)->hdcpGen, __ATOMIC_ACQUIRE); }
        };
        gmbusLock = busLock;
        hdcpLock = IOLockAlloc();
        hwLock = IOLockAlloc();
        wakeLock = IOLockAlloc();
        if (!hwLock || !wakeLock || !gmbusLock || !hdcpLock) { (void)shutdown(); return false; }

        // The thread comes first because it can fail: once fb has started, giving up would break the panel's power
        // changes (see XeGfxHDMIFramebuffer::start). It waits for monitorGo.
        threadRunning = true;
        if (!IOCreateThread(monitorThread, this)) {
            threadRunning = false;
            (void)shutdown();
            return false;
        }

        fb = new XeGfxHDMIFramebuffer;
        if (!fb) { (void)shutdown(); return false; }
        XeGfxHDMIHooks hooks = {this, modeSwitchHook,
            [](void *ctx) { static_cast<HdmiManager *>(ctx)->wakeMonitor(); }, powerChangeHook};
        fb->setHooks(hooks);
        if (!fb->init() || !fb->attach(gpu)) {
            fb->release(); fb = nullptr;
            (void)shutdown();
            return false;
        }
        if (!fb->start(gpu)) {
            panel->setProperty("XIFBHDMIStartFailed", kOSBooleanTrue);
            fb->detach(gpu); fb->release(); fb = nullptr;
            (void)shutdown();
            return false;
        }

        publishHdcp();
        // Immediate boot probe if cable is already connected at Stage 7.
        PendingPublish pub;
        IOLockLock(hwLock);
        const bool plugged = connected();
        lastHpd = plugged;
        lastPin = xr(shotplug);
        (void)note(HdmiEvent::Start, xr(hpd), lastPin);
        StateAction bootAct = sm.onBootProbe(plugged);
        if (bootAct.doBringUp) {
            bool ok = bringUpCableLocked(true, pub);
            sm.onBringUpResult(ok, ok ? xr(0x71040u) : 0u);
        } else {
            releaseIdleBootWellsLocked();
            publishDiagLocked(0u);
        }
        IOLockUnlock(hwLock);

        commitPublishUnlocked(pub);

        IOLockLock(wakeLock);
        monitorGo = true;
        IOLockWakeup(wakeLock, (event_t)&wakeEvent, true);
        IOLockUnlock(wakeLock);
        return true;
    }
};

} // namespace HdmiB

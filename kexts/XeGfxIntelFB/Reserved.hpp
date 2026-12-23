#pragma once
#include "LinkEngine.hpp"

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
        hdcp.step(false, (unsigned)limit);
        if (prev != hdcp.state || fw != hdcp.fwStatus || type != hdcp.type) publishHdcp();
        return hdcp.state == HdmiHdcp::Disabled || hdcp.state == HdmiHdcp::Unsupported ?
               ~uint64_t(0) : hdcp.due;
    }

    volatile bool stopping = false;
    volatile bool threadRunning = false;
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

    void initDefaults() {
        engine.savedTimers[0] = 0x100u;
        engine.savedTimers[1] = 0x100u;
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
        if (!d3DeferredCleanup || mmioBusDead()) return;
        bool engOk = true;
        if (engine.hasActiveStages()) {
            stopHdcpLocked();
            engOk = engine.tearDown(true);
            if (!engOk && !mmioBusDead()) {
                const bool hwAlreadyOff =
                    !(xr(0x71008u) & 0xc0000000u) && !(xr(0x71180u) & 0x80000000u) &&
                    (xr(0x711acu) & ~0xfffu) != kExternalSlot0 &&
                    (xr(0x711acu) & ~0xfffu) != kExternalSlot1;
                if (hwAlreadyOff) {
                    const auto audio = engine.savedAudio;
                    const bool dirty = engine.stAudioDirty;
                    engine = LinkEngine{};
                    engine.savedAudio = audio;
                    engine.stAudioDirty = dirty;
                    engine.savedTimers[0] = 0x100u;
                    engine.savedTimers[1] = 0x100u;
                    engine.plane.curFrameMs = 17u;
                    releaseIdleBootWellsLocked();
                    engOk = true;
                }
            }
        }
        if (mmioBusDead()) return;
        const bool hwActive = (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u) ||
                              (xr(0x711acu) & ~0xfffu) == kExternalSlot0 ||
                              (xr(0x711acu) & ~0xfffu) == kExternalSlot1;
        const bool keepPinned = !engOk || engine.hasActiveStages() || hwActive;
        const bool surfOk = surface.release(keepPinned);
        d3DeferredCleanup = false;
        quarantined = (keepPinned || !surfOk);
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
            if (!fb->publishModeListSerialized(nullptr, 0u, nullptr, 0u, 0u, true, pub.seq))
                return;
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
            if (!freshBefore) return;
        }
        if (!fb->publishModeListSerialized(pub.edid, pub.edidLen, pub.modes, pub.modeCount, pub.activeIdx, false, pub.seq))
            return;
        bool enabledOnline = false;
        if (hwLock) {
            IOLockLock(hwLock);
            if (!stopping && pub.seq == publishSeq && sm.state == LinkState::Connected && !quarantined) {
                fb->markOnlineGate(pub.activeIdx, engine.isAudioReady());
                enabledOnline = true;
            }
            IOLockUnlock(hwLock);
        }
        if (enabledOnline && pub.fireConnect) fb->notifyConnect();
    }

    // Must be called under hwLock. Populates pubOut for serialized workloop publish AFTER hwLock release!
    bool bringUpCableLocked(bool allowConnectNotify, PendingPublish &pubOut) {
        pubOut = {};
        if (quarantined || surface.pinned || engine.hasActiveStages() || !gRegs || !fb || !connected())
            return false;

        uint8_t sink[kMaxEdidBytes] = {};
        unsigned edidLen = 0u;
        IOLockLock(gmbusLock);
        Result er = readEdid(sink, sizeof(sink), edidLen);
        IOLockUnlock(gmbusLock);
        if ((er == Busy || er == BusError) && connected()) {
            IOSleep(50);
            IOLockLock(gmbusLock);
            er = readEdid(sink, sizeof(sink), edidLen);
            IOLockUnlock(gmbusLock);
        }
        if (panel) panel->setProperty("XIFBHDMIBStatus", (unsigned long long)er, 32);
        if (er != Ok || edidLen < 128u) {
            if (panel) {
                unsigned gmb[] = {xr(ctl), xr(cmd), xr(status), xr(ctl + 16u), xr(ctl + 32u), xr(gpio)};
                panel->setProperty("XIFBHDMIBGmbus", gmb, sizeof(gmb));
            }
            releaseIdleBootWellsLocked();
            publishDiagLocked(1u);
            return false;
        }
        if (panel) panel->setProperty("XIFBHDMIBEDID", sink, edidLen);

        ModeTiming rawModes[kMaxModes] = {};
        unsigned rawDef = 0u;
        SinkCaps caps = {};
        const unsigned rawCount = parseEdidModes(sink, edidLen, rawModes, kMaxModes, &rawDef, &caps);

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
            return false;
        }
        if (defIdx >= mcount) defIdx = 0u;

        if (!caps.scdc) scdcActive = false; // A replacement legacy sink cannot accept SCDC cleanup.
        auto tryCandidate = [&](unsigned idx) -> unsigned {
            const ModeTiming &cand = modes[idx];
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
            }
        }
        if (failCode != 0u) {
            publishDiagLocked(failCode);
            return false;
        }
        for (unsigned i = 0; i < mcount; ++i) modes[i].preferred = (i == defIdx) ? 1u : 0u;
        const ModeTiming &chosen = modes[defIdx];
        sinkCaps = caps;

        bcopy(sink, lastEdid, edidLen);
        lastEdidLen = edidLen;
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
            surface.pinned = true;
            quarantined = true;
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
                              (xr(0x711acu) & ~0xfffu) == kExternalSlot0 ||
                              (xr(0x711acu) & ~0xfffu) == kExternalSlot1;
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

    bool handleModeSwitch(unsigned newModeIdx, const ModeTiming &expected) {
        if (!hwLock || !fb || !gRegs) return false;
        PendingPublish pub;
        bool switched = false;

        IOLockLock(hwLock);
        if (quarantined || sm.state != LinkState::Connected || newModeIdx >= parsedModeCount) {
            IOLockUnlock(hwLock);
            return false;
        }
        const ModeTiming target = parsedModes[newModeIdx];
        if (target.hActive != expected.hActive || target.vActive != expected.vActive || target.pclkKhz != expected.pclkKhz) {
            IOLockUnlock(hwLock);
            return false;
        }
        const unsigned prevIdx = fb->currentModeIdx();
        const ModeTiming prevMode = prevIdx < parsedModeCount ? parsedModes[prevIdx] : target;

        stopHdcpLocked();
        wakeMonitor();
        sm.state = LinkState::ModeSwitching;
        if (!fb->beginModeSwitchDrain()) {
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

        const bool engDownOk = engine.tearDown(false);
        if (scdcActive && connected()) (void)setScdcLocked(false);
        const bool keepPinned = !engDownOk || engine.hasActiveStages() ||
                                (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
        if (keepPinned || !surface.release(false)) {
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

        const bool wantHighTmds = sinkCaps.hasHdmi && sinkCaps.scdc && target.pclkKhz > 340000u;
        bool ok = ((!wantHighTmds && !scdcActive) || setScdcLocked(wantHighTmds)) &&
                  surface.prepareAndBind(target, fb) &&
                  engine.bringUp(target, kExternalSlot0, sinkCaps.hasHdmi, wantHighTmds, &sinkCaps);
        if (!ok) {
            if (scdcActive && connected()) (void)setScdcLocked(false);
            const bool failPin = engine.hasActiveStages() || (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
            if (!surface.release(failPin) || failPin) {
                quarantined = true;
                sm.onBringUpResult(false, 0u);
                ++publishSeq;
                fb->finishOfflineSlots();
                pub.valid = true; pub.offline = true; pub.fireConnect = true; pub.seq = publishSeq;
                IOLockUnlock(hwLock);
                commitPublishUnlocked(pub);
                return false;
            }
            const bool prevHighTmds = sinkCaps.hasHdmi && sinkCaps.scdc && prevMode.pclkKhz > 340000u;
            if (connected() && ((!prevHighTmds && !scdcActive) || setScdcLocked(prevHighTmds)) &&
                surface.prepareAndBind(prevMode, fb) &&
                engine.bringUp(prevMode, kExternalSlot0, sinkCaps.hasHdmi, prevHighTmds, &sinkCaps)) {
                fb->bindActiveSlots(
                    prevMode,
                    surface.slots[0].mem, surface.slots[0].map,
                    surface.slots[1].mem, surface.slots[1].map,
                    surface.frameBytes);
                fb->markOnlineGate(prevIdx, engine.isAudioReady());
                sm.onBringUpResult(true, xr(0x71040u));
                publishDiagLocked(0u);
                IOLockUnlock(hwLock);
                return false;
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
        sm.onBringUpResult(true, xr(0x71040u));
        if (panel) {
            unsigned state[] = {xr(power), xr(0x711acu), xr(pipeB), xr(portB), xr(0x71040u), target.hActive, target.vActive, target.pclkKhz};
            panel->setProperty("XIFBHDMIBDesktop", state, sizeof(state));
        }
        publishDiagLocked(0u);
        switched = true;
        IOLockUnlock(hwLock);
        return switched;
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
        while (!mgr->stopping) {
            PendingPublish pub;
            IOLockLock(mgr->hwLock);
            // Skip ALL MMIO reads while Sleeping or quarantined (preserves PC10=99%).
            const bool awake = !mgr->stopping && gRegs && mgr->sm.state != LinkState::Sleeping;
            // HDCP's 1 ms polls must not advance the HPD debounce or frame-stall counters.
            if (awake && nowMs(nullptr) >= nextPoll) {
                if (mgr->d3DeferredCleanup && !mgr->mmioBusDead()) {
                    mgr->finishD3DeferredCleanupLocked();
                }
                if (!mgr->quarantined && !mgr->d3DeferredCleanup && !mgr->mmioBusDead()) {
                    const bool hpdHigh = connected();
                    const bool healthy = mgr->engine.hwHealthy();
                    const uint32_t fc = healthy ? xr(0x71040u) : 0u;
                    StateAction act = mgr->sm.onPoll(hpdHigh, healthy, fc);
                    if (act.doTearDown) {
                        mgr->tearDownLocked(act.releaseBootWells, act.notifyDisconnect, pub);
                    } else if (act.doBringUp) {
                        bool ok = mgr->bringUpCableLocked(true, pub);
                        mgr->sm.onBringUpResult(ok, ok ? xr(0x71040u) : 0u);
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
                mgr->sm.state == LinkState::Connected && mgr->engine.isUp() && connected();
            if (run) IOLockLock(mgr->hdcpLock);
            IOLockUnlock(mgr->hwLock);
            uint64_t next = nextPoll;
            if (run) {
                uint64_t due = mgr->serviceHdcp();
                IOLockUnlock(mgr->hdcpLock);
                if (due < next) next = due;
            }
            mgr->commitPublishUnlocked(pub);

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
                IOLockUnlock(mgr->gmbusLock);
                return ok;
            },
            [](void *ctx, uint8_t r, const uint8_t *p, uint32_t n) {
                auto *mgr = static_cast<HdmiManager *>(ctx);
                if (mgr->stopping || !mgr->hdcp.current()) return false;
                IOLockLock(mgr->gmbusLock);
                bool ok = !mgr->stopping && mgr->hdcp.current() && hdcpWrite(r, p, n);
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
        StateAction bootAct = sm.onBootProbe(connected());
        if (bootAct.doBringUp) {
            bool ok = bringUpCableLocked(true, pub);
            sm.onBringUpResult(ok, ok ? xr(0x71040u) : 0u);
        } else {
            releaseIdleBootWellsLocked();
            publishDiagLocked(0u);
        }
        IOLockUnlock(hwLock);

        commitPublishUnlocked(pub);

        threadRunning = true;
        if (!IOCreateThread(monitorThread, this)) {
            threadRunning = false;
            (void)shutdown();
            return false;
        }
        return true;
    }
};

} // namespace HdmiB

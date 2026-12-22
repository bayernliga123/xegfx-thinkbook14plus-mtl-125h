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
            s.map = s.mem->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapWriteCombineCache);
            if (s.map) s.ownsMap = true;
            if (!s.map || s.map->getLength() < bytes || !s.map->getVirtualAddress()) return false;
        }

        bzero((void *)s.map->getVirtualAddress(), bytes);
        __asm__ __volatile__("sfence" ::: "memory");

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
        IOLockWakeup(wakeLock, (event_t)&wakeEvent, true);
        IOLockUnlock(wakeLock);
    }

    void finishD3DeferredCleanupLocked() {
        if (!d3DeferredCleanup || mmioBusDead()) return;
        bool engOk = true;
        if (engine.hasActiveStages()) {
            engOk = engine.tearDown(true);
            if (!engOk && !mmioBusDead()) {
                const bool hwAlreadyOff =
                    !(xr(0x71008u) & 0xc0000000u) && !(xr(0x71180u) & 0x80000000u) &&
                    (xr(0x711acu) & ~0xfffu) != kExternalSlot0 &&
                    (xr(0x711acu) & ~0xfffu) != kExternalSlot1;
                if (hwAlreadyOff) {
                    engine = LinkEngine{};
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
        IOLockWakeup(wakeLock, (event_t)&wakeEvent, true);
        IOLockUnlock(wakeLock);
    }

    void publishDiagLocked(unsigned outcome) {
        if (!panel) return;
        unsigned trace[] = {
            outcome, engine.wells.initial, engine.wells.acquired, engine.wells.finalState,
            engine.failedStep, engine.failedReg, engine.failedGot, engine.plane.live,
            engine.plane.restored, xr(power), xr(0x4438cu), engine.cleanupFlags,
            engine.activePclkKhz, (unsigned)sm.state, quarantined ? 1u : 0u
        };
        panel->setProperty("XIFBHDMIBPlane", trace, sizeof(trace));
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
                fb->markOnlineGate(pub.activeIdx);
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
        Result er = readEdid(sink, sizeof(sink), edidLen);
        if (panel) panel->setProperty("XIFBHDMIBStatus", (unsigned long long)er, 32);
        if (er != Ok || edidLen < 128u) {
            releaseIdleBootWellsLocked();
            publishDiagLocked(1u);
            return false;
        }
        if (panel) panel->setProperty("XIFBHDMIBEDID", sink, edidLen);

        ModeTiming rawModes[kMaxModes] = {};
        unsigned rawDef = 0u;
        const unsigned rawCount = parseEdidModes(sink, edidLen, rawModes, kMaxModes, &rawDef);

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
        for (unsigned i = 0; i < mcount; ++i) modes[i].preferred = (i == defIdx) ? 1u : 0u;
        const ModeTiming &chosen = modes[defIdx];

        if (!surface.prepareAndBind(chosen, fb)) {
            if (surface.pinned) quarantined = true;
            else releaseIdleBootWellsLocked();
            publishDiagLocked(3u);
            return false;
        }
        if (!engine.bringUp(chosen, kExternalSlot0)) {
            const bool keepPinned = engine.hasActiveStages() || (xr(0x71008u) & 0xc0000000u) || (xr(0x71180u) & 0x80000000u);
            if (!surface.release(keepPinned) || keepPinned) quarantined = true;
            else releaseIdleBootWellsLocked();
            publishDiagLocked(4u);
            return false;
        }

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

        if (!fb->beginOfflineDrain()) {
            surface.pinned = true;
            quarantined = true;
            ++publishSeq;
            fb->finishOfflineSlots();
            publishDiagLocked(0x300u);
            pubOut.valid = true;
            pubOut.offline = true;
            pubOut.fireConnect = allowConnectNotify;
            pubOut.seq = publishSeq;
            return;
        }

        const bool busDeadBefore = mmioBusDead();
        bool engOk = true;
        if (!busDeadBefore && engine.hasActiveStages()) {
            engOk = engine.tearDown(releaseBootWells);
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

        bool ok = surface.prepareAndBind(target, fb) && engine.bringUp(target, kExternalSlot0);
        if (!ok) {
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
            if (connected() && surface.prepareAndBind(prevMode, fb) && engine.bringUp(prevMode, kExternalSlot0)) {
                fb->bindActiveSlots(
                    prevMode,
                    surface.slots[0].mem, surface.slots[0].map,
                    surface.slots[1].mem, surface.slots[1].map,
                    surface.frameBytes);
                fb->markOnlineGate(prevIdx);
                sm.onBringUpResult(true, xr(0x71040u));
                IOLockUnlock(hwLock);
                return false;
            }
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
        fb->markOnlineGate(newModeIdx);
        sm.onBringUpResult(true, xr(0x71040u));
        if (panel) {
            unsigned state[] = {xr(power), xr(0x711acu), xr(pipeB), xr(portB), xr(0x71040u), target.hActive, target.vActive, target.pclkKhz};
            panel->setProperty("XIFBHDMIBDesktop", state, sizeof(state));
        }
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
        while (!mgr->stopping) {
            PendingPublish pub;
            IOLockLock(mgr->hwLock);
            // Skip ALL MMIO reads while Sleeping or quarantined (preserves PC10=99%).
            if (!mgr->stopping && gRegs && mgr->sm.state != LinkState::Sleeping) {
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
            IOLockUnlock(mgr->hwLock);

            mgr->commitPublishUnlocked(pub);

            IOLockLock(mgr->wakeLock);
            if (!mgr->stopping) {
                if (mgr->monitorSleeping) {
                    IOLockSleep(mgr->wakeLock, (event_t)&mgr->wakeEvent, THREAD_UNINT);
                } else {
                    const uint32_t pollMs =
                        (mgr->sm.state == LinkState::Disconnected &&
                         mgr->sm.retryCooldown == 0u &&
                         mgr->sm.hpdHighStreak == 0u) ? 1000u : 100u;
                    uint64_t dl = 0;
                    clock_interval_to_deadline(pollMs, kMillisecondScale, &dl);
                    IOLockSleepDeadline(mgr->wakeLock, (event_t)&mgr->wakeEvent, dl, THREAD_UNINT);
                }
            }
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
        if (hwLock)   { IOLockFree(hwLock);   hwLock = nullptr; }
        OSSafeReleaseNULL(panel);
        OSSafeReleaseNULL(gpu);
        return true;
    }

    bool startManager(IOService *ownerPanel, IOService *providerGpu) {
        if (!ownerPanel || !providerGpu || !gRegs) return false;
        ownerPanel->retain();
        providerGpu->retain();
        panel = ownerPanel;
        gpu = providerGpu;
        hwLock = IOLockAlloc();
        wakeLock = IOLockAlloc();
        if (!hwLock || !wakeLock) { (void)shutdown(); return false; }

        fb = new XeGfxHDMIFramebuffer;
        if (!fb) { (void)shutdown(); return false; }
        XeGfxHDMIHooks hooks = {this, modeSwitchHook, powerChangeHook};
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

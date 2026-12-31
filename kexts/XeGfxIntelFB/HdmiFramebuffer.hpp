#pragma once
// Persistent external HDMI framebuffer (Pipe B) for XeGfxIntelFB 0.9.35.
// Supports P2 (double-buffer page-flip + phase-locked FRMCOUNT_B/PIPEDSL_B VBL),
// P3 (single persistent instance across hotplug/replug/sleep-wake, boot-without-cable),
// and P4 (dynamic multi-resolution EDID via setDisplayMode).
#include <IOKit/IOLib.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <IOKit/graphics/IOFramebuffer.h>
#include <libkern/OSAtomic.h>
#include <libkern/c++/OSData.h>
#include "nvrm_vram_abi.h"
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOTimerEventSource.h>
#include <IOKit/IOWorkLoop.h>
#include <kern/thread_call.h>
#include <kern/clock.h>
#include "CacheFlush.hpp"
#include "Edid.hpp"
#include "HdmiStateMachine.hpp"
#include "VblLogic.hpp"
#include "HdmiEvents.hpp"
#include "Plane.hpp"
#include "HdmiHdr.hpp"

#ifndef NVRM_VRAM_FN_HDMI_FLIP
#define NVRM_VRAM_FN_HDMI_FLIP "nvHdmiFlip"
#endif
#ifndef NVRM_SCANOUT_FLAG_BACKBUFFER
#define NVRM_SCANOUT_FLAG_BACKBUFFER 1u
#endif
#ifndef NVRM_SCANOUT_FLAG_HDR10
#define NVRM_SCANOUT_FLAG_HDR10 2u   // with BACKBUFFER: the frame holds BT.2020 PQ, without it SDR
#endif
#ifndef NVRM_HDMI_FLIP_ABORT
#define NVRM_HDMI_FLIP_ABORT 1u
#endif

// Bound the range by the EDID modes surviving PLL, TMDS and aperture filtering.
static bool fillHdrRange(IODisplayTimingRangeV2 &r, const HdmiB::SinkCaps &caps,
                         const HdmiB::ModeTiming *modes, unsigned count) {
    r = {};
    if (!caps.hdr10() || !modes || !count || count > HdmiB::kMaxModes) return false;
    r.version = kIOTimingRangeV2;
    r.supportedSyncFlags = kIORangeSupportsSeparateSyncs;
    r.charSizeHorizontalActive = r.charSizeHorizontalBlanking = 1;
    r.charSizeVerticalActive = r.charSizeVerticalBlanking = 1;
    r.charSizeHorizontalSyncOffset = r.charSizeHorizontalSyncPulse = 1;
    r.charSizeVerticalSyncOffset = r.charSizeVerticalSyncPulse = 1;
    r.charSizeHorizontalBorderLeft = r.charSizeHorizontalBorderRight = 1;
    r.charSizeVerticalBorderTop = r.charSizeVerticalBorderBottom = 1;
    r.charSizeHorizontalTotal = r.charSizeVerticalTotal = 1;
    r.maxNumLinks = 1;
    r.maxLink0PixelClock = caps.linkLimitKhz();
    r.maxBandwidth = r.maxLink0PixelClock * 24000ull; // RGB8 payload, no TMDS coding overhead
    r.supportedPixelEncoding = kIORangePixelEncodingRGB444;
    r.supportedBitsPerColorComponent = kIORangeBitsPerColorComponent8 | kIORangeBitsPerColorComponent10;
    r.supportedColorimetryModes = kIORangeColorimetryNativeRGB | kIORangeColorimetrysRGB |
                                  kIORangeColorimetryBT709 | kIORangeColorimetryBT2020 | kIORangeColorimetryBT2100;
    r.supportedDynamicRangeModes = kIORangeDynamicRangeSDR | kIORangeDynamicRangeHDR10;
    auto span = [](UInt32 &lo, UInt32 &hi, UInt32 v, UInt32 divisor = 1) {
        if (!lo || v / divisor < lo) lo = v / divisor;
        UInt32 ceilValue = (v + divisor - 1) / divisor;
        if (ceilValue > hi) hi = ceilValue;
    };
    for (unsigned i = 0; i < count; ++i) {
        const auto &m = modes[i];
        if (!HdmiB::modeValid(m, false) || m.pclkKhz > r.maxLink0PixelClock) return false;
        const UInt32 hz = m.pclkKhz * 1000u;
        if (!i || hz < r.minPixelClock) r.minPixelClock = hz;
        if (hz > r.maxPixelClock) r.maxPixelClock = hz;
        span(r.minLineRate, r.maxLineRate, hz, m.hTotal);
        span(r.minFrameRate, r.maxFrameRate, hz, (UInt32)m.hTotal * m.vTotal);
        if (m.hTotal > r.maxHorizontalTotal) r.maxHorizontalTotal = m.hTotal;
        if (m.vTotal > r.maxVerticalTotal) r.maxVerticalTotal = m.vTotal;
        span(r.minHorizontalActiveClocks, r.maxHorizontalActiveClocks, m.hActive);
        span(r.minVerticalActiveClocks, r.maxVerticalActiveClocks, m.vActive);
        span(r.minHorizontalBlankingClocks, r.maxHorizontalBlankingClocks, m.hTotal - m.hActive);
        span(r.minVerticalBlankingClocks, r.maxVerticalBlankingClocks, m.vTotal - m.vActive);
        span(r.minHorizontalSyncOffsetClocks, r.maxHorizontalSyncOffsetClocks, m.hSyncStart - m.hActive);
        span(r.minVerticalSyncOffsetClocks, r.maxVerticalSyncOffsetClocks, m.vSyncStart - m.vActive);
        span(r.minHorizontalPulseWidthClocks, r.maxHorizontalPulseWidthClocks, m.hSyncEnd - m.hSyncStart);
        span(r.minVerticalPulseWidthClocks, r.maxVerticalPulseWidthClocks, m.vSyncEnd - m.vSyncStart);
    }
    r.minLink0PixelClock = (UInt32)(r.minPixelClock / 1000u);
    return true;
}

struct XeGfxHDMIHooks {
    void *ctx = nullptr;
    bool (*onModeSwitch)(void *ctx, unsigned modeIdx, const HdmiB::ModeTiming &expected) = nullptr;
    void (*onHdcpLimitChange)(void *ctx) = nullptr;
    void (*onPowerChange)(void *ctx, bool powerOn, bool systemSleep) = nullptr;
};

class XeGfxHDMIFramebuffer : public IOFramebuffer {
    OSDeclareDefaultStructors(XeGfxHDMIFramebuffer)

    static constexpr unsigned kBaseW = 1920u, kBaseH = 1080u, kBaseStride = 7680u;
    static constexpr unsigned kMinBaseBytes = kBaseStride * kBaseH;        // 8,294,400 B (1080p)
    static constexpr unsigned kMidBaseBytes = 0x01000000u;                 // 16 MiB (1440p/1600p)
    static constexpr unsigned kMaxBaseBytes = HdmiB::kExternalSlotBytes;   // 32 MiB (4K30)

    // Immutable contiguous aperture allocated at boot (32 MiB preferred, falls back to 16 MiB / 8.29 MiB).
    // Lives from start() until free(); every advertised mode satisfies modeFrameBytes <= fBaseCapacity.
    IOBufferMemoryDescriptor *fBaseMem = nullptr;
    IOMemoryMap *fBaseMap = nullptr;
    IOPhysicalAddress fBasePhys = 0;
    uint32_t fBaseCapacity = 0u;

    // Active double-buffer scanout slots (bound to GGTT 0x30000000 / 0x32000000 while online).
    IOBufferMemoryDescriptor *fSlotMem[2] = {nullptr, nullptr};
    IOMemoryMap *fSlotMap[2] = {nullptr, nullptr};
    uint32_t fSlotBytes = 0u;

    // Active hardware mode (used by nvScanoutInfo / vblTick under fStateLock).
    HdmiB::ModeTiming fActiveMode = {};

    // Public EDID & mode table serialized via getWorkLoop()->runAction() with IOFramebuffer enumeration.
    uint8_t fEdid[HdmiB::kMaxEdidBytes] = {};
    unsigned fEdidLen = 0u;
    HdmiB::ModeTiming fModes[HdmiB::kMaxModes] = {};
    unsigned fModeCount = 1u;
    unsigned fCurModeIdx = 0u;
    uint64_t fPublishedSeq = 0u;
    const bool fHdrEnabled = xifbHdrEnabled();
    bool fTwins = false, fHdrShown = false, fResumeHdr = false;
    unsigned fHdrRequest = ~0u; // public zero-based index during a synchronous timing change
    bool fHdrTold = false;            // what macOS set last; its frames are made for this until it sets a mode again
    uint64_t fHdrLostMs = 0u;
    uint32_t fHdrPacket[8] = {}; // Keep the override on a silent relink only.
    IOReturn setHdrMetadata(uintptr_t value);
    bool switchHdr(void *ctx, unsigned idx, const HdmiB::ModeTiming &target);
    void restoreHdrLocked(const HdmiB::ModeTiming &mode);

    bool showHdrLocked(bool on) {
        if (on == fHdrShown) return true;
        if (on && !setProperty(HdmiB::kHdrProperty, kOSBooleanTrue)) return false;
        if (!on) {
            fHdrPacket[0] = 0;
            removeProperty(HdmiB::kHdrProperty);
        }
        fHdrShown = on;
        return true;
    }

    // The driver alone changed what is shown (another display, HDR not restored). The monitor tells macOS at its next poll.
    void checkHdrLocked() {
        if (fHdrTold == fHdrShown) return;
        fHdrLostMs = eventMs();
        fNotice.ask(fHdrLostMs);
    }

    // A flip of the driver itself, while nobody holds a buffer. The gate learns of it as of any other.
    bool showSlot(unsigned slot, unsigned frameMs) {
        bool written = false;
        const bool latched = HdmiB::Plane::flipTo(slot, frameMs, true, nullptr, &written);
        IOLockLock(fPresentLock);
        if (written) { fGate.pendingFlip = !latched; fGate.pendingSlot = slot; }
        IOLockUnlock(fPresentLock);
        return latched;
    }

    // Locks & interrupt slots (with multi-owner in-flight tracking for unregisterInterrupt)
    struct Irq {
        static constexpr unsigned kMaxOwners = 8u;
        IOFBInterruptProc proc = nullptr;
        OSObject *target = nullptr;
        void *ref = nullptr;
        bool enabled = false;
        bool pending = false;
        uint32_t gen = 0u;
        uint32_t inFlight = 0u;
        IOThread owners[kMaxOwners] = {};
    };
    Irq fVbl, fConnect;
    IOLock *fGateLock = nullptr;      // protects Irq structs
    IOLock *fStateLock = nullptr;     // protects activeMode, EDID, slot pointers
    IOLock *fPresentLock = nullptr;   // protects fGate (PresentGate), fVblMmio, drain
    IOLock *fVblSleepLock = nullptr;  // protects fVblScheduled + two-stage sleep + stop handshake
    IOLock *fHooksLock = nullptr;     // protects fHooks & fHooksInFlight against shutdown UAF
    IOLock *fEventLock = nullptr;     // protects fEvents; innermost: nothing is locked or allocated while it is held
    HdmiB::HdmiEventLog fEvents;
    HdmiB::NoticeWatch fNotice;
    volatile uint8_t fEventState = 0u;  // LinkState for events that do not come from the manager
    int fDrainEvent = 0;
    int fVblEvent = 0;
    int fIrqDrainEvent = 0;
    int fHooksDrainEvent = 0;

    HdmiB::PresentGate fGate;
    uint32_t fVblMmio = 0u;
    int fDirect = -1;                 // surface of gDirect chosen by the present in flight; owned by that present
    uint32_t fDirectPending = 0u;     // address of the last direct flip
    volatile uint32_t fOnlineAtomic = 0u;
    volatile bool fAbortFlip = false;
    volatile bool fStopping = false;

    // Hardware phase-locked VBL state (Pipe B FRMCOUNT_B 0x71040 / PIPEDSL_B 0x71000)
    thread_call_t fVblTimer = nullptr;
    bool fVblScheduled = false;       // protected by fVblSleepLock; true while timer queued OR running
    bool fVblWanted = false;          // atomic, written under fGateLock: IOGraphics has the VBL interrupt switched on
    HdmiB::VblPhaseLock fVblLock;
    uint64_t fVblPollAbs = 0, fVblEarlyAbs = 0, fVblEdgeAbs = 0;
    uint32_t fVblVVis = 1080u, fVblVTot = 1125u;
    volatile bool fVblNeedResync = true;

    XeGfxHDMIHooks fHooks;
    uintptr_t fHdcpLimit = kIOFBHDCPLimit_NoHDCP20Type1;
    uint32_t fHooksInFlight = 0u;

    void fire(Irq &irq, bool trackPending = false, uint32_t expectedGen = 0u) {
        if (!fGateLock) return;
        IOLockLock(fGateLock);
        if (expectedGen && (irq.gen != expectedGen || !irq.pending)) {
            IOLockUnlock(fGateLock);
            return;
        }
        if (!irq.proc || !irq.enabled) {
            if (trackPending && irq.proc && !expectedGen) irq.pending = true;
            const bool kept = irq.pending;
            IOLockUnlock(fGateLock);
            if (&irq == &fConnect) note(kept ? HdmiB::HdmiEvent::NotifyPending : HdmiB::HdmiEvent::NotifyDropped);
            return;
        }
        irq.pending = false;
        Irq call = irq;
        if (call.target) call.target->retain();
        const IOThread self = IOThreadSelf();
        int slot = -1;
        for (unsigned i = 0; i < Irq::kMaxOwners; ++i) {
            if (!irq.owners[i]) { irq.owners[i] = self; slot = (int)i; break; }
        }
        ++irq.inFlight;
        IOLockUnlock(fGateLock);
        if (&irq == &fConnect) note(HdmiB::HdmiEvent::NotifySent);

        call.proc(call.target, call.ref);

        if (call.target) call.target->release();
        IOLockLock(fGateLock);
        if (slot >= 0) irq.owners[slot] = nullptr;
        if (irq.inFlight > 0u) --irq.inFlight;
        if (irq.inFlight == 0u) IOLockWakeup(fGateLock, (event_t)&fIrqDrainEvent, true);
        IOLockUnlock(fGateLock);
    }

    static bool irqOwnedBySelf(const Irq &irq, IOThread self) {
        for (unsigned i = 0; i < Irq::kMaxOwners; ++i)
            if (irq.owners[i] == self) return true;
        return false;
    }

    void publishTimingPropsLocked(const HdmiB::ModeTiming &m) {
        uint32_t t[13];
        HdmiB::fillNvrmTiming(m, t);
        if (OSData *d = OSData::withBytes(t, sizeof(t))) {
            setProperty("NVRMTiming", d);
            d->release();
        }
        const uint64_t fns = HdmiB::modeFrameNs(m);
        uint64_t waitUs = (fns / 1000ull) * 5ull / 4ull;
        if (waitUs < 5000ull) waitUs = 5000ull;
        if (waitUs > 60000ull) waitUs = 60000ull;
        setProperty("NVRMFlipWaitUs", waitUs, 64);
    }

    bool enterVblMmio() {
        IOLockLock(fPresentLock);
        const bool ok = fGate.online && !fGate.modeSwitching && !fGate.stopping && fGate.slotsReady && gRegs != nullptr;
        if (ok) ++fVblMmio;
        IOLockUnlock(fPresentLock);
        return ok;
    }

    void leaveVblMmio() {
        IOLockLock(fPresentLock);
        if (fVblMmio > 0u) --fVblMmio;
        if (fVblMmio == 0u && fGate.inFlight == 0u)
            IOLockWakeup(fPresentLock, (event_t)&fDrainEvent, true);
        IOLockUnlock(fPresentLock);
    }

    // VBL callback owns fVblScheduled until it either rearms itself while online/awake or exits cleanly when offline/sleeping/stopping.
    static void vblFire(thread_call_param_t p0, thread_call_param_t) {
        auto *me = static_cast<XeGfxHDMIFramebuffer *>(p0);
        uint64_t nextDl = 0;
        if (!me->fStopping && me->active() && me->vblWanted()) nextDl = me->vblTick();

        IOLockLock(me->fVblSleepLock);
        if (!me->fStopping && me->fVblTimer && me->active() && me->vblWanted()) {
            // The tick saw a mode switch or an offline head that is online now: ensureVblArmed may already have
            // run and left the re-arm to this callback, so poll instead of parking.
            if (!nextDl) clock_interval_to_deadline(2, kMillisecondScale, &nextDl);
            thread_call_enter_delayed(me->fVblTimer, nextDl);
        } else {
            me->fVblScheduled = false;
            IOLockWakeup(me->fVblSleepLock, (event_t)&me->fVblEvent, true);
        }
        IOLockUnlock(me->fVblSleepLock);
    }

    uint64_t vblTick() {
        if (fStopping || !active()) return 0;

        if (!enterVblMmio()) {
            fVblNeedResync = true;
            return 0; // offline / unplugged / sleeping: park VBL timer completely (zero background wakeups)
        }

        IOLockLock(fStateLock);
        const HdmiB::ModeTiming cur = fActiveMode;
        IOLockUnlock(fStateLock);

        const uint64_t periodNs = HdmiB::modeFrameNs(cur);
        uint64_t periodAbs = 0;
        nanoseconds_to_absolutetime(periodNs, &periodAbs);
        fVblVVis = cur.vActive;
        fVblVTot = cur.vTotal;

        uint64_t now = mach_absolute_time();
        uint32_t c = xr(0x71040u);
        uint32_t line = xr(0x71000u) & 0xfffffu;
        if (const uint32_t again = xr(0x71040u); again != c) {   // an edge between the two reads would cost one refresh
            c = again;
            line = xr(0x71000u) & 0xfffffu;
        }
        const bool busBad = (c == 0xffffffffu && xr(0x71008u) == 0xffffffffu);
        leaveVblMmio();

        if (busBad) {
            fVblNeedResync = true;
            if (!active() || fStopping) return 0;
            uint64_t dl = 0;
            clock_interval_to_deadline(50, kMillisecondScale, &dl);
            return dl;
        }

        if (__atomic_exchange_n(&fVblNeedResync, false, __ATOMIC_ACQ_REL) || fVblLock.periodAbs != periodAbs) {
            fVblLock.configure(periodAbs, c, line, fVblVVis, fVblVTot, now);
        }

        const uint64_t targetVbl = fVblLock.lastVblAbs + fVblLock.periodAbs;
        if (c == fVblLock.lastFrameCount && fVblSleepLock && fVblEdgeAbs &&
            targetVbl > fVblEdgeAbs + 200000ull && now + 200000ull < targetVbl - fVblEdgeAbs) {
            IOLockLock(fVblSleepLock);
            if (!fStopping && !fAbortFlip && active())
                IOLockSleepDeadline(fVblSleepLock, (event_t)&fVblEvent, targetVbl - fVblEdgeAbs, THREAD_UNINT);
            IOLockUnlock(fVblSleepLock);
            if (fStopping || !active()) return 0;
        }

        if (!enterVblMmio()) {
            fVblNeedResync = true;
            return 0;
        }

        c = xr(0x71040u);
        line = xr(0x71000u) & 0xfffffu;
        if (c == fVblLock.lastFrameCount && fVblVVis > 80u) {
            for (int k = 0; k < 120 && !fStopping && !fAbortFlip && c == fVblLock.lastFrameCount; ++k) {
                line = xr(0x71000u) & 0xfffffu;
                if (line >= fVblVVis) { c = xr(0x71040u); break; }
                const uint64_t remNs = XifbVbl::hwRemAbs(line, fVblVVis, fVblVTot, periodNs);
                if (!remNs || remNs > XifbVbl::kStage1ThreshNs) break;
                IODelay(remNs > XifbVbl::kStage2ThreshNs ? 50 : 12);
                c = xr(0x71040u);
            }
            line = xr(0x71000u) & 0xfffffu;
        }
        const bool busBad2 = (c == 0xffffffffu && xr(0x71008u) == 0xffffffffu);
        leaveVblMmio();

        if (fStopping || !active()) return 0;

        now = mach_absolute_time();
        bool synth = false;
        if (!busBad2 && !fAbortFlip && fVblLock.tick(c, line, fVblVVis, fVblVTot, now, synth)) {
            if (active()) fire(fVbl);
        }
        return fVblLock.nextWakeAbs(now, fVblEarlyAbs, fVblPollAbs);
    }

    void wakeVblThread() {
        if (!fVblSleepLock) return;
        IOLockLock(fVblSleepLock);
        IOLockWakeup(fVblSleepLock, (event_t)&fVblEvent, true);
        IOLockUnlock(fVblSleepLock);
    }

    void stopVblNow() {
        if (!fVblSleepLock) return;
        IOLockLock(fVblSleepLock);
        if (fVblTimer && thread_call_cancel(fVblTimer))
            fVblScheduled = false;
        IOLockWakeup(fVblSleepLock, (event_t)&fVblEvent, true);
        IOLockUnlock(fVblSleepLock);
    }

    // IOGraphics throttles the VBL interrupt: it switches it on for one refresh every 5 s (kVBLThrottleTimeMS).
    // handleVBL() takes the time of the call as the phase for the next 5 s, so after switching on the lock starts again
    // from the hardware and the first call is the next real edge, as on pipe A. Order: wanted before ensureVblArmed().
    bool vblWanted() const { return __atomic_load_n(&fVblWanted, __ATOMIC_ACQUIRE); }
    void setVblWantedLocked(bool on) {
        if (on && !fVblWanted) __atomic_store_n(&fVblNeedResync, true, __ATOMIC_RELEASE);
        __atomic_store_n(&fVblWanted, on, __ATOMIC_RELEASE);
    }

    void ensureVblArmed() {
        if (!fVblSleepLock || !fVblTimer) return;
        IOLockLock(fVblSleepLock);
        if (!fStopping && active() && vblWanted()) {
            if (!fVblScheduled) {
                uint64_t d = 0;
                clock_interval_to_deadline(2, kMillisecondScale, &d);
                fVblScheduled = true;
                thread_call_enter_delayed(fVblTimer, d);
            } else {
                IOLockWakeup(fVblSleepLock, (event_t)&fVblEvent, true);
            }
        }
        IOLockUnlock(fVblSleepLock);
    }

    void armVbl() {
        nanoseconds_to_absolutetime(80000ull, &fVblPollAbs);
        nanoseconds_to_absolutetime(2200000ull, &fVblEarlyAbs);
        nanoseconds_to_absolutetime(1200000ull, &fVblEdgeAbs);
        // Allocate timer lazily armed only when HDMI goes online (markOnlineGate); stays idle when unplugged/sleeping.
        fVblTimer = thread_call_allocate_with_options(vblFire, this, THREAD_CALL_PRIORITY_HIGH, THREAD_CALL_OPTIONS_ONCE);
    }

    struct ModeListUpdate {
        const uint8_t *edid;
        unsigned edidLen;
        const HdmiB::ModeTiming *modes;
        unsigned modeCount;
        unsigned activeIdx;
        bool clearEdid;
        uint64_t seq;
    };

    static IOReturn applyModeListOnWorkLoop(OSObject *owner, void *arg0, void *, void *, void *) {
        auto *me = static_cast<XeGfxHDMIFramebuffer *>(owner);
        auto *u = static_cast<const ModeListUpdate *>(arg0);
        IOLockLock(me->fStateLock);
        if (u->seq && u->seq < me->fPublishedSeq) {
            IOLockUnlock(me->fStateLock);
            return kIOReturnAborted;
        }
        if (u->seq) me->fPublishedSeq = u->seq;
        if (u->clearEdid) {
            me->fEdidLen = 0u;
            bzero(me->fEdid, sizeof(me->fEdid));
            me->fModes[0] = HdmiB::default1080p60();
            me->fModeCount = 1u;
            me->fCurModeIdx = 0u;
            me->fActiveMode = me->fModes[0];
        } else {
            if (u->edid && u->edidLen > 0u && u->edidLen <= HdmiB::kMaxEdidBytes) {
                bcopy(u->edid, me->fEdid, u->edidLen);
                me->fEdidLen = u->edidLen;
            }
            if (u->modes && u->modeCount > 0u) {
                unsigned cnt = u->modeCount > HdmiB::kMaxModes ? HdmiB::kMaxModes : u->modeCount;
                for (unsigned i = 0; i < cnt; ++i) me->fModes[i] = u->modes[i];
                me->fModeCount = cnt;
                me->fCurModeIdx = u->activeIdx < cnt ? u->activeIdx : 0u;
                me->fActiveMode = me->fModes[me->fCurModeIdx];
            }
        }
        if (me->fHdrEnabled) {
            IODisplayTimingRangeV2 range;
            auto caps = HdmiB::parseSinkCaps(me->fEdid, me->fEdidLen);
            bool twins = fillHdrRange(range, caps, me->fModes, me->fModeCount) &&
                         me->setProperty(kIOFBTimingRangeKey, &range, sizeof(range));
            if (!twins && me->fTwins) me->removeProperty(kIOFBTimingRangeKey);
            me->fTwins = twins;
        }
        me->publishTimingPropsLocked(me->fActiveMode);
        IOLockUnlock(me->fStateLock);
        return kIOReturnSuccess;
    }

    bool invokeModeSwitch(unsigned idx, const HdmiB::ModeTiming &target) {
        if (!fHdrEnabled && idx == currentModeIdx()) return true;
        if (!fHooksLock) return false;
        IOLockLock(fHooksLock);
        auto fn = fHooks.onModeSwitch;
        void *ctx = fHooks.ctx;
        if (!fn) { IOLockUnlock(fHooksLock); return false; }
        ++fHooksInFlight;
        IOLockUnlock(fHooksLock);

        bool ok = fHdrEnabled ? switchHdr(ctx, idx, target) : fn(ctx, idx, target);
        note(HdmiB::HdmiEvent::ModeSwitch, idx, ok);

        IOLockLock(fHooksLock);
        if (fHooksInFlight > 0u) --fHooksInFlight;
        if (fHooksInFlight == 0u) IOLockWakeup(fHooksLock, (event_t)&fHooksDrainEvent, true);
        IOLockUnlock(fHooksLock);
        return ok;
    }

    void invokePowerChange(bool powerOn, bool systemSleep) {
        if (!fHooksLock) return;
        IOLockLock(fHooksLock);
        auto fn = fHooks.onPowerChange;
        void *ctx = fHooks.ctx;
        if (!fn) { IOLockUnlock(fHooksLock); return; }
        ++fHooksInFlight;
        IOLockUnlock(fHooksLock);

        fn(ctx, powerOn, systemSleep);

        IOLockLock(fHooksLock);
        if (fHooksInFlight > 0u) --fHooksInFlight;
        if (fHooksInFlight == 0u) IOLockWakeup(fHooksLock, (event_t)&fHooksDrainEvent, true);
        IOLockUnlock(fHooksLock);
    }

public:
    // hwLock held, nothing in flight, the slot is not on the screen.
    bool clearSlot(unsigned slot) {
        if (slot >= 2u) return false;
        IOLockLock(fStateLock);
        void *p = fSlotMap[slot] && fSlotMap[slot]->getLength() >= fSlotBytes ? (void *)fSlotMap[slot]->getVirtualAddress() : nullptr;
        if (p) {
            bzero(p, fSlotBytes);
            XifbCache::flushRange(p, fSlotBytes);
        }
        IOLockUnlock(fStateLock);
        return p != nullptr;
    }

    // Any thread, with any lock of this driver held. Returns false for a retry that was only counted.
    bool noteEvent(HdmiB::HdmiEvent ev, uint8_t state, uint32_t a, uint32_t b, uint32_t c) {
        if (!fEventLock) return false;
        uint64_t ns = 0;
        absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
        IOLockLock(fEventLock);
        fEventState = state;
        const bool added = fEvents.add((uint32_t)(ns / 1000000u), ev, state, a, b, c);
        IOLockUnlock(fEventLock);
        return added;
    }

    bool note(HdmiB::HdmiEvent ev, uint32_t a = 0u, uint32_t b = 0u, uint32_t c = 0u) {
        return noteEvent(ev, fEventState, a, b, c);
    }

    // setProperty() allocates, so only the monitor thread calls this, with no lock held.
    void publishEvents() {
        if (!fEventLock) return;
        uint32_t buf[HdmiB::HdmiEventLog::kBytes / 4u];
        uint64_t ns = 0;
        IOLockLock(fEventLock);
        if (!fEvents.dirty) { IOLockUnlock(fEventLock); return; }
        absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
        const unsigned bytes = fEvents.write(buf, (uint32_t)(ns / 1000000u));
        IOLockUnlock(fEventLock);
        setProperty("XIFBHDMIEvents", buf, bytes);
    }

    void setHooks(const XeGfxHDMIHooks &h) {
        if (fHooksLock) {
            IOLockLock(fHooksLock);
            fHooks = h;
            IOLockUnlock(fHooksLock);
        } else {
            fHooks = h;
        }
    }

    // Clears hooks and waits for all active manager callbacks to finish before manager teardown.
    void clearHooksAndDrain() {
        if (!fHooksLock) { fHooks = {}; return; }
        IOLockLock(fHooksLock);
        fHooks = {};
        while (fHooksInFlight > 0u) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            IOLockSleepDeadline(fHooksLock, (event_t)&fHooksDrainEvent, dl, THREAD_UNINT);
        }
        IOLockUnlock(fHooksLock);
    }

    IOBufferMemoryDescriptor *baseMemory() const { return fBaseMem; }
    IOMemoryMap *baseMap() const { return fBaseMap; }
    IOPhysicalAddress basePhys() const { return fBasePhys; }
    uint32_t baseBytes() const { return fBaseCapacity; }

    bool active() const {
        return __atomic_load_n(&fOnlineAtomic, __ATOMIC_ACQUIRE) != 0u && !fStopping;
    }

    void notifyConnect() {
        if (fStopping) return;
        fNotice.sent(eventMs());
        fire(fConnect, true);
    }

    // Monitor thread, awake, no lock held.
    void repeatNotice() {
        if (fStopping || !fGateLock) return;
        IOLockLock(fGateLock);
        const bool listening = fConnect.proc && fConnect.enabled;
        IOLockUnlock(fGateLock);
        if (!fNotice.again(eventMs(), listening)) return;
        note(HdmiB::HdmiEvent::NotifyAgain, fNotice.tries);
        fire(fConnect, true);
    }

    static uint64_t eventMs() {
        uint64_t ns = 0;
        absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
        return ns / 1000000u;
    }

    // Publish mode list / EDID strictly serialized on IOFramebuffer's workloop (call OUTSIDE hwLock!).
    // Rejects stale updates whose seq < fPublishedSeq so older online/offline tasks cannot overwrite newer state.
    bool publishModeListSerialized(const uint8_t *edid, unsigned edidLen,
                                   const HdmiB::ModeTiming *modes, unsigned modeCount,
                                   unsigned activeIdx, bool clearEdid, uint64_t seq = 0u) {
        ModeListUpdate u = {edid, edidLen, modes, modeCount, activeIdx, clearEdid, seq};
        IOReturn r = kIOReturnSuccess;
        if (IOWorkLoop *wl = getWorkLoop()) {
            r = wl->runAction(applyModeListOnWorkLoop, this, &u);
        } else {
            r = applyModeListOnWorkLoop(this, &u, nullptr, nullptr, nullptr);
        }
        return r == kIOReturnSuccess;
    }

    // Drain both in-flight presents and VBL MMIO readers before touching hardware or unmapping slots.
    // Returns true ONLY when inFlight == 0 && fVblMmio == 0. On false the caller keeps the surfaces until presentsDone().
    bool beginOfflineDrain() {
        if (!fPresentLock) return true;
        IOLockLock(fPresentLock);
        fAbortFlip = true;
        fGate.bumpGenerationOffline();
        fGate.modeSwitching = false;
        __atomic_store_n(&fOnlineAtomic, 0u, __ATOMIC_RELEASE);
        for (unsigned i = 0; i < 120u && (fGate.inFlight > 0u || fVblMmio > 0u); ++i) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            IOLockSleepDeadline(fPresentLock, (event_t)&fDrainEvent, dl, THREAD_UNINT);
        }
        const bool drained = (fGate.inFlight == 0u && fVblMmio == 0u);
        IOLockUnlock(fPresentLock);
        stopVblNow();
        return drained;
    }

    bool presentsDone() {
        if (!fPresentLock) return true;
        IOLockLock(fPresentLock);
        const bool d = fGate.inFlight == 0u && fVblMmio == 0u;
        IOLockUnlock(fPresentLock);
        return d;
    }

    // Releases active slot refs and marks XIFBOnline=false (safe to call under hwLock; caller publishes mode list on workloop outside hwLock).
    void finishOfflineSlots() {
        if (fPresentLock) {
            IOLockLock(fPresentLock);
            fAbortFlip = true;
            fGate.bumpGenerationOffline();
            fGate.modeSwitching = false;
            __atomic_store_n(&fOnlineAtomic, 0u, __ATOMIC_RELEASE);
            IOLockUnlock(fPresentLock);
        }
        stopVblNow();
        setProperty("XIFBOnline", kOSBooleanFalse);
        setProperty("XIFBHDMIAudioReady", kOSBooleanFalse);

        IOLockLock(fStateLock);
        for (unsigned i = 0; i < 2u; ++i) {
            OSSafeReleaseNULL(fSlotMap[i]);
            OSSafeReleaseNULL(fSlotMem[i]);
        }
        fSlotBytes = 0u;
        if (fHdrShown) showHdrLocked(false);
        IOLockUnlock(fStateLock);
    }

    // relink: WindowServer hears nothing and never sends a frame twice. The one in flight still reaches the display, the next one waits.
    bool beginModeSwitchDrain(bool relink = false) {
        if (!fPresentLock) return true;
        IOLockLock(fPresentLock);
        fGate.relinking = relink;
        for (unsigned i = 0; i < 120u && relink && fGate.inFlight > 0u; ++i) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            IOLockSleepDeadline(fPresentLock, (event_t)&fDrainEvent, dl, THREAD_UNINT);
        }
        if (relink && fGate.inFlight > 0u) {   // the caller gives up and cancels, the frame goes on
            IOLockUnlock(fPresentLock);
            return false;
        }
        fAbortFlip = true;
        fGate.modeSwitching = true;
        // A claimed flip may already be armed. Keep its latch fence until bindActiveSlots replaces the link.
        if (fGate.committing && fGate.activeGen == fGate.generation) ++fGate.activeGen;
        ++fGate.generation;
        for (unsigned i = 0; i < 120u && (fGate.inFlight > 0u || fVblMmio > 0u); ++i) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            IOLockSleepDeadline(fPresentLock, (event_t)&fDrainEvent, dl, THREAD_UNINT);
        }
        const bool drained = (fGate.inFlight == 0u && fVblMmio == 0u);
        IOLockUnlock(fPresentLock);
        setProperty("XIFBHDMIAudioReady", kOSBooleanFalse);
        wakeVblThread();
        return drained;
    }

    // A relink or a mode switch gives up when a frame is still in flight: the output goes on as it was.
    void cancelModeSwitch(bool audioReady) {
        IOLockLock(fPresentLock);
        fAbortFlip = false;
        fGate.modeSwitching = fGate.relinking = false;
        IOLockUnlock(fPresentLock);
        fVblNeedResync = true;
        setAudioReady(audioReady);
        ensureVblArmed();
    }

    // Bind new active double-buffer slots & active geometry under hwLock; call publishModeListSerialized + setOnlineAfterPublish outside hwLock.
    void bindActiveSlots(const HdmiB::ModeTiming &activeMode,
                         IOBufferMemoryDescriptor *s0Mem, IOMemoryMap *s0Map,
                         IOBufferMemoryDescriptor *s1Mem, IOMemoryMap *s1Map,
                         uint32_t slotBytes) {
        // Only a new link supersedes a pending latch. A cancelled relink still needs it.
        IOLockLock(fPresentLock);
        fGate.pendingFlip = false;
        IOLockUnlock(fPresentLock);
        IOLockLock(fStateLock);
        for (unsigned i = 0; i < 2u; ++i) {
            OSSafeReleaseNULL(fSlotMap[i]);
            OSSafeReleaseNULL(fSlotMem[i]);
        }
        if (s0Mem) s0Mem->retain();
        if (s0Map) s0Map->retain();
        if (s1Mem) s1Mem->retain();
        if (s1Map) s1Map->retain();
        fSlotMem[0] = s0Mem; fSlotMap[0] = s0Map;
        fSlotMem[1] = s1Mem; fSlotMap[1] = s1Map;
        fSlotBytes = slotBytes;
        fActiveMode = activeMode;
        if (fHdrEnabled) {
            restoreHdrLocked(activeMode);
            if (fHdrRequest == ~0u) checkHdrLocked();   // else switchHdr() looks at the result
        }
        publishTimingPropsLocked(activeMode);
        IOLockUnlock(fStateLock);
    }

    void setAudioReady(bool ready) {
        setProperty("XIFBHDMIAudioReady", ready ? kOSBooleanTrue : kOSBooleanFalse);
    }

    void markOnlineGate(unsigned curModeIdx, bool audioReady = false) {
        IOLockLock(fStateLock);
        if (curModeIdx < fModeCount) {
            // setDisplayMode() may have picked another mode while the output was still offline
            fCurModeIdx = curModeIdx;
            fActiveMode = fModes[curModeIdx];
            publishTimingPropsLocked(fActiveMode);
        }
        // still under fStateLock: setDisplayMode() must not find the output offline after the mode was set above
        IOLockLock(fPresentLock);
        fAbortFlip = false;
        fGate.modeSwitching = false;
        fGate.markOnline();
        __atomic_store_n(&fOnlineAtomic, 1u, __ATOMIC_RELEASE);
        IOLockUnlock(fPresentLock);
        IOLockUnlock(fStateLock);

        fVblNeedResync = true;
        setProperty("XIFBOnline", kOSBooleanTrue);
        setAudioReady(audioReady);
        ensureVblArmed();
    }

    bool copyModeAt(unsigned idx, HdmiB::ModeTiming &out) {
        IOLockLock(fStateLock);
        const bool twin = idx >= HdmiB::kHdrOffset;
        if (twin) idx -= HdmiB::kHdrOffset;
        bool ok = idx < fModeCount && (!twin || fTwins);
        if (ok) {
            out = fModes[idx];
            if (twin) out.preferred = 0;
        }
        IOLockUnlock(fStateLock);
        return ok;
    }

    unsigned currentModeIdx() {
        IOLockLock(fStateLock);
        unsigned idx = fCurModeIdx;
        IOLockUnlock(fStateLock);
        return idx;
    }

    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
    void free() override;

    // Called by IOFramebuffer::open(), as IONDRVFramebuffer does it. IOGraphics carries out a power change only for a
    // head that open() has filed with its controller. Registered in start(), the first change waited for WindowServer to
    // finish starting; one that died at every start left it waiting, and IOKit panicked after 45 s (2026-12-27).
    IOReturn enableController() override {
        // Standard 3-state table matching IONDRVFramebuffer::initForPM (0=OFF, 1=DOZE/CLAMPED, 2=ON).
        // Never include kIOPMPreventSystemSleep (0x10).
        static IOPMPowerState states[3] = {
            {kIOPMPowerStateVersion1, 0,                 0,            0,            0, 0, 0, 0, 0, 0, 0, 0},
            {kIOPMPowerStateVersion1, 0,                 0,            kIOPMPowerOn, 0, 0, 0, 0, 0, 0, 0, 0},
            {kIOPMPowerStateVersion1, kIOPMDeviceUsable, kIOPMPowerOn, kIOPMPowerOn, 0, 0, 0, 0, 0, 0, 0, 0}
        };
        const IOReturn r = registerPowerDriver(this, states, 3);
        note(HdmiB::HdmiEvent::Open, (uint32_t)r);
        return r;
    }

    bool hasDDCConnect(IOIndex ci) override {
        if (ci != 0) return false;
        IOLockLock(fStateLock);
        bool ok = active() && fEdidLen >= 128u;
        IOLockUnlock(fStateLock);
        return ok;
    }

    IOReturn getDDCBlock(IOIndex ci, UInt32 block, IOSelect type, IOOptionBits, UInt8 *dst, IOByteCount *size) override {
        if (!size || type != kIODDCBlockTypeEDID) return kIOReturnUnsupported;
        IOLockLock(fStateLock);
        if (ci != 0 || !active() || fEdidLen < 128u) {
            IOLockUnlock(fStateLock);
            return kIOReturnUnsupported;
        }
        unsigned n = HdmiB::readExternal(fEdid, fEdidLen, ci, block, dst, *size);
        IOLockUnlock(fStateLock);
        if (!n) return kIOReturnBadArgument;
        *size = n;
        return kIOReturnSuccess;
    }

    bool isConsoleDevice() override { return false; }
    IODeviceMemory *getApertureRange(IOPixelAperture aperture) override;
    const char *getPixelFormats() override {
        IOLockLock(fStateLock);
        const bool twins = fTwins;
        IOLockUnlock(fStateLock);
        return twins ? IO32BitDirectPixels "\0" kIO30BitDirectPixels "\0" : IO32BitDirectPixels "\0";
    }

    IOItemCount getDisplayModeCount() override {
        IOLockLock(fStateLock);
        IOItemCount n = fModeCount ? fModeCount : 1u;
        if (fTwins) n *= 2;
        IOLockUnlock(fStateLock);
        return n;
    }

    IOReturn getDisplayModes(IODisplayModeID *modes) override {
        if (!modes) return kIOReturnBadArgument;
        IOLockLock(fStateLock);
        unsigned n = fModeCount ? fModeCount : 1u;
        for (unsigned i = 0; i < n; ++i) {
            modes[i] = (IODisplayModeID)(i + 1u);
            if (fTwins) modes[n + i] = (IODisplayModeID)(i + 1u + HdmiB::kHdrOffset);
        }
        IOLockUnlock(fStateLock);
        return kIOReturnSuccess;
    }

    IOReturn getInformationForDisplayMode(IODisplayModeID mode, IODisplayModeInformation *info) override;
    UInt64 getPixelFormatsForDisplayMode(IODisplayModeID, IOIndex) override { return 0; }
    IOReturn getPixelInformation(IODisplayModeID mode, IOIndex depth, IOPixelAperture aperture, IOPixelInformation *pi) override;

    IOReturn getCurrentDisplayMode(IODisplayModeID *mode, IOIndex *depth) override {
        IOLockLock(fStateLock);
        if (mode) *mode = (IODisplayModeID)(fCurModeIdx + 1u + (fHdrShown && fTwins ? HdmiB::kHdrOffset : 0u));
        if (depth) *depth = 0;
        // Only WindowServer reads this from outside the kernel. If it finds the mode it wants it sets none: this answer tells it the curve.
        if (fHdrEnabled && current_task() != kernel_task) fHdrTold = fHdrShown;
        IOLockUnlock(fStateLock);
        return kIOReturnSuccess;
    }

    IOReturn getStartupDisplayMode(IODisplayModeID *mode, IOIndex *depth) override {
        return getCurrentDisplayMode(mode, depth);
    }

    IOReturn getTimingInfoForDisplayMode(IODisplayModeID mode, IOTimingInformation *info) override {
        if (!info || mode < 1) return kIOReturnUnsupportedMode;
        HdmiB::ModeTiming m;
        if (!copyModeAt((unsigned)(mode - 1), m)) return kIOReturnUnsupportedMode;
        bzero(info, sizeof(*info));
        info->appleTimingID = kIOTimingIDInvalid;
        IODetailedTimingInformationV2 &d = info->detailedInfo.v2;
        d.pixelClock = d.minPixelClock = d.maxPixelClock = (UInt64)m.pclkKhz * 1000ull;
        d.horizontalActive = m.hActive;
        d.horizontalBlanking = m.hTotal - m.hActive;
        d.horizontalSyncOffset = m.hSyncStart - m.hActive;
        d.horizontalSyncPulseWidth = m.hSyncEnd - m.hSyncStart;
        d.verticalActive = m.vActive;
        d.verticalBlanking = m.vTotal - m.vActive;
        d.verticalSyncOffset = m.vSyncStart - m.vActive;
        d.verticalSyncPulseWidth = m.vSyncEnd - m.vSyncStart;
        d.horizontalSyncConfig = m.hSyncPos ? 1u : 0u;
        d.verticalSyncConfig = m.vSyncPos ? 1u : 0u;
        d.numLinks = 1u;
        if ((unsigned)mode > HdmiB::kHdrOffset) {
            d.pixelEncoding = kIOPixelEncodingRGB444;
            d.bitsPerColorComponent = kIOBitsPerColorComponent10;
            d.colorimetry = kIOColorimetryBT2020;
            d.dynamicRange = kIODynamicRangeHDR10;
        }
        info->flags = kIODetailedTimingValid;
        return kIOReturnSuccess;
    }

    IOReturn setDisplayMode(IODisplayModeID mode, IOIndex depth) override {
        if (depth != 0 || mode < 1) return kIOReturnUnsupported;
        const unsigned idx = (unsigned)(mode - 1);
        HdmiB::ModeTiming target;
        if (!copyModeAt(idx, target)) return kIOReturnUnsupported;
        IOLockLock(fStateLock);
        const bool offline = !active();
        if (offline && idx >= fModeCount) {
            IOLockUnlock(fStateLock);
            return kIOReturnUnsupported;
        }
        if (offline) {
            fCurModeIdx = idx;
            fActiveMode = fModes[fCurModeIdx];
            publishTimingPropsLocked(fActiveMode);
            fHdrTold = fResumeHdr = false;   // offline modes are SDR only
        }
        IOLockUnlock(fStateLock);
        if (offline) return kIOReturnSuccess;
        return invokeModeSwitch(idx, target) ? kIOReturnSuccess : kIOReturnError;
    }

    IOItemCount getConnectionCount() override { return 1; }
    IOReturn callPlatformFunction(const OSSymbol *fn, bool wait, void *p1, void *p2, void *p3, void *p4) override;

    IOReturn registerForInterruptType(IOSelect type, IOFBInterruptProc proc, OSObject *target, void *ref, void **iref) override {
        Irq *irq = (type == kIOFBVBLInterruptType) ? &fVbl : (type == kIOFBConnectInterruptType ? &fConnect : nullptr);
        if (!irq || !proc || !iref) return kIOReturnUnsupported;
        IOLockLock(fGateLock);
        bool busy = irq->proc != nullptr;
        if (!busy) {
            irq->proc = proc;
            irq->target = target;
            irq->ref = ref;
            irq->enabled = true;
            if (irq == &fVbl) setVblWantedLocked(true);
            irq->pending = false;
            ++irq->gen;
            *iref = irq;
        }
        IOLockUnlock(fGateLock);
        if (!busy && irq == &fVbl) ensureVblArmed();
        const IOReturn r = busy ? kIOReturnBusy : kIOReturnSuccess;
        if (irq == &fConnect) {
            fNotice.seen();   // IOFramebuffer::open() registers first and reads the connection state after that
            note(HdmiB::HdmiEvent::IrqRegister, (uint32_t)r);
        }
        return r;
    }

    IOReturn unregisterInterrupt(void *p) override {
        if (p != &fVbl && p != &fConnect) return kIOReturnBadArgument;
        Irq *irq = static_cast<Irq *>(p);
        IOLockLock(fGateLock);
        irq->proc = nullptr;
        irq->target = nullptr;
        irq->ref = nullptr;
        irq->enabled = false;
        if (irq == &fVbl) setVblWantedLocked(false);
        irq->pending = false;
        ++irq->gen;
        const IOThread self = IOThreadSelf();
        // Wait until all external in-flight callbacks exit (skip only if self-unregistering recursively).
        while (irq->inFlight > 0u && !irqOwnedBySelf(*irq, self)) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            IOLockSleepDeadline(fGateLock, (event_t)&fIrqDrainEvent, dl, THREAD_UNINT);
        }
        IOLockUnlock(fGateLock);
        if (p == &fConnect) note(HdmiB::HdmiEvent::IrqUnregister);
        return kIOReturnSuccess;
    }

    IOReturn setInterruptState(void *p, UInt32 state) override {
        if (p != &fVbl && p != &fConnect) return kIOReturnBadArgument;
        uint32_t replayGen = 0u;
        IOLockLock(fGateLock);
        Irq *irq = static_cast<Irq *>(p);
        irq->enabled = state != 0;
        const bool vblOn = irq == &fVbl && irq->enabled && irq->proc;
        if (irq == &fVbl) setVblWantedLocked(vblOn);
        if (p == &fConnect && irq->enabled && irq->pending && !fStopping) {
            replayGen = irq->gen;
        }
        IOLockUnlock(fGateLock);
        if (vblOn) ensureVblArmed();
        if (p == &fConnect) note(HdmiB::HdmiEvent::IrqEnable, state, replayGen != 0u);
        if (replayGen) fire(fConnect, false, replayGen);
        return kIOReturnSuccess;
    }

    IOReturn setGammaTable(UInt32, UInt32, UInt32, void *) override { return kIOReturnSuccess; }
    IOReturn setGammaTable(UInt32, UInt32, UInt32, void *, bool) override { return kIOReturnSuccess; }
    IOReturn setCLUTWithEntries(IOColorEntry *, UInt32, UInt32, IOOptionBits) override { return kIOReturnSuccess; }
    IOReturn setApertureEnable(IOPixelAperture, IOOptionBits) override { return kIOReturnSuccess; }
    IOReturn setStartupDisplayMode(IODisplayModeID, IOIndex) override { return kIOReturnSuccess; }

    // Let IOFramebuffer::setPowerState() drive IOFramebuffer::systemWork() on controller->fWorkLoop,
    // which invokes setAttribute('pwrs') -> IOFramebuffer::setAttribute('pwrs') -> setAttribute('powr', ordinal).
    // NEVER call IOFramebuffer::setAttribute(kIOPowerAttribute, value) here: it tail-calls setAttributeExt(),
    // which panics ("framebuffer gated?") when controller->fWorkLoop is held without gIOFBGlobalWorkLoop!
    // The events mirror Apple's IONDRVFramebuffer; see planHdmiPowerChange().
    XifbWake::HdmiPowerState fPowerState = {};

    IOReturn setAttribute(IOSelect attribute, uintptr_t value) override {
        if (attribute == kIOFBHDRMetaDataAttribute && fHdrEnabled) return setHdrMetadata(value);
        if (attribute == kIOFBLimitHDCPAttribute) {
            if (value & ~0x7ull) return kIOReturnBadArgument;
            if (!fStateLock || !fHooksLock) return kIOReturnNotReady;
            IOLockLock(fStateLock);
            fHdcpLimit = value;
            IOLockUnlock(fStateLock);
            IOLockLock(fHooksLock);
            if (fHooks.onHdcpLimitChange) fHooks.onHdcpLimitChange(fHooks.ctx);
            IOLockUnlock(fHooksLock);
            return kIOReturnSuccess;
        }
        if (attribute == kIOPowerAttribute) {
            const XifbWake::HdmiPowerPlan plan = XifbWake::planHdmiPowerChange(fPowerState, (uint32_t)value);
            note(HdmiB::HdmiEvent::Power, (uint32_t)value);
            if (plan.notifyWillPowerOff) handleEvent(kIOFBNotifyWillPowerOff);
            if (plan.notifyWillPowerOn) handleEvent(kIOFBNotifyWillPowerOn);
            if (plan.callPowerChange) invokePowerChange(plan.powerOn, plan.systemSleep);
            if (plan.notifyDidWake) handleEvent(kIOFBNotifyDidWake, (void *)1);
            if (plan.notifyDidPowerOff) handleEvent(kIOFBNotifyDidPowerOff);
            if (plan.notifyDidPowerOn) handleEvent(kIOFBNotifyDidPowerOn);
            return kIOReturnSuccess;
        }
        return IOFramebuffer::setAttribute(attribute, value);
    }

    IOReturn setAttributeForConnection(IOIndex idx, IOSelect attribute, uintptr_t value) override {
        switch (attribute) {
        case kConnectionPower: case kConnectionColorModesSupported: case kConnectionColorDepthsSupported:
        case kConnectionControllerColorDepth: case kConnectionControllerDepthsSupported: case kConnectionColorMode:
        case kConnectionDisplayFlags: case kConnectionFlags:
            return kIOReturnSuccess;
        default: return IOFramebuffer::setAttributeForConnection(idx, attribute, value);
        }
    }

    IOReturn connectFlags(IOIndex, IODisplayModeID mode, IOOptionBits *flags) override {
        if (!flags) return kIOReturnBadArgument;
        HdmiB::ModeTiming m;
        if (mode < 1 || !copyModeAt((unsigned)(mode - 1), m)) return kIOReturnUnsupportedMode;
        *flags = kDisplayModeValidFlag | kDisplayModeSafeFlag | (m.preferred ? kDisplayModeDefaultFlag : 0u);
        return kIOReturnSuccess;
    }

    IODeviceMemory *getVRAMRange() override { return getApertureRange(kIOFBSystemAperture); }

    IOReturn getAttribute(IOSelect attribute, uintptr_t *value) override {
        if (attribute == kIOFBLimitHDCPAttribute) {
            if (!value) return kIOReturnBadArgument;
            if (!fStateLock) return kIOReturnNotReady;
            IOLockLock(fStateLock);
            *value = fHdcpLimit;
            IOLockUnlock(fStateLock);
            return kIOReturnSuccess;
        }
        // IOGraphics-600 IOFramebuffer::open() stores err = getAttribute(kIOHardwareCursorAttribute)
        // and does not reset err on its offline else-branch; returning kIOReturnUnsupported causes
        // newUserClient() to fail with kIOReturnNoResources (0xe00002be) when booted unplugged.
        if (attribute == kIOHardwareCursorAttribute) { if (value) *value = 0; return kIOReturnSuccess; }
        if (attribute == kIOWindowServerActiveAttribute) { if (value) *value = 1; return kIOReturnSuccess; }
        return IOFramebuffer::getAttribute(attribute, value);
    }

    IOReturn getAttributeForConnection(IOIndex idx, IOSelect attr, uintptr_t *value) override;
};

OSDefineMetaClassAndStructors(XeGfxHDMIFramebuffer, IOFramebuffer)

bool XeGfxHDMIFramebuffer::start(IOService *provider) {
    if (!provider) return false;
    fGateLock = IOLockAlloc();
    fStateLock = IOLockAlloc();
    fPresentLock = IOLockAlloc();
    fVblSleepLock = IOLockAlloc();
    fHooksLock = IOLockAlloc();
    fEventLock = IOLockAlloc();   // may fail: then nothing is recorded
    if (!fGateLock || !fStateLock || !fPresentLock || !fVblSleepLock || !fHooksLock) return false;

    // Allocate immutable contiguous aperture at boot: prefer 32 MiB (covers 4K30), fallback 16 MiB (1440p) or 8.29 MiB (1080p).
    // Every mode advertised via EDID is filtered to modeFrameBytes <= fBaseCapacity so aperture & pixel geometry always match!
    const uint32_t trySizes[] = {kMaxBaseBytes, kMidBaseBytes, kMinBaseBytes};
    for (uint32_t sz : trySizes) {
        IOBufferMemoryDescriptor *m = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(
            kernel_task, kIODirectionInOut | kIOMemoryPhysicallyContiguous | kIOMemoryKernelUserShared,
            sz, 0x7ffffff000ull);
        if (!m) continue;
        if (m->prepare() != kIOReturnSuccess) { m->release(); continue; }
        // Map WB (kIOMapDefaultCache) matching XNU physmap (zero PAT WC/WB alias) and drain via CLWB+SFENCE.
        IOMemoryMap *mp = m->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapDefaultCache);
        IOByteCount segLen = 0;
        IOPhysicalAddress pa = m->getPhysicalSegment(0, &segLen, kIOMemoryMapperNone);
        if (mp && mp->getLength() >= sz && mp->getVirtualAddress() && pa && segLen >= sz && !(pa & 4095u)) {
            fBaseMem = m;
            fBaseMap = mp;
            fBasePhys = pa;
            fBaseCapacity = sz;
            break;
        }
        OSSafeReleaseNULL(mp);
        m->complete();
        m->release();
    }
    if (!fBaseMem || !fBaseMap || !fBasePhys || fBaseCapacity < kMinBaseBytes) return false;
    bzero((void *)fBaseMap->getVirtualAddress(), fBaseCapacity);
    XifbCache::flushRange((void *)fBaseMap->getVirtualAddress(), fBaseCapacity);

    fModes[0] = HdmiB::default1080p60();
    fActiveMode = fModes[0];
    fModeCount = 1u;
    fCurModeIdx = 0u;

    // Everything that can fail comes before IOFramebuffer::start: undoing that call (IOFramebuffer::stop) takes the
    // controller shared with the panel off IOGraphics' list, and the panel's next power change panics after 45 s.
    armVbl();
    if (!fVblTimer) return false;

    // 25G342: IOFramebuffer::start calls copyController(1) using IOFBDependentID/Index during init.
    if (!setProperty("IOFBDependentID", provider->getRegistryEntryID(), 64) ||
        !setProperty("IOFBDependentIndex", 1ull, 32) ||
        !setProperty("XIFBHDMIOutput", kOSBooleanTrue) ||
        !setProperty("XIFBOnline", kOSBooleanFalse) ||
        !setProperty("XIFBHDMIAudioReady", kOSBooleanFalse) ||
        !IOFramebuffer::start(provider))
        return false;

    // No way back from here: IOFramebuffer::stop would also read a missing controller; open() creates it if it is missing.
    IOLockLock(fStateLock);
    publishTimingPropsLocked(fActiveMode);
    IOLockUnlock(fStateLock);

    registerService();
    return true;
}

void XeGfxHDMIFramebuffer::stop(IOService *provider) {
    fStopping = true;
    fAbortFlip = true;
    setProperty("XIFBHDMIAudioReady", kOSBooleanFalse);
    if (fPresentLock) {
        IOLockLock(fPresentLock);
        fGate.stopping = true;
        fGate.online = false;
        __atomic_store_n(&fOnlineAtomic, 0u, __ATOMIC_RELEASE);
        IOLockUnlock(fPresentLock);
    }
    if (fVblSleepLock && fVblTimer) {
        IOLockLock(fVblSleepLock);
        IOLockWakeup(fVblSleepLock, (event_t)&fVblEvent, true);
        if (thread_call_cancel(fVblTimer)) fVblScheduled = false;
        // Wait deterministically until any in-flight or already-dequeued vblFire exits cleanly.
        while (fVblScheduled) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            IOLockSleepDeadline(fVblSleepLock, (event_t)&fVblEvent, dl, THREAD_UNINT);
        }
        thread_call_t timer = fVblTimer;
        fVblTimer = nullptr;   // under the lock: stopVblNow() can still come from the monitor thread
        IOLockUnlock(fVblSleepLock);
        while (!thread_call_free(timer)) IOSleep(5);
    }
    IOFramebuffer::stop(provider);
}

void XeGfxHDMIFramebuffer::free() {
    if (fVblTimer) {  // start() failed, so stop() never ran and the timer was never armed
        thread_call_free(fVblTimer);
        fVblTimer = nullptr;
    }
    for (unsigned i = 0; i < 2u; ++i) {
        OSSafeReleaseNULL(fSlotMap[i]);
        OSSafeReleaseNULL(fSlotMem[i]);
    }
    OSSafeReleaseNULL(fBaseMap);
    if (fBaseMem) fBaseMem->complete();
    OSSafeReleaseNULL(fBaseMem);
    if (fEventLock)    { IOLockFree(fEventLock);    fEventLock = nullptr; }
    if (fHooksLock)    { IOLockFree(fHooksLock);    fHooksLock = nullptr; }
    if (fVblSleepLock) { IOLockFree(fVblSleepLock); fVblSleepLock = nullptr; }
    if (fPresentLock)  { IOLockFree(fPresentLock);  fPresentLock = nullptr; }
    if (fStateLock)    { IOLockFree(fStateLock);    fStateLock = nullptr; }
    if (fGateLock)     { IOLockFree(fGateLock);     fGateLock = nullptr; }
    IOFramebuffer::free();
}

IODeviceMemory *XeGfxHDMIFramebuffer::getApertureRange(IOPixelAperture aperture) {
    if (aperture != kIOFBSystemAperture || !fBasePhys || !fBaseCapacity) return nullptr;
    return IODeviceMemory::withRange(fBasePhys, fBaseCapacity);
}

IOReturn XeGfxHDMIFramebuffer::getInformationForDisplayMode(IODisplayModeID mode, IODisplayModeInformation *info) {
    if (!info || mode < 1) return kIOReturnBadArgument;
    HdmiB::ModeTiming m;
    if (!copyModeAt((unsigned)(mode - 1), m)) return kIOReturnBadArgument;
    bzero(info, sizeof(*info));
    info->maxDepthIndex = 0;
    info->nominalWidth = m.hActive;
    info->nominalHeight = m.vActive;
    info->refreshRate = HdmiB::modeRefreshFixed16(m);
    info->flags = kDisplayModeValidFlag | kDisplayModeSafeFlag | (m.preferred ? kDisplayModeDefaultFlag : 0u);
    IOLockLock(fStateLock);
    if (fEdidLen >= 128u && fEdid[21] && fEdid[22]) {
        info->imageWidth = (UInt16)(fEdid[21] * 10u);
        info->imageHeight = (UInt16)(fEdid[22] * 10u);
    }
    IOLockUnlock(fStateLock);
    return kIOReturnSuccess;
}

IOReturn XeGfxHDMIFramebuffer::getPixelInformation(IODisplayModeID mode, IOIndex depth, IOPixelAperture aperture, IOPixelInformation *pi) {
    if (depth != 0 || aperture != kIOFBSystemAperture || !pi || mode < 1) return kIOReturnUnsupportedMode;
    HdmiB::ModeTiming m;
    if (!copyModeAt((unsigned)(mode - 1), m)) return kIOReturnUnsupportedMode;
    bzero(pi, sizeof(*pi));
    pi->bytesPerRow = HdmiB::modeStride(m.hActive);
    pi->bytesPerPlane = 0;
    pi->bitsPerPixel = 32;
    pi->pixelType = kIORGBDirectPixels;
    pi->componentCount = 3;
    pi->bitsPerComponent = 8;
    pi->componentMasks[0] = 0x00FF0000;
    pi->componentMasks[1] = 0x0000FF00;
    pi->componentMasks[2] = 0x000000FF;
    strlcpy(pi->pixelFormat, IO32BitDirectPixels, sizeof(pi->pixelFormat));
    if ((unsigned)mode > HdmiB::kHdrOffset) {
        pi->bitsPerComponent = 10;
        pi->componentMasks[0] = 0x3ff00000;
        pi->componentMasks[1] = 0x000ffc00;
        pi->componentMasks[2] = 0x000003ff;
        strlcpy(pi->pixelFormat, kIO30BitDirectPixels, sizeof(pi->pixelFormat));
    }
    pi->activeWidth = m.hActive;
    pi->activeHeight = m.vActive;
    return kIOReturnSuccess;
}

IOReturn XeGfxHDMIFramebuffer::getAttributeForConnection(IOIndex idx, IOSelect attr, uintptr_t *value) {
    if (idx != 0) return kIOReturnBadArgument;
    // 25G342: IODisplay::readFramebufferEDID queries hddc with a null result pointer;
    // IOFramebuffer::postWake queries kConnectionChanged with a null result pointer.
    if (attr == kConnectionChanged) {
        fNotice.seen();
        note(HdmiB::HdmiEvent::Processed, active());
    }
    if (attr == kConnectionSupportsHLDDCSense || attr == kConnectionChanged) return kIOReturnSuccess;
    if (!value) return kIOReturnBadArgument;
    switch (attr) {
    case kConnectionEnable:
    case kConnectionCheckEnable:
        *value = active() ? 1 : 0;
        return kIOReturnSuccess;
    case kConnectionFlags:
        *value = 0;
        return kIOReturnSuccess;
    case kConnectionColorModesSupported:
    case kConnectionColorMode:
        *value = 0x00000001;
        return kIOReturnSuccess;
    case kConnectionColorDepthsSupported:
    case kConnectionControllerDepthsSupported:
        *value = kIODisplayRGBColorComponentBits8;
        if (fHdrEnabled && fStateLock) {
            IOLockLock(fStateLock);
            if (active() && fHdrShown) *value |= kIODisplayRGBColorComponentBits10;
            IOLockUnlock(fStateLock);
        }
        return kIOReturnSuccess;
    case kConnectionControllerColorDepth:
        *value = kIODisplayRGBColorComponentBits8;
        return kIOReturnSuccess;
    default:
        return IOFramebuffer::getAttributeForConnection(idx, attr, value);
    }
}

IOReturn XeGfxHDMIFramebuffer::callPlatformFunction(const OSSymbol *fn, bool wait, void *p1, void *p2, void *p3, void *p4) {
    if (fn && fn->isEqualTo(NVRM_VRAM_FN_SCANOUT)) {
        NVRMVramRequest *r = (NVRMVramRequest *)p1;
        if (!r || r->version != NVRM_VRAM_ABI_VERSION) return kIOReturnBadArgument;

        // flags == 1 (NVRM_SCANOUT_FLAG_BACKBUFFER): Acquire back-buffer for double-buffer present.
        if (r->flags & NVRM_SCANOUT_FLAG_BACKBUFFER) {
            if (!gRegs) return kIOReturnNotReady;
            IOLockLock(fPresentLock);
            // A refused frame is lost: the display would show the one before it until something changes on that screen. Every way out
            // of a relink ends this (markOnline, cancelModeSwitch, offline); 3 s are more than two link starts take.
            // While the output goes away under a surface of WindowServer, a refusal would let it draw into the picture still shown.
            for (unsigned i = 0; i < 600u && !fStopping &&
                 (fGate.relinking || ((!fGate.online || fGate.modeSwitching) && HdmiB::gDirect.onScreen())); ++i) {
                uint64_t dl = 0;
                clock_interval_to_deadline(5, kMillisecondScale, &dl);
                IOLockSleepDeadline(fPresentLock, (event_t)&fDrainEvent, dl, THREAD_UNINT);
            }
            if (!fGate.canAcquireNow()) {
                IOLockUnlock(fPresentLock);
                return kIOReturnNotReady;
            }
            uint32_t liveSlot = 2u;
            const unsigned liveReg = xr(0x711acu) & ~0xfffu;
            if (liveReg == HdmiB::kExternalSlot0) liveSlot = 0u;
            else if (liveReg == HdmiB::kExternalSlot1) liveSlot = 1u;
            else if (liveReg == fDirectPending) liveSlot = HdmiB::kDirectSlot;

            uint32_t backSlot = 0u;
            uint64_t cookie = 0u;
            if (!fGate.beginPresent(liveSlot, backSlot, cookie)) {
                IOLockUnlock(fPresentLock);
                return kIOReturnNotReady;
            }
            fDirect = -1;
            IOLockUnlock(fPresentLock);

            IOLockLock(fStateLock);
            IOMemoryMap *smap = fSlotMap[backSlot];
            const HdmiB::ModeTiming m = fActiveMode;
            const uint32_t pitch = HdmiB::modeStride(m.hActive);
            const uint64_t bytes = (uint64_t)pitch * (uint64_t)m.vActive;
            // A frame made for the other curve gets no buffer and the picture stays. As long as macOS does not know what is shown
            // now, none of its frames fits. Its notice is repeated after 5 s; the limit keeps an unanswered one from holding the
            // picture for good. Without the boot argument every frame fits, whatever its other flags say.
            const bool fits = !fHdrEnabled || (!!(r->flags & NVRM_SCANOUT_FLAG_HDR10) == fHdrShown &&
                              (fHdrTold == fHdrShown || eventMs() - fHdrLostMs > 16000u));
            void *kva = (fits && smap && smap->getLength() >= bytes) ? (void *)smap->getVirtualAddress() : nullptr;
            IOLockUnlock(fStateLock);

            if (!kva) {
                IOLockLock(fPresentLock);
                bool dummyFlip = false; uint32_t dummySlot = 0u;
                if (fGate.claimCompletion(cookie, true, dummyFlip, dummySlot))
                    fGate.finishCompletion(false, false, 0u);
                if (fGate.inFlight == 0u && fVblMmio == 0u)
                    IOLockWakeup(fPresentLock, (event_t)&fDrainEvent, true);
                IOLockUnlock(fPresentLock);
                return kIOReturnNotReady;
            }

            r->kva = kva;
            r->phys = (backSlot == 1u) ? HdmiB::kExternalSlot1 : HdmiB::kExternalSlot0;
            r->width = m.hActive;
            r->height = m.vActive;
            r->pitch = pitch;
            r->size = r->actualSize = bytes;
            r->handle = (void *)(uintptr_t)backSlot;
            r->allocationCookie = cookie;
            return kIOReturnSuccess;
        }

        // flags == 0: initFramebufferResource -> ALWAYS returns immutable contiguous fBaseMem (zero UAF).
        if (!fBaseMap || !fBaseMem || !fBasePhys || !fBaseCapacity) return kIOReturnNotReady;
        IOLockLock(fPresentLock);
        const uint64_t gen = fGate.generation;
        IOLockUnlock(fPresentLock);
        r->kva = (void *)fBaseMap->getVirtualAddress();
        if (!r->kva) return kIOReturnNotReady;
        r->phys = fBasePhys;
        r->size = r->actualSize = fBaseCapacity;
        r->width = kBaseW;
        r->height = kBaseH;
        r->pitch = kBaseStride;
        r->handle = fBaseMem;
        r->flags = 1u;
        r->allocationCookie = gen;
        return kIOReturnSuccess;
    }

    // The holder of a back buffer offers WindowServer's surface (handle: its IOMemoryDescriptor). Success: the commit shows
    // that surface instead of the back buffer. Any failure: the caller copies into the back buffer as before.
    // Without a handle: no new frame came, but WindowServer may draw into the surface on the screen from now on. Its picture goes
    // into the back buffer, which the commit then shows. kIOReturnNotFound: no surface of WindowServer is on the screen.
    if (fn && fn->isEqualTo(NVRM_VRAM_FN_HDMI_DIRECT)) {
        NVRMVramRequest *r = (NVRMVramRequest *)p1;
        if (!r || r->version != NVRM_VRAM_ABI_VERSION) return kIOReturnBadArgument;
        IOLockLock(fPresentLock);
        const bool held = gRegs && fGate.holds(r->allocationCookie);
        IOLockUnlock(fPresentLock);
        if (!held) return kIOReturnAborted;
        if (!r->handle) {
            const HdmiB::DirectScan::Buf *front = HdmiB::gDirect.front();
            if (!front || !r->kva || front->map->getLength() < r->actualSize) return kIOReturnNotFound;
            IOMemoryMap *back = fSlotMap[r->allocationCookie & 1u];
            if (!back || (void *)back->getVirtualAddress() != r->kva || back->getLength() < r->actualSize ||
                r->actualSize != (uint64_t)HdmiB::modeStride(fActiveMode.hActive) * fActiveMode.vActive) return kIOReturnBadArgument;
            memcpy(r->kva, (const void *)front->map->getVirtualAddress(), r->actualSize);   // the commit writes it back
            return kIOReturnSuccess;
        }
        // the plane as it is programmed: linear XRGB8888 of exactly this size and stride
        if (!r->width || !r->height || !r->pitch || (r->pitch & 63u) ||
            r->width != fActiveMode.hActive || r->height != fActiveMode.vActive ||
            xr(0x71180u) != HdmiB::Plane::xrgb8888 || xr(0x71190u) != (((r->height - 1u) << 16) | (r->width - 1u)) ||
            (xr(0x71188u) & 0xfffu) * 64u != r->pitch ||
            (uint64_t)r->pitch * r->height > HdmiB::kExternalSlotBytes) return kIOReturnUnsupported;
        uint64_t busy = 0;
        nanoseconds_to_absolutetime(HdmiB::DirectScan::kBusyNs, &busy);
        fDirect = HdmiB::gDirect.prepare((IOMemoryDescriptor *)r->handle, r->pitch * r->height, mach_absolute_time(), busy);
        return fDirect >= 0 ? kIOReturnSuccess : kIOReturnNoSpace;
    }

    if (fn && fn->isEqualTo(NVRM_VRAM_FN_HDMI_FLIP)) {
        NVRMVramRequest *r = (NVRMVramRequest *)p1;
        if (!r || r->version != NVRM_VRAM_ABI_VERSION) return kIOReturnBadArgument;

        const bool abortOnly = (r->flags & NVRM_HDMI_FLIP_ABORT) != 0u;
        const bool noWaitLatch = (r->flags & 2u) != 0u;

        bool canFlip = false;
        uint32_t targetSlot = 0u;
        IOLockLock(fPresentLock);
        // Atomic single-winner claim: concurrent commit/abort with the same cookie is rejected immediately.
        const bool claimed = fGate.claimCompletion(r->allocationCookie, abortOnly, canFlip, targetSlot);
        IOLockUnlock(fPresentLock);

        if (!claimed) return kIOReturnBadArgument;

        IOReturn ret = kIOReturnSuccess;
        bool flipIssued = false;
        bool latched = false;
        if (canFlip && gRegs) {
            void *flushKva = nullptr;
            uint64_t flushBytes = 0u;
            IOMemoryMap *smap = nullptr;
            IOLockLock(fStateLock);
            const uint64_t fns = HdmiB::modeFrameNs(fActiveMode);
            const HdmiB::DirectScan::Buf *direct = fDirect >= 0 ? &HdmiB::gDirect.b[fDirect] : nullptr;
            IOMemoryMap *candMap = direct ? direct->map : (targetSlot < 2u) ? fSlotMap[targetSlot] : nullptr;
            const uint32_t pitch = HdmiB::modeStride(fActiveMode.hActive);
            const uint64_t fbytes = (uint64_t)pitch * (uint64_t)fActiveMode.vActive;
            if (candMap && candMap->getVirtualAddress() && fbytes && candMap->getLength() >= fbytes) {
                candMap->retain();
                smap = candMap;
                flushKva = (void *)candMap->getVirtualAddress();
                flushBytes = fbytes;
            }
            IOLockUnlock(fStateLock);
            unsigned frameMs = (unsigned)((fns + 999999ull) / 1000000ull);
            if (frameMs < 8u) frameMs = 8u;

            if (!smap) {
                ret = kIOReturnNotReady;
            } else {
                XifbCache::flushRange(flushKva, (size_t)flushBytes);
                smap->release();
                const uint32_t target = direct ? direct->base : targetSlot == 1u ? HdmiB::kExternalSlot1 : HdmiB::kExternalSlot0;
                if (direct) { targetSlot = HdmiB::kDirectSlot; fDirectPending = target; }
                const bool flipOk = HdmiB::Plane::flipToAddress(target, frameMs, !noWaitLatch, &fAbortFlip, &flipIssued);
                // No-wait flips did NOT wait for SURFLIVE -> leave latched=false so pendingFlip reconciles on next acquire.
                // Unissued flips (flipIssued==false before 0x7119c write) MUST NOT latch pendingFlip.
                latched = flipIssued && (!noWaitLatch) && flipOk;
                if (latched) {
                    uint64_t keep = 0;
                    nanoseconds_to_absolutetime(HdmiB::DirectScan::kKeepNs, &keep);
                    HdmiB::gDirect.dropOld(mach_absolute_time(), keep);
                }
                if (!flipOk) ret = fAbortFlip ? kIOReturnAborted : (flipIssued ? kIOReturnTimeout : kIOReturnNotReady);
            }
        } else if (!abortOnly) {
            ret = kIOReturnAborted;
        }

        IOLockLock(fPresentLock);
        fGate.finishCompletion(flipIssued, latched, targetSlot);
        if (fGate.inFlight == 0u && fVblMmio == 0u)
            IOLockWakeup(fPresentLock, (event_t)&fDrainEvent, true);
        IOLockUnlock(fPresentLock);
        return ret;
    }

    return IOFramebuffer::callPlatformFunction(fn, wait, p1, p2, p3, p4);
}

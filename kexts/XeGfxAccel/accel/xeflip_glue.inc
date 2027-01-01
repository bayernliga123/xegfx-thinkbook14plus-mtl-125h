// <xeflip> Zero-copy scan-out on the Intel panel: a local addition to WTLIntelGfx v0.0.47 (ThinkBook 14+ 155H, 7D55).
// Included by nvrm-accel.cpp inside its NMX_XEGFX block, after nvXeWaitVblank. The hardware half (plane checks, GGTT
// slots, PLANE_SURF and its latch) is xeflip_core.h, tested on the host by work/xeflip/test_xeflip.py.
//
// performTransaction tries nvXeFlip first for head 4 (the Intel panel). It answers true when the frame is on the panel
// (or kept back, as the copy path keeps frames whose pixels are not in memory yet) and false when the frame should be
// copied as before; the reason is in debug.nvaccel_xeflip_last_why. After a copied frame nvXeFlipHome shows the boot
// framebuffer again. When no frame came for nvaccel_xeflip_idle_ms the idle call copies the frame on screen into the
// boot framebuffer and shows that, so a WindowServer that stops (or exits) leaves its last picture, not a frozen slot.
// Off by default:  sudo sysctl -w debug.nvaccel_xeflip=1  (0 goes back to copying from the next frame).
static void xfPausePipeBudget(volatile unsigned char *bar, int pipe, unsigned n, unsigned long long t0);
static inline unsigned long long xfShowClockStart(void) { return (unsigned long long)mach_absolute_time(); }
static bool xfShowShouldAbort(unsigned long long t0, unsigned int n);
#define XF_PAUSE_PIPE_BUDGET(bar, pipe, n, t0) xfPausePipeBudget((bar), (pipe), (n), (t0))
#define XF_SHOW_CLOCK_START() xfShowClockStart()
#define XF_SHOW_SHOULD_ABORT(t0, n) (xfShowShouldAbort((t0), (n)) ? 1 : 0)
#include "xeflip_core.h"
#include "xeflip_autogt.h"
#include "xeflip_foreign_sync.h"
#include "xeflip_lock_jobs.h"
#include "xeflip_pipe.h"
#include "xeflip_lift.h"

extern "C" void _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(void *pipe, void *arg);
static uint64_t nvAccelFlipWaitUs(IOService *fb);
static uint64_t nvAccelFlipWaitUsEx(IOService *fb, bool *hasPropOut);
static volatile xf_u8 *volatile gXfPollBar = nullptr;
static volatile int gXfPollPipe = 0;
static int gXeFlip = 0, gXeFlipSync = 0, gXeFlipPipe = 2, gXeFlipIdleMs = 10000, gXeFlipClwb = 2, gXeFlipHoldMaxUs = (int)XF_SCANOUT_HOLD_WAIT_MAX_US, gXfLastWhy = 0, gXfMapUs = 0, gXfFlipUs = 0, gXfWsUs = 0, gXfReadyUs = 0, gXfCacheUs = 0, gXfTxnOpts = 0, gXfPlaneOpts = 0, gXfLogs = 0;
static uint64_t gXfTxnDirtyBits = 0;
static struct xf gXf;
static xf_u64 gXfPte[XF_SLOTS][XF_SLOT_PAGES];
static xf_u64 gXfPhys[XF_SLOT_PAGES];
static IOMemoryDescriptor *gXfMd[XF_SLOTS];         // retained and prepared while its slot maps it
static IOMemoryMap *gXfMap[XF_SLOTS];               // cached kIOMapDefaultCache mapping while its slot maps it
static XfClwbSlot gXfClwbSlot[XF_SLOTS];            // per-slot DRAM scanout CLWB coherency state machine
static uint32_t gXfSlotDstSid[XF_SLOTS];            // scanout IOSurfaceID currently mapped in each GGTT slot
static uint32_t gXfSlotOrigSid[XF_SLOTS];           // original pre-xescale IOSurfaceID associated with each GGTT slot
static XfWsDirtyTable gWsDirtyTable;                // Selector 1 WindowServer per-surface dirty rects (under xfLock)
static volatile uint32_t gWsDirtyActive = 0;
static int gForeignSurfOn = 1;
static int gForeignSurfWaitMaxUs = 0; /* 0 = adaptive clamp(0.85 * T_vbl_us, 4500, 16000); >0 = manual override */
static int gForeignSurfStaleMs = 200;
static volatile uint32_t gXeHeadFrameUs[kNvMaxFB] = {
    XF_FRAME_US_FALLBACK_HDMI, XF_FRAME_US_FALLBACK_HDMI, XF_FRAME_US_FALLBACK_HDMI,
    XF_FRAME_US_FALLBACK_HDMI, XF_FRAME_US_FALLBACK_EDP
};
static struct xf_rate gXfRate;   // head 4, measured by xfAsyncRun (its only writer)
static int gXeActiveFrameUs = (int)XF_FRAME_US_FALLBACK_EDP;
static volatile uint32_t gXeHdmiOnline = 0u;
static volatile uint32_t gXePublishedFrameUs = 0u;
static volatile uint32_t gXeLastTimingEpoch = 0xffffffffu;
static volatile uint32_t gXeFlipTimingTick = 0u;
static bool hdmiFbOnline(IOService *fb);
static inline uint32_t nvXeHeadFrameUs(unsigned head)
{
    const uint32_t fb = (head == 3u) ? XF_FRAME_US_FALLBACK_HDMI : XF_FRAME_US_FALLBACK_EDP;
    const uint32_t raw = (head < kNvMaxFB) ? __atomic_load_n(&gXeHeadFrameUs[head], __ATOMIC_ACQUIRE) : fb;
    return xf_clamp_frame_us(raw, fb);
}
static inline uint32_t nvXeActiveFrameUs(void)
{
    const int raw = __atomic_load_n(&gXeActiveFrameUs, __ATOMIC_ACQUIRE);
    return xf_clamp_frame_us(raw > 0 ? (uint32_t)raw : 0u, XF_FRAME_US_FALLBACK_EDP);
}
static inline uint32_t nvXeForeignWaitMaxUs(uint32_t frameUs)
{
    return xfForeignWaitEffUsEx(__atomic_load_n(&gForeignSurfWaitMaxUs, __ATOMIC_RELAXED), frameUs, 0u);
}
static void nvXePublishFramePeriodProperty(NVAccel *a, uint32_t activeUs)
{
    if (!a || activeUs == 0u) return;
    uint32_t prev = __atomic_load_n(&gXePublishedFrameUs, __ATOMIC_ACQUIRE);
    if (prev == activeUs) return;
    if (__atomic_compare_exchange_n(&gXePublishedFrameUs, &prev, activeUs, false,
                                    __ATOMIC_ACQ_REL, __ATOMIC_RELAXED)) {
        a->setProperty("NVAccelFramePeriodUs", (unsigned long long)activeUs, 32);
    }
}
static void nvXeRecomputeActiveFrameUs(NVAccel *a)
{
    uint32_t best = nvXeHeadFrameUs(4u);
    const bool h3Online = (a && a->fFBs[3] && hdmiFbOnline(a->fFBs[3]));
    if (h3Online) {
        const uint32_t h3 = nvXeHeadFrameUs(3u);
        if (h3 < best) best = h3;
    }
    __atomic_store_n(&gXeHdmiOnline, h3Online ? 1u : 0u, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeActiveFrameUs, (int)best, __ATOMIC_RELEASE);
    nvXePublishFramePeriodProperty(a, best);
}
static uint32_t nvXeRefreshHeadFrameUs(IOService *fb, unsigned head, bool publishNow)
{
    const uint32_t measured = (head == 4u) ? __atomic_load_n(&gXfRate.us, __ATOMIC_ACQUIRE) : 0u;
    const uint32_t fallback = measured ? measured : (head == 3u) ? XF_FRAME_US_FALLBACK_HDMI : XF_FRAME_US_FALLBACK_EDP;
    uint32_t us = fallback;
    if (fb) {
        bool hasProp = false;
        const uint64_t flipWaitUs = nvAccelFlipWaitUsEx(fb, &hasProp);
        us = xf_frame_us_from_flip_wait_ex(hasProp ? 1 : 0, flipWaitUs, fallback);
    }
    if (head < kNvMaxFB)
        __atomic_store_n(&gXeHeadFrameUs[head], us, __ATOMIC_RELEASE);
    if (publishNow) {
        if (NVAccel *a = NVAccel::retainLive()) {
            nvXeRecomputeActiveFrameUs(a);
            a->release();
        }
    }
    return us;
}
static void nvXeRefreshAllFrameTimings(void)
{
    NVAccel *a = NVAccel::retainLive();
    if (!a) return;
    if (IOService *fb4 = a->fFBs[4] ? a->fFBs[4] : a->fFB)
        (void)nvXeRefreshHeadFrameUs(fb4, 4u, false);
    if (IOService *fb3 = a->fFBs[3])
        (void)nvXeRefreshHeadFrameUs(fb3, 3u, false);
    nvXeRecomputeActiveFrameUs(a);
    a->release();
}
static SInt64 gCntForeignSurfMarks = 0;
static SInt64 gCntForeignSurfWaits = 0;
static SInt64 gCntForeignSurfWaitUs = 0;
static SInt64 gCntForeignSurfTimeouts = 0;
static SInt64 gCntForeignSurfExpired = 0;
static SInt64 gCntForeignSurfEvicted = 0;
static SInt64 gCntForeignSurfCapDrop = 0;
static SInt64 gCntForeignSurfDeadlocks = 0;
static volatile uint32_t gForeignSurfActive = 0;
static volatile SInt64 gForeignClientSeq = 0;
static XfForeignSurfTable gForeignTable;
static IOLock *gForeignSurfLock = nullptr;
static unsigned long long gXfGeo[XF_SLOTS][3];      // width, height, row pitch of the surface in each slot
static IOLock *gXfLock;
static IOLock *gXfLatchLock;
static IOLock *gXfIdleLock;
static struct thread_call *gXfIdleCall;
static volatile SInt32 gXfIdleInRun = 0;
#define XF_RETIRED_SLOTS 16
struct XfRetiredLive {
    xf_u32 ggttAddr;
    IOMemoryDescriptor *md;
    IOMemoryMap *map;
};
struct XfRetiredNode {
    XfRetiredLive item;
    XfRetiredNode *next;
};
// Each slot owns one emergency entry until a confirmed pipe-off permits reuse.
static XfRetiredLive gXfRetired[XF_RETIRED_SLOTS + XF_SLOTS];
static inline bool xfReserveBusy(int i)
{
    const XfRetiredLive &reserve = gXfRetired[XF_RETIRED_SLOTS + i];
    return reserve.md || reserve.map;
}
static XfRetiredNode *gXfRetiredOverflow = nullptr;
struct XfPipeHwState {
    bool pipeOn;
    bool mmioUnknown;
    xf_u32 liveSurf;
};
static inline XfPipeHwState xfProbePipeHwState(volatile xf_u8 *bar, int pipe)
{
    XfPipeHwState st = { false, true, 0u };
    if (!bar || pipe < 0 || pipe >= 4)
        return st;
    const xf_u32 tc = xf_rd(bar, XF_TRANSCONF(pipe));
    if (xf_mmio_dead(tc))
        return st;
    if ((tc & 0x80000000u) == 0u) {
        st.pipeOn = false;
        st.mmioUnknown = false;
        return st;
    }
    st.pipeOn = true;
    const xf_u32 rawLive = xf_rd(bar, XF_PLANE_SURFLIVE(pipe));
    if (xf_mmio_dead(rawLive)) {
        st.mmioUnknown = true;
        return st;
    }
    st.mmioUnknown = false;
    st.liveSurf = rawLive & ~0xfffu;
    return st;
}
static IOService *gXfFb;                            // framebuffer of the last flip (held by the accelerator)
static uint64_t gXfLastFlip, gXfLastLatchAbs, gXfIdleArmedAt;
static SInt64 gCntXfFlips, gCntXfMaps, gCntXfHomes, gCntXfIdleHomes, gCntXfKept, gCntXfCopied, gCntXfAsyncWaits, gCntXfAsyncDrops;
static SInt64 gCntXfEarlyDone, gCntXfScanoutWaits, gCntXfScanoutTimeouts, gCntXfMissed, gCntXfNoThird;
static int gXfSurfaces = 0;
static SInt64 gCntXfWakeRebinds = 0, gCntXfSleepEvents = 0, gCntXfWakeEvents = 0;
static volatile uint32_t gXfSleeping = 0u;
static volatile uint32_t gXfSleepCleaned = 0u;
static volatile uint32_t gXfNeedWakeRebind = 0u;
static volatile uint32_t gXfPendingRebindInvalidate = 0u;
static volatile uint32_t gXfPendingRebindDropPlacement = 0u;
static volatile uint32_t gXfPendingShutdownCleanup = 0u;
static volatile uint32_t gXfForceSurfProgram = 0u;
static volatile uint32_t gXfSeenWakeEpochAtomic = 0u;
static uint32_t gXfSeenWakeEpoch = 0u;
static uint32_t gXfRebindGen = 0u;
static xf_u32 gXfSavedBoot = 0u;
static SInt64 gCntXfClwbPartial, gCntXfClwbFull, gCntXfClwbLines;
static SInt64 gCntXfClwbSkipped, gCntXfClwbSeed, gCntXfClwbUnknown;
static uint64_t gXfCpuWrites[XF_SLOTS];
struct XfScanoutHold {
    volatile uint32_t active;
    volatile uint32_t dstSid;
    volatile uint32_t origSid;
    volatile uint32_t ggttAddr;
};
static XfScanoutHold gXfScanoutHold = { 0u, 0u, 0u, 0u };
static volatile uint32_t gHdmiCopySid = 0u;
static inline uint32_t nvXeForeignFrameUs(const uint32_t *sids, uint32_t count)
{
    const bool hdmi = xfForeignHdmiOnly(sids, count, __atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE));
    return xfForeignWaitFrameUs(nvXeHeadFrameUs(4u), hdmi ? nvXeHeadFrameUs(3u) : 0u);
}
static SInt64 gCntHdmiCopyHoldWaits = 0, gCntHdmiCopyHoldTimeouts = 0, gCntHdmiCopyRaced = 0;
static IOLock *gXfScanoutLock = nullptr;
static IOLock *xfScanoutLock(void)
{
    if (!gXfScanoutLock) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXfScanoutLock)) IOLockFree(l);
    }
    return gXfScanoutLock;
}
static void xfHdmiCopyHoldSet(uint32_t sid)
{
    IOLock *sl = xfScanoutLock();
    if (!sl) {
        __atomic_store_n(&gHdmiCopySid, sid, __ATOMIC_RELEASE);
        return;
    }
    IOLockLock(sl);
    const uint32_t prev = __atomic_exchange_n(&gHdmiCopySid, sid, __ATOMIC_ACQ_REL);
    if (prev != 0u && prev != sid)
        IOLockWakeup(sl, (event_t)&gXfScanoutHold, false);
    IOLockUnlock(sl);
}
static void xfHdmiCopyHoldClear(uint32_t expectedSid)
{
    if (__atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE) == 0u)
        return;
    IOLock *sl = gXfScanoutLock;
    if (!sl) {
        __atomic_compare_exchange_n(&gHdmiCopySid, &expectedSid, 0u, false,
                                        __ATOMIC_ACQ_REL, __ATOMIC_RELAXED);
        return;
    }
    IOLockLock(sl);
    const uint32_t cur = __atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE);
    if (cur == expectedSid) {
        __atomic_store_n(&gHdmiCopySid, 0u, __ATOMIC_RELEASE);
        IOLockWakeup(sl, (event_t)&gXfScanoutHold, false);
    }
    IOLockUnlock(sl);
}
static void xfHdmiCopyHoldWake(void)
{
    if (__atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE) == 0u)
        return;
    IOLock *sl = gXfScanoutLock;
    if (!sl) return;
    IOLockLock(sl);
    IOLockWakeup(sl, (event_t)&gXfScanoutHold, false);
    IOLockUnlock(sl);
}
static void xfScanoutHoldSet(uint32_t dstSid, uint32_t origSid, uint32_t ggttAddr = 0u)
{
    const uint32_t alignedGgtt = (dstSid != 0u || origSid != 0u) ? (ggttAddr & ~0xfffu) : 0u;
    IOLock *sl = xfScanoutLock();
    if (!sl) {
        if (!dstSid && !origSid) {
            __atomic_store_n(&gXfScanoutHold.dstSid, 0u, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfScanoutHold.origSid, 0u, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfScanoutHold.ggttAddr, 0u, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfScanoutHold.active, 0u, __ATOMIC_RELEASE);
        }
        return;
    }
    IOLockLock(sl);
    const uint32_t prevActive = gXfScanoutHold.active;
    const uint32_t prevDst = gXfScanoutHold.dstSid;
    const uint32_t prevOrig = gXfScanoutHold.origSid;
    const uint32_t nextActive = (dstSid != 0u || origSid != 0u) ? 1u : 0u;
    __atomic_store_n(&gXfScanoutHold.dstSid, dstSid, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfScanoutHold.origSid, origSid, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfScanoutHold.ggttAddr, alignedGgtt, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfScanoutHold.active, nextActive, __ATOMIC_RELEASE);
    if (prevActive && (!nextActive || prevDst != dstSid || prevOrig != origSid))
        IOLockWakeup(sl, (event_t)&gXfScanoutHold, false);
    IOLockUnlock(sl);
}
static void xfScanoutHoldClearLocked(IOLock *sl)
{
    __atomic_store_n(&gXfScanoutHold.dstSid, 0u, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfScanoutHold.origSid, 0u, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfScanoutHold.ggttAddr, 0u, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfScanoutHold.active, 0u, __ATOMIC_RELEASE);
    IOLockWakeup(sl, (event_t)&gXfScanoutHold, false);
}
static bool xfScanoutHoldLiveCleared(uint32_t holdGgtt)
{
    if (holdGgtt == 0u)
        return false;
    volatile xf_u8 *bar = __atomic_load_n(&gXfPollBar, __ATOMIC_ACQUIRE);
    const int pipe = __atomic_load_n(&gXfPollPipe, __ATOMIC_ACQUIRE);
    if (!bar)
        return false;
    if (!xf_pipe_on(bar, pipe))
        return true;
    const xf_u32 rawLive = xf_rd(bar, XF_PLANE_SURFLIVE(pipe));
    return xfScanoutHoldShouldClearOnKept(0, 1u, holdGgtt, rawLive) != 0;
}
static void xfScanoutHoldClear(void)
{
    if (__atomic_load_n(&gXfScanoutHold.active, __ATOMIC_ACQUIRE) == 0u)
        return;
    xfScanoutHoldSet(0u, 0u);
}
static void xfScanoutHoldWait(uint32_t sid)
{
    if (!sid ||
        (__atomic_load_n(&gXfScanoutHold.active, __ATOMIC_ACQUIRE) == 0u &&
         __atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE) == 0u) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u)
        return;
    {
        const uint32_t act = __atomic_load_n(&gXfScanoutHold.active, __ATOMIC_ACQUIRE);
        const uint32_t d = __atomic_load_n(&gXfScanoutHold.dstSid, __ATOMIC_ACQUIRE);
        const uint32_t o = __atomic_load_n(&gXfScanoutHold.origSid, __ATOMIC_ACQUIRE);
        const uint32_t h = __atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE);
        if (!xfScanoutOrHdmiHoldMatches(act, d, o, h, sid))
            return;
    }
    IOLock *sl = gXfScanoutLock;
    if (!sl) return;
    uint64_t pipeDeadline = 0, hdmiDeadline = 0;
    bool timedOutPipeA = false, timedOutHdmi = false;
    IOLockLock(sl);
    for (;;) {
        if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u)
            break;
        int matchMask = xfScanoutOrHdmiHoldMatches(
            __atomic_load_n(&gXfScanoutHold.active, __ATOMIC_ACQUIRE),
            __atomic_load_n(&gXfScanoutHold.dstSid, __ATOMIC_ACQUIRE),
            __atomic_load_n(&gXfScanoutHold.origSid, __ATOMIC_ACQUIRE),
            __atomic_load_n(&gHdmiCopySid, __ATOMIC_ACQUIRE),
            sid);
        if ((matchMask & 1) != 0) {
            const uint32_t holdGgtt = __atomic_load_n(&gXfScanoutHold.ggttAddr, __ATOMIC_ACQUIRE);
            if (holdGgtt != 0u && xfScanoutHoldLiveCleared(holdGgtt)) {
                xfScanoutHoldClearLocked(sl);
                matchMask &= ~1;
            }
        }
        if (matchMask == 0)
            break;
        const uint32_t holdMaxUs = xfScanoutHoldClampMaxUs(__atomic_load_n(&gXeFlipHoldMaxUs, __ATOMIC_RELAXED));
        if ((matchMask & 1) && !pipeDeadline)
            clock_interval_to_deadline(holdMaxUs, kMicrosecondScale, &pipeDeadline);
        if ((matchMask & 2) && !hdmiDeadline)
            clock_interval_to_deadline(holdMaxUs, kMicrosecondScale, &hdmiDeadline);
        const uint64_t now = mach_absolute_time();
        if ((matchMask & 1) && now >= pipeDeadline) timedOutPipeA = true;
        if ((matchMask & 2) && now >= hdmiDeadline) timedOutHdmi = true;
        uint64_t deadline = ((matchMask & 1) && !timedOutPipeA) ? pipeDeadline : 0;
        if ((matchMask & 2) && !timedOutHdmi && (!deadline || hdmiDeadline < deadline))
            deadline = hdmiDeadline;
        if (!deadline) break;
        IOLockSleepDeadline(sl, (event_t)&gXfScanoutHold, deadline, THREAD_UNINT);
    }
    IOLockUnlock(sl);
    if (pipeDeadline) OSAddAtomic64(1, &gCntXfScanoutWaits);
    if (timedOutPipeA) OSAddAtomic64(1, &gCntXfScanoutTimeouts);
    if (hdmiDeadline) OSAddAtomic64(1, &gCntHdmiCopyHoldWaits);
    if (timedOutHdmi) OSAddAtomic64(1, &gCntHdmiCopyHoldTimeouts);
}
static SInt64 gCntXfDirtyRxPartial, gCntXfDirtyRxFull, gCntXfDirtyAbsent, gCntXfDirtyFull, gCntXfDirtyPartial, gCntXfDirtyPairSplit;
static SInt64 gCntXfDirtyRxFullNoArg, gCntXfDirtyRxFullBandAll, gCntXfDirtyRxFullBadRect, gCntXfDirtyStickyPoisoned;
/* Timing is recorded by the worker for every actual present, rather than sampled from a last-value sysctl. */
static SInt64 gXfPresentSamples, gXfReadyTotalUs, gXfReadyMaxUs, gXfCacheTotalUs, gXfCacheMaxUs, gXfLatchTotalUs, gXfLatchMaxUs;
static SInt64 gXfGapSamples, gXfGapTotalUs, gXfGapMaxUs, gXfSubmitDslTotal, gXfReadyDslTotal, gXfLatchDslTotal, gXfWakeTotalUs;
/* All timing writes are from the single async-present worker; totals use the existing atomic primitive because sysctl
 * readers may run concurrently.  Do not use OSCompareAndSwap64 here: Tahoe's AuxKC does not export it to this kext. */
static void xfTimingAdd(volatile SInt64 *total, volatile SInt64 *max, uint64_t us)
{
    OSAddAtomic64((SInt64)us, total);
    if ((SInt64)us > __atomic_load_n(max, __ATOMIC_RELAXED)) __atomic_store_n(max, (SInt64)us, __ATOMIC_RELAXED);
}
static uint64_t nvXeFlipBusyNs(void)
{
    const SInt64 readyUs = __atomic_load_n(&gXfReadyTotalUs, __ATOMIC_RELAXED);
    const SInt64 cacheUs = __atomic_load_n(&gXfCacheTotalUs, __ATOMIC_RELAXED);
    const uint64_t r = (readyUs > 0) ? (uint64_t)readyUs : 0ULL;
    const uint64_t c = (cacheUs > 0) ? (uint64_t)cacheUs : 0ULL;
    return (r + c) * 1000ULL;
}
static char gXfGgtt[256] = "not placed yet (written when debug.nvaccel_xeflip goes to 1)";
static bool xfHomeWithCopy(NVAccel *a, bool drainRetired = true);
static void xfRelease(int i);
static void xfDrainRetiredLocked(xf_u32 liveSurfNow, bool pipeOn, bool mmioUnknown = false);
static void xfInvalidateAllLocked(bool dropPlacement, bool clearLivePtes, const XfPipeHwState &hw, bool shutdown = false);
static IOLock *xfLock(void);
static IOLock *xfIdleLock(void);
static void xfAsyncDrain(bool dropNext);
static bool xfAsyncAnyBusy(void);
#ifdef NMX_XEGFX
static void nvXeGtOnFlip(uint64_t dirtyArea, uint64_t pixels);
static void nvXeGtRecordReady(int readyUs);
static void nvXeGtPromoteAfterReady(void);
static void nvXeGtOnForeignWait(int waitUs);
static void nvXeGtSyncFloor(void);
static void nvXeGtShutdown(void);
static int gXeAutoGtBoost = 1;
static int gXeAutoGtHighMhz = 2200, gXeAutoGtScaledMhz = 2200, gXeAutoGtIdleMhz = 0, gXeAutoGtIdleMs = 600;
static int gXeAutoGtBattMaxMhz = XF_AUTOGT_T3_BATT_MHZ;
static int gXeReadyEmaUs = 0, gXeWsReadyEmaUs = 0, gXeGtTier = 0, gXeGtUtilTier = 0, gXeOnAC = 1;
static volatile uint32_t gXeScaleActivePairs = 0;
static volatile uint64_t gXeGtLastKickAbs = 0;
static volatile uint64_t gXeOnAcCheckAbs = 0;
static int gXeGtDesiredMhz = 0;
static int gXeGtAppliedMhz = 0;
static bool gXeGtAppliedValid = false;
static int gXeGtBoostDesiredMhz = XF_AUTOGT_BOOST_AC_MHZ;
static int gXeGtBoostAppliedMhz = 0;
static bool gXeGtBoostValid = false;
static bool gXeGtIdleArmed = false;
static struct xf_autogt gXeGtState = {};
static struct xf_lift gXeLift[2] = {};      // 0 the panel, 1 the second display; under gXeGtLock
static struct xf_lift gXeCpuLift[2] = {};   // the same for the CPU clock floor; under gXeGtLock
static SInt64 gCntXeCpuLift = 0;            // frames that asked for the CPU clock floor because their display missed refreshes
static int gXeGtLiftApplied = 0;            // part of the floor and the boost written last
static IOLock *gXeGtLock = nullptr;
static IOLock *gXeGtApplyLock = nullptr;
static struct thread_call *gXeGtIdleCall = nullptr;
static struct thread_call *gXeGtApplyCall = nullptr;
static volatile SInt32 gXeGtApplyInRun = 0;
static volatile SInt32 gXeGtStopped = 0;
static IOService *gXeGtResident = nullptr;
static int gXeCpuFloorMhz = 3000;
static const OSSymbol *gXeSymCpuFlip = nullptr;
static IOService *gXeCpuTopo = nullptr; // MeteorLakeTopo: up since early boot, never unloads
static void nvXeGtScheduleApply(void);
static inline void nvXeLiftResetLocked(void) { for (int d = 0; d < 2; d++) { xf_lift_reset(&gXeLift[d]); xf_lift_reset(&gXeCpuLift[d]); } }
#endif
static void xfArmIdle(void);
// switching on (0 -> 1) places the slots again: scan the GGTT for ranges that hold only scratch (xf_place). Here, in
// the sysctl's thread, not in WindowServer's frame path: the scan reads about 700,000 entries once.
static void xfPlaceNow(void)
{
    NVAccel *a = NVAccel::retainLive();
    if (!gXeMmio && a && a->fPCI) gXeMmio = a->fPCI->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache);
    if (!gXeMmio || gXeMmio->getLength() < 0x1000000) {
        if (a) a->release();
        snprintf(gXfGgtt, sizeof gXfGgtt, "no BAR0 mapping: not placed");
        return;
    }
    xfAsyncDrain(true);
    IOLock *l = xfLock(); if (!l) { if (a) a->release(); return; }
    IOLockLock(l);
    if (xfAsyncAnyBusy()) {
        IOLockUnlock(l); if (a) a->release(); snprintf(gXfGgtt, sizeof gXfGgtt, "async flip worker still busy: not placed"); return;
    }
    const XfPipeHwState hwPlace = xfProbePipeHwState(gXf.bar, gXf.pipe);
    if (gXf.boot) {
        if (gXf.bar && hwPlace.mmioUnknown) {
            IOLockUnlock(l); if (a) a->release(); snprintf(gXfGgtt, sizeof gXfGgtt, "MMIO unavailable while verifying boot framebuffer: not placed"); return;
        }
        if (gXf.bar && hwPlace.pipeOn && !xfHomeWithCopy(a)) {
            IOLockUnlock(l); if (a) a->release(); snprintf(gXfGgtt, sizeof gXfGgtt, "a slot is on screen and the boot framebuffer did not come back: not placed"); return;
        }
    }
    for (int i = 0; i < XF_SLOTS; i++) xfRelease(i);
    if (!hwPlace.mmioUnknown)
        xfDrainRetiredLocked(hwPlace.pipeOn ? gXf.boot : 0u, hwPlace.pipeOn, false);
    xfWsDirtyInit(&gWsDirtyTable);
    __atomic_store_n(&gWsDirtyActive, 0u, __ATOMIC_RELEASE);
    gXf.bar = (volatile xf_u8 *)gXeMmio->getVirtualAddress(); gXf.pte = gXfPte;
    __atomic_store_n(&gXfPollBar, gXf.bar, __ATOMIC_RELEASE);
    char map[XF_MAP_CHUNKS + 1]; int cand = 0, uni = 0;
    const uint64_t t0 = mach_absolute_time();
    const int n = xf_place(&gXf, map, &cand, &uni);
    uint64_t ns = 0; absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns);
    snprintf(gXfGgtt, sizeof gXfGgtt, "%d slot(s) %08x %08x %08x %08x; scratch %llx; %d/%d ranges free; %llu ms; map %s",
             n, gXf.base[0], gXf.base[1], gXf.base[2], gXf.base[3], gXf.scratch, uni, cand, ns / 1000000ull, map);
    IOLockUnlock(l);
    if (a) a->release();
    ALOG("xeflip: GGTT scan: %s", gXfGgtt);
    gXfLogs = 0;
}
static int nvxeflip_sysctl SYSCTL_HANDLER_ARGS
{
    int v = gXeFlip;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    if (v && !gXeFlip) { gXeFlip = 0; xfPlaceNow(); }
    gXeFlip = v ? 1 : 0;
    if (!gXeFlip) xfScanoutHoldClear();
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_xeflip, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0,
            nvxeflip_sysctl, "I", "1 = the Intel panel scans WindowServer's composited surface directly (no copy; "
            "places the slots first); 0 = copy every frame (default)");
SYSCTL_STRING(_debug, OID_AUTO, nvaccel_xeflip_ggtt, CTLFLAG_RD | CTLFLAG_LOCKED, gXfGgtt, sizeof gXfGgtt,
              "the last slot placement: slots, scratch entry, uniform ranges, a map of the GGTT in 64 MiB ('.' scratch, "
              "'~' stale data, no real entry; '#' real entries; 's' slot)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_sync, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeFlipSync, 0,
           "0 = Async VBlank Worker (default, non-blocking WS); 1 = synchronous flip");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_pipe, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeFlipPipe, 0,
           "2 = complete a frame when it is on the panel, so that WindowServer draws ahead into a third surface; early "
           "completion only while there is none (default); 1 = early completion; 0 = phase-locked post-VBlank");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_surfaces, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfSurfaces, 0,
           "different surfaces among the last 8 presents (3 = WindowServer draws ahead)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_missed, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfMissed, "refreshes missed: a frame reached the panel a refresh later than it could (xfMissedVblank)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_cpu_lift, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gCntXeCpuLift, "frames that asked for nvaccel_cpu_floor_mhz because their display missed refreshes");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_no_third, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfNoThird, "presents under early completion in mode 2 because no third surface was seen");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_hold_max_us, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeFlipHoldMaxUs, 0,
           "max wait for frontbuffer scanout barrier, us (default 60000, clamped 1000..100000)");
static int nvxeflip_clwb_sysctl SYSCTL_HANDLER_ARGS
{
    int v = __atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE);
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    if (v < 0 || v > 3) return EINVAL;
    IOLock *l = xfLock();
    if (!l) return ENOMEM;
    IOLockLock(l);
    if (__atomic_exchange_n(&gXeFlipClwb, v, __ATOMIC_ACQ_REL) != v) {
        nvSurfTakeSeed(0, nullptr, nullptr);
        for (int i = 0; i < XF_SLOTS; i++) xfClwbSlotOnClwbDisabled(&gXfClwbSlot[i]);
    }
    IOLockUnlock(l);
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_xeflip_clwb, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0,
            nvxeflip_clwb_sysctl, "I", "0 = off, 1 = cached full clflushopt, 2 = cached dirty-rect clwb (default), 3 = full clwb on possible CPU writes");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_ws_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfWsUs, 0,
           "last WindowServer performTransaction time in xeflip, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_idle_ms, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeFlipIdleMs, 0,
           "no frame for this long: copy the frame on screen into the boot framebuffer and show that (min 100)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_last_why, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfLastWhy, 0,
           "why the last frame was copied: -1 no pipe, -2 plane format, -3 pitch, -4 no slot, -5 slot range in use, -6 too big, "
           "-7 no latch, -8 no BAR0, -9 pixel format, -10 geometry, -11 surface memory, -12 no CPU map");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_map_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfMapUs, 0, "last surface mapped into a slot, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_flip_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfFlipUs, 0, "last flip until the panel took it, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_ready_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfReadyUs, 0, "last worker wait for the surface's GPU work, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_cache_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfCacheUs, 0, "last worker cache write-back, us (zero when disabled)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_txn_opts, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfTxnOpts, 0, "last IOAccelDisplayPipeTransaction2::getTransactionOptions()");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_xeflip_plane_opts, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXfPlaneOpts, 0, "last IOAccelDisplayPipeTransaction2::getPlaneTransactionOptions(0)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_txn_dirty_bits, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfTxnDirtyBits, "last IOAccelDisplayPipeTransaction2::getTransactionDirtyBits()");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_samples, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfPresentSamples, "number of worker presents timed");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_ready_total_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfReadyTotalUs, "sum of worker wait-for-ready times, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_ready_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfReadyMaxUs, "largest worker wait-for-ready time, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_cache_total_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfCacheTotalUs, "sum of worker cache write-back times, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_cache_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfCacheMaxUs, "largest worker cache write-back time, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_latch_total_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfLatchTotalUs, "sum of worker panel-latch waits, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_latch_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfLatchMaxUs, "largest worker panel-latch wait, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_gap_samples, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfGapSamples, "number of active inter-flip submit gaps timed");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_gap_total_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfGapTotalUs, "sum of latch-to-next-performTransaction gaps, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_gap_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfGapMaxUs, "largest latch-to-next-performTransaction gap, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_submit_dsl_total, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfSubmitDslTotal, "sum of PIPEDSL scanlines at performTransaction entry");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_ready_dsl_total, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfReadyDslTotal, "sum of PIPEDSL scanlines when GPU surface ready completes");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_latch_dsl_total, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfLatchDslTotal, "sum of PIPEDSL scanlines when xf_show confirms SURFLIVE latched");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_wake_total_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gXfWakeTotalUs, "sum of performTransaction-to-worker-start delays, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_flips, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfFlips, "frames shown straight from the surface (zero copy)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_maps, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfMaps, "surfaces mapped into a GGTT slot");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_homes, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfHomes, "boot framebuffer shown again after a copied frame");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_idle_homes, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfIdleHomes, "boot framebuffer shown again after an idle panel (frame copied first)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_kept, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfKept, "frames kept back: the surface's newest pixels were not in memory yet");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_copied, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfCopied, "frames handed to the copy path (see last_why)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_async_waits, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfAsyncWaits, "presents that waited for an in-flight async flip to latch");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_async_drops, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfAsyncDrops, "queued async frames dropped or replaced");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_early_done, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfEarlyDone, "multi-buffer frames early-completed for 90Hz pipelining");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_scanout_waits, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfScanoutWaits, "nvXeWsMark writes blocked by frontbuffer scanout barrier (2-buffer safety)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_scanout_timeouts, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfScanoutTimeouts, "frontbuffer scanout barrier safety timeouts");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_hdmi_copy_hold_waits, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntHdmiCopyHoldWaits, "nvXeWsMark writes blocked by HDMI async memcpy source-surface hold");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_hdmi_copy_hold_timeouts, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntHdmiCopyHoldTimeouts, "HDMI async memcpy source-surface hold safety timeouts");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_hdmi_copy_raced, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntHdmiCopyRaced, "HDMI async copies aborted because source surface write generation changed mid-copy");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_wake_rebinds, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfWakeRebinds, "GGTT slot invalidation + re-pin cycles after sleep/wake or PTE mismatch");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_sleep_events, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfSleepEvents, "sleep/display-off transitions handled by XeGfxAccel");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_wake_events, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfWakeEvents, "wake/display-on transitions handled by XeGfxAccel");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_clwb_partial, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfClwbPartial, "CLWB flushes narrowed to verified partial dirty-rect bounds after first full flush");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_clwb_full, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfClwbFull, "full-surface CLWB/CLFLUSHOPT flushes (first-map/home/absent-dirty-rect/mode!=2)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_clwb_unknown, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfClwbUnknown, "mode 3 full write-backs without comparable CPU write numbers");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_clwb_seed, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfClwbSeed, "mode 3 full write-backs for changed CPU write number");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_clwb_skipped, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfClwbSkipped, "mode 3 write-backs skipped on unchanged CPU write number");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_clwb_lines, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfClwbLines, "total 64-byte cache lines flushed by xeflip CLWB/CLFLUSHOPT");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_rx_partial, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyRxPartial, "Selector 1 pending marks received with valid packed partial dirty rect");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_rx_full, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyRxFull, "Selector 1 pending marks received without valid partial dirty rect (full)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_absent, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyAbsent, "nvXeFlip consumes where neither dstSid nor srcSid had a Selector 1 dirty entry");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_full, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyFull, "nvXeFlip consumes where dstSid or srcSid was sticky-full");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_partial, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyPartial, "nvXeFlip consumes where dstSid/srcSid pair yielded a valid partial dirty rect");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_pair_split, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyPairSplit, "nvXeFlip companion-pair consumes where one side was partial and the other sticky-full");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_rx_full_no_arg, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyRxFullNoArg, "Selector 1 full marks with no rect/band argument");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_rx_full_band_all, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyRxFullBandAll, "Selector 1 full marks with bandMask == ~0ull");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_rx_full_bad_rect, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyRxFullBadRect, "Selector 1 full marks from invalid/empty packed rect");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_xeflip_dirty_sticky_poisoned, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntXfDirtyStickyPoisoned, "Selector 1 full marks that overwrote an existing partial entry on the same sid");

#ifdef NMX_XEGFX
static IOLock *nvXeGtLock(void);
static int nvautogt_boost_sysctl SYSCTL_HANDLER_ARGS
{
    int v = gXeAutoGtBoost;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    const int next = v ? 1 : 0;
    const int prev = gXeAutoGtBoost;
    gXeAutoGtBoost = next;
    if (prev && !next) {
        if (IOLock *l = gXeGtLock) {
            IOLockLock(l);
            xf_autogt_on_idle(&gXeGtState);
            nvXeLiftResetLocked();
            __atomic_store_n(&gXeGtTier, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&gXeGtUtilTier, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&gXeReadyEmaUs, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
            gXeGtIdleArmed = false;
            gXeGtDesiredMhz = gXeAutoGtIdleMhz;
            gXeGtBoostDesiredMhz = xf_autogt_boost_for_target_ex(1, gXeAutoGtIdleMhz, gXeAutoGtBattMaxMhz);
            IOLockUnlock(l);
        }
        nvXeGtSyncFloor();
    }
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_auto_gt_boost, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0,
            nvautogt_boost_sysctl, "I",
            "1 = dynamically raise GT clock floor during active flips and drop to idle after nvaccel_auto_gt_idle_ms");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_high_mhz, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeAutoGtHighMhz, 0,
           "GT floor MHz requested during active WindowServer flips");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_batt_max_mhz, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeAutoGtBattMaxMhz, 0,
           "maximum GT floor/boost MHz on Battery for auto_gt (default 2200)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_cpu_floor_mhz, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeCpuFloorMhz, 0,
           "minimum P-core MHz while the panel is animating, through MeteorLakeTopo (0 = off)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_idle_mhz, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeAutoGtIdleMhz, 0,
           "GT floor MHz restored when idle (0 = i915 RPn minimum)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_idle_ms, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeAutoGtIdleMs, 0,
           "idle ms before dropping GT floor back to nvaccel_auto_gt_idle_mhz");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_tier, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeGtTier, 0,
           "current effective demand-driven auto_gt tier (0=autonomous SLPC, 1=mid, 2=high, 3=RP0 burst)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_util_tier, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeGtUtilTier, 0,
           "current GPU-accounting utilization auto_gt tier (0..3) for direct /dev/dri workloads");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_ema_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeReadyEmaUs, 0,
           "EWMA of worker ready_us driving auto_gt tier selection");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_lift_mhz, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeGtLiftApplied, 0,
           "GT floor MHz on battery while a display misses refreshes because of the GPU (0 = none)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_auto_gt_ac, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeOnAC, 0,
           "cached AC power state (1=AC, 0=Battery) refreshed every 5s from IOPMPowerSource");
// A CPU lock of a surface waits for the GPU jobs that use it (xeflip_lock_jobs.h). Off by default: 0.9.36 counted references of
// resources without the accelerator lock, and the kernel panicked (2027-01-01, CHANGELOG.md, r115). 0.9.37 does not.
static int gLockWait = 0;
static struct XfJobs gLockJobs;
static IOLock *gLockJobsLock;
static uint32_t gLockJobsUsed;   // gLockJobs.used, for a look without the lock
static SInt64 gCntLockWaits, gCntLockWaitUs, gCntLockWaitMaxUs, gCntLockWaitLimit, gCntLockLost, gCntLockRefused;
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_lock_wait_waits, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntLockWaits, "CPU locks of a surface that waited for the GPU");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_lock_wait_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntLockWaitUs, "total us of these waits");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_lock_wait_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntLockWaitMaxUs, "longest of these waits, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_lock_wait_limit, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntLockWaitLimit, "waits that gave up at the limit");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_lock_wait_jobs, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gLockJobsUsed, 0, "surfaces of the GPU jobs that run now");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_lock_wait_lost, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntLockLost, "GPU jobs whose end never came");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_lock_wait_refused, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntLockRefused, "jobs without room in the list, and surfaces that cannot call for a wait");
static void nvXeLockJobsDrop(uint64_t client);
static int nvlock_wait_sysctl SYSCTL_HANDLER_ARGS
{
    int v = __atomic_load_n(&gLockWait, __ATOMIC_ACQUIRE);
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    __atomic_store_n(&gLockWait, v ? 1 : 0, __ATOMIC_RELEASE);
    if (!v) nvXeLockJobsDrop(0ull);
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_lock_wait, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0, nvlock_wait_sysctl, "I",
            "1 = IOSurfaceLock waits for the GPU jobs that use the surface (caused a kernel panic, see CHANGELOG.md), 0 = never (default). Also a boot-arg");
static IOLock *xfForeignLock(void);
static int nvforeign_on_sysctl SYSCTL_HANDLER_ARGS
{
    int v = __atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE);
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    const int next = v ? 1 : 0;
    if (IOLock *l = xfForeignLock()) {
        IOLockLock(l);
        __atomic_store_n(&gForeignSurfOn, next, __ATOMIC_RELEASE);
        if (!next && gForeignTable.activeWaiters > 0u)
            IOLockWakeup(l, (event_t)&gForeignTable, false);
        IOLockUnlock(l);
    } else {
        __atomic_store_n(&gForeignSurfOn, next, __ATOMIC_RELEASE);
    }
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_foreign_surf_on, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0,
            nvforeign_on_sysctl, "I", "1 = cross-process foreign IOSurface GPU fence enabled; 0 = off");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_active_frame_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gXeActiveFrameUs, 0,
           "active display frame period T_vbl_us across live heads, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_foreign_surf_wait_max_us, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gForeignSurfWaitMaxUs, 0,
           "soft wait for foreign IOSurface GPU holds, us (0 = adaptive 0.85*T_vbl clamped 4500..16000, >0 = manual clamped 100..50000)");
static int nvforeign_wait_eff_sysctl SYSCTL_HANDLER_ARGS
{
    int v = (int)nvXeForeignWaitMaxUs(nvXeHeadFrameUs(4u));
    return sysctl_handle_int(oidp, &v, 0, req);
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_foreign_surf_wait_eff_us, CTLTYPE_INT | CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0,
            nvforeign_wait_eff_sysctl, "I", "effective foreign IOSurface soft wait timeout, us (adaptive or manual)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_foreign_surf_stale_ms, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gForeignSurfStaleMs, 0,
           "stale/orphaned foreign IOSurface idle limit, ms (default 200, clamped 20..2000; no-progress limit 5x)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_marks, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfMarks,
            "foreign IOSurface MARK_PENDING holds recorded");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_waits, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfWaits,
            "foreign IOSurface contended waits");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_wait_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfWaitUs,
            "total us spent waiting on foreign IOSurface GPU holds");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_timeouts, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfTimeouts,
            "foreign IOSurface soft wait timeouts (independent of hold expiry)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_expired, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfExpired,
            "stale/orphaned foreign IOSurface holds expired by idle or no-progress age");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_evicted, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfEvicted,
            "active foreign IOSurface slots/owners evicted by LRU under pressure");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_cap_drop, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfCapDrop,
            "foreign IOSurface batches rejected at slot, owner or depth limits");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_foreign_surf_deadlocks, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntForeignSurfDeadlocks,
            "foreign IOSurface AB-BA wait cycles broken immediately without waiting for timeout");
#endif
static void nvXeFlipSysctls(void)
{
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip);          sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_sync);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_pipe);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_surfaces);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_missed);
    PE_parse_boot_argn("nvaccel_lock_wait", &gLockWait, sizeof gLockWait);
    sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait);          sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_waits);
    sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_us);       sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_max_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_limit);    sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_jobs);
    sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_lost);     sysctl_register_oid(&sysctl__debug_nvaccel_lock_wait_refused);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_no_third);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_hold_max_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_idle_ms);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_last_why); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_map_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_flip_us);  sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_ws_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_ready_us); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_cache_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_txn_opts); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_plane_opts);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_txn_dirty_bits);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_samples); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_ready_total_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_ready_max_us); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_cache_total_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_cache_max_us); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_latch_total_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_latch_max_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_gap_samples);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_gap_total_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_gap_max_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_submit_dsl_total);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_ready_dsl_total);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_latch_dsl_total);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_wake_total_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_flips);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_maps);     sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_homes);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_idle_homes); sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_kept);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_copied);   sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_ggtt);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_async_waits);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_async_drops);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_early_done);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_scanout_waits);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_scanout_timeouts);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_copy_hold_waits);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_copy_hold_timeouts);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_copy_raced);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_wake_rebinds);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_sleep_events);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_wake_events);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb_partial);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb_full);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb_skipped);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb_seed);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb_unknown);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_clwb_lines);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_rx_partial);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_rx_full);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_absent);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_full);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_partial);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_pair_split);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_rx_full_no_arg);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_rx_full_band_all);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_rx_full_bad_rect);
    sysctl_register_oid(&sysctl__debug_nvaccel_xeflip_dirty_sticky_poisoned);
#ifdef NMX_XEGFX
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_boost);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_high_mhz);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_batt_max_mhz);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_idle_mhz);
    sysctl_register_oid(&sysctl__debug_nvaccel_cpu_floor_mhz); sysctl_register_oid(&sysctl__debug_nvaccel_cpu_lift);
    if (!gXeSymCpuFlip) gXeSymCpuFlip = OSSymbol::withCStringNoCopy("mtlDisplayFlip");
    if (OSDictionary *m = gXeCpuTopo || !gXeSymCpuFlip ? nullptr : IOService::serviceMatching("MeteorLakeTopo")) {
        gXeCpuTopo = IOService::copyMatchingService(m);
        m->release();
    }
    IOLog("XeGfxAccel: CPU clock floor while animating: %s\n", gXeCpuTopo ? "on" : "MeteorLakeTopo not found");
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_idle_ms);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_tier);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_util_tier);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_ema_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_ac);
    sysctl_register_oid(&sysctl__debug_nvaccel_auto_gt_lift_mhz);
    sysctl_register_oid(&sysctl__debug_nvaccel_active_frame_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_on);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_wait_max_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_wait_eff_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_stale_ms);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_marks);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_waits);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_wait_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_timeouts);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_expired);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_evicted);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_cap_drop);
    sysctl_register_oid(&sysctl__debug_nvaccel_foreign_surf_deadlocks);
#endif
}

static bool xfNo(int why)
{
    gXfLastWhy = why; OSAddAtomic64(1, &gCntXfCopied);
    if (gXfLogs < 16) { gXfLogs++; ALOG("xeflip: frame copied instead (reason %d, see debug.nvaccel_xeflip_last_why)", why); }
    return false;
}
static IOLock *xfLock(void)
{
    if (!gXfLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXfLock)) IOLockFree(l); }
    return gXfLock;
}
static IOLock *xfLatchLock(void)
{
    if (!gXfLatchLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXfLatchLock)) IOLockFree(l); }
    return gXfLatchLock;
}
static IOLock *xfIdleLock(void)
{
    if (!gXfIdleLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXfIdleLock)) IOLockFree(l); }
    return gXfIdleLock;
}
static void xfPausePipeBudget(volatile unsigned char *bar, int pipe, unsigned n, unsigned long long t0)
{
    uint64_t remUs = XF_SHOW_MAX_WAIT_US;
    if (t0 != 0ull) {
        const uint64_t elapsed = nvXeUs((uint64_t)t0);
        if (elapsed >= XF_SHOW_MAX_WAIT_US)
            return;
        remUs = XF_SHOW_MAX_WAIT_US - elapsed;
    }
    const xf_u32 vh = ((xf_rd(bar, XF_PLANE_SIZE(pipe)) >> 16) & 0xffffu) + 1u;
    const xf_u32 ln = xf_rd(bar, XF_PIPEDSL(pipe)) & 0xfffffu;
    const xf_u32 vtot = xf_vtotal_from_reg(vh, xf_rd(bar, XF_TRANS_VTOTAL(pipe)));
    const xf_u32 frameUs = nvXeHeadFrameUs(4u);
    xf_u32 waitUs = 0u;
    const xf_u32 edge = xf_blank_start(bar, pipe, vh, vtot);
    const int action = xf_latch_pause_plan_ex(edge, ln, n, frameUs, vtot, &waitUs);
    if ((uint64_t)waitUs > remUs)
        waitUs = (xf_u32)remUs;
    if (waitUs == 0u)
        return;
    if (action == 1 || (action == 2 && remUs < 1000ull)) {
        if (IOLock *ll = xfLatchLock()) {
            uint64_t dl = 0;
            clock_interval_to_deadline(waitUs, kMicrosecondScale, &dl);
            IOLockLock(ll);
            IOLockSleepDeadline(ll, (event_t)&gXfLatchLock, dl, THREAD_UNINT);
            IOLockUnlock(ll);
            return;
        }
        IODelay(waitUs >= 350u ? 50u : (waitUs >= 15u ? 15u : waitUs));
    } else if (action == 0) {
        IODelay(waitUs);
    } else {
        IOSleep(1);
    }
}
struct XfAsync {
    void *pipe;
    IOService *fb;
    IOSurface *s;
    unsigned int waitSid;
    unsigned int dstSid;
    unsigned int origSid;
    unsigned int txnId;
    int slot;
    uint8_t curEarlyDone;
    volatile SInt32 busy;
    volatile SInt32 stop;
    volatile SInt32 hasNext;
    volatile SInt32 inRun;
    int curSlot;
    int nextSlot;
    IOSurface *nextS;
    unsigned int nextWaitSid;
    unsigned int nextDstSid;
    unsigned int nextOrigSid;
    unsigned int nextTxnId;
    void *nextPipe;
    IOService *nextFb;
    struct thread_call *call;
    thread_t workerThread;
    uint64_t subAbs;
    uint64_t nextSubAbs;
};
static XfAsync gXfAs = {
    nullptr, nullptr, nullptr, 0, 0, 0, 0, -1, 0, 0, 0, 0, 0, -1, -1,
    nullptr, 0, 0, 0, 0, nullptr, nullptr, nullptr, nullptr, 0, 0
};
static struct XfAhead gXfAhead;                      // under gXfAsLock
static IOLock *gXfAsLock;
static IOLock *xfAsLock(void)
{
    if (!gXfAsLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXfAsLock)) IOLockFree(l); }
    return gXfAsLock;
}
static inline uint64_t nvXeUsBetween(uint64_t from, uint64_t to)
{
    uint64_t ns = 0ull;
    if (to > from) absolutetime_to_nanoseconds(to - from, &ns);
    return ns / 1000ull;
}
static void xfAheadPresentLocked(uint32_t sid, uint64_t now, uint32_t frameUs)
{
    xfAheadSubmit(&gXfAhead, sid, nvXeUsBetween(__atomic_load_n(&gXfLastLatchAbs, __ATOMIC_ACQUIRE), now), frameUs);
    __atomic_store_n(&gXfSurfaces, xfAheadSurfaces(&gXfAhead), __ATOMIC_RELAXED);
    if (gXeFlipPipe == 2 && gXfAhead.early != 0u) OSAddAtomic64(1, &gCntXfNoThird);
}
static bool xfShowShouldAbort(unsigned long long t0, unsigned int n)
{
    (void)n;
    if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u)
        return true;
    if (t0 == 0ull)
        return false;
    return nvXeUs((uint64_t)t0) >= XF_SHOW_MAX_WAIT_US;
}
static bool xfAsyncAnyBusy(void)
{
    return __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0;
}
static bool xfAsyncBusy(const void *pipe, unsigned int txnId = 0u)
{
    if (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) == 0) return false;
    IOLock *al = gXfAsLock;
    if (!al) return __atomic_load_n(&gXfAs.pipe, __ATOMIC_ACQUIRE) == pipe;
    IOLockLock(al);
    const int isBusy = xfPipeQueryBusy(__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0 ? 1 : 0,
                                       gXfAs.pipe == pipe ? 1 : 0,
                                       gXfAs.nextPipe == pipe ? 1 : 0,
                                       __atomic_load_n(&gXfAs.hasNext, __ATOMIC_ACQUIRE) != 0 ? 1 : 0,
                                       gXfAs.curEarlyDone ? 1 : 0,
                                       gXfAs.txnId,
                                       gXfAs.nextTxnId,
                                       txnId);
    IOLockUnlock(al);
    return isBusy != 0;
}
static void xfAsyncDrain(bool dropNext)
{
    if (__atomic_load_n(&gXfAs.workerThread, __ATOMIC_ACQUIRE) == current_thread()) return;
    IOLock *al = xfAsLock();
    if (!al) { xfScanoutHoldClear(); return; }
    IOSurface *drop = nullptr;
    void *dropPipe = nullptr;
    IOService *dropFb = nullptr;
    int curBusyAtDrop = 0;
    int curEarlyAtDrop = 0;
    int dropPipeEqCurAtDrop = 0;
    IOLockLock(al);
    if (dropNext && gXfAs.nextS) {
        curBusyAtDrop = __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0 ? 1 : 0;
        curEarlyAtDrop = gXfAs.curEarlyDone != 0u ? 1 : 0;
        drop = gXfAs.nextS; gXfAs.nextS = nullptr; gXfAs.nextSlot = -1;
        gXfAs.nextWaitSid = 0; gXfAs.nextDstSid = 0; gXfAs.nextOrigSid = 0; gXfAs.nextTxnId = 0;
        dropPipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
        dropPipeEqCurAtDrop = (dropPipe != nullptr && dropPipe == gXfAs.pipe) ? 1 : 0;
        dropFb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
        __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
        IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
    }
    uint64_t dl = 0; clock_interval_to_deadline(600, kMillisecondScale, &dl); /* > kSurfGpuWaitMs (500 ms) */
    while (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) && mach_absolute_time() < dl) {
        uint64_t step = 0; clock_interval_to_deadline(1, kMillisecondScale, &step);
        if (step > dl) step = dl;
        IOLockSleepDeadline(al, (event_t)&gXfAs.busy, step, THREAD_UNINT);
    }
    const int busyAfterDrain = __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0 ? 1 : 0;
    if (!busyAfterDrain)
        xfScanoutHoldClear();
    IOLockUnlock(al);
    if (drop) ((OSObject *)drop)->release();
    if (dropPipe) {
        if (xfPipeShouldSignalDrainDrop(1, curBusyAtDrop, curEarlyAtDrop,
                                        dropPipeEqCurAtDrop, busyAfterDrain))
            _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(dropPipe, nullptr);
        ((OSObject *)dropPipe)->release();
    }
    if (dropFb) dropFb->release();
}
static inline __attribute__((always_inline)) size_t xfClwbRange(uintptr_t start, uintptr_t end)
{
    if (end <= start) return 0u;
    uintptr_t a = start;
    while (end - a >= 512u) {
        __asm__ volatile(
            "clwb   0(%0)\n\t"
            "clwb  64(%0)\n\t"
            "clwb 128(%0)\n\t"
            "clwb 192(%0)\n\t"
            "clwb 256(%0)\n\t"
            "clwb 320(%0)\n\t"
            "clwb 384(%0)\n\t"
            "clwb 448(%0)"
            :: "r"(a) : "memory");
        a += 512u;
    }
    for (; a < end; a += 64u) {
        __asm__ volatile("clwb (%0)" :: "r"(a) : "memory");
    }
    return ((end - start) + 63u) >> 6;
}
static inline __attribute__((always_inline)) size_t xfClflushoptRange(uintptr_t start, uintptr_t end)
{
    if (end <= start) return 0u;
    uintptr_t a = start;
    while (end - a >= 512u) {
        __asm__ volatile(
            "clflushopt   0(%0)\n\t"
            "clflushopt  64(%0)\n\t"
            "clflushopt 128(%0)\n\t"
            "clflushopt 192(%0)\n\t"
            "clflushopt 256(%0)\n\t"
            "clflushopt 320(%0)\n\t"
            "clflushopt 384(%0)\n\t"
            "clflushopt 448(%0)"
            :: "r"(a) : "memory");
        a += 512u;
    }
    for (; a < end; a += 64u) {
        __asm__ volatile("clflushopt (%0)" :: "r"(a) : "memory");
    }
    return ((end - start) + 63u) >> 6;
}
static inline __attribute__((always_inline)) size_t xfFlushRegion(uintptr_t base, size_t mapLen,
                                                                  uint32_t W, uint32_t H, size_t pitch,
                                                                  const XfClwbRect &dirty, int clwbMode)
{
    if (!clwbMode || !base || !W || !H || !pitch || !mapLen) return 0u;
    if ((size_t)H > mapLen / pitch) return 0u;
    const size_t fullBytes = (size_t)H * pitch;
    if (!fullBytes || fullBytes > mapLen || base > (uintptr_t)-1 - fullBytes) return 0u;
    size_t lines = 0u;
    if (clwbMode == 2) {
        if (!dirty.valid) return 0u;
        if (dirty.bandMask != 0ull && !dirty.isFull) {
            const uint32_t x0 = (dirty.x0 < W) ? dirty.x0 : 0u;
            const uint32_t x1 = (dirty.x1 <= W && dirty.x1 > x0) ? dirty.x1 : W;
            const size_t bx0 = (size_t)x0 * 4u;
            size_t bx1 = (size_t)x1 * 4u;
            if (bx1 > pitch) bx1 = pitch;
            const bool fullWidth = (bx0 >= bx1) ||
                ((base & 63ull) == 0u && (bx0 & ~63ull) == 0u && ((bx1 + 63ull) & ~63ull) >= pitch);
            uint32_t b = 0u;
            while (b < XF_CLWB_BANDS) {
                while (b < XF_CLWB_BANDS && ((dirty.bandMask >> b) & 1ull) == 0ull) b++;
                if (b >= XF_CLWB_BANDS) break;
                const uint32_t b0 = b;
                while (b + 1u < XF_CLWB_BANDS && ((dirty.bandMask >> (b + 1u)) & 1ull) != 0ull) b++;
                const uint32_t b1 = b++;
                const uint32_t r0 = xfBandRowStart(b0, H);
                const uint32_t r1 = xfBandRowEnd(b1, H);
                if (r1 > r0) {
                    if (fullWidth) {
                        const uintptr_t start = (base + (size_t)r0 * pitch) & ~63ull;
                        const uintptr_t end   =  base + (size_t)r1 * pitch;
                        lines += xfClwbRange(start, end);
                    } else {
                        for (uint32_t y = r0; y < r1; y++) {
                            const uintptr_t row   = base + (size_t)y * pitch;
                            const uintptr_t start = (row + bx0) & ~63ull;
                            const uintptr_t end   =  row + bx1;
                            lines += xfClwbRange(start, end);
                        }
                    }
                }
            }
            if (lines > 0u)
                __asm__ volatile("sfence" ::: "memory");
        } else {
            const uint32_t x0 = dirty.x0 < W ? dirty.x0 : W;
            const uint32_t x1 = dirty.x1 <= W ? dirty.x1 : W;
            const uint32_t y0 = dirty.y0 < H ? dirty.y0 : H;
            const uint32_t y1 = dirty.y1 <= H ? dirty.y1 : H;
            if (x0 >= x1 || y0 >= y1) return 0u;
            const size_t bx0 = (size_t)x0 * 4u;
            size_t bx1 = (size_t)x1 * 4u;
            if (bx1 > pitch) bx1 = pitch;
            if (bx0 >= bx1) return 0u;
            if ((base & 63ull) == 0u && (bx0 & ~63ull) == 0u && ((bx1 + 63ull) & ~63ull) >= pitch) {
                const uintptr_t start = (base + (size_t)y0 * pitch) & ~63ull;
                const uintptr_t end   =  base + (size_t)y1 * pitch;
                lines = xfClwbRange(start, end);
            } else {
                for (uint32_t y = y0; y < y1; y++) {
                    const uintptr_t row   = base + (size_t)y * pitch;
                    const uintptr_t start = (row + bx0) & ~63ull;
                    const uintptr_t end   =  row + bx1;
                    lines += xfClwbRange(start, end);
                }
            }
            __asm__ volatile("sfence" ::: "memory");
        }
    } else if (clwbMode == 3) {
        lines = xfClwbRange(base & ~63ull, base + fullBytes);
        __asm__ volatile("sfence" ::: "memory");
    } else {
        lines = xfClflushoptRange(base & ~63ull, base + fullBytes);
        __asm__ volatile("sfence" ::: "memory");
    }
    return lines;
}
// lock held (gXfLock): swap retained gXfFb, returning previous fb for release outside lock
static IOService *xfSwapFbLocked(IOService *fb)
{
    if (gXfFb == fb) return nullptr;
    IOService *old = gXfFb;
    if (fb) fb->retain();
    gXfFb = fb;
    return old;
}
static void nvXeLiftFrame(unsigned d, uint64_t gpuUs, uint64_t cpuUs, bool missed, uint32_t frameUs);
static inline void xfPostLatchHousekeep(bool ok, SInt64 flipNum, int slot, int flipUs, int readyUs, uint64_t cpuUs, bool missed, uint32_t frameUs)
{
    if (!ok) return;
    if (flipNum < 3 || flipNum == 600) ALOG("xeflip: async frame #%lld on panel (slot %d, %d us to latch, boot 0x%08x)",
                                            (long long)flipNum + 1, slot, flipUs, gXf.boot);
    if (!__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) &&
        !__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE)) xfArmIdle();
#ifdef NMX_XEGFX
    nvXeGtPromoteAfterReady();
    nvXeLiftFrame(0u, (uint64_t)readyUs, cpuUs, missed, frameUs);
#endif
}
// Called after xfAsyncRun clears gXfAs.busy=0 and unlocks al: if wake rebind or shutdown deferred
// slot invalidation while this worker was still alive beyond the bounded drain, execute it now.
static void xfFlushPendingRebindInvalidate(void)
{
    if (__atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) == 0u) return;
    IOLock *l = gXfLock;
    if (!l) return;
    IOLockLock(l);
    bool doFlush = false;
    bool drop = false;
    bool doShutdown = false;
    if (IOLock *al = gXfAsLock) {
        IOLockLock(al);
        if (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) == 0 &&
            __atomic_exchange_n(&gXfPendingRebindInvalidate, 0u, __ATOMIC_ACQ_REL) != 0u) {
            drop = (__atomic_exchange_n(&gXfPendingRebindDropPlacement, 0u, __ATOMIC_ACQ_REL) != 0u);
            doShutdown = (__atomic_exchange_n(&gXfPendingShutdownCleanup, 0u, __ATOMIC_ACQ_REL) != 0u);
            doFlush = true;
        }
        IOLockUnlock(al);
    } else if (!xfAsyncAnyBusy() &&
               __atomic_exchange_n(&gXfPendingRebindInvalidate, 0u, __ATOMIC_ACQ_REL) != 0u) {
        drop = (__atomic_exchange_n(&gXfPendingRebindDropPlacement, 0u, __ATOMIC_ACQ_REL) != 0u);
        doShutdown = (__atomic_exchange_n(&gXfPendingShutdownCleanup, 0u, __ATOMIC_ACQ_REL) != 0u);
        doFlush = true;
    }
    if (doFlush) {
        XfPipeHwState hw = xfProbePipeHwState(gXf.bar, gXf.pipe);
        if (doShutdown) {
            if (hw.pipeOn && !hw.mmioUnknown && gXf.boot) {
                (void)xf_home(&gXf);
                hw = xfProbePipeHwState(gXf.bar, gXf.pipe);
            }
            xfInvalidateAllLocked(false, !hw.mmioUnknown, hw, true);
            xf_forget(&gXf);
        } else {
            xfInvalidateAllLocked(drop, true, hw);
        }
    }
    IOLockUnlock(l);
}
// Both paths consume damage even when mode 3 can skip. Freeze the sample
// under xfLock before the worker releases it for the actual write-back.
static bool xfTakeFlushLocked(int i, uint32_t w, uint32_t h, int mode,
                              IOSurface *s, uint32_t waitSid, XfClwbRect *rect)
{
    XfClwbSlot *sl = &gXfClwbSlot[i];
    if (!xfClwbSlotTakeFlush(sl, w, h, mode, rect)) return false;
    if (mode != 3) return true;
    XfClwbStamp stamp = {};
    const uint32_t dstSid = s->getSurfaceID();
    if (waitSid && waitSid != dstSid) nvSurfTakeSeed(waitSid, nullptr, nullptr);
    const bool same = dstSid == waitSid && dstSid == gXfSlotDstSid[i] &&
                      gXfMd[i] && s->getMemoryDescriptor() == gXfMd[i];
    if (dstSid) nvSurfTakeSeed(dstSid, same ? s : nullptr, &stamp);
    stamp.cpuWrites = __atomic_load_n(&gXfCpuWrites[i], __ATOMIC_ACQUIRE);
    rect->before = stamp;
    switch (xfClwbReason(sl, stamp)) {
        case XF_CLWB_SKIP: OSAddAtomic64(1, &gCntXfClwbSkipped); return false;
        case XF_CLWB_UNKNOWN: OSAddAtomic64(1, &gCntXfClwbUnknown); break;
        case XF_CLWB_CHANGED: OSAddAtomic64(1, &gCntXfClwbSeed); break;
        case XF_CLWB_REQUIRED: break;
    }
    return true;
}

static void xfAsyncRun(void *, void *)
{
    IOLock *al = xfAsLock();
    if (!al) return;
    __atomic_add_fetch(&gXfAs.inRun, 1, __ATOMIC_ACQ_REL);
    __atomic_store_n(&gXfAs.workerThread, current_thread(), __ATOMIC_RELEASE);
    IOLockLock(al);
    void *pipe = gXfAs.pipe;
    IOService *fb = gXfAs.fb; gXfAs.fb = nullptr;
    IOSurface *s = gXfAs.s; gXfAs.s = nullptr;
    unsigned int waitSid = gXfAs.waitSid; gXfAs.waitSid = 0;
    unsigned int dstSid = gXfAs.dstSid; gXfAs.dstSid = 0;
    unsigned int origSid = gXfAs.origSid; gXfAs.origSid = 0;
    uint8_t curEarlyDone = gXfAs.curEarlyDone;
    uint64_t subAbs = gXfAs.subAbs;
    int slot = gXfAs.slot; gXfAs.curSlot = slot;
    IOLockUnlock(al);
    if (!s) {
        IOSurface *dropS = nullptr;
        void *dropPipe = nullptr;
        IOService *dropFb = nullptr;
        IOLockLock(al);
        dropS = gXfAs.nextS; gXfAs.nextS = nullptr;
        dropPipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
        dropFb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
        gXfAs.nextSlot = -1; gXfAs.nextWaitSid = 0; gXfAs.nextDstSid = 0; gXfAs.nextOrigSid = 0; gXfAs.nextTxnId = 0;
        __atomic_store_n(&gXfAs.pipe, (void *)nullptr, __ATOMIC_RELEASE);
        gXfAs.curSlot = -1; gXfAs.txnId = 0; gXfAs.curEarlyDone = 0;
        __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXfAs.busy, 0, __ATOMIC_RELEASE);
        const bool needDeferredFlush = (__atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u);
        xfScanoutHoldClear();
        IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
        IOLockWakeup(al, (event_t)&gXfAs.busy, true);
        IOLockUnlock(al);
        __atomic_store_n(&gXfAs.workerThread, (thread_t)nullptr, __ATOMIC_RELEASE);
        if (needDeferredFlush || __atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u)
            xfFlushPendingRebindInvalidate();
        if (pipe && !curEarlyDone)
            _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(pipe, nullptr);
        if (dropPipe && (!pipe || curEarlyDone || dropPipe != pipe))
            _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(dropPipe, nullptr);
        if (dropS) ((OSObject *)dropS)->release();
        if (dropPipe) ((OSObject *)dropPipe)->release();
        if (dropFb) dropFb->release();
        if (pipe) ((OSObject *)pipe)->release();
        if (fb) fb->release();
        __atomic_sub_fetch(&gXfAs.inRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
  again:
    const uint64_t tReady = mach_absolute_time();
    if (subAbs && tReady > subAbs) OSAddAtomic64((SInt64)nvXeUs(subAbs), &gXfWakeTotalUs);
    const unsigned int checkSid = waitSid ? waitSid : s->getSurfaceID();
    const bool pipeAlivePre = (gXf.bar != nullptr &&
                               __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u &&
                               xf_pipe_on(gXf.bar, gXf.pipe) != 0);
    const bool ready = pipeAlivePre && nvSurfWaitReady(checkSid) && nvAccelSurfCopyReady(s, 4);
    const int readyUsNow = (int)nvXeUs(tReady);
    __atomic_store_n(&gXfReadyUs, readyUsNow, __ATOMIC_RELEASE);
    if (ready) {
#ifdef NMX_XEGFX
        nvXeGtRecordReady(readyUsNow);
#endif
        xfTimingAdd(&gXfReadyTotalUs, &gXfReadyMaxUs, (uint64_t)readyUsNow);
        if (gXf.bar) OSAddAtomic64((SInt64)(xf_rd(gXf.bar, XF_PIPEDSL(gXf.pipe)) & 0xfffffu), &gXfReadyDslTotal);
        int clwbMode = 0;
        uint64_t cacheUs = 0;
        bool clwbMapOk = false;
        if (slot >= 0 && slot < XF_SLOTS) {
            IOMemoryMap *m = nullptr;
            uintptr_t base = 0;
            size_t mapLen = 0, pitch = 0;
            uint32_t sw = 0, sh = 0;
            xf_u64 slotKey = 0;
            XfClwbRect flushRect = {};
            int needFlush = 0;
            bool needComplete = false;
            if (IOLock *l = xfLock()) {
                IOLockLock(l);
                clwbMode = __atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE);
                clwbMapOk = (clwbMode == 0);
                m = gXfMap[slot];
                const uint64_t sw64 = gXfGeo[slot][0];
                const uint64_t sh64 = gXfGeo[slot][1];
                const uint64_t pitch64 = gXfGeo[slot][2];
                const bool geoOk = (sw64 > 0ull && sh64 > 0ull && pitch64 >= 4ull * sw64 &&
                                    sh64 <= ((uint64_t)-1) / pitch64);
                const size_t slotBytes = geoOk ? (size_t)(sh64 * pitch64) : 0u;
                if (m && m->getVirtualAddress() != 0 && geoOk && slotBytes > 0u &&
                    (size_t)m->getLength() >= slotBytes) {
                    const bool wasFull = (gXfClwbSlot[slot].fullFlushed != 0u && gXfClwbSlot[slot].needFull == 0u);
                    base = (uintptr_t)m->getVirtualAddress();
                    mapLen = (size_t)m->getLength();
                    sw = (uint32_t)sw64;
                    sh = (uint32_t)sh64;
                    pitch = (size_t)pitch64;
                    slotKey = gXf.s[slot].key;
                    clwbMapOk = true;
                    needFlush = xfTakeFlushLocked(slot, sw, sh, clwbMode, s, checkSid, &flushRect);
                    if (needFlush) {
                        m->retain();
                        needComplete = flushRect.isFull && (clwbMode == 3 || !wasFull);
                    } else {
                        m = nullptr;
                    }
                } else if (clwbMode == 0) {
                    xfClwbSlotOnClwbDisabled(&gXfClwbSlot[slot]);
                }
                IOLockUnlock(l);
            }
            if (needFlush) {
                const uint64_t tCache = mach_absolute_time();
                const size_t lines = xfFlushRegion(base, mapLen, sw, sh, pitch, flushRect, clwbMode);
                cacheUs = nvXeUs(tCache);
                m->release();
                if (lines > 0u) {
                    OSAddAtomic64((SInt64)lines, &gCntXfClwbLines);
                    OSAddAtomic64(1, flushRect.isFull ? &gCntXfClwbFull : &gCntXfClwbPartial);
                } else {
                    clwbMapOk = false;
                }
                if (lines == 0u || needComplete) {
                    if (IOLock *l = xfLock()) {
                        IOLockLock(l);
                        if (gXf.s[slot].key == slotKey && gXfMap[slot] != nullptr &&
                            (lines == 0u || __atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE) != 0))
                            xfClwbSlotCompleteFlush(&gXfClwbSlot[slot], flushRect, sw, sh, lines > 0u ? 1 : 0);
                        IOLockUnlock(l);
                    }
                }
            }
        }
        gXfCacheUs = (int)cacheUs;
        xfTimingAdd(&gXfCacheTotalUs, &gXfCacheMaxUs, cacheUs);
        const xf_u32 want = xf_slot_addr(&gXf, slot);
        const uint64_t t1 = mach_absolute_time();
        const int pipeOnNow = (gXf.bar != nullptr &&
                               __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u &&
                               xf_pipe_on(gXf.bar, gXf.pipe) != 0) ? 1 : 0;
        const int forceSurf = (__atomic_exchange_n(&gXfForceSurfProgram, 0u, __ATOMIC_ACQ_REL) != 0u) ? 1 : 0;
        const int ok = (clwbMapOk && pipeOnNow && want != 0u) ? xf_show_ex(&gXf, want, forceSurf) : 0;
        if (!ok && forceSurf)
            __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
        const uint64_t latchAbs = mach_absolute_time();
        const uint64_t prevLatchAbs = __atomic_load_n(&gXfLastLatchAbs, __ATOMIC_ACQUIRE);
        gXfFlipUs = (int)nvXeUs(t1);
        xfTimingAdd(&gXfLatchTotalUs, &gXfLatchMaxUs, (uint64_t)gXfFlipUs);
        OSAddAtomic64(1, &gXfPresentSamples);
        if (ok && gXf.bar) OSAddAtomic64((SInt64)(xf_rd(gXf.bar, XF_PIPEDSL(gXf.pipe)) & 0xfffffu), &gXfLatchDslTotal);
        if (ok) {
            uint64_t latchNs = 0;
            absolutetime_to_nanoseconds(latchAbs, &latchNs);
            xf_rate_latch(&gXfRate, latchNs, xf_rd(gXf.bar, XF_FRMCOUNT(gXf.pipe)));
        }
        bool postLatchHousekeep = false;
        SInt64 flipNum = 0;
        if (ok) {
            IOService *oldFb = nullptr;
            IOLock *l = xfLock();
            if (l) {
                IOLockLock(l);
                gXf.front = want;
                gXf.pending = want;
                gXf.s[slot].lru = ++gXf.tick;
                oldFb = xfSwapFbLocked(fb);
                xfDrainRetiredLocked(want, true);
                IOLockUnlock(l);
            }
            if (oldFb) oldFb->release();
            __atomic_store_n(&gXfLastFlip, latchAbs, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfLastLatchAbs, latchAbs, __ATOMIC_RELEASE);
            flipNum = OSAddAtomic64(1, &gCntXfFlips);
            postLatchHousekeep = true;
        } else {
            bool homed = false;
            if (gXf.bar && gXf.boot && __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u &&
                xf_pipe_on(gXf.bar, gXf.pipe))
                homed = (xf_show(&gXf, gXf.boot) != 0);
            IOLock *l = xfLock();
            if (l) {
                IOLockLock(l);
                if (homed && gXf.boot) {
                    gXf.front = gXf.boot;
                    gXf.pending = gXf.boot;
                    xfDrainRetiredLocked(gXf.boot, true, false);
                } else if (gXf.bar && xf_pipe_on(gXf.bar, gXf.pipe)) {
                    const xf_u32 rawFailLive = xf_rd(gXf.bar, XF_PLANE_SURFLIVE(gXf.pipe));
                    if (!xf_mmio_dead(rawFailLive))
                        gXf.front = rawFailLive & ~0xfffu;
                }
                for (int j = 0; j < XF_SLOTS; j++) xfClwbSlotOnHome(&gXfClwbSlot[j]);
                IOLockUnlock(l);
            }
            xfNo(clwbMapOk ? XF_NO_LATCH : -12);
        }
        IOLockLock(al);
        struct XfPipeStepPlan plan;
        const int hasNextNow = (gXfAs.nextSlot >= 0 && gXfAs.nextS != nullptr) ? 1 : 0;
        const int abortPipe = xfPipeShouldAbort(__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) != 0,
                                                __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0,
                                                __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u,
                                                (gXf.bar != nullptr && xf_pipe_on(gXf.bar, gXf.pipe) != 0) ? 1 : 0);
        const int readyEmaSnap =
#ifdef NMX_XEGFX
            __atomic_load_n(&gXeWsReadyEmaUs, __ATOMIC_RELAXED);
#else
            0;
#endif
        const uint32_t frameUsNow = nvXeHeadFrameUs(4u);
        const uint64_t cpuUsNow = prevLatchAbs ? xfCpuPartUs(nvXeUsBetween(prevLatchAbs, subAbs), frameUsNow) : 0;
        bool missed = false;
        if (ok) {
            xfAheadLatch(&gXfAhead, curEarlyDone ? 1 : 0, nvXeUsBetween(subAbs, latchAbs), frameUsNow);
            missed = prevLatchAbs && xfMissedVblank(nvXeUsBetween(prevLatchAbs, subAbs), nvXeUsBetween(prevLatchAbs, latchAbs), frameUsNow);
            if (missed)
                OSAddAtomic64(1, &gCntXfMissed);
        }
        const int pipeModeEff = (xfAheadWantsEarly(&gXfAhead, gXeFlipPipe) && xfPipeReadyMarginSafeEx(readyEmaSnap, readyUsNow, frameUsNow)) ? 1 : 0;
        xfPipePlanStep(ok ? 1 : 0, curEarlyDone ? 1 : 0, slot,
                       hasNextNow, gXfAs.nextSlot, gXfAs.nextTxnId,
                       __atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ? 1 : 0,
                       abortPipe,
                       pipeModeEff, nvSurfGpuIsOn(),
                       (pipe == gXfAs.nextPipe) ? 1 : 0,
                       &plan);
        if (plan.promoteNext) {
            void *prevPipe = pipe;
            IOService *prevFb = fb;
            IOSurface *prevS = s;
            const int prevSlot = slot;
            const uint32_t prevDstSid = dstSid;
            const uint32_t prevOrigSid = origSid;
            const int prevFlipUs = gXfFlipUs;
            s = gXfAs.nextS; gXfAs.nextS = nullptr;
            waitSid = gXfAs.nextWaitSid; gXfAs.nextWaitSid = 0;
            dstSid = gXfAs.nextDstSid; gXfAs.nextDstSid = 0;
            origSid = gXfAs.nextOrigSid; gXfAs.nextOrigSid = 0;
            gXfAs.txnId = gXfAs.nextTxnId; gXfAs.nextTxnId = 0;
            slot = gXfAs.nextSlot; gXfAs.nextSlot = -1;
            fb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
            pipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
            __atomic_store_n(&gXfAs.pipe, pipe, __ATOMIC_RELEASE);
            subAbs = gXfAs.nextSubAbs;
            gXfAs.curSlot = slot;
            curEarlyDone = plan.nextEarlyDone ? 1u : 0u;
            gXfAs.curEarlyDone = curEarlyDone;
            __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
            /* Atomically transfer frontbuffer scanout barrier (both dstSid and origSid) to
             * newly latched front BEFORE waking WindowServer via signalTransactionInterrupt. */
            uint32_t holdDst = prevDstSid;
            uint32_t holdOrig = prevOrigSid;
            if (holdDst == dstSid || holdDst == origSid) holdDst = 0u;
            if (holdOrig == dstSid || holdOrig == origSid || holdOrig == holdDst) holdOrig = 0u;
            if (plan.holdAction == 1 && (holdDst != 0u || holdOrig != 0u))
                xfScanoutHoldSet(holdDst, holdOrig, want);
            else
                xfScanoutHoldClear();
            IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
            IOLockUnlock(al);
            /* Exact-once completion signal at the VBlank edge BEFORE deferred housekeeping. */
            if (plan.signalPrev && prevPipe)
                _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(prevPipe, nullptr);
            if (plan.signalPromotedNext && pipe) {
                OSAddAtomic64(1, &gCntXfEarlyDone);
                _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(pipe, nullptr);
            }
            ((OSObject *)prevS)->release();
            xfPostLatchHousekeep(postLatchHousekeep, flipNum, prevSlot, prevFlipUs, readyUsNow, cpuUsNow, missed, frameUsNow);
            if (prevPipe) ((OSObject *)prevPipe)->release();
            if (prevFb) prevFb->release();
            goto again;
        }
        IOSurface *dropS = gXfAs.nextS; gXfAs.nextS = nullptr;
        void *dropPipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
        IOService *dropFb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
        gXfAs.nextSlot = -1; gXfAs.nextWaitSid = 0; gXfAs.nextDstSid = 0; gXfAs.nextOrigSid = 0; gXfAs.nextTxnId = 0;
        __atomic_store_n(&gXfAs.pipe, (void *)nullptr, __ATOMIC_RELEASE);
        gXfAs.curSlot = -1; gXfAs.txnId = 0; gXfAs.curEarlyDone = 0;
        __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXfAs.busy, 0, __ATOMIC_RELEASE);
        const bool needDeferredFlush = (__atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u);
        xfScanoutHoldClear();
        IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
        IOLockWakeup(al, (event_t)&gXfAs.busy, true);
        IOLockUnlock(al);
        __atomic_store_n(&gXfAs.workerThread, (thread_t)nullptr, __ATOMIC_RELEASE);
        if (needDeferredFlush || __atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u)
            xfFlushPendingRebindInvalidate();
        /* Fire signalTransactionInterrupt FIRST at the VBlank edge before deferred housekeeping. */
        if (plan.signalPrev && pipe)
            _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(pipe, nullptr);
        if (plan.signalDroppedNext && dropPipe)
            _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(dropPipe, nullptr);
        ((OSObject *)s)->release();
        xfPostLatchHousekeep(postLatchHousekeep, flipNum, slot, gXfFlipUs, readyUsNow, cpuUsNow, missed, frameUsNow);
        if (dropS) { OSAddAtomic64(1, &gCntXfAsyncDrops); ((OSObject *)dropS)->release(); }
        if (dropPipe) ((OSObject *)dropPipe)->release();
        if (dropFb) dropFb->release();
        if (pipe) ((OSObject *)pipe)->release();
        if (fb) fb->release();
        __atomic_sub_fetch(&gXfAs.inRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
    ((OSObject *)s)->release();
    OSAddAtomic64(1, &gCntXfKept);
    IOLockLock(al);
    struct XfPipeStepPlan keptPlan;
    const int keptHasNext = (gXfAs.nextSlot >= 0 && gXfAs.nextS != nullptr) ? 1 : 0;
    const int keptAbort = xfPipeShouldAbort(__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) != 0,
                                            __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0,
                                            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u,
                                            (gXf.bar != nullptr && xf_pipe_on(gXf.bar, gXf.pipe) != 0) ? 1 : 0);
    xfPipePlanStep(0 /* prevOk=0: kept back, never early-promote */, curEarlyDone ? 1 : 0, slot,
                   keptHasNext, gXfAs.nextSlot, gXfAs.nextTxnId,
                   __atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ? 1 : 0,
                   keptAbort,
                   gXeFlipPipe, nvSurfGpuIsOn(),
                   (pipe == gXfAs.nextPipe) ? 1 : 0,
                   &keptPlan);
    {
        const uint32_t holdActiveNow = __atomic_load_n(&gXfScanoutHold.active, __ATOMIC_ACQUIRE);
        const uint32_t holdGgttNow = __atomic_load_n(&gXfScanoutHold.ggttAddr, __ATOMIC_ACQUIRE);
        const xf_u32 keptRawLive = (!keptAbort && gXf.bar != nullptr)
                                   ? xf_rd(gXf.bar, XF_PLANE_SURFLIVE(gXf.pipe))
                                   : 0xffffffffu;
        if (xfScanoutHoldShouldClearOnKept(keptAbort, holdActiveNow, holdGgttNow, keptRawLive))
            xfScanoutHoldClear();
    }
    if (keptPlan.promoteNext) {
        void *prevPipe = pipe;
        IOService *prevFb = fb;
        s = gXfAs.nextS; gXfAs.nextS = nullptr;
        waitSid = gXfAs.nextWaitSid; gXfAs.nextWaitSid = 0;
        dstSid = gXfAs.nextDstSid; gXfAs.nextDstSid = 0;
        origSid = gXfAs.nextOrigSid; gXfAs.nextOrigSid = 0;
        gXfAs.txnId = gXfAs.nextTxnId; gXfAs.nextTxnId = 0;
        slot = gXfAs.nextSlot; gXfAs.nextSlot = -1;
        fb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
        pipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
        __atomic_store_n(&gXfAs.pipe, pipe, __ATOMIC_RELEASE);
        subAbs = gXfAs.nextSubAbs;
        gXfAs.curSlot = slot;
        curEarlyDone = keptPlan.nextEarlyDone ? 1u : 0u;
        gXfAs.curEarlyDone = curEarlyDone;
        __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
        IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
        IOLockUnlock(al);
        if (prevPipe) {
            if (keptPlan.signalPrev)
                _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(prevPipe, nullptr);
            ((OSObject *)prevPipe)->release();
        }
        if (prevFb) prevFb->release();
        goto again;
    }
    IOSurface *dropS = gXfAs.nextS; gXfAs.nextS = nullptr;
    void *dropPipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
    IOService *dropFb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
    gXfAs.nextSlot = -1; gXfAs.nextWaitSid = 0; gXfAs.nextDstSid = 0; gXfAs.nextOrigSid = 0; gXfAs.nextTxnId = 0;
    __atomic_store_n(&gXfAs.pipe, (void *)nullptr, __ATOMIC_RELEASE);
    gXfAs.curSlot = -1; gXfAs.txnId = 0; gXfAs.curEarlyDone = 0;
    __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfAs.busy, 0, __ATOMIC_RELEASE);
    const bool needDeferredFlushKept = (__atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u);
    /* r74: Unconditionally clear gXfScanoutHold on kept-to-idle exit (matches ok-to-idle
     * and xeflip_pipe.h holdAction==0) so WS never stalls 60 ms with no worker running. */
    xfScanoutHoldClear();
    IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
    IOLockWakeup(al, (event_t)&gXfAs.busy, true);
    IOLockUnlock(al);
    __atomic_store_n(&gXfAs.workerThread, (thread_t)nullptr, __ATOMIC_RELEASE);
    if (needDeferredFlushKept || __atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u)
        xfFlushPendingRebindInvalidate();
    if (keptPlan.signalPrev && pipe)
        _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(pipe, nullptr);
    if (keptPlan.signalDroppedNext && dropPipe)
        _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(dropPipe, nullptr);
    if (dropS) { OSAddAtomic64(1, &gCntXfAsyncDrops); ((OSObject *)dropS)->release(); }
    if (dropPipe) ((OSObject *)dropPipe)->release();
    if (dropFb) dropFb->release();
    if (pipe) ((OSObject *)pipe)->release();
    if (fb) fb->release();
    __atomic_sub_fetch(&gXfAs.inRun, 1, __ATOMIC_ACQ_REL);
}
// lock held: the slot's surface is let go (its range keeps our entries until the slot is mapped again)
static void xfForgetSlotSeedsLocked(int i)
{
    if (gXfSlotDstSid[i]) nvSurfTakeSeed(gXfSlotDstSid[i], nullptr, nullptr);
    if (gXfSlotOrigSid[i] && gXfSlotOrigSid[i] != gXfSlotDstSid[i])
        nvSurfTakeSeed(gXfSlotOrigSid[i], nullptr, nullptr);
}

static void xfRelease(int i)
{
    if (gXfMap[i]) { gXfMap[i]->release(); gXfMap[i] = nullptr; }
    if (IOMemoryDescriptor *md = __atomic_exchange_n(&gXfMd[i], nullptr, __ATOMIC_ACQ_REL)) {
        md->complete();
        md->release();
    }
    xfForgetSlotSeedsLocked(i);
    xfClwbSlotReset(&gXfClwbSlot[i]);
    __atomic_store_n(&gXfSlotDstSid[i], 0u, __ATOMIC_RELEASE);
    gXfSlotOrigSid[i] = 0u;
    gXf.s[i].key = 0;
}
// Lock held (gXfLock): release quarantined backing descriptors once PLANE_SURFLIVE has moved off
// their GGTT range (or when pipe is confirmed off with valid MMIO) so active scanout never reads unpinned pages.
static void xfDrainRetiredLocked(xf_u32 liveSurfNow, bool pipeOn, bool mmioUnknown)
{
    if (mmioUnknown) return;
    for (int r = 0; r < XF_RETIRED_SLOTS + XF_SLOTS; r++) {
        if (!gXfRetired[r].md && !gXfRetired[r].map) continue;
        if (pipeOn && (gXfRetired[r].ggttAddr == 0u || liveSurfNow == 0u || liveSurfNow == gXfRetired[r].ggttAddr)) {
            continue;
        }
        if (gXfRetired[r].map) { gXfRetired[r].map->release(); gXfRetired[r].map = nullptr; }
        if (gXfRetired[r].md)  { gXfRetired[r].md->complete(); gXfRetired[r].md->release(); gXfRetired[r].md = nullptr; }
        gXfRetired[r].ggttAddr = 0u;
    }
    XfRetiredNode **pp = &gXfRetiredOverflow;
    while (*pp) {
        XfRetiredNode *n = *pp;
        if (pipeOn && (n->item.ggttAddr == 0u || liveSurfNow == 0u || liveSurfNow == n->item.ggttAddr)) {
            pp = &n->next;
            continue;
        }
        *pp = n->next;
        if (n->item.map) n->item.map->release();
        if (n->item.md)  { n->item.md->complete(); n->item.md->release(); }
        IOFree(n, sizeof(XfRetiredNode));
    }
}
// Lock held (gXfLock): transfer a still-live slot's descriptor/map into retired quarantine instead
// of releasing its physical-page pin while PLANE_SURFLIVE may still scan it out.
static void xfQuarantineSlotLocked(int i, xf_u32 slotAddr)
{
    IOMemoryDescriptor *md = gXfMd[i];
    IOMemoryMap *map = gXfMap[i];
    __atomic_store_n(&gXfMd[i], nullptr, __ATOMIC_RELEASE);
    gXfMap[i] = nullptr;
    xfForgetSlotSeedsLocked(i);
    xfClwbSlotReset(&gXfClwbSlot[i]);
    __atomic_store_n(&gXfSlotDstSid[i], 0u, __ATOMIC_RELEASE);
    gXfSlotOrigSid[i] = 0u;
    gXf.s[i].key = 0;
    if (!md && !map) return;

    int dst = -1;
    for (int r = 0; r < XF_RETIRED_SLOTS; r++) {
        if (!gXfRetired[r].md && !gXfRetired[r].map) {
            dst = r;
            break;
        }
    }
    if (dst >= 0) {
        gXfRetired[dst].ggttAddr = slotAddr;
        gXfRetired[dst].md = md;
        gXfRetired[dst].map = map;
    } else if (XfRetiredNode *node = (XfRetiredNode *)IOMalloc(sizeof(XfRetiredNode))) {
        node->item.ggttAddr = slotAddr;
        node->item.md = md;
        node->item.map = map;
        node->next = gXfRetiredOverflow;
        gXfRetiredOverflow = node;
    } else {
        gXfRetired[XF_RETIRED_SLOTS + i] = { 0u, md, map };
        ALOG("xeflip: quarantine OOM keeping live slot 0x%08x pinned", slotAddr);
    }
}
// lock held: copy the frame on screen into the boot framebuffer, then show the boot framebuffer
static bool xfHomeWithCopy(NVAccel *a, bool drainRetired)
{
    if (!gXf.bar || !gXf.boot) return true;
    if (!xf_pipe_on(gXf.bar, gXf.pipe)) return false;
    const xf_u32 rawLive = xf_rd(gXf.bar, XF_PLANE_SURFLIVE(gXf.pipe));
    if (xf_mmio_dead(rawLive)) return false;
    const xf_u32 live = rawLive & ~0xfffu;
    gXf.front = live;
    if (xf_shows(&gXf, gXf.boot) && (!gXf.pending || gXf.pending == gXf.boot)) return true;
    const int i = xf_slot_of(&gXf, live);
    if (a && gXfFb && i >= 0 && i < XF_SLOTS && gXfMd[i]) {
        struct NVRMVramRequest q; bzero(&q, sizeof q); q.version = NVRM_VRAM_ABI_VERSION;
        if (a->askFramebufferForScanout(&q, gXfFb) == kIOReturnSuccess && q.kva && q.pitch) {
            if (IOMemoryMap *m = gXfMd[i]->map(kIOMapReadOnly)) {
                const unsigned long long w = gXfGeo[i][0], h = gXfGeo[i][1], p = gXfGeo[i][2];
                const unsigned long long rows = h < q.height ? h : q.height;
                const unsigned long long row = 4 * w < q.pitch ? 4 * w : q.pitch;
                const unsigned char *src = (const unsigned char *)m->getVirtualAddress();
                unsigned char *dst = (unsigned char *)q.kva;
                if (m->getLength() >= rows * p)
                    for (unsigned long long y = 0; y < rows; y++) memcpy(dst + y * q.pitch, src + y * p, (size_t)row);
                m->release();
            }
        }
    }
    const bool homed = xf_home(&gXf) != 0;
    if (homed) {
        for (int j = 0; j < XF_SLOTS; j++) xfClwbSlotOnHome(&gXfClwbSlot[j]);
        if (drainRetired) xfDrainRetiredLocked(gXf.boot, true);
        xfScanoutHoldClear();
    }
    return homed;
}
// WindowServer is about to draw into `sid`. CoreDisplay calls a surface free when the transaction after it completes, also
// when that frame never reached the panel (dropped after a GPU stall, refused in a mode change), so `sid` can still be on
// the panel. As in drm (a framebuffer is released after the flip that replaces it), it leaves the panel first: a frame on
// its way replaces it, or else a copy of it in the boot framebuffer does. The limit is the time after which the worker
// gives a frame up (nvSurfWaitReady, same value) and two refreshes: one because it looks once per refresh, one to spare.
// A dead panel or worker never holds WindowServer longer than that and one wait at the barrier.
static void xfPanelSurfaceLeave(uint32_t sid)
{
    IOLock *l = gXfLock;
    NVAccel *a = l ? NVAccel::retainLive() : nullptr;
    const uint32_t frameUs = nvXeHeadFrameUs(4u);
    const uint64_t start = mach_absolute_time(), limitUs = xfSurfHardWedgeNs(frameUs) / 1000ull + 2ull * frameUs;
    for (;;) {
        xfScanoutHoldWait(sid);
        if (!l) break;
        bool again = false;
        IOLockLock(l);
        const bool sleeping = __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u;
        // Asleep the registers may be off: nvXeFlipOnSleep empties the slots when it has shown the boot framebuffer.
        const xf_u32 raw = (!sleeping && gXf.bar && gXf.boot && xf_pipe_on(gXf.bar, gXf.pipe))
                           ? xf_rd(gXf.bar, XF_PLANE_SURFLIVE(gXf.pipe)) : 0xffffffffu;
        for (int i = 0; i < XF_SLOTS; i++) {
            if (gXfSlotDstSid[i] != sid && gXfSlotOrigSid[i] != sid) continue;
            if (sleeping) { again = true; break; }
            if (xf_mmio_dead(raw) || (raw & ~0xfffu) != xf_slot_addr(&gXf, i)) continue;
            if (IOLock *al = xfAsLock()) {
                IOLockLock(al);
                again = __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0;
                if (again) xfScanoutHoldSet(gXfSlotDstSid[i], gXfSlotOrigSid[i], raw);   // the worker clears it
                IOLockUnlock(al);
            }
            if (!again && a && xfHomeWithCopy(a)) OSAddAtomic64(1, &gCntXfHomes);
            break;
        }
        IOLockUnlock(l);
        if (!again || nvXeUs(start) >= limitUs) break;
        if (sleeping) IOSleep(15);
    }
    if (a) a->release();
}
static void xfIdle(void *, void *)
{
    __atomic_store_n(&gXfIdleArmedAt, 0, __ATOMIC_RELEASE);
    if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE)) return;
    __atomic_add_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
    if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE)) {
        __atomic_sub_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
    if (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE)) {
        xfArmIdle();
        __atomic_sub_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
    IOLock *l = gXfLock;
    if (!l) {
        __atomic_sub_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
    NVAccel *idleAccel = NVAccel::retainLive();
    IOLockLock(l);
    if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE)) {
        IOLockUnlock(l);
        if (idleAccel) idleAccel->release();
        __atomic_sub_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
    if (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE)) {
        IOLockUnlock(l);
        if (idleAccel) idleAccel->release();
        xfArmIdle();
        __atomic_sub_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
        return;
    }
    const uint64_t nowIdle = mach_absolute_time();
    const uint64_t lastFlip = __atomic_load_n(&gXfLastFlip, __ATOMIC_ACQUIRE);
    uint64_t ns = 0;
    if (nowIdle > lastFlip) absolutetime_to_nanoseconds(nowIdle - lastFlip, &ns);
    const uint64_t idle = (uint64_t)(gXeFlipIdleMs < 100 ? 100 : gXeFlipIdleMs) * 1000000ull;
    bool rearmIdle = false;
    if (gXf.boot && (gXf.front != gXf.boot || (gXf.pending && gXf.pending != gXf.boot))) {
        if (ns + 2000000ull >= idle) {
            if (xfHomeWithCopy(idleAccel, false))
                OSAddAtomic64(1, &gCntXfIdleHomes);
        } else {
            rearmIdle = true;
        }
    }
    {
        const XfPipeHwState hw = xfProbePipeHwState(gXf.bar, gXf.pipe);
        if (!hw.mmioUnknown && !hw.pipeOn)
            xfDrainRetiredLocked(0u, false);
    }
    if (__atomic_load_n(&gXfScanoutHold.active, __ATOMIC_ACQUIRE) != 0u) {
        const uint32_t holdGgtt = __atomic_load_n(&gXfScanoutHold.ggttAddr, __ATOMIC_ACQUIRE);
        if (holdGgtt != 0u && xfScanoutHoldLiveCleared(holdGgtt))
            xfScanoutHoldClear();
    }
    IOLockUnlock(l);
    if (idleAccel) idleAccel->release();
    if (rearmIdle) xfArmIdle();
    __atomic_sub_fetch(&gXfIdleInRun, 1, __ATOMIC_ACQ_REL);
}
static void xfArmIdle(void)
{
    if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE)) return;
    // Coalesce idle timer re-arming to at most once every ~2s (saves ~89 kernel timer reschedules/sec at 90Hz)
    const uint64_t now = mach_absolute_time();
    const uint64_t prev = __atomic_load_n(&gXfIdleArmedAt, __ATOMIC_ACQUIRE);
    if (prev && now >= prev) {
        uint64_t ns = 0; absolutetime_to_nanoseconds(now - prev, &ns);
        if (ns < 2000000000ull) return;
    }
    IOLock *il = xfIdleLock();
    if (!il) return;
    struct thread_call *fresh = nullptr;
    if (__atomic_load_n(&gXfIdleCall, __ATOMIC_ACQUIRE) == nullptr)
        fresh = thread_call_allocate(xfIdle, nullptr);
    IOLockLock(il);
    if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE)) {
        IOLockUnlock(il);
        if (fresh) thread_call_free(fresh);
        return;
    }
    if (!gXfIdleCall) {
        __atomic_store_n(&gXfIdleCall, fresh, __ATOMIC_RELEASE);
        fresh = nullptr;
    }
    struct thread_call *ic = gXfIdleCall;
    if (!ic) {
        IOLockUnlock(il);
        if (fresh) thread_call_free(fresh);
        return;
    }
    const uint64_t nowLocked = mach_absolute_time();
    const uint64_t prevLocked = __atomic_load_n(&gXfIdleArmedAt, __ATOMIC_ACQUIRE);
    if (prevLocked && nowLocked >= prevLocked) {
        uint64_t ns = 0; absolutetime_to_nanoseconds(nowLocked - prevLocked, &ns);
        if (ns < 2000000000ull) {
            IOLockUnlock(il);
            if (fresh) thread_call_free(fresh);
            return;
        }
    }
    __atomic_store_n(&gXfIdleArmedAt, nowLocked, __ATOMIC_RELEASE);
    uint64_t dl = 0; clock_interval_to_deadline((uint32_t)(gXeFlipIdleMs < 100 ? 100 : gXeFlipIdleMs), kMillisecondScale, &dl);
    thread_call_enter_delayed(ic, dl);
    IOLockUnlock(il);
    if (fresh) thread_call_free(fresh);
}
#ifdef NMX_XEGFX
static IOLock *nvXeGtLock(void)
{
    if (!gXeGtLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXeGtLock)) IOLockFree(l); }
    return gXeGtLock;
}
static IOLock *nvXeGtApplyLock(void)
{
    if (!gXeGtApplyLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXeGtApplyLock)) IOLockFree(l); }
    return gXeGtApplyLock;
}
static bool nvXeOnAcNeedsRefresh(uint64_t nowAbs)
{
    const uint64_t prev = __atomic_load_n(&gXeOnAcCheckAbs, __ATOMIC_ACQUIRE);
    if (!prev) return true;
    if (nowAbs <= prev) return false;
    uint64_t ns = 0;
    absolutetime_to_nanoseconds(nowAbs - prev, &ns);
    return ns >= 5000000000ull;
}
static bool nvXeRefreshOnAC(uint64_t nowAbs)
{
    if (!nvXeOnAcNeedsRefresh(nowAbs))
        return __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    __atomic_store_n(&gXeOnAcCheckAbs, nowAbs, __ATOMIC_RELEASE);
    bool found = false;
    bool ac = false;
    if (OSDictionary *match = IOService::serviceMatching("IOPMPowerSource")) {
        if (OSIterator *it = IOService::getMatchingServices(match)) {
            while (OSObject *o = it->getNextObject()) {
                if (IOService *ps = OSDynamicCast(IOService, o)) {
                    if (OSBoolean *b = OSDynamicCast(OSBoolean, ps->getProperty("ExternalConnected"))) {
                        found = true;
                        if (b->isTrue()) ac = true;
                    }
                }
            }
            it->release();
        }
        match->release();
    }
    const bool result = found ? ac : true;
    __atomic_store_n(&gXeOnAC, result ? 1 : 0, __ATOMIC_RELEASE);
    return result;
}
static void nvXeGtApplyFire(void *, void *)
{
    if (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE)) return;
    __atomic_add_fetch(&gXeGtApplyInRun, 1, __ATOMIC_ACQ_REL);
    if (!__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE)) {
        const uint64_t nowAbs = mach_absolute_time();
        const int prevAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE);
        const bool onAC = nvXeRefreshOnAC(nowAbs);
        if ((onAC ? 1 : 0) != (prevAC ? 1 : 0)) {
            if (IOLock *l = nvXeGtLock()) {
                const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;
                const int highMhz = gXeAutoGtHighMhz;
                const int scaledMhz = gXeAutoGtScaledMhz;
                const int idleMhz = gXeAutoGtIdleMhz;
                const int battMaxMhz = gXeAutoGtBattMaxMhz;
                IOLockLock(l);
                const int effTier = xf_autogt_effective_tier(&gXeGtState);
                const int targetMhz = xf_autogt_tier_mhz_ex(effTier, onAC ? 1 : 0, scaleActive ? 1 : 0,
                                                            highMhz, scaledMhz, idleMhz, battMaxMhz);
                gXeGtDesiredMhz = targetMhz;
                gXeGtBoostDesiredMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, targetMhz, battMaxMhz);
                IOLockUnlock(l);
            }
        }
        nvXeGtSyncFloor();
    }
    __atomic_sub_fetch(&gXeGtApplyInRun, 1, __ATOMIC_ACQ_REL);
}
static void nvXeGtScheduleApply(void)
{
    if (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE)) return;
    IOLock *l = nvXeGtLock();
    if (!l) return;
    struct thread_call *fresh = nullptr;
    if (!__atomic_load_n(&gXeGtApplyCall, __ATOMIC_ACQUIRE)) {
        fresh = thread_call_allocate_with_options(nvXeGtApplyFire, nullptr,
                                                  THREAD_CALL_PRIORITY_KERNEL,
                                                  THREAD_CALL_OPTIONS_ONCE);
    }
    struct thread_call *toFree = nullptr;
    IOLockLock(l);
    if (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) {
        toFree = fresh;
    } else {
        if (!gXeGtApplyCall && fresh) {
            __atomic_store_n(&gXeGtApplyCall, fresh, __ATOMIC_RELEASE);
            fresh = nullptr;
        } else {
            toFree = fresh;
        }
        if (gXeGtApplyCall)
            thread_call_enter(gXeGtApplyCall);
    }
    IOLockUnlock(l);
    if (toFree)
        thread_call_free(toFree);
}
static void nvXeGtIdleFire(void *, void *);
static void nvXeGtScheduleIdle(int idleMs)
{
    if (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u)
        return;
    IOLock *l = nvXeGtLock();
    if (!l) return;
    struct thread_call *fresh = nullptr;
    if (!__atomic_load_n(&gXeGtIdleCall, __ATOMIC_ACQUIRE))
        fresh = thread_call_allocate(nvXeGtIdleFire, nullptr);
    struct thread_call *toFree = nullptr;
    IOLockLock(l);
    if (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) {
        gXeGtIdleArmed = false;
        toFree = fresh;
    } else {
        if (!gXeGtIdleCall && fresh) {
            __atomic_store_n(&gXeGtIdleCall, fresh, __ATOMIC_RELEASE);
            fresh = nullptr;
        } else {
            toFree = fresh;
        }
        if (gXeGtIdleCall) {
            uint64_t dl = 0;
            clock_interval_to_deadline((uint32_t)(idleMs < 50 ? 50 : idleMs), kMillisecondScale, &dl);
            thread_call_enter_delayed(gXeGtIdleCall, dl);
        } else {
            gXeGtIdleArmed = false;
        }
    }
    IOLockUnlock(l);
    if (toFree)
        thread_call_free(toFree);
}
static void nvXeGtRecordReady(int readyUs)
{
    IOLock *l = nvXeGtLock();
    if (!l) return;
    uint64_t nowNs = 0ull;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    const uint32_t frameUs = nvXeActiveFrameUs();
    IOLockLock(l);
    const int wsEma = xf_autogt_record_ws_ready_at(&gXeGtState, readyUs, nowNs, frameUs);
    __atomic_store_n(&gXeReadyEmaUs, gXeGtState.emaUs, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeWsReadyEmaUs, wsEma, __ATOMIC_RELEASE);
    IOLockUnlock(l);
}
static bool nvXeGtCallResidentMhz(const OSSymbol *fn, int mhz)
{
    IOService *res = __atomic_load_n(&gXeGtResident, __ATOMIC_ACQUIRE);
    if (!res) {
        if (OSDictionary *m = IOService::serviceMatching("XeGfxResident")) {
            IOService *cand = IOService::copyMatchingService(m);
            m->release();
            if (cand) {
                if (!OSCompareAndSwapPtr(nullptr, cand, (void *volatile *)&gXeGtResident))
                    cand->release();
                res = __atomic_load_n(&gXeGtResident, __ATOMIC_ACQUIRE);
            }
        }
    }
    if (!res || !fn) return false;
    int err = 0;
    const IOReturn r = res->callPlatformFunction(fn, false, (void *)(uintptr_t)(unsigned)mhz, &err, nullptr, nullptr);
    return r == kIOReturnSuccess;
}
static bool nvXeGtSetFloor(int mhz)
{
    static const OSSymbol *sSymGtSetMin = nullptr;
    const OSSymbol *fn = __atomic_load_n(&sSymGtSetMin, __ATOMIC_ACQUIRE);
    if (!fn) {
        const OSSymbol *cand = OSSymbol::withCStringNoCopy("xgGtSetMin");
        if (cand && !OSCompareAndSwapPtr(nullptr, (void *)cand, (void *volatile *)&sSymGtSetMin))
            cand->release();
        fn = __atomic_load_n(&sSymGtSetMin, __ATOMIC_ACQUIRE);
    }
    return nvXeGtCallResidentMhz(fn, mhz);
}
static bool nvXeGtSetBoost(int mhz)
{
    static const OSSymbol *sSymGtSetBoost = nullptr;
    const OSSymbol *fn = __atomic_load_n(&sSymGtSetBoost, __ATOMIC_ACQUIRE);
    if (!fn) {
        const OSSymbol *cand = OSSymbol::withCStringNoCopy("xgGtSetBoost");
        if (cand && !OSCompareAndSwapPtr(nullptr, (void *)cand, (void *volatile *)&sSymGtSetBoost))
            cand->release();
        fn = __atomic_load_n(&sSymGtSetBoost, __ATOMIC_ACQUIRE);
    }
    return nvXeGtCallResidentMhz(fn, mhz);
}
static int nvXeLiftMhzLocked(void)
{
    if (!gXeAutoGtBoost || __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0) return 0;
    return gXeLift[0].mhz > gXeLift[1].mhz ? gXeLift[0].mhz : gXeLift[1].mhz;
}
// Lock hierarchy: gXeGtApplyLock -> gXeGtLock (never reverse). Serializes hardware xgGtSetMin / xgGtSetBoost
// writes so concurrent nvXeGtOnFlip / nvXeGtIdleFire / nvXeGtOnDisplayWake never apply out-of-order floors or drop a failed write.
static void nvXeGtSyncFloor(void)
{
    IOLock *al = nvXeGtApplyLock();
    IOLock *l = nvXeGtLock();
    if (!al || !l) return;
    IOLockLock(al);
    for (int tries = 0; tries < 4; tries++) {
        IOLockLock(l);
        const int want = gXeGtDesiredMhz;
        const int have = gXeGtAppliedMhz;
        const bool valid = gXeGtAppliedValid;
        const int rawBoost = gXeGtBoostDesiredMhz;
        const int wantBoost = (rawBoost < want) ? want : rawBoost;
        const int haveBoost = gXeGtBoostAppliedMhz;
        const bool boostValid = gXeGtBoostValid;
        const int lift = nvXeLiftMhzLocked(), haveLift = gXeGtLiftApplied;
        IOLockUnlock(l);

        const int hwMin = (want < lift) ? lift : want, hwBoost = (wantBoost < lift) ? lift : wantBoost;
        const bool needMin = (!valid || want != have || lift != haveLift);
        const bool needBoost = (!boostValid || wantBoost != haveBoost || lift != haveLift);
        if (!needMin && !needBoost) break;

        /* Order hardware writes so gt_boost is never transiently lower than gt_min:
         * raise boost BEFORE raising min; lower min BEFORE lowering boost. */
        bool minOk = true, boostOk = true;
        if (needBoost && (!boostValid || hwBoost > (haveBoost < haveLift ? haveLift : haveBoost))) {
            boostOk = nvXeGtSetBoost(hwBoost);
            if (needMin) minOk = nvXeGtSetFloor(hwMin);
        } else {
            if (needMin) minOk = nvXeGtSetFloor(hwMin);
            if (needBoost) boostOk = nvXeGtSetBoost(hwBoost);
        }
        if (!minOk && !boostOk) break;

        IOLockLock(l);
        if (needMin && minOk) {
            gXeGtAppliedMhz = want;
            gXeGtAppliedValid = true;
        }
        if (needBoost && boostOk) {
            gXeGtBoostAppliedMhz = wantBoost;
            gXeGtBoostValid = true;
        }
        if (minOk && boostOk) gXeGtLiftApplied = lift;
        const bool liftSame = (nvXeLiftMhzLocked() == lift);
        const int curDesiredBoost = (gXeGtBoostDesiredMhz < gXeGtDesiredMhz) ? gXeGtDesiredMhz : gXeGtBoostDesiredMhz;
        const bool minConverged = (!needMin || (minOk && gXeGtDesiredMhz == want));
        const bool boostConverged = (!needBoost || (boostOk && curDesiredBoost == wantBoost));
        IOLockUnlock(l);
        if (minConverged && boostConverged && liftSame) break;
        if ((needMin && !minOk) || (needBoost && !boostOk)) break;
    }
    IOLockUnlock(al);
}
static void nvXeCpuFloorOnFlip(void);
/* One frame reached display d (0 the panel, 1 the second one); see xeflip_lift.h. Thread context, no lock held. */
static void nvXeLiftFrame(unsigned d, uint64_t gpuUs, uint64_t cpuUs, bool missed, uint32_t frameUs)
{
    IOLock *l = nvXeGtLock();
    if (!l) return;
    uint64_t nowNs = 0;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    const int userMax = gXeAutoGtBattMaxMhz;   // set below the default: the user's limit, which stands
    const int top = userMax < XF_AUTOGT_T3_BATT_MHZ ? userMax : xf_autogt_tier_mhz(3, 1, 0, gXeAutoGtHighMhz, 0, 0);
    bool changed = false;
    IOLockLock(l);
    const int cpuFloor = xf_cpu_lift_frame(&gXeCpuLift[d], nowNs, cpuUs, missed ? 1 : 0, frameUs, gXeCpuFloorMhz);
    const int base = gXeGtDesiredMhz > 0 ? gXeGtDesiredMhz : XF_AUTOGT_T1_BATT_MHZ;   // what the tiers ask for now
    if (!gXeAutoGtBoost || __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0)
        xf_lift_reset(&gXeLift[d]);
    else
        changed = xf_lift_frame(&gXeLift[d], nowNs, gpuUs > 1000000ull ? 1000000u : (unsigned)gpuUs, missed ? 1 : 0, frameUs, base, top) != 0;
    IOLockUnlock(l);
    if (cpuFloor) {   // three calls arm it for 100 ms, as for the second display below; without the lock, it is another kext
        OSAddAtomic64(1, &gCntXeCpuLift);
        for (int i = 0; i < 3; i++) nvXeCpuFloorOnFlip();
    }
    if (changed) nvXeGtScheduleApply();
}
static void nvXeGtIdleFire(void *, void *)
{
    if (!gXeAutoGtBoost ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u)
        return;
    IOLock *l = nvXeGtLock();
    if (!l) return;
    const uint64_t idleNs = (uint64_t)(gXeAutoGtIdleMs < 50 ? 50 : gXeAutoGtIdleMs) * 1000000ull;

    bool needSync = false;
    bool rearmed = false;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;
    const uint64_t now = mach_absolute_time();
    const bool onAC = nvXeRefreshOnAC(now);
    const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, idleMhz, battMaxMhz);

    IOLockLock(l);
    /* P1-11: guard under gXeGtLock against shutdown/sleep and rearm inside the lock so
     * nvXeGtShutdown / nvXeGtOnDisplaySleep can never race with thread_call_enter_delayed. */
    if (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) {
        gXeGtIdleArmed = false;
        IOLockUnlock(l);
        return;
    }
    const uint64_t last = __atomic_load_n(&gXeGtLastKickAbs, __ATOMIC_ACQUIRE);
    uint64_t ns = 0;
    if (now > last) absolutetime_to_nanoseconds(now - last, &ns);

    if (xf_autogt_effective_tier(&gXeGtState) <= 0 && gXeGtDesiredMhz == idleMhz && gXeGtAppliedValid && gXeGtAppliedMhz == idleMhz) {
        if (ns + 10000000ull >= idleNs) {
            xf_autogt_on_idle(&gXeGtState);
            nvXeLiftResetLocked();
            __atomic_store_n(&gXeGtUtilTier, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&gXeReadyEmaUs, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
        }
        gXeGtIdleArmed = false;
        gXeGtBoostDesiredMhz = boostMhz;
        if (!gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz || gXeGtLiftApplied != nvXeLiftMhzLocked())
            needSync = true;
    } else if (ns + 10000000ull < idleNs) {
        const uint32_t rearmMs = (uint32_t)((idleNs - ns) / 1000000ull + 10ull);
        if (gXeGtIdleCall) {
            uint64_t dl = 0; clock_interval_to_deadline(rearmMs, kMillisecondScale, &dl);
            thread_call_enter_delayed(gXeGtIdleCall, dl);
            rearmed = true;
        } else {
            gXeGtIdleArmed = false;
        }
    } else {
        xf_autogt_on_idle(&gXeGtState);
        nvXeLiftResetLocked();
        __atomic_store_n(&gXeGtTier, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeGtUtilTier, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeReadyEmaUs, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
        gXeGtIdleArmed = false;
        gXeGtDesiredMhz = idleMhz;
        gXeGtBoostDesiredMhz = boostMhz;
        if (!gXeGtAppliedValid || gXeGtAppliedMhz != idleMhz ||
            !gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz || gXeGtLiftApplied != 0)
            needSync = true;
    }
    IOLockUnlock(l);

    if (rearmed)
        return;
    if (needSync && !__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) &&
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u)
        nvXeGtSyncFloor();
}
// Tell MeteorLakeTopo a frame went out, so P-cores keep a minimum clock while the panel is animating.
static void nvXeCpuFloorOnFlip(void)
{
    const int mhz = gXeCpuFloorMhz;
    if (gXeCpuTopo)
        (void)gXeCpuTopo->callPlatformFunction(gXeSymCpuFlip, false, (void *)(uintptr_t)(mhz < 0 ? 0 : mhz), nullptr, nullptr, nullptr);
}
// MeteorLakeTopo judges one stream of frames against the panel's rate (two gaps below 14 ms), so the second display is
// judged here, against its own rate, and its frames are reported only while it draws at that rate: three calls arm it.
static void nvXeCpuFloorOnHdmi(void)
{
    static uint64_t lastNs;
    static uint32_t prevFast;
    uint64_t nowNs = 0;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    if (xfCadenceFast(&lastNs, &prevFast, nowNs, nvXeHeadFrameUs(3u)))
        for (int i = 0; i < 3; i++) nvXeCpuFloorOnFlip();
}
static void nvXeGtOnFlip(uint64_t dirtyArea, uint64_t pixels)
{
    nvXeCpuFloorOnFlip();
    if (!gXeAutoGtBoost) return;
    IOLock *l = nvXeGtLock();
    if (!l) return;

    const uint64_t nowFlip = mach_absolute_time();
    uint64_t nowNs = 0;
    absolutetime_to_nanoseconds(nowFlip, &nowNs);
    const bool onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    const bool needAcRefresh = nvXeOnAcNeedsRefresh(nowFlip);
    const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;

    const int highMhz = gXeAutoGtHighMhz;
    const int scaledMhz = gXeAutoGtScaledMhz;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int idleMs = gXeAutoGtIdleMs;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;

    bool needSync = needAcRefresh;
    bool needArmIdle = false;

    IOLockLock(l);
    __atomic_store_n(&gXeGtLastKickAbs, nowFlip, __ATOMIC_RELEASE);
    xf_autogt_set_frame_us(&gXeGtState, nvXeActiveFrameUs());
    const int targetMhz = xf_autogt_on_flip_ex(&gXeGtState, nowNs, dirtyArea, pixels, onAC ? 1 : 0, scaleActive ? 1 : 0,
                                               highMhz, scaledMhz, idleMhz, idleMs, battMaxMhz);
    const int effTier = xf_autogt_effective_tier(&gXeGtState);
    const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, targetMhz, battMaxMhz);
    __atomic_store_n(&gXeGtTier, effTier, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeGtUtilTier, gXeGtState.utilTier, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeReadyEmaUs, gXeGtState.emaUs, __ATOMIC_RELEASE);
    if (!gXeGtState.wsEmaInit)
        __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
    gXeGtDesiredMhz = targetMhz;
    gXeGtBoostDesiredMhz = boostMhz;
    if (!gXeGtAppliedValid || gXeGtAppliedMhz != targetMhz ||
        !gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz)
        needSync = true;
    if ((targetMhz != idleMhz || effTier > 0) && !gXeGtIdleArmed) {
        gXeGtIdleArmed = true;
        needArmIdle = true;
    }
    IOLockUnlock(l);

    if (needSync)
        nvXeGtScheduleApply();
    if (needArmIdle)
        nvXeGtScheduleIdle(idleMs);
}
static void nvXeGtPromoteAfterReady(void)
{
    if (!gXeAutoGtBoost) return;
    IOLock *l = nvXeGtLock();
    if (!l) return;

    const uint64_t nowAbs = mach_absolute_time();
    uint64_t nowNs = 0;
    absolutetime_to_nanoseconds(nowAbs, &nowNs);
    const bool onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    const bool needAcRefresh = nvXeOnAcNeedsRefresh(nowAbs);
    const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;
    const int highMhz = gXeAutoGtHighMhz;
    const int scaledMhz = gXeAutoGtScaledMhz;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int idleMs = gXeAutoGtIdleMs;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;

    bool needSync = needAcRefresh;
    bool needArmIdle = false;

    IOLockLock(l);
    xf_autogt_set_frame_us(&gXeGtState, nvXeActiveFrameUs());
    int targetMhz = gXeGtDesiredMhz;
    const int delta = gXeAutoGtBoost
        ? xf_autogt_on_ready_ex(&gXeGtState, nowNs, onAC ? 1 : 0, scaleActive ? 1 : 0,
                                highMhz, scaledMhz, idleMhz, battMaxMhz, &targetMhz)
        : 0;
    if (delta != 0) {
        const int effTier = xf_autogt_effective_tier(&gXeGtState);
        const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, targetMhz, battMaxMhz);
        if (delta > 0)
            __atomic_store_n(&gXeGtLastKickAbs, nowAbs, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeGtTier, effTier, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeReadyEmaUs, gXeGtState.emaUs, __ATOMIC_RELEASE);
        gXeGtDesiredMhz = targetMhz;
        gXeGtBoostDesiredMhz = boostMhz;
        if (!gXeGtAppliedValid || gXeGtAppliedMhz != targetMhz ||
            !gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz)
            needSync = true;
        if (delta > 0 && (targetMhz != idleMhz || effTier > 0) && !gXeGtIdleArmed) {
            gXeGtIdleArmed = true;
            needArmIdle = true;
        }
    }
    IOLockUnlock(l);

    if (needSync)
        nvXeGtScheduleApply();
    if (needArmIdle)
        nvXeGtScheduleIdle(idleMs);
}
static void nvXeGtOnForeignWait(int waitUs)
{
    if (!gXeAutoGtBoost || waitUs <= 0) return;
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0) return;
    IOLock *l = nvXeGtLock();
    if (!l) return;

    const uint64_t nowAbs = mach_absolute_time();
    uint64_t nowNs = 0ull;
    absolutetime_to_nanoseconds(nowAbs, &nowNs);
    const uint32_t frameUs = nvXeActiveFrameUs();
    const bool onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    const bool needAcRefresh = nvXeOnAcNeedsRefresh(nowAbs);
    const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;
    const int highMhz = gXeAutoGtHighMhz;
    const int scaledMhz = gXeAutoGtScaledMhz;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int idleMs = gXeAutoGtIdleMs;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;

    bool needSync = needAcRefresh;
    bool needArmIdle = false;

    IOLockLock(l);
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0) {
        IOLockUnlock(l);
        return;
    }
    xf_autogt_set_frame_us(&gXeGtState, frameUs);
    const unsigned int q8 = xf_autogt_scale_q8(frameUs);
    const int t1Thresh = xf_autogt_scale_us(onAC ? XF_AUTOGT_T1_READY_US : XF_AUTOGT_BATT_T1_READY_US, q8);
    if (!gXeGtState.emaInit || waitUs >= gXeGtState.emaUs || waitUs >= t1Thresh) {
        /* Note: updates gXeReadyEmaUs ONLY for AutoGT boost, NEVER gXeWsReadyEmaUs (r74)! */
        const int ema = xf_autogt_record_ready_at(&gXeGtState, waitUs, nowNs, frameUs);
        __atomic_store_n(&gXeReadyEmaUs, ema, __ATOMIC_RELEASE);
        int targetMhz = gXeGtDesiredMhz;
        if (xf_autogt_on_ready_promote_ex(&gXeGtState, onAC ? 1 : 0, scaleActive ? 1 : 0,
                                          highMhz, scaledMhz, idleMhz, battMaxMhz, &targetMhz)) {
            const int effTier = xf_autogt_effective_tier(&gXeGtState);
            const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, targetMhz, battMaxMhz);
            __atomic_store_n(&gXeGtLastKickAbs, nowAbs, __ATOMIC_RELEASE);
            __atomic_store_n(&gXeGtTier, effTier, __ATOMIC_RELEASE);
            gXeGtDesiredMhz = targetMhz;
            gXeGtBoostDesiredMhz = boostMhz;
            if (!gXeGtAppliedValid || gXeGtAppliedMhz != targetMhz ||
                !gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz)
                needSync = true;
            if ((targetMhz != idleMhz || effTier > 0) && !gXeGtIdleArmed) {
                gXeGtIdleArmed = true;
                needArmIdle = true;
            }
        }
    }
    if (xf_autogt_effective_tier(&gXeGtState) > 0)
        __atomic_store_n(&gXeGtLastKickAbs, nowAbs, __ATOMIC_RELEASE);
    IOLockUnlock(l);

    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0)
        return;
    if (needSync)
        nvXeGtScheduleApply();
    if (needArmIdle)
        nvXeGtScheduleIdle(idleMs);
}
static void nvXeGtOnUtilSample(uint64_t deltaAccNs, uint64_t deltaWallNs)
{
    if (!gXeAutoGtBoost || deltaWallNs == 0ull) return;
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0)
        return;
    IOLock *l = nvXeGtLock();
    if (!l) return;

    uint32_t accPm;
    if (deltaAccNs >= deltaWallNs) {
        accPm = 1000u;
    } else if (deltaAccNs > ((~0ull) / 1000ull)) {
        const uint64_t se = deltaAccNs >> 10;
        const uint64_t sw = deltaWallNs >> 10;
        accPm = (sw > 0ull) ? (uint32_t)((se * 1000ull) / sw) : 1000u;
        if (accPm > 1000u) accPm = 1000u;
    } else {
        accPm = (uint32_t)((deltaAccNs * 1000ull) / deltaWallNs);
    }

    const uint64_t nowAbs = mach_absolute_time();
    const bool onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    const bool needAcRefresh = nvXeOnAcNeedsRefresh(nowAbs);
    const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;
    const int highMhz = gXeAutoGtHighMhz;
    const int scaledMhz = gXeAutoGtScaledMhz;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int idleMs = gXeAutoGtIdleMs;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;

    bool needSync = needAcRefresh;
    bool needArmIdle = false;

    IOLockLock(l);
    if (!gXeAutoGtBoost ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0) {
        IOLockUnlock(l);
        return;
    }
    uint64_t nowNs = 0;
    absolutetime_to_nanoseconds(nowAbs, &nowNs);
    for (struct xf_lift &f : gXeLift)
        if (xf_lift_stale(&f, nowNs)) xf_lift_reset(&f);   /* no frames any more, whatever else the GPU does */
    if (gXeGtLiftApplied != nvXeLiftMhzLocked()) needSync = true;
    const int prevUtilTier = gXeGtState.utilTier;
    int targetMhz = gXeGtDesiredMhz;
    const int effDelta = xf_autogt_on_util_ex(&gXeGtState, accPm, onAC ? 1 : 0, scaleActive ? 1 : 0,
                                              highMhz, scaledMhz, idleMhz, battMaxMhz, &targetMhz);
    const int effTier = xf_autogt_effective_tier(&gXeGtState);
    __atomic_store_n(&gXeGtUtilTier, gXeGtState.utilTier, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeGtTier, effTier, __ATOMIC_RELEASE);
    if (gXeGtState.utilTier > 0) {
        if (accPm >= 50u)   /* a sample without work must not hold the floor for another idle period */
            __atomic_store_n(&gXeGtLastKickAbs, nowAbs, __ATOMIC_RELEASE);
        if (!gXeGtIdleArmed) {
            gXeGtIdleArmed = true;
            needArmIdle = true;
        }
    }
    if (effDelta != 0 ||
        (gXeGtState.utilTier == 0 && gXeGtState.tier == 0 && (gXeGtDesiredMhz != idleMhz || prevUtilTier > 0)) ||
        (effTier > 0 && targetMhz != gXeGtDesiredMhz)) {
        const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, targetMhz, battMaxMhz);
        gXeGtDesiredMhz = targetMhz;
        gXeGtBoostDesiredMhz = boostMhz;
        if (!gXeGtAppliedValid || gXeGtAppliedMhz != targetMhz ||
            !gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz)
            needSync = true;
    }
    IOLockUnlock(l);

    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0)
        return;
    /* Strictly async on IOWorkLoop: never perform synchronous floor writes here! */
    if (needSync)
        nvXeGtScheduleApply();
    if (needArmIdle)
        nvXeGtScheduleIdle(idleMs);
}
static void nvXeGtOnAccounting(uint64_t deltaNs)
{
    if (deltaNs < 500000ull || !gXeAutoGtBoost) return;
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0)
        return;
    const int curUtilTier = __atomic_load_n(&gXeGtUtilTier, __ATOMIC_ACQUIRE);
    if (curUtilTier > 0) {
        if (deltaNs < 6000000ull || curUtilTier >= 3) {
            __atomic_store_n(&gXeGtLastKickAbs, mach_absolute_time(), __ATOMIC_RELEASE);
            return;
        }
    } else if (deltaNs < 1500000ull) {
        return;
    }

    IOLock *l = nvXeGtLock();
    if (!l) return;

    const uint64_t nowAbs = mach_absolute_time();
    const bool onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    const bool needAcRefresh = nvXeOnAcNeedsRefresh(nowAbs);
    const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;
    const int highMhz = gXeAutoGtHighMhz;
    const int scaledMhz = gXeAutoGtScaledMhz;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int idleMs = gXeAutoGtIdleMs;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;

    bool needSync = needAcRefresh;
    bool needArmIdle = false;

    IOLockLock(l);
    if (!gXeAutoGtBoost ||
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0) {
        IOLockUnlock(l);
        return;
    }
    int targetMhz = gXeGtDesiredMhz;
    const int promoted = xf_autogt_on_accounting_burst_ex(&gXeGtState, deltaNs,
                                                          onAC ? 1 : 0, scaleActive ? 1 : 0,
                                                          highMhz, scaledMhz, idleMhz, battMaxMhz,
                                                          &targetMhz);
    const int effTier = xf_autogt_effective_tier(&gXeGtState);
    __atomic_store_n(&gXeGtUtilTier, gXeGtState.utilTier, __ATOMIC_RELEASE);
    if (gXeGtState.utilTier > 0)
        __atomic_store_n(&gXeGtLastKickAbs, nowAbs, __ATOMIC_RELEASE);
    if (promoted) {
        const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, targetMhz, battMaxMhz);
        __atomic_store_n(&gXeGtTier, effTier, __ATOMIC_RELEASE);
        gXeGtDesiredMhz = targetMhz;
        gXeGtBoostDesiredMhz = boostMhz;
        if (!gXeGtAppliedValid || gXeGtAppliedMhz != targetMhz ||
            !gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz)
            needSync = true;
        if ((targetMhz != idleMhz || effTier > 0) && !gXeGtIdleArmed) {
            gXeGtIdleArmed = true;
            needArmIdle = true;
        }
    }
    IOLockUnlock(l);

    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0)
        return;
    if (needSync)
        nvXeGtScheduleApply();
    if (needArmIdle)
        nvXeGtScheduleIdle(idleMs);
}
static void nvXeGtOnExecbuf(void)
{
    if (!gXeAutoGtBoost) return;
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0) return;
    static uint64_t sLastExecNs = 0;
    uint64_t execNs = 0;
    absolutetime_to_nanoseconds(mach_absolute_time(), &execNs);
    if (xf_autogt_lone(__atomic_exchange_n(&sLastExecNs, execNs, __ATOMIC_ACQ_REL), execNs,
                       __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE)))
        return;
    if (__atomic_load_n(&gXeGtTier, __ATOMIC_ACQUIRE) != 0) {
        /* Keep idle deadline fresh while active sandboxed 'XGDR' execbufs run so GT never sawtooths to RPn every 600 ms. */
        if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u &&
            __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) == 0)
            __atomic_store_n(&gXeGtLastKickAbs, mach_absolute_time(), __ATOMIC_RELEASE);
        return;
    }
    IOLock *l = nvXeGtLock();
    if (!l) return;

    const uint64_t nowAbs = mach_absolute_time();
    uint64_t nowNs = 0;
    absolutetime_to_nanoseconds(nowAbs, &nowNs);
    const uint32_t frameUs = nvXeActiveFrameUs();
    const bool onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) != 0;
    const bool needAcRefresh = nvXeOnAcNeedsRefresh(nowAbs);
    const bool scaleActive = __atomic_load_n(&gXeScaleActivePairs, __ATOMIC_RELAXED) > 0;

    const int highMhz = gXeAutoGtHighMhz;
    const int scaledMhz = gXeAutoGtScaledMhz;
    const int idleMhz = gXeAutoGtIdleMhz;
    const int idleMs = gXeAutoGtIdleMs;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;

    bool needSync = needAcRefresh;
    bool needArmIdle = false;

    IOLockLock(l);
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0) {
        IOLockUnlock(l);
        return;
    }
    xf_autogt_set_frame_us(&gXeGtState, frameUs);
    const int prevEff = xf_autogt_effective_tier(&gXeGtState);
    const int targetMhz = xf_autogt_on_execbuf_ex(&gXeGtState, nowNs, onAC ? 1 : 0, scaleActive ? 1 : 0,
                                                  highMhz, scaledMhz, idleMhz, idleMs, battMaxMhz);
    const int effTier = xf_autogt_effective_tier(&gXeGtState);
    const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0,
                                                       (prevEff <= 0 && effTier > 0) ? targetMhz : gXeGtDesiredMhz,
                                                       battMaxMhz);
    gXeGtBoostDesiredMhz = boostMhz;
    if (!gXeGtBoostValid || gXeGtBoostAppliedMhz != boostMhz)
        needSync = true;
    if (effTier > 0)
        __atomic_store_n(&gXeGtLastKickAbs, nowAbs, __ATOMIC_RELEASE);
    if (prevEff <= 0 && effTier > 0) {
        __atomic_store_n(&gXeGtTier, effTier, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeReadyEmaUs, gXeGtState.emaUs, __ATOMIC_RELEASE);
        gXeGtDesiredMhz = targetMhz;
        if (!gXeGtAppliedValid || gXeGtAppliedMhz != targetMhz)
            needSync = true;
        if ((targetMhz != idleMhz || effTier > 0) && !gXeGtIdleArmed) {
            gXeGtIdleArmed = true;
            needArmIdle = true;
        }
    }
    IOLockUnlock(l);

    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
        __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0)
        return;
    if (needSync)
        nvXeGtScheduleApply();
    if (needArmIdle)
        nvXeGtScheduleIdle(idleMs);
}
static void nvXeGtShutdown(void)
{
    struct thread_call *ac = nullptr;
    struct thread_call *ic = nullptr;
    IOLock *l = gXeGtLock;
    if (l) {
        IOLockLock(l);
        __atomic_store_n(&gXeGtStopped, 1, __ATOMIC_RELEASE);
        ac = gXeGtApplyCall;
        __atomic_store_n(&gXeGtApplyCall, (struct thread_call *)nullptr, __ATOMIC_RELEASE);
        ic = gXeGtIdleCall;
        gXeGtIdleArmed = false;
        IOLockUnlock(l);
    } else {
        __atomic_store_n(&gXeGtStopped, 1, __ATOMIC_RELEASE);
        ic = __atomic_load_n(&gXeGtIdleCall, __ATOMIC_ACQUIRE);
    }
    if (ic) thread_call_cancel(ic);
    if (ac) {
        thread_call_cancel(ac);
        int spins = 0;
        while (__atomic_load_n(&gXeGtApplyInRun, __ATOMIC_ACQUIRE) != 0 && spins++ < 200) IOSleep(5);
        if (__atomic_load_n(&gXeGtApplyInRun, __ATOMIC_ACQUIRE) == 0) {
            int fspins = 0;
            while (!thread_call_free(ac) && fspins++ < 200) {
                thread_call_cancel(ac);
                IOSleep(5);
            }
        }
    }
    if (l) {
        IOLockLock(l);
        xf_autogt_on_idle(&gXeGtState);
        nvXeLiftResetLocked();
        __atomic_store_n(&gXeGtTier, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeGtUtilTier, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeReadyEmaUs, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
        gXeGtIdleArmed = false;
        gXeGtDesiredMhz = gXeAutoGtIdleMhz;
        gXeGtBoostDesiredMhz = xf_autogt_boost_for_target_ex(1, gXeAutoGtIdleMhz, gXeAutoGtBattMaxMhz);
        IOLockUnlock(l);
        nvXeGtSyncFloor();
    }
}
static void nvXeGtOnDisplaySleep(void)
{
    if (!gXeAutoGtBoost) return;
    IOLock *l = gXeGtLock;
    if (!l) return;

    const int idleMhz = gXeAutoGtIdleMhz;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;
    const int onAC = __atomic_load_n(&gXeOnAC, __ATOMIC_ACQUIRE) ? 1 : 0;
    const int boostMhz = xf_autogt_boost_for_target_ex(onAC, idleMhz, battMaxMhz);

    /* P1-11: gXfSleeping=1 is already published before entering here; serialize under gXeGtLock
     * so any concurrent nvXeGtOnExecbuf/nvXeGtOnForeignWait sees gXfSleeping=1 inside the lock,
     * and cancel gXeGtIdleCall/gXeGtApplyCall strictly INSIDE gXeGtLock (non-blocking) so
     * nvXeGtShutdown cannot detach & thread_call_free(gXeGtApplyCall) concurrently (zero UAF). */
    bool stopped = false;
    IOLockLock(l);
    stopped = (__atomic_load_n(&gXeGtStopped, __ATOMIC_ACQUIRE) != 0);
    xf_autogt_on_idle(&gXeGtState);
    nvXeLiftResetLocked();
    __atomic_store_n(&gXeGtTier, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeGtUtilTier, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeReadyEmaUs, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
    gXeGtIdleArmed = false;
    gXeGtDesiredMhz = idleMhz;
    gXeGtBoostDesiredMhz = boostMhz;
    gXeGtAppliedValid = false;
    gXeGtBoostValid = false;
    if (gXeGtIdleCall) thread_call_cancel(gXeGtIdleCall);
    if (gXeGtApplyCall) thread_call_cancel(gXeGtApplyCall);
    IOLockUnlock(l);

    if (!stopped)
        nvXeGtSyncFloor();
}
static void nvXeGtOnDisplayWake(void)
{
    if (!gXeAutoGtBoost) return;
    IOLock *l = nvXeGtLock();
    if (!l) return;

    const uint64_t nowWake = mach_absolute_time();
    __atomic_store_n(&gXeOnAcCheckAbs, 0ull, __ATOMIC_RELEASE);
    const bool onAC = nvXeRefreshOnAC(nowWake);
    const int idleMhz = gXeAutoGtIdleMhz;
    const int battMaxMhz = gXeAutoGtBattMaxMhz;
    const int boostMhz = xf_autogt_boost_for_target_ex(onAC ? 1 : 0, idleMhz, battMaxMhz);

    IOLockLock(l);
    xf_autogt_on_idle(&gXeGtState);
    nvXeLiftResetLocked();
    __atomic_store_n(&gXeGtTier, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeGtUtilTier, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeReadyEmaUs, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gXeWsReadyEmaUs, 0, __ATOMIC_RELEASE);
    gXeGtIdleArmed = false;
    gXeGtDesiredMhz = idleMhz;
    gXeGtBoostDesiredMhz = boostMhz;
    gXeGtAppliedValid = false;
    gXeGtBoostValid = false;
    IOLockUnlock(l);

    nvXeGtSyncFloor();
}
static bool nvXePollWakeEpoch(uint32_t *outEpoch, uint32_t *outReloadMask)
{
    if (outEpoch) *outEpoch = 0u;
    if (outReloadMask) *outReloadMask = 0u;
    IOService *res = __atomic_load_n(&gXeGtResident, __ATOMIC_ACQUIRE);
    if (!res) {
        if (OSDictionary *m = IOService::serviceMatching("XeGfxResident")) {
            IOService *cand = IOService::copyMatchingService(m);
            m->release();
            if (cand) {
                if (!OSCompareAndSwapPtr(nullptr, cand, (void *volatile *)&gXeGtResident))
                    cand->release();
                res = __atomic_load_n(&gXeGtResident, __ATOMIC_ACQUIRE);
            }
        }
    }
    if (!res) return false;
    static const OSSymbol *sSymWakeEpoch = nullptr;
    const OSSymbol *fn = __atomic_load_n(&sSymWakeEpoch, __ATOMIC_ACQUIRE);
    if (!fn) {
        const OSSymbol *cand = OSSymbol::withCStringNoCopy("xgWakeEpoch");
        if (cand && !OSCompareAndSwapPtr(nullptr, (void *)cand, (void *volatile *)&sSymWakeEpoch))
            cand->release();
        fn = __atomic_load_n(&sSymWakeEpoch, __ATOMIC_ACQUIRE);
    }
    if (!fn) return false;
    uint32_t epoch = 0u, reloadMask = 0u;
    if (res->callPlatformFunction(fn, false, &epoch, &reloadMask, nullptr, nullptr) != kIOReturnSuccess)
        return false;
    if (outEpoch) *outEpoch = epoch;
    if (outReloadMask) *outReloadMask = reloadMask;
    return true;
}
// Lock held (gXfLock) & async worker drained: release descriptors/maps and invalidate GGTT slot cache.
// Any slot whose GGTT range is still live on PLANE_SURFLIVE (or whose liveness cannot be proven due
// to unknown/dead MMIO) is quarantined until PLANE_SURFLIVE moves off it so scanout stays pinned.
static void xfInvalidateAllLocked(bool dropPlacement, bool clearLivePtes, const XfPipeHwState &hw, bool shutdown)
{
    gXfRebindGen++;
    if (!shutdown || (!hw.mmioUnknown && !hw.pipeOn))
        xfDrainRetiredLocked(hw.liveSurf, hw.pipeOn, hw.mmioUnknown);
    const bool unknownLive = hw.mmioUnknown || (hw.pipeOn && hw.liveSurf == 0u);
    for (int k = 0; k < XF_SLOTS; k++) {
        const xf_u32 slotAddr = xf_slot_addr(&gXf, k);
        const bool isLive = (!unknownLive && hw.pipeOn && slotAddr != 0u && slotAddr == hw.liveSurf);
        const bool mightBeLive = unknownLive ||
                                 (!clearLivePtes && hw.pipeOn && slotAddr != 0u &&
                                  (slotAddr == gXf.front || slotAddr == gXf.pending) &&
                                  slotAddr != gXf.boot);
        if (clearLivePtes && !unknownLive && !isLive && !mightBeLive)
            (void)xf_clear_slot_ptes(&gXf, k);
        if ((isLive || mightBeLive) && (gXfMd[k] != nullptr || gXfMap[k] != nullptr))
            xfQuarantineSlotLocked(k, slotAddr);
        else
            xfRelease(k);
    }
    xf_invalidate_ggtt(&gXf, dropPlacement ? 1 : 0);
    xfWsDirtyInit(&gWsDirtyTable);
    __atomic_store_n(&gWsDirtyActive, 0u, __ATOMIC_RELEASE);
}
static void nvXeFlipOnSleep(NVAccel *a)
{
    /* P0-2: publish gXfSleeping=1 first (separate from one-time cleanup guard gXfSleepCleaned). */
    __atomic_store_n(&gXfSleeping, 1u, __ATOMIC_RELEASE);
    const uint32_t prevCleaned = __atomic_exchange_n(&gXfSleepCleaned, 1u, __ATOMIC_ACQ_REL);
    if (prevCleaned == 0u) OSAddAtomic64(1, &gCntXfSleepEvents);
    nvXeForeignWakeWaiters();
    xfScanoutHoldClear();
    if (IOLock *il = gXfIdleLock) {
        IOLockLock(il);
        if (gXfIdleCall) {
            thread_call_cancel(gXfIdleCall);
            __atomic_store_n(&gXfIdleArmedAt, 0ull, __ATOMIC_RELEASE);
        }
        IOLockUnlock(il);
    }
    xfAsyncDrain(true);
    if (prevCleaned == 0u) {
        if (IOLock *l = gXfLock) {
            IOLockLock(l);
            bool sleepBusy = false;
            if (IOLock *al = gXfAsLock) {
                IOLockLock(al);
                sleepBusy = (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0);
                if (sleepBusy) {
                    __atomic_store_n(&gXfPendingRebindInvalidate, 1u, __ATOMIC_RELEASE);
                    __atomic_store_n(&gXfNeedWakeRebind, 1u, __ATOMIC_RELEASE);
                    __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
                }
                IOLockUnlock(al);
            } else {
                sleepBusy = xfAsyncAnyBusy();
                if (sleepBusy) {
                    __atomic_store_n(&gXfPendingRebindInvalidate, 1u, __ATOMIC_RELEASE);
                    __atomic_store_n(&gXfNeedWakeRebind, 1u, __ATOMIC_RELEASE);
                    __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
                }
            }
            if (!sleepBusy) {
                bool homed = false;
                if (gXf.bar && gXf.boot && xf_pipe_on(gXf.bar, gXf.pipe))
                    homed = xfHomeWithCopy(a);
                const XfPipeHwState hwSleep = xfProbePipeHwState(gXf.bar, gXf.pipe);
                const bool canClearPtes = homed || (!hwSleep.mmioUnknown && !hwSleep.pipeOn);
                xfInvalidateAllLocked(false /* keep placement for fast ~3 ms wake */, canClearPtes, hwSleep);
                __atomic_store_n(&gXfNeedWakeRebind, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
            }
            IOLockUnlock(l);
        }
        nvXeGtOnDisplaySleep();
    }
}
static bool nvXeFlipOnWake(bool markRebind)
{
    __atomic_store_n(&gXfSleepCleaned, 0u, __ATOMIC_RELEASE);
    const uint32_t wasSleeping = __atomic_exchange_n(&gXfSleeping, 0u, __ATOMIC_ACQ_REL);
    if (wasSleeping) OSAddAtomic64(1, &gCntXfWakeEvents);
    if (markRebind && wasSleeping) {
        __atomic_store_n(&gXfNeedWakeRebind, 1u, __ATOMIC_RELEASE);
        __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
    }
    xfScanoutHoldClear();
    nvXeRefreshAllFrameTimings();
    return wasSleeping != 0u;
}
static void nvXeWsDirtyMarkFullReason(uint32_t sid, int reason);
static void nvXeWsDirtyMarkFull(uint32_t sid);
static void nvXeWsDirtyRecord(uint32_t sid, uint64_t packed)
{
    uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    if (!sid) return;
    if (!xfWsDirtyUnpack(packed, &x0, &y0, &x1, &y1)) {
        nvXeWsDirtyMarkFullReason(sid, 2 /* bad_rect */);
        return;
    }
    OSAddAtomic64(1, &gCntXfDirtyRxPartial);
    IOLock *l = xfLock();
    if (!l) return;
    IOLockLock(l);
    if (xfWsDirtyRecord(&gWsDirtyTable, sid, x0, y0, x1, y1))
        __atomic_store_n(&gWsDirtyActive, gWsDirtyTable.activeCount, __ATOMIC_RELEASE);
    IOLockUnlock(l);
}
static void nvXeWsDirtyRecordBands(uint32_t sid, uint64_t bandMask)
{
    if (!sid) return;
    if (bandMask == 0ull || bandMask == ~0ull) {
        nvXeWsDirtyMarkFullReason(sid, bandMask == ~0ull ? 1 /* band_all */ : 0 /* no_arg */);
        return;
    }
    OSAddAtomic64(1, &gCntXfDirtyRxPartial);
    IOLock *l = xfLock();
    if (!l) return;
    IOLockLock(l);
    if (xfWsDirtyRecordBands(&gWsDirtyTable, sid, bandMask))
        __atomic_store_n(&gWsDirtyActive, gWsDirtyTable.activeCount, __ATOMIC_RELEASE);
    IOLockUnlock(l);
}
static void nvXeWsDirtyRecordBandsAndRect(uint32_t sid, uint64_t bandMask, uint64_t packed)
{
    if (!sid) return;
    if (bandMask == 0ull || bandMask == ~0ull) {
        nvXeWsDirtyMarkFullReason(sid, bandMask == ~0ull ? 1 /* band_all */ : 0 /* no_arg */);
        return;
    }
    uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    const int validRect = xfWsDirtyUnpack(packed, &x0, &y0, &x1, &y1);
    OSAddAtomic64(1, &gCntXfDirtyRxPartial);
    IOLock *l = xfLock();
    if (!l) return;
    IOLockLock(l);
    const int ok = validRect
        ? xfWsDirtyRecordBandsAndRect(&gWsDirtyTable, sid, bandMask, x0, y0, x1, y1)
        : xfWsDirtyRecordBands(&gWsDirtyTable, sid, bandMask);
    if (ok)
        __atomic_store_n(&gWsDirtyActive, gWsDirtyTable.activeCount, __ATOMIC_RELEASE);
    IOLockUnlock(l);
}
static void nvXeWsDirtyMarkFullReason(uint32_t sid, int reason)
{
    if (!sid) return;
    OSAddAtomic64(1, &gCntXfDirtyRxFull);
    if (reason == 1) OSAddAtomic64(1, &gCntXfDirtyRxFullBandAll);
    else if (reason == 2) OSAddAtomic64(1, &gCntXfDirtyRxFullBadRect);
    else OSAddAtomic64(1, &gCntXfDirtyRxFullNoArg);
    IOLock *l = xfLock();
    if (!l) return;
    int poisoned = 0;
    IOLockLock(l);
    if (xfWsDirtyMarkFullEx(&gWsDirtyTable, sid, &poisoned))
        __atomic_store_n(&gWsDirtyActive, gWsDirtyTable.activeCount, __ATOMIC_RELEASE);
    IOLockUnlock(l);
    if (poisoned)
        OSAddAtomic64(1, &gCntXfDirtyStickyPoisoned);
}
static void nvXeWsDirtyMarkFull(uint32_t sid)
{
    nvXeWsDirtyMarkFullReason(sid, 0);
}
/* Filter Selector 1 no_arg full marks from offscreen WindowServer layer surfaces (r75):
 * only allocate/poison a gWsDirtyTable slot if `sid` is already tracked in gWsDirtyTable,
 * mapped in a live GGTT scanout slot (gXfSlotDstSid/OrigSid), or paired in gXeScaleMap. */
static void nvXeWsDirtyMarkNoArgIfRelevant(uint32_t sid)
{
    if (!sid) return;
    const bool scaleTracked = (__atomic_load_n(&gXeScaleActivePairs, __ATOMIC_ACQUIRE) != 0u) && nvXeScaleHasSid(sid);
    IOLock *l = xfLock();
    if (!l) return;
    int poisoned = 0;
    bool relevant = scaleTracked;
    IOLockLock(l);
    if (!relevant) {
        if (xfWsDirtyHasSid(&gWsDirtyTable, sid)) {
            relevant = true;
        } else {
            for (int i = 0; i < XF_SLOTS; i++) {
                if (gXfSlotDstSid[i] == sid || gXfSlotOrigSid[i] == sid) {
                    relevant = true;
                    break;
                }
            }
        }
    }
    if (relevant) {
        if (xfWsDirtyMarkFullEx(&gWsDirtyTable, sid, &poisoned))
            __atomic_store_n(&gWsDirtyActive, gWsDirtyTable.activeCount, __ATOMIC_RELEASE);
    }
    IOLockUnlock(l);
    if (relevant) {
        OSAddAtomic64(1, &gCntXfDirtyRxFull);
        OSAddAtomic64(1, &gCntXfDirtyRxFullNoArg);
        if (poisoned)
            OSAddAtomic64(1, &gCntXfDirtyStickyPoisoned);
    }
}
static IOLock *xfForeignLock(void)
{
    if (!gForeignSurfLock) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gForeignSurfLock)) IOLockFree(l);
    }
    return gForeignSurfLock;
}
static uint64_t nvXeForeignAllocToken(void)
{
    uint64_t tok = (uint64_t)(OSAddAtomic64(1, &gForeignClientSeq) + 1);
    if (!tok) tok = (uint64_t)(OSAddAtomic64(1, &gForeignClientSeq) + 1);
    return tok;
}
static uint64_t nvXeForeignStaleNs(void)
{
    int ms = gForeignSurfStaleMs;
    if (ms < 20) ms = 20;
    if (ms > 2000) ms = 2000;
    return (uint64_t)ms * 1000000ull;
}
static void nvXeForeignWakeWaiters(void)
{
    IOLock *l = gForeignSurfLock;
    if (!l) return;
    IOLockLock(l);
    if (gForeignTable.activeWaiters > 0u)
        IOLockWakeup(l, (event_t)&gForeignTable, false);
    IOLockUnlock(l);
}
static void nvXeForeignSurfClientClose(uint64_t clientToken)
{
    if (!clientToken) return;
    nvXeLockJobsDrop(clientToken);
    IOLock *l = gForeignSurfLock;
    if (!l) return;
    IOLockLock(l);
    const uint32_t dropped = xfForeignOwnerGone(&gForeignTable, clientToken);
    if (dropped > 0u) {
        __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
        if (gForeignTable.activeWaiters > 0u)
            IOLockWakeup(l, (event_t)&gForeignTable, false);
    }
    IOLockUnlock(l);
}
// gForeignSurfLock held: end the holds of owners that are dead or stuck, and tell whoever waits for them.
static uint32_t nvXeForeignExpireLocked(IOLock *l, uint64_t nowNs, uint64_t staleNs)
{
    const uint32_t expired = xfForeignExpireStale(&gForeignTable, nowNs, staleNs);
    if (expired > 0u) {
        __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
        if (gForeignTable.activeWaiters > 0u)
            IOLockWakeup(l, (event_t)&gForeignTable, false);
    }
    return expired;
}
static bool nvXeSelfIsWindowServer(void)
{
    char nm[32] = { 0 };
    proc_selfname(nm, sizeof nm);
    return strcmp(nm, "WindowServer") == 0;
}
// IOSurfaceLock() asks the device caches of the surface, so every surface of a job needs ours. "changed" makes it the current
// one: only then does a lock for reading ask, and everybody who compares seeds sees a new picture.
struct XfLockSurf { void *surf, *cache; };
static bool nvXeLockCache(uint32_t sid, bool complete, struct XfLockSurf *s);   // nvrm-accel.cpp, needs NVResource
static void nvXeLockCacheNew(const struct XfLockSurf *s);
static void nvXeLockCacheDone(const struct XfLockSurf *s);
static IOLock *xfLockJobsLock(void)
{
    if (!__atomic_load_n(&gLockJobsLock, __ATOMIC_ACQUIRE)) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gLockJobsLock)) IOLockFree(l);
    }
    return __atomic_load_n(&gLockJobsLock, __ATOMIC_ACQUIRE);
}
static bool nvXeLockWaitOn(void)
{
    return __atomic_load_n(&gLockWait, __ATOMIC_ACQUIRE) && !__atomic_load_n(&gXeSystemSleeping, __ATOMIC_ACQUIRE);
}
// gLockJobsLock held, the list has changed
static void nvXeLockJobsNews(IOLock *l)
{
    __atomic_store_n(&gLockJobsUsed, gLockJobs.used, __ATOMIC_RELEASE);
    if (gLockJobs.waiters) IOLockWakeup(l, (event_t)&gLockJobs, false);
}
// This client is gone; 0 = the machine goes to sleep, or nobody waits any more.
static void nvXeLockJobsDrop(uint64_t client)
{
    IOLock *l = __atomic_load_n(&gLockJobsLock, __ATOMIC_ACQUIRE);
    if (!l) return;
    IOLockLock(l);
    if (xfJobsDrop(&gLockJobs, client) || !client) nvXeLockJobsNews(l);
    IOLockUnlock(l);
}
// gLockJobsLock held. The end of this job never came: say so and forget it. After the third one nobody waits for this program,
// and after nine of several programs for none until the next start. A picture that is one frame old is better than programs
// that stand still.
static void nvXeLockJobLost(IOLock *l, uint32_t i, uint64_t nowNs)
{
    const struct XfJobUse job = gLockJobs.use[i];
    const uint32_t lost = xfJobsOverdue(&gLockJobs, i);
    OSAddAtomic64(1, &gCntLockLost);
    const bool off = gLockJobs.overdue >= XF_JOBS_GIVE_UP;
    if (off) {
        __atomic_store_n(&gLockWait, 0, __ATOMIC_RELEASE);
        xfJobsDrop(&gLockJobs, 0ull);
    }
    ALOG("lock wait: the GPU job on surface %u has not ended in %llu ms (%u)%s", job.sid,
         (unsigned long long)((nowNs - job.ns) / 1000000ull), lost,
         off ? ", CPU locks do not wait any more until the next start"
             : lost >= XF_JOBS_MAX_OVERDUE ? ", no CPU lock waits for this program any more" : "");
    nvXeLockJobsNews(l);
}
// The CPU locks surface sid, for writing or only for reading: wait for the jobs that were here before.
static void nvXeLockWait(uint32_t sid, bool writing)
{
    IOLock *l = __atomic_load_n(&gLockJobsLock, __ATOMIC_ACQUIRE);
    if (!l || !sid || !nvXeLockWaitOn() || proc_exiting(current_proc())) return;
    // WindowServer shows the last picture again rather than miss a refresh because of another program.
    const bool ws = nvXeSelfIsWindowServer();
    uint32_t capUs = (uint32_t)(XF_JOBS_LIMIT_NS / 1000ull);
    if (ws) {
        const uint32_t frameUs = nvXeForeignFrameUs(&sid, 1u), stepUs = nvXeForeignWaitMaxUs(frameUs);
        capUs = stepUs < frameUs * 85u / 100u ? stepUs : frameUs * 85u / 100u;
    }
    const uint64_t t0 = mach_absolute_time();
    uint64_t limit = 0ull;
    clock_interval_to_deadline(capUs, kMicrosecondScale, &limit);
    bool waited = false;
    uint32_t i;
    IOLockLock(l);
    const uint64_t last = gLockJobs.number;
    while ((i = xfJobsBlocking(&gLockJobs, sid, last, writing, ws)) != 0u && nvXeLockWaitOn()) {
        waited = true;
        const uint64_t now = mach_absolute_time();
        uint64_t nowNs = 0ull;
        absolutetime_to_nanoseconds(now, &nowNs);
        if (nowNs > gLockJobs.use[i].ns + XF_JOBS_DEAD_NS) {
            nvXeLockJobLost(l, i, nowNs);
            continue;
        }
        if (now >= limit) {
            if (ws) {   // once for each job, not in every frame
                while ((i = xfJobsBlocking(&gLockJobs, sid, last, writing, ws)) != 0u) gLockJobs.use[gLockJobs.use[i].first].passed = 1u;
                break;
            }
            OSAddAtomic64(1, &gCntLockWaitLimit);
            nvXeLockJobLost(l, i, nowNs);
            while ((i = xfJobsBlocking(&gLockJobs, sid, last, writing, ws)) != 0u) xfJobsLeave(&gLockJobs, i);   // nor for those behind it
            break;
        }
        gLockJobs.waiters++;
        IOLockSleepDeadline(l, (event_t)&gLockJobs, limit, THREAD_UNINT);
        gLockJobs.waiters--;
    }
    IOLockUnlock(l);
    if (waited) {
        OSAddAtomic64(1, &gCntLockWaits);
        xfTimingAdd(&gCntLockWaitUs, &gCntLockWaitMaxUs, nvXeUs(t0));
    }
}
// JOB_START and JOB_END. The upper half of the first word names the job to add to or to end, bits 16 to 23 say how many of
// the surfaces are written (they come first). A start answers with the job, or 0 when it is not in the list. An end first
// marks its surfaces as changed: bit k of the answer when that worked for surface k, bit 31 while CPU locks wait at all.
static uint32_t nvXeLockJobCtl(uint64_t client, uint32_t op, uint32_t job, const uint32_t *sids, uint32_t count, uint32_t writes)
{
    IOLock *l = xfLockJobsLock();
    const bool on = l && nvXeLockWaitOn();
    uint64_t nowNs = 0ull;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    if (op == XF_FOREIGN_OP_JOB_START) {
        // Without WindowServer's own work: its main thread never waits for itself.
        if (!on || !count || nvXeSelfIsWindowServer()) return 0u;
        // The caches come first: to complete one may take the accelerator lock, and no CPU lock may wait meanwhile for a job
        // that the GPU does not have. A surface that this program cannot open does not get into the list.
        struct XfLockSurf surf[XF_FOREIGN_MAX_SIDS];
        uint32_t own[XF_FOREIGN_MAX_SIDS], n = 0u, w = 0u;
        for (uint32_t k = 0u; k < count; k++) {
            if (!nvXeLockCache(sids[k], true, &surf[n])) { OSAddAtomic64(1, &gCntLockRefused); continue; }
            own[n++] = sids[k];
            if (k < writes) w = n;
        }
        IOLockLock(l);
        if (const uint32_t i = xfJobsForgotten(&gLockJobs, nowNs)) nvXeLockJobLost(l, i, nowNs);
        job = nvXeLockWaitOn() ? xfJobsStart(&gLockJobs, client, job, nowNs, own, n, w) : 0u;   // sleep may have come meanwhile
        __atomic_store_n(&gLockJobsUsed, gLockJobs.used, __ATOMIC_RELEASE);
        IOLockUnlock(l);
        if (!job) OSAddAtomic64(1, &gCntLockRefused);
        // After the entry: a lock in between comes before the job, which the GPU does not have yet.
        for (uint32_t k = 0u; k < n; k++) {
            if (job && k < w) nvXeLockCacheNew(&surf[k]);
            nvXeLockCacheDone(&surf[k]);
        }
        return job;
    }
    // Before the entry goes: whoever waits for this job gets the seed of the finished picture. Without the accelerator lock,
    // which a flip may hold for long; the start has completed the caches.
    struct XfLockSurf surf[XF_FOREIGN_MAX_SIDS];
    uint32_t marked = on ? 1u << 31 : 0u, n = 0u;
    for (uint32_t k = 0u; on && k < count; k++)
        if (nvXeLockCache(sids[k], false, &surf[n])) {
            nvXeLockCacheNew(&surf[n++]);
            marked |= 1u << k;
        }
    if (!l) return 0u;
    IOLockLock(l);
    const uint32_t overdue = gLockJobs.overdue;
    if (xfJobsEnd(&gLockJobs, client, job)) {
        if (gLockJobs.overdue < overdue) OSAddAtomic64(-1, &gCntLockLost);   // it was only slow
        nvXeLockJobsNews(l);
    }
    IOLockUnlock(l);
    // After the entry: if the program has closed a surface meanwhile, this waits for the accelerator lock.
    for (uint32_t k = 0u; k < n; k++) nvXeLockCacheDone(&surf[k]);
    return marked;
}
static IOReturn nvXeForeignSurfCtl(IOExternalMethodArguments *a, uint64_t clientToken, uint64_t ownerTaskKey)
{
    if (!a || !a->scalarInput || a->scalarInputCount < 1u || a->scalarInputCount > 15u || a->scalarOutputCount != 1u)
        return kIOReturnBadArgument;
    uint32_t op = 0u, flags = 0u;
    uint32_t sids[XF_FOREIGN_MAX_SIDS];
    const uint32_t count = xfForeignUnpackEx(a->scalarInput, a->scalarInputCount, &op, &flags, sids);
    const int isReadOnly = (flags & XF_FOREIGN_FLAG_READ_ONLY) ? 1 : 0;
    if (op == XF_FOREIGN_OP_PROBE) {
        if (!__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE)) {
            a->scalarOutput[0] = (uint64_t)XF_FOREIGN_STATUS_OFF;
        } else if ((flags & XF_FOREIGN_FLAG_READ_ONLY) != 0u) {
            /* v2 capability probe (#1041/#1043): bit 16 = READ_ONLY, bit 17 = NO_ACQUIRE_ON_FAIL. */
            a->scalarOutput[0] = (uint64_t)XF_FOREIGN_CAPS_V2 | (nvXeLockWaitOn() ? XF_FOREIGN_CAP_LOCK_JOBS : 0u);
        } else {
            a->scalarOutput[0] = 0ull;
        }
        return kIOReturnSuccess;
    }
    if (op == XF_FOREIGN_OP_JOB_START || op == XF_FOREIGN_OP_JOB_END) {
        if (count != (a->scalarInput[0] >> 8 & 0xffu)) return kIOReturnBadArgument;   // a surface without a name would shift the written ones
        a->scalarOutput[0] = nvXeLockJobCtl(clientToken, op, (uint32_t)(a->scalarInput[0] >> 32), sids, count, flags >> 16 & 0xffu);
        return kIOReturnSuccess;
    }
    if (op == XF_FOREIGN_OP_MARK_READY) {
        if (count == 0u || !clientToken) {
            a->scalarOutput[0] = 0ull;
            return kIOReturnSuccess;
        }
        IOLock *l = gForeignSurfLock;
        if (!l) { a->scalarOutput[0] = 0ull; return kIOReturnSuccess; }
        IOLockLock(l);
        uint64_t nowNs = 0ull;
        absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
        int wake = 0;
        for (uint32_t k = 0u; k < count; k++) {
            if (xfForeignMarkReadyAtEx(&gForeignTable, sids[k], clientToken, nowNs, isReadOnly) > 0)
                wake = 1;
        }
        __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
        if (wake && gForeignTable.activeWaiters > 0u)
            IOLockWakeup(l, (event_t)&gForeignTable, false);
        IOLockUnlock(l);
        a->scalarOutput[0] = 0ull;
        return kIOReturnSuccess;
    }
    if (op == XF_FOREIGN_OP_WAIT_READY) {
        if (!__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE) || count == 0u ||
            __atomic_load_n(&gForeignSurfActive, __ATOMIC_ACQUIRE) == 0u) {
            a->scalarOutput[0] = XF_FOREIGN_STATUS_OK;
            return kIOReturnSuccess;
        }
        const uint32_t startEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
        if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) {
            a->scalarOutput[0] = XF_FOREIGN_STATUS_TIMEOUT;
            return kIOReturnSuccess;
        }
        IOLock *l = gForeignSurfLock;
        if (!l) { a->scalarOutput[0] = XF_FOREIGN_STATUS_OK; return kIOReturnSuccess; }
        const uint32_t frameUs = nvXeForeignFrameUs(sids, count);
        const uint32_t maxUs = nvXeForeignWaitMaxUs(frameUs);
        const uint64_t staleNs = nvXeForeignStaleNs();
        uint64_t t0 = 0ull, waitStartNs = 0ull, deadline = 0ull;
        uint32_t expired = 0u;
        bool waited = false, timedOut = false, deadlocked = false, modeAborted = false, disabledMidWait = false;
        /* WindowServer gives a frame up after 0.85 of a refresh. Any other reader has nothing to gain from an old picture:
         * it waits for the writes pending now while their writer is alive, 2 s at most (xfForeignTicketsTake). */
        struct XfForeignTicket tickets[XF_FOREIGN_MAX_TICKETS];
        const bool patient = !nvXeSelfIsWindowServer();
        uint32_t nTickets = 0u;
        IOLockLock(l);
        /* WAIT_READY waits ONLY on foreign writeCount > 0 (concurrent readers never block each other). */
        if (__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE) &&
            xfForeignHasForeignHoldEx(&gForeignTable, sids, count, clientToken, ownerTaskKey, 1)) {
            if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
                __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
                __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) != startEpoch) {
                modeAborted = true;
            } else {
                t0 = mach_absolute_time();
                absolutetime_to_nanoseconds(t0, &waitStartNs);
                expired = xfForeignExpireStale(&gForeignTable, waitStartNs, staleNs);
                if (expired > 0u) {
                    __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
                    if (gForeignTable.activeWaiters > 0u)
                        IOLockWakeup(l, (event_t)&gForeignTable, false);
                }
                nTickets = patient ? xfForeignTicketsTake(&gForeignTable, sids, count, clientToken, ownerTaskKey, tickets) : 0u;
                const bool ticketed = patient && nTickets <= XF_FOREIGN_MAX_TICKETS;
                while (__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE)) {
                    if (ticketed && xfForeignTicketsDone(&gForeignTable, tickets, nTickets))
                        break;
                    if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
                        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
                        __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) != startEpoch) {
                        modeAborted = true;
                        break;
                    }
                    uint64_t holderTaskKey = 0ull;
                    int cycle = 0;
                    const uint64_t holder = xfForeignFindHolderEx(&gForeignTable, sids, count,
                                                                  clientToken, ownerTaskKey, 1,
                                                                  &holderTaskKey, &cycle);
                    if (holder == 0ull)
                        break;
                    if (cycle) {
                        deadlocked = true;
                        break;
                    }
                    if (!waited) {
                        clock_interval_to_deadline(maxUs, kMicrosecondScale, &deadline);
                        waited = true;
                    }
                    if (mach_absolute_time() >= deadline) {
                        uint64_t timeoutNs = 0ull;
                        absolutetime_to_nanoseconds(mach_absolute_time(), &timeoutNs);
                        if (ticketed && timeoutNs < waitStartNs + XF_FOREIGN_TICKET_CAP_NS) {
                            expired += nvXeForeignExpireLocked(l, timeoutNs, staleNs);
                            clock_interval_to_deadline(maxUs, kMicrosecondScale, &deadline);
                            continue;
                        }
                        const uint32_t purged = xfForeignPurgeTimeoutAtEx(&gForeignTable, sids, count,
                                                                          clientToken, ownerTaskKey, 1,
                                                                          timeoutNs, staleNs, frameUs);
                        expired += purged;
                        if (purged > 0u) {
                            __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
                            if (gForeignTable.activeWaiters > 0u)
                                IOLockWakeup(l, (event_t)&gForeignTable, false);
                        }
                        timedOut = true;
                        break;
                    }
                    /* P1-7: register ALL blocking foreign holders; if waiter table is full, fail-safe timeout. */
                    const int wIdx = xfForeignWaiterEnterForSids(&gForeignTable, clientToken, ownerTaskKey,
                                                                 sids, count, 1);
                    if (wIdx < 0) {
                        timedOut = true;
                        break;
                    }
                    gForeignTable.activeWaiters++;
                    if (ticketed) gForeignTable.ticketWaiters++;
                    IOLockSleepDeadline(l, (event_t)&gForeignTable, deadline, THREAD_UNINT);
                    if (ticketed) gForeignTable.ticketWaiters--;
                    gForeignTable.activeWaiters--;
                    if (xfForeignWaiterLeaveEx(&gForeignTable, wIdx) && gForeignTable.activeWaiters > 0u)
                        IOLockWakeup(l, (event_t)&gForeignTable, false);
                }
                if (!__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE))
                    disabledMidWait = true;
            }
        }
        IOLockUnlock(l);
        if (expired) OSAddAtomic64((SInt64)expired, &gCntForeignSurfExpired);
        if (waited) {
            const uint64_t us = nvXeUs(t0);
            OSAddAtomic64(1, &gCntForeignSurfWaits);
            OSAddAtomic64((SInt64)us, &gCntForeignSurfWaitUs);
            if (!deadlocked && !timedOut && !modeAborted && !disabledMidWait && us > 0ull)
                nvXeGtOnForeignWait((int)(us > 50000ull ? 50000ull : us));
        }
        if (deadlocked) {
            OSAddAtomic64(1, &gCntForeignSurfDeadlocks);
            a->scalarOutput[0] = XF_FOREIGN_STATUS_DEADLOCK;
            return kIOReturnSuccess;
        }
        if (timedOut) {
            OSAddAtomic64(1, &gCntForeignSurfTimeouts);
            a->scalarOutput[0] = XF_FOREIGN_STATUS_TIMEOUT;
            return kIOReturnSuccess;
        }
        if (modeAborted) {
            a->scalarOutput[0] = XF_FOREIGN_STATUS_TIMEOUT;
            return kIOReturnSuccess;
        }
        a->scalarOutput[0] = XF_FOREIGN_STATUS_OK;
        return kIOReturnSuccess;
    }
    if (op == XF_FOREIGN_OP_MARK_PENDING || op == XF_FOREIGN_OP_WAIT_AND_MARK) {
        if (!clientToken) return kIOReturnBadArgument;
        if (!__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE) || count == 0u) {
            a->scalarOutput[0] = count ? XF_FOREIGN_STATUS_OFF : XF_FOREIGN_STATUS_OK;
            return kIOReturnSuccess;
        }
        const uint32_t startEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
        if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) {
            a->scalarOutput[0] = XF_FOREIGN_STATUS_TIMEOUT;
            return kIOReturnSuccess;
        }
        IOLock *l = xfForeignLock();
        if (!l) return kIOReturnNoMemory;
        const uint32_t frameUs = nvXeForeignFrameUs(sids, count);
        const uint32_t maxUs = nvXeForeignWaitMaxUs(frameUs);
        const uint64_t staleNs = nvXeForeignStaleNs();
        uint64_t t0 = 0ull, waitStartNs = 0ull, deadline = 0ull, nowNs = 0ull;
        uint32_t expired = 0u, status = XF_FOREIGN_STATUS_OFF;
        bool waited = false, timedOut = false, deadlocked = false, modeAborted = false;
        IOLockLock(l);
        /* r74 bounded reader-fairness yield: when a writer already holds writeCount > 0 on a
         * contested slot with waiting READ_ONLY reader(s) (e.g. 90 Hz WindowServer) and no
         * wait-for cycle, yield up to 2000 us until own writeCount == 0 || readerWaiters == 0. */
        if (!isReadOnly &&
            __atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE) &&
            gForeignTable.activeTotal > 0u &&
            xfForeignWriterShouldYield(&gForeignTable, sids, count, clientToken, ownerTaskKey)) {
            int yieldCycle = 0;
            (void)xfForeignFindHolderEx(&gForeignTable, sids, count,
                                        clientToken, ownerTaskKey, 0, nullptr, &yieldCycle);
            if (!yieldCycle) {
                uint64_t yieldDl = 0ull;
                clock_interval_to_deadline(XF_FOREIGN_READER_YIELD_MAX_US, kMicrosecondScale, &yieldDl);
                while (__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE) &&
                       __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) == 0 &&
                       __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u &&
                       __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) == startEpoch &&
                       xfForeignWriterShouldYield(&gForeignTable, sids, count, clientToken, ownerTaskKey)) {
                    if (mach_absolute_time() >= yieldDl)
                        break;
                    gForeignTable.activeWaiters++;
                    IOLockSleepDeadline(l, (event_t)&gForeignTable, yieldDl, THREAD_UNINT);
                    gForeignTable.activeWaiters--;
                }
            }
        }
        if (op == XF_FOREIGN_OP_WAIT_AND_MARK &&
            __atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE) && gForeignTable.activeTotal > 0u &&
            xfForeignHasForeignHoldEx(&gForeignTable, sids, count, clientToken, ownerTaskKey, isReadOnly)) {
            if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
                __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
                __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) != startEpoch) {
                modeAborted = true;
            } else {
                t0 = mach_absolute_time();
                absolutetime_to_nanoseconds(t0, &waitStartNs);
                const uint32_t exp1 = xfForeignExpireStale(&gForeignTable, waitStartNs, staleNs);
                if (exp1 > 0u) {
                    expired += exp1;
                    __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
                    if (gForeignTable.activeWaiters > 0u)
                        IOLockWakeup(l, (event_t)&gForeignTable, false);
                }
                while (__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE)) {
                    if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
                        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
                        __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) != startEpoch) {
                        modeAborted = true;
                        break;
                    }
                    uint64_t holderTaskKey = 0ull;
                    int cycle = 0;
                    const uint64_t holder = xfForeignFindHolderEx(&gForeignTable, sids, count,
                                                                  clientToken, ownerTaskKey, isReadOnly,
                                                                  &holderTaskKey, &cycle);
                    if (holder == 0ull)
                        break;
                    if (cycle) {
                        deadlocked = true;
                        break;
                    }
                    if (!waited) {
                        clock_interval_to_deadline(maxUs, kMicrosecondScale, &deadline);
                        waited = true;
                    }
                    if (mach_absolute_time() >= deadline) {
                        uint64_t timeoutNs = 0ull;
                        absolutetime_to_nanoseconds(mach_absolute_time(), &timeoutNs);
                        const uint32_t purged = xfForeignPurgeTimeoutAtEx(&gForeignTable, sids, count,
                                                                          clientToken, ownerTaskKey, isReadOnly,
                                                                          timeoutNs, staleNs, frameUs);
                        expired += purged;
                        if (purged > 0u) {
                            __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
                            if (gForeignTable.activeWaiters > 0u)
                                IOLockWakeup(l, (event_t)&gForeignTable, false);
                        }
                        timedOut = true;
                        break;
                    }
                    /* P1-7: register ALL blocking foreign holders; if waiter table is full, fail-safe timeout. */
                    const int wIdx = xfForeignWaiterEnterForSids(&gForeignTable, clientToken, ownerTaskKey,
                                                                 sids, count, isReadOnly);
                    if (wIdx < 0) {
                        timedOut = true;
                        break;
                    }
                    gForeignTable.activeWaiters++;
                    IOLockSleepDeadline(l, (event_t)&gForeignTable, deadline, THREAD_UNINT);
                    gForeignTable.activeWaiters--;
                    if (xfForeignWaiterLeaveEx(&gForeignTable, wIdx) && gForeignTable.activeWaiters > 0u)
                        IOLockWakeup(l, (event_t)&gForeignTable, false);
                }
            }
        }
        /* P0-1/P0-3: revalidate enable, sleep, mode-change, and epoch under lock
         * right before committing acquisition on ALL paths (contended AND uncontended). */
        if (!__atomic_load_n(&gForeignSurfOn, __ATOMIC_ACQUIRE)) {
            status = XF_FOREIGN_STATUS_OFF;
        } else if (deadlocked) {
            status = XF_FOREIGN_STATUS_DEADLOCK;
        } else if (timedOut || modeAborted ||
                   __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
                   __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
                   __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) != startEpoch) {
            modeAborted = true;
            status = XF_FOREIGN_STATUS_TIMEOUT;
        } else {
            absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
            const uint32_t exp2 = xfForeignExpireStaleRateLimited(&gForeignTable, nowNs, staleNs);
            if (exp2 > 0u) {
                expired += exp2;
                if (gForeignTable.activeWaiters > 0u)
                    IOLockWakeup(l, (event_t)&gForeignTable, false);
            }
            const uint32_t maxClientSlots = nvrm_uid_privileged((uint32_t)kauth_getuid())
                ? XF_FOREIGN_MAX_SLOTS_PRIV : XF_FOREIGN_MAX_SLOTS_CLIENT;
            status = xfForeignMarkPendingBatchCappedEx(&gForeignTable, sids, count,
                                                       clientToken, ownerTaskKey, isReadOnly,
                                                       nowNs, maxClientSlots);
            if (status == XF_FOREIGN_STATUS_CAP_REJECTED) {
                const uint32_t expRetry = xfForeignExpireStale(&gForeignTable, nowNs, staleNs);
                if (expRetry > 0u) {
                    expired += expRetry;
                    if (gForeignTable.activeWaiters > 0u)
                        IOLockWakeup(l, (event_t)&gForeignTable, false);
                    status = xfForeignMarkPendingBatchCappedEx(&gForeignTable, sids, count,
                                                               clientToken, ownerTaskKey, isReadOnly,
                                                               nowNs, maxClientSlots);
                }
            }
            __atomic_store_n(&gForeignSurfActive, gForeignTable.activeTotal, __ATOMIC_RELEASE);
        }
        IOLockUnlock(l);
        if (expired) OSAddAtomic64((SInt64)expired, &gCntForeignSurfExpired);
        if (status == XF_FOREIGN_STATUS_CAP_REJECTED) OSAddAtomic64(1, &gCntForeignSurfCapDrop);
        else if (status == XF_FOREIGN_STATUS_OK) OSAddAtomic64((SInt64)count, &gCntForeignSurfMarks);
        if (waited) {
            const uint64_t us = nvXeUs(t0);
            OSAddAtomic64(1, &gCntForeignSurfWaits);
            OSAddAtomic64((SInt64)us, &gCntForeignSurfWaitUs);
            if (!deadlocked && !timedOut && !modeAborted && status != XF_FOREIGN_STATUS_OFF && us > 0ull)
                nvXeGtOnForeignWait((int)(us > 50000ull ? 50000ull : us));
        }
        if (deadlocked) OSAddAtomic64(1, &gCntForeignSurfDeadlocks);
        if (timedOut) OSAddAtomic64(1, &gCntForeignSurfTimeouts);
        a->scalarOutput[0] = status;
        return kIOReturnSuccess;
    }
    return kIOReturnBadArgument;
}
#endif

static inline int xfConsumePairDirtyLocked(uint32_t dstSid, uint32_t srcSid,
                                           uint32_t *wx0, uint32_t *wy0,
                                           uint32_t *wx1, uint32_t *wy1,
                                           uint64_t *wBands, int *stDst, int *stSrc)
{
    const int status = xfWsDirtyConsumePairEx(&gWsDirtyTable, dstSid, srcSid,
                                              wx0, wy0, wx1, wy1, wBands, stDst, stSrc);
    __atomic_store_n(&gWsDirtyActive, gWsDirtyTable.activeCount, __ATOMIC_RELEASE);
    return status;
}
// true: the frame is on the panel (or kept back); false: copy it as before
static bool nvXeFlip(NVAccel *a, IOService *fb, unsigned head, IOSurface *s, void *pipe, IOAccelDisplayPipeTransaction2 *txn = nullptr, unsigned int origSid = 0)
{
    if (txn) {
        gXfTxnOpts = (int)txn->getTransactionOptions();
        gXfPlaneOpts = (int)txn->getPlaneTransactionOptions(0);
        gXfTxnDirtyBits = txn->getTransactionDirtyBits();
    }
    if (!gXeFlip || head != 4 || !s || !a) return false;
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) return false;
    if (!gXeMmio && a->fPCI) gXeMmio = a->fPCI->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache);
    if (!gXeMmio || gXeMmio->getLength() < 0x1000000) return xfNo(-8);
    if (s->getPixelFormat() != 0x42475241u) return xfNo(-9);   // 'BGRA': the plane's XRGB8888
    const unsigned long long W = s->getWidth(), H = s->getHeight(), P = s->getBytesPerRow();
    if (!W || !H || W > 16384 || H > 16384 || P < 4 * W || (P & 63)) return xfNo(-10);
    if (P > (uint64_t)XF_SLOT_PAGES * 4096u / H) return xfNo(XF_TOO_BIG);
    uint64_t dirtyForGt = 0ull;
    const uint64_t tws0 = mach_absolute_time();
    IOMemoryDescriptor *md = s->getMemoryDescriptor();
    const unsigned long long bytes = H * P;
    if (!md || md->getLength() < bytes) return xfNo(-11);
    volatile xf_u8 *bar = (volatile xf_u8 *)gXeMmio->getVirtualAddress();
    const int p = xf_pipe_find(bar, (xf_u32)W, (xf_u32)H, (xf_u32)P);
    if (p < 0) return xfNo(p);
    uint32_t wakeEpoch = 0u, wakeReloadMask = 0u;
    const bool hasWakeEpoch = nvXePollWakeEpoch(&wakeEpoch, &wakeReloadMask);
    const bool preNeedRebind =
        (__atomic_load_n(&gXfNeedWakeRebind, __ATOMIC_ACQUIRE) != 0u) ||
        (hasWakeEpoch && wakeEpoch != __atomic_load_n(&gXfSeenWakeEpochAtomic, __ATOMIC_ACQUIRE));
    if (preNeedRebind && __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE))
        xfAsyncDrain(true);
    OSAddAtomic64((SInt64)(xf_rd(bar, XF_PIPEDSL(p)) & 0xfffffu), &gXfSubmitDslTotal);
    const uint64_t prevLatch = __atomic_load_n(&gXfLastLatchAbs, __ATOMIC_ACQUIRE);
    if (prevLatch && tws0 > prevLatch) {
        uint64_t gapNs = 0; absolutetime_to_nanoseconds(tws0 - prevLatch, &gapNs);
        const uint64_t gapUs = gapNs / 1000ull;
        if (gapUs < 250000ull) {
            OSAddAtomic64(1, &gXfGapSamples);
            OSAddAtomic64((SInt64)gapUs, &gXfGapTotalUs);
            if ((SInt64)gapUs > gXfGapMaxUs) gXfGapMaxUs = (SInt64)gapUs;
        }
    }
    const unsigned int checkSid = origSid ? origSid : s->getSurfaceID();
    const uint32_t curModeEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
    const uint32_t flipTick = __atomic_add_fetch(&gXeFlipTimingTick, 1u, __ATOMIC_RELAXED);
    if (curModeEpoch != __atomic_load_n(&gXeLastTimingEpoch, __ATOMIC_ACQUIRE) || (flipTick & 15u) == 1u) {
        __atomic_store_n(&gXeLastTimingEpoch, curModeEpoch, __ATOMIC_RELEASE);
        (void)nvXeRefreshHeadFrameUs(fb, 4u, true);
    }
    const uint32_t headFrameUs = nvXeHeadFrameUs(4u);
    const int syncMode = gXeFlipSync;
    if (syncMode != 0) {
        if (xfAsyncAnyBusy()) {
            xfAsyncDrain(false);
            if (xfAsyncAnyBusy())
                return xfNo(XF_NO_SLOT);
        }
        if (!nvSurfWaitReady(checkSid) || !nvAccelSurfCopyReady(s, head)) { OSAddAtomic64(1, &gCntXfKept); return true; }
    } else if (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) &&
               (!gXeFlipPipe || __atomic_load_n(&gXfAs.hasNext, __ATOMIC_ACQUIRE))) {
        // Wait up to 1.25 refresh (adaptive from NVRMFlipWaitUs) for the in-flight slot to free
        if (IOLock *al = xfAsLock()) {
            OSAddAtomic64(1, &gCntXfAsyncWaits);
            bool hasFlipWaitProp = false;
            const uint64_t waitUs64 = nvAccelFlipWaitUsEx(fb, &hasFlipWaitProp);
            uint32_t maxWaitUs;
            if (!hasFlipWaitProp || waitUs64 == 0ull)
                maxWaitUs = (headFrameUs * 5u) / 4u;
            else if (waitUs64 > 45000ull)
                maxWaitUs = 45000u;
            else if (waitUs64 < 4000ull)
                maxWaitUs = 4000u;
            else
                maxWaitUs = (uint32_t)waitUs64;
            const uint32_t stepUs = xfAsyncWaitStepUs(headFrameUs);
            uint64_t end = 0; clock_interval_to_deadline(maxWaitUs, kMicrosecondScale, &end);
            IOLockLock(al);
            while (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) &&
                   (!gXeFlipPipe || __atomic_load_n(&gXfAs.hasNext, __ATOMIC_ACQUIRE)) &&
                   mach_absolute_time() < end) {
                uint64_t next = 0; clock_interval_to_deadline(stepUs, kMicrosecondScale, &next);
                if (next > end) next = end;
                IOLockSleepDeadline(al, (event_t)(gXeFlipPipe ? (void *)&gXfAs.nextS : (void *)&gXfAs.busy), next, THREAD_UNINT);
            }
            IOLockUnlock(al);
        }
    }
    IOLock *l = xfLock();
    if (!l) return xfNo(-8);
    IOLockLock(l);
    gXf.bar = bar; gXf.pte = gXfPte; gXf.pipe = p;
    __atomic_store_n(&gXfPollPipe, p, __ATOMIC_RELEASE);
    __atomic_store_n(&gXfPollBar, bar, __ATOMIC_RELEASE);
    const xf_u32 rawLive0 = xf_rd(bar, XF_PLANE_SURFLIVE(p));
    if (xf_mmio_dead(rawLive0) || !xf_pipe_on(bar, p)) {
        IOLockUnlock(l);
        return xfNo(XF_NO_PIPE);
    }
    const xf_u32 liveNow = rawLive0 & ~0xfffu;
    gXf.front = liveNow;
    const xf_u64 key = (xf_u64)(uintptr_t)md;
    bool mappedNewSlot = false;
    int i = xf_lookup(&gXf, key);
    const int pteOk = (i >= 0) ? xf_slot_pte_intact(&gXf, i) : 1;
    const int needRebind = xfPipeNeedsWakeRebind(gXfSeenWakeEpoch,
                                                 hasWakeEpoch ? wakeEpoch : gXfSeenWakeEpoch,
                                                 wakeReloadMask,
                                                 (__atomic_load_n(&gXfNeedWakeRebind, __ATOMIC_ACQUIRE) != 0u ||
                                                  __atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u) ? 1 : 0,
                                                 pteOk);
    if (needRebind) {
        if (xfAsyncAnyBusy()) {
            IOLockUnlock(l);
            xfAsyncDrain(true);
            IOLockLock(l);
            if (!gXeFlip || __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u || !xf_pipe_on(bar, p)) {
                IOLockUnlock(l);
                return false;
            }
            gXf.bar = bar; gXf.pte = gXfPte; gXf.pipe = p;
            __atomic_store_n(&gXfPollPipe, p, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfPollBar, bar, __ATOMIC_RELEASE);
        }
        const bool dropForReload = hasWakeEpoch &&
            (xfPipeWakeDropPlacement(gXfSeenWakeEpoch, wakeEpoch, wakeReloadMask) != 0);
        bool stillBusy = false;
        bool pendingDrop = false;
        if (IOLock *al = xfAsLock()) {
            IOLockLock(al);
            stillBusy = (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0);
            if (stillBusy) {
                /* Bounded 600 ms drain expired while async worker is still alive: atomically publish
                 * deferred invalidation under gXfAsLock so xfAsyncRun cannot clear busy=0 unseen. */
                if (dropForReload)
                    __atomic_store_n(&gXfPendingRebindDropPlacement, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfPendingRebindInvalidate, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfNeedWakeRebind, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
            } else {
                pendingDrop = (__atomic_exchange_n(&gXfPendingRebindDropPlacement, 0u, __ATOMIC_ACQ_REL) != 0u);
                __atomic_store_n(&gXfPendingRebindInvalidate, 0u, __ATOMIC_RELEASE);
            }
            IOLockUnlock(al);
        } else {
            stillBusy = xfAsyncAnyBusy();
            if (stillBusy) {
                if (dropForReload)
                    __atomic_store_n(&gXfPendingRebindDropPlacement, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfPendingRebindInvalidate, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfNeedWakeRebind, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
            } else {
                pendingDrop = (__atomic_exchange_n(&gXfPendingRebindDropPlacement, 0u, __ATOMIC_ACQ_REL) != 0u);
                __atomic_store_n(&gXfPendingRebindInvalidate, 0u, __ATOMIC_RELEASE);
            }
        }
        if (stillBusy) {
            IOLockUnlock(l);
            return xfNo(XF_NO_SLOT);
        }
        const XfPipeHwState hwRebind = xfProbePipeHwState(bar, p);
        const bool keepPlaced = (!dropForReload && !pendingDrop && gXf.placed != 0 && gXf.base[0] != 0u);
        xfInvalidateAllLocked(!keepPlaced, true /* clear our stale PTEs if GGTT survived brief sleep */, hwRebind);
        if (!gXf.placed) {
            char map[XF_MAP_CHUNKS + 1]; int cand = 0, uni = 0;
            const uint64_t tp0 = mach_absolute_time();
            const int np = xf_place(&gXf, map, &cand, &uni);
            uint64_t pns = 0; absolutetime_to_nanoseconds(mach_absolute_time() - tp0, &pns);
            snprintf(gXfGgtt, sizeof gXfGgtt, "%d slot(s) %08x %08x %08x %08x; scratch %llx; %d/%d ranges free; %llu ms; map %s",
                     np, gXf.base[0], gXf.base[1], gXf.base[2], gXf.base[3], gXf.scratch, uni, cand, pns / 1000000ull, map);
        }
        if (hasWakeEpoch) {
            gXfSeenWakeEpoch = wakeEpoch;
            __atomic_store_n(&gXfSeenWakeEpochAtomic, wakeEpoch, __ATOMIC_RELEASE);
        }
        __atomic_store_n(&gXfNeedWakeRebind, 0u, __ATOMIC_RELEASE);
        __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
        OSAddAtomic64(1, &gCntXfWakeRebinds);
        ALOG("xeflip: wake/epoch GGTT rebind #%lld (epoch %u, reload 0x%x, pteOk %d, placed %d)",
             (long long)gCntXfWakeRebinds, wakeEpoch, wakeReloadMask, pteOk, gXf.placed);
        i = -1;
    }
    if (i < 0) {
        const xf_u32 pages = (xf_u32)((bytes + 4095) >> 12);
        if (pages > XF_SLOT_PAGES) { IOLockUnlock(l); return xfNo(XF_TOO_BIG); }
        const uint32_t rebindGenPre = gXfRebindGen;
        IOLockUnlock(l);
        const uint64_t t0 = mach_absolute_time();
        if (md->prepare() != kIOReturnSuccess) return xfNo(-11);
        IOMemoryMap *preMap = md->map(kIOMapDefaultCache);
        if (preMap && (!preMap->getVirtualAddress() || preMap->getLength() < bytes)) {
            preMap->release();
            preMap = nullptr;
        }
        const int clwbReq = __atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE);
        if (clwbReq != 0 && !preMap) {
            md->complete();
            return xfNo(-12);
        }
        if (preMap) {
            volatile const uint8_t *va = (volatile const uint8_t *)preMap->getVirtualAddress();
            const size_t len = (size_t)preMap->getLength();
            if (va) {
                for (size_t off = 0u; off < len; off += 4096u)
                    (void)va[off];
            }
        }
        IOLockLock(l);
        if (!gXeFlip ||
            __atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) != 0 ||
            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
            __atomic_load_n(&gXfNeedWakeRebind, __ATOMIC_ACQUIRE) != 0u ||
            __atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u ||
            !gXf.placed ||
            gXfRebindGen != rebindGenPre ||
            !xf_pipe_on(bar, p)) {
            if (preMap) preMap->release();
            md->complete();
            IOLockUnlock(l);
            return false;
        }
        gXf.bar = bar; gXf.pte = gXfPte; gXf.pipe = p;
        __atomic_store_n(&gXfPollPipe, p, __ATOMIC_RELEASE);
        __atomic_store_n(&gXfPollBar, bar, __ATOMIC_RELEASE);
        const xf_u32 rawLivePost = xf_rd(bar, XF_PLANE_SURFLIVE(p));
        if (xf_mmio_dead(rawLivePost)) {
            if (preMap) preMap->release();
            md->complete();
            IOLockUnlock(l);
            return xfNo(XF_NO_PIPE);
        }
        gXf.front = rawLivePost & ~0xfffu;
        i = xf_lookup(&gXf, key);
        if (i >= 0) {
            if (preMap) preMap->release();
            md->complete();
        } else {
            if (__atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE) != 0 &&
                (!preMap || !preMap->getVirtualAddress() || preMap->getLength() < bytes)) {
                if (preMap) preMap->release();
                md->complete();
                IOLockUnlock(l);
                return xfNo(-12);
            }
            int skip1 = -1, skip2 = -1;
            if (IOLock *al = xfAsLock()) {
                IOLockLock(al);
                skip1 = gXfAs.curSlot;
                skip2 = gXfAs.nextSlot;
                if (syncMode == 0) { gXf.pending = 0; }
                i = xf_pick_ex(&gXf, skip1, skip2);
                if (i >= 0 && (i == gXfAs.curSlot || i == gXfAs.nextSlot))
                    i = -1;
                IOLockUnlock(al);
            } else {
                if (syncMode == 0) { gXf.pending = 0; }
                i = xf_pick_ex(&gXf, skip1, skip2);
            }
            if (i < 0 || xfReserveBusy(i)) {
                if (preMap) preMap->release();
                md->complete();
                IOLockUnlock(l);
                return xfNo(XF_NO_SLOT);
            }
            xfRelease(i);
            bool whole = true;
            for (xf_u32 k = 0; k < pages && whole; ) {
                IOByteCount segLen = 0;
                const addr64_t pa = md->getPhysicalSegment((IOByteCount)k << 12, &segLen, kIOMemoryMapperNone);
                xf_u32 added = 0;
                if (!xf_fill_phys_run(gXfPhys, pages, k, (xf_u64)pa, (xf_u64)segLen, &added)) whole = false;
                else k += added;
            }
            int r = whole ? xf_map(&gXf, i, key, gXfPhys, pages) : -11;
            if (r == XF_SLOT_BUSY && !xfAsyncAnyBusy() && (!gXf.boot || gXf.front == gXf.boot)) {
                /* Post-wake GGTT collision fallback: relocate all slots cleanly via full xf_place(). */
                char map[XF_MAP_CHUNKS + 1]; int cand = 0, uni = 0;
                const XfPipeHwState hwReloc = xfProbePipeHwState(bar, p);
                xfInvalidateAllLocked(true, true, hwReloc);
                gXf.bar = bar; gXf.pte = gXfPte; gXf.pipe = p;
                __atomic_store_n(&gXfPollPipe, p, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfPollBar, bar, __ATOMIC_RELEASE);
                const int np = xf_place(&gXf, map, &cand, &uni);
                snprintf(gXfGgtt, sizeof gXfGgtt, "%d slot(s) %08x %08x %08x %08x; scratch %llx; %d/%d ranges free; reloc; map %s",
                         np, gXf.base[0], gXf.base[1], gXf.base[2], gXf.base[3], gXf.scratch, uni, cand, map);
                ALOG("xeflip: post-wake slot collision -> relocated GGTT: %s", gXfGgtt);
                i = xf_pick_ex(&gXf, -1, -1);
                r = (i >= 0 && !xfReserveBusy(i) && whole) ? xf_map(&gXf, i, key, gXfPhys, pages) : XF_NO_SLOT;
            }
            if (r != XF_OK) {
                if (preMap) preMap->release();
                md->complete();
                IOLockUnlock(l);
                return xfNo(r);
            }
            md->retain();
            __atomic_store_n(&gXfMd[i], md, __ATOMIC_RELEASE);
            gXfMap[i] = preMap; preMap = nullptr;
            gXfGeo[i][0] = W; gXfGeo[i][1] = H; gXfGeo[i][2] = P;
            xfClwbSlotOnMap(&gXfClwbSlot[i], (uint32_t)W, (uint32_t)H);
            mappedNewSlot = true;
            gXfMapUs = (int)nvXeUs(t0);
            const SInt64 nm = OSAddAtomic64(1, &gCntXfMaps);
            if (nm < 8) ALOG("xeflip: surface 0x%x %llux%llu pitch %llu -> slot %d at GGTT 0x%08x (%u pages, %d us)",
                             s->getSurfaceID(), W, H, P, i, xf_slot_addr(&gXf, i), pages, gXfMapUs);
        }
    }
    if (gXfGeo[i][0] != W || gXfGeo[i][1] != H || gXfGeo[i][2] != P) {
        // Keep live and queued pages pinned until normal eviction, but force a fresh lookup.
        gXf.s[i].key = 0u;
        xfClwbSlotOnHome(&gXfClwbSlot[i]);
        IOLockUnlock(l);
        return xfNo(-10);
    }
    if (__atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE) != 0 &&
        (!gXfMap[i] || !gXfMap[i]->getVirtualAddress() || gXfMap[i]->getLength() < bytes)) {
        IOLockUnlock(l);
        return xfNo(-12);
    }
    const uint32_t dstSid = (uint32_t)s->getSurfaceID();
    if (gXfSlotDstSid[i] && gXfSlotDstSid[i] != dstSid) {
        xfForgetSlotSeedsLocked(i);
        xfClwbSlotOnHome(&gXfClwbSlot[i]);
    }
    const uint32_t effectiveOrigSid = origSid ? (uint32_t)origSid : dstSid;
    const uint32_t txnId = txn ? (uint32_t)txn->getTransactionID() : 0u;
    __atomic_store_n(&gXfSlotDstSid[i], dstSid, __ATOMIC_RELEASE);
    gXfSlotOrigSid[i] = effectiveOrigSid;
    // Pure-integer per-slot dirty accumulation from Selector 1 (gWsDirtyTable).
    // Consume BOTH dstSid (s->getSurfaceID(), e.g. _wsCompSurf) and srcSid (checkSid / origSid,
    // where nvmtl_ws_mark_pending records WindowServer damage), merging legacy rects and 64-bit
    // row-band bitmasks safely with zero slot leak.
    // Hardware coherency invariant: xfClwbSlotAccumulateEx forces full-surface CLWB until slot i
    // has completed its first full-surface flush, or whenever Selector 1 rect/mask is absent/sticky-full/invalid.
    {
        uint32_t wx0 = 0u, wy0 = 0u, wx1 = 0u, wy1 = 0u;
        uint64_t wBands = 0ull;
        int stDst = XF_WS_DIRTY_ABSENT, stSrc = XF_WS_DIRTY_ABSENT;
        const uint32_t srcSid = (checkSid != 0u && checkSid != dstSid) ? (uint32_t)checkSid : 0u;
        const int dirtyStatus = xfConsumePairDirtyLocked(dstSid, srcSid,
                                                         &wx0, &wy0, &wx1, &wy1, &wBands, &stDst, &stSrc);
        if (dirtyStatus == XF_WS_DIRTY_ABSENT) OSAddAtomic64(1, &gCntXfDirtyAbsent);
        else if (dirtyStatus == XF_WS_DIRTY_FULL) {
            OSAddAtomic64(1, &gCntXfDirtyFull);
            if ((stDst == XF_WS_DIRTY_PARTIAL && stSrc == XF_WS_DIRTY_FULL) ||
                (stSrc == XF_WS_DIRTY_PARTIAL && stDst == XF_WS_DIRTY_FULL))
                OSAddAtomic64(1, &gCntXfDirtyPairSplit);
        } else if (dirtyStatus == XF_WS_DIRTY_PARTIAL) {
            OSAddAtomic64(1, &gCntXfDirtyPartial);
        }
        const int hasWsDirty = (dirtyStatus == XF_WS_DIRTY_PARTIAL) ? 1 : 0;
        const uint64_t dirtyArea = xfClwbSlotAccumulateEx(&gXfClwbSlot[i], hasWsDirty,
                                                          wx0, wy0, wx1, wy1, wBands,
                                                          (uint32_t)W, (uint32_t)H);
        dirtyForGt = hasWsDirty ? dirtyArea
                   : (dirtyStatus == XF_WS_DIRTY_FULL ? ((uint64_t)W * (uint64_t)H) : 0ull);
    }
    if (syncMode == 0 && gXf.boot &&
        !__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) &&
        !__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) &&
        !__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) &&
        xf_pipe_on(bar, p)) {
        const xf_u32 targetAddr = xf_slot_addr(&gXf, i);
        const xf_u32 rawLiveFront = xf_rd(bar, XF_PLANE_SURFLIVE(p));
        const xf_u32 curLiveFront = xf_mmio_dead(rawLiveFront) ? 0xfffff000u : (rawLiveFront & ~0xfffu);
        if (!xf_mmio_dead(rawLiveFront)) gXf.front = curLiveFront;
        const int frontSlotNow = (!xf_mmio_dead(rawLiveFront) && curLiveFront != gXf.boot) ? xf_slot_of(&gXf, curLiveFront) : -1;
        uint32_t frontLockDst = 0u, frontLockOrig = 0u;
        if (frontSlotNow >= 0 && frontSlotNow < XF_SLOTS && frontSlotNow != i) {
            frontLockDst = gXfSlotDstSid[frontSlotNow];
            frontLockOrig = gXfSlotOrigSid[frontSlotNow];
            if (frontLockDst == dstSid || frontLockDst == effectiveOrigSid) frontLockDst = 0u;
            if (frontLockOrig == dstSid || frontLockOrig == effectiveOrigSid || frontLockOrig == frontLockDst) frontLockOrig = 0u;
        }
        if (IOLock *al = xfAsLock()) {
            IOLockLock(al);
            if (__atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) ||
                __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) ||
                __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) ||
                !xf_pipe_on(bar, p) ||
                (mappedNewSlot && (i == gXfAs.curSlot || i == gXfAs.nextSlot))) {
                IOLockUnlock(al);
            } else if (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE)) {
                xfAheadPresentLocked(effectiveOrigSid, tws0, headFrameUs);
                IOSurface *old = gXfAs.nextS;
                void *oldPipe = gXfAs.nextPipe;
                IOService *oldFb = gXfAs.nextFb;
                const bool signalOldPipe = xfPipeShouldSignalOverwrite(oldPipe != nullptr ? 1 : 0,
                                                                       gXfAs.curEarlyDone != 0u ? 1 : 0,
                                                                       oldPipe == gXfAs.pipe ? 1 : 0) != 0;
                ((OSObject *)s)->retain();
                if (pipe) ((OSObject *)pipe)->retain();
                if (fb) fb->retain();
                gXfAs.nextS = s; gXfAs.nextWaitSid = checkSid; gXfAs.nextDstSid = dstSid; gXfAs.nextOrigSid = effectiveOrigSid;
                gXfAs.nextTxnId = txnId; gXfAs.nextSlot = i;
                gXfAs.nextPipe = pipe; gXfAs.nextFb = fb;
                gXfAs.nextSubAbs = tws0;
                __atomic_store_n(&gXfAs.hasNext, 1, __ATOMIC_RELEASE);
                __atomic_store_n(&gXfLastFlip, mach_absolute_time(), __ATOMIC_RELEASE);
                IOLockUnlock(al);
                IOLockUnlock(l);
                if (old) { OSAddAtomic64(1, &gCntXfAsyncDrops); ((OSObject *)old)->release(); }
                if (oldPipe) {
                    if (signalOldPipe)
                        _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(oldPipe, nullptr);
                    ((OSObject *)oldPipe)->release();
                }
                if (oldFb) oldFb->release();
#ifdef NMX_XEGFX
                nvXeGtOnFlip(dirtyForGt, W * H);
#endif
                gXfWsUs = (int)nvXeUs(tws0);
                return true;
            } else {
                if (!gXfAs.call) gXfAs.call = thread_call_allocate_with_options(xfAsyncRun, nullptr, THREAD_CALL_PRIORITY_HIGH, THREAD_CALL_OPTIONS_ONCE);
                if (gXfAs.call) {
                    xfAheadPresentLocked(effectiveOrigSid, tws0, headFrameUs);
                    const int readyEmaSnap =
#ifdef NMX_XEGFX
                        __atomic_load_n(&gXeWsReadyEmaUs, __ATOMIC_RELAXED);
#else
                        0;
#endif
                    const int lastReadySnap = __atomic_load_n(&gXfReadyUs, __ATOMIC_RELAXED);
                    const int earlyStart = xfPipeCanEarlyStartAdaptive(xfAheadWantsEarly(&gXfAhead, gXeFlipPipe), nvSurfGpuIsOn(),
                                                                       txn != nullptr ? 1 : 0, txnId,
                                                                       gXf.boot, targetAddr, curLiveFront,
                                                                       readyEmaSnap, lastReadySnap,
                                                                       headFrameUs);
                    ((OSObject *)s)->retain();
                    if (pipe) ((OSObject *)pipe)->retain();
                    if (fb) fb->retain();
                    __atomic_store_n(&gXfAs.pipe, pipe, __ATOMIC_RELEASE);
                    gXfAs.fb = fb; gXfAs.s = s; gXfAs.waitSid = checkSid; gXfAs.dstSid = dstSid; gXfAs.origSid = effectiveOrigSid;
                    gXfAs.txnId = txnId; gXfAs.slot = i;
                    gXfAs.curEarlyDone = earlyStart ? 1u : 0u;
                    gXfAs.subAbs = tws0;
                    gXfAs.curSlot = i; gXfAs.nextSlot = -1; gXfAs.nextS = nullptr;
                    gXfAs.nextPipe = nullptr; gXfAs.nextFb = nullptr;
                    gXfAs.nextWaitSid = 0; gXfAs.nextDstSid = 0; gXfAs.nextOrigSid = 0; gXfAs.nextTxnId = 0;
                    __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
                    if (earlyStart && (frontLockDst != 0u || frontLockOrig != 0u))
                        xfScanoutHoldSet(frontLockDst, frontLockOrig, curLiveFront);
                    else
                        xfScanoutHoldClear();
                    if (earlyStart) OSAddAtomic64(1, &gCntXfEarlyDone);
                    __atomic_store_n(&gXfLastFlip, mach_absolute_time(), __ATOMIC_RELEASE);
                    __atomic_store_n(&gXfAs.busy, 1, __ATOMIC_RELEASE);
                    thread_call_enter(gXfAs.call);
                    IOLockUnlock(al);
                    IOLockUnlock(l);
#ifdef NMX_XEGFX
                    nvXeGtOnFlip(dirtyForGt, W * H);
#endif
                    gXfWsUs = (int)nvXeUs(tws0);
                    return true;
                }
                IOLockUnlock(al);
            }
        }
    }
    if (syncMode == 0) {
        if (xfAsyncAnyBusy()) {
            IOLockUnlock(l);
            xfAsyncDrain(false);
            return xfNo(XF_NO_SLOT);
        }
        const uint32_t genBeforeWait = gXfRebindGen;
        const xf_u64 slotKeyBeforeWait = gXf.s[i].key;
        IOLockUnlock(l);
        const bool readyNow = nvSurfWaitReady(checkSid) && nvAccelSurfCopyReady(s, head);
        if (!readyNow) {
            OSAddAtomic64(1, &gCntXfKept);
            return true;
        }
        IOLockLock(l);
        if (!gXeFlip ||
            __atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) != 0 ||
            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
            __atomic_load_n(&gXfNeedWakeRebind, __ATOMIC_ACQUIRE) != 0u ||
            __atomic_load_n(&gXfPendingRebindInvalidate, __ATOMIC_ACQUIRE) != 0u ||
            !gXf.placed ||
            gXfRebindGen != genBeforeWait ||
            xfAsyncAnyBusy() ||
            !xf_pipe_on(bar, p) ||
            gXf.s[i].key != slotKeyBeforeWait ||
            !gXfMd[i]) {
            IOLockUnlock(l);
            return xfNo(XF_NO_SLOT);
        }
        const xf_u32 rawLiveWait = xf_rd(bar, XF_PLANE_SURFLIVE(p));
        if (xf_mmio_dead(rawLiveWait)) {
            IOLockUnlock(l);
            return xfNo(XF_NO_PIPE);
        }
        gXf.front = rawLiveWait & ~0xfffu;
        {
            uint32_t wx0 = 0u, wy0 = 0u, wx1 = 0u, wy1 = 0u;
            uint64_t wBands = 0ull;
            int stDst = XF_WS_DIRTY_ABSENT, stSrc = XF_WS_DIRTY_ABSENT;
            const uint32_t srcSid = (checkSid != 0u && checkSid != dstSid) ? (uint32_t)checkSid : 0u;
            const int dirtyStatus = xfConsumePairDirtyLocked(dstSid, srcSid,
                                                             &wx0, &wy0, &wx1, &wy1, &wBands, &stDst, &stSrc);
            if (dirtyStatus == XF_WS_DIRTY_PARTIAL) {
                const uint64_t dirtyArea = xfClwbSlotAccumulateEx(&gXfClwbSlot[i], 1,
                                                                  wx0, wy0, wx1, wy1, wBands,
                                                                  (uint32_t)W, (uint32_t)H);
                dirtyForGt += dirtyArea;
            } else if (dirtyStatus == XF_WS_DIRTY_FULL) {
                (void)xfClwbSlotAccumulateEx(&gXfClwbSlot[i], 0, 0u, 0u, 0u, 0u, 0ull, (uint32_t)W, (uint32_t)H);
                dirtyForGt = (uint64_t)W * (uint64_t)H;
            }
        }
    }
    if (xfAsyncAnyBusy()) {
        IOLockUnlock(l);
        return xfNo(XF_NO_SLOT);
    }
    {
        const int clwbMode = __atomic_load_n(&gXeFlipClwb, __ATOMIC_ACQUIRE);
        if (clwbMode != 0 && (!gXfMap[i] || !gXfMap[i]->getVirtualAddress() || gXfMap[i]->getLength() < bytes)) {
            IOLockUnlock(l);
            return xfNo(-12);
        }
        if (gXfMap[i] && gXfMap[i]->getVirtualAddress() != 0 && gXfMap[i]->getLength() >= bytes) {
            XfClwbRect flushRect = {};
            const uint32_t sw = (uint32_t)gXfGeo[i][0], sh = (uint32_t)gXfGeo[i][1];
            const size_t pitch = (size_t)gXfGeo[i][2];
            gXfCacheUs = 0;
            if (xfTakeFlushLocked(i, sw, sh, clwbMode, s, checkSid, &flushRect)) {
                const uint64_t tCache = mach_absolute_time();
                const size_t lines = xfFlushRegion((uintptr_t)gXfMap[i]->getVirtualAddress(),
                                                   (size_t)gXfMap[i]->getLength(),
                                                   sw, sh, pitch, flushRect, clwbMode);
                gXfCacheUs = (int)nvXeUs(tCache);
                if (lines > 0u) {
                    OSAddAtomic64((SInt64)lines, &gCntXfClwbLines);
                    OSAddAtomic64(1, flushRect.isFull ? &gCntXfClwbFull : &gCntXfClwbPartial);
                }
                xfClwbSlotCompleteFlush(&gXfClwbSlot[i], flushRect, sw, sh, lines > 0u ? 1 : 0);
                if (lines == 0u) {
                    IOLockUnlock(l);
                    return xfNo(-12);
                }
            }
        } else if (clwbMode == 0) {
            xfClwbSlotOnClwbDisabled(&gXfClwbSlot[i]);
        }
    }
    if (!gXf.boot && gXfSavedBoot != 0u) {
        const xf_u32 rawSurf = xf_rd(bar, XF_PLANE_SURF(p));
        const xf_u32 surfAddr = xf_mmio_dead(rawSurf) ? 0u : (rawSurf & ~0xfffu);
        if (surfAddr == 0u || xf_slot_of(&gXf, surfAddr) >= 0)
            gXf.boot = gXfSavedBoot;
    }
    const int forceSurf = (__atomic_exchange_n(&gXfForceSurfProgram, 0u, __ATOMIC_ACQ_REL) != 0u) ? 1 : 0;
    const uint64_t t1 = mach_absolute_time();
    const int r = xf_flip_ex(&gXf, i, forceSurf);
    gXfFlipUs = (int)nvXeUs(t1);
    IOService *oldFbSync = nullptr;
    if (r == XF_OK) {
        if (gXf.boot != 0u && gXfSavedBoot == 0u) gXfSavedBoot = gXf.boot;
        oldFbSync = xfSwapFbLocked(fb);
        xfDrainRetiredLocked(gXf.front, true);
        xfScanoutHoldClear();
        __atomic_store_n(&gXfLastFlip, mach_absolute_time(), __ATOMIC_RELEASE);
    } else {
        if (forceSurf) __atomic_store_n(&gXfForceSurfProgram, 1u, __ATOMIC_RELEASE);
        if (gXf.bar && xf_pipe_on(bar, p)) {
            const xf_u32 rawFailSync = xf_rd(bar, XF_PLANE_SURFLIVE(p));
            if (!xf_mmio_dead(rawFailSync))
                gXf.front = rawFailSync & ~0xfffu;
            else if (gXf.boot)
                gXf.front = xf_slot_addr(&gXf, i);
        }
        for (int j = 0; j < XF_SLOTS; j++) xfClwbSlotOnHome(&gXfClwbSlot[j]);
    }
    IOLockUnlock(l);
    if (oldFbSync) oldFbSync->release();
#ifdef NMX_XEGFX
    nvXeGtOnFlip(dirtyForGt, W * H);
#endif
    gXfWsUs = (int)nvXeUs(tws0);
    if (r != XF_OK) return xfNo(r);
    const SInt64 n = OSAddAtomic64(1, &gCntXfFlips);
    if (n < 3 || n == 600) ALOG("xeflip: frame #%lld on the panel straight from surface 0x%x (slot %d, %d us to latch, boot 0x%08x)",
                                (long long)n + 1, s->getSurfaceID(), i, gXfFlipUs, gXf.boot);
    xfArmIdle();
    return true;
}
// after a copied frame (it went into the boot framebuffer): show the boot framebuffer again
static void nvXeFlipHome(void)
{
    xfAsyncDrain(true);
    IOLock *l = gXfLock;
    if (!l) return;
    IOLockLock(l);
    if (gXf.bar && gXf.boot && gXf.front != gXf.boot && xf_home(&gXf)) {
        for (int j = 0; j < XF_SLOTS; j++) xfClwbSlotOnHome(&gXfClwbSlot[j]);
        xfDrainRetiredLocked(gXf.boot, true);
        OSAddAtomic64(1, &gCntXfHomes);
    }
    IOLockUnlock(l);
}
// Drain async worker, home panel if currently scanning out an owned scale dstSurf, release
// unpinned GGTT slots matching ownedDstSids, and report any still-pinned dstSids so caller
// never releases a dstSurf still in active curSlot/nextSlot or live PLANE_SURFLIVE scanout.
static void nvXeFlipReleaseOwnedScaleSlots(const uint32_t *ownedDstSids, unsigned nOwned,
                                           int *outAsyncBusy, uint32_t *outCurDstSid,
                                           uint32_t *outNextDstSid, uint32_t *outLiveDstSid)
{
    if (outAsyncBusy) *outAsyncBusy = 0;
    if (outCurDstSid) *outCurDstSid = 0u;
    if (outNextDstSid) *outNextDstSid = 0u;
    if (outLiveDstSid) *outLiveDstSid = 0u;
    if (!ownedDstSids || nOwned == 0u) return;

    xfAsyncDrain(true);

    int asyncBusy = __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0 ? 1 : 0;
    uint32_t curDstSid = 0u, nextDstSid = 0u, liveDstSid = 0u;

    if (IOLock *l = gXfLock) {
        NVAccel *scaleAccel = NVAccel::retainLive();
        IOLockLock(l);
        int curS = -1, nextS = -1;
        if (IOLock *al = gXfAsLock) {
            IOLockLock(al);
            asyncBusy = __atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0 ? 1 : 0;
            curS = gXfAs.curSlot;
            nextS = gXfAs.nextSlot;
            IOLockUnlock(al);
        }
        if (asyncBusy) {
            if (curS >= 0 && curS < XF_SLOTS) curDstSid = gXfSlotDstSid[curS];
            if (nextS >= 0 && nextS < XF_SLOTS) nextDstSid = gXfSlotDstSid[nextS];
        }
        const XfPipeHwState hw = xfProbePipeHwState(gXf.bar, gXf.pipe);
        int liveSlot = -1;
        if (hw.pipeOn && !hw.mmioUnknown && hw.liveSurf && gXf.boot) {
            gXf.front = hw.liveSurf;
            if (hw.liveSurf != gXf.boot) liveSlot = xf_slot_of(&gXf, hw.liveSurf);
        }
        if (!asyncBusy && liveSlot >= 0 && liveSlot < XF_SLOTS) {
            const uint32_t liveSid = gXfSlotDstSid[liveSlot];
            bool liveOwned = false;
            for (unsigned j = 0; j < nOwned && !liveOwned; j++)
                if (ownedDstSids[j] && ownedDstSids[j] == liveSid) liveOwned = true;
            if (liveOwned && xfHomeWithCopy(scaleAccel))
                liveSlot = -1;
        }
        if (liveSlot >= 0 && liveSlot < XF_SLOTS)
            liveDstSid = gXfSlotDstSid[liveSlot];

        for (int k = 0; k < XF_SLOTS; k++) {
            const uint32_t slotSid = gXfSlotDstSid[k];
            if (!slotSid) continue;
            bool match = false;
            for (unsigned j = 0; j < nOwned && !match; j++)
                if (ownedDstSids[j] == slotSid) match = true;
            if (!match) continue;
            if (k == liveSlot) continue;
            if (asyncBusy && (k == curS || k == nextS)) continue;
            if (hw.mmioUnknown || (hw.pipeOn && liveSlot < 0))
                xfQuarantineSlotLocked(k, xf_slot_addr(&gXf, k));
            else
                xfRelease(k);
        }
        IOLockUnlock(l);
        if (scaleAccel) scaleAccel->release();
    }

    if (outAsyncBusy) *outAsyncBusy = asyncBusy;
    if (outCurDstSid) *outCurDstSid = curDstSid;
    if (outNextDstSid) *outNextDstSid = nextDstSid;
    if (outLiveDstSid) *outLiveDstSid = liveDstSid;
}
// the accelerator stops: last frame into the boot framebuffer, boot framebuffer on the panel, surfaces let go
static volatile uint32_t gXfShutdownDone = 0u;
static void nvXeFlipShutdown(NVAccel *accel)
{
    uint32_t expected = 0u;
    if (!__atomic_compare_exchange_n(&gXfShutdownDone, &expected, 1u, false,
                                     __ATOMIC_ACQ_REL, __ATOMIC_RELAXED))
        return;
    gXeFlip = 0;
    __atomic_store_n(&gXfAs.stop, 1, __ATOMIC_RELEASE);
    xfScanoutHoldClear();
    xfHdmiCopyHoldWake();
    struct thread_call *ic = nullptr;
    if (IOLock *il = xfIdleLock()) {
        IOLockLock(il);
        ic = gXfIdleCall;
        __atomic_store_n(&gXfIdleCall, (struct thread_call *)nullptr, __ATOMIC_RELEASE);
        if (ic) thread_call_cancel(ic);
        __atomic_store_n(&gXfIdleArmedAt, 0ull, __ATOMIC_RELEASE);
        IOLockUnlock(il);
    } else {
        ic = __atomic_exchange_n(&gXfIdleCall, (struct thread_call *)nullptr, __ATOMIC_ACQ_REL);
        if (ic) thread_call_cancel(ic);
        __atomic_store_n(&gXfIdleArmedAt, 0ull, __ATOMIC_RELEASE);
    }
    if (ic) {
        int spins = 0;
        while (__atomic_load_n(&gXfIdleInRun, __ATOMIC_ACQUIRE) != 0 && spins++ < 200) IOSleep(5);
        if (__atomic_load_n(&gXfIdleInRun, __ATOMIC_ACQUIRE) == 0) {
            int fspins = 0;
            while (!thread_call_free(ic) && fspins++ < 200) {
                thread_call_cancel(ic);
                IOSleep(5);
            }
        }
    }
    xfAsyncDrain(true);
    if (IOLock *al = gXfAsLock) {
        struct thread_call *call = nullptr;
        IOSurface *dropS = nullptr, *dropNextS = nullptr;
        void *dropPipe = nullptr, *dropNextPipe = nullptr;
        IOService *dropFb = nullptr, *dropNextFb = nullptr;
        uint8_t dropCurEarlyDone = 0;
        IOLockLock(al);
        call = gXfAs.call;
        gXfAs.call = nullptr;
        if (call && thread_call_cancel(call) && __atomic_load_n(&gXfAs.inRun, __ATOMIC_ACQUIRE) == 0) {
            dropS = gXfAs.s; gXfAs.s = nullptr;
            dropPipe = gXfAs.pipe; __atomic_store_n(&gXfAs.pipe, (void *)nullptr, __ATOMIC_RELEASE);
            dropFb = gXfAs.fb; gXfAs.fb = nullptr;
            dropCurEarlyDone = gXfAs.curEarlyDone; gXfAs.curEarlyDone = 0;
            gXfAs.txnId = 0; gXfAs.dstSid = 0; gXfAs.origSid = 0; gXfAs.waitSid = 0;
            dropNextS = gXfAs.nextS; gXfAs.nextS = nullptr;
            dropNextPipe = gXfAs.nextPipe; gXfAs.nextPipe = nullptr;
            dropNextFb = gXfAs.nextFb; gXfAs.nextFb = nullptr;
            gXfAs.nextWaitSid = 0; gXfAs.nextDstSid = 0; gXfAs.nextOrigSid = 0; gXfAs.nextTxnId = 0;
            gXfAs.curSlot = -1; gXfAs.nextSlot = -1;
            __atomic_store_n(&gXfAs.hasNext, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfAs.busy, 0, __ATOMIC_RELEASE);
            xfScanoutHoldClear();
            IOLockWakeup(al, (event_t)&gXfAs.nextS, true);
            IOLockWakeup(al, (event_t)&gXfAs.busy, true);
        }
        IOLockUnlock(al);
        if (dropS) ((OSObject *)dropS)->release();
        if (dropNextS) ((OSObject *)dropNextS)->release();
        if (dropPipe) {
            if (!dropCurEarlyDone)
                _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(dropPipe, nullptr);
            ((OSObject *)dropPipe)->release();
        }
        if (dropNextPipe) {
            if (!dropPipe || dropCurEarlyDone || dropNextPipe != dropPipe)
                _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(dropNextPipe, nullptr);
            ((OSObject *)dropNextPipe)->release();
        }
        if (dropFb) dropFb->release();
        if (dropNextFb) dropNextFb->release();
        if (call) {
            int spins = 0;
            while (__atomic_load_n(&gXfAs.inRun, __ATOMIC_ACQUIRE) != 0 && spins++ < 200) IOSleep(5);
            if (__atomic_load_n(&gXfAs.inRun, __ATOMIC_ACQUIRE) == 0) {
                int fspins = 0;
                while (!thread_call_free(call) && fspins++ < 200) {
                    thread_call_cancel(call);
                    IOSleep(5);
                }
            }
        }
    }
#ifdef NMX_XEGFX
    nvXeGtShutdown();
#endif
    IOLock *l = gXfLock;
    if (!l) return;
    IOService *oldFb = nullptr;
    IOLockLock(l);
    bool stillBusyAtShutdown = false;
    if (IOLock *al = gXfAsLock) {
        IOLockLock(al);
        stillBusyAtShutdown = (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0);
        if (stillBusyAtShutdown) {
            __atomic_store_n(&gXfPendingRebindInvalidate, 1u, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfPendingShutdownCleanup, 1u, __ATOMIC_RELEASE);
        }
        IOLockUnlock(al);
    } else {
        stillBusyAtShutdown = (__atomic_load_n(&gXfAs.busy, __ATOMIC_ACQUIRE) != 0);
        if (stillBusyAtShutdown) {
            __atomic_store_n(&gXfPendingRebindInvalidate, 1u, __ATOMIC_RELEASE);
            __atomic_store_n(&gXfPendingShutdownCleanup, 1u, __ATOMIC_RELEASE);
        }
    }
    if (!stillBusyAtShutdown) {
        XfPipeHwState hwShut = xfProbePipeHwState(gXf.bar, gXf.pipe);
        if (hwShut.pipeOn && !hwShut.mmioUnknown && gXf.boot) {
            (void)xfHomeWithCopy(accel, false);
            hwShut = xfProbePipeHwState(gXf.bar, gXf.pipe);
        }
        xfInvalidateAllLocked(false, !hwShut.mmioUnknown, hwShut, true);
        xf_forget(&gXf);
    }
    oldFb = xfSwapFbLocked(nullptr);
    IOLockUnlock(l);
    if (oldFb) oldFb->release();
}
#define XEFLIP_TRY(a, fb, head, s, pipe, txn, origSid) nvXeFlip((a), (fb), (head), (s), (pipe), (txn), (origSid))
#define XEFLIP_BUSY(pipe, txnId) xfAsyncBusy((pipe), (txnId))
// </xeflip>

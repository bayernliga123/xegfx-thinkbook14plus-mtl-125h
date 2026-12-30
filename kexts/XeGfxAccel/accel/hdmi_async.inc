// One external HDMI head (head 3 / XeGfxHDMIFramebuffer).
// Holds pipe, framebuffer, accelerator, and newest queued IOSurface across async copy + atomic flip.
// Signals IOAccelDisplayPipe::signalTransactionInterrupt after clearing hdmiPipe so WindowServer
// never stalls waiting for a transaction timeout.
#ifndef HDMI_SIGNAL_INTERRUPT
#define HDMI_SIGNAL_INTERRUPT(pipe) _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv((pipe), nullptr)
#endif
#ifndef HDMI_FRAME_COMES
#define HDMI_FRAME_COMES() nvXeCpuFloorOnHdmi()   // the copy and the next frame need the CPU clock the panel gets
#endif
#ifndef HDMI_MODE_CHANGING
#define HDMI_MODE_CHANGING() (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 || \
                              __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u)
#endif

static IOLock *hdmiLock;
static struct thread_call *hdmiCall;
static NVDisplayPipe *hdmiPipe;
static IOSurface *hdmiNext;
// What held when a frame came in: what it was made for. Taken only with boot argument xeintelfb_hdr=1, see nvaccel_hdr(). Without
// it `taken` stays false and a frame is treated as it was before HDR. hdmiPending belongs to hdmiNext, under hdmiLock; only the
// worker uses hdmiActive, also while a drain times out.
struct HdmiFrameStamp {
    bool taken, changing, hdr10;   // changing: in the middle of a mode change, hdr10: the display showed HDR10
    uint32_t mode, format;
};
static HdmiFrameStamp hdmiPending, hdmiActive;
static uint64_t hdmiNextAbs, hdmiCurAbs;   // when the queued and the running frame were submitted
static IOService *hdmiFb;
static NVAccel *hdmiAccel;
static int hdmiDrainCount;
static volatile SInt32 hdmiStopped;
static volatile SInt32 hdmiInRun;
static SInt64 hdmiReplaced;
static SInt64 hdmiIrqs;
static SInt64 hdmiFlips;

static bool hdmiCopyCurrent(uint32_t epoch)
{
    return !HDMI_MODE_CHANGING() && !__atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) &&
           __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) == epoch;
}

// Asked by nvSurfWaitReady without hdmiLock: a newer frame waits, or the head is being drained or shut down.
static bool hdmiGiveWay(void)
{
    return __atomic_load_n(&hdmiNext, __ATOMIC_ACQUIRE) != nullptr || __atomic_load_n(&hdmiDrainCount, __ATOMIC_ACQUIRE) > 0 ||
           __atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0;
}

static void hdmiRun(void *, void *)
{
    __atomic_add_fetch(&hdmiInRun, 1, __ATOMIC_ACQ_REL);
    for (;;) {
        IOLockLock(hdmiLock);
        NVDisplayPipe *pipe = hdmiPipe;
        IOService *fb = hdmiFb;
        NVAccel *a = hdmiAccel;
        const bool draining = (hdmiDrainCount > 0 ||
                               __atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0 ||
                               HDMI_MODE_CHANGING());
        IOSurface *s = draining ? nullptr : hdmiNext;
        hdmiCurAbs = hdmiNextAbs;
        IOSurface *dropped = draining ? hdmiNext : nullptr;
        __atomic_store_n(&hdmiNext, (IOSurface *)nullptr, __ATOMIC_RELEASE);
        if (!s) {
            __atomic_store_n(&hdmiPipe, (NVDisplayPipe *)nullptr, __ATOMIC_RELEASE);
            hdmiFb = nullptr;
            hdmiAccel = nullptr;
            IOLockWakeup(hdmiLock, (event_t)&hdmiPipe, false);
            IOLockUnlock(hdmiLock);
            if (dropped) {
                OSAddAtomic64(1, &gHdmiDropped);
                ((OSObject *)dropped)->release();
            }
            if (pipe) {
                // P1 fix: hdmiPipe is already nullptr so isTransactionComplete() returns true
                // immediately; pipe stays retained until signalTransactionInterrupt returns.
                OSAddAtomic64(1, &hdmiIrqs);
                HDMI_SIGNAL_INTERRUPT(pipe);
                pipe->release();
            }
            if (fb) fb->release();
            if (a) a->release();
            __atomic_sub_fetch(&hdmiInRun, 1, __ATOMIC_ACQ_REL);
            return;
        }
        hdmiActive = hdmiPending;
        IOLockUnlock(hdmiLock);
        if (!hdmiActive.taken || hdmiCopyCurrent(hdmiActive.mode))
            hdmiPresent(pipe, s, a, fb);
        else
            OSAddAtomic64(1, &gHdmiDropped);
        ((OSObject *)s)->release();
    }
}

static bool hdmiSubmit(NVDisplayPipe *pipe, IOSurface *s, NVAccel *a, IOService *fb, const HdmiFrameStamp &stamp = HdmiFrameStamp())
{
    if (__atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0 || HDMI_MODE_CHANGING()) {
        OSAddAtomic64(1, &gHdmiDropped);
        return true;
    }
    if (!hdmiLock) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&hdmiLock)) IOLockFree(l);
        if (!hdmiLock) return false;
    }
    HDMI_FRAME_COMES();
    IOLockLock(hdmiLock);
    // A delayed old submission must never replace the first new-mode frame.
    if (hdmiDrainCount > 0 || __atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0 || HDMI_MODE_CHANGING() ||
        (stamp.taken && !hdmiCopyCurrent(stamp.mode))) {
        IOLockUnlock(hdmiLock);
        OSAddAtomic64(1, &gHdmiDropped);
        return true;
    }
    if (!hdmiCall) {
        // Not PRIORITY_HIGH: that group runs one call at a time, and a 4K copy (4 ms) held up the panel's flips in it.
        hdmiCall = thread_call_allocate_with_options(hdmiRun, nullptr, THREAD_CALL_PRIORITY_KERNEL, THREAD_CALL_OPTIONS_ONCE);
    }
    if (!hdmiCall) {
        IOLockUnlock(hdmiLock);
        return false;
    }
    if (hdmiPipe && (hdmiPipe != pipe || hdmiFb != fb || hdmiAccel != a)) {
        IOLockUnlock(hdmiLock);
        OSAddAtomic64(1, &gHdmiDropped);
        return true;
    }
    ((OSObject *)s)->retain();
    IOSurface *old = hdmiNext;
    hdmiPending = stamp;
    if (!old) hdmiNextAbs = mach_absolute_time();
    __atomic_store_n(&hdmiNext, s, __ATOMIC_RELEASE);
    const bool start = (hdmiPipe == nullptr);
    if (start) {
        pipe->retain();
        fb->retain(); hdmiFb = fb;
        a->retain(); hdmiAccel = a;
        __atomic_store_n(&hdmiPipe, pipe, __ATOMIC_RELEASE);
        // Serialize initial thread_call_enter under hdmiLock so hdmiShutdown cannot detach/free
        // hdmiCall between publishing hdmiPipe and scheduling the worker.
        thread_call_enter(hdmiCall);
    }
    IOLockUnlock(hdmiLock);
    if (old) {
        OSAddAtomic64(1, &hdmiReplaced);
        ((OSObject *)old)->release();
    }
    return true;
}

static bool hdmiSyncEnter(NVDisplayPipe *pipe)
{
    if (__atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0 || HDMI_MODE_CHANGING()) return false;
    if (!hdmiLock) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&hdmiLock)) IOLockFree(l);
        if (!hdmiLock) return false;
    }
    IOLockLock(hdmiLock);
    if (hdmiDrainCount > 0 || __atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0 ||
        HDMI_MODE_CHANGING() || hdmiPipe != nullptr) {
        IOLockUnlock(hdmiLock);
        return false;
    }
    __atomic_store_n(&hdmiPipe, pipe, __ATOMIC_RELEASE);
    __atomic_add_fetch(&hdmiInRun, 1, __ATOMIC_ACQ_REL);
    IOLockUnlock(hdmiLock);
    return true;
}

static void hdmiSyncLeave(void)
{
    if (!hdmiLock) return;
    IOLockLock(hdmiLock);
    __atomic_store_n(&hdmiPipe, (NVDisplayPipe *)nullptr, __ATOMIC_RELEASE);
    IOLockWakeup(hdmiLock, (event_t)&hdmiPipe, false);
    IOLockUnlock(hdmiLock);
    __atomic_sub_fetch(&hdmiInRun, 1, __ATOMIC_ACQ_REL);
}

static bool hdmiDrain(bool permanent)
{
    if (permanent) __atomic_store_n(&hdmiStopped, 1, __ATOMIC_RELEASE);
    IOLock *l = __atomic_load_n(&hdmiLock, __ATOMIC_ACQUIRE);
    if (!l) return true;
    IOSurface *drop = nullptr;
    IOLockLock(l);
    __atomic_add_fetch(&hdmiDrainCount, 1, __ATOMIC_ACQ_REL);
    if (permanent) __atomic_store_n(&hdmiStopped, 1, __ATOMIC_RELEASE);
    if (hdmiNext) {
        drop = hdmiNext;
        __atomic_store_n(&hdmiNext, (IOSurface *)nullptr, __ATOMIC_RELEASE);
    }
    uint64_t dl = 0;
    clock_interval_to_deadline(250, kMillisecondScale, &dl);
    while (__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) != nullptr && mach_absolute_time() < dl) {
        uint64_t step = 0;
        clock_interval_to_deadline(2, kMillisecondScale, &step);
        if (step > dl) step = dl;
        IOLockSleepDeadline(l, (event_t)&hdmiPipe, step, THREAD_UNINT);
    }
    const bool quiesced = (__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);
    if (!permanent && hdmiDrainCount > 0) __atomic_sub_fetch(&hdmiDrainCount, 1, __ATOMIC_ACQ_REL);
    IOLockUnlock(l);
    if (drop) {
        OSAddAtomic64(1, &gHdmiDropped);
        ((OSObject *)drop)->release();
    }
    return quiesced;
}

static void hdmiShutdown(void)
{
    hdmiDrain(true);
    if (!hdmiLock) return;
    IOLockLock(hdmiLock);
    struct thread_call *call = hdmiCall;
    hdmiCall = nullptr;
    NVDisplayPipe *p = nullptr;
    IOService *f = nullptr;
    NVAccel *a = nullptr;
    IOSurface *s = nullptr;
    if (call && thread_call_cancel(call)) {
        // Pending call cancelled before it started: safely reclaim published state under lock.
        if (hdmiPipe && __atomic_load_n(&hdmiInRun, __ATOMIC_ACQUIRE) == 0) {
            p = hdmiPipe; f = hdmiFb; a = hdmiAccel; s = hdmiNext;
            __atomic_store_n(&hdmiPipe, (NVDisplayPipe *)nullptr, __ATOMIC_RELEASE);
            hdmiFb = nullptr; hdmiAccel = nullptr; __atomic_store_n(&hdmiNext, (IOSurface *)nullptr, __ATOMIC_RELEASE);
        }
    }
    IOLockUnlock(hdmiLock);
    if (s) ((OSObject *)s)->release();
    if (p) { OSAddAtomic64(1, &hdmiIrqs); HDMI_SIGNAL_INTERRUPT(p); p->release(); }
    if (f) f->release();
    if (a) a->release();
    if (call) {
        int spins = 0;
        while (__atomic_load_n(&hdmiInRun, __ATOMIC_ACQUIRE) != 0 && spins++ < 200) {
            IOSleep(5);
        }
        // Only free call once hdmiInRun == 0; if still active, leave allocated rather than UAF.
        if (__atomic_load_n(&hdmiInRun, __ATOMIC_ACQUIRE) == 0) {
            int fspins = 0;
            while (!thread_call_free(call) && fspins++ < 200) {
                thread_call_cancel(call);
                IOSleep(5);
            }
        }
    }
}

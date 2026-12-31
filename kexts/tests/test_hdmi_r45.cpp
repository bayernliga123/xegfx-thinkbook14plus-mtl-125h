#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

// ---- 1. Test xeflip_core.h, xeflip_pipe.h & xeflip_foreign_sync.h ----
#include "../XeGfxAccel/accel/xeflip_core.h"
#include "../XeGfxAccel/accel/xeflip_pipe.h"
#include "../XeGfxAccel/accel/xeflip_foreign_sync.h"
#include "../XeGfxAccel/nvrm_vram_abi.h"
#include "../XeGfxAGDC/nvrm-agdc-k5.h"
#include "../XeGfxAGDC/agdc_policy.h"

// ---- 2. Minimal kernel shims to include real hdmi_async.inc ----
using SInt32 = int32_t;
using SInt64 = int64_t;
using event_t = void *;

struct MockLock {
    std::mutex m;
    std::condition_variable cv;
};
using IOLock = MockLock;

struct OSObject {
    std::atomic<int> ref{1};
    void retain() {
        int prev = ref.fetch_add(1, std::memory_order_acq_rel);
        assert(prev >= 1);
    }
    void release() {
        int prev = ref.fetch_sub(1, std::memory_order_acq_rel);
        assert(prev >= 2); // test owns base ref 1; async worker must never over-release
    }
};

using IOSurface = OSObject;
using NVDisplayPipe = OSObject;
using IOService = OSObject;
using NVAccel = OSObject;

static bool gFailLock = false;
static bool gFailCall = false;
static SInt64 gHdmiDropped = 0;
static volatile SInt32 gDisplayModeChanging = 0;
static volatile uint32_t gDisplayModeEpoch, gXfSleeping;

static IOLock *IOLockAlloc() { return gFailLock ? nullptr : new IOLock(); }
static void IOLockFree(IOLock *l) { delete l; }
static void IOLockLock(IOLock *l) { l->m.lock(); }
static void IOLockUnlock(IOLock *l) { l->m.unlock(); }
static void IOLockWakeup(IOLock *l, event_t, bool) { l->cv.notify_all(); }

static uint64_t mach_absolute_time() {
    using namespace std::chrono;
    return (uint64_t)duration_cast<nanoseconds>(steady_clock::now().time_since_epoch()).count();
}
static const uint32_t kMicrosecondScale = 1000u;
static const uint32_t kMillisecondScale = 1000000u;
static void clock_interval_to_deadline(uint32_t interval, uint32_t scale, uint64_t *res) {
    *res = mach_absolute_time() + (uint64_t)interval * (uint64_t)scale;
}
static void IOLockSleepDeadline(IOLock *l, event_t, uint64_t dl, int) {
    std::unique_lock<std::mutex> ul(l->m, std::adopt_lock);
    uint64_t now = mach_absolute_time();
    if (dl > now) {
        l->cv.wait_for(ul, std::chrono::nanoseconds(dl - now));
    }
    ul.release();
}
static const int THREAD_UNINT = 0;
static void IOSleep(unsigned ms) { std::this_thread::sleep_for(std::chrono::milliseconds(ms)); }
static bool OSCompareAndSwapPtr(void *oldv, void *newv, void *volatile *addr) {
    return __sync_bool_compare_and_swap(addr, oldv, newv);
}
static void OSAddAtomic64(int64_t delta, SInt64 *addr) { __sync_fetch_and_add(addr, delta); }

struct thread_call {
    void (*fn)(void *, void *);
    std::mutex m;
    std::condition_variable cv;
    bool pending = false;
    bool running = false;
    bool quit = false;
    std::thread thr;
};
static const int THREAD_CALL_PRIORITY_KERNEL = 1;
static const int THREAD_CALL_OPTIONS_ONCE = 1;

static thread_call *thread_call_allocate_with_options(void (*fn)(void *, void *), void *, int, int) {
    if (gFailCall) return nullptr;
    auto *tc = new thread_call();
    tc->fn = fn;
    tc->thr = std::thread([tc] {
        for (;;) {
            {
                std::unique_lock<std::mutex> lk(tc->m);
                tc->cv.wait(lk, [&] { return tc->pending || tc->quit; });
                if (!tc->pending && tc->quit) return;
                tc->pending = false;
                tc->running = true;
            }
            tc->fn(nullptr, nullptr);
            {
                std::lock_guard<std::mutex> lk(tc->m);
                tc->running = false;
                tc->cv.notify_all();
            }
        }
    });
    return tc;
}
static void thread_call_enter(thread_call *tc) {
    std::lock_guard<std::mutex> lk(tc->m);
    tc->pending = true;
    tc->cv.notify_one();
}
static bool thread_call_cancel(thread_call *tc) {
    std::lock_guard<std::mutex> lk(tc->m);
    bool was = tc->pending;
    tc->pending = false;
    return was;
}
static bool thread_call_free(thread_call *tc) {
    {
        std::lock_guard<std::mutex> lk(tc->m);
        if (tc->pending || tc->running) return false;
        tc->quit = true;
        tc->cv.notify_all();
    }
    if (tc->thr.joinable()) tc->thr.join();
    delete tc;
    return true;
}

static void (*gTestPresentHook)(NVDisplayPipe *, IOSurface *, NVAccel *, IOService *) = nullptr;
static void (*gTestSignalHook)(NVDisplayPipe *) = nullptr;

static void hdmiPresent(NVDisplayPipe *p, IOSurface *s, NVAccel *a, IOService *fb) {
    if (gTestPresentHook) gTestPresentHook(p, s, a, fb);
}
static void testSignalInterrupt(NVDisplayPipe *p) {
    if (gTestSignalHook) gTestSignalHook(p);
}

#define HDMI_SIGNAL_INTERRUPT(pipe) testSignalInterrupt(pipe)
static int gFramesComing;
#define HDMI_FRAME_COMES() (void)gFramesComing++
#include "../XeGfxAccel/accel/hdmi_async.inc"

static void resetHdmiState() {
    hdmiShutdown();
    if (hdmiLock) { delete hdmiLock; hdmiLock = nullptr; }
    hdmiPipe = nullptr;
    hdmiNext = nullptr;
    hdmiFb = nullptr;
    hdmiAccel = nullptr;
    hdmiDrainCount = 0;
    hdmiStopped = 0;
    hdmiInRun = 0;
    hdmiReplaced = 0;
    hdmiIrqs = 0;
    hdmiFlips = 0;
    gHdmiDropped = 0;
    gDisplayModeChanging = 0;
    gTestPresentHook = nullptr;
    gTestSignalHook = nullptr;
}

// ---- Test 1: 64 MiB HDMI GGTT isolation & Pipe A lock ----
static void testGgttAndPipeALock() {
    alignas(8) static xf_u8 bar[0x1000000];
    static xf_u64 shadow[XF_SLOTS][XF_SLOT_PAGES];
    memset(bar, 0, sizeof(bar));
    memset(shadow, 0, sizeof(shadow));

    // Verify compile-time & runtime GGTT non-overlap with [0x30000000, 0x34000000)
    static_assert(XF_HDMI_GGTT_BASE == 0x30000000u, "HDMI GGTT base");
    static_assert(XF_HDMI_GGTT_SIZE == 0x04000000u, "64 MiB for 2x 32 MiB 4K30 slots");
    static_assert(XF_PLACE_LO >= XF_HDMI_GGTT_BASE + XF_HDMI_GGTT_SIZE, "eDP slots must never overlap HDMI 64 MiB");
    static_assert(3840ull * 2160ull * 4ull <= (32ull * 1024ull * 1024ull), "4K30 frame fits in one 32 MiB slot");

    xf panel = {};
    panel.bar = bar;
    panel.pte = shadow;
    int cand = 0, freeSlots = 0;
    assert(xf_place(&panel, nullptr, &cand, &freeSlots) == XF_SLOTS);
    for (int i = 0; i < XF_SLOTS; i++) {
        assert(panel.base[i] >= 0x34000000u);
    }

    // Verify xf_pipe_find locks strictly to Pipe A (never claims Pipe B even if Pipe B matches 1080p or 4K30)
    xf_wr(bar, XF_TRANSCONF(0), 0xc0000000u);
    xf_wr(bar, XF_PLANE_CTL(0), 0x84000008u);
    xf_wr(bar, XF_PLANE_SIZE(0), (1599u << 16) | 2559u);
    xf_wr(bar, XF_PLANE_STRIDE(0), 160u); // 10240 B

    xf_wr(bar, XF_TRANSCONF(1), 0xc0000000u);
    xf_wr(bar, XF_PLANE_CTL(1), 0x84000008u);
    xf_wr(bar, XF_PLANE_SIZE(1), (1079u << 16) | 1919u);
    xf_wr(bar, XF_PLANE_STRIDE(1), 120u); // 7680 B

    assert(xf_pipe_find(bar, 2560, 1600, 10240) == 0);
    assert(xf_pipe_find(bar, 1920, 1080, 7680) == XF_NO_PIPE); // Must NOT match Pipe B!

    // Pipe B switched to 4K30 (3840x2160, stride 15360 = 240 * 64)
    xf_wr(bar, XF_PLANE_SIZE(1), (2159u << 16) | 3839u);
    xf_wr(bar, XF_PLANE_STRIDE(1), 240u);
    assert(xf_pipe_find(bar, 3840, 2160, 15360) == XF_NO_PIPE);
    assert(xf_pipe_find(bar, 2560, 1600, 10240) == 0);
    printf("PASS: testGgttAndPipeALock\n");
}

// ---- Test 2: P1 Async signalTransactionInterrupt ordering, re-entrancy & stress ----
static void testAsyncInterruptAndStress() {
    resetHdmiState();
    OSObject pipe1, pipe2, acc, fb, s1, s2, s3;
    std::atomic<int> presented{0};
    std::atomic<int> signaled{0};
    std::atomic<bool> reenterOnce{true};

    assert(hdmiCopyCurrent(0));
    gXfSleeping = 1;
    assert(!hdmiCopyCurrent(0) && hdmiSubmit(&pipe1, &s1, &acc, &fb));
    assert(gHdmiDropped == 1 && !hdmiPipe && !hdmiNext);
    gXfSleeping = 0;
    gDisplayModeChanging = 1;
    assert(!hdmiCopyCurrent(0));
    gDisplayModeChanging = 0;
    assert(!hdmiCopyCurrent(1));
    resetHdmiState();

    // Fail-allocation guards
    gFailLock = true;
    assert(!hdmiSubmit(&pipe1, &s1, &acc, &fb));
    gFailLock = false;
    gFailCall = true;
    assert(!hdmiSubmit(&pipe1, &s1, &acc, &fb));
    gFailCall = false;

    gTestPresentHook = [](NVDisplayPipe *p, IOSurface *s, NVAccel *a, IOService *f) {
        assert(p != nullptr && s != nullptr && a != nullptr && f != nullptr);
        assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == p); // busy while presenting
        assert(p->ref.load() >= 2 && s->ref.load() >= 2);
    };

    // Verify: inside signalTransactionInterrupt, hdmiPipe MUST already be nullptr (so isTransactionComplete()==true)
    // AND pipe MUST still be retained (ref >= 2), AND re-entrant submit from inside IRQ works without deadlock!
    static std::atomic<int> *gSigPtr = &signaled;
    static std::atomic<bool> *gReenterPtr = &reenterOnce;
    static OSObject *gPipePtr = &pipe1;
    static OSObject *gAccPtr = &acc;
    static OSObject *gFbPtr = &fb;
    static OSObject *gS3Ptr = &s3;

    gTestSignalHook = [](NVDisplayPipe *p) {
        assert(p == gPipePtr);
        assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr); // CRITICAL: isTransactionComplete()==true!
        assert(p->ref.load() >= 2); // CRITICAL: pipe still retained during signal!
        gSigPtr->fetch_add(1, std::memory_order_acq_rel);
        if (gReenterPtr->exchange(false)) {
            assert(hdmiSubmit(gPipePtr, gS3Ptr, gAccPtr, gFbPtr));
        }
    };

    // Submit s1, verify re-entrant s3 also runs and signals
    assert(hdmiSubmit(&pipe1, &s1, &acc, &fb));
    for (int i = 0; i < 200 && signaled.load() < 2; i++) IOSleep(1);
    assert(signaled.load() == 2);
    assert(hdmiIrqs == 2);
    assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);

    // Different pipe while busy is dropped cleanly
    std::mutex blockM;
    std::condition_variable blockCv;
    bool allowContinue = false;
    bool insidePresent = false;
    static std::mutex *gBM = &blockM;
    static std::condition_variable *gBCV = &blockCv;
    static bool *gAllow = &allowContinue;
    static bool *gInside = &insidePresent;
    static std::atomic<int> *gPresPtr = &presented;

    gTestPresentHook = [](NVDisplayPipe *, IOSurface *, NVAccel *, IOService *) {
        gPresPtr->fetch_add(1);
        std::unique_lock<std::mutex> lk(*gBM);
        *gInside = true;
        gBCV->notify_all();
        gBCV->wait(lk, [&] { return *gAllow; });
    };
    gTestSignalHook = [](NVDisplayPipe *p) {
        assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);
        assert(p->ref.load() >= 2);
        gSigPtr->fetch_add(1);
    };

    assert(hdmiSubmit(&pipe1, &s1, &acc, &fb));
    {
        std::unique_lock<std::mutex> lk(blockM);
        blockCv.wait(lk, [&] { return insidePresent; });
    }
    assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == &pipe1);
    assert(hdmiSubmit(&pipe2, &s2, &acc, &fb)); // different pipe -> dropped
    assert(gHdmiDropped == 1);
    assert(hdmiSubmit(&pipe1, &s2, &acc, &fb)); // queued as hdmiNext
    assert(hdmiSubmit(&pipe1, &s3, &acc, &fb)); // supersedes s2
    assert(hdmiReplaced == 1);
    {
        std::lock_guard<std::mutex> lk(blockM);
        allowContinue = true;
        blockCv.notify_all();
    }
    for (int i = 0; i < 200 && (__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) != nullptr || signaled.load() < 3); i++) IOSleep(1);
    assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);
    assert(presented.load() == 2); // s1 + s3
    assert(signaled.load() == 3);

    // Unplug / mode-change drain test: while presenting, mode change triggers drain & rejects new submits
    presented = 0;
    signaled = 0;
    allowContinue = false;
    insidePresent = false;
    assert(hdmiSubmit(&pipe1, &s1, &acc, &fb));
    {
        std::unique_lock<std::mutex> lk(blockM);
        blockCv.wait(lk, [&] { return insidePresent; });
    }
    assert(hdmiSubmit(&pipe1, &s2, &acc, &fb)); // queued
    __atomic_store_n(&gDisplayModeChanging, 1, __ATOMIC_RELEASE);
    std::thread drainer([] { hdmiDrain(false); });
    IOSleep(5);
    // Submitting during mode-change/drain must drop cleanly without hanging
    assert(hdmiSubmit(&pipe1, &s3, &acc, &fb));
    {
        std::lock_guard<std::mutex> lk(blockM);
        allowContinue = true;
        blockCv.notify_all();
    }
    drainer.join();
    assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);
    assert(presented.load() == 1); // s2 dropped by drain, only s1 ran
    assert(signaled.load() == 1);  // IRQ STILL delivered on drain exit!
    __atomic_store_n(&gDisplayModeChanging, 0, __ATOMIC_RELEASE);

    // High-contention stress test (20,000 submits racing with worker)
    presented = 0;
    signaled = 0;
    gTestPresentHook = [](NVDisplayPipe *, IOSurface *, NVAccel *, IOService *) {
        gPresPtr->fetch_add(1, std::memory_order_relaxed);
    };
    gTestSignalHook = [](NVDisplayPipe *p) {
        assert(p->ref.load() >= 2);
        gSigPtr->fetch_add(1, std::memory_order_relaxed);
    };
    SInt64 repBefore = hdmiReplaced;
    for (int i = 0; i < 20000; i++) {
        assert(hdmiSubmit(&pipe1, (i & 1) ? &s1 : &s2, &acc, &fb));
    }
    for (int i = 0; i < 2000 && (__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) != nullptr || __atomic_load_n(&hdmiInRun, __ATOMIC_ACQUIRE) != 0); i++) IOSleep(1);
    assert(presented.load() + (hdmiReplaced - repBefore) == 20000);
    assert(signaled.load() >= 1);
    assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);

    hdmiShutdown();
    for (auto *o : {&pipe1, &pipe2, &acc, &fb, &s1, &s2, &s3}) {
        assert(o->ref.load() == 1);
    }
    resetHdmiState();
    printf("PASS: testAsyncInterruptAndStress\n");
}

// ---- Test 3: P2 + P4 Double-buffer slot alternation + dynamic mode switch 720p->1080p->1440p->4K30->4K60 + unplug ----
struct ModeSpec {
    const char *name;
    uint32_t w, h, pclkHz, hss, hse, htot, vss, vse, vtot, refreshMHz;
};
static const ModeSpec kModes[] = {
    {"720p60",      1280,  720,  74250000u, 1390, 1430, 1650,  725,  730,  750, 60000},
    {"1080p60",     1920, 1080, 148500000u, 2008, 2052, 2200, 1084, 1089, 1125, 60000},
    {"1080p120",    1920, 1080, 297000000u, 2008, 2052, 2200, 1084, 1089, 1125, 120000},
    {"1440p60_RB",  2560, 1440, 241500000u, 2608, 2640, 2720, 1443, 1448, 1481, 60000},
    {"2560x1600RB", 2560, 1600, 268500000u, 2608, 2640, 2720, 1603, 1609, 1646, 60000},
    {"4K30",        3840, 2160, 297000000u, 4016, 4104, 4400, 2168, 2178, 2250, 30000},
    {"4K60",        3840, 2160, 594000000u, 4016, 4104, 4400, 2168, 2178, 2250, 60000},
};

struct MockHdmiFB {
    bool online = false;
    uint32_t w = 1920, h = 1080, pitch = 7680;
    uint64_t generation = 1;
    uint32_t frontSlot = 0;
    uint32_t surfLive = 0x30000000u;
    int inFlight = 0;
    std::vector<uint8_t> slotBuf[2];

    void setMode(const ModeSpec &m) {
        assert(inFlight == 0);
        generation++;
        w = m.w; h = m.h;
        pitch = ((w * 4u) + 63u) & ~63u;
        size_t sz = (size_t)h * pitch;
        assert(sz <= 32u * 1024u * 1024u);
        slotBuf[0].assign(sz, 0);
        slotBuf[1].assign(sz, 0);
        frontSlot = 0;
        surfLive = 0x30000000u;
        online = true;
    }
    void disconnect() {
        assert(inFlight == 0);
        generation++;
        online = false;
    }
    int scanoutInfo(NVRMVramRequest *r) {
        assert(r->version == NVRM_VRAM_ABI_VERSION);
        if (r->flags == 0) {
            r->phys = 0x100000000ull;
            r->kva = slotBuf[0].empty() ? nullptr : slotBuf[0].data();
            r->width = w; r->height = h; r->pitch = pitch;
            r->size = r->actualSize = (uint64_t)h * pitch;
            return 0;
        }
        assert(r->flags == NVRM_SCANOUT_FLAG_BACKBUFFER);
        if (!online) return -1; // kIOReturnNotReady
        uint32_t back = frontSlot ^ 1u;
        uint32_t backGgtt = back ? 0x32000000u : 0x30000000u;
        assert(surfLive != backGgtt); // NEVER overwrite live front buffer!
        inFlight++;
        r->kva = slotBuf[back].data();
        r->phys = backGgtt;
        r->width = w; r->height = h; r->pitch = pitch;
        r->size = r->actualSize = slotBuf[back].size();
        r->handle = (void *)(uintptr_t)back;
        r->allocationCookie = (generation << 1) | back;
        return 0;
    }
    int hdmiFlip(NVRMVramRequest *r) {
        assert(inFlight > 0);
        inFlight--;
        if (r->flags == NVRM_HDMI_FLIP_ABORT) return 0;
        assert(r->flags == NVRM_HDMI_FLIP_COMMIT);
        if (!online || (r->allocationCookie >> 1) != generation) return -1;
        uint32_t slot = (uint32_t)(r->allocationCookie & 1u);
        assert(slot != frontSlot);
        frontSlot = slot;
        surfLive = slot ? 0x32000000u : 0x30000000u;
        return 0;
    }
};

static void testDoubleBufferAndModes() {
    MockHdmiFB fb;
    // Offline acquire must fail cleanly with zero leaked inFlight
    NVRMVramRequest req = {};
    req.version = NVRM_VRAM_ABI_VERSION;
    req.flags = NVRM_SCANOUT_FLAG_BACKBUFFER;
    assert(fb.scanoutInfo(&req) != 0);
    assert(fb.inFlight == 0);

    for (const auto &m : kModes) {
        fb.setMode(m);
        // Simulate 4 alternating frames (verifying Slot 1 -> Slot 0 -> Slot 1 -> Slot 0 and pixel integrity)
        for (int frame = 0; frame < 4; frame++) {
            uint32_t expectedSlot = (frame % 2 == 0) ? 1u : 0u;
            uint32_t expectedGgtt = expectedSlot ? 0x32000000u : 0x30000000u;
            NVRMVramRequest q = {};
            q.version = NVRM_VRAM_ABI_VERSION;
            q.flags = NVRM_SCANOUT_FLAG_BACKBUFFER;
            assert(fb.scanoutInfo(&q) == 0);
            assert(q.width == m.w && q.height == m.h && q.phys == expectedGgtt);
            assert((q.allocationCookie & 1u) == expectedSlot);
            assert(fb.inFlight == 1);

            uint8_t marker = (uint8_t)(0x10 + frame);
            memset(q.kva, marker, (size_t)q.height * q.pitch);
            q.flags = NVRM_HDMI_FLIP_COMMIT;
            assert(fb.hdmiFlip(&q) == 0);
            assert(fb.inFlight == 0);
            assert(fb.frontSlot == expectedSlot && fb.surfLive == expectedGgtt);
            assert(fb.slotBuf[expectedSlot][0] == marker);
            assert(fb.slotBuf[expectedSlot][q.actualSize - 1] == marker);
        }

        // Verify abort path decrements inFlight without flipping
        uint32_t liveBefore = fb.surfLive;
        NVRMVramRequest q = {};
        q.version = NVRM_VRAM_ABI_VERSION;
        q.flags = NVRM_SCANOUT_FLAG_BACKBUFFER;
        assert(fb.scanoutInfo(&q) == 0);
        q.flags = NVRM_HDMI_FLIP_ABORT;
        assert(fb.hdmiFlip(&q) == 0);
        assert(fb.inFlight == 0 && fb.surfLive == liveBefore);
    }

    fb.disconnect();
    assert(fb.inFlight == 0);
    printf("PASS: testDoubleBufferAndModes (7 modes 720p60..4K60 + abort + disconnect)\n");
}

// ---- Test 4: XeGfxAGDC 0.1.5 dynamic timing <=594 MHz (4K60), offline/online state, pointer scrub ----
static void testAgdcK5AndPolicy() {
    uint32_t panelT[NVK5_TIMING_WORDS] = {
        NVK5_TIMING_TAG, 409310000u, 2560, 2640, 2672, 2720, 1600, 1670, 1678, 1744, 90000, 0, 1
    };
    uint32_t hdmiT[NVK5_TIMING_WORDS] = {};

    // Case A: Offline HDMI at boot with default valid NVRMTiming (contract #11)
    uint32_t def1080[NVK5_TIMING_WORDS] = {
        NVK5_TIMING_TAG, 148500000u, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 60000, 1, 1
    };
    nvk5_head heads[2] = {
        { panelT, sizeof(panelT), 0, 0 },
        { def1080, sizeof(def1080), 1, NVK5_HDMI_MAX_PCLK_HZ },
    };
    NVAGDCLinkConfig link = {};
    int why = 0; int32_t idx = -1;
    link.id = 1;
    assert(nvk5_answer_heads(NVK5_CMD_LINKCONFIG, &link, sizeof(link), &link, sizeof(link), heads, 2, &why, &idx) == NVK5_R_LINK);
    assert(idx == 1 && link.port == 2 && link.state == 0 && link.timing.pixelClock == 0);

    // 0x711 plane-scaler caps still succeed at boot offline when default timing is present
    NVAGDCFBExtCap cap = {};
    cap.fbIndex = 1; cap.type = NVK5_CAP_PLANESCALER;
    assert(nvk5_answer_heads(NVK5_CMD_FBCAPEX, &cap, sizeof(cap), &cap, sizeof(cap), heads, 2, &why, &idx) == NVK5_R_CAPS);

    // Case B: Online across ALL 7 supported modes <= 594 MHz (including 4K@60Hz 594000000u!)
    static_assert(NVK5_HDMI_MAX_PCLK_HZ == 594000000u, "HDMI max pixel clock must allow 4K@60Hz (594 MHz)");
    for (const auto &m : kModes) {
        hdmiT[NVK5_T_TAG] = NVK5_TIMING_TAG;
        hdmiT[NVK5_T_PCLK] = m.pclkHz;
        hdmiT[NVK5_T_HVIS] = m.w; hdmiT[NVK5_T_HSS] = m.hss; hdmiT[NVK5_T_HSE] = m.hse; hdmiT[NVK5_T_HTOT] = m.htot;
        hdmiT[NVK5_T_VVIS] = m.h; hdmiT[NVK5_T_VSS] = m.vss; hdmiT[NVK5_T_VSE] = m.vse; hdmiT[NVK5_T_VTOT] = m.vtot;
        hdmiT[NVK5_T_REFRESH_MHZ] = m.refreshMHz;
        hdmiT[NVK5_T_HSYNCPOS] = 1; hdmiT[NVK5_T_VSYNCPOS] = 1;
        heads[1] = { hdmiT, sizeof(hdmiT), 0, NVK5_HDMI_MAX_PCLK_HZ };

        memset(&link, 0, sizeof(link)); link.id = 1;
        assert(nvk5_answer_heads(NVK5_CMD_LINKCONFIG, &link, sizeof(link), &link, sizeof(link), heads, 2, &why, &idx) == NVK5_R_LINK);
        assert(link.state == 1 && link.port == 2);
        assert(link.timing.pixelClock == m.pclkHz);
        assert(link.timing.hActive == m.w && link.timing.vActive == m.h);

        memset(&cap, 0, sizeof(cap)); cap.fbIndex = 1; cap.type = NVK5_CAP_PLANESCALER;
        assert(nvk5_answer_heads(NVK5_CMD_FBCAPEX, &cap, sizeof(cap), &cap, sizeof(cap), heads, 2, &why, &idx) == NVK5_R_CAPS);
        uint32_t capH = 0, capW = 0;
        memcpy(&capH, cap.entry[0] + 0x024, 4);
        memcpy(&capW, cap.entry[0] + 0x028, 4);
        assert(capW == m.w && capH == m.h);
    }

    // Explicit 4K@60Hz (594000000u) boundary PASS check for BOTH 0x921 (LinkConfig) and 0x711 (PlaneScaler)
    hdmiT[NVK5_T_PCLK] = 594000000u;
    hdmiT[NVK5_T_HVIS] = 3840u; hdmiT[NVK5_T_HSS] = 4016u; hdmiT[NVK5_T_HSE] = 4104u; hdmiT[NVK5_T_HTOT] = 4400u;
    hdmiT[NVK5_T_VVIS] = 2160u; hdmiT[NVK5_T_VSS] = 2168u; hdmiT[NVK5_T_VSE] = 2178u; hdmiT[NVK5_T_VTOT] = 2250u;
    hdmiT[NVK5_T_REFRESH_MHZ] = 60000u;
    heads[1] = { hdmiT, sizeof(hdmiT), 0, NVK5_HDMI_MAX_PCLK_HZ };
    memset(&link, 0, sizeof(link)); link.id = 1;
    assert(nvk5_answer_heads(NVK5_CMD_LINKCONFIG, &link, sizeof(link), &link, sizeof(link), heads, 2, &why, &idx) == NVK5_R_LINK);
    assert(why == 0 && idx == 1 && link.state == 1 && link.port == 2);
    assert(link.timing.pixelClock == 594000000u && link.timing.hActive == 3840u && link.timing.vActive == 2160u);
    memset(&cap, 0, sizeof(cap)); cap.fbIndex = 1; cap.type = NVK5_CAP_PLANESCALER;
    assert(nvk5_answer_heads(NVK5_CMD_FBCAPEX, &cap, sizeof(cap), &cap, sizeof(cap), heads, 2, &why, &idx) == NVK5_R_CAPS);
    {
        uint32_t capH = 0, capW = 0;
        memcpy(&capH, cap.entry[0] + 0x024, 4);
        memcpy(&capW, cap.entry[0] + 0x028, 4);
        assert(capW == 3840u && capH == 2160u);
    }

    // Case C: Reject > 594 MHz HDMI mode (594000001u) on BOTH 0x921 and 0x711 with why == 7,
    // while Panel eDP 409.31 MHz (409310000u) stays accepted!
    hdmiT[NVK5_T_PCLK] = 594000001u;
    heads[1] = { hdmiT, sizeof(hdmiT), 0, NVK5_HDMI_MAX_PCLK_HZ };
    memset(&link, 0, sizeof(link)); link.id = 1;
    assert(nvk5_answer_heads(NVK5_CMD_LINKCONFIG, &link, sizeof(link), &link, sizeof(link), heads, 2, &why, &idx) == NVK5_R_NOTFOUND);
    assert(why == 7 && idx == 1);
    memset(&cap, 0, sizeof(cap)); cap.fbIndex = 1; cap.type = NVK5_CAP_PLANESCALER;
    assert(nvk5_answer_heads(NVK5_CMD_FBCAPEX, &cap, sizeof(cap), &cap, sizeof(cap), heads, 2, &why, &idx) == NVK5_R_NOTFOUND);
    assert(why == 7 && idx == 1);

    memset(&link, 0, sizeof(link)); link.id = 0;
    assert(nvk5_answer_heads(NVK5_CMD_LINKCONFIG, &link, sizeof(link), &link, sizeof(link), heads, 2, &why, &idx) == NVK5_R_LINK);
    assert(link.state == 1 && link.port == 1 && link.timing.pixelClock == 409310000u);

    // Case D: KASLR pointer scrub policy
    void *pci = (void *)0xdeadbeefULL;
    void *fbs[4] = {(void *)0x1, (void *)0x2, nullptr, nullptr};
    nvrmAgdcScrubPointersIfUnprivileged(88u, &pci, fbs, 4);
    assert(pci != nullptr && fbs[0] != nullptr && fbs[1] != nullptr);
    nvrmAgdcScrubPointersIfUnprivileged(501u, &pci, fbs, 4);
    assert(pci == nullptr && fbs[0] == nullptr && fbs[1] == nullptr);
    printf("PASS: testAgdcK5AndPolicy\n");
}

// ---- Test 5: regression (concurrent submit+shutdown race & mode-change epoch abort) ----
static void testConcurrencyRegressions() {
    // 5a: Concurrent submit racing with hdmiShutdown (F1/F2)
    for (int round = 0; round < 32; round++) {
        resetHdmiState();
        OSObject pipe, acc, fb, surf;
        gTestPresentHook = [](NVDisplayPipe *, IOSurface *, NVAccel *, IOService *) {
            std::this_thread::yield();
        };
        gTestSignalHook = [](NVDisplayPipe *p) {
            assert(p->ref.load() >= 2);
        };
        std::atomic<bool> stopProd{false};
        std::thread prod([&] {
            while (!stopProd.load(std::memory_order_relaxed)) {
                (void)hdmiSubmit(&pipe, &surf, &acc, &fb);
            }
        });
        IOSleep(2);
        hdmiShutdown();
        stopProd.store(true, std::memory_order_relaxed);
        prod.join();
        assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);
        assert(__atomic_load_n(&hdmiInRun, __ATOMIC_ACQUIRE) == 0);
        for (auto *o : {&pipe, &acc, &fb, &surf}) assert(o->ref.load() == 1);
    }
    // 5b: Resource-only sync path tracked by hdmiDrain (F6)
    resetHdmiState();
    {
        OSObject pipe;
        assert(hdmiSyncEnter(&pipe));
        assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == &pipe);
        assert(!hdmiSyncEnter(&pipe)); // already busy
        std::atomic<bool> drained{false};
        std::thread dr([&] { assert(hdmiDrain(false)); drained.store(true); });
        IOSleep(5);
        assert(!drained.load()); // drain MUST wait for sync path!
        hdmiSyncLeave();
        dr.join();
        assert(drained.load());
        assert(__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == nullptr);
        assert(__atomic_load_n(&hdmiInRun, __ATOMIC_ACQUIRE) == 0);
    }
    resetHdmiState();
    printf("PASS: testConcurrencyRegressions (32x submit-vs-shutdown races + sync drain)\n");
}

// ---- Test 6: gHdmiCopySid hold/release + XfSurfWriteGenTable race abort + 60Hz HDMI xfForeignWaitEffUs ----
static std::string loadTextFile(const char *rel) {
    FILE *fp = std::fopen(rel, "rb");
    if (!fp) {
        char alt[512];
        std::snprintf(alt, sizeof(alt), "../%s", rel);
        fp = std::fopen(alt, "rb");
    }
    assert(fp != nullptr);
    assert(std::fseek(fp, 0, SEEK_END) == 0);
    long sz = std::ftell(fp);
    assert(sz > 0 && sz < 16L * 1024L * 1024L);
    assert(std::fseek(fp, 0, SEEK_SET) == 0);
    std::string out((size_t)sz, '\0');
    assert(std::fread(&out[0], 1u, (size_t)sz, fp) == (size_t)sz);
    std::fclose(fp);
    return out;
}

struct SimScanoutHoldHarness {
    IOLock *sl = nullptr;
    uint32_t pipeAActive = 0u, pipeADst = 0u, pipeAOrig = 0u;
    uint32_t hdmiCopySid = 0u;
    int holdMaxUs = 60000;
    SInt64 pipeAWaits = 0, pipeATimeouts = 0;
    SInt64 hdmiWaits = 0, hdmiTimeouts = 0;

    SimScanoutHoldHarness() { sl = IOLockAlloc(); assert(sl != nullptr); }
    ~SimScanoutHoldHarness() { IOLockFree(sl); }

    void setPipeA(uint32_t dst, uint32_t orig) {
        IOLockLock(sl);
        uint32_t prevAct = pipeAActive, prevD = pipeADst, prevO = pipeAOrig;
        uint32_t nextAct = (dst != 0u || orig != 0u) ? 1u : 0u;
        __atomic_store_n(&pipeADst, dst, __ATOMIC_RELEASE);
        __atomic_store_n(&pipeAOrig, orig, __ATOMIC_RELEASE);
        __atomic_store_n(&pipeAActive, nextAct, __ATOMIC_RELEASE);
        if (prevAct && (!nextAct || prevD != dst || prevO != orig))
            IOLockWakeup(sl, (event_t)&pipeAActive, false);
        IOLockUnlock(sl);
    }
    void setHdmiCopy(uint32_t sid) {
        IOLockLock(sl);
        uint32_t prev = __atomic_exchange_n(&hdmiCopySid, sid, __ATOMIC_ACQ_REL);
        if (prev != 0u && prev != sid)
            IOLockWakeup(sl, (event_t)&pipeAActive, false);
        IOLockUnlock(sl);
    }
    void clearHdmiCopy(uint32_t expectedSid = 0u) {
        if (__atomic_load_n(&hdmiCopySid, __ATOMIC_ACQUIRE) == 0u) return;
        IOLockLock(sl);
        uint32_t cur = __atomic_load_n(&hdmiCopySid, __ATOMIC_ACQUIRE);
        if (cur != 0u && (expectedSid == 0u || cur == expectedSid)) {
            __atomic_store_n(&hdmiCopySid, 0u, __ATOMIC_RELEASE);
            IOLockWakeup(sl, (event_t)&pipeAActive, false);
        }
        IOLockUnlock(sl);
    }
    void wait(uint32_t sid) {
        if (!sid ||
            (__atomic_load_n(&pipeAActive, __ATOMIC_ACQUIRE) == 0u &&
             __atomic_load_n(&hdmiCopySid, __ATOMIC_ACQUIRE) == 0u) ||
            __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0)
            return;
        if (!xfScanoutOrHdmiHoldMatches(__atomic_load_n(&pipeAActive, __ATOMIC_ACQUIRE),
                                        __atomic_load_n(&pipeADst, __ATOMIC_ACQUIRE),
                                        __atomic_load_n(&pipeAOrig, __ATOMIC_ACQUIRE),
                                        __atomic_load_n(&hdmiCopySid, __ATOMIC_ACQUIRE),
                                        sid))
            return;
        uint64_t deadline = 0;
        bool waitedA = false, waitedH = false, toA = false, toH = false;
        IOLockLock(sl);
        for (;;) {
            if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0)
                break;
            int mask = xfScanoutOrHdmiHoldMatches(
                __atomic_load_n(&pipeAActive, __ATOMIC_ACQUIRE),
                __atomic_load_n(&pipeADst, __ATOMIC_ACQUIRE),
                __atomic_load_n(&pipeAOrig, __ATOMIC_ACQUIRE),
                __atomic_load_n(&hdmiCopySid, __ATOMIC_ACQUIRE),
                sid);
            if (mask == 0)
                break;
            if (!waitedA && !waitedH) {
                const int us = __atomic_load_n(&holdMaxUs, __ATOMIC_RELAXED);
                const uint32_t capUs = us < 0 ? uint32_t(-us) : xfScanoutHoldClampMaxUs(us); // below 0: longer than the driver allows
                clock_interval_to_deadline(capUs, kMicrosecondScale, &deadline);
            }
            if (mask & 1) waitedA = true;
            if (mask & 2) waitedH = true;
            if (mach_absolute_time() >= deadline) {
                if (mask & 1) toA = true;
                if (mask & 2) toH = true;
                break;
            }
            IOLockSleepDeadline(sl, (event_t)&pipeAActive, deadline, THREAD_UNINT);
        }
        IOLockUnlock(sl);
        if (waitedA) OSAddAtomic64(1, &pipeAWaits);
        if (toA) OSAddAtomic64(1, &pipeATimeouts);
        if (waitedH) OSAddAtomic64(1, &hdmiWaits);
        if (toH) OSAddAtomic64(1, &hdmiTimeouts);
    }
};

static void testHdmiCopyHoldWriteGenAndForeign60Hz() {
    const uint32_t ids[] = { 12u, 15u };
    assert(!xfForeignHdmiOnly(ids, 1, 15));
    assert(!xfForeignHdmiOnly(ids, 2, 12));
    assert(xfForeignHdmiOnly(ids, 1, 12));
    // 1. 60Hz HDMI foreign-surface wait timeout budget (xfForeignWaitFrameUs / xfForeignWaitEffUsEx)
    //    - eDP 90Hz only (HDMI offline -> hdmiFrameUs == 0): 11111 us -> 9444 us (unchanged!)
    assert(xfForeignWaitFrameUs(11111u, 0u) == 11111u);
    assert(xfForeignWaitEffUs(0, 11111u) == 9444u);
    assert(xfForeignWaitEffUsEx(0, 11111u, 0u) == 9444u);
    //    - eDP 90Hz + HDMI 60Hz active (16667 us fallback or 16666 us from NVRMFlipWaitUs=20833):
    //      max(11111, 16667) = 16667 -> 14166 us (~14.17 ms, eliminating 9.44 ms 60Hz timeouts!)
    const uint32_t hdmi60Derived = xf_frame_us_from_flip_wait(20833ull, XF_FRAME_US_FALLBACK_HDMI);
    assert(hdmi60Derived == 16666u);
    assert(xfForeignWaitFrameUs(11111u, 16667u) == 16667u);
    assert(xfForeignWaitFrameUs(11111u, hdmi60Derived) == 16666u);
    assert(xfForeignWaitEffUsEx(0, 11111u, 16667u) == 14166u);
    assert(xfForeignWaitEffUsEx(0, 11111u, hdmi60Derived) == 14166u);
    //    - eDP 90Hz + HDMI 30Hz active (33333 us): clamped cleanly at 16000 us ceiling
    assert(xfForeignWaitFrameUs(11111u, 33333u) == 33333u);
    assert(xfForeignWaitEffUsEx(0, 11111u, 33333u) == 16000u);
    //    - eDP 90Hz + HDMI 120Hz active (8333 us): max(11111, 8333) = 11111 -> 9444 us (never shrinks 90Hz budget!)
    assert(xfForeignWaitFrameUs(11111u, 8333u) == 11111u);
    assert(xfForeignWaitEffUsEx(0, 11111u, 8333u) == 9444u);
    //    - Manual sysctl override cfgUs > 0 respected & clamped [100, 50000]
    assert(xfForeignWaitEffUsEx(15000, 11111u, 16667u) == 15000u);
    assert(xfForeignWaitEffUsEx(50, 11111u, 16667u) == 100u);
    assert(xfForeignWaitEffUsEx(90000, 11111u, 16667u) == 50000u);

    // 2. Dual-pipe matcher independence (Pipe A gXfScanoutHold vs Pipe B gHdmiCopySid)
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x100u, 0x101u, 0x200u, 0u) == 0);
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x100u, 0x101u, 0x200u, 0x100u) == 1);
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x100u, 0x101u, 0x200u, 0x101u) == 1);
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x100u, 0x101u, 0x200u, 0x200u) == 2);
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x100u, 0x101u, 0x200u, 0x300u) == 0);
    // Mirror mode (same SID held by both pipes): clearing Pipe A leaves Pipe B hold intact (mask 2)
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x200u, 0u, 0x200u, 0x200u) == 3);
    assert(xfScanoutOrHdmiHoldMatches(0u, 0u, 0u, 0x200u, 0x200u) == 2);
    assert(xfScanoutOrHdmiHoldMatches(1u, 0x200u, 0u, 0u, 0x200u) == 1);

    // 3. XfSurfWriteGenTable unit tests (MARK_PENDING -> MARK_READY persistence + 64-slot eviction fail-safe)
    {
        XfSurfWriteGenTable wt;
        xfSurfWriteGenInit(&wt);
        // Never-marked surface: snapshot 0, verify passes when !pending, fails when pending
        uint64_t snap0 = xfSurfWriteGenSnapshot(&wt, 0x200u);
        assert(snap0 == 0ull);
        assert(xfSurfWriteGenVerify(&wt, 0x200u, snap0, 0) == 1);
        assert(xfSurfWriteGenVerify(&wt, 0x200u, snap0, 1) == 0);

        // Marked pending & ready before copy: snapshot captures gen=1, unrelated marks do NOT trip verify
        assert(xfSurfWriteGenBump(&wt, 0x200u) == 1ull);
        uint64_t snap1 = xfSurfWriteGenSnapshot(&wt, 0x200u);
        assert(snap1 == 1ull);
        for (uint32_t other = 0x300u; other < 0x33fu; other++)
            (void)xfSurfWriteGenBump(&wt, other); // 63 other surfaces -> 0x200u still in 64-slot table!
        assert(xfSurfWriteGenVerify(&wt, 0x200u, snap1, 0) == 1);

        // Fast producer race: producer marks 0x200u pending AND finishes MARK_READY (isPendingNow == 0) mid-copy!
        (void)xfSurfWriteGenBump(&wt, 0x200u);
        assert(xfSurfWriteGenVerify(&wt, 0x200u, snap1, 0) == 0); // CAUGHT!

        // Eviction fail-safe: 0x200u raced AND then got evicted by 64 distinct new surfaces -> evictMaxGen catches it!
        uint64_t snap2 = xfSurfWriteGenSnapshot(&wt, 0x200u);
        (void)xfSurfWriteGenBump(&wt, 0x200u); // raced!
        for (uint32_t ev = 0x500u; ev < 0x500u + XF_SURF_WRITE_GEN_SLOTS; ev++)
            (void)xfSurfWriteGenBump(&wt, ev);
        assert(wt.evictMaxGen > snap2);
        assert(xfSurfWriteGenVerify(&wt, 0x200u, snap2, 0) == 0); // STILL CAUGHT after eviction!
    }

    // 4. Multi-threaded gHdmiCopySid hold/release, Pipe A non-collision, bounded timeout & torn-frame abort
    {
        SimScanoutHoldHarness h;
        MockHdmiFB fb;
        fb.setMode(kModes[6]); // 4K@60Hz (3840x2160, 594 MHz)
        const size_t testBytes = 65536u;
        std::vector<uint8_t> srcSurf(testBytes, 0x5Au);
        XfSurfWriteGenTable wt;
        xfSurfWriteGenInit(&wt);
        std::mutex pendMtx;
        bool surfPending = false;

        // 4a: Producer targeting HDMI copySid (0x200) blocks until memcpy releases gHdmiCopySid,
        //     while Pipe A hold (0x100) clears independently mid-copy without dropping HDMI hold!
        const int holdMaxUs = h.holdMaxUs;
        h.holdMaxUs = -10000000; // here only the release may end the wait: a virtual machine can stand still for more than 60 ms
        h.setPipeA(0x100u, 0x101u);
        h.setHdmiCopy(0x200u);
        struct Guard {
            SimScanoutHoldHarness *h;
            uint32_t sid;
            void release() { if (sid) { uint32_t s = sid; sid = 0u; h->clearHdmiCopy(s); } }
            ~Guard() { release(); }
        };
        uint64_t readyGen = 0ull;
        {
            std::lock_guard<std::mutex> lk(pendMtx);
            readyGen = xfSurfWriteGenSnapshot(&wt, 0x200u);
        }

        std::atomic<bool> producerEntered{false};
        std::atomic<bool> copyFinishedBeforeOverwrite{false};
        std::atomic<bool> copyDoneFlag{false};
        std::thread prod([&] {
            producerEntered.store(true, std::memory_order_release);
            // Unrelated surface 0x999 must NEVER block
            h.wait(0x999u);
            // Contended HDMI copy surface 0x200 MUST block until Guard releases gHdmiCopySid
            h.wait(0x200u);
            copyFinishedBeforeOverwrite.store(copyDoneFlag.load(std::memory_order_acquire), std::memory_order_release);
            {
                std::lock_guard<std::mutex> lk(pendMtx);
                (void)xfSurfWriteGenBump(&wt, 0x200u);
                surfPending = true;
            }
            std::memset(srcSurf.data(), 0xEEu, srcSurf.size());
            {
                std::lock_guard<std::mutex> lk(pendMtx);
                surfPending = false;
            }
        });

        while (!producerEntered.load(std::memory_order_acquire)) std::this_thread::yield();
        IOSleep(3);
        // Pipe A clears its 90Hz hold mid-HDMI-copy -> gHdmiCopySid MUST remain 0x200!
        h.setPipeA(0u, 0u);
        assert(__atomic_load_n(&h.hdmiCopySid, __ATOMIC_ACQUIRE) == 0x200u);

        NVRMVramRequest q = {};
        q.version = NVRM_VRAM_ABI_VERSION;
        q.flags = NVRM_SCANOUT_FLAG_BACKBUFFER;
        assert(fb.scanoutInfo(&q) == 0);
        {
            Guard copyHold{&h, 0x200u};
            std::memcpy(q.kva, srcSurf.data(), testBytes);
            bool clean = false;
            {
                std::lock_guard<std::mutex> lk(pendMtx);
                clean = xfSurfWriteGenVerify(&wt, 0x200u, readyGen, surfPending ? 1 : 0) != 0;
            }
            assert(clean);
            copyDoneFlag.store(true, std::memory_order_release);
            copyHold.release(); // wakes producer BEFORE VBlank flip commit!
        }
        q.flags = NVRM_HDMI_FLIP_COMMIT;
        assert(fb.hdmiFlip(&q) == 0);
        prod.join();
        h.holdMaxUs = holdMaxUs;

        assert(copyFinishedBeforeOverwrite.load());
        assert(h.hdmiWaits == 1 && h.hdmiTimeouts == 0 && h.pipeAWaits == 0);
        assert(__atomic_load_n(&h.hdmiCopySid, __ATOMIC_ACQUIRE) == 0u);
        // Verify committed HDMI slot 1 contains 100% pure Frame N (0x5A), zero 0xEE stripes!
        for (size_t b = 0; b < testBytes; b++) assert(fb.slotBuf[1][b] == 0x5Au);

        // 4b: Unconditional release on early abort / error path
        {
            Guard abortHold{&h, 0x200u};
            h.setHdmiCopy(0x200u);
            assert(__atomic_load_n(&h.hdmiCopySid, __ATOMIC_ACQUIRE) == 0x200u);
            // scope exit simulates NVIOP_FAIL / drop early return
        }
        assert(__atomic_load_n(&h.hdmiCopySid, __ATOMIC_ACQUIRE) == 0u);

        // 4c: Bounded timeout (1000 us) + producer mid-copy race -> cleanly aborted via NVRM_HDMI_FLIP_ABORT!
        h.holdMaxUs = 1000; // 1 ms cap so waiter times out and never deadlocks
        const uint32_t liveBeforeRace = fb.surfLive;
        NVRMVramRequest qRace = {};
        qRace.version = NVRM_VRAM_ABI_VERSION;
        qRace.flags = NVRM_SCANOUT_FLAG_BACKBUFFER;
        assert(fb.scanoutInfo(&qRace) == 0);
        assert(fb.inFlight == 1);

        uint64_t snapBeforeRace = 0ull;
        h.setHdmiCopy(0x200u);
        {
            Guard raceHold{&h, 0x200u};
            {
                std::lock_guard<std::mutex> lk(pendMtx);
                snapBeforeRace = xfSurfWriteGenSnapshot(&wt, 0x200u);
            }
            // Racing producer waits 1 ms, times out cleanly (NO DEADLOCK), writes & even marks READY mid-copy!
            std::thread racer([&] {
                h.wait(0x200u);
                std::lock_guard<std::mutex> lk(pendMtx);
                (void)xfSurfWriteGenBump(&wt, 0x200u);
                surfPending = false; // already completed MARK_READY before memcpy finishes!
            });
            IOSleep(6);
            racer.join();
            assert(h.hdmiTimeouts == 1);

            std::memcpy(qRace.kva, srcSurf.data(), testBytes);
            bool copyClean = false;
            {
                std::lock_guard<std::mutex> lk(pendMtx);
                copyClean = xfSurfWriteGenVerify(&wt, 0x200u, snapBeforeRace, surfPending ? 1 : 0) != 0;
            }
            raceHold.release();
            assert(!copyClean); // Post-memcpy write-gen check caught the mid-copy race!
            qRace.flags = NVRM_HDMI_FLIP_ABORT;
            assert(fb.hdmiFlip(&qRace) == 0);
        }
        assert(fb.inFlight == 0);
        assert(fb.surfLive == liveBeforeRace); // Torn backbuffer was NOT flipped onto Pipe B!
        assert(__atomic_load_n(&h.hdmiCopySid, __ATOMIC_ACQUIRE) == 0u);
    }

    // 5. Source contracts on XeGfxAccel 0.9.34
    {
        const std::string accel = loadTextFile("XeGfxAccel/accel/nvrm-accel.cpp");
        const std::string glue = loadTextFile("XeGfxAccel/accel/xeflip_glue.inc");
        const std::string plist = loadTextFile("XeGfxAccel/accel/xe/Info.plist");
        assert(accel.find("KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.34\"") != std::string::npos);
        assert(accel.find("HdmiCopyHoldGuard") != std::string::npos);
        assert(accel.find("nvSurfSnapshotReadyGen(hdmiCopySid, &hdmiReadyGen)") != std::string::npos);
        assert(accel.find("nvSurfVerifyReadyGen(hdmiCopySid, hdmiReadyGen)") != std::string::npos);
        assert(accel.find("readyGen == ~0ull || !id || !nvSurfGpuIsOn()) return false;") != std::string::npos);
        assert(accel.find("xfSurfWriteGenBump(") > accel.find("gSurfPend[slot].ownerToken != ownerToken) {")); // refused marks change nothing
        assert(accel.find("xfHdmiCopyHoldClear();") == std::string::npos);
        assert(accel.find("!hdmiCopyCurrent(copyEpoch)") < accel.find("hdmiGuard.commit()"));
        assert(glue.find("gHdmiCopySid") != std::string::npos);
        assert(glue.find("xfScanoutOrHdmiHoldMatches(") != std::string::npos);
        assert(glue.find("xfForeignWaitEffUsEx(") != std::string::npos);
        assert(glue.find("nvaccel_hdmi_copy_raced") != std::string::npos);
        assert(plist.find("<string>0.9.34</string>") != std::string::npos);
    }
    printf("PASS: testHdmiCopyHoldWriteGenAndForeign60Hz\n");
}

int main() {
    testGgttAndPipeALock();
    testAsyncInterruptAndStress();
    testDoubleBufferAndModes();
    testAgdcK5AndPolicy();
    testConcurrencyRegressions();
    testHdmiCopyHoldWriteGenAndForeign60Hz();
    printf("ALL HDMI R45/R79 HOST TESTS PASSED (6/6 suites)\n");
    return 0;
}

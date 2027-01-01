/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#include "../nvrm_off.h"
#ifdef NMX_ACCEL
// NMXAccel: this accelerator built for the AMD and Intel GPUs that NMXGPU drives (see nmx_accel_names.h)
#include "nmx_accel_names.h"
#endif
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <kern/clock.h>
#include <IOKit/pci/IOPCIDevice.h>
#ifdef NMX_XEGFX
#include <IOKit/graphics/IOFramebuffer.h>   // the boot framebuffer's aperture and mode
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/RootDomain.h>
#endif
#include <pexpert/pexpert.h>
#include <libkern/OSKextLib.h>
#include <mach/kmod.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IORangeAllocator.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOTimerEventSource.h>
#include <IOKit/IOMemoryDescriptor.h>
#include "IOAccelerator.h"
#include "IOGraphicsAccelerator2.h"
#include "IOAccelEventMachineFast2.h"
#include "IOAccelLegacyDisplayMachine.h"
#include "IOAccelTask.h"
#include "IOAccelMemoryMap.h"
#include "../nvrm_gpuva_abi.h"
class NVMemoryMap;
static unsigned long long nvAccelGpuVaAlloc(IOAccelMemoryMap *map,
                                           unsigned long long len, unsigned long long align);
static void               nvAccelGpuVaFree(IOAccelMemoryMap *map);
static bool               nvAccelFlipTo(IOAccelResource2 *res);
static bool               nvAccelCopyToScanout(IOAccelResource2 *res);
void                      nvAccelSwapProbe(IOAccelResource2 *a1, IOAccelResource2 *a2);
bool                      nvAccelResHasContent(IOAccelResource2 *res);
static void               nvAccelWriteStamp(int index, unsigned int value);
#ifdef NMX_ACCEL
#define NV_LOG_TAG "NMXAccel: "
#else
#define NV_LOG_TAG "NVAccel: "
#endif
// Every ALOG goes through the rate cap (nvrm_lograte.h): 200 lines a second, and the line after a flood says how many were
// dropped. -nvaccelverbose lifts the cap. nvAccelLogGate is defined with the kernel declarations below (first use is later).
static bool nvAccelLogGate(uint32_t *dropped);
#define ALOG(fmt, ...) do { uint32_t _dr = 0; if (nvAccelLogGate(&_dr)) { \
    if (_dr) { kprintf(NV_LOG_TAG "%u log lines dropped by the rate cap (-nvaccelverbose lifts it)\n", _dr); IOLog(NV_LOG_TAG "%u log lines dropped by the rate cap\n", _dr); } \
    kprintf(NV_LOG_TAG fmt "\n", ##__VA_ARGS__); IOLog(NV_LOG_TAG fmt "\n", ##__VA_ARGS__); } } while (0)
// Per-allocation lines: WindowServer and every Metal app create resources continuously, and logging each one filled the
// system log (#242). They print only with the -nvaccelverbose boot-arg.
static bool nvaccel_verbose() { static int v = -1; if (v < 0) { int x = 0; v = PE_parse_boot_argn("-nvaccelverbose", &x, sizeof x) ? 1 : 0; } return v == 1; }
// autoarm (local patch, 2026-11-20): with boot-arg nvaccel_autoarm=1 the accelerator arms itself from the
// framebuffer publish callback and opens the display pipe + IOP transactions immediately, so the FIRST
// WindowServer (the one hosting the login window) already finds an armed accelerator -- no desktop-on.sh
// sysctl dance and no WindowServer restart. Kill switches: drop the boot-arg, or boot-arg -nvoff.
static bool nvaccel_autoarm() { static int v = -1; if (v < 0) { int x = 0; v = PE_parse_boot_argn("nvaccel_autoarm", &x, sizeof x) && x ? 1 : 0; } return v == 1; }
static void nvApplyAutoIop(void);
static void nvApplyAutoMarks(void);
static bool nvaccel_hdr() {
    static int enabled = -1;
    int on = __atomic_load_n(&enabled, __ATOMIC_ACQUIRE);
    if (on < 0) {
        int x = 0;
        on = PE_parse_boot_argn("xeintelfb_hdr", &x, sizeof x) && x == 1;
        __atomic_store_n(&enabled, on, __ATOMIC_RELEASE);
    }
    return on != 0;
}
#define ALOGV(fmt, ...) do { if (nvaccel_verbose()) ALOG(fmt, ##__VA_ARGS__); } while (0)
#include <libkern/c++/OSSymbol.h>
#include "nvrm_vram_abi.h"
#include <IOKit/IODeviceMemory.h>
#include "tahoe_fwd.h"   // macOS 26: inherited slots Apple no longer exports, forwarded through its vtables
#include "nvaccel_stubs.h"
#if !defined(NMX_XEGFX) || __has_include("nvkms-kapi.h")
#include "nvkms-kapi.h"
#define NVACCEL_HAS_CRC 1
#endif
#include <sys/sysctl.h>
#include <libkern/version.h>
#include <sys/kauth.h>
#include <libkern/OSAtomic.h>
#include "nvrm_caller_policy.h"
#include "nv_iop_pixel.h"
#ifdef NMX_XEGFX
#include "../../XeGfxIntelFB/HdmiHdr.hpp"
#endif

// ---- GPU core temperature, published into PerformanceStatistics -------------
// Same register the out-of-tree NvidiaSensor.kext reads. nouveau's gp100_temp_get() reads
// 0x020460 as well, but it insists on the "valid" bit (0x20000000) being set and returns
// -ENODEV otherwise; a GPU whose firmware is GSP-RM never sets it, which is why
// gp100_therm_new() refuses to attach at all under GSP. Here the range is the judge instead:
// a value outside 1..125 C is treated as "no reading" rather than published.
#ifndef NMX_XEGFX
static constexpr UInt32   kNvTsensOffset     = 0x20460;
static constexpr UInt32   kNvTsensValueMask  = 0x0001fff8u;
static constexpr unsigned kNvTempMinC        = 1;
static constexpr unsigned kNvTempMaxC        = 125;
#endif
// The family rewrites PerformanceStatistics 0.25-2 s apart, so a slower writer would be
// overwritten before iStat reads it; 250 ms keeps our key present essentially always.
static constexpr unsigned kNvTempIntervalMs  = 250;
#ifndef NMX_XEGFX
// Nothing touches BAR0 until the GPU has settled: bring-up still runs for a while after start().
static constexpr unsigned kNvTempFirstMs     = 5000;
#endif

extern "C" {   // kern/thread_call.h and kern/clock.h clash with the family headers here, so the KPIs are declared by hand
struct thread_call *thread_call_allocate(void (*func)(void *, void *), void *param0);
int thread_call_enter_delayed(struct thread_call *call, uint64_t deadline);
void clock_interval_to_deadline(uint32_t interval, uint32_t scale_factor, uint64_t *result);
uint64_t mach_absolute_time(void);
void absolutetime_to_nanoseconds(uint64_t abstime, uint64_t *result);
void proc_selfname(char *buf, int size);
}
#include "nvrm_lograte.h"
#include "layout_check.h"
#ifdef NMX_XEGFX
static void nvXeGtOnAccounting(uint64_t deltaNs);
static void nvXeGtOnUtilSample(uint64_t deltaAccNs, uint64_t deltaWallNs);
#endif
#include "nvaccel_gpu_accounting.h"
static bool nvAccelLogGate(uint32_t *dropped)
{
    static struct NvLogRate gLogRate;
    if (nvaccel_verbose()) { *dropped = 0; return true; }
    uint64_t ns = 0; absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
    return nvLogRateAllow(&gLogRate, ns / 1000000ULL, 200, dropped) != 0;
}
static volatile SInt64 gCntVmAlloc, gCntVmAllocBytes, gCntVmDealloc, gCntVmDeallocBytes, gCntVmRefused,
                       gCntResNew, gCntResFree, gCntMapCommit, gCntMapRelease, gCntMapFree;
static void nvaccelInstallSysctl(void);
#ifdef NMX_XEGFX
#include "xeflip_gpu_util.h"
extern SInt64 gCntPipeInit;
static void nvXeTraceStart(void);
static void nvXeTraceStop(void);
static void nvXeRefreshAllFrameTimings(void);
static void xfAsyncDrain(bool dropNext);
static void nvXeFlipShutdown(class NVAccel *accel);   // <xeflip>
static void nvXeAccelWillSleep(void *accel, const char *why);
static void nvXeAccelDidWake(void *accel, const char *why, bool markRebind, bool reEnableAccel);
static bool hdmiDrain(bool permanent);
static void hdmiShutdown(void);
static uint64_t nvXeFlipBusyNs(void);
static bool nvXeScaleHasSid(uint32_t sid);
static int gNvGpuUtilPct = 0;
static int gGvaCodec = 1;   // debug.nvaccel_gva
static SInt64 gNvGpuBusyNs = 0;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_gpu_util_pct, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gNvGpuUtilPct, 0,
           "smoothed GPU utilization percent (0..100) published into PerformanceStatistics");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_gpu_busy_ns, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gNvGpuBusyNs,
            "cumulative GPU busy nanoseconds from Metal accounting clients");
#endif
static int gNvAccelArmed = 0;
// 1 once the headless check restored the plugin name without arming (no NVIDIA display head). The Metal plugin reads it:
// a headless GPU hands frames to another GPU's WindowServer through system memory, so IOSurfaces must be copied out.
static int gNvHeadless = 0;
#ifdef NMX_ACCEL
SYSCTL_INT(_debug, OID_AUTO, nmxaccel_headless, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gNvHeadless, 0,
           "1 = AMD/Intel Metal device for apps; frames are copied to the framebuffer WindowServer draws");
#else
SYSCTL_INT(_debug, OID_AUTO, nvaccel_headless, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gNvHeadless, 0,
           "1 = no NVIDIA display: Metal device for apps only, WindowServer on the GPU that owns the display");
#endif
// 4 NVIDIA heads (nvfbheads=4) + 1 for an Intel built-in panel (NMIntelFB, IOFBDependentIndex 4): WindowServer composites
// that panel on the NVIDIA card and the display-pipe copy path below writes each frame into the Intel scan-out surface.
static const unsigned kNvMaxFB = 5;
static unsigned gNvHeadsPublished = 0, gNvHeadsRegistered = 0;
static unsigned gNvHeadsPiped = 0;
// The Intel built-in panel (head 4) joins only when this is 1. Off by default while the path is proven: a write at run
// time (then debug.nvaccelfb=3 and a WindowServer restart) can be undone by a reboot, so a hang never needs hands
// (the first virtual-panel test froze the machine at boot and needed a power cycle).
#ifdef NMX_XEGFX
static int gNvIgpu = 1;   // over XeGfx the Intel panel (NMIntelFB, head 4) is the only display this GPU has
#else
static int gNvIgpu = 0;
#endif
SYSCTL_INT(_debug, OID_AUTO, nvaccel_igpu, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gNvIgpu, 0,
           "1 = give an Intel built-in panel (NMIntelFB, head 4) a display pipe on this accelerator");

extern "C" kern_return_t _start(kmod_info_t *ki, void *d); extern "C" kern_return_t _stop(kmod_info_t *ki, void *d);
#if defined(NMX_ACCEL) && defined(NMX_XEGFX)
// the same accelerator over XeGfx (Intel Xe, branch xe): its own bundle id, matched only after XeGfx claims the GPU
extern "C" { KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, "0.9.37", _start, _stop) }
#elif defined(NMX_ACCEL)
extern "C" { KMOD_EXPLICIT_DECL(com.nullmoth.NMXAccel, "0.1", _start, _stop) }
#else
extern "C" { KMOD_EXPLICIT_DECL(com.nullmoth.NVAccel, "0.1", _start, _stop) }
#endif
extern "C" kern_return_t _start(kmod_info_t *ki, void *d) { return KERN_SUCCESS; }
extern "C" kern_return_t _stop(kmod_info_t *ki, void *d)  { return KERN_SUCCESS; }

class NVEventMachine : public IOAccelEventMachineFast2 {
    OSDeclareDefaultStructors(NVEventMachine)
    NM_TAHOE_FWD(NVEventMachine)
public:
    void writeStamp(int s, vendevtCommandRec *r, unsigned int v) APPLE_KEXT_OVERRIDE {
        (void)r;
        nvAccelWriteStamp(s, v);
    }
    void prepareBarrier(vendevtBarrierRec *b) APPLE_KEXT_OVERRIDE { ALOG("EM prepareBarrier(%p)", b); }
    void completeBarrier(vendevtBarrierRec *b) APPLE_KEXT_OVERRIDE { ALOG("EM completeBarrier(%p)", b); }
    void writeBarrierElement(vendevtBarrierRec *b, int i, unsigned int v) APPLE_KEXT_OVERRIDE { ALOG("EM writeBarrierElement(%p, %d, %u)", b, i, v); }
    bool checkGPUProgress() APPLE_KEXT_OVERRIDE { return true; }
    bool checkChannelProgress(int ch) APPLE_KEXT_OVERRIDE { return true; }
    void *eventTimeout(int stamp) APPLE_KEXT_OVERRIDE { ALOG("EM eventTimeout(%d) — ignored, we do not use family channels", stamp); return nullptr; }
};
OSDefineMetaClassAndStructors(NVEventMachine, IOAccelEventMachineFast2)
static void (*gEnableAccel)(const char *why) = nullptr;
static int gNvScanout = 0;
static int gNvAperture = 0;
static volatile SInt32 gDisplayModeChanging = 0;
static volatile uint32_t gDisplayModeEpoch = 0;
static uint32_t gSurfEnableEpoch;
static volatile uint64_t gDisplayModeChangeStartNs = 0ull;
static void nvDisplayModeWillChangeHook(void);
static void nvDisplayModeDidChangeHook(void);
class NVDisplayMachine : public IOAccelLegacyDisplayMachine {
    OSDeclareDefaultStructors(NVDisplayMachine)
    NM_TAHOE_FWD(NVDisplayMachine)
public:
    bool displayModeWillChange() APPLE_KEXT_OVERRIDE {
        ALOG("DM displayModeWillChange");
        nvDisplayModeWillChangeHook();
        return true;
    }
    bool displayModeDidChange() APPLE_KEXT_OVERRIDE {
        ALOG("DM displayModeDidChange -> true");
        if (void (*fn)(const char *) = __atomic_load_n(&gEnableAccel, __ATOMIC_ACQUIRE))
            fn("displayModeDidChange");
        nvDisplayModeDidChangeHook();
        return true;
    }
};
OSDefineMetaClassAndStructors(NVDisplayMachine, IOAccelLegacyDisplayMachine)
#ifdef NMX_XEGFX
static volatile SInt64 gXeFakePhys = 0x400000000000ll;   // names of system-memory "VRAM", never real addresses
static IORangeAllocator *gXeVa;                          // GPU addresses the family wants; the Intel GPU never uses them
static IOLock *gXeVaLock;
#endif
#define NV_PRIVATE_VA_BASE  0x800000000000ull
#define NV_PRIVATE_VA_SIZE  0x000010000000ull
class NVTask : public IOAccelTask {
    OSDeclareDefaultStructors(NVTask)
    NM_TAHOE_FWD(NVTask)
public:
    IORangeAllocator *fVa = nullptr;
    unsigned fAllocLogged = 0, fPrivate = 0;
    unsigned long long allocate(const IOAccelMemoryMap *map) APPLE_KEXT_OVERRIDE {
        const unsigned long long len = map ? ((IOAccelMemoryMap *)map)->getLength() : 0;
        const unsigned long long align = map ? *(const volatile unsigned long long *)((const unsigned char *)map + 0x80) : 0;
        unsigned long long got = nvAccelGpuVaAlloc((IOAccelMemoryMap *)map, len, align);
        if (!got && fAllocLogged < 12)
            ALOG("NVTask::allocate: RM refused %llu bytes (align %llu) -- no GPU address", len, align);
        return got;
    }
    void deallocate(const IOAccelMemoryMap *map, unsigned long long addr) APPLE_KEXT_OVERRIDE {
        (void)addr;
        nvAccelGpuVaFree((IOAccelMemoryMap *)map);
    }
};
OSDefineMetaClassAndStructors(NVTask, IOAccelTask)
class NVMemoryMap : public IOAccelMemoryMap {
    OSDeclareDefaultStructors(NVMemoryMap)
    NM_TAHOE_FWD(NVMemoryMap)
public:
    IOAccelMemory     *fMem       = nullptr;
    unsigned int       fHVirt     = 0;
    unsigned int       fHRmMemory = 0;
    unsigned long long fGpuVa     = 0;
    unsigned long long fVaLen     = 0;
    bool               fMapped    = false;
    unsigned int fCommits = 0;
    bool init(IOGraphicsAccelerator2 *a, IOAccelTask *t, IOAccelMemory *m,
              unsigned int o) APPLE_KEXT_OVERRIDE {
        if (!IOAccelMemoryMap::init(a, t, m, o)) return false;
        fMem = m;
        if (fMem) fMem->retain();
        return true;
    }
    void free() APPLE_KEXT_OVERRIDE {
        if (fMem) { fMem->release(); fMem = nullptr; }
        IOAccelMemoryMap::free();
    }
    bool commitIntoGPUPageTable() APPLE_KEXT_OVERRIDE;
    void releaseFromGPUPageTable() APPLE_KEXT_OVERRIDE;
    bool updateGPUPageTable() APPLE_KEXT_OVERRIDE { return fMapped; }
};
OSDefineMetaClassAndStructors(NVMemoryMap, IOAccelMemoryMap)

#define NV_CARRIERS 32
class IOAccelNVRMCarrier : public IOService {
    OSDeclareDefaultStructors(IOAccelNVRMCarrier)
};
OSDefineMetaClassAndStructors(IOAccelNVRMCarrier, IOService)

#ifdef NMX_XEGFX
static IOReturn nvXeWsMark(IOExternalMethodArguments *a, uint64_t clientToken);   // <wsmark> selector 1 below
static void nvSurfPurgeOwner(uint64_t ownerToken);
static IOReturn nvXeScaleCtl(IOExternalMethodArguments *a, uint64_t clientToken); // <xescale> selector 2 below
static void nvXeScaleClientClose(uint64_t clientToken);
static IOReturn nvXeForeignSurfCtl(IOExternalMethodArguments *a, uint64_t clientToken, uint64_t ownerTaskKey); // selector 4 below
static uint64_t nvXeForeignAllocToken(void);
static void nvXeForeignSurfClientClose(uint64_t clientToken);
static void nvXeForeignWakeWaiters(void);
static void nvXeLockJobsDrop(uint64_t client);
static void nvXeGtOnExecbuf(void);
static IOSurface *nvXeScaleLookup(unsigned int srcSid);
// WindowServer's sandbox lets it open /dev/dri read-only but never ioctl(2) a device node; it may open IOAccel*
// user clients. libdrm sends its ioctls here with the minor of its read-only fd, XeGfx checks the caller opened it.
class IOAccelXeGfxDRMClient : public IOUserClient {
    OSDeclareDefaultStructors(IOAccelXeGfxDRMClient)
    uint32_t fOpenMinorsPlus1[16];
    uint64_t fClientToken;
    uint64_t fOwnerTaskKey;
    IOLock  *fMinorLock;
    bool     fClosing;
    static IOService *xeResident() {
        static IOService *res = nullptr;
        IOService *cur = __atomic_load_n(&res, __ATOMIC_ACQUIRE);
        if (!cur) {
            OSDictionary *m = serviceMatching("XeGfxResident");
            if (m) {
                IOService *cand = waitForMatchingService(m, 1000ULL * 1000 * 1000);
                m->release();
                if (cand) {
                    if (!OSCompareAndSwapPtr(nullptr, cand, (void *volatile *)&res))
                        cand->release();
                    cur = __atomic_load_n(&res, __ATOMIC_ACQUIRE);
                }
            }
        }
        return cur;
    }
    static const OSSymbol *cachedSym(const OSSymbol *volatile *slot, const char *name) {
        const OSSymbol *sym = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
        if (!sym) {
            const OSSymbol *cand = OSSymbol::withCStringNoCopy(name);
            if (cand && !OSCompareAndSwapPtr(nullptr, (void *)cand, (void *volatile *)slot))
                cand->release();
            sym = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
        }
        return sym;
    }
    static const OSSymbol *symDrmIoctl() { static const OSSymbol *s = nullptr; return cachedSym(&s, "xgDrmIoctl"); }
    static const OSSymbol *symDrmOpen()  { static const OSSymbol *s = nullptr; return cachedSym(&s, "xgDrmOpen"); }
    static const OSSymbol *symDrmClose() { static const OSSymbol *s = nullptr; return cachedSym(&s, "xgDrmClose"); }
public:
    using IOUserClient::initWithTask;
    bool initWithTask(task_t owningTask, void *securityToken, UInt32 type) APPLE_KEXT_OVERRIDE {
        if (!IOUserClient::initWithTask(owningTask, securityToken, type)) return false;
        fMinorLock = IOLockAlloc();
        if (!fMinorLock) return false;
        fClientToken = nvXeForeignAllocToken();
        fOwnerTaskKey = (uint64_t)(uintptr_t)owningTask;
        fClosing = false;
        return true;
    }
    void closeOpenMinors() {
        uint32_t toClose[16];
        unsigned nClose = 0;
        if (fMinorLock) {
            IOLockLock(fMinorLock);
            fClosing = true;
            for (unsigned i = 0; i < 16; i++) {
                const uint32_t mp1 = fOpenMinorsPlus1[i];
                if (mp1 > 0u && mp1 != 0xffffffffu) {
                    fOpenMinorsPlus1[i] = 0;
                    toClose[nClose++] = mp1 - 1u;
                }
            }
            IOLockUnlock(fMinorLock);
        }
        if (nClose > 0) {
            IOService *res = xeResident();
            if (res) {
                const OSSymbol *fn = symDrmClose();
                if (fn) {
                    for (unsigned i = 0; i < nClose; i++) {
                        int err = 0;
                        res->callPlatformFunction(fn, false, (void *)(uintptr_t)toClose[i], (void *)(uintptr_t)1, &err, nullptr);
                    }
                }
            }
        }
    }
    void free() APPLE_KEXT_OVERRIDE {
        nvSurfPurgeOwner(fClientToken);
        nvXeForeignSurfClientClose(fClientToken);
        nvXeScaleClientClose(fClientToken);
        closeOpenMinors();
        if (fMinorLock) { IOLockFree(fMinorLock); fMinorLock = nullptr; }
        IOUserClient::free();
    }
    IOReturn clientClose() APPLE_KEXT_OVERRIDE {
        nvSurfPurgeOwner(fClientToken);
        nvXeForeignSurfClientClose(fClientToken);
        nvXeScaleClientClose(fClientToken);
        closeOpenMinors();
        terminate();
        return kIOReturnSuccess;
    }
    IOReturn externalMethod(uint32_t sel, IOExternalMethodArguments *a, IOExternalMethodDispatch *,
                            OSObject *, void *) APPLE_KEXT_OVERRIDE {
        if (sel == 1) return nvXeWsMark(a, fClientToken);   // <wsmark>
        if (sel == 2) return nvXeScaleCtl(a, fClientToken); // <xescale>
        if (sel == 3) {
            if (!a || a->scalarInputCount != 2 || a->scalarOutputCount != 2) return kIOReturnBadArgument;
            IOService *res = xeResident();
            if (!res) return kIOReturnNotAttached;
            const uint64_t op = a->scalarInput[0];
            const int arg = (int)a->scalarInput[1];
            if (op == 1) {
                int slotIdx = -1;
                IOLockLock(fMinorLock);
                if (!fClosing) {
                    for (int i = 0; i < 16; i++) if (!fOpenMinorsPlus1[i]) { fOpenMinorsPlus1[i] = 0xffffffffu; slotIdx = i; break; }
                }
                IOLockUnlock(fMinorLock);
                if (slotIdx < 0) { a->scalarOutput[0] = 0; a->scalarOutput[1] = EMFILE; return kIOReturnSuccess; }
                int minor = -1, err = ENOTSUP;
                const OSSymbol *fn = symDrmOpen();
                IOReturn r = fn ? res->callPlatformFunction(fn, false, (void *)(uintptr_t)arg, &minor, &err, nullptr) : kIOReturnNoMemory;
                if (r != kIOReturnSuccess) err = ENOTSUP;
                bool rollbackClose = false;
                IOLockLock(fMinorLock);
                if (err == 0 && minor >= 0) {
                    if (fClosing) {
                        fOpenMinorsPlus1[slotIdx] = 0;
                        rollbackClose = true;
                        err = ENODEV;
                    } else {
                        fOpenMinorsPlus1[slotIdx] = (uint32_t)minor + 1u;
                    }
                } else {
                    fOpenMinorsPlus1[slotIdx] = 0;
                }
                IOLockUnlock(fMinorLock);
                if (rollbackClose) {
                    int cerr = 0;
                    const OSSymbol *cfn = symDrmClose();
                    if (cfn) res->callPlatformFunction(cfn, false, (void *)(uintptr_t)minor, (void *)(uintptr_t)1, &cerr, nullptr);
                }
                a->scalarOutput[0] = (err == 0 && minor >= 0) ? (uint64_t)minor : 0;
                a->scalarOutput[1] = (uint64_t)err;
                return kIOReturnSuccess;
            } else if (op == 2) {
                if (arg >= 0) {
                    const uint32_t want = (uint32_t)arg + 1u;
                    IOLockLock(fMinorLock);
                    for (int i = 0; i < 16; i++) if (fOpenMinorsPlus1[i] == want) fOpenMinorsPlus1[i] = 0;
                    IOLockUnlock(fMinorLock);
                }
                int err = 0;
                const OSSymbol *fn = symDrmClose();
                if (fn) res->callPlatformFunction(fn, false, (void *)(uintptr_t)arg, (void *)(uintptr_t)0, &err, nullptr);
                a->scalarOutput[0] = 0;
                a->scalarOutput[1] = (uint64_t)err;
                return kIOReturnSuccess;
            }
            return kIOReturnBadArgument;
        }
        if (sel == 4) return nvXeForeignSurfCtl(a, fClientToken, fOwnerTaskKey);
        if (sel != 0 || !a || a->scalarInputCount != 3 || a->scalarOutputCount != 1) return kIOReturnBadArgument;
        IOService *res = xeResident();
        if (!res) return kIOReturnNotAttached;
        int err = EIO;
        const OSSymbol *fn = symDrmIoctl();
        if (!fn) { a->scalarOutput[0] = ENOMEM; return kIOReturnNoMemory; }
        IOReturn r = res->callPlatformFunction(fn, false, (void *)(uintptr_t)a->scalarInput[0],
                                               (void *)(uintptr_t)a->scalarInput[1],
                                               (void *)(uintptr_t)a->scalarInput[2], &err);
        if (r == kIOReturnSuccess && err == 0 && (a->scalarInput[1] & 0xffu) == 0x69u)
            nvXeGtOnExecbuf();
        a->scalarOutput[0] = (uint64_t)err;
        return r;
    }
};
OSDefineMetaClassAndStructors(IOAccelXeGfxDRMClient, IOUserClient)
#endif

// May the accelerator run on this macOS? The answer stands on the device as XeGfxAccelLayout, also when it is no.
static bool nvLayoutFits(IOService *device) {
#define NV_LAYOUT(c) { #c, (unsigned)sizeof(c) }
    static const NVLayoutClass k[] = {
        NV_LAYOUT(IOGraphicsAccelerator2), NV_LAYOUT(IOAccelLegacyDisplayMachine), NV_LAYOUT(IOAccelLegacyDisplayPipe),
        NV_LAYOUT(IOAccelEventMachineFast2), NV_LAYOUT(IOAccelTask), NV_LAYOUT(IOAccelMemoryMap), NV_LAYOUT(IOAccelResource2),
        NV_LAYOUT(IOAccelSysMemory), NV_LAYOUT(IOAccelVidMemory), NV_LAYOUT(IOAccelLegacySurface), NV_LAYOUT(IOAccelGLContext2),
        NV_LAYOUT(IOAccel2DContext2), NV_LAYOUT(IOAccelCLContext2), NV_LAYOUT(IOAccelVideoContext2),
        // Not ours: the base of the object of XeGfxAGDC, which does not start with another size. Without that object
        // WindowServer finds no pipe for the framebuffer of an accelerator, so the two start together or not at all.
        { "AppleGraphicsDeviceControl", 0x110, true },
    };
#undef NV_LAYOUT
    char text[512];
    const unsigned bad = nvLayoutDiffers(k, sizeof k / sizeof *k, [](const char *name) -> unsigned {
        const OSSymbol *s = OSSymbol::withCStringNoCopy(name);
        const OSMetaClass *m = s ? OSMetaClass::getMetaClassWithName(s) : nullptr;
        if (s) s->release();
        return m ? m->getClassSize() : 0;
    }, text, sizeof text);
    if (device) device->setProperty("XeGfxAccelLayout", text);
    if (!bad) return true;
    // shortcut: this kext has run on the kernel of macOS 26.7.3 (25G342) since November, so a difference there does no harm;
    // take this out once XeGfxAccelLayout has been read on that kernel and the sizes above are its sizes.
    // The kernel's own version string: kern.osversion is empty until launchd has written it.
    const bool seen = nvHasText(version, "xnu-12377.161.15.701.48~2/");
    ALOG("this macOS has other class sizes: %s%s", text, seen ? "" : " - NOT starting, the display works without acceleration");
    return seen;
}

#ifdef NMX_XEGFX
static thread_t gAccelLockOwner;
static uint32_t gXeSystemSleeping; // Display power also drives gXfSleeping.
#endif
class NVAccel : public IOGraphicsAccelerator2 {
    OSDeclareDefaultStructors(NVAccel)
    NM_TAHOE_FWD(NVAccel)
    IOAccelNVRMCarrier *fCarriers[NV_CARRIERS] = { nullptr };
    unsigned            fCarrierNext = 0;
    unsigned            fCarrierLogged = 0;
public:
    IOBufferMemoryDescriptor *fStamps = nullptr; IORangeAllocator *fRanges[32] = {};
    void preallocResources() {
        if (!__atomic_load_n(&fStamps, __ATOMIC_ACQUIRE)) {
            IOBufferMemoryDescriptor *st = IOBufferMemoryDescriptor::inTaskWithOptions(
                kernel_task, kIODirectionInOut | kIOMemoryPhysicallyContiguous, 16384, 4096);
            if (st) {
                if (st->prepare() == kIOReturnSuccess) {
                    bzero(st->getBytesNoCopy(), 16384);
                    if (!OSCompareAndSwapPtr(nullptr, st, (void *volatile *)&fStamps)) {
                        st->complete();
                        st->release();
                    }
                } else {
                    st->release();
                }
            }
        }
        for (unsigned i = 0; i < 32; i++) {
            if (!__atomic_load_n(&fRanges[i], __ATOMIC_ACQUIRE)) {
                IORangeAllocator *ra = IORangeAllocator::withRange(1ULL << 40, 4096);
                if (ra) {
                    ra->allocateRange(0, 0x100000);
                    if (!OSCompareAndSwapPtr(nullptr, ra, (void *volatile *)&fRanges[i]))
                        ra->release();
                }
            }
        }
#ifdef NMX_XEGFX
        if (!__atomic_load_n(&gXeVaLock, __ATOMIC_ACQUIRE)) {
            IOLock *vl = IOLockAlloc();
            if (vl && !OSCompareAndSwapPtr(nullptr, vl, (void *volatile *)&gXeVaLock))
                IOLockFree(vl);
        }
#endif
    }
#ifdef NMX_XEGFX
    // gartEvent must never wait on the thread holding the accelerator lock.
    // The family calls these two right after it has taken the lock and right before it gives it back, as nvFamLock does.
    void acceleratorDidLock(char const *who, int line) APPLE_KEXT_OVERRIDE {
        __atomic_store_n(&gAccelLockOwner, current_thread(), __ATOMIC_RELAXED);
        IOGraphicsAccelerator2::acceleratorDidLock(who, line);
    }
    void acceleratorWillUnlock(char const *who, int line) APPLE_KEXT_OVERRIDE {
        IOGraphicsAccelerator2::acceleratorWillUnlock(who, line);
        __atomic_store_n(&gAccelLockOwner, (thread_t)nullptr, __ATOMIC_RELAXED);
    }
#endif
    uint64_t  getStampMemory(unsigned int *p) APPLE_KEXT_OVERRIDE {
        IOBufferMemoryDescriptor *st = __atomic_load_n(&fStamps, __ATOMIC_ACQUIRE);
        if (!st) { preallocResources(); st = __atomic_load_n(&fStamps, __ATOMIC_ACQUIRE); }
        if (p) *p = st ? 4096 : 0;
        ALOG("getStampMemory(%p) -> descriptor %p (%u stamps, 16 KB)", p, st, p ? *p : 0); return (uint64_t)st; }
    OSObject *newEventMachine() APPLE_KEXT_OVERRIDE { NVEventMachine *m = OSTypeAlloc(NVEventMachine); ALOG("newEventMachine -> %p (family inits it)", m); return m; }
    OSObject *newGPUTask(const char *who) {
        for (unsigned i = 0; i < 32; i++) if (!__atomic_load_n(&fRanges[i], __ATOMIC_ACQUIRE)) {
            preallocResources();
            break;
        }
        NVTask *t = OSTypeAlloc(NVTask); bool ok = t && t->init(this, 1, fRanges);
        ALOG("%s -> %p init=%d", who, t, ok); if (t && !ok) { t->release(); t = nullptr; } return t; }
    OSObject *createUserGPUTask() APPLE_KEXT_OVERRIDE { return newGPUTask("createUserGPUTask"); }
    void populateAccelConfig(IOAccelConfig *c) APPLE_KEXT_OVERRIDE {
        uint8_t *p = reinterpret_cast<uint8_t *>(c);
        if (!p) { ALOG("populateAccelConfig(NULL) — nothing to do"); return; }
        if (((uintptr_t)p & 0xFFF) + 0x70 > 0x1000) {
            ALOG("populateAccelConfig(%p) — 0x70 bytes would cross out of this page; REFUSING to touch it", p);
            return;
        }
        ALOG("populateAccelConfig(%p) — what the FAMILY pre-filled, before we write a byte:", p);
        for (unsigned i = 0; i < 0x70; i += 8)
            ALOG("   cfg+0x%02x = 0x%016llx", i, *(const uint64_t *)(p + i));

        *(uint64_t *)(p + 0x00) = (uint64_t)(uintptr_t)"NVIDIAAccelerator";
        *(uint32_t *)(p + 0x08) = 0x30844300u;
        *(uint32_t *)(p + 0x0c) = 15u;
        *(uint32_t *)(p + 0x18) = 8u;
        *(uint32_t *)(p + 0x30) = 0x40004000u;
        *(uint32_t *)(p + 0x34) = 0x00008000u;
        *(uint32_t *)(p + 0x38) = 0x00008000u;
        *(uint8_t  *)(p + 0x44) = 0;
        *(uint8_t  *)(p + 0x46) = 1;
        *(uint8_t  *)(p + 0x47) = 1;
        *(uint64_t *)(p + 0x48) = 0x0000001F0000000FULL;
        *(uint64_t *)(p + 0x50) = 0x7FFFFFFF0000001FULL;
        *(uint64_t *)(p + 0x58) = 0x0000000C00000000ULL;
        *(uint32_t *)(p + 0x64) = 0x4Bu;
        *(uint32_t *)(p + 0x28) = kNvMaxFB;
        ALOG("populateAccelConfig(%p) — filled: AccelCaps=15, flags=0x30844300, maxtex=16384x16384, maxfb=%u written (cfg+0x2c left %u)",
             p, kNvMaxFB, *(const uint32_t *)(p + 0x2c));
    }
    bool      configureDevice(IOPCIDevice *pci) APPLE_KEXT_OVERRIDE { ALOG("configureDevice(%p) %04x:%04x — RM owns the card (NVRM.kext); nothing to do here yet", pci, pci ? pci->configRead16(0) : 0, pci ? pci->configRead16(2) : 0); return true; }
    void      teardownDevice(IOPCIDevice *pci) APPLE_KEXT_OVERRIDE { ALOG("teardownDevice(%p)", pci); }
    OSObject *createKernelGPUTask() APPLE_KEXT_OVERRIDE { return newGPUTask("createKernelGPUTask"); }
    OSObject *newDisplayPipe() APPLE_KEXT_OVERRIDE {
        NVDisplayPipe *p = OSTypeAlloc(NVDisplayPipe);
        if (!p) { ALOG("newDisplayPipe: OSTypeAlloc FAILED - the family will store this NULL unchecked"); return NULL; }
        ALOG("newDisplayPipe -> %p", p); return p; }
    OSObject *newDisplayMachine() APPLE_KEXT_OVERRIDE { NVDisplayMachine *d = OSTypeAlloc(NVDisplayMachine);
        fDM = d;
        ALOG("newDisplayMachine -> %p", d); return d; }
    OSObject *newGLContext() APPLE_KEXT_OVERRIDE { NVGLContext *c = OSTypeAlloc(NVGLContext); ALOG("newGLContext -> %p", c); return c; }
    OSObject *newCLContext() APPLE_KEXT_OVERRIDE { NVCLContext *c = OSTypeAlloc(NVCLContext); ALOG("newCLContext -> %p", c); return c; }
    OSObject *newSurface() APPLE_KEXT_OVERRIDE { NVSurface *o = OSTypeAlloc(NVSurface); ALOG("newSurface -> %p", o); return o; }
    OSObject *new2DContext() APPLE_KEXT_OVERRIDE { NV2DContext *c = OSTypeAlloc(NV2DContext); ALOG("new2DContext -> %p", c); return c; }
    OSObject *newVideoContext() APPLE_KEXT_OVERRIDE { NVVideoContext *c = OSTypeAlloc(NVVideoContext); ALOG("newVideoContext -> %p", c); return c; }
    OSObject *newSysMemory() APPLE_KEXT_OVERRIDE { NVSysMemory *m = OSTypeAlloc(NVSysMemory); ALOGV("newSysMemory -> %p", m); return m; }
    OSObject *newVidMemory() APPLE_KEXT_OVERRIDE { NVVidMemory *m = OSTypeAlloc(NVVidMemory); ALOGV("newVidMemory -> %p", m); return m; }
    OSObject *newResource() APPLE_KEXT_OVERRIDE { NVResource *r = OSTypeAlloc(NVResource); OSAddAtomic64(1, &gCntResNew); ALOGV("newResource -> %p", r); return r; }
    OSObject *newMemoryMap() APPLE_KEXT_OVERRIDE { NVMemoryMap *m = OSTypeAlloc(NVMemoryMap); ALOG("newMemoryMap -> %p", m); return m; }

    NVDisplayMachine *fDM = nullptr;
    IOPCIDevice *fPCI = nullptr;
    // GPU core temperature: BAR0 is mapped lazily on the first tick, never in start().
    IOMemoryMap        *fTempMap    = nullptr;
    volatile UInt32    *fTempRegs   = nullptr;
    IOTimerEventSource *fTempTimer  = nullptr;
    unsigned            fIdleSamples = 0;   // consecutive samples without GPU work
    int                 fTempC      = 0;
    UInt32              fTempFails  = 0;
    bool                fTempLogged = false;
#ifdef NMX_XEGFX
    struct xf_gpu_util_state fGpuUtil = {};
    IOService *fAvdService = nullptr;
    IOService *fXeVmRes = nullptr;
    const OSSymbol *fVmStatsSym = nullptr;
    uint32_t fPublishedVramMB = 0;
    IONotifier *fSleepNotifier = nullptr;
#endif
    IONotifier *fFBNote = nullptr;
    IONotifier *fIntelNote = nullptr;
    IONotifier *fBootNote = nullptr;   // NMX_XEGFX: Apple's boot framebuffer on the iGPU
    static NVAccel *gAccel;
    static IOLock *gAccelLifeLock;
    static volatile uint32_t gAccelStopping;
    static IOLock *accelLifeLock() {
        if (!gAccelLifeLock) {
            IOLock *l = IOLockAlloc();
            if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gAccelLifeLock)) IOLockFree(l);
        }
        return gAccelLifeLock;
    }
    static NVAccel *retainLive() {
        IOLock *gl = gAccelLifeLock;
        if (!gl) return nullptr;
        IOLockLock(gl);
        NVAccel *a = (__atomic_load_n(&gAccelStopping, __ATOMIC_ACQUIRE) == 0u)
                     ? __atomic_load_n(&gAccel, __ATOMIC_ACQUIRE)
                     : nullptr;
        if (a) a->retain();
        IOLockUnlock(gl);
        return a;
    }
    static NVAccel *retainForTeardown() {
        IOLock *gl = gAccelLifeLock;
        if (!gl) return nullptr;
        IOLockLock(gl);
        NVAccel *a = __atomic_load_n(&gAccel, __ATOMIC_ACQUIRE);
        if (a) a->retain();
        IOLockUnlock(gl);
        return a;
    }
    IOService *fFB = nullptr;
    IOService *volatile fFBs[kNvMaxFB] = {};
    unsigned fFBRegistered = 0;
    IOLock *fRegLock = nullptr;
    OSObject *fMetalPlugin = nullptr;
    static bool fbPublished(void *target, void *ref, IOService *newService, IONotifier *note) {
        (void)ref; (void)note;
        NVAccel *me = (NVAccel *)target;
        if (!me || !newService ||
            __atomic_load_n(&gAccel, __ATOMIC_ACQUIRE) != me ||
            __atomic_load_n(&gAccelStopping, __ATOMIC_ACQUIRE) != 0u) return true;
        unsigned idx = 0;
        OSNumber *num = OSDynamicCast(OSNumber, newService->getProperty("IOFBDependentIndex"));
        if (num) idx = num->unsigned32BitValue();
#ifdef NMX_XEGFX
        // the Intel panel is head 4 here, the slot the NVIDIA build gives another GPU's panel (the copy path); a boot
        // framebuffer on any other device is not ours
        if (me->fPCI && newService->getProvider() != me->fPCI) {
            ALOG("%s is on another device -- not ours", newService->getName());
            return true;
        }
        // Only a dedicated HDMI framebuffer may claim slot 3.
        const bool external = newService->getProperty("XIFBHDMIOutput") == kOSBooleanTrue;
        if (external && (!num || idx != 1)) return true;
        idx = external ? 3 : 4;
#endif
        const char *what = "kept";
        if (idx >= kNvMaxFB) what = "OUT OF RANGE -- this head will get no pipe";
        else {
            newService->retain();
            if (OSCompareAndSwapPtr(nullptr, newService, (void *volatile *)&me->fFBs[idx])) OSBitOrAtomic(1u << idx, &gNvHeadsPublished);
            else if (me->fFBs[idx] == newService) { newService->release(); what = "already tracked"; }
            else { newService->release(); what = "DUPLICATE -- the first one keeps the slot"; }
        }
        newService->retain();
        if (idx == 0 && me->fFBs[0] == newService) {
            IOService *old;
            do { old = me->fFB; } while (!OSCompareAndSwapPtr(old, newService, (void *volatile *)&me->fFB));
            if (old == newService) newService->release();
            else if (old) {
                bool slotted = false;
                for (unsigned j = 0; j < kNvMaxFB; j++) if (me->fFBs[j] == old) slotted = true;
                ALOG("fFB: head 0 (%s) displaced %s, which published first (%s)", newService->getName(), old->getName(),
                     slotted ? "its extra reference returned" : "NOT slotted: keeping its reference rather than risk a reader");
                if (slotted) old->release();
            }
        // only head 0 may become the primary framebuffer: an Intel panel (index 4) publishing first became fFB (10-10 log:
        // "head 0 displaced NMIntelFB, which published first"), and on a laptop with nothing on the NVIDIA ports it stays
#ifdef NMX_XEGFX
        // over XeGfx there is no NVIDIA head 0: the Intel panel (head 4) is the primary framebuffer (N-243: register
        // and the copy path both stopped at "no framebuffer" with it only slotted)
        } else if (idx != 4 || !OSCompareAndSwapPtr(nullptr, newService, (void *volatile *)&me->fFB)) newService->release();
#else
        } else if (idx != 0 || !OSCompareAndSwapPtr(nullptr, newService, (void *volatile *)&me->fFB)) newService->release();
#endif
        unsigned before = me->fDM ? me->fDM->getFramebufferCount() : 0xFFFFFFFFu;
#ifdef NMX_XEGFX
        nvXeRefreshAllFrameTimings();
#endif
        ALOG("%s published -- display machine framebuffer count = %u (index %u %s)", newService->getName(), before, idx, what);
        if (gNvAccelArmed)
            ALOG("  index %u published AFTER the arm: it gets a pipe only when debug.nvaccelfb=3 is written again, "
                 "and WindowServer composites it only after a WindowServer restart", idx);
        else if (nvaccel_autoarm() && me->fFB) {
            IORegistryEntry *d0 = me->fFB->childFromPath("display0", gIOServicePlane);
            if (!d0) {
                ALOG("  autoarm: skipped -- display0 not attached to %s yet (WindowServer not ready)", me->fFB->getName());
            } else {
                d0->release();
                ALOG("  autoarm: primary framebuffer published before the arm; registering it now from the publish callback (boot-arg nvaccel_autoarm=1)");
                triggerFromSysctl(1);
                if (gNvAccelArmed) {
                    nvApplyAutoIop();
                    nvApplyAutoMarks();
                    if (!gNvScanout) triggerFromSysctl(3);
                } else
                    ALOG("  autoarm: registration did not arm (display machine not ready?); a later publication retries");
            }
        }
        else
            ALOG("  to register it:  sudo sysctl -w debug.nvaccelfb=1   (2 = re-run the family's own sweep)");
        return true;
    }
    // Headless GPU (laptops whose panel and outputs are all on the Intel or AMD GPU: issues #76, #106). NVKMS finds no
    // display, so no NVRMFB head ever publishes and the withheld MetalPluginName was never restored: Metal never offered
    // the card, although NVRM and NVK run it fine (#106: vkCreateInstance enumerates the GTX 1660 Ti). Apple's own
    // two-GPU MacBook Pros work this way: the integrated GPU drives every display and WindowServer, and the discrete GPU
    // is a second Metal device that apps choose and macOS copies their frames from. So when no head has published by the
    // deadline, the plugin name goes back on WITHOUT arming: apps get the NVIDIA device, and WindowServer (allow-listed
    // "!WindowServer" = only when armed) keeps the GPU that owns the display. Nothing here touches a display pipe or a
    // mode change. Boot-arg -nvaccelnoheadless keeps the old behaviour.
    // The check runs every few seconds rather than once at the deadline: on a laptop whose screen is on the other GPU,
    // NVKMS has listed this card's connectors, with none connected, about 7 s after start, and every app opened before
    // the plugin name comes back never sees the NVIDIA device (Ampere and Turing laptops reported "Metal device: no" at
    // first login while the name came back at 60 s). So the name goes back as soon as both are true: NVKMS reports no
    // display on any of this card's connectors, and another GPU's framebuffer already shows the desktop. A desktop whose
    // monitor is slow to wake has no other GPU's framebuffer and still waits for the deadline.
    static constexpr uint32_t kHeadlessDeadlineSec = 60;   // chosen: NVRMFB heads publish within ~20 s of start (#76 log)
    static constexpr uint32_t kHeadlessPollSec = 2;        // chosen: a small fraction of the ~7 s NVKMS takes to enumerate
    struct thread_call *fHeadlessCall = nullptr;
    uint32_t fHeadlessWaited = 0;
    // true when NVKMS enumerated this card's connectors (NVRMFB writes connected-displays on each display nub it
    // enumerates) and found a display on none of them
    static bool headlessNoDisplayHere() {
        bool seen = false, none = true;
        if (OSDictionary *m = serviceMatching("NVRMDisplay")) {
            if (OSIterator *it = getMatchingServices(m)) {
                while (OSObject *o = it->getNextObject()) {
                    IOService *s = OSDynamicCast(IOService, o);
                    OSNumber *cd = s ? OSDynamicCast(OSNumber, s->getProperty("connected-displays")) : nullptr;
                    if (!cd) continue;
                    seen = true;
                    if (cd->unsigned32BitValue() > 0) none = false;
                }
                it->release();
            }
            m->release();
        }
        return seen && none;
    }
    // the first framebuffer that is not one of this driver's heads; *other is set when it sits on another vendor's GPU
    static void headlessDisplayOwner(char *owner, size_t len, bool *other) {
        *other = false;
        OSDictionary *m = serviceMatching("IOFramebuffer");
        if (!m) return;
        OSIterator *it = getMatchingServices(m);
        m->release();
        if (!it) return;
        while (OSObject *o = it->getNextObject()) {
            IOService *s = OSDynamicCast(IOService, o);
            if (!s || s->metaCast("NVRMNVDAFramebuffer")) continue;
            strlcpy(owner, s->getMetaClass()->getClassName(), len);
            // the Intel panel driver publishes as a head of this accelerator, so it is not another GPU's desktop here
            if (s->metaCast("NMIntelFB")) break;
            IORegistryEntry *e = s->getProvider();
            for (int up = 0; e && up < 8 && !e->metaCast("IOPCIDevice"); up++) e = e->getParentEntry(gIOServicePlane);
            OSData *v = e ? OSDynamicCast(OSData, e->getProperty("vendor-id")) : nullptr;
            if (v && v->getLength() >= 2) {
                const uint8_t *b = (const uint8_t *)v->getBytesNoCopy();
                *other = (uint16_t)(b[0] | (b[1] << 8)) != 0x10de;
            }
            break;
        }
        it->release();
    }
    void armHeadlessCheck() {
        int off = 0;
        if (PE_parse_boot_argn("-nvaccelnoheadless", &off, sizeof off)) { ALOG("headless check: off (-nvaccelnoheadless)"); return; }
        fHeadlessCall = thread_call_allocate(&NVAccel::headlessCheck, this);
        if (!fHeadlessCall) { ALOG("headless check: thread_call_allocate FAILED -- a GPU with no display stays hidden from Metal"); return; }
        fHeadlessWaited = 0;
        uint64_t when = 0;
        clock_interval_to_deadline(kHeadlessPollSec, kSecondScale, &when);
        thread_call_enter_delayed(fHeadlessCall, when);
        ALOG("headless check: armed, every %u s for up to %u s", kHeadlessPollSec, kHeadlessDeadlineSec);
    }
    static void headlessCheck(void *p0, void *) {
        NVAccel *me = (NVAccel *)p0;
        NVAccel *live = retainLive();
        if (!me || live != me) { if (live) live->release(); return; }
        if (me->fRegLock) IOLockLock(me->fRegLock);
        const char *why = me->fFB ? "a display head published" : !me->fMetalPlugin ? "no plugin name to restore"
                        : me->getProperty("MetalPluginName") ? "the plugin name is already back" : nullptr;
        me->fHeadlessWaited += kHeadlessPollSec;
        if (why) {
            ALOG("headless check: not headless (%s) -- nothing to do", why);
        } else {
            // name the GPU that owns the display, so a log says which driver WindowServer is on
            char owner[64] = "none found";
            bool other = false;
            headlessDisplayOwner(owner, sizeof owner, &other);
            const bool early = other && headlessNoDisplayHere();
            if (!early && me->fHeadlessWaited < kHeadlessDeadlineSec) {
                uint64_t when = 0;
                clock_interval_to_deadline(kHeadlessPollSec, kSecondScale, &when);
                thread_call_enter_delayed(me->fHeadlessCall, when);
                if (me->fRegLock) IOLockUnlock(me->fRegLock);
                live->release();
                return;
            }
            // 2.5.3 field logs (desktops whose only GPU is this card): no head by the deadline and no other GPU showing the
            // desktop. With the name back, CoreDisplay asked this GPU's Metal plugin for WindowServer's device, the plugin
            // refuses WindowServer on a headless GPU, and WindowServer aborted at start ("Failed to create MetalDevice")
            // every ten seconds. With no other GPU there is no display to hand frames to, so the name stays withheld:
            // WindowServer runs unaccelerated on the firmware framebuffer and the desktop comes up, as before the check.
            if (!other && strcmp(owner, "NMIntelFB") != 0) {
                ALOG("headless check: no NVIDIA display head after %u s and no other GPU shows the desktop (%s) -- "
                     "MetalPluginName stays withheld so WindowServer starts on the firmware framebuffer",
                     me->fHeadlessWaited, owner);
                if (me->fRegLock) IOLockUnlock(me->fRegLock);
                live->release();
                return;
            }
            me->setProperty("MetalPluginName", me->fMetalPlugin);
            me->setProperty("NVAccelHeadless", kOSBooleanTrue);
            gNvHeadless = 1;
            ALOG("headless check: %s after %u s -- MetalPluginName restored WITHOUT arming: apps get "
                 "the NVIDIA Metal device, WindowServer stays on the display's GPU (%s)",
                 early ? "no display on any NVIDIA connector and another GPU shows the desktop" : "no NVIDIA display head, another GPU shows the desktop",
                 me->fHeadlessWaited, owner);
            // Not a good start for the boot guard: a card whose connectors carry no display clears the guard in the
            // framebuffer's own enumeration (nvrm-fb.cpp), with the connector list as evidence. Reaching this deadline
            // without that means the framebuffer never enumerated at all, which is a failure the guard must keep counting.
        }
        if (me->fRegLock) IOLockUnlock(me->fRegLock);
        live->release();
    }
#ifdef NMX_XEGFX
    // 25G342: getAttributeExt(mirr) assumes an initialized IOFBController.
    static bool controllerReady(IOService *service) {
        auto fb=OSDynamicCast(IOFramebuffer,service);
        return fb && fb->getWorkLoop();
    }
    bool canNotify(unsigned count) {
        if(count!=1 && count!=2)return false;
        if(gNvHeadsPiped!=((1u<<4) | (count==2 ? 1u<<3 : 0u)))return false;
        return controllerReady(fFBs[4]) && (count==1 || controllerReady(fFBs[3]));
    }
#endif
    bool deliverModeChange() {
        if (!fDM) return false;
#ifdef NMX_XEGFX
        if(!canNotify(fDM->getFramebufferCount())){
            ALOG("deferring mode change: incomplete framebuffer controllers");
            return false;
        }
#endif
        uint8_t *dm = (uint8_t *)fDM;
        ALOG("  delivering display_mode_will_change/did_change (nest %u, pipes %u)",
             *(const volatile uint32_t *)(dm + 0x10c), *(const volatile uint32_t *)(dm + 0x108));
        fDM->display_mode_will_change(0);
        fDM->display_mode_did_change(0);
        reportPipeGates("after deliverModeChange");
        return true;
    }
    void reportPipeGates(const char *when) {
        uint8_t accelFlags = *(const volatile uint8_t *)((const uint8_t *)this + 0xc78);
        ALOG("  GATES %s: accel+0xc78 = 0x%02x (enabled bit 0x2 %s)",
             when, accelFlags, (accelFlags & 0x2) ? "SET" : "CLEAR <- kIOReturnNotReady");
        if (!fDM) return;
        uint8_t *dm = (uint8_t *)fDM;
        uint32_t n = *(const volatile uint32_t *)(dm + 0x108);
        if (n > 8) { ALOG("  GATES %s: implausible pipe count %u -- not walking it", when, n); return; }
        for (uint32_t i = 0; i < n; i++) {
            uint8_t *p = *(uint8_t **)(dm + 0x88 + 8 * i);
            if (!p) { ALOG("  GATES %s: pipe %u is NULL", when, i); continue; }
            ALOG("  GATES %s: pipe %u active(+0x298) = %u, wsaaDefer(+0x282) = %u",
                 when, i, *(const volatile uint8_t *)(p + 0x298), *(const volatile uint8_t *)(p + 0x282));
        }
    }
    unsigned registerPendingLocked(const char *why) {
        unsigned added = 0;
#ifdef NMX_XEGFX
        // Panel must acquire its pipe first, even when HDMI publishes first.
        const unsigned xeOrder[] = {4, 3};
        for (unsigned i : xeOrder) {
            if (i == 3 && !(gNvHeadsPiped & (1u << 4))) break;
#else
        for (unsigned i = 0; i < kNvMaxFB; i++) {
#endif
            IOService *fb = fFBs[i];
            if (!fb) {
#ifndef NMX_XEGFX
                // The Intel panel (index 4, NMIntelFB) does not wait for NVIDIA heads that never publish: a machine with one
                // monitor publishes only head 0, and the walk stopped there, so the Intel head got no pipe (measured 10-10,
                // published 0x11 registered 0x1). Pipes are found by their framebuffer pointer, not their number.
                if (gNvIgpu && i < 4 && ((gNvHeadsPublished >> 4) & 1)) { i = 3; continue; }
                if (gNvHeadsPublished >> i)
                    ALOG("  %s: index %u has not published (published 0x%x): stopping, so no head above it gets a pipe "
                         "this walk", why, i, gNvHeadsPublished);
#endif
                break;
            }
            if (fFBRegistered & (1u << i)) continue;
            if (i == 4 && !gNvIgpu) break;   // the Intel panel waits for debug.nvaccel_igpu=1
#ifdef NMX_XEGFX
            if(!controllerReady(fb))break;
            // Register persistent singleton HDMI FB at boot even if offline so DisplayPipe 1 exists
            // before hotplug without restarting WindowServer; keep 25G342 controllerReady guards!
            if(i==3 && !controllerReady(fFBs[4]))break;
#endif
            unsigned b = fDM->getFramebufferCount();
            ALOG("  %s: calling found_framebuffer(%s index %u) -- count before %u", why, fb->getName(), i, b);
            fDM->found_framebuffer((IOFramebuffer *)fb);
            unsigned c = fDM->getFramebufferCount();
            fFBRegistered |= 1u << i;
            gNvHeadsRegistered = fFBRegistered;
            if (c != b + 1) {
                ALOG("  %s: index %u -- count went %u -> %u; the family did not add it (already known, or the cap "
                     "accel+0xcb0 = %u refused it). Stopping here so no later head takes this one's pipe number.",
                     why, i, b, c, *(const volatile uint32_t *)((const uint8_t *)this + 0xcb0));
                break;
            }
            uint8_t *dm = (uint8_t *)fDM;
            void *pipe = (b < 16) ? *(void *const volatile *)(dm + 0x88 + 8 * b) : nullptr;
            if (!pipe) {
                *(volatile uint32_t *)(dm + 0x108) = b;
                ALOG("  %s: index %u -- the family stored a NULL pipe in slot %u (0xe3b5, unchecked) and counted it; "
                     "count put back %u -> %u so no broadcast dereferences it (0xe320). This head gets no pipe this boot.",
                     why, i, b, c, fDM->getFramebufferCount());
                break;
            }
            IOService *pfb = *(IOService *const volatile *)((const uint8_t *)pipe + 0x98);
            if (pfb != fb) {
                ALOG("  %s: index %u -- pipe %u (%p) drives %p, not %s %p; keeping the pipe (it is real), stopping "
                     "the walk so no later head's pipe number is off by this one", why, i, b, pipe, pfb, fb->getName(), fb);
                break;
            }
            ALOG("  %s: index %u -> pipe %u (%p), count %u", why, i, b, pipe, c);
            gNvHeadsPiped |= 1u << i;
            added++;
        }
        return added;
    }
    void onCountGrewLocked() {
        if(!deliverModeChange())return;
        const bool hadGl = (getProperty("IOGLBundleName") != nullptr);
        if (!hadGl) {
            if (!setProperty("IOGLBundleName", "AppleMetalOpenGLRenderer")) {
                ALOG("  IOGLBundleName setProperty FAILED -- leaving accelerator unarmed");
                return;
            }
            ALOG("  IOGLBundleName=AppleMetalOpenGLRenderer -- NEW GL processes get a hardware renderer over Metal");
        }
        bool publishedMetal = false;
#ifdef NMX_XEGFX
        if (!getProperty("MetalPluginName")) {
            if (!setProperty("MetalPluginName", "NVMTLDriver")) {
                if (!hadGl) removeProperty("IOGLBundleName");
                ALOG("  MetalPluginName setProperty FAILED -- rolled back IOGLBundleName, leaving accelerator unarmed");
                return;
            }
            publishedMetal = true;
            ALOG("  MetalPluginName=NVMTLDriver published -- firing registerService() for Metal listeners");
        }
#else
        if (fMetalPlugin && !getProperty("MetalPluginName")) {
            if (!setProperty("MetalPluginName", fMetalPlugin)) {
                if (!hadGl) removeProperty("IOGLBundleName");
                ALOG("  MetalPluginName setProperty FAILED -- rolled back IOGLBundleName, leaving accelerator unarmed");
                return;
            }
            publishedMetal = true;
            ALOG("  MetalPluginName restored -- a NEW process that asks Metal for this accelerator "
                 "can now load the plugin (already-running ones will not)");
        }
#endif
        gNvAccelArmed = 1;
        if (publishedMetal)
            registerService();
        ALOG("  debug.nvaccelfb now reads 1 -- armed-only Metal clients may have a device THIS BOOT ONLY "
             "(heads published 0x%x, registered 0x%x, piped 0x%x)", gNvHeadsPublished, gNvHeadsRegistered, gNvHeadsPiped);
    }
    void registerFramebuffer(int how) {
        if (fRegLock) IOLockLock(fRegLock);
        registerFramebufferLocked(how);
        if (fRegLock) IOLockUnlock(fRegLock);
    }
    bool registerFramebufferLocked(int how) {
        if (!fDM) { ALOG("registerFramebuffer(%d): no display machine", how); return false; }
        if (!fFB) { ALOG("registerFramebuffer(%d): no framebuffer has published yet", how); return false; }
        unsigned before = fDM->getFramebufferCount();
        ALOG("registerFramebuffer(%d): framebuffer count before = %u", how, before);
#ifdef NMX_XEGFX
        // A family sweep would bypass the controller check.
        if(how==2)how=1;
#endif
        if (how == 2) {
            if (before != 0) ALOG("  already %u -- refusing to re-run the family's sweep", before);
            else { ALOG("  re-running IOAccelDisplayMachine::start(pci) -- the family's own sweep"); fDM->start(fPCI); }
        } else {
            registerPendingLocked("sysctl");
        }
        unsigned after = fDM->getFramebufferCount();
        ALOG("  framebuffer count after = %u", after);
        if (after > before || (after && !gNvAccelArmed)) { onCountGrewLocked(); return gNvAccelArmed!=0; }
        return false;
    }
    const OSSymbol *fSymAlloc = nullptr, *fSymFree = nullptr;
    IOReturn askFramebufferForVram(struct NVRMVramRequest *r, bool alloc) {
#ifdef NMX_XEGFX
        // the Intel GPU has no VRAM: "vidmem" is wired system memory with a CPU mapping. phys is a made-up, never
        // reused address that only names the allocation (the family wants one); nothing maps it, see the aperture
        if (alloc) {
            IOBufferMemoryDescriptor *b = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task,
                kIODirectionInOut | kIOMemoryKernelUserShared, r->size, 4096);
            if (!b) return kIOReturnNoMemory;
            if (b->prepare() != kIOReturnSuccess) { b->release(); return kIOReturnNoMemory; }
            r->handle = b; r->kva = b->getBytesNoCopy(); r->actualSize = b->getLength();
            r->phys = OSAddAtomic64((SInt64)((r->actualSize + 0x1fffff) & ~0x1fffffull), &gXeFakePhys);
            return kIOReturnSuccess;
        }
        if (IOBufferMemoryDescriptor *b = OSDynamicCast(IOBufferMemoryDescriptor, (OSObject *)r->handle)) {
            b->complete(); b->release();
        }
        return kIOReturnSuccess;
#endif
        if (!fFB) return kIOReturnNotAttached;
        if (!fSymAlloc) fSymAlloc = OSSymbol::withCStringNoCopy(NVRM_VRAM_FN_ALLOC);
        if (!fSymFree)  fSymFree  = OSSymbol::withCStringNoCopy(NVRM_VRAM_FN_FREE);
        const OSSymbol *fn = alloc ? fSymAlloc : fSymFree;
        if (!fn) return kIOReturnNoMemory;
        return fFB->callPlatformFunction(fn, false, r, nullptr, nullptr, nullptr);
    }
    IOReturn askFramebufferForScanout(struct NVRMVramRequest *r, IOService *fb = nullptr) {
        if (!fb) fb = fFB;
        if (!fb) return kIOReturnNotAttached;
        if (!fSymScanout) fSymScanout = OSSymbol::withCStringNoCopy(NVRM_VRAM_FN_SCANOUT);
        IOReturn ret = fb->callPlatformFunction(fSymScanout, false, r, nullptr, nullptr, nullptr);
#ifdef NMX_XEGFX
        // Apple's boot framebuffer on our iGPU does not speak the VRAM ABI: describe its scan-out from its own aperture
        // and current mode, a CPU mapping only, so frames take the copy path (NMIntelFB at boot left the panel on text)
        if (ret != kIOReturnSuccess && fb == fFBs[4])
            if (IOFramebuffer *ifb = OSDynamicCast(IOFramebuffer, fb)) ret = describeBootFramebuffer(ifb, r);
#endif
        return ret;
    }
#ifdef NMX_XEGFX
    IOMemoryMap *fBootFBMap = nullptr;
    IOPhysicalAddress fBootFBPhys = 0;
    // asked on every copied frame: filled once, then served from here. Each ask used to call into IONDRV outside its
    // gate ("_doStatus not gated"); the desktop ran two hours on the Intel GPU and then one CPU stopped answering
    // right after such a call (N-258, panic 00:17). The boot mode never changes under us.
    struct NVRMVramRequest fBootDesc = {};
    bool fBootDescOK = false;
    IOReturn describeBootFramebuffer(IOFramebuffer *ifb, struct NVRMVramRequest *r) {
        if (fBootDescOK) {
            r->kva = fBootDesc.kva; r->phys = fBootDesc.phys; r->width = fBootDesc.width; r->height = fBootDesc.height;
            r->pitch = fBootDesc.pitch; r->actualSize = fBootDesc.actualSize; r->size = fBootDesc.size;
            return kIOReturnSuccess;
        }
        IODisplayModeID mode = 0; IOIndex depth = 0; IOPixelInformation pi = {};
        if (ifb->getCurrentDisplayMode(&mode, &depth) != kIOReturnSuccess) {
            ALOG("boot framebuffer %s: no current mode", ifb->getName());
            return kIOReturnNotReady;
        }
        if ((int32_t)mode < 0) { mode = 100; depth = 0; }
        if (ifb->getPixelInformation(mode, depth, kIOFBSystemAperture, &pi) != kIOReturnSuccess) {
            ALOG("boot framebuffer %s: no pixel information for mode %d", ifb->getName(), (int)mode);
            return kIOReturnNotReady;
        }
        if (!fBootFBMap) {
            IODeviceMemory *mem = ifb->getApertureRange(kIOFBSystemAperture);
            if (!mem) { ALOG("boot framebuffer %s: no system aperture", ifb->getName()); return kIOReturnNoMemory; }
            fBootFBPhys = mem->getPhysicalAddress();
            fBootFBMap = mem->map(kIOMapWriteCombineCache);
            mem->release();
            if (!fBootFBMap) { ALOG("boot framebuffer %s: aperture map failed", ifb->getName()); return kIOReturnNoMemory; }
        }
        r->kva = (void *)fBootFBMap->getVirtualAddress();
        // the aperture's real address: the family wants a scanout resource on the pipe before it marks it active and
        // sends transactions (N-253: phys 0 = CPU-only, no resource, pipe never active, no frames)
        r->phys = fBootFBPhys;
        r->width = pi.activeWidth; r->height = pi.activeHeight; r->pitch = pi.bytesPerRow;
        r->actualSize = fBootFBMap->getLength(); r->size = r->actualSize;
        ALOG("boot framebuffer %s: %u x %u pitch %u, %llu bytes at %p (CPU copy target)", ifb->getName(), r->width,
             r->height, r->pitch, (unsigned long long)r->actualSize, r->kva);
        fBootDesc.kva = r->kva; fBootDesc.phys = r->phys; fBootDesc.width = r->width; fBootDesc.height = r->height;
        fBootDesc.pitch = r->pitch; fBootDesc.actualSize = r->actualSize; fBootDesc.size = r->size;
        fBootDescOK = r->kva && r->pitch && r->height;
        return kIOReturnSuccess;
    }
#endif
    const OSSymbol *fSymScanout = nullptr;
#ifdef NMX_XEGFX
    const OSSymbol *fSymHdmiFlip = nullptr;
    void free() APPLE_KEXT_OVERRIDE {
        OSSafeReleaseNULL(fSymHdmiFlip);
        IOGraphicsAccelerator2::free();
    }
    bool ensureHdmiFlipSym() {
        if (!fSymHdmiFlip) {
            const OSSymbol *sym = OSSymbol::withCStringNoCopy(NVRM_VRAM_FN_HDMI_FLIP);
            if (sym && !OSCompareAndSwapPtr(nullptr, (void *)sym, (void *volatile *)&fSymHdmiFlip))
                sym->release();
        }
        return fSymHdmiFlip != nullptr;
    }
    IOReturn flipHdmiScanout(struct NVRMVramRequest *r, IOService *fb) {
        if (!fb || !r) return kIOReturnBadArgument;
        if (!ensureHdmiFlipSym()) return kIOReturnNoMemory;
        return fb->callPlatformFunction(fSymHdmiFlip, false, r, nullptr, nullptr, nullptr);
    }
#endif
    IOService *pipeFramebuffer(const void *pipe, unsigned *idx) {
        if (!pipe) return nullptr;
        IOService *fb = *(IOService *const volatile *)((const uint8_t *)pipe + 0x98);
        if (!fb) return nullptr;
        for (unsigned i = 0; i < kNvMaxFB; i++)
            if (fFBs[i] == fb) { if (idx) *idx = i; return fb; }
        return nullptr;
    }
    IOService *fNVRM = nullptr;
    IOReturn newUserClient(task_t owningTask, void *securityID, UInt32 type,
                           IOUserClient **handler) APPLE_KEXT_OVERRIDE {
#ifdef NMX_XEGFX
        if (type == 0x58474452u) {   // 'XGDR'
            IOService *carrier = nullptr;
            for (unsigned i = 0; i < NV_CARRIERS && !carrier; i++)
                carrier = fCarriers[(fCarrierNext + i) % NV_CARRIERS];
            fCarrierNext++;
            IOAccelXeGfxDRMClient *uc = OSTypeAlloc(IOAccelXeGfxDRMClient);
            if (!uc || !carrier || !uc->initWithTask(owningTask, securityID, type)) { if (uc) uc->release(); return kIOReturnNoResources; }
            if (!uc->attach(carrier)) { uc->release(); return kIOReturnInternalError; }
            if (!uc->start(carrier)) { uc->detach(carrier); uc->release(); return kIOReturnInternalError; }
            if (fUcLogged < 40) { fUcLogged++; ALOG("newUserClient('XGDR') -> DRM ioctl client for pid %d", proc_selfpid()); }
            *handler = uc;
            return kIOReturnSuccess;
        }
#endif
        if (type == NV_GPU_ACCOUNTING_CLIENT) {
            if (!handler) return kIOReturnBadArgument;
            *handler = nullptr;
            NVGPUAccountingClient *client = OSTypeAlloc(NVGPUAccountingClient);
            if (!client) return kIOReturnNoMemory;
            if (!client->initWithTask(owningTask, securityID, type, nullptr)) {
                client->release(); return kIOReturnNoResources;
            }
            if (!client->attach(this)) { client->release(); return kIOReturnNoResources; }
            if (!client->start(this)) {
                client->detach(this); client->release(); return kIOReturnNoResources;
            }
            *handler = client;
            return kIOReturnSuccess;
        }
        if ((type & 0xFFFF0000u) != 0x4E560000u) {
            IOReturn fr = IOGraphicsAccelerator2::newUserClient(owningTask, securityID, type, handler);
            if (fUcLogged < 40) { fUcLogged++;
                ALOG("newUserClient(type %u / 0x%x) -> family returned 0x%x, client %s",
                     (unsigned)type, (unsigned)type, (unsigned)fr,
                     (handler && *handler) ? (*handler)->getMetaClass()->getClassName() : "(none)"); }
            return fr;
        }
#ifdef NMX_ACCEL
        // NVIDIA RM clients are NVK's; RADV and ANV talk to NMXGPU's DRM device nodes instead
        ALOG("newUserClient(0x%x): an NVIDIA RM client type on an AMD/Intel accelerator -- refused", type);
        return kIOReturnUnsupported;
#endif

        if (!fNVRM) {
            OSDictionary *m = serviceMatching("NVRM");
            if (m) {
                fNVRM = waitForMatchingService(m, 100ULL * 1000 * 1000);
                m->release();
            }
        }
        if (!fNVRM) { ALOG("newUserClient(0x%x): no NVRM service", type); return kIOReturnNotAttached; }

        const OSSymbol *fnSym = OSSymbol::withCStringNoCopy("nvNewAccelClient");
        if (!fnSym) return kIOReturnNoMemory;
        IOUserClient *uc = nullptr;
        IOReturn r = fNVRM->callPlatformFunction(fnSym, false, (void *)owningTask,
                                                 (void *)(uintptr_t)(type & 0xFFFFu), &uc, nullptr);
        fnSym->release();
        if (r != kIOReturnSuccess || !uc) { ALOG("newUserClient(0x%x): NVRM refused (0x%x)", type, r); return r ? r : kIOReturnNoResources; }

        IOService *carrier = nullptr;
        for (unsigned i = 0; i < NV_CARRIERS && !carrier; i++)
            carrier = fCarriers[(fCarrierNext + i) % NV_CARRIERS];
        fCarrierNext++;
        if (!carrier) {
            ALOG("newUserClient(0x%x): NO CARRIER available -- refusing rather than attaching to the "
                 "accelerator, which sleeps at ~1019 children", type);
            uc->release(); return kIOReturnNoResources;
        }
        if (!uc->attach(carrier))  { ALOG("newUserClient(0x%x): attach failed", type); uc->release(); return kIOReturnInternalError; }
        if (!uc->start(carrier))   { ALOG("newUserClient(0x%x): start failed", type); uc->detach(carrier); uc->release(); return kIOReturnInternalError; }
        ALOG("newUserClient(0x%x) -> %s on the ACCELERATOR (rm type %u)", type, uc->getMetaClass()->getClassName(), type & 0xFFFFu);
        *handler = uc;
        return kIOReturnSuccess;
    }
    void disarmLocked() {
        const bool wasArmed = (gNvAccelArmed != 0) || (gNvScanout != 0)
                           || (getProperty("MetalPluginName") != nullptr)
                           || (getProperty("IOGLBundleName") != nullptr);
        gNvAccelArmed = 0;
        gNvScanout = 0;
        removeProperty("MetalPluginName");
        removeProperty("IOGLBundleName");
        ALOG("sysctl debug.nvaccelfb=0: disarmed (%s) -- MetalPluginName & IOGLBundleName removed",
             wasArmed ? "was armed" : "already disarmed");
    }
    void disarmFromSysctl() {
        if (fRegLock) IOLockLock(fRegLock);
        disarmLocked();
        if (fRegLock) IOLockUnlock(fRegLock);
    }
    static int triggerFromSysctl(int how) {
        NVAccel *a = retainLive();
        if (!a) { ALOG("sysctl debug.nvaccelfb=%d but no NVAccel is running", how); return ENXIO; }
        if (!a->fRegLock) { ALOG("sysctl debug.nvaccelfb=%d refused (no registration lock)", how); a->release(); return ENOMEM; }
        if (how == 0) {
            a->disarmFromSysctl();
            a->release();
            return 0;
        }
        if (how < 0) {
            ALOG("sysctl debug.nvaccelfb=%d ignored (invalid value)", how);
            a->release();
            return EINVAL;
        }
        if (how >= 3) {
            ALOG("  level %d: registering any published head that has no pipe yet", how);
            if (a->fRegLock) IOLockLock(a->fRegLock);
            if (how >= 4) gNvAperture = 1;
            gNvScanout = 1;
            if (a->registerFramebufferLocked(1))
                ALOG("sysctl debug.nvaccelfb=%d: scanout-backed display pipe ENABLED; the registration just delivered the mode "
                     "change -- not delivering it twice", how);
            else {
                ALOG("sysctl debug.nvaccelfb=%d: scanout-backed display pipe ENABLED, re-delivering the mode change", how);
                a->deliverModeChange();
            }
            if (a->fRegLock) IOLockUnlock(a->fRegLock);
            a->release();
            return 0;
        }
        a->registerFramebuffer(how);
        a->release();
        return 0;
    }
    static void enableFromHook(const char *why) {
        NVAccel *a = retainLive();
        if (!a) return;
        a->enableAccelerator();
        a->fEnableCount++;
        ALOG("enableAccelerator() from %s (call #%u)", why, a->fEnableCount);
        a->setProperty("NVAccelEnabledFrom", why);
        a->setProperty("NVAccelEnableCount", a->fEnableCount, 32);
        a->release();
    }
    unsigned fEnableCount = 0;
    unsigned fUcLogged = 0;
    virtual IOService *probe(IOService *provider, SInt32 *score) APPLE_KEXT_OVERRIDE {
        ALOG("probe(%s) score %d", provider ? provider->getName() : "?", score ? (int)*score : 0);
        if (IOPCIDevice *pci = OSDynamicCast(IOPCIDevice, provider)) {
            const unsigned cls = pci->configRead8(0x0B), sub = pci->configRead8(0x0A);
            const unsigned ven = pci->configRead16(0x00), dev = pci->configRead16(0x02);
#ifdef NMX_ACCEL
            static const char *const kind = "AMD/Intel";
            if (cls != 0x03 || (ven != 0x1002 && ven != 0x8086)) {
#else
            static const char *const kind = "NVIDIA";
            if (cls != 0x03 || (sub != 0x00 && sub != 0x02) || ven != 0x10de || dev < 0x0020) {
#endif
                ALOG("%04x:%04x class %02x.%02x is not an %s display device we support - not claiming",
                     ven, dev, cls, sub, kind);
                return NULL;
            }
            ALOG("%s display device %04x:%04x class %02x.%02x - claiming", kind, ven, dev, cls, sub);
        }
        return IOGraphicsAccelerator2::probe(provider, score);
    }
    virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE {
        { if (nvrm_driver_off()) return false; }
        if (!nvLayoutFits(provider)) return false;
#ifdef NMX_ACCEL
        // NMXGPU decides which AMD/Intel GPUs are driven (nmxamd=1 / nmxintel=1 / nullmoth-gpu); this accelerator only
        // starts on a device it has claimed, so a GPU macOS drives itself never gets a second accelerator
        // No waiting here: NMXGPU attaches from a thread once the disks with its firmware are mounted, and mounting waits
        // for matching to settle - a start() that blocked matching for the claim would hold the boot at the logo. NMXGPU
        // re-runs matching on the device (registerService) after it sets nmxgpu-claimed, which offers it here again.
        if (IOPCIDevice *pci = OSDynamicCast(IOPCIDevice, provider)) {
            if (pci->getProperty("nmxgpu-claimed") != kOSBooleanTrue) {
                ALOG("NMXGPU has not claimed %04x:%04x yet - not starting now; offered again when it does",
                     pci->configRead16(0x00), pci->configRead16(0x02));
                return false;
            }
            ALOG("NMXGPU drives %04x:%04x - starting", pci->configRead16(0x00), pci->configRead16(0x02));
        }
#else
        uint32_t gate = 0;
        if (!PE_parse_boot_argn("nvaccel", &gate, sizeof gate) || !gate) { ALOG("boot-arg nvaccel=1 absent: NOT starting (boot-loop guard)"); return false; }
        if (IOPCIDevice *pci = OSDynamicCast(IOPCIDevice, provider)) {
            unsigned waited = 0;
            while (pci->getProperty("nvrm-claimed") != kOSBooleanTrue && waited < 300) { IOSleep(100); waited++; }
            if (pci->getProperty("nvrm-claimed") != kOSBooleanTrue) {
                ALOG("NVRM never claimed %04x:%04x in 30 s - NOT starting the accelerator on a GPU with no RM",
                     pci->configRead16(0x00), pci->configRead16(0x02));
                return false;
            }
            ALOG("NVRM owns %04x:%04x (waited %u ms) - starting", pci->configRead16(0x00), pci->configRead16(0x02), waited * 100);
        }
#endif
        preallocResources();
        ALOG("start(%s): calling IOGraphicsAccelerator2::start — the family's own bring-up", provider ? provider->getName() : "?");
        bool r = IOGraphicsAccelerator2::start(provider);
        ALOG("IOGraphicsAccelerator2::start -> %d", r);
        if (r) {
            setProperty(NV_GPU_ACCOUNTING_PROPERTY, (unsigned long long)NV_GPU_ACCOUNTING_VERSION, 32);
            // Tells the Metal plugin that NVResource::pageoff waits for a surface WindowServer's GPU is still writing
            // (nvSurfWaitReady). Only then does the plugin mark WindowServer's surfaces newest in VRAM at commit; with an
            // accelerator that does not wait, that mark would let a CPU lock or a copied present read a surface before
            // its pixels landed, so the plugin keeps marking them after the GPU finishes.
            setProperty("NVAccelSurfaceWait", 1ULL, 32);
#ifdef NMX_XEGFX
            setProperty("NVAccelFramePeriodUs", 11111ULL, 32);
#endif
            // Properties an Apple accelerator publishes that programs read when they walk the registry for the GPU in use
            // (game engines list IOAccelerator services to pick the primary GPU, and the OpenGL renderer id ties a
            // display GPU to a CGL renderer). Only added when nothing else has set them.
            if (!getProperty("IOAccelRevision")) setProperty("IOAccelRevision", 2ULL, 32);
            if (!getProperty("IOVARendererID")) setProperty("IOVARendererID", 0x01020000ULL, 32);
#ifdef NMX_XEGFX
            fPCI = OSDynamicCast(IOPCIDevice, provider);
            xf_gpu_util_init(&fGpuUtil);
            publishGpuUtilization(0);
            publishVideoCapabilities();
            if (getProperty("MetalPluginName")) {
                removeProperty("MetalPluginName");
                ALOG("MetalPluginName withheld before registerService() -- nothing will load the Metal plugin until "
                     "`sysctl -w debug.nvaccelfb=1` puts it back, and a reboot takes it away again");
            }
            removeProperty("IOGLBundleName");
            registerService();
            ALOG("registerService() called (MetalPluginName withheld until debug.nvaccelfb=1)");
#else
            registerService(); ALOG("registerService() called — Metal can now find MetalPluginName=%s", "NVMTLDriver");
#endif
            if (IOLock *gl = accelLifeLock()) {
                IOLockLock(gl);
                __atomic_store_n(&gAccelStopping, 0u, __ATOMIC_RELEASE);
                __atomic_store_n(&gAccel, this, __ATOMIC_RELEASE);
                __atomic_store_n(&gEnableAccel, &NVAccel::enableFromHook, __ATOMIC_RELEASE);
                IOLockUnlock(gl);
            } else {
                __atomic_store_n(&gAccelStopping, 0u, __ATOMIC_RELEASE);
                __atomic_store_n(&gAccel, this, __ATOMIC_RELEASE);
                __atomic_store_n(&gEnableAccel, &NVAccel::enableFromHook, __ATOMIC_RELEASE);
            }
            for (unsigned i = 0; i < NV_CARRIERS; i++) {
                IOAccelNVRMCarrier *c = OSTypeAlloc(IOAccelNVRMCarrier);
                if (!c) break;
                if (!c->init()) { c->release(); break; }
                if (!c->attach(this)) { c->release(); break; }
                if (!c->start(this)) { c->detach(this); c->release(); break; }
                fCarriers[i] = c;
            }
            { unsigned n = 0; for (unsigned i = 0; i < NV_CARRIERS; i++) if (fCarriers[i]) n++;
              ALOG("user-client carriers: %u of %u ready (each holds ~1019 clients before "
                   "IOService::attach starts sleeping)", n, (unsigned)NV_CARRIERS); }
            enableFromHook("start");
            fPCI = OSDynamicCast(IOPCIDevice, provider);
            startTemperature();
            ALOG("display machine framebuffer count after the family sweep = %u", fDM ? fDM->getFramebufferCount() : 0xFFFFFFFFu);
            fRegLock = IOLockAlloc();
            ALOG("multi-head: up to %u heads, registration lock %p%s", kNvMaxFB, fRegLock,
                 fRegLock ? "" : " -- NULL: two sysctl writers could interleave a registration");
#if defined(NMX_XEGFX)
            // over XeGfx the Intel GPU owns the built-in panel: NMIntelFB publishes it as head 4 and WindowServer
            // composites here once debug.nvaccelfb=1 registered it; frames reach the panel through the CPU copy path
            nvaccelInstallSysctl();
            gNvHeadless = 0;
            ALOG("Intel accelerator over XeGfx: watching for NMIntelFB (head 4); register with sysctl debug.nvaccelfb=1");
            if (OSDictionary *im = serviceMatching("NMIntelFB")) {
                fIntelNote = addMatchingNotification(gIOFirstPublishNotification, im, &NVAccel::fbPublished, this, nullptr, 0);
                im->release();
            }
            // without NMIntelFB the panel stays on Apple's boot framebuffer (IONDRVFramebuffer) on this same iGPU
            if (OSDictionary *bm = serviceMatching("IONDRVFramebuffer")) {
                fBootNote = addMatchingNotification(gIOFirstPublishNotification, bm, &NVAccel::fbPublished, this, nullptr, 0);
                bm->release();
            }
            if (OSDictionary *hm = serviceMatching("XeGfxHDMIFramebuffer")) {
                fFBNote = addMatchingNotification(gIOFirstPublishNotification, hm, &NVAccel::fbPublished, this, nullptr, 0);
                hm->release();
            }
            fSleepNotifier = registerSleepWakeInterest(&NVAccel::sleepWakeInterest, this, nullptr);
            ALOG("sleep/wake interest registered -> notifier %p", fSleepNotifier);
            OSDictionary *fbm = nullptr;
#elif defined(NMX_ACCEL)
            // AMD/Intel: the Metal device is for apps; WindowServer draws into NMXGPU's framebuffer, and the plugin copies
            // finished frames into the IOSurfaces it reads (the headless path NVIDIA laptops use)
            nvaccelInstallSysctl();
            gNvHeadless = 1;
            setProperty("NMXAccelHeadless", kOSBooleanTrue);
            ALOG("AMD/Intel accelerator up: Metal device for apps, frames copied to the framebuffer WindowServer draws");
            OSDictionary *fbm = nullptr;
#else
            OSDictionary *fbm = serviceMatching("NVRMNVDAFramebuffer");
#endif
            if (fbm) {
                fFBNote = addMatchingNotification(gIOFirstPublishNotification, fbm, &NVAccel::fbPublished, this, nullptr, 0);
                fbm->release();
                ALOG("watching for NVRMFramebuffer to publish -> notifier %p", fFBNote);
                // a laptop whose built-in panel is on the Intel GPU: NMIntelFB publishes as head 4 of this accelerator
                if (OSDictionary *im = serviceMatching("NMIntelFB")) {
                    fIntelNote = addMatchingNotification(gIOFirstPublishNotification, im, &NVAccel::fbPublished, this, nullptr, 0);
                    im->release();
                    ALOG("watching for an Intel built-in panel (NMIntelFB) -> notifier %p", fIntelNote);
                }
                nvaccelInstallSysctl();
                if (getProperty("MetalPluginName")) {
                    OSObject *mp = getProperty("MetalPluginName"); if (mp) mp->retain();
                    fMetalPlugin = mp;
                    removeProperty("MetalPluginName");
                    ALOG("MetalPluginName withheld -- nothing will load the Metal plugin until "
                         "`sysctl -w debug.nvaccelfb=1` puts it back, and a reboot takes it away again");
                    armHeadlessCheck();
                }
            } else ALOG("serviceMatching(NVRMFramebuffer) returned NULL -- cannot watch for the framebuffer");
        }
        return r;
    }
    // ---- GPU core temperature ------------------------------------------------
    // Published into our own PerformanceStatistics as "Temperature(C)", the key iStat Menus
    // shows on the GPU panel. NVAccel already owns the IOPCIDevice, so no second kext and no
    // helper process are involved: that is the whole point of doing it here.
    void startTemperature() {
#ifdef NMX_XEGFX
        if (fTempTimer) return;
#else
        if (fTempTimer || !fPCI) return;
#endif
        IOWorkLoop *wl = getWorkLoop();
        if (!wl) { ALOG("temperature: no work loop -- no temperature will be published"); return; }
        fTempTimer = IOTimerEventSource::timerEventSource(this, &NVAccel::tempTimerFired);
        if (!fTempTimer) { ALOG("temperature: timerEventSource FAILED"); return; }
        if (wl->addEventSource(fTempTimer) != kIOReturnSuccess) {
            ALOG("temperature: addEventSource FAILED");
            fTempTimer->release(); fTempTimer = nullptr; return;
        }
#ifdef NMX_XEGFX
        fTempTimer->setTimeoutMS(kNvTempIntervalMs);
        ALOG("gpu-util: sampling GPU utilization every %u ms (no BAR0 MMIO)", kNvTempIntervalMs);
#else
        fTempTimer->setTimeoutMS(kNvTempFirstMs);
        ALOG("temperature: will read TSENS 0x%05x every %u ms", kNvTsensOffset, kNvTempIntervalMs);
#endif
    }

    void stopTemperature() {
        if (fTempTimer) {
            fTempTimer->cancelTimeout();
            if (IOWorkLoop *wl = getWorkLoop()) wl->removeEventSource(fTempTimer);
            fTempTimer->release(); fTempTimer = nullptr;
        }
        if (fTempMap) { fTempMap->release(); fTempMap = nullptr; }
        fTempRegs = nullptr;
    }

    static void tempTimerFired(OSObject *owner, IOTimerEventSource *sender) {
        (void)sender;
        // Registered with `this` as the owner, so the cast cannot fail; OSDynamicCast is not
        // used because it needs the complete class, and this body sits inside the class.
        NVAccel *me = (NVAccel *)owner;
        if (!me) return;
        me->sampleTemperature();
#ifdef NMX_XEGFX
        const unsigned nextMs = xf_gpu_util_next_ms(&me->fIdleSamples, gNvGpuUtilPct);
#else
        const unsigned nextMs = kNvTempIntervalMs;
#endif
        if (me->fTempTimer) me->fTempTimer->setTimeoutMS(nextMs);
    }

    void sampleTemperature() {
#ifdef NMX_XEGFX
        uint64_t now_ns = 0;
        absolutetime_to_nanoseconds(mach_absolute_time(), &now_ns);
        const SInt64 raw_acc = __atomic_load_n(&gNvAccountingTotalBusyNs, __ATOMIC_RELAXED);
        const uint64_t acc_ns = (raw_acc > 0) ? (uint64_t)raw_acc : 0ULL;
        const uint64_t xf_ns = nvXeFlipBusyNs();
        const bool utilWasInit = (fGpuUtil.initialized != 0u);
        const uint64_t prev_acc_ns = fGpuUtil.last_acc_ns;
        const uint64_t prev_wall_ns = fGpuUtil.last_wall_ns;
        const uint32_t pct = xf_gpu_util_sample(&fGpuUtil, acc_ns, xf_ns, now_ns);
        gNvGpuUtilPct = (int)pct;
        gNvGpuBusyNs = (SInt64)acc_ns;
        publishGpuUtilization((unsigned)pct);
        if (utilWasInit && now_ns > prev_wall_ns) {
            const uint64_t delta_acc_ns = (acc_ns >= prev_acc_ns) ? (acc_ns - prev_acc_ns) : 0ULL;
            const uint64_t delta_wall_ns = now_ns - prev_wall_ns;
            nvXeGtOnUtilSample(delta_acc_ns, delta_wall_ns);
        }
        return;
#else
        if (!fTempRegs) {
            fTempMap = fPCI->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, 0);
            if (!fTempMap) { ALOG("temperature: BAR0 map FAILED -- giving up"); return; }
            fTempRegs = (volatile UInt32 *)fTempMap->getVirtualAddress();
            if (!fTempRegs) { ALOG("temperature: BAR0 has no virtual address -- giving up"); return; }
        }
        UInt32 raw = fTempRegs[kNvTsensOffset / 4];
        unsigned val = (raw & kNvTsensValueMask) >> 8;
        // A GPU in a low power state can answer 0xffffffff, and 0 means the sensor has not been
        // clocked yet: both fall outside the range and are left unpublished rather than guessed.
        if (raw == 0xffffffffu || val < kNvTempMinC || val > kNvTempMaxC) {
            if (fTempFails++ == 0)
                ALOG("temperature: TSENS raw=0x%08x outside %u..%u C -- not publishing",
                     raw, kNvTempMinC, kNvTempMaxC);
            return;
        }
        fTempFails = 0;
        if (!fTempLogged) { fTempLogged = true; ALOG("temperature: first reading raw=0x%08x -> %u C", raw, val); }
        fTempC = (int)val;
        publishTemperature((unsigned)fTempC);
#endif
    }

#ifdef NMX_XEGFX
    static void putPerfU64(OSDictionary *d, const char *key, uint64_t val) {
        if (OSNumber *n = OSNumber::withNumber((unsigned long long)val, 64)) {
            d->setObject(key, n);
            n->release();
        }
    }

    void publishGpuUtilization(unsigned pct) {
        if (pct > 100u) pct = 100u;
        OSObject *curObj = copyProperty("PerformanceStatistics");
        OSDictionary *cur = OSDynamicCast(OSDictionary, curObj);
        OSDictionary *d = cur ? OSDynamicCast(OSDictionary, cur->copyCollection()) : nullptr;
        if (curObj) curObj->release();
        if (!d) { d = OSDictionary::withCapacity(12); if (!d) return; }
        OSNumber *dev = OSNumber::withNumber((unsigned long long)pct, 32);
        OSNumber *ren = OSNumber::withNumber((unsigned long long)pct, 32);
        OSNumber *til = OSNumber::withNumber(0ULL, 32);
        if (dev && ren && til) {
            d->setObject("Device Utilization %", dev);
            d->setObject("Renderer Utilization %", ren);
            d->setObject("Tiler Utilization %", til);
        }
        if (dev) dev->release();
        if (ren) ren->release();
        if (til) til->release();

        if (!fXeVmRes) {
            if (OSDictionary *m = IOService::serviceMatching("XeGfxResident")) {
                fXeVmRes = IOService::copyMatchingService(m);
                m->release();
            }
        }
        if (!fVmStatsSym) fVmStatsSym = OSSymbol::withCStringNoCopy("xgVmStats");
        if (fXeVmRes && fVmStatsSym) {
            uint64_t usedB = 0, capB = 0, magB = 0;
            if (fXeVmRes->callPlatformFunction(fVmStatsSym, false, &usedB, &capB, &magB, nullptr) == kIOReturnSuccess) {
                struct XfUmaVramStats vst;
                if (xf_uma_vram_stats_compute(usedB, capB, magB, &vst)) {
                    if (fPCI && vst.total_mb != fPublishedVramMB) {
                        int fbOvr = 0;
                        if (!PE_parse_boot_argn("xeintelfbvram", &fbOvr, sizeof(fbOvr)))
                            fPCI->setProperty("VRAM,totalMB", (unsigned long long)vst.total_mb, 32);
                        fPublishedVramMB = vst.total_mb;
                    }
                    putPerfU64(d, "inUseSystemMemoryBytes", vst.in_use_bytes);
                    putPerfU64(d, "Alloc system memory", vst.alloc_bytes);
                    putPerfU64(d, "vramFreeBytes", vst.free_bytes);
                    putPerfU64(d, "gartSizeBytes", vst.gart_size_bytes);
                    putPerfU64(d, "gartUsedBytes", vst.gart_used_bytes);
                    putPerfU64(d, "gartFreeBytes", vst.gart_free_bytes);
                }
            }
        }
        setProperty("PerformanceStatistics", d);
        d->release();
    }

    static OSDictionary *makeVideoLevelDict(unsigned level) {
        OSDictionary *d = OSDictionary::withCapacity(2);
        if (!d) return nullptr;
        if (OSNumber *dec = OSNumber::withNumber((unsigned long long)level, 32)) {
            d->setObject("VTMaxDecodeLevel", dec);
            dec->release();
        }
        if (OSNumber *play = OSNumber::withNumber((unsigned long long)level, 32)) {
            d->setObject("VTMaxPlaybackLevel", play);
            play->release();
        }
        return d;
    }

    static OSDictionary *makeHevcCapsDict() {
        OSDictionary *caps = OSDictionary::withCapacity(4);
        if (!caps) return nullptr;
        if (OSArray *profiles = OSArray::withCapacity(3)) {
            for (unsigned p = 1; p <= 3; p++) {
                if (OSNumber *pn = OSNumber::withNumber((unsigned long long)p, 32)) {
                    profiles->setObject(pn);
                    pn->release();
                }
            }
            caps->setObject("VTSupportedProfileArray", profiles);
            profiles->release();
        }
        if (OSNumber *dec = OSNumber::withNumber(186ULL, 32)) {
            caps->setObject("VTMaxDecodeLevel", dec);
            dec->release();
        }
        if (OSNumber *play = OSNumber::withNumber(186ULL, 32)) {
            caps->setObject("VTMaxPlaybackLevel", play);
            play->release();
        }
        if (OSDictionary *perProfile = OSDictionary::withCapacity(3)) {
            static constexpr const char *kProfKeys[3] = { "1", "2", "3" };
            for (unsigned i = 0; i < 3; i++) {
                if (OSDictionary *pd = makeVideoLevelDict(186u)) {
                    perProfile->setObject(kProfKeys[i], pd);
                    pd->release();
                }
            }
            caps->setObject("VTPerProfileDetails", perProfile);
            perProfile->release();
        }
        return caps;
    }

    static void setAvdPropertiesOn(IOService *svc) {
        if (!svc) return;
        // shortcut: omit IOAVDHEVC/IOAVDH264 so WebKit.GPU never runs AppleAVD VP9/AVC in-process (-12911), upgrade only if AppleAVDUserClient is emulated
        if (OSDictionary *av1 = makeVideoLevelDict(19u)) {
            svc->setProperty("IOAVDAV1DecodeCapabilities", av1);
            av1->release();
        }
        svc->setProperty("IOGVAHEVCDecode", kOSBooleanTrue);
        if (OSDictionary *hevc = makeHevcCapsDict()) {
            svc->setProperty("IOGVAHEVCDecodeCapabilities", hevc);
            hevc->release();
        }
        svc->setProperty("IOGVAXDecode", kOSBooleanTrue);
    }

    // AppleGVA loads /Library/GPUBundles/<IODVDBundleName>.bundle into every program that asks VideoToolbox for a codec while
    // an accelerator carries IOGVACodec. Our bundle registers the GPU encoder and decoders there: programs that never load the
    // Metal driver (the AirPlay sender) had only Apple's software encoder, 200 to 450 ms per 1080p frame instead of 3.
    void publishGvaCodec(bool on) {
        if (on) { setProperty("IODVDBundleName", "XeVADriver"); setProperty("IOGVACodec", "XeVA"); }
        else { removeProperty("IOGVACodec"); removeProperty("IODVDBundleName"); }
    }

    void publishVideoCapabilities() {
        setAvdPropertiesOn(this);
        publishGvaCodec(gGvaCodec != 0);
        if (!fAvdService) {
            IOService *avd = OSTypeAlloc(IOService);
            if (avd) {
                if (avd->init()) {
                    avd->setName("AppleAVD");
                    setAvdPropertiesOn(avd);
                    if (avd->attach(this)) {
                        avd->registerService();
                        fAvdService = avd;
                    } else {
                        avd->release();
                    }
                } else {
                    avd->release();
                }
            }
        }
    }
#endif

    // Read-copy-modify-write: the family keeps 70-odd keys in this dictionary and replaces it
    // wholesale every 0.25-2 s, so the copy is taken from whatever is in it at this moment.
    void publishTemperature(unsigned c) {
        OSDictionary *cur = OSDynamicCast(OSDictionary, getProperty("PerformanceStatistics"));
        OSDictionary *d = cur ? OSDynamicCast(OSDictionary, cur->copyCollection()) : nullptr;
        if (!d) { d = OSDictionary::withCapacity(8); if (!d) return; }
        OSNumber *n = OSNumber::withNumber((unsigned long long)c, 32);
        if (n) { d->setObject("Temperature(C)", n); n->release(); setProperty("PerformanceStatistics", d); }
        d->release();
    }

    virtual void stop(IOService *provider) APPLE_KEXT_OVERRIDE {
        ALOG("stop");
        // Remove all matching / sleep IONotifiers FIRST (IONotifier::remove() synchronously
        // drains any in-flight callback and releases the notifier).
        if (fFBNote) {
            fFBNote->remove();
            fFBNote = nullptr;
        }
        if (fIntelNote) {
            fIntelNote->remove();
            fIntelNote = nullptr;
        }
        if (fBootNote) {
            fBootNote->remove();
            fBootNote = nullptr;
        }
#ifdef NMX_XEGFX
        if (fSleepNotifier) {
            fSleepNotifier->remove();
            fSleepNotifier = nullptr;
        }
#endif
        // Mark this instance stopping under gAccelLifeLock so external sysctls/callbacks bail
        // out via retainLive(), while keeping gAccel non-null across IOGraphicsAccelerator2::stop()
        // so NVVidMemory::releaseVram() completes and releases active/parked descriptors cleanly.
        if (IOLock *gl = gAccelLifeLock) {
            IOLockLock(gl);
            if (__atomic_load_n(&gAccel, __ATOMIC_ACQUIRE) == this) {
                __atomic_store_n(&gAccelStopping, 1u, __ATOMIC_RELEASE);
                __atomic_store_n(&gEnableAccel, (void (*)(const char *))nullptr, __ATOMIC_RELEASE);
            }
            IOLockUnlock(gl);
        } else if (__atomic_load_n(&gAccel, __ATOMIC_ACQUIRE) == this) {
            __atomic_store_n(&gAccelStopping, 1u, __ATOMIC_RELEASE);
            __atomic_store_n(&gEnableAccel, (void (*)(const char *))nullptr, __ATOMIC_RELEASE);
        }
        if (fHeadlessCall) {
            thread_call_cancel(fHeadlessCall);
            int fspins = 0;
            while (!thread_call_free(fHeadlessCall) && fspins++ < 100) {
                thread_call_cancel(fHeadlessCall);
                IOSleep(5);
            }
            fHeadlessCall = nullptr;
        }
        if (fRegLock) {
            IOLockLock(fRegLock);
            IOLockUnlock(fRegLock);
        }
        stopTemperature();
#ifdef NMX_XEGFX
        hdmiShutdown();
        nvXeFlipShutdown(this);   // <xeflip> boot framebuffer back on the panel, surfaces let go
        nvXeTraceStop();
        if (fAvdService) {
            fAvdService->terminate();
            fAvdService->release();
            fAvdService = nullptr;
        }
        if (fXeVmRes) {
            fXeVmRes->release();
            fXeVmRes = nullptr;
        }
        if (fVmStatsSym) {
            fVmStatsSym->release();
            fVmStatsSym = nullptr;
        }
#endif
        IOGraphicsAccelerator2::stop(provider);
        if (IOLock *gl = gAccelLifeLock) {
            IOLockLock(gl);
            if (__atomic_load_n(&gAccel, __ATOMIC_ACQUIRE) == this) {
                __atomic_store_n(&gAccel, (NVAccel *)nullptr, __ATOMIC_RELEASE);
                __atomic_store_n(&gEnableAccel, (void (*)(const char *))nullptr, __ATOMIC_RELEASE);
            }
            IOLockUnlock(gl);
        } else if (__atomic_load_n(&gAccel, __ATOMIC_ACQUIRE) == this) {
            __atomic_store_n(&gAccel, (NVAccel *)nullptr, __ATOMIC_RELEASE);
            __atomic_store_n(&gEnableAccel, (void (*)(const char *))nullptr, __ATOMIC_RELEASE);
        }
    }
#ifdef NMX_XEGFX
    static IOReturn sleepWakeInterest(void *target, void *refCon, UInt32 messageType,
                                      IOService *provider, void *messageArgument, vm_size_t argSize) {
        (void)refCon; (void)provider; (void)messageArgument; (void)argSize;
        NVAccel *me = (NVAccel *)target;
        if (!me || __atomic_load_n(&gAccelStopping, __ATOMIC_ACQUIRE) != 0u) return kIOReturnSuccess;
        switch (messageType) {
            case kIOMessageCanSystemSleep:
                return kIOReturnSuccess;
            case kIOMessageSystemWillSleep:
                __atomic_store_n(&gXeSystemSleeping, 1u, __ATOMIC_RELEASE);
                nvXeLockJobsDrop(0ull);
                nvXeAccelWillSleep(me, "kIOMessageSystemWillSleep");
                return kIOReturnSuccess;
            case kIOMessageSystemWillNotSleep:
                __atomic_store_n(&gXeSystemSleeping, 0u, __ATOMIC_RELEASE);
                nvXeAccelDidWake(me, "kIOMessageSystemWillNotSleep", false, true);
                return kIOReturnSuccess;
            case kIOMessageSystemWillPowerOn:
                __atomic_store_n(&gXeSystemSleeping, 0u, __ATOMIC_RELEASE);
                nvXeAccelDidWake(me, "kIOMessageSystemWillPowerOn", true, true);
                return kIOReturnSuccess;
            case kIOMessageSystemHasPoweredOn:
                __atomic_store_n(&gXeSystemSleeping, 0u, __ATOMIC_RELEASE);
                nvXeAccelDidWake(me, "kIOMessageSystemHasPoweredOn", true, true);
                return kIOReturnSuccess;
            case kIOMessageSystemWillPowerOff:
            case kIOMessageSystemWillRestart:
                nvXeFlipShutdown(me);
                return kIOReturnSuccess;
            default:
                return kIOReturnSuccess;
        }
    }
    virtual void systemWillSleep() APPLE_KEXT_OVERRIDE {
        __atomic_store_n(&gXeSystemSleeping, 1u, __ATOMIC_RELEASE);
        nvXeLockJobsDrop(0ull);
        nvXeAccelWillSleep(this, "systemWillSleep");
        IOGraphicsAccelerator2::systemWillSleep();
    }
    virtual void systemDidWake() APPLE_KEXT_OVERRIDE {
        IOGraphicsAccelerator2::systemDidWake();
        __atomic_store_n(&gXeSystemSleeping, 0u, __ATOMIC_RELEASE);
        nvXeAccelDidWake(this, "systemDidWake", true, true);
    }
    virtual void systemWillShutdown(IOOptionBits specifier) APPLE_KEXT_OVERRIDE {
        if (specifier == kIOMessageSystemWillPowerOff || specifier == kIOMessageSystemWillRestart) {
            nvXeFlipShutdown(this);
        }
        IOGraphicsAccelerator2::systemWillShutdown(specifier);
    }
#endif
    virtual IOReturn callPlatformFunction(const OSSymbol *fn, bool wait, void *p1, void *p2, void *p3, void *p4) APPLE_KEXT_OVERRIDE;
};
OSDefineMetaClassAndStructors(NVAccel, IOGraphicsAccelerator2)
NVAccel *NVAccel::gAccel = nullptr;
IOLock *NVAccel::gAccelLifeLock = nullptr;
volatile uint32_t NVAccel::gAccelStopping = 0u;
struct NVAccelRef {
    NVAccel *p;
    NVAccelRef() : p(NVAccel::retainLive()) {}
    ~NVAccelRef() { if (p) p->release(); }
};

IOAccelMemory *NVDisplayPipe::initFramebufferResource(unsigned int index, IOAccelResource2 *res)
{
#ifdef NMX_XEGFX
    OSIncrementAtomic64(&gCntPipeInit);
#endif
    if (!gNvScanout) {
        ALOG("NVDisplayPipe::initFramebufferResource(index %u): scanout gate CLOSED -- returning NULL, "
             "which is the family's own default (sysctl debug.nvaccelfb=3 opens it)", index);
        return nullptr;
    }
    NVAccel *a = NVAccel::retainLive();
    if (!a || !res) {
        ALOG("NVDisplayPipe::initFramebufferResource: no accelerator or no resource");
        if (a) a->release();
        return nullptr;
    }
    unsigned head = 0;
    IOService *fb = a->pipeFramebuffer(this, &head);
    if (!fb) {
        ALOG("NVDisplayPipe::initFramebufferResource(index %u): pipe %p drives framebuffer %p, which is none of ours -- "
             "refusing (never head 0's pages: that IS the bug)", index, this,
             *(void *const volatile *)((const uint8_t *)this + 0x98));
        a->release();
        return nullptr;
    }

    struct NVRMVramRequest r;
    for (unsigned i = 0; i < sizeof r; i++) ((volatile unsigned char *)&r)[i] = 0;
    r.version = NVRM_VRAM_ABI_VERSION;
    IOReturn ret = a->askFramebufferForScanout(&r, fb);
    if (ret == kIOReturnSuccess && r.kva && !r.phys) {
        // Another GPU's panel (NMIntelFB on a laptop without a MUX): its scanout is Intel memory with a CPU mapping and
        // no NVIDIA VRAM address. No vidmem may stand for it (addToAperture/getApertureMemoryDescriptor would hand
        // BAR1 offset 0 to the GPU), and none may be allocated in its place (fresh VRAM mapped here is the 10-10
        // os_map_kernel_space hang shape). NULL is the family's own default: frames reach this panel only through
        // performTransaction's copy into kva (debug.nvaccel_iop_ok_h4 counts them).
        ALOG("NVDisplayPipe::initFramebufferResource(head %u, index %u): CPU-only scanout %u x %u pitch %u (another GPU's "
             "panel) -- no framebuffer resource, frames are copied", head, index, r.width, r.height, r.pitch);
        a->release();
        return nullptr;
    }
    if (ret != kIOReturnSuccess || !r.phys || !r.actualSize) {
        ALOG("NVDisplayPipe::initFramebufferResource: framebuffer would not describe its scanout (0x%x)", (unsigned)ret);
        a->release();
        return nullptr;
    }

    OSObject *o = a->createVidMemory(nullptr, res, r.actualSize, nullptr);
    a->release();
    NVVidMemory *m = OSDynamicCast(NVVidMemory, o);
    if (!m) {
        ALOG("NVDisplayPipe::initFramebufferResource: createVidMemory gave %p, not an NVVidMemory", o);
        if (o) o->release();
        return nullptr;
    }
    m->fScanout = true;
    m->fPhys    = r.phys;
    m->fBytes   = r.actualSize;
#ifdef NMX_XEGFX
    m->fKva     = r.kva;
    if (IOBufferMemoryDescriptor *sb = OSDynamicCast(IOBufferMemoryDescriptor, (OSObject *)r.handle)) {
        sb->retain();
        m->fScanoutDesc = sb;
    }
#endif
    *(volatile unsigned long long *)((unsigned char *)m + 0xc8) = r.phys;
    ALOG("NVDisplayPipe::initFramebufferResource(head %u, index %u, res %p) -> vidmem %p over the LIVE SCANOUT "
         "phys 0x%llx %u x %u pitch %u (%llu bytes)",
         head, index, res, m, (unsigned long long)r.phys, r.width, r.height, r.pitch,
         (unsigned long long)r.actualSize);
    return (IOAccelMemory *)m;
}

static NVVidMemory *nvres_vidmem(IOAccelResource2 *r)
{
    if (!r) return nullptr;
    OSObject *o = *(OSObject **)((unsigned char *)r + 0x88);
    return OSDynamicCast(NVVidMemory, o);
}

bool NVResource::addToAperture()
{
    NVVidMemory *m = nvres_vidmem(this);
    if (fApLogged < 4) { fApLogged++;
        ALOG("NVResource::addToAperture -> true (vidmem %p phys 0x%llx %llu bytes, already in BAR1)",
             m, m ? m->fPhys : 0ull, m ? m->fBytes : 0ull); }
    return m && m->fPhys && m->fBytes;
}

void NVResource::removeFromAperture() { }

void *NVResource::getApertureMemoryDescriptor(unsigned long long *a0)
{
    if (a0) *a0 = 0;
    if (!gNvAperture) {
        if (fApLogged < 4) { fApLogged++;
            ALOG("NVResource::getApertureMemoryDescriptor: aperture gate CLOSED -- returning nullptr "
                 "(sysctl debug.nvaccelfb=4 opens it)"); }
        return nullptr;
    }
    if (fApDesc) return fApDesc;
    NVVidMemory *m = nvres_vidmem(this);
    if (!m || !m->fPhys || !m->fBytes) {
        if (fApLogged < 8) { fApLogged++;
            ALOG("NVResource::getApertureMemoryDescriptor: no BAR1-backed vidmem at +0x88 (mem %p)", m); }
        return nullptr;
    }
#ifdef NMX_XEGFX
    // system memory: the buffer itself, never a device range over the made-up phys; for scanout prefer
    // the retained IOBufferMemoryDescriptor (safe for fragmented 4K30 buffers) before IODeviceMemory::withRange
    if (m->fScanout) {
        if (m->fScanoutDesc) {
            m->fScanoutDesc->retain();
            fApDesc = m->fScanoutDesc;
            return fApDesc;
        }
        IODeviceMemory *sd = IODeviceMemory::withRange((IOPhysicalAddress)m->fPhys, (IOPhysicalLength)m->fBytes);
        if (sd) fApDesc = sd;
        return fApDesc;
    }
    if (IOBufferMemoryDescriptor *b = OSDynamicCast(IOBufferMemoryDescriptor, (OSObject *)m->fRmHandle)) {
        b->retain(); fApDesc = b; return fApDesc;
    }
    return nullptr;
#endif
    IODeviceMemory *d = IODeviceMemory::withRange((IOPhysicalAddress)m->fPhys, (IOPhysicalLength)m->fBytes);
    if (!d) { ALOG("NVResource::getApertureMemoryDescriptor: IODeviceMemory::withRange(0x%llx, %llu) FAILED",
                   m->fPhys, m->fBytes); return nullptr; }
    fApDesc = d;
    if (fApLogged < 8) { fApLogged++;
        ALOG("NVResource::getApertureMemoryDescriptor -> %p over BAR1 phys 0x%llx (%llu bytes), offset 0",
             d, m->fPhys, m->fBytes); }
    return fApDesc;
}

static void nvSVForgetResource(NVResource *resource);

void NVResource::free()
{
    nvSVForgetResource(this);
    if (fApDesc) { fApDesc->release(); fApDesc = nullptr; }
    OSAddAtomic64(1, &gCntResFree);
    IOAccelResource2::free();
}

// 1 = a surface keeps its VRAM across the family's deallocPhysical/allocPhysical (see deallocPhysical).
static int gVmSticky = 1;
static SInt64 gCntVmParked, gCntVmUnparked, gCntVmParkReleased;

bool NVVidMemory::allocPhysical()
{
    if (fScanout) {
        if (!fPhys || !fBytes) { ALOG("NVVidMemory::allocPhysical(%p): scanout with no address", this); return false; }
        *(volatile unsigned long long *)((unsigned char *)this + 0xc8) = fPhys;
        ALOG("NVVidMemory::allocPhysical(%p): SCANOUT phys 0x%llx (%llu bytes) -- already backed, nothing allocated",
             this, fPhys, fBytes);
        return true;
    }
    if (fRmHandle) {
        ALOG("NVVidMemory::allocPhysical(%p): already backed by 0x%llx (%llu bytes) -- false, as AMD's does",
             this, fPhys, fBytes);
        return false;
    }
    const unsigned long long want = *(const volatile unsigned long long *)((const unsigned char *)this + 0x40);
    if (!want) { ALOG("NVVidMemory::allocPhysical(%p): length at +0x40 is 0 -- nothing to back", this); return false; }
    NVAccel *a = NVAccel::retainLive();
    if (!a) { ALOG("NVVidMemory::allocPhysical(%p): no accelerator", this); return false; }
    if (fParkHandle) {
        if (fParkBytes >= want) {
            fRmHandle = fParkHandle; fKva = fParkKva; fPhys = fParkPhys; fBytes = fParkBytes; fAllocationCookie = fParkCookie;
            fParkHandle = nullptr; fParkKva = nullptr; fParkPhys = fParkBytes = fParkCookie = 0;
            *(volatile unsigned long long *)((unsigned char *)this + 0xc8) = fPhys;
            OSAddAtomic64(1, &gCntVmUnparked);
            a->release();
            return true;
        }
        releaseParked();   // the resource grew: its old VRAM cannot hold it
    }

    struct NVRMVramRequest r;
    for (unsigned i = 0; i < sizeof r; i++) ((volatile unsigned char *)&r)[i] = 0;
    r.version = NVRM_VRAM_ABI_VERSION;
    r.size    = want;
    IOReturn ret = a->askFramebufferForVram(&r, true);
    a->release();
    if (ret != kIOReturnSuccess || !r.handle || !r.phys) {
        // A full BAR1 window refuses every frame (~100/s on a 256 MB BAR1, a third of everything the machine logs:
        // #387). Same throttle as the framebuffer's nvAllocVram: the first eight, then every 256th with the count;
        // debug.nvaccel_vm_refused keeps the exact total.
        const SInt64 nRefused = OSAddAtomic64(1, &gCntVmRefused) + 1;
        if (nRefused <= 8 || (nRefused & 255) == 0)
            ALOG("NVVidMemory::allocPhysical(%p): %llu bytes REFUSED by the framebuffer (0x%x, #%lld)",
                 this, want, (unsigned)ret, (long long)nRefused);
        // once per boot: how much of the window this side holds as sticky parks (kept across the family's dealloc)
        static volatile SInt32 said = 0;
        if (OSCompareAndSwap(0, 1, &said))
            ALOG("VRAM refused: %lld allocs (%lld bytes), %lld deallocs (%lld bytes), %lld parked now",
                 (long long)gCntVmAlloc, (long long)gCntVmAllocBytes, (long long)gCntVmDealloc, (long long)gCntVmDeallocBytes,
                 (long long)(gCntVmParked - gCntVmUnparked - gCntVmParkReleased));
        return false;
    }
    fRmHandle = r.handle; fKva = r.kva; fPhys = r.phys; fBytes = r.actualSize; fAllocationCookie = r.allocationCookie;
    OSAddAtomic64(1, &gCntVmAlloc); OSAddAtomic64((SInt64)fBytes, &gCntVmAllocBytes);
    *(volatile unsigned long long *)((unsigned char *)this + 0xc8) = fPhys;
    ALOGV("NVVidMemory::allocPhysical(%p): %llu bytes of REAL VRAM -- phys 0x%llx kva %p [BAR1 %llu]",
         this, fBytes, fPhys, fKva, r.mappedTotal);
    return true;
}

void NVVidMemory::deallocPhysical()
{
    if (fScanout) {
        ALOG("NVVidMemory::deallocPhysical(%p): SCANOUT -- not ours to free, only forgetting it", this);
#ifdef NMX_XEGFX
        if (fScanoutDesc) { fScanoutDesc->release(); fScanoutDesc = nullptr; }
#endif
        fKva = nullptr; fPhys = 0; fBytes = 0; fScanout = false;
        *(volatile unsigned long long *)((unsigned char *)this + 0xc8) = 0;
        return;
    }
    if (!fRmHandle) return;
    OSAddAtomic64(1, &gCntVmDealloc); OSAddAtomic64((SInt64)fBytes, &gCntVmDeallocBytes);
    // The family frees a surface's VRAM after copying it back for the CPU, and backs the surface with new VRAM when the
    // GPU needs it again. The Metal plugin imported the old VRAM once and keeps drawing into it, so from then on the
    // display and every copy-back read new, never-written VRAM: black frames, and windows black until a drag made
    // WindowServer import the surface again. Parked instead, this VRAM is what the next allocPhysical hands back, so the
    // surface keeps the memory the plugin draws into. It is released when the resource goes away or outgrows it.
    if (gVmSticky) {
        releaseParked();
        fParkHandle = fRmHandle; fParkKva = fKva; fParkPhys = fPhys; fParkBytes = fBytes; fParkCookie = fAllocationCookie;
        OSAddAtomic64(1, &gCntVmParked);
    } else {
        releaseVram(fRmHandle, fKva, fBytes, fAllocationCookie);
    }
    fRmHandle = nullptr; fKva = nullptr; fPhys = 0; fBytes = 0; fAllocationCookie = 0;
    *(volatile unsigned long long *)((unsigned char *)this + 0xc8) = 0;
}

void NVVidMemory::releaseVram(void *handle, void *kva, unsigned long long bytes, unsigned long long cookie)
{
    struct NVRMVramRequest r;
    for (unsigned i = 0; i < sizeof r; i++) ((volatile unsigned char *)&r)[i] = 0;
    r.version = NVRM_VRAM_ABI_VERSION;
    r.handle = handle; r.kva = kva; r.actualSize = bytes; r.allocationCookie = cookie;
    if (NVAccel *a = NVAccel::retainForTeardown()) {
        a->askFramebufferForVram(&r, false);
        a->release();
        return;
    }
#ifdef NMX_XEGFX
    if (IOBufferMemoryDescriptor *b = OSDynamicCast(IOBufferMemoryDescriptor, (OSObject *)handle)) {
        b->complete(); b->release();
    }
#endif
}

void NVVidMemory::releaseParked()
{
    if (!fParkHandle) return;
    releaseVram(fParkHandle, fParkKva, fParkBytes, fParkCookie);
    fParkHandle = nullptr; fParkKva = nullptr; fParkPhys = fParkBytes = fParkCookie = 0;
    OSAddAtomic64(1, &gCntVmParkReleased);
}

void NVVidMemory::free()
{
#ifdef NMX_XEGFX
    if (fScanoutDesc) { fScanoutDesc->release(); fScanoutDesc = nullptr; }
#endif
    if (fRmHandle && !fScanout) {
        releaseVram(fRmHandle, fKva, fBytes, fAllocationCookie);
        fRmHandle = nullptr; fKva = nullptr; fPhys = 0; fBytes = 0; fAllocationCookie = 0;
    }
    releaseParked();
    IOAccelVidMemory::free();
}

class IOSurface {
public:
    IOMemoryDescriptor *getMemoryDescriptor() const;
    unsigned long long  getWidth() const;
    unsigned long long  getHeight() const;
    unsigned long long  getBytesPerRow() const;
    unsigned int        getPixelFormat() const;
    unsigned int        getSurfaceID() const;
    uint32_t            getLockSeed() const;
    uint32_t            getUnlockSeed() const;
};
/* Tahoe 25G342 IOAcceleratorFamily2 ABI, recovered read-only from the exact
 * SystemKernelExtensions.kc with kcabi. Integer-only accessors (zero float/SSE in -mkernel). */
class IOAccelDisplayPipeTransaction2 {
public:
    IOSurface *getPlaneIOSurface(unsigned int, unsigned int) const;
    OSObject  *getPlaneResource(unsigned int, unsigned int) const;
    unsigned int       getTransactionID() const;
    unsigned long long getTransactionDirtyBits() const;
    unsigned int       getTransactionOptions() const;
    unsigned long long getTimeStamp() const;
    unsigned int       getPlaneTransactionOptions(unsigned int) const;
};

static int    gNvIop = 0;
static SInt64 gCntIopOk, gCntIopFail, gCntIopEmpty, gCntIopSrcRes, gCntIopSrcSurf, gCntIopBlank;
static SInt64 gCntIopOkHead[kNvMaxFB];
static SInt64 gHdmiMissed, gHdmiDropped, gHdmiCopyUs, gHdmiActive, gHdmiBlank, gPanel1080;
static SInt64 gCntIopL10r;                 // login/lock frames narrowed to the existing 8-bit scanout
#define NVIOP_LOG_MAX 40
static unsigned gIopLogs = 0;
#define NVIOPLOG(fmt, ...) do { if (gIopLogs < NVIOP_LOG_MAX) { gIopLogs++; ALOG("iop: " fmt, ##__VA_ARGS__); } } while (0)
#define NVIOP_FAIL(rc, fmt, ...) do { OSAddAtomic64(1, &gCntIopFail); NVIOPLOG(fmt, ##__VA_ARGS__); return (rc); } while (0)

void NVDisplayPipe::iopDropSources()
{
    for (unsigned i = 0; i < kIopSrcSlots; i++) {
        NVIopSrc *e = &fIopSrc[i];
        if (e->map) { e->map->release(); e->map = nullptr; }
        if (e->md)  { e->md->complete(); e->md->release(); e->md = nullptr; }
        e->id = 0;
    }
}

void NVDisplayPipe::free()
{
#ifdef NMX_XEGFX
    xfAsyncDrain(false);
#endif
    iopDropSources();
    IOAccelLegacyDisplayPipe::free();
}

const void *NVDisplayPipe::iopMapSurface(unsigned id, IOMemoryDescriptor *md, unsigned long long need)
{
    for (unsigned i = 0; i < kIopSrcSlots; i++)
        if (fIopSrc[i].md == md && fIopSrc[i].id == id && fIopSrc[i].map)
            return (fIopSrc[i].map->getLength() >= need) ? (const void *)fIopSrc[i].map->getVirtualAddress() : nullptr;
    if (md->getLength() < need) return nullptr;
    NVIopSrc *e = &fIopSrc[fIopNext % kIopSrcSlots]; fIopNext++;
    if (e->map) { e->map->release(); e->map = nullptr; }
    if (e->md)  { e->md->complete(); e->md->release(); e->md = nullptr; }
    e->id = 0;
    if (md->prepare() != kIOReturnSuccess) return nullptr;
    IOMemoryMap *m = md->map(kIOMapReadOnly);
    if (!m) { md->complete(); return nullptr; }
    md->retain(); e->md = md; e->map = m; e->id = id;
    NVIOPLOG("mapped source surface 0x%x (%llu bytes) into slot %u", id, (unsigned long long)m->getLength(), (fIopNext - 1) % kIopSrcSlots);
    return (const void *)m->getVirtualAddress();
}

#ifdef NMX_XEGFX
extern SInt64 gCntPipeInit, gCntPipeValidate, gCntPipeComplete, gCntPipePerform;
#define NVPIPE_CNT(v) OSIncrementAtomic64(&(v))
#else
#define NVPIPE_CNT(v) do { } while (0)
#endif
IOReturn NVDisplayPipe::validateTransaction(IOAccelDisplayPipeTransaction2 *)
{
    NVPIPE_CNT(gCntPipeValidate);
    return kIOReturnSuccess;
}

static bool nvAccelIopAsyncBusy(const void *pipe, unsigned int txnId = 0u);
bool NVDisplayPipe::isTransactionComplete(IOAccelDisplayPipeTransaction2 *txn)
{
    NVPIPE_CNT(gCntPipeComplete);
    return gNvIop != 0 && !nvAccelIopAsyncBusy(this, txn ? txn->getTransactionID() : 0u);
}

static bool nvAccelSurfCopyReady(IOSurface *s, unsigned head);
static bool nvAccelIopFlip(IOService *fb, unsigned head, IOSurface *s, void *pipe);
static bool nvSurfWaitReady(unsigned int id, bool hdmi = false, unsigned hdmiWaitMs = 70u);
#ifdef NMX_XEGFX
static void nvSurfTakeSeed(uint32_t id, IOSurface *s, struct XfClwbStamp *stamp);
static bool nvSurfSnapshotReadyGen(uint32_t id, uint64_t *outGen);
static bool nvSurfVerifyReadyGen(uint32_t id, uint64_t readyGen);
#endif
static void nvAccelIopHome(IOService *fb, unsigned head);
#ifdef NMX_XEGFX
// <wtl>
// The Intel panel scans out the very buffer a frame is copied into. A word-at-a-time copy took longer than the scan and
// ran at any point of it, so the panel showed the top of one frame over the bottom of the last: full-row bands while
// scrolling. The copy now starts in the pipe's vblank and runs as one bulk copy that stays ahead of the scan.
static int gIopVblSync = 1;
static int gIopCopyUs, gIopCopyUsMax, gIopVblWaitUs, gIopVblPipe = -1;
static SInt64 gCntIopVblHit, gCntIopVblMiss;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_vblsync, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopVblSync, 0,
           "1 = copy an Intel panel frame at the start of its vblank, in one bulk copy; 0 = the old word copy at any time");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_copy_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCopyUs, 0, "last Intel panel frame copy, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_copy_us_max, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCopyUsMax, 0, "longest Intel panel frame copy, us (write 0 to reset)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_vbl_wait_us, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopVblWaitUs, 0, "last wait for the Intel pipe's vblank, us");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_vbl_pipe, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopVblPipe, 0, "Intel pipe whose scanline the copy follows (-1 none found)");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_iop_vbl_hit, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gCntIopVblHit, "Intel panel frames copied from the start of a vblank");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_iop_vbl_miss, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gCntIopVblMiss, "Intel panel frames copied without a vblank (no pipe, or none within two refreshes and a quarter)");
// I-119: clflush drops the source's cache lines before the copy, in case the GPU wrote around the CPU cache; cap reads
// a 384x384 crop of the panel framebuffer back after the next copy, so the panel can be checked without looking at it.
static int gIopClflush, gIopCapX, gIopCapY, gIopCapArm, gIopCapSeq;
static unsigned *gIopCapBuf;
static const unsigned kIopCap = 384;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_clflush, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopClflush, 0, "1 = flush the source surface from the CPU cache before each Intel panel copy");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_cap_x, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCapX, 0, "left edge of the panel crop, pixels");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_cap_y, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCapY, 0, "top edge of the panel crop, pixels");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_cap_arm, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCapArm, 0, "1 = crop after the next panel copy, 2 = just before it (what was on screen until then), 3 = after its vblank wait, before the copy, 4 = panel after the copy plus the source cap_delay_us later (capbuf2)");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_cap_seq, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCapSeq, 0, "crops taken");
static int nvaccel_iop_capbuf_sysctl SYSCTL_HANDLER_ARGS
{
    if (!gIopCapBuf) return ENOENT;
    return SYSCTL_OUT(req, gIopCapBuf, (size_t)kIopCap * kIopCap * 4);
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_iop_capbuf, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0, nvaccel_iop_capbuf_sysctl, "S",
            "the last panel crop, BGRA, 384x384");
static void nvXeIopClflush(const volatile void *p, size_t n)
{
    for (uintptr_t a = (uintptr_t)p & ~63ul, e = (uintptr_t)p + n; a < e; a += 64) __asm__ volatile("clflushopt (%0)" :: "r"(a) : "memory");
    __asm__ volatile("sfence" ::: "memory");
}
static void nvXeIopCapture(const volatile unsigned *d, unsigned dpr, unsigned w, unsigned h, int when)
{
    if (gIopCapArm != when || !gIopCapBuf || w < kIopCap || h < kIopCap) return;
    const unsigned x0 = (unsigned)gIopCapX > w - kIopCap ? w - kIopCap : (unsigned)gIopCapX;
    const unsigned y0 = (unsigned)gIopCapY > h - kIopCap ? h - kIopCap : (unsigned)gIopCapY;
    for (unsigned y = 0; y < kIopCap; y++)
        for (unsigned x = 0; x < kIopCap; x++) gIopCapBuf[y * kIopCap + x] = d[(unsigned long)(y0 + y) * dpr + x0 + x];
    gIopCapArm = 0; OSIncrementAtomic(&gIopCapSeq);
}
// I-119: arm 4 crops the panel right after the copy, waits cap_delay_us, then crops the same spot of the source surface,
// to show whether the surface still changes after WindowServer swapped it.
static int gIopCapDelayUs = 8000;
static unsigned *gIopCapBuf2;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_cap_delay_us, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopCapDelayUs, 0, "arm 4: wait before the source crop, us (max 50000)");
static int nvaccel_iop_capbuf2_sysctl SYSCTL_HANDLER_ARGS
{
    if (!gIopCapBuf2) return ENOENT;
    return SYSCTL_OUT(req, gIopCapBuf2, (size_t)kIopCap * kIopCap * 4);
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_iop_capbuf2, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0, nvaccel_iop_capbuf2_sysctl, "S",
            "arm 4: the source surface crop taken cap_delay_us after the panel crop, BGRA, 384x384");
static void nvXeIopCapLater(const volatile unsigned *d, unsigned dpr, const volatile unsigned *s, unsigned spr, unsigned w, unsigned h)
{
    if (gIopCapArm != 4 || !gIopCapBuf || !gIopCapBuf2 || w < kIopCap || h < kIopCap) return;
    const unsigned x0 = (unsigned)gIopCapX > w - kIopCap ? w - kIopCap : (unsigned)gIopCapX;
    const unsigned y0 = (unsigned)gIopCapY > h - kIopCap ? h - kIopCap : (unsigned)gIopCapY;
    for (unsigned y = 0; y < kIopCap; y++)
        for (unsigned x = 0; x < kIopCap; x++) gIopCapBuf[y * kIopCap + x] = d[(unsigned long)(y0 + y) * dpr + x0 + x];
    const int us = gIopCapDelayUs < 0 ? 0 : gIopCapDelayUs > 50000 ? 50000 : gIopCapDelayUs;
    if (us >= 1000) IOSleep((unsigned)us / 1000); else if (us) IODelay((unsigned)us);
    for (unsigned y = 0; y < kIopCap; y++)
        for (unsigned x = 0; x < kIopCap; x++) gIopCapBuf2[y * kIopCap + x] = s[(unsigned long)(y0 + y) * spr + x0 + x];
    gIopCapArm = 0; OSIncrementAtomic(&gIopCapSeq);
}
static IOMemoryMap *gXeMmio;
// I-119: read-only window on the display registers (PSR, FBC, cursor and plane state the firmware left), 64 dwords
// from mmio_addr; nothing here writes MMIO.
static int gMmioAddr = 0x60800;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_mmio_addr, CTLFLAG_RW | CTLFLAG_LOCKED, &gMmioAddr, 0, "first register of the mmio window (root only)");
static int nvaccel_mmio_win_sysctl SYSCTL_HANDLER_ARGS
{
    uint32_t v[64];
    IOMemoryMap *mmio = __atomic_load_n(&gXeMmio, __ATOMIC_ACQUIRE);
    if (!mmio) return ENOENT;
    const int raw = __atomic_load_n(&gMmioAddr, __ATOMIC_RELAXED);
    if (raw < 0 || (raw & 3)) return EINVAL;
    const uint32_t base = (uint32_t)raw;
    const uint64_t barLen = (uint64_t)mmio->getLength();
    if ((uint64_t)base + 64u * 4u > barLen) return ENOENT;
    volatile uint32_t *r = (volatile uint32_t *)mmio->getVirtualAddress();
    for (unsigned i = 0; i < 64; i++) v[i] = r[base / 4u + i];
    return SYSCTL_OUT(req, v, sizeof v);
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_mmio_win, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0, nvaccel_mmio_win_sysctl, "S", "64 registers from mmio_addr (root only)");

// <drrs_diag> Live readout of Transcoder A timing and M/N registers. Read-only: the display kext owns them.
static int nvaccel_drrs_info_sysctl SYSCTL_HANDLER_ARGS
{
    IOMemoryMap *mmio = __atomic_load_n(&gXeMmio, __ATOMIC_ACQUIRE);
    if (!mmio || mmio->getLength() < 0x80000) return ENOENT;
    volatile uint32_t *r = (volatile uint32_t *)mmio->getVirtualAddress();
    if (r[0x70008 / 4] == 0xffffffffu) return ENODEV;
    char buf[512];
    /* Sync start and end to FRMCOUNT_A rising edge (bounded, 50 ms each: 24 Hz) to eliminate
     * +/-1 frame quantization error (which previously printed 89.54 Hz on a 90.0009 Hz pipe). */
    uint32_t fc0 = r[0x70040 / 4], fc1 = fc0;
    for (int i = 0; i < 250 && (fc1 = r[0x70040 / 4]) == fc0 && fc1 != 0xffffffffu; i++) IODelay(200);
    if (fc1 == 0xffffffffu) return ENODEV;
    uint64_t t0 = mach_absolute_time();
    IOSleep(200);
    uint32_t fcMid = r[0x70040 / 4], fc2 = fcMid;
    if (fcMid == 0xffffffffu) return ENODEV;
    for (int i = 0; i < 500 && (fc2 = r[0x70040 / 4]) == fcMid && fc2 != 0xffffffffu; i++) IODelay(100);
    if (fc2 == 0xffffffffu) return ENODEV;
    uint64_t ns; absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns);
    uint32_t frames = fc2 - fc1;
    uint32_t hz_x100 = ns ? (uint32_t)(((uint64_t)frames * 100000000000ULL + (ns / 2ULL)) / ns) : 0;

    snprintf(buf, sizeof(buf),
             "Pipe A: %u.%02u Hz (frames %u in %llu ms)\n"
             "HTOTAL 0x%08x HBLANK 0x%08x HSYNC 0x%08x\n"
             "VTOTAL 0x%08x VBLANK 0x%08x VSYNC 0x%08x\n"
             "DATA_M1 0x%08x DATA_N1 0x%08x LINK_M1 0x%08x LINK_N1 0x%08x\n"
             "DATA_M2 0x%08x DATA_N2 0x%08x LINK_M2 0x%08x LINK_N2 0x%08x\n"
             "PIPECONF 0x%08x VRR_CTL 0x%08x\n",
             hz_x100 / 100, hz_x100 % 100, frames, ns / 1000000,
             r[0x60000 / 4], r[0x60004 / 4], r[0x60008 / 4],
             r[0x6000c / 4], r[0x60010 / 4], r[0x60014 / 4],
             r[0x60030 / 4], r[0x60034 / 4], r[0x60040 / 4], r[0x60044 / 4],
             r[0x60070 / 4], r[0x60074 / 4], r[0x60078 / 4], r[0x6007c / 4],
             r[0x70008 / 4], (mmio->getLength() > 0x60420 ? r[0x60420 / 4] : 0));
    return SYSCTL_OUT(req, buf, strlen(buf));
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_drrs_info, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED,
            0, 0, nvaccel_drrs_info_sysctl, "A", "Transcoder A DRRS and timing registers (root only)");
// <backlight> The panel's brightness (2026-11-17): the firmware leaves the eDP backlight on the south display PWM,
// controller 0 (BXT_BLC_PWM_CTL 0xc8250 enabled, FREQ 0xc8254, DUTY 0xc8258), at 100%, and nothing in macOS drives it.
// This is the only register the accelerator writes outside the GPU's own path: DUTY of controller 0, as per mille of
// FREQ, and only while that controller is enabled. Reads give the current per mille. Never below 10 per mille (1%),
// so a mistyped value cannot black the panel out. Any user may write it (a brightness shortcut needs no sudo).
static int nvaccel_backlight_sysctl SYSCTL_HANDLER_ARGS
{
    if (!gXeMmio || gXeMmio->getLength() < 0xc9000) return ENOENT;
    volatile uint32_t *r = (volatile uint32_t *)gXeMmio->getVirtualAddress();
    const uint32_t ctl = r[0xc8250 / 4], freq = r[0xc8254 / 4];
    if (!(ctl & 0x80000000u) || !freq) return ENODEV;
    int pm = (int)((uint64_t)r[0xc8258 / 4] * 1000 / freq);
    const int err = sysctl_handle_int(oidp, &pm, 0, req);
    if (err || !req->newptr) return err;
    if (pm < 10) pm = 10;
    if (pm > 1000) pm = 1000;
    r[0xc8258 / 4] = (uint32_t)((uint64_t)freq * (unsigned)pm / 1000);
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_backlight, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_ANYBODY | CTLFLAG_LOCKED, 0, 0, nvaccel_backlight_sysctl, "I",
            "panel brightness, per mille of the PWM period (10-1000)");
// </backlight>
// I-119: the GOP maps the scanout buffer in the GGTT with PAT 0 (write-back); the display engine reads memory around
// that cache, so lines our copy keeps rewriting (around a moving cursor) reach the panel late. Writing 0-3 here moves
// the scanout's PTEs to that PAT index (1 = write-through, as i915 maps scanout); reading gives the first PTE's index.
static int nvaccel_fb_pat_sysctl SYSCTL_HANDLER_ARGS
{
    if (!gXeMmio || gXeMmio->getLength() < 0x1000000) return ENOENT;
    volatile uint32_t *r = (volatile uint32_t *)gXeMmio->getVirtualAddress();
    volatile uint64_t *gtt = (volatile uint64_t *)((volatile uint8_t *)r + 0x800000);
    const int p = gIopVblPipe < 0 ? 0 : gIopVblPipe;
    const uint32_t surf = r[(0x7019C + p * 0x1000) / 4] & ~0xfffu;
    const uint64_t bytes = (uint64_t)(r[(0x70188 + p * 0x1000) / 4] & 0x7ff) * 64 * (((r[(0x70190 + p * 0x1000) / 4] >> 16) & 0xfff) + 1);
    const uint32_t first = surf >> 12, n = (uint32_t)((bytes + 4095) >> 12);
    if (!n || (uint64_t)(first + n) * 8 > 0x800000) return EINVAL;
    int pat = (int)((gtt[first] >> 52) & 3);
    int err = sysctl_handle_int(oidp, &pat, 0, req);
    if (err || !req->newptr) return err;
    if (pat < 0 || pat > 3) return EINVAL;
    for (uint32_t i = 0; i < n; i++) {
        const uint64_t v = gtt[first + i];
        if (v & 1) gtt[first + i] = (v & ~(3ull << 52)) | ((uint64_t)pat << 52);
    }
    (void)gtt[first + n - 1];
    r[0x101008 / 4] = 1;   // GFX_FLSH_CNTL: GGTT TLB invalidate
    r[0xcee8 / 4] = 1;     // GuC TLB invalidate (GuC is on)
    ALOG("iop: scanout GGTT 0x%x, %u PTEs now PAT %d", surf, n, pat);
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_fb_pat, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, 0, 0, nvaccel_fb_pat_sysctl, "I", "PAT index of the scanout buffer's GGTT entries (write 0-3)");

// I-119: read-only view of the eDP sink's DPCD (native AUX reads on AUX A, as i915 sends them on display 14), to
// compare the link/panel setup the GOP leaves with NVIDIA's. 256 bytes from dpcd_addr, then one status byte per 16:
// 0 ok, 1 timeout, 2 receive error, 3 not acked, 4 short reply.
static int gDpcdAddr;
static volatile SInt32 gDpcdBusy;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_dpcd_addr, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gDpcdAddr, 0, "first DPCD address of the dpcd window");
static int nvXeAuxRead16(volatile uint32_t *r, uint32_t addr, uint8_t *out)
{
    volatile uint32_t *ctl = &r[0x64010 / 4], *data = &r[0x64014 / 4];
    for (int tries = 0; tries < 3; tries++) {
        data[0] = (0x9u << 28) | ((addr & 0xfffff) << 8) | 15;   // native read, 16 bytes
        const uint32_t pw = *ctl & (1u << 19);                   // keep the power request the GOP set
        *ctl = pw | (1u << 31) | (1u << 30) | (1u << 28) | (3u << 26) | (1u << 25) | (4u << 20) | ((18 - 1) << 5) | (32 - 1);
        uint32_t st = 0;
        for (int us = 0; us < 10000; us += 10) { st = *ctl; if (!(st & (1u << 31))) break; IODelay(10); }
        *ctl = pw | (st & ((1u << 30) | (1u << 28) | (1u << 25)));  // clear done and error bits
        if (st & (1u << 31)) return 1;
        if (st & (1u << 28)) { IODelay(500); continue; }
        if (st & (1u << 25)) return 2;
        uint8_t b[20];
        for (int i = 0; i < 5; i++) { const uint32_t v = data[i]; b[4*i] = v >> 24; b[4*i+1] = v >> 16; b[4*i+2] = v >> 8; b[4*i+3] = v; }
        if ((b[0] >> 4) != 0) return 3;
        if (((st >> 20) & 0x1f) < 17) return 4;
        for (int i = 0; i < 16; i++) out[i] = b[1 + i];
        return 0;
    }
    return 1;
}
static int nvaccel_dpcd_sysctl SYSCTL_HANDLER_ARGS
{
    uint8_t buf[256 + 16];
    if (!gXeMmio || gXeMmio->getLength() < 0x80000 || gDpcdAddr < 0 || gDpcdAddr > 0xfff00) return ENOENT;
    if (!OSCompareAndSwap(0, 1, &gDpcdBusy)) return EBUSY;
    volatile uint32_t *r = (volatile uint32_t *)gXeMmio->getVirtualAddress();
    for (int c = 0; c < 16; c++) {
        for (int i = 0; i < 16; i++) buf[16 * c + i] = 0;
        buf[256 + c] = (uint8_t)nvXeAuxRead16(r, (uint32_t)gDpcdAddr + 16 * c, &buf[16 * c]);
    }
    gDpcdBusy = 0;
    return SYSCTL_OUT(req, buf, sizeof buf);
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_dpcd, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0, nvaccel_dpcd_sysctl, "S", "256 DPCD bytes from dpcd_addr, then 16 status bytes");

static void nvXeVblSysctls(void)
{
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_vblsync);   sysctl_register_oid(&sysctl__debug_nvaccel_iop_copy_us);
    if (!gIopCapBuf) gIopCapBuf = (unsigned *)IOMalloc((size_t)kIopCap * kIopCap * 4);
    if (!gIopCapBuf2) gIopCapBuf2 = (unsigned *)IOMalloc((size_t)kIopCap * kIopCap * 4);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_clflush);   sysctl_register_oid(&sysctl__debug_nvaccel_iop_capbuf); sysctl_register_oid(&sysctl__debug_nvaccel_iop_capbuf2); sysctl_register_oid(&sysctl__debug_nvaccel_iop_cap_delay_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_cap_x);     sysctl_register_oid(&sysctl__debug_nvaccel_iop_cap_y);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_cap_arm);   sysctl_register_oid(&sysctl__debug_nvaccel_iop_cap_seq);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_copy_us_max); sysctl_register_oid(&sysctl__debug_nvaccel_iop_vbl_wait_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_vbl_pipe);  sysctl_register_oid(&sysctl__debug_nvaccel_iop_vbl_hit);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_vbl_miss);
    sysctl_register_oid(&sysctl__debug_nvaccel_mmio_addr);     sysctl_register_oid(&sysctl__debug_nvaccel_mmio_win); sysctl_register_oid(&sysctl__debug_nvaccel_drrs_info); sysctl_register_oid(&sysctl__debug_nvaccel_backlight); sysctl_register_oid(&sysctl__debug_nvaccel_fb_pat); sysctl_register_oid(&sysctl__debug_nvaccel_dpcd_addr); sysctl_register_oid(&sysctl__debug_nvaccel_dpcd);
}
static uint64_t nvXeUs(uint64_t t0) { uint64_t ns; absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns); return ns / 1000; }
static inline uint32_t nvXeHeadFrameUs(unsigned head);
// Waits (at most two refreshes and a quarter) until the transcoder showing an h-line mode is in vblank. Read-only: TRANSCONF, TRANS_VTOTAL
// and PIPEDSL of pipes A-D on display version 12 and later; XeGfx leaves the display to the firmware's mode.
static bool nvXeWaitVblank(IOPCIDevice *pci, unsigned h)
{
    if (!pci) return false;
    if (!gXeMmio) gXeMmio = pci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache);
    if (!gXeMmio || gXeMmio->getLength() < 0x80000) return false;
    volatile uint32_t *r = (volatile uint32_t *)gXeMmio->getVirtualAddress();
    int p = gIopVblPipe;
    if (p < 0 || !(r[(0x70008 + p * 0x1000) / 4] & 0x80000000u) || (r[(0x6000C + p * 0x1000) / 4] & 0xffff) + 1 != h) {
        p = -1;
        for (int i = 0; i < 4 && p < 0; i++)
            if ((r[(0x70008 + i * 0x1000) / 4] & 0x80000000u) && (r[(0x6000C + i * 0x1000) / 4] & 0xffff) + 1 == h) p = i;
        if (p != gIopVblPipe) ALOG("iop: Intel panel %u lines: copies follow pipe %c's scanline", h, p < 0 ? '?' : 'A' + p);
        gIopVblPipe = p;
        if (p < 0) return false;
    }
    volatile uint32_t *dsl = &r[(0x70000 + p * 0x1000) / 4];
    const uint64_t t0 = mach_absolute_time(), limitUs = nvXeHeadFrameUs(4u) * 9ull / 4ull;   // a dead pipe never gets there; IOSleep may miss one vblank
    for (;;) {
        const unsigned line = *dsl & 0xfffff;
        if (line >= h) break;
        const uint64_t us = nvXeUs(t0);
        if (us > limitUs) { gIopVblWaitUs = (int)us; return false; }
        // the vblank is a few dozen lines: sleep only while it is far away
        if (h - line > h / 3) IOSleep(1); else IODelay(5);
    }
    gIopVblWaitUs = (int)nvXeUs(t0);
    return true;
}
static int nvSurfGpuIsOn(void);
#include "xeflip_glue.inc"   // <xeflip> zero-copy scan-out on the Intel panel
// </wtl>
#endif
#ifndef XEFLIP_TRY
#define XEFLIP_TRY(a, fb, head, s, pipe, txn, origSid) false
#endif
#ifndef XEFLIP_BUSY
#define XEFLIP_BUSY(pipe, txnId) false
#endif
static IOReturn nvPresentFrame(NVDisplayPipe *pipe, NVAccel *a, IOService *fb, unsigned head, IOSurface *s, OSObject *ro, IOAccelDisplayPipeTransaction2 *txn);
// Every panel transaction that nvXeFlip does not queue is complete when performTransaction returns: a copied or dropped
// frame, an error, or no picture at all. The frame before it may have completed early and still be on its way to the
// panel; its surface becomes free with this completion, so wait for the worker first. The presenting thread waits for the
// same worker in nvXeFlip and nvXeFlipHome; no lock is held here, and with an idle worker this is one read.
static void nvPanelSettle(unsigned head)
{
#ifdef NMX_XEGFX
    if (head == 4 && xfAsyncAnyBusy()) xfAsyncDrain(false);
#endif
}
#ifdef NMX_XEGFX
static bool hdmiFbOnline(IOService *fb)
{
    if (!fb) return false;
    OSObject *on = fb->copyProperty("XIFBOnline");
    const bool ok = (on == kOSBooleanTrue);
    OSSafeReleaseNULL(on);
    return ok;
}
static void hdmiPresent(NVDisplayPipe *pipe, IOSurface *s, NVAccel *a, IOService *expected);
#include "hdmi_async.inc"
static void hdmiPresent(NVDisplayPipe *pipe, IOSurface *s, NVAccel *a, IOService *expected)
{
    NVAccel *live = NVAccel::retainLive();
    if (!live || live != a) { if (live) live->release(); return; }
    if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
        __atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0) { live->release(); return; }
    unsigned head = 0;
    IOService *fb = live->pipeFramebuffer(pipe, &head);
    if (fb == expected && head == 3 && gNvIop) {
        if (hdmiFbOnline(fb))
            nvPresentFrame(pipe, live, fb, head, s, nullptr, nullptr);
        else
            __atomic_store_n(&gXeHdmiOnline, 0u, __ATOMIC_RELEASE);
    }
    live->release();
}
// In this order: a mode change that begins later raises the number, one that is under way is seen.
static void hdmiStampNow(HdmiFrameStamp &t, IOService *fb)
{
    t.taken = true;
    t.mode = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
    t.changing = HDMI_MODE_CHANGING();
    t.hdr10 = HdmiB::shownHdr10(fb);
}
// Validate the selected packing before replacing a queued frame.
static bool hdmiStampFits(HdmiFrameStamp &t, IOSurface *s, IOService *fb)
{
    t.format = s->getPixelFormat();
    unsigned fmt = t.format;
    if (IOSurface *alt = nvXeScaleLookup(s->getSurfaceID())) {
        if (alt->getWidth() == s->getWidth() && alt->getHeight() == s->getHeight())
            fmt = alt->getPixelFormat();
        ((OSObject *)alt)->release();
    }
    const bool ok = fmt == NV_IOP_FMT_BGRA || fmt == NV_IOP_FMT_L10R;
    if (!ok) ALOG("HDMI refusing surface 0x%x format 0x%08x, need BGRA or l10r", s->getSurfaceID(), fmt);
    return ok && t.hdr10 == HdmiB::shownHdr10(fb);
}
#endif
IOReturn NVDisplayPipe::performTransaction(IOAccelDisplayPipeTransaction2 *txn)
{
    NVPIPE_CNT(gCntPipePerform);
    if (!gNvIop) return (IOReturn)0xe00002c7;
    if (!txn) NVIOP_FAIL(kIOReturnBadArgument, "performTransaction(NULL)");
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    unsigned head = 0;
    IOService *fb = a ? a->pipeFramebuffer(this, &head) : nullptr;
    if (!fb) NVIOP_FAIL(kIOReturnNotAttached, "no accelerator, or pipe %p drives a framebuffer that is none of ours", this);
#ifdef NMX_XEGFX
    // The display can change the curve on its own at any time: read it before anything else of the frame.
    HdmiFrameStamp stamp = {};
    if (head == 3 && nvaccel_hdr()) hdmiStampNow(stamp, fb);
#endif

    IOSurface *s  = txn->getPlaneIOSurface(0, 0);
    OSObject  *ro = txn->getPlaneResource(0, 0);
    if (!s && !ro) { OSAddAtomic64(1, &gCntIopEmpty); nvPanelSettle(head); return kIOReturnSuccess; }
#ifdef NMX_XEGFX
    // Defense-in-depth against unpaired displayModeWillChange across display-only wake (#289):
    // if gDisplayModeChanging stayed stuck > 3 s while Pipe A is live and WindowServer is actively presenting,
    // clear the stale lock and re-enable the accelerator instead of dropping every mark/frame.
    if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 &&
        __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) == 0u) {
        volatile xf_u8 *chkBar = gXf.bar
            ? gXf.bar
            : ((gXeMmio && gXeMmio->getLength() >= 0x1000000) ? (volatile xf_u8 *)gXeMmio->getVirtualAddress() : nullptr);
        if (chkBar && xf_pipe_on(chkBar, 0)) {
            uint64_t nowNs = 0ull;
            absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
            if (xfPipeModeChangeStale(1, nowNs, __atomic_load_n(&gDisplayModeChangeStartNs, __ATOMIC_ACQUIRE), 1)) {
                nvXeAccelDidWake(a, "staleDisplayModeChangeRecovery", true, true);
                if (stamp.taken) hdmiStampNow(stamp, fb);   // nothing was changing: this frame counts
            }
        }
    }
#endif
#ifdef NMX_XEGFX
    if (head == 3 && fb->metaCast("XeGfxHDMIFramebuffer")) {
        const bool onlineNow = hdmiFbOnline(fb);
        if (!onlineNow)
            __atomic_store_n(&gXeHdmiOnline, 0u, __ATOMIC_RELEASE);
        if (stamp.changing || __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
            __atomic_load_n(&hdmiStopped, __ATOMIC_ACQUIRE) != 0 ||
            !onlineNow) {
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
        if (s) {
            if ((stamp.taken && !hdmiStampFits(stamp, s, fb)) || !hdmiSubmit(this, s, a, fb, stamp)) OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
        // Resource-only HDMI path: reserve hdmiPipe/hdmiInRun under hdmiLock so drain/shutdown tracks it.
        if (!hdmiSyncEnter(this)) return kIOReturnBusy;
        const IOReturn rr = nvPresentFrame(this, a, fb, head, s, ro, txn);
        hdmiSyncLeave();
        return rr;
    }
#endif
    return nvPresentFrame(this, a, fb, head, s, ro, txn);
}
static IOReturn nvPresentFrame(NVDisplayPipe *pipe, NVAccel *a, IOService *fb, unsigned head, IOSurface *s, OSObject *ro, IOAccelDisplayPipeTransaction2 *txn)
{
    const unsigned int origSid = s ? s->getSurfaceID() : 0u;
#ifdef NMX_XEGFX
    const uint32_t copyEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
    const uint32_t enableEpoch = __atomic_load_n(&gSurfEnableEpoch, __ATOMIC_ACQUIRE);
    IOSurface *submitted = s;
    // Resource-only transactions can reach hdmiSyncEnter, but expose no SID or completion fence.
    // Keep the previous HDMI frame instead of sampling an unfenced vm->fKva.
    if (head == 3 && fb->metaCast("XeGfxHDMIFramebuffer") &&
        (!origSid || HDMI_MODE_CHANGING())) {
        OSAddAtomic64(1, &gHdmiDropped);
        return kIOReturnSuccess;
    }
    IOSurface *scaledComp = nullptr;
    if (s && (head == 4 || head == 3)) {
        scaledComp = nvXeScaleLookup(origSid);
        // HDMI only takes a same-size stand-in for a capture-protected surface, never the panel's scaled picture.
        if (scaledComp && (head == 4 || (scaledComp->getWidth() == s->getWidth() && scaledComp->getHeight() == s->getHeight())))
            s = scaledComp;
    }
    struct XeScaleGuard {
        IOSurface *p;
        ~XeScaleGuard() { if (p) ((OSObject *)p)->release(); }
    } xeScaleGuard = { scaledComp };
    (void)xeScaleGuard;
#endif

    const volatile unsigned int *src = nullptr; unsigned w = 0, h = 0, pitch = 0; bool fromRes = false, from10 = false;
    uint64_t gpuWaitUs = 0;
    NVResource *res = OSDynamicCast(NVResource, ro);
    NVVidMemory *vm = res ? nvres_vidmem(res) : nullptr;
    static SInt32 gIopK6Logs;
    if (gIopK6Logs < 6) {
        OSIncrementAtomic(&gIopK6Logs);
        const unsigned char *kr = (const unsigned char *)res;
        ALOG("iop: K6 plane 0: surface %s id 0x%x %ux%u row %u fmt 0x%08x | resource %s w %u h %u +0xb8 %u +0xc0 %u vidmem %llu bytes kva %d scanout %d",
             s ? "yes" : "NO", s ? (unsigned)s->getSurfaceID() : 0u, s ? (unsigned)s->getWidth() : 0u, s ? (unsigned)s->getHeight() : 0u,
             s ? (unsigned)s->getBytesPerRow() : 0u, s ? (unsigned)s->getPixelFormat() : 0u,
             ro ? ro->getMetaClass()->getClassName() : "(none)",
             res ? (unsigned)*(const volatile unsigned short *)(kr + 0xb0) : 0u, res ? (unsigned)*(const volatile unsigned short *)(kr + 0xb2) : 0u,
             res ? *(const volatile unsigned int *)(kr + 0xb8) : 0u, res ? *(const volatile unsigned int *)(kr + 0xc0) : 0u,
             vm ? (unsigned long long)vm->fBytes : 0ull, (vm && vm->fKva) ? 1 : 0, vm ? (int)vm->fScanout : -1);
    }
    if (s && ((txn && XEFLIP_TRY(a, fb, head, s, pipe, txn, origSid)) || nvAccelIopFlip(fb, head, s, pipe))) {
        OSAddAtomic64(1, &gCntIopSrcSurf); OSAddAtomic64(1, &gCntIopOk); OSAddAtomic64(1, &gCntIopOkHead[head]);
        return kIOReturnSuccess;
    }
    nvPanelSettle(head);
    if (!s && vm && vm->fKva) {
        const unsigned char *rr = (const unsigned char *)res;
        w     = *(const volatile unsigned short *)(rr + 0xb0);
        h     = *(const volatile unsigned short *)(rr + 0xb2);
        pitch = *(const volatile unsigned int   *)(rr + 0xb8);
        if ((unsigned long long)pitch < 4ull * w) NVIOP_FAIL(kIOReturnBadArgument, "resource %ux%u: +0xb8 reads %u, which is not a row pitch (need >= %u) — not a surface buffer", w, h, pitch, 4u * w);
        if ((unsigned long long)h * pitch > vm->fBytes) NVIOP_FAIL(kIOReturnOverrun, "resource %ux%u pitch %u exceeds its %llu bytes", w, h, pitch, (unsigned long long)vm->fBytes);
        src = (const volatile unsigned int *)vm->fKva; fromRes = true;
    } else if (s) {
        // A copied frame must come from the surface's newest pixels. Copying while they were still only in VRAM put a
        // stale, one-colour buffer on the panel every other frame: full-screen flicker, 5 of 40 flicker recordings
        // (1.13-1.14.1), nvaccel_iop_blank about half of every copied frame, never on machines whose frames all flip.
        // Such a frame now keeps the previous picture on the panel instead.
        bool hdmi = false;
        unsigned hdmiWaitMs = 70u;
#ifdef NMX_XEGFX
        hdmi = head == 3;
        if (hdmi) {
            const uint32_t hdmiFrameUs = nvXeRefreshHeadFrameUs(fb, 3u, true);
            hdmiWaitMs = xfHdmiWaitMs(hdmiFrameUs);
        }
#endif
        const uint64_t waitAbs = mach_absolute_time();
        if (!nvSurfWaitReady(origSid ? origSid : s->getSurfaceID(), hdmi, hdmiWaitMs) || !nvAccelSurfCopyReady(s, head)) return kIOReturnSuccess;
        gpuWaitUs = nvXeUs(waitAbs);
        const unsigned fmt = s->getPixelFormat();
        from10 = (fmt == NV_IOP_FMT_L10R);
        if (fmt != NV_IOP_FMT_BGRA && !from10) NVIOP_FAIL(kIOReturnUnsupported, "surface 0x%x format 0x%08x is not BGRA or l10r", s->getSurfaceID(), fmt);
        const unsigned long long W = s->getWidth(), H = s->getHeight(), P = s->getBytesPerRow();
        if (!W || !H || P < 4 || W > 16384 || H > 16384 || P > 16384ull * 8) NVIOP_FAIL(kIOReturnBadArgument, "surface geometry %llux%llu pitch %llu", W, H, P);
        if (P < 4 * W || (P & 3)) NVIOP_FAIL(kIOReturnBadArgument, "surface %llux%llu: row pitch %llu is under 4*W or not word-aligned", W, H, P);
        IOMemoryDescriptor *md = s->getMemoryDescriptor();
        if (!md) NVIOP_FAIL(kIOReturnNoMemory, "surface 0x%x has no memory descriptor", s->getSurfaceID());
        src = (const volatile unsigned int *)pipe->iopMapSurface(s->getSurfaceID(), md, H * P);
        if (!src) NVIOP_FAIL(kIOReturnVMError, "surface 0x%x would not prepare/map %llu bytes", s->getSurfaceID(), H * P);
        w = (unsigned)W; h = (unsigned)H; pitch = (unsigned)P;
    } else {
        NVIOP_FAIL(kIOReturnUnsupported, "plane resource %p is not an NVResource with a CPU mapping, and there is no IOSurface", ro);
    }
    if (!w || !h || pitch < 4) NVIOP_FAIL(kIOReturnBadArgument, "source geometry %ux%u pitch %u", w, h, pitch);

    struct NVRMVramRequest q;
    for (unsigned i = 0; i < sizeof q; i++) ((volatile unsigned char *)&q)[i] = 0;
    q.version = NVRM_VRAM_ABI_VERSION;
#ifdef NMX_XEGFX
    const bool hdmiHead = (head == 3 && fb->metaCast("XeGfxHDMIFramebuffer") != nullptr);
    if (hdmiHead) {
        // Pre-resolve flip symbol before backbuffer acquisition so commit/abort cannot fail on OOM.
        if (!a->ensureHdmiFlipSym()) {
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
        q.flags = NVRM_SCANOUT_FLAG_BACKBUFFER | (hdmiActive.hdr10 ? NVRM_SCANOUT_FLAG_HDR10 : 0u);
    }
#endif
    IOReturn ret = a->askFramebufferForScanout(&q, fb);
#ifdef NMX_XEGFX
    if (hdmiHead && ret == kIOReturnNotReady) {
        OSAddAtomic64(1, &gHdmiDropped);
        return kIOReturnSuccess;
    }
    // Require allocationCookie != 0 to confirm double-buffer provider ABI before arming commit/abort.
    const bool hdmiDoubleBuf = (hdmiHead && ret == kIOReturnSuccess && q.allocationCookie != 0ull);
    struct HdmiFlipGuard {
        NVAccel *a;
        IOService *fb;
        NVRMVramRequest *q;
        bool armed;
        IOReturn commit() {
            if (!armed) return kIOReturnSuccess;
            armed = false;
            q->flags = NVRM_HDMI_FLIP_COMMIT;
            return a->flipHdmiScanout(q, fb);
        }
        ~HdmiFlipGuard() {
            if (!armed) return;
            armed = false;
            q->flags = NVRM_HDMI_FLIP_ABORT;
            a->flipHdmiScanout(q, fb);
        }
    } hdmiGuard = { a, fb, &q, hdmiDoubleBuf };
    // The display gave this buffer for the frame's curve, and changes it only after the cookie is back.
    const bool hdmiHdr10 = hdmiDoubleBuf && hdmiActive.hdr10;
    // A same-size stand-in can have different packing. Validate each
    // surface against its own snapshot, including after the copy.
    const auto hdmiFormatsCurrent = [&]() {
        return !hdmiActive.taken || (submitted && submitted->getPixelFormat() == hdmiActive.format &&
                                     s && s->getPixelFormat() == (from10 ? NV_IOP_FMT_L10R : NV_IOP_FMT_BGRA));
    };
#else
    const bool hdmiHdr10 = false;
#endif
    if (ret != kIOReturnSuccess || !q.kva || q.pitch < 4 || !q.height || !q.width) NVIOP_FAIL(kIOReturnNotReady, "framebuffer would not describe its scanout (0x%x kva %p pitch %u)", (unsigned)ret, q.kva, q.pitch);
#ifdef NMX_XEGFX
    if (hdmiHead) {
        // A direct front-buffer copy cannot be rolled back after a failed verification.
        if (!hdmiDoubleBuf) {
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
        if (hdmiActive.taken && (HdmiB::shownHdr10(fb) != hdmiHdr10 || copyEpoch != hdmiActive.mode ||
                                 !hdmiCopyCurrent(copyEpoch) || !hdmiFormatsCurrent())) {
            OSAddAtomic64(1, &gCntHdmiCopyRaced);
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
        if (q.pitch < 4ull * q.width || (q.pitch & 3u) != 0u ||
            (unsigned long long)q.height * q.pitch > q.actualSize)
            NVIOP_FAIL(kIOReturnOverrun, "hdmi scanout %ux%u pitch %u invalid for actualSize %llu", q.width, q.height, q.pitch, (unsigned long long)q.actualSize);
    }
#endif
    if (from10 && (q.pitch < 4ull * q.width || (q.pitch & 3))) NVIOP_FAIL(kIOReturnBadArgument, "l10r scanout pitch %u is under 4*%u or not word-aligned", q.pitch, q.width);

    nvAccelIopHome(fb, head);
    const unsigned words = (((pitch < q.pitch) ? pitch : q.pitch) & ~3u) / 4;
    const unsigned spr = pitch / 4, dpr = q.pitch / 4;
    volatile unsigned int *d = (volatile unsigned int *)q.kva;
#ifdef NMX_XEGFX
    uint64_t hdmiStart = 0;
    const uint32_t hdmiCopySid = (hdmiHead && s) ? (uint32_t)(origSid ? origSid : s->getSurfaceID()) : 0u;
    uint64_t hdmiReadyGen = ~0ull;
    struct HdmiCopyHoldGuard {
        uint32_t sid;
        void release() {
            if (!sid) return;
            const uint32_t held = sid;
            sid = 0u;
            xfHdmiCopyHoldClear(held);
        }
        ~HdmiCopyHoldGuard() { release(); }
    } hdmiCopyHold = { 0u };
    if (hdmiCopySid != 0u) {
        xfHdmiCopyHoldSet(hdmiCopySid);
        hdmiCopyHold.sid = hdmiCopySid;
        // Publish gHdmiCopySid BEFORE snapshotting write-gen + !pending under gSurfPendLock:
        // guarantees any racing producer either blocks in xfScanoutHoldWait or fails post-copy verify.
        if (!nvSurfSnapshotReadyGen(hdmiCopySid, &hdmiReadyGen)) {
            hdmiCopyHold.release();
            OSAddAtomic64(1, &gCntHdmiCopyRaced);
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
    }
#endif
    if (head == 4 && w == 1920 && h == 1080 && pitch == 7680) OSAddAtomic64(1, &gPanel1080);
    if (w != q.width || h != q.height) {
        // Scaled HiDPI mode active while xeflip is temporarily off (e.g. during boot confirmation): nearest-neighbor blit
        if (q.pitch < 4ull * q.width || (q.pitch & 3)) NVIOP_FAIL(kIOReturnBadArgument, "scaled scanout pitch %u is under 4*%u or not word-aligned", q.pitch, q.width);
        for (unsigned y = 0; y < q.height; y++) {
            const unsigned sy = (unsigned)(((unsigned long long)y * h) / q.height);
            const volatile unsigned int *sp = src + (unsigned long)sy * spr;
            volatile unsigned int *dp = d + (unsigned long)y * dpr;
            if (from10 && !hdmiHdr10)
                for (unsigned x = 0; x < q.width; x++)
                    dp[x] = nv_iop_l10r_to_x8r8g8b8(sp[(unsigned)(((unsigned long long)x * w) / q.width)]);
            else if (hdmiHdr10 && !from10)
                for (unsigned x = 0; x < q.width; x++)
                    dp[x] = nv_iop_pq_bgra_to_l10r(sp[(unsigned)(((unsigned long long)x * w) / q.width)]);
            else
                for (unsigned x = 0; x < q.width; x++)
                    dp[x] = sp[(unsigned)(((unsigned long long)x * w) / q.width)];
        }
    } else
#ifdef NMX_XEGFX
    if (hdmiHdr10) {
        hdmiStart = mach_absolute_time();
        for (unsigned y = 0; y < h; ++y) {
            const volatile unsigned *sp = src + (unsigned long)y * spr;
            volatile unsigned *dp = d + (unsigned long)y * dpr;
            if (from10)
                memcpy((void *)dp, (const void *)sp, (size_t)w * 4u);
            else
                for (unsigned x = 0; x < w; ++x)
                    dp[x] = nv_iop_pq_bgra_to_l10r(sp[x]);
        }
    } else if (head == 3 && !from10) {
        hdmiStart = mach_absolute_time();
        if (pitch == q.pitch) {
            memcpy((void *)d, (const void *)src, (size_t)h * pitch);
        } else {
            const size_t rowBytes = (size_t)words * 4u;
            for (unsigned y = 0; y < h; y++)
                memcpy((void *)(d + (unsigned long)y * dpr), (const void *)(src + (unsigned long)y * spr), rowBytes);
        }
    } else if (head == 4 && gIopVblSync) {
        nvXeIopCapture(d, dpr, w, h, 2);
        (void)nvXeRefreshHeadFrameUs(fb, 4u, false);   // the wait's limit: a refused frame never reaches nvXeFlip's read of the rate
        OSAddAtomic64(1, nvXeWaitVblank(a->fPCI, h) ? &gCntIopVblHit : &gCntIopVblMiss);
        nvXeIopCapture(d, dpr, w, h, 3);   // anything written into the panel during the vblank (a kernel cursor) shows here
        const uint64_t t0 = mach_absolute_time();
        if (gIopClflush) nvXeIopClflush(src, (size_t)h * pitch);
        if (from10) nv_iop_narrow_l10r_rect(d, dpr, src, spr, w, h);
        else if (pitch == q.pitch) memcpy((void *)d, (const void *)src, (size_t)h * pitch);
        else for (unsigned y = 0; y < h; y++)
            memcpy((void *)(d + (unsigned long)y * dpr), (const void *)(src + (unsigned long)y * spr), (size_t)words * 4);
        gIopCopyUs = (int)nvXeUs(t0);
        nvXeIopCapture(d, dpr, w, h, 1);
        nvXeIopCapLater(d, dpr, src, spr, w, h);
        if (gIopCopyUs > gIopCopyUsMax) gIopCopyUsMax = gIopCopyUs;
    } else
#endif
    if (from10) {
        // l10r is ARGB2101010; keep each channel's top eight bits without copying row padding.
        nv_iop_narrow_l10r_rect(d, dpr, src, spr, w, h);
    } else {
        for (unsigned y = 0; y < h; y++) {
            const volatile unsigned int *sp = src + (unsigned long)y * spr;
            volatile unsigned int *dp = d + (unsigned long)y * dpr;
            for (unsigned x = 0; x < words; x++) dp[x] = sp[x];
        }
    }
#ifdef NMX_XEGFX
    // HDMI always wrote the framebuffer, regardless of the source IOSurface seed.
    if (head == 3) __asm__ __volatile__("sfence" ::: "memory");
    const uint64_t hdmiCopyUs = hdmiStart ? nvXeUs(hdmiStart) : 0;
    if (hdmiStart) OSAddAtomic64((SInt64)hdmiCopyUs, &gHdmiCopyUs);
    if (hdmiCopyHold.sid != 0u) {
        const bool copyClean = nvSurfVerifyReadyGen(hdmiCopySid, hdmiReadyGen);
        hdmiCopyHold.release();
        if (!copyClean) {
            OSAddAtomic64(1, &gCntHdmiCopyRaced);
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
    }
    if (hdmiDoubleBuf) {
        if (!hdmiFormatsCurrent() || !nvSurfGpuIsOn() ||
            __atomic_load_n(&gSurfEnableEpoch, __ATOMIC_ACQUIRE) != enableEpoch ||
            !hdmiCopyCurrent(copyEpoch)) {
            OSAddAtomic64(1, &gCntHdmiCopyRaced);
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
        if (hdmiGuard.commit() == kIOReturnSuccess) {
            OSAddAtomic64(1, &hdmiFlips);
            static uint64_t lastAbs;   // only the second display's worker comes here
            const uint64_t nowAbs = mach_absolute_time(), subAbs = hdmiCurAbs;
            const uint32_t us = nvXeHeadFrameUs(3u);
            const bool missed = lastAbs && xfMissedVblank(nvXeUsBetween(lastAbs, subAbs), nvXeUsBetween(lastAbs, nowAbs), us);
            if (missed) OSAddAtomic64(1, &gHdmiMissed);
            const uint64_t beforeAbs = lastAbs ? lastAbs : subAbs;
            lastAbs = nowAbs;
            nvXeLiftFrame(1u, gpuWaitUs, xfCpuPartUs(nvXeUsBetween(beforeAbs, subAbs), us) + hdmiCopyUs, missed, us);
        } else {
            OSAddAtomic64(1, &gHdmiDropped);
            return kIOReturnSuccess;
        }
    }
    if (head == 4) nvXeFlipHome();   // <xeflip> the frame just copied is in the boot framebuffer: show that again
#endif
    if (from10) OSAddAtomic64(1, &gCntIopL10r);
    OSAddAtomic64(1, fromRes ? &gCntIopSrcRes : &gCntIopSrcSurf);
    const SInt64 n = OSAddAtomic64(1, &gCntIopOk);
    const SInt64 nh = OSAddAtomic64(1, &gCntIopOkHead[head]);
    unsigned nz = 0, varied = 0; const unsigned first = src[0] & 0xffffffu;
    for (unsigned i = 0; i < 8; i++) for (unsigned j = 0; j < 8; j++) {
        unsigned sx = (w * (2 * j + 1)) / 16; if (sx >= spr) sx = spr - 1;
        const unsigned v = src[(unsigned long)((h * (2 * i + 1)) / 16) * spr + sx] & 0xffffffu;
        if (v) nz++;
        if (v != first) varied++;
    }
    if (!varied) OSAddAtomic64(1, &gCntIopBlank);
    if ((n <= 3 || n == 600 || nh == 0) && gIopK6Logs < 12) {
        OSIncrementAtomic(&gIopK6Logs);
        ALOG("iop: K6 transaction #%lld (head %u #%lld) on the panel: %ux%u pitch %u from %s — 64 samples: nonzero %u varied %u", (long long)n, head, (long long)nh, w, h, pitch,
             fromRes ? "our VRAM resource" : "the IOSurface's memory", nz, varied);
    }
    return kIOReturnSuccess;
}

static int nvacceliop_sysctl SYSCTL_HANDLER_ARGS
{
    int v = gNvIop;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    NVAccel *a = NVAccel::retainLive();
    if (!a) return ENXIO;
    if (v) {
        OSDictionary *caps = OSDictionary::withCapacity(2);
        if (!caps) { a->release(); return ENOMEM; }
        caps->setObject("DisplayPipeSupported", kOSBooleanTrue);
        caps->setObject("TransactionsSupported", kOSBooleanTrue);
        a->setProperty("IOAccelDisplayPipeCapabilities", caps);
        caps->release();
        for (unsigned i = 0; i < kNvMaxFB; i++)
            if (a->fFBs[i]) a->fFBs[i]->setProperty("XIFBAccelArmed", kOSBooleanTrue);
        if (a->fFB) a->fFB->setProperty("XIFBAccelArmed", kOSBooleanTrue);
        gNvIop = 1;
        ALOG("iop: debug.nvaccel_iop=1 -- capabilities published, transaction hooks OPEN");
    } else {
        gNvIop = 0;
        for (unsigned i = 0; i < kNvMaxFB; i++)
            if (a->fFBs[i]) a->fFBs[i]->removeProperty("XIFBAccelArmed");
        if (a->fFB) a->fFB->removeProperty("XIFBAccelArmed");
        a->removeProperty("IOAccelDisplayPipeCapabilities");
        ALOG("iop: debug.nvaccel_iop=0 -- capabilities removed, transaction hooks answer as the base class");
    }
    a->release();
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_iop, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN,
            NULL, 0, nvacceliop_sysctl, "I",
            "K3: 1 = publish IOAccelDisplayPipeCapabilities and perform display-pipe transactions, 0 = behave as the base class (default)");

// autoarm: the nvacceliop_sysctl enable step, run from the publish callback instead of a sysctl write.
static void nvApplyAutoIop(void)
{
    NVAccel *a = NVAccel::retainLive();
    if (!a || gNvIop) { if (a) a->release(); return; }
    OSDictionary *caps = OSDictionary::withCapacity(2);
    if (!caps) { a->release(); return; }
    caps->setObject("DisplayPipeSupported", kOSBooleanTrue);
    caps->setObject("TransactionsSupported", kOSBooleanTrue);
    a->setProperty("IOAccelDisplayPipeCapabilities", caps);
    caps->release();
    for (unsigned i = 0; i < kNvMaxFB; i++)
        if (a->fFBs[i]) a->fFBs[i]->setProperty("XIFBAccelArmed", kOSBooleanTrue);
    if (a->fFB) a->fFB->setProperty("XIFBAccelArmed", kOSBooleanTrue);
    gNvIop = 1;
    a->release();
    ALOG("iop: autoarm -- capabilities published, transaction hooks OPEN (boot-arg nvaccel_autoarm=1)");
}

#ifdef NMX_XEGFX
static int nvaccel_gva_sysctl SYSCTL_HANDLER_ARGS
{
    int v = gGvaCodec;
    const int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    gGvaCodec = v != 0;
    if (NVAccel *a = NVAccel::retainLive()) { a->publishGvaCodec(gGvaCodec != 0); a->release(); }
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_gva, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, NULL, 0, nvaccel_gva_sysctl, "I",
            "1 = VideoToolbox finds the GPU video codecs in every program (IOGVACodec, XeVADriver.bundle), 0 = only in programs that use Metal");
#endif

static int nvaccelfb_sysctl SYSCTL_HANDLER_ARGS
{
    int v = gNvAccelArmed;
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    return NVAccel::triggerFromSysctl(v);
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccelfb, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN,
            NULL, 0, nvaccelfb_sysctl, "I",
            "register or disarm the framebuffer with the accelerator display machine (0 = disarm, 1 = found_framebuffer, 2 = family sweep, 3 = scanout)");
#define NVACCEL_CNT(nm, var, desc) SYSCTL_QUAD(_debug, OID_AUTO, nm, CTLFLAG_RD | CTLFLAG_LOCKED, (SInt64 *)&var, desc)
NVACCEL_CNT(nvaccel_vm_alloc,         gCntVmAlloc,        "NVVidMemory::allocPhysical successes");
NVACCEL_CNT(nvaccel_vm_alloc_bytes,   gCntVmAllocBytes,   "bytes of VRAM granted to NVVidMemory");
NVACCEL_CNT(nvaccel_vm_dealloc,       gCntVmDealloc,      "NVVidMemory::deallocPhysical calls with a handle");
NVACCEL_CNT(nvaccel_vm_dealloc_bytes, gCntVmDeallocBytes, "bytes of VRAM given back by NVVidMemory");
NVACCEL_CNT(nvaccel_vm_refused,       gCntVmRefused,      "allocPhysical refused by the framebuffer");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_vm_sticky, CTLFLAG_RW | CTLFLAG_LOCKED, &gVmSticky, 0, "1 = a surface keeps its VRAM across the family's dealloc/alloc (the memory the plugin draws into)");
NVACCEL_CNT(nvaccel_vm_parked,        gCntVmParked,       "VRAM kept when the family freed a surface's VRAM");
NVACCEL_CNT(nvaccel_vm_unparked,      gCntVmUnparked,     "allocations answered with the surface's kept VRAM");
NVACCEL_CNT(nvaccel_vm_park_released, gCntVmParkReleased, "kept VRAM released (resource freed or grown)");
NVACCEL_CNT(nvaccel_res_new,          gCntResNew,         "NVResource objects created");
NVACCEL_CNT(nvaccel_res_free,         gCntResFree,        "NVResource objects freed");
NVACCEL_CNT(nvaccel_map_commit,       gCntMapCommit,      "GPU page-table commits (MAP_MEMORY_DMA ok)");
NVACCEL_CNT(nvaccel_map_release,      gCntMapRelease,     "GPU page-table releases (UNMAP_ONLY)");
NVACCEL_CNT(nvaccel_map_free,         gCntMapFree,        "GPU VA ranges freed (nvAccelGpuVaFree)");
NVACCEL_CNT(nvaccel_iop_ok,           gCntIopOk,          "K3: display-pipe transactions copied to the panel");
NVACCEL_CNT(nvaccel_iop_ok_h0,        gCntIopOkHead[0],   "frames copied to head 0's panel");
NVACCEL_CNT(nvaccel_iop_ok_h1,        gCntIopOkHead[1],   "frames copied to head 1's panel");
NVACCEL_CNT(nvaccel_iop_ok_h2,        gCntIopOkHead[2],   "frames copied to head 2's panel");
NVACCEL_CNT(nvaccel_iop_ok_h3,        gCntIopOkHead[3],   "frames copied to head 3's panel");
NVACCEL_CNT(nvaccel_iop_ok_h4,        gCntIopOkHead[4],   "frames copied to head 4 (an Intel built-in panel, NMIntelFB)");
SYSCTL_UINT(_debug, OID_AUTO, nvaccel_heads_published, CTLFLAG_RD | CTLFLAG_LOCKED | CTLFLAG_KERN, &gNvHeadsPublished, 0,
            "bit i = head i's framebuffer has published to the accelerator");
SYSCTL_UINT(_debug, OID_AUTO, nvaccel_heads_registered, CTLFLAG_RD | CTLFLAG_LOCKED, &gNvHeadsRegistered, 0,
            "bit i = head i's framebuffer was handed to the display machine (found_framebuffer)");
SYSCTL_UINT(_debug, OID_AUTO, nvaccel_heads_piped, CTLFLAG_RD | CTLFLAG_LOCKED, &gNvHeadsPiped, 0,
            "bit i = head i has a display pipe that drives ITS OWN framebuffer (pipe+0x98 read back)");
static_assert(kNvMaxFB == 5, "kNvMaxFB changed: add debug.nvaccel_iop_ok_h<i> for every new head");
NVACCEL_CNT(nvaccel_iop_fail,         gCntIopFail,        "K3: transactions refused (see the capped iop: log lines)");
NVACCEL_CNT(nvaccel_iop_empty,        gCntIopEmpty,       "K3: transactions with no plane (gamma/options only)");
NVACCEL_CNT(nvaccel_iop_src_res,      gCntIopSrcRes,      "K3: frames sourced from our VRAM resource");
NVACCEL_CNT(nvaccel_iop_src_surf,     gCntIopSrcSurf,     "K3: frames sourced from the IOSurface memory");
NVACCEL_CNT(nvaccel_hdmi_active, gHdmiActive, "HDMI copies started during active scan");
NVACCEL_CNT(nvaccel_hdmi_blank, gHdmiBlank, "HDMI copies started during blanking");
NVACCEL_CNT(nvaccel_panel_1080, gPanel1080, "1080p panel copies without a native-size source");
NVACCEL_CNT(nvaccel_hdmi_copy_total_us, gHdmiCopyUs, "cumulative HDMI 1080p BGRA bulk copy time in us");
#ifdef NMX_XEGFX
NVACCEL_CNT(nvaccel_hdmi_replaced, hdmiReplaced, "queued HDMI frames superseded before copy");
NVACCEL_CNT(nvaccel_hdmi_irqs, hdmiIrqs, "HDMI signalTransactionInterrupt completions delivered");
NVACCEL_CNT(nvaccel_hdmi_missed, gHdmiMissed, "refreshes the second display missed although WindowServer was drawing for it");
NVACCEL_CNT(nvaccel_hdmi_flips, hdmiFlips, "HDMI double-buffer atomic flips committed");
#endif
NVACCEL_CNT(nvaccel_hdmi_dropped, gHdmiDropped, "HDMI presents skipped pending GPU completion");
NVACCEL_CNT(nvaccel_iop_l10r,         gCntIopL10r,        "frames narrowed from 10-bit l10r to the 8-bit scanout");
NVACCEL_CNT(nvaccel_iop_blank,        gCntIopBlank,       "K6: frames copied whose 64 samples were all ONE colour (a blank frame)");
static SInt64 gCntIopCopySkip;
NVACCEL_CNT(nvaccel_iop_copy_skip,    gCntIopCopySkip,    "frames kept on the panel because the surface's newest pixels were not yet in system memory");
static int    gIopFlip = 0;
static SInt64 gCntIopFlip, gCntIopFlipHome, gCntIopFlipNo[8];
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_flip, CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, &gIopFlip, 0, "1 = scan the composited IOSurface out of its own VRAM (no copy)");
NVACCEL_CNT(nvaccel_iop_flips,        gCntIopFlip,        "frames scanned out of the surface's own VRAM (zero copy)");
NVACCEL_CNT(nvaccel_iop_flip_home,    gCntIopFlipHome,    "flips back to the boot scanout before a copied frame");
NVACCEL_CNT(nvaccel_iop_flip_lock,    gCntIopFlipNo[3],   "copied because the accelerator lock was busy");
NVACCEL_CNT(nvaccel_iop_flip_novram,  gCntIopFlipNo[4],   "copied because the surface has no RM VRAM");
NVACCEL_CNT(nvaccel_iop_flip_stale,   gCntIopFlipNo[5],   "copied because system memory holds the newest copy");
NVACCEL_CNT(nvaccel_iop_flip_refused, gCntIopFlipNo[7],   "copied because the framebuffer refused the flip");
static SInt64 gCntIopUnwritten, gCntIopCopyUnwritten;
NVACCEL_CNT(nvaccel_iop_flip_unwritten, gCntIopUnwritten,     "copied because the family marked VRAM newest on a copy the plugin never wrote");
NVACCEL_CNT(nvaccel_iop_copy_unwritten, gCntIopCopyUnwritten, "copied frames that skipped the page-off because the plugin never wrote the VRAM copy");
// The two decisions the display pipe makes from the family's validity bits, kept as pure functions so they can be
// exercised outside the kernel (tools/test_iop_flip_gate.py). vramNewest is the family's bit (valid[6] & plane);
// sysmemCurrent is valid[0] & plane; pluginWrote is nvAccelPluginWrote(): the resource's recorded write cookie equals the
// allocation cookie of the VRAM it holds now.
// A zero-copy flip scans VRAM out directly, so it needs a VRAM copy that holds a frame: the family's bit alone is not
// enough, the plugin must have written it (its dirty escape sets both).
static inline bool nvAccelIopVramFlippable(bool vramNewest, bool pluginWrote) { return vramNewest && pluginWrote; }
// A copied frame is read from system memory. When the family says that copy is stale, the resource is paged off VRAM
// first; a VRAM copy the plugin never wrote holds nothing worth paging, and paging it would overwrite the pixels the
// plugin copied out. Such a surface is read as it is.
static inline bool nvAccelIopCopyNeedsPageoff(bool sysmemCurrent, bool pluginWrote) { return !sysmemCurrent && pluginWrote; }
static inline bool nvAccelPluginWrote(unsigned long long wroteCookie, unsigned long long allocCookie) { return wroteCookie != 0 && wroteCookie == allocCookie; }
static bool nvAccelResPluginWrote(NVResource *res) { NVVidMemory *vm = res ? nvres_vidmem(res) : nullptr; return vm && nvAccelPluginWrote(res->fPluginWroteCookie, vm->fAllocationCookie); }
static SInt64 gCntIopFlipHit, gCntIopFlipMiss;
NVACCEL_CNT(nvaccel_iop_flip_hit,     gCntIopFlipHit,     "swaps resolved from the cache (no accelerator lock)");
NVACCEL_CNT(nvaccel_iop_flip_miss,    gCntIopFlipMiss,    "swaps that resolved under the accelerator lock");
static int    gIopAsync = 1;

/*
 * Frame completion off WindowServer's thread. NVIDIA's display path never makes the compositor wait for the GPU: a flip
 * completes on the display engine's flip event, and a flip ordered behind a fence waits for it in a worker
 * (nvidia-drm-modeset.c:636/692). Here WindowServer waited for every composite to finish on the GPU before swapping
 * (issue #196: ~1.3 ms of each 6.9 ms frame at 144 Hz, ~95-105 presents/s). Now the plugin marks the surfaces a
 * WindowServer command buffer renders as pending when it commits and ready when the GPU has finished them, and the swap
 * waits for that here: on the async flip thread for a zero-copy flip, before reading for a copied frame. A mark answers
 * 0 while this is on; the plugin keeps WindowServer's own wait when it answers anything else.
 */
static int gSurfGpuOn = 1;
static int nvSurfGpuIsOn(void)
{
    return __atomic_load_n(&gSurfGpuOn, __ATOMIC_ACQUIRE) != 0 ? 1 : 0;
}
static SInt64 gCntSurfMarks, gCntSurfWaits, gCntSurfTimeouts;
static int gSurfWaitMaxUs;
// <wsmark> 0.9.5 diagnostics. 2026-11-03 14:55: with the plugin's 'XGDR' marks, 305 swaps timed out waiting for a ready
// mark and the Dock vanished. A late completion shows as a ready mark for a surface whose timeout already cleared it
// (ready_late close to timeouts); a hold the plugin never releases shows as timeouts piling up on one surface with no
// late ready marks. debug.nvaccel_surface_gpu_timeout_ids: the surfaces timed out on, with counts.
static SInt64 gCntSurfPend, gCntSurfReady, gCntSurfReadyLate;
struct NVSurfTo { unsigned int id, n; };
static NVSurfTo gSurfTo[8];
static char gSurfToStr[200] = "none";
static volatile SInt32 gSurfToLogged, gSurfLateLogged;
static inline void nvSurfWaitMaxUpdate(uint64_t waitUs64)
{
    const int cand = (waitUs64 > 0x7fffffffULL) ? 0x7fffffff : (int)waitUs64;
    int cur = __atomic_load_n(&gSurfWaitMaxUs, __ATOMIC_RELAXED);
    while (cand > cur) {
        if (__atomic_compare_exchange_n(&gSurfWaitMaxUs, &cur, cand, true,
                                        __ATOMIC_RELAXED, __ATOMIC_RELAXED))
            break;
    }
}
static void nvSurfToNote(unsigned int id)   // surface lock held
{
    unsigned i = 0, low = 0;
    while (i < 8 && gSurfTo[i].id != id) i++;
    if (i == 8) {
        for (unsigned j = 1; j < 8; j++) if (gSurfTo[j].n < gSurfTo[low].n) low = j;
        i = low; gSurfTo[i].id = id; gSurfTo[i].n = 0;
    }
    gSurfTo[i].n++;
    int w = 0;
    for (unsigned j = 0; j < 8 && w >= 0 && (unsigned)w < sizeof gSurfToStr; j++)
        if (gSurfTo[j].id) w += snprintf(gSurfToStr + w, sizeof gSurfToStr - (size_t)w, "%s%#x x%u", w ? ", " : "", gSurfTo[j].id, gSurfTo[j].n);
}
static const unsigned kSurfGpuWaitMs = 500;   // legacy fallback on non-XeGfx; XeGfx uses two-tier adaptive presentation timeout + 200 ms hard wedge purge
struct NVSurfPending { unsigned int id; unsigned int seq; unsigned int firstSeq; uint64_t ownerToken; uint64_t markNs; };   // markNs: the newest PENDING
static NVSurfPending gSurfPend[32];
static unsigned int gSurfPendSeq;
static volatile uint32_t gSurfPendActive;
#ifdef NMX_XEGFX
static XfSurfWriteGenTable gSurfWriteGen;
#endif
struct NVSurfPurged { unsigned int id; unsigned int firstSeq; unsigned int maxSeq; };
static NVSurfPurged gSurfPurged[32];
static unsigned int gSurfPurgedNext;
static uint64_t gSurfPurgeCount;
static inline bool nvSurfSeqInRange(unsigned int seq, unsigned int firstSeq, unsigned int maxSeq)
{
    return (unsigned int)(seq - firstSeq) <= (unsigned int)(maxSeq - firstSeq);
}
static void nvSurfPurgedRecordLocked(unsigned int id, unsigned int firstSeq, unsigned int maxSeq)
{
    if (!id) return;
    for (unsigned k = 0; k < 32; k++) {
        if (gSurfPurged[k].id == id &&
            gSurfPurged[k].firstSeq == firstSeq &&
            gSurfPurged[k].maxSeq == maxSeq)
            return;
    }
    const unsigned idx = gSurfPurgedNext++ & 31u;
    gSurfPurged[idx].id = id;
    gSurfPurged[idx].firstSeq = firstSeq;
    gSurfPurged[idx].maxSeq = maxSeq;
    gSurfPurgeCount++;
}
static bool nvSurfWasPurgedLocked(unsigned int id, unsigned int seq)
{
    if (!id) return false;
    for (unsigned k = 0; k < 32; k++) {
        if (gSurfPurged[k].id == id &&
            nvSurfSeqInRange(seq, gSurfPurged[k].firstSeq, gSurfPurged[k].maxSeq))
            return true;
    }
    return false;
}
static void nvSurfPurgedClearOverlapLocked(unsigned int id, unsigned int seq)
{
    if (!id) return;
    for (unsigned k = 0; k < 32; k++) {
        if (gSurfPurged[k].id == id &&
            nvSurfSeqInRange(seq, gSurfPurged[k].firstSeq, gSurfPurged[k].maxSeq)) {
            gSurfPurged[k].id = 0u;
            gSurfPurged[k].firstSeq = 0u;
            gSurfPurged[k].maxSeq = 0u;
        }
    }
}
static IOLock *gSurfPendLock;
static IOLock *nvSurfLock()
{
    if (!gSurfPendLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gSurfPendLock)) IOLockFree(l); }
    return gSurfPendLock;
}
static void nvSurfPurgeOwner(uint64_t ownerToken)
{
    IOLock *l = gSurfPendLock;
    if (!ownerToken || !l) return;
    IOLockLock(l);
#ifdef NMX_XEGFX
    for (auto &entry : gSurfWriteGen.slots)
        if (entry.readyOwner == ownerToken) entry.readyTag = 0;
#endif
    for (unsigned i = 0; i < 32; i++) {
        if (gSurfPend[i].id != 0 && gSurfPend[i].ownerToken == ownerToken) {
            nvSurfPurgedRecordLocked(gSurfPend[i].id, gSurfPend[i].firstSeq, gSurfPend[i].seq);
            __atomic_store_n(&gSurfPend[i].id, 0u, __ATOMIC_RELEASE);
            gSurfPend[i].firstSeq = 0u;
            gSurfPend[i].ownerToken = 0;
            gSurfPend[i].markNs = 0;
            if (gSurfPendActive > 0u)
                __atomic_store_n(&gSurfPendActive, gSurfPendActive - 1u, __ATOMIC_RELEASE);
            IOLockWakeup(l, (event_t)&gSurfPend[i], false);
        }
    }
    IOLockUnlock(l);
}
#ifdef NMX_XEGFX
// gXfLock -> gSurfPendLock. A null surface discards the mark (id 0 clears all).
static void nvSurfTakeSeed(uint32_t id, IOSurface *s, XfClwbStamp *stamp)
{
    IOLock *l = gSurfPendLock;
    if (!l) return;
    IOLockLock(l);
    if (stamp) stamp->modeEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
    for (auto &entry : gSurfWriteGen.slots) {
        if (id && entry.sid != id) continue;
        if (id && s && entry.readyTag && nvSurfGpuIsOn() &&
            !__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) &&
            !__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) &&
            entry.readyEnableEpoch == __atomic_load_n(&gSurfEnableEpoch, __ATOMIC_ACQUIRE) &&
            entry.readyEpoch == stamp->modeEpoch) {
            // Sample locks last so a writer starting between reads forces a full pass.
            const uint32_t unlocked = s->getUnlockSeed();
            const uint32_t locked = s->getLockSeed();
            if (locked == unlocked && locked == entry.readyRaw) {
                stamp->tag = entry.readyTag;
                stamp->owner = entry.readyOwner;
            }
        }
        entry.readyTag = 0;
        if (id) break;
    }
    IOLockUnlock(l);
}
#endif
static bool nvSurfMark(unsigned int id, bool pending, uint64_t ownerToken = 0, uint64_t seedTag = 0, uint32_t raw = 0)
{
    IOLock *l = nvSurfLock();
    if (!l || !id) return !pending;
    uint64_t nowNs = 0ull;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    IOLockLock(l);
    unsigned slot = 32;
    for (unsigned i = 0; i < 32; i++) {
        if (gSurfPend[i].id == id) { slot = i; break; }
        if (slot == 32 && !gSurfPend[i].id) slot = i;
    }
#ifdef NMX_XEGFX
    // Refused submissions invalidate READY too, without advancing HDMI's generation.
    if (pending)
        for (auto &entry : gSurfWriteGen.slots)
            if (entry.sid == id) { entry.readyTag = 0; break; }
    for (unsigned i = 0; i < 32 && pending && slot == 32; i++)   // table full: a lost mark gives its place away
        if (nowNs >= gSurfPend[i].markNs + XF_SURF_LOST_NS) {
            nvSurfPurgedRecordLocked(gSurfPend[i].id, gSurfPend[i].firstSeq, gSurfPend[i].seq);
            __atomic_store_n(&gSurfPend[i].id, 0u, __ATOMIC_RELEASE);
            gSurfPend[i].markNs = 0;
            __atomic_store_n(&gSurfPendActive, gSurfPendActive - 1u, __ATOMIC_RELEASE);
            slot = i;
        }
#endif
    bool late = false;
    if (pending) {
        if (slot == 32) {
            IOLockUnlock(l);
            return false;
        }
        const bool wasEmpty = (gSurfPend[slot].id == 0);
        if (wasEmpty) {
            __atomic_store_n(&gSurfPendActive, gSurfPendActive + 1u, __ATOMIC_RELEASE);
            gSurfPend[slot].ownerToken = ownerToken;
        } else {
            /* P1-2: reject conflicting owner BEFORE mutating seq/markNs/owner. */
            if (gSurfPend[slot].ownerToken != 0ull && ownerToken != 0ull &&
                gSurfPend[slot].ownerToken != ownerToken) {
                IOLockUnlock(l);
                return false;
            }
            if (gSurfPend[slot].ownerToken == 0ull)
                gSurfPend[slot].ownerToken = ownerToken;
        }
        gSurfPend[slot].markNs = nowNs;
#ifdef NMX_XEGFX
        (void)xfSurfWriteGenBump(&gSurfWriteGen, (uint32_t)id);
#endif
        const unsigned int nextSeq = ++gSurfPendSeq;
        if (wasEmpty)
            gSurfPend[slot].firstSeq = nextSeq;
        nvSurfPurgedClearOverlapLocked(id, nextSeq);
        __atomic_store_n(&gSurfPend[slot].seq, nextSeq, __ATOMIC_RELEASE);
        __atomic_store_n(&gSurfPend[slot].id, id, __ATOMIC_RELEASE);
        if (!wasEmpty)
            IOLockWakeup(l, (event_t)&gSurfPend[slot], false);
    } else if (slot < 32 && gSurfPend[slot].id == id) {
        /* The driver counts the command buffers that write a surface and sends one READY, when the last of them has
         * finished (nvmtl_ws_release), however many PENDINGs it sent before: a READY closes them all. Counted one
         * against one, two PENDINGs with one READY, or one lost READY, kept the surface busy for ever.
         * A READY of another owner closes nothing. */
        if (ownerToken != 0ull && gSurfPend[slot].ownerToken != 0ull &&
            gSurfPend[slot].ownerToken != ownerToken) {
            late = true;
        } else {
#ifdef NMX_XEGFX
            if (seedTag && ownerToken && ownerToken == gSurfPend[slot].ownerToken &&
                !__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) &&
                !__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE)) {
                for (auto &entry : gSurfWriteGen.slots) {
                    if (entry.sid != id) continue;
                    entry.readyRaw = raw;
                    entry.readyEnableEpoch = __atomic_load_n(&gSurfEnableEpoch, __ATOMIC_ACQUIRE);
                    entry.readyEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
                    entry.readyTag = seedTag;
                    entry.readyOwner = ownerToken;
                    break;
                }
            }
#endif
            __atomic_store_n(&gSurfPend[slot].id, 0u, __ATOMIC_RELEASE);
            gSurfPend[slot].firstSeq = 0u;
            gSurfPend[slot].ownerToken = 0;
            gSurfPend[slot].markNs = 0;
            if (gSurfPendActive > 0u)
                __atomic_store_n(&gSurfPendActive, gSurfPendActive - 1u, __ATOMIC_RELEASE);
            IOLockWakeup(l, (event_t)&gSurfPend[slot], false);
        }
    } else late = true;   // <wsmark> ready for a surface not pending: its timeout cleared it first (or a second ready)
    IOLockUnlock(l);
    OSAddAtomic64(1, &gCntSurfMarks);
    OSAddAtomic64(1, pending ? &gCntSurfPend : late ? &gCntSurfReadyLate : &gCntSurfReady);
    if (late) {
        const SInt32 nlog = __atomic_add_fetch(&gSurfLateLogged, 1, __ATOMIC_RELAXED);
        if (nlog <= 16) ALOG("surface marks: ready for surface %#x, which was not pending (after its timeout?) [%d/16]", id, (int)nlog);
    }
    return true;
}
#ifdef NMX_XEGFX
static bool nvSurfSnapshotReadyGen(uint32_t id, uint64_t *outGen)
{
    if (!outGen || !id || !nvSurfGpuIsOn()) return false;
    IOLock *l = nvSurfLock();
    if (!l) return false;
    IOLockLock(l);
    for (unsigned i = 0; i < 32; i++) {
        if (gSurfPend[i].id == id) {
            IOLockUnlock(l);
            return false;
        }
    }
    *outGen = xfSurfWriteGenSnapshot(&gSurfWriteGen, id);
    IOLockUnlock(l);
    return true;
}
static bool nvSurfVerifyReadyGen(uint32_t id, uint64_t readyGen)
{
    if (readyGen == ~0ull || !id || !nvSurfGpuIsOn()) return false;
    IOLock *l = gSurfPendLock;
    if (!l) return false;
    IOLockLock(l);
    int pendingNow = 0;
    for (unsigned i = 0; i < 32; i++) {
        if (gSurfPend[i].id == id) { pendingNow = 1; break; }
    }
    const int ok = xfSurfWriteGenVerify(&gSurfWriteGen, id, readyGen, pendingNow);
    IOLockUnlock(l);
    return ok != 0;
}
#endif
static bool nvSurfWaitReady(unsigned int id, bool hdmi, unsigned hdmiWaitMs)
{
    if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0) return false;
#ifdef NMX_XEGFX
    if (__atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u) return false;
#endif
    const uint32_t startEpoch = __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE);
    IOLock *l = gSurfPendLock;
    if (!l || !id || !__atomic_load_n(&gSurfGpuOn, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&gSurfPendActive, __ATOMIC_ACQUIRE) == 0u)
        return true;   // switched off or idle: lock-free fast path
    uint64_t start = 0, deadline = 0;
    uint32_t waitBudgetUs = kSurfGpuWaitMs * 1000u;
    bool waited = false, ready = true, modeAborted = false, superseded = false, haveStartSeq = false, didNearVblPoll = false;
    unsigned int startSeq = 0;
    uint64_t startPurgeCount = 0ull;
    IOLockLock(l);
    for (;;) {
        if (!__atomic_load_n(&gSurfGpuOn, __ATOMIC_ACQUIRE)) break;
        unsigned i = 0;
        while (i < 32 && gSurfPend[i].id != id) i++;
        // Check mode-change / sleep flag & epoch BEFORE treating a cleared/missing entry as ready.
        if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
#ifdef NMX_XEGFX
            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
#endif
            __atomic_load_n(&gDisplayModeEpoch, __ATOMIC_ACQUIRE) != startEpoch) {
            ready = false;
            modeAborted = true;
            break;
        }
        // O(1) short-circuit when GPU fence already cleared (zero Mach clock calls / zero sleep).
        // P1-8: if a peer waiter or owner purge cleared (id, startSeq) (or >32 purges elapsed
        // since startPurgeCount so the ring could have evicted it), return ready=false.
        if (i == 32) {
            if (haveStartSeq &&
                ((gSurfPurgeCount - startPurgeCount) > 32ull || nvSurfWasPurgedLocked(id, startSeq))) {
                if (hdmi) OSAddAtomic64(1, &gHdmiDropped);
                ready = false;
            }
            break;
        }
        if (!haveStartSeq) {
            startSeq = __atomic_load_n(&gSurfPend[i].seq, __ATOMIC_ACQUIRE);
            startPurgeCount = gSurfPurgeCount;
            haveStartSeq = true;
        } else if (__atomic_load_n(&gSurfPend[i].seq, __ATOMIC_ACQUIRE) != startSeq) {
            /* P1-1: Surface was superseded by a newer MARK_PENDING while we waited:
             * never chain onto frame N+1 AND never mistake supersession for completion! */
            ready = false;
            superseded = true;
            break;
        }
#ifdef NMX_XEGFX
        // Near-VBlank adaptive short-poll (~80 us) using lock-free atomic MMIO snapshot (P0-4).
        if (!hdmi && !didNearVblPoll) {
            volatile xf_u8 *pollBar = __atomic_load_n(&gXfPollBar, __ATOMIC_ACQUIRE);
            const int pollPipe = __atomic_load_n(&gXfPollPipe, __ATOMIC_ACQUIRE);
            if (pollBar && xf_pipe_on(pollBar, pollPipe)) {
                const uint32_t vh = ((xf_rd(pollBar, XF_PLANE_SIZE(pollPipe)) >> 16) & 0xffffu) + 1u;
                const uint32_t ln = xf_rd(pollBar, XF_PIPEDSL(pollPipe)) & 0xfffffu;
                const uint32_t vtot = xf_vtotal_from_reg(vh, xf_rd(pollBar, XF_TRANS_VTOTAL(pollPipe)));
                const uint32_t headUs = nvXeHeadFrameUs(4u);
                const uint32_t edge = xf_blank_start(pollBar, pollPipe, vh, vtot);
                if (xfSurfNearVblankEx(edge, ln, vtot, headUs)) {
                    didNearVblPoll = true;
                    IOLockUnlock(l);
                    for (unsigned p = 0u; p < XF_NEAR_VBLANK_POLL_ITERS; p++) {
                        if (__atomic_load_n(&gSurfPend[i].id, __ATOMIC_ACQUIRE) != id ||
                            __atomic_load_n(&gSurfPend[i].seq, __ATOMIC_ACQUIRE) != startSeq ||
                            __atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) != 0 ||
                            __atomic_load_n(&gXfSleeping, __ATOMIC_ACQUIRE) != 0u ||
                            !__atomic_load_n(&gSurfGpuOn, __ATOMIC_ACQUIRE))
                            break;
                        IODelay(XF_NEAR_VBLANK_POLL_STEP_US);
                    }
                    IOLockLock(l);
                    continue;
                }
            }
        }
#endif
        if (!waited) {
            start = mach_absolute_time();
#ifdef NMX_XEGFX
            const uint32_t headUs = nvXeHeadFrameUs(hdmi ? 3u : 4u);
            const int hasNextNow = (!hdmi && __atomic_load_n(&gXfAs.hasNext, __ATOMIC_ACQUIRE) != 0) ? 1 : 0;
            waitBudgetUs = hdmi ? ((hdmiWaitMs ? hdmiWaitMs : xfHdmiWaitMs(headUs)) * 1000u)
                                : xfSurfSoftWaitUs(headUs, hasNextNow);
            clock_interval_to_deadline(waitBudgetUs, kMicrosecondScale, &deadline);
#else
            waitBudgetUs = (hdmi ? (hdmiWaitMs ? hdmiWaitMs : 70u) : kSurfGpuWaitMs) * 1000u;
            clock_interval_to_deadline(hdmi ? (hdmiWaitMs ? hdmiWaitMs : 70u) : kSurfGpuWaitMs,
                                       kMillisecondScale, &deadline);
#endif
            waited = true;
        }
        if (mach_absolute_time() >= deadline) {
#ifdef NMX_XEGFX
            /* Two-tier adaptive presentation timeout for BOTH eDP and HDMI (P1-8):
             * on soft timeout return false (kept/dropped) WITHOUT clearing gSurfPend[i]: its READY still comes
             * (a stalled GPU) and must not count for the surface's next frame. Only a lost mark is cleared. */
            uint64_t nowNs = 0ull;
            absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
            const uint64_t hardWedgeNs = xfSurfHardWedgeNs(nvXeHeadFrameUs(hdmi ? 3u : 4u));
            if (gSurfPend[i].seq == startSeq &&
                gSurfPend[i].markNs != 0ull && nowNs >= gSurfPend[i].markNs &&
                (nowNs - gSurfPend[i].markNs) >= XF_SURF_LOST_NS) {
                nvSurfPurgedRecordLocked(id, gSurfPend[i].firstSeq, gSurfPend[i].seq);
                __atomic_store_n(&gSurfPend[i].id, 0u, __ATOMIC_RELEASE);
                gSurfPend[i].firstSeq = 0u;
                gSurfPend[i].ownerToken = 0;
                gSurfPend[i].markNs = 0;
                if (gSurfPendActive > 0u)
                    __atomic_store_n(&gSurfPendActive, gSurfPendActive - 1u, __ATOMIC_RELEASE);
                IOLockWakeup(l, (event_t)&gSurfPend[i], false);
            } else if (!(hdmi ? hdmiGiveWay() : (__atomic_load_n(&gXfAs.hasNext, __ATOMIC_ACQUIRE) != 0 || __atomic_load_n(&gXfAs.stop, __ATOMIC_ACQUIRE) != 0))) {
                // Every caller completes the swap when this returns false, and WindowServer never presents that frame
                // again. Give it up only for a newer one; the last frame of an animation has none, so wait on for it,
                // one refresh at a time, for a bounded time.
                uint64_t waitedNs = 0ull;
                absolutetime_to_nanoseconds(mach_absolute_time() - start, &waitedNs);
                if (waitedNs < hardWedgeNs) {
                    clock_interval_to_deadline(nvXeHeadFrameUs(hdmi ? 3u : 4u), kMicrosecondScale, &deadline);
                    continue;
                }
            }
            if (hdmi) {
                OSAddAtomic64(1, &gHdmiDropped);
                ready = false;
                break;
            }
#else
            if (hdmi) {
                OSAddAtomic64(1, &gHdmiDropped);
                ready = false;
                break;
            }
            if (gSurfPend[i].seq == startSeq) {
                nvSurfPurgedRecordLocked(id, gSurfPend[i].firstSeq, gSurfPend[i].seq);
                __atomic_store_n(&gSurfPend[i].id, 0u, __ATOMIC_RELEASE);
                gSurfPend[i].firstSeq = 0u;
                gSurfPend[i].ownerToken = 0;
                gSurfPend[i].markNs = 0;
                if (gSurfPendActive > 0u)
                    __atomic_store_n(&gSurfPendActive, gSurfPendActive - 1u, __ATOMIC_RELEASE);
                IOLockWakeup(l, (event_t)&gSurfPend[i], false);
            }
#endif
            ready = false;
            nvSurfToNote(id);
            break;
        }
        IOLockSleepDeadline(l, (event_t)&gSurfPend[i], deadline, THREAD_UNINT);
    }
    IOLockUnlock(l);
    unsigned waitedUs = 0;
    if (waited && !modeAborted && !superseded) {
        uint64_t ns = 0; absolutetime_to_nanoseconds(mach_absolute_time() - start, &ns);
        waitedUs = (unsigned)(ns / 1000ull);
        nvSurfWaitMaxUpdate(ns / 1000ull);
        OSAddAtomic64(1, ready ? &gCntSurfWaits : &gCntSurfTimeouts);
    }
    if (!ready && !modeAborted && !superseded && !hdmi) {
        const SInt32 nlog = __atomic_add_fetch(&gSurfToLogged, 1, __ATOMIC_RELAXED);
        if (nlog <= 32) {
            ALOG("surface marks: no ready mark for surface %#x in %u us, kept previous frame (pending %lld, ready %lld, late %lld) [%d/32]",
                 id, waitedUs, (long long)__atomic_load_n(&gCntSurfPend, __ATOMIC_RELAXED), (long long)__atomic_load_n(&gCntSurfReady, __ATOMIC_RELAXED),
                 (long long)__atomic_load_n(&gCntSurfReadyLate, __ATOMIC_RELAXED), (int)nlog);
        }
    }
    return ready;
}
static void nvDisplayModeWillChangeHook(void)
{
    uint64_t nowNs = 0ull;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    if (__atomic_load_n(&gDisplayModeChanging, __ATOMIC_ACQUIRE) == 0)
        __atomic_store_n(&gDisplayModeChangeStartNs, nowNs ? nowNs : 1ull, __ATOMIC_RELEASE);
    __atomic_store_n(&gDisplayModeChanging, 1, __ATOMIC_RELEASE);
    __atomic_add_fetch(&gDisplayModeEpoch, 1u, __ATOMIC_ACQ_REL);
    if (IOLock *l = gSurfPendLock) {
        IOLockLock(l);
        // The marks stay: the GPU goes on with these frames, and a READY without its mark would count for the
        // surface's next frame. The bumped gDisplayModeEpoch makes every woken nvSurfWaitReady give up.
        for (unsigned i = 0; i < 32; i++)
            IOLockWakeup(l, (event_t)&gSurfPend[i], false);
        IOLockUnlock(l);
    }
#ifdef NMX_XEGFX
    nvXeForeignWakeWaiters();
    xfScanoutHoldClear();
    xfHdmiCopyHoldWake();
    if (!hdmiDrain(false)) ALOG("HDMI drain timed out, leaving SID release to copy guard");
    xfAsyncDrain(true);
    if (IOLock *l = gXfLock) {
        NVAccel *a = NVAccel::retainLive();
        IOLockLock(l);
        if (!xfAsyncAnyBusy() && gXf.bar && gXf.boot && gXf.front != gXf.boot && xf_pipe_on(gXf.bar, gXf.pipe))
            (void)xfHomeWithCopy(a);
        IOLockUnlock(l);
        if (a) a->release();
    }
#endif
}
static void nvDisplayModeDidChangeHook(void)
{
    __atomic_store_n(&gDisplayModeChangeStartNs, 0ull, __ATOMIC_RELEASE);
    __atomic_store_n(&gDisplayModeChanging, 0, __ATOMIC_RELEASE);
#ifdef NMX_XEGFX
    xfScanoutHoldClear();
    nvXeRefreshAllFrameTimings();
    nvXeGtOnDisplayWake();
#endif
}
#ifdef NMX_XEGFX
static bool nvXeWakeClearModeChanging(const char *why)
{
    __atomic_store_n(&gDisplayModeChangeStartNs, 0ull, __ATOMIC_RELEASE);
    const SInt32 prev = __atomic_exchange_n(&gDisplayModeChanging, 0, __ATOMIC_ACQ_REL);
    if (prev != 0) {
        __atomic_add_fetch(&gDisplayModeEpoch, 1u, __ATOMIC_ACQ_REL);
        if (IOLock *l = gSurfPendLock) {
            IOLockLock(l);
            for (unsigned i = 0; i < 32; i++)
                IOLockWakeup(l, (event_t)&gSurfPend[i], false);
            IOLockUnlock(l);
        }
        ALOG("PM %s: cleared stuck gDisplayModeChanging=1 across sleep/wake boundary", why ? why : "wake");
    }
    return prev != 0;
}
static void nvXeAccelWillSleep(void *accel, const char *why)
{
    NVAccel *a = (NVAccel *)accel;
    ALOG("PM %s: draining xeflip, homing scanout to boot, invalidating GGTT slots", why ? why : "sleep");
    /* P0-2: publish gXfSleeping=1 BEFORE bumping epoch, waking waiters, or draining HDMI so no new
     * foreign/surface mark can capture the post-bump epoch during hdmiDrain(false). */
    __atomic_store_n(&gXfSleeping, 1u, __ATOMIC_RELEASE);
    __atomic_add_fetch(&gDisplayModeEpoch, 1u, __ATOMIC_ACQ_REL);
    if (IOLock *l = gSurfPendLock) {
        IOLockLock(l);
        for (unsigned i = 0; i < 32; i++)   // the marks stay, see nvDisplayModeWillChangeHook
            IOLockWakeup(l, (event_t)&gSurfPend[i], false);
        IOLockUnlock(l);
    }
    nvXeForeignWakeWaiters();
    xfHdmiCopyHoldWake();
    if (!hdmiDrain(false)) ALOG("HDMI drain timed out, leaving SID release to copy guard");
    NVAccel *live = a ? nullptr : NVAccel::retainLive();
    nvXeFlipOnSleep(a ? a : live);
    if (live) live->release();
}
static void nvXeAccelDidWake(void *accel, const char *why, bool markRebind, bool reEnableAccel)
{
    (void)accel;
    const bool wasSleeping = nvXeFlipOnWake(markRebind);
    const bool wasModeChanging = nvXeWakeClearModeChanging(why);
    if (wasSleeping || wasModeChanging) {
        ALOG("PM %s: wake restore (wasSleeping=%d, wasModeChanging=%d, markRebind=%d)",
             why ? why : "wake", wasSleeping ? 1 : 0, wasModeChanging ? 1 : 0, markRebind ? 1 : 0);
        if (reEnableAccel) {
            if (void (*fn)(const char *) = __atomic_load_n(&gEnableAccel, __ATOMIC_ACQUIRE))
                fn(why ? why : "wake");
        }
    }
    nvXeGtOnDisplayWake();
}
#endif
SYSCTL_INT(_debug, OID_AUTO, nvaccel_surface_gpu, CTLFLAG_RD | CTLFLAG_LOCKED, &gSurfGpuOn, 0, "1 = WindowServer swaps wait for GPU completion here (same value as nvaccel_surface_gpu_on)");
static int nvsurfgpu_on_sysctl SYSCTL_HANDLER_ARGS
{
    int v = nvSurfGpuIsOn();
    int err = sysctl_handle_int(oidp, &v, 0, req);
    if (err || req->newptr == 0) return err;
    // Invalidate copies spanning an off/on cycle even when verification sees marks enabled.
    if (v && !nvSurfGpuIsOn()) __atomic_add_fetch(&gSurfEnableEpoch, 1u, __ATOMIC_ACQ_REL);
    __atomic_store_n(&gSurfGpuOn, v ? 1 : 0, __ATOMIC_RELEASE);
    if (!v) {
        if (gSurfPendLock) {
            IOLockLock(gSurfPendLock);
            for (unsigned i = 0; i < 32; i++)
                IOLockWakeup(gSurfPendLock, (event_t)&gSurfPend[i], false);
            IOLockUnlock(gSurfPendLock);
        }
#ifdef NMX_XEGFX
        xfScanoutHoldClear();
        xfHdmiCopyHoldWake();
#endif
    }
    return 0;
}
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_surface_gpu_on, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, NULL, 0,
            nvsurfgpu_on_sysctl, "I", "0 = WindowServer waits for its own composites again (the plugin re-asks every second)");

// autoarm: marks off, matching the WSMARK=0 desktop this machine runs (desktop-on.sh step 4a as a sysctl write).
static void nvApplyAutoMarks(void)
{
    if (__atomic_exchange_n(&gSurfGpuOn, 0, __ATOMIC_ACQ_REL)) { ALOG("autoarm: WindowServer completion marks OFF (gSurfGpuOn=0, boot-arg nvaccel_autoarm=1)"); }
}
NVACCEL_CNT(nvaccel_surface_gpu_marks,    gCntSurfMarks,    "pending/ready marks from WindowServer");
NVACCEL_CNT(nvaccel_surface_gpu_waits,    gCntSurfWaits,    "swaps that waited here for their composite to finish");
NVACCEL_CNT(nvaccel_surface_gpu_timeouts, gCntSurfTimeouts, "swaps whose composite did not finish within 500 ms");
SYSCTL_INT(_debug, OID_AUTO, nvaccel_surface_gpu_wait_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gSurfWaitMaxUs, 0, "longest swap wait for a composite, us");
NVACCEL_CNT(nvaccel_surface_gpu_pend,       gCntSurfPend,      "pending marks (a WindowServer composite committed)");
NVACCEL_CNT(nvaccel_surface_gpu_ready,      gCntSurfReady,     "ready marks that cleared a pending surface");
NVACCEL_CNT(nvaccel_surface_gpu_ready_late, gCntSurfReadyLate, "ready marks for a surface no longer pending (after its timeout)");
SYSCTL_STRING(_debug, OID_AUTO, nvaccel_surface_gpu_timeout_ids, CTLFLAG_RD | CTLFLAG_LOCKED, gSurfToStr, sizeof gSurfToStr,
              "surfaces whose swap timed out waiting for a ready mark, with counts (8 most frequent)");
static SInt64 gCntIopAsync, gCntIopAsyncRefused, gCntIopAsyncDrop;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_iop_async, CTLFLAG_RW | CTLFLAG_LOCKED, &gIopAsync, 0, "1 = the swap runs on a thread call and completes through signalTransactionInterrupt (Apple's shape); 0 = the earlier synchronous flip");
NVACCEL_CNT(nvaccel_iop_async_flips,   gCntIopAsync,        "swaps completed asynchronously");
NVACCEL_CNT(nvaccel_iop_async_refused, gCntIopAsyncRefused, "async swaps NVKMS refused (that frame stayed off the panel)");
NVACCEL_CNT(nvaccel_iop_async_drop,    gCntIopAsyncDrop,    "frames dropped because a flip was still in flight past a refresh period");
static SInt64 gCntIopLate;
NVACCEL_CNT(nvaccel_iop_late,          gCntIopLate,         "frames kept on the panel because the previous flip had not reached it yet (framebuffer answered busy)");
static int gCrcHead = 0;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_crc_head, CTLFLAG_RW | CTLFLAG_LOCKED, &gCrcHead, 0, "b85k-crc: which head debug.nvaccel_crc reads");
static int nvaccel_crc_sysctl SYSCTL_HANDLER_ARGS;
SYSCTL_PROC(_debug, OID_AUTO, nvaccel_crc, CTLTYPE_INT | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0, nvaccel_crc_sysctl, "I",
            "b85k-crc: display CRC32 of what head nvaccel_crc_head is showing (0 = unavailable)");
static bool gSysctlInstalled = false;
static void nvaccelInstallSysctl(void)
{
    if (gSysctlInstalled) return;
#if defined(NMX_ACCEL) && !defined(NMX_XEGFX)
    // only this one: the NVIDIA accelerator may be loaded too, and owns the debug.nvaccel* names
    sysctl_register_oid(&sysctl__debug_nmxaccel_headless);
    gSysctlInstalled = true;
#else
#ifdef NMX_XEGFX
    // over XeGfx (BIOS Hybrid): the NVIDIA GPU is off the bus, so NVAccel never starts and the names are free
    sysctl_register_oid(&sysctl__debug_nmxaccel_headless);
#endif
    sysctl_register_oid(&sysctl__debug_nvaccelfb);
#ifdef NMX_XEGFX
    sysctl_register_oid(&sysctl__debug_nvaccel_gva);
#endif
#ifndef NMX_ACCEL
    sysctl_register_oid(&sysctl__debug_nvaccel_headless);
#endif
    sysctl_register_oid(&sysctl__debug_nvaccel_vm_alloc);       sysctl_register_oid(&sysctl__debug_nvaccel_vm_alloc_bytes);
    sysctl_register_oid(&sysctl__debug_nvaccel_vm_dealloc);     sysctl_register_oid(&sysctl__debug_nvaccel_vm_dealloc_bytes);
    sysctl_register_oid(&sysctl__debug_nvaccel_vm_refused);
    sysctl_register_oid(&sysctl__debug_nvaccel_vm_sticky);
    sysctl_register_oid(&sysctl__debug_nvaccel_vm_parked);      sysctl_register_oid(&sysctl__debug_nvaccel_vm_unparked);
    sysctl_register_oid(&sysctl__debug_nvaccel_vm_park_released);
    sysctl_register_oid(&sysctl__debug_nvaccel_res_new);        sysctl_register_oid(&sysctl__debug_nvaccel_res_free);
    sysctl_register_oid(&sysctl__debug_nvaccel_map_commit);     sysctl_register_oid(&sysctl__debug_nvaccel_map_release);
    sysctl_register_oid(&sysctl__debug_nvaccel_map_free);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_ok);         sysctl_register_oid(&sysctl__debug_nvaccel_iop_fail);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_empty);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_src_res);    sysctl_register_oid(&sysctl__debug_nvaccel_iop_src_surf);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_l10r);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_active);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_blank);
    sysctl_register_oid(&sysctl__debug_nvaccel_panel_1080);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_copy_total_us);
#ifdef NMX_XEGFX
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_replaced);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_irqs);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_flips);
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_missed);
#endif
    sysctl_register_oid(&sysctl__debug_nvaccel_hdmi_dropped);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_blank);      sysctl_register_oid(&sysctl__debug_nvaccel_iop_copy_skip);
#ifdef NMX_XEGFX
    sysctl_register_oid(&sysctl__debug_nvaccel_gpu_util_pct);
    sysctl_register_oid(&sysctl__debug_nvaccel_gpu_busy_ns);
    nvXeVblSysctls();
    nvXeFlipSysctls();   // <xeflip>
#endif
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip);       sysctl_register_oid(&sysctl__debug_nvaccel_iop_flips);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_home);  sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_lock);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_novram); sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_stale);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_unwritten); sysctl_register_oid(&sysctl__debug_nvaccel_iop_copy_unwritten);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_refused);
    sysctl_register_oid(&sysctl__debug_nvaccel_crc_head);       sysctl_register_oid(&sysctl__debug_nvaccel_crc);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_hit);   sysctl_register_oid(&sysctl__debug_nvaccel_iop_flip_miss);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_async);      sysctl_register_oid(&sysctl__debug_nvaccel_iop_async_flips);
    { extern struct sysctl_oid sysctl__debug_nvaccel_svdiag; sysctl_register_oid(&sysctl__debug_nvaccel_svdiag); }
    sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu);    sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_on);
    sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_marks); sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_waits);
    sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_timeouts); sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_wait_max_us);
    sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_pend);     sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_ready);   // <wsmark>
    sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_ready_late); sysctl_register_oid(&sysctl__debug_nvaccel_surface_gpu_timeout_ids);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_async_refused); sysctl_register_oid(&sysctl__debug_nvaccel_iop_async_drop);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_late);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_ok_h0);      sysctl_register_oid(&sysctl__debug_nvaccel_iop_ok_h1);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_ok_h2);      sysctl_register_oid(&sysctl__debug_nvaccel_iop_ok_h3);
    sysctl_register_oid(&sysctl__debug_nvaccel_iop_ok_h4);      sysctl_register_oid(&sysctl__debug_nvaccel_igpu);
#ifdef NMX_XEGFX
    { extern struct sysctl_oid sysctl__debug_nvaccel_scanout_copies; sysctl_register_oid(&sysctl__debug_nvaccel_scanout_copies); }
    { extern struct sysctl_oid sysctl__debug_nvaccel_scanout_last_us, sysctl__debug_nvaccel_scanout_max_us,
          sysctl__debug_nvaccel_scanout_sum_us, sysctl__debug_nvaccel_scanout_self;
      sysctl_register_oid(&sysctl__debug_nvaccel_scanout_last_us); sysctl_register_oid(&sysctl__debug_nvaccel_scanout_max_us);
      sysctl_register_oid(&sysctl__debug_nvaccel_scanout_sum_us);  sysctl_register_oid(&sysctl__debug_nvaccel_scanout_self); }
    { extern struct sysctl_oid sysctl__debug_nvaccel_pipe_init, sysctl__debug_nvaccel_pipe_validate,
          sysctl__debug_nvaccel_pipe_complete, sysctl__debug_nvaccel_pipe_perform;
      sysctl_register_oid(&sysctl__debug_nvaccel_pipe_init);     sysctl_register_oid(&sysctl__debug_nvaccel_pipe_validate);
      sysctl_register_oid(&sysctl__debug_nvaccel_pipe_complete); sysctl_register_oid(&sysctl__debug_nvaccel_pipe_perform); }
    nvXeTraceStart();
#endif
    sysctl_register_oid(&sysctl__debug_nvaccel_heads_published); sysctl_register_oid(&sysctl__debug_nvaccel_heads_registered);
    sysctl_register_oid(&sysctl__debug_nvaccel_heads_piped);
    gSysctlInstalled = true;
    ALOG("sysctl debug.nvaccelfb installed -- `sudo sysctl -w debug.nvaccelfb=1` registers the framebuffer");
#endif
}

static inline void nvAccelZero(void *p, unsigned long n)
{ volatile unsigned char *b = (volatile unsigned char *)p; while (n--) *b++ = 0; }

static struct NVRMRmHandles gRmHandles;
static bool                 gRmHandlesValid;

static unsigned nvRmHandlesLogged;

static bool nvAccelRmHandles(struct NVRMRmHandles *out)
{
    if (gRmHandlesValid) { *out = gRmHandles; return true; }
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!a) {
        if (nvRmHandlesLogged < 8) { nvRmHandlesLogged++;
            ALOG("nvAccelRmHandles: no NVAccel instance yet -- too early"); }
        return false;
    }
    if (!a->fFB) {
        if (nvRmHandlesLogged < 8) { nvRmHandlesLogged++;
            ALOG("nvAccelRmHandles: no framebuffer has published yet -- will retry"); }
        return false;
    }
    const OSSymbol *sym = OSSymbol::withCStringNoCopy(NVRM_GPUVA_FN_HANDLES);
    if (!sym) {
        if (nvRmHandlesLogged < 8) { nvRmHandlesLogged++;
            ALOG("nvAccelRmHandles: OSSymbol allocation failed"); }
        return false;
    }
    struct NVRMRmHandles h;
    nvAccelZero(&h, sizeof h);
    h.version = NVRM_GPUVA_ABI_VERSION;
    IOReturn r = a->fFB->callPlatformFunction(sym, false, &h, nullptr, nullptr, nullptr);
    sym->release();
    if (r != kIOReturnSuccess || !h.kapiDevice) {
        if (nvRmHandlesLogged < 8) { nvRmHandlesLogged++;
            ALOG("nvAccelRmHandles: framebuffer gave no kapi device (ret 0x%x, kapiDevice %p)",
                 (unsigned)r, h.kapiDevice); }
        return false;
    }
    gRmHandles = h; gRmHandlesValid = true;
    ALOG("RM handles: kapiDevice %p (hClient/hDevice resolved inside NVRM by name) "
         "*** the accelerator can now build GPU page tables ***", h.kapiDevice);
    *out = h;
    return true;
}

static IOService *nvAccelNVRM()
{
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!a) return nullptr;
    if (!a->fNVRM) {
        OSDictionary *m = IOService::serviceMatching("NVRM");
        if (m) {
            a->fNVRM = IOService::waitForMatchingService(m, 100ULL * 1000 * 1000);
            m->release();
        }
    }
    return a->fNVRM;
}

static IOReturn nvAccelGpuVaCall(const char *fn, struct NVRMGpuVaRequest *g)
{
    IOService *nvrm = nvAccelNVRM();
    if (!nvrm) return kIOReturnNotAttached;
    const OSSymbol *sym = OSSymbol::withCStringNoCopy(fn);
    if (!sym) return kIOReturnNoMemory;
    IOReturn r = nvrm->callPlatformFunction(sym, false, g, nullptr, nullptr, nullptr);
    sym->release();
    return r;
}

#define NVRM_SS_KERNEL_ABI 1
#include "../nvrm_surfshare_abi.h"
extern "C" {
void *_ZN13IOSurfaceRoot13lookupSurfaceEjP4task(void *root, unsigned int id, task_t task);
void *_ZN22IOGraphicsAccelerator223deviceCacheForIOSurfaceEP9IOSurfacej(void *accel, void *surface, unsigned int plane);
void *_ZN9IOSurface25deviceCacheForAcceleratorEPvjj(void *surface, void *accel, unsigned int accelID, unsigned int plane);
void  _ZN16IOAccelVidMemory4wireEv(void *vidmem);
void  _ZN20IOSurfaceDeviceCache10setCurrentEv(void *cache);
void  _ZN9IOSurface12clientRetainEv(void *surface);
bool  _ZN9IOSurface13clientReleaseEv(void *surface);   // true: that was the last one
void  _ZN9IOSurface28prune_orphaned_device_cachesEv(void *surface);
void *_ZNK9IOSurface19getMemoryDescriptorEv(void *surface);
unsigned int _ZNK9IOSurface12getSurfaceIDEv(void *surface);
void  _ZN22IOGraphicsAccelerator29lock_busyEv(void *accel);
void  _ZN22IOGraphicsAccelerator211unlock_busyEv(void *accel);
}
static bool nvFamLock(NVAccel *a, bool tryOnly)
{
    unsigned char *b = (unsigned char *)a;
    IOLock *lk = *(IOLock *volatile *)(b + 0x88);
    if (!lk) return false;
    if (tryOnly) { if (!IOLockTryLock(lk)) return false; }
    else {
        OSIncrementAtomic((volatile SInt32 *)(b + 0x90));
        IOLockLock(lk);
        OSDecrementAtomic((volatile SInt32 *)(b + 0x90));
    }
    _ZN22IOGraphicsAccelerator29lock_busyEv(a);
    a->acceleratorDidLock("", 0);
    return true;
}
static void nvFamUnlock(NVAccel *a)
{
    a->acceleratorWillUnlock("", 0);
    _ZN22IOGraphicsAccelerator211unlock_busyEv(a);
    IOLockUnlock(*(IOLock *volatile *)((unsigned char *)a + 0x88));
}
enum { kNVSVPend = 512 };
static unsigned gNVSVPendId[kNVSVPend];
static NVResource *gNVSVPendResource[kNVSVPend];
static IOSimpleLock *gNVSVPendLock;
static bool nvSVPend(unsigned id, int op, NVResource *resource = nullptr)
{
    if (!id) return op == 1 ? false : false;
    if (!gNVSVPendLock) return op == 1 ? false : false;
    bool r = false; int freeSlot = -1;
    IOSimpleLockLock(gNVSVPendLock);
    for (int i = 0; i < kNVSVPend; i++) {
        if (gNVSVPendId[i] == id) {
            r = true;
            if (op == 0) { gNVSVPendId[i] = 0; gNVSVPendResource[i] = nullptr; }
            else if (op == 1) gNVSVPendResource[i] = resource;
            break;
        }
        if (!gNVSVPendId[i] && freeSlot < 0) freeSlot = i;
    }
    if (op == 1 && !r) { if (freeSlot >= 0) { gNVSVPendId[freeSlot] = id; gNVSVPendResource[freeSlot] = resource; r = true; } }
    else if (op == 1) r = true;
    IOSimpleLockUnlock(gNVSVPendLock);
    return r;
}
// A pending mark belongs to the resource that last dirtied the surface. Never
// dereference a device cache during destruction, or clear a newer owner's mark.
static void nvSVForgetResource(NVResource *resource)
{
    if (!resource || !gNVSVPendLock) return;
    IOSimpleLockLock(gNVSVPendLock);
    for (unsigned i = 0; i < kNVSVPend; i++) if (gNVSVPendResource[i] == resource) {
        gNVSVPendId[i] = 0;
        gNVSVPendResource[i] = nullptr;
    }
    IOSimpleLockUnlock(gNVSVPendLock);
}
static void *nvSurfaceRoot(uint64_t timeoutNs)
{
    static IOService *root;
    if (IOService *r = __atomic_load_n(&root, __ATOMIC_ACQUIRE)) return r;
    OSDictionary *m = IOService::serviceMatching("IOSurfaceRoot");
    if (!m) return nullptr;
    IOService *r = IOService::waitForMatchingService(m, timeoutNs);
    m->release();
    if (!r) return nullptr;
    IOService *empty = nullptr;
    if (!__atomic_compare_exchange_n(&root, &empty, r, false, __ATOMIC_RELEASE, __ATOMIC_RELAXED))
        r->release();
    return __atomic_load_n(&root, __ATOMIC_ACQUIRE);
}
static unsigned gNVSVOk, gNVSVRefused;
static inline void nvSVZero(void *p, unsigned long n) { volatile unsigned char *b = (volatile unsigned char *)p; while (n--) *b++ = 0; }

static unsigned gNVSVDirty, gNVSVDirtyRefused, gNVSVPageoff, gNVSVPageoffFail;
// sysctl debug.nvaccel_svdiag=N logs the next N surface dirty marks and page-offs (surface, result, path); 0 = off
static int gSVDiag;
SYSCTL_INT(_debug, OID_AUTO, nvaccel_svdiag, CTLFLAG_RW | CTLFLAG_LOCKED, &gSVDiag, 0, "log the next N surface dirty marks and page-offs");
static bool nvSVDiag() { return gSVDiag > 0 && OSDecrementAtomic(&gSVDiag) > 0; }
static unsigned nvAccelSurfDirty(void *cache, NVResource *res, unsigned plane)
{
    volatile unsigned char *r = (volatile unsigned char *)res;
    unsigned char type = r[0x14];
    unsigned int fl = *(volatile unsigned int *)(r + 0xc);
    volatile unsigned short *valid = *(unsigned short *volatile *)(r + 0x30);
    if (type != 0xc0 || (fl & 0x8000) || !valid || plane > 15) return NVRM_SS_NO_CACHE;
    if (!gNVSVPendLock) gNVSVPendLock = IOSimpleLockAlloc();
    if (!nvSVPend(_ZNK9IOSurface12getSurfaceIDEv(*(void *volatile *)((unsigned char *)cache + 0x10)), 1, res)) return NVRM_SS_NO_CACHE;
    _ZN20IOSurfaceDeviceCache10setCurrentEv(cache);
    valid[6] |= (unsigned short)(1u << plane);
    valid[0] &= (unsigned short)~(1u << plane);
    { NVVidMemory *vm = nvres_vidmem(res); res->fPluginWroteCookie = vm ? vm->fAllocationCookie : 0; }
    return 0;
}
#ifdef NMX_XEGFX
// Our device cache on a surface makes a CPU lock ask NVResource::gartEvent() before it returns. The GPU writes the pages of
// the surface itself, so there is never anything to copy.
// True: *s holds the surface and its complete cache until nvXeLockCacheDone(). complete: a new cache is completed first.
static bool nvXeLockCache(uint32_t sid, bool complete, struct XfLockSurf *s)
{
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    void *root = a ? nvSurfaceRoot(2ULL * 1000 * 1000 * 1000) : nullptr;
    void *surf = root ? _ZN13IOSurfaceRoot13lookupSurfaceEjP4task(root, sid, current_task()) : nullptr;
    if (!surf) return false;
    // Resources are counted without atomics, so only with the accelerator lock, and whoever drops the last reference of a
    // cache destroys its resource. While a program has the surface open, the surface keeps its caches instead: count as one.
    _ZN9IOSurface12clientRetainEv(surf);
    // +0x178 is the ID the family gives its caches. The accelerator lock is only needed once per surface, to complete a new
    // cache: a flip can hold that lock for as long as the GPU draws.
    void *cache = _ZN9IOSurface25deviceCacheForAcceleratorEPvjj(surf, a, *(volatile unsigned int *)((unsigned char *)a + 0x178), 0);
    OSObject *volatile *ctx = cache ? (OSObject *volatile *)((unsigned char *)cache + 0x20) : nullptr;
    if (complete && ctx && !*ctx && nvFamLock(a, false)) {
        void *same = _ZN22IOGraphicsAccelerator223deviceCacheForIOSurfaceEP9IOSurfacej(a, surf, 0);
        if (same) ((OSObject *)same)->release();
        nvFamUnlock(a);
    }
    NVResource *res = OSDynamicCast(NVResource, ctx ? *ctx : nullptr);
    volatile unsigned char *r = (volatile unsigned char *)res;
    const bool ok = res && r[0x14] == 0xc0 && !(*(volatile unsigned int *)(r + 0xc) & 0x8000) &&
                    *(unsigned short *volatile *)(r + 0x30);
    s->surf = surf;
    s->cache = cache;
    if (!ok) nvXeLockCacheDone(s);
    return ok;
}
// The GPU changes the picture, or has changed it: a new seed, and the next CPU lock asks.
static void nvXeLockCacheNew(const struct XfLockSurf *s)
{
    _ZN20IOSurfaceDeviceCache10setCurrentEv(s->cache);
}
static void nvXeLockCacheDone(const struct XfLockSurf *s)
{
    if (s->cache) ((OSObject *)s->cache)->release();
    // The program has closed the surface meanwhile: what the last one does, with the accelerator lock.
    if (_ZN9IOSurface13clientReleaseEv(s->surf)) _ZN9IOSurface28prune_orphaned_device_cachesEv(s->surf);
    ((OSObject *)s->surf)->release();
}
#endif
// The caller holds the accelerator family lock. The plugin can still write a
// retained allocation after the family unwires it; make that same backing active
// before marking the GPU copy current. Never allocate fresh memory for this case.
static bool nvAccelRestoreParkedForDirty(NVResource *res, NVVidMemory *vm, unsigned plane)
{
    if (!res || !vm || vm->fRmHandle || !vm->fParkHandle) return true;
    const volatile unsigned char *r = (const volatile unsigned char *)res;
    const unsigned flags = *(const volatile unsigned *)(r + 0xc);
    const volatile unsigned short *valid = *(unsigned short *volatile const *)(r + 0x30);
    const unsigned long long want = *(const volatile unsigned long long *)((const unsigned char *)vm + 0x40);
    if (vm->fScanout || r[0x14] != 0xc0 || (flags & 0x8000) || !valid || plane > 15 ||
        !want || vm->fParkBytes < want || !vm->fParkPhys || !vm->fParkKva)
        return true;  // Preserve the original refusal and CPU-copy fallback.
    void *const handle = vm->fParkHandle;
    void *const mapping = vm->fParkKva;
    const unsigned long long bytes = vm->fParkBytes, phys = vm->fParkPhys, cookie = vm->fParkCookie;
    // IOAccelVidMemory::wire calls allocPhysical and updates family accounting;
    // it does not page CPU pixels in. The size check above selects allocPhysical's
    // retained-allocation branch, which moves the existing backing without copying.
    _ZN16IOAccelVidMemory4wireEv(vm);
    return vm->fRmHandle == handle && vm->fKva == mapping && vm->fPhys == phys &&
        vm->fBytes == bytes && vm->fAllocationCookie == cookie && !vm->fParkHandle;
}
// The marks arrive through NVK's surface escape (NVRM_ESC_SURF_DIRTY with plane NVRM_SS_PLANE_GPU_MARK | pending): the
// WindowServer sandbox denies sysctl writes. Only WindowServer's own marks are taken, so no other process can hold a swap.
static unsigned nvSurfGpuEscape(const struct NVRMSurfShareEsc *p, uint64_t ownerToken = 0, uint64_t seedTag = 0, uint32_t raw = 0)
{
    if (!__atomic_load_n(&gSurfGpuOn, __ATOMIC_ACQUIRE)) return NVRM_SS_OFF;
    if (!nvrm_uid_privileged((uint32_t)kauth_getuid())) return NVRM_SS_OFF;
    char nm[32] = { 0 };
    proc_selfname(nm, sizeof nm);
    if (strcmp(nm, "WindowServer")) return NVRM_SS_OFF;
#ifdef NMX_XEGFX
    // Hardware frontbuffer scanout barrier: when pipelined 90 Hz flip early-completed frame N,
    // never allow WindowServer to submit GPU writes to the old frontbuffer before VBlank latches frame N.
    // Any other surface on the panel (its frame's successor was dropped, a mode change) leaves the panel first.
    if (p->surfaceID && (p->plane & 1u) != 0)
        xfPanelSurfaceLeave((uint32_t)p->surfaceID);
#endif
    if (p->surfaceID && !nvSurfMark(p->surfaceID, (p->plane & 1u) != 0, ownerToken, seedTag, raw)) return 1;
    return 0;
}
#ifdef NMX_XEGFX
// <wsmark> WindowServer's completion marks on the Intel GPU. NVK sends them through NVRM's surface escape; ANV exports
// no nvmtl_nvk_surface_dirty, so the plugin kept WindowServer waiting for every composite to finish (2026-11-03 14:22:
// 41 % of its main thread in waitUntilCompleted, the desktop at ~30 frames/s). The plugin now sends them on its 'XGDR'
// connection, which WindowServer's sandbox already allows (ANV's DRM ioctls use it): selector 1, scalars (surface ID,
// 1 pending / 0 ready) -> status, 0 = taken. Surface 0 is the plugin's probe. Same checks as the escape: WindowServer
// only, nothing while debug.nvaccel_surface_gpu_on is 0.
static IOReturn nvXeWsMark(IOExternalMethodArguments *a, uint64_t clientToken)
{
    uint64_t seedTag = 0;
    if (!a || !a->scalarOutput || a->scalarOutputCount != 1u ||
        a->structureInputSize || a->structureOutputSize || a->structureInputDescriptor || a->structureOutputDescriptor ||
        !xfWsMarkDecode(a->scalarInput, a->scalarInputCount, &seedTag))
        return kIOReturnBadArgument;
    struct NVRMSurfShareEsc e; bzero(&e, sizeof e);
    e.version = NVRM_SURFSHARE_VERSION;
    e.surfaceID = (unsigned int)a->scalarInput[0];
    e.plane = NVRM_SS_PLANE_GPU_MARK | (a->scalarInput[1] ? 1u : 0u);
    const unsigned st = nvSurfGpuEscape(&e, clientToken, seedTag, seedTag ? (uint32_t)a->scalarInput[3] : 0u);
    a->scalarOutput[0] = st;
    if (st == 0 && e.surfaceID != 0u && a->scalarInput[1] != 0ull) {
        if (a->scalarInputCount == 4u && a->scalarInput[3] != 0ull) {
            if (a->scalarInput[2] != 0ull)
                nvXeWsDirtyRecordBandsAndRect((uint32_t)e.surfaceID, a->scalarInput[3], a->scalarInput[2]);
            else
                nvXeWsDirtyRecordBands((uint32_t)e.surfaceID, a->scalarInput[3]);
        } else if (a->scalarInputCount >= 3u && a->scalarInput[2] != 0ull) {
            nvXeWsDirtyRecord((uint32_t)e.surfaceID, a->scalarInput[2]);
        } else {
            nvXeWsDirtyMarkNoArgIfRelevant((uint32_t)e.surfaceID);
        }
    }
    return kIOReturnSuccess;
}

// <xescale> Companion native-size (e.g. 2560x1600) IOSurface registry for GPU-scaled HiDPI display modes.
// Pipe A hardware stays locked at native timing (zero risk of CDCLK/FIFO underrun); NVMTLDriver blits scaled
// composite targets into a 2560x1600 companion IOSurface via VK_FILTER_LINEAR and registers (srcSid -> dstSid) here.
struct XeScaleEntry {
    unsigned int srcSid;
    unsigned int dstSid;
    IOSurface   *dstSurf;
    uint64_t     tick;
    uint64_t     ownerToken;
};
static constexpr unsigned kXeScaleMax = 16;
static XeScaleEntry gXeScaleMap[kXeScaleMax];
static uint64_t gXeScaleTick;
static IOLock *gXeScaleLock;
static IOLock *xeScaleLock(void)
{
    if (!gXeScaleLock) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gXeScaleLock)) IOLockFree(l);
    }
    return gXeScaleLock;
}
static bool nvXeScaleHasSid(uint32_t sid)
{
    if (!sid || !gXeScaleLock) return false;
    bool found = false;
    IOLockLock(gXeScaleLock);
    for (unsigned i = 0; i < kXeScaleMax; i++) {
        if (gXeScaleMap[i].srcSid == sid || gXeScaleMap[i].dstSid == sid) {
            found = true;
            break;
        }
    }
    IOLockUnlock(gXeScaleLock);
    return found;
}
static void nvXeScaleClientClose(uint64_t clientToken)
{
    if (!clientToken || !gXeScaleLock) return;
    uint32_t ownedDstSids[kXeScaleMax];
    unsigned nOwned = 0u;
    IOLockLock(gXeScaleLock);
    for (unsigned i = 0; i < kXeScaleMax; i++) {
        if (gXeScaleMap[i].ownerToken == clientToken && (gXeScaleMap[i].srcSid || gXeScaleMap[i].dstSurf))
            ownedDstSids[nOwned++] = gXeScaleMap[i].dstSid;
    }
    IOLockUnlock(gXeScaleLock);
    if (nOwned == 0u) return;

    int asyncBusy = 0;
    uint32_t curDstSid = 0u, nextDstSid = 0u, liveDstSid = 0u;
    nvXeFlipReleaseOwnedScaleSlots(ownedDstSids, nOwned, &asyncBusy, &curDstSid, &nextDstSid, &liveDstSid);

    IOSurface *toRelease[kXeScaleMax];
    unsigned nRel = 0u;
    uint32_t rem = 0u;
    IOLockLock(gXeScaleLock);
    for (unsigned i = 0; i < kXeScaleMax; i++) {
        if (xfScaleEntryCanPurge(gXeScaleMap[i].ownerToken, clientToken, gXeScaleMap[i].dstSid,
                                 asyncBusy, curDstSid, nextDstSid, liveDstSid)) {
            if (gXeScaleMap[i].dstSurf) toRelease[nRel++] = gXeScaleMap[i].dstSurf;
            gXeScaleMap[i].srcSid = 0;
            gXeScaleMap[i].dstSid = 0;
            gXeScaleMap[i].dstSurf = nullptr;
            gXeScaleMap[i].tick = 0;
            gXeScaleMap[i].ownerToken = 0;
        } else if (gXeScaleMap[i].srcSid) {
            rem++;
        }
    }
    __atomic_store_n(&gXeScaleActivePairs, rem, __ATOMIC_RELAXED);
    IOLockUnlock(gXeScaleLock);
    for (unsigned j = 0; j < nRel; j++)
        ((OSObject *)toRelease[j])->release();
}
static IOSurface *nvXeScaleLookup(unsigned int srcSid)
{
    if (!srcSid || !gXeScaleLock) return nullptr;
    IOSurface *found = nullptr;
    IOLockLock(gXeScaleLock);
    for (unsigned i = 0; i < kXeScaleMax; i++) {
        if (gXeScaleMap[i].srcSid == srcSid && gXeScaleMap[i].dstSurf) {
            gXeScaleMap[i].tick = ++gXeScaleTick;
            found = gXeScaleMap[i].dstSurf;
            ((OSObject *)found)->retain();
            break;
        }
    }
    IOLockUnlock(gXeScaleLock);
    return found;
}
static IOReturn nvXeScaleCtl(IOExternalMethodArguments *a, uint64_t clientToken)
{
    if (!a || a->scalarInputCount != 2 || a->scalarOutputCount != 1) return kIOReturnBadArgument;
    if (!nvrm_uid_privileged((uint32_t)kauth_getuid())) return kIOReturnNotPermitted;
    char nm[32] = { 0 };
    proc_selfname(nm, sizeof nm);
    if (strcmp(nm, "WindowServer") != 0) return kIOReturnNotPermitted;

    NVAccel *acc = NVAccel::retainLive();
    IOService *fb = acc ? (acc->fFBs[4] ? acc->fFBs[4] : acc->fFB) : nullptr;
    const unsigned int srcSid = (unsigned int)a->scalarInput[0];
    const unsigned int dstSid = (unsigned int)a->scalarInput[1];

    if (srcSid == 0 && dstSid == 0) {
        uint32_t natW = (acc && acc->fBootDescOK) ? acc->fBootDesc.width  : 0;
        uint32_t natH = (acc && acc->fBootDescOK) ? acc->fBootDesc.height : 0;
        uint64_t scaled = 0;
        if (fb) {
            if ((!natW || !natH)) {
                OSObject *to = fb->copyProperty("NVRMTiming");
                OSData *td = OSDynamicCast(OSData, to);
                if (td && td->getLength() >= 7 * sizeof(uint32_t)) {
                    const uint32_t *tw = (const uint32_t *)td->getBytesNoCopy();
                    natW = tw[2]; natH = tw[6];
                }
                if (to) to->release();
            }
            OSObject *so = fb->copyProperty("XIFBScaledMode");
            OSNumber *sn = OSDynamicCast(OSNumber, so);
            if (sn) scaled = sn->unsigned64BitValue() & 0xffffffffULL;
            if (so) so->release();
        }
        if (acc) acc->release();
        __atomic_store_n(&gXeScaleActivePairs, scaled ? 1u : 0u, __ATOMIC_RELAXED);
        a->scalarOutput[0] = ((uint64_t)(natW & 0xffffu) << 48) | ((uint64_t)(natH & 0xffffu) << 32) | scaled;
        return kIOReturnSuccess;
    }
    if (acc) acc->release();
    if (!srcSid) return kIOReturnBadArgument;
    if (!dstSid) {
        IOSurface *old = nullptr;
        uint32_t rem = 0;
        if (IOLock *l = xeScaleLock()) {
            IOLockLock(l);
            for (unsigned i = 0; i < kXeScaleMax; i++) {
                if (gXeScaleMap[i].srcSid == srcSid) {
                    old = gXeScaleMap[i].dstSurf;
                    gXeScaleMap[i].srcSid = 0; gXeScaleMap[i].dstSid = 0; gXeScaleMap[i].dstSurf = nullptr;
                    gXeScaleMap[i].tick = 0; gXeScaleMap[i].ownerToken = 0;
                } else if (gXeScaleMap[i].srcSid) {
                    rem++;
                }
            }
            __atomic_store_n(&gXeScaleActivePairs, rem, __ATOMIC_RELAXED);
            IOLockUnlock(l);
        }
        if (old) ((OSObject *)old)->release();
        a->scalarOutput[0] = 0;
        return kIOReturnSuccess;
    }
    void *root = nvSurfaceRoot(2ULL * 1000 * 1000 * 1000);
    if (!root) { a->scalarOutput[0] = 1; return kIOReturnSuccess; }
    IOSurface *surf = (IOSurface *)_ZN13IOSurfaceRoot13lookupSurfaceEjP4task(root, dstSid, current_task());
    if (!surf) { a->scalarOutput[0] = 2; return kIOReturnSuccess; }
    if (surf->getPixelFormat() != 0x42475241u) {
        ((OSObject *)surf)->release();
        a->scalarOutput[0] = 3;
        return kIOReturnSuccess;
    }
    IOLock *l = xeScaleLock();
    if (!l) { ((OSObject *)surf)->release(); a->scalarOutput[0] = 4; return kIOReturnSuccess; }
    IOSurface *drop = nullptr;
    IOLockLock(l);
    int slot = -1, lru = 0;
    for (unsigned i = 0; i < kXeScaleMax; i++) {
        if (gXeScaleMap[i].srcSid == srcSid) { slot = (int)i; break; }
        if (slot < 0 && !gXeScaleMap[i].srcSid) slot = (int)i;
        if (gXeScaleMap[i].tick < gXeScaleMap[lru].tick) lru = (int)i;
    }
    if (slot < 0) slot = lru;
    drop = gXeScaleMap[slot].dstSurf;
    gXeScaleMap[slot].srcSid = srcSid;
    gXeScaleMap[slot].dstSid = dstSid;
    gXeScaleMap[slot].dstSurf = surf;
    gXeScaleMap[slot].tick = ++gXeScaleTick;
    gXeScaleMap[slot].ownerToken = clientToken;
    __atomic_store_n(&gXeScaleActivePairs, 1u, __ATOMIC_RELAXED);
    IOLockUnlock(l);
    if (drop) ((OSObject *)drop)->release();
    a->scalarOutput[0] = 0;
    return kIOReturnSuccess;
}
#endif
static IOReturn nvAccelSurfVram(struct NVRMSurfShareEsc *p, task_t task, unsigned cmd)
{
    if (p->version == NVRM_SURFSHARE_VERSION && cmd == NVRM_ESC_SURF_DIRTY && (p->plane & NVRM_SS_PLANE_GPU_MARK)) {
        p->hSrcClient = p->hSrcMemory = 0;
        p->status = nvSurfGpuEscape(p);
        return kIOReturnSuccess;
    }
    p->hSrcClient = p->hSrcMemory = 0;
    if (p->version != NVRM_SURFSHARE_VERSION) { p->status = NVRM_SS_BAD_VERSION; return kIOReturnSuccess; }
    // The plugin re-marks a surface after its last GPU write on the thread that releases the pending marks. A page-off
    // waiting for one of those marks holds the accelerator lock, so that re-mark must not wait for the lock: it is
    // dropped instead, and the mark taken at commit stands.
    const bool tryOnly = cmd == NVRM_ESC_SURF_DIRTY && (p->plane & NVRM_SS_PLANE_TRYLOCK);
    p->plane &= ~(NVRM_SS_PLANE_TRYLOCK | NVRM_SS_PLANE_GPU_MARK);
    // plane is a full uint32 from the caller and reaches IOGraphicsAccelerator2::deviceCacheForIOSurface
    // below. The plane > 15 refusals further down run after that call, and only on the dirty path.
    if (p->plane > 15) { p->status = NVRM_SS_NO_CACHE; return kIOReturnSuccess; }
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    struct NVRMRmHandles h; nvSVZero(&h, sizeof h);
    if (!task || !a || !nvAccelRmHandles(&h)) { p->status = NVRM_SS_OFF; return kIOReturnSuccess; }
    void *root = nvSurfaceRoot(5ULL * 1000 * 1000 * 1000);
    if (!root) { p->status = NVRM_SS_OFF; return kIOReturnSuccess; }
    void *surf = _ZN13IOSurfaceRoot13lookupSurfaceEjP4task(root, p->surfaceID, task);
    if (!surf) { p->status = NVRM_SS_NO_SURFACE; gNVSVRefused++; return kIOReturnSuccess; }
    if (!nvFamLock(a, tryOnly)) { ((OSObject *)surf)->release(); p->status = tryOnly ? NVRM_SS_BUSY : NVRM_SS_OFF; return kIOReturnSuccess; }
    void *cache = _ZN22IOGraphicsAccelerator223deviceCacheForIOSurfaceEP9IOSurfacej((void *)a, surf, p->plane);
    OSObject *ctx = cache ? *(OSObject *volatile *)((unsigned char *)cache + 0x20) : nullptr;
    NVResource *res = OSDynamicCast(NVResource, ctx);
    NVVidMemory *vm = res ? nvres_vidmem(res) : nullptr;
    if (cmd == NVRM_ESC_SURF_DIRTY) {
        const bool sameBacking = nvAccelRestoreParkedForDirty(res, vm, p->plane);
        p->status = (sameBacking && cache && res && vm && vm->fRmHandle)
            ? nvAccelSurfDirty(cache, res, p->plane) : NVRM_SS_NO_CACHE;
        if (p->status == 0) gNVSVDirty++; else gNVSVDirtyRefused++;
        if (nvSVDiag()) ALOG("SVDIAG dirty surface %u plane %u -> %#x (cache %d res %d vm %d)", p->surfaceID, p->plane, p->status,
                             cache ? 1 : 0, res ? 1 : 0, (vm && vm->fRmHandle) ? 1 : 0);
        if (gNVSVDirty + gNVSVDirtyRefused <= 6 || ((gNVSVDirty + gNVSVDirtyRefused) & 4095) == 0)
            ALOG("surfvram dirty: surface %u plane %u type 0x%x -> %#x (dirty %u, refused %u)", p->surfaceID, p->plane,
                 res ? (unsigned)((volatile unsigned char *)res)[0x14] : 0u, p->status, gNVSVDirty, gNVSVDirtyRefused);
        if (cache) ((OSObject *)cache)->release();
        nvFamUnlock(a);
        ((OSObject *)surf)->release();
        return kIOReturnSuccess;
    }
    if (vm && !vm->fRmHandle && !vm->fScanout) _ZN16IOAccelVidMemory4wireEv(vm);
    if (!cache || !res) p->status = NVRM_SS_NO_CACHE;
    else if (!vm || !vm->fRmHandle || !vm->fBytes) p->status = NVRM_SS_NO_VRAM;
    else if (p->size > vm->fBytes) p->status = NVRM_SS_TOO_SMALL;
    else {
        struct NVRMSurfShareRm g; nvSVZero(&g, sizeof g);
        g.version = NVRM_SS_RM_VERSION; g.op = NVRM_SS_RM_SHARE_KAPI;
        g.kapiDevice = h.kapiDevice; g.kapiMemory = vm->fRmHandle; g.target = p->hClient; g.status = NVRM_SS_OFF;
        IOService *nvrm = nvAccelNVRM();
        const OSSymbol *sym = OSSymbol::withCStringNoCopy(NVRM_SS_FN_RM);
        if (nvrm && sym && nvrm->callPlatformFunction(sym, false, &g, nullptr, nullptr, nullptr) == kIOReturnSuccess) {}
        if (sym) sym->release();
        p->status = g.status; p->hSrcClient = g.hClient; p->hSrcMemory = g.hObject; p->size = vm->fBytes;
    }
    if (p->status == 0) gNVSVOk++; else gNVSVRefused++;
    if (gNVSVOk + gNVSVRefused <= 8 || ((gNVSVOk + gNVSVRefused) & 1023) == 0)
        ALOG("surfvram: surface %u plane %u -> cache %p res %p vidmem %p (%llu B) -> client %#x mem %#x status %#x (ok %u, refused %u)",
             p->surfaceID, p->plane, cache, res, vm, vm ? vm->fBytes : 0ull, p->hSrcClient, p->hSrcMemory, p->status, gNVSVOk, gNVSVRefused);
    if (cache) ((OSObject *)cache)->release();
    nvFamUnlock(a);
    ((OSObject *)surf)->release();
    return kIOReturnSuccess;
}

#include <mach/mach_time.h>
static IOLock *volatile gNVSVStageLock;
static IOBufferMemoryDescriptor *gNVSVStageBuf;
static unsigned gNVSVStaged, gNVSVStageNoBuf, gNVSVStageBackoff;
static IOLock *nvSVStageLock(void)
{
    if (!gNVSVStageLock) {
        IOLock *l = IOLockAlloc();
        if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gNVSVStageLock)) IOLockFree(l);
    }
    return gNVSVStageLock;
}
static IOBufferMemoryDescriptor *nvSVStage(unsigned long long len)
{
    if (gNVSVStageBuf && gNVSVStageBuf->getLength() >= len) return gNVSVStageBuf;
    if (len > (64ull << 20) || gNVSVStageBackoff) { if (gNVSVStageBackoff) gNVSVStageBackoff--; return nullptr; }
    const unsigned long long want = (len + 0xFFFFFull) & ~0xFFFFFull;
    IOBufferMemoryDescriptor *b = IOBufferMemoryDescriptor::withOptions(kIODirectionInOut | kIOMemoryPhysicallyContiguous,
                                                                      (vm_size_t)want, PAGE_SIZE);
    if (b && b->prepare() != kIOReturnSuccess) { b->release(); b = nullptr; }
    if (!b) {
        gNVSVStageNoBuf++; gNVSVStageBackoff = 1024;
        ALOG("surfvram pageoff: no %llu B physically contiguous staging buffer (miss %u) -- per-page copies for the next 1024", want, gNVSVStageNoBuf);
        return nullptr;
    }
    if (gNVSVStageBuf) { gNVSVStageBuf->complete(); gNVSVStageBuf->release(); }
    gNVSVStageBuf = b;
    ALOG("surfvram pageoff: staging buffer %llu B, physically contiguous", want);
    return b;
}

#ifdef NMX_XEGFX
// The family asks for the event of this resource and then waits for it. IOSurfaceLock() does so holding no lock, after it has
// counted itself in the surface: +0x228 locks for reading, +0x22c locks for writing. Without either the surface is being
// destroyed, and nobody has to wait. IOSurface::synchronize_device_caches() keeps the cache until the wait is over, and the
// cache keeps this resource. No retain() here: resources are counted without atomics, only with the accelerator lock. And after
// a wait that ran out the cache is not made current again: the surface may have let go of it meanwhile. The end of the job does.
IOAccelEvent *NVResource::gartEvent()
{
    if (__atomic_load_n(&gLockJobsUsed, __ATOMIC_ACQUIRE) && __atomic_load_n(&gAccelLockOwner, __ATOMIC_RELAXED) != current_thread()) {
        volatile unsigned char *r = (volatile unsigned char *)this;
        void *cache = r[0x14] == 0xc0 ? *(void *volatile *)(r + 0xe0) : nullptr;
        unsigned char *surf = cache ? *(unsigned char *volatile *)((unsigned char *)cache + 0x10) : nullptr;
        const uint32_t reading = surf ? *(volatile uint32_t *)(surf + 0x228) : 0u;
        const uint32_t writing = surf ? *(volatile uint32_t *)(surf + 0x22c) : 0u;
        if (reading | writing) nvXeLockWait(_ZNK9IOSurface12getSurfaceIDEv(surf), writing != 0u);
    }
    return IOAccelResource2::gartEvent();
}
#endif

void NVResource::pageoff(IOAccelEvent *ev, bool a1, bool *out, unsigned long long a3)
{
    volatile unsigned char *r = (volatile unsigned char *)this;
    void *cache = *(void *volatile *)(r + 0xe0);
    NVVidMemory *vm = nvres_vidmem(this);
    struct NVRMRmHandles h; nvSVZero(&h, sizeof h);
    void *surf = (r[0x14] == 0xc0 && cache) ? *(void *volatile *)((unsigned char *)cache + 0x10) : nullptr;
    const uint32_t sid = surf ? _ZNK9IOSurface12getSurfaceIDEv(surf) : 0u;
    auto noteWrite = [sid](IOMemoryDescriptor *md) {
#ifdef NMX_XEGFX
        // The staging lock can be held. Compare both identities without taking xfLock.
        for (int i = 0; (md || sid) && i < XF_SLOTS; ++i)
            if ((md && __atomic_load_n(&gXfMd[i], __ATOMIC_ACQUIRE) == md) ||
                (sid && __atomic_load_n(&gXfSlotDstSid[i], __ATOMIC_ACQUIRE) == sid))
                __atomic_add_fetch(&gXfCpuWrites[i], 1ull, __ATOMIC_ACQ_REL);
#endif
    };
    if (nvSVDiag()) {
        volatile unsigned short *vd = *(unsigned short *volatile *)(r + 0x30);
        ALOG("SVDIAG pageoff surface %u type 0x%x vm %d rm %d scanout %d valid0 %#x valid6 %#x", sid,
             (unsigned)r[0x14], vm ? 1 : 0, (vm && vm->fRmHandle) ? 1 : 0, vm ? (int)vm->fScanout : -1, vd ? vd[0] : 0xffff, vd ? vd[6] : 0xffff);
    }
    const bool canCopy = surf && vm && vm->fRmHandle && !vm->fScanout && vm->fBytes && nvAccelRmHandles(&h);
    if (canCopy) nvSurfWaitReady(sid);
    IOMemoryDescriptor *md = surf ? (IOMemoryDescriptor *)_ZNK9IOSurface19getMemoryDescriptorEv(surf) : nullptr;
    if (!canCopy || !md || md->prepare(kIODirectionNone) != kIOReturnSuccess) {
        if (canCopy) {
            gNVSVPageoffFail++;
            ALOG("surfvram pageoff: res %p surface pages could not be wired (md %p) -- family pageoff instead", this, md);
        }
        noteWrite(md);
        IOAccelResource2::pageoff(ev, a1, out, a3);
        noteWrite(md);
        return;
    }
    bool mayUnwire = true;
    unsigned long long len = md->getLength();
    if (len > vm->fBytes) len = vm->fBytes;
    unsigned long long pages = (len + 4095) >> 12;
    bool ok = false; unsigned st = NVRM_SS_OFF; unsigned long long usec = 0, cpuUs = 0;
    bool staged = false;
    if (IOLock *lk = nvSVStageLock()) {
        IOLockLock(lk);
        IOBufferMemoryDescriptor *sb = nvSVStage(len);
        IOByteCount sl = 0;
        addr64_t sp = sb ? sb->getPhysicalSegment(0, &sl, kIOMemoryMapperNone) : 0;
        unsigned long long *spa = (sp && sl >= len && pages) ? (unsigned long long *)IOMalloc(pages * sizeof *spa) : nullptr;
        if (spa) {
            for (unsigned long long k = 0; k < pages; k++) spa[k] = sp + k * 4096;
            struct NVRMSurfPageoff q; nvSVZero(&q, sizeof q);
            q.version = NVRM_SS_RM_VERSION; q.status = NVRM_SS_OFF; q.kapiDevice = h.kapiDevice; q.kapiMemory = vm->fRmHandle;
            q.pages = spa; q.pageCount = pages; q.length = len;
            IOService *nvrm = nvAccelNVRM();
            const OSSymbol *sym = OSSymbol::withCStringNoCopy(NVRM_SS_FN_PAGEOFF);
            if (nvrm && sym) nvrm->callPlatformFunction(sym, false, &q, nullptr, nullptr, nullptr);
            if (sym) sym->release();
            st = q.status; usec = q.usec;
            if (st == 0) {
                const uint64_t t0 = mach_absolute_time();
                noteWrite(md);
                const IOByteCount w = md->writeBytes(0, sb->getBytesNoCopy(), (IOByteCount)len);
                noteWrite(md);
                cpuUs = (mach_absolute_time() - t0) / 1000;
                ok = (w == (IOByteCount)len);
                if (!ok) st = NVRM_SS_TOO_SMALL;
                else gNVSVStaged++;
            } else if (st == 0x65u) {
                ALOG("surfvram pageoff: CE copy TIMED OUT into the staging buffer -- abandoning it (%llu B)", (unsigned long long)sb->getLength());
                gNVSVStageBuf = nullptr;
            }
            staged = true;
            IOFree(spa, pages * sizeof *spa);
        }
        IOLockUnlock(lk);
    }
    unsigned long long *pa = (!staged && pages) ? (unsigned long long *)IOMalloc(pages * sizeof *pa) : nullptr;
    if (pa) {
        unsigned long long i = 0;
        for (IOByteCount off = 0; i < pages; ) {
            IOByteCount seglen = 0;
            addr64_t phys = md->getPhysicalSegment(off, &seglen, kIOMemoryMapperNone);
            if (!phys || !seglen) break;
            for (IOByteCount k = 0; k < seglen && i < pages; k += 4096, off += 4096) pa[i++] = phys + k;
        }
        if (i == pages) {
            struct NVRMSurfPageoff q; nvSVZero(&q, sizeof q);
            q.version = NVRM_SS_RM_VERSION; q.status = NVRM_SS_OFF; q.kapiDevice = h.kapiDevice; q.kapiMemory = vm->fRmHandle;
            q.pages = pa; q.pageCount = pages; q.length = len;
            IOService *nvrm = nvAccelNVRM();
            const OSSymbol *sym = OSSymbol::withCStringNoCopy(NVRM_SS_FN_PAGEOFF);
            if (nvrm && sym) {
                noteWrite(md);
                nvrm->callPlatformFunction(sym, false, &q, nullptr, nullptr, nullptr);
                noteWrite(md);
            }
            if (sym) sym->release();
            st = q.status; usec = q.usec; ok = st == 0;
            if (st == 0x65u) mayUnwire = false;
        }
        IOFree(pa, pages * sizeof *pa);
    }
    if (mayUnwire) md->complete(kIODirectionNone);
    else ALOG("surfvram pageoff: res %p CE copy TIMED OUT -- surface pages stay wired (%llu B)", this, len);
    if (ok) {
        nvSVPend(sid, 0);
        volatile unsigned short *valid = *(unsigned short *volatile *)(r + 0x30);
        if (valid) valid[0] |= 1;
        gNVSVPageoff++;
    } else gNVSVPageoffFail++;
    if (out) *out = ok;
    if (gNVSVPageoff + gNVSVPageoffFail <= 8 || ((gNVSVPageoff + gNVSVPageoffFail) & 1023) == 0)
        ALOG("surfvram pageoff: res %p %llu B on the copy engine -> %#x in %llu us%s + cpu %llu us (ok %u, failed %u, staged %u)",
             this, len, st, usec, staged ? " (staged)" : " (per page)", cpuUs, gNVSVPageoff, gNVSVPageoffFail, gNVSVStaged);
}

static IOSurface *gIopFlipFront[kNvMaxFB], *gIopFlipPrev[kNvMaxFB];
static bool gIopFlipped[kNvMaxFB];
static unsigned gIopFlipLogs;
static bool nvAccelIopFlipNo(int why) { OSAddAtomic64(1, &gCntIopFlipNo[why & 7]); return false; }
struct NVIopFlipCache { IOSurface *s; NVResource *res; NVVidMemory *vm; void *kmem; unsigned long long bytes; unsigned long long use; };
static NVIopFlipCache gIopFlipCache[8];
static IOSimpleLock *gIopFlipCacheLock;
static unsigned long long gIopFlipCacheTick;
static bool nvAccelIopCacheGet(IOSurface *s, NVResource **res, NVVidMemory **vm, void **kmem, unsigned long long *bytes)
{
    if (!gIopFlipCacheLock) return false;
    bool hit = false;
    IOSimpleLockLock(gIopFlipCacheLock);
    for (unsigned i = 0; i < 8; i++) if (gIopFlipCache[i].s == s) {
        NVVidMemory *v = gIopFlipCache[i].vm;
        if (v && v->fRmHandle == gIopFlipCache[i].kmem && v->fBytes == gIopFlipCache[i].bytes) {
            *res = gIopFlipCache[i].res; *vm = v; *kmem = gIopFlipCache[i].kmem; *bytes = gIopFlipCache[i].bytes;
            gIopFlipCache[i].use = ++gIopFlipCacheTick; hit = true;
        }
        break;
    }
    IOSimpleLockUnlock(gIopFlipCacheLock);
    return hit;
}
static void nvAccelIopCachePut(IOSurface *s, NVResource *res, NVVidMemory *vm, void *kmem, unsigned long long bytes)
{
    if (!gIopFlipCacheLock) { IOSimpleLock *l = IOSimpleLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gIopFlipCacheLock)) IOSimpleLockFree(l); }
    if (!gIopFlipCacheLock) return;
    IOSurface *drop = nullptr;
    ((OSObject *)s)->retain();
    IOSimpleLockLock(gIopFlipCacheLock);
    unsigned k = 0;
    for (unsigned i = 0; i < 8; i++) {
        if (gIopFlipCache[i].s == s) { k = i; break; }
        if (!gIopFlipCache[i].s) { k = i; break; }
        if (gIopFlipCache[i].use < gIopFlipCache[k].use) k = i;
    }
    drop = gIopFlipCache[k].s;
    gIopFlipCache[k].s = s; gIopFlipCache[k].res = res; gIopFlipCache[k].vm = vm; gIopFlipCache[k].kmem = kmem;
    gIopFlipCache[k].bytes = bytes; gIopFlipCache[k].use = ++gIopFlipCacheTick;
    IOSimpleLockUnlock(gIopFlipCacheLock);
    if (drop) ((OSObject *)drop)->release();
}
extern "C" {
void _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(void *pipe, void *arg);
struct thread_call *thread_call_allocate(void (*func)(void *, void *), void *param0);
int thread_call_enter(struct thread_call *call);
}
// next/nextF: one frame WindowServer presented while the previous flip was still in flight past the bound, taken by
// the worker as soon as that flip lands (guarded by gIopAsLock, like busy's clearing).
struct NVIopAsync { void *pipe; IOService *fb; IOSurface *s; struct NVRMFlipRequest f; volatile SInt32 busy; struct thread_call *call;
                    IOSurface *next; struct NVRMFlipRequest nextF; };
static NVIopAsync gIopAs[kNvMaxFB];
static SInt32 gIopAsyncRefuseRun;
// WindowServer's next present waits here while the previous asynchronous flip is still on its way to the panel. It
// waited in IOSleep(1) steps, each overshooting by a millisecond or more - a large slice of a 6.9 ms frame at 144 Hz,
// where the desktop then ran near half the panel rate. The flip's worker wakes the waiter when it finishes; the busy
// flag is still re-read at least every 250 us. The bound is one refresh period and a quarter, published by the
// framebuffer from its mode (NVRMFlipWaitUs): a flip in flight lands at the next vblank, so a wait past that only
// holds WindowServer's thread; the frame is dropped instead and the next one follows the flip.
static IOLock *gIopAsLock;
static uint64_t nvAccelFlipWaitUsEx(IOService *fb, bool *hasPropOut)
{
    if (hasPropOut) *hasPropOut = false;
    // A retained copy: a mode switch republishes the property, which releases the number getProperty would return.
    OSObject *o = fb ? fb->copyProperty("NVRMFlipWaitUs") : nullptr;
    OSNumber *n = OSDynamicCast(OSNumber, o);
    const uint64_t us = n ? n->unsigned64BitValue() : 0ull;
    if (o) o->release();
    if (us > 0ull) {
        if (hasPropOut) *hasPropOut = true;
        return us;
    }
    return 50000ull;   // before the framebuffer has a mode, the old 50 ms
}
static uint64_t nvAccelFlipWaitUs(IOService *fb)
{
    return nvAccelFlipWaitUsEx(fb, nullptr);
}
// What the framebuffer's answer to a flip means for the frame: on the panel, kept (busy: the flip before it is still
// landing, the next present follows it), or refused (copied, and three in a row turn the asynchronous swap off).
enum { kNvFlipShown = 0, kNvFlipKept = 1, kNvFlipRefused = 2 };
static int nvAccelFlipOutcome(IOReturn rr)
{
    return rr == kIOReturnSuccess ? kNvFlipShown : rr == kIOReturnBusy ? kNvFlipKept : kNvFlipRefused;
}
static bool nvAccelIopAsyncBusy(const void *pipe, unsigned int txnId)
{
#ifdef NMX_XEGFX
    if (__atomic_load_n(&hdmiPipe, __ATOMIC_ACQUIRE) == pipe) return true;
#endif
    if (XEFLIP_BUSY(pipe, txnId)) return true;
    for (unsigned h = 0; h < kNvMaxFB; h++)
        if (gIopAs[h].pipe == pipe && __atomic_load_n(&gIopAs[h].busy, __ATOMIC_ACQUIRE)) return true;
    return false;
}
static void nvAccelIopAsyncRun(void *p0, void *)
{
    NVIopAsync *e = (NVIopAsync *)p0;
    const unsigned head = (unsigned)(e - gIopAs);
    IOSurface *s = e->s; e->s = nullptr;
  again:
    nvSurfWaitReady(s->getSurfaceID());   // WindowServer did not wait for this composite; the flip does, off its thread
    const OSSymbol *sym = OSSymbol::withCStringNoCopy("nvFlipToSurfacePure");
    IOReturn rr = sym ? e->fb->callPlatformFunction(sym, false, &e->f, nullptr, nullptr, nullptr) : kIOReturnNoMemory;
    if (sym) sym->release();
    const int outcome = nvAccelFlipOutcome(rr);
    if (outcome == kNvFlipShown) {
        gIopAsyncRefuseRun = 0;
        if (gIopFlipPrev[head]) ((OSObject *)gIopFlipPrev[head])->release();
        gIopFlipPrev[head] = gIopFlipFront[head]; gIopFlipFront[head] = s; gIopFlipped[head] = true;
        const SInt64 n = OSAddAtomic64(1, &gCntIopFlip); OSAddAtomic64(1, &gCntIopAsync);
        if (n < 4 || n == 600 || (n & 0xffff) == 0)
            ALOG("iop: ASYNC swap #%lld head %u: surface 0x%x %ux%u pitch %u scanned out of its own VRAM (flipResult %d)",
                 (long long)n + 1, head, s->getSurfaceID(), e->f.width, e->f.height, e->f.pitch, e->f.flipResult);
    } else if (outcome == kNvFlipKept) {
        OSAddAtomic64(1, &gCntIopLate);
        ((OSObject *)s)->release();
    } else {
        OSAddAtomic64(1, &gCntIopAsyncRefused); OSAddAtomic64(1, &gCntIopFlipNo[7]);
        if (gIopFlipLogs < 8) { gIopFlipLogs++; ALOG("iop: async flip REFUSED (0x%x, flipResult %d) head %u -- that frame is not on the panel",
                                                     (unsigned)rr, e->f.flipResult, head); }
        if (++gIopAsyncRefuseRun >= 3 && gIopAsync) {
            gIopAsync = 0;
            ALOG("iop: b89k 3 async refusals in a row -- debug.nvaccel_iop_async=0 (synchronous flip, which copies on refusal)");
        }
        ((OSObject *)s)->release();
    }
    // A frame queued behind this flip follows it at once; otherwise the worker is free and the waiter is woken.
    IOSurface *queued = nullptr;
    if (gIopAsLock) {
        IOLockLock(gIopAsLock);
        queued = e->next; e->next = nullptr;
        if (queued) { for (unsigned i = 0; i < sizeof e->f; i++) ((volatile unsigned char *)&e->f)[i] = ((const volatile unsigned char *)&e->nextF)[i]; }
        else { __atomic_store_n(&e->busy, 0, __ATOMIC_RELEASE); IOLockWakeup(gIopAsLock, (event_t)&e->busy, false); }
        IOLockUnlock(gIopAsLock);
    } else {
        __atomic_store_n(&e->busy, 0, __ATOMIC_RELEASE);
    }
    _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(e->pipe, nullptr);
    if (queued) { s = queued; goto again; }
}
static bool nvAccelIopAsyncStart(void *pipe, IOService *fb, unsigned head, IOSurface *s, const struct NVRMFlipRequest *f)
{
    NVIopAsync *e = &gIopAs[head];
    if (!gIopAsLock) { IOLock *l = IOLockAlloc(); if (l && !OSCompareAndSwapPtr(nullptr, l, (void *volatile *)&gIopAsLock)) IOLockFree(l); }
    if (__atomic_load_n(&e->busy, __ATOMIC_ACQUIRE)) {
        uint64_t end = 0; clock_interval_to_deadline((uint32_t)nvAccelFlipWaitUs(fb), kMicrosecondScale, &end);
        while (__atomic_load_n(&e->busy, __ATOMIC_ACQUIRE) && mach_absolute_time() < end) {
            if (!gIopAsLock) { IOSleep(1); continue; }
            uint64_t next = 0; clock_interval_to_deadline(250, kMicrosecondScale, &next);
            if (next > end) next = end;
            IOLockLock(gIopAsLock);
            if (__atomic_load_n(&e->busy, __ATOMIC_ACQUIRE))
                IOLockSleepDeadline(gIopAsLock, (event_t)&e->busy, next, THREAD_UNINT);
            IOLockUnlock(gIopAsLock);
        }
    }
    if (__atomic_load_n(&e->busy, __ATOMIC_ACQUIRE) && gIopAsLock) {
        // Still in flight past the bound: this frame is queued for the worker instead of holding WindowServer any
        // longer, replacing an older queued frame (that one is the dropped frame the counter names).
        IOLockLock(gIopAsLock);
        if (__atomic_load_n(&e->busy, __ATOMIC_ACQUIRE) && e->pipe == pipe && e->fb == fb) {
            IOSurface *old = e->next;
            ((OSObject *)s)->retain();
            e->next = s;
            for (unsigned i = 0; i < sizeof *f; i++) ((volatile unsigned char *)&e->nextF)[i] = ((const unsigned char *)f)[i];
            IOLockUnlock(gIopAsLock);
            if (old) { OSAddAtomic64(1, &gCntIopAsyncDrop); ((OSObject *)old)->release(); }
            return true;
        }
        IOLockUnlock(gIopAsLock);
    }
    if (__atomic_load_n(&e->busy, __ATOMIC_ACQUIRE)) {
        OSAddAtomic64(1, &gCntIopAsyncDrop);
        return true;
    }
    if (!e->call) e->call = thread_call_allocate(nvAccelIopAsyncRun, e);
    if (!e->call) return false;
    ((OSObject *)s)->retain();
    e->pipe = pipe; e->fb = fb; e->s = s;
    for (unsigned i = 0; i < sizeof *f; i++) ((volatile unsigned char *)&e->f)[i] = ((const unsigned char *)f)[i];
    __atomic_store_n(&e->busy, 1, __ATOMIC_RELEASE);
    thread_call_enter(e->call);
    return true;
}
static bool nvAccelIopFlip(IOService *fb, unsigned head, IOSurface *s, void *pipe)
{
    if (!gIopFlip || !fb || !s || head >= kNvMaxFB) return false;
    // zero-copy scan-out is an NVIDIA display-engine flip; another vendor's panel (NMIntelFB) always takes the copy
    if (!fb->metaCast("NVRMNVDAFramebuffer")) return false;
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!a) return nvAccelIopFlipNo(1);
    if (s->getPixelFormat() != 0x42475241u) return nvAccelIopFlipNo(2);
    NVResource *res = nullptr; NVVidMemory *vm = nullptr; void *kmem = nullptr; unsigned long long bytes = 0;
    if (nvAccelIopCacheGet(s, &res, &vm, &kmem, &bytes)) {
        OSAddAtomic64(1, &gCntIopFlipHit);
    } else {
        if (!nvFamLock(a, true)) return nvAccelIopFlipNo(3);
        void *cache = _ZN22IOGraphicsAccelerator223deviceCacheForIOSurfaceEP9IOSurfacej((void *)a, (void *)s, 0);
        OSObject *ctx = cache ? *(OSObject *volatile *)((unsigned char *)cache + 0x20) : nullptr;
        res = OSDynamicCast(NVResource, ctx);
        vm = res ? nvres_vidmem(res) : nullptr;
        kmem = (vm && vm->fRmHandle && vm->fBytes && !vm->fScanout) ? vm->fRmHandle : nullptr;
        bytes = vm ? vm->fBytes : 0;
        if (cache) ((OSObject *)cache)->release();
        nvFamUnlock(a);
        OSAddAtomic64(1, &gCntIopFlipMiss);
        if (kmem) nvAccelIopCachePut(s, res, vm, kmem, bytes);
    }
    volatile unsigned short *valid = res ? *(unsigned short *volatile *)((volatile unsigned char *)res + 0x30) : nullptr;
    const bool vramNewest = valid && (valid[6] & 1u);
    if (!kmem) return nvAccelIopFlipNo(4);
    if (!vramNewest) return nvAccelIopFlipNo(5);
    // Checked against the allocation this flip submits (vm, resolved above and cached), not re-resolved from the
    // resource: this runs outside the family lock, and the record must describe the VRAM that is about to be scanned.
    if (!nvAccelIopVramFlippable(vramNewest, nvAccelPluginWrote(res->fPluginWroteCookie, vm->fAllocationCookie))) {
        const SInt64 n = OSAddAtomic64(1, &gCntIopUnwritten);
        if (n < 4 || (n & 0xfff) == 0)
            ALOG("iop: surface 0x%x: VRAM marked newest but the plugin never wrote it -- copying its system memory instead of flipping (%lld so far)",
                 s->getSurfaceID(), (long long)n + 1);
        return false;
    }
    const unsigned long long W = s->getWidth(), H = s->getHeight(), P = s->getBytesPerRow();
    if (!W || !H || P < 4 * W || H * P > bytes) return nvAccelIopFlipNo(6);
    struct NVRMFlipRequest f; nvSVZero(&f, sizeof f);
    f.version = NVRM_FLIP_ABI_VERSION; f.kapiMemory = kmem; f.allocationCookie = vm->fAllocationCookie; f.width = (unsigned)W; f.height = (unsigned)H; f.pitch = (unsigned)P;
    if (gIopAsync && pipe) return nvAccelIopAsyncStart(pipe, fb, head, s, &f);
    nvSurfWaitReady(s->getSurfaceID());
    const OSSymbol *sym = OSSymbol::withCStringNoCopy("nvFlipToSurfacePure");
    IOReturn rr = sym ? fb->callPlatformFunction(sym, false, &f, nullptr, nullptr, nullptr) : kIOReturnNoMemory;
    if (sym) sym->release();
    if (nvAccelFlipOutcome(rr) == kNvFlipKept) { OSAddAtomic64(1, &gCntIopLate); return true; }   // the frame on the panel stays
    if (rr != kIOReturnSuccess) {
        if (gIopFlipLogs < 8) { gIopFlipLogs++; ALOG("iop: flip REFUSED (0x%x, flipResult %d) head %u %llux%llu pitch %llu -- copying",
                                                     (unsigned)rr, f.flipResult, head, W, H, P); }
        return nvAccelIopFlipNo(7);
    }
    ((OSObject *)s)->retain();
    if (gIopFlipPrev[head]) ((OSObject *)gIopFlipPrev[head])->release();
    gIopFlipPrev[head] = gIopFlipFront[head]; gIopFlipFront[head] = s; gIopFlipped[head] = true;
    const SInt64 n = OSAddAtomic64(1, &gCntIopFlip);
    if (n < 4 || n == 600 || (n & 0xffff) == 0)
        ALOG("iop: zero-copy swap #%lld head %u: surface 0x%x %llux%llu pitch %llu scanned out of its own VRAM (flipResult %d)",
             (long long)n + 1, head, s->getSurfaceID(), W, H, P, f.flipResult);
    return true;
}
static int nvaccel_crc_sysctl SYSCTL_HANDLER_ARGS
{
    unsigned v = 0;
#ifdef NVACCEL_HAS_CRC
    NVAccel *a = NVAccel::retainLive();
    IOService *fb = a ? a->fFB : nullptr;
    IOService *nub = fb ? fb->getProvider() : nullptr;
    OSNumber *n = nub ? OSDynamicCast(OSNumber, nub->getProperty("nvkms-kapi")) : nullptr;
    struct NvKmsKapiFunctionsTable *k = n ? (struct NvKmsKapiFunctionsTable *)(uintptr_t)n->unsigned64BitValue() : nullptr;
    struct NVRMRmHandles h; nvSVZero(&h, sizeof h);
    if (k && k->getCRC32 && gCrcHead >= 0 && gCrcHead < 8 && nvAccelRmHandles(&h) && h.kapiDevice) {
        struct NvKmsKapiCrcs c; nvSVZero(&c, sizeof c);
        if (k->getCRC32((struct NvKmsKapiDevice *)h.kapiDevice, (NvU32)gCrcHead, &c))
            v = c.compositorCrc32.supported ? c.compositorCrc32.value : (c.outputCrc32.supported ? c.outputCrc32.value : 0);
    }
    if (a) a->release();
#endif
    int out = (int)v;
    return sysctl_handle_int(oidp, &out, 0, req);
}
static void nvAccelIopHome(IOService *fb, unsigned head)
{
    if (!fb || head >= kNvMaxFB || !gIopFlipped[head] || !fb->metaCast("NVRMNVDAFramebuffer")) return;
    struct NVRMFlipRequest f; nvSVZero(&f, sizeof f);
    f.version = NVRM_FLIP_ABI_VERSION; f.flags = 1u;
    const OSSymbol *sym = OSSymbol::withCStringNoCopy("nvFlipToSurfacePure");
    IOReturn rr = sym ? fb->callPlatformFunction(sym, false, &f, nullptr, nullptr, nullptr) : kIOReturnNoMemory;
    if (sym) sym->release();
    OSAddAtomic64(1, &gCntIopFlipHome);
    // Busy: the flip before HOME is still landing and HOME was not submitted, so the panel is not home yet and the
    // next copied frame tries again. Clearing the flag here left every later copy offscreen behind that flip.
    if (rr == kIOReturnBusy) return;
    if (rr != kIOReturnSuccess && gIopFlipLogs < 8) { gIopFlipLogs++; ALOG("iop: HOME flip refused (0x%x) head %u", (unsigned)rr, head); }
    gIopFlipped[head] = false;
}
// True when the surface's system memory holds its newest pixels, after moving them there if the GPU drew them into VRAM.
// Waits a few ms for the accelerator lock and does not clear the pending mark when the
// page-off fails. At most 4 frames in a row are held back per head: a surface that never syncs is copied as before
// rather than freezing the panel.
static unsigned gIopCopyHeld[kNvMaxFB];
static bool nvAccelSurfCopyReady(IOSurface *s, unsigned head)
{
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!s || !a) return true;
    const unsigned id = _ZNK9IOSurface12getSurfaceIDEv((void *)s);
    bool ready = !nvSVPend(id, 2);
    if (!ready) {
        bool locked = false;
        for (unsigned i = 0; i < 8 && !(locked = nvFamLock(a, true)); i++) IOSleep(1);
        if (locked) {
            void *cache = _ZN22IOGraphicsAccelerator223deviceCacheForIOSurfaceEP9IOSurfacej((void *)a, (void *)s, 0);
            OSObject *ctx = cache ? *(OSObject *volatile *)((unsigned char *)cache + 0x20) : nullptr;
            NVResource *res = OSDynamicCast(NVResource, ctx);
            volatile unsigned short *valid = res ? *(unsigned short *volatile *)((volatile unsigned char *)res + 0x30) : nullptr;
            if (!res || !valid || (valid[0] & 1u)) ready = true;
            else if (!nvAccelIopCopyNeedsPageoff(false, nvAccelResPluginWrote(res))) { ready = true; OSAddAtomic64(1, &gCntIopCopyUnwritten); }
            else { bool out = false; res->pageoff(nullptr, true, &out, 0); ready = out || (valid[0] & 1u); }
            if (ready) nvSVPend(id, 0);
            if (cache) ((OSObject *)cache)->release();
            nvFamUnlock(a);
        }
    }
    if (head >= kNvMaxFB) return true;
    if (ready) { gIopCopyHeld[head] = 0; return true; }
    if (++gIopCopyHeld[head] > 4) { gIopCopyHeld[head] = 0; return true; }
    OSAddAtomic64(1, &gCntIopCopySkip);
    return false;
}

static unsigned nvVaAllocLogged;

static unsigned long long nvAccelGpuVaAlloc(IOAccelMemoryMap *map,
                                            unsigned long long len, unsigned long long align)
{
    NVMemoryMap *mm = OSDynamicCast(NVMemoryMap, map);
    if (!mm || !len) return 0;
    if (mm->fGpuVa) return mm->fGpuVa;
#ifdef NMX_XEGFX
    {
        IOLock *vl = __atomic_load_n(&gXeVaLock, __ATOMIC_ACQUIRE);
        if (!vl) {
            IOLock *cand = IOLockAlloc();
            if (cand && !OSCompareAndSwapPtr(nullptr, cand, (void *volatile *)&gXeVaLock))
                IOLockFree(cand);
            vl = __atomic_load_n(&gXeVaLock, __ATOMIC_ACQUIRE);
        }
        if (!vl) return 0;
        IOLockLock(vl);
        if (!gXeVa) gXeVa = IORangeAllocator::withRange(0x10000000000ull, 0, 0, IORangeAllocator::kLocking);
        IORangeScalar va = 0;
        const unsigned long long a = align > 4096 ? align : 4096, l = (len + 4095) & ~4095ull;
        bool ok = gXeVa && gXeVa->allocate(l, &va, a);
        IOLockUnlock(vl);
        if (!ok) return 0;
        mm->fHVirt = 1; mm->fGpuVa = 0x100000000ull + va; mm->fVaLen = l;
        return mm->fGpuVa;
    }
#endif

    struct NVRMRmHandles h;
    if (!nvAccelRmHandles(&h)) return 0;

    struct NVRMGpuVaRequest g;
    nvAccelZero(&g, sizeof g);
    g.version = NVRM_GPUVA_ABI_VERSION;
    g.kapiDevice = h.kapiDevice;
    g.size = len; g.align = align;
    if (nvAccelGpuVaCall(NVRM_GPUVA_FN_ALLOC, &g) != kIOReturnSuccess || !g.gpuva) {
        if (nvVaAllocLogged < 8) { nvVaAllocLogged++;
            ALOG("gpuVaAlloc: RM refused %llu bytes (align %llu) -> status 0x%x", len, align, g.status); }
        return 0;
    }
    mm->fHVirt = g.hVirt; mm->fGpuVa = g.gpuva; mm->fVaLen = len;
    if (nvVaAllocLogged < 8) { nvVaAllocLogged++;
        ALOG("gpuVaAlloc: %llu bytes -> gpuVA 0x%llx (hVirt 0x%x)", len, g.gpuva, g.hVirt); }
    return g.gpuva;
}

static void nvAccelGpuVaFree(IOAccelMemoryMap *map)
{
    NVMemoryMap *mm = OSDynamicCast(NVMemoryMap, map);
    if (!mm || !mm->fHVirt) return;
#ifdef NMX_XEGFX
    if (gXeVa && mm->fGpuVa) gXeVa->deallocate(mm->fGpuVa - 0x100000000ull, mm->fVaLen);
    OSAddAtomic64(1, &gCntMapFree);
    mm->fHVirt = 0; mm->fGpuVa = 0; mm->fVaLen = 0; mm->fMapped = false;
    return;
#endif
    struct NVRMRmHandles h;
    if (!nvAccelRmHandles(&h)) return;
    struct NVRMGpuVaRequest g;
    nvAccelZero(&g, sizeof g);
    g.version = NVRM_GPUVA_ABI_VERSION;
    g.kapiDevice = h.kapiDevice;
    g.hVirt = mm->fHVirt; g.hMemory = mm->fMapped ? mm->fHRmMemory : 0; g.size = mm->fVaLen;
    g.gpuva = mm->fGpuVa;
    nvAccelGpuVaCall(NVRM_GPUVA_FN_FREE, &g);
    OSAddAtomic64(1, &gCntMapFree);
    mm->fHVirt = 0; mm->fGpuVa = 0; mm->fVaLen = 0; mm->fMapped = false;
}

bool NVMemoryMap::commitIntoGPUPageTable()
{
    if (fMapped) return true;
#ifdef NMX_XEGFX
    // no GPU page table to fill: ANV renders through its own GEM objects, these addresses are bookkeeping only
    fMapped = true; OSAddAtomic64(1, &gCntMapCommit);
    return true;
#endif
    NVVidMemory *vm = OSDynamicCast(NVVidMemory, fMem);
    void *kapiMem = vm ? vm->fRmHandle : nullptr;
    unsigned long long len = fVaLen ? fVaLen : getLength();
    if (!fHVirt || !kapiMem || !len) {
        if (fCommits < 8) { fCommits++;
            ALOG("MM commit: NOT MAPPED -- hVirt 0x%x kapiMem %p len %llu (mem %p%s)",
                 fHVirt, kapiMem, len, fMem, vm ? "" : ", not an NVVidMemory"); }
        return false;
    }
    struct NVRMRmHandles h;
    if (!nvAccelRmHandles(&h)) return false;
    struct NVRMGpuVaRequest g;
    nvAccelZero(&g, sizeof g);
    g.version = NVRM_GPUVA_ABI_VERSION;
    g.kapiDevice = h.kapiDevice; g.kapiMemory = kapiMem;
    g.hVirt = fHVirt; g.size = len;
    g.isVidmem = 1;
    if (nvAccelGpuVaCall(NVRM_GPUVA_FN_MAP, &g) != kIOReturnSuccess) {
        if (fCommits < 8) { fCommits++;
            ALOG("MM commit: MAP_MEMORY_DMA refused gpuVA 0x%llx len %llu -> status 0x%x",
                 fGpuVa, len, g.status); }
        return false;
    }
    fHRmMemory = g.hMemory; fMapped = true;
    OSAddAtomic64(1, &gCntMapCommit);
    if (g.gpuva) fGpuVa = g.gpuva;
    if (fCommits < 8) { fCommits++;
        ALOG("MM commit: MAPPED gpuVA 0x%llx len %llu <- hMem 0x%x  *** the GPU can reach these bytes ***",
             fGpuVa, len, g.hMemory); }
    return true;
}

void NVMemoryMap::releaseFromGPUPageTable()
{
    if (!fMapped || !fHVirt) return;
#ifdef NMX_XEGFX
    fMapped = false; OSAddAtomic64(1, &gCntMapRelease);
    return;
#endif
    struct NVRMRmHandles h;
    if (!nvAccelRmHandles(&h)) return;
    struct NVRMGpuVaRequest g;
    nvAccelZero(&g, sizeof g);
    g.version = NVRM_GPUVA_ABI_VERSION;
    g.kapiDevice = h.kapiDevice;
    g.hVirt = fHVirt; g.hMemory = fHRmMemory; g.size = fVaLen;
    g.gpuva = fGpuVa;
    g.flags = NVRM_GPUVA_FLAG_UNMAP_ONLY;
    nvAccelGpuVaCall(NVRM_GPUVA_FN_FREE, &g);
    fMapped = false;
    OSAddAtomic64(1, &gCntMapRelease);
}

static void nvAccelWriteStamp(int index, unsigned int value)
{
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!a || !a->fStamps || index < 0 || index >= 4096) return;
    volatile unsigned int *base = (volatile unsigned int *)a->fStamps->getBytesNoCopy();
    if (!base) return;
    base[index] = value;
}

static unsigned nvFrontSamples, nvFrontFlips;
static unsigned nvFrontLastSum;
static void nvAccelSampleFront(NVVidMemory *vm, unsigned w, unsigned h, unsigned pitch)
{
    if (!vm || !vm->fKva || !pitch || !w || !h) return;
#define NVFRONT_EVERY 10u
    if (++nvFrontFlips % NVFRONT_EVERY) return;
    if (nvFrontSamples >= 40) return;
    nvFrontSamples++;
    const volatile unsigned int *px = (const volatile unsigned int *)vm->fKva;
    const unsigned ppr = pitch / 4;
    unsigned n = 0, nonzero = 0, sum = 0;
    for (unsigned y = 0; y < h; y += 8)
        for (unsigned x = 0; x < w; x += 8) {
            unsigned v = px[y * ppr + x];
            sum = sum * 33u + v; if (v) nonzero++; n++;
        }
    const unsigned p1 = (w > 100  && h > 100)  ? px[100  * ppr + 100]  : 0u;
    const unsigned p2 = (w > 960  && h > 540)  ? px[540  * ppr + 960]  : 0u;
    const unsigned p3 = (w > 1800 && h > 1000) ? px[1000 * ppr + 1800] : 0u;
    const bool moved = (nvFrontSamples > 1) && (sum != nvFrontLastSum);
    ALOG("FRONT SURFACE sample %u: sum 0x%08x %s nonzero %u/%u "
         "px(100,100)=0x%08x px(960,540)=0x%08x px(1800,1000)=0x%08x %ux%u pitch %u",
         nvFrontSamples, sum,
         moved ? "*** MOVED -- A LIVE WRITER IS PAINTING THE SCANNED-OUT SURFACE ***"
               : (nvFrontSamples > 1 ? "(UNCHANGED since last sample -- frozen, not proof of a picture)"
                                     : "(first sample -- motion is the proof, wait for the next)"),
         nonzero, n, p1, p2, p3, w, h, pitch);
    nvFrontLastSum = sum;
}

static unsigned nvSwapProbes;
static void nvAccelResStats(IOAccelResource2 *res, const char *tag)
{
    if (!res) { ALOG("  swap %s: (null)", tag); return; }
    NVVidMemory *vm = nvres_vidmem(res);
    const unsigned char *r = (const unsigned char *)res;
    const unsigned w     = *(const volatile unsigned short *)(r + 0xb0);
    const unsigned h     = *(const volatile unsigned short *)(r + 0xb2);
    const unsigned pitch = *(const volatile unsigned int   *)(r + 0xb8);
    if (!vm || !vm->fKva || !pitch || !w || !h) {
        ALOG("  swap %s: %ux%u pitch %u vm %p kva %p scanout %d -- NOT SAMPLEABLE",
             tag, w, h, pitch, vm, vm ? vm->fKva : nullptr, vm ? (int)vm->fScanout : -1);
        return;
    }
    const volatile unsigned int *px = (const volatile unsigned int *)vm->fKva;
    const unsigned ppr = pitch / 4;
    unsigned n = 0, nonzero = 0, sum = 0;
    for (unsigned y = 0; y < h; y += 8)
        for (unsigned x = 0; x < w; x += 8) {
            unsigned v = px[y * ppr + x];
            sum = sum * 33u + v; if (v) nonzero++; n++;
        }
    ALOG("  swap %s: %ux%u pitch %u scanout %d  sum 0x%08x  nonzero %u/%u  %s",
         tag, w, h, pitch, (int)vm->fScanout, sum, nonzero, n,
         nonzero ? "*** HAS CONTENT -- THIS IS THE SOURCE ***" : "(empty)");
}
bool nvAccelResHasContent(IOAccelResource2 *res)
{
    if (!res) return false;
    NVVidMemory *vm = nvres_vidmem(res);
    if (!vm || !vm->fKva) return false;
    const unsigned char *r = (const unsigned char *)res;
    const unsigned w     = *(const volatile unsigned short *)(r + 0xb0);
    const unsigned h     = *(const volatile unsigned short *)(r + 0xb2);
    const unsigned pitch = *(const volatile unsigned int   *)(r + 0xb8);
    if (!w || !h || pitch < 4) return false;
    const volatile unsigned int *px = (const volatile unsigned int *)vm->fKva;
    const unsigned ppr = pitch / 4;
    for (unsigned iy = 1; iy <= 4; iy++)
        for (unsigned ix = 1; ix <= 4; ix++) {
            const unsigned x = (w * ix) / 5, y = (h * iy) / 5;
            if (x < w && y < h && px[y * ppr + x]) return true;
        }
    return false;
}

void nvAccelSwapProbe(IOAccelResource2 *a1, IOAccelResource2 *a2)
{
    if (nvSwapProbes >= 6) return;
    nvSwapProbes++;
    ALOG("SWAP PROBE %u -- which argument holds the composited frame?", nvSwapProbes);
    nvAccelResStats(a1, "a1");
    nvAccelResStats(a2, "a2");
}

static unsigned nvFlipWhy = 0;
#define NVFLIPWHY(...) do { if (nvFlipWhy < 20) { nvFlipWhy++; ALOG(__VA_ARGS__); } } while (0)

#define NVSCANOUT_COPY_MAX 120
static unsigned nvScanoutCopies = 0;
#ifdef NMX_XEGFX
// over XeGfx this copy is how WindowServer's frames reach the panel (N-254), not a bring-up probe: no cap, counted
static SInt64 gCntScanoutCopies;
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_scanout_copies, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntScanoutCopies,
            "composited frames copied onto the boot framebuffer by the swap path");
// the copy runs on ws_main_thread, so its cost is WindowServer's frame time: last, max, total in us, and self-copies skipped
static SInt64 gScanoutLastUs, gScanoutMaxUs, gScanoutSumUs, gCntScanoutSelf;
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_scanout_last_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gScanoutLastUs, "last scanout copy, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_scanout_max_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gScanoutMaxUs, "slowest scanout copy, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_scanout_sum_us, CTLFLAG_RD | CTLFLAG_LOCKED, &gScanoutSumUs, "all scanout copies, us");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_scanout_self, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntScanoutSelf,
            "swaps whose source was the scanout itself (copy skipped)");
// how far CoreDisplay gets with the display pipe (thanhnndev: it submits transactions only after AGDC 0x2001 is accepted)
SInt64 gCntPipeInit, gCntPipeValidate, gCntPipeComplete, gCntPipePerform;
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_pipe_init, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntPipeInit, "NVDisplayPipe::initFramebufferResource calls");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_pipe_validate, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntPipeValidate, "validateTransaction calls");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_pipe_complete, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntPipeComplete, "isTransactionComplete calls");
SYSCTL_QUAD(_debug, OID_AUTO, nvaccel_pipe_perform, CTLFLAG_RD | CTLFLAG_LOCKED, &gCntPipePerform, "performTransaction calls");
#endif
#ifdef NMX_XEGFX
// Every 5 s the counters go to XeGfx's NVRAM trace (xegfx-accel) when they changed: N-258 and N-260 froze with the
// unified log lost, so the last line in NVRAM dates the freeze against the frames WindowServer had sent
static struct thread_call *gXeTraceCall;
static IOService *gXeResident;
static volatile SInt32 gXeTraceStop = 0;
static volatile SInt32 gXeTraceInRun = 0;
static void nvXeTraceFire(void *, void *)
{
    if (__atomic_load_n(&gXeTraceStop, __ATOMIC_ACQUIRE)) return;
    __atomic_add_fetch(&gXeTraceInRun, 1, __ATOMIC_ACQ_REL);
    if (!__atomic_load_n(&gXeTraceStop, __ATOMIC_ACQUIRE)) {
        static char last[96];
        char b[96];
        snprintf(b, sizeof(b), "copies %lld pipe %lld/%lld/%lld/%lld iop4 %lld vm %lld", (long long)gCntScanoutCopies,
                 (long long)gCntPipeInit, (long long)gCntPipeValidate, (long long)gCntPipeComplete, (long long)gCntPipePerform,
                 (long long)gCntIopOkHead[4], (long long)gCntVmAlloc);
        if (strcmp(b, last) != 0) {
            if (!gXeResident)
                if (OSDictionary *m = IOService::serviceMatching("XeGfxResident")) {
                    gXeResident = IOService::copyMatchingService(m);
                    m->release();
                }
            if (gXeResident) {
                const OSSymbol *fn = OSSymbol::withCStringNoCopy("xgTrace");
                if (fn && gXeResident->callPlatformFunction(fn, false, b, nullptr, nullptr, nullptr) == kIOReturnSuccess)
                    strlcpy(last, b, sizeof(last));
                if (fn) fn->release();
            }
        }
        struct thread_call *call = __atomic_load_n(&gXeTraceCall, __ATOMIC_ACQUIRE);
        if (!__atomic_load_n(&gXeTraceStop, __ATOMIC_ACQUIRE) && call) {
            uint64_t dl;
            clock_interval_to_deadline(5, 1000000000u, &dl);
            thread_call_enter_delayed(call, dl);
        }
    }
    __atomic_sub_fetch(&gXeTraceInRun, 1, __ATOMIC_ACQ_REL);
}
static void nvXeTraceStart(void)
{
    if (gXeTraceCall) return;
    __atomic_store_n(&gXeTraceStop, 0, __ATOMIC_RELEASE);
    struct thread_call *call = thread_call_allocate(&nvXeTraceFire, nullptr);
    if (call) {
        __atomic_store_n(&gXeTraceCall, call, __ATOMIC_RELEASE);
        nvXeTraceFire(nullptr, nullptr);
    }
}
static void nvXeTraceStop(void)
{
    __atomic_store_n(&gXeTraceStop, 1, __ATOMIC_RELEASE);
    struct thread_call *call = __atomic_exchange_n(&gXeTraceCall, (struct thread_call *)nullptr, __ATOMIC_ACQ_REL);
    if (call) {
        thread_call_cancel(call);
        int spins = 0;
        while (__atomic_load_n(&gXeTraceInRun, __ATOMIC_ACQUIRE) != 0 && spins++ < 200) IOSleep(5);
        if (__atomic_load_n(&gXeTraceInRun, __ATOMIC_ACQUIRE) == 0) {
            int fspins = 0;
            while (!thread_call_free(call) && fspins++ < 200) {
                thread_call_cancel(call);
                IOSleep(5);
            }
        }
    }
    if (gXeResident) {
        gXeResident->release();
        gXeResident = nullptr;
    }
}
#endif

static bool nvAccelCopyToScanout(IOAccelResource2 *res)
{
#ifndef NMX_XEGFX
    if (nvScanoutCopies >= NVSCANOUT_COPY_MAX) return false;
#endif
    if (!res) return false;
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!a || !a->fFB) { NVFLIPWHY("copyToScanout: no accelerator/framebuffer"); return false; }
    if (gNvHeadsPiped & (gNvHeadsPiped - 1)) { NVFLIPWHY("copyToScanout: refused -- heads piped 0x%x, no way to tell whose frame this is", gNvHeadsPiped); return false; }
    NVVidMemory *vm = nvres_vidmem(res);
    if (!vm || !vm->fKva) { NVFLIPWHY("copyToScanout: source has no kva"); return false; }

    const unsigned char *rr = (const unsigned char *)res;
    const unsigned w     = *(const volatile unsigned short *)(rr + 0xb0);
    const unsigned h     = *(const volatile unsigned short *)(rr + 0xb2);
    const unsigned pitch = *(const volatile unsigned int   *)(rr + 0xb8);
    if (!w || !h || pitch < 4) { NVFLIPWHY("copyToScanout: source geometry %ux%u pitch %u", w, h, pitch); return false; }

    struct NVRMVramRequest q;
    for (unsigned i = 0; i < sizeof q; i++) ((volatile unsigned char *)&q)[i] = 0;
    q.version = NVRM_VRAM_ABI_VERSION;
    IOReturn ret = a->askFramebufferForScanout(&q);
    if (ret != kIOReturnSuccess || !q.kva || !q.pitch) {
        NVFLIPWHY("copyToScanout: framebuffer would not describe its scanout (0x%x kva %p pitch %u)",
                  (unsigned)ret, q.kva, q.pitch);
        return false;
    }

#ifdef NMX_XEGFX
    // a swap with an empty a2 names the scanout itself (a1): copying it onto itself reads 16 MB of write-combined
    // memory, ~0.8 s on ws_main_thread every other swap (N-255..N-280), and changes nothing on the panel
    if (vm->fScanout || (const void *)vm->fKva == (const void *)q.kva) {
        OSAddAtomic64(1, &gCntScanoutSelf);
        return true;
    }
    const uint64_t t0 = mach_absolute_time();
#endif
    const unsigned rows = (h < q.height) ? h : q.height;
    const unsigned rowb = ((pitch < q.pitch) ? pitch : q.pitch) & ~3u;
    const unsigned words = rowb / 4;
    const unsigned spr = pitch / 4, dpr = q.pitch / 4;
    const volatile unsigned int *s = (const volatile unsigned int *)vm->fKva;
    volatile unsigned int *d = (volatile unsigned int *)q.kva;
    for (unsigned y = 0; y < rows; y++) {
        const volatile unsigned int *sp = s + (unsigned long)y * spr;
        volatile unsigned int *dp = d + (unsigned long)y * dpr;
        for (unsigned x = 0; x < words; x++) dp[x] = sp[x];
    }
    nvScanoutCopies++;
#ifdef NMX_XEGFX
    uint64_t ns = 0;
    absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns);
    const SInt64 us = (SInt64)(ns / 1000);
    gScanoutLastUs = us;
    if (us > gScanoutMaxUs) gScanoutMaxUs = us;
    OSAddAtomic64(us, &gScanoutSumUs);
    OSAddAtomic64(1, &gCntScanoutCopies);
    if (nvScanoutCopies <= 3)
#else
    if (nvScanoutCopies <= 3 || nvScanoutCopies == NVSCANOUT_COPY_MAX)
#endif
        ALOG("*** COPIED THE COMPOSITED FRAME ONTO THE PANEL *** #%u: %ux%u, %u rows x %u bytes, "
             "src kva %p pitch %u -> scanout kva %p phys 0x%llx pitch %u%s",
             nvScanoutCopies, w, h, rows, rowb, vm->fKva, pitch, q.kva,
             (unsigned long long)q.phys, q.pitch,
             nvScanoutCopies == NVSCANOUT_COPY_MAX ? "  [CAP REACHED -- stopping, panel keeps this frame]" : "");
    return true;
}

static bool nvAccelFlipTo(IOAccelResource2 *res)
{
    if (!res) { NVFLIPWHY("nvAccelFlipTo: no resource"); return false; }
    NVAccelRef aRef;
    NVAccel *a = aRef.p;
    if (!a || !a->fFB) { NVFLIPWHY("nvAccelFlipTo: accel %p fFB %p", a, a ? a->fFB : nullptr); return false; }
    if (gNvHeadsPiped & (gNvHeadsPiped - 1)) { NVFLIPWHY("nvAccelFlipTo: refused -- heads piped 0x%x, no way to tell whose surface this is", gNvHeadsPiped); return false; }
    NVVidMemory *vm = nvres_vidmem(res);
    if (!vm || !vm->fRmHandle) {
        NVFLIPWHY("nvAccelFlipTo: vm %p fRmHandle %p -- the composited surface has no RM memory to flip to",
                  vm, vm ? vm->fRmHandle : nullptr);
        return false;
    }
    if (vm->fScanout) { NVFLIPWHY("nvAccelFlipTo: already the scanout"); return false; }

    const unsigned char *r = (const unsigned char *)res;
    const unsigned w     = *(const volatile unsigned short *)(r + 0xb0);
    const unsigned h     = *(const volatile unsigned short *)(r + 0xb2);
    const unsigned pitch = *(const volatile unsigned int   *)(r + 0xb8);
    if (!w || !h || !pitch) { NVFLIPWHY("nvAccelFlipTo: geometry %ux%u pitch %u", w, h, pitch); return false; }

    struct NVRMFlipRequest f;
    volatile unsigned char *z = (volatile unsigned char *)&f;
    for (unsigned i = 0; i < sizeof f; i++) z[i] = 0;
    f.version = NVRM_FLIP_ABI_VERSION;
    f.kapiMemory = vm->fRmHandle; f.allocationCookie = vm->fAllocationCookie;
    f.width = w; f.height = h; f.pitch = pitch;

    const OSSymbol *sym = OSSymbol::withCStringNoCopy(NVRM_FLIP_FN);
    if (!sym) { NVFLIPWHY("nvAccelFlipTo: OSSymbol allocation failed"); return false; }
    IOReturn rr = a->fFB->callPlatformFunction(sym, false, &f, nullptr, nullptr, nullptr);
    sym->release();
    if (rr != kIOReturnSuccess) {
        NVFLIPWHY("nvAccelFlipTo: framebuffer refused the flip (0x%x, flipResult %d) for %ux%u pitch %u kapiMemory %p",
                  (unsigned)rr, f.flipResult, w, h, pitch, vm->fRmHandle);
        return false;
    }
    NVFLIPWHY("nvAccelFlipTo: *** FLIPPED *** to %ux%u pitch %u kapiMemory %p (flipResult %d)",
              w, h, pitch, vm->fRmHandle, f.flipResult);
    nvAccelSampleFront(vm, w, h, pitch);
    return true;
}

IOReturn NVAccel::callPlatformFunction(const OSSymbol *fn, bool wait, void *p1, void *p2, void *p3, void *p4)
{
    if (fn && p1 && fn->isEqualTo(NVACCEL_SS_FN))
        return nvAccelSurfVram((struct NVRMSurfShareEsc *)p1, (task_t)p2, (unsigned)(uintptr_t)p3);
#ifdef NMX_XEGFX
    if (fn && fn->isEqualTo("nvXeDisplayPower")) {
        if (p1)
            nvXeAccelDidWake(this, "nvXeDisplayPower(on)", true, true);
        else
            nvXeAccelWillSleep(this, "nvXeDisplayPower(off)");
        return kIOReturnSuccess;
    }
#endif
    return IOService::callPlatformFunction(fn, wait, p1, p2, p3, p4);
}

NM_TAHOE_FWD_DEFS

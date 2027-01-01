/*
 * XeGfx kext entry. The module loads idle on IOResources and does nothing until a stage is asked for:
 *   sysctl debug.xegfx_stage=N runs every stage up to N that has not run yet (1 shim, 2 read-only GPU probe,
 *   3 bus and DMA, 4 drm/i915 SYSINITs and a GT health check, 5 one request on every engine,
 *   6 every engine writes a dword the CPU reads back, 7 set nmxgpu-claimed for the Metal accelerator). debug.xegfx_env sets tunables for the stages (overrides boot-args).
 * Nothing loads it at boot: its one personality waits for the XeGfxArm resource, which _start publishes after a
 * manual `kmutil load -b org.watchthelight.XeGfx`. There is no PCI personality: the shim finds the GPU in the registry. A stage that runs longer than
 * debug.xegfx_wdog seconds panics on purpose, so a stall becomes a panic report and an automatic reboot.
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <IOKit/IOLib.h>
#include <IOKit/IOService.h>
#include <IOKit/IONVRAM.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/RootDomain.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <architecture/i386/pio.h>
#include <kern/thread.h>
#include <kern/thread_call.h>
#include <kern/kern_types.h>
#include <libkern/c++/OSDictionary.h>
#include <libkern/c++/OSNumber.h>
#include <mach/kmod.h>
#include <pexpert/pexpert.h>
#include <sys/errno.h>
#include <sys/sysctl.h>
#include <string.h>
#include "xg_i915.h"
#include "xg_cpulat.h"
#include "xg_mei.h"
#include "xg_hdcp.h"
#include "xg_fd.h"
#include "xg_vmap.h"
#include "xg_vm_xnu.h"
#include "xg_fbreloc.h"
#include "xg_pm_policy.h"
#include "xg_wait.h"

/* the FreeBSD side cannot see XNU's headers, so the wait flags it uses are checked here */
static_assert(XG_THREAD_UNINT == THREAD_UNINT && XG_THREAD_ABORTSAFE == THREAD_ABORTSAFE, "XG_THREAD_* flags");
static_assert(XG_THREAD_AWAKENED == THREAD_AWAKENED && XG_THREAD_TIMED_OUT == THREAD_TIMED_OUT &&
    XG_THREAD_INTERRUPTED == THREAD_INTERRUPTED, "XG_THREAD_* results");

extern "C" {
void xg_td_user_enter(void);
void xg_td_user_leave(void);
void xg_start_stage(int stage);
int xg_drm_attached(void);
int xg_pci_xnu_start(void *iopcidevice);
void xg_newbus_dump(void);
void xg_unimpl(const char *name) __attribute__((__noreturn__));
extern long xg_vm_override_max_pages;
void xg_vm_get_stats(uint64_t *out_used_bytes, uint64_t *out_cap_bytes, uint64_t *out_mag_bytes);
void xg_vm_get_userptr_diag(unsigned long long *out_holds, unsigned long long *out_overlaps);
kern_return_t _start(kmod_info_t *ki, void *d);
kern_return_t _stop(kmod_info_t *ki, void *d);
KMOD_EXPLICIT_DECL(org.watchthelight.XeGfx, "0.0.76", _start, _stop)
char xg_env[512];
const char *xg_env_default = "";	/* what xg_env starts with */
int xg_progress;	/* last breadcrumb a running stage reached; the guard journals it */
#ifndef XG_SOURCES
#define XG_SOURCES "unknown sources"
#endif
extern const char xg_sources[] = XG_SOURCES;	/* xg_init.c prints it: a report has to say which trees the kext came from */
extern unsigned int xg_pci_irqs;
extern "C" unsigned int xg_pci_handled;
extern "C" {
struct xg_irqoff { volatile unsigned long long t0; volatile unsigned long pc; volatile int what; };
extern struct xg_irqoff xg_irqoff[64];
extern int xg_spin_panic;
}
static thread_call_t gIrqoffCall;
static IOLock *gIrqoffLock;
static volatile UInt32 gIrqoffArmed;
static volatile SInt32 gIrqoffRunning;
static volatile SInt32 gSystemSleeping;
static volatile SInt32 gHdcpInFlight;
static volatile SInt32 gResidentStopping;
static bool gMeiStarted;
static int gMeiInitError;
static volatile UInt32 gPmSuspended;
static constexpr UInt32 kPmDrainTimedOut = 2;
static volatile SInt32 gPmMinDropped;
static volatile SInt32 gWakeEpoch;
static volatile UInt32 gLastReloadMask;
static bool gIrqoffEnabled;
static bool gIrqoffStopping;
static vm_address_t gKextBase;

/*
 * N-287..N-289 died in XNU's rendezvous timeout: one CPU kept interrupts off for half a second and the report never
 * says which. This runs on a CPU that still answers, every 20 ms, and names the slot first (100 ms).
 * Paused across System Sleep (kIOMessageSystemWillSleep -> kIOMessageSystemHasPoweredOn) so S0ix/DeepIdle is never
 * disturbed, and cancelled+freed cleanly in _stop().
 */
static void
xg_irqoff_check(thread_call_param_t, thread_call_param_t)
{
	OSIncrementAtomic(&gIrqoffRunning);
	if (!__atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE) && !gIrqoffStopping) {
		uint64_t now = mach_absolute_time(), ns;

		for (int c = 0; c < 64; c++) {
			uint64_t t0 = xg_irqoff[c].t0;
			if (t0 == 0 || t0 > now)
				continue;
			absolutetime_to_nanoseconds(now - t0, &ns);
			if (ns > 100000000ull && xg_spin_panic)
				panic("xegfx: cpu %d has had interrupts off for %llu ms in %s, pc %#lx (XeGfx base %#lx, offset %#lx)",
				    c, ns / 1000000, xg_irqoff[c].what == 2 ? "the interrupt filter" : "a spin section",
				    xg_irqoff[c].pc, (unsigned long)gKextBase, xg_irqoff[c].pc - (unsigned long)gKextBase);
		}
	}
	if (gIrqoffLock) {
		IOLockLock(gIrqoffLock);
		if (gIrqoffCall && gIrqoffEnabled && !gIrqoffStopping &&
		    !__atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE)) {
			uint64_t dl;
			clock_interval_to_deadline(20, NSEC_PER_MSEC, &dl);
			thread_call_enter_delayed(gIrqoffCall, dl);
		}
		IOLockUnlock(gIrqoffLock);
	}
	OSDecrementAtomic(&gIrqoffRunning);
}
extern unsigned long long xg_spin_max_us;
extern unsigned int xg_spin_long;
extern unsigned int xg_spin_crit_over5ms;
extern char xg_spin_max_kind[32];
extern char xg_spin_max_name[48];
extern char xg_spin_max_file[32];
extern int xg_spin_max_line;
extern char xg_spin_crit_last_file[32];
extern int xg_spin_crit_last_line;
/* the firmware's console image, when pipe A scans it out at probe; i915's stolen allocator starts after it */
unsigned long long xg_boot_fb_phys, xg_boot_fb_size;
}

class XeGfxResident : public IOService {
	OSDeclareDefaultStructors(XeGfxResident)
	IONotifier *fSleepNotifier = nullptr;
public:
	bool start(IOService *provider) override;
	void stop(IOService *provider) override;
	using IOService::callPlatformFunction;
	IOReturn callPlatformFunction(const OSSymbol *name, bool wait, void *p1, void *p2, void *p3, void *p4) override;
};

static XeGfxResident *gResident;
static IOLock *gResidentLock;	/* gResident */
/*
 * _stop() has no teardown, so it refuses once a thread call was armed. One word, so that exactly one side of a race
 * between _stop() and a sysctl wins: 0 idle, 1 a call was armed (for good), 2 unloading.
 */
static volatile SInt32 gUnloadState;
static int gStage;	/* highest stage done */
static int gRunning;	/* stage in progress, 0 when idle */
static int gResult[8];	/* per stage: 0 not run, 1 pass, negative errno-style failure */
static int gWdog = 60;
static thread_call_t gWdogCall;
static thread_call_t gHoldCall;	/* armed around userspace checks: a GPU deadlock there panics too */
static int gHold;
/*
 * NVRAM trace (I-104: a stage 4 hang left no log at all): with xegfx.nvram_trace=1 in debug.xegfx_env, every 250 ms
 * while a stage runs, "xegfx-step" gets the stage, the breadcrumb and the newest console line, synced at once.
 */
static thread_call_t gTraceCall;
static bool gTraceOn;
static char gLast[600];	/* the newest console lines, oldest dropped first */
static unsigned gLastSeq, gTraceSeq;
static char gAccel[96];	/* XeGfxAccel's breadcrumb (xgTrace), NVRAM xegfx-accel */
static unsigned gAccelSeq, gAccelTraceSeq;
static int gTraceProgress;
static void xg_trace_write(void);

static bool
xg_env_has(const char *kv)
{
	size_t n = strlen(kv);

	for (const char *p = xg_env; *p; p++)
		if (strncmp(p, kv, n) == 0)
			return true;
	return false;
}
static IOLock *gStageLock;
static uint64_t gSurfPte;
static bool gPipeLit;	/* pipe A was scanning out at probe time (Hybrid); in Discrete mode the NVIDIA GPU has the panel */
static char gLog[256 * 1024];	/* last 256 KiB of the shim's console output, for sysctl debug.xegfx_log */
static size_t gLogLen;
static IOSimpleLock *gLogLock;
static IOLock *gSnapLock;	/* GGTT entry behind PLANE_SURF_1_A at probe time, 0 if unknown */

static IOPCIDevice *xg_find_igpu(void);
extern "C" long long xg_vm_x_userptr_pages(void);

/* before a sysctl arms a thread call; false: the kext is unloading, do not arm */
static bool
xg_call_arm_ok(void)
{
	SInt32 s = 0;

	return __atomic_compare_exchange_n(&gUnloadState, &s, 1, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE) || s == 1;
}

/*
 * XeGfxResident::stop() can run while another thread publishes a property, so hold a reference across setProperty().
 * Thread context only. Lock order: gStageLock -> gResidentLock; nothing is taken under gResidentLock.
 */
static XeGfxResident *
xg_resident_get(void)
{
	XeGfxResident *r;

	IOLockLock(gResidentLock);
	r = gResident;
	if (r)
		r->retain();
	IOLockUnlock(gResidentLock);
	return r;
}

static int gCpuLatN;
static bool gCpuLatUsed;	/* under gStageLock, includes a pending disable */

extern "C" void
xg_cpu_delay(uint32_t ns)
{
	XeGfxResident *r = xg_resident_get();

	if (r) {
		r->requireMaxInterruptDelay(ns);
		if (ns)
			__atomic_fetch_add(&gCpuLatN, 1, __ATOMIC_RELAXED);
		r->release();
	}
}

static void
xg_resident_set(const char *key, OSObject *val)
{
	XeGfxResident *r = xg_resident_get();

	if (r) {
		r->setProperty(key, val);
		r->release();
	}
}

static uint16_t
xg_pm_ensure_pci_awake(void)
{
	IOPCIDevice *gpu = xg_find_igpu();
	uint16_t cmd = 0xffffu;

	if (gpu) {
		cmd = gpu->configRead16(kIOPCIConfigCommand);
		uint16_t want = xg_pm_pci_cmd_restore_val(cmd,
		    (uint16_t)(kIOPCICommandMemorySpace | kIOPCICommandBusMaster));
		if (want != 0u) {
			gpu->configWrite16(kIOPCIConfigCommand, want);
			cmd = gpu->configRead16(kIOPCIConfigCommand);
		}
		gpu->release();
	}
	return cmd;
}

/* xg_i915_exec.c also supplies this hook in the current overlay. */
extern "C" __attribute__((weak)) int
xg_pxp_disabled(void)
{
	return PE_parse_boot_argn("-xegfxnopxp", nullptr, 0) ? 1 : 0;
}

static bool
xg_hdcp_enter(void)
{
	if (gStage < 4 || gRunning ||
	    __atomic_load_n(&gResidentStopping, __ATOMIC_ACQUIRE) ||
	    __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE) ||
	    __atomic_load_n(&gPmSuspended, __ATOMIC_ACQUIRE))
		return false;
	OSIncrementAtomic(&gHdcpInFlight);
	if (__atomic_load_n(&gResidentStopping, __ATOMIC_SEQ_CST) ||
	    __atomic_load_n(&gSystemSleeping, __ATOMIC_SEQ_CST) ||
	    __atomic_load_n(&gPmSuspended, __ATOMIC_SEQ_CST)) {
		OSDecrementAtomic(&gHdcpInFlight);
		return false;
	}
	return true;
}

static void
xg_pm_resume_once(const char *tag)
{
	if (!OSCompareAndSwap(1, 0, &gPmSuspended) &&
	    !OSCompareAndSwap(kPmDrainTimedOut, 0, &gPmSuspended))
		return;
	__atomic_store_n(&gPmMinDropped, 0, __ATOMIC_RELEASE);
	uint16_t pci_cmd = xg_pm_ensure_pci_awake();
	if (gMeiStarted)
		xg_mei_resume_early();
	struct xg_i915_pm_resume_info res;
	memset(&res, 0, sizeof(res));
	if (gStage >= 4 && !gRunning)
		(void)xg_i915_pm_resume(&res);
	__atomic_store_n(&gLastReloadMask, res.reloaded_mask, __ATOMIC_RELEASE);
	uint32_t epoch = (uint32_t)OSIncrementAtomic(&gWakeEpoch) + 1u;
	IOLog("XeGfx: %s: epoch=%u pci_cmd=0x%x gts=%d wedged=0x%x guc0=0x%x guc1=0x%x reload=0x%x\n",
	    tag, epoch, (unsigned)pci_cmd, res.gts, res.wedged_mask,
	    res.guc_status[0], res.guc_status[1], res.reloaded_mask);
	__atomic_store_n(&gSystemSleeping, 0, __ATOMIC_RELEASE);
	xg_kext_refresh_gsc_mei();
}

static IOReturn
xg_sleep_wake_handler(void *, void *, UInt32 messageType, IOService *, void *, vm_size_t)
{
	switch (messageType) {
	case kIOMessageCanSystemSleep:
		return kIOReturnSuccess;
	case kIOMessageSystemWillSleep:
		__atomic_store_n(&gSystemSleeping, 1, __ATOMIC_SEQ_CST);
		if (OSCompareAndSwap(0, 1, &gPmSuspended)) {
			for (int i = 0; i < 1500 && __atomic_load_n(&gHdcpInFlight, __ATOMIC_ACQUIRE); i++)
				IOSleep(1);
			if (__atomic_load_n(&gHdcpInFlight, __ATOMIC_ACQUIRE)) {
				__atomic_store_n(&gPmSuspended, kPmDrainTimedOut, __ATOMIC_RELEASE);
				IOLog("XeGfx: HDCP drain timed out after 1500ms, skipping i915/MEI suspend\n");
			} else {
				bool stage_ready = false;
				IOLockLock(gStageLock);
				stage_ready = (gStage >= 4 && !gRunning);
				IOLockUnlock(gStageLock);
				struct xg_i915_pm_suspend_info sus;
				memset(&sus, 0, sizeof(sus));
				if (stage_ready)
					(void)xg_i915_pm_suspend_prepare();
				if (gMeiStarted)
					xg_mei_prepare_sleep();
				if (stage_ready) {
					int serr = xg_i915_pm_suspend(&sus);
					__atomic_store_n(&gPmMinDropped, (serr == 0 && sus.min_err == 0) ? 1 : 0,
					    __ATOMIC_RELEASE);
				}
				if (gMeiStarted)
					(void)xg_mei_suspend();
				IOLog("XeGfx: WillSleep: gt_min %u->0 (err=%d) idle_err=%d shrunk=%lu userptr=%lld\n",
				    sus.prev_min_mhz, sus.min_err, sus.idle_err, sus.shrunk_pages,
				    xg_vm_x_userptr_pages());
			}
		}
		if (gIrqoffLock) {
			IOLockLock(gIrqoffLock);
			if (gIrqoffCall)
				thread_call_cancel(gIrqoffCall);
			IOLockUnlock(gIrqoffLock);
		}
		if (gTraceCall)
			thread_call_cancel(gTraceCall);
		for (int i = 0; i < 50 && __atomic_load_n(&gIrqoffRunning, __ATOMIC_ACQUIRE) > 0; i++)
			IOSleep(1);
		return kIOReturnSuccess;
	case kIOMessageSystemWillPowerOn:
		/*
		 * Runs after IOPCIFamily brings 00:02.0 back to D0 and BEFORE CoreDisplay /
		 * XeGfxIntelFB / XeGfxAccel resume frame submission. Clear gSystemSleeping here
		 * so GT/SLPC controls are immediately live for wake handoffs.
		 */
		xg_pm_resume_once("WillPowerOn");
		return kIOReturnSuccess;
	case kIOMessageSystemWillNotSleep:
	case kIOMessageSystemHasPoweredOn:
		xg_pm_resume_once(messageType == kIOMessageSystemWillNotSleep ? "WillNotSleep" : "HasPoweredOn");
		if (gIrqoffLock) {
			IOLockLock(gIrqoffLock);
			if (gIrqoffCall && gIrqoffEnabled && !gIrqoffStopping) {
				uint64_t dl;
				clock_interval_to_deadline(20, NSEC_PER_MSEC, &dl);
				thread_call_enter_delayed(gIrqoffCall, dl);
			}
			IOLockUnlock(gIrqoffLock);
		}
		if (gTraceOn && gTraceCall) {
			uint64_t dl;
			clock_interval_to_deadline(250, NSEC_PER_MSEC, &dl);
			thread_call_enter_delayed(gTraceCall, dl);
		}
		return kIOReturnSuccess;
	default:
		return kIOReturnSuccess;
	}
}

bool
XeGfxResident::start(IOService *provider)
{
	if (!IOService::start(provider))
		return false;
	__atomic_store_n(&gResidentStopping, 0, __ATOMIC_RELEASE);
	IOLockLock(gResidentLock);
	gResident = this;
	IOLockUnlock(gResidentLock);
	fSleepNotifier = registerSleepWakeInterest(xg_sleep_wake_handler, this, nullptr);
	registerService();
	return true;
}

void
XeGfxResident::stop(IOService *provider)
{
	__atomic_store_n(&gResidentStopping, 1, __ATOMIC_SEQ_CST);
	/* stop() runs with the gate held: do not wait for gStageLock without need */
	if (__atomic_load_n(&gCpuLatUsed, __ATOMIC_SEQ_CST)) {
		IOLockLock(gStageLock);
		xg_cpulat_stop();
		__atomic_store_n(&gCpuLatUsed, false, __ATOMIC_SEQ_CST);
		IOLockUnlock(gStageLock);
	}
	for (int i = 0; i < 1500 && __atomic_load_n(&gHdcpInFlight, __ATOMIC_ACQUIRE); i++)
		IOSleep(1);
	if (fSleepNotifier) {
		fSleepNotifier->remove();
		fSleepNotifier = nullptr;
	}
	IOLockLock(gResidentLock);
	if (gResident == this)
		gResident = nullptr;
	IOLockUnlock(gResidentLock);
	IOService::stop(provider);
}

/* "xgDrmIoctl" (minor, cmd, user arg, int *errno): DRM for WindowServer, through XeGfxAccel's user client */
/* the calls that sleep in the driver are guarded like those of the device file: a caller's thread shadow cannot be taken from it
 * meanwhile, and goes back when there are many */
IOReturn
XeGfxResident::callPlatformFunction(const OSSymbol *name, bool wait, void *p1, void *p2, void *p3, void *p4)
{
	if (name && name->isEqualTo(XG_HDCP_FN_GSC)) {
		auto *req = static_cast<struct xg_hdcp_gsc_req *>(p1);
		if (!req || req->abi_version != XG_HDCP_ABI_VERSION) {
			if (p2) *(int *)p2 = -EINVAL;
			return kIOReturnBadArgument;
		}
		if (__atomic_load_n(&gResidentStopping, __ATOMIC_ACQUIRE)) {
			req->fw_status = req->out_len = 0;
			req->status = -ENODEV;
			if (p2) *(int *)p2 = -ENODEV;
			return kIOReturnOffline;
		}
		int err = -EAGAIN;
		if (xg_hdcp_enter()) {
			xg_td_user_enter();
			err = xg_hdcp_gsc_cmd(req);
			xg_td_user_leave();
			OSDecrementAtomic(&gHdcpInFlight);
		} else {
			req->fw_status = req->out_len = 0;
			req->status = err;
		}
		if (p2) *(int *)p2 = err;
		return !err ? kIOReturnSuccess : err == -EAGAIN ? kIOReturnNotReady : kIOReturnError;
	}
	if (name && name->isEqualTo("xgDrmIoctl") && p4) {
		*(int *)p4 = xg_fd_remote_ioctl((int)(uintptr_t)p1, (unsigned long)p2, (unsigned long long)(uintptr_t)p3);
		return kIOReturnSuccess;
	}
	/* "xgDrmOpen" (which: 0=card0 / 128=renderD128, int *out_minor, int *out_err) for App Sandbox 'XGDR' clients */
	if (name && name->isEqualTo("xgDrmOpen") && p2 && p3) {
		*(int *)p3 = xg_fd_remote_open((int)(uintptr_t)p1, (int *)p2);
		return kIOReturnSuccess;
	}
	/* "xgDrmClose" (minor, force, int *out_err) */
	if (name && name->isEqualTo("xgDrmClose") && p3) {
		*(int *)p3 = xg_fd_remote_close((int)(uintptr_t)p1, (int)(uintptr_t)p2);
		return kIOReturnSuccess;
	}
	/* "xgTrace" (const char *line): XeGfxAccel's state, stored with the console trace (thread context only) */
	if (name && name->isEqualTo("xgTrace") && p1 && gLogLock) {
		IOInterruptState is = IOSimpleLockLockDisableInterrupt(gLogLock);
		strlcpy(gAccel, (const char *)p1, sizeof(gAccel));
		gAccelSeq++;
		IOSimpleLockUnlockEnableInterrupt(gLogLock, is);
		return kIOReturnSuccess;
	}
	/* "xgGtSetMin" (unsigned int mhz, int *errno_out): dynamic GT floor from XeGfxAccel / S0ixStandby */
	if (name && name->isEqualTo("xgGtSetMin")) {
		if (gStage < 4 || gRunning) return kIOReturnNotReady;
		unsigned int mhz = (unsigned int)(uintptr_t)p1;
		int act = xg_pm_gt_set_min_action(
		    __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE),
		    mhz,
		    __atomic_load_n(&gPmMinDropped, __ATOMIC_ACQUIRE));
		if (act == XG_GT_MIN_IDEMPOTENT_OK) {
			if (p2) *(int *)p2 = 0;
			return kIOReturnSuccess;
		}
		if (act == XG_GT_MIN_REJECT)
			return kIOReturnNotReady;
		xg_td_user_enter();
		int err = xg_i915_gt_set_min(mhz);
		xg_td_user_leave();
		if (p2) *(int *)p2 = err;
		return err == 0 ? kIOReturnSuccess : kIOReturnError;
	}
	/* "xgWakeEpoch" (uint32_t *epoch_out, uint32_t *reloaded_mask_out): wake boundary coordination */
	if (name && name->isEqualTo("xgWakeEpoch")) {
		if (p1) *(uint32_t *)p1 = (uint32_t)__atomic_load_n(&gWakeEpoch, __ATOMIC_ACQUIRE);
		if (p2) *(uint32_t *)p2 = (uint32_t)__atomic_load_n(&gLastReloadMask, __ATOMIC_ACQUIRE);
		return kIOReturnSuccess;
	}
	/* "xgGtSetBoost" (unsigned int mhz, int *errno_out): SLPC waitboost cap */
	if (name && name->isEqualTo("xgGtSetBoost")) {
		if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE)) return kIOReturnNotReady;
		xg_td_user_enter();
		int err = xg_i915_gt_set_boost((unsigned int)(uintptr_t)p1);
		xg_td_user_leave();
		if (p2) *(int *)p2 = err;
		return err == 0 ? kIOReturnSuccess : kIOReturnError;
	}
	/* "xgGtSetMax" (unsigned int mhz, int *errno_out): SLPC/RPS max frequency cap */
	if (name && name->isEqualTo("xgGtSetMax")) {
		if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE)) return kIOReturnNotReady;
		xg_td_user_enter();
		int err = xg_i915_gt_set_max((unsigned int)(uintptr_t)p1);
		xg_td_user_leave();
		if (p2) *(int *)p2 = err;
		return err == 0 ? kIOReturnSuccess : kIOReturnError;
	}
	/* "xgVmStats" (uint64_t *used_bytes, uint64_t *cap_bytes, uint64_t *mag_bytes): live wired GEM accounting */
	if (name && name->isEqualTo("xgVmStats")) {
		xg_vm_get_stats((uint64_t *)p1, (uint64_t *)p2, (uint64_t *)p3);
		return kIOReturnSuccess;
	}
	return IOService::callPlatformFunction(name, wait, p1, p2, p3, p4);
}
OSDefineMetaClassAndStructors(XeGfxResident, IOService)

static void
xg_wdog_fire(thread_call_param_t, thread_call_param_t)
{
	/* the panic report is the only record a stall leaves, so it carries the end of the driver's log (N-224) */
	static char tail[3072];
	size_t n = MIN(gLogLen, sizeof(tail) - 1);

	if (!gRunning)
		return;
	memcpy(tail, gLog + gLogLen - n, n);	/* no lock: the stalled thread may hold it; a torn line is fine here */
	tail[n] = 0;
	panic("XeGfx: stage %d stalled for %d s at progress %d\n--- last driver log ---\n%s", gRunning, gWdog,
	    xg_progress, tail);
}

/* ---- stage 2: read-only look at the iGPU and the PCH watchdog, published as XeGfxProbe ---- */

static void
xg_put(OSDictionary *d, const char *k, uint64_t v, int bits = 32)
{
	OSNumber *n = OSNumber::withNumber(v, bits);

	if (n) {
		d->setObject(k, n);
		n->release();
	}
}

static IOPCIDevice *
xg_find_pci(uint16_t vendor, uint8_t cls, uint8_t sub)
{
	IOPCIDevice *found = nullptr;
	OSDictionary *m = IOService::serviceMatching("IOPCIDevice");
	OSIterator *it = m ? IOService::getMatchingServices(m) : nullptr;

	OSSafeReleaseNULL(m);
	if (!it)
		return nullptr;
	while (OSObject *o = it->getNextObject()) {
		IOPCIDevice *p = OSDynamicCast(IOPCIDevice, o);
		if (p && p->configRead16(kIOPCIConfigVendorID) == vendor &&
		    p->configRead8(kIOPCIConfigClassCode + 2) == cls && p->configRead8(kIOPCIConfigClassCode + 1) == sub) {
			found = p;
			found->retain();
			break;
		}
	}
	it->release();
	return found;
}

/* a MUX in discrete mode leaves the iGPU as display-other (0x0380) instead of VGA (0x0300) */
static IOPCIDevice *
xg_find_igpu(void)
{
	IOPCIDevice *gpu = xg_find_pci(0x8086, 0x03, 0x00);

	return gpu ? gpu : xg_find_pci(0x8086, 0x03, 0x80);
}

static bool gGpuRangesAdded;

static void
xg_kext_add_gpu_ranges(void)
{
	if (gGpuRangesAdded)
		return;
	IOPCIDevice *gpu = xg_find_igpu();
	if (!gpu)
		return;
	for (int i = 0; i < 6; i++) {
		UInt8 reg = (UInt8)(kIOPCIConfigBaseAddress0 + i * 4);
		uint32_t bar = gpu->configRead32(reg);

		if (bar & 1)
			continue;
		IODeviceMemory *m = gpu->getDeviceMemoryWithRegister(reg);
		if (m && m->getLength() != 0)
			xg_vm_add_dev_range(m->getPhysicalAddress(), m->getLength());
		if (((bar >> 1) & 3) == 2)
			i++;
	}
	uint32_t asls = gpu->configRead32(0xfc);
	if (asls != 0 && asls != ~0u)
		xg_vm_add_opregion(asls);
	IOMemoryMap *mmio = gpu->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0);
	if (mmio && mmio->getLength() >= 0x108108) {
		volatile uint32_t *r = (volatile uint32_t *)mmio->getVirtualAddress();
		/* i915: GEN6_DSMBASE, GEN6_GSMBASE, GGC */
		uint64_t dsm = r[0x1080c0 / 4] | (uint64_t)r[0x1080c4 / 4] << 32;
		uint64_t gsm = r[0x108100 / 4] | (uint64_t)r[0x108104 / 4] << 32;
		gGpuRangesAdded = xg_vm_add_stolen(dsm, gsm, r[0x108040 / 4]);
	}
	if (!gGpuRangesAdded)	/* the start of the service tries again */
		IOLog("xegfx: the GPU does not say where its own memory is\n");
	OSSafeReleaseNULL(mmio);
	OSSafeReleaseNULL(gpu);
}

static int
xg_probe(void)
{
	OSDictionary *d = OSDictionary::withCapacity(32);
	IOPCIDevice *gpu = xg_find_igpu(), *smb = xg_find_pci(0x8086, 0x0c, 0x05);
	int rc = 1;

	if (!d)
		return -12;
	if (!gpu) {
		rc = -19;
		goto out;
	}
	xg_progress = 21;
	xg_put(d, "device-id", gpu->configRead16(kIOPCIConfigDeviceID), 16);
	xg_put(d, "revision", gpu->configRead8(kIOPCIConfigRevisionID), 8);
	xg_put(d, "subsystem", gpu->configRead32(kIOPCIConfigSubSystemVendorID));
	xg_put(d, "command", gpu->configRead16(kIOPCIConfigCommand), 16);
	xg_put(d, "ggc", gpu->configRead16(0x50), 16);
	for (int bar = 0; bar < 2; bar++) {
		IODeviceMemory *m = gpu->getDeviceMemoryWithRegister((UInt8)(kIOPCIConfigBaseAddress0 + bar * 8));
		char k[16];
		snprintf(k, sizeof(k), "bar%d-base", bar * 2);
		xg_put(d, k, m ? m->getPhysicalAddress() : 0, 64);
		snprintf(k, sizeof(k), "bar%d-size", bar * 2);
		xg_put(d, k, m ? m->getLength() : 0, 64);
	}
	/* register reads only, uncached BAR0 map; never BAR2 or stolen memory (Wa_22018444074) */
	if (gpu->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) {
		IOMemoryMap *mm = gpu->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache);
		if (mm) {
			volatile uint32_t *r = (volatile uint32_t *)mm->getVirtualAddress();
			static const struct { const char *k; uint32_t off; } regs[] = {
				{ "gmd-id-graphics", 0xd8c }, { "gmd-id-display", 0x510a0 },
				{ "dsm-base-lo", 0x1080c0 }, { "dsm-base-hi", 0x1080c4 },
				{ "pcode-stolen-access", 0x138914 },
				{ "transconf-a", 0x70008 }, { "pipe-frmcount-a", 0x70040 },
				{ "plane-ctl-1-a", 0x70180 }, { "plane-stride-1-a", 0x70188 }, { "plane-size-1-a", 0x70190 },
				{ "plane-surf-1-a", 0x7019c },
			};
			xg_progress = 22;
			for (auto &e : regs)
				xg_put(d, e.k, r[e.off / 4]);
			gPipeLit = (r[0x70008 / 4] & 0x80000000u) != 0;
			xg_put(d, "pipe-a-lit", gPipeLit, 8);
			if (mm->getLength() >= 16ull << 20) {
				uint32_t surf = r[0x7019c / 4] & ~0xfffu;
				volatile uint64_t *gtt = (volatile uint64_t *)(mm->getVirtualAddress() + (8ull << 20));
				gSurfPte = gtt[surf >> 12];
				xg_put(d, "ggtt-pte-surf", gSurfPte, 64);
				if (gPipeLit && (gSurfPte & 1)) {
					/* linear stride is in 64-byte units; PLANE_SIZE holds height - 1 in bits 31:16 */
					xg_boot_fb_phys = gSurfPte & 0x3ffffffff000ull;	/* GEN12_GGTT_PTE_ADDR_MASK */
					xg_boot_fb_size = (uint64_t)(r[0x70188 / 4] & 0x7ff) * 64 * ((r[0x70190 / 4] >> 16) + 1);
					xg_put(d, "boot-fb-size", xg_boot_fb_size, 64);
				}
			}
			mm->release();
		} else {
			rc = -5;
		}
	}
	xg_progress = 23;
	/* PCH TCO watchdog (SMBus function, TCOBASE at config 0x50, TCOCTL 0x54), I/O port reads only */
	if (smb) {
		uint16_t tcobase = smb->configRead16(0x50) & 0xffe0;
		uint32_t tcoctl = smb->configRead32(0x54);
		xg_put(d, "tco-base", tcobase, 16);
		xg_put(d, "tco-ctl", tcoctl);
		if (tcobase && (tcoctl & (1 << 8))) {
			xg_put(d, "tco-rld", inw(tcobase + 0x0), 16);
			xg_put(d, "tco1-sts", inw(tcobase + 0x4), 16);
			xg_put(d, "tco2-sts", inw(tcobase + 0x6), 16);
			xg_put(d, "tco1-cnt", inw(tcobase + 0x8), 16);
			xg_put(d, "tco2-cnt", inw(tcobase + 0xa), 16);
			xg_put(d, "tco-tmr", inw(tcobase + 0x12), 16);
		}
	}
out:
	xg_put(d, "result", (uint32_t)rc);
	xg_resident_set("XeGfxProbe", d);
	d->release();
	OSSafeReleaseNULL(gpu);
	OSSafeReleaseNULL(smb);
	return rc;
}

static uint32_t gBootSurf;	/* PLANE_SURF_1_A after i915 ran: the boot surface's GGTT offset */

/* after i915 has run: the panel must still scan out the boot surface through the same GGTT entry, and pipe A must
 * still count frames; otherwise the desktop is black even though WindowServer looks fine */
static int
xg_display_check(void)
{
	OSDictionary *d = OSDictionary::withCapacity(8);
	IOPCIDevice *gpu = xg_find_igpu();
	IOMemoryMap *mm = gpu ? gpu->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache) : nullptr;
	int rc = -6;

	if (!gPipeLit && d) {
		/* nothing of ours on the panel to lose; say so instead of failing on a stopped frame counter */
		xg_put(d, "skipped-pipe-a-off", 1, 8);
		xg_put(d, "result", 1);
		xg_resident_set("XeGfxPost", d);
		rc = 1;
	} else if (mm && d && mm->getLength() >= 16ull << 20) {
		volatile uint32_t *r = (volatile uint32_t *)mm->getVirtualAddress();
		uint32_t surf = r[0x7019c / 4] & ~0xfffu, f0 = r[0x70040 / 4];
		gBootSurf = surf;
		uint64_t pte = ((volatile uint64_t *)(mm->getVirtualAddress() + (8ull << 20)))[surf >> 12];
		IOSleep(100);
		uint32_t f1 = r[0x70040 / 4];
		xg_put(d, "plane-surf-1-a", surf);
		xg_put(d, "ggtt-pte-surf", pte, 64);
		xg_put(d, "frmcount-delta", f1 - f0);
		rc = (gSurfPte && pte != gSurfPte) ? -71 : (f1 == f0 ? -70 : 1);
		xg_put(d, "result", (uint32_t)rc);
		xg_resident_set("XeGfxPost", d);
	}
	OSSafeReleaseNULL(d);
	OSSafeReleaseNULL(mm);
	OSSafeReleaseNULL(gpu);
	return rc;
}

/* i915 probe succeeds even when GuC loading failed and the GT was wedged; fail stage 4 on that instead */
static int
xg_gt_check(bool probe)
{
	static int awake;
	struct xg_i915_state st;
	OSDictionary *d = OSDictionary::withCapacity(12);
	int rc = xg_i915_state(&st) == 0 ? 1 : -19;

	if (rc == 1 && st.wedged)
		rc = -5;
	else if (rc == 1 && (st.guc_status != 10 || !st.guc_submission))
		rc = -62;	/* 10 is INTEL_UC_FIRMWARE_RUNNING */
	/* xegfx.gtawake=1|2: zep245's whole-Mac freezes stopped only with forcewake held on all domains (I-116) */
	if (probe)
		awake = rc != 1 ? 0 : xg_i915_gtawake(xg_env_has("xegfx.gtawake=2") ? 2 : xg_env_has("xegfx.gtawake=1") ? 1 : 0);
	if (d) {
		xg_put(d, "gts", st.gts, 8);
		xg_put(d, "media-off", st.media_off, 8);
		xg_put(d, "wedged", st.wedged, 8);
		xg_put(d, "guc-fw-status", (uint32_t)st.guc_status);
		xg_put(d, "guc-version", st.guc_ver);
		xg_put(d, "guc-submission", st.guc_submission, 8);
		xg_put(d, "huc-fw-status", (uint32_t)st.huc_status);
		xg_put(d, "gsc-fw-status", (uint32_t)st.gsc_status);
		xg_put(d, "engines", st.engines, 8);
		xg_put(d, "render-minor", (uint32_t)st.render_minor);
		xg_put(d, "gtawake-gts", (uint32_t)awake);
		xg_put(d, "result", (uint32_t)rc);
		xg_resident_set("XeGfxGt", d);
		d->release();
	}
	return rc;
}

/* Thread context only. Only an explicit diagnostic read should wake the GT. */
static int
xg_refresh_gsc_mei(char *line, size_t len)
{
	if (__atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE) ||
	    __atomic_load_n(&gPmSuspended, __ATOMIC_ACQUIRE) ||
	    __atomic_load_n(&gResidentStopping, __ATOMIC_ACQUIRE))
		return EBUSY;

	struct xg_mei_stats m = {};
	struct xg_i915_gsc_state gs = {};
	bool ready = gStage >= 4 && !gRunning;
	bool hdcp_ready = false;
	if (xg_hdcp_enter()) {
		hdcp_ready = (line != nullptr ? xg_hdcp_gsc_is_ready() : xg_hdcp_gsc_is_ready_if_awake()) != 0;
		OSDecrementAtomic(&gHdcpInFlight);
	}
	if (gMeiStarted)
		xg_mei_get_stats(&m);
	else if (gMeiInitError) {
		m.state = XG_MEI_STATE_ERROR;
		m.last_err = gMeiInitError;
	}
	gs.huc_auth_status = gs.pxp_status = -ENODEV;
	if (ready) {
		(void)xg_i915_gsc_state(&gs, line != nullptr);
		(void)xg_gt_check(false);
	}

	OSDictionary *d = OSDictionary::withCapacity(40);
	if (d) {
		xg_put(d, "mei-device-id", m.pci_device, 16);
		xg_put(d, "mei-revision", m.pci_rev, 8);
		xg_put(d, "mei-state", (uint32_t)m.state);
		xg_put(d, "mei-irq-mode", m.irq_mode, 8);
		xg_put(d, "hbm-version", (uint32_t)m.hbm_major << 8 | m.hbm_minor, 16);
		xg_put(d, "me-client-id", m.me_client_id, 8);
		xg_put(d, "max-msg-len", m.max_msg_len);
		xg_put(d, "h-csr", m.h_csr);
		xg_put(d, "me-csr", m.me_csr_ha);
		for (unsigned i = 0; i < 6; i++) {
			char key[] = "hfs1";
			key[3] += i;
			xg_put(d, key, m.hfs[i]);
		}
		xg_put(d, "tx-msgs", m.tx_msgs, 64);
		xg_put(d, "rx-msgs", m.rx_msgs, 64);
		xg_put(d, "tx-bytes", m.tx_bytes, 64);
		xg_put(d, "rx-bytes", m.rx_bytes, 64);
		xg_put(d, "proxy-rounds", m.proxy_rounds, 64);
		xg_put(d, "mei-irqs", m.irqs, 64);
		xg_put(d, "resets", m.resets, 64);
		xg_put(d, "timeouts", m.timeouts, 64);
		xg_put(d, "wake-reconnects", m.wake_reconnects, 64);
		xg_put(d, "last-err", (uint32_t)m.last_err);
		xg_put(d, "gsc-fw-status", (uint32_t)gs.gsc_fw_status);
		xg_put(d, "gsc-version", gs.gsc_release[0] << 16 | gs.gsc_release[1] << 8 | gs.gsc_release[2]);
		xg_put(d, "gsc-build", gs.gsc_release[3]);
		xg_put(d, "gsc-compat", gs.gsc_compat_major << 16 | gs.gsc_compat_minor);
		xg_put(d, "gsc-svn", gs.gsc_svn);
		xg_put(d, "gsc-proxy-bound", (uint32_t)gs.proxy_bound, 8);
		xg_put(d, "gsc-proxy-ready", (uint32_t)gs.proxy_ready, 8);
		xg_put(d, "heci1-fwsts1", gs.heci1_fwsts1);
		xg_put(d, "heci1-fwsts5", gs.heci1_fwsts5);
		xg_put(d, "heci2-h-csr", gs.heci2_h_csr);
		xg_put(d, "huc-fw-status", (uint32_t)gs.huc_fw_status);
		xg_put(d, "huc-auth-status", (uint32_t)gs.huc_auth_status);
		xg_put(d, "hdcp-gsc-ready", hdcp_ready);
		xg_put(d, "pxp-status", (uint32_t)gs.pxp_status);
		xg_resident_set("XeGfxMei", d);
		d->release();
	}
	if (line)
		snprintf(line, len, "mei=%04x state=%d err=%d irq=%u hbm=%u.%u client=%u max=%u "
		    "csr=%08x/%08x tx=%llu rx=%llu rounds=%llu irqs=%llu resets=%llu timeouts=%llu reconnects=%llu "
		    "gsc=%d version=%u.%u.%u.%u compat=%u.%u svn=%u bound=%d ready=%d "
		    "fwsts1=%08x fwsts5=%08x heci2=%08x huc=%d auth=%d pxp=%d hdcp_gsc=%d",
		    m.pci_device, m.state, m.last_err, m.irq_mode, m.hbm_major, m.hbm_minor, m.me_client_id,
		    m.max_msg_len, m.h_csr, m.me_csr_ha, (uint64_t)m.tx_msgs, (uint64_t)m.rx_msgs,
		    (uint64_t)m.proxy_rounds, (uint64_t)m.irqs, (uint64_t)m.resets, (uint64_t)m.timeouts,
		    (uint64_t)m.wake_reconnects, gs.gsc_fw_status, gs.gsc_release[0], gs.gsc_release[1],
		    gs.gsc_release[2], gs.gsc_release[3], gs.gsc_compat_major, gs.gsc_compat_minor, gs.gsc_svn,
		    gs.proxy_bound, gs.proxy_ready, gs.heci1_fwsts1, gs.heci1_fwsts5, gs.heci2_h_csr,
		    gs.huc_fw_status, gs.huc_auth_status, gs.pxp_status, hdcp_ready);
	return 0;
}

extern "C" int
xg_kext_pm_is_suspended(void)
{
	return __atomic_load_n(&gPmSuspended, __ATOMIC_ACQUIRE) != 0u ? 1 : 0;
}

extern "C" void
xg_kext_refresh_gsc_mei(void)
{
	(void)xg_refresh_gsc_mei(nullptr, 0);
}

static int
xegfx_mei_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	char line[768];
	int err = xg_refresh_gsc_mei(line, sizeof(line));
	return err ? err : SYSCTL_OUT(req, line, strlen(line) + 1);
}

/*
 * stage 7: hand the GPU to the Metal accelerator (XeGfxAccel, NMXAccel built over XeGfx). Its personality matches
 * only an IOPCIDevice with nmxgpu-claimed, so nothing matched the live iGPU at boot; registerService re-runs matching
 * on the nub, which adds the accelerator in its own match category and leaves every existing client alone.
 */
static int
xg_accel_claim(void)
{
	IOPCIDevice *gpu = xg_find_igpu();

	if (gpu == nullptr)
		return -19;
	if (gpu->configRead32(0) == 0x7d558086) {
		OSIterator *it = gpu->getChildIterator(gIOServicePlane);
		if (it) {
			while (OSObject *obj = it->getNextObject()) {
				IOService *fb = OSDynamicCast(IOService, obj);
				if (!fb || !fb->metaCast("XeGfxIntelFramebuffer") ||
				    fb->getProperty("XIFBHDMIRequested") != kOSBooleanTrue)
					continue;
				/* Keep the 64 MiB GGTT range available for hotplug even when booted unplugged. */
				int err = xg_i915_reserve_hdmi();
				gpu->setProperty("XIFBHDMIGGTTSize", err == 0 ? 0x04000000ULL : 0ULL, 64);
				if (!err) {
					IOReturn r = fb->callPlatformFunction("XIFBHDMIInit", false,
					                                      gpu, nullptr, nullptr, nullptr);
					if (r == kIOReturnUnsupported) {
						r = fb->callPlatformFunction("XIFBTestReserved1080", false,
						                             gpu, nullptr, nullptr, nullptr);
					}
					err = (int)r;
				}
				gpu->setProperty("XIFBPlaneResult", (unsigned long long)(unsigned)err, 32);
				break;
			}
			it->release();
		}
	}
	gpu->setProperty("nmxgpu-claimed", kOSBooleanTrue);
	gpu->registerService();
	gpu->release();
	return 1;
}

/* stage 5: a kernel request per engine proves GuC submission, the MSI path and the breadcrumb wake together */
static int
xg_exec_check(void)
{
	static struct xg_i915_exec ex;
	unsigned int irq0 = xg_pci_irqs;
	OSDictionary *d = OSDictionary::withCapacity(XG_I915_MAX_ENGINES + 4);
	int rc = xg_i915_exec(&ex, 2000) == 0 ? 1 : -19;

	if (rc == 1 && (ex.engines == 0 || ex.done != ex.engines))
		rc = -62;
	if (d) {
		for (int i = 0; i < ex.engines; i++) {
			char k[24];
			snprintf(k, sizeof(k), "%s-ns", ex.name[i]);
			xg_put(d, k, (uint64_t)ex.ns[i], 64);
			snprintf(k, sizeof(k), "%s-err", ex.name[i]);
			xg_put(d, k, (uint32_t)ex.err[i]);
		}
		xg_put(d, "engines", ex.engines, 8);
		xg_put(d, "done", ex.done, 8);
		xg_put(d, "irqs", xg_pci_irqs - irq0);
		xg_put(d, "result", (uint32_t)rc);
		xg_resident_set("XeGfxExec", d);
		d->release();
	}
	return rc;
}

/* stage 6: the GPU writes memory the CPU then reads, through the GGTT, on every engine that can */
static int
xg_store_check(void)
{
	static struct xg_i915_store sd;
	OSDictionary *d = OSDictionary::withCapacity(2 * XG_I915_MAX_ENGINES + 3);
	int rc = xg_i915_store(&sd, 2000) == 0 ? 1 : -19;

	if (rc == 1 && (sd.engines == 0 || sd.ok != sd.engines))
		rc = -5;
	if (d) {
		for (int i = 0; i < sd.engines; i++) {
			char k[24];
			snprintf(k, sizeof(k), "%s-got", sd.name[i]);
			xg_put(d, k, sd.got[i]);
			snprintf(k, sizeof(k), "%s-err", sd.name[i]);
			xg_put(d, k, (uint32_t)sd.err[i]);
		}
		xg_put(d, "engines", (uint32_t)sd.engines, 8);
		xg_put(d, "ok", (uint32_t)sd.ok, 8);
		xg_put(d, "result", (uint32_t)rc);
		xg_resident_set("XeGfxStore", d);
		d->release();
	}
	return rc;
}

/* stage 4's framebuffer move: statuses of its own, clear of fbr_run's -1..-6 so debug.xegfx_results can tell them apart */
#define XG_FBMOVE_MEM_OFF	(-80)	/* the iGPU's memory decoding is off */
#define XG_FBMOVE_NO_BAR0	(-81)	/* BAR0 (registers and GGTT) did not map, or is shorter than 16 MiB */

/*
 * Stage 4, before i915 starts (WTLIntelGfx issue #13): the firmware's boot framebuffer must not cross GUC_GGTT_TOP,
 * because i915 maps the GuC image at that top and pins rings just below it. Its GGTT entries are copied to a free
 * range below it and PLANE_SURF follows at vblank (xg_fbreloc.h). No GPU driver has used the GGTT in this boot yet,
 * so a target that holds an earlier boot's entries may be taken (FBR_RECLAIM).
 * Returns 1 when nothing needed doing or the move worked, a negative errno-style value when the framebuffer is in the
 * GuC area and could not be moved; stage 4 then stops before i915 starts.
 */
static int
xg_fbmove_stage4(void)
{
	IOPCIDevice *gpu = xg_find_igpu();
	IOMemoryMap *mm = nullptr;
	struct fbr_result r;
	char buf[320];
	int rc = 1;

	if (!gpu)
		return -ENODEV;
	if (!(gpu->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace)) {
		IOLog("XeGfx: stage 4 boot framebuffer move: PCI memory decoding off, i915 not started\n");
		gpu->release();	/* no "xegfx-fbmove": XeGfxIntelFB reads the property as "the framebuffer moved" */
		return XG_FBMOVE_MEM_OFF;
	}
	mm = gpu->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache);
	if (!mm || mm->getLength() < (16ull << 20)) {
		OSSafeReleaseNULL(mm);
		gpu->release();
		return XG_FBMOVE_NO_BAR0;
	}
	fbr_run((volatile u8 *)mm->getVirtualAddress(), FBR_APPLY | FBR_RECLAIM, &r);
	switch (r.status) {
	case FBR_MOVED:
	case FBR_NOT_NEEDED:
		break;
	case FBR_PIPE_OFF:
	case FBR_PLANE_OFF:
	case FBR_PTE_INVALID:
	case FBR_BAD_SIZE:
		/* no framebuffer to move: stage 4 goes on as before, its reserve step is skipped as before */
		break;
	default:
		rc = r.status;	/* NO_TARGET, NO_LATCH: the framebuffer stays in the GuC area, so i915 must not start */
		break;
	}
	snprintf(buf, sizeof(buf), "stage 4 boot framebuffer move: status %d, surf 0x%x -> 0x%x, size 0x%llx, pages %u%s",
	         r.status, r.old_surf, r.new_surf, r.size, r.pages, r.reclaimed ? " (reclaimed)" : "");
	IOLog("XeGfx: %s\n", buf);
	gpu->setProperty("xegfx-fbmove", buf);
	mm->release();
	gpu->release();
	return rc;
}

static int
xg_run_stage(int s)
{
	int rc = 1;

	if (!gGpuRangesAdded)
		xg_kext_add_gpu_ranges();
	gRunning = s;
	xg_progress = s * 10;
	gTraceOn = xg_env_has("xegfx.nvram_trace=1");
	xg_spin_panic = !xg_env_has("xegfx.spin_panic=0");
	if (gTraceOn) {
		xg_trace_write();
		thread_call_enter(gTraceCall);
	}
	/* xegfx.irqoff_check=0 turns the checker off: N-290 passed with it, is its 20 ms wakeup the fix? */
	if (gIrqoffCall && gIrqoffLock && !xg_env_has("xegfx.irqoff_check=0") && OSCompareAndSwap(0, 1, &gIrqoffArmed)) {
		IOLockLock(gIrqoffLock);
		gIrqoffEnabled = true;
		if (!gIrqoffStopping && !__atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE)) {
			uint64_t dl;
			clock_interval_to_deadline(20, NSEC_PER_MSEC, &dl);
			thread_call_enter_delayed(gIrqoffCall, dl);
		}
		IOLockUnlock(gIrqoffLock);
	}
	if (gWdogCall && gWdog > 0) {
		uint64_t dl;
		clock_interval_to_deadline(gWdog, NSEC_PER_SEC, &dl);
		thread_call_enter_delayed(gWdogCall, dl);
	}
	if (s == 2) {
		rc = xg_probe();
	} else if (s == 4 && (rc = xg_fbmove_stage4()) < 0) {
		/* the framebuffer is in the GuC area and was not moved: i915 does not start (see xg_fbmove_stage4) */
	} else {
		if (s == 4) {
			if (!gMeiStarted && !PE_parse_boot_argn("-xegfxnomei", nullptr, 0)) {
				gMeiInitError = xg_mei_init();
				gMeiStarted = gMeiInitError == 0;
				if (gMeiInitError)
					IOLog("XeGfx: MEI init failed (%d), continuing i915 probe\n", gMeiInitError);
			}
			xg_kext_refresh_gsc_mei();
		}
		xg_start_stage(s);
		if (s == 1 && xg_vm_vmap_selftest() != 0)
			rc = -12;	/* the vmap path i915 needs from its first GGTT setup on (N-221) */
		if (s == 3) {
			/* every IOPCIDevice into newbus (config reads only), then vgapci on the Intel display function so
			 * stage 4's drm drivers have a device to probe; the old PCI personality used to trigger this */
			IOPCIDevice *gpu = xg_find_igpu();
			int err = gpu ? xg_pci_xnu_start(gpu) : ENODEV;
			OSSafeReleaseNULL(gpu);
			rc = err ? -err : 1;
			xg_newbus_dump();
		}
		if (s == 4) {
			rc = xg_display_check();
			if (rc == 1 && !xg_drm_attached())
				rc = -19;	/* the init routines ran but no drm driver bound the GPU */
			if (rc == 1) {
				xg_i915_map_init();
				rc = xg_gt_check(true);
			}
			if (rc == 1 && gPipeLit && gBootSurf && xg_boot_fb_size) {
				int err = xg_i915_reserve_bootfb(gBootSurf, xg_boot_fb_size);

				IOLog("XeGfx: boot surface GGTT 0x%x + %llu reserved: %d%s\n", gBootSurf, xg_boot_fb_size, err,
				    (err == -28 && gBootSurf >= 0xfee00000u) ? " (expected: i915 keeps the range above the GuC top)" : "");
				/* -ENOSPC at or above GUC_GGTT_TOP is i915's own GuC-top reservation, which keeps it free (N-256) */
				if (err == -28 && gBootSurf < 0xfee00000u)
					rc = -28;	/* something else sits there: compositing into it would overwrite it */
			}
		}
	}
	if (s == 5)
		rc = xg_exec_check();
	if (s == 6)
		rc = xg_store_check();
	if (s == 7)
		rc = xg_accel_claim();
	if (gWdogCall)
		thread_call_cancel(gWdogCall);
	if (gTraceOn) {
		gTraceOn = false;
		thread_call_cancel(gTraceCall);
		xg_trace_write();	/* the stage's end state, s0 */
	}
	gRunning = 0;
	return rc;
}

static int
xegfx_stage_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	int v = gStage, err = sysctl_handle_int(nullptr, &v, 0, req);

	if (err || !req->newptr)
		return err;
	if (v < 0 || v > 7)
		return EINVAL;
	IOLockLock(gStageLock);
	/* unloading; or a failed stage 1 left its threads running: a second run would start another set */
	if (__atomic_load_n(&gUnloadState, __ATOMIC_ACQUIRE) == 2 || gResult[1] < 0) {
		IOLockUnlock(gStageLock);
		return ENXIO;
	}
	while (gStage < v) {
		int s = gStage + 1, rc = xg_run_stage(s);
		gResult[s] = rc;
		if (OSNumber *n = OSNumber::withNumber((unsigned long long)s, 32)) {
			xg_resident_set("XeGfxStage", n);
			n->release();
		}
		if (rc < 0)
			break;
		gStage = s;
		if (s == 4)
			xg_kext_refresh_gsc_mei();
	}
	IOLockUnlock(gStageLock);
	return 0;
}

static int
xegfx_results_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	return SYSCTL_OUT(req, gResult, sizeof(gResult));
}

static void
xg_trace_write(void)
{
	static bool kept;
	char b[sizeof(gLast) + 40], line[sizeof(gLast)], accel[sizeof(gAccel)];
	IORegistryEntry *o;
	IOInterruptState is;
	bool accelNew;

	is = IOSimpleLockLockDisableInterrupt(gLogLock);
	memcpy(line, gLast, sizeof(line));
	memcpy(accel, gAccel, sizeof(accel));
	accelNew = gAccelSeq != gAccelTraceSeq;
	gAccelTraceSeq = gAccelSeq;
	gTraceSeq = gLastSeq;
	gTraceProgress = xg_progress;
	IOSimpleLockUnlockEnableInterrupt(gLogLock, is);
	for (char *p = line; *p; p++)
		if (*p == '\n' || *p == '\r')
			*p = '|';
	snprintf(b, sizeof(b), "s%d p%d %s", gRunning, xg_progress, line);
	if ((o = IORegistryEntry::fromPath("/options", gIODTPlane)) == nullptr)
		return;
	if (!kept) {
		/* the last boot's trace survives one more boot, for whoever reads it after a recovery */
		kept = true;
		if (OSObject *old = o->copyProperty("xegfx-step")) {
			o->setProperty("xegfx-step-prev", old);
			old->release();
		}
	}
	if (OSData *d = OSData::withBytes(b, (unsigned)strlen(b))) {
		o->setProperty("xegfx-step", d);
		d->release();
	}
	if (accelNew && accel[0]) {
		snprintf(b, sizeof(b), "spin %llu us/%u %s", xg_spin_max_us, xg_spin_long, accel);
		if (OSData *d = OSData::withBytes(b, (unsigned)strlen(b))) {
			o->setProperty("xegfx-accel", d);
			d->release();
		}
	}
	if (IODTNVRAM *nv = OSDynamicCast(IODTNVRAM, o))
		nv->sync();
	o->release();
}

static void
xg_trace_fire(thread_call_param_t, thread_call_param_t)
{
	uint64_t dl;

	if (!gTraceOn || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE))
		return;
	if (gLastSeq != gTraceSeq || xg_progress != gTraceProgress || gAccelSeq != gAccelTraceSeq)
		xg_trace_write();
	clock_interval_to_deadline(250, NSEC_PER_MSEC, &dl);
	thread_call_enter_delayed(gTraceCall, dl);
}

static void
xg_hold_fire(thread_call_param_t, thread_call_param_t)
{
	panic("XeGfx: a userspace check did not finish in %d s", gHold);
}

/* write N > 0 to panic unless 0 is written within N seconds; the guard brackets its post command with it */
static int
xegfx_hold_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	int v = gHold, err = sysctl_handle_int(nullptr, &v, 0, req);

	if (err || !req->newptr)
		return err;
	if (v < 0)
		return EINVAL;
	if (v > 0 && !xg_call_arm_ok())
		return ENXIO;
	thread_call_cancel(gHoldCall);
	gHold = v;
	if (v > 0) {
		uint64_t dl;
		clock_interval_to_deadline((uint32_t)v, NSEC_PER_SEC, &dl);
		thread_call_enter_delayed(gHoldCall, dl);
	}
	return 0;
}

/* 1 = keep the NVRAM trace running outside the stages too (the guard's WindowServer step: N-251/N-255 froze there) */
static int
xegfx_trace_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	int v = gTraceOn ? 1 : 0, err = sysctl_handle_int(nullptr, &v, 0, req);

	if (err || !req->newptr)
		return err;
	if (v && !gTraceOn && gTraceCall) {
		if (!xg_call_arm_ok())
			return ENXIO;
		gTraceOn = true;
		xg_trace_write();
		thread_call_enter(gTraceCall);
	} else if (!v && gTraceOn) {
		gTraceOn = false;
		thread_call_cancel(gTraceCall);
	}
	return 0;
}
static int
xegfx_spin_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	char b[256];

	if (xg_spin_max_kind[0] != '\0') {
		if (xg_spin_max_file[0] != '\0')
			snprintf(b, sizeof(b), "max_us %llu (%s %s @ %s:%d) long %u crit5ms %u panic %d irqs %u handled %u",
			    xg_spin_max_us, xg_spin_max_kind, xg_spin_max_name, xg_spin_max_file, xg_spin_max_line,
			    xg_spin_long, xg_spin_crit_over5ms, xg_spin_panic, xg_pci_irqs, xg_pci_handled);
		else
			snprintf(b, sizeof(b), "max_us %llu (%s %s) long %u crit5ms %u panic %d irqs %u handled %u", xg_spin_max_us,
			    xg_spin_max_kind, xg_spin_max_name, xg_spin_long, xg_spin_crit_over5ms, xg_spin_panic, xg_pci_irqs, xg_pci_handled);
	} else
		snprintf(b, sizeof(b), "max_us %llu long %u crit5ms %u panic %d irqs %u handled %u", xg_spin_max_us, xg_spin_long,
		    xg_spin_crit_over5ms, xg_spin_panic, xg_pci_irqs, xg_pci_handled);
	return SYSCTL_OUT(req, b, strlen(b) + 1);
}
SYSCTL_PROC(_debug, OID_AUTO, xegfx_mei, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_mei_sysctl, "A", "MEI, GSC proxy and HuC status");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_spin, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_spin_sysctl, "A",
    "the longest lock spin seen, spins over 10 ms, whether a spin past its limit panics");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_trace, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, xegfx_trace_sysctl,
    "I", "1 = write the newest console line to NVRAM xegfx-step whenever it changes, outside the stages too");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_stage, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, xegfx_stage_sysctl,
    "I", "highest XeGfx stage done; write N to run stages up to N (1 shim, 2 probe, 3 bus, 4 drm/i915, 5 exec, 6 store, 7 Metal accelerator)");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_results, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_results_sysctl, "S", "per-stage result: 0 not run, 1 pass, negative failure");
static int
xegfx_fd_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	char b[192];

	xg_fd_diag(b, sizeof(b));
	return SYSCTL_OUT(req, b, strlen(b) + 1);
}
extern "C" void xg_mem_diag(char *buf, unsigned long len);
static int
xegfx_mem_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	char b[256];

	xg_mem_diag(b, sizeof(b));
	return SYSCTL_OUT(req, b, strlen(b) + 1);
}
extern "C" void xg_vm_diag(char *buf, unsigned long len);
static int
xegfx_vm_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	char b[640];

	xg_vm_diag(b, 256);
	xg_i915_tlb_diag(b + strlen(b), 256);
	xg_i915_userptr_diag(b + strlen(b), 128);
	return SYSCTL_OUT(req, b, strlen(b) + 1);
}
extern "C" void xg_td_diag(char *buf, unsigned long len);
static int
xegfx_td_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	char b[128];

	xg_td_diag(b, sizeof(b));
	return SYSCTL_OUT(req, b, strlen(b) + 1);
}
SYSCTL_PROC(_debug, OID_AUTO, xegfx_mem, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_mem_sysctl, "A",
    "XeGfx M_NOWAIT reserve per size class and its misses");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_vm, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_vm_sysctl, "A",
    "XeGfx single mappings, mappings without owner, lost owner and refused mappings; pages that wait for the TLBs");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_td, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_td_sysctl, "A",
    "XeGfx thread shadows: live, allocated, reclaimed and max slots");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_fd, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_fd_sysctl, "A",
    "XeGfx node instances by state and the fd lock holder");
/* GT clock floor A/B: write MHz (0 = driver default), read the floor. ENXIO until stage 4 has attached i915 */
static int
xegfx_gt_min_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	unsigned int mn = 0;
	int v, err;

	if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE))
		return ENXIO;
	if (xg_i915_gt_freq(&mn, nullptr))
		return ENXIO;
	v = (int)mn;
	err = sysctl_handle_int(nullptr, &v, 0, req);
	if (err || !req->newptr)
		return err;
	if (v < 0)
		return EINVAL;
	err = xg_i915_gt_set_min((unsigned)v);
	return err < 0 ? -err : err;
}

static int
xegfx_gt_act_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	unsigned int act = 0;
	int v;

	if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE) || xg_i915_gt_freq(nullptr, &act))
		return ENXIO;
	v = (int)act;
	return sysctl_handle_int(nullptr, &v, 0, req);
}
static int
xegfx_gt_boost_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	unsigned int boost = 0;
	int v, err;

	if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE))
		return ENXIO;
	if (xg_i915_gt_get_boost(&boost))
		return ENXIO;
	v = (int)boost;
	err = sysctl_handle_int(nullptr, &v, 0, req);
	if (err || !req->newptr)
		return err;
	if (v < 0)
		return EINVAL;
	err = xg_i915_gt_set_boost((unsigned)v);
	return err < 0 ? -err : err;
}

static int
xegfx_gt_max_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	unsigned int mx = 0;
	int v, err;

	if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE))
		return ENXIO;
	if (xg_i915_gt_get_max(&mx))
		return ENXIO;
	v = (int)mx;
	err = sysctl_handle_int(nullptr, &v, 0, req);
	if (err || !req->newptr)
		return err;
	if (v < 0)
		return EINVAL;
	err = xg_i915_gt_set_max((unsigned)v);
	return err < 0 ? -err : err;
}

SYSCTL_PROC(_debug, OID_AUTO, xegfx_gt_min, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, xegfx_gt_min_sysctl, "I",
    "GT clock floor in MHz (0 = driver default), clamped to the RP limits; ENXIO before stage 4");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_gt_act, CTLTYPE_INT | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_gt_act_sysctl, "I",
    "actual GT clock in MHz; ENXIO before stage 4");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_gt_boost, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, xegfx_gt_boost_sysctl, "I",
    "GuC SLPC waitboost clock in MHz (0 = driver default RP0), clamped to RPn..RP0; ENXIO before stage 4");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_gt_max, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, xegfx_gt_max_sysctl, "I",
    "GT max clock ceiling in MHz (0 = driver default RP0), clamped to min..RP0; ENXIO before stage 4");
SYSCTL_INT(_debug, OID_AUTO, xegfx_running, CTLFLAG_RD | CTLFLAG_LOCKED, &gRunning, 0, "stage in progress");
SYSCTL_INT(_debug, OID_AUTO, xegfx_progress, CTLFLAG_RD | CTLFLAG_LOCKED, &xg_progress, 0, "last breadcrumb");
SYSCTL_INT(_debug, OID_AUTO, xegfx_wdog, CTLFLAG_RW | CTLFLAG_LOCKED, &gWdog, 0, "stage stall panic, seconds");
SYSCTL_INT(_debug, OID_AUTO, xegfx_vm_strict, CTLFLAG_RW | CTLFLAG_LOCKED, &xg_vm_strict, 0,
    "1 = refuse mappings of pages without an owner, 0 = map, count and log");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_hold, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0, xegfx_hold_sysctl,
    "I", "panic unless reset to 0 within this many seconds (0 disarms)");
static int xegfx_log_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *);
SYSCTL_PROC(_debug, OID_AUTO, xegfx_log, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xegfx_log_sysctl,
    "S", "the shim's console output (last 256 KiB)");
SYSCTL_STRING(_debug, OID_AUTO, xegfx_env, CTLFLAG_RW | CTLFLAG_LOCKED, xg_env, sizeof(xg_env),
    "tunables for the stages, name=value pairs");
extern "C" long long xg_vm_x_userptr_pages(void);
extern "C" long long xg_vm_x_userptr_refused(void);
static int
xegfx_userptr_pages_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	int64_t v = (int64_t)xg_vm_x_userptr_pages();
	return SYSCTL_OUT(req, &v, sizeof(v));
}
static int
xegfx_userptr_refused_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	int64_t v = (int64_t)xg_vm_x_userptr_refused();
	return SYSCTL_OUT(req, &v, sizeof(v));
}
static int
xegfx_userptr_holds_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	unsigned long long holds = 0, overlaps = 0;
	char b[160];

	xg_vm_get_userptr_diag(&holds, &overlaps);
	snprintf(b, sizeof(b), "holds %llu pages %lld overlaps %llu reclaimed %llu chunk %u",
	    holds, xg_vm_x_userptr_pages(), overlaps, xg_i915_userptr_reclaimed_pages(),
	    (unsigned)XG_VM_HOLD_CHUNK_PAGES);
	return SYSCTL_OUT(req, b, strlen(b) + 1);
}
static int
xegfx_wake_epoch_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	uint32_t v = (uint32_t)__atomic_load_n(&gWakeEpoch, __ATOMIC_ACQUIRE);
	return SYSCTL_OUT(req, &v, sizeof(v));
}
SYSCTL_PROC(_debug, OID_AUTO, xegfx_userptr_pages, CTLTYPE_QUAD | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_userptr_pages_sysctl, "Q", "wired userptr pages currently held by XeGfx");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_userptr_refused, CTLTYPE_QUAD | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_userptr_refused_sysctl, "Q", "userptr holds refused by the unprivileged 3/4 RAM hard ceiling");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_userptr_holds, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_userptr_holds_sysctl, "A", "live userptr hold chunks, wired pages, overlap hits, and auto-reclaimed pages");
SYSCTL_INT(_debug, OID_AUTO, xegfx_reclaim, CTLFLAG_RW | CTLFLAG_LOCKED, &xg_i915_reclaim, 0,
    "surfaces that the GPU does not use are no longer kept wired: 0 never, 1 when macOS is short of memory, 2 or 4 as if it were (test)");
SYSCTL_INT(_debug, OID_AUTO, xegfx_reset_wa, CTLFLAG_RW | CTLFLAG_LOCKED, &xg_i915_reset_wa, 0,
    "workaround registers after a reset by the GuC: 0 not looked at, 1 lost ones go to the log, 2 they are also written back");
static int
xegfx_cpu_lat_sysctl(struct sysctl_oid *, void *, int hold, struct sysctl_req *req)
{
	int *setting = hold ? &xg_cpulat_hold_ms : &xg_cpulat_us;
	int v = __atomic_load_n(setting, __ATOMIC_SEQ_CST);
	int err = sysctl_handle_int(nullptr, &v, 0, req);

	if (err || !req->newptr)
		return err;
	if (hold) {
		if (v < 0 || v > 100)
			return EINVAL;
		__atomic_store_n(setting, v, __ATOMIC_RELAXED);
		return 0;
	}
	if (v && (v < 10 || v > 2000))
		return EINVAL;
	IOLockLock(gStageLock);
	/* stage 4 sets up the work queue, the mutex and the delayed work that the switch uses */
	if (gStage < 4 || __atomic_load_n(&gResidentStopping, __ATOMIC_ACQUIRE))
		err = ENXIO;
	else if (v || gCpuLatUsed) {
		__atomic_store_n(&gCpuLatUsed, true, __ATOMIC_SEQ_CST);
		/* again after the store: stop() sets this flag, then reads gCpuLatUsed */
		if (__atomic_load_n(&gResidentStopping, __ATOMIC_SEQ_CST))
			err = ENXIO;
		else
			xg_cpulat_set(v);
	}
	IOLockUnlock(gStageLock);
	return err;
}
SYSCTL_PROC(_debug, OID_AUTO, xegfx_cpu_lat_us, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_cpu_lat_sysctl, "I", "maximum interrupt delay during GPU work in us (0 off, 10..2000)");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_cpu_lat_hold_ms, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 1,
    xegfx_cpu_lat_sysctl, "I", "hold after last engine parks in ms (0..100)");
SYSCTL_INT(_debug, OID_AUTO, xegfx_cpu_lat_n, CTLFLAG_RD | CTLFLAG_LOCKED, &gCpuLatN, 0,
    "nonzero interrupt delay requests");

static char gWaReport[2048];
/* a write of any text (root only) compares now and writes no register; a read gives the last report */
static int
xegfx_wa_check_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	if (req->newptr) {
		if (gStage < 4 || gRunning || __atomic_load_n(&gSystemSleeping, __ATOMIC_ACQUIRE))
			return ENXIO;
		const int err = xg_i915_wa_check(gWaReport, sizeof(gWaReport));
		if (err)
			return err < 0 ? -err : err;
	}
	return SYSCTL_OUT(req, gWaReport, strnlen(gWaReport, sizeof(gWaReport) - 1) + 1);
}
SYSCTL_PROC(_debug, OID_AUTO, xegfx_wa_check, CTLTYPE_STRING | CTLFLAG_RW | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_wa_check_sysctl, "A", "write 1: compare the workaround registers with the lists, read only; read: the last report");
SYSCTL_PROC(_debug, OID_AUTO, xegfx_wake_epoch, CTLTYPE_INT | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0,
    xegfx_wake_epoch_sysctl, "IU", "XeGfx sleep/wake resume epoch counter");

static struct sysctl_oid *const gOids[] = {
	&sysctl__debug_xegfx_stage, &sysctl__debug_xegfx_results, &sysctl__debug_xegfx_fd, &sysctl__debug_xegfx_mem,
	&sysctl__debug_xegfx_vm, &sysctl__debug_xegfx_td, &sysctl__debug_xegfx_running,
	&sysctl__debug_xegfx_progress, &sysctl__debug_xegfx_wdog, &sysctl__debug_xegfx_vm_strict,
	&sysctl__debug_xegfx_env, &sysctl__debug_xegfx_log,
	&sysctl__debug_xegfx_hold,
	&sysctl__debug_xegfx_trace,
	&sysctl__debug_xegfx_spin, &sysctl__debug_xegfx_mei,
	&sysctl__debug_xegfx_gt_min,
	&sysctl__debug_xegfx_gt_act,
	&sysctl__debug_xegfx_gt_boost,
	&sysctl__debug_xegfx_gt_max,
	&sysctl__debug_xegfx_userptr_pages,
	&sysctl__debug_xegfx_userptr_refused,
	&sysctl__debug_xegfx_userptr_holds,
	&sysctl__debug_xegfx_reclaim,
	&sysctl__debug_xegfx_reset_wa,
	&sysctl__debug_xegfx_cpu_lat_us, &sysctl__debug_xegfx_cpu_lat_hold_ms, &sysctl__debug_xegfx_cpu_lat_n,
	&sysctl__debug_xegfx_wa_check,
	&sysctl__debug_xegfx_wake_epoch,
};

/* Linux's struct va_format, the argument of "%pV" */
struct xg_va_format {
	const char	*fmt;
	va_list		*va;
};

/*
 * vsnprintf that also expands Linux's "%pV" (a nested format and its va_list), which neither XNU's nor FreeBSD's
 * printf knows; drm prints most of its messages through it (N-225 logged "MCR Steering: 0x...V"). Every other
 * conversion goes to vsnprintf one at a time with its argument taken at the right width.
 */
/* a Linux pointer extension: %[flags][width/precision]p followed by a letter */
static bool
xg_has_pext(const char *f)
{
	for (; *f; f++) {
		if (*f != '%')
			continue;
		if (f[1] == '%') {
			f++;
			continue;
		}
		const char *q = f + 1;
		while (*q && strchr("-+ #0", *q))
			q++;
		while (*q == '*' || (*q >= '0' && *q <= '9') || *q == '.')
			q++;
		if (q[0] == 'p' && ((q[1] >= 'A' && q[1] <= 'Z') || (q[1] >= 'a' && q[1] <= 'z')))
			return true;
	}
	return false;
}

static int
xg_fmt(char *out, size_t len, const char *fmt, va_list *ap)
{
	size_t o = 0;

	if (!xg_has_pext(fmt))
		return vsnprintf(out, len, fmt, *ap);
	for (const char *p = fmt; *p && o + 1 < len; ) {
		if (*p != '%') {
			out[o++] = *p++;
			continue;
		}
		const char *q = p + 1;
		char spec[32];
		int lng = 0, n = 0, width = -1;
		bool star = false;

		while (*q && strchr("-+ #0", *q))
			q++;
		if (*q == '*') {
			star = true;
			q++;
		} else if (*q >= '0' && *q <= '9') {
			width = 0;
			while (*q >= '0' && *q <= '9') {
				if (width < 65)
					width = width * 10 + (*q - '0');
				q++;
			}
		}
		if (*q == '.') {
			q++;
			while (*q == '*' || (*q >= '0' && *q <= '9'))
				q++;
		}
		while (*q && strchr("hlqjzt", *q)) {
			if (*q == 'l' || *q == 'q' || *q == 'j' || *q == 'z' || *q == 't')
				lng++;
			q++;
		}
		if (!*q)
			break;
		if (q[0] == 'p' && q[1] == 'e') {	/* an ERR_PTR, printed as its errno */
			n = snprintf(out + o, len - o, "%ld", (long)(intptr_t)va_arg(*ap, void *));
			p = q + 2;
		} else if (q[0] == 'p' && q[1] == 'h') {
			static const char hex[] = "0123456789abcdef";
			int hlen = star ? va_arg(*ap, int) : (width >= 0 ? width : 1);
			const uint8_t *hb = (const uint8_t *)va_arg(*ap, const void *);
			char sep = ' ';

			if (q[2] == 'C') {
				sep = ':';
				p = q + 3;
			} else if (q[2] == 'D') {
				sep = '-';
				p = q + 3;
			} else if (q[2] == 'N') {
				sep = 0;
				p = q + 3;
			} else {
				p = q + 2;
			}
			if (hlen > 64)
				hlen = 64;
			if (hlen > 0) {
				if (hb == nullptr) {
					n = snprintf(out + o, len - o, "(null)");
				} else {
					for (int i = 0; i < hlen && o + 1 < len; i++) {
						if (i > 0 && sep)
							out[o++] = sep;
						if (o + 1 < len)
							out[o++] = hex[hb[i] >> 4];
						if (o + 1 < len)
							out[o++] = hex[hb[i] & 0xf];
					}
				}
			}
		} else if (q[0] == 'p' && q[1] == 'b' && star) {
			/* "%*pb": a bitmap of that many bits, 32 to a group, the highest first */
			int bits = va_arg(*ap, int);
			const uint32_t *map = va_arg(*ap, const uint32_t *);	/* little endian: unsigned long = two groups */

			p = q + 2;
			for (int g = bits > 0 ? (bits - 1) / 32 : -1; g >= 0 && map && o + 1 < len; g--) {
				uint32_t v = map[g];

				if (bits % 32 && g == (bits - 1) / 32)
					v &= (1u << bits % 32) - 1;
				n = snprintf(out + o, len - o, "%08x%s", v, g ? "," : "");
				o += n > 0 ? MIN((size_t)n, len - o - 1) : 0;
			}
			n = 0;
		} else if (q[0] == 'p' && ((q[1] >= 'A' && q[1] <= 'Z') || (q[1] >= 'a' && q[1] <= 'z')) && q[1] != 'V') {
			/* other Linux pointer extensions (%ps, %pI4...): the pointer, and skip the letters */
			if (star)	/* consume the width, or every later argument is off by one */
				(void)va_arg(*ap, int);
			n = snprintf(out + o, len - o, "%p", va_arg(*ap, void *));
			p = q + 1;
			while ((*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z') || (*p >= '0' && *p <= '9'))
				p++;
		} else if (q[0] == 'p' && q[1] == 'V') {
			struct xg_va_format *vf = va_arg(*ap, struct xg_va_format *);
			va_list inner;
			va_copy(inner, *vf->va);
			n = xg_fmt(out + o, len - o, vf->fmt, &inner);
			va_end(inner);
			p = q + 2;
		} else {
			size_t sl = MIN((size_t)(q - p + 1), sizeof(spec) - 1);
			memcpy(spec, p, sl);
			spec[sl] = 0;
			if (strchr(spec, '*'))	/* width or precision from the arguments: rare in drm, print it plainly */
				n = snprintf(out + o, len - o, "%s", spec);
			else if (*q == '%')
				n = snprintf(out + o, len - o, "%%");
			else if (*q == 's')
				n = snprintf(out + o, len - o, spec, va_arg(*ap, const char *));
			else if (*q == 'p')
				n = snprintf(out + o, len - o, spec, va_arg(*ap, void *));
			else if (*q == 'c')
				n = snprintf(out + o, len - o, spec, va_arg(*ap, int));
			else if (lng)
				n = snprintf(out + o, len - o, spec, va_arg(*ap, long long));
			else
				n = snprintf(out + o, len - o, spec, va_arg(*ap, int));
			p = q + 1;
		}
		if (n > 0)
			o = MIN(o + (size_t)n, len - 1);
	}
	out[o] = 0;
	return (int)o;
}

/* vsnprintf for the FreeBSD and Linux code (xg_bsdnames.h). Like vsnprintf it returns the full length even when
 * out is NULL or short, since drm sizes buffers with snprintf(NULL, 0, ...) */
extern "C" int
xg_vsnprintf(char *out, size_t len, const char *fmt, va_list ap)
{
	static char scratch[2048];
	va_list aq;
	int n;

	/* as FreeBSD's kvprintf: lkpi_pci_get_class names a kobject after a driverless device, whose nameunit is NULL */
	if (fmt == nullptr)
		fmt = "(fmt null)";
	va_copy(aq, ap);
	if (!xg_has_pext(fmt)) {
		n = vsnprintf(out, len, fmt, aq);
	} else if (out == nullptr || len == 0) {
		n = xg_fmt(scratch, sizeof(scratch), fmt, &aq);	/* length only; racy scratch is fine for a count */
	} else {
		n = xg_fmt(out, len, fmt, &aq);
	}
	va_end(aq);
	return n;
}

extern "C" int
xg_snprintf(char *out, size_t len, const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = xg_vsnprintf(out, len, fmt, ap);
	va_end(ap);
	return n;
}

extern "C" int
xg_vprintf(const char *fmt, va_list ap)
{
	char buf[512];
	va_list aq;
	int n;

	va_copy(aq, ap);
	n = xg_fmt(buf, sizeof(buf), fmt, &aq);
	va_end(aq);
	if (gLogLock && n > 0) {
		size_t l = MIN((size_t)n, sizeof(buf) - 1);
		IOInterruptState is = IOSimpleLockLockDisableInterrupt(gLogLock);
		if (gLogLen + l > sizeof(gLog)) {
			size_t drop = gLogLen + l - sizeof(gLog) + sizeof(gLog) / 4;
			memmove(gLog, gLog + drop, gLogLen - drop);
			gLogLen -= drop;
		}
		memcpy(gLog + gLogLen, buf, l);
		gLogLen += l;
		if (l > 1) {
			size_t have = strlen(gLast), c = MIN(l, sizeof(gLast) - 1);
			if (have + c >= sizeof(gLast)) {
				size_t drop = have + c - (sizeof(gLast) - 1);
				memmove(gLast, gLast + drop, have - drop + 1);
				have -= drop;
			}
			memcpy(gLast + have, buf, c);
			gLast[have + c] = 0;
			gLastSeq++;
		}
		IOSimpleLockUnlockEnableInterrupt(gLogLock, is);
	}
	return printf("%s", buf);
}

extern "C" int
xg_printf(const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = xg_vprintf(fmt, ap);
	va_end(ap);
	return n;
}

static int
xegfx_log_sysctl(struct sysctl_oid *, void *, int, struct sysctl_req *req)
{
	static char snap[sizeof(gLog)];
	size_t n;

	IOLockLock(gSnapLock);	/* one reader at a time owns the snapshot; not the stage lock, a stage holds that */
	IOInterruptState is = IOSimpleLockLockDisableInterrupt(gLogLock);
	n = gLogLen;
	memcpy(snap, gLog, n);
	IOSimpleLockUnlockEnableInterrupt(gLogLock, is);
	int err = SYSCTL_OUT(req, snap, n);
	IOLockUnlock(gSnapLock);
	return err;
}

extern "C" unsigned long long
xg_xnu_thread_tid(void *th)
{
	return (unsigned long long)thread_tid((thread_t)th);
}

extern "C" void
xg_unimpl(const char *name)
{
	panic("XeGfx: %s is not implemented yet", name);
}

extern "C" kern_return_t
_start(kmod_info_t *ki, void *)
{
	gKextBase = ki ? ki->address : 0;
	gIrqoffCall = thread_call_allocate(xg_irqoff_check, nullptr);
	gIrqoffLock = IOLockAlloc();
	gStageLock = IOLockAlloc();
	gLogLock = IOSimpleLockAlloc();
	gSnapLock = IOLockAlloc();
	gResidentLock = IOLockAlloc();
	gWdogCall = thread_call_allocate(xg_wdog_fire, nullptr);
	gHoldCall = thread_call_allocate(xg_hold_fire, nullptr);
	gTraceCall = thread_call_allocate(xg_trace_fire, nullptr);
	if (!gIrqoffCall || !gIrqoffLock || !gStageLock || !gWdogCall || !gHoldCall || !gTraceCall || !gLogLock || !gSnapLock ||
	    !gResidentLock) {
		if (gIrqoffCall) { thread_call_free(gIrqoffCall); gIrqoffCall = nullptr; }
		if (gIrqoffLock) { IOLockFree(gIrqoffLock); gIrqoffLock = nullptr; }
		if (gStageLock)  { IOLockFree(gStageLock); gStageLock = nullptr; }
		if (gLogLock)    { IOSimpleLockFree(gLogLock); gLogLock = nullptr; }
		if (gSnapLock)   { IOLockFree(gSnapLock); gSnapLock = nullptr; }
		if (gResidentLock) { IOLockFree(gResidentLock); gResidentLock = nullptr; }
		if (gWdogCall)   { thread_call_free(gWdogCall); gWdogCall = nullptr; }
		if (gHoldCall)   { thread_call_free(gHoldCall); gHoldCall = nullptr; }
		if (gTraceCall)  { thread_call_free(gTraceCall); gTraceCall = nullptr; }
		return KERN_FAILURE;
	}
	/*
	 * i915 stays off the display until XeGfx owns it, and gets the GuC explicitly: drm-kmod leaves enable_guc at -1 on
	 * FreeBSD ("GuC is known to be broken"), which on Meteor/Arrow Lake means no submission at all and a wedged GT
	 * (Legion N-225 to N-227). The guard can override both per experiment.
	 */
	xg_env_default = PE_parse_boot_argn("-xegfxnohuc", nullptr, 0)
	    ? "compat.linuxkpi.i915_disable_display=1 compat.linuxkpi.i915_enable_guc=1"
	    : "compat.linuxkpi.i915_disable_display=1 compat.linuxkpi.i915_enable_guc=3";
	strlcpy(xg_env, xg_env_default, sizeof(xg_env));
	int32_t vram_mb = 0;
	if (PE_parse_boot_argn("xegfx_vram_mb", &vram_mb, sizeof(vram_mb)) && vram_mb > 0)
		xg_vm_override_max_pages = (long)(((uint64_t)vram_mb << 20) / PAGE_SIZE);
	xg_kext_add_gpu_ranges();
	for (auto *o : gOids)
		sysctl_register_oid(o);
	IOService::publishResource("XeGfxArm");
	return KERN_SUCCESS;
}

extern "C" kern_return_t
_stop(kmod_info_t *, void *)
{
	bool busy;

	/*
	 * No teardown yet: refuse, before anything is freed, once a stage ran (a failed stage 1 leaves its threads running
	 * too), one is running, or a thread call was armed (a callback may still be running, and XNU gives kexts no way to
	 * wait for it). A held gStageLock is a running stage: refuse instead of waiting for it.
	 */
	if (!IOLockTryLock(gStageLock))
		return KERN_FAILURE;
	busy = gStage > 0 || gRunning != 0 || gResult[1] != 0;
	if (!busy) {
		SInt32 s = 0;

		busy = !__atomic_compare_exchange_n(&gUnloadState, &s, 2, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
	}
	IOLockUnlock(gStageLock);
	if (busy)
		return KERN_FAILURE;
	for (auto *o : gOids)
		sysctl_unregister_oid(o);
	if (gIrqoffLock) {
		IOLockLock(gIrqoffLock);
		gIrqoffStopping = true;
		gIrqoffEnabled = false;
		if (gIrqoffCall)
			thread_call_cancel(gIrqoffCall);
		IOLockUnlock(gIrqoffLock);
	}
	for (int i = 0; i < 200 && __atomic_load_n(&gIrqoffRunning, __ATOMIC_ACQUIRE) > 0; i++)
		IOSleep(5);
	if (__atomic_load_n(&gIrqoffRunning, __ATOMIC_ACQUIRE) == 0) {
		if (gIrqoffCall) {
			while (!thread_call_free(gIrqoffCall))
				IOSleep(5);
			gIrqoffCall = nullptr;
		}
		if (gIrqoffLock) {
			IOLockFree(gIrqoffLock);
			gIrqoffLock = nullptr;
		}
	}
	gTraceOn = false;
	thread_call_cancel(gWdogCall);
	thread_call_free(gWdogCall);
	thread_call_cancel(gHoldCall);
	thread_call_free(gHoldCall);
	thread_call_cancel(gTraceCall);
	thread_call_free(gTraceCall);
	IOLockFree(gStageLock);
	IOSimpleLockFree(gLogLock);
	IOLockFree(gSnapLock);
	IOLockFree(gResidentLock);
	return KERN_SUCCESS;
}

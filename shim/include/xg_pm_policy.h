/*
 * XeGfx Round 57 (r57) sleep/wake & userptr memory-reclaim policy helpers.
 * Pure integer C/C++ shared by XNU kext (xg_kext.cpp), i915 overlay
 * (i915_gem_userptr.c, xg_i915_exec.c), FreeBSD VM shim (xg_vm.c),
 * and ASan+UBSan host unit tests.
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#ifndef _XG_PM_POLICY_H_
#define _XG_PM_POLICY_H_

#if defined(__FreeBSD__) && defined(_KERNEL)
#include <sys/stdint.h>
#else
#include <stdint.h>
#endif

enum {
	XG_PM_GUC_UKERNEL_SHIFT = 8u,
	XG_PM_GUC_UKERNEL_MASK  = 0xffu << 8u,
	XG_PM_GUC_READY         = 0xf0u, /* INTEL_GUC_LOAD_STATUS_READY */

	XG_GT_MIN_APPLY         = 0,
	XG_GT_MIN_IDEMPOTENT_OK = 1,
	XG_GT_MIN_REJECT        = 2,

	/* Bounded IOMemoryDescriptor chunk size in pages (64 pages = 256 KiB) */
	XG_VM_HOLD_CHUNK_PAGES    = 64u,
};

/*
 * Decide how callPlatformFunction("xgGtSetMin", mhz) behaves across sleep:
 * - While awake (sleeping == 0): apply normally.
 * - While sleeping (sleeping != 0): if mhz == 0 and XeGfx already dropped GT min
 *   to RPn on kIOMessageSystemWillSleep, return idempotent OK so S0ixStandby's
 *   IOPlatformSleepAction does not log/treat a spurious kIOReturnNotReady failure.
 * - Any non-zero mhz while sleeping is rejected safely without touching MMIO.
 */
static inline int
xg_pm_gt_set_min_action(int sleeping, unsigned int mhz, int min_dropped_in_sleep)
{
	if (!sleeping)
		return XG_GT_MIN_APPLY;
	if (mhz == 0u && min_dropped_in_sleep)
		return XG_GT_MIN_IDEMPOTENT_OK;
	return XG_GT_MIN_REJECT;
}

/*
 * Decide whether a GT needs a recovery reset + GuC reload after S0ix/System Sleep.
 * - Never reset a terminally wedged GT.
 * - Never reset into dead MMIO (0xffffffff).
 * - Never reset a healthy GuC (ukernel == INTEL_GUC_LOAD_STATUS_READY == 0xf0),
 *   so live GGTT entries and eDP/HDMI scanout remain completely undisturbed.
 */
static inline int
xg_pm_guc_needs_reload(uint32_t guc_status, int gt_wedged)
{
	if (gt_wedged)
		return 0;
	if (guc_status == 0xffffffffu)
		return 0;
	if (((guc_status & XG_PM_GUC_UKERNEL_MASK) >> XG_PM_GUC_UKERNEL_SHIFT) == XG_PM_GUC_READY)
		return 0;
	return 1;
}

/*
 * Check whether PCI command register needs MSE|BME restored on resume.
 * Returns the new command word if bits need setting, or 0 if already set or dead (0xffff).
 */
static inline uint16_t
xg_pm_pci_cmd_restore_val(uint16_t cmd, uint16_t required_bits)
{
	if (cmd == 0xffffu)
		return 0u;
	if ((cmd & required_bits) == required_bits)
		return 0u;
	return (uint16_t)(cmd | required_bits);
}

/*
 * Idle surfaces that go back to macOS when it is short of memory (i915_gem_userptr.c). level is what macOS reports:
 * 1 normal, 2 warning, 4 critical, 0 when it cannot be read; then nothing is taken.
 *
 * The time between two looks. Nothing else happens at the normal level.
 */
static inline unsigned int
xg_userptr_pause_ms(int level)
{
	return level >= 4 ? 250u : level >= 2 ? 1000u : 2000u;
}

/*
 * What was in use within this time stays wired whatever happens: wiring it again costs its owner 1 to 2 us a page in the
 * middle of a frame. The driver in user space lets go of its own idle surfaces after 30 s too.
 */
static inline unsigned int
xg_userptr_idle_ms(int level)
{
	return level >= 4 ? 5000u : 30000u;
}

/* How long the worker may be busy after each look: a 16th of one CPU, a quarter of it when it is critical. */
static inline unsigned int
xg_userptr_work_ms(int level)
{
	return xg_userptr_pause_ms(level) / (level >= 4 ? 4u : 16u);
}

/*
 * Closed memory that waits for the worker: from here on who takes new memory waits a little (512 MiB on 16 GiB; WindowServer
 * and root from 2 GiB on, because every ms counts there).
 */
static inline uint64_t
xg_userptr_backlog_limit_pages(uint64_t ram_bytes, int privileged)
{
	return ram_bytes / 4096ull / (privileged ? 8ull : 32ull);
}

#endif /* _XG_PM_POLICY_H_ */

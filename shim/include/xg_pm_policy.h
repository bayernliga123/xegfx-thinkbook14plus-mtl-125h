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

	XG_USERPTR_SHRINK_NONE    = 0,
	XG_USERPTR_SHRINK_UNBOUND = 1,
	XG_USERPTR_SHRINK_BOUND   = 2,

	/* Bounded IOMemoryDescriptor chunk size in pages (64 pages = 256 KiB) */
	XG_VM_HOLD_CHUNK_PAGES    = 64u,

	/* Minimum interval between automatic userptr shrink passes (250 ms) */
	XG_USERPTR_SHRINK_COOLDOWN_NS = 250000000ull,
	/* Max pages requested per single automatic reclaim pass (64 MiB) */
	XG_USERPTR_SHRINK_BATCH_MAX   = 16384u,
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
 * Soft/high wired-page watermarks for automatic idle userptr shrink on XNU. tight: macOS reports memory pressure (or the
 * level cannot be read); then the limits have a ceiling. r110: while memory is plentiful they follow the size of the RAM
 * alone. With the ceiling a 16 GiB machine with a few programs open sat above the high mark all day, and memory in use
 * was unwired and wired again every 250 ms.
 */
static inline uint64_t
xg_userptr_soft_watermark_pages(uint64_t ram_bytes, int tight)
{
	uint64_t w = ram_bytes / 4096ull / 16ull; /* 1 GiB on 16 GiB */

	if (w < 65536ull)               /* 256 MiB floor */
		w = 65536ull;
	if (tight && w > 196608ull)     /* 768 MiB ceiling */
		w = 196608ull;
	return w;
}

static inline uint64_t
xg_userptr_high_watermark_pages(uint64_t ram_bytes, int tight)
{
	uint64_t w = ram_bytes / 4096ull / (tight ? 10ull : 8ull); /* 2 GiB on 16 GiB, 1.6 GiB when tight */

	if (w < 131072ull)              /* 512 MiB floor */
		w = 131072ull;
	if (tight && w > 327680ull)     /* 1280 MiB ceiling */
		w = 327680ull;
	return w;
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

/*
 * Compute automatic userptr shrink action and target page count.
 * Returns XG_USERPTR_SHRINK_NONE, XG_USERPTR_SHRINK_UNBOUND, or XG_USERPTR_SHRINK_BOUND.
 * Never requests I915_SHRINK_ACTIVE so in-flight GPU rendering is never stalled.
 */
static inline int
xg_userptr_reclaim_plan(uint64_t live_pages, uint64_t ram_bytes, int tight,
    uint64_t now_ns, uint64_t last_shrink_ns, unsigned long *out_target_pages)
{
	uint64_t soft_w = xg_userptr_soft_watermark_pages(ram_bytes, tight);
	uint64_t high_w = xg_userptr_high_watermark_pages(ram_bytes, tight);
	uint64_t excess;

	if (out_target_pages)
		*out_target_pages = 0;
	if (live_pages <= soft_w)
		return XG_USERPTR_SHRINK_NONE;
	if (last_shrink_ns != 0 && now_ns >= last_shrink_ns &&
	    (now_ns - last_shrink_ns) < XG_USERPTR_SHRINK_COOLDOWN_NS)
		return XG_USERPTR_SHRINK_NONE;

	excess = live_pages - soft_w;
	if (excess > XG_USERPTR_SHRINK_BATCH_MAX)
		excess = XG_USERPTR_SHRINK_BATCH_MAX;
	if (out_target_pages)
		*out_target_pages = (unsigned long)excess;
	if (live_pages > high_w)
		return XG_USERPTR_SHRINK_BOUND;
	return XG_USERPTR_SHRINK_UNBOUND;
}

/*
 * Round 58 (r58) shrinker eligibility policy (i915_gem_shrinker.c):
 * On XNU, FreeBSD swap_pager_status() reports 0 swap pages so swap_available()
 * is always false. Userptr pages live in the process's macOS VM map and re-wire
 * transparently on next execbuf via eb_reinit_userptr(), so unwiring them needs
 * no FreeBSD swap backing once shrinkable and idle/unpinned.
 */
static inline int
xg_shrinker_can_release_pages(int is_shrinkable, int is_userptr,
    int swap_avail, int is_dontneed)
{
	if (!is_shrinkable)
		return 0;
	if (is_userptr)
		return 1;
	return (swap_avail || is_dontneed) ? 1 : 0;
}

/*
 * Verify an object is safe to unwire during non-active userptr reclaim:
 * never unwire pinned pages or an object whose reservation still has
 * unsignaled GPU fences unless I915_SHRINK_ACTIVE explicitly requested
 * waiting/active unbind.
 */
static inline int
xg_shrinker_userptr_idle_safe(int allow_active, int has_pinned_pages,
    int resv_signaled)
{
	if (has_pinned_pages)
		return 0;
	if (!allow_active && !resv_signaled)
		return 0;
	return 1;
}

#endif /* _XG_PM_POLICY_H_ */

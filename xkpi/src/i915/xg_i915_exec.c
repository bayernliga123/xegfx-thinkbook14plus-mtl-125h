// SPDX-License-Identifier: MIT
/*
 * XeGfx stages 4 and 5: after i915 attaches, report whether its GTs are usable (probe returns 0 even when GuC
 * loading failed and the GT was wedged), then run one kernel-context request on every uabi engine (stage 5), then
 * have every engine write a dword the CPU can read back (stage 6).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <linux/pci.h>
#include <linux/string.h>

#include "i915_drv.h"
#include "i915_request.h"
#include "gt/intel_engine.h"
#include "gt/intel_engine_pm.h"
#include "gt/intel_gt_pm.h"
#include "gt/intel_gpu_commands.h"
#include "gt/intel_ring.h"
#include "gt/intel_gt.h"
#include "gt/intel_reset.h"
#include "gt/uc/intel_uc.h"
#include "gt/uc/intel_gsc_fw.h"
#include "pxp/intel_pxp.h"
#include "pxp/intel_pxp_pm.h"
#include "i915_reg.h"
#include "gt/uc/intel_guc_reg.h"
#include "gt/intel_gtt.h"
#include "gem/i915_gem_object.h"
#include "gem/i915_gem_shrinker.h"
#include "i915_gem_gtt.h"

#include "xg_i915.h"
#include "xg_i915_wa.h"
#include "xg_pm_policy.h"
#include "xg_vm_xnu.h"
#include "xg_tlb.h"

static struct drm_i915_private *
xg_i915_find(struct pci_dev **pdevp)
{
	struct pci_dev *pdev = NULL;

	while ((pdev = lkpi_pci_get_device(PCI_VENDOR_ID_INTEL, PCI_ANY_ID, pdev)) != NULL)
		if (pdev_to_i915(pdev) != NULL) {
			*pdevp = pdev;
			return (pdev_to_i915(pdev));
		}
	return (NULL);
}

static void
xg_gsc_sample(struct intel_gt *mgt, struct xg_i915_gsc_state *gs)
{
	struct drm_i915_private *i915 = mgt->i915;

	gs->heci1_fwsts1 = intel_uncore_read(mgt->uncore, HECI_FWSTS(MTL_GSC_HECI1_BASE, 1));
	gs->heci1_fwsts5 = intel_uncore_read(mgt->uncore, HECI_FWSTS(MTL_GSC_HECI1_BASE, 5));
	gs->heci2_h_csr = intel_uncore_read(mgt->uncore, HECI_H_CSR(MTL_GSC_HECI2_BASE));
	gs->proxy_ready = gs->proxy_bound && intel_gsc_uc_fw_proxy_init_done(&mgt->uc.gsc, false);
	gs->huc_auth_status = intel_huc_check_status(&mgt->uc.huc);
	gs->pxp_status = intel_pxp_get_readiness_status(i915->pxp, 0);
}

int
xg_i915_gsc_state(struct xg_i915_gsc_state *gs, int wake_mmio)
{
	struct pci_dev *pdev;
	struct drm_i915_private *i915;
	struct intel_gt *mgt;
	struct intel_gsc_uc *gsc;
	intel_wakeref_t wf;

	memset(gs, 0, sizeof(*gs));
	gs->huc_auth_status = gs->pxp_status = -ENODEV;
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	mgt = i915->media_gt;
	if (!mgt) {
		pci_dev_put(pdev);
		return (-ENODEV);
	}
	gsc = &mgt->uc.gsc;
	gs->gsc_fw_status = __intel_uc_fw_status(&gsc->fw);
	gs->huc_fw_status = __intel_uc_fw_status(&mgt->uc.huc.fw);
	gs->gsc_release[0] = gsc->release.major;
	gs->gsc_release[1] = gsc->release.minor;
	gs->gsc_release[2] = gsc->release.patch;
	gs->gsc_release[3] = gsc->release.build;
	gs->gsc_compat_major = gsc->fw.file_selected.ver.major;
	gs->gsc_compat_minor = gsc->fw.file_selected.ver.minor;
	gs->gsc_svn = gsc->security_version;
	gs->proxy_bound = READ_ONCE(gsc->proxy.component) != NULL;
	gs->huc_auth_status = gs->pxp_status = -EAGAIN;
	if (wake_mmio) {
		with_intel_runtime_pm(&i915->runtime_pm, wf)
			xg_gsc_sample(mgt, gs);
	} else {
		with_intel_runtime_pm_if_in_use(&i915->runtime_pm, wf)
			xg_gsc_sample(mgt, gs);
	}
	pci_dev_put(pdev);
	return (0);
}

int
xg_i915_state(struct xg_i915_state *st)
{
	struct drm_i915_private *i915;
	struct intel_engine_cs *engine;
	struct intel_uc_fw_ver *v;
	struct pci_dev *pdev;
	struct intel_gt *gt, *mgt;
	unsigned int id;

	memset(st, 0, sizeof(*st));
	st->render_minor = -1;
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	for_each_gt(gt, i915, id) {
		st->gts++;
		if (intel_gt_is_wedged(gt))
			st->wedged |= 1 << id;
	}
	gt = to_gt(i915);
	/* xegfx: distinguish a missing standalone media GT from integrated video. */
	st->media_off = !i915->media_gt && MEDIA_VER(i915) >= 13;
	mgt = i915->media_gt ? i915->media_gt : gt;
	st->guc_status = __intel_uc_fw_status(&gt->uc.guc.fw);
	st->huc_status = __intel_uc_fw_status(&mgt->uc.huc.fw);
	st->gsc_status = __intel_uc_fw_status(&mgt->uc.gsc.fw);
	st->guc_submission = intel_uc_uses_guc_submission(&gt->uc);
	v = &gt->uc.guc.fw.file_selected.ver;
	st->guc_ver = v->major << 16 | (v->minor & 0xff) << 8 | (v->patch & 0xff);
	for_each_uabi_engine(engine, i915)
		st->engines++;
	if (i915->drm.render != NULL)
		st->render_minor = i915->drm.render->index;
	pci_dev_put(pdev);
	return (0);
}

int
xg_i915_gtawake(int level)
{
	struct drm_i915_private *i915;
	struct pci_dev *pdev;
	struct intel_gt *gt;
	unsigned int id;
	int n = 0;

	if (level <= 0)
		return (0);
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	/* what i915's forcewake_user debugfs file does on open; never released, the A/B runs to the next restart */
	for_each_gt(gt, i915, id) {
		atomic_inc(&gt->user_wakeref);
		intel_gt_pm_get_untracked(gt);
		if (level >= 2)
			intel_uncore_forcewake_user_get(gt->uncore);
		n++;
	}
	pci_dev_put(pdev);
	printf("xegfx: gtawake %d held on %d GTs\n", level, n);
	return (n);
}

int
xg_i915_exec(struct xg_i915_exec *ex, int timeout_ms)
{
	struct drm_i915_private *i915;
	struct intel_engine_cs *engine;
	struct i915_request *rq;
	struct pci_dev *pdev;
	ktime_t t0;
	long t;
	int n;

	memset(ex, 0, sizeof(*ex));
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	for_each_uabi_engine(engine, i915) {
		if ((n = ex->engines) >= XG_I915_MAX_ENGINES)
			break;
		ex->engines++;
		strscpy(ex->name[n], engine->name, sizeof(ex->name[n]));
		t0 = ktime_get();
		rq = intel_engine_create_kernel_request(engine);
		if (IS_ERR(rq)) {
			ex->err[n] = PTR_ERR(rq);
			continue;
		}
		i915_request_get(rq);
		if (engine->gt->type == GT_MEDIA && rq->hwsp_seqno)
			drm_clflush_virt_range((void *)(uintptr_t)rq->hwsp_seqno, sizeof(u32));
		i915_request_add(rq);
		t = i915_request_wait(rq, 0, msecs_to_jiffies(timeout_ms));
		ex->ns[n] = ktime_to_ns(ktime_sub(ktime_get(), t0));
		i915_request_put(rq);
		if (t < 0)
			ex->err[n] = (int)t;
		else
			ex->done++;
	}
	pci_dev_put(pdev);
	return (0);
}

/* a slot past i915's own status page users (I915_GEM_HWS_SCRATCH is only written on gen2-6) */
#define XG_HWS_SLOT	(I915_GEM_HWS_SCRATCH + 1)

int
xg_i915_store(struct xg_i915_store *sd, int timeout_ms)
{
	struct drm_i915_private *i915;
	struct intel_engine_cs *engine;
	struct i915_request *rq;
	struct pci_dev *pdev;
	u32 *cs, *slot;
	long t;
	int n;

	memset(sd, 0, sizeof(*sd));
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	for_each_uabi_engine(engine, i915) {
		if (!intel_engine_can_store_dword(engine))
			continue;
		if ((n = sd->engines) >= XG_I915_MAX_ENGINES)
			break;
		sd->engines++;
		strscpy(sd->name[n], engine->name, sizeof(sd->name[n]));
		sd->want[n] = 0x58670000 | (n << 8) | engine->uabi_class;
		slot = &engine->status_page.addr[XG_HWS_SLOT];
		intel_write_status_page(engine, XG_HWS_SLOT, 0);
		drm_clflush_virt_range(slot, sizeof(*slot));
		rq = intel_engine_create_kernel_request(engine);
		if (IS_ERR(rq)) {
			sd->err[n] = PTR_ERR(rq);
			continue;
		}
		cs = intel_ring_begin(rq, 4);
		if (IS_ERR(cs)) {
			sd->err[n] = PTR_ERR(cs);
			i915_request_add(rq);
			continue;
		}
		*cs++ = MI_STORE_DWORD_IMM_GEN4 | MI_USE_GGTT;
		*cs++ = i915_ggtt_offset(engine->status_page.vma) + XG_HWS_SLOT * sizeof(u32);
		*cs++ = 0;
		*cs++ = sd->want[n];
		intel_ring_advance(rq, cs);
		i915_request_get(rq);
		if (engine->gt->type == GT_MEDIA && rq->hwsp_seqno)
			drm_clflush_virt_range((void *)(uintptr_t)rq->hwsp_seqno, sizeof(u32));
		i915_request_add(rq);
		t = i915_request_wait(rq, 0, msecs_to_jiffies(timeout_ms));
		i915_request_put(rq);
		drm_clflush_virt_range(slot, sizeof(*slot));
		sd->got[n] = intel_read_status_page(engine, XG_HWS_SLOT);
		if (t < 0)
			sd->err[n] = (int)t;
		else if (sd->got[n] != sd->want[n])
			sd->err[n] = -EIO;
		else
			sd->ok++;
	}
	pci_dev_put(pdev);
	return (0);
}

/*
 * With display disabled i915 never takes over the firmware's plane, so the GGTT range the boot surface scans out of
 * is free for the next pin: once WindowServer composites into it (X6), a context or ring placed there means our
 * frame copy writes over GPU state (N-251, N-255 froze about a minute in). Reserve it, PTEs left as they are.
 */
static int
xg_reserve_plane(struct drm_mm_node *node, unsigned long long offset, unsigned long long size)
{
	struct drm_i915_private *i915;
	struct pci_dev *pdev;
	struct i915_ggtt *ggtt;
	int err;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	if (drm_mm_node_allocated(node)) {
		pci_dev_put(pdev);
		return (0);
	}
	ggtt = to_gt(i915)->ggtt;
	offset = round_down(offset, I915_GTT_PAGE_SIZE);
	size = round_up(size, I915_GTT_PAGE_SIZE);
	mutex_lock(&ggtt->vm.mutex);
	err = i915_gem_gtt_reserve(&ggtt->vm, NULL, node, size, offset, I915_COLOR_UNEVICTABLE, PIN_NOEVICT);
	mutex_unlock(&ggtt->vm.mutex);
	pci_dev_put(pdev);
	return (err);
}

int
xg_i915_reserve_bootfb(unsigned long long offset, unsigned long long size)
{
	static struct drm_mm_node panel;
	return xg_reserve_plane(&panel, offset, size);
}

int
xg_i915_reserve_hdmi(void)
{
	static struct drm_mm_node hdmi;
	/* Pinned until shutdown: 2 x 32 MiB slots [0x30000000, 0x34000000) for double-buffered up to 4K30, below XF_PLACE_LO. */
	return xg_reserve_plane(&hdmi, 0x30000000ULL, 0x04000000ULL);
}

/*
 * GT clock floor A/B (debug.xegfx_gt_min, debug.xegfx_gt_act), after watchthelight-labs/WTLIntelGfx 0da7e398.
 * With GuC SLPC the floor goes through intel_guc_slpc_set_min_freq (range check, slpc->lock, own wakeref).
 * Reading act uses MTL_MIRROR_TARGET_WP1 (always-on, no forcewake), so 0 at idle reflects normal RC6 clock gating.
 * Either out-pointer may be NULL to avoid an unnecessary MMIO/SLPC read. MHz everywhere. Both sleep.
 */
#include "gt/intel_rps.h"
#include "gt/uc/intel_guc_slpc.h"
int
xg_i915_gt_freq(unsigned int *min, unsigned int *act)
{
	struct drm_i915_private *i915;
	struct intel_runtime_pm *rpm;
	struct intel_gt *gt;
	struct pci_dev *pdev;
	intel_wakeref_t wf;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	gt = to_gt(i915);
	rpm = &i915->runtime_pm;
	if (!intel_uc_uses_guc_slpc(&gt->uc) && !intel_rps_is_enabled(&gt->rps)) {
		pci_dev_put(pdev);
		return (-ENODEV);
	}
	wf = intel_runtime_pm_get(rpm);
	if (min != NULL)
		*min = intel_rps_get_min_frequency(&gt->rps);
	if (act != NULL)
		*act = intel_rps_read_actual_frequency(&gt->rps);
	intel_runtime_pm_put(rpm, wf);
	pci_dev_put(pdev);
	return (0);
}

/* mhz 0 = the driver default (RPn); otherwise clamped to RPn..the driver's max softlimit */
int
xg_i915_gt_set_min(unsigned int mhz)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;
	unsigned int id;
	int err = -ENODEV;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	for_each_gt(gt, i915, id) {
		struct intel_rps *rps = &gt->rps;
		unsigned int lo, hi, target;
		int gt_err;

		if (!intel_uc_uses_guc_slpc(&gt->uc) && !intel_rps_is_enabled(rps)) {
			if (id == 0) {
				pci_dev_put(pdev);
				return (-ENODEV);
			}
			continue;
		}
		lo = intel_rps_get_rpn_frequency(rps);
		hi = intel_rps_get_max_frequency(rps);
		if (lo > hi)
			lo = hi;
		target = (mhz == 0) ? lo : clamp(mhz, lo, hi);
		gt_err = intel_rps_set_min_frequency(rps, target);
		if (id == 0)
			err = gt_err;
	}
	pci_dev_put(pdev);
	return (err);
}

int
xg_i915_gt_get_boost(unsigned int *mhz)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	gt = to_gt(i915);
	if (!intel_uc_uses_guc_slpc(&gt->uc) && !intel_rps_is_enabled(&gt->rps)) {
		pci_dev_put(pdev);
		return (-ENODEV);
	}
	*mhz = intel_rps_get_boost_frequency(&gt->rps);
	pci_dev_put(pdev);
	return (0);
}

/* mhz 0 = driver default waitboost (RP0); otherwise clamped to RPn..RP0 */
int
xg_i915_gt_set_boost(unsigned int mhz)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;
	unsigned int id;
	int err = -ENODEV;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	for_each_gt(gt, i915, id) {
		struct intel_rps *rps = &gt->rps;
		unsigned int lo, hi, target;
		int gt_err;

		if (!intel_uc_uses_guc_slpc(&gt->uc) && !intel_rps_is_enabled(rps)) {
			if (id == 0) {
				pci_dev_put(pdev);
				return (-ENODEV);
			}
			continue;
		}
		lo = intel_rps_get_rpn_frequency(rps);
		hi = intel_rps_get_rp0_frequency(rps);
		if (lo > hi)
			lo = hi;
		target = (mhz == 0) ? hi : clamp(mhz, lo, hi);
		if (intel_uc_uses_guc_slpc(&gt->uc))
			gt_err = intel_guc_slpc_set_boost_freq(&gt->uc.guc.slpc, target);
		else
			gt_err = intel_rps_set_boost_frequency(rps, target);
		if (id == 0)
			err = gt_err;
	}
	pci_dev_put(pdev);
	return (err);
}

int
xg_i915_gt_get_max(unsigned int *mhz)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	gt = to_gt(i915);
	if (!intel_uc_uses_guc_slpc(&gt->uc) && !intel_rps_is_enabled(&gt->rps)) {
		pci_dev_put(pdev);
		return (-ENODEV);
	}
	*mhz = intel_rps_get_max_frequency(&gt->rps);
	pci_dev_put(pdev);
	return (0);
}

/* mhz 0 = driver default (RP0); otherwise clamped to min_softlimit..RP0 */
int
xg_i915_gt_set_max(unsigned int mhz)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;
	unsigned int id;
	int err = -ENODEV;

	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);
	for_each_gt(gt, i915, id) {
		struct intel_rps *rps = &gt->rps;
		unsigned int lo, hi, target;
		int gt_err;

		if (!intel_uc_uses_guc_slpc(&gt->uc) && !intel_rps_is_enabled(rps)) {
			if (id == 0) {
				pci_dev_put(pdev);
				return (-ENODEV);
			}
			continue;
		}
		lo = intel_rps_get_min_frequency(rps);
		hi = intel_rps_get_rp0_frequency(rps);
		if (lo > hi)
			lo = hi;
		target = (mhz == 0) ? hi : clamp(mhz, lo, hi);
		gt_err = intel_rps_set_max_frequency(rps, target);
		if (id == 0)
			err = gt_err;
	}
	pci_dev_put(pdev);
	return (err);
}

int
xg_pxp_disabled(void)
{
	extern int PE_parse_boot_argn(const char *, void *, int);
	int value = 0;

	return PE_parse_boot_argn("-xegfxnopxp", &value, sizeof(value));
}

int
xg_i915_pm_suspend_prepare(void)
{
	struct pci_dev *pdev;
	struct drm_i915_private *i915 = xg_i915_find(&pdev);

	if (!i915)
		return (-ENODEV);
	intel_pxp_suspend_prepare(i915->pxp);
	pci_dev_put(pdev);
	return (0);
}

/*
 * Round 57 (r57): System Sleep quiesce.
 * - Drops SLPC/RPS GT clock floor to RPn (0) across all GTs BEFORE gSystemSleeping=1
 *   so GT enters RC6 cleanly during S0ix and S0ixStandby's later xgGtSetMin(0) sees
 *   an already-satisfied floor instead of kIOReturnNotReady.
 * - Drains in-flight GPU work with a bounded timeout per GT (2s).
 * - Flushes deferred freed GEM objects and reclaims idle UNBOUND pages (never touches
 *   active GPU work or GGTT-bound boot-fb / HDMI scanout surfaces).
 */
int
xg_i915_pm_suspend(struct xg_i915_pm_suspend_info *info)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;
	unsigned int id;

	if (info != NULL)
		memset(info, 0, sizeof(*info));
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);

	if (info != NULL)
		(void)xg_i915_gt_freq(&info->prev_min_mhz, NULL);
	{
		int merr = xg_i915_gt_set_min(0);
		if (info != NULL)
			info->min_err = merr;
	}

	if (i915->media_gt) {
		intel_wakeref_t wf;

		with_intel_runtime_pm(&i915->runtime_pm, wf)
			intel_uncore_rmw(i915->media_gt->uncore, HECI_H_CSR(MTL_GSC_HECI2_BASE),
			    HECI_H_CSR_IE | HECI_H_CSR_RST | HECI_H_CSR_IG | HECI_H_CSR_IS, 0);
		intel_gsc_uc_flush_work(&i915->media_gt->uc.gsc);
	}

	for_each_gt(gt, i915, id) {
		int err;

		if (intel_gt_is_wedged(gt))
			continue;
		err = intel_gt_wait_for_idle(gt, msecs_to_jiffies(2000));
		if (err < 0 && info != NULL && info->idle_err == 0)
			info->idle_err = err;
	}

	xg_i915_userptr_watch(false);
	xg_i915_tlb_sleep(i915);	/* it may be asking a GT, or resetting one */
	xg_i915_wa_stop(to_gt(i915));	/* it reads registers */
	intel_pxp_suspend(i915->pxp);
	{
		unsigned long shrunk = i915_gem_shrink(NULL, i915, 65536, NULL, I915_SHRINK_UNBOUND);
		if (info != NULL)
			info->shrunk_pages = shrunk;
	}
	flush_workqueue(i915->wq);	/* frees closed objects, contexts and address spaces; nothing of it may run when the GPU goes */

	pci_dev_put(pdev);
	return (0);
}

/*
 * Round 57 (r57): System Wake GT/GuC health check and conditional recovery.
 * - Runs on kIOMessageSystemWillPowerOn (after IOPCIFamily restores 00:02.0 to D0 and
 *   before CoreDisplay/WindowServer resume frame submission).
 * - Leaves healthy GuC and live GGTT (including boot-fb & HDMI reserves) completely
 *   untouched; only triggers intel_gt_handle_error(ALL_ENGINES) if GUC_STATUS shows
 *   GuC actually dropped out of INTEL_GUC_LOAD_STATUS_READY (e.g., deep reset/D3cold).
 */
int
xg_i915_pm_resume(struct xg_i915_pm_resume_info *info)
{
	struct drm_i915_private *i915;
	struct intel_gt *gt;
	struct pci_dev *pdev;
	unsigned int id;
	struct xg_i915_pm_resume_info local;

	if (!info)
		info = &local;
	memset(info, 0, sizeof(*info));
	if ((i915 = xg_i915_find(&pdev)) == NULL)
		return (-ENODEV);

	for_each_gt(gt, i915, id) {
		intel_wakeref_t wf;
		int wedged;
		u32 st;

		info->gts++;
		wedged = intel_gt_is_wedged(gt) ? 1 : 0;
		if (wedged && id < 32)
			info->wedged_mask |= (1u << id);

		wf = intel_runtime_pm_get(gt->uncore->rpm);
		st = intel_uncore_read(gt->uncore, GUC_STATUS);
		intel_runtime_pm_put(gt->uncore->rpm, wf);

		if (id < 2)
			info->guc_status[id] = st;

		if (intel_uc_uses_guc_submission(&gt->uc) &&
		    xg_pm_guc_needs_reload(st, wedged)) {
			printf("xegfx: pm_resume: GT%u GuC not ready (GUC_STATUS=0x%08x), recovering via GT reset\n",
			    id, st);
			intel_gt_handle_error(gt, ALL_ENGINES, 0, "s0ix-resume");
			wf = intel_runtime_pm_get(gt->uncore->rpm);
			st = intel_uncore_read(gt->uncore, GUC_STATUS);
			intel_runtime_pm_put(gt->uncore->rpm, wf);
			if (id < 2)
				info->guc_status[id] = st;
			if (id < 32)
				info->reloaded_mask |= (1u << id);
		}
	}

	if (i915->media_gt) {
		struct intel_gt *mgt = i915->media_gt;
		struct intel_gsc_uc *gsc = &mgt->uc.gsc;
		intel_wakeref_t wf;

		with_intel_runtime_pm(&i915->runtime_pm, wf) {
			bool survived = intel_gsc_uc_fw_init_done(gsc);

			if (READ_ONCE(gsc->proxy.component)) {
				/* not the status bit: written back as 1 it is cleared, and the request below would be lost */
				intel_uncore_rmw(mgt->uncore, HECI_H_CSR(MTL_GSC_HECI2_BASE),
				    HECI_H_CSR_RST | HECI_H_CSR_IG | HECI_H_CSR_IS, HECI_H_CSR_IE);
			}
			if (!survived || (info->reloaded_mask & BIT(1)))
				intel_gsc_uc_load_start(gsc);
			/*
			 * load_start skips a surviving GSC, but GT1 may have lost its HuC auth
			 * or missed a proxy IRQ during suspend. The status bit says whether the GSC
			 * asked: a query without a request gets an empty reply (-ENOEXEC in the log).
			 */
			if (survived && gsc->wq) {
				u32 actions = 0;

				if (info->reloaded_mask & BIT(1))
					actions |= XG_GSC_ACTION_HUC_AUTH;
				if (READ_ONCE(gsc->proxy.component) &&
				    (intel_uncore_read(mgt->uncore, HECI_H_CSR(MTL_GSC_HECI2_BASE)) & HECI_H_CSR_IS))
					actions |= GSC_ACTION_SW_PROXY;
				if (actions) {
					spin_lock_irq(mgt->irq_lock);
					gsc->gsc_work_actions |= actions;
					spin_unlock_irq(mgt->irq_lock);
					queue_work(gsc->wq, &gsc->work);
				}
			}
		}
	}

	xg_i915_tlb_wake(i915);
	xg_i915_wa_start(to_gt(i915));
	xg_i915_userptr_watch(true);
	intel_pxp_resume_complete(i915->pxp);
	pci_dev_put(pdev);
	return (0);
}

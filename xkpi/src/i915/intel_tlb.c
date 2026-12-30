// SPDX-License-Identifier: MIT
/*
 * Copyright © 2023 Intel Corporation
 */

#include "i915_drv.h"
#include "i915_perf_oa_regs.h"
#include "gt/intel_engine_pm.h"
#include "gt/intel_gt.h"
#include "gt/intel_gt_mcr.h"
#include "gt/intel_gt_pm.h"
#include "gt/intel_gt_print.h"
#include "gt/intel_gt_regs.h"
#include "gt/intel_tlb.h"
#include "gt/uc/intel_guc.h"
#include "xg_tlb.h"

/*
 * HW architecture suggest typical invalidation time at 40us,
 * with pessimistic cases up to 100us and a recommendation to
 * cap at 1ms. We go a bit higher just in case.
 */
#define TLB_INVAL_TIMEOUT_US 100
#define TLB_INVAL_TIMEOUT_MS 4

/*
 * On Xe_HP the TLB invalidation registers are located at the same MMIO offsets
 * but are now considered MCR registers.  Since they exist within a GAM range,
 * the primary instance of the register rolls up the status from each unit.
 */
static int wait_for_invalidate(struct intel_engine_cs *engine)
{
	if (engine->tlb_inv.mcr)
		return intel_gt_mcr_wait_for_reg(engine->gt,
						 engine->tlb_inv.reg.mcr_reg,
						 engine->tlb_inv.done,
						 0,
						 TLB_INVAL_TIMEOUT_US,
						 TLB_INVAL_TIMEOUT_MS);
	else
		return __intel_wait_for_register_fw(engine->gt->uncore,
						    engine->tlb_inv.reg.reg,
						    engine->tlb_inv.done,
						    0,
						    TLB_INVAL_TIMEOUT_US,
						    TLB_INVAL_TIMEOUT_MS,
						    NULL);
}

/* 0 when every engine that is awake has finished the invalidation */
static int mmio_invalidate_full(struct intel_gt *gt)
{
	struct drm_i915_private *i915 = gt->i915;
	struct intel_uncore *uncore = gt->uncore;
	struct intel_engine_cs *engine;
	intel_engine_mask_t awake, tmp;
	enum intel_engine_id id;
	unsigned long flags;
	int err = 0;

	intel_uncore_forcewake_get(uncore, FORCEWAKE_ALL);

	intel_gt_mcr_lock(gt, &flags);
	spin_lock(&uncore->lock); /* serialise invalidate with GT reset */

	awake = 0;
	for_each_engine(engine, gt, id) {
		if (!intel_engine_pm_is_awake(engine))
			continue;

		if (engine->tlb_inv.mcr)
			intel_gt_mcr_multicast_write_fw(gt,
							engine->tlb_inv.reg.mcr_reg,
							engine->tlb_inv.request);
		else
			intel_uncore_write_fw(uncore,
					      engine->tlb_inv.reg.reg,
					      engine->tlb_inv.request);

		awake |= engine->mask;
	}

	GT_TRACE(gt, "invalidated engines %08x\n", awake);

	/* Wa_2207587034:tgl,dg1,rkl,adl-s,adl-p */
	if (awake &&
	    (IS_TIGERLAKE(i915) ||
	     IS_DG1(i915) ||
	     IS_ROCKETLAKE(i915) ||
	     IS_ALDERLAKE_S(i915) ||
	     IS_ALDERLAKE_P(i915)))
		intel_uncore_write_fw(uncore, GEN12_OA_TLB_INV_CR, 1);

	spin_unlock(&uncore->lock);
	intel_gt_mcr_unlock(gt, flags);

	for_each_engine_masked(engine, gt, awake, tmp) {
		if (wait_for_invalidate(engine)) {
			gt_err_ratelimited(gt,
					   "%s TLB invalidation did not complete in %ums!\n",
					   engine->name, TLB_INVAL_TIMEOUT_MS);
			err = -ETIME;
		}
	}

	/*
	 * Use delayed put since a) we mostly expect a flurry of TLB
	 * invalidations so it is good to avoid paying the forcewake cost and
	 * b) it works around a bug in Icelake which cannot cope with too rapid
	 * transitions.
	 */
	intel_uncore_forcewake_put_delayed(uncore, FORCEWAKE_ALL);
	return err;
}

static bool tlb_seqno_passed(const struct intel_gt *gt, u32 seqno)
{
	u32 cur = intel_gt_tlb_seqno(gt);

	/* Only skip if a *full* TLB invalidate barrier has passed */
	return (s32)(cur - ALIGN(seqno, 2)) > 0;
}

static int invalidate_full(struct intel_gt *gt, long wait)
{
	struct intel_guc *guc = gt_to_guc(gt);

	/* without a GuC nobody else uses the registers, so they do on every GT */
	if (!HAS_GUC_TLB_INVALIDATION(gt->i915) || !intel_uc_uses_guc(&gt->uc))
		return mmio_invalidate_full(gt);

	/*
	 * Not ready: the GT is being reset, or the firmware is not loaded yet. The reset empties the TLBs, but the
	 * engines run on until it has happened, so ask again when the GuC is back.
	 */
	if (!intel_guc_is_ready(guc))
		return -EAGAIN;

	return xg_guc_invalidate_tlb_engines(guc, wait);
}

/**
 * xg_gt_invalidate_tlb - make a GT forget pages that were unbound
 * @gt: the GT
 * @seqno: intel_gt_next_invalidate_tlb_full(), taken after the PTEs were cleared
 * @wait: how long to wait for the GuC, in jiffies
 * @worker: called by the worker that asks a silent GT again
 *
 * This replaces intel_gt_invalidate_tlb_full(), which counted the sequence number on and let the pages go even when
 * nothing had been invalidated.
 *
 * Returns 0 when the GT cannot reach the pages any more. Otherwise it may, and they have to stay. From the first
 * failure until the worker has got an answer, everybody else is told -EAGAIN at once instead of waiting too.
 *
 * Sleeps. Takes gt->tlb.invalidate_lock, which the worker may hold for seconds, so XG_TLB_OWED is looked at first.
 */
int xg_gt_invalidate_tlb(struct intel_gt *gt, u32 seqno, long wait, int worker)
{
	intel_wakeref_t wakeref;
	int err = 0;

	if (is_mock_gt(gt) || GRAPHICS_VER(gt->i915) < 8)
		return 0;

	/* Nothing is submitted to a wedged GT; what counts is whether the reset stopped what was running. */
	if (intel_gt_is_wedged(gt))
		return test_bit(XG_GT_STOPPED, &gt->reset.flags) ? 0 : -EIO;

	if (tlb_seqno_passed(gt, seqno))
		return 0;

	/*
	 * Parked: no context is loaded, and every request invalidates the TLB of its engine before its batch starts.
	 * The sequence number does not move for that, because the GT can wake up at any time.
	 */
	with_intel_gt_pm_if_awake(gt, wakeref) {
		if (!worker && test_bit(XG_TLB_OWED, &gt->reset.flags)) {
			err = -EAGAIN;
			continue;
		}

		mutex_lock(&gt->tlb.invalidate_lock);
		if (tlb_seqno_passed(gt, seqno))
			goto unlock;

		if (!worker && test_bit(XG_TLB_OWED, &gt->reset.flags)) {
			err = -EAGAIN;
			goto unlock;
		}

		err = invalidate_full(gt, wait);
		if (!err)
			write_seqcount_invalidate(&gt->tlb.seqno);
		else
			set_bit(XG_TLB_OWED, &gt->reset.flags);	/* the worker clears it */
unlock:
		mutex_unlock(&gt->tlb.invalidate_lock);
	}

	if (err && !worker)
		xg_i915_tlb_retry(gt->i915, false);
	return err;
}

void intel_gt_init_tlb(struct intel_gt *gt)
{
	mutex_init(&gt->tlb.invalidate_lock);
	seqcount_mutex_init(&gt->tlb.seqno, &gt->tlb.invalidate_lock);
}

void intel_gt_fini_tlb(struct intel_gt *gt)
{
	mutex_destroy(&gt->tlb.invalidate_lock);
}

#if IS_ENABLED(CONFIG_DRM_I915_SELFTEST)
#include "selftest_tlb.c"
#endif

// SPDX-License-Identifier: MIT
/*
 * The workaround registers after a reset of the render or compute engine by the GuC. i915 writes them once and leaves
 * it to the GuC to put them back (intel_guc_ads.c); nobody looked whether it did. A worker compares the lists with the
 * hardware after every such reset (debug.xegfx_reset_wa: 0 off, 1 log what is lost, 2 write it back too), and
 * debug.xegfx_wa_check does the same comparison on demand, without writing.
 */
#include <linux/mutex.h>
#include <linux/workqueue.h>

#include "i915_drv.h"
#include "gt/intel_engine.h"
#include "gt/intel_gt.h"
#include "gt/intel_gt_mcr.h"
#include "gt/intel_gt_print.h"
#include "gt/intel_reset.h"
#include "gt/uc/intel_guc.h"

#include "xg_i915.h"
#include "xg_i915_wa.h"
#include "xg_wa.h"

int xg_i915_reset_wa = XG_WA_LOG;

static DEFINE_MUTEX(xg_wa_mutex);	/* one comparison at a time; protects xg_wa_told */
static struct work_struct xg_wa_work;
static struct intel_gt *xg_wa_gt;	/* the GT with the render engine */
static bool xg_wa_stopped = true;	/* before the GuC runs and from suspend to resume */
static u32 xg_wa_told[64];		/* registers already in the log */

struct xg_wa_scan {
	struct intel_gt *gt;
	char *buf;			/* the report on demand, or NULL: to the log */
	size_t len, used;
	int mode;
	unsigned int read, lost, unreadable, written;
};

static bool xg_wa_first_time(u32 off)
{
	unsigned int i;

	for (i = 0; i < ARRAY_SIZE(xg_wa_told) && xg_wa_told[i]; i++)
		if (xg_wa_told[i] == off)
			return false;
	if (i < ARRAY_SIZE(xg_wa_told))
		xg_wa_told[i] = off;
	return true;
}

static void xg_wa_one(struct xg_wa_scan *s, const struct i915_wa_list *wal, const struct i915_wa *wa)
{
	struct intel_gt *gt = s->gt;
	const u32 off = i915_mmio_reg_offset(wa->reg);
	u32 have = 0, bad = 0, lost_on = 0;
	int group, instance, dss;

	if (!wa->read) {
		s->unreadable++;
	} else if (wa->is_mcr && xg_wa_per_dss(off)) {
		for_each_ss_steering(dss, gt, group, instance) {
			have = intel_gt_mcr_read(gt, wa->mcr_reg, group, instance);
			s->read++;
			if (xg_wa_lost(have, wa->set, wa->read)) {
				lost_on |= BIT(min(dss, 31));
				bad = have;
				s->lost++;
			}
		}
	} else {
		have = wa->is_mcr ? intel_gt_mcr_read_any(gt, wa->mcr_reg) : intel_uncore_read(gt->uncore, wa->reg);
		s->read++;
		if (xg_wa_lost(have, wa->set, wa->read)) {
			lost_on = ~0u;
			bad = have;
			s->lost++;
		}
	}

	if (lost_on) {
		if (s->buf)
			s->used += scnprintf(s->buf + s->used, s->len - s->used,
			    "%s %s %05x: have %08x, want %08x of %08x, subslices %x\n", wal->engine_name, wal->name, off,
			    bad, wa->set & wa->read, wa->read, lost_on);
		else if (xg_wa_first_time(off))
			gt_warn(gt, "%s %s workaround lost after a reset: %05x is %08x, want %08x of %08x, subslices %x\n",
			    wal->engine_name, wal->name, off, bad, wa->set & wa->read, wa->read, lost_on);
	}

	if (xg_wa_write(s->mode, !s->buf, lost_on != 0, wa->read)) {
		const u32 val = xg_wa_value(lost_on ? bad : have, wa->clr, wa->set, wa->masked_reg);

		if (wa->is_mcr)
			intel_gt_mcr_multicast_write(gt, wa->mcr_reg, val);
		else
			intel_uncore_write(gt->uncore, wa->reg, val);
		s->written++;
	}
}

static void xg_wa_list(struct xg_wa_scan *s, const struct i915_wa_list *wal)
{
	unsigned int i;

	for (i = 0; i < wal->count; i++)
		xg_wa_one(s, wal, &wal->list[i]);
}

/* -EBUSY during a reset of the whole GT or a suspend: both write all lists again afterwards */
static int xg_wa_compare(struct xg_wa_scan *s)
{
	struct intel_gt *gt = s->gt;
	struct intel_engine_cs *engine;
	enum intel_engine_id id;
	intel_wakeref_t wakeref;
	int srcu, err;

	mutex_lock(&xg_wa_mutex);
	err = -EBUSY;
	if (READ_ONCE(xg_wa_stopped) || intel_gt_is_wedged(gt) || !intel_guc_is_ready(&gt->uc.guc))
		goto out;
	err = intel_gt_reset_trylock(gt, &srcu);
	if (err)
		goto out;
	with_intel_runtime_pm(gt->uncore->rpm, wakeref) {
		intel_uncore_forcewake_get(gt->uncore, FORCEWAKE_ALL);
		xg_wa_list(s, &gt->wa_list);
		for_each_engine(engine, gt, id)
			if (engine->class == RENDER_CLASS || engine->class == COMPUTE_CLASS)
				xg_wa_list(s, &engine->wa_list);
		intel_uncore_forcewake_put(gt->uncore, FORCEWAKE_ALL);
	}
	intel_gt_reset_unlock(gt, srcu);
out:
	mutex_unlock(&xg_wa_mutex);
	return err;
}

static void xg_wa_work_func(struct work_struct *w)
{
	struct xg_wa_scan s = { .gt = xg_wa_gt, .mode = READ_ONCE(xg_i915_reset_wa) };

	if (s.mode != XG_WA_LOG && s.mode != XG_WA_REPAIR)
		return;
	if (xg_wa_compare(&s) == 0)
		gt_info(s.gt, "workarounds after a reset: %u read, %u lost, %u unreadable, %u written\n",
		    s.read, s.lost, s.unreadable, s.written);
}

void xg_i915_wa_init(struct intel_gt *gt)
{
	if (gt->type == GT_MEDIA)
		return;
	INIT_WORK(&xg_wa_work, xg_wa_work_func);
	WRITE_ONCE(xg_wa_gt, gt);
}

void xg_i915_wa_start(struct intel_gt *gt)
{
	if (gt == READ_ONCE(xg_wa_gt))
		WRITE_ONCE(xg_wa_stopped, false);
}

void xg_i915_wa_stop(struct intel_gt *gt)
{
	if (gt != READ_ONCE(xg_wa_gt))
		return;
	WRITE_ONCE(xg_wa_stopped, true);
	cancel_work_sync(&xg_wa_work);
	mutex_lock(&xg_wa_mutex);	/* a comparison on demand ends first */
	mutex_unlock(&xg_wa_mutex);
}

/* from the notification of the GuC: only queues */
void xg_i915_wa_after_reset(struct intel_engine_cs *engine)
{
	if (engine->gt != READ_ONCE(xg_wa_gt) || READ_ONCE(xg_wa_stopped) || !READ_ONCE(xg_i915_reset_wa) ||
	    (engine->class != RENDER_CLASS && engine->class != COMPUTE_CLASS))
		return;
	queue_work(system_unbound_wq, &xg_wa_work);
}

int xg_i915_wa_check(char *buf, unsigned long len)
{
	struct xg_wa_scan s = { .gt = READ_ONCE(xg_wa_gt), .buf = buf, .len = len, .mode = XG_WA_LOG };
	int err;

	if (!s.gt)
		return -ENODEV;
	buf[0] = '\0';
	err = xg_wa_compare(&s);
	if (!err)
		scnprintf(buf + s.used, len - s.used, "%u read, %u lost, %u unreadable\n", s.read, s.lost, s.unreadable);
	return err;
}

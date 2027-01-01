// SPDX-License-Identifier: MIT
#include <linux/jiffies.h>
#include <linux/mutex.h>
#include <linux/workqueue.h>

#include "i915_drv.h"
#include "gt/intel_engine.h"
#include "gt/intel_gt.h"
#include "xg_cpulat.h"

int xg_cpulat_us;
int xg_cpulat_hold_ms = 5;

static u64 awake;
static unsigned int applied_us;
static DEFINE_MUTEX(cpulat_lock);
static void cpulat_update(struct work_struct *work);
static DECLARE_DELAYED_WORK(cpulat_work, cpulat_update);

static u64 engine_bit(struct intel_engine_cs *engine)
{
	BUILD_BUG_ON(I915_NUM_ENGINES > 32);
	return 1ULL << (32 * engine->gt->info.id + engine->id);
}

/* Somebody may wait for these; video and copy engines work through long queues. */
static bool counted(struct intel_engine_cs *engine)
{
	return engine->class == RENDER_CLASS || engine->class == COMPUTE_CLASS;
}

static void release_later(void)
{
	int ms = __atomic_load_n(&xg_cpulat_hold_ms, __ATOMIC_RELAXED);

	mod_delayed_work(system_highpri_wq, &cpulat_work, msecs_to_jiffies(ms));
}

static void cpulat_update(struct work_struct *work)
{
	unsigned int target;

	(void)work;
	mutex_lock(&cpulat_lock);
	target = xg_cpulat_target(__atomic_load_n(&awake, __ATOMIC_SEQ_CST),
				  __atomic_load_n(&xg_cpulat_us, __ATOMIC_SEQ_CST));
	if (target != __atomic_load_n(&applied_us, __ATOMIC_SEQ_CST)) {
		xg_cpu_delay(target * 1000);
		__atomic_store_n(&applied_us, target, __ATOMIC_SEQ_CST);
		/* Last park may have seen zero while the first request slept. */
		if (target && !__atomic_load_n(&awake, __ATOMIC_SEQ_CST))
			release_later();
	}
	mutex_unlock(&cpulat_lock);
}

static bool mark_awake(struct intel_engine_cs *engine)
{
	__atomic_fetch_or(&awake, engine_bit(engine), __ATOMIC_SEQ_CST);
	return __atomic_load_n(&xg_cpulat_us, __ATOMIC_SEQ_CST) != 0;
}

void xg_cpulat_unpark(struct intel_engine_cs *engine)
{
	if (counted(engine) && mark_awake(engine))
		cpulat_update(NULL);
}

void xg_cpulat_park(struct intel_engine_cs *engine)
{
	u64 bit = engine_bit(engine);

	if (counted(engine) &&
	    __atomic_fetch_and(&awake, ~bit, __ATOMIC_SEQ_CST) == bit &&
	    __atomic_load_n(&xg_cpulat_us, __ATOMIC_SEQ_CST) &&
	    __atomic_load_n(&applied_us, __ATOMIC_SEQ_CST))
		release_later();
}

void xg_cpulat_set(int us)
{
	__atomic_store_n(&xg_cpulat_us, us, __ATOMIC_SEQ_CST);
	mod_delayed_work(system_highpri_wq, &cpulat_work, 0);
}

void xg_cpulat_stop(void)
{
	__atomic_store_n(&xg_cpulat_us, 0, __ATOMIC_SEQ_CST);
	cpulat_update(NULL);
	cancel_delayed_work_sync(&cpulat_work);
}

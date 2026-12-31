#ifndef XG_LINUX_SCHED_H
#define XG_LINUX_SCHED_H
#include_next <linux/sched.h>

/* Wall-clock adjustments must not change i915 polling deadlines. */
#define local_clock() ((uint64_t)ktime_get_ns())
#endif

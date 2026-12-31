/* XeGfx: LinuxKPI's pm_runtime.h. This port has no runtime power management: the GPU has power whenever i915 runs, so the
 * two questions i915 asks before it touches the hardware always get a yes. FreeBSD's header answered -EINVAL from
 * 863fe7ae5152 (10 October 2026) to d2145e9b9644 (20 October 2026). i915 then sends the GuC no TLB invalidation after a
 * change of the GGTT, and the GuC stops with an exception when an address is used again (issue 42). */
#include_next <linux/pm_runtime.h>
#ifndef _XG_PM_RUNTIME_H_
#define _XG_PM_RUNTIME_H_
#define pm_runtime_get_if_active(...) (1)
#define pm_runtime_get_if_in_use(dev) (1)
#endif

/* XeGfx: xkpi/src/i915/xg_i915_wa.c, for the i915 side */
#ifndef _XG_I915_WA_H_
#define _XG_I915_WA_H_
struct intel_gt;
struct intel_engine_cs;
void xg_i915_wa_init(struct intel_gt *gt);
void xg_i915_wa_start(struct intel_gt *gt);
void xg_i915_wa_stop(struct intel_gt *gt);
void xg_i915_wa_after_reset(struct intel_engine_cs *engine);
#endif

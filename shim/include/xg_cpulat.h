// SPDX-License-Identifier: MIT
#ifndef XG_CPULAT_H
#define XG_CPULAT_H

static inline unsigned int xg_cpulat_target(unsigned long long mask, unsigned int us)
{
	return mask ? us : 0;
}

#ifdef __cplusplus
extern "C" {
#endif
struct intel_engine_cs;
extern int xg_cpulat_us;
extern int xg_cpulat_hold_ms;
void xg_cpulat_unpark(struct intel_engine_cs *engine);
void xg_cpulat_park(struct intel_engine_cs *engine);
void xg_cpulat_set(int us);
void xg_cpulat_stop(void);
void xg_cpu_delay(uint32_t ns);
#ifdef __cplusplus
}
#endif
#endif

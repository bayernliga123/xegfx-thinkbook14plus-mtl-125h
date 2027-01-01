/* The part of xg_i915_pm_resume() that decides what the GSC worker does after a sleep, compiled from the overlay. */
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint32_t u32;
typedef int intel_wakeref_t, irqlock;
#define BIT(n) (1u << (n))
#define READ_ONCE(x) (x)
#define ALL_ENGINES ~0u
#define GUC_STATUS 1
#define MTL_GSC_HECI2_BASE 0
#define HECI_H_CSR(base) 2
#define HECI_H_CSR_IE BIT(0)
#define HECI_H_CSR_IS BIT(1)
#define HECI_H_CSR_IG BIT(2)
#define HECI_H_CSR_RST BIT(4)
#define GSC_ACTION_FW_LOAD BIT(0)
#define GSC_ACTION_SW_PROXY BIT(1)
#define XG_GSC_ACTION_HUC_AUTH BIT(2)
struct intel_uncore { int *rpm; u32 csr, guc; };
struct intel_gsc_uc { struct { void *component; } proxy; void *wq; int work; u32 gsc_work_actions; };
struct intel_gt { struct intel_uncore *uncore; struct { struct intel_gsc_uc gsc; } uc; irqlock *irq_lock; };
struct pci_dev { int x; };
struct drm_i915_private { int runtime_pm; struct intel_gt *gt[2], *media_gt; void *pxp; };
struct xg_i915_pm_resume_info { int gts; u32 wedged_mask, reloaded_mask, guc_status[2]; };
static struct drm_i915_private dev;
static bool fw_done; static int loads, queued, resets;
static struct drm_i915_private *xg_i915_find(struct pci_dev **p) { *p = NULL; return &dev; }
#define for_each_gt(g, d, id) for ((id) = 0; (id) < 2; (id)++) if (((g) = (d)->gt[id]) == NULL) {} else
#define with_intel_runtime_pm(p, wf) for ((wf) = 1; (wf); (wf) = 0)
static int intel_runtime_pm_get(int *p) { (void)p; return 1; }
static void intel_runtime_pm_put(int *p, int w) { (void)p; (void)w; }
static int intel_gt_is_wedged(struct intel_gt *g) { (void)g; return 0; }
static u32 intel_uncore_read(struct intel_uncore *u, int reg) { return reg == GUC_STATUS ? u->guc : u->csr; }
/* as the hardware: writing 1 to the status bit clears it, writing 0 leaves it (intel_gsc_proxy_request_handler() relies on that) */
static void intel_uncore_rmw(struct intel_uncore *u, int reg, u32 clear, u32 set)
{
	const u32 val = (u->csr & ~clear) | set;

	assert(reg == 2);
	u->csr = (val & ~HECI_H_CSR_IS) | (val & HECI_H_CSR_IS ? 0 : u->csr & HECI_H_CSR_IS);
}
static bool intel_uc_uses_guc_submission(void *uc) { (void)uc; return true; }
static bool xg_pm_guc_needs_reload(u32 st, int wedged) { return !wedged && st != 0xf0u; }
static void intel_gt_handle_error(struct intel_gt *g, u32 e, int f, const char *why) { (void)e; (void)f; (void)why; resets++; g->uncore->guc = 0xf0u; }
static bool intel_gsc_uc_fw_init_done(struct intel_gsc_uc *g) { (void)g; return fw_done; }
static void intel_gsc_uc_load_start(struct intel_gsc_uc *g) { (void)g; loads++; }
static void spin_lock_irq(irqlock *l) { assert(!*l); *l = 1; }
static void spin_unlock_irq(irqlock *l) { assert(*l); *l = 0; }
static void queue_work(void *wq, int *work) { assert(wq); (void)work; queued++; }
static void xg_i915_tlb_wake(void *d) { (void)d; }
static void xg_i915_userptr_watch(int on) { (void)on; }
static void intel_pxp_resume_complete(void *p) { (void)p; }
static void pci_dev_put(struct pci_dev *p) { (void)p; }
#define printf(...) ((void)0)
/* the check of the workaround registers starts again at the end of a wake; test_xg_wa.sh has its own test */
#define to_gt(i915) ((void *)(i915))
static void xg_i915_wa_start(void *gt) { (void)gt; }
#include "gsc_wake.inc"
#undef printf

static u32 wake(bool survived, bool guc_lost, bool bound, bool asked)
{
	static struct intel_uncore u[2]; static struct intel_gt gt[2]; static irqlock lock; static int rpm; int wq;

	memset(gt, 0, sizeof(gt)); loads = queued = resets = 0; fw_done = survived;
	for (int i = 0; i < 2; i++) { u[i] = (struct intel_uncore){ .rpm = &rpm, .guc = 0xf0u }; gt[i].uncore = &u[i]; gt[i].irq_lock = &lock; dev.gt[i] = &gt[i]; }
	if (guc_lost) u[1].guc = 0x20u;
	u[1].csr = asked ? HECI_H_CSR_IS : 0; dev.media_gt = &gt[1];
	gt[1].uc.gsc.wq = &wq; gt[1].uc.gsc.proxy.component = bound ? &wq : NULL;
	assert(xg_i915_pm_resume(NULL) == 0 && !lock && resets == guc_lost);
	assert(!bound || (u[1].csr & HECI_H_CSR_IE));	/* later requests come as interrupts */
	assert(queued == (gt[1].uc.gsc.gsc_work_actions != 0));
	return gt[1].uc.gsc.gsc_work_actions;
}

int main(void)
{
	assert(wake(true, true, true, false) == XG_GSC_ACTION_HUC_AUTH && loads == 1);	/* load_start itself skips a GSC that is loaded */
	assert(wake(true, true, true, true) == (XG_GSC_ACTION_HUC_AUTH | GSC_ACTION_SW_PROXY));
	assert(wake(true, false, true, true) == GSC_ACTION_SW_PROXY && loads == 0);
	assert(wake(true, false, true, false) == 0);	/* the case behind the message after every sleep */
	assert(wake(true, false, false, true) == 0);
	assert(wake(false, true, true, true) == 0 && loads == 1);	/* a new load asks for the proxy itself */
	puts("PASS: after a sleep the GSC is asked only when it has a request");
	return 0;
}

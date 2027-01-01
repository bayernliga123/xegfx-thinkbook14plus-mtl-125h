/* XeGfx: what stages 4 and 5 ask i915 after its attach (xkpi/src/i915/xg_i915_exec.c). Plain C types only, so
 * the kext side can include it.
 * <wtl> project: xegfx | author: watchthelight </wtl> */
#ifndef _XG_I915_H_
#define _XG_I915_H_
#ifdef __cplusplus
extern "C" {
#endif

#define XG_I915_MAX_ENGINES	16

/* Stage 4 probes one GT at a time. Count only interrupts routed to that GT. */
extern struct intel_gt *xg_init_gt;
extern unsigned int xg_init_cs_irqs, xg_init_ct_events;
void xg_gt_finish_defaults(struct intel_gt *gt, int err);

struct xg_i915_state {
	int		gts;		/* GTs i915 brought up (MTL/ARL: primary and media) */
	unsigned int	media_off;
	int		wedged;		/* bit n: GT n is wedged, so probe "passed" but nothing will run */
	int		guc_status;	/* enum intel_uc_fw_status of GT 0; 10 is RUNNING */
	int		huc_status;
	int		gsc_status;
	int		guc_submission;	/* 1 when requests go through the GuC */
	unsigned int	guc_ver;	/* major << 16 | minor << 8 | patch of the loaded image */
	int		engines;	/* uabi engines */
	int		render_minor;	/* -1 without a render node */
};

#define XG_GSC_ACTION_HUC_AUTH (1u << 2) /* after GSC_ACTION_SW_PROXY */

struct xg_i915_gsc_state {
	int gsc_fw_status, huc_fw_status;
	unsigned int gsc_release[4], gsc_compat_major, gsc_compat_minor, gsc_svn;
	int proxy_bound, proxy_ready;
	unsigned int heci1_fwsts1, heci1_fwsts5, heci2_h_csr;
	int huc_auth_status, pxp_status;
};
int xg_i915_gsc_state(struct xg_i915_gsc_state *gs, int wake_mmio);

struct xg_i915_exec {
	int		engines;
	int		done;		/* requests that completed inside the timeout */
	char		name[XG_I915_MAX_ENGINES][16];
	long long	ns[XG_I915_MAX_ENGINES];	/* add to completion */
	int		err[XG_I915_MAX_ENGINES];	/* 0, or the negative errno of create or wait */
};

struct xg_i915_store {
	int		engines;	/* engines tried (i915 says they can store a dword) */
	int		ok;		/* engines whose write the CPU read back */
	char		name[XG_I915_MAX_ENGINES][16];
	unsigned int	want[XG_I915_MAX_ENGINES];
	unsigned int	got[XG_I915_MAX_ENGINES];
	int		err[XG_I915_MAX_ENGINES];
};

/* all return 0 with the report filled, or -ENODEV when no i915 device is bound */
int xg_i915_state(struct xg_i915_state *st);
/* I-116 A/B: 1 keeps every GT awake (wakeref), 2 also holds forcewake on all domains; the GT count, or -ENODEV */
int xg_i915_gtawake(int level);
/* one kernel-context request per uabi engine, each waited for at most timeout_ms; sleeps */
int xg_i915_exec(struct xg_i915_exec *ex, int timeout_ms);
/* install the GEM map ioctls ('N' 0x40/0x41, NullMoth's Darwin libdrm ABI) on the DRM nodes */
void xg_i915_map_init(void);
/* every engine writes a value into its own status page with MI_STORE_DWORD_IMM through the GGTT; the CPU reads it */
int xg_i915_store(struct xg_i915_store *sd, int timeout_ms);
/* keep i915 off the GGTT range the boot surface scans out of (Hybrid, display disabled); 0 or a negative errno */
int xg_i915_reserve_hdmi(void);
int xg_i915_reserve_bootfb(unsigned long long offset, unsigned long long size);
/* GT clock floor in MHz and the actual clock; both -ENODEV without an i915 device or RPS, else 0 or -errno */
int xg_i915_gt_freq(unsigned int *min, unsigned int *act);
int xg_i915_gt_set_min(unsigned int mhz);	/* 0 = driver default; clamped to RPn..max */
int xg_i915_gt_get_boost(unsigned int *mhz);
int xg_i915_gt_set_boost(unsigned int mhz);	/* 0 = driver default (RP0); clamped to RPn..RP0 */
int xg_i915_gt_get_max(unsigned int *mhz);
int xg_i915_gt_set_max(unsigned int mhz);	/* 0 = driver default (RP0); clamped to min..RP0 */

struct xg_i915_pm_suspend_info {
	unsigned int	prev_min_mhz;
	int		min_err;
	int		idle_err;
	unsigned long	shrunk_pages;
};

struct xg_i915_pm_resume_info {
	int		gts;
	unsigned int	wedged_mask;
	unsigned int	reloaded_mask;
	unsigned int	guc_status[2];
};

/* System Sleep/Wake quiesce and GT/GuC health check (r57) */
int xg_pxp_disabled(void);
int xg_i915_pm_suspend_prepare(void);
int xg_i915_pm_suspend(struct xg_i915_pm_suspend_info *info);
int xg_i915_pm_resume(struct xg_i915_pm_resume_info *info);
unsigned long long xg_i915_userptr_reclaimed_pages(void);
void xg_i915_tlb_diag(char *buf, unsigned long len);	/* xg_tlb.h: pages that wait for a TLB invalidation */
void xg_i915_userptr_diag(char *buf, unsigned long len);	/* i915_gem_userptr.c: wired memory of programs, idle, given back */
extern int xg_i915_reclaim;
extern int xg_i915_reset_wa;	/* xg_i915_wa.c: 0 off, 1 log workarounds lost in a reset by the GuC, 2 write them back too */
int xg_i915_wa_check(char *buf, unsigned long len);	/* the same comparison now, nothing is written; 0 or -errno */

#ifdef __cplusplus
}
#endif
#endif

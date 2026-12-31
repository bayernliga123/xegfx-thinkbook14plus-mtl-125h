/*
 * xeflip_core.h -- zero-copy scan-out on the Intel panel for XeGfxAccel (NMX_XEGFX), the hardware half.
 *
 * Today every frame WindowServer composites on the GPU is copied by the CPU into the boot framebuffer (22.5 MiB at
 * 3072x1920), because upstream's zero-copy flip is an NVIDIA display-engine call. The Intel display engine reads the
 * panel through PLANE_SURF, a GGTT address, so it can scan the composited surface directly: map the surface's pages
 * into a GGTT slot once, then point PLANE_SURF at the slot. The write latches at the next vblank (no tearing), so a
 * frame costs one register write. The same two moves XgFbMove makes once at boot (fbreloc_core.h).
 *
 * Slots: XF_SLOTS ranges of 24 MiB, placed by xf_place() in ranges that read all one entry (see there); before that
 * at XF_SLOT_BASE, between XgFbMove's targets 0x40000000 and 0x80000000. i915 places
 * its GGTT objects at the bottom (bottom-up) and just under GUC_GGTT_TOP (PIN_HIGH), and clears every hole to its
 * scratch entry at init, so a slot must read all-scratch before its first use; after that every entry must be scratch
 * or what we wrote, or the slot is abandoned. Entries: present + PAT index 2 (uncached), what i915 gives scanout on MTL.
 *
 * Shared by the accelerator glue (xeflip_glue.inc, kernel) and the host test (test_xeflip.py through xf_test_dll.c).
 * Register offsets as fbreloc_core.h and NMIntelFB (display 14, pipe stride 0x1000).
 */
#ifndef XEFLIP_CORE_H
#define XEFLIP_CORE_H

#include "xeflip_vtotal.h"

typedef unsigned long long xf_u64;
typedef unsigned int xf_u32;
typedef unsigned char xf_u8;

#define XF_SLOTS		8
#define XF_SLOT_BASE		0x50000000u
#define XF_SLOT_STRIDE		0x01800000u		/* 24 MiB; display wants 256 KiB alignment for linear */
#define XF_SLOT_PAGES		(XF_SLOT_STRIDE >> 12)
#define XF_GSM			0x800000u		/* GGTT entries at BAR0 + 8 MiB, 8 bytes each */
#define XF_PTE_FLAGS		(1ull | (1ull << 53))	/* present, PAT index 2 */
#define XF_PTE_ADDR		0x00003ffffffff000ull	/* address bits of an entry */
/* bits that are zero in every entry i915 or the firmware writes (2-11, 46-51, 54-63; 52-53 are the PAT index). The
 * GGTT outside i915's objects holds stale memory in this boot (2026-11-03, ggtt-peek.py: random 64-bit values from
 * 0x81680000 up), which passes this test with odds of about 2^-27 per entry. */
#define XF_PTE_MBZ		0xffcfc00000000ffcull
static inline int xf_pte_real(xf_u64 v) { return (v & 1) && !(v & XF_PTE_MBZ); }

#define XF_TRANS_VTOTAL(p)	(0x6000cu + (xf_u32)(p) * 0x1000u)	/* bits 29:16 = VTOTAL-1, bits 13:0 = VACTIVE-1 */
#define XF_TRANSCONF(p)		(0x70008u + (xf_u32)(p) * 0x1000u)
#define XF_FRMCOUNT(p)		(0x70040u + (xf_u32)(p) * 0x1000u)
#define XF_PLANE_CTL(p)		(0x70180u + (xf_u32)(p) * 0x1000u)
#define XF_PLANE_STRIDE(p)	(0x70188u + (xf_u32)(p) * 0x1000u)
#define XF_PLANE_SIZE(p)	(0x70190u + (xf_u32)(p) * 0x1000u)
#define XF_PLANE_SURF(p)	(0x7019cu + (xf_u32)(p) * 0x1000u)
#define XF_PLANE_SURFLIVE(p)	(0x701acu + (xf_u32)(p) * 0x1000u)
#define XF_PIPEDSL(p)		(0x70000u + (xf_u32)(p) * 0x1000u)	/* display scan line counter (bit 19:0 = current line) */
#define XF_GFX_FLSH_CNTL	0x101008u		/* GGTT TLB invalidate */
#define XF_GUC_TLB_INV		0xcee8u			/* GuC is on: its TLB too, as the accelerator's fb_pat does */

/* why a frame is not flipped (the glue counts these) */
enum {
	XF_OK = 0,
	XF_NO_PIPE = -1,	/* no enabled pipe shows a plane of this size */
	XF_PLANE_FMT = -2,	/* the plane is not linear XRGB8888 */
	XF_PITCH = -3,		/* the surface's row pitch is not the plane's stride */
	XF_NO_SLOT = -4,	/* every slot is dead or the one on screen */
	XF_SLOT_BUSY = -5,	/* the slot's range holds entries that are neither scratch nor ours: abandoned */
	XF_TOO_BIG = -6,	/* more pages than a slot holds */
	XF_NO_LATCH = -7,	/* the panel did not take the slot; the boot surface was put back */
};

struct xf_slot {
	xf_u64 key;		/* the surface's identity (the glue uses its memory descriptor); 0 = unmapped */
	xf_u64 lru;
	xf_u32 pages;		/* entries we wrote last time */
	int state;		/* 0 never checked, 1 usable, 2 abandoned */
	xf_u64 clear;		/* what an entry we no longer use goes back to: scratch, or 0 in a range of stale data */
};

struct xf {
	volatile xf_u8 *bar;
	xf_u64 (*pte)[XF_SLOT_PAGES];	/* XF_SLOTS rows: what we wrote into each slot */
	xf_u64 scratch;			/* i915's scratch entry, read from the first slot range checked */
	int scratch_known;
	int pipe;
	xf_u32 boot;			/* the boot framebuffer's GGTT address (PLANE_SURF before the first flip) */
	xf_u32 front;			/* what PLANE_SURF shows now: boot or a slot */
	xf_u32 pending;			/* most recent address written to PLANE_SURF (may not have latched yet) */
	xf_u32 written;			/* the last address xf_show_ex wrote, taken or not; 0 before the first */
	xf_u64 tick;
	struct xf_slot s[XF_SLOTS];
	xf_u32 base[XF_SLOTS];		/* GGTT address of each slot once xf_place() ran; 0 = no usable range */
	int placed;
};

/* the kernel sleeps here (IOSleep), the host test advances its fake panel */
#ifndef XF_PAUSE_PIPE_BUDGET
#ifndef XF_PAUSE_PIPE
#ifndef XF_PAUSE
#define XF_PAUSE(x) do { (void)(x); } while (0)
#endif
#define XF_PAUSE_PIPE(bar, pipe, x) XF_PAUSE(x)
#endif
#define XF_PAUSE_PIPE_BUDGET(bar, pipe, x, t0) do { (void)(t0); XF_PAUSE_PIPE((bar), (pipe), (x)); } while (0)
#endif
#ifndef XF_SHOW_CLOCK_START
#define XF_SHOW_CLOCK_START() (0ull)
#endif
#ifndef XF_SHOW_SHOULD_ABORT
#define XF_SHOW_SHOULD_ABORT(t0, n) ((void)(t0), (void)(n), 0)
#endif
static void (*xf_poll_hook)(volatile xf_u8 *bar);

static inline xf_u32 xf_rd(volatile xf_u8 *bar, xf_u32 off) { return *(volatile xf_u32 *)(bar + off); }
static inline void xf_wr(volatile xf_u8 *bar, xf_u32 off, xf_u32 v) { *(volatile xf_u32 *)(bar + off) = v; }
static inline volatile xf_u64 *xf_gtt(volatile xf_u8 *bar) { return (volatile xf_u64 *)(bar + XF_GSM); }
static inline int xf_mmio_dead(xf_u32 v) { return v == 0xffffffffu; }
static inline int xf_pipe_on(volatile xf_u8 *bar, int pipe)
{
	xf_u32 tc;
	if (!bar || pipe < 0 || pipe >= 4)
		return 0;
	tc = xf_rd(bar, XF_TRANSCONF(pipe));
	return !xf_mmio_dead(tc) && (tc & 0x80000000u) != 0u;
}
#define XF_FRAME_US_MIN           4000u   /* 250 Hz ceiling */
#define XF_FRAME_US_MAX           41667u  /* 24 Hz floor */
#define XF_FRAME_US_FALLBACK_EDP  11111u  /* 90 Hz default for Pipe A eDP */
#define XF_FRAME_US_FALLBACK_HDMI 16667u  /* 60 Hz default for HDMI */

static inline xf_u32 xf_clamp_frame_us(xf_u32 us, xf_u32 fallbackUs)
{
	if (us == 0u)
		return fallbackUs;
	if (us < XF_FRAME_US_MIN)
		return XF_FRAME_US_MIN;
	if (us > XF_FRAME_US_MAX)
		return XF_FRAME_US_MAX;
	return us;
}

/* Overflow-safe 64-bit flipWaitUs -> T_vbl_us conversion with explicit property-presence flag
 * so a valid 25 Hz mode (flipWaitUs == 50000 us) never collides with the absent-property sentinel. */
static inline xf_u32 xf_frame_us_from_flip_wait_ex(int hasProp, xf_u64 flipWaitUs, xf_u32 fallbackUs)
{
	xf_u64 raw;
	if (!hasProp || flipWaitUs == 0ull)
		return fallbackUs;
	if (flipWaitUs <= ((xf_u64)XF_FRAME_US_MIN * 5ull) / 4ull)
		return XF_FRAME_US_MIN;
	if (flipWaitUs >= ((xf_u64)XF_FRAME_US_MAX * 5ull) / 4ull)
		return XF_FRAME_US_MAX;
	raw = (flipWaitUs * 4ull) / 5ull;
	if (raw < (xf_u64)XF_FRAME_US_MIN)
		return XF_FRAME_US_MIN;
	if (raw > (xf_u64)XF_FRAME_US_MAX)
		return XF_FRAME_US_MAX;
	return (xf_u32)raw;
}

static inline xf_u32 xf_frame_us_from_flip_wait(xf_u64 flipWaitUs, xf_u32 fallbackUs)
{
	if (flipWaitUs == 0ull || flipWaitUs == 50000ull)
		return fallbackUs;
	return xf_frame_us_from_flip_wait_ex(1, flipWaitUs, fallbackUs);
}

/* The refresh period as the panel runs, from its frame counter at two latches XF_RATE_FRAMES or more apart. For a panel
 * whose framebuffer could not say its rate (NVRMFlipWaitUs). A pause longer than the window (sleep, idle) starts anew. */
#define XF_RATE_FRAMES 32u
struct xf_rate { xf_u64 ns; xf_u32 fc, us; };
static inline void xf_rate_latch(struct xf_rate *r, xf_u64 nowNs, xf_u32 fc)
{
	const xf_u32 n = fc - r->fc;

	if (r->ns && n < XF_RATE_FRAMES)
		return;
	if (r->ns && n <= 4u * XF_RATE_FRAMES && nowNs > r->ns) {
		const xf_u64 us = (nowNs - r->ns) / 1000ull / n;
		if (us >= XF_FRAME_US_MIN - XF_FRAME_US_MIN / 100u && us <= XF_FRAME_US_MAX + XF_FRAME_US_MAX / 100u)
			__atomic_store_n(&r->us, xf_clamp_frame_us((xf_u32)us, 0u), __ATOMIC_RELEASE);
	}
	r->ns = nowNs;
	r->fc = fc;
}

static inline xf_u32 xf_vtotal_from_reg(xf_u32 vh, xf_u32 rawVtotalReg)
{
	if (xf_mmio_dead(rawVtotalReg))
		return vh + 72u;
	return xf_checked_vtotal(vh, ((rawVtotalReg >> 16) & XF_VTOTAL_MASK) + 1u);
}

/* Match PanelRate::blankStart only for a fixed VRR frame. */
static inline xf_u32 xf_blank_start(volatile xf_u8 *bar, int pipe, xf_u32 vh, xf_u32 vt)
{
	const xf_u32 base = 0x60420u + (xf_u32)pipe * 0x1000u;
	const xf_u32 ctl = xf_rd(bar, base), guard = ctl & 0xffffu;
	if (!(ctl & 0x80000000u) || !guard || vt <= vh || guard >= vt - vh)
		return vh;
	if (xf_rd(bar, base + 4) != vt - 1 || xf_rd(bar, base + 0x14) != vt - 1 ||
	    xf_rd(bar, base + 0x18) != vt - 1) /* VMAX, VMIN, FLIPLINE */
		return vh;
	return vt - guard;
}

/*
 * Pure integer adaptive-Hz VBlank latch wait planner (zero float/SSE):
 *   returns 1 -> yield CPU via microsecond deadline sleep (*usOut us)
 *   returns 0 -> short busy-wait IODelay(*usOut us) only near the VBlank latch edge
 *   returns 2 -> fallback IOSleep(1) when plane height is invalid and n >= 20
 * Uses live T_vbl_us (clamped [4000, 41667] us) and live VTOTAL (fallback vh + 72)
 * with adaptive guard = clamp(T_vbl_us / 10, 850, 1150) us so xfAsyncRun wakes cleanly
 * before hardware VBlank across 24..240 Hz (60, 75, 90, 120, 144 Hz, DRRS, mode switch).
 */
static inline int xf_latch_pause_plan_ex(xf_u32 vh, xf_u32 ln, xf_u32 n,
                                         xf_u32 frameUs, xf_u32 vtot, xf_u32 *usOut)
{
	const xf_u32 T = xf_clamp_frame_us(frameUs, XF_FRAME_US_FALLBACK_EDP);
	if (vh > 400u && ln < vh) {
		const xf_u32 vt = xf_checked_vtotal(vh, vtot);
		const xf_u32 d = vh - ln;
		const xf_u32 us = (xf_u32)(((xf_u64)d * (xf_u64)T) / (xf_u64)vt);
		xf_u32 guard = T / 10u;
		if (guard < 850u) guard = 850u;
		if (guard > 1150u) guard = 1150u;
		if (us >= guard + 250u) {
			xf_u32 sleepUs = us - guard;
			const xf_u32 maxSleep = (T > guard) ? (T - guard) : 10000u;
			const xf_u32 capSleep = (maxSleep > 10000u) ? maxSleep : 10000u;
			if (sleepUs > capSleep) sleepUs = capSleep;
			if (usOut) *usOut = sleepUs;
			return 1;
		}
		if (usOut) *usOut = (us >= 250u) ? 40u : 10u;
		return 0;
	}
	if (vh > 400u && ln >= vh && ln < vh + 8u) {
		if (usOut) *usOut = 10u;
		return 0;
	}
	if (vh > 400u && ln >= vh + 8u) {
		/* Already past VBlank latch point: yield CPU past VBlank tail instead of spinning. */
		xf_u32 tailUs = T >> 4;
		if (tailUs > 500u) tailUs = 500u;
		if (tailUs < 100u) tailUs = 100u;
		if (usOut) *usOut = tailUs;
		return 1;
	}
	if (n < 20u) {
		if (usOut) *usOut = 30u;
		return 0;
	}
	if (usOut) *usOut = 1000u;
	return 2;
}
static inline int xf_latch_pause_plan(xf_u32 vh, xf_u32 ln, xf_u32 n, xf_u32 *usOut)
{
	return xf_latch_pause_plan_ex(vh, ln, n, XF_FRAME_US_FALLBACK_EDP, vh + 72u, usOut);
}
static inline xf_u32 xf_slot_addr(const struct xf *x, int i)
{
	return x->placed ? x->base[i] : XF_SLOT_BASE + (xf_u32)i * XF_SLOT_STRIDE;
}
/* the slot whose range starts at addr, or -1 */
static inline int xf_slot_of(const struct xf *x, xf_u32 addr)
{
	int i;

	for (i = 0; i < XF_SLOTS; i++)
		if (xf_slot_addr(x, i) == addr && (!x->placed || x->base[i]))
			return i;
	return -1;
}

/* Head 4 is wired to Pipe A. A scaled 1080p panel surface must never
 * claim Pipe B just because its size and pitch match the external plane. */
static int xf_pipe_find(volatile xf_u8 *bar, xf_u32 w, xf_u32 h, xf_u32 pitch)
{
	const int p = 0;
	xf_u32 tc, ctl, size, stride;
	if (!bar)
		return XF_NO_PIPE;
	tc = xf_rd(bar, XF_TRANSCONF(p));
	ctl = xf_rd(bar, XF_PLANE_CTL(p));
	size = xf_rd(bar, XF_PLANE_SIZE(p));
	stride = xf_rd(bar, XF_PLANE_STRIDE(p));
	if (xf_mmio_dead(tc) || xf_mmio_dead(ctl) || xf_mmio_dead(size) || xf_mmio_dead(stride))
		return XF_NO_PIPE;
	if (!(tc & 0x80000000u) || !(ctl & 0x80000000u) ||
	    (size & 0xffffu) + 1 != w || ((size >> 16) & 0xffffu) + 1 != h)
		return XF_NO_PIPE;
	if (((ctl >> 23) & 0x1fu) != 8 || ((ctl >> 10) & 0x7u) != 0)
		return XF_PLANE_FMT;
	if ((stride & 0xfffu) * 64u != pitch)
		return XF_PITCH;
	return p;
}

/* the slot already holding this surface, or -1 */
static int xf_lookup(struct xf *x, xf_u64 key)
{
	int i;

	for (i = 0; i < XF_SLOTS; i++)
		if (key && x->s[i].key == key && x->s[i].state == 1) {
			x->s[i].lru = ++x->tick;
			return i;
		}
	return -1;
}

/* a slot for a new surface: never on screen, never in-flight in async worker, never abandoned; the LRU */
static int xf_pick_ex(struct xf *x, int skip1, int skip2)
{
	int i, best = -1;

	for (i = 0; i < XF_SLOTS; i++) {
		xf_u32 addr = xf_slot_addr(x, i);
		if (i == skip1 || i == skip2 || x->s[i].state == 2 || addr == 0u || addr == x->front || addr == x->pending)
			continue;
		if (best < 0 || x->s[i].lru < x->s[best].lru)
			best = i;
	}
	return best;
}
static int xf_pick(struct xf *x)
{
	return xf_pick_ex(x, -1, -1);
}

static void xf_tlb_flush(volatile xf_u8 *bar)
{
	/* GFX_FLSH_CNTL: posting read ensures GTT write is visible to the display engine before PLANE_SURF is written.
	 * XF_GUC_TLB_INV: fire-and-forget write (no readback) — GuC processes it asynchronously.
	 * Previously a posting read on GFX_FLSH_CNTL + a synchronous GuC TLB wait could stall the IRQ thread
	 * for up to 35 ms when GuC was busy (debug.xegfx_spin max_us 35163, 21 long spins observed).
	 * The GuC invalidation is still issued so stale GGTT entries are not served; we just do not spin waiting
	 * for its acknowledgement here — the display engine's own fetch coherency is guaranteed by GFX_FLSH_CNTL. */
	xf_wr(bar, XF_GFX_FLSH_CNTL, 1);
	(void)xf_rd(bar, XF_GFX_FLSH_CNTL);	/* posting read: stall until GGTT write drains to the display engine */
	xf_wr(bar, XF_GUC_TLB_INV, 1);		/* non-blocking: no readback, GuC ACKs asynchronously */
}

/*
 * Fill phys[start_page .. start_page + n - 1] from one contiguous physical segment [seg_pa, seg_pa + seg_len).
 * Returns 1 with *out_count = n (>= 1) on valid page-aligned segment, or 0 with *out_count = 0 on invalid input.
 */
static inline int xf_fill_phys_run(xf_u64 *phys, xf_u32 total_pages, xf_u32 start_page,
				   xf_u64 seg_pa, xf_u64 seg_len, xf_u32 *out_count)
{
	xf_u64 n64;
	xf_u32 rem, n, j;

	if (!phys || start_page >= total_pages || !seg_pa || (seg_pa & 0xfffu) != 0u ||
	    seg_len < 4096u || seg_pa > (~(xf_u64)0) - seg_len) {
		if (out_count)
			*out_count = 0u;
		return 0;
	}
	n64 = seg_len >> 12;
	rem = total_pages - start_page;
	n = (n64 > (xf_u64)rem) ? rem : (xf_u32)n64;
	for (j = 0u; j < n; j++)
		phys[start_page + j] = seg_pa + ((xf_u64)j << 12);
	if (out_count)
		*out_count = n;
	return 1;
}

/*
 * Point slot i at the n pages in phys[] (4 KiB aligned physical addresses) for surface key. The slot's range is checked
 * first: all one entry the first time (i915's scratch), afterwards each entry scratch or what we wrote. Entries past n
 * that we wrote before go back to scratch.
 */
static int xf_map(struct xf *x, int i, xf_u64 key, const xf_u64 *phys, xf_u32 n)
{
	volatile xf_u64 *g = xf_gtt(x->bar) + (xf_slot_addr(x, i) >> 12);
	struct xf_slot *sl = &x->s[i];
	xf_u64 *mine = x->pte[i];
	xf_u32 j;

	if (n > XF_SLOT_PAGES)
		return XF_TOO_BIG;
	if (sl->state == 0) {
		xf_u64 first = g[0];
		int uniform = 1;
		for (j = 1; j < XF_SLOT_PAGES && uniform; j++)
			if (g[j] != first)
				uniform = 0;
		if (uniform && (!x->scratch_known || first == x->scratch)) {
			x->scratch = first;
			x->scratch_known = 1;
			sl->clear = first;
		} else {
			/* stale data: free only when no entry is a real mapping; what is there now counts as ours */
			for (j = 0; j < XF_SLOT_PAGES; j++)
				if (xf_pte_real(g[j])) {
					sl->state = 2;
					return XF_SLOT_BUSY;
				}
			sl->clear = 0;
		}
		for (j = 0; j < XF_SLOT_PAGES; j++)
			mine[j] = g[j];
		sl->pages = 0;
		sl->state = 1;
	}
	for (j = 0; j < XF_SLOT_PAGES; j++)
		if (g[j] != mine[j] && g[j] != sl->clear) {
			sl->state = 2;
			sl->key = 0;
			return XF_SLOT_BUSY;
		}
	for (j = 0; j < n; j++) {
		mine[j] = (phys[j] & XF_PTE_ADDR) | XF_PTE_FLAGS;
		g[j] = mine[j];
	}
	for (; j < sl->pages; j++) {
		mine[j] = sl->clear;
		g[j] = sl->clear;
	}
	(void)g[n ? n - 1 : 0];		/* posting read */
	xf_tlb_flush(x->bar);
	sl->pages = n;
	sl->key = key;
	sl->lru = ++x->tick;
	return XF_OK;
}

/* 1: the panel shows surf and no other flip is on its way: one written and then given up (sleep, stop) is still taken at
 * the next vblank, whatever SURFLIVE says. x->written is our last write; PLANE_SURF also shows a write of somebody else, if
 * it reads back the last address written (not documented, so nothing here depends on it). Not sure means 0: written again. */
static inline int xf_shows(const struct xf *x, xf_u32 surf)
{
	const xf_u32 live = xf_rd(x->bar, XF_PLANE_SURFLIVE(x->pipe));
	const xf_u32 last = xf_rd(x->bar, XF_PLANE_SURF(x->pipe));

	return !xf_mmio_dead(live) && !xf_mmio_dead(last) && (live & ~0xfffu) == surf && (last & ~0xfffu) == surf &&
	       (!x->written || x->written == surf);
}

/* PLANE_SURF := surf (its low flag bits kept); 1 when SURFLIVE shows it after a VBlank (FRMCOUNT != f0).
 * When forceWrite != 0 (first flip after sleep/wake or GGTT re-pin), unconditionally re-programs PLANE_SURF
 * even if SURFLIVE already equals surf so display fetch reloads from the freshly pinned GGTT PTEs. */
static int xf_show_ex(struct xf *x, xf_u32 surf, int forceWrite)
{
	volatile xf_u8 *bar = x ? x->bar : (volatile xf_u8 *)0;
	xf_u32 reg, live, f0, fc, n;
	xf_u64 t0;

	if (!x || !bar || surf == 0u || surf == 0xfffff000u)
		return 0;
	if (!xf_pipe_on(bar, x->pipe))
		return 0;
	live = xf_rd(bar, XF_PLANE_SURFLIVE(x->pipe));
	if (xf_mmio_dead(live))
		return 0;
	if (!forceWrite && xf_shows(x, surf))
		return 1;
	reg = xf_rd(bar, XF_PLANE_SURF(x->pipe));
	f0 = xf_rd(bar, XF_FRMCOUNT(x->pipe));
	if (xf_mmio_dead(reg) || xf_mmio_dead(f0))
		return 0;
	x->written = surf;
	xf_wr(bar, XF_PLANE_SURF(x->pipe), surf | (reg & 0xfffu));
	t0 = XF_SHOW_CLOCK_START();
	for (n = 0; n < 200u; n++) {
		if (xf_poll_hook)
			xf_poll_hook(bar);
		if (!xf_pipe_on(bar, x->pipe))
			return 0;
		live = xf_rd(bar, XF_PLANE_SURFLIVE(x->pipe));
		fc = xf_rd(bar, XF_FRMCOUNT(x->pipe));
		if (xf_mmio_dead(live) || xf_mmio_dead(fc))
			return 0;
		if ((live & ~0xfffu) == surf && fc != f0)
			return 1;
		if (fc - f0 > 3u)
			break;
		if (XF_SHOW_SHOULD_ABORT(t0, n))
			break;
		XF_PAUSE_PIPE_BUDGET(bar, x->pipe, n, t0);
	}
	if (!xf_pipe_on(bar, x->pipe))
		return 0;
	live = xf_rd(bar, XF_PLANE_SURFLIVE(x->pipe));
	fc = xf_rd(bar, XF_FRMCOUNT(x->pipe));
	if (xf_mmio_dead(live) || xf_mmio_dead(fc))
		return 0;
	return (live & ~0xfffu) == surf && fc != f0;
}
static int xf_show(struct xf *x, xf_u32 surf)
{
	return xf_show_ex(x, surf, 0);
}

/* show slot i; if the panel does not take it, the boot surface goes back up */
static int xf_flip_ex(struct xf *x, int i, int forceWrite)
{
	xf_u32 want = xf_slot_addr(x, i);

	if (!x || !x->bar || !want)
		return XF_NO_LATCH;
	if (!xf_pipe_on(x->bar, x->pipe)) {
		if (x->boot) {
			x->front = x->boot;
			x->pending = x->boot;
		}
		return XF_NO_LATCH;
	}
	if (!x->boot) {
		xf_u32 raw = xf_rd(x->bar, XF_PLANE_SURF(x->pipe));
		if (xf_mmio_dead(raw))
			return XF_NO_LATCH;
		x->boot = raw & ~0xfffu;
		if (!x->boot)
			return XF_NO_LATCH;
	}
	if (!forceWrite && x->front == want && (!x->pending || x->pending == want))
		return XF_OK;
	if (xf_show_ex(x, want, forceWrite)) {
		x->front = want;
		x->pending = want;
		x->s[i].lru = ++x->tick;
		return XF_OK;
	}
	if (xf_pipe_on(x->bar, x->pipe))
		(void)xf_show(x, x->boot);
	x->front = x->boot;
	x->pending = x->boot;
	return XF_NO_LATCH;
}
static int xf_flip(struct xf *x, int i)
{
	return xf_flip_ex(x, i, 0);
}

/* back to the boot framebuffer; 1 when the panel took it (or was there) */
static int xf_home(struct xf *x)
{
	xf_u32 raw, live;

	if (!x->boot || !x->bar)
		return 1;
	if (!xf_pipe_on(x->bar, x->pipe))
		return 0;
	raw = xf_rd(x->bar, XF_PLANE_SURFLIVE(x->pipe));
	if (xf_mmio_dead(raw))
		return 0;
	live = raw & ~0xfffu;
	x->front = live;
	if (xf_shows(x, x->boot) && (!x->pending || x->pending == x->boot))
		return 1;
	if (!xf_show(x, x->boot))
		return 0;
	x->front = x->boot;
	x->pending = x->boot;
	return 1;
}

/*
 * Place the slots (2026-11-03: the fixed ranges at 0x50000000 read as in use, all four were abandoned, nothing was
 * flipped). The free ranges are found, not assumed. Every XF_SLOT_STRIDE step from XF_PLACE_LO to XF_PLACE_HI (i915's
 * objects at both ends stay out; the framebuffer has real entries) is free when its entries all read one value -- the
 * value most such ranges hold is i915's scratch -- or when none of them is a real mapping (xf_pte_real): this i915
 * leaves stale memory in the holes. The slots go to the free ranges nearest XF_PLACE_MID, the farthest from both ends.
 * Only while the boot framebuffer is on screen. Returns the slots placed (the rest are abandoned), -1 when a slot is
 * shown. map[64] gets one character per 64 MiB of the 4 GiB GGTT from 64 samples: '.' all scratch, '~' no real entry
 * (stale data), '#' real entries, 's' a slot.
 */
#define XF_HDMI_GGTT_BASE	0x30000000u
#define XF_HDMI_GGTT_SIZE	0x04000000u		/* 64 MiB: 2 x 32 MiB double-buffer slots up to 4K30 */
#define XF_PLACE_LO		0x40000000u
#if XF_PLACE_LO < (XF_HDMI_GGTT_BASE + XF_HDMI_GGTT_SIZE)
#error "XF_PLACE_LO overlaps reserved 64 MiB HDMI GGTT region"
#endif
#define XF_PLACE_HI		0xf0000000u
#define XF_PLACE_MID		0xb8000000u
#define XF_PLACE_MAX		((XF_PLACE_HI - XF_PLACE_LO) / XF_SLOT_STRIDE)
#define XF_MAP_CHUNKS		64
static int xf_place(struct xf *x, char map[XF_MAP_CHUNKS + 1], int *cand_out, int *free_out)
{
	volatile xf_u64 *g = xf_gtt(x->bar);
	xf_u64 val[8];
	int cnt[8], nv = 0, best = -1, nfree = 0, placed = 0, i, k;
	static xf_u64 cval[XF_PLACE_MAX];
	static unsigned char kind[XF_PLACE_MAX];	/* 0 in use, 1 uniform, 2 no real entry */

	if (x->boot && x->front != x->boot)
		return -1;
	for (k = 0; k < (int)XF_PLACE_MAX; k++) {
		xf_u32 first = (XF_PLACE_LO + (xf_u32)k * XF_SLOT_STRIDE) >> 12, j;
		xf_u64 v = g[first];
		int uniform = 1, real = xf_pte_real(v);
		for (j = 1; j < XF_SLOT_PAGES; j++) {
			xf_u64 e = g[first + j];
			if (e != v)
				uniform = 0;
			if (xf_pte_real(e))
				real = 1;
			if (!uniform && real)
				break;
		}
		kind[k] = uniform ? 1 : real ? 0 : 2;
		cval[k] = v;
		if (!uniform)
			continue;
		for (i = 0; i < nv && val[i] != v; i++)
			;
		if (i == nv && nv < 8) {
			val[nv] = v;
			cnt[nv++] = 0;
		}
		if (i < nv)
			cnt[i]++;
	}
	for (i = 0; i < nv; i++)
		if (best < 0 || cnt[i] > cnt[best])
			best = i;
	if (best >= 0) {
		x->scratch = val[best];
		x->scratch_known = 1;
	}
	for (k = 0; k < (int)XF_PLACE_MAX; k++) {
		if (kind[k] == 1 && !(best >= 0 && cval[k] == val[best]) && xf_pte_real(cval[k]))
			kind[k] = 0;		/* one real entry repeated: someone's mapping, not scratch */
		else if (kind[k] == 1 && !(best >= 0 && cval[k] == val[best]))
			kind[k] = 2;
		if (kind[k])
			nfree++;
	}
	for (i = 0; i < XF_SLOTS; i++) {
		x->base[i] = 0;
		x->s[i].key = 0;
		x->s[i].lru = 0;
		x->s[i].pages = 0;
		x->s[i].state = 2;
	}
	/* nearest the middle first: k by distance of its centre from XF_PLACE_MID */
	while (placed < XF_SLOTS) {
		int pick = -1;
		xf_u32 pd = 0;
		for (k = 0; k < (int)XF_PLACE_MAX; k++) {
			xf_u32 c = XF_PLACE_LO + (xf_u32)k * XF_SLOT_STRIDE + XF_SLOT_STRIDE / 2;
			xf_u32 d = c > XF_PLACE_MID ? c - XF_PLACE_MID : XF_PLACE_MID - c;
			if (!kind[k])
				continue;
			for (i = 0; i < placed; i++)
				if (x->base[i] == XF_PLACE_LO + (xf_u32)k * XF_SLOT_STRIDE)
					break;
			if (i < placed)
				continue;
			if (pick < 0 || d < pd) {
				pick = k;
				pd = d;
			}
		}
		if (pick < 0)
			break;
		x->base[placed] = XF_PLACE_LO + (xf_u32)pick * XF_SLOT_STRIDE;
		x->s[placed].state = 0;
		placed++;
	}
	x->placed = 1;
	if (map) {
		for (k = 0; k < XF_MAP_CHUNKS; k++) {
			xf_u32 e0 = (xf_u32)k << 14, j;	/* 64 MiB = 16384 entries */
			xf_u64 v = g[e0];
			int uniform = 1, real = xf_pte_real(v);
			char c;
			for (j = 1; j < 64; j++) {
				xf_u64 e = g[e0 + j * 256u];
				if (e != v)
					uniform = 0;
				if (xf_pte_real(e))
					real = 1;
			}
			c = (uniform && best >= 0 && v == val[best]) ? '.' : real ? '#' : '~';
			for (i = 0; i < placed; i++)
				if ((x->base[i] >> 26) == (xf_u32)k)
					c = 's';
			map[k] = c;
		}
		map[XF_MAP_CHUNKS] = 0;
	}
	if (cand_out)
		*cand_out = (int)XF_PLACE_MAX;
	if (free_out)
		*free_out = nfree;
	return placed;
}

/* forget every slot's surface (the glue releases them); the ranges stay ours */
static void xf_forget(struct xf *x)
{
	int i;

	for (i = 0; i < XF_SLOTS; i++)
		x->s[i].key = 0;
	x->pending = 0;
}

/* Restore our own mapped GGTT entries for slot i back to sl->clear (never touching entries
 * that do not match shadow x->pte[i], and never writing to dead D3 MMIO). Caller must ensure
 * slot i is no longer scanning out on PLANE_SURFLIVE before calling. Returns 1 if any PTE written. */
static inline int xf_clear_slot_ptes(struct xf *x, int i)
{
	volatile xf_u64 *g;
	xf_u64 *mine;
	xf_u32 addr, n, j;
	int cleared = 0;

	if (!x || !x->bar || !x->pte || i < 0 || i >= XF_SLOTS)
		return 0;
	if (x->s[i].state != 1 || x->s[i].pages == 0 || x->s[i].pages > XF_SLOT_PAGES)
		return 0;
	if (x->pipe >= 0 && x->pipe < 4 && xf_mmio_dead(xf_rd(x->bar, XF_TRANSCONF(x->pipe))))
		return 0;
	addr = xf_slot_addr(x, i);
	if (!addr)
		return 0;
	g = xf_gtt(x->bar) + (addr >> 12);
	if (g[0] == ~0ull)
		return 0;
	mine = x->pte[i];
	n = x->s[i].pages;
	for (j = 0; j < n; j++) {
		if (g[j] == mine[j] && g[j] != x->s[i].clear) {
			g[j] = x->s[i].clear;
			mine[j] = x->s[i].clear;
			cleared = 1;
		}
	}
	if (cleared) {
		(void)g[n - 1u];
		xf_tlb_flush(x->bar);
	}
	return cleared;
}

/* Invalidate all GGTT slot metadata across S0ix/D3 sleep-wake or GGTT epoch bump.
 * When dropPlacement == 0 and slots were already placed, preserves base[] so the first
 * post-wake xf_map() re-verifies only one slot (~3 ms) instead of scanning 700k PTEs (~430 ms).
 * Caller must release surface descriptors/maps first under lock. */
static inline void xf_invalidate_ggtt(struct xf *x, int dropPlacement)
{
	int i;

	if (!x)
		return;
	for (i = 0; i < XF_SLOTS; i++) {
		x->s[i].key = 0;
		x->s[i].lru = 0;
		x->s[i].pages = 0;
		x->s[i].clear = 0;
		if (dropPlacement) {
			x->base[i] = 0;
			x->s[i].state = 0;
		} else {
			x->s[i].state = (x->placed && x->base[i] == 0u) ? 2 : 0;
		}
	}
	x->scratch = 0;
	x->scratch_known = 0;
	x->boot = 0;
	x->front = 0;
	x->pending = 0;
	if (dropPlacement)
		x->placed = 0;
}

/* O(1) self-healing BAR0 GGTT check on slot cache hit: compares first, middle, and last PTE
 * against shadow x->pte[i]. Catches silent S0ix/D3/GPU-reset wipes before PLANE_SURF can ever
 * point at black scratch memory. */
static inline int xf_slot_pte_intact(const struct xf *x, int i)
{
	volatile xf_u64 *g;
	const xf_u64 *mine;
	xf_u32 n, addr;
	xf_u64 g0, gm, gl;

	if (!x || !x->bar || !x->pte || i < 0 || i >= XF_SLOTS)
		return 0;
	if (x->s[i].state != 1 || x->s[i].pages == 0 || x->s[i].pages > XF_SLOT_PAGES)
		return 0;
	addr = xf_slot_addr(x, i);
	if (!addr)
		return 0;
	g = xf_gtt(x->bar) + (addr >> 12);
	mine = x->pte[i];
	n = x->s[i].pages;
	g0 = g[0];
	gm = g[n >> 1];
	gl = g[n - 1u];
	if (g0 == ~0ull || gm == ~0ull || gl == ~0ull)
		return 0;
	return (g0 == mine[0] && gm == mine[n >> 1] && gl == mine[n - 1u]) ? 1 : 0;
}

#endif

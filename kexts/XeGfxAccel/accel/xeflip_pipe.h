/*
 * xeflip_pipe.h -- Pure-integer C11/C++17 state machine for tear-free multi-buffer
 * pipelined 90 Hz flip (XeGfxAccel 0.9.12).
 *
 * Guarantees by construction:
 *   1. Zero live frontbuffer overwrite (0 tearing):
 *      - Early completion is ONLY granted when target slot != live PLANE_SURFLIVE
 *        and gSurfGpuOn != 0 (so WindowServer's Selector 1 nvXeWsMark runs before
 *        any GPU write).
 *      - Before isTransactionComplete() returns true early (or before early
 *        signalTransactionInterrupt wakes WindowServer on next->cur promotion),
 *        the currently scanning frontbuffer IOSurfaceID is locked in the hardware
 *        scanout barrier until xf_show() confirms SURFLIVE == newSlot AND
 *        FRMCOUNT_A has advanced.
 *      - On a 3-buffer swapchain (A -> B -> C), WindowServer renders C with 0 ms
 *        stall while B waits for VBlank. On a 2-buffer fallback (A -> B -> A),
 *        WindowServer still encodes A on CPU in parallel and only waits at
 *        nvXeWsMark(A) for the remaining microseconds until VBlank latches B.
 *   2. Exact-once transaction completion (zero double/misattributed IRQ, zero hang):
 *      - Every transaction completes via either synchronous isTransactionComplete==true
 *        (when earlyDone==1) OR exactly one signalTransactionInterrupt (when
 *        promoted next->cur with earlyDone==1, when cur finishes with earlyDone==0,
 *        or when a queued non-early next is overwritten/aborted on stop/mode-change).
 *   3. Hard 1-frame-ahead backpressure (max 1 VBlank latency = 11.11 ms at 90 Hz,
 *      0 async_drops in steady state).
 *
 * Zero floating-point / SSE. Shared by xeflip_glue.inc (kernel) and host ASan+UBSan tests.
 */
#ifndef XEFLIP_PIPE_H
#define XEFLIP_PIPE_H

#include "xeflip_vtotal.h"

#include <stdint.h>

#define XF_SCANOUT_HOLD_WAIT_MAX_US    60000u  /* 60 ms default cap (configurable via debug.nvaccel_xeflip_hold_max_us) */
#define XF_SCANOUT_HOLD_WAIT_MIN_US    1000u   /* 1 ms minimum clamp */
#define XF_SCANOUT_HOLD_WAIT_CAP_US    100000u /* 100 ms maximum clamp */
#define XF_PIPE_EARLY_MAX_READY_EMA_US 8000u   /* 8 ms EWMA gate for conservative early-start/promote */
#define XF_PIPE_EARLY_MAX_READY_LAST_US 20000u /* 20 ms single-frame spike gate */
#define XF_NEAR_VBLANK_LINES        150u    /* ~1.0 ms before VBlank at 90 Hz (1600p) */
#define XF_NEAR_VBLANK_POLL_ITERS   16u     /* 16 x 5 us = 80 us adaptive short-poll */
#define XF_NEAR_VBLANK_POLL_STEP_US 5u
#define XF_SHOW_MAX_WAIT_US         55000u  /* 55 ms wall-clock cap in xf_show (prevents 2s stall on frozen pipe) */
#define XF_MODE_CHANGE_STALE_NS     3000000000ull /* 3.0 s recovery cap for unpaired displayModeWillChange across wake */

static inline uint32_t xfScanoutHoldClampMaxUs(int cfgUs)
{
    if (cfgUs < (int)XF_SCANOUT_HOLD_WAIT_MIN_US)
        return XF_SCANOUT_HOLD_WAIT_MIN_US;
    if (cfgUs > (int)XF_SCANOUT_HOLD_WAIT_CAP_US)
        return XF_SCANOUT_HOLD_WAIT_CAP_US;
    return (uint32_t)cfgUs;
}

static inline uint32_t xfPipeClampFrameUs(uint32_t frameUs, uint32_t fallbackUs)
{
    if (frameUs == 0u) return fallbackUs;
    if (frameUs < 4000u) return 4000u;
    if (frameUs > 41667u) return 41667u;
    return frameUs;
}

/* Adaptive-Hz early-start / early-promote latency guard:
 * ema_max = (T_vbl_us * 72) / 100, last_max = (T_vbl_us * 180) / 100. */
static inline int xfPipeReadyMarginSafeEx(int readyEmaUs, int lastReadyUs, uint32_t frameUs)
{
    const uint32_t T = xfPipeClampFrameUs(frameUs, 11111u);
    const int emaMax  = (int)(((uint64_t)T * 72ull) / 100ull);
    const int lastMax = (int)(((uint64_t)T * 180ull) / 100ull);
    if (readyEmaUs > emaMax)
        return 0;
    if (lastReadyUs > lastMax)
        return 0;
    return 1;
}

/* Conservative early-start / early-promote latency guard (90 Hz legacy wrapper). */
static inline int xfPipeReadyMarginSafe(int readyEmaUs, int lastReadyUs)
{
    if (readyEmaUs > (int)XF_PIPE_EARLY_MAX_READY_EMA_US)
        return 0;
    if (lastReadyUs > (int)XF_PIPE_EARLY_MAX_READY_LAST_US)
        return 0;
    return 1;
}

/* Adaptive-Hz near-VBlank scanline threshold: ceil(vtot * 1000 / T_vbl_us) lines (~1.0 ms). */
static inline uint32_t xfNearVblankLines(uint32_t vtot, uint32_t frameUs)
{
    const uint32_t T = xfPipeClampFrameUs(frameUs, 11111u);
    uint32_t lines;
    if (vtot == 0u)
        return XF_NEAR_VBLANK_LINES;
    lines = (uint32_t)(((uint64_t)vtot * 1000ull + (uint64_t)T - 1ull) / (uint64_t)T);
    if (lines < 16u)
        lines = 16u;
    return lines;
}

/* Pure-integer predicate: true when scanline is within ~1 ms of hardware VBlank edge. */
static inline int xfSurfNearVblankEx(uint32_t vh, uint32_t ln, uint32_t vtot, uint32_t frameUs)
{
    uint32_t vt, nearLines;
    if (vh <= 400u || ln >= vh)
        return 0;
    vt = xf_checked_vtotal(vh, vtot);
    nearLines = xfNearVblankLines(vt, frameUs);
    return ((vh - ln) <= nearLines) ? 1 : 0;
}

static inline int xfSurfNearVblank(uint32_t vh, uint32_t ln)
{
    return (vh > 400u && ln < vh && (vh - ln) <= XF_NEAR_VBLANK_LINES) ? 1 : 0;
}

/* Adaptive-Hz presentation timeout for surface_gpu (eDP):
 *   hasNext == 0 -> clamp(T_vbl_us * 5, 33333, 66667) us (idle queue: avoid false kept frames)
 *   hasNext != 0 -> clamp(T_vbl_us * 2, 14000, 30000) us */
static inline uint32_t xfSurfSoftWaitUs(uint32_t frameUs, int hasNext)
{
    const uint32_t T = xfPipeClampFrameUs(frameUs, 11111u);
    if (hasNext) {
        uint32_t u = T * 2u;
        if (u < 14000u) u = 14000u;
        if (u > 30000u) u = 30000u;
        return u;
    } else {
        uint32_t u = T * 5u;
        if (u < 33333u) u = 33333u;
        if (u > 66667u) u = 66667u;
        return u;
    }
}

/* Hard wedge purge age for surface_gpu: max(200 ms, 12 * T_vbl_us). */
static inline uint64_t xfSurfHardWedgeNs(uint32_t frameUs)
{
    const uint32_t T = xfPipeClampFrameUs(frameUs, 11111u);
    const uint64_t a = 200000000ull;
    const uint64_t b = (uint64_t)T * 12000ull;
    return (b > a) ? b : a;
}

/* A mark this old has lost its READY (the owner failed to send it); a GPU that is only stalled sends it late.
 * Safety limit, longer than any stall that ends in a finished frame: until then the mark keeps its surface busy. */
#define XF_SURF_LOST_NS 1000000000ull

/* Adaptive-Hz HDMI surface_gpu wait budget: clamp((T_vbl_us * 9) / 4000, 12, 60) ms. */
static inline uint32_t xfHdmiWaitMs(uint32_t frameUs)
{
    const uint32_t T = xfPipeClampFrameUs(frameUs, 16667u);
    uint32_t ms = (uint32_t)(((uint64_t)T * 9ull) / 4000ull);
    if (ms < 12u) ms = 12u;
    if (ms > 60u) ms = 60u;
    return ms;
}

/* Adaptive-Hz nvXeFlip async wait sleep step: min(500, T_vbl_us >> 4) us. */
static inline uint32_t xfAsyncWaitStepUs(uint32_t frameUs)
{
    const uint32_t T = xfPipeClampFrameUs(frameUs, 11111u);
    uint32_t step = T >> 4;
    if (step > 500u) step = 500u;
    if (step < 100u) step = 100u;
    return step;
}

/*
 * Decide whether a newly submitted frame entering `cur` (when worker is idle)
 * may complete its IOAccelDisplayPipeTransaction2 synchronously (earlyDone = 1).
 *
 * Conditions:
 *   - pipeMode != 0 (debug.nvaccel_xeflip_pipe == 1, or 2 while no third surface exists: xfAheadWantsEarly)
 *   - surfGpuOn != 0 (Selector 1 nvXeWsMark active to enforce frontbuffer barrier)
 *   - hasTxn != 0 && txnId != 0 (real IOAccelDisplayPipeTransaction2)
 *   - bootAddr != 0 (valid hardware boot baseline)
 *   - targetAddr != 0 && targetAddr != liveAddr (surf_next != gXfFrontSurf!)
 */
static inline int xfPipeCanEarlyStart(int pipeMode, int surfGpuOn, int hasTxn,
                                      uint32_t txnId, uint32_t bootAddr,
                                      uint32_t targetAddr, uint32_t liveAddr)
{
    if (!pipeMode || !surfGpuOn || !hasTxn || txnId == 0u || bootAddr == 0u)
        return 0;
    if (bootAddr == 0xfffff000u || targetAddr == 0u || targetAddr == 0xfffff000u)
        return 0;
    if (liveAddr == 0u || liveAddr == 0xfffff000u || targetAddr == liveAddr)
        return 0;
    return 1;
}

static inline int xfPipeCanEarlyStartEx(int pipeMode, int surfGpuOn, int hasTxn,
                                        uint32_t txnId, uint32_t bootAddr,
                                        uint32_t targetAddr, uint32_t liveAddr,
                                        int readyEmaUs, int lastReadyUs)
{
    if (!xfPipeReadyMarginSafe(readyEmaUs, lastReadyUs))
        return 0;
    return xfPipeCanEarlyStart(pipeMode, surfGpuOn, hasTxn, txnId, bootAddr, targetAddr, liveAddr);
}

static inline int xfPipeCanEarlyStartAdaptive(int pipeMode, int surfGpuOn, int hasTxn,
                                              uint32_t txnId, uint32_t bootAddr,
                                              uint32_t targetAddr, uint32_t liveAddr,
                                              int readyEmaUs, int lastReadyUs,
                                              uint32_t frameUs)
{
    if (!xfPipeReadyMarginSafeEx(readyEmaUs, lastReadyUs, frameUs))
        return 0;
    return xfPipeCanEarlyStart(pipeMode, surfGpuOn, hasTxn, txnId, bootAddr, targetAddr, liveAddr);
}

/* Pure-integer wake/sleep guards for pipelined 90 Hz flip across S0ix/display power boundaries. */
static inline int xfPipeShouldAbort(int stopping, int modeChanging,
                                    int sleeping, int pipeOn)
{
    return (stopping || modeChanging || sleeping || !pipeOn) ? 1 : 0;
}

static inline int xfPipeNeedsWakeRebind(uint32_t seenWakeEpoch, uint32_t curWakeEpoch,
                                        uint32_t reloadedMask, int needWakeRebind,
                                        int pteIntact)
{
    (void)reloadedMask; /* sticky snapshot from XeGfx: only meaningful when curWakeEpoch != seenWakeEpoch */
    if (needWakeRebind || !pteIntact)
        return 1;
    if (curWakeEpoch != seenWakeEpoch)
        return 1;
    return 0;
}

static inline int xfPipeWakeDropPlacement(uint32_t seenWakeEpoch, uint32_t curWakeEpoch,
                                          uint32_t reloadedMask)
{
    return (curWakeEpoch != seenWakeEpoch && reloadedMask != 0u) ? 1 : 0;
}

static inline int xfPipeModeChangeStale(int modeChanging, uint64_t nowNs,
                                        uint64_t startNs, int pipeOn)
{
    if (!modeChanging || !pipeOn || startNs == 0ull || nowNs <= startNs)
        return 0;
    return ((nowNs - startNs) >= XF_MODE_CHANGE_STALE_NS) ? 1 : 0;
}

/*
 * Decide whether a queued `next` frame being promoted to `cur` right after `prev`
 * latched onto PLANE_SURFLIVE may complete its transaction right now at the VBlank
 * edge (promoteEarly = 1, firing signalTransactionInterrupt for `next` immediately).
 *
 * Requires:
 *   - prevOk != 0 (previous flip actually latched onto SURFLIVE + FRMCOUNT advanced)
 *   - prevEarlyDone != 0 (prev already completed early -> no signal owed to prev!)
 *   - pipeMode != 0 && surfGpuOn != 0
 *   - nextTxnId != 0
 *   - nextSlot >= 0 && nextSlot != prevSlot (next buffer != newly latched frontbuffer!)
 */
static inline int xfPipeCanEarlyPromote(int pipeMode, int surfGpuOn, int prevOk,
                                        int prevEarlyDone, uint32_t nextTxnId,
                                        int prevSlot, int nextSlot)
{
    if (!pipeMode || !surfGpuOn || !prevOk || !prevEarlyDone)
        return 0;
    if (nextTxnId == 0u || nextSlot < 0 || nextSlot == prevSlot)
        return 0;
    return 1;
}

/*
 * debug.nvaccel_xeflip_pipe == 2: a transaction completes when its frame is on the panel, not before.
 *
 * CoreDisplay frees the surface on the panel when the transaction after it completes, and may hold three surfaces.
 * With honest completion WindowServer finds the panel's surface and the pending one busy, draws the next frame into a
 * third one and never waits for the panel; IOAccelDisplayPipe holds that transaction and performs it when the one
 * before it completes. An early completion hands WindowServer the surface still being scanned out instead.
 *
 * Only a pool limited to two surfaces (accelerator-backed mode, a two-drawable direct scanout) needs early completion:
 * WindowServer then cannot start a frame before the flip. This record decides per frame from the surfaces themselves:
 *   - a surface that comes back after two others proves a rotation of three: these three complete honestly as long as
 *     each of them is still presented now and then;
 *   - a frame that was on its way for a whole refresh (WindowServer had a timer tick to start the next one) and was
 *     followed by the surface that had just left the panel: no third surface. After XF_AHEAD_MISSES of these
 *     the rules of mode 1 apply for `span` presents, then one honest frame probes again.
 */
#define XF_AHEAD_RING     8u    /* surfaces remembered for debug.nvaccel_xeflip_surfaces; the decision needs three */
#define XF_AHEAD_RECENT   6u    /* two rotations of three: a pool of three may use them in any order, but not leave one out for longer */
#define XF_AHEAD_MISSES   4u    /* the first slow frames of an animation make their third surface only now */
#define XF_AHEAD_IDLE     4u    /* refreshes without a present after which WindowServer was not drawing: no evidence */
#define XF_AHEAD_SPAN_MIN 64u   /* a failed probe costs one refresh: at most 1 frame in 64 ... */
#define XF_AHEAD_SPAN_MAX 1024u /* ... and, doubled each time, 1 in 1024; still a probe every few seconds */

struct XfAhead {
    uint32_t sid[XF_AHEAD_RING]; /* surfaces of the last presents, newest at (n - 1) % XF_AHEAD_RING */
    uint32_t n;
    uint32_t three[3];           /* the last three surfaces seen in rotation */
    uint32_t misses;             /* frames that should have been drawn ahead and were not */
    uint32_t early;              /* presents left under the rules of mode 1 */
    uint32_t span;
    uint32_t slow;               /* the last latched frame completed honestly and took a whole refresh or more */
};

static inline uint32_t xfAheadPrev(const struct XfAhead *a, uint32_t back)
{
    return a->n >= back ? a->sid[(a->n - back) % XF_AHEAD_RING] : 0u;
}

/* Was `sid` presented within the last two rotations? A pool that has shrunk to two no longer shows its third surface. */
static inline int xfAheadRecent(const struct XfAhead *a, uint32_t sid)
{
    uint32_t back = 1u;
    while (back <= XF_AHEAD_RECENT && xfAheadPrev(a, back) != sid) back++;
    return back <= XF_AHEAD_RECENT ? 1 : 0;
}

/* A present arrives (`sinceLatchUs` after the last latch). Every mode records; only mode 2 uses the result. */
static inline void xfAheadSubmit(struct XfAhead *a, uint32_t sid, uint64_t sinceLatchUs, uint32_t frameUs)
{
    const uint32_t p1 = xfAheadPrev(a, 1u), p2 = xfAheadPrev(a, 2u), p3 = xfAheadPrev(a, 3u);
    if (sid == p3 && p1 != p2 && p1 != p3 && p2 != p3) {
        a->three[0] = p1; a->three[1] = p2; a->three[2] = p3;
    }
    if (sid != 0u && (sid == a->three[0] || sid == a->three[1] || sid == a->three[2]) &&
        (sid == a->three[0] || xfAheadRecent(a, a->three[0])) && (sid == a->three[1] || xfAheadRecent(a, a->three[1])) &&
        (sid == a->three[2] || xfAheadRecent(a, a->three[2]))) {
        a->misses = a->early = a->span = 0u;
    } else if (a->early != 0u) {
        if (--a->early == 0u)
            a->misses = XF_AHEAD_MISSES - 1u;
    } else if (a->slow != 0u && sid == p2 && sid != p1 &&
               sinceLatchUs < (uint64_t)XF_AHEAD_IDLE * xfPipeClampFrameUs(frameUs, 11111u) && ++a->misses >= XF_AHEAD_MISSES) {
        a->span = a->span == 0u ? XF_AHEAD_SPAN_MIN : (a->span < XF_AHEAD_SPAN_MAX ? a->span * 2u : XF_AHEAD_SPAN_MAX);
        a->early = a->span;
    }
    a->slow = 0u;
    a->sid[a->n % XF_AHEAD_RING] = sid;
    if (++a->n == 0u) a->n = XF_AHEAD_RING; /* the ring stays full when the counter wraps */
}

/* A frame is on the panel, `onWayUs` after its present arrived. */
static inline void xfAheadLatch(struct XfAhead *a, int early, uint64_t onWayUs, uint32_t frameUs)
{
    a->slow = (!early && onWayUs >= (uint64_t)xfPipeClampFrameUs(frameUs, 11111u)) ? 1u : 0u;
}

/* May this frame complete early at all? 0 = no; the rules of mode 1 (xfPipeCanEarlyStart...) still apply after a 1. */
static inline int xfAheadWantsEarly(const struct XfAhead *a, int pipeMode)
{
    return pipeMode == 2 ? (a->early != 0u ? 1 : 0) : (pipeMode != 0 ? 1 : 0);
}

/* Number of different surfaces among the last XF_AHEAD_RING presents. */
static inline int xfAheadSurfaces(const struct XfAhead *a)
{
    const uint32_t m = a->n < XF_AHEAD_RING ? a->n : XF_AHEAD_RING;
    int d = 0;
    uint32_t i, j;
    for (i = 0u; i < m; i++) {
        for (j = 0u; j < i && a->sid[j] != a->sid[i]; j++) {}
        if (j == i) d++;
    }
    return d;
}

/* Did this frame reach the display a refresh late? Two cases:
 *   - WindowServer was drawing (the present came less than a refresh after the last latch) and a refresh went by without
 *     a new frame. Half a refresh of tolerance: latches are whole refreshes apart.
 *   - the picture changes less often than the display refreshes (60 fps on 90 Hz: gaps of one and two refreshes; films):
 *     nothing was in front of this frame, so the first refresh after its present was its own. On its way for longer than
 *     one refresh = that one was missed. Slower than 20 pictures a second is no motion (a caret, a clock): not counted. */
#define XF_MOTION_GAP_US 50000ull
static inline int xfMissedVblank(uint64_t sinceLatchUs, uint64_t latchToLatchUs, uint32_t frameUs)
{
    const uint64_t T = (uint64_t)xfPipeClampFrameUs(frameUs, 11111u);
    if (sinceLatchUs < T)
        return 2ull * latchToLatchUs > 3ull * T ? 1 : 0;
    return (sinceLatchUs < XF_MOTION_GAP_US && latchToLatchUs > sinceLatchUs + T + T / 16ull) ? 1 : 0;
}

/* The CPU part of a frame: WindowServer starts a frame at a refresh, so the time since the last latch counts from the last refresh before it. */
static inline uint64_t xfCpuPartUs(uint64_t sinceLatchUs, uint32_t frameUs)
{
    return sinceLatchUs % xfPipeClampFrameUs(frameUs, 11111u);
}

/*
 * Compute NVDisplayPipe::isTransactionComplete(txn) busy status (1 = busy / incomplete,
 * 0 = complete) for `pipe` and `queryTxnId`.
 *
 * Exact FIFO `activeDeque` invariants:
 *   - Only an actively queued `next` on this pipe (`hasNext && nextPipeMatch`) and a
 *     non-early `cur` on this pipe (`!curEarlyDone && curPipeMatch`) are incomplete.
 *   - Dropped old `next` (T2 overwritten by T3), already-latched `prev` after
 *     `curEarlyDone == 0` promotion (`T1 -> T2`), and early-completed `cur` all return
 *     0 (complete) cleanly so IOAccelDisplayPipe drains `activeDeque` in exact FIFO order.
 */
static inline int xfPipeQueryBusy(int busy, int curPipeMatch, int nextPipeMatch,
                                  int hasNext, int curEarlyDone,
                                  uint32_t curTxnId, uint32_t nextTxnId,
                                  uint32_t queryTxnId)
{
    if (!busy || (!curPipeMatch && !(hasNext && nextPipeMatch)))
        return 0;
    if (queryTxnId != 0u) {
        if (hasNext && nextPipeMatch && (nextTxnId == 0u || queryTxnId == nextTxnId))
            return 1;
        if (!curEarlyDone && curPipeMatch && (curTxnId == 0u || queryTxnId == curTxnId))
            return 1;
        return 0;
    }
    /* Legacy null-txn (queryTxnId == 0) conservative fallback. */
    if (hasNext && nextPipeMatch)
        return 1;
    return (!curEarlyDone && curPipeMatch) ? 1 : 0;
}

/*
 * Decide whether overwriting a queued `next` transaction on `oldPipe` in nvXeFlip
 * must immediately fire signalTransactionInterrupt(oldPipe).
 *   - curEarlyDone == 1 (activeDeque = [T2, T3]): T2 is at the FIFO head -> MUST signal now.
 *   - curEarlyDone == 0 && oldPipe != curPipe: oldPipe's head is T2 (not blocked by T1) -> MUST signal now.
 *   - curEarlyDone == 0 && oldPipe == curPipe (activeDeque = [T1, T2, T3]): T1 blocks the head ->
 *     suppress spurious early IRQ; T1's completion IRQ retires both T1 and dropped T2 in FIFO order.
 */
static inline int xfPipeShouldSignalOverwrite(int hasOldPipe, int curEarlyDone,
                                              int oldPipeEqualsCurPipe)
{
    if (!hasOldPipe)
        return 0;
    return (curEarlyDone != 0 || !oldPipeEqualsCurPipe) ? 1 : 0;
}

/*
 * Decide whether xfAsyncDrain(true), after popping a queued `next` on `dropPipe`
 * and waiting for `busy` to drain, must call signalTransactionInterrupt(dropPipe).
 *   - If cur was not busy when next was popped: must signal dropPipe.
 *   - If xfPipeShouldSignalOverwrite == 0 (curEarlyDone == 0 && dropPipe == curPipe):
 *     cur's own completion IRQ already drains (or will drain) both cur and dropped next
 *     in FIFO order -> NEVER double-signal or fire an out-of-order IRQ.
 *   - Otherwise (curEarlyDone == 1 or dropPipe != curPipe): signal only after !busy
 *     (or when dropPipe != curPipe, which is independent of cur).
 */
static inline int xfPipeShouldSignalDrainDrop(int hasDropPipe, int curBusyAtDrop,
                                              int curEarlyDoneAtDrop,
                                              int dropPipeEqualsCurPipe,
                                              int busyAfterDrain)
{
    if (!hasDropPipe)
        return 0;
    if (!curBusyAtDrop)
        return 1;
    if (!xfPipeShouldSignalOverwrite(1, curEarlyDoneAtDrop, dropPipeEqualsCurPipe))
        return 0;
    return (!busyAfterDrain || !dropPipeEqualsCurPipe) ? 1 : 0;
}

/*
 * Decide whether a gXeScaleMap entry may be purged and its retained dstSurf released
 * when `closingOwner` closes its IOAccelXeGfxDRMClient connection.
 * Never purges an entry owned by another client, nor a dstSurf still pinned in an
 * active async curSlot/nextSlot or still scanning out live on PLANE_SURFLIVE.
 */
static inline int xfScaleEntryCanPurge(uint64_t entryOwner, uint64_t closingOwner,
                                       uint32_t entryDstSid, int asyncBusy,
                                       uint32_t curSlotDstSid, uint32_t nextSlotDstSid,
                                       uint32_t liveSlotDstSid)
{
    if (closingOwner == 0ull || entryOwner != closingOwner)
        return 0;
    if (entryDstSid != 0u) {
        if (asyncBusy && (entryDstSid == curSlotDstSid || entryDstSid == nextSlotDstSid))
            return 0;
        if (entryDstSid == liveSlotDstSid)
            return 0;
    }
    return 1;
}

/*
 * Check whether an incoming WindowServer GPU write to `sid` (via Selector 1
 * nvXeWsMark pending=1) targets the hardware-scanning frontbuffer currently
 * locked by an in-flight early-completed flip.
 */
static inline int xfScanoutHoldMatches(uint32_t holdActive, uint32_t holdDstSid,
                                       uint32_t holdOrigSid, uint32_t sid)
{
    if (!holdActive || sid == 0u)
        return 0;
    return (sid == holdDstSid || (holdOrigSid != 0u && sid == holdOrigSid)) ? 1 : 0;
}

/*
 * Independent dual-pipe scanout/copy hold matcher:
 *   bit 0 (1) = Pipe A zero-copy frontbuffer scanout hold (`gXfScanoutHold`)
 *   bit 1 (2) = Pipe B async HDMI CPU memcpy source-surface hold (`gHdmiCopySid`)
 * Keeping the two holds independent ensures Pipe A 90 Hz flips and Pipe B 60 Hz
 * copies never clear or overwrite each other's active barrier.
 */
static inline int xfScanoutOrHdmiHoldMatches(uint32_t holdActive, uint32_t holdDstSid,
                                             uint32_t holdOrigSid, uint32_t hdmiCopySid,
                                             uint32_t sid)
{
    int mask = 0;
    if (sid == 0u)
        return 0;
    if (xfScanoutHoldMatches(holdActive, holdDstSid, holdOrigSid, sid))
        mask |= 1;
    if (hdmiCopySid != 0u && sid == hdmiCopySid)
        mask |= 2;
    return mask;
}

/*
 * Per-IOSurface monotonic write-generation table persisted across MARK_READY clears.
 * Detects mid-memcpy producer races on HDMI source surfaces even when a producer
 * completes a full MARK_PENDING -> MARK_READY cycle before `hdmiRun` finishes memcpy,
 * with fail-safe `evictMaxGen` tracking if > 64 distinct surfaces are marked.
 */
#define XF_SURF_WRITE_GEN_SLOTS 64u

struct XfSurfWriteGenEntry {
    uint32_t readyRaw, readyEpoch;
    uint64_t readyTag, readyOwner; /* One flip per READY, under gSurfPendLock. */
    uint32_t sid, readyEnableEpoch;
    uint64_t gen;
};

struct XfSurfWriteGenTable {
    uint64_t seq;
    uint64_t evictMaxGen;
    struct XfSurfWriteGenEntry slots[XF_SURF_WRITE_GEN_SLOTS];
};

static inline void xfSurfWriteGenInit(struct XfSurfWriteGenTable *t)
{
    uint32_t i;
    if (!t) return;
    t->seq = 0ull;
    t->evictMaxGen = 0ull;
    for (i = 0u; i < XF_SURF_WRITE_GEN_SLOTS; i++) {
        t->slots[i].sid = 0u;
        t->slots[i].gen = 0ull;
        t->slots[i].readyTag = t->slots[i].readyOwner = 0ull;
    }
}

static inline uint64_t xfSurfWriteGenBump(struct XfSurfWriteGenTable *t, uint32_t sid)
{
    uint32_t i, empty = XF_SURF_WRITE_GEN_SLOTS, lru = 0u;
    uint64_t nextGen;
    if (!t || sid == 0u)
        return 0ull;
    nextGen = ++t->seq;
    for (i = 0u; i < XF_SURF_WRITE_GEN_SLOTS; i++) {
        if (t->slots[i].sid == sid) {
            t->slots[i].gen = nextGen;
            t->slots[i].readyTag = t->slots[i].readyOwner = 0ull;
            return nextGen;
        }
        if (empty == XF_SURF_WRITE_GEN_SLOTS && t->slots[i].sid == 0u)
            empty = i;
        if (t->slots[i].sid != 0u &&
            (t->slots[lru].sid == 0u || t->slots[i].gen < t->slots[lru].gen))
            lru = i;
    }
    if (empty < XF_SURF_WRITE_GEN_SLOTS) {
        t->slots[empty].sid = sid;
        t->slots[empty].gen = nextGen;
        t->slots[empty].readyTag = t->slots[empty].readyOwner = 0ull;
        return nextGen;
    }
    if (t->slots[lru].gen > t->evictMaxGen)
        t->evictMaxGen = t->slots[lru].gen;
    t->slots[lru].sid = sid;
    t->slots[lru].gen = nextGen;
    t->slots[lru].readyTag = t->slots[lru].readyOwner = 0ull;
    return nextGen;
}

static inline uint64_t xfSurfWriteGenSnapshot(const struct XfSurfWriteGenTable *t, uint32_t sid)
{
    uint32_t i;
    if (!t || sid == 0u)
        return 0ull;
    for (i = 0u; i < XF_SURF_WRITE_GEN_SLOTS; i++) {
        if (t->slots[i].sid == sid)
            return t->slots[i].gen;
    }
    return t->evictMaxGen;
}

static inline int xfSurfWriteGenVerify(const struct XfSurfWriteGenTable *t, uint32_t sid,
                                       uint64_t snapGen, int isPendingNow)
{
    uint32_t i;
    if (isPendingNow)
        return 0;
    if (!t || sid == 0u)
        return 1;
    for (i = 0u; i < XF_SURF_WRITE_GEN_SLOTS; i++) {
        if (t->slots[i].sid == sid)
            return (t->slots[i].gen == snapGen) ? 1 : 0;
    }
    return (t->evictMaxGen <= snapGen) ? 1 : 0;
}

/*
 * Decide whether the `kept` branch in xfAsyncRun (when nvSurfWaitReady fails and no
 * new frame latched onto PLANE_SURFLIVE) may clear the active frontbuffer scanout hold.
 * Preserves the hold while the pipe is alive and PLANE_SURFLIVE still scans the held
 * GGTT offset; clears only if aborting/inactive/MMIO-dead or PLANE_SURFLIVE is confirmed
 * NOT on the held slot.
 */
static inline int xfScanoutHoldShouldClearOnKept(int abortPipe, uint32_t holdActive,
                                                 uint32_t holdGgtt, uint32_t rawLive)
{
    uint32_t heldAddr, liveAddr;
    if (abortPipe || !holdActive)
        return 1;
    if (rawLive == 0xffffffffu)
        return 1;
    heldAddr = holdGgtt & ~0xfffu;
    if (heldAddr == 0u)
        return 1;
    liveAddr = rawLive & ~0xfffu;
    return (liveAddr != heldAddr) ? 1 : 0;
}

/* r74: When kept branch goes idle (!promoteNext -> busy = 0), NO worker remains to flip
 * PLANE_SURFLIVE away from holdGgtt, so gXfScanoutHold MUST be cleared unconditionally
 * to prevent a 60 ms WindowServer stall on the next nvXeWsMark. */
static inline int xfScanoutHoldShouldClearOnKeptEx(int abortPipe, int promoteNext,
                                                   uint32_t holdActive,
                                                   uint32_t holdGgtt, uint32_t rawLive)
{
    if (!promoteNext)
        return 1;
    return xfScanoutHoldShouldClearOnKept(abortPipe, holdActive, holdGgtt, rawLive);
}

/*
 * Completion decision produced by xfPipePlanStep() when `cur` finishes in xfAsyncRun
 * (either latched ok, failed to latch, or kept back because GPU wasn't ready).
 */
struct XfPipeStepPlan {
    int promoteNext;        /* 1 = pop next->cur and loop; 0 = worker becomes idle */
    int nextEarlyDone;      /* new curEarlyDone if promoteNext == 1 */
    int signalPrev;         /* 1 = call signalTransactionInterrupt(prevPipe) */
    int signalPromotedNext; /* 1 = call signalTransactionInterrupt(nextPipe) right after promotion */
    int signalDroppedNext;  /* 1 = call signalTransactionInterrupt(dropNextPipe) when stopping/draining */
    int holdAction;         /* 0 = clear hold; 1 = lock newly latched front (prevDstSid) */
};

static inline void xfPipePlanStep(int prevOk, int prevEarlyDone, int prevSlot,
                                  int hasNext, int nextSlot, uint32_t nextTxnId,
                                  int stopping, int modeChanging,
                                  int pipeMode, int surfGpuOn,
                                  int prevPipeEqualsNextPipe,
                                  struct XfPipeStepPlan *out)
{
    out->promoteNext = 0;
    out->nextEarlyDone = 0;
    out->signalPrev = 0;
    out->signalPromotedNext = 0;
    out->signalDroppedNext = 0;
    out->holdAction = 0;

    if (hasNext && nextSlot >= 0 && !stopping && !modeChanging) {
        const int earlyNext = xfPipeCanEarlyPromote(pipeMode, surfGpuOn, prevOk,
                                                    prevEarlyDone, nextTxnId,
                                                    prevSlot, nextSlot);
        out->promoteNext = 1;
        out->nextEarlyDone = earlyNext;
        out->signalPrev = prevEarlyDone ? 0 : 1;
        out->signalPromotedNext = earlyNext ? 1 : 0;
        out->holdAction = earlyNext ? 1 : 0;
        return;
    }

    /* Going idle (either no next, or stopping/modeChanging aborts queued next). */
    out->promoteNext = 0;
    out->holdAction = 0;
    out->signalPrev = prevEarlyDone ? 0 : 1;
    if (hasNext) {
        /* Queued next never early-completed; ensure its pipe is signaled on abort/drain
         * unless we are already signaling the exact same pipe for prev. */
        out->signalDroppedNext = (!out->signalPrev || !prevPipeEqualsNextPipe) ? 1 : 0;
    }
}

#endif /* XEFLIP_PIPE_H */

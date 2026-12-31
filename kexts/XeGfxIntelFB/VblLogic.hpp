// VblLogic.hpp -- Pure-integer precision VBL sleep/catch planner for XeGfxIntelFramebuffer (Pipe A).
// Eliminates XNU timer coalescing oversleep and premature line>=vVis breaks in vblTick() so
// IOFramebuffer::handleVBL() timestamps stay locked within ~10-25 us of hardware VBlank.
// Zero floating-point / SSE; shared by intelfb.cpp (kernel) and host ASan+UBSan unit tests.
#pragma once
#include <stdint.h>

namespace XifbVbl {

static constexpr uint64_t kEarlyNs        = 3000000ull; // 3.0 ms: wake thread_call before VBlank (absorbs <=1.5 ms coalescing)
static constexpr uint64_t kStage1ThreshNs = 1600000ull; // >1.6 ms remaining: coarse IOLockSleepDeadline
static constexpr uint64_t kStage1GuardNs  = 1100000ull; // leave 1.1 ms margin after coarse sleep
static constexpr uint64_t kStage2ThreshNs =  550000ull; // >0.55 ms remaining: fine IOLockSleepDeadline
static constexpr uint64_t kStage2GuardNs  =  400000ull; // leave 0.40 ms margin before fine-catch (>55% lower spin vs 0.95 ms)
static constexpr uint64_t kPollNs         =   80000ull; // 80 us minimum reschedule floor
static constexpr uint64_t kBackoffNs      = 50000000ull; // 50 ms backoff when BAR0 is in D3/DC6

static constexpr uint32_t kFineMaxNs      = 2400000u;   // 2.4 ms
static constexpr uint32_t kFineMaxIters   = 360u;       // bounded fine-catch loop iterations
static constexpr uint32_t kEdgeMaxWaits   =  64u;       // up to ~640 us inside VBlank (covers 471.8 us TRANS_VRR_CTL_A guardband)
static constexpr uint32_t kMaxSleepSteps  =   3u;       // bounded sleep iterations inside a single vblTick()

static inline uint64_t hwRemAbs(uint32_t line, uint32_t vVis, uint32_t vTot, uint64_t periodAbs)
{
    if (!periodAbs || vTot <= vVis || vVis <= 100u || line >= vVis)
        return 0ull;
    const uint32_t remLines = vVis - line;
    return ((uint64_t)remLines * periodAbs) / (uint64_t)vTot;
}

// Decide whether vblTick() should sleep via IOLockSleepDeadline before fine-catch polling.
// Returns:
//   1 -> coarse sleep until *deadlineOut (leaves stage1GuardAbs)
//   2 -> fine sleep until *deadlineOut (leaves stage2GuardAbs)
//   0 -> proceed directly to fine-catch polling
static inline int planSleep(uint64_t now, uint64_t remAbs,
                            uint64_t stage1ThreshAbs, uint64_t stage1GuardAbs,
                            uint64_t stage2ThreshAbs, uint64_t stage2GuardAbs,
                            uint64_t *deadlineOut)
{
    if (remAbs > stage1ThreshAbs && stage1ThreshAbs > stage1GuardAbs) {
        if (deadlineOut) *deadlineOut = now + (remAbs - stage1GuardAbs);
        return 1;
    }
    if (remAbs > stage2ThreshAbs && stage2ThreshAbs > stage2GuardAbs) {
        if (deadlineOut) *deadlineOut = now + (remAbs - stage2GuardAbs);
        return 2;
    }
    return 0;
}

// Decide one iteration of the fine-catch loop when c == fVblCount.
// Returns:
//   1 -> call IODelay(*delayUsOut) and re-check FRMCOUNT
//   2 -> too far from VBlank (outside the fine polling window); exit fine-catch cleanly
//   0 -> stuck inside VBlank past kEdgeMaxWaits; exit fine-catch cleanly
static inline int planFineStep(uint32_t line, uint32_t vVis, uint32_t vTot, uint64_t periodNs,
                               uint32_t *edgeWaits, uint32_t *delayUsOut)
{
    if (line >= vVis) {
        if (!edgeWaits || *edgeWaits >= kEdgeMaxWaits)
            return 0;
        (*edgeWaits)++;
        if (delayUsOut) *delayUsOut = 10u;
        return 1;
    }
    if (edgeWaits) *edgeWaits = 0u;
    const uint64_t remNs = hwRemAbs(line, vVis, vTot, periodNs);
    if (!remNs || remNs > kFineMaxNs)
        return 2;
    if (delayUsOut)
        *delayUsOut = (remNs > kStage2ThreshNs) ? 50u : ((remNs > 2 * kPollNs) ? 20u : 10u);
    return 1;
}

// Safe synthetic VBL trigger check: guards against unsigned underflow when mach_absolute_time()
// rebases across Deep Idle (now < lastAbs).
static inline bool shouldFireSynthetic(uint64_t now, uint64_t lastAbs, uint64_t periodAbs)
{
    if (!periodAbs || now < lastAbs)
        return false;
    return (now - lastAbs) > (2ull * periodAbs);
}

// Compute the next thread_call_enter_delayed deadline for park_check.
// Avoids spamming coalesced 80 us timers when fire == false, when Pipe A is off (!pipeOn),
// during display/system sleep (powerOff), or after mach_absolute_time() rebase across S0ix.
static inline uint64_t nextWakeAbs(bool mmioDead, bool fired, bool pipeOn,
                                   uint64_t now, uint64_t lastAbs, uint64_t periodAbs,
                                   uint64_t earlyAbs, uint64_t pollAbs, uint64_t backoffAbs,
                                   uint32_t line, uint32_t vVis, uint32_t vTot,
                                   bool powerOff = false)
{
    if (mmioDead || powerOff)
        return now + backoffAbs;
    const uint64_t minNext = now + pollAbs;
    if (!pipeOn) {
        const uint64_t idleStep = (periodAbs > pollAbs) ? periodAbs : backoffAbs;
        return now + idleStep;
    }
    if (!fired && vTot > vVis && vVis > 100u) {
        if (line < vVis) {
            const uint64_t remAbs = hwRemAbs(line, vVis, vTot, periodAbs);
            if (remAbs > earlyAbs + pollAbs)
                return now + (remAbs - earlyAbs);
        } else if (line < vTot && periodAbs > 0ull) {
            const uint32_t wrapLines = (vTot - line) + vVis;
            const uint64_t wrapRemAbs = ((uint64_t)wrapLines * periodAbs) / (uint64_t)vTot;
            if (wrapRemAbs > earlyAbs + pollAbs)
                return now + (wrapRemAbs - earlyAbs);
        }
    }
    const uint64_t effLast = (lastAbs <= now) ? lastAbs : now;
    uint64_t next = 0ull;
    if (periodAbs > earlyAbs)
        next = effLast + (periodAbs - earlyAbs);
    const uint64_t maxNext = now + ((backoffAbs > periodAbs) ? backoffAbs : periodAbs);
    if (next > maxNext)
        next = maxNext;
    return (next > minNext) ? next : minNext;
}

} // namespace XifbVbl

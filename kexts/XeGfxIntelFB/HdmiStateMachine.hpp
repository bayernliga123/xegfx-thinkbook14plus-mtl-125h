#pragma once
#include <stdint.h>

// Pure, platform-independent state machine & math helpers for P2 + P3 + P4:
// - Hotplug HPD debounce (SDEISR bit 17)
// - Sleep / Wake (setPowerState 0 / 1)
// - Dynamic mode switching with in-flight present drain
// - Double-buffer front/back slot & generation tracking
// - Phase-locked VBL timestamp calculation (FRMCOUNT_B / PIPEDSL_B)
namespace HdmiB {

enum class LinkState : uint8_t {
    Disconnected = 0,
    DebouncingConnect = 1,
    Connected = 2,
    ModeSwitching = 3,
    Sleeping = 4
};

struct StateAction {
    bool doBringUp = false;
    bool doTearDown = false;
    bool releaseBootWells = false;
    bool notifyConnect = false;
    bool notifyDisconnect = false;
};

struct HotplugStateMachine {
    static constexpr uint8_t kConnectDebounce = 3u;     // 3 consecutive HPD-high ticks (~300 ms)
    static constexpr uint8_t kDisconnectDebounce = 2u;  // 2 consecutive HPD-low ticks (~200 ms)
    static constexpr uint8_t kUnhealthyDebounce = 3u;   // 3 bad readings in a row (~300 ms): most of those registers belong to the panel
    static constexpr uint8_t kStallThreshold = 4u;      // 4 consecutive stalled FRMCOUNT_B ticks (~400 ms)
    static constexpr uint16_t kFastEdidTicks = 300u;   // 30 s on the 100 ms monitor poll

    LinkState state = LinkState::Disconnected;
    uint8_t hpdHighStreak = 0u;
    uint8_t hpdLowStreak = 0u;
    uint8_t stallStreak = 0u;
    uint8_t unhealthyStreak = 0u;
    uint8_t retryCooldown = 0u;
    uint8_t edidRetryTicks = 0u;
    uint16_t fastEdidLeft = kFastEdidTicks;
    uint8_t failedAttempts = 0u;
    uint32_t lastFrameCount = 0u;
    bool hasLastFrame = false;
    bool displayPowerOff = false;
    bool hpdHighAtDpmsOff = false;

    void resetCounters() {
        hpdHighStreak = 0u;
        hpdLowStreak = 0u;
        stallStreak = 0u;
        unhealthyStreak = 0u;
        hasLastFrame = false;
    }

    // Connected, and the display is gone or another one is there.
    StateAction onDisconnect() {
        StateAction act;
        act.doTearDown = act.releaseBootWells = act.notifyDisconnect = true;
        state = LinkState::Disconnected;
        onPlugPulse();
        resetCounters();
        return act;
    }

    // Periodic poll tick (~100 ms). Caller executes returned actions (bringUp/tearDown/notify).
    StateAction onPoll(bool hpdHigh, bool hwHealthy, uint32_t frameCount) {
        StateAction act;
        if (state == LinkState::Sleeping || state == LinkState::ModeSwitching)
            return act;

        // Count monitor polls across failed attempts: resetting on each debounce would keep a silent TV fast forever.
        if (!hpdHigh) onPlugPulse();
        else if (fastEdidLeft) --fastEdidLeft;
        if (displayPowerOff) {
            if (hpdHighAtDpmsOff) {
                if (!hpdHigh) {
                    if (++hpdLowStreak >= kDisconnectDebounce) {
                        hpdHighAtDpmsOff = false;
                        hpdLowStreak = 0u;
                    }
                } else {
                    hpdLowStreak = 0u;
                }
                return act;
            }
            if (!hpdHigh) return act;
            // New hotplug 0 -> 1 edge while head was DPMS-off (e.g. offline boot): wake and bring up.
            displayPowerOff = false;
            hpdLowStreak = 0u;
        }

        if (state == LinkState::Disconnected) {
            // The tick that ends the pause looks at the pin: the monitor polls once a second when nothing is pending.
            if (!hpdHigh && failedAttempts) failedAttempts = retryCooldown = 0u;   // unplugged: the next display starts fresh
            if (retryCooldown > 0u && --retryCooldown) return act;
            if (hpdHigh) {
                hpdHighStreak = 1u;
                state = LinkState::DebouncingConnect;
            }
            return act;
        }

        if (state == LinkState::DebouncingConnect) {
            if (!hpdHigh) {
                hpdHighStreak = 0u;
                state = LinkState::Disconnected;
                return act;
            }
            if (++hpdHighStreak >= kConnectDebounce) {
                act.doBringUp = true;
            }
            return act;
        }

        // state == LinkState::Connected
        if (!hpdHigh) {
            return ++hpdLowStreak >= kDisconnectDebounce ? onDisconnect() : act;
        }
        hpdLowStreak = 0u;

        if (!hwHealthy) {
            if (++unhealthyStreak < kUnhealthyDebounce) return act;
            act.doTearDown = true;
            act.releaseBootWells = true;
            act.notifyDisconnect = true;
            state = LinkState::Disconnected;
            retryCooldown = 10u; // ~1 s before re-attempting bring-up
            resetCounters();
            return act;
        }

        unhealthyStreak = 0u;
        if (hasLastFrame && frameCount == lastFrameCount) {
            if (++stallStreak >= kStallThreshold) {
                act.doTearDown = true;
                act.releaseBootWells = true;
                act.notifyDisconnect = true;
                state = LinkState::Disconnected;
                retryCooldown = 10u;
                resetCounters();
            }
        } else {
            stallStreak = 0u;
            lastFrameCount = frameCount;
            hasLastFrame = true;
        }
        return act;
    }

    // Immediate boot-time connect (no debounce delay needed when HPD is already high at Stage 7).
    StateAction onBootProbe(bool hpdHigh) {
        StateAction act;
        onPlugPulse();
        if (state == LinkState::Disconnected && hpdHigh) {
            state = LinkState::DebouncingConnect;
            hpdHighStreak = kConnectDebounce;
            act.doBringUp = true;
        }
        return act;
    }

    // Unanswered EDID only: 1, 2, 4, 8, then 10 seconds on the 100 ms monitor poll.
    void onEdidRead(bool answered) {
        if (answered) {
            if (edidRetryTicks) failedAttempts = 0u;
            edidRetryTicks = 0u;
        }
        else if (!edidRetryTicks) edidRetryTicks = 10u;
        else edidRetryTicks = edidRetryTicks < 50u ? 2u * edidRetryTicks : 100u;
    }

    // A display that has just started says so on the plug pin, often for less than one poll: ask it now, not at the end of the pause.
    void onPlugPulse() {
        fastEdidLeft = kFastEdidTicks;
        if (edidRetryTicks) failedAttempts = edidRetryTicks = retryCooldown = 0u;
    }

    void onBringUpResult(bool ok, uint32_t initialFrameCount) {
        resetCounters();
        if (ok) {
            state = LinkState::Connected;
            lastFrameCount = initialFrameCount;
            hasLastFrame = true;
            failedAttempts = edidRetryTicks = retryCooldown = 0u;
        } else {
            state = LinkState::Disconnected;
            // Keep growing the EDID delay in parallel so a silent sink is already at 10 s after the fast phase.
            if (edidRetryTicks && !fastEdidLeft) {
                // The poll ending the cooldown is also the first high sample.
                retryCooldown = edidRetryTicks - (kConnectDebounce - 1u);
                return;
            }
            // A display that is starting refuses once or twice: try again at once, five times. After that it is asleep or the
            // cable is bad: a pause of 0.4 s, then of 1 s. Three polls with the plug pin high are needed each time.
            if (failedAttempts < 8u) ++failedAttempts;
            retryCooldown = failedAttempts < 6u ? 1u : failedAttempts < 8u ? 4u : 10u;
        }
    }

    StateAction onPowerOff() {
        StateAction act;
        displayPowerOff = false;
        hpdHighAtDpmsOff = false;
        if (state == LinkState::Sleeping) return act;
        if (state == LinkState::Connected || state == LinkState::ModeSwitching) {
            act.doTearDown = true;
            act.releaseBootWells = true;
            act.notifyDisconnect = true;
        }
        state = LinkState::Sleeping;
        resetCounters();
        failedAttempts = edidRetryTicks = retryCooldown = 0u;
        return act;
    }

    StateAction onPowerOn() {
        StateAction act;
        if (state != LinkState::Sleeping) return act;
        onPlugPulse();
        displayPowerOff = false;
        hpdHighAtDpmsOff = false;
        state = LinkState::Disconnected;
        resetCounters();
        retryCooldown = 3u; // ~300 ms settle after wake so Pipe A & HPD stabilize
        return act;
    }

    // Display power-off (DPMS / WindowServer kIOPowerAttribute=0 while system stays awake):
    // tear down active link to 0x0c03 without freezing HPD detection for a later cold hotplug (0 -> 1 edge).
    // Only suppress auto-reconnect when the link was already Connected/ModeSwitching (not while offline/debouncing).
    StateAction onDisplayPowerOff(bool wasConnected) {
        StateAction act;
        if (state == LinkState::Sleeping || displayPowerOff) return act;
        displayPowerOff = true;
        hpdHighAtDpmsOff = wasConnected;
        if (state == LinkState::Connected || state == LinkState::ModeSwitching) {
            act.doTearDown = true;
            act.releaseBootWells = true;
            act.notifyDisconnect = true;
        }
        state = LinkState::Disconnected;
        resetCounters();
        failedAttempts = edidRetryTicks = retryCooldown = 0u;
        return act;
    }

    // Never exit LinkState::Sleeping from a display-power callback; only system wake (onPowerOn) may leave Sleeping.
    // Only clear retryCooldown when actually leaving DPMS-off so post-wake settle (3) and retry backoff stay intact.
    StateAction onDisplayPowerOn() {
        StateAction act;
        if (state == LinkState::Sleeping) return act;
        const bool wasDpmsOff = displayPowerOff;
        displayPowerOff = false;
        hpdHighAtDpmsOff = false;
        hpdLowStreak = 0u;
        if (wasDpmsOff) {
            onPlugPulse();
            if (state == LinkState::Disconnected) retryCooldown = 0u;
        }
        return act;
    }
};

// Pure double-buffer present gate (tested under ASan/UBSan alongside fault injection).
// Enforces at most 1 outstanding present, unique monotonic cookie, atomic commit claim
// (preventing concurrent commit/abort races on the same cookie), and strict pending-flip latch reconciliation.
// Slots: 0 and 1 are the two buffers, 2 is an unknown address, kDirectSlot the surface of WindowServer flipped to last.
static constexpr uint32_t kDirectSlot = 3u;

struct PresentGate {
    bool online = false;
    bool stopping = false;
    bool modeSwitching = false;
    bool relinking = false;   // the same mode once more, and macOS is not told: a frame that comes now waits (nvScanoutInfo)
    bool slotsReady = false;
    bool pendingFlip = false;
    bool committing = false;
    uint32_t frontSlot = 0u;
    uint32_t pendingSlot = 0u;
    uint32_t inFlight = 0u;
    uint64_t generation = 1u;
    uint64_t cookieSeq = 1u;
    uint64_t activeCookie = 0u;
    uint64_t activeGen = 0u;

    bool canAcquireNow() const {
        return online && !stopping && !modeSwitching && !relinking && slotsReady && inFlight == 0u && !committing;
    }

    bool beginPresent(uint32_t liveSlot, uint32_t &outSlot, uint64_t &outCookie) {
        if (!canAcquireNow()) return false;
        // If a previous flip (timed-out or no-wait) is still pending, require hardware SURFLIVE to match it first.
        if (pendingFlip) {
            if (liveSlot == 2u || liveSlot != pendingSlot) return false;
            if (liveSlot <= 1u) frontSlot = liveSlot;
            pendingFlip = false;
        } else if (liveSlot <= 1u) {
            frontSlot = liveSlot;
        }
        const uint32_t backSlot = 1u - (frontSlot & 1u);
        if (liveSlot == backSlot) return false; // hardware still scanning backSlot
        ++inFlight;
        activeGen = generation;
        activeCookie = ((++cookieSeq) << 1) | (uint64_t)backSlot;
        outSlot = backSlot;
        outCookie = activeCookie;
        return true;
    }

    // The present that holds cookie may still map a surface: nothing drains or switches underneath it.
    bool holds(uint64_t cookie) const {
        return inFlight == 1u && !committing && cookie != 0u && cookie == activeCookie &&
               online && !stopping && !modeSwitching && slotsReady && activeGen == generation;
    }

    // Atomically claims completion ownership for activeCookie (only one thread may win commit or abort).
    // Returns true iff caller now exclusively owns completion; sets canFlipOut & targetSlotOut.
    bool claimCompletion(uint64_t cookie, bool abortOnly, bool &canFlipOut, uint32_t &targetSlotOut) {
        canFlipOut = false;
        targetSlotOut = 0u;
        if (inFlight != 1u || committing || cookie == 0u || cookie != activeCookie) return false;
        committing = true;
        if (!abortOnly && online && !stopping && !modeSwitching && slotsReady && activeGen == generation) {
            canFlipOut = true;
            targetSlotOut = (uint32_t)(cookie & 1u);
        }
        return true;
    }

    // Completes the claimed present (must only be called by the winner of claimCompletion).
    void finishCompletion(bool flipIssued, bool latched, uint32_t targetSlot) {
        if (flipIssued && activeGen == generation) {
            if (latched) {
                if (targetSlot <= 1u) frontSlot = targetSlot;
                pendingFlip = false;
            } else {
                pendingFlip = true;
                pendingSlot = targetSlot;
            }
        }
        committing = false;
        inFlight = 0u;
        activeCookie = 0u;
    }

    void bumpGenerationOffline() {
        online = false;
        relinking = false;
        slotsReady = false;
        pendingFlip = false;
        ++generation;
    }

    void markOnline() {
        frontSlot = 0u;
        pendingFlip = false;
        relinking = false;
        slotsReady = true;
        online = true;
        ++generation;
    }
};

// Phase-locked VBL math (pure integer, zero float/SSE). Mirrors Pipe A phase-lock in intelfb.cpp.
struct VblPhaseLock {
    uint32_t lastFrameCount = 0u;
    uint64_t lastVblAbs = 0u;
    uint64_t periodAbs = 0u;
    bool initialized = false;

    void configure(uint64_t newPeriodAbs, uint32_t hwFrameCount, uint32_t scanline,
                   uint32_t vActive, uint32_t vTotal, uint64_t nowAbs) {
        periodAbs = newPeriodAbs;
        lastFrameCount = hwFrameCount;
        lastVblAbs = nowAbs;
        if (vTotal > vActive && vActive > 100u && periodAbs > 0u) {
            const uint32_t past = (scanline >= vActive) ? (scanline - vActive) : (scanline + vTotal - vActive);
            if (past < vTotal) {
                const uint64_t back = ((uint64_t)past * periodAbs) / vTotal;
                if (back < nowAbs) lastVblAbs = nowAbs - back;
            }
        }
        initialized = true;
    }

    // Returns true if VBL should fire; updates lastVblAbs phase-locked to hardware VBlank edge.
    bool tick(uint32_t hwFrameCount, uint32_t scanline, uint32_t vActive, uint32_t vTotal,
              uint64_t nowAbs, bool &syntheticOut) {
        syntheticOut = false;
        if (!initialized || !periodAbs) return false;
        if (hwFrameCount != lastFrameCount) {
            lastFrameCount = hwFrameCount;
            uint64_t hwVbl = nowAbs;
            if (vTotal > vActive && vActive > 100u) {
                const uint32_t past = (scanline >= vActive) ? (scanline - vActive) : (scanline + vTotal - vActive);
                if (past > 0u && past < vTotal / 2u) {
                    const uint64_t back = ((uint64_t)past * periodAbs) / vTotal;
                    if (back < nowAbs) hwVbl = nowAbs - back;
                }
            }
            const uint64_t expected = lastVblAbs + periodAbs;
            if (lastVblAbs && expected > periodAbs / 4u &&
                hwVbl >= expected - periodAbs / 4u && hwVbl <= expected + periodAbs / 4u) {
                lastVblAbs = (uint64_t)((int64_t)expected + (((int64_t)hwVbl - (int64_t)expected) >> 2));
            } else {
                lastVblAbs = hwVbl;
            }
            return true;
        }
        if (nowAbs > lastVblAbs && (nowAbs - lastVblAbs) > 2u * periodAbs) {
            lastVblAbs = nowAbs;
            syntheticOut = true;
            return true;
        }
        return false;
    }

    uint64_t nextWakeAbs(uint64_t nowAbs, uint64_t earlyAbs, uint64_t minPollAbs) const {
        const uint64_t target = lastVblAbs + periodAbs;
        const uint64_t next = (target > earlyAbs) ? (target - earlyAbs) : nowAbs + minPollAbs;
        return next > nowAbs + minPollAbs ? next : nowAbs + minPollAbs;
    }
};

} // namespace HdmiB

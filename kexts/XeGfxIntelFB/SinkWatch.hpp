// SinkWatch.hpp -- does the display still receive a link above 340 MHz? Pure code, one sample at a time.
// Above 340 MHz the display must have scrambling and the 1/40 clock ratio switched on (HDMI 2.0, SCDC register 0x20). A display
// that resets itself loses both and stays black, while pipe, port and plane look healthy here. i915 checks the same register
// after a hot plug event and does a full mode set on a mismatch (intel_hdmi_reset_link). Linux' HDMI helpers also look while the
// picture runs and only write the settings again (drm_connector_hdmi_scdc_work, lkml.iu.edu/2607.2/14389.html). That is tried
// first here, because the signal stays on; the mode set follows when it did not help.
#pragma once
#include <stdint.h>

namespace HdmiB {

struct SinkSample { bool ok = false; uint8_t config = 0u, scrambler = 0u, flags = 0u; };   // SCDC 0x20, 0x21, 0x40

struct SinkWatch {
    static constexpr uint32_t kFirstMs = 2000u, kPeriodMs = 3000u, kAgainMs = 1000u, kPulseMs = 200u;
    static constexpr uint32_t kRestMs = 60000u, kRestMaxMs = 600000u;   // see allowed(); a plug or pulse sooner than kRestMs after a relink is the answer to it
    static constexpr uint32_t kDarkMs = 8000u;      // a display that has not found the signal by then does not find it alone
    static constexpr uint8_t kMaxRelinks = 3u;      // in a minute

    uint64_t due = 0u, last[kMaxRelinks] = {};      // last: automatic teardowns, newest first
    bool sawLock = false, sawStatus = false;        // this plug, unlike reported which follows the display
    uint64_t plugged = 0u;
    static constexpr uint32_t kFastProbes = kDarkMs / kAgainMs, kSlowMs = 10000u;
    uint8_t probes = 0;
    uint64_t nextProbe = 0;
    bool triedDark = false, pendingDark = false, sawGood = false;
    uint32_t displayId = 0;
    uint8_t silentStarts = 0;
    bool reported = false, unplugged = true;
    bool acquiring = false;                         // the output was started, not only the link again: no status bit since then
    uint64_t lowSince = 0, highSince = 0;
    bool rewrite = false;                           // set by sample(): write 0x20 again, the link stays up
    uint8_t bad = 0u, relinks = 0u;                 // relinks: since the last good reading

    static uint32_t displayKey(const uint8_t *edid) {
        uint32_t h = 2166136261u;
        for (unsigned i = 0; i < 128; ++i) h = (h ^ edid[i]) * 16777619u;
        return h;
    }

    // The sink itself can lower HPD for up to two seconds. A power cycle alone is not a new plug.
    void pin(bool high, uint64_t now) {
        if (high) {
            if (!highSince) highSince = now;
            lowSince = 0;
        } else {
            if (!lowSince) lowSince = now;
            if (now - lowSince >= kFirstMs) unplugged = true;
            highSince = 0;
        }
    }

    void linkUp(uint64_t now, bool newPlug, uint32_t display = 0) {
        due = now + kFirstMs;
        bad = 0u;
        pendingDark = false;
        // A restart during sustained loss must not repeat the fast burst.
        if (newPlug || !sawStatus || probes < kFastProbes) probes = 0;
        if (!newPlug) return;
        acquiring = true;
        if (displayId != display) {
            displayId = display;
            reported = false;
            silentStarts = 0;
        }
        unplugged = false;
        sawStatus = sawLock = sawGood = triedDark = false;
        // Include time spent waiting for EDID, but always leave five seconds for acquisition.
        plugged = highSince ? highSince : now;
        if (now - plugged > kPeriodMs) plugged = now - kPeriodMs;
        renew(now);
    }
    // Woken, switched on or in another mode, same plug: the display looks for the signal as after a plug, and each restart would
    // make it begin again.
    void acquire(uint64_t now) { acquiring = true; plugged = now; }
    void renew(uint64_t now) { if (now - last[0] > kRestMs) relinks = 0u; }
    // Three in a minute at most. When three in a row did not bring one good reading, the next ones wait 1, 2, 4, 8, then 10 minutes:
    // a display that lost the link is never given up (it would stay black until the cable is pulled), and one that cannot be
    // helped rarely blinks.
    uint64_t allowed() const {
        const uint64_t minute = last[kMaxRelinks - 1u] ? last[kMaxRelinks - 1u] + kRestMs : 0u;
        if (relinks < kMaxRelinks) return minute;
        const unsigned n = relinks - kMaxRelinks;
        const uint64_t useless = last[0] + (n < 4u ? kRestMs << n : kRestMaxMs);
        return useless > minute ? useless : minute;
    }
    void pulse(uint64_t now) {
        renew(now);
        if (probes && rewrite) return; // Keep the full second after a live probe.
        if (due > now + kPulseMs) due = now + kPulseMs;
    }

    void status(bool scrambler, bool lock) {
        if (!scrambler && !lock) return;
        sawLock |= lock;
        sawStatus = reported = true;
        acquiring = false;
        silentStarts = 0;
        probes = 0;
    }

    // A confirmation read must not advance timers or count a second sample.
    // Before the first status on this plug, silence needs a qualified dark restart.
    bool lostLink(const SinkSample &s, bool dark) {
        if (!s.ok) return false;
        const bool scrambler = s.scrambler & 1u, lock = (s.flags & 0xfu) == 0xfu;
        status(scrambler, lock);
        if ((s.config & 3u) != 3u) {
            pendingDark = false;
            return true;
        }
        if (lock) return false;
        if (scrambler) return sawLock && !dark;
        return sawStatus || (dark && !triedDark && silentStarts < 2);
    }

    // true: bring the link up again. A failed read proves nothing: a display in standby does not answer.
    bool sample(uint64_t now, const SinkSample &s) {
        pendingDark = false;
        due = now + kPeriodMs;
        rewrite = false;
        // No answer: asleep or starting. Ask again soon; a bad reading from before the silence says nothing about the display after it.
        if (!s.ok) { bad = 0u; due = now + kAgainMs; return false; }
        const bool scrambler = s.scrambler & 1u, lock = (s.flags & 0xfu) == 0xfu, set = (s.config & 3u) == 3u;
        status(scrambler, lock);
        if (set && last[0] && now - last[0] < kFirstMs) { bad = 0u; due = last[0] + kFirstMs; return false; }
        // Correct settings with no status can mean "no signal until a second mode set".
        const bool silent = set && !lock && !scrambler;
        const bool dark = silent && (sawStatus || (!triedDark && silentStarts < 2));
        if (silent) {
            const bool early = acquiring && now - plugged < kDarkMs;
            const bool blocked = !dark || now < allowed() || early;
            if (!probes || (blocked && probes < kFastProbes)) {
                if (++probes == kFastProbes) nextProbe = now + kSlowMs;
                rewrite = true;
                bad = 0;
                due = now + kAgainMs;
                return false;
            }
            // Keep checking status and restart eligibility between slow writes.
            if (blocked) {
                if (now >= nextProbe) {
                    rewrite = true;
                    nextProbe = now + kSlowMs;
                }
                if (nextProbe < due) due = nextProbe;
                if (early) return false;
            }
        }
        const bool lost = dark || !set || (!lock && scrambler && sawLock);
        if (!lost) {
            bad = relinks = 0u;
            sawGood = true;
            return false;
        }
        if (!set) rewrite = true;
        // Silence was already sampled before the rewrite. Other faults need a second reading.
        if (!dark && ++bad < 2u) { due = now + kAgainMs; return false; }
        bad = 0u;
        // A late first answer can already be dark. Keep the timed limit below,
        // but don't wait for a good reading that needs this one restart.
        if (relinks >= kMaxRelinks && !sawGood && !dark) return false;
        const uint64_t next = allowed();
        if (now < next) { if (next < due) due = next; return false; }
        pendingDark = dark;
        rewrite = false;
        due = now + kFirstMs;   // the new link sets it again; without one (switch refused) look soon
        return true;
    }

    // Every automatic teardown disrupts output, even when setup and rollback both fail.
    void recordAttempt(uint64_t now) {
        for (unsigned i = kMaxRelinks - 1u; i; --i) last[i] = last[i - 1u];
        last[0] = now;
    }

    // Count an actual start once, whether it was the target or the fallback.
    void relinkStarted() {
        if (pendingDark && !sawStatus) {
            triedDark = true;
            if (!reported) ++silentStarts;
        }
        pendingDark = false;
        if (relinks < 255u) ++relinks;
        // Three restarts did not bring the full lock back. If scrambling is on, this is how the display reports a good picture.
        if (relinks >= kMaxRelinks) sawLock = false;
    }

    void relinkStarted(uint64_t now) {
        recordAttempt(now);
        relinkStarted();
    }
};

} // namespace HdmiB

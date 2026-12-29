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

    uint64_t due = 0u, last[kMaxRelinks] = {};      // last: when the link was brought up again, newest first
    bool sawScrambler = false, sawLock = false;     // some displays never report these: only a loss counts
    uint64_t plugged = 0u;
    bool probed = false, triedDark = false, pendingDark = false, sawGood = false;
    bool rewrite = false;                           // set by sample(): write 0x20 again, the link stays up
    uint8_t bad = 0u, relinks = 0u;                 // relinks: since the last good reading

    void linkUp(uint64_t now, bool newPlug) {
        due = now + kFirstMs;
        bad = 0u;
        pendingDark = false;
        if (!newPlug) return;
        sawScrambler = sawLock = sawGood = probed = false;
        if (now - last[0] > kRestMs) triedDark = false;
        plugged = now;
        renew(now);
    }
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
    void pulse(uint64_t now) { renew(now); if (due > now + kPulseMs) due = now + kPulseMs; }

    // A confirmation read must not advance timers or count a second sample.
    // Only an already qualified dark restart may treat silent status as loss.
    bool lostLink(const SinkSample &s, bool dark) const {
        if (!s.ok) return false;
        const bool scrambler = s.scrambler & 1u, lock = (s.flags & 0xfu) == 0xfu;
        return (s.config & 3u) != 3u || (!lock && (sawLock || (sawScrambler && !scrambler) ||
               (dark && !triedDark && !sawScrambler && !scrambler)));
    }

    // true: bring the link up again. A failed read proves nothing: a display in standby does not answer.
    bool sample(uint64_t now, const SinkSample &s) {
        pendingDark = false;
        due = now + kPeriodMs;
        rewrite = false;
        // No answer: asleep or starting. Ask again soon; a bad reading from before the silence says nothing about the display after it.
        if (!s.ok) { bad = 0u; due = now + kAgainMs; return false; }
        const bool scrambler = s.scrambler & 1u, lock = (s.flags & 0xfu) == 0xfu, set = (s.config & 3u) == 3u;
        // The display needs its time to find a signal that was just started again, and that pause can move the plug pin by itself.
        if (set && last[0] && now - last[0] < kFirstMs) { bad = 0u; due = last[0] + kFirstMs; return false; }
        // It has the settings but never saw clock, lock or scrambling since the plug: "no signal" until a second mode set (LG on
        // Meteor Lake, mail-archive.com/desktop-bugs@lists.ubuntu.com/msg835767). Tried once, it may just not report them; first the settings again, which nobody sees.
        const bool silent = !sawScrambler && !sawLock && !scrambler && !lock && now - plugged >= kDarkMs;
        if (set && silent && !probed) { probed = rewrite = true; due = now + kAgainMs; return false; }
        const bool dark = silent && !triedDark;
        // HDMI 2.0 SCDC 0x40: full lock overrides missing scrambler status, never a wrong 0x20 configuration.
        const bool lost = lostLink(s, dark);
        sawScrambler |= scrambler;
        sawLock |= lock;
        if (!lost) {
            bad = relinks = 0u;
            sawGood = true;
            return false;
        }
        rewrite = !set;
        if (++bad < 2u) { due = now + kAgainMs; return false; }
        bad = 0u;
        // A late first answer can already be dark. Keep the timed limit below,
        // but don't wait for a good reading that needs this one restart.
        if (relinks >= kMaxRelinks && !sawGood && !(set && dark)) return false;
        const uint64_t next = allowed();
        if (now < next) { if (next < due) due = next; return false; }
        pendingDark = dark;
        rewrite = false;
        due = now + kFirstMs;   // the new link sets it again; without one (switch refused) look soon
        return true;
    }

    // A sample requests a restart. Only an actual link start spends the budget.
    void relinkStarted(uint64_t now) {
        if (pendingDark) triedDark = true;
        pendingDark = false;
        if (relinks < 255u) ++relinks;
        for (unsigned i = kMaxRelinks - 1u; i; --i) last[i] = last[i - 1u];
        last[0] = now;
    }
};

} // namespace HdmiB

#include "SinkWatch.hpp"
#include <cstdio>

using namespace HdmiB;

int main() {
    SinkWatch w;
    w.linkUp(1000, true);
    // A sink with wrong settings spends all three starts before the next plug.
    for (unsigned i = 0; i < SinkWatch::kMaxRelinks; ++i) {
        const SinkSample wrong{true, 0, 0, 15};
        if (w.sample(w.due, wrong)) return 1;
        const uint64_t start = w.due;
        if (!w.sample(start, wrong)) return 1;
        w.relinkStarted(start);
        w.linkUp(start + 1200, false);
    }
    const uint64_t firstAllowed = w.last[0] + SinkWatch::kRestMs;
    w.linkUp(w.last[0] + 3000, true);
    // No answer until past the dark threshold. Then the settings are right
    // but neither scrambling nor lock is reported, even after a rewrite.
    unsigned starts = 0;
    for (uint64_t t = w.plugged; t < firstAllowed + 120000; t += 100) {
        if (t < w.due) continue;
        const bool answers = t >= w.plugged + SinkWatch::kDarkMs;
        if (!w.sample(t, {answers, 3, 0, 0})) continue;
        if (t < firstAllowed) return 1;
        ++starts;
        w.relinkStarted(t);
        w.linkUp(t + 1200, false);
    }
    printf("%s delayed status after three starts: %u dark restart(s)\n", starts == 1 ? "PASS" : "FAIL", starts);
    return starts != 1;
}

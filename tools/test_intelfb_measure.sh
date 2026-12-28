#!/bin/bash
# xifbMeasureHz() of intelfb.cpp on a simulated frame counter: every rate from 24 to 240 Hz, every phase, sleeps up to 15 ms late.
set -euo pipefail
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^static uint32_t xifbMeasureHz()/,/^}/p' kexts/XeGfxIntelFB/intelfb.cpp > "$T/f.inc"; [ -s "$T/f.inc" ]
cat > "$T/t.cpp" <<'CPP'
#include <cstdint>
#include <cstdio>
#include <cmath>
#include <initializer_list>
static double now, period, late, pause, stop = 1e30, reset = 1e30; // ns
static int stamps;
static uint32_t xr(uint32_t) { now += 500; const double t = now > stop ? stop : now; return uint32_t(t / period) - (now > reset ? uint32_t(reset / period) : 0u); }
static void IODelay(unsigned us) { now += us * 1000.0; }
static void IOSleep(unsigned ms) { now += ms * 1e6 + late; }
static uint64_t mach_absolute_time() { const uint64_t t = uint64_t(now); if (++stamps % 2 == 0) now += pause; return t; }   // the thread is stopped after the second one
static void absolutetime_to_nanoseconds(uint64_t a, uint64_t *n) { *n = a; }
#include "f.inc"
int main() {
    double worst = 0, at = 0; long bad = 0, n = 0;
    for (double hz : {24.0, 30.0, 40.0, 47.95, 48.0, 50.0, 59.94, 60.0, 60.02, 72.0, 75.0, 89.61, 90.0, 100.0, 120.0, 144.0, 165.0, 240.0})
        for (int phase = 0; phase < 40; phase++) for (int l = 0; l <= 150; l++) {
            period = 1e9 / hz; now = 1e9 + period * phase / 40; late = l * 1e5;
            double e = std::fabs(xifbMeasureHz() / 65536.0 / hz - 1); n++;
            if (e > worst) { worst = e; at = hz; }
            bad += e > 0.005;
        }
    long wrong = 0;
    for (double hz : {60.0, 90.0, 144.0}) for (int phase = 0; phase < 40; phase++) {
        auto run = [&](double p) { period = 1e9 / hz; now = 1e9 + period * phase / 40; late = 0; pause = p; const double r = xifbMeasureHz() / 65536.0; pause = 0; return r; };
        wrong += std::fabs(run(12e6) / hz - 1) > 0.005;              // another thread runs for 12 ms between the time stamp and what follows
        stop = 1.3e9; wrong += run(0) != 0; stop = 1e30;             // the pipe goes off in the middle
        reset = 1.3e9; wrong += run(0) != 0; reset = 1e30;           // the pipe starts again in the middle: the count begins at 0
    }
    std::printf("%s a pause, a pipe that stops or starts again in the measurement: %ld of 360 wrong\n", wrong ? "FAIL" : "PASS", wrong); bad += wrong;
    period = 1e18; now = 0; bad += xifbMeasureHz() != 0;            // a counter that stands still
    std::printf("%s refresh measured: %ld of %ld off by more than 0.5 %% (1 %% is allowed), worst %.2f %% at %.2f Hz\n", bad ? "FAIL" : "PASS", bad, n, worst * 100, at);
    return bad != 0;
}
CPP
clang++ -std=c++17 -O1 -Wall -fsanitize=address,undefined -fno-sanitize-recover=all -I"$T" "$T/t.cpp" -o "$T/t"; "$T/t"

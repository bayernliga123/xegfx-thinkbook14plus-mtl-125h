// xeflip_lift.h: the raised floor must go when the misses no longer come from the GPU.
#include <stdio.h>
#include <initializer_list>
#include "../XeGfxAccel/accel/xeflip_lift.h"
static int bad;
int main() {
    for (int hz : {24, 60, 90, 120, 240}) {
        const unsigned T = 1000000 / hz; xf_lift l = {}; unsigned long long ns = 1; int base = 1050;
        auto frames = [&](int n, unsigned gpuAt1000, int missEvery) { int lifted = 0;
            for (int i = 0; i < n; i++) { ns += T * 1000ull; const int m = l.mhz > base ? l.mhz : base;
                xf_lift_frame(&l, ns, (unsigned)(gpuAt1000 * 1000ull / m), missEvery && i % missEvery == 0, T, base, 2200); lifted += l.mhz != 0; }
            return 100 * lifted / n; };
        frames(32 * 3, T * 3 / 2, 1);                       // heavy GPU load, every refresh missed until the clock is high enough
        const int top = l.mhz;
        frames(32, T * 3 / 2, 0);
        const int p = frames(hz * 600, T / 50, 8);          // then ten minutes: GPU nearly idle, 4 of 32 missed by the CPU
        const bool ok = l.mhz == 0 && p < 25; bad += !ok;
        printf("%s %3d Hz: raised to %d; ten minutes of misses from the CPU with an idle GPU: raised %d %% of the time, %d MHz at the end\n", ok ? "ok  " : "FAIL", hz, top, p, l.mhz);
        xf_lift k = {}; l = k; int s = 0; unsigned long long n = 0;     // an app that only ever manages half the refreshes, at any clock
        for (int i = 0; i < hz * 300; i++) { ns += 2 * T * 1000ull; xf_lift_frame(&l, ns, T + T / 2, 1, T, 1500, 2200); s += l.mhz != 0; n++; }
        const int q = (int)(100ull * s / n); bad += q >= 25; printf("%s %3d Hz: app slow at any clock: raised %d %% of the time\n", q < 25 ? "ok  " : "FAIL", hz, q);
    }
    puts(bad ? "FAIL" : "PASS"); return bad != 0;
}

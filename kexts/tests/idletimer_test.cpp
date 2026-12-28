// How long the GT floor stays up after short GPU jobs, with the sampling timer at 250 ms (0.9.24), at 1 s as soon as a
// sample reads 0 % (first proposal) and with xf_gpu_util_next_ms (0.9.25). Real policy code; the glue (kick time, 600 ms
// idle call) is modelled.   c++ -std=c++17 -I<accel> idletimer_test.cpp && ./a.out
#include <stdio.h>
#include "xeflip_autogt.h"
#include "xeflip_gpu_util.h"
typedef unsigned long long u64;
enum { OLD, FIRST, NEW };
static double run(int kind, unsigned everyMs, u64 jobNs, unsigned *wakes) {
    double sum = 0; *wakes = 0;
    for (unsigned phase = 0; phase < 20; phase++) {
        xf_autogt st = {}; xf_autogt_init(&st); xf_gpu_util_state u; xf_gpu_util_init(&u);
        u64 acc = 0, lastAcc = 0, lastT = 0, kick = 0, next = 250; uint32_t idle = 0; u64 up = 0, idleAt = 0;
        const u64 end = 60000;
        for (u64 t = 1; t <= end; t++) {
            int mhz = 0;
            if (everyMs && t % everyMs == (phase * 13u) % everyMs) { acc += jobNs;
                if (xf_autogt_on_accounting_burst_ex(&st, jobNs, 1, 0, 2200, 2200, 0, 1500, &mhz)) { if (!idleAt) idleAt = t + 600; }
                if (st.utilTier > 0) kick = t; }
            if (t == next) { ++*wakes;
                const uint32_t pct = xf_gpu_util_sample(&u, acc, 0, t * 1000000ull);
                const unsigned pm = lastT ? (unsigned)((acc - lastAcc) * 1000ull / ((t - lastT) * 1000000ull)) : 0; lastAcc = acc; lastT = t;
                xf_autogt_on_util_ex(&st, pm, 1, 0, 2200, 2200, 0, 1500, &mhz);
                if (st.utilTier > 0 && (kind != NEW || pm >= 50u)) kick = t;
                next = t + (kind == OLD ? 250u : kind == FIRST ? (pct > 0 ? 250u : 1000u) : xf_gpu_util_next_ms(&idle, (int)pct)); }
            if (idleAt && t >= idleAt) { if (t - kick >= 600) { xf_autogt_on_idle(&st); idleAt = 0; } else idleAt = kick + 600; }
            up += xf_autogt_effective_tier(&st) > 0;
        }
        sum += 100.0 * (double)up / (double)end;
    }
    *wakes /= 20; return sum / 20;
}
int main() {
    struct { const char *n; unsigned ms; u64 ns; } c[] = {{"nothing", 0, 0}, {"2 ms job every 1 s", 1000, 2000000}, {"12 ms job every 1 s", 1000, 12000000},
        {"12 ms job every 2 s", 2000, 12000000}, {"12 ms job every 10 s", 10000, 12000000}};
    bool ok = true;
    for (auto &x : c) { unsigned w[3]; double r[3]; for (int k = 0; k < 3; k++) r[k] = run(k, x.ms, x.ns, &w[k]);
        printf("%-22s floor up 0.9.24 %5.1f %%  first proposal %5.1f %%  0.9.25 %5.1f %%   timer calls in 60 s %u / %u / %u\n", x.n, r[0], r[1], r[2], w[0], w[1], w[2]);
        if (r[2] > r[0] + (x.ms >= 5000 ? 4.0 : 0.5)) ok = false;
        if (!x.ms && w[2] > 80) ok = false; }
    puts(ok ? "PASS" : "FAIL"); return ok ? 0 : 1;
}

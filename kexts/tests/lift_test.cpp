// The battery limit of the GT floor against a display that misses refreshes (xeflip_lift.h). Model of a frame: WindowServer starts at a
// refresh, CPU + GPU work / clock + copy, shown at the next refresh after it is done; the next frame starts then, a film's one refresh later.
//   c++ -std=c++17 lift_test.cpp && ./a.out        -DBREAK: the limit never gives way (r105); must fail
#include <stdio.h>
#ifdef BREAK
enum { ON = 0 };
#else
enum { ON = 1 };
#endif
#include "../XeGfxAccel/accel/xeflip_lift.h"
struct R { double fps, fpsEnd; int maxMhz, endMhz, changes, lifted; };
static R run(double hz, double cpuMs, double gpuMhzMs /* ms at 1000 MHz * 1000 */, double copyMs, double secs, double lightAfter = 1e9, double every = 1, int base = 1500)
{
    xf_lift l = {}; const double T = 1000 / hz; const int top = 2200;
    R r = {}; double t = 0, last = 0; int n = 0, nEnd = 0, lifted = 0;
    while (t < secs * 1000) {
        const int mhz = l.mhz ? l.mhz : base; const double gpu = (t > lightAfter * 1000 ? gpuMhzMs / 20 : gpuMhzMs) / mhz;
        const double sub = t + cpuMs, done = sub + gpu + copyMs; const double show = (int)(done / T + 0.999) * T;
        const bool missed = last > 0 && xfMissedVblank((uint64_t)((sub - last) * 1000), (uint64_t)((show - last) * 1000), (uint32_t)(T * 1000));
        if (ON) r.changes += xf_lift_frame(&l, (unsigned long long)(show * 1e6), (unsigned)(gpu * 1000), missed, (unsigned)(T * 1000), base, top);
        if (l.mhz > r.maxMhz) r.maxMhz = l.mhz;
        lifted += l.mhz != 0; last = show; t = show + (every - 1) * T; n++; if (t > secs * 750) nEnd++;
    }
    r.fps = n / secs; r.fpsEnd = nEnd / (secs / 4); r.endMhz = l.mhz; r.lifted = 100 * lifted / n; return r;
}
static int bad;
#define CHECK(c, ...) do { if (!(c)) { bad++; printf("FAIL "); } else printf("ok   "); printf(__VA_ARGS__); puts(""); } while (0)
int main()
{
    R r;
    static const double rates[] = {60, 90, 120, 144};
    for (double hz : rates) {   // same share of the refresh on every display: 1.15 refreshes at 1500 MHz, 0.88 at 2200
        const double T = 1000 / hz; r = run(hz, .1 * T, .85 * T * 1500, .2 * T, 30);
        CHECK(r.fpsEnd > .95 * hz && r.maxMhz > 1500, "%3.0f Hz, GPU too slow at the limit: %.0f fps at the end, floor up to %d, %d changes", hz, r.fpsEnd, r.maxMhz, r.changes);
        r = run(hz, .1 * T, .4 * T * 1500, .2 * T, 30);
        CHECK(r.maxMhz == 0 && r.fps > .98 * hz, "%3.0f Hz, fits at the limit: limit stands (%d MHz), %.0f fps", hz, r.maxMhz, r.fps);
        r = run(hz, 1.2 * T, .05 * T * 1500, .3 * T, 30);
        CHECK(r.maxMhz == 0, "%3.0f Hz, CPU or copy too slow, GPU idle: limit stands (%d MHz)", hz, r.maxMhz);
        r = run(hz, 1.0 * T - 1, .6 * T * 1500, .7 * T, 60);
        CHECK(r.lifted < 25, "%3.0f Hz, a higher clock does not help: up only %d %% of the time", hz, r.lifted);
        r = run(hz, .1 * T, .85 * T * 1500, .2 * T, 30, 10);
        CHECK(r.maxMhz > 1500 && r.endMhz == 0, "%3.0f Hz, load ends after 10 s: back at the limit (%d)", hz, r.endMhz);
        r = run(hz, .1 * T, .3 * T * 1500, .1 * T, 30, 1e9, 2);
        CHECK(r.maxMhz == 0, "%3.0f Hz, film with half the frames: limit stands (%d MHz)", hz, r.maxMhz);
        r = run(hz, .1 * T, .5 * T * 1500, .25 * T, 30, 1e9, 1, 1050);   // 1.06 refreshes at 1050 MHz, 0.92 at 1312
        CHECK(r.fpsEnd > .95 * hz && r.maxMhz > 1050 && r.maxMhz < 1500, "%3.0f Hz, low floor: %.0f fps at the end, floor up to %d, no more than needed", hz, r.fpsEnd, r.maxMhz);
    }
    xf_lift l = {}; for (int i = 0; i < 64; i++) xf_lift_frame(&l, 1000000ull + i * 16000000ull, 12000, 1, 16667, 1500, 2200);
    CHECK(l.mhz == 2200, "two bad windows: %d MHz", l.mhz);
    CHECK(!xf_lift_stale(&l, l.lastNs + 100000000ull) && xf_lift_stale(&l, l.lastNs + 600000000ull), "no frame for 0.6 s: over");
    CHECK(xf_lift_frame(&l, l.lastNs + 600000000ull, 12000, 1, 16667, 1500, 2200) == 1 && l.mhz == 0, "a new animation starts at the limit");
    printf("%s\n", bad ? "FAIL" : "PASS"); return bad != 0;
}

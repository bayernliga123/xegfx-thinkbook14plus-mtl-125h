// test_intelfb_vbl.cpp -- Host ASan+UBSan unit tests for XeGfxIntelFB 0.9.36 precision VBL planner.
#include <assert.h>
#include <stdint.h>
#include <initializer_list>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../kexts/XeGfxIntelFB/VblLogic.hpp"

static char *read_file_all(const char *path)
{
    FILE *f = fopen(path, "rb");
    assert(f != nullptr);
    assert(fseek(f, 0, SEEK_END) == 0);
    long sz = ftell(f);
    assert(sz > 0);
    rewind(f);
    char *buf = (char *)malloc((size_t)sz + 1u);
    assert(buf != nullptr);
    assert(fread(buf, 1u, (size_t)sz, f) == (size_t)sz);
    buf[sz] = '\0';
    fclose(f);
    return buf;
}

static void test_hw_rem_abs(void)
{
    const uint64_t period = 11111000ull; // 90.0009 Hz
    const uint32_t vVis = 1600u, vTot = 1672u;
    // Halfway through active frame: 800 lines left
    uint64_t rem = XifbVbl::hwRemAbs(800u, vVis, vTot, period);
    assert(rem > 5300000ull && rem < 5330000ull);
    // At line 1599: 1 line left (~6645 ns)
    rem = XifbVbl::hwRemAbs(1599u, vVis, vTot, period);
    assert(rem >= 6600ull && rem <= 6700ull);
    // Already in VBlank: 0
    assert(XifbVbl::hwRemAbs(1600u, vVis, vTot, period) == 0ull);
    assert(XifbVbl::hwRemAbs(1671u, vVis, vTot, period) == 0ull);
    // Invalid geometry: 0
    assert(XifbVbl::hwRemAbs(100u, 100u, 100u, period) == 0ull);
    assert(XifbVbl::hwRemAbs(100u, 1600u, 1672u, 0ull) == 0ull);
    printf("PASS: test_hw_rem_abs\n");
}

static void test_plan_sleep_two_stage(void)
{
    uint64_t dl = 0ull;
    // 3.0 ms remaining -> Stage 1 sleep leaving 1.1 ms guard
    int st = XifbVbl::planSleep(10000000ull, 3000000ull,
                                XifbVbl::kStage1ThreshNs, XifbVbl::kStage1GuardNs,
                                XifbVbl::kStage2ThreshNs, XifbVbl::kStage2GuardNs, &dl);
    assert(st == 1);
    assert(dl == 10000000ull + (3000000ull - XifbVbl::kStage1GuardNs));

    // 1.1 ms remaining -> Stage 2 sleep leaving 0.40 ms guard (>55% lower spin vs 0.95 ms)
    st = XifbVbl::planSleep(11900000ull, 1100000ull,
                            XifbVbl::kStage1ThreshNs, XifbVbl::kStage1GuardNs,
                            XifbVbl::kStage2ThreshNs, XifbVbl::kStage2GuardNs, &dl);
    assert(st == 2);
    assert(dl == 11900000ull + (1100000ull - XifbVbl::kStage2GuardNs));

    // 0.45 ms remaining -> Fine catch directly (0)
    st = XifbVbl::planSleep(12550000ull, 450000ull,
                            XifbVbl::kStage1ThreshNs, XifbVbl::kStage1GuardNs,
                            XifbVbl::kStage2ThreshNs, XifbVbl::kStage2GuardNs, &dl);
    assert(st == 0);
    assert(XifbVbl::kStage2GuardNs <= 450000ull);
    printf("PASS: test_plan_sleep_two_stage\n");
}

static void test_fine_step_vblank_edge_no_early_break(void)
{
    const uint32_t vVis = 1600u, vTot = 1672u;
    const uint64_t period = 11111111ull;
    uint32_t edgeWaits = 0u, delayUs = 0u;
    // Right before VBlank (line 1599 -> 10 us)
    assert(XifbVbl::planFineStep(vVis - 1, vVis, vTot, period, &edgeWaits, &delayUs) == 1);
    assert(delayUs == 10u && edgeWaits == 0u);

    // At line 1600 BEFORE FRMCOUNT ticks: MUST keep polling (not break!) up to kEdgeMaxWaits
    for (uint32_t w = 0u; w < XifbVbl::kEdgeMaxWaits; ++w) {
        assert(XifbVbl::planFineStep(vVis, vVis, vTot, period, &edgeWaits, &delayUs) == 1);
        assert(delayUs == 10u && edgeWaits == w + 1u);
    }
    // Past kEdgeMaxWaits -> stop cleanly (0)
    assert(XifbVbl::planFineStep(vVis, vVis, vTot, period, &edgeWaits, &delayUs) == 0);

    // Last whole line within each time budget, at both 90 and 60 Hz.
    for (uint64_t ns : {period, uint64_t(16666667)}) {
        auto lines = [&](uint64_t budget) { return uint32_t(budget * vTot / ns); };
        auto step = [&](uint32_t left) {
            return XifbVbl::planFineStep(vVis - left, vVis, vTot, ns, &edgeWaits, &delayUs);
        };
        const auto fine = lines(XifbVbl::kFineMaxNs);
        const auto medium = lines(XifbVbl::kStage2ThreshNs);
        const auto near = lines(2 * XifbVbl::kPollNs);
        assert(step(fine + 1) == 2 && edgeWaits == 0);
        assert(step(fine) == 1 && delayUs == 50u);
        assert(step(medium + 1) == 1 && delayUs == 50u);
        assert(step(medium) == 1 && delayUs == 20u);
        assert(step(near + 1) == 1 && delayUs == 20u);
        assert(step(near) == 1 && delayUs == 10u);
    }
    printf("PASS: test_fine_step_vblank_edge_no_early_break\n");
}

// Simulate 300 consecutive 90.00 Hz VBlanks with XNU timer coalescing (+0..+1450 us on thread_call,
// +0..+350 us on IOLockSleepDeadline) AND 20 us hardware lag between line>=1600 and FRMCOUNT tick!
static void test_300_frames_xnu_coalescing_simulation(void)
{
    const uint64_t period = 11111111ull; // 90.00 Hz (409.31 MHz / 4547840 px)
    const uint32_t vVis = 1600u, vTot = 1672u;
    const uint64_t frmLagNs = 20000ull; // FRMCOUNT ticks 20 us after line hits 1600

    uint64_t lastAbs = 0ull;
    uint32_t lastC = 0u;
    uint64_t nextWake = period - XifbVbl::kEarlyNs;
    uint64_t maxJitterNs = 0ull;
    uint64_t maxSpinNs = 0ull;
    uint64_t totalSpinNs = 0ull;
    uint32_t firedFrames = 0u;

    for (uint32_t f = 1u; f <= 300u; ++f) {
        const uint64_t hwVbl = (uint64_t)f * period;
        const uint64_t hwFrmTick = hwVbl + frmLagNs;
        // Deterministic varying XNU coalescing jitter (0..1450 us on thread_call, 0..350 us on sleep)
        const uint64_t tcJitter = ((uint64_t)((f * 37u) % 30u)) * 50000ull; // 0..1450 us
        const uint64_t slJitter = ((uint64_t)((f * 19u) % 15u)) * 25000ull; // 0..350 us

        uint64_t now = nextWake + tcJitter;
        auto readLine = [&](uint64_t t) -> uint32_t {
            uint64_t mod = t % period;
            const uint64_t vblDur = ((uint64_t)(vTot - vVis) * period) / vTot;
            if (mod < vblDur)
                return vVis + (uint32_t)((mod * vTot) / period);
            return (uint32_t)(((mod - vblDur) * vTot) / period);
        };
        auto readC = [&](uint64_t t) -> uint32_t {
            if (t < frmLagNs) return 0u;
            return (uint32_t)((t - frmLagNs) / period);
        };

        uint32_t c = readC(now);
        uint32_t line = readLine(now);
        for (uint32_t step = 0u; step < XifbVbl::kMaxSleepSteps && c == lastC; ++step) {
            uint64_t rem = XifbVbl::hwRemAbs(line, vVis, vTot, period);
            uint64_t dl = 0ull;
            if (!XifbVbl::planSleep(now, rem, XifbVbl::kStage1ThreshNs, XifbVbl::kStage1GuardNs,
                                    XifbVbl::kStage2ThreshNs, XifbVbl::kStage2GuardNs, &dl))
                break;
            now = dl + slJitter;
            c = readC(now);
            line = readLine(now);
        }

        uint32_t edgeWaits = 0u;
        uint64_t spinNs = 0ull;
        for (uint32_t k = 0u; k < XifbVbl::kFineMaxIters && c == lastC; ++k) {
            c = readC(now);
            if (c != lastC) break;
            line = readLine(now);
            uint32_t delayUs = 0u;
            if (XifbVbl::planFineStep(line, vVis, vTot, period, &edgeWaits, &delayUs) != 1)
                break;
            now += (uint64_t)delayUs * 1000ull;
            spinNs += (uint64_t)delayUs * 1000ull;
            c = readC(now);
        }
        assert(c == f); // MUST catch every single frame (0 drops!)
        assert(now >= hwFrmTick);
        const uint64_t jitter = now - hwFrmTick;
        if (jitter > maxJitterNs) maxJitterNs = jitter;
        if (spinNs > maxSpinNs) maxSpinNs = spinNs;
        totalSpinNs += spinNs;
        // Phase-lock check: jitter relative to FRMCOUNT tick MUST be <= 50 us!
        assert(jitter <= 50000ull);
        // CPU efficiency check (0.9.39): >50% spin reduction vs 950 us old guard (max <= 550 us!)
        assert(spinNs <= 550000ull);

        lastC = c;
        lastAbs = hwVbl;
        firedFrames++;
        nextWake = XifbVbl::nextWakeAbs(false, true, true, now, lastAbs, period,
                                        XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                                        line, vVis, vTot);
    }
    assert(firedFrames == 300u);
    const uint64_t avgSpinUs = (totalSpinNs / 300ull) / 1000ull;
    assert(avgSpinUs <= 350ull); // >60% average spin reduction vs ~950 us budget!
    printf("PASS: test_300_frames_xnu_coalescing_simulation (maxJitter=%llu us, avgSpin=%llu us, maxSpin=%llu us)\n",
           (unsigned long long)(maxJitterNs / 1000ull),
           (unsigned long long)avgSpinUs,
           (unsigned long long)(maxSpinNs / 1000ull));
}

static void test_next_wake_safety(void)
{
    const uint64_t period = 11111000ull;
    // MMIO dead -> 50 ms backoff
    uint64_t n = XifbVbl::nextWakeAbs(true, false, false, 100000000ull, 90000000ull, period,
                                      XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                                      0u, 1600u, 1672u);
    assert(n == 100000000ull + XifbVbl::kBackoffNs);
    // Early wakeup with fire==false and pipeOn (line 500 -> ~7.3 ms away): schedules ~4.3 ms ahead, NOT 80 us!
    n = XifbVbl::nextWakeAbs(false, false, true, 100000000ull, 95000000ull, period,
                             XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                             500u, 1600u, 1672u);
    assert(n > 100000000ull + 4000000ull && n < 100000000ull + 4500000ull);
    // Inside VBlank (line 1610 in [1600..1672)) with fire==false: wraps across VBlank to next VBL - kEarlyNs (~8.5 ms), NOT 80 us!
    n = XifbVbl::nextWakeAbs(false, false, true, 100000000ull, 88000000ull, period,
                             XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                             1610u, 1600u, 1672u);
    assert(n > 100000000ull + 8000000ull && n < 100000000ull + 9000000ull);
    assert(XifbVbl::kEdgeMaxWaits == 64u);
    printf("PASS: test_next_wake_safety\n");
}

static void test_source_contracts(void)
{
    char *src = read_file_all("kexts/XeGfxIntelFB/intelfb.cpp");
    assert(strstr(src, "#include \"VblLogic.hpp\"") != nullptr);
    assert(strstr(src, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxIntelFB, \"0.9.71\"") != nullptr);
    assert(strstr(src, "XifbVbl::planSleep(") != nullptr);
    assert(strstr(src, "XifbVbl::planFineStep(") != nullptr);
    assert(strstr(src, "XifbVbl::nextWakeAbs(") != nullptr);
    assert(strstr(src, "if (line >= vVis) { c = rd(0x70040); break; }") == nullptr);
    free(src);
    char *plist = read_file_all("kexts/XeGfxIntelFB/Info.plist");
    assert(strstr(plist, "<string>0.9.71</string>") != nullptr);
    free(plist);
    printf("PASS: test_source_contracts\n");
}

int main(void)
{
    test_hw_rem_abs();
    test_plan_sleep_two_stage();
    test_fine_step_vblank_edge_no_early_break();
    test_300_frames_xnu_coalescing_simulation();
    test_next_wake_safety();
    test_source_contracts();
    printf("ALL XeGfxIntelFB VBL TESTS PASSED\n");
    return 0;
}

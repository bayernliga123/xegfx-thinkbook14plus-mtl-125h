// The rate controller against modelled encoders: size = cost * 2^(-qp / halving), with noise, cuts, still pictures, wrong frame rates.
#include "xevenc_bitstream.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { double rate, worst, qpLo, qpHi; } Run;
static Run play(int isAv1, int cbr, double announced, double real, int gop, int64_t bitrate, double key, double inter, int still, int cuts) {
    XeVEncRateCtrl rc; XeVEncFrameClock clock = {0};
    xevenc_rc_init(&rc, isAv1, true, 1920, 1080, announced, bitrate, cbr, -1.0, 0, 0);
    rc.gop = gop;
    const double k = isAv1 ? 28.0 : 6.0;
    double sent = 0.0, late = 0.0, second = 0.0, worst = 0.0, lo = 999.0, hi = 0.0;
    const int n = (int)(real * 20.0);
    srand(7);
    for (int i = 0; i < n; i++) {
        const double dt = i ? 1.0 / real : 0.0, fps = xevenc_frame_clock_tick(&clock, dt, announced);
        if (fabs(fps - rc.fps) > 0.1 * rc.fps) xevenc_rc_update_target(&rc, bitrate, cbr, -1.0, fps);
        xevenc_rc_advance(&rc, dt);
        const bool isKey = i % gop == 0, cut = cuts && i % cuts == cuts - 1;
        const int qp = xevenc_rc_next_qp(&rc, isKey);
        double scene = cuts && (i / cuts) & 1 ? 2.5 : 1.0;
        double bits = (isKey || cut ? key : inter * (still && i > n / 4 ? 0.02 : 1.0)) * scene * exp2(-qp / k) * (0.8 + 0.4 * rand() / RAND_MAX);
        size_t bytes = (size_t)(bits / 8.0);
        xevenc_rc_after_frame(&rc, bytes, bytes, isKey, qp, true);
        assert(isfinite(rc.debtBits) && isfinite(rc.curQp) && qp >= rc.minQp && qp <= rc.maxQp);
        sent += bits; second += bits;
        if (i > n / 2) { late += bits; if (!isKey && !cut) { if (qp < lo) lo = qp; if (qp > hi) hi = qp; } }
        if (i % (int)real == (int)real - 1) { if (second > worst) worst = second; second = 0.0; }
    }
    (void)sent;
    return (Run){ late / (n - n / 2 - 1) * real / (double)bitrate, worst / (double)bitrate, lo, hi };
}

/* Noise: the size falls faster with the quantiser than the model expects, and the first frames cost more than they were given.
 * Offline, no later second may fall far below the target; the whole must still meet it. */
static void noise(void) {
    double least[2];
    for (int offline = 0; offline < 2; offline++) {
        XeVEncRateCtrl rc; xevenc_rc_init(&rc, false, true, 1280, 720, 30, 4000000, false, -1.0, 0, 0);
        rc.gop = 60; rc.offline = offline;
        double second = 0.0, all = 0.0, low = 1e9;
        for (int i = 0; i < 600; i++) {
            xevenc_rc_advance(&rc, i ? 1.0 / 30.0 : 0.0);
            const bool isKey = i % 60 == 0; const int qp = xevenc_rc_next_qp(&rc, isKey);
            const size_t bytes = (size_t)((isKey ? 0.75e6 : 0.45e6) * exp2((26.0 - qp) / 4.5) / 8.0);
            xevenc_rc_after_frame(&rc, bytes, bytes, isKey, qp, true);
            second += bytes * 8.0; all += bytes * 8.0;
            if (i % 30 == 29) { if (i > 30 && second < low) low = second; second = 0.0; }
        }
        least[offline] = low / 4e6;
        printf("noise     %s least second %.2f, all %.2f\n", offline ? "offline" : "live   ", low / 4e6, all / 20.0 / 4e6);
        assert(all / 20.0 / 4e6 > 0.9 && all / 20.0 / 4e6 < 1.15);
    }
    assert(least[1] > 1.5 * least[0]);
}

static void accounting(void) {
    XeVEncRateCtrl rc;
    xevenc_rc_init(&rc, false, true, 1280, 720, 30, 3300000, true, -1, 0, 0);
    size_t total = 0;
    for (int i = 0; i <= 55; i++) {
        xevenc_rc_advance(&rc, i ? 1 / 27.5 : 0);
        size_t bytes = 100 + xevenc_rc_filler(&rc, 100, SIZE_MAX);
        xevenc_rc_after_frame(&rc, 100, bytes, false, 27, false);
        if (i) total += bytes;
    }
    assert(rc.frameCount == 56 && rc.interCost == 0);
    assert(total == 825000);
    xevenc_rc_advance(&rc, 600);
    assert(xevenc_rc_filler(&rc, 100, SIZE_MAX) == 412500 - 100);
    assert(xevenc_rc_filler(&rc, 100, 150) == 50 && !xevenc_rc_filler(&rc, 100, 99));

    xevenc_rc_init(&rc, false, true, 1280, 720, 30, 4000000, false, -1, 0, 0);
    xevenc_rc_after_frame(&rc, 50000, 50000, false, 26, false);
    xevenc_rc_advance(&rc, 1.0 / 30);
    assert(rc.debtBits > 266666 && rc.debtBits < 266667 && rc.interCost == 0);

    xevenc_rc_init(&rc, false, true, 1280, 720, 30, 3000000, true, -1, 0, 0);
    rc.interCost = 100000 * exp2(26.25 / 6);
    rc.curQp = 26;
    xevenc_rc_after_frame(&rc, 1000, 12500, false, 26, true);
    assert(fabs(rc.curQp - 26.25) < 1e-6 && rc.debtBits == 100000);
}

static void motion(void) {
    XeVEncRateCtrl rc;
    xevenc_rc_init(&rc, false, false, 1920, 1080, 30, 4000000, false, -1, 0, 0);
    const double costs[] = { 8e5 * exp2(26.0 / 6), 0.02 * 1.2e5 * exp2(26.0 / 6), 4e6 / 30 * exp2(35.0 / 6) };
    size_t first = 0;
    int lo = 51, hi = 0;
    for (int i = 0; i < 210; i++) {
        const bool key = i % rc.gop == 0;
        xevenc_rc_advance(&rc, 1.0 / 30);
        const int qp = xevenc_rc_next_qp(&rc, key);
        const double cost = costs[key ? 0 : i < 150 ? 1 : 2];
        size_t bytes = (size_t)(cost * exp2(-qp / 6.0) / 8);
        xevenc_rc_after_frame(&rc, bytes, bytes, key, qp, true);
        if (i >= 150 && i < 180) first += bytes * 8;
        if (i >= 180) {
            if (qp < lo) lo = qp;
            if (qp > hi) hi = qp;
        }
    }
    printf("motion    first %zu bits, second QP %d..%d\n", first, lo, hi);
    assert(first <= 6000000 && hi - lo <= 6);
}

int main(void) {
    noise();
    motion();
    Run slow = play(0, 0, 30, 1, 60, 4000000, 8e7, 4e7, 0, 0);
    printf("1 fps     rate %.4f qp %.0f..%.0f\n", slow.rate, slow.qpLo, slow.qpHi);
    assert(slow.rate > 0.9 && slow.rate < 1.1);
    XeVEncFrameClock clock = {0};
    for (int i = 0; i < 16; i++) assert(xevenc_frame_clock_tick(&clock, 1.0 / 30, 30) == 30);
    assert(xevenc_frame_clock_tick(&clock, 1, 30) == 30);
    assert(xevenc_frame_clock_tick(&clock, 600, 30) == 30);
    for (int i = 0; i < 4; i++) (void)xevenc_frame_clock_tick(&clock, 1, 30);
    assert(xevenc_frame_clock_tick(&clock, 1, 30) == 1);
    assert(xevenc_frame_clock_tick(&clock, 1.0 / 30, 30) == 30);
    accounting();
    assert(!xevenc_should_prepare(true, false, false));
    assert(xevenc_should_prepare(true, true, false));
    assert(xevenc_should_prepare(false, false, false));
    assert(!xevenc_should_prepare(false, true, true));
    assert(xevenc_wait_for_transfer(4999999999ULL, false));
    assert(!xevenc_wait_for_transfer(5000000000ULL, false));
    assert(!xevenc_wait_for_transfer(0, true));
    assert(xevenc_lost_reference(true, false, false));  /* first attempt */
    assert(xevenc_lost_reference(false, true, false));  /* pack or delivery */
    assert(!xevenc_lost_reference(false, true, true));
    assert(!xevenc_lost_reference(false, false, false));
    assert(xevenc_key_due(-1, 0.5, false, 2, 0, 60, 3));
    assert(xevenc_key_due(0, NAN, true, 2, 0, 60, 3));
    assert(xevenc_key_due(0, 0.5, false, 2, 0, 60, 60));
    assert(xevenc_key_due(0.01, NAN, false, 2, 0, 60, 60));
    assert(!xevenc_key_due(0.01, 0.6, false, 2, 0, 60, 60));
    assert(xevenc_key_due(0.01, 0.6, false, 2, 60, 60, 60));
    assert(xevenc_key_due(0.1, 2, false, 2, 0, 60, 20));
    for (int a = 0; a < 2; a++) for (int cbr = 0; cbr < 2; cbr++) {
        const double c = a ? exp2(108.0 / 28.0) : exp2(26.0 / 6.0); /* costs named by the size at QP 26 / QIndex 108 */
        Run r = play(a, cbr, 60, 60, 120, 8000000, 8e5 * c, 1.2e5 * c, 0, 0);
        printf("steady    rate %.2f worst second %.2f qp %.0f..%.0f\n", r.rate, r.worst, r.qpLo, r.qpHi);
        assert(r.rate > 0.93 && r.rate < 1.07 && r.worst < 1.5 && r.qpHi - r.qpLo <= (a ? 16 : 4));
        r = play(a, cbr, 30, 60, 120, 8000000, 8e5 * c, 1.2e5 * c, 0, 0);
        printf("30 for 60 rate %.2f worst second %.2f\n", r.rate, r.worst);
        assert(r.rate > 0.93 && r.rate < 1.07);
        r = play(a, cbr, 60, 24, 48, 4000000, 8e5 * c, 1.2e5 * c, 0, 0);
        printf("60 for 24 rate %.2f worst second %.2f\n", r.rate, r.worst);
        assert(r.rate > 0.93 && r.rate < 1.07);
        r = play(a, cbr, 60, 60, 1, 60000000, 8e5 * c, 1.2e5 * c, 0, 0);
        printf("all key   rate %.2f worst second %.2f\n", r.rate, r.worst);
        assert(r.rate > 0.93 && r.rate < 1.07);
        r = play(a, cbr, 60, 60, 120, 8000000, 6e6 * c, 1.2e5 * c, 1, 0);
        printf("still     rate %.2f worst second %.2f\n", r.rate, r.worst);
        assert(r.rate < 1.1 && r.worst < (cbr ? 1.6 : 2.2)); /* a key frame may take 1 or 1.5 seconds of the rate */
        r = play(a, cbr, 60, 60, 120, 8000000, 1.5e6 * c, 1.2e5 * c, 0, 45);
        printf("cuts      rate %.2f worst second %.2f qp %.0f..%.0f\n", r.rate, r.worst, r.qpLo, r.qpHi);
        assert(r.rate > 0.85 && r.rate < 1.15 && r.worst < 1.8);
        r = play(a, cbr, 60, 60, 100000, 8000000, 8e5 * c, 1.2e5 * c, 0, 0);
        assert(r.rate > 0.93 && r.rate < 1.07);
    }
    /* a new rate, a pause, unusable time stamps */
    XeVEncRateCtrl rc;
    xevenc_rc_init(&rc, false, true, 1280, 720, 30, 4000000, false, -1.0, 0, 0);
    assert(xevenc_rc_set_qp_bounds(&rc, 16, 40));
    assert(xevenc_frame_qp(&rc, 0, true) == 16 && xevenc_frame_qp(&rc, 49, false) == 40);
    assert(xevenc_frame_qp(&rc, 23, false) == 23);
    assert(xevenc_frame_qp(&rc, -1, true) == xevenc_rc_next_qp(&rc, true));
    assert(xevenc_rc_set_qp_bounds(&rc, 0, 0));
    xevenc_rc_after_frame(&rc, 40000, 40000, true, 24, true);
    xevenc_rc_after_frame(&rc, 20000, 20000, false, 26, true);
    xevenc_rc_update_target(&rc, 1000000, false, -1.0, 30);
    assert(rc.targetBitrate == 1000000);
    const double bad[] = { NAN, INFINITY, -1.0, 0.0, 1e9 };
    for (int i = 0; i < 5; i++) { xevenc_rc_advance(&rc, bad[i]); assert(isfinite(rc.debtBits)); (void)xevenc_rc_next_qp(&rc, i & 1); }
    xevenc_rc_advance(&rc, 600.0);
    assert(rc.debtBits >= -0.5 * 1000000);
    xevenc_rc_update_target(&rc, 0, false, 0.5, 30);
    assert(rc.targetBitrate == 0 && xevenc_rc_next_qp(&rc, false) == 28);
    xevenc_rc_update_target(&rc, 5000000, true, -1.0, 30);
    assert(rc.debtBits == 0.0);
    xevenc_rc_init(&rc, true, false, 1280, 720, 30, 0, false, -1, 32, 196);
    assert(xevenc_frame_qp(&rc, 1, false) == 32 && xevenc_frame_qp(&rc, 255, true) == 196);
    return 0;
}

#include <assert.h>

#include "xevenc_rate_limits.h"
#include "xevenc_bitstream.h"

/* Bytes of the fullest window of `seconds` that ends at frame i. */
static size_t fullest(const size_t *sent, int n, double fps, double seconds) {
    size_t most = 0;
    for (int i = 0; i < n; ++i) {
        size_t sum = 0;
        for (int k = i; k >= 0 && (i - k) / fps < seconds - 1e-9; --k) sum += sent[k];
        if (sum > most) most = sum;
    }
    return most;
}

int main(void) {
    XeVEncRateLimit limits[2] = {0};
    assert(!xevenc_rate_limit_set(&limits[0], NAN, 1.0));
    assert(!xevenc_rate_limit_set(&limits[0], 100, 0.0));
    assert(!xevenc_rate_limit_set(&limits[0], 100, INFINITY));
    assert(!xevenc_rate_limit_set(&limits[0], 0x1p63, 1.0));
    assert(xevenc_rate_limit_set(&limits[0], 100, 0.5));
    assert(xevenc_rate_limit_set(&limits[1], 120, 1.0));
    assert(xevenc_rate_limit_target(limits, 0) == 768);
    assert(xevenc_rate_limit_target(limits, 1800) == 768);
    assert(xevenc_rate_limit_target(limits, 500) == 500);
    assert(xevenc_rate_limit_peak(limits, 500) == 1600);
    assert(xevenc_rate_limit_peak(limits, 1800) == 1800);
    assert(xevenc_rate_limit_peak((XeVEncRateLimit[2]){{100, 1}, {120, 0.5}}, 0) == 1920);

    assert(xevenc_h264_named_level("H264_High_4_1") == 41);
    assert(xevenc_h264_named_level("H264_Main_AutoLevel") == 0);
    assert(xevenc_h264_named_level("H264_High_2_1") < 0);
    assert(xevenc_h264_named_level("H264_High_4_1x") < 0);
    assert(xevenc_h264_named_level("H264_High_x_4_1") < 0);
    assert(xevenc_h264_named_level("H264_Unknown_4_1") < 0);
    assert(xevenc_h264_fps(0, 1.0 / 120) == 120);
    assert(xevenc_h264_fps(24, 1.0 / 120) == 24 && xevenc_h264_fps(0, NAN) == 30);
    /* 1920x1080 is 120x68 macroblocks. A named level is a floor, subject to device support. */
    assert(xevenc_choose_h264_level(8160, 30, 20000000, false, 0, 52) == 40);
    assert(xevenc_choose_h264_level(8160, 30, 20000001, false, 40, 52) == 41);
    assert(xevenc_choose_h264_level(8160, 30, 25000000, true, 40, 52) == 40);
    assert(xevenc_choose_h264_level(8160, 30, 25000001, true, 40, 52) == 41);
    assert(xevenc_choose_h264_level(8160, 30, 62500000, true, 0, 52) == 41);
    assert(xevenc_choose_h264_level(8160, 30, 62500001, true, 41, 52) == 50);
    assert(xevenc_choose_h264_level(8160, 30, 62500001, true, 41, 42) == 42);
    assert(xevenc_choose_h264_level(8160, 30, 50000000, true, 50, 52) == 50);
    assert(xevenc_choose_h264_level(8160, 60, 0, false, 0, 52) == 42);
    assert(xevenc_choose_h264_level(8160, 120, 0, true, 0, 52) == 51);
    assert(xevenc_choose_h264_level(32400, 60, 300000000, true, 51, 52) == 52);
    assert(xevenc_choose_h264_level(32400, 60, 300000001, true, 0, 52) == 52);
    /* Past what the device names: 3840x2160 at 60, 4096x2160 and 4096x2304 at 30 on level 5.1 still encode. */
    assert(xevenc_choose_h264_level(32400, 60, 40000000, true, 0, 51) == 51);
    assert(xevenc_choose_h264_level(34560, 30, 40000000, true, 0, 51) == 51);
    assert(xevenc_choose_h264_level(36864, 30, 6000000, true, 41, 51) == 51);
    assert(xevenc_choose_h264_level(36864, 30, 6000000, true, 0, 0) < 0);
    assert(xevenc_choose_h264_level(3600, 30, 14000001, false, 31, 52) == 32);
    assert(xevenc_choose_h264_level(3600, 30, 0, true, 52, 41) == 41);
    assert(xevenc_choose_h264_level(396, 30, 768000, false, 13, 52) == 13);
    assert(xevenc_choose_h264_level(396, 30, 768001, false, 13, 52) == 30);

    /* Frame rate as announced (30), twice and half of it. Greedy: every frame takes all it may. Otherwise the frames ask for
     * what the rate control aims at, key frames for eight times as much, and must get it. */
    static size_t sent[600];
    size_t left;
    for (int greedy = 0; greedy < 2; ++greedy) {
        for (int rate = 15; rate <= 60; rate *= 2) {
            for (int w = 0; w < 3; ++w) {
                const double seconds = (double[]){ 0.1, 1.0, 10.0 }[w];
                XeVEncRateLimit l[2] = {0};
                assert(xevenc_rate_limit_set(&l[0], 1000000, seconds));
                assert(xevenc_rate_limit_set(&l[1], 3000000, seconds * 4));
                const double average = (double)xevenc_rate_limit_target(l, 0) / 8.0 / rate;
                XeVEncRateWindow window = {0};
                xevenc_rate_window_configure(&window, l);
                int cut = 0;
                for (int i = 0; i < 600; ++i) {
                    const bool key = i % 60 == 0;
                    const size_t may = xevenc_rate_window_allowance(&window, CMTimeMake(i, rate), 30.0, key, &left);
                    const size_t want = (size_t)(average * (key ? 8.0 : 52.0 / 59.0));
                    assert((greedy || may > 0) && may <= left);
                    sent[i] = greedy || want > may ? may : want;
                    cut += sent[i] < want;
                    xevenc_rate_window_record(&window, CMTimeMake(i, rate), sent[i]);
                }
                assert(fullest(sent, 600, rate, seconds) <= 1000000);
                assert(fullest(sent, 600, rate, seconds * 4) <= 3000000);
                if (!greedy && seconds >= 1.0) assert(cut <= 30);
                xevenc_rate_window_clear(&window);
            }
        }
    }

    XeVEncRateWindow window = {0};
    /* A key after 29 padded frames gets only its share of the remaining bytes. */
    XeVEncRateCtrl rc;
    xevenc_rc_init(&rc, false, false, 1280, 720, 30, 2400000, true, -1, 0, 0);
    xevenc_rate_window_configure(&window, (XeVEncRateLimit[2]){{375000, 1}});
    for (int i = 0; i < 29; i++) {
        CMTime pts = CMTimeMake(i, 30);
        xevenc_rate_window_allowance(&window, pts, 30, false, &left);
        xevenc_rc_advance(&rc, 1.0 / 30);
        size_t total = 100 + xevenc_rc_filler(&rc, 100, left);
        xevenc_rc_after_frame(&rc, 100, total, false, 24, false);
        xevenc_rate_window_record(&window, pts, total);
    }
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(29, 30), 30, true, &left) < 85000 && left == 85000);
    xevenc_rate_window_clear(&window);
    xevenc_rate_window_configure(&window, limits);
    xevenc_rate_window_record(&window, CMTimeMake(0, 4), 500); /* a frame that had to go out over the limit */
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(1, 4), 4.0, false, &left) == 0);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(4, 4), 4.0, false, &left) > 0);
    xevenc_rate_window_record(&window, CMTimeMake(4, 4), 90);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(0, 4), 4.0, true, &left) > 50); /* the clock went back: empty windows */
    assert(!window.head && !window.tail);
    xevenc_rate_window_configure(&window, (XeVEncRateLimit[2]){0});
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(7, 4), 4.0, false, &left) == SIZE_MAX);
    xevenc_rate_window_clear(&window);

    /* Mid-stream limit change must keep samples already in the window instead of resetting used bytes to 0. */
    XeVEncRateLimit midA[2] = {0}, midB[2] = {0};
    assert(xevenc_rate_limit_set(&midA[0], 1000, 1.0));
    assert(xevenc_rate_limit_set(&midB[0], 500, 1.0));
    assert(xevenc_rate_limit_set(&midB[1], 1200, 2.0));
    xevenc_rate_window_configure(&window, midA);
    xevenc_rate_window_record(&window, CMTimeMake(0, 10), 600);
    xevenc_rate_window_configure(&window, midB);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(5, 10), 10.0, false, &left) == 0 && left == 0);
    /* After 1.0s the 1s window expires, while the 2s window still accounts for the 600 bytes sent at t=0. */
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(10, 10), 10.0, false, &left) > 0 && left == 500);
    xevenc_rate_window_record(&window, CMTimeMake(10, 10), 500);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(15, 10), 10.0, false, &left) == 0 && left == 0);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(20, 10), 10.0, false, &left) > 0 && left == 500);
    xevenc_rate_window_clear(&window);

    assert(xevenc_rate_retry_qp(30, 51, 2000, 1000, false) == 37);
    assert(xevenc_rate_retry_qp(30, 51, 2000, 0, false) == 51);
    assert(xevenc_rate_retry_qp(100, 248, 2000, 1000, true) == 129);
    assert(xevenc_rate_retry_qp(50, 51, 1001, 1000, false) == 51);
    assert(xevenc_rate_retry_qp(30, 51, 0, 1000, false) == 31);
    assert(xevenc_rate_retry_qp(30, 51, 500, 1000, false) == 31);
    assert(xevenc_rate_retry_qp(51, 51, 2000, 1000, false) == 51);

    /* Unknown / invalid fps must not hand out the entire window or trigger UB. */
    XeVEncRateLimit one[2] = {0};
    assert(xevenc_rate_limit_set(&one[0], 10000, 1.0));
    const double badFps[] = { 0.0, -8.0, NAN, INFINITY };
    for (int i = 0; i < 4; ++i) {
        xevenc_rate_window_configure(&window, one);
        const size_t a = xevenc_rate_window_allowance(&window, CMTimeMake(0, 30), badFps[i], false, &left);
        assert(a > 0 && a < left && left == 10000);
        xevenc_rate_window_clear(&window);
    }

    /* Repeated timestamps keep counting toward the same window; record before backward jump resets cleanly. */
    xevenc_rate_window_configure(&window, one);
    xevenc_rate_window_record(&window, CMTimeMake(5, 10), 6000);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(5, 10), 30.0, false, &left) > 0 && left == 4000);
    xevenc_rate_window_record(&window, CMTimeMake(5, 10), 4000);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(5, 10), 30.0, false, &left) == 0 && left == 0);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(4, 10), 30.0, false, &left) > 0 && left == 10000);
    xevenc_rate_window_clear(&window);
    xevenc_rate_window_configure(&window, one);
    xevenc_rate_window_record(&window, CMTimeMake(5, 10), 6000);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(1, 10), 30.0, false, &left) > 0 && left == 10000);
    xevenc_rate_window_clear(&window);

    /* Reversed window durations (longer window first) and >200 Mbit/s / >4 GB window (64-bit, no 32-bit overflow). */
    XeVEncRateLimit wide[2] = {0};
    assert(xevenc_rate_limit_set(&wide[0], 6250000000.0, 200.0)); /* 250 Mbit/s over 200 s (> UINT32_MAX bytes) */
    assert(xevenc_rate_limit_set(&wide[1], 50000000.0, 1.0));     /* 400 Mbit/s over 1 s */
    assert(xevenc_rate_limit_target(wide, 0) == 200000000);       /* 80% of 250 Mbit/s */
    xevenc_rate_window_configure(&window, wide);
    const size_t aWide = xevenc_rate_window_allowance(&window, CMTimeMake(0, 30), 30.0, false, &left);
    assert(aWide > 0 && aWide <= left && left == 50000000u);
    xevenc_rate_window_record(&window, CMTimeMake(0, 30), 50000000u);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(15, 30), 30.0, false, &left) == 0 && left == 0);
    assert(xevenc_rate_window_allowance(&window, CMTimeMake(30, 30), 30.0, false, &left) > 0 && left == 50000000u);
    assert(xevenc_rate_window_allowance(&window, kCMTimeInvalid, 30.0, false, &left) == SIZE_MAX && left == SIZE_MAX);
    xevenc_rate_window_clear(&window);
}

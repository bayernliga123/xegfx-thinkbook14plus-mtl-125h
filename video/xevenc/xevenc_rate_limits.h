#ifndef XEVENC_RATE_LIMITS_H
#define XEVENC_RATE_LIMITS_H

#include <CoreMedia/CMTime.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

typedef struct {
    size_t bytes;
    double seconds;
} XeVEncRateLimit;

typedef struct XeVEncRateSample {
    struct XeVEncRateSample *next;
    CMTime dts;
    size_t bytes;
} XeVEncRateSample;

typedef struct {
    XeVEncRateLimit limits[2];
    XeVEncRateSample *head, *tail, *first[2];
    size_t used[2];
    CMTime lastDts;
} XeVEncRateWindow;

static inline bool xevenc_rate_limit_set(XeVEncRateLimit *limit, double bytes, double seconds) {
    if (!(bytes >= 1.0 && bytes < 0x1p63) || !isfinite(seconds) || seconds <= 0.0)
        return false;
    *limit = (XeVEncRateLimit){ (size_t)bytes, seconds };
    return true;
}

/* The level must cover the full window rates, before allowance for rate-control headroom. */
static inline double xevenc_rate_limit_peak(const XeVEncRateLimit limits[2], double average) {
    for (int i = 0; i < 2 && limits[i].bytes; ++i)
        average = fmax(average, (double)limits[i].bytes * 8.0 / limits[i].seconds);
    return average;
}

static inline int64_t xevenc_rate_limit_target(const XeVEncRateLimit limits[2], int64_t average) {
    for (int i = 0; i < 2 && limits[i].bytes; ++i) {
        /* 80 % of the limit: the average then gets about half of what the window allows a single frame. */
        double bits = (double)limits[i].bytes / limits[i].seconds * 6.4;
        if (bits < 0x1p63) {
            int64_t cap = bits >= 1.0 ? (int64_t)bits : 1;
            if (average <= 0 || average > cap) average = cap;
        }
    }
    return average;
}

static inline void xevenc_rate_window_clear(XeVEncRateWindow *window) {
    while (window->head) {
        XeVEncRateSample *sample = window->head;
        window->head = sample->next;
        free(sample);
    }
    *window = (XeVEncRateWindow){0};
}

static inline void xevenc_rate_window_configure(XeVEncRateWindow *window, const XeVEncRateLimit limits[2]) {
    if (limits[0].bytes == window->limits[0].bytes && limits[0].seconds == window->limits[0].seconds &&
        limits[1].bytes == window->limits[1].bytes && limits[1].seconds == window->limits[1].seconds)
        return;
    if (!limits[0].bytes) {
        xevenc_rate_window_clear(window);
        return;
    }
    size_t total = 0;
    for (XeVEncRateSample *sample = window->head; sample; sample = sample->next)
        total += sample->bytes;
    for (int i = 0; i < 2; ++i) {
        window->limits[i] = limits[i];
        window->first[i] = limits[i].bytes ? window->head : NULL;
        window->used[i] = limits[i].bytes ? total : 0;
    }
}

/* Bytes the frame at this DTS should take at most, and all that its windows have left. Each frame takes at most a fixed share of what its window has left, so the window
 * never runs out: with n frames in a window the steady size is 1/(n + n/8) of the limit. Key frames may take four shares. */
static inline size_t xevenc_rate_window_allowance(XeVEncRateWindow *window, CMTime dts, double fps, bool isKey,
                                                   size_t *outLeft) {
    if (!CMTIME_IS_NUMERIC(dts)) {
        if (outLeft) *outLeft = SIZE_MAX;
        return SIZE_MAX;
    }
    if (CMTIME_IS_NUMERIC(window->lastDts) &&
        (dts.epoch != window->lastDts.epoch || CMTimeCompare(dts, window->lastDts) < 0)) {
        /* The client restarted its clock: what was sent before says nothing about the new time line. */
        const XeVEncRateLimit limits[2] = { window->limits[0], window->limits[1] };
        xevenc_rate_window_clear(window);
        window->limits[0] = limits[0];
        window->limits[1] = limits[1];
    }
    window->lastDts = dts;
    const double effFps = (isfinite(fps) && fps > 0.0) ? (fps > 240.0 ? 240.0 : fps) : 30.0;
    size_t allowance = SIZE_MAX, least = SIZE_MAX;
    for (int i = 0; i < 2 && window->limits[i].bytes; ++i) {
        XeVEncRateSample *sample = window->first[i];
        /* A half-open interval excludes samples exactly one window behind this DTS. */
        while (sample && CMTimeGetSeconds(CMTimeSubtract(dts, sample->dts)) >= window->limits[i].seconds) {
            window->used[i] -= sample->bytes;
            sample = sample->next;
        }
        window->first[i] = sample;
        const size_t left = window->limits[i].bytes > window->used[i] ? window->limits[i].bytes - window->used[i] : 0;
        const double shares = 1.0 + effFps * window->limits[i].seconds / (isKey ? 32.0 : 8.0);
        const double rawShare = isfinite(shares) && shares >= 1.0 ? (double)left / shares : 0.0;
        size_t share = rawShare >= (double)left ? left : (size_t)rawShare;
        if (share > left) share = left;
        if (share < allowance) allowance = share;
        if (left < least) least = left;
    }
    while (window->head && window->head != window->first[0] && window->head != window->first[1]) {
        XeVEncRateSample *sample = window->head;
        window->head = sample->next;
        free(sample);
    }
    if (!window->head) window->tail = NULL;
    if (outLeft) *outLeft = least;
    return allowance;
}

static inline void xevenc_rate_window_record(XeVEncRateWindow *window, CMTime dts, size_t bytes) {
    if (!window->limits[0].bytes || !CMTIME_IS_NUMERIC(dts)) return;
    XeVEncRateSample *sample = malloc(sizeof(*sample));
    if (!sample) return;
    *sample = (XeVEncRateSample){ .dts = dts, .bytes = bytes };
    if (window->tail) window->tail->next = sample;
    else window->head = sample;
    window->tail = sample;
    if (!CMTIME_IS_NUMERIC(window->lastDts) ||
        (dts.epoch == window->lastDts.epoch && CMTimeCompare(dts, window->lastDts) > 0))
        window->lastDts = dts;
    for (int i = 0; i < 2 && window->limits[i].bytes; ++i) {
        if (!window->first[i]) window->first[i] = sample;
        window->used[i] += bytes;
    }
}

/* Quantiser for another try at a frame that came out larger than allowed. The size halves every 6 (H.26x) or 28 (AV1) steps. */
static inline int xevenc_rate_retry_qp(int qp, int maxQp, size_t bytes, size_t allowance, bool isAV1) {
    if (qp >= maxQp) return maxQp;
    if (bytes <= allowance) return qp + 1;
    const double steps = ceil((isAV1 ? 28.0 : 6.0) * log2((double)bytes / (allowance ? (double)allowance : 1.0))) + 1.0;
    return steps >= (double)(maxQp - qp) ? maxQp : qp + (int)steps;
}

#endif

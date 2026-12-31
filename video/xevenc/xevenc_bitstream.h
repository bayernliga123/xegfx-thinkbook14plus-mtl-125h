/*
 * xevenc_bitstream.h — Pure C11 Rate Control & Annex-B / AV1 OBU -> VideoToolbox Sample Packers
 * Target: Intel Core Ultra 5 125H (Meteor Lake Xe-LPM+ VDEnc, macOS Tahoe x86_64).
 *
 * Zero CoreMedia/Vulkan/FFmpeg dependencies so standalone ASan+UBSan unit & fuzz tests cover
 * every branch and malformed-input boundary.
 */
#ifndef XEVENC_BITSTREAM_H
#define XEVENC_BITSTREAM_H

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * 1. Userland 1-Pass Leaky-Bucket / Complexity Rate Controller (No-HuC VDEnc)
 * ============================================================================ */

typedef struct XeVEncRateCtrl {
    bool     isAv1;          /* false = H.264/HEVC (QP 10..51), true = AV1 (QIndex 8..248) */
    bool     isHevc;         /* distinguishes H.264 vs HEVC initial BPP curve */
    int      width;
    int      height;
    double   fps;
    int64_t  targetBitrate;  /* bits/sec; <= 0 means CQP / Quality mode */
    bool     cbr;
    double   quality;        /* [0.0..1.0], < 0 means unset */
    int      minQp;
    int      maxQp;

    double   curQp;          /* floating-point QP / QIndex of the last predicted frame */
    double   debtBits;       /* bits sent beyond the target so far; negative: saved */
    double   keyDebtBits;    /* the part of debtBits that is the last key frame, paid back until the next one is due */
    double   keyDebtStep;    /* what each following frame pays back of it */
    double   keyCost;        /* size a frame of this kind would have at QP / QIndex 0; 0 = not seen yet */
    double   interCost;
    int      gop;            /* frames between key frames */
    bool     offline;        /* nobody waits for the stream: a debt is paid back slowly, so that the picture stays even */
    bool     afterCut;
    uint64_t frameCount;
} XeVEncRateCtrl;

static inline int xevenc_clamp_int(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline double xevenc_clamp_double(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline double xevenc_rc_bpp_seed_qp(bool isAv1, bool isHevc,
                                           int width, int height,
                                           double fps, int64_t targetBitrate) {
    const double pixelsPerSec = (double)width * (double)height * fps;
    const double bpp = (pixelsPerSec > 0.0 && targetBitrate > 0)
        ? ((double)targetBitrate / pixelsPerSec) : 0.06;
    const double safeBpp = xevenc_clamp_double(bpp, 0.002, 4.0);
    if (isAv1)  return 108.0 - 28.0 * log2(safeBpp / 0.045);
    if (isHevc) return 26.0 - 6.0 * log2(safeBpp / 0.050);
    return 24.0 - 6.0 * log2(safeBpp / 0.070);
}

static inline double xevenc_rc_quality_seed_qp(bool isAv1, double quality) {
    const double q = (isfinite(quality) && quality >= 0.0 && quality <= 1.0) ? quality : 0.65;
    return isAv1 ? (200.0 - 172.0 * q) : (42.0 - 28.0 * q);
}

/* Steps of QP / QIndex that halve the size of a frame. */
static inline double xevenc_rc_halving(const XeVEncRateCtrl *rc) { return rc->isAv1 ? 28.0 : 6.0; }

/* Key frames are coded a little finer: every frame up to the next one is predicted from them. */
static inline double xevenc_rc_key_gain(const XeVEncRateCtrl *rc) { return rc->isAv1 ? 10.0 : 2.0; }

static inline void xevenc_rc_init(XeVEncRateCtrl *rc,
                                  bool isAv1, bool isHevc,
                                  int width, int height,
                                  double fps,
                                  int64_t targetBitrate,
                                  bool cbr,
                                  double quality,
                                  int minQpOverride,
                                  int maxQpOverride) {
    if (!rc) return;
    memset(rc, 0, sizeof(*rc));
    rc->isAv1 = isAv1;
    rc->isHevc = isHevc;
    rc->width = width > 0 ? width : 1280;
    rc->height = height > 0 ? height : 720;
    rc->fps = (isfinite(fps) && fps >= 1.0 && fps <= 240.0) ? fps : 30.0;
    rc->targetBitrate = targetBitrate > 0 ? targetBitrate : 0;
    rc->cbr = cbr;
    rc->quality = isfinite(quality) ? quality : -1.0;
    rc->gop = (int)llround(rc->fps * 2.0);

    const int hwMin = isAv1 ? 8 : 10;
    const int hwMax = isAv1 ? 248 : 51;
    rc->minQp = (minQpOverride > 0) ? xevenc_clamp_int(minQpOverride, hwMin, hwMax) : hwMin;
    rc->maxQp = (maxQpOverride > 0) ? xevenc_clamp_int(maxQpOverride, rc->minQp, hwMax) : hwMax;

    if (rc->targetBitrate > 0) {
        rc->curQp = xevenc_clamp_double(
            xevenc_rc_bpp_seed_qp(isAv1, isHevc, rc->width, rc->height, rc->fps, rc->targetBitrate),
            (double)rc->minQp, (double)rc->maxQp);
    } else {
        rc->curQp = xevenc_clamp_double(
            xevenc_rc_quality_seed_qp(isAv1, rc->quality),
            (double)rc->minQp, (double)rc->maxQp);
    }
}

/*
 * P2-1: Runtime MinAllowedFrameQP / MaxAllowedFrameQP update (serialized on encodeQueue).
 * Returns true if the effective clamped [minQp, maxQp] bounds changed.
 */
static inline bool xevenc_rc_set_qp_bounds(XeVEncRateCtrl *rc, int minQpOverride, int maxQpOverride) {
    if (!rc) return false;
    const int hwMin = rc->isAv1 ? 8 : 10;
    const int hwMax = rc->isAv1 ? 248 : 51;
    const int newMin = (minQpOverride > 0) ? xevenc_clamp_int(minQpOverride, hwMin, hwMax) : hwMin;
    const int newMax = (maxQpOverride > 0) ? xevenc_clamp_int(maxQpOverride, newMin, hwMax) : hwMax;
    const bool changed = (rc->minQp != newMin || rc->maxQp != newMax);
    rc->minQp = newMin;
    rc->maxQp = newMax;
    if (isfinite(rc->curQp)) {
        rc->curQp = xevenc_clamp_double(rc->curQp, (double)rc->minQp, (double)rc->maxQp);
    }
    return changed;
}

/*
 * P1-5: Pure validation helper for VK_QUERY_TYPE_VIDEO_ENCODE_FEEDBACK_KHR with
 * VK_QUERY_RESULT_WITH_STATUS_BIT_KHR (status == 1 == VK_QUERY_RESULT_STATUS_COMPLETE_KHR).
 */
static inline bool xevenc_encode_feedback_valid(int32_t queryStatus,
                                                uint64_t qOff,
                                                uint64_t qBytes,
                                                uint64_t bitstreamCap) {
    return (queryStatus == 1 /* VK_QUERY_RESULT_STATUS_COMPLETE_KHR */) &&
           (qBytes > 0u) &&
           (qOff <= bitstreamCap) &&
           (qBytes <= bitstreamCap - qOff);
}

/*
 * Thread-safe runtime RC reconfiguration (called serialized on encodeQueue).
 * Handles Quality->Bitrate, Bitrate->Quality, and Bitrate->Bitrate switches without NaN / div-by-0.
 */
static inline void xevenc_rc_update_target(XeVEncRateCtrl *rc,
                                           int64_t newBitrate,
                                           bool newCbr,
                                           double newQuality,
                                           double newFps) {
    if (!rc) return;
    if (isfinite(newFps) && newFps >= 1.0 && newFps <= 240.0)
        rc->fps = newFps;

    const int64_t target = newBitrate > 0 ? newBitrate : 0;
    const bool cbr = (target > 0) ? newCbr : false;
    const double q = isfinite(newQuality) ? newQuality : -1.0;

    if (target > 0) {
        if (rc->targetBitrate <= 0) {
            rc->debtBits = rc->keyDebtBits = rc->keyDebtStep = 0.0;
        } else if (rc->targetBitrate != target) {
            /* What was sent at the old rate weighs as much time as before at the new one. */
            const double scale = (double)target / (double)rc->targetBitrate;
            rc->debtBits *= scale;
            rc->keyDebtBits *= scale;
            rc->keyDebtStep *= scale;
        }
        if (!isfinite(rc->curQp))
            rc->curQp = xevenc_rc_bpp_seed_qp(rc->isAv1, rc->isHevc, rc->width, rc->height, rc->fps, target);
        rc->targetBitrate = target;
        rc->cbr = cbr;
        rc->quality = q;
        rc->curQp = xevenc_clamp_double(rc->curQp, (double)rc->minQp, (double)rc->maxQp);
    } else {
        const bool changed = (rc->targetBitrate > 0) || (rc->quality != q);
        rc->targetBitrate = 0;
        rc->cbr = false;
        rc->quality = q;
        if (changed || !isfinite(rc->curQp)) {
            rc->curQp = xevenc_clamp_double(
                xevenc_rc_quality_seed_qp(rc->isAv1, q),
                (double)rc->minQp, (double)rc->maxQp);
        }
    }
}

static inline bool xevenc_should_prepare(bool opened, bool lost, bool hung) {
    return !hung && (!opened || lost);
}

#define XEVENC_VK_WAIT_TIMEOUT_NS (5ULL * 1000000000ULL)

static inline bool xevenc_wait_for_transfer(uint64_t elapsedNs, bool invalidated) {
    return !invalidated && elapsedNs < XEVENC_VK_WAIT_TIMEOUT_NS;
}

static inline bool xevenc_lost_reference(bool key, bool coded, bool droppable) {
    return key || (coded && !droppable);
}

static inline bool xevenc_key_due(double sinceLast, double sinceKey, bool newEpoch, double duration,
                                  int interval, int gop, int64_t frames) {
    if (newEpoch || sinceLast < 0 || sinceKey < 0) return true;
    const bool timed = duration > 0 && isfinite(sinceKey) && sinceKey > 0;
    const bool byTime = timed && interval <= 0 && gop > 1 && isfinite(sinceLast) && sinceLast > 0;
    return (!byTime && frames >= gop) || (timed && sinceKey >= duration);
}

/* Frame rate as the time stamps show it. */
typedef struct {
    double   mean;  /* seconds between frames */
    uint32_t count;
    uint32_t slow;
} XeVEncFrameClock;

/* The frame rate to plan with: the announced one, unless the last frames came at least a tenth faster or slower. */
static inline double xevenc_frame_clock_tick(XeVEncFrameClock *clock, double seconds, double announced) {
    /* Keep pauses out of the normal mean. Four slow intervals confirm a sparse source. */
    if (seconds > 0.5 && seconds <= 4.0) {
        if (clock->slow < 4u) clock->slow++;
        if (clock->slow == 4u) return fmax(1.0, 1.0 / seconds);
    } else {
        clock->slow = 0;
    }
    if (seconds > 0.0 && seconds <= 0.5) {
        clock->count++;
        clock->mean += (seconds - clock->mean) / (double)(clock->count < 16u ? clock->count : 16u);
    }
    if (clock->count < 4u) return announced;
    const double seen = xevenc_clamp_double(1.0 / clock->mean, 1.0, 240.0);
    return fabs(seen / announced - 1.0) > 0.1 ? seen : announced;
}

/* Called before each frame with the time since the one before it (0 or less: unknown). The frame rate a client announces
 * is often not the one it delivers, and a screen recording has none: the budget follows the time stamps. */
static inline void xevenc_rc_advance(XeVEncRateCtrl *rc, double seconds) {
    if (!rc || rc->targetBitrate <= 0 || rc->frameCount == 0) return;
    if (!(seconds > 0.0 && seconds < 3600.0)) seconds = 1.0 / rc->fps;
    /* Filler restores one nominal frame of debt. Keep the extra elapsed time until then, at most one second in total. */
    const double rate = (double)rc->targetBitrate;
    const double floorBits = rc->cbr ? rate * fmin(0.0, 1.0 / rc->fps - fmin(seconds, 1.0)) : -0.5 * rate;
    rc->debtBits -= rate * seconds;
    if (rc->debtBits < floorBits) rc->debtBits = floorBits;
    const double step = rc->keyDebtStep * seconds * rc->fps;
    rc->keyDebtBits = rc->keyDebtBits > step ? rc->keyDebtBits - step : 0.0;
}

/*
 * One quantiser for all frames of a key frame interval is what looks steady, so a key frame is chosen with the frames that
 * follow it: together they take the budget of the interval, whatever the key frame costs. Each predicted frame then aims at
 * its share, corrected by what the frames before it took too much or too little.
 */
static inline double xevenc_rc_plan_qp(const XeVEncRateCtrl *rc, bool isKeyFrame) {
    const double k = xevenc_rc_halving(rc), gain = xevenc_rc_key_gain(rc);
    double qp = isfinite(rc->curQp) ? rc->curQp : (rc->isAv1 ? 108.0 : 26.0);
    if (rc->targetBitrate > 0 && (isKeyFrame ? rc->keyCost : rc->interCost) > 0.0) {
        const double rate = (double)rc->targetBitrate, frameBits = rate / rc->fps;
        /* Time in which a debt is paid back, in frames. */
        const double window = fmax(rc->fps * (rc->cbr ? 0.5 : rc->offline ? 4.0 : 1.0), 1.0);
        const double debt = rc->debtBits - rc->keyDebtBits;
        if (isKeyFrame) {
            const double interCost = rc->interCost > 0.0 ? rc->interCost : rc->keyCost / 8.0;
            const double n = xevenc_clamp_double((double)rc->gop, 1.0, fmax(rc->fps * 4.0, 1.0));
            const double budget = fmax(n * frameBits - rc->debtBits * fmin(1.0, n / window), 0.25 * n * frameBits);
            qp = k * log2((rc->keyCost * exp2(gain / k) + (n - 1.0) * interCost) / budget) - gain;
            /* No key frame longer than 1.5 seconds (one at a constant rate), as far as its size can be foreseen. */
            const double most = fmax(rate * (rc->cbr ? 1.0 : 1.5), frameBits);
            const double least = k * log2(rc->keyCost / most);
            if (qp < least) qp = least;
        } else {
            const double share = frameBits - rc->keyDebtStep * (rc->keyDebtBits > 0.0 ? 1.0 : 0.0);
            const double bits = xevenc_clamp_double(share - debt / window, 0.2 * frameBits, 4.0 * frameBits);
            const double want = k * log2(rc->interCost / bits);
            qp = xevenc_clamp_double(want, qp - k / 4.0, qp + k / (debt > 0.25 * rate ? 1.5 : 3.0));
        }
    } else if (isKeyFrame) {
        qp -= gain;
    }
    return xevenc_clamp_double(qp, (double)rc->minQp, (double)rc->maxQp);
}

static inline int xevenc_rc_next_qp(const XeVEncRateCtrl *rc, bool isKeyFrame) {
    return rc ? xevenc_clamp_int((int)llround(xevenc_rc_plan_qp(rc, isKeyFrame)), rc->minQp, rc->maxQp) : 24;
}

static inline int xevenc_frame_qp(const XeVEncRateCtrl *rc, int frameQp, bool key) {
    return frameQp < 0 ? xevenc_rc_next_qp(rc, key) : xevenc_clamp_int(frameQp, rc->minQp, rc->maxQp);
}

/* Bytes a constant rate has to add to a frame of this size so that the rate does not fall. */
static inline size_t xevenc_rc_filler(const XeVEncRateCtrl *rc, size_t encodedBytes, size_t left) {
    if (!rc->cbr || rc->targetBitrate <= 0 || encodedBytes >= left) return 0u;
    const double budget = (double)rc->targetBitrate / rc->fps - rc->debtBits;
    size_t total = budget > 0.0 ? (size_t)fmin(budget / 8.0, 1u << 27) : 0u;
    if (total > left) total = left;
    return total > encodedBytes ? total - encodedBytes : 0u;
}

static inline void xevenc_rc_after_frame(XeVEncRateCtrl *rc, size_t encodedBytes, size_t totalBytes,
                                         bool isKeyFrame, int qp, bool ownQp) {
    if (!rc) return;
    rc->frameCount++;
    if (rc->targetBitrate <= 0) return;

    const double plan = ownQp ? xevenc_rc_plan_qp(rc, isKeyFrame) : 0.0;
    rc->debtBits += (double)totalBytes * 8.0;
    if (!ownQp) return;
    const double k = xevenc_rc_halving(rc);
    const double bits = fmax((double)encodedBytes * 8.0, 1.0), cost = bits * exp2((double)qp / k);
    const double frameBits = (double)rc->targetBitrate / rc->fps;
    /* A scene cut makes one predicted frame as large as a key frame and says nothing about the ones after it. */
    const bool cut = !isKeyFrame && !rc->afterCut && rc->interCost > 0.0 && cost > rc->interCost * 4.0;
    if (isKeyFrame || cut) {
        const double n = xevenc_clamp_double((double)rc->gop, 1.0, fmax(rc->fps * 4.0, 1.0));
        rc->keyDebtBits = fmax(rc->keyDebtBits + bits - frameBits, 0.0);
        rc->keyDebtStep = fmin(rc->keyDebtBits / n, 0.7 * frameBits);
    }
    if (isKeyFrame) {
        rc->keyCost = rc->keyCost > 0.0 ? rc->keyCost * 0.3 + cost * 0.7 : cost;
        rc->curQp = xevenc_clamp_double((double)qp + xevenc_rc_key_gain(rc), (double)rc->minQp, (double)rc->maxQp);
    } else {
        if (rc->afterCut && cost > rc->interCost * 4.0) {
            /* Two expensive pictures in a row confirm a new scene. */
            rc->interCost = cost;
        } else if (!cut) {
            const double seen = rc->interCost > 0.0 ? fmin(cost, rc->interCost * 4.0) : cost;
            rc->interCost = rc->interCost > 0.0 ? rc->interCost * 0.7 + seen * 0.3 : seen;
        }
        /* The plan has fractions, the frame has not; keep them unless the frame was coded again with another quantiser. */
        rc->curQp = (int)llround(plan) == qp ? plan : (double)qp;
        /* After a still, start the next picture at the measured cost instead of climbing from the QP floor. */
        if (cut && qp == rc->minQp && bits > frameBits)
            rc->curQp = fmin(rc->maxQp, k * log2(cost / frameBits));
    }
    rc->afterCut = cut;
}

/* Supported H.264 levels, Table A-1. MaxBR is in units of 1000 bits/s (1250 for High). */
static const struct { int name, maxFS, maxMBPS, maxBR; } xevenc_h264_levels[] = {
    { 13,   396,   11880,    768 }, { 30,  1620,   40500,  10000 },
    { 31,  3600,  108000,  14000 }, { 32,  5120,  216000,  20000 },
    { 40,  8192,  245760,  20000 }, { 41,  8192,  245760,  50000 },
    { 42,  8704,  522240,  50000 }, { 50, 22080,  589824, 135000 },
    { 51, 36864,  983040, 240000 }, { 52, 36864, 2073600, 240000 }
};

/* Zero means AutoLevel, negative means unsupported. */
static inline int xevenc_h264_named_level(const char *s) {
    static const char *const kinds[] = { "H264_Baseline_", "H264_ConstrainedBaseline_", "H264_Main_", "H264_High_", "H264_ConstrainedHigh_" };
    for (size_t i = 0; i < sizeof kinds / sizeof kinds[0]; i++) {
        const size_t n = strlen(kinds[i]);
        if (strncmp(s, kinds[i], n)) continue;
        s += n;
        if (!strcmp(s, "AutoLevel")) return 0;
        if (strlen(s) != 3 || s[1] != '_') return -1;
        for (size_t j = 0; j < sizeof xevenc_h264_levels / sizeof xevenc_h264_levels[0]; j++) {
            const int name = xevenc_h264_levels[j].name;
            if (s[0] == '0' + name / 10 && s[2] == '0' + name % 10) return name;
        }
        break;
    }
    return -1;
}

static inline double xevenc_h264_fps(double announced, double duration) {
    if (announced >= 1.0 && announced <= 240.0) return announced;
    return duration >= 1.0 / 240.0 && duration <= 1.0 ? 1.0 / duration : 30.0;
}

static inline int xevenc_choose_h264_level(int mbs, double fps, double rate, bool high, int named, int maxLevel) {
    const int floor = named > maxLevel ? maxLevel : named;
    for (size_t i = 0; i < sizeof xevenc_h264_levels / sizeof xevenc_h264_levels[0]; i++) {
        const int level = xevenc_h264_levels[i].name;
        if (level >= floor && level <= maxLevel && mbs <= xevenc_h264_levels[i].maxFS &&
            mbs * fps <= xevenc_h264_levels[i].maxMBPS && rate <= xevenc_h264_levels[i].maxBR * (high ? 1250 : 1000))
            return level;
    }
    return maxLevel > 0 ? maxLevel : -1; /* past every level (4K at 60 on a level 5.1 device): name the highest, still encode */
}

/* ============================================================================
 * 2. Annex-B Start-Code Scanner & H.264 / HEVC -> AVCC / HVCC Packer
 * ============================================================================ */

static inline bool xevenc_find_start_code(const uint8_t *buf, size_t len, size_t pos,
                                          size_t *outScPos, size_t *outScLen) {
    if (!buf || pos >= len) return false;
    for (size_t i = pos; i + 2u < len; i++) {
        if (buf[i] == 0x00u && buf[i + 1u] == 0x00u) {
            if (buf[i + 2u] == 0x01u) {
                *outScPos = i;
                *outScLen = 3u;
                return true;
            }
            if (i + 3u < len && buf[i + 2u] == 0x00u && buf[i + 3u] == 0x01u) {
                *outScPos = i;
                *outScLen = 4u;
                return true;
            }
        }
    }
    return false;
}

static inline void xevenc_be32_write(uint8_t dst[4], uint32_t v) {
    dst[0] = (uint8_t)((v >> 24) & 0xFFu);
    dst[1] = (uint8_t)((v >> 16) & 0xFFu);
    dst[2] = (uint8_t)((v >> 8) & 0xFFu);
    dst[3] = (uint8_t)(v & 0xFFu);
}

typedef struct XeVEncH264PackResult {
    size_t         outLen;
    bool           isKeyframe;
    const uint8_t *sps;
    size_t         spsLen;
    const uint8_t *pps;
    size_t         ppsLen;
    size_t         vclNals;
} XeVEncH264PackResult;

/*
 * Convert H.264 Annex-B bitstream into 4-byte length-prefixed AVCC sample payload.
 * Extracts latest SPS (7) / PPS (8) pointers into src, strips AUD (9) / Filler (12) / SPS / PPS.
 */
static inline bool xevenc_h264_annexb_to_avcc(const uint8_t *src, size_t srcLen,
                                              uint8_t *dst, size_t dstCap,
                                              XeVEncH264PackResult *res) {
    if (!src || !dst || !res || srcLen == 0u) return false;
    memset(res, 0, sizeof(*res));

    size_t scPos = 0u, scLen = 0u;
    if (!xevenc_find_start_code(src, srcLen, 0u, &scPos, &scLen))
        return false;

    size_t outPos = 0u;
    size_t cur = scPos + scLen;
    while (cur < srcLen) {
        size_t nextScPos = 0u, nextScLen = 0u;
        bool hasNext = xevenc_find_start_code(src, srcLen, cur, &nextScPos, &nextScLen);
        size_t nalEnd = hasNext ? nextScPos : srcLen;
        while (nalEnd > cur && src[nalEnd - 1u] == 0x00u)
            nalEnd--;

        if (nalEnd > cur) {
            const uint8_t *nal = src + cur;
            const size_t nalLen = nalEnd - cur;
            const uint8_t nalType = nal[0] & 0x1Fu;

            if (nalType == 7u) {
                res->sps = nal;
                res->spsLen = nalLen;
            } else if (nalType == 8u) {
                res->pps = nal;
                res->ppsLen = nalLen;
            } else if (nalType == 9u || nalType == 12u) {
                /* Drop AUD and Vulkan alignment Filler NALs from MP4/AVCC sample payload */
            } else {
                if (nalType == 5u) res->isKeyframe = true;
                if (nalType >= 1u && nalType <= 5u) res->vclNals++;
                if (nalLen > (size_t)UINT32_MAX || outPos + 4u + nalLen > dstCap)
                    return false;
                xevenc_be32_write(dst + outPos, (uint32_t)nalLen);
                memcpy(dst + outPos + 4u, nal, nalLen);
                outPos += 4u + nalLen;
            }
        }
        if (!hasNext) break;
        cur = nextScPos + nextScLen;
    }

    res->outLen = outPos;
    return outPos > 0u;
}

/* Extract SPS (7) & PPS (8) pointers from Annex-B bytes (e.g. vkGetEncodedVideoSessionParametersKHR). */
static inline bool xevenc_extract_h264_param_sets(const uint8_t *src, size_t srcLen,
                                                  const uint8_t **outSps, size_t *outSpsLen,
                                                  const uint8_t **outPps, size_t *outPpsLen) {
    if (!src || srcLen == 0u || !outSps || !outSpsLen || !outPps || !outPpsLen) return false;
    *outSps = NULL; *outSpsLen = 0u;
    *outPps = NULL; *outPpsLen = 0u;

    size_t scPos = 0u, scLen = 0u;
    if (!xevenc_find_start_code(src, srcLen, 0u, &scPos, &scLen))
        return false;

    size_t cur = scPos + scLen;
    while (cur < srcLen) {
        size_t nextScPos = 0u, nextScLen = 0u;
        bool hasNext = xevenc_find_start_code(src, srcLen, cur, &nextScPos, &nextScLen);
        size_t nalEnd = hasNext ? nextScPos : srcLen;
        while (nalEnd > cur && src[nalEnd - 1u] == 0x00u)
            nalEnd--;
        if (nalEnd > cur) {
            const uint8_t *nal = src + cur;
            const size_t nalLen = nalEnd - cur;
            const uint8_t nalType = nal[0] & 0x1Fu;
            if (nalType == 7u) { *outSps = nal; *outSpsLen = nalLen; }
            else if (nalType == 8u) { *outPps = nal; *outPpsLen = nalLen; }
        }
        if (!hasNext) break;
        cur = nextScPos + nextScLen;
    }
    return (*outSps != NULL && *outSpsLen >= 4u && *outPps != NULL && *outPpsLen >= 1u);
}

/* Build ISO/IEC 14496-15 avcC atom from single SPS & PPS NAL units. */
static inline size_t xevenc_build_avcc_atom(const uint8_t *sps, size_t spsLen,
                                            const uint8_t *pps, size_t ppsLen,
                                            uint8_t *out, size_t outCap) {
    if (!sps || !pps || !out || spsLen < 4u || spsLen > 65535u || ppsLen < 1u || ppsLen > 65535u)
        return 0u;
    const size_t need = 11u + spsLen + ppsLen;
    if (need > outCap) return 0u;

    size_t p = 0u;
    out[p++] = 0x01u;            /* configurationVersion */
    out[p++] = sps[1];           /* AVCProfileIndication */
    out[p++] = sps[2];           /* profile_compatibility */
    out[p++] = sps[3];           /* AVCLevelIndication */
    out[p++] = 0xFFu;            /* lengthSizeMinusOne = 3 (4-byte NAL length) */
    out[p++] = 0xE1u;            /* numOfSequenceParameterSets = 1 */
    out[p++] = (uint8_t)((spsLen >> 8) & 0xFFu);
    out[p++] = (uint8_t)(spsLen & 0xFFu);
    memcpy(out + p, sps, spsLen);
    p += spsLen;
    out[p++] = 0x01u;            /* numOfPictureParameterSets = 1 */
    out[p++] = (uint8_t)((ppsLen >> 8) & 0xFFu);
    out[p++] = (uint8_t)(ppsLen & 0xFFu);
    memcpy(out + p, pps, ppsLen);
    p += ppsLen;
    return p;
}

typedef struct XeVEncHEVCPackResult {
    size_t         outLen;
    bool           isKeyframe;
    const uint8_t *vps;
    size_t         vpsLen;
    const uint8_t *sps;
    size_t         spsLen;
    const uint8_t *pps;
    size_t         ppsLen;
    size_t         vclNals;
} XeVEncHEVCPackResult;

/*
 * Convert HEVC Annex-B bitstream into 4-byte length-prefixed HVCC sample payload.
 * Extracts VPS (32) / SPS (33) / PPS (34), strips AUD (35) / FD_NUT (38) / param sets.
 */
static inline bool xevenc_hevc_annexb_to_hvcc(const uint8_t *src, size_t srcLen,
                                              uint8_t *dst, size_t dstCap,
                                              XeVEncHEVCPackResult *res) {
    if (!src || !dst || !res || srcLen == 0u) return false;
    memset(res, 0, sizeof(*res));

    size_t scPos = 0u, scLen = 0u;
    if (!xevenc_find_start_code(src, srcLen, 0u, &scPos, &scLen))
        return false;

    size_t outPos = 0u;
    size_t cur = scPos + scLen;
    while (cur < srcLen) {
        size_t nextScPos = 0u, nextScLen = 0u;
        bool hasNext = xevenc_find_start_code(src, srcLen, cur, &nextScPos, &nextScLen);
        size_t nalEnd = hasNext ? nextScPos : srcLen;
        while (nalEnd > cur && src[nalEnd - 1u] == 0x00u)
            nalEnd--;

        if (nalEnd > cur + 1u) {
            const uint8_t *nal = src + cur;
            const size_t nalLen = nalEnd - cur;
            const uint8_t nalType = (nal[0] >> 1) & 0x3Fu;

            if (nalType == 32u) {
                res->vps = nal;
                res->vpsLen = nalLen;
            } else if (nalType == 33u) {
                res->sps = nal;
                res->spsLen = nalLen;
            } else if (nalType == 34u) {
                res->pps = nal;
                res->ppsLen = nalLen;
            } else if (nalType == 35u || nalType == 38u) {
                /* Drop AUD and Filler Data NALs */
            } else {
                if (nalType >= 16u && nalType <= 21u) res->isKeyframe = true;
                if (nalType <= 31u) res->vclNals++;
                if (nalLen > (size_t)UINT32_MAX || outPos + 4u + nalLen > dstCap)
                    return false;
                xevenc_be32_write(dst + outPos, (uint32_t)nalLen);
                memcpy(dst + outPos + 4u, nal, nalLen);
                outPos += 4u + nalLen;
            }
        }
        if (!hasNext) break;
        cur = nextScPos + nextScLen;
    }

    res->outLen = outPos;
    return outPos > 0u;
}

/* Extract VPS (32) / SPS (33) / PPS (34) pointers from Annex-B bytes (vkGetEncodedVideoSessionParametersKHR). */
static inline bool xevenc_extract_hevc_param_sets(const uint8_t *src, size_t srcLen,
                                                  const uint8_t **outVps, size_t *outVpsLen,
                                                  const uint8_t **outSps, size_t *outSpsLen,
                                                  const uint8_t **outPps, size_t *outPpsLen) {
    if (!src || srcLen == 0u || !outVps || !outVpsLen || !outSps || !outSpsLen || !outPps || !outPpsLen)
        return false;
    *outVps = NULL; *outVpsLen = 0u;
    *outSps = NULL; *outSpsLen = 0u;
    *outPps = NULL; *outPpsLen = 0u;

    size_t scPos = 0u, scLen = 0u;
    if (!xevenc_find_start_code(src, srcLen, 0u, &scPos, &scLen))
        return false;

    size_t cur = scPos + scLen;
    while (cur < srcLen) {
        size_t nextScPos = 0u, nextScLen = 0u;
        bool hasNext = xevenc_find_start_code(src, srcLen, cur, &nextScPos, &nextScLen);
        size_t nalEnd = hasNext ? nextScPos : srcLen;
        while (nalEnd > cur && src[nalEnd - 1u] == 0x00u)
            nalEnd--;
        if (nalEnd > cur + 1u) {
            const uint8_t *nal = src + cur;
            const size_t nalLen = nalEnd - cur;
            const uint8_t nalType = (nal[0] >> 1) & 0x3Fu;
            if (nalType == 32u) { *outVps = nal; *outVpsLen = nalLen; }
            else if (nalType == 33u) { *outSps = nal; *outSpsLen = nalLen; }
            else if (nalType == 34u) { *outPps = nal; *outPpsLen = nalLen; }
        }
        if (!hasNext) break;
        cur = nextScPos + nextScLen;
    }
    return (*outVps != NULL && *outVpsLen >= 2u &&
            *outSps != NULL && *outSpsLen >= 2u &&
            *outPps != NULL && *outPpsLen >= 2u);
}

/* ============================================================================
 * 3. AV1 Low-Overhead OBU Filter & Spec-Compliant av1C Box Builder
 * ============================================================================ */

typedef struct XeBitReader {
    const uint8_t *data;
    size_t         len;
    size_t         bitPos;
} XeBitReader;

static inline bool xevenc_br_read(XeBitReader *br, unsigned nbits, uint32_t *out) {
    if (!br || nbits > 32u) return false;
    if (br->bitPos + nbits > br->len * 8u) return false;
    uint32_t v = 0u;
    for (unsigned i = 0u; i < nbits; i++) {
        size_t byteIdx = br->bitPos >> 3;
        unsigned shift = 7u - (unsigned)(br->bitPos & 7u);
        v = (v << 1) | ((br->data[byteIdx] >> shift) & 1u);
        br->bitPos++;
    }
    if (out) *out = v;
    return true;
}

static inline bool xevenc_br_skip(XeBitReader *br, size_t nbits) {
    if (!br || nbits > br->len * 8u || br->bitPos > br->len * 8u - nbits)
        return false;
    br->bitPos += nbits;
    return true;
}

static inline bool xevenc_read_uvlc(XeBitReader *br) {
    unsigned leadingZeros = 0u;
    while (leadingZeros < 32u) {
        uint32_t b = 0u;
        if (!xevenc_br_read(br, 1u, &b)) return false;
        if (b) break;
        leadingZeros++;
    }
    if (leadingZeros >= 32u) return true;
    return xevenc_br_skip(br, leadingZeros);
}

static inline bool xevenc_read_leb128(const uint8_t *buf, size_t len, size_t *pos, uint64_t *outVal) {
    if (!buf || !pos || !outVal) return false;
    uint64_t val = 0u;
    for (unsigned i = 0u; i < 8u; i++) {
        if (*pos >= len) return false;
        uint8_t byte = buf[(*pos)++];
        val |= ((uint64_t)(byte & 0x7Fu)) << (i * 7u);
        if (!(byte & 0x80u)) {
            *outVal = val;
            return true;
        }
    }
    return false;
}

typedef struct XeVEncAV1Config {
    uint8_t seqProfile;
    uint8_t seqLevelIdx0;
    uint8_t seqTier0;
    uint8_t highBitdepth;
    uint8_t twelveBit;
    uint8_t monochrome;
    uint8_t colorRange;
    uint8_t colorPrimaries;
    uint8_t transferCharacteristics;
    uint8_t matrixCoefficients;
    uint8_t chromaSubsamplingX;
    uint8_t chromaSubsamplingY;
    uint8_t chromaSamplePosition;
    bool    reducedStillPicture;
    bool    parsedOk;
} XeVEncAV1Config;

/* Parse AV1 Sequence Header OBU payload (AV1 Spec §5.5.1) for av1C header fields. */
static inline bool xevenc_av1_parse_seq_header(const uint8_t *payload, size_t len, XeVEncAV1Config *cfg) {
    if (!payload || !cfg || len < 4u) return false;
    memset(cfg, 0, sizeof(*cfg));
    XeBitReader br = { payload, len, 0u };
    uint32_t v = 0u, stillPic = 0u, reduced = 0u;

    if (!xevenc_br_read(&br, 3u, &v)) return false;
    cfg->seqProfile = (uint8_t)v;
    if (!xevenc_br_read(&br, 1u, &stillPic)) return false;
    if (!xevenc_br_read(&br, 1u, &reduced)) return false;
    cfg->reducedStillPicture = (reduced != 0u);

    if (reduced) {
        if (!xevenc_br_read(&br, 5u, &v)) return false;
        cfg->seqLevelIdx0 = (uint8_t)v;
        cfg->seqTier0 = 0u;
    } else {
        uint32_t timingPresent = 0u, decModelPresent = 0u, bufDelayLenM1 = 0u;
        uint32_t initDispPresent = 0u, opCntM1 = 0u;
        if (!xevenc_br_read(&br, 1u, &timingPresent)) return false;
        if (timingPresent) {
            if (!xevenc_br_skip(&br, 64u)) return false; /* num_units_in_display_tick + time_scale */
            uint32_t eqPic = 0u;
            if (!xevenc_br_read(&br, 1u, &eqPic)) return false;
            if (eqPic && !xevenc_read_uvlc(&br)) return false;
            if (!xevenc_br_read(&br, 1u, &decModelPresent)) return false;
            if (decModelPresent) {
                if (!xevenc_br_read(&br, 5u, &bufDelayLenM1)) return false;
                if (!xevenc_br_skip(&br, 32u + 5u + 5u)) return false;
            }
        }
        if (!xevenc_br_read(&br, 1u, &initDispPresent)) return false;
        if (!xevenc_br_read(&br, 5u, &opCntM1)) return false;
        for (uint32_t i = 0u; i <= opCntM1; i++) {
            uint32_t level = 0u, tier = 0u;
            if (!xevenc_br_skip(&br, 12u)) return false; /* operating_point_idc */
            if (!xevenc_br_read(&br, 5u, &level)) return false;
            if (level > 7u) {
                if (!xevenc_br_read(&br, 1u, &tier)) return false;
            }
            if (i == 0u) {
                cfg->seqLevelIdx0 = (uint8_t)level;
                cfg->seqTier0 = (uint8_t)tier;
            }
            if (decModelPresent) {
                uint32_t opDec = 0u;
                if (!xevenc_br_read(&br, 1u, &opDec)) return false;
                if (opDec) {
                    size_t n = (size_t)(bufDelayLenM1 + 1u);
                    if (!xevenc_br_skip(&br, n + n + 1u)) return false;
                }
            }
            if (initDispPresent) {
                uint32_t opDisp = 0u;
                if (!xevenc_br_read(&br, 1u, &opDisp)) return false;
                if (opDisp && !xevenc_br_skip(&br, 4u)) return false;
            }
        }
    }

    uint32_t fwBitsM1 = 0u, fhBitsM1 = 0u;
    if (!xevenc_br_read(&br, 4u, &fwBitsM1)) return false;
    if (!xevenc_br_read(&br, 4u, &fhBitsM1)) return false;
    if (!xevenc_br_skip(&br, (size_t)(fwBitsM1 + 1u) + (size_t)(fhBitsM1 + 1u))) return false;

    if (!reduced) {
        uint32_t frameIdPresent = 0u;
        if (!xevenc_br_read(&br, 1u, &frameIdPresent)) return false;
        if (frameIdPresent && !xevenc_br_skip(&br, 4u + 3u)) return false;
    }

    /* use_128x128_superblock, enable_filter_intra, enable_intra_edge_filter */
    if (!xevenc_br_skip(&br, 3u)) return false;
    if (!reduced) {
        uint32_t enableOrderHint = 0u, chooseScreen = 0u, forceScreen = 2u, chooseIntMv = 0u;
        /* interintra_compound, masked_compound, warped_motion, dual_filter */
        if (!xevenc_br_skip(&br, 4u)) return false;
        if (!xevenc_br_read(&br, 1u, &enableOrderHint)) return false;
        if (enableOrderHint && !xevenc_br_skip(&br, 2u)) return false; /* jnt_comp, ref_frame_mvs */
        if (!xevenc_br_read(&br, 1u, &chooseScreen)) return false;
        if (!chooseScreen) {
            if (!xevenc_br_read(&br, 1u, &forceScreen)) return false;
        }
        if (forceScreen > 0u) {
            if (!xevenc_br_read(&br, 1u, &chooseIntMv)) return false;
            if (!chooseIntMv && !xevenc_br_skip(&br, 1u)) return false;
        }
        if (enableOrderHint && !xevenc_br_skip(&br, 3u)) return false; /* order_hint_bits_minus_1 */
    }
    /* enable_superres, enable_cdef, enable_restoration */
    if (!xevenc_br_skip(&br, 3u)) return false;

    /* color_config() (§5.5.2) */
    uint32_t highBd = 0u, twelveBit = 0u, mono = 0u, colorDesc = 0u;
    uint32_t cp = 2u, tc = 2u, mc = 2u;
    if (!xevenc_br_read(&br, 1u, &highBd)) return false;
    cfg->highBitdepth = (uint8_t)highBd;
    if (cfg->seqProfile == 2u && highBd) {
        if (!xevenc_br_read(&br, 1u, &twelveBit)) return false;
        cfg->twelveBit = (uint8_t)twelveBit;
    }
    if (cfg->seqProfile != 1u) {
        if (!xevenc_br_read(&br, 1u, &mono)) return false;
        cfg->monochrome = (uint8_t)mono;
    }
    if (!xevenc_br_read(&br, 1u, &colorDesc)) return false;
    if (colorDesc) {
        if (!xevenc_br_read(&br, 8u, &cp)) return false;
        if (!xevenc_br_read(&br, 8u, &tc)) return false;
        if (!xevenc_br_read(&br, 8u, &mc)) return false;
    }
    cfg->colorPrimaries = (uint8_t)cp;
    cfg->transferCharacteristics = (uint8_t)tc;
    cfg->matrixCoefficients = (uint8_t)mc;
    if (mono) {
        uint32_t cr = 0u;
        if (!xevenc_br_read(&br, 1u, &cr)) return false; /* color_range */
        cfg->colorRange = (uint8_t)cr;
        cfg->chromaSubsamplingX = 1u;
        cfg->chromaSubsamplingY = 1u;
        cfg->chromaSamplePosition = 0u;
    } else if (cp == 1u && tc == 13u && mc == 0u) {
        cfg->colorRange = 1u;
        cfg->chromaSubsamplingX = 0u;
        cfg->chromaSubsamplingY = 0u;
        cfg->chromaSamplePosition = 0u;
    } else {
        uint32_t cr = 0u;
        if (!xevenc_br_read(&br, 1u, &cr)) return false; /* color_range */
        cfg->colorRange = (uint8_t)cr;
        if (cfg->seqProfile == 0u) {
            cfg->chromaSubsamplingX = 1u;
            cfg->chromaSubsamplingY = 1u;
        } else if (cfg->seqProfile == 1u) {
            cfg->chromaSubsamplingX = 0u;
            cfg->chromaSubsamplingY = 0u;
        } else {
            if (twelveBit) {
                uint32_t sx = 0u, sy = 0u;
                if (!xevenc_br_read(&br, 1u, &sx)) return false;
                cfg->chromaSubsamplingX = (uint8_t)sx;
                if (sx) {
                    if (!xevenc_br_read(&br, 1u, &sy)) return false;
                    cfg->chromaSubsamplingY = (uint8_t)sy;
                }
            } else {
                cfg->chromaSubsamplingX = 1u;
                cfg->chromaSubsamplingY = 0u;
            }
        }
        if (cfg->chromaSubsamplingX && cfg->chromaSubsamplingY) {
            uint32_t csp = 0u;
            if (!xevenc_br_read(&br, 2u, &csp)) return false;
            cfg->chromaSamplePosition = (uint8_t)csp;
        }
    }
    cfg->parsedOk = true;
    return true;
}

typedef struct XeVEncAV1PackResult {
    size_t          outLen;
    bool            isKeyframe;
    const uint8_t  *seqHdrObu;
    size_t          seqHdrObuLen;
    size_t          av1cLen;
    uint8_t         av1c[128];
    XeVEncAV1Config cfg;
} XeVEncAV1PackResult;

/*
 * Filter low-overhead AV1 OBU packet for ISOBMFF/VideoToolbox 'av01' sample:
 *   - Strips OBU_TEMPORAL_DELIMITER (2) and OBU_PADDING (15).
 *   - Extracts OBU_SEQUENCE_HEADER (1) and constructs av1C box payload when present.
 *   - Detects keyframe from OBU_FRAME_HEADER (3) / OBU_FRAME (6) or presence of seq header.
 */
static inline bool xevenc_av1_filter_obus_and_build_av1c(const uint8_t *src, size_t srcLen,
                                                         uint8_t *dst, size_t dstCap,
                                                         XeVEncAV1PackResult *res) {
    if (!src || !dst || !res || srcLen == 0u) return false;
    memset(res, 0, sizeof(*res));

    size_t pos = 0u;
    size_t outPos = 0u;
    while (pos < srcLen) {
        const size_t obuStart = pos;
        const uint8_t hdr = src[pos++];
        if (hdr & 0x80u) return false; /* obu_forbidden_bit must be 0 */
        const uint8_t obuType = (hdr >> 3) & 0x0Fu;
        const bool hasExt = (hdr & 0x04u) != 0u;
        const bool hasSize = (hdr & 0x02u) != 0u;

        if (hasExt) {
            if (pos >= srcLen) return false;
            pos++;
        }

        uint64_t payloadSize = 0u;
        if (hasSize) {
            if (!xevenc_read_leb128(src, srcLen, &pos, &payloadSize))
                return false;
            if (payloadSize > (uint64_t)(srcLen - pos))
                return false;
        } else {
            payloadSize = (uint64_t)(srcLen - pos);
        }

        const uint8_t *payload = src + pos;
        const size_t obuEnd = pos + (size_t)payloadSize;
        const size_t obuLen = obuEnd - obuStart;

        if (obuType == 1u) { /* OBU_SEQUENCE_HEADER */
            res->seqHdrObu = src + obuStart;
            res->seqHdrObuLen = obuLen;
            res->isKeyframe = true;
            if (xevenc_av1_parse_seq_header(payload, (size_t)payloadSize, &res->cfg) &&
                4u + obuLen <= sizeof(res->av1c)) {
                res->av1c[0] = 0x81u; /* marker=1, version=1 */
                res->av1c[1] = (uint8_t)(((res->cfg.seqProfile & 0x07u) << 5) |
                                         (res->cfg.seqLevelIdx0 & 0x1Fu));
                res->av1c[2] = (uint8_t)(((res->cfg.seqTier0 & 1u) << 7) |
                                         ((res->cfg.highBitdepth & 1u) << 6) |
                                         ((res->cfg.twelveBit & 1u) << 5) |
                                         ((res->cfg.monochrome & 1u) << 4) |
                                         ((res->cfg.chromaSubsamplingX & 1u) << 3) |
                                         ((res->cfg.chromaSubsamplingY & 1u) << 2) |
                                         (res->cfg.chromaSamplePosition & 0x03u));
                res->av1c[3] = 0x00u; /* initial_presentation_delay_present=0 */
                memcpy(res->av1c + 4u, res->seqHdrObu, obuLen);
                res->av1cLen = 4u + obuLen;
            }
        } else if ((obuType == 3u || obuType == 6u) && payloadSize >= 1u) {
            /* Check show_existing_frame (bit 7) == 0 && frame_type (bits 6..5) == 0 (KEY_FRAME) */
            if (!res->cfg.reducedStillPicture) {
                uint8_t showExisting = (payload[0] >> 7) & 1u;
                uint8_t frameType = (payload[0] >> 5) & 3u;
                if (showExisting == 0u && frameType == 0u)
                    res->isKeyframe = true;
            }
        }

        if (obuType != 2u && obuType != 15u) {
            if (outPos + obuLen > dstCap) return false;
            memcpy(dst + outPos, src + obuStart, obuLen);
            outPos += obuLen;
        }
        pos = obuEnd;
    }

    res->outLen = outPos;
    return outPos > 0u;
}

/* ============================================================================
 * HDR metadata and filler
 * ============================================================================ */

static inline bool xevenc_hdr_size_valid(bool mastering, size_t bytes) {
    return bytes == (mastering ? 24u : 4u);
}

/* HEVC prefix SEI with mastering display (payload type 137) and content light level (144). VideoToolbox hands both over in
 * the byte layout of the SEI payload. Written with a 4-byte length in front; returns its size. */
static inline size_t xevenc_hevc_hdr_sei(const uint8_t *mdcv, const uint8_t *clli, uint8_t out[80]) {
    if (!mdcv && !clli) return 0u;
    size_t n = 4u;
    unsigned zeros = 0u;
    out[n++] = 39u << 1;
    out[n++] = 1u;
    uint8_t raw[2 + 24 + 2 + 4 + 1];
    size_t r = 0u;
    if (mdcv) { raw[r++] = 137u; raw[r++] = 24u; memcpy(raw + r, mdcv, 24u); r += 24u; }
    if (clli) { raw[r++] = 144u; raw[r++] = 4u; memcpy(raw + r, clli, 4u); r += 4u; }
    raw[r++] = 0x80u;
    for (size_t i = 0; i < r; i++) {
        if (zeros == 2u && raw[i] <= 3u) { out[n++] = 3u; zeros = 0u; }
        out[n++] = raw[i];
        zeros = raw[i] ? 0u : zeros + 1u;
    }
    xevenc_be32_write(out, (uint32_t)(n - 4u));
    return n;
}

static inline uint32_t xevenc_be(const uint8_t *p, int n) {
    uint32_t v = 0u;
    while (n--) v = v << 8 | *p++;
    return v;
}

/* AV1 metadata OBUs of the same data: primaries in red, green, blue order and 0.16 fixed point, luminance in 24.8 and 18.14. */
static inline size_t xevenc_av1_hdr_obus(const uint8_t *mdcv, const uint8_t *clli, uint8_t out[40]) {
    size_t n = 0u;
    if (clli) {
        const uint8_t head[4] = { 5u << 3 | 2u, 6u, 1u };
        memcpy(out, head, 3u);
        memcpy(out + 3, clli, 4u);
        out[7] = 0x80u;
        n = 8u;
    }
    if (mdcv) {
        static const int order[4] = { 2, 0, 1, 3 }; /* the SEI has green, blue, red, white */
        out[n++] = 5u << 3 | 2u;
        out[n++] = 26u;
        out[n++] = 2u;
        for (int i = 0; i < 4; i++)
            for (int j = 0; j < 2; j++) {
                uint32_t v = (xevenc_be(mdcv + 4 * order[i] + 2 * j, 2) * 65536u + 25000u) / 50000u;
                if (v > 65535u) v = 65535u;
                out[n++] = (uint8_t)(v >> 8);
                out[n++] = (uint8_t)v;
            }
        const uint64_t most = ((uint64_t)xevenc_be(mdcv + 16, 4) * 256u + 5000u) / 10000u;
        const uint64_t least = ((uint64_t)xevenc_be(mdcv + 20, 4) * 16384u + 5000u) / 10000u;
        xevenc_be32_write(out + n, (uint32_t)most);
        xevenc_be32_write(out + n + 4u, (uint32_t)least);
        n += 8u;
        out[n++] = 0x80u;
    }
    return n;
}

/* Filler that makes a frame `bytes` longer (a constant bit rate sends something even when the picture stands still). */
static inline size_t xevenc_write_filler(uint8_t *out, size_t bytes, bool isAv1, bool isHevc) {
    if (bytes < 16u || bytes > (1u << 27)) return 0u;
    size_t n;
    if (isAv1) {
        uint32_t payload = (uint32_t)bytes - 5u;
        out[0] = 15u << 3 | 2u;
        for (int i = 0; i < 4; i++, payload >>= 7) out[1 + i] = (uint8_t)((payload & 0x7Fu) | (i < 3 ? 0x80u : 0u));
        n = 5u;
    } else {
        xevenc_be32_write(out, (uint32_t)bytes - 4u);
        n = 4u;
        out[n++] = isHevc ? 38u << 1 : 12u;
        if (isHevc) out[n++] = 1u;
    }
    memset(out + n, isAv1 ? 0x00 : 0xFF, bytes - n - 1u);
    out[bytes - 1u] = 0x80u;
    return bytes;
}

/* Is the coded picture one that later pictures may use? nal_ref_idc of the first slice in Annex-B data. */
static inline bool xevenc_h264_is_reference(const uint8_t *src, size_t len) {
    size_t pos = 0u, sc = 0u, at = 0u;
    while (xevenc_find_start_code(src, len, at, &pos, &sc)) {
        at = pos + sc;
        if (at < len && ((src[at] & 0x1Fu) == 1u || (src[at] & 0x1Fu) == 5u)) return (src[at] & 0x60u) != 0u;
    }
    return true;
}

#ifdef __cplusplus
}
#endif

#endif /* XEVENC_BITSTREAM_H */

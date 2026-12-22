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

    double   curQp;          /* floating-point QP / QIndex */
    double   bufSizeBits;
    double   bufFullBits;
    double   emaBits;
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

    const int hwMin = isAv1 ? 8 : (cbr ? 14 : 10);
    const int hwMax = isAv1 ? 248 : 51;
    rc->minQp = (minQpOverride > 0) ? xevenc_clamp_int(minQpOverride, hwMin, hwMax) : hwMin;
    rc->maxQp = (maxQpOverride > 0) ? xevenc_clamp_int(maxQpOverride, rc->minQp, hwMax) : hwMax;

    if (rc->targetBitrate > 0) {
        rc->curQp = xevenc_clamp_double(
            xevenc_rc_bpp_seed_qp(isAv1, isHevc, rc->width, rc->height, rc->fps, rc->targetBitrate),
            (double)rc->minQp, (double)rc->maxQp);
        rc->bufSizeBits = (double)rc->targetBitrate * (cbr ? 1.0 : 1.5);
        if (!isfinite(rc->bufSizeBits) || rc->bufSizeBits < 65536.0) rc->bufSizeBits = 65536.0;
        rc->bufFullBits = rc->bufSizeBits * 0.5;
        rc->emaBits = (double)rc->targetBitrate / rc->fps;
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
        const bool fromQuality = (rc->targetBitrate <= 0) ||
                                 (!isfinite(rc->bufSizeBits) || rc->bufSizeBits < 65536.0);
        const bool changed = fromQuality || (rc->targetBitrate != target) || (rc->cbr != cbr);
        rc->targetBitrate = target;
        rc->cbr = cbr;
        rc->quality = q;

        if (changed) {
            double newBuf = (double)target * (cbr ? 1.0 : 1.5);
            if (!isfinite(newBuf) || newBuf < 65536.0) newBuf = 65536.0;
            if (fromQuality) {
                rc->bufSizeBits = newBuf;
                rc->bufFullBits = newBuf * 0.5;
                rc->emaBits = (double)target / rc->fps;
                if (!isfinite(rc->curQp)) {
                    rc->curQp = xevenc_rc_bpp_seed_qp(rc->isAv1, rc->isHevc,
                                                      rc->width, rc->height, rc->fps, target);
                }
            } else {
                const double fillRatio = xevenc_clamp_double(rc->bufFullBits / rc->bufSizeBits, 0.0, 1.5);
                rc->bufSizeBits = newBuf;
                rc->bufFullBits = fillRatio * newBuf;
                if (!isfinite(rc->emaBits) || rc->emaBits <= 0.0)
                    rc->emaBits = (double)target / rc->fps;
            }
            rc->curQp = xevenc_clamp_double(rc->curQp, (double)rc->minQp, (double)rc->maxQp);
        }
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

static inline int xevenc_rc_next_qp(const XeVEncRateCtrl *rc, bool isKeyFrame) {
    if (!rc) return 24;
    double qp = isfinite(rc->curQp) ? rc->curQp : (rc->isAv1 ? 108.0 : 26.0);
    if (isKeyFrame) {
        qp -= rc->isAv1 ? 10.0 : 2.0;
    }
    qp = xevenc_clamp_double(qp, (double)rc->minQp, (double)rc->maxQp);
    return xevenc_clamp_int((int)llround(qp), rc->minQp, rc->maxQp);
}

static inline void xevenc_rc_after_frame(XeVEncRateCtrl *rc, size_t encodedBytes, bool isKeyFrame) {
    if (!rc) return;
    rc->frameCount++;
    if (rc->targetBitrate <= 0) return;

    if (!isfinite(rc->fps) || rc->fps < 1.0 || rc->fps > 240.0)
        rc->fps = 30.0;
    if (!isfinite(rc->bufSizeBits) || rc->bufSizeBits < 65536.0) {
        rc->bufSizeBits = (double)rc->targetBitrate * (rc->cbr ? 1.0 : 1.5);
        if (!isfinite(rc->bufSizeBits) || rc->bufSizeBits < 65536.0) rc->bufSizeBits = 65536.0;
        rc->bufFullBits = rc->bufSizeBits * 0.5;
        rc->emaBits = (double)rc->targetBitrate / rc->fps;
    }
    if (!isfinite(rc->bufFullBits)) rc->bufFullBits = rc->bufSizeBits * 0.5;
    if (!isfinite(rc->emaBits) || rc->emaBits <= 0.0) rc->emaBits = (double)rc->targetBitrate / rc->fps;
    if (!isfinite(rc->curQp)) {
        rc->curQp = xevenc_clamp_double(
            xevenc_rc_bpp_seed_qp(rc->isAv1, rc->isHevc, rc->width, rc->height, rc->fps, rc->targetBitrate),
            (double)rc->minQp, (double)rc->maxQp);
    }

    const double targetFrameBits = (double)rc->targetBitrate / rc->fps;
    const double actualBits = (double)encodedBytes * 8.0;
    const double alpha = (rc->frameCount < 8u) ? 0.35 : 0.18;

    /* Amortize IDR spike so keyframes don't slam following P-frames to worst QP. */
    const double effectiveBits = isKeyFrame ? (actualBits * 0.55) : actualBits;
    rc->emaBits = rc->emaBits * (1.0 - alpha) + effectiveBits * alpha;
    rc->bufFullBits += (actualBits - targetFrameBits);
    rc->bufFullBits = xevenc_clamp_double(rc->bufFullBits, 0.0, rc->bufSizeBits * 1.5);

    const double bufErr = (rc->bufFullBits - rc->bufSizeBits * 0.5) / rc->bufSizeBits;
    const double ratio = xevenc_clamp_double(rc->emaBits / (targetFrameBits > 1.0 ? targetFrameBits : 1.0), 0.25, 4.0);
    const double rateErr = log2(ratio);

    const double gain = rc->isAv1 ? (rc->cbr ? 10.0 : 7.0) : (rc->cbr ? 2.2 : 1.5);
    const double maxStep = rc->isAv1 ? 14.0 : 3.0;
    const double delta = xevenc_clamp_double((bufErr * 1.2 + rateErr * 0.65) * gain, -maxStep, maxStep);
    rc->curQp = xevenc_clamp_double(rc->curQp + delta, (double)rc->minQp, (double)rc->maxQp);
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

#ifdef __cplusplus
}
#endif

#endif /* XEVENC_BITSTREAM_H */

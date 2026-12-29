/*
 * xevdec_copy.h — AVX2 256-bit non-temporal streaming plane copy & YUV interleave helpers
 * Target: Intel Core Ultra 5 125H (Meteor Lake Xe-LPG / Xe-LPM+, x86-64-v3 / AVX2).
 *
 * Shared by xevdec.m and test_xevdec_copy.c.
 */
#ifndef XEVDEC_COPY_H
#define XEVDEC_COPY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined(__x86_64__)
#include <immintrin.h>
#endif

static inline bool xevdec_format_size_fits_420_crop(int width, int height, int fmtW, int fmtH) {
    return fmtW > 0 && fmtH > 0 && fmtW <= width && fmtH <= height &&
           width - fmtW < 2 && height - fmtH < 2;
}

/*
 * Copy a 2D image plane row-by-row using 256-bit AVX2 streaming loads (VMOVNTDQA)
 * from 32-byte aligned WC/GPU or host source memory and 256-bit non-temporal stores
 * (VMOVNTDQ) when the destination is 32-byte aligned (or VMOVDQU when unaligned).
 *
 * Guarantees:
 * - Never reads or writes outside [0, rowBytes) on any row (preserves stride padding).
 * - Handles arbitrary source/destination alignment (+0..+31), odd widths/heights,
 *   and mismatched source/destination strides safely.
 * - Issues _mm_sfence() whenever any non-temporal store was executed.
 */
static inline void xevdec_copy_rows_nt(uint8_t *dst, size_t dstStride,
                                       const uint8_t *src, size_t srcStride,
                                       size_t rowBytes, int rows) {
    if (!dst || !src || rowBytes == 0 || rows <= 0)
        return;

#if defined(__x86_64__) && defined(__AVX2__)
    if ((((uintptr_t)src | (uintptr_t)srcStride |
          (uintptr_t)dst | (uintptr_t)dstStride) & 31u) == 0 && rowBytes >= 32) {
        for (int y = 0; y < rows; y++) {
            const uint8_t *srow = src + (size_t)y * srcStride;
            uint8_t *drow = dst + (size_t)y * dstStride;
            size_t x = 0;
            for (; rowBytes - x >= 128; x += 128) {
                __m256i v0 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x));
                __m256i v1 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 32));
                __m256i v2 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 64));
                __m256i v3 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 96));
                _mm256_stream_si256((__m256i *)(void *)(drow + x),      v0);
                _mm256_stream_si256((__m256i *)(void *)(drow + x + 32), v1);
                _mm256_stream_si256((__m256i *)(void *)(drow + x + 64), v2);
                _mm256_stream_si256((__m256i *)(void *)(drow + x + 96), v3);
            }
            for (; rowBytes - x >= 32; x += 32) {
                __m256i v = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x));
                _mm256_stream_si256((__m256i *)(void *)(drow + x), v);
            }
            if (x < rowBytes)
                memcpy(drow + x, srow + x, rowBytes - x);
        }
        _mm_sfence();
        return;
    }

    int used_nt_store = 0;
    for (int y = 0; y < rows; y++) {
        const uint8_t *srow = src + (size_t)y * srcStride;
        uint8_t *drow = dst + (size_t)y * dstStride;
        size_t prologue = (32u - ((uintptr_t)srow & 31u)) & 31u;
        if (rowBytes < 32 || (rowBytes - prologue) < 32) {
            memcpy(drow, srow, rowBytes);
            continue;
        }
        if (prologue > 0)
            memcpy(drow, srow, prologue);

        size_t x = prologue;
        if ((((uintptr_t)(drow + x)) & 31u) == 0) {
            for (; rowBytes - x >= 128; x += 128) {
                __m256i v0 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x));
                __m256i v1 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 32));
                __m256i v2 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 64));
                __m256i v3 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 96));
                _mm256_stream_si256((__m256i *)(void *)(drow + x),      v0);
                _mm256_stream_si256((__m256i *)(void *)(drow + x + 32), v1);
                _mm256_stream_si256((__m256i *)(void *)(drow + x + 64), v2);
                _mm256_stream_si256((__m256i *)(void *)(drow + x + 96), v3);
            }
            for (; rowBytes - x >= 32; x += 32) {
                __m256i v = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x));
                _mm256_stream_si256((__m256i *)(void *)(drow + x), v);
            }
            used_nt_store = 1;
        } else {
            for (; rowBytes - x >= 128; x += 128) {
                __m256i v0 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x));
                __m256i v1 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 32));
                __m256i v2 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 64));
                __m256i v3 = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x + 96));
                _mm256_storeu_si256((__m256i_u *)(void *)(drow + x),      v0);
                _mm256_storeu_si256((__m256i_u *)(void *)(drow + x + 32), v1);
                _mm256_storeu_si256((__m256i_u *)(void *)(drow + x + 64), v2);
                _mm256_storeu_si256((__m256i_u *)(void *)(drow + x + 96), v3);
            }
            for (; rowBytes - x >= 32; x += 32) {
                __m256i v = _mm256_stream_load_si256((const __m256i *)(const void *)(srow + x));
                _mm256_storeu_si256((__m256i_u *)(void *)(drow + x), v);
            }
        }
        if (x < rowBytes)
            memcpy(drow + x, srow + x, rowBytes - x);
    }
    if (used_nt_store)
        _mm_sfence();
    return;
#elif defined(__x86_64__) && defined(__SSE4_1__)
    int used_nt_store = 0;
    for (int y = 0; y < rows; y++) {
        const uint8_t *srow = src + (size_t)y * srcStride;
        uint8_t *drow = dst + (size_t)y * dstStride;
        size_t prologue = (16u - ((uintptr_t)srow & 15u)) & 15u;
        if (rowBytes < 16 || (rowBytes - prologue) < 16) {
            memcpy(drow, srow, rowBytes);
            continue;
        }
        if (prologue > 0)
            memcpy(drow, srow, prologue);

        size_t x = prologue;
        if ((((uintptr_t)(drow + x)) & 15u) == 0) {
            for (; rowBytes - x >= 64; x += 64) {
                __m128i v0 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x));
                __m128i v1 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x + 16));
                __m128i v2 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x + 32));
                __m128i v3 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x + 48));
                _mm_stream_si128((__m128i *)(void *)(drow + x),      v0);
                _mm_stream_si128((__m128i *)(void *)(drow + x + 16), v1);
                _mm_stream_si128((__m128i *)(void *)(drow + x + 32), v2);
                _mm_stream_si128((__m128i *)(void *)(drow + x + 48), v3);
            }
            for (; rowBytes - x >= 16; x += 16) {
                __m128i v = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x));
                _mm_stream_si128((__m128i *)(void *)(drow + x), v);
            }
            used_nt_store = 1;
        } else {
            for (; rowBytes - x >= 64; x += 64) {
                __m128i v0 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x));
                __m128i v1 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x + 16));
                __m128i v2 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x + 32));
                __m128i v3 = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x + 48));
                _mm_storeu_si128((__m128i_u *)(void *)(drow + x),      v0);
                _mm_storeu_si128((__m128i_u *)(void *)(drow + x + 16), v1);
                _mm_storeu_si128((__m128i_u *)(void *)(drow + x + 32), v2);
                _mm_storeu_si128((__m128i_u *)(void *)(drow + x + 48), v3);
            }
            for (; rowBytes - x >= 16; x += 16) {
                __m128i v = _mm_stream_load_si128((const __m128i *)(const void *)(srow + x));
                _mm_storeu_si128((__m128i_u *)(void *)(drow + x), v);
            }
        }
        if (x < rowBytes)
            memcpy(drow + x, srow + x, rowBytes - x);
    }
    if (used_nt_store)
        _mm_sfence();
    return;
#else
    for (int y = 0; y < rows; y++)
        memcpy(dst + (size_t)y * dstStride, src + (size_t)y * srcStride, rowBytes);
#endif
}

/* Copy an 8-bit biplanar NV12 ('420v'/'420f') frame (Y + interleaved UV). */
static inline void xevdec_copy_nv12_planes(uint8_t *dstY, size_t dstStrideY,
                                           uint8_t *dstUV, size_t dstStrideUV,
                                           const uint8_t *srcY, size_t srcStrideY,
                                           const uint8_t *srcUV, size_t srcStrideUV,
                                           int w, int h) {
    if (w <= 0 || h <= 0)
        return;
    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;
    xevdec_copy_rows_nt(dstY, dstStrideY, srcY, srcStrideY, (size_t)w, h);
    xevdec_copy_rows_nt(dstUV, dstStrideUV, srcUV, srcStrideUV, (size_t)uvW * 2u, uvH);
}

/* Copy a 10-bit biplanar P010LE ('x420') frame (16-bit high-aligned Y + interleaved UV). */
static inline void xevdec_copy_p010_planes(uint8_t *dstY, size_t dstStrideY,
                                           uint8_t *dstUV, size_t dstStrideUV,
                                           const uint8_t *srcY, size_t srcStrideY,
                                           const uint8_t *srcUV, size_t srcStrideUV,
                                           int w, int h) {
    if (w <= 0 || h <= 0)
        return;
    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;
    xevdec_copy_rows_nt(dstY, dstStrideY, srcY, srcStrideY, (size_t)w * 2u, h);
    xevdec_copy_rows_nt(dstUV, dstStrideUV, srcUV, srcStrideUV, (size_t)uvW * 4u, uvH);
}

/* Interleave 8-bit planar U & V into biplanar NV12 UV plane (AVX2 non-temporal when 32B aligned). */
static inline void xevdec_interleave_uv8_nt(uint8_t *dstUV, size_t dstStrideUV,
                                            const uint8_t *srcU, size_t srcStrideU,
                                            const uint8_t *srcV, size_t srcStrideV,
                                            int uvW, int uvH) {
    if (!dstUV || !srcU || !srcV || uvW <= 0 || uvH <= 0)
        return;

#if defined(__x86_64__) && defined(__AVX2__)
    int used_nt_store = 0;
    for (int y = 0; y < uvH; y++) {
        const uint8_t *su = srcU + (size_t)y * srcStrideU;
        const uint8_t *sv = srcV + (size_t)y * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        int x = 0;
        if ((((uintptr_t)duv) & 31u) == 0 && uvW >= 32) {
            for (; uvW - x >= 32; x += 32) {
                __m256i u = _mm256_loadu_si256((const __m256i_u *)(const void *)(su + x));
                __m256i v = _mm256_loadu_si256((const __m256i_u *)(const void *)(sv + x));
                __m256i lo = _mm256_unpacklo_epi8(u, v);
                __m256i hi = _mm256_unpackhi_epi8(u, v);
                __m256i out0 = _mm256_permute2x128_si256(lo, hi, 0x20);
                __m256i out1 = _mm256_permute2x128_si256(lo, hi, 0x31);
                _mm256_stream_si256((__m256i *)(void *)(duv + (size_t)x * 2u),      out0);
                _mm256_stream_si256((__m256i *)(void *)(duv + (size_t)x * 2u + 32), out1);
            }
            used_nt_store = 1;
        } else if (uvW >= 32) {
            for (; uvW - x >= 32; x += 32) {
                __m256i u = _mm256_loadu_si256((const __m256i_u *)(const void *)(su + x));
                __m256i v = _mm256_loadu_si256((const __m256i_u *)(const void *)(sv + x));
                __m256i lo = _mm256_unpacklo_epi8(u, v);
                __m256i hi = _mm256_unpackhi_epi8(u, v);
                __m256i out0 = _mm256_permute2x128_si256(lo, hi, 0x20);
                __m256i out1 = _mm256_permute2x128_si256(lo, hi, 0x31);
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + (size_t)x * 2u),      out0);
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + (size_t)x * 2u + 32), out1);
            }
        }
        for (; x < uvW; x++) {
            duv[(size_t)x * 2u + 0u] = su[x];
            duv[(size_t)x * 2u + 1u] = sv[x];
        }
    }
    if (used_nt_store)
        _mm_sfence();
#else
    for (int y = 0; y < uvH; y++) {
        const uint8_t *su = srcU + (size_t)y * srcStrideU;
        const uint8_t *sv = srcV + (size_t)y * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        for (int x = 0; x < uvW; x++) {
            duv[(size_t)x * 2u + 0u] = su[x];
            duv[(size_t)x * 2u + 1u] = sv[x];
        }
    }
#endif
}

/* Convert 10-bit low-aligned planar Y (YUV420P10LE) to high-aligned P010LE ('x420') Y (<< 6). */
static inline void xevdec_shift10_y_nt(uint8_t *dstY, size_t dstStrideY,
                                       const uint8_t *srcY, size_t srcStrideY,
                                       int w, int h) {
    if (!dstY || !srcY || w <= 0 || h <= 0)
        return;

#if defined(__x86_64__) && defined(__AVX2__)
    int used_nt_store = 0;
    for (int y = 0; y < h; y++) {
        const uint8_t *sy = srcY + (size_t)y * srcStrideY;
        uint8_t *dy = dstY + (size_t)y * dstStrideY;
        int x = 0;
        if ((((uintptr_t)dy) & 31u) == 0 && w >= 16) {
            for (; w - x >= 32; x += 32) {
                __m256i v0 = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sy + (size_t)x * 2u)), 6);
                __m256i v1 = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sy + (size_t)x * 2u + 32)), 6);
                _mm256_stream_si256((__m256i *)(void *)(dy + (size_t)x * 2u),      v0);
                _mm256_stream_si256((__m256i *)(void *)(dy + (size_t)x * 2u + 32), v1);
            }
            for (; w - x >= 16; x += 16) {
                __m256i v = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sy + (size_t)x * 2u)), 6);
                _mm256_stream_si256((__m256i *)(void *)(dy + (size_t)x * 2u), v);
            }
            used_nt_store = 1;
        } else if (w >= 16) {
            for (; w - x >= 16; x += 16) {
                __m256i v = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sy + (size_t)x * 2u)), 6);
                _mm256_storeu_si256((__m256i_u *)(void *)(dy + (size_t)x * 2u), v);
            }
        }
        for (; x < w; x++) {
            uint16_t val;
            memcpy(&val, sy + (size_t)x * 2u, sizeof(val));
            val = (uint16_t)(val << 6);
            memcpy(dy + (size_t)x * 2u, &val, sizeof(val));
        }
    }
    if (used_nt_store)
        _mm_sfence();
#else
    for (int y = 0; y < h; y++) {
        const uint8_t *sy = srcY + (size_t)y * srcStrideY;
        uint8_t *dy = dstY + (size_t)y * dstStrideY;
        for (int x = 0; x < w; x++) {
            uint16_t val;
            memcpy(&val, sy + (size_t)x * 2u, sizeof(val));
            val = (uint16_t)(val << 6);
            memcpy(dy + (size_t)x * 2u, &val, sizeof(val));
        }
    }
#endif
}

/* Convert 10-bit low-aligned planar U & V (YUV420P10LE) to high-aligned P010LE ('x420') UV (<< 6 + interleave). */
static inline void xevdec_interleave_uv10_nt(uint8_t *dstUV, size_t dstStrideUV,
                                             const uint8_t *srcU, size_t srcStrideU,
                                             const uint8_t *srcV, size_t srcStrideV,
                                             int uvW, int uvH) {
    if (!dstUV || !srcU || !srcV || uvW <= 0 || uvH <= 0)
        return;

#if defined(__x86_64__) && defined(__AVX2__)
    int used_nt_store = 0;
    for (int y = 0; y < uvH; y++) {
        const uint8_t *su = srcU + (size_t)y * srcStrideU;
        const uint8_t *sv = srcV + (size_t)y * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        int x = 0;
        if ((((uintptr_t)duv) & 31u) == 0 && uvW >= 16) {
            for (; uvW - x >= 16; x += 16) {
                __m256i u = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(su + (size_t)x * 2u)), 6);
                __m256i v = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sv + (size_t)x * 2u)), 6);
                __m256i lo = _mm256_unpacklo_epi16(u, v);
                __m256i hi = _mm256_unpackhi_epi16(u, v);
                __m256i out0 = _mm256_permute2x128_si256(lo, hi, 0x20);
                __m256i out1 = _mm256_permute2x128_si256(lo, hi, 0x31);
                _mm256_stream_si256((__m256i *)(void *)(duv + (size_t)x * 4u),      out0);
                _mm256_stream_si256((__m256i *)(void *)(duv + (size_t)x * 4u + 32), out1);
            }
            used_nt_store = 1;
        } else if (uvW >= 16) {
            for (; uvW - x >= 16; x += 16) {
                __m256i u = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(su + (size_t)x * 2u)), 6);
                __m256i v = _mm256_slli_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sv + (size_t)x * 2u)), 6);
                __m256i lo = _mm256_unpacklo_epi16(u, v);
                __m256i hi = _mm256_unpackhi_epi16(u, v);
                __m256i out0 = _mm256_permute2x128_si256(lo, hi, 0x20);
                __m256i out1 = _mm256_permute2x128_si256(lo, hi, 0x31);
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + (size_t)x * 4u),      out0);
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + (size_t)x * 4u + 32), out1);
            }
        }
        for (; x < uvW; x++) {
            uint16_t uval, vval;
            memcpy(&uval, su + (size_t)x * 2u, sizeof(uval));
            memcpy(&vval, sv + (size_t)x * 2u, sizeof(vval));
            uval = (uint16_t)(uval << 6);
            vval = (uint16_t)(vval << 6);
            memcpy(duv + (size_t)x * 4u + 0u, &uval, sizeof(uval));
            memcpy(duv + (size_t)x * 4u + 2u, &vval, sizeof(vval));
        }
    }
    if (used_nt_store)
        _mm_sfence();
#else
    for (int y = 0; y < uvH; y++) {
        const uint8_t *su = srcU + (size_t)y * srcStrideU;
        const uint8_t *sv = srcV + (size_t)y * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        for (int x = 0; x < uvW; x++) {
            uint16_t uval, vval;
            memcpy(&uval, su + (size_t)x * 2u, sizeof(uval));
            memcpy(&vval, sv + (size_t)x * 2u, sizeof(vval));
            uval = (uint16_t)(uval << 6);
            vval = (uint16_t)(vval << 6);
            memcpy(duv + (size_t)x * 4u + 0u, &uval, sizeof(uval));
            memcpy(duv + (size_t)x * 4u + 2u, &vval, sizeof(vval));
        }
    }
#endif
}

/* Fill a 2D image plane row-by-row with a constant byte using AVX2 non-temporal stores. */
static inline void xevdec_fill_rows_nt(uint8_t *dst, size_t dstStride,
                                       uint8_t value, size_t rowBytes, int rows) {
    if (!dst || rowBytes == 0 || rows <= 0)
        return;

#if defined(__x86_64__) && defined(__AVX2__)
    const __m256i v = _mm256_set1_epi8((char)value);
    int used_nt_store = 0;
    for (int y = 0; y < rows; y++) {
        uint8_t *drow = dst + (size_t)y * dstStride;
        size_t prologue = (32u - ((uintptr_t)drow & 31u)) & 31u;
        if (rowBytes < 32 || (rowBytes - prologue) < 32) {
            memset(drow, value, rowBytes);
            continue;
        }
        if (prologue > 0)
            memset(drow, value, prologue);

        size_t x = prologue;
        for (; rowBytes - x >= 128; x += 128) {
            _mm256_stream_si256((__m256i *)(void *)(drow + x),      v);
            _mm256_stream_si256((__m256i *)(void *)(drow + x + 32), v);
            _mm256_stream_si256((__m256i *)(void *)(drow + x + 64), v);
            _mm256_stream_si256((__m256i *)(void *)(drow + x + 96), v);
        }
        for (; rowBytes - x >= 32; x += 32) {
            _mm256_stream_si256((__m256i *)(void *)(drow + x), v);
        }
        used_nt_store = 1;
        if (x < rowBytes)
            memset(drow + x, value, rowBytes - x);
    }
    if (used_nt_store)
        _mm_sfence();
#else
    for (int y = 0; y < rows; y++)
        memset(dst + (size_t)y * dstStride, value, rowBytes);
#endif
}

/*
 * Downsample 8-bit planar YUV422P/YUVJ422P U & V planes (uvW x h) vertically 2:1
 * and interleave into biplanar NV12 UV plane (uvW*2 x ceil(h/2)) via AVX2 NT stores.
 * Uses exact rounded vertical average ((a + b + 1) >> 1 == _mm256_avg_epu8).
 */
static inline void xevdec_yuv422p_to_nv12_uv_nt(uint8_t *dstUV, size_t dstStrideUV,
                                                const uint8_t *srcU, size_t srcStrideU,
                                                const uint8_t *srcV, size_t srcStrideV,
                                                int w, int h) {
    if (!dstUV || !srcU || !srcV || w <= 0 || h <= 0)
        return;

    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;

#if defined(__x86_64__) && defined(__AVX2__)
    int used_nt_store = 0;
    for (int y = 0; y < uvH; y++) {
        const int y0 = y * 2;
        const int y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
        const uint8_t *su0 = srcU + (size_t)y0 * srcStrideU;
        const uint8_t *su1 = srcU + (size_t)y1 * srcStrideU;
        const uint8_t *sv0 = srcV + (size_t)y0 * srcStrideV;
        const uint8_t *sv1 = srcV + (size_t)y1 * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        int x = 0;
        if ((((uintptr_t)duv) & 31u) == 0 && uvW >= 32) {
            for (; uvW - x >= 32; x += 32) {
                __m256i u = _mm256_avg_epu8(
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(su0 + x)),
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(su1 + x)));
                __m256i v = _mm256_avg_epu8(
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(sv0 + x)),
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(sv1 + x)));
                __m256i lo = _mm256_unpacklo_epi8(u, v);
                __m256i hi = _mm256_unpackhi_epi8(u, v);
                __m256i out0 = _mm256_permute2x128_si256(lo, hi, 0x20);
                __m256i out1 = _mm256_permute2x128_si256(lo, hi, 0x31);
                _mm256_stream_si256((__m256i *)(void *)(duv + (size_t)x * 2u),      out0);
                _mm256_stream_si256((__m256i *)(void *)(duv + (size_t)x * 2u + 32), out1);
            }
            used_nt_store = 1;
        } else if (uvW >= 32) {
            for (; uvW - x >= 32; x += 32) {
                __m256i u = _mm256_avg_epu8(
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(su0 + x)),
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(su1 + x)));
                __m256i v = _mm256_avg_epu8(
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(sv0 + x)),
                    _mm256_loadu_si256((const __m256i_u *)(const void *)(sv1 + x)));
                __m256i lo = _mm256_unpacklo_epi8(u, v);
                __m256i hi = _mm256_unpackhi_epi8(u, v);
                __m256i out0 = _mm256_permute2x128_si256(lo, hi, 0x20);
                __m256i out1 = _mm256_permute2x128_si256(lo, hi, 0x31);
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + (size_t)x * 2u),      out0);
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + (size_t)x * 2u + 32), out1);
            }
        }
        for (; x < uvW; x++) {
            duv[(size_t)x * 2u + 0u] = (uint8_t)(((unsigned)su0[x] + (unsigned)su1[x] + 1u) >> 1);
            duv[(size_t)x * 2u + 1u] = (uint8_t)(((unsigned)sv0[x] + (unsigned)sv1[x] + 1u) >> 1);
        }
    }
    if (used_nt_store)
        _mm_sfence();
#else
    for (int y = 0; y < uvH; y++) {
        const int y0 = y * 2;
        const int y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
        const uint8_t *su0 = srcU + (size_t)y0 * srcStrideU;
        const uint8_t *su1 = srcU + (size_t)y1 * srcStrideU;
        const uint8_t *sv0 = srcV + (size_t)y0 * srcStrideV;
        const uint8_t *sv1 = srcV + (size_t)y1 * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        for (int x = 0; x < uvW; x++) {
            duv[(size_t)x * 2u + 0u] = (uint8_t)(((unsigned)su0[x] + (unsigned)su1[x] + 1u) >> 1);
            duv[(size_t)x * 2u + 1u] = (uint8_t)(((unsigned)sv0[x] + (unsigned)sv1[x] + 1u) >> 1);
        }
    }
#endif
}

/* Convert 8-bit planar YUV422P/YUVJ422P to biplanar NV12 ('420v'/'420f'). */
static inline void xevdec_yuv422p_to_nv12_nt(uint8_t *dstY, size_t dstStrideY,
                                             uint8_t *dstUV, size_t dstStrideUV,
                                             const uint8_t *srcY, size_t srcStrideY,
                                             const uint8_t *srcU, size_t srcStrideU,
                                             const uint8_t *srcV, size_t srcStrideV,
                                             int w, int h) {
    if (!dstY || !dstUV || !srcY || !srcU || !srcV || w <= 0 || h <= 0)
        return;
    xevdec_copy_rows_nt(dstY, dstStrideY, srcY, srcStrideY, (size_t)w, h);
    xevdec_yuv422p_to_nv12_uv_nt(dstUV, dstStrideUV, srcU, srcStrideU, srcV, srcStrideV, w, h);
}

/*
 * Downsample 8-bit planar YUV444P/YUVJ444P U & V planes (w x h) 2x2 box-filtered
 * ((p00 + p01 + p10 + p11 + 2) >> 2) and interleave into biplanar NV12 UV plane.
 * Uses AVX2 _mm256_maddubs_epi16 for zero double-rounding bias and single-step UV packing.
 */
static inline void xevdec_yuv444p_to_nv12_uv_nt(uint8_t *dstUV, size_t dstStrideUV,
                                                const uint8_t *srcU, size_t srcStrideU,
                                                const uint8_t *srcV, size_t srcStrideV,
                                                int w, int h) {
    if (!dstUV || !srcU || !srcV || w <= 0 || h <= 0)
        return;

    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;
    const int fullPairs = w / 2;

#if defined(__x86_64__) && defined(__AVX2__)
    const __m256i ones = _mm256_set1_epi8(1);
    const __m256i twos = _mm256_set1_epi16(2);
    int used_nt_store = 0;
    for (int y = 0; y < uvH; y++) {
        const int y0 = y * 2;
        const int y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
        const uint8_t *su0 = srcU + (size_t)y0 * srcStrideU;
        const uint8_t *su1 = srcU + (size_t)y1 * srcStrideU;
        const uint8_t *sv0 = srcV + (size_t)y0 * srcStrideV;
        const uint8_t *sv1 = srcV + (size_t)y1 * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        int x = 0;
        if ((((uintptr_t)duv) & 31u) == 0 && fullPairs >= 16) {
            for (; fullPairs - x >= 16; x += 16) {
                const size_t sx = (size_t)x * 2u;
                __m256i u0 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(su0 + sx)), ones);
                __m256i u1 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(su1 + sx)), ones);
                __m256i v0 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sv0 + sx)), ones);
                __m256i v1 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sv1 + sx)), ones);
                __m256i uAvg = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(u0, u1), twos), 2);
                __m256i vAvg = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(v0, v1), twos), 2);
                __m256i out = _mm256_or_si256(uAvg, _mm256_slli_epi16(vAvg, 8));
                _mm256_stream_si256((__m256i *)(void *)(duv + sx), out);
            }
            used_nt_store = 1;
        } else if (fullPairs >= 16) {
            for (; fullPairs - x >= 16; x += 16) {
                const size_t sx = (size_t)x * 2u;
                __m256i u0 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(su0 + sx)), ones);
                __m256i u1 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(su1 + sx)), ones);
                __m256i v0 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sv0 + sx)), ones);
                __m256i v1 = _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i_u *)(const void *)(sv1 + sx)), ones);
                __m256i uAvg = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(u0, u1), twos), 2);
                __m256i vAvg = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(v0, v1), twos), 2);
                __m256i out = _mm256_or_si256(uAvg, _mm256_slli_epi16(vAvg, 8));
                _mm256_storeu_si256((__m256i_u *)(void *)(duv + sx), out);
            }
        }
        for (; x < uvW; x++) {
            const int x0 = x * 2;
            const int x1 = (x0 + 1 < w) ? (x0 + 1) : x0;
            unsigned uSum = (unsigned)su0[x0] + (unsigned)su0[x1] + (unsigned)su1[x0] + (unsigned)su1[x1];
            unsigned vSum = (unsigned)sv0[x0] + (unsigned)sv0[x1] + (unsigned)sv1[x0] + (unsigned)sv1[x1];
            duv[(size_t)x * 2u + 0u] = (uint8_t)((uSum + 2u) >> 2);
            duv[(size_t)x * 2u + 1u] = (uint8_t)((vSum + 2u) >> 2);
        }
    }
    if (used_nt_store)
        _mm_sfence();
#else
    (void)fullPairs;
    for (int y = 0; y < uvH; y++) {
        const int y0 = y * 2;
        const int y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
        const uint8_t *su0 = srcU + (size_t)y0 * srcStrideU;
        const uint8_t *su1 = srcU + (size_t)y1 * srcStrideU;
        const uint8_t *sv0 = srcV + (size_t)y0 * srcStrideV;
        const uint8_t *sv1 = srcV + (size_t)y1 * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        for (int x = 0; x < uvW; x++) {
            const int x0 = x * 2;
            const int x1 = (x0 + 1 < w) ? (x0 + 1) : x0;
            unsigned uSum = (unsigned)su0[x0] + (unsigned)su0[x1] + (unsigned)su1[x0] + (unsigned)su1[x1];
            unsigned vSum = (unsigned)sv0[x0] + (unsigned)sv0[x1] + (unsigned)sv1[x0] + (unsigned)sv1[x1];
            duv[(size_t)x * 2u + 0u] = (uint8_t)((uSum + 2u) >> 2);
            duv[(size_t)x * 2u + 1u] = (uint8_t)((vSum + 2u) >> 2);
        }
    }
#endif
}

/* Convert 8-bit planar YUV444P/YUVJ444P to biplanar NV12 ('420v'/'420f'). */
static inline void xevdec_yuv444p_to_nv12_nt(uint8_t *dstY, size_t dstStrideY,
                                             uint8_t *dstUV, size_t dstStrideUV,
                                             const uint8_t *srcY, size_t srcStrideY,
                                             const uint8_t *srcU, size_t srcStrideU,
                                             const uint8_t *srcV, size_t srcStrideV,
                                             int w, int h) {
    if (!dstY || !dstUV || !srcY || !srcU || !srcV || w <= 0 || h <= 0)
        return;
    xevdec_copy_rows_nt(dstY, dstStrideY, srcY, srcStrideY, (size_t)w, h);
    xevdec_yuv444p_to_nv12_uv_nt(dstUV, dstStrideUV, srcU, srcStrideU, srcV, srcStrideV, w, h);
}

/* Convert 8-bit GRAY8 to biplanar NV12 ('420v'/'420f') with neutral 0x80 chroma. */
static inline void xevdec_gray8_to_nv12_nt(uint8_t *dstY, size_t dstStrideY,
                                           uint8_t *dstUV, size_t dstStrideUV,
                                           const uint8_t *srcY, size_t srcStrideY,
                                           int w, int h) {
    if (!dstY || !dstUV || !srcY || w <= 0 || h <= 0)
        return;
    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;
    xevdec_copy_rows_nt(dstY, dstStrideY, srcY, srcStrideY, (size_t)w, h);
    xevdec_fill_rows_nt(dstUV, dstStrideUV, 0x80u, (size_t)uvW * 2u, uvH);
}

#endif /* XEVDEC_COPY_H */

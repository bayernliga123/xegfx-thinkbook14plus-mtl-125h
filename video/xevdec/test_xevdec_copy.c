/*
 * test_xevdec_copy.c — ASan + UBSan unit tests for AVX2 streaming plane copy & YUV interleave helpers
 *
 * Build & run:
 *   xcrun clang -arch x86_64 -march=x86-64-v3 -O2 -g -Wall -Wextra -Werror \
 *     -fsanitize=address,undefined -fno-omit-frame-pointer \
 *     -Ivideo/xevdec \
 *     video/xevdec/test_xevdec_copy.c \
 *     -o /tmp/test_xevdec_copy && /tmp/test_xevdec_copy
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "xevdec_copy.h"

#if defined(__x86_64__) && !defined(__AVX2__)
#error "Compile test_xevdec_copy.c with -march=x86-64-v3 (or -mavx2) to test the AVX2 path"
#endif

static uint8_t pattern_byte(size_t idx, uint32_t seed) {
    uint32_t x = (uint32_t)idx * 2654435761u ^ seed;
    x ^= x >> 13;
    x *= 0x5bd1e995u;
    x ^= x >> 15;
    return (uint8_t)(x & 0xFFu);
}

static uint8_t canary_byte(size_t idx) {
    return (uint8_t)(0xA5u ^ ((idx * 37u + 11u) & 0xFFu));
}

static size_t align_up(size_t n, size_t a) {
    return (n + a - 1u) & ~(a - 1u);
}

static void *alloc_aligned64(size_t size) {
    void *p = NULL;
    size_t alloc_sz = align_up(size > 0 ? size : 64u, 64u);
    int rc = posix_memalign(&p, 64u, alloc_sz);
    assert(rc == 0 && p != NULL);
    return p;
}

static void fill_pattern(uint8_t *buf, size_t n, uint32_t seed) {
    for (size_t i = 0; i < n; i++)
        buf[i] = pattern_byte(i, seed);
}

static void fill_canary(uint8_t *buf, size_t n) {
    for (size_t i = 0; i < n; i++)
        buf[i] = canary_byte(i);
}

static void ref_copy_rows(uint8_t *dst, size_t dstStride,
                          const uint8_t *src, size_t srcStride,
                          size_t rowBytes, int rows) {
    for (int y = 0; y < rows; y++)
        memcpy(dst + (size_t)y * dstStride, src + (size_t)y * srcStride, rowBytes);
}

static void ref_interleave_uv8(uint8_t *dstUV, size_t dstStrideUV,
                               const uint8_t *srcU, size_t srcStrideU,
                               const uint8_t *srcV, size_t srcStrideV,
                               int uvW, int uvH) {
    for (int y = 0; y < uvH; y++) {
        const uint8_t *su = srcU + (size_t)y * srcStrideU;
        const uint8_t *sv = srcV + (size_t)y * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        for (int x = 0; x < uvW; x++) {
            duv[(size_t)x * 2u + 0u] = su[x];
            duv[(size_t)x * 2u + 1u] = sv[x];
        }
    }
}

static void ref_shift10_y(uint8_t *dstY, size_t dstStrideY,
                          const uint8_t *srcY, size_t srcStrideY,
                          int w, int h) {
    for (int y = 0; y < h; y++) {
        const uint8_t *sy = srcY + (size_t)y * srcStrideY;
        uint8_t *dy = dstY + (size_t)y * dstStrideY;
        for (int x = 0; x < w; x++) {
            uint16_t val;
            memcpy(&val, sy + (size_t)x * 2u, 2u);
            val = (uint16_t)(val << 6);
            memcpy(dy + (size_t)x * 2u, &val, 2u);
        }
    }
}

static void ref_interleave_uv10(uint8_t *dstUV, size_t dstStrideUV,
                                const uint8_t *srcU, size_t srcStrideU,
                                const uint8_t *srcV, size_t srcStrideV,
                                int uvW, int uvH) {
    for (int y = 0; y < uvH; y++) {
        const uint8_t *su = srcU + (size_t)y * srcStrideU;
        const uint8_t *sv = srcV + (size_t)y * srcStrideV;
        uint8_t *duv = dstUV + (size_t)y * dstStrideUV;
        for (int x = 0; x < uvW; x++) {
            uint16_t uval, vval;
            memcpy(&uval, su + (size_t)x * 2u, 2u);
            memcpy(&vval, sv + (size_t)x * 2u, 2u);
            uval = (uint16_t)(uval << 6);
            vval = (uint16_t)(vval << 6);
            memcpy(duv + (size_t)x * 4u + 0u, &uval, 2u);
            memcpy(duv + (size_t)x * 4u + 2u, &vval, 2u);
        }
    }
}

static void ref_fill_rows(uint8_t *dst, size_t dstStride, uint8_t value, size_t rowBytes, int rows) {
    for (int y = 0; y < rows; y++)
        memset(dst + (size_t)y * dstStride, value, rowBytes);
}

static void ref_yuv422p_to_nv12_uv(uint8_t *dstUV, size_t dstStrideUV,
                                   const uint8_t *srcU, size_t srcStrideU,
                                   const uint8_t *srcV, size_t srcStrideV,
                                   int w, int h) {
    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;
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
}

static void ref_yuv444p_to_nv12_uv(uint8_t *dstUV, size_t dstStrideUV,
                                   const uint8_t *srcU, size_t srcStrideU,
                                   const uint8_t *srcV, size_t srcStrideV,
                                   int w, int h) {
    const int uvW = (w + 1) / 2;
    const int uvH = (h + 1) / 2;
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
}

/* Verify plane copy with leading/trailing guard bytes and inter-row stride canaries. */
static void verify_copy_rows_case(size_t rowBytes, int rows,
                                  size_t srcStride, size_t dstStride,
                                  size_t srcOff, size_t dstOff,
                                  uint32_t seed) {
    assert(srcStride >= rowBytes);
    assert(dstStride >= rowBytes);
    const size_t guard = 64u;
    const size_t srcSpan = (size_t)rows * srcStride;
    const size_t dstSpan = (size_t)rows * dstStride;
    const size_t srcAlloc = guard + srcOff + srcSpan + guard;
    const size_t dstAlloc = guard + dstOff + dstSpan + guard;

    uint8_t *srcBase = (uint8_t *)alloc_aligned64(srcAlloc);
    uint8_t *dstBase = (uint8_t *)alloc_aligned64(dstAlloc);
    uint8_t *refBase = (uint8_t *)alloc_aligned64(dstAlloc);

    fill_pattern(srcBase, srcAlloc, seed);
    fill_canary(dstBase, dstAlloc);
    memcpy(refBase, dstBase, dstAlloc);

    const uint8_t *src = srcBase + guard + srcOff;
    uint8_t *dst = dstBase + guard + dstOff;
    uint8_t *ref = refBase + guard + dstOff;

    ref_copy_rows(ref, dstStride, src, srcStride, rowBytes, rows);
    xevdec_copy_rows_nt(dst, dstStride, src, srcStride, rowBytes, rows);

    if (memcmp(dstBase, refBase, dstAlloc) != 0) {
        fprintf(stderr,
                "FAIL copy_rows rowBytes=%zu rows=%d srcStride=%zu dstStride=%zu srcOff=%zu dstOff=%zu\n",
                rowBytes, rows, srcStride, dstStride, srcOff, dstOff);
        abort();
    }

    free(srcBase);
    free(dstBase);
    free(refBase);
}

/* Tight exact-size heap allocation so ASan detects even a 1-byte over-read or over-write! */
static void verify_copy_rows_tight_asan(size_t rowBytes, int rows,
                                        size_t srcStride, size_t dstStride,
                                        size_t srcOff, size_t dstOff,
                                        uint32_t seed) {
    assert(rows > 0 && rowBytes > 0);
    assert(srcStride >= rowBytes && dstStride >= rowBytes);
    const size_t srcNeed = srcOff + (size_t)(rows - 1) * srcStride + rowBytes;
    const size_t dstNeed = dstOff + (size_t)(rows - 1) * dstStride + rowBytes;

    uint8_t *srcRaw = (uint8_t *)malloc(srcNeed);
    uint8_t *dstRaw = (uint8_t *)malloc(dstNeed);
    uint8_t *refRaw = (uint8_t *)malloc(dstNeed);
    assert(srcRaw && dstRaw && refRaw);

    fill_pattern(srcRaw, srcNeed, seed);
    fill_canary(dstRaw, dstNeed);
    memcpy(refRaw, dstRaw, dstNeed);

    ref_copy_rows(refRaw + dstOff, dstStride, srcRaw + srcOff, srcStride, rowBytes, rows);
    xevdec_copy_rows_nt(dstRaw + dstOff, dstStride, srcRaw + srcOff, srcStride, rowBytes, rows);

    if (memcmp(dstRaw, refRaw, dstNeed) != 0) {
        fprintf(stderr,
                "FAIL tight_asan rowBytes=%zu rows=%d srcStride=%zu dstStride=%zu srcOff=%zu dstOff=%zu\n",
                rowBytes, rows, srcStride, dstStride, srcOff, dstOff);
        abort();
    }

    free(srcRaw);
    free(dstRaw);
    free(refRaw);
}

static void test_nv12_and_p010_resolutions(void) {
    struct { int w; int h; } dims[] = {
        { 1, 1 },
        { 15, 7 },
        { 31, 9 },
        { 32, 8 },
        { 33, 11 },
        { 63, 17 },
        { 64, 16 },
        { 65, 19 },
        { 127, 13 },
        { 128, 12 },
        { 129, 15 },
        { 854, 480 },
        { 1920, 1080 },
        { 3840, 2160 },
    };

    const size_t nDims = sizeof(dims) / sizeof(dims[0]);
    for (size_t i = 0; i < nDims; i++) {
        const int w = dims[i].w;
        const int h = dims[i].h;
        const int uvW = (w + 1) / 2;
        const int uvH = (h + 1) / 2;

        /* Test NV12 ('420v'/'420f') with aligned, padded IOSurface-like, and mismatched odd strides */
        struct { size_t sPadY, dPadY, sPadUV, dPadUV, sOff, dOff; } cases[] = {
            { 0,  0,  0,  0,  0,  0 },
            { 0, 64,  0, 64,  0,  0 },
            { 32, 64, 32, 64, 0,  0 },
            { 64, 32, 64, 32, 0,  0 },
            { 1,  17, 3,  19, 7,  7 },   /* same misalign -> NT store after prologue */
            { 13, 5,  9,  11, 5,  19 },  /* different misalign -> storeu after aligned NT load */
            { 0,  0,  0,  0,  31, 1 },   /* extreme boundary offsets */
        };
        const size_t nCases = (w >= 1920) ? 4u : (sizeof(cases) / sizeof(cases[0]));

        for (size_t c = 0; c < nCases; c++) {
            /* NV12 */
            {
                const size_t rowY = (size_t)w;
                const size_t rowUV = (size_t)uvW * 2u;
                const size_t sStrideY = (c < 4) ? align_up(rowY + cases[c].sPadY, 64u) : (rowY + cases[c].sPadY);
                const size_t dStrideY = (c < 4) ? align_up(rowY + cases[c].dPadY, 64u) : (rowY + cases[c].dPadY);
                const size_t sStrideUV = (c < 4) ? align_up(rowUV + cases[c].sPadUV, 64u) : (rowUV + cases[c].sPadUV);
                const size_t dStrideUV = (c < 4) ? align_up(rowUV + cases[c].dPadUV, 64u) : (rowUV + cases[c].dPadUV);
                const size_t guard = 64u;
                const size_t sOff = cases[c].sOff;
                const size_t dOff = cases[c].dOff;

                const size_t sSzY  = guard + sOff + (size_t)h * sStrideY + guard;
                const size_t dSzY  = guard + dOff + (size_t)h * dStrideY + guard;
                const size_t sSzUV = guard + sOff + (size_t)uvH * sStrideUV + guard;
                const size_t dSzUV = guard + dOff + (size_t)uvH * dStrideUV + guard;

                uint8_t *sY  = (uint8_t *)alloc_aligned64(sSzY);
                uint8_t *dY  = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *rY  = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *sUV = (uint8_t *)alloc_aligned64(sSzUV);
                uint8_t *dUV = (uint8_t *)alloc_aligned64(dSzUV);
                uint8_t *rUV = (uint8_t *)alloc_aligned64(dSzUV);

                fill_pattern(sY, sSzY, 0x1000u + (uint32_t)(i * 31 + c));
                fill_pattern(sUV, sSzUV, 0x2000u + (uint32_t)(i * 31 + c));
                fill_canary(dY, dSzY);
                fill_canary(dUV, dSzUV);
                memcpy(rY, dY, dSzY);
                memcpy(rUV, dUV, dSzUV);

                ref_copy_rows(rY + guard + dOff, dStrideY, sY + guard + sOff, sStrideY, rowY, h);
                ref_copy_rows(rUV + guard + dOff, dStrideUV, sUV + guard + sOff, sStrideUV, rowUV, uvH);

                xevdec_copy_nv12_planes(dY + guard + dOff, dStrideY,
                                        dUV + guard + dOff, dStrideUV,
                                        sY + guard + sOff, sStrideY,
                                        sUV + guard + sOff, sStrideUV, w, h);

                assert(memcmp(dY, rY, dSzY) == 0);
                assert(memcmp(dUV, rUV, dSzUV) == 0);

                free(sY); free(dY); free(rY);
                free(sUV); free(dUV); free(rUV);
            }

            /* P010LE ('x420') */
            {
                const size_t rowY = (size_t)w * 2u;
                const size_t rowUV = (size_t)uvW * 4u;
                const size_t sStrideY = (c < 4) ? align_up(rowY + cases[c].sPadY, 64u) : (rowY + cases[c].sPadY);
                const size_t dStrideY = (c < 4) ? align_up(rowY + cases[c].dPadY, 64u) : (rowY + cases[c].dPadY);
                const size_t sStrideUV = (c < 4) ? align_up(rowUV + cases[c].sPadUV, 64u) : (rowUV + cases[c].sPadUV);
                const size_t dStrideUV = (c < 4) ? align_up(rowUV + cases[c].dPadUV, 64u) : (rowUV + cases[c].dPadUV);
                const size_t guard = 64u;
                const size_t sOff = cases[c].sOff;
                const size_t dOff = cases[c].dOff;

                const size_t sSzY  = guard + sOff + (size_t)h * sStrideY + guard;
                const size_t dSzY  = guard + dOff + (size_t)h * dStrideY + guard;
                const size_t sSzUV = guard + sOff + (size_t)uvH * sStrideUV + guard;
                const size_t dSzUV = guard + dOff + (size_t)uvH * dStrideUV + guard;

                uint8_t *sY  = (uint8_t *)alloc_aligned64(sSzY);
                uint8_t *dY  = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *rY  = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *sUV = (uint8_t *)alloc_aligned64(sSzUV);
                uint8_t *dUV = (uint8_t *)alloc_aligned64(dSzUV);
                uint8_t *rUV = (uint8_t *)alloc_aligned64(dSzUV);

                fill_pattern(sY, sSzY, 0x3000u + (uint32_t)(i * 31 + c));
                fill_pattern(sUV, sSzUV, 0x4000u + (uint32_t)(i * 31 + c));
                fill_canary(dY, dSzY);
                fill_canary(dUV, dSzUV);
                memcpy(rY, dY, dSzY);
                memcpy(rUV, dUV, dSzUV);

                ref_copy_rows(rY + guard + dOff, dStrideY, sY + guard + sOff, sStrideY, rowY, h);
                ref_copy_rows(rUV + guard + dOff, dStrideUV, sUV + guard + sOff, sStrideUV, rowUV, uvH);

                xevdec_copy_p010_planes(dY + guard + dOff, dStrideY,
                                        dUV + guard + dOff, dStrideUV,
                                        sY + guard + sOff, sStrideY,
                                        sUV + guard + sOff, sStrideUV, w, h);

                assert(memcmp(dY, rY, dSzY) == 0);
                assert(memcmp(dUV, rUV, dSzUV) == 0);

                free(sY); free(dY); free(rY);
                free(sUV); free(dUV); free(rUV);
            }
        }
    }

    /* Extra misaligned tests specifically on 1920x1080 and 3840x2160 */
    verify_copy_rows_case(1920, 1080, 1920 + 13, 2048, 7, 0, 0x7701u);
    verify_copy_rows_case(1920, 1080, 2048, 1920 + 19, 0, 11, 0x7702u);
    verify_copy_rows_case(3840 * 2u, 2160, 3840 * 2u + 64, 3840 * 2u + 128, 0, 0, 0x7703u);
    verify_copy_rows_case(3840, 2160, 3840 + 5, 3840 + 29, 17, 17, 0x7704u);
    verify_copy_rows_case(3840, 2160, 3840 + 5, 3840 + 29, 17, 23, 0x7705u);
    printf("[PASS] NV12 & P010 resolution/stride suite (including 63x17, 854x480, 1920x1080, 3840x2160)\n");
}

static void test_all_32x32_alignments(void) {
    /* Exhaustive +0..+31 src offset x +0..+31 dst offset across key row widths */
    const size_t widths[] = { 1, 15, 31, 32, 33, 62, 63, 64, 65, 127, 128, 129, 255, 256, 257, 319 };
    const size_t nW = sizeof(widths) / sizeof(widths[0]);

    for (size_t wi = 0; wi < nW; wi++) {
        const size_t rw = widths[wi];
        /* Full 32x32 matrix on critical boundary widths */
        if (rw == 31 || rw == 32 || rw == 63 || rw == 129 || rw == 319) {
            for (size_t sOff = 0; sOff < 32; sOff++) {
                for (size_t dOff = 0; dOff < 32; dOff++) {
                    verify_copy_rows_case(rw, 5, rw + (sOff % 7), rw + (dOff % 11),
                                          sOff, dOff, (uint32_t)(rw * 1024 + sOff * 32 + dOff));
                }
            }
        } else {
            for (size_t off = 0; off < 32; off++) {
                verify_copy_rows_case(rw, 7, rw, rw + 17, off, off, (uint32_t)(rw * 97 + off));
                verify_copy_rows_case(rw, 7, rw + 13, rw + 3, off, (off + 9) & 31u, (uint32_t)(rw * 131 + off));
            }
        }
        /* Tight ASan boundary checks with zero slack past last row */
        for (size_t off = 0; off < 32; off++) {
            verify_copy_rows_tight_asan(rw, 5, rw, rw, off, off, (uint32_t)(0x5500 + rw + off));
            verify_copy_rows_tight_asan(rw, 5, rw + 7, rw + 19, off, (off + 13) & 31u, (uint32_t)(0x6600 + rw + off));
        }
    }
    printf("[PASS] Exhaustive +0..+31 src/dst alignment matrix & tight ASan OOB checks\n");
}

static void test_planar_interleave_and_10bit_shift(void) {
    const int widths[] = { 1, 2, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 427, 854, 960, 1920 };
    const size_t nW = sizeof(widths) / sizeof(widths[0]);
    const int h = 9;
    const size_t guard = 64u;

    for (size_t wi = 0; wi < nW; wi++) {
        const int w = widths[wi];
        const size_t offsets[][2] = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 7, 15 }, { 16, 16 }, { 31, 31 }, { 13, 29 } };
        for (size_t oi = 0; oi < sizeof(offsets) / sizeof(offsets[0]); oi++) {
            const size_t sOff = offsets[oi][0];
            const size_t dOff = offsets[oi][1];

            /* 1. xevdec_interleave_uv8_nt */
            {
                const size_t sStrideU = (size_t)w + (oi * 5u);
                const size_t sStrideV = (size_t)w + (oi * 7u + 3u);
                const size_t dStride  = (oi == 0) ? align_up((size_t)w * 2u, 32u) : ((size_t)w * 2u + oi * 3u);
                const size_t sSzU = guard + sOff + (size_t)h * sStrideU + guard;
                const size_t sSzV = guard + sOff + (size_t)h * sStrideV + guard;
                const size_t dSz  = guard + dOff + (size_t)h * dStride + guard;

                uint8_t *sU = (uint8_t *)alloc_aligned64(sSzU);
                uint8_t *sV = (uint8_t *)alloc_aligned64(sSzV);
                uint8_t *d  = (uint8_t *)alloc_aligned64(dSz);
                uint8_t *r  = (uint8_t *)alloc_aligned64(dSz);

                fill_pattern(sU, sSzU, 0xA100u + (uint32_t)(wi * 17 + oi));
                fill_pattern(sV, sSzV, 0xB200u + (uint32_t)(wi * 17 + oi));
                fill_canary(d, dSz);
                memcpy(r, d, dSz);

                ref_interleave_uv8(r + guard + dOff, dStride, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV, w, h);
                xevdec_interleave_uv8_nt(d + guard + dOff, dStride, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV, w, h);
                assert(memcmp(d, r, dSz) == 0);

                free(sU); free(sV); free(d); free(r);
            }

            /* 2. xevdec_shift10_y_nt */
            {
                const size_t rowBytes = (size_t)w * 2u;
                const size_t sStride = rowBytes + oi * 5u;
                const size_t dStride = (oi == 0) ? align_up(rowBytes, 32u) : (rowBytes + oi * 7u);
                const size_t sSz = guard + sOff + (size_t)h * sStride + guard;
                const size_t dSz = guard + dOff + (size_t)h * dStride + guard;

                uint8_t *s = (uint8_t *)alloc_aligned64(sSz);
                uint8_t *d = (uint8_t *)alloc_aligned64(dSz);
                uint8_t *r = (uint8_t *)alloc_aligned64(dSz);

                fill_pattern(s, sSz, 0xC300u + (uint32_t)(wi * 19 + oi));
                fill_canary(d, dSz);
                memcpy(r, d, dSz);

                ref_shift10_y(r + guard + dOff, dStride, s + guard + sOff, sStride, w, h);
                xevdec_shift10_y_nt(d + guard + dOff, dStride, s + guard + sOff, sStride, w, h);
                assert(memcmp(d, r, dSz) == 0);

                free(s); free(d); free(r);
            }

            /* 3. xevdec_interleave_uv10_nt */
            {
                const size_t sStrideU = (size_t)w * 2u + oi * 3u;
                const size_t sStrideV = (size_t)w * 2u + oi * 9u;
                const size_t dStride  = (oi == 0) ? align_up((size_t)w * 4u, 32u) : ((size_t)w * 4u + oi * 5u);
                const size_t sSzU = guard + sOff + (size_t)h * sStrideU + guard;
                const size_t sSzV = guard + sOff + (size_t)h * sStrideV + guard;
                const size_t dSz  = guard + dOff + (size_t)h * dStride + guard;

                uint8_t *sU = (uint8_t *)alloc_aligned64(sSzU);
                uint8_t *sV = (uint8_t *)alloc_aligned64(sSzV);
                uint8_t *d  = (uint8_t *)alloc_aligned64(dSz);
                uint8_t *r  = (uint8_t *)alloc_aligned64(dSz);

                fill_pattern(sU, sSzU, 0xD400u + (uint32_t)(wi * 23 + oi));
                fill_pattern(sV, sSzV, 0xE500u + (uint32_t)(wi * 23 + oi));
                fill_canary(d, dSz);
                memcpy(r, d, dSz);

                ref_interleave_uv10(r + guard + dOff, dStride, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV, w, h);
                xevdec_interleave_uv10_nt(d + guard + dOff, dStride, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV, w, h);
                assert(memcmp(d, r, dSz) == 0);

                free(sU); free(sV); free(d); free(r);
            }
        }
    }
    printf("[PASS] AVX2 YUV420P UV interleave & YUV420P10LE shift+interleave suite\n");
}

static void test_subsampling_and_gray8_to_nv12(void) {
    struct { int w; int h; } dims[] = {
        { 1, 1 },
        { 1, 2 },
        { 2, 1 },
        { 3, 3 },
        { 15, 7 },
        { 31, 9 },
        { 32, 8 },
        { 33, 11 },
        { 63, 17 },
        { 64, 16 },
        { 65, 19 },
        { 127, 13 },
        { 128, 12 },
        { 129, 15 },
        { 854, 480 },
        { 1920, 1080 },
        { 3840, 2160 },
    };
    const size_t nDims = sizeof(dims) / sizeof(dims[0]);
    const size_t guard = 64u;
    const size_t offsets[][2] = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 7, 15 }, { 16, 16 }, { 31, 31 }, { 13, 29 } };

    for (size_t di = 0; di < nDims; di++) {
        const int w = dims[di].w;
        const int h = dims[di].h;
        const int uvW = (w + 1) / 2;
        const int uvH = (h + 1) / 2;
        const size_t nOff = (w >= 1920) ? 3u : (sizeof(offsets) / sizeof(offsets[0]));

        for (size_t oi = 0; oi < nOff; oi++) {
            const size_t sOff = offsets[oi][0];
            const size_t dOff = offsets[oi][1];
            const size_t dStrideY  = (oi == 0) ? align_up((size_t)w, 64u) : ((size_t)w + oi * 7u);
            const size_t dStrideUV = (oi == 0) ? align_up((size_t)uvW * 2u, 64u) : ((size_t)uvW * 2u + oi * 5u);
            const size_t dSzY  = guard + dOff + (size_t)h * dStrideY + guard;
            const size_t dSzUV = guard + dOff + (size_t)uvH * dStrideUV + guard;

            /* 1. YUV422P -> NV12 (chroma planes are uvW x h) */
            {
                const size_t sStrideY = (size_t)w + oi * 5u;
                const size_t sStrideU = (size_t)uvW + oi * 3u;
                const size_t sStrideV = (size_t)uvW + oi * 9u + 1u;
                const size_t sSzY = guard + sOff + (size_t)h * sStrideY + guard;
                const size_t sSzU = guard + sOff + (size_t)h * sStrideU + guard;
                const size_t sSzV = guard + sOff + (size_t)h * sStrideV + guard;

                uint8_t *sY = (uint8_t *)alloc_aligned64(sSzY);
                uint8_t *sU = (uint8_t *)alloc_aligned64(sSzU);
                uint8_t *sV = (uint8_t *)alloc_aligned64(sSzV);
                uint8_t *dY = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *rY = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *dUV = (uint8_t *)alloc_aligned64(dSzUV);
                uint8_t *rUV = (uint8_t *)alloc_aligned64(dSzUV);

                fill_pattern(sY, sSzY, 0x1100u + (uint32_t)(di * 37 + oi));
                fill_pattern(sU, sSzU, 0x2200u + (uint32_t)(di * 37 + oi));
                fill_pattern(sV, sSzV, 0x3300u + (uint32_t)(di * 37 + oi));
                fill_canary(dY, dSzY);
                fill_canary(dUV, dSzUV);
                memcpy(rY, dY, dSzY);
                memcpy(rUV, dUV, dSzUV);

                ref_copy_rows(rY + guard + dOff, dStrideY, sY + guard + sOff, sStrideY, (size_t)w, h);
                ref_yuv422p_to_nv12_uv(rUV + guard + dOff, dStrideUV, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV, w, h);

                xevdec_yuv422p_to_nv12_nt(dY + guard + dOff, dStrideY, dUV + guard + dOff, dStrideUV,
                                          sY + guard + sOff, sStrideY, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV,
                                          w, h);
                assert(memcmp(dY, rY, dSzY) == 0);
                assert(memcmp(dUV, rUV, dSzUV) == 0);

                free(sY); free(sU); free(sV); free(dY); free(rY); free(dUV); free(rUV);
            }

            /* 2. YUV444P -> NV12 (chroma planes are w x h) */
            {
                const size_t sStrideY = (size_t)w + oi * 3u;
                const size_t sStrideU = (size_t)w + oi * 7u;
                const size_t sStrideV = (size_t)w + oi * 11u + 1u;
                const size_t sSzY = guard + sOff + (size_t)h * sStrideY + guard;
                const size_t sSzU = guard + sOff + (size_t)h * sStrideU + guard;
                const size_t sSzV = guard + sOff + (size_t)h * sStrideV + guard;

                uint8_t *sY = (uint8_t *)alloc_aligned64(sSzY);
                uint8_t *sU = (uint8_t *)alloc_aligned64(sSzU);
                uint8_t *sV = (uint8_t *)alloc_aligned64(sSzV);
                uint8_t *dY = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *rY = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *dUV = (uint8_t *)alloc_aligned64(dSzUV);
                uint8_t *rUV = (uint8_t *)alloc_aligned64(dSzUV);

                fill_pattern(sY, sSzY, 0x4400u + (uint32_t)(di * 41 + oi));
                fill_pattern(sU, sSzU, 0x5500u + (uint32_t)(di * 41 + oi));
                fill_pattern(sV, sSzV, 0x6600u + (uint32_t)(di * 41 + oi));
                fill_canary(dY, dSzY);
                fill_canary(dUV, dSzUV);
                memcpy(rY, dY, dSzY);
                memcpy(rUV, dUV, dSzUV);

                ref_copy_rows(rY + guard + dOff, dStrideY, sY + guard + sOff, sStrideY, (size_t)w, h);
                ref_yuv444p_to_nv12_uv(rUV + guard + dOff, dStrideUV, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV, w, h);

                xevdec_yuv444p_to_nv12_nt(dY + guard + dOff, dStrideY, dUV + guard + dOff, dStrideUV,
                                          sY + guard + sOff, sStrideY, sU + guard + sOff, sStrideU, sV + guard + sOff, sStrideV,
                                          w, h);
                assert(memcmp(dY, rY, dSzY) == 0);
                assert(memcmp(dUV, rUV, dSzUV) == 0);

                free(sY); free(sU); free(sV); free(dY); free(rY); free(dUV); free(rUV);
            }

            /* 3. GRAY8 -> NV12 (Y copy + 0x80 UV fill) */
            {
                const size_t sStrideY = (size_t)w + oi * 5u;
                const size_t sSzY = guard + sOff + (size_t)h * sStrideY + guard;

                uint8_t *sY = (uint8_t *)alloc_aligned64(sSzY);
                uint8_t *dY = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *rY = (uint8_t *)alloc_aligned64(dSzY);
                uint8_t *dUV = (uint8_t *)alloc_aligned64(dSzUV);
                uint8_t *rUV = (uint8_t *)alloc_aligned64(dSzUV);

                fill_pattern(sY, sSzY, 0x7700u + (uint32_t)(di * 43 + oi));
                fill_canary(dY, dSzY);
                fill_canary(dUV, dSzUV);
                memcpy(rY, dY, dSzY);
                memcpy(rUV, dUV, dSzUV);

                ref_copy_rows(rY + guard + dOff, dStrideY, sY + guard + sOff, sStrideY, (size_t)w, h);
                ref_fill_rows(rUV + guard + dOff, dStrideUV, 0x80u, (size_t)uvW * 2u, uvH);

                xevdec_gray8_to_nv12_nt(dY + guard + dOff, dStrideY, dUV + guard + dOff, dStrideUV,
                                        sY + guard + sOff, sStrideY, w, h);
                assert(memcmp(dY, rY, dSzY) == 0);
                assert(memcmp(dUV, rUV, dSzUV) == 0);

                free(sY); free(dY); free(rY); free(dUV); free(rUV);
            }
        }
    }

    /* Tight exact-size heap ASan OOB verification for odd dimensions (zero bytes slack past last pixel) */
    struct { int w; int h; } tightDims[] = {
        { 1, 1 }, { 3, 3 }, { 31, 7 }, { 32, 8 }, { 33, 9 }, { 63, 15 }, { 64, 16 }, { 65, 17 }, { 129, 13 }
    };
    for (size_t ti = 0; ti < sizeof(tightDims) / sizeof(tightDims[0]); ti++) {
        const int w = tightDims[ti].w;
        const int h = tightDims[ti].h;
        const int uvW = (w + 1) / 2;
        const int uvH = (h + 1) / 2;

        /* Tight YUV422P -> NV12 */
        {
            const size_t ySz = (size_t)h * (size_t)w;
            const size_t cSz = (size_t)h * (size_t)uvW;
            const size_t uvSz = (size_t)uvH * (size_t)uvW * 2u;
            uint8_t *sY = (uint8_t *)malloc(ySz);
            uint8_t *sU = (uint8_t *)malloc(cSz);
            uint8_t *sV = (uint8_t *)malloc(cSz);
            uint8_t *dY = (uint8_t *)malloc(ySz);
            uint8_t *rY = (uint8_t *)malloc(ySz);
            uint8_t *dUV = (uint8_t *)malloc(uvSz);
            uint8_t *rUV = (uint8_t *)malloc(uvSz);
            assert(sY && sU && sV && dY && rY && dUV && rUV);
            fill_pattern(sY, ySz, 0x8100u + (uint32_t)ti);
            fill_pattern(sU, cSz, 0x8200u + (uint32_t)ti);
            fill_pattern(sV, cSz, 0x8300u + (uint32_t)ti);
            ref_copy_rows(rY, (size_t)w, sY, (size_t)w, (size_t)w, h);
            ref_yuv422p_to_nv12_uv(rUV, (size_t)uvW * 2u, sU, (size_t)uvW, sV, (size_t)uvW, w, h);
            xevdec_yuv422p_to_nv12_nt(dY, (size_t)w, dUV, (size_t)uvW * 2u, sY, (size_t)w, sU, (size_t)uvW, sV, (size_t)uvW, w, h);
            assert(memcmp(dY, rY, ySz) == 0 && memcmp(dUV, rUV, uvSz) == 0);
            free(sY); free(sU); free(sV); free(dY); free(rY); free(dUV); free(rUV);
        }

        /* Tight YUV444P -> NV12 */
        {
            const size_t pSz = (size_t)h * (size_t)w;
            const size_t uvSz = (size_t)uvH * (size_t)uvW * 2u;
            uint8_t *sY = (uint8_t *)malloc(pSz);
            uint8_t *sU = (uint8_t *)malloc(pSz);
            uint8_t *sV = (uint8_t *)malloc(pSz);
            uint8_t *dY = (uint8_t *)malloc(pSz);
            uint8_t *rY = (uint8_t *)malloc(pSz);
            uint8_t *dUV = (uint8_t *)malloc(uvSz);
            uint8_t *rUV = (uint8_t *)malloc(uvSz);
            assert(sY && sU && sV && dY && rY && dUV && rUV);
            fill_pattern(sY, pSz, 0x9100u + (uint32_t)ti);
            fill_pattern(sU, pSz, 0x9200u + (uint32_t)ti);
            fill_pattern(sV, pSz, 0x9300u + (uint32_t)ti);
            ref_copy_rows(rY, (size_t)w, sY, (size_t)w, (size_t)w, h);
            ref_yuv444p_to_nv12_uv(rUV, (size_t)uvW * 2u, sU, (size_t)w, sV, (size_t)w, w, h);
            xevdec_yuv444p_to_nv12_nt(dY, (size_t)w, dUV, (size_t)uvW * 2u, sY, (size_t)w, sU, (size_t)w, sV, (size_t)w, w, h);
            assert(memcmp(dY, rY, pSz) == 0 && memcmp(dUV, rUV, uvSz) == 0);
            free(sY); free(sU); free(sV); free(dY); free(rY); free(dUV); free(rUV);
        }

        /* Tight GRAY8 -> NV12 */
        {
            const size_t ySz = (size_t)h * (size_t)w;
            const size_t uvSz = (size_t)uvH * (size_t)uvW * 2u;
            uint8_t *sY = (uint8_t *)malloc(ySz);
            uint8_t *dY = (uint8_t *)malloc(ySz);
            uint8_t *rY = (uint8_t *)malloc(ySz);
            uint8_t *dUV = (uint8_t *)malloc(uvSz);
            uint8_t *rUV = (uint8_t *)malloc(uvSz);
            assert(sY && dY && rY && dUV && rUV);
            fill_pattern(sY, ySz, 0xA100u + (uint32_t)ti);
            ref_copy_rows(rY, (size_t)w, sY, (size_t)w, (size_t)w, h);
            ref_fill_rows(rUV, (size_t)uvW * 2u, 0x80u, (size_t)uvW * 2u, uvH);
            xevdec_gray8_to_nv12_nt(dY, (size_t)w, dUV, (size_t)uvW * 2u, sY, (size_t)w, w, h);
            assert(memcmp(dY, rY, ySz) == 0 && memcmp(dUV, rUV, uvSz) == 0);
            free(sY); free(dY); free(rY); free(dUV); free(rUV);
        }
    }

    /* Exhaustive +0..+31 destination alignment checks for xevdec_fill_rows_nt */
    const size_t fillWidths[] = { 1, 15, 31, 32, 33, 63, 64, 127, 128, 129, 257 };
    for (size_t fi = 0; fi < sizeof(fillWidths) / sizeof(fillWidths[0]); fi++) {
        const size_t rw = fillWidths[fi];
        for (size_t off = 0; off < 32; off++) {
            const size_t stride = rw + (off % 9);
            const size_t sz = guard + off + 5u * stride + guard;
            uint8_t *d = (uint8_t *)alloc_aligned64(sz);
            uint8_t *r = (uint8_t *)alloc_aligned64(sz);
            fill_canary(d, sz);
            memcpy(r, d, sz);
            ref_fill_rows(r + guard + off, stride, 0x80u, rw, 5);
            xevdec_fill_rows_nt(d + guard + off, stride, 0x80u, rw, 5);
            assert(memcmp(d, r, sz) == 0);
            free(d); free(r);
        }
    }

    printf("[PASS] AVX2 YUV422P/YUV444P/GRAY8 -> NV12 & fill_rows_nt suite (odd/even dims + tight ASan)\n");
}

static void test_degenerate_guards(void) {
    uint8_t dummy[64];
    memset(dummy, 0x5A, sizeof(dummy));
    xevdec_copy_rows_nt(NULL, 64, dummy, 64, 64, 1);
    xevdec_copy_rows_nt(dummy, 64, NULL, 64, 64, 1);
    xevdec_copy_rows_nt(dummy, 64, dummy, 64, 0, 1);
    xevdec_copy_rows_nt(dummy, 64, dummy, 64, 64, 0);
    xevdec_copy_rows_nt(dummy, 64, dummy, 64, 64, -5);
    xevdec_copy_nv12_planes(dummy, 64, dummy, 64, dummy, 64, dummy, 64, 0, 16);
    xevdec_copy_p010_planes(dummy, 64, dummy, 64, dummy, 64, dummy, 64, 16, 0);
    xevdec_interleave_uv8_nt(NULL, 64, dummy, 64, dummy, 64, 16, 4);
    xevdec_shift10_y_nt(NULL, 64, dummy, 64, 16, 4);
    xevdec_interleave_uv10_nt(NULL, 64, dummy, 64, dummy, 64, 16, 4);
    xevdec_fill_rows_nt(NULL, 64, 0x80u, 64, 4);
    xevdec_fill_rows_nt(dummy, 64, 0x80u, 0, 4);
    xevdec_fill_rows_nt(dummy, 64, 0x80u, 64, 0);
    xevdec_yuv422p_to_nv12_nt(NULL, 64, dummy, 64, dummy, 64, dummy, 64, dummy, 64, 16, 16);
    xevdec_yuv422p_to_nv12_nt(dummy, 64, dummy, 64, dummy, 64, dummy, 64, dummy, 64, 0, 16);
    xevdec_yuv444p_to_nv12_nt(NULL, 64, dummy, 64, dummy, 64, dummy, 64, dummy, 64, 16, 16);
    xevdec_yuv444p_to_nv12_nt(dummy, 64, dummy, 64, dummy, 64, dummy, 64, dummy, 64, 16, 0);
    xevdec_gray8_to_nv12_nt(NULL, 64, dummy, 64, dummy, 64, 16, 16);
    xevdec_gray8_to_nv12_nt(dummy, 64, dummy, 64, dummy, 64, -1, 16);
    printf("[PASS] Degenerate / NULL / zero-dimension guards\n");
}

int main(void) {
    assert(xevdec_format_size_fits_420_crop(854, 480, 853, 479));
    assert(xevdec_format_size_fits_420_crop(854, 480, 853, 480));
    assert(xevdec_format_size_fits_420_crop(854, 480, 854, 480));
    assert(!xevdec_format_size_fits_420_crop(854, 480, 855, 479));
    assert(!xevdec_format_size_fits_420_crop(854, 480, 853, 481));
    assert(!xevdec_format_size_fits_420_crop(854, 480, 852, 479));
    assert(!xevdec_format_size_fits_420_crop(854, 480, 853, 478));
    assert(!xevdec_format_size_fits_420_crop(854, 480, 0, 480));
    printf("Running xevdec_copy AVX2 ASan+UBSan suite...\n");
    test_degenerate_guards();
    test_all_32x32_alignments();
    test_nv12_and_p010_resolutions();
    test_planar_interleave_and_10bit_shift();
    test_subsampling_and_gray8_to_nv12();
    printf("ALL xevdec_copy TESTS PASSED!\n");
    return 0;
}

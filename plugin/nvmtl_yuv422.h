/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

/* nvmtl_yuv422.h - Metal's packed 4:2:2 pixel formats MTLPixelFormatGBGR422 (240) and MTLPixelFormatBGRG422 (241).
 *
 * Two pixels share one chroma pair and occupy four bytes:
 *   GBGR422: bytes G0 B G1 R      BGRG422: bytes B G0 R G1
 * Vulkan offers the same packings only behind a sampler Y'CbCr conversion, which cannot live in this driver's bindless
 * sampler array. The texture is instead kept as a plain RGBA8 image at full width, holding what Metal's sampler returns
 * (R, G, B = the packed red, green and blue values, alpha 1), and the exact packed bytes are kept beside it so
 * getBytes returns what the application wrote.
 *
 * The reconstruction below was measured on an Apple GPU (a compute kernel sampling and read()ing a 8x1 texture, nearest
 * and linear filtering: all three agree at texel centres). A pair's chroma sits halfway between its two pixels, so the
 * pixel x has chroma  3/4 of its own pair + 1/4 of the neighbouring pair on its side (the previous pair for an even x,
 * the next pair for an odd x), clamped at the row ends. Luma is the pixel's own byte. Values round half up.
 */
#ifndef NVMTL_YUV422_H
#define NVMTL_YUV422_H
#include <stddef.h>
#include <stdint.h>

#define NVMTL_PF_GBGR422 240
#define NVMTL_PF_BGRG422 241

static inline int nvmtl_y422_is_format(uint32_t mtl_format) { return mtl_format == NVMTL_PF_GBGR422 || mtl_format == NVMTL_PF_BGRG422; }

/* Decodes one row of `w` pixels (w even) from packed bytes into RGBA8, a whole pair at a time in 32-bit words so that the
   compiler can vectorize it: a 4K frame goes through here on the CPU. */
static inline uint32_t nvmtl_y422_word(const uint8_t *src, uint32_t pair) { uint32_t v; __builtin_memcpy(&v, src + 4u * (size_t)pair, 4); return v; }
/* c, n: blue in bits 0..7 and red in bits 16..23, of the pixel's own pair and of its neighbour */
static inline uint32_t nvmtl_y422_rgba(uint32_t c, uint32_t n, uint32_t green)
{
    const uint32_t m = ((3u * c + n + 0x00020002u) >> 2) & 0x00FF00FFu;
    return m >> 16 | m << 16 | green << 8 | 0xFF000000u;
}
static inline void nvmtl_y422_decode_pairs(const uint8_t *restrict src, uint32_t first, uint32_t end, uint32_t pairs,
                                           uint32_t chroma, uint32_t luma, uint8_t *restrict rgba)
{
    const uint32_t before = first ? 1u : 0u, after = end < pairs ? 1u : 0u;
    for (uint32_t k = first; k < end; k++) {
        const uint32_t w = nvmtl_y422_word(src, k), c = (w >> chroma) & 0x00FF00FFu, y = w >> luma;
        const uint32_t px[2] = {
            nvmtl_y422_rgba(c, (nvmtl_y422_word(src, k - before) >> chroma) & 0x00FF00FFu, y & 0xFFu),
            nvmtl_y422_rgba(c, (nvmtl_y422_word(src, k + after) >> chroma) & 0x00FF00FFu, (y >> 16) & 0xFFu) };
        __builtin_memcpy(rgba + 8u * (size_t)k, px, 8);
    }
}
static inline void nvmtl_y422_decode_row(uint32_t fmt, const uint8_t *src, uint32_t w, uint8_t *rgba)
{
    const uint32_t pairs = w / 2, chroma = fmt == NVMTL_PF_GBGR422 ? 8u : 0u, luma = 8u - chroma;
    if (!pairs) return;
    nvmtl_y422_decode_pairs(src, 0, 1, pairs, chroma, luma, rgba);
    if (pairs > 2) nvmtl_y422_decode_pairs(src, 1, pairs - 1, pairs, chroma, luma, rgba);
    if (pairs > 1) nvmtl_y422_decode_pairs(src, pairs - 1, pairs, pairs, chroma, luma, rgba);
}

/* the bytes of a packed row of w pixels */
static inline size_t nvmtl_y422_row_bytes(uint32_t w) { return (size_t)w * 2u; }

/* 1 when a region can be written in place: Metal's 4:2:2 regions are whole pairs */
static inline int nvmtl_y422_region_ok(uint32_t x, uint32_t w) { return (x & 1u) == 0 && (w & 1u) == 0; }
#endif

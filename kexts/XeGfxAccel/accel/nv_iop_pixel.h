/*
 * Pixel conversion for the display pipe's copy path. Plain C, no kernel headers,
 * so host unit tests run the exact same code.
 *
 * macOS 26 (Tahoe) can composite login/lock/wide-gamut frames into 'l10r':
 * ARGB2101010 in one little-endian 32-bit word (alpha 31-30, red 29-20,
 * green 19-10, blue 9-0). The scanout is X8R8G8B8, so each channel keeps its
 * top eight bits and the unused alpha byte is set to 0xff.
 */
#ifndef NV_IOP_PIXEL_H
#define NV_IOP_PIXEL_H

#define NV_IOP_FMT_BGRA 0x42475241u   /* 'BGRA' */
#define NV_IOP_FMT_L10R 0x6c313072u   /* 'l10r' */

// Finished BT.2020 PQ codes. Only change packing and precision.
static inline unsigned nv_iop_pq_expand(unsigned c)
{
    return (c * 1023u + 127u) / 255u;
}

static inline unsigned nv_iop_pq_bgra_to_l10r(unsigned v)
{
    return (nv_iop_pq_expand((v >> 16) & 255u) << 20) |
           (nv_iop_pq_expand((v >> 8) & 255u) << 10) |
            nv_iop_pq_expand(v & 255u);
}

static inline unsigned nv_iop_l10r_to_x8r8g8b8(unsigned v)
{
    return 0xff000000u | ((v >> 6) & 0x00ff0000u) | ((v >> 4) & 0x0000ff00u) | ((v >> 2) & 0x000000ffu);
}

/* Narrow w visible pixels per row across h rows without copying row padding. */
static inline void nv_iop_narrow_l10r_rect(volatile unsigned *dst, unsigned dpr,
    const volatile unsigned *src, unsigned spr, unsigned w, unsigned h)
{
    for (unsigned y = 0; y < h; y++) {
        const volatile unsigned *sp = src + (unsigned long)y * spr;
        volatile unsigned *dp = dst + (unsigned long)y * dpr;
        for (unsigned x = 0; x < w; x++) dp[x] = nv_iop_l10r_to_x8r8g8b8(sp[x]);
    }
}

#endif

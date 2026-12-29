/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#ifndef NVMTL_SAMPLER_DESC_H
#define NVMTL_SAMPLER_DESC_H
#include <math.h>
#include <stdint.h>
typedef struct {
    uint32_t min_filter, mag_filter, mip_filter;
    uint32_t address_s, address_t, address_r;
    uint32_t compare_function, max_anisotropy, border_color;
    float lod_min, lod_max, lod_bias;
    uint32_t reduction;   // MTLSamplerReductionMode
    uint32_t pixel;   // pixel coordinates, for samplers reached through argument buffers
} nvmtl_sampler_desc;

static inline int nvmtl_sampler_lod_clamps(float lo, float hi, float limit, float *min_lod, float *max_lod)
{
    if (!isfinite(lo) || !(hi >= lo)) return -1;
    /* Metal's finite negative minimum means no lower clamp. Vulkan floors at LOD 0. */
    *min_lod = fminf(fmaxf(lo, 0.0f), limit);
    *max_lod = fminf(fmaxf(hi, *min_lod), limit);
    return 0;
}

static inline int nvmtl_sampler_border(const nvmtl_sampler_desc *d)
{
    int zero = d->address_s == 4 || d->address_t == 4 || d->address_r == 4;
    int border = d->address_s == 5 || d->address_t == 5 || d->address_r == 5;
    if (d->border_color > 2 || (zero && border && d->border_color != 0)) return -1;
    return zero ? 0 : (int)d->border_color;
}
#endif

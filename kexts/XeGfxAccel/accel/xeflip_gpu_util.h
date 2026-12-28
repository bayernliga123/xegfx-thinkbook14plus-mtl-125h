/*
 * xeflip_gpu_util.h -- Pure integer GPU utilization estimator (0..100%) with EMA smoothing,
 * active-work floor, anti-double-count max(acc, xf), and 2-tick idle decay.
 * Pure integer C/C++ (zero float/SSE). Shared by nvrm-accel.cpp (XeGfxAccel.kext) and host unit tests.
 */
#ifndef XEFLIP_GPU_UTIL_H
#define XEFLIP_GPU_UTIL_H

#include <stdint.h>

struct xf_gpu_util_state {
    uint64_t last_acc_ns;
    uint64_t last_xf_ns;
    uint64_t last_wall_ns;
    uint32_t ema_pm;
    uint32_t zero_ticks;
    uint32_t util_pct;
    uint8_t  initialized;
};

static inline void xf_gpu_util_init(struct xf_gpu_util_state *st)
{
    if (!st) return;
    st->last_acc_ns = 0ULL;
    st->last_xf_ns = 0ULL;
    st->last_wall_ns = 0ULL;
    st->ema_pm = 0u;
    st->zero_ticks = 0u;
    st->util_pct = 0u;
    st->initialized = 0u;
}

static inline uint32_t xf_gpu_util_step(struct xf_gpu_util_state *st,
                                        uint64_t delta_acc_ns,
                                        uint64_t delta_xf_ns,
                                        uint64_t delta_wall_ns)
{
    if (!st) return 0u;
    if (delta_wall_ns == 0ULL) return st->util_pct;

    const uint64_t effective_ns = (delta_acc_ns >= delta_xf_ns) ? delta_acc_ns : delta_xf_ns;

    uint32_t raw_pm;
    if (effective_ns >= delta_wall_ns) {
        raw_pm = 1000u;
    } else if (effective_ns > ((~0ULL) / 1000ULL)) {
        const uint64_t scaled_eff = effective_ns >> 10;
        const uint64_t scaled_wall = delta_wall_ns >> 10;
        raw_pm = (scaled_wall > 0ULL) ? (uint32_t)((scaled_eff * 1000ULL) / scaled_wall) : 1000u;
        if (raw_pm > 1000u) raw_pm = 1000u;
    } else {
        raw_pm = (uint32_t)((effective_ns * 1000ULL) / delta_wall_ns);
    }

    const int active_floor = (effective_ns > 0ULL) && (effective_ns >= (delta_wall_ns / 500ULL));

    if (raw_pm == 0u && !active_floor) {
        if (st->zero_ticks < 0xffffffffu) st->zero_ticks++;
        if (st->zero_ticks >= 2u) {
            st->ema_pm = 0u;
        } else {
            st->ema_pm >>= 1;
        }
    } else {
        st->zero_ticks = 0u;
        const uint32_t target_pm = (raw_pm == 0u && active_floor) ? 10u : raw_pm;
        st->ema_pm = (st->ema_pm == 0u) ? target_pm : ((st->ema_pm + target_pm + 1u) >> 1);
        if (st->ema_pm > 1000u) st->ema_pm = 1000u;
    }

    uint32_t pct;
    if (st->ema_pm == 0u) {
        pct = 0u;
    } else if (st->ema_pm < 10u) {
        pct = active_floor ? 1u : 0u;
    } else {
        pct = (st->ema_pm + 5u) / 10u;
        if (pct > 100u) pct = 100u;
    }

    st->util_pct = pct;
    return pct;
}

static inline uint32_t xf_gpu_util_sample(struct xf_gpu_util_state *st,
                                          uint64_t total_acc_ns,
                                          uint64_t total_xf_ns,
                                          uint64_t now_wall_ns)
{
    if (!st) return 0u;
    if (!st->initialized) {
        st->last_acc_ns = total_acc_ns;
        st->last_xf_ns = total_xf_ns;
        st->last_wall_ns = now_wall_ns;
        st->ema_pm = 0u;
        st->zero_ticks = 0u;
        st->util_pct = 0u;
        st->initialized = 1u;
        return 0u;
    }

    const uint64_t delta_acc_ns = (total_acc_ns >= st->last_acc_ns) ? (total_acc_ns - st->last_acc_ns) : 0ULL;
    const uint64_t delta_xf_ns = (total_xf_ns >= st->last_xf_ns) ? (total_xf_ns - st->last_xf_ns) : 0ULL;
    const uint64_t delta_wall_ns = (now_wall_ns >= st->last_wall_ns) ? (now_wall_ns - st->last_wall_ns) : 0ULL;

    st->last_acc_ns = total_acc_ns;
    st->last_xf_ns = total_xf_ns;
    st->last_wall_ns = now_wall_ns;

    return xf_gpu_util_step(st, delta_acc_ns, delta_xf_ns, delta_wall_ns);
}

/* Time to the next utilization sample. The sample also ends the GT floor after a burst, so it slows down only after
 * 5 s without GPU work: work that comes back every second or two still finds the 250 ms rate. */
static inline uint32_t xf_gpu_util_next_ms(uint32_t *idleSamples, int pct)
{
    if (pct > 0)
        *idleSamples = 0u;
    else if (*idleSamples < 20u)
        ++*idleSamples;
    return (*idleSamples >= 20u) ? 1000u : 250u;
}

struct XfUmaVramStats {
    uint64_t in_use_bytes;
    uint64_t alloc_bytes;
    uint64_t free_bytes;
    uint64_t gart_size_bytes;
    uint64_t gart_used_bytes;
    uint64_t gart_free_bytes;
    uint32_t total_mb;
};

static inline int xf_uma_vram_stats_compute(uint64_t used_bytes,
                                            uint64_t cap_bytes,
                                            uint64_t mag_bytes,
                                            struct XfUmaVramStats *out)
{
    if (!out || cap_bytes == 0ULL) return 0;
    const uint64_t clamped_used = (used_bytes > cap_bytes) ? cap_bytes : used_bytes;
    const uint64_t free_b = cap_bytes - clamped_used;
    const uint64_t alloc_b = (mag_bytes > free_b) ? cap_bytes : (clamped_used + mag_bytes);
    uint64_t mb64 = cap_bytes >> 20;
    if (mb64 == 0ULL) mb64 = 1ULL;
    if (mb64 > 0xffffffffULL) mb64 = 0xffffffffULL;

    out->in_use_bytes    = clamped_used;
    out->alloc_bytes     = alloc_b;
    out->free_bytes      = free_b;
    out->gart_size_bytes = cap_bytes;
    out->gart_used_bytes = clamped_used;
    out->gart_free_bytes = free_b;
    out->total_mb        = (uint32_t)mb64;
    return 1;
}

#endif /* XEFLIP_GPU_UTIL_H */

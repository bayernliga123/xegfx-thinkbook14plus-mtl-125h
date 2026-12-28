/*
 * xeflip_autogt.h -- Demand-driven 4-tier GT clock floor policy with consecutive-frame hysteresis,
 * Arc 125H RP0 burst scaling on AC, battery power efficiency, and clean idle drop.
 * Pure integer C/C++ (zero float/SSE). Shared by xeflip_glue.inc (XeGfxAccel.kext) and host unit tests.
 */
#ifndef XEFLIP_AUTOGT_H
#define XEFLIP_AUTOGT_H

#define XF_AUTOGT_DIRTY_T1_PX          1638400ull   /* 40% of 2560x1600 */
#define XF_AUTOGT_READY_CLAMP_US       12000        /* ~1.08x 90 Hz frame: prevent stall/wake spikes from poisoning EWMA */

#define XF_AUTOGT_T1_READY_US          1800
#define XF_AUTOGT_T1_EMA_US            1600
#define XF_AUTOGT_T2_READY_US          3200         /* 2 consecutive frames -> Tier 2 */
#define XF_AUTOGT_T2_BURST_US          4800         /* single heavy burst (>43% of 90 Hz frame) -> immediate Tier 2 */
#define XF_AUTOGT_T2_EMA_US            2800
#define XF_AUTOGT_T3_READY_US          5500         /* 2 consecutive near-budget frames -> Tier 3 (RP0 burst) */
#define XF_AUTOGT_T3_BURST_US          6800         /* single >60% of 90 Hz frame -> immediate Tier 3 */
#define XF_AUTOGT_T3_EMA_US            4500

#define XF_AUTOGT_STEPDOWN_T3_EMA_US   3200
#define XF_AUTOGT_STEPDOWN_T3_NS       200000000ull /* 200 ms */
#define XF_AUTOGT_STEPDOWN_T2_EMA_US   2000
#define XF_AUTOGT_STEPDOWN_T2_NS       250000000ull /* 250 ms */
#define XF_AUTOGT_STEPDOWN_T1_EMA_US   1100
#define XF_AUTOGT_STEPDOWN_T1_NS       350000000ull /* 350 ms */

/* Battery-specific thresholds tuned for 90 Hz (11.1 ms frame budget); AC thresholds above stay 100% identical to R9.
 * r55: lower Battery T2 entry (3000/2200/4600 us) & stepdown (1750 us) so 90 Hz video+scroll on battery ramps cleanly
 * to 1350 MHz instead of oscillating 350<->1050 MHz at T1, while keeping Gate #118 idle_mhz=0 (RC6) intact. */
#define XF_AUTOGT_BATT_T1_READY_US          2200
#define XF_AUTOGT_BATT_T1_EMA_US            1800
#define XF_AUTOGT_BATT_T2_READY_US          3000         /* 2 consecutive heavy frames -> Battery Tier 2 */
#define XF_AUTOGT_BATT_T2_BURST_US          4600         /* single heavy burst -> immediate Battery Tier 2 */
#define XF_AUTOGT_BATT_T2_EMA_US            2200
#define XF_AUTOGT_BATT_T3_READY_US          6000         /* 2 consecutive near-budget frames -> Battery Tier 3 */
#define XF_AUTOGT_BATT_T3_BURST_US          7600         /* single extreme burst -> immediate Battery Tier 3 */
#define XF_AUTOGT_BATT_T3_EMA_US            5000

#define XF_AUTOGT_BATT_STEPDOWN_T3_EMA_US   3800
#define XF_AUTOGT_BATT_STEPDOWN_T3_NS       180000000ull /* 180 ms */
#define XF_AUTOGT_BATT_STEPDOWN_T2_EMA_US   1750
#define XF_AUTOGT_BATT_STEPDOWN_T2_NS       180000000ull /* 180 ms */
#define XF_AUTOGT_BATT_STEPDOWN_T1_EMA_US   1300
#define XF_AUTOGT_BATT_STEPDOWN_T1_NS       320000000ull /* 320 ms: bridge trackpad scroll flick cadence without RPn ping-pong */

#define XF_AUTOGT_T1_AC_MHZ            1350
#define XF_AUTOGT_T1_BATT_MHZ          1050
#define XF_AUTOGT_T2_BATT_MHZ          1350
#define XF_AUTOGT_T3_BATT_MHZ          1500
#define XF_AUTOGT_T3_AC_RP0_MHZ        2200         /* Arc 125H RP0 (clamped by XeGfx to hardware max) */
#define XF_AUTOGT_AC_RP0_GATE_MHZ      1950         /* unlock RP0 burst on AC unless user capped highMhz below default */
#define XF_AUTOGT_BOOST_AC_MHZ         2200         /* SLPC waitboost cap on AC (Arc 125H RP0) */
#define XF_AUTOGT_BOOST_BATT_MHZ       1500         /* SLPC waitboost cap on Battery (thermal/power balance; 0 idle power) */
#define XF_AUTOGT_EXECBUF_WAKE_NS      100000000ull /* 100 ms gap while at Tier 0 counts as waking from idle */

#define XF_AUTOGT_REF_FRAME_US         11111u       /* 90 Hz reference period for Q8 threshold scaling */
#define XF_AUTOGT_FRAME_US_MIN         4000u
#define XF_AUTOGT_FRAME_US_MAX         41667u
#define XF_AUTOGT_SCALE_Q8_MIN         128u         /* 0.50x floor */
#define XF_AUTOGT_SCALE_Q8_MAX         384u         /* 1.50x ceiling */

/* Battery: one lone frame or execbuf (caret, clock) is not load. The floor rises from the second one inside 100 ms.
 * A time before the previous one means two CPUs submitted at once: a burst, not a lone one. */
#define XF_AUTOGT_BATT_LONE_NS         100000000ull
static inline int xf_autogt_lone(unsigned long long prevNs, unsigned long long nowNs, int onAC)
{
    return !onAC && (prevNs == 0ull || (nowNs > prevNs && nowNs - prevNs > XF_AUTOGT_BATT_LONE_NS));
}

struct xf_autogt {
    int tier;
    int lastReadyUs;
    int readyFresh;
    int emaUs;
    int emaInit;
    int hasPrevFlip;
    int consecT2;
    int consecT3;
    int consecBattT2;
    int consecBattT3;
    int belowT3Active;
    int belowT2Active;
    int belowT1Active;
    int dirtySteppedDown;
    int utilTier;
    unsigned int utilEmaPm;
    unsigned int utilZeroTicks;
    int wsEmaUs;
    int wsEmaInit;
    unsigned int frameUs;
    unsigned long long lastReadyNs;
    unsigned long long wsLastReadyNs;
    unsigned long long prevFlipNs;
    unsigned long long belowT3SinceNs;
    unsigned long long belowT2SinceNs;
    unsigned long long belowT1SinceNs;
};

static inline int xf_autogt_effective_tier(const struct xf_autogt *st)
{
    if (!st) return 0;
    return (st->utilTier > st->tier) ? st->utilTier : st->tier;
}

static inline unsigned int xf_autogt_scale_q8(unsigned int frameUs)
{
    unsigned int q8;
    if (frameUs == 0u) frameUs = XF_AUTOGT_REF_FRAME_US;
    if (frameUs < XF_AUTOGT_FRAME_US_MIN) frameUs = XF_AUTOGT_FRAME_US_MIN;
    if (frameUs > XF_AUTOGT_FRAME_US_MAX) frameUs = XF_AUTOGT_FRAME_US_MAX;
    q8 = (unsigned int)(((unsigned long long)frameUs * 256ull) / (unsigned long long)XF_AUTOGT_REF_FRAME_US);
    if (q8 < XF_AUTOGT_SCALE_Q8_MIN) q8 = XF_AUTOGT_SCALE_Q8_MIN;
    if (q8 > XF_AUTOGT_SCALE_Q8_MAX) q8 = XF_AUTOGT_SCALE_Q8_MAX;
    return q8;
}

static inline int xf_autogt_scale_us(int baseUs, unsigned int q8)
{
    if (baseUs <= 0) return 0;
    return (int)(((unsigned long long)baseUs * (unsigned long long)q8 + 128ull) >> 8);
}

static inline void xf_autogt_set_frame_us(struct xf_autogt *st, unsigned int frameUs)
{
    if (!st) return;
    if (frameUs == 0u) frameUs = XF_AUTOGT_REF_FRAME_US;
    if (frameUs < XF_AUTOGT_FRAME_US_MIN) frameUs = XF_AUTOGT_FRAME_US_MIN;
    if (frameUs > XF_AUTOGT_FRAME_US_MAX) frameUs = XF_AUTOGT_FRAME_US_MAX;
    st->frameUs = frameUs;
}

static inline void xf_autogt_reset_flip_state(struct xf_autogt *st)
{
    st->tier = 0;
    st->lastReadyUs = 0;
    st->readyFresh = 0;
    st->emaUs = 0;
    st->emaInit = 0;
    st->consecT2 = 0;
    st->consecT3 = 0;
    st->consecBattT2 = 0;
    st->consecBattT3 = 0;
    st->belowT3Active = 0;
    st->belowT2Active = 0;
    st->belowT1Active = 0;
    st->dirtySteppedDown = 0;
    st->wsEmaUs = 0;
    st->wsEmaInit = 0;
    st->lastReadyNs = 0;
    st->wsLastReadyNs = 0;
    st->belowT3SinceNs = 0;
    st->belowT2SinceNs = 0;
    st->belowT1SinceNs = 0;
}

static inline void xf_autogt_init(struct xf_autogt *st)
{
    xf_autogt_reset_flip_state(st);
    st->hasPrevFlip = 0;
    st->utilTier = 0;
    st->utilEmaPm = 0u;
    st->utilZeroTicks = 0u;
    st->frameUs = XF_AUTOGT_REF_FRAME_US;
    st->prevFlipNs = 0;
}

static inline void xf_autogt_on_idle(struct xf_autogt *st)
{
    xf_autogt_reset_flip_state(st);
    st->utilTier = 0;
    st->utilEmaPm = 0u;
    st->utilZeroTicks = 0u;
}

/* Time-normalized EMA decay + Q8-scaled consecutive burst tracking.
 * At 90 Hz (dt = 11111 us), alpha_q8 == 64 (1/4), matching legacy 90 Hz behavior bit-for-bit. */
static inline int xf_autogt_record_ready_at(struct xf_autogt *st, int readyUs,
                                            unsigned long long nowNs, unsigned int frameUs)
{
    unsigned int q8;
    int readyClampUs, t2ReadyUs, t3ReadyUs, battT2ReadyUs, battT3ReadyUs;
    if (frameUs != 0u)
        xf_autogt_set_frame_us(st, frameUs);
    q8 = xf_autogt_scale_q8(st->frameUs);
    readyClampUs  = xf_autogt_scale_us(XF_AUTOGT_READY_CLAMP_US, q8);
    t2ReadyUs     = xf_autogt_scale_us(XF_AUTOGT_T2_READY_US, q8);
    t3ReadyUs     = xf_autogt_scale_us(XF_AUTOGT_T3_READY_US, q8);
    battT2ReadyUs = xf_autogt_scale_us(XF_AUTOGT_BATT_T2_READY_US, q8);
    battT3ReadyUs = xf_autogt_scale_us(XF_AUTOGT_BATT_T3_READY_US, q8);

    if (readyUs < 0) readyUs = 0;
    if (readyUs > readyClampUs) readyUs = readyClampUs;
    st->lastReadyUs = readyUs;
    st->readyFresh = 1;
    if (readyUs >= t2ReadyUs) {
        if (st->consecT2 < 255) st->consecT2++;
    } else {
        st->consecT2 = 0;
    }
    if (readyUs >= t3ReadyUs) {
        if (st->consecT3 < 255) st->consecT3++;
    } else {
        st->consecT3 = 0;
    }
    if (readyUs >= battT2ReadyUs) {
        if (st->consecBattT2 < 255) st->consecBattT2++;
    } else {
        st->consecBattT2 = 0;
    }
    if (readyUs >= battT3ReadyUs) {
        if (st->consecBattT3 < 255) st->consecBattT3++;
    } else {
        st->consecBattT3 = 0;
    }
    if (!st->emaInit) {
        st->emaUs = readyUs;
        st->emaInit = 1;
    } else {
        unsigned long long dtUs;
        unsigned long long alphaQ8;
        if (nowNs > 0ull && st->lastReadyNs > 0ull && nowNs > st->lastReadyNs) {
            dtUs = (nowNs - st->lastReadyNs) / 1000ull;
            if (dtUs < 1000ull) dtUs = 1000ull;
            if (dtUs > 100000ull) dtUs = 100000ull;
        } else {
            dtUs = (st->frameUs != 0u) ? (unsigned long long)st->frameUs : (unsigned long long)XF_AUTOGT_REF_FRAME_US;
        }
        alphaQ8 = (dtUs * 64ull) / (unsigned long long)XF_AUTOGT_REF_FRAME_US;
        if (alphaQ8 < 16ull) alphaQ8 = 16ull;
        if (alphaQ8 > 192ull) alphaQ8 = 192ull;
        st->emaUs = (int)(((unsigned long long)st->emaUs * (256ull - alphaQ8) +
                           (unsigned long long)readyUs * alphaQ8) >> 8);
    }
    if (nowNs > 0ull)
        st->lastReadyNs = nowNs;
    return st->emaUs;
}

static inline int xf_autogt_record_ready(struct xf_autogt *st, int readyUs)
{
    return xf_autogt_record_ready_at(st, readyUs, 0ull, 0u);
}

/* Record WindowServer-only readyUs into both AutoGT EWMA and dedicated WS-only wsEmaUs
 * (isolated from client foreign_surf waits so uncapped clients never disable 90 Hz pipelining). */
static inline int xf_autogt_record_ws_ready_at(struct xf_autogt *st, int readyUs,
                                               unsigned long long nowNs, unsigned int frameUs)
{
    unsigned int q8;
    int readyClampUs, clamped;
    (void)xf_autogt_record_ready_at(st, readyUs, nowNs, frameUs);
    q8 = xf_autogt_scale_q8(st->frameUs);
    readyClampUs = xf_autogt_scale_us(XF_AUTOGT_READY_CLAMP_US, q8);
    clamped = readyUs;
    if (clamped < 0) clamped = 0;
    if (clamped > readyClampUs) clamped = readyClampUs;
    if (!st->wsEmaInit) {
        st->wsEmaUs = clamped;
        st->wsEmaInit = 1;
    } else {
        unsigned long long dtUs;
        unsigned long long alphaQ8;
        if (nowNs > 0ull && st->wsLastReadyNs > 0ull && nowNs > st->wsLastReadyNs) {
            dtUs = (nowNs - st->wsLastReadyNs) / 1000ull;
            if (dtUs < 1000ull) dtUs = 1000ull;
            if (dtUs > 100000ull) dtUs = 100000ull;
        } else {
            dtUs = (st->frameUs != 0u) ? (unsigned long long)st->frameUs : (unsigned long long)XF_AUTOGT_REF_FRAME_US;
        }
        alphaQ8 = (dtUs * 64ull) / (unsigned long long)XF_AUTOGT_REF_FRAME_US;
        if (alphaQ8 < 16ull) alphaQ8 = 16ull;
        if (alphaQ8 > 192ull) alphaQ8 = 192ull;
        st->wsEmaUs = (int)(((unsigned long long)st->wsEmaUs * (256ull - alphaQ8) +
                             (unsigned long long)clamped * alphaQ8) >> 8);
    }
    if (nowNs > 0ull)
        st->wsLastReadyNs = nowNs;
    return st->wsEmaUs;
}

static inline int xf_autogt_boost_mhz(int onAC)
{
    return onAC ? XF_AUTOGT_BOOST_AC_MHZ : XF_AUTOGT_BOOST_BATT_MHZ;
}

/* Hard invariant: SLPC waitboost ceiling must NEVER be below the active GT min floor. */
static inline int xf_autogt_boost_for_target_ex(int onAC, int targetMinMhz, int battMaxMhz)
{
    int boost = xf_autogt_boost_mhz(onAC);
    if (!onAC && battMaxMhz > 0 && battMaxMhz < boost)
        boost = battMaxMhz;
    if (targetMinMhz > boost) boost = targetMinMhz;
    return boost;
}

static inline int xf_autogt_boost_for_target(int onAC, int targetMinMhz)
{
    return xf_autogt_boost_for_target_ex(onAC, targetMinMhz, XF_AUTOGT_T3_BATT_MHZ);
}

static inline int xf_autogt_tier_mhz(int tier, int onAC, int scaleActive,
                                     int highMhz, int scaledMhz, int idleMhz)
{
    if (tier <= 0) return idleMhz;
    if (onAC) {
        if (highMhz <= 0) return idleMhz;
        if (tier == 1) return (XF_AUTOGT_T1_AC_MHZ < highMhz) ? XF_AUTOGT_T1_AC_MHZ : highMhz;
        if (tier == 2) {
            if (scaleActive && highMhz >= XF_AUTOGT_AC_RP0_GATE_MHZ && scaledMhz > highMhz)
                return scaledMhz;
            return highMhz;
        }
        /* Tier 3: heavy AC GPU burst -> Arc 125H RP0 unless user explicitly capped highMhz lower. */
        if (highMhz >= XF_AUTOGT_AC_RP0_GATE_MHZ) {
            int rp0 = XF_AUTOGT_T3_AC_RP0_MHZ;
            if (highMhz > rp0) rp0 = highMhz;
            if (scaleActive && scaledMhz > rp0) rp0 = scaledMhz;
            return rp0;
        }
        return highMhz;
    }
    if (tier == 1) return XF_AUTOGT_T1_BATT_MHZ;
    if (tier == 2) return XF_AUTOGT_T2_BATT_MHZ;
    return XF_AUTOGT_T3_BATT_MHZ;
}

static inline int xf_autogt_tier_mhz_ex(int tier, int onAC, int scaleActive,
                                        int highMhz, int scaledMhz, int idleMhz,
                                        int battMaxMhz)
{
    int mhz = xf_autogt_tier_mhz(tier, onAC, scaleActive, highMhz, scaledMhz, idleMhz);
    if (!onAC && tier > 0) {
        if (battMaxMhz <= 0) return idleMhz;
        if (mhz > battMaxMhz) mhz = battMaxMhz;
    }
    return mhz;
}

static inline void xf_autogt_update_tier(struct xf_autogt *st,
                                         unsigned long long nowNs,
                                         unsigned long long dirtyArea,
                                         int allowDirtyT1,
                                         int onAC)
{
    const int fresh = st->readyFresh;
    const int readyUs = fresh ? st->lastReadyUs : 0;
    const int emaUs = st->emaUs;
    st->readyFresh = 0;

    const unsigned int q8 = xf_autogt_scale_q8(st->frameUs);
    const int t1ReadyUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_T1_READY_US : XF_AUTOGT_BATT_T1_READY_US, q8);
    const int t1EmaUs   = xf_autogt_scale_us(onAC ? XF_AUTOGT_T1_EMA_US   : XF_AUTOGT_BATT_T1_EMA_US, q8);
    const int t2BurstUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_T2_BURST_US : XF_AUTOGT_BATT_T2_BURST_US, q8);
    const int t2EmaUs   = xf_autogt_scale_us(onAC ? XF_AUTOGT_T2_EMA_US   : XF_AUTOGT_BATT_T2_EMA_US, q8);
    const int t3BurstUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_T3_BURST_US : XF_AUTOGT_BATT_T3_BURST_US, q8);
    const int t3EmaUs   = xf_autogt_scale_us(onAC ? XF_AUTOGT_T3_EMA_US   : XF_AUTOGT_BATT_T3_EMA_US, q8);

    const int stepT3EmaUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_STEPDOWN_T3_EMA_US : XF_AUTOGT_BATT_STEPDOWN_T3_EMA_US, q8);
    const int stepT2EmaUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_STEPDOWN_T2_EMA_US : XF_AUTOGT_BATT_STEPDOWN_T2_EMA_US, q8);
    const int stepT1EmaUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_STEPDOWN_T1_EMA_US : XF_AUTOGT_BATT_STEPDOWN_T1_EMA_US, q8);
    const unsigned long long stepT3Ns = onAC ? XF_AUTOGT_STEPDOWN_T3_NS : XF_AUTOGT_BATT_STEPDOWN_T3_NS;
    const unsigned long long stepT2Ns = onAC ? XF_AUTOGT_STEPDOWN_T2_NS : XF_AUTOGT_BATT_STEPDOWN_T2_NS;
    const unsigned long long stepT1Ns = onAC ? XF_AUTOGT_STEPDOWN_T1_NS : XF_AUTOGT_BATT_STEPDOWN_T1_NS;

    const int consecT2 = fresh ? (onAC ? st->consecT2 : st->consecBattT2) : 0;
    const int consecT3 = fresh ? (onAC ? st->consecT3 : st->consecBattT3) : 0;

    const int wantT3 = (readyUs >= t3BurstUs ||
                        consecT3 >= 2 ||
                        emaUs >= t3EmaUs);
    const int wantT2 = (readyUs >= t2BurstUs ||
                        consecT2 >= 2 ||
                        emaUs >= t2EmaUs);

    if (wantT3) {
        st->tier = 3;
        st->belowT3Active = 0;
        st->belowT3SinceNs = 0;
        st->belowT2Active = 0;
        st->belowT2SinceNs = 0;
        st->belowT1Active = 0;
        st->belowT1SinceNs = 0;
        st->dirtySteppedDown = 0;
    } else if (st->tier >= 3) {
        if (emaUs < stepT3EmaUs) {
            if (!st->belowT3Active) {
                st->belowT3Active = 1;
                st->belowT3SinceNs = nowNs;
            } else if (nowNs >= st->belowT3SinceNs &&
                       (nowNs - st->belowT3SinceNs) >= stepT3Ns) {
                st->tier = 2;
                st->belowT3Active = 0;
                st->belowT3SinceNs = 0;
                if (emaUs < stepT2EmaUs) {
                    st->belowT2Active = 1;
                    st->belowT2SinceNs = nowNs;
                } else {
                    st->belowT2Active = 0;
                    st->belowT2SinceNs = 0;
                }
            }
        } else {
            st->belowT3Active = 0;
            st->belowT3SinceNs = 0;
        }
    } else if (wantT2) {
        st->tier = 2;
        st->belowT3Active = 0;
        st->belowT3SinceNs = 0;
        st->belowT2Active = 0;
        st->belowT2SinceNs = 0;
        st->belowT1Active = 0;
        st->belowT1SinceNs = 0;
        st->dirtySteppedDown = 0;
    } else if (st->tier == 2) {
        if (emaUs < stepT2EmaUs) {
            if (!st->belowT2Active) {
                st->belowT2Active = 1;
                st->belowT2SinceNs = nowNs;
            } else if (nowNs >= st->belowT2SinceNs &&
                       (nowNs - st->belowT2SinceNs) >= stepT2Ns) {
                st->tier = 1;
                st->belowT2Active = 0;
                st->belowT2SinceNs = 0;
                if (readyUs < t1ReadyUs && emaUs < stepT1EmaUs) {
                    st->belowT1Active = 1;
                    st->belowT1SinceNs = nowNs;
                } else {
                    st->belowT1Active = 0;
                    st->belowT1SinceNs = 0;
                }
            }
        } else {
            st->belowT2Active = 0;
            st->belowT2SinceNs = 0;
        }
    } else if (st->tier == 1) {
        if (readyUs < t1ReadyUs && emaUs < stepT1EmaUs) {
            if (!st->belowT1Active) {
                st->belowT1Active = 1;
                st->belowT1SinceNs = nowNs;
            } else if (nowNs >= st->belowT1SinceNs &&
                       (nowNs - st->belowT1SinceNs) >= stepT1Ns) {
                st->tier = 0;
                st->belowT1Active = 0;
                st->belowT1SinceNs = 0;
                if (allowDirtyT1 && dirtyArea >= XF_AUTOGT_DIRTY_T1_PX)
                    st->dirtySteppedDown = 1;
            }
        } else {
            st->belowT1Active = 0;
            st->belowT1SinceNs = 0;
        }
    } else {
        /* Tier 0: promote immediately on moderate GPU load or Frame-1 large Liquid Glass update */
        if (readyUs >= t1ReadyUs || emaUs >= t1EmaUs ||
            (allowDirtyT1 && dirtyArea >= XF_AUTOGT_DIRTY_T1_PX && !st->dirtySteppedDown)) {
            st->tier = 1;
            st->belowT3Active = 0;
            st->belowT3SinceNs = 0;
            st->belowT2Active = 0;
            st->belowT2SinceNs = 0;
            st->belowT1Active = 0;
            st->belowT1SinceNs = 0;
        }
    }
}

static inline int xf_autogt_on_flip_ex(struct xf_autogt *st,
                                       unsigned long long nowNs,
                                       unsigned long long dirtyArea,
                                       int onAC, int scaleActive,
                                       int highMhz, int scaledMhz,
                                       int idleMhz, int idleMs,
                                       int battMaxMhz)
{
    const unsigned long long idleNs = (unsigned long long)(idleMs < 50 ? 50 : idleMs) * 1000000ull;
    const int lone = xf_autogt_lone(st->hasPrevFlip ? st->prevFlipNs : 0ull, nowNs, onAC);
    if (st->hasPrevFlip && nowNs > st->prevFlipNs && (nowNs - st->prevFlipNs) >= idleNs) {
        xf_autogt_reset_flip_state(st);
    }
    st->hasPrevFlip = 1;
    st->prevFlipNs = nowNs;

    if (dirtyArea < XF_AUTOGT_DIRTY_T1_PX)
        st->dirtySteppedDown = 0;

    xf_autogt_update_tier(st, nowNs, dirtyArea, !lone, onAC);

    return xf_autogt_tier_mhz_ex(xf_autogt_effective_tier(st), onAC, scaleActive,
                                 highMhz, scaledMhz, idleMhz, battMaxMhz);
}

static inline int xf_autogt_on_flip(struct xf_autogt *st,
                                    unsigned long long nowNs,
                                    unsigned long long dirtyArea,
                                    int onAC, int scaleActive,
                                    int highMhz, int scaledMhz,
                                    int idleMhz, int idleMs)
{
    return xf_autogt_on_flip_ex(st, nowNs, dirtyArea, onAC, scaleActive,
                                highMhz, scaledMhz, idleMhz, idleMs,
                                XF_AUTOGT_T3_BATT_MHZ);
}

static inline int xf_autogt_on_execbuf_ex(struct xf_autogt *st,
                                          unsigned long long nowNs,
                                          int onAC, int scaleActive,
                                          int highMhz, int scaledMhz,
                                          int idleMhz, int idleMs,
                                          int battMaxMhz)
{
    const unsigned long long idleNs = (unsigned long long)(idleMs < 50 ? 50 : idleMs) * 1000000ull;
    if (st->hasPrevFlip && nowNs > st->prevFlipNs && (nowNs - st->prevFlipNs) >= idleNs) {
        xf_autogt_reset_flip_state(st);
    }
    if (st->tier <= 0) {
        /* r73: remove 100 ms prevFlipNs gate so active sandboxed 'XGDR' execbufs promote
         * immediately without sawtoothing to RPn after calm flips. */
        st->tier = 1;
        st->belowT3Active = 0;
        st->belowT3SinceNs = 0;
        st->belowT2Active = 0;
        st->belowT2SinceNs = 0;
        st->belowT1Active = 0;
        st->belowT1SinceNs = 0;
        st->dirtySteppedDown = 0;
    }
    st->hasPrevFlip = 1;
    st->prevFlipNs = nowNs;
    return xf_autogt_tier_mhz_ex(xf_autogt_effective_tier(st), onAC, scaleActive,
                                 highMhz, scaledMhz, idleMhz, battMaxMhz);
}

static inline int xf_autogt_on_execbuf(struct xf_autogt *st,
                                       unsigned long long nowNs,
                                       int onAC, int scaleActive,
                                       int highMhz, int scaledMhz,
                                       int idleMhz, int idleMs)
{
    return xf_autogt_on_execbuf_ex(st, nowNs, onAC, scaleActive,
                                   highMhz, scaledMhz, idleMhz, idleMs,
                                   XF_AUTOGT_T3_BATT_MHZ);
}

/* Upward-only promotion right after a completed frame's readyUs is recorded,
 * eliminating the 1-frame promotion lag so the next frame already runs at the
 * elevated GT floor. Never steps down and never promotes on idle.
 * Returns 1 iff effective tier increased (writing the new target MHz to *targetMhzOut). */
static inline int xf_autogt_on_ready_promote_ex(struct xf_autogt *st,
                                                int onAC, int scaleActive,
                                                int highMhz, int scaledMhz,
                                                int idleMhz, int battMaxMhz,
                                                int *targetMhzOut)
{
    if (!st || !st->emaInit) return 0;

    const int prevEff = xf_autogt_effective_tier(st);
    const int readyUs = st->lastReadyUs;
    const int emaUs = st->emaUs;
    const unsigned int q8 = xf_autogt_scale_q8(st->frameUs);
    const int t1ReadyUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_T1_READY_US : XF_AUTOGT_BATT_T1_READY_US, q8);
    const int t1EmaUs   = xf_autogt_scale_us(onAC ? XF_AUTOGT_T1_EMA_US   : XF_AUTOGT_BATT_T1_EMA_US, q8);
    const int t2BurstUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_T2_BURST_US : XF_AUTOGT_BATT_T2_BURST_US, q8);
    const int t2EmaUs   = xf_autogt_scale_us(onAC ? XF_AUTOGT_T2_EMA_US   : XF_AUTOGT_BATT_T2_EMA_US, q8);
    const int t3BurstUs = xf_autogt_scale_us(onAC ? XF_AUTOGT_T3_BURST_US : XF_AUTOGT_BATT_T3_BURST_US, q8);
    const int t3EmaUs   = xf_autogt_scale_us(onAC ? XF_AUTOGT_T3_EMA_US   : XF_AUTOGT_BATT_T3_EMA_US, q8);
    const int consecT2  = onAC ? st->consecT2 : st->consecBattT2;
    const int consecT3  = onAC ? st->consecT3 : st->consecBattT3;

    int wantTier = st->tier;
    if (readyUs >= t3BurstUs || consecT3 >= 2 || emaUs >= t3EmaUs) {
        if (wantTier < 3) wantTier = 3;
    } else if (readyUs >= t2BurstUs || consecT2 >= 2 || emaUs >= t2EmaUs) {
        if (wantTier < 2) wantTier = 2;
    } else if (readyUs >= t1ReadyUs || emaUs >= t1EmaUs) {
        if (wantTier < 1) wantTier = 1;
    }

    if (wantTier <= st->tier)
        return 0;

    st->tier = wantTier;
    st->belowT3Active = 0;
    st->belowT3SinceNs = 0;
    st->belowT2Active = 0;
    st->belowT2SinceNs = 0;
    st->belowT1Active = 0;
    st->belowT1SinceNs = 0;
    st->dirtySteppedDown = 0;
    {
        const int newEff = xf_autogt_effective_tier(st);
        if (targetMhzOut)
            *targetMhzOut = xf_autogt_tier_mhz_ex(newEff, onAC, scaleActive,
                                                  highMhz, scaledMhz, idleMhz, battMaxMhz);
        return (newEff > prevEff) ? 1 : 0;
    }
}

static inline int xf_autogt_on_ready_promote(struct xf_autogt *st,
                                             int onAC, int scaleActive,
                                             int highMhz, int scaledMhz,
                                             int idleMhz, int *targetMhzOut)
{
    return xf_autogt_on_ready_promote_ex(st, onAC, scaleActive,
                                         highMhz, scaledMhz, idleMhz,
                                         XF_AUTOGT_T3_BATT_MHZ, targetMhzOut);
}

/* Completion-time tier update: promotes immediately (0-frame lag), arms/advances step-down
 * timers right when fast frames finish, and consumes readyFresh so the next flip submission
 * never re-triggers a burst from the same frame's stale lastReadyUs.
 * Uses xf_autogt_effective_tier so light WS flips never step down an active /dev/dri utilTier.
 * Returns +1 if effective tier increased, -1 if effective tier decreased, 0 if unchanged. */
static inline int xf_autogt_on_ready_ex(struct xf_autogt *st,
                                        unsigned long long nowNs,
                                        int onAC, int scaleActive,
                                        int highMhz, int scaledMhz,
                                        int idleMhz, int battMaxMhz,
                                        int *targetMhzOut)
{
    if (!st || !st->emaInit) return 0;
    const int prevEff = xf_autogt_effective_tier(st);
    xf_autogt_update_tier(st, nowNs, 0ull, 0, onAC);
    const int newEff = xf_autogt_effective_tier(st);
    if (newEff == prevEff)
        return 0;
    if (targetMhzOut)
        *targetMhzOut = xf_autogt_tier_mhz_ex(newEff, onAC, scaleActive,
                                              highMhz, scaledMhz, idleMhz, battMaxMhz);
    return (newEff > prevEff) ? 1 : -1;
}

static inline int xf_autogt_on_ready(struct xf_autogt *st,
                                     unsigned long long nowNs,
                                     int onAC, int scaleActive,
                                     int highMhz, int scaledMhz,
                                     int idleMhz, int *targetMhzOut)
{
    return xf_autogt_on_ready_ex(st, nowNs, onAC, scaleActive,
                                 highMhz, scaledMhz, idleMhz,
                                 XF_AUTOGT_T3_BATT_MHZ, targetMhzOut);
}

/* Orthogonal 250 ms GPU-accounting utilization tier update (closes direct /dev/dri/card0 blind spot).
 * accPm = min(1000, delta_acc_ns * 1000 / delta_wall_ns) from pure gNvAccountingTotalBusyNs delta.
 * Drops cleanly to utilTier=0 / RPn after 2 consecutive idle ticks (500 ms).
 * Returns +1 if effective tier increased, -1 if decreased, 0 if unchanged. */
static inline int xf_autogt_on_util_ex(struct xf_autogt *st,
                                       unsigned int accPm,
                                       int onAC, int scaleActive,
                                       int highMhz, int scaledMhz,
                                       int idleMhz, int battMaxMhz,
                                       int *targetMhzOut)
{
    int prevEff, newEff;
    if (!st) return 0;
    if (accPm > 1000u) accPm = 1000u;
    prevEff = xf_autogt_effective_tier(st);

    if (accPm < 50u) {
        if (st->utilZeroTicks < 0xffffffffu) st->utilZeroTicks++;
        if (st->utilZeroTicks >= 2u) {
            st->utilEmaPm = 0u;
            st->utilTier = 0;
        } else {
            st->utilEmaPm >>= 1;
            if (st->utilTier >= 3 && st->utilEmaPm < 350u)
                st->utilTier = 2;
            else if (st->utilTier == 2 && st->utilEmaPm < 150u)
                st->utilTier = 1;
            else if (st->utilTier == 1 && st->utilEmaPm < 40u)
                st->utilTier = 0;
        }
    } else {
        st->utilZeroTicks = 0u;
        st->utilEmaPm = st->utilEmaPm ? ((st->utilEmaPm + accPm + 1u) >> 1) : accPm;
        if (st->utilEmaPm > 1000u) st->utilEmaPm = 1000u;

        if (accPm >= 600u || st->utilEmaPm >= 500u) {
            st->utilTier = 3;
        } else if (st->utilTier >= 3) {
            if (accPm < 400u && st->utilEmaPm < 350u)
                st->utilTier = 2;
        } else if (accPm >= 300u || st->utilEmaPm >= 250u) {
            st->utilTier = 2;
        } else if (st->utilTier == 2) {
            if (accPm < 180u && st->utilEmaPm < 150u)
                st->utilTier = 1;
        } else if (accPm >= 80u || st->utilEmaPm >= 60u) {
            if (st->utilTier < 1) st->utilTier = 1;
        } else if (st->utilTier == 1) {
            if (accPm < 50u && st->utilEmaPm < 40u)
                st->utilTier = 0;
        }
    }

    newEff = xf_autogt_effective_tier(st);
    if (targetMhzOut)
        *targetMhzOut = xf_autogt_tier_mhz_ex(newEff, onAC, scaleActive,
                                              highMhz, scaledMhz, idleMhz, battMaxMhz);
    if (newEff > prevEff) return 1;
    if (newEff < prevEff) return -1;
    return 0;
}

static inline int xf_autogt_on_util(struct xf_autogt *st,
                                    unsigned int accPm,
                                    int onAC, int scaleActive,
                                    int highMhz, int scaledMhz,
                                    int idleMhz, int *targetMhzOut)
{
    return xf_autogt_on_util_ex(st, accPm, onAC, scaleActive,
                                highMhz, scaledMhz, idleMhz,
                                XF_AUTOGT_T3_BATT_MHZ, targetMhzOut);
}

/* Sub-frame burst wakeup from NVGPUAccountingClient report (strictly outside fLock).
 * Ignores < 500 us background noise so idle RC6 is never disturbed. */
static inline int xf_autogt_on_accounting_burst_ex(struct xf_autogt *st,
                                                   unsigned long long deltaNs,
                                                   int onAC, int scaleActive,
                                                   int highMhz, int scaledMhz,
                                                   int idleMhz, int battMaxMhz,
                                                   int *targetMhzOut)
{
    int prevEff, want, newEff;
    if (!st || deltaNs < 500000ull)
        return 0;
    prevEff = xf_autogt_effective_tier(st);
    want = st->utilTier;
    if (deltaNs >= 10000000ull) {
        if (want < 3) want = 3;
    } else if (deltaNs >= 6000000ull) {
        if (want < 2) want = 2;
    } else if (deltaNs >= 1500000ull) {
        if (want < 1) want = 1;
    }
    if (want <= st->utilTier)
        return 0;
    st->utilTier = want;
    st->utilZeroTicks = 0u;
    newEff = xf_autogt_effective_tier(st);
    if (targetMhzOut)
        *targetMhzOut = xf_autogt_tier_mhz_ex(newEff, onAC, scaleActive,
                                              highMhz, scaledMhz, idleMhz, battMaxMhz);
    return (newEff > prevEff) ? 1 : 0;
}

static inline int xf_autogt_on_accounting_burst(struct xf_autogt *st,
                                                unsigned long long deltaNs,
                                                int onAC, int scaleActive,
                                                int highMhz, int scaledMhz,
                                                int idleMhz, int *targetMhzOut)
{
    return xf_autogt_on_accounting_burst_ex(st, deltaNs, onAC, scaleActive,
                                            highMhz, scaledMhz, idleMhz,
                                            XF_AUTOGT_T3_BATT_MHZ, targetMhzOut);
}

#endif /* XEFLIP_AUTOGT_H */

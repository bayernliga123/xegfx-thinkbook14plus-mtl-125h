/*
 * xeflip_lift.h -- on battery the GT floor of the tiers gives way while a display misses refreshes because of the GPU.
 * One state per display, each judged against its own refresh interval. Windows of 32 frames: two refreshes missed and
 * a wait for the GPU that a higher clock can shorten noticeably raise the floor one step (a quarter), up to the mains
 * value. Without misses it comes down again step by step; a step down that brings the misses back doubles the time
 * until the next try. Misses that a higher clock does not at least halve have another cause (CPU, copy, memory): the
 * floor returns to that of the tiers. Pure integer C/C++, used by XeGfxAccel.kext and by tests/lift_test.cpp.
 */
#ifndef XEFLIP_LIFT_H
#define XEFLIP_LIFT_H
#include "xeflip_pipe.h"

#define XF_LIFT_FRAMES    32u   /* frames per window */
#define XF_LIFT_MISSES    2u    /* one miss in a window is noise */
#define XF_LIFT_HOLD_MIN  4u    /* windows without misses before a step down; also the pause after giving up */
#define XF_LIFT_HOLD_MAX  64u
#define XF_LIFT_STALE_NS  500000000ull /* no frame for so long: the animation is over */

/* Does this display draw at its full rate: two gaps in a row below 1.25 of its own refresh? A film with fewer frames
 * than refreshes never has them. At 40 Hz and less, where a film does fill every refresh, there is time at any clock. */
static inline int xfCadenceFast(uint64_t *lastNs, uint32_t *prevFast, uint64_t nowNs, uint32_t frameUs)
{
    const uint64_t prev = __atomic_exchange_n(lastNs, nowNs, __ATOMIC_ACQ_REL);
    const uint32_t fast = nowNs > prev && frameUs < 25000u && nowNs - prev < (uint64_t)frameUs * 1250ull;
    return (__atomic_exchange_n(prevFast, fast, __ATOMIC_ACQ_REL) && fast) ? 1 : 0;
}

struct xf_lift {
    int mhz;                    /* floor asked for, 0 = the floor of the tiers stands */
    unsigned int frames, misses, good, hold, pause, missesBefore;
    int steppedDown;
    unsigned long long gpuUs;   /* sum over the window */
    unsigned long long lastNs;
};

static inline void xf_lift_drop(struct xf_lift *l)
{
    l->mhz = 0; l->frames = 0u; l->misses = 0u; l->good = 0u; l->gpuUs = 0ull; l->steppedDown = 0;
}

/* Sleep, mains, the end of an animation: everything learned is about another load. */
static inline void xf_lift_reset(struct xf_lift *l)
{
    xf_lift_drop(l); l->hold = XF_LIFT_HOLD_MIN; l->pause = 0u; l->missesBefore = 0u; l->lastNs = 0ull;
}

static inline int xf_lift_stale(const struct xf_lift *l, unsigned long long nowNs)
{
    return l->lastNs != 0ull && nowNs > l->lastNs && nowNs - l->lastNs > XF_LIFT_STALE_NS;
}

static inline int xf_lift_up(int mhz, int maxMhz)
{
    mhz += mhz / 4;
    return mhz > maxMhz ? maxMhz : mhz;
}

/* One frame reached the display. gpuUs: how long it had to wait for the GPU. missed: xfMissedVblank for this display.
 * baseMhz: the floor the tiers ask for, maxMhz: the clock on mains. Returns 1 when l->mhz changed. */
static inline int xf_lift_frame(struct xf_lift *l, unsigned long long nowNs, unsigned int gpuUs, int missed,
                                unsigned int frameUs, int baseMhz, int maxMhz)
{
    const int before = l->mhz;
    if (l->hold == 0u || xf_lift_stale(l, nowNs)) xf_lift_reset(l);
    l->lastNs = nowNs;
    if (baseMhz <= 0 || maxMhz <= baseMhz) { l->mhz = 0; return before != 0; }
    l->gpuUs += gpuUs;
    if (missed) l->misses++;
    if (++l->frames < XF_LIFT_FRAMES) return l->mhz != before;

    const unsigned int misses = l->misses;
    const unsigned long long meanUs = l->gpuUs / XF_LIFT_FRAMES;
    const int cur = l->mhz > baseMhz ? l->mhz : baseMhz;
    l->frames = 0u; l->misses = 0u; l->gpuUs = 0ull;
    if (l->pause) { l->pause--; return l->mhz != before; }
    /* Raised, and at the floor of the tiers the wait would be less than a sixteenth of a refresh longer: these misses
     * have another cause, the raised floor is not needed for them. */
    const int idle = l->mhz > baseMhz && meanUs * (unsigned)(cur - baseMhz) / (unsigned)baseMhz * 16ull < frameUs;
    if (misses < XF_LIFT_MISSES || idle) {
        l->steppedDown = 0;
        if (!l->mhz) return 0;
        if (++l->good >= l->hold) {
            l->good = 0u; l->steppedDown = 1;
            l->mhz = cur - cur / 5;                 /* undoes one step up */
            if (l->mhz <= baseMhz) l->mhz = 0;
        }
    } else {
        l->good = 0u;
        if (l->steppedDown) { l->steppedDown = 0; if (l->hold < XF_LIFT_HOLD_MAX) l->hold *= 2u; }
        if (!l->mhz) l->missesBefore = misses;
        if (cur < maxMhz && meanUs * (unsigned)(maxMhz - cur) / (unsigned)maxMhz * 16ull >= frameUs) {
            l->mhz = xf_lift_up(cur, maxMhz);       /* the clock can save a sixteenth of a refresh or more */
        } else if (l->mhz && 2u * misses > l->missesBefore) {   /* no use */
            l->pause = l->hold;
            if (l->hold < XF_LIFT_HOLD_MAX) l->hold *= 2u;
            l->mhz = 0;
        }
    }
    return l->mhz != before;
}

/* The minimum clock of the P-cores for a display that misses refreshes because of the CPU. MeteorLakeTopo sets it by
 * itself only for two flips in a row at the panel's rate; video at 60 on 90 Hz and films never have them, their frames
 * are drawn at a low clock and part of them come a refresh late. Same rules as above, one state per display; without the
 * floor the cores are taken to run at half of it (measured: 1.1 to 1.8 GHz against 3), and any step up asks for it. cpuUs:
 * what this frame took of the CPU, from the refresh WindowServer started at to its present, plus a copy by the CPU. Returns 1
 * while the display wants the floor; a caret or a clock after a video (XF_LIFT_MOTION_NS and more apart) does not. */
#define XF_LIFT_MOTION_NS 50000000ull
static inline int xf_cpu_lift_frame(struct xf_lift *l, unsigned long long nowNs, unsigned long long cpuUs, int missed,
                                    unsigned int frameUs, int floorMhz)
{
    const unsigned long long last = l->lastNs;
    (void)xf_lift_frame(l, nowNs, cpuUs > 1000000ull ? 1000000u : (unsigned)cpuUs, missed, frameUs,
                        floorMhz > 0 ? floorMhz / 2 : 0, floorMhz);
    return l->mhz != 0 && nowNs - last < XF_LIFT_MOTION_NS;
}
#endif /* XEFLIP_LIFT_H */

#include <cstdio>
#include <initializer_list>
#include "CursorLogic.hpp"
#include "VblLogic.hpp"
#include "xeflip_autogt.h"

constexpr auto XIFB_CUR_CTL = XifbCursor::kRegCurCtl;
constexpr auto XIFB_CUR_SURFLIVE = XifbCursor::kRegCurSurflive;
static unsigned nowUs, frameUs;
static void IODelay(unsigned us) { nowUs += us; }
static void IOSleep(unsigned ms) { IODelay(ms * 1000); }
static uint64_t mach_absolute_time() { return nowUs * 1000ull; }
static void absolutetime_to_nanoseconds(uint64_t t, uint64_t *ns) { *ns = t; }
static unsigned xr(unsigned) { return nowUs / frameUs; }
struct Panel {
    bool fR = true;
    unsigned fHz16 = 24u << 16;
    uint64_t fExactPeriodNs = 0;
    unsigned rd(unsigned reg) {
        if (reg == 0x70008) return 0xc0000000;
        if (reg == 0x70040) return xr(reg);
        if (reg == XIFB_CUR_SURFLIVE && nowUs < frameUs) return XifbCursor::kGgttBase;
        return 0;
    }
#include "cursor.inc"
};

static unsigned hdmiDelay(unsigned line, unsigned fVblVVis, unsigned fVblVTot, uint64_t periodNs)
{
    nowUs = 0;
    do {
#include "hdmi-poll.inc"
    } while (false);
    return nowUs;
}

int main()
{
    unsigned failures = 0;
    Panel p;
    nowUs = 0;
    frameUs = 80000;
    if (!p.xifbMeasureHz()) { puts("12.5 Hz missed"); ++failures; }
    for (unsigned hz : {24u, 30u, 90u}) {
        nowUs = 0;
        p.fHz16 = hz << 16;
        frameUs = (1000000 + hz - 1) / hz;
        if (!p.waitFrameChecked()) { printf("%u Hz frame missed\n", hz); ++failures; }
        nowUs = 0;
        if (!p.curWaitDisabledQuiesced()) { printf("%u Hz cursor missed\n", hz); ++failures; }
    }
    unsigned edgeWaits = 0, delayUs = 0;
    const unsigned line = 1200, vVis = 1600, vTot = 5000, periodNs = 5000000;
#include "panel-poll.inc"
    if (act != 1) {
        puts("400 lines at 1 us/line skipped"); ++failures;
    }
    if (hdmiDelay(1860, 2160, 2250, 8333333) == 0) { puts("4K120 skipped 1.11 ms before edge"); ++failures; }
    if (hdmiDelay(280, 480, 525, 16666667)) { puts("480p polling 6.35 ms early"); ++failures; }
    for (unsigned pixels : {1280*720, 1920*1080, 2560*1600, 3840*2160}) {
        for (int expected : {0, 1}) {
            xf_autogt gXeGtState{};
            xf_autogt_init(&gXeGtState);
            const unsigned dirtyArea = pixels * 2 / 5 - 1 + expected;
            const int nowNs = 1, onAC = 1, scaleActive = 0;
            const int highMhz = 1800, scaledMhz = 2000, idleMhz = 0, idleMs = 100, battMaxMhz = 1500;
#include "gt.inc"
            (void)targetMhz;
            if (gXeGtState.tier != expected) {
                printf("%u/%u pixels tier %d expected %d\n", dirtyArea, pixels, gXeGtState.tier, expected);
                ++failures;
            }
        }
    }
    return failures != 0;
}

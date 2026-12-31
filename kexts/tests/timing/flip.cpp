#include <initializer_list>
#include <cstdio>
#include "xeflip_core.h"
#include "xeflip_pipe.h"

static unsigned nvXeHeadFrameUs(unsigned) { return 16667; }

static unsigned latchSleep(unsigned ctl, unsigned vmax)
{
    static unsigned regs[0x71000 / 4];
    auto bar = reinterpret_cast<volatile xf_u8 *>(regs);
    int pipe = 0;
    unsigned n = 0;
    regs[XF_PLANE_SIZE(0)/4] = 1599u << 16;
    regs[XF_TRANS_VTOTAL(0)/4] = (4597u << 16) | 1599;
    regs[0x60420/4] = ctl;
    regs[0x60424/4] = vmax;
    regs[0x60434/4] = regs[0x60438/4] = 4597;
#include "latch.inc"
    return action == 1 ? waitUs : 0;
}

int main()
{
    unsigned failures = 0;
    for (unsigned vt : {1672u, 3648u, 3649u, 4598u, 8192u, 8193u, 16384u}) {
        unsigned us = 0;
        unsigned decoded = xf_vtotal_from_reg(1600, ((vt - 1) << 16) | 1599);
        int action = xf_latch_pause_plan_ex(1600, 0, 0, 16667, vt, &us);
        unsigned lines = (vt * 1000 + 16666) / 16667;
        if (decoded != vt || action != 1 || us != 1600 * 16667 / vt - 1150 ||
            !xfSurfNearVblankEx(1600, 1600-lines, vt, 16667) ||
            xfSurfNearVblankEx(1600, 1599-lines, vt, 16667)) {
            printf("total %u decoded %u sleep %u expected %u near %u lines\n",
                   vt, decoded, us, 1600 * 16667 / vt - 1150, lines);
            ++failures;
        }
    }
    for (unsigned raw : {0xffffffffu, 0u, 1598u << 16})
        failures += xf_vtotal_from_reg(1600, raw) != 1672;
    for (unsigned bad : {0u, 1599u, 16385u, 0xffffffffu}) {
        unsigned us = 0;
        xf_latch_pause_plan_ex(1600, 0, 0, 16667, bad, &us);
        failures += us != 1600 * 16667 / 1672 - 1150 || xfSurfNearVblankEx(1600, 1400, bad, 16667);
    }
    unsigned guarded = latchSleep(0x80000000u | 72, 4597);
    if (guarded != 4526 * 16667 / 4598 - 1150) {
        printf("fixed VRR sleep %u expected %u\n", guarded, 4526 * 16667 / 4598 - 1150);
        ++failures;
    }
    const unsigned normal = 1600 * 16667 / 4598 - 1150;
    failures += latchSleep(72, 4597) != normal;
    failures += latchSleep(0x80000000u | 72, 5000) != normal;
    return failures != 0;
}

#pragma once
namespace HdmiB {
struct Wells {
    unsigned initial = 0, acquired = 0, finalState = 0;

    unsigned expectedPower = 0;

    static bool sane(unsigned v) {
        // PW_1 and PW_A must be up. Each well has adjacent state/request bits.
        return v != ~0u && (v & 0xc03u) == 0xc03u && !((v ^ (v >> 1)) & 0x55555555u) &&
               (!(v & 0xf000u) || (v & 8u));
    }

    bool raise() {
        initial = xr(power);
        acquired = 0;
        if (!sane(initial) || !connected() || xr(0x45504)) return false;
        // PW_2 before PW_B. Preserve all other requests, including wells unknown to HDMI.
        expectedPower = initial;
        constexpr unsigned order[] = {8u, 0x2000u};
        for (unsigned bit : order) {
            const unsigned ready = bit == 8u ? 1u << 25 : 1u << 20;
            if (expectedPower & bit) {
                if (!waitMask(fuse, ready, ready, 10)) return false;
                continue;
            }
            if (!connected() || xr(power) != expectedPower) return false;
            xw(power, expectedPower | bit);
            acquired |= bit;
            expectedPower |= bit | (bit >> 1);
            if (!waitMask(power, ~0u, expectedPower, 10) || !waitMask(fuse, ready, ready, 10)) return false;
        }
        return true;
    }

    // releaseBootWells: on unplug/sleep, also clear boot-leftover PW_B/PW_C/PW_2 when Pipes B/C/D are all off,
    // but leave firmware requests intact when another well may depend on them.
    bool lower(bool releaseBootWells = false) {
        for (unsigned bit = 0x2000u; bit; bit = (bit == 0x2000u ? 8u : 0u)) {
            if (!(acquired & bit)) continue;
            unsigned v = xr(power);
            const unsigned acqMask = ((acquired & 0x2000u) ? 0x3000u : 0u) | ((acquired & 8u) ? 0x000cu : 0u);
            if ((v & ~acqMask) != initial || (v & acquired) != acquired) return false;
            xw(power, v & ~bit);
            if (!waitMask(power, bit | (bit >> 1), 0u, 10)) return false;
            acquired &= ~bit;
        }
        if (releaseBootWells && !acquired) {
            // Never touch PW_1 (bit 1) or PW_A (bit 11). Only release PW_C/PW_B/PW_2 when Pipes B/C/D are idle.
            const bool otherPipesIdle =
                !(xr(0x71008) & 0xc0000000u) &&
                !(xr(0x72008) & 0xc0000000u) &&
                !(xr(0x73008) & 0xc0000000u);
            if (otherPipesIdle) {
                unsigned v = xr(power);
                if (sane(v) && !(v & ~0xfc0fu)) {
                    const unsigned dropOrder[] = {0x8000u, 0x2000u, 0x0008u};
                    for (unsigned bit : dropOrder) {
                        v = xr(power);
                        if (v == 0xffffffffu) return false;
                        if (!(v & bit)) continue;
                        xw(power, v & ~bit);
                        if (!waitMask(power, bit | (bit >> 1), 0u, 10)) return false;
                    }
                }
            }
            finalState = xr(power);
            // Another pipe or an unknown request keeps its wells: then unchanged is right.
            return finalState == 0xc03u ||
                   (sane(initial) && finalState == initial && (!otherPipesIdle || (initial & ~0xfc0fu)));
        }
        finalState = xr(power);
        return finalState == initial;
    }
};
} // namespace HdmiB

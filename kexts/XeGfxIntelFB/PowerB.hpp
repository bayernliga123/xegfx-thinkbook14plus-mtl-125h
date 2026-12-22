#pragma once
namespace HdmiB {
struct Wells {
    unsigned initial = 0, acquired = 0, finalState = 0;

    bool raise() {
        initial = xr(power);
        acquired = 0;
        if (initial == 0x3c0fu || initial == 0xfc0fu) {
            expectedPower = initial;
            return true;
        }
        if ((initial != 0xc03u && initial != 0xc0fu) || !connected() || xr(0x45504)) return false;
        // PW2 (if not already up in 0x0c0f) then PW_B, wait for state and distribution fuse at each step.
        if (initial == 0xc03u) {
            xw(power, initial | 8u);
            acquired = 8u;
            if (!waitMask(power, ~0u, 0xc0fu, 10) || !waitMask(fuse, 1u << 25, 1u << 25, 10)) return false;
        } else {
            if (!waitMask(fuse, 1u << 25, 1u << 25, 10)) return false;
        }
        if (xr(power) != 0xc0fu || !connected()) return false;
        xw(power, 0x2c0fu);
        acquired |= 0x2000u;
        expectedPower = 0x3c0fu;
        return waitMask(power, ~0u, expectedPower, 10) && waitMask(fuse, 1u << 20, 1u << 20, 10);
    }

    // releaseBootWells: on unplug/sleep, also clear boot-leftover PW_B/PW_C/PW_2 when Pipes B/C/D are all off,
    // returning 0x45404 cleanly to 0x0c03 (PW_1 + PW_A only) to protect PC10=99%.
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
                if (v == 0xfc0fu || v == 0x3c0fu || v == 0x0c0fu) {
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
            return finalState == 0xc03u;
        }
        finalState = xr(power);
        return finalState == initial;
    }
};
} // namespace HdmiB

// Reuse the Pipe B MMIO model without adding new writes to the base trace.
#define main dc5Cases
#include "test_intelfb_hdmi_dc5.cpp"
#undef main

int main() {
    ModeTiming low{}, high{};
    assert(ctaVicTiming(16, low) && ctaVicTiming(97, high));
    SinkCaps caps{};
    caps.hasHdmi = caps.hasBasicAudio = true;
    caps.ceaRev = 3;
    caps.sadCount = 1;
    caps.sadBytes[0] = 9;
    caps.sadBytes[1] = caps.sadBytes[2] = 7;
    for (unsigned khz : {172800u, 192000u, 307200u, 480000u, 556800u, 652800u}) {
        for (unsigned prior : {100u, 700u}) {
            initHardware(false, 0xfc220020u);
            mmio[cdclkCtl] = 0x380000u | ((khz + 250u) / 500u - 2u);
            mmio[pm1] = (prior << 20) | 0x1b023u;
            LinkEngine eng;
            assert(eng.bringUp(low, kExternalSlot0, true, false, &caps));
            assert(eng.hwHealthy() && eng.isAudioReady());
            assert(mmio[audTsCdclkN] == khz / 400u);
            unsigned want = (khz + 999u) / 1000u;
            if (prior > want) want = prior;
            assert((mmio[pm1] >> 20) == want);
            assert(eng.tearDown(true) && (mmio[pm1] >> 20) == want);
            assert(eng.bringUp(high, kExternalSlot0, true, true) == (high.pclkKhz <= 2 * khz));
            assert(eng.tearDown(true));
        }
    }
    for (unsigned bad : {0u, 0xffffffffu, 0x380000u, 0x3807ffu}) {
        initHardware(false, 0xfc220020u);
        mmio[cdclkCtl] = bad;
        LinkEngine eng;
        assert(!eng.bringUp(low) && eng.failedReg == cdclkCtl && !eng.hasActiveStages());
    }
    puts("PASS CDCLK audio, PMDEMAND, pixel limits and invalid clocks");
}

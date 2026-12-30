// Use the same MMIO model and write hook with both revisions of the link engine.
#include <cstdio>
static void recordWrite(unsigned r, unsigned v) { printf("%08x %08x\n", r, v); }
#define HDMI_RECORD_WRITE
#define QS_TRACE
#define main dc5Cases
#include "test_intelfb_hdmi_dc5.cpp"
#undef main

int main() {
    SinkCaps tv{};
    tv.hasHdmi = tv.hasBasicAudio = tv.scdc = true;
    tv.maxTmdsKhz = 594000;
    tv.ceaRev = 3;
    tv.sadCount = 1;
    tv.sadBytes[0] = 9;
    tv.sadBytes[1] = tv.sadBytes[2] = 7;
    for (unsigned vic : {16, 95, 97}) {
        ModeTiming m{};
        assert(ctaVicTiming(vic, m));
        assert(m.pclkKhz == (vic == 16 ? 148500u : vic == 95 ? 297000u : 594000u));
        LinkEngine eng;
        auto start = [&] {
            assert(eng.bringUp(m, kExternalSlot0, true, vic == 97, &tv));
            assert(eng.hwHealthy() && eng.isAudioReady());
        };
        printf("# %u kHz start\n", m.pclkKhz);
        initHardware(false);
        start();
        puts("# unplug");
        hpdState = false;
        assert(eng.tearDown(true));
        puts("# replug");
        hpdState = true;
        start();
        puts("# sleep");
        assert(eng.tearDown(true));
        puts("# wake");
        initHardware(true, 0);
#ifndef BEFORE
#endif
        start();
        puts("# stop");
        assert(eng.tearDown(true));
    }
}

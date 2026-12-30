// HDMI beside another laptop's built-in panel: other lanes, depth and polarity, fewer DBUF slices asked for, another CDCLK.
#define main dc5Cases
#include "test_intelfb_hdmi_dc5.cpp"
#undef main

int main() {
    int bad = 0;
    ModeTiming m{};
    assert(ctaVicTiming(97, m));
    // 4 or 2 lanes, 6 to 12 bits, both polarities; then pipe A off, on another port, or not a DisplayPort stream
    for (unsigned func : {0x8a010006u, 0x8a010002u, 0x8a110006u, 0x8a230006u, 0x8a300006u, 0x8a000006u, 0x0a010006u, 0x92010006u, 0x88010006u}) {
        const bool fine = func >> 24 == 0x8au;
        initHardware(false, 0xfc220020u);
        mmio[0x60400u] = func;
        mmio[cdclkCtl] = 0x380518u; // 652.8 MHz
        LinkEngine eng;
        const bool up = eng.bringUp(m, kExternalSlot0, true, true), ok = up == fine && (up ? eng.hwHealthy() : eng.failedReg == 0x60400u);
        printf("%s pipe A %#x: %s, step %u\n", ok ? "PASS" : "FAIL", func, up ? "up" : "refused", eng.failedStep);
        bad |= !ok;
        assert(eng.tearDown(true));
    }
    for (unsigned slices = 1; slices <= 3; ++slices) {
        initHardware(true, 0xfc220020u);
        const unsigned before = mmio[pm0] = 0xffff0042u | slices << 4;
        LinkEngine eng;
        assert(eng.bringUp(m, kExternalSlot0, true, true));
        const unsigned asked = mmio[pm0];
        const bool ok = asked == 0xffff00b2u && eng.tearDown(true) && mmio[pm0] == before;
        printf("%s %u DBUF slices asked for before: %#x with HDMI, %#x after\n", ok ? "PASS" : "FAIL", slices, asked, mmio[pm0]);
        bad |= !ok;
    }
    return bad;
}

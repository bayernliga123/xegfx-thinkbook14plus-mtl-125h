#include <cassert>
static unsigned writes;
static void recordWrite(unsigned r, unsigned) {
    if (r != 0x45404) ++writes; // Only well acquisition and rollback are allowed on a refused start.
}
#define HDMI_RECORD_WRITE
#define main dc5Cases
#include "test_intelfb_hdmi_dc5.cpp"
#undef main
#define main portCases
#include "test_hdmi_port.cpp"
#undef main

static void second() {
    initHardware(false, 0); // force the lane reset path that used to write before checking clocks
    mmio[power] = 0x30c0f;
    mmio[fuse] = 1u << 25;
    mmio[cdclkCtl] = 0x380458;
    mmio[0x46070] = 0xc000001d;
    mmio[0x64000] = 0x80010002;
    mmio[0x60400] = 0x8a120002;
    mmio[0x640e0] = 0x0f008501;
    mmio[0x4438c] = 0;
    mmio[0x45780] = 8; mmio[0x4578c] = 20;
    mmio[0x7027c] = 0x03ff0000;
    mmio[0x44fe8] = mmio[0x44300] = mmio[0x44304] = 0;
    mmio[portB] = 0x01000080;
    mmio[clockB] = 1;
    mmio[timer] = 0x207;
    mmio[0x71030] = 0x01000020;
    writes = 0;
}

int main() {
    Vbt t(256);
    auto b = child(40, kHdmi, 1, 2);
    b[25] = 0x10;
    t.general(40, {b});
    assert(!run(t, gSourceTmdsKhz));
    ModeTiming m{};
    assert(ctaVicTiming(97, m));
    second();
    LinkEngine eng;
    assert(eng.bringUp(m, kExternalSlot0, true, true));
    assert(writes && eng.linkCdclkKhz == 556800 && eng.hwHealthy());
    assert(mmio[power] == 0x33c0f && mmio[0x7127c] == 0x07d50000);
    assert(mmio[0x7103c] == 0x8103ca48 && mmio[0x71240] == planeWm0Reg(15360));
    assert(!mmio[0x44fe8] && mmio[0x44300] >> 30 == 3 && mmio[0x44304] >> 30 == 3);
    mmio[0x640e0] ^= 1;
    assert(!eng.hwHealthy());
    assert(eng.tearDown(true));
    assert(mmio[power] == 0x30c0f && mmio[timer] == 0x207 && mmio[clockB] == 1);
    assert(!mmio[0x44300] && !mmio[0x44304] && mmio[0x71030] == 0x01000020);
    // The changed clock word is the reference of the next start: the panel is healthy, only different from the last time.
    assert(eng.bringUp(m, kExternalSlot0, true, true) && eng.hwHealthy() && eng.tearDown(true));
    // Booted with the cable in: port B lost the firmware's values with its power well when the cable was pulled.
    mmio[0x71030] = mmio[clockB] = 0;
    assert(eng.bringUp(m, kExternalSlot0, true, true) && eng.hwHealthy() && eng.tearDown(true));
    // Pipe C of the firmware keeps its wells: refused, nothing to clean up, and accepted once pipe C is off.
    second();
    mmio[power] = 0xfc0f; mmio[fuse] = 1u << 25 | 1u << 20; mmio[0x72008] = 0xc0000000;
    LinkEngine other;
    assert(!other.bringUp(m, kExternalSlot0, true, true) && !writes && other.failedReg == 0x72008);
    assert(!other.cleanupFlags && mmio[power] == 0xfc0f);
    mmio[0x72008] = 0;
    assert(other.bringUp(m, kExternalSlot0, true, true) && other.hwHealthy() && other.tearDown(true) && mmio[power] == 0xc03);
    puts("PASS 556800 kHz unjoined, 594 MHz HDMI, drift seen, every start has its own reference, wells of another pipe kept");

    const struct { unsigned r, v; } faults[] = {
        {power, ~0u}, {power, 3}, {power, 0xc0b}, {0x70008,0x80000000}, {0x70008,~0u},
        {0x60400,0x92000002}, {0x60400,0x8a000004}, {0x64000,0}, {0x46140,0x20000000},
        {0x640e0,0x0b008501}, {0x640e0,0xf0008400}, {cdclkCtl,0}, {0x46070,0x8000001d},
        {0x45504,1}, {0x60800,0x80000000}, {0x60900,0x80000000}, {pm0,0}, {pm1,0},
        {pipeB,0xc0000000}, {funcB,0x80000000}, {ddiB,0}, {portB,0x31000080},
        {buf2,0x03000000}, {clockB,0x8400}, {freqB,148500}, {0x46144,1}, {timer,~0u},
        {0x7119c,4096}, {0x711ac,4096}, {0x71030,1}, {0x61404,8}, {0x71034,1}, {0x71180,0x80000000}, {0x71080,1},
        {0x4438c,0x80000000}, {0x7027c,0x08000000}, {0x45008,0}, {0x44304,0x40000000},
        {0x72008,0x80000000}, {0x73008,0x80000000}, {0x45780,100}, {0x4578c,1000}
    };
    for (auto f : faults) {
        second();
        mmio[f.r] = f.v;
        LinkEngine bad;
        if (bad.bringUp(m, kExternalSlot0, true, true)) {
            fprintf(stderr, "FAIL accepted %#x = %#x\n", f.r, f.v); return 1;
        }
        assert(!writes && !bad.hasActiveStages() && bad.failedReg == f.r && bad.failedGot == f.v);
    }
    second();
    gSourceTmdsKhz = 297000;
    LinkEngine limited;
    assert(!limited.bringUp(m, kExternalSlot0, true, true) && !writes);
    assert(ctaVicTiming(95, m) && limited.bringUp(m, kExternalSlot0, true) && limited.tearDown());
    printf("PASS %zu invalid starts, zero B writes, TMDS limit enforced\n", sizeof(faults) / sizeof(*faults));
}

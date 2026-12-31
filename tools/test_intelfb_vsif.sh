#!/bin/bash
# Run the DIP programming block separately so 4096 timings can be checked despite the 32 MiB slot limit.
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/const uint32_t dipBase =/,/stDip = true;/p' "$FB/LinkEngine.hpp" > "$T/dip.inc"
cat > "$T/t.cpp" <<'CPP'
#include <cassert>
#include <cstdio>
#include <cstring>
#include <map>
#include <cstdint>
static std::map<unsigned,unsigned> regs;
static unsigned writes;
static unsigned xr(unsigned r) { return regs[r]; }
static void xw(unsigned r, unsigned v) {
    if (r != 0x61200) assert(!(xr(0x61200) & 0x1100));
    regs[r] = v;
    ++writes;
}
static void IOSleep(unsigned) {}
static void IODelay(unsigned) {}
#include "PipeB.hpp"
using namespace HdmiB;
static bool program(const ModeTiming &m, const SinkCaps *audioCaps) {
    bool stDip = false, narrow = false;
    unsigned hdrExitLeft = 0, failedStep = 0;
    auto tearDown = [](bool) {};
    auto saveSdr = [](uint32_t) { return true; };
    const unsigned savedDipCtl = xr(0x61200);
#include "dip.inc"
    return stDip && !failedStep;
}
static bool checksum(unsigned reg) {
    uint8_t sum = 0;
    for (unsigned i = 0; i < 32; ++i) sum += xr(reg + (i & ~3u)) >> (8 * (i % 4));
    return !sum;
}
static SinkCaps sink(bool legacy) {
    uint8_t e[256] = {};
    memset(e + 1, 255, 6);
    e[126] = 1;
    const uint8_t ext[] = {2,3, uint8_t(legacy ? 17 : 11),0, 0x66,0xd8,0x5d,0xc4,1,120,128,
                           0x65,0x03,0x0c,0,0x10,0};
    memcpy(e+128, ext, ext[2]);
    for (unsigned i = 0; i < 127; ++i) { e[127] -= e[i]; e[255] -= e[128+i]; }
    auto caps = parseSinkCaps(e, sizeof(e));
    assert(caps.hasHdmi && caps.scdc);
    return caps;
}
int main() {
    int bad = 0;
    for (bool forum : {false, true}) {
        SinkCaps caps = forum ? sink(false) : SinkCaps{};
        caps.hasHdmi = true;
        for (unsigned v : {95, 97, 90}) {
            ModeTiming m;
            assert(ctaVicTiming(v, m) && program(m, &caps));
            const unsigned code = xr(0x61228) & 255;
            if (code != (forum && v != 95 ? v : 0) || !checksum(0x61220)) {
                printf("FAIL 7 Forum %u VIC %u sent %u\n", forum, v, code);
                ++bad;
            }
        }
    }
    for (unsigned v : {95, 98, 97}) {
        ModeTiming m;
        assert(ctaVicTiming(v, m));
        uint32_t words[8];
        memset(words, 255, sizeof(words));
        buildVendorInfoFrame(matchHdmiVic(m), words);
        const uint32_t want[8] = {v == 97 ? 0u : 0x00050181u, v == 95 ? 0x000c0349u : v == 98 ? 0x000c0346u : 0u,
                                  v == 95 ? 0x00000120u : v == 98 ? 0x00000420u : 0u};
        if (memcmp(words, want, sizeof(words))) { printf("FAIL 8 vendor VIC %u\n", v); ++bad; }
    }
    for (unsigned v : {3, 18, 95, 98}) {
        ModeTiming m;
        auto caps = sink(true);
        assert(ctaVicTiming(v, m) && program(m, &caps));
        if (((xr(0x61224) >> 20) & 3) != (v == 98 ? 0 : 2) || !checksum(0x61220)) {
            printf("FAIL 9 aspect VIC %u\n", v);
            ++bad;
        }
    }
    for (bool forum : {false, true}) {
        SinkCaps caps = forum ? sink(true) : SinkCaps{};
        caps.hasHdmi = true;
        assert(program(default1080p60(), &caps));
        assert((xr(0x61224) >> 24) == 0x84 && !(xr(0x61228) >> 8) && checksum(0x61220));
        caps.rgbQuantSelectable = true;
        assert(program(default1080p60(), &caps));
        if ((xr(0x61224) >> 24) != 0x88 || (xr(0x61228) >> 8) != (forum ? 0x40 : 0) || !checksum(0x61220)) {
            printf("FAIL 10 quantization Forum %u\n", forum);
            ++bad;
        }
    }
    { SinkCaps caps;
      caps.maxCode = 255;
      uint32_t words[8];
      buildDrmInfoFrame(caps, words);
      const unsigned maximum = (words[5] >> 24) | ((words[6] & 255) << 8);
      if (caps.maxNits() != 12526 || maximum != 12526) { puts("FAIL 11 DRM maximum"); ++bad; } }
    for (unsigned rev = 0; rev <= 3; ++rev) {
        uint8_t e[256] = {};
        memset(e + 1, 255, 6);
        e[126] = 1;
        // A 1080p60 DTD after bytes that would advertise 720p60 and HDMI in a revision 3 collection.
        const uint8_t ext[] = {2, uint8_t(rev), 12, 0, 0x41, 4, 0x65, 3, 12, 0, 0x10, 0,
                               0x02, 0x3a, 0x80, 0x18, 0x71, 0x38, 0x2d, 0x40, 88, 44, 0x45, 0, 0, 0, 0, 0, 0, 0x1e};
        memcpy(e + 128, ext, sizeof(ext));
        for (unsigned i = 0; i < 127; ++i) { e[127] -= e[i]; e[255] -= e[128+i]; }
        ModeTiming modes[2];
        SinkCaps caps;
        const unsigned count = parseEdidModes(e, sizeof(e), modes, 2, nullptr, &caps);
        if (count != (rev == 0 ? 0u : rev < 3 ? 1u : 2u)) {
            printf("FAIL revision %u: %u timings\n", rev, count);
            ++bad;
            continue;
        }
        assert(!rev || matchCtaVic(modes[0]) == 16);
        assert(caps.hasHdmi == (rev == 3));
        assert(rev < 3 || matchCtaVic(modes[1]) == 4);
    }
    if (!bad) puts("PASS CTA revision gating for DTDs and data blocks");
    struct Case { unsigned cta, hdmi; bool fractional = false; };
    const Case cases[] = {{93,3},{94,2},{95,1},{16,0},{98,4},{93,3,true},{95,1,true},
                          {98,0,true},{94,0,true},{96,0},{97,0},{100,0},{101,0},{102,0}};
    for (bool legacy : {true,false}) {
        auto caps = sink(legacy);
        caps.rgbQuantSelectable = true;
        for (auto c : cases) {
            ModeTiming m;
            assert(ctaVicTiming(c.cta,m));
            if (c.fractional) m.pclkKhz = 296703;
            const unsigned vendor = c.hdmi;
            const unsigned avi = c.hdmi || (c.fractional && c.cta == 94) ? 0 : c.cta;
            writes = 0;
            assert(program(m, &caps));
            bool ok = xr(0x61200) == (vendor ? 0x1100 : 0x1000) && writes == (vendor ? 18 : 10) &&
                      xr(0x61220) == 0x000d0282 && xr(0x61224) >> 24 == 0x88 &&
                      xr(0x61228) == (0x4000u | avi) && checksum(0x61220);
            if (vendor) {
                ok &= xr(0x61260) == 0x00050181 && xr(0x61264) >> 8 == 0x000c03 &&
                      xr(0x61268) == (0x20 | vendor << 8) && checksum(0x61260);
                for (unsigned r = 0x6126c; r < 0x61280; r += 4) ok &= !xr(r);
            }
            if (!c.fractional) assert(matchCtaVic(m) == c.cta);
            if (!ok) {
                printf("FAIL CTA %u %u kHz: AVI %u, DIP %#x\n", c.cta, m.pclkKhz, xr(0x61228), xr(0x61200));
                ++bad;
            }
        }
    }
    // A legacy sink gets no extended AVI code. HDMI_Video_present gates the vendor packet.
    for (unsigned present : {0u, 0x20u}) {
        uint8_t e[256] = {};
        memset(e + 1, 255, 6);
        e[126] = 1;
        const uint8_t ext[] = {2,3,13,0, 0x68,0x03,0x0c,0,0x10,0,0,60,uint8_t(present)};
        memcpy(e+128, ext, sizeof(ext));
        for (unsigned i = 0; i < 127; ++i) { e[127] -= e[i]; e[255] -= e[128+i]; }
        const auto caps = parseSinkCaps(e, sizeof(e));
        ModeTiming m;
        assert(caps.hasHdmi && ctaVicTiming(95,m) && program(m, &caps));
        if (xr(0x61200) != (present ? 0x1100 : 0x1000) || xr(0x61228) != 0) {
            printf("FAIL video present %#x: AVI %u, DIP %#x\n", present, xr(0x61228), xr(0x61200));
            ++bad;
        }
    }
    // Linux drm_mode_hdmi_vic and vic_for_avi_infoframe: a 4K format is told in exactly one frame. The vendor frame needs a display
    // that knows it (HDMI_Video_present, or an HDMI Forum block alone), else the VIC goes into the AVI frame if the display lists it.
    for (unsigned blocks = 0; blocks < 16; ++blocks) {               // 1: HDMI 1.4 block, 2: its video bit, 4: Forum block, 8: lists the VICs
        uint8_t e[256] = {}, *x = e + 128; unsigned n = 4;
        memset(e + 1, 255, 6); e[126] = 1; x[0] = 2; x[1] = 3;
        auto add = [&](std::initializer_list<unsigned> b) { for (unsigned v : b) x[n++] = uint8_t(v); };
        if (blocks & 8) add({0x44, 93, 94, 95, 98});
        if (blocks & 1) add({0x68, 3, 12, 0, 0x10, 0, 0, 60, blocks & 2 ? 0x20u : 0u});
        if (blocks & 4) add({0x67, 0xd8, 0x5d, 0xc4, 1, 120, 128, 0});
        x[2] = uint8_t(n);
        for (unsigned i = 0; i < 127; ++i) { e[127] -= e[i]; e[255] -= e[128+i]; }
        const auto caps = parseSinkCaps(e, sizeof(e));
        const bool knows = blocks & 4 || (blocks & 3) == 3;
        const unsigned hdmi[] = {3, 2, 1, 4}, cta[] = {93, 94, 95, 98};
        for (unsigned i = 0; i < 4 && blocks & 5; ++i) {
            ModeTiming m;
            regs.clear();
            assert(ctaVicTiming(cta[i], m) && program(m, &caps));
            const unsigned avi = xr(0x61228) & 255, vendor = xr(0x61200) & 0x100 ? (xr(0x61268) >> 8) & 255 : 0;
            if (vendor != (knows ? hdmi[i] : 0) || avi != (!knows && blocks & 8 ? cta[i] : 0)) {
                printf("FAIL display %u VIC %u: AVI %u, vendor %u\n", blocks, cta[i], avi, vendor);
                ++bad;
            }
        }
    }
    if (!bad) puts("PASS HDMI packet cases");
    return bad != 0;
}
CPP
clang++ -std=c++17 -Wall -Wno-unused -fsanitize=address,undefined -fno-sanitize-recover=all -I"$FB" "$T/t.cpp" -o "$T/t"
"$T/t"

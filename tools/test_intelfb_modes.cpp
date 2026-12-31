// What HdmiMode.hpp makes of a display's EDID: which modes are offered, the start mode, the limits, the VIC the display is told.
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include "HdmiMode.hpp"
using namespace HdmiB;
struct Screen {
    uint8_t e[256] = {}; ModeTiming m[kMaxModes]; unsigned n = 0, best = 0, slot = 0; SinkCaps c;
    Screen() { memset(e + 1, 255, 6); e[18] = 1; e[19] = 4; e[20] = 0x80; memset(e + 38, 1, 16); }
    Screen &dtd(const ModeTiming &t) {                                                       // E-EDID 1.4, 3.10.2; clock in 10 kHz
        uint8_t *d = e + 54 + 18 * slot++; const unsigned k = (t.pclkKhz + 5) / 10;
        auto two = [&](unsigned at, unsigned a, unsigned b) { d[at] = uint8_t(a); d[at + 1] = uint8_t(b); d[at + 2] = uint8_t(a >> 8 << 4 | b >> 8); };
        const unsigned x = t.hSyncStart - t.hActive, y = t.hSyncEnd - t.hSyncStart, a = t.vSyncStart - t.vActive, b = t.vSyncEnd - t.vSyncStart;
        d[0] = uint8_t(k); d[1] = uint8_t(k >> 8); two(2, t.hActive, t.hTotal - t.hActive); two(5, t.vActive, t.vTotal - t.vActive);
        d[8] = uint8_t(x); d[9] = uint8_t(y); d[10] = uint8_t(a << 4 | (b & 15)); d[11] = uint8_t(x >> 8 << 6 | y >> 8 << 4 | a >> 4 << 2 | b >> 4);
        d[17] = uint8_t(24 | t.hSyncPos << 1 | t.vSyncPos << 2); return *this; }
    Screen &standard(unsigned w, unsigned aspect, unsigned hz) { e[38] = uint8_t(w / 8 - 31); e[39] = uint8_t(aspect << 6 | (hz - 60)); return *this; }
    Screen &cta(std::initializer_list<uint8_t> blocks) {
        e[126] = 1; e[128] = 2; e[129] = 3; e[130] = uint8_t(4 + blocks.size()); memcpy(e + 132, blocks.begin(), blocks.size()); return *this; }
    Screen &read() {
        for (uint8_t *b = e; b <= e + 128 * e[126]; b += 128) { uint8_t s = 0; for (int i = 0; i < 127; i++) s = uint8_t(s + b[i]); b[127] = uint8_t(-s); }
        n = parseEdidModes(e, 128u * (1u + e[126]), m, kMaxModes, &best, &c); return *this; }
    bool has(unsigned w, unsigned h, unsigned mHz) const { for (unsigned i = 0; i < n; i++) if (m[i].hActive == w && m[i].vActive == h && m[i].refreshMilliHz == mHz) return true; return false; }
};
static ModeTiming vic(uint8_t v, uint32_t khz = 0) { ModeTiming t; ctaVicTiming(v, t); if (khz) t.pclkKhz = khz; return t; }
static int bad;
static void say(bool ok, const char *what, const Screen *s = nullptr) {
    printf("%s %s", ok ? "PASS" : "FAIL", what); bad |= !ok;
    if (s && !ok) for (unsigned i = 0; i < s->n; i++) printf("%s %ux%u %u kHz %u mHz%s", i ? "," : ":", s->m[i].hActive, s->m[i].vActive, s->m[i].pclkKhz, s->m[i].refreshMilliHz, i == s->best ? " (start)" : "");
    printf("\n"); }
#define HDMI 3, 12, 0, 16, 0                                                                 // the HDMI block: vendor, physical address
// Keep the capability checks runnable against headers predating these fields.
template<class T> static auto forum(const T &c) -> decltype(c.hdmiForum) { return c.hdmiForum; }
static bool forum(...) { return false; }
template<class T> static auto qs(const T &c) -> decltype(c.rgbQuantSelectable) { return c.rgbQuantSelectable; }
static bool qs(...) { return false; }
#ifdef BASE_HDMI_MODE
#include <random>
#define HdmiB Base
#include BASE_HDMI_MODE
#undef HdmiB
static void compareModes() {
    std::mt19937 rng(861);
    unsigned added[256] = {}, lost[256] = {}, valid = 0, changed = 0, removed = 0;
    constexpr uint8_t vics[] = {1, 3, 4, 16, 18, 19, 31, 32, 33, 34, 63, 64, 90, 93, 94, 95, 96, 97};
    auto pick = [&]() { return vics[rng() % sizeof(vics)]; };
    for (unsigned i = 0; i < 32000; ++i) {
        Screen s;
        const auto first = vic(pick());
        s.dtd(first.hSyncStart - first.hActive > 1023 ? vic(95) : first);
        uint8_t e[512] = {};
        memcpy(e, s.e, 128);
        e[126] = 1;
        const unsigned kind = i % 16;
        const bool extra = kind == 0 || kind == 12 || kind == 13;
        const unsigned len = extra ? 512 : 256;
        auto block = [](uint8_t *b, std::initializer_list<uint8_t> data) {
            memcpy(b + b[2], data.begin(), data.size());
            b[2] += data.size();
        };
        auto cta = [](uint8_t *b) { b[0] = 2; b[1] = 3; b[2] = 4; };
        auto b = e + 128;
        cta(b);
        if (extra) block(b, {0xe2, 0x78, 3});
        const unsigned n = 1 + rng() % 12;
        b[b[2]++] = 0x40 + n;
        for (unsigned j = 0; j < n; ++j) b[b[2]++] = pick();
        if (kind != 14) block(b, {0x67, HDMI, 0, uint8_t(33 + rng() % 36)});
        if (extra) {
            cta(e + 256);
            b = e + 384;
            cta(b);
            block(b, {0x42, pick(), 97});
        }
        const uint8_t rate = kind == 13 ? 1 + rng() % 68 : 69 + rng() % 52;
        if (kind == 14 || kind == 15) {
            const unsigned size = 3 + rng() % 3;
            block(b, {uint8_t(0x60 + size), 0xd8, 0x5d, 0xc4, 1, uint8_t(rng() % 121)});
            b[2] -= 5 - size;
        } else if (kind == 11) {
            block(b, {0x67, HDMI, 0, 33});
        } else if (kind != 10) {
            if (kind % 2) block(b, {0xe7, 0x79, 0, 0, 1, rate, 128, 5});
            else block(b, {0x67, 0xd8, 0x5d, 0xc4, 1, rate, 128, 0});
            if (kind == 9) block(b, {0x67, 0xd8, 0x5d, 0xc4, 1, 80, 128, 0});
        }
        for (unsigned j = 0; j < len; j += 128)
            for (unsigned k = 0; k < 127; ++k) e[j+127] -= e[j+k];
        if (kind == 12) e[256 + rng() % 128] ^= 1;
        if (kind == 13 && (i & 16)) e[rng() % len] ^= 1;
        valid += validEdid(e, len);
        Base::ModeTiming old[kMaxModes];
        const unsigned before = Base::parseEdidModes(e, len, old, kMaxModes);
        const unsigned after = parseEdidModes(e, len, s.m, kMaxModes);
        auto has = [](const auto *list, unsigned count, const auto &m) {
            for (unsigned j = 0; j < count; ++j)
                if (list[j].hActive == m.hActive && list[j].vActive == m.vActive &&
                    list[j].hTotal == m.hTotal && list[j].vTotal == m.vTotal &&
                    list[j].hSyncStart == m.hSyncStart && list[j].hSyncEnd == m.hSyncEnd &&
                    list[j].vSyncStart == m.vSyncStart && list[j].vSyncEnd == m.vSyncEnd &&
                    list[j].hSyncPos == m.hSyncPos && list[j].vSyncPos == m.vSyncPos &&
                    list[j].refreshMilliHz == m.refreshMilliHz && list[j].pclkKhz == m.pclkKhz) return true;
            return false;
        };
        bool diff = false;
        for (unsigned j = 0; j < before; ++j) if (!has(s.m, after, old[j])) {
            ++lost[Base::matchCtaVic(old[j])]; ++removed; diff = true;
        }
        for (unsigned j = 0; j < after; ++j) if (!has(old, before, s.m[j])) {
            ++added[matchCtaVic(s.m[j])]; diff = true;
        }
        changed += diff;
    }
    printf("32000 EDIDs, %u valid prefixes, %u changed lists\n", valid, changed);
    for (unsigned i = 0; i < 256; ++i) if (added[i] || lost[i])
        printf("VIC %u +%u -%u\n", i, added[i], lost[i]);
    say(!removed, "no lost modes");
}
#endif
int main() {
    { Screen s; gSourceTmdsKhz = 297000;
      s.dtd(vic(16)).cta({0x42, 95, 97, 0xe7, 0x79, 0, 0, 1, 120, 0x80, 5}).read();
      say(s.c.linkLimitKhz() == 297000 && s.has(3840,2160,30000) && !s.has(3840,2160,60000),
          "VBT limit caps the published range and mode list", &s);
      gSourceTmdsKhz = 0; }
    { Screen s; s.cta({0x41, 97, 0xe7, 0x79, 0, 0, 1, 120, 0x80, 5}).read();
      say(s.c.hasHdmi && s.c.scdc && s.c.dc420 == 5 && s.c.maxTmdsKhz == 600000 &&
          s.c.linkLimitKhz() == 594000 && s.has(3840, 2160, 60000), "1 SCDB alone offers 4K60", &s);
      say(forum(s.c) && s.c.vendorFrame, "1 SCDB identifies a Forum sink without a licensing block, which knows the vendor frame"); }
    { Screen s; s.cta({0x65, 0xd8, 0x5d, 0xc4, 1, 100}).read();
      say(!s.c.hasHdmi && !forum(s.c), "2 a Forum block that is cut short is not used");
      s.cta({0x67, HDMI, 0, 60, 0x66, 0xd8, 0x5d, 0xc4, 1, 20, 0}).read();
      say(s.c.maxTmdsKhz == 300000, "2 a Forum rate up to 340 MHz does not lower the HDMI 1.4 limit"); }
    { Screen s; s.cta({0x67, HDMI, 0, 68, 0x67, HDMI, 0, 40}).read();
      say(s.c.maxTmdsKhz == 340000, "3 largest legacy rate");
      s.cta({0x66, 0xd8, 0x5d, 0xc4, 1, 100, 128, 0x66, 0xd8, 0x5d, 0xc4, 1, 50, 128}).read();
      say(s.c.maxTmdsKhz == 500000, "3 largest Forum rate");
      s.cta({0x67, HDMI, 0, 68, 0x66, 0xd8, 0x5d, 0xc4, 1, 100, 128}).read();
      say(s.c.maxTmdsKhz == 500000, "3 Forum rate overrides legacy"); }
    for (uint8_t count : {3, 9}) {
        Screen s, last; s.cta({0xe2, 0x78, count, 0x42, 16, 97}).read();
        last.cta({0x67, 0xd8, 0x5d, 0xc4, 1, 120, 128, 0}).read();
        uint8_t e[512] = {}; memcpy(e, s.e, 256); memcpy(e + 384, last.e + 128, 128);
        unsigned n = 0;
        say(validEdid(e, 256, &n) && n == 2 && !parseSinkCaps(e, 256).hasHdmi, "4 EEODB capped by length");
        auto c = parseSinkCaps(e, sizeof(e));
        say(validEdid(e, sizeof(e), &n) && n == 4 && c.hasHdmi && c.maxTmdsKhz == 600000 &&
            parseEdidModes(e, sizeof(e), s.m, kMaxModes) == 2, "4 EEODB reaches block three");
        e[256] ^= 1;
        say(validEdid(e, sizeof(e), &n) && n == 2 && parseEdidModes(e, sizeof(e), s.m, kMaxModes) == 1,
            "4 damaged extra block keeps original modes");
        e[126] = 0; ++e[127];
        say(validEdid(e, sizeof(e), &n) && n == 1, "4 no EEODB without a declared extension");
    }
    for (uint8_t flags : {0x40, 0x80}) {
        Screen s; s.cta({0xe2, 0, flags}).read();
        say(qs(s.c) == (flags == 0x40), "5 VCDB QS is independent of QY");
    }
    { auto m = vic(16); ++m.hSyncStart;
      say(!matchCtaVic(m), "6 shifted horizontal sync");
      m = vic(16); m.hSyncPos ^= 1;
      say(!matchCtaVic(m), "6 inverted sync polarity");
      say(matchCtaVic(vic(16, 148352)) == 16 && matchCtaVic(vic(16, 148357)) == 16 &&
          !matchCtaVic(vic(16, 148340)) && matchCtaVic(vic(3, 27027)) == 3 && !matchCtaVic(vic(19, 74176)) &&
          matchCtaVic(vic(97, 593400)) == 97 && matchCtaVic(vic(102, 593400)) == 102, "6 CTA clock periods");
      m = vic(16); m.pclkKhz = 0;
      say(!matchCtaVic(m) && matchCtaVic(vic(1, 25175)) == 1, "6 zero clock and 640x480 fractional clock"); }
    ModeTiming qhd, wxga; standardTimingLookup(2560, 1440, 60, qhd);
    {
        Screen qsOn, qsOff, noBlock, dvi;
        qsOn.cta({0x65, HDMI, 0xe2, 0, 0x40}).read();
        qsOff.cta({0x65, HDMI, 0xe2, 0, 0}).read();
        noBlock.cta({0x65, HDMI}).read();
        dvi.dtd(vic(16)).read();
        struct Case { const Screen &sink; ModeTiming timing; bool narrow; const char *name; };
        const Case cases[] = {
            {qsOn, vic(16), false, "QS TV"},
            {qsOn, qhd, false, "QS PC"},
            {qsOff, vic(3), true, "fixed range TV"},
            {noBlock, vic(16, 148352), true, "no VCDB, fractional TV"},
            {noBlock, vic(95), true, "no VCDB, vendor VIC"},
            {qsOff, vic(1), false, "VIC 1"},
            {noBlock, qhd, false, "no VCDB, PC"},
            {dvi, vic(16), false, "DVI TV timing"},
        };
        for (const auto &c : cases)
            say(narrowRgb(c.sink.c, c.timing) == c.narrow, c.name);
    }
    wxga = {88750, 1440, 1488, 1520, 1600, 900, 903, 909, 926, 1, 0, 0, 0, 0};               // 59.90 Hz; the standard timing has 59.89 Hz
    { Screen s; s.dtd(vic(32, 74176)).cta({0x42, 32, 16, 0x65, HDMI}).read();
      say(s.has(1920, 1080, 23976) && s.has(1920, 1080, 24000) && s.has(1920, 1080, 60000), "23.976 and 24 Hz are both offered", &s); }
    { Screen s; s.dtd(vic(97, 593407)).cta({0x41, 97, 0x65, HDMI, 0x67, 0xd8, 0x5d, 0xc4, 1, 120, 0x80, 0}).read();
      say(s.has(3840, 2160, 59940) && s.has(3840, 2160, 60000) && !s.best, "59.94 and 60 Hz are both offered, the display's own first", &s); }
    { Screen s; s.dtd(wxga).standard(1440, 0, 60).cta({0x65, HDMI}).read();
      say(s.n == 1 && s.m[0].pclkKhz == 88750, "59.90 and 59.89 Hz are one rate: the display's own timing", &s); }
    for (bool ext : {false, true}) { Screen s; s.dtd(qhd).dtd(vic(16)); if (ext) s.cta({0x41, 95}); s.read();
      say(s.n == 1 && s.has(1920, 1080, 60000) && !s.c.hasHdmi, ext ? "DVI with an extension: nothing above 165 MHz" : "DVI: nothing above 165 MHz, the start mode is one that a single link carries", &s); }
    { Screen s; s.dtd(qhd).read();
      say(s.n == 1 && s.has(2560, 1440, 59951), "a display without the HDMI block that has only a faster mode: that one, not no picture at all", &s); }
    { Screen s; s.dtd(qhd).dtd(vic(16)).cta({0x65, HDMI}).read();
      say(s.n == 2 && s.m[s.best].hActive == 2560, "HDMI that does not say its limit: its own 241.5 MHz mode stays", &s); }
    { Screen s; s.dtd(qhd).dtd(vic(16)).cta({0x67, HDMI, 0, 33}).read();
      say(s.n == 1 && s.c.linkLimitKhz() == 165000, "HDMI that says 165 MHz", &s); }
    for (bool block : {false, true}) {                                                       // HDMI 2.1, 10.3.2 and 10.3.6: vendor block or data block 0x79
        Screen s; s.dtd(vic(16)); if (block) s.cta({0x41, 97, 0x67, HDMI, 0, 60, 0x67, 0xd8, 0x5d, 0xc4, 1, 120, 0x80, 5}); else s.cta({0x41, 97, 0x67, HDMI, 0, 60, 0xe7, 0x79, 0, 0, 1, 120, 0x80, 5});
        s.read(); say(s.has(3840, 2160, 60000) && s.c.scdc && s.c.maxTmdsKhz == 600000 && s.c.dc420 == 5, block ? "HDMI Forum vendor block: 600 MHz" : "HDMI Forum data block 0x79: 600 MHz", &s); }
    { Screen a, b; a.dtd(vic(16)).cta({0x44, 97, 0x90, 128, 193, 0x65, HDMI}).read(); b.dtd(vic(16)).cta({0x41, 16, 0x65, HDMI}).read();
      say(a.c.listedVics == (1ull << 32 | 1ull << 63) && !b.c.listedVics, "7 the VICs above 64 that a display lists"); }
    unsigned wrong = 0, tried = 0;                                                           // CTA-861: a VIC stands for both rates; there is no 49.95 Hz
    for (unsigned v = 1; v < 256; v++) { ModeTiming t = vic(uint8_t(v)), f = t; if (!t.pclkKhz) continue;
        const unsigned hz = (calcRefreshMilliHz(t.pclkKhz, t.hTotal, t.vTotal) + 500) / 1000; const bool two = hz % 6 == 0;
        f.pclkKhz = v == 2 || v == 3 ? 27027 : (t.pclkKhz * 1000 + 500) / 1001; if (v == 1) continue;   // 25.2 MHz is 60 Hz already
        const uint8_t a = matchCtaVic(t), b = matchCtaVic(f), want = v == 2 ? 3 : v == 17 ? 18 : uint8_t(v);
        tried++; if (a != want || b != (two ? want : 0)) { wrong++; printf("  VIC %u: %u at %u kHz, %u at %u kHz\n", v, a, t.pclkKhz, b, f.pclkKhz); } }
    say(tried > 20 && !wrong, "the display is told the VIC at 59.94, 29.97 and 23.976 Hz too");
#ifdef BASE_HDMI_MODE
    compareModes();
#endif
    return bad;
}

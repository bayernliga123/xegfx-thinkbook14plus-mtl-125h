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
int main() {
    ModeTiming qhd, wxga; standardTimingLookup(2560, 1440, 60, qhd);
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
    unsigned wrong = 0, tried = 0;                                                           // CTA-861: a VIC stands for both rates; there is no 49.95 Hz
    for (unsigned v = 1; v < 256; v++) { ModeTiming t = vic(uint8_t(v)), f = t; if (!t.pclkKhz) continue;
        const unsigned hz = (calcRefreshMilliHz(t.pclkKhz, t.hTotal, t.vTotal) + 500) / 1000; const bool two = hz % 6 == 0;
        f.pclkKhz = v == 2 || v == 3 ? 27027 : (t.pclkKhz * 1000 + 500) / 1001; if (v == 1) continue;   // 25.2 MHz is 60 Hz already
        const uint8_t a = matchCtaVic(t), b = matchCtaVic(f), want = v == 2 ? 3 : v == 17 ? 18 : uint8_t(v);
        tried++; if (a != want || b != (two ? want : 0)) { wrong++; printf("  VIC %u: %u at %u kHz, %u at %u kHz\n", v, a, t.pclkKhz, b, f.pclkKhz); } }
    say(tried > 20 && !wrong, "the display is told the VIC at 59.94, 29.97 and 23.976 Hz too");
    return bad;
}

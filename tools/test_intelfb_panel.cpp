// Offline test of PanelRate.hpp: panels with their EDID and DPCD, and a model of transcoder A whose M/N registers are
// taken only at a frame start after LINK_N was written.
#include "PanelRate.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>
using namespace XifbPanel;
static int checks;
#define CHECK(c) do { checks++; if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); exit(1); } } while (0)
using Bytes = std::vector<uint8_t>;

static Timing mk(uint32_t w, uint32_t h, uint32_t ht, uint32_t vt, uint32_t clk) {
    Timing t{}; t.clk = clk; t.ha = w; t.hss = w + 48; t.hse = w + 80; t.ht = ht; t.va = h; t.vss = h + 3; t.vse = h + 9; t.vt = vt; t.hpol = 1;
    CHECK(finish(t)); return t;
}
static Timing at(uint32_t w, uint32_t h, uint32_t hz) { return mk(w, h, w + 160, h + 72, (uint32_t)((uint64_t)(w + 160) * (h + 72) * hz / 10000 * 10000)); }
static void dtd(uint8_t *d, const Timing &t) {
    const uint32_t c = t.clk / 10000, hb = t.ht - t.ha, vb = t.vt - t.va, ho = t.hss - t.ha, hw = t.hse - t.hss, vo = t.vss - t.va, vw = t.vse - t.vss; CHECK(c < 65536);
    const uint8_t b[18] = {(uint8_t)c, (uint8_t)(c >> 8), (uint8_t)t.ha, (uint8_t)hb, (uint8_t)(t.ha >> 8 << 4 | hb >> 8), (uint8_t)t.va, (uint8_t)vb, (uint8_t)(t.va >> 8 << 4 | vb >> 8),
        (uint8_t)ho, (uint8_t)hw, (uint8_t)((vo & 15) << 4 | (vw & 15)), (uint8_t)(ho >> 8 << 6 | hw >> 8 << 4 | vo >> 4 << 2 | vw >> 4), 0, 0, 0, 0, 0, (uint8_t)(0x18 | t.hpol << 1 | t.vpol << 2)};
    memcpy(d, b, 18);
}
static void did(uint8_t *d, const Timing &t, uint32_t step) {
    const uint32_t c = t.clk / step - 1; auto w = [&](int o, uint32_t v) { d[o] = (uint8_t)v; d[o + 1] = (uint8_t)(v >> 8); };
    d[0] = (uint8_t)c; d[1] = (uint8_t)(c >> 8); d[2] = (uint8_t)(c >> 16); d[3] = 0;
    w(4, t.ha - 1); w(6, t.ht - t.ha - 1); w(8, (t.hss - t.ha - 1) | t.hpol << 15); w(10, t.hse - t.hss - 1);
    w(12, t.va - 1); w(14, t.vt - t.va - 1); w(16, (t.vss - t.va - 1) | t.vpol << 15); w(18, t.vse - t.vss - 1);
}
static void fix(uint8_t *b) { uint8_t c = 0; for (int i = 0; i < 127; i++) c = (uint8_t)(c + b[i]); b[127] = (uint8_t)-c; }
// base: timings in the base block; cta, disp: in extensions of their own
static Bytes edid(std::vector<Timing> base, std::vector<Timing> cta = {}, std::vector<Timing> disp = {}, uint32_t step = 10000) {
    Bytes e(128); static const uint8_t hdr[8] = {0, 255, 255, 255, 255, 255, 255, 0}; memcpy(&e[0], hdr, 8);
    e[8] = 0x12; e[9] = 0x34; e[10] = 1; e[16] = 5; e[17] = 33;
    for (size_t i = 0; i < base.size(); i++) dtd(&e[54 + 18 * i], base[i]);
    e[126] = (uint8_t)(!cta.empty() + !disp.empty());
    if (!cta.empty()) { Bytes x(128); x[0] = 2; x[1] = 3; x[2] = 4; for (size_t i = 0; i < cta.size(); i++) dtd(&x[4 + 18 * i], cta[i]); fix(&x[0]); e.insert(e.end(), x.begin(), x.end()); }
    if (!disp.empty()) {
        Bytes x(128); x[0] = 0x70; x[1] = step == 1000 ? 0x20 : 0x12; x[5] = 0x0c; x[7] = 2;                                  // another block first
        x[10] = step == 1000 ? 0x22 : 0x03; x[12] = (uint8_t)(20 * disp.size()); x[2] = (uint8_t)(8 + x[12]);
        for (size_t i = 0; i < disp.size(); i++) did(&x[13 + 20 * i], disp[i], step);
        fix(&x[0]); e.insert(e.end(), x.begin(), x.end());
    }
    fix(&e[0]); return e;
}

struct Sim {
    std::map<uint32_t, uint32_t> r; std::vector<uint32_t> w; uint8_t dpcd[0x800] = {};
    bool locked = false, ignoreFrame = false, cmtgLate = false, cmtgStuck = false, noMsaBit = false; uint32_t vaMode = 0, nextVt[2] = {}, lateVt = 0, cmtgVt = 0; int delayAt = -1; bool held = false; unsigned mixed = 0;
    double t = 0, frame = 0, clk = 0, nextClk = 0; uint32_t ht = 0, vt = 0; bool armed = false;
    bool ignoreMn = false, stall = false, blackAbove = false; double blackClk = 0; uint32_t jitterUs = 0; unsigned seed = 1;
    uint32_t stopAt = 0;                                                  // the picture stands still from the first write to this register on
    std::string log;
    Sim(const Timing &m, unsigned lanes, unsigned bpp, uint32_t link) {
        ht = m.ht; vt = cmtgVt = nextVt[0] = nextVt[1] = m.vt; clk = nextClk = m.clk; vaMode = m.va;
        r[0x60010] = (m.vt - 1) << 16;
        r[0x70008] = 0xc0000000;
        r[0x60000] = (m.ht - 1) << 16 | (m.ha - 1); r[0x60008] = (m.hse - 1) << 16 | (m.hss - 1);
        r[0x6000c] = (m.vt - 1) << 16 | (m.va - 1); r[0x60014] = (m.vse - 1) << 16 | (m.vss - 1);
        r[0x60400] = 0x8a000000 | (bpp == 24 ? 0u : bpp == 30 ? 1u : bpp == 18 ? 2u : 3u) << 20 | m.hpol << 16 | m.vpol << 17 | (lanes - 1) << 1;
        r[kDataN] = 0x800000; r[kLinkN] = 0x80000;
        r[kDataM] = 63u << 25 | (uint32_t)((unsigned __int128)m.clk * bpp * 0x800000 / ((uint64_t)link * 8000 * lanes)); r[kLinkM] = (uint32_t)((unsigned __int128)m.clk * 0x80000 / (link * 1000ull));
        r[kLineTime] = lineTime(m); r[kValFreq] = link; r[kCdclk] = (652800 - 1000) / 500;
        r[0x7027c] = 0x07df0000; for (int i = 0; i < 6; i++) r[0x70240 + 4 * i] = kOn | (uint32_t)(2 + 4 * i) << 14 | (uint32_t)(20 + 380 * i); r[0x7019c] = 0x1000000;
        r[XifbEdp::kAuxCtl] = 1u << 18 | 1u << 19;
        dpcd[0] = 0x14; dpcd[1] = 0x14; dpcd[2] = 0xc4; dpcd[0x101] = (uint8_t)lanes; dpcd[0x202] = dpcd[0x203] = 0x77; dpcd[0x204] = 1;
    }
    void run(double us) {
        t += us; if (stall) return;
        while (us > 0) {
            const double per = (double)ht * vt / clk * 1e6, left = (1 - (frame - (uint64_t)frame)) * per;
            if (us < left) { frame += us / per; return; }
            us -= left; frame = (double)((uint64_t)frame + 1); if (armed) { clk = nextClk; armed = false; }
            if (secondary()) for (uint32_t o : {0x0cu, 0x424u, 0x434u, 0x438u}) if (r[0x60000 + o] >> (o == 0xc ? 16 : 0) != r[0x60438]  || r[0x6f000 + o] != r[0x60000 + o]) { mixed++; break; }
            // The end of the frame: the timing generators take their new lengths. With a CMTG that leads, its length counts.
            if (!ignoreFrame) {
                const uint32_t was = cmtgVt;
                vt = nextVt[0];
                if (!cmtgStuck) { cmtgVt = cmtgLate ? lateVt ? lateVt : was : nextVt[1]; lateVt = nextVt[1]; }
                if (secondary()) vt = cmtgVt;
            }
        }
    }
    bool secondary() { return r[0x60404] & 8; }
    // the state the firmware leaves on this laptop: the CMTG leads, both VRR timing generators run at a fixed rate
    void firmwareState() {
        r[0x6fa88] = 0x80800000; r[0x60404] = 8;
        for (uint32_t o : {0x424u, 0x434u, 0x438u}) r[0x60000 + o] = vt - 1;
        r[0x60420] = 0xa0000047;
        for (uint32_t o : {0x00u, 0x04u, 0x08u, 0x0cu, 0x10u, 0x14u, 0x40u, 0x44u, 0x420u, 0x424u, 0x434u, 0x438u}) r[0x6f000 + o] = r[0x60000 + o];
    }
    void linuxState() { r[0x6fa88] = 0x80800000; r[0x60420] = 0x2000002b; for (uint32_t o : {0x424u, 0x434u, 0x438u}) r[0x60000 + o] = vt - 1; }
    void lock() { CHECK(!locked); locked = true; }
    void unlock() { CHECK(locked); locked = false; }
    uint32_t line() { return (uint32_t)((frame - (uint64_t)frame) * vt); }
    uint32_t rd(uint32_t o) { run(0.5); return o == kFrames ? (uint32_t)frame + 0xfffffff0u : o == kLine ? line() | kOn : r[o]; }           // the counter wraps soon
    void wr(uint32_t o, uint32_t v) {
        w.push_back(o); r[o] = v; if (stopAt && o == stopAt) stall = true;
        for (uint32_t g : {0x60000u, 0x6f000u}) if ((o >= g && o < g + 0x20) || (o >= g + 0x420 && o < g + 0x440)) {
            CHECK((locked && line() > vaMode / 16 && line() < vaMode * 3 / 4) || stall || held);                        // far from where the hardware takes it
            if (o >= g + 0x420) CHECK(r[g + 0x434] <= r[g + 0x438] && r[g + 0x438] <= r[g + 0x424]);             // VMIN, FLIPLINE, VMAX
            nextVt[g == 0x6f000] = r[g + 0x420] & kOn ? r[g + 0x438] + 1 : (r[g + 0xc] >> 16) + 1;
            if (delayAt >= 0 && !delayAt--) { held = true; run(5000); }                                                                // the firmware holds all threads
        }
        if (o == kLinkN && !ignoreMn) {
            const double link = r[kValFreq] * 1000., c = (r[kLinkM] & 0xffffff) / (double)v * link;
            const unsigned lanes = ((r[0x60400] >> 1) & 7) + 1, bpc = (r[0x60400] >> 20) & 7, bpp = bpc == 0 ? 24 : bpc == 1 ? 30 : bpc == 2 ? 18 : 36;
            const double d = (r[kDataM] & 0xffffff) / (double)r[kDataN] * link * 8 * lanes / bpp;
            CHECK(d / c > 0.9999 && d / c < 1.0001 && r[kDataM] >> 25 == 63);                                        // both ratios ask for the same clock
            nextClk = c; armed = true;
            if (blackAbove) dpcd[0x202] = dpcd[0x203] = c > blackClk ? 0 : 0x77;
        }
        if (o == XifbEdp::kAuxCtl && (v & kOn)) {
            const uint32_t d = r[XifbEdp::kAuxData]; const unsigned n = (d & 0xff) + 1, a = d >> 8 & 0xfffff; CHECK(((d >> 28 == 9 && n <= 16) || (d >> 28 == 8 && n == 1 && a == 0x107 && (v >> 20 & 31) == 5)) && !locked);
            if (d >> 28 == 8) { const uint8_t nv = (uint8_t)(r[XifbEdp::kAuxData + 4] >> 24); w.push_back(0x107); if (!noMsaBit) dpcd[a] = nv; r[XifbEdp::kAuxData] = 0; r[o] = 1u << 18 | 1u << 19 | 1u << 20; return; }
            uint8_t m[20] = {}; for (unsigned i = 0; i < n; i++) m[1 + i] = a + i < sizeof dpcd ? dpcd[a + i] : 0;
            for (int i = 0; i < 20; i += 4) r[XifbEdp::kAuxData + i] = (uint32_t)m[i] << 24 | m[i + 1] << 16 | m[i + 2] << 8 | m[i + 3];
            r[o] = 1u << 18 | 1u << 19 | (n + 1) << 20;
        }
    }
    void us(uint32_t n) { CHECK(!locked); run(n + (jitterUs && !(rand_r(&seed) % 400) ? jitterUs : 0)); }
    void ms(uint32_t n) { CHECK(!locked); run(n * 1000. + (rand_r(&seed) % 3000)); }
    uint64_t ns() { return (uint64_t)(t * 1000); }
    double hz() const { return clk / ((double)ht * vt); }
    std::vector<uint32_t> mnWrites() { std::vector<uint32_t> o; for (uint32_t x : w) if (x >= 0x60000 && x < 0x60100) o.push_back(x); return o; }
};

static uint32_t enough(uint64_t clk, unsigned lanes, unsigned bpp) {
    for (uint32_t l : {162000u, 216000u, 243000u, 270000u, 324000u, 432000u, 540000u, 675000u, 810000u}) if (clk * bpp < (uint64_t)l * 8000 * lanes) return l;
    return 0;
}

// The M/N way alone, as for a panel without a variable range
static const Allow kMn = {false, true, false, 0, 0};
static uint32_t reachable(const Timing *r, unsigned n, const Hw &h, unsigned now) { return reachable(r, n, h, kMn, now); }
static Sw change(Sim &s, const Timing &t, unsigned lanes, uint32_t *wm) { return change(s, Way{How::Mn, t}, lanes, wm); }

// One change of the whole kind: read, choose the way, change; what the hardware sends afterwards must be what was promised.
static Sw go(Sim &s, const Timing *r, unsigned n, unsigned i, const Allow &a, How want) {
    Hw h; readHw(s, h); const Way w = wayTo(r, n, i, h, a, runningRate(r, n, h, 0)); CHECK(w.how == want); s.w.clear();
    const Sw x = change(s, w, ((s.r[0x60400] >> 1) & 7) + 1, nullptr); if (x != Sw::Ok) return x;
    readHw(s, h); CHECK(!h.why && h.t.vt == w.t.vt && h.t.vss == w.t.vss && h.t.vse == w.t.vse && near(h.t.clk, w.t.clk, 10) && near((uint64_t)(s.hz() * 65536), hz16(w.t), 10) && runningRate(r, n, h, 0) == i);
    return x;
}
static void range(Bytes &e, int slot, unsigned lo, unsigned hi, uint8_t flags = 1) {
    uint8_t *d = &e[54 + 18 * slot]; memset(d, 0, 18); e[19] = 4; d[3] = 0xfd; d[4] = (uint8_t)((lo > 255 ? 1 : 0) | (hi > 255 ? 2 : 0));
    d[5] = (uint8_t)(lo > 255 ? lo - 255 : lo); d[6] = (uint8_t)(hi > 255 ? hi - 255 : hi); d[10] = flags; fix(&e[0]);
}
static void stretchTests() {
    using V = std::vector<uint32_t>;
    // This laptop. The registers Linux wrote on 2026-12-28 (rate/up, rate/down) come out to the last bit, both ways.
    {
        const Timing a = mk(2560, 1600, 2720, 1672, 272880000), b = mk(2560, 1600, 2720, 1672, 409310000);
        Bytes e = edid({a, b}); range(e, 2, 40, 90); Timing r[kMaxRates]; const unsigned n = edidRates(&e[0], 128, 2560, 1600, r); Caps c = {}; c.ownTiming = true;
        Allow al = allow(&e[0], 128, c, Drrs::Seamless, true); CHECK(n == 2 && al.variable && al.seamless && !al.cmtg && al.minHz == 40 && al.maxHz == 90);
        const V regs = {0x60000, 0x60004, 0x60008, 0x6000c, 0x60010, 0x60014, 0x60030, 0x60034, 0x60040, 0x60044, 0x60400, 0x60420, 0x60424, 0x60434, 0x60438, 0x45270};
        const V up = {0x0a9f09ff, 0x0a9f09ff, 0x0a4f0a2f, 0x0687063f, 0x06870000, 0x06480642, 0x7e71b27f, 0x800000, 0x7946e, 0x80000, 0x8a110006, 0x2000002b, 0x687, 0x687, 0x687, 0x36};
        V down = up; down[3] = 0x09cb063f; down[4] = 0x09cb0000; down[5] = 0x098c0986; down[12] = down[13] = down[14] = 0x9cb;
        auto put = [&](Sim &s, const V &v) { for (size_t k = 0; k < regs.size(); k++) s.r[regs[k]] = v[k]; };
        auto is = [&](Sim &s, const V &v) { for (size_t k = 0; k < regs.size(); k++) if (s.r[regs[k]] != v[k]) { printf("%#x: %#x, recorded %#x\n", regs[k], s.r[regs[k]], v[k]); return false; } return true; };
        Sim s(b, 4, 30, 432000); s.linuxState(); put(s, up); s.dpcd[0x107] = 0x80;
        CHECK(go(s, r, n, 0, al, How::Stretch) == Sw::Ok && is(s, down)); for (uint32_t o : s.w) CHECK(o >= 0x60000 && o < 0x60440 ? o != 0x60400 : o == XifbEdp::kAuxCtl || o == XifbEdp::kAuxData);
        Hw h; readHw(s, h); CHECK(reachable(r, n, h, al, 0) == 3 && fastest(r, n, 3) == 1);
        const Way w = wayTo(r, n, 0, h, al, 0); CHECK(w.how == How::Stay && w.t.vt == 2508 && w.t.clk == 409310000 && w.t.mHz == 60000 && periodNs(w.t) == 16666487);
        CHECK(go(s, r, n, 1, al, How::Stretch) == Sw::Ok && is(s, up));
        // A panel without the range, or with a VBT, DPCD or EDID that says no: the pixel clock, as before.
        for (int k = 0; k < 5; k++) {
            Bytes x = e; Caps cc = c; if (k == 0) cc.ownTiming = false; if (k == 2) range(x, 2, 85, 90); if (k == 3) range(x, 2, 40, 90, 0); if (k == 4) range(x, 2, 61, 90);
            const Allow no = allow(&x[0], 128, cc, Drrs::Seamless, k != 1); CHECK(no.variable == (k == 4)); Sim q(b, 4, 24, 432000); Hw g; readHw(q, g); CHECK(wayTo(r, n, 0, g, no, 1).how == How::Mn);
            const Allow none = allow(&x[0], 128, cc, Drrs::Static, k != 1); CHECK(reachable(r, n, g, none, 1) == 2);
        }
        // The firmware's state: the CMTG leads. Without a confirmed trial one rate and not one write.
        for (bool late : {false, true}) {
            Sim f(b, 4, 24, 432000); f.firmwareState(); f.cmtgLate = late; readHw(f, h); CHECK(!h.why && h.cmtg && h.vrr && reachable(r, n, h, al, 1) == 2 && wayTo(r, n, 0, h, al, 1).how == How::None);
            f.w.clear(); CHECK(XifbPanel::change(f, wayTo(r, n, 0, h, al, 1), 4, nullptr) == Sw::Refused && XifbPanel::change(f, Way{How::Stretch, w.t}, 4, nullptr) == Sw::Refused && XifbPanel::change(f, Way{How::Mn, r[0]}, 4, nullptr) == Sw::Refused && f.w.empty());
            Allow tr = al; tr.cmtg = true; const auto was = f.r;
            CHECK(go(f, r, n, 0, tr, How::StretchCmtg) == Sw::Ok && f.dpcd[0x107] == 0x80);
            for (uint32_t o : {0x00u, 0x08u, 0x0cu, 0x10u, 0x14u, 0x420u, 0x424u, 0x434u, 0x438u}) CHECK(f.r[0x60000 + o] == f.r[0x6f000 + o]);
            CHECK(f.r[0x6f00c] == 0x09cb063f && f.r[0x6f014] == 0x098c0986 && f.r[0x6f424] == 0x9cb && f.r[0x60420] == 0xa0000047 && f.r[0x60040] == was.at(0x60040));
            CHECK(go(f, r, n, 1, tr, How::StretchCmtg) == Sw::Ok); for (auto &x : was) if (x.first < 0x64000 || x.first > 0x64030) if (f.r[x.first] != x.second) { printf("%#x\n", x.first); CHECK(false); }
            // The CMTG keeps its old length: noticed, everything back.
            f.cmtgStuck = true; readHw(f, h); CHECK(XifbPanel::change(f, wayTo(r, n, 0, h, tr, 1), 4, nullptr) == Sw::Reverted && f.r[0x6f00c] == 0x0687063f && f.r[0x60438] == 0x687);
        }
        unsigned delayed = 0;
        // The firmware holds the machine for 5 ms after any one of the writes: still within the same picture, both ways.
        for (int k = 0; k < 12; k++) for (unsigned to : {0u, 1u}) for (int phase = 0; phase < 40; phase++) {
            Sim f(b, 4, 24, 432000); f.firmwareState(); Allow tr = al; tr.cmtg = true; if (to) CHECK(go(f, r, n, 0, tr, How::StretchCmtg) == Sw::Ok);
            f.jitterUs = 5200; f.seed = 1 + phase; f.delayAt = k; const Sw x = go(f, r, n, to, tr, How::StretchCmtg); if (x == Sw::Refused) { CHECK(!f.held); continue; } CHECK(f.held); delayed++; if (f.mixed) printf("mixed: write %d, to rate %u, start %d, %u frame(s)\n", k, to, phase, f.mixed); CHECK(!f.mixed);
        }
        CHECK(delayed > 300);
        // The end of a trial while the panel reports no link, or the frame counter is not what the registers say, or the two
        // blocks no longer agree: the old registers go back to the last bit, and stay.
        for (int k = 0; k < 4; k++) {
            Sim f(b, 4, 24, 432000); f.firmwareState(); Allow tr = al; tr.cmtg = true; readHw(f, h); const Hw old = h; const auto was = f.r; CHECK(go(f, r, n, 0, tr, How::StretchCmtg) == Sw::Ok);
            if (k == 0) f.dpcd[0x202] = f.dpcd[0x203] = f.dpcd[0x204] = 0; if (k == 1) f.ignoreFrame = true, f.vt = 1900; if (k == 2) f.r[0x6f438] = 0x687; if (k == 3) f.stall = true;
            const Sw x = goHome(f, old, true); CHECK(x == (k == 0 || k == 2 ? Sw::Ok : Sw::Stuck));
            for (uint32_t g : {0x60000u, 0x6f000u}) for (uint32_t o : {0x00u, 0x08u, 0x0cu, 0x10u, 0x14u, 0x420u, 0x424u, 0x434u, 0x438u}) CHECK(f.r[g + o] == was.at(g + o));
        }
        { Sim f(b, 4, 24, 432000); f.firmwareState(); readHw(f, h); const Hw old = h; f.r[0x70008] = ~0u; f.w.clear(); CHECK(goHome(f, old, true) == Sw::Stuck && f.w.empty()); }
        { Sim f(b, 4, 24, 432000); readHw(f, h); const Hw old = h; const auto was = f.r; CHECK(go(f, r, n, 0, kMn, How::Mn) == Sw::Ok); f.dpcd[0x202] = 0; CHECK(goHome(f, old, false) == Sw::Ok); for (uint32_t o : {kDataM, kDataN, kLinkM, kLinkN, kLineTime}) CHECK(f.r[o] == was.at(o)); }
        // A CMTG that is not a copy of the transcoder, is off, or runs without the VRR timing generator
        struct { uint32_t reg, v; } odd[] = {{0x6fa88, 0}, {0x6f00c, 0x09cb063f}, {0x6f438, 0x600}, {0x6f000, 0}, {0x60420, 0x20000047}, {0x60424, 0x9cb}, {0x60434, 0x600}, {0x6f420, 0}};
        for (auto &x : odd) { Sim f(b, 4, 24, 432000); f.firmwareState(); Allow tr = al; tr.cmtg = true; f.r[x.reg] = x.v; readHw(f, h); CHECK(h.why && wayTo(r, n, 0, h, tr, 1).how == How::None && reachable(r, n, h, tr, 1) == 2); }
        // The panel's bit: written once, given back when the change fails; a panel that does not take it is left alone.
        { Sim f(b, 4, 24, 432000); f.linuxState(); f.dpcd[0x107] = 0x10; CHECK(go(f, r, n, 0, al, How::Stretch) == Sw::Ok && f.dpcd[0x107] == 0x90); }
        { Sim f(b, 4, 24, 432000); f.linuxState(); f.noMsaBit = true; CHECK(go(f, r, n, 0, al, How::Stretch) == Sw::Refused && f.mnWrites().empty()); }
        { Sim f(b, 4, 24, 432000); f.linuxState(); f.ignoreFrame = true; const auto was = f.r; CHECK(go(f, r, n, 0, al, How::Stretch) == Sw::Reverted && f.dpcd[0x107] == 0); for (uint32_t o : regs) CHECK(f.r[o] == (was.count(o) ? was.at(o) : 0)); }
        { Sim f(b, 4, 24, 432000); f.linuxState(); f.stall = true; CHECK(go(f, r, n, 0, al, How::Stretch) == Sw::Refused && f.mnWrites().empty()); }
        // The firmware's 60 Hz on a link that carries more: up by the pixel clock, from then on by blank lines.
        { Sim f(a, 4, 24, 432000); CHECK(go(f, r, n, 1, al, How::Mn) == Sw::Ok && go(f, r, n, 0, al, How::Stretch) == Sw::Ok && go(f, r, n, 1, al, How::Stretch) == Sw::Ok); }
        // The same on a link that does not: one rate.
        { Sim f(a, 4, 24, 216000); readHw(f, h); CHECK(reachable(r, n, h, al, 0) == 1); }
    }
    // Other panels, with the slow rates as an own pixel clock and as an own frame length, in all three states.
    unsigned sets = 0;
    for (auto sz : {std::pair<uint32_t, uint32_t>{1920, 1080}, {2560, 1600}, {2880, 1800}}) for (V hz : {V{60, 120}, V{60, 165}, V{48, 60, 144}, V{60, 120, 240}, V{50, 90}})
        for (bool lines : {false, true}) for (int state : {0, 1, 2}) {
            const Timing top = at(sz.first, sz.second, hz.back()); std::vector<Timing> ts;
            for (uint32_t f : hz) { Timing t = at(sz.first, sz.second, f); if (lines && f != hz.back()) { t = top; t.vt = (uint32_t)((uint64_t)top.clk / top.ht / f); CHECK(finish(t)); } ts.push_back(t); }
            const uint32_t link = enough(top.clk, 4, 24); if (!link) continue;
            Bytes e = edid({}, {}, ts, 1000); range(e, 1, 40, hz.back()); Timing r[kMaxRates]; const unsigned n = edidRates(&e[0], (unsigned)e.size(), sz.first, sz.second, r); CHECK(n == hz.size()); sets++;
            Caps c = {}; c.ownTiming = true; Allow al = allow(&e[0], (unsigned)e.size(), c, Drrs::None, true); al.cmtg = state == 2;
            Sim s(top, 4, 24, link); s.jitterUs = 300; s.seed = sets; if (state == 1) s.linuxState(); if (state == 2) s.firmwareState();
            for (unsigned x = 0; x < n; x++) for (unsigned y = 0; y < n; y++) { if (x != y) for (unsigned t : {x, y}) { Hw h; readHw(s, h); CHECK(reachable(r, n, h, al, runningRate(r, n, h, 0)) == (1u << n) - 1);
                if (runningRate(r, n, h, 0) != t) CHECK(go(s, r, n, t, al, state == 2 ? How::StretchCmtg : How::Stretch) == Sw::Ok); } }
        }
    CHECK(sets == 78);                                                                  // two sizes at 240 Hz need more than any link carries
    // 59.94 beside 60: the nearest one is meant
    { Timing p = at(1920, 1080, 120), q = p, z = p; q.vt = 2304; CHECK(finish(q)); z.vt = 2306; CHECK(finish(z)); const Timing r[3] = {p, q, z}; Sim s(z, 4, 24, 540000); Hw h; readHw(s, h); CHECK(runningRate(r, 3, h, 0) == 2 && runningRate(r, 3, h, 60u << 16) == 2 && runningRate(r, 3, h, 90u << 16) == kMaxRates); }
    // the range descriptor above 255 Hz, and a broken one
    { Bytes e = edid({at(1920, 1080, 60)}); uint32_t lo, hi; range(e, 3, 48, 360); CHECK(edidRange(&e[0], 128, lo, hi) && lo == 48 && hi == 360); range(e, 3, 100, 50); CHECK(!edidRange(&e[0], 128, lo, hi)); }
    printf("stretch: %u panels\n", sets);
}

int main() {
    stretchTests();
    // This laptop: what its registers held on 2026-12-28 must come out to the last digit.
    {
        Timing a = mk(2560, 1600, 2720, 1672, 272880000), b = mk(2560, 1600, 2720, 1672, 409310000); a.vpol = b.vpol = 0;
        Sim s(b, 4, 24, 432000); s.r[kDataM] = 0x7e5af530; s.r[kLinkM] = 0x7946e; s.r[kCdclk] = 0x380264;
        Hw h; readHw(s, h); CHECK(!h.why && h.lanes == 4 && h.bpp == 24 && near(h.t.clk, 409310000, 1) && h.cdclkKHz == 307000);
        CHECK(dataM(h, 409310000) == 0x7e5af530 && linkM(h, 409310000) == 0x7946e && lineTime(b) == 53);
        const Bytes e = edid({a, b}); Timing r[kMaxRates]; const unsigned n = edidRates(&e[0], 128, 2560, 1600, r);
        CHECK(n == 2 && sameFrame(r[0], r[1]) && r[1].clk == 409310000 && r[0].mHz == 60002 && r[1].mHz == 90000 && hz16(r[1]) == 0x5a003f && periodNs(r[1]) == 11110991);
        const uint32_t m = reachable(r, n, h, runningRate(r, n, h, 90u << 16)); CHECK(m == 3 && fastest(r, n, m) == 1);
        CHECK(idOf(1, 1, 100, 101) == 100 && idOf(0, 1, 100, 101) == 101 && rateOf(100, m, 1, 100, 101) == 1 && rateOf(101, m, 1, 100, 101) == 0);
        for (int32_t id : {102, 103, 109, 99, 0, -1, (int32_t)0x80001000}) CHECK(rateOf(id, m, 1, 100, 101) == kMaxRates);
        CHECK(change(s, r[0], 4, nullptr) == Sw::Ok && s.hz() > 59.9 && s.hz() < 60.1 && s.r[kLineTime] == 80);
        CHECK((s.mnWrites() == std::vector<uint32_t>{kDataM, kDataN, kLinkM, kLinkN}));
        CHECK(change(s, r[1], 4, nullptr) == Sw::Ok && s.r[kDataM] == 0x7e5af530 && s.r[kLinkM] == 0x7946e && s.r[kLineTime] == 53 && s.hz() > 89.9);
        // The firmware's own mode when it starts the lowest link that carries 60 Hz: one rate, nothing is written.
        for (uint32_t link : {216000u, 270000u}) {
            Sim f(a, 4, 24, link); Hw g; readHw(f, g); const unsigned now = runningRate(r, n, g, 60u << 16);
            CHECK(!g.why && now == 0 && reachable(r, n, g, now) == 1 && change(f, r[1], 4, nullptr) == Sw::Refused && f.mnWrites().empty());
        }
        // and when it leaves a link that is fast enough: watermarks grow before the clock does
        { Sim f(a, 4, 24, 432000); uint32_t wm = a.clk; const uint32_t was = f.r[0x70240], big = f.r[0x70254]; CHECK(change(f, r[1], 4, &wm) == Sw::Ok && wm == b.clk && f.hz() > 89.9);
          CHECK((f.r[0x70240] & 0xfff) == 30 && (f.r[0x70240] >> 14 & 0x1fff) == 3 && was != f.r[0x70240] && (big & kOn) && !(f.r[0x70254] & kOn));       // a level that no longer fits goes off
          CHECK(change(f, r[0], 4, &wm) == Sw::Ok && wm == b.clk && (f.r[0x70240] & 0xfff) == 30); }
        { Sim f(a, 4, 24, 432000); uint32_t wm = a.clk; f.r[0x7027c] = 0x00100000; CHECK(change(f, r[1], 4, &wm) == Sw::Refused && f.mnWrites().empty() && wm == a.clk); }
    }
    // Panels of 60 to 240 Hz, 1 to 4 lanes, three colour depths: every rate reaches every other one, and back.
    unsigned sets = 0;
    for (auto sz : {std::pair<uint32_t, uint32_t>{1920, 1080}, {1920, 1200}, {2560, 1600}, {2880, 1800}, {3840, 2400}})
        for (std::vector<uint32_t> hz : {std::vector<uint32_t>{60, 90}, {48, 60, 120}, {60, 144}, {60, 165}, {60, 120, 240}, {40, 60, 165, 240}})
            for (unsigned lanes : {1u, 2u, 4u}) for (unsigned bpp : {18u, 24u, 30u}) {
                std::vector<Timing> ts; for (uint32_t f : hz) ts.push_back(at(sz.first, sz.second, f));
                const uint32_t link = enough(ts.back().clk, lanes, bpp); if (!link || ts.back().clk > 1300000000u) continue;
                const Bytes e = edid({}, {}, ts, 1000); Timing r[kMaxRates]; const unsigned n = edidRates(&e[0], (unsigned)e.size(), sz.first, sz.second, r);
                CHECK(n == hz.size()); sets++;
                for (unsigned from = 0; from < n; from++) for (unsigned to = 0; to < n; to++) {
                    Sim s(r[from], lanes, bpp, link); s.seed = sets * 31 + from * 7 + to; s.jitterUs = 300; Hw h; readHw(s, h);
                    const unsigned now = runningRate(r, n, h, hz[from] << 16); CHECK(now == from && reachable(r, n, h, now) == (1u << n) - 1 && fastest(r, n, (1u << n) - 1) == n - 1);
                    uint32_t wm = r[from].clk; if (from == to) continue;
                    CHECK(change(s, r[to], lanes, &wm) == Sw::Ok && near((uint64_t)(s.hz() * 65536), hz16(r[to]), 2)); CHECK(s.t < 400000);
                }
                // A link that just carries the slowest rate offers that one, or those that still fit; never the fastest.
                const uint32_t low = enough(r[0].clk, lanes, bpp); if (low == link) continue;
                Sim s(r[0], lanes, bpp, low); Hw h; readHw(s, h); const uint32_t m = reachable(r, n, h, 0);
                CHECK((m & 1) && !(m >> (n - 1) & 1)); for (unsigned i = 0; i < n; i++) CHECK((m >> i & 1) == ((uint64_t)r[i].clk * bpp < (uint64_t)low * 8000 * lanes));
            }
    printf("M/N: %u panels\n", sets); CHECK(sets == 107);                                       // the others need more than any link carries
    // Where the timings stand, and EDIDs that are broken.
    {
        const Timing a = at(1920, 1200, 60), b = at(1920, 1200, 120), c = at(1920, 1200, 165), o = at(1280, 800, 60); Timing r[kMaxRates];
        Bytes e = edid({a}, {b}, {c}); CHECK(e.size() == 384 && edidGoodLen(&e[0], 384) == 384 && edidRates(&e[0], 384, 1920, 1200, r) == 3 && r[2].clk == c.clk);
        CHECK(edidRates(&e[0], 256, 1920, 1200, r) == 2 && edidRates(&e[0], 128, 1920, 1200, r) == 1);
        e[200] ^= 1; CHECK(edidGoodLen(&e[0], 384) == 128 && edidRates(&e[0], 384, 1920, 1200, r) == 1 && r[0].clk == a.clk);        // a bad extension leaves the base block
        e[60] ^= 1; CHECK(!edidGoodLen(&e[0], 384) && !edidRates(&e[0], 384, 1920, 1200, r));
        e = edid({}, {a, b}); CHECK(edidRates(&e[0], 256, 1920, 1200, r) == 2); e = edid({}, {}, {a, b}); CHECK(edidRates(&e[0], 256, 1920, 1200, r) == 2 && r[1].mHz == b.mHz);
        e = edid({a, o, a, b}); CHECK(edidRates(&e[0], 128, 1920, 1200, r) == 2 && r[1].clk == b.clk);                               // other sizes and repeats are left out
        Bytes i = edid({a}); i[54 + 17] |= 0x80; fix(&i[0]); CHECK(!edidRates(&i[0], 128, 1920, 1200, r));                           // interlaced
        CHECK(!edidGoodLen(&e[0], 127));
        unsigned seed = 7; for (int k = 0; k < 200000; k++) { Bytes x = edid({a}, {b}, {c}); for (int q = 0; q < 12; q++) x[128 + (unsigned)rand_r(&seed) % 256] = (uint8_t)rand_r(&seed); fix(&x[128]); fix(&x[256]); const unsigned n = edidRates(&x[0], 384, 1920, 1200, r); CHECK(n >= 1 && n <= kMaxRates); }
        // one rate; a second one with other totals needs a full start of the link and is not offered
        Timing d = mk(1920, 1200, 2200, 1250, 330000000); e = edid({a, d}); const unsigned n = edidRates(&e[0], 128, 1920, 1200, r);
        Sim s(a, 4, 24, 540000); Hw h; readHw(s, h); CHECK(n == 2 && reachable(r, n, h, 0) == 1 && change(s, d, 4, nullptr) == Sw::Refused && s.mnWrites().empty());
        CHECK(reachable(r, 1, h, 0) == 1 && reachable(r, n, h, kMaxRates) == 0 && fastest(r, n, 0) == kMaxRates);
        CHECK(runningRate(r, n, h, 75u << 16) == kMaxRates && runningRate(r, n, h, 0) == 0);                                        // runs a rate the EDID does not have
    }
    // The hardware does not follow, the panel loses the link, the pipe stands still, or it runs in a way this code does not know.
    {
        const Timing a = at(2560, 1600, 60), b = at(2560, 1600, 120); const uint32_t link = enough(b.clk, 4, 24);
        { Sim s(a, 4, 24, link); const auto was = s.r; s.ignoreMn = true; CHECK(change(s, b, 4, nullptr) == Sw::Reverted); for (uint32_t o : {kDataM, kDataN, kLinkM, kLinkN, kLineTime}) CHECK(s.r[o] == was.at(o)); CHECK(s.t < 1500000); }
        { Sim s(a, 4, 24, link); s.ignoreMn = true; s.dpcd[0x202] = 0; CHECK(change(s, b, 4, nullptr) == Sw::Stuck); }                     // the old rate counts, but the panel has no link
        { Sim s(a, 4, 24, link); s.blackAbove = true; s.blackClk = 1.1 * a.clk; CHECK(change(s, b, 4, nullptr) == Sw::Reverted && s.hz() < 60.1); }
        { Sim s(a, 4, 24, link); s.dpcd[0x202] = 0; CHECK(change(s, b, 0, nullptr) == Sw::Ok); }                                     // a panel whose status never was good is not asked
        { Sim s(a, 4, 24, link); s.stall = true; CHECK(change(s, b, 4, nullptr) == Sw::Refused && s.mnWrites().empty()); }
        struct { uint32_t reg, v; } bad[] = {{0x70008, 0}, {0x70008, ~0u}, {0x78004, kOn}, {0x60404, 8}, {0x60400, 0x88000006}, {0x60400, 0x8a010002}, {0x60400, 0x8a110006}, {kValFreq, 0}, {kLinkN, 0}, {kLinkM, 0x1000}, {kCdclk, 0}, {0x60000, 0x0a9f0aff}};
        for (auto &x : bad) { Sim s(a, 4, 24, link); s.r[x.reg] = x.v; s.w.clear(); CHECK(change(s, b, 4, nullptr) == Sw::Refused && s.w.empty()); }
    }
    // DPCD of this laptop's panel, and panels without a table
    {
        const Timing b = mk(2560, 1600, 2720, 1672, 409310000); Sim s(b, 4, 24, 432000); Caps c;
        const uint8_t cap[32] = {0x14, 0x14, 0xc4, 0xc1, 0, 0, 1, 0xc0, 2, 0, 2, 0, 0, 0x0b, 0x80, 0, 0xa4, 0x1f, 0x30, 0x2a, 0x76, 0x2f, 0xbc, 0x34, 0x48, 0x3f, 0xd4, 0x49, 0x60, 0x54, 0x78, 0x69};
        memcpy(s.dpcd, cap, 32); s.dpcd[0x700] = 4; CHECK(readCaps(s, c) && c.edpRev == 4 && c.maxLanes == 4 && c.nRates == 8 && c.kHz[0] == 162000 && c.kHz[6] == 432000 && c.kHz[7] == 540000);
        CHECK(linkFor(c, 409310000, 4, 24) == 324000 && linkFor(c, 409310000, 4, 30) == 432000 && linkFor(c, 272880000, 4, 24) == 216000 && linkFor(c, 272880000, 4, 30) == 270000 && !linkFor(c, 409310000, 1, 24));
        memset(s.dpcd + 16, 0, 16); CHECK(readCaps(s, c) && c.nRates == 3 && c.kHz[2] == 540000); s.dpcd[1] = 0; CHECK(readCaps(s, c) && c.nRates == 0 && !linkFor(c, 1000000, 4, 24));
    }
    // VBT
    {
        auto vbt = [](unsigned ver, uint8_t type, uint32_t bits, bool on, bool power) {
            Bytes v(48); memcpy(&v[0], "$VBT X", 6); v[28] = 48; Bytes b(22); b[16] = (uint8_t)ver; b[17] = (uint8_t)(ver >> 8); b[18] = 22;
            auto add = [&](uint8_t id, Bytes d) { b.push_back(id); b.push_back((uint8_t)d.size()); b.push_back((uint8_t)(d.size() >> 8)); b.insert(b.end(), d.begin(), d.end()); };
            { Bytes m(40); m[0] = 3; b.push_back(53); b.push_back(0); b.push_back(0); m[1] = 40; b.insert(b.end(), m.begin(), m.end()); }      // MIPI block with the wide length
            Bytes ids(16 * 20), ptr(1 + 16 * 9 + 3); const size_t base = b.size() + 3; for (int i = 0; i < 16; i++) { ids[20 * i] = (uint8_t)(i + 1); const size_t o = base + 20 * i; ptr[1 + 9 * i + 6] = (uint8_t)o; ptr[1 + 9 * i + 7] = (uint8_t)(o >> 8); }
            const uint8_t me[8] = {0x12, 0x34, 1, 0, 0, 0, 0, 0}; memcpy(&ids[20 * 5], me, 8); add(42, ids); add(41, ptr);
            Bytes o(24); o[0] = type; for (int i = 0; i < 4; i++) o[16 + i] = (uint8_t)(bits >> (8 * i)); add(40, o);
            Bytes f(20); f[17] = (uint8_t)(on << 5); add(12, f); if (power) { Bytes p(60); p[26] = on ? 0xff : 0; p[27] = 0; add(44, p); }
            b[20] = (uint8_t)b.size(); b[21] = (uint8_t)(b.size() >> 8); v.insert(v.end(), b.begin(), b.end()); return v;
        };
        const Bytes e = edid({at(1920, 1200, 60)}); unsigned t = 99;
        auto ask = [&](const Bytes &v) { return vbtDrrs(&v[0], v.size(), &e[0], &t); };
        CHECK(ask(vbt(252, 2, 2u << 4, true, true)) == Drrs::Seamless && t == 2); CHECK(ask(vbt(252, 2, 2u << 6, true, true)) == Drrs::Static); CHECK(ask(vbt(252, 2, 1u << 4, true, true)) == Drrs::None);
        CHECK(ask(vbt(252, 2, 2u << 4, false, true)) == Drrs::None); CHECK(ask(vbt(200, 2, 2u << 4, true, false)) == Drrs::Seamless); CHECK(ask(vbt(200, 2, 2u << 4, false, false)) == Drrs::None);
        CHECK(ask(vbt(252, 0xff, 2u << 10, true, true)) == Drrs::Seamless && t == 5); CHECK(ask(vbt(252, 0x20, 0, true, true)) == Drrs::Unknown);
        CHECK(vbtDrrs(nullptr, 0, &e[0], &t) == Drrs::Unknown); Bytes z(8192); CHECK(ask(z) == Drrs::Unknown);
        unsigned seed = 3; const Bytes good = vbt(252, 0xff, 2u << 10, true, true);
        for (int k = 0; k < 200000; k++) { Bytes v = good; for (int q = 0; q < 6; q++) v[4 + (unsigned)rand_r(&seed) % (v.size() - 4)] = (uint8_t)rand_r(&seed); v.resize(4 + (unsigned)rand_r(&seed) % v.size()); (void)ask(v); }
    }
    printf("PASS %d checks, %u panels\n", checks, sets);
    return 0;
}

// PanelRate.hpp -- the built-in panel's refresh rates: which ones its EDID has, which of them the running link carries,
// and the change from one to another while the picture stays on.
// Two ways, both i915's:
// 1. Stretch, first choice, for a panel with a variable range: the pixel clock of a faster timing stays, every frame gets
//    more blank lines (intel_panel_compute_config_vrr(), intel_set_transcoder_timings_lrr(), intel_vrr_set_fixed_rr_timings()).
//    Linux 7.3.4 did it on a Meteor Lake laptop on 2026-12-28 without a mode set and without a flicker. VTOTAL is taken
//    at the transcoder's undelayed vblank, so all registers are written while the middle of the picture is sent.
//    When the common timing generator (CMTG) leads the transcoder, its own copy of the registers must change with it.
//    i915 does that from display version 35 on; on version 14 nobody has shown it, so there it needs a confirmed trial.
// 2. M/N, for a panel without that range (intel_set_m_n(), has_seamless_m_n(), hsw_set_linetime_wm()): when two timings
//    have the same totals, blanking and sync, only the ratio between pixel clock and link clock differs. DATA_M, DATA_N,
//    LINK_M and then LINK_N are written; LINK_N arms all four and the hardware takes them at the next frame start
//    (display versions 9 to 14).
// Every number comes from the EDID, the DPCD, the VBT or the registers, none from a particular panel.
// Io: rd(reg), wr(reg, v), us(n) busy wait, ms(n) sleep, ns() clock, lock() and unlock() around a few register writes
// that must not be interrupted. The same code runs in the kext and in the test.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "EdpLinkCheck.hpp"

namespace XifbPanel {

static constexpr unsigned kMaxRates = 8;
static constexpr uint32_t kTimingTag = 0x4b350001u;      // XeGfxAGDC's NVRMTiming layout, which this struct is

struct Timing {
    uint32_t tag, clk;                                   // pixel clock in Hz
    uint32_t ha, hss, hse, ht, va, vss, vse, vt;         // active, sync start, sync end, total
    uint32_t mHz, hpol, vpol;
};
static_assert(sizeof(Timing) == 13 * 4, "NVRMTiming has 13 words");

static inline uint64_t pixels(const Timing &t) { return (uint64_t)t.ht * t.vt; }
static inline uint32_t hz16(const Timing &t) { return pixels(t) ? (uint32_t)(((uint64_t)t.clk << 16) / pixels(t)) : 0; }
static inline uint64_t periodNs(const Timing &t) { return t.clk ? pixels(t) * 1000000000ull / t.clk : 0; }
static inline bool near(uint64_t a, uint64_t b, uint32_t perMille10)      // apart by at most perMille10 / 10000 of b
{
    return (a > b ? a - b : b - a) * 10000u <= b * perMille10;
}
static inline bool sameFrame(const Timing &a, const Timing &b)            // all but the pixel clock
{
    return a.ha == b.ha && a.hss == b.hss && a.hse == b.hse && a.ht == b.ht && a.va == b.va && a.vss == b.vss &&
           a.vse == b.vse && a.vt == b.vt && a.hpol == b.hpol && a.vpol == b.vpol;
}
static inline bool finish(Timing &t)
{
    if (!t.clk || !t.ha || !t.va || t.hss < t.ha || t.hse <= t.hss || t.ht < t.hse || t.vss < t.va || t.vse <= t.vss || t.vt < t.vse)
        return false;
    t.tag = kTimingTag;
    t.mHz = (uint32_t)((uint64_t)t.clk * 1000u / pixels(t));
    return true;
}

// ---- EDID ----
static inline bool sumOk(const uint8_t *b) { uint8_t c = 0; for (int i = 0; i < 128; i++) c = (uint8_t)(c + b[i]); return !c; }
// The part of an EDID that can be used: 0 without a good base block, else up to the first extension with a bad checksum.
static inline unsigned edidGoodLen(const uint8_t *e, unsigned len)
{
    static const uint8_t hdr[8] = {0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0};
    if (len < 128 || !sumOk(e)) return 0;
    for (int i = 0; i < 8; i++) if (e[i] != hdr[i]) return 0;
    unsigned n = 128;
    while (n + 128 <= len && n / 128 <= e[126] && sumOk(e + n)) n += 128;
    return n;
}
static inline bool fromDtd(const uint8_t *d, Timing &t)
{
    t = {};
    t.clk = (uint32_t)(d[0] | d[1] << 8) * 10000u;
    if (!t.clk || (d[17] & 0x80)) return false;                           // a text descriptor, or interlaced
    const uint32_t hb = d[3] | (d[4] & 0x0fu) << 8, vb = d[6] | (d[7] & 0x0fu) << 8;
    t.ha = d[2] | (d[4] & 0xf0u) << 4; t.va = d[5] | (d[7] & 0xf0u) << 4;
    t.hss = t.ha + (d[8] | (d[11] & 0xc0u) << 2);          t.hse = t.hss + (d[9] | (d[11] & 0x30u) << 4);
    t.vss = t.va + (d[10] >> 4 | (d[11] & 0x0cu) << 2);    t.vse = t.vss + ((d[10] & 15u) | (d[11] & 3u) << 4);
    t.ht = t.ha + hb; t.vt = t.va + vb;
    t.hpol = (d[17] >> 1) & 1; t.vpol = (d[17] >> 2) & 1;
    return finish(t);
}
// DisplayID detailed timing, type I (10 kHz steps) or VII (1 kHz): drm_mode_displayid_detailed()
static inline bool fromDisplayId(const uint8_t *d, uint32_t stepHz, Timing &t)
{
    auto w = [&](int o) { return (uint32_t)(d[o] | d[o + 1] << 8); };
    t = {};
    const uint64_t clk = ((uint64_t)(d[0] | d[1] << 8 | d[2] << 16) + 1u) * stepHz;
    if (clk > 0xffffffffull || (d[3] & 0x10)) return false;               // more than 4.29 GHz, or interlaced
    t.clk = (uint32_t)clk;
    t.ha = w(4) + 1;  t.ht = t.ha + w(6) + 1;  t.hss = t.ha + (w(8) & 0x7fff) + 1;  t.hse = t.hss + w(10) + 1;  t.hpol = w(8) >> 15;
    t.va = w(12) + 1; t.vt = t.va + w(14) + 1; t.vss = t.va + (w(16) & 0x7fff) + 1; t.vse = t.vss + w(18) + 1; t.vpol = w(16) >> 15;
    return finish(t);
}
template <class F> static void eachTiming(const uint8_t *e, unsigned len, F f)
{
    Timing t;
    len = edidGoodLen(e, len);
    if (!len) return;
    for (int i = 0; i < 4; i++) if (fromDtd(e + 54 + 18 * i, t)) f(t);
    for (const uint8_t *x = e + 128; x < e + len; x += 128) {
        if (x[0] == 0x02) {                                               // CTA-861
            for (unsigned o = x[2]; o >= 4 && o + 18 <= 127; o += 18) { if (fromDtd(x + o, t)) f(t); }
        } else if (x[0] == 0x70) {                                        // DisplayID section: its data blocks start at byte 5
            const unsigned end = 5u + x[2] < 127u ? 5u + x[2] : 127u;
            for (unsigned o = 5; o + 3 <= end && (x[o] || x[o + 2]); o += 3u + x[o + 2]) {
                const uint32_t step = x[o] == 0x03 ? 10000u : x[o] == 0x22 ? 1000u : 0u;
                if (step) for (unsigned p = o + 3; p + 20 <= o + 3u + x[o + 2] && p + 20 <= end; p += 20) { if (fromDisplayId(x + p, step, t)) f(t); }
            }
        }
    }
}
// The range limits of the display descriptor 0xFD, in Hz (drm get_monitor_range(): "range limits only", nothing else).
static inline bool edidRange(const uint8_t *e, unsigned len, uint32_t &lo, uint32_t &hi)
{
    if (!edidGoodLen(e, len)) return false;
    for (int i = 0; i < 4; i++) {
        const uint8_t *d = e + 54 + 18 * i;
        if (d[0] || d[1] || d[2] || d[3] != 0xfd || d[10] != 1) continue;
        const bool wide = e[19] >= 4;                                     // EDID 1.4: 255 more
        lo = d[5] + (wide && (d[4] & 1) ? 255u : 0u);
        hi = d[6] + (wide && (d[4] & 2) ? 255u : 0u);
        return lo && lo <= hi;
    }
    return false;
}
// The rates at one size, in EDID order: a rate's place in this list never changes, whatever the link carries, so mode
// IDs made from it are stable. Two rates closer than 0.05 % are one (macOS compares them the same way).
static inline unsigned edidRates(const uint8_t *e, unsigned len, uint32_t w, uint32_t h, Timing out[kMaxRates])
{
    unsigned n = 0;
    eachTiming(e, len, [&](const Timing &t) {
        if (t.ha != w || t.va != h || n == kMaxRates) return;
        for (unsigned i = 0; i < n; i++) if (near(hz16(t), hz16(out[i]), 5)) return;
        out[n++] = t;
    });
    return n;
}

// ---- DPCD ----
struct Caps { uint8_t rev, maxLanes, edpRev, nRates; bool ownTiming; uint32_t kHz[8]; };  // rates the panel accepts, ascending
template <class Io> static bool readCaps(Io &io, Caps &c)
{
    uint8_t b[16];
    c = {};
    if (!XifbEdp::auxRead(io, 0x000, b, 16)) return false;
    c.rev = b[0]; c.maxLanes = b[2] & 0x1f;
    c.ownTiming = (b[7] & 0x40) && !(b[5] & 1);                           // shows a frame without its MSA timing; not a branch device
    const uint8_t maxRate = b[1];
    if ((b[13] & 1) || (b[14] & 0x80)) (void)XifbEdp::auxRead(io, 0x700, &c.edpRev, 1);
    if (XifbEdp::auxRead(io, 0x010, b, 16))                               // SUPPORTED_LINK_RATES, 200 kHz steps, 0 ends it
        for (int i = 0; i < 8; i++) {
            const uint32_t r = (uint32_t)(b[2 * i] | b[2 * i + 1] << 8) * 20u;       // in units of the symbol clock, kHz
            if (!r || (c.nRates && r <= c.kHz[c.nRates - 1])) break;
            c.kHz[c.nRates++] = r;
        }
    if (!c.nRates)                                                        // no table: the standard rates up to the maximum
        for (int i = 0; i < 4; i++) {
            static const uint8_t std[4] = {0x06, 0x0a, 0x14, 0x1e};
            if (std[i] <= maxRate) c.kHz[c.nRates++] = std[i] * 27000u;
        }
    return true;
}
// The lowest rate and all lanes that carry a mode; 0 when none does. Only for the log: nothing here starts a link.
static inline uint32_t linkFor(const Caps &c, uint32_t clk, unsigned lanes, unsigned bpp)
{
    for (unsigned i = 0; i < c.nRates; i++) if ((uint64_t)clk * bpp <= (uint64_t)c.kHz[i] * 8000u * lanes) return c.kHz[i];
    return 0;
}

// ---- VBT: may this panel change its rate while it runs? parse_panel_options(), parse_driver_features(), parse_power_conservation_features() ----
enum class Drrs : uint8_t { Unknown, None, Static, Seamless };
static inline const char *name(Drrs d)
{
    return d == Drrs::Seamless ? "seamless" : d == Drrs::Static ? "static" : d == Drrs::None ? "none" : "unknown";
}
// vrr: false when the VBT forbids a variable rate for this panel; i915 assumes true when the VBT does not say.
static inline Drrs vbtDrrs(const uint8_t *v, size_t n, const uint8_t *edid, unsigned *panelType, bool *vrr = nullptr)
{
    if (vrr) *vrr = true;
    auto u16 = [](const uint8_t *p) { return (uint32_t)(p[0] | p[1] << 8); };
    auto u32 = [&](const uint8_t *p) { return u16(p) | u16(p + 2) << 16; };
    if (!v || n < 48 || v[0] != '$' || v[1] != 'V' || v[2] != 'B' || v[3] != 'T') return Drrs::Unknown;
    const uint32_t off = u32(v + 28);
    if (off > n || n - off < 22) return Drrs::Unknown;
    const uint8_t *b = v + off;
    const uint32_t ver = u16(b + 16), hdr = u16(b + 18);
    size_t size = u16(b + 20);
    if (size > n - off) size = n - off;
    auto block = [&](uint8_t id, uint32_t need) -> const uint8_t * {
        for (size_t i = hdr; i + 3 <= size;) {
            const bool mipi = b[i] == 53 && i + 8 <= size && b[i + 3] >= 3;           // its length field is wider
            const uint32_t len = mipi ? u32(b + i + 4) : u16(b + i + 1);
            if (len > size - i - 3) return nullptr;
            if (b[i] == id) return len >= need ? b + i + 3 : nullptr;
            i += 3 + (size_t)len;
        }
        return nullptr;
    };
    const uint8_t *opt = block(40, 20);
    if (!opt) return Drrs::Unknown;
    unsigned type = opt[0];
    if (type == 0xff) {                                                   // "by EDID": the entry with this panel's product ID
        const uint8_t *ptr = block(41, 1 + 16 * 9);
        for (unsigned i = 0; ptr && edid && i < 16; i++) {
            const uint32_t o = u16(ptr + 1 + 9 * i + 6);
            if (o + 10 > size) continue;
            const uint8_t *id = b + o, *me = edid + 8;
            bool same = true, dated = id[8] || id[9];
            for (int k = 0; k < (dated ? 10 : 8); k++) same &= id[k] == me[k];
            if (same) { type = i; if (dated) break; }
        }
    }
    if (type > 15) return Drrs::Unknown;
    if (panelType) *panelType = type;
    if (vrr && ver >= 233) if (const uint8_t *p = block(44, 58)) *vrr = (u16(p + 56) >> type) & 1;
    const uint32_t mode = (u32(opt + 16) >> (2 * type)) & 3;
    if (mode != 0 && mode != 2) return Drrs::None;
    bool on = true, dmrrs = false;
    if (ver >= 228) {
        if (const uint8_t *p = block(44, 34)) { on = (u16(p + 26) >> type) & 1; dmrrs = (u16(p + 32) >> type) & 1; }
    } else if (const uint8_t *p = block(12, 19)) { on = (p[17] >> 5) & 1; dmrrs = (p[18] >> 4) & 1; }
    if (!on) return dmrrs ? Drrs::Static : Drrs::None;
    return mode == 2 ? Drrs::Seamless : Drrs::Static;
}

// ---- the running mode ----
static constexpr uint32_t kDataM = 0x60030, kDataN = 0x60034, kLinkM = 0x60040, kLinkN = 0x60044;
static constexpr uint32_t kDdiFunc = 0x60400, kLineTime = 0x45270, kFrames = 0x70040, kValFreq = 0x64030, kCdclk = 0x46000;
static constexpr uint32_t kMnMask = 0xffffff, kOn = 1u << 31;
static constexpr uint32_t kTransA = 0x60000, kCmtg = 0x6f000;             // the same registers at the same offsets
static constexpr uint32_t kVblank = 0x10, kVsync = 0x14, kVtotal = 0x0c, kVrrCtl = 0x420, kVmax = 0x424, kVmin = 0x434, kFlipline = 0x438;
static constexpr uint32_t kLine = 0x70000, kVtMask = 0x3fff;

struct Hw {
    Timing t;                                                             // what pipe A sends now
    uint32_t dm, dn, lm, ln, lineTime, linkKHz, cdclkKHz, ddi;
    unsigned lanes, bpp;
    bool vrr;                                                             // VMIN, VMAX and FLIPLINE hold the frame length
    bool cmtg;                                                            // the CMTG leads the transcoder
    const char *why;                                                      // nullptr: the registers are understood
};
template <class Io> static void readHw(Io &io, Hw &h)
{
    h = {};
    const uint32_t conf = io.rd(XifbEdp::kTconf);
    if (conf == XifbEdp::kDead || !(conf & kOn)) { h.why = "pipe A does not run"; return; }
    auto lo = [&](uint32_t o) { return (io.rd(o) & 0x3fff) + 1; };
    auto hi = [&](uint32_t o) { return ((io.rd(o) >> 16) & 0x3fff) + 1; };
    h.t.ha = lo(0x60000); h.t.ht = hi(0x60000); h.t.hss = lo(0x60008); h.t.hse = hi(0x60008);
    h.t.va = lo(0x6000c); h.t.vt = hi(0x6000c); h.t.vss = lo(0x60014); h.t.vse = hi(0x60014);
    h.ddi = io.rd(kDdiFunc);
    h.t.hpol = (h.ddi >> 16) & 1; h.t.vpol = (h.ddi >> 17) & 1;
    h.dm = io.rd(kDataM); h.dn = io.rd(kDataN); h.lm = io.rd(kLinkM); h.ln = io.rd(kLinkN);
    h.lineTime = io.rd(kLineTime);
    h.cdclkKHz = (io.rd(kCdclk) & 0x7ff) * 500u + 1000u;
    h.linkKHz = io.rd(kValFreq);
    h.lanes = ((h.ddi >> 1) & 7) + 1;
    static const uint8_t bpp[8] = {24, 30, 18, 36};
    h.bpp = bpp[(h.ddi >> 20) & 7];
    const uint32_t lm = h.lm & kMnMask, ln = h.ln & kMnMask, dm = h.dm & kMnMask, dn = h.dn & kMnMask;
    if (!(h.ddi & kOn) || ((h.ddi >> 24) & 7) != 2 || !h.bpp) h.why = "not a plain DisplayPort link";
    else if (h.linkKHz < 162000 || h.linkKHz > 2000000) h.why = "link rate not readable";
    else if (!lm || !ln || !dm || !dn) h.why = "M/N not readable";
    if (h.why) return;
    h.t.clk = (uint32_t)((uint64_t)lm * h.linkKHz * 1000u / ln);
    const uint64_t byData = (uint64_t)dm * h.linkKHz * h.lanes * 8000u / ((uint64_t)dn * h.bpp);
    if (!finish(h.t)) h.why = "timing registers make no sense";
    else if (!near(byData, h.t.clk, 10))
        h.why = "data and link M/N disagree";                            // compression, or a colour depth not seen here
    else if (io.rd(0x78004) & (kOn | 1u << 15)) h.why = "display stream compression is on";
    if (h.why) return;
    const uint32_t end = h.t.vt - 1, ctl = io.rd(kTransA + kVrrCtl);
    h.vrr = io.rd(kTransA + kVmax) == end && io.rd(kTransA + kVmin) == end && io.rd(kTransA + kFlipline) == end;
    h.cmtg = io.rd(0x60404) & 1u << 3;
    if ((ctl & kOn) && !h.vrr) { h.why = "a variable refresh rate is in use"; return; }
    if (!h.cmtg) return;
    // Only the state seen so far is understood: the VRR timing generators of both run, with the same timing.
    if (!(io.rd(0x6fa88) & kOn) || !(ctl & kOn)) h.why = "a common timing generator leads the pipe in an unknown way";
    static const uint32_t same[] = {0x00, 0x08, kVtotal, kVsync, kVrrCtl, kVmax, kVmin, kFlipline};
    for (uint32_t o : same)
        if (!h.why && io.rd(kCmtg + o) != io.rd(kTransA + o)) h.why = "the common timing generator has another timing";
}
// Does the running link and display clock carry t, with nothing but the pixel clock changed?
static inline bool fits(const Hw &h, const Timing &t)
{
    return !h.why && t.ha == h.t.ha && t.ht == h.t.ht && t.hss == h.t.hss && t.hse == h.t.hse && t.va == h.t.va && t.vt == h.t.vt &&
           t.vss == h.t.vss && t.vse == h.t.vse && t.clk / 1000u <= 2u * h.cdclkKHz &&       // two pixels per clock
           (uint64_t)t.clk * h.bpp < (uint64_t)h.linkKHz * 8000u * h.lanes;
}
static inline uint32_t ratio(uint64_t num, uint64_t den, uint32_t n) { return den ? (uint32_t)(num / 1000u * n / (den / 1000u)) : 0; }   // i915 rounds down too
static inline uint32_t dataM(const Hw &h, uint32_t clk)                   // the transfer unit size in the upper bits stays
{
    return (h.dm & ~kMnMask) | ratio((uint64_t)clk * h.bpp, (uint64_t)h.linkKHz * 8000u * h.lanes, h.dn & kMnMask);
}
static inline uint32_t linkM(const Hw &h, uint32_t clk) { return ratio(clk, (uint64_t)h.linkKHz * 1000u, h.ln & kMnMask); }
static inline uint32_t lineTime(const Timing &t)                          // hsw_linetime_wm(): eighths of a microsecond
{
    const uint32_t kHz = t.clk / 1000u, v = kHz ? (t.ht * 8000u + kHz / 2) / kHz : 0;
    return v < 0x1ff ? v : 0x1ff;
}
// The place in the list of the rate that runs, the nearest one; measHz16 is the frame counter's word on it (0: not measured).
// kMaxRates: none.
static inline unsigned runningRate(const Timing *r, unsigned n, const Hw &h, uint32_t measHz16)
{
    const uint32_t is = h.why ? measHz16 : hz16(h.t);
    auto off = [&](unsigned i) { const uint32_t x = hz16(r[i]); return x > is ? x - is : is - x; };
    unsigned b = kMaxRates;
    for (unsigned i = 0; i < n; i++)
        if (near(hz16(r[i]), is, h.why ? 100 : 10) && (!measHz16 || near(hz16(r[i]), measHz16, 100)) && (b == kMaxRates || off(i) < off(b))) b = i;
    return b;
}

// ---- the way from the running rate to another ----
struct Allow {
    bool variable;                                                        // the panel shows any rate from minHz to maxHz
    bool seamless;                                                        // the VBT, or a confirmed trial, allows another pixel clock
    bool cmtg;                                                            // a confirmed trial showed that the CMTG follows
    uint32_t minHz, maxHz;
};
// intel_vrr_is_capable()
static inline Allow allow(const uint8_t *e, unsigned len, const Caps &c, Drrs d, bool vbtVrr)
{
    Allow a = {};
    a.variable = edidRange(e, len, a.minHz, a.maxHz) && a.maxHz - a.minHz > 10 && c.ownTiming && vbtVrr;
    a.seamless = d == Drrs::Seamless;
    return a;
}
static inline bool inRange(const Allow &a, const Timing &t)               // whole Hz, as drm_mode_vrefresh() rounds
{
    const uint32_t hz = (hz16(t) + 0x8000u) >> 16;
    return a.variable && hz >= a.minHz && hz <= a.maxHz;
}
enum class How : uint8_t { None, Stay, Stretch, StretchCmtg, Mn };
static inline const char *name(How h)
{
    return h == How::Stay ? "runs" : h == How::Stretch ? "blank lines" : h == How::StretchCmtg ? "blank lines, with the CMTG" : h == How::Mn ? "pixel clock" : "no";
}
struct Way { How how; Timing t; };                                        // t: what the hardware sends then
// The rate of `to` with the pixel clock of `fast`: more blank lines, sync as far from the end as before.
static inline bool stretch(const Timing &fast, const Timing &to, Timing &t)
{
    const uint64_t den = (uint64_t)fast.ht * to.clk, vt = den ? ((uint64_t)fast.clk * pixels(to) + den / 2) / den : 0;
    if (vt < fast.vt || vt > kVtMask + 1u) return false;
    t = fast;
    const uint32_t more = (uint32_t)vt - fast.vt;
    t.vss += more; t.vse += more; t.vt += more;
    return finish(t);
}
static inline Way wayTo(const Timing *r, unsigned n, unsigned i, const Hw &h, const Allow &a, unsigned now)
{
    Way w = {How::None, {}};
    if (i >= n) return w;
    if (h.why) { if (i == now) { w.how = How::Stay; w.t = r[i]; } return w; }
    unsigned b = kMaxRates;                                               // the EDID timing whose pixel clock runs, without added lines
    for (unsigned k = 0; k < n; k++)
        if (near(r[k].clk, h.t.clk, 10) && r[k].ha == h.t.ha && r[k].hss == h.t.hss && r[k].hse == h.t.hse && r[k].ht == h.t.ht &&
            r[k].va == h.t.va && r[k].vt <= h.t.vt && (b == kMaxRates || r[k].vt < r[b].vt)) b = k;
    if (i == now) { w.how = How::Stay; w.t = h.t; if (b < n) { w.t.clk = r[b].clk; (void)finish(w.t); } return w; }
    if (b < n && inRange(a, r[i]) && inRange(a, r[b]) && (!h.cmtg || a.cmtg) && stretch(r[b], r[i], w.t))
        w.how = h.cmtg ? How::StretchCmtg : How::Stretch;
    else if (a.seamless && !h.cmtg && fits(h, r[i])) { w.how = How::Mn; w.t = r[i]; }
    return w;
}
// One bit per rate that can be shown now; none when the running rate is not in the list.
static inline uint32_t reachable(const Timing *r, unsigned n, const Hw &h, const Allow &a, unsigned now)
{
    uint32_t m = 0;
    if (now < n) for (unsigned i = 0; i < n; i++) if (wayTo(r, n, i, h, a, now).how != How::None) m |= 1u << i;
    return m;
}
static inline unsigned fastest(const Timing *r, unsigned n, uint32_t mask)
{
    unsigned b = kMaxRates;
    for (unsigned i = 0; i < n; i++) if ((mask >> i & 1) && (b == kMaxRates || hz16(r[i]) > hz16(r[b]))) b = i;
    return b;
}

// The line at which the pipe starts its vertical blank: with the VRR timing generator the guardband before the frame's end.
template <class Io> static uint32_t blankStart(Io &io, const Hw &h)
{
    const uint32_t ctl = io.rd(kTransA + kVrrCtl), guard = ctl & 0xffff;
    return (ctl & kOn) && h.vrr && guard && guard < h.t.vt - h.t.va ? h.t.vt - guard : h.t.va;
}
// The line at which the frame counter steps, seen: the earliest of three (a late look sees a later line). 0: not in the blank.
template <class Io> static uint32_t edgeLine(Io &io, uint32_t va)
{
    uint32_t best = 0;
    for (int k = 0; k < 3; k++) {
        const uint32_t a = io.rd(kFrames);
        for (unsigned i = 0; i < 12000 && io.rd(kFrames) == a; i++) io.us(10);      // 120 ms
        const uint32_t l = io.rd(kLine) & 0xfffff;
        if (l >= va && (!best || l < best)) best = l;
    }
    return best;
}
// The rate a timing asks for, by its refresh; kMaxRates: none of those in mask.
static inline unsigned rateOfTiming(const Timing *r, unsigned n, uint32_t mask, uint64_t clk, uint64_t total)
{
    const uint32_t hz = total ? (uint32_t)((clk << 16) / total) : 0;
    unsigned b = kMaxRates;
    auto off = [&](unsigned i) { const uint32_t x = hz16(r[i]); return x > hz ? x - hz : hz - x; };
    for (unsigned i = 0; i < n; i++) if ((mask >> i & 1) && near(hz16(r[i]), hz, 10) && (b == kMaxRates || off(i) < off(b))) b = i;
    return b;
}

// ---- mode IDs ----
// The boot driver's own mode ID stays with the fastest rate that can be shown, since that is what macOS has stored on
// machines that had one mode. Every other rate: the first ID after the driver's own, plus its place in the EDID.
static inline int32_t idOf(unsigned i, unsigned best, int32_t native, int32_t firstExtra) { return i == best ? native : firstExtra + (int32_t)i; }
static inline unsigned rateOf(int32_t id, uint32_t mask, unsigned best, int32_t native, int32_t firstExtra)
{
    if (id == native) return best;
    const int64_t i = (int64_t)id - firstExtra;
    return i >= 0 && i < (int64_t)kMaxRates && (mask >> i & 1) && (unsigned)i != best ? (unsigned)i : kMaxRates;
}

// ---- the change ----
// The refresh rate the frame counter shows, over at least 50 ms. Each frame edge is seen while polling, so a sleep that
// lasts too long only makes the measurement longer. 0: the counter stands still.
template <class Io> static uint32_t measure(Io &io)
{
    auto edge = [&](uint32_t &c) {
        const uint32_t a = io.rd(kFrames);
        for (unsigned i = 0; i < 6000; i++) { c = io.rd(kFrames); if (c != a) return c != XifbEdp::kDead; io.us(20); }     // 120 ms: 8 Hz
        return false;
    };
    uint32_t a, b;
    if (!edge(a)) return 0;
    const uint64_t t0 = io.ns();
    io.ms(50);
    if (!edge(b)) return 0;
    const uint64_t dt = io.ns() - t0;
    return dt ? (uint32_t)(((uint64_t)(b - a) << 16) * 1000000000ull / dt) : 0;
}
template <class Io> static bool shows(Io &io, const Timing &t)            // within 1 %; asked three times, for the thread may be held up at an edge
{
    for (int i = 0; i < 3; i++) if (near(measure(io), hz16(t), 100)) return true;
    return false;
}
template <class Io> static void writeMn(Io &io, uint32_t dm, uint32_t dn, uint32_t lm, uint32_t ln, uint32_t lt)
{
    io.wr(kDataM, dm); io.wr(kDataN, dn); io.wr(kLinkM, lm);
    io.wr(kLinkN, ln & kMnMask);                                          // last: arms all four
    (void)io.rd(kLinkN);
    io.wr(kLineTime, (io.rd(kLineTime) & ~0x1ffu) | lt);
}
// Plane 1's watermarks count lines and buffer blocks for a memory latency, so they grow with the pixel clock. Needed only
// above the clock they were set for (the firmware's). They are taken with the plane's next surface write.
// false: level 0 would not fit into the plane's buffer, nothing written.
template <class Io> static bool raiseWatermarks(Io &io, uint32_t fromClk, uint32_t toClk)
{
    if (toClk <= fromClk || !fromClk) return true;
    const uint32_t buf = io.rd(0x7027c), have = ((buf >> 16) & 0xfff) - (buf & 0xfff) + 1;
    uint32_t v[7];
    static const uint32_t reg[7] = {0x70240, 0x70244, 0x70248, 0x7024c, 0x70250, 0x70254, 0x70258};    // levels 0 to 5, SAGV
    for (int i = 0; i < 7; i++) {
        v[i] = io.rd(reg[i]);
        if (!(v[i] & kOn)) continue;
        auto up = [&](uint32_t x) { return (uint32_t)(((uint64_t)x * toClk + fromClk - 1) / fromClk); };
        const uint32_t blocks = up(v[i] & 0xfff), lines = up((v[i] >> 14) & 0x1fff);
        if (blocks >= have || lines > 0x1fff) { if (!i) return false; v[i] &= ~kOn; continue; }
        v[i] = (v[i] & ~(0x1fffu << 14 | 0xfffu)) | lines << 14 | blocks;
    }
    for (int i = 0; i < 7; i++) io.wr(reg[i], v[i]);
    io.wr(0x7019c, io.rd(0x7019c));
    return true;
}
enum class Sw : uint8_t { Ok, Refused, Reverted, Stuck };
static inline const char *name(Sw s)
{
    return s == Sw::Ok ? "ok" : s == Sw::Refused ? "refused, nothing written" : s == Sw::Reverted ? "not confirmed, old rate restored" : "not confirmed, old rate NOT confirmed either";
}
// One byte to the panel's DPCD; the control word is XifbEdp::auxReadOnce()'s with five bytes to send.
template <class Io> static bool auxWrite1(Io &io, uint32_t addr, uint8_t v)
{
    for (unsigned t = 0; t < 3; t++, io.us(500)) {
        uint32_t st = io.rd(XifbEdp::kAuxCtl);
        if (st == XifbEdp::kDead || (st & kOn) || !(st & 1u << 18)) continue;
        io.wr(XifbEdp::kAuxData, 0x80000000u | (addr & 0xfffffu) << 8);
        io.wr(XifbEdp::kAuxData + 4, (uint32_t)v << 24);
        io.wr(XifbEdp::kAuxCtl, kOn | 7u << 28 | 3u << 26 | 1u << 25 | 5u << 20 | 1u << 19 | 17u << 5 | 31u);
        for (unsigned i = 0; i < 200; i++) { st = io.rd(XifbEdp::kAuxCtl); if (!(st & kOn)) break; io.us(50); }
        if (st & kOn) continue;
        io.wr(XifbEdp::kAuxCtl, st | 1u << 30 | 1u << 28 | 1u << 25);
        if (!(st & (1u << 28 | 1u << 25)) && !((io.rd(XifbEdp::kAuxData) >> 28) & 3u)) return true;
    }
    return false;
}
// DPCD 0x107 bit 7: "the timing in the MSA is not what I send". i915 sets it for every panel with a variable range.
// was: the byte before. Written only when the bit is not there yet, and read back.
static constexpr uint32_t kDownspread = 0x107;
template <class Io> static bool ignoreMsa(Io &io, uint8_t &was)
{
    uint8_t v;
    if (!XifbEdp::auxRead(io, kDownspread, &was, 1)) return false;
    if (was & 0x80) return true;
    if (auxWrite1(io, kDownspread, was | 0x80) && XifbEdp::auxRead(io, kDownspread, &v, 1) && (v & 0x80)) return true;
    (void)auxWrite1(io, kDownspread, was);
    return false;
}
// VMIN <= FLIPLINE <= VMAX holds after every single write.
template <class Io> static void writeFrameNow(Io &io, const Hw &h, const Timing &t, bool longer)
{
    const uint32_t gen[2] = {kTransA, kCmtg}, end = t.vt - 1;
    const unsigned n = h.cmtg ? 2 : 1;
    for (unsigned g = 0; g < n; g++) {                                    // intel_set_transcoder_timings_lrr()
        io.wr(gen[g] + kVblank, end << 16 | (io.rd(gen[g] + kVblank) & 0xffff));
        io.wr(gen[g] + kVsync, (t.vse - 1) << 16 | (t.vss - 1));
        io.wr(gen[g] + kVtotal, end << 16 | (t.va - 1));
    }
    const uint32_t order[3] = {longer ? kVmax : kVmin, kFlipline, longer ? kVmin : kVmax};
    if (h.vrr) for (uint32_t o : order) for (unsigned g = 0; g < n; g++) io.wr(gen[g] + o, end);
    (void)io.rd(kTransA + kVtotal);
}
// The same within one frame and far from its end, where the hardware takes the values. false: the middle of the picture
// never came, nothing written.
template <class Io> static bool writeFrame(Io &io, const Hw &h, const Timing &t, bool longer)
{
    const uint32_t from = h.t.va / 8, to = h.t.va / 4;                    // about 0.7 of a frame left: firmware may stop all threads for ms
    auto middle = [&] { const uint32_t l = io.rd(kLine) & 0xfffff; return l >= from && l < to; };
    for (unsigned i = 0; i < 20000; i++, io.us(10)) {                     // 0.2 s: more than a frame at 10 Hz
        if (!middle()) continue;
        io.lock();
        const bool now = middle();
        if (now) writeFrameNow(io, h, t, longer);
        io.unlock();
        if (now) return true;
    }
    return false;
}
// w: from wayTo(). lanes: from XifbEdp::bootLanes(), 0 when this panel's link status is not to be trusted. wmClk: the
// pixel clock the watermarks were set for, raised here when needed. About 0.2 s. The caller keeps other changes away.
template <class Io> static Sw change(Io &io, const Way &w, unsigned lanes, uint32_t *wmClk)
{
    Hw h;
    const Timing &to = w.t;
    uint8_t st[3], was = 0x80;
    if (w.how == How::Stay) return Sw::Ok;
    readHw(io, h);
    const bool lines = w.how == How::Stretch || w.how == How::StretchCmtg;
    if (h.why || h.cmtg != (w.how == How::StretchCmtg)) return Sw::Refused;
    if (lines ? to.ha != h.t.ha || to.ht != h.t.ht || to.hss != h.t.hss || to.hse != h.t.hse || to.va != h.t.va || !near(to.clk, h.t.clk, 10)
              : w.how != How::Mn || !fits(h, to)) return Sw::Refused;
    if (!shows(io, h.t)) return Sw::Refused;
    if (lines) {
        if (!ignoreMsa(io, was)) return Sw::Refused;
        if (!writeFrame(io, h, to, to.vt > h.t.vt)) { if (!(was & 0x80)) (void)auxWrite1(io, kDownspread, was); return Sw::Refused; }
    } else {
        if (wmClk && to.clk > *wmClk) { if (!raiseWatermarks(io, *wmClk, to.clk)) return Sw::Refused; *wmClk = to.clk; }
        writeMn(io, dataM(h, to.clk), h.dn, linkM(h, to.clk), h.ln, lineTime(to));
    }
    io.ms(50);                                                            // at least one frame at 20 Hz
    if (shows(io, to) && (!lanes || XifbEdp::check(io, lanes, st) != XifbEdp::Link::Lost)) return Sw::Ok;
    if (lines) {
        // If the picture does not run any more there is no middle to wait for; then the old values go back at once.
        if (!writeFrame(io, h, h.t, h.t.vt > to.vt)) writeFrameNow(io, h, h.t, h.t.vt > to.vt);
        if (!(was & 0x80)) (void)auxWrite1(io, kDownspread, was);
    } else writeMn(io, h.dm, h.dn, h.lm, h.ln, h.lineTime & 0x1ff);
    io.ms(50);
    return shows(io, h.t) && (!lanes || XifbEdp::check(io, lanes, st) != XifbEdp::Link::Lost) ? Sw::Reverted : Sw::Stuck;
}

// The way back to registers read earlier, for the end of a trial: written whatever the frame counter or the panel say, and
// never left again. lines: the frame length was changed last, else M/N; the other one is written too when it differs. Ok: the registers and the frame counter show the old rate.
template <class Io> static Sw goHome(Io &io, const Hw &old, bool lines)
{
    const uint32_t conf = io.rd(XifbEdp::kTconf);
    if (old.why || conf == XifbEdp::kDead || !(conf & kOn)) return Sw::Stuck;
    const uint32_t vt = ((io.rd(kTransA + kVtotal) >> 16) & kVtMask) + 1;
    if (lines || vt != old.t.vt) {
        const bool longer = old.t.vt > vt;
        if (!writeFrame(io, old, old.t, longer)) writeFrameNow(io, old, old.t, longer);
    }
    if (!lines || io.rd(kLinkM) != old.lm) writeMn(io, old.dm, old.dn, old.lm, old.ln, old.lineTime & 0x1ff);
    io.ms(50);
    Hw h;
    readHw(io, h);
    return !h.why && h.t.vt == old.t.vt && h.lm == old.lm && shows(io, old.t) ? Sw::Ok : Sw::Stuck;
}

} // namespace XifbPanel

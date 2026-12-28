// EdpStart.hpp -- stops and starts the built-in panel's whole link (display 14.0, native eDP on port A, RGB, one stream).
// The caller keeps everybody else away from the display engine, see PanelRestart.hpp. The order of the steps and the
// register writes follow i915 for this display version. The same code runs in the kext and in the host tests.
#pragma once
#include "PanelRate.hpp"
#include "EdpPhy.hpp"

namespace Edp {
using XifbPanel::Timing;
using XifbPanel::Hw;
using XifbPanel::Caps;
constexpr uint32_t On = 1u << 31, Live = On >> 1, Both = On | Live;
constexpr unsigned larger(unsigned a, unsigned b) { return a > b ? a : b; }
constexpr unsigned ceilDiv(uint64_t n, unsigned d) { return unsigned((n + d - 1) / d); }
constexpr unsigned pair(unsigned a, unsigned b) { return (a - 1) | ((b - 1) << 16); }

enum class Why { Ok, Platform, Port, State, Mode, Dsc, Rate, Clock, Aux, Planes, Vrr,
                 Transcoder, Buffer, Power, Pll, Demand, Recovery, Equalize, Idle, Link, Frames };
enum class State { Refused, Unchanged, Fastest, Lower, Bios, Off, Held };
struct Result {
    State state;
    Why why;                 // last failure even if a retry succeeded
    unsigned rate = 0, clockHz = 0, attempts = 0;
};
struct Delays { unsigned up, lightOn, lightOff, down, cycle; };
struct Panel {
    bool meteorLake, c10;
    unsigned version, port;  // zero based
    Caps caps;
    bool table;
    uint8_t laneCaps, spreadCaps, interval;
    unsigned maxBpp, minHz, maxHz, vbtLimit;
    Delays vbt;              // units of 100 us
    unsigned count;
    Timing modes[8];
    unsigned prefill[8];     // calibrated guardband in scanlines, zero selects full blanking
    unsigned peakBW;         // validated aggregate QGV peak / 100, zero keeps maximum
};

// Decode cached capabilities. No AUX transaction is needed to reject an unsupported state.
inline bool capabilities(Panel &p, const uint8_t base[16], const uint8_t rates[16], uint8_t edpRev) {
    if (!base || (edpRev >= 3 && !rates)) return false;
    p.laneCaps = base[2];
    p.spreadCaps = base[3];
    p.interval = base[14] & 127;
    auto &c = p.caps;
    c = {};
    c.rev = base[0]; c.maxLanes = base[2] & 31; c.edpRev = edpRev;
    for (unsigned i = 0; edpRev >= 3 && i < 8; ++i) {
        unsigned r = (rates[2*i] | rates[2*i+1] << 8) * 20u;
        if (!r) break;
        if (i && r <= c.kHz[i-1]) return false;
        c.kHz[c.nRates++] = r;
    }
    p.table = c.nRates != 0;
    if (!p.table) {
        constexpr unsigned standard[] = {6, 10, 20, 30};
        for (auto code : standard) if (base[1] >= code) c.kHz[c.nRates++] = code * 27000;
    }
    return c.nRates && p.interval <= 4;
}

inline bool panelData(Panel &p, const uint8_t *edid, unsigned len, unsigned w, unsigned h,
                      const uint8_t *vbt, size_t bytes, unsigned childLimit) {
    if (!edid || !(p.count = XifbPanel::edidRates(edid, len, w, h, p.modes))) return false;
    unsigned depth = (edid[20] >> 4) & 7;
    if ((edid[20] & 128) && depth && depth < 7) p.maxBpp = 3 * (4 + 2 * depth);
    for (unsigned i = 54; i < 126; i += 18)
        if (!edid[i] && !edid[i+1] && edid[i+3] == 0xfd) {
            p.minHz = edid[i+5]; p.maxHz = edid[i+6];
        }
    unsigned type = 16;
    XifbPanel::vbtDrrs(vbt, bytes, edid, &type);
    if (type >= 16) return false;
    auto word = [](const uint8_t *s) -> unsigned { return s[0] | s[1] << 8; };
    // vbtDrrs has already validated the BDB header and selected panel index.
    unsigned off = word(vbt+28) | (word(vbt+30) << 16);
    const auto *b = vbt + off;
    unsigned end = word(b+20);
    if (end > bytes - off) return false;
    for (unsigned i = word(b+18); i+3 <= end;) {
        unsigned n = word(b+i+1);
        if (b[i] == 53 && i+8 <= end && b[i+3] >= 3)
            n = word(b+i+4) | (word(b+i+6)<<16);
        if (n > end-i-3) return false;
        if (b[i] == 27) {
            if (n < 160) return false;
            auto *s = b+i+3+type*10;
            p.vbt = {word(s),word(s+2),word(s+4),word(s+6),word(s+8)};
            p.vbtLimit = childLimit;
            if (word(b+16) >= 244) {
                if (n < 812) return false;
                unsigned limit = word(b+i+3+780+type*2)*20;
                if (limit && (!childLimit || limit < childLimit)) p.vbtLimit = limit;
            }
            return true;
        }
        i += 3+n;
    }
    return false;
}

struct Clock {
    unsigned khz, ratio, wave, voltage;
    constexpr unsigned ctl() const { return 0x380000 | ((khz-750)/500); }
    constexpr unsigned squash() const { return wave ? 0x8f000000 | wave : 0; }
    // All 16 pulses let through is the same clock as no squashing, and what this laptop's firmware leaves (0x8f00ffff).
    constexpr bool squashed(unsigned v) const { return (v & On) && (v & 0xffff) != 0xffff ? v == squash() : !wave; }
};
constexpr Clock clocks[] = {
    {172800,16,0xad5a,0}, {192000,16,0xb6b6,0}, {307200,16,0,0},
    {480000,25,0,1}, {556800,29,0,2}, {652800,34,0,3}
};
constexpr unsigned dbuf[] = {0x45008,0x44fe8,0x44300,0x44304};
constexpr unsigned wmRegs[] = {0x70240,0x70244,0x70248,0x7024c,0x70250,0x70254,
                               0x70258,0x7025c,0x70268};
struct Registers {
    Hw boot;
    unsigned conf, secondary, cmtg, vrr, route, tp, buf, portClock, source, misc;
    unsigned cd, squash, pll, ref, other, pm0, pm1, aux, pp, status, ppOn, ppOff;
    unsigned primary, surface, ddb, mbus, slices, chicken, unsupported;
    unsigned stride, size;
    unsigned latency[4], hdmi;
};
template<class Io> Registers snapshot(Io &io) {
    Registers r{};
    // readHw rejects CMTG for a live M/N change. Validate those two fields separately here.
    struct Detached {
        Io &io;
        unsigned rd(unsigned a) { return a == 0x60404 || a == 0x6fa88 ? 0 : io.rd(a); }
    } detached{io};
    XifbPanel::readHw(detached, r.boot);
    r.conf = io.rd(0x70008); r.secondary = io.rd(0x60404);
    r.vrr = io.rd(0x60420); r.route = io.rd(0x46140); r.tp = io.rd(0x60540);
    r.buf = io.rd(0x64000); r.portClock = io.rd(0x640e0);
    r.source = io.rd(0x6001c); r.misc = io.rd(0x70030);
    r.cd = io.rd(0x46000); r.squash = io.rd(0x46008); r.pll = io.rd(0x46070);
    r.ref = io.rd(0x51004); r.other = io.rd(0x71008);
    r.pm0 = io.rd(0x45230); r.pm1 = io.rd(0x45234); r.aux = io.rd(0x64010);
    r.pp = io.rd(0xc7204); r.status = io.rd(0xc7200);
    r.ppOn = io.rd(0xc7208); r.ppOff = io.rd(0xc720c);
    r.primary = io.rd(0x70180); r.surface = io.rd(0x7019c);
    r.chicken = io.rd(0x604e0);
    r.hdmi = r.other & Both ? io.rd(0x64130) : 0;
    r.ddb = io.rd(0x7027c); r.mbus = io.rd(0x4438c);
    r.stride = io.rd(0x70188); r.size = io.rd(0x70190);
    for (unsigned i = 0; i < 4; ++i) r.latency[i] = io.rd(0x45780+4*i);
    r.unsupported = (io.rd(0x46440) & (1u<<26)) | ((io.rd(0x60800) | io.rd(0x60900) | io.rd(0x72008) | io.rd(0x73008)) & Both)
                  | (io.rd(0x45504) & 3) | (io.rd(0x64004) & (1u<<11));
    for (unsigned a = 0x70280; a <= 0x70780; a += 0x100) r.unsupported |= io.rd(a) & On;
    unsigned mux = io.rd(0x46160) & 0xe0000000;
    if (mux == On && (r.portClock & 0x44000000)) r.cmtg = io.rd(0x6fa88);
    if ((mux && mux != On) || ((r.cmtg & 0x80800000) && mux != On) ||
        (io.rd(0x61404) & 8) || ((r.other & Both) && (io.rd(0x46144) == 0x10000000)))
        r.unsupported = 1;
    for (unsigned i = 0; i < 4; ++i) {
        unsigned slice = io.rd(dbuf[i]);
        if (slice == ~0u || ((slice & Both) && (slice & Both) != Both)) r.unsupported = 1;
        if (slice & Live) r.slices |= 1u<<i;
    }
    if ((r.misc & 0xc000800) || (r.surface & 5) || (io.rd(0x600a0) & Both) ||
        ((io.rd(0x701ac) ^ r.surface) & 0xfffff000) || r.hdmi > 600000) r.unsupported = 1;
    if ((io.rd(0x70080) & 0x8000003f) || io.rd(0x70190) != pair(r.boot.t.ha,r.boot.t.va))
        r.unsupported = 1;
    return r;
}

// skl_watermark.c:1629-2049,3262-3278. Full-size 32-bit primary, no scaling.
inline bool watermarks(const Registers &r, const Timing &t, unsigned (&wm)[9]) {
    unsigned fmt = r.primary & 0xf800000, tile = r.primary >> 10 & 7;
    unsigned start = r.ddb & 8191, end = r.ddb >> 16 & 8191;
    for (auto &v : wm) v = 0;
    if ((fmt != 0x4000000 && fmt != 0x2000000) || (r.primary & 0x8213) ||
        (tile > 1 && tile != 4 && tile != 5) || !end || end < start ||
        end >= (r.mbus & On ? 4096u : 2048u) || !t.ht || !t.clk) return false;
    for (unsigned i = start/1024; i <= end/1024; ++i)
        if (!(r.slices & (1u<<i))) return false;
    for (auto v : r.latency) if (v == ~0u) return false;
    unsigned have = end-start+1, khz = ceilDiv(t.clk,1000);
    // Four scanlines per tile group. Keep fractional blocks per line until rounding.
    unsigned rows = tile >= 4 ? 4 : 1;
    unsigned group = ceilDiv(t.ha*4*rows,512)+1;
    unsigned base = r.latency[0] & 8191, extra = base ? 0 : 6;
    unsigned sagv = r.latency[3] & 8191;
    unsigned prev = 0, lines = 0, blocks = 0;
    for (unsigned i = 0; i <= 6; ++i) {
        unsigned latency = (r.latency[i/2] >> (16*(i%2))) & 8191;
        if (i == 6) {
            if (!sagv) break;
            latency = base+sagv;
            lines = blocks = 0;
        } else {
            if (i && (!latency || !wm[i-1])) continue;
            prev = latency = larger(latency,prev);
        }
        uint64_t pixels = uint64_t(latency+extra)*khz;
        unsigned n = ceilDiv(pixels,t.ht*1000);
        if (rows == 4 || pixels >= t.ht*1000 || t.ht*4 < 512) {
            n = larger(rows,n);
            lines = larger(lines,n);
            blocks = larger(blocks,ceilDiv(uint64_t(n)*group,rows)+1);
        } else {
            unsigned selected = ceilDiv(pixels*4,512000)+1;
            lines = larger(lines,ceilDiv(selected,group));
            blocks = larger(blocks,larger(selected+1,group));
        }
        unsigned minDdb = rows == 4 ? (ceilDiv(lines,4)+1)*group : blocks+ceilDiv(blocks,10);
        if (lines > 255 || larger(minDdb,blocks) >= have) {
            if (!i || i == 6) return false;
            continue;
        }
        wm[i] = On | lines<<14 | blocks;
        if (!i || i == 6) {
            unsigned trans = larger(blocks,rows == 4 ? 2*group+1 : 0)+14;
            if (trans >= have) return false;
            wm[i ? 7 : 8] = On | trans;
        }
    }
    for (unsigned i = 1; i < 6; ++i) if (!wm[i]) wm[i] = wm[i-1] & ~On;
    return true;
}

struct Mode { Timing t; unsigned rate, lanes, guard; };
struct Plan {
    Why why;
    Clock current, target;
    Delays ms;
    Mode choices[9];         // best, descending viable rates, original BIOS
    unsigned count;
};
inline bool carries(unsigned rate, unsigned lanes, unsigned clk, unsigned bpp) {
    return uint64_t(clk)*bpp <= uint64_t(rate)*lanes*8000;
}
inline bool faster(const Timing &a, const Timing &b) {
    unsigned x = XifbPanel::hz16(a), y = XifbPanel::hz16(b);
    return x > y && !XifbPanel::near(x,y,10);
}
inline unsigned delayMs(unsigned vbt, unsigned reg, unsigned spec) {
    unsigned units = larger(vbt,reg);
    return units ? ceilDiv(units,10) : spec;
}
template<class Io> Plan plan(const Panel &p, const Registers &r) {
    Plan q{};
    auto refuse = [&](Why why) { q.why = why; return q; };
    if (!p.meteorLake || !p.c10 || p.version != 14) return refuse(Why::Platform);
    if (p.port) return refuse(Why::Port);
    const auto &b = r.boot;
    const auto &c = p.caps;
    unsigned lanes = c.maxLanes;
    if (b.why || r.unsupported || r.conf != Both || r.route != 0x10000000 ||
        (b.ddi & 0xff8cffff) != (0x8a000000 | ((b.lanes-1)<<1)) ||
        (r.misc & 224) != (((b.ddi >> 20 & 7) == 3 ? 4 : (b.ddi >> 20 & 7)) << 5) ||
        (r.tp & 0xc8000780) != 0x80000300 || !(r.buf & On) ||
        (r.portClock & 0xff00f503) != (((r.buf & 0x10000) ? 0x0f008500u : 0xf0008400u) |
                                        (r.portClock & 1)) ||
        ((r.portClock & 1) && !(p.spreadCaps & 1)) || r.buf == ~0u ||
        ((r.buf ^ b.ddi) & 14) || r.chicken == ~0u || b.lineTime == ~0u ||
        r.mbus == ~0u || ((r.mbus & On) && (r.other & Both)) ||
        r.source != pair(b.t.va,b.t.ha) || r.secondary & ~8u || r.cmtg == ~0u ||
        (r.secondary && !(r.cmtg & On)) || (r.vrr & 0x1fff0000) ||
        ((r.other & Both) && (r.other & Both) != Both) ||
        r.primary == ~0u || !(r.primary & On) || r.surface == ~0u ||
        r.pp == ~0u || (r.pp & 15) != 7 || (r.status & 0xb800000f) != 0x80000008 ||
        r.ppOn == ~0u || r.ppOff == ~0u || (r.aux & (On | 1u<<18)) != (1u<<18) ||
        r.pm0 == ~0u || !(r.pm0 & 48) || (r.pm1 & On) || p.peakBW > 65535)
        return refuse(Why::State);
    if ((lanes != 1 && lanes != 2 && lanes != 4) || b.lanes > lanes ||
        (b.lanes != 1 && b.lanes != 2 && b.lanes != 4) || !c.nRates || c.nRates > 8 ||
        p.interval > 4 || c.rev < 0x10 || c.rev > 0x20 || (p.laneCaps & 31) != lanes)
        return refuse(Why::Rate);
    if (!p.count || p.count > 8 || (p.maxBpp && (p.maxBpp < 18 || p.maxBpp > 48 || p.maxBpp%6)))
        return refuse(Why::Mode);
    unsigned fast = 0;
    for (unsigned i = 0; i < p.count; ++i) {
        Timing t = p.modes[i];
        if (!XifbPanel::finish(t) || t.ha != b.t.ha || t.va != b.t.va || t.ht > 16384 ||
            t.vt > 16384 || t.vt <= t.va+1 || t.hpol > 1 || t.vpol > 1 || t.clk%1000 ||
            t.mHz < 12000 || t.mHz > 1000000) return refuse(Why::Mode);
        if (XifbPanel::hz16(t) > XifbPanel::hz16(p.modes[fast])) fast = i;
    }
    auto mode = [&](unsigned i, unsigned rate) {
        const Timing &t = p.modes[i];
        unsigned max = t.vt-t.va-1;
        unsigned g = p.prefill[i];
        return Mode{t, rate, lanes, g && g < max ? g : max};
    };
    unsigned best = 0;
    bool bios = false;
    for (unsigned i = 0; i < c.nRates; ++i) {
        unsigned rate = c.kHz[i];
        if (!rate || (i && rate <= c.kHz[i-1])) return refuse(Why::Rate);
        if (!Phy<Io>::supports(rate) || (p.vbtLimit && rate > p.vbtLimit)) continue;
        if (!p.table && rate != 162000 && rate != 270000 && rate != 540000 && rate != 810000)
            return refuse(Why::Rate);
        if (rate == b.linkKHz) bios = true;
        if (!best && carries(rate,lanes,p.modes[fast].clk,larger(b.bpp,p.maxBpp))) best = rate;
    }
    if (!bios || !carries(b.linkKHz,b.lanes,b.t.clk,b.bpp)) return refuse(Why::Rate);
    if (!best) return refuse(Why::Dsc);
    q.choices[q.count++] = mode(fast,best);
    for (auto k : clocks)
        if (r.cd == k.ctl() && k.squashed(r.squash) && (r.pll & 0xc0c000ff) == (Both|k.ratio))
            q.current = k;
    if (!q.current.khz || (r.ref >> 29) != 2) return refuse(Why::State);
    for (auto k : clocks)
        if (k.khz >= q.current.khz && k.khz*2000 >= p.modes[fast].clk &&
            (!(r.other & Both) || k.ratio == q.current.ratio)) { q.target = k; break; }
    if (!q.target.khz) return refuse(Why::Clock);
    for (unsigned j = c.nRates; j; --j) {
        unsigned rate = c.kHz[j-1];
        if (rate >= best || !Phy<Io>::supports(rate) || rate == b.linkKHz) continue;
        unsigned pick = p.count;
        for (unsigned i = 0; i < p.count; ++i)
            if (carries(rate,lanes,p.modes[i].clk,b.bpp) && p.modes[i].clk <= q.target.khz*2000 &&
                (pick == p.count || XifbPanel::hz16(p.modes[i]) > XifbPanel::hz16(p.modes[pick]))) pick = i;
        // A slower rate has to show more than the firmware does. The clock read from M/N is a little below the EDID's.
        if (pick < p.count && faster(p.modes[pick],b.t)) q.choices[q.count++] = mode(pick,rate);
    }
    q.choices[q.count++] = {b.t,b.linkKHz,b.lanes,b.t.vt-b.t.va-1};
    unsigned cycle = (r.pp>>4)&31;
    auto v = p.vbt;
    if (v.up > 65535 || v.lightOn > 65535 || v.lightOff > 65535 || v.down > 65535 ||
        v.cycle > 65535 || b.t.vt <= b.t.va+1) return refuse(Why::State);
    q.ms = {delayMs(v.up,r.ppOn>>16 & 8191,210), delayMs(v.lightOn,r.ppOn & 8191,50),
            delayMs(v.lightOff,r.ppOff & 8191,50), delayMs(v.down,r.ppOff>>16 & 8191,500),
            delayMs(v.cycle,cycle ? (cycle-1)*1000 : 0,510)};
    unsigned wm[9]{}, bootWm[9]{};
    if (!watermarks(r,q.choices[0].t,wm) || !watermarks(r,b.t,bootWm)) return refuse(Why::Planes);
    return q;
}

struct Backlight {
    void *context;
    void (*off)(void *);
    void (*on)(void *);
};

template<class Io> struct Engine {
    Io &io;
    const Panel &p;
    const Registers &r;
    const Plan &q;
    Backlight light;
    Phy<Io> phy{io};
    Clock clock = q.current;
    bool lit = true, hasPlanes = true, hasPll = true, hasDdi = true;
    bool powered = true, clockUnknown = false;
    bool linkUp = true;                      // trained, and the panel was not told to sleep since
    bool lenient = false;                    // on the way back from the dark: a register that only tunes may keep its value
    unsigned pllRate = 0;                    // what the PLL was started at last
    bool unseen = false;                     // the panel stopped answering afterwards: only the frame counter speaks for the picture
    bool touched = false;                    // stop() has begun once: since then nobody but this code answers for the link
    uint64_t lastOff = 0, lastOn = 0;
    const Mode *now = nullptr;               // the mode started last; nullptr: the firmware's own start
    const Mode *proven = nullptr;            // a mode other than the firmware's that has shown a picture

    void begin() {                           // p, r and q are filled in, the firmware's picture is up
        clock = q.current; now = proven = nullptr;
        lit = hasPlanes = hasPll = hasDdi = powered = linkUp = true; clockUnknown = unseen = lenient = false; pllRate = r.boot.linkKHz;
        lastOff = lastOn = 0;
    }
    void bits(unsigned reg, unsigned clear, unsigned set) {
        io.wr(reg,(io.rd(reg) & ~clear) | set);
    }
    bool wait(unsigned reg, unsigned mask, unsigned value, unsigned us, unsigned step = 10) {
        for (unsigned n = 0; n <= us/step; ++n) {
            unsigned v = io.rd(reg);
            if (v == ~0u) return false;
            if ((v & mask) == value) return true;
            if (n < us/step) io.us(step);
        }
        return false;
    }
    void remaining(uint64_t start, unsigned ms) {
        uint64_t elapsed = io.nowUs() - start;
        if (elapsed < ms*1000u) io.ms(ceilDiv(ms*1000u-elapsed,1000));
    }
    bool aux(unsigned addr, const uint8_t *data, unsigned n, uint8_t *read = nullptr) {
        using namespace XifbEdp;
        unsigned size = read ? 4 : n+4;
        if (!n || n > (read ? 16u : 5u) || addr > 0xfffff) return false;
        for (unsigned retry = 0; retry < 3; ++retry) {
            if (retry) io.us(addr == 0x600 ? 1000 : 500);
            if (!phy.held()) return false;
            if ((io.rd(kAuxCtl) & (On | 1u<<18)) != (1u<<18)) continue;
            io.wr(kAuxData,(read ? 0x90000000u : On) | (addr<<8) | (n-1));
            for (unsigned i = 0; !read && i < n; i += 4) {
                unsigned v = 0;
                for (unsigned j = 0; j < 4 && i+j < n; ++j) v |= unsigned(data[i+j]) << (24-8*j);
                io.wr(kAuxData+4+i,v);
            }
            io.wr(kAuxCtl,On | 7u<<28 | 3u<<26 | 1u<<25 | size<<20 | 1u<<19 | 17u<<5 | 31u);
            if (!wait(kAuxCtl,On,0,10000,50)) continue;
            unsigned s = io.rd(kAuxCtl);
            if (s & On) return false;
            io.wr(kAuxCtl,s | 1u<<30 | 1u<<28 | 1u<<25);
            unsigned reply = read ? n+1 : 1;
            if ((s & (Live | 1u<<28 | 1u<<25 | 31u<<20)) != (Live | reply<<20) ||
                (io.rd(kAuxData) & 0xf0000000)) continue;
            if (read) for (unsigned i = 1; i <= n; ++i)
                read[i-1] = uint8_t(io.rd(kAuxData+(i & ~3u)) >> (24-8*(i%4)));
            return true;
        }
        return false;
    }
    bool get(unsigned addr, uint8_t *data, unsigned n) { return aux(addr,nullptr,n,data); }
    bool put(unsigned addr, uint8_t value) { return aux(addr,&value,1); }
    bool source() {                          // Intel's OUI, as intel_dp_init_source_oui()
        uint8_t old[3], oui[] = {0,0xaa,1};
        return (get(0x300,old,3) && !old[0] && old[1] == oui[1] && old[2] == oui[2]) || aux(0x300,oui,3);
    }
    bool edge(unsigned &frame) {
        for (unsigned i = 0; i < 5000; ++i) {
            io.us(20);
            unsigned count = io.rd(0x70040);
            if (count == ~0u || frame == ~0u) return false;
            if (count != frame) { frame = count; return true; }
        }
        return false;
    }
    Why link(unsigned lanes) {
        uint8_t st[3];
        // A picture whose link trained is worth more than one more look at it: without AUX it could never be trained again.
        if (!get(0x202,st,3)) { unseen = linkUp; return linkUp ? Why::Ok : Why::Aux; }
        unseen = false;
        return XifbEdp::linkOk(st,lanes) ? Why::Ok : Why::Link;
    }
    Why check(const Mode &m) {
        if (io.rd(0x70008) != Both || io.rd(0x70180) != r.primary ||
            io.rd(0x7019c) != r.surface || (io.rd(0x64004) & 0x30000080) != 0x30000000 ||
            !(io.rd(0x64000) & On) || !(io.rd(0x60400) & On)) return Why::Link;
        Why status = link(m.lanes);
        if (status != Why::Ok) return status;
        unsigned f = io.rd(0x70040);
        if (!edge(f)) return Why::Frames;
        unsigned first = f;
        uint64_t start = io.nowUs();
        if (!edge(f) || !edge(f)) return Why::Frames;
        uint64_t elapsed = io.nowUs()-start;
        if ((io.rd(0x701ac) ^ r.surface) & 0xfffff000) return Why::Planes;
        if (elapsed > 300000 || f-first > 32 ||
            !XifbPanel::near(elapsed*m.t.clk,uint64_t(f-first)*XifbPanel::pixels(m.t)*1000000,100))
            return Why::Frames;
        return link(m.lanes);
    }

    bool planes(bool on) {
        hasPlanes = true; // A failed enable may still latch on the next frame.
        unsigned ctl = on ? r.primary : r.primary & ~On;
        io.wr(0x70180,ctl);
        io.wr(0x7019c,r.surface);
        if (io.rd(0x70180) != ctl || io.rd(0x7019c) != r.surface) return false;
        hasPlanes = on;
        return true;
    }
    bool darken() {
        if (!lit) return true;
        bits(0xc7204,4,0);
        if (io.rd(0xc7204) & 4) return false;
        io.ms(q.ms.lightOff);
        light.off(light.context);
        lit = false;
        return true;
    }
    bool illuminate() {
        remaining(lastOn,q.ms.lightOn);
        if (!phy.held() || io.rd(0x70008) != Both || io.rd(0x70180) != r.primary ||
            (io.rd(0x640e0) & 0xff000000) != (r.portClock & 0xff000000)) return false;
        light.on(light.context);
        lit = true;
        bits(0xc7204,0,4);
        return (io.rd(0xc7204) & 15) == 7;
    }
    Why stop() {
        if (!phy.held()) return Why::Power;
        touched = true;
        if (io.rd(0x60420) & On) bits(0x60420,On,0);
        if (io.rd(0x60420) & On) return Why::Vrr;
        if (!wait(0x6042c,1u<<27,0,1000000,100)) return Why::Vrr;
        bits(0x60a70,On,0);
        if (io.rd(0x60a70) & On) return Why::Vrr;
        if (hasPlanes) {
            if (!planes(false)) return Why::Planes;
            unsigned frame = io.rd(0x70040);
            // No frame will come from a stream that a sleep took, or that stands still while nothing is shown anyway.
            if ((io.rd(0x70008) & Live) && !edge(frame) && !lenient) { hasPlanes = true; return Why::Planes; }
        }
        if (!darken()) return Why::Power;
        if (!phy.held()) return Why::Power;
        if (io.rd(0x70008) & Both) {
            bits(0x70008,On,0);
            bits(0x604e0,1u<<23,0);
        }
        if (!wait(0x70008,Both,0,100000,50)) return Why::Transcoder;
        // No DDI, PHY, AUX D3 or clock teardown above the live-status barrier.
        if (hasDdi || io.rd(0x46140)) {
            io.wr(0x60404,0);
            if (io.rd(0x60404)) return Why::Transcoder;
            // intel_cmtg.c:230. Never revisit CMTG after removing its clock.
            unsigned mux = io.rd(0x46160) & 0xe0000000;
            if (mux) {
                if (mux != On || io.rd(0x640e0) != r.portClock) return Why::Transcoder;
                if (io.rd(0x6fa88) & 0x80800000) bits(0x6fa88,On,0);
                if (!wait(0x6fa88,0x80800000,0,50000)) return Why::Transcoder;
                bits(0x46160,0xe0000000,0);
            }
            if (io.rd(0x46160) & 0xe0000000) return Why::Transcoder;
            bits(0x60400,0xff000000,0);
            io.wr(0x60200,0);
            if ((io.rd(0x60400) & 0xff000000) || io.rd(0x60200)) return Why::Buffer;
            // The training control is needed to come back, and no picture is lost by trying it here.
            unsigned tp = io.rd(0x60540);
            if (linkUp && (tp & On)) {
                io.wr(0x60540,(tp & ~0x700u) | 0x200);
                if (io.rd(0x60540) != ((tp & ~0x700u) | 0x200)) return Why::Buffer;
            }
            if (p.caps.rev >= 0x11 && powered) {
                uint8_t st;
                // A panel may refuse to sleep. One that is silent could not be trained again: stop while its link still runs.
                if (!put(0x600,2) && linkUp && !get(0x202,&st,1)) return Why::Aux;
                linkUp = false;
            }
            if (!phy.held() || !wait(0x64010,On,0,10000,50)) return Why::Aux;
            linkUp = false;
            if (hasDdi && !phy.disable()) return Why::Buffer;
            io.wr(0x60540,0);
            if (io.rd(0x60540) & On) return Why::Buffer;
            io.wr(0x46140,0);
            if (io.rd(0x46140)) return Why::Buffer;
            hasDdi = false;
        }
        if (powered) {
            uint64_t then = io.nowUs();
            if (!phy.held() || (io.rd(0x64010) & On)) return Why::Power;
            bits(0xc7204,15,0);
            if (io.rd(0xc7204) & 15) return Why::Power;
            if (!wait(0xc7200,0xb0000000,0,(q.ms.down+500)*1000,100)) return Why::Power;
            remaining(then,q.ms.down);
            lastOff = io.nowUs();
            powered = false;
        }
        if (hasPll && !phy.down()) return Why::Pll;
        hasPll = false;
        return Why::Ok;
    }
    bool powerOn() {
        // Linux also rounds the effective cycle up when programming PPS hardware.
        remaining(lastOff,ceilDiv(q.ms.cycle,100)*100);
        if (!wait(0xc7200,0xb800000f,0,1000000,100)) return false;
        unsigned gate = io.rd(0xc2020);
        if (!phy.held() || gate == ~0u) return false;
        io.wr(0xc2020,gate | (1u<<29));
        powered = true;
        uint64_t then = io.nowUs();
        bits(0xc7204,0,3);
        bool ok = (io.rd(0xc7204) & 15) == 3 && wait(0xc7200,0xb000000f,On|8,(q.ms.up+500)*1000,100);
        io.wr(0xc2020,gate);
        if (ok) remaining(then,q.ms.up);
        lastOn = io.nowUs();
        return ok && phy.held();
    }
    bool pmIdle() {
        return wait(0x45234,On,0,10000) && wait(0x46440,1u<<26,0,10000);
    }
    bool demand(unsigned rate, bool pre) {
        if (!phy.held() || !pmIdle()) return false;
        unsigned a = io.rd(0x45230), b = io.rd(0x45234);
        if (a == ~0u || b & On) return false;
        unsigned count = (r.other & Both) ? 2 : 1;
        rate = larger(rate,r.hdmi);
        unsigned volt = larger(clock.voltage, q.target.voltage);
        volt = larger(volt,rate > 594000 ? 1 : 0);
        unsigned slices = 0;
        for (unsigned mask = r.slices; mask; mask >>= 1) slices += mask & 1;
        unsigned bw = pre || !p.peakBW || (r.other & Both) ? 65535u : larger(p.peakBW,r.pm0>>16);
        unsigned x = (a & 0x8008) | (bw<<16) | (larger(slices > 3 ? 3 : slices,(a>>4)&3)<<4);
        unsigned y = (b & 0x80088) | 0x70;
        x |= larger(volt,larger((r.pm0>>12)&7,(a>>12)&7))<<12;
        x |= larger(count,larger((r.pm0>>6)&3,(a>>6)&3))<<6;
        x |= larger(count,larger(r.pm0&7,a&7));
        y |= larger(ceilDiv(q.target.khz,1000),larger((r.pm1>>20)&2047,(b>>20)&2047))<<20;
        y |= larger(ceilDiv(rate,1000),larger((r.pm1>>8)&2047,(b>>8)&2047))<<8;
        y |= larger(count+1,larger(r.pm1&7,b&7));
        if (a != x) io.wr(0x45230,x);
        if (b != y) io.wr(0x45234,y);
        if (a != x || b != y) {
            if (io.rd(0x45230) != x || io.rd(0x45234) != y) return false;
            io.wr(0x45234,y | On);
            if (!pmIdle()) return false;
        }
        return io.rd(0x45230) == x && io.rd(0x45234) == y;
    }
    bool clockMatches(Clock to) {
        return !clockUnknown && (io.rd(0x46070) & 0xc0c000ff) == (Both|to.ratio) &&
               to.squashed(io.rd(0x46008)) && io.rd(0x46000) == to.ctl();
    }
    bool setClock(Clock to) {
        if (!phy.held() || (io.rd(0x70008) & Both)) return false;
        unsigned pll = io.rd(0x46070);
        if ((pll & 0xc0c00000) != Both) return false;
        bool crawl = clockUnknown || (pll & 255) != to.ratio;
        if ((io.rd(0x71008) | io.rd(0x72008) | io.rd(0x73008)) & Both) {
            if (crawl || to.khz < clock.khz || to.ctl() < io.rd(0x46000) ||
                (to.wave && !clock.squashed(io.rd(0x46008)) &&
                 !to.squashed(io.rd(0x46008)))) return false;
        }
        if (crawl) {
            if (!clocks[2].squashed(io.rd(0x46008))) return false;
            clockUnknown = true;
            unsigned v = On | to.ratio;
            io.wr(0x46070,v);
            io.wr(0x46070,v | (1u<<23));
            bool ack = wait(0x46070,Live | 1u<<22,Live | 1u<<22,1000);
            io.wr(0x46070,v);
            if (!ack || !wait(0x46070,0xc0c000ff,Both|to.ratio,1000)) return false;
            clockUnknown = false;
        }
        io.wr(0x46008,to.squash());
        if (io.rd(0x46008) != to.squash()) return false;
        io.wr(0x46000,to.ctl());
        if (!clockMatches(to)) return false;
        clock = to;
        return true;
    }
    Why prepare(unsigned rate, bool bios) {
        if (!phy.held() || (io.rd(0x71008) & Both) != (r.other & Both) ||
            ((io.rd(0x72008) | io.rd(0x73008)) & Both) ||
            io.rd(0x4438c) != r.mbus) return Why::Clock;
        if (!demand(rate,true)) return Why::Demand;
        Clock to = bios && !(r.other & Both) ? q.current : q.target;
        if (clockUnknown || (io.rd(0x46070)&255) != to.ratio) {
            if ((!clocks[2].squashed(io.rd(0x46008)) || to.wave) && !setClock(clocks[2])) return Why::Clock;
        }
        if (!clockMatches(to) && !setClock(to)) return Why::Clock;
        clock = to;
        unsigned ratio = (r.mbus & On) ? 4 : 2;
        for (unsigned i = 0; i < 4; ++i) {
            unsigned a = dbuf[i], v = io.rd(a);
            // Only the slices of this plane count. A sleep may switch off the others, and the external output switches them.
            const bool ours = i >= (r.ddb & 8191)/1024 && i <= (r.ddb >> 16 & 8191)/1024;
            if (ours && v != ~0u && !(v & Live)) {
                io.wr(a,v | On);
                if (!wait(a,Live,Live,2000)) return Why::Clock;
                v = io.rd(a);
            }
            if (v == ~0u || (ours && (v & Both) != Both)) return Why::Clock;
            unsigned next = (v & ~(7u<<16)) | ((ratio-1)<<16);
            if (next != v) io.wr(a,next);
            if (io.rd(a) != next && !lenient) return Why::Clock;
        }
        return Why::Ok;
    }

    Why phase(unsigned lanes, bool eq, uint8_t packet[5]) {
        if (!aux(0x102,packet,lanes+1)) return Why::Aux;
        unsigned tries = eq ? 5 : p.caps.rev >= 0x14 ? 10 : 80;
        unsigned delay = p.interval && (eq || p.caps.rev < 0x14) ? 4000*p.interval : eq ? 400 : 100;
        unsigned same = 1, previous = 0;
        uint64_t began = io.nowUs();
        for (unsigned attempt = 0; attempt < tries; ++attempt) {
            // Leave room for 80 legacy intervals of 16 ms, bound a stalling bus.
            if (io.nowUs()-began >= 2000000) break;
            if (delay >= 1000) io.ms(delay/1000); else io.us(delay);
            uint8_t st[6];
            if (!get(0x202,st,6)) return Why::Aux;
            bool cr = true, maximum = true;
            for (unsigned i = 0; i < lanes; ++i) {
                if (!(st[i/2] & (1u << (4*(i%2))))) cr = false;
                if (!(packet[1+i] & 4)) maximum = false;
            }
            if (eq && !cr) return Why::Recovery;
            if (eq ? XifbEdp::linkOk(st,lanes) : cr) return Why::Ok;
            if (!eq && (same == 5 || maximum)) break;
            bool changed = false;
            unsigned requests = 0;
            for (unsigned i = 0; i < lanes; ++i) {
                unsigned req = (st[4+i/2] >> (4*(i%2))) & 15;
                unsigned e = req>>2, v = req&3;
                if (v+e > 3) v = 3-e;
                uint8_t set = uint8_t(v | (e<<3) | (v == 3 ? 4 : 0) | (e == 3 ? 32 : 0));
                requests |= req << (4*i);
                changed |= packet[i+1] != set;
                packet[i+1] = set;
            }
            same = requests == previous ? same+1 : 1;
            previous = requests;
            if (changed && !phy.levels(packet+1,lanes)) return Why::Buffer;
            if (!aux(0x103,packet+1,lanes)) return Why::Aux;
        }
        return eq ? Why::Equalize : Why::Recovery;
    }
    Why train(const Mode &m) {
        bool enhanced = p.caps.rev >= 0x11 && (p.laneCaps & 128);
        unsigned tp = On | (enhanced ? 1u<<18 : 0);
        io.wr(0x60540,tp);
        if (io.rd(0x60540) != tp) return Why::Buffer;
        hasDdi = true;
        if (!phy.enable(m.lanes)) return Why::Buffer;
        uint8_t index = 8;
        if (p.table) {
            uint8_t rates[16];
            if (!get(0x10,rates,16)) return Why::Aux;
            for (unsigned i = 0; i < p.caps.nRates; ++i) {
                unsigned rate = (rates[i*2] | rates[i*2+1]<<8)*20u;
                if (rate != p.caps.kHz[i]) return Why::Rate;
                if (rate == m.rate) index = uint8_t(i);
            }
            if (index == 8) return Why::Rate;
        }
        unsigned hz = (m.t.mHz+500)/1000;
        bool variable = p.minHz && p.minHz < p.maxHz && hz >= p.minHz && hz <= p.maxHz;
        uint8_t config[] = {uint8_t(variable ? 128 : 0),1};
        if (!aux(0x107,config,2)) return Why::Aux;
        uint8_t bw[] = {uint8_t(m.rate/27000),uint8_t(m.lanes | (enhanced ? 128 : 0))};
        if (p.table ? (!put(0x101,bw[1]) || !put(0x115,index)) : !aux(0x100,bw,2)) return Why::Aux;
        uint8_t packet[5] = {0x21};
        Why why = phase(m.lanes,false,packet);
        if (why == Why::Ok) {
            bool four = (p.spreadCaps & 128) && p.caps.rev >= 0x14;
            bool three = (p.laneCaps & 64) && p.caps.rev >= 0x12;
            unsigned pattern = tp | (four ? 0x500 : three ? 0x400 : 0x100);
            io.wr(0x60540,pattern);
            if (io.rd(0x60540) != pattern) return Why::Buffer;
            packet[0] = four ? 7 : three ? 0x23 : 0x22;
            why = phase(m.lanes,true,packet);
        }
        if (!put(0x102,0)) return Why::Aux;
        if (why != Why::Ok) return why;
        io.wr(0x60540,tp | 0x200);
        if (!wait(0x60544,1u<<25,1u<<25,2000)) return Why::Idle;
        io.wr(0x60540,tp | 0x300);
        return io.rd(0x60540) == (tp | 0x300) ? Why::Ok : Why::Idle;
    }
    Why timings(const Mode &m, bool bios, unsigned func) {
        const auto &t = m.t;
        const auto &b = r.boot;
        now = &m;
        unsigned khz = t.clk/1000;
        unsigned lm = unsigned(uint64_t(khz)*0x80000/m.rate);
        unsigned data = ceilDiv(uint64_t(khz)*b.bpp,8);
        unsigned dm = 0x7e000000 | unsigned(uint64_t(data)*0x800000/(m.rate*m.lanes));
        io.wr(0x60410,1 | ((b.bpp/6-3)<<5));
        io.wr(0x6001c,pair(t.va,t.ha));
        io.wr(0x60030,bios ? b.dm : dm);
        io.wr(0x60034,bios ? b.dn : 0x800000);
        io.wr(0x60040,bios ? b.lm : lm);
        io.wr(0x60044,bios ? b.ln : 0x80000);
        io.wr(0x6007c,1);
        io.wr(0x60028,0);
        io.wr(0x60000,pair(t.ha,t.ht));
        io.wr(0x60004,pair(t.ha,t.ht));
        io.wr(0x60008,pair(t.hss,t.hse));
        io.wr(0x6000c,pair(t.va,t.vt));
        io.wr(0x60010,pair(1,t.vt));
        io.wr(0x60014,pair(t.vss,t.vse));
        io.wr(0x6002c,0);
        bits(0x604e0,3u<<27,0);
        unsigned line = ceilDiv(t.ht*8000,khz);
        unsigned lt = bios ? b.lineTime : line > 511 ? 511 : line;
        io.wr(0x45270,lt);
        if ((io.rd(0x45270) != lt && !lenient) || io.rd(0x60030) != (bios ? b.dm : dm) ||
            io.rd(0x60034) != (bios ? b.dn : 0x800000) ||
            io.rd(0x60040) != (bios ? b.lm : lm) || io.rd(0x60044) != (bios ? b.ln : 0x80000))
            return Why::Mode;
        unsigned wm[9]{};
        if (!watermarks(r,t,wm) || io.rd(0x7027c) != r.ddb) return Why::Planes;
        for (unsigned i = 0; i < 9; ++i) {
            io.wr(wmRegs[i],wm[i]);
            if (io.rd(wmRegs[i]) != wm[i] && !lenient) return Why::Planes;
        }
        if (!(io.rd(wmRegs[0]) & On)) return Why::Planes;
        io.wr(0x60404,0);
        io.wr(0x60400,func | On);
        if (io.rd(0x60400) != (func | On)) return Why::Buffer;
        io.wr(0x60434,t.vt-1);
        io.wr(0x60424,t.vt-1);
        io.wr(0x60438,t.vt-1);
        io.wr(0x60420,0x20000000 | m.guard);
        io.wr(0x60078,((t.vt-t.vse)<<16) | (t.vt-t.vss));
        bits(0x604e0,16,1u<<15);
        if (io.rd(0x60410) != (1 | ((b.bpp/6-3)<<5)) || io.rd(0x60028) || io.rd(0x6002c) ||
            io.rd(0x60000) != pair(t.ha,t.ht) || io.rd(0x60004) != pair(t.ha,t.ht) ||
            io.rd(0x60008) != pair(t.hss,t.hse) || io.rd(0x6000c) != pair(t.va,t.vt) ||
            io.rd(0x60010) != pair(1,t.vt) || io.rd(0x60014) != pair(t.vss,t.vse) ||
            io.rd(0x6001c) != pair(t.va,t.ha)) return Why::Mode;
        if (!lenient && ((io.rd(0x604e0) & ((3u<<27) | (1u<<15) | 16)) != 1u<<15 || io.rd(0x6007c) != 1 ||
            io.rd(0x60420) != (0x20000000 | m.guard) || io.rd(0x60434) != t.vt-1 ||
            io.rd(0x60424) != t.vt-1 || io.rd(0x60438) != t.vt-1 ||
            io.rd(0x60078) != (((t.vt-t.vse)<<16) | (t.vt-t.vss)))) return Why::Mode;
        Why state = link(m.lanes);
        if (state != Why::Ok) return state;
        if (!phy.held() || !clockMatches(clock) || !(io.rd(0x64000) & On) ||
            (io.rd(0x64004) & 0x30000080) != 0x30000000 ||
            (io.rd(0x60540) & 0x80000780) != 0x80000300 ||
            !wait(0x640e0,0xff000000,r.portClock & 0xff000000,20)) return Why::Buffer;
        io.wr(0x70008,On);
        if (!wait(0x70008,Both,Both,100000,50)) return Why::Transcoder;
        if (!planes(true)) return Why::Planes;
        return check(m);
    }
    Why start(const Mode &m, bool bios) {
        Why why = prepare(m.rate,bios);
        if (why != Why::Ok) return why;
        if (!powerOn()) return Why::Power;
        hasPll = true; pllRate = m.rate;
        if (!phy.up(m.rate,m.lanes,r.portClock & 1)) return Why::Pll;
        io.wr(0x46140,0x10000000);
        if (io.rd(0x46140) != 0x10000000) return Why::Buffer;
        bits(0xc7204,0,8);
        if ((io.rd(0xc7204) & 15) != 11) return Why::Power;
        return picture(m,bios,true);
    }
    // Panel powered, PLL and route on, transcoder off: train the link unless it still runs, then the stream, the plane, the light.
    Why picture(const Mode &m, bool bios, bool fresh) {
        unsigned func = 0x0a000000 | (r.boot.ddi & 0x700000) | (m.t.hpol<<16) |
                        (m.t.vpol<<17) | ((m.lanes-1)<<1);
        io.wr(0x60400,func);
        if ((io.rd(0x60400) & ~On) != func) return Why::Buffer;
        Why why;
        if (fresh) {
            if (p.caps.rev >= 0x11) {
                (void)source();
                if (!put(0x600,1)) return Why::Aux;
            }
            why = train(m);
            if (why != Why::Ok) return why;
            linkUp = true;
        } else {
            unsigned tp = (io.rd(0x60540) & ~0x700u) | 0x300;
            io.wr(0x60540,tp);
            if (io.rd(0x60540) != tp) return Why::Buffer;
        }
        Why state = link(m.lanes);
        if (state != Why::Ok) { linkUp = false; return state; }
        why = timings(m,bios,func);
        if (why != Why::Ok) return why;
        if (!demand(m.rate,false)) return Why::Demand;
        bits(0xc7204,8,0);
        if (!illuminate()) return Why::Power;
        why = check(m);
        if (why != Why::Ok) { linkUp = false; if (phy.held() && !darken()) return Why::Power; }
        return why;
    }
    // A shutdown that cannot finish is undone: the picture that was there comes back from whatever is still on.
    struct Before { unsigned chicken, vrr, push; };
    Before before() { return {io.rd(0x604e0),io.rd(0x60420),io.rd(0x60a70)}; }
    bool undo(const Mode &m, const Before &b) {
        if (!phy.held()) return false;
        if (io.rd(0x70008) & Live) {
            io.wr(0x604e0,b.chicken);
            io.wr(0x70008,Both);
            io.wr(0x60420,b.vrr);
            io.wr(0x60a70,b.push);
            if (planes(true) && check(m) == Why::Ok && (lit || illuminate())) return true;
            return false;
        }
        return resume(m);
    }
    // The transcoder is off, the PLL still runs at this mode's rate.
    bool resume(const Mode &m) {
        if (!phy.held() || !hasPll || pllRate != m.rate || (io.rd(0x70008) & Both) ||
            (io.rd(0x640e0) & 0xff000000) != (r.portClock & 0xff000000)) return false;
        const bool bios = &m == &q.choices[q.count-1];
        if (prepare(m.rate,bios) != Why::Ok) return false;
        if (powered ? (io.rd(0xc7200) & 0xb000000f) != (On|8) : !powerOn()) return false;
        io.wr(0x46140,0x10000000);
        if (io.rd(0x46140) != 0x10000000) return false;
        hasDdi = true;
        io.wr(0x64030,m.rate);               // a PLL stop that failed half way has cleared it and put the lanes to sleep
        if ((io.rd(0x64008) & 0xff0000) != 0x220000 && !phy.power(2)) return false;
        bool fresh = !linkUp || link(m.lanes) != Why::Ok;
        if (fresh && (io.rd(0x64000) & On)) (void)phy.disable();
        return picture(m,bios,fresh) == Why::Ok;
    }
    // The AUX channel's power request away and back; i915 waits a fixed 600 us, the status bit is no sign of readiness.
    void auxPower(bool cycle) {
        unsigned v = io.rd(0x64010) & ~0xd2000000u;
        if (cycle) { io.wr(0x64010,v & ~(1u<<19)); io.us(30); }
        io.wr(0x64010,v | 1u<<19);
        io.us(600);
        (void)wait(0x64010,1u<<18,1u<<18,1000);
    }
    // What the start of a picture expects to find and does not write otherwise, in case a sleep took it: the plane's shape and its
    // share of the buffer, the pipe's depth, the order of the lanes.
    void shape() {
        const unsigned regs[][2] = {{0x70188,r.stride},{0x70190,r.size},{0x7027c,r.ddb},{0x70030,r.misc}};
        for (auto &x : regs) if (io.rd(x[0]) != x[1]) io.wr(x[0],x[1]);
        const unsigned buf = io.rd(0x64000);
        if (!(buf & On) && ((buf ^ r.buf) & 0x10000)) io.wr(0x64000,buf ^ 0x10000);
    }
    // Is there certainly no picture? The stream does not run, the panel has no power, or it says twice that its link is lost, as
    // i915 asks. A silent panel may well show one. What is gone has to be trained again, whatever the panel answers. It sleeps
    // while it waits for a frame: this is asked again and again as long as the driver runs.
    bool gone() {
        uint8_t st[3];
        bool stream = false;
        if ((io.rd(0x70008) & Both) == Both && (io.rd(0x64000) & On) && (io.rd(0x60400) & On) && (io.rd(0xc7200) & On)) {
            const unsigned frame = io.rd(0x70040);
            for (unsigned i = 0; !stream && i < 5; ++i) { io.ms(50); stream = io.rd(0x70040) != frame; }
        }
        for (unsigned i = 0; stream && i < 2; ++i) {
            if (i) io.ms(20);
            if (!get(0x202,st,3) || XifbEdp::linkOk(st,now ? now->lanes : r.boot.lanes)) return false;
        }
        linkUp = false;
        return true;
    }
    // Everything the way back needs, tried while the picture is up. m: the mode that runs. Nothing here changes the picture:
    // i915 reads the PLL through the message bus of a running port at start, too, and sets the panel's VDD bit at any time.
    // The PLL's words must be our table's before the first start only: they are what the way back writes.
    Why ready(const Mode &m, bool first) {
        uint8_t oui[] = {0,0xaa,1};
        if (!phy.held()) return Why::Power;
        // Written and read back: the source's name, which the start writes anyway.
        if (p.caps.rev >= 0x11 && (!aux(0x300,oui,3) || !get(0x300,oui,3) || oui[0] || oui[1] != 0xaa || oui[2] != 1)) return Why::Aux;
        Why why = check(m);
        if (why != Why::Ok || unseen) return unseen ? Why::Aux : why;
        if (!phy.runs(m.rate,r.portClock & 1,first)) return Why::Pll;
        unsigned pp = io.rd(0xc7204), gate = io.rd(0xc2020);
        if (pp == ~0u || gate == ~0u) return Why::Power;
        auto takes = [&](unsigned reg, unsigned v) { io.wr(reg,v); return io.rd(reg) == v; };
        const bool on = takes(0xc7204,pp | 8), off = takes(0xc7204,pp) || takes(0xc7204,pp);
        const bool open = takes(0xc2020,gate ^ 1u<<29), shut = takes(0xc2020,gate) || takes(0xc2020,gate);
        if (!on || !off || !open || !shut) return Why::Power;
        // The larger of both power requests, before the light goes off.
        return demand(larger(q.choices[0].rate,q.choices[q.count-1].rate),true) ? Why::Ok : Why::Demand;
    }
    // Back to the firmware's mode, from the picture that start() made or from a dark panel. May be called again and again.
    // Bios: the firmware's picture. Unchanged: the picture of before goes on. Fastest: only the other mode came up, from
    // the dark. Off, Held: dark, as in run(). shown: there is a picture to lose, gone() has just been asked.
    Result back(bool shown) {
        const Mode &home = q.choices[q.count-1], &other = proven ? *proven : q.choices[0];
        const bool showed = shown && lit && now;
        if (showed) {
            Why why = ready(*now,false);
            if (why != Why::Ok) return {State::Unchanged,why,now->rate,now->t.clk};
        }
        const Before b = before();
        lenient = !showed;
        Why last = Why::Ok;
        for (unsigned tries = 0; ; ++tries) {
            Why why = stop();
            if (why != Why::Ok) why = stop();
            if (why != Why::Ok) {
                if (!tries && showed) return {undo(*now,b) ? State::Unchanged : State::Held,why,now->rate,now->t.clk,tries};
                if (resume(home)) return {State::Bios,why,home.rate,home.t.clk,tries+1};
                if (resume(other)) return {State::Fastest,why,other.rate,other.t.clk,tries+1};
                return {State::Held,why,0,0,tries};
            }
            if (tries == 4) break;                                   // everything is off, in order
            if (last == Why::Aux) auxPower(true);
            // A register that keeps the other mode's value lets only that mode come up, and any picture is better than none.
            const Mode &m = tries == 2 ? other : home;
            why = start(m,&m == &home);
            if (why == Why::Ok) return {&m == &home ? State::Bios : State::Fastest,last,m.rate,m.t.clk,tries+1};
            last = why;
            lenient = true;
        }
        return {State::Off,last,0,0,4};
    }
    Result run() {
        const auto &b = r.boot;
        const Mode &top = q.choices[0];
        uint8_t status[3];
        if (!get(0x202,status,3))
            return {State::Unchanged,Why::Aux,b.linkKHz,b.t.clk};
        if (b.linkKHz == top.rate && b.lanes == top.lanes && !r.secondary && !(r.vrr & On) &&
            (io.rd(0x70240) & On) && clock.khz == q.target.khz && XifbPanel::sameFrame(b.t,top.t) &&
            XifbPanel::near(b.t.clk,top.t.clk,10) && check(top) == Why::Ok)
            return {State::Fastest,Why::Ok,b.linkKHz,top.t.clk};
        const Before was = before();
        if (was.push == ~0u) return {State::Refused,Why::Vrr};
        const Why fit = ready(q.choices[q.count-1],true);
        if (fit != Why::Ok || io.hurry()) return {State::Unchanged,fit,b.linkKHz,b.t.clk};
        Why last = Why::Ok;
        uint64_t began = io.nowUs();
        unsigned tries = 0, i = 0;
        while (tries <= q.count+1) {
            Why why = stop();
            if (why != Why::Ok) {
                last = why;
                why = stop();
                if (why != Why::Ok) {
                    if (!tries && undo(q.choices[q.count-1],was))
                        return {State::Unchanged,why,b.linkKHz,b.t.clk};
                    return {State::Held,why,0,0,tries};
                }
            }
            if (i >= q.count) break;
            // Skip optional retries only at an off barrier. Never truncate PPS dwell.
            if (tries && (io.hurry() || io.nowUs()-began >= 5000000)) i = q.count-1;
            bool bios = i+1 == q.count;
            const Mode &m = q.choices[i];
            ++tries;
            why = start(m,bios);
            if (why == Why::Ok && !bios) proven = &m;
            if (why == Why::Ok)
                return {bios ? State::Bios : i ? State::Lower : State::Fastest,last,m.rate,m.t.clk,tries};
            last = why;
            // Phy::up already tried twice. A different BIOS rate is the last resort.
            if (why == Why::Pll && !bios) {
                i = m.rate == b.linkKHz ? q.count : q.count-1;
            } else if (tries != 1) ++i; // One repeat of the preferred mode.
        }
        return {State::Off,last,0,0,tries};
    }
};

template<class Io> Result restart(Io &io, const Panel &p, Backlight light) {
    if (!p.meteorLake || !p.c10 || p.version != 14) return {State::Refused,Why::Platform};
    if (p.port) return {State::Refused,Why::Port};
    if (!light.on || !light.off) return {State::Refused,Why::State};
    if (!Phy<Io>{io}.held()) return {State::Refused,Why::Power};
    const Registers r = snapshot(io);
    const Plan q = plan<Io>(p,r);
    if (q.why != Why::Ok) return {State::Refused,q.why};
    Engine<Io> e{io,p,r,q,light};
    e.begin();
    return e.run();
}
} // namespace Edp

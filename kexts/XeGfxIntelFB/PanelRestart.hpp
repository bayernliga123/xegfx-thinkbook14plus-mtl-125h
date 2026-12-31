// PanelRestart.hpp -- the one restart of the built-in panel's link: who has to stand still for it, what counts as the
// firmware's picture, and the way back to it. The hardware steps are in EdpStart.hpp. Off by default: nothing here runs
// before root writes debug.xeintelfb_panel_restart (PanelLink.inc). The same code runs in the kext and in tools/edp/test_restart.cpp.
// Host: rd wr us ms nowUs hurry (EdpStart.hpp), and
//   lockOthers()/unlockOthers(changed)  the other display outputs: false when one is in use; changed: keep them off afterwards
//   pauseFlips()/resumeFlips()          the accelerator, which writes the panel's surface address by itself
//   holdCursor()/freeCursor()           the cursor plane off, and nobody writes it
//   holdLight()/freeLight()             brightness changes are only remembered; lightOff()/lightOn() are the restart's own
#pragma once
#include "EdpStart.hpp"

namespace XifbRestart {

// What the VBT says about the port of the built-in panel (block 2, i915's child_device_config).
// limit: highest link rate in kHz, 0 = none given; lanes: 0 = not given. False: no native eDP on port A.
static inline bool vbtPort(const uint8_t *v, size_t n, unsigned &limit, unsigned &lanes)
{
    auto w = [](const uint8_t *s) -> unsigned { return s[0] | s[1] << 8; };
    limit = lanes = 0;
    if (!v || n < 48 || v[0] != '$' || v[1] != 'V' || v[2] != 'B' || v[3] != 'T') return false;
    const size_t off = w(v + 28) | (size_t)w(v + 30) << 16;
    if (off > n || n - off < 22) return false;
    const uint8_t *b = v + off;
    const unsigned ver = w(b + 16);
    size_t end = w(b + 20);
    if (end > n - off) end = n - off;
    for (size_t i = w(b + 18); i + 3 <= end;) {
        size_t len = w(b + i + 1);
        if (b[i] == 53 && i + 8 <= end && b[i + 3] >= 3) len = w(b + i + 4) | (size_t)w(b + i + 6) << 16;
        if (len > end - i - 3) return false;
        if (b[i] == 2) {
            const unsigned size = len >= 5 ? b[i + 7] : 0;
            if (size < 39) return false;                                  // the link rate is byte 38 (VBT 216 and later)
            for (size_t at = 5; at + size <= len; at += size) {
                const uint8_t *c = b + i + 3 + at;
                const unsigned type = w(c + 2);
                if (c[16] != 10 || !(type & 1u << 12) || !(type & 1u << 2)) continue;   // port A, internal, DisplayPort
                static const unsigned from230[8] = {0, 162000, 270000, 540000, 810000, 0, 0, 0};
                static const unsigned from216[4] = {810000, 540000, 270000, 162000};
                if (ver >= 230) limit = from230[c[38] & 7]; else if (ver >= 216) limit = from216[c[38] & 3];
                if (ver >= 244) lanes = (c[23] >> 6) + 1u;
                // 263 and later may forbid single rates; not seen on any machine here, so such a VBT is refused
                return ver < 263 || (size >= 44 && ((w(c + 40) & 0xfff) == 0 || (w(c + 40) & 0xfff) == 0xfff));
            }
            return false;
        }
        i += 3 + len;
    }
    return false;
}

// Everything the plan needs to know about the panel and its port. Reads only (the AUX channel's registers are written).
template <class Io> static const char *readPanel(Io &io, Edp::Panel &p, const uint8_t *edid, unsigned len, const uint8_t *vbt, size_t bytes, const XifbPanel::Allow &allow)
{
    p = {};
    p.allow = allow;
    const uint32_t id = io.rd(0x510a0);                                   // GMD_ID_DISPLAY: 31:22 version, 21:14 release
    p.version = id >> 22;
    p.meteorLake = id != ~0u && p.version == 14 && !((id >> 14) & 0xff);  // 14.0; 14.1 is another chip
    p.c10 = p.meteorLake;                                                 // ports A and B of 14.0 have the C10 PHY
    if (!p.meteorLake) return "another display engine";
    unsigned limit, lanes;
    if (!vbtPort(vbt, bytes, limit, lanes)) return "the VBT has no plain eDP panel on port A";
    uint8_t base[16], ext[16], rates[16], rev = 0, how = 0;
    if (!XifbEdp::auxRead(io, 0x000, base, 16)) return "the panel does not answer";
    if ((base[14] & 0x80) && XifbEdp::auxRead(io, 0x2200, ext, 16) && ext[0] >= base[0]) memcpy(base, ext, 16);
    if (!XifbEdp::auxRead(io, 0x700, &rev, 1) || !XifbEdp::auxRead(io, 0x010, rates, 16)) return "the panel does not answer";
    if (rev > 5) rev = 0;                                                 // no eDP revision known: no rate table then
    // DPCD 0x721: brightness from the panel's own registers is lost with its power, and nobody here would write it again.
    if (rev && (!XifbEdp::auxRead(io, 0x721, &how, 1) || (how & 3))) return "the panel's light does not follow the PWM";
    if (!capabilities(p, base, rates, rev)) return "the panel's link rates make no sense";
    if (lanes && lanes < p.caps.maxLanes) return "the port has fewer lanes than the panel";
    const unsigned src = io.rd(0x6001c);
    if (src == ~0u || !Edp::panelData(p, edid, len, (src >> 16) + 1, (src & 0xffff) + 1, vbt, bytes, limit)) return "EDID or VBT of the panel not usable";
    return nullptr;
}

static inline const char *name(Edp::Why w)
{
    static const char *const n[] = {"ok", "another display engine", "not port A", "a state of the display that is not supported", "mode",
        "the best mode does not fit without compression", "link rate", "display clock", "the panel does not answer", "plane", "variable refresh rate",
        "transcoder", "port", "panel power", "PLL", "power request", "clock recovery", "equalization", "idle pattern", "link", "frames"};
    return (unsigned)w < sizeof n / sizeof *n ? n[(unsigned)w] : "?";
}
static inline const char *name(Edp::State s)
{
    static const char *const n[] = {"refused", "not changed", "best mode", "lower mode", "firmware mode", "dark, all off", "dark, stopped half way"};
    return (unsigned)s < sizeof n / sizeof *n ? n[(unsigned)s] : "?";
}

enum class Is : uint8_t { Firmware, Trial, Dark };                        // what the panel shows; Trial ends by itself

static inline const char *name(Is i) { return i == Is::Firmware ? "the firmware's mode" : i == Is::Trial ? "another mode" : "DARK"; }
// A new picture that does not let go stays, any picture is better than none: on the way back only this one came up (stuck), or
// ten tries to leave it did not even begin.
static inline bool stays(bool stuck, unsigned tries) { return stuck || tries > 10; }
// Seconds until the timer tries to go home. A new picture ends after 8 s. A dark panel is tried for as long as the driver runs,
// each try is bounded (about 6 s at most).
static inline unsigned again(Is is, unsigned tries)
{
    if (is == Is::Dark) return tries == 0 ? 1 : tries <= 5 ? 3 : 15;
    return tries ? 3 : 8;
}
// Seconds until it only looks whether the picture is still there: a new one that stays, and the firmware's mode once its link was
// started here. That link may drop later, or not outlive a sleep.
static inline unsigned look(unsigned looks) { return looks < 5 ? 3 : 60; }

template <class Host> struct Session {
    Host &h;
    Edp::Panel p = {};                                                    // readPanel() fills it before start()
    Edp::Registers r = {};
    Edp::Plan q = {};
    Edp::Engine<Host> e;
    Is is = Is::Firmware;
    bool used = false;                                                    // the link was started here: only once per start of the driver, and it is looked after
    bool stuck = false;                                                   // on the way back only the other mode came up: leave it alone
    Edp::Result last = {};
    const char *note = "";

    explicit Session(Host &host) : h(host), e{host, p, r, q, {&host, off, on}} {}
    static void off(void *c) { ((Host *)c)->lightOff(); }
    static void on(void *c) { ((Host *)c)->lightOn(); }

    bool changed() const { return is != Is::Firmware; }   // dark too: an output that starts would refuse the way back
    const Edp::Mode &mode() const { return e.now ? *e.now : q.choices[q.count - 1]; }   // valid after a start()

    // Everybody else stands still, or nothing has happened.
    bool enter() {
        if (!h.lockOthers()) { note = "an external display is connected or starting"; return false; }
        if (!h.pauseFlips()) { note = "the accelerator cannot be paused"; h.unlockOthers(changed()); return false; }
        if (!h.holdCursor()) { note = "the cursor does not go off"; h.freeCursor(); h.unlockOthers(changed()); h.resumeFlips(); return false; }
        h.holdLight();
        return true;
    }
    // With a picture everybody goes on. Without one only the other outputs do: brightness keys and the cursor must not
    // switch parts of a dark panel on.
    void leave() {
        if (is != Is::Dark) { h.freeLight(); h.freeCursor(); }
        h.unlockOthers(changed());
        if (is != Is::Dark) h.resumeFlips();
    }
    bool settle(Edp::Result res) {                                        // true: the panel shows something
        last = res;
        note = name(res.why);
        using S = Edp::State;
        if (e.unseen) note = "the panel no longer answers, only the frame counter speaks for the picture";
        if (res.state == S::Bios) is = Is::Firmware;
        else if (res.state == S::Fastest || res.state == S::Lower) { if (res.attempts) is = Is::Trial; }
        else if (res.state == S::Off || res.state == S::Held) is = Is::Dark;
        return is != Is::Dark;
    }
    // The firmware's mode is up. even: restart also when the best mode runs already (to try the sequence itself).
    // look: only the checks, no restart. True: a restart could begin.
    bool start(bool even, bool look = false) {
        using S = Edp::State;
        last = {S::Refused, Edp::Why::State};
        if (is != Is::Firmware) { note = "a restart is in use"; return false; }
        if (used) { note = "one restart per start of the Mac"; return false; }   // r and q belong to the link that runs
        if (!enter()) return false;
        if (!Edp::Phy<Host>{h}.held()) { last.why = Edp::Why::Power; note = "display power or a panel self refresh is not in the needed state"; leave(); return false; }
        r = Edp::snapshot(h);
        // EdpStart.hpp can keep a running pipe B alive, but the shared clocks were never seen changing under one: not tried.
        if (r.other & Edp::Both) { note = "pipe B runs"; leave(); return false; }
        q = Edp::plan<Host>(p, r);
        if (q.why != Edp::Why::Ok) { last.why = q.why; note = name(q.why); leave(); return false; }
        const Edp::Mode &top = q.choices[0];
        if (!even && !look && !Edp::faster(top.t, r.boot.t)) {
            last = {S::Unchanged, Edp::Why::Ok}; note = "the best mode runs already"; leave(); return false;
        }
        e.begin();
        if (look) {
            last = {S::Unchanged, e.ready(q.choices[q.count - 1], true)}; note = last.why == Edp::Why::Ok ? "ready" : name(last.why);
            leave(); return last.why == Edp::Why::Ok;
        }
        const Edp::Result res = e.run();
        used = e.touched;
        (void)settle(res);
        leave();
        return is == Is::Trial;
    }
    // Is the picture that was started here still there? A sleep may have taken it, or the panel its link. Then this is the dark.
    bool lost() {
        if (!used || is == Is::Dark) return used;
        if (!(h.rd(0x64010) & 1u << 18)) e.auxPower(false);               // a sleep takes the request for its power away
        if (e.gone()) { is = Is::Dark; stuck = false; }
        return is == Is::Dark;
    }
    // The firmware's mode again. False: not reached; `is` says whether a picture is there.
    bool home() {
        const bool dark = lost();
        if (is == Is::Firmware) return true;
        if (dark) {
            if (!h.lockOthers()) { note = "an external display is in use"; return false; }
            (void)h.pauseFlips(); (void)h.holdCursor(); h.holdLight();    // a sleep in between may have ended them
            e.auxPower(false);
            adopt(); e.shape();
        } else {
            if (!enter()) return false;
            adopt();
        }
        const bool ok = settle(e.back(!dark)) && is == Is::Firmware;
        stuck = is == Is::Trial && last.state != Edp::State::Unchanged;   // the firmware's mode did not come up, the other one did
        leave();
        return ok;
    }
private:
    // The surface that is shown now; the one of start() may be gone. The buffer too: the first cursor takes a part of it.
    void adopt() {
        const uint32_t ctl = h.rd(0x70180), surf = h.rd(0x7019c), live = h.rd(0x701ac);
        if (ctl == ~0u || !(ctl & Edp::On) || surf == ~0u || (surf & 5) || ((surf ^ live) & 0xfffff000)) return;
        Edp::Registers was = r;
        unsigned wm[9];
        r.primary = ctl; r.surface = surf; r.ddb = h.rd(0x7027c);
        if (!Edp::watermarks(r, q.choices[q.count - 1].t, wm)) r = was;
    }
};

} // namespace XifbRestart

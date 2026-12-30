#!/bin/bash
# HDMI head, offline: a steady hot plug pin always starts a bring-up; one bad reading does not take the picture away; a display that
# loses its SCDC settings gets the link again; one that ignores HDCP is asked ever more rarely; the event log tells the causes apart.
# test_intelfb_events.sh [source folder]
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; FB="${1:-$H/../kexts/XeGfxIntelFB}"; T="$(mktemp -d "${TMPDIR:-/tmp}/intelfb_events.XXXXXX")"; trap 'rm -rf "$T"' EXIT
cat > "$T/link.cpp" <<'E'
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include "HdmiStateMachine.hpp"
#include "DisplayWakeLogic.hpp"
#if __has_include("SinkWatch.hpp")
#include "SinkWatch.hpp"
#define WATCH 1
#endif
using namespace HdmiB;
struct Head { HotplugStateMachine sm; XifbWake::HdmiPowerState ps; uint32_t frame = 0; int ups = 0, downs = 0;
    void power(uint32_t v) {   // XeGfxHDMIFramebuffer::setAttribute and HdmiManager::handlePowerChange
        auto p = XifbWake::planHdmiPowerChange(ps, v); if (!p.callPowerChange) return;
        if (p.systemSleep) { if (p.powerOn) sm.onPowerOn(); else sm.onPowerOff(); }
        else if (sm.state != LinkState::Sleeping) { if (p.powerOn) sm.onDisplayPowerOn(); else sm.onDisplayPowerOff(sm.state == LinkState::Connected); } }
    void poll(bool hpd, bool healthy = true, bool moves = true) { frame += moves ? 6 : 0; auto a = sm.onPoll(hpd, healthy, frame);
        if (a.doTearDown) ++downs; if (a.doBringUp) { ++ups; sm.onBringUpResult(true, frame); } } };
// A 594 MHz display. It loses its settings at 20 s; pipe, port and plane stay healthy and the pin stays high (20:07 on 27 December).
struct Result { double black; int relinks; };
template<class W> auto wants(W &w, int) -> decltype(w.rewrite) { return w.rewrite; }
template<class W> bool wants(W &, ...) { return false; }
// takes: writing the settings again is enough for this display
static Result sink(bool answers, bool heals, bool reportsLock, bool takes = false) { Head h; for (int i = 0; i < 4; ++i) h.poll(true); assert(h.ups == 1); uint8_t cfg = 3; int black = 0, n = 0;
#ifdef WATCH
    SinkWatch w; w.linkUp(0, true);
#endif
    for (uint64_t ms = 0; ms < 120000; ms += 100) { if (ms == 20000) cfg = 0; h.poll(true); black += cfg != 3;
#ifdef WATCH
        if (ms >= w.due && w.sample(ms, SinkSample{answers, cfg, uint8_t(cfg & 1), uint8_t(reportsLock && cfg == 3 ? 15 : 0)})) { ++n; if (heals) cfg = 3; w.relinkStarted(ms); w.linkUp(ms, false); }
        else if (takes && wants(w, 0)) cfg = 3;
#endif
    } return {black / 10.0, n}; }
int main() { int bad = 0;
    // 27 December 2026: boot probe without cable, WindowServer opens the head (power 2), nothing for 10 s, then the cable
    Head h; h.sm.onBootProbe(false); h.power(2); for (int i = 0; i < 10; ++i) h.poll(false); int n = 0; while (!h.ups && n < 50) { h.poll(true); ++n; }
    printf("%s plug at the login window: bring-up after %d polls\n", n == 3 ? "PASS" : "FAIL", n); bad |= n != 3;
    // whatever power changes came before while no cable was in: once the head is on, a steady pin starts a bring-up
    srand(1); int lost = 0;
    for (int k = 0; k < 20000; ++k) { Head r; r.sm.onBootProbe(false); for (int i = rand() % 8; i > 0; --i) { r.power(rand() % 3); for (int j = rand() % 5; j > 0; --j) r.poll(false); }
        r.power(2); for (int i = 0; i < 12; ++i) r.poll(true); lost += r.ups != 1; }
    printf("%s 20000 random histories: %d plugs lost\n", lost ? "FAIL" : "PASS", lost); bad |= lost != 0;
    Head g; for (int i = 0; i < 4; ++i) g.poll(true); assert(g.ups == 1);
    g.poll(true, false); g.poll(true); g.poll(true, false); g.poll(true, false); g.poll(true);
    printf("%s one or two bad readings: %d teardowns\n", g.downs ? "FAIL" : "PASS", g.downs); bad |= g.downs != 0;
    Head d; for (int i = 0; i < 4; ++i) d.poll(true); for (int i = 0; i < 3; ++i) d.poll(true, false);
    Head s; for (int i = 0; i < 4; ++i) s.poll(true); for (int i = 0; i < 5; ++i) s.poll(true, true, false);
    Head u; for (int i = 0; i < 4; ++i) u.poll(true); u.poll(false); u.poll(false);
    const bool ok = d.downs == 1 && s.downs == 1 && u.downs == 1;
    printf("%s a dead link, a stopped pipe and an unplug still take it down: %d %d %d\n", ok ? "PASS" : "FAIL", d.downs, s.downs, u.downs); bad |= !ok;
    const Result a = sink(true, true, true), b = sink(true, true, false), c = sink(true, false, true), e = sink(false, true, true);
    const bool back = a.black < 13 && a.relinks == 1 && b.black < 13 && b.relinks == 1;
    printf("%s a display that lost scrambling: black for %.1f s of 100 (%.1f s if it reports no lock)\n", back ? "PASS" : "FAIL", a.black, b.black);
#ifdef WATCH
    const bool few = c.relinks >= 3 && c.relinks <= 4 && e.relinks == 0; printf("%s one that never recovers: %d relinks in 100 s; one that does not answer: %d\n", few ? "PASS" : "FAIL", c.relinks, e.relinks); bad |= !few;
    const Result r = sink(true, true, true, true); const bool soft = r.relinks == 0 && r.black < 12;
    printf("%s a display that only needs its settings again: black for %.1f s, %d relinks\n", soft ? "PASS" : "FAIL", r.black, r.relinks); bad |= !soft;
    // loses the link every 15 s, eight times, without a pulse; then stays: the picture must be back, and it must not blink for ever
    { SinkWatch v; v.linkUp(1000000, true); uint8_t cfg = 3; int again = 0, lostTimes = 0; uint64_t up = 1000000, back = 0;
      for (uint64_t t = 1000000; t < 2200000; t += 100) { if (cfg == 3 && lostTimes < 8 && t - up >= 15000) { cfg = 0; ++lostTimes; back = 0; }
        if (t >= v.due && v.sample(t, SinkSample{true, cfg, uint8_t(cfg & 1), uint8_t(cfg == 3 ? 15 : 0)})) { ++again; cfg = 3; up = t; back = t; v.relinkStarted(t); v.linkUp(t, false); } }
      const bool ok = cfg == 3 && lostTimes >= 5; printf("%s one that loses the link again and again: %d losses, %d relinks, picture %s after 20 minutes\n", ok ? "PASS" : "FAIL", lostTimes, again, cfg == 3 ? "there" : "GONE"); bad |= !ok; (void)back; }
    { SinkWatch v; v.linkUp(1000000, true); int hour = 0; for (uint64_t t = 1000000; t < 4600000; t += 100) if (t >= v.due && v.sample(t, SinkSample{true, 0, 0, 0})) { ++hour; v.relinkStarted(t); v.linkUp(t, false); }
      printf("%s one that never had the settings since the plug: %d relinks in an hour\n", hour <= 3 ? "PASS" : "FAIL", hour); bad |= hour > 3; }
    SinkWatch w; w.linkUp(0, true); int silly = 0; for (uint64_t t = 0; t < 600000; t += 100) if (t >= w.due && w.sample(t, SinkSample{true, 3, 0, 0})) { ++silly; w.relinkStarted(t); }
    SinkWatch p; p.linkUp(0, true); p.sample(2000, SinkSample{true, 3, 1, 15}); p.pulse(4000);
    SinkWatch k; k.linkUp(1000000, true); int early = 0, dark = 0; for (uint64_t t = 1000000; t < 1600000; t += 100) if (t >= k.due && k.sample(t, SinkSample{true, 3, 0, 0})) { (t < 1008000 ? early : dark)++; k.relinkStarted(t); k.linkUp(t, false); }
    SinkWatch q; q.linkUp(1000000, true); int fine = 0; for (uint64_t t = 1000000; t < 1600000; t += 100) if (t >= q.due) fine += q.sample(t, SinkSample{true, 3, uint8_t(t > 1005000), uint8_t(t > 1005000 ? 15 : 0)});
    printf("%s a display that never saw the signal since the plug: %d relinks; one that needs 5 s to find it: %d\n", !early && dark == 1 && !fine ? "PASS" : "FAIL", early + dark, fine); bad |= early || dark != 1 || fine;
    printf("%s settings right, status never reported: %d relinks; a pulse asks at once: %d ms\n", silly <= 1 && p.due == 4200 ? "PASS" : "FAIL", silly, int(p.due - 4000)); bad |= silly > 1 || p.due != 4200;
#endif
    return bad | !back; }
E
cat > "$T/hdcp.cpp" <<'E'
#include <cstdio>
#include <cstring>
#include <cstdint>
#include INCLUDE_HDCP
static uint64_t ms = 1000; static int asked = 0;
int main() { HdmiHdcp::Machine m; m.host.ctx = nullptr;
    m.host.nowMs = [](void *) { return ms; }; m.host.currentGen = [](void *) { return uint64_t(0); };
    m.host.ddcRead = [](void *, uint8_t, uint8_t *, uint32_t) { ++asked; return false; };   // the Samsung of 27 December 2026
    m.host.mmioRead32 = [](void *, uint32_t) { return uint32_t(0); }; m.host.mmioWrite32 = [](void *, uint32_t, uint32_t) {}; m.host.delayUs = [](void *, uint32_t) {};
    int first = 0; for (; ms < 1000 + 3600000; ms += 100) { m.step(false, 1); if (ms == 8900) first = asked; }
    const bool ok = first == 4 && asked < 20; printf("%s a silent display is asked %d times in 8 s and %d times in an hour\n", ok ? "PASS" : "FAIL", first, asked); return !ok; }
E
cat > "$T/notice.cpp" <<'E'
#include <cstdio>
#include "HdmiEvents.hpp"
using namespace HdmiB;
// IOGraphics as in IOFBController::messageConnectionChange: a change waits while WindowServer has not answered for every head and is
// lost when AppleGraphicsControl refuses it.
int main() { int bad = 0; auto say = [&](bool ok, const char *w, int v) { printf("%s %s: %d\n", ok ? "PASS" : "FAIL", w, v); bad |= !ok; };
    { NoticeWatch n; int seen = -1; n.sent(1000); for (uint64_t t = 1000; t < 100000 && seen < 0; t += 100) if (n.again(t, true)) { n.seen(); seen = int(t) - 1000; }
      say(seen == 5000, "the first notice was refused: looked at after (ms)", seen); }
    { NoticeWatch n; int again = 0; n.sent(1000); n.seen(); for (uint64_t t = 1000; t < 3600000; t += 100) again += n.again(t, true); say(!again, "IOGraphics looked at once: told again (want 0)", again); }
    { NoticeWatch n; int again = 0; n.sent(1000); for (uint64_t t = 1000; t < 3600000; t += 100) again += n.again(t, true); say(again == 6, "it never looks: told again in an hour (want 6)", again); }
    { NoticeWatch n; int again = 0; n.sent(1000); for (uint64_t t = 1000; t < 60000; t += 100) again += n.again(t, false); say(!again, "no callback registered: told again (want 0)", again); }
    return bad; }
E
cat > "$T/log.cpp" <<'E'
#include <cassert>
#include <cstdio>
#include "HdmiEvents.hpp"
using namespace HdmiB; using E = HdmiEvent;
int main(int argc, char **v) { HdmiEventLog l; uint32_t out[HdmiEventLog::kBytes / 4];
    l.add(60, E::Start, 0, 0, 0x80, 0); l.add(70, E::HpdHigh, 0, 0x20000, 0x80, 0);
    for (unsigned i = 0; i < 1000; ++i) { bool x = l.add(100 + i * 1800, E::Attempt, 1, 0, 0, 0), y = l.add(110 + i * 1800, E::Edid, 1, 0, 256, 0), z = l.add(200 + i * 1800, E::LinkFail, 1, 3 << 8 | 4, 0x46000, 0x1234); assert(x == !i && y == !i && z == !i); }
    assert(l.total == 5 && l.ring[4].count == 1000 && l.ring[4].firstMs == 200 && l.ring[4].lastMs == 200 + 999 * 1800);   // history kept
    l.add(9, E::HpdLow, 0, 0, 0, 0); assert(l.add(10, E::LinkFail, 1, 3 << 8 | 4, 0x46000, 0x1234));                          // another plug: a new entry
    assert(l.dirty && l.write(out, 5000) == 16 + 7 * 24 && !l.dirty && out[1] == (24 | 7 << 16));
    HdmiEventLog m; for (unsigned i = 0; i < 40; ++i) m.add(i, E::Power, 2, i, 0, 0);
    assert(m.write(out, 40) == HdmiEventLog::kBytes && out[2] == 40 && out[4] == 8 && out[4 + 31 * 6] == 39);              // the last 32, oldest first
    HdmiEventLog q; q.add(1, E::HpdHigh, 0, 0x20000, 0x80, 0); q.add(2, E::LinkUp, 2, 0, 594000, 0xffff);                    // a display that reports nothing, for an hour
    for (unsigned i = 0; i < 360; ++i) { q.add(10000 * i, E::Sink, 2, 0x01000003, 0, 0); q.add(10000 * i + 1, E::Relink, 2, 5, 0, 0); } assert(q.total == 4 && q.ring[3].count == 360);
    assert(q.add(9, E::Relink, 2, 1, 0, 0) && q.add(9, E::Relink, 2, 1, 0, 0));                                               // a restart is always an entry of its own
    HdmiEventLog r; r.add(1000, E::HpdHigh, 0, 0x20000, 0xa0, 0); r.add(1300, E::LinkFail, 1, 3 << 8 | 4, 0x46000, 0x1234); r.add(3100, E::LinkFail, 1, 3 << 8 | 4, 0x46000, 0x1234);
    r.add(4000, E::LinkDown, 0, 2, 0x45504, 1); r.add(5000, E::LinkDown, 0, 3, 0x71040, 77); r.add(6000, E::LinkDown, 0, 1, 0, 0);
    r.add(7000, E::Sink, 2, 0x01000000, 1, 0); r.add(7001, E::Source, 2, 0x801, 0x641e0, 0x30008400); r.add(7002, E::Relink, 2, 2, 0xffff, 0); if (argc > 2) r.add(7003, (E)28, 2, 1, 0, 0); r.add(8000, E::Source, 2, 0, 0, 0);
    unsigned n = r.write(out, 10000); FILE *f = fopen(v[1], "wb"); fwrite(out, 1, n, f); fclose(f); puts("PASS event log: retries counted, history kept, last 32 in order"); }
E
f=(-std=c++17 -O1 -g -Wall -Wno-unused -fsanitize=address,undefined -fno-sanitize-recover=all -I "$FB"); bad=0
xcrun clang++ "${f[@]}" "$T/link.cpp" -o "$T/link"; "$T/link" || bad=1
xcrun clang++ "${f[@]}" -DINCLUDE_HDCP="\"$FB/HdmiHdcp.hpp\"" "$T/hdcp.cpp" -o "$T/hdcp"; "$T/hdcp" || bad=1
[ -f "$FB/HdmiEvents.hpp" ] || { echo "FAIL no event log"; exit 1; }
if /usr/bin/grep -q 'struct NoticeWatch' "$FB/HdmiEvents.hpp"; then xcrun clang++ "${f[@]}" "$T/notice.cpp" -o "$T/notice"; "$T/notice" || bad=1; else echo "FAIL a refused notice is never repeated"; bad=1; fi
xcrun clang++ "${f[@]}" "$T/log.cpp" -o "$T/log"; "$T/log" "$T/events.bin" new || bad=1
o="$(/usr/bin/python3 -I "$H/hdmi-events.py" "$T/events.bin")"
for w in 'x2 until' 'step 3' 'unhealthy: DC state 0x45504' 'frame counter 77' 'unplugged' 'scrambling LOST, clock 1/40 LOST' 'CHANGED: PLL, UNDERRUN; PLL B 0x641e0' 'RELINK: ok, descrambling not reported within 200 ms' 'told again: 1' 'all as at link-up'; do
    case "$o" in *"$w"*) ;; *) echo "FAIL decoder: no \"$w\""; bad=1;; esac; done; [ $bad = 1 ] || echo "PASS decoder"
# no allocation and no register read while recording, no register read on a power change
rec="$(sed -n '/bool noteEvent(/,/^    }/p' "$FB/HdmiFramebuffer.hpp")"; case "$rec" in ''|*setProperty*|*IOMalloc*|*xr\(*) echo "FAIL noteEvent()"; bad=1;; esac
pw="$(sed -n '/void handlePowerChange(/,/^    }/p' "$FB/Reserved.hpp")"; case "$pw" in ''|*noteHpdLocked*|*noteSourceLocked*|*unhealthyRegLocked*|*sinkLostLocked*) echo "FAIL register read on a power change"; bad=1;; esac
[ $bad = 1 ] || echo "PASS recording neither allocates nor reads registers"
exit $bad

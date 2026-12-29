#!/bin/bash
# Run the manager's EDID read and error path with the actual hotplug state machine.
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^        uint8_t sink\[kMaxEdidBytes\]/,/if (panel) panel->setProperty("XIFBHDMIBEDID"/p' "$FB/Reserved.hpp" > "$T/read.inc"
cat > "$T/t.cpp" <<'CPP'
#include <cassert>
#include <cstdio>
#include <vector>
#include "HdmiStateMachine.hpp"
using namespace HdmiB;
enum Result { Ok, Busy, BusError };
enum class HdmiEvent { Edid };
enum { kMaxEdidBytes = 512, ctl, cmd, status, gpio };
struct Test {
    HotplugStateMachine sm;
    int tick = 0, locked = 0, slept = 0;
    bool high = true, ready = false;
    std::vector<int> reads;
    struct Panel { template<class... A> void setProperty(A...) {} } *panel = nullptr;
    int *gmbusLock = &locked;
    void IOLockLock(int *p) { assert(!*p); ++*p; }
    void IOLockUnlock(int *p) { assert(*p); --*p; }
    bool connected() { return high; }
    void IOSleep(int ms) { slept += ms; }
    unsigned xr(unsigned) { return 0; }
    void note(HdmiEvent, unsigned, unsigned) {}
    void releaseIdleBootWellsLocked() {}
    void publishDiagLocked(unsigned) {}
    void noteFailLocked(unsigned, unsigned) {}
    Result readEdid(uint8_t *, unsigned, unsigned &len) {
        assert(locked && high && sm.state != LinkState::Sleeping);
        reads.push_back(tick);
        len = ready ? 128 : 0;
        return ready ? Ok : BusError;
    }
    bool attempt() {
#include "read.inc"
        return true;
    }
    void polls(int n) {
        while (n--) {
            ++tick;
            if (sm.onPoll(high, true, tick).doBringUp) sm.onBringUpResult(attempt(), tick);
            assert(!locked);
        }
    }
    bool online() const { return sm.state == LinkState::Connected; }
};
static bool slowDisplay(int seconds) {
    Test t;
    t.polls(seconds * 10);
    t.ready = true;
    t.polls(100);
    const int wait = t.reads.back() - seconds * 10;
    const bool ok = t.online() && wait > 0 && wait <= 15;
    printf("%s slowDisplay(%d) ready to online %d ms\n", ok ? "PASS" : "FAIL", seconds, wait * 100);
    return ok;
}

// Five quick retries, two intermediate, then 1.2 s including the three high samples.
static bool fastPhase(Test &t, int first) {
    const auto before = t.reads.size();
    const int start = t.tick;
    t.polls(300);
    size_t i = before;
    for (int at = first; at <= 300; ) {
        if (i == t.reads.size() || t.reads[i++] != start + at) return false;
        const auto n = i - before;
        at += n <= 5 ? 3 : n <= 7 ? 6 : 12;
    }
    return i == t.reads.size();
}

static bool silentDisplay() {
    Test t;
    bool ok = fastPhase(t, 3);
    const auto before = t.reads.size();
    t.polls(2800);
    const auto count = t.reads.size();
    ok &= count - before == 28 && !t.slept;
    for (auto i = before + 1; i < count; ++i)
        ok &= t.reads[i] - t.reads[i-1] == 100;
    t.ready = true;
    t.polls(1000);
    ok &= t.online() && t.reads.size() == count + 1;
    printf("%s silentDisplay 30-310 s: %zu reads, %d ms locked sleep\n", ok ? "PASS" : "FAIL", count - before, t.slept);
    return ok;
}

static bool lateBackoff() {
    Test t;
    t.ready = true;
    t.polls(400);
    assert(t.online());
    // A stalled link without a new plug event starts losing EDID replies.
    for (int i = 0; i < 3; ++i) t.sm.onPoll(true, false, t.tick);
    t.ready = false;
    t.polls(400);
    bool ok = t.reads.size() >= 7;
    for (size_t i = 2; i < t.reads.size(); ++i)
        ok &= t.reads[i] - t.reads[i-1] == (i <= 5 ? 10 << (i-2) : 100);
    printf("%s lateBackoff 1/2/4/8/10 s\n", ok ? "PASS" : "FAIL");
    return ok;
}

static bool pulseAtFiveMinutes() {
    Test p;
    p.polls(3000);
#ifdef PULSE
    p.sm.onPlugPulse();
#endif
    bool ok = fastPhase(p, 3);
    Test early;
    early.polls(40);
    early.ready = true;
#ifdef PULSE
    early.sm.onPlugPulse();
#endif
    const auto n = early.reads.size();
    early.polls(5);
    ok &= early.online() && early.reads.size() == n + 1;
    printf("%s pulseAtFiveMinutes restarts fast probes\n", ok ? "PASS" : "FAIL");
    return ok;
}

static bool bootReplugWake() {
    bool ok = true;
    for (bool sleep : {false, true}) {
        Test s;
        assert(s.sm.onBootProbe(true).doBringUp);
        s.sm.onBringUpResult(s.attempt(), 0);
        s.polls(2);
        ok &= s.reads.size() == 1;
        s.polls(1);
        ok &= s.reads.size() == 2 && s.reads[1] == 3;
        s.polls(600);
        const auto before = s.reads.size();
        if (sleep) s.sm.onPowerOff(); else s.high = false;
        s.polls(201);
        ok &= before == s.reads.size();
        if (sleep) s.sm.onPowerOn(); else s.high = true;
        ok &= fastPhase(s, sleep ? 5 : 3);
    }
    Test dpms;
    dpms.polls(600);
    dpms.sm.onDisplayPowerOff(false);
    dpms.sm.onDisplayPowerOn();
    ok &= fastPhase(dpms, 3);
    printf("%s bootReplugWake\n", ok ? "PASS" : "FAIL");
    return ok;
}

int main() {
    bool ok = true;
    for (int seconds : {3, 12, 25}) ok &= slowDisplay(seconds);
    ok &= silentDisplay();
    ok &= lateBackoff();
    ok &= pulseAtFiveMinutes();
    ok &= bootReplugWake();
    return !ok;
}
CPP
P=; sed -n '/void noteHpdLocked(/,/^    }/p' "$FB/Reserved.hpp" | grep -q '0x30u)) sm.onPlugPulse();' && P=-DPULSE
clang++ $P -std=c++17 -Wall -Werror -fsanitize=address,undefined -fno-sanitize-recover=all -I"$FB" "$T/t.cpp" -o "$T/t"
"$T/t"

#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p out; T="$(mktemp -d "$PWD/out/recovery.XXXXXX")"
export TMPDIR="$T"
trap 'rm -rf "$T"' EXIT
cat >"$T/recovery.cpp" <<'CPP'
#define main simulator_main
#include "hdmi_sim.cpp"
#undef main

static void retrySchedule() {
    HotplugStateMachine sm;
    for (int i=1;i<=30;++i) {
        sm.onBringUpResult(false,0);
        int ticks=0;
        do { assert(++ticks<=12); } while (!sm.onPoll(true,false,0).doBringUp);
        assert(ticks==(i<=5 ? 3 : i<=7 ? 6 : 12));
    }
    sm.onBringUpResult(false,0);
    sm.onPoll(false,false,0);
    assert(!sm.failedAttempts && !sm.retryCooldown);
    sm.onPowerOff();
    assert(!sm.onPoll(true,true,1).doBringUp);
    sm.onPowerOn();
    assert(sm.retryCooldown==3);
    sm.onBringUpResult(true,1);
    assert(!sm.failedAttempts && !sm.retryCooldown);
}
static void evidence() {
    SinkWatch w;
    const SinkSample zero{true,0,0,0}, good{true,3,1,15}, unlocked{true,3,1,0};
    w.linkUp(0,true);
    assert(!w.sample(2000,good));
    w.pulse(3000);
    assert(w.due==3200 && !w.sample(3200,zero) && w.rewrite);
    assert(!w.sample(4200,{}) && !w.rewrite && !w.bad);
    assert(!w.sample(5200,zero) && w.rewrite);
    assert(w.sample(6200,zero) && !w.rewrite);
    w.relinkStarted(6200);
    w.linkUp(7400,false);
    w.pulse(7400);
    assert(!w.sample(7600,unlocked) && !w.bad);
    assert(!w.sample(w.due,unlocked));
    assert(w.sample(w.due,unlocked));
    w.relinkStarted(9200);
    w.linkUp(11000,false);
    assert(!w.sample(w.due,good));
    assert(!w.sample(w.due,unlocked));
    assert(w.sample(w.due,unlocked));
    w.relinkStarted(16000);
    w.linkUp(17000,false);
    // A good read clears the failure streak but not the rolling minute.
    assert(!w.sample(w.due,good));
    assert(!w.sample(w.due,zero) && w.rewrite);
    assert(!w.sample(w.due,zero) && w.rewrite);
}
static void persistent() {
    for (bool silent : {false,true}) {
        SinkWatch w;
        w.linkUp(1000,true);
        int modesets=0, writes=0;
        for (uint64_t t=1000;t<3601000;t+=100) {
            if (t<w.due) continue;
            bool lost=w.sample(t,{true,uint8_t(silent ? 3 : 0),0,0});
            if (w.rewrite) ++writes;
            if (lost) { ++modesets; w.relinkStarted(t); w.linkUp(t+1200,false); }
        }
        if (silent) assert(modesets==1 && writes==1);   // the settings again, then one restart, then peace
        else assert(modesets==3 && writes>3);
        assert(!w.sample(w.due,{true,3,1,15}) && !w.rewrite);
    }
}
static void exercise(const Events &events, Options opts) {
    // a display that never reports anything gets one restart after 10 s, picture or not
    const unsigned permitted = opts.no21 && opts.no40 ? rule(6)|rule(1) : 0;
    Sim sim{};
    sim.opt=opts;
    assert(!(sim.run(events) & ~permitted));
    assert(sim.restored());
}
int main() {
    retrySchedule();
    evidence();
    persistent();
    for (int i=0;i<8;++i) for (int delay=0;delay<=3000;delay+=500) {
        Options o{bool(i&1),bool(i&2),bool(i&4),delay};
        exercise({{1,Fail,2},{2,Plug}},o);
        exercise({{1,Plug},{6600,Reset,100},{20000,Reset},{31000,Sleep},{41200,Wake}},o);
        exercise({{1,Plug},{7000,Zeros},{95000,Ready}},o);
        exercise({{1,Plug},{7000,Standby},{86500,Ready}},o);
        exercise({{1,Plug},{7000,Unplug},{9800,Plug},{25000,Off},{58000,On}},o);
    }
    for (unsigned seed : {35,50,150,162,4032,6518}) {
        Options o{};
        auto e=generate(seed,o);
        exercise(e,o);
    }
    return 0;
}
CPP
nice -n 15 clang++ -std=c++17 -O1 -Wall -Wextra -Werror -fsanitize=address,undefined \
    -fno-sanitize-recover=all -Itools -Ikexts/XeGfxIntelFB "$T/recovery.cpp" -o "$T/test"
"$T/test"

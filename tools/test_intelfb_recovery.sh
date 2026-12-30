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
            if (lost) {
                if (silent) assert(writes==6);
                ++modesets;
                w.relinkStarted(t);
                w.linkUp(t+1200,false);
            }
        }
        if (silent) assert(modesets==1 && writes==372);
        else assert(modesets==3 && writes>3);
        assert(!w.sample(w.due,{true,3,1,15}) && !w.rewrite);
    }
}
static void receiverLoss() {
    const SinkSample quiet{true,3,0,0}, tv{true,3,1,3};
    for (auto status : {tv,SinkSample{true,3,0,15}}) {
        SinkWatch w;
        w.linkUp(1000,true);
        // A status bit during setup is enough, even before the first monitor reading.
        w.status(status.scrambler,status.flags==15);
        const unsigned gaps[] = {0,4200,4200,60000,120000,240000,480000,600000,600000,600000,600000};
        unsigned n=0, writes=0, total=0;
        uint64_t previous=0;
        while (w.due<3601000) {
            const auto t=w.due;
            const bool restart=w.sample(t,quiet);
            assert(w.relinks==n && !w.sawGood);
            writes+=w.rewrite;
            total+=w.rewrite;
            if (!restart) continue;
            assert(n<std::size(gaps) && (!n || t-previous==gaps[n]));
            assert(writes==(n<3 ? 1u : gaps[n]/10000 + (n==3 ? 6u : 0u)));
            assert(w.lostLink(quiet,w.pendingDark));
            ++n;
            previous=t;
            writes=0;
            w.relinkStarted(t);
            w.linkUp(t+1200,false);
        }
        assert(total==368);
        assert(n==11 && w.relinks==11 && !w.sawGood);
        assert(w.lostLink(quiet,false));
        assert(!w.sample(w.due,status) && w.sawGood && !w.relinks);
        w.linkUp(w.due+61000,true);
        assert(!w.lostLink(quiet,false));
        // It may still be looking for the signal: only the settings, once a second, for eight seconds.
        for (int i=0;i<6;++i) assert(!w.sample(w.due,quiet) && w.rewrite);
        assert(w.sample(w.due,quiet));
        w.relinkStarted(w.due);
        w.linkUp(w.due+1200,false);
        for (int i=0;i<12;++i) assert(!w.sample(w.due,quiet));
    }
    Sim limit{};
    limit.cable=limit.signal=limit.online=limit.ok=true;
    limit.config=3;
    limit.sm.state=LinkState::Connected;
    limit.now=10000;
    limit.attempts={1000,4000,7000};
    limit.external({10000,ReceiverDrop,120000});
    assert(limit.high() && !limit.lock() && limit.check()==76000);
    limit.now=75999;
    assert(limit.check()==76000 && !limit.broken);
    limit.now=76000;
    limit.check();
    assert(limit.broken==rule(1));
    Sim twice{};
    twice.opt={false,true,false,0,0,1,2000};
    assert(!twice.run({{1,Plug},{10000,ReceiverDrop,60000},{190000,ReceiverDrop,60000}}));
    assert(twice.restored() && twice.starts==3 && twice.plugRestarts==2 && !twice.watch.sawLock);
    uint8_t value;
    assert(twice.read(0x21,value) && value==1 && twice.read(0x40,value) && value==3);
    Sim brief{};
    brief.opt=twice.opt;
    // The 6800 ms poll writes once. Status returns before the 7800 ms confirmation.
    assert(!brief.run({{1,Plug},{6700,ReceiverDrop,600}}));
    assert(brief.starts==1 && brief.restored() && !brief.plugRestarts);
    SinkWatch w;
    w.linkUp(0,true);
    assert(!w.sample(2000,tv));
    assert(!w.sample(5000,quiet) && w.rewrite && w.due==6000);
    w.pulse(5100);
    assert(w.due==6000);
    assert(!w.sample(6000,tv) && !w.rewrite && !w.probes);
}
static void exercise(const Events &events, Options opts) {
    Sim sim{};
    sim.opt=opts;
    assert(!sim.run(events));
    assert(sim.restored());
}
static bool regressions() {
    bool ok = true;
    auto check = [&](const char *name, unsigned mask) {
        if (mask) fprintf(stderr,"FAIL %s (rule mask %u)\n",name,mask);
        ok &= !mask;
    };
    Sim missing{};
    missing.opt={false,false,false,2500,3,13};
    check("first start and retry miss", missing.run({{1022,Plug}}));
    if (ok) assert(missing.misses==2 && missing.plugRestarts==1 && missing.restored());
    Sim mute{};
    mute.opt={true,true,false,2500};
    check("86 one permitted blink", mute.run({{271,Plug}}));
    if (ok) assert(mute.muteRestarts==1 && mute.restored());
    check("queued mode", replay({{144,Plug},{1267,Unplug},{1623,Mode}}, {true,false,false,2500}));
    check("setup refused", replay({{890,Plug},{10606,Away},{20041,Standby},{54883,Zeros}},
                                  {true,false,true,500}));
    check("4 late DDC, no silent restart needed", replay({{566,Plug},{27432,Fail,2},{29419,Sleep},{78346,Standby},
                              {85483,Wake},{87165,Ready}}, {false,false,false,1500}));
    check("standby without HPD edge", replay({{79604,Standby},{91594,Plug,1384},{143133,Ready}},
                                              {false,false,false,3000}));
    HotplugStateMachine sm;
    int lastProbe = 0;
    for (int tick=1;tick<=600;++tick) {
        if (!sm.onPoll(true,false,0).doBringUp) continue;
        sm.onEdidRead(false);
        sm.onBringUpResult(false,0);
        if (tick-lastProbe > 20) {
            fprintf(stderr,"FAIL EDID backoff (%d ticks)\n",tick-lastProbe);
            ok = false;
            break;
        }
        lastProbe = tick;
    }
    // Even with delayed DDC, six forced failures must trip R1 before eventual recovery.
    assert(replay({{1,Plug},{2,Standby},{3,Fail,6},{5000,Ready}}, {false,false,false,3000}) == rule(1));
    return ok;
}
static void displays() {
    uint8_t edid[129]{};
    auto key=SinkWatch::displayKey(edid);
    for (auto &byte : edid) {
        byte=1;
        assert((key!=SinkWatch::displayKey(edid))==(&byte < edid+128));
        byte=0;
    }
    const Options mute{true,true,false,0}, reporting{false,false,false,0,3,13};
    Sim m{};
    m.opt=mute;
    m.display=key;
    assert(!m.run({{1,Plug},{25000,Pulse,400},{40000,Sleep},{55000,Wake},
                   {80000,Unplug},{85000,Plug},{110000,Unplug},{115000,Plug}}));
    assert(m.muteRestarts==2 && !m.plugRestarts && m.watch.silentStarts==2);
    // The third plug stays on the slow cadence through a pulse and a failed read.
    auto capped=m.watch;
    const SinkSample quiet{true,3,0,0};
    assert(capped.probes==8);
    const auto slow = capped.nextProbe;
    capped.pulse(capped.due-1000);
    assert(!capped.sample(capped.due,{}) && !capped.rewrite);
    assert(!capped.sample(capped.due,quiet) && !capped.rewrite);
    assert(!capped.sample(slow,quiet) && capped.rewrite);
    capped.linkUp(capped.due,true,m.display);
    for (unsigned i=0;i<8;++i) {
        auto t=capped.due;
        assert(!capped.sample(t,quiet) && capped.rewrite && capped.due==t+1000);
    }
    assert(!capped.sample(capped.due,quiet) && !capped.rewrite);
    assert(!capped.sample(capped.nextProbe,{true,3,1,0}) && !capped.probes && !capped.rewrite);
    // Same TV, different input mode and matching block 0 checksum.
    edid[24]=1;
    edid[127]=255;
    for (auto w : {m.watch,capped}) {
        assert(w.displayId==key && (w.reported || w.silentStarts==2));
        w.linkUp(w.due,true,SinkWatch::displayKey(edid));
        assert(w.displayId!=key && !w.reported && !w.silentStarts && !w.triedDark);
        while (!w.sample(w.due,quiet)) assert(w.rewrite);
        assert(w.pendingDark);
    }
    for (auto sample : {SinkSample{true,3,1,0}, SinkSample{true,3,0,15}}) {
        auto w=m.watch;
        assert(!w.sample(w.due,{true,3,0,7}) && w.silentStarts==2);
        assert(!w.sample(w.due,sample) && !w.silentStarts && w.reported);
        for (int i=0;i<3;++i) {
            w.linkUp(w.due+61000,true,m.display);
            while (!w.sample(w.due,quiet)) assert(w.rewrite);
            assert(w.pendingDark);
            w.relinkStarted(w.due);
            assert(!w.silentStarts && w.triedDark);
        }
    }
    for (bool firstMute : {true,false}) {
        Sim s{};
        s.opt=firstMute ? mute : reporting;
        s.other=firstMute ? reporting : mute;
        assert(!s.run({{1,Plug},{20000,Unplug},{25000,Plug},{50000,Unplug},{50100,Swap},{50700,Plug}}));
        assert(s.restored() && s.watch.displayId==2 && s.plugRestarts==1);
        assert(s.watch.reported==firstMute && s.watch.silentStarts==unsigned(!firstMute));
    }
    for (unsigned previous : {1,2}) {
        Sim invalid{};
        invalid.opt=mute;
        invalid.cable=invalid.signal=true;
        invalid.config=3;
        invalid.sm.state=LinkState::Connected;
        invalid.muteRestarts=previous;
        invalid.plugRestarts=previous==1;
        invalid.switchMode(true);
        assert(invalid.broken==rule(6));
    }
}
// A known display that needs `need` ms of uninterrupted signal before it reports anything.
static void slowDisplay() {
    for (int start=0;start<3;++start) for (unsigned need : {500,3500,5000,7000}) {
        SinkWatch w;
        w.linkUp(1000,true,7);
        for (;w.due<60000;) assert(!w.sample(w.due,{true,3,1,3}));
        const uint64_t up=100000;
        if (start==0) { w.pin(false,90000); w.pin(false,93000); w.pin(true,up-1200); w.linkUp(up,w.unplugged,7); }
        else { w.linkUp(up,false,start==1 ? 7 : 0); w.acquire(up); } // display off and on, another mode
        const unsigned wait=start==0 && need==7000 ? 6000 : need;     // a plug counts from the pin, at most 3 s back
        while (w.due<up+60000) {
            const uint8_t on=w.due>=up+wait;
            assert(!w.sample(w.due,{true,3,on,uint8_t(on ? 3 : 0)}));
        }
        assert(w.sawGood && !w.relinks);
        // The same display never finds the signal: the first restart comes after eight seconds, the rest within the timed limits.
        w.linkUp(200000,false,7);
        w.acquire(200000);
        uint64_t first=0;
        unsigned n=0;
        while (w.due<260000) {
            const auto t=w.due;
            if (!w.sample(t,{true,3,0,0})) continue;
            if (!n++) first=t;
            w.relinkStarted(t);
            w.linkUp(t+1200,false);
        }
        assert(first==208000 && n==3);
    }
}
// It once reported three locked channels, afterwards one, with the right picture. Three restarts are the end of it.
static void partialAfterLock() {
    SinkWatch w;
    w.linkUp(1000,true,7);
    assert(!w.sample(w.due,{true,3,1,15}));
    for (unsigned round=0;round<2;++round) {
        unsigned n=0;
        const auto end=w.due+3600000;
        while (w.due<end) {
            const auto t=w.due;
            if (!w.sample(t,{true,3,1,3})) { assert(!w.rewrite); continue; }
            ++n;
            w.relinkStarted(t);
            w.linkUp(t+1200,false);
        }
        assert(n==3 && !w.sawLock);
        // Silence is still a loss.
        auto lost=w;
        assert(!lost.sample(lost.due,{true,3,0,0}) && lost.rewrite && lost.sample(lost.due,{true,3,0,0}));
        assert(!w.sample(w.due,{true,3,1,15}) && w.sawLock);
    }
}
static void quietHour() {
    Sim m{};
    m.opt={true,true,false,0};
    m.cable=m.signal=m.scdcActive=true;
    m.config=3;
    m.sm.state=LinkState::Connected;
    ctaVicTiming(97,m.mode);
    m.watch.linkUp(0,true);
    m.watch.silentStarts=2;
    for (;m.now<3600000;m.now+=100) {
        assert(!m.sinkLost());
        const unsigned expected=m.now<2000 ? 0 : m.now<9000 ? (m.now-1000)/1000 : 8+(m.now-9000)/10000;
        assert(m.quietWrites==expected && m.quietWrites<=368);
    }
    assert(m.quietWrites==367);
    m.now=3609000;
    m.online=true;
    for (int stop=0;stop<6;++stop) {
        auto s=m;
        if (stop==0) s.opt.no40=false;
        if (stop==1) s.opt.tvDelay=200;
        Events events{{s.now,Ready}};
        if (stop==2) events.front().kind=Unplug;
        if (stop==3) events.front().kind=Sleep;
        if (stop>=4) {
            s.callback(Mode);
            assert(s.job==Sim::SwitchDown);
            s.target.pclkKhz=stop==4 ? 340000 : 148500;
        }
        assert(!s.run(events));
        assert(s.quietWrites==m.quietWrites);
    }
}
int main() {
    slowDisplay();
    partialAfterLock();
    quietHour();
    receiverLoss();
    if (!regressions()) return 1;
    Sim deadline{};
    deadline.cable = true;
    deadline.answersAt = 3000;
    deadline.silent = true;
    assert(deadline.check() == 15000);
    deadline.silent = false;
    assert(deadline.check() == 8000);
    displays();
    for (unsigned seed : {4,86}) {
        Sim s{};
        auto events=generate(seed,s.opt);
        s.opt.miss=0; // Replay the original display kinds before adding acquisition failures.
        assert(!s.run(events) && s.restored());
        assert(s.plugRestarts==unsigned(seed==86));
    }
    for (int pulse : {0,100}) { // the lock register does not answer: lost settings come back all the same
        Sim partial{};
        partial.nak40=true;
        assert(!partial.run({{1,Plug},{20000,Reset,pulse}}) && partial.restored() && partial.starts==1);
    }
    Sim soft{};
    soft.opt={false,false,false,2500,3,1};
    assert(!soft.run({{1022,Plug}}) && soft.misses==1 && soft.starts==1 && soft.restored());
    Sim retry{};
    retry.opt={false,false,false,0,3,16};
    retry.cable=retry.ok=true;
    retry.config=3;
    retry.draws.seed(16);
    retry.startSignal(false);
    assert(retry.missed && retry.check()==15000);
    retry.write(true);
    retry.startSignal(true);
    assert(retry.missed && retry.check()==30000);
    // Several missed retries after a previously good signal each earn 15 s.
    Sim more{};
    auto established=generate(961,more.opt);
    assert(!more.run(established) && more.plugRestarts>1 && more.restored());
    Sim forced{};
    forced.opt={true,true,false,0};
    assert(!forced.run({{914,Plug},{3787,Fail,2}}) && forced.muteRestarts==1);
    assert(forced.blinkUntil==forced.attempts[2]+2000);
    retrySchedule();
    evidence();
    persistent();
    for (int i=0;i<8;++i) for (int delay=0;delay<=3000;delay+=500) {
        Options o{bool(i&1),bool(i&2),bool(i&4),delay};
        exercise({{1,Fail,2},{2,Plug}},o);
        exercise({{1,Plug},{1810,Reset,2000}},o);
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
    puts("PASS HDMI recovery and deadline regressions");
    return 0;
}
CPP
nice -n 15 clang++ -std=c++17 -O1 -Wall -Wextra -Werror -fsanitize=address,undefined \
    -fno-sanitize-recover=all -Itools -Ikexts/XeGfxIntelFB "$T/recovery.cpp" -o "$T/test"
"$T/test"

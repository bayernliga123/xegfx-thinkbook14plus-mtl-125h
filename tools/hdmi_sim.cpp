#include <algorithm>
#include <array>
#include <cassert>
#include <charconv>
#include <cstdio>
#include <cstdlib>
#include <iterator>
#include <random>
#include <vector>
#include "HdmiMode.hpp"
#include "HdmiStateMachine.hpp"
#include "HdmiEvents.hpp"
#include "SinkWatch.hpp"

using namespace HdmiB;
using std::min;
using std::max;

enum Kind { Plug, Unplug, Pulse, Reset, Restart, Standby, Zeros, Away, Ready,
            Fail, Mode, Sleep, Wake, Off, On };
constexpr const char *names[] = {"plug","unplug","pulse","reset","restart","standby",
                                "zeros","away","ready","fail","mode","sleep","wake","off","on"};
struct Event { int at; Kind kind; int arg = 0; };
using Events = std::vector<Event>;
struct Options { bool no21, no40, drop; int delay; };

static void printEvent(FILE *f, Event e) {
    fprintf(f, " %d:%s", e.at, names[e.kind]);
    if (e.arg) fprintf(f, "(%d)", e.arg);
}

static Events generate(unsigned seed, Options &opt) {
    std::mt19937 rng(seed);
    auto pick = [&](int n) { return int(rng() % n); };
    opt = {pick(4)==0, pick(4)==0, pick(3)==0, pick(7)*500};
    constexpr int widths[] = {20,100,150,250,400};
    Events events;
    int t = pick(1000);
    auto add = [&](int wait, Kind k, int arg = 0) {
        t += wait;
        events.push_back({t,k,arg});
    };
    // Mix sustained faults, tight races, and quiet intervals long enough for repeated samples.
    const int profile = pick(8);
    if (profile == 0) add(0, Fail, 1+pick(2));
    if (profile == 1) add(0, Off);
    add(1+pick(300), Plug, pick(4) ? 0 : 200+pick(1600));
    if (profile == 1) add(pick(3000)+1, On);
    if (profile == 2 || profile == 3) {
        add(4000+pick(3000), profile == 2 ? Zeros : Away);
        int bounce = pick(4);
        if (bounce % 2) {
            add(23000+pick(4000), Unplug);
            add(800+pick(1500), Plug);
        } else if (bounce == 2) add(23000+pick(4000), Pulse, widths[3+pick(2)]);
        add(26000+pick(7000), Ready);
    } else if (profile == 4) {
        int n = 4+pick(4);
        bool silent = pick(3) == 0;
        while (n--) {
            if (silent) {
                add(14000+pick(3000), Reset);
                continue;
            }
            add(4000+pick(3500), Reset, widths[pick(3)]);
            if (pick(4)==0) { add(3000, Unplug); add(900, Plug); }
        }
    } else if (profile == 5) {
        add(4000+pick(8000), Reset, pick(2) ? 0 : widths[pick(5)]);
    }
    if (profile >= 6 || pick(2)) {
        constexpr Kind kinds[] = {Plug,Unplug,Pulse,Reset,Reset,Restart,Standby,Zeros,
                                  Away,Ready,Ready,Fail,Mode,Sleep,Wake,Off,On};
        int n = 6+pick(22);
        while (n--) {
            Kind k = kinds[pick(std::size(kinds))];
            int arg = 0;
            if (k == Pulse || (k == Reset && pick(2))) arg = widths[pick(5)];
            if (k == Fail) arg = 1+pick(2);
            if (k == Plug && pick(2)) arg = 100+pick(1900);
            add(1+pick(pick(3) ? 1400 : 16000), k, arg);
        }
    }
    // Explicit recovery inputs, so the final 70 seconds never require an invisible repair.
    bool cable = false, awake = true, on = true, ready = true;
    for (auto e : events) {
        if (e.kind == Plug || e.kind == Unplug) cable = e.kind == Plug;
        if (e.kind == Sleep || e.kind == Wake) awake = e.kind == Wake;
        if (e.kind == Off || e.kind == On) on = e.kind == On;
        if (e.kind >= Restart && e.kind <= Ready) ready = e.kind == Ready;
    }
    if (!awake) add(1000, Wake);
    if (!on) add(100, On);
    if (!ready) add(200+pick(4000), Ready);
    if (!cable) add(100+pick(2000), Plug);
    return events;
}

// Diagnostic counters and pulse support may differ between header revisions.
template<class T> auto budget(const T &w, int) -> decltype(w.relinks) { return w.relinks; }
template<class T> int budget(const T &, ...) { return -1; }
template<class T> auto pulse(T &w, uint64_t t, int) -> decltype(w.pulse(t), void()) { w.pulse(t); }
template<class T> void pulse(T &, uint64_t, ...) {}
template<class T> auto started(T &w, uint64_t t, int) -> decltype(w.relinkStarted(t), void()) { w.relinkStarted(t); }
template<class T> void started(T &, uint64_t, ...) {}
// 0.9.59: the settings are written again while the signal runs.
template<class T> auto wantsRewrite(const T &w, int) -> decltype(w.rewrite) { return w.rewrite; }
template<class T> bool wantsRewrite(const T &, ...) { return false; }
template<class T> auto idle(const T &s, int) -> decltype(!s.retryCooldown && !s.hpdHighStreak) {
    return !s.retryCooldown && !s.hpdHighStreak;
}
template<class T> bool idle(const T &, ...) { return true; }

constexpr int never = 1000000000;
constexpr unsigned rule(int r) { return 1u << (r-1); }
struct Sim {
    Options opt;
    bool trace;
    HotplugStateMachine sm;
    SinkWatch watch;
    HdmiEventLog log;
    int now = 0, slept = 0, sleepStart = -1, pollAt = 0;
    int uptime() const { return (sleepStart < 0 ? now : sleepStart) - slept; }

    // Physical truth is independent of both the driver's Connected bit and SCDC reporting.
    bool cable = false, powered = true, signal = false, scdcActive = false;
    Kind sink = Ready;
    int lowUntil = 0, answersAt = 0, failures = 0, config = 0;
    int lastHpd = -1, latch = 0;
    bool high() const { return cable && now >= lowUntil; }
    bool lock() const { return cable && signal && sink == Ready && config == 3; }
    bool answers() const {
        return cable && now >= answersAt && sink != Standby && sink != Restart;
    }
    void pinChanged(bool before) {
        if (before != high() && lastHpd >= 0) latch |= high() ? 0x20 : 0x10;
    }
    void stopSignal() {
        bool h = high();
        if (signal && opt.drop) lowUntil = max(lowUntil, now+500);
        signal = false;
        pinChanged(h);
    }

    unsigned broken = 0;
    bool online = false, silent = false;
    int outSince = 0, quiet = 0;
    std::array<int,3> attempts = {-60000,-60000,-60000};
    bool connected() const { return sm.state == LinkState::Connected; }
    bool restored() const { return connected() && lock() && online; }
    void fail(int r) {
        if (trace && !(broken & rule(r)))
            fprintf(stderr, "%d R%d state=%d HPD=%d signal=%d cfg=%d lock=%d online=%d\n",
                    now,r,int(sm.state),high(),signal,config,lock(),online);
        broken |= rule(r);
    }
    int check() {
        int next = never;
        if (!cable) {
            if (now < outSince+1500) next = outSince+1500;
            else if (connected() || online) fail(2);
        }
        if (!high() || sink != Ready || sleepStart >= 0 || !powered) quiet = -1;
        else {
            if (quiet < 0) quiet = now;
            int deadline = quiet + (silent ? 15000 : 5000);
            if (now < deadline) next = deadline;
            else if (!restored()) fail(1);
        }
        return next;
    }
    void note(HdmiEvent e, uint32_t a=0, uint32_t b=0) {
        log.add(uptime(), e, uint8_t(sm.state), a,b,0);
    }
    void notify(bool up) {
        if (sleepStart >= 0) fail(5);
        if (online == up) fail(3);
        online = up;
        note(up ? HdmiEvent::Online : HdmiEvent::Offline);
        if (trace) fprintf(stderr,"%d %s\n",now,up ? "connect" : "disconnect");
    }
    void access() { if (sleepStart >= 0) fail(5); }
    bool read(int reg, uint8_t &value) {
        access();
        if (!answers()) return false;
        if (reg == 0x20) value = config;
        if (reg == 0x21) value = !opt.no21 && signal && config == 3;
        if (reg == 0x40) value = !opt.no40 && lock() ? 15 : 0;
        return true;
    }
    bool write(bool enable) {
        access();
        bool ok = answers();
        scdcActive = enable || !ok;
        // Zero-reading standby ACKs the transfer but discards the setting.
        if (ok && sink != Zeros) config = enable ? 3 : 0;
        return ok;
    }
    void cleanup() {
        access();
        if (scdcActive && high()) write(false);
    }
    bool chargeRelink = false;
    bool train() {
        if (!write(true)) return false;
        if (chargeRelink) started(watch,uptime(),0);
        chargeRelink = false;
        if (!failures) return true;
        --failures;
        cleanup();
        return false;
    }
    void external(Event e) {
        bool h = high();
        switch (e.kind) {
        case Plug:
            if (!cable) { cable = true; lowUntil = now+e.arg; }
            break;
        case Unplug:
            if (cable) outSince = now;
            cable = false; config = 0; silent = false;
            break;
        case Reset:
        case Pulse:
            if (e.kind == Reset) {
                if (config == 3 && h && !e.arg) silent = true;
                config = 0;
            }
            if (cable && e.arg) {
                silent = false;
                lowUntil = max(lowUntil, now+e.arg);
            }
            break;
        case Restart: case Standby: case Zeros:
            if (config == 3 && h) silent = true;
            sink = e.kind; config = 0; answersAt = now;
            break;
        case Away: sink = Away; break;
        case Ready:
            if (sink == Standby || sink == Restart || sink == Zeros) answersAt = now+opt.delay;
            sink = Ready;
            break;
        case Fail: failures = e.arg; break;
        default: assert(false);
        }
        pinChanged(h);
    }

    // A job owns hwLock. The monitor schedules its next poll AFTER up/down, BEFORE relink.
    enum Job { Idle, Up, Down, PowerDown, SwitchDown, Target, Finish };
    Job job = Idle;
    int due = never;
    bool ok = false, tell = false, suspending = false, relink = false, rollback = false;
    ModeTiming mode{}, target{};
    void schedule(Job j, int ms) { job = j; due = now+ms; }
    void nextPoll() {
        // Even the tick consuming the last retryCooldown unit can go idle.
        pollAt = now + (sm.state == LinkState::Disconnected && idle(sm,0) ? 1000 : 100);
    }
    uint32_t frame() {
        access();
        return uint32_t(uint64_t(uptime())*1000000/modeFrameNs(mode));
    }
    void suspend() {
        sleepStart = now;
        suspending = false;
    }
    void down(bool publish, bool power) {
        silent = false;
        tell = publish;
        stopSignal();
        schedule(power ? PowerDown : Down,100);
    }
    void switchMode(bool automatic) {
        if (!connected()) return;
        relink = automatic;
        chargeRelink = relink;
        if (relink) {
            if (lock()) fail(6);
            if (now-attempts[0] < 60000) fail(4);
            attempts = {attempts[1],attempts[2],now};
            note(HdmiEvent::Relink,1);
            if (trace) fprintf(stderr,"%d relink\n",now);
        }
        target = mode;
        if (!relink) ctaVicTiming(mode.hTotal == 4400 ? 96 : 97,target);
        sm.state = LinkState::ModeSwitching;
        stopSignal();
        schedule(SwitchDown,100);
    }
    void callback(Kind k) {
        if (k == Mode) { switchMode(false); return; }
        if (k != Wake && sm.state == LinkState::Sleeping) return;
        StateAction a;
        if (k == Sleep) { suspending = true; a = sm.onPowerOff(); }
        if (k == Wake) {
            if (sleepStart >= 0) {
                slept += now-sleepStart;
                pollAt += now-sleepStart;
                sleepStart = -1;
            }
            a = sm.onPowerOn();
        }
        if (k == Off) a = sm.onDisplayPowerOff(connected() || sm.state == LinkState::ModeSwitching);
        if (k == On) a = sm.onDisplayPowerOn();
        note(HdmiEvent::LinkPower,k == Wake || k == On,k == Sleep || k == Wake);
        if ((k == Sleep || k == Off) && (a.doTearDown || signal)) down(a.notifyDisconnect,true);
        else if (suspending) suspend();
    }
    void complete() {
        Job finished = job;
        job = Idle;
        due = never;
        switch (finished) {
        case Down: case PowerDown:
            cleanup();
            note(HdmiEvent::LinkDown);
            if (finished == Down) nextPoll();
            if (tell) notify(false);
            if (suspending) suspend(); // Reserved.hpp:931 publishes before monitor sleep.
            break;
        case Up:
            signal = ok;
            if (ok) {
                watch.linkUp(uptime(),true);
                note(HdmiEvent::LinkUp,uint32_t(mode.hActive)<<16 | mode.vActive,mode.pclkKhz);
            } else note(HdmiEvent::LinkFail,4);
            sm.onBringUpResult(ok,ok ? frame() : 0);
            nextPoll();
            if (ok) notify(true);
            else if (trace) fprintf(stderr,"%d up failed\n",now);
            break;
        case SwitchDown:
            cleanup();
            rollback = false;
            ok = train();
            schedule(Target,500);
            break;
        case Target:
            if (!ok) {
                cleanup();
                rollback = true;
                ok = high() && train();
            }
            schedule(Finish,600);
            break;
        case Finish:
            chargeRelink = false;
            signal = ok;
            if (!ok) cleanup();
            else if (!rollback) mode = target;
            sm.onBringUpResult(ok,ok ? frame() : 0);
            if (ok && !rollback) watch.linkUp(uptime(),false);
            if (!ok) notify(false);
            if (relink) note(HdmiEvent::Relink,ok && !rollback ? 2 : 3);
            if (trace) fprintf(stderr,"%d switch ok=%d rollback=%d cfg=%d lock=%d\n",
                               now,ok,rollback,config,lock());
            break;
        default: assert(false);
        }
    }
    bool sinkLost() {
        uint64_t t = uptime();
        if (!scdcActive || mode.pclkKhz <= 340000 || t < watch.due) return false;
        SinkSample s{};
        s.ok = read(0x20,s.config) && read(0x21,s.scrambler) && read(0x40,s.flags);
        bool lost = watch.sample(t,s);
        note(HdmiEvent::Sink,s.config | s.scrambler<<8 | s.flags<<16 | s.ok<<24,budget(watch,0));
        if (trace) fprintf(stderr,"%d sample ok=%d %d/%d/%d budget-used=%d due=%llu\n",
                           now,s.ok,s.config,s.scrambler,s.flags,int(budget(watch,0)),
                           (unsigned long long)watch.due);
        if (wantsRewrite(watch,0) && answers() && sink != Zeros) config = 3;
        return lost;
    }
    void poll() {
        access();
        bool h = high();
        uint32_t fc = signal ? frame() : 0;
        if (int(h) != lastHpd) note(h ? HdmiEvent::HpdHigh : HdmiEvent::HpdLow,h<<17,latch|128);
        else if (latch) note(HdmiEvent::Pin,h<<17,latch|128);
        if (h && lastHpd == 1 && latch) pulse(watch,uptime(),0);
        if (trace && (int(h) != lastHpd || latch))
            fprintf(stderr,"%d HPD=%d latch=%x\n",now,h,latch);
        lastHpd = h;
        latch = 0;
        StateAction a = sm.onPoll(h,signal,fc);
        if (a.doTearDown) down(a.notifyDisconnect,false);
        else if (a.doBringUp) {
            note(HdmiEvent::Attempt);
            if (trace) fprintf(stderr,"%d attempt\n",now);
            ctaVicTiming(97,mode);
            ok = h && train();
            schedule(Up,600);
        } else {
            bool lost = h && signal && connected() && sinkLost();
            nextPoll();
            if (lost) switchMode(true);
        }
    }

    // Jump between observable changes, including rule deadlines while hwLock is held.
    unsigned run(const Events &events) {
        std::vector<Kind> pending;
        bool awakeRequested = true;
        size_t i = 0, handled = 0;
        int end = events.empty() ? 70000 : events.back().at+70000;
        for (;;) {
            while (i < events.size() && events[i].at == now) {
                Event e = events[i++];
                if (trace) { printEvent(stderr,e); fputc('\n',stderr); }
                quiet = -1;
                if (e.kind == Off || e.kind == On) powered = e.kind == On;
                if (e.kind == Sleep || e.kind == Wake) awakeRequested = e.kind == Wake;
                if (e.kind >= Mode) pending.push_back(e.kind);
                else external(e);
                if (e.kind == Plug || e.kind == Pulse || e.kind == Reset)
                    end = max(end,now+e.arg+70000);
            }
            if (due == now) complete();
            while (job == Idle && handled < pending.size()) callback(pending[handled++]);
            if (job == Idle && sm.state != LinkState::Sleeping && now >= pollAt) poll();
            if (restored()) silent = false;
            int next = min(check(),end);
            if (now == end) {
                // Deletion must not turn a missing final recovery input into an R7 failure.
                if (cable && powered && awakeRequested && sink == Ready &&
                    (sleepStart >= 0 || !high() || !restored()))
                    fail(7);
                return broken;
            }
            if (i < events.size()) next = min(next,events[i].at);
            if (lowUntil > now) next = min(next,lowUntil);
            if (job != Idle) next = min(next,due);
            else if (sm.state != LinkState::Sleeping) next = min(next,pollAt);
            assert(next > now);
            bool h = high();
            now = next;
            pinChanged(h);
        }
    }
};

static unsigned replay(const Events &events, Options opt, bool trace=false) {
    Sim sim{};
    sim.opt = opt;
    sim.trace = trace;
    return sim.run(events);
}

static Events shorten(Events events, Options opt, int r) {
    // Preserve absolute timestamps, including alignment with poll and debounce boundaries.
    for (size_t i = events.size(); i;) {
        Events trial = events;
        trial.erase(trial.begin()+(--i));
        if (replay(trial,opt) & rule(r)) { events.swap(trial); i = events.size(); }
    }
    return events;
}

static bool number(const char *s, unsigned &n) {
    const char *end = s;
    while (*end) ++end;
    auto parsed = std::from_chars(s,end,n);
    return parsed.ec == std::errc{} && parsed.ptr == end;
}
int main(int argc, char **argv) {
    unsigned start = 1, count = 20000;
    if (argc > 3 || (argc > 1 && !number(argv[1],start)) ||
        (argc > 2 && !number(argv[2],count)) || (count && start+count-1 < start)) {
        fprintf(stderr,"usage: hdmi_sim [seed0] [count]\n");
        return 2;
    }
    unsigned shown[8]{}, broken = 0;
    bool trace = getenv("HDMI_TRACE") != nullptr;
    for (unsigned i = 0; i < count; ++i) {
        unsigned seed = start+i;
        Options opt{};
        Events events = generate(seed,opt);
        unsigned mask = replay(events,opt);
        if (mask) ++broken;
        for (int r = 1; r <= 7; ++r) {
            if (!(mask & rule(r)) || shown[r] >= 10) continue;
            ++shown[r];
            Events small = shorten(events,opt,r);
            unsigned reproduced = replay(small,opt,trace);
            assert(reproduced & rule(r));
            printf("seed=%u R%d delay=%d%s%s%s",seed,r,opt.delay,opt.no21?" no21":"",
                   opt.no40?" no40":"",opt.drop?" drop":"");
            for (auto e : small) printEvent(stdout,e);
            putchar('\n');
        }
    }
    printf("DONE %u sequences, %u broken\n",count,broken);
    return broken != 0;
}

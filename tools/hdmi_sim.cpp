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
            Fail, Swap, ReceiverDrop, Mode, Sleep, Wake, Off, On };
constexpr const char *names[] = {"plug","unplug","pulse","reset","restart","standby",
                                "zeros","away","ready","fail","swap","receiver-drop","mode","sleep","wake","off","on"};
struct Event { int at; Kind kind; int arg = 0; };
using Events = std::vector<Event>;
struct Options { bool no21, no40, drop; int delay; unsigned miss = 0, seed = 1; int tvDelay = 0; };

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
    // Keep the original event stream reproducible. This kind always reports at least one bit.
    constexpr unsigned rates[] = {0,1,3};
    opt.miss = rates[pick(3)];
    opt.seed = rng(); // Reusing seed would tie the first miss to the no21 draw.
    if (opt.miss && opt.no21) opt.no40 = false;
    // Isolate losses after successful acquisition. Keep the first draw and all restart draws intact.
    if (!(opt.no21 && opt.no40) && pick(6)==0 && std::mt19937(opt.seed)()%4 >= opt.miss) {
        if (pick(3)==0) opt.tvDelay = 200+pick(1801);
        events = {{1,Plug}};
        t = 0;
        int n = 2+pick(3);
        while (n--) {
            int duration = pick(2) ? 100+pick(5000) : 30000+pick(570000);
            add(120000+pick(120000), ReceiverDrop, duration);
            t += duration;
        }
    }
    return events;
}

// Diagnostic counters and pulse support may differ between header revisions.
template<class T> auto budget(const T &w, int) -> decltype(w.relinks) { return w.relinks; }
template<class T> int budget(const T &, ...) { return -1; }
template<class T> auto pulse(T &w, uint64_t t, int) -> decltype(w.pulse(t), void()) { w.pulse(t); }
template<class T> void pulse(T &, uint64_t, ...) {}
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
    Options opt, other;
    uint32_t display = 1;
    bool trace;
    HotplugStateMachine sm;
    SinkWatch watch;
    HdmiEventLog log;
    int now = 0, slept = 0, sleepStart = -1, pollAt = 0;
    int uptime() const { return (sleepStart < 0 ? now : sleepStart) - slept; }

    // Physical truth is independent of both the driver's Connected bit and SCDC reporting.
    bool cable = false, powered = true, signal = false, scdcActive = false, nak40 = false;
    Kind sink = Ready;
    std::mt19937 draws;
    bool missed = false;
    int receiverUntil = 0, receiverDeadline = 0, receiverAttempts = 0, statusAt = 0;
    unsigned quietWrites = 0;
    unsigned starts = 0, misses = 0, plugRestarts = 0, muteRestarts = 0;
    int extra = 0, blinkUntil = 0;
    bool mute() const { return opt.no21 && opt.no40; }
    int lowUntil = 0, answersAt = 0, failures = 0, config = 0;
    int lastHpd = -1, latch = 0;
    bool high() const { return cable && now >= lowUntil; }
    bool lock() const { return cable && signal && !missed && !receiverUntil && sink == Ready && config == 3; }
    bool scrambling() const {
        return (opt.tvDelay || !opt.no21) && signal && !missed && !receiverUntil && config == 3 && now >= statusAt;
    }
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
        if (receiverUntil) {
            quiet = -1;
            if (now >= receiverDeadline) fail(1);
            else next = receiverDeadline;
            return next;
        }
        if (!high() || sink != Ready || sleepStart >= 0 || !powered) quiet = -1;
        else {
            if (quiet < 0) quiet = now;
            // Only bring-up needs DDC before the five-second clock starts. Silent resets keep the original deadline.
            int deadline = (opt.miss || silent) ? quiet + 15000 + extra : max(quiet,answersAt) + 5000;
            // Only a permitted mute restart can interrupt a working picture.
            deadline = max(deadline,blinkUntil);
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
        if (!answers() || (nak40 && reg == 0x40)) return false;
        if (reg == 0x20) value = config;
        if (reg == 0x21) value = scrambling();
        if (reg == 0x40) value = lock() && now >= statusAt ? (opt.tvDelay ? 3 : opt.no40 ? 0 : 15) : 0;
        return true;
    }
    bool write(bool enable) {
        access();
        bool ok = answers();
        scdcActive = enable || !ok;
        // Zero-reading standby ACKs the transfer but discards the setting.
        if (ok && sink != Zeros) config = enable ? 3 : 0;
        // Each live write gives the running receiver a fresh 50% chance of acquiring the signal.
        if (ok && enable && signal && missed && !receiverUntil && config == 3 && draws()%2) missed = false;
        return ok;
    }
    void startSignal(bool retry) {
        signal = ok;
        if (!ok) return;
        const bool again = missed;
        missed = config == 3 && opt.miss && draws()%4 < opt.miss;
        // Completion includes the 200 ms scrambling check (Reserved.hpp, waitScramblingLocked).
        statusAt = now + max(0,opt.tvDelay-200);
        if (receiverUntil) {
            if (!missed) receiverUntil = 0;
            else {
                // Independent R1 clock: a failed draw earns another chance only after the timed limits.
                int next = max(now,attempts[0]+60000);
                if (receiverAttempts >= 3) {
                    constexpr int waits[] = {1,2,4,8,10};
                    next = max(next,attempts[2]+60000*waits[min(receiverAttempts-3,4)]);
                }
                receiverDeadline = next+15000;
            }
        }
        if (missed) {
            ++misses;
            if (!receiverUntil && again && (retry || (!plugRestarts && now-attempts[0] >= 60000))) extra += 15000;
        }
        ++starts;
        if (trace) fprintf(stderr,"%d start missed=%d\n",now,missed);
    }
    void cleanup() {
        access();
        if (scdcActive && high()) write(false);
    }
    bool chargeRelink = false, silentRestart = false;
    bool train() {
        if (!high() || !write(true)) return false;
        if (chargeRelink) {
            watch.relinkStarted();
            if (silentRestart) {
                ++plugRestarts;
                if (mute() && (++muteRestarts > 2 || plugRestarts > 1)) fail(6);
            }
        }
        chargeRelink = false;
        if (!failures) return true;
        --failures;
        cleanup();
        return false;
    }
    void external(Event e) {
        bool h = high();
        switch (e.kind) {
        case ReceiverDrop:
            if (!restored() || mute()) break;
            receiverUntil = now+e.arg;
            receiverDeadline = max(now,attempts[0]+60000)+15000;
            receiverAttempts = 0;
            break;
        case Swap:
            assert(!cable);
            ++display;
            opt = other;
            draws.seed(opt.seed);
            muteRestarts = 0;
            answersAt = now;
            sink = Ready;
            break;
        case Plug:
            if (!cable) {
                cable = true; lowUntil = now+e.arg;
                starts = plugRestarts = 0;
                missed = false;
            }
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
        if (!connected() || !high()) return;
        relink = automatic;
        chargeRelink = relink;
        if (relink) {
            watch.recordAttempt(uptime());
            if (receiverUntil) ++receiverAttempts;
            silentRestart = config == 3 && (receiverUntil || mute() || missed || (opt.no21 && !lock()));
            if (lock()) {
                if (!mute() || muteRestarts >= 2 || plugRestarts) fail(6);
                // Forced target and rollback failures also require two high ticks and a fresh start.
                else blinkUntil = now + 1200 + (failures >= 2 && !opt.drop ? 800 : 0);
            }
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
            startSignal(false);
            if (ok) {
                const bool newPlug = watch.unplugged || watch.displayId != display;
                watch.linkUp(uptime(),newPlug,display);
                if (!newPlug) watch.acquire(uptime());
                watch.status(scrambling(), false);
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
            // An established receiver can now have several eligible silent retries in the same plug.
            startSignal(relink && silentRestart);
            if (!ok) cleanup();
            else if (!rollback) mode = target;
            sm.onBringUpResult(ok,ok ? frame() : 0);
            if (ok) {
                watch.linkUp(uptime(),false);
                if (!relink) watch.acquire(uptime());
                watch.status(scrambling(), false);
            }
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
        const bool got20 = read(0x20,s.config);
        s.ok = (got20 && read(0x21,s.scrambler) && read(0x40,s.flags)) || (got20 && (s.config & 3) != 3);
        bool lost = watch.sample(t,s);
        note(HdmiEvent::Sink,s.config | s.scrambler<<8 | s.flags<<16 | s.ok<<24,budget(watch,0));
        if (trace) fprintf(stderr,"%d sample ok=%d %d/%d/%d budget-used=%d due=%llu\n",
                           now,s.ok,s.config,s.scrambler,s.flags,int(budget(watch,0)),
                           (unsigned long long)watch.due);
        if (wantsRewrite(watch,0)) {
            assert(job == Idle && connected() && signal && high() && sleepStart < 0 && mode.pclkKhz > 340000);
            if (s.config == 3) {
                assert(s.ok && !(s.scrambler & 1) && (s.flags & 15) != 15);
                ++quietWrites;
            }
            write(true);
        }
        return lost;
    }
    void poll() {
        access();
        bool h = high();
        uint32_t fc = signal ? frame() : 0;
        if (int(h) != lastHpd) note(h ? HdmiEvent::HpdHigh : HdmiEvent::HpdLow,h<<17,latch|128);
        else if (latch) note(HdmiEvent::Pin,h<<17,latch|128);
        if (latch) sm.onPlugPulse();
        if (h && connected() && (lastHpd == 0 || latch)) pulse(watch,uptime(),0);
        if (trace && (int(h) != lastHpd || latch))
            fprintf(stderr,"%d HPD=%d latch=%x\n",now,h,latch);
        lastHpd = h;
        latch = 0;
        StateAction a = sm.onPoll(h,signal,fc);
        watch.pin(h,uptime());
        if (a.doTearDown) down(a.notifyDisconnect,false);
        else if (a.doBringUp) {
            note(HdmiEvent::Attempt);
            if (trace) fprintf(stderr,"%d attempt\n",now);
            ctaVicTiming(97,mode);
            const bool answered = answers();
            sm.onEdidRead(answered);
            ok = answered && train();
            schedule(Up,600);
        } else {
            bool lost = h && signal && connected() && sinkLost();
            nextPoll();
            if (lost) switchMode(true);
        }
    }

    // Jump between observable changes, including rule deadlines while hwLock is held.
    unsigned run(const Events &events) {
        draws.seed(opt.seed);
        std::vector<Kind> pending;
        bool awakeRequested = true;
        size_t i = 0, handled = 0;
        int end = events.empty() ? 70000 : events.back().at+70000;
        for (;;) {
            while (i < events.size() && events[i].at == now) {
                Event e = events[i++];
                if (trace) { printEvent(stderr,e); fputc('\n',stderr); }
                extra = 0;
                quiet = -1;
                if (e.kind == Off || e.kind == On) powered = e.kind == On;
                if (e.kind == Sleep || e.kind == Wake) awakeRequested = e.kind == Wake;
                if (e.kind >= Mode) pending.push_back(e.kind);
                else external(e);
                if (e.kind == Plug || e.kind == Pulse || e.kind == Reset || e.kind == ReceiverDrop)
                    end = max(end,now+e.arg+70000);
            }
            if (receiverUntil && now >= receiverUntil && signal) {
                receiverUntil = 0;
                missed = false;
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
            if (receiverUntil > now) next = min(next,receiverUntil);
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
    unsigned counts[8]{}, broken = 0;
    bool trace = getenv("HDMI_TRACE") != nullptr;
    for (unsigned i = 0; i < count; ++i) {
        unsigned seed = start+i;
        Options opt{};
        Events events = generate(seed,opt);
        unsigned mask = replay(events,opt);
        if (mask) ++broken;
        for (int r = 1; r <= 7; ++r) {
            if (!(mask & rule(r))) continue;
            if (++counts[r] > 10) continue;
            Events small = shorten(events,opt,r);
            unsigned reproduced = replay(small,opt,trace);
            assert(reproduced & rule(r));
            printf("seed=%u R%d delay=%d miss=%u/4%s%s%s",seed,r,opt.delay,opt.miss,opt.no21?" no21":"",
                   opt.no40?" no40":"",opt.drop?" drop":"");
            if (opt.tvDelay) printf(" tv=%d",opt.tvDelay);
            for (auto e : small) printEvent(stdout,e);
            putchar('\n');
        }
    }
    for (int r = 1; r <= 7; ++r) printf("R%d %u\n",r,counts[r]);
    printf("DONE %u sequences, %u broken\n",count,broken);
    return broken != 0;
}

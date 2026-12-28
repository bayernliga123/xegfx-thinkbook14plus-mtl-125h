// pool3_model.cpp: WindowServer, CoreDisplay's surface pool, IOAccelDisplayPipe and the xeflip worker as one event model.
// The decisions are the kext's own (xeflip_pipe.h). What the others do was read from CoreDisplay and SkyLight 25G342 and
// checked against 500 measured presents: a frame starts 0.5 ms after a vblank if the pool has a surface to give, or as
// soon as a completion frees one; a surface is given back when the transaction after its own completes; the kernel
// performs a transaction only when the one before it is complete.
// build with -DBREAK=1 (complete at once, no barrier) or 2 (a lost completion): the checks must fail.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <random>
#include <vector>
#include "../XeGfxAccel/accel/xeflip_pipe.h"
#ifndef BREAK
#define BREAK 0
#endif
typedef int64_t us;
struct Load { double c, g, jitter; };          // CPU and GPU time of a frame in ms, and how much they vary (0..1)
struct Conf { int mode, limit; double hz; Load a, b; long changeEvery; bool chaos; long frames; unsigned seed; long limit3At, limit2At = 0; };
struct Result { double fps, latency; long missed, early, waits, writes, fallback; long presents; };
#define CHECK(x, m) do { if (!(x)) { printf("FAIL %s (mode %d, limit %d, %.0f Hz, frame %ld, t %lld us)\n", m, k.mode, k.limit, k.hz, done, (long long)now); exit(1); } } while (0)

struct Sim {
    Conf k; std::mt19937 r; us T, now = 0; long done = 0;
    static const us WB = 700, EVENT = 100, WAKE = 500, POLL = 4167, NEVER = INT64_MAX / 4;
    struct Txn { int surf; us ready, start; int completed; };
    std::vector<Txn> tx;
    // CoreDisplay
    int pool = 0; std::deque<int> pending; std::deque<std::pair<us, int>> events;
    // WindowServer
    enum { Sleep, Cpu, Blocked } ws = Sleep; us wsAt; bool wantReady = false; int wsSurf = -1; us wsStart = 0; long left;
    // GPU: writes still to come or running, per surface
    us gpuFree = 0; std::vector<std::pair<us, us>> gpuBusy = std::vector<std::pair<us, us>>(16, {0, 0});
    // kernel queue; perform of the head may wait inside nvXeFlip
    std::deque<int> kq; int active = -1; bool blocked = false; us blockedTill = 0;
    // kext
    int cur = -1, nxt = -1; uint8_t curEarly = 0; us curSub = 0, nxtSub = 0, readyFrom = 0, progAt = NEVER, latchAt = NEVER; int lastReady = 0, ema = 0;
    int live = -1, hold = -1; us lastLatch = 0; XfAhead ah = {}; bool off = false; us offTill = NEVER, offAt = NEVER;
    Result R = {};
    us latSum = 0; us t0 = 0, idle = 0;

    Sim(const Conf &c) : k(c), r(c.seed), T((us)(1e6 / c.hz)), wsAt(WAKE), left(c.frames) { if (k.chaos) offAt = T * 50; }
    double u() { return std::uniform_real_distribution<double>(0, 1)(r); }
    us ms(double m, double j) { return (us)(1000 * m * (1 + j * (2 * u() - 1))); }
    us vbl(us t) const { return (t / T + 1) * T; }
    const Load &load() const { return k.changeEvery && (done / k.changeEvery) & 1 ? k.b : k.a; }
    int uses(int s) const { int n = 0; for (int p : pending) n += p == s; return n; }
    int freeSurf() const { for (int s = 0; s < pool && s < k.limit; s++) if (!uses(s)) return s; return -1; }
    bool isReady() const { return pool < k.limit || freeSurf() >= 0; }

    void wsTry() {
        if (left <= 0) { wsAt = NEVER; return; }
        if (!isReady()) { wantReady = true; wsAt = now + POLL; return; }
        wantReady = false; wsSurf = freeSurf(); if (wsSurf < 0) wsSurf = pool++;
        ws = Cpu; wsStart = now; wsAt = now + ms(load().c, load().jitter);
    }
    void wsMark() {     // nvXeWsMark: the first GPU write of the frame, behind the barrier of a surface still scanned out
        if (hold == wsSurf && !off) { if (ws != Blocked) R.waits++; ws = Blocked; wsAt = now + XF_SCANOUT_HOLD_WAIT_MAX_US; return; }
        ws = Sleep;
        const us s = gpuFree > now ? gpuFree : now, e = s + ms(load().g, load().jitter); gpuFree = e; gpuBusy[wsSurf] = {s, e};
        checkWrite(wsSurf);
        tx.push_back({wsSurf, e, wsStart, 0}); pending.push_back(wsSurf); kq.push_back((int)tx.size() - 1); left--; kernel();
        wsAt = vbl(now) + WAKE;
        if (k.chaos && u() < 0.02) { wsAt += (us)(u() * 20 * T); }     // the animation pauses
    }
    void checkWrite(int s) { if (!off && live == s) CHECK(gpuBusy[s].second <= now || gpuBusy[s].first >= NEVER, "the GPU writes the surface on the panel"); }

    void complete(int t) { CHECK(tx[t].completed == 0, "a transaction completed twice"); tx[t].completed = 1; events.push_back({now + EVENT, t}); active = -1; }
    bool busy(int t) const {
        return xfPipeQueryBusy(cur >= 0, 1, 1, nxt >= 0, curEarly, (uint32_t)cur + 1, (uint32_t)nxt + 1, (uint32_t)t + 1) != 0;
    }
    void signal() { if (active >= 0 && !blocked && !busy(active)) { complete(active); kernel(); } }
    void kernel() {     // IOAccelDisplayPipe: one transaction at a time
        while (active < 0 && !kq.empty()) { active = kq.front(); kq.pop_front(); perform(active); if (blocked) return; if (!busy(active)) complete(active); }
    }
    void perform(int t) {
        if (off) { live = -1; return; }                                   // nvXeFlip refuses, the frame is copied: complete at once
        if (cur >= 0 && (k.mode == 0 || nxt >= 0)) { blocked = true; blockedTill = now + T * 5 / 4; return; }
        submit(t);
    }
    void submit(int t) {
        blocked = false;
        xfAheadSubmit(&ah, (uint32_t)tx[t].surf + 1, (uint64_t)(now - lastLatch), (uint32_t)T);
        if (k.mode == 2 && ah.early) R.fallback++;
        if (cur >= 0) {
            const int old = nxt; nxt = t; nxtSub = now;
            if (old >= 0 && xfPipeShouldSignalOverwrite(1, curEarly, 1)) signal();
            return;
        }
        cur = t; curSub = now;
        curEarly = (uint8_t)xfPipeCanEarlyStartAdaptive(xfAheadWantsEarly(&ah, k.mode), 1, 1, (uint32_t)t + 1, 1u << 31,
            (uint32_t)(tx[t].surf + 1) << 24, live < 0 ? 1u << 31 : (uint32_t)(live + 1) << 24, ema, lastReady, (uint32_t)T);
        if (BREAK == 1) curEarly = 1;
        hold = curEarly && live >= 0 && BREAK != 1 ? live : -1;
        if (curEarly) R.early++;
        begin();
    }
    void begin() { readyFrom = now; const us rd = tx[cur].ready > now ? tx[cur].ready : now; progAt = rd + WB; latchAt = NEVER; }
    void program() { lastReady = (int)(progAt - WB - readyFrom); ema = ema ? (ema * 7 + lastReady) / 8 : lastReady; progAt = NEVER; latchAt = vbl(now); }
    void finish(bool ok) {
        const int prev = cur; const uint8_t prevEarly = curEarly;
        progAt = latchAt = NEVER;
        if (ok) {
            live = tx[prev].surf; checkWrite(live);
            if (k.limit3At && done == k.limit3At) k.limit = 3;
            if (k.limit2At && done == k.limit2At) k.limit = 2;
            xfAheadLatch(&ah, prevEarly, (uint64_t)(now - curSub), (uint32_t)T);
            const us d = curSub - lastLatch; R.missed += xfMissedVblank((uint64_t)(d > 0 ? d : 0), (uint64_t)(now - lastLatch), (uint32_t)T);
            lastLatch = now; latSum += now - tx[prev].start; R.presents++; done++;
        } else live = -1;
        const int eff = xfAheadWantsEarly(&ah, k.mode) && xfPipeReadyMarginSafeEx(ema, lastReady, (uint32_t)T);
        XfPipeStepPlan p; xfPipePlanStep(ok, prevEarly, tx[prev].surf, nxt >= 0, nxt >= 0 ? tx[nxt].surf : -1, (uint32_t)nxt + 1, off, off, eff, 1, 1, &p);
        if (p.promoteNext) {
            cur = nxt; curSub = nxtSub; nxt = -1; curEarly = (uint8_t)p.nextEarlyDone;
            hold = p.holdAction == 1 && tx[prev].surf != tx[cur].surf ? tx[prev].surf : -1; begin();
            if (p.signalPrev || p.signalPromotedNext) signal();
            if (blocked) { submit(active); if (!busy(active)) complete(active); kernel(); }
        } else {
            cur = nxt = -1; curEarly = 0; hold = -1;
            if ((p.signalPrev || p.signalDroppedNext) && !(BREAK == 2 && done == 1000)) signal();
            if (blocked) { if (off) blocked = false; else submit(active); if (!busy(active)) complete(active); kernel(); }
        }
        if (ws == Blocked && hold != wsSurf) wsAt = now;
    }
    Result run() {
        us quiet = 0; long at = -1;
        for (;;) {
            us n = wsAt; const us e = events.empty() ? NEVER : events.front().first;
            for (us x : {e, progAt, latchAt, offAt, offTill, blocked ? blockedTill : NEVER}) if (x < n) n = x;
            if (left <= 0 && cur < 0 && kq.empty() && events.empty() && !blocked) break;
            CHECK(n < NEVER, "deadlock: nothing left to happen"); now = n;
            if (done + (long)events.size() != at) { at = done + (long)events.size(); quiet = now; }
            CHECK(now - quiet < 2000000, "deadlock: no frame for 2 s");
            if (now == e) {
                const int s = tx[events.front().second].surf; events.pop_front();
                size_t i = 0; while (i < pending.size() && pending[i] != s) i++;
                if (i < pending.size()) pending.erase(pending.begin(), pending.begin() + (long)i);
                if (wantReady && ws == Sleep && left > 0) wsAt = now;
            } else if (now == offAt) { off = true; offAt = NEVER; offTill = now + (us)(u() * 6 * T); if (cur >= 0) finish(false); hold = -1; if (ws == Blocked) wsAt = now;
            } else if (now == offTill) { off = false; offTill = NEVER; offAt = now + (us)(u() * 400 * T); live = -1;
                if (k.chaos && u() < 0.3) k.mode = (int)(u() * 3);         // the user switches the mode
            } else if (now == latchAt) finish(true);
            else if (now == progAt) program();
            else if (blocked && now == blockedTill) { submit(active); if (!busy(active)) complete(active); kernel(); }
            else if (ws == Sleep) wsTry(); else { if (ws == Blocked && hold == wsSurf) hold = -1; wsMark(); }
        }
        for (auto &t : tx) CHECK(t.completed == 1, "a transaction was never completed");
        CHECK(kq.empty() && cur < 0 && nxt < 0, "work left over");
        R.fps = 1e6 * (double)R.presents / (double)now; R.latency = R.presents ? (double)latSum / (double)R.presents / 1000 : 0; return R;
    }
};
int main(int argc, char **argv) {
    const long N = argc > 1 ? atol(argv[1]) : 200000; int bad = 0;
    const Load L[] = {{4.7, 6.9, 0}, {4.2, 1.7, 0}, {5.5, 2.6, 0}, {9, 9, 0}, {13, 5, 0}, {5, 13, 0}};
    printf("frames per second (delay from the start of the frame to the panel, ms); limit = surfaces the pool may hold\n");
    printf("  Hz   CPU  GPU vary |  mode 0       mode 1       mode 2     | limit 2: mode 1      mode 2\n");
    for (double hz : {60., 90., 120., 144.}) for (double j : {0., 0.3}) for (Load l : L) {
        l.jitter = j; Result x[5]; int i = 0;
        for (int lim : {3, 2}) for (int m : {0, 1, 2}) { if (lim == 2 && !m) continue; Conf c = {m, lim, hz, l, l, 0, false, 20000, 7, 0}; Sim *s = new Sim(c); x[i++] = s->run(); delete s; }
        printf("%4.0f %5.1f %4.1f %3.0f%% | %5.1f (%4.1f) %5.1f (%4.1f) %5.1f (%4.1f) | %5.1f (%4.1f) %5.1f (%4.1f)\n", hz, l.c, l.g, j * 100,
               x[0].fps, x[0].latency, x[1].fps, x[1].latency, x[2].fps, x[2].latency, x[3].fps, x[3].latency, x[4].fps, x[4].latency);
        if (x[2].fps < x[1].fps * 0.99 || x[4].fps < x[3].fps * 0.99) { printf("     ^ mode 2 is slower than mode 1\n"); bad++; }
        const double T = 1000 / hz, slow = l.c > l.g ? l.c : l.g;
        if (!j && slow + 0.8 < T && x[2].fps < hz * 0.99) { printf("     ^ mode 2 misses the full rate although neither CPU nor GPU needs a whole refresh\n"); bad++; }
        if (x[2].waits) { printf("     ^ WindowServer waited for the panel in mode 2\n"); bad++; }
    }
    for (int m : {1, 2}) { Conf c = {m, 3, 90, {4.2, 1.7, .3}, {4.7, 6.9, .5}, 300, false, 60000, 3, 0}; Sim s(c); Result x = s.run(); printf("load changes every 300 frames, 90 Hz, mode %d: %.1f fps, %ld refreshes missed\n", m, x.fps, x.missed); }
    for (unsigned s = 0; s < 8; s++) { Conf c = {(int)(s % 3), 2 + (int)(s & 1), (double[]){60, 90, 120, 144}[s & 3], {4.7, 6.9, .9}, {9, 11, .9}, 97, true, N / 8 + 1, s, 0};
        Sim *m = new Sim(c); Result x = m->run(); printf("random stops, sleeps and mode changes, seed %u: %zu transactions, each completed once; %ld early, %ld waits\n", s, m->tx.size(), x.early, x.waits); delete m; }
    {   // a pool of two that becomes one of three: early completion only until the next probe
        Conf c = {2, 2, 90, {4.7, 6.9, 0}, {4.7, 6.9, 0}, 0, false, 6000, 1, 3000}; Sim s(c); Result x = s.run();
        printf("two surfaces, three from frame 3000 on: %.1f fps, %ld presents under early completion\n", x.fps, x.fallback);
        if (x.fallback < 1000 || x.fallback > 3000 + (long)XF_AHEAD_SPAN_MAX) { printf("     ^ the fallback did not start or did not end\n"); bad++; }
    }
    for (double hz : {60., 90., 120., 144.}) {   // a pool of three that WindowServer cuts down to two of the same surfaces
        const double T = 1000 / hz; const Load l = {T * .42, T * .62, 0}; Conf c = {2, 3, hz, l, l, 0, false, 20000, 1, 0, 3000}, two = {2, 2, hz, l, l, 0, false, 20000, 1, 0};
        Sim s(c), s2(two); Result x = s.run(), y = s2.run();
        printf("%.0f Hz, three surfaces, two of them from frame 3000 on: %.1f fps (always two: %.1f), %ld presents under early completion\n", hz, x.fps, y.fps, x.fallback);
        if (x.fps < y.fps * 0.99 || x.fallback < 1000) { printf("     ^ the third surface was not forgotten\n"); bad++; }
    }
    {   // a pool of three in any order never falls back, as long as none is left out for more than two rotations
        std::mt19937 r(5); XfAhead a = {}; const uint32_t T = 11111; long wrong = 0; uint32_t age[3] = {0, 0, 0}, last = 2;
        for (uint32_t s : {1u, 2u, 3u, 1u}) xfAheadSubmit(&a, s, 100, T);
        for (long i = 0; i < 300000; i++) {
            uint32_t s = r() % 3; if (r() % 4 && i % 7) s = last == 0 ? 1 : 0;
            for (uint32_t j = 0; j < 3; j++) if (age[j] >= XF_AHEAD_RECENT) s = j;
            for (uint32_t &g : age) g++;
            age[s] = 0; last = s; xfAheadLatch(&a, 0, 2 * T, T); xfAheadSubmit(&a, s + 1, 100, T); wrong += xfAheadWantsEarly(&a, 2);
        }
        printf("three surfaces in irregular order: %ld of 300000 presents fell back\n", wrong); bad += wrong != 0;
    }
    {   // the record itself: surfaces A B C seen in rotation, then another pool of two, then that one grows
        XfAhead a = {}; const uint32_t T = 11111; auto put = [&](uint32_t s) { xfAheadLatch(&a, 0, 2 * T, T); xfAheadSubmit(&a, s, 100, T); };
        for (uint32_t s : {1u, 2u, 1u, 2u, 3u, 1u, 2u, 1u, 2u, 1u, 2u, 1u}) put(s);
        bool ok = !xfAheadWantsEarly(&a, 2) && xfAheadWantsEarly(&a, 1) && !xfAheadWantsEarly(&a, 0) && xfAheadSurfaces(&a) == 3;
        for (int i = 0; i < 12; i++) { put(7u + (uint32_t)(i & 1)); }
        ok = ok && xfAheadWantsEarly(&a, 2) && xfAheadSurfaces(&a) == 2;
        for (uint32_t s : {9u, 7u, 8u, 9u}) put(s);
        ok = ok && !xfAheadWantsEarly(&a, 2);
        for (int i = 0; i < 100; i++) { xfAheadLatch(&a, 0, 2 * T, T); xfAheadSubmit(&a, 20u + (uint32_t)(i & 1), 10 * T, T); }
        ok = ok && !xfAheadWantsEarly(&a, 2);           // single frames with pauses prove nothing
        a.n = 0xffffffffu; put(5); put(6); ok = ok && a.n == XF_AHEAD_RING + 1u && xfAheadPrev(&a, 1) == 6 && xfAheadPrev(&a, 2) == 5;
        printf("record of the surfaces: %s\n", ok ? "ok" : "WRONG"); bad += !ok;
    }
    printf("%d failure(s)\n", bad); return bad != 0;
}

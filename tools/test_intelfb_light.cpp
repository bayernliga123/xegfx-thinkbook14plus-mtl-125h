// The light of the built-in panel: BacklightLogic.hpp under a model of its two callers, as read in macOS 26.7.3 (CoreDisplay) and in Apple's
// IOGraphics source (IODisplay.cpp, IOBacklightDisplay.cpp). clang++ -std=c++17 -I. tools/test_intelfb_light.cpp && ./a.out
#undef NDEBUG
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <map>
#include <vector>
#include "../kexts/XeGfxIntelFB/BacklightLogic.hpp"

using K = XifbBlKey;
struct Machine {
    XifbBlState st;
    struct P { uint32_t max, value; };
    std::map<K, P> par;                                  // IODisplayParameters
    uint32_t period = 96000, duty = 0, pending = 0;
    bool reachable = true;
    unsigned lit = 0;

    void create() {                                      // setDisplay(), then IODisplay's replay of every parameter
        const uint32_t level = st.dark ? 0 : st.level, user = xifbBlUser(level);
        par = {{K::User, {kXifbBlUserMax, user}}, {K::UserProbe, {kXifbBlUserMax, user}}, {K::Linear, {kXifbBlMax, level}},
               {K::LinearProbe, {kXifbBlMax, level}}, {K::Power, {kXifbBlOn, kXifbBlOn}}};
    }
    void handler(K k, uint32_t v) {                      // doIntegerSet()
        const XifbBlStep s = xifbBlSetKey(st, k, v);
        assert(s.ours);
        if (s.pair != K::None) par[s.pair].value = s.pairValue;
        if (!s.light) return;
        const uint32_t out = xifbBlOut(st);
        if (!reachable) { pending = out; return; }
        pending = 0; duty = xifbBlDuty(out, period); lit++;
    }
    void set(K k, uint32_t v) { v = std::min(v, par[k].max); handler(k, v); par[k].value = v; }    // IODisplay::setForKey
    void setF(K k, double x) { set(k, (uint32_t)std::lround(std::min(1.0, std::max(0.0, x)) * par[k].max)); }
    double getF(K k) { return (double)par[k].value / par[k].max; }
    double light() const { return (double)duty / period; }
    // CoreDisplay::Display
    double linear = 1;
    void refreshUserBrightness(double u) { setF(K::UserProbe, u); linear = getF(K::LinearProbe); setF(K::Linear, linear); }
    double getUserBrightness() { setF(K::LinearProbe, linear); return getF(K::UserProbe); }
    void setDynamicLinear(double x, double dim) {        // dim: how much of the top quarter of the slider is given away on battery
        if (dim > 0) {
            setF(K::LinearProbe, x);
            const double u = getF(K::UserProbe);
            if (u > 0.75) { setF(K::UserProbe, u - (u - 0.75) * 4 * dim); x = getF(K::LinearProbe); }
        }
        linear = x; setF(K::Linear, x);
    }
    void attach() { create(); linear = getF(K::Linear); }
};

static double want(double linear) { return linear <= 0 ? 0 : 0.01 + 0.99 * linear; }

static void scales()
{
    assert(xifbBlLevel(0) == 0 && xifbBlLevel(1024) == 65536 && xifbBlLevel(5000) == 65536 && xifbBlUser(0) == 0 && xifbBlUser(65536) == 1024 && xifbBlUser(~0u) == 1024);
    for (uint32_t u = 1; u <= 1024; u++) {
        assert(xifbBlLevel(u) >= xifbBlLevel(u - 1) && xifbBlLevel(u) >= 1);
        if (u >= 8) assert(xifbBlUser(xifbBlLevel(u)) == u);
    }
    uint32_t last = 0;
    for (uint32_t v = 1; v <= 65536; v++) {
        const uint32_t u = xifbBlUser(v); assert(u >= 1 && u >= last); last = u;
        const auto off = [&](uint32_t w) { return std::abs((long)xifbBlLevel(w) - (long)v); };
        assert(off(u) <= off(u - 1 ? u - 1 : 1) && off(u) <= off(std::min(1024u, u + 1)));
    }
    for (uint32_t period : {100u, 200u, 1000u, 4095u, 19200u, 65535u, 96000u, 1000000u, 0xFFFFFFFEu}) {
        uint32_t before = 0;
        for (uint32_t v = 0; v <= 65536; v += v < 300 ? 1 : 37) {
            const uint32_t d = xifbBlDuty(v, period); assert((d == 0) == (v == 0) && d <= period && d >= before); before = d;
            const uint32_t back = xifbBlFromDuty(d, period); assert((back == 0) == (v == 0) && back <= 65536);
            const uint32_t again = xifbBlDuty(back, period); assert(period > 66000 || again == d); assert(std::abs((double)again - d) <= 1 + period / 66000.0);
        }
        assert(xifbBlDuty(65536, period) == period && xifbBlDuty(99999, period) == period);
    }
}

static void slider()
{
    Machine m; m.attach();
    for (int round = 0; round < 3; round++)
        for (int i = 0; i <= 1024; i++) {
            const double u = i / 1024.0; m.refreshUserBrightness(u);
            assert(std::fabs(m.light() - want(xifbBlLevel(i) / 65536.0)) < 2e-5);
            const double back = m.getUserBrightness();
            assert(std::fabs(back - u) <= (i < 8 ? 7.0 : 0.01) / 1024.0);
            assert(m.par[K::User].value == (i < 8 ? m.par[K::User].value : (uint32_t)i));
        }
    // the slider must not creep when macOS reads it and writes it back
    m.refreshUserBrightness(0.37); const double start = m.getUserBrightness(); const uint32_t d = m.duty;
    for (int i = 0; i < 5000; i++) m.refreshUserBrightness(m.getUserBrightness());
    assert(m.getUserBrightness() == start && m.duty == d);
}

static void ambient()
{
    Machine m; m.attach(); m.refreshUserBrightness(1.0); assert(m.duty == m.period);
    // values from the log of 31 December 2026: a dark room, a lamp on the sensor, dark again
    double before = 1;
    for (double x : {0.735692, 0.539689, 0.398317, 0.293978, 0.158201, 0.109878, 0.076316}) { m.setDynamicLinear(x, 0); assert(m.light() < before && std::fabs(m.light() - want(x)) < 2e-5); before = m.light(); }
    assert(std::fabs(m.getUserBrightness() - std::sqrt(0.076316)) < 0.001);      // and the slider follows
    for (double x : {0.148042, 0.268979, 0.417710, 0.475642}) { m.setDynamicLinear(x, 0); assert(m.light() > before); before = m.light(); }
    // on battery only the top quarter of the slider gets darker
    m.setDynamicLinear(0.25, 0.4); assert(std::fabs(m.light() - want(0.25)) < 2e-5);
    m.setDynamicLinear(1.0, 0.25); assert(m.light() > 0.5 && m.light() < 0.6);
    // a slow ramp in the dark has fine steps
    unsigned steps = 0; uint32_t last = 0;
    for (int i = 0; i <= 600; i++) { m.setDynamicLinear(0.01 + i * 0.0001, 0); assert(m.duty >= last); steps += m.duty != last; last = m.duty; }
    assert(steps > 500);
}

static void probesLightNothing()
{
    Machine m; m.attach(); m.refreshUserBrightness(0.5); const uint32_t d = m.duty; const unsigned lit = m.lit; const XifbBlState s = m.st;
    for (uint32_t v = 0; v <= 1024; v++) m.set(K::UserProbe, v);
    for (uint32_t v = 0; v <= 65536; v += 111) m.set(K::LinearProbe, v);
    assert(m.duty == d && m.lit == lit && m.st.level == s.level && !m.st.dark);
}

static void replay()
{
    std::vector<K> keys = {K::User, K::UserProbe, K::Linear, K::LinearProbe, K::Power};
    std::sort(keys.begin(), keys.end());
    do for (uint32_t level : {1u, 2u, 77u, 4932u, 9333u, 16128u, 40001u, 65535u, 65536u}) {
        Machine m; m.st.level = level; m.attach();
        for (int i = 0; i < 3; i++) for (K k : keys) m.set(k, m.par[k].value);
        assert(m.st.level == level && !m.st.dark && m.duty == xifbBlDuty(level, m.period));
    } while (std::next_permutation(keys.begin(), keys.end()));
}

static void powerAndConnections()
{
    Machine m; m.attach(); m.setDynamicLinear(0.3, 0); const uint32_t d = m.duty;
    for (int i = 0; i < 1000; i++) {                       // a television comes and goes: every time a new display object
        if (i % 3 == 0) m.handler(K::Power, kXifbBlDimmed);
        if (i % 5 == 0) m.handler(K::Power, kXifbBlOff);
        m.attach(); m.handler(K::Power, kXifbBlOn);        // updatePowerParam() of the new object
        assert(m.duty == d && std::fabs(m.linear - 0.3) < 1e-4);
    }
    m.handler(K::Power, kXifbBlDimmed); assert(m.light() > 0 && m.light() < 0.02);
    m.setDynamicLinear(0.005, 0); m.handler(K::Power, kXifbBlDimmed); assert(m.light() > 0 && m.light() < 0.02);
    m.handler(K::Power, kXifbBlOff); assert(m.duty == 0);
    m.setDynamicLinear(0.4, 0); assert(m.duty == 0);       // the room gets brighter while the panel sleeps: it stays dark
    m.handler(K::Power, kXifbBlOn); assert(std::fabs(m.light() - want(0.4)) < 2e-5);
    // sleep: the registers are out of reach for a while, the level comes later
    m.handler(K::Power, kXifbBlOff); m.reachable = false; m.handler(K::Power, kXifbBlOn); m.setDynamicLinear(0.2, 0);
    assert(m.pending == m.st.level); m.reachable = true; m.duty = xifbBlDuty(m.pending, m.period); assert(std::fabs(m.light() - want(0.2)) < 2e-5);
    // a fade: the 0 that comes with the panel dimmed or off is not the user's, the panel comes back with its level
    for (uint32_t p : {1u, 0u}) {
        Machine f; f.attach(); f.setDynamicLinear(0.4, 0); const uint32_t d = f.duty;
        f.set(K::Power, p); f.set(K::Linear, 0); f.set(K::Power, 0); f.set(K::Power, 2); assert(d && f.duty == d);
    }
    // slider at the bottom: dark, and it stays dark over a new display object until macOS asks for light
    m.refreshUserBrightness(0); assert(m.duty == 0 && m.getUserBrightness() == 0); m.attach(); m.handler(K::Power, kXifbBlOn); assert(m.duty == 0);
    m.refreshUserBrightness(1 / 16.0); assert(m.light() > 0.01 && m.light() < 0.02);
    m.handler(K::Power, 77); assert(m.st.power == kXifbBlOn);
    XifbBlState s; const XifbBlStep x = xifbBlSetKey(s, K::None, 5); assert(!x.ours && !x.light && x.pair == K::None);
}

int main()
{
    scales(); slider(); ambient(); probesLightNothing(); replay(); powerAndConnections();
    puts("PASS: the light follows the slider, the sensor and the power of the panel");
}

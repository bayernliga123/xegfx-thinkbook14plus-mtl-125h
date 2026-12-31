#!/bin/bash
# The accelerator around a restart of the panel's link: nobody asks it to stand still while it is still being told to go on, and one
# that refuses to go on is asked again without cutting the new picture's 8 s short.   test_intelfb_linkflips.sh [source folder]
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^        bool pauseFlips() {/,/^        }/p;/^        void resumeFlips()/p' "$FB/PanelLink.inc" > "$T/pause.inc"
sed -n '/^    void linkFlips() {/,/^    }/p;/^    uint64_t fLinkDue/p;/^    static uint64_t linkNs()/p;/^    void linkTimer(/,/^    }/p;/^    bool linkLooks()/p;/^    void linkNext() {/,/^    }/p;/^    void linkTick() {/,/^    }/p' "$FB/PanelLink.inc" > "$T/flips.inc"
[ -s "$T/pause.inc" ] && [ -s "$T/flips.inc" ] || { echo "FAIL the source has moved"; exit 1; }
cat > "$T/t.cpp" <<'CPP'
#undef NDEBUG
#include <assert.h>
#include <initializer_list>
#include <stdint.h>
#include <stdio.h>
struct IOLock { int n = 0; }; static void IOLockLock(IOLock *l) { assert(!l->n++); } static void IOLockUnlock(IOLock *l) { assert(l->n--); }
static uint64_t now, due; enum { kSecondScale, THREAD_NONE }; using thread_call_t = int;
static void clock_interval_to_deadline(unsigned s, int, uint64_t *d) { *d = now + s * 1000000000ull; }
static uint64_t mach_absolute_time() { return now; } static void absolutetime_to_nanoseconds(uint64_t a, uint64_t *n) { *n = a; }
static bool thread_call_enter_delayed(int, uint64_t d) { const bool was = due; due = d; return was; }
namespace XifbRestart { enum class Is { Firmware, Trial, Dark }; static unsigned look(unsigned n) { return n < 5 ? 3 : 60; } static unsigned again(Is is, unsigned t) { return is == Is::Dark ? 1 : t ? 3 : 8; } }
enum { LinkFirmware, LinkTrial, LinkDark, LinkBusy, LinkStays };
struct F; struct Host { F *f; bool flips = false; bool pauseFlips(); void resumeFlips(); };
struct Mem { Host h; };
struct F {
    IOLock l, *fModeLock = &l; Mem mem, *fLinkMem = &mem; struct { XifbRestart::Is is = XifbRestart::Is::Trial; bool used = true; bool lost() { return false; } } s, *fLink = &s;
    volatile int fLinkState = LinkTrial, fLinkGoing = 0; bool fConsoleStopping = false, away = false; unsigned fLinkTries = 0, fLinkLooks = 0; int fLinkCall = 0, refs = 1, offs = 0, ons = 0, homes = 0; bool refuse = false; uint64_t homeAt = 0;
    void retain() { ++refs; } void release() { assert(--refs > 0); } bool linkAway() const { return away; }
    bool linkAccel(bool on) { ++(on ? ons : offs); return !on || !refuse; }
    bool linkHome() { ++homes; homeAt = now; s.is = XifbRestart::Is::Firmware; fLinkState = LinkFirmware; linkNext(); mem.h.flips = true; return true; }
#include "flips.inc"
};
static F *cur; static void IOSleep(unsigned ms) { now += ms * 1000000ull; }
#define pauseFlips Host::pauseFlips
#define resumeFlips Host::resumeFlips
#include "pause.inc"
int main() {
    int bad = 0; auto say = [&](bool ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); bad |= !ok; };
    { F f; f.mem.h.f = &f; f.fLinkGoing = 1; f.mem.h.flips = true; const bool ok = f.mem.h.pauseFlips(); say(!ok && !f.offs && f.mem.h.flips, "still being told to go on after a second: no pause, and nothing forgotten");
      f.fLinkGoing = 0; say(f.mem.h.pauseFlips() && f.offs == 1 && !f.mem.h.flips, "then the pause works");
      f.s.is = XifbRestart::Is::Dark; f.fLinkGoing = 1; say(f.mem.h.pauseFlips() && f.offs == 2, "a dark panel is lit again in any case"); }
    for (int accepts : {0, 1, 2}) {                                       // the third second, the sixth, never
        F f; f.mem.h.f = &f; now = 5; due = 0; f.linkNext(); f.mem.h.flips = true; f.refuse = true; f.linkFlips(); int ticks = 0;
        while (due && now < 60000000000ull && !f.homes) { now = due; due = 0; if (++ticks > accepts) f.refuse = accepts == 2; f.linkTick(); assert(!f.l.n); }
        const uint64_t ms = (f.homeAt - 5) / 1000000; say(f.homes == 1 && ms >= 8000 && ms <= 9000 && f.ons > accepts, "the new picture has its 8 s, and the accelerator is asked again meanwhile");
    }
    return bad;
}
CPP
sed -i '' 's/bool pauseFlips()/bool Host::pauseFlips()/;s/void resumeFlips()/void Host::resumeFlips()/' "$T/pause.inc"; sed -i '' '/^#define .*Flips/d' "$T/t.cpp"
clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -I"$T" -o "$T/t" "$T/t.cpp" && "$T/t"

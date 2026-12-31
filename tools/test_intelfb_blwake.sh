#!/bin/bash
# The panel's light over display sleeps: a slider at the bottom stays dark at the wake, also for a moment, and the PWM still runs afterwards,
# because without it a new display object gets no brightness. The light code and both calls at the wake come from the source and
# run on fake registers.   test_intelfb_blwake.sh [source folder]
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^static volatile uint32_t \*gBlRegs;/,/^\/\/ <\/backlight>/p' "$FB/intelfb.cpp" | sed 's/^static volatile uint32_t \*gBlRegs;.*/static Reg *gBlRegs;/' > "$T/light.inc"
sed -n '/^        \/\/ 6\. Backlight PWM/,/^        }/p' "$FB/intelfb.cpp" > "$T/step6.inc"
sed -n '/^            else if (wasPowerOff && xifbBlGet() <= 0/,/;$/p' "$FB/intelfb.cpp" | sed 's/else if/if/' > "$T/held.inc"
sed -n '/^            xifbBlAway(false);$/,/^            }$/p' "$FB/intelfb.cpp" > "$T/begin.inc"
[ -s "$T/begin.inc" ] && [ -s "$T/light.inc" ] && [ -s "$T/step6.inc" ] && [ -s "$T/held.inc" ] || { echo "FAIL the light's code is not where it was"; exit 1; }
cat > "$T/t.cpp" <<'CPP'
#undef NDEBUG
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <random>
#include "BacklightLogic.hpp"
#include "DisplayWakeLogic.hpp"
#define XIFB_PP_STATUS 0xc7200
#define XIFB_PP_CTL    0xc7204
#define XIFB_BL_CTL  0xc8250
#define XIFB_BL_FREQ 0xc8254
#define XIFB_BL_DUTY 0xc8258
static bool mustBeDark, everLit;
struct Reg { uint32_t v; operator uint32_t() const { return v; }
    Reg &operator=(uint32_t n) { v = n; if (this == all + XIFB_BL_DUTY / 4 && n && mustBeDark) everLit = true; return *this; } static Reg all[0x100000 / 4]; };
Reg Reg::all[0x100000 / 4];
struct IOLock { int n; }; static IOLock one;
static IOLock *IOLockAlloc() { return &one; } static void IOLockFree(IOLock *) {}
static void IOLockLock(IOLock *l) { assert(!l->n); l->n = 1; } static void IOLockUnlock(IOLock *l) { assert(l->n); l->n = 0; }
template<class T> static bool OSCompareAndSwapPtr(std::nullptr_t, T *n, T **p) { if (*p) return false; *p = n; return true; }
static bool PE_parse_boot_argn(const char *, void *, size_t) { return false; }
static void IODelay(unsigned) {}
#include "light.inc"
static uint32_t rd(uint32_t o) { return gBlRegs[o / 4]; }
static void wake(bool held) {
    xifbBlAway(false);
    const bool wasPowerOff = true;
    if (!held) {
#include "step6.inc"
    } else {
#include "held.inc"
    }
}
static bool users;                                               // the last 0 or light that the user chose
static void ask(XifbBlKey k, uint32_t v) {                       // doIntegerSet()
    if (k != XifbBlKey::Power && (v || gBl.power == kXifbBlOn)) users = !v;
    const XifbBlStep s = xifbBlSetKey(gBl, k, v); if (!s.light) return;
    const uint32_t out = xifbBlOut(gBl); mustBeDark = !out; if (out) xifbBlSet(out); else xifbBlSetZero();
}
int main() {
    std::mt19937 r(112); const uint32_t period = 96000; unsigned darkWakes = 0, lost = 0;
    gBlRegs = Reg::all; gBlPresent = true; gBlSavedFreq = period; gBlSavedCtl = 0x80000000u;
    auto on = [&] { Reg::all[XIFB_BL_CTL / 4].v = 0x80000000u; Reg::all[XIFB_BL_FREQ / 4].v = period; Reg::all[XIFB_PP_CTL / 4].v = 0xabcd0007; Reg::all[XIFB_PP_STATUS / 4].v = 0x80000008; };
    on(); ask(XifbBlKey::User, 768);
    for (int i = 0; i < 100000; i++) {
        if (r() % 2) ask(r() % 2 ? XifbBlKey::User : XifbBlKey::Linear, r() % 2 ? 0 : r() % 1025);
        const bool held = r() % 4 == 0; if (held) xifbBlHold();   // PanelLink.inc has the light
        if (r() % 4) ask(XifbBlKey::Power, r() % 4 ? kXifbBlOff : kXifbBlDimmed);
        xifbBlAway(true);
        if (r() % 3 == 0) ask(XifbBlKey::Linear, r() % 2 ? 0 : 1 + r() % 65536);   // CoreDisplay writes one more
        if (r() % 2) { ++lost; Reg::all[XIFB_BL_CTL / 4].v = 0; if (r() % 2) Reg::all[XIFB_BL_FREQ / 4].v = 0; if (r() % 2) Reg::all[XIFB_PP_CTL / 4].v = 0; if (r() % 2) Reg::all[XIFB_BL_DUTY / 4].v = 0; }
        if (gBl.dark != users) { puts("FAIL dark at the wake although the user did not choose it"); return 1; }
        mustBeDark = gBl.dark; everLit = false; darkWakes += gBl.dark;
        wake(held);
        if (gBl.dark && everLit) { puts("FAIL the light comes on at the wake although the slider is at the bottom"); return 1; }
        if (held) xifbBlFree();
        if (gBl.dark) assert(!everLit && xifbBlGet() <= 0);
        if (!held) assert(xifbBlGet() >= 0);                      // the PWM runs: setDisplay() takes a new display object
        if (!held && !gBl.dark) assert(Reg::all[XIFB_BL_DUTY / 4].v);
        ask(XifbBlKey::Power, kXifbBlOn);
        if (held) { on(); if (gBl.dark) Reg::all[XIFB_BL_DUTY / 4].v = 0; }
        assert(!gBlPendingWakePwm);
        if (!held) assert(Reg::all[XIFB_BL_DUTY / 4].v == (gBl.dark ? 0 : xifbBlDuty(gBl.level, period)));
    }
    // A driver that stopped in the dark left the light held; the next one that starts gives it back to macOS.
    on(); xifbBlHold(); { Reg *fR = Reg::all;
#include "begin.inc"
    }
    xifbBlSet(30000); if (Reg::all[XIFB_BL_DUTY / 4].v != xifbBlDuty(30000, period)) { puts("FAIL the light stays held after a new start"); return 1; }
    assert(darkWakes > 1000 && lost > 1000);
    printf("PASS %u wakes with the slider at the bottom stay dark, the PWM runs after every wake\n", darkWakes);
}
CPP
clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -I"$FB" -I"$T" -o "$T/t" "$T/t.cpp" && "$T/t"

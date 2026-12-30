// test_intelfb_wake.cpp -- Host C++17 ASan+UBSan unit tests for XeGfxIntelFB 0.9.38 sleep/wake fixes:
//   1. XeGfxHDMIFramebuffer 3-state IOFramebuffer power transitions (prevents r56 _extEntry/sleepGate hang
//      AND r57 IOFramebuffer::setAttributeExt "framebuffer gated?" kernel panic).
//   2. Backlight PWM lock-out prevention (Display Off -> S0ix -> D3/MSE=0 early wake -> FullWake restore).
//   3. Pipe A PP_CONTROL / PWM_CTL / PWM_FREQ / Plane 1A surface wake recovery (+ kIOPowerStateAttribute hook).
//   4. VblLogic Display Sleep -> S0ix (FRMCOUNT reset to 0, BAR0 0xFFFFFFFF, clock rebase, 0 80us spin).
#include <assert.h>
#include <initializer_list>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../kexts/XeGfxIntelFB/BacklightLogic.hpp"
#include "../kexts/XeGfxIntelFB/VblLogic.hpp"
#include "../kexts/XeGfxIntelFB/DisplayWakeLogic.hpp"

static char *read_file_all(const char *path)
{
    FILE *f = fopen(path, "rb");
    assert(f != nullptr);
    assert(fseek(f, 0, SEEK_END) == 0);
    long sz = ftell(f);
    assert(sz > 0);
    rewind(f);
    char *buf = (char *)malloc((size_t)sz + 1u);
    assert(buf != nullptr);
    assert(fread(buf, 1u, (size_t)sz, f) == (size_t)sz);
    buf[sz] = '\0';
    fclose(f);
    return buf;
}

// What a listener (IOAcceleratorFamily2) receives, as "event(info)" text. handleEvent(4, 1) delivers 4(1) and 4(0).
static void hdmiStep(XifbWake::HdmiPowerState &st, uint32_t to, char *out)
{
    const auto p = XifbWake::planHdmiPowerChange(st, to);
    if (p.notifyWillPowerOff) strcat(out, "7 ");
    if (p.notifyWillPowerOn) strcat(out, "6 ");
    if (p.callPowerChange) strcat(out, "hw ");
    if (p.notifyDidWake) strcat(out, "4(1) 4(0) ");
    if (p.notifyDidPowerOff) strcat(out, "5 ");
    if (p.notifyDidPowerOn) strcat(out, "8 ");
}

// Reference: the event part of Apple's IONDRVFramebuffer::ndrvSetPowerState (IOGraphics-600).
static void appleStep(uint32_t &state, uint32_t to, char *out)
{
    if (to == state) return;
    const uint32_t old = state;
    const char *post = "";
    if (old == 2u) { strcat(out, "7 "); post = "5 "; }
    else if (to == 2u) { strcat(out, "6 "); post = "8 "; }
    if (!(old == 0u && to == 1u)) strcat(out, "hw ");   // our HDMI link stays asleep in a DarkWake
    state = to;
    if (old == 0u) strcat(out, "4(1) 4(0) ");
    strcat(out, post);
}

static void test_hdmi_events_match_apple(void)
{
    // Every sequence of 7 transitions: same events as Apple's driver, and each system sleep is answered exactly once.
    for (uint32_t code = 0u; code < 2187u; ++code) {
        XifbWake::HdmiPowerState st = {};
        uint32_t apple = 2u, c = code, sleeps = 0u, wakes = 0u;
        auto first = XifbWake::planHdmiPowerChange(st, 2u);   // boot: hardware on, no events
        assert(first.callPowerChange && first.powerOn && first.systemSleep && !first.notifyDidWake && !first.notifyDidPowerOn && !first.notifyWillPowerOn);
        for (int i = 0; i < 8; ++i, c /= 3u) {
            const uint32_t to = i < 7 ? c % 3u : 2u, from = st.ordinal;
            char ours[64] = "", ref[64] = "";
            hdmiStep(st, to, ours); appleStep(apple, to, ref);
            assert(!strcmp(ours, ref));
            sleeps += (from != 0u && to == 0u);
            wakes += strstr(ours, "4(1)") != nullptr;
        }
        assert(sleeps == wakes && !st.systemSleeping);
    }

    // The night of 2026-12-24: display off, sleep, two DarkWakes, full wake. The link wakes only at the end.
    XifbWake::HdmiPowerState st = {};
    (void)XifbWake::planHdmiPowerChange(st, 2u);
    for (uint32_t to : {1u, 0u, 1u, 0u, 1u, 0u}) {
        const auto p = XifbWake::planHdmiPowerChange(st, to);
        assert(!p.powerOn && p.systemSleep == (to == 0u));
        assert(to != 1u || !p.notifyDidWake || !p.callPowerChange);
    }
    auto p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.callPowerChange && p.powerOn && p.systemSleep && p.notifyDidWake && p.notifyDidPowerOn);
    // DarkWake promoted to a full wake (0 -> 1 -> 2) must also end the link's sleep.
    (void)XifbWake::planHdmiPowerChange(st, 0u);
    (void)XifbWake::planHdmiPowerChange(st, 1u);
    p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.powerOn && p.systemSleep && !p.notifyDidWake && !st.systemSleeping);
    // Display-only off and on is not a system sleep.
    p = XifbWake::planHdmiPowerChange(st, 1u);
    assert(p.callPowerChange && !p.powerOn && !p.systemSleep);
    p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.powerOn && !p.systemSleep && !p.notifyDidWake);
    // First call other than "on".
    st = {};
    p = XifbWake::planHdmiPowerChange(st, 0u);
    assert(p.callPowerChange && !p.powerOn && p.systemSleep && p.notifyWillPowerOff);

    printf("PASS: test_hdmi_events_match_apple\n");
}

static void test_backlight_lockout_and_pwm_recovery(void)
{
    // Exact r56 Display Off -> S0ix -> deferred early wake -> FullWake scenario:
    XifbBlState live = {};
    xifbBlInitDisplay(live, 700);
    assert(live.lastNonZeroBl == 700u && !live.blDark);

    // Display Off fade-out: brightness = 300 -> 1 -> 0 (must preserve lastNonZeroBl = 700!)
    XifbBlState prop = live;
    auto d = xifbBlApplyIntegerSet(prop, XifbBlKey::Brightness, 300u);
    assert(d.action == XifbBlAction::SetPwm && d.pwmValue == 300u);
    xifbBlCommitAfterHw(live, prop, d.action, true);
    assert(live.lastNonZeroBl == 700u && !live.blDark);

    prop = live;
    d = xifbBlApplyIntegerSet(prop, XifbBlKey::Brightness, 0u);
    assert(d.action == XifbBlAction::SetZero);
    xifbBlCommitAfterHw(live, prop, d.action, true);
    assert(live.lastNonZeroBl == 700u && live.blDark);

    // Early wake while BAR0 is still D3 / 0xFFFFFFFF:
    // CoreBrightness sends linear-brightness = 65536 -> hw write FAILS (hwOk = false).
    // live.blDark MUST stay true so we do NOT lock out subsequent retries!
    prop = live;
    d = xifbBlApplyIntegerSet(prop, XifbBlKey::Linear, 65536u);
    assert(d.action == XifbBlAction::WakeRestorePwm && d.pwmValue == 700u);
    bool wf = false, wc = false;
    uint32_t uf = 0u, uc = 0u;
    assert(!XifbWake::computeBlPwmWakeValues(0xFFFFFFFFu, 0xFFFFFFFFu, 0x80000000u, 19200u, &wf, &uf, &wc, &uc));
    xifbBlCommitAfterHw(live, prop, d.action, false);
    assert(live.blDark == true && live.lastNonZeroBl == 700u);

    // Next wake attempt: BAR0 is alive, but S0ixStandby cleared PWM_CTL bit 31 and DC6 zeroed FREQ.
    assert(XifbWake::computeBlPwmWakeValues(0x00000000u, 0u, 0x80000000u, 19200u, &wf, &uf, &wc, &uc));
    assert(wf && uf == 19200u && wc && uc == 0x80000000u);

    // PP_CONTROL had EDP_BLC_ENABLE (bit 2) and PANEL_POWER_ON (bit 0) cleared -> must unlock & restore.
    uint32_t newPp = 0u;
    assert(XifbWake::computePpControlWakeWrite(0x00000000u, 0x0000000Du, &newPp));
    assert(newPp == (XifbWake::kPpUnlockKey | 0x0000000Du));
    assert(!XifbWake::computePpControlWakeWrite(0xFFFFFFFFu, 0x0000000Du, &newPp));
    assert(!XifbWake::computePpControlWakeWrite(0x00000005u, 0x0000000Du, &newPp));

    // Retry linear-brightness = 65536 now succeeds -> blDark becomes false!
    prop = live;
    d = xifbBlApplyIntegerSet(prop, XifbBlKey::Linear, 65536u);
    assert(d.action == XifbBlAction::WakeRestorePwm && d.pwmValue == 700u);
    xifbBlCommitAfterHw(live, prop, d.action, true);
    assert(!live.blDark && live.lastNonZeroBl == 700u);

    // Subsequent steady-state linear-brightness = 65536 is NoOp (does not stomp user brightness).
    prop = live;
    d = xifbBlApplyIntegerSet(prop, XifbBlKey::Linear, 65536u);
    assert(d.action == XifbBlAction::NoOp);

    // Plane 1A wake surface selection (both pre-Stage-4 GOP and post-Stage-4 `xegfx-fbmove` relocated 0x80000000u)
    assert(XifbWake::choosePlane1AWakeSurf(0xB6800000u, 0xFF000000u) == 0xB6800000u);
    assert(XifbWake::choosePlane1AWakeSurf(0x00000000u, 0xB6800000u) == 0xB6800000u);
    assert(XifbWake::choosePlane1AWakeSurf(0xFFFFFFFFu, 0x00000000u) == XifbWake::kGopFallbackSurf);
    assert(XifbWake::choosePlane1AWakeSurf(0xFFFFF000u, 0xFFFFFFFFu) == XifbWake::kGopFallbackSurf);
    assert(XifbWake::choosePlane1AWakeSurf(0xB6800000u, 0xFF000000u, true) == 0xB6800000u);
    assert(XifbWake::choosePlane1AWakeSurf(0x80000000u, 0xFF000000u, true) == 0x80000000u);
    assert(XifbWake::choosePlane1AWakeSurf(0x00000000u, 0xFF000000u, true) == XifbWake::kRelocatedFallbackSurf);
    assert(XifbWake::choosePlane1AWakeSurf(0xFF000000u, 0xFEE00000u, true) == XifbWake::kRelocatedFallbackSurf);

    printf("PASS: test_backlight_lockout_and_pwm_recovery\n");
}

static void test_vbl_sleep_s0ix_frmcount_reset_and_rebase(void)
{
    const uint64_t period = 11111003ull; // 90 Hz
    const uint32_t vVis = 1600u, vTot = 1672u;

    // 1. powerOff == true -> 50 ms backoff (0 80us spin!)
    uint64_t n = XifbVbl::nextWakeAbs(false, false, false, 1000000000ull, 999000000ull, period,
                                      XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                                      0u, vVis, vTot, true);
    assert(n == 1000000000ull + XifbVbl::kBackoffNs);

    // 2. Pipe A off (!pipeOn) while BAR0 still alive -> periodAbs (~11.1 ms), NOT 80 us!
    n = XifbVbl::nextWakeAbs(false, false, false, 1000000000ull, 980000000ull, period,
                             XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                             0u, vVis, vTot, false);
    assert(n == 1000000000ull + period);

    // 3. deep_idle_rebase: now < lastAbs -> shouldFireSynthetic MUST be false (no unsigned underflow!)
    assert(!XifbVbl::shouldFireSynthetic(50000000ull, 900000000ull, period));
    assert(XifbVbl::shouldFireSynthetic(50000000ull + 3ull * period, 50000000ull, period));
    assert(!XifbVbl::shouldFireSynthetic(50000000ull + period, 50000000ull, period));

    // And nextWakeAbs with rebased now < lastAbs MUST NOT schedule far into the future!
    n = XifbVbl::nextWakeAbs(false, true, true, 50000000ull, 900000000ull, period,
                             XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                             1605u, vVis, vTot, false);
    assert(n >= 50000000ull + XifbVbl::kPollNs && n <= 50000000ull + period);

    // 4. Simulate Display Sleep -> S0ix (FRMCOUNT resets 50000 -> 0) -> 120 frames at 90 Hz: 0 stalls!
    uint32_t fVblCount = 50000u;
    uint64_t now = 2000000000ull;
    // Wake syncs fVblCount = 0 (hardware counter reset to 0 after S0ix)
    fVblCount = 0u;
    uint64_t lastAbs = now;
    uint32_t delivered = 0u;
    for (uint32_t frame = 1u; frame <= 120u; ++frame) {
        now = lastAbs + period;
        const uint32_t hwC = frame; // 1, 2, ..., 120
        assert(hwC != fVblCount);
        fVblCount = hwC;
        lastAbs = now;
        delivered++;
        uint64_t nw = XifbVbl::nextWakeAbs(false, true, true, now, lastAbs, period,
                                           XifbVbl::kEarlyNs, XifbVbl::kPollNs, XifbVbl::kBackoffNs,
                                           1602u, vVis, vTot, false);
        assert(nw > now && nw < now + period);
    }
    assert(delivered == 120u);

    printf("PASS: test_vbl_sleep_s0ix_frmcount_reset_and_rebase\n");
}

static void test_r58_source_contracts(void)
{
    char *fb = read_file_all("kexts/XeGfxIntelFB/intelfb.cpp");
    assert(strstr(fb, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxIntelFB, \"0.9.67\"") != nullptr);
    assert(strstr(fb, "#include \"DisplayWakeLogic.hpp\"") != nullptr);
    assert(strstr(fb, "attribute == kIOPowerStateAttribute || attribute == kIOPowerAttribute") != nullptr);
    assert(strstr(fb, "const bool wasPowerOff = fPipeAPowerOff;") != nullptr);
    assert(strstr(fb, "xifbVerifyAndRestorePipeAOnWake()") != nullptr);
    assert(strstr(fb, "xifbResumePipeAVbl()") != nullptr);
    assert(strstr(fb, "xifbBlCommitAfterHw(") != nullptr);
    assert(strstr(fb, "gBlPresent") != nullptr);
    assert(strstr(fb, "XifbVbl::shouldFireSynthetic(") != nullptr);
    free(fb);

    char *hdmi = read_file_all("kexts/XeGfxIntelFB/HdmiFramebuffer.hpp");
    assert(strstr(hdmi, "registerPowerDriver(this, states, 3)") != nullptr);
    assert(strstr(hdmi, "setPowerState(unsigned long") == nullptr);
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyDidWake, (void *)1)") != nullptr);
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyDidPowerOn)") != nullptr);
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyWillPowerOff)") != nullptr);
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyWillSleep") == nullptr);   // IOFramebuffer posts it
    assert(strstr(hdmi, "XifbWake::planHdmiPowerChange(") != nullptr);
    // P0 regression guard: inside if (attribute == kIOPowerAttribute) { ... }, MUST return kIOReturnSuccess
    // directly and NEVER call IOFramebuffer::setAttribute(attribute, value) (prevents setAttributeExt panic!).
    const char *pwrBranch = strstr(hdmi, "if (attribute == kIOPowerAttribute)");
    assert(pwrBranch != nullptr);
    const char *branchEnd = strstr(pwrBranch, "return kIOReturnSuccess;");
    assert(branchEnd != nullptr);
    const char *baseCall = strstr(pwrBranch, "IOFramebuffer::setAttribute(");
    assert(baseCall != nullptr && baseCall > branchEnd);
    free(hdmi);

    char *plist = read_file_all("kexts/XeGfxIntelFB/Info.plist");
    assert(strstr(plist, "<string>0.9.67</string>") != nullptr);
    free(plist);

    printf("PASS: test_r58_source_contracts\n");
}

int main(void)
{
    test_hdmi_events_match_apple();
    test_backlight_lockout_and_pwm_recovery();
    test_vbl_sleep_s0ix_frmcount_reset_and_rebase();
    test_r58_source_contracts();
    printf("ALL XeGfxIntelFB 0.9.53 WAKE TESTS PASSED\n");
    return 0;
}

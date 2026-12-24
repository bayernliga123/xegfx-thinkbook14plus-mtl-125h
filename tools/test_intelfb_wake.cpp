// test_intelfb_wake.cpp -- Host C++17 ASan+UBSan unit tests for XeGfxIntelFB 0.9.38 sleep/wake fixes:
//   1. XeGfxHDMIFramebuffer 3-state IOFramebuffer power transitions (prevents r56 _extEntry/sleepGate hang
//      AND r57 IOFramebuffer::setAttributeExt "framebuffer gated?" kernel panic).
//   2. Backlight PWM lock-out prevention (Display Off -> S0ix -> D3/MSE=0 early wake -> FullWake restore).
//   3. Pipe A PP_CONTROL / PWM_CTL / PWM_FREQ / Plane 1A surface wake recovery (+ kIOPowerStateAttribute hook).
//   4. VblLogic Display Sleep -> S0ix (FRMCOUNT reset to 0, BAR0 0xFFFFFFFF, clock rebase, 0 80us spin).
#include <assert.h>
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

static void test_hdmi_3state_darkwake_fullwake(void)
{
    XifbWake::HdmiPowerState st = {};

    // 1. Boot initial power-on (0 -> 2): MUST emit DidWake((void *)1) (wakeupGate + bit 0x20) + DidPowerOn((void *)1).
    auto p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.notifyDidWake && p.didWakePowerOn && p.notifyDidPowerOn && !p.notifyWillPowerOff && !p.notifyWillSleep);
    assert(p.callPowerChange && p.powerOn && p.systemSleep);
    assert(st.ordinal == 2u && st.initialized && !st.systemSleeping);

    // Idempotent repeat (2 -> 2): no-op.
    p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(!p.notifyDidPowerOn && !p.notifyDidWake && !p.callPowerChange);

    // 2. Display sleep / clamp (2 -> 1): display-only power off, systemSleeping remains false.
    p = XifbWake::planHdmiPowerChange(st, 1u);
    assert(p.notifyWillPowerOff && !p.notifyWillSleep && !p.notifyDidPowerOn && !p.notifyDidWake);
    assert(p.callPowerChange && !p.powerOn && !p.systemSleep);
    assert(st.ordinal == 1u && !st.systemSleeping);

    // 3. System S0ix sleep (1 -> 0): WillSleep + systemSleep=true, no duplicate WillPowerOff.
    p = XifbWake::planHdmiPowerChange(st, 0u);
    assert(p.notifyWillSleep && !p.notifyWillPowerOff && !p.notifyDidWake);
    assert(p.callPowerChange && !p.powerOn && p.systemSleep);
    assert(st.ordinal == 0u && st.systemSleeping);

    // 4. DarkWake clamped (0 -> 1, exact 13:21:24.331 trace): DidWake(nullptr) only, zero MMIO, systemSleeping stays true!
    p = XifbWake::planHdmiPowerChange(st, 1u);
    assert(p.notifyDidWake && !p.didWakePowerOn && !p.notifyDidPowerOn && !p.callPowerChange);
    assert(st.ordinal == 1u && st.systemSleeping);

    // 5. FullWake clamp removed (1 -> 2, exact 13:21:24.556 trace):
    //    MUST pass systemSleep=true to exit HdmiManager LinkState::Sleeping AND emit DidWake((void *)1) + DidPowerOn((void *)1)!
    p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.callPowerChange && p.powerOn && p.systemSleep);
    assert(p.notifyDidWake && p.didWakePowerOn && p.notifyDidPowerOn);
    assert(st.ordinal == 2u && !st.systemSleeping);

    // 6. Direct S0ix sleep & wake (2 -> 0 -> 2).
    p = XifbWake::planHdmiPowerChange(st, 0u);
    assert(p.notifyWillSleep && p.notifyWillPowerOff && p.callPowerChange && !p.powerOn && p.systemSleep);
    p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.callPowerChange && p.powerOn && p.systemSleep && p.notifyDidWake && p.didWakePowerOn && p.notifyDidPowerOn);
    assert(st.ordinal == 2u && !st.systemSleeping);

    // 7. Display-only sleep & wake (2 -> 1 -> 2): MUST emit DidWake((void *)1) so wakeupGate(&this->0x188) fires!
    p = XifbWake::planHdmiPowerChange(st, 1u);
    assert(p.notifyWillPowerOff && p.callPowerChange && !p.powerOn && !p.systemSleep);
    p = XifbWake::planHdmiPowerChange(st, 2u);
    assert(p.notifyDidWake && p.didWakePowerOn && p.notifyDidPowerOn && p.callPowerChange && p.powerOn && !p.systemSleep);

    printf("PASS: test_hdmi_3state_darkwake_fullwake\n");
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
    assert(strstr(fb, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxIntelFB, \"0.9.48\"") != nullptr);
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
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyDidWake, plan.didWakePowerOn ? (void *)1 : nullptr)") != nullptr);
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyDidPowerOn, (void *)1)") != nullptr);
    assert(strstr(hdmi, "handleEvent(kIOFBNotifyWillPowerOff, (void *)1)") != nullptr);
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
    assert(strstr(plist, "<string>0.9.48</string>") != nullptr);
    free(plist);

    printf("PASS: test_r58_source_contracts\n");
}

int main(void)
{
    test_hdmi_3state_darkwake_fullwake();
    test_backlight_lockout_and_pwm_recovery();
    test_vbl_sleep_s0ix_frmcount_reset_and_rebase();
    test_r58_source_contracts();
    printf("ALL XeGfxIntelFB 0.9.48 WAKE TESTS PASSED\n");
    return 0;
}

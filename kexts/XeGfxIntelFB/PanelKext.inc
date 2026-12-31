    // PanelKext.inc -- the part of XeGfxIntelFramebuffer that offers and changes the built-in panel's refresh rate; the
    // rules and the register work are in PanelRate.hpp. Included inside the class.
    // One driver mode per EDID rate that can be reached from the running one without starting the link again. macOS makes
    // every scaled size at each of them. The list is fixed at controller open. Changes happen only under fModeLock.
    // Boot-arg xeintelfb_panel=0: nothing here runs, one mode as before. =1: also after a change that ended the last start.
    static XeGfxIntelFramebuffer *sPanel;
    struct PanelIo : EdpIo {
        IOSimpleLock *l; IOInterruptState is;
        PanelIo(volatile uint32_t *regs, IOSimpleLock *lock) : EdpIo{regs}, l(lock), is(0) {}
        uint64_t ns() { uint64_t v; absolutetime_to_nanoseconds(mach_absolute_time(), &v); return v; }
        void lock() { is = IOSimpleLockLockDisableInterrupt(l); }
        void unlock() { IOSimpleLockUnlockEnableInterrupt(l, is); }
    };
    XifbPanel::Timing fRates[XifbPanel::kMaxRates] = {}, fShown[XifbPanel::kMaxRates] = {}, fPanelTiming = {};   // EDID; advertised modes; what ran at start
    unsigned fRateN = 0, fRateBest = XifbPanel::kMaxRates, fRateWant = XifbPanel::kMaxRates;                     // fRateWant: macOS's choice
    uint32_t fRateMask = 0, fPanelBlank = 0, fWmClk = 0;
    int32_t fFirstExtra = 0;                                               // 0: one mode only
    bool fPanelRatesPending = false;
    XifbPanel::Allow fAllow = {};
    bool fMsaSet = false, fPanelOff = false, fTrialDone = false;
    XifbPanel::How fTrialHow = XifbPanel::How::None;
    uint64_t fPanelStartNs = 0;
    IOSimpleLock *fPanelLock = nullptr;
    thread_call_t fTrialCall = nullptr;
    unsigned fTrialBack = 0;                                               // not 0: the old rate has to come back, fTrialCall is set
    bool fTrialSeen = false;                                               // the trial showed its picture
    XifbPanel::How fSeenHow = XifbPanel::How::None;                        // how that trial was made
    bool fTryMark = false;                                                 // XIFB_PANEL_TRY_VAR holds this start's 1
    XifbPanel::Hw fHome = {}; XifbPanel::Timing fHomeTiming = {};          // the registers and the published timing of fHomeRate
    unsigned fHomeRate = XifbPanel::kMaxRates; uint32_t fHomeBlank = 0;                                          // the last rate that was seen to run

    bool isExtraRate(IODisplayModeID mode) {
        return fFirstExtra && mode != nativeMode() && XifbPanel::rateOf((int32_t)mode, fRateMask, fRateBest, nativeMode(), fFirstExtra) < fRateN;
    }
    unsigned rateIndex(IODisplayModeID mode, bool tableOnly = false) {
        if (!fFirstExtra) return XifbPanel::kMaxRates;
        uint8_t r = 0;
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        const bool scaled = fModeState.queryRate((int32_t)mode, &r, tableOnly);
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        return scaled ? r : XifbPanel::rateOf((int32_t)mode, fRateMask, fRateBest, nativeMode(), fFirstExtra);
    }
    void timingFor(IODisplayModeID mode, uint32_t t[13]) {
        const unsigned i = rateIndex(mode);
        bcopy(i < fRateN ? (const void *)&fShown[i] : (const void *)fTiming, t, sizeof fTiming);
    }
    uint32_t hzFor(IODisplayModeID mode) {
        const unsigned i = rateIndex(mode);
        return i < fRateN ? XifbPanel::hz16(fShown[i]) : fHz16;
    }
    // A timing macOS asks about: the rate with its refresh, else the best one.
    unsigned rateOfRequest(const IODetailedTimingInformationV2 &d) {
        if (!fFirstExtra) return XifbPanel::kMaxRates;
        const unsigned i = XifbPanel::rateOfTiming(fRates, fRateN, fRateMask, d.pixelClock,
            ((uint64_t)d.horizontalActive + d.horizontalBlanking) * ((uint64_t)d.verticalActive + d.verticalBlanking));
        return i < fRateN ? i : fRateBest;
    }
    uint32_t hzOfRequest(const IODetailedTimingInformationV2 &d) {
        const unsigned i = rateOfRequest(d);
        return i < fRateN ? XifbPanel::hz16(fShown[i]) : fHz16;
    }

    // 1.25 refresh periods in us, XeGfxAccel's limit for a flip; it reads the property again while it runs.
    void publishFlipWait(uint64_t ns) {
        const uint64_t us = ((ns + 500ull) / 1000ull * 5ull + 2ull) / 4ull;
        if (us < 1000 || us > 100000) return;                              // outside 12 to 1250 Hz: a broken timing
        setProperty("NVRMFlipWaitUs", us, 64);
        XIFBLOG("NVRMFlipWaitUs %llu us", us);
    }
    void publishTiming(const XifbPanel::Timing &t, uint32_t blank) {
        bcopy(&t, fTiming, sizeof fTiming);
        fHasTiming = true;
        fHz16 = XifbPanel::hz16(t);
        fExactPeriodNs = XifbPanel::periodNs(t);
        if (fVblLock) IOLockLock(fVblLock);
        fVVis = blank; fVTot = t.vt;
        if (fVblPeriodAbs) nanoseconds_to_absolutetime(fExactPeriodNs, &fVblPeriodAbs);
        if (fVblLock) IOLockUnlock(fVblLock);
        if (OSData *d = OSData::withBytes(&t, sizeof t)) { setProperty("NVRMTiming", d); d->release(); }
        setProperty("IOFBCurrentPixelCount", XifbPanel::pixels(t), 64);
        setProperty("IOFBCurrentPixelClock", (uint64_t)t.clk, 64);
        XIFBLOG("timing %ux%u, pixel clock %u Hz, totals %ux%u, %u.%03u Hz (period %llu ns), vertical blank from line %u",
                t.ha, t.va, t.clk, t.ht, t.vt, t.mHz / 1000, t.mHz % 1000, fExactPeriodNs, blank);
        publishFlipWait(fExactPeriodNs);
    }

    static uint32_t panelSum(const uint8_t *e, int n) { uint32_t h = 2166136261u; for (int i = 0; i < n; i++) h = (h ^ e[i]) * 16777619u; return h; }
    // At start, before anything is shown: what runs, what the panel can do, which rates can be reached. Writes no
    // display register, only the AUX channel's. The restart of the link for a firmware that leaves it too slow
    // (EdpStart.hpp) belongs in front of readHw() here: before the framebuffer is handed out.
    void panelRead(IOPCIDevice *pci, uint32_t meas) {
        using namespace XifbPanel;
        int arg = -1; (void)PE_parse_boot_argn("xeintelfb_panel", &arg, sizeof arg);
        Hw h;
        PanelIo io(gRegs, nullptr);
        readHw(io, h);
        fHz16 = meas;
        if (!fEdidLen) return;
        const unsigned len = (unsigned)fEdidLen;
        if (h.t.ha) fRateN = edidRates(fEdid, len, h.t.ha, h.t.va, fRates);
        if (!fRateN) eachTiming(fEdid, len, [&](const Timing &t) { if (!fRateN) fRates[fRateN++] = t; });
        const unsigned now = runningRate(fRates, fRateN, h, meas);
        fRateWant = now;
        if (now < fRateN) fPanelTiming = wayTo(fRates, fRateN, now, h, fAllow, now).t;
        else if (!h.why) fPanelTiming = h.t;                               // the firmware runs a rate the EDID does not have
        else if (fRateN) {                                                 // registers not understood: the nearest rate, if it is near
            unsigned b = 0;
            auto off = [&](unsigned i) { const uint32_t x = hz16(fRates[i]); return x > meas ? x - meas : meas - x; };
            for (unsigned i = 1; i < fRateN; i++) if (meas && off(i) < off(b)) b = i;
            fPanelTiming = fRates[b];
        }
        if (fPanelTiming.clk) fHz16 = hz16(fPanelTiming);
        fPanelBlank = blankStart(io, h); if (!fPanelBlank || h.why) fPanelBlank = fPanelTiming.va;
        fWmClk = h.t.clk;
        fPanelStartNs = io.ns();

        Caps c = {}; unsigned type = 99; bool vrr = true;
        const bool caps = readCaps(io, c);
        const Drrs d = xifbVbt(pci, fEdid, &type, &vrr);
        fAllow = allow(fEdid, len, c, d, vrr);
        uint8_t ok[5], tried = 0;
        const uint32_t sum = panelSum(fEdid, fEdidLen);
        if (xifbNvGet(XIFB_PANEL_OK_VAR, ok, 5) == 5 && !memcmp(ok, &sum, 4)) {
            fAllow.cmtg = ok[4] == (uint8_t)How::StretchCmtg; fAllow.seamless |= ok[4] == (uint8_t)How::Mn;
        }
        (void)xifbNvGet(XIFB_PANEL_TRY_VAR, &tried, 1);
        if (tried == 1) { tried = 2; xifbNvPut(XIFB_PANEL_TRY_VAR, &tried, 1); }
        if (arg == 1 && tried) { tried = 0; xifbNvPut(XIFB_PANEL_TRY_VAR, &tried, 1); }
        fPanelOff = arg == 0 || tried == 2;
        fRateMask = reachable(fRates, fRateN, h, fAllow, now);

        XIFBLOG("panel: link %u kHz x%u, %u bpp, pixel clock %u kHz, %ux%u, CDCLK %u kHz, M/N %x/%x %x/%x, VRR %08x %u-%u, CMTG %08x %s%s%s",
                h.linkKHz, h.lanes, h.bpp, h.t.clk / 1000, h.t.ht, h.t.vt, h.cdclkKHz, h.dm, h.dn, h.lm, h.ln, xr(0x60420), xr(0x60434) + 1, xr(0x60424) + 1,
                xr(0x6fa88), h.cmtg ? "leads" : "does not lead", h.why ? ", not understood: " : "", h.why ? h.why : "");
        XIFBLOG("panel: DPCD %s rev %02x eDP %02x, %u lanes, %u link rates up to %u kHz, own timing %s; EDID range %u-%u Hz; VBT DRRS %s, type %u, variable %s; variable rate %s; trial %s%s",
                caps ? "read" : "NOT read", c.rev, c.edpRev, c.maxLanes, c.nRates, c.nRates ? c.kHz[c.nRates - 1] : 0, c.ownTiming ? "yes" : "no", fAllow.minHz, fAllow.maxHz,
                name(d), type, vrr ? "allowed" : "forbidden", fAllow.variable ? "possible" : "not possible", fAllow.cmtg ? "confirmed" : "none",
                arg == 0 ? "; off by boot-arg" : tried == 2 ? "; off: a change of the rate ended the last start" : "");
        Allow all = fAllow; all.cmtg = all.seamless = true;
        for (unsigned i = 0; i < fRateN; i++) {
            const Way w = wayTo(fRates, fRateN, i, h, fAllow, now);
            const How after = wayTo(fRates, fRateN, i, h, all, now).how;
            XIFBLOG("panel: %u.%03u Hz: %s%s%s, needs a link of %u kHz", fRates[i].mHz / 1000, fRates[i].mHz % 1000, name(w.how),
                    w.how == How::None && after != How::None ? ", only after a confirmed trial: " : "", w.how == How::None && after != How::None ? name(after) : "",
                    linkFor(c, fRates[i].clk, h.lanes ? h.lanes : 4, h.bpp ? h.bpp : 24));
        }
    }
    void panelStart() {
        fPanelLock = IOSimpleLockAlloc();
        fTrialCall = thread_call_allocate(trialThunk, this);
        if (!fPanelLock || !fTrialCall || !fR || !fRateN || xifbProbeOn()) return;
        sPanel = this;
        panelSysctls(true);
        if (fPanelOff || !(fRateMask & (fRateMask - 1))) { fRateMask = 0; XIFBLOG("panel: one refresh rate offered"); return; }
        fPanelRatesPending = true;
    }
    // NDRV opens in enableController(). An empty list leaves the rates pending for the next open.
    void panelOfferRates() {
        using namespace XifbPanel;
        if (!__atomic_load_n(&fPanelRatesPending, __ATOMIC_RELAXED)) return;
        IOItemCount n = IONDRVFramebuffer::getDisplayModeCount();
        IODisplayModeID *ids = n ? (IODisplayModeID *)IOMalloc(sizeof *ids * n) : nullptr;
        if (!ids) return;
        int32_t top = 0;
        if (IONDRVFramebuffer::getDisplayModes(ids) == kIOReturnSuccess) for (IOItemCount i = 0; i < n; i++) if (ids[i] > top) top = ids[i];
        IOFree(ids, sizeof *ids * n);
        if (!top || !__atomic_exchange_n(&fPanelRatesPending, false, __ATOMIC_RELAXED)) return;
        const unsigned best = fastest(fRates, fRateN, fRateMask);
        IOLockLock(fModeLock);
        rememberHome();                                                    // the firmware's rate is the way back
        if (best != fRateWant && panelSet(best, fAllow)) { fRateWant = best; rememberHome(); }
        PanelIo io(fR, fPanelLock); Hw h;
        readHw(io, h);
        const unsigned now = runningRate(fRates, fRateN, h, 0);
        for (unsigned i = 0; i < fRateN; i++) {
            const Way w = wayTo(fRates, fRateN, i, h, fAllow, now);
            if (w.how == How::None) fRateMask &= ~(1u << i);
            // CMTG rounds to whole lines. Advertise the EDID mode, but panelSet still programs and publishes the actual timing.
            else fShown[i] = w.how == How::StretchCmtg ? fRates[i] : w.t;
        }
        if (now == fRateWant && (fRateMask & (fRateMask - 1))) { fRateBest = fastest(fRates, fRateN, fRateMask); fFirstExtra = top + 1; }
        IOLockUnlock(fModeLock);
        XIFBLOG("panel: %u refresh rates offered, native mode %d, first other mode %d", (unsigned)__builtin_popcount(fRateMask), (int)nativeMode(), (int)fFirstExtra);
    }
    // One change, checked; fModeLock held, display on. About 0.3 s. Whatever runs afterwards is published.
    bool panelSet(unsigned i, const XifbPanel::Allow &a) {
        using namespace XifbPanel;
        PanelIo io(fR, fPanelLock); Hw h;
        readHw(io, h);
        const unsigned now = runningRate(fRates, fRateN, h, 0);
        const Way w = wayTo(fRates, fRateN, i, h, a, now);
        if (w.how == How::None) {
            XIFBLOG("panel: %u.%03u Hz refused: %s", fRates[i].mHz / 1000, fRates[i].mHz % 1000,
                    h.why ? h.why : h.cmtg && !a.cmtg ? "the common timing generator leads, and no trial on this panel is confirmed" : "the running link does not carry it");
            return false;
        }
        if (w.how == How::Stay) return true;
        const bool early = io.ns() - fPanelStartNs < 120ull * 1000000000ull;                    // as long as the boot guard counts
        const bool marked = fTryMark;                                      // an earlier change is not confirmed yet
        if (early) tryMark(true);
        const Sw s = change(io, w, fEdpLanes, &fWmClk);
        if (s != Sw::Stuck) tryMark(s == Sw::Refused && marked);           // Stuck: goHome() does it. A Mac switched off in the dark must not do it again
        const bool lines = w.how == How::Stretch || w.how == How::StretchCmtg;
        if (s == Sw::Ok && lines) fMsaSet = true;
        if (s != Sw::Ok) { readHw(io, h); const Way is = wayTo(fRates, fRateN, now, h, a, now); if (s == Sw::Stuck && is.how == How::Stay) publishTiming(is.t, blankStart(io, h)); }
        else { readHw(io, h); const uint32_t seen = edgeLine(io, w.t.va), blank = seen ? seen : blankStart(io, h); XIFBLOG("panel: the frame counter steps at line %u, expected %u", seen, blankStart(io, h)); publishTiming(w.t, blank); }
        XIFBLOG("panel: %u.%03u Hz by %s: %s", w.t.mHz / 1000, w.t.mHz % 1000, name(w.how), name(s));
        setProperty("XIFBPanelLast", name(s));
        fTrialHow = w.how;
        if (s == Sw::Stuck) oldRateLater();                                // neither the new nor the old rate is confirmed
        return s == Sw::Ok;
    }
    void tryMark(bool on) { if (on == fTryMark) return; fTryMark = on; const uint8_t v = on; xifbNvPut(XIFB_PANEL_TRY_VAR, &v, 1); }
    void rememberHome() {                                                  // fModeLock held, display on, the published timing runs
        PanelIo io(fR, fPanelLock); XifbPanel::Hw h;
        XifbPanel::readHw(io, h);
        const unsigned now = XifbPanel::runningRate(fRates, fRateN, h, 0);
        if (h.why || now >= fRateN) return;                                // the last good one stays
        fHomeRate = now;
        fHome = h; fHomeBlank = fVVis; bcopy(fTiming, &fHomeTiming, sizeof fHomeTiming);
    }
    // Back to the remembered registers, also when panelSet() refuses because the picture is not what the registers say.
    // Any rate that ran is better than none: macOS's choice, when it did not work, is tried again at the next wake.
    bool goHome() {
        if (fHomeRate >= fRateN) return false;
        PanelIo io(fR, fPanelLock); XifbPanel::Hw h; uint8_t st[3];
        const XifbPanel::Sw s = XifbPanel::goHome(io, fHome, fTrialHow != XifbPanel::How::Mn);
        XifbPanel::readHw(io, h);
        if (!h.why && h.t.vt == fHome.t.vt && h.lm == fHome.lm) publishTiming(fHomeTiming, h.vrr == fHome.vrr ? fHomeBlank : XifbPanel::blankStart(io, h));
        const bool lost = fEdpLanes && XifbEdp::check(io, fEdpLanes, st) == XifbEdp::Link::Lost;
        XIFBLOG("panel: old registers written back: %s%s", s == XifbPanel::Sw::Ok ? "ok" : "not confirmed", lost ? ", the panel reports no link" : "");
        if (s != XifbPanel::Sw::Ok || lost) return false;
        tryMark(false);
        return true;
    }
    // setDisplayMode: macOS's choice. fModeLock held. With the display off it is made at the wake. A change of the size
    // alone never fails because of the rate that already runs.
    bool panelChoose(unsigned i) {
        if (i >= fRateN || !(fRateMask >> i & 1)) return false;
        const bool later = fPipeAPowerOff || (fLinkState && linkAway());   // or when linkShow() has the firmware's picture back
        // The new picture of a link restart ends here, unless it is the only one that comes up.
        if (fLinkState && !later && (fLink->stuck || !linkHome())) return i == fRateWant;
        if (!later && !panelSet(i, fAllow)) return i == fRateWant;
        if (!later) fTrialSeen = false;                                    // a trial that ends early proves nothing
        fRateWant = i;
        if (!later) rememberHome();
        return true;
    }
    // The last step of a wake: the panel forgot its DPCD, and the pipe may have come back with other registers.
    void panelWake() {
        if (fLinkState) return;                                             // PanelLink.inc brings the picture back
        if (!fRateN || fRateWant >= fRateN || !fPanelLock || (!fFirstExtra && !fMsaSet && !fTrialBack)) return;
        IOLockLock(fModeLock);
        PanelIo io(fR, fPanelLock); XifbPanel::Hw h; uint8_t was;
        const bool ended = fTrialBack != 0;
        fTrialBack = 0;
        if (fMsaSet && !XifbPanel::ignoreMsa(io, was)) XIFBLOG("wake: the panel does not take DPCD 0x107 bit 7");
        XifbPanel::Allow a = fAllow; a.cmtg = a.seamless = true;           // back from a trial that the sleep ended
        XifbPanel::readHw(io, h);
        const unsigned now = XifbPanel::runningRate(fRates, fRateN, h, 0);
        if (now == fRateWant && (fHomeRate != now || h.vrr != fHome.vrr || h.cmtg != fHome.cmtg)) {    // the pipe came back with it by itself, or another timing generator leads: the blank starts elsewhere
            publishTiming(XifbPanel::wayTo(fRates, fRateN, now, h, a, now).t, XifbPanel::blankStart(io, h));
            rememberHome();
        }
        if (now != fRateWant || ended) {                                    // ended: before the sleep a trial ran, or no picture was confirmed
            const bool ok = (!(ended && fHomeRate == fRateWant) && panelSet(fRateWant, a)) || goHome();
            XIFBLOG("wake: another refresh rate runs, or none was confirmed%s%s, %s", h.why ? ": " : "", h.why ? h.why : "", ok ? "set again" : "NOT set again");
            if (ok) fTrialBack = 0; else oldRateLater();
        }
        IOLockUnlock(fModeLock);
    }

    // ---- the trial: root only, ends by itself ----
    static void trialThunk(thread_call_param_t p, thread_call_param_t) { ((XeGfxIntelFramebuffer *)p)->trialEnd(); }
    void trialLater(unsigned s) { uint64_t dl; clock_interval_to_deadline(s, kSecondScale, &dl); retain(); if (thread_call_enter_delayed(fTrialCall, dl)) release(); }
    void oldRateLater() { if (fHomeRate >= fRateN || fConsoleStopping) return; fTrialSeen = false; fTrialBack = 4; trialLater(1); }
    int trial(int hz) {
        using namespace XifbPanel;
        unsigned i = kMaxRates;
        for (unsigned k = 0; k < fRateN; k++) if (hz > 0 && hz < 10000 && near(hz16(fRates[k]), (uint64_t)hz << 16, 50)) i = k;
        if (i == kMaxRates) return EINVAL;
        int r = EIO;
        IOLockLock(fModeLock);
        // linkAway() holds until the wake is done, so nobody else writes the pipe and the AUX channel meanwhile.
        if (!linkAway() && !fTrialBack && !fLinkState) rememberHome();
        if (linkAway() || fTrialBack || fLinkState || fRateWant >= fRateN || i == fHomeRate) r = EBUSY;
        else {
            Allow a = fAllow; a.cmtg = a.seamless = true;
            fTrialDone = false;
            if (panelSet(i, a)) { r = 0; fSeenHow = fTrialHow; XIFBLOG("panel: trial of %d Hz, ends in 8 s", hz); fTrialSeen = true; fTrialBack = 4; trialLater(8); }
        }
        IOLockUnlock(fModeLock);
        return r;
    }
    void trialEnd() {
        IOLockLock(fModeLock);
        if (fTrialBack && fWaking) trialLater(1);                          // the wake is at the registers, panelWake() ends the trial
        else if (fTrialBack && fLinkState) fTrialBack = 0;                 // another link runs: the old frame is none of its, linkShow() looks after the rate
        else if (fTrialBack && !linkAway()) {
            const bool home = goHome();
            fTrialDone = home && fTrialSeen;
            if (home) fTrialBack = 0;
            else { if (fTrialBack > 1) --fTrialBack; trialLater(fTrialBack > 1 ? 1 : 15); }   // as long as the driver runs
            XIFBLOG("panel: trial ended, old rate %s", home ? "runs" : "NOT confirmed");
        }
        IOLockUnlock(fModeLock);
        release();
    }
    // The user saw a good picture: remember it for this panel. The other rates are in the menu after the next start.
    int trialKeep(bool on) {
        uint8_t v[5] = {};
        const uint32_t sum = panelSum(fEdid, fEdidLen);
        if (on) { if (!fTrialDone) return EPERM; memcpy(v, &sum, 4); v[4] = (uint8_t)fSeenHow; uint8_t z = 0; xifbNvPut(XIFB_PANEL_TRY_VAR, &z, 1); }
        xifbNvPut(XIFB_PANEL_OK_VAR, v, 5);
        XIFBLOG("panel: trial %s", on ? "confirmed" : "confirmation removed");
        return 0;
    }
    bool trialRuns() const { return fTrialBack != 0; }
    bool trialDone() const { return fTrialDone; }
    int panelHz() const { return (int)((fHz16 + 0x8000u) >> 16); }
    static void panelSysctls(bool on);
    void panelStop() {
        __atomic_store_n(&fLinkHurry, true, __ATOMIC_SEQ_CST);             // the next line waits for a restart that a sysctl has begun
        if (sPanel == this) { panelSysctls(false); sPanel = nullptr; }
        linkStop();
        if (fModeLock) {                                                   // no trial outlives the driver, and its timer is not set again
            IOLockLock(fModeLock);
            if (fTrialBack && !fPipeAPowerOff && !fLinkState) (void)goHome();
            fTrialBack = 0;
            IOLockUnlock(fModeLock);
        }
        if (fTrialCall && thread_call_cancel(fTrialCall)) release();
    }

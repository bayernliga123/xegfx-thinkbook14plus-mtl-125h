    // PanelLink.inc -- runs the one restart of the built-in panel's link (PanelRestart.hpp) inside XeGfxIntelFramebuffer.
    // Nothing here runs, and fLink stays null, until root writes debug.xeintelfb_panel_restart. Included inside the class.
    // Everything happens under fModeLock. The rule: once the link was started here, the timer is set as long as the display is on,
    // back in the firmware's mode too. It goes home, or looks whether the picture is still there. linkShow() sets it at the end
    // of every run, whoever began it, and linkAfterOn() at the wake. While the display is off or goes off (linkAway) nobody
    // begins a run: what is left to do waits for the wake.
    enum LinkState : int { LinkFirmware, LinkTrial, LinkDark, LinkBusy, LinkStays };   // what the sysctl reads; Stays: no way back
    struct LinkHost {                                                       // PanelRestart.hpp's Host
        XeGfxIntelFramebuffer *f;
        bool flips = false, claimed = false;                               // flips: to be let go once fModeLock is free
        uint32_t rd(uint32_t o) { return f->rd(o); }
        void wr(uint32_t o, uint32_t v) { f->wr(o, v); }
        void us(unsigned n) { IODelay(n); }
        void ms(unsigned n) { IOSleep(n); }
        uint64_t nowUs() { uint64_t v; absolutetime_to_nanoseconds(mach_absolute_time(), &v); return v / 1000; }
        bool hurry() { return f->linkAway(); }
        // The external output: free, and the thread that would start it stands still. Without its manager the place is taken.
        // On the way back that thread has stood still all the time: the output may be asleep, or have a cable, but it runs nothing.
        bool lockOthers() {
            HdmiB::HdmiManager *m = f->fHdmiMgr;
            if (!m) { claimed = claimed || OSCompareAndSwap(0, 1, &f->fTrialStarted); return claimed; }
            const bool back = f->fLink->is != XifbRestart::Is::Firmware;
            IOLockLock(m->hwLock);
            const bool idle = !m->engine.hasActiveStages() &&
                              (back || (!m->quarantined && !m->d3DeferredCleanup && !m->surface.pinned &&
                                        m->sm.state == HdmiB::LinkState::Disconnected && !m->sm.hpdHighStreak && !HdmiB::connected()));
            if (idle) m->panelHold = true;
            IOLockUnlock(m->hwLock);
            return idle;
        }
        void unlockOthers(bool changed) {
            if (changed) return;
            if (HdmiB::HdmiManager *m = f->fHdmiMgr) { IOLockLock(m->hwLock); m->panelHold = false; IOLockUnlock(m->hwLock); }
            else if (claimed) { claimed = false; OSCompareAndSwap(1, 0, &f->fTrialStarted); }
        }
        bool pauseFlips() {
            for (unsigned i = 0; f->fLinkGoing && i < 100; i++) IOSleep(10);   // the run before is just telling it to go on
            if (f->fLinkGoing && f->fLink->is != XifbRestart::Is::Dark) return false;   // its "go on" would come after our "stand still"
            flips = false;
            return f->linkAccel(false);
        }
        void resumeFlips() { flips = true; }
        bool holdCursor() {
            if (!f->fCurImgLock || !f->fCurLock) return true;                // no hardware cursor was ever set up
            IOLockLock(f->fCurImgLock);
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(f->fCurLock);
            if (!f->fCurHold && (f->fCurOn || f->fCurDdb)) { (void)f->curRegsLocked(f->fCurX, f->fCurY, false, true); (void)f->rd(XIFB_CUR_BASE); }
            f->fCurHold = true;
            IOSimpleLockUnlockEnableInterrupt(f->fCurLock, is);
            const bool off = f->curWaitDisabledQuiesced();
            IOLockUnlock(f->fCurImgLock);
            return off;
        }
        void freeCursor() {
            if (!f->fCurLock) return;
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(f->fCurLock);
            f->fCurHold = false; f->fCurNeedRestore = true;
            IOSimpleLockUnlockEnableInterrupt(f->fCurLock, is);
            f->xifbRestoreCursor();
        }
        void holdLight() { xifbBlHold(); }
        void freeLight() { xifbBlFree(); }
        void lightOff() { xifbBlDuty(false); }
        void lightOn() { xifbBlDuty(true); }
    };
    struct LinkRun { LinkHost h; XifbRestart::Session<LinkHost> s; explicit LinkRun(XeGfxIntelFramebuffer *f) : h{f}, s(h) {} };
    LinkRun *fLinkMem = nullptr; XifbRestart::Session<LinkHost> *fLink = nullptr;
    volatile int fLinkState = LinkFirmware, fLinkGoing = 0;
    volatile bool fLinkHurry = false, fWaking = false;                      // hurry: from the display's switch-off to its wake
    bool linkAway() const { return fPipeAPowerOff || __atomic_load_n(&fLinkHurry, __ATOMIC_SEQ_CST); }
    uint64_t fWokeNs = 0;
    unsigned fLinkTries = 0, fLinkLooks = 0;
    thread_call_t fLinkCall = nullptr;

    // XeGfxAccel hangs on the same PCI device. False: it cannot pause, or could not be asked. None there: nobody to go on.
    bool linkAccel(bool on) {
        IOService *gpu = getProvider();
        OSIterator *it = gpu ? gpu->getClientIterator() : nullptr;
        const OSSymbol *fn = OSSymbol::withCStringNoCopy("nvXeDisplayPower");
        bool ok = on && it && fn;
        if (it && fn) while (OSObject *o = it->getNextObject()) {
            IOService *a = OSDynamicCast(IOService, o);
            if (a && a->metaCast("NVAccel")) { ok = a->callPlatformFunction(fn, false, (void *)(uintptr_t)on, nullptr, nullptr, nullptr) == kIOReturnSuccess; break; }
        }
        if (fn) fn->release();
        OSSafeReleaseNULL(it);
        return ok;
    }
    void linkFlips() {                                                      // fModeLock free: the accelerator may call back
        if (!fLinkMem || !fLinkMem->h.flips) return;
        IOLockLock(fModeLock);
        const int go = fLinkMem->h.flips; fLinkMem->h.flips = false;
        (void)__atomic_add_fetch(&fLinkGoing, go, __ATOMIC_SEQ_CST);
        IOLockUnlock(fModeLock);
        const bool ok = !go || linkAccel(true);
        (void)__atomic_sub_fetch(&fLinkGoing, go, __ATOMIC_SEQ_CST);
        if (ok) return;
        IOLockLock(fModeLock);                                              // a picture that stands still: the timer asks again
        if (fLink->is != XifbRestart::Is::Dark) { fLinkMem->h.flips = true; linkTimer(3); }   // linkTick() keeps fLinkDue
        IOLockUnlock(fModeLock);
    }
    uint64_t fLinkDue = 0;                                                  // ns: the timer may come before, for the flips alone
    static uint64_t linkNs() { uint64_t v; absolutetime_to_nanoseconds(mach_absolute_time(), &v); return v; }
    static void linkThunk(thread_call_param_t p, thread_call_param_t) { ((XeGfxIntelFramebuffer *)p)->linkTick(); }
    void linkTimer(unsigned s) {
        if (fConsoleStopping) return;
        uint64_t dl; clock_interval_to_deadline(s, kSecondScale, &dl);
        retain(); if (thread_call_enter_delayed(fLinkCall, dl)) release();
    }
    bool linkLooks() const { return fLinkState == LinkFirmware || fLinkState == LinkStays; }   // the timer leaves this picture alone
    void linkNext() {
        if (!fLink->used || linkAway()) return;
        const unsigned s = linkLooks() ? XifbRestart::look(fLinkLooks) : XifbRestart::again(fLink->is, fLinkTries);
        fLinkDue = linkNs() + s * 1000000000ull;
        linkTimer(s);
    }
    void linkTick() {
        IOLockLock(fModeLock);
        if (!linkAway()) {
            const uint64_t now = linkNs();
            if (now < fLinkDue) linkTimer((unsigned)((fLinkDue - now + 999999999ull) / 1000000000ull));
            else if (linkLooks() && !fLink->lost()) { ++fLinkLooks; linkNext(); }
            else (void)linkHome();
        }
        IOLockUnlock(fModeLock);
        linkFlips();
        release();
    }
    // After every run: what the picture is goes to whoever needs it. The picture of a firmware's mode has another blank start
    // than the firmware's own, because the common timing generator does not lead any more.
    void linkShow(const char *what) {
        using namespace XifbRestart; using namespace XifbPanel;
        const Is is = fLink->is; const auto &l = fLink->last;
        fLinkState = is == Is::Dark ? LinkDark : is == Is::Trial ? (stays(fLink->stuck, fLinkTries) ? LinkStays : LinkTrial) : LinkFirmware;
        fLinkLooks = 0; linkNext();
        XIFBLOG("panel link: %s: %s, %s, %u kHz, %u Hz pixel clock, %u starts%s%s", what, name(is), name(l.state), l.rate, l.clockHz, l.attempts,
                *fLink->note ? ", " : "", fLink->note);
        setProperty("XIFBPanelLink", name(is));
        if (is == Is::Dark || l.state == Edp::State::Refused) return;
        PanelIo io(fR, fPanelLock); Hw h;
        readHw(io, h);
        if (h.why) { XIFBLOG("panel link: registers not understood afterwards: %s", h.why); return; }
        const unsigned now = runningRate(fRates, fRateN, h, 0);
        const Timing t = now < fRateN ? wayTo(fRates, fRateN, now, h, fAllow, now).t : h.t;
        publishTiming(t, blankStart(io, h));
        if (fEdpLanes) fEdpLanes = h.lanes;
        fWmClk = h.t.clk;
        if (is != Is::Firmware || linkAway() || fRateWant >= fRateN) return;
        rememberHome();
        if (now != fRateWant && panelSet(fRateWant, fAllow)) rememberHome();   // macOS may have chosen another one meanwhile
    }
    // fModeLock held. First say that something runs, then look whether the display goes off. linkBeforeOff() does it the other way
    // round: whoever comes second sees the other one. It has not waited for a picture that was the firmware's.
    bool linkHome() {
        const int was = __atomic_exchange_n(&fLinkState, (int)LinkBusy, __ATOMIC_SEQ_CST);
        bool ok = false;
        if (was || !linkAway()) { ++fLinkTries; ok = fLink->home(); }
        linkShow("way back");
        return ok;
    }
    int linkStart(int v) {                                                  // fModeLock held, fLinkState is LinkBusy
        using namespace XifbRestart;
        PanelIo io(fR, fPanelLock);
        const uint64_t now = io.ns(), s = 1000000000ull;
        const char *no = linkAway() || fWaking || (fWokeNs && now - fWokeNs < 10 * s) ? "the display is off or has just come on" :
                         now - fPanelStartNs < 120 * s ? "wait until 120 s after the start" : fTrialBack ? "a trial of the refresh rate runs" :
                         !gBlPresent || !xifbBlFreq() ? "the panel's light is not on this chip's PWM" : nullptr;
        if (no) { XIFBLOG("panel link: refused: %s", no); return EBUSY; }
        if (!fLinkMem) {
            if (!fLinkCall) fLinkCall = thread_call_allocate(linkThunk, this);
            void *m = fLinkCall ? IOMalloc(sizeof(LinkRun)) : nullptr;
            if (!m) return ENOMEM;
            bzero(m, sizeof(LinkRun));
            fLinkMem = new (LinkPlace{m}) LinkRun(this);
        }
        fLink = &fLinkMem->s;
        if (fLink->is != Is::Firmware) return EBUSY;
        if (fLink->used) { XIFBLOG("panel link: refused: one restart per start of the Mac"); return EIO; }   // readPanel() would clear what the way back needs
        const char *why = "no VBT";
        IOMemoryMap *op = nullptr, *raw = nullptr; const uint8_t *vbt; size_t n;
        if (IOPCIDevice *pci = OSDynamicCast(IOPCIDevice, getProvider())) if (xifbVbtMap(pci, op, raw, vbt, n)) why = readPanel(io, fLink->p, fEdid, (unsigned)fEdidLen, vbt, n, fAllow);
        OSSafeReleaseNULL(raw); OSSafeReleaseNULL(op);
        if (why) { XIFBLOG("panel link: refused: %s", why); return ENOTSUP; }
        fLinkTries = 0;
        const bool ok = fLink->start(v == 2, v == 3);
        linkShow(v == 3 ? "check" : "restart");
        return ok ? 0 : EIO;
    }
    int linkCommand(int v) {
        if (v < 0 || v > 3) return EINVAL;
        if (v && (fPanelOff || !fRateN || !fPanelLock)) return EPERM;
        IOLockLock(fModeLock);
        int r = 0;
        if (v && (linkAway() || fWaking)) r = EBUSY;                        // the wake looks at fLinkState: not even for a moment
        else if (v) {                                                       // first say it, then look, as in linkHome()
            const int was = fLinkState;
            __atomic_store_n(&fLinkState, (int)LinkBusy, __ATOMIC_SEQ_CST);
            r = linkStart(v);
            if (fLinkState == LinkBusy) fLinkState = was;
        } else if (fLinkState || (fLink && !linkAway() && fLink->lost())) r = linkAway() ? EBUSY : linkHome() ? 0 : EIO;
        IOLockUnlock(fModeLock);
        linkFlips();
        return r;
    }
    // The display goes off, or the driver stops: nothing begins any more, a run in progress takes the short way, and a changed link
    // does not sleep, unless it is the only one that comes up.
    void linkBeforeOff() {
        __atomic_store_n(&fLinkHurry, true, __ATOMIC_SEQ_CST);
        if (!__atomic_load_n(&fLinkState, __ATOMIC_SEQ_CST)) return;
        IOLockLock(fModeLock);
        if (fLinkState && !fPipeAPowerOff && !fLink->stuck) (void)linkHome();
        IOLockUnlock(fModeLock);
        linkFlips();
    }
    void linkAfterOn() {                                                    // still dark, still changed, or perhaps lost in the sleep: the timer goes on
        __atomic_store_n(&fLinkHurry, false, __ATOMIC_SEQ_CST);
        if (!fLinkMem) return;
        IOLockLock(fModeLock);
        if (fLinkState != LinkStays) fLinkTries = 1;
        fLinkLooks = 0; linkNext();
        IOLockUnlock(fModeLock);
    }
    void linkStop() {
        if (!fLinkMem) return;
        linkBeforeOff();
        if (thread_call_cancel(fLinkCall)) release();
    }
    void linkFree() {
        if (fLinkCall && thread_call_free(fLinkCall)) fLinkCall = nullptr;
        if (fLinkMem && !fLinkCall) { IOFree(fLinkMem, sizeof(LinkRun)); fLinkMem = nullptr; fLink = nullptr; }
    }

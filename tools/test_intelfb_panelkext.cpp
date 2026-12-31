// PanelKext.inc, the panel's refresh rate as the driver changes it, on the register model of test_intelfb_panel.cpp: a change that
// fails at the start or at a wake, a trial beside a wake or beside macOS's own choice, and what NVRAM says afterwards.
#include <functional>
#include <initializer_list>
#define main panelTests
#include "test_intelfb_panel.cpp"
#undef main
#include <errno.h>

static Sim *S; static volatile uint32_t *gRegs; static uint64_t timer; static std::map<std::string, Bytes> nvram; static bool confirmed;
struct IOLock { int held = 0; }; struct IOSimpleLock { bool sim = true; }; using IOInterruptState = int; using IODisplayModeID = int32_t; using IOItemCount = unsigned; using IOReturn = int;
enum { kIOReturnSuccess, kSecondScale }; struct IOPCIDevice {}; struct IODetailedTimingInformationV2 { uint64_t pixelClock; uint32_t horizontalActive, horizontalBlanking, verticalActive, verticalBlanking; };
static void IOLockLock(IOLock *l) { CHECK(!l->held++); } static void IOLockUnlock(IOLock *l) { CHECK(l->held--); }
static IOSimpleLock *IOSimpleLockAlloc() { static IOSimpleLock l; return &l; }
static int IOSimpleLockLockDisableInterrupt(IOSimpleLock *l) { if (l->sim) S->lock(); return 0; } static void IOSimpleLockUnlockEnableInterrupt(IOSimpleLock *l, int) { if (l->sim) S->unlock(); }
static uint64_t mach_absolute_time() { return S->ns(); } static void absolutetime_to_nanoseconds(uint64_t a, uint64_t *n) { *n = a; } static void nanoseconds_to_absolutetime(uint64_t n, uint64_t *a) { *a = n; }
static void clock_interval_to_deadline(unsigned s, int, uint64_t *d) { *d = S->ns() + s * 1000000000ull; }
using thread_call_param_t = void *; struct Call { void (*f)(void *, void *); void *p; }; using thread_call_t = Call *;
static thread_call_t thread_call_allocate(void (*f)(void *, void *), void *p) { return new Call{f, p}; }
static bool thread_call_enter_delayed(thread_call_t, uint64_t d) { const bool was = timer; timer = d; return was; } static bool thread_call_cancel(thread_call_t) { const bool was = timer; timer = 0; return was; }
struct OSData { static OSData *withBytes(const void *, unsigned) { return nullptr; } void release() {} };
static void *IOMalloc(size_t n) { return malloc(n); } static void IOFree(void *p, size_t) { free(p); } static void bcopy_(const void *a, void *b, size_t n) { memcpy(b, a, n); }
#define bcopy bcopy_
#define XIFBLOG(...) ((void)0)
#define XIFB_PANEL_OK_VAR "ok"
#define XIFB_PANEL_TRY_VAR "try"
static unsigned xifbNvGet(const char *k, uint8_t *o, unsigned n) { if (!nvram.count(k)) return 0; memcpy(o, &nvram[k][0], n); return n; }
static void xifbNvPut(const char *k, const uint8_t *v, unsigned n) { nvram[k] = Bytes(v, v + n); }
static Drrs xifbVbt(IOPCIDevice *, const uint8_t *, unsigned *, bool *v) { *v = true; return Drrs::None; }
static bool xifbProbeOn() { return false; } static uint32_t xr(uint32_t) { return 0; } static bool PE_parse_boot_argn(const char *, int *, size_t) { return false; }
struct Base { bool opened = false; IOItemCount getDisplayModeCount() { return opened; } int getDisplayModes(int32_t *m) { *m = 100; return 0; } };
struct IONDRVFramebuffer : Base {};
#define private public
struct XeGfxIntelFramebuffer : IONDRVFramebuffer {
    uint8_t fEdid[512]; int fEdidLen = 0; uint32_t fHz16 = 0; uint64_t fExactPeriodNs = 0, fVblPeriodAbs = 0; uint32_t fVVis = 0, fVTot = 0, fTiming[13] = {}; bool fHasTiming = false;
    IOLock lock, *fModeLock = &lock, *fVblLock = nullptr; IOSimpleLock cur{false}, *fCurLock = &cur; volatile bool fConsoleStopping = false, fPipeAPowerOff = false, fWaking = false; volatile uint32_t reg0 = 0, *fR = &reg0; unsigned fEdpLanes = 4; int refs = 1;
    struct { bool queryRate(int32_t, uint8_t *, bool) { return false; } } fModeState;
    void retain() { ++refs; } void release() { CHECK(--refs > 0); } int nativeMode() { return 100; } void setProperty(const char *, const char *) {} void setProperty(const char *, OSData *) {} void setProperty(const char *, uint64_t, int) {}
    struct EdpIo { volatile uint32_t *r; uint32_t rd(uint32_t o) { return S->rd(o); } void wr(uint32_t o, uint32_t v) { S->wr(o, v); } void us(uint32_t n) { S->us(n); } void ms(uint32_t n) { S->ms(n); } };
    // PanelLink.inc, unused here
    int fLinkState = 0; bool fLinkHurry = false; struct { bool stuck = false; } link, *fLink = &link; std::function<void()> atSysctl; bool linkAway() const { return fPipeAPowerOff || fLinkHurry; } bool linkHome() { return true; } void linkStop() {}
#include "PanelKext.inc"
};
using FB = XeGfxIntelFramebuffer; FB *FB::sPanel; void FB::panelSysctls(bool on) { if (!on && sPanel->atSysctl) sPanel->atSysctl(); }

static const Timing kSlow = mk(2560, 1600, 2720, 1672, 272880000), kFast = mk(2560, 1600, 2720, 1672, 409310000);
struct Mac {
    Sim s; FB &f = *new FB; bool offered = false;
    explicit Mac(bool slow = false, bool start = true) : s(slow ? kSlow : kFast, 4, 24, 432000) {
        S = &s; timer = 0; s.dpcd[0x700] = 4; s.dpcd[7] = 0x40; s.firmwareState(); if (slow) { s.r[0x6fa88] = s.r[0x60404] = s.r[0x60420] = 0; }
        Bytes e = edid({kSlow, kFast}); range(e, 2, 40, 90); memcpy(f.fEdid, &e[0], f.fEdidLen = 128);
        if (!nvram.count("ok")) { const uint32_t sum = FB::panelSum(&e[0], 128); Bytes ok(5); memcpy(&ok[0], &sum, 4); ok[4] = (uint8_t)(slow ? How::Mn : How::StretchCmtg); nvram["ok"] = ok; }
        f.panelRead(nullptr, 0); f.publishTiming(f.fPanelTiming, f.fPanelBlank); f.panelStart(); if (start) open();
    }
    void open() { f.opened = true; f.panelOfferRates(); }
    uint8_t mark() { return nvram.count("try") ? nvram["try"][0] : 0; }
    unsigned hz() { return (unsigned)(s.hz() + 0.5); }
    void pass(unsigned sec) { for (const uint64_t to = s.ns() + sec * 1000000000ull; s.ns() < to;) { s.run(100000); if (timer && s.ns() >= timer) { timer = 0; FB::trialThunk(&f, nullptr); } } }
    void off() { f.fLinkHurry = f.fPipeAPowerOff = true; } 
    void waking() { f.fWaking = true; f.fPipeAPowerOff = false; }          // as setAttribute() does it
    void on() { waking(); f.panelWake(); f.fLinkHurry = f.fWaking = false; }
    int choose(unsigned i) { IOLockLock(f.fModeLock); const bool ok = f.panelChoose(i); IOLockUnlock(f.fModeLock); return ok; }
};
// The panel does not follow, and the first way back is not seen either: neither rate is confirmed. The fault ends when `well` says so.
static int bad; static const char *only;
static void scene(const char *what, std::function<bool()> f) { if (only && !strstr(what, only)) return; nvram.clear(); const bool ok = f(); printf("%s %s\n", ok ? "PASS" : "FAIL", what); bad += !ok; }

int main(int argc, char **argv) {
    only = argc > 1 ? argv[1] : nullptr;
    scene("start, choice, sleep and wake with nothing wrong", [] {
        Mac m; bool ok = m.f.fFirstExtra == 101 && m.hz() == 90 && m.choose(0) && m.hz() == 60 && !m.mark();
        m.off(); m.on(); ok &= m.hz() == 60; m.off(); ok &= m.choose(1) && m.hz() == 60; m.on(); return ok && m.hz() == 90 && !timer; });
    scene("1 a rate chosen with the display off is refused at the wake: the old one is confirmed and looked after", [] {
        Mac m; m.off(); bool ok = m.choose(0); const auto was = m.s.r[0x6f00c]; m.s.r[0x6f00c] = 0x09cb063f; m.on();        // the two timing generators disagree
        ok &= m.s.r[0x6f00c] == was && m.hz() == 90 && m.f.fHz16 == hz16(kFast) && m.f.fHomeRate == 1; m.off(); m.on(); return ok && m.hz() == 60; });
    scene("1 the change at the wake ends with neither rate confirmed: somebody tries again until the old one runs", [] {
        Mac m; m.off(); (void)m.choose(0); m.waking(); m.s.dpcd[0x204] = 1; m.f.fWaking = true; bool hit = false;
        // the picture stops with the first register of the change and comes back 5 s later
        m.s.stopAt = 0x60014; m.f.panelWake(); hit = m.s.stall; m.f.fLinkHurry = m.f.fWaking = false; const bool timed = timer != 0;
        m.s.stall = false; m.s.stopAt = 0; m.pass(5); return hit && timed && m.hz() == 90 && !timer && !m.f.fTrialBack; });
    scene("2 the first change at the start ends with neither rate confirmed: the old rate comes back, never the broken one", [] {
        Mac m(true, false); m.s.stopAt = kLinkN; m.open(); const bool hit = m.s.stall, timed = timer != 0; m.s.stall = false; m.s.stopAt = 0; m.pass(5);
        return hit && timed && m.hz() == 60 && m.f.fHomeRate == 0 && m.f.fHome.t.clk / 1000000 == 272; });
    scene("3 NVRAM keeps the mark while no picture is confirmed, so the next start leaves the rate alone", [] {
        { Mac m(true, false); m.s.stopAt = kLinkN; m.open(); if (!m.s.stall || m.mark() != 1) return false; }                  // switched off in the dark
        { Mac m(true); if (m.hz() != 60 || m.mark() != 2 || m.f.fFirstExtra) return false; }
        nvram["try"] = {0}; Mac m(true, false); m.s.stopAt = kLinkN; m.open(); m.s.stall = false; m.s.stopAt = 0; m.pass(5); return m.hz() == 60 && !m.mark(); });
    scene("3 a change that works or goes back by itself leaves no mark", [] {
        { Mac m(true); if (m.hz() != 90 || m.mark()) return false; } Mac m(true, false); m.s.ignoreMn = true; m.open(); return !m.mark() && m.f.fRateWant == 0; });
    scene("3 a refused change does not take the mark of an unconfirmed picture away", [] {
        Mac m(true, false); m.s.stopAt = kLinkN; m.open(); if (!m.s.stall || m.mark() != 1) return false;
        (void)m.choose(1); return m.mark() == 1; });                       // the registers show 60 Hz again, the picture does not run yet
    scene("4 another link runs when the time of a trial is over, or when the driver stops: nothing of the old frame is written into it", [] {
        for (int stop = 0; stop < 2; stop++) {
            Mac m; if (m.f.trial(60)) return false; m.f.fLinkState = 2; m.s.w.clear();
            if (stop) m.f.panelStop(); else m.pass(9);
            if (!m.s.w.empty() || m.f.fTrialBack || (!stop && timer)) return false;
        }
        return true; });
    scene("5 the common timing generator does not lead any more after a wake: the way back is read again", [] {
        Mac m; if (!m.f.fHome.cmtg) return false; m.off(); m.s.r[0x60404] &= ~(1u << 3); m.on(); return !m.f.fHome.cmtg && m.hz() == 90; });
    scene("4 no trial begins or ends while the display goes off or comes on", [] {
        Mac m; bool ok = m.f.trial(60) == 0 && m.hz() == 60; m.off(); m.waking(); m.s.w.clear();
        IOLockUnlock((m.f.fModeLock->held = 1, m.f.fModeLock)); m.f.retain(); FB::trialThunk(&m.f, nullptr); ok &= m.s.mnWrites().empty() && timer; m.on(); ok &= m.hz() == 90 && !m.f.trialDone();
        m.pass(20); m.off(); m.waking(); m.s.w.clear(); ok &= m.f.trial(60) == EBUSY && m.s.mnWrites().empty(); m.on();
        m.f.fLinkHurry = true; ok &= m.f.trial(60) == EBUSY; return ok && m.hz() == 90; });
    scene("4 registers that make no sense for a moment do not take the way back away", [] {
        Mac m; const auto was = m.s.r[0x78004]; m.s.r[0x78004] = kOn; (void)m.f.trial(60); m.s.r[0x78004] = was; return m.f.fHomeRate == 1; });
    scene("8 kept is the way of the trial that was seen, not of a later change", [] {
        Mac m; bool ok = m.f.trial(60) == 0; m.pass(9); ok &= m.f.trialDone(); m.f.fTrialHow = How::Mn; ok &= !m.f.trialKeep(true); return ok && nvram["ok"][4] == (uint8_t)How::StretchCmtg; });
    scene("8 a trial that macOS's own choice cuts short cannot be kept", [] {
        Mac m; bool ok = m.f.trial(60) == 0 && m.choose(1) && m.hz() == 90; m.pass(9); return ok && !m.f.trialDone() && m.f.trialKeep(true) == EPERM && m.hz() == 90; });
    scene("a trial of the rate that runs is refused also when macOS wants another one", [] {
        Mac m; m.off(); (void)m.choose(0); m.s.noMsaBit = true; m.s.dpcd[0x107] = 0; m.on(); m.s.noMsaBit = false; return m.hz() == 90 && m.f.trial(90) == EBUSY && m.f.trial(60) == 0 && m.hz() == 60 && (m.pass(9), m.hz() == 90); });
    scene("6 a run that a stopping driver waits for takes the short way", [] { Mac m; bool hurry = false; m.f.atSysctl = [&] { hurry = m.f.fLinkHurry; }; m.f.panelStop(); return hurry; });
    // Random days: whatever fails, a panel that works again shows a rate of its list within a minute, and nothing stays set.
    scene("random days", [] {
        for (unsigned seed = 1; seed <= 4000; seed++) {
            nvram.clear(); Mac m(seed % 3 == 0, false); unsigned g = seed; auto n = [&](unsigned k) { return (unsigned)rand_r(&g) % k; }; m.s.seed = seed; bool on = true;
            if (!n(4)) m.s.stopAt = seed % 3 ? 0x60014 : kLinkN; m.open();
            for (int left = 25; left; left--) switch (n(8)) {
                case 0: if (on) m.off(); on = false; break;
                case 1: if (!on) m.on(); on = true; break;
                case 2: (void)m.choose(n(2)); break;
                case 3: (void)m.f.trial(n(2) ? 60 : 90); break;
                case 4: m.s.stopAt = n(2) ? 0x60014 : kLinkN; break;
                case 5: m.s.stopAt = 0; m.s.stall = false; m.s.noMsaBit = !n(3); break;
                default: m.pass(n(12)); }
            m.s.stopAt = 0; m.s.stall = m.s.noMsaBit = false; if (!on) m.on(); m.pass(60); Hw h; readHw(m.s, h);
            if (h.why || m.f.fTrialBack || timer || m.f.refs != 1 || m.mark() == 1 || (m.hz() != 60 && m.hz() != 90) || (int)m.hz() != m.f.panelHz() || m.f.lock.held) {
                printf("seed %u: %u Hz, says %d, back %u, timer %d, refs %d, mark %u, %s\n", seed, m.hz(), m.f.panelHz(), m.f.fTrialBack, timer != 0, m.f.refs, m.mark(), h.why ? h.why : ""); return false; }
        }
        return true; });
    return bad != 0;
}

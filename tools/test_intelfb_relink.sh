#!/bin/bash
# HDMI relink: the display gets the link again without macOS knowing, so the last frame must still be on the screen afterwards.
# HdmiManager::handleModeSwitch and DoubleSurface are taken from the source and run on a fake GGTT, plane and link engine.
# Also: when the display is asked and relinked again, and what noteHpdLocked writes to the register that holds the PANEL's hot plug
# bits too (0xc4030).   test_intelfb_relink.sh [source folder]
set -euo pipefail
FB="${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}"; T="$(mktemp -d "${TMPDIR:-/tmp}/intelfb_relink.XXXXXX")"; trap 'rm -rf "$T"' EXIT
sed -n '/^struct DoubleSurface {/,/^};/p' "$FB/Reserved.hpp" > "$T/surface.inc"
sed -n '/^    bool handleModeSwitch(/,/^    }/p' "$FB/Reserved.hpp" > "$T/switch.inc"
sed -n '/^    void linkBackLocked(/,/^    }/p;/^    uint32_t waitScramblingLocked(/,/^    }/p' "$FB/Reserved.hpp" >> "$T/switch.inc"
sed -n '/^    void noteHpdLocked(/,/^    }/p' "$FB/Reserved.hpp" > "$T/hpd.inc"
sed -n '/^    SinkSample readSinkLocked(/,/^    }/p;/^    bool sinkLostLocked(/,/^    }/p' "$FB/Reserved.hpp" > "$T/sink.inc"
sed -n '/^bool XeGfxHDMIFramebuffer::switchHdr(/,/^}/p' "$FB/HdmiHdrSwitch.hpp" | sed 's/HdmiB::HdmiManager/Mgr/g' > "$T/hdr.inc"
/usr/bin/grep -q prepareAndBind "$T/surface.inc" && /usr/bin/grep -q 'bool relink' "$T/switch.inc" || { echo "FAIL no relink in this source"; exit 1; }
cat > "$T/t.cpp" <<'E'
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <map>
#include <strings.h>
#include <vector>
#include "HdmiMode.hpp"
#include "HdmiStateMachine.hpp"
#include "HdmiEvents.hpp"
#include "SinkWatch.hpp"
using namespace HdmiB;
template<class T> auto started(T &w, uint64_t t, int) -> decltype(w.relinkStarted(t), void()) { w.relinkStarted(t); }
template<class T> void started(T &, uint64_t, ...) {}
// registers, the GGTT (8 MB into BAR0) and physical memory
static std::map<uint32_t, uint32_t> regs; static std::vector<uint32_t> bar(0x1000000 / 4); static uint32_t *gRegs = bar.data();
static uint32_t xr(uint32_t r) { return regs[r]; }
static void xw(uint32_t r, uint32_t v) { regs[r] = v; }
static std::map<uint64_t, uint8_t *> ram; static uint64_t nextPhys = 0x100000000ull; static int live;
typedef uint64_t IOByteCount; typedef int IOLock; static int kernel_task;
enum { kIODirectionInOut, kIOReturnSuccess = 0, kIOMapAnywhere = 1, kIOMapDefaultCache = 2, kIOMemoryMapperNone = 4 };
struct Ref { int refs = 1; virtual ~Ref() {} void retain() { ++refs; } void release() { assert(refs > 0); if (!--refs) delete this; } };
struct IOMemoryMap : Ref { uint8_t *p = nullptr; uint64_t n = 0; uint64_t getLength() { return n; } uintptr_t getVirtualAddress() { return uintptr_t(p); } };
struct IOMemoryDescriptor : Ref {
    uint8_t *p = nullptr; uint64_t n = 0, phys = 0;
    uint64_t getLength() { return n; }
    int prepare() { return 0; }
    void complete() {}
    uint64_t getPhysicalSegment(uint64_t o, IOByteCount *l, int) { *l = n - o; return phys + o; }
    IOMemoryMap *createMappingInTask(int, int, int) { auto *m = new IOMemoryMap; m->p = p; m->n = n; return m; }
};
struct IOBufferMemoryDescriptor : IOMemoryDescriptor {
    static IOBufferMemoryDescriptor *inTaskWithPhysicalMask(int, int, uint64_t bytes, uint64_t) {
        auto *m = new IOBufferMemoryDescriptor; m->n = bytes; m->p = (uint8_t *)malloc(bytes); memset(m->p, 0xee, bytes);
        m->phys = nextPhys; nextPhys += bytes + 0x100000;
        for (uint64_t o = 0; o < bytes; o += 4096) ram[m->phys + o] = m->p + o;
        ++live; return m; }
    ~IOBufferMemoryDescriptor() { for (uint64_t o = 0; o < n; o += 4096) ram.erase(phys + o); free(p); --live; }
};
#define OSSafeReleaseNULL(x) do { if (x) { (x)->release(); (x) = nullptr; } } while (0)
static void *IOMalloc(size_t n) { return malloc(n); }
static void IOFree(void *p, size_t) { free(p); }
static void IOLockLock(IOLock *l) { assert(!*l); *l = 1; }
static void IOLockUnlock(IOLock *l) { assert(*l); *l = 0; }
namespace XifbCache { static void flushRange(const void *, size_t) {} }
#include "DirectScan.hpp"
struct XeGfxHDMIFramebuffer {
    IOBufferMemoryDescriptor *base = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(0, 0, kExternalSlotBytes, 0);
    IOMemoryMap *map = base->createMappingInTask(0, 0, 0);
    IOBufferMemoryDescriptor *mem[2] = {}; IOMemoryMap *maps[2] = {};
    unsigned idx = 0; bool online = true, drained = true, cancelled = false;
    IOBufferMemoryDescriptor *baseMemory() { return base; }
    IOMemoryMap *baseMap() { return map; }
    uint32_t baseBytes() { return kExternalSlotBytes; }
    unsigned currentModeIdx() { return idx; }
    bool *stopDuringDrain = nullptr;
    bool beginModeSwitchDrain(bool = false) { if (stopDuringDrain) *stopDuringDrain = true; return drained; }
    void cancelModeSwitch(bool) { cancelled = true; }
    void drop() { for (int i = 0; i < 2; ++i) { OSSafeReleaseNULL(maps[i]); OSSafeReleaseNULL(mem[i]); } }
    bool clearSlot(unsigned i) { memset((void *)maps[i]->getVirtualAddress(), 0, maps[i]->getLength()); return true; }
    void finishOfflineSlots() { online = false; drop(); }
    void bindActiveSlots(const ModeTiming &, IOBufferMemoryDescriptor *a, IOMemoryMap *am, IOBufferMemoryDescriptor *b, IOMemoryMap *bm, uint32_t) {
        drop(); mem[0] = a; maps[0] = am; mem[1] = b; maps[1] = bm;   // same order as the driver: let go first, then hold
        for (int i = 0; i < 2; ++i) { mem[i]->retain(); maps[i]->retain(); } }
    void markOnlineGate(unsigned i, bool) { idx = i; online = true; }
    // the change between SDR and HDR
    IOLock state = 0, *fStateLock = &state; ModeTiming fModes[2] = {}; unsigned fModeCount = 2, fCurModeIdx = 0, fHdrRequest = ~0u;
    bool fTwins = true, fHdrShown = false, fResumeHdr = false, fHdrTold = false, refuseShow = false;
    bool active() { return online; }
    bool showSlot(unsigned i, unsigned) { xw(0x7119cu, i ? kExternalSlot1 : kExternalSlot0); xw(0x711acu, xr(0x7119cu)); return true; }
    bool showHdrLocked(bool on) { if (on && refuseShow) return false; fHdrShown = on; return true; }
    void checkHdrLocked() {}
    bool switchHdr(void *ctx, unsigned idx, const ModeTiming &target);
};
#include "surface.inc"
static uint64_t clockMs; static unsigned answersAfter = 0, asked = 0;   // the display reports scrambling at the n-th question, 0: never
static void IOSleep(unsigned ms) { clockMs += ms; }
static bool scdcRead(uint8_t r, uint8_t &v) { assert(r == 0x21u); ++asked; clockMs += 2; v = answersAfter && asked >= answersAfter; return true; }
static constexpr uint32_t power = 1, pipeB = 0x71008u, portB = 3;
static bool hpdHigh = true;
static bool connected() { return hpdHigh; }
struct Engine {
    bool hdrActive = false; unsigned hdrExitLeft = 0, exitPolls = 20;
    int failUps = 0, ups = 0; ModeTiming activeMode = {}; bool activeHighTmds = false;
    bool isAudioReady() { return false; }
    bool hdrDirty = false, refuseHdr = false; struct { unsigned curFrameMs = 17; } plane;
    bool isUp() { return true; }
    bool setHdr(bool on, const SinkCaps &) { if (on && refuseHdr) return false; hdrActive = on; return true; }
    bool hasActiveStages() { return false; }
    bool tearDown(bool) { for (uint32_t r : {0x71008u, 0x71180u, 0x7119cu, 0x711acu}) xw(r, 0); return true; }
    bool bringUp(const ModeTiming &m, unsigned surf, bool, bool high, const SinkCaps *) {
        activeHighTmds = high;
        if (failUps > 0) { --failUps; return false; }
        activeMode = m; ++ups; xw(0x71008u, 0xc0000000u); xw(0x71180u, 0x84000008u); xw(0x7119cu, surf); xw(0x711acu, surf); return true; }
};
struct Mgr {
    struct PendingPublish { bool valid = false, offline = false, fireConnect = false; uint64_t seq = 0; };
    struct Panel { void setProperty(const char *, void *, unsigned) {} } *panel = nullptr;
    IOLock l = 0, *hwLock = &l, g = 0, *gmbusLock = &g; XeGfxHDMIFramebuffer *fb = new XeGfxHDMIFramebuffer;
    bool quarantined = false, scdcActive = true, stopping = false; uint64_t publishSeq = 0; int told = 0;
    HotplugStateMachine sm; DoubleSurface surface; Engine engine; SinkCaps sinkCaps; SinkWatch sinkWatch; uint8_t edidTries = 0;
    ModeTiming parsedModes[2] = {default1080p60(), default1080p60()}; unsigned parsedModeCount = 2;
    static uint64_t nowMs(void *) { return clockMs; }
    SinkSample current = {true, 0, 0, 0};
    SinkSample readSinkLocked() { assert(l && fb->drained); return current; }
    void stopHdcpLocked() {}
    void wakeMonitor() {}
    void publishDiagLocked(unsigned) {}
    void releaseIdleBootWellsLocked() {}
    void keepSourceLocked() {}
    int refuseScdc = 0;
    bool setScdcLocked(bool on) {
        if (on && refuseScdc) { --refuseScdc; return false; }
        scdcActive = on;
        return true;
    }
    bool note(HdmiEvent, uint32_t = 0, uint32_t = 0, uint32_t = 0) { return true; }
    void commitPublishUnlocked(const PendingPublish &p) { assert(!l); told += p.valid && p.fireConnect; }
#include "switch.inc"
    Mgr() {
        parsedModes[1].hActive = 1280; parsedModes[1].vActive = 720; sinkCaps.hasHdmi = sinkCaps.scdc = true;
        if (!surface.prepareAndBind(parsedModes[0], fb)) abort();
        engine.bringUp(parsedModes[0], kExternalSlot0, true, true, nullptr);
        fb->bindActiveSlots(parsedModes[0], surface.slots[0].mem, surface.slots[0].map, surface.slots[1].mem, surface.slots[1].map, surface.frameBytes);
        sm.state = LinkState::Connected; }
    ~Mgr() { fb->drop(); surface.release(false); fb->map->release(); fb->base->release(); delete fb; }
    // as the accelerator does it: draw the whole frame, then flip
    void frame(unsigned slot, int colour) { memset((void *)fb->maps[slot]->getVirtualAddress(), colour, 1920 * 1080 * 4); xw(0x7119cu, slot ? kExternalSlot1 : kExternalSlot0); }
    IOBufferMemoryDescriptor *direct(int colour) {
        auto *d = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(0, 0, modeFrameBytes(1920, 1080), 0); memset(d->p, colour, d->n);
        const int i = gDirect.prepare(d, d->n, 1); assert(i >= 0); xw(0x7119cu, gDirect.b[i].base); xw(0x711acu, gDirect.b[i].base); return d; }
    static uint8_t *at(uint32_t gfx) {
        const uint64_t pte = ((volatile uint64_t *)(gRegs + 0x800000u / 4u))[gfx >> 12]; auto i = ram.find(pte & 0x7ffffff000ull);
        return (pte & 1) && i != ram.end() ? i->second : nullptr; }
    // the colour on the screen, read through the GGTT at the first and the last page; -1 no plane, -2 no or mixed memory
    int shows() {
        if (!(xr(0x71180u) >> 31)) return -1;
        const uint32_t s = xr(0x711acu) & ~0xfffu; uint8_t *a = at(s), *b = at(s + 1280 * 719 * 4 / 4096 * 4096);
        return a && b && *a == *b ? *a : -2; }
    bool nothingMapped() { for (uint32_t g = kExternalSlot0; g < kExternalSlot0 + kExternalTotalBytes; g += 4096) if (at(g)) return false; return true; }
};
// SHOTPLUG_CTL_DDI: four bits a port (enable 8, status 3). Status bits stay until written back as 1, all others are plain.
struct Pins {
    static constexpr uint32_t shotplug = 0xc4030u, sdeimr = 0xc4004u, hpd = 0xc4000u; uint32_t ddi = 0x000au, isr = 0, imr = ~0u; int writes = 0, lastHpd = 0; uint32_t lastPin = 0; uint64_t t = 0;
    HotplugStateMachine sm; SinkWatch sinkWatch; uint8_t edidTries = 0;
    uint32_t xr(uint32_t r) { return r == shotplug ? ddi : r == sdeimr ? imr : r == hpd ? isr : 0u; }
    void xw(uint32_t r, uint32_t v) { assert(r == shotplug); ++writes; ddi = (v & ~0x3333u) | (ddi & 0x3333u & ~v); }
    uint64_t nowMs(void *) { return t; }
    bool note(HdmiEvent, uint32_t = 0, uint32_t = 0, uint32_t = 0) { return true; }
    void noteSourceLocked(bool) {}
    template<class... A> void IOLog(const char *, A...) {}
#include "hpd.inc"
    void pin(bool high) { if (high != bool(isr >> 17 & 1) && (ddi & 0x80u)) ddi |= high ? 0x20u : 0x10u; isr = high ? 1u << 17 : 0u; }
    void poll() { t += 100; noteHpdLocked(isr >> 17 & 1); }
};
// A display whose registers answer one by one; a failed read may leave anything behind.
struct Sink {
    IOLock g = 0, *gmbusLock = &g; bool scdcActive = true; struct { unsigned activePclkKhz = 594000u; } engine; SinkWatch sinkWatch;
    uint8_t config = 3; bool nak21 = false, nak40 = false; unsigned writes = 0;
    bool scdcRead(uint8_t r, uint8_t &v) { assert(g); v = r == 0x20u ? config : r == 0x21u ? config == 3 : config == 3 ? 15 : 0; const bool nak = (r == 0x21u && nak21) || (r == 0x40u && nak40); if (nak) v = 0xff; return !nak; }
    bool rewriteScdcLocked() { ++writes; config = 3; return true; }
    bool note(HdmiEvent, uint32_t = 0, uint32_t = 0, uint32_t = 0) { return true; }
    void noteSourceLocked(bool) {}
#include "sink.inc"
};
#include "hdr.inc"
int main() {
    int bad = 0; auto say = [&](bool ok, const char *what, int v) { printf("%s %s: %d\n", ok ? "PASS" : "FAIL", what, v); bad |= !ok; };
    { Mgr m; m.frame(0, 0x11); m.frame(1, 0x22); const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
      say(ok && m.shows() == 0x22 && !m.told, "after a relink the screen shows the last frame (want 34; 0 is black)", m.shows());
      m.frame(0, 0x33); xw(0x711acu, kExternalSlot0); say(m.shows() == 0x33 && m.fb->online, "the next frame arrives (want 51)", m.shows()); }
    { Mgr m; m.frame(1, 0x11); m.frame(0, 0x22); m.handleModeSwitch(0, ModeTiming{}, true);
      say(m.shows() == 0x22, "the same with the last frame in the first buffer (want 34)", m.shows()); }
    for (int fails : {0, 1}) { Mgr m; m.frame(0, 0x11); m.frame(1, 0x22); m.engine.hdrActive = true; m.engine.failUps = fails;
      const bool ok = m.handleModeSwitch(0, ModeTiming{}, true); const int first = m.shows(); xw(0x711acu, kExternalSlot1);
      say(ok && !first && m.shows() == 0x22, "with HDR on the link comes up black, the last frame waits in the other buffer (want 34)", m.shows()); }
    { Mgr m; m.frame(1, 0x11); auto *ws = m.direct(0x44); const bool there = m.shows() == 0x44; const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
      say(there && ok && !m.told && m.shows() == 0x44 && xr(0x7119cu) == kExternalSlot0, "WindowServer's own surface on the screen: a relink shows its picture from our buffer (want 68)", m.shows());
      m.handleModeSwitch(1, m.parsedModes[1]); say(ws->refs == 1 && !gDirect.b[0].md, "a mode switch lets the surface go (want 1)", ws->refs); ws->release(); }
    { Mgr m; hpdHigh = false;
      const bool ok = m.handleModeSwitch(1, m.parsedModes[1]);
      hpdHigh = true;
      say(!ok && m.engine.ups == 1, "queued mode refused after unplug", m.engine.ups); }
    { Mgr m; m.frame(1, 0x22); const bool ok = m.handleModeSwitch(1, m.parsedModes[1]);
      say(ok && m.shows() == 0 && m.fb->idx == 1 && m.surface.frameBytes == modeFrameBytes(1280, 720), "a mode switch still gets clean buffers of the new size (want 0)", m.shows()); }
    { Mgr m; m.frame(1, 0x22); xw(0x711acu, kExternalSlot1); ModeTiming old; ctaVicTiming(31, old); old.refreshMilliHz = 50000u;   // another display's list: 50 Hz was meant, 60 is there
      const bool ok = m.handleModeSwitch(0, old); say(!ok && m.engine.ups == 1 && m.shows() == 0x22 && m.fb->online, "a mode of the display before, same size and clock, another rate: refused, nothing touched (want 1)", m.engine.ups); }
    { Mgr m; m.frame(1, 0x22); m.engine.failUps = 1; const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
      say(ok && m.sm.state == LinkState::Connected && !m.quarantined && !m.told && m.shows() == 0x22, "first try fails, the second brings the link and the last frame back (want 34)", m.shows()); }
    { Mgr m; m.frame(1, 0x22); m.engine.failUps = 1; const bool ok = m.handleModeSwitch(1, m.parsedModes[1]);
      say(!ok && m.sm.state == LinkState::Connected && m.fb->idx == 0 && m.shows() == 0 && m.engine.activeMode.hActive == 1920, "a mode switch that fails goes back to the old mode and says so (want 0)", m.shows()); }
    for (unsigned n : {5u, 0u}) { Mgr m; m.parsedModes[0].pclkKhz = 594000u; m.engine.activeMode.pclkKhz = 594000u; answersAfter = n; asked = 0; const uint64_t t = clockMs; const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
      const int ms = int(clockMs - t); say(ok && (n ? asked == n && ms < 20 : ms >= 200 && ms <= 210), n ? "594 MHz: asks for descrambling until the display reports it (ms)" : "one that never reports it holds up nothing after 200 ms", ms); }
    { Mgr m; asked = 0; m.handleModeSwitch(0, ModeTiming{}, true); say(!asked, "148.5 MHz: the display is not asked (want 0)", int(asked)); }
    { Mgr m; m.frame(1, 0x22); m.engine.failUps = 2; const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
      say(!ok && m.sm.state == LinkState::Disconnected && !m.quarantined && !m.surface.pinned && m.told == 1 && m.nothingMapped(), "both fail: macOS is told once, no memory stays mapped (want 1)", m.told); }
    { Mgr m; m.frame(1, 0x22); m.fb->drained = false; const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
      say(!ok && m.fb->cancelled && !m.quarantined && m.engine.ups == 1 && m.sm.state == LinkState::Connected, "a frame in flight: the output is not touched (want 1)", m.engine.ups); }
    for (bool relink : {true, false}) for (bool late : {false, true}) {     // the driver stops before the switch, or while it waits for the last frame
      Mgr m; m.frame(1, 0x22); if (late) m.fb->stopDuringDrain = &m.stopping; else m.stopping = true; const auto was = regs;
      const bool ok = m.handleModeSwitch(!relink, m.parsedModes[!relink], relink);
      say(!ok && m.engine.ups == 1 && regs == was && m.sm.state == LinkState::Connected && m.fb->online && !m.told && !m.sinkWatch.last[0] && m.fb->cancelled == late,
          late ? "the driver stops during the wait for the last frame: no new link start (want 1)" : "the driver is stopping: no new link start (want 1)", m.engine.ups); }
    for (int nak : {0, 1, 2, 3}) {                                          // bit 0: 0x21 does not answer, bit 1: 0x40
        Sink k; k.nak21 = nak & 1; k.nak40 = nak & 2; auto &w = k.sinkWatch; w.linkUp(100000, true);
        int restarts = 0; for (; w.due < 160000;) restarts += k.sinkLostLocked(w.due);
        const bool calm = !restarts && !k.writes; k.config = 0; const uint64_t from = w.due; while (!k.writes && w.due < from + 60000) restarts += k.sinkLostLocked(w.due);
        const bool lock = !k.nak21 && !k.nak40; say(calm && k.writes == 1 && w.due <= from + 1000 && !restarts && w.sawLock == lock, "the display lost its settings and does not answer all status registers: they are written again (want 1)", int(k.writes));
    }
    { Sink k; k.nak40 = true; k.config = 1; int restarts = 0; auto &w = k.sinkWatch; w.linkUp(100000, true);      // settings that do not come back: a new link, as for a display that answers everything
      for (; w.due < 700000;) { const auto t = w.due; k.config = 1; if (k.sinkLostLocked(t)) { ++restarts; w.relinkStarted(t); w.linkUp(t + 1200, false); } }
      say(restarts == 3, "settings that do not stay, no lock register: new link starts in ten minutes (want 3)", restarts); }
    {
        SinkWatch w;
        w.linkUp(100000, true);
        assert(!w.sample(102000, {true, 3, 1, 15}));
        const bool stable = !w.sample(105000, {true, 3, 0, 15}) && !w.sample(106000, {true, 3, 0, 15});
        const bool wrong = !w.sample(109000, {true, 0, 1, 15}) && w.sample(110000, {true, 0, 1, 15});
        say(stable && wrong, "lock overrides missing scrambler status only with correct settings", stable && wrong);
    }
    for (SinkSample s : {SinkSample{true, 3, 1, 15}, SinkSample{true, 3, 0, 15}, SinkSample{true, 3, 1, 0}, SinkSample{}}) {
        Mgr m; m.frame(0, 0x11); auto *ws = m.direct(0x44);
        m.current = s;
        auto &w = m.sinkWatch;
        w.linkUp(100000, true);
        w.silentStarts = 1;
        const SinkSample quiet{true, 3, 0, 0};
        while (!w.sample(w.due, quiet)) assert(w.rewrite);
        assert(w.pendingDark);
        const auto due = w.due;
        const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
        assert(w.due == due && w.plugged == 100000 && !w.last[0] && !w.bad && !w.rewrite && !w.sawGood);
        assert(w.reported == s.ok && w.sawLock == (s.flags == 15) && w.silentStarts == !s.ok);
        say(!ok && m.fb->cancelled && m.engine.ups == 1 && !m.sinkWatch.triedDark && !m.sinkWatch.relinks &&
            m.shows() == 0x44 && *m.at(kExternalSlot0) == 0x11 && gDirect.front(),
            "loss no longer confirmed after drain: keep the link and both pictures", m.engine.ups);
        m.handleModeSwitch(1, m.parsedModes[1]); ws->release();
    }
    { Mgr m; m.current = {true, 3, 0, 0};
      assert(!m.handleModeSwitch(0, ModeTiming{}, true) && m.fb->cancelled && m.engine.ups == 1);
      auto &w = m.sinkWatch;
      assert(!w.sample(100000, {true, 3, 0, 15}));
      assert(!w.sample(w.due, m.current) && w.rewrite);
      assert(w.sample(w.due, m.current) && w.pendingDark);
      assert(m.handleModeSwitch(0, ModeTiming{}, true) && m.engine.ups == 2);
      puts("PASS silent status needs a qualified dark restart or previous lock"); }
    for (int refused : {0, 1, 2}) {
        Mgr m;
        m.parsedModes[0].pclkKhz = m.engine.activeMode.pclkKhz = 594000u;
        m.current = {true, 3, 0, 0};
        m.refuseScdc = refused;
        if (!refused) m.engine.failUps = 1;
        auto &w = m.sinkWatch;
        w.linkUp(100000, true);
        for (clockMs = 102000; clockMs < 120000; clockMs += 100)
            if (clockMs >= w.due && w.sample(clockMs, {true, 3, 0, 0})) break;
        assert(clockMs < 120000);
        const auto attempt = clockMs;
        const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);
        say(w.last[0] == attempt && !w.last[1], "one disruption even if setup fails", w.last[0] == attempt);
        const bool start = refused < 2;
        say(ok == start && w.triedDark == start && w.relinks == unsigned(start),
            "one charge for target or rollback, none if both SCDC writes fail", w.relinks);
    }
    for (bool limited : {true, false}) {
        Mgr m;
        m.current = {true, 3, 0, 0};
        SinkWatch &w = m.sinkWatch;
        w.linkUp(100000, true);
        if (limited) { w.last[0] = 99000; w.last[1] = 98000; w.last[2] = 97000; }
        bool premature = false;
        for (clockMs = 102000; clockMs < 250000; clockMs += 100) {
            if (clockMs < w.due) continue;
            m.fb->drained = limited || clockMs >= 120000;
            if (w.sample(clockMs, m.current))
                m.handleModeSwitch(0, ModeTiming{}, true);
            if (m.engine.ups == 1 && (w.triedDark || w.relinks)) premature = true;
            if (limited && clockMs < 157000) assert(m.engine.ups == 1);
        }
        say(!premature && w.triedDark && m.engine.ups == 2 && (limited || m.fb->cancelled),
            limited ? "dark restart after rate limit" : "dark restart after late frame", m.engine.ups - 1);
    }
    { Mgr m; m.frame(1, 0x22); m.fb->idx = 1; const bool ok = m.handleModeSwitch(0, ModeTiming{}, true);   // the list says 720p, the output runs 1080p
      say(ok && m.surface.frameBytes == modeFrameBytes(1280, 720) && m.shows() == 0, "buffers of another size are not kept (want 0)", m.shows()); }
    // Failure 0: none, 1: the display's packets, 2: the property for macOS, 3: no picture may be kept, so nothing changes.
    for (bool direct : {false, true}) for (int fail = 0; fail < (direct ? 4 : 3); ++fail) {
        Mgr m; auto *fb = m.fb; fb->fModes[0] = m.parsedModes[0]; fb->fModes[1] = m.parsedModes[1]; ModeTiming twin = fb->fModes[0]; twin.preferred = 0;
        m.frame(0, 0x11); m.frame(1, 0x22); xw(0x711acu, xr(0x7119cu)); auto *ws = direct ? m.direct(0x44) : nullptr;
        m.engine.refuseHdr = fail == 1; fb->refuseShow = fail == 2; if (fail == 3) m.surface.slots[0].map->n = 4096;
        const bool ok = fb->switchHdr(&m, kHdrOffset, twin); m.surface.slots[0].map->n = m.surface.slots[0].mem->n;
        const int want = !fail ? 0 : direct ? 0x44 : 0x22;
        say(ok == !fail && fb->fHdrShown == ok && m.shows() == want, direct ? "HDR over WindowServer's own surface: black, or its picture if it fails" : "HDR over a copy: black, or the last picture if it fails", m.shows());
        if (ws) { m.handleModeSwitch(1, m.parsedModes[1]); ws->release(); }
    }
    say(!live, "buffers left over (want 0)", live);
    // The panel (port A) has a pulse bit waiting that nobody has collected (0x2) and its enable bit (0x8).
    { Pins p; p.pin(true); p.poll(); p.sm.state = LinkState::Connected;
      const bool on = p.ddi == 0x8au; const int before = p.writes; for (int i = 0; i < 100; ++i) p.poll(); const bool quiet = p.writes == before;
      p.sinkWatch.due = p.t + 10000; p.pin(false); p.pin(true); p.poll(); const int fast = int(p.sinkWatch.due - p.t);   // too short for any poll
      say(on && quiet && fast == 200 && p.ddi == 0x8au && p.writes == before + 1, "a pulse between two polls: asked after (want 200 ms), panel bits untouched", fast);
      p.t += 5000; p.sinkWatch.due = p.t + 10000; p.pin(false); p.poll(); p.pin(true); p.poll(); const int one = int(p.sinkWatch.due - p.t);
      say(one <= 300 && (p.ddi & 0xffu) == 0x8au, "a drop seen by one poll: asked after (want 300 ms at most)", one); }
    { Pins p; p.imr = 0; p.pin(true); p.poll(); say(!p.writes && p.ddi == 0x0au, "interrupt not masked: nothing is written (want 0)", p.writes); }
    { Pins p; p.ddi = ~0u; p.poll(); say(!p.writes, "dead bus: nothing is written (want 0)", p.writes); }
    // A good picture, but the display always reads back 0 for its settings and drops the pin for half a second when the signal stops.
    HotplugStateMachine sm; SinkWatch w; int relinks = 0; uint32_t frame = 0; uint64_t low = 0;
    for (uint64_t ms = 100000; ms < 700000; ms += 100) {
        const bool pin = !(low && ms >= low && ms < low + 500); const auto a = sm.onPoll(pin, true, ++frame);
        if (a.doBringUp) { sm.onBringUpResult(true, frame); w.linkUp(ms, true); }
        else if (!a.doTearDown && pin && sm.state == LinkState::Connected && ms >= w.due && w.sample(ms, SinkSample{true, 0, 0, 0})) { ++relinks; started(w, ms, 0); w.linkUp(ms, false); low = ms + 200; } }
    say(relinks <= 3, "relinks in ten minutes for a display that answers each one with a hot plug (want 3 at most)", relinks);
    // In standby from 20 s to 300 s: the pin stays high, the settings read 0 and a relink changes nothing. It wakes with one short pulse.
    SinkWatch v; v.linkUp(0, true); uint8_t cfg = 3; int black = 0, n = 0;
    for (uint64_t ms = 0; ms < 600000; ms += 100) {
        if (ms == 20000) cfg = 0; if (ms == 300000) v.pulse(ms); if (ms >= 300000) black += cfg != 3;
        if (ms >= v.due && v.sample(ms, SinkSample{true, cfg, uint8_t(cfg & 1), uint8_t(cfg == 3 ? 15 : 0)})) { ++n; if (ms >= 300000) cfg = 3; started(v, ms, 0); v.linkUp(ms, false); } }
    say(black < 20 && n >= 4 && n <= 6, "a display that wakes from standby: tenths of a second without a picture (want under 20)", black);   // 0.9.59 also tries twice while it sleeps
    return bad; }
E
xcrun clang++ -std=c++17 -O1 -g -Wall -Wno-unused -fsanitize=address,undefined -fno-sanitize-recover=all -I "$T" -I "$FB" "$T/t.cpp" -o "$T/t"
"$T/t"

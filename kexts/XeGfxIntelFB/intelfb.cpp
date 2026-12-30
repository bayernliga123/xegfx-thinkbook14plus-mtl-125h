// XeGfxIntelFramebuffer: Apple's IONDRVFramebuffer under a class name with "Intel" in it. CoreDisplay picks the GPU
// vendor from the IOFramebuffer class name, and IONDRVFramebuffer reads as no vendor, which turns IOPresentment off
// for WindowServer (I-108). Lives in the AuxKC because IONDRVSupport is in the system collection.
// <wtl> fork: nvgfx | author: watchthelight </wtl>
#include <IOKit/ndrvsupport/IONDRVFramebuffer.h>
#include <IOKit/ndrvsupport/IOMacOSVideo.h>
#include <IOKit/graphics/IODisplay.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOLib.h>
#include <libkern/c++/OSData.h>
#include <pexpert/pexpert.h>
#include <sys/sysctl.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <mach/mach_time.h>
#include <kern/thread_call.h>
#include <kern/clock.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOPlatformExpert.h>
#include <kern/thread_call.h>
#include "BacklightLogic.hpp"
#include "VblLogic.hpp"
#include "DisplayWakeLogic.hpp"
#include "EdpLinkCheck.hpp"
#include "PanelRate.hpp"
#include "PanelRestart.hpp"
#include "CursorLogic.hpp"
#include "DisplayScaleLogic.hpp"
#include "nvrm_vram_abi.h"

static_assert(XifbScale::kScalerFeatures ==
              (kIOScaleCanUpSamplePixels | kIOScaleCanDownSamplePixels | kIOScaleCanScaleInterlaced),
              "XifbScale::kScalerFeatures must equal UpSample | DownSample | Interlaced (0x0e)");

#define XIFBLOG(fmt, ...) IOLog("XeGfxIntelFB: " fmt "\n", ##__VA_ARGS__)

// Boot guard as in NMIntelFB: each start counts in NVRAM, 120 s of uptime after start clears it, and two counted starts
// in a row make probe decline for one boot so IONDRVFramebuffer drives the panel. Boot-arg -xeintelfboff declines always.
#define XIFB_GUARD_VAR "xeintelfb-starts"
// About This Mac shows "model" followed by the VRAM size; name the chip generation and graphics architecture
static const char *xifbModelName(uint16_t dev)
{
    switch (dev) {
    case 0x7d67: case 0x7d41: return "Intel Arrow Lake Xe-LPG";
    case 0x7d51: case 0x7dd1: return "Intel Arrow Lake Xe-LPG+";
    case 0x7d40: case 0x7d45: case 0x7d55: case 0x7dd5: return "Intel Meteor Lake Xe-LPG";
    default: return "Intel Xe Graphics";
    }
}
static unsigned xifbGuardStarts(IORegistryEntry *o)
{
    OSObject *v = o->copyProperty(XIFB_GUARD_VAR); OSData *d = OSDynamicCast(OSData, v);
    unsigned n = (d && d->getLength() >= 1) ? *(const unsigned char *)d->getBytesNoCopy() : 0;
    if (v) v->release();
    return n;
}
// A tripped guard costs one boot: a declining boot never runs start(), so nothing else would lower the count and every
// later boot declined too (2026-12-25). Left at 1, the next boot tries again and one more failure trips it. The answer
// is kept, since a second probe in the same boot would read the lowered count.
static bool xifbGuardTripped()
{
    static int tripped = -1; if (tripped >= 0) return tripped;
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return false;
    tripped = xifbGuardStarts(o) >= 2;
    unsigned char one = 1;
    if (tripped) if (OSData *d = OSData::withBytes(&one, 1)) { o->setProperty(XIFB_GUARD_VAR, d); d->release(); }
    o->release(); return tripped;
}
static void xifbGuardCount()
{
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return;
    unsigned char n = (unsigned char)(xifbGuardStarts(o) + 1);
    if (OSData *d = OSData::withBytes(&n, 1)) { if (o->setProperty(XIFB_GUARD_VAR, d)) XIFBLOG("boot guard: start %u without WindowServer so far (off after 2)", n); d->release(); }
    o->release();
}
static void xifbGuardClear()
{
    static bool done; if (done) return; done = true;
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return;
    // removeProperty did not reach NVRAM (N-283); a zero count does, the same way the count itself is written
    unsigned char z = 0;
    if (OSData *d = OSData::withBytes(&z, 1)) { if (o->setProperty(XIFB_GUARD_VAR, d)) XIFBLOG("boot guard cleared: still up 120 s after start"); d->release(); }
    o->release();
}

// <probe> Enumeration probe (2026-11-21): with boot-arg xeintelfbprobe=1, append ONE synthetic display mode
// (2304x1440, described with the panel's native timing) to the NDRV mode list, to learn whether
// IONDRVFramebuffer + CoreDisplay accept a mode the NDRV never offered. setDisplayMode REFUSES the synthetic
// mode, so nothing is ever programmed and the picture cannot change. Without the boot-arg every override
// below passes straight through and the kext behaves exactly as stock.
#define XIFB_PROBE_W 2304
#define XIFB_PROBE_H 1440
static bool xifbProbeOn()
{
    int v = 0;
    return PE_parse_boot_argn("xeintelfbprobe", &v, sizeof v) && v;
}

// kmutil places a kext in a kernel collection only with a _kmod_info symbol (Xcode generates it; this build does not)
#include <mach/kmod.h>
extern "C" kern_return_t _start(kmod_info_t *ki, void *d); extern "C" kern_return_t _stop(kmod_info_t *ki, void *d);
extern "C" { KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxIntelFB, "0.9.68", _start, _stop) }
extern "C" kern_return_t _start(kmod_info_t *ki, void *d) { return KERN_SUCCESS; }
extern "C" kern_return_t _stop(kmod_info_t *ki, void *d)  { return KERN_SUCCESS; }


// The panel's EDID over the eDP AUX channel (AUX A, display version 14 layout), which the firmware left powered for
// its own modeset. Without it macOS sees "Unknown Display" and none of the panel's overrides (name, HiDPI sizes) apply.
#define XIFB_AUX_CTL  0x64010
#define XIFB_AUX_DATA 0x64014
static volatile uint32_t *gRegs;
static uint32_t xr(uint32_t o) { return gRegs[o / 4]; }
static void xw(uint32_t o, uint32_t v) { gRegs[o / 4] = v; }
#include "CacheFlush.hpp"
#include "HdmiHdcp.hpp"
#include "HdmiB.hpp"
#include "PipeB.hpp"
#include "HdmiPort.hpp"
static bool xifbVbtMap(IOPCIDevice *pci, IOMemoryMap *&op, IOMemoryMap *&raw, const uint8_t *&v, size_t &n);
static bool xifbHdmiRequested(IOPCIDevice *pci, IOByteCount length)
{
    int arg = -1;
    bool supplied = PE_parse_boot_argn("xeintelfb_hdmi", &arg, sizeof arg);
    bool on = false;
    const char *why;
    if (pci->configRead16(kIOPCIConfigVendorID) != 0x8086 || pci->configRead16(kIOPCIConfigDeviceID) != 0x7d55)
        why = "unsupported GPU";
    else if (supplied && arg == 0)
        why = "xeintelfb_hdmi=0";
    else if (!gRegs || length < 0xc5124)
        why = "MMIO unavailable";
    else {
        IOMemoryMap *op, *raw;
        const uint8_t *v;
        size_t n;
        unsigned limit = 0;
        const char *error = xifbVbtMap(pci, op, raw, v, n) ? XifbHdmi::port(v, n, limit) : "VBT unavailable";
        OSSafeReleaseNULL(raw); OSSafeReleaseNULL(op);
        HdmiB::gSourceTmdsKhz = limit;
        on = !error || arg == 1;
        if (error && on) XIFBLOG("HDMI: xeintelfb_hdmi=1 overrides VBT (%s)", error);
        why = error ? error : "VBT HDMI-B on pin 2";
    }
    XIFBLOG("HDMI %s: %s", on ? "on" : "off", why);
    return on;
}
static bool xifbHdrEnabled() {
#ifndef XIFB_HDR
    return false;   // XeGfxAccel 0.9.27 cannot draw HDR frames, so no boot argument may offer HDR; the host tests define XIFB_HDR
#else
    int value = 0;
    return PE_parse_boot_argn("xeintelfb_hdr", &value, sizeof(value)) && value == 1;
#endif
}
#include "HdmiFramebuffer.hpp"
#include "Reserved.hpp"

// The manager calls bindActiveSlots under hwLock before opening the present
// gate, including on relink, wake, replug and rollback to the old timing.
void XeGfxHDMIFramebuffer::restoreHdrLocked(const HdmiB::ModeTiming &mode) {
    IOLockLock(fHooksLock);
    auto *mgr = static_cast<HdmiB::HdmiManager *>(fHooks.ctx);
    IOLockUnlock(fHooksLock);
    if (!mgr) return;
    if (!mgr->sinkCaps.hdr10()) { showHdrLocked(false); return; }      // the wish stays for the next display that can
    const unsigned base = fHdrRequest & ~HdmiB::kHdrOffset;
    bool requested = base < fModeCount && !bcmp(&mode, &fModes[base], sizeof(mode));
    bool want = requested ? fHdrRequest >= HdmiB::kHdrOffset : fResumeHdr;
    fResumeHdr = want && mgr->engine.setHdr(true, mgr->sinkCaps);
    if (!showHdrLocked(fResumeHdr)) {
        // The accelerator cannot submit 10-bit pixels without the property.
        (void)mgr->engine.setHdr(false, mgr->sinkCaps);
        fResumeHdr = false;
    }
    if (fResumeHdr) mgr->keepSourceLocked();
}

// Called with a live manager reference from invokeModeSwitch, never with fStateLock held.
bool XeGfxHDMIFramebuffer::switchHdr(void *ctx, unsigned idx, const HdmiB::ModeTiming &target) {
    auto *mgr = static_cast<HdmiB::HdmiManager *>(ctx);
    const bool want = idx >= HdmiB::kHdrOffset;
    const unsigned base = idx & ~HdmiB::kHdrOffset;
    IOLockLock(mgr->hwLock);
    IOLockLock(fStateLock);
    bool valid = active() && !mgr->stopping && !mgr->quarantined && mgr->engine.isUp() &&
                 mgr->sm.state == HdmiB::LinkState::Connected && fHdrRequest == ~0u &&
                 base < fModeCount && (!want || fTwins) && gRegs;
    if (valid) {
        auto expected = fModes[base];
        if (want) expected.preferred = 0;
        valid = !bcmp(&target, &expected, sizeof(target));
    }
    const bool same = base == fCurModeIdx;
    const bool change = want != fHdrShown;
    if (valid && !same) fHdrRequest = idx;
    if (valid && same && !change) fResumeHdr = want;
    IOLockUnlock(fStateLock);
    if (valid && same && change) {
        valid = beginModeSwitchDrain();
        if (valid) {
            valid = mgr->engine.setHdr(want, mgr->sinkCaps);
            IOLockLock(fStateLock);
            fResumeHdr = mgr->engine.hdrActive && !mgr->engine.hdrDirty;
            if (!showHdrLocked(fResumeHdr)) {
                (void)mgr->engine.setHdr(false, mgr->sinkCaps);
                fResumeHdr = valid = false;
            }
            IOLockUnlock(fStateLock);
            mgr->keepSourceLocked();
        }
        cancelModeSwitch(mgr->engine.isAudioReady());
    }
    IOLockUnlock(mgr->hwLock);
    if (!valid || same) return valid;

    bool ok = mgr->handleModeSwitch(idx, target);
    IOLockLock(fStateLock);
    fHdrRequest = ~0u;
    ok = ok && active() && fCurModeIdx == base && fHdrShown == want;
    IOLockUnlock(fStateLock);
    return ok;
}

static int xifbAux(const uint8_t *tx, int ntx, uint8_t *rx, int nrx)
{
    for (int i = 0; i < 100 && (xr(XIFB_AUX_CTL) & (1u << 31)); i++) IODelay(100);
    if (xr(XIFB_AUX_CTL) & (1u << 31)) return -1;
    for (int i = 0; i < ntx; i += 4) {
        uint32_t v = 0;
        for (int j = 0; j < 4 && i + j < ntx; j++) v |= (uint32_t)tx[i + j] << (24 - 8 * j);
        xw(XIFB_AUX_DATA + i, v);
    }
    // send busy, done, irq, timeout/receive error clears, max timeout, size, sync pulses 18 and 32, power request kept
    uint32_t ctl = (1u << 31) | (1u << 30) | (1u << 29) | (1u << 28) | (3u << 26) | (1u << 25) | ((uint32_t)ntx << 20) |
                   ((18u - 1) << 5) | (32u - 1) | (1u << 19);
    xw(XIFB_AUX_CTL, ctl);
    uint32_t st = 0;
    for (int i = 0; i < 200; i++) { st = xr(XIFB_AUX_CTL); if (!(st & (1u << 31))) break; IODelay(50); }
    xw(XIFB_AUX_CTL, st | (1u << 30) | (1u << 28) | (1u << 25));
    if ((st & (1u << 31)) || (st & ((1u << 28) | (1u << 25)))) return -1;
    int n = (st >> 20) & 0x1f; if (n > nrx) n = nrx;
    for (int i = 0; i < n; i++) rx[i] = (uint8_t)(xr(XIFB_AUX_DATA + (i & ~3)) >> (24 - 8 * (i & 3)));
    return n;
}
// one I2C-over-AUX transfer, to the EDID address 0x50 unless told otherwise, retried while the sink defers
static int xifbI2c(uint8_t req, const uint8_t *data, int nd, uint8_t *rx, int nrx, uint8_t addr = 0x50)
{
    uint8_t tx[20] = { (uint8_t)(req << 4), 0, addr, (uint8_t)(nd ? nd - 1 : (nrx > 1 ? nrx - 2 : 0)) };
    int ntx = (nd || nrx > 1) ? 4 : 3;
    for (int i = 0; i < nd; i++) tx[ntx++] = data[i];
    for (int t = 0; t < 7; t++) {
        int n = xifbAux(tx, ntx, rx, nrx);
        if (n >= 1 && !(rx[0] & 0xf0)) return n;
        IODelay(500);
    }
    return -1;
}
// Up to four blocks. A block that cannot be read or has a bad checksum ends the EDID there; the blocks before it stay.
static bool xifbReadEdid(uint8_t *edid, unsigned cap, int *len)
{
    uint8_t rx[17];
    unsigned got = 0, want = 128;
    for (bool ok = true; ok && got < want; ) {
        const uint8_t seg = (uint8_t)(got / 256), off = (uint8_t)got;
        if (seg && xifbI2c(0x4, &seg, 1, rx, 1, 0x30) < 1) break;          // E-DDC segment pointer
        if (xifbI2c(0x4, &off, 1, rx, 1) < 1) break;                       // write, middle of transaction: the block's offset
        for (unsigned pos = 0; ok && pos < 128; pos += 16) {
            ok = xifbI2c(0x5, nullptr, 0, rx, 17) == 17;
            if (ok) bcopy(rx + 1, edid + got + pos, 16);
        }
        if (!ok) break;
        got += 128;
        if (got == 128) want = min(cap, 128u * (1u + edid[126]));
    }
    xifbI2c(0x1, nullptr, 0, rx, 1);                                       // stop
    *len = (int)XifbPanel::edidGoodLen(edid, got);
    return *len != 0;
}
// pipe A's frame counter over about half a second: the refresh rate the firmware's mode runs at, in 16.16
static uint32_t xifbMeasureHz()
{
    const uint32_t fc = 0x70040;
    uint32_t a = xr(fc), b = a;
    for (int i = 0; i < 100 && (b = xr(fc)) == a; i++) IODelay(500);
    if (b == a) return 0;
    uint64_t t0 = mach_absolute_time(); IOSleep(500);
    // to the next step: half a second is a whole number of frames at 60 and 90 Hz, so that can be a full frame away
    uint32_t c = xr(fc), d = c; for (int i = 0; i < 1000 && (d = xr(fc)) == c; i++) IODelay(100);
    uint64_t t1 = mach_absolute_time(), ns; absolutetime_to_nanoseconds(t1 - t0, &ns);
    const uint32_t frames = d - b;                                         // d, not another reading: that can be a frame later than t1
    return d != c && ns && frames < 0x10000u ? (uint32_t)(((uint64_t)frames << 16) * 1000000000ull / ns) : 0;   // more: the counter was reset
}
// The firmware's VBT, ACPI OpRegion, i915's intel_opregion_setup(). Both maps are the caller's to release, also after false.
static bool xifbVbtMap(IOPCIDevice *pci, IOMemoryMap *&op, IOMemoryMap *&raw, const uint8_t *&v, size_t &n)
{
    auto map = [](uint64_t at, uint64_t n) -> IOMemoryMap * {
        IOMemoryDescriptor *d = IOMemoryDescriptor::withAddressRange(at, n, kIODirectionIn, nullptr); if (!d) return nullptr;
        IOMemoryMap *m = d->map(kIOMapReadOnly); d->release(); return m;
    };
    const uint32_t asls = pci->configRead32(0xfc);
    raw = nullptr; op = asls && asls != ~0u ? map(asls, 0x2000) : nullptr;
    if (!op) return false;
    const uint8_t *b = (const uint8_t *)op->getVirtualAddress();
    v = b + 0x400; n = 0x1c00 - 0x400;                                     // up to mailbox 5
    if (memcmp(b, "IntelGraphicsMem", 16)) return false;
    uint64_t rvda; uint32_t rvds, mbox;
    memcpy(&mbox, b + 88, 4); memcpy(&rvda, b + 0x300 + 0xba, 8); memcpy(&rvds, b + 0x300 + 0xc2, 4);
    const unsigned minor = b[22], major = b[23];
    if (major >= 2 && (mbox & 4) && rvda && rvds && rvds <= 0x100000) {
        if (major > 2 || minor >= 1) rvda += asls;
        raw = map(rvda, rvds);
        v = raw ? (const uint8_t *)raw->getVirtualAddress() : nullptr; n = raw ? rvds : 0;
    }
    return v != nullptr;
}
// What it says about this panel: the DRRS type and whether a variable rate is allowed.
static XifbPanel::Drrs xifbVbt(IOPCIDevice *pci, const uint8_t *edid, unsigned *type, bool *vrr)
{
    IOMemoryMap *op, *raw; const uint8_t *v; size_t n;
    const XifbPanel::Drrs r = xifbVbtMap(pci, op, raw, v, n) ? XifbPanel::vbtDrrs(v, n, edid, type, vrr) : XifbPanel::Drrs::Unknown;
    OSSafeReleaseNULL(raw); OSSafeReleaseNULL(op);
    return r;
}
// Two small values that must outlive a restart, written the way the boot guard's count is.
#define XIFB_PANEL_OK_VAR  "xeintelfb-panel"       // the panel whose trial the user has confirmed, and the way it was done
#define XIFB_PANEL_TRY_VAR "xeintelfb-panel-try"   // 1 during a change shortly after start, 2: such a change ended the last start
static unsigned xifbNvGet(const char *name, uint8_t *out, unsigned n)
{
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return 0;
    OSObject *v = o->copyProperty(name); OSData *d = OSDynamicCast(OSData, v);
    const unsigned len = d ? min(n, d->getLength()) : 0;
    if (len) bcopy(d->getBytesNoCopy(), out, len);
    if (v) v->release();
    o->release(); return len;
}
static void xifbNvPut(const char *name, const uint8_t *in, unsigned n)
{
    IORegistryEntry *o = IORegistryEntry::fromPath("/options", gIODTPlane); if (!o) return;
    if (OSData *d = OSData::withBytes(in, n)) { o->setProperty(name, d); d->release(); }
    o->release();
}

// <bootvram> The GOP framebuffer on the ThinkBook lies in stolen memory (phys 0x7a800000), outside both GFX0 BARs, so
// IONDRVFramebuffer on GFX0 finds no VRAM and never comes online: WindowServer's "Creating FB 1 of 1" for the Intel GPU
// fails ("Failed to open connection to framebuffer") and it falls back to UEFIGraphicsFB's .Display_boot, which has no
// GPU above it, so IOPresentment stays off (2026-11-02 21:54). The console range as GFX0 device memory lets the boot
// NDRV find it there. Appended last, so every BAR keeps its index. Boot-arg -xeintelfbnovram skips it.
// true when GFX0 holds the console range afterwards
static bool xifbAddConsoleRange(IOService *pci)
{
    int off = 0;
    if (PE_parse_boot_argn("-xeintelfbnovram", &off, sizeof off)) { XIFBLOG("boot vram: off by boot-arg"); return false; }
    PE_Video v; bzero(&v, sizeof v);
    if (IOService::getPlatform()->getConsoleInfo(&v) != kIOReturnSuccess || !v.v_baseAddr || !v.v_rowBytes || !v.v_height) {
        XIFBLOG("boot vram: no console info"); return false;
    }
    uint64_t base = v.v_baseAddr, len = v.v_length ? v.v_length : (uint64_t)v.v_rowBytes * v.v_height;
    OSArray *mem = pci->getDeviceMemory(); unsigned n = mem ? mem->getCount() : 0;
    for (unsigned i = 0; i < n; i++) {
        IOMemoryDescriptor *m = OSDynamicCast(IOMemoryDescriptor, mem->getObject(i)); if (!m) continue;
        uint64_t a = m->getPhysicalAddress();
        if (base >= a && base + len <= a + m->getLength()) { XIFBLOG("boot vram: console %#llx already in device memory %u", base, i); return true; }
    }
    IODeviceMemory *c = IODeviceMemory::withRange((IOPhysicalAddress)base, (IOPhysicalLength)len); if (!c) return false;
    OSArray *nm = mem ? OSArray::withArray(mem, n + 1) : OSArray::withCapacity(1);
    bool added = nm && nm->setObject(c);
    if (added) {
        pci->setDeviceMemory(nm);
        XIFBLOG("boot vram: console %lux%lu rowbytes %lu at phys %#llx (%llu B) added as device memory %u", v.v_width,
                v.v_height, v.v_rowBytes, base, len, n);
    }
    OSSafeReleaseNULL(nm); c->release();
    return added;
}


// Hardware cursor on pipe A's cursor plane. Without one IOFramebuffer draws a software cursor, every move damages a
// rect around it, and WindowServer recomposites blurred window backdrops there (the I-119 square).
// The GOP maps a 16 MB GGTT block at 0xff000000 for its 16,384,000-byte framebuffer; the 96 pages after it lie in
// i915's reserved top of GGTT, so pointing 64 of them at our own pages leaves everything else alone.
#define XIFB_CUR_DIM      XifbCursor::kMaxDim
#define XIFB_CUR_GGTT     XifbCursor::kGgttBase
#define XIFB_GSM          0x800000u                     // GGTT PTEs in BAR0
#define XIFB_CUR_CTL      XifbCursor::kRegCurCtl
#define XIFB_CUR_BASE     XifbCursor::kRegCurBase
#define XIFB_CUR_POS      XifbCursor::kRegCurPos
#define XIFB_CUR_FBC_CTL  XifbCursor::kRegCurFbcCtl
#define XIFB_CUR_SURFLIVE XifbCursor::kRegCurSurflive
#define XIFB_CUR_WM0      0x70140
#define XIFB_CUR_SAGV     0x70158
#define XIFB_CUR_BUF      0x7017c
#define XIFB_P1_BUF       0x7027c
#define XIFB_P1_SURF      0x7019c

// <backlight> Native brightness (2026-11-17). The firmware leaves the eDP backlight on the south display PWM, controller 0
// (BXT_BLC_PWM_CTL 0xc8250 enabled, FREQ 0xc8254, DUTY 0xc8258; Broxton layout on display version 14), and nothing in
// macOS drove it: the panel was an AppleDisplay with no brightness. IOGraphics needs three things for the built-in panel
// and its slider: a service named "backlight" before the first framebuffer opens (SSDT-PNLF, _CID "backlight"); the
// framebuffer reporting a built-in TFT panel (kConnectionFlags + getAppleSense, so AppleBacklightDisplay matches); and an
// IODisplayParameterHandler under that backlight service, which IODisplay adds and which owns "brightness". Here the
// framebuffer publishes its register window and XeGfxBacklight (below, on PNLF's APP0002) writes DUTY. Brightness
// 0-1024 maps to 1-100% of the PWM period, so the panel never goes black. Boot-arg -xeintelfbnobl turns all of it off.
#define XIFB_PP_STATUS 0xc7200
#define XIFB_PP_CTL    0xc7204
#define XIFB_BL_CTL  0xc8250
#define XIFB_BL_FREQ 0xc8254
#define XIFB_BL_DUTY 0xc8258
#define XIFB_BL_MAX  1024
#define XIFB_BL_LMAX 65536   // the linear keys' range, as on Intel MacBooks
static volatile uint32_t *gBlRegs;   // set by the framebuffer once its BAR 0 is mapped
static IOLock  *gBlLock = nullptr;   // serializes gBlRegs access against stop()/free()
static bool     gBlPresent = false;  // latched at boot so transient sleep PWM-off never hides built-in panel identity
static uint32_t gBlSavedCtl = 0, gBlSavedFreq = 0;
static uint32_t gBlLastNonZeroPwm = XIFB_BL_MAX;
static uint32_t gBlPendingWakePwm = 0;
static bool     gBlHold = false;     // PanelLink.inc has the light: a new brightness is only remembered
static uint32_t gBlHeld = 0;
static IOLock *xifbBlGetLock() {
    IOLock *l = __atomic_load_n(&gBlLock, __ATOMIC_ACQUIRE);
    if (l) return l;
    IOLock *fresh = IOLockAlloc();
    if (!fresh) return nullptr;
    if (!OSCompareAndSwapPtr(nullptr, fresh, &gBlLock)) {
        IOLockFree(fresh);
    }
    return __atomic_load_n(&gBlLock, __ATOMIC_ACQUIRE);
}
static bool xifbBlOff() { int off = 0; return PE_parse_boot_argn("-xeintelfbnobl", &off, sizeof off); }
static uint32_t xifbBlFreqLocked()   // the PWM period, 0 when the controller is off or not reachable
{
    if (!gBlRegs) return 0;
    const uint32_t ctl = gBlRegs[XIFB_BL_CTL / 4];
    if (ctl == 0xFFFFFFFFu || !(ctl & 0x80000000u)) return 0;
    const uint32_t f = gBlRegs[XIFB_BL_FREQ / 4];
    return (f == 0xFFFFFFFFu) ? 0 : f;
}
static uint32_t xifbBlFreq()
{
    IOLock *l = xifbBlGetLock();
    if (!l) return 0;
    IOLockLock(l);
    const uint32_t f = xifbBlFreqLocked();
    IOLockUnlock(l);
    return f;
}
static int xifbBlGet()
{
    IOLock *l = xifbBlGetLock();
    if (!l) return -1;
    IOLockLock(l);
    if (gBlHold) { const int v = (int)gBlHeld; IOLockUnlock(l); return v; }
    const uint32_t f = xifbBlFreqLocked();
    if (!f) { IOLockUnlock(l); return -1; }
    const uint32_t duty = gBlRegs[XIFB_BL_DUTY / 4];
    IOLockUnlock(l);
    if (duty == 0xFFFFFFFFu) return -1;
    if (duty == 0) return 0;
    const uint64_t pm = (uint64_t)duty * 1000 / f;   // per mille
    return pm <= 10 ? 1 : pm >= 1000 ? XIFB_BL_MAX : (int)((pm - 10) * XIFB_BL_MAX / 990);
}
static bool xifbBlSetZeroLocked()
{
    if (!gBlRegs) return false;
    if (gBlHold) { gBlHeld = 0; return true; }
    const uint32_t ctl = gBlRegs[XIFB_BL_CTL / 4];
    if (ctl == 0xFFFFFFFFu) return false;
    if (ctl & 0x80000000u) {
        gBlRegs[XIFB_BL_DUTY / 4] = 0;
        (void)gBlRegs[XIFB_BL_DUTY / 4];
    }
    gBlPendingWakePwm = 0;
    return true;
}
static bool xifbBlSetZero()
{
    IOLock *l = xifbBlGetLock();
    if (!l) return false;
    IOLockLock(l);
    const bool ok = xifbBlSetZeroLocked();
    IOLockUnlock(l);
    return ok;
}
static bool xifbBlSet(uint32_t v)
{
    IOLock *l = xifbBlGetLock();
    if (!l) return false;
    IOLockLock(l);
    if (!gBlRegs) { IOLockUnlock(l); return false; }
    if (v == 0) {
        const bool ok = xifbBlSetZeroLocked();
        IOLockUnlock(l);
        return ok;
    }
    if (v > XIFB_BL_MAX) v = XIFB_BL_MAX;
    if (gBlHold) { gBlHeld = v; IOLockUnlock(l); return true; }
    const uint32_t curCtl  = gBlRegs[XIFB_BL_CTL / 4];
    const uint32_t curFreq = gBlRegs[XIFB_BL_FREQ / 4];
    bool needFreq = false, needCtl = false;
    uint32_t useFreq = 0, useCtl = 0;
    if (!XifbWake::computeBlPwmWakeValues(curCtl, curFreq, gBlSavedCtl, gBlSavedFreq,
                                          &needFreq, &useFreq, &needCtl, &useCtl)) {
        IOLockUnlock(l);
        return false;
    }
    // Restore eDP PP_CONTROL (PANEL_POWER_ON | EDP_BLC_ENABLE) if cleared across S0ix.
    const uint32_t curPp = gBlRegs[XIFB_PP_CTL / 4];
    uint32_t newPp = 0;
    if (XifbWake::computePpControlWakeWrite(curPp, 0u, &newPp)) {
        gBlRegs[XIFB_PP_CTL / 4] = newPp;
        (void)gBlRegs[XIFB_PP_CTL / 4];
        if ((curPp & XifbWake::kPpPanelPowerOn) == 0u) {
            for (unsigned i = 0; i < 50u; ++i) {
                const uint32_t st = gBlRegs[XIFB_PP_STATUS / 4];
                if (st == 0xFFFFFFFFu || (st & XifbWake::kPpStatusOnBit)) break;
                IODelay(1000);
            }
        }
    }
    if (needFreq) {
        gBlRegs[XIFB_BL_FREQ / 4] = useFreq;
        (void)gBlRegs[XIFB_BL_FREQ / 4];
    }
    if (needCtl) {
        gBlRegs[XIFB_BL_CTL / 4] = useCtl;
        (void)gBlRegs[XIFB_BL_CTL / 4];
    }
    gBlRegs[XIFB_BL_DUTY / 4] = (uint32_t)((uint64_t)useFreq * (10 + (uint64_t)v * 990 / XIFB_BL_MAX) / 1000);
    (void)gBlRegs[XIFB_BL_DUTY / 4];
    gBlPendingWakePwm = 0;
    IOLockUnlock(l);
    return true;
}
static uint32_t xifbBlWish() { return gBlPendingWakePwm ? gBlPendingWakePwm : gBlLastNonZeroPwm ? gBlLastNonZeroPwm : (uint32_t)XIFB_BL_MAX; }   // after a wake
static void xifbBlHold()
{
    const int v = xifbBlGet();
    IOLock *l = xifbBlGetLock(); if (!l) return;
    IOLockLock(l);
    if (!gBlHold) { gBlHeld = v > 0 ? (uint32_t)v : 0; gBlHold = true; }
    IOLockUnlock(l);
}
static void xifbBlFree()
{
    IOLock *l = xifbBlGetLock(); if (!l) return;
    IOLockLock(l);
    const bool was = gBlHold; const uint32_t v = gBlHeld;
    gBlHold = false;
    IOLockUnlock(l);
    if (was) (void)xifbBlSet(v);
}
static void xifbBlDuty(bool on)      // while held: the PWM's level alone, its clock runs on
{
    IOLock *l = xifbBlGetLock(); if (!l) return;
    IOLockLock(l);
    if (const uint32_t f = xifbBlFreqLocked()) {
        gBlRegs[XIFB_BL_DUTY / 4] = on && gBlHeld ? (uint32_t)((uint64_t)f * (10 + (uint64_t)gBlHeld * 990 / XIFB_BL_MAX) / 1000) : 0u;
        (void)gBlRegs[XIFB_BL_DUTY / 4];
    }
    IOLockUnlock(l);
}
// </backlight>
struct LinkPlace { void *at; };
inline void *operator new(size_t, LinkPlace p) { return p.at; }

class XeGfxIntelFramebuffer : public IONDRVFramebuffer {
    OSDeclareDefaultStructors(XeGfxIntelFramebuffer)
    uint8_t fEdid[512]; int fEdidLen = 0; uint32_t fHz16 = 0;
    uint16_t fEdidMmW = 0, fEdidMmH = 0;
    uint64_t fExactPeriodNs = 0; uint32_t fVVis = 0, fVTot = 0;   // fVVis: the line where the vertical blank starts
    uint32_t fTiming[13] = {}; bool fHasTiming = false;
    IOMemoryMap *fConsoleMap = nullptr;
    void *fConsoleKva = nullptr;
    uint64_t fConsolePhys = 0, fConsoleSize = 0;
    uint32_t fConsoleWidth = 0, fConsoleHeight = 0, fConsolePitch = 0;
    volatile bool fConsoleStopping = false;
    bool setupConsoleScanout() {
        int off = 0;
        if (PE_parse_boot_argn("-xeintelfbnovram", &off, sizeof off))
            return false;
        PE_Video v; bzero(&v, sizeof v);
        if (IOService::getPlatform()->getConsoleInfo(&v) != kIOReturnSuccess ||
            !v.v_baseAddr || !v.v_width || !v.v_height || !v.v_rowBytes)
            return false;
        const uint64_t exactBytes = (uint64_t)v.v_rowBytes * (uint64_t)v.v_height;
        if (!exactBytes || (uint64_t)v.v_rowBytes < (uint64_t)v.v_width * 4ull)
            return false;
        const uint64_t mapBytes = (v.v_length >= exactBytes) ? (uint64_t)v.v_length : exactBytes;
        IODeviceMemory *cm = IODeviceMemory::withRange((IOPhysicalAddress)v.v_baseAddr, (IOPhysicalLength)mapBytes);
        if (!cm)
            return false;
        IOMemoryMap *mp = cm->map(kIOMapWriteCombineCache);
        cm->release();
        if (!mp || !mp->getVirtualAddress() || mp->getLength() < exactBytes) {
            OSSafeReleaseNULL(mp);
            return false;
        }
        fConsoleMap    = mp;
        fConsoleKva    = (void *)mp->getVirtualAddress();
        fConsolePhys   = (uint64_t)v.v_baseAddr;
        fConsoleSize   = exactBytes;
        fConsoleWidth  = (uint32_t)v.v_width;
        fConsoleHeight = (uint32_t)v.v_height;
        fConsolePitch  = (uint32_t)v.v_rowBytes;
        XIFBLOG("boot scanout mapped: %ux%u pitch %u (%llu B) at phys %#llx",
                fConsoleWidth, fConsoleHeight, fConsolePitch,
                (unsigned long long)fConsoleSize, (unsigned long long)fConsolePhys);
        return true;
    }
    bool isConsoleScanoutValid() const {
        return XifbScale::isConsoleScanoutReady(
            __atomic_load_n(&fConsoleStopping, __ATOMIC_ACQUIRE),
            fConsoleMap != nullptr, fConsoleKva != nullptr,
            fConsolePhys, fConsoleSize,
            fConsoleWidth, fConsoleHeight, fConsolePitch);
    }
    // <probe> synthetic mode ID (one past the largest ID the NDRV offered) and the native mode ID, computed once
    IODisplayModeID fProbeMode = 0, fNativeMode = 0; bool fProbeTried = false, fNativeTried = false;
    IODisplayModeID nativeMode() {
        if (fNativeTried) return fNativeMode ? fNativeMode : 100;
        fNativeTried = true;
        IOItemCount n = IONDRVFramebuffer::getDisplayModeCount();
        if (n) {
            IODisplayModeID *ids = (IODisplayModeID *)IOMalloc(sizeof(IODisplayModeID) * n);
            if (ids) {
                if (IONDRVFramebuffer::getDisplayModes(ids) == kIOReturnSuccess && ids[0])
                    fNativeMode = ids[0];
                IOFree(ids, sizeof(IODisplayModeID) * n);
            }
        }
        // A request before open (or an empty first list) must not cache the fallback.
        if (!fNativeMode) { fNativeTried = false; return 100; }
        return fNativeMode;
    }
    IODisplayModeID probeMode() {
        if (fProbeTried) return fProbeMode;
        fProbeTried = true;
        IOItemCount n = IONDRVFramebuffer::getDisplayModeCount();
        if (!n) return 0;
        IODisplayModeID *ids = (IODisplayModeID *)IOMalloc(sizeof(IODisplayModeID) * n);
        if (!ids) return 0;
        if (IONDRVFramebuffer::getDisplayModes(ids) == kIOReturnSuccess) {
            IODisplayModeID mx = 0;
            for (IOItemCount i = 0; i < n; i++) { if (i == 0) fNativeMode = ids[0]; if (ids[i] > mx) mx = ids[i]; }
            fNativeTried = true;
            fProbeMode = mx + 1;
            XIFBLOG("probe: native modes %u, first %d, synthetic mode %d (%ux%u)", (unsigned)n, (int)fNativeMode,
                    (int)fProbeMode, XIFB_PROBE_W, XIFB_PROBE_H);
        }
        IOFree(ids, sizeof(IODisplayModeID) * n);
        return fProbeMode;
    }
    IOMemoryMap *fMmio = nullptr; volatile uint32_t *fR = nullptr;
    IOBufferMemoryDescriptor *fCurMem = nullptr; IOMemoryMap *fCurMap = nullptr; uint32_t *fCurKva = nullptr;
    uint64_t fCurPte[XifbCursor::kTotalPages] = {};
    uint64_t fCurSavedPte[XifbCursor::kTotalPages] = {};
    IOLock *fCurImgLock = nullptr; IOSimpleLock *fCurLock = nullptr;
    bool fCurReady = false, fCurStopping = false, fCurQuiescing = false;
    bool fCurDdb = false, fCurOn = false, fCur256Active = false, fCurNeedRestore = false;
    bool fCurPteSaved = false, fCurDmaPinned = false;
    volatile bool fCurHold = false;      // PanelLink.inc: the plane stays off and nobody writes it
    uint32_t fCurModeCtl = 0, fCurAppliedCtl = 0, fCurDim = 0, fCurBaseGgtt = 0;
    int fCurArmedSlot = -1, fCurPrevArmedSlot = -1;
    uint8_t fCurFlushMode = 0; // 2 = clwb, 1 = clflushopt, 0 = clflush
    uint32_t rd(uint32_t o) const { return fR[o / 4]; }
    void wr(uint32_t o, uint32_t v) { fR[o / 4] = v; }
    bool mmioRawAlive() const { return fR != nullptr && rd(0x70008u) != 0xffffffffu; }
    bool mmioAlive() const { return fR != nullptr && !fPipeAPowerOff && !fCurHold && rd(0x70008u) != 0xffffffffu; }
    void markCurNeedRestore() {
        if (!fCurLock) return;
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        fCurNeedRestore = true;
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
    }
    bool waitFrameChecked() {
        if (!fR) return false;
        const uint32_t conf0 = rd(0x70008u);
        if (conf0 == 0xffffffffu) return false;
        if (!(conf0 & 0x80000000u)) return true; // pipe off: no frame counter advance expected
        const uint32_t a = rd(0x70040u);
        if (a == 0xffffffffu) return false;
        for (int i = 0; i < 60; i++) {
            const uint32_t c = rd(0x70040u);
            if (c == 0xffffffffu) return false;
            if (c != a) return true;
            IODelay(500);
        }
        return false;
    }
    // Wait up to 40 ms (sleepable thread context, outside fCurLock) for hardware cursor DMA to unlatch
    // CUR_SURFLIVE_A after writing CUR_CTL=0 + CUR_BASE=0. Returns false on BAR0 0xffffffff or timeout.
    bool curWaitDisabledQuiesced() {
        if (!fR) return false;
        for (unsigned i = 0; i < 40u; ++i) {
            const uint32_t tc   = rd(0x70008u);
            const uint32_t ctl  = rd(XIFB_CUR_CTL);
            const uint32_t live = rd(XIFB_CUR_SURFLIVE);
            if (tc == 0xffffffffu || ctl == 0xffffffffu || live == 0xffffffffu)
                return false;
            if (XifbCursor::isHardwareQuiesced(tc, ctl, live))
                return true;
            IOSleep(1);
        }
        return XifbCursor::isHardwareQuiesced(rd(0x70008u), rd(XIFB_CUR_CTL), rd(XIFB_CUR_SURFLIVE));
    }
    static uint8_t detectCacheFlushMode() {
        return XifbCache::mode();
    }
    // Drain CPU WB cache lines to LPDDR5x DRAM before Display Engine PAT=2 (UC) DMA reads them.
    void curFlushRange(const void *ptr, size_t bytes) const {
        XifbCache::flushRange(ptr, bytes, fCurFlushMode);
    }
    // Verify/program every GGTT PTE in [startPage, startPage + pageCount) inside [0xfffa0000, 0xfffdffff].
    // Returns false if BAR0 is unavailable (0xffffffff / ~0ull) so callers never arm CUR_BASE_A on stale PTEs.
    bool curPtes(uint32_t startPage, uint32_t pageCount) {
        if (!mmioAlive()) return false;
        if (startPage >= XifbCursor::kTotalPages || pageCount == 0u || pageCount > XifbCursor::kTotalPages - startPage)
            return false;
        volatile uint64_t *g = (volatile uint64_t *)((volatile uint8_t *)fR + XIFB_GSM) + (XIFB_CUR_GGTT >> 12);
        const uint32_t endPage = startPage + pageCount;
        bool chg = false;
        for (uint32_t i = startPage; i < endPage; i++) {
            const uint64_t cur = g[i];
            if (cur == ~0ull) return false;
            if (cur != fCurPte[i]) {
                fCurDmaPinned = true;
                g[i] = fCurPte[i];
                chg = true;
            }
        }
        if (chg) {
            (void)g[endPage - 1u]; // posting read before GGTT TLB flush
            if (!mmioAlive()) return false;
            wr(0x101008u, 1u);     // GFX_FLSH_CNTL_GEN6: display engine GGTT TLB invalidate
            (void)rd(0x101008u);
            wr(0xcee8u, 1u);       // GuC TLB invalidate (fire-and-forget, matches xeflip_core.h)
        }
        return mmioAlive();
    }
    // Restore boot-time GGTT PTEs for all 64 cursor pages during stop() after hardware cursor quiesce.
    // Returns true ONLY when every PTE readback matches fCurSavedPte[] with live BAR0.
    bool curRestorePtes() {
        if (!fCurPteSaved || !mmioRawAlive()) return false;
        volatile uint64_t *g = (volatile uint64_t *)((volatile uint8_t *)fR + XIFB_GSM) + (XIFB_CUR_GGTT >> 12);
        constexpr unsigned n = XifbCursor::kTotalPages;
        for (unsigned i = 0; i < n; i++) {
            if (g[i] == ~0ull) return false;
            if (g[i] != fCurSavedPte[i]) g[i] = fCurSavedPte[i];
        }
        (void)g[n - 1u];
        if (!mmioRawAlive()) return false;
        wr(0x101008u, 1u);
        (void)rd(0x101008u);
        wr(0xcee8u, 1u);
        for (unsigned i = 0; i < n; i++) {
            if (g[i] != fCurSavedPte[i]) return false;
        }
        return mmioRawAlive();
    }
    bool curSetup() {
        int off = 0;
        if (PE_parse_boot_argn("-xeintelfbnohwc", &off, sizeof off) || !fR || !fMmio || fMmio->getLength() < 0x1000000u)
            return false;
        if (!mmioRawAlive()) {
            XIFBLOG("hw cursor off: BAR0 not responding");
            return false;
        }
        const uint32_t curCtl = rd(XIFB_CUR_CTL);
        const uint32_t p1Surf = rd(XIFB_P1_SURF);
        const uint32_t p1Buf = rd(XIFB_P1_BUF);
        // The fixed cursor GGTT pages and last 32 DDB blocks are safe only with this GOP layout.
        if (curCtl || p1Surf != 0xff000000u || p1Buf != 0x07ff0000u) {
            XIFBLOG("hw cursor off: need idle cursor, GGTT ff000000 and DDB 0..2047 (cur %08x surf %08x buf %08x)", curCtl, p1Surf, p1Buf);
            return false;
        }
        volatile uint64_t *g = (volatile uint64_t *)((volatile uint8_t *)fR + XIFB_GSM) + (XIFB_CUR_GGTT >> 12);
        for (unsigned i = 0; i < XifbCursor::kTotalPages; i++) {
            const uint64_t saved = g[i];
            if (saved == ~0ull) {
                XIFBLOG("hw cursor off: GGTT PTE %u unreadable", i);
                return false;
            }
            fCurSavedPte[i] = saved;
        }
        fCurPteSaved = true;
        const size_t bytes = XifbCursor::kTotalBytes;
        fCurFlushMode = detectCacheFlushMode();
        fCurMem = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task, kIODirectionInOut, bytes, 0x7ffffff000ull);
        if (!fCurMem || fCurMem->prepare() != kIOReturnSuccess) {
            OSSafeReleaseNULL(fCurMem);
            XIFBLOG("hw cursor off: no memory");
            return false;
        }
        // Map WB (kIOMapDefaultCache) matching XNU physmap (zero PAT WC/WB alias) and drain via CLWB+SFENCE.
        fCurMap = fCurMem->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapDefaultCache);
        if (!fCurMap || fCurMap->getLength() < bytes || !fCurMap->getVirtualAddress()) {
            OSSafeReleaseNULL(fCurMap);
            fCurMem->complete(); OSSafeReleaseNULL(fCurMem);
            XIFBLOG("hw cursor off: no mapping");
            return false;
        }
        fCurKva = (uint32_t *)fCurMap->getVirtualAddress();
        for (unsigned i = 0; i < XifbCursor::kTotalPages; i++) {
            IOByteCount len = 0; addr64_t pa = fCurMem->getPhysicalSegment((IOByteCount)i * 4096, &len, kIOMemoryMapperNone);
            if (!pa || (pa & 0xfff)) {
                OSSafeReleaseNULL(fCurMap); fCurKva = nullptr;
                fCurMem->complete(); OSSafeReleaseNULL(fCurMem);
                XIFBLOG("hw cursor off: page %u at %llx", i, (unsigned long long)pa);
                return false;
            }
            fCurPte[i] = pa | 1 | (1ull << 53);
        }
        bzero(fCurKva, bytes);
        curFlushRange(fCurKva, bytes);
        fCurStage = (uint32_t *)IOMalloc(bytes);
        fCurRaw   = (uint32_t *)IOMalloc(bytes);
        fCurImgLock = IOLockAlloc();
        if (!fCurStage || !fCurRaw || !fCurImgLock) {
            if (fCurStage) { IOFree(fCurStage, bytes); fCurStage = nullptr; }
            if (fCurRaw)   { IOFree(fCurRaw,   bytes); fCurRaw   = nullptr; }
            if (fCurImgLock) { IOLockFree(fCurImgLock); fCurImgLock = nullptr; }
            OSSafeReleaseNULL(fCurMap); fCurKva = nullptr;
            fCurMem->complete(); OSSafeReleaseNULL(fCurMem);
            XIFBLOG("hw cursor off: no scratch/lock");
            return false;
        }
        if (!fCurLock) fCurLock = IOSimpleLockAlloc();
        if (!fCurLock) {
            IOFree(fCurStage, bytes); fCurStage = nullptr;
            IOFree(fCurRaw,   bytes); fCurRaw   = nullptr;
            IOLockFree(fCurImgLock);  fCurImgLock = nullptr;
            OSSafeReleaseNULL(fCurMap); fCurKva = nullptr;
            fCurMem->complete(); OSSafeReleaseNULL(fCurMem);
            XIFBLOG("hw cursor off: no spinlock");
            return false;
        }
        bzero(fCurStage, bytes);
        bzero(fCurRaw, bytes);
        fCurStageDirtyBytes = 0;
        fCurReady = true;
        XIFBLOG("hw cursor ready: quad-buf 64/128/256 ARGB at GGTT %08x (flush=%u)", XIFB_CUR_GGTT, (unsigned)fCurFlushMode);
        return true;
    }
    // the GOP gave plane 1 all 2048 DBUF blocks; the cursor takes the last 32 (i915's single-pipe cursor share)
    // Caller MUST hold fCurImgLock (thread context, interrupts enabled).
    bool curDdb() {
        if (!fCurLock) return false;
        {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            const bool already = fCurDdb;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            if (already) return true;
        }
        if (!mmioAlive()) return false;
        const uint32_t p1Surf = rd(XIFB_P1_SURF);
        if (p1Surf == 0xffffffffu) return false;
        wr(XIFB_P1_BUF, 0x07df0000u);
        wr(XIFB_P1_SURF, p1Surf);
        if (!waitFrameChecked() || !waitFrameChecked()) return false;
        if (!mmioAlive()) return false;
        wr(XIFB_CUR_BUF, 0x07ff07e0u);
        wr(XIFB_CUR_WM0, (1u << 31) | (3u << 14) | 8u);
        wr(XIFB_CUR_SAGV, (1u << 31) | (6u << 14) | 16u);
        wr(XIFB_CUR_FBC_CTL, 0u);
        if (rd(XIFB_CUR_BUF) != 0x07ff07e0u) return false;
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        fCurDdb = true;
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        return true;
    }
    // <xeflip-plane-hook> XeGfxAccel polls PLANE_SURF_1_A to detect flips, while curRegsLocked writes CUR_BASE_A directly.
    // Nothing here touches PLANE_SURF_1_A except curDdb() once at setup (which leaves CUR_BASE off until after waitFrame).
    // Caller MUST hold fCurLock (interrupts disabled).
    bool curRegsLocked(SInt32 x, SInt32 y, bool on, bool forceCtl = false, bool allowPowerOff = false) {
        if (!fR || (!allowPowerOff && (fPipeAPowerOff || fCurHold)) || rd(0x70008u) == 0xffffffffu) {
            fCurNeedRestore = true;
            return false;
        }
        uint32_t sw = 0, sh = 0;
        const bool hasScaled = fHasTiming && fTiming[2] && fTiming[6] && fModeState.getActiveScaledDims(&sw, &sh);
        int32_t hwX = x, hwY = y;
        if (hasScaled)
            XifbCursor::computeScaledPos(x, y, fCurHotX, fCurHotY, sw, sh, fTiming[2], fTiming[6], &hwX, &hwY, fCurImgW, fCurImgH);
        const XifbCursor::RegCommit c = XifbCursor::buildRegCommit(
            on, fCurModeCtl, fCurBaseGgtt, hwX, hwY, fCurOn, fCurAppliedCtl, forceCtl);
        // Match i915 intel_cursor.c: CUR_FBC_CTL -> CUR_CTL -> CUR_POS -> CUR_BASE (arms all).
        if (c.writeFbc) wr(XIFB_CUR_FBC_CTL, c.fbcCtl);
        if (c.writeCtl) wr(XIFB_CUR_CTL, c.ctl);
        wr(XIFB_CUR_POS, c.pos);
        wr(XIFB_CUR_BASE, c.base);
        fCurOn = (c.ctl != 0u);
        fCurAppliedCtl = c.ctl;
        if (on && fCurOn)
            fCurNeedRestore = false;
        return true;
    }
    SInt32 fCurX = 0, fCurY = 0; uint16_t fCurHotX = 0, fCurHotY = 0;
    uint32_t *fCurStage = nullptr, *fCurRaw = nullptr;
    size_t fCurStageDirtyBytes = 0;
    unsigned fCurRawW = 0, fCurRawH = 0;
    uint32_t fCurImgW = 0, fCurImgH = 0;
    bool fCurVis = false, fCurImg = false;
    // Upload fCurRaw into an inactive quad-buffer slot, flush WB cache lines with CLWB+SFENCE,
    // verify GGTT PTEs, and atomically arm CUR_BASE_A under a ~100 ns fCurLock critical section.
    // Caller MUST hold fCurImgLock (thread context, interrupts enabled).
    void xifbUploadAndArm(bool updateHotSpot, uint16_t newHotX, uint16_t newHotY) {
        if (!fCurKva || !fCurRaw || !fCurRawW || !fCurRawH || !fCurLock) return;
        uint32_t sw = 0, sh = 0;
        bool hasScaled = false;
        int armedSlot = -1, prevArmedSlot = -1;
        bool was256 = false, curOn = false;
        {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            if (!fCurReady || fCurStopping) { IOSimpleLockUnlockEnableInterrupt(fCurLock, is); return; }
            hasScaled = fHasTiming && fTiming[2] && fTiming[6] && fModeState.getActiveScaledDims(&sw, &sh);
            armedSlot = fCurArmedSlot;
            prevArmedSlot = fCurPrevArmedSlot;
            was256 = fCur256Active;
            curOn = fCurOn;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        }
        if (!mmioAlive()) {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            if (updateHotSpot) { fCurHotX = newHotX; fCurHotY = newHotY; }
            fCurImgW = fCurRawW; fCurImgH = fCurRawH;
            fCurImg = true;
            fCurNeedRestore = true;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            return;
        }
        uint32_t live = rd(XIFB_CUR_SURFLIVE);
        if (live == 0xffffffffu) {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            if (updateHotSpot) { fCurHotX = newHotX; fCurHotY = newHotY; }
            fCurImgW = fCurRawW; fCurImgH = fCurRawH;
            fCurImg = true;
            fCurNeedRestore = true;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            return;
        }
        uint32_t dw = fCurRawW, dh = fCurRawH;
        if (hasScaled)
            XifbCursor::computeScaledDims(fCurRawW, fCurRawH, sw, sh, fTiming[2], fTiming[6], &dw, &dh);
        const XifbCursor::ModeSpec mode = XifbCursor::selectMode(dw, dh);
        const XifbCursor::SlotPlan plan = XifbCursor::pickSlot(mode, live, armedSlot, prevArmedSlot, was256, curOn);
        bool quiescedActive = false;
        if (plan.needDisableQuiesce) {
            bool disOk = false;
            {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                if (!fCurReady || fCurStopping) { IOSimpleLockUnlockEnableInterrupt(fCurLock, is); return; }
                fCurQuiescing = true;
                quiescedActive = true;
                disOk = curRegsLocked(fCurX, fCurY, false, true);
                if (disOk) (void)rd(XIFB_CUR_BASE);
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            }
            if (!disOk || !curWaitDisabledQuiesced()) {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                fCurQuiescing = false;
                if (updateHotSpot) { fCurHotX = newHotX; fCurHotY = newHotY; }
                fCurImgW = fCurRawW; fCurImgH = fCurRawH;
                fCurImg = true;
                fCurNeedRestore = true;
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
                return;
            }
            live = rd(XIFB_CUR_SURFLIVE);
            if (live == 0xffffffffu) {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                fCurQuiescing = false;
                if (updateHotSpot) { fCurHotX = newHotX; fCurHotY = newHotY; }
                fCurImgW = fCurRawW; fCurImgH = fCurRawH;
                fCurImg = true;
                fCurNeedRestore = true;
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
                return;
            }
        }
        uint32_t *slotKva = fCurKva + (plan.offsetBytes / 4u);
        const uint32_t dim = mode.dim;
        XifbCursor::resampleCursorPlane(
            fCurRaw, XIFB_CUR_DIM, fCurRawW, fCurRawH,
            hasScaled ? sw : 0u, hasScaled ? sh : 0u,
            hasScaled ? fTiming[2] : 0u, hasScaled ? fTiming[6] : 0u,
            slotKva, dim);
        curFlushRange(slotKva, mode.bytes);
        if (!curPtes(plan.startPage, plan.pageCount)) {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            if (quiescedActive) fCurQuiescing = false;
            if (updateHotSpot) { fCurHotX = newHotX; fCurHotY = newHotY; }
            fCurImgW = fCurRawW; fCurImgH = fCurRawH;
            fCurImg = true;
            fCurNeedRestore = true;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            return;
        }
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        if (quiescedActive) fCurQuiescing = false;
        if (fCurReady && !fCurStopping) {
            if (updateHotSpot) { fCurHotX = newHotX; fCurHotY = newHotY; }
            fCurImgW = fCurRawW; fCurImgH = fCurRawH;
            fCurImg = true;
            fCurDim = dim;
            fCurModeCtl = mode.ctl;
            fCurBaseGgtt = plan.ggttAddr;
            if (mode.quadBuffered) {
                fCurPrevArmedSlot = fCurArmedSlot;
                fCurArmedSlot = (int)plan.slot;
                if (plan.needDisableQuiesce || XifbCursor::slotOfGgtt(live) != 0)
                    fCur256Active = false;
            } else {
                fCurPrevArmedSlot = -1;
                fCurArmedSlot = 0;
                fCur256Active = true;
            }
            if (fCurDdb) {
                if (curRegsLocked(fCurX, fCurY, fCurVis, true))
                    fCurNeedRestore = false;
                else
                    fCurNeedRestore = true;
            }
        }
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
    }
    // <scaler> Keep kIOFBScalerInfoKey alive even after IONDRVFramebuffer::setInfoProperties() deletes it,
    // and serve CoreDisplay's programmable scaled modes (0x80001000+idx, up to 4096x4096). Hardware Pipe A stays
    // locked at native 2560x1600@90Hz while NVMTLDriver scales via VK_FILTER_LINEAR into a 2560x1600 companion IOSurface.
    static constexpr uint32_t XIFB_MAX_SCALED_W = XifbScale::kMaxScaledW;
    static constexpr uint32_t XIFB_MAX_SCALED_H = XifbScale::kMaxScaledH;
    static constexpr unsigned XIFB_MAX_SCALED_MODES = XifbScale::kMaxScaledModes;
    IOLock *fModeLock = nullptr;
    XifbScale::ModeTableState fModeState = {};
    bool queryScaledDimsLocked(IODisplayModeID mode, uint32_t *wOut, uint32_t *hOut) const {
        if (!fCurLock)
            return fModeState.queryScaledDims((int32_t)mode, wOut, hOut);
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        const bool ok = fModeState.queryScaledDims((int32_t)mode, wOut, hOut);
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        return ok;
    }
    bool lookupEnumeratedScaledDimsLocked(IODisplayModeID mode, uint32_t *wOut, uint32_t *hOut) const {
        if (!fCurLock)
            return fModeState.lookupEnumerated((int32_t)mode, wOut, hOut);
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        const bool ok = fModeState.lookupEnumerated((int32_t)mode, wOut, hOut);
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        return ok;
    }
    // Always synchronize fModeState.commitMode under fCurLock even when HWC is off (fCurImgLock == nullptr);
    // fCurImgLock wraps only hardware-cursor staging/upload (strict fModeLock -> fCurImgLock -> fCurLock order).
    void commitModeAndSyncCursor(IODisplayModeID mode, IOIndex depth,
                                 bool isScaled, uint32_t sw, uint32_t sh, uint8_t rate = 0) {
        if (fCurImgLock)
            IOLockLock(fCurImgLock);
        bool hasImg = false;
        if (fCurLock) {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            fModeState.commitMode((int32_t)mode, (int32_t)depth, isScaled, sw, sh, rate);
            hasImg = (fCurImgLock != nullptr) && fCurReady && !fCurStopping && fCurImg;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        } else {
            fModeState.commitMode((int32_t)mode, (int32_t)depth, isScaled, sw, sh, rate);
        }
        if (fCurImgLock) {
            if (hasImg && fCurRawW && fCurRawH && curDdb())
                xifbUploadAndArm(false, 0, 0);
            IOLockUnlock(fCurImgLock);
        }
    }
    VDDetailedTimingRec fLastDt; bool fHasLastDt = false;
    VDScalerRec fLastScaler; bool fHasLastScaler = false;
    void xifbPublishScalerInfo() {
        IODisplayScalerInformation sci; bzero(&sci, sizeof sci);
        // Match AppleIntelICLLPGraphicsFramebuffer (0x0e = UpSample | DownSample | Interlaced; no StretchOnly bit 0).
        sci.scalerFeatures = XifbScale::kScalerFeatures;
        sci.maxHorizontalPixels = XIFB_MAX_SCALED_W;
        sci.maxVerticalPixels   = XIFB_MAX_SCALED_H;
        if (OSData *sd = OSData::withBytes(&sci, sizeof sci)) {
            setProperty(kIOFBScalerInfoKey, sd); sd->release();
        }
    }
    void xifbFillNativeDt(VDDetailedTimingRec *dt, IODisplayModeID modeID) {
        if (!dt) return;
        const IODisplayModeID nat = nativeMode();
        uint32_t ft[13]; timingFor(modeID, ft);
        dt->csTimingSize = sizeof(VDDetailedTimingRec);
        dt->csDisplayModeID = modeID;
        dt->csDisplayModeState = kDMSModeReady;
        dt->csDisplayModeAlias = nat ? nat : modeID;
        dt->csPixelClock = dt->csMinPixelClock = dt->csMaxPixelClock = ft[1];
        dt->csHorizontalActive = ft[2];
        dt->csHorizontalBlanking = ft[5] - ft[2];
        dt->csHorizontalSyncOffset = ft[3] - ft[2];
        dt->csHorizontalSyncPulseWidth = ft[4] - ft[3];
        dt->csVerticalActive = ft[6];
        dt->csVerticalBlanking = ft[9] - ft[6];
        dt->csVerticalSyncOffset = ft[7] - ft[6];
        dt->csVerticalSyncPulseWidth = ft[8] - ft[7];
        dt->csHorizontalSyncConfig = ft[11] ? 1 : 0;
        dt->csVerticalSyncConfig = ft[12] ? 1 : 0;
        dt->csNumLinks = 1;
    }
    IOReturn doDriverIO(UInt32 commandID, void *contents, UInt32 commandCode, UInt32 commandKind) override {
        if (contents && (commandCode == kIONDRVStatusCommand || commandCode == kIONDRVControlCommand)) {
            const uint16_t csCode = *(const uint16_t *)((const uint8_t *)contents + 0x1a);
            void *csParam = *(void *const *)((const uint8_t *)contents + 0x20);
            if (commandCode == kIONDRVStatusCommand && csParam) {
                if (csCode == cscGetScalerInfo) {
                    VDScalerInfoRec *si = (VDScalerInfoRec *)csParam;
                    if (si->csScalerInfoSize >= sizeof(VDScalerInfoRec)) {
                        bzero(si, sizeof(VDScalerInfoRec));
                        si->csScalerInfoSize = sizeof(VDScalerInfoRec);
                        si->csScalerFeatures = XifbScale::kScalerFeatures;
                        si->csMaxHorizontalPixels = XIFB_MAX_SCALED_W;
                        si->csMaxVerticalPixels   = XIFB_MAX_SCALED_H;
                        return kIOReturnSuccess;
                    }
                } else if (csCode == cscGetModeTiming) {
                    VDTimingInfoRec *ti = (VDTimingInfoRec *)csParam;
                    if (XifbScale::isProgrammableModeId((int32_t)ti->csTimingMode) || isExtraRate((int32_t)ti->csTimingMode)) {
                        IODisplayModeID orig = ti->csTimingMode;
                        ti->csTimingMode = nativeMode();
                        IOReturn r = IONDRVFramebuffer::doDriverIO(commandID, contents, commandCode, commandKind);
                        ti->csTimingMode = orig;
                        return r;
                    }
                } else if (csCode == cscGetVideoParameters) {
                    VDVideoParametersInfoRec *vp = (VDVideoParametersInfoRec *)csParam;
                    if (XifbScale::isProgrammableModeId((int32_t)vp->csDisplayModeID) || isExtraRate((int32_t)vp->csDisplayModeID)) {
                        IODisplayModeID orig = vp->csDisplayModeID;
                        vp->csDisplayModeID = nativeMode();
                        IOReturn r = IONDRVFramebuffer::doDriverIO(commandID, contents, commandCode, commandKind);
                        vp->csDisplayModeID = orig;
                        return r;
                    }
                }
            } else if (commandCode == kIONDRVControlCommand && csParam) {
                if (csCode == cscSwitchMode) {
                    VDSwitchInfoRec *sw = (VDSwitchInfoRec *)csParam;
                    if (XifbScale::isProgrammableModeId((int32_t)sw->csData) || isExtraRate((int32_t)sw->csData)) {
                        IODisplayModeID orig = sw->csData;
                        sw->csData = nativeMode();
                        IOReturn r = IONDRVFramebuffer::doDriverIO(commandID, contents, commandCode, commandKind);
                        sw->csData = orig;
                        return r;
                    }
                }
            }
        }
        IOReturn r = IONDRVFramebuffer::doDriverIO(commandID, contents, commandCode, commandKind);
        if (r != kIOReturnSuccess && contents && fHasTiming &&
            (commandCode == kIONDRVStatusCommand || commandCode == kIONDRVControlCommand)) {
            const uint16_t csCode = *(const uint16_t *)((const uint8_t *)contents + 0x1a);
            void *csParam = *(void *const *)((const uint8_t *)contents + 0x20);
            if (csParam) {
                if (commandCode == kIONDRVControlCommand) {
                    if (csCode == cscSetDetailedTiming) {
                        VDDetailedTimingRec *dt = (VDDetailedTimingRec *)csParam;
                        if (dt->csTimingSize >= sizeof(VDDetailedTimingRec) &&
                            dt->csHorizontalActive == fTiming[2] && dt->csVerticalActive == fTiming[6] &&
                            XifbScale::isValidScaledDims(dt->csHorizontalActive, dt->csVerticalActive,
                                                         XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H)) {
                            bcopy(dt, &fLastDt, sizeof(VDDetailedTimingRec));
                            fLastDt.csDisplayModeState = kDMSModeReady;
                            fLastDt.csDisplayModeAlias = nativeMode();
                            fHasLastDt = true;
                            bcopy(&fLastDt, dt, sizeof(VDDetailedTimingRec));
                            return kIOReturnSuccess;
                        }
                    } else if (csCode == cscSetScaler) {
                        VDScalerRec *sc = (VDScalerRec *)csParam;
                        if (sc->csScalerSize >= sizeof(VDScalerRec) &&
                            XifbScale::isValidScaledDims(sc->csHorizontalPixels, sc->csVerticalPixels,
                                                         XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H)) {
                            bcopy(sc, &fLastScaler, sizeof(VDScalerRec));
                            fHasLastScaler = true;
                            return kIOReturnSuccess;
                        }
                    }
                } else if (commandCode == kIONDRVStatusCommand) {
                    if (csCode == cscGetDetailedTiming) {
                        VDDetailedTimingRec *dt = (VDDetailedTimingRec *)csParam;
                        if (dt->csTimingSize >= sizeof(VDDetailedTimingRec)) {
                            IODisplayModeID req = dt->csDisplayModeID;
                            if (fHasLastDt) bcopy(&fLastDt, dt, sizeof(VDDetailedTimingRec));
                            else { bzero(dt, sizeof(*dt)); xifbFillNativeDt(dt, req); }
                            dt->csDisplayModeID = req;
                            dt->csDisplayModeState = kDMSModeReady;
                            dt->csDisplayModeAlias = nativeMode();
                            return kIOReturnSuccess;
                        }
                    } else if (csCode == cscGetScaler) {
                        VDScalerRec *sc = (VDScalerRec *)csParam;
                        if (sc->csScalerSize >= sizeof(VDScalerRec)) {
                            if (fHasLastScaler) {
                                bcopy(&fLastScaler, sc, sizeof(VDScalerRec));
                            } else {
                                bzero(sc, sizeof(*sc));
                                sc->csScalerSize = sizeof(VDScalerRec);
                                sc->csHorizontalPixels = fTiming[2];
                                sc->csVerticalPixels = fTiming[6];
                            }
                            return kIOReturnSuccess;
                        }
                    }
                }
            }
        }
        if (fHasTiming && !getProperty(kIOFBScalerInfoKey))
            xifbPublishScalerInfo();
        return r;
    }
    IOReturn enableController() override {
        IOReturn r = IONDRVFramebuffer::enableController();
        if (r == kIOReturnSuccess) {
            (void)nativeMode();
            panelOfferRates();
            xifbPublishScalerInfo();
        }
        return r;
    }
    volatile UInt32 fTrialStarted = 0;
    HdmiB::HdmiManager *fHdmiMgr = nullptr;
    IOLock *fGmbusLock = nullptr; // Shared with the manager after the boot EDID probe.
public:
    void stop(IOService *provider) override {
        __atomic_store_n(&fConsoleStopping, true, __ATOMIC_RELEASE);
        panelStop();
        stopPipeAVbl();
        if (fCurImgLock && fCurLock) {
            IOLockLock(fCurImgLock);
            bool disableIssued = false;
            {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                fCurStopping = true;
                fCurReady = false;
                fCurImg = false;
                const bool needDisable = fCurDdb || fCurOn || fCurDmaPinned;
                if (needDisable && mmioRawAlive()) {
                    disableIssued = curRegsLocked(0, 0, false, true, true);
                    if (disableIssued) (void)rd(XIFB_CUR_BASE);
                }
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            }
            if (fCurDmaPinned) {
                bool quiesced = disableIssued && curWaitDisabledQuiesced();
                if (quiesced) {
                    const uint32_t tc = rd(0x70008u);
                    if (tc == 0xffffffffu) quiesced = false;
                    else if (tc & 0x80000000u) quiesced = waitFrameChecked();
                }
                if (quiesced && curRestorePtes()) {
                    fCurDmaPinned = false;
                } else {
                    XIFBLOG("hw cursor stop: quarantining cursor DMA pages (quiesced=%u)", (unsigned)quiesced);
                }
            }
            IOLockUnlock(fCurImgLock);
        }
        if (IOLock *bl = xifbBlGetLock()) {
            IOLockLock(bl);
            if (gBlRegs == fR) gBlRegs = nullptr;
            IOLockUnlock(bl);
        } else if (gBlRegs == fR) {
            gBlRegs = nullptr;
        }
        if (fHdmiMgr) {
            if (fHdmiMgr->shutdown()) {
                IOFree(fHdmiMgr, sizeof(HdmiB::HdmiManager));
                fHdmiMgr = nullptr;
                gRegs = nullptr;
            }
        }
        IONDRVFramebuffer::stop(provider);
    }
    void free() override {
        const size_t bytes = XifbCursor::kTotalBytes;
        if (fCurStage)   { IOFree(fCurStage, bytes); fCurStage = nullptr; }
        if (fCurRaw)     { IOFree(fCurRaw,   bytes); fCurRaw   = nullptr; }
        if (fCurImgLock) { IOLockFree(fCurImgLock); fCurImgLock = nullptr; }
        // Only release DMA cursor pages once stop() has verified HW unlatch + GGTT PTE restoration;
        // otherwise quarantine fCurMap/fCurMem (same pattern as HdmiB::DoubleSurface) to prevent DMA UAF.
        if (!fCurDmaPinned) {
            OSSafeReleaseNULL(fCurMap);
            fCurKva = nullptr;
            if (fCurMem) { fCurMem->complete(); OSSafeReleaseNULL(fCurMem); }
        }
        if (fVblCall) {
            if (thread_call_free(fVblCall)) fVblCall = nullptr;
        }
        linkFree();
        if (fCurLock)      { IOSimpleLockFree(fCurLock); fCurLock = nullptr; }
        if (fModeLock)     { IOLockFree(fModeLock);      fModeLock = nullptr; }
        if (fVblLock)      { IOLockFree(fVblLock);      fVblLock = nullptr; }
        if (fVblSleepLock) { IOLockFree(fVblSleepLock); fVblSleepLock = nullptr; }
        fConsoleKva = nullptr;
        OSSafeReleaseNULL(fConsoleMap);
        if (!fHdmiMgr && fGmbusLock) { IOLockFree(fGmbusLock); fGmbusLock = nullptr; }
        if (!fCurDmaPinned && !fHdmiMgr) {
            if (IOLock *bl = xifbBlGetLock()) {
                IOLockLock(bl);
                if (gBlRegs == fR) gBlRegs = nullptr;
                IOLockUnlock(bl);
            } else if (gBlRegs == fR) {
                gBlRegs = nullptr;
            }
            fR = nullptr;
            OSSafeReleaseNULL(fMmio);
        }
        IONDRVFramebuffer::free();
    }
    IOReturn callPlatformFunction(const OSSymbol *fn, bool wait, void *a, void *b, void *c, void *d) override {
        if (fn && fn->isEqualTo(NVRM_VRAM_FN_SCANOUT)) {
            NVRMVramRequest *r = static_cast<NVRMVramRequest *>(a);
            if (!r || r->version != NVRM_VRAM_ABI_VERSION)
                return kIOReturnBadArgument;
            if (r->flags != 0u)
                return kIOReturnUnsupported;
            if (!isConsoleScanoutValid())
                return kIOReturnNotReady;
            r->kva              = fConsoleKva;
            r->phys             = fConsolePhys;
            r->size             = fConsoleSize;
            r->actualSize       = fConsoleSize;
            r->width            = fConsoleWidth;
            r->height           = fConsoleHeight;
            r->pitch            = fConsolePitch;
            r->handle           = nullptr;
            r->mappedTotal      = fConsoleSize;
            r->allocationCookie = 0ull;
            return kIOReturnSuccess;
        }
        if (!fn || (!fn->isEqualTo("XIFBHDMIInit") && !fn->isEqualTo("XIFBTestReserved1080")))
            return IONDRVFramebuffer::callPlatformFunction(fn, wait, a, b, c, d);
        IOService *gpu = static_cast<IOService *>(a);
        if (!gpu || gpu != getProvider() || !fR || !fMmio || fMmio->getLength() < 0x1000000u)
            return kIOReturnNotReady;
        if (getProperty("XIFBHDMIRequested") != kOSBooleanTrue)
            return kIOReturnNotReady;
        // Require confirmed 64 MiB GGTT reservation from XeGfx 0.0.53 Stage 7 before binding PTEs.
        OSObject *gProp = gpu->copyProperty("XIFBHDMIGGTTSize");
        OSNumber *gNum = OSDynamicCast(OSNumber, gProp);
        const uint64_t gSize = gNum ? gNum->unsigned64BitValue() : 0ull;
        OSSafeReleaseNULL(gProp);
        if (gSize < HdmiB::kExternalTotalBytes)
            return kIOReturnNotReady;
        // The HDMI head takes slot 1 of the controller. Without the panel in slot 0 IOGraphics stops at the empty slot and
        // never carries out the head's power changes: a panic after 45 s.
        if (!getProperty("IOFBDependentIndex"))
            return kIOReturnNotReady;
        if (!OSCompareAndSwap(0, 1, &fTrialStarted))
            return kIOReturnNotReady;
        gRegs = fR;
        HdmiB::HdmiManager *mgr = (HdmiB::HdmiManager *)IOMalloc(sizeof(HdmiB::HdmiManager));
        if (!mgr) {
            gRegs = nullptr;
            OSCompareAndSwap(1, 0, &fTrialStarted);
            return kIOReturnNoMemory;
        }
        bzero(mgr, sizeof(*mgr));
        mgr->initDefaults();
        if (!fGmbusLock) fGmbusLock = IOLockAlloc();
        if (!mgr->startManager(this, gpu, fGmbusLock)) {
            if (!mgr->threadRunning && !mgr->quarantined && !mgr->surface.pinned) {
                IOFree(mgr, sizeof(HdmiB::HdmiManager));
                gRegs = nullptr;
                OSCompareAndSwap(1, 0, &fTrialStarted);
            } else {
                fHdmiMgr = mgr;
            }
            setProperty("XIFBHDMIExit", 1ull, 32);
            return kIOReturnError;
        }
        fHdmiMgr = mgr;
        OSCompareAndSwap(1, 2, &fTrialStarted);
        return kIOReturnSuccess;
    }

    IOReturn getAttribute(IOSelect attr, uintptr_t *value) override {
        if (attr == kIOHardwareCursorAttribute) {
            bool ready = false;
            if (fCurLock) {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                ready = fCurReady && !fCurStopping;
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            }
            if (value) *value = ready;
            return kIOReturnSuccess;
        }
        return IONDRVFramebuffer::getAttribute(attr, value);
    }
    IOReturn declineCursor(IOReturn error) {
        // A software fallback must not leave the previous hardware image visible.
        if (fCurLock) {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            fCurImg = false;
            if (!fCurStopping && fCurDdb)
                (void)curRegsLocked(fCurX, fCurY, false, true);
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        }
        return error;
    }
    IOReturn setCursorImage(void *img) override {
        if (!fCurImgLock || !fCurLock) return IONDRVFramebuffer::setCursorImage(img);
        IOLockLock(fCurImgLock);
        bool ready = false, needRestore = false;
        {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            ready = fCurReady && !fCurStopping;
            needRestore = fCurNeedRestore;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        }
        if (!ready || !fCurStage || !fCurRaw || !fCurKva) {
            IOLockUnlock(fCurImgLock);
            return IONDRVFramebuffer::setCursorImage(img);
        }
        if (fCurStageDirtyBytes) {
            bzero(fCurStage, fCurStageDirtyBytes);
            fCurStageDirtyBytes = 0;
        }
        IOHardwareCursorDescriptor d; bzero(&d, sizeof d);
        d.majorVersion = kHardwareCursorDescriptorMajorVersion; d.minorVersion = kHardwareCursorDescriptorMinorVersion;
        d.width = XIFB_CUR_DIM; d.height = XIFB_CUR_DIM; d.bitDepth = 32; d.supportedSpecialEncodings = kTransparentEncodedPixel;
        IOHardwareCursorInfo ci; bzero(&ci, sizeof ci);
        ci.majorVersion = kHardwareCursorInfoMajorVersion; ci.minorVersion = kHardwareCursorInfoMinorVersion;
        ci.hardwareCursorData = (UInt8 *)fCurStage;
        bool ok = convertCursorImage(img, &d, &ci) && ci.cursorWidth && ci.cursorHeight &&
                  ci.cursorWidth <= XIFB_CUR_DIM && ci.cursorHeight <= XIFB_CUR_DIM;
        static unsigned n; if (++n <= 4) XIFBLOG("hw cursor image %u: %s %ux%u", n, ok ? "ok" : "declined", (unsigned)ci.cursorWidth, (unsigned)ci.cursorHeight);
        if (!ok) {
            fCurStageDirtyBytes = XifbCursor::kTotalBytes;
            declineCursor(kIOReturnUnsupported);
            IOLockUnlock(fCurImgLock);
            return kIOReturnUnsupported;
        }
        const unsigned cw = (unsigned)ci.cursorWidth, ch = (unsigned)ci.cursorHeight;
        fCurStageDirtyBytes = (size_t)cw * (size_t)ch * 4u;
        // IOFramebuffer::convertCursorImage (0x14cf9541) delivers straight ARGB; strip A==0 RGB noise into fCurRaw,
        // and let xifbUploadAndArm perform 1:1 or 16.8 2x2 bilinear resampling + premultiplication into slotKva.
        for (unsigned y = 0; y < ch; y++) {
            const uint32_t *srow = fCurStage + (size_t)y * cw;
            uint32_t *drow = fCurRaw + (size_t)y * XIFB_CUR_DIM;
            for (unsigned x = 0; x < cw; x++)
                drow[x] = XifbCursor::cleanStraightArgb(srow[x]);
        }
        fCurRawW = cw; fCurRawH = ch;
        if (needRestore && mmioAlive()) {
            if (rd(XIFB_P1_BUF) != 0x07df0000u || rd(XIFB_CUR_BUF) != 0x07ff07e0u) {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                fCurDdb = false;
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            }
        }
        if (!curDdb()) {   // once: waits two frames, so here (thread context) and not under fCurLock
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            fCurHotX = ci.cursorHotSpotX; fCurHotY = ci.cursorHotSpotY;
            fCurImgW = cw; fCurImgH = ch;
            fCurImg = true;
            fCurNeedRestore = true;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            IOLockUnlock(fCurImgLock);
            return kIOReturnSuccess;
        }
        xifbUploadAndArm(true, ci.cursorHotSpotX, ci.cursorHotSpotY);
        IOLockUnlock(fCurImgLock);
        return kIOReturnSuccess;
    }
    IOReturn setCursorState(SInt32 x, SInt32 y, bool visible) override {
        if (!fCurLock) return IONDRVFramebuffer::setCursorState(x, y, visible);
        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
        if (!fCurReady || fCurStopping) {
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            return IONDRVFramebuffer::setCursorState(x, y, visible);
        }
        const bool same = (fCurX == x && fCurY == y && fCurVis == visible);
        fCurX = x; fCurY = y; fCurVis = visible;
        if (fCurDdb && !fCurQuiescing && (!same || (visible && fCurImg && fCurNeedRestore)))
            (void)curRegsLocked(x, y, visible && fCurImg, fCurNeedRestore);
        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        static unsigned n; if (++n <= 3) XIFBLOG("hw cursor state %u: %d,%d %s", n, (int)x, (int)y, visible ? "shown" : "hidden");
        return kIOReturnSuccess;
    }
    IOService *probe(IOService *provider, SInt32 *score) override {
        int off = 0;
        const bool argOff = PE_parse_boot_argn("-xeintelfboff", &off, sizeof off); // first: it leaves the guard count alone
        if (argOff || xifbGuardTripped()) {
            // IONDRVFramebuffer matches next and needs the console range too: without it WindowServer aborts in a loop
            bool vram = OSDynamicCast(IOPCIDevice, provider) && xifbAddConsoleRange(provider);
            XIFBLOG("%s: declining this boot, boot vram %s", argOff ? "off by boot-arg" : "boot guard tripped (two starts without WindowServer)", vram ? "ok" : "MISSING");
            return nullptr;
        }
        return IONDRVFramebuffer::probe(provider, score);
    }
    bool start(IOService *provider) override {
        xifbGuardCount();
        // System Profiler names the GPU from the PCI device's "model"; without it About This Mac shows a bare "Display"
        if (!provider->getProperty("model")) {
            IOPCIDevice *pci = OSDynamicCast(IOPCIDevice, provider);
            const char *model = xifbModelName(pci ? pci->configRead16(kIOPCIConfigDeviceID) : 0);
            if (OSData *m = OSData::withBytes(model, (unsigned)strlen(model) + 1)) { provider->setProperty("model", m); m->release(); }
        }
        // System Profiler shows VRAM,totalMB of an Intel PCI device as "VRAM (Dynamic, Max)", else the 15 MB GOP
        // framebuffer. Same size ANV gives its heap: 3/4 of RAM above 4 GB, half below. xeintelfbvram=<MB> overrides.
        if (!provider->getProperty("VRAM,totalMB")) {
            uint32_t mb = 0;
            if (!PE_parse_boot_argn("xeintelfbvram", &mb, sizeof mb)) {
                uint64_t ram = 0; size_t len = sizeof ram;
                if (!sysctlbyname("hw.memsize", &ram, &len, nullptr, 0) && ram)
                    mb = (uint32_t)((ram <= (4ull << 30) ? ram / 2 : ram / 4 * 3) >> 20);
            }
            if (mb) { provider->setProperty("VRAM,totalMB", (unsigned long long)mb, 32); XIFBLOG("VRAM,totalMB %u", mb); }
        }
        // the guard is for boots that hang: still running 120 s after start clears it. IOGraphics keeps the
        // WindowServer-active attribute and WindowServer's connection skips newUserClient here (N-282 to N-284)
        static thread_call_t tc;
        if (!tc) tc = thread_call_allocate([](thread_call_param_t, thread_call_param_t) { xifbGuardClear(); }, nullptr);
        if (tc) { uint64_t dl; clock_interval_to_deadline(120, kSecondScale, &dl); thread_call_enter_delayed(tc, dl); }
        if (IOPCIDevice *pci = OSDynamicCast(IOPCIDevice, provider)) {
            int off = 0;
            if (!PE_parse_boot_argn("-xeintelfbnoedid", &off, sizeof off))
                if (IOMemoryMap *m = pci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0)) {
                    if (m->getLength() < (IOByteCount)(XIFB_BL_DUTY + 4u)) {
                        XIFBLOG("MMIO BAR0 too small (%llu B), skipping register access", (unsigned long long)m->getLength());
                        m->release();
                    } else {
                        gRegs = (volatile uint32_t *)m->getVirtualAddress();
                    if (xifbReadEdid(fEdid, sizeof fEdid, &fEdidLen))
                        XIFBLOG("EDID %d B, maker %02x%02x product %02x%02x, %ux%u mm", fEdidLen, fEdid[8], fEdid[9], fEdid[11],
                                fEdid[10], fEdid[21] * 10, fEdid[22] * 10);
                    else { fEdidLen = 0; XIFBLOG("EDID: AUX A read failed, the display stays unnamed"); }
                    if (xifbHdmiRequested(pci, m->getLength())) {
                        uint32_t bootB[] = {
                            xr(HdmiB::power), xr(HdmiB::fuse), xr(0x70008), xr(0x60400),
                            xr(0x64100), xr(0x46144), xr(0x64104), xr(0x64108), xr(0x641e0)
                        };
                        setProperty("XIFBHDMIBBoot", bootB, sizeof(bootB));
                        setProperty("XIFBHDMIRequested", kOSBooleanTrue);
                        uint8_t sink[HdmiB::kMaxEdidBytes] = {};
                        unsigned edidLen = 0u;
                        const bool lit = xr(0x64100) & (1u<<31);
                        if (!lit && !fGmbusLock) fGmbusLock = IOLockAlloc();
                        HdmiB::Result result = HdmiB::Busy;
                        if (!lit && fGmbusLock) {
                            IOLockLock(fGmbusLock);
                            result = HdmiB::readEdid(sink, sizeof(sink), edidLen);
                            IOLockUnlock(fGmbusLock);
                        }
                        setProperty("XIFBHDMIBStatus", (unsigned long long)result, 32);
                        if (result == HdmiB::Ok && edidLen >= 128u)
                            setProperty("XIFBHDMIBEDID", sink, edidLen);
                    }
                    // What the firmware lit, logged on every boot: HDMI plugged in early leaves the panel black.
                    if (gRegs && m->getLength() >= 0xc7208) {
                        XIFBLOG("firmware display: pipes %08x %08x, ddi func %08x %08x, port A %08x B %08x, "
                                "pipe A htotal %08x vtotal %08x src %08x surf %08x, panel power %08x %08x",
                                xr(0x70008), xr(0x71008), xr(0x60400), xr(0x61400), xr(0x64000), xr(0x64100), xr(0x60000), xr(0x6000c), xr(0x6001c), xr(0x7019c),
                                xr(XIFB_PP_STATUS), xr(XIFB_PP_CTL));
                    }
                    if (gRegs && m->getLength() >= 0xc7208 && pci->configRead16(kIOPCIConfigDeviceID) == 0x7d55) {
                        EdpIo io{gRegs};
                        uint8_t st[3] = {};
                        if (!PE_parse_boot_argn("-xeintelfbnolinkcheck", &off, sizeof off)) fEdpLanes = XifbEdp::bootLanes(io, st);
                        XIFBLOG("eDP link: %u lanes, status %02x %02x %02x, wake check %s", fEdpLanes, st[0], st[1], st[2],
                                fEdpLanes ? "on" : "off");
                        setProperty("XIFBEdpWake", fEdpLanes ? "no wake yet" : "not checked");
                    }
                    uint32_t meas = xifbMeasureHz();
                    panelRead(pci, meas);
                    if (fEdidLen) {
                        (void)XifbScale::extractEdidImageMm(fEdid, (size_t)fEdidLen, fHz16, &fEdidMmW, &fEdidMmH);
                        if (fEdidMmW && fEdidMmH)
                            XIFBLOG("EDID physical active size: %ux%u mm", (unsigned)fEdidMmW, (unsigned)fEdidMmH);
                    }
                        XIFBLOG("refresh measured %u.%02u Hz, reported %u.%02u Hz", meas >> 16, ((meas & 0xffff) * 100) >> 16,
                                fHz16 >> 16, ((fHz16 & 0xffff) * 100) >> 16);
                        gRegs = nullptr; fMmio = m; fR = (volatile uint32_t *)m->getVirtualAddress();
                    }
                }
        }
        if (!fCurLock) fCurLock = IOSimpleLockAlloc();
        if (!fModeLock) fModeLock = IOLockAlloc();
        if (!fCurLock || !fModeLock) {
            if (fCurLock)  { IOSimpleLockFree(fCurLock); fCurLock = nullptr; }
            if (fModeLock) { IOLockFree(fModeLock);      fModeLock = nullptr; }
            XIFBLOG("start failed: lock allocation failed");
            return false;
        }
        if (!curSetup()) fCurReady = false;
        if (fR) xifbSnapshotPipeA();
        if (fR && !xifbBlOff()) {   // <backlight>
            if (IOLock *bl = xifbBlGetLock()) {
                IOLockLock(bl);
                gBlRegs = fR;
                IOLockUnlock(bl);
            } else {
                gBlRegs = fR;
            }
            const uint32_t blFreq = xifbBlFreq();
            if (blFreq) {
                gBlPresent = true;
                gBlSavedCtl = fR[XIFB_BL_CTL / 4];
                gBlSavedFreq = blFreq;
                const int curBl = xifbBlGet();
                if (curBl > 0) gBlLastNonZeroPwm = xifbBlClamp((uint32_t)curBl);
            }
            XIFBLOG("backlight: PWM %s, period %u, brightness %d of %d", blFreq ? "on" : "OFF", blFreq, xifbBlGet(), XIFB_BL_MAX);
        }
        bool vram = OSDynamicCast(IOPCIDevice, provider) && xifbAddConsoleRange(provider);
        if (vram && !setupConsoleScanout())
            XIFBLOG("boot scanout map unavailable: non-native scaled modes disabled");
        bool ok = IONDRVFramebuffer::start(provider);
        // the name is still the class name here; it becomes ".Display_boot" when the boot NDRV opens it
        XIFBLOG("IONDRVFramebuffer start %s, name %s", ok ? "ok" : "FAILED", getName());
        // a GPU's own framebuffer driver names its GPU and its slot; IONDRVFramebuffer does not, and XeGfxAGDC left
        // GFX0's framebuffer out without it (23:02 "has no IOFBDependentIndex number"). Only with the console here:
        // a framebuffer without it never comes online and must not be reported.
        if (ok && vram && !getProperty("IOFBDependentIndex")) {
            setProperty("IOFBDependentID", provider->getRegistryEntryID(), 64);
            setProperty("IOFBDependentIndex", 0ULL, 32);
            XIFBLOG("IOFBDependentID %#llx, IOFBDependentIndex 0", provider->getRegistryEntryID());
        }
        if (ok && vram && !getProperty(kIOFBScalerInfoKey)) {
            xifbPublishScalerInfo();
            XIFBLOG("IOFBScalerInfo published: Up/DownSample max %ux%u", XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H);
        }
        if (ok && vram && fEdidLen && fPanelTiming.clk && !getProperty("NVRMTiming")) publishTiming(fPanelTiming, fPanelBlank);
        else if (ok && vram && fHz16) publishFlipWait(((65536ull * 1000000000ull) + (fHz16 >> 1)) / fHz16);
        if (ok && vram && fHasTiming) panelStart();
        return ok;
    }
    IODeviceMemory *findVRAM() override {
        IODeviceMemory *m = IONDRVFramebuffer::findVRAM();
        static unsigned n; if (++n <= 2) XIFBLOG("findVRAM %u: %s", n, m ? "found" : "none");
        return m;
    }
    IODeviceMemory *getApertureRange(IOPixelAperture aperture) override {
        if (aperture == kIOFBSystemAperture) {
            uint32_t sw = 0, sh = 0;
            bool isScaled = false;
            if (fCurLock) {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                isScaled = fModeState.getActiveScaledDims(&sw, &sh);
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            } else {
                isScaled = fModeState.getActiveScaledDims(&sw, &sh);
            }
            const uint32_t natW = fHasTiming ? fTiming[2] : 0u;
            const uint32_t natH = fHasTiming ? fTiming[6] : 0u;
            if (XifbScale::shouldHideCommittedAperture(true, isScaled, sw, sh, natW, natH))
                return nullptr;
        }
        return IONDRVFramebuffer::getApertureRange(aperture);
    }
    // <vbl> The panel's refresh as IOFramebuffer's VBL interrupt. The boot NDRV has none, so IOFramebuffer ran its 30 Hz
    // stand-in (IOFBWaitCursorPeriod 33333333) and WindowServer composited on that beat: 2026-11-03 16:3x, fps-gaps while a
    // window was dragged: 324 of 398 frame gaps 30-34 ms, 7 at 15-19 ms -- the desktop capped at 30 frames/s with the GPU,
    // the present path and WindowServer's waits all ruled out. Here a thread call follows pipe A's frame
    // counter (0x70040, the one xifbMeasureHz reads) and calls IOFramebuffer's handler when it advances; a counter that
    // stops (pipe off) is replaced by the measured period, so a registered handler is never left without a beat.
    // Boot-arg -xeintelfbnovbl keeps the boot NDRV's answer (no VBL).
    IOFBInterruptProc fVblProc = nullptr; OSObject *fVblTarget = nullptr; void *fVblRef = nullptr;
    volatile bool fVblEnabled = false, fVblStop = false; thread_call_t fVblCall = nullptr;
    IOLock *fVblLock = nullptr; IOLock *fVblSleepLock = nullptr;
    bool fVblScheduled = false; uint32_t fVblCbInFlight = 0; IOThread fVblCbOwner = nullptr;
    uint32_t fVblCount = 0;
    uint64_t fVblLastAbs = 0, fVblPeriodAbs = 0, fVblPollAbs = 0, fVblEarlyAbs = 0, fVblBackoffAbs = 0;
    uint64_t fVblS1ThreshAbs = 0, fVblS1GuardAbs = 0, fVblS2ThreshAbs = 0, fVblS2GuardAbs = 0;
    uint64_t fVblFired = 0, fVblSynthetic = 0; int fVblToken = 0;
    volatile bool fPipeAPowerOff = false;
    uint32_t fSavedTconfA = 0, fSavedPlaneCtlA = 0, fSavedPlaneStrideA = 0;
    uint32_t fSavedPlaneSizeA = 0, fSavedPlaneSurfA = 0, fSavedPpCtl = 0;
    void xifbSnapshotPipeA() {
        if (!fR) return;
        const uint32_t tc = rd(0x70008u);
        if (tc == 0xFFFFFFFFu || !(tc & XifbWake::kTransEnableBit)) return;
        fSavedTconfA = tc;
        const uint32_t pp = rd(XIFB_PP_CTL);
        if (pp != 0xFFFFFFFFu) fSavedPpCtl = pp;
        const uint32_t pctl = rd(0x70180u);
        if (pctl != 0xFFFFFFFFu && (pctl & XifbWake::kPlaneEnableBit)) {
            fSavedPlaneCtlA = pctl;
            const uint32_t st  = rd(0x70188u);
            const uint32_t sz  = rd(0x70190u);
            const uint32_t srf = rd(0x7019Cu);
            if (st  != 0xFFFFFFFFu) fSavedPlaneStrideA = st;
            if (sz  != 0xFFFFFFFFu) fSavedPlaneSizeA   = sz;
            if (srf != 0xFFFFFFFFu && (srf & ~0xFFFu) != 0u) fSavedPlaneSurfA = srf;
        }
    }
    struct EdpIo {                       // EdpLinkCheck.hpp's register access
        volatile uint32_t *r;
        uint32_t rd(uint32_t o) { return r[o / 4]; }
        void wr(uint32_t o, uint32_t v) { r[o / 4] = v; }
        void us(uint32_t n) { IODelay(n); }
        void ms(uint32_t n) { IOSleep(n); }
    };
    unsigned fEdpLanes = 0;              // 0: never ask
    // Last step of a wake: one DPCD read, at most about 12 ms when the panel does not answer. Reports, changes nothing.
    void xifbReportEdpLink() {
        if (!fEdpLanes) return;
        EdpIo io{fR};
        uint8_t st[3] = {};
        const XifbEdp::Link l = XifbEdp::check(io, fEdpLanes, st);
        XIFBLOG("wake: eDP link %s (status %02x %02x %02x)", XifbEdp::name(l), st[0], st[1], st[2]);
        setProperty("XIFBEdpWake", XifbEdp::name(l));
    }
    // Step 5 of a wake.
    void xifbRestoreCursor() {
        // Hardware Cursor A: re-verify DDB & GGTT PTEs & cursor plane enable (only if cursor is active).
        const uint32_t tcCur = rd(0x70008u);
        if (fCurImgLock && fCurLock && tcCur != 0xFFFFFFFFu && (tcCur & XifbWake::kTransEnableBit)) {
            IOLockLock(fCurImgLock);
            bool ready = false, hasImg = false, ddbWasTrue = false, needRestore = false;
            {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                ready = fCurReady && !fCurStopping;
                hasImg = fCurImg;
                ddbWasTrue = fCurDdb;
                needRestore = fCurNeedRestore;
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            }
            if (ready && (hasImg || ddbWasTrue || needRestore)) {
                if (rd(XIFB_P1_BUF) != 0x07df0000u || rd(XIFB_CUR_BUF) != 0x07ff07e0u) {
                    IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                    fCurDdb = false;
                    IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
                }
                if (curDdb()) {
                    if (hasImg && fCurRawW && fCurRawH) {
                        if (curPtes(0u, XifbCursor::kTotalPages))
                            xifbUploadAndArm(false, 0, 0);
                        else
                            markCurNeedRestore();
                    } else if (needRestore) {
                        IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                        fCurNeedRestore = false;
                        IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
                    }
                } else {
                    markCurNeedRestore();
                }
            }
            IOLockUnlock(fCurImgLock);
        } else if (fCurLock) {
            markCurNeedRestore();
        }
    }
#include "PanelKext.inc"
#include "PanelLink.inc"
    void xifbVerifyAndRestorePipeAOnWake() {
        if (!fR) return;
        // 1. Wait briefly (<= 50 ms) for BAR0 MMIO to respond after PCI D3 -> D0.
        uint32_t tc = rd(0x70008u);
        for (unsigned w = 0; w < 50u && tc == 0xFFFFFFFFu; ++w) {
            IOSleep(1);
            tc = rd(0x70008u);
        }
        if (tc == 0xFFFFFFFFu) {
            markCurNeedRestore();
            XIFBLOG("wake: BAR0 still 0xffffffff after 50 ms, skipping Pipe A MMIO restore");
            return;
        }
        // 2. eDP Panel Power Sequencer (PP_CONTROL -> wait PP_STATUS bit 31).
        const uint32_t ppPre = rd(XIFB_PP_CTL);
        uint32_t ppNew = 0;
        if (XifbWake::computePpControlWakeWrite(ppPre, fSavedPpCtl, &ppNew)) {
            wr(XIFB_PP_CTL, ppNew);
            (void)rd(XIFB_PP_CTL);
        }
        for (unsigned w = 0; w < 200u; ++w) {
            const uint32_t st = rd(XIFB_PP_STATUS);
            if (st == 0xFFFFFFFFu || (st & XifbWake::kPpStatusOnBit)) break;
            IOSleep(1);
        }
        // 3. Transcoder A (TRANS_CONF_A bit 31 -> wait TRANS_STATE bit 30).
        tc = rd(0x70008u);
        if (tc != 0xFFFFFFFFu && !(tc & XifbWake::kTransEnableBit) && (fSavedTconfA & XifbWake::kTransEnableBit)) {
            wr(0x70008u, fSavedTconfA);
            (void)rd(0x70008u);
            for (unsigned w = 0; w < 50u; ++w) {
                tc = rd(0x70008u);
                if (tc == 0xFFFFFFFFu || (tc & XifbWake::kTransStateBit)) break;
                IOSleep(1);
            }
        }
        // 4. Plane 1A (PLANE_STRIDE / PLANE_SIZE / PLANE_CTL / PLANE_SURF).
        const uint32_t pctl = rd(0x70180u);
        if (pctl != 0xFFFFFFFFu && !(pctl & XifbWake::kPlaneEnableBit) && (fSavedPlaneCtlA & XifbWake::kPlaneEnableBit)) {
            IOService *prov = getProvider();
            const bool fbRelocated = (prov && prov->getProperty("xegfx-fbmove") != nullptr);
            if (fSavedPlaneStrideA) wr(0x70188u, fSavedPlaneStrideA);
            if (fSavedPlaneSizeA)   wr(0x70190u, fSavedPlaneSizeA);
            wr(0x70180u, fSavedPlaneCtlA);
            const uint32_t surf = XifbWake::choosePlane1AWakeSurf(rd(0x7019Cu), fSavedPlaneSurfA, fbRelocated);
            wr(0x7019Cu, surf);
            (void)rd(0x7019Cu);
        }
        xifbRestoreCursor();
        // 6. Backlight PWM: ensure PWM_CTL bit 31 + FREQ + non-zero DUTY if dark or deferred.
        if (gBlPresent && !xifbBlOff()) {
            const uint32_t curDuty = rd(XIFB_BL_DUTY);
            const uint32_t curCtl  = rd(XIFB_BL_CTL);
            if (gBlPendingWakePwm > 0 || curDuty == 0u || !(curCtl & XifbWake::kBlPwmEnableBit)) {
                (void)xifbBlSet(xifbBlWish());
            }
        }
        XIFBLOG("wake: Pipe A TCONF=0x%08x P1CTL=0x%08x P1SURF=0x%08x PP=0x%08x/0x%08x BL=0x%08x/%u/%u FRM=%u",
                rd(0x70008u), rd(0x70180u), rd(0x7019Cu), rd(XIFB_PP_STATUS), rd(XIFB_PP_CTL),
                rd(XIFB_BL_CTL), rd(XIFB_BL_DUTY), rd(XIFB_BL_FREQ), rd(0x70040u));
    }
    void xifbResumePipeAVbl() {
        if (!fVblLock || !fVblCall) return;
        const uint64_t now = mach_absolute_time();
        uint32_t curCount = 0u;
        bool haveCount = false;
        if (fR && rd(0x70008u) != 0xFFFFFFFFu) {
            const uint32_t c = rd(0x70040u);
            if (c != 0xFFFFFFFFu) { curCount = c; haveCount = true; }
        }
        IOLockLock(fVblLock);
        if (haveCount) fVblCount = curCount;
        fVblLastAbs = now;
        if (!fVblStop && fVblEnabled && fVblProc) {
            if (!fVblScheduled) {
                fVblScheduled = true;
                this->retain();
                thread_call_enter_delayed(fVblCall, now + fVblPollAbs);
            } else if (thread_call_cancel(fVblCall)) {
                thread_call_enter_delayed(fVblCall, now + fVblPollAbs);
            }
        }
        IOLockUnlock(fVblLock);
        if (fVblSleepLock) {
            IOLockLock(fVblSleepLock);
            IOLockWakeup(fVblSleepLock, (event_t)&fVblToken, true);
            IOLockUnlock(fVblSleepLock);
        }
    }
    void stopPipeAVbl() {
        if (!fVblLock && !fVblCall) return;
        bool needRelease = false;
        if (fVblLock) {
            IOLockLock(fVblLock);
            fVblStop = true; fVblEnabled = false;
            fVblProc = nullptr; fVblTarget = nullptr; fVblRef = nullptr;
            if (fVblCall && thread_call_cancel(fVblCall)) {
                if (fVblScheduled) {
                    fVblScheduled = false;
                    needRelease = true;
                }
                IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
            }
            IOLockUnlock(fVblLock);
        } else {
            fVblStop = true; fVblEnabled = false;
            if (fVblCall) thread_call_cancel(fVblCall);
        }
        if (needRelease) this->release();
        if (fVblSleepLock) {
            IOLockLock(fVblSleepLock);
            IOLockWakeup(fVblSleepLock, (event_t)&fVblToken, true);
            IOLockUnlock(fVblSleepLock);
        }
        if (fVblLock) {
            IOLockLock(fVblLock);
            const IOThread self = IOThreadSelf();
            for (unsigned i = 0; i < 400u && (fVblScheduled || (fVblCbInFlight > 0 && fVblCbOwner != self)); ++i) {
                uint64_t dl = 0;
                clock_interval_to_deadline(5, kMillisecondScale, &dl);
                IOLockSleepDeadline(fVblLock, (event_t)&fVblScheduled, dl, THREAD_UNINT);
            }
            const bool idle = (!fVblScheduled && fVblCbInFlight == 0);
            thread_call_t tc = idle ? fVblCall : nullptr;
            if (idle) fVblCall = nullptr;
            IOLockUnlock(fVblLock);
            if (tc) { while (!thread_call_free(tc)) IOSleep(5); }
        }
    }
    static void vblThunk(thread_call_param_t me, thread_call_param_t) { ((XeGfxIntelFramebuffer *)me)->vblTick(); }
    void vblTick() {
        if (fVblLock) {
            IOLockLock(fVblLock);
            if (fVblStop || !fVblEnabled || !fVblProc || !fR) {
                const bool dropRef = fVblScheduled;
                fVblScheduled = false;
                IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
                IOLockUnlock(fVblLock);
                if (dropRef) this->release();
                return;
            }
            IOLockUnlock(fVblLock);
        } else if (fVblStop || !fVblEnabled || !fR) {
            return;
        }
        const bool powerOff = fPipeAPowerOff;
        if (powerOff) {
            // Display off / system sleeping: skip all BAR0 MMIO reads & fine-catch spinning (50 ms backoff).
            uint64_t now = mach_absolute_time();
            bool dropRef = false;
            if (fVblLock) {
                IOLockLock(fVblLock);
                if (!fVblStop && fVblEnabled && fVblProc && fVblCall) {
                    const uint64_t next = XifbVbl::nextWakeAbs(false, false, false, now, fVblLastAbs,
                                                               fVblPeriodAbs, fVblEarlyAbs, fVblPollAbs,
                                                               fVblBackoffAbs, 0u, fVVis, fVTot, true);
                    thread_call_enter_delayed(fVblCall, next);
                } else {
                    dropRef = fVblScheduled;
                    fVblScheduled = false;
                    IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
                }
                IOLockUnlock(fVblLock);
            }
            if (dropRef) this->release();
            return;
        }
        const uint32_t conf = rd(0x70008);
        const uint32_t vtotReg = rd(0x6000c);
        uint32_t c = rd(0x70040);
        uint32_t lineRaw = rd(0x70000);
        uint64_t now = mach_absolute_time();
        bool mmioDead = (conf == 0xffffffffu) || (c == 0xffffffffu && lineRaw == 0xffffffffu);
        bool pipeOn = !mmioDead && ((conf & 0x80000000u) != 0u);
        uint32_t vVis = fVVis;
        uint32_t vTot = fVTot;
        uint32_t line = 0u;
        bool fire = false;
        if (!mmioDead) {
            if (!vVis && vtotReg != 0xffffffffu) vVis = (vtotReg & 0xfffu) + 1u;
            if (!vTot && vtotReg != 0xffffffffu) vTot = ((vtotReg >> 16) & 0x1fffu) + 1u;
            line = lineRaw & 0xfffffu;
            // Stage 1: bounded two-step hardware-scanline-based sleep so XNU timer coalescing
            // never wakes past hardware VBlank (line vVis) while keeping target IODelay spin <= 0.40 ms.
            if (pipeOn && c == fVblCount && fVblSleepLock && fVblPeriodAbs && vTot > vVis && vVis > 100u) {
                for (uint32_t step = 0u; step < XifbVbl::kMaxSleepSteps && c == fVblCount && !mmioDead; ++step) {
                    const uint64_t remAbs = XifbVbl::hwRemAbs(line, vVis, vTot, fVblPeriodAbs);
                    uint64_t sleepDl = 0ull;
                    if (!XifbVbl::planSleep(now, remAbs, fVblS1ThreshAbs, fVblS1GuardAbs,
                                            fVblS2ThreshAbs, fVblS2GuardAbs, &sleepDl))
                        break;
                    IOLockLock(fVblSleepLock);
                    if (!fVblStop && fVblEnabled)
                        IOLockSleepDeadline(fVblSleepLock, (event_t)&fVblToken, sleepDl, THREAD_UNINT);
                    IOLockUnlock(fVblSleepLock);
                    if (fVblStop || !fVblEnabled) goto park_check;
                    now = mach_absolute_time();
                    const uint32_t confNow = rd(0x70008);
                    if (confNow == 0xffffffffu) { mmioDead = true; pipeOn = false; goto park_check; }
                    pipeOn = (confNow & 0x80000000u) != 0u;
                    if (!pipeOn) break;
                    c = rd(0x70040);
                    lineRaw = rd(0x70000);
                    if (c == 0xffffffffu && lineRaw == 0xffffffffu) { mmioDead = true; pipeOn = false; goto park_check; }
                    line = lineRaw & 0xfffffu;
                }
            }
            // Stage 2: precision fine-catch right before hardware VBlank (catches FRMCOUNT within ~10-25 us,
            // and waits cleanly across the line>=vVis boundary until 0x70040 increments instead of early-breaking).
            if (pipeOn && c == fVblCount && vVis > 100u && fVblPeriodAbs) {
                uint32_t edgeWaits = 0u;
                for (uint32_t k = 0u; k < XifbVbl::kFineMaxIters && !fVblStop && fVblEnabled && c == fVblCount; ++k) {
                    c = rd(0x70040);
                    if (c == 0xffffffffu) { mmioDead = true; pipeOn = false; break; }
                    if (c != fVblCount) break;
                    lineRaw = rd(0x70000);
                    if (lineRaw == 0xffffffffu) { mmioDead = true; pipeOn = false; break; }
                    line = lineRaw & 0xfffffu;
                    uint32_t delayUs = 0u;
                    const int act = XifbVbl::planFineStep(line, vVis, &edgeWaits, &delayUs);
                    if (act != 1) break;
                    IODelay(delayUs);
                    c = rd(0x70040);
                    if (c == 0xffffffffu) { mmioDead = true; pipeOn = false; break; }
                }
                if (fVblStop || !fVblEnabled) goto park_check;
                if (!mmioDead) {
                    const uint32_t confNow = rd(0x70008);
                    lineRaw = rd(0x70000);
                    if (lineRaw == 0xffffffffu || confNow == 0xffffffffu) { mmioDead = true; pipeOn = false; }
                    else { pipeOn = (confNow & 0x80000000u) != 0u; line = lineRaw & 0xfffffu; }
                }
            }
            now = mach_absolute_time();
            if (fVblLastAbs > now)
                fVblLastAbs = now;
            if (!mmioDead) {
                if (c != fVblCount) {
                    fVblCount = c;
                    uint64_t hwVbl = now;
                    if (vTot > vVis && vVis > 100u && fVblPeriodAbs) {
                        const uint32_t past = (line >= vVis) ? (line - vVis) : (line + vTot - vVis);
                        if (past > 0 && past < vTot / 2) {
                            const uint64_t back = ((uint64_t)past * fVblPeriodAbs) / vTot;
                            if (back < now) hwVbl = now - back;
                        }
                    }
                    // Phase-lock fVblLastAbs to true hardware VBlank time (not late wakeup time)
                    const uint64_t expected = fVblLastAbs + fVblPeriodAbs;
                    if (fVblLastAbs && expected > fVblPeriodAbs / 4 &&
                        hwVbl >= expected - fVblPeriodAbs / 4 && hwVbl <= expected + fVblPeriodAbs / 4)
                        fVblLastAbs = (uint64_t)((int64_t)expected + (((int64_t)hwVbl - (int64_t)expected) >> 2));
                    else
                        fVblLastAbs = hwVbl;
                    fire = true;
                } else if (XifbVbl::shouldFireSynthetic(now, fVblLastAbs, fVblPeriodAbs)) {
                    fVblLastAbs = now;
                    fire = true;
                    fVblSynthetic++;
                }
            }
        }
        if (fire && fVblLock) {
            IOFBInterruptProc proc = nullptr;
            OSObject *target = nullptr;
            void *ref = nullptr;
            IOLockLock(fVblLock);
            if (!fVblStop && fVblEnabled && fVblProc) {
                proc = fVblProc;
                target = fVblTarget;
                ref = fVblRef;
                if (target) target->retain();
                ++fVblCbInFlight;
                fVblCbOwner = IOThreadSelf();
            }
            IOLockUnlock(fVblLock);
            if (proc) {
                proc(target, ref);
                if (target) target->release();
                IOLockLock(fVblLock);
                fVblCbOwner = nullptr;
                if (fVblCbInFlight > 0) --fVblCbInFlight;
                if (fVblCbInFlight == 0) IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
                IOLockUnlock(fVblLock);
                if (++fVblFired == 600) XIFBLOG("VBL: 600 refreshes delivered (%llu from the period, the frame counter stopped)", fVblSynthetic);
            }
        }
park_check:
        bool dropRef = false;
        if (fVblLock) {
            IOLockLock(fVblLock);
            if (!fVblStop && fVblEnabled && fVblProc && fVblCall) {
                // Wake kEarlyNs (3.0 ms) before next VBlank (or 50 ms backoff if BAR0 is in D3/DC6 or powerOff)
                const uint64_t next = XifbVbl::nextWakeAbs(mmioDead, fire, pipeOn, now, fVblLastAbs,
                                                           fVblPeriodAbs, fVblEarlyAbs, fVblPollAbs,
                                                           fVblBackoffAbs, line, vVis, vTot, fPipeAPowerOff);
                thread_call_enter_delayed(fVblCall, next);
            } else {
                dropRef = fVblScheduled;
                fVblScheduled = false;
                IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
            }
            IOLockUnlock(fVblLock);
        }
        if (dropRef) this->release();
    }
public:
    IOReturn registerForInterruptType(IOSelect type, IOFBInterruptProc proc, OSObject *target, void *ref, void **iref) override {
        int off = 0;
        if (type != kIOFBVBLInterruptType || !fR || !fHz16 || PE_parse_boot_argn("-xeintelfbnovbl", &off, sizeof off))
            return IONDRVFramebuffer::registerForInterruptType(type, proc, target, ref, iref);
        // thread_call_allocate_with_priority and thread_call_cancel_wait are com.apple.kpi.private: a third-party kext
        // does not link against them (2026-11-03 16:41, kmutil "could not find a kext which exports this symbol")
        if (!fVblLock) fVblLock = IOLockAlloc();
        if (!fVblSleepLock) fVblSleepLock = IOLockAlloc();
        if (!fVblCall) fVblCall = thread_call_allocate_with_options(vblThunk, this, THREAD_CALL_PRIORITY_HIGH, THREAD_CALL_OPTIONS_ONCE);
        if (!fVblLock || !fVblSleepLock || !fVblCall) return IONDRVFramebuffer::registerForInterruptType(type, proc, target, ref, iref);
        IOLockLock(fVblLock);
        if (fVblProc || fVblScheduled) { IOLockUnlock(fVblLock); return kIOReturnBusy; }
        const uint64_t periodNs = fExactPeriodNs ? fExactPeriodNs : ((65536ull * 1000000000ull) / fHz16);
        nanoseconds_to_absolutetime(periodNs, &fVblPeriodAbs);
        nanoseconds_to_absolutetime(XifbVbl::kPollNs, &fVblPollAbs);
        nanoseconds_to_absolutetime(XifbVbl::kEarlyNs, &fVblEarlyAbs);
        nanoseconds_to_absolutetime(XifbVbl::kStage1ThreshNs, &fVblS1ThreshAbs);
        nanoseconds_to_absolutetime(XifbVbl::kStage1GuardNs, &fVblS1GuardAbs);
        nanoseconds_to_absolutetime(XifbVbl::kStage2ThreshNs, &fVblS2ThreshAbs);
        nanoseconds_to_absolutetime(XifbVbl::kStage2GuardNs, &fVblS2GuardAbs);
        nanoseconds_to_absolutetime(XifbVbl::kBackoffNs, &fVblBackoffAbs);
        fVblProc = proc; fVblTarget = target; fVblRef = ref; fVblEnabled = true; fVblStop = false;
        const uint64_t now = mach_absolute_time();
        fVblLastAbs = now;
        const uint32_t conf = rd(0x70008);
        if (conf != 0xffffffffu) {
            const uint32_t c = rd(0x70040);
            const uint32_t vtotReg = rd(0x6000c);
            const uint32_t lineRaw = rd(0x70000);
            if (c != 0xffffffffu) fVblCount = c;
            if (vtotReg != 0xffffffffu && lineRaw != 0xffffffffu) {
                const uint32_t vVis = fVVis ? fVVis : ((vtotReg & 0xfffu) + 1u);
                const uint32_t vTot = fVTot ? fVTot : (((vtotReg >> 16) & 0x1fffu) + 1u);
                const uint32_t line = lineRaw & 0xfffffu;
                if (vTot > vVis && vVis > 100u) {
                    const uint32_t past = (line >= vVis) ? (line - vVis) : (line + vTot - vVis);
                    if (past < vTot) {
                        const uint64_t back = ((uint64_t)past * fVblPeriodAbs) / vTot;
                        if (back < now) fVblLastAbs = now - back;
                    }
                }
            }
        }
        const uint64_t firstNext = fVblLastAbs + fVblPeriodAbs - fVblEarlyAbs;
        fVblScheduled = true;
        this->retain();
        thread_call_enter_delayed(fVblCall, firstNext > now + fVblPollAbs ? firstNext : now + fVblPollAbs);
        IOLockUnlock(fVblLock);
        if (iref) *iref = &fVblToken;
        XIFBLOG("VBL: from pipe A's frame counter, %u.%02u Hz (period %llu ns)", fHz16 >> 16, ((fHz16 & 0xffff) * 100) >> 16, periodNs);
        return kIOReturnSuccess;
    }
    IOReturn unregisterInterrupt(void *iref) override {
        if (iref != &fVblToken) return IONDRVFramebuffer::unregisterInterrupt(iref);
        bool needRelease = false;
        if (fVblLock) {
            IOLockLock(fVblLock);
            fVblStop = true; fVblEnabled = false;
            fVblProc = nullptr; fVblTarget = nullptr; fVblRef = nullptr;
            if (fVblCall && thread_call_cancel(fVblCall)) {
                if (fVblScheduled) {
                    fVblScheduled = false;
                    needRelease = true;
                }
                IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
            }
            IOLockUnlock(fVblLock);
        } else {
            fVblStop = true; fVblEnabled = false;
            if (fVblCall) thread_call_cancel(fVblCall);
            fVblProc = nullptr; fVblTarget = nullptr; fVblRef = nullptr;
        }
        if (needRelease) this->release();
        if (fVblSleepLock) { IOLockLock(fVblSleepLock); IOLockWakeup(fVblSleepLock, (event_t)&fVblToken, true); IOLockUnlock(fVblSleepLock); }
        if (fVblLock) {
            IOLockLock(fVblLock);
            const IOThread self = IOThreadSelf();
            while ((fVblCbInFlight > 0 || fVblScheduled) && fVblCbOwner != self) {
                uint64_t dl = 0;
                clock_interval_to_deadline(5, kMillisecondScale, &dl);
                IOLockSleepDeadline(fVblLock, (event_t)&fVblScheduled, dl, THREAD_UNINT);
            }
            IOLockUnlock(fVblLock);
        }
        XIFBLOG("VBL: handler removed after %llu refreshes", fVblFired);
        return kIOReturnSuccess;
    }
    IOReturn setInterruptState(void *iref, UInt32 state) override {
        if (iref != &fVblToken) return IONDRVFramebuffer::setInterruptState(iref, state);
        const bool enable = (state != kDisabledInterruptState);
        bool needArm = false;
        bool needRelease = false;
        if (fVblLock) {
            IOLockLock(fVblLock);
            fVblEnabled = enable;
            if (!enable) {
                if (fVblCall && thread_call_cancel(fVblCall)) {
                    if (fVblScheduled) {
                        fVblScheduled = false;
                        needRelease = true;
                    }
                    IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
                }
            } else if (!fVblStop && fVblProc && fVblCall) {
                if (!fVblScheduled) {
                    fVblScheduled = true;
                    this->retain();
                    needArm = true;
                } else if (thread_call_cancel(fVblCall)) {
                    needArm = true;
                }
            }
            IOLockUnlock(fVblLock);
        } else {
            fVblEnabled = enable;
        }
        if (needRelease) {
            this->release();
            needRelease = false;
        }
        if (!enable && fVblSleepLock) {
            IOLockLock(fVblSleepLock);
            IOLockWakeup(fVblSleepLock, (event_t)&fVblToken, true);
            IOLockUnlock(fVblSleepLock);
        }
        if (needArm && fVblLock) {
            const uint64_t now = mach_absolute_time();
            if (fR && rd(0x70008) != 0xffffffffu) {
                const uint32_t c = rd(0x70040);
                if (c != 0xffffffffu) fVblCount = c;
            }
            IOLockLock(fVblLock);
            fVblLastAbs = now;
            if (fVblEnabled && !fVblStop && fVblProc && fVblCall) {
                thread_call_enter_delayed(fVblCall, now + fVblPollAbs);
            } else {
                needRelease = fVblScheduled;
                fVblScheduled = false;
                IOLockWakeup(fVblLock, (event_t)&fVblScheduled, true);
            }
            IOLockUnlock(fVblLock);
            if (needRelease) this->release();
        }
        return kIOReturnSuccess;
    }
    bool hasDDCConnect(IOIndex ci) override { return fEdidLen ? true : IONDRVFramebuffer::hasDDCConnect(ci); }
    IOReturn getDDCBlock(IOIndex ci, UInt32 block, IOSelect type, IOOptionBits opt, UInt8 *data, IOByteCount *len) override {
        if (!fEdidLen) return IONDRVFramebuffer::getDDCBlock(ci, block, type, opt, data, len);
        if (!data || !len || block < 1 || (int)(block * 128) > fEdidLen) return kIOReturnUnsupported;
        IOByteCount n = *len < 128 ? *len : 128; bcopy(fEdid + (block - 1) * 128, data, n); *len = n;
        return kIOReturnSuccess;
    }
    IOReturn setAttribute(IOSelect attribute, uintptr_t value) override {
        // IOFramebuffer::checkPowerWork invokes kIOPowerStateAttribute ('pwrs'), which IONDRVFramebuffer
        // handles directly without translating to kIOPowerAttribute ('powr'); match both safely.
        if (attribute == kIOPowerStateAttribute || attribute == kIOPowerAttribute) {
            if (value < 2u) {
                linkBeforeOff();
                if (!fPipeAPowerOff)
                    xifbSnapshotPipeA();
                // A change of the refresh rate takes about 0.2 s and must not lose its registers half way.
                bool held = false;
                for (unsigned i = 0; fModeLock && i < 100 && !(held = IOLockTryLock(fModeLock)); i++) IOSleep(10);
                fPipeAPowerOff = true;
                if (held) IOLockUnlock(fModeLock);
                if (fVblSleepLock) {
                    IOLockLock(fVblSleepLock);
                    IOLockWakeup(fVblSleepLock, (event_t)&fVblToken, true);
                    IOLockUnlock(fVblSleepLock);
                }
                return IONDRVFramebuffer::setAttribute(attribute, value);
            }
            const bool wasPowerOff = fPipeAPowerOff;
            fWaking = true;
            fPipeAPowerOff = false;
            const int link = fLinkState;
            if ((wasPowerOff || gBlPendingWakePwm > 0) && link != LinkDark && link != LinkBusy)
                xifbVerifyAndRestorePipeAOnWake();
            else if (wasPowerOff && xifbBlGet() <= 0 && gBlPresent && !xifbBlOff())   // step 6 for the light that PanelLink.inc holds
                (void)xifbBlSet(xifbBlWish());
            IOReturn r = IONDRVFramebuffer::setAttribute(attribute, value);
            if (wasPowerOff) {
                xifbResumePipeAVbl();
                xifbReportEdpLink();
                panelWake();
                PanelIo io(fR, nullptr); fWokeNs = io.ns();
            }
            if (fLinkHurry) linkAfterOn();
            fWaking = false;
            return r;
        }
        return IONDRVFramebuffer::setAttribute(attribute, value);
    }
    IOReturn getAttributeForConnection(IOIndex ci, IOSelect attr, uintptr_t *value) override {
        if (fEdidLen && attr == kConnectionSupportsHLDDCSense) return kIOReturnSuccess;
        IOReturn r = IONDRVFramebuffer::getAttributeForConnection(ci, attr, value);
        // <backlight> the panel is the built-in display (AppleBacklightDisplay looks for this flag)
        if (attr == kConnectionFlags && value && (gBlPresent || xifbBlFreq() != 0)) {
            if (r != kIOReturnSuccess) { *value = 0; r = kIOReturnSuccess; }
            *value |= kIOConnectionBuiltIn;
        }
        return r;
    }
    // <backlight> and a TFT panel, the other half of AppleBacklightDisplay's probe
    IOReturn getAppleSense(IOIndex ci, UInt32 *senseType, UInt32 *primary, UInt32 *extended, UInt32 *displayType) override {
        if (!gBlPresent && !xifbBlFreq()) return IONDRVFramebuffer::getAppleSense(ci, senseType, primary, extended, displayType);
        if (senseType) *senseType = 0;
        if (primary) *primary = 0;
        if (extended) *extended = 0;
        if (displayType) *displayType = kPanelTFTConnect;
        return kIOReturnSuccess;
    }
    // <probe> mode-list overrides: append the synthetic mode and describe it; refuse to ever set it
    IOItemCount getDisplayModeCount() override {
        IOItemCount n = IONDRVFramebuffer::getDisplayModeCount();
        if (n && xifbProbeOn() && probeMode()) return n + 1;
        if (n && fFirstExtra) for (unsigned i = 0; i < fRateN; i++) n += (fRateMask >> i & 1) && i != fRateBest;
        return n;
    }
    IOReturn getDisplayModes(IODisplayModeID *modes) override {
        IOReturn r = IONDRVFramebuffer::getDisplayModes(modes);
        if (r == kIOReturnSuccess && modes && xifbProbeOn()) {
            IODisplayModeID sid = probeMode();
            if (sid) {
                modes[IONDRVFramebuffer::getDisplayModeCount()] = sid;
                XIFBLOG("probe: appended synthetic mode %d", (int)sid);
            }
        } else if (r == kIOReturnSuccess && modes && fFirstExtra) {
            IOItemCount at = IONDRVFramebuffer::getDisplayModeCount();
            for (unsigned i = 0; i < fRateN; i++)
                if ((fRateMask >> i & 1) && i != fRateBest) modes[at++] = XifbPanel::idOf(i, fRateBest, nativeMode(), fFirstExtra);
        }
        return r;
    }
    IOReturn connectFlags(IOIndex ci, IODisplayModeID mode, IOOptionBits *flags) override {
        if (flags && queryScaledDimsLocked(mode, nullptr, nullptr)) {
            *flags = kDisplayModeValidFlag | kDisplayModeSafeFlag | kDisplayModeValidForHiResFlag;
            return kIOReturnSuccess;
        }
        if (flags && isExtraRate(mode)) {
            *flags = kDisplayModeValidFlag | kDisplayModeSafeFlag;
            return kIOReturnSuccess;
        }
        IOReturn r = IONDRVFramebuffer::connectFlags(ci, mode, flags);
        // The EDID may name a slower rate as the preferred one; macOS then has two defaults and takes the faster.
        if (r == kIOReturnSuccess && flags && fFirstExtra && mode == nativeMode()) *flags |= kDisplayModeDefaultFlag;
        return r;
    }
    IOReturn setDetailedTimings(OSArray *array) override {
        if (fModeLock) IOLockLock(fModeLock);
        uint16_t tmpW[XIFB_MAX_SCALED_MODES] = {};
        uint16_t tmpH[XIFB_MAX_SCALED_MODES] = {};
        uint8_t tmpR[XIFB_MAX_SCALED_MODES] = {};
        unsigned tmpCount = 0;
        if (array && fHasTiming) {
            unsigned n = array->getCount();
            if (n > XIFB_MAX_SCALED_MODES) n = XIFB_MAX_SCALED_MODES;
            for (unsigned i = 0; i < n; i++) {
                OSData *d = OSDynamicCast(OSData, array->getObject(i));
                if (d && d->getLength() >= sizeof(IODetailedTimingInformationV2)) {
                    const IODetailedTimingInformationV2 *v2 = (const IODetailedTimingInformationV2 *)d->getBytesNoCopy();
                    if (v2) {
                        const auto chk = XifbScale::evaluateDetailedTimingRequest(
                            v2->horizontalActive, v2->verticalActive,
                            v2->horizontalScaled, v2->verticalScaled,
                            fTiming[2], fTiming[6], XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H);
                        if (chk == XifbScale::TimingCheckResult::AcceptScaled) {
                            tmpW[i] = (uint16_t)v2->horizontalScaled;
                            tmpH[i] = (uint16_t)v2->verticalScaled;
                        } else if (chk == XifbScale::TimingCheckResult::AcceptNativeWire) {
                            tmpW[i] = (uint16_t)v2->horizontalActive;
                            tmpH[i] = (uint16_t)v2->verticalActive;
                        }
                        tmpR[i] = (uint8_t)rateOfRequest(*v2);
                    }
                }
            }
            tmpCount = n;
        }
        // Call superclass FIRST outside fCurLock and commit the enumeration table ONLY on success.
        IOReturn r = IONDRVFramebuffer::setDetailedTimings(array);
        if (r == kIOReturnSuccess) {
            if (fCurLock) {
                IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
                fModeState.installTable(tmpW, tmpH, tmpCount, tmpR);
                IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
            } else {
                fModeState.installTable(tmpW, tmpH, tmpCount, tmpR);
            }
            if (array)
                XIFBLOG("setDetailedTimings: cached %u programmable scaled mode(s)", tmpCount);
        }
        if (fModeLock) IOLockUnlock(fModeLock);
        return r;
    }
    UInt64 getPixelFormatsForDisplayMode(IODisplayModeID mode, IOIndex depth) override {
        if (queryScaledDimsLocked(mode, nullptr, nullptr) || isExtraRate(mode))
            return depth == 0 ? IONDRVFramebuffer::getPixelFormatsForDisplayMode(nativeMode(), 0) : 0ULL;
        return IONDRVFramebuffer::getPixelFormatsForDisplayMode(mode, depth);
    }
    IOReturn getTimingInfoForDisplayMode(IODisplayModeID mode, IOTimingInformation *info) override {
        uint32_t sw = 0, sh = 0;
        const bool isScaled = queryScaledDimsLocked(mode, &sw, &sh);
        IODisplayModeID qMode = mode;
        if ((isScaled || (xifbProbeOn() && mode && mode == probeMode())) && nativeMode())
            qMode = nativeMode();
        IOReturn r = isScaled || isExtraRate(mode) ? kIOReturnUnsupported : IONDRVFramebuffer::getTimingInfoForDisplayMode(qMode, info);
        if (info && (r != kIOReturnSuccess || !(info->flags & kIODetailedTimingValid)) && fHasTiming) {
            bzero(info, sizeof(*info));
            info->appleTimingID = kIOTimingIDInvalid;
            IODetailedTimingInformationV2 &d = info->detailedInfo.v2;
            uint32_t ft[13]; timingFor(mode, ft);
            d.pixelClock = d.minPixelClock = d.maxPixelClock = ft[1];
            d.horizontalActive = ft[2];
            d.horizontalBlanking = ft[5] - ft[2];
            d.horizontalSyncOffset = ft[3] - ft[2];
            d.horizontalSyncPulseWidth = ft[4] - ft[3];
            d.verticalActive = ft[6];
            d.verticalBlanking = ft[9] - ft[6];
            d.verticalSyncOffset = ft[7] - ft[6];
            d.verticalSyncPulseWidth = ft[8] - ft[7];
            d.horizontalSyncConfig = ft[11] ? 1 : 0;
            d.verticalSyncConfig = ft[12] ? 1 : 0;
            d.numLinks = 1;
            if (isScaled) {
                d.horizontalScaled = sw;
                d.verticalScaled = sh;
                info->flags = kIODetailedTimingValid | kIOScalingInfoValid;
            } else {
                info->flags = kIODetailedTimingValid;
            }
            static unsigned logged; if (++logged <= 2)
                XIFBLOG("getTimingInfoForDisplayMode(%d): %ux%u totals %ux%u pclk %u Hz",
                        (int)mode, d.horizontalActive, d.verticalActive, ft[5], ft[9], ft[1]);
            return kIOReturnSuccess;
        }
        return r;
    }
    IOReturn getPixelInformation(IODisplayModeID mode, IOIndex depth, IOPixelAperture aperture, IOPixelInformation *pi) override {
        uint32_t sw = 0, sh = 0;
        if (queryScaledDimsLocked(mode, &sw, &sh)) {
            uint32_t pitch = 0;
            if (depth != 0 || aperture != kIOFBSystemAperture || !XifbScale::computeAlignedPitch(sw, &pitch))
                return kIOReturnBadArgument;
            IOReturn r = IONDRVFramebuffer::getPixelInformation(nativeMode(), 0, kIOFBSystemAperture, pi);
            if (r == kIOReturnSuccess && pi) {
                pi->activeWidth = sw;
                pi->activeHeight = sh;
                pi->bytesPerRow = pitch;
                pi->bytesPerPlane = 0;
            }
            return r;
        }
        if (xifbProbeOn() && mode && mode == probeMode() && nativeMode()) {
            IOReturn r = IONDRVFramebuffer::getPixelInformation(nativeMode(), depth, aperture, pi);
            if (r == kIOReturnSuccess && pi) {
                pi->activeWidth = XIFB_PROBE_W; pi->activeHeight = XIFB_PROBE_H; pi->bytesPerRow = XIFB_PROBE_W * 4;
            }
            return r;
        }
        return IONDRVFramebuffer::getPixelInformation(isExtraRate(mode) ? nativeMode() : mode, depth, aperture, pi);
    }
    IOReturn getCurrentDisplayMode(IODisplayModeID *mode, IOIndex *depth) override {
        IODisplayModeID curMode = 0;
        IOIndex curDepth = 0;
        bool isScaled = false;
        if (fCurLock) {
            IOInterruptState is = IOSimpleLockLockDisableInterrupt(fCurLock);
            curMode = (IODisplayModeID)fModeState.curMode;
            curDepth = (IOIndex)fModeState.curDepth;
            isScaled = fModeState.activeIsScaled;
            IOSimpleLockUnlockEnableInterrupt(fCurLock, is);
        } else {
            curMode = (IODisplayModeID)fModeState.curMode;
            curDepth = (IOIndex)fModeState.curDepth;
            isScaled = fModeState.activeIsScaled;
        }
        if (isScaled || isExtraRate(curMode)) {
            if (mode) *mode = curMode;
            if (depth) *depth = curDepth;
            return kIOReturnSuccess;
        }
        return IONDRVFramebuffer::getCurrentDisplayMode(mode, depth);
    }
    IOReturn setDisplayMode(IODisplayModeID mode, IOIndex depth) override {
        if (xifbProbeOn() && mode && mode == probeMode()) {
            XIFBLOG("probe: setDisplayMode(synthetic %d) REFUSED -- enumeration probe only", (int)mode);
            return kIOReturnUnsupported;
        }
        if (fModeLock) IOLockLock(fModeLock);
        uint32_t sw = 0, sh = 0;
        // Scaled modes and nativeMode() (depth == 0, even when curMode == 0 at boot) never switch the NDRV
        // away from the panel's native mode, avoiding redundant NDRV cscSwitchMode calls.
        const IODisplayModeID nat = nativeMode();
        const bool isNativeReq = (depth == 0 && (mode == nat || isExtraRate(mode)));
        const bool isScaledReq = !isNativeReq && lookupEnumeratedScaledDimsLocked(mode, &sw, &sh);
        if (isNativeReq || isScaledReq) {
            if (depth != 0) {
                if (fModeLock) IOLockUnlock(fModeLock);
                return kIOReturnUnsupported;
            }
            const uint32_t natW = fHasTiming ? fTiming[2] : 0u;
            const uint32_t natH = fHasTiming ? fTiming[6] : 0u;
            const bool nonNative = isScaledReq && XifbScale::isNonNativeScaled(sw, sh, natW, natH);
            const bool accelArmed = (getProperty("XIFBAccelArmed") == kOSBooleanTrue);
            const bool scanoutOk = isConsoleScanoutValid();
            if (nonNative && !XifbScale::canEnterNonNativeScaledMode(accelArmed, scanoutOk)) {
                if (fModeLock) IOLockUnlock(fModeLock);
                XIFBLOG("setDisplayMode: scaled mode %#x (%ux%u) deferred (armed=%u scanout=%u)",
                        (unsigned)mode, sw, sh, (unsigned)accelArmed, (unsigned)scanoutOk);
                return kIOReturnUnsupported;
            }
            const unsigned rate = rateIndex(mode, true);
            if (fFirstExtra && !panelChoose(rate)) {
                if (fModeLock) IOLockUnlock(fModeLock);
                linkFlips();
                return kIOReturnIOError;                    // the old rate runs on and the old mode stays
            }
            commitModeAndSyncCursor(mode, 0, isScaledReq, sw, sh, (uint8_t)rate);
            const uint64_t packed = isScaledReq ? XifbScale::packScaledModeProperty(sw, sh, natW, natH) : 0ULL;
            setProperty("XIFBScaledMode", packed, 64);
            if (fModeLock) IOLockUnlock(fModeLock);
            linkFlips();
            const uint32_t hz = hzFor(mode);
            if (isNativeReq) { XIFBLOG("setDisplayMode: native mode %#x @ %u.%02u Hz", (unsigned)mode, hz >> 16, ((hz & 0xffff) * 100) >> 16); }
            else XIFBLOG("setDisplayMode: scaled mode %#x (%ux%u @ %u.%02u Hz via GPU companion scanout)", (unsigned)mode, sw, sh, hz >> 16, ((hz & 0xffff) * 100) >> 16);
            return kIOReturnSuccess;
        }
        IOReturn r = IONDRVFramebuffer::setDisplayMode(mode, depth);
        if (r == kIOReturnSuccess) {
            commitModeAndSyncCursor(mode, depth, false, 0u, 0u);
            setProperty("XIFBScaledMode", 0ULL, 64);
        }
        if (fModeLock) IOLockUnlock(fModeLock);
        return r;
    }
    // native timing + HiDPI scaled modes (read via DisplayVendorID-51a1/DisplayProductID-7e7 + IOFBScalerInfo)
    IOReturn getInformationForDisplayMode(IODisplayModeID mode, IODisplayModeInformation *info) override {
        uint32_t sw = 0, sh = 0;
        if (info && queryScaledDimsLocked(mode, &sw, &sh)) {
            bzero(info, sizeof(*info));
            info->maxDepthIndex = 0;
            info->nominalWidth = sw; info->nominalHeight = sh;
            info->refreshRate = hzFor(mode);
            info->flags = kDisplayModeValidFlag | kDisplayModeSafeFlag | kDisplayModeValidForHiResFlag;
            if (fEdidMmW && fEdidMmH) {
                info->imageWidth = fEdidMmW; info->imageHeight = fEdidMmH;
            }
            return kIOReturnSuccess;
        }
        if (info && xifbProbeOn() && mode && mode == probeMode()) {
            bzero(info, sizeof(*info));
            info->maxDepthIndex = 0;
            info->nominalWidth = XIFB_PROBE_W; info->nominalHeight = XIFB_PROBE_H;
            info->refreshRate = fHz16;
            info->flags = kDisplayModeValidFlag | kDisplayModeSafeFlag | kDisplayModeValidForHiResFlag;
            if (fEdidMmW && fEdidMmH) {
                info->imageWidth = fEdidMmW; info->imageHeight = fEdidMmH;
            }
            XIFBLOG("probe: info for synthetic mode %d: %ux%u", (int)mode, XIFB_PROBE_W, XIFB_PROBE_H);
            return kIOReturnSuccess;
        }
        IOReturn r = IONDRVFramebuffer::getInformationForDisplayMode(isExtraRate(mode) ? nativeMode() : mode, info);
        if (r != kIOReturnSuccess || !info) return r;
        if (const uint32_t hz = hzFor(mode)) info->refreshRate = hz;
        if (isExtraRate(mode)) info->flags &= ~(IOOptionBits)kDisplayModeDefaultFlag;
        if (fEdidMmW && fEdidMmH) { info->imageWidth = fEdidMmW; info->imageHeight = fEdidMmH; }
        info->flags |= kDisplayModeValidForHiResFlag;
        return r;
    }
    IOReturn validateDetailedTiming(void *description, IOByteCount descripSize) override {
        if (!fHasTiming || !description)
            return IONDRVFramebuffer::validateDetailedTiming(description, descripSize);
        if (descripSize == sizeof(IOFBDisplayModeDescription)) {
            IOFBDisplayModeDescription *desc = (IOFBDisplayModeDescription *)description;
            IODetailedTimingInformationV2 &d = desc->timingInfo.detailedInfo.v2;
            const auto chk = XifbScale::evaluateDetailedTimingRequest(
                d.horizontalActive, d.verticalActive,
                d.horizontalScaled, d.verticalScaled,
                fTiming[2], fTiming[6], XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H);
            if (chk == XifbScale::TimingCheckResult::RejectInvalidWire ||
                chk == XifbScale::TimingCheckResult::RejectInvalidScaled)
                return kIOReturnUnsupported;
            if (chk == XifbScale::TimingCheckResult::AcceptScaled) {
                d.horizontalScaledInset = 0;
                d.verticalScaledInset = 0;
                desc->timingInfo.flags |= kIODetailedTimingValid | kIOScalingInfoValid;
                bzero(&desc->info, sizeof(desc->info));
                desc->info.maxDepthIndex = 0;
                desc->info.nominalWidth = d.horizontalScaled;
                desc->info.nominalHeight = d.verticalScaled;
                desc->info.refreshRate = hzOfRequest(d);
                desc->info.flags = kDisplayModeValidFlag | kDisplayModeSafeFlag | kDisplayModeValidForHiResFlag;
                if (fEdidMmW && fEdidMmH) {
                    desc->info.imageWidth = fEdidMmW;
                    desc->info.imageHeight = fEdidMmH;
                }
                return kIOReturnSuccess;
            }
            IOReturn r = IONDRVFramebuffer::validateDetailedTiming(description, descripSize);
            if (r == kIOReturnSuccess) {
                if (const uint32_t hz = hzOfRequest(d)) desc->info.refreshRate = hz;
                if (fEdidMmW && fEdidMmH) {
                    desc->info.imageWidth = fEdidMmW;
                    desc->info.imageHeight = fEdidMmH;
                }
                desc->info.flags |= kDisplayModeValidForHiResFlag;
            }
            return r;
        }
        if (descripSize == sizeof(IOTimingInformation)) {
            IOTimingInformation *ti = (IOTimingInformation *)description;
            IODetailedTimingInformationV2 &d = ti->detailedInfo.v2;
            const auto chk = XifbScale::evaluateDetailedTimingRequest(
                d.horizontalActive, d.verticalActive,
                d.horizontalScaled, d.verticalScaled,
                fTiming[2], fTiming[6], XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H);
            if (chk == XifbScale::TimingCheckResult::RejectInvalidWire ||
                chk == XifbScale::TimingCheckResult::RejectInvalidScaled)
                return kIOReturnUnsupported;
            if (chk == XifbScale::TimingCheckResult::AcceptScaled) {
                d.horizontalScaledInset = 0;
                d.verticalScaledInset = 0;
                ti->flags |= kIODetailedTimingValid | kIOScalingInfoValid;
                return kIOReturnSuccess;
            }
            return IONDRVFramebuffer::validateDetailedTiming(description, descripSize);
        }
        if (descripSize == sizeof(IODetailedTimingInformationV2)) {
            IODetailedTimingInformationV2 *d = (IODetailedTimingInformationV2 *)description;
            const auto chk = XifbScale::evaluateDetailedTimingRequest(
                d->horizontalActive, d->verticalActive,
                d->horizontalScaled, d->verticalScaled,
                fTiming[2], fTiming[6], XIFB_MAX_SCALED_W, XIFB_MAX_SCALED_H);
            if (chk == XifbScale::TimingCheckResult::RejectInvalidWire ||
                chk == XifbScale::TimingCheckResult::RejectInvalidScaled)
                return kIOReturnUnsupported;
            if (chk == XifbScale::TimingCheckResult::AcceptScaled) {
                d->horizontalScaledInset = 0;
                d->verticalScaledInset = 0;
                return kIOReturnSuccess;
            }
            return IONDRVFramebuffer::validateDetailedTiming(description, descripSize);
        }
        return kIOReturnBadArgument;
    }
};

OSDefineMetaClassAndStructors(XeGfxIntelFramebuffer, IONDRVFramebuffer)
XeGfxIntelFramebuffer *XeGfxIntelFramebuffer::sPanel;
#include "PanelSysctl.inc"

// <backlight> The brightness parameter of the built-in panel's IODisplay. Matches the PNLF device (APP0002), so IODisplay
// finds it under the "backlight" service; it serves only displays on XeGfxIntelFramebuffer.
class XeGfxBacklight : public IODisplayParameterHandler {
    OSDeclareDefaultStructors(XeGfxBacklight)
    IODisplay *fDisplay = nullptr;
public:
    IOService *probe(IOService *provider, SInt32 *score) override {
        return xifbBlOff() ? nullptr : IODisplayParameterHandler::probe(provider, score);
    }
    bool start(IOService *provider) override {
        if (!IODisplayParameterHandler::start(provider)) return false;
        registerService();
        XIFBLOG("backlight: handler on %s", provider->getName());
        return true;
    }
    bool setDisplay(IODisplay *display) override {
        IODisplayConnect *c = display ? display->getConnection() : nullptr;
        if (!c || !OSDynamicCast(XeGfxIntelFramebuffer, c->getFramebuffer())) return false;
        const int cur = xifbBlGet();
        if (cur < 0) { XIFBLOG("backlight: PWM not reachable, no brightness for %s", display->getName()); return false; }
        OSObject *old = display->copyProperty(gIODisplayParametersKey);
        OSDictionary *params = OSDynamicCast(OSDictionary, old) ? OSDictionary::withDictionary((OSDictionary *)old)
                                                                : OSDictionary::withCapacity(2);
        OSSafeReleaseNULL(old);
        if (!params) return false;
        IODisplay::addParameter(params, gIODisplayBrightnessKey, 0, XIFB_BL_MAX);
        IODisplay::setParameter(params, gIODisplayBrightnessKey, cur);
        // CoreBrightness drives the built-in panel through the linear keys, not "brightness" (2026-11-17: the slider moved,
        // "brightness" stayed 1024 and nothing reached doIntegerSet). Same PWM behind all of them.
        const SInt32 lin = (SInt32)((int64_t)cur * XIFB_BL_LMAX / XIFB_BL_MAX);
        IODisplay::addParameter(params, gIODisplayLinearBrightnessKey, 0, XIFB_BL_LMAX);
        IODisplay::setParameter(params, gIODisplayLinearBrightnessKey, lin);
        IODisplay::addParameter(params, gIODisplayUsableLinearBrightnessKey, 0, XIFB_BL_LMAX);
        IODisplay::setParameter(params, gIODisplayUsableLinearBrightnessKey, lin);
        IODisplay::addParameter(params, gIODisplayBrightnessProbeKey, 0, XIFB_BL_MAX);
        IODisplay::setParameter(params, gIODisplayBrightnessProbeKey, cur);
        IODisplay::addParameter(params, gIODisplayLinearBrightnessProbeKey, 0, XIFB_BL_LMAX);
        IODisplay::setParameter(params, gIODisplayLinearBrightnessProbeKey, lin);
        display->setProperty(gIODisplayParametersKey, params);
        params->release();
        fDisplay = display;
        XifbBlState st = { fLastNonZeroBl, fBlDark };
        xifbBlInitDisplay(st, cur);
        fLastNonZeroBl = st.lastNonZeroBl;
        fBlDark        = st.blDark;
        XIFBLOG("backlight: brightness %d of %d on %s", cur, XIFB_BL_MAX, display->getName());
        return true;
    }
    uint32_t fLastNonZeroBl = XIFB_BL_MAX;
    bool fBlDark = false;
    bool doIntegerSet(OSDictionary *params, const OSSymbol *name, UInt32 value) override {
        XifbBlKey key = XifbBlKey::Unknown;
        if (name == gIODisplayBrightnessProbeKey) {
            key = XifbBlKey::BrightnessProbe;
        } else if (name == gIODisplayBrightnessKey) {
            key = XifbBlKey::Brightness;
        } else if (name == gIODisplayLinearBrightnessKey || name == gIODisplayUsableLinearBrightnessKey
                 || name == gIODisplayLinearBrightnessProbeKey) {
            key = XifbBlKey::Linear;
        }
        XifbBlState proposed = { fLastNonZeroBl, fBlDark };
        const XifbBlDecision dec = xifbBlApplyIntegerSet(proposed, key, (uint32_t)value);
        bool hwOk = true;
        switch (dec.action) {
        case XifbBlAction::SetPwm: {
            static unsigned n;
            hwOk = xifbBlSet(dec.pwmValue);
            if (n++ < 40 || n % 200 == 0 || !hwOk)
                XIFBLOG("backlight: %s = %u -> %u of %d [%u]%s", name->getCStringNoCopy(), (unsigned)value, dec.pwmValue, XIFB_BL_MAX, n, hwOk ? "" : " (deferred)");
            break;
        }
        case XifbBlAction::SetZero:
            hwOk = xifbBlSetZero();
            break;
        case XifbBlAction::WakeRestorePwm:
            hwOk = xifbBlSet(dec.pwmValue);
            XIFBLOG("backlight: wake restore via %s = %u -> %u of %d%s", name->getCStringNoCopy(), (unsigned)value, dec.pwmValue, XIFB_BL_MAX, hwOk ? "" : " (deferred)");
            break;
        case XifbBlAction::NoOp: {
            // 0.9.6 log: the slider arrives as brightness-probe (526, 0, 174, 610 ...) while CoreBrightness keeps writing
            // linear-brightness = 65536 (1000+ times), which put the panel back at 100% after every move. The linear keys
            // are accepted and left alone; brightness-probe (target) and brightness (fades, display sleep) drive the PWM.
            static unsigned l;
            if (l++ < 6 || l % 1000 == 0)
                XIFBLOG("backlight: %s = %u kept, PWM unchanged [%u]", name->getCStringNoCopy(), (unsigned)value, l);
            return true;
        }
        case XifbBlAction::NotHandled:
        default: {
            static unsigned m;
            if (m++ < 12) XIFBLOG("backlight: not ours: %s = %u", name ? name->getCStringNoCopy() : "?", (unsigned)value);
            return false;
        }
        }
        XifbBlState live = { fLastNonZeroBl, fBlDark };
        xifbBlCommitAfterHw(live, proposed, dec.action, hwOk);
        fLastNonZeroBl = live.lastNonZeroBl;
        fBlDark        = live.blDark;
        if (live.lastNonZeroBl > 0) gBlLastNonZeroPwm = live.lastNonZeroBl;
        if ((dec.action == XifbBlAction::SetPwm || dec.action == XifbBlAction::WakeRestorePwm) && !hwOk && dec.pwmValue > 0)
            gBlPendingWakePwm = dec.pwmValue;
        return hwOk;
    }
    bool doDataSet(const OSSymbol *name, OSData *value) override { return false; }
    bool doUpdate() override { return true; }
};
OSDefineMetaClassAndStructors(XeGfxBacklight, IODisplayParameterHandler)
// </backlight>

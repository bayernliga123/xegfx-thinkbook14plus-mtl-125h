#pragma once
#include "HdmiMode.hpp"

// Pipe B shows WindowServer's own surface instead of a copy of it (accelerator: nvHdmiDirect, then nvHdmiFlip).
// Up to four surfaces stay mapped, one per 32 MiB range of the GGTT. Entries are written once per new surface and never per
// frame: on Meteor Lake writes through the BAR next to a busy GPU can hang (i915 Wa_13010847436, Wa_14019519902).
// Everything here runs either inside a present (PresentGate::inFlight) or under hwLock after the presents have been drained.
namespace HdmiB {

struct DirectScan {
    static constexpr unsigned kCount = 4u;
    static constexpr uint32_t kLow = 0x40000000u, kHigh = 0x80000000u;   // clear of the two slots, the panel's range and i915's ends
    static constexpr unsigned kRanges = (kHigh - kLow) / kExternalSlotBytes, kPages = kExternalSlotBytes / 4096u;
    static constexpr uint64_t kKeepNs = 30000000000ull;                  // a surface not shown for so long is let go
    static constexpr uint64_t kBusyNs = 1000000000ull;                   // a surface shown so recently is not given up for another

    struct Buf {
        IOMemoryDescriptor *md = nullptr;   // retained and prepared while entries point at it
        IOMemoryMap *map = nullptr;         // cached, for the write-back before a flip and for the copy at a relink
        uint64_t *pte = nullptr;            // what was written
        uint64_t clear = 0u;                // what the entries go back to
        uint32_t pages = 0u;
        volatile uint32_t base = 0u;        // 0: no range yet
        uint32_t mapped = 0u;               // health checks only accept a verified mapping, not an empty cached range
        uint64_t used = 0u;
        bool dead = false;                  // the entries could not be taken back: never touched again
    };
    Buf b[kCount] = {};
    unsigned nextRange = 0u;

    static volatile uint64_t *table(uint32_t base) {
        return (volatile uint64_t *)(gRegs + 0x800000u / 4u) + (base >> 12);
    }
    // present, and none of the bits that are 0 in every entry i915 or the firmware writes (the panel's xf_pte_real)
    static bool real(uint64_t v) { return (v & 1ull) && !(v & 0xffcfc00000000ffcull); }
    static void flushTlb() {
        xw(0x101008u, 1u);
        (void)xr(0x101008u);
        xw(0xcee8u, 1u);
    }

    // The plane reads this range now or will at the next vblank. Not sure counts as yes.
    static bool shown(uint32_t base) {
        const uint32_t pipe = xr(0x71008u), surf = xr(0x7119cu), live = xr(0x711acu);
        if (pipe == ~0u || surf == ~0u || live == ~0u) return true;
        return (surf & ~0xfffu) == base || (live & ~0xfffu) == base;
    }

    bool owns(uint32_t addr) const {
        for (const Buf &e : b)
            if (addr && __atomic_load_n(&e.mapped, __ATOMIC_ACQUIRE) == addr) return true;
        return false;
    }

    // A surface of WindowServer is on the screen or will be. Reads nothing as long as none is mapped, as with the copy.
    bool onScreen() const {
        for (const Buf &e : b) {
            const uint32_t at = __atomic_load_n(&e.mapped, __ATOMIC_ACQUIRE);
            if (at && ((xr(0x7119cu) & ~0xfffu) == at || (xr(0x711acu) & ~0xfffu) == at)) return true;
        }
        return false;
    }

    // Nobody's mapping: all entries the same (scratch), or stale values that are no entries at all.
    static bool rangeFree(uint32_t base, uint64_t &clear) {
        static constexpr uint32_t kPanel[] = {0x7019cu, 0x701acu, 0x70084u};   // the panel's plane and cursor
        for (uint32_t reg : kPanel) {
            const uint32_t v = xr(reg);
            if (v == ~0u || (v >= base && v - base < kExternalSlotBytes)) return false;
        }
        volatile uint64_t *t = table(base);
        const uint64_t first = t[0];
        if (first == ~0ull) return false;
        bool uniform = true, anyReal = real(first);
        for (unsigned i = 1u; i < kPages; ++i) {
            const uint64_t v = t[i];
            if (v == ~0ull) return false;
            if (v != first) uniform = false;
            if (real(v)) anyReal = true;
            if (!uniform && anyReal) return false;
        }
        if (uniform && anyReal) {   // one page 8192 times: i915's scratch, if other ranges hold it too
            unsigned same = 0u;
            for (unsigned r = 0; r < kRanges; ++r) {
                volatile uint64_t *o = table(kLow + r * kExternalSlotBytes);
                if (o != t && o[0] == first && o[kPages - 1u] == first) ++same;
            }
            if (same < 2u) return false;
        }
        clear = uniform ? first : 0ull;
        return true;
    }

    bool place(Buf &e) {
        if (e.base && rangeFree(e.base, e.clear)) return true;
        for (unsigned n = 0; n < kRanges; ++n) {
            const uint32_t c = kLow + (nextRange++ % kRanges) * kExternalSlotBytes;
            bool reserved = false;
            for (const Buf &other : b) if (other.base == c) reserved = true;
            if (!reserved && rangeFree(c, e.clear)) {
                __atomic_store_n(&e.base, c, __ATOMIC_RELEASE);
                return true;
            }
        }
        return false;
    }

    static bool intact(const Buf &e) {
        volatile uint64_t *t = table(e.base);
        const unsigned l = e.pages - 1u;
        return t[0] == e.pte[0] && t[l / 2u] == e.pte[l / 2u] && t[l] == e.pte[l];
    }

    // Takes the entries back, then lets the surface go. false: the plane may still read it, or the bus is dead; it stays.
    bool drop(Buf &e) {
        if (!e.md) return true;
        if (e.dead || shown(e.base)) return false;
        volatile uint64_t *t = table(e.base);
        if (t[0] == ~0ull) return false;
        __atomic_store_n(&e.mapped, 0u, __ATOMIC_RELEASE);
        for (unsigned i = 0; i < e.pages; ++i)
            if (t[i] == e.pte[i]) t[i] = e.clear;
        flushTlb();
        for (unsigned i = 0; i < e.pages; ++i)
            if (t[i] == e.pte[i] || t[i] == ~0ull) { e.dead = true; return false; }
        OSSafeReleaseNULL(e.map);
        e.md->complete();
        e.md->release();
        e.md = nullptr;
        e.pages = 0u;
        return true;
    }

    bool dropAll() {
        bool ok = true;
        for (Buf &e : b) ok = drop(e) && ok;
        return ok;
    }

    // Index of the range that maps md, or -1: the caller copies. busy: a surface shown within this time keeps its range. With more
    // than kCount surfaces in turn every frame would otherwise write 8000 entries next to a busy GPU.
    int prepare(IOMemoryDescriptor *md, uint32_t bytes, uint64_t now, uint64_t busy = 0u) {
        if (!md || !bytes || bytes > kExternalSlotBytes || md->getLength() < bytes) return -1;
        const unsigned pages = (bytes + 4095u) / 4096u;
        Buf *e = nullptr;
        for (Buf &c : b) {
            if (c.md != md || c.dead) continue;
            if (c.pages == pages && intact(c)) { c.used = now; return (int)(&c - b); }
            if (!drop(c)) return -1;
        }
        for (Buf &c : b) {
            if (c.dead || (c.md && shown(c.base))) continue;
            if (!e || (e->md && (!c.md || c.used < e->used))) e = &c;
        }
        if (!e || (e->md && busy && now - e->used < busy) || !drop(*e) || !place(*e)) return -1;
        if (!e->pte && !(e->pte = (uint64_t *)IOMalloc(kPages * sizeof(uint64_t)))) return -1;
        if (md->prepare() != kIOReturnSuccess) return -1;
        IOMemoryMap *map = md->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapDefaultCache);
        bool ok = map && map->getVirtualAddress() && map->getLength() >= bytes;
        for (unsigned p = 0u; ok && p < pages;) {
            IOByteCount len = 0;
            const uint64_t pa = md->getPhysicalSegment((IOByteCount)p * 4096u, &len, kIOMemoryMapperNone);
            unsigned n = (unsigned)(len >> 12);
            if (n > pages - p) n = pages - p;
            ok = pa && n && !(pa & ~0x7ffffff000ull) && !((pa + (uint64_t)(n - 1u) * 4096u) & ~0x7ffffff000ull);
            for (unsigned k = 0; ok && k < n; ++k, ++p) e->pte[p] = (pa + (uint64_t)k * 4096u) | 1ull | (1ull << 53);
        }
        if (!ok) {
            OSSafeReleaseNULL(map);
            md->complete();
            return -1;
        }
        md->retain();
        e->md = md; e->map = map; e->pages = pages; e->used = now;
        volatile uint64_t *t = table(e->base);
        for (unsigned i = 0; i < pages; ++i) t[i] = e->pte[i];
        flushTlb();
        for (unsigned i = 0; i < pages; ++i)
            if (t[i] != e->pte[i]) { (void)drop(*e); return -1; }
        __atomic_store_n(&e->mapped, e->base, __ATOMIC_RELEASE);
        return (int)(e - b);
    }

    // After a flip has latched: at most one surface that has not been shown for kKeepNs.
    void dropOld(uint64_t now, uint64_t keep) {
        for (Buf &e : b)
            if (e.md && !e.dead && now - e.used > keep && drop(e)) return;
    }

    const Buf *front() const {
        const uint32_t surf = xr(0x7119cu) & ~0xfffu;
        for (const Buf &e : b)
            if (e.md && !e.dead && e.base == surf) return &e;
        return nullptr;
    }

    // The surface that is shown goes into one of our own buffers. false: none is shown, or one of the two is too small.
    bool copyFront(IOMemoryMap *to, uint32_t bytes) const {
        const Buf *f = front();
        if (!f || !to || to->getLength() < bytes || f->map->getLength() < bytes) return false;
        memcpy((void *)to->getVirtualAddress(), (const void *)f->map->getVirtualAddress(), bytes);
        XifbCache::flushRange((void *)to->getVirtualAddress(), bytes);
        return true;
    }
};

static DirectScan gDirect;

// An address pipe B's plane may show: one of the two slots or a range of WindowServer's surfaces.
static inline bool ownScanout(uint32_t live) {
    live &= ~0xfffu;
    return live == kExternalSlot0 || live == kExternalSlot1 || gDirect.owns(live);
}

} // namespace HdmiB

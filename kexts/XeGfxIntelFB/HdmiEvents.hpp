// HdmiEvents.hpp -- the last events of the HDMI head, published as the ioreg property XIFBHDMIEvents (decoder: hdmi-events.py).
// Pure code without kernel calls; the caller holds the lock. No allocation.
#pragma once
#include <stdint.h>

namespace HdmiB {

enum class HdmiEvent : uint8_t {
    Start = 1,          // boot probe          a = SDEISR, b = SHOTPLUG_CTL_DDI
    HpdHigh = 2,        // same
    HpdLow = 3,         // same
    Attempt = 4,        // debounced, bring-up begins
    Edid = 5,           // a = HdmiB::Result, b = bytes
    LinkUp = 6,         // a = width << 16 | height, b = pixel clock in kHz, c = scrambling: 0 not used, 0xffff not reported, else ms + 1
    LinkFail = 7,       // a = engine step << 8 | code, b = register, c = value read. Codes: 1 EDID (b = result), 2 no usable mode,
                        // 3 scanout memory, 4 engine or SCDC (step 0), 5 refused (b: 1 quarantined, 2 pinned, 4 stages left, 0 pin low)
    LinkDown = 8,       // a = DownReason | 0x100 quarantined | 0x200 waits for the GPU; unhealthy, stalled: b = register, c = value
    Online = 9,         // a = mode index, b = audio ready, c = publish number
    Offline = 10,       // c = publish number
    PublishDropped = 11,// a = 1 offline list, 2 state changed before, 3 online list, 4 state changed after; c = publish number
    NotifySent = 12,    // IOGraphics' connect callback was called
    NotifyPending = 13, // registered but disabled: replayed when it is enabled
    NotifyDropped = 14, // nobody registered
    IrqRegister = 15,   // connect callback      a = IOReturn
    IrqUnregister = 16,
    IrqEnable = 17,     // a = state, b = a pending change is replayed
    Open = 18,          // WindowServer opens the head: enableController()   a = IOReturn
    Processed = 19,     // IOGraphics works on a connect change (or a wake)   a = online
    Power = 20,         // a = state asked for (0 off, 1 doze, 2 on)
    LinkPower = 21,     // a = power on, b = system sleep
    ModeSwitch = 22,    // a = mode index, b = ok
    Suspect = 24,       // first bad reading in a row, link still up   a = DownReason, b = register, c = value read
    Sink = 25,          // SCDC   a = config | scrambler << 8 | flags << 16 | read ok << 24, b = relinks so far
    Source = 27,        // our side at a pulse, an unplug or a lost display   a = bit per register that differs from the last
                        // link-up (order: HdmiManager::kSource), 0 = none; b, c = first of them and its value
    Relink = 26,        // a = 1 begins, 2 ok, 3 failed, 4 a frame was still being drawn; b = scrambling as LinkUp
                        // a = 5 only the display's settings written again, 6 that failed
    NotifyAgain = 28,   // IOGraphics has not looked at the head since it was told   a = how often told again
    Pin = 23,           // the level is unchanged, but the pulse or enable bits are not   a, b as Start
};

enum class DownReason : uint32_t { Hpd = 1, Unhealthy = 2, Stalled = 3, Power = 4, Shutdown = 5 };

// IOGraphics holds a connect change back until WindowServer has answered for every open head, and drops one that AppleGraphicsControl
// refuses (IOFBController::messageConnectionChange, fWsWait, "AGC discard"). It is told again until it has looked at the head.
struct NoticeWatch {
    static constexpr uint32_t kFirstMs = 5000u;
    static constexpr uint8_t kMax = 6u;
    volatile uint64_t due = 0u;     // 0: nothing outstanding
    uint8_t tries = 0u;

    void sent(uint64_t now) { tries = 0u; __atomic_store_n(&due, now + kFirstMs, __ATOMIC_RELEASE); }
    void ask(uint64_t now) { tries = 0u; __atomic_store_n(&due, now, __ATOMIC_RELEASE); }   // the next again() tells it
    void seen() { __atomic_store_n(&due, uint64_t(0), __ATOMIC_RELEASE); }
    // Monitor thread. listening: IOGraphics has its callback registered; without it nothing is counted.
    bool again(uint64_t now, bool listening) {
        uint64_t d = __atomic_load_n(&due, __ATOMIC_ACQUIRE);
        if (!d || now < d || !listening) return false;
        const uint64_t next = tries + 1u < kMax ? now + (uint64_t(kFirstMs) << (tries + 1u)) : 0u;
        if (!__atomic_compare_exchange_n(&due, &d, next, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) return false;
        ++tries;
        return true;
    }
};

struct HdmiEventEntry {
    uint32_t firstMs, lastMs;   // uptime (stands still in sleep)
    uint8_t code;
    uint8_t state;              // LinkState after the event
    uint16_t count;             // > 1: a retry that ended the same way
    uint32_t a, b, c;
};
static_assert(sizeof(HdmiEventEntry) == 24, "decoder");

struct HdmiEventLog {
    static constexpr uint32_t kMagic = 0x31454858u;   // "XHE1"
    static constexpr unsigned kEntries = 32u, kHeadWords = 4u;
    static constexpr unsigned kBytes = kHeadWords * 4u + kEntries * sizeof(HdmiEventEntry);

    HdmiEventEntry ring[kEntries] = {};
    uint32_t total = 0u;
    bool dirty = false;

    static bool isRetry(uint8_t code, uint32_t a) {   // Relink: a display that reports nothing gets its settings every 10 s
        return (code == (uint8_t)HdmiEvent::Relink && a >= 5u) || code == (uint8_t)HdmiEvent::Attempt || code == (uint8_t)HdmiEvent::Edid || code == (uint8_t)HdmiEvent::LinkFail ||
               code == (uint8_t)HdmiEvent::Suspect || code == (uint8_t)HdmiEvent::Sink ||
               code == (uint8_t)HdmiEvent::Source || code == (uint8_t)HdmiEvent::Pin;
    }

    // Returns false when a retry was only counted. A display that fails every 2 s must not push out what came before it.
    bool add(uint32_t ms, HdmiEvent ev, uint8_t state, uint32_t a, uint32_t b, uint32_t c) {
        const uint8_t code = (uint8_t)ev;
        dirty = true;
        if (isRetry(code, a)) {
            const unsigned have = total < kEntries ? total : kEntries;
            for (unsigned i = 1u; i <= have; ++i) {
                HdmiEventEntry &e = ring[(total - i) % kEntries];
                if (!isRetry(e.code, e.a)) break;
                if (e.code != code || e.a != a || e.b != b || e.c != c) continue;
                e.lastMs = ms;
                if (e.count != 0xffffu) ++e.count;
                return false;
            }
        }
        ring[total % kEntries] = {ms, ms, code, state, 1u, a, b, c};
        ++total;
        return true;
    }

    // Oldest first. The times are CLOCK_UPTIME_RAW of user space, so the reader can turn them into time of day.
    unsigned write(uint32_t (&out)[kBytes / 4u], uint32_t nowMs) {
        const unsigned have = total < kEntries ? total : kEntries;
        out[0] = kMagic; out[1] = (uint32_t)sizeof(HdmiEventEntry) | have << 16;
        out[2] = total; out[3] = nowMs;
        uint32_t *p = out + kHeadWords;
        for (unsigned i = 0; i < have; ++i) {
            const HdmiEventEntry &e = ring[(total - have + i) % kEntries];
            *p++ = e.firstMs; *p++ = e.lastMs;
            *p++ = (uint32_t)e.code | (uint32_t)e.state << 8 | (uint32_t)e.count << 16;
            *p++ = e.a; *p++ = e.b; *p++ = e.c;
        }
        dirty = false;
        return (unsigned)(p - out) * 4u;
    }
};

} // namespace HdmiB

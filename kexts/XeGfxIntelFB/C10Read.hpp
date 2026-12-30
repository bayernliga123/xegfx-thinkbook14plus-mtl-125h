#pragma once
#include "PipeB.hpp"

namespace HdmiB {

constexpr uint32_t buf2 = 0x64108u, m2p = 0x64140u, p2m = 0x64148u, timer = 0x641d8u;
constexpr uint32_t resetBits = 0xc0000000u, laneState = 0x30000000u, update = 0x03000000u;
constexpr uint32_t readyError = 0x80008000u;

enum LaneResult {
    NotRun, ReadOK, BusyLane, ResetUpdate, ResetExit, ReadyUpdate,
    ReadFailed, BusResetFailed, LaneRestoreFailed, TimerRestoreFailed
};

static inline bool laneMatches(uint32_t value, uint32_t state) {
    // Bits 27:26 changed on refclk ACK in 0.9.16; bits 3:0 are reserved; low word can be 0020 or 2220 after P2.
    const uint32_t fields = value & ~0x0c00000fu;
    return fields == (state | 0x00220020u) || fields == (state | 0x00222220u);
}

static inline bool inReset(uint32_t value) {
    return laneMatches(value, resetBits | laneState);
}

static inline bool busIdle() {
    return !((xr(m2p) | xr(m2p + 4u) | xr(p2m) | xr(p2m + 4u)) & readyError);
}

// A message nobody collected or an error bit left behind: i915 resets the bus and goes on (intel_cx0_bus_reset, and f86bed1bc931
// for the bits before a request). Refusing it instead would fail every later bring-up in the same way. Port B's registers only.
static inline bool busReady() {
    if (busIdle()) return true;
    for (unsigned lane = 0; lane < 2u; ++lane) {
        const uint32_t request = m2p + 4u * lane, reply = p2m + 4u * lane;
        if (xr(request) == 0xffffffffu) return false;
        xw(request, 0x8000u);
        if (!poll(request, readyError, 0u)) return false;
        xw(reply, readyError);
    }
    return busIdle();
}

static inline bool applyP2(uint32_t state, uint32_t &polls) {
    uint32_t v = xr(buf2);
    if (!laneMatches(v, state) || !busReady()) return false;
    xw(buf2, v | update);
    for (unsigned i = 0; i <= 200u; ++i) {
        polls = i + 1u;
        if (!(xr(buf2) & update)) return true;
        if (i < 200u) IODelay(10);
    }
    return false;
}

enum Op : uint32_t { Read = 0x98000000u, Write = 0x90000000u, Stage = 0x88000000u };

static inline LaneResult message(unsigned lane, uint32_t &response, unsigned addr = 0xc70u,
                                 Op op = Read, uint8_t byte = 0u, bool restore = false, bool tx = false,
                                 uint32_t expectedPortB = 0, uint32_t expectedPower = 0) {
    if (lane > 1u || !busReady() || (!restore && !connected()) || !laneMatches(xr(buf2), 0u) ||
        !idleB() || xr(0x45504u) || xr(clockB) != (tx ? 0xf0008400u : 0x30008400u) ||
        (tx && (xr(power) != expectedPower || xr(portB) != expectedPortB)))
        return BusyLane;
    const uint32_t request = m2p + 4u * lane, reply = p2m + 4u * lane;
    if (addr > 0xfffu) return BusyLane;
    xw(reply, readyError);
    if (!poll(reply, readyError, 0u)) return BusyLane;
    xw(request, (uint32_t)op | ((uint32_t)byte << 16) | addr);
    bool ack = (op == Read) || poll(request, 1u << 31, 0u);
    if (op != Stage && ack) ack = poll(reply, 1u << 31, 1u << 31);
    response = xr(reply);
    bool ok = ack && !(response & 0x8000u) &&
              (op == Stage || (response & 0xf8000000u) == (op == Read ? 0xa0000000u : 0xa8000000u));
    if (ok) xw(reply, readyError);
    xw(request, 0x8000u);
    if (!poll(request, readyError, 0u)) return BusResetFailed;
    xw(reply, readyError);
    if (!poll(reply, readyError, 0u)) return BusResetFailed;
    return ok ? ReadOK : ReadFailed;
}

} // namespace HdmiB

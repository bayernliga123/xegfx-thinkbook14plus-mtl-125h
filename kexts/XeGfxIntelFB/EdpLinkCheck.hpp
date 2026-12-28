// EdpLinkCheck.hpp -- ask the eDP panel whether it still receives the link (DPCD 0x202-0x204), and only report it.
// The rule is drm_dp_channel_eq_ok(). No repair on purpose: that means switching port A off and on, which has left this
// panel black before (S0ixStandby, S0IX_ENABLE_EDP_PHY_TEARDOWN), and some panels report a bad status while the picture
// is fine (Linux facde55b6fca). Writes nothing but the AUX A registers, and nothing at all while AUX A has no power.
// Io: rd(reg), wr(reg, v), us(n) busy wait, ms(n) sleep. The same code runs in the kext and in the test.
#pragma once
#include <stdint.h>

namespace XifbEdp {

static constexpr uint32_t kAuxCtl = 0x64010u, kAuxData = 0x64014u;           // _DPA_AUX_CH_CTL / _DATA1
static constexpr uint32_t kTconf = 0x70008u, kOn = 1u << 31, kDead = 0xFFFFFFFFu;

enum class Link : uint8_t { Ok, Lost, Unknown };

// Interlane align, and CR + EQ + symbol lock on every lane
static inline bool linkOk(const uint8_t st[3], unsigned lanes)
{
    if (!(st[2] & 1u)) return false;
    for (unsigned l = 0; l < lanes; l++)
        if (((st[l / 2u] >> ((l & 1u) * 4u)) & 7u) != 7u) return false;
    return true;
}

// One native AUX read; the control word is the one of xifbAux() (skl_get_aux_send_ctl(), power request kept).
template <class Io> static bool auxReadOnce(Io &io, uint32_t addr, uint8_t *buf, unsigned n)
{
    uint32_t st = io.rd(kAuxCtl);
    if (st == kDead || (st & kOn) || !(st & (1u << 18))) return false;        // busy, or AUX has no power
    io.wr(kAuxData, 0x90000000u | (addr & 0xFFFFFu) << 8 | (n - 1u));
    io.wr(kAuxCtl, kOn | 7u << 28 | 3u << 26 | 1u << 25 | 4u << 20 | 1u << 19 | 17u << 5 | 31u);
    for (unsigned i = 0; i < 200u; i++) { st = io.rd(kAuxCtl); if (!(st & kOn)) break; io.us(50); }
    if (st & kOn) return false;                                               // still busy (or dead): the next try stops above
    io.wr(kAuxCtl, st | 1u << 30 | 1u << 28 | 1u << 25);
    if (st & (1u << 28 | 1u << 25)) return false;                             // no answer, or a broken one
    if (((st >> 20) & 0x1Fu) != n + 1u || (io.rd(kAuxData) >> 28) & 3u) return false;    // short, NACK or DEFER
    for (unsigned i = 1; i <= n; i++) buf[i - 1u] = (uint8_t)(io.rd(kAuxData + (i & ~3u)) >> (24u - 8u * (i & 3u)));
    return true;
}
template <class Io> static bool auxRead(Io &io, uint32_t addr, uint8_t *buf, unsigned n)
{
    for (unsigned t = 0; t < 3u; t++) {                                       // at least 3 tries (DP spec), 500 us apart
        if (auxReadOnce(io, addr, buf, n)) return true;
        io.us(500);
    }
    return false;
}

template <class Io> static Link status(Io &io, unsigned lanes, uint8_t st[3])
{
    const uint32_t tc = io.rd(kTconf);
    if (tc == kDead || !(tc & (1u << 30))) return Link::Unknown;              // the pipe does not run: nothing to receive
    if (!auxRead(io, 0x202u, st, 3)) return Link::Unknown;
    return linkOk(st, lanes) ? Link::Ok : Link::Lost;
}

// At driver start, while the firmware's picture is up: the lane count, or 0 when the panel does not report a good link
// even now. Such a panel is never asked again.
template <class Io> static unsigned bootLanes(Io &io, uint8_t st[3])
{
    uint8_t lanes = 0;
    if (!auxRead(io, 0x101u, &lanes, 1)) return 0;
    lanes &= 0x1Fu;
    if (lanes != 1u && lanes != 2u && lanes != 4u) return 0;
    return status(io, lanes, st) == Link::Ok ? lanes : 0;
}

// After a wake. i915 asks twice as well before it believes a bad status.
template <class Io> static Link check(Io &io, unsigned lanes, uint8_t st[3])
{
    Link l = status(io, lanes, st);
    if (l == Link::Lost) { io.ms(20); l = status(io, lanes, st); }
    return l;
}

static inline const char *name(Link l)
{
    return l == Link::Ok ? "ok" : l == Link::Lost ? "LOST: the panel reports no link" : "unknown: panel status not readable";
}

} // namespace XifbEdp

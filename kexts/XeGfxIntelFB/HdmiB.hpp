#pragma once
// ThinkBook 21LD VBT child 2. DDI B HPD is a level on SDEISR (0xc4000) bit 17 (0x20000).
// Supports 128B..512B EDID (blocks 0..1 via 0x50, blocks 2..3 via E-DDC segment 0x30 with 256B fallback).
namespace HdmiB {
constexpr uint32_t hpd = 0xc4000, ctl = 0xc5100, cmd = ctl + 4, status = ctl + 8, data = ctl + 12, gpio = 0xc5018;
constexpr uint32_t active = 1u << 9, satoer = 1u << 10, ready = 1u << 11, stallTimeout = 1u << 13, waitPhase = 1u << 14;
constexpr uint32_t error = satoer | stallTimeout;
constexpr uint32_t dirtyStatus = active | satoer | waitPhase;
constexpr uint32_t kClkDirMask = 1u << 0, kClkDirOut = 1u << 1, kClkValMask = 1u << 2, kClkValIn = 1u << 4, kClkPullupDis = 1u << 5;
constexpr uint32_t kDatDirMask = 1u << 8, kDatDirOut = 1u << 9, kDatValMask = 1u << 10, kDatValIn = 1u << 12, kDatPullupDis = 1u << 13;
enum Result { Ok, Absent, Busy, Timeout, BusError, Invalid, MoreBlocks };

static bool connected() {
    uint32_t v = xr(hpd);
    return v != 0xffffffffu && (v & (1u << 17)) != 0u;
}

static uint32_t gpioReserved() {
    const uint32_t v = xr(gpio);
    return v == 0xffffffffu ? 0u : (v & (kClkPullupDis | kDatPullupDis));
}

static void gpioSetScl(bool high) {
    const uint32_t r = gpioReserved();
    xw(gpio, r | (high ? kClkDirMask : (kClkDirOut | kClkDirMask | kClkValMask)));
    (void)xr(gpio);
}

static void gpioSetSda(bool high) {
    const uint32_t r = gpioReserved();
    xw(gpio, r | (high ? kDatDirMask : (kDatDirOut | kDatDirMask | kDatValMask)));
    (void)xr(gpio);
}

static bool gpioGetScl() {
    const uint32_t r = gpioReserved();
    xw(gpio, r | kClkDirMask);
    xw(gpio, r);
    const uint32_t v = xr(gpio);
    return v != 0xffffffffu && (v & kClkValIn) != 0u;
}

static bool gpioGetSda() {
    const uint32_t r = gpioReserved();
    xw(gpio, r | kDatDirMask);
    xw(gpio, r);
    const uint32_t v = xr(gpio);
    return v != 0xffffffffu && (v & kDatValIn) != 0u;
}

static bool gpioWaitSclHigh() {
    for (unsigned i = 0; i < 200u; ++i) {
        if (gpioGetScl()) return true;
        IODelay(10);
    }
    return false;
}

static void gpioRecover() {
    if (xr(gpio) == 0xffffffffu) return;
    xw(ctl, 0u);
    (void)xr(ctl);
    gpioSetSda(true);
    gpioSetScl(true);
    IODelay(10);
    for (unsigned i = 0; i < 9u; ++i) {
        gpioSetScl(false);
        IODelay(10);
        gpioSetScl(true);
        (void)gpioWaitSclHigh();
        IODelay(10);
        if (gpioGetSda()) break;
    }
    gpioSetSda(false);
    IODelay(10);
    gpioSetScl(true);
    (void)gpioWaitSclHigh();
    IODelay(10);
    gpioSetSda(true);
    IODelay(10);
}

static bool gpioI2cStart() {
    gpioSetSda(true);
    IODelay(5);
    gpioSetScl(true);
    if (!gpioWaitSclHigh()) return false;
    IODelay(5);
    gpioSetSda(false);
    IODelay(5);
    gpioSetScl(false);
    IODelay(5);
    return true;
}

static void gpioI2cStop() {
    gpioSetSda(false);
    IODelay(5);
    gpioSetScl(true);
    (void)gpioWaitSclHigh();
    IODelay(5);
    gpioSetSda(true);
    IODelay(10);
}

static bool gpioI2cWriteByte(uint8_t b) {
    for (int bit = 7; bit >= 0; --bit) {
        gpioSetSda(((b >> bit) & 1u) != 0u);
        IODelay(5);
        gpioSetScl(true);
        if (!gpioWaitSclHigh()) return false;
        IODelay(5);
        gpioSetScl(false);
        IODelay(5);
    }
    gpioSetSda(true);
    IODelay(5);
    gpioSetScl(true);
    if (!gpioWaitSclHigh()) return false;
    IODelay(5);
    const bool ack = !gpioGetSda();
    gpioSetScl(false);
    IODelay(5);
    return ack;
}

static bool gpioI2cReadByte(bool ack, uint8_t &out) {
    gpioSetSda(true);
    uint8_t v = 0u;
    for (int bit = 7; bit >= 0; --bit) {
        IODelay(5);
        gpioSetScl(true);
        if (!gpioWaitSclHigh()) return false;
        IODelay(5);
        if (gpioGetSda()) v |= (uint8_t)(1u << bit);
        gpioSetScl(false);
    }
    gpioSetSda(!ack);
    IODelay(5);
    gpioSetScl(true);
    if (!gpioWaitSclHigh()) return false;
    IODelay(5);
    gpioSetScl(false);
    gpioSetSda(true);
    IODelay(5);
    out = v;
    return true;
}

static Result gpioReadEdidBlock(uint8_t *dst, unsigned index) {
    if (!connected()) return Absent;
    if (index >= 4u) return Invalid;
    if (xr(gpio) == 0xffffffffu) return BusError;
    xw(ctl, 0u);
    (void)xr(ctl);
    const unsigned seg = index >> 1;
    const unsigned sub = index & 1u;
    if (seg > 0u) {
        if (!gpioI2cStart() || !gpioI2cWriteByte(0x60u) || !gpioI2cWriteByte((uint8_t)seg)) {
            gpioI2cStop();
            return connected() ? BusError : Absent;
        }
    }
    if (!gpioI2cStart() || !gpioI2cWriteByte(0xa0u) || !gpioI2cWriteByte((uint8_t)(sub * 128u))) {
        gpioI2cStop();
        return connected() ? BusError : Absent;
    }
    if (!gpioI2cStart() || !gpioI2cWriteByte(0xa1u)) {
        gpioI2cStop();
        return connected() ? BusError : Absent;
    }
    uint8_t sum = 0u;
    for (unsigned i = 0; i < 128u; ++i) {
        if (!connected() || !gpioI2cReadByte(i < 127u, dst[i])) {
            gpioI2cStop();
            return connected() ? Timeout : Absent;
        }
        sum = (uint8_t)(sum + dst[i]);
    }
    gpioI2cStop();
    if (!connected()) return Absent;
    return sum ? Invalid : Ok;
}

static bool gpioScdcRead(uint8_t reg, uint8_t &val) {
    if (!connected() || xr(gpio) == 0xffffffffu) return false;
    xw(ctl, 0u);
    (void)xr(ctl);
    bool ok = gpioI2cStart() && gpioI2cWriteByte(0xa8u) && gpioI2cWriteByte(reg) &&
              gpioI2cStart() && gpioI2cWriteByte(0xa9u) && gpioI2cReadByte(false, val);
    gpioI2cStop();
    return ok && connected();
}

static bool gpioScdcWrite(uint8_t reg, uint8_t val) {
    if (!connected() || xr(gpio) == 0xffffffffu) return false;
    xw(ctl, 0u);
    (void)xr(ctl);
    bool ok = gpioI2cStart() && gpioI2cWriteByte(0xa8u) && gpioI2cWriteByte(reg) && gpioI2cWriteByte(val);
    gpioI2cStop();
    return ok && connected();
}

static Result wait(uint32_t mask, unsigned &ticks) {
    while (ticks) {
        uint32_t v = xr(status);
        if (v == 0xffffffffu || (v & satoer)) return BusError;
        if ((v & mask) == mask) return Ok;
        --ticks;
        IODelay(10);
    }
    return Timeout;
}

static bool resetBus() {
    if (xr(status) == 0xffffffffu) return false;
    xw(ctl + 16u, 0u);
    xw(ctl + 32u, 0u);
    xw(ctl, 2u);
    auto waitIdle = []() {
        for (unsigned i = 0; i < 1000u && (xr(status) & active); ++i) IODelay(10);
    };
    // Busy without a NAK (after a NAK the controller stops by itself): end the cycle, in the wait phase and also in the middle
    // of a read that nobody finished (status 0x8a04, seen for hours on 2026-12-27; the clear below does not end that one).
    // Pins first, then STOP, then the clear: libgfxinit change 32730, "Rework GMBUS reset procedure".
    if ((xr(status) & (active | satoer)) == active) xw(cmd, (1u << 30) | (4u << 25)); // STOP
    waitIdle();
    if (xr(status) & active) { xw(cmd, (1u << 30) | (4u << 25)); waitIdle(); }
    auto pulseClear = []() {
        xw(cmd, 1u << 31); // GMBUS_SW_CLR_INT
        (void)xr(cmd);
        IODelay(20);
        xw(cmd, 0u);
        (void)xr(cmd);
        xw(ctl, 0u);
        (void)xr(ctl);
        for (unsigned i = 0; i < 200u && (xr(status) & dirtyStatus); ++i) IODelay(10);
    };
    pulseClear();
    if (xr(status) != 0xffffffffu &&
        (xr(ctl) || xr(ctl + 16u) || xr(ctl + 32u) || (xr(status) & (dirtyStatus | stallTimeout)))) {
        gpioRecover();
        xw(ctl + 16u, 0u);
        xw(ctl + 32u, 0u);
        xw(ctl, 2u);
        waitIdle();
        pulseClear();
    }
    const uint32_t s = xr(status);
    return s != 0xffffffffu && !xr(ctl) && !xr(ctl + 16u) && !xr(ctl + 32u) && !(s & dirtyStatus);
}

static Result finishTransfer(Result r) {
    if (xr(status) == 0xffffffffu) return BusError;
    if (xr(ctl) & (1u << 6)) xw(ctl, 2u); // drop GMBUS_BYTE_CNT_OVERRIDE before STOP
    if (r == Ok) {
        xw(cmd, (1u << 30) | (4u << 25)); // STOP
        unsigned idle = 1000u;
        while (idle && (xr(status) & active)) { --idle; IODelay(10); }
        if (!idle) r = Timeout;
    }
    const uint32_t s = xr(status);
    if (s == 0xffffffffu) return BusError;
    if (s & satoer) r = BusError;
    if (r != Ok || (s & dirtyStatus)) (void)resetBus();
    else { xw(ctl, 0u); (void)xr(ctl); }
    return r;
}

// GMBUS status of the last HDCP transfer, taken before any reset or STOP (diagnostic only).
static uint32_t hdcpGmbus;
static Result endHdcp(Result r) {
    hdcpGmbus = xr(status);
    return finishTransfer(r);
}

static bool beginHdcp(bool burst) {
    hdcpGmbus = xr(status);
    if (!connected()) return false;
    if (xr(ctl) || xr(ctl + 16u) || xr(ctl + 32u) || (xr(status) & dirtyStatus)) {
        if (!resetBus()) return false;
    }
    xw(ctl, 2u | (burst ? (1u << 6) : 0u));
    return true;
}

static bool scdcRead(uint8_t reg, uint8_t &val) {
    if (!connected()) return false;
    bool gmbusOk = true;
    if (xr(ctl) || xr(ctl + 16u) || xr(ctl + 32u) || (xr(status) & dirtyStatus)) {
        gmbusOk = resetBus();
    }
    if (gmbusOk) {
        xw(ctl, 2u);
        xw(cmd, (1u << 30) | (3u << 25) | (1u << 16) | (uint32_t(reg) << 8) | (0x54u << 1) | 1u);
        unsigned ticks = 2000u;
        Result r = wait(active | ready, ticks);
        if (r == Ok) {
            val = (uint8_t)(xr(data) & 0xffu);
            r = wait(waitPhase, ticks);
        }
        r = finishTransfer(r);
        if (r == Ok && connected()) return true;
    }
    if (!connected()) return false;
    gpioRecover();
    return gpioScdcRead(reg, val);
}

static bool scdcWrite(uint8_t reg, uint8_t val) {
    if (!connected()) return false;
    bool gmbusOk = true;
    if (xr(ctl) || xr(ctl + 16u) || xr(ctl + 32u) || (xr(status) & dirtyStatus)) {
        gmbusOk = resetBus();
    }
    if (gmbusOk) {
        xw(ctl, 2u);
        xw(data, (uint32_t)reg | ((uint32_t)val << 8));
        xw(cmd, (1u << 30) | (1u << 25) | (2u << 16) | (0x54u << 1));
        unsigned ticks = 2000u;
        Result r = wait(waitPhase, ticks);
        r = finishTransfer(r);
        if (r == Ok && connected()) return true;
    }
    if (!connected()) return false;
    gpioRecover();
    return gpioScdcWrite(reg, val);
}

static bool setSinkScrambling(bool enable) {
    if (!connected()) return false;
    uint8_t cfg = 0u;
    (void)scdcRead(0x20u, cfg);
    if (enable) cfg |= 0x02u;
    else cfg &= (uint8_t)~0x02u;
    if (!scdcWrite(0x20u, cfg)) return false;
    IOSleep(2);
    if (enable) cfg |= 0x01u;
    else cfg &= (uint8_t)~0x01u;
    if (scdcWrite(0x20u, cfg) && connected()) return true;
    if (enable) (void)scdcWrite(0x20u, 0x00u);
    return false;
}

static bool hdcpRead(uint8_t regOffset, uint8_t *dst, uint32_t len) {
    const bool burst = len > 511u;
    if (!dst || !len || len > 767u || !beginHdcp(burst)) return false;
    // At exactly 512 bytes the controller needs one extra byte, discarded below.
    uint32_t rem = len == 512u ? 513u : len;
    const uint32_t progSize = burst ? rem % 256u + 256u : rem;
    xw(cmd, (1u << 30) | (3u << 25) | (progSize << 16) |
            (uint32_t(regOffset) << 8) | (0x3au << 1) | 1u);
    unsigned ticks = 9000u;
    while (rem) {
        if (!connected()) { endHdcp(Absent); return false; }
        Result r = wait(active | ready, ticks);
        if (r != Ok) { endHdcp(r); return false; }
        uint32_t word = xr(data);
        for (unsigned j = 0; j < 4u && rem; ++j, --rem) {
            if (len) { *dst++ = uint8_t(word >> (8u * j)); --len; }
        }
        if (burst && rem == progSize - 4u) xw(ctl, 2u);
    }
    if (!connected()) { endHdcp(Absent); return false; }
    return endHdcp(wait(waitPhase, ticks)) == Ok && connected();
}

static bool hdcpWrite(uint8_t regOffset, const uint8_t *src, uint32_t len) {
    if (!src || !len || len > 510u || !beginHdcp(false)) return false;
    unsigned ticks = 6000u;
    for (unsigned i = 0; i <= len; i += 4u) {
        if (!connected()) { endHdcp(Absent); return false; }
        if (i) {
            Result r = wait(active | ready, ticks);
            if (r != Ok) { endHdcp(r); return false; }
        }
        uint32_t word = 0;
        for (unsigned j = 0; j < 4u && i + j <= len; ++j)
            word |= uint32_t(i + j ? *src++ : regOffset) << (8u * j);
        xw(data, word);
        if (!i) xw(cmd, (1u << 30) | (1u << 25) | ((len + 1u) << 16) | (0x3au << 1));
    }
    if (!connected()) { endHdcp(Absent); return false; }
    return endHdcp(wait(waitPhase, ticks)) == Ok && connected();
}

static Result block(uint8_t *dst, unsigned index) {
    if (!connected()) return Absent;
    if (index >= 4u) return Invalid;
    Result r = Ok;
    bool gmbusReady = true;
    if (xr(ctl) || xr(ctl + 16u) || xr(ctl + 32u) || (xr(status) & dirtyStatus)) {
        if (!resetBus()) { gmbusReady = false; r = Busy; }
    }
    if (gmbusReady) {
        // On this MTL controller HW_RDY stays high while idle (0x8800), even after a data read.
        // Only consume words with ACTIVE asserted after START.
        xw(ctl, 2u); // GMBUS_PIN_2_BXT
        unsigned ticks = 4000u;
        const unsigned seg = index >> 1;
        const unsigned sub = index & 1u;
        if (seg > 0u) {
            // E-DDC segment pointer write to I2C address 0x30 (1 byte = segment), WAIT phase before repeated START.
            xw(data, seg);
            xw(cmd, (1u << 30) | (1u << 25) | (1u << 16) | (0x30u << 1));
            r = wait(waitPhase, ticks);
        }
        uint8_t sum = 0;
        if (r == Ok) {
            // Indexed 128-byte read from address 0x50, separate STOP as in i915.
            xw(cmd, (1u << 30) | (3u << 25) | (128u << 16) | (sub << 15) | (0x50u << 1) | 1u);
            for (unsigned i = 0; i < 128u; i += 4u) {
                r = wait(active | ready, ticks);
                if (r != Ok) break;
                uint32_t word = xr(data);
                for (unsigned j = 0; j < 4u; ++j) {
                    dst[i + j] = (uint8_t)(word >> (8u * j));
                    sum = (uint8_t)(sum + dst[i + j]);
                }
            }
            if (r == Ok) r = wait(waitPhase, ticks);
        }
        r = finishTransfer(r);
        if (r == Ok) {
            if (!connected()) return Absent;
            return sum ? Invalid : Ok;
        }
    }
    if (!connected()) return Absent;
    if (r == Busy || r == Timeout || r == BusError) {
        gpioRecover();
        return gpioReadEdidBlock(dst, index);
    }
    return r;
}

// Reads 128B..512B EDID into dst[0..maxBytes-1], writing actual valid byte count into outLen.
static Result readEdid(uint8_t *dst, unsigned maxBytes, unsigned &outLen) {
    outLen = 0u;
    if (!dst || maxBytes < 128u) return Invalid;
    Result r = block(dst, 0u);
    if (r != Ok) return r;
    if (dst[0] != 0u || dst[7] != 0u) return Invalid;
    for (unsigned i = 1u; i <= 6u; ++i) if (dst[i] != 255u) return Invalid;
    outLen = 128u;
    const unsigned extCount = dst[126];
    if (extCount == 0u) return Ok;
    if (maxBytes < 256u) {
        dst[126] = 0u;
        uint8_t sum = 0u;
        for (unsigned i = 0; i < 127u; ++i) sum = (uint8_t)(sum + dst[i]);
        dst[127] = (uint8_t)(0u - sum);
        return Ok;
    }
    unsigned loadedBlocks = 2u;
    r = block(dst + 128u, 1u);
    if (r == Invalid) {
        // Read twice the same: not the cable. KVM switches change a CTA block and leave its checksum as it was, Linux takes it
        // (drm_edid.c, edid_block_status_valid); the checksum is put right for macOS. Any other bad block is left out.
        uint8_t first[128];
        for (unsigned i = 0; i < 128u; ++i) first[i] = dst[128u + i];
        r = block(dst + 128u, 1u);
        uint8_t sum = 0u;
        bool same = r == Invalid;
        for (unsigned i = 0; i < 128u; ++i) { sum = (uint8_t)(sum + first[i]); same = same && first[i] == dst[128u + i]; }
        if (same) {
            r = Ok;
            if (first[0] == 2u) dst[255] = (uint8_t)(dst[255] - sum);
            else loadedBlocks = 1u;
        }
    }
    if (r != Ok) { outLen = 0u; return r; }
    outLen = loadedBlocks * 128u;
    if (extCount == 1u && loadedBlocks == 2u) return Ok;
    unsigned targetBlocks = extCount + 1u;
    if (targetBlocks > 4u) targetBlocks = 4u;
    if (targetBlocks * 128u > maxBytes) targetBlocks = maxBytes / 128u;
    for (unsigned b = 2u; b < targetBlocks && loadedBlocks == b; ++b) {
        Result eb = block(dst + b * 128u, b);
        if (eb != Ok) break;
        loadedBlocks = b + 1u;
        outLen = loadedBlocks * 128u;
    }
    if (loadedBlocks < extCount + 1u) {
        // Sanitize base EDID extension count & checksum so advertised block count matches loaded blocks.
        dst[126] = (uint8_t)(loadedBlocks - 1u);
        uint8_t sum = 0u;
        for (unsigned i = 0; i < 127u; ++i) sum = (uint8_t)(sum + dst[i]);
        dst[127] = (uint8_t)(0u - sum);
    }
    return Ok;
}

// Backwards-compatible 256B signature.
static Result read(uint8_t (&edid)[256]) {
    unsigned len = 0u;
    return readEdid(edid, sizeof(edid), len);
}

} // namespace HdmiB

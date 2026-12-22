#pragma once
// ThinkBook 21LD VBT child 2. DDI B HPD is a level on SDEISR (0xc4000) bit 17 (0x20000).
// Supports 128B..512B EDID (blocks 0..1 via 0x50, blocks 2..3 via E-DDC segment 0x30 with 256B fallback).
namespace HdmiB {
constexpr uint32_t hpd = 0xc4000, ctl = 0xc5100, cmd = ctl + 4, status = ctl + 8, data = ctl + 12;
constexpr uint32_t active = 1u << 9, ready = 1u << 11, waitPhase = 1u << 14, error = (1u << 10) | (1u << 13);
enum Result { Ok, Absent, Busy, Timeout, BusError, Invalid, MoreBlocks };

static bool connected() {
    uint32_t v = xr(hpd);
    return v != 0xffffffffu && (v & (1u << 17)) != 0u;
}

static Result wait(uint32_t mask, unsigned &ticks) {
    while (ticks) {
        uint32_t v = xr(status);
        if (v & error) return BusError;
        if ((v & mask) == mask) return Ok;
        --ticks;
        IODelay(10);
    }
    return Timeout;
}

static Result block(uint8_t *dst, unsigned index) {
    if (!connected()) return Absent;
    if (index >= 4u) return Invalid;
    if (xr(ctl) || xr(ctl + 16) || xr(ctl + 32)) return Busy;
    uint32_t s = xr(status);
    if (s & (active | error | waitPhase)) return Busy;
    // On this MTL controller HW_RDY stays high while idle (0x8800), even after a data read.
    // Only consume words with ACTIVE asserted after START.
    xw(ctl, 2u); // GMBUS_PIN_2_BXT
    unsigned ticks = 4000u;
    Result r = Ok;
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
    if (r == Ok) xw(cmd, (1u << 30) | (4u << 25)); // STOP
    unsigned idle = 1000u;
    while (idle && (xr(status) & active)) { --idle; IODelay(10); }
    if (!idle) r = Timeout;
    if (xr(status) & error) r = BusError;
    if (r != Ok) { xw(cmd, 1u << 31); xw(cmd, 0u); }
    xw(ctl, 0u);
    if (r != Ok) return r;
    if (!connected()) return Absent;
    return sum ? Invalid : Ok;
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
    r = block(dst + 128u, 1u);
    if (r != Ok) { outLen = 0u; return r; }
    outLen = 256u;
    if (extCount == 1u) return Ok;
    unsigned targetBlocks = extCount + 1u;
    if (targetBlocks > 4u) targetBlocks = 4u;
    if (targetBlocks * 128u > maxBytes) targetBlocks = maxBytes / 128u;
    unsigned loadedBlocks = 2u;
    for (unsigned b = 2u; b < targetBlocks; ++b) {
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

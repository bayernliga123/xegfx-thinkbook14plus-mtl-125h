#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <vector>

// Host ASan/UBSan test for XeGfxIntelFB LinkEngine + Plane cold-boot & post-S0ix/DC5 HDMI hotplug.
static std::map<unsigned, unsigned> mmio;
static uint8_t c10Mem[2][4096];
static bool hpdState = true;
static int socReadyCountdown = 0;
static bool faultDbufS2 = false;
static unsigned gmbusClearCount = 0;
static bool gmbusDropHpdOnRead = false;
static bool gmbusForceStuck = false; static bool gmbusNeedsStop = false;
static uint8_t fakeEdid[256];
static unsigned gmbusWordIdx = 0;
static unsigned gmbusReadSub = 0;
static unsigned gmbusSlaveAddr = 0;
static bool nackScrambling = false;
static unsigned badAnswerAt = 0u, badAnswers = 0u;   // the PHY answers this and the following messages with an error
static unsigned failReadReg = 0u, failReadNumber = 0u;
static uint8_t scdcReg20 = 0;
static std::vector<uint8_t> scdcWrites;
static uint32_t hwEldBuf[21] = {};
static unsigned hwEldWriteCount = 0;
struct AudTraceEvent {
    unsigned reg;
    unsigned val;
    unsigned pipeBState;
    unsigned frameCount;
};
static std::vector<AudTraceEvent> audTrace;

// Simulated GPIOC (0xc5018) I2C slave (EDID 0x50 + SCDC 0x54) and stuck-SDA recovery state.
struct FakeGpioI2c {
    bool hostSclHigh = true;
    bool hostSdaHigh = true;
    bool slaveSdaLow = false;
    unsigned stuckClocks = 0;
    unsigned sclRiseCount = 0;
    enum { Idle, Addr, Reg, DataW, DataR } phase = Idle;
    uint8_t shift = 0;
    int bitPos = 0;
    bool ackPending = false;
    bool inAck = false;
    bool masterAcked = false;
    uint8_t addrByte = 0;
    uint8_t curOff = 0;
    uint8_t curReg = 0;

    void reset() {
        hostSclHigh = true;
        hostSdaHigh = true;
        slaveSdaLow = false;
        stuckClocks = 0;
        sclRiseCount = 0;
        phase = Idle;
        shift = 0;
        bitPos = 0;
        ackPending = false;
        inAck = false;
        addrByte = 0;
        curOff = 0;
        curReg = 0;
    }

    bool sdaLine() const { return hostSdaHigh && !slaveSdaLow && stuckClocks == 0; }
    bool sclLine() const { return hostSclHigh; }

    void onWrite(uint32_t v) {
        const bool prevScl = hostSclHigh;
        const bool prevSda = hostSdaHigh;
        if (v & (1u << 0)) hostSclHigh = !(v & (1u << 1));
        if (v & (1u << 8)) hostSdaHigh = !(v & (1u << 9));

        if (prevScl && hostSclHigh && prevSda && !hostSdaHigh && stuckClocks == 0) {
            // START condition
            phase = Addr;
            shift = 0;
            bitPos = 0;
            ackPending = false;
            inAck = false;
            slaveSdaLow = false;
            return;
        }
        if (prevScl && hostSclHigh && !prevSda && hostSdaHigh && stuckClocks == 0) {
            // STOP condition
            phase = Idle;
            slaveSdaLow = false;
            ackPending = false;
            inAck = false;
            return;
        }
        if (!prevScl && hostSclHigh) {
            // SCL rising edge
            sclRiseCount++;
            if (stuckClocks > 0) {
                --stuckClocks;
                return;
            }
            if (phase == Idle) return;
            if (inAck) {
                if (phase == DataR) {
                    masterAcked = !hostSdaHigh;
                    if (!masterAcked) phase = Idle;
                }
                return;
            }
            if (phase == Addr || phase == Reg || phase == DataW) {
                shift = (uint8_t)((shift << 1) | (hostSdaHigh ? 1u : 0u));
                if (++bitPos == 8) {
                    if (phase == Addr) {
                        addrByte = shift;
                        ackPending = true;
                    } else if (phase == Reg) {
                        if (addrByte == 0xa0u) curOff = shift;
                        else curReg = shift;
                        ackPending = true;
                    } else if (phase == DataW) {
                        if (addrByte == 0xa8u && curReg == 0x20u) {
                            if (nackScrambling && shift == 3u) { bitPos = 0; return; }
                            scdcReg20 = shift;
                            scdcWrites.push_back(shift);
                        }
                        ackPending = true;
                    }
                    bitPos = 0;
                }
            }
        } else if (prevScl && !hostSclHigh) {
            // SCL falling edge
            if (stuckClocks > 0) return;
            if (phase == Idle) return;
            if (ackPending) {
                ackPending = false;
                inAck = true;
                slaveSdaLow = (phase != Addr) || (addrByte == 0xa0u || addrByte == 0xa1u || addrByte == 0xa8u || addrByte == 0xa9u);
                return;
            }
            if (inAck) {
                slaveSdaLow = false;
                inAck = false;
                if (phase == Addr) {
                    if (addrByte == 0xa0u || addrByte == 0xa8u) phase = Reg;
                    else if (addrByte == 0xa1u || addrByte == 0xa9u) {
                        phase = DataR;
                        shift = (addrByte == 0xa1u) ? fakeEdid[curOff & 0xffu] : scdcReg20;
                        bitPos = 0;
                        slaveSdaLow = ((shift & 0x80u) == 0u);
                    } else phase = Idle;
                } else if (phase == Reg) {
                    phase = DataW;
                } else if (phase == DataR && masterAcked) {
                    masterAcked = false;
                    curOff++;
                    shift = (addrByte == 0xa1u) ? fakeEdid[curOff & 0xffu] : scdcReg20;
                    bitPos = 0;
                    slaveSdaLow = ((shift & 0x80u) == 0u);
                }
                return;
            }
            if (phase == DataR) {
                if (bitPos < 7) {
                    ++bitPos;
                    slaveSdaLow = (((shift >> (7 - bitPos)) & 1u) == 0u);
                } else {
                    slaveSdaLow = false; // release SDA for master ACK/NACK
                    inAck = true;
                }
            }
        }
    }
};
static FakeGpioI2c fakeGpio;

static void initHardware(bool postDc5, unsigned buf2Init = 0xfc220020u) {
    mmio.clear();
    memset(c10Mem, 0, sizeof(c10Mem));
    hpdState = true;
    socReadyCountdown = postDc5 ? 3 : 0;
    faultDbufS2 = false;
    gmbusClearCount = 0;
    gmbusDropHpdOnRead = false;
    gmbusForceStuck = false;
    gmbusWordIdx = 0;
    gmbusReadSub = 0;
    gmbusSlaveAddr = 0;
    scdcReg20 = 0;
    scdcWrites.clear();
    memset(hwEldBuf, 0, sizeof(hwEldBuf));
    hwEldWriteCount = 0;
    audTrace.clear();
    fakeGpio.reset();
    memset(fakeEdid, 0, sizeof(fakeEdid));
    fakeEdid[0] = 0x00; fakeEdid[7] = 0x00;
    for (int i = 1; i <= 6; ++i) fakeEdid[i] = 0xff;
    uint8_t sum = 0;
    for (int i = 0; i < 127; ++i) sum = (uint8_t)(sum + fakeEdid[i]);
    fakeEdid[127] = (uint8_t)(0u - sum);
    mmio[0xc5018u] = (1u << 4) | (1u << 12);
    mmio[0xc5100u] = 0u;
    mmio[0xc5104u] = 0u;
    mmio[0xc5108u] = 0x8800u; // HW_RDY high while idle
    mmio[0xc510cu] = 0u;
    mmio[0xc5110u] = 0u;
    mmio[0xc5120u] = 0u;
    mmio[0x61200u] = 0u;

    // Pipe A eDP 90 Hz (must never be written)
    mmio[0x70008u] = 0xc0000000u;
    mmio[0x60400u] = 0x8a010006u;
    mmio[0x64000u] = 0x80000006u;
    mmio[0x46140u] = 0x10000000u;
    mmio[0x46070u] = 0xc0000010u;
    mmio[0x640e0u] = 0xf0008400u;
    mmio[0x46000u] = 0x380264u;
    mmio[0x45504u] = 0u;

    // Power wells + fuse + DBUF slices
    mmio[0x45404u] = 0x0c03u;
    mmio[0x42000u] = 0u;
    mmio[0x45008u] = 0xc040c000u;
    mmio[0x44fe8u] = 0xc040c000u;
    mmio[0x44300u] = postDc5 ? 0u : 0xc040c000u;
    mmio[0x44304u] = postDc5 ? 0u : 0xc040c000u;
    mmio[0x7027cu] = 0x07ff0000u;
    mmio[0x4438cu] = 0x1c022800u;

    // PMDEMAND
    mmio[0x45230u] = 0xffff0072u;
    mmio[0x45234u] = 0x1341b023u;
    mmio[0x46440u] = 0u;

    // Port B / C10 PHY
    mmio[0x64100u] = 0x80u;
    mmio[0x64104u] = postDc5 ? 0x00000080u : 0x01f09080u;
    mmio[0x64108u] = buf2Init;
    mmio[0x6410cu] = postDc5 ? 0x00000102u : 0u;
    mmio[0x64130u] = 0u;
    mmio[0x641d8u] = postDc5 ? 0u : 0x100u;
    mmio[0x641dcu] = postDc5 ? 0u : 0x100u;
    mmio[0x641e0u] = postDc5 ? 0u : 2u;
    mmio[0x46144u] = 0u;
    mmio[0x71030u] = postDc5 ? 0u : 0x01000080u;
    mmio[0x7103cu] = 0x80000101u; // PIPE_MBUS_DBOX_CTL_B (bit 31 preserved, low fields non-MTL default)
    mmio[0x71188u] = 0u;
    mmio[0x71040u] = 50u;
    mmio[0x44418u] = 0u; // GEN8_DE_PIPE_IIR(PIPE_B)

    // Display 14 Audio initial states
    mmio[0x65ea0u] = 0u;
    mmio[0x65ea4u] = 0u;
    mmio[0x65900u] = 0x00000002u;
    mmio[0x48414u] = 0x00000005u; // non-enable low bits preserved on restore
    mmio[0x650c0u] = 0x00000001u; // bit 0 (Pipe A) must remain untouched
    mmio[0x65100u] = 0x00000008u; // DISABLE_NCTS initially set
    mmio[0x65128u] = (1u << 20) | (1u << 21) | 0x123u; // manual M/CTS initially set
    mmio[0x651b4u] = (21u << 10); // 21-dword (84-byte) HW ELD buffer
}

static uint32_t xr(unsigned r) {
    if (r == failReadReg && failReadNumber && !--failReadNumber) return 0xffffffffu;
    if (r == 0xc4000u) return hpdState ? (1u << 17) : 0u;
    if (r == 0xc5018u) {
        uint32_t v = mmio[r] & ~((1u << 4) | (1u << 12));
        if (fakeGpio.sclLine()) v |= (1u << 4);
        if (fakeGpio.sdaLine()) v |= (1u << 12);
        return v;
    }
    if (r == 0xc510cu) {
        if (gmbusDropHpdOnRead && gmbusWordIdx == 1u) hpdState = false;
        if (gmbusSlaveAddr == 0x54u) {
            mmio[0xc5108u] = (mmio[0xc5108u] & ~(1u << 11)) | (1u << 14);
            return scdcReg20;
        }
        uint32_t w = 0u;
        for (unsigned j = 0; j < 4u; ++j) {
            unsigned idx = gmbusReadSub * 128u + gmbusWordIdx * 4u + j;
            if (idx < sizeof(fakeEdid)) w |= (uint32_t)fakeEdid[idx] << (8u * j);
        }
        gmbusWordIdx++;
        if (gmbusWordIdx >= 32u) {
            mmio[0xc5108u] = (mmio[0xc5108u] & ~(1u << 11)) | (1u << 14); // WAIT_PHASE
        }
        return w;
    }
    if (r == 0x64104u && socReadyCountdown > 0) {
        if (--socReadyCountdown == 0) mmio[r] |= (1u << 24);
    }
    return mmio[r];
}

static std::vector<unsigned> cscWrites;
static int expectedQ = -1; // 0 for DVI
static unsigned expectedYq;

static void checkRangeAtPlaneEnable() {
    const bool narrow = expectedQ == 1;
    const unsigned order[] = {0x49168,0x4916c,0x49170, 0x49150,0x49154,0x49158,
                              0x4915c,0x49160,0x49164, 0x49174,0x49178,0x4917c, 0x49128};
    const unsigned values[] = {0,0,0, 0x0db00000,0,0x0db0,0,0,0x0db00000, 0x100,0x100,0x100, 0x40000000};
    assert(cscWrites.size() == (narrow ? 13u : 1u));
    if (narrow) {
        for (unsigned i = 0; i < 13; ++i)
            assert(cscWrites[i] == order[i] && mmio[order[i]] == values[i]);
    } else {
        assert(cscWrites[0] == 0x49128 && mmio[0x49128] == 0);
    }
    assert(bool(mmio[0x61200] & 0x1000) == (expectedQ != 0));
    if (expectedQ) {
        assert(mmio[0x61220] == 0x000d0282);
        assert(((mmio[0x61224] >> 26) & 3) == unsigned(expectedQ));
        assert(((mmio[0x61228] >> 14) & 3) == expectedYq);
        uint8_t sum = 0;
        for (unsigned i = 0; i < 32; ++i) sum += mmio[0x61220 + (i & ~3u)] >> (8 * (i % 4));
        assert(!sum);
    }
    expectedQ = -1;
}

static void xw(unsigned r, unsigned v) {
#ifdef HDMI_RECORD_WRITE
    recordWrite(r, v);
#endif
    assert(r < 0x49010 || r > 0x4907c); // no Pipe A CSC writes
    if (expectedQ >= 0) {
        if (r >= 0x49110 && r <= 0x4917c) cscWrites.push_back(r);
        if (r == 0x71180 && (v & 0x80000000)) checkRangeAtPlaneEnable();
    }
    assert(r != 0x70008u && r != 0x60400u && r != 0x640e0u && r != 0x46000u && r != 0x7003cu);

    if (r == 0x65ea0u || r == 0x65ea4u || r == 0x65900u || r == 0x48414u ||
        r == 0x650c0u || r == 0x65100u || r == 0x65128u || r == 0x651b4u || r == 0x71008u) {
        audTrace.push_back({r, v, mmio[0x71008u], mmio[0x71040u]});
    }
    if (r == 0x65150u) {
        const unsigned idx = (mmio[0x651b4u] >> 5) & 0x1fu;
        if (idx < 21u) hwEldBuf[idx] = v;
        ++hwEldWriteCount;
        const unsigned nextIdx = (idx + 1u) % 21u;
        mmio[0x651b4u] = (mmio[0x651b4u] & ~(0x1fu << 5)) | (nextIdx << 5);
        return;
    }

    if (r == 0xc5018u) {
        fakeGpio.onWrite(v);
        mmio[r] = v & ((1u << 5) | (1u << 13));
        return;
    }
    if (r == 0xc5104u) {
        if ((v & (1u << 31)) && gmbusNeedsStop) {
            gmbusClearCount++; // a cycle that is still running survives the clear
        } else if (v & (1u << 31)) {
            gmbusClearCount++;
            if (!gmbusForceStuck && fakeGpio.stuckClocks == 0)
                mmio[0xc5108u] = 0x8800u;
        } else if ((v & (1u << 30)) && ((v >> 25) & 7u) == 4u) {
            if (gmbusNeedsStop && (mmio[0xc5100u] & 7u)) { gmbusNeedsStop = false; mmio[0xc5108u] &= ~(1u << 11); }
            if (!gmbusNeedsStop && !gmbusForceStuck && fakeGpio.stuckClocks == 0)
                mmio[0xc5108u] &= ~((1u << 9) | (1u << 14));
        } else if (v & (1u << 30)) {
            if (gmbusNeedsStop) {
                // busy: a new cycle is not accepted
            } else if (gmbusForceStuck) {
                mmio[0xc5108u] = (1u << 9) | (1u << 13);
            } else {
                gmbusWordIdx = 0u;
                gmbusSlaveAddr = (v >> 1) & 0x7fu;
                gmbusReadSub = (v >> 15) & 1u;
                if (gmbusSlaveAddr == 0x54u && !(v & 1u)) {
                    uint32_t d = mmio[0xc510cu];
                    if ((d & 0xffu) == 0x20u) {
                        scdcReg20 = (uint8_t)((d >> 8) & 0xffu);
                        scdcWrites.push_back(scdcReg20);
                    }
                    mmio[0xc5108u] = (1u << 9) | (1u << 14);
                } else {
                    mmio[0xc5108u] = (1u << 9) | (1u << 11); // ACTIVE | HW_RDY
                }
            }
        }
        mmio[r] = v;
        return;
    }
    if (r == 0x45404u) {
        unsigned st = v & ~0x5004u;
        if (st & 2u) st |= 1u;
        if (st & 0x800u) st |= 0x400u;
        if (st & 8u) { st |= 4u; mmio[0x42000u] |= (1u << 25); }
        else mmio[0x42000u] &= ~(1u << 25);
        if (st & 0x2000u) { st |= 0x1000u; mmio[0x42000u] |= (1u << 20); }
        else mmio[0x42000u] &= ~(1u << 20);
        if (st & 0x8000u) st |= 0x4000u;
        mmio[r] = st;
        return;
    }
    if (r == 0x44300u || r == 0x44304u) {
        if (r == 0x44300u && faultDbufS2 && (v & 0x80000000u)) {
            mmio[r] = v & ~0x40000000u;
            return;
        }
        mmio[r] = (v & 0x80000000u) ? (v | 0x40000000u) : (v & ~0x40000000u);
        return;
    }
    if (r == 0x641e0u) {
        if (v & (1u << 31)) v |= (1u << 30) | (1u << 29) | (1u << 28);
        else if (v & (1u << 29)) v |= (1u << 28);
        mmio[r] = v;
        return;
    }
    if (r == 0x64108u) {
        if (v & 0x03000000u) {
            unsigned st = (v >> 16) & 0xffu;
            v &= ~0x03000000u;
            v = (v & ~0xff00u) | (st << 8);
        }
        if (v & 0xc0000000u) v |= 0x30000000u;
        else v &= ~0x30000000u;
        mmio[r] = v;
        return;
    }
    if (r == 0x64104u) {
        if (v & 0x20000000u) v |= 0x10000000u;
        else v &= ~0x10000000u;
        mmio[r] = v;
        return;
    }
    if (r == 0x64100u) {
        if (v & 0x80000000u) { mmio[r] = v; mmio[0x64104u] &= ~128u; }
        else if (v == 6u)    { mmio[r] = v; mmio[0x64104u] |= 128u; }
        else if (v == 0u)    { mmio[r] = 128u; }
        else mmio[r] = v;
        return;
    }
    if (r == 0x71008u) { mmio[r] = (v & 0x80000000u) ? 0xc0000000u : 0u; return; }
    if (r == 0x45234u) { mmio[r] = v & ~0x80000000u; return; }
    if (r == 0x64140u || r == 0x64144u) {
        unsigned lane = (r - 0x64140u) / 4u;
        if (v == 0x8000u) { mmio[r] = 0u; return; }
        unsigned op = v & 0xf8000000u;
        unsigned addr = v & 0xfffu;
        uint8_t data = (uint8_t)((v >> 16) & 0xffu);
        mmio[r] = 0u;
        if (badAnswerAt && op != 0x88000000u && !--badAnswerAt && badAnswers) {
            --badAnswers; ++badAnswerAt;
            mmio[0x64148u + lane * 4u] = 0x80008000u;
            return;
        }
        if (op == 0x98000000u) mmio[0x64148u + lane * 4u] = 0xa0000000u | ((uint32_t)c10Mem[lane][addr] << 16);
        else if (op == 0x90000000u) { c10Mem[lane][addr] = data; mmio[0x64148u + lane * 4u] = 0xa8000000u; }
        else if (op == 0x88000000u) c10Mem[lane][addr] = data;
        return;
    }
    if (r == 0x64148u || r == 0x6414cu) {
        if (v == 0x80008000u) mmio[r] = 0u;
        return;
    }
    mmio[r] = v;
}

static void IODelay(unsigned) {}
static void IOSleep(unsigned) {
    if (mmio[0x71008u] == 0xc0000000u) {
        mmio[0x71040u]++;
        mmio[0x711acu] = (mmio[0x71180u] & 0x80000000u) ? mmio[0x7119cu] : 0u;
    }
}

#include "../kexts/XeGfxIntelFB/CacheFlush.hpp"
#include "../kexts/XeGfxIntelFB/HdmiStateMachine.hpp"
#include "../kexts/XeGfxIntelFB/HdmiHdcp.hpp"
#include "../kexts/XeGfxIntelFB/HdmiB.hpp"
// DirectScan.hpp only has to compile here; it is tested by in/acc/tests/direct_pair.sh
#include "direct_stubs.h"
#include "../kexts/XeGfxIntelFB/LinkEngine.hpp"

using namespace HdmiB;

int main() {
    const ModeTiming m1440 = {241500u, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1481, 1, 0, 1, 0, 59951u};
    const ModeTiming m1080 = {148500u, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1, 0, 0, 60000u};

#ifndef QS_TRACE
    {
        LinkEngine eng;
        SinkCaps tv{}, dvi{};
        tv.hasHdmi = tv.hdmiForum = tv.vendorFrame = true;
        SinkCaps selectable = tv;
        selectable.rgbQuantSelectable = true;
        ModeTiming vga{}, uhd{};
        assert(ctaVicTiming(1, vga) && ctaVicTiming(95, uhd));
        auto up = [&](const SinkCaps &caps, ModeTiming m, int q, unsigned yq) {
            m.refreshMilliHz = calcRefreshMilliHz(m.pclkKhz, m.hTotal, m.vTotal);
            expectedQ = q;
            expectedYq = yq;
            cscWrites.clear();
            assert(eng.bringUp(m, kExternalSlot0, caps.hasHdmi, false, &caps));
            assert(expectedQ == -1 && eng.hwHealthy());
        };
        initHardware(false);
        up(tv, m1080, 1, 0);
        assert(eng.tearDown(false));
        up(tv, m1440, 2, 1);
        assert(eng.tearDown(false));
        up(tv, m1080, 1, 0);
        assert(eng.tearDown(true));
        initHardware(true); // wake with the matrix lost
        up(tv, m1080, 1, 0);
        hpdState = false;
        assert(eng.tearDown(true));
        hpdState = true;
        up(selectable, m1080, 2, 1);
        assert(eng.tearDown(true));
        initHardware(false);
        mmio[0x49128] = 0x40000000; // firmware left the output CSC on
        up(dvi, m1080, 0, 0);
        assert(eng.tearDown(true));
        up(tv, vga, 2, 1);
        assert(eng.tearDown(false));
        tv.hdmiForum = false;
        up(tv, uhd, 1, 0);
        assert((mmio[0x61200] & 0x100) && !(mmio[0x61228] & 0xff) && mmio[0x61268] == 0x120);
        assert(eng.tearDown(true));
        puts("PASS RGB range at plane enable, mode changes, wake, replug, DVI, VGA and vendor VIC");
    }
#endif

    // 1. Cold UEFI GOP boot bringUp + tearDown
    {
        initHardware(false, 0xfc220020u);
        LinkEngine eng;
        assert(eng.bringUp(m1440, kExternalSlot0));
        assert(eng.hwHealthy());
        assert(eng.tearDown(true));
        assert(mmio[0x45404u] == 0x0c03u);
        assert(mmio[0x641e0u] == 2u);
        assert(mmio[0x44300u] == 0xc040c000u);
        assert(mmio[0x44304u] == 0xc040c000u);
    }

    // 2. Post-DC5 S0ix wake across 3 different PORT_BUF_CTL2_B reset values + 2nd hotplug
    for (unsigned b2 : {0xf0000000u, 0x00000000u, 0xf0999900u}) {
        initHardware(true, b2);
        LinkEngine eng;
        assert(eng.bringUp(m1440, kExternalSlot0));
        assert(eng.hwHealthy());
        assert((mmio[0x44300u] & 0xc0000000u) == 0xc0000000u);
        assert((mmio[0x44304u] & 0xc0000000u) == 0xc0000000u);
        assert(eng.tearDown(true));
        assert(mmio[0x45404u] == 0x0c03u);
        assert(mmio[0x641e0u] == 0u);
        assert(mmio[0x6410cu] == 0x00000102u);
        assert(!(mmio[0x44300u] & 0xc0000000u));
        assert(!(mmio[0x44304u] & 0xc0000000u));

        // Second hotplug after tearDown
        assert(eng.bringUp(m1080, kExternalSlot0));
        assert(eng.hwHealthy());
        assert(eng.tearDown(true));
        assert(mmio[0x45404u] == 0x0c03u);
        assert(mmio[0x641e0u] == 0u);
    }

    // 2b. PHY message bus: what an earlier owner left behind, and a message the PHY answers with an error, do not end the bring-up
    {
        int bad = 0;
        for (unsigned stale = 0; stale < 5u; ++stale) {
            initHardware(true, 0xf0000000u);
            if (stale < 4u) mmio[(stale & 1u ? 0x6414cu : 0x64148u)] = stale & 2u ? 0x00008000u : 0xa0550000u;
            else mmio[0x64144u] = 0x98000c70u | 0x80000000u;
            LinkEngine eng;
            const bool ok = eng.bringUp(m1440) && eng.hwHealthy() && eng.tearDown(true) && mmio[0x45404u] == 0x0c03u;
            printf("%s message bus, old bits %u: step %u\n", ok ? "PASS" : "FAIL", stale, eng.failedStep); bad |= !ok;
        }
        for (unsigned n : {1u, 2u, 1000u}) for (unsigned at : {3u, 40u, 90u}) {
            initHardware(true, 0xf0000000u);
            badAnswerAt = at; badAnswers = n;
            LinkEngine eng;
            const bool up = eng.bringUp(m1440);
            const bool ok = n < 3u ? up && eng.hwHealthy() && !eng.failedReg : !up && eng.failedStep && badAnswers > 0u;
            printf("%s message %u answered %u times with an error: %s, step %u\n", ok ? "PASS" : "FAIL", at, n, up ? "up" : "not up", eng.failedStep); bad |= !ok;
            badAnswerAt = badAnswers = 0u;
        }
        if (bad) return 1;
    }

    // 3. Step 3 fault injection verifies exact failedReg & failedGot
    {
        initHardware(true, 0xf0000000u);
        mmio[0x46000u] = 0x00112233u;
        LinkEngine eng;
        assert(!eng.bringUp(m1440));
        assert(eng.failedStep == 3u && eng.failedReg == 0x46000u && eng.failedGot == 0x00112233u);
        assert(mmio[0x45404u] == 0x0c03u);
    }
    {
        initHardware(true, 0xf0000000u);
        mmio[0x64100u] = 0x80000000u;
        LinkEngine eng;
        assert(!eng.bringUp(m1440));
        assert(eng.failedStep == 3u && eng.failedReg == 0x64100u && eng.failedGot == 0x80000000u);
    }
    {
        initHardware(true, 0xf0000000u);
        socReadyCountdown = 0; // bit 24 stays 0
        LinkEngine eng;
        assert(!eng.bringUp(m1440));
        assert(eng.failedStep == 3u && eng.failedReg == 0x64104u && eng.failedGot == 0x00000080u);
    }
    {
        initHardware(true, 0xf0000000u);
        mmio[0x641e0u] = 0x8400u;
        LinkEngine eng;
        assert(!eng.bringUp(m1440));
        assert(eng.failedStep == 3u && eng.failedReg == 0x641e0u && eng.failedGot == 0x8400u);
    }
    {
        initHardware(true, 0xf0000000u);
        mmio[0x64130u] = 148500u;
        LinkEngine eng;
        assert(!eng.bringUp(m1440));
        assert(eng.failedStep == 3u && eng.failedReg == 0x64130u && eng.failedGot == 148500u);
    }

    // 4. Step 33 DBUF S2 power-on failure rolls back cleanly to 0x0c03
    {
        initHardware(true, 0xf0000000u);
        faultDbufS2 = true;
        LinkEngine eng;
        assert(!eng.bringUp(m1440));
        assert(eng.failedStep == 33u && eng.failedReg == 0x44300u);
        assert(mmio[0x45404u] == 0x0c03u);
        assert(!(mmio[0x44300u] & 0x80000000u));
    }

    // 5. GMBUS dirty recovery (SATOERR + WAIT_PHASE + ACTIVE + BYTE_CNT_OVERRIDE + GMBUS4/5)
    {
        initHardware(false, 0xfc220020u);
        mmio[0xc5100u] = 2u | (1u << 6); // GMBUS_BYTE_CNT_OVERRIDE left set
        mmio[0xc5110u] = 0x1fu;          // GMBUS4 dirty
        mmio[0xc5120u] = 0x80000001u;    // GMBUS5 dirty
        mmio[0xc5108u] = active | error | waitPhase;
        uint8_t edid[128] = {};
        unsigned outLen = 0u;
        Result er = readEdid(edid, sizeof(edid), outLen);
        assert(er == Ok && outLen == 128u);
        assert(gmbusClearCount >= 1u);
        assert(mmio[0xc5100u] == 0u && mmio[0xc5110u] == 0u && mmio[0xc5120u] == 0u);
        assert(!(mmio[0xc5108u] & (active | error | waitPhase)));
    }

    // 6. Hot-unplug mid-hdcpRead exits immediately and leaves GMBUS clean for next hotplug
    {
        initHardware(false, 0xfc220020u);
        gmbusDropHpdOnRead = true;
        uint8_t buf[32] = {};
        assert(!hdcpRead(0x80u, buf, sizeof(buf)));
        assert(mmio[0xc5100u] == 0u);
        assert(!(mmio[0xc5108u] & (active | error | waitPhase)));

        // Replug cable -> EDID read succeeds immediately
        gmbusDropHpdOnRead = false;
        hpdState = true;
        uint8_t edid[128] = {};
        unsigned outLen = 0u;
        assert(readEdid(edid, sizeof(edid), outLen) == Ok && outLen == 128u);
    }

    // 7. HdmiHdcp::Machine::stop() with startGen = nextGen cleanly closes GSC session & resets state
    {
        struct FakeHdcpCtx {
            uint64_t gen = 1u;
            unsigned closeCalls = 0u;
            uint32_t ctl = (1u << 31);
            uint32_t status = 0u;
            uint32_t func = (1u << 9);
            uint32_t wa = 1u;
        } ctx;
        HdmiHdcp::Machine m{};
        m.host.ctx = &ctx;
        m.host.nowMs = [](void *) -> uint64_t { return 100u; };
        m.host.delayUs = [](void *, uint32_t) {};
        m.host.currentGen = [](void *p) -> uint64_t { return static_cast<FakeHdcpCtx *>(p)->gen; };
        m.host.mmioRead32 = [](void *p, uint32_t reg) -> uint32_t {
            auto *c = static_cast<FakeHdcpCtx *>(p);
            if (reg == HdmiHdcp::Machine::ctl) return c->ctl;
            if (reg == HdmiHdcp::Machine::status) return c->status;
            if (reg == HdmiHdcp::Machine::func) return c->func;
            if (reg == HdmiHdcp::Machine::workaround) return c->wa;
            return 0u;
        };
        m.host.mmioWrite32 = [](void *p, uint32_t reg, uint32_t v) {
            auto *c = static_cast<FakeHdcpCtx *>(p);
            if (reg == HdmiHdcp::Machine::ctl) c->ctl = v;
            else if (reg == HdmiHdcp::Machine::func) c->func = v;
            else if (reg == HdmiHdcp::Machine::workaround) c->wa = v;
        };
        m.host.gscCall = [](void *p, XgHdcpGscReq *req) -> int {
            auto *c = static_cast<FakeHdcpCtx *>(p);
            if (req->cmd_id == XG_HDCP_CMD_CLOSE_SESSION) {
                c->closeCalls++;
                HdmiHdcp::Message reply{};
                reply.header = {XG_HDCP_API_VERSION, XG_HDCP_CMD_CLOSE_SESSION, 0u, 4u};
                memcpy(req->out_buf, &reply, sizeof(reply));
                req->out_len = sizeof(reply);
                req->status = 0;
                req->fw_status = 0;
                return 0;
            }
            return -1;
        };
        m.state = HdmiHdcp::Encrypted;
        m.session = true;
        m.signalling = true;
        m.encryption = true;
        m.chicken = true;
        m.startGen = 1u;

        // Simulate Reserved.hpp::stopHdcpLocked(): increment gen AND update startGen BEFORE stop()
        ctx.gen = 2u;
        m.startGen = ctx.gen;
        assert(m.stop());
        assert(ctx.closeCalls == 1u);
        assert(m.state == HdmiHdcp::Disabled && m.due == 0u);
        assert(!m.session && !m.signalling && !m.encryption && !m.chicken);
        assert(!(ctx.ctl & (1u << 31)) && !(ctx.func & (1u << 9)) && !(ctx.wa & 1u));
    }

    // 8. Verify all 45 MTL C10 HDMI PLL tables (including >300 MHz up to 594 MHz) within <= 2 kHz
    {
        unsigned count = 0u;
        bool saw594 = false;
        for (const auto &e : kMtlC10HdmiTables) {
            const uint32_t calc = c10CalcPortClock(e);
            const uint32_t diff = calc > e.clockKhz ? (calc - e.clockKhz) : (e.clockKhz - calc);
            assert(diff <= 2u);
            if (e.clockKhz == 594000u) saw594 = true;
            ++count;
        }
        assert(count == 45u && saw594);
    }

    // 9. EDID parser: HDMI 1.4 caps <= 340 MHz vs HDMI 2.0 HF-VSDB + SCDC unlocks 4K@60Hz (594 MHz) & >16 modes
    {
        auto buildTestEdid = [](uint8_t out[256], bool includeHfVsdb, uint8_t maxClock = 60u) {
            memset(out, 0, 256);
            out[0] = 0x00; out[7] = 0x00;
            for (int i = 1; i <= 6; ++i) out[i] = 0xff;
            out[35] = 0x21u; out[36] = 0x0bu; // Established timings: 640x480@60, 800x600@60, 1024x768@60/75, 1280x1024@75
            out[126] = 1u; // 1 CTA-861 extension block
            // Base DTD#0: 3840x2160@30 (297 MHz)
            uint8_t dtd0[18] = {0x04,0x74,0x00,0x30,0xf2,0x70,0x5a,0x80,0xb0,0x58,0x8a,0x00,0x50,0x1d,0x74,0x00,0x00,0x1e};
            memcpy(out + 54, dtd0, 18);
            uint8_t sum0 = 0;
            for (int i = 0; i < 127; ++i) sum0 = (uint8_t)(sum0 + out[i]);
            out[127] = (uint8_t)(0u - sum0);

            uint8_t *ext = out + 128;
            ext[0] = 0x02; ext[1] = 0x03;
            unsigned p = 4;
            // 19 progressive SVDs (exceeds old kMaxModes=16, puts VIC 97 near the end!)
            const uint8_t vics[] = {1, 3, 4, 16, 18, 19, 31, 32, 33, 34, 63, 64, 90, 93, 94, 95, 98, 100, 97, 96};
            ext[p++] = (uint8_t)((2u << 5) | sizeof(vics));
            memcpy(ext + p, vics, sizeof(vics));
            p += sizeof(vics);
            // HDMI 1.4 VSDB (max 300 MHz)
            const uint8_t vsdb[] = {0x03, 0x0c, 0x00, 0x10, 0x00, 0x00, maxClock};
            ext[p++] = (uint8_t)((3u << 5) | sizeof(vsdb));
            memcpy(ext + p, vsdb, sizeof(vsdb));
            p += sizeof(vsdb);
            if (includeHfVsdb) {
                // HDMI Forum VSDB: OUI D8 5D C4, ver 1, max_tmds = 120 (600 MHz), SCDC_Present = 0x80
                const uint8_t hf[] = {0xd8, 0x5d, 0xc4, 0x01, 120u, 0x80, 0x00};
                ext[p++] = (uint8_t)((3u << 5) | sizeof(hf));
                memcpy(ext + p, hf, sizeof(hf));
                p += sizeof(hf);
            }
            ext[2] = (uint8_t)p;
            uint8_t sum1 = 0;
            for (int i = 0; i < 127; ++i) sum1 = (uint8_t)(sum1 + ext[i]);
            ext[127] = (uint8_t)(0u - sum1);
        };

        uint8_t edid14[256], edid20[256];
        buildTestEdid(edid14, false);
        buildTestEdid(edid20, true);

        ModeTiming modes[kMaxModes];
        unsigned defIdx = 0;
        SinkCaps caps = {};
        unsigned n14 = parseEdidModes(edid14, sizeof(edid14), modes, kMaxModes, &defIdx, &caps);
        assert(n14 > 16u && caps.hasHdmi && !caps.scdc);
        for (unsigned i = 0; i < n14; ++i) assert(modes[i].pclkKhz <= 340000u);

        uint8_t limited[256];
        buildTestEdid(limited, false, 33u);
        const unsigned n165 = parseEdidModes(limited, sizeof(limited), modes, kMaxModes, &defIdx, &caps);
        assert(n165 && n165 < n14 && caps.maxTmdsKhz == 165000u);
        for (unsigned i = 0; i < n165; ++i) assert(modes[i].pclkKhz <= 165000u);

        unsigned n20 = parseEdidModes(edid20, sizeof(edid20), modes, kMaxModes, &defIdx, &caps);
        assert(n20 > 18u && caps.hasHdmi && caps.scdc && caps.maxTmdsKhz == 600000u);
        assert(modes[defIdx].hActive == 3840u && modes[defIdx].vActive == 2160u && modes[defIdx].pclkKhz == 594000u);
    }

    // 10. AVI InfoFrame packing & checksum verification
    {
        auto checkAvi = [](const ModeTiming &m, uint8_t expVic, uint8_t expPb2) {
            uint32_t dw[8] = {};
            buildAviInfoFrame(m, dw);
            assert(dw[0] == 0x000d0282u);
            assert(dw[5] == 0u && dw[6] == 0u && dw[7] == 0u);
            uint8_t bytes[17] = {
                (uint8_t)(dw[0] & 0xffu), (uint8_t)((dw[0] >> 8) & 0xffu), (uint8_t)((dw[0] >> 16) & 0xffu),
                (uint8_t)(dw[1] & 0xffu), (uint8_t)((dw[1] >> 8) & 0xffu), (uint8_t)((dw[1] >> 16) & 0xffu), (uint8_t)((dw[1] >> 24) & 0xffu),
                (uint8_t)(dw[2] & 0xffu), (uint8_t)((dw[2] >> 8) & 0xffu), (uint8_t)((dw[2] >> 16) & 0xffu), (uint8_t)((dw[2] >> 24) & 0xffu),
                (uint8_t)(dw[3] & 0xffu), (uint8_t)((dw[3] >> 8) & 0xffu), (uint8_t)((dw[3] >> 16) & 0xffu), (uint8_t)((dw[3] >> 24) & 0xffu),
                (uint8_t)(dw[4] & 0xffu), (uint8_t)((dw[4] >> 8) & 0xffu)
            };
            uint8_t sum = 0;
            for (uint8_t b : bytes) sum = (uint8_t)(sum + b);
            assert(sum == 0u);
            assert(bytes[4] == 0x12u); // RGB + ActiveFormat + NoOverscan
            assert(bytes[5] == expPb2);
            assert(bytes[6] == 0x88u); // ITC=1 + RGB Full
            assert(bytes[7] == expVic);
        };
        // Linux vic_for_avi_infoframe: an HDMI 1.4 display is told VIC 1 to 64 and the ones it lists itself, a Forum display every one.
        auto told = [](uint8_t v, bool forum, uint64_t listed, bool vendor = false) {
            ModeTiming m{}; uint32_t dw[8] = {};
            assert(ctaVicTiming(v, m));
            buildAviInfoFrame(m, dw, false, vendor, forum, listed);
            return dw[2] & 0x7fu;
        };
        assert(told(97, true, 0) == 97 && told(97, false, 1ull << 32) == 97 && told(97, false, 0) == 0 && told(96, false, 1ull << 32) == 0);
        assert(told(16, false, 0) == 16 && told(95, true, 1ull << 30, true) == 0); // 4K 30 Hz goes into the vendor frame,
        assert(told(95, false, 1ull << 30) == 95 && told(95, false, 0) == 0);                              // or here if there is none
        ModeTiming m4k60{}, m480{};
        assert(ctaVicTiming(97, m4k60));
        assert(ctaVicTiming(1, m480));
        checkAvi(m4k60, 97u, 0x28u);
        checkAvi(m1080, 16u, 0x28u);
        checkAvi(m480,  1u,  0x18u);
        checkAvi(m1440, 0u,  0x28u);
    }

    // 11. HDMI 2.0 4K@60Hz (594 MHz) LinkEngine bringUp + tearDown: PMDEMAND ddiclk_max, VBLANK, AVI DIP, HDMI scrambling
    {
        initHardware(false, 0xfc220020u);
        ModeTiming m4k60{};
        assert(ctaVicTiming(97, m4k60));
        m4k60.refreshMilliHz = calcRefreshMilliHz(m4k60.pclkKhz, m4k60.hTotal, m4k60.vTotal);
        LinkEngine eng;
        assert(eng.bringUp(m4k60, kExternalSlot0, true, true));
        assert(eng.hwHealthy());
        assert(((mmio[0x45234u] >> 8) & 2047u) == 594u);
        assert((mmio[0x45234u] >> 20) == 308u);
        assert(mmio[0x61010u] == pair(2160u, 2250u));
        assert((mmio[0x61200u] & dipAviEnable) == dipAviEnable);
        assert(mmio[0x61220u] == 0x000d0282u);
        assert((mmio[0x61400u] & (7u << 24)) == 0u); // TRANS_DDI_MODE_SELECT_HDMI
        assert((mmio[0x61400u] & ((1u << 0) | (1u << 4))) == ((1u << 0) | (1u << 4)));
        assert(eng.tearDown(true));
        assert(mmio[0x45234u] == 0x1341b023u);
        assert(mmio[0x61200u] == 0u);
        assert(mmio[0x45404u] == 0x0c03u);
    }

    // 12. GMBUS stuck STALL_TIMEOUT + SDA held low -> GPIO 9-clock recovery + GPIO bit-bang EDID/SCDC fallback
    {
        initHardware(false, 0xfc220020u);
        // Prepare valid 256B EDID in fakeEdid[0..255]
        fakeEdid[126] = 1u;
        uint8_t s0 = 0;
        for (int i = 0; i < 127; ++i) s0 = (uint8_t)(s0 + fakeEdid[i]);
        fakeEdid[127] = (uint8_t)(0u - s0);
        fakeEdid[128] = 0x02u; fakeEdid[129] = 0x03u; fakeEdid[130] = 0x04u;
        uint8_t s1 = 0;
        for (int i = 128; i < 255; ++i) s1 = (uint8_t)(s1 + fakeEdid[i]);
        fakeEdid[255] = (uint8_t)(0u - s1);

        // Case A: STALL_TIMEOUT | ACTIVE stuck while slave holds SDA low for 5 clocks -> gpioRecover() unsticks bus
        mmio[0xc5108u] = active | stallTimeout;
        fakeGpio.stuckClocks = 5u;
        uint8_t edid[256] = {};
        unsigned outLen = 0u;
        assert(readEdid(edid, sizeof(edid), outLen) == Ok && outLen == 256u);
        assert(fakeGpio.stuckClocks == 0u && fakeGpio.sclRiseCount >= 5u);
        assert(memcmp(edid, fakeEdid, 256u) == 0);

#ifndef main   // test_intelfb_hdr.sh runs these cases with older kexts too, and those do not have this one
        // A KVM switch changed the CTA block and left its checksum: taken, checksum put right. Any other bad block: left out.
        fakeEdid[140] ^= 0x10u;
        assert(readEdid(edid, sizeof(edid), outLen) == Ok && outLen == 256u && validEdid(edid, outLen) && !memcmp(edid, fakeEdid, 255u));
        fakeEdid[128] = 0x70u;
        assert(readEdid(edid, sizeof(edid), outLen) == Ok && outLen == 128u && !edid[126] && validEdid(edid, outLen));
        fakeEdid[128] = 0x02u; fakeEdid[140] ^= 0x10u;
#endif

        // Case C: a read nobody finished (0x8a04: ACTIVE | HW_RDY, 4 bytes left). Only a STOP on valid pins ends it.
        gmbusNeedsStop = true;
        mmio[0xc5108u] = 0x8a04u;
        gmbusClearCount = 0u;
        {
            const unsigned clocks = fakeGpio.sclRiseCount;
            memset(edid, 0, sizeof(edid));
            assert(readEdid(edid, sizeof(edid), outLen) == Ok && outLen == 256u && !memcmp(edid, fakeEdid, 256u));
            assert(!gmbusNeedsStop && fakeGpio.sclRiseCount == clocks); // by the controller, not bit by bit
            assert(mmio[0xc5100u] == 0u && !(mmio[0xc5108u] & (active | error | waitPhase)));
        }

        // Case B: Persistent GMBUS wedge forces GPIO bit-bang fallback for 256B EDID + SCDC scrambling
        gmbusForceStuck = true;
        mmio[0xc5108u] = active | stallTimeout;
        memset(edid, 0, sizeof(edid));
        outLen = 0u;
        assert(readEdid(edid, sizeof(edid), outLen) == Ok && outLen == 256u);
        assert(memcmp(edid, fakeEdid, 256u) == 0);

        scdcWrites.clear();
        assert(setSinkScrambling(true));
        assert(setSinkScrambling(false));
        assert(scdcWrites.size() == 4u);
        assert(scdcWrites[0] == 0x02u && scdcWrites[1] == 0x03u &&
               scdcWrites[2] == 0x01u && scdcWrites[3] == 0x00u);
        scdcWrites.clear();
        nackScrambling = true;
        assert(!setSinkScrambling(true));
        nackScrambling = false;
        assert(scdcWrites.size() == 2u && scdcWrites[0] == 2u && scdcWrites[1] == 0u && !scdcReg20);
    }

    // 13. Part A: PLANE_WM_TRANS_1_B bit 31 (PLANE_WM_EN) + PIPE_MBUS_DBOX_CTL_B MTL program & restore + CacheFlush
    {
        assert(planeWmTransReg(7680u)  == (0x80000000u | 76u));
        assert(planeWmTransReg(10240u) == (0x80000000u | 96u));
        assert(planeWmTransReg(15360u) == (0x80000000u | 136u));
        assert(Plane::mbusDboxMtlPipeB == 0x0103ca48u);

        initHardware(false, 0xfc220020u);
        mmio[0x7125cu] = 0x1234u;
        LinkEngine eng;
        assert(eng.bringUp(m1440, kExternalSlot0));
        assert((mmio[0x71268u] & 0x80000000u) == 0x80000000u);
        assert(mmio[0x71268u] == planeWmTransReg(modeStride(2560u)));
        assert(mmio[0x7125cu] == (0x80000000u | (planeWmSagvBlocks(modeStride(2560u)) + 14u)));
        // Bit 31 (outside mbusDboxMask) preserved while MTL Display 14.00 fields are programmed
        assert(mmio[0x7103cu] == (0x80000000u | 0x0103ca48u));
        assert(eng.tearDown(true));
        // Exact restore of PIPE_MBUS_DBOX_CTL_B and PLANE_WM_TRANS_1_B
        assert(mmio[0x7103cu] == 0x80000101u);
        assert(mmio[0x71268u] == 0u);
        assert(mmio[0x7125cu] == 0x1234u);

        // Smoke test XifbCache::flushRange under ASan/UBSan (aligned, unaligned, empty, null)
        alignas(64) uint8_t buf[256] = {};
        XifbCache::flushRange(nullptr, 64u);
        XifbCache::flushRange(buf, 0u);
        XifbCache::flushRange(buf + 7u, 130u);
        assert(XifbCache::mode() <= 2u);
    }

    // A missing or short slot map completes the claim without issuing a flip.
    {
        PresentGate gate;
        gate.markOnline();
        uint32_t slot;
        uint64_t cookie;
        bool canFlip;
        assert(gate.beginPresent(0u, slot, cookie));
        assert(gate.claimCompletion(cookie, false, canFlip, slot) && canFlip && slot == 1u);
        gate.finishCompletion(false, false, slot);
        assert(gate.canAcquireNow() && !gate.activeCookie && !gate.pendingFlip && !gate.frontSlot);
    }

    // 14. Part B: CTA-861 SinkCaps audio extraction + ELD builder (Basic Audio, SADs, Speaker Alloc, Monitor Name)
    {
        uint8_t edid[256] = {};
        edid[0] = 0x00; edid[7] = 0x00;
        for (int i = 1; i <= 6; ++i) edid[i] = 0xff;
        edid[8] = 0x4cu; edid[9] = 0x2du;  // SAM
        edid[10] = 0x34u; edid[11] = 0x12u;
        // Base descriptor #1: Monitor Name 0xfc "SAMSUNG\n     "
        uint8_t *mn = edid + 54 + 18;
        mn[0] = 0; mn[1] = 0; mn[2] = 0; mn[3] = 0xfcu; mn[4] = 0;
        memcpy(mn + 5, "SAMSUNG\x0a     ", 13);
        edid[126] = 1u;
        uint8_t s0 = 0;
        for (int i = 0; i < 127; ++i) s0 = (uint8_t)(s0 + edid[i]);
        edid[127] = (uint8_t)(0u - s0);

        uint8_t *ext = edid + 128;
        ext[0] = 0x02u; ext[1] = 0x03u; ext[3] = 0xf0u; // Basic Audio bit 6 set
        unsigned p = 4u;
        // Audio Data Block (tag=1): 2 SADs (6 bytes): LPCM 2ch 32/44.1/48kHz 16/20/24b + AC3 6ch
        const uint8_t sads[] = {0x09u, 0x07u, 0x07u, 0x15u, 0x07u, 0x50u};
        ext[p++] = (uint8_t)((1u << 5) | sizeof(sads));
        memcpy(ext + p, sads, sizeof(sads));
        p += sizeof(sads);
        // Speaker Allocation Data Block (tag=4): FL/FR (0x01)
        const uint8_t spk[] = {0x01u, 0x00u, 0x00u};
        ext[p++] = (uint8_t)((4u << 5) | sizeof(spk));
        memcpy(ext + p, spk, sizeof(spk));
        p += sizeof(spk);
        // HDMI 1.4 VSDB
        const uint8_t vsdb[] = {0x03u, 0x0cu, 0x00u, 0x10u, 0x00u};
        ext[p++] = (uint8_t)((3u << 5) | sizeof(vsdb));
        memcpy(ext + p, vsdb, sizeof(vsdb));
        p += sizeof(vsdb);
        ext[2] = (uint8_t)p;
        uint8_t s1 = 0;
        for (int i = 0; i < 127; ++i) s1 = (uint8_t)(s1 + ext[i]);
        ext[127] = (uint8_t)(0u - s1);

        SinkCaps caps = parseSinkCaps(edid, sizeof(edid));
        assert(caps.hasHdmi && caps.hasBasicAudio);
        assert(caps.ceaRev == 3u);
        assert(caps.sadCount == 2u);
        assert(memcmp(caps.sadBytes, sads, 6u) == 0);
        assert(caps.speakerAlloc == 0x01u);
        assert(caps.monitorNameLen == 7u && memcmp(caps.monitorName, "SAMSUNG", 7u) == 0);
        assert(caps.mfgId[0] == 0x4cu && caps.mfgId[1] == 0x2du);
        assert(caps.prodCode[0] == 0x34u && caps.prodCode[1] == 0x12u);

        uint8_t eld[64] = {};
        const unsigned eldLen = buildEld(caps, eld);
        // baselineBytes = 16 + 7 (mnl) + 6 (2*3) = 29 -> 8 dwords -> total 4 + 32 = 36 bytes
        assert(eldLen == 36u);
        assert(eld[0] == (2u << 3));             // DRM_ELD_VER_CEA861D
        assert(eld[2] == 8u);                    // baseline dwords
        assert(eld[4] == ((3u << 5) | 7u));      // CEA861BCD + mnl=7
        assert(eld[5] == (2u << 4));             // 2 SADs, HDMI conn_type=0
        assert(eld[7] == 0x01u);                 // FL/FR speaker alloc
        assert(eld[16] == 0x4cu && eld[17] == 0x2du);
        assert(eld[18] == 0x34u && eld[19] == 0x12u);
        assert(memcmp(eld + 20, "SAMSUNG", 7u) == 0);
        assert(memcmp(eld + 27, sads, 6u) == 0);

        // Sink without ext[3] Basic Audio flag but WITH LPCM SAD still sets hasBasicAudio
        ext[3] = 0x00u;
        s1 = 0;
        for (int i = 0; i < 127; ++i) s1 = (uint8_t)(s1 + ext[i]);
        ext[127] = (uint8_t)(0u - s1);
        SinkCaps capsLpcmOnly = parseSinkCaps(edid, sizeof(edid));
        assert(capsLpcmOnly.hasBasicAudio);

        // DVI/audio-less EDID leaves hasBasicAudio == false
        uint8_t dviEdid[128] = {};
        dviEdid[0] = 0x00; dviEdid[7] = 0x00;
        for (int i = 1; i <= 6; ++i) dviEdid[i] = 0xff;
        uint8_t sd = 0;
        for (int i = 0; i < 127; ++i) sd = (uint8_t)(sd + dviEdid[i]);
        dviEdid[127] = (uint8_t)(0u - sd);
        SinkCaps dviCaps = parseSinkCaps(dviEdid, sizeof(dviEdid));
        assert(!dviCaps.hasHdmi && !dviCaps.hasBasicAudio && dviCaps.sadCount == 0u);
    }

    // 15. Part B: Display 14 HDMI audio bringUp + tearDown at 148.5 MHz, 241.5 MHz (non-CEA), 297 MHz, and 594 MHz
    {
        SinkCaps audCaps = {};
        audCaps.hasHdmi = true;
        audCaps.rgbQuantSelectable = true;
        audCaps.scdc = true;
        audCaps.hasBasicAudio = true;
        audCaps.ceaRev = 3u;
        audCaps.sadCount = 1u;
        audCaps.sadBytes[0] = 0x09u; audCaps.sadBytes[1] = 0x07u; audCaps.sadBytes[2] = 0x07u;
        audCaps.speakerAlloc = 0x01u;
        audCaps.mfgId[0] = 0x4cu; audCaps.mfgId[1] = 0x2du;
        memcpy(audCaps.monitorName, "SAMSUNG", 7u);
        audCaps.monitorNameLen = 7u;

        uint8_t expectedEld[64] = {};
        const unsigned expectedEldLen = buildEld(audCaps, expectedEld);
        assert(expectedEldLen == 32u);

        ModeTiming m4k30{}, m4k60{};
        assert(ctaVicTiming(95, m4k30));
        assert(ctaVicTiming(97, m4k60));
        m4k30.refreshMilliHz = calcRefreshMilliHz(m4k30.pclkKhz, m4k30.hTotal, m4k30.vTotal);
        m4k60.refreshMilliHz = calcRefreshMilliHz(m4k60.pclkKhz, m4k60.hTotal, m4k60.vTotal);

        struct AudioCase { ModeTiming mode; bool highTmds; uint32_t expAudCfg; };
        const AudioCase cases[] = {
            {m1080, false, 0x10198000u}, // 148.5 MHz: PIXEL_CLOCK_HDMI=9, N_PROG=1, N=6144
            {m1440, false, 0x10118000u}, // 241.5 MHz (non-CEA): fallback PIXEL_CLOCK_HDMI=1, N_PROG=1, N=6144
            {m4k30, false, 0x101b4000u}, // 297.0 MHz: PIXEL_CLOCK_HDMI=11, N_PROG=1, N=5120
            {m4k60, true,  0x101d8000u}, // 594.0 MHz: PIXEL_CLOCK_HDMI=13, N_PROG=1, N=6144
        };

        for (const auto &tc : cases) {
            initHardware(false, 0xfc220020u);
            LinkEngine eng;
            assert(eng.bringUp(tc.mode, kExternalSlot0, true, tc.highTmds, &audCaps));
            assert(eng.hwHealthy() && eng.isAudioReady());

            // Verify global & Transcoder B audio registers
            assert(mmio[0x65ea4u] == 768u);
            assert(mmio[0x65ea0u] == (60u | (1u << 31)));
            assert(mmio[0x65900u] == 0x8010u);
            assert(mmio[0x48414u] == (0x00000005u | (1u << 31)));
            assert((mmio[0x650c0u] & ((1u << 6) | (1u << 4) | 1u)) == ((1u << 6) | (1u << 4) | 1u));
            assert(mmio[0x65100u] == tc.expAudCfg);
            assert((mmio[0x65128u] & ((1u << 21) | (1u << 20))) == 0u);
            assert((mmio[0x651b4u] & (0x1fu << 5)) == 0u); // ELD address reset to 0

            // Verify HW ELD buffer contents match buildEld() byte-for-byte (with zero padding)
            assert(hwEldWriteCount == 21u);
            for (unsigned i = 0u; i < expectedEldLen / 4u; ++i) {
                const uint32_t expDw = (uint32_t)expectedEld[i * 4u] |
                                       ((uint32_t)expectedEld[i * 4u + 1u] << 8) |
                                       ((uint32_t)expectedEld[i * 4u + 2u] << 16) |
                                       ((uint32_t)expectedEld[i * 4u + 3u] << 24);
                assert(hwEldBuf[i] == expDw);
            }
            for (unsigned i = expectedEldLen / 4u; i < 21u; ++i) assert(hwEldBuf[i] == 0u);

            // Clear trace before tearDown to verify exact reverse teardown sequence before PIPECONF_B off
            audTrace.clear();
            assert(eng.tearDown(true));
            assert(!eng.isAudioReady());

            // Verify teardown ordering: timestamps off -> ELD_VALID=0 -> >=2 vblanks while PIPECONF_B on -> OUTPUT_ENABLE=0 -> PIPECONF_B=0
            int idxTsOff = -1, idxEldOff = -1, idxOutOff = -1, idxPipeOff = -1;
            for (int i = 0; i < (int)audTrace.size(); ++i) {
                const auto &ev = audTrace[i];
                if (idxTsOff < 0 && ev.reg == 0x65100u &&
                    (ev.val & (1u << 28)) && (ev.val & ((0xffu << 20) | (0xfffu << 4))) == 0u)
                    idxTsOff = i;
                if (idxEldOff < 0 && ev.reg == 0x650c0u && !(ev.val & (1u << 4)) && (ev.val & (1u << 6)))
                    idxEldOff = i;
                if (idxEldOff >= 0 && idxOutOff < 0 && ev.reg == 0x650c0u && !(ev.val & (1u << 6)))
                    idxOutOff = i;
                if (idxPipeOff < 0 && ev.reg == 0x71008u && ev.val == 0u)
                    idxPipeOff = i;
            }
            assert(idxTsOff >= 0 && idxEldOff > idxTsOff && idxOutOff > idxEldOff && idxPipeOff > idxOutOff);
            assert(audTrace[idxEldOff].pipeBState == 0xc0000000u);
            assert(audTrace[idxOutOff].pipeBState == 0xc0000000u);
            assert(audTrace[idxOutOff].frameCount - audTrace[idxEldOff].frameCount >= 2u);

            // Verify exact register restoration and PW_2 lowering to 0x0c03 (PC10=99% preserved)
            assert(mmio[0x65ea0u] == 0u);
            assert(mmio[0x65ea4u] == 0u);
            assert(mmio[0x65900u] == 0x00000002u);
            assert(mmio[0x48414u] == 0x00000005u);
            assert(mmio[0x650c0u] == 0x00000001u); // Pipe A bit untouched
            assert(mmio[0x65100u] == 0x00000008u);
            assert(mmio[0x65128u] == ((1u << 20) | (1u << 21) | 0x123u));
            assert(mmio[0x651b4u] == (21u << 10));
            assert(mmio[0x45404u] == 0x0c03u);
        }

        // Fail one read during vblank, ELD programming, ELD_VALID or the final posting read.
        struct ReadFault { unsigned reg, nth; };
        const ReadFault faults[] = {{0x71040u, 1}, {0x71008u, 2}, {0x651b4u, 2}, {0x651b4u, 3},
                                    {0x650c0u, 2}, {0x650c0u, 3}, {0x65100u, 2}, {0x65128u, 2}};
        for (auto fault : faults) {
            initHardware(false, 0xfc220020u);
            LinkEngine eng;
            assert(eng.bringUp(m1080, kExternalSlot0, true));
            failReadReg = fault.reg;
            failReadNumber = fault.nth;
            assert(!eng.enableAudio(m1080, audCaps));
            assert(!failReadNumber && eng.isUp() && !eng.isAudioReady() && eng.stAudioDirty);
            assert(!eng.enableAudio(m1080, audCaps));
            assert(eng.tearDown(true) && !eng.stAudioDirty);
            assert(!mmio[0x65ea0u] && !mmio[0x65ea4u] && mmio[0x65900u] == 2u);
            assert(mmio[0x48414u] == 5u && mmio[0x650c0u] == 1u);
        }

        // Verify DVI / non-audio HDMI sink leaves stAudio == false and touches ZERO audio registers
        {
            initHardware(false, 0xfc220020u);
            SinkCaps noAudCaps = audCaps;
            noAudCaps.hasBasicAudio = false;
            audTrace.clear();
            LinkEngine eng;
            assert(eng.bringUp(m1080, kExternalSlot0, true, false, &noAudCaps));
            assert(eng.hwHealthy() && !eng.isAudioReady());
            for (const auto &ev : audTrace) {
                assert(ev.reg == 0x71008u); // zero writes to any audio reg
            }
            assert(eng.tearDown(true));
            assert(mmio[0x45404u] == 0x0c03u);
        }

        // Verify post-S0ix/D3 PW_2-off audio disable avoids unclaimed 0x65xxx MMIO writes and restores AUD_PIN_BUF_CTL
        {
            initHardware(false, 0xfc220020u);
            LinkEngine eng;
            assert(eng.bringUp(m1440, kExternalSlot0, true, false, &audCaps));
            assert(eng.isAudioReady());
            // Simulate S0ix/D3 reset having already powered down PW_2 (fuse bit 25 cleared) and Pipe B
            mmio[0x42000u] &= ~(1u << 25);
            mmio[0x71008u] = 0u;
            audTrace.clear();
            eng.disableAudio();
            assert(!eng.stAudio && eng.stAudioDirty);
            for (const auto &ev : audTrace) {
                assert(ev.reg == 0x48414u); // zero 0x65xxx unclaimed writes when PW_2 is off
            }
            assert(mmio[0x48414u] == 0x00000005u);
            mmio[0x42000u] |= 1u << 25;
            eng.disableAudio();
            assert(!eng.stAudioDirty);
            assert(!mmio[0x65ea0u] && !mmio[0x65ea4u] && mmio[0x65900u] == 2u && mmio[0x650c0u] == 1u);
        }
    }

    printf("test_intelfb_hdmi_dc5: ALL PASS\n");
    return 0;
}

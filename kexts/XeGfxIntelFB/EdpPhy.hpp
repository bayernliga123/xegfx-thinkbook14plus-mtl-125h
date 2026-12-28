// SPDX-License-Identifier: MIT
// Adapted from i915 intel_cx0_phy.c, intel_ddi.c and intel_ddi_buf_trans.c.
// Copyright © 2012, 2020, 2023 Intel Corporation
//
// Permission is hereby granted, free of charge, to any person obtaining a
// copy of this software and associated documentation files (the "Software"),
// to deal in the Software without restriction, including without limitation
// the rights to use, copy, modify, merge, publish, distribute, sublicense,
// and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice (including the next
// paragraph) shall be included in all copies or substantial portions of the
// Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
// THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
// FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
// IN THE SOFTWARE.
#pragma once
#include <stdint.h>

namespace Edp {

// Native MTL A only. The caller holds the power wells, excludes PSR and DC sleep,
// and serializes the display engine from plane disable through first scanout.
template<class Io> struct Phy {
    Io &io;
    static constexpr uint32_t ddi = 0x64000, port = 0x64004, buf2 = 0x64008,
        freq = 0x64030, m2p = 0x64040, p2m = 0x64048, timer = 0x640d8,
        clockA = 0x640e0, reversal = 1u << 16, readyError = 0x80008000u,
        enableBit = 1u << 31, update = 3u << 24;

    // intel_cx0_phy.c:557–780,823–834,2010–2025. 38.4 MHz reference.
    // C04..C08 are zero with SSC off. The remaining shared bytes are filled below.
    struct Image { unsigned rate; uint8_t r0,r2,r3,r12,r15,r16,r17,r18,ssc[5]; };
    static constexpr Image images[] = {
        {162000, 0xb4,0x30,1,0xc0,2,0x84,0x4f,0xe5,{0x26,0x0c,0x98,0x46,0x01}},
        {216000, 0x04,0xa2,1,0x00,2,0x85,0x0f,0xe6,{0x33,0x10,0x75,0xb3,0x01}},
        {243000, 0x34,0xda,1,0x20,2,0x85,0x8f,0xe6,{0x39,0x12,0xe3,0xe9,0x01}},
        {270000, 0xf4,0xf8,0,0xa0,1,0x84,0x4f,0xe5,{0x20,0x0a,0x29,0x10,0x01}},
        {324000, 0xb4,0x30,1,0xc0,1,0x85,0x4f,0xe6,{0x26,0x0c,0x98,0x46,0x01}},
        {432000, 0x04,0xa2,1,0x00,1,0x85,0x0f,0xe6,{0x33,0x10,0x75,0xb3,0x01}},
        {540000, 0xf4,0xf8,0,0xa0,0,0x84,0x4f,0xe5,{0x20,0x0a,0x29,0x10,0x01}},
        {675000, 0xb4,0x3e,1,0xc8,0,0x85,0x8f,0xe6,{0xa8,0x0c,0x33,0x54,0x01}},
        {810000, 0x34,0x84,1,0xf0,0,0x84,0x0f,0xe5,{0x30,0x0f,0x3d,0x98,0x01}},
    };
    static constexpr const Image *image(unsigned rate) {
        for (auto &entry : images) if (entry.rate == rate) return &entry;
        return nullptr;
    }
    static constexpr bool supports(unsigned rate) { return image(rate) != nullptr; }

    bool wait(uint32_t reg, uint32_t mask, uint32_t value, unsigned us) {
        for (unsigned elapsed = 0; ; ++elapsed) {
            const auto v = io.rd(reg);
            if (v == ~0u) return false;
            if ((v & mask) == value) return true;
            if (elapsed == us) return false;
            io.us(1);
        }
    }
    void change(uint32_t reg, uint32_t mask, uint32_t value) {
        io.wr(reg, (io.rd(reg) & ~mask) | value);
    }
    bool held() {
        unsigned pw = io.rd(0x45404), aux = io.rd(0x64010);
        return pw != ~0u && (pw & 0xc03) == 0xc03 && aux != ~0u &&
               (aux & 0xc0000) == 0xc0000 && !(io.rd(0x45504) & 0x2000000b) &&
               !((io.rd(0x60800) | io.rd(0x60900)) & enableBit) &&
               !(io.rd(0x60840) & 0xe0000000) && !(io.rd(0x60940) & 0xf0000000);
    }
    bool begin() {
        return held() && !(io.rd(0x70008) & 0xc0000000) && timers();
    }
    bool timers() {
        for (unsigned reg = timer; reg <= timer+4; reg += 4) {
            change(reg, 0xffffff, 0xa000);
            if ((io.rd(reg) & 0xffffff) != 0xa000) return false;
        }
        return true;
    }

    // C10Read::message protocol with port-A offsets, no HDMI hotplug test.
    bool reset(unsigned lane) {
        io.wr(m2p+lane*4, 0x8000);
        if (!wait(m2p+lane*4, readyError, 0, 1000)) return false;
        io.wr(p2m+lane*4, readyError);
        return wait(p2m+lane*4, readyError, 0, 1000);
    }
    enum Op : uint32_t { Read = 0x98000000u, Write = 0x90000000u, Stage = 0x88000000u };
    bool message(unsigned lane, unsigned addr, Op op, uint8_t &byte) {
        const unsigned request = m2p+lane*4, reply = p2m+lane*4;
        if (!held()) return false;
        if (!wait(request, readyError, 0, 1000)) {
            reset(lane);
            return false;
        }
        io.wr(reply, readyError);
        io.wr(request, op | (uint32_t(byte) << 16) | addr);
        bool ok = op == Read || wait(request, enableBit, 0, 1000);
        if (ok && op != Stage) ok = wait(reply, enableBit, enableBit, 1000);
        const auto response = io.rd(reply);
        ok = ok && !(response & 0x8000) &&
            (op == Stage || (response & 0xf8000000) == (op == Read ? 0xa0000000 : 0xa8000000));
        if (ok) {
            if (op == Read) byte = uint8_t(response >> 16);
            io.wr(reply, readyError);
        }
        return reset(lane) && ok; // MTL settle workaround even on success.
    }
    bool wrByte(unsigned lane, unsigned addr, uint8_t data, Op op = Write) {
        return message(lane, addr, op, data);
    }
    bool rmw(unsigned lane, unsigned addr, uint8_t clear, uint8_t set, Op op = Write) {
        uint8_t old = 0;
        if (!message(lane, addr, Read, old)) return false;
        const uint8_t v = (old & ~clear) | set;
        return v == old || wrByte(lane, addr, v, op);
    }
    bool both(unsigned addr, uint8_t clear, uint8_t set, Op op = Write) {
        return rmw(0, addr, clear, set, op) && rmw(1, addr, clear, set, op);
    }
    bool power(unsigned state) {
        change(buf2, 0xff0000, state*0x110000);
        for (unsigned lane = 0; lane < 2; ++lane)
            if (!wait(m2p+lane*4, readyError, 0, 1000) && !reset(lane)) return false;
        if ((io.rd(buf2) & 0xff0000) != state*0x110000) return false;
        change(buf2, update, update);
        return wait(buf2, update, 0, 2000);
    }

    bool disable() {
        if (!held() || (io.rd(0x70008) & 0xc0000000)) return false;
        change(ddi, enableBit, 0);
        if ((io.rd(ddi) & enableBit) || !wait(port, 128, 128, 10000)) return false;
        change(port, 1u<<29, 0);
        return wait(port, 3u<<28, 0, 100);
    }
    bool down() {
        if ((io.rd(ddi) & enableBit) || (io.rd(port) & 0x30000080) != 128 ||
            (io.rd(0x46160) & 0xe0000000) ||
            io.rd(0x46140) || (io.rd(0x60540) & enableBit) || !begin()) return false;
        if (io.rd(buf2) & 0xf0000000) {
            change(buf2, 3u<<30, 0);
            if (!wait(buf2, 0xf0000000, 0, 15000)) return false;
        }
        if (!power(9)) return false;
        if (!held()) return false;
        change(clockA, 0xaa000000, 0);
        io.wr(freq, 0);
        if (!wait(clockA, 0xff000000, 0, 20)) return false;
        change(clockA, 0xf000, 0);
        change(clockA, 0x400, 0);
        return !(io.rd(clockA) & 0xf400);
    }
    // The PLL of the running port as i915 reads it at start (intel_c10pll_readout_hw_state): is it what program() writes?
    // same: false asks only whether the bus answers.
    bool runs(unsigned rate, bool ssc, bool same) {
        const Image *p = image(rate);
        if (!p || !timers() || !both(0xc70, 0, 4)) return false;
        uint8_t want[22], have = 0;
        bytes(*p, ssc, want);
        want[20] = 0x21; want[21] = 0x10;
        for (unsigned i = 0; i < 22; ++i)
            if (!message(0, i < 20 ? 0xc00+i : i == 20 ? 0xc20 : 0xc30, Read, have) || (same && have != want[i])) return false;
        return true;
    }
    static void bytes(const Image &p, bool ssc, uint8_t *pll) {
        const uint8_t v[] = {p.r0,0,p.r2,p.r3,0,0,0,0,0,1,0,0,p.r12,0,0,
                             p.r15,p.r16,p.r17,p.r18,0x23};
        for (unsigned i = 0; i < sizeof v; ++i) pll[i] = v[i];
        if (ssc) for (unsigned i = 0; i < 5; ++i) pll[4+i] = p.ssc[i];
    }
    bool program(const Image &p, unsigned lanes, bool reverse, bool ssc) {
        uint8_t pll[20];
        bytes(p, ssc, pll);
        if (!both(0xc70, 0, 4)) return false;
        for (unsigned i = 0; i < sizeof(pll); ++i)
            if (!wrByte(0, 0xc00+i, pll[i], i%4 ? Stage : Write)) return false;
        if (!wrByte(0, 0xc20, 0x21) || !wrByte(0, 0xc30, 0x10) ||
            !both(0xd02, 3, 0) || !rmw(0, 0xc70, 0, 3) || !both(0xc70, 0, 4))
            return false;
        for (unsigned i = 0; i < 4; ++i) {
            bool unused = (reverse ? 3-i : i) >= lanes;
            if (!rmw(i/2, (i%2) ? 0x602 : 0x402, 64, unused ? 64 : 0)) return false;
        }
        return both(0xc70, 0, 1);
    }
    bool lock(const Image &p, unsigned lanes, bool ssc) {
        const bool reverse = io.rd(ddi) & reversal;
        const unsigned shift = reverse ? 4 : 0;
        change(port, reversal, reverse ? reversal : 0);
        if ((io.rd(port) ^ io.rd(ddi)) & reversal) return false;
        const unsigned select = (reverse ? 0x8500 : 0x8400) | unsigned(ssc);
        change(clockA, 0xf503, select);
        if ((io.rd(clockA) & 0xf503) != select) return false;
        if (!wait(port, 1u<<24, 1u<<24, 100)) return false;
        change(buf2, 3u<<30, 3u<<30);
        if (!wait(buf2, 3u<<28, 3u<<28, 10)) return false;
        change(clockA, 0x22000000, 0x20000000 >> shift);
        if (!wait(clockA, 0x11000000, 0x10000000 >> shift, 10) || !power(2)) return false;
        change(buf2, 0xf0, 0x20);
        change(0x6400c, 0xff0f, 0);
        if ((io.rd(buf2) & 0xf0) != 0x20 || (io.rd(0x6400c) & 0xff0f)) return false;
        change(buf2, 3u<<30, 0);
        if (!wait(buf2, 0xf0000000, 0, 15000) || !power(2) ||
            !program(p, lanes, reverse, ssc)) return false;
        io.wr(freq, p.rate);
        if (io.rd(freq) != p.rate) return false;
        change(clockA, 0x88000000, enableBit >> shift);
        return wait(clockA, 0xff000000, 0xf0000000u >> shift, 3200) && held();
    }
    bool up(unsigned rate, unsigned lanes, bool ssc = false) {
        const Image *p = image(rate);
        if (!p || (lanes != 1 && lanes != 2 && lanes != 4) ||
            (io.rd(ddi) & enableBit) || (io.rd(port) & 0x30000080) != 128 ||
            (io.rd(clockA) & 0xff000000) || !begin()) return false;
        for (unsigned attempt = 0; attempt < 2; ++attempt) {
            if (lock(*p, lanes, ssc)) {
                change(port, 1u<<11, 0);
                return true;
            }
            if (!held()) return false;
            const bool reset0 = reset(0);
            const bool reset1 = reset(1);
            if (!reset0 || !reset1 || !down()) return false;
        }
        return false;
    }

    bool levels(const uint8_t trainSet[4], unsigned lanes) {
        // intel_ddi.c:95 and intel_ddi_buf_trans.c:1040, pre-cursor always zero.
        constexpr uint8_t base[] = {0,4,7,9};
        constexpr uint8_t swing[] = {26,33,38,43,39,45,46,46,55,62};
        constexpr uint8_t post[] = {0,6,11,19,0,7,13,0,7,0};
        if (!trainSet || (lanes != 1 && lanes != 2 && lanes != 4) ||
            !begin() || !both(0xc70, 0, 4) || !both(0xc23, 0xe0, 0x80, Stage) ||
            !both(0xc31, 0xe0, 0x40)) return false;
        for (unsigned i = 0; i < lanes; ++i) {
            const unsigned v = trainSet[i]&3, e = (trainSet[i]>>3)&3;
            if (v+e > 3) return false;
            const unsigned index = base[v]+e, lane = i/2, addr = 0xd80+16*(lane^(i%2));
            if (!rmw(lane, addr, 63, 0) || !rmw(lane, addr+1, 63, swing[index]) ||
                !rmw(lane, addr+2, 63, post[index])) return false;
        }
        return both(0xd71, 0, 5) && both(0xc70, 0, 1);
    }
    bool enable(unsigned lanes) {
        constexpr uint8_t initial[4] = {};
        if ((io.rd(0x70008) & 0xc0000000) || !(io.rd(clockA) & 0x44000000) ||
            !(io.rd(0x60540) & enableBit)) return false;
        change(port, 1u<<29, 1u<<29);
        if (!wait(port, 3u<<28, 3u<<28, 100) || !levels(initial, lanes)) return false;
        const auto width = (lanes-1)*2;
        change(port, 0xc000e, width);
        if ((io.rd(port) & 0xc000e) != width) return false;
        const auto ctl = enableBit | (io.rd(port)&reversal) | width;
        io.wr(ddi, ctl);
        return (io.rd(ddi) & (enableBit|reversal|14)) == ctl && wait(port, 128, 0, 10000);
    }
};
} // namespace Edp

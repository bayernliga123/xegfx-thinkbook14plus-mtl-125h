// Offline test of EdpLinkCheck.hpp: a model of AUX A and the panel's DPCD.
// clang++ -std=c++17 -Wall -Werror -fsanitize=address,undefined -I kexts/XeGfxIntelFB tools/test_intelfb_edplink.cpp -o t && ./t
#include "EdpLinkCheck.hpp"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <vector>
using namespace XifbEdp;
static int checks;
#define CHECK(c) do { checks++; if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); exit(1); } } while (0)

struct Sim {
    std::map<uint32_t, uint32_t> r; std::vector<uint32_t> writes;
    uint8_t dpcd[0x300] = {}; uint64_t us_ = 0; unsigned reads = 0, slept = 0;
    enum { Fine, Silent, Hung, Dead, Defer, Nack, Short } mode = Fine;
    int badFor = 0, deferFor = 0;                     // this many requests answer with no lock / with DEFER, then all is well
    Sim() { r[kAuxCtl] = 0x2c10023f | 1u << 19 | 1u << 18; r[kTconf] = 0xc0000000; dpcd[0x101] = 0x84; dpcd[0x202] = dpcd[0x203] = 0x77; dpcd[0x204] = 1; }
    uint32_t rd(uint32_t o) { return mode == Dead ? kDead : r[o]; }
    void wr(uint32_t o, uint32_t v) {
        writes.push_back(o); r[o] = v; if (o != kAuxCtl) return;
        if (!(v & kOn)) { CHECK(v & 1u << 19); r[o] = (v & ~(1u << 30 | 1u << 28 | 1u << 25)) | 1u << 18; return; }     // acknowledged, AUX power stays requested
        // the word xifbAux() sends for a 4-byte request
        CHECK(v == ((1u << 31) | (1u << 30) | (1u << 29) | (1u << 28) | (3u << 26) | (1u << 25) | (4u << 20) | ((18u - 1) << 5) | (32u - 1) | (1u << 19)));
        reads++; const uint32_t d = r[kAuxData]; const unsigned n = (d & 0xff) + 1; const uint32_t a = d >> 8 & 0xfffff; CHECK(d >> 28 == 9 && n <= 16 && a + n <= sizeof dpcd);
        const uint32_t base = (v & ~(kOn | 0x1fu << 20 | 1u << 28 | 1u << 25)) | 1u << 18;
        if (mode == Hung) return;
        if (mode == Silent) { r[o] = base | 1u << 28; return; }
        uint8_t m[20] = {}; unsigned len = n + 1;
        if (mode == Defer || deferFor > 0) { if (deferFor) deferFor--; m[0] = 0x20; len = 1; } else if (mode == Nack) { m[0] = 0x10; len = 1; } else if (mode == Short) len = n;
        else for (unsigned i = 0; i < n; i++) m[1 + i] = (badFor > 0 && a == 0x202) ? 0 : dpcd[a + i];
        if (badFor > 0 && a == 0x202) badFor--;
        for (int i = 0; i < 20; i += 4) r[kAuxData + i] = (uint32_t)m[i] << 24 | (uint32_t)m[i + 1] << 16 | (uint32_t)m[i + 2] << 8 | m[i + 3];
        r[o] = base | len << 20;
    }
    void us(uint32_t n) { us_ += n; } void ms(uint32_t n) { us_ += n * 1000ull; slept += n; }
    bool onlyAux() { for (uint32_t w : writes) if (w != kAuxCtl && w != kAuxData) return false; return true; }
};
static Link wake(Sim &s) { uint8_t st[3] = {}; const Link l = check(s, 4, st); CHECK(s.onlyAux()); return l; }

int main() {
    for (int bit = 0; bit < 16; bit++) {              // each status bit that i915 tests counts, no other
        uint8_t st[3] = {0x77, 0x77, 1}; st[bit / 8] = (uint8_t)(st[bit / 8] ^ 1 << (bit % 8));
        CHECK(linkOk(st, 4) == (bit % 4 == 3)); CHECK(linkOk(st, 2) == (bit % 4 == 3 || bit >= 8));
    }
    { const uint8_t st[3] = {0x77, 0x77, 0}; CHECK(!linkOk(st, 4)); }
    { Sim s; uint8_t st[3] = {}; CHECK(bootLanes(s, st) == 4 && s.reads == 2 && s.onlyAux() && st[0] == 0x77 && st[2] == 1); }
    { Sim s; s.dpcd[0x202] = 0; uint8_t st[3] = {}; CHECK(!bootLanes(s, st)); }                 // never reports a link: never asked again
    for (uint8_t bad : {0, 3, 0x9f}) { Sim s; s.dpcd[0x101] = bad; uint8_t st[3]; CHECK(!bootLanes(s, st)); }
    { Sim s; CHECK(wake(s) == Link::Ok && s.reads == 1 && s.us_ == 0 && s.writes.size() == 3); }
    { Sim s; s.badFor = 1; CHECK(wake(s) == Link::Ok && s.reads == 2 && s.slept == 20); }
    { Sim s; s.deferFor = 2; CHECK(wake(s) == Link::Ok && s.reads == 3); }
    { Sim s; s.dpcd[0x202] = s.dpcd[0x203] = s.dpcd[0x204] = 0; CHECK(wake(s) == Link::Lost && s.reads == 2 && s.us_ < 25000); }  // the answer is zero
    for (auto m : {Sim::Silent, Sim::Defer, Sim::Nack, Sim::Short}) { Sim s; s.mode = m; CHECK(wake(s) == Link::Unknown && s.reads == 3 && s.us_ < 2000); }
    { Sim s; s.mode = Sim::Hung; CHECK(wake(s) == Link::Unknown && s.reads == 1 && s.us_ <= 11600); printf("AUX hangs: %.1f ms\n", s.us_ / 1e3); }
    { Sim s; s.mode = Sim::Dead; CHECK(wake(s) == Link::Unknown && s.writes.empty() && s.us_ == 0); }
    { Sim s; s.r[kAuxCtl] &= ~(1u << 18); CHECK(wake(s) == Link::Unknown && s.writes.empty() && s.us_ < 2000); }   // AUX without power: not one write
    { Sim s; s.r[kTconf] = 0x80000000; CHECK(wake(s) == Link::Unknown && s.writes.empty()); }                        // pipe not running
    printf("PASS %d checks\n", checks);
}

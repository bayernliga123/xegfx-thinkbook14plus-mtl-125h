#include <cassert>
#include <cstdio>
#include <cstring>
#include <vector>
#include "HdmiPort.hpp"

struct Vbt {
    std::vector<uint8_t> d;
    explicit Vbt(unsigned ver) {
        d.assign(48, 0);
        memcpy(&d[0], "$VBT", 4);
        put16(22, 48); put16(28, 48); put16(30, 0);
        d.resize(48 + 22, 0);
        memcpy(&d[48], "BIOS_DATA_BLOCK ", 16);
        put16(48 + 16, ver);
        put16(48 + 18, 22);
    }
    void put16(size_t at, unsigned v) { d[at] = (uint8_t)v; d[at + 1] = (uint8_t)(v >> 8); }
    void block(uint8_t id, const std::vector<uint8_t> &p) {
        d.push_back(id); d.push_back((uint8_t)p.size()); d.push_back((uint8_t)(p.size() >> 8));
        d.insert(d.end(), p.begin(), p.end());
    }
    void block53(unsigned len) {   // 32-bit length, the 16-bit field wrong on purpose
        std::vector<uint8_t> p(len, 0);
        p[0] = 3; p[1] = (uint8_t)len; p[2] = (uint8_t)(len >> 8); p[3] = (uint8_t)(len >> 16); p[4] = (uint8_t)(len >> 24);
        d.push_back(53); d.push_back(1); d.push_back(0);
        d.insert(d.end(), p.begin(), p.end());
    }
    void general(unsigned size, const std::vector<std::vector<uint8_t>> &kids) {
        std::vector<uint8_t> p(5, 0);
        p[4] = (uint8_t)size;
        for (const auto &k : kids) { assert(k.size() == size); p.insert(p.end(), k.begin(), k.end()); }
        block(2, p);
    }
    const uint8_t *data() { put16(24, d.size()); put16(48 + 20, (unsigned)(d.size() - 48)); return d.data(); }
    size_t size() const { return d.size(); }
};

static std::vector<uint8_t> child(unsigned size, uint16_t type, uint8_t dvo, uint8_t ddc, uint8_t b7 = 0, uint8_t b23 = 0, uint8_t b33 = 0) {
    std::vector<uint8_t> c(size, 0);
    c[0] = 1; c[2] = (uint8_t)type; c[3] = (uint8_t)(type >> 8);
    c[7] = b7; c[16] = dvo; c[19] = ddc; c[23] = b23;
    if (size > 33) c[33] = b33;
    return c;
}
constexpr uint16_t kHdmi = 0x60d2, kDpOnly = 0x68c6, kDpHdmi = 0x60d6, kEdp = 0x78c6;

static const char *run(Vbt &t, unsigned &lim) {
    std::vector<uint8_t> copy(t.data(), t.data() + t.size());   // exact size: ASan sees any read past the end
    return XifbHdmi::port(copy.data(), copy.size(), lim);
}
static void fits(Vbt &t, unsigned wantLimit) { unsigned l = 7; const char *r = run(t, l); if (r) printf("  %s\n", r); assert(!r && l == wantLimit); }
static void refused(Vbt &t, const char *word) { unsigned l = 7; const char *r = run(t, l); assert(r && l == 0 && strstr(r, word)); }
static void cuts(Vbt &t) {   // every prefix: no read past the end, always an answer
    std::vector<uint8_t> full(t.data(), t.data() + t.size());
    for (size_t k = 0; k < full.size(); ++k) {
        std::vector<uint8_t> part(full.begin(), full.begin() + k);
        unsigned l = 7; assert(XifbHdmi::port(part.data(), k, l) && !l);
    }
}

int main() {
    const unsigned vers[] = {155, 183, 184, 191, 192, 194, 195, 196, 203, 204, 208, 209, 248, 249, 256, 263, 264};
    for (unsigned ver : vers)
        for (unsigned size = 33; size <= 44; ++size) {
            { Vbt t(ver); t.general(size, {child(size, kHdmi, 1, 2)}); fits(t, 0); cuts(t); }
            { Vbt t(ver); t.general(size, {child(size, kDpHdmi, 7, 2)}); fits(t, 0); }
            { Vbt t(ver); t.general(size, {child(size, kHdmi, 1, 1)}); refused(t, "pin 2"); }
            { Vbt t(ver); t.general(size, {child(size, kEdp, 1, 2)}); refused(t, "internal"); }
            { Vbt t(ver); t.general(size, {child(size, kHdmi | 1u << 11, 1, 2)}); refused(t, "DVI"); }
            { Vbt t(ver); t.general(size, {child(size, kDpOnly, 7, 2), child(size, kHdmi, 1, 2)}); refused(t, "no TMDS"); }
            { Vbt t(ver); t.general(size, {child(size, kHdmi, 1, 2), child(size, kDpOnly, 7, 2)}); fits(t, 0); }
            { Vbt t(ver); t.general(size, {child(size, kEdp, 10, 2), child(size, kHdmi, 1, 2)}); fits(t, 0); }   // port A first
            { Vbt t(ver); t.general(size, {child(size, 0, 1, 2), child(size, kHdmi, 1, 2)}); fits(t, 0); }       // empty child skipped
            { Vbt t(ver); t.general(size, {child(size, kHdmi, 2, 2)}); refused(t, "no child"); }
            { Vbt t(ver); t.block53(300); t.general(size, {child(size, kHdmi, 1, 2)}); fits(t, 0); cuts(t); }
            { Vbt t(ver); t.block(1, std::vector<uint8_t>(10, 0)); refused(t, "no block 2"); }
            // the fields that change the hardware set-up, each from its version on
            struct F { uint8_t b23, b33; unsigned from; const char *w; } fs[] = {
                {0, 8, 264, "dyn_port"}, {2, 0, 184, "lane_reversal"}, {4, 0, 192, "lspcon"}, {16, 0, 196, "hpd_invert"},
                {0, 1, 195, "dp_usb_type_c"}, {0, 2, 209, "tbt"} };
            for (const F &f : fs) {
                Vbt t(ver); t.general(size, {child(size, kHdmi, 1, 2, 0, f.b23, f.b33)});
                const bool readable = f.b23 || size >= 34;
                if (ver >= f.from && readable) refused(t, f.w); else fits(t, 0);
            }
            // data rates: byte 7 bits 7:5, BDB 204 and later
            const unsigned rate[8] = {0, 297000, 165000, 594000, 340000, 300000, 0, 0};
            for (unsigned code = 0; code < 8; ++code) {
                Vbt t(ver); t.general(size, {child(size, kHdmi, 1, 2, (uint8_t)(code << 5 | 0x1f))});
                fits(t, ver >= 204 ? rate[code] : 0);
            }
        }
    // HDMI as the third child behind two other ports, then BDB 256 with AUX 0x10.
    { Vbt t(256); t.general(40, {child(40,kEdp,10,0), child(40,kDpOnly,8,0), child(40,kHdmi,1,2)}); fits(t,0); cuts(t); }
    { Vbt t(256); auto b = child(40,kHdmi,1,2); b[25] = 0x10; t.general(40,{b}); fits(t,0); cuts(t); }
    { Vbt t(256); t.general(40,{child(40,kDpOnly,7,2)}); refused(t,"no TMDS"); }
    // Port A's panel, a panel entry for port B that no panel answers, then HDMI on port B, 594 MHz.
    { Vbt t(256); t.general(40, {child(40,kEdp,10,3), child(40,kEdp,7,0), child(40,kHdmi,7,2,3 << 5)}); fits(t, 594000); cuts(t); }
    { Vbt t(256); t.general(40, {child(40,kEdp,7,0), child(40,kDpOnly,7,2), child(40,kHdmi,7,2)}); refused(t, "no TMDS"); }
    { Vbt t(256); t.general(40, {child(40,kEdp,7,0), child(40,kHdmi,2,2)}); refused(t, "internal"); }
    { Vbt t(264); t.general(44,{child(44,kHdmi,1,2,0,0,15)}); fits(t,0); }
    { Vbt t(154); t.general(33,{child(33,kHdmi,1,2)}); refused(t,"155"); }
    { Vbt t(256); t.general(32, {child(32,kHdmi,1,2)}); refused(t, "too small"); }
    { unsigned l; assert(XifbHdmi::port(nullptr, 0, l)); const uint8_t z[48] = {}; assert(XifbHdmi::port(z, 48, l)); }
    puts("test_hdmi_port: all passed");
    return 0;
}

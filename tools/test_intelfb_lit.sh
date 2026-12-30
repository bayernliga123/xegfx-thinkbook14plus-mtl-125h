#!/bin/bash
# The display output was lit by the firmware, or CDCLK is not valid, while the kext starts: the manager must still be asked for,
# because every link start checks both again. Only the DDC lines of a lit output are left alone.   test_intelfb_lit.sh [source folder]
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^static bool xifbHdmiRequested(/,/^}/p' "$FB/intelfb.cpp" > "$T/ask.inc"
sed -n '/if (xifbHdmiRequested(pci, m->getLength())) {/,/^                    }/p' "$FB/intelfb.cpp" > "$T/start.inc"
cat > "$T/t.cpp" <<'CPP'
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
using IOByteCount = uint64_t;
enum { kIOPCIConfigVendorID, kIOPCIConfigDeviceID, kIOPCIConfigSubSystemVendorID, kIOPCIConfigSubSystemID };
struct Pci { unsigned id[4]; unsigned configRead16(int i) { return id[i]; } };
using IOPCIDevice = Pci;
static int arg = -1;
static bool PE_parse_boot_argn(const char *, int *v, size_t) { if (arg != -1) *v = arg; return arg != -1; }
static bool gRegs = true;
static unsigned ddi, cd;
static unsigned xr(unsigned r) { return r == 0x64100 ? ddi : r == 0x46000 ? cd : 0; }
#define XIFBLOG(...) ((void)0)
static int reads, dummy;
static int *IOLockAlloc() { return &dummy; }
static void IOLockLock(int *) {}
static void IOLockUnlock(int *) {}
namespace HdmiB {
enum Result { Ok, Busy };
constexpr unsigned power = 1, fuse = 2, cdclkCtl = 0x46000;
static unsigned cdclkKhz(unsigned v) { return v == 0x380264 ? 307200 : 0; }
static Result readEdid(uint8_t *, unsigned, unsigned &) { ++reads; return Busy; }
}
#include "HdmiPort.hpp"
#include "HdmiMode.hpp"
struct IOMemoryMap {};
#define OSSafeReleaseNULL(x) ((void)0)
static bool valid;
static bool xifbVbtMap(Pci *, IOMemoryMap *&, IOMemoryMap *&, const uint8_t *&v, size_t &n) {
    static uint8_t t[118] = {};
    memcpy(t, "$VBT", 4); t[24] = sizeof(t); t[28] = 48;
    t[65] = 1; t[66] = 22; t[68] = 70; t[70] = 2; t[71] = 45; t[77] = 40;
    t[80] = 0xd2; t[81] = 0x60; t[85] = 2 << 5; t[94] = 1; t[97] = valid ? 2 : 1;
    v = t; n = sizeof(t); return true;
}
#include "ask.inc"
struct Map { uint64_t getLength() { return 0x1000000; } } map, *m = &map;
constexpr bool kOSBooleanTrue = true;
struct Fb {
    int *fGmbusLock = nullptr; bool requested = false;
    void setProperty(const char *k, bool) { requested |= !strcmp(k, "XIFBHDMIRequested"); }
    void setProperty(const char *, const void *, unsigned) {}
    void setProperty(const char *, unsigned long long, int) {}
    void start(Pci *pci) {
#include "start.inc"
    }
};
int main() {
    int bad = 0;
    for (int gpu : {0x7d55, 0x7d67}) for (int own : {0, 1}) for (arg = -1; arg <= 1; ++arg)
        for (bool table : {false,true}) for (unsigned lit : {0u, 1u << 31}) for (unsigned clock : {0x380264u, 0u}) {
            Pci p{{0x8086, unsigned(gpu), own ? 0x17aau : 0x1ee7u, own ? 0x384cu : 0x204du}};
            valid = table; ddi = lit; cd = clock; reads = 0;
            Fb fb; fb.start(&p);
            const bool want = gpu == 0x7d55 && (arg == 1 || (arg == -1 && valid));
            if (want && HdmiB::gSourceTmdsKhz != (valid ? 165000u : 0u)) return 1;
            if (fb.requested == want && reads == int(want && !lit)) continue;
            printf("FAIL GPU %x, %s laptop, argument %d, DDI B %#x, CDCLK_CTL %#x: %s, %d reads\n", gpu, own ? "this" : "another", arg, lit, clock, fb.requested ? "asked" : "not asked", reads);
            bad = 1;
        }
    if (!bad) puts("PASS HDMI is asked for by GPU, VBT and boot argument across both subsystem IDs (96 starts)");
    return bad;
}
CPP
clang++ -std=c++17 -Wall -Wno-unused -I"$T" -I"$FB" "$T/t.cpp" -o "$T/t"; "$T/t"

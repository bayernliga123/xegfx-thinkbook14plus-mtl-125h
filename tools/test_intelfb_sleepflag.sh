#!/bin/bash
# Apple's boot NDRV cannot power off, so IONDRVFramebuffer::initForPM() registers its power states with "no system sleep".
# The panel's registerPowerDriver() must hand on the same table without that one bit, and say so.   test_intelfb_sleepflag.sh [source folder]
set -euo pipefail
FB=${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^    IOReturn registerPowerDriver(/,/^    }/p' "$FB/intelfb.cpp" > "$T/reg.inc"
[ -s "$T/reg.inc" ] || { echo "FAIL the panel's framebuffer registers Apple's table as it is"; exit 1; }
cat > "$T/t.cpp" <<'CPP'
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <random>
#include <vector>
using IOReturn = int; using IOPMPowerFlags = unsigned long;
enum { kIOReturnSuccess = 0, kIOReturnNoMemory = -1, kIOPMPreventIdleSleep = 0x40, kIOPMPreventSystemSleep = 0x10 };   // IOPM.h
struct IOPMPowerState { unsigned long version; IOPMPowerFlags capabilityFlags, outputPowerCharacter, inputPowerRequirement; unsigned long rest[8]; };
struct IOService {};
static std::vector<IOPMPowerState> got; static IOService *who; static IOReturn answer; static int calls, said;   // said: -1 nothing
struct IONDRVFramebuffer : IOService {
    virtual IOReturn registerPowerDriver(IOService *d, IOPMPowerState *s, unsigned long n) {   // XNU copies before it returns
        ++calls; who = d; if (s) got.assign(s, s + n); return answer;
    }
    void setProperty(const char *k, bool v) { assert(!strcmp(k, "XeGfxSleepFlagCleared")); said = v; }
    void initForPM(IOPMPowerState *s, unsigned long n) { registerPowerDriver(this, s, n); }
};
struct Panel : IONDRVFramebuffer {
#include "reg.inc"
};
int main() {
    std::mt19937_64 r(112);
    for (int k = 0; k < 20000; k++) {
        const unsigned long n = 1 + r() % 12;
        std::vector<IOPMPowerState> t(n);
        for (auto &s : t) for (size_t i = 0; i < sizeof s / sizeof(long); i++) ((unsigned long *)&s)[i] = r();
        if (k == 0) { t.assign(3, {}); for (int i = 0; i < 3; i++) t[i].capabilityFlags = kIOPMPreventSystemSleep | (i == 2 ? 0x8000 : 0); }   // Apple's
        const auto before = t;
        Panel p; calls = 0; said = -1; answer = k % 7 == 6 ? kIOReturnNoMemory : kIOReturnSuccess; got.clear();
        p.initForPM(t.data(), t.size());
        assert(calls == 1 && who == &p && got.size() == t.size());
        assert(!memcmp(before.data(), t.data(), t.size() * sizeof t[0]));                       // the caller's table stays
        const bool ours = t.size() <= 8;                                                         // Apple's has three
        for (size_t i = 0; i < t.size(); i++) {
            auto want = before[i]; if (ours) want.capabilityFlags &= ~(IOPMPowerFlags)kIOPMPreventSystemSleep;
            assert(!memcmp(&want, &got[i], sizeof want));
        }
        assert((said == 1) == (ours && answer == kIOReturnSuccess));                             // S0ixStandby believes this
    }
    Panel p; said = -1; calls = 0; p.registerPowerDriver(&p, nullptr, 3); assert(calls == 1 && said != 1);
    puts("PASS the panel's power states allow the system to sleep, everything else is Apple's");
}
CPP
clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -I"$T" -o "$T/t" "$T/t.cpp" && "$T/t"

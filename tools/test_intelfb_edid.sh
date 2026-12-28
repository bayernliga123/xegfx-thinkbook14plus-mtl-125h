#!/bin/bash
# sinkReplacedLocked() of Reserved.hpp: when does an EDID read after a pulse of the plug pin count as another display?
set -euo pipefail
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; F=kexts/XeGfxIntelFB
sed -n '/^    bool sinkReplacedLocked() {/,/^    }/p' $F/Reserved.hpp > "$T/f.inc"; [ -s "$T/f.inc" ]
/usr/bin/grep -oE 'edidTries = [0-9]+u; \}' $F/Reserved.hpp | head -1 | /usr/bin/grep -oE '[0-9]+' > "$T/n"
cat > "$T/t.cpp" <<CPP
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <strings.h>
#include <vector>
enum Result { Ok, Busy, BusError, Invalid };
struct Read { Result r; unsigned len; int seed; };
static std::vector<Read> script; static unsigned at, reads;
static Result readEdid(uint8_t *d, unsigned max, unsigned &len) {
    Read x = at < script.size() ? script[at++] : script.back(); reads++;
    len = x.r == Ok ? x.len : 0; if (len > max) return Invalid;
    for (unsigned i = 0; i < len; i++) d[i] = uint8_t(i * 7 + x.seed);
    return x.r;
}
static void IOLockLock(int) {} static void IOLockUnlock(int) {}
static constexpr unsigned kMaxEdidBytes = 512; static const unsigned kTries = $(cat "$T/n");
struct M { uint8_t lastEdid[512]; unsigned lastEdidLen; uint8_t edidTries; int gmbusLock = 0;
#include "f.inc"
};
static int bad;
// polls: how many monitor polls after the pulse; want: the poll that reports another display, 0 = never
static void check(const char *name, std::vector<Read> s, int want, unsigned maxReads) {
    M m{}; m.lastEdidLen = 256; for (unsigned i = 0; i < 256; i++) m.lastEdid[i] = uint8_t(i * 7 + 1);
    script = s; at = reads = 0; m.edidTries = kTries; int got = 0;
    for (int p = 1; p <= 100 && !got; p++) if (m.sinkReplacedLocked()) got = p;
    const bool ok = got == want && reads <= maxReads; bad += !ok;
    printf("%s %s: poll %d (want %d), %u reads\n", ok ? "PASS" : "FAIL", name, got, want, reads);
}
int main() {
    const Read same{Ok, 256, 1}, other{Ok, 256, 2}, shorter{Ok, 128, 1}, no{BusError, 0, 0};
    check("the same display", {same}, 0, 1);
    check("another EDID", {other}, 1, 2);
    check("fewer blocks, for good", {shorter}, 1, 2);
    check("a block lost once", {shorter, same}, 0, 2);
    check("no answer at first, then the same", {no, no, no, same}, 0, 4);
    check("no answer at first, then another", {no, no, no, other}, 4, 5);
    check("lost between the two readings", {other, no, other, other}, 2, 4);
    check("never an answer", {no}, 0, kTries);
    const Read third{Ok, 256, 3};
    check("two different ones, then the old one again", {other, third, same}, 0, 3);
    check("two different ones, then the second one stays", {other, third, third, third}, 2, 4);
    check("the length changes between the two readings", {other, shorter, other, other}, 2, 4);
    M m{}; m.lastEdidLen = 256; script = {other}; at = 0; const bool quiet = !m.sinkReplacedLocked(); bad += !quiet;
    printf("%s no pulse, no reading\n", quiet ? "PASS" : "FAIL");
    return bad != 0;
}
CPP
clang++ -std=c++17 -O1 -Wall -fsanitize=address,undefined -fno-sanitize-recover=all -I"$T" "$T/t.cpp" -o "$T/t"; "$T/t"

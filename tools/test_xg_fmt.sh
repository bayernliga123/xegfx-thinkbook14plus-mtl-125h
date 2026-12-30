#!/bin/bash
# tools/test_xg_fmt.sh: the driver's own printf (xg_fmt in xg_kext.cpp) with the Linux extensions that carry a width: the bits, not the address, and the next argument stays in step
set -eu
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
python3 -I - > "$T/f.inc" <<'P'
s = open('shim/src/xnu/xg_kext.cpp', encoding='utf-8').read(); a = s.index('\nxg_has_pext('); a = s.rindex('\n\n', 0, a); b = s.index('\nxg_fmt(char *'); print(s[a:s.index('\n}\n', a) + 3]); b = s.rindex('\n\n', 0, b); print(s[b:s.index('\n}\n', b) + 3] if b != a else '')
P
cat > "$T/t.cpp" <<'C'
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#define MIN(a, b) ((a) < (b) ? (a) : (b))
struct xg_va_format { const char *fmt; va_list *va; };
#include "f.inc"
static void is(const char *want, size_t len, const char *fmt, ...) { char b[200]; memset(b, 'x', sizeof b); va_list a; va_start(a, fmt); int n = xg_fmt(b, len, fmt, &a); va_end(a); if (strcmp(b, want) || n != (int)strlen(b)) { printf("FAIL %s: \"%s\", right \"%s\"\n", fmt, b, want); exit(1); } }
int main() { const unsigned long m[2] = { 0xffff0000000003fful, 0xabcdeul }; const uint8_t h[3] = { 1, 0xab, 0xff };
	is("mask=000003ff 7", 200, "mask=%*pb %d", 32, m, 7); is("mask=000003ff 7", 200, "mask=%*pb %d", 10, m, 7); is("mask=0000000f", 200, "mask=%*pb", 4, m);
	is("ffff0000,000003ff end", 200, "%*pb %s", 64, m, "end"); is("000abcde,ffff0000,000003ff|5", 200, "%*pb|%u", 96, m, 5u); is("|5", 200, "%*pb|%u", 0, m, 5u); is("|5", 200, "%*pb|%u", 32, (void *)0, 5u);
	is("ffff000", 8, "%*pb", 64, m); is("01 ab ff 9", 200, "%*ph %d", 3, h, 9); is("a 1 b", 200, "%s %d %c", "a", 1, 'b'); puts("TEST_XG_FMT_PASSED"); }
C
clang++ -std=c++17 -w -g -fsanitize=address,undefined -fno-sanitize-recover=undefined -I"$T" "$T/t.cpp" -o "$T/t" && "$T/t"

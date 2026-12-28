#!/bin/bash
# xg_fmt cut from the source: the '*' width of a pointer extension other than %*ph must be consumed
set -euo pipefail
SRC=${1:-$(cd "$(dirname "$0")/.." && pwd)/shim/src/xnu/xg_kext.cpp}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
{ cat <<'H'
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <cstdint>
#include <sys/param.h>
struct xg_va_format { const char *fmt; va_list *va; };
H
sed -n '/^xg_has_pext(const char/,/^}/{H;};/^static int$/{x;d;}' /dev/null
sed -n '/^\/\* a Linux pointer extension/,/^\/\* vsnprintf for the FreeBSD/p' "$SRC" | sed '$d'
cat <<'M'
static int run(const char *f, ...) { char b[256]; va_list ap; va_start(ap, f); xg_fmt(b, sizeof(b), f, &ap); va_end(ap);
    printf("%s\n", b); return !strstr(b, "tail=42"); }
int main() { unsigned long m = 5; int bad = run("mask=%*pb tail=%d", 16, &m, 42) | run("id %*pE tail=%d", 4, "abcd", 42);
    puts(bad ? "FAIL" : "PASS"); return bad; }
M
} > "$T/t.cpp"
xcrun clang++ -std=c++17 -w -fsanitize=address,undefined "$T/t.cpp" -o "$T/t" && "$T/t"

#!/bin/sh
# Builds the CPU-only decoder test.  usage: build_fuzz.sh <outdir> asan|assert|tsan|plain|cov
set -eu
[ $# -eq 2 ] || { echo "usage: $0 <outdir> asan|assert|tsan|plain|cov" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
vk=${VULKAN_HEADERS:-$HOME/src/xe-userland/Vulkan-Headers/include}
case $2 in
    asan)   f="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all" ;;
    assert) f="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -UNDEBUG" ;;
    tsan)   f="-O1 -g -fsanitize=thread" ;;
    plain)  f="-O2 -g" ;;
    cov)    f="-O1 -g -fprofile-instr-generate -fcoverage-mapping" ;;
    *) echo "unknown build $2" >&2; exit 2 ;;
esac
XEV_CXXFLAGS="$f" "$here/parser/build.sh" "$out" >/dev/null
for s in xev_bits xev_av; do
    clang -std=c11 -Wall -Werror -march=x86-64-v3 -DNDEBUG $f -isystem "$vk" -c "$here/$s.c" -o "$out/$s.o"
done
clang++ -std=c++17 -Wall -Werror -march=x86-64-v3 -DNDEBUG $f -I"$here/parser/include" -isystem "$vk" \
    "$here/xev_dec.cpp" "$here/tests/fuzz_parser.cpp" "$out/xev_bits.o" "$out/xev_av.o" "$out/libxevparser.a" -o "$out/fuzz_parser"

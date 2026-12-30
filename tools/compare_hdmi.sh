#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d "$PWD/out/compare.XXXXXX")
trap 'rm -rf "$T"' EXIT
export TMPDIR="$T"
git archive cdedcff kexts/XeGfxIntelFB | tar -xf - -C "$T"
mkdir "$T/tools"
cp tools/{test_intelfb_hdmi_dc5.cpp,hdmi_trace.cpp,direct_stubs.h} "$T/tools/"
flags=(-std=c++17 -O1 -fsanitize=address,undefined -fno-sanitize-recover=all)
nice -n 15 clang++ "${flags[@]}" -DBEFORE "$T/tools/hdmi_trace.cpp" -o "$T/before"
nice -n 15 clang++ "${flags[@]}" tools/hdmi_trace.cpp -o "$T/after"
for side in before after; do
    nice -n 15 "$T/$side" > "out/$side.trace"
done
diff -u out/before.trace out/after.trace
echo "PASS $(grep -c '^[0-9]' out/after.trace) identical writes"

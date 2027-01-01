#!/bin/bash
# run.sh [jobs]: the framework tests of this folder with the Metal driver of this Mac. What Apple's own driver answers decides whether a FAIL
# with the driver of this repository is a fault of ours, of the framework, or of the test. Results: out/compare/. Always exits 0 once all ran.
cd "$(dirname "$0")" || exit 1; J=${1:-3}; O=${OUT:-$PWD/../../../out/compare}; mkdir -p "$O"/{bin,log,mc} && O=$(cd "$O" && pwd); export O
build() { n=${1%.*}; case $1 in
  *.swift) mkdir -p "$O/mc/$n"; cp "$1" "$O/mc/$n/main.swift"; swiftc -Onone -suppress-warnings -module-cache-path "$O/mc/cache" common.swift "$O/mc/$n/main.swift" -o "$O/bin/$n";;
  *.m) clang -fobjc-arc -O1 -w "$1" -framework Foundation -framework Metal -framework MetalPerformanceShaders -framework MetalPerformanceShadersGraph -framework Accelerate -framework CoreImage -framework CoreGraphics -framework ImageIO -framework IOSurface -framework CoreVideo -framework QuartzCore -o "$O/bin/$n";; esac > "$O/log/$n.build" 2>&1 || echo "FAIL build of $1"; }
export -f build
T=$(ls *.swift *.m | grep -v '^common'); xargs -P "$J" -I{} bash -c 'build {}' <<< "$T"
# one at a time: surface_lock measures time
for f in $T; do n=${f%.*}; [ -x "$O/bin/$n" ] || continue; perl -e 'alarm 240; exec @ARGV' "$O/bin/$n" > "$O/log/$n.txt" 2> "$O/log/$n.err"; echo "END rc=$?" >> "$O/log/$n.txt"
  # "// run: <arguments>" in the source: once more with these, apart because the framework may abort there
  sed -n 's|^// run: ||p' "$f" | while read -r a; do perl -e 'alarm 240; exec @ARGV' "$O/bin/$n" $a > "$O/log/$n.$a.txt" 2> "$O/log/$n.$a.err" < /dev/null; echo "END rc=$?" >> "$O/log/$n.$a.txt"; done; done
{ echo "### Framework tests on $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion)"; echo; echo "| Program | Right | Different | End |"; echo "|---|---|---|---|"
  for f in $T; do l=$O/log/${f%.*}.txt; echo "| ${f%.*} | $(grep -c '^PASS' "$l" 2> /dev/null) | $(grep -c '^FAIL' "$l" 2> /dev/null) | $(tail -1 "$l" 2> /dev/null || echo 'not built') |"; done
  echo; echo '```'; for f in $T; do grep -hE '^(FAIL|SKIP)' "$O/log/${f%.*}.txt" 2> /dev/null | cut -c1-220 | sed "s/^/${f%.*}: /"; done; echo; cat "$O/log/surface_lock.txt" 2> /dev/null; echo '```'; } > "$O/summary.md"
cat "$O/summary.md"

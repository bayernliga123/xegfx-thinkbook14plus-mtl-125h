#!/bin/bash
# run.sh [jobs]: builds the Metal tests, runs them with the Metal driver of this Mac and prints what does not match.
# On a Mac with an Apple GPU this checks the expected results themselves: a difference there is a mistake in the test.
#   api/ and language/  one program per area, "PASS name" or "FAIL name"
#   generated/          one program per set, 16 kernels with four inputs each, "DONE 64 checks, n bad"
#   shaders/            kernels (.metal) with the expected value of every thread as a Python function (.py)
# Results: out/metal/. Exit 1 when something differs.
cd "$(dirname "$0")" || exit 1; J=${1:-3}; O=${OUT:-$PWD/../../../out/metal}; mkdir -p "$O"/{bin,log,shaders} && O=$(cd "$O" && pwd); export O
build() { n=$(basename "$1" .m); clang -fobjc-arc -O1 -w -mmacosx-version-min=26.0 "$1" -framework Metal -framework Foundation -framework QuartzCore -framework CoreGraphics -framework IOSurface -o "$O/bin/$n" 2> "$O/log/$n.build" || echo "BUILD $n: $(grep -m1 error: "$O/log/$n.build" | cut -c1-160)"; }
one() { n=$(basename "$1"); perl -e 'alarm 120; exec @ARGV' "$1" > "$O/log/$n.txt" 2>&1; echo "END rc=$?" >> "$O/log/$n.txt"; }
export -f build one
ls api/*.m language/mslconf.m generated/*.m run_shaders.m | xargs -P "$J" -I{} bash -c 'build {}'
ls "$O"/bin/* | grep -v -e run_shaders -e dSYM | xargs -P "$J" -I{} bash -c 'one {}'
for d in shaders/*/; do n=$(basename "$d"); mkdir -p "$O/shaders/$n"; perl -e 'alarm 300; exec @ARGV' "$O/bin/run_shaders" "$O/shaders/$n" "$d"*.metal > "$O/log/shaders-$n.txt" 2>&1; python3 -B check_shaders.py "$O/shaders/$n" "$d" >> "$O/log/shaders-$n.txt"; done
L=$O/log; {
  echo "### Metal tests on $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion)"; echo
  echo "| Part | Right | Different |"; echo "|---|---|---|"
  p=$(cat $(for f in api/*.m language/mslconf.m; do echo "$L/$(basename "$f" .m).txt"; done) 2> /dev/null)
  echo "| API and shading language | $(grep -c '^PASS' <<< "$p") | $(grep -c '^FAIL' <<< "$p") |"
  g=0; b=0; for f in generated/*.m; do if grep -q '^DONE .* 0 bad' "$L/$(basename "$f" .m).txt" 2> /dev/null; then g=$((g+1)); else b=$((b+1)); fi; done
  echo "| Generated sets | $g | $b |"
  echo "| Kernels with expected values | $(cat "$L"/shaders-*.txt | grep -c ' ok$') | $(cat "$L"/shaders-*.txt | grep -cE 'WRONG|REFUSED|COMPILE|ERROR') |"
  echo; echo '```'
  grep -hE '^FAIL|^SKIP' <<< "$p" | cut -c1-200 | head -60
  for f in generated/*.m; do n=$(basename "$f" .m); grep -q '^DONE .* 0 bad' "$L/$n.txt" 2> /dev/null || echo "$n: $(grep -vE '^END rc=0' "$L/$n.txt" 2> /dev/null | tail -2 | tr '\n' ' ' | cut -c1-200)"; done | head -60
  grep -hE 'WRONG|REFUSED|COMPILE|ERROR' "$L"/shaders-*.txt | cut -c1-200 | head -40
  for f in api/*.m language/mslconf.m; do n=$(basename "$f" .m); grep -q '^END rc=[01]$' "$L/$n.txt" 2> /dev/null || echo "$n did not finish: $(tail -1 "$L/$n.txt" 2> /dev/null)"; done
  echo '```'; } > "$O/summary.md"
cat "$O/summary.md"; [ "$(grep -cE '^\| .* \| [0-9]+ \| 0 \|$' "$O/summary.md")" = 3 ]

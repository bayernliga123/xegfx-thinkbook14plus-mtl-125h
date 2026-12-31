#!/bin/bash
# run.sh [jobs]: builds the Metal tests, runs them with the Metal driver of this Mac and prints what does not match.
# On a Mac with an Apple GPU this checks the expected results themselves: a difference there is a mistake in the test.
#   api/ and language/  one program per area, "PASS name" or "FAIL name"
#   generated/          one program per set, 16 kernels with four inputs each, "DONE 64 checks, n bad"
#   shaders/            kernels (.metal) with the expected value of every thread as a Python function (.py)
# MSL_RECORD=<dir> keeps the source of every shader, MSL_LIBRARY=<dir> runs with the libraries offline.sh made from them (see source_hook.m).
# Results: out/metal/. Exit 1 when something differs that is not in known/.
cd "$(dirname "$0")" || exit 1; J=${1:-3}; O=${OUT:-$PWD/../../../out/metal}; mkdir -p "$O"/{bin,log,shaders} && O=$(cd "$O" && pwd); export O
build() { n=$(basename "$1" .m); clang -fobjc-arc -O1 -w -mmacosx-version-min=26.0 "$1" -framework Metal -framework Foundation -framework CoreImage -framework MetalPerformanceShaders -framework QuartzCore -framework CoreGraphics -framework IOSurface -o "$O/bin/$n" 2> "$O/log/$n.build" || echo "BUILD $n: $(grep -m1 error: "$O/log/$n.build" | cut -c1-160)"; }
# perl sets the variable itself: macOS removes it from the environment of its own programs
go() { t=$1; shift; perl -e 'alarm shift; $ENV{DYLD_INSERT_LIBRARIES} = "$ENV{O}/source_hook.dylib"; exec @ARGV' "$t" "$@"; }
one() { n=$(basename "$1"); go 300 "$1" > "$O/log/$n.txt" 2>&1; echo "END rc=$?" >> "$O/log/$n.txt"; }
export -f build go one
clang -fobjc-arc -O1 -dynamiclib -mmacosx-version-min=26.0 source_hook.m -framework Metal -framework Foundation -o "$O/source_hook.dylib" || exit 1
ls api/*.m language/mslconf.m generated/*.m run_shaders.m | xargs -P "$J" -I{} bash -c 'build {}'
ls "$O"/bin/* | grep -v -e run_shaders -e dSYM | xargs -P "$J" -I{} bash -c 'one {}'
# Apple's shader compiler can stop answering on a loaded machine: what got no answer runs once more, alone, with a fresh compiler.
unanswered() { LC_ALL=C grep -lE 'Alarm clock|\(null\)' "$@" 2> /dev/null; }
again=$(unanswered "$O"/log/*.txt); [ -z "$again" ] || { killall MTLCompilerService 2> /dev/null; for f in $again; do one "$O/bin/$(basename "$f" .txt)"; done; }
# sets that differ once more, with a fence after every texture write
fenced() { n=$1; MSL_FENCE=1 go 60 "$O/bin/$n" > "$O/log/$n.fenced" 2>&1; }; export -f fenced
for f in generated/*.m; do n=$(basename "$f" .m); grep -q '^DONE .* 0 bad' "$O/log/$n.txt" || echo "$n"; done | xargs -P "$J" -I{} bash -c 'fenced {}'
shaders() { n=$(basename "$1"); mkdir -p "$O/shaders/$n"; go 300 "$O/bin/run_shaders" "$O/shaders/$n" "$1"*.metal > "$O/log/shaders-$n.txt" 2>&1; python3 -B check_shaders.py "$O/shaders/$n" "$1" >> "$O/log/shaders-$n.txt"; }
for d in shaders/*/; do shaders "$d"; [ -z "$(unanswered "$O/log/shaders-$(basename "$d").txt")" ] || { killall MTLCompilerService 2> /dev/null; shaders "$d"; }; done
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
  for f in generated/*.m; do n=$(basename "$f" .m); grep -q '^DONE .* 0 bad' "$L/$n.txt" 2> /dev/null || echo "$n: $(grep -vE '^END rc=0' "$L/$n.txt" 2> /dev/null | tail -2 | tr '\n' ' ' | cut -c1-160); with fences: $(tail -1 "$L/$n.fenced" 2> /dev/null | cut -c1-60)"; done | head -60
  grep -hE 'WRONG|REFUSED|COMPILE|ERROR' "$L"/shaders-*.txt | cut -c1-200 | head -40
  for f in api/*.m language/mslconf.m; do n=$(basename "$f" .m); grep -q '^END rc=[01]$' "$L/$n.txt" 2> /dev/null || echo "$n did not finish: $(tail -1 "$L/$n.txt" 2> /dev/null)"; done
  echo '```'; } > "$O/summary.md"
cat "$O/summary.md"
# What Apple's own driver on this kind of Mac is known to answer differently stands in known/: only something else is a failure.
K=known/$(sysctl -n machdep.cpu.brand_string | grep -q Intel && echo intel || echo apple).txt
got() { sed -n '/^```$/,/^```$/p' "$O/summary.md" | grep -vE '^```|^SKIP' | sed -E 's/^(FAIL [^ ]+).*/\1/; s/^([^ ]+) (WRONG|REFUSED|COMPILE|ERROR).*/\1 \2/; s/^([^ :]+): DONE .*/\1 differs/; s/^([^ :]+)(:| did not finish).*/\1 stopped/' | LC_ALL=C sort; }
if new=$(LC_ALL=C comm -23 <(got) <(grep -v '^#' "$K" | LC_ALL=C sort)) && [ -z "$new" ]; then echo "nothing new against $K"; else echo "NEW against $K:"; echo "$new"; exit 1; fi

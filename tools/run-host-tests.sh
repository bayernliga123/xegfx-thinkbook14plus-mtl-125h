#!/bin/bash
# Runs the tests that need neither the GPU nor root: core kext, display kext, accelerator. No kext is loaded.
#   tools/run-host-tests.sh [jobs]        Needs ~/src/xe-src (the core tests read it), Python 3 and llvm-objcopy (OBJCOPY=<path>).
set -o pipefail
cd "$(dirname "$0")/.." || exit 1
export LOG="$PWD/out/host-tests"; mkdir -p "$LOG" && : > "$LOG/summary.txt" || exit 1
if [ -z "${OBJCOPY:-}" ]; then
  for OBJCOPY in "$(command -v llvm-objcopy)" /opt/local/libexec/llvm-*/bin/llvm-objcopy /usr/local/opt/llvm/bin/llvm-objcopy; do [ -x "$OBJCOPY" ] && break; done
fi
[ -x "$OBJCOPY" ] || { echo "llvm-objcopy not found: install LLVM or set OBJCOPY" >&2; exit 1; }
export OBJCOPY
one() {
  n=$(basename "$1"); case $1 in
  kexts/tests/*.sh) (cd kexts/tests && bash "$n") ;;
  *.sh) bash "$1" ;;
  kexts/tests/pool3_threads.py) python3 "$1" kexts address ;;
  *.py) python3 "$1" kexts ;;
  *) clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -Ikexts/XeGfxIntelFB -Ikexts/XeGfxAccel/accel -Itools -o "$LOG/$n.bin" "$1" && "$LOG/$n.bin" ;;
  esac > "$LOG/$n.txt" 2>&1 < /dev/null && echo "ok   $n" || echo "FAIL $n, see out/host-tests/$n.txt"
}
export -f one
TESTS=$(ls tools/test_xg_*.sh tools/test_fbmove.sh tools/test_fmt_star.sh tools/test_installers.sh tools/test_desktop_guard.sh tools/test_intelfb_*.sh \
   tools/test_intelfb_{cdclk,cursor,dark,edplink,hdmi_dc5,modes,panel,panels,scale,second,vbl,wake}.cpp \
   kexts/tests/{run_hdmi_r45_tests.sh,frames_test.py,lockwait_test.py,marks_test.py,settle_test.py,vblank_test.py,pool3_threads.py,pool3_model.cpp,idletimer_test.cpp,lift_test.cpp,lift_release_test.cpp,lift_limit_test.py}) || exit 1
xargs -P "${1:-4}" -I{} bash -c 'one {}' <<<"$TESTS" | sort | tee "$LOG/summary.txt"
all=$(wc -l <<<"$TESTS"); good=$(grep -c '^ok ' "$LOG/summary.txt")
echo "$good of $((all)) passed"; [ "$good" -eq "$all" ]

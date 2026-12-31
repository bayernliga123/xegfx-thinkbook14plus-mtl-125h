#!/bin/bash
# Runs the tests that need neither the GPU nor root: core kext, display kext, accelerator. No kext is loaded.
#   tools/run-host-tests.sh [jobs]        Needs ~/src/xe-src (the core tests read it), Python 3 and llvm-objcopy (OBJCOPY=<path>).
#   XEGFX_HOST_TESTS_REPO_ONLY=1          Report tests that need external source trees as skipped.
set -o pipefail
cd "$(dirname "$0")/.." || exit 1
export LOG="$PWD/out/host-tests"; mkdir -p "$LOG" && : > "$LOG/summary.txt" || exit 1
if [ "${XEGFX_HOST_TESTS_REPO_ONLY:-0}" != 1 ]; then
  if [ -z "${OBJCOPY:-}" ]; then
    for OBJCOPY in "$(command -v llvm-objcopy)" /opt/local/libexec/llvm-*/bin/llvm-objcopy /usr/local/opt/llvm/bin/llvm-objcopy; do [ -x "$OBJCOPY" ] && break; done
  fi
  [ -x "$OBJCOPY" ] || { echo "llvm-objcopy not found: install LLVM or set OBJCOPY" >&2; exit 1; }
  export OBJCOPY
fi
one() {
  n=$(basename "$1")
  if [ "${XEGFX_HOST_TESTS_REPO_ONLY:-0}" = 1 ]; then
    case $n in
      test_xg_lock_callout.sh|test_xg_mem.sh|test_xg_rcu_readers.sh|test_xg_shadow_stress.sh|\
      test_xg_signal_pending.sh|test_xg_tasklet.sh|test_xg_upstream64.sh|test_xg_vm_cap.sh)
        echo "skip $n (needs ~/src/xe-src)"
        return ;;
    esac
  fi
  case $1 in
  kexts/tests/*.sh) (cd kexts/tests && bash "$n") ;;
  *.sh) bash "$1" ;;
  kexts/tests/pool3_threads.py) python3 "$1" kexts address ;;
  # its limits are milliseconds of the real clock: a loaded or virtual machine gets two more tries
  kexts/tests/frames_test.py) python3 "$1" kexts || SLOW=5 python3 "$1" kexts || SLOW=20 python3 "$1" kexts ;;
  *.py) python3 "$1" kexts ;;
  *) clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -Ikexts/XeGfxIntelFB -Ikexts/XeGfxAccel/accel -Itools -o "$LOG/$n.bin" "$1" && "$LOG/$n.bin" ;;
  esac > "$LOG/$n.txt" 2>&1 < /dev/null && echo "ok   $n" || { echo "FAIL $n, see out/host-tests/$n.txt"; tail -n 12 "$LOG/$n.txt"; }
}
export -f one
TESTS=$(ls tools/test_xg_*.sh tools/test_agdc_life.sh tools/test_fbmove.sh tools/test_fmt_star.sh tools/test_installers.sh tools/test_desktop_guard.sh tools/test_intelfb_*.sh \
   tools/test_intelfb_{cdclk,cursor,dark,edplink,hdmi_dc5,light,modes,panel,panelkext,panels,scale,second,vbl,wake}.cpp \
   kexts/tests/{run_hdmi_r45_tests.sh,frames_test.py,lockwait_test.py,marks_test.py,settle_test.py,vblank_test.py,pool3_threads.py,pool3_model.cpp,idletimer_test.cpp,layout_test.cpp,lift_test.cpp,lift_release_test.cpp,lift_limit_test.py,hdr_pixels.cpp}) || exit 1
# The tests with limits in milliseconds run alone, after the others: beside three compilers they fail on a small virtual machine.
timed=$'kexts/tests/frames_test.py\ntools/test_xg_tlb.sh'
{ grep -vxF "$timed" <<<"$TESTS" | xargs -P "${1:-4}" -I{} bash -c 'one "$1"' _ {}; for t in $timed; do one "$t"; done; } | sort | tee "$LOG/summary.txt" || exit 1
all=$(wc -l <<<"$TESTS"); good=$(grep -c '^ok ' "$LOG/summary.txt"); skipped=$(grep -c '^skip ' "$LOG/summary.txt")
echo "$good of $((all - skipped)) passed"
[ "$skipped" -eq 0 ] || echo "$skipped skipped"
[ "$good" -eq "$((all - skipped))" ]

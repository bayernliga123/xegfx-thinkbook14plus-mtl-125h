#!/bin/bash
# Runs the tests that need neither the GPU nor root: core kext, display kext, accelerator, Metal plugin. No kext is loaded.
#   tools/run-host-tests.sh [jobs]        Needs ~/src/xe-src (the core tests read it), Python 3 and llvm-objcopy (OBJCOPY=<path>).
#   XEGFX_HOST_TESTS_REPO_ONLY=1          Report tests that need external source trees as skipped.
set -o pipefail
cd "$(dirname "$0")/.." || exit 1
export LOG="$PWD/out/host-tests"; mkdir -p "$LOG" && : > "$LOG/summary.txt" || exit 1
export TMPDIR="$PWD/out" CLANG_MODULE_CACHE_PATH="$PWD/out/modules" PYTHONDONTWRITEBYTECODE=1
if [ "${XEGFX_HOST_TESTS_REPO_ONLY:-0}" != 1 ]; then
  if [ -z "${OBJCOPY:-}" ]; then
    for OBJCOPY in "$(command -v llvm-objcopy)" /opt/local/libexec/llvm-*/bin/llvm-objcopy /usr/local/opt/llvm/bin/llvm-objcopy; do [ -x "$OBJCOPY" ] && break; done
  fi
  [ -x "$OBJCOPY" ] || { echo "llvm-objcopy not found: install LLVM or set OBJCOPY" >&2; exit 1; }
  export OBJCOPY
fi
# Give real-clock deadlines two more tries when the host is busy.
retry_clock() {
  "$@" || SLOW=5 "$@" || SLOW=20 "$@"
}
one() {
  n=${1##*/}
  if [ "${XEGFX_HOST_TESTS_REPO_ONLY:-0}" = 1 ]; then
    case $n in
      test_xg_kpi_rows.sh|test_xg_lock_callout.sh|test_xg_mem.sh|test_xg_rcu_readers.sh|test_xg_runtime_pm.sh|test_xg_shadow_stress.sh|\
      test_xg_signal_pending.sh|test_xg_tasklet.sh|test_xg_upstream64.sh|test_xg_vm_cap.sh)
        echo "skip $n (needs ~/src/xe-src)"
        return ;;
      test_xg_file_pid.sh|test_xg_gsc_wake.sh|test_xg_guc_crash.sh|test_xg_media_gt.sh|\
      test_xg_tlb.sh|test_xg_userptr_worker.sh|test_xg_wa.sh|test_xg_wake_all.sh|test_xg_xa_cyclic.sh)
        if [ ! -d xkpi ]; then echo "skip $n (needs missing xkpi/)"; return; fi ;;
    esac
  fi
  case $1 in
  plugin/tests_*) [ "$(uname)" = Darwin ] || { echo "skip $n (needs macOS)"; return; } ;;
  esac
  case $1 in
  kexts/tests/run_hdmi_r45_tests.sh) (cd kexts/tests && bash "$n") ;;
  tools/test_intelfb_start.sh|tools/test_xg_thread.sh|tools/test_xg_tlb.sh) retry_clock bash "$1" ;;
  *.sh) bash "$1" ;;
  kexts/tests/pool3_threads.py) retry_clock python3 "$1" kexts address ;;
  kexts/tests/frames_test.py|kexts/tests/lockjobs_test.py) retry_clock python3 "$1" kexts ;;
  *.py) python3 "$1" kexts ;;
  *) clang++ -std=c++17 -O1 -w -fsanitize=address,undefined -Ikexts/XeGfxIntelFB -Ikexts/XeGfxAccel/accel -Itools -o "$LOG/$n.bin" "$1" && "$LOG/$n.bin" ;;
  esac > "$LOG/$n.txt" 2>&1 < /dev/null && {
    echo "ok   $n"
    grep '^Not compared:' "$LOG/$n.txt" || :
  } || { echo "FAIL $n, see out/host-tests/$n.txt"; tail -n 12 "$LOG/$n.txt"; }
}
export -f one retry_clock
TESTS=$(ls tools/test_xg_*.sh tools/test_agdc_life.sh tools/test_fbmove.sh tools/test_fmt_star.sh tools/test_installers.sh tools/test_desktop_guard.sh tools/test_intelfb_*.sh \
   tools/test_intelfb_{cdclk,cursor,dark,edplink,hdmi_dc5,light,modes,panel,panelkext,panels,scale,second,vbl,wake}.cpp \
   kexts/tests/{run_hdmi_r45_tests.sh,timing/run.sh,run_flush.py,frames_test.py,lockjobs_test.py,marks_test.py,settle_test.py,vblank_test.py,pool3_threads.py,pool3_model.cpp,idletimer_test.cpp,layout_test.cpp,lift_test.cpp,lift_release_test.cpp,lift_limit_test.py,hdr_pixels.cpp} \
   plugin/tests_{a8,lockjobs,migrate_fail,resset,sampler_slots,sampler_twins,srgb,srgb_image}.py) || exit 1
# Start the longest jobs first. The tests with limits in milliseconds run alone, after the others: beside compilers they
# fail on a small virtual machine.
timed=$'kexts/tests/frames_test.py\ntools/test_xg_tlb.sh'
long='/(test_xg_mei.sh|pool3_threads.py|lockjobs_test.py|test_intelfb_panelkext.cpp|test_desktop_guard.sh|test_xg_vm_owner.sh)$'
{
  { grep -E "$long" <<<"$TESTS"; grep -Ev "$long" <<<"$TESTS"; } | grep -vxF "$timed" |
    xargs -P "${1:-3}" -I{} bash -c 'one "$1"' _ {}
  for t in $timed; do one "$t"; done
} | sort | tee "$LOG/summary.txt" || exit 1
all=$(wc -l <<<"$TESTS"); good=$(grep -c '^ok ' "$LOG/summary.txt"); skipped=$(grep -c '^skip ' "$LOG/summary.txt")
echo "$good of $((all - skipped)) passed"
[ "$skipped" -eq 0 ] || echo "$skipped skipped"
[ "$good" -eq "$((all - skipped))" ]

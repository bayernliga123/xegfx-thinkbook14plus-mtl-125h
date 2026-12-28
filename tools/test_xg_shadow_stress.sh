#!/bin/bash
# More threads than XG_TD_SOFT_LIM: every call from a program gives its shadow and its task back at the end. The production
# xg_kern.c, xg_sched.c, xg_lock.c, linux_current.c, linux_schedule.c, linux_rcu.c, dma-fence.c and the wait of
# i915_request.c run on a small XNU: programs, threads that end anywhere, kthreads, pinned interrupt threads, callers from
# other kexts, sleeps, signals, lookups by number, RCU. AddressSanitizer sees any use of a task after its thread has left.
#   bash tools/test_xg_shadow_stress.sh [source tree] [seconds]
#   First run: limit 6, nothing is reclaimed. Second run: 256 shadows and 300 more threads that live on, so idle
#   shadows are taken from their threads all the time.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${1:-$HERE/..}" && pwd)"; SECS="${2:-10}"
SRC="$HOME/src/xe-src"; KMOD="$SRC/drm-kmod"; LK="$SRC/freebsd/sys/compat/linuxkpi/common/src"
T="$(mktemp -d)"; [ -n "${KEEP:-}" ] && echo "$T" || trap 'rm -rf "$T"' EXIT
SAN="${SAN:-address}"
over() { [ -f "$ROOT/xkpi/src/$1" ] && echo "$ROOT/xkpi/src/$1" || echo "$2"; }
RCU="$(over lkpi/linux_rcu.c "$LK/linux_rcu.c")"; CUR="$(over lkpi/linux_current.c "$LK/linux_current.c")"
FEN="$(over dmabuf/dma-fence.c "$KMOD/drivers/dma-buf/dma-fence.c")"
REQ="$(over i915/i915_request.c "$KMOD/drivers/gpu/drm/i915/i915_request.c")"
sed -n '/^struct request_wait {/,/^}$/p;/^long i915_request_wait_timeout(/,/^}$/p' "$REQ" > "$T/request_wait.inc"
/usr/bin/grep -q request_wait_wake "$T/request_wait.inc"
F=(); G=()
while IFS= read -r f; do F+=("$f"); done < <(XEGFX_OVERLAY="$ROOT/xkpi" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import sys; sys.path.insert(0, sys.argv[1] + "/harness"); import score
print("\n".join(f for f in score.flags("dmabuf") if f not in ("-mkernel", "-O2")))' "$ROOT")
while IFS= read -r f; do G+=("$f"); done < <(XEGFX_OVERLAY="$ROOT/xkpi" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import sys; sys.path.insert(0, sys.argv[1] + "/harness"); import score
print("\n".join(f for f in score.flags("shim") if f not in ("-mkernel", "-O2")))' "$ROOT")
cc_() { local o="$1"; shift; xcrun clang "$@" -O1 -g -fno-stack-protector -fno-omit-frame-pointer -fsanitize="$SAN" -o "$T/$o.o" -c
  "${OBJCOPY:-/opt/local/libexec/llvm-20/bin/llvm-objcopy}" --redefine-sym _panic=_t_panic --redefine-sym _free=_t_free --redefine-sym _malloc=_t_malloc "$T/$o.o"; }
cc_ rcu "${F[@]}" -I "$T" "-DT_RCU=\"$RCU\"" "$HERE/test_xg_shadow_stress_k.c"
cc_ cur "${F[@]}" -I "$T" "-DT_CURRENT=\"$CUR\"" "$HERE/test_xg_shadow_stress_k.c"
cc_ k "${F[@]}" -I "$T" "$HERE/test_xg_shadow_stress_k.c"
cc_ sch "${F[@]}" "$ROOT/xkpi/src/lkpi/linux_schedule.c"
cc_ fence "${F[@]}" "$FEN"
cc_ lock "${G[@]}" "$ROOT/shim/src/fbsd/xg_lock.c"
cc_ sched "${G[@]}" "$ROOT/shim/src/fbsd/xg_sched.c"
bad=0
for run in "12 6u 1 0" "8 6u 0 300"; do
  set -- $run
  sed -e "s/^#define XG_TD_BITS.*/#define XG_TD_BITS $1/" -e "s/^#define XG_TD_SOFT_LIM.*/#define XG_TD_SOFT_LIM $2/" \
    "$ROOT/shim/src/fbsd/xg_kern.c" > "$T/xg_kern.c"
  cc_ kern "${G[@]}" -I "$ROOT/shim/src/fbsd" "$T/xg_kern.c"
  xcrun clang -O1 -g -Wall -Wextra -fsanitize="$SAN" -pthread -Wl,-undefined,dynamic_lookup "$HERE/test_xg_shadow_stress.c" "$T"/*.o -o "$T/t"
  nice -n 15 perl -e 'alarm shift; exec @ARGV' $((SECS + 60)) "$T/t" "$SECS" "$3" "$4" || bad=1
done
exit $bad

#!/bin/bash
# The Linux fixes of 0.0.64 on the production sources: drm_syncobj.c and dma-resv.c whole on the fake XNU of
# test_xg_signal_pending, the boost and shmem page functions cut out of intel_rps.c and i915_gem_shmem.c.
#   bash tools/test_xg_upstream64.sh [source tree]   (default: this one; 0.0.63 must fail)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${1:-$HERE/..}" && pwd)"
SRC="$HOME/src/xe-src"; KMOD="$SRC/drm-kmod"; I915="$KMOD/drivers/gpu/drm/i915"
T="$(mktemp -d)"; [ -n "${KEEP:-}" ] || trap 'rm -rf "$T"' EXIT
SAN="${SAN:-address,undefined}"; rc=0
RPS="$ROOT/xkpi/src/i915/intel_rps.c"; [ -f "$RPS" ] || RPS="$I915/gt/intel_rps.c"
sed -n '/^void intel_rps_dec_waiters/,/^}/p;/^void intel_rps_boost/,/^}/p' "$RPS" > "$T/rps.inc"
awk '/^static void check_release_folio_batch/{p=1} p{print} /^int shmem_sg_alloc_table/{l=1} l&&/^}/{exit}' "$ROOT/xkpi/src/i915/i915_gem_shmem.c" > "$T/shmem.inc"
xcrun clang -O1 -g -Wall -fsanitize="$SAN" -I "$T" "$HERE/test_xg_upstream64_pure.c" -o "$T/pure"
perl -e 'alarm 20; exec @ARGV' "$T/pure" || rc=1

modflags() {
  XEGFX_OVERLAY="$ROOT/xkpi" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import sys; sys.path.insert(0, sys.argv[1] + "/harness"); import score
print("\n".join(f for f in score.flags(sys.argv[2]) if f not in ("-mkernel", "-O2")))' "$ROOT" "$1"
}
{ printf '#include <linux/sched.h>\n#include <linux/sched/signal.h>\nint u_signal_pending(void);\n#undef signal_pending\n#define signal_pending(t) u_signal_pending()\n'
  echo "#include \"$ROOT/xkpi/src/drm/drm_syncobj.c\""; printf '#undef signal_pending\n#define signal_pending(t) linux_signal_pending(t)\n'
  cat "$HERE/test_xg_signal_pending_glue.h"; echo 'void xg_sched_td_clear_intr(struct thread *td) { }'
  cat "$HERE/test_xg_upstream64_glue.h"
} > "$T/glue.c"
O=()
for ms in "drm $T/glue.c" "shim $ROOT/shim/src/fbsd/xg_lock.c" "lkpi $ROOT/xkpi/src/lkpi/linux_schedule.c" "dmabuf $KMOD/drivers/dma-buf/dma-fence.c" "dmabuf $ROOT/xkpi/src/dmabuf/dma-resv.c" "lkpi $ROOT/xkpi/src/lkpi/linux_lock.c"; do
  s="${ms#* }"; o="$T/$(basename "$s").o"; F=(); while IFS= read -r f; do F+=("$f"); done < <(modflags "${ms%% *}")
  xcrun clang "${F[@]}" -O1 -g -fno-stack-protector -fsanitize="$SAN" -c "$s" -o "$o"
  "${OBJCOPY:-/opt/local/libexec/llvm-20/bin/llvm-objcopy}" --redefine-sym _panic=_t_panic --redefine-sym _free=_t_free --redefine-sym _malloc_size=_t_malloc_size "$o"; O+=("$o")
done
xcrun clang -O1 -g -Wall -Wno-unused-function -fsanitize="$SAN" -pthread -Wl,-undefined,dynamic_lookup \
  "$HERE/test_xg_upstream64.c" "${O[@]}" -o "$T/t"
perl -e 'alarm 20; exec @ARGV' "$T/t" || rc=1
exit $rc

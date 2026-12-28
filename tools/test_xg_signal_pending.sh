#!/bin/bash
# An app killed while it waits for the GPU: the production wait code (xg_lock.c, linux_schedule.c, drm_syncobj.c,
# dma-fence.c) on a fake XNU whose interruptible waits end at once for a terminated thread, as thread_mark_wait_locked does.
#   bash tools/test_xg_signal_pending.sh [source tree]   (default: this one; an older tree must fail)
#   RACE=1 adds the abort-against-completion race
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${1:-$HERE/..}" && pwd)"
SRC="$HOME/src/xe-src"; KMOD="$SRC/drm-kmod"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
SAN="${SAN:-address,undefined}"

# the flags of the kext build, for user space and with the sanitizers
modflags() {
  XEGFX_OVERLAY="$ROOT/xkpi" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import sys; sys.path.insert(0, sys.argv[1] + "/harness"); import score
print("\n".join(f for f in score.flags(sys.argv[2]) if f not in ("-mkernel", "-O2")))' "$ROOT" "$1"
}

# the static wait function comes with the whole production file
sed -n '/^xg_sched_td_clear_intr(struct thread \*td)/,/^}/p' "$ROOT/shim/src/fbsd/xg_sched.c" > "$T/clear.c"
{ echo "#include \"$ROOT/xkpi/src/drm/drm_syncobj.c\""; cat "$HERE/test_xg_signal_pending_glue.h"
  if [ -s "$T/clear.c" ]; then echo void; cat "$T/clear.c"; else echo 'void xg_sched_td_clear_intr(struct thread *td) { }'; fi
} > "$T/glue.c"
O=()
for ms in "drm $T/glue.c" "shim $ROOT/shim/src/fbsd/xg_lock.c" "lkpi $ROOT/xkpi/src/lkpi/linux_schedule.c" "dmabuf $KMOD/drivers/dma-buf/dma-fence.c"; do
  s="${ms#* }"; o="$T/$(basename "$s").o"; F=(); while IFS= read -r f; do F+=("$f"); done < <(modflags "${ms%% *}")
  xcrun clang "${F[@]}" -O1 -g -fno-stack-protector -fsanitize="$SAN" -c "$s" -o "$o"
  "${OBJCOPY:-/opt/local/libexec/llvm-20/bin/llvm-objcopy}" --redefine-sym _panic=_t_panic --redefine-sym _free=_t_free "$o"; O+=("$o")
done
xcrun clang -O1 -g -Wall -Wextra -fsanitize="$SAN" -pthread -Wl,-undefined,dynamic_lookup \
  "$HERE/test_xg_signal_pending.c" "${O[@]}" -o "$T/t"
perl -e 'alarm 20; exec @ARGV' "$T/t"

#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME/src/xe-src"
mkdir -p "$ROOT/shim/fbsd" # links that harness/score.py makes too
ln -sfn "$SRC/freebsd/sys/amd64/include" "$ROOT/shim/fbsd/machine"
ln -sfn "$SRC/freebsd/sys/x86/include" "$ROOT/shim/fbsd/x86"
LKPI="$SRC/freebsd/sys/compat/linuxkpi"
KMOD="$SRC/drm-kmod"
T="${TMPDIR:-/tmp}/xg_vm_cap_test_$$"
mkdir -p "$T"
trap 'rm -rf "$T"' EXIT

target=test_xg_vm_cap
flags=-fsanitize=address,undefined
if [[ ${1:-} == --bench ]]; then
  target=bench_xg_userptr
  flags=-pthread
fi
ln -s "$SRC/freebsd/sys/amd64/include" "$T/machine"
ln -s "$SRC/freebsd/sys/x86/include" "$T/x86"
COMMON_CFLAGS=(
  -O2 -Wall -Wno-everything "$flags"
  -std=gnu11 -D_KERNEL -DKLD_MODULE -D__FreeBSD__=15
  -U__APPLE__ -U__MACH__ -U__APPLE_CC__ -D__amd64__ -D__x86_64__ -D__XNU_LKPI__
  -DKBUILD_MODNAME=\"linuxkpi\" -DLINUXKPI_PARAM_PREFIX=compat_
  -ffreestanding -nostdinc -fno-builtin -fno-common
  -include "$LKPI/common/include/linux/compiler_types.h"
  -include "$LKPI/common/include/linux/kconfig.h"
  -include "$ROOT/shim/include/xg_bsdnames.h"
  -I "$ROOT/xkpi/include"
  -I "$ROOT/shim/include"
  -I "$KMOD/linuxkpi/bsd/include"
  -I "$LKPI/common/include"
  -I "$LKPI/dummy/include"
  -I "$KMOD/include"
  -I "$KMOD/include/uapi"
  -I "$ROOT/shim/gen"
  -I "$T"
  -I "$SRC/freebsd/sys"
  -I "$SRC/freebsd/sys/contrib/ck/include"
)

xcrun clang "${COMMON_CFLAGS[@]}" -c "$ROOT/shim/src/fbsd/xg_vm.c" -o "$T/xg_vm.o"
xcrun clang "${COMMON_CFLAGS[@]}" -c "$ROOT/xkpi/src/lkpi/linux_shmemfs.c" -o "$T/linux_shmemfs.o"

OBJCOPY=${OBJCOPY:-/opt/local/libexec/llvm-20/bin/llvm-objcopy}
"$OBJCOPY" \
  --redefine-sym _malloc=_xg_fbsd_malloc \
  --redefine-sym _free=_xg_fbsd_free \
  --redefine-sym _panic=_xg_fbsd_panic \
  "$T/xg_vm.o" "$T/xg_vm_renamed.o"

"$OBJCOPY" \
  --redefine-sym _panic=_xg_fbsd_panic \
  "$T/linux_shmemfs.o" "$T/linux_shmemfs_renamed.o"

xcrun clang -O2 -Wall -Wextra "$flags" \
  "$ROOT/tools/$target.c" "$T/xg_vm_renamed.o" "$T/linux_shmemfs_renamed.o" \
  -o "$T/$target"

"$T/$target"

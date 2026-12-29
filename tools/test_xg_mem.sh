#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME/src/xe-src"
mkdir -p "$ROOT/shim/fbsd" # links that harness/score.py makes too
ln -sfn "$SRC/freebsd/sys/amd64/include" "$ROOT/shim/fbsd/machine"
ln -sfn "$SRC/freebsd/sys/x86/include" "$ROOT/shim/fbsd/x86"
LKPI="$SRC/freebsd/sys/compat/linuxkpi"
T="${TMPDIR:-/tmp}/xg_mem_test_$$"
mkdir -p "$T"
trap 'rm -rf "$T"' EXIT

# 1. Compile production shim/src/fbsd/xg_mem.c with ASan+UBSan instrumentation too
xcrun clang -O2 -Wall -Wno-sign-conversion -Wno-shorten-64-to-32 -Wno-macro-redefined -Wno-unused-function \
  -fsanitize=address,undefined \
  -std=gnu11 -D_KERNEL -DKLD_MODULE -D__FreeBSD__=15 -U__APPLE__ -U__MACH__ -U__APPLE_CC__ -D__amd64__ -D__x86_64__ -D__XNU_LKPI__ \
  -ffreestanding -nostdinc -fno-builtin -fno-common \
  -include "$LKPI/common/include/linux/compiler_types.h" \
  -include "$LKPI/common/include/linux/kconfig.h" \
  -include "$ROOT/shim/include/xg_bsdnames.h" \
  -I "$ROOT/shim/include" -I "$LKPI/common/include" -I "$LKPI/dummy/include" \
  -I "$ROOT/shim/fbsd" -I "$SRC/freebsd/sys" -I "$SRC/freebsd/sys/contrib/ck/include" \
  -c "$ROOT/shim/src/fbsd/xg_mem.c" -o "$T/xg_mem.o"

"${OBJCOPY:-/opt/local/libexec/llvm-20/bin/llvm-objcopy}" \
  --redefine-sym _malloc=_xg_fbsd_malloc \
  --redefine-sym _free=_xg_fbsd_free \
  --redefine-sym _realloc=_xg_fbsd_realloc \
  --redefine-sym _malloc_usable_size=_xg_fbsd_malloc_usable_size \
  "$T/xg_mem.o" "$T/xg_mem_renamed.o"

# 2. Link with ASan+UBSan harness and run
xcrun clang -O2 -Wall -Wextra -fsanitize=address,undefined -pthread \
  "$ROOT/tools/test_xg_mem.c" "$T/xg_mem_renamed.o" -o "$T/test_xg_mem"

"$T/test_xg_mem"

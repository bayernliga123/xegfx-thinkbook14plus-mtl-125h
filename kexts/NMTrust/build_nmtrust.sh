#!/bin/bash
# build_nmtrust.sh <Lilu DEBUG kext> <MacKernelSDK> <out dir> -> <out>/NMTrust.kext
set -euo pipefail
cd "$(dirname "$0")"
LILU=${1:?Lilu DEBUG kext}
MKSDK=${2:?MacKernelSDK}
OUT=${3:?out dir}
SDK="$LILU/Contents/Resources"
[ -f "$SDK/Headers/plugin_start.hpp" ] || { echo "STOP: no Lilu SDK in $LILU"; exit 1; }
K="$MKSDK/Headers"
[ -d "$K" ] || { echo "STOP: no MacKernelSDK at $MKSDK"; exit 1; }
rm -rf "$OUT/NMTrust.kext"
mkdir -p "$OUT/NMTrust.kext/Contents/MacOS"
: > "$OUT/NMTrust.err"
FLAGS=(-arch x86_64 -mmacosx-version-min=15.0 -fapple-kext -mkernel -nostdinc -I"$K" -I"$SDK"
       -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -DPRODUCT_NAME=NMTrust -DMODULE_VERSION=1.0.2
       -std=c++17 -fno-rtti -fno-exceptions -fno-builtin -fno-common -O2 -Wall -Wno-unused-parameter -g0)
xcrun clang++ "${FLAGS[@]}" -c nmtrust.cpp -o "$OUT/nmtrust.o" 2>> "$OUT/NMTrust.err" || { cat "$OUT/NMTrust.err"; exit 1; }
xcrun clang++ "${FLAGS[@]}" -Wno-sign-conversion -Wno-shadow -c "$SDK/Library/plugin_start.cpp" -o "$OUT/plugin_start.o" 2>> "$OUT/NMTrust.err" || { cat "$OUT/NMTrust.err"; exit 1; }
if [ -s "$OUT/NMTrust.err" ]; then
  echo "STOP: NMTrust compiler warnings/errors:"
  cat "$OUT/NMTrust.err"
  exit 1
fi
xcrun clang++ -arch x86_64 -mmacosx-version-min=15.0 -fapple-kext -nostdlib -Xlinker -kext \
  -L"$MKSDK/Library/x86_64" -lkmodc++ -lkmod -lcc_kext \
  "$OUT/nmtrust.o" "$OUT/plugin_start.o" -o "$OUT/NMTrust.kext/Contents/MacOS/NMTrust" 2> "$OUT/link.err" || { cat "$OUT/link.err"; exit 1; }
if [ -s "$OUT/link.err" ]; then
  echo "STOP: NMTrust linker warnings/errors:"
  cat "$OUT/link.err"
  exit 1
fi
cp Info.plist "$OUT/NMTrust.kext/Contents/Info.plist"
plutil -lint "$OUT/NMTrust.kext/Contents/Info.plist" >/dev/null
EXE="$OUT/NMTrust.kext/Contents/MacOS/NMTrust"
SYMS=$(xcrun nm "$EXE")
grep -q ' _kmod_info' <<< "$SYMS" || { echo "STOP: missing _kmod_info"; exit 1; }
grep -q ' _NMTrust_kern_start' <<< "$SYMS" || { echo "STOP: missing _NMTrust_kern_start"; exit 1; }
grep -q ' _NMTrust_kern_stop' <<< "$SYMS" || { echo "STOP: missing _NMTrust_kern_stop"; exit 1; }
SIMD_CNT=$(xcrun objdump -d "$EXE" | grep -cE '\b[xyz]mm[0-9]' || true)
[ "$SIMD_CNT" = "0" ] || { echo "STOP: found $SIMD_CNT SIMD/FPU instructions in NMTrust"; exit 1; }
echo "NMTrust $(shasum -a 256 "$EXE" | awk '{print $1}') $(stat -f %z "$EXE") B (simd=0)"

#!/bin/bash
# Build & stage Intel Arc Xe-LPG/Xe-LPM+ Hardware VideoToolbox Decoder (libxevdec.dylib)
# The default is the decoder in xevdec/native. XEV_NATIVE=0 links FFmpeg instead.
set -euo pipefail

R="$(cd "$(dirname "$0")/../.." && pwd)"
FF_SRC="${FF_DEC_SRC:-$HOME/src/ffmpeg-vk/src}"
FF_BUILD="${FF_DEC_BUILD:-$HOME/src/ffmpeg-vk/build-dec}"
FF_PREFIX="${FF_DEC_PREFIX:-$HOME/src/ffmpeg-vk/prefix-dec}"
VK_INC="${XEGFX_VK_INC:-$HOME/src/xe-userland/Vulkan-Headers/include}"
OUT_DYLIB="${XEVDEC_OUT_DYLIB:-$R/out-release/plugin/libxevdec.dylib}"
EXPORTS_LIST="$R/video/xevdec/xevdec.exports"

mkdir -p "$(dirname "$OUT_DYLIB")"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/xevdec-build.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

if [ "${XEV_NATIVE:-1}" = 1 ]; then
  N="$R/video/xevdec/native"
  CF=(-c -arch x86_64 -march=x86-64-v3 -O3 -fvisibility=hidden -Wall -Wextra -Werror -Wno-unused-parameter
      -mmacosx-version-min=15.0 -DNDEBUG -I"$VK_INC" -I"$R/video/xevdec" -I"$N")
  VULKAN_HEADERS="$VK_INC" bash "$N/parser/build.sh" "$TMP_DIR"
  xcrun clang "${CF[@]}" -DXEV_NATIVE=1 -fobjc-arc "$R/video/xevdec/xevdec.m" -o "$TMP_DIR/xevdec.o"
  xcrun clang "${CF[@]}" -std=c11 "$N/xev_av.c" -o "$TMP_DIR/xev_av.o"
  xcrun clang "${CF[@]}" -std=c11 "$N/xev_bits.c" -o "$TMP_DIR/xev_bits.o"
  xcrun clang++ "${CF[@]}" -std=c++17 "$N/xev_vk.cpp" -o "$TMP_DIR/xev_vk.o"
  xcrun clang++ "${CF[@]}" -std=c++17 -isystem "$N/parser/include" "$N/xev_dec.cpp" -o "$TMP_DIR/xev_dec.o"
  BACKEND=("$TMP_DIR"/xev_{av,bits,vk,dec}.o "$TMP_DIR/libxevparser.a" -lc++)
else
# Compile C/ObjC translation units separately so strict -Wall -Wextra -Werror applies cleanly
# while FFmpeg internal headers in xevdec_ff_lowdelay.c stay warning-clean.
xcrun clang -c -arch x86_64 -march=x86-64-v3 -O3 -fobjc-arc -fvisibility=hidden \
  -Wall -Wextra -Werror -Wno-unused-parameter \
  -mmacosx-version-min=15.0 \
  -I"$FF_PREFIX/include" -I"$VK_INC" -I"$R/video/xevdec" \
  "$R/video/xevdec/xevdec.m" -o "$TMP_DIR/xevdec.o"

xcrun clang -c -arch x86_64 -march=x86-64-v3 -O3 -fvisibility=hidden \
  -Wall -Wextra -Wno-unused-parameter \
  -mmacosx-version-min=15.0 \
  -I"$FF_BUILD" -I"$FF_PREFIX/include" -I"$FF_SRC" \
  "$R/video/xevdec/xevdec_ff_lowdelay.c" -o "$TMP_DIR/xevdec_ff_lowdelay.o"

xcrun clang -c -arch x86_64 -march=x86-64-v3 -O3 -fvisibility=hidden \
  -Wall -Wextra -Wno-unused-parameter \
  -mmacosx-version-min=15.0 \
  -I"$FF_BUILD" -I"$FF_PREFIX/include" -I"$FF_SRC" \
  "$R/video/xevdec/xevdec_ff_vp9.c" -o "$TMP_DIR/xevdec_ff_vp9.o"
BACKEND=("$TMP_DIR"/xevdec_ff_{vp9,lowdelay}.o "$FF_PREFIX/lib/libavcodec.a" "$FF_PREFIX/lib/libavutil.a")
fi

xcrun clang -c -arch x86_64 -march=x86-64-v3 -O3 -fvisibility=hidden \
  -Wall -Wextra -Werror -Wno-unused-parameter \
  -mmacosx-version-min=15.0 \
  "$R/plugin/nvmtl_gpu_accounting.c" -o "$TMP_DIR/nvmtl_gpu_accounting.o"

TMP_OUT="$TMP_DIR/libxevdec.dylib"
xcrun clang -dynamiclib \
  -install_name /Library/GPUBundles/nvmtl/libxevdec.dylib \
  -arch x86_64 -march=x86-64-v3 -O3 -fobjc-arc -fvisibility=hidden \
  -mmacosx-version-min=15.0 \
  -Wl,-exported_symbols_list,"$EXPORTS_LIST" \
  -Wl,-dead_strip \
  "$TMP_DIR/xevdec.o" \
  "$TMP_DIR/nvmtl_gpu_accounting.o" \
  "${BACKEND[@]}" \
  -lm \
  -framework Foundation -framework CoreFoundation -framework CoreMedia \
  -framework CoreVideo -framework IOSurface -framework VideoToolbox -framework IOKit \
  -o "$TMP_OUT"

chmod 0755 "$TMP_OUT"
/usr/bin/strip -x "$TMP_OUT"
xattr -cr "$TMP_OUT" 2>/dev/null || true
codesign -f -s - -i com.xegfx.libxevdec "$TMP_OUT"
codesign --verify --strict "$TMP_OUT"

mv -f "$TMP_OUT" "$OUT_DYLIB"

# Post-stage verification
ID_LINE="$(otool -D "$OUT_DYLIB" | tail -n 1)"
if [ "$ID_LINE" != "/Library/GPUBundles/nvmtl/libxevdec.dylib" ]; then
  echo "ERROR: unexpected install_name: $ID_LINE" >&2
  exit 1
fi
OTOOL_L="$(otool -L "$OUT_DYLIB")"
if awk 'NR>1 && index($0, "/Users/") { found=1 } END { exit(found ? 0 : 1) }' <<< "$OTOOL_L"; then
  echo "ERROR: forbidden /Users/ link detected in otool -L" >&2
  printf '%s\n' "$OTOOL_L" >&2
  exit 1
fi

EXPORTS_ACTUAL="$(nm -gU "$OUT_DYLIB" | awk '{print $3}' | LC_ALL=C sort)"
EXPORTS_EXPECTED="$(LC_ALL=C sort "$EXPORTS_LIST")"
if [ "$EXPORTS_ACTUAL" != "$EXPORTS_EXPECTED" ]; then
  echo "ERROR: exported symbol mismatch!" >&2
  diff -u <(printf '%s\n' "$EXPORTS_EXPECTED") <(printf '%s\n' "$EXPORTS_ACTUAL") >&2 || true
  exit 1
fi

SIGN_ID="$(codesign -dvvv "$OUT_DYLIB" 2>&1 | awk -F= '/^Identifier=/{print $2; seen=1} END{if(!seen) print ""}')"
if [ "$SIGN_ID" != "com.xegfx.libxevdec" ]; then
  echo "ERROR: unexpected codesign Identifier: $SIGN_ID" >&2
  exit 1
fi

REQUIRED_STRINGS=(
  "com.apple.videotoolbox.videodecoder.avd.avc"
  "com.apple.videotoolbox.videodecoder.h264.gva"
  "com.apple.videotoolbox.videodecoder.avd.hevc"
  "com.apple.videotoolbox.videodecoder.avd.vp9"
  "com.apple.videotoolbox.videodecoder.avd.av1"
  "com.apple.videotoolbox.videodecoder.vpx.gva"
  "com.apple.videotoolbox.videodecoder.qvpx.gva"
  "com.xegfx.videodecoder.vp9.hw"
  "com.apple.videotoolbox.videodecoder.hevc.gva"
  "VTSupportedProfileArray"
  "FigRegistryAddItem"
  "FigRegistryGetTypeID"
  "FigRegistryCopyItemList"
  "FigRegistryItemGetFactory"
  "FigRegistryItemCopyDescription"
)
STR_DUMP="$(strings "$OUT_DYLIB")"
for tok in "${REQUIRED_STRINGS[@]}"; do
  if ! grep -Fq "$tok" <<< "$STR_DUMP"; then
    echo "ERROR: missing required R6/R8 string '$tok'" >&2
    exit 1
  fi
done

echo "=== libxevdec.dylib staged & verified: $OUT_DYLIB ==="
otool -D "$OUT_DYLIB"
otool -L "$OUT_DYLIB"
nm -gU "$OUT_DYLIB"
codesign -dvvv "$OUT_DYLIB" 2>&1 | grep -E '^(Executable|Identifier|Format|CDHash|Signature)='
shasum -a 256 "$OUT_DYLIB"

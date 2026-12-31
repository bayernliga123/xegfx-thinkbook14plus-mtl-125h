#!/bin/bash
# Build & stage FFmpeg-Free Direct-Vulkan Intel Arc Xe-LPG VideoToolbox Encoder Bundle (XeVEnc.bundle)
set -euo pipefail

R="$(cd "$(dirname "$0")/../.." && pwd)"
VK_INC="${XEGFX_VK_INC:-$HOME/src/xe-userland/mesa/include}"
if [ ! -f "$VK_INC/vulkan/vulkan_core.h" ]; then
  VK_INC="$HOME/src/xe-userland/Vulkan-Headers/include"
fi
OUT_BUNDLE="${XEVENC_OUT_BUNDLE:-$R/out-release/video-plugin/XeVEnc.bundle}"

rm -rf "$OUT_BUNDLE"
mkdir -p "$OUT_BUNDLE/Contents/MacOS"

xcrun clang -arch x86_64 -march=x86-64-v3 -O3 -bundle -fobjc-arc -fvisibility=hidden \
  -Wall -Wextra -Werror ${XEVENC_CFLAGS:-} \
  -mmacosx-version-min=15.0 \
  -I"$VK_INC" \
  -Wl,-exported_symbols_list,"$R/video/xevenc/xevenc.exports" \
  -Wl,-dead_strip \
  "$R/video/xevenc/xevenc.m" "$R/plugin/nvmtl_gpu_accounting.c" \
  -lm \
  -framework Foundation -framework CoreFoundation -framework CoreMedia \
  -framework CoreVideo -framework IOSurface -framework VideoToolbox -framework IOKit \
  -o "$OUT_BUNDLE/Contents/MacOS/XeVEnc"

/usr/bin/strip -x "$OUT_BUNDLE/Contents/MacOS/XeVEnc"

cp "$R/video/xevenc/Info.plist" "$OUT_BUNDLE/Contents/Info.plist"
plutil -lint "$OUT_BUNDLE/Contents/Info.plist" >/dev/null
chmod 0755 "$OUT_BUNDLE" "$OUT_BUNDLE/Contents" "$OUT_BUNDLE/Contents/MacOS" \
  "$OUT_BUNDLE/Contents/MacOS/XeVEnc"
chmod 0644 "$OUT_BUNDLE/Contents/Info.plist"
xattr -cr "$OUT_BUNDLE" 2>/dev/null || true

codesign -f -s - -i org.watchthelight.XeVEnc "$OUT_BUNDLE"
codesign --verify --strict --deep "$OUT_BUNDLE"

echo "=== XeVEnc.bundle staged (Direct Vulkan Video, FFmpeg-free): $OUT_BUNDLE ==="
stat -f "XeVEnc binary: %z bytes" "$OUT_BUNDLE/Contents/MacOS/XeVEnc"
du -sk "$OUT_BUNDLE"
otool -L "$OUT_BUNDLE/Contents/MacOS/XeVEnc"
nm -gU "$OUT_BUNDLE/Contents/MacOS/XeVEnc"
shasum -a 256 "$OUT_BUNDLE/Contents/MacOS/XeVEnc" "$OUT_BUNDLE/Contents/Info.plist"
codesign -dvvv "$OUT_BUNDLE" 2>&1 | grep -E '^(Identifier|Format|CDHash|Signature|TeamIdentifier)='

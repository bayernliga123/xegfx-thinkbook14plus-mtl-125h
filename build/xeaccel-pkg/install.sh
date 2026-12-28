#!/bin/bash
# xeaccel package: installs XeGfxAccel.kext into /Library/Extensions and rebuilds the auxiliary kernel collection.
# <wtl> project: xegfx | author: watchthelight </wtl>
# Run as root from the package folder. uninstall.sh (same folder) takes it out again; both keep a backup of the KC.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); EXT=/Library/Extensions; KC=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
K=/System/Library/Kernels/kernel; KARG=(--allow-missing-kdk); [ -f "$K" ] && KARG+=(--kernel "$K")
KB=/System/Library/KernelCollections/BootKernelExtensions.kc; KS=/System/Library/KernelCollections/SystemKernelExtensions.kc
die() { echo "xeaccel: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root"
MODE=${XEACCEL_MODE:-install}
case $MODE in install|uninstall) ;; *) die "XEACCEL_MODE is '$MODE', want install or uninstall";; esac
BK=/Library/XeGfx/backup-xeaccel-$(date +%Y%m%d-%H%M%S); mkdir -p "$BK"; [ -f "$KC" ] && cp -p "$KC" "$BK/"
NEW="$KC.xeaccel-new"; rm -f "$NEW"
# every path changed below is saved first; unless the new collection is in place at the end, all of them go back
SAVED=(); DONE=0
keep() { local p; for p in "$@"; do [ ! -e "$p" ] || { mkdir -p "$BK/files$(dirname "$p")" && ditto "$p" "$BK/files$p"; } || die "cannot back up $p"; SAVED+=("$p"); done; }
undo() {
  [ "$DONE" = 0 ] || return 0
  set +e; rm -f "$NEW"
  for p in ${SAVED[@]+"${SAVED[@]}"}; do rm -rf "$p"; [ ! -e "$BK/files$p" ] || ditto "$BK/files$p" "$p" || echo "xeaccel: could not restore $p, copy it from $BK/files$p" >&2; done
  [ ${#SAVED[@]} = 0 ] || echo "xeaccel: nothing installed, the previous files are back" >&2
}
trap undo EXIT
if [ "$MODE" = install ]; then
  (cd "$HERE" && shasum -a 256 --strict -c SHA256SUMS --quiet) || die "SHA256SUMS mismatch"
  keep "$EXT/XeGfxAccel.kext"
  rm -rf "$EXT/XeGfxAccel.kext"; ditto "$HERE/XeGfxAccel.kext" "$EXT/XeGfxAccel.kext"
  chown -R root:wheel "$EXT/XeGfxAccel.kext"; chmod -R 755 "$EXT/XeGfxAccel.kext"
else
  keep "$EXT/XeGfxAccel.kext"
  rm -rf "$EXT/XeGfxAccel.kext"
fi
kmutil create -n aux --volume-root / "${KARG[@]}" -B $KB -S $KS --repository "$EXT" -A "$NEW" -z > "$BK/kmutil.log" 2>&1 || die "kernel collection build failed (log $BK/kmutil.log; old KC kept)"
INS=$(kmutil inspect -a x86_64 -A "$NEW" 2>/dev/null) || die "cannot inspect the new collection"
if [ "$MODE" = install ]; then grep -q '^org.watchthelight.XeGfxAccel[[:space:]]' <<<"$INS" || die "XeGfxAccel missing from the new collection"
else grep -q '^org.watchthelight.XeGfxAccel[[:space:]]' <<<"$INS" && die "XeGfxAccel still in the new collection"; fi
for k in XeGfx XeGfxIntelFB XeGfxAGDC; do [ ! -d "$EXT/$k.kext" ] || grep -q "^org.watchthelight.$k[[:space:]]" <<<"$INS" || die "$k missing from the new collection"; done
for k in NVRM NVRMFB NVAccel; do [ ! -d "$EXT/$k.kext" ] || grep -q "^com.nullmoth.$k[[:space:]]" <<<"$INS" || die "$k missing from the new collection"; done
mv -f "$NEW" "$KC"; DONE=1
echo "xeaccel: $MODE done (backup $BK); reboot to apply"

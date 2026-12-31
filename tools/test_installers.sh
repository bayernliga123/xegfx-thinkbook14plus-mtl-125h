#!/bin/bash
# Runs the three install scripts against a throwaway root with stubbed kmutil, id, chown and nvram: no root needed and
# nothing outside the temp folder is touched. A failed run must leave every installed file as it was.
#   tools/test_installers.sh [folder with the scripts, default this repo]
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd); FROM=${1:-$REPO}
T=$(mktemp -d "${TMPDIR:-/tmp}/xg_installers.XXXXXX"); trap 'rm -rf "$T"' EXIT
bad=0; check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; bad=1; fi; }

mkdir "$T/bin"
printf '#!/bin/bash\n[ "${1:-}" = -u ] && echo 0 || /usr/bin/id "$@"\n' > "$T/bin/id"
for c in chown nvram codesign install_name_tool; do printf '#!/bin/bash\nexit 0\n' > "$T/bin/$c"; done
printf '#!/bin/bash\n/bin/cp "${@: -2:1}" "${@: -1}"\n' > "$T/bin/install"
# create: FAIL=create fails; inspect: lists the installed kexts (less $DROP), then enough lines to overfill a pipe
cat > "$T/bin/kmutil" <<'K'
#!/bin/bash
R=${ROOT_UNDER_TEST:?}
if [ "$1" = create ]; then [ "${FAIL:-}" != create ] || exit 1; while [ "$1" != -A ]; do shift; done; echo new > "$2"; exit; fi
for k in "$R"/Library/Extensions/*.kext; do n=$(basename "$k" .kext); [ "$n" = "${DROP:-}" ] && continue
  case $n in NV*|NM*) p=com.nullmoth;; *) p=org.watchthelight;; esac; printf '%s.%s\t1\n' $p "$n"; done
i=0; while [ $i -lt 4000 ]; do echo "com.apple.filler.kext.number.$i	1"; i=$((i+1)); done
K
chmod +x "$T/bin/"*

kext() { mkdir -p "$1/Contents/MacOS"; echo "$2" > "$1/Contents/MacOS/$(basename "$1" .kext)"; }
state() { (cd "$1" && find Library/Extensions Library/KernelCollections Library/GPUBundles usr -type f -exec shasum {} + 2>/dev/null | sort -k2 | shasum | cut -c1-12); }
bin() { cat "$1/Library/Extensions/$2.kext/Contents/MacOS/$2" 2>/dev/null || echo none; }
# fresh <script>: a root with old kexts, and the script with its absolute paths moved under that root
fresh() {
  local k f
  R=$(mktemp -d "$T/root.XXXX"); mkdir -p "$R/pkg/tools" "$R/usr/local/bin" "$R/Library/KernelCollections" "$R/Library/GPUBundles/nvmtl" "$R/built" "$R/ulib"
  for k in XeGfx XeGfxAccel XeGfxIntelFB XeGfxAGDC NVRM; do kext "$R/Library/Extensions/$k.kext" old; done
  for k in XeGfxAccel XeGfxIntelFB; do kext "$R/pkg/tools/$k.kext" new; done
  kext "$R/pkg/out/XeGfx.kext" new; echo new > "$R/pkg/out/xgprobe"; kext "$R/built/XeGfxAccel.kext" new; kext "$R/built/XeGfxAGDC.kext" new
  for f in libdrm.2.dylib libvulkan_intel.dylib; do echo new > "$R/ulib/$f"; echo old > "$R/Library/GPUBundles/nvmtl/$f"; done
  echo old > "$R/usr/local/bin/xgprobe"; echo old > "$R/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
  (cd "$R/pkg/tools" && find ./*.kext -type f -exec shasum -a 256 {} + > SHA256SUMS)
  sed -E "s#/(Library|System/Library|usr/local)/#$R/\1/#g" "$FROM/$1" > "$R/pkg/tools/install.sh"
}
run() { env ROOT_UNDER_TEST="$R" PATH="$T/bin:$PATH" XEGFX_ACCEL="$R/built/XeGfxAccel.kext" XEGFX_AGDC="$R/built/XeGfxAGDC.kext" \
  XEGFX_INTELFB="$R/none" XEGFX_USERLAND="$R/ulib" "$@" bash "$R/pkg/tools/install.sh" > "$R/log" 2>&1; echo $?; }

packages=1
if [ "${XEGFX_HOST_TESTS_REPO_ONLY:-0}" = 1 ] && [ ! -d "$FROM/build" ]; then
  echo "Not compared: build/ package installers missing"
  packages=0
fi
for row in "build/xeaccel-pkg/install.sh XEACCEL_MODE XeGfxAccel" "build/xeintelfb-pkg/install.sh XEINTELFB_MODE XeGfxIntelFB" "tools/install.sh XEGFX_MODE XeGfx"; do
  set -- $row; s=$1 m=$2 k=$3
  if [ "$packages" = 0 ] && [[ $s = build/* ]]; then continue; fi
  fresh $s; check "$s install" "$(run A=1) $(bin "$R" $k) $(cat "$R/Library/KernelCollections/AuxiliaryKernelExtensions.kc")" "0 new new"
  fresh $s; check "$s uninstall" "$(run $m=uninstall) $(bin "$R" $k)" "0 none"
  for mode in install uninstall; do
    fresh $s; b=$(state "$R"); rc=$(run $m=$mode FAIL=create); check "$s $mode, collection build fails: nothing changed" "$rc $(state "$R")" "1 $b"
  done
  fresh $s; b=$(state "$R"); rc=$(run DROP=$k); check "$s install, kext left out of the collection: nothing changed" "$rc $(state "$R")" "1 $b"
  fresh $s; b=$(state "$R"); rc=$(run $m=instal); check "$s unknown mode is refused" "$rc $(state "$R")" "1 $b"
done
if [ "$packages" = 1 ]; then
fresh build/xeaccel-pkg/install.sh; b=$(state "$R"); rc=$(run DROP=XeGfx); check "xeaccel notices that XeGfx itself was dropped" "$rc $(state "$R")" "1 $b"
fresh build/xeintelfb-pkg/install.sh; rm "$R/pkg/tools/SHA256SUMS"; b=$(state "$R"); rc=$(run A=1); check "a package without checksums is refused" "$rc $(state "$R")" "1 $b"
fi
fresh tools/install.sh; chmod 000 "$R/built/XeGfxAGDC.kext/Contents/MacOS/XeGfxAGDC"; b=$(state "$R"); rc=$(run A=1); check "a copy that stops halfway leaves nothing behind" "$rc $(state "$R")" "1 $b"
[ $bad = 0 ] && echo "ALL INSTALLER TESTS PASSED"
exit $bad

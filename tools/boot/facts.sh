#!/bin/bash
# facts.sh [folder]: how this Mac starts its graphics and what it trusts. Reads only. One text file per question, no serial numbers, no user names.
# Written to compare a Mac with Apple's own graphics drivers with a machine whose drivers come from this repository.
O=${1:-out/boot}; mkdir -p "$O"; cd "$O" || exit 1
S=; sudo -n true 2> /dev/null && S="sudo -n"
say() { echo; echo "## $*"; }
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }
G='IOGraphicsFamily|IOAcceleratorFamily|IOGPUFamily|IOSurface|AppleGraphics|Paravirt|IntelICL|IntelKBL|IntelCFL|IntelTGL|AMDRadeon|AMDSupport|VMware|IONDRV|AppleMobileDispH|XeGfx|NMTrust|Lilu|WhateverGreen'

{ say system; sw_vers; uname -v; sysctl hw.model machdep.cpu.brand_string kern.hv_vmm_present kern.bootargs 2> /dev/null
  echo "booted: $(sysctl -n kern.boottime | sed -E 's/.*\} //')"; echo "now: $(date)"
  csrutil status; csrutil authenticated-root status; $S nvram csr-active-config boot-args 2>&1
  say collections; ls -la /System/Library/KernelCollections /Library/KernelCollections 2>&1 | sed -E 's/^(.{10}).* ([0-9]+) ([A-Z][a-z]{2} .*)$/\1 \2 \3/'; } > system.txt 2>&1

{ for c in boot system auxiliary; do say "loaded from the $c collection: $(kmutil showloaded --collection $c 2> /dev/null | grep -c '^ *[0-9]')"
    kmutil showloaded --collection $c 2> /dev/null | grep -E "$G" | awk '{print $1, $2, $6, $7}'; done
  say "all, in the order of loading (index, references, name, version): graphics only"; kmutil showloaded 2> /dev/null | grep -E "$G" | awk '{print $1, $2, $6, $7}'; } > loaded.txt 2>&1

{ for d in /System/Library/Extensions /Library/Extensions; do for k in "$d"/*; do n=${k##*/}; [[ $n =~ $G ]] || continue; p="$k/Contents/Info.plist"; [ -f "$p" ] || continue
    plutil -convert json -o - "$p" 2> /dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin); out = [sys.argv[1]]
for k in ("CFBundleIdentifier", "CFBundleVersion", "OSBundleRequired", "AuxiliaryKernelExtension"):
    if k in d: out.append(f"{k}={d[k]}")
out.append("libraries=" + ",".join(sorted(d.get("OSBundleLibraries", {}))))
print(" | ".join(out))
for n, p in d.get("IOKitPersonalities", {}).items():
    print("   ", n, {k: (v if len(str(v)) < 90 else str(v)[:90] + "...") for k, v in p.items() if k in ("IOClass", "IOProviderClass", "IOMatchCategory", "IOPCIPrimaryMatch", "IOPCIMatch", "IONameMatch", "IOProbeScore", "MetalPluginName", "MetalPluginClassName", "IOGVABGRAEnc", "IOVARendererID", "IOKitDebug", "IOResourceMatch", "IOGLBundleName")})
' "$n"; done; done; } > plists.txt 2>&1

{ say accelerators; ioreg -rc IOAccelerator -d 1 -l -w 0 | grep -E '^\+|^ *\+-o|"(IOClass|CFBundleIdentifier|IOMatchCategory|MetalPluginName|MetalPluginClassName|IOSourceVersion|IOProviderClass|IOGLBundleName|IOGVACodec|IOProbeScore|model)"' | cut -c1-200
  say framebuffers; ioreg -rc IOFramebuffer -d 1 -l -w 0 | grep -E '\+-o|"(IOClass|CFBundleIdentifier|IOFBDependentID|IOProviderClass)"' | cut -c1-200
  say displays; lim 60 system_profiler SPDisplaysDataType 2> /dev/null | grep -vE 'Serial|UUID'
  say "who matched, from the registry"; ioreg -l -w 0 -p IOService | grep -oE '"CFBundleIdentifier" = "[^"]*(Graphics|GPU|Accel|Paravirt|Display|VMware|XeGfx)[^"]*"' | sort | uniq -c; } > registry.txt 2>&1

{ W=/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer; say "WindowServer"; codesign -dvvv "$W" 2>&1 | grep -E 'Identifier|flags|Platform|Authority|TeamId|CDHash='; codesign -d --entitlements - --xml "$W" 2> /dev/null | plutil -convert json -o - - 2> /dev/null | tr ',' '\n' | grep -iE 'library|validation|unsigned|platform|rootless|amfi' | head
  for b in $(ioreg -rc IOAccelerator -d 1 -l -w 0 | sed -n 's/.*"MetalPluginName" = "\(.*\)".*/\1/p' | sort -u); do for d in /System/Library/Extensions /Library/GPUBundles /Library/Extensions; do [ -d "$d/$b.bundle" ] || continue
    say "Metal plug-in $d/$b.bundle"; ls -la "$d/$b.bundle/Contents/MacOS" 2>&1 | awk '{print $1, $5, $9}'; codesign -dvvv "$d/$b.bundle" 2>&1 | grep -E 'Identifier|flags|Platform|Authority|TeamId|CDHash=|Signature'; $S xattr "$d/$b.bundle" 2>&1 | head -3; done; done
  say "Metal plug-ins on disk"; ls -d /System/Library/Extensions/*MTLDriver*.bundle /System/Library/Extensions/*Metal*.bundle /Library/GPUBundles/* 2> /dev/null
  say "what WindowServer has mapped of them"; $S lsof -p "$(pgrep -x WindowServer | head -1)" 2> /dev/null | grep -E 'Extensions|GPUBundles' | awk '{print $4, $NF}' | head -12
  say "trust"; ls -la /System/Library/Security/OSLaunchPolicyData /usr/standalone/firmware/FUD 2>&1 | head -5; sysctl security.mac.amfi 2> /dev/null; sysctl vm.cs_library_validation vm.cs_system_enforcement vm.cs_process_enforcement 2> /dev/null
  $S spctl kext-consent status 2>&1; spctl --status 2>&1; kmutil dumpstate 2> /dev/null | head -40; } > trust.txt 2>&1

B=$(sysctl -n kern.boottime | sed -E 's/.*sec = ([0-9]+),.*/\1/'); T0=$(date -r "$B" '+%Y-%m-%d %H:%M:%S'); T1=$(date -r $((B + 90)) '+%Y-%m-%d %H:%M:%S')
{ say "kernel log of the first 90 s after $T0: collections, graphics, the first use by WindowServer"
  $S perl -e 'alarm 200; exec @ARGV' log show --style compact --start "$T0" --end "$T1" --info --debug --predicate 'process == "kernelmanagerd" OR (process == "kernel" AND (eventMessage CONTAINS[c] "collection" OR eventMessage CONTAINS[c] "kext" OR eventMessage CONTAINS[c] "IOAccel" OR eventMessage CONTAINS[c] "framebuffer" OR eventMessage CONTAINS[c] "Paravirt" OR eventMessage CONTAINS[c] "GPU" OR eventMessage CONTAINS[c] "AMFI" OR eventMessage CONTAINS[c] "trust")) OR (process == "WindowServer" AND (eventMessage CONTAINS[c] "metal" OR eventMessage CONTAINS[c] "display" OR eventMessage CONTAINS[c] "launch")) OR (process == "launchd" AND eventMessage CONTAINS[c] "WindowServer")' 2>&1 | cut -c1-260 | head -900
} > log.txt 2>&1
{ say "start times"; ps -Ao lstart,comm | grep -E 'launchd$|kernelmanagerd|WindowServer|loginwindow$|amfid|syspolicyd' | head; } > times.txt 2>&1
wc -l *.txt

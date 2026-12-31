#!/bin/bash
# run.sh <webkit|chrome> <shard> <shards> <ms per spec file> [regular expression]: the part of the WebGPU conformance suite (gpuweb.github.io/cts) that
# exercises the GPU driver, in WKWebView or in headless Chrome. Opens no window. OUT=<folder> takes one line per case. HOLD=<file>: stops when it exists.
set -u; E=$1 S=$2 N=$3 MS=$4 RE=${5:-.}; cd "$(dirname "$0")" || exit 1; O=${OUT:-$PWD/../../out/webgpu}; mkdir -p "$O"; L=$O/$E-$S.txt; : > "$L"
# Safari updates carry their own WebKit beside the one of the system: take the newer of the two, as Safari itself does
clang -fobjc-arc -O1 -w host.m -framework WebKit -framework AppKit -Wl,-dyld_env,DYLD_VERSIONED_FRAMEWORK_PATH=/System/Cryptexes/App/System/Library/StagedFrameworks/Safari -o "$O/host-$E-$S" || exit 1
go() { case $E in webkit) "$O/host-$E-$S" "$1" https://gpuweb.github.io/cts/ "$2" "$3";; *) python3 -I chrome.py "$1" "$2" "$3";; esac; }
go probe.html 60 "" > "$O/$E-probe.txt"; grep -E '^(info|ERROR|TIMEOUT)' "$O/$E-probe.txt" | cut -c1-200
grep -E "$RE" specs.txt | awk -v n="$N" -v s="$S" 'NR % n == s' > "$O/list-$E-$S"
while read -r q; do [ ! -e "${HOLD:-/nonexistent}" ] || { echo "stopped: $HOLD"; exit 5; }; go cts.html $((MS / 1000 + 50)) "$MS $q" >> "$L" < /dev/null; r=$?; [ $r = 0 ] || echo "END $q $r" >> "$L"; done < "$O/list-$E-$S"
echo "$E $S: $(grep -c '^SPEC' "$L") spec files, $(grep -c '^P ' "$L") pass, $(grep -c '^F ' "$L") fail, $(grep -c '^W ' "$L") warn, $(grep -c '^S ' "$L") skip, $(grep -c '^END' "$L") ended early"

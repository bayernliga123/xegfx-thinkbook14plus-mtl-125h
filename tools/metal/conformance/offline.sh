#!/bin/bash
# offline.sh <sources> <out> <compiler flags>...: compiles every shader that run.sh kept (MSL_RECORD) with Xcode's Metal compiler, the way
# applications ship theirs. The compiler that programs use at run time is another one and writes other AIR.
S=$1; export O=$2; shift 2; export X="$*"; mkdir -p "$O"
one() { k=$(basename "$1" .metal); f=(); while IFS= read -r l || [ -n "$l" ]; do [ -n "$l" ] && f+=("$l"); done < "${1%.metal}.flags"
  xcrun -sdk macosx metal "${f[@]}" $X -w -o "$O/$k.metallib" "$1" 2> "$O/$k.err" && rm -f "$O/$k.err"; }
export -f one; ls "$S"/*.metal | xargs -P "$(sysctl -n hw.ncpu)" -I{} bash -c 'one {}'
echo "$X: $(ls "$O" | grep -c metallib) of $(ls "$S"/*.metal | wc -l | tr -d ' ') compiled"; cat "$O"/*.err 2> /dev/null | grep -oE 'error: .*' | sort | uniq -c | sort -rn | head -8 | cut -c1-160

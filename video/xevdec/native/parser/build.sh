#!/bin/sh
# XEV: builds libxevparser.a.  usage: build.sh <outdir>
# Extra compiler flags (sanitizers) come from XEV_CXXFLAGS.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 <outdir>" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1/obj"
out=$(cd "$1" && pwd)
vk=${VULKAN_HEADERS:-$HOME/src/xe-userland/Vulkan-Headers/include}
flags="-std=c++17 -O2 -Wall -Werror -fvisibility=hidden -DNDEBUG -march=x86-64-v3 -mmacosx-version-min=15.0 \
-Wno-unused-private-field -I$here/include -I$here/include/vkvideo_parser -I$here/include/NvVideoParser -I$here/src -isystem $vk ${XEV_CXXFLAGS:-}"
ls "$here"/src/*.cpp | xargs -P "$(sysctl -n hw.ncpu)" -I{} sh -c \
    'clang++ '"$flags"' -c "$1" -o "'"$out"'/obj/$(basename "$1" .cpp).o"' sh {}
rm -f "$out/libxevparser.a"
ar -rcs "$out/libxevparser.a" "$out"/obj/*.o

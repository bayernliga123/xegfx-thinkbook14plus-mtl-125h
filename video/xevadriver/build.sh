#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bundle=build/GPUBundles/XeVADriver.bundle
bin=$bundle/Contents/MacOS/XeVADriver
mkdir -p "${bin%/*}"
export TMPDIR="$PWD/build" CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
cp Info.plist "$bundle/Contents/"
clang -arch x86_64 -mmacosx-version-min=26.0 -Wall -Wextra -Werror -O2 -fobjc-arc \
    -dynamiclib -install_name @rpath/XeVADriver.bundle/Contents/MacOS/XeVADriver \
    -Wl,-exported_symbol,_AVD_CreateAVDAccelerator,-exported_symbol,_AVD_DestroyAVDAccelerator \
    -framework Foundation -framework VideoToolbox XeVADriver.m -o "$bin"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
[[ $(nm -gjU "$bin") == $'_AVD_CreateAVDAccelerator\n_AVD_DestroyAVDAccelerator' ]]
if LC_ALL=C grep -aFq '/Users/' "$bin"; then
    echo "User path found in driver" >&2
    exit 1
fi

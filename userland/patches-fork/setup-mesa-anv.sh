#!/bin/bash
# Mesa ANV + Intel noop drm-shim for x86_64 macOS, no LLVM in the target (mesa_clc/vtn_bindgen2 come from build_host_clc.sh)
set -euo pipefail
. "${REPO:-$HOME/src/WTLIntelGfx}/userland/scripts/env.sh"
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
MIN=15.0
export PATH=$X/host/bin:$PATH
export PKG_CONFIG_LIBDIR=$X/prefix/lib/pkgconfig:$X/sdk-pc
mkdir -p "$X/sdk-pc"   # two small files the setup reads: no cmake or LLVM in the target, and expat from the macOS SDK
[ -f "$X/native-target.ini" ] || printf "[binaries]\ncmake = 'false'\nllvm-config = 'false'\n" > "$X/native-target.ini"
[ -f "$X/sdk-pc/expat.pc" ] || printf 'Name: expat\nDescription: expat from the macOS SDK\nVersion: 2.7.1\nLibs: -lexpat\nCflags:\n' > "$X/sdk-pc/expat.pc"
meson setup build source --native-file $X/native-target.ini --prefix=$X/prefix --libdir=lib \
  -Dbuildtype=release -Db_ndebug=true \
  -Dc_args="['-mmacosx-version-min=$MIN','-O3','-march=x86-64-v3']" \
  -Dcpp_args="['-mmacosx-version-min=$MIN','-O3','-march=x86-64-v3']" \
  -Dobjc_args="['-mmacosx-version-min=$MIN','-O3','-march=x86-64-v3']" \
  -Dc_link_args="['-mmacosx-version-min=$MIN','-Wl,-twolevel_namespace','-Wl,-dead_strip']" \
  -Dcpp_link_args="['-mmacosx-version-min=$MIN','-Wl,-twolevel_namespace','-Wl,-dead_strip']" \
  -Dvulkan-drivers=intel -Dgallium-drivers= -Dplatforms= -Dtools=drm-shim -Dllvm=disabled \
  -Dmesa-clc=system -Dprecomp-compiler=auto \
  -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dglx=disabled -Dglvnd=disabled -Dgbm=disabled \
  -Dvulkan-layers= -Dbuild-tests=false -Dexpat=enabled -Dzstd=disabled -Dlibunwind=disabled -Dlmsensors=disabled \
  -Dvalgrind=disabled -Dxlib-lease=disabled -Dxmlconfig=disabled -Dgallium-rusticl=false -Dvideo-codecs=all_free,h264dec,h264enc,h265dec,h265enc,av1dec,av1enc,vp9dec ${EXTRA_MESON:-}

#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d out/port.XXXXXX)
trap 'rm -rf "$T"' EXIT
export TMPDIR="$PWD/$T"
nice -n 15 clang++ -std=c++17 -O1 -Wall -Werror -fsanitize=address,undefined -fno-sanitize-recover=all \
    -Ikexts/XeGfxIntelFB tools/test_hdmi_port.cpp -o "$T/test"
"$T/test"

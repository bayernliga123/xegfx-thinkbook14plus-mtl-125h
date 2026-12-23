#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$(mktemp "${TMPDIR:-/tmp}/test_intelfb_hdcp.XXXXXX")
trap 'rm -f "$bin"' EXIT
for san in address,undefined thread; do
    echo "Testing intelfb_hdcp with $san"
    "${CXX:-clang++}" -std=c++17 -O1 -Wall -Wextra -Werror -pthread \
        -fsanitize="$san" -fno-sanitize-recover=all -fno-omit-frame-pointer \
        tools/test_intelfb_hdcp.cpp -o "$bin"
    TSAN_OPTIONS=halt_on_error=1 "$bin" --fuzz 5000
done

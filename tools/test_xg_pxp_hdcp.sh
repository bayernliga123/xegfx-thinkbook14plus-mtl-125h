#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$(mktemp "${TMPDIR:-/tmp}/test_xg_pxp_hdcp.XXXXXX")
trap 'rm -f "$bin"' EXIT
for san in address,undefined thread; do
    echo "Testing xg_pxp_hdcp with $san"
    "${CC:-clang}" -std=c11 -O1 -Wall -Wextra -Werror -pthread \
        -fsanitize="$san" -fno-sanitize-recover=all -fno-omit-frame-pointer \
        tools/test_xg_pxp_hdcp.c -o "$bin"
    TSAN_OPTIONS=halt_on_error=1 "$bin" --fuzz 5000
done

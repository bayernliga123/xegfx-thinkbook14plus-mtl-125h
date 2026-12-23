#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$(mktemp "${TMPDIR:-/tmp}/test_xg_mei.XXXXXX")
trap 'rm -f "$bin"' EXIT
for san in address,undefined thread; do
    echo "Testing with $san"
    clang -std=c11 -O1 -Wall -Wextra -Werror -DXG_MEI_HOST_TEST -Ishim/include \
        -pthread -fsanitize="$san" -fno-sanitize-recover=all -fno-omit-frame-pointer \
        shim/src/fbsd/xg_mei_core.c tools/test_xg_mei.c -o "$bin"
    TSAN_OPTIONS=halt_on_error=1 "$bin"
done

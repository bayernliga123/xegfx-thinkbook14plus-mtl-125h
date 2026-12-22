#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="${TMPDIR:-/tmp}/xg_r57_pm_userptr_$$"
mkdir -p "$T"
trap 'rm -rf "$T"' EXIT

xcrun clang -O2 -Wall -Wextra -Werror -fsanitize=address,undefined -pthread \
  -I "$ROOT/shim/include" \
  "$ROOT/tools/test_xg_r57_pm_userptr.c" \
  -o "$T/test_xg_r57_pm_userptr"

"$T/test_xg_r57_pm_userptr" "$ROOT"

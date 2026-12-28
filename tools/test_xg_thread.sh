#!/bin/bash
# Thread shadows and callouts of the shim, run in user space: a reused thread never sees the dead thread's task, a shim
# worker's shadow is never handed on, and a stopped callout no longer runs. Fails 13 checks on the code before the r97 fixes.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; D="$ROOT/tools/xg_thread_test"
bin=$(mktemp "${TMPDIR:-/tmp}/test_xg_thread.XXXXXX"); trap 'rm -f "$bin"' EXIT
xcrun clang -O1 -g -Wall -Wextra -Werror -Wno-unused-parameter -fsanitize=address,undefined -fno-sanitize-recover=all \
  -I "$D/stubs" -I "$ROOT/shim/include" -pthread \
  "$D/test_shim.c" "$ROOT/shim/src/fbsd/xg_kern.c" "$ROOT/shim/src/fbsd/xg_task.c" -o "$bin"
"$bin"

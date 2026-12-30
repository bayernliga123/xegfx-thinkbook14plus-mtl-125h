#!/bin/bash
# Compile the probe decisions from the overlay without loading a driver.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p out
export TMPDIR="$PWD/out"
awk '/^(xg_tunable|xg_env_find|xg_env_lookup|getenv_int)\(/ {print prev; emit=1} emit; /^}/ {emit=0} {prev=$0}' \
  shim/src/fbsd/xg_kern.c > out/media_env.inc
sed -n '/^void xg_gt_finish_defaults(/,/^}/p; /^static void remove_media_engines(/,/^}/p; /^int intel_gt_init(/,/^}/p; /^static bool xegfx_no_media(/,/^}/p' \
  xkpi/src/i915/intel_gt.c > out/media_gt.inc
xcrun clang -Wall -Wextra -Werror -fsanitize=address,undefined -I out \
  tools/test_xg_media_gt.c -o out/test_xg_media_gt
out/test_xg_media_gt

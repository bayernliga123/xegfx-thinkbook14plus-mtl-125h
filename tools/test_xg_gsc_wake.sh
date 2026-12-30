#!/bin/bash
# Compile the wake-up decisions from the overlay without loading a driver.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d "${TMPDIR:-/tmp}/xg_gsc_wake.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^xg_i915_pm_resume(/,/^}/{s/^xg_i915_pm_resume/int &/;p;}' xkpi/src/i915/xg_i915_exec.c > "$T/gsc_wake.inc"
xcrun clang -Wall -Wextra -Werror -fsanitize=address,undefined -I "$T" tools/test_xg_gsc_wake.c -o "$T/t"
"$T/t"

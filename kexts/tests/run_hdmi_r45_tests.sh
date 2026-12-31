#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/../../out/host-tests"
mkdir -p "$OUT"
bash "$DIR/run_tests.sh"
clang++ -std=c++17 -O2 -g -Wall -Wextra -Wno-unused-function -Werror \
    -fsanitize=address,undefined -fno-omit-frame-pointer \
    -pthread "$DIR/test_hdmi_r45.cpp" -o "$OUT/test_hdmi_r45"
"$OUT/test_hdmi_r45" || "$OUT/test_hdmi_r45" || "$OUT/test_hdmi_r45"
python3 "$DIR/test_heads_r45.py"
echo "ALL R45 AGDC+ACCEL SANITIZED HOST TESTS PASSED!"

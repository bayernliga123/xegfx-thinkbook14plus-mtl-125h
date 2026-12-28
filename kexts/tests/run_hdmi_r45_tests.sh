#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
bash "$DIR/run_tests.sh"
clang++ -std=c++17 -O2 -g -Wall -Wextra -Wno-unused-function -Werror \
    -fsanitize=address,undefined -fno-omit-frame-pointer \
    -pthread "$DIR/test_hdmi_r45.cpp" -o "$DIR/test_hdmi_r45"
"$DIR/test_hdmi_r45"
python3 "$DIR/test_heads_r45.py"
echo "ALL R45 AGDC+ACCEL SANITIZED HOST TESTS PASSED!"

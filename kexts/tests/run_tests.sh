#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/../../out/host-tests"
mkdir -p "$OUT"
clang -std=c11 -O2 -g -Wall -Wextra -Wno-unused-function -Werror \
    -fsanitize=address,undefined -fno-omit-frame-pointer \
    "$DIR/test_xeflip_opt.c" -o "$OUT/test_xeflip_opt_c"
"$OUT/test_xeflip_opt_c"

clang++ -std=c++17 -O2 -g -Wall -Wextra -Wno-unused-function -Werror \
    -x c++ -fsanitize=address,undefined -fno-omit-frame-pointer \
    "$DIR/test_xeflip_opt.c" -o "$OUT/test_xeflip_opt_cxx"
"$OUT/test_xeflip_opt_cxx"

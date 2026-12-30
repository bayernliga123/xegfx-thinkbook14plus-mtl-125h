#!/bin/bash
# The register record written at the first GPU hang (shim/include/xg_error_log.h): line lengths and the size limit.
set -eu
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
clang -Wall -Werror -fsanitize=address,undefined -Ishim/include tools/test_xg_error_log.c -o "$T/t"
"$T/t"

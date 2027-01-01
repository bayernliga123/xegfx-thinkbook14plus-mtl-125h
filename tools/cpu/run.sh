#!/bin/bash
# run.sh: what a first touch of memory, a system call and plain JavaScript array work cost on this Mac. Prints a short text.
cd "$(dirname "$0")" || exit 1; T=$(mktemp -d); clang -O2 -w -o "$T/touch_cost" touch_cost.c || exit 1
echo "$(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion), virtual machine: $(sysctl -n kern.hv_vmm_present 2> /dev/null)"
for _ in 1 2 3; do "$T/touch_cost"; done; command -v node > /dev/null && node arrays.js; rm -r "$T"

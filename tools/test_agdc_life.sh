#!/bin/bash
# XeGfxAGDC: what may still run or be held when the kext is stopped and unloaded, and the class size check. Host only.
set -euo pipefail
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for h in IOKit/IOService.h IOKit/IOLib.h IOKit/IOUserClient.h IOKit/IORegistryEntry.h IOKit/IODeviceTreeSupport.h pexpert/pexpert.h sys/sysctl.h sys/kauth.h \
         kern/thread_call.h kern/clock.h libkern/OSAtomic.h libkern/version.h; do mkdir -p "$T/$(dirname "$h")"; echo '#include "mock_agdc.h"' > "$T/$h"; done
clang++ -std=c++17 -O1 -g -w -DNMX_XEGFX -I"$T" -Itools/agdc_mock -Ikexts/XeGfxAGDC tools/test_agdc_life.cpp -o "$T/t"
"$T/t"

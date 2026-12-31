#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
mkdir -p out
work=$(mktemp -d "$PWD/out/timing.XXXXXX")
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work"
sed -n '/^    bool showSlot(/,/^    }/p; /^    bool beginModeSwitchDrain(/,/^    }/p; /^    void cancelModeSwitch(/,/^    }/p' kexts/XeGfxIntelFB/HdmiFramebuffer.hpp > "$work"/drain.inc
sed -n '/^bool XeGfxHDMIFramebuffer::switchHdr(/,/^}/p' kexts/XeGfxIntelFB/HdmiHdrSwitch.hpp > "$work"/switch.inc
sed -n '/^static uint32_t xifbMeasureHz()/,/^}/p; /^    unsigned cursorWaitMs(/,/^    }/p; /^    bool waitFrameChecked()/,/^    }/p; /^    bool curWaitDisabledQuiesced()/,/^    }/p' kexts/XeGfxIntelFB/intelfb.cpp > "$work"/cursor.inc
sed -n '/const int act = XifbVbl::planFineStep/p' kexts/XeGfxIntelFB/intelfb.cpp > "$work"/panel-poll.inc
sed -n '/const int targetMhz = xf_autogt_on_flip_ex/,/battMaxMhz);/p' kexts/XeGfxAccel/accel/xeflip_glue.inc > "$work"/gt.inc
sed -n '/if (line >= fVblVVis)/,/IODelay(/ { /if (line >= fVblVVis)/!p; }' kexts/XeGfxIntelFB/HdmiFramebuffer.hpp > "$work"/hdmi-poll.inc
sed -n '/const xf_u32 vh = .*XF_PLANE_SIZE/,/const int action = xf_latch_pause_plan_ex/p' kexts/XeGfxAccel/accel/xeflip_glue.inc > "$work"/latch.inc
failed=0
for test in kexts/tests/timing/*.cpp; do
    exe="$work/$(basename "$test" .cpp)"
    clang++ -std=c++17 -O1 -fsanitize=address,undefined -fno-sanitize-recover=all \
        -Ikexts/XeGfxIntelFB -Ikexts/XeGfxAccel/accel -I"$work" "$@" "$test" -o "$exe"
    if "$exe"; then echo "PASS $test"; else echo "FAIL $test"; failed=1; fi
done
exit "$failed"

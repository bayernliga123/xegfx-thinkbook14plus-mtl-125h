#!/bin/bash
# desktop-on.sh -- this boot only: hand the desktop to the Intel GPU. Every switch below is a runtime write that a
# restart undoes, so a black or frozen screen is fixed by holding the power button.
#   1. XeGfx stages 1-7 (XgFbMove first), unless they already ran   -> XeGfxAccel attached
#   2. sysctl debug.xegfx_agdc=1   our AppleGraphicsDeviceControl on the iGPU (IOPresentment's display pipe)
#   3. sysctl debug.nvaccelfb=1     register the boot framebuffer (IONDRVFramebuffer) with the accelerator; arms it
#   4. sysctl debug.nvaccelfb=3     open the scanout-backed display pipe and deliver the mode change
#  4b. sysctl debug.nvaccel_iop=1   accept WindowServer's frames (display-pipe transactions); IOP=0 skips it
#   5. checks; only if they pass: restart WindowServer cleanly via launchd kickstart -k
set -uo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 2; }
R="$HERE/reports/on-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$R"
ls -dt "$HERE/reports"/on-* 2>/dev/null | tail -n +21 | while IFS= read -r oldr; do [ -n "$oldr" ] && rm -rf "$oldr"; done
trap '' HUP   # started from Terminal: the restart of WindowServer ends Terminal, the rest of this script and tee must live on
exec > >(tee "$R/desktop-on.log") 2>&1
# Debug door: DEBUG=1, or the file /Library/XeGfx/desktop/debug for the start at boot. Every command goes into the log, the stages write
# all their reports, the kernel's messages are saved after each step, and WindowServer ends at launchd's pace (no SIGKILL from here).
[ ! -e /Library/XeGfx/desktop/debug ] || DEBUG=${DEBUG:-1}
if [ "${DEBUG:-0}" = 1 ]; then FULL_KLOG=${FULL_KLOG:-1}; FEW_REPORTS=${FEW_REPORTS:-0}; PS4='+ ${SECONDS}s '; set -x; fi
die() { echo "desktop-on: $*"; echo "Nothing was restarted; the desktop is as it was. Reports: $R"; sync; exit 1; }
klog() { log show --last "${1:-2m}" --style compact --predicate 'process == "kernel" AND (eventMessage CONTAINS[c] "nvaccel" OR eventMessage CONTAINS[c] "agdc" OR eventMessage CONTAINS[c] "nmx" OR eventMessage CONTAINS[c] "framebuffer")' 2>/dev/null; }
[ -f /Library/XeGfx/desktop/backup.txt ] && [ -d /Library/GPUBundles/NVMTLDriver.bundle ] || die "phase 2 is not installed (install-desktop.sh)"
GP=/Library/XeGfx/desktop/gpupass-ok
[ -f "$GP" ] || die "CoreDisplay's shaders have not passed the probe yet: run the stages to 7, then sudo bash $HERE/add-bitcode-reader.sh"
READER=$(sed -n 's/^reader=//p' "$GP")
case "$READER" in
  in-process) [ -f /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib ] \
                || die "$GP says libLLVM, but the system plugin has none: sudo bash $HERE/add-bitcode-reader.sh" ;;
  air-opt)    [ -x /Library/GPUBundles/nvmtl/air-opt ] || die "$GP says air-opt, but /Library/GPUBundles/nvmtl/air-opt is gone"
              echo "reader: air-opt -- WindowServer will start it for every new shader (not tested inside WindowServer yet)" ;;
  *)          die "$GP is from an older add-bitcode-reader.sh: sudo bash $HERE/add-bitcode-reader.sh" ;;
esac

echo "== 1. stages"
if [ "$(sysctl -n debug.xegfx_stage 2>/dev/null)" != 7 ]; then
  FEW_REPORTS=${FEW_REPORTS:-1} /bin/bash /Library/XeGfx/xegfx/run-xegfx-stages.sh 7 || die "the stages did not reach 7"
fi
[ "$(sysctl -n debug.xegfx_stage 2>/dev/null)" = 7 ] || die "debug.xegfx_stage is not 7"
ioreg -r -c NMXAccel -d 1 | grep NMXAccel > /dev/null || die "no NMXAccel service"
kmutil showloaded --list-only 2>/dev/null | grep -F "org.watchthelight.XeGfxAGDC (" > /dev/null || die "XeGfxAGDC is not loaded (restart after install-desktop.sh?)"
echo "headless: $(sysctl -n debug.nmxaccel_headless 2>/dev/null) (0 = the Intel GPU owns the panel, as it should)"
if [ "${XEINTELFB:-1}" = 1 ] && ! ioreg -r -c XeGfxIntelFramebuffer -d 2 | grep -F 'display0' > /dev/null; then
  die "the panel is not on XeGfxIntelFB's framebuffer (nvram xeintelfb-starts = $(nvram xeintelfb-starts 2>/dev/null | cut -f2); 2 or more = its boot guard declined). Reset it with  sudo nvram xeintelfb-starts=%00  and restart"
fi
[ "${XEINTELFB:-1}" = 1 ] && nvram xeintelfb-starts=%00 2>/dev/null

echo "== 2. AGDC up"
sysctl -w debug.xegfx_agdc=1 || die "sysctl debug.xegfx_agdc=1 failed"
for i in 1 2 3 4 5 6 7 8 9 10; do [ "$(sysctl -n debug.xegfx_agdc)" = 1 ] && break; sleep 0.5; done
[ "$(sysctl -n debug.xegfx_agdc)" = 1 ] || { klog 2m > "$R/kernel-agdc.txt"; grep -i "agdc" "$R/kernel-agdc.txt" | tail -6
  die "AGDC did not come up: debug.xegfx_agdc = $(sysctl -n debug.xegfx_agdc) (<0 = failed step; kernel log in $R/kernel-agdc.txt)"; }

echo "== 2b. AGDC link answers (K5)"
if [ "${K5:-1}" = 1 ]; then
  ioreg -r -c XeGfxIntelFramebuffer -l -d 1 | grep -F '"NVRMTiming"' > /dev/null \
    || echo "note: GFX0's framebuffer has no NVRMTiming (XeGfxIntelFB older than 0.9.3): AGDC will describe a 2560x1600 panel"
  sysctl -w debug.xegfx_agdc_k5=1 || die "sysctl debug.xegfx_agdc_k5=1 failed"
else
  echo "K5=0: left at $(sysctl -n debug.xegfx_agdc_k5)"
fi

echo "== 3. register the boot framebuffer"
sysctl -w debug.nvaccelfb=1 || die "sysctl debug.nvaccelfb=1 failed"
sleep 0.2
if [ "${FULL_KLOG:-0}" = 1 ]; then
  klog 1m > "$R/kernel-after-fb1.txt"
  grep -E "registerFramebuffer|framebuffer count|found_framebuffer|boot framebuffer|armed|-> pipe" "$R/kernel-after-fb1.txt" | tail -8
fi

echo "== 4. scanout pipe"
sysctl -w debug.nvaccelfb=3 || die "sysctl debug.nvaccelfb=3 failed"
sleep 0.2
if [ "${FULL_KLOG:-0}" = 1 ]; then
  klog 1m > "$R/kernel-after-fb3.txt"
  grep -E "scanout|display pipe|mode change|level 3|armed|-> pipe" "$R/kernel-after-fb3.txt" | tail -6
fi
[ "$(sysctl -n debug.nvaccelfb)" = 1 ] || { klog 1m > "$R/kernel-after-fb3.txt"; die "the accelerator is not armed (debug.nvaccelfb = $(sysctl -n debug.nvaccelfb)): no framebuffer got a display pipe; see $R/kernel-after-fb*.txt"; }

echo "== 4a. WindowServer completion marks"
if [ "${WSMARK:-1}" = 1 ]; then
  sysctl -w debug.nvaccel_surface_gpu_on=1 2>/dev/null || echo "no debug.nvaccel_surface_gpu_on (XeGfxAccel before 0.9.4)"
else
  sysctl -w debug.nvaccel_surface_gpu_on=0 2>/dev/null || true
  echo "WSMARK=0: off (WindowServer waits for each composite itself, ~30 frames/s)"
fi
echo "== 4b. frame transactions"
if [ "${IOP:-1}" = 1 ]; then
  sysctl -w debug.nvaccel_iop=1 || die "sysctl debug.nvaccel_iop=1 failed"
  [ "$(sysctl -n debug.nvaccel_iop)" = 1 ] || die "debug.nvaccel_iop did not stay 1"
else
  echo "IOP=0: left at $(sysctl -n debug.nvaccel_iop) (frames will be refused)"
fi

{ sysctl debug.nvaccelfb debug.nvaccel_iop debug.xegfx_agdc debug.xegfx_agdc_k5 debug.nmxaccel_headless debug.xegfx_stage 2>&1
  ioreg -l -w0 -r -c NMXAccel; ioreg -l -w0 -r -c IONDRVFramebuffer; } > "$R/state-before-restart.txt" 2>&1
[ "${FULL_KLOG:-0}" = 1 ] && klog 2m > "$R/kernel-10m.txt"
sync

old=$(pgrep -x WindowServer | head -1); lw=$(pgrep -x loginwindow | head -1)
echo
echo "All switches set. Restarting WindowServer via launchd kickstart -k..."
# WindowServer goes on working after launchd's SIGTERM, and launchd sends SIGKILL only 5 s later (measured in six starts). So the
# SIGKILL comes from here: the same end, 5 s sooner. launchd then starts the new one as part of the same kickstart.
launchctl kickstart -k system/com.apple.WindowServer & k=$!
[ "${DEBUG:-0}" = 1 ] || { sleep 0.2; [ -z "$old" ] || kill -9 "$old" 2>/dev/null; }
wait "$k" || [ "$(pgrep -x WindowServer | head -1)" != "$old" ] || killall WindowServer
for _w in $(seq 1 50); do
  cur=$(pgrep -x WindowServer | head -1)
  [ -n "$cur" ] && [ "$cur" != "$old" ] && break
  sleep 0.1
done

# A slow start gets 15 s more (launchd may wait 10 s), so that the guard does not count it.
for _w in $(seq 1 150); do [ -n "$cur" ] && break; sleep 0.1; cur=$(pgrep -x WindowServer | head -1); done

# Arm crash-loop guard AFTER the intentional kickstart so the handover restart itself never consumes starts=1.
G="$R/guard.log"
cat > "$R/guard.sh" <<'EOF'
#!/bin/bash
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
trap '' HUP
# launchd counts every start; a WindowServer that dies after half a second is missed by looking once a second
# (2026-12-27: four starts, one seen, no rescue)
runs() { launchctl print system/com.apple.WindowServer 2>/dev/null | awk '$1 == "runs" && $2 == "=" {print $3; exit}'; }
G=$1; last=$(pgrep -x WindowServer | head -1); seen=$(runs); starts=0; loop=0
echo "$(date +%T) guard up, WindowServer pid $last" >> "$G"
echo "time validate perform complete iop_ok iop_ok_h4 iop_fail iop_empty flips k5_link k5_caps k5_why" > "$(dirname "$G")/counters.log"
C="$(dirname "$G")/counters.log"
for i in $(seq 1 600); do
  [ $((i % 5)) = 1 ] && { printf '%s ' "$(date +%T)"; sysctl -n debug.nvaccel_pipe_validate debug.nvaccel_pipe_perform debug.nvaccel_pipe_complete \
    debug.nvaccel_iop_ok debug.nvaccel_iop_ok_h4 debug.nvaccel_iop_fail debug.nvaccel_iop_empty debug.nvaccel_iop_flips debug.xegfx_agdc_k5_link debug.xegfx_agdc_k5_caps debug.xegfx_agdc_k5_why 2>/dev/null | tr '\n' ' '; echo; } >> "$C"
  sleep 1; now=$(pgrep -x WindowServer | head -1)
  r=$(runs)
  if [ -n "$seen" ] && [ -n "$r" ]; then
    while [ "$seen" -lt "$r" ]; do seen=$((seen + 1)); starts=$((starts + 1)); echo "$(date +%T) WindowServer start #$starts (pid ${now:-gone})" >> "$G"; done
  elif [ -n "$now" ] && [ "$now" != "$last" ]; then starts=$((starts + 1)); echo "$(date +%T) WindowServer start #$starts (pid $now)" >> "$G"; fi
  [ -z "$now" ] || last=$now
  # two more starts in the first 45 s are a crash loop already (launchd waits 10 s between them)
  # once seen, the loop stays a loop until the switches are off
  if [ $loop = 1 ] || [ $starts -gt 2 ] || { [ $starts -gt 1 ] && [ $i -le 45 ]; }; then
    loop=1
    disarmed=0
    for _try in 1 2 3; do
      fb_err=$(sysctl -w debug.nvaccelfb=0 2>&1 >/dev/null) || echo "$(date +%T) CRASH LOOP try $_try: debug.nvaccelfb=0 failed: $fb_err" >> "$G"
      iop_err=$(sysctl -w debug.nvaccel_iop=0 2>&1 >/dev/null) || echo "$(date +%T) CRASH LOOP try $_try: debug.nvaccel_iop=0 failed: $iop_err" >> "$G"
      fb_val=$(sysctl -n debug.nvaccelfb 2>/dev/null)
      iop_val=$(sysctl -n debug.nvaccel_iop 2>/dev/null)
      io_out=$(ioreg -r -c NMXAccel -d 1 -l 2>/dev/null); io_rc=$?
      if [ "$fb_val" = 0 ] && [ "$iop_val" = 0 ] && [ "$io_rc" = 0 ] && printf '%s\n' "$io_out" | grep -q 'NMXAccel' && ! printf '%s\n' "$io_out" | grep -qE '"(MetalPluginName|IOGLBundleName)"'; then
        disarmed=1; break
      fi
      sleep 0.5
    done
    if [ "$disarmed" = 1 ]; then
      echo "$(date +%T) CRASH LOOP: verified disarmed (debug.nvaccelfb=0 debug.nvaccel_iop=0, MetalPluginName/IOGLBundleName absent); the next WindowServer runs on the software path" >> "$G"; sync; exit 0
    fi
    echo "$(date +%T) CRASH LOOP: DISARM FAILED after 3 tries (debug.nvaccelfb=${fb_val:-?} debug.nvaccel_iop=${iop_val:-?}); keeping guard alive" >> "$G"; sync
  fi
done
echo "$(date +%T) guard done: $starts WindowServer start(s) in 10 minutes" >> "$G"; sync
EOF
/bin/bash "$R/guard.sh" "$G" > /dev/null 2>"$R/guard-err.log" < /dev/null &
disown

# loginwindow quits when WindowServer does, and launchd starts a new one within 0.2 s. On 2026-12-25 it had hung a few
# seconds earlier: no login session followed and the panel stayed black. Record where it hangs, then end it.
# Only after a real restart: with the same WindowServer the same loginwindow is right.
[ -z "$cur" ] || [ "$cur" != "$old" ] || { echo "WindowServer did not restart (pid $old)"; exit 0; }
[ -n "$lw" ] || exit 0
for _w in $(seq 1 50); do kill -0 "$lw" 2>/dev/null || break; sleep 0.1; done
if kill -0 "$lw" 2>/dev/null; then
  echo "loginwindow $lw did not quit with WindowServer: ending it (stacks: $R/loginwindow-stuck.txt)"
  perl -e 'alarm 10; exec @ARGV' sample "$lw" 1 -file "$R/loginwindow-stuck.txt" > /dev/null 2>&1
  kill -9 "$lw" 2>/dev/null
fi
# A starting WindowServer asks launchd for loginwindow. If that request died with the old one, start it once more
# (the guard allows one extra start).
for _w in $(seq 1 50); do new=$(pgrep -x loginwindow | grep -vx "$lw" | head -1); [ -n "$new" ] && break; sleep 0.1; done
now=$(pgrep -x WindowServer | head -1)
if [ -n "$new" ]; then echo "new loginwindow $new"
elif [ -n "$now" ] && [ "$now" != "$cur" ]; then echo "WindowServer restarted by itself ($cur -> $now): left alone"
else echo "no new loginwindow: restarting WindowServer once more"; launchctl kickstart -k system/com.apple.WindowServer; fi
exit 0

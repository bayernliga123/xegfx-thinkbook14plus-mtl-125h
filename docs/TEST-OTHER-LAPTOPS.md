# Test branch `test-0.0.72` for other laptops

This is the r112 source: XeGfx 0.0.72, XeGfxIntelFB 0.9.70, XeGfxAccel 0.9.34 and XeGfxAGDC 0.1.6. Experimental: a stage that hangs ends in a panic on purpose. Have a rescue EFI before you start.

## What ran, and where

One laptop: Lenovo ThinkBook 14+ 2024 (`21LD`), Core Ultra 5 125H, GPU `8086:7D55`. This branch has **NOT run on any other laptop**.

- GT0 only (media GT off), XeGfx 0.0.69 plus this switch, 31 December 2026: all stages, desktop, 115 of 115 GPU test sets, one sleep and wake. Video was decoded by the CPU.
- Both GTs, XeGfx 0.0.72, 31 December 2026: all stages, desktop and a 4K TV. **GT0 only has not run with 0.0.72 yet.**
- HDMI chosen by the firmware's port table, XeGfx 0.0.70 and XeGfxIntelFB 0.9.68: 3840x2160 at 60 Hz, cable unplugged and plugged in again, sleep and wake, cable in place at boot.

## Build

External sources and tools: [README.md](../README.md#building-from-source).

```bash
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
bash build/build_xegfx.sh                        # out/XeGfx.kext
OUTROOT=$PWD/out/k bash build/build_xegfxintelfb.sh
bash tools/run-host-tests.sh                     # no GPU, no sudo
```

## Load and start

Install and trust the kexts as in [README.md](../README.md#runtime-layout-on-the-tested-thinkbook). The install tools here are incomplete: the stage script that `config/desktop-on.sh` calls is not included. When a start goes wrong, run `sudo touch /Library/XeGfx/desktop/debug` (or start the script with `DEBUG=1`): the next start then writes down every command, all reports and the messages of the kernel, and ends WindowServer without SIGKILL. Remove the file afterwards; such a start is slower.
If OpenCore does not load XeGfx, run `sudo kmutil load -b org.watchthelight.XeGfx`. Nothing touches the GPU until you set a stage (see [HOW-IT-WORKS.md](HOW-IT-WORKS.md#load-and-start)).
```bash
sudo sysctl debug.xegfx_wdog=60                  # GT0 only: first run the command under "Switch GT1 off"
sudo sysctl debug.xegfx_stage=2                  # self-test, then reads registers only
sudo sysctl debug.xegfx_stage=7                  # the remaining stages
```

## Switch GT1 (media) off

Do this after the kext is loaded and **before stage 1**. A write to `debug.xegfx_env` replaces the whole string. Since 0.0.71 the driver's defaults stay in force for every name that the new text leaves out, so one name is enough:
```bash
sudo sysctl debug.xegfx_env="compat.linuxkpi.i915_xegfx_no_media=1"
```

Check after stage 4: `ioreg -l -w0 -r -c XeGfxResident | grep XeGfxGt` must show `"media-off"=1`. With GT1 off there is no hardware video.

## HDMI

HDMI is switched on only for GPU `8086:7D55` when the firmware's port table describes an HDMI port on port B that the driver can run. The kernel log line `HDMI on:` or `HDMI off:` gives the reason. The boot argument `xeintelfb_hdmi=0` switches HDMI off. `xeintelfb_hdmi=1` overrides the table check and is untested.

## When it fails

Save these files before the next restart, and the panic report if there is one:
```bash
sysctl -b debug.xegfx_log > xegfx_log.txt
[ "$(sysctl -n debug.xegfx_stage)" -ge 4 ] && sysctl debug.xegfx_vm > xegfx_vm.txt
sysctl -b debug.xegfx_results | xxd > xegfx_results.txt
ioreg -l -w0 -r -c XeGfxResident > xegfx_registry.txt
```

With XeGfx 0.0.76, never read `debug.xegfx_vm` before stage 4 is done, and do not run `sysctl -a` or `sysctl debug` before it. The command would hang until the next restart.

If the GuC firmware stopped, `xegfx_log.txt` has lines that begin with `GuC log state`, `GuC crash` and `GuC H2G`. They are raw data, and there is no public decoder for them. Compare the values between two failed starts.

## The way back

- Stages and `debug.xegfx_env` last until the next restart.
- To remove the kexts, take them out of the place you loaded them from. For OpenCore, boot the rescue EFI. For `XeGfxIntelFB.kext` installed with `build/xeintelfb-pkg/install.sh`, run that script again with `XEINTELFB_MODE=uninstall`.
- If the panel is not taken over after failed starts: `sudo nvram xeintelfb-starts=%00`, then restart.

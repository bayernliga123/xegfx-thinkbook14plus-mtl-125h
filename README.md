# XeGfx 0.0.61 Fork for ThinkBook 14+ 2024 (Core Ultra 5 125H, `8086:7D55`)

[![English](https://img.shields.io/badge/README-English-0969da?style=for-the-badge)](README.md) [![Tiếng Việt](https://img.shields.io/badge/README-Ti%E1%BA%BFng_Vi%E1%BB%87t-d1242f?style=for-the-badge)](README.vi.md)

Source-only personal fork of [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (`v0.0.47`, commit `a3fd73e`) running on a Lenovo ThinkBook 14+ 2024 (`21LD`, Core Ultra 5 125H, Intel Arc Xe-LPG `8086:7D55` rev `08`, 16 GB LPDDR5x) under macOS Tahoe 26.7.3 (`25G342`) with OpenCore 1.0.9, AMFI enabled (`NMTrust 1.0.2`), and custom SIP (`csr-active-config=0x0a43`).

Tracked in [WTLIntelGfx#42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42).

> **Warning:** This is an experimental personal fork. Expect hangs or panics when testing on other hardware. Keep a working rescue EFI and a Safe Mode entry before installing any kext. This repository contains source code and patches only: no Apple files, no Intel firmware blobs, and no prebuilt binaries.

## Tested hardware

| Item | Details |
|---|---|
| Laptop | Lenovo ThinkBook 14+ 2024 (`21LD`, iGPU only, BIOS `NJCN67WW`, 2025-12-17) |
| CPU / RAM | Intel Core Ultra 5 125H (Meteor Lake, 18 threads), 16 GB LPDDR5x-7467. macOS runs 16 threads, because the two LP E-cores are parked. |
| iGPU | PCI `8086:7D55` rev `08`, subsystem `17aa:384c`, `GMD_ID` graphics `12.71` step 4, display `14.00` step 8, GT clock up to 2200 MHz |
| GPU firmware | GuC `70.83.0`, HuC `8.5.4` (authenticated for all workloads), GSC `102.1.15.1926` |
| Internal panel | Tianma `TL145ADMP010` (`0x51a1:0x07e7`), 2560x1600 @ 90.001 Hz eDP, 312x195 mm |
| External display | Tested HDMI on a Samsung Crystal UHD 4K 43-inch `UA43BU8000` TV at all resolutions it offered, including 4K at 60 Hz (594 MHz pixel clock). USB-C DP is untested. |
| Other devices | Host bridge `8086:7d14`, NPU `8086:7d1d` (no driver), UMIS RPJYJ512MLR1QWY 512 GB NVMe `1cc4:6b13` (PCIe 16 GT/s), Wi-Fi CNVi `8086:7e40` (subsystem `8086:0094`), Ethernet `8086:550b`, HD Audio `8086:7e28`, SD reader `1217:8621`. The kexts for these are not in this repository. |
| OS / security | macOS 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI on (`NMTrust 1.0.2`), SIP custom `0x0a43` (`430a0000`). Kext Signing, Filesystem Protections and NVRAM Protections are disabled. Debugging Restrictions, DTrace Restrictions and BaseSystem Verification are enabled. |

> **HDMI is specific to Lenovo PCI subsystem `17AA:384C`.** Both [XeGfx 0.0.61](shim/src/xnu/xg_kext.cpp) and [XeGfxIntelFB 0.9.48](kexts/XeGfxIntelFB/intelfb.cpp) check the subsystem ID. [HdmiB.hpp](kexts/XeGfxIntelFB/HdmiB.hpp) hardcodes DDI B. On another `8086:7D55` laptop, check the VBT and physical connector routing before adapting the code. Do not spoof the subsystem ID.

HDMI audio, laptop speakers and the internal digital microphone (DMIC) worked together with the separate ThinkBook drivers `LatSOFAudio 1.6.19` and `LatSOFMic.driver 1.0.3`. The ThinkBook also uses `VoodooI2CHID 1.0.3` for `SYNA2BA6` touchpad dropouts on HDMI hotplug. It logs `PtpModeSet=0` and `PtpModeReadback=3` (`Error`). The fallback keeps the touchpad working. These drivers are outside this repository.

### Test results

Measured on 2026-12-24 unless the row says otherwise. The installed versions were XeGfx 0.0.61, XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22 and NVMTLDriver r80.

| Test | Result |
|---|---|
| GPU bring-up | Both GTs run with GuC submission. HuC authenticates for all workloads, the GSC proxy is ready and PXP reports ready. 25 MEI messages each way, 0 timeouts. |
| Metal | macOS reports `Metal 3` and 6144 MB of dynamic VRAM |
| Internal panel | 2560x1600 at 90.01 Hz, read from the display pipe |
| Zero-copy scanout | 44,835 flips in the first 25 minutes after boot: 0 copies, 0 scanout timeouts, 0 failures |
| 90 Hz frame pacing | A Metal test window ran at 88.7 and 89.3 fps, with 1.0% and 0.5% late frames (two 6-second runs on AC power, with Chrome playing video). Before the P-core clock floor: 84.2 fps and 7.8% late. |
| GPU waits on shared surfaces | 4 timeouts in 44,132 waits, longest 56.6 ms |
| VP9 replay | 0 bad frames in 24,000 (4 in 24,000 with XeGfx 0.0.60) |
| Hardware decode | AV1 443 of 443 cases, VP9 1029 of 1091, H.264 781 of 792, HEVC 741 of 751. See the [decoder notes](video/xevdec/native/README.md) for the cases that did not pass. |
| Hardware encode | H.264, HEVC and AV1: 12 of 12 tests, then more than 1,300 sessions in a row without a GPU reset |
| Activity Monitor GPU % | 79 to 82% shown at 77% real load |
| Shared shader store | The first VideoToolbox color conversion in an app takes 0.2 s, down from 5.75 s |
| HDMI | Tested before 2026-12-24 on the Samsung TV: every resolution it offered, up to 4K at 60 Hz, with audio. No display was attached for the other tests in this table. |
| Wi-Fi | Connected with 802.11ax at 5 GHz, 80 MHz wide (`ForbiddenItlwm 0.7.1`) |
| NVMe | PCIe link at 16 GT/s |
| Audio and touchpad | Speakers, DMIC and `SYNA2BA6` touchpad work (`LatSOFAudio 1.6.19`, `VoodooI2CHID 1.0.3`) |
| Ethernet and SD reader | The drivers load (`IntelMausi 1.0.8`, `BayHubSDXC 1.0.3`). Transfers were not tested. |
| Not tested | USB-C DP, battery life with these versions, live HDCP and protected playback. The NPU has no macOS driver. |

## BIOS and SREP settings (`NJCN67WW`)

Lenovo hides the Intel `Advanced` and `Power` menus on `NJCN67WW`. On this laptop, **SREP** (Smokeless Runtime EFI Patcher `0.1.4c`) patches `H2OFormBrowserDxe` and `SetupUtilityApp` in memory to swap the `Restart` tab with `Advanced` (`c6d4769e-...`) and the `Security` tab with `Power` (`a6712873-...`). No modified BIOS was flashed.

Live UEFI NVRAM (`SaSetup`, `CpuSetup`, `PchSetup`, `Setup`, `SystemConfig`) differs from the stock `NJCN67WW` defaults (`isflash.bin`) on the settings below. This list skips firmware-populated runtime fields such as MRC memory timings and CPU turbo ratio tables.

| Setting | Menu path (`NJCN67WW`) | NVRAM offset | Factory default | Active on this laptop | Live verification / note |
|---|---|---|---|---|---|
| **CFG Lock** | `Advanced -> Power & Performance -> CPU - Power Management Control -> CPU Lock Configuration` | `CpuSetup+0x40` | `Enabled (1)` | **`Disabled (0)`** | `S0ixStandby` reports `MSR 0xE2 = 0x74000008` (`CFG lock off`). Lets `AppleXcpmCfgLock` and `AppleCpuPmCfgLock` stay `false` in OpenCore. |
| **Overclocking Lock** | `Advanced -> Power & Performance` | `CpuSetup+0xf9` | `Enabled (1)` | **`Disabled (0)`** | Unlocked alongside CFG Lock. |
| **DVMT Pre-Allocated** | `Advanced -> System Agent (SA) Configuration -> Graphics Configuration` | `SaSetup+0xa7` | `64M (2)` | **`128M (4)`** | `XeGfxProbe` reads `ggc = 0x4c0` (`GMS = 0x04` = 128 MiB stolen, `GGMS = 3` = 8 MiB GTT). |
| **Primary Display** | `Advanced -> System Agent (SA) Configuration -> Graphics Configuration` | `SaSetup+0xb0` | `HG (4)` | **`IGFX (0)`** | Paired with `Advanced -> Chipset Configuration -> Display Mode` (`SystemConfig+0x1aa`: `Dynamic (4)` -> `Integrated GPU only (1)`). |
| **RC6 (Render Standby)** | `Advanced -> Power & Performance -> GT/Media - Power Management Control` | `SaSetup+0x80` | `Enabled (1)` | **`Disabled (0)`** | `XeGfx` still enables GuC RC at runtime. `MC6 (Media Standby)` stays `Enabled (1)`. |
| **Secure Boot** | `Security -> Secure Boot` | `SystemConfig+0x101` | `Enabled (1)` | **`Disabled (0)`** | Required for OpenCore. |

Other observed NVRAM values worth noting:
- **Changed from factory:** `VCCST status of IOM` (`SaSetup+0xba`: `Enabled -> Disabled`) and `DPR Memory Size (MB)` (`CpuSetup+0xab`: `4 -> 0`).
- **Kept at factory default:** `VT-d` (`SaSetup+0xa8 = Enabled (1)`, handled in OpenCore by dropping `DMAR` and setting `DisableIoMapper = true`), `Above 4GB MMIO BIOS assignment` (`SaSetup+0xa9 = Enabled (1)`), `PCIE Resizable BAR Support` (`PchSetup+0x3b6 = Auto (2)`), `Enable VMD controller` (`SaSetup+0xf0 = Disabled (0)`), `Low Power S0 Idle Capability` (`Setup+0x1d = Enabled (1)`), and `USB4 CM Mode` (`Setup+0xb0d = OS Dependent (2)`).

> **Warning:** Do not apply `NJCN67WW` NVRAM offsets (`CpuSetup+0x40`, `SaSetup+0xa7`, etc.) directly to another laptop or BIOS version. Variable offsets shift across firmware builds. Use SREP or extract your own firmware's IFR first.

## Components in this repository

| Folder | Component | Version | Upstream base |
|---|---|---|---|
| `kext/`, `shim/`, `xkpi/`, `harness/` | `XeGfx.kext` | `0.0.61` | `WTLIntelGfx` `v0.0.47` (`a3fd73e`) |
| `kexts/XeGfxIntelFB/` | `XeGfxIntelFB.kext` | `0.9.48` | `WTLIntelGfx` `v0.0.47` |
| `kexts/XeGfxAccel/` | `XeGfxAccel.kext` | `0.9.22` | `WTLIntelGfx` + `samwu07` `xeflip` |
| `kexts/XeGfxAGDC/` | `XeGfxAGDC.kext` | `0.1.5` | `WTLIntelGfx` `v0.0.47` |
| `kexts/NMTrust/`, `kexts/NMTrustList/` | `NMTrust.kext` / `NMTrustList.kext` | `1.0.2` / `1.0.0` | `nullmoth/nvidia-macos-driver` |
| `plugin/` | `NVMTLDriver.bundle` | `0.1` (local `r80`) | `WTLIntelGfx` / `nullmoth` |
| `translator/` | `libnvmtl_translate.dylib` | local | `nullmoth/nvidia-macos-driver` (`f9e3dd0`) |
| `video/xevdec/`, `video/xevenc/` | `libxevdec.dylib`, `XeVEnc.bundle` | `1.0.0` | local Vulkan Video decode/encode; bitstream parser from Khronos Vulkan-Video-Samples |
| `userland/patches-fork/` | Mesa ANV + libdrm patches | local | Mesa `bffd919`, libdrm `b97cbde` |
| `tools/` | Host tests, `nvmtl_prewarm_system_cache.m`, `prewarm_vt_transfers.m` | local | `WTLIntelGfx` `v0.0.47` |
| `config/` | Runtime config & display override | local | `nvrm610.conf`, `intel_icd.json`, `DisplayProductID-7e7`, `desktop-on.sh` |

## Main differences from upstream `WTLIntelGfx` `v0.0.47`

- **Internal eDP and external HDMI (`XeGfxIntelFB 0.9.48`, `XeGfxAGDC 0.1.5`).** Adds 12-bit EDID DTD panel size decoding (`312x195 mm`, sent upstream as [WTLIntelGfx#41](https://github.com/watchthelight-labs/WTLIntelGfx/pull/41)), HiDPI scaling support (`scalerFeatures`, bilinear cursor scaling), sleep/wake restore, and a persistent Pipe B external HDMI framebuffer supporting hotplug and EDID modes up to 594 MHz.
- **Zero-copy GGTT flip and GPU boost (`XeGfxAccel 0.9.22`).** Integrates zero-copy GGTT `xeflip` scanout (built on `samwu07`'s `xeflip_core.h` / `xeflip_glue.inc`), async HDMI Pipe B flip (`hdmi_async.inc`), foreign IOSurface sync, and AC/battery auto-GT frequency boost. While the panel is animating it asks `MeteorLakeTopo`, a separate kext that is not published here, to keep the P-cores at 3 GHz or more. Without that kext the request does nothing.
- **Kernel shim stability (`XeGfx 0.0.61`).** Updates `xg_kern.c`, `xg_lock.c`, `xg_mem.c`, `xg_vm.c`, `xg_fd.c`, and `xg_i915_exec.c` for long-uptime stability, sleep/wake handling, and userptr lifecycle management. Version 0.0.61 fixes a media-engine race that could run a video frame twice and corrupt the picture until the next keyframe. Embeds GuC, HuC, and GSC firmware when present in `$XEGFX_FW` at link time.
- **Metal plugin and translator (`plugin/`, `translator/`).** Adds Tahoe Liquid Glass / WindowServer fixes, shader disk cache (`nvmtl_fscache.c`), unified-memory tuning, and AIR-to-SPIR-V translation fixes.
- **AMFI-ON trust policy (`kexts/NMTrust/`).** Allows signed/ad-hoc driver dylibs and `XeVEnc.bundle` to load under `/Library/GPUBundles/` and `/Library/Video/Plug-Ins/XeVEnc.bundle/` without disabling AMFI.
- **Hardware VideoToolbox (`video/xevdec/`, `video/xevenc/`).** Vulkan Video decode (H.264, HEVC, VP9, AV1) and encode (H.264, HEVC, AV1) over Mesa ANV, without FFmpeg. MPEG-2 and JPEG use the MFX engine, then Apple's software decoder. See the [decoder notes](video/xevdec/native/README.md) for test results and limits. macOS does not load an ad-hoc signed encoder plug-in, so the decoder registers `XeVEnc` inside each app that loads it, such as Chrome. FaceTime and QuickTime do not get the hardware encoder.

## Runtime layout on the tested ThinkBook

- **OpenCore EFI** — Load `XeGfx.kext` and `NMTrust.kext` 1.0.2 (after [Lilu](https://github.com/acidanthera/Lilu)), plus the machine-specific audio and touchpad kexts. [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire) are optional. Only CASyncFix uses `casyncflush=256 casyncresizehz=0`. XeGfx needs neither argument.
- **`/Library/Extensions/` (AuxKC)** — `XeGfxIntelFB.kext`, `XeGfxAccel.kext`, `XeGfxAGDC.kext` and the codeless `NMTrustList.kext` 1.0.0. Its CDHashes must match the user-space builds.
- **`/Library/GPUBundles/`** — `NVMTLDriver.bundle` and matching user-space libraries. Keep `NVMTL_DONTCARE_CLEARS=0` on Tahoe.
- **Shared shader store** — `system_functions.list` and `system_functions.data` in `/Library/GPUBundles/nvmtl/`. The store is keyed to the UUIDs of `NVMTLDriver`, `libvulkan_intel.dylib` and `libnvmtl_translate.dylib`. After you replace any of the three, rebuild it with `tools/nvmtl_prewarm_system_cache.m`. If you do not, every app ignores the store and compiles its shaders again.

The reference XeGfx build embeds `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` at link time. XeGfx relocates the framebuffer internally at stage 4. It no longer uses `XgFbMove.kext`.

The MEI/GSC proxy works, HuC authenticates for all workloads and the driver reports PXP readiness. HDMI HDCP via GSC is experimental. The live reading was **`XIFBHDCPState=0` (`Disabled`)**. End-to-end HDCP 2.2, Widevine L1 and protected playback remain unverified.

The laptop still runs `XeGfxIntelFB 0.9.47`. Version `0.9.48` has two fixes, for the HDMI vblank timer and HDCP teardown. Both pass the host tests but have not run on the laptop yet.

See the [runtime manifest](docs/RUNTIME-MANIFEST.md) for reference hashes. Prebuilt releases are on hold. The clean-install userland tools are incomplete, mixed licenses require review (including the macOS scope of the `LICENSE.i915` patent grant), and local builds leak home-directory paths.

## Building from source

Each component builds against external upstream repositories that are fetched separately:

1. **External prerequisites** (default paths match upstream `WTLIntelGfx`):
   - `~/src/xe-src`: FreeBSD `drm-kmod`, FreeBSD headers, Linux headers, and `linux-firmware` (`mtl_guc_70.bin`, `mtl_huc_gsc.bin`, `mtl_gsc_1.bin`, `LICENSE.i915`). See `docs/` and `harness/score.py`.
   - `OGKM` (`open-gpu-kernel-modules` `615.78.08`): required by `build/kext_flags.sh` for `XeGfxAccel`.
   - `~/src/deps/Vulkan-Headers`: Khronos Vulkan headers for `NVMTLDriver.bundle`, `xevdec`, and `xevenc`.
   - `Lilu` DEBUG kext and `MacKernelSDK`: required for `kexts/NMTrust/build_nmtrust.sh`.
   - Rust stable (`>= 1.87`): required for `build/build_xlate.sh`.
   - Mesa (`bffd919`) and libdrm (`b97cbde`): apply `userland/patches-fork/libdrm-xegfx-fork.patch` and `userland/patches-fork/mesa-anv-xegfx-fork.patch`, then run `userland/patches-fork/setup-mesa-anv.sh` (see `userland/BUILD.md`).

2. **Build commands:**

```bash
# Core kext (XeGfx 0.0.61)
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk bash build/build_xegfx.sh

# Display, AGDC, and Accelerator kexts
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk bash build/build_xegfxintelfb.sh
bash build/build_xegfxagdc.sh
bash build/build_xegfxaccel_xeflip.sh

# Metal plugin and AIR -> SPIR-V translator
RELEASE=1 bash build/build_plugin.sh
bash build/build_xlate.sh

# Optional: AMFI-ON CDHash trust kext
bash kexts/NMTrust/build_nmtrust.sh /path/to/Lilu.kext /path/to/MacKernelSDK /path/to/out

# Optional: Hardware VideoToolbox decode / encode
bash video/xevenc/build_xevenc.sh
bash video/xevdec/build_xevdec.sh
```

`build_xevdec.sh` builds the decoder in `video/xevdec/native/` and does not need FFmpeg. `XEV_NATIVE=0` links the older FFmpeg-based decoder instead.

If you strip `libvulkan_intel.dylib`, use `strip -S`. `strip -x` removes `_anv_debug`, which `XeVEnc` needs to turn encoding on.

## Notes for other `8086:7D55` laptops

- **Do not copy `config/DisplayVendorID-51a1/DisplayProductID-7e7` verbatim** to another laptop. That override is specific to the Tianma `0x51a1:0x07e7` 14.5-inch 2560x1600 90 Hz panel on the ThinkBook 14+ 2024.
- **Runtime config:** `config/nvrm610.conf` and `config/intel_icd.json` go in `/Library/GPUBundles/nvmtl/`. Keep `NVMTL_DONTCARE_CLEARS=0` on macOS Tahoe to avoid Liquid Glass corruption.
- **Licenses:** See `LICENSE` and `NOTICE`. Several components (`plugin/`, `kexts/XeGfxAccel/`, `kexts/XeGfxAGDC/`, `kexts/NMTrust/`) are under the **PolyForm Noncommercial License 1.0.0** (no commercial use). `translator/` is **LGPL-3.0**. The parser in `video/xevdec/native/parser/` is **Apache-2.0**.

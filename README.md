# XeGfx 0.0.60 Fork for ThinkBook 14+ 2024 (Core Ultra 5 125H, `8086:7D55`)

Source-only personal fork of [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (`v0.0.47`, commit `a3fd73e`) running on a Lenovo ThinkBook 14+ 2024 (`21LD`, Core Ultra 5 125H, Intel Arc Xe-LPG `8086:7D55` rev `08`, 16 GB LPDDR5x) under macOS Tahoe 26.7.3 (`25G342`) with OpenCore 1.0.9, AMFI enabled (`NMTrust 1.0.2`), and custom SIP (`csr-active-config=0x0a43`).

Tracked in [WTLIntelGfx#42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42).

> **Warning:** This is an experimental personal fork. Expect hangs or panics when testing on other hardware. Keep a working rescue EFI and a Safe Mode entry before installing any kext. This repository contains source code and patches only: no Apple files, no Intel firmware blobs, and no prebuilt binaries.

## Tested hardware

| Item | Details |
|---|---|
| Laptop | Lenovo ThinkBook 14+ 2024 (`21LD`, iGPU only, BIOS `NJCN67WW`, 2025-12-17) |
| CPU / RAM | Intel Core Ultra 5 125H (Meteor Lake), 16 GB LPDDR5x |
| iGPU | PCI `8086:7D55` rev `08`, subsystem `17aa:384c`, `GMD_ID` graphics `12.71` step 4, display `14.00` step 8 |
| Internal panel | Tianma `TL145ADMP010` (`0x51a1:0x07e7`), 2560x1600 @ 90.001 Hz eDP, 312x195 mm |
| External display | Tested HDMI on a Samsung Crystal UHD 4K 43-inch `UA43BU8000` TV at all resolutions it offered, including 4K at 60 Hz (594 MHz pixel clock). USB-C DP is untested. |
| OS / security | macOS 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI on (`NMTrust 1.0.2`), SIP custom `0x0a43` (`430a0000`). Kext Signing, Filesystem Protections and NVRAM Protections are disabled. Debugging Restrictions, DTrace Restrictions and BaseSystem Verification are enabled. |

> **HDMI is specific to Lenovo PCI subsystem `17AA:384C`.** Both [XeGfx 0.0.60](shim/src/xnu/xg_kext.cpp) and [XeGfxIntelFB 0.9.47](kexts/XeGfxIntelFB/intelfb.cpp) check the subsystem ID. [HdmiB.hpp](kexts/XeGfxIntelFB/HdmiB.hpp) hardcodes DDI B. On another `8086:7D55` laptop, check the VBT and physical connector routing before adapting the code. Do not spoof the subsystem ID.

HDMI audio, laptop speakers and the internal digital microphone (DMIC) worked together with the separate ThinkBook drivers `LatSOFAudio 1.6.19` and `LatSOFMic.driver 1.0.3`. The ThinkBook also uses `VoodooI2CHID 1.0.3` for `SYNA2BA6` touchpad dropouts on HDMI hotplug. It logs `PtpModeSet=0` and `PtpModeReadback=3` (`Error`). The fallback keeps the touchpad working. These drivers are outside this repository.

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
| `kext/`, `shim/`, `xkpi/`, `harness/` | `XeGfx.kext` | `0.0.60` | `WTLIntelGfx` `v0.0.47` (`a3fd73e`) |
| `kexts/XeGfxIntelFB/` | `XeGfxIntelFB.kext` | `0.9.47` | `WTLIntelGfx` `v0.0.47` |
| `kexts/XeGfxAccel/` | `XeGfxAccel.kext` | `0.9.22` | `WTLIntelGfx` + `samwu07` `xeflip` |
| `kexts/XeGfxAGDC/` | `XeGfxAGDC.kext` | `0.1.5` | `WTLIntelGfx` `v0.0.47` |
| `kexts/NMTrust/`, `kexts/NMTrustList/` | `NMTrust.kext` / `NMTrustList.kext` | `1.0.2` / `1.0.0` | `nullmoth/nvidia-macos-driver` |
| `plugin/` | `NVMTLDriver.bundle` | `0.1` (local `r79`) | `WTLIntelGfx` / `nullmoth` |
| `translator/` | `libnvmtl_translate.dylib` | local | `nullmoth/nvidia-macos-driver` (`f9e3dd0`) |
| `video/xevdec/`, `video/xevenc/` | `libxevdec.dylib`, `XeVEnc.bundle` | `1.0.0` | local Vulkan Video decode/encode |
| `userland/patches-fork/` | Mesa ANV + libdrm patches | local | Mesa `bffd919`, libdrm `b97cbde` |
| `config/` | Runtime config & display override | local | `nvrm610.conf`, `intel_icd.json`, `DisplayProductID-7e7`, `desktop-on.sh` |

## Main differences from upstream `WTLIntelGfx` `v0.0.47`

- **Internal eDP and external HDMI (`XeGfxIntelFB 0.9.47`, `XeGfxAGDC 0.1.5`).** Adds 12-bit EDID DTD panel size decoding (`312x195 mm`, sent upstream as [WTLIntelGfx#41](https://github.com/watchthelight-labs/WTLIntelGfx/pull/41)), HiDPI scaling support (`scalerFeatures`, bilinear cursor scaling), sleep/wake restore, and a persistent Pipe B external HDMI framebuffer supporting hotplug and EDID modes up to 594 MHz.
- **Zero-copy GGTT flip and GPU boost (`XeGfxAccel 0.9.22`).** Integrates zero-copy GGTT `xeflip` scanout (built on `samwu07`'s `xeflip_core.h` / `xeflip_glue.inc`), async HDMI Pipe B flip (`hdmi_async.inc`), foreign IOSurface sync, and AC/battery auto-GT frequency boost.
- **Kernel shim stability (`XeGfx 0.0.60`).** Updates `xg_kern.c`, `xg_lock.c`, `xg_mem.c`, `xg_vm.c`, `xg_fd.c`, and `xg_i915_exec.c` for long-uptime stability, sleep/wake handling, and userptr lifecycle management. Embeds GuC, HuC, and GSC firmware when present in `$XEGFX_FW` at link time.
- **Metal plugin and translator (`plugin/`, `translator/`).** Adds Tahoe Liquid Glass / WindowServer fixes, shader disk cache (`nvmtl_fscache.c`), unified-memory tuning, and AIR-to-SPIR-V translation fixes.
- **AMFI-ON trust policy (`kexts/NMTrust/`).** Allows signed/ad-hoc driver dylibs and `XeVEnc.bundle` to load under `/Library/GPUBundles/` and `/Library/Video/Plug-Ins/XeVEnc.bundle/` without disabling AMFI.
- **Hardware VideoToolbox (`video/xevdec/`, `video/xevenc/`).** Direct Vulkan Video decode (H.264, HEVC, VP9, AV1, plus MFX/FFmpeg fallback) and FFmpeg-free Vulkan Video encode (H.264, HEVC, AV1) over Mesa ANV.

## Runtime layout on the tested ThinkBook

- **OpenCore EFI** — Load `XeGfx.kext` and `NMTrust.kext` 1.0.2 (after [Lilu](https://github.com/acidanthera/Lilu)), plus the machine-specific audio and touchpad kexts. [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire) are optional. Only CASyncFix uses `casyncflush=256 casyncresizehz=0`. XeGfx needs neither argument.
- **`/Library/Extensions/` (AuxKC)** — `XeGfxIntelFB.kext`, `XeGfxAccel.kext`, `XeGfxAGDC.kext` and the codeless `NMTrustList.kext` 1.0.0. Its CDHashes must match the user-space builds.
- **`/Library/GPUBundles/`** — `NVMTLDriver.bundle` and matching user-space libraries. Keep `NVMTL_DONTCARE_CLEARS=0` on Tahoe.

The reference XeGfx build embeds `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` at link time. XeGfx relocates the framebuffer internally at stage 4. It no longer uses `XgFbMove.kext`.

The MEI/GSC proxy works, HuC authenticates for all workloads and the driver reports PXP readiness. HDMI HDCP via GSC is experimental. The live reading was **`XIFBHDCPState=0` (`Disabled`)**. End-to-end HDCP 2.2, Widevine L1 and protected playback remain unverified.

See the [runtime manifest](docs/RUNTIME-MANIFEST.md) for reference hashes. Prebuilt releases are on hold. The clean-install userland and shader tools are incomplete, mixed licenses require review (including the macOS scope of the `LICENSE.i915` patent grant), local builds leak home-directory paths, and two XeGfxAccel 0.9.22 executables have different hashes.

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
# Core kext (XeGfx 0.0.60)
bash build/build_xegfx.sh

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

## Notes for other `8086:7D55` laptops

- **Do not copy `config/DisplayVendorID-51a1/DisplayProductID-7e7` verbatim** to another laptop. That override is specific to the Tianma `0x51a1:0x07e7` 14.5-inch 2560x1600 90 Hz panel on the ThinkBook 14+ 2024.
- **Runtime config:** `config/nvrm610.conf` and `config/intel_icd.json` go in `/Library/GPUBundles/nvmtl/`. Keep `NVMTL_DONTCARE_CLEARS=0` on macOS Tahoe to avoid Liquid Glass corruption.
- **Licenses:** See `LICENSE` and `NOTICE`. Several components (`plugin/`, `kexts/XeGfxAccel/`, `kexts/XeGfxAGDC/`, `kexts/NMTrust/`) are under the **PolyForm Noncommercial License 1.0.0** (no commercial use). `translator/` is **LGPL-3.0**.

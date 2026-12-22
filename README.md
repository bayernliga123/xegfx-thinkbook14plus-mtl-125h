# XeGfx 0.0.58 Fork for ThinkBook 14+ 2024 (Core Ultra 5 125H, `8086:7D55`)

Source-only personal fork of [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (`v0.0.47`, commit `a3fd73e`) running on a Lenovo ThinkBook 14+ 2024 (`21LD`, Core Ultra 5 125H, Intel Arc Xe-LPG `8086:7D55` rev `08`, 16 GB LPDDR5x) under macOS Tahoe 26.7.3 (`25G342`) with OpenCore 1.0.9, AMFI enabled (`NMTrust 1.0.2`), and custom SIP (`csr-active-config=0x0a43`, Kext Signing / FS / NVRAM / Authenticated Root disabled).

Tracked in [WTLIntelGfx#42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42).

> **Warning:** This is an experimental personal fork. Expect hangs or panics when testing on other hardware. Keep a working rescue EFI and a Safe Mode entry before installing any kext. This repository contains source code and patches only: no Apple files, no Intel firmware blobs, and no prebuilt binaries.

## Tested hardware

| Item | Details |
|---|---|
| Laptop | Lenovo ThinkBook 14+ 2024 (`21LD`, iGPU only, BIOS `NJCN67WW`, 2025-12-17) |
| CPU / RAM | Intel Core Ultra 5 125H (Meteor Lake), 16 GB LPDDR5x |
| iGPU | PCI `8086:7D55` rev `08`, subsystem `17aa:384c`, `GMD_ID` graphics `12.71` step 4, display `14.00` step 8 |
| Internal panel | Tianma `TL145ADMP010` (`0x51a1:0x07e7`), 2560x1600 @ 90.001 Hz eDP, 312x195 mm |
| External display | External HDMI output works on Pipe B (`XeGfxIntelFB` + async flip in `XeGfxAccel`, up to 300 MHz pixel clock). USB-C DP is untested. |
| OS / security | macOS 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI on (`NMTrust 1.0.2`), SIP custom `0x0a43` (`430a0000`, Kext Signing / FS / NVRAM / Authenticated Root off, Debugging / DTrace on) |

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
| `kext/`, `shim/`, `xkpi/`, `harness/` | `XeGfx.kext` | `0.0.58` | `WTLIntelGfx` `v0.0.47` (`a3fd73e`) |
| `kexts/XeGfxIntelFB/` | `XeGfxIntelFB.kext` | `0.9.42` | `WTLIntelGfx` `v0.0.47` |
| `kexts/XeGfxAccel/` | `XeGfxAccel.kext` | `0.9.21` | `WTLIntelGfx` + `samwu07` `xeflip` |
| `kexts/XeGfxAGDC/` | `XeGfxAGDC.kext` | `0.1.4` | `WTLIntelGfx` `v0.0.47` |
| `kexts/NMTrust/`, `kexts/NMTrustList/` | `NMTrust.kext` | `1.0.2` | `nullmoth/nvidia-macos-driver` |
| `plugin/` | `NVMTLDriver.bundle` | local | `WTLIntelGfx` / `nullmoth` |
| `translator/` | `libnvmtl_translate.dylib` | local | `nullmoth/nvidia-macos-driver` (`f9e3dd0`) |
| `video/xevdec/`, `video/xevenc/` | `libxevdec.dylib`, `XeVEnc.bundle` | `1.0.0` | local Vulkan Video decode/encode |
| `userland/patches-fork/` | Mesa ANV + libdrm patches | local | Mesa `bffd919`, libdrm `b97cbde` |
| `config/` | Runtime config & display override | local | `nvrm610.conf`, `intel_icd.json`, `DisplayProductID-7e7`, `desktop-on.sh` |

## Main differences from upstream `WTLIntelGfx` `v0.0.47`

- **Internal eDP and external HDMI (`XeGfxIntelFB 0.9.42`, `XeGfxAGDC 0.1.4`).** Adds 12-bit EDID DTD panel size decoding (`312x195 mm`, sent upstream as [WTLIntelGfx#41](https://github.com/watchthelight-labs/WTLIntelGfx/pull/41)), HiDPI scaling support (`scalerFeatures`, bilinear cursor scaling), sleep/wake restore, and a persistent Pipe B external HDMI framebuffer supporting hotplug and EDID modes up to 300 MHz.
- **Zero-copy GGTT flip and GPU boost (`XeGfxAccel 0.9.21`).** Integrates zero-copy GGTT `xeflip` scanout (built on `samwu07`'s `xeflip_core.h` / `xeflip_glue.inc`), async HDMI Pipe B flip (`hdmi_async.inc`), foreign IOSurface sync, and AC/battery auto-GT frequency boost.
- **Kernel shim stability (`XeGfx 0.0.58`).** Updates `xg_kern.c`, `xg_lock.c`, `xg_mem.c`, `xg_vm.c`, `xg_fd.c`, and `xg_i915_exec.c` for long-uptime stability, sleep/wake handling, and userptr lifecycle management. Embeds GuC, HuC, and GSC firmware when present in `$XEGFX_FW` at link time.
- **Metal plugin and translator (`plugin/`, `translator/`).** Adds Tahoe Liquid Glass / WindowServer fixes, shader disk cache (`nvmtl_fscache.c`), unified-memory tuning, and AIR-to-SPIR-V translation fixes.
- **AMFI-ON trust policy (`kexts/NMTrust/`).** Allows signed/ad-hoc driver dylibs and `XeVEnc.bundle` to load under `/Library/GPUBundles/` and `/Library/Video/Plug-Ins/XeVEnc.bundle/` without disabling AMFI.
- **Hardware VideoToolbox (`video/xevdec/`, `video/xevenc/`).** Direct Vulkan Video decode (H.264, HEVC, VP9, AV1, plus MFX/FFmpeg fallback) and FFmpeg-free Vulkan Video encode (H.264, HEVC, AV1) over Mesa ANV.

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
# Core kext (XeGfx 0.0.58)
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

# XeGfx 0.0.69 Fork for ThinkBook 14+ 2024 (Core Ultra 5 125H, `8086:7D55`)

[![English](https://img.shields.io/badge/README-English-0969da?style=for-the-badge)](README.md) [![Tiếng Việt](https://img.shields.io/badge/README-Ti%E1%BA%BFng_Vi%E1%BB%87t-d1242f?style=for-the-badge)](README.vi.md)

Source-only personal fork of [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (`v0.0.47`, commit `a3fd73e`) running on a Lenovo ThinkBook 14+ 2024 (`21LD`, Core Ultra 5 125H, Intel Arc Xe-LPG `8086:7D55` rev `08`, 16 GB LPDDR5x) under macOS Tahoe 26.7.3 (`25G342`) with OpenCore 1.0.9, AMFI enabled (`NMTrust 1.0.2`), and custom SIP (`csr-active-config=0x0a43`).

The sources here are r110 (XeGfx 0.0.69, XeGfxIntelFB 0.9.67). r110 is **not installed yet**: the laptop still runs r109, and the measurements below were made with the versions they name.

Tracked in [WTLIntelGfx#42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42).

> **Warning:** This is an experimental personal fork. Expect hangs or panics when testing on other hardware. Keep a working rescue EFI and a Safe Mode entry before installing any kext. This repository contains source code and patches only: no Apple files, no Intel firmware blobs, and no prebuilt binaries.

## Tested hardware

| Item | Details |
|---|---|
| Laptop | Lenovo ThinkBook 14+ 2024 (`21LD`, iGPU only, BIOS `NJCN67WW`, 2025-12-17) |
| CPU / RAM | Intel Core Ultra 5 125H (Meteor Lake, 18 threads), 16 GB LPDDR5x-7467. macOS runs 16 threads, because the two LP E-cores are parked. |
| iGPU | PCI `8086:7D55` rev `08`, subsystem `17aa:384c`, `GMD_ID` graphics `12.71` step 4, display `14.00` step 8, GT clock up to 2200 MHz |
| GPU firmware | GuC `70.83.0`, HuC `8.5.4` (authenticated for all workloads), GSC `102.1.15.1926` |
| Internal panel | Tianma `TL145ADMP010` (`0x51a1:0x07e7`), 2560x1600 @ 90.001 Hz eDP, 312x195 mm. The 90 Hz needs a separate EFI driver, see [90 Hz on the internal panel](#90-hz-on-the-internal-panel). |
| External display | Tested HDMI on a Samsung Crystal UHD 4K 43-inch `UA43BU8000` TV at all resolutions it offered, including 4K at 60 Hz (594 MHz pixel clock). USB-C DP is untested. |
| Other devices | Host bridge `8086:7d14`, NPU `8086:7d1d` (no driver), UMIS RPJYJ512MLR1QWY 512 GB NVMe `1cc4:6b13` (PCIe 16 GT/s), Wi-Fi CNVi `8086:7e40` (subsystem `8086:0094`), Ethernet `8086:550b`, HD Audio `8086:7e28`, SD reader `1217:8621`. The kexts for these are not in this repository. |
| OS / security | macOS 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI on (`NMTrust 1.0.2`), SIP custom `0x0a43` (`430a0000`). Kext Signing, Filesystem Protections and NVRAM Protections are disabled. Debugging Restrictions, DTrace Restrictions and BaseSystem Verification are enabled. |

> **HDMI is specific to Lenovo PCI subsystem `17AA:384C`.** Both [XeGfx 0.0.69](shim/src/xnu/xg_kext.cpp) and [XeGfxIntelFB 0.9.67](kexts/XeGfxIntelFB/intelfb.cpp) check the subsystem ID. The boot argument `xeintelfb_hdmi=1` skips the check in XeGfxIntelFB only and is untested. [HdmiB.hpp](kexts/XeGfxIntelFB/HdmiB.hpp) hardcodes DDI B. On another `8086:7D55` laptop, check the VBT and physical connector routing before adapting the code. Do not spoof the subsystem ID.

HDMI audio, laptop speakers and the internal digital microphone (DMIC) worked together with the separate ThinkBook drivers `LatSOFAudio 1.6.19` and `LatSOFMic.driver 1.0.3`. The ThinkBook also uses `VoodooI2CHID 1.0.3` for `SYNA2BA6` touchpad dropouts on HDMI hotplug. It logs `PtpModeSet=0` and `PtpModeReadback=3` (`Error`). The fallback keeps the touchpad working. These drivers are outside this repository.

### Test results

Measured on 2026-12-28 with XeGfx 0.0.67, XeGfxIntelFB 0.9.61, XeGfxAccel 0.9.27 and NVMTLDriver r105, in the first 40 minutes after a restart. Rows marked "24 Dec" were measured on 2026-12-24 with XeGfx 0.0.61, XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22 and NVMTLDriver r80 and were not repeated. The current version is r109, installed on 2026-12-30, see the [changelog](CHANGELOG.md). Rows that name a later version were measured with that version.

| Test | Result |
|---|---|
| GPU bring-up | Both GTs run with GuC submission. HuC authenticates for all workloads, the GSC proxy is ready and PXP reports ready. 25 MEI messages each way, 0 timeouts. No GPU reset. |
| Metal | macOS reports `Metal 3` and 6144 MB of dynamic VRAM |
| Animated window, internal panel at 90 Hz | Plain window, 400 points wide: 90 fps. Glass window: 74 fps at 400 points, 67 fps at 1000 points. One run. A local build from 27 December (r103) gave 88, 67 and 57 fps. r106 on battery, two runs: 88 to 89, 87 and 83 to 84 fps. r107, one run each: 90, 89 and 87 fps on the power adapter, 90, 90 and 87 fps on battery. |
| Animated window, TV at 4K 60 Hz | Plain and glass windows, 1000 points: 60 fps. Blurred window, 1900 points: 59 fps. One run. r103 gave 60, 59 and 56 fps. r106 on battery: 56, 55 and 52 fps. r107: 59, 59 and 59 fps on the power adapter, 58, 59 and 58 fps on battery. |
| Drawing read back at once (r109) | WebKit canvas: 103 of 105 tests. WebKit's own software drawing fails the other two as well. Core Graphics on shared surfaces: 34 of 34. |
| AirPlay to a Samsung TV (r109) | Two sessions. In the first, macOS dropped 9 to 16 pictures a second because its send queue was full. The second reached 51 pictures a second without drops. |
| Zero-copy scanout | 38,371 flips: 0 copies, 0 scanout timeouts. HDMI: 1,915 flips, 0 dropped. |
| GPU waits on shared surfaces | 166 waits, 53 of them ended at the limit of 9.4 ms |
| Panel refresh rate (XeGfxIntelFB 0.9.61) | 90 to 60 Hz and back, twice, on the laptop panel: no black screen, no flicker. With 0.9.62, the rate menu in System Settings shows 60 and 90 Hz, and switching works. |
| HDMI | Samsung TV at 3840x2160, 60 Hz (594 MHz). The picture came back after the cable was unplugged and plugged in again. |
| Hardware encode | 6 test encodes (H.264, HEVC and AV1) gave every frame. 24 Dec: 12 of 12 tests, then more than 1,300 sessions in a row without a GPU reset. |
| Hardware decode (24 Dec) | AV1 443 of 443 cases, VP9 1029 of 1091, H.264 781 of 792, HEVC 741 of 751. The decoder changed since then. See the [decoder notes](video/xevdec/native/README.md) for the cases that did not pass. |
| VP9 replay (24 Dec) | 0 bad frames in 24,000 (4 in 24,000 with XeGfx 0.0.60) |
| Activity Monitor GPU % (24 Dec) | 79 to 82% shown at 77% real load |
| Shared shader store (24 Dec) | The first VideoToolbox color conversion in an app takes 0.2 s, down from 5.75 s |
| Wi-Fi (24 Dec) | Connected with 802.11ax at 5 GHz, 80 MHz wide (`ForbiddenItlwm 0.7.1`) |
| Audio and touchpad (24 Dec) | Speakers, DMIC and `SYNA2BA6` touchpad work (`LatSOFAudio 1.6.19`, `VoodooI2CHID 1.0.3`) |
| Ethernet and SD reader (24 Dec) | The drivers load (`IntelMausi 1.0.8`, `BayHubSDXC 1.0.3`). Transfers were not tested. |
| Host tests | All 58 pass (`tools/run-host-tests.sh`) |
| Shader translator tests | 3,121 unit tests (1 ignored) and 134 wrapper tests pass. All 224 integration tests pass on GitHub's Linux machines. |
| Not tested | USB-C DP, battery life, HDCP, HDR. The NPU has no macOS driver. |

### Known problems

- The laptop had five kernel panics between 2026-12-24 and 2026-12-27. The two from 2026-12-25 are still unexplained. The [changelog](CHANGELOG.md) lists all five.
- HDCP does not work. All 22 attempts on the Samsung TV stopped at the first step, a read from the TV (`XIFBHDCPFail`).
- A shader can read old values from a 4x depth target in a heap. This needs a command buffer that reads it to be encoded before the one that draws into it, and to run after it.
- Scrolling in Edit Widgets (Notification Center) still stutters a little. This was last seen with r107.
- When the laptop goes to sleep, the picture stands still for a while before the sleep. Sleep and wake work. The macOS power log shows a wait of 5.3 seconds for the wired network driver (`IntelMausi 1.0.8`, no cable connected) at the sleeps recorded since 2026-12-24. Its source waits up to 5 seconds for a "cable disconnected" signal. This is not a fault of the graphics driver. It is the likely cause, not a proven one.
- On battery, Safari drops some frames of a 60 fps video, most of them in the first seconds. Chrome does not.
- A program that draws into a shared surface with Metal, and lets another program read it without waiting for the GPU, can show the old picture.
- A shader that turns a 16-bit `unorm` value into an integer in one expression keeps only the low 8 bits. The repair comes with the next version.
- When a flush of the GPU's address cache (TLB) times out, the core kext can take its late answer for the answer to the next flush. Memory may then be used again too early. This laptop logged one timeout on 2026-12-30. The repair comes with the next version.
- Three threads that lock the same GPU buffers in a circle can wait for each other for ever. The repair comes with the next version.
- The display kext cannot set up Display Stream Compression. It keeps what the firmware started, and nobody has tested that on a panel with compression.

### 90 Hz on the internal panel

The panel's EDID lists 60 Hz first and 90 Hz second, and the firmware starts the panel at 60 Hz. On this laptop a small EFI driver switches the firmware to the 90 Hz timing before macOS starts. It patches Intel's GOP driver in memory and fits only this panel, so it is not in this repository. Nothing here needs it. Without it the panel runs at 60 Hz.

XeGfxIntelFB 0.9.61 also reads the refresh rates from the panel's EDID and can switch between them. It offers only the running rate until a trial was confirmed: `debug.xeintelfb_panel_hz` tries a rate for 8 seconds and `debug.xeintelfb_panel_keep=1` stores it for that panel. On 2026-12-28 the laptop panel was switched from 90 to 60 Hz and back twice this way, with no black screen and no flicker. Since 0.9.62 the kext offers the rates once the display driver is open, and macOS lists both.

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
| `kext/`, `shim/`, `xkpi/`, `harness/` | `XeGfx.kext` | `0.0.69` | `WTLIntelGfx` `v0.0.47` (`a3fd73e`) |
| `kexts/XeGfxIntelFB/` | `XeGfxIntelFB.kext` | `0.9.67` | `WTLIntelGfx` `v0.0.47` |
| `kexts/XeGfxAccel/` | `XeGfxAccel.kext` | `0.9.32` | `WTLIntelGfx` + `samwu07` `xeflip` |
| `kexts/XeGfxAGDC/` | `XeGfxAGDC.kext` | `0.1.5` | `WTLIntelGfx` `v0.0.47` |
| `kexts/NMTrust/`, `kexts/NMTrustList/` | `NMTrust.kext` / `NMTrustList.kext` | `1.0.2` / `1.0.0` | `nullmoth/nvidia-macos-driver` |
| `plugin/` | `NVMTLDriver.bundle` | `0.1` (local `r109`) | `WTLIntelGfx` / `nullmoth` |
| `translator/` | `libnvmtl_translate.dylib` | local | `nullmoth/nvidia-macos-driver` (`f9e3dd0`) |
| `video/xevdec/`, `video/xevenc/`, `video/xevadriver/` | `libxevdec.dylib`, `XeVEnc.bundle`, `XeVADriver.bundle` | `1.0.0` | local Vulkan Video decode/encode; bitstream parser from Khronos Vulkan-Video-Samples |
| `userland/patches-fork/` | Mesa ANV + libdrm patches | local | Mesa `bffd919`, libdrm `b97cbde` |
| `tools/`, `kexts/tests/` | Host tests (`tools/run-host-tests.sh`), Metal test programs (`tools/metal/`), `nvmtl_prewarm_system_cache.m`, `prewarm_vt_transfers.m`, `hdmi-events.py` | local | `WTLIntelGfx` `v0.0.47` |
| `config/` | Runtime config & display override | local | `nvrm610.conf`, `intel_icd.json`, `DisplayProductID-7e7`, `desktop-on.sh` |

## Main differences from upstream `WTLIntelGfx` `v0.0.47`

- **Internal eDP and external HDMI (`XeGfxIntelFB 0.9.67`, `XeGfxAGDC 0.1.5`).** Adds 12-bit EDID DTD panel size decoding (`312x195 mm`, sent upstream as [WTLIntelGfx#41](https://github.com/watchthelight-labs/WTLIntelGfx/pull/41)), HiDPI scaling support (`scalerFeatures`, bilinear cursor scaling), sleep/wake restore, and a persistent Pipe B external HDMI framebuffer supporting hotplug and EDID modes up to 594 MHz. Above 340 MHz the kext checks whether the display still has scrambling on and repairs the link by itself.
- **Zero-copy GGTT flip and GPU boost (`XeGfxAccel 0.9.32`).** Integrates zero-copy GGTT `xeflip` scanout (built on `samwu07`'s `xeflip_core.h` / `xeflip_glue.inc`), async HDMI Pipe B flip (`hdmi_async.inc`), foreign IOSurface sync, and AC/battery auto-GT frequency boost. A frame counts as done when it is on the screen, which lets WindowServer work with three buffers. While the panel is animating the kext asks `MeteorLakeTopo`, a separate kext that is not published here, to keep the P-cores at 3 GHz or more. Without that kext the request does nothing.
- **Kernel shim stability (`XeGfx 0.0.69`).** Fixes the FreeBSD and LinuxKPI shim for long uptime, sleep/wake and userptr memory, and ports about 17 fixes from newer Linux versions. Version 0.0.61 fixed a media-engine race that could corrupt a video until the next keyframe, 0.0.65 a hang of every new app, and 0.0.66 reader lists that RCU and SRCU shared. Embeds GuC, HuC, and GSC firmware when present in `$XEGFX_FW` at link time.
- **Metal plugin and translator (`plugin/`, `translator/`).** Adds Tahoe Liquid Glass / WindowServer fixes, a shader disk cache (`nvmtl_fscache.c`), tessellation, mesh shaders, argument buffers, separate depth and stencil textures, and many AIR-to-SPIR-V translation fixes ([list](translator/FORK.md)).
- **AMFI-ON trust policy (`kexts/NMTrust/`).** Allows signed/ad-hoc driver dylibs and `XeVEnc.bundle` to load under `/Library/GPUBundles/` and `/Library/Video/Plug-Ins/XeVEnc.bundle/` without disabling AMFI.
- **Hardware VideoToolbox (`video/xevdec/`, `video/xevenc/`).** Vulkan Video decode (H.264, HEVC, VP9, AV1) and encode (H.264, HEVC, AV1) over Mesa ANV, without FFmpeg. MPEG-2 and JPEG use the MFX engine, then Apple's software decoder. See the [decoder notes](video/xevdec/native/README.md) for test results and limits. macOS does not load an ad-hoc signed encoder plug-in, so our driver registers `XeVEnc` in each program that uses it. `XeVADriver.bundle` does the same for programs without Metal, such as AirPlay.

## Runtime layout on the tested ThinkBook

- **OpenCore EFI** — Load `XeGfx.kext` and `NMTrust.kext` 1.0.2 (after [Lilu](https://github.com/acidanthera/Lilu)), plus the machine-specific audio and touchpad kexts. [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire) are optional. This laptop uses `casyncflush=256 casyncresizehz=0 casyncglass=0` for CASyncFix. Without `casyncglass=0`, a window dragged to the other display had the wrong size and stopped updating until the mouse button was released. XeGfx needs none of these arguments.
- **`/Library/Extensions/` (AuxKC)** — `XeGfxIntelFB.kext`, `XeGfxAccel.kext`, `XeGfxAGDC.kext` and the codeless `NMTrustList.kext` 1.0.0. Its CDHashes must match the user-space builds.
- **`/Library/GPUBundles/`** — `NVMTLDriver.bundle` and matching user-space libraries. Keep `NVMTL_DONTCARE_CLEARS=0` on Tahoe.
- **Shared shader store** — `system_functions.list` and `system_functions.data` in `/Library/GPUBundles/nvmtl/`. The store is keyed to the UUIDs of `NVMTLDriver`, `libvulkan_intel.dylib` and `libnvmtl_translate.dylib`. After you replace any of the three, rebuild it with `tools/nvmtl_prewarm_system_cache.m`. If you do not, every app ignores the store and compiles its shaders again.

The reference XeGfx build embeds `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` at link time. XeGfx relocates the framebuffer internally at stage 4. It no longer uses `XgFbMove.kext`.

The MEI/GSC proxy works, HuC authenticates for all workloads and the driver reports PXP readiness. HDMI HDCP via GSC is experimental and fails at its first step here (**`XIFBHDCPState=0`**, `Disabled`). Nothing that needs HDCP 2.2 works, such as protected 4K playback.

See the [runtime manifest](docs/RUNTIME-MANIFEST.md) for reference hashes. There are no prebuilt releases: the clean-install userland tools are incomplete, and mixed licenses require review (including the macOS scope of the `LICENSE.i915` patent grant).

## Building from source

Each component builds against external upstream repositories that are fetched separately:

1. **External prerequisites** (default paths match upstream `WTLIntelGfx`):
   - `~/src/xe-src`: FreeBSD `drm-kmod`, FreeBSD headers, Linux headers, and `linux-firmware` (`mtl_guc_70.bin`, `mtl_huc_gsc.bin`, `mtl_gsc_1.bin`, `LICENSE.i915`). See `docs/` and `harness/score.py`.
   - `OGKM` (`open-gpu-kernel-modules` `615.78.08`): required by `build/kext_flags.sh` for `XeGfxAccel`.
   - `~/src/deps/Vulkan-Headers`: Khronos Vulkan headers for `NVMTLDriver.bundle`, `xevdec`, and `xevenc`.
   - `Lilu` DEBUG kext and `MacKernelSDK`: required for `kexts/NMTrust/build_nmtrust.sh`.
   - Rust stable (`>= 1.87`): required for `build/build_xlate.sh`.
   - LLVM's `llvm-objcopy`: required for six of the host tests. Set `OBJCOPY` if it is not found.
   - Mesa (`bffd919`) and libdrm (`b97cbde`): apply `userland/patches-fork/libdrm-xegfx-fork.patch` and `userland/patches-fork/mesa-anv-xegfx-fork.patch`, then run `userland/patches-fork/setup-mesa-anv.sh` (see `userland/BUILD.md`).

2. **Build commands:**

```bash
# Core kext (XeGfx 0.0.69)
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk bash build/build_xegfx.sh

# Display, AGDC, and Accelerator kexts
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk bash build/build_xegfxintelfb.sh
bash build/build_xegfxagdc.sh
bash build/build_xegfxaccel_xeflip.sh

# Metal plugin and AIR -> SPIR-V translator (the plugin needs the macOS 26 SDK)
RELEASE=1 bash build/build_plugin.sh
bash build/build_xlate.sh

# Optional: AMFI-ON CDHash trust kext
bash kexts/NMTrust/build_nmtrust.sh /path/to/Lilu.kext /path/to/MacKernelSDK /path/to/out

# Optional: Hardware VideoToolbox decode / encode
bash video/xevenc/build_xevenc.sh
bash video/xevdec/build_xevdec.sh

# Host tests, no GPU and no sudo needed
bash tools/run-host-tests.sh
```

`build_xevdec.sh` builds the decoder in `video/xevdec/native/` and does not need FFmpeg. `XEV_NATIVE=0` links the older FFmpeg-based decoder instead.

If you strip `libvulkan_intel.dylib`, use `strip -S`. `strip -x` removes `_anv_debug`, which `XeVEnc` needs to turn encoding on.

## Notes for other `8086:7D55` laptops

- **Read before you switch on.** `sudo sysctl debug.xegfx_stage=2` runs the shim self-test and then only reads GPU registers. `ioreg -l -w0 -r -c XeGfxResident` shows the result under `XeGfxProbe`, with the address, stride and size of the firmware's framebuffer. A stage that hangs ends in a panic on purpose.
- **Framebuffer address.** The firmware may place the framebuffer where GuC needs the space. Stage 4 then moves it and reports old and new address in the GPU property `xegfx-fbmove`.
- **Larger panels.** Zero-copy scanout has 8 slots of 24 MiB. A 3072x1920 frame needs 22.5 MiB and fits by calculation, but nobody has tested it with this fork. XeGfxIntelFB keeps the mode and the stream compression (DSC) that the firmware started. While DSC is on, it offers no other refresh rate. It cannot set DSC up again, so a panel that lost power may stay dark: turn off display sleep and system sleep for the first tests. No DSC panel has been tested.
- **Do not copy `config/DisplayVendorID-51a1/DisplayProductID-7e7` verbatim** to another laptop. That override is specific to the Tianma `0x51a1:0x07e7` 14.5-inch 2560x1600 90 Hz panel on the ThinkBook 14+ 2024.
- **Runtime config:** `config/nvrm610.conf` and `config/intel_icd.json` go in `/Library/GPUBundles/nvmtl/`. Keep `NVMTL_DONTCARE_CLEARS=0` on macOS Tahoe to avoid Liquid Glass corruption.
- **Licenses:** See `LICENSE` and `NOTICE`. Several components (`plugin/`, `kexts/XeGfxAccel/`, `kexts/XeGfxAGDC/`, `kexts/NMTrust/`) are under the **PolyForm Noncommercial License 1.0.0** (no commercial use). `translator/` is **LGPL-3.0**. The parser in `video/xevdec/native/parser/` is **Apache-2.0**.

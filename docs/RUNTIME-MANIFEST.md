# ThinkBook 14+ runtime manifest (r109)

**Reference hashes only — no prebuilt binaries hosted.**

The reference machine runs macOS Tahoe 26.7.3 on a Core Ultra 5 125H with PCI subsystem `17AA:384C`. Versions below are bundle versions. The local label `r109` names the driver package installed on 2026-12-30. The hashes cover individual files, measured on that day from the installed copies. They are not whole-bundle checksums. The XeGfx hash comes from the installer payload, because the EFI partition was not mounted. The UUID of the loaded kext matches that file.

## r109 load locations

| Location | Components |
|---|---|
| OpenCore EFI | XeGfx 0.0.67 and NMTrust 1.0.2 with [Lilu](https://github.com/acidanthera/Lilu) |
| `/Library/Extensions/` (AuxKC) | XeGfxIntelFB 0.9.66, XeGfxAccel 0.9.32, XeGfxAGDC 0.1.5, codeless NMTrustList 1.0.0 |
| `/Library/GPUBundles/` | NVMTLDriver 0.1 (r109), XeVADriver and matching libraries. Set `NVMTL_DONTCARE_CLEARS=0` on Tahoe. |

Optional EFI plugins from @trungkiengrxer are [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire). This laptop starts CASyncFix with `casyncflush=256 casyncresizehz=0 casyncglass=0`.

## SHA-256 references

| Component | Executable | Info.plist |
|---|---|---|
| XeGfx.kext 0.0.67 | `87a2f62bb000a6fc562cf2156504e0ff80fa6941b49a9e297a4c6121aeb2ce4f` | `75bb488aa44d30c2d078383e292dec572521c90856c732da5a1f2cf735a3065a` |
| XeGfxAGDC.kext 0.1.5 | `199fad1148ee6107a3c756be8db60cdf622ee6797f8d365015f85dd0ee4e5ff6` | `9f7dfa4905728f535492866cd1b4d38a09d7e6f17a8364db4362b51fa7ad80c0` |
| XeGfxIntelFB.kext 0.9.66 | `b57f37ae08e2afb058a72707da0b485e73715a9abebb556c90c9193e483856a4` | `75bfd36898d3f86452cf18e58ac27ffbf1477be960a5d4bcd4ebff7758c5565d` |
| XeGfxAccel.kext 0.9.32 | `9b3caba12631e6a2698fc97ed444d802d9151f08075dfaaef663a92c2367a0d1` | `a9625bc75780cf47e3f1f850e116f331181b560493a8db9483d506cc0cd0241a` |
| NVMTLDriver.bundle 0.1 (r109) | `62961f2506050c22a31a1f37d55e64f1ff680ae3a0dc7c5e9c086c02897b80ad` | `ace07d06ab5292e8d7d87e91f9e59fee7d7bd8da0461e0dce96a613b15d63181` |
| XeVADriver.bundle 1 | `c188b23f13153486e0ed8aba7e36a483115528367646cdc9f6b99e747959d6a3` | `95cd6ea74619b9e345207928e801123320140248e3cd441b0536e20dd8e7e900` |

| Library in `/Library/GPUBundles/nvmtl/` or plug-in | SHA-256 |
|---|---|
| `libvulkan_intel.dylib` | `7b1b94ec0a50090c1902a6f807d1d1e3ee78b57634602c5e01b0dd60f092f1ee` |
| `libnvmtl_translate.dylib` | `1607165405901376776f374ff0c1edaad4f947fd5644b6804f951211233f3d5c` |
| `libxevdec.dylib` | `01fd9589a3abd66c27c6991acc9b9f766b2d78fae7c6d51d6eb1fabefb503c73` |
| `libdrm.2.dylib` | `fd6fee102c3b72ef7673a58745f2778fd9e1e4df3aacfae5bf543050aa4850dd` |
| `XeVEnc.bundle` executable | `d09a258bfda2932c28da4e30e9878087986745b677127662acf88c4dc5ebc886` |

## r109 source and installed files

The r109 source was built on the same laptop on 2026-12-30. The comparison below is with the r109 installation.

| Component | Result |
|---|---|
| XeGfxIntelFB, XeVEnc, XeVADriver | Same file, byte for byte |
| XeGfxAccel, NVMTLDriver, `libxevdec.dylib` | Same UUID and same machine code. The rest of the file was not compared. |
| XeGfx, XeGfxAGDC, `libdrm.2.dylib` | Unchanged since r105 and not built again |
| `libvulkan_intel.dylib` | The patch gives the source files the installed library was built from, apart from comments in one test. It was not built again. |
| `libnvmtl_translate.dylib` | Same exports. Both translate the 370 sample shaders of this repository to the same bytes (383 calls, 17 of them refused by both). In one shader, the order of two type declarations changes from run to run, with the installed library alone as well. The files differ, because comments and build paths changed. |

The NMTrust 1.0.2 source plist has SHA-256 `39e08df1ea50ad737fa89c0d322989bc753bc93d8540dbe826506204dcfb7631`. The build script copies it unchanged. The installed NMTrust executable and plist hashes were unavailable for comparison. NMTrustList has no executable. Its generated plist depends on the installed CDHashes, so the template cannot establish its runtime hash.

## Source and release status

The r112 source bundle versions are XeGfx 0.0.72, XeGfxIntelFB 0.9.70, XeGfxAccel 0.9.34 and XeGfxAGDC 0.1.6. The libraries and plug-ins are those of r111. Refer to the [changelog](../CHANGELOG.md) for test scope.

Read from the running ThinkBook on 31 December 2026. The UUIDs are those of the loaded kexts, the SHA-256 values those of the installed files:

| Component | Version | Identity |
|---|---|---|
| XeGfxIntelFB | 0.9.70 | UUID `53C1F9EC-1741-35BA-AFD3-ABE9BDF6860E` |
| XeGfxAGDC | 0.1.6 | UUID `74EE98B9-D45F-3E43-A219-5A096A78AEAD` |
| XeGfx | 0.0.72 | UUID `2313CE8A-E2A3-3E2F-BDD5-67E89450BFBA` |
| XeGfxAccel | 0.9.34 | UUID `C08B0B5F-626E-3BF1-8F89-8EF06EB17063` |
| `libnvmtl_translate.dylib` | | SHA-256 `dface4a2ba37d2223e25525dff681394afd7f768ffc15220caff2b5a87187288` |
| `libvulkan_intel.dylib` | | SHA-256 `f6be8cd1d0f573f5286294ecb1f9ae065ae63fc4baa8c5628697de2a41b80539` |
| `libxevdec.dylib` | | SHA-256 `ef585c1ca5b6743e89866c05ab1f7d4da05b0a4b9a81d16f9aa4784af2b51545` |
| `libdrm.2.dylib` | | SHA-256 `fd6fee102c3b72ef7673a58745f2778fd9e1e4df3aacfae5bf543050aa4850dd` |
| `NVMTLDriver` | | SHA-256 `62961f2506050c22a31a1f37d55e64f1ff680ae3a0dc7c5e9c086c02897b80ad` |
| `XeVEnc` | | SHA-256 `d09a258bfda2932c28da4e30e9878087986745b677127662acf88c4dc5ebc886` |
| `XeVADriver` | | SHA-256 `c188b23f13153486e0ed8aba7e36a483115528367646cdc9f6b99e747959d6a3` |

The fork is based on [WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx). The reference build links `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` from [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware) into XeGfx. Firmware is excluded here.

Before distributing builds, complete the clean-install userland tooling, and review the mixed licenses and the scope of the `LICENSE.i915` patent grant on macOS.

The [hardware notes](../README.md#tested-hardware) describe the separate audio and touchpad drivers. HDCP was off when these hashes were taken. They provide no evidence of protected playback.

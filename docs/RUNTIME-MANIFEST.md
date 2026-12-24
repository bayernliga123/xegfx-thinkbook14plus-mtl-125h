# ThinkBook 14+ runtime manifest (r84)

**Reference hashes only — no prebuilt binaries hosted.**

The reference machine runs macOS Tahoe 26.7.3 on a Core Ultra 5 125H with PCI subsystem `17AA:384C`. Versions below are bundle versions. The local label `r84` identifies the newest installed part, the video and Vulkan libraries. The hashes cover individual files, measured on 2026-12-24 from the installed copies. XeGfx is the exception: its hash comes from the installer payload, because the EFI partition was not mounted. They are not whole-bundle checksums or a guarantee of reproducible builds.

## Load locations

| Location | Components |
|---|---|
| OpenCore EFI | XeGfx 0.0.61 and NMTrust 1.0.2 with [Lilu](https://github.com/acidanthera/Lilu) |
| `/Library/Extensions/` (AuxKC) | XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22, XeGfxAGDC 0.1.5, codeless NMTrustList 1.0.0 |
| `/Library/GPUBundles/` | NVMTLDriver 0.1 (r80) and matching libraries. Set `NVMTL_DONTCARE_CLEARS=0` on Tahoe. |

Optional EFI plugins from @trungkiengrxer are [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire). Only CASyncFix uses `casyncflush=256 casyncresizehz=0`.

## SHA-256 references

| Component | Executable | Info.plist |
|---|---|---|
| XeGfx.kext 0.0.61 | `317e8c833b3aac199444fce97da9efe2f4c9cd1143eefe1517beb79294113281` | `db4bfd768de67440ac47094f9c7e4bfa19e9bdf9de44d7cd58e5c65d04f2ff71` |
| XeGfxAGDC.kext 0.1.5 | `199fad1148ee6107a3c756be8db60cdf622ee6797f8d365015f85dd0ee4e5ff6` | `9f7dfa4905728f535492866cd1b4d38a09d7e6f17a8364db4362b51fa7ad80c0` |
| XeGfxIntelFB.kext 0.9.47 | `7bb860295e5034e130e47a867e24114b8d3d00d08d152ee87c83ee2698d38ff9` | `68e1ec5246ad21dd85ca9a2788a7f729031cacb3455efc850cbbf50d0b5fb48f` |
| XeGfxAccel.kext 0.9.22 | `024d449e5fafbe7b7060c24f9c6aec10e0691119990b8f757c62b466246a5014` | `65be9fc2064081dd880e26665d3821a6f912a608c33627b3cb89b83e2f5d378e` |
| NVMTLDriver.bundle 0.1 (r80) | `b3e03653f8c84af65a25d74aabf8b60819d09983697a656ffa278401ad8d095a` | `ace07d06ab5292e8d7d87e91f9e59fee7d7bd8da0461e0dce96a613b15d63181` |

| Library in `/Library/GPUBundles/nvmtl/` or plug-in | SHA-256 |
|---|---|
| `libvulkan_intel.dylib` | `9d58458dedf4690969df90c8907d7f8a61b54a134b11564e0976c60ca79e1bb5` |
| `libnvmtl_translate.dylib` | `32c56fb96352b46ff040ede850241744cb8453331facc643822b4159ccd1bffd` |
| `libxevdec.dylib` | `0e51748479f5ec3251cd699313120b1ab4ffdb91106395eeee2e710e34719cd9` |
| `libdrm.2.dylib` | `fd6fee102c3b72ef7673a58745f2778fd9e1e4df3aacfae5bf543050aa4850dd` |
| `XeVEnc.bundle` executable | `1e9482b838e9adf852692daf42fe5797948ea43e25b0e81eea0513580a7c754a` |

A build of this source tree on the same laptop gave a byte-identical `libxevdec.dylib`. XeGfxAccel, NVMTLDriver and XeVEnc had the same machine code as the installed files. XeGfx did not, and that difference has not been traced. The source tree has XeGfxIntelFB 0.9.48, which is newer than the installed 0.9.47. Its local build has SHA-256 `6ab58bf229e03a80a1efb7ebc491098c8f188a28cbc5ddbeb246bb3ab84d063e`.

XeGfxAccel 0.9.22 has had three executables under one version number. `63322fb0798b…` and `273a1e843956…` from the r79 manifest are older than the one above.

The NMTrust 1.0.2 source plist has SHA-256 `39e08df1ea50ad737fa89c0d322989bc753bc93d8540dbe826506204dcfb7631`. The build script copies it unchanged. The installed NMTrust executable and plist hashes were unavailable for comparison. NMTrustList has no executable. Its generated plist depends on the installed CDHashes, so the template cannot establish its runtime hash.

## Source and release status

The fork is based on [WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx). The reference build links `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` from [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware) into XeGfx. Firmware is excluded here.

Before distributing builds, complete the clean-install userland tooling, review the mixed licenses and the scope of the `LICENSE.i915` patent grant on macOS, and remove embedded local home paths.

The [hardware notes](../README.md#tested-hardware) describe the separate audio and touchpad drivers. The live HDCP state was disabled. These hashes provide no evidence of protected playback.

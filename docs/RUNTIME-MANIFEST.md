# ThinkBook 14+ runtime manifest (r79)

**Reference hashes only — no prebuilt binaries hosted.**

The reference machine runs macOS Tahoe 26.7.3 on a Core Ultra 5 125H with PCI subsystem `17AA:384C`. Versions below are bundle versions. The local label `r79` identifies the NVMTLDriver revision. The hashes cover individual executable and `Contents/Info.plist` files, measured from staged artifacts. They are not whole-bundle checksums or a guarantee of reproducible builds.

## Load locations

| Location | Components |
|---|---|
| OpenCore EFI | XeGfx 0.0.60 and NMTrust 1.0.2 with [Lilu](https://github.com/acidanthera/Lilu) |
| `/Library/Extensions/` (AuxKC) | XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22, XeGfxAGDC 0.1.5, codeless NMTrustList 1.0.0 |
| `/Library/GPUBundles/` | NVMTLDriver 0.1 (r79) and matching libraries. Set `NVMTL_DONTCARE_CLEARS=0` on Tahoe. |

Optional EFI plugins from @trungkiengrxer are [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire). Only CASyncFix uses `casyncflush=256 casyncresizehz=0`.

## SHA-256 references

| Component | Executable | Info.plist |
|---|---|---|
| XeGfx.kext 0.0.60 | `ae97e86ad76e65a60d68fd64db03c5f26142a676ab420db15660cad974858e1a` | `d428e6abfb4caf0d6594ffe6dbb41555bd5ab70841cf43a1363795a522348322` |
| XeGfxAGDC.kext 0.1.5 | `199fad1148ee6107a3c756be8db60cdf622ee6797f8d365015f85dd0ee4e5ff6` | `9f7dfa4905728f535492866cd1b4d38a09d7e6f17a8364db4362b51fa7ad80c0` |
| XeGfxIntelFB.kext 0.9.47 | `7bb860295e5034e130e47a867e24114b8d3d00d08d152ee87c83ee2698d38ff9` | `68e1ec5246ad21dd85ca9a2788a7f729031cacb3455efc850cbbf50d0b5fb48f` |
| XeGfxAccel.kext 0.9.22 (live/staged) | `63322fb0798b426137aa69a9e1595c6a178dc98ac6b4932e90739188fead2911` | `65be9fc2064081dd880e26665d3821a6f912a608c33627b3cb89b83e2f5d378e` |
| NVMTLDriver.bundle 0.1 | `ae98f48bdedc1827d5747b6300fd2f92300af57015089bb2f3bee8a87095c6c2` | `ace07d06ab5292e8d7d87e91f9e59fee7d7bd8da0461e0dce96a613b15d63181` |
| XeGfxAccel.kext 0.9.22 (`build-r79`) | `273a1e843956c7fbda66da0cda92ff2d4ec368e3d0c7244fcbba6832b92be7a7` | `65be9fc2064081dd880e26665d3821a6f912a608c33627b3cb89b83e2f5d378e` |

**XeGfxAccel 0.9.22 has two distinct executables.** The audit identifies `63322fb0798b…` as the live/staged build. The local `build-r79` executable starts with `273a1e843956…`. Their plists match. The cause of the difference is unresolved.

The NMTrust 1.0.2 source plist has SHA-256 `39e08df1ea50ad737fa89c0d322989bc753bc93d8540dbe826506204dcfb7631`. The build script copies it unchanged. The installed NMTrust executable and plist hashes were unavailable for comparison. NMTrustList has no executable. Its generated plist depends on the installed CDHashes, so the template cannot establish its runtime hash.

## Source and release status

The fork is based on [WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx). The reference build links `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` from [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware) into XeGfx. Firmware is excluded here.

Before distributing builds, complete the clean-install userland and shader tooling, review the mixed licenses and the scope of the `LICENSE.i915` patent grant on macOS, remove embedded local home paths and reconcile the accelerator hashes.

The [hardware notes](../README.md#tested-hardware) describe the separate audio and touchpad drivers. The live HDCP state was disabled. These hashes provide no evidence of protected playback.

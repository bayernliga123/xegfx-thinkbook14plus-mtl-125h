# ThinkBook 14+ runtime manifest (r105)

**Reference hashes only — no prebuilt binaries hosted.**

The reference machine runs macOS Tahoe 26.7.3 on a Core Ultra 5 125H with PCI subsystem `17AA:384C`. Versions below are bundle versions. The local label `r105` names the driver package installed on 2026-12-28. The hashes cover individual files, measured on that day from the installed copies. They are not whole-bundle checksums. The XeGfx hash comes from the installer payload, because the EFI partition was not mounted. The UUID of the loaded kext matches that file.

## Load locations

| Location | Components |
|---|---|
| OpenCore EFI | XeGfx 0.0.67 and NMTrust 1.0.2 with [Lilu](https://github.com/acidanthera/Lilu) |
| `/Library/Extensions/` (AuxKC) | XeGfxIntelFB 0.9.61, XeGfxAccel 0.9.27, XeGfxAGDC 0.1.5, codeless NMTrustList 1.0.0 |
| `/Library/GPUBundles/` | NVMTLDriver 0.1 (r105) and matching libraries. Set `NVMTL_DONTCARE_CLEARS=0` on Tahoe. |

Optional EFI plugins from @trungkiengrxer are [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) and [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire). This laptop starts CASyncFix with `casyncflush=256 casyncresizehz=0 casyncglass=0`.

## SHA-256 references

| Component | Executable | Info.plist |
|---|---|---|
| XeGfx.kext 0.0.67 | `87a2f62bb000a6fc562cf2156504e0ff80fa6941b49a9e297a4c6121aeb2ce4f` | `75bb488aa44d30c2d078383e292dec572521c90856c732da5a1f2cf735a3065a` |
| XeGfxAGDC.kext 0.1.5 | `199fad1148ee6107a3c756be8db60cdf622ee6797f8d365015f85dd0ee4e5ff6` | `9f7dfa4905728f535492866cd1b4d38a09d7e6f17a8364db4362b51fa7ad80c0` |
| XeGfxIntelFB.kext 0.9.61 | `8d1c7c8c719f2d138a81c0577c2ff7addcd539e19249433fbefabf33decb2175` | `97e04a4eaa9e64ea0954b7f18b7303d15bb503038f2e17ff8c23fa1945e2abad` |
| XeGfxAccel.kext 0.9.27 | `93a15c803db3acd100e84f508890f4a32f79d2fc95715c5092110c8383954126` | `d0f6a30f1c10f4fada8665b6ae589a59603c2be1ab9f196d446b1c55c7c3754c` |
| NVMTLDriver.bundle 0.1 (r105) | `5077508869c18dd0b0ea0ba361190240a870000c06da18ca77d783469ca02eb3` | `ace07d06ab5292e8d7d87e91f9e59fee7d7bd8da0461e0dce96a613b15d63181` |

| Library in `/Library/GPUBundles/nvmtl/` or plug-in | SHA-256 |
|---|---|
| `libvulkan_intel.dylib` | `46161a725d13de9ffb95a6d266a670c9f350e6b29e2b068417185e41f12ebcfb` |
| `libnvmtl_translate.dylib` | `ab1cef751a0763c56ad8463a261bf010ac2ac7603cc0d6d677152822320a6055` |
| `libxevdec.dylib` | `c871a77cdf2b3abe7010e85269bd3a5fac5abca42203b131f267fd3a4bf45e05` |
| `libdrm.2.dylib` | `fd6fee102c3b72ef7673a58745f2778fd9e1e4df3aacfae5bf543050aa4850dd` |
| `XeVEnc.bundle` executable | `1e9482b838e9adf852692daf42fe5797948ea43e25b0e81eea0513580a7c754a` |

## This source tree against the installed files

Built on the same laptop from this repository on 2026-12-28:

| Component | Result |
|---|---|
| XeGfx, XeGfxIntelFB | Same file, byte for byte |
| XeGfxAccel | Same file, byte for byte, after `codesign -f -s -` on the bundle |
| XeGfxAGDC, NVMTLDriver, `libxevdec.dylib`, XeVEnc | Same UUID and same machine code. The rest of the file was not compared. |
| `libdrm.2.dylib` | The patch gives the source files the installed library was built from |
| `libvulkan_intel.dylib` | The patch gives the same source files, apart from comments in one test. In a full rebuild, 774 of 866 object files had the same machine code. 83 more differed only in constants such as source paths. Nine differed further, eight of them because of the git id, the SDK or a build option. The cause for `os_misc.c` was not looked up. |
| `libnvmtl_translate.dylib` | Same exports. Both translate the 343 sample shaders of this repository to the same bytes (1,029 calls). The files differ, because comments and build paths changed. |

The NMTrust 1.0.2 source plist has SHA-256 `39e08df1ea50ad737fa89c0d322989bc753bc93d8540dbe826506204dcfb7631`. The build script copies it unchanged. The installed NMTrust executable and plist hashes were unavailable for comparison. NMTrustList has no executable. Its generated plist depends on the installed CDHashes, so the template cannot establish its runtime hash.

## Source and release status

The fork is based on [WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx). The reference build links `mtl_guc_70.bin`, `mtl_huc_gsc.bin` and `mtl_gsc_1.bin` from [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware) into XeGfx. Firmware is excluded here.

Before distributing builds, complete the clean-install userland tooling, and review the mixed licenses and the scope of the `LICENSE.i915` patent grant on macOS.

The [hardware notes](../README.md#tested-hardware) describe the separate audio and touchpad drivers. HDCP was off when these hashes were taken. They provide no evidence of protected playback.

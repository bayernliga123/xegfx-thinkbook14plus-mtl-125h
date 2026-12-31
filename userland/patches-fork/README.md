# Mesa and libdrm patches of this fork

| Patch | Base commit | Files |
|---|---|---|
| `mesa-anv-xegfx-fork.patch` | Mesa `bffd91947efc1932da99aca69fc540d6d4201b0c` (26.3.0-devel) | 253 |
| `libdrm-xegfx-fork.patch` | libdrm `b97cbde15c5c3abfe44d78e8f57139e50f612fec` (2.4.134) | 7 |

Each patch is complete: do not apply the ones in `../patches/` first.

## Apply and build

1. In a clean checkout of each base commit, run `git apply <patch>`.
2. Build libdrm with `../scripts/build_libdrm.sh` and the host tools `mesa_clc` and `vtn_bindgen2` with `../scripts/build_host_clc.sh`. `../BUILD.md` describes the folders. `../scripts/env.sh` names the macOS 15.5 SDK, `setup-mesa-anv.sh` the 15.4 SDK: change the line if you have another one.
3. In a folder that holds the Mesa tree as `source`, run `REPO=<this repository> bash setup-mesa-anv.sh`, set `SDKROOT` to the same SDK, then run `ninja -C build src/intel/vulkan/libvulkan_intel.dylib`.

## What the Mesa patch changes

| Part | Effect |
|---|---|
| macOS port | Futexes, anonymous files, the shader cache folder and the no-op `drm-shim` work on macOS. GEM objects are mapped through libdrm. The shader cache works inside app sandboxes and does not follow symbolic links. |
| Imported memory | Pages of a no-copy buffer are wired at import. If they are gone later, a blank object takes their place and the device is not lost. |
| Submission lists | IOSurface memory and the private fast clear memory of images are listed only with the command buffers that use them. With 1500 surfaces alive and 20 in use, one command buffer took 1.28 instead of 9.9 million CPU instructions. The Metal driver asks for this through private structures and `nvmtlCmdUseImages`. |
| Register allocation | Shaders that must spill compile faster: 5.0 s became about 1 s and 6.0 s became 1.2 s in two large compute shaders. |
| Barycentrics | Before Xe2 the hardware may start at any vertex of a triangle. The driver now puts the vertices in API order, except after geometry shaders. |
| Video | Fixes for H.264, HEVC, VP9 and AV1 decode and for the encoder, among them HEVC pictures with many slices, AV1 super-resolution, 10-bit AV1 encode, AV1 encode sizes that are not a multiple of 8, and temporal layers. |

Test switches: `ANV_LIST_CHECK=1` refuses a submission whose list lacks a buffer it uses (`ANV_LIST_CHECK_LOG=<file>` also writes a log), `ANV_FORCE_SLAB=1` turns the slab allocator on.

Since r115, 3D images of 16-byte texels with Tile64 use at most six levels in one mip tail.

## Compiler errors repaired here

Each one gave a wrong result without a message, unless the line says otherwise. **None of these repairs has been sent to Mesa.**

- `nir_opt_find_array_copies`: a swap of two arrays lost one of them, because a write to a whole array was not seen.
- `nir_opt_find_array_copies`: a copy used a source that another block had overwritten. Mesa has its own fix, `f11a048b`.
- `nir_opt_combine_stores`: a store to `v[i]` was reordered with a pending store to the same vector.
- `nir_opt_algebraic`: 64-bit left shift, lowered to 32 bits, by an amount of 32 or more.
- `nir_opt_algebraic`: a 16-bit division by more than 2^14 gave 0.
- `nir_opt_algebraic`: a 16-bit `unorm` value that was unpacked and multiplied back to an integer kept only its low 8 bits.
- `nir_opt_algebraic`: a 64-bit shift by -32 was removed.
- `nir_range_analysis`: the upper bound of a product that wraps was too small (unit test in the patch).
- `nir_normalize_cubemap_coords`: cube sampling with explicit gradients read the wrong mip level.
- `nir_loop_analyze`: wrong iteration counts for integers that wrap, rounded float steps and combined exit conditions. Of 9,600 generated loops about 370 were wrong before and none after (unit test in the patch).
- `brw_opt_cse`: a comparison was removed although its sources had changed since.
- `brw_inst::can_change_types`: a move into the accumulator changed its type and with it the extra bit.
- `brw_opt_cmod_propagation`: `saturate(x) == 0` was false for negative `x`.
- `brw_opt_cmod_propagation`: `-x < 0` was read as `x > 0`, which is wrong for the smallest integer.
- `brw_opt_copy_propagation`: negation and absolute value of 8-bit and 16-bit copies moved into a wider instruction, and into one of the same width (two repairs).
- `brw_from_nir`: an instruction folded into its user read a register that had been overwritten in between.
- `brw_nir`: scratch messages wider than one dword reached the data of other SIMD lanes.
- `brw_nir_lower_ray_queries`: the object space ray of a committed hit came from the wrong instance.
- `intel_nir_blockify_uniform_loads`: uniform loads aligned below 4 bytes became block loads, which ignore the low address bits.
- `brw_compile_fs`: the primitive id next to 16 or more varyings crashed the compiler.
- `nir_opt_loop_unroll`: nested loops over small arrays grew until a compile took minutes; the growth is now capped.

## Fixes taken from later Mesa versions

Since r114 the patch holds about 180 repairs from later Mesa versions. 25 of them were rewritten by hand for this tree. The first ones were:

`17e0d46b`, `d361fa5f`, `1de349c3`, `30eaefb9`, `3a260ae6`, `b674f36c`, `c9a875b5`, `8b053136`, `4aba0fec`, `d278d773`, `807e901f`, `ca234ccb`, `d05cf0de`, `1991790a`, `c52bc9a7`, `99c1fd04`, `3a8ab87f`, `da813a4f`, and further small fixes in `brw_opt_mac`, `brw_opt_combine_constants`, `nir_opcodes`, `nir_opt_algebraic`, `nir_lower_continue_constructs`, `nir_opt_shrink_vectors` and `spirv`.

# Fork note

This translator is a modified copy of metal2vulkan by Anees Iqbal, https://github.com/steelbrain/metal2vulkan,
licensed LGPL-3.0-or-later (see LICENSE and COPYING in this folder). Attribution is kept in `Cargo.toml` (`authors`)
and in the top-level NOTICE.

What changed: the crate is built here as the Metal-to-Vulkan translator of the NullMoth NVIDIA Metal driver, with the
changes that driver needs. The modifications are released under the same licence. The crate is not published
(`publish = false`) and its repository and homepage point at this project, so it does not read as the upstream crate.

The upstream commit this copy started from is not recorded here; add it when it is known.

## Changes since the state published with r84

- Block copies and clears keep every byte: partial elements, padding, unions, packed structs and records with bit fields.
- Pointers chosen at run time between buffers, local arrays, threadgroup arrays or constant tables keep their base and
  offset. An access through a pointer that cannot be modelled is refused; before, it could read 0 or lose a store.
- Buffers may be bound at any element or byte offset, and an index that leaves an inner row or vector goes on in the next.
- Integers of unusual width, wide integers and vectors of more than four elements translate; so do byte swaps, saturating
  arithmetic, bit counts and bit reversal at every width.
- Atomics: `atomic_float` on word buffers, atomics inside records, and atomics on 1D array textures.
- Textures: cube, depth and multisampled reads, run-time offsets, `min_lod_clamp`, storage textures at a computed mip
  level, and textures and samplers chosen at run time or kept in tables and argument buffers.
- Loops and switches that share blocks or are entered again keep their values and no longer run a shared block on every path.
- Precise math (`sin`, `cos`, `fma`, `fract`, `fmod`, `ldexp`, `asinh`, `acosh`) uses new, more accurate lowerings.
- Ray queries: directly bound acceleration structures, winding, untagged queries, intersection and visible function tables.
- Mesh, tessellation and fragment stages: the remaining mesh outputs, narrow control point fields, `[[stencil]]`,
  `[[barycentric_coord]]` and `raster_order_group`. Compute functions take every `stage_in` attribute format.
- Translation of large modules does less repeated work: parsed modules are shared and no retry runs twice on the same text.

The sample shaders under `tests/fixtures` that came with these changes were written for this project or made by its own
test generators.

## Tests

| Tests | Passed | Failed | Ignored |
|---|---|---|---|
| Unit tests in `translator` | 3,041 | 0 | 1 |
| Tests of `wrapper` | 127 | 0 | 4 |
| Integration tests in `translator/tests` | 187 | 36 | 0 |

34 of the 36 also fail with the source of the installed build. The other two are in `kernel_stage_in_layout`, which did
not compile there.

- 17 tests go through all public sample shaders and need more than the 5 they find here.
- 19 tests expect different output. It is not known yet whether they are outdated or the translator is wrong:
  `reflection_covers_declared_bindings`, `hwrt_rt_stages`, `must_fallback`, `gl_uniform_vector_loads`,
  `fragment_pull_interpolation`, `fragment_barycentric_coord`, `argument_buffer_wrapped_resource`,
  `reflection_describes_the_image_it_binds` and `kernel_stage_in_layout`.

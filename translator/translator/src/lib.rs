#![allow(clippy::too_many_arguments, clippy::type_complexity)]

pub mod air_intrinsics;
pub(crate) mod air_static_init;
pub mod as_shadow;
mod b78_tcg;
mod chosen_pointer;
mod large_memo;
mod construction;
mod dominators;
mod emission_order;
mod emit_sidecar;
mod emitted_effects;
pub mod env_vars;
mod fc_air_specialize;
mod fc_specialize;
pub(crate) mod float16;
pub mod fxhash;
mod idmap;
pub mod ift_runtime;
mod layout;
pub mod linked_functions;
pub mod mesh_lower;
pub mod meta;
pub mod native;
pub mod passes;
mod passthrough;
pub mod reflect;
pub(crate) mod slot_reaching;
mod spirv_binary;
mod spirv_module;
mod spirv_operand;
mod spirv_variable_ptr;
pub mod tools;
pub(crate) mod types;

pub use fc_air_specialize::specialize_air_function_constants;
pub use fc_specialize::{
    apply_function_constant_values, fc_spec_id, specialize_function_constant_bytes, specialize_function_constants,
    specialize_function_constants_as_spec_ids, specialize_function_constants_zero, SpecConstantEntry,
};
pub use passthrough::{
    translate_passthrough, translate_passthrough_specialized, translate_vertex_observer,
};

use crate::spirv_module::{load_bytes as load_owned_module, Module};
use native::ir::parse_cache::{same_text, ParseScope, Text};
use std::path::Path;

pub fn detect_stage(src: &str, tmp: &Path) -> Result<passes::Stage, String> {
    let ll = tools::air_to_sanitized_ll(src, tmp)?;
    if ll.contains("!air.vertex =") {
        Ok(passes::Stage::Vertex)
    } else if ll.contains("!air.fragment =") {
        Ok(passes::Stage::Fragment)
    } else if ll.contains("!air.kernel =") {
        Ok(passes::Stage::Kernel)
    } else {
        Err(
            "metal2vulkan: no !air.vertex/!air.fragment/!air.kernel stage metadata in module"
                .into(),
        )
    }
}

pub fn translate(src: &str, stage: passes::Stage, tmp: &Path) -> Result<Vec<u8>, String> {
    translate_with_options(src, stage, tmp, passes::TransformOptions::default())
}

pub fn translate_with_options(
    src: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    let (san_ll, datalayout) = tools::air_to_sanitized_ll_with_datalayout(src, tmp)?;
    let datalayout = datalayout
        .as_deref()
        .map(layout::AirDataLayout::parse)
        .transpose()?;
    translate_sanitized_native_with_options_and_layout(&san_ll, stage, tmp, options, datalayout)
}

pub fn translate_sanitized_native(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
) -> Result<Vec<u8>, String> {
    translate_sanitized_native_with_options(san_ll, stage, tmp, passes::TransformOptions::default())
}

/// Rewrites a tile function (implicit imageblock access) into a compute kernel that reads and writes the colour attachments
/// as storage images, one threadgroup per `tile`; see native/tile_imageblock.rs.
pub fn rewrite_tile_kernel(san_ll: &str, tile: [u32; 2], samples: u32) -> Result<String, String> {
    native::tile_imageblock::rewrite(san_ll, tile, samples)
}
pub const TILE_TEXTURE_BASE: u32 = native::tile_imageblock::TILE_TEXTURE_BASE;

/// The module in the one form that the passes on the text read; every entry from outside begins with it.
pub fn canonical_text(ll: &str) -> std::borrow::Cow<'_, str> {
    native::canonical::canonical(ll)
}

/// `canonical_text` for a caller inside `with_parse_cache`: kept there with the texts made from it.
pub fn canonical_text_cached(ll: &str) -> impl std::ops::Deref<Target = str> + '_ {
    native::canonical_air_text(ll)
}

/// Whether the cache of `with_parse_cache` outlives it on this thread, until another shader comes (see parse_cache).
pub fn keep_parse_cache(keep: bool) {
    native::ir::parse_cache::keep_for_next(keep);
}

fn lower_air_text_if_enabled(san_ll: &str) -> Text<'_> {
    native::lower_air_text(san_ll)
}

fn reject_unsupported_metal_linked_functions(san_ll: &str) -> Result<(), String> {
    // Reads of a function table are refused by the emitter, not here: a shader whose table is optional keeps the
    // read in a block that its constants switch off.
    if san_ll.contains(".MTL_VISIBLE_FN_REF") || san_ll.contains("!air.visible_function_references")
    {
        return Err(
            "native emitter: unsupported Metal visible function reference; dynamic linked \
             functions are not expressible in Logical SPIR-V"
                .into(),
        );
    }
    Ok(())
}

fn reject_function_constant_erased_effects(san_ll: &str, module: &Module) -> Result<(), String> {
    if !emitted_effects::air_declares_an_observable_write(san_ll) {
        return Ok(());
    }
    if emitted_effects::module_has_an_observable_effect(module) {
        return Ok(());
    }
    let mut unsupplied = meta::function_constants_without_a_supplied_value(san_ll);
    // one the shader asks about with `is_function_constant_defined` may stay unset: Metal then writes nothing too
    let asked: std::collections::HashSet<u32> = san_ll
        .lines()
        .filter(|line| line.contains("@air.is_function_constant_defined("))
        .filter_map(fc_specialize::fc_init_index)
        .collect();
    unsupplied.retain(|constant| !asked.contains(&constant.index));
    if unsupplied.is_empty() {
        return Ok(());
    }
    let named = unsupplied
        .iter()
        .take(4)
        .map(|constant| format!("{} (index {})", constant.name, constant.index))
        .collect::<Vec<_>>()
        .join(", ");
    Err(format!(
        "the entry writes a texture or a device buffer, but no write survived folding {} function \
         constant(s) the caller supplied no value for -- {named}. AIR declares no default for a \
         function constant, so the zero folded in its place is a value the shader never asked for; \
         emitting the module would silently do nothing where Metal writes",
        unsupplied.len(),
    ))
}

fn reject_imageblock_only_effects(san_ll: &str, module: &Module) -> Result<(), String> {
    if !emitted_effects::air_declares_an_imageblock_write(san_ll) {
        return Ok(());
    }
    if emitted_effects::module_has_an_observable_effect(module) {
        return Ok(());
    }
    Err(
        "the entry's only write is into an imageblock, which this translator stages in \
         per-invocation or per-threadgroup memory because Vulkan has no tile-resolve step; \
         emitting the module would hand a caller a dispatch that writes nothing where Metal \
         resolves the tile into its attachments"
            .to_string(),
    )
}

fn options_for_air(
    san_ll: &str,
    mut options: passes::TransformOptions,
) -> Result<passes::TransformOptions, String> {
    options
        .descriptor_layout
        .validate()
        .map_err(|error| error.to_string())?;
    if let Some(dispatch) = options.kernel_dispatch {
        dispatch.validate()?;
    }
    options.validate_runtime_samplers()?;
    options.validate_runtime_storage_images()?;
    if san_ll.contains("air.compile.denorms_disable") {
        options.denorm_flush_to_zero_f32 = true;
    }
    Ok(options)
}

#[derive(Clone)]
struct StageMeta {
    frag: Option<meta::FragMeta>,
    vert: Option<meta::VertMeta>,
    kern: Option<meta::KernMeta>,
    entry_name: Option<String>,
}

thread_local! {
    /// `parse_stage_meta` results for the translation in progress (`with_parse_cache`): reflection and translation read
    /// the same lowered text, and parsing its metadata again was 3-7% of translation time. Keyed by the whole text.
    static STAGE_META: std::cell::RefCell<Vec<(String, passes::Stage, StageMeta)>> =
        const { std::cell::RefCell::new(Vec::new()) };
}

fn parse_stage_meta(san_ll: &str, stage: passes::Stage) -> StageMeta {
    // a very large module's is kept from its translation for its reflection (large_memo)
    static LARGE: large_memo::LargeMemo<passes::Stage, StageMeta> = large_memo::LargeMemo::new();
    if large_memo::LargeMemo::<passes::Stage, StageMeta>::keeps(san_ll) {
        if let Some(m) = LARGE.get(san_ll, &stage) {
            return m;
        }
        let m = parse_stage_meta_uncached(san_ll, stage);
        LARGE.put(san_ll, stage, m.clone());
        return m;
    }
    if !native::ir::parse_cache::is_active() {
        return parse_stage_meta_uncached(san_ll, stage);
    }
    let hit = STAGE_META.with(|cache| {
        cache
            .borrow()
            .iter()
            .find(|(text, s, _)| *s == stage && same_text(text, san_ll))
            .map(|(_, _, m)| m.clone())
    });
    if let Some(m) = hit {
        return m;
    }
    let m = parse_stage_meta_uncached(san_ll, stage);
    STAGE_META.with(|cache| {
        let mut cache = cache.borrow_mut();
        cache.push((san_ll.to_owned(), stage, m.clone()));
    });
    m
}

fn parse_stage_meta_uncached(san_ll: &str, stage: passes::Stage) -> StageMeta {
    match stage {
        passes::Stage::Fragment => {
            let (frag, entry_name) = meta::parse_air_fragment_meta_with_entry(san_ll);
            StageMeta {
                frag,
                vert: None,
                kern: None,
                entry_name,
            }
        }
        passes::Stage::Vertex => {
            let (vert, entry_name) = meta::parse_air_vertex_meta_with_entry(san_ll);
            StageMeta {
                frag: None,
                vert,
                kern: None,
                entry_name,
            }
        }
        passes::Stage::Kernel => {
            let (kern, entry_name) = meta::parse_air_kernel_meta_with_entry(san_ll, false);
            StageMeta {
                frag: None,
                vert: None,
                kern,
                entry_name,
            }
        }
    }
}

fn stage_buffer_layouts<'a>(
    stage: passes::Stage,
    frag: Option<&'a meta::FragMeta>,
    vert: Option<&'a meta::VertMeta>,
    kern: Option<&'a meta::KernMeta>,
) -> Option<&'a crate::fxhash::HashMap<u32, meta::AirType>> {
    match stage {
        passes::Stage::Fragment => frag.map(|meta| &meta.buffer_layouts),
        passes::Stage::Vertex => vert.map(|meta| &meta.buffer_layouts),
        passes::Stage::Kernel => kern.map(|meta| &meta.buffer_layouts),
    }
}

fn is_runtime_storage_image_binding(binding: &reflect::ResourceBinding, metal_index: u32) -> bool {
    binding.metal_index == metal_index
        && (binding.kind == reflect::ResourceKind::StorageImage
            || matches!(
                binding.kind,
                reflect::ResourceKind::TextureArray
                    | reflect::ResourceKind::EmbeddedArgBufferTexture
            ) && binding.access == Some(reflect::ResourceAccess::Storage))
}

// Metadata describes record zero. For standalone reflection ask the emitter for the
// same folded offsets that the interface pass sees, without finishing the shader.
fn reflected_record_resources(ll: &str, meta: &StageMeta) -> Result<emit_sidecar::RecordResources, String> {
    let (textures, samplers, arrays, sizes, layouts) = if let Some(m) = &meta.kern {
        (&m.embedded_textures, &m.embedded_samplers, &m.embedded_arrays, &m.buffer_type_sizes, &m.buffer_layouts)
    } else if let Some(m) = &meta.frag {
        (&m.embedded_textures, &m.embedded_samplers, &m.embedded_arrays, &m.buffer_type_sizes, &m.buffer_layouts)
    } else if let Some(m) = &meta.vert {
        (&m.embedded_textures, &m.embedded_samplers, &m.embedded_arrays, &m.buffer_type_sizes, &m.buffer_layouts)
    } else {
        return Ok(Default::default());
    };
    if arrays.is_empty()
        && !textures.iter().any(|t| t.storage_format.is_some() || !reflect::bindless_fixed_fields_on()) {
        return Ok(Default::default());
    }
    let name = meta.entry_name.as_deref();
    let emitted = match native::emit_vulkan_spirv_pre_lowered_with_sidecar(
        ll, meta.kern.as_ref(), name, Some(layouts),
    ) {
        Ok(emitted) => emitted,
        // The caller simplifies the module and asks again.
        Err(error) if refusals_allowed().is_some() => return Err(format!("{error}; {STOPPED}")),
        // As for the address table, retain the metadata answer if emission fails.
        Err(_) => return Ok(Default::default()),
    };
    let Some(entry) = passes::find_entry_index(&emitted.module, name) else {
        return Ok(Default::default());
    };
    passes::record_resources(&emitted.module.functions[entry], &emitted.sidecar, textures, samplers, arrays, sizes)
}

fn build_reflection(
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    record_resources: &emit_sidecar::RecordResources,
    options: &passes::TransformOptions,
) -> Result<reflect::ShaderReflection, String> {
    if let Some(dispatch) = options.kernel_dispatch {
        dispatch.validate()?;
    }
    if !matches!(stage, passes::Stage::Kernel) && options.kernel_dispatch.is_some() {
        return Err("kernel dispatch bounds are only valid for kernel stages".to_string());
    }
    let mut reflection = match stage {
        passes::Stage::Fragment => {
            reflect::ShaderReflection::from_fragment(&frag.cloned().unwrap_or_default(), entry_name)
        }
        passes::Stage::Vertex => {
            reflect::ShaderReflection::from_vertex(&vert.cloned().unwrap_or_default(), entry_name)
        }
        passes::Stage::Kernel => reflect::ShaderReflection::from_kernel(
            &kern.cloned().unwrap_or_default(),
            entry_name,
            options.kernel_local_size,
        ),
    };
    reflect::append_embedded_resources(&mut reflection.bindings, &record_resources.textures, &record_resources.samplers, &[]);
    if matches!(stage, passes::Stage::Kernel) {
        reflection.kernel_dispatch = Some(
            options
                .kernel_dispatch
                .unwrap_or_else(reflect::KernelDispatch::safe_default),
        );
    }
    let runtime_sampler_indices = reflection
        .bindings
        .iter()
        .filter(|binding| binding.kind == reflect::ResourceKind::Sampler)
        .map(|binding| binding.metal_index)
        .collect::<std::collections::BTreeSet<_>>();
    reflection.runtime_sampler_specializations = options
        .runtime_sampler_states
        .iter()
        .copied()
        .enumerate()
        .filter_map(|(metal_index, state)| {
            let metal_index = u32::try_from(metal_index).ok()?;
            if !runtime_sampler_indices.contains(&metal_index) {
                return None;
            }
            Some(reflect::RuntimeSamplerSpecialization {
                metal_index,
                state: state?,
            })
        })
        .collect();
    for (metal_index, state) in options
        .runtime_storage_image_states
        .iter()
        .copied()
        .enumerate()
        .filter_map(|(metal_index, state)| Some((u32::try_from(metal_index).ok()?, state?)))
    {
        let mut applied = false;
        let spirv_format = state.format.explicit_format();
        for binding in reflection
            .bindings
            .iter_mut()
            .filter(|binding| is_runtime_storage_image_binding(binding, metal_index))
        {
            applied = true;
            if let Some(shape) = binding.texture_shape.as_mut() {
                shape.storage_format = spirv_format;
            }
        }
        if !applied {
            continue;
        }
        reflection.runtime_storage_image_specializations.push(
            reflect::RuntimeStorageImageSpecialization {
                metal_index,
                state,
                spirv_format,
            },
        );
    }
    reflection.apply_descriptor_layout(options.descriptor_layout)?;
    Ok(reflection)
}

fn validate_reflected_runtime_storage_images(
    reflection: &reflect::ShaderReflection,
    options: &passes::TransformOptions,
) -> Result<(), String> {
    for (metal_index, state) in options
        .runtime_storage_image_states
        .iter()
        .copied()
        .enumerate()
        .filter_map(|(metal_index, state)| Some((u32::try_from(metal_index).ok()?, state?)))
    {
        let specialized = reflection
            .runtime_storage_image_specializations
            .iter()
            .any(|specialization| specialization.metal_index == metal_index);
        if !specialized {
            return Err(format!(
                "runtime storage image {metal_index}: no reflected storage-image binding exists for runtime format {:?}",
                state.format
            ));
        }
        let runtime_component = state.format.component();
        for binding in reflection
            .bindings
            .iter()
            .filter(|binding| is_runtime_storage_image_binding(binding, metal_index))
        {
            let Some(shape) = binding.texture_shape else {
                return Err(format!(
                    "runtime storage image {metal_index}: reflected storage-image binding has no texture shape"
                ));
            };
            if shape.component != runtime_component {
                return Err(format!(
                    "runtime storage image {metal_index}: AIR texels are {:?}, but runtime format {:?} is {runtime_component:?}",
                    shape.component, state.format
                ));
            }
        }
    }
    Ok(())
}

pub fn translate_sanitized_native_with_options(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: datalayout parse start");
    }
    let datalayout = layout::AirDataLayout::from_ir(san_ll)?;
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: datalayout parse complete");
    }
    translate_sanitized_native_with_options_and_layout(san_ll, stage, tmp, options, datalayout)
}

pub fn translate_sanitized_native_specialized_with_options(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    function_constants: &[(u32, Vec<u8>)],
) -> Result<Vec<u8>, String> {
    let datalayout = layout::AirDataLayout::from_ir(san_ll)?;
    let specialized =
        fc_air_specialize::specialize_air_function_constants(san_ll, function_constants)?;
    translate_sanitized_native_with_options_and_layout(
        specialized.as_ref(),
        stage,
        tmp,
        options,
        datalayout,
    )
}

pub fn translate_sanitized_native_specialized_reflected_with_options(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    function_constants: &[(u32, Vec<u8>)],
) -> Result<(Vec<u8>, reflect::ShaderReflection), String> {
    let datalayout = layout::AirDataLayout::from_ir(san_ll)?;
    let specialized =
        fc_air_specialize::specialize_air_function_constants(san_ll, function_constants)?;
    translate_sanitized_native_reflected_with_layout(
        specialized.as_ref(),
        stage,
        tmp,
        options,
        datalayout,
    )
}

pub fn translate_sanitized_native_owned_with_options(
    san_ll: String,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    let datalayout = layout::AirDataLayout::from_ir(&san_ll)?;
    native::validate_chosen_texture_heap(&san_ll, options.no_bindless_storage)?;
    let lowered = native::lower_air_text_owned(san_ll);
    translate_sanitized_native_pre_lowered_with_layout(&lowered, stage, tmp, options, datalayout)
}

fn translate_sanitized_native_with_options_and_layout(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    datalayout: Option<layout::AirDataLayout>,
) -> Result<Vec<u8>, String> {
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: AIR pre-lowering start");
    }
    native::validate_chosen_texture_heap(san_ll, options.no_bindless_storage)?;
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: AIR pre-lowering complete");
    }
    translate_sanitized_native_pre_lowered_with_layout(san_ll, stage, tmp, options, datalayout)
}

fn translate_sanitized_native_pre_lowered_with_layout(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    datalayout: Option<layout::AirDataLayout>,
) -> Result<Vec<u8>, String> {
    reject_unsupported_metal_linked_functions(san_ll)?;
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: stage metadata parse start");
    }
    let stage_meta = parse_stage_meta(san_ll, stage);
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: stage metadata parse complete");
    }
    let options = options_for_air(san_ll, options)?;
    if env_vars::retry_debug() {
        eprintln!("[retry-debug] translate: construction core start");
    }
    translate_sanitized_with_meta(
        san_ll,
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        tmp,
        options,
        datalayout,
    )
}

pub fn translate_sanitized_native_linked_with_options(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    linkage: &linked_functions::LinkedFunctionLinkage,
) -> Result<Vec<u8>, String> {
    let specialized = specialize_linked_module(san_ll, stage, linkage)?;
    translate_sanitized_native_with_options(&specialized, stage, tmp, options)
}

pub fn specialize_linked_module(
    san_ll: &str,
    stage: passes::Stage,
    linkage: &linked_functions::LinkedFunctionLinkage,
) -> Result<String, String> {
    let stage_name = match stage {
        passes::Stage::Kernel => "kernel",
        passes::Stage::Vertex => "vertex",
        passes::Stage::Fragment => "fragment",
    };
    let entry_name = meta::entry_name(san_ll, stage_name)
        .ok_or_else(|| format!("linked translation found no AIR {stage_name} entry"))?;
    let specialized =
        linked_functions::specialize_visible_function_tables(san_ll, &entry_name, linkage)?;
    let specialized =
        linked_functions::specialize_visible_function_references(&specialized, linkage)?;
    let specialized = linked_functions::specialize_opaque_triangle_intersection_tables(
        &specialized,
        &entry_name,
        linkage,
    )?;
    Ok(specialized)
}

pub fn specialize_runtime_table_module(
    san_ll: &str,
    stage: passes::Stage,
    references: Vec<linked_functions::LinkedFunctionReference>,
    candidates: &[(String, String)],
) -> Result<String, String> {
    let stage_name = match stage {
        passes::Stage::Kernel => "kernel",
        passes::Stage::Vertex => "vertex",
        passes::Stage::Fragment => "fragment",
    };
    let entry_name = meta::entry_name(san_ll, stage_name)
        .ok_or_else(|| format!("runtime-table link found no AIR {stage_name} entry"))?;
    let mut text = if san_ll.contains("@air.intersect.") || san_ll.contains("@air.intersect(") {
        ift_runtime::rewrite_runtime_intersection_tables(san_ll, &entry_name, candidates)?
    } else {
        san_ll.to_owned()
    };
    let entries: Vec<linked_functions::LinkedFunction> = candidates
        .iter()
        .enumerate()
        .map(
            |(k, (symbol, module_ll))| linked_functions::LinkedFunction {
                index: k as u32 + 1,
                symbol: symbol.clone(),
                module_ll: module_ll.clone(),
            },
        )
        .collect();
    // All runtime tables in this stage use the same function numbers. The pointer alone
    // selects the storage, even when direct and argument-buffer tables are mixed.
    let linkage = linked_functions::LinkedFunctionLinkage {
        visible_references: references,
        visible_tables: (!entries.is_empty())
            .then(|| linked_functions::LinkedFunctionTable {
                parameter_index: linked_functions::TABLE_FROM_BODY,
                size: entries.len() as u32 + 1,
                entries,
            })
            .into_iter()
            .collect(),
        intersection_tables: Vec::new(),
    };
    let _dedupe = linked_functions::DedupeDependencies::on();
    // Direct references are closed in one pass. Each further round must reach a new candidate.
    for _ in 0..=candidates.len() + 1 {
        let rewritten =
            linked_functions::rewrite_runtime_table_lookups(&text)?;
        text = specialize_linked_module(&rewritten, stage, &linkage)?;
        // Without linked functions the look-ups stay: the emitter refuses them, except in a block that never runs.
        // A shader with an optional table has such blocks, and its constants are not known here.
        if candidates.is_empty() || !linked_functions::has_visible_table_read(&text) {
            linked_functions::reject_runtime_recursion(&text, &entry_name)?;
            return Ok(text);
        }
    }
    Err("could not link all visible function-table reads".into())
}

pub fn translate_sanitized_native_linked_specialized_with_options(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    linkage: &linked_functions::LinkedFunctionLinkage,
    function_constants: &[(u32, Vec<u8>)],
) -> Result<Vec<u8>, String> {
    let specialized = specialize_linked_module(san_ll, stage, linkage)?;
    translate_sanitized_native_specialized_with_options(
        &specialized,
        stage,
        tmp,
        options,
        function_constants,
    )
}

pub fn translate_sanitized_native_linked_specialized_reflected_with_options(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    linkage: &linked_functions::LinkedFunctionLinkage,
    function_constants: &[(u32, Vec<u8>)],
) -> Result<(Vec<u8>, reflect::ShaderReflection), String> {
    let specialized = specialize_linked_module(san_ll, stage, linkage)?;
    translate_sanitized_native_specialized_reflected_with_options(
        &specialized,
        stage,
        tmp,
        options,
        function_constants,
    )
}

pub fn translate_reflected(
    src: &str,
    stage: passes::Stage,
    tmp: &Path,
) -> Result<(Vec<u8>, reflect::ShaderReflection), String> {
    translate_reflected_with_options(src, stage, tmp, passes::TransformOptions::default())
}

pub fn translate_reflected_with_options(
    src: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
) -> Result<(Vec<u8>, reflect::ShaderReflection), String> {
    let (san_ll, datalayout) = tools::air_to_sanitized_ll_with_datalayout(src, tmp)?;
    let parsed_datalayout = datalayout
        .as_deref()
        .map(layout::AirDataLayout::parse)
        .transpose()?;
    let (spv, mut reflection) = translate_sanitized_native_reflected_with_layout(
        &san_ll,
        stage,
        tmp,
        options,
        parsed_datalayout,
    )?;
    reflection.datalayout = datalayout;
    Ok((spv, reflection))
}

pub fn reflect_sanitized(
    san_ll: &str,
    stage: passes::Stage,
    requested: passes::TransformOptions,
) -> Result<reflect::ShaderReflection, String> {
    let _scope = ParseScope::enter();
    let input = san_ll;
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    let stage_meta = parse_stage_meta(san_ll, stage);
    let options = options_for_air(san_ll, requested)?;
    let mut reflection = build_reflection(
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        &reflected_record_resources(san_ll, &stage_meta)?,
        &options,
    )?;
    validate_reflected_runtime_storage_images(&reflection, &options)?;
    reflection.function_constants = meta::parse_function_constants(san_ll);
    reflection.refine_buffer_access_from_entry(san_ll);
    reflection.add_static_samplers(san_ll)?;
    let queries_structure = reflection
        .bindings
        .iter()
        .any(|b| b.kind == reflect::ResourceKind::AccelerationStructureShadow)
        && san_ll.lines().any(|line| {
            line.contains("call ")
                && (line.contains("@air.intersect")
                    || (line.contains("@air.reset_") && line.contains("_intersection_query")))
        });
    let needs_device_addresses = stage == passes::Stage::Kernel
        && native::requires_device_address_model_for_pre_lowered_source(
            san_ll,
            stage_meta.kern.as_ref(),
            stage_meta.entry_name.as_deref(),
        );
    if queries_structure || needs_device_addresses {
        reflection.add_buffer_address_table()?;
    } else if pointer_table_retry_may_run(
        san_ll,
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
    ) {
        // Only emission knows whether the first pass refuses the module and the retry takes it, so ask the emitter.
        // A module it cannot translate keeps the metadata answer.
        let asked = translate_sanitized_native_reflected(input, stage, Path::new(""), requested);
        if let Err(error) = &asked {
            if refusals_allowed().is_some() {
                return Err(if error.contains(STOPPED) { error.clone() } else { format!("{error}; {STOPPED}") });
            }
        }
        if let Ok((_, translated)) = asked {
            reflection.bindings.extend(
                translated
                    .bindings
                    .into_iter()
                    .filter(|b| b.kind == reflect::ResourceKind::BufferAddressTable),
            );
        }
    }
    reflection.validate_descriptor_abi()?;
    Ok(reflection)
}

/// The modules `local_table_bda_retry` can turn to device addresses.
fn pointer_table_retry_may_run(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
) -> bool {
    san_ll.contains("alloca")
        && native::classify_local_device_pointer_table(san_ll, kern, entry_name).is_some_and(|t| {
            t.has_table && !t.stores_non_device_pointer && (t.requires_bda || t.has_helpers)
        })
}

/// Fast metadata-only scan returning sorted, deduplicated Metal indices of float storage-image /
/// storage-texture bindings without running `requires_device_address_model` or IR parsing.
pub fn float_storage_image_indices(san_ll: &str, stage: passes::Stage) -> Vec<usize> {
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    let stage_meta = parse_stage_meta(san_ll, stage);
    let Ok(options) = options_for_air(san_ll, passes::TransformOptions::default()) else {
        return Vec::new();
    };
    let Ok(reflection) = build_reflection(
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        &reflected_record_resources(san_ll, &stage_meta).unwrap_or_default(),
        &options,
    ) else {
        return Vec::new();
    };
    let mut idx: Vec<usize> = reflection
        .bindings
        .iter()
        .filter(|b| {
            (b.kind == reflect::ResourceKind::StorageImage
                || (matches!(
                    b.kind,
                    reflect::ResourceKind::TextureArray
                        | reflect::ResourceKind::EmbeddedArgBufferTexture
                ) && b.access == Some(reflect::ResourceAccess::Storage)))
                && b.texture_shape
                    .as_ref()
                    .is_some_and(|t| matches!(t.component, meta::TextureComponent::Float))
        })
        .filter_map(|b| usize::try_from(b.metal_index).ok())
        .collect();
    idx.sort_unstable();
    idx.dedup();
    idx
}

/// Fast metadata-only precheck for whether `reflect_sanitized(san_ll, stage, Default::default())`
/// can possibly expose any float storage-image / storage-texture binding.
/// Avoids running `requires_device_address_model_for_source` (and its IR parse) when false.
pub fn has_float_storage_image_bindings(san_ll: &str, stage: passes::Stage) -> bool {
    !float_storage_image_indices(san_ll, stage).is_empty()
}

pub fn reflect_sanitized_specialized(
    san_ll: &str,
    stage: passes::Stage,
    options: passes::TransformOptions,
    function_constants: &[(u32, Vec<u8>)],
) -> Result<reflect::ShaderReflection, String> {
    let specialized =
        fc_air_specialize::specialize_air_function_constants(san_ll, function_constants)?;
    reflect_sanitized(specialized.as_ref(), stage, options)
}

pub fn translate_sanitized_native_reflected(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
) -> Result<(Vec<u8>, reflect::ShaderReflection), String> {
    let datalayout = layout::AirDataLayout::from_ir(san_ll)?;
    translate_sanitized_native_reflected_with_layout(san_ll, stage, tmp, options, datalayout)
}

fn translate_sanitized_native_reflected_with_layout(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
    options: passes::TransformOptions,
    datalayout: Option<layout::AirDataLayout>,
) -> Result<(Vec<u8>, reflect::ShaderReflection), String> {
    native::validate_chosen_texture_heap(san_ll, options.no_bindless_storage)?;
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    reject_unsupported_metal_linked_functions(san_ll)?;
    let stage_meta = parse_stage_meta(san_ll, stage);
    let options = options_for_air(san_ll, options)?;
    passes::validate_kernel_dispatch_options(stage, options)?;
    let finished = texture_choice_retry(san_ll, |san_ll| translate_sanitized_with_meta_prevalidated_carrier(
        san_ll,
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        tmp,
        options,
        datalayout.clone(),
    ))?;
    let mut reflection = build_reflection(
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        &finished.record_resources,
        &options,
    )?;
    validate_reflected_runtime_storage_images(&reflection, &options)?;
    reflection.function_constants = meta::parse_function_constants(san_ll);
    reflection.refine_buffer_access_from_entry(san_ll);
    reflection.add_static_samplers(san_ll)?;
    reflection.validate_descriptor_abi()?;
    reflection.report_ray_instance_user_id_table(finished.ray_instance_user_id_table_binding)?;
    reflection.reconcile_buffer_address_table(&finished.module);
    reflection.fragment_sample_positions =
        finished
            .fragment_sample_positions
            .then_some(reflect::SamplePositionPushConstantRange {
                offset: 96,
                size: 64,
                positions: 8,
                stride: 8,
            });
    reflection.report_synthesized_placeholders(
        &finished.module,
        &finished.placeholder_descriptor_bindings,
    );
    reflection.reconcile_texture_shapes(&finished.module);
    reflection.retract_unbound_static_samplers(&finished.module);
    reflection.add_buffer_footprints(&finished.module)?;
    reflection.validate_descriptor_abi()?;
    Ok((finished.bytes, reflection))
}

pub fn translate_native_no_retry(san_ll: &str, stage: passes::Stage) -> Result<Vec<u8>, String> {
    let lowered = lower_air_text_if_enabled(san_ll);
    reject_unsupported_metal_linked_functions(&lowered)?;
    let stage_meta = parse_stage_meta(&lowered, stage);
    translate_native_no_retry_with_meta(
        &lowered,
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
    )
}

pub fn translate_native_no_retry_with_options(
    san_ll: &str,
    stage: passes::Stage,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    native::validate_chosen_texture_heap(san_ll, options.no_bindless_storage)?;
    let lowered = lower_air_text_if_enabled(san_ll);
    reject_unsupported_metal_linked_functions(&lowered)?;
    let stage_meta = parse_stage_meta(&lowered, stage);
    emit_finish_primary_module(
        &lowered,
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        options,
    )
    .map(|finished| finished.bytes)
}

/// An acceleration structure the entry stores into a local object (VFX's `Raytracer { constants, accel, table }`) and
/// a helper loads back cannot cross the call, so the ray-query lowering, which runs after emission, finds it "defined
/// nowhere" and refuses the pipeline. Inlining the helpers puts the load next to the store; the translation then runs
/// once more on the inlined module. Measured on VFX (macOS 26.7.1): vfx_ray_tracer and eight other RT kernels were
/// refused this way, and loginwindow and SecurityAgent divided by the thread count of the nil pipeline in a loop
/// (#624, #569). Only that refusal retries, and only when the inliner changed the module.
/// The refusals that mean a value could not cross a helper call: an acceleration structure kept in a local object
/// (VFX's RT kernels), and a texture or device pointer a helper returns, which comes back as a bare 64-bit handle
/// (VFX's pbr_fragment and particle fragment shaders: "SampledImage ... inconsistent" with an i64 image operand, and an
/// access chain whose base is an i64). Measured on VFX (macOS 26.7.1): LLVM's inliner on the same modules makes all
/// of them translate and validate.
fn needs_helper_inline(error: &str) -> bool {
    (error.contains("ray query: the acceleration structure operand") && error.contains("has no definition"))
        || error.contains("owned SampledImage image, sampler, and result types are inconsistent")
        || (error.contains("violates its access-chain contract") && error.contains("(TypeInt 64 0), which is not a pointer type"))
}

fn ray_query_inline_retry<T>(san_ll: &str, first: Result<T, String>, again: impl FnOnce(&str) -> Result<T, String>) -> Result<T, String> {
    match first {
        Err(error) if needs_helper_inline(&error) => {
            match native::inline_all_internal_calls_for_retry(san_ll) {
                Some(inlined) => again(&inlined).map_err(|second| format!("{error}; with the helpers inlined: {second}")),
                None => Err(error),
            }
        }
        other => other,
    }
}

/// What ends a translation after [`stop_after_refusals`].
const STOPPED: &str = "stopped here for the caller to simplify the module";

thread_local! { static STOP_AFTER: std::cell::Cell<usize> = const { std::cell::Cell::new(0) }; }

/// The next translations on this thread end with the error of attempt number `refusals` when that many were refused (0: they
/// try everything). For a caller that can simplify the module itself: the rewrites of a large one take longer than that.
pub fn stop_after_refusals(refusals: usize) {
    STOP_AFTER.with(|c| c.set(refusals));
}

/// The number given to [`stop_after_refusals`], if any.
pub(crate) fn refusals_allowed() -> Option<usize> {
    Some(STOP_AFTER.with(|c| c.get())).filter(|&limit| limit != 0)
}

/// Refusals about what the caller supplies (linked functions, constant values). No rewrite of the text helps, and each
/// retry of a large module costs seconds.
fn needs_the_caller(error: &str) -> bool {
    // No rewrite removes a live call, so a later attempt that got as far as this ends the chain too.
    if ["is called on a live path but no linked function supplies it", "unlinked Metal visible function table call", STOPPED]
        .iter().any(|msg| error.contains(msg))
    {
        return true;
    }
    // Later attempts append their own errors. Only the original refusal matters here.
    let primary = error.split_once("; ").map_or(error, |(first, _)| first);
    [
        "unsupported Metal visible function reference", ".MTL_UNRESOLVED_VISIBLE_FN",
        "no write survived folding", "the module has no MTL_FC_INIT global",
        "of the driver's heap (set ",
    ].iter().any(|msg| primary.contains(*msg))
}

/// A pointer phi can survive emission and fail only when the final CFG is checked, so this goes last.
fn indexed_merge_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    // Later construction attempts append their own errors. Only the original refusal matters here.
    let primary = error.split_once("; ").map_or(error.as_str(), |(first, _)| first);
    if [
        "unterminated function", "unterminated switch", "unterminated quoted symbol",
        "unmatched params in ", "without function name", "no function definitions found",
        "malformed parameter name", "parameter has no SSA name", "unmatched byval type",
        "malformed global:", "malformed quoted symbol", "malformed metadata", "parse error",
        "unresolved external function", "unresolved external shader function", "unknown callee @",
        "unknown metadata", "unknown AIR metadata", "unknown LLVM metadata",
    ].iter().any(|msg| primary.contains(*msg)) {
        return Err(error);
    }
    let pass = if all_bda_on() { "offset_merges_bda" } else { "offset_merges" };
    let Some(indexed) = native::ir::parse_cache::rewrite_pass(pass, san_ll, native::offset_pointer_merges) else { return Err(error) };
    again(&indexed).map_err(|retry| format!("{error}; with indexed pointer merges: {retry}"))
}

/// Rewrites that only refused modules need: byte addressing for a store narrower than its pointer's step and for a buffer
/// seen as rows of other elements, and
/// pointer slots chosen at run time read arm by arm. Tried first they would slow down modules that translate without them.
fn wider_memory_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if wider_memory_on()
        || !["owned Store violates its pointer-pointee", "owned Load violates its pointer-pointee", "has no unique reaching store", "pointer placeholder from a local slot", "needs distinct access paths",
            "unresolved external shader function: llvm.memcpy.p1."]
            .iter()
            .any(|msg| error.contains(msg))
    {
        return Err(error);
    }
    // The added line keeps the caches, which are keyed by text, from serving the first attempt's answers.
    with_wider_memory(|| again(&format!("{san_ll}\n; wider memory\n")))
        .map_err(|retry| format!("{error}; with wider memory: {retry}"))
}

/// A pointer chosen between separate thread variables has no one variable to be an offset into. Only refused modules
/// pay: the variables a choice names become elements of one array and translation runs once more. A choice inside a
/// helper, on its parameters, is seen once the helpers are inlined.
fn chosen_local_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    let legacy = [
        "needs distinct access paths", "has differing structural sources", "pointer placeholder",
        "pointer icmp lacks a common base", "has another root than an earlier pointer phi", "pointer merge pointee mismatch",
    ].iter().any(|msg| error.contains(msg));
    let table = error.contains("cannot reinterpret load to non-bitcastable result Ptr(0)") && san_ll.contains(" x ptr]");
    let copy = error.contains("word pointer requested for byte storage") && san_ll.contains("@llvm.memcpy.");
    let group = error.contains("violates its access-chain contract") && san_ll.contains("ptr addrspace(3)")
        && san_ll.contains("@llvm.memcpy.");
    if needs_the_caller(&error) || !(legacy || table || copy || group) {
        return Err(error);
    }
    // Keep even the old retry's successful modules byte-stable, including its inlined variant.
    let inlined = std::cell::OnceCell::new();
    let mut failure = error;
    for indexed in [false, true] {
        if !indexed && !legacy { continue; }
        let attempt = |ll: &str| native::join_chosen_locals(ll, indexed).map(|joined| again(&joined));
        let result = match attempt(san_ll) {
            Some(Ok(done)) => return Ok(done),
            first => inlined.get_or_init(|| native::inline_all_internal_calls_ungated(san_ll))
                .as_deref().and_then(attempt).or(first),
        };
        match result {
            Some(Ok(done)) => return Ok(done),
            Some(Err(retry)) => failure.push_str(&format!("; with chosen locals joined: {retry}")),
            None => {}
        }
    }
    Err(failure)
}

/// An index range that leaves its struct member (emitter/functions.rs).
pub(crate) const MEMBER_WALK: &str = "past struct member length";

/// The range of an index is what it could be, not what it is. When no attempt accepts the shader, refuse only the
/// walks that a loop certainly makes.
fn loose_walks_retry<T>(run: impl Fn() -> Result<T, String>) -> Result<T, String> {
    let first = run();
    match &first {
        Err(error) if error.contains(MEMBER_WALK) && !needs_the_caller(error) && !loose_walks_on() => with_loose_walks(run).or(first),
        _ => first,
    }
}

#[derive(Clone, Copy, PartialEq)]
enum LargeTrees {
    Plan,
    Skip,
    Skipped,
}

/// Planning a construct tree over thousands of blocks takes minutes and seldom ends in one that keeps a SIMD group
/// together, while the nest relooper takes such a function in seconds. The tree is planned only when no attempt does
/// without.
fn large_trees_retry<T>(run: impl Fn() -> Result<T, String>) -> Result<T, String> {
    struct Guard(LargeTrees);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = LARGE_TREES.try_with(|c| c.set(self.0));
        }
    }
    let _guard = Guard(LARGE_TREES.with(|c| c.replace(LargeTrees::Skip)));
    let first = run();
    if first.as_ref().map_or_else(|error| needs_the_caller(error), |_| true) || LARGE_TREES.with(|c| c.get()) != LargeTrees::Skipped {
        return first;
    }
    LARGE_TREES.with(|c| c.set(LargeTrees::Plan));
    run()
}

/// Whether the construct tree of a large function with a convergent call is planned; asked only for such a function.
pub(crate) fn plans_large_trees() -> bool {
    LARGE_TREES.with(|c| {
        if c.get() != LargeTrees::Plan {
            c.set(LargeTrees::Skipped);
        }
        c.get() == LargeTrees::Plan
    })
}

/// A helper compiled for a `constant` buffer that is given a table of the program: in its caller the table is visible.
fn helper_table_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if !error.contains("violates its access-chain contract") {
        return Err(error);
    }
    let Some(ll) = native::inline_all_internal_calls_ungated(san_ll) else { return Err(error) };
    again(&ll).map_err(|second| {
        if env_vars::retry_debug() {
            eprintln!("[retry-debug] table read in the caller: {second}");
        }
        error
    })
}

/// Records copied as one integer, and constant tables of padded records: see `native/padded_copies.rs`.
fn padded_copies_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if needs_the_caller(&error)
        || !["non-bitcastable", "violates its access-chain contract", "owned Load violates its pointer-pointee",
            "steps out of a struct member", "escapes a load", "constant table GEP type mismatch", "index can reach", "struct GEP index",
            "unresolved external shader function: llvm.memcpy.", "is called with conflicting constant byte offsets"]
            .iter()
            .any(|msg| error.contains(msg))
    {
        return Err(error);
    }
    let rewritten = native::ir::parse_cache::rewrite_pass("padded_copies", san_ll, native::padded_copies);
    let ll = rewritten.as_deref().unwrap_or(san_ll);
    let attempt = |ll: &str| {
        // No cache that is keyed by the text holds an answer that depends on this mode.
        with_record_words(|| {
            let next = wider_memory_retry(ll, again(ll), &again);
            byte_locals_retry(ll, next, &again)
        })
    };
    attempt(ll)
        // Only what is still refused has its constant tables read member by member.
        .or_else(|second| match native::ir::parse_cache::rewrite_pass("constant_reads", ll, native::constant_reads) {
            Some(ll) => attempt(&ll).map_err(|third| format!("{second}; with constant reads by member: {third}")),
            None => Err(second),
        })
        // A helper that got two places of one buffer, or a chosen table: in its caller both are visible.
        .or_else(|third| match native::inline_all_internal_calls_ungated(ll) {
            Some(ll) => attempt(&ll).map_err(|fourth| format!("{third}; with the helpers inlined: {fourth}")),
            None => Err(third),
        })
        .map_err(|retry| format!("{error}; with records copied by member: {retry}"))
}

/// Samplers read from a table, a record or a local array: see `native/sampler_memory.rs`.
fn sampler_memory_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if needs_the_caller(&error) {
        return Err(error);
    }
    let attempt = |ll: &str| native::resolve_sampler_memory(ll).map(|ll| again(&ll));
    let as_written = attempt(san_ll);
    if let Some(Ok(done)) = as_written {
        return Ok(done);
    }
    // A sampler or a record handed to a helper: in its caller the table is visible.
    let inlined = native::inline_all_internal_calls_ungated(san_ll);
    match inlined.as_deref().and_then(attempt).or(as_written) {
        Some(Ok(done)) => Ok(done),
        Some(Err(retry)) => Err(format!("{error}; with samplers read from memory: {retry}")),
        None => Err(error),
    }
}

/// Last: local memory read through another type, or walked by a pointer, becomes an array of one integer type.
fn byte_locals_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if needs_the_caller(&error) {
        return Err(error);
    }
    // An address in the padding of a record: without the copies of padding the variable can keep its type.
    let mut bare = None;
    if error.contains(MEMBER_WALK) {
        let live = |retry: String| Err(format!("{error}; without the copies of padding: {retry}"));
        bare = native::without_padding_copies(san_ll);
        match bare.as_deref().map(&again) {
            Some(Ok(done)) => return Ok(done),
            Some(Err(retry)) if needs_the_caller(&retry) => return live(retry),
            _ => {}
        }
        let inlined = native::inline_all_internal_calls_ungated(bare.as_deref().unwrap_or(san_ll));
        let inlined = inlined.and_then(|ll| native::without_padding_copies(&ll).or_else(|| bare.is_some().then_some(ll)));
        match inlined.as_deref().map(&again) {
            Some(Ok(done)) => return Ok(done),
            Some(Err(retry)) if needs_the_caller(&retry) => return live(retry),
            _ => {}
        }
    }
    let san_ll = bare.as_deref().unwrap_or(san_ll);
    let attempt = |ll: &str| native::byte_addressed_locals(ll).map(|ll| again(&ll));
    let first = attempt(san_ll);
    match first {
        Some(Ok(done)) => return Ok(done),
        Some(Err(retry)) if needs_the_caller(&retry) => return Err(format!("{error}; with integer locals: {retry}")),
        _ => {}
    }
    let inlined = native::inline_all_internal_calls_ungated(san_ll);
    let result = inlined.as_deref().and_then(attempt).or(first);
    if let Some(Ok(done)) = result {
        return Ok(done);
    }
    // Copied variables too, for what is refused even so.
    if let Some(Ok(done)) = native::byte_addressed_copies(inlined.as_deref().unwrap_or(san_ll)).map(|ll| again(&ll)) {
        return Ok(done);
    }
    match result {
        Some(Ok(done)) => Ok(done),
        Some(Err(retry)) => Err(format!("{error}; with integer locals: {retry}")),
        None => Err(error),
    }
}

fn local_table_bda_retry<T>(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(first_err) = first else {
        return first;
    };
    if local_table_bda_on() {
        return Err(first_err);
    }
    let Some(info) = native::classify_local_device_pointer_table(san_ll, kern, entry_name) else {
        return Err(first_err);
    };
    if !info.has_table {
        return Err(first_err);
    }
    if info.stores_non_device_pointer {
        return Err(format!(
            "{first_err}; no local pointer-table BDA: a non-device pointer may reach a local pointer table"
        ));
    }
    if info.requires_bda {
        return with_local_table_bda(|| again(san_ll))
            .map_err(|bda_err| format!("{first_err}; with local pointer-table BDA: {bda_err}"));
    }
    let Some(inlined) = info
        .has_helpers
        .then(|| with_local_table_bda(|| native::inline_all_internal_calls_ungated(san_ll)))
        .flatten()
    else {
        return Err(first_err);
    };
    let lowered = lower_air_text_if_enabled(&inlined);
    let candidate = lowered.as_ref();
    let last_err = match again(candidate) {
        Ok(ok) => return Ok(ok),
        Err(err) => err,
    };
    let Some(candidate_info) =
        native::classify_local_device_pointer_table(candidate, kern, entry_name)
    else {
        return Err(last_err);
    };
    if !candidate_info.requires_bda {
        return Err(last_err);
    }
    with_local_table_bda(|| again(candidate))
        .map_err(|bda_err| format!("{last_err}; with local pointer-table BDA: {bda_err}"))
}

// Try the complete original chain first, including its helper-inline fallback.
fn texture_choice_retry<T>(ll: &str, translate: impl Fn(&str) -> Result<T, String>) -> Result<T, String> {
    let first = translate(ll);
    if first.as_ref().is_err_and(|e| !needs_the_caller(e)) {
        for rewrite in [native::texture_slots::rewrite_choices, native::array_elements::rewrite, native::texture_places::rewrite] {
            if let Some(Ok(done)) = rewrite(ll).map(|text| translate(&text)) {
                return Ok(done);
            }
        }
        // Keep every successful construction, including those that already resolved a sampler another way.
        // Only in the pass with samplers from the heap: an argument buffer can be filled after encoding, and a fixed binding
        // holds what its CPU copy said at that moment.
        if argument_buffer_samplers_on() && !OPAQUE_SAMPLERS.get() && first.as_ref().is_err_and(|error| {
            error.contains("sampler operand is not a sampler")
                || error.contains("(TypeSampler), which is not a pointer type")
        }) {
            struct Guard;
            impl Drop for Guard {
                fn drop(&mut self) {
                    OPAQUE_SAMPLERS.set(false);
                }
            }
            OPAQUE_SAMPLERS.set(true);
            let _guard = Guard;
            if let Ok(done) = translate(ll) {
                return Ok(done);
            }
        }
    }
    first
}

/// A helper that reads a texture through a pointer into its caller's memory does not show which texture that is: only
/// the caller stored it. Such a module, or one with a lost pointer, is translated again with its helpers inlined. See also `native/stored_handles.rs`.
fn texture_memory_retry<T>(
    san_ll: &str,
    options: &passes::TransformOptions,
    translate: impl Fn(&str, bool) -> Result<T, String>,
    routed: impl Fn(&T) -> bool,
) -> Result<T, String> {
    let handles = native::texture_slots::canonical_handle_loads(san_ll)?;
    let san_ll = handles.as_deref().unwrap_or(san_ll);
    let attempt = |ll: &str| {
        let first = translate(ll, false);
        let lost = ["was not followed to its texture", "has no unique reaching store", "an unmodeled pointer placeholder"];
        if first.as_ref().is_err_and(|error| !needs_the_caller(error) && lost.iter().any(|msg| error.contains(msg))) {
            if let Some(Ok(done)) = native::inline_all_internal_calls_for_retry(ll).map(|inlined| translate(&inlined, false)) {
                return Ok(done);
            }
        }
        first
    };
    let first = attempt(san_ll);
    if first.as_ref().is_err_and(|error| error.contains("store cannot write symbolic buffer address placeholder")) {
        if let Some(Ok(done)) = native::store_numbers_as_pointers(san_ll).map(|ll| attempt(&ll)) {
            return Ok(done);
        }
    }
    let refusals = [
        "has no unique reaching store", "needs distinct access paths", "was not followed to its texture",
        "store cannot write symbolic buffer address placeholder", "index can reach any element",
        "an unmodeled pointer placeholder", ") is unresolved", "whose store was not forwarded", "is indexed at run time, and the driver binds each element",
    ];
    let retry_error = first.as_ref().err().filter(|e| !needs_the_caller(e))
        .filter(|_| !matches!(std::env::var("NVMTL_NO_BINDLESS_ALL").as_deref(), Ok(v) if !v.is_empty() && v != "0"));
    let retry_slots = retry_error.is_some_and(|e| refusals.iter().any(|s| e.contains(s)));
    // Both rewrites index the descriptor heap at run time.
    if retry_slots && !options.no_bindless_storage {
        for rewrite in [native::texture_slots::rewrite, native::texture_slots::rewrite_indirect] {
            if let Some(done) = rewrite(san_ll).and_then(|ll| translate(&ll, true).ok()).filter(&routed) {
                return Ok(done);
            }
        }
    }
    if !options.no_bindless_storage && first.as_ref().is_err_and(|e|
        !needs_the_caller(e) && e.contains("pointer merge storage mismatch"))
    {
        if let Some(Ok(done)) = native::retry_device_texture_choices(san_ll).map(|ll| translate(&ll, false)) {
            return Ok(done);
        }
    }
    // Preserve even a successful device-choice retry. Fixed arguments need neither the heap nor new view metadata:
    // the driver switches the heap on only for argument buffers, so most kernels arrive here without it.
    // A neighbouring sampler may fail before the texture store is diagnosed.
    let sampler_load = retry_error.is_some_and(|e| e.contains("cannot reinterpret load to non-bitcastable result Ptr(2)"))
        && san_ll.contains("load ptr addrspace(2)") && san_ll.contains("!\"air.sampler");
    if retry_slots || sampler_load {
        if let Some(Ok(done)) = native::texture_slots::rewrite_fixed(san_ll).map(|ll| translate(&ll, false)) {
            return Ok(done);
        }
    }
    first
}

pub fn translate_native_no_retry_constructed_with_options(
    san_ll: &str,
    stage: passes::Stage,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    let _scope = ParseScope::enter();
    let attempt = |san_ll: &str, _views: bool| large_trees_retry(|| loose_walks_retry(|| {
        let first = translate_native_no_retry_constructed_once(san_ll, stage, options);
        let after_inline = ray_query_inline_retry(san_ll, first, |inlined| {
            translate_native_no_retry_constructed_once(inlined, stage, options)
        });
        if after_inline.as_ref().map_or_else(|error| needs_the_caller(error), |_| true) {
            return after_inline;
        }
        let lowered = lower_air_text_if_enabled(san_ll);
        let stage_meta = parse_stage_meta(lowered.as_ref(), stage);
        let again = |candidate: &str| translate_native_no_retry_constructed_once(candidate, stage, options);
        let first = after_inline.map_err(|error| {
            match native::live_call_without_function(&lowered, stage_meta.kern.as_ref(), stage_meta.entry_name.as_deref()) {
                Some(live) => format!("{error}; {live}"),
                None => error,
            }
        });
        if first.as_ref().is_err_and(|error| needs_the_caller(error)) {
            return first;
        }
        let first = local_table_bda_retry(
            lowered.as_ref(),
            stage_meta.kern.as_ref(),
            stage_meta.entry_name.as_deref(),
            first,
            again,
        );
        let first = indexed_merge_retry(lowered.as_ref(), first, again);
        let first = wider_memory_retry(lowered.as_ref(), first, again);
        let first = chosen_local_retry(lowered.as_ref(), first, again);
        let first = byte_locals_retry(lowered.as_ref(), first, again);
        let first = helper_table_retry(lowered.as_ref(), first, again);
        let first = padded_copies_retry(lowered.as_ref(), first, again);
        sampler_memory_retry(lowered.as_ref(), first, again)
    }));
    texture_choice_retry(san_ll, |ll| texture_memory_retry(ll, &options, attempt, |bytes| {
        load_owned_module(bytes).is_ok_and(|m| native::texture_slots::routed(&m, options.descriptor_layout))
    }))
}

/// Everything besides the text that decides how an attempt ends.
#[derive(Clone, Copy, PartialEq)]
struct Attempt {
    stage: passes::Stage,
    options: passes::TransformOptions,
    modes: [bool; 9],
    dead_branches: Option<bool>,
}

struct Refused {
    text: std::rc::Rc<String>,
    attempt: Attempt,
    error: String,
    skipped_large_tree: bool,
}

thread_local! {
    /// The attempts of the translation in progress (`with_parse_cache`) that were refused. The chains of retries meet
    /// the same text in the same modes again, and it would be refused again.
    static REFUSED: std::cell::RefCell<Vec<Refused>> = const { std::cell::RefCell::new(Vec::new()) };
}

fn translate_native_no_retry_constructed_once(
    san_ll: &str,
    stage: passes::Stage,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    if !native::ir::parse_cache::is_active() {
        return translate_native_no_retry_constructed_afresh(san_ll, stage, options);
    }
    let trees = LARGE_TREES.with(|c| c.get());
    let attempt = Attempt {
        stage,
        options,
        modes: [
            argument_buffer_samplers_on(), raw_buffers_first_on(), local_table_bda_on(), wider_memory_on(),
            record_words_on(), all_bda_on(), loose_walks_on(), trees == LargeTrees::Plan,
            OPAQUE_SAMPLERS.get(),
        ],
        dead_branches: dead_branch_removal(),
    };
    let known = REFUSED.with(|refused| {
        refused.borrow().iter()
            .find(|r| r.attempt == attempt && same_text(&r.text, san_ll))
            .map(|r| (r.error.clone(), r.skipped_large_tree))
    });
    if let Some((error, skipped)) = known {
        if skipped {
            LARGE_TREES.with(|c| c.set(LargeTrees::Skipped));
        }
        return Err(error);
    }
    if let Some(error) = refusals_allowed().and_then(|limit| {
        REFUSED.with(|refused| refused.borrow().get(limit - 1).map(|r| r.error.clone()))
    }) {
        return Err(if error.contains(STOPPED) { error } else { format!("{error}; {STOPPED}") });
    }
    // Whether this attempt asks for a large tree must be its own answer, not that of an earlier one.
    if trees == LargeTrees::Skipped {
        LARGE_TREES.with(|c| c.set(LargeTrees::Skip));
    }
    let started = env_vars::retry_debug().then(std::time::Instant::now);
    let result = translate_native_no_retry_constructed_afresh(san_ll, stage, options);
    let skipped_large_tree = LARGE_TREES.with(|c| c.get()) == LargeTrees::Skipped;
    if trees == LargeTrees::Skipped {
        LARGE_TREES.with(|c| c.set(trees));
    }
    if let Some(started) = started {
        eprintln!("[retry-debug] attempt {:?} {:?}: {} after {:?}", attempt.modes, attempt.dead_branches,
            result.as_ref().map_or_else(|e| e.chars().take(160).collect(), |_| "ok".to_owned()), started.elapsed());
    }
    if let Err(error) = &result {
        let refused = Refused { text: native::ir::parse_cache::kept_text(san_ll), attempt, error: error.clone(), skipped_large_tree };
        REFUSED.with(|all| all.borrow_mut().push(refused));
    }
    result
}

fn translate_native_no_retry_constructed_afresh(
    san_ll: &str,
    stage: passes::Stage,
    options: passes::TransformOptions,
) -> Result<Vec<u8>, String> {
    native::validate_chosen_texture_heap(san_ll, options.no_bindless_storage)?;
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    reject_unsupported_metal_linked_functions(san_ll)?;
    let stage_meta = parse_stage_meta(san_ll, stage);
    passes::validate_kernel_dispatch_options(stage, options)?;
    let air_data_layout = crate::layout::AirDataLayout::from_ir(san_ll)?;
    let tmp = Path::new("");
    let rc = construction::ConstructionCtx::new(
        san_ll,
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        tmp,
        options,
        air_data_layout,
    );
    let primary = match tools::emit_vulkan_spirv_pre_lowered_with_outcome(
        san_ll,
        tmp,
        rc.kern,
        rc.entry_name,
        stage_buffer_layouts(rc.stage, rc.frag, rc.vert, rc.kern),
    ) {
        Ok(emitted) => {
            rc.remember_ordinary_plan_rejections(&emitted);
            rc.finish_primary_carrier(emitted)
        }
        Err(failure) => {
            rc.remember_raw_buffer_layout_rejection(failure.rejected.raw_buffer_layout_required);
            rc.remember_ordinary_plan_rejection_set(&failure.rejected.ordinary_plan_functions);
            rc.remember_ownership_plan_rejection_set(&failure.rejected.ownership_plan_functions);
            Err(failure.error)
        }
    };
    // the inline retry builds its buffers raw first: on Blender Eevee's deferred light shader the typed construction of
    // the inlined module validated and rendered black, the raw one lit the scene as the reference GPU does
    if raw_buffers_first_on() {
        if let Ok(finished) = rc.construct_raw() {
            reject_function_constant_erased_effects(san_ll, &finished.module)?;
            reject_imageblock_only_effects(san_ll, &finished.module)?;
            return Ok(finished.bytes);
        }
    }
    let constructed = match primary {
        Ok(finished) => finished,
        Err(emit_err) if rc.needs_raw_construction() => {
            rc.construct_raw().map_err(|construction_error| {
                format!("{emit_err}; raw construction failed: {construction_error}")
            })?
        }
        Err(emit_err) => return Err(emit_err),
    };
    reject_function_constant_erased_effects(san_ll, &constructed.module)?;
    reject_imageblock_only_effects(san_ll, &constructed.module)?;
    Ok(constructed.bytes)
}

fn translate_native_no_retry_with_meta(
    san_ll: &str,
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
) -> Result<Vec<u8>, String> {
    emit_finish_primary_module(
        san_ll,
        stage,
        frag,
        vert,
        kern,
        entry_name,
        passes::TransformOptions::default(),
    )
    .map(|finished| finished.bytes)
}

fn emit_finish_primary_module(
    san_ll: &str,
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    options: passes::TransformOptions,
) -> Result<FinishedModule, String> {
    passes::validate_kernel_dispatch_options(stage, options)?;
    let air_data_layout = crate::layout::AirDataLayout::from_ir(san_ll)?;
    tools::emit_vulkan_spirv_pre_lowered_with_sidecar(
        san_ll,
        Path::new(""),
        kern,
        entry_name,
        stage_buffer_layouts(stage, frag, vert, kern),
    )
    .and_then(|emitted| {
        finish_module(
            emitted,
            stage,
            frag,
            vert,
            kern,
            entry_name,
            air_data_layout.as_ref(),
            options,
            FinishConstruction::Primary,
        )
        .map_err(|failure| failure.error)
    })
}

pub fn translate_native_primary_validated(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
) -> Result<Vec<u8>, String> {
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    reject_unsupported_metal_linked_functions(san_ll)?;
    let stage_meta = parse_stage_meta(san_ll, stage);
    let finished = emit_finish_primary_module(
        san_ll,
        stage,
        stage_meta.frag.as_ref(),
        stage_meta.vert.as_ref(),
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        passes::TransformOptions::default(),
    )?;
    if let Some(path) = env_vars::retry_dump() {
        let _ = std::fs::write(path, &finished.bytes);
    }
    tools::spirv_val_bytes(&finished.bytes, tmp)?;
    Ok(finished.bytes)
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum FinishConstruction {
    Plain,
    Primary,
    RawRelooper,
}

#[derive(Clone)]
struct FinishedModule {
    module: Module,
    bytes: Vec<u8>,
    placeholder_descriptor_bindings: Vec<u32>,
    ray_instance_user_id_table_binding: Option<u32>,
    fragment_sample_positions: bool,
    record_resources: emit_sidecar::RecordResources,
}

impl FinishedModule {
    fn new(
        module: Module,
        placeholder_descriptor_bindings: Vec<u32>,
        ray_instance_user_id_table_binding: Option<u32>,
        fragment_sample_positions: bool,
        record_resources: emit_sidecar::RecordResources,
    ) -> Self {
        let bytes = assemble_finished_module(&module);
        Self {
            module,
            bytes,
            placeholder_descriptor_bindings,
            ray_instance_user_id_table_binding,
            fragment_sample_positions,
            record_resources,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum FinishFailureKind {
    Other,
    RawBufferConstruction,
    CfgConstruction,
}

#[derive(Debug)]
struct FinishFailure {
    kind: FinishFailureKind,
    error: String,
}

impl FinishFailure {
    fn cfg(error: String) -> Self {
        Self {
            kind: FinishFailureKind::CfgConstruction,
            error,
        }
    }
}

impl From<String> for FinishFailure {
    fn from(error: String) -> Self {
        Self {
            kind: FinishFailureKind::Other,
            error,
        }
    }
}

impl From<native::OwnedModuleFailure> for FinishFailure {
    fn from(failure: native::OwnedModuleFailure) -> Self {
        match failure {
            native::OwnedModuleFailure::Invalid(error)
            | native::OwnedModuleFailure::TypeConstruction(error) => Self::from(error),
            native::OwnedModuleFailure::RawBufferConstruction(error) => Self {
                kind: FinishFailureKind::RawBufferConstruction,
                error,
            },
            native::OwnedModuleFailure::CfgConstruction(error) => Self::cfg(error),
        }
    }
}

#[cfg(test)]
thread_local! {
    static FINISH_ASSEMBLE_COUNT: std::cell::Cell<usize> = const {
        std::cell::Cell::new(0)
    };
}

#[inline]
pub(crate) fn words_to_le_bytes(words: &[u32]) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(words.len() * 4);
    for &word in words {
        bytes.extend_from_slice(&word.to_le_bytes());
    }
    bytes
}

fn assemble_finished_module(module: &Module) -> Vec<u8> {
    #[cfg(test)]
    FINISH_ASSEMBLE_COUNT.with(|count| count.set(count.get() + 1));
    let words = module.assemble();
    words_to_le_bytes(&words)
}

#[cfg(test)]
fn reset_finish_assemble_count() {
    FINISH_ASSEMBLE_COUNT.with(|count| count.set(0));
}

#[cfg(test)]
fn finish_assemble_count() -> usize {
    FINISH_ASSEMBLE_COUNT.with(std::cell::Cell::get)
}

fn missing_heap_binding(binding: u32) -> String {
    format!(
        "the texture written, or the texture buffer read, through a computed argument-buffer handle needs binding \
         {binding} of the driver's heap (set {}), which this driver does not have",
        reflect::BINDLESS_HEAP_SET
    )
}

fn finish_module(
    mut emitted: emit_sidecar::EmittedSpirv,
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    air_data_layout: Option<&layout::AirDataLayout>,
    options: passes::TransformOptions,
    construction: FinishConstruction,
) -> Result<FinishedModule, FinishFailure> {
    emitted.sidecar.air_data_layout = air_data_layout.cloned();
    let retry_debug = env_vars::retry_debug();
    if retry_debug {
        for mapping in &emitted.sidecar.air_struct_layout_mappings {
            match mapping.status {
                emit_sidecar::AirStructLayoutMappingStatus::MappedNatural => {}
                emit_sidecar::AirStructLayoutMappingStatus::MappedExplicit => eprintln!(
                    "[retry-debug] AIR struct layout param={} type={:?}: exact metadata differs from natural layout; using exact offsets",
                    mapping.param_index, mapping.struct_ty
                ),
                emit_sidecar::AirStructLayoutMappingStatus::EmittedIsUntypedBuffer => eprintln!(
                    "[retry-debug] AIR struct layout param={} type={:?}: emitted as an untyped buffer; declared offsets do not apply",
                    mapping.param_index, mapping.struct_ty
                ),
                status => eprintln!(
                    "[retry-debug] AIR struct layout param={} type={:?}: unmapped ({status:?}); using datalayout-derived natural layout",
                    mapping.param_index, mapping.struct_ty
                ),
            }
        }
        eprintln!("[retry-debug] finish: passes start");
    }
    let passes::Transformed {
        module: mut out,
        mut sidecar,
        placeholder_descriptor_bindings,
        ray_instance_user_id_table_binding,
        fragment_sample_positions,
    } = passes::transform_with_options_and_sidecar(
        emitted.module,
        emitted.sidecar,
        stage,
        frag,
        vert,
        kern,
        entry_name,
        options,
    )?;
    native::close_inlined_bda_pointer_tables_module(&mut out);
    b78_tcg::apply_air_access_aligns(&mut out, &sidecar.air_access_aligns);
    b78_tcg::mark_unproven_words(&mut out, &sidecar.unproven_words);
    let preserved_pointer_facts = sidecar
        .local_pointer_field_stores
        .iter()
        .map(|fact| fact.id)
        .collect::<crate::fxhash::HashSet<_>>();
    if native::lower_unobserved_bda_aggregate_pointer_fields_module(&mut out)? {
        native::eliminate_dead_values_module(&mut out, &preserved_pointer_facts);
    }
    if retry_debug {
        eprintln!("[retry-debug] finish: passes complete; canonicalize start");
    }
    let mut retained_global_ids = sidecar
        .local_pointer_field_stores
        .iter()
        .map(|fact| fact.id)
        .collect::<Vec<_>>();
    passes::canonicalize_ids_and_remap_sidecar(&mut out, &mut retained_global_ids, &mut sidecar);
    if retry_debug {
        eprintln!("[retry-debug] finish: canonicalize complete");
    }
    if construction == FinishConstruction::Primary {
        native::prune_constant_cfg_module_if_changed(&mut out);
    }
    native::prune_unused_null_and_undef_constants_module(&mut out);
    let mut cfg_construction_functions = sidecar.ownership_plan_rejected_functions.clone();
    cfg_construction_functions.extend(
        sidecar
            .post_lowering_cfg_construction_functions
            .iter()
            .cloned(),
    );
    native::construct_cfg_functions_module(&mut out, &cfg_construction_functions)
        .map_err(FinishFailure::cfg)?;
    native::construct_physical_atomic_pointer_lvalues_module(&mut out);
    native::construct_composite_atomic_pointer_lvalues_module(&mut out);
    native::split_mismatched_copy_memory_module(&mut out);
    passes::drop_unreferenced_global_variables(&mut out);
    native::prune_unused_null_and_undef_constants_module(&mut out);
    if construction == FinishConstruction::RawRelooper {
        passes::canonicalize_ids(&mut out);
    }
    passes::drop_unreferenced_scalar_types(&mut out);
    passes::drop_unused_scalar_width_capabilities(&mut out);
    passes::drop_unrequired_capabilities(&mut out);
    reflect::decorate_unwritten_descriptors(&mut out);
    let _ = b78_tcg::state_readonly_psb(&mut out, kern, options.descriptor_layout);
    native::decay_short_access_chains_module(&mut out);
    native::retype_punned_access_chains_module(&mut out);
    if matches!(stage, passes::Stage::Fragment) {
        passes::state_gradients_inside_quads(&mut out);
        passes::keep_position_at_pixel_centre(&mut out);
    }
    if frag.is_some_and(|meta| meta.raster_order_groups) {
        passes::order_raster_groups(&mut out)?;
    }
    if let Some(failure) = native::owned_module_failure(&out) {
        if let Some(path) = env_vars::retry_dump() {
            let _ = std::fs::write(path, assemble_finished_module(&out));
        }
        return Err(failure.into());
    }
    passes::separate_descriptor_arrays(&mut out, options.descriptor_layout)?;
    passes::validate_descriptor_bindings_with_ray_table(
        &out,
        options.descriptor_layout,
        ray_instance_user_id_table_binding,
    )?;
    if options.no_bindless_storage {
        let heap = spirv_module::descriptor_bindings_in_set(&out, reflect::BINDLESS_HEAP_SET);
        // Binding 3 between the storage heaps is for read-only texel buffers.
        for binding in [reflect::BINDLESS_STORAGE_BINDING, reflect::BINDLESS_STEXEL_BINDING] {
            if heap.contains(&binding) {
                return Err(missing_heap_binding(binding).into());
            }
        }
    }
    let declared = spirv_module::descriptor_bindings_in_set(&out, options.descriptor_layout.set);
    let placeholder_descriptor_bindings = placeholder_descriptor_bindings
        .into_iter()
        .filter(|binding| declared.contains(binding))
        .collect::<Vec<_>>();
    let ray_instance_user_id_table_binding =
        ray_instance_user_id_table_binding.filter(|b| declared.contains(b));
    let fragment_sample_positions =
        fragment_sample_positions.is_some() && reflect::has_sample_position_payload(&out);
    let finished = FinishedModule::new(
        out,
        placeholder_descriptor_bindings,
        ray_instance_user_id_table_binding,
        fragment_sample_positions,
        sidecar.record_resources,
    );
    if retry_debug {
        eprintln!("[retry-debug] finish: assembly complete");
    }
    Ok(finished)
}

pub fn translate_raw_tiers_probe(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
) -> Vec<Result<Vec<u8>, String>> {
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    if let Err(error) = reject_unsupported_metal_linked_functions(san_ll) {
        return vec![Err(error.clone()), Err(error)];
    }
    let stage_meta = parse_stage_meta(san_ll, stage);
    let opts = passes::TransformOptions::default();
    if let Err(error) = passes::validate_kernel_dispatch_options(stage, opts) {
        return vec![Err(error.clone()), Err(error)];
    }
    let air_data_layout = layout::AirDataLayout::from_ir(san_ll);
    let run = |emitted: Result<emit_sidecar::EmittedSpirv, String>| -> Result<Vec<u8>, String> {
        let air_data_layout = air_data_layout.as_ref().map_err(Clone::clone)?;
        emitted.and_then(|b| {
            finish_module(
                b,
                stage,
                stage_meta.frag.as_ref(),
                stage_meta.vert.as_ref(),
                stage_meta.kern.as_ref(),
                stage_meta.entry_name.as_deref(),
                air_data_layout.as_ref(),
                opts,
                FinishConstruction::Plain,
            )
            .map(|finished| finished.bytes)
            .map_err(|failure| failure.error)
        })
    };
    vec![
        run(tools::emit_vulkan_spirv_all_buffers_raw_with_sidecar(
            san_ll,
            tmp,
            stage_meta.kern.as_ref(),
            stage_meta.entry_name.as_deref(),
            stage_buffer_layouts(
                stage,
                stage_meta.frag.as_ref(),
                stage_meta.vert.as_ref(),
                stage_meta.kern.as_ref(),
            ),
            &Default::default(),
            &Default::default(),
        )),
        run(
            tools::emit_vulkan_spirv_all_buffers_raw_with_workgroup_sidecar(
                san_ll,
                tmp,
                stage_meta.kern.as_ref(),
                stage_meta.entry_name.as_deref(),
                stage_buffer_layouts(
                    stage,
                    stage_meta.frag.as_ref(),
                    stage_meta.vert.as_ref(),
                    stage_meta.kern.as_ref(),
                ),
                &Default::default(),
                &Default::default(),
            ),
        ),
    ]
}

pub fn translate_bda_probe(
    san_ll: &str,
    stage: passes::Stage,
    tmp: &Path,
) -> Result<Vec<u8>, String> {
    let lowered = lower_air_text_if_enabled(san_ll);
    let san_ll = lowered.as_ref();
    reject_unsupported_metal_linked_functions(san_ll)?;
    let stage_meta = parse_stage_meta(san_ll, stage);
    let opts = passes::TransformOptions::default();
    passes::validate_kernel_dispatch_options(stage, opts)?;
    let air_data_layout = layout::AirDataLayout::from_ir(san_ll)?;
    tools::emit_vulkan_spirv_all_buffers_raw_bda_with_sidecar(
        san_ll,
        tmp,
        stage_meta.kern.as_ref(),
        stage_meta.entry_name.as_deref(),
        stage_buffer_layouts(
            stage,
            stage_meta.frag.as_ref(),
            stage_meta.vert.as_ref(),
            stage_meta.kern.as_ref(),
        ),
        &Default::default(),
        &Default::default(),
    )
    .and_then(|b| {
        finish_module(
            b,
            stage,
            stage_meta.frag.as_ref(),
            stage_meta.vert.as_ref(),
            stage_meta.kern.as_ref(),
            stage_meta.entry_name.as_deref(),
            air_data_layout.as_ref(),
            opts,
            FinishConstruction::Plain,
        )
        .map(|finished| finished.bytes)
        .map_err(|failure| failure.error)
    })
}

fn translate_sanitized_with_meta(
    san_ll: &str,
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    tmp: &Path,
    options: passes::TransformOptions,
    datalayout: Option<layout::AirDataLayout>,
) -> Result<Vec<u8>, String> {
    let _scope = ParseScope::enter();
    passes::validate_kernel_dispatch_options(stage, options)?;
    let translate = |ll: &str| translate_sanitized_with_meta_prevalidated_carrier(
        ll, stage, frag, vert, kern, entry_name, tmp, options, datalayout.clone(),
    );
    texture_choice_retry(san_ll, |ll| {
        ray_query_inline_retry(ll, translate(ll), |inlined| translate(&lower_air_text_if_enabled(inlined)))
    })
    .map(|finished| finished.bytes)
}

fn translate_sanitized_with_meta_prevalidated_carrier(
    san_ll: &str,
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    tmp: &Path,
    options: passes::TransformOptions,
    datalayout: Option<layout::AirDataLayout>,
) -> Result<FinishedModule, String> {
    let _scope = ParseScope::enter();
    texture_memory_retry(san_ll, &options, |san_ll, views| {
        // Only construction sees the additional parameters. Reflection retains the caller's metadata.
        let fresh = views.then(|| parse_stage_meta(san_ll, stage));
        let (frag, vert, kern) = match &fresh {
            Some(m) => (m.frag.as_ref(), m.vert.as_ref(), m.kern.as_ref()),
            None => (frag, vert, kern),
        };
        let refusals = std::cell::RefCell::new(Vec::<String>::new());
        let translate = |candidate: &str| {
            if let Some(error) = refusals_allowed().and_then(|limit| refusals.borrow().get(limit - 1).cloned()) {
                return Err(format!("{error}; {STOPPED}"));
            }
            translate_sanitized_with_meta_prevalidated_carrier_once(
                candidate, stage, frag, vert, kern, entry_name, tmp, options, datalayout.clone(),
            )
            .inspect_err(|error| refusals.borrow_mut().push(error.clone()))
        };
        large_trees_retry(|| loose_walks_retry(|| {
            let first = translate(san_ll);
            if first.as_ref().is_err_and(|error| needs_the_caller(error)) {
                return first;
            }
            let first = local_table_bda_retry(san_ll, kern, entry_name, first, &translate);
            let first = indexed_merge_retry(san_ll, first, &translate);
            let first = wider_memory_retry(san_ll, first, &translate);
            let first = chosen_local_retry(san_ll, first, &translate);
            let first = byte_locals_retry(san_ll, first, &translate);
            let first = helper_table_retry(san_ll, first, &translate);
            let first = padded_copies_retry(san_ll, first, &translate);
            sampler_memory_retry(san_ll, first, &translate)
        }))
    }, |done| native::texture_slots::routed(&done.module, options.descriptor_layout))
}

/// A descriptor's words have no float pointer; an address has one.
pub(crate) const FLOAT_ATOMIC_ON_WORDS: &str = "atomic f32 on a buffer kept as words";
/// The end of every refusal of a buffer's address used as a number, such as one stored in a record: only kernels get addresses
/// at the first attempt, but WebKit fills indirect command buffers from vertex functions.
pub(crate) const NO_DEVICE_ADDRESS: &str = "without a device address";
/// The middle of every refusal of a null test whose pointer has no exact "is null" flag; the address answers it.
pub(crate) const UNKNOWN_NULLNESS: &str = "pointer nullness is not";

/// Last resort after descriptor translation fails. Choices, local slots and pointer arithmetic
/// use device addresses. Retry with internal helpers inlined if a slot crosses a call.
pub fn chosen_pointer_bda_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if needs_the_caller(&error) {
        return Err(error);
    }
    if !chosen_pointer::chooses_between_buffer_pointers(san_ll)
        && ![FLOAT_ATOMIC_ON_WORDS, NO_DEVICE_ADDRESS, UNKNOWN_NULLNESS].iter().any(|cause| error.contains(cause))
    {
        return Err(error);
    }
    let attempt = |ll: &str| {
        let ll = chosen_pointer::choose_between_addresses(ll)?;
        with_all_bda(|| again(&ll))
    };
    attempt(san_ll)
        .or_else(|bda| match native::inline_all_internal_calls_ungated(san_ll) {
            Some(inlined) => attempt(&inlined)
                .map_err(|retry| format!("{bda}; with helpers inlined: {retry}")),
            None => Err(bda),
        })
        .map_err(|bda| format!("{error}; with device addresses: {bda}"))
}

/// A matrix whose memory was declared with another type: every element by an ordinary load or store.
pub fn matrix_memory_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if needs_the_caller(&error) {
        return Err(error);
    }
    match native::matrix_memory_by_element(san_ll) {
        Some(ll) => again(&ll).map_err(|retry| format!("{error}; with matrices by element: {retry}")),
        None => Err(error),
    }
}

/// The end of the chain: thread, threadgroup and table pointers become numbers (native/arena.rs), with the helpers inlined.
pub fn numbered_pointer_retry<T>(
    san_ll: &str,
    first: Result<T, String>,
    again: impl Fn(&str) -> Result<T, String>,
) -> Result<T, String> {
    let Err(error) = first else { return first };
    if needs_the_caller(&error) {
        return Err(error);
    }
    let lowered = lower_air_text_if_enabled(san_ll);
    let inlined = native::inline_all_internal_calls_ungated(&lowered);
    let retry = match native::number_pointers(inlined.as_deref().unwrap_or(&lowered)) {
        Ok(None) => return Err(error),
        Err(why) => Err(why),
        Ok(Some((ll, addresses))) => {
            let plain = if addresses { Err(None) } else { again(&ll).map_err(Some) };
            plain.or_else(|plain| {
                let bda = chosen_pointer::choose_between_addresses(&ll).and_then(|ll| with_all_bda(|| again(&ll)));
                bda.map_err(|bda| plain.map_or(String::new(), |plain| format!("{plain}; ")) + &bda)
            })
        }
    };
    retry.map_err(|retry| format!("{error}; with pointers as numbers: {retry}"))
}

fn translate_sanitized_with_meta_prevalidated_carrier_once(
    san_ll: &str,
    stage: passes::Stage,
    frag: Option<&meta::FragMeta>,
    vert: Option<&meta::VertMeta>,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    tmp: &Path,
    options: passes::TransformOptions,
    datalayout: Option<layout::AirDataLayout>,
) -> Result<FinishedModule, String> {
    let retry_debug_on = env_vars::retry_debug();
    if retry_debug_on {
        eprintln!("[retry-debug] translate: construction context start");
    }
    let rc = construction::ConstructionCtx::new(
        san_ll, stage, frag, vert, kern, entry_name, tmp, options, datalayout,
    );
    if retry_debug_on {
        eprintln!("[retry-debug] translate: primary emission start");
    }
    let primary_emitted = tools::emit_vulkan_spirv_pre_lowered_with_outcome(
        san_ll,
        tmp,
        rc.kern,
        rc.entry_name,
        stage_buffer_layouts(rc.stage, rc.frag, rc.vert, rc.kern),
    );
    let primary_finished = match primary_emitted {
        Ok(emitted) => {
            rc.remember_ordinary_plan_rejections(&emitted);
            rc.finish_primary_carrier(emitted)
        }
        Err(failure) => {
            rc.remember_raw_buffer_layout_rejection(failure.rejected.raw_buffer_layout_required);
            rc.remember_ordinary_plan_rejection_set(&failure.rejected.ordinary_plan_functions);
            rc.remember_ownership_plan_rejection_set(&failure.rejected.ownership_plan_functions);
            Err(failure.error)
        }
    };
    let translated = match primary_finished {
        Ok(finished) => Ok(finished),
        Err(emit_err) if rc.needs_raw_construction() => {
            let constructed = rc.construct_raw().map_err(|construction_error| {
                format!("{emit_err}; raw construction failed: {construction_error}")
            })?;
            Ok(constructed)
        }
        Err(emit_err) => Err(emit_err),
    }
    .and_then(|constructed| {
        if let Some(path) = env_vars::retry_dump() {
            let _ = std::fs::write(path, &constructed.bytes);
        }
        tools::spirv_val_bytes(&constructed.bytes, tmp)?;
        reject_function_constant_erased_effects(san_ll, &constructed.module)?;
        reject_imageblock_only_effects(san_ll, &constructed.module)?;
        if retry_debug_on {
            eprintln!("[retry-debug] constructed module validated in-translate");
        }
        Ok(constructed)
    });
    if crate::env_vars::tier_census() {
        let label = match &translated {
            Ok(_) => "default",
            Err(_) => "fallback",
        };
        eprintln!("[tier-census] {label}");
    }
    translated
}

pub fn canonicalize_spirv_bytes(spv: &[u8]) -> Result<Vec<u8>, String> {
    let mut module = load_owned_module(spv).map_err(|e| format!("SPIR-V load: {e:?}"))?;
    passes::canonicalize_ids(&mut module);
    let words = module.assemble();
    Ok(words_to_le_bytes(&words))
}

pub use passes::loop_budget::{LoopBudgetReport, DEFAULT_LOOP_BUDGET};

pub fn instrument_spirv_loop_budget(
    spv: &[u8],
    budget: u32,
) -> Result<(Vec<u8>, LoopBudgetReport), String> {
    let mut module = load_owned_module(spv).map_err(|e| format!("SPIR-V load: {e:?}"))?;
    let report = passes::loop_budget::instrument_loop_budget(&mut module, budget);
    let words = module.assemble();
    let bytes = words_to_le_bytes(&words);
    if report.needs_revalidation() {
        tools::spirv_val_bytes(&bytes, &std::env::temp_dir()).map_err(|error| {
            format!(
                "loop budget rewrote {} loop header(s) to return on exhaustion and the result does \
                 not validate, so the module is not safe to dispatch: {error}",
                report.loops_bounded_via_early_return
            )
        })?;
    }
    Ok((bytes, report))
}

pub fn disassemble(spv: &[u8]) -> Result<String, String> {
    let m = load_owned_module(spv).map_err(|e| format!("SPIR-V load: {e:?}"))?;
    Ok(m.disassemble())
}

#[cfg(test)]
mod single_meta_parse_tests {
    use super::*;

    #[test]
    fn specialized_reflection_includes_function_constant_gated_argument_buffer() {
        let ll = r#"
@enabled.MTL_FC_INIT_7_b = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
@enabled_pred = internal addrspace(2) global i8 0, align 1

declare i1 @air.is_function_constant_defined(ptr addrspace(2))

define internal void @_GLOBAL__sub_I_enabled() section "air.static_init" {
  %value = load i8, ptr addrspace(2) @enabled.MTL_FC_INIT_7_b
  %defined = call i1 @air.is_function_constant_defined(ptr addrspace(2) @enabled.MTL_FC_INIT_7_b)
  %set = icmp ne i8 %value, 0
  %selected = select i1 %defined, i1 %set, i1 false
  %byte = zext i1 %selected to i8
  store i8 %byte, ptr addrspace(2) @enabled_pred
  ret void
}

define void @k(ptr addrspace(2) %args) {
  ret void
}

!air.vertex = !{!0}
!air.function_constants = !{!8}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.function_constant", !4, !"air.indirect_buffer", !"air.location_index", i32 30, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !5, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args"}
!4 = !{ptr addrspace(2) @enabled_pred, !"bool", !"enabled"}
!5 = !{i32 0, i32 8, i32 0, !"void", !"data", !"air.indirect_argument", !6}
!6 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_name", !"void"}
!8 = !{ptr addrspace(2) @enabled.MTL_FC_INIT_7_b, !"bool", !"enabled", i32 7, i1 false}
"#;

        let default = reflect_sanitized(
            ll,
            passes::Stage::Vertex,
            passes::TransformOptions::default(),
        )
        .expect("reflect default");
        assert!(!default
            .bindings
            .iter()
            .any(|binding| binding.metal_index == 30));

        let disabled = reflect_sanitized_specialized(
            ll,
            passes::Stage::Vertex,
            passes::TransformOptions::default(),
            &[(7, vec![0])],
        )
        .expect("reflect explicitly disabled");
        assert!(!disabled
            .bindings
            .iter()
            .any(|binding| binding.metal_index == 30));

        let enabled = reflect_sanitized_specialized(
            ll,
            passes::Stage::Vertex,
            passes::TransformOptions::default(),
            &[(7, vec![1])],
        )
        .expect("reflect enabled");
        assert!(enabled.bindings.iter().any(|binding| {
            binding.kind == reflect::ResourceKind::Buffer && binding.metal_index == 30
        }));
        assert!(enabled.bindings.iter().any(|binding| {
            binding.kind == reflect::ResourceKind::EmbeddedArgBufferBuffer
                && binding
                    .embedded_source
                    .is_some_and(|source| source.buffer_index == 30 && source.field_offset == 0)
        }));
    }

    #[test]
    fn metadata_only_reflection_reports_the_address_table_a_device_pointer_needs() {
        let ll = r#"
define void @k(ptr addrspace(1) %out, i64 %address) {
  %p = inttoptr i64 %address to ptr addrspace(1)
  %v = load i32, ptr addrspace(1) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1}
!4 = !{i32 1, !"air.thread_position_in_grid"}
"#;
        let reflection = reflect_sanitized(
            ll,
            passes::Stage::Kernel,
            passes::TransformOptions::default(),
        )
        .expect("reflect device-address kernel");
        let table = reflection
            .bindings
            .iter()
            .find(|binding| binding.kind == reflect::ResourceKind::BufferAddressTable)
            .expect("buffer-address table reflection");
        assert_eq!(
            table.descriptor.map(|descriptor| descriptor.binding),
            Some(reflect::SYNTHETIC_BINDING_BASE)
        );

        let dead = ll.replace(
            "  %v = load i32, ptr addrspace(1) %p, align 4\n  store i32 %v, ptr addrspace(1) %out, align 4\n",
            "",
        );
        assert!(!reflect_sanitized(
            &dead,
            passes::Stage::Kernel,
            passes::TransformOptions::default(),
        )
        .expect("reflect dead-pointer kernel")
        .bindings
        .iter()
        .any(|binding| binding.kind == reflect::ResourceKind::BufferAddressTable));
    }

    #[test]
    fn metadata_only_reflection_sees_a_device_pointer_a_text_scan_cannot() {
        let ll = r#"
%struct.Handles = type { ptr addrspace(1), i32 }

define void @k(ptr addrspace(1) %handles, ptr addrspace(1) %out) {
entry:
  %slot = getelementptr inbounds %struct.Handles, ptr addrspace(1) %handles, i64 0, i32 0
  %device = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  %value = load i32, ptr addrspace(1) %device, align 4
  store i32 %value, ptr addrspace(1) %out, align 4
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_name", !"Handles", !"air.arg_name", !"handles"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
"#;
        let metadata_only = reflect_sanitized(
            ll,
            passes::Stage::Kernel,
            passes::TransformOptions::default(),
        )
        .expect("reflect device-address kernel");
        assert!(
            metadata_only
                .bindings
                .iter()
                .any(|binding| binding.kind == reflect::ResourceKind::BufferAddressTable),
            "{:?}",
            metadata_only
                .bindings
                .iter()
                .map(|binding| binding.kind)
                .collect::<Vec<_>>()
        );

        let tmp = std::env::temp_dir().join(format!(
            "metal2vulkan_metadata_address_table_{}",
            std::process::id()
        ));
        let _ = std::fs::create_dir_all(&tmp);
        let (_, translated) = translate_sanitized_native_reflected(
            ll,
            passes::Stage::Kernel,
            &tmp,
            passes::TransformOptions::default(),
        )
        .expect("translate device-address kernel");
        let _ = std::fs::remove_dir_all(&tmp);
        let table_bindings = |reflection: &reflect::ShaderReflection| {
            reflection
                .bindings
                .iter()
                .filter(|binding| binding.kind == reflect::ResourceKind::BufferAddressTable)
                .filter_map(|binding| binding.descriptor.map(|descriptor| descriptor.binding))
                .collect::<Vec<_>>()
        };
        assert_eq!(
            table_bindings(&metadata_only),
            table_bindings(&translated),
            "metadata-only and reflected translation must agree on the address table"
        );
    }

    const SIMPLE_KERNEL: &str = r#"
define void @k(ptr addrspace(1) %out) {
entry:
  store i32 7, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
"#;

    #[test]
    fn production_kernel_emit_reuses_one_stage_meta_parse() {
        meta::reset_air_meta_parse_count();
        let stage_meta = parse_stage_meta(SIMPLE_KERNEL, passes::Stage::Kernel);
        tools::emit_vulkan_spirv_with_sidecar(
            SIMPLE_KERNEL,
            Path::new(""),
            stage_meta.kern.as_ref(),
            stage_meta.entry_name.as_deref(),
            stage_buffer_layouts(
                passes::Stage::Kernel,
                stage_meta.frag.as_ref(),
                stage_meta.vert.as_ref(),
                stage_meta.kern.as_ref(),
            ),
        )
        .expect("production emitter consumes threaded metadata");

        assert_eq!(meta::air_meta_parse_count(), 1);
    }

    #[test]
    fn owned_type_failure_cannot_select_alternate_construction() {
        let failure = FinishFailure::from(native::OwnedModuleFailure::TypeConstruction(
            "invalid owned type graph".to_string(),
        ));
        assert_eq!(failure.kind, FinishFailureKind::Other);
        assert_eq!(failure.error, "invalid owned type graph");
    }

    #[test]
    fn validating_primary_finish_assembles_once() {
        let tmp =
            std::env::temp_dir().join(format!("metal2vulkan_finish_once_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&tmp);
        reset_finish_assemble_count();
        spirv_module::reset_load_bytes_count();
        let spv = translate_sanitized_native(SIMPLE_KERNEL, passes::Stage::Kernel, &tmp)
            .expect("simple primary translation validates");
        tools::spirv_val_bytes(&spv, &tmp).expect("simple primary spirv-val");
        assert_eq!(
            finish_assemble_count(),
            1,
            "a validating primary must not assemble fallback bytes"
        );
        assert_eq!(
            spirv_module::load_bytes_count(),
            0,
            "production translation must not parse its serialized output for repair"
        );
    }

    #[test]
    fn selected_raw_relooper_finish_assembles_once() {
        let tmp = std::env::temp_dir().join(format!(
            "metal2vulkan_raw_relooper_finish_once_{}",
            std::process::id()
        ));
        let _ = std::fs::create_dir_all(&tmp);
        let stage_meta = parse_stage_meta(SIMPLE_KERNEL, passes::Stage::Kernel);
        let construction = construction::ConstructionCtx::new(
            SIMPLE_KERNEL,
            passes::Stage::Kernel,
            stage_meta.frag.as_ref(),
            stage_meta.vert.as_ref(),
            stage_meta.kern.as_ref(),
            stage_meta.entry_name.as_deref(),
            &tmp,
            passes::TransformOptions::default(),
            layout::AirDataLayout::from_ir(SIMPLE_KERNEL).expect("AIR datalayout"),
        );
        reset_finish_assemble_count();
        spirv_module::reset_load_bytes_count();
        native::reset_address_construction_counts();

        let finished = construction
            .construct_raw_relooper()
            .expect("raw relooper construction");
        tools::spirv_val_bytes(&finished.bytes, &tmp).expect("raw relooper spirv-val");
        assert_eq!(
            finish_assemble_count(),
            1,
            "the selected raw-relooper representation must have no intermediate assembly"
        );
        assert_eq!(
            spirv_module::load_bytes_count(),
            0,
            "raw-relooper construction must remain owned through final assembly"
        );
        assert_eq!(
            native::address_construction_count(),
            1,
            "raw-relooper address closure must be owned by interface construction"
        );
        let _ = std::fs::remove_dir_all(tmp);
    }

    #[test]
    fn reflected_translation_retains_the_finished_owned_module() {
        let tmp = std::env::temp_dir().join(format!(
            "metal2vulkan_reflected_owned_module_{}",
            std::process::id()
        ));
        let _ = std::fs::create_dir_all(&tmp);
        spirv_module::reset_load_bytes_count();

        let (spv, reflection) = translate_sanitized_native_reflected(
            SIMPLE_KERNEL,
            passes::Stage::Kernel,
            &tmp,
            passes::TransformOptions::default(),
        )
        .expect("simple reflected translation validates");

        assert!(!spv.is_empty());
        assert!(reflection.bindings.iter().any(|binding| {
            binding.kind == reflect::ResourceKind::Buffer && binding.footprint.is_some()
        }));
        assert_eq!(
            spirv_module::load_bytes_count(),
            0,
            "reflection must analyze the finished owned module without parsing output bytes"
        );
    }
}

/// The retry form of an AIR module that failed as written: every internal call inlined and pointer fields of local objects
/// forwarded (see native::inline). None when it would not change the module.
pub fn inline_and_forward_object_fields(ll: &str) -> Option<String> {
    native::inline_and_forward_object_fields(ll)
}

thread_local! {
    static ARGBUF_SAMPLERS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static OPAQUE_SAMPLERS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Clears per-thread retry flags (used on panic cleanup in the C FFI wrapper).
pub fn reset_retry_thread_state() {
    let _ = ARGBUF_SAMPLERS.try_with(|c| c.set(false));
    let _ = OPAQUE_SAMPLERS.try_with(|c| c.set(false));
    let _ = RAW_BUFFERS_FIRST.try_with(|c| c.set(false));
    let _ = LOCAL_TABLE_BDA.try_with(|c| c.set(false));
    let _ = WIDER_MEMORY.try_with(|c| c.set(false));
    let _ = ALL_BDA.try_with(|c| c.set(false));
    let _ = LOOSE_WALKS.try_with(|c| c.set(false));
    let _ = LARGE_TREES.try_with(|c| c.set(LargeTrees::Plan));
    let _ = RECORD_WORDS.try_with(|c| c.set(false));
    let _ = DEAD_BRANCH_REMOVAL.try_with(|c| c.set(None));
}

thread_local! {
    static DEAD_BRANCH_REMOVAL: std::cell::Cell<Option<bool>> = const { std::cell::Cell::new(None) };
}

pub(crate) fn dead_branch_removal() -> Option<bool> {
    DEAD_BRANCH_REMOVAL.with(|c| c.get())
}

/// Runs `f` with the blocks that cannot run removed before emission, as the retry of a module refused for what such a
/// block holds does. `constants_are_final`: no function constant gets a value after this translation, so one without a
/// value is unset. False for the specialization-constant module, whose branches on constants must all stay.
pub fn with_dead_branches_removed<R>(constants_are_final: bool, f: impl FnOnce() -> R) -> R {
    struct Guard(Option<bool>);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = DEAD_BRANCH_REMOVAL.try_with(|c| c.set(self.0));
        }
    }
    let _guard = Guard(DEAD_BRANCH_REMOVAL.with(|c| c.replace(Some(constants_are_final))));
    f()
}

/// Runs `f` with samplers held in argument buffers read through the sampler heap (the plugin's binding 1), as the retry of
/// a module that failed without it does. Off otherwise: on by default it took over sampler operands three app modules
/// already translated another way (measured on a 12,446-shader corpus).
pub fn with_argument_buffer_samplers<R>(f: impl FnOnce() -> R) -> R {
    struct RetryFlagGuard {
        prev_argbuf: bool,
        prev_raw: bool,
    }
    impl Drop for RetryFlagGuard {
        fn drop(&mut self) {
            let _ = ARGBUF_SAMPLERS.try_with(|c| c.set(self.prev_argbuf));
            let _ = RAW_BUFFERS_FIRST.try_with(|c| c.set(self.prev_raw));
        }
    }
    let _guard = RetryFlagGuard {
        prev_argbuf: ARGBUF_SAMPLERS.with(|c| c.replace(true)),
        prev_raw: RAW_BUFFERS_FIRST.with(|c| c.replace(true)),
    };
    f()
}

thread_local! {
    static RAW_BUFFERS_FIRST: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static LOCAL_TABLE_BDA: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static WIDER_MEMORY: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static RECORD_WORDS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static ALL_BDA: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static LARGE_TREES: std::cell::Cell<LargeTrees> = const { std::cell::Cell::new(LargeTrees::Plan) };
    static LOOSE_WALKS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Inside the inline retry (with_argument_buffer_samplers), every buffer is built raw before the typed construction is
/// tried; outside it the typed construction comes first, as it always has.
pub(crate) fn raw_buffers_first_on() -> bool {
    RAW_BUFFERS_FIRST.with(|c| c.get())
}

/// An integer loaded from a record is put together from its members: only on the retry of a refused module.
pub(crate) fn record_words_on() -> bool {
    RECORD_WORDS.with(|c| c.get())
}

fn with_record_words<R>(f: impl FnOnce() -> R) -> R {
    struct Guard(bool);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = RECORD_WORDS.try_with(|c| c.set(self.0));
        }
    }
    let _guard = Guard(RECORD_WORDS.with(|c| c.replace(true)));
    f()
}

pub(crate) fn wider_memory_on() -> bool {
    WIDER_MEMORY.with(|c| c.get())
}

pub(crate) fn with_wider_memory<R>(f: impl FnOnce() -> R) -> R {
    struct Guard(bool);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = WIDER_MEMORY.try_with(|c| c.set(self.0));
        }
    }
    let _guard = Guard(WIDER_MEMORY.with(|c| c.replace(true)));
    f()
}

pub(crate) fn loose_walks_on() -> bool {
    LOOSE_WALKS.with(|c| c.get())
}

fn with_loose_walks<R>(f: impl FnOnce() -> R) -> R {
    struct Guard(bool);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = LOOSE_WALKS.try_with(|c| c.set(self.0));
        }
    }
    let _guard = Guard(LOOSE_WALKS.with(|c| c.replace(true)));
    f()
}

pub(crate) fn all_bda_on() -> bool {
    ALL_BDA.with(|c| c.get())
}

/// Runs `f` with every device buffer addressed by its 64-bit address.
fn with_all_bda<T>(f: impl FnOnce() -> T) -> T {
    struct Guard(bool);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = ALL_BDA.try_with(|c| c.set(self.0));
        }
    }
    let _guard = Guard(ALL_BDA.with(|c| c.replace(true)));
    f()
}

pub(crate) fn local_table_bda_on() -> bool {
    LOCAL_TABLE_BDA.with(|c| c.get())
}

fn with_local_table_bda<R>(f: impl FnOnce() -> R) -> R {
    struct LocalTableBdaGuard(bool);
    impl Drop for LocalTableBdaGuard {
        fn drop(&mut self) {
            let _ = LOCAL_TABLE_BDA.try_with(|c| c.set(self.0));
        }
    }
    let _guard = LocalTableBdaGuard(LOCAL_TABLE_BDA.with(|c| c.replace(true)));
    f()
}

#[cfg(test)]
mod pointer_table_retry_cache_tests {
    use super::*;

    // Both caches are asked for the same text by the first pass and by the retry.
    #[test]
    fn the_large_module_memo_does_not_serve_the_first_pass_to_the_retry() {
        let ll = format!(
            r#"
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {{
entry:
  %t = alloca [2 x ptr addrspace(1)], align 8
  %s1 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %t, i32 0, i32 1
  store ptr addrspace(1) %a, ptr %t, align 8
  store ptr addrspace(1) %b, ptr %s1, align 8
  %si = getelementptr inbounds [2 x ptr addrspace(1)], ptr %t, i32 0, i32 %i
  %p = load ptr addrspace(1), ptr %si, align 8
  %v = load i32, ptr addrspace(1) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}}
{}"#,
            "; padding\n".repeat(large_memo::MIN_TEXT / 8)
        );
        let ask = || native::requires_device_address_model_for_pre_lowered_source(&ll, None, Some("k"));
        assert!(!ask());
        assert!(with_local_table_bda(ask), "the retry was served the first pass's answer");
        assert!(!ask(), "the first pass was served the retry's answer");
    }

    #[test]
    fn the_lowered_text_cache_does_not_serve_the_first_pass_to_the_retry() {
        let ll = r#"
%S = type { ptr addrspace(1) }
define private %S @make(ptr addrspace(1) %a, i32 %n) {
entry:
  %s = insertvalue %S undef, ptr addrspace(1) %a, 0
  ret %S %s
}
define void @k(ptr addrspace(1) %a) {
entry:
  %s = call %S @make(ptr addrspace(1) %a, i32 0)
  %p = extractvalue %S %s, 0
  store i32 7, ptr addrspace(1) %p, align 4
  ret void
}
"#;
        let expected = with_local_table_bda(|| native::lower_air_text(ll).to_string());
        assert_ne!(expected, ll, "the retry forwards the field of a private builder");
        with_parse_cache(|| {
            assert_eq!(native::lower_air_text(ll).as_ref(), ll);
            assert_eq!(with_local_table_bda(|| native::lower_air_text(ll).to_string()), expected);
        });
    }
}

/// Runs one translation `f` with a parse cache: each text it parses more than once (the module as written, then again by
/// every construction tier and by reflection) is parsed once on this thread and shared until mutation. Emptied when `f`
/// returns, so nothing parsed in one translation reaches the next.
pub fn with_parse_cache<R>(f: impl FnOnce() -> R) -> R {
    let _scope = ParseScope::enter();
    f()
}

pub(crate) fn argument_buffer_samplers_on() -> bool {
    ARGBUF_SAMPLERS.with(|c| c.get())
        || matches!(std::env::var("NVMTL_ARGBUF_SAMPLERS").as_deref(), Ok("1"))
}

#[cfg(test)]
mod helper_inline_retry_tests {
    #[test]
    fn a_large_tree_is_planned_only_when_nothing_else_translates() {
        let runs = std::cell::Cell::new(0);
        let run = |needs_tree: bool| {
            crate::large_trees_retry(|| {
                runs.set(runs.get() + 1);
                (crate::plans_large_trees() || !needs_tree).then_some(()).ok_or_else(|| "refused".to_string())
            })
        };
        assert_eq!((run(false), runs.replace(0)), (Ok(()), 1));
        assert_eq!((run(true), runs.replace(0)), (Ok(()), 2));
        assert_eq!(crate::large_trees_retry(|| { runs.set(runs.get() + 1); Err::<(), _>("other".into()) }), Err("other".to_string()));
        assert_eq!(runs.get(), 1, "a refusal that skipped no tree is not run again");
        assert!(crate::plans_large_trees(), "outside a retry the tree is planned");
    }

    #[test]
    fn a_refusal_that_needs_the_caller_is_not_retried() {
        let ll = "%p = select i1 %c, ptr addrspace(1) %a, ptr addrspace(1) %b";
        let error = "native emitter: visible function \"f\" is called on a live path but no linked function supplies it";
        for error in [error.to_string(), format!("{error}; raw construction failed: has no unique reaching store"),
            format!("GEP %1 index can reach any element; with integer locals: {error}"),
            "native emitter: unlinked Metal visible function table call @air.get_function_pointer_visible_function_table".to_string(),
            "native emitter: unknown global value @f.MTL_UNRESOLVED_VISIBLE_FN".to_string()]
        {
            let got = crate::chosen_pointer_bda_retry::<()>(ll, Err(error.clone()), |_| panic!("retried"));
            assert_eq!(got, Err(error));
        }
        assert!(!crate::needs_the_caller("unresolved external shader function: llvm.memcpy.p1.p1.i64"));
        assert!(!crate::needs_the_caller("pointer phi; no write survived folding"));
    }

    use super::{
        argument_buffer_samplers_on, needs_helper_inline, raw_buffers_first_on,
        ray_query_inline_retry, with_argument_buffer_samplers,
    };

    #[test]
    fn with_argument_buffer_samplers_resets_tls_on_panic() {
        assert!(!argument_buffer_samplers_on());
        assert!(!raw_buffers_first_on());
        let res = std::panic::catch_unwind(|| {
            with_argument_buffer_samplers(|| {
                assert!(argument_buffer_samplers_on());
                assert!(raw_buffers_first_on());
                panic!("simulated translator panic inside retry");
            });
        });
        assert!(res.is_err());
        assert!(!argument_buffer_samplers_on());
        assert!(!raw_buffers_first_on());
    }

    #[test]
    fn the_three_refusals_that_cannot_cross_a_call_retry() {
        assert!(needs_helper_inline("ray query: the acceleration structure operand %1 has no definition in the entry function"));
        assert!(needs_helper_inline("native emitter: owned SampledImage image, sampler, and result types are inconsistent"));
        assert!(needs_helper_inline(
            "native emitter: owned InBoundsAccessChain violates its access-chain contract: base %3 has type %7 (TypeInt 64 0), which is not a pointer type"
        ));
    }

    #[test]
    fn negative_control_other_refusals_do_not_retry() {
        assert!(!needs_helper_inline("native emitter: owned Image image, sampler, and result types are inconsistent"));
        assert!(!needs_helper_inline("ray query: the acceleration structure root %4 is not a StorageBuffer parameter"));
        assert!(!needs_helper_inline("violates its access-chain contract: the index path leaves the type"));
        let first: Result<u8, String> = Err("some other refusal".into());
        let out = ray_query_inline_retry("define void @k() {\n  ret void\n}\n", first, |_| Ok(1));
        assert_eq!(out, Err("some other refusal".into()));
    }

    #[test]
    fn a_module_the_inliner_cannot_change_keeps_the_first_refusal() {
        let first: Result<u8, String> = Err("ray query: the acceleration structure operand %1 has no definition".into());
        let out = ray_query_inline_retry("define void @k() {\n  ret void\n}\n", first, |_| Ok(1));
        assert!(out.is_err(), "nothing to inline: no second attempt");
    }
}

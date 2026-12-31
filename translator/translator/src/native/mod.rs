mod air_text;
mod arena;
pub(crate) use arena::number_pointers;
mod async_copy;
mod byte_locals;
pub(crate) mod array_elements;
pub(crate) mod texture_slots;
pub(crate) mod texture_places;
mod constant_reads;
pub(crate) use constant_reads::constant_reads;
mod matrix_memory;
pub(crate) use matrix_memory::matrix_memory_by_element;
mod padded_copies;
mod padding_copies;
pub(crate) use padded_copies::padded_copies;
pub(crate) use sampler_memory::resolve_sampler_memory;
pub(crate) use byte_locals::{byte_addressed_copies, byte_addressed_locals};
pub(crate) use padding_copies::without_padding_copies;
pub(crate) mod canonical;
mod kernel_control_points;
mod cfg;
#[cfg(test)]
mod cfg_testkit;
mod constfold;
mod atomicrmw_text;
mod diagnostics;
mod dynamic_memcpy;
#[path = "../passes/wide_ints.rs"]
mod wide_ints;
mod wide_vectors;
mod emitter;
mod emit_tiers;
pub(crate) mod icb_encode;
mod imageblock;
pub(crate) mod tile_imageblock;
mod inline;
mod local_field_forward;

/// The whole-module inline the emitter uses for an unmodeled placeholder, for a caller outside the emitter: the
/// ray-query lowering runs after emission and sees the same shape only there.
pub(crate) fn inline_all_internal_calls_for_retry(san_ll: &str) -> Option<String> {
    let out = inline::inline_all_internal_calls(san_ll)
        .or_else(|| inline::inline_all_internal_calls_ungated(san_ll))
        .map(|inlined| local_field_forward::forward_local_pointer_fields(&inlined).unwrap_or(inlined));
    #[cfg(any(debug_assertions, feature = "diag-dump"))]
    if let (Some(path), Some(text)) = (std::env::var_os("NVMTL_INLINE_RETRY_DUMP"), out.as_ref()) {
        let _ = std::fs::write(path, text);
    }
    out
}
mod inline_sampler;
mod bit_reverse;
#[cfg(test)]
use bit_reverse::lower_bit_reversal;
mod chosen_sampler;
mod chosen_texture;
pub(crate) use chosen_texture::{retry_device_texture_choices, validate_chosen_texture_heap};
mod sampler_memory;
mod stored_handles;
mod sampler_table;
pub(crate) mod ir;
mod lex;
mod opaque_image_select;
mod owned_cfg;
mod parse;
mod private_vector_word;
mod psb;
mod ptr_phi_load;
mod ptr_table_offsets;
pub(crate) use ptr_table_offsets::offset_pointer_merges;
pub(crate) use tg_merge::join_chosen_locals;
mod psb_value_select;
pub(crate) mod ray_intersection;
mod reloop_nest;
mod relooper;
mod render;
mod rewrites;
mod vec_scalar_merge;
mod atomic_image_format;
mod copy_memory_logical;
mod counted_alloca;
mod punned_access_chain;
mod short_access_chain;
mod wg_atomic;

mod tir;
mod cl_constant;
mod const_ptrtoint;
mod tg_merge;

use crate::spirv_module::Instruction;
use crate::spirv_module::Module;
use crate::spirv_module::Operand;
use std::borrow::Cow;

pub(crate) fn lower_air_text(san_ll: &str) -> ir::parse_cache::Text<'_> {
    // the pointer-table retry also inlines `private` helpers, so its text is not the first pass's
    let skip_phi = std::env::var_os("NVMTL_NO_PTR_PHI_LOAD").is_some();
    let pass = match (skip_phi, crate::local_table_bda_on()) {
        (false, false) => "lower_air_text",
        (true, false) => "lower_air_text_no_ptr_phi",
        (false, true) => "lower_air_text_bda",
        (true, true) => "lower_air_text_no_ptr_phi_bda",
    };
    // a caller that already holds the canonical text and one that holds the text as it came share all that follows
    let canonical = match canonical_air_text(san_ll) {
        // unchanged, so the result may borrow from the caller's text
        text if ir::parse_cache::same_text(&text, san_ll) => ir::parse_cache::Text::Borrowed(san_ll),
        text => text,
    };
    match canonical {
        ir::parse_cache::Text::Borrowed(text) => {
            ir::parse_cache::text_pass(pass, text, |ll| lower_canonical_text(Cow::Borrowed(ll), !skip_phi))
        }
        ir::parse_cache::Text::Shared(text) => ir::parse_cache::Text::Shared(
            match ir::parse_cache::text_pass(pass, &text, |ll| lower_canonical_text(Cow::Borrowed(ll), !skip_phi)) {
                ir::parse_cache::Text::Shared(out) => out,
                ir::parse_cache::Text::Borrowed(_) => text.clone(),
            },
        ),
    }
}

pub(crate) fn canonical_air_text(ll: &str) -> ir::parse_cache::Text<'_> {
    ir::parse_cache::text_pass("canonical", ll, canonical::canonical)
}

fn lower_canonical_text(mut text: Cow<'_, str>, sink_phi: bool) -> Cow<'_, str> {
    // Borrowed means unchanged. Keep the previous allocation even after an earlier rewrite.
    let mut apply = |pass: fn(&str) -> Cow<'_, str>| {
        if let Cow::Owned(next) = pass(&text) {
            text = Cow::Owned(next);
        }
    };
    apply(counted_alloca::lower_counted_allocas);
    apply(wide_ints::lower);
    apply(wide_vectors::lower);
    // Older toolchains encode constexpr samplers as integers in the call.
    apply(sampler_table::lower_global_sampler_tables);
    apply(inline_sampler::lower_inline_sampler_constants);
    apply(chosen_sampler::lower_chosen_samplers);
    apply(chosen_texture::index_chosen_texture_elements);
    apply(chosen_texture::choose_texture_pointers);
    apply(crate::tools::drop_shader_logging);
    apply(icb_encode::lower_command_encoders);
    apply(cl_constant::lower_cl_constant_args);
    apply(async_copy::lower_simdgroup_async_copy);
    apply(dynamic_memcpy::lower_dynamic_length_memcpy);
    apply(atomicrmw_text::lower_raw_atomicrmw);
    apply(ptr_table_offsets::offset_pointer_tables);
    if sink_phi {
        apply(ptr_phi_load::sink_pointer_phi_loads);
    }
    apply(inline::forward_builder_pointer_fields);
    apply(const_ptrtoint::hoist_threadgroup_ptrtoint);
    apply(tg_merge::merge_swapped_threadgroup_arrays);
    apply(bit_reverse::lower_bit_reversal);
    text
}

pub(crate) fn lower_air_text_owned(san_ll: String) -> String {
    // The owned path always sinks pointer phi loads, including in diagnostic mode.
    let canonical = match canonical::canonical(&san_ll) {
        Cow::Owned(text) => text,
        Cow::Borrowed(_) => san_ll,
    };
    lower_canonical_text(Cow::Owned(canonical), true).into_owned()
}

pub use diagnostics::{
    cond_other_witness_report, irreducible_region_report, param_pointee_check,
    straddle_region_report, straddle_witness_report, structured_reject_loop_classes,
    structured_reject_reasons, tir_gep_pointee_report, tir_pointee_check, tir_self_check,
    tir_storage_check, tir_structured_self_check, ParamPointeeStats, PointeeCheckStats,
    StorageCheckStats, TirCheckStats,
};
#[cfg(test)]
pub(in crate::native) use emit_tiers::emit_vulkan_spirv_from_typed_blocks;
pub use emit_tiers::{
    emit_vulkan_spirv, emit_vulkan_spirv_all_buffers_raw, emit_vulkan_spirv_all_buffers_raw_bda,
    emit_vulkan_spirv_all_buffers_raw_relooper_feed,
    emit_vulkan_spirv_all_buffers_raw_with_workgroup,
    emit_vulkan_spirv_with_primitive_phi_metadata,
};
pub(crate) use emit_tiers::{
    live_call_without_function,
    emit_vulkan_spirv_all_buffers_raw_bda_with_sidecar,
    emit_vulkan_spirv_all_buffers_raw_relooper_feed_with_sidecar,
    emit_vulkan_spirv_all_buffers_raw_with_sidecar,
    emit_vulkan_spirv_all_buffers_raw_with_workgroup_sidecar,
    emit_vulkan_spirv_pre_lowered_with_outcome, emit_vulkan_spirv_pre_lowered_with_sidecar,
    emit_vulkan_spirv_with_outcome, emit_vulkan_spirv_with_sidecar,
};
use emitter::Emitter;
use ir::LlModule;

pub(crate) fn inline_direct_function_pointer_consumers(
    san_ll: &str,
    direct_functions: &crate::fxhash::HashSet<String>,
) -> String {
    inline::inline_direct_function_pointer_consumers(san_ll, direct_functions)
}

pub(crate) use owned_cfg::{
    owned_module_failure, owned_module_failures, scalar_width_capability, OwnedModuleFailure,
};
pub(crate) use inline::relabel_phi_preds;
pub(crate) use lex::{
    matching_paren, split_instruction_operands, split_top_level, split_top_level_whitespace,
    strip_comment,
};
pub(crate) use local_field_forward::{forward_local_pointer_fields, local_names};
pub(crate) use parse::{
    dyld_imports, parse_return_type as parse_llvm_return_type,
    parse_type_prefix as parse_llvm_type_prefix,
};
pub(crate) use rewrites::close_private_vector_word_views_module;
#[cfg(test)]
pub(crate) use rewrites::{address_construction_count, reset_address_construction_counts};
pub(crate) use rewrites::{
    close_inlined_bda_pointer_tables_module, construct_cfg_functions_module,
    construct_interface_cross_binding_pointer_merges_module,
    construct_interface_cross_binding_pointer_phis_module,
    construct_interface_cross_binding_pointer_values_module, construct_opaque_image_selects_module,
    construct_atomic_storage_image_formats_module,
    split_mismatched_copy_memory_module,
    construct_composite_atomic_pointer_lvalues_module,
    construct_physical_atomic_pointer_lvalues_module, construct_workgroup_atomic_floats_module,
    eliminate_dead_pointer_values_module, eliminate_dead_values_module,
    lower_unobserved_bda_aggregate_pointer_fields_module, prune_constant_branches_module,
    prune_constant_cfg_module_if_changed, prune_unused_null_and_undef_constants_module,
    unowned_selection_header_labels,
};
use crate::fxhash::{HashMap, HashSet};
pub use rewrites::{BOUNDED_RELOOPER_MAX_BLOCKS, CFG_EMIT_RELOOPER_MAX_BLOCKS};
use spirv::{Capability, Op, StorageClass, Word};

fn add_native_module_capabilities(module: &mut Module) {
    crate::spirv_variable_ptr::lower_storage_buffer_pointer_phis(module);
    crate::spirv_variable_ptr::lower_zero_base_storage_buffer_ptr_access_chains(module);
    let (has_storage_buffer_pointer_merge, has_other_pointer_merge) =
        crate::spirv_variable_ptr::variable_pointer_requirement(module);
    module
        .capabilities
        .retain(|inst| match inst.operands.as_slice() {
            [Operand::Capability(Capability::VariablePointersStorageBuffer)] => {
                has_storage_buffer_pointer_merge
            }
            [Operand::Capability(Capability::VariablePointers)] => has_other_pointer_merge,
            _ => true,
        });
    if has_storage_buffer_pointer_merge {
        require_capability(module, Capability::VariablePointersStorageBuffer);
    }
    if has_other_pointer_merge {
        require_capability(module, Capability::VariablePointers);
    }
}

fn require_capability(module: &mut Module, capability: Capability) {
    if module.capabilities.iter().any(|inst| {
        matches!(
            inst.operands.as_slice(),
            [Operand::Capability(existing)] if *existing == capability
        )
    }) {
        return;
    }
    module.capabilities.push(Instruction::new(
        Op::Capability,
        None,
        None,
        vec![Operand::Capability(capability)],
    ));
}

#[cfg(test)]
mod tests;

#[allow(dead_code)]
pub(crate) fn requires_device_address_model_for_source(
    san_ll: &str,
    kern: Option<&crate::meta::KernMeta>,
    entry: Option<&str>,
) -> bool {
    let san_ll = lower_air_text(san_ll);
    requires_device_address_model_for_pre_lowered_source(&san_ll, kern, entry)
}

pub(crate) fn requires_device_address_model_for_pre_lowered_source(
    san_ll: &str,
    kern: Option<&crate::meta::KernMeta>,
    entry: Option<&str>,
) -> bool {
    let san_ll = vec_scalar_merge::lower_vector_scalar_pointer_merge(san_ll);
    let san_ll = inline::inline_pointer_select_consumers(&san_ll, entry).source;
    let key = emit_tiers::device_address_model_key(kern, entry);
    if let Some(known) = emit_tiers::DEVICE_ADDRESS_MODEL.get(&san_ll, &key) {
        return known;
    }
    ir::LlModule::parse_with_stage_meta(&san_ll, kern, entry).is_ok_and(|parsed| {
        let requires = emit_tiers::requires_device_address_model(&parsed);
        emit_tiers::DEVICE_ADDRESS_MODEL.put(&san_ll, key, requires);
        requires
    })
}

pub(crate) fn inline_all_internal_calls_ungated(san_ll: &str) -> Option<String> {
    inline::inline_all_internal_calls_ungated(san_ll)
}

pub(crate) use stored_handles::store_numbers_as_pointers;

pub(crate) struct LocalDevicePointerTableInfo {
    pub(crate) has_table: bool,
    pub(crate) requires_bda: bool,
    pub(crate) has_helpers: bool,
    pub(crate) stores_non_device_pointer: bool,
}

pub(crate) fn classify_local_device_pointer_table(
    san_ll: &str,
    kern: Option<&crate::meta::KernMeta>,
    entry_name: Option<&str>,
) -> Option<LocalDevicePointerTableInfo> {
    let parsed = ir::LlModule::parse_with_stage_meta(san_ll, kern, entry_name).ok()?;
    let has_table = emit_tiers::has_local_device_pointer_table(&parsed);
    let requires_bda = has_table && emit_tiers::local_pointer_table_requires_bda(&parsed);
    Some(LocalDevicePointerTableInfo {
        has_table,
        requires_bda,
        has_helpers: parsed.functions.len() > 1,
        stores_non_device_pointer: emit_tiers::stores_non_device_pointer_in_table(&parsed),
    })
}

/// See inline::inline_and_forward_object_fields: the retry form of a module that failed as written.
pub(crate) fn inline_and_forward_object_fields(san_ll: &str) -> Option<String> {
    inline::inline_and_forward_object_fields(san_ll)
}

/// See short_access_chain: an access chain that stops short of its result pointee by first-member descent only.
pub(crate) fn decay_short_access_chains_module(module: &mut crate::spirv_module::Module) -> usize {
    short_access_chain::decay_short_access_chains(module)
}

/// See punned_access_chain: a chain landing on a member whose scalar type differs from its result pointee.
pub(crate) fn retype_punned_access_chains_module(module: &mut crate::spirv_module::Module) -> usize {
    punned_access_chain::retype_punned_access_chains(module)
}

#[cfg(test)]
mod large_module_memo_tests {
    use crate::passes::{Stage, TransformOptions};

    #[test]
    fn a_large_kernels_translation_answers_its_reflections_address_question() {
        const SMALL: &str = r#"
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
        let large = format!("{SMALL}{}", "; padding\n".repeat(crate::large_memo::MIN_TEXT / 8));
        let fresh = crate::reflect_sanitized(SMALL, Stage::Kernel, TransformOptions::default())
            .expect("reflects");
        crate::translate_native_no_retry_constructed_with_options(
            &large,
            Stage::Kernel,
            TransformOptions::default(),
        )
        .expect("translates");
        let kern = crate::meta::parse_air_kernel_meta(&large);
        let key = super::emit_tiers::device_address_model_key(kern.as_ref(), Some("k"));
        assert_eq!(
            super::emit_tiers::DEVICE_ADDRESS_MODEL.get(&large, &key),
            Some(false),
            "translation must leave the answer under the key reflection asks with"
        );
        let reflected = crate::reflect_sanitized(&large, Stage::Kernel, TransformOptions::default())
            .expect("reflects");
        assert_eq!(format!("{reflected:?}"), format!("{fresh:?}"));
    }
}

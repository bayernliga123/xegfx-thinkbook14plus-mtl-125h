use super::ir::{LlType, LlValue, TypedValue};
use super::*;
use crate::meta;
use std::rc::Rc;

pub fn emit_vulkan_spirv(san_ll: &str) -> Result<Vec<u8>, String> {
    let kern = meta::parse_air_kernel_meta(san_ll);
    let entry_name = meta::entry_name(san_ll, "kernel");
    Ok(emit_vulkan_spirv_with_sidecar(
        san_ll,
        kern.as_ref(),
        entry_name.as_deref(),
        kern.as_ref().map(|meta| &meta.buffer_layouts),
    )?
    .into_bytes())
}

#[cfg(test)]
pub(in crate::native) fn emit_vulkan_spirv_from_typed_blocks(
    function_shell: &str,
    blocks: Vec<crate::native::cfg::BodyBlock>,
) -> Result<Vec<u8>, String> {
    let mut parsed = LlModule::parse(function_shell)?;
    let [function] = Rc::make_mut(&mut parsed).functions.as_mut_slice() else {
        return Err(format!(
            "native emitter: typed-block test adapter needs exactly one function, got {}",
            parsed.functions.len()
        ));
    };
    function.blocks = blocks;
    Ok(finalize_emission(Emitter::new(parsed), None)?.into_bytes())
}

pub(crate) fn emit_vulkan_spirv_with_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    emit_vulkan_spirv_with_outcome(san_ll, kern, entry_name, buffer_layouts)
        .map_err(|failure| failure.error)
}

pub(crate) fn emit_vulkan_spirv_with_outcome(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, crate::emit_sidecar::EmissionFailure> {
    emit_vulkan_spirv_inner(san_ll, false, false, kern, entry_name, buffer_layouts)
}

pub(crate) fn emit_vulkan_spirv_pre_lowered_with_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    emit_vulkan_spirv_pre_lowered_with_outcome(san_ll, kern, entry_name, buffer_layouts)
        .map_err(|failure| failure.error)
}

pub(crate) fn emit_vulkan_spirv_pre_lowered_with_outcome(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, crate::emit_sidecar::EmissionFailure> {
    emit_vulkan_spirv_inner(san_ll, false, true, kern, entry_name, buffer_layouts)
}

pub fn emit_vulkan_spirv_with_primitive_phi_metadata(san_ll: &str) -> Result<Vec<u8>, String> {
    let kern = meta::parse_air_kernel_meta(san_ll);
    let entry_name = meta::entry_name(san_ll, "kernel");
    Ok(emit_vulkan_spirv_with_primitive_phi_metadata_sidecar(
        san_ll,
        kern.as_ref(),
        entry_name.as_deref(),
        kern.as_ref().map(|meta| &meta.buffer_layouts),
    )?
    .into_bytes())
}

pub(crate) fn emit_vulkan_spirv_with_primitive_phi_metadata_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    emit_vulkan_spirv_inner(san_ll, true, false, kern, entry_name, buffer_layouts)
        .map_err(|failure| failure.error)
}

fn emit_vulkan_spirv_inner(
    san_ll: &str,
    primitive_phi_metadata: bool,
    pre_lowered: bool,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, crate::emit_sidecar::EmissionFailure> {
    let retry_debug = crate::env_vars::retry_debug();
    if retry_debug {
        eprintln!("[retry-debug] native emit: AIR normalizations start");
    }
    let san_ll = if pre_lowered {
        ir::parse_cache::Text::Borrowed(san_ll)
    } else {
        super::lower_air_text(san_ll)
    };
    let san_ll = vec_scalar_merge::lower_vector_scalar_pointer_merge(&san_ll);
    let pointer_consumers = inline::inline_pointer_select_consumers(&san_ll, entry_name);
    let san_ll = pointer_consumers.source;
    if retry_debug {
        eprintln!("[retry-debug] native emit: AIR normalizations complete; typed parse start");
    }
    let mut source = san_ll;
    let mut spliced_calls = 0usize;
    let mut first_failure = None;
    let mut inlined_all = false;
    for round in 0..MAX_CURSOR_CALL_SPLICES {
        let failure = match emit_lowered_air_text(
            &source,
            primitive_phi_metadata,
            kern,
            entry_name,
            buffer_layouts,
            pointer_consumers.requires_relooper || spliced_calls > 0,
        ) {
            Ok(emitted) => return Ok(emitted),
            Err(failure) => failure,
        };
        // Each round emits the whole module again.
        if crate::refusals_allowed().is_some_and(|limit| round >= limit) {
            return Err(failure);
        }
        // An acceleration structure the entry stores into a local object (VFX's `Raytracer { ..., accel, table }`)
        // and a helper loads back is the same shape as an unmodeled placeholder: the value cannot cross the call,
        // so the ray-query lowering finds it "defined nowhere". Inlining the helpers puts the load next to the
        // store. Measured on VFX (macOS 26.7.1): vfx_ray_tracer and the eight other RT kernels were refused this
        // way, and loginwindow divided by the thread count of the nil pipeline (#624, #569).
        let whole_inline = failure.rejected.cursor_call_sites.is_empty()
            && !inlined_all
            && (failure.error.contains("an unmodeled pointer placeholder")
                || (failure.error.contains("ray query: the acceleration structure operand")
                    && failure.error.contains("has no definition")));
        let Some(spliced) = (if whole_inline {
            inlined_all = true;
            inline::inline_all_internal_calls(&source)
        } else if failure.rejected.cursor_call_sites.is_empty() {
            None
        } else {
            inline::inline_cursor_call_sites(&source, &failure.rejected.cursor_call_sites)
        }) else {
            return Err(match first_failure {
                None => failure,
                Some(error) => crate::emit_sidecar::EmissionFailure {
                    error: format!(
                        "{error}; with {spliced_calls} refused call(s) spliced: {}",
                        failure.error
                    ),
                    rejected: failure.rejected,
                },
            });
        };
        spliced_calls += failure.rejected.cursor_call_sites.len().max(usize::from(whole_inline));
        first_failure.get_or_insert(failure.error);
        if retry_debug {
            eprintln!(
                "[retry-debug] native emit: retrying with {spliced_calls} cursor call site(s) spliced"
            );
        }
        source = std::borrow::Cow::Owned(spliced);
    }
    Err(crate::emit_sidecar::EmissionFailure::from_error(format!(
        "native emitter: more than {MAX_CURSOR_CALL_SPLICES} helper calls carry a \
         descriptor-relative byte cursor that cannot cross the call"
    )))
}

const MAX_CURSOR_CALL_SPLICES: usize = 32;

/// `requires_device_address_model` of the parse of a very large text (without primitive phi metadata), keyed by
/// everything besides the text that the parse and the question read.
pub(super) static DEVICE_ADDRESS_MODEL: crate::large_memo::LargeMemo<AddressModelKey, bool> =
    crate::large_memo::LargeMemo::new();

/// The pointer-table retry answers the question differently from the first pass, so its state is part of the key.
pub(super) type AddressModelKey = (String, Option<String>, bool);

pub(super) fn device_address_model_key(
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
) -> AddressModelKey {
    (
        format!("{} {kern:?}", crate::all_bda_on()),
        entry_name.map(str::to_owned),
        crate::local_table_bda_on(),
    )
}

fn emit_lowered_air_text(
    san_ll: &str,
    primitive_phi_metadata: bool,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
    requires_relooper: bool,
) -> Result<crate::emit_sidecar::EmittedSpirv, crate::emit_sidecar::EmissionFailure> {
    let retry_debug = crate::env_vars::retry_debug();
    let mut parsed = if primitive_phi_metadata {
        LlModule::parse_with_primitive_phi_metadata_and_stage_meta(san_ll, kern, entry_name)
    } else {
        LlModule::parse_with_stage_meta(san_ll, kern, entry_name)
    }
    .map_err(crate::emit_sidecar::EmissionFailure::from_error)?;
    let requires_device_addresses = requires_device_address_model(&parsed);
    if !primitive_phi_metadata {
        DEVICE_ADDRESS_MODEL.put(
            san_ll,
            device_address_model_key(kern, entry_name),
            requires_device_addresses,
        );
    }
    if retry_debug {
        eprintln!(
            "[retry-debug] native emit: requires_device_addresses={requires_device_addresses}"
        );
    }
    let mut raw_layout_params = if requires_device_addresses {
        HashSet::default()
    } else {
        parsed
            .functions
            .iter()
            .find(|function| entry_name.is_some_and(|entry| function.name == entry))
            .into_iter()
            .flat_map(|function| 0..function.params.len())
            .filter_map(|index| {
                parsed
                    .entry_param_requires_raw_layout(entry_name, index as u32)
                    .then_some(index as u32)
            })
            .collect::<HashSet<_>>()
    };
    // A scalar GEP can leave the source typed even when memcpy spans many buffer elements.
    if !requires_device_addresses && san_ll.contains("@llvm.memcpy.p0.p1.") {
        if let Some(entry) = parsed.functions.iter().find(|f| Some(f.name.as_str()) == entry_name) {
            let mut arrays = HashSet::<&str>::default();
            let mut sources = Vec::new();
            for inst in entry.carrier_insts() {
                if let Some(name) = inst.result.as_deref() {
                    let array = if let Some(ty) = inst.alloca_ty() {
                        let ty = parsed.resolve_known_type(ty);
                        Emitter::memcpy_array_layout(&ty).is_some()
                            || (matches!(ty, LlType::Array(..))
                                && parsed.byte_storage_roots.contains(&(entry.name.clone(), name.to_owned())))
                    } else if let Some(gep) = inst.gep() {
                        matches!(&gep.base.value, LlValue::Local(base) if arrays.contains(base.as_str()))
                    } else {
                        inst.identity_ptr_bitcast().is_some_and(|(_, base)| arrays.contains(base))
                    };
                    if array {
                        arrays.insert(name);
                    }
                }
                let Some(call) = inst.call().as_deref() else { continue };
                let [dst, src, len, volatile] = call.args.as_slice() else { continue };
                if !call.callee.starts_with("llvm.memcpy.p0.p1.")
                    || !matches!(volatile.value, LlValue::Bool(false))
                    || !matches!(len.value, LlValue::Int(1..) | LlValue::SignedInt(1..) | LlValue::Hex(1..))
                    || !matches!(&dst.value, LlValue::Local(name) if arrays.contains(name.as_str()))
                {
                    continue;
                }
                if let LlValue::Local(src) = &src.value {
                    sources.push(src.clone());
                }
            }
            for index in pointer_parameter_roots(entry, sources) {
                raw_layout_params.insert(index as u32);
            }
        }
    }
    let flat_raw_interface_params = parsed
        .functions
        .iter()
        .find(|function| entry_name.is_some_and(|entry| function.name == entry))
        .into_iter()
        .flat_map(|function| function.params.iter().enumerate())
        .filter_map(|(index, (name, _))| {
            parsed
                .call_connected_raw_params
                .contains(&(entry_name?.to_owned(), name.clone()))
                .then_some(index as u32)
        })
        .chain(raw_layout_params.iter().copied())
        .collect::<HashSet<_>>();
    if !raw_layout_params.is_empty() {
        let writable = Rc::make_mut(&mut parsed);
        mark_entry_buffer_params_raw(writable, entry_name, &raw_layout_params);
        writable.propagate_raw_buffer_params();
    }
    if requires_device_addresses {
        let refusal = |module: &LlModule| {
            module
                .functions
                .iter()
                .flat_map(|function| function.carrier_insts())
                .filter_map(|inst| inst.value_call_error().as_deref())
                .find(|error| error.contains("unsupported indirect call through function pointer"))
                .map(str::to_owned)
        };
        if refusal(&parsed).is_some() {
            // only what the emitter would emit counts: a function constant may have switched the call off
            let mut live = parsed.clone();
            live.fold_for_emission();
            if let Some(error) = refusal(&live) {
                return Err(crate::emit_sidecar::EmissionFailure::from_error(error));
            }
        }
    }
    if requires_device_addresses {
        mark_all_device_buffers_raw(&mut parsed, false);
    }
    if retry_debug {
        eprintln!("[retry-debug] native emit: typed parse complete; emission start");
    }
    let mut emitter = Emitter::new(parsed);
    if requires_device_addresses {
        emitter = emitter.with_bda_device_pointers();
    }
    if requires_relooper {
        emitter = emitter.with_relooper_feed();
    }
    let mut emitted = finalize_emission_outcome(emitter, buffer_layouts)?;
    emitted
        .sidecar
        .flat_raw_buffer_params
        .extend(flat_raw_interface_params);
    Ok(emitted)
}

/// The refusal of a call that no linked function supplies, when one is left in what the emitter would emit. A refused
/// module is asked before its retries: each of them would end at this call, seconds later for a large one.
pub(crate) fn live_call_without_function(san_ll: &str, kern: Option<&meta::KernMeta>, entry_name: Option<&str>) -> Option<String> {
    use crate::linked_functions::{no_function_for, UNRESOLVED_VISIBLE_SUFFIX};
    if !san_ll.contains(UNRESOLVED_VISIBLE_SUFFIX) {
        return None;
    }
    let mut ir = LlModule::parse_with_stage_meta(san_ll, kern, entry_name).ok()?;
    ir.entry_name.as_ref()?;
    ir.fold_for_emission();
    let live = ir.functions.iter().flat_map(|f| f.carrier_insts())
        .find_map(|inst| inst.call().as_deref()?.callee.strip_suffix(UNRESOLVED_VISIBLE_SUFFIX).map(no_function_for));
    live
}

pub(super) fn pointer_parameter_roots(
    function: &ir::LlFunction,
    mut pending: Vec<String>,
) -> HashSet<usize> {
    if pending.is_empty() {
        return HashSet::default();
    }
    let params = function
        .params
        .iter()
        .enumerate()
        .filter(|(_, (_, ty))| matches!(ty, LlType::Ptr(1)))
        .map(|(index, (name, _))| (name.as_str(), index))
        .collect::<HashMap<_, _>>();
    let mut roots = HashSet::default();
    let defs = function.carrier_insts()
        .filter_map(|inst| Some((inst.result.as_deref()?, inst)))
        .collect::<HashMap<_, _>>();
    let mut seen = HashSet::default();
    while let Some(name) = pending.pop() {
        if !seen.insert(name.clone()) {
            continue;
        }
        if let Some(index) = params.get(name.as_str()) {
            roots.insert(*index);
            continue;
        }
        let Some(inst) = defs.get(name.as_str()) else {
            continue;
        };
        if let Some(gep) = inst.gep().as_deref() {
            if let LlValue::Local(base) = &gep.base.value {
                pending.push(base.clone());
            }
        } else if let Some((_, base)) = inst.identity_ptr_bitcast() {
            pending.push(base.to_string());
        } else if inst.opcode == "freeze"
            || inst.phi_incoming().is_some()
            || inst.select_arms().is_some()
        {
            inst.visit_uses(|source| pending.push(source.to_string()));
        }
    }
    roots
}

fn type_contains_device_pointer(
    ty: &LlType,
    types: &HashMap<String, LlType>,
    seen: &mut HashSet<String>,
) -> bool {
    match ty {
        LlType::Ptr(1 | 2) => true,
        LlType::Array(elem, 1..) => type_contains_device_pointer(elem, types, seen),
        LlType::Struct(fields) | LlType::PackedStruct(fields) => fields
            .iter()
            .any(|field| type_contains_device_pointer(field, types, seen)),
        LlType::Named(name) => {
            if !seen.insert(name.clone()) {
                return false;
            }
            types
                .get(name)
                .is_some_and(|inner| type_contains_device_pointer(inner, types, seen))
        }
        _ => false,
    }
}

fn type_has_device_pointer_array(
    ty: &LlType,
    types: &HashMap<String, LlType>,
    seen: &mut HashSet<String>,
) -> bool {
    match ty {
        LlType::Array(elem, 1..) => type_contains_device_pointer(elem, types, &mut HashSet::default()),
        LlType::Struct(fields) | LlType::PackedStruct(fields) => fields
            .iter()
            .any(|field| type_has_device_pointer_array(field, types, seen)),
        LlType::Named(name) => {
            if !seen.insert(name.clone()) {
                return false;
            }
            types
                .get(name)
                .is_some_and(|inner| type_has_device_pointer_array(inner, types, seen))
        }
        _ => false,
    }
}

fn has_ambiguous_local_device_pointer_slot(parsed: &LlModule) -> bool {
    let slot_params = crate::native::tir::readonly_slot_params(&parsed.functions);
    for function in &parsed.functions {
        let Some(tir_blocks) = function
            .blocks
            .iter()
            .map(|block| block.typed.as_deref())
            .collect::<Option<Vec<_>>>()
        else {
            continue;
        };
        let pointer_pointees: HashMap<String, LlType> = parsed
            .ptr_pointees
            .iter()
            .filter(|((func, _), _)| func == &function.name)
            .map(|((_, name), ty)| (name.clone(), ty.clone()))
            .collect();
        let local_alloca_pointees: HashMap<String, LlType> = parsed
            .local_alloca_pointees
            .iter()
            .filter(|((func, _), _)| func == &function.name)
            .map(|((_, name), ty)| (name.clone(), ty.clone()))
            .collect();
        let reaching = crate::native::tir::analyze_tir_local_pointer_slots(
            &tir_blocks,
            &function.params,
            Some(parsed),
            &parsed.types,
            &pointer_pointees,
            &local_alloca_pointees,
            &slot_params,
            false,
        );
        if reaching.has_ambiguous_device_pointer_load() {
            return true;
        }
    }
    false
}

pub(in crate::native) fn has_local_device_pointer_table(parsed: &LlModule) -> bool {
    parsed.functions.iter().any(|function| {
        function.carrier_insts().any(|inst| {
            inst.alloca_ty().as_ref().is_some_and(|ty| {
                type_has_device_pointer_array(ty, &parsed.types, &mut HashSet::default())
            })
        })
    }) || has_ambiguous_local_device_pointer_slot(parsed)
}

/// Whether a zero read in place of a table load fails the first pass. A module that also copies pointers loaded
/// from one stack slot into another is left as it was: MPSLSTMMultiInputKernel does that, it translates today
/// with such zero reads, and its address-path translation has not been run on a GPU.
pub(in crate::native) fn zero_load_needs_table_retry(parsed: &LlModule) -> bool {
    has_local_device_pointer_table(parsed)
        && !parsed.functions.iter().any(|function| {
            let loaded = function
                .carrier_insts()
                .filter(|inst| inst.load().is_some())
                .filter_map(|inst| inst.result.as_deref())
                .collect::<HashSet<_>>();
            function.carrier_insts().any(|inst| {
                inst.store().as_deref().is_some_and(|(object, ptr)| {
                    matches!(ptr.ty, LlType::Ptr(0))
                        && matches!(object.ty, LlType::Ptr(_))
                        && matches!(&object.value, LlValue::Local(name) if loaded.contains(name.as_str()))
                })
            })
        })
}

pub(in crate::native) fn local_pointer_table_requires_bda(parsed: &LlModule) -> bool {
    fn is_constant_index(value: &LlValue) -> bool {
        matches!(
            value,
            LlValue::Zero | LlValue::Int(_) | LlValue::SignedInt(_) | LlValue::Hex(_)
        )
    }
    fn operand_local(op: &crate::native::tir::TirOperand) -> Option<&str> {
        match op {
            crate::native::tir::TirOperand::Value { name, .. } => Some(name.as_str()),
            _ => None,
        }
    }

    for function in &parsed.functions {
        let mut slots = function
            .carrier_insts()
            .filter(|i| {
                i.alloca_ty().as_ref().is_some_and(|ty| {
                    type_has_device_pointer_array(ty, &parsed.types, &mut HashSet::default())
                })
            })
            .filter_map(|i| i.result.as_deref())
            .collect::<HashSet<_>>();
        if slots.is_empty() {
            continue;
        }
        let mut dynamic_slots = HashSet::<&str>::default();
        // Trace each extract once. Storing both copies of each nested pair enumerates 2^n paths.
        let defs = function.carrier_insts()
            .filter_map(|i| Some((i.result.as_deref()?, i)))
            .collect::<HashMap<_, _>>();
        let extracted = function.carrier_insts().filter(|i| i.opcode == "extractvalue").filter_map(|i| {
            let LlValue::Local(source) = tir::extracted_value(i, &defs)? else { return None };
            Some((i.result.as_deref()?, source))
        }).collect::<HashMap<_, _>>();
        let mut addresses = HashSet::<&str>::default();
        let mut changed = true;
        while changed {
            changed = false;
            for inst in function.carrier_insts() {
                let Some(name) = inst.result.as_deref() else {
                    continue;
                };
                if inst.opcode == "phi" && inst.uses_any(|v| addresses.contains(v)) {
                    return true;
                }
                match inst.opcode.as_str() {
                    "extractvalue" => {
                        if extracted.get(name).is_some_and(|src| slots.contains(src.as_str())) {
                            changed |= slots.insert(name);
                        }
                    }
                    "getelementptr" => {
                        if let Some(gep) = inst.gep().as_deref() {
                            if let LlValue::Local(base) = &gep.base.value {
                                if slots.contains(base.as_str()) {
                                    changed |= slots.insert(name);
                                    if dynamic_slots.contains(base.as_str())
                                        || gep.indices.iter().any(|i| !is_constant_index(&i.value))
                                    {
                                        changed |= dynamic_slots.insert(name);
                                    }
                                }
                                if addresses.contains(base.as_str()) {
                                    changed |= addresses.insert(name);
                                }
                            }
                        }
                    }
                    "bitcast" | "addrspacecast" | "freeze" | "metal2vulkan.inline_parameter" => {
                        if let Some(src) = inst.operands.first().and_then(operand_local) {
                            if slots.contains(src) {
                                changed |= slots.insert(name);
                            }
                            if dynamic_slots.contains(src) {
                                changed |= dynamic_slots.insert(name);
                            }
                            if addresses.contains(src) {
                                changed |= addresses.insert(name);
                            }
                        }
                    }
                    "select" => {
                        if inst.uses_any(|v| addresses.contains(v)) {
                            changed |= addresses.insert(name);
                        }
                    }
                    "load" => {
                        if let Some(load) = inst.load().as_deref() {
                            if matches!(load.result_ty, LlType::Ptr(1 | 2)) {
                                if let LlValue::Local(p) = &load.ptr.value {
                                    if dynamic_slots.contains(p.as_str()) {
                                        return true;
                                    }
                                    if slots.contains(p.as_str()) {
                                        changed |= addresses.insert(name);
                                    }
                                }
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
    }
    has_ambiguous_local_device_pointer_slot(parsed)
}

/// True when a pointer that is not a device pointer, alone or inside an aggregate, may be stored into a local
/// device-pointer table. The pointer-table retry keeps device addresses in those slots and has no value for any
/// other pointer. Only a store into a stack object that is visibly something else, and is never copied from,
/// passes (MPS topK keeps its table's address, nulls and handles in a second local struct).
pub(in crate::native) fn stores_non_device_pointer_in_table(parsed: &LlModule) -> bool {
    fn holds(ty: &LlType, types: &HashMap<String, LlType>, depth: u32) -> bool {
        match ty {
            LlType::Ptr(addrspace) => !matches!(addrspace, 1 | 2),
            LlType::Array(elem, _) | LlType::Vector(elem, _) => holds(elem, types, depth),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.iter().any(|field| holds(field, types, depth)),
            LlType::Named(name) => {
                depth < 16
                    && types
                        .get(name)
                        .is_some_and(|inner| holds(inner, types, depth + 1))
            }
            _ => false,
        }
    }
    parsed.functions.iter().any(|function| {
        // every stack address whose object is known here: name -> (alloca, is a table)
        let mut roots: HashMap<&str, (&str, bool)> = HashMap::default();
        let mut copied_from = HashSet::<&str>::default();
        for inst in function.carrier_insts() {
            if let Some(name) = inst.result.as_deref() {
                if let Some(ty) = inst.alloca_ty().as_ref() {
                    let table =
                        type_has_device_pointer_array(ty, &parsed.types, &mut HashSet::default());
                    roots.insert(name, (name, table));
                    continue;
                }
                let base = match inst.gep().as_deref() {
                    Some(gep) => match &gep.base.value {
                        LlValue::Local(base) => roots.get(base.as_str()).copied(),
                        _ => None,
                    },
                    None if matches!(inst.opcode.as_str(), "bitcast" | "addrspacecast") => {
                        match inst.operands.first() {
                            Some(crate::native::tir::TirOperand::Value { name, .. }) => {
                                roots.get(name.as_str()).copied()
                            }
                            _ => None,
                        }
                    }
                    None => None,
                };
                if let Some(base) = base {
                    roots.insert(name, base);
                }
            }
            let call = inst
                .call()
                .as_deref()
                .cloned()
                .or_else(|| inst.emit_scan_call().and_then(Result::ok).cloned());
            if let Some(call) = call {
                if call.callee.starts_with("llvm.mem") && !call.callee.starts_with("llvm.memset.") {
                    if let Some(LlValue::Local(source)) = call.args.get(1).map(|arg| &arg.value) {
                        if let Some(&(root, _)) = roots.get(source.as_str()) {
                            copied_from.insert(root);
                        }
                    }
                }
            }
        }
        function.carrier_insts().any(|inst| {
            inst.store().as_deref().is_some_and(|(object, ptr)| {
                if !matches!(ptr.ty, LlType::Ptr(0)) || !holds(&object.ty, &parsed.types, 0) {
                    return false;
                }
                let target = match &ptr.value {
                    LlValue::Local(name) => roots.get(name.as_str()),
                    _ => None,
                };
                !matches!(target, Some(&(root, false)) if !copied_from.contains(root))
            })
        })
    })
}

pub(super) fn requires_device_address_model(parsed: &LlModule) -> bool {
    if crate::all_bda_on() || crate::local_table_bda_on() && local_pointer_table_requires_bda(parsed) {
        return true;
    }
    fn local_is(value: &LlValue, values: &HashSet<String>) -> bool {
        matches!(value, LlValue::Local(name) if values.contains(name))
    }

    fn is_constant_index(value: &LlValue) -> bool {
        matches!(
            value,
            LlValue::Zero | LlValue::Int(_) | LlValue::SignedInt(_) | LlValue::Hex(_)
        )
    }

    fn gep_reaches_float(source: &LlType, indices: &[TypedValue]) -> bool {
        let mut current = source.clone();
        for index in indices.iter().skip(1) {
            current = match current {
                LlType::Array(element, _) | LlType::Vector(element, _) => *element,
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let member = match index.value {
                        LlValue::Int(value) | LlValue::Hex(value) => usize::try_from(value).ok(),
                        LlValue::SignedInt(value) => usize::try_from(value).ok(),
                        LlValue::Zero => Some(0),
                        _ => None,
                    };
                    let Some(field) = member.and_then(|member| fields.get(member)).cloned() else {
                        return false;
                    };
                    field
                }
                _ => return false,
            };
        }
        current == LlType::Float
    }

    let functions_by_name = parsed
        .functions
        .iter()
        .map(|function| (function.name.as_str(), function))
        .collect::<HashMap<_, _>>();
    let has_device_buffer_array =
        parsed
            .metadata_data_buffer_params
            .iter()
            .any(|(function_name, parameter_name)| {
                parsed.functions.iter().any(|function| {
                    function.name == *function_name
                        && function.params.iter().any(|(name, ty)| {
                            name == parameter_name && matches!(ty, LlType::Ptr(0))
                        })
                })
            });

    for function in &parsed.functions {
        let aliases = function
            .carrier_insts()
            .filter_map(|inst| inst.identity_ptr_bitcast())
            .map(|(result, base)| (result.to_string(), base.to_string()))
            .collect::<HashMap<_, _>>();
        for inst in function.carrier_insts() {
            let Some(call) = inst.call().as_deref() else {
                continue;
            };
            if !call.callee.starts_with("air.atomic.global") || !call.callee.ends_with(".i32") {
                continue;
            }
            let Some(LlValue::Local(argument)) = call.args.first().map(|arg| &arg.value) else {
                continue;
            };
            let mut root = argument;
            let mut seen = HashSet::default();
            while seen.insert(root.clone()) {
                let Some(base) = aliases.get(root) else {
                    break;
                };
                root = base;
            }
            let inferred_float = parsed
                .ptr_pointees
                .get(&(function.name.clone(), root.clone()))
                .or_else(|| {
                    parsed
                        .metadata_primitive_buffer_pointees
                        .get(&(function.name.clone(), root.clone()))
                })
                .is_some_and(|pointee| matches!(pointee, LlType::Float));
            let gep_float = function.carrier_insts().any(|inst| {
                inst.result.as_ref() == Some(root)
                    && inst
                        .gep()
                        .as_deref()
                        .is_some_and(|gep| gep_reaches_float(&gep.source_ty, &gep.indices))
            });
            if inferred_float || gep_float {
                return true;
            }
        }
    }

    let mut address_consuming_params = HashSet::<(String, usize)>::default();
    for function in &parsed.functions {
        for (index, (param, ty)) in function.params.iter().enumerate() {
            if !matches!(ty, LlType::Ptr(1)) {
                continue;
            }
            let consumed = function.carrier_insts().any(|inst| {
                inst.gep().as_deref().is_some_and(
                    |gep| matches!(&gep.base.value, LlValue::Local(name) if name == param),
                ) || inst.load().as_deref().is_some_and(
                    |load| matches!(&load.ptr.value, LlValue::Local(name) if name == param),
                ) || inst.store().as_deref().is_some_and(
                    |(_, pointer)| matches!(&pointer.value, LlValue::Local(name) if name == param),
                ) || inst.call().as_deref().is_some_and(|call| {
                    (call.callee.starts_with("air.atomic.global")
                        || call.callee.starts_with("llvm.memset.")
                        || call.callee.starts_with("llvm.memcpy.")
                        || call.callee.starts_with("llvm.memmove."))
                        && call
                            .args
                            .iter()
                            .any(|arg| matches!(&arg.value, LlValue::Local(name) if name == param))
                }) || ((inst.opcode == "freeze" || inst.phi_incoming().is_some() || inst.select_arms().is_some()) && {
                    let mut used = false;
                    inst.visit_uses(|source| used |= source == param);
                    used
                })
            });
            if consumed {
                address_consuming_params.insert((function.name.clone(), index));
            }
        }
    }
    let mut changed = true;
    while changed {
        changed = false;
        for function in &parsed.functions {
            let params = function
                .params
                .iter()
                .enumerate()
                .map(|(index, (name, _))| (name.as_str(), index))
                .collect::<HashMap<_, _>>();
            for inst in function.carrier_insts() {
                let Some(call) = inst.call().as_deref() else {
                    continue;
                };
                if !functions_by_name.contains_key(call.callee.as_str()) {
                    continue;
                }
                for (callee_index, arg) in call.args.iter().enumerate() {
                    if !address_consuming_params.contains(&(call.callee.clone(), callee_index)) {
                        continue;
                    }
                    let LlValue::Local(argument) = &arg.value else {
                        continue;
                    };
                    let Some(caller_index) = params.get(argument.as_str()).copied() else {
                        continue;
                    };
                    if address_consuming_params.insert((function.name.clone(), caller_index)) {
                        changed = true;
                    }
                }
            }
        }
    }

    let mut atomic_consuming_params = HashSet::<(String, usize)>::default();
    for function in &parsed.functions {
        let mut arguments = Vec::new();
        for inst in function.carrier_insts() {
            let Some(call) = inst.call().as_deref() else {
                continue;
            };
            // Float add/sub need a typed float pointer even when the slot also has bitwise atomics.
            if !call.callee.starts_with("air.atomic.global") || call.callee.ends_with(".f32") {
                continue;
            }
            for arg in &call.args {
                let LlValue::Local(argument) = &arg.value else {
                    continue;
                };
                arguments.push(argument.clone());
            }
        }
        atomic_consuming_params.extend(pointer_parameter_roots(function, arguments)
            .into_iter().map(|index| (function.name.clone(), index)));
    }
    let mut changed = true;
    while changed {
        changed = false;
        for function in &parsed.functions {
            let mut arguments = Vec::new();
            for inst in function.carrier_insts() {
                let Some(call) = inst.call().as_deref() else {
                    continue;
                };
                if !functions_by_name.contains_key(call.callee.as_str()) {
                    continue;
                }
                for (callee_index, arg) in call.args.iter().enumerate() {
                    if !atomic_consuming_params.contains(&(call.callee.clone(), callee_index)) {
                        continue;
                    }
                    let LlValue::Local(argument) = &arg.value else {
                        continue;
                    };
                    arguments.push(argument.clone());
                }
            }
            for caller_index in pointer_parameter_roots(function, arguments) {
                changed |= atomic_consuming_params.insert((function.name.clone(), caller_index));
            }
        }
    }

    if atomic_consuming_params
        .iter()
        .any(|(function_name, index)| {
            functions_by_name
                .get(function_name.as_str())
                .and_then(|function| function.params.get(*index))
                .is_some_and(|(name, ty)| {
                    matches!(ty, LlType::Ptr(1))
                        && parsed
                            .metadata_primitive_buffer_pointees
                            .get(&(function_name.clone(), name.clone()))
                            .is_some_and(|pointee| matches!(pointee, LlType::Float))
                })
        })
    {
        return true;
    }

    for function in &parsed.functions {
        let generic_device_address_bases = function
            .carrier_insts()
            .filter_map(|inst| inst.gep().as_deref())
            .filter(|gep| matches!(gep.source_ty, LlType::Ptr(1)))
            .filter_map(|gep| match &gep.base.value {
                LlValue::Local(name) => Some(name.clone()),
                _ => None,
            })
            .collect::<HashSet<_>>();
        let mut argument_buffer_addresses = function
            .carrier_insts()
            .filter(|inst| matches!(inst.result_ty.as_ref(), Some(LlType::Ptr(1 | 2))))
            .filter(|inst| {
                inst.load()
                    .as_deref()
                    .is_some_and(|load| matches!(load.ptr.ty, LlType::Ptr(2)))
            })
            .filter_map(|inst| inst.result.clone())
            .collect::<HashSet<_>>();
        let mut changed = true;
        while changed {
            changed = false;
            for inst in function.carrier_insts() {
                let Some(result) = inst.result.as_ref() else {
                    continue;
                };
                // phi and select carry `ptr` without its address space, so the operands decide
                if argument_buffer_addresses.contains(result)
                    || !matches!(inst.result_ty.as_ref(), Some(LlType::Ptr(_)))
                {
                    continue;
                }
                if matches!(
                    inst.opcode.as_str(),
                    "bitcast" | "freeze" | "phi" | "select"
                ) {
                    let mut source_is_address = false;
                    inst.visit_uses(|name| {
                        source_is_address |= argument_buffer_addresses.contains(name)
                    });
                    if source_is_address {
                        argument_buffer_addresses.insert(result.clone());
                        changed = true;
                    }
                }
            }
        }
        if function.carrier_insts().any(|inst| {
            inst.gep()
                .as_deref()
                .is_some_and(|gep| local_is(&gep.base.value, &argument_buffer_addresses))
                || inst
                    .load()
                    .as_deref()
                    .is_some_and(|load| local_is(&load.ptr.value, &argument_buffer_addresses))
                || inst.store().as_deref().is_some_and(|(_, pointer)| {
                    local_is(&pointer.value, &argument_buffer_addresses)
                })
                || inst.call().as_deref().is_some_and(|call| {
                    call.args.iter().enumerate().any(|(index, arg)| {
                        local_is(&arg.value, &argument_buffer_addresses)
                            && (call.callee.starts_with("air.atomic.global")
                                || call.callee.starts_with("llvm.memset.")
                                || call.callee.starts_with("llvm.memcpy.")
                                || call.callee.starts_with("llvm.memmove.")
                                || address_consuming_params.contains(&(call.callee.clone(), index)))
                    })
                })
        }) {
            return true;
        }

        let mut raw_param_offsets = function
            .params
            .iter()
            .filter(|(name, ty)| {
                matches!(ty, LlType::Ptr(1))
                    && parsed
                        .raw_buffer_params
                        .contains(&(function.name.clone(), name.clone()))
            })
            .map(|(name, _)| (name.clone(), false))
            .collect::<HashMap<_, _>>();
        let mut changed = true;
        while changed {
            changed = false;
            for inst in function.carrier_insts() {
                let Some(result) = inst.result.as_ref() else {
                    continue;
                };
                if raw_param_offsets.contains_key(result) {
                    continue;
                }
                let derived = if let Some(gep) = inst.gep().as_deref() {
                    let LlValue::Local(base) = &gep.base.value else {
                        continue;
                    };
                    raw_param_offsets.get(base).copied().map(|dynamic| {
                        dynamic
                            || gep
                                .indices
                                .iter()
                                .any(|index| !is_constant_index(&index.value))
                    })
                } else if let Some((_, base)) = inst.identity_ptr_bitcast() {
                    raw_param_offsets.get(base).copied()
                } else {
                    None
                };
                if let Some(dynamic) = derived {
                    raw_param_offsets.insert(result.clone(), dynamic);
                    changed = true;
                }
            }
        }
        if function.carrier_insts().any(|inst| {
            inst.call().as_deref().is_some_and(|call| {
                !call.callee.starts_with("air.")
                    && !call.callee.starts_with("llvm.")
                    && call.args.iter().enumerate().any(|(index, arg)| {
                        atomic_consuming_params.contains(&(call.callee.clone(), index))
                            && matches!(
                                &arg.value,
                                LlValue::Local(name)
                                    if raw_param_offsets.get(name) == Some(&true)
                            )
                    })
            })
        }) {
            return true;
        }

        let mut addresses = function
            .carrier_insts()
            .filter(|inst| {
                matches!(inst.result_ty.as_ref(), Some(LlType::Ptr(1)))
                    || (matches!(inst.result_ty.as_ref(), Some(LlType::Ptr(0)))
                        && inst
                            .result
                            .as_ref()
                            .is_some_and(|name| generic_device_address_bases.contains(name)))
            })
            .filter(|inst| {
                if inst.opcode == "load" {
                    return inst.load().as_deref().is_some_and(|load| {
                        matches!(load.ptr.ty, LlType::Ptr(1)) || has_device_buffer_array
                    });
                }
                if inst.opcode != "inttoptr" {
                    return false;
                }
                inst.operands
                    .first()
                    .and_then(|operand| operand.as_typed_value())
                    .is_some_and(|source| {
                        !matches!(
                            source.value,
                            LlValue::Zero
                                | LlValue::Int(0)
                                | LlValue::SignedInt(0)
                                | LlValue::Hex(0)
                        )
                    })
            })
            .filter_map(|inst| inst.result.clone())
            .collect::<HashSet<_>>();
        if addresses.is_empty() {
            continue;
        }

        let mut changed = true;
        while changed {
            changed = false;
            for inst in function.carrier_insts() {
                let Some(result) = inst.result.as_ref() else {
                    continue;
                };
                if addresses.contains(result)
                    || !matches!(
                        inst.result_ty.as_ref(),
                        Some(LlType::Ptr(0) | LlType::Ptr(1))
                    )
                {
                    continue;
                }
                let forwards_address = inst.opcode == "bitcast"
                    || inst.opcode == "freeze"
                    || inst.opcode == "phi"
                    || inst.opcode == "select";
                if forwards_address {
                    let mut source_is_address = false;
                    inst.visit_uses(|name| source_is_address |= addresses.contains(name));
                    if source_is_address {
                        addresses.insert(result.clone());
                        changed = true;
                    }
                }
            }
        }

        for inst in function.carrier_insts() {
            if inst
                .gep()
                .as_deref()
                .is_some_and(|gep| local_is(&gep.base.value, &addresses))
                || inst
                    .load()
                    .as_deref()
                    .is_some_and(|load| local_is(&load.ptr.value, &addresses))
                || inst.store().as_deref().is_some_and(|(value, pointer)| {
                    local_is(&value.value, &addresses) || local_is(&pointer.value, &addresses)
                })
            {
                return true;
            }

            let Some(call) = inst.call().as_deref() else {
                continue;
            };
            let consumes_address = call.callee == "mtl.force_not_checked.load.i64.p1"
                || call.callee == "air.get_data_pointer_instance_acceleration_structure"
                || call.callee.starts_with("air.atomic.global")
                || call.callee.starts_with("llvm.memset.")
                || call.callee.starts_with("llvm.memcpy.")
                || call.callee.starts_with("llvm.memmove.")
                || (!call.callee.starts_with("air.") && !call.callee.starts_with("llvm."));
            if consumes_address && call.args.iter().any(|arg| local_is(&arg.value, &addresses)) {
                return true;
            }
        }
    }
    false
}

fn finalize_emission(
    emitter: Emitter,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    finalize_emission_outcome(emitter, buffer_layouts).map_err(|failure| failure.error)
}

fn finalize_all_buffers_raw_emission(
    emitter: Emitter,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    let mut emitted = finalize_emission(emitter, buffer_layouts)?;
    emitted.sidecar.all_device_buffers_raw = true;
    Ok(emitted)
}

/// `OpPtrAccessChain` with one index steps by the type its base points at, and its result points at that type too.
/// Later passes make the result type agree with the base but keep the index, which would then read another element.
fn check_memory_steps(module: &Module) -> Result<(), String> {
    let definitions: HashMap<Word, &Instruction> = module
        .types_global_values
        .iter()
        .filter_map(|instruction| Some((instruction.result_id?, instruction)))
        .collect();
    // not Private: a pointer the emitter could not model is a private zero until a later pass replaces it
    let memory_pointee = |pointer_type: Word| match definitions.get(&pointer_type)?.operands.as_slice() {
        [Operand::StorageClass(StorageClass::Workgroup | StorageClass::Function),
         Operand::IdRef(pointee)] => Some(*pointee),
        _ => None,
    };
    let bits = |ty: Word| {
        let mut ty = definitions.get(&ty)?;
        let mut lanes = 1;
        if let (Op::TypeVector, [Operand::IdRef(lane), Operand::LiteralBit32(count)]) = (ty.class.opcode, ty.operands.as_slice()) {
            (lanes, ty) = (if *count == 3 { 4 } else { *count }, definitions.get(lane)?);
        }
        match (ty.class.opcode, ty.operands.first()) {
            (Op::TypeInt | Op::TypeFloat, Some(Operand::LiteralBit32(width))) => Some(lanes * width),
            _ => None,
        }
    };
    for function in &module.functions {
        let types: HashMap<Word, Word> = function
            .parameters
            .iter()
            .chain(function.blocks.iter().flat_map(|block| &block.instructions))
            .filter_map(|instruction| Some((instruction.result_id?, instruction.result_type?)))
            .collect();
        let made = |id: Word| {
            function.blocks.iter().flat_map(|block| &block.instructions).find(|instruction| instruction.result_id == Some(id))
        };
        let pointee = |id: Word| types.get(&id).copied().or_else(|| definitions.get(&id)?.result_type).and_then(memory_pointee);
        let steps_right = |root: Word, step: Word| {
            let same = |have: Word| have == step || bits(have).is_some_and(|have| bits(step) == Some(have));
            match made(root) {
                // A pointer read from a table has a type for the time being: later passes put the table's pointers there.
                Some(by) if matches!(by.class.opcode, Op::Load | Op::Undef) => true,
                // So has a choice. What it chooses between are arrays, or elements.
                Some(by) if matches!(by.class.opcode, Op::Phi | Op::Select) => {
                    let arms = match by.class.opcode {
                        Op::Select => by.operands[1..].iter().collect::<Vec<_>>(),
                        _ => by.operands.iter().step_by(2).collect(),
                    };
                    arms.into_iter().all(|arm| match arm {
                        Operand::IdRef(arm) => pointee(*arm).is_none_or(|have| {
                            let element = definitions.get(&have).filter(|ty| ty.class.opcode == Op::TypeArray);
                            match element.and_then(|ty| ty.operands.first()) {
                                Some(Operand::IdRef(element)) => same(*element),
                                _ => same(have),
                            }
                        }),
                        _ => true,
                    })
                }
                _ => pointee(root).is_none_or(same),
            }
        };
        // Whether a chain ends inside a row: the array or vector it ends in is an element of another array.
        let ends_in_row = |chain: &Instruction| {
            let [Operand::IdRef(root), path @ ..] = chain.operands.as_slice() else { return false };
            let Some(mut ty) = pointee(*root) else { return false };
            let (mut rows, mut in_array) = (false, false);
            for index in path {
                let Some(def) = definitions.get(&ty) else { return false };
                let next = match def.class.opcode {
                    Op::TypeArray | Op::TypeVector => {
                        rows = in_array;
                        in_array = def.class.opcode == Op::TypeArray;
                        def.operands.first()
                    }
                    Op::TypeStruct => {
                        rows = false;
                        in_array &= def.operands.len() == 1;
                        let Operand::IdRef(index) = index else { return false };
                        match definitions.get(index).map(|index| index.operands.as_slice()) {
                            Some([Operand::LiteralBit32(member)]) => def.operands.get(*member as usize),
                            Some([Operand::LiteralBit64(member)]) => def.operands.get(*member as usize),
                            _ => None,
                        }
                    }
                    _ => None,
                };
                let Some(Operand::IdRef(next)) = next else { return false };
                ty = *next;
            }
            rows
        };
        // A pointer into a row leaves it when it steps on, and SPIR-V has no address there.
        let in_a_row = |base: Word| {
            let (mut pending, mut seen) = (vec![base], HashSet::default());
            while let Some(id) = pending.pop() {
                let Some(by) = made(id).filter(|_| seen.insert(id)) else { continue };
                let arms = match by.class.opcode {
                    Op::AccessChain | Op::InBoundsAccessChain if ends_in_row(by) => return true,
                    Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject => &by.operands[..1],
                    Op::Select => &by.operands[1..],
                    Op::Phi => &by.operands[..],
                    _ => continue,
                };
                pending.extend(arms.iter().filter_map(|arm| match arm { Operand::IdRef(id) => Some(*id), _ => None }));
            }
            false
        };
        for instruction in function.blocks.iter().flat_map(|block| &block.instructions) {
            let (Op::PtrAccessChain, [Operand::IdRef(base), Operand::IdRef(index), rest @ ..], Some(result)) =
                (instruction.class.opcode, instruction.operands.as_slice(), instruction.result_type)
            else {
                continue;
            };
            let Some(step) = memory_pointee(result) else { continue };
            let zero = definitions.get(index).is_some_and(|index| matches!(index.operands.as_slice(),
                [Operand::LiteralBit32(0)] | [Operand::LiteralBit64(0)]));
            if !zero && in_a_row(*base) {
                return Err("native emitter: memory step mismatch: a pointer into a row of local or threadgroup \
                            memory steps out of it".into());
            }
            if !rest.is_empty() {
                continue;
            }
            if !zero && !steps_right(*base, step) {
                return Err("native emitter: memory step mismatch: a pointer into local or threadgroup memory steps by \
                            another size than its elements have".into());
            }
        }
    }
    Ok(())
}

fn finalize_emission_outcome(
    emitter: Emitter,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, crate::emit_sidecar::EmissionFailure> {
    let (mut module, sidecar) = emitter.emit_with_sidecar(buffer_layouts)?;
    check_memory_steps(&module)
        .map_err(|error| crate::emit_sidecar::EmissionFailure { error, rejected: Default::default() })?;
    add_native_module_capabilities(&mut module);
    Ok(crate::emit_sidecar::EmittedSpirv { module, sidecar })
}

/// Whether a raw construction needs the address model: without it a pointer read out of an argument buffer loads zero
/// instead of failing. A module that reads no pointer from memory keeps its descriptors.
fn loads_device_addresses(parsed: &LlModule) -> bool {
    parsed.functions.iter().flat_map(|function| function.carrier_insts()).any(|inst| {
        inst.load().is_some() && matches!(inst.result_ty.as_ref(), Some(LlType::Ptr(_)))
    }) && requires_device_address_model(parsed)
}

pub fn emit_vulkan_spirv_all_buffers_raw(san_ll: &str) -> Result<Vec<u8>, String> {
    let kern = meta::parse_air_kernel_meta(san_ll);
    let entry_name = meta::entry_name(san_ll, "kernel");
    Ok(emit_vulkan_spirv_all_buffers_raw_with_sidecar(
        san_ll,
        kern.as_ref(),
        entry_name.as_deref(),
        kern.as_ref().map(|meta| &meta.buffer_layouts),
        &HashSet::default(),
        &HashSet::default(),
    )?
    .into_bytes())
}

pub(crate) fn emit_vulkan_spirv_all_buffers_raw_with_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
    known_ordinary_plan_rejections: &HashSet<String>,
    known_ownership_plan_rejections: &HashSet<String>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    let san_ll = vec_scalar_merge::lower_vector_scalar_pointer_merge(san_ll);
    let mut parsed = LlModule::parse_with_stage_meta(&san_ll, kern, entry_name)?;
    let requires_device_addresses = loads_device_addresses(&parsed);
    mark_all_device_buffers_raw(&mut parsed, false);
    let mut emitter = Emitter::new(parsed)
        .with_known_plan_rejections(known_ordinary_plan_rejections, known_ownership_plan_rejections);
    if requires_device_addresses {
        emitter = emitter.with_bda_device_pointers();
    }
    finalize_all_buffers_raw_emission(emitter, buffer_layouts)
}

pub fn emit_vulkan_spirv_all_buffers_raw_with_workgroup(san_ll: &str) -> Result<Vec<u8>, String> {
    let kern = meta::parse_air_kernel_meta(san_ll);
    let entry_name = meta::entry_name(san_ll, "kernel");
    Ok(emit_vulkan_spirv_all_buffers_raw_with_workgroup_sidecar(
        san_ll,
        kern.as_ref(),
        entry_name.as_deref(),
        kern.as_ref().map(|meta| &meta.buffer_layouts),
        &HashSet::default(),
        &HashSet::default(),
    )?
    .into_bytes())
}

pub(crate) fn emit_vulkan_spirv_all_buffers_raw_with_workgroup_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
    known_ordinary_plan_rejections: &HashSet<String>,
    known_ownership_plan_rejections: &HashSet<String>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    let san_ll = vec_scalar_merge::lower_vector_scalar_pointer_merge(san_ll);
    let mut parsed = LlModule::parse_with_stage_meta(&san_ll, kern, entry_name)?;
    let requires_device_addresses = loads_device_addresses(&parsed);
    mark_all_device_buffers_raw(&mut parsed, true);
    let mut emitter = Emitter::new(parsed)
        .with_known_plan_rejections(known_ordinary_plan_rejections, known_ownership_plan_rejections);
    if requires_device_addresses {
        emitter = emitter.with_bda_device_pointers();
    }
    finalize_all_buffers_raw_emission(emitter, buffer_layouts)
}

pub fn emit_vulkan_spirv_all_buffers_raw_relooper_feed(san_ll: &str) -> Result<Vec<u8>, String> {
    let kern = meta::parse_air_kernel_meta(san_ll);
    let entry_name = meta::entry_name(san_ll, "kernel");
    Ok(
        emit_vulkan_spirv_all_buffers_raw_relooper_feed_with_sidecar(
            san_ll,
            kern.as_ref(),
            entry_name.as_deref(),
            kern.as_ref().map(|meta| &meta.buffer_layouts),
        )?
        .into_bytes(),
    )
}

pub(crate) fn emit_vulkan_spirv_all_buffers_raw_relooper_feed_with_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    let san_ll = vec_scalar_merge::lower_vector_scalar_pointer_merge(san_ll);
    let mut parsed = LlModule::parse_with_stage_meta(&san_ll, kern, entry_name)?;
    let requires_device_addresses = requires_device_address_model(&parsed);
    mark_all_device_buffers_raw(&mut parsed, false);
    let mut emitter = Emitter::new(parsed).with_relooper_feed();
    if requires_device_addresses {
        emitter = emitter.with_bda_device_pointers();
    }
    finalize_all_buffers_raw_emission(emitter, buffer_layouts)
}

pub fn emit_vulkan_spirv_all_buffers_raw_bda(san_ll: &str) -> Result<Vec<u8>, String> {
    let kern = meta::parse_air_kernel_meta(san_ll);
    let entry_name = meta::entry_name(san_ll, "kernel");
    Ok(emit_vulkan_spirv_all_buffers_raw_bda_with_sidecar(
        san_ll,
        kern.as_ref(),
        entry_name.as_deref(),
        kern.as_ref().map(|meta| &meta.buffer_layouts),
        &HashSet::default(),
        &HashSet::default(),
    )?
    .into_bytes())
}

pub(crate) fn emit_vulkan_spirv_all_buffers_raw_bda_with_sidecar(
    san_ll: &str,
    kern: Option<&meta::KernMeta>,
    entry_name: Option<&str>,
    buffer_layouts: Option<&HashMap<u32, meta::AirType>>,
    known_ordinary_plan_rejections: &HashSet<String>,
    known_ownership_plan_rejections: &HashSet<String>,
) -> Result<crate::emit_sidecar::EmittedSpirv, String> {
    let san_ll = vec_scalar_merge::lower_vector_scalar_pointer_merge(san_ll);
    let mut parsed = LlModule::parse_with_stage_meta(&san_ll, kern, entry_name)?;
    mark_all_device_buffers_raw(&mut parsed, false);
    finalize_all_buffers_raw_emission(
        Emitter::new(parsed)
            .with_known_plan_rejections(
                known_ordinary_plan_rejections,
                known_ownership_plan_rejections,
            )
            .with_bda_device_pointers(),
        buffer_layouts,
    )
}

pub(super) fn mark_all_device_buffers_raw(parsed: &mut Rc<LlModule>, include_workgroup: bool) {
    let metadata_buffers = &parsed.metadata_data_buffer_params;
    let mut keys = Vec::new();
    for function in &parsed.functions {
        for (name, ty) in &function.params {
            let key = (function.name.clone(), name.clone());
            let raw = matches!(ty, ir::LlType::Ptr(1 | 2))
                || metadata_buffers.contains(&key)
                || (include_workgroup && matches!(ty, ir::LlType::Ptr(3)));
            if raw {
                keys.push(key);
            }
        }
    }
    if keys.iter().any(|key| !parsed.raw_buffer_params.contains(key)) {
        let writable = Rc::make_mut(parsed);
        for key in keys {
            writable.raw_buffer_params.insert(key);
        }
    }
}

fn mark_entry_buffer_params_raw(
    parsed: &mut LlModule,
    entry_name: Option<&str>,
    params: &HashSet<u32>,
) {
    let Some(entry_name) = entry_name else {
        return;
    };
    let keys = parsed
        .functions
        .iter()
        .find(|function| function.name == entry_name)
        .into_iter()
        .flat_map(|function| {
            function
                .params
                .iter()
                .enumerate()
                .filter_map(move |(index, (name, ty))| {
                    if params.contains(&(index as u32)) && matches!(ty, ir::LlType::Ptr(1 | 2)) {
                        Some((function.name.clone(), name.clone()))
                    } else {
                        None
                    }
                })
        })
        .collect::<Vec<_>>();
    parsed.raw_buffer_params.extend(keys);
}

use super::*;
use crate::reflect::DescriptorLayout;

pub(in crate::passes) fn decorate_binding(module: &mut Module, id: Word, set: u32, binding: u32) {
    module.annotations.push(Instruction::new(
        Op::Decorate,
        None,
        None,
        vec![
            Operand::IdRef(id),
            Operand::Decoration(Decoration::DescriptorSet),
            Operand::LiteralBit32(set),
        ],
    ));
    module.annotations.push(Instruction::new(
        Op::Decorate,
        None,
        None,
        vec![
            Operand::IdRef(id),
            Operand::Decoration(Decoration::Binding),
            Operand::LiteralBit32(binding),
        ],
    ));
}

pub(in crate::passes) fn decorate_input_attachment_index(
    module: &mut Module,
    id: Word,
    index: u32,
) {
    module.annotations.push(Instruction::new(
        Op::Decorate,
        None,
        None,
        vec![
            Operand::IdRef(id),
            Operand::Decoration(Decoration::InputAttachmentIndex),
            Operand::LiteralBit32(index),
        ],
    ));
}

pub(in crate::passes) fn allocate_static_sampler_binding(
    module: &Module,
    layout: DescriptorLayout,
) -> Option<u32> {
    let occupied = crate::spirv_module::descriptor_bindings_in_set(module, layout.set);
    (layout.samplers.start..layout.samplers.end).find(|binding| !occupied.contains(binding))
}

/// Keep one descriptor per (source, kind), even when many calls use the same state.
pub(in crate::passes) fn sampler_twin_var(ctx: &mut Ctx, samp: Word, mut kind: u32) -> Option<Word> {
    if kind == 0 || ctx.read_sampler_values.contains(&samp) {
        return None;
    }
    if let Some(state) = ctx.sampler_states.get(&samp) {
        if !ctx.specialized_runtime_sampler_values.contains(&samp) {
            if !state.uses_opaque_border() { kind &= !1; }
            if state.lod_bias == 0.0 { kind &= !2; }
            if kind == 0 { return None; }
        }
    }
    let load = value_def_instruction(ctx, samp)?;
    let (Op::Load, Some(&Operand::IdRef(var))) = (load.class.opcode, load.operands.first()) else {
        return None;
    };
    let band = ctx.descriptor_layout.samplers;
    let binding = crate::passes::air_calls::descriptor_binding(ctx, var)?;
    if !band.contains(binding) { return None; }
    let source = binding - band.start;
    if let Some(&var) = ctx.twin_vars.get(&(source, kind)) {
        return Some(var);
    }
    let used = crate::spirv_module::descriptor_bindings_in_set(&ctx.module, ctx.descriptor_layout.set);
    // Allocate from the top, leaving the last slot for the driver's read sampler.
    let binding = (band.start..band.end.saturating_sub(1)).rev().find(|b| !used.contains(b))?;
    let sty = ctx.ty_sampler();
    let var = ctx.descriptor_variable(sty, binding);
    let slot = binding - band.start;
    ctx.module.debug_module_processed.push(Instruction::new(
        Op::ModuleProcessed,
        None,
        None,
        vec![Operand::LiteralString(format!("nvmtl.twin {slot} {source} {kind}"))],
    ));
    ctx.twin_vars.insert((source, kind), var);
    Some(var)
}

/// The emitter masks each argument-buffer handle before a choice. Recover the corresponding
/// unmasked word only for a twin use, preserving dominance and loop back edges.
fn sampler_handle(ctx: &mut Ctx, slot: Word, seen: &mut HashMap<Word, Word>) -> Word {
    if let Some(&id) = seen.get(&slot) { return id; }
    let Some(mut def) = value_def_instruction(ctx, slot) else { return slot };
    let (start, step) = match def.class.opcode {
        Op::BitwiseAnd => return match def.operands.first() {
            Some(Operand::IdRef(raw)) => *raw,
            _ => slot,
        },
        Op::Select => (1, 1),
        Op::Phi => (0, 2),
        _ => return slot,
    };
    let id = ctx.module.fresh_id();
    seen.insert(slot, id);
    def.result_id = Some(id);
    for operand in def.operands.iter_mut().skip(start).step_by(step) {
        if let Operand::IdRef(input) = operand {
            *input = sampler_handle(ctx, *input, seen);
        }
    }
    ctx.after_def.push((slot, vec![def]));
    id
}

pub(in crate::passes) fn sampler_heap_index(
    ctx: &mut Ctx, slot: Word, kind: u32, out: &mut Vec<Instruction>,
) -> Word {
    if kind == 0 { return slot; }
    let raw = sampler_handle(ctx, slot, &mut HashMap::default());
    let uint = ctx.ty_uint();
    let mut binary = |ctx: &mut Ctx, op, a, b| {
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(op, Some(uint), Some(id), vec![Operand::IdRef(a), Operand::IdRef(b)]));
        id
    };
    let slots = crate::reflect::BINDLESS_SAMPLER_SLOTS;
    let shift = ctx.const_uint(slots.trailing_zeros());
    let one = ctx.const_uint(1);
    let k = ctx.const_uint(kind);
    let mask = ctx.const_uint(slots - 1);
    let high = binary(ctx, Op::ShiftRightLogical, raw, shift);
    let flag = binary(ctx, Op::BitwiseAnd, high, one);
    let delta = binary(ctx, Op::IMul, flag, k);
    let index = binary(ctx, Op::IAdd, slot, delta);
    binary(ctx, Op::BitwiseAnd, index, mask)
}

/// The sampler added to `read()` a cube takes the last free slot: the driver keeps a nearest sampler
/// that sees every mip level there, and no Metal sampler index reaches it.
pub(in crate::passes) fn allocate_read_sampler_binding(
    module: &Module,
    layout: DescriptorLayout,
) -> Option<u32> {
    let occupied = crate::spirv_module::descriptor_bindings_in_set(module, layout.set);
    (layout.samplers.start..layout.samplers.end).rfind(|binding| !occupied.contains(binding))
}

pub(in crate::passes) fn allocate_default_texture_binding(
    module: &Module,
    layout: DescriptorLayout,
) -> Option<u32> {
    let occupied = crate::spirv_module::descriptor_bindings_in_set(module, layout.set);
    (layout.sampled_textures.start..layout.sampled_textures.end)
        .find(|binding| !occupied.contains(binding))
}

pub(in crate::passes) fn texture_resource_binding(
    layout: DescriptorLayout,
    index: u32,
) -> Result<u32, String> {
    layout
        .sampled_texture_binding(index)
        .ok_or_else(|| format!("Metal texture index {index} exceeds the descriptor ABI band"))
}

pub(in crate::passes) fn storage_texture_resource_binding(
    layout: DescriptorLayout,
    index: u32,
) -> Result<u32, String> {
    layout.storage_texture_binding(index).ok_or_else(|| {
        format!("Metal storage-texture index {index} exceeds the descriptor ABI band")
    })
}

pub(in crate::passes) fn buffer_resource_binding(
    layout: DescriptorLayout,
    index: u32,
) -> Result<u32, String> {
    layout
        .buffer_binding(index)
        .ok_or_else(|| format!("Metal buffer index {index} exceeds the descriptor ABI band"))
}

pub(in crate::passes) fn sampler_resource_binding(
    layout: DescriptorLayout,
    index: u32,
) -> Result<u32, String> {
    layout
        .sampler_binding(index)
        .ok_or_else(|| format!("Metal sampler index {index} exceeds the descriptor ABI band"))
}

pub(in crate::passes) fn embedded_sampler_resource_binding(
    layout: DescriptorLayout,
    index: u32,
) -> Result<u32, String> {
    layout.samplers.binding(index).ok_or_else(|| {
        format!(
            "embedded argument-buffer sampler index {index} exceeds the {} sampler descriptors in \
             the ABI band",
            layout.samplers.len().unwrap_or(0)
        )
    })
}

pub(in crate::passes) fn color_input_resource_binding(
    layout: DescriptorLayout,
    index: u32,
) -> Result<u32, String> {
    layout
        .color_input_binding(index)
        .ok_or_else(|| format!("Metal color-input index {index} exceeds the descriptor ABI band"))
}

/// The driver's set layouts give every binding one descriptor. The one exception is the first storage-texture binding,
/// which holds all storage slots. An array declared at any other binding gets one entry of the hardware's binding table,
/// and element 1 is then whatever stands in the next entry (a buffer read as a texture: wrong texels, or a sampler that
/// never answers). So element `i` becomes a variable of its own at `binding + i`, as the driver binds it.
/// An index that is only known at run time has no such form and is refused.
pub(in crate::passes) fn one_descriptor_for_each_binding(module: &mut Module, layout: DescriptorLayout) -> Result<(), String> {
    let decorated = |module: &Module, id: Word, what: Decoration| module.annotations.iter().find_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(target), Operand::Decoration(d), Operand::LiteralBit32(value)] if *target == id && *d == what => Some(*value),
        _ => None,
    });
    let defs: crate::idmap::Defs = module.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
    let mut arrays = Vec::new();
    for variable in module.types_global_values.iter().filter(|i| i.class.opcode == Op::Variable) {
        let (Some(id), Some(pointer)) = (variable.result_id, variable.result_type.and_then(|ty| defs.get(&ty))) else { continue };
        let Some(Operand::IdRef(pointee)) = pointer.operands.get(1) else { continue };
        let (Some((_, length)), Some(set), Some(binding)) = (
            crate::spirv_module::array_type(&defs, *pointee),
            decorated(module, id, Decoration::DescriptorSet),
            decorated(module, id, Decoration::Binding),
        ) else { continue };
        if set != crate::reflect::BINDLESS_HEAP_SET && binding != layout.storage_textures.start {
            arrays.push((id, variable.operands.clone(), set, binding, length));
        }
    }
    for (array, storage, set, binding, length) in arrays {
        let mut elements = std::collections::BTreeMap::<u32, (Word, Word)>::new();
        let mut renamed = HashMap::<Word, Word>::default();
        let mut functions = std::mem::take(&mut module.functions);
        for inst in functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions) {
            if !inst.operands.contains(&Operand::IdRef(array)) {
                continue;
            }
            let element = match (inst.class.opcode, inst.operands.as_slice()) {
                (Op::AccessChain | Op::InBoundsAccessChain, [Operand::IdRef(_), Operand::IdRef(index)]) => {
                    defs.get(index).filter(|i| i.class.opcode == Op::Constant).and_then(|i| match i.operands.first() {
                        Some(Operand::LiteralBit32(value)) => Some(*value),
                        Some(Operand::LiteralBit64(value)) => u32::try_from(*value).ok(),
                        _ => None,
                    })
                }
                _ => None,
            };
            let (Some(element), Some(chain), Some(pointer)) = (element.filter(|&e| e < length), inst.result_id, inst.result_type) else {
                return Err(format!(
                    "the descriptor array of {length} at set {set} binding {binding} is indexed at run time, and the driver binds each element on its own"
                ));
            };
            let (variable, _) = *elements.entry(element).or_insert_with(|| (module.fresh_id(), pointer));
            renamed.insert(chain, variable);
        }
        let taken = crate::spirv_module::descriptor_bindings_in_set(module, set);
        for element in elements.keys().filter(|&&e| e > 0) {
            if taken.contains(&(binding + element)) {
                return Err(format!("descriptor set {set} binding {} is wanted by a texture array and by another resource", binding + element));
            }
        }
        for block in functions.iter_mut().flat_map(|f| &mut f.blocks) {
            block.instructions.retain(|i| i.result_id.is_none_or(|id| !renamed.contains_key(&id)));
            for operand in block.instructions.iter_mut().flat_map(|i| &mut i.operands) {
                if let Operand::IdRef(id) = operand {
                    *id = renamed.get(id).copied().unwrap_or(*id);
                }
            }
        }
        module.functions = functions;
        let gone = |inst: &Instruction| matches!(inst.operands.first(), Some(Operand::IdRef(id)) if *id == array || renamed.contains_key(id));
        let kept = module.annotations.iter().filter(|a| a.operands.first() == Some(&Operand::IdRef(array))
            && a.operands.get(1) != Some(&Operand::Decoration(Decoration::Binding))).cloned().collect::<Vec<_>>();
        module.annotations.retain(|a| !gone(a));
        module.debug_names.retain(|n| !gone(n));
        module.types_global_values.retain(|i| i.result_id != Some(array));
        for (&element, &(variable, pointer)) in &elements {
            module.types_global_values.push(Instruction::new(Op::Variable, Some(pointer), Some(variable), storage.clone()));
            for mut annotation in kept.iter().cloned() {
                annotation.operands[0] = Operand::IdRef(variable);
                module.annotations.push(annotation);
            }
            module.annotations.push(Instruction::new(Op::Decorate, None, None, vec![
                Operand::IdRef(variable), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(binding + element),
            ]));
        }
        for entry in &mut module.entry_points {
            let before = entry.operands.len();
            entry.operands.retain(|o| *o != Operand::IdRef(array));
            if entry.operands.len() != before {
                entry.operands.extend(elements.values().map(|&(variable, _)| Operand::IdRef(variable)));
            }
        }
    }
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum DescriptorClass {
    StorageBuffer,
    UniformBuffer,
    Sampler,
    SampledImage,
    UniformTexelBuffer,
    CombinedImageSampler,
    StorageImage,
    StorageTexelBuffer,
    InputAttachment,
    AccelerationStructure,
}

#[cfg(test)]
pub(in crate::passes) fn validate_descriptor_binding_classes(
    module: &Module,
    layout: DescriptorLayout,
) -> Result<(), String> {
    validate_descriptor_binding_classes_with_ray_table(module, layout, None)
}

pub(in crate::passes) fn validate_descriptor_binding_classes_with_ray_table(
    module: &Module,
    layout: DescriptorLayout,
    ray_table_binding: Option<u32>,
) -> Result<(), String> {
    let names = module
        .debug_names
        .iter()
        .filter_map(|instruction| {
            if instruction.class.opcode != Op::Name {
                return None;
            }
            let (Some(Operand::IdRef(id)), Some(Operand::LiteralString(name))) =
                (instruction.operands.first(), instruction.operands.get(1))
            else {
                return None;
            };
            Some((*id, name.as_str()))
        })
        .collect::<HashMap<_, _>>();
    let label = |id: Word| match names.get(&id) {
        Some(name) => format!("%{id} ({name})"),
        None => format!("%{id}"),
    };
    let definitions = module
        .types_global_values
        .iter()
        .filter_map(|instruction| instruction.result_id.map(|result| (result, instruction)))
        .collect::<HashMap<_, _>>();
    let mut sets = HashMap::<Word, u32>::default();
    let mut bindings = HashMap::<Word, u32>::default();
    for annotation in &module.annotations {
        if annotation.class.opcode != Op::Decorate {
            continue;
        }
        let (
            Some(Operand::IdRef(target)),
            Some(Operand::Decoration(decoration)),
            Some(Operand::LiteralBit32(value)),
        ) = (
            annotation.operands.first(),
            annotation.operands.get(1),
            annotation.operands.get(2),
        )
        else {
            continue;
        };
        match decoration {
            Decoration::DescriptorSet => {
                if let Some(previous) = sets.insert(*target, *value) {
                    if previous != *value {
                        return Err(format!(
                            "descriptor variable {} has conflicting sets {previous} and {value}",
                            label(*target)
                        ));
                    }
                }
            }
            Decoration::Binding => {
                if let Some(previous) = bindings.insert(*target, *value) {
                    if previous != *value {
                        return Err(format!(
                            "descriptor variable {} has conflicting bindings {previous} and {value}",
                            label(*target)
                        ));
                    }
                }
            }
            _ => {}
        }
    }

    fn classify(
        definitions: &HashMap<Word, &Instruction>,
        ty: Word,
        storage: Option<StorageClass>,
    ) -> Option<(DescriptorClass, bool)> {
        let definition = definitions.get(&ty)?;
        match definition.class.opcode {
            Op::TypePointer => {
                let Operand::StorageClass(pointer_storage) = definition.operands.first()? else {
                    return None;
                };
                let Operand::IdRef(pointee) = definition.operands.get(1)? else {
                    return None;
                };
                classify(definitions, *pointee, Some(*pointer_storage))
            }
            Op::TypeArray | Op::TypeRuntimeArray => {
                let Operand::IdRef(element) = definition.operands.first()? else {
                    return None;
                };
                let (class, _) = classify(definitions, *element, storage)?;
                Some((class, true))
            }
            Op::TypeSampler => Some((DescriptorClass::Sampler, false)),
            Op::TypeSampledImage => Some((DescriptorClass::CombinedImageSampler, false)),
            Op::TypeImage => {
                let dimension = definition.operands.get(1);
                let storage = definition.operands.get(5) == Some(&Operand::LiteralBit32(2));
                let class = if dimension == Some(&Operand::Dim(spirv::Dim::DimSubpassData)) {
                    DescriptorClass::InputAttachment
                } else if dimension == Some(&Operand::Dim(spirv::Dim::DimBuffer)) && storage {
                    DescriptorClass::StorageTexelBuffer
                } else if dimension == Some(&Operand::Dim(spirv::Dim::DimBuffer)) {
                    DescriptorClass::UniformTexelBuffer
                } else if storage {
                    DescriptorClass::StorageImage
                } else {
                    DescriptorClass::SampledImage
                };
                Some((class, false))
            }
            Op::TypeAccelerationStructureKHR => Some((DescriptorClass::AccelerationStructure, false)),
            _ if storage == Some(StorageClass::StorageBuffer) => {
                Some((DescriptorClass::StorageBuffer, false))
            }
            _ if storage == Some(StorageClass::Uniform) => {
                Some((DescriptorClass::UniformBuffer, false))
            }
            _ => None,
        }
    }

    let mut occupied =
        std::collections::BTreeMap::<(u32, u32), (Word, DescriptorClass, bool)>::new();
    for variable in module
        .types_global_values
        .iter()
        .filter(|instruction| instruction.class.opcode == Op::Variable)
    {
        let Some(id) = variable.result_id else {
            continue;
        };
        let Some(binding) = bindings.get(&id).copied() else {
            continue;
        };
        let set = sets
            .get(&id)
            .copied()
            .ok_or_else(|| format!("descriptor variable {} has no descriptor set", label(id)))?;
        let (class, is_array) = variable
            .result_type
            .and_then(|ty| classify(&definitions, ty, None))
            .ok_or_else(|| {
                format!(
                    "descriptor variable {} has an unknown descriptor class",
                    label(id)
                )
            })?;
        let allowed = (class == DescriptorClass::StorageBuffer
            && ray_table_binding == Some(binding))
            || match class {
                DescriptorClass::StorageBuffer
                | DescriptorClass::UniformBuffer
                | DescriptorClass::AccelerationStructure => {
                    layout.buffers.contains(binding) || layout.synthetic.contains(binding)
                }
                DescriptorClass::Sampler => layout.samplers.contains(binding),
                DescriptorClass::SampledImage
                | DescriptorClass::UniformTexelBuffer
                | DescriptorClass::CombinedImageSampler => {
                    layout.sampled_textures.contains(binding)
                }
                DescriptorClass::StorageImage | DescriptorClass::StorageTexelBuffer => {
                    layout.storage_textures.contains(binding)
                        || layout.imageblocks.contains(binding)
                        || layout.fragment_imageblocks.contains(binding)
                }
                DescriptorClass::InputAttachment => layout.color_inputs.contains(binding),
            };
        let bindless_heap = set == crate::reflect::BINDLESS_HEAP_SET
            && ((binding == crate::reflect::BINDLESS_HEAP_BINDING && class == DescriptorClass::SampledImage)
                || (binding == crate::reflect::BINDLESS_SAMPLER_BINDING && class == DescriptorClass::Sampler)
                || (binding == crate::reflect::BINDLESS_STORAGE_BINDING && class == DescriptorClass::StorageImage)
                || (binding == crate::reflect::BINDLESS_UTEXEL_BINDING && class == DescriptorClass::UniformTexelBuffer)
                || (binding == crate::reflect::BINDLESS_STEXEL_BINDING && class == DescriptorClass::StorageTexelBuffer));
        let input_attachment = set == crate::reflect::INPUT_ATTACHMENT_SET && class == DescriptorClass::InputAttachment && allowed;
        if !bindless_heap && !input_attachment && (set != layout.set || !allowed) {
            return Err(format!(
                "descriptor variable {} has class {class:?} at set {set} binding {binding}, outside its ABI band",
                label(id)
            ));
        }
        // One descriptor per binding, except the storage slots behind their first binding (one_descriptor_for_each_binding).
        if is_array && !bindless_heap {
            let pointee = variable.result_type.and_then(|ty| definitions.get(&ty)).and_then(|pointer| match pointer.operands.get(1) {
                Some(Operand::IdRef(ty)) => definitions.get(ty),
                _ => None,
            });
            let length = pointee.filter(|ty| ty.class.opcode == Op::TypeArray).and_then(|ty| match ty.operands.get(1) {
                Some(Operand::IdRef(length)) => definitions.get(length),
                _ => None,
            }).and_then(|length| match length.operands.first() {
                Some(Operand::LiteralBit32(length)) => Some(*length),
                _ => None,
            });
            let room = if binding == layout.storage_textures.start { crate::reflect::TEXTURE_ARGUMENT_COUNT } else { 1 };
            if length.is_none_or(|length| length > room) {
                return Err(format!(
                    "descriptor variable {} is an array of {} at set {set} binding {binding}, where the driver has room for {room}",
                    label(id),
                    length.map_or("unknown length".into(), |length| length.to_string())
                ));
            }
        }
        if let Some((previous, previous_class, previous_array)) =
            occupied.insert((set, binding), (id, class, is_array))
        {
            // The driver backs binding 480 as an array whose first element is texture slot 0, so one
            // storage image there may be declared alone and as an array. Texel buffers have no such copy.
            let aliased = class == DescriptorClass::StorageImage;
            if previous_class != class || (previous_array != is_array && !aliased) {
                return Err(format!(
                    "descriptor set {set} binding {binding} is shared by {} ({previous_class:?}{}) and {} ({class:?}{})",
                    label(previous),
                    if previous_array { " array" } else { "" },
                    label(id),
                    if is_array { " array" } else { "" },
                ));
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn image_variable(module: &mut Module, id: Word, dimension: spirv::Dim, storage: bool) {
        let scalar = id + 100;
        let image = id + 200;
        let pointer = id + 300;
        module.types_global_values.push(type_inst(
            Op::TypeFloat,
            scalar,
            vec![Operand::LiteralBit32(32)],
        ));
        module.types_global_values.push(type_inst(
            Op::TypeImage,
            image,
            vec![
                Operand::IdRef(scalar),
                Operand::Dim(dimension),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(if storage { 2 } else { 1 }),
                Operand::ImageFormat(spirv::ImageFormat::Unknown),
            ],
        ));
        module.types_global_values.push(type_inst(
            Op::TypePointer,
            pointer,
            vec![
                Operand::StorageClass(StorageClass::UniformConstant),
                Operand::IdRef(image),
            ],
        ));
        module.types_global_values.push(Instruction::new(
            Op::Variable,
            Some(pointer),
            Some(id),
            vec![Operand::StorageClass(StorageClass::UniformConstant)],
        ));
    }

    #[test]
    fn static_sampler_allocator_is_bounded_by_its_descriptor_band() {
        let mut module = Module::new();
        let layout = DescriptorLayout::default();
        decorate_binding(&mut module, 1, layout.set, layout.sampled_textures.end - 1);
        decorate_binding(
            &mut module,
            2,
            layout.set,
            crate::reflect::COLOR_INPUT_BINDING_RANGE.start,
        );
        assert_eq!(
            allocate_static_sampler_binding(&module, layout),
            Some(layout.samplers.start)
        );

        for (offset, binding) in (layout.samplers.start..layout.samplers.end).enumerate() {
            decorate_binding(&mut module, 100 + offset as u32, layout.set, binding);
        }
        assert_eq!(allocate_static_sampler_binding(&module, layout), None);
    }

    #[test]
    fn null_texture_allocator_is_bounded_by_its_descriptor_band() {
        let mut module = Module::new();
        let layout = DescriptorLayout::default();
        decorate_binding(&mut module, 1, layout.set, layout.samplers.start);
        assert_eq!(
            allocate_default_texture_binding(&module, layout),
            Some(layout.sampled_textures.start)
        );

        for (offset, binding) in
            (layout.sampled_textures.start..layout.sampled_textures.end).enumerate()
        {
            decorate_binding(&mut module, 100 + offset as u32, layout.set, binding);
        }
        assert_eq!(allocate_default_texture_binding(&module, layout), None);
    }

    #[test]
    fn synthesized_allocators_scope_occupied_bindings_by_descriptor_set() {
        let mut module = Module::new();
        let layout = DescriptorLayout {
            set: 3,
            ..DescriptorLayout::default()
        };
        decorate_binding(&mut module, 1, 0, layout.samplers.start);
        decorate_binding(&mut module, 2, layout.set, layout.samplers.start + 1);
        decorate_binding(&mut module, 3, 0, layout.sampled_textures.start);
        decorate_binding(
            &mut module,
            4,
            layout.set,
            layout.sampled_textures.start + 1,
        );

        assert_eq!(
            allocate_static_sampler_binding(&module, layout),
            Some(layout.samplers.start)
        );
        assert_eq!(
            allocate_default_texture_binding(&module, layout),
            Some(layout.sampled_textures.start)
        );
    }

    #[test]
    fn descriptor_collision_oracle_distinguishes_images_from_texel_buffers() {
        for storage in [false, true] {
            let mut module = Module::new();
            image_variable(&mut module, 1, spirv::Dim::Dim2D, storage);
            image_variable(&mut module, 2, spirv::Dim::DimBuffer, storage);
            let layout = DescriptorLayout::default();
            let binding = if storage {
                layout.storage_textures.start
            } else {
                layout.sampled_textures.start
            };
            decorate_binding(&mut module, 1, layout.set, binding);
            decorate_binding(&mut module, 2, layout.set, binding);

            let error = validate_descriptor_binding_classes(&module, layout)
                .expect_err("image and texel-buffer descriptors cannot alias");
            assert!(error.contains("is shared by"), "{error}");
        }
    }

    #[test]
    fn descriptor_collision_oracle_lets_only_images_share_scalar_and_array() {
        for dim in [spirv::Dim::DimBuffer, spirv::Dim::Dim2D] {
            let mut module = Module::new();
            image_variable(&mut module, 1, dim, true);
            let scalar = 102;
            let image = 202;
            let uint_ty = 402;
            let len_id = 502;
            let array_ty = 602;
            let pointer = 302;
            module.types_global_values.push(type_inst(
                Op::TypeFloat,
                scalar,
                vec![Operand::LiteralBit32(32)],
            ));
            module.types_global_values.push(type_inst(
                Op::TypeImage,
                image,
                vec![
                    Operand::IdRef(scalar),
                    Operand::Dim(dim),
                    Operand::LiteralBit32(0),
                    Operand::LiteralBit32(0),
                    Operand::LiteralBit32(0),
                    Operand::LiteralBit32(2),
                    Operand::ImageFormat(spirv::ImageFormat::Unknown),
                ],
            ));
            module.types_global_values.push(type_inst(
                Op::TypeInt,
                uint_ty,
                vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
            ));
            module.types_global_values.push(Instruction::new(
                Op::Constant,
                Some(uint_ty),
                Some(len_id),
                vec![Operand::LiteralBit32(6)],
            ));
            module.types_global_values.push(type_inst(
                Op::TypeArray,
                array_ty,
                vec![Operand::IdRef(image), Operand::IdRef(len_id)],
            ));
            module.types_global_values.push(type_inst(
                Op::TypePointer,
                pointer,
                vec![
                    Operand::StorageClass(StorageClass::UniformConstant),
                    Operand::IdRef(array_ty),
                ],
            ));
            module.types_global_values.push(Instruction::new(
                Op::Variable,
                Some(pointer),
                Some(2),
                vec![Operand::StorageClass(StorageClass::UniformConstant)],
            ));
            let layout = DescriptorLayout::default();
            let binding = layout.storage_textures.start;
            decorate_binding(&mut module, 1, layout.set, binding);
            decorate_binding(&mut module, 2, layout.set, binding);

            let result = validate_descriptor_binding_classes(&module, layout);
            if dim == spirv::Dim::Dim2D {
                result.expect("one storage image, alone and as an array");
                continue;
            }
            let error = result
                .expect_err("scalar and array descriptors cannot share binding 480");
            assert!(
                error.contains("is shared by") && error.contains("array"),
                "{error}"
            );
        }
    }

    fn array_module(binding: u32, storage: bool, length: u32, index: &str) -> Module {
        use spirv_tools::assembler::Assembler;
        let sampled = if storage { 2 } else { 1 };
        let read_only = if storage { "OpDecorate %a NonWritable\n" } else { "" };
        let text = format!(
            "OpCapability Shader\nOpCapability SampledBuffer\nOpCapability StorageImageReadWithoutFormat\nOpMemoryModel Logical GLSL450\n\
OpEntryPoint GLCompute %main \"main\" %a %id\nOpExecutionMode %main LocalSize 1 1 1\n\
OpDecorate %id BuiltIn GlobalInvocationId\nOpDecorate %a DescriptorSet 0\nOpDecorate %a Binding {binding}\n{read_only}\
%void = OpTypeVoid\n%fn = OpTypeFunction %void\n%float = OpTypeFloat 32\n%uint = OpTypeInt 32 0\n%v3 = OpTypeVector %uint 3\n\
%image = OpTypeImage %float 2D 0 0 0 {sampled} Unknown\n%n = OpConstant %uint {length}\n%c0 = OpConstant %uint 0\n%c3 = OpConstant %uint 3\n\
%array = OpTypeArray %image %n\n%parray = OpTypePointer UniformConstant %array\n%pimage = OpTypePointer UniformConstant %image\n\
%pin = OpTypePointer Input %v3\n%id = OpVariable %pin Input\n%a = OpVariable %parray UniformConstant\n\
%main = OpFunction %void None %fn\n%l = OpLabel\n%v = OpLoad %v3 %id\n%x = OpCompositeExtract %uint %v 0\n\
%p = OpAccessChain %pimage %a {index}\n%i = OpLoad %image %p\n%q = OpAccessChain %pimage %a %c0\n%j = OpLoad %image %q\nOpReturn\nOpFunctionEnd\n"
        );
        let bytes = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .assemble(&text, Default::default()).expect("assembles").as_bytes().to_vec();
        crate::spirv_module::load_bytes(bytes).unwrap()
    }

    #[test]
    fn an_array_of_textures_becomes_one_variable_for_each_binding() {
        let layout = DescriptorLayout::default();
        let mut module = array_module(40, false, 10, "%c3");
        let error = validate_descriptor_binding_classes(&module, layout).unwrap_err();
        assert!(error.contains("array of 10") && error.contains("room for 1"), "{error}");

        one_descriptor_for_each_binding(&mut module, layout).unwrap();
        validate_descriptor_binding_classes(&module, layout).unwrap();
        assert_eq!(crate::spirv_module::descriptor_bindings_in_set(&module, layout.set), [40, 43].into_iter().collect());
        assert!(module.all_inst_iter().all(|i| i.class.opcode != Op::AccessChain));
        let bytes = module.assemble().iter().flat_map(|w| w.to_le_bytes()).collect::<Vec<_>>();
        crate::tools::spirv_val_bytes(&bytes, &std::env::temp_dir()).unwrap();
    }

    #[test]
    fn a_texture_array_indexed_at_run_time_outside_the_heap_is_refused() {
        let layout = DescriptorLayout::default();
        for (index, length) in [("%x", 10), ("%c3", 2)] {
            let error = one_descriptor_for_each_binding(&mut array_module(40, false, length, index), layout).unwrap_err();
            assert!(error.contains("indexed at run time"), "{error}");
        }
        // a texture whose number falls inside the array
        let mut module = array_module(40, false, 10, "%c3");
        decorate_binding(&mut module, 9999, layout.set, 43);
        assert!(one_descriptor_for_each_binding(&mut module, layout).unwrap_err().contains("another resource"));
    }

    #[test]
    fn the_storage_slots_stay_one_array() {
        let layout = DescriptorLayout::default();
        let start = layout.storage_textures.start;
        for (length, fits) in [(128, true), (129, false)] {
            let mut module = array_module(start, true, length, "%x");
            one_descriptor_for_each_binding(&mut module, layout).unwrap();
            assert_eq!(validate_descriptor_binding_classes(&module, layout).is_ok(), fits);
        }
        assert!(one_descriptor_for_each_binding(&mut array_module(start + 1, true, 8, "%x"), layout).is_err());
    }
}

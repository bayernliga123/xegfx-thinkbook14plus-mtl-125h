//! `write`, `read` and size queries of a written texture at a mip level other than a constant 0.
//!
//! SPIR-V takes a level operand on a storage image only with ImageReadWriteLodAMD
//! (SPV_AMD_shader_image_load_store_lod); without it every access reaches the first level of the view. So the driver
//! binds one view per level in a run of storage texture slots the shader leaves free, and the level is the index into it.
//! `OpModuleProcessed "nvmtl.levels <texture slot> <first slot> <textures>"` tells the driver which run belongs to which
//! texture. The last view of a run is always empty, and so is every level the texture lacks: reads give 0, writes are
//! dropped, as Metal says.
use super::*;

const VIEWS_PER_TEXTURE: u32 = 16;
const LEVEL_RUN_TAG: &str = "nvmtl.levels";

fn is_constant_zero(ctx: &Ctx, value: Word) -> bool {
    const_inst(ctx, value).is_some_and(|inst| {
        inst.class.opcode == Op::ConstantNull
            || inst.class.opcode == Op::Constant && const_i32_scalar(ctx, value) == Some(0)
    })
}

/// The image that holds level `lod` of the written texture `img`: `img` itself for a constant 0.
pub(in crate::passes) fn storage_level_image(
    ctx: &mut Ctx,
    img: Word,
    lod: Word,
    out: &mut Vec<Instruction>,
    what: &str,
) -> Result<Word, String> {
    if is_constant_zero(ctx, lod) {
        return Ok(img);
    }
    let lod = coerce_image_coord32(ctx, lod, out, what)?;
    let (uint, glsl, last) = (ctx.ty_uint(), ctx.glsl(), ctx.const_uint(VIEWS_PER_TEXTURE - 1));
    let level = ctx.module.fresh_id();
    let min = crate::passes::air_calls::GLSLstd450::UMin as u32;
    let ops = vec![Operand::IdRef(glsl), Operand::LiteralExtInstInteger(min), Operand::IdRef(lod), Operand::IdRef(last)];
    out.push(Instruction::new(Op::ExtInst, Some(uint), Some(level), ops));
    load_level(ctx, img, level, out, what)
}

/// `get_num_mip_levels` of a written texture: OpImageQueryLevels takes no storage image, so search the run for the
/// last level that has a size.
pub(in crate::passes) fn storage_level_count(
    ctx: &mut Ctx,
    img: Word,
    out: &mut Vec<Instruction>,
    what: &str,
) -> Result<Word, String> {
    let (uint, bool_ty) = (ctx.ty_uint(), ctx.ty_bool());
    let zero = ctx.const_uint(0);
    let (_, dim, arrayed, _) = image_type_from_value(ctx, img).ok_or_else(|| format!("{what}: image has no type"))?;
    let spatial = match dim {
        Dim::Dim1D | Dim::DimBuffer => 1,
        Dim::Dim3D => 3,
        _ => 2,
    };
    let mut count = zero;
    for step in [8, 4, 2, 1] {
        let mut op = |ctx: &mut Ctx, out: &mut Vec<Instruction>, op, ty, operands: &[Word]| {
            let id = ctx.module.fresh_id();
            out.push(Instruction::new(op, Some(ty), Some(id), operands.iter().map(|o| Operand::IdRef(*o)).collect::<Vec<_>>()));
            id
        };
        let (add, last) = (ctx.const_uint(step), ctx.const_uint(step - 1));
        let level = op(ctx, out, Op::IAdd, uint, &[count, last]);
        let view = load_level(ctx, img, level, out, what)?;
        let size = query_image_size(ctx, view, spatial, arrayed, zero, out);
        let width = image_size_component(ctx, size, 0, spatial, arrayed, out)?;
        let there = op(ctx, out, Op::INotEqual, bool_ty, &[width, zero]);
        let more = op(ctx, out, Op::IAdd, uint, &[count, add]);
        count = op(ctx, out, Op::Select, uint, &[there, more, count]);
    }
    Ok(count)
}

/// Loads view `level` (below VIEWS_PER_TEXTURE) of the texture that `img` was loaded from.
fn load_level(
    ctx: &mut Ctx,
    img: Word,
    level: Word,
    out: &mut Vec<Instruction>,
    what: &str,
) -> Result<Word, String> {
    let unsupported = || format!("{what}: a mip level other than a constant 0 is unsupported on this kind of written texture");
    let pointer = value_inst(ctx, img)
        .filter(|inst| inst.class.opcode == Op::Load)
        .and_then(|inst| match inst.operands.first() {
            Some(Operand::IdRef(pointer)) => Some(*pointer),
            _ => None,
        })
        .ok_or_else(unsupported)?;
    // an element of array<texture, n>, or a texture of its own
    let (root, element) = match value_inst(ctx, pointer).map(|inst| (inst.class.opcode, inst.operands.as_slice())) {
        Some((Op::Variable, _)) => (pointer, None),
        Some((Op::AccessChain | Op::InBoundsAccessChain, [Operand::IdRef(root), Operand::IdRef(element)])) => {
            (*root, Some(*element))
        }
        _ => return Err(unsupported()),
    };
    let image_ty = value_result_type(ctx, img).ok_or_else(unsupported)?;
    let (first, views) = match ctx.storage_level_views.get(&root) {
        Some(run) => *run,
        None => add_run(ctx, root, element.is_some(), image_ty).ok_or_else(unsupported)??,
    };

    let uint = ctx.ty_uint();
    let mut add = |ctx: &mut Ctx, op, a: Word, b: Word| {
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(op, Some(uint), Some(id), vec![Operand::IdRef(a), Operand::IdRef(b)]));
        id
    };
    let base = ctx.const_uint(first);
    let mut index = add(ctx, Op::IAdd, level, base);
    if let Some(element) = element {
        let element = sample_layer_to_uint(ctx, element, out)?;
        let stride = ctx.const_uint(VIEWS_PER_TEXTURE);
        let offset = ctx.module.fresh_id();
        let sum = ctx.module.fresh_id();
        out.push(Instruction::new(Op::IMul, Some(uint), Some(offset), vec![Operand::IdRef(element), Operand::IdRef(stride)]));
        out.push(Instruction::new(Op::IAdd, Some(uint), Some(sum), vec![Operand::IdRef(index), Operand::IdRef(offset)]));
        index = sum;
    }
    let pointer_ty = ctx.ty_ptr(StorageClass::UniformConstant, image_ty);
    let (chain, view) = (ctx.module.fresh_id(), ctx.module.fresh_id());
    out.push(Instruction::new(Op::AccessChain, Some(pointer_ty), Some(chain), vec![Operand::IdRef(views), Operand::IdRef(index)]));
    out.push(Instruction::new(Op::Load, Some(image_ty), Some(view), vec![Operand::IdRef(chain)]));
    if let Some(shape) = ctx.image_dims.get(&img).copied() {
        ctx.image_dims.insert(view, shape);
    }
    if let Some(comp) = ctx.image_comp.get(&img).copied() {
        ctx.image_comp.insert(view, comp);
    }
    ctx.image_storage.insert(view);
    if ctx.image_write_only.contains(&img) || ctx.image_write_only.contains(&root) {
        ctx.image_write_only.insert(view);
    }
    if let Some((metal_index, state)) = ctx.runtime_storage_image_values.get(&img).copied() {
        ctx.register_runtime_storage_image_value(view, metal_index, Some(state));
    }
    Ok(view)
}

/// Declares the views of every texture behind `root`. None when `root` is not a storage texture slot.
fn add_run(ctx: &mut Ctx, root: Word, array: bool, image_ty: Word) -> Option<Result<(u32, Word), String>> {
    let slots = ctx.descriptor_layout.storage_textures;
    let set = ctx.descriptor_layout.set;
    let binding = descriptor_binding(ctx, root).filter(|binding| slots.contains(*binding))?;
    if ctx.bindless_heap_vars.values().any(|var| *var == root) {
        return None;
    }
    // an array is declared from the first storage binding and starts at its own base
    let base = if array { *ctx.storage_array_base.get(&root)? } else { 0 };
    let texture = binding - slots.start + base;
    let textures = if array { array_length(ctx, root)?.checked_sub(base)? } else { 1 };

    let count = slots.len()?;
    // Slot 0 stays out: its descriptor doubles as the first element of the array.
    let mut taken = vec![false; count as usize];
    taken[0] = true;
    let declared: Vec<(Word, u32)> = ctx
        .module
        .annotations
        .iter()
        .filter_map(|inst| match inst.operands.as_slice() {
            [Operand::IdRef(var), Operand::Decoration(spirv::Decoration::Binding), Operand::LiteralBit32(binding)]
                if slots.contains(*binding) => Some((*var, binding - slots.start)),
            _ => None,
        })
        .collect();
    for (var, slot) in declared {
        let run = ctx.storage_level_views.values().find(|(_, views)| *views == var).map(|(first, _)| *first);
        let from = run.or_else(|| ctx.storage_array_base.get(&var).copied()).unwrap_or(0) + slot;
        let to = slot + array_length(ctx, var).unwrap_or(1);
        for slot in from..to.min(count) {
            taken[slot as usize] = true;
        }
    }
    let length = textures.checked_mul(VIEWS_PER_TEXTURE)?;
    let Some(first) = (1..count).find(|&first| {
        first + length <= count && !taken[first as usize..(first + length) as usize].contains(&true)
    }) else {
        return Some(Err(format!(
            "too many textures are written at a mip level other than a constant 0: {textures} more need {length} free texture slots"
        )));
    };

    let array_ty = ctx.ty_array(image_ty, first + length);
    let pointer_ty = ctx.ty_ptr(StorageClass::UniformConstant, array_ty);
    let views = ctx.module.fresh_id();
    ctx.new_globals.push(Instruction::new(
        Op::Variable,
        Some(pointer_ty),
        Some(views),
        vec![Operand::StorageClass(StorageClass::UniformConstant)],
    ));
    decorate_binding(&mut ctx.module, views, set, slots.start);
    ctx.interface_buffer_var(views);
    ctx.storage_array_base.insert(views, 0);
    ctx.module.debug_module_processed.push(Instruction::new(
        Op::ModuleProcessed,
        None,
        None,
        vec![Operand::LiteralString(format!("{LEVEL_RUN_TAG} {texture} {first} {textures}"))],
    ));
    ctx.storage_level_views.insert(root, (first, views));
    Some(Ok((first, views)))
}

/// The length of the descriptor array `var` is declared as, None for a single descriptor.
fn array_length(ctx: &Ctx, var: Word) -> Option<u32> {
    let id = |inst: &Instruction, at: usize| match inst.operands.get(at) {
        Some(Operand::IdRef(id)) => Some(*id),
        _ => None,
    };
    let pointer = value_inst(ctx, var)?.result_type?;
    let pointee = id(&type_def_of(ctx, pointer)?, 1)?;
    let array = type_def_of(ctx, pointee).filter(|def| def.class.opcode == Op::TypeArray)?;
    match value_inst(ctx, id(&array, 1)?)?.operands.first() {
        Some(Operand::LiteralBit32(length)) => Some(*length),
        _ => None,
    }
}

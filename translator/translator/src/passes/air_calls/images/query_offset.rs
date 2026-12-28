use super::*;

pub(in crate::passes) fn query_image_size(
    ctx: &mut Ctx,
    img: Word,
    spatial: usize,
    arrayed: bool,
    lod: Word,
    out: &mut Vec<Instruction>,
) -> Word {
    let result_ty = if spatial == 1 && !arrayed {
        ctx.ty_uint()
    } else {
        ctx.ty_vec_uint((spatial + usize::from(arrayed)) as u32)
    };
    let size = ctx.module.fresh_id();
    let query_op = image_size_query_op(ctx, img);
    let mut ops = vec![Operand::IdRef(img)];
    if query_op == Op::ImageQuerySizeLod {
        ops.push(Operand::IdRef(lod));
    }
    out.push(Instruction::new(query_op, Some(result_ty), Some(size), ops));
    size
}

pub(in crate::passes) fn push_image_read_or_fetch(
    ctx: &mut Ctx,
    out: &mut Vec<Instruction>,
    img: Word,
    coord: Word,
    lod: Option<Word>,
    result_ty: Word,
    result: Word,
) -> Result<(), String> {
    let mut ops = vec![Operand::IdRef(img), Operand::IdRef(coord)];
    let op = if image_is_storage(ctx, img) {
        ctx.require_runtime_storage_image_use(img, RuntimeStorageImageUse::Read)?;
        Op::ImageRead
    } else {
        if let Some(lod) = lod {
            ops.push(Operand::ImageOperands(spirv::ImageOperands::LOD));
            ops.push(Operand::IdRef(lod));
        }
        Op::ImageFetch
    };
    out.push(Instruction::new(op, Some(result_ty), Some(result), ops));
    Ok(())
}

pub(in crate::passes) fn image_size_component(
    ctx: &mut Ctx,
    size: Word,
    idx: usize,
    spatial: usize,
    arrayed: bool,
    out: &mut Vec<Instruction>,
) -> Result<Word, String> {
    if spatial == 1 && !arrayed {
        return Ok(size);
    }
    let component = ctx.module.fresh_id();
    let uint = ctx.ty_uint();
    out.push(Instruction::new(
        Op::CompositeExtract,
        Some(uint),
        Some(component),
        vec![Operand::IdRef(size), Operand::LiteralBit32(idx as u32)],
    ));
    Ok(component)
}

pub(in crate::passes) fn logical_not(
    ctx: &mut Ctx,
    value: Word,
    out: &mut Vec<Instruction>,
) -> Word {
    let result = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::LogicalNot,
        Some(ctx.ty_bool()),
        Some(result),
        vec![Operand::IdRef(value)],
    ));
    result
}

pub(in crate::passes) fn logical_and(
    ctx: &mut Ctx,
    lhs: Word,
    rhs: Word,
    out: &mut Vec<Instruction>,
) -> Word {
    let result = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::LogicalAnd,
        Some(ctx.ty_bool()),
        Some(result),
        vec![Operand::IdRef(lhs), Operand::IdRef(rhs)],
    ));
    result
}

pub(in crate::passes) fn sample_const_or_dynamic_offset(
    ctx: &Ctx,
    arrayed: bool,
    args: &[Word],
    expected_lanes: u32,
) -> Result<(Option<Vec<i32>>, Option<Word>), String> {
    let Some(arg) = find_sample_offset_arg(ctx, arrayed, args, expected_lanes) else {
        return Ok((None, None));
    };
    let constant = match expected_lanes {
        1 => const_i32_components::<1>(ctx, arg, 1).map(|v| v.map(|v| v.to_vec())),
        2 => const_i32_components::<2>(ctx, arg, 2).map(|v| v.map(|v| v.to_vec())),
        3 => const_i32_components::<3>(ctx, arg, 3).map(|v| v.map(|v| v.to_vec())),
        _ => Err("air.sample_texture pixel offset has unsupported lane count".into()),
    };
    match constant {
        Ok(Some(offset)) => Ok((Some(offset), None)),
        Ok(None) | Err(_) => Ok((None, Some(arg))),
    }
}

pub(in crate::passes) fn find_sample_offset_arg(
    ctx: &Ctx,
    arrayed: bool,
    args: &[Word],
    expected_lanes: u32,
) -> Option<Word> {
    let start = if arrayed { 4 } else { 3 };
    let rest = args.get(start..)?;
    for &arg in rest {
        let Some(ty) = value_result_type(ctx, arg) else {
            continue;
        };
        let Some(def) = type_def_of(ctx, ty) else {
            continue;
        };
        if def.class.opcode != Op::TypeVector
            || !matches!(
                def.operands.get(1),
                Some(Operand::LiteralBit32(lanes)) if *lanes == expected_lanes
            )
        {
            continue;
        }
        let Some(Operand::IdRef(elem)) = def.operands.first() else {
            continue;
        };
        if type_def_of(ctx, *elem)
            .map(|elem| elem.class.opcode != Op::TypeInt)
            .unwrap_or(true)
        {
            continue;
        }
        return Some(arg);
    }
    None
}

#[allow(clippy::too_many_arguments)]
pub(in crate::passes) fn apply_dynamic_sample_offset(
    ctx: &mut Ctx,
    img: Word,
    arrayed: bool,
    coord: Word,
    offset: Word,
    spatial: usize,
    level: Option<Word>,
    out: &mut Vec<Instruction>,
) -> Result<Word, String> {
    let coord_lanes = spatial + usize::from(arrayed);
    let coord_components = sample_coord_components(ctx, coord, coord_lanes as u32, out)?;
    let offset_components = dynamic_i32_offset_components(ctx, offset, spatial, out)?;
    // An offset counts texels of the level that is sampled.
    let lod = level.unwrap_or_else(|| ctx.const_uint(0));
    let size = query_image_size(ctx, img, spatial, arrayed, lod, out);
    let mut adjusted = Vec::with_capacity(coord_lanes);
    for idx in 0..spatial {
        let Operand::IdRef(coord_component) = coord_components[idx] else {
            return Err("air.sample_texture coord component is not an id".into());
        };
        let size_component = image_size_component(ctx, size, idx, spatial, arrayed, out)?;
        let size_f = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ConvertUToF,
            Some(ctx.ty_float()),
            Some(size_f),
            vec![Operand::IdRef(size_component)],
        ));
        let delta = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FDiv,
            Some(ctx.ty_float()),
            Some(delta),
            vec![
                Operand::IdRef(offset_components[idx]),
                Operand::IdRef(size_f),
            ],
        ));
        let shifted = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FAdd,
            Some(ctx.ty_float()),
            Some(shifted),
            vec![Operand::IdRef(coord_component), Operand::IdRef(delta)],
        ));
        adjusted.push(Operand::IdRef(shifted));
    }
    if arrayed {
        adjusted.push(coord_components[spatial].clone());
    }
    if adjusted.len() == 1 {
        let Operand::IdRef(coord) = adjusted[0] else {
            return Err("air.sample_texture: adjusted sample coord component is not an id".into());
        };
        return Ok(coord);
    }
    let adjusted_coord = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::CompositeConstruct,
        Some(ctx.ty_vecf(adjusted.len() as u32)),
        Some(adjusted_coord),
        adjusted,
    ));
    Ok(adjusted_coord)
}

pub(in crate::passes) fn dynamic_i32_offset_components(
    ctx: &mut Ctx,
    offset: Word,
    spatial: usize,
    out: &mut Vec<Instruction>,
) -> Result<Vec<Word>, String> {
    let ty = value_result_type(ctx, offset).ok_or("air.sample_texture offset has no type")?;
    let def = type_def_of(ctx, ty).ok_or("air.sample_texture offset type is undefined")?;
    let Op::TypeVector = def.class.opcode else {
        return Err("air.sample_texture dynamic offset is not a vector".into());
    };
    let Some(Operand::LiteralBit32(lanes)) = def.operands.get(1) else {
        return Err("air.sample_texture dynamic offset vector missing length".into());
    };
    if *lanes as usize != spatial {
        return Err("air.sample_texture dynamic offset has unexpected lane count".into());
    }
    let Some(Operand::IdRef(elem_ty)) = def.operands.first() else {
        return Err("air.sample_texture dynamic offset vector missing element type".into());
    };
    let mut components = Vec::with_capacity(spatial);
    for idx in 0..spatial {
        let raw = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeExtract,
            Some(*elem_ty),
            Some(raw),
            vec![Operand::IdRef(offset), Operand::LiteralBit32(idx as u32)],
        ));
        let converted = ctx.module.fresh_id();
        out.push(Instruction::new(
            // Metal texel offsets are signed; the module types every LLVM integer as unsigned
            Op::ConvertSToF,
            Some(ctx.ty_float()),
            Some(converted),
            vec![Operand::IdRef(raw)],
        ));
        components.push(converted);
    }
    Ok(components)
}

pub(in crate::passes) fn dynamic_i32_integer_offset_components(
    ctx: &mut Ctx,
    offset: Word,
    spatial: usize,
    out: &mut Vec<Instruction>,
) -> Result<Vec<Word>, String> {
    let ty = value_result_type(ctx, offset).ok_or("air.sample_texture offset has no type")?;
    let def = type_def_of(ctx, ty).ok_or("air.sample_texture offset type is undefined")?;
    let Op::TypeVector = def.class.opcode else {
        return Err("air.sample_texture dynamic offset is not a vector".into());
    };
    let Some(Operand::LiteralBit32(lanes)) = def.operands.get(1) else {
        return Err("air.sample_texture dynamic offset vector missing length".into());
    };
    if *lanes as usize != spatial {
        return Err("air.sample_texture dynamic offset has unexpected lane count".into());
    }
    let Some(Operand::IdRef(elem_ty)) = def.operands.first() else {
        return Err("air.sample_texture dynamic offset vector missing element type".into());
    };
    let sint = ctx.ty_sint();
    let mut components = Vec::with_capacity(spatial);
    for idx in 0..spatial {
        let raw = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeExtract,
            Some(*elem_ty),
            Some(raw),
            vec![Operand::IdRef(offset), Operand::LiteralBit32(idx as u32)],
        ));
        components.push(coerce_same_shape_integer(ctx, out, raw, *elem_ty, sint)?);
    }
    Ok(components)
}

pub(in crate::passes) fn const_bool_value(ctx: &Ctx, value: Word) -> Option<bool> {
    match value_inst(ctx, value)?.class.opcode {
        Op::ConstantTrue => Some(true),
        Op::ConstantFalse => Some(false),
        _ => None,
    }
}

pub(in crate::passes) fn sample_layer_to_uint(
    ctx: &mut Ctx,
    layer: Word,
    out: &mut Vec<Instruction>,
) -> Result<Word, String> {
    let ty = value_result_type(ctx, layer).ok_or("air.sample_texture layer has no type")?;
    let def = type_def_of(ctx, ty).ok_or("air.sample_texture layer type is undefined")?;
    match def.class.opcode {
        Op::TypeInt => {
            let uint = ctx.ty_uint();
            if ty == uint {
                return Ok(layer);
            }
            let layer_u = ctx.module.fresh_id();
            let op = if scalar_bit_width(ctx, ty) == 32 {
                Op::Bitcast
            } else {
                Op::UConvert
            };
            out.push(Instruction::new(
                op,
                Some(uint),
                Some(layer_u),
                vec![Operand::IdRef(layer)],
            ));
            Ok(layer_u)
        }
        Op::TypeFloat => {
            let layer_u = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ConvertFToU,
                Some(ctx.ty_uint()),
                Some(layer_u),
                vec![Operand::IdRef(layer)],
            ));
            Ok(layer_u)
        }
        _ => Err("air.sample_texture layer is not scalar int/float".into()),
    }
}

/// The level an emulated sample fetches from: what the sampler's mip filter, LOD clamp and the
/// texture's level count make of the LOD. A pixel-coordinate sampler has no mip filter, so reads level 0.
pub(in crate::passes) fn sampler_fetch_level(
    ctx: &mut Ctx,
    state: crate::reflect::StaticSamplerState,
    img: Word,
    lod: Option<Word>,
    out: &mut Vec<Instruction>,
) -> Result<Word, String> {
    use crate::passes::air_calls::GLSLstd450 as G;
    if state.mip_filter == crate::reflect::SamplerMipFilter::None || state.uses_pixel_coordinates() {
        return Ok(ctx.const_uint(0));
    }
    let img = load_image_if_pointer(ctx, img, out);
    let (float, uint, glsl) = (ctx.ty_float(), ctx.ty_uint(), ctx.glsl());
    let lod = match lod {
        Some(lod) => lod,
        None => ctx.const_float(0.0),
    };
    let min = ctx.const_float(state.lod_min_clamp.max(0.0));
    let max = ctx.const_float(state.lod_max_clamp.max(state.lod_min_clamp.max(0.0)));
    let half = ctx.const_float(0.5);
    let one = ctx.const_uint(1);
    let mut emit = |ctx: &mut Ctx, op: Op, ty: Word, ops: Vec<Operand>| {
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(op, Some(ty), Some(id), ops));
        id
    };
    let ext = |f: G, args: &[Word]| {
        let mut ops = vec![
            Operand::IdRef(glsl),
            Operand::LiteralExtInstInteger(f as u32),
        ];
        ops.extend(args.iter().map(|&a| Operand::IdRef(a)));
        ops
    };
    let clamped = emit(ctx, Op::ExtInst, float, ext(G::FClamp, &[lod, min, max]));
    let biased = emit(ctx, Op::FAdd, float, vec![Operand::IdRef(clamped), Operand::IdRef(half)]);
    let nearest = emit(ctx, Op::ConvertFToU, uint, vec![Operand::IdRef(biased)]);
    let levels = emit(ctx, Op::ImageQueryLevels, uint, vec![Operand::IdRef(img)]);
    let last = emit(ctx, Op::ISub, uint, vec![Operand::IdRef(levels), Operand::IdRef(one)]);
    Ok(emit(ctx, Op::ExtInst, uint, ext(G::UMin, &[nearest, last])))
}

/// Without a mip filter Metal reads level 0 whatever `min_lod_clamp` says (the clamp still picks the minification
/// filter); SPIR-V `MinLod` would win over the sampler's `maxLod` and pick a later level.
pub(in crate::passes) fn min_lod_without_mips(
    ctx: &mut Ctx,
    state: Option<crate::reflect::StaticSamplerState>,
    min_lod: Option<Word>,
    out: &mut Vec<Instruction>,
) -> Option<Word> {
    use crate::passes::air_calls::GLSLstd450 as G;
    let min_lod = min_lod?;
    if state.is_none_or(|state| state.mip_filter != crate::reflect::SamplerMipFilter::None) {
        return Some(min_lod);
    }
    let (float, glsl, quarter) = (ctx.ty_float(), ctx.glsl(), ctx.const_float(0.25));
    let smaller = ctx.module.fresh_id();
    let ops = vec![Operand::IdRef(glsl), Operand::LiteralExtInstInteger(G::FMin as u32), Operand::IdRef(min_lod), Operand::IdRef(quarter)];
    out.push(Instruction::new(Op::ExtInst, Some(float), Some(smaller), ops));
    Some(smaller)
}

/// The LOD of an emulated sample: the explicit level, else what the derivatives of a fragment shader give
/// (0 in other stages), with `bias` and `min_lod_clamp`.
#[allow(clippy::too_many_arguments)]
pub(in crate::passes) fn emulated_sample_lod(
    ctx: &mut Ctx,
    state: crate::reflect::StaticSamplerState,
    img: Word,
    sampler: Word,
    coord: Word,
    arrayed: bool,
    args: &[Word],
    out: &mut Vec<Instruction>,
) -> Result<Option<Word>, String> {
    use crate::passes::air_calls::GLSLstd450 as G;
    let level = find_sample_level(ctx, arrayed, args, out);
    if let Some(SampleLevel::Explicit(lod)) = level {
        return Ok(Some(lod));
    }
    if state.mip_filter == crate::reflect::SamplerMipFilter::None || state.uses_pixel_coordinates() {
        return Ok(None);
    }
    let float = ctx.ty_float();
    let mut lod = if matches!(ctx.stage, Stage::Fragment) {
        let img = load_image_if_pointer(ctx, img, out);
        let img_ty = value_result_type(ctx, img).ok_or("air.sample_texture image has no type")?;
        let si_ty = ctx.ty_sampled_image(img_ty);
        let sampler = valid_sampler_value(ctx, sampler, out)?;
        let (si, both, lod) = (ctx.module.fresh_id(), ctx.module.fresh_id(), ctx.module.fresh_id());
        let v2 = ctx.ty_vecf(2);
        out.push(Instruction::new(Op::SampledImage, Some(si_ty), Some(si), vec![Operand::IdRef(img), Operand::IdRef(sampler)]));
        out.push(Instruction::new(Op::ImageQueryLod, Some(v2), Some(both), vec![Operand::IdRef(si), Operand::IdRef(coord)]));
        out.push(Instruction::new(Op::CompositeExtract, Some(float), Some(lod), vec![Operand::IdRef(both), Operand::LiteralBit32(1)]));
        lod
    } else {
        ctx.const_float(0.0)
    };
    if let Some(SampleLevel::Bias(bias)) = level {
        let sum = ctx.module.fresh_id();
        out.push(Instruction::new(Op::FAdd, Some(float), Some(sum), vec![Operand::IdRef(lod), Operand::IdRef(bias)]));
        lod = sum;
    }
    if let Some(min_lod) = implicit_min_lod(ctx, arrayed, args) {
        let glsl = ctx.glsl();
        let larger = ctx.module.fresh_id();
        let ops = vec![Operand::IdRef(glsl), Operand::LiteralExtInstInteger(G::FMax as u32), Operand::IdRef(lod), Operand::IdRef(min_lod)];
        out.push(Instruction::new(Op::ExtInst, Some(float), Some(larger), ops));
        lod = larger;
    }
    Ok(Some(lod))
}

/// The mip level a sample reads, for scaling a run-time offset (SPIR-V has no run-time offset outside gather).
/// Exact with an explicit level and a nearest mip filter; between two levels the nearer one is taken.
#[allow(clippy::too_many_arguments)]
pub(in crate::passes) fn sampled_offset_level(
    ctx: &mut Ctx,
    img: Word,
    sampled_image: Word,
    coord: Word,
    level: Option<SampleLevel>,
    grad: Option<(Word, Word)>,
    min_lod: Option<Word>,
    spatial: usize,
    arrayed: bool,
    out: &mut Vec<Instruction>,
) -> Result<Option<Word>, String> {
    use crate::passes::air_calls::GLSLstd450 as G;
    let (float, uint, glsl) = (ctx.ty_float(), ctx.ty_uint(), ctx.glsl());
    let emit = |ctx: &mut Ctx, out: &mut Vec<Instruction>, op: Op, ty: Word, ops: Vec<Operand>| {
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(op, Some(ty), Some(id), ops));
        id
    };
    let ext = |ctx: &mut Ctx, out: &mut Vec<Instruction>, f: G, args: &[Word]| {
        let mut ops = vec![Operand::IdRef(glsl), Operand::LiteralExtInstInteger(f as u32)];
        ops.extend(args.iter().map(|&a| Operand::IdRef(a)));
        emit(ctx, out, Op::ExtInst, float, ops)
    };
    let mut lod = if let Some((dx, dy)) = grad {
        let zero = ctx.const_uint(0);
        let size = query_image_size(ctx, img, spatial, arrayed, zero, out);
        let (mut x2, mut y2) = (ctx.const_float(0.0), ctx.const_float(0.0));
        for idx in 0..spatial {
            let size = image_size_component(ctx, size, idx, spatial, arrayed, out)?;
            let size = emit(ctx, out, Op::ConvertUToF, float, vec![Operand::IdRef(size)]);
            for (sum, d) in [(&mut x2, dx), (&mut y2, dy)] {
                let lane = emit(ctx, out, Op::CompositeExtract, float, vec![Operand::IdRef(d), Operand::LiteralBit32(idx as u32)]);
                let texels = emit(ctx, out, Op::FMul, float, vec![Operand::IdRef(lane), Operand::IdRef(size)]);
                let square = emit(ctx, out, Op::FMul, float, vec![Operand::IdRef(texels), Operand::IdRef(texels)]);
                *sum = emit(ctx, out, Op::FAdd, float, vec![Operand::IdRef(*sum), Operand::IdRef(square)]);
            }
        }
        let longest = ext(ctx, out, G::FMax, &[x2, y2]);
        let one = ctx.const_float(1.0);
        let longest = ext(ctx, out, G::FMax, &[longest, one]);
        let log = ext(ctx, out, G::Log2, &[longest]);
        let half = ctx.const_float(0.5);
        emit(ctx, out, Op::FMul, float, vec![Operand::IdRef(log), Operand::IdRef(half)])
    } else if let Some(SampleLevel::Explicit(lod)) = level {
        lod
    } else if matches!(ctx.stage, Stage::Fragment) {
        let v2 = ctx.ty_vecf(2);
        let both = emit(ctx, out, Op::ImageQueryLod, v2, vec![Operand::IdRef(sampled_image), Operand::IdRef(coord)]);
        let mut lod = emit(ctx, out, Op::CompositeExtract, float, vec![Operand::IdRef(both), Operand::LiteralBit32(1)]);
        if let Some(SampleLevel::Bias(bias)) = level {
            lod = emit(ctx, out, Op::FAdd, float, vec![Operand::IdRef(lod), Operand::IdRef(bias)]);
        }
        lod
    } else {
        return Ok(None);
    };
    if let Some(min_lod) = min_lod {
        lod = ext(ctx, out, G::FMax, &[lod, min_lod]);
    }
    let levels = emit(ctx, out, Op::ImageQueryLevels, uint, vec![Operand::IdRef(img)]);
    let one = ctx.const_uint(1);
    let last = emit(ctx, out, Op::ISub, uint, vec![Operand::IdRef(levels), Operand::IdRef(one)]);
    let last = emit(ctx, out, Op::ConvertUToF, float, vec![Operand::IdRef(last)]);
    let half = ctx.const_float(0.5);
    let nearest = emit(ctx, out, Op::FAdd, float, vec![Operand::IdRef(lod), Operand::IdRef(half)]);
    let nearest = ext(ctx, out, G::Floor, &[nearest]);
    let zero = ctx.const_float(0.0);
    let nearest = ext(ctx, out, G::FClamp, &[nearest, zero, last]);
    Ok(Some(emit(ctx, out, Op::ConvertFToU, uint, vec![Operand::IdRef(nearest)])))
}

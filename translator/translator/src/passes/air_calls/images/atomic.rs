use super::*;

pub(in crate::passes) fn lower_atomic_texture(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let op = name
        .strip_prefix("air.atomic_")
        .and_then(|rest| rest.split("_explicit_texture_").next())
        .ok_or_else(|| format!("unsupported texture atomic intrinsic: {name}"))?;
    let (dim, arrayed) = intrinsic_texture_shape(name)
        .ok_or_else(|| format!("{name}: no texture shape in the intrinsic name"))?;
    if !matches!(dim, Dim::Dim1D | Dim::Dim2D | Dim::Dim3D | Dim::DimBuffer)
        || (arrayed && !matches!(dim, Dim::Dim1D | Dim::Dim2D))
    {
        return Err(format!(
            "{name}: texture atomics exist on 1d, 1d_array, 2d, 2d_array, 3d and buffer only"
        ));
    }
    // Older store calls put the texel before the coordinate. Newer calls can
    // carry a spatial offset between the address and the operation's payload.
    let store_first = op == "store" && args.get(1)
        .and_then(|&v| value_result_type(ctx, v))
        .and_then(|ty| resolve::integer_shape(ctx, ty)) == Some((32, 4));
    let coord_at = 1 + usize::from(store_first);
    let after_coord = coord_at + 1 + usize::from(arrayed);
    let payload = match op {
        "load" => 0,
        "store" if store_first => 0,
        "compare_exchange_weak" => 3, // expected, desired and failure ordering
        _ => 1,
    };
    let min_args = after_coord + payload + 2;
    if args.len() < min_args {
        return Err(format!(
            "{name} expects at least {min_args} operands, got {}",
            args.len()
        ));
    }
    let mut image = resolve_image_value(ctx, args[0]);
    if !image_is_storage(ctx, image) {
        image = recovered_image_for_private_operand(ctx, image, name, ImageOperandUse::Storage)
            .ok_or_else(|| format!("{name} on non-storage image id {image}"))?;
    }
    let (_, _, comp) = image_shape_or_recorded(ctx, image);
    let signed = match comp {
        crate::passes::ImageComp::Uint => false,
        crate::passes::ImageComp::Sint => true,
        crate::passes::ImageComp::Float => {
            return Err(format!("{name} requires an integer storage image"))
        }
    };
    ctx.require_runtime_storage_image_use(image, RuntimeStorageImageUse::Atomic)?;
    let image_pointer = if value_is_pointer(ctx, image) {
        image
    } else {
        value_inst(ctx, image)
            .filter(|instruction| instruction.class.opcode == Op::Load)
            .and_then(|instruction| instruction.operands.first())
            .and_then(|operand| match operand {
                Operand::IdRef(pointer) => Some(*pointer),
                _ => None,
            })
            .ok_or_else(|| format!("{name} image has no descriptor pointer"))?
    };
    let mut out = Vec::new();
    let mut coord = args[coord_at];
    let mut layer = arrayed.then(|| args[coord_at + 1]);
    let mut data = after_coord;
    if args.len() > min_args {
        let lanes = match dim {
            Dim::Dim2D => 2,
            Dim::Dim3D => 3,
            _ => 1,
        };
        let is_offset = |id| value_result_type(ctx, id)
            .and_then(|ty| resolve::integer_shape(ctx, ty))
            .is_some_and(|(_, n)| n == lanes);
        // a 1d array has no offset operand: the scalar after its coordinate is the layer
        let offset = if arrayed && lanes > 1 && is_offset(args[coord_at + 1]) {
            layer = Some(args[after_coord]);
            args[coord_at + 1]
        } else {
            args[after_coord]
        };
        if is_offset(offset) {
            let (base, ty) = coerce_image_coord32_typed(ctx, coord, &mut out, name)?;
            let (delta, delta_ty) = coerce_image_coord32_typed(ctx, offset, &mut out, name)?;
            if ty != delta_ty {
                return Err(format!("{name} coordinate and offset shapes differ"));
            }
            coord = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::IAdd, Some(ty), Some(coord),
                vec![Operand::IdRef(base), Operand::IdRef(delta)],
            ));
            data += 1;
        }
    }
    let coord = build_fetch_coord(ctx, dim, arrayed, coord, layer, &mut out)?;
    let uint = ctx.ty_uint();
    let elem = if signed { ctx.ty_sint() } else { uint };
    let lane0t =
        |ctx: &mut Ctx, out: &mut Vec<Instruction>, v4: Word, vty: Word| -> Result<Word, String> {
            if resolve::integer_shape(ctx, vty) != Some((32, 4)) {
                return Err(format!("{name} value must be a four-lane i32 vector"));
            }
            let lane_ty = vector_element_type(ctx, vty).unwrap_or(uint);
            let x = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::CompositeExtract,
                Some(lane_ty),
                Some(x),
                vec![Operand::IdRef(v4), Operand::LiteralBit32(0)],
            ));
            if lane_ty == elem {
                return Ok(x);
            }
            let c = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::Bitcast,
                Some(elem),
                Some(c),
                vec![Operand::IdRef(x)],
            ));
            Ok(c)
        };
    let lane0 = |ctx: &mut Ctx, out: &mut Vec<Instruction>, v4: Word| -> Result<Word, String> {
        let vty = value_result_type(ctx, v4).ok_or_else(|| format!("{name} value untyped"))?;
        lane0t(ctx, out, v4, vty)
    };
    let pointer_ty = ctx.ty_ptr(StorageClass::Image, elem);
    let pointer = ctx.module.fresh_id();
    let sample = ctx.const_uint(0);
    out.push(Instruction::new(
        Op::ImageTexelPointer,
        Some(pointer_ty),
        Some(pointer),
        vec![
            Operand::IdRef(image_pointer),
            Operand::IdRef(coord),
            Operand::IdRef(sample),
        ],
    ));
    let scope = ctx.const_uint(Scope::Device as u32);
    let semantics = ctx.const_uint(MemorySemantics::RELAXED.bits());
    let widen = |ctx: &mut Ctx, out: &mut Vec<Instruction>, found: Word, rty: Word, res: Word| {
        let lane_ty = vector_element_type(ctx, rty).unwrap_or(uint);
        let v = if lane_ty == elem {
            found
        } else {
            let c = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::Bitcast,
                Some(lane_ty),
                Some(c),
                vec![Operand::IdRef(found)],
            ));
            c
        };
        let undefined = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::Undef,
            Some(rty),
            Some(undefined),
            vec![],
        ));
        out.push(Instruction::new(
            Op::CompositeInsert,
            Some(rty),
            Some(res),
            vec![
                Operand::IdRef(v),
                Operand::IdRef(undefined),
                Operand::LiteralBit32(0),
            ],
        ));
    };
    match op {
        "store" => {
            let value = lane0(ctx, &mut out, args[if store_first { 1 } else { data }])?;
            out.push(Instruction::new(
                Op::AtomicStore,
                None,
                None,
                vec![
                    Operand::IdRef(pointer),
                    Operand::IdScope(scope),
                    Operand::IdMemorySemantics(semantics),
                    Operand::IdRef(value),
                ],
            ));
        }
        "load" => {
            let res = res.ok_or_else(|| format!("{name} has no result"))?;
            let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
            let found = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::AtomicLoad,
                Some(elem),
                Some(found),
                vec![
                    Operand::IdRef(pointer),
                    Operand::IdScope(scope),
                    Operand::IdMemorySemantics(semantics),
                ],
            ));
            widen(ctx, &mut out, found, rty, res);
        }
        "compare_exchange_weak" => {
            let res = res.ok_or_else(|| format!("{name} has no result"))?;
            let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
            let expected_ptr = args[data];
            let expected_ty = value_result_type(ctx, args[data + 1])
                .ok_or_else(|| format!("{name} desired value untyped"))?;
            let loaded = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::Load,
                Some(expected_ty),
                Some(loaded),
                vec![Operand::IdRef(expected_ptr)],
            ));
            let comparator = lane0t(ctx, &mut out, loaded, expected_ty)?;
            let desired = lane0(ctx, &mut out, args[data + 1])?;
            let found = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::AtomicCompareExchange,
                Some(elem),
                Some(found),
                vec![
                    Operand::IdRef(pointer),
                    Operand::IdScope(scope),
                    Operand::IdMemorySemantics(semantics),
                    Operand::IdMemorySemantics(semantics),
                    Operand::IdRef(desired),
                    Operand::IdRef(comparator),
                ],
            ));
            let lane_ty = vector_element_type(ctx, expected_ty).unwrap_or(uint);
            let back = if lane_ty == elem {
                found
            } else {
                let c = ctx.module.fresh_id();
                out.push(Instruction::new(
                    Op::Bitcast,
                    Some(lane_ty),
                    Some(c),
                    vec![Operand::IdRef(found)],
                ));
                c
            };
            let updated = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::CompositeInsert,
                Some(expected_ty),
                Some(updated),
                vec![
                    Operand::IdRef(back),
                    Operand::IdRef(loaded),
                    Operand::LiteralBit32(0),
                ],
            ));
            out.push(Instruction::new(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(expected_ptr), Operand::IdRef(updated)],
            ));
            out.push(Instruction::new(
                Op::IEqual,
                Some(rty),
                Some(res),
                vec![Operand::IdRef(found), Operand::IdRef(comparator)],
            ));
        }
        _ => {
            let res = res.ok_or_else(|| format!("{name} has no result"))?;
            let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
            let opcode = match (op, signed) {
                ("fetch_add", _) => Op::AtomicIAdd,
                ("fetch_sub", _) => Op::AtomicISub,
                ("fetch_and", _) => Op::AtomicAnd,
                ("fetch_or", _) => Op::AtomicOr,
                ("fetch_xor", _) => Op::AtomicXor,
                ("fetch_min", true) => Op::AtomicSMin,
                ("fetch_min", false) => Op::AtomicUMin,
                ("fetch_max", true) => Op::AtomicSMax,
                ("fetch_max", false) => Op::AtomicUMax,
                ("exchange", _) => Op::AtomicExchange,
                _ => {
                    return Err(format!(
                        "unsupported texture atomic operation `{op}`: {name}"
                    ))
                }
            };
            let value = lane0(ctx, &mut out, args[data])?;
            let found = ctx.module.fresh_id();
            out.push(Instruction::new(
                opcode,
                Some(elem),
                Some(found),
                vec![
                    Operand::IdRef(pointer),
                    Operand::IdScope(scope),
                    Operand::IdMemorySemantics(semantics),
                    Operand::IdRef(value),
                ],
            ));
            widen(ctx, &mut out, found, rty, res);
        }
    }
    Ok(out)
}

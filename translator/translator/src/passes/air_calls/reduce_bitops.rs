use super::*;
use spirv::GroupOperation;

/// The quad forms are the SIMD reductions over a cluster of four lanes: only the threads of the quad that are running
/// count, and the helper threads of a fragment quad are running. A shuffle from the neighbouring lanes read whatever an
/// inactive lane held.
pub(in crate::passes) fn quad_cluster(ctx: &mut Ctx, mut insts: Vec<Instruction>) -> Vec<Instruction> {
    let four = ctx.const_uint(4);
    for inst in &mut insts {
        if inst.operands.get(1) == Some(&Operand::GroupOperation(GroupOperation::ClusteredReduce)) {
            inst.operands[3] = Operand::IdRef(four);
        }
    }
    insts
}

pub(in crate::passes) fn group_reduce_operands(
    ctx: &mut Ctx,
    scope: Word,
    operation: GroupOperation,
    value: Word,
) -> Vec<Operand> {
    if matches!(operation, GroupOperation::Reduce) {
        let cluster = ctx.const_uint(32);
        return vec![
            Operand::IdScope(scope),
            Operand::GroupOperation(GroupOperation::ClusteredReduce),
            Operand::IdRef(value),
            Operand::IdRef(cluster),
        ];
    }
    vec![
        Operand::IdScope(scope),
        Operand::GroupOperation(operation),
        Operand::IdRef(value),
    ]
}

/// The identity of a sum (null) or of a product (one) of this scalar or vector type.
fn arithmetic_identity(ctx: &mut Ctx, ty: Word, product: bool) -> Word {
    if !product {
        return ctx.const_null(ty);
    }
    let elem = element_type(ctx, ty);
    let one = if !is_float_type(ctx, elem) {
        ctx.const_int_of(elem, 1)
    } else if is_f32_scalar(ctx, elem) {
        ctx.const_float(1.0)
    } else {
        ctx.const_half(1.0)
    };
    match vector_type_shape(ctx, ty) {
        Some((_, lanes)) => ctx.const_composite(ty, vec![one; lanes as usize]),
        None => one,
    }
}

fn is_float_type(ctx: &Ctx, ty: Word) -> bool {
    type_def_of(ctx, ty).is_some_and(|def| def.class.opcode == Op::TypeFloat)
}

/// Sum or product over the SIMD-group: the reduction and the two scans.
pub(in crate::passes) fn lower_simd_arithmetic(
    ctx: &mut Ctx,
    result: Word,
    result_type: Word,
    value: Word,
    operation: GroupOperation,
    product: bool,
) -> Result<Vec<Instruction>, String> {
    let elem_ty = element_type(ctx, result_type);
    let Some(elem_def) = type_def_of(ctx, elem_ty) else {
        return Err("simd sum or product element type is undefined".to_string());
    };
    let op = match (elem_def.class.opcode, product) {
        (Op::TypeFloat, false) => Op::GroupNonUniformFAdd,
        (Op::TypeInt, false) => Op::GroupNonUniformIAdd,
        (Op::TypeFloat, true) => Op::GroupNonUniformFMul,
        (Op::TypeInt, true) => Op::GroupNonUniformIMul,
        _ => return Err("simd sum or product element type is not numeric".to_string()),
    };
    let scope = ctx.const_uint(Scope::Subgroup as u32);
    if !matches!(
        operation,
        GroupOperation::ExclusiveScan | GroupOperation::InclusiveScan
    ) {
        let operands = group_reduce_operands(ctx, scope, operation, value);
        return Ok(vec![Instruction::new(
            op,
            Some(result_type),
            Some(result),
            operands,
        )]);
    }

    let uint = ctx.ty_uint();
    let bool_ty = ctx.ty_bool();
    let vec_lanes = type_def_of(ctx, result_type).and_then(|def| {
        if def.class.opcode == Op::TypeVector {
            match def.operands.get(1) {
                Some(Operand::LiteralBit32(n)) => Some(*n),
                _ => None,
            }
        } else {
            None
        }
    });
    let sel_bool_ty = match vec_lanes {
        Some(n) => ctx.ty_vec_bool(n),
        None => bool_ty,
    };
    let identity = arithmetic_identity(ctx, result_type, product);
    let mut insts = Vec::new();
    let lane = subgroup_lane_index_u32(ctx, &mut insts);
    let part = ctx.module.fresh_id();
    insts.push(Instruction::new(
        Op::ShiftRightLogical,
        Some(uint),
        Some(part),
        vec![Operand::IdRef(lane), Operand::IdRef(ctx.const_uint(5))],
    ));
    // Isolate each 32-lane Metal simdgroup partition (0..4 covers max Vulkan SubgroupSize 128)
    // by masking non-member lanes to the identity before each subgroup scan. This avoids
    // cross-partition FP rounding error and remains sound even when a partition's base lane is
    // inactive.
    let mut acc = 0;
    for p in 0u32..4 {
        let is_p_scalar = ctx.module.fresh_id();
        insts.push(Instruction::new(
            Op::IEqual,
            Some(bool_ty),
            Some(is_p_scalar),
            vec![Operand::IdRef(part), Operand::IdRef(ctx.const_uint(p))],
        ));
        let is_p = if let Some(n) = vec_lanes {
            let splat = ctx.module.fresh_id();
            insts.push(Instruction::new(
                Op::CompositeConstruct,
                Some(sel_bool_ty),
                Some(splat),
                vec![Operand::IdRef(is_p_scalar); n as usize],
            ));
            splat
        } else {
            is_p_scalar
        };
        let masked = ctx.module.fresh_id();
        insts.push(Instruction::new(
            Op::Select,
            Some(result_type),
            Some(masked),
            vec![Operand::IdRef(is_p), Operand::IdRef(value), Operand::IdRef(identity)],
        ));
        let scan_p = ctx.module.fresh_id();
        insts.push(Instruction::new(
            op,
            Some(result_type),
            Some(scan_p),
            group_reduce_operands(ctx, scope, operation, masked),
        ));
        if p == 0 {
            acc = scan_p;
        } else {
            let next_acc = if p == 3 {
                result
            } else {
                ctx.module.fresh_id()
            };
            insts.push(Instruction::new(
                Op::Select,
                Some(result_type),
                Some(next_acc),
                vec![
                    Operand::IdRef(is_p),
                    Operand::IdRef(scan_p),
                    Operand::IdRef(acc),
                ],
            ));
            acc = next_acc;
        }
    }
    Ok(insts)
}

/// The quad scans: SPIR-V has no clustered scan, so each thread combines the running threads of its quad that come
/// before it (and itself for an inclusive scan).
pub(in crate::passes) fn lower_quad_scan(
    ctx: &mut Ctx,
    result: Word,
    result_type: Word,
    value: Word,
    inclusive: bool,
    product: bool,
) -> Result<Vec<Instruction>, String> {
    let elem_ty = element_type(ctx, result_type);
    let op = match type_def_of(ctx, elem_ty).map(|def| def.class.opcode) {
        Some(Op::TypeFloat) if product => Op::FMul,
        Some(Op::TypeFloat) => Op::FAdd,
        Some(Op::TypeInt) if product => Op::IMul,
        Some(Op::TypeInt) => Op::IAdd,
        _ => return Err("quad scan element type is not numeric".to_string()),
    };
    let lanes = vector_type_shape(ctx, result_type).map(|(_, lanes)| lanes);
    let uint = ctx.ty_uint();
    let bool_ty = ctx.ty_bool();
    let condition_ty = match lanes {
        Some(n) => ctx.ty_vec_bool(n),
        None => bool_ty,
    };
    let scope = ctx.const_uint(Scope::Subgroup as u32);
    let mut insts = Vec::new();
    let (lane, running) = quad_running_mask(ctx, None, &mut insts);
    let mut binary = |ctx: &mut Ctx, insts: &mut Vec<Instruction>, op, ty, a, b| {
        let id = ctx.module.fresh_id();
        insts.push(Instruction::new(
            op,
            Some(ty),
            Some(id),
            vec![Operand::IdRef(a), Operand::IdRef(b)],
        ));
        id
    };
    let three = ctx.const_uint(3);
    let local = binary(ctx, &mut insts, Op::BitwiseAnd, uint, lane, three);
    let base = binary(ctx, &mut insts, Op::ISub, uint, lane, local);
    // lanes below this limit take part
    let limit = if inclusive {
        let one = ctx.const_uint(1);
        binary(ctx, &mut insts, Op::IAdd, uint, local, one)
    } else {
        local
    };
    let mut total = arithmetic_identity(ctx, result_type, product);
    for j in 0..4 {
        let index = ctx.const_uint(j);
        let source = binary(ctx, &mut insts, Op::IAdd, uint, base, index);
        let other = ctx.module.fresh_id();
        insts.push(Instruction::new(
            Op::GroupNonUniformShuffle,
            Some(result_type),
            Some(other),
            vec![
                Operand::IdScope(scope),
                Operand::IdRef(value),
                Operand::IdRef(source),
            ],
        ));
        let combined = binary(ctx, &mut insts, op, result_type, total, other);
        let below = binary(ctx, &mut insts, Op::ULessThan, bool_ty, index, limit);
        let bit = ctx.const_uint(1 << j);
        let alone = binary(ctx, &mut insts, Op::BitwiseAnd, uint, running, bit);
        let zero = ctx.const_uint(0);
        let is_running = binary(ctx, &mut insts, Op::INotEqual, bool_ty, alone, zero);
        let mut takes_part = binary(ctx, &mut insts, Op::LogicalAnd, bool_ty, below, is_running);
        if let Some(n) = lanes {
            let splat = ctx.module.fresh_id();
            insts.push(Instruction::new(
                Op::CompositeConstruct,
                Some(condition_ty),
                Some(splat),
                vec![Operand::IdRef(takes_part); n as usize],
            ));
            takes_part = splat;
        }
        let next = if j == 3 {
            result
        } else {
            ctx.module.fresh_id()
        };
        insts.push(Instruction::new(
            Op::Select,
            Some(result_type),
            Some(next),
            vec![
                Operand::IdRef(takes_part),
                Operand::IdRef(combined),
                Operand::IdRef(total),
            ],
        ));
        total = next;
    }
    Ok(insts)
}

pub(in crate::passes) fn lower_simd_bitwise(
    ctx: &mut Ctx,
    result: Word,
    result_type: Word,
    value: Word,
    operation: GroupOperation,
    op: Op,
) -> Result<Vec<Instruction>, String> {
    let elem_ty = element_type(ctx, result_type);
    let Some(elem_def) = type_def_of(ctx, elem_ty) else {
        return Err("simd bitwise element type is undefined".to_string());
    };
    if elem_def.class.opcode != Op::TypeInt {
        return Err("simd bitwise element type is not integer".to_string());
    }
    let scope = ctx.const_uint(Scope::Subgroup as u32);
    let operands = group_reduce_operands(ctx, scope, operation, value);
    Ok(vec![Instruction::new(
        op,
        Some(result_type),
        Some(result),
        operands,
    )])
}

#[derive(Clone, Copy)]
pub(in crate::passes) enum SimdExtrema {
    Min,
    Max,
}

pub(in crate::passes) fn lower_simd_extrema(
    ctx: &mut Ctx,
    name: &str,
    result: Word,
    result_type: Word,
    value: Word,
    operation: GroupOperation,
    extrema: SimdExtrema,
) -> Result<Vec<Instruction>, String> {
    let elem_ty = element_type(ctx, result_type);
    let Some(elem_def) = type_def_of(ctx, elem_ty) else {
        return Err("simd extrema element type is undefined".to_string());
    };
    let mut reduce_ty = result_type;
    let op = match elem_def.class.opcode {
        Op::TypeFloat => match extrema {
            SimdExtrema::Min => Op::GroupNonUniformFMin,
            SimdExtrema::Max => Op::GroupNonUniformFMax,
        },
        Op::TypeInt => {
            let signed = if name.contains(".s.") {
                true
            } else if name.contains(".u.") {
                false
            } else {
                return Err(format!(
                    "{name} is an integer subgroup extrema with neither a .s. nor a .u. marker, so                      which comparison AIR wants is unstated"
                ));
            };
            reduce_ty = signed_int_type(ctx, result_type, signed)
                .ok_or_else(|| format!("{name} result type is not an integer shape"))?;
            match (extrema, signed) {
                (SimdExtrema::Min, true) => Op::GroupNonUniformSMin,
                (SimdExtrema::Min, false) => Op::GroupNonUniformUMin,
                (SimdExtrema::Max, true) => Op::GroupNonUniformSMax,
                (SimdExtrema::Max, false) => Op::GroupNonUniformUMax,
            }
        }
        _ => return Err("simd extrema element type is not numeric".to_string()),
    };
    let scope = ctx.const_uint(Scope::Subgroup as u32);
    if reduce_ty == result_type {
        let operands = group_reduce_operands(ctx, scope, operation, value);
        return Ok(vec![Instruction::new(
            op,
            Some(result_type),
            Some(result),
            operands,
        )]);
    }
    let mut out = Vec::new();
    let input = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::Bitcast,
        Some(reduce_ty),
        Some(input),
        vec![Operand::IdRef(value)],
    ));
    let reduced = ctx.module.fresh_id();
    let operands = group_reduce_operands(ctx, scope, operation, input);
    out.push(Instruction::new(
        op,
        Some(reduce_ty),
        Some(reduced),
        operands,
    ));
    out.push(Instruction::new(
        Op::Bitcast,
        Some(result_type),
        Some(result),
        vec![Operand::IdRef(reduced)],
    ));
    Ok(out)
}

fn signed_int_type(ctx: &mut Ctx, ty: Word, signed: bool) -> Option<Word> {
    let def = type_def_of(ctx, ty)?.clone();
    match def.class.opcode {
        Op::TypeInt => {
            let Some(&Operand::LiteralBit32(width)) = def.operands.first() else {
                return None;
            };
            Some(ctx.get_or_create(
                Op::TypeInt,
                None,
                vec![
                    Operand::LiteralBit32(width),
                    Operand::LiteralBit32(u32::from(signed)),
                ],
            ))
        }
        Op::TypeVector => {
            let Some(&Operand::IdRef(elem)) = def.operands.first() else {
                return None;
            };
            let Some(&Operand::LiteralBit32(lanes)) = def.operands.get(1) else {
                return None;
            };
            let elem = signed_int_type(ctx, elem, signed)?;
            Some(ctx.get_or_create(
                Op::TypeVector,
                None,
                vec![Operand::IdRef(elem), Operand::LiteralBit32(lanes)],
            ))
        }
        _ => None,
    }
}

pub(in crate::passes) fn composite_shape(ctx: &Ctx, ty: Word) -> Option<(Word, u32)> {
    let def = type_def_of(ctx, ty)?;
    match def.class.opcode {
        Op::TypeVector => {
            let elem = match def.operands.first() {
                Some(Operand::IdRef(elem)) => *elem,
                _ => return None,
            };
            let lanes = match def.operands.get(1) {
                Some(Operand::LiteralBit32(lanes)) => *lanes,
                _ => return None,
            };
            Some((elem, lanes))
        }
        Op::TypeArray => {
            let elem = match def.operands.first() {
                Some(Operand::IdRef(elem)) => *elem,
                _ => return None,
            };
            let len_id = match def.operands.get(1) {
                Some(Operand::IdRef(len_id)) => *len_id,
                _ => return None,
            };
            constant_u32(ctx, len_id).map(|lanes| (elem, lanes))
        }
        _ => None,
    }
}

pub(in crate::passes) fn constant_u32(ctx: &Ctx, id: Word) -> Option<u32> {
    ctx.new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .find(|inst| inst.class.opcode == Op::Constant && inst.result_id == Some(id))
        .and_then(|inst| match inst.operands.first() {
            Some(Operand::LiteralBit32(value)) => Some(*value),
            _ => None,
        })
}

pub(in crate::passes) fn is_f32_scalar(ctx: &Ctx, ty: Word) -> bool {
    type_def_of(ctx, ty)
        .map(|def| {
            def.class.opcode == Op::TypeFloat
                && def.operands.first() == Some(&Operand::LiteralBit32(32))
        })
        .unwrap_or(false)
}

pub(in crate::passes) fn is_f32_scalar_or_vector(ctx: &Ctx, ty: Word) -> bool {
    is_f32_scalar(ctx, ty)
        || vector_type_shape(ctx, ty).is_some_and(|(elem, _)| is_f32_scalar(ctx, elem))
}

pub(in crate::passes) fn is_u16_scalar(ctx: &Ctx, ty: Word) -> bool {
    is_uint_scalar_width(ctx, ty, 16)
}

pub(in crate::passes) fn is_uint_scalar_width(ctx: &Ctx, ty: Word, width: u32) -> bool {
    type_def_of(ctx, ty)
        .map(|def| {
            def.class.opcode == Op::TypeInt
                && def.operands.first() == Some(&Operand::LiteralBit32(width))
                && def.operands.get(1) == Some(&Operand::LiteralBit32(0))
        })
        .unwrap_or(false)
}

pub(in crate::passes) fn is_int_scalar_width(ctx: &Ctx, ty: Word, width: u32) -> bool {
    int_scalar_width(ctx, ty) == Some(width)
}

pub(in crate::passes) fn int_vector_width(ctx: &Ctx, ty: Word) -> Option<(u32, u32)> {
    let (elem, lanes) = vector_type_shape(ctx, ty)?;
    int_scalar_width(ctx, elem).map(|width| (lanes, width))
}

pub(in crate::passes) fn int_scalar_width(ctx: &Ctx, ty: Word) -> Option<u32> {
    type_def_of(ctx, ty).and_then(|def| match (def.class.opcode, def.operands.first()) {
        (Op::TypeInt, Some(Operand::LiteralBit32(width))) => Some(*width),
        _ => None,
    })
}

pub(in crate::passes) fn rotate_left_scalar(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    value: Word,
    shift: Word,
    bits: u32,
) -> Vec<Instruction> {
    let mask = ctx.const_int_of(rty, i64::from(bits - 1));
    let normalized_shift = ctx.module.fresh_id();
    let left = ctx.module.fresh_id();
    let width = ctx.const_int_of(rty, i64::from(bits));
    let inverse_unmasked = ctx.module.fresh_id();
    let inverse_shift = ctx.module.fresh_id();
    let right = ctx.module.fresh_id();
    vec![
        Instruction::new(
            Op::BitwiseAnd,
            Some(rty),
            Some(normalized_shift),
            vec![Operand::IdRef(shift), Operand::IdRef(mask)],
        ),
        Instruction::new(
            Op::ShiftLeftLogical,
            Some(rty),
            Some(left),
            vec![Operand::IdRef(value), Operand::IdRef(normalized_shift)],
        ),
        Instruction::new(
            Op::ISub,
            Some(rty),
            Some(inverse_unmasked),
            vec![Operand::IdRef(width), Operand::IdRef(normalized_shift)],
        ),
        Instruction::new(
            Op::BitwiseAnd,
            Some(rty),
            Some(inverse_shift),
            vec![Operand::IdRef(inverse_unmasked), Operand::IdRef(mask)],
        ),
        Instruction::new(
            Op::ShiftRightLogical,
            Some(rty),
            Some(right),
            vec![Operand::IdRef(value), Operand::IdRef(inverse_shift)],
        ),
        Instruction::new(
            Op::BitwiseOr,
            Some(rty),
            Some(res),
            vec![Operand::IdRef(left), Operand::IdRef(right)],
        ),
    ]
}

/// The bytes of a 16, 32 or 64-bit scalar in reverse order: exchange the halves, then the halves of each half.
pub(in crate::passes) fn byte_swap(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    value: Word,
    width: u32,
) -> Vec<Instruction> {
    let mut insts = Vec::new();
    let mut current = value;
    let mut step = width / 2;
    while step >= 8 {
        let shift = ctx.const_int_of(rty, i64::from(step));
        let mut high = ctx.module.fresh_id();
        insts.push(Instruction::new(
            Op::ShiftRightLogical,
            Some(rty),
            Some(high),
            vec![Operand::IdRef(current), Operand::IdRef(shift)],
        ));
        let mut low = current;
        if step != width / 2 {
            let mask = ctx.const_int_of(rty, (u64::MAX / ((1 << step) + 1)) as i64);
            for part in [&mut high, &mut low] {
                let masked = ctx.module.fresh_id();
                insts.push(Instruction::new(
                    Op::BitwiseAnd,
                    Some(rty),
                    Some(masked),
                    vec![Operand::IdRef(*part), Operand::IdRef(mask)],
                ));
                *part = masked;
            }
        }
        let raised = ctx.module.fresh_id();
        insts.push(Instruction::new(
            Op::ShiftLeftLogical,
            Some(rty),
            Some(raised),
            vec![Operand::IdRef(low), Operand::IdRef(shift)],
        ));
        current = if step == 8 {
            res
        } else {
            ctx.module.fresh_id()
        };
        insts.push(Instruction::new(
            Op::BitwiseOr,
            Some(rty),
            Some(current),
            vec![Operand::IdRef(raised), Operand::IdRef(high)],
        ));
        step /= 2;
    }
    insts
}

pub(in crate::passes) fn trailing_zero_steps(width: u32) -> Vec<(i64, u32)> {
    let mut steps = Vec::new();
    let mut shift = width / 2;
    while shift >= 1 {
        let mask = ((1u64 << shift) - 1) as i64;
        steps.push((mask, shift));
        shift /= 2;
    }
    steps
}

pub(in crate::passes) fn leading_zero_steps(width: u32) -> Vec<(i64, u32)> {
    let mut steps = Vec::new();
    let mut shift = width / 2;
    while shift >= 1 {
        let low = (1u64 << shift) - 1;
        let mask = (low << (width - shift)) as i64;
        steps.push((mask, shift));
        shift /= 2;
    }
    steps
}

pub(in crate::passes) fn ctz_scalar(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    arg: Word,
    width: u32,
) -> Vec<Instruction> {
    let bool_ty = ctx.ty_bool();
    let zero = ctx.const_int_of(rty, 0);
    let width_const = ctx.const_int_of(rty, i64::from(width));
    let is_zero = ctx.module.fresh_id();
    let mut out = vec![Instruction::new(
        Op::IEqual,
        Some(bool_ty),
        Some(is_zero),
        vec![Operand::IdRef(arg), Operand::IdRef(zero)],
    )];

    let mut y = arg;
    let mut count = zero;
    for (mask, shift) in trailing_zero_steps(width) {
        let mask = ctx.const_int_of(rty, mask);
        let shift = ctx.const_int_of(rty, i64::from(shift));
        let masked = ctx.module.fresh_id();
        let take = ctx.module.fresh_id();
        let shifted = ctx.module.fresh_id();
        let add = ctx.module.fresh_id();
        let next_count = ctx.module.fresh_id();
        let next_y = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(rty),
            Some(masked),
            vec![Operand::IdRef(y), Operand::IdRef(mask)],
        ));
        out.push(Instruction::new(
            Op::IEqual,
            Some(bool_ty),
            Some(take),
            vec![Operand::IdRef(masked), Operand::IdRef(zero)],
        ));
        out.push(Instruction::new(
            Op::ShiftRightLogical,
            Some(rty),
            Some(shifted),
            vec![Operand::IdRef(y), Operand::IdRef(shift)],
        ));
        out.push(Instruction::new(
            Op::Select,
            Some(rty),
            Some(add),
            vec![
                Operand::IdRef(take),
                Operand::IdRef(shift),
                Operand::IdRef(zero),
            ],
        ));
        out.push(Instruction::new(
            Op::IAdd,
            Some(rty),
            Some(next_count),
            vec![Operand::IdRef(count), Operand::IdRef(add)],
        ));
        out.push(Instruction::new(
            Op::Select,
            Some(rty),
            Some(next_y),
            vec![
                Operand::IdRef(take),
                Operand::IdRef(shifted),
                Operand::IdRef(y),
            ],
        ));
        count = next_count;
        y = next_y;
    }
    out.push(Instruction::new(
        Op::Select,
        Some(rty),
        Some(res),
        vec![
            Operand::IdRef(is_zero),
            Operand::IdRef(width_const),
            Operand::IdRef(count),
        ],
    ));
    out
}

pub(in crate::passes) fn clz_scalar(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    arg: Word,
    width: u32,
) -> Vec<Instruction> {
    let bool_ty = ctx.ty_bool();
    let zero = ctx.const_int_of(rty, 0);
    let width_const = ctx.const_int_of(rty, i64::from(width));
    let is_zero = ctx.module.fresh_id();
    let mut out = vec![Instruction::new(
        Op::IEqual,
        Some(bool_ty),
        Some(is_zero),
        vec![Operand::IdRef(arg), Operand::IdRef(zero)],
    )];

    let mut y = arg;
    let mut count = zero;
    for (mask, shift) in leading_zero_steps(width) {
        let mask = ctx.const_int_of(rty, mask);
        let shift = ctx.const_int_of(rty, i64::from(shift));
        let masked = ctx.module.fresh_id();
        let take = ctx.module.fresh_id();
        let shifted = ctx.module.fresh_id();
        let add = ctx.module.fresh_id();
        let next_count = ctx.module.fresh_id();
        let next_y = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(rty),
            Some(masked),
            vec![Operand::IdRef(y), Operand::IdRef(mask)],
        ));
        out.push(Instruction::new(
            Op::IEqual,
            Some(bool_ty),
            Some(take),
            vec![Operand::IdRef(masked), Operand::IdRef(zero)],
        ));
        out.push(Instruction::new(
            Op::ShiftLeftLogical,
            Some(rty),
            Some(shifted),
            vec![Operand::IdRef(y), Operand::IdRef(shift)],
        ));
        out.push(Instruction::new(
            Op::Select,
            Some(rty),
            Some(add),
            vec![
                Operand::IdRef(take),
                Operand::IdRef(shift),
                Operand::IdRef(zero),
            ],
        ));
        out.push(Instruction::new(
            Op::IAdd,
            Some(rty),
            Some(next_count),
            vec![Operand::IdRef(count), Operand::IdRef(add)],
        ));
        out.push(Instruction::new(
            Op::Select,
            Some(rty),
            Some(next_y),
            vec![
                Operand::IdRef(take),
                Operand::IdRef(shifted),
                Operand::IdRef(y),
            ],
        ));
        count = next_count;
        y = next_y;
    }
    out.push(Instruction::new(
        Op::Select,
        Some(rty),
        Some(res),
        vec![
            Operand::IdRef(is_zero),
            Operand::IdRef(width_const),
            Operand::IdRef(count),
        ],
    ));
    out
}

pub(in crate::passes) fn popcount_i64_as_u32_halves(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    arg: Word,
) -> Vec<Instruction> {
    let uint = ctx.ty_uint();
    let shift = ctx.const_uint(32);
    let low = ctx.module.fresh_id();
    let shifted = ctx.module.fresh_id();
    let high = ctx.module.fresh_id();
    let low_count = ctx.module.fresh_id();
    let high_count = ctx.module.fresh_id();
    let count = ctx.module.fresh_id();
    vec![
        Instruction::new(
            Op::UConvert,
            Some(uint),
            Some(low),
            vec![Operand::IdRef(arg)],
        ),
        Instruction::new(
            Op::ShiftRightLogical,
            Some(rty),
            Some(shifted),
            vec![Operand::IdRef(arg), Operand::IdRef(shift)],
        ),
        Instruction::new(
            Op::UConvert,
            Some(uint),
            Some(high),
            vec![Operand::IdRef(shifted)],
        ),
        Instruction::new(
            Op::BitCount,
            Some(uint),
            Some(low_count),
            vec![Operand::IdRef(low)],
        ),
        Instruction::new(
            Op::BitCount,
            Some(uint),
            Some(high_count),
            vec![Operand::IdRef(high)],
        ),
        Instruction::new(
            Op::IAdd,
            Some(uint),
            Some(count),
            vec![Operand::IdRef(low_count), Operand::IdRef(high_count)],
        ),
        Instruction::new(
            Op::UConvert,
            Some(rty),
            Some(res),
            vec![Operand::IdRef(count)],
        ),
    ]
}

pub(in crate::passes) fn popcount_i64_vector_as_u32_halves(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    arg: Word,
    lanes: u32,
) -> Vec<Instruction> {
    let uint_vec = ctx.ty_vec_uint(lanes);
    let shift_scalar = ctx.const_uint(32);
    let shift = splat(ctx, uint_vec, shift_scalar, lanes);
    let low = ctx.module.fresh_id();
    let shifted = ctx.module.fresh_id();
    let high = ctx.module.fresh_id();
    let low_count = ctx.module.fresh_id();
    let high_count = ctx.module.fresh_id();
    let count = ctx.module.fresh_id();
    vec![
        Instruction::new(
            Op::UConvert,
            Some(uint_vec),
            Some(low),
            vec![Operand::IdRef(arg)],
        ),
        Instruction::new(
            Op::ShiftRightLogical,
            Some(rty),
            Some(shifted),
            vec![Operand::IdRef(arg), Operand::IdRef(shift)],
        ),
        Instruction::new(
            Op::UConvert,
            Some(uint_vec),
            Some(high),
            vec![Operand::IdRef(shifted)],
        ),
        Instruction::new(
            Op::BitCount,
            Some(uint_vec),
            Some(low_count),
            vec![Operand::IdRef(low)],
        ),
        Instruction::new(
            Op::BitCount,
            Some(uint_vec),
            Some(high_count),
            vec![Operand::IdRef(high)],
        ),
        Instruction::new(
            Op::IAdd,
            Some(uint_vec),
            Some(count),
            vec![Operand::IdRef(low_count), Operand::IdRef(high_count)],
        ),
        Instruction::new(
            Op::UConvert,
            Some(rty),
            Some(res),
            vec![Operand::IdRef(count)],
        ),
    ]
}

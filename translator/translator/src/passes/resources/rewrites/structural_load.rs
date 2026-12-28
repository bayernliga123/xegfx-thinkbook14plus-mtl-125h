use super::*;

pub(in crate::passes) fn combined_value_defs(
    ctx: &Ctx,
    entry_idx: usize,
) -> HashMap<Word, Instruction> {
    let mut value_defs = HashMap::default();
    for inst in ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
    {
        if let Some(id) = inst.result_id {
            value_defs.insert(id, inst.clone());
        }
    }
    for param in &ctx.module.functions[entry_idx].parameters {
        if let Some(id) = param.result_id {
            value_defs.insert(id, param.clone());
        }
    }
    for block in &ctx.module.functions[entry_idx].blocks {
        for inst in &block.instructions {
            if let Some(id) = inst.result_id {
                value_defs.insert(id, inst.clone());
            }
        }
    }
    value_defs
}

pub(in crate::passes) fn rewritten_pointer_constant_operands(
    ctx: &mut Ctx,
    value_types: &mut HashMap<Word, Word>,
    value_defs: &mut HashMap<Word, Instruction>,
    op: Op,
    operands: &[Operand],
    new_ty: Word,
) -> Vec<(usize, Word)> {
    operands
        .iter()
        .enumerate()
        .filter_map(|(operand_idx, operand)| {
            if op == Op::Select && operand_idx == 0 {
                return None;
            }
            if op == Op::Phi && operand_idx % 2 == 1 {
                return None;
            }
            let Operand::IdRef(id) = operand else {
                return None;
            };
            let old_ty = value_types.get(id).copied()?;
            if old_ty == new_ty {
                return None;
            }
            let def = value_defs.get(id)?;
            if !matches!(def.class.opcode, Op::ConstantNull | Op::Undef) {
                return None;
            }
            let replacement = ctx.module.fresh_id();
            let replacement_inst =
                Instruction::new(def.class.opcode, Some(new_ty), Some(replacement), vec![]);
            ctx.new_globals.push(replacement_inst.clone());
            value_types.insert(replacement, new_ty);
            value_defs.insert(replacement, replacement_inst);
            Some((operand_idx, replacement))
        })
        .collect()
}

pub(in crate::passes) fn pointer_leaf_use_types(
    ctx: &Ctx,
    entry_idx: usize,
    value_types: &HashMap<Word, Word>,
) -> HashMap<Word, Option<Word>> {
    let mut desired = HashMap::default();
    for block in &ctx.module.functions[entry_idx].blocks {
        for inst in &block.instructions {
            match inst.class.opcode {
                Op::Load => {
                    if let (Some(Operand::IdRef(ptr)), Some(result_ty)) =
                        (inst.operands.first(), inst.result_type)
                    {
                        record_pointer_leaf_use(&mut desired, *ptr, result_ty);
                    }
                }
                Op::Store => {
                    if let (Some(Operand::IdRef(ptr)), Some(Operand::IdRef(value))) =
                        (inst.operands.first(), inst.operands.get(1))
                    {
                        if let Some(value_ty) = value_types.get(value).copied() {
                            record_pointer_leaf_use(&mut desired, *ptr, value_ty);
                        }
                    }
                }
                op if atomic_i32_value_operands(op).is_some() => {
                    if let Some(Operand::IdRef(ptr)) = inst.operands.first() {
                        if op == Op::AtomicStore {
                            if let Some(Operand::IdRef(value)) = inst.operands.get(3) {
                                if let Some(value_ty) = value_types.get(value).copied() {
                                    record_pointer_leaf_use(&mut desired, *ptr, value_ty);
                                }
                            }
                        } else if let Some(result_ty) = inst.result_type {
                            record_pointer_leaf_use(&mut desired, *ptr, result_ty);
                        }
                    }
                }
                _ => {}
            }
        }
    }
    desired
}

pub(in crate::passes) fn record_pointer_leaf_use(
    desired: &mut HashMap<Word, Option<Word>>,
    ptr: Word,
    pointee: Word,
) {
    desired
        .entry(ptr)
        .and_modify(|existing| {
            if *existing != Some(pointee) {
                *existing = None;
            }
        })
        .or_insert(Some(pointee));
}

pub(in crate::passes) fn rewrite_structural_result_types(
    ctx: &mut Ctx,
    entry_idx: usize,
    defs: &HashMap<Word, Instruction>,
) {
    let types = combined_type_defs(ctx, defs);
    let mut value_types = combined_value_types(ctx, entry_idx);
    let n_blocks = ctx.module.functions[entry_idx].blocks.len();
    for bi in 0..n_blocks {
        let n_inst = ctx.module.functions[entry_idx].blocks[bi]
            .instructions
            .len();
        for ii in 0..n_inst {
            let replacement = {
                let inst = &ctx.module.functions[entry_idx].blocks[bi].instructions[ii];
                structural_result_replacement(ctx, &types, &value_types, inst)
            };
            if let Some(replacement) = replacement {
                let inst = &mut ctx.module.functions[entry_idx].blocks[bi].instructions[ii];
                inst.result_type = Some(replacement);
                if let Some(id) = inst.result_id {
                    value_types.insert(id, replacement);
                }
            }
        }
    }
}

pub(in crate::passes) fn structural_result_replacement(
    ctx: &Ctx,
    types: &HashMap<Word, Instruction>,
    value_types: &HashMap<Word, Word>,
    inst: &Instruction,
) -> Option<Word> {
    let result_ty = inst.result_type?;
    let replacement = match inst.class.opcode {
        Op::Load => {
            let ptr = inst.operands.first().and_then(|operand| match operand {
                Operand::IdRef(ptr) => Some(*ptr),
                _ => None,
            })?;
            let ptr_ty = value_types.get(&ptr).copied()?;
            pointer_pointee_including_new(ctx, types, ptr_ty)?
        }
        Op::CompositeExtract => {
            let Operand::IdRef(composite) = inst.operands.first()? else {
                return None;
            };
            let mut selected = value_types.get(composite).copied()?;
            for index in inst.operands.iter().skip(1) {
                let Operand::LiteralBit32(index) = index else {
                    return None;
                };
                let definition = type_def_including_new(ctx, types, selected)?;
                selected = match definition.class.opcode {
                    Op::TypeStruct => match definition.operands.get(*index as usize)? {
                        Operand::IdRef(member) => *member,
                        _ => return None,
                    },
                    Op::TypeArray | Op::TypeVector | Op::TypeMatrix => {
                        match definition.operands.first()? {
                            Operand::IdRef(element) => *element,
                            _ => return None,
                        }
                    }
                    _ => return None,
                };
            }
            selected
        }
        _ => return None,
    };
    (result_ty != replacement && types_structurally_match(ctx, types, result_ty, replacement))
        .then_some(replacement)
}

pub(in crate::passes) fn pointer_pointee_including_new(
    ctx: &Ctx,
    defs: &HashMap<Word, Instruction>,
    ptr_ty: Word,
) -> Option<Word> {
    ptr_pointee(defs, ptr_ty).or_else(|| {
        ctx.new_globals.iter().find_map(|g| {
            if g.result_id == Some(ptr_ty) && g.class.opcode == Op::TypePointer {
                if let Operand::IdRef(p) = g.operands[1] {
                    return Some(p);
                }
            }
            None
        })
    })
}

pub(in crate::passes) fn canonical_rooted_access_pointee(
    ctx: &Ctx,
    defs: &HashMap<Word, Instruction>,
    value_types: &HashMap<Word, Word>,
    roots: &HashSet<Word>,
    op: Op,
    base: Option<Word>,
    old_pointee: Word,
) -> Word {
    if !matches!(
        op,
        Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain
    ) {
        return old_pointee;
    }
    let Some(base) = base.filter(|base| roots.contains(base)) else {
        return old_pointee;
    };
    let Some(base_ty) = value_types.get(&base).copied() else {
        return old_pointee;
    };
    let Some(base_pointee) = pointer_pointee_including_new(ctx, defs, base_ty) else {
        return old_pointee;
    };
    if types_structurally_match(ctx, defs, base_pointee, old_pointee) {
        base_pointee
    } else {
        old_pointee
    }
}

pub(in crate::passes) fn types_structurally_match(
    ctx: &Ctx,
    defs: &HashMap<Word, Instruction>,
    a: Word,
    b: Word,
) -> bool {
    fn inner(
        ctx: &Ctx,
        defs: &HashMap<Word, Instruction>,
        a: Word,
        b: Word,
        seen: &mut HashSet<(Word, Word)>,
    ) -> bool {
        if a == b {
            return true;
        }
        if !seen.insert((a, b)) {
            return true;
        }
        let Some(a_def) = type_def_including_new(ctx, defs, a) else {
            return false;
        };
        let Some(b_def) = type_def_including_new(ctx, defs, b) else {
            return false;
        };
        if a_def.class.opcode != b_def.class.opcode {
            return false;
        }
        match a_def.class.opcode {
            Op::TypeStruct => {
                a_def.operands.len() == b_def.operands.len()
                    && a_def
                        .operands
                        .iter()
                        .zip(&b_def.operands)
                        .all(|(a_op, b_op)| {
                            let (Operand::IdRef(a_member), Operand::IdRef(b_member)) = (a_op, b_op)
                            else {
                                return a_op == b_op;
                            };
                            inner(ctx, defs, *a_member, *b_member, seen)
                        })
            }
            Op::TypeArray | Op::TypeRuntimeArray | Op::TypeVector | Op::TypeMatrix => {
                if a_def.operands.len() != b_def.operands.len() {
                    return false;
                }
                let Some((a_first, a_rest)) = a_def.operands.split_first() else {
                    return true;
                };
                let Some((b_first, b_rest)) = b_def.operands.split_first() else {
                    return false;
                };
                let (Operand::IdRef(a_elem), Operand::IdRef(b_elem)) = (a_first, b_first) else {
                    return a_def.operands == b_def.operands;
                };
                inner(ctx, defs, *a_elem, *b_elem, seen) && a_rest == b_rest
            }
            Op::TypePointer => {
                if a_def.operands.len() != 2 || b_def.operands.len() != 2 {
                    return false;
                }
                if a_def.operands[0] != b_def.operands[0] {
                    return false;
                }
                let (Operand::IdRef(a_pointee), Operand::IdRef(b_pointee)) =
                    (&a_def.operands[1], &b_def.operands[1])
                else {
                    return false;
                };
                inner(ctx, defs, *a_pointee, *b_pointee, seen)
            }
            _ => a_def.operands == b_def.operands,
        }
    }

    inner(ctx, defs, a, b, &mut HashSet::default())
}

pub(in crate::passes) fn type_def_including_new(
    ctx: &Ctx,
    defs: &HashMap<Word, Instruction>,
    ty: Word,
) -> Option<Instruction> {
    defs.get(&ty).cloned().or_else(|| {
        ctx.new_globals
            .iter()
            .find(|g| g.result_id == Some(ty))
            .cloned()
    })
}

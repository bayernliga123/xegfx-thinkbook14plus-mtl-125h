//! `OpCopyMemory` between two pointee types that are the same aggregate laid out differently becomes load + `OpCopyLogical`
//! + store. Loads and stores also cross this boundary when only the memory type was cloned.
//!
//! A storage-buffer struct carries explicit layout decorations and so is a different SPIR-V type from the function-local
//! struct of the same shape, and `OpCopyMemory` requires one pointee type on both sides. Element-wise copies of a buffer
//! struct into a local (Blender's Eevee compute shaders: a light or shadow record copied out of a buffer array) emitted it
//! anyway and the module was refused. SPIR-V 1.4 added `OpCopyLogical` for exactly this: types whose members match one for
//! one, ignoring decorations. A pair that does not match logically is left alone and still refused by the module check.

use crate::spirv_module::{Instruction, Module, Operand};
use spirv::{Op, Word};
use std::collections::HashMap;

fn logical_match(defs: &crate::idmap::Defs, a: Word, b: Word, depth: u32) -> bool {
    if a == b {
        return true;
    }
    if depth > 32 {
        return false;
    }
    let (Some(da), Some(db)) = (defs.get(&a), defs.get(&b)) else { return false };
    if da.class.opcode != db.class.opcode {
        return false;
    }
    match da.class.opcode {
        Op::TypeStruct => {
            da.operands.len() == db.operands.len()
                && da.operands.iter().zip(&db.operands).all(|(x, y)| match (x, y) {
                    (Operand::IdRef(x), Operand::IdRef(y)) => logical_match(defs, *x, *y, depth + 1),
                    _ => false,
                })
        }
        Op::TypeArray => match (da.operands.as_slice(), db.operands.as_slice()) {
            ([Operand::IdRef(ea), Operand::IdRef(la)], [Operand::IdRef(eb), Operand::IdRef(lb)]) => {
                let len = |id: &Word| defs.get(id).map(|d| (d.class.opcode, d.operands.clone()));
                len(la).is_some() && len(la) == len(lb) && logical_match(defs, *ea, *eb, depth + 1)
            }
            _ => false,
        },
        // scalars, vectors and matrices: the same declaration under two ids
        Op::TypeInt | Op::TypeFloat | Op::TypeBool | Op::TypeVector | Op::TypeMatrix => da.operands == db.operands,
        _ => false,
    }
}

fn members(defs: &crate::idmap::Defs, ty: Word) -> Option<Vec<Word>> {
    use Operand::{IdRef, LiteralBit32};
    let d = defs.get(&ty)?;
    let (elem, n) = match (d.class.opcode, d.operands.as_slice()) {
        (Op::TypeStruct, fields) => return fields.iter().map(|f| match f {
            IdRef(t) => Some(*t),
            _ => None,
        }).collect(),
        (Op::TypeArray, [IdRef(t), IdRef(len)]) => {
            let len = defs.get(len)?;
            let (Op::Constant, [LiteralBit32(n)]) = (len.class.opcode, len.operands.as_slice()) else { return None };
            (*t, *n)
        }
        (Op::TypeMatrix | Op::TypeVector, [IdRef(t), LiteralBit32(n)]) => (*t, *n),
        _ => return None,
    };
    // CompositeConstruct must fit in one instruction.
    (n <= u16::MAX as u32 - 3).then(|| vec![elem; n as usize])
}

fn convert(
    m: &mut Module, defs: &crate::idmap::Defs, out: &mut Vec<Instruction>,
    src: Word, dst: Word, value: Word, result: Word, depth: u32,
) -> Option<()> {
    use Operand::{IdRef, LiteralBit32};
    if depth > 32 {
        return None;
    }
    let a = defs.get(&src)?;
    let b = defs.get(&dst)?;
    let uint = |d: &Instruction| d.class.opcode == Op::TypeInt
        && matches!(d.operands.as_slice(), [LiteralBit32(8 | 16 | 32), LiteralBit32(0)]);
    let mut constant = |ty, n| {
        let id = m.fresh_id();
        m.types_global_values.push(Instruction::new(Op::Constant, Some(ty), Some(id), vec![LiteralBit32(n)]));
        IdRef(id)
    };
    let (op, operands) = if logical_match(defs, src, dst, depth) {
        (Op::CopyLogical, vec![IdRef(value)])
    } else if a.class.opcode == Op::TypeBool && uint(b) {
        (Op::Select, vec![IdRef(value), constant(dst, 1), constant(dst, 0)])
    } else if uint(a) && b.class.opcode == Op::TypeBool {
        (Op::INotEqual, vec![IdRef(value), constant(src, 0)])
    } else {
        let from = members(defs, src)?;
        let to = members(defs, dst)?;
        if from.len() != to.len() {
            return None;
        }
        let mut fields = Vec::with_capacity(from.len());
        for (i, (s, t)) in from.into_iter().zip(to).enumerate() {
            let mut field = m.fresh_id();
            out.push(Instruction::new(Op::CompositeExtract, Some(s), Some(field),
                vec![IdRef(value), LiteralBit32(i as u32)]));
            if s != t {
                let next = m.fresh_id();
                convert(m, defs, out, s, t, field, next, depth + 1)?;
                field = next;
            }
            fields.push(IdRef(field));
        }
        (Op::CompositeConstruct, fields)
    };
    out.push(Instruction::new(op, Some(dst), Some(result), operands));
    Some(())
}

pub(super) fn split_mismatched_copy_memory(module: &mut Module) -> bool {
    let defs: crate::idmap::Defs = module
        .types_global_values
        .iter()
        .filter_map(|i| i.result_id.map(|id| (id, i.clone())))
        .collect();
    let mut value_type: HashMap<Word, Word> = HashMap::new();
    for inst in module.types_global_values.iter().chain(module.functions.iter().flat_map(|f| f.all_inst_iter())) {
        if let (Some(id), Some(ty)) = (inst.result_id, inst.result_type) {
            value_type.insert(id, ty);
        }
    }
    let pointee = |ptr: Word| -> Option<Word> {
        let d = defs.get(value_type.get(&ptr)?)?;
        match (d.class.opcode, d.operands.get(1)) {
            (Op::TypePointer, Some(Operand::IdRef(p))) => Some(*p),
            _ => None,
        }
    };
    let mut sites = Vec::new();
    for (fi, f) in module.functions.iter().enumerate() {
        for (bi, b) in f.blocks.iter().enumerate() {
            for (ii, inst) in b.instructions.iter().enumerate() {
                let Some(Operand::IdRef(ptr)) = inst.operands.first() else { continue };
                let other = || match inst.operands.get(1) {
                    Some(Operand::IdRef(id)) => Some(*id),
                    _ => None,
                };
                let Some(mem) = pointee(*ptr) else { continue };
                let ty = match inst.class.opcode {
                    Op::Load => inst.result_type,
                    Op::Store => other().and_then(|id| value_type.get(&id).copied()),
                    Op::CopyMemory if inst.operands.len() == 2 => other().and_then(pointee),
                    _ => continue,
                };
                let Some(ty) = ty else { continue };
                if mem != ty && defs.get(&mem).is_some_and(|d| matches!(
                    d.class.opcode, Op::TypeStruct | Op::TypeArray | Op::TypeMatrix | Op::TypeVector
                )) {
                    sites.push((fi, bi, ii, mem, ty));
                }
            }
        }
    }
    let mut changed = false;
    for (fi, bi, ii, mem, ty) in sites.into_iter().rev() {
        let mut inst = module.functions[fi].blocks[bi].instructions[ii].clone();
        let mut out = Vec::new();
        let globals = module.types_global_values.len();
        let converted = module.fresh_id();
        if inst.class.opcode == Op::Load {
            let Some(id) = inst.result_id.replace(converted) else { continue };
            inst.result_type = Some(mem);
            out.push(inst);
            if convert(module, &defs, &mut out, mem, ty, converted, id, 0).is_none() {
                module.types_global_values.truncate(globals);
                continue;
            }
        } else {
            let Operand::IdRef(mut value) = inst.operands[1] else { continue };
            if inst.class.opcode == Op::CopyMemory {
                let loaded = module.fresh_id();
                out.push(Instruction::new(Op::Load, Some(ty), Some(loaded), vec![Operand::IdRef(value)]));
                value = loaded;
                inst = Instruction::new(Op::Store, None, None, inst.operands);
            }
            if convert(module, &defs, &mut out, ty, mem, value, converted, 0).is_none() {
                module.types_global_values.truncate(globals);
                continue;
            }
            inst.operands[1] = Operand::IdRef(converted);
            out.push(inst);
        }
        module.functions[fi].blocks[bi].instructions.splice(ii..ii + 1, out);
        changed = true;
    }
    changed
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spirv_module::{Block, Function, ModuleHeader};
    use spirv::StorageClass;

    fn ins(op: Op, ty: Option<Word>, id: Option<Word>, ops: Vec<Operand>) -> Instruction {
        Instruction::new(op, ty, id, ops)
    }

    // %1 uint, %2 struct{uint} (buffer), %3 struct{uint} (local), %4 ptr SB %2, %5 ptr Function %3, %6/%7 vars,
    // %8 struct{uint, uint} (a different shape), %9 ptr Function %8, %10 var
    fn module() -> Module {
        let mut m = Module::default();
        m.header = Some(ModuleHeader::new(30));
        m.types_global_values = vec![
            ins(Op::TypeInt, None, Some(1), vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)]),
            ins(Op::TypeStruct, None, Some(2), vec![Operand::IdRef(1)]),
            ins(Op::TypeStruct, None, Some(3), vec![Operand::IdRef(1)]),
            ins(Op::TypePointer, None, Some(4), vec![Operand::StorageClass(StorageClass::StorageBuffer), Operand::IdRef(2)]),
            ins(Op::TypePointer, None, Some(5), vec![Operand::StorageClass(StorageClass::Function), Operand::IdRef(3)]),
            ins(Op::Variable, Some(4), Some(6), vec![Operand::StorageClass(StorageClass::StorageBuffer)]),
            ins(Op::TypeStruct, None, Some(8), vec![Operand::IdRef(1), Operand::IdRef(1)]),
            ins(Op::TypePointer, None, Some(9), vec![Operand::StorageClass(StorageClass::Function), Operand::IdRef(8)]),
        ];
        let mut b = Block::new();
        b.instructions = vec![
            ins(Op::Variable, Some(5), Some(7), vec![Operand::StorageClass(StorageClass::Function)]),
            ins(Op::Variable, Some(9), Some(10), vec![Operand::StorageClass(StorageClass::Function)]),
            ins(Op::CopyMemory, None, None, vec![Operand::IdRef(7), Operand::IdRef(6)]),
            ins(Op::CopyMemory, None, None, vec![Operand::IdRef(10), Operand::IdRef(6)]),
        ];
        let mut f = Function::new();
        f.blocks = vec![b];
        m.functions = vec![f];
        m
    }

    #[test]
    fn a_buffer_struct_copied_to_a_local_struct_of_the_same_shape_becomes_copy_logical() {
        let mut m = module();
        assert!(split_mismatched_copy_memory(&mut m));
        let ops: Vec<Op> = m.functions[0].blocks[0].instructions.iter().map(|i| i.class.opcode).collect();
        assert_eq!(ops, vec![Op::Variable, Op::Variable, Op::Load, Op::CopyLogical, Op::Store, Op::CopyMemory],
                   "the matching copy is split; the copy into a two-member struct is left for the module check to refuse");
    }

    #[test]
    fn a_copy_between_the_same_type_is_left_alone() {
        let mut m = module();
        m.functions[0].blocks[0].instructions.truncate(2);
        m.functions[0].blocks[0].instructions.push(ins(Op::CopyMemory, None, None, vec![Operand::IdRef(7), Operand::IdRef(7)]));
        assert!(!split_mismatched_copy_memory(&mut m));
    }
}

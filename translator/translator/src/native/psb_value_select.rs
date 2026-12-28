use crate::fxhash::{HashMap, HashSet};
use super::cfg::{graph::spirv_block_successors_by_label, EmittedDominators};
use crate::spirv_module::Instruction;
use crate::spirv_module::Module;
use crate::spirv_module::Operand;
use spirv::{Decoration, Op, StorageClass, Word};

const MAX_VALUE_STORE_REPLAY_NODES: usize = 4096;

fn trace_root(
    id: Word,
    value_def: &HashMap<Word, Instruction>,
    var_storage: &HashMap<Word, StorageClass>,
) -> Option<Word> {
    if var_storage.contains_key(&id) {
        return Some(id);
    }
    let def = value_def.get(&id)?;
    match def.class.opcode {
        Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject => {
            let Operand::IdRef(base) = def.operands.first()? else {
                return None;
            };
            trace_root(*base, value_def, var_storage)
        }
        _ => None,
    }
}

struct Discovery {
    type_defs: HashMap<Word, Instruction>,
    var_storage: HashMap<Word, StorageClass>,
    value_def: HashMap<Word, Instruction>,
    value_type: HashMap<Word, Word>,
    closure: HashSet<Word>,
}

fn discover_value_select(module: &Module) -> Option<Discovery> {
    let type_defs: HashMap<Word, Instruction> = module
        .types_global_values
        .iter()
        .filter_map(|i| i.result_id.map(|id| (id, i.clone())))
        .collect();
    let var_storage: HashMap<Word, StorageClass> = module
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::Variable)
        .filter_map(|i| {
            let id = i.result_id?;
            match i.operands.first()? {
                Operand::StorageClass(s) => Some((id, *s)),
                _ => None,
            }
        })
        .collect();

    let ptr_info = |ty: Word| -> Option<(StorageClass, Word)> {
        let inst = type_defs.get(&ty)?;
        if inst.class.opcode != Op::TypePointer {
            return None;
        }
        match (inst.operands.first()?, inst.operands.get(1)?) {
            (Operand::StorageClass(s), Operand::IdRef(pointee)) => Some((*s, *pointee)),
            _ => None,
        }
    };
    let is_buffer_var =
        |id: Word| -> bool { var_storage.get(&id) == Some(&StorageClass::StorageBuffer) };

    let mut value_def: HashMap<Word, Instruction> = HashMap::default();
    let mut value_type: HashMap<Word, Word> = HashMap::default();
    for function in &module.functions {
        for block in &function.blocks {
            for inst in &block.instructions {
                if let Some(rid) = inst.result_id {
                    if let Some(rty) = inst.result_type {
                        if ptr_info(rty)
                            .is_some_and(|(storage, _)| storage == StorageClass::StorageBuffer)
                        {
                            value_type.insert(rid, rty);
                            value_def.insert(rid, inst.clone());
                        }
                    }
                }
            }
        }
    }

    let is_sb_pointer = |id: Word| -> bool {
        value_type
            .get(&id)
            .and_then(|t| ptr_info(*t))
            .map(|(sc, _)| sc == StorageClass::StorageBuffer)
            .unwrap_or(false)
    };

    let pointer_operands = |inst: &Instruction| -> Vec<Word> {
        match inst.class.opcode {
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain => inst
                .operands
                .first()
                .and_then(|o| match o {
                    Operand::IdRef(b) => Some(*b),
                    _ => None,
                })
                .into_iter()
                .collect(),
            Op::Select => inst.operands[1..]
                .iter()
                .filter_map(|o| match o {
                    Operand::IdRef(b) => Some(*b),
                    _ => None,
                })
                .filter(|id| is_sb_pointer(*id) || is_buffer_var(*id))
                .collect(),
            Op::Phi => inst
                .operands
                .chunks(2)
                .filter_map(|c| match c.first() {
                    Some(Operand::IdRef(v)) => Some(*v),
                    _ => None,
                })
                .filter(|id| is_sb_pointer(*id) || is_buffer_var(*id))
                .collect(),
            Op::CopyObject => inst
                .operands
                .first()
                .and_then(|o| match o {
                    Operand::IdRef(b) => Some(*b),
                    _ => None,
                })
                .filter(|id| is_sb_pointer(*id) || is_buffer_var(*id))
                .into_iter()
                .collect(),
            _ => Vec::new(),
        }
    };

    let mut cross_binding_merges: Vec<Word> = Vec::new();
    for (id, def) in &value_def {
        if !matches!(def.class.opcode, Op::Select | Op::Phi) {
            continue;
        }
        if !is_sb_pointer(*id) {
            continue;
        }
        let roots: HashSet<Word> = pointer_operands(def)
            .iter()
            .filter_map(|p| trace_root(*p, &value_def, &var_storage))
            .collect();
        if roots.len() >= 2 {
            cross_binding_merges.push(*id);
        }
    }
    if cross_binding_merges.is_empty() {
        return None;
    }

    let mut children: HashMap<Word, Vec<Word>> = HashMap::default();
    let mut parents: HashMap<Word, Vec<Word>> = HashMap::default();
    for (id, def) in &value_def {
        if !is_sb_pointer(*id) {
            continue;
        }
        for p in pointer_operands(def) {
            if is_sb_pointer(p) {
                children.entry(*id).or_default().push(p);
                parents.entry(p).or_default().push(*id);
            }
        }
    }
    let mut closure: HashSet<Word> = HashSet::default();
    let mut stack: Vec<Word> = cross_binding_merges.clone();
    while let Some(v) = stack.pop() {
        if !closure.insert(v) {
            continue;
        }
        for n in children.get(&v).into_iter().flatten() {
            stack.push(*n);
        }
        for n in parents.get(&v).into_iter().flatten() {
            stack.push(*n);
        }
    }

    for &v in &closure {
        let def = value_def.get(&v)?;
        match def.class.opcode {
            Op::Select | Op::Phi => {}
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject => {
                let base = match def.operands.first() {
                    Some(Operand::IdRef(b)) => *b,
                    _ => return None,
                };
                let base_in_closure = closure.contains(&base);
                let leaf_root = trace_root(v, &value_def, &var_storage);
                if !base_in_closure && leaf_root.is_none() {
                    return None;
                }
            }
            _ => return None,
        }
    }

    for function in &module.functions {
        for block in &function.blocks {
            for inst in &block.instructions {
                let in_closure_def = inst
                    .result_id
                    .map(|r| closure.contains(&r))
                    .unwrap_or(false);
                if in_closure_def {
                    continue;
                }
                match inst.class.opcode {
                    Op::Load => {
                        if let Some(Operand::IdRef(pointer)) = inst.operands.first() {
                            if closure.contains(pointer) {
                                let pointee = value_type
                                    .get(pointer)
                                    .and_then(|pointer_type| ptr_info(*pointer_type))
                                    .map(|(_, pointee)| pointee)?;
                                if inst.result_type != Some(pointee) {
                                    return None;
                                }
                            }
                        }
                        continue;
                    }
                    Op::Store
                        if matches!(inst.operands.first(), Some(Operand::IdRef(id)) if closure.contains(id))
                            && !inst
                                .operands
                                .iter()
                                .skip(1)
                                .any(|op| matches!(op, Operand::IdRef(id) if closure.contains(id)))
                        => {
                            continue;
                        }
                    _ => {}
                }
                for op in &inst.operands {
                    if let Operand::IdRef(id) = op {
                        if closure.contains(id) {
                            return None;
                        }
                    }
                }
            }
        }
    }
    for inst in &module.annotations {
        let _ = inst;
    }

    // A branch-local chain can be rebuilt from its global at the load.
    for (&id, &storage) in &var_storage {
        if storage == StorageClass::StorageBuffer {
            value_type.insert(id, type_defs[&id].result_type?);
        }
    }
    Some(Discovery {
        type_defs,
        var_storage,
        value_def,
        value_type,
        closure,
    })
}

fn rewrite_scalar_ptr_byte_loads(module: &mut Module) -> bool {
    let mut type_defs: HashMap<Word, Instruction> = HashMap::default();
    let mut value_type: HashMap<Word, Word> = HashMap::default();
    let mut const_by_ty_value: HashMap<(Word, u64), Word> = HashMap::default();
    for inst in &module.types_global_values {
        if let Some(result) = inst.result_id {
            type_defs.insert(result, inst.clone());
            if let Some(ty) = inst.result_type {
                value_type.insert(result, ty);
            }
            if inst.class.opcode == Op::Constant {
                if let Some(ty) = inst.result_type {
                    match inst.operands.first() {
                        Some(Operand::LiteralBit32(v)) => {
                            const_by_ty_value.insert((ty, u64::from(*v)), result);
                        }
                        Some(Operand::LiteralBit64(v)) => {
                            const_by_ty_value.insert((ty, *v), result);
                        }
                        _ => {}
                    }
                }
            }
        }
    }
    for function in &module.functions {
        for block in &function.blocks {
            for inst in &block.instructions {
                if let Some(result) = inst.result_id {
                    if let Some(ty) = inst.result_type {
                        value_type.insert(result, ty);
                    }
                }
            }
        }
    }

    let ptr_info = |ty: Word| -> Option<(StorageClass, Word)> {
        let inst = type_defs.get(&ty)?;
        if inst.class.opcode != Op::TypePointer {
            return None;
        }
        match (inst.operands.first()?, inst.operands.get(1)?) {
            (Operand::StorageClass(storage), Operand::IdRef(pointee)) => Some((*storage, *pointee)),
            _ => None,
        }
    };
    let int_width = |ty: Word| -> Option<u32> {
        let inst = type_defs.get(&ty)?;
        if inst.class.opcode != Op::TypeInt {
            return None;
        }
        match inst.operands.first()? {
            Operand::LiteralBit32(width) => Some(*width),
            _ => None,
        }
    };

    let mut ptr_array_stride: HashMap<Word, u32> = HashMap::default();
    for ann in &module.annotations {
        if ann.class.opcode == Op::Decorate
            && ann.operands.get(1) == Some(&Operand::Decoration(Decoration::ArrayStride))
        {
            if let (Some(Operand::IdRef(id)), Some(Operand::LiteralBit32(stride))) =
                (ann.operands.first(), ann.operands.get(2))
            {
                ptr_array_stride.insert(*id, *stride);
            }
        }
    }

    let mut use_count: HashMap<Word, usize> = HashMap::default();
    for function in &module.functions {
        for block in &function.blocks {
            for inst in &block.instructions {
                for operand in &inst.operands {
                    if let Operand::IdRef(id) = operand {
                        *use_count.entry(*id).or_default() += 1;
                    }
                }
            }
        }
    }
    let mut byte_select_use: HashMap<Word, Word> = HashMap::default();
    for function in &module.functions {
        for block in &function.blocks {
            for inst in &block.instructions {
                if inst.class.opcode != Op::Select {
                    continue;
                }
                let Some(select_ty) = inst.result_type else {
                    continue;
                };
                if int_width(select_ty) != Some(8) {
                    continue;
                }
                for operand in inst.operands.iter().skip(1) {
                    if let Operand::IdRef(id) = operand {
                        byte_select_use.insert(*id, select_ty);
                    }
                }
            }
        }
    }

    #[derive(Clone)]
    struct Candidate {
        load_inst: usize,
        ptr_id: Word,
        ptr_ty: Word,
        scalar_ty: Word,
        scalar_width: u32,
        offset: Word,
        offset_ty: Word,
        load_result: Word,
        output_ty: Word,
        load_tail: Vec<Operand>,
    }

    let mut candidates: HashMap<(usize, usize, usize), Candidate> = HashMap::default();
    for (fi, function) in module.functions.iter().enumerate() {
        for (bi, block) in function.blocks.iter().enumerate() {
            let mut load_by_ptr: HashMap<Word, (usize, Word, Word, Vec<Operand>)> = HashMap::default();
            for (ii, inst) in block.instructions.iter().enumerate() {
                if inst.class.opcode != Op::Load {
                    continue;
                }
                let (Some(load_ty), Some(load_result), Some(Operand::IdRef(ptr))) =
                    (inst.result_type, inst.result_id, inst.operands.first())
                else {
                    continue;
                };
                if use_count.get(ptr) != Some(&1) {
                    continue;
                }
                load_by_ptr.insert(
                    *ptr,
                    (
                        ii,
                        load_ty,
                        load_result,
                        inst.operands.iter().skip(1).cloned().collect(),
                    ),
                );
            }

            for (ii, inst) in block.instructions.iter().enumerate() {
                if inst.class.opcode != Op::PtrAccessChain || inst.operands.len() != 2 {
                    continue;
                }
                let (
                    Some(ptr_ty),
                    Some(ptr_id),
                    Some(Operand::IdRef(base)),
                    Some(Operand::IdRef(offset)),
                ) = (
                    inst.result_type,
                    inst.result_id,
                    inst.operands.first(),
                    inst.operands.get(1),
                )
                else {
                    continue;
                };
                let Some((load_inst, load_ty, load_result, load_tail)) =
                    load_by_ptr.get(&ptr_id).cloned()
                else {
                    continue;
                };
                if load_inst <= ii {
                    continue;
                }
                let Some((StorageClass::StorageBuffer, scalar_ty)) = ptr_info(ptr_ty) else {
                    continue;
                };
                if value_type.get(base) != Some(&ptr_ty) {
                    continue;
                }
                let Some(scalar_width) = int_width(scalar_ty) else {
                    continue;
                };
                let Some(load_width) = int_width(load_ty) else {
                    continue;
                };
                if scalar_width <= 8 || scalar_width % 8 != 0 || scalar_width > 64 {
                    continue;
                }
                if load_width != 8 {
                    if load_ty != scalar_ty || use_count.get(&load_result) != Some(&1) {
                        continue;
                    }
                    let Some(output_ty) = byte_select_use.get(&load_result).copied() else {
                        continue;
                    };
                    if int_width(output_ty) != Some(8) {
                        continue;
                    }
                    let Some(offset_ty) = value_type.get(offset).copied() else {
                        continue;
                    };
                    if int_width(offset_ty).is_none() {
                        continue;
                    }
                    candidates.insert(
                        (fi, bi, ii),
                        Candidate {
                            load_inst,
                            ptr_id,
                            ptr_ty,
                            scalar_ty,
                            scalar_width,
                            offset: *offset,
                            offset_ty,
                            load_result,
                            output_ty,
                            load_tail,
                        },
                    );
                    continue;
                }
                let Some(offset_ty) = value_type.get(offset).copied() else {
                    continue;
                };
                if int_width(offset_ty).is_none() {
                    continue;
                }
                candidates.insert(
                    (fi, bi, ii),
                    Candidate {
                        load_inst,
                        ptr_id,
                        ptr_ty,
                        scalar_ty,
                        scalar_width,
                        offset: *offset,
                        offset_ty,
                        load_result,
                        output_ty: load_ty,
                        load_tail,
                    },
                );
            }
        }
    }
    if candidates.is_empty() {
        return false;
    }

    let mut next_id = module.header.as_ref().map(|h| h.bound).unwrap_or(0);
    let mut fresh = || {
        let id = next_id;
        next_id += 1;
        id
    };
    let mut new_globals = Vec::<Instruction>::new();
    let mut new_annotations = Vec::<Instruction>::new();

    let const_id = |ty: Word,
                    value: u64,
                    const_by_ty_value: &mut HashMap<(Word, u64), Word>,
                    new_globals: &mut Vec<Instruction>,
                    fresh: &mut dyn FnMut() -> Word|
     -> Word {
        if let Some(id) = const_by_ty_value.get(&(ty, value)) {
            return *id;
        }
        let id = fresh();
        let width = int_width(ty).unwrap_or(32);
        let literal = if width > 32 {
            Operand::LiteralBit64(value)
        } else {
            Operand::LiteralBit32(value as u32)
        };
        new_globals.push(Instruction::new(
            Op::Constant,
            Some(ty),
            Some(id),
            vec![literal],
        ));
        const_by_ty_value.insert((ty, value), id);
        id
    };

    let mut any = false;
    for (fi, function) in module.functions.iter_mut().enumerate() {
        for (bi, block) in function.blocks.iter_mut().enumerate() {
            let block_candidates = candidates
                .iter()
                .filter_map(|(&(cfi, cbi, ptr_inst), candidate)| {
                    (cfi == fi && cbi == bi).then_some((ptr_inst, candidate.clone()))
                })
                .collect::<HashMap<_, _>>();
            if block_candidates.is_empty() {
                continue;
            }

            let mut load_rewrites: HashMap<usize, (Candidate, Word, Word)> = HashMap::default();
            let mut rewritten = Vec::<Instruction>::new();
            for (ii, inst) in block.instructions.iter().cloned().enumerate() {
                if let Some(candidate) = block_candidates.get(&ii) {
                    let byte_width = u64::from(candidate.scalar_width / 8);
                    match ptr_array_stride.get(&candidate.ptr_ty).copied() {
                        Some(stride) if u64::from(stride) != byte_width => {
                            rewritten.push(inst);
                            continue;
                        }
                        Some(_) => {}
                        None => {
                            new_annotations.push(Instruction::new(
                                Op::Decorate,
                                None,
                                None,
                                vec![
                                    Operand::IdRef(candidate.ptr_ty),
                                    Operand::Decoration(Decoration::ArrayStride),
                                    Operand::LiteralBit32(byte_width as u32),
                                ],
                            ));
                            ptr_array_stride.insert(candidate.ptr_ty, byte_width as u32);
                        }
                    }

                    let divisor = const_id(
                        candidate.offset_ty,
                        byte_width,
                        &mut const_by_ty_value,
                        &mut new_globals,
                        &mut fresh,
                    );
                    let element_index = fresh();
                    let byte_remainder = fresh();
                    rewritten.push(Instruction::new(
                        Op::UDiv,
                        Some(candidate.offset_ty),
                        Some(element_index),
                        vec![Operand::IdRef(candidate.offset), Operand::IdRef(divisor)],
                    ));
                    rewritten.push(Instruction::new(
                        Op::UMod,
                        Some(candidate.offset_ty),
                        Some(byte_remainder),
                        vec![Operand::IdRef(candidate.offset), Operand::IdRef(divisor)],
                    ));
                    let mut ptr = inst;
                    ptr.operands[1] = Operand::IdRef(element_index);
                    rewritten.push(ptr);
                    load_rewrites.insert(
                        candidate.load_inst,
                        (candidate.clone(), byte_remainder, divisor),
                    );
                    any = true;
                    continue;
                }

                if let Some((candidate, byte_remainder, _divisor)) = load_rewrites.get(&ii).cloned()
                {
                    let byte_index = if candidate.offset_ty == candidate.scalar_ty {
                        byte_remainder
                    } else {
                        let converted = fresh();
                        rewritten.push(Instruction::new(
                            Op::UConvert,
                            Some(candidate.scalar_ty),
                            Some(converted),
                            vec![Operand::IdRef(byte_remainder)],
                        ));
                        converted
                    };
                    let eight = const_id(
                        candidate.scalar_ty,
                        8,
                        &mut const_by_ty_value,
                        &mut new_globals,
                        &mut fresh,
                    );
                    let mask = const_id(
                        candidate.scalar_ty,
                        0xff,
                        &mut const_by_ty_value,
                        &mut new_globals,
                        &mut fresh,
                    );
                    let shift = fresh();
                    rewritten.push(Instruction::new(
                        Op::IMul,
                        Some(candidate.scalar_ty),
                        Some(shift),
                        vec![Operand::IdRef(byte_index), Operand::IdRef(eight)],
                    ));
                    let scalar_load = fresh();
                    let mut load_ops = vec![Operand::IdRef(candidate.ptr_id)];
                    load_ops.extend(candidate.load_tail.iter().cloned());
                    rewritten.push(Instruction::new(
                        Op::Load,
                        Some(candidate.scalar_ty),
                        Some(scalar_load),
                        load_ops,
                    ));
                    let shifted = fresh();
                    rewritten.push(Instruction::new(
                        Op::ShiftRightLogical,
                        Some(candidate.scalar_ty),
                        Some(shifted),
                        vec![Operand::IdRef(scalar_load), Operand::IdRef(shift)],
                    ));
                    let masked = fresh();
                    rewritten.push(Instruction::new(
                        Op::BitwiseAnd,
                        Some(candidate.scalar_ty),
                        Some(masked),
                        vec![Operand::IdRef(shifted), Operand::IdRef(mask)],
                    ));
                    rewritten.push(Instruction::new(
                        Op::UConvert,
                        Some(candidate.output_ty),
                        Some(candidate.load_result),
                        vec![Operand::IdRef(masked)],
                    ));
                    continue;
                }

                rewritten.push(inst);
            }
            block.instructions = rewritten;
        }
    }

    if any {
        module.types_global_values.extend(new_globals);
        module.annotations.extend(new_annotations);
        if let Some(header) = module.header.as_mut() {
            header.bound = next_id;
        }
    }
    any
}

fn invocation_varying_ids(module: &Module) -> HashSet<Word> {
    let mut varying: HashSet<Word> = module
        .types_global_values
        .iter()
        .filter(|inst| {
            inst.class.opcode == Op::Variable
                && matches!(
                    inst.operands.first(),
                    Some(Operand::StorageClass(StorageClass::Input))
                )
        })
        .filter_map(|inst| inst.result_id)
        .collect();
    loop {
        let mut changed = false;
        for function in &module.functions {
            for block in &function.blocks {
                for inst in &block.instructions {
                    let Some(result) = inst.result_id else {
                        continue;
                    };
                    if varying.contains(&result) {
                        continue;
                    }
                    if inst
                        .operands
                        .iter()
                        .any(|op| matches!(op, Operand::IdRef(id) if varying.contains(id)))
                    {
                        varying.insert(result);
                        changed = true;
                    }
                }
            }
        }
        if !changed {
            return varying;
        }
    }
}

fn store_arm_varies_by_invocation(
    ptr: Word,
    value_def: &HashMap<Word, Instruction>,
    var_storage: &HashMap<Word, StorageClass>,
    varying: &HashSet<Word>,
) -> bool {
    let mut seen: HashSet<Word> = HashSet::default();
    let mut work = vec![ptr];
    while let Some(id) = work.pop() {
        if !seen.insert(id) || var_storage.contains_key(&id) {
            continue;
        }
        let Some(def) = value_def.get(&id) else {
            continue;
        };
        match def.class.opcode {
            Op::Select => {
                let Some(Operand::IdRef(condition)) = def.operands.first() else {
                    return true;
                };
                if varying.contains(condition) {
                    return true;
                }
                work.extend(def.operands.iter().skip(1).filter_map(|op| match op {
                    Operand::IdRef(arm) => Some(*arm),
                    _ => None,
                }));
            }
            Op::Phi => return true,
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject => {
                if let Some(Operand::IdRef(base)) = def.operands.first() {
                    work.push(*base);
                }
            }
            _ => {}
        }
    }
    false
}

fn blocks_load_motion(inst: &Instruction, module: &Module) -> bool {
    match inst.class.opcode {
        Op::FunctionCall => !module.functions.iter().filter_map(|f| f.def.as_ref()).any(|def| {
            matches!(inst.operands.first(), Some(Operand::IdRef(id)) if Some(*id) == def.result_id)
                && matches!(def.operands.first(), Some(Operand::FunctionControl(flags))
                    if flags.intersects(spirv::FunctionControl::PURE | spirv::FunctionControl::CONST))
        }),
        Op::ExtInst => !module.ext_inst_imports.iter().any(|set| {
            matches!(inst.operands.first(), Some(Operand::IdRef(id)) if Some(*id) == set.result_id)
                && matches!(set.operands.first(), Some(Operand::LiteralString(s)) if s == "GLSL.std.450")
                // Modf and Frexp have output pointers.
                && matches!(inst.operands.get(1), Some(Operand::LiteralExtInstInteger(n))
                    if !matches!(*n, 35 | 51) && spirv::GlslStd450Op::from_u32(*n).is_some())
        }),
        Op::Store | Op::CopyMemory | Op::CopyMemorySized | Op::ImageWrite
        | Op::AtomicLoad | Op::AtomicStore | Op::AtomicFlagClear | Op::AtomicFlagTestAndSet
        | Op::ControlBarrier | Op::MemoryBarrier | Op::GroupAsyncCopy
        | Op::ControlBarrierArriveINTEL | Op::ControlBarrierWaitINTEL
        | Op::FunctionPointerCallINTEL | Op::ExtInstWithForwardRefsKHR
        | Op::CooperativeMatrixStoreKHR | Op::CooperativeMatrixStoreNV
        | Op::CooperativeVectorStoreNV | Op::CooperativeMatrixStoreTensorNV => true,
        op => crate::emitted_effects::is_atomic_read_modify_write(op),
    }
}

pub(super) fn rewrite_cross_binding_pointer_merges_to_values(module: &mut Module) -> bool {
    let Some(Discovery {
        type_defs,
        var_storage,
        value_def,
        value_type,
        closure,
    }) = discover_value_select(module)
    else {
        return false;
    };
    let ptr_info = |ty: Word| -> Option<(StorageClass, Word)> {
        let inst = type_defs.get(&ty)?;
        if inst.class.opcode != Op::TypePointer {
            return None;
        }
        match (inst.operands.first()?, inst.operands.get(1)?) {
            (Operand::StorageClass(s), Operand::IdRef(pointee)) => Some((*s, *pointee)),
            _ => None,
        }
    };

    let mut next_id = module.header.as_ref().map(|h| h.bound).unwrap_or(0);
    let mut fresh = || {
        let id = next_id;
        next_id += 1;
        id
    };

    let mut ptr_type_for: HashMap<Word, Word> = HashMap::default();
    for i in &module.types_global_values {
        if i.class.opcode == Op::TypePointer {
            if let (
                Some(id),
                Some(Operand::StorageClass(StorageClass::StorageBuffer)),
                Some(Operand::IdRef(pe)),
            ) = (i.result_id, i.operands.first(), i.operands.get(1))
            {
                ptr_type_for.entry(*pe).or_insert(id);
            }
        }
    }
    let mut new_ptr_types: Vec<Instruction> = Vec::new();
    let _ptr_type = |pointee: Word,
                     ptr_type_for: &mut HashMap<Word, Word>,
                     new_ptr_types: &mut Vec<Instruction>,
                     fresh: &mut dyn FnMut() -> Word|
     -> Word {
        if let Some(id) = ptr_type_for.get(&pointee) {
            return *id;
        }
        let id = fresh();
        new_ptr_types.push(Instruction::new(
            Op::TypePointer,
            None,
            Some(id),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(pointee),
            ],
        ));
        ptr_type_for.insert(pointee, id);
        id
    };

    let const_value: HashMap<Word, u32> = module
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::Constant)
        .filter_map(|i| match (i.result_id, i.operands.first()) {
            (Some(id), Some(Operand::LiteralBit32(v))) => Some((id, *v)),
            _ => None,
        })
        .collect();
    let walk_member = |aggregate: Word, index: Word| -> Option<Word> {
        let inst = type_defs.get(&aggregate)?;
        match inst.class.opcode {
            Op::TypeVector | Op::TypeMatrix | Op::TypeArray | Op::TypeRuntimeArray => {
                match inst.operands.first()? {
                    Operand::IdRef(elem) => Some(*elem),
                    _ => None,
                }
            }
            Op::TypeStruct => {
                let member_idx = *const_value.get(&index)? as usize;
                match inst.operands.get(member_idx)? {
                    Operand::IdRef(m) => Some(*m),
                    _ => None,
                }
            }
            _ => None,
        }
    };
    let step_pointee = |pointee: Word, opcode: Op, indices: &[Word]| -> Option<Word> {
        let mut cur = pointee;
        let walk_from = if opcode == Op::PtrAccessChain {
            1
        } else {
            0
        };
        for &idx in &indices[walk_from..] {
            cur = walk_member(cur, idx)?;
        }
        Some(cur)
    };

    #[derive(Clone, PartialEq)]
    struct Step {
        opcode: Op,
        indices: Vec<Word>,
    }

    fn replay_type(
        ptr: Word,
        suffix: &[Step],
        value_type: &HashMap<Word, Word>,
        ptr_info: &dyn Fn(Word) -> Option<(StorageClass, Word)>,
        step_pointee: &dyn Fn(Word, Op, &[Word]) -> Option<Word>,
    ) -> Option<Word> {
        let base_pointee = value_type
            .get(&ptr)
            .and_then(|t| ptr_info(*t))
            .map(|(_, pe)| pe)?;
        let mut cur = base_pointee;
        for step in suffix {
            cur = step_pointee(cur, step.opcode, &step.indices)?;
        }
        Some(cur)
    }

    let mut def_block: HashMap<Word, (usize, usize)> = HashMap::default();
    let mut block_of_label: HashMap<Word, (usize, usize)> = HashMap::default();
    for (fi, function) in module.functions.iter().enumerate() {
        for (bi, block) in function.blocks.iter().enumerate() {
            if let Some(lbl) = block.label.as_ref().and_then(|l| l.result_id) {
                block_of_label.insert(lbl, (fi, bi));
            }
            for inst in &block.instructions {
                if let Some(r) = inst.result_id {
                    def_block.insert(r, (fi, bi));
                }
            }
        }
    }
    let block_labels = module
        .functions
        .iter()
        .map(|function| {
            function
                .blocks
                .iter()
                .map(|block| block.label.as_ref().and_then(|label| label.result_id))
                .collect::<Vec<_>>()
        })
        .collect::<Vec<_>>();
    let mut predecessors: HashMap<Word, Vec<Word>> = HashMap::default();
    let dominators = module
        .functions
        .iter()
        .zip(&block_labels)
        .map(|(function, labels)| {
            labels.first().copied().flatten()?;
            let labels = labels.iter().copied().flatten().collect::<Vec<_>>();
            let successors = spirv_block_successors_by_label(&function.blocks);
            for (&from, targets) in &successors {
                for &to in targets {
                    predecessors.entry(to).or_default().push(from);
                }
            }
            Some(EmittedDominators::new(&labels, &successors))
        })
        .collect::<Vec<_>>();
    let value_available_at = |value: Word, target: (usize, usize)| {
        let Some(&(def_function, def_block_index)) = def_block.get(&value) else {
            return true;
        };
        if def_function != target.0 {
            return false;
        }
        let Some(def_label) = block_labels[def_function][def_block_index] else {
            return false;
        };
        let Some(target_label) = block_labels[target.0][target.1] else {
            return false;
        };
        dominators[target.0]
            .as_ref()
            .is_some_and(|tree| tree.dominates(def_label, target_label))
    };

    type Site = (usize, usize, usize);
    #[derive(Clone, Copy)]
    struct LoadSite<'a> {
        at: Site,
        can_move: &'a dyn Fn(Word, Site) -> bool,
        available: &'a dyn Fn(Word, (usize, usize)) -> bool,
        bool_ty: Option<Word>,
    }

    let unwritten = std::cell::OnceCell::new();
    let can_move = |ptr: Word, (fi, bi, before): Site| {
        let phi = def_block[&ptr];
        let mut crossed_store = false;
        // Only the first visit ends at the load. A backedge can revisit its entire block.
        let mut work = vec![((fi, bi), before)];
        let mut seen = HashSet::default();
        while let Some((block, end)) = work.pop() {
            let instructions = &module.functions[block.0].blocks[block.1].instructions;
            for inst in instructions.iter().take(end) {
                if !blocks_load_motion(inst, module) {
                    continue;
                }
                if !matches!(inst.class.opcode, Op::Store | Op::CopyMemory | Op::CopyMemorySized) {
                    return false;
                }
                crossed_store = true;
            }
            if block != phi {
                let Some(label) = block_labels[block.0][block.1] else { return false };
                for &pred in predecessors.get(&label).into_iter().flatten() {
                    if seen.insert(pred) {
                        work.push((block_of_label[&pred], usize::MAX));
                    }
                }
            }
        }
        !crossed_store || value_def[&ptr].operands.iter().step_by(2).all(|arm| {
            let Operand::IdRef(id) = arm else { return false };
            trace_root(*id, &value_def, &var_storage).is_some_and(|root| {
                unwritten.get_or_init(|| crate::reflect::unwritten_storage_buffers(module))
                    .contains(&root)
            })
        })
    };
    let bool_ty = type_defs.values().find(|i| i.class.opcode == Op::TypeBool)
        .and_then(|i| i.result_id);

    let mut block_appends: HashMap<(usize, usize), Vec<Instruction>> = HashMap::default();
    let mut block_phis: HashMap<(usize, usize), Vec<Instruction>> = HashMap::default();

    // A new suffix on the same merge can grow indefinitely around a pointer induction.
    type Replay = HashMap<Word, (Vec<Step>, Word)>;
    let mut memo_phi = Replay::default();

    #[allow(clippy::too_many_arguments)]
    fn vreplay(
        ptr: Word,
        suffix: &[Step],
        sink: &mut Vec<Instruction>,
        site: Option<LoadSite<'_>>,
        value_def: &HashMap<Word, Instruction>,
        value_type: &HashMap<Word, Word>,
        var_storage: &HashMap<Word, StorageClass>,
        def_block: &HashMap<Word, (usize, usize)>,
        block_of_label: &HashMap<Word, (usize, usize)>,
        ptr_info: &dyn Fn(Word) -> Option<(StorageClass, Word)>,
        step_pointee: &dyn Fn(Word, Op, &[Word]) -> Option<Word>,
        memo_phi: &mut Replay,
        selects: &mut Replay,
        block_appends: &mut HashMap<(usize, usize), Vec<Instruction>>,
        block_phis: &mut HashMap<(usize, usize), Vec<Instruction>>,
        ptr_type_for: &mut HashMap<Word, Word>,
        new_ptr_types: &mut Vec<Instruction>,
        fresh: &mut dyn FnMut() -> Word,
    ) -> Option<Word> {
        let value_pointee = replay_type(ptr, suffix, value_type, ptr_info, step_pointee)?;

        macro_rules! ptr_ty {
            ($pe:expr) => {{
                let pe = $pe;
                if let Some(id) = ptr_type_for.get(&pe) {
                    *id
                } else {
                    let id = fresh();
                    new_ptr_types.push(Instruction::new(
                        Op::TypePointer,
                        None,
                        Some(id),
                        vec![
                            Operand::StorageClass(StorageClass::StorageBuffer),
                            Operand::IdRef(pe),
                        ],
                    ));
                    ptr_type_for.insert(pe, id);
                    id
                }
            }};
        }

        let def = value_def.get(&ptr);

        let is_leaf = var_storage.contains_key(&ptr)
            || def.is_some_and(|d| {
                matches!(
                    d.class.opcode,
                    Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain
                ) && matches!(d.operands.first(), Some(Operand::IdRef(b)) if trace_root(*b, value_def, var_storage).is_some() || var_storage.contains_key(b))
            });

        let available = |id| site.is_none_or(|s| (s.available)(id, (s.at.0, s.at.1)));
        // Check indices where this chain will actually be emitted, including rebuilt arms.
        if is_leaf && available(ptr) {
            if !suffix.iter().flat_map(|step| &step.indices).all(|&id| available(id)) {
                return None;
            }
            let mut cur_ptr = ptr;
            let mut cur_pointee = value_type
                .get(&ptr)
                .and_then(|t| ptr_info(*t))
                .map(|(_, pe)| pe)?;
            for step in suffix {
                let next_pointee = step_pointee(cur_pointee, step.opcode, &step.indices)?;
                let rty = ptr_ty!(next_pointee);
                let ac = fresh();
                let mut ops = vec![Operand::IdRef(cur_ptr)];
                for &idx in &step.indices {
                    ops.push(Operand::IdRef(idx));
                }
                sink.push(Instruction::new(step.opcode, Some(rty), Some(ac), ops));
                cur_ptr = ac;
                cur_pointee = next_pointee;
            }
            let load = fresh();
            sink.push(Instruction::new(
                Op::Load,
                Some(value_pointee),
                Some(load),
                vec![Operand::IdRef(cur_ptr)],
            ));
            let _ = cur_pointee;
            return Some(load);
        }

        let def = def?;
        // Decide before looking in memo_phi: a later load may follow a write.
        let late_phi = def.class.opcode == Op::Phi && !(site?.can_move)(ptr, site?.at);
        match def.class.opcode {
            Op::Select | Op::Phi if def.class.opcode == Op::Select || late_phi => {
                // Only reuse values emitted into this sink, never across a store or phi edge.
                if let Some((path, id)) = selects.get(&ptr) {
                    return (path.as_slice() == suffix).then_some(*id);
                }
                let (cond, a, b) = match def.operands.as_slice() {
                    [Operand::IdRef(cond), Operand::IdRef(a), Operand::IdRef(b)] if !late_phi => {
                        (*cond, *a, *b)
                    }
                    [Operand::IdRef(a), left, Operand::IdRef(b), right] if late_phi => {
                        // Only the choice crosses the write. Both arms must be concrete like a select.
                        for arm in [*a, *b] {
                            trace_root(arm, value_def, var_storage)?;
                            if value_type.get(&arm) != value_type.get(&ptr) {
                                return None;
                            }
                        }
                        let ty = site?.bool_ty?;
                        let cond = fresh();
                        let mut constant = |op| {
                            let id = fresh();
                            new_ptr_types.push(Instruction::new(op, Some(ty), Some(id), vec![]));
                            Operand::IdRef(id)
                        };
                        let operands = vec![
                            constant(Op::ConstantTrue), left.clone(),
                            constant(Op::ConstantFalse), right.clone(),
                        ];
                        block_phis.entry(*def_block.get(&ptr)?).or_default().push(
                            Instruction::new(Op::Phi, Some(ty), Some(cond), operands),
                        );
                        (cond, *a, *b)
                    }
                    _ => return None,
                };
                let va = vreplay(
                    a,
                    suffix,
                    sink,
                    site,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    selects,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                )?;
                let vb = vreplay(
                    b,
                    suffix,
                    sink,
                    site,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    selects,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                )?;
                let res = fresh();
                sink.push(Instruction::new(
                    Op::Select,
                    Some(value_pointee),
                    Some(res),
                    vec![Operand::IdRef(cond), Operand::IdRef(va), Operand::IdRef(vb)],
                ));
                selects.insert(ptr, (suffix.to_vec(), res));
                Some(res)
            }
            Op::Phi => {
                if let Some((path, id)) = memo_phi.get(&ptr) {
                    return (path.as_slice() == suffix).then_some(*id);
                }
                let phi_block = *def_block.get(&ptr)?;
                let arms: Vec<(Word, Word)> = def
                    .operands
                    .chunks(2)
                    .filter_map(|c| match (c.first(), c.get(1)) {
                        (Some(Operand::IdRef(v)), Some(Operand::IdRef(p))) => Some((*v, *p)),
                        _ => None,
                    })
                    .collect();
                if arms.len() * 2 != def.operands.len() {
                    return None;
                }
                let res = fresh();
                memo_phi.insert(ptr, (suffix.to_vec(), res));
                let mut phi_ops: Vec<Operand> = Vec::with_capacity(arms.len() * 2);
                for (val, pred) in arms {
                    let pred_loc = *block_of_label.get(&pred)?;
                    let mut arm_sink: Vec<Instruction> = Vec::new();
                    let arm_val = vreplay(
                        val,
                        suffix,
                        &mut arm_sink,
                        Some(LoadSite {
                            at: (pred_loc.0, pred_loc.1, usize::MAX),
                            ..site?
                        }),
                        value_def,
                        value_type,
                        var_storage,
                        def_block,
                        block_of_label,
                        ptr_info,
                        step_pointee,
                        memo_phi,
                        &mut Replay::default(),
                        block_appends,
                        block_phis,
                        ptr_type_for,
                        new_ptr_types,
                        fresh,
                    )?;
                    block_appends
                        .entry(pred_loc)
                        .or_default()
                        .append(&mut arm_sink);
                    phi_ops.push(Operand::IdRef(arm_val));
                    phi_ops.push(Operand::IdRef(pred));
                }
                block_phis
                    .entry(phi_block)
                    .or_default()
                    .push(Instruction::new(
                        Op::Phi,
                        Some(value_pointee),
                        Some(res),
                        phi_ops,
                    ));
                Some(res)
            }
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain => {
                let base = match def.operands.first()? {
                    Operand::IdRef(b) => *b,
                    _ => return None,
                };
                let indices: Vec<Word> = def.operands[1..]
                    .iter()
                    .filter_map(|o| match o {
                        Operand::IdRef(i) => Some(*i),
                        _ => None,
                    })
                    .collect();
                if indices.len() != def.operands.len() - 1 {
                    return None;
                }
                let mut new_suffix = Vec::with_capacity(suffix.len() + 1);
                new_suffix.push(Step {
                    opcode: def.class.opcode,
                    indices,
                });
                new_suffix.extend_from_slice(suffix);
                vreplay(
                    base,
                    &new_suffix,
                    sink,
                    site,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    selects,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                )
            }
            Op::CopyObject => {
                let src = match def.operands.first()? {
                    Operand::IdRef(b) => *b,
                    _ => return None,
                };
                vreplay(
                    src,
                    suffix,
                    sink,
                    site,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    selects,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                )
            }
            _ => None,
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn vstore(
        ptr: Word,
        suffix: &[Step],
        object: Word,
        store_tail: &[Operand],
        sink: &mut Vec<Instruction>,
        value_def: &HashMap<Word, Instruction>,
        value_type: &HashMap<Word, Word>,
        var_storage: &HashMap<Word, StorageClass>,
        def_block: &HashMap<Word, (usize, usize)>,
        block_of_label: &HashMap<Word, (usize, usize)>,
        ptr_info: &dyn Fn(Word) -> Option<(StorageClass, Word)>,
        step_pointee: &dyn Fn(Word, Op, &[Word]) -> Option<Word>,
        memo_phi: &mut Replay,
        block_appends: &mut HashMap<(usize, usize), Vec<Instruction>>,
        block_phis: &mut HashMap<(usize, usize), Vec<Instruction>>,
        ptr_type_for: &mut HashMap<Word, Word>,
        new_ptr_types: &mut Vec<Instruction>,
        fresh: &mut dyn FnMut() -> Word,
        budget: &mut usize,
    ) -> Option<()> {
        if *budget == 0 {
            return None;
        }
        *budget -= 1;
        let value_pointee = replay_type(ptr, suffix, value_type, ptr_info, step_pointee)?;

        macro_rules! ptr_ty {
            ($pe:expr) => {{
                let pe = $pe;
                if let Some(id) = ptr_type_for.get(&pe) {
                    *id
                } else {
                    let id = fresh();
                    new_ptr_types.push(Instruction::new(
                        Op::TypePointer,
                        None,
                        Some(id),
                        vec![
                            Operand::StorageClass(StorageClass::StorageBuffer),
                            Operand::IdRef(pe),
                        ],
                    ));
                    ptr_type_for.insert(pe, id);
                    id
                }
            }};
        }

        let def = value_def.get(&ptr);
        let is_leaf = var_storage.contains_key(&ptr)
            || def.is_some_and(|d| {
                matches!(
                    d.class.opcode,
                    Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain
                ) && matches!(d.operands.first(), Some(Operand::IdRef(b)) if trace_root(*b, value_def, var_storage).is_some() || var_storage.contains_key(b))
            });
        if is_leaf {
            let mut cur_ptr = ptr;
            let mut cur_pointee = value_type
                .get(&ptr)
                .and_then(|t| ptr_info(*t))
                .map(|(_, pe)| pe)?;
            for step in suffix {
                let next_pointee = step_pointee(cur_pointee, step.opcode, &step.indices)?;
                let rty = ptr_ty!(next_pointee);
                let access = fresh();
                let mut operands = vec![Operand::IdRef(cur_ptr)];
                operands.extend(step.indices.iter().copied().map(Operand::IdRef));
                sink.push(Instruction::new(
                    step.opcode,
                    Some(rty),
                    Some(access),
                    operands,
                ));
                cur_ptr = access;
                cur_pointee = next_pointee;
            }
            if cur_pointee != value_pointee {
                return None;
            }
            let mut operands = vec![Operand::IdRef(cur_ptr), Operand::IdRef(object)];
            operands.extend(store_tail.iter().cloned());
            sink.push(Instruction::new(Op::Store, None, None, operands));
            return Some(());
        }

        let def = def?;
        match def.class.opcode {
            Op::Select => {
                let cond = match def.operands.first()? {
                    Operand::IdRef(c) => *c,
                    _ => return None,
                };
                let true_ptr = match def.operands.get(1)? {
                    Operand::IdRef(p) => *p,
                    _ => return None,
                };
                let false_ptr = match def.operands.get(2)? {
                    Operand::IdRef(p) => *p,
                    _ => return None,
                };
                let true_old = vreplay(
                    true_ptr,
                    suffix,
                    sink,
                    None,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    &mut Replay::default(),
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                )?;
                let false_old = vreplay(
                    false_ptr,
                    suffix,
                    sink,
                    None,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    &mut Replay::default(),
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                )?;
                let true_object = fresh();
                sink.push(Instruction::new(
                    Op::Select,
                    Some(value_pointee),
                    Some(true_object),
                    vec![
                        Operand::IdRef(cond),
                        Operand::IdRef(object),
                        Operand::IdRef(true_old),
                    ],
                ));
                let false_object = fresh();
                sink.push(Instruction::new(
                    Op::Select,
                    Some(value_pointee),
                    Some(false_object),
                    vec![
                        Operand::IdRef(cond),
                        Operand::IdRef(false_old),
                        Operand::IdRef(object),
                    ],
                ));
                vstore(
                    true_ptr,
                    suffix,
                    true_object,
                    store_tail,
                    sink,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                    budget,
                )?;
                vstore(
                    false_ptr,
                    suffix,
                    false_object,
                    store_tail,
                    sink,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                    budget,
                )
            }
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain => {
                let base = match def.operands.first()? {
                    Operand::IdRef(b) => *b,
                    _ => return None,
                };
                let indices: Vec<Word> = def.operands[1..]
                    .iter()
                    .filter_map(|operand| match operand {
                        Operand::IdRef(index) => Some(*index),
                        _ => None,
                    })
                    .collect();
                if indices.len() != def.operands.len() - 1 {
                    return None;
                }
                let mut new_suffix = Vec::with_capacity(suffix.len() + 1);
                new_suffix.push(Step {
                    opcode: def.class.opcode,
                    indices,
                });
                new_suffix.extend_from_slice(suffix);
                vstore(
                    base,
                    &new_suffix,
                    object,
                    store_tail,
                    sink,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                    budget,
                )
            }
            Op::CopyObject => {
                let source = match def.operands.first()? {
                    Operand::IdRef(p) => *p,
                    _ => return None,
                };
                vstore(
                    source,
                    suffix,
                    object,
                    store_tail,
                    sink,
                    value_def,
                    value_type,
                    var_storage,
                    def_block,
                    block_of_label,
                    ptr_info,
                    step_pointee,
                    memo_phi,
                    block_appends,
                    block_phis,
                    ptr_type_for,
                    new_ptr_types,
                    fresh,
                    budget,
                )
            }
            Op::Phi => None,
            _ => None,
        }
    }

    let mut load_remap: HashMap<Word, Word> = HashMap::default();
    let mut loads_to_delete: HashSet<Word> = HashSet::default();
    let mut load_replay_insts: HashMap<Word, Vec<Instruction>> = HashMap::default();
    let mut stores_to_delete: HashSet<(usize, usize, usize)> = HashSet::default();
    let mut store_replay_insts: HashMap<(usize, usize, usize), Vec<Instruction>> = HashMap::default();
    {
        let mut loads: Vec<(Word, Word, Site)> = Vec::new();
        let mut stores: Vec<(usize, usize, usize, Word, Word, Vec<Operand>)> = Vec::new();
        for (fi, function) in module.functions.iter().enumerate() {
            for (bi, block) in function.blocks.iter().enumerate() {
                for (ii, inst) in block.instructions.iter().enumerate() {
                    if inst.class.opcode == Op::Load {
                        if let Some(Operand::IdRef(p)) = inst.operands.first() {
                            if closure.contains(p) {
                                if let Some(r) = inst.result_id {
                                    if matches!(inst.operands.get(1), Some(Operand::MemoryAccess(flags))
                                        if flags.intersects(spirv::MemoryAccess::VOLATILE | spirv::MemoryAccess::MAKE_POINTER_VISIBLE))
                                    {
                                        return false;
                                    }
                                    loads.push((r, *p, (fi, bi, ii)));
                                }
                            }
                        }
                    }
                    if inst.class.opcode == Op::Store {
                        if let (Some(Operand::IdRef(ptr)), Some(Operand::IdRef(object))) =
                            (inst.operands.first(), inst.operands.get(1))
                        {
                            if closure.contains(ptr) {
                                stores.push((
                                    fi,
                                    bi,
                                    ii,
                                    *ptr,
                                    *object,
                                    inst.operands.iter().skip(2).cloned().collect(),
                                ));
                            }
                        }
                    }
                }
            }
        }
        if !stores.is_empty() {
            let varying = invocation_varying_ids(module);
            if stores.iter().any(|(_, _, _, ptr, _, _)| {
                store_arm_varies_by_invocation(*ptr, &value_def, &var_storage, &varying)
            }) {
                return false;
            }
        }
        for (load_res, ptr, at) in loads {
            let mut sink: Vec<Instruction> = Vec::new();
            memo_phi.clear();
            let replayed = vreplay(
                ptr,
                &[],
                &mut sink,
                Some(LoadSite {
                    at,
                    can_move: &can_move,
                    available: &value_available_at,
                    bool_ty,
                }),
                &value_def,
                &value_type,
                &var_storage,
                &def_block,
                &block_of_label,
                &ptr_info,
                &step_pointee,
                &mut memo_phi,
                &mut Replay::default(),
                &mut block_appends,
                &mut block_phis,
                &mut ptr_type_for,
                &mut new_ptr_types,
                &mut fresh,
            );
            match replayed {
                Some(v) => {
                    load_remap.insert(load_res, v);
                    loads_to_delete.insert(load_res);
                    load_replay_insts.insert(load_res, sink);
                }
                None => return false,
            }
        }
        for (fi, bi, ii, ptr, object, store_tail) in stores {
            let mut sink: Vec<Instruction> = Vec::new();
            let mut budget = MAX_VALUE_STORE_REPLAY_NODES;
            if vstore(
                ptr,
                &[],
                object,
                &store_tail,
                &mut sink,
                &value_def,
                &value_type,
                &var_storage,
                &def_block,
                &block_of_label,
                &ptr_info,
                &step_pointee,
                &mut memo_phi,
                &mut block_appends,
                &mut block_phis,
                &mut ptr_type_for,
                &mut new_ptr_types,
                &mut fresh,
                &mut budget,
            )
            .is_none()
            {
                return false;
            }
            stores_to_delete.insert((fi, bi, ii));
            store_replay_insts.insert((fi, bi, ii), sink);
        }
    }
    let mut planned_def_block = def_block.clone();
    for (location, instructions) in block_phis.iter().chain(&block_appends) {
        for instruction in instructions {
            if let Some(result) = instruction.result_id {
                planned_def_block.insert(result, *location);
            }
        }
    }
    let planned_value_available_at = |value: Word, target: (usize, usize)| {
        let Some(&(def_function, def_block_index)) = planned_def_block.get(&value) else {
            return true;
        };
        if def_function != target.0 {
            return false;
        }
        let Some(def_label) = block_labels[def_function][def_block_index] else {
            return false;
        };
        let Some(target_label) = block_labels[target.0][target.1] else {
            return false;
        };
        dominators[target.0]
            .as_ref()
            .is_some_and(|tree| tree.dominates(def_label, target_label))
    };
    let planned_phis_are_valid = block_phis.values().flatten().all(|phi| {
        phi.operands.len().is_multiple_of(2)
            && phi.operands.chunks_exact(2).all(|incoming| {
                let (Operand::IdRef(value), Operand::IdRef(predecessor)) =
                    (&incoming[0], &incoming[1])
                else {
                    return false;
                };
                block_of_label
                    .get(predecessor)
                    .is_some_and(|location| planned_value_available_at(*value, *location))
            })
    });
    if !planned_phis_are_valid {
        return false;
    }
    if load_remap.is_empty() && stores_to_delete.is_empty() {
        return false;
    }

    apply_value_domain_rewrite(
        module,
        new_ptr_types,
        block_phis,
        block_appends,
        load_replay_insts,
        &loads_to_delete,
        store_replay_insts,
        &stores_to_delete,
        &closure,
        &load_remap,
        next_id,
    );
    rewrite_scalar_ptr_byte_loads(module);
    true
}

#[allow(clippy::too_many_arguments)]
fn apply_value_domain_rewrite(
    module: &mut Module,
    mut new_ptr_types: Vec<Instruction>,
    mut block_phis: HashMap<(usize, usize), Vec<Instruction>>,
    mut block_appends: HashMap<(usize, usize), Vec<Instruction>>,
    mut load_replay_insts: HashMap<Word, Vec<Instruction>>,
    loads_to_delete: &HashSet<Word>,
    mut store_replay_insts: HashMap<(usize, usize, usize), Vec<Instruction>>,
    stores_to_delete: &HashSet<(usize, usize, usize)>,
    closure: &HashSet<Word>,
    load_remap: &HashMap<Word, Word>,
    next_id: Word,
) {
    module.types_global_values.append(&mut new_ptr_types);

    let is_terminator = |op: Op| -> bool {
        matches!(
            op,
            Op::Branch
                | Op::BranchConditional
                | Op::Switch
                | Op::Return
                | Op::ReturnValue
                | Op::Kill
                | Op::Unreachable
                | Op::TerminateInvocation
                | Op::EmitMeshTasksEXT
        )
    };
    let mut referenced_by_new: HashSet<Word> = HashSet::default();
    for insts in block_phis
        .values()
        .chain(block_appends.values())
        .chain(load_replay_insts.values())
        .chain(store_replay_insts.values())
    {
        for inst in insts {
            if let Some(rt) = inst.result_type {
                referenced_by_new.insert(rt);
            }
            for op in &inst.operands {
                if let Operand::IdRef(w) = op {
                    referenced_by_new.insert(*w);
                }
            }
        }
    }
    for (fi, function) in module.functions.iter_mut().enumerate() {
        for (bi, block) in function.blocks.iter_mut().enumerate() {
            let phis = block_phis.remove(&(fi, bi)).unwrap_or_default();
            let appends = block_appends.remove(&(fi, bi)).unwrap_or_default();

            let old = block.instructions.clone();
            let mut rebuilt: Vec<Instruction> = Vec::with_capacity(old.len());
            for (ii, inst) in old.into_iter().enumerate() {
                let store_site = (fi, bi, ii);
                if stores_to_delete.contains(&store_site) {
                    if let Some(replay) = store_replay_insts.remove(&store_site) {
                        rebuilt.extend(replay);
                    }
                    continue;
                }
                if let Some(r) = inst.result_id {
                    if loads_to_delete.contains(&r) {
                        if let Some(replay) = load_replay_insts.remove(&r) {
                            rebuilt.extend(replay);
                        }
                        continue;
                    }
                    if closure.contains(&r) && !referenced_by_new.contains(&r) {
                        continue;
                    }
                }
                rebuilt.push(inst);
            }
            block.instructions = rebuilt;

            if !phis.is_empty() {
                let at = block
                    .instructions
                    .iter()
                    .position(|i| i.class.opcode != Op::Phi)
                    .unwrap_or(block.instructions.len());
                for (k, p) in phis.into_iter().enumerate() {
                    block.instructions.insert(at + k, p);
                }
            }

            if !appends.is_empty() {
                let at = block
                    .instructions
                    .iter()
                    .position(|i| {
                        matches!(i.class.opcode, Op::SelectionMerge | Op::LoopMerge)
                            || is_terminator(i.class.opcode)
                    })
                    .unwrap_or(block.instructions.len());
                for (k, a) in appends.into_iter().enumerate() {
                    block.instructions.insert(at + k, a);
                }
            }
        }
    }

    if !load_remap.is_empty() {
        for function in &mut module.functions {
            for block in &mut function.blocks {
                for inst in &mut block.instructions {
                    for op in &mut inst.operands {
                        if let Operand::IdRef(id) = op {
                            if let Some(&v) = load_remap.get(id) {
                                *op = Operand::IdRef(v);
                            }
                        }
                    }
                }
            }
        }
    }

    if let Some(header) = module.header.as_mut() {
        header.bound = next_id;
    }
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;
    use crate::spirv_module::{Block, Function, ModuleHeader};
    use spirv::{Capability, MemoryModel};

    fn inst(op: Op, ty: Option<Word>, res: Option<Word>, ops: Vec<Operand>) -> Instruction {
        Instruction::new(op, ty, res, ops)
    }

    pub(in crate::native) fn build_two_buffer_select() -> Module {
        let mut m = Module::new();
        m.header = Some(ModuleHeader::new(50));
        m.capabilities = vec![inst(
            Op::Capability,
            None,
            None,
            vec![Operand::Capability(Capability::Shader)],
        )];
        m.memory_model = Some(inst(
            Op::MemoryModel,
            None,
            None,
            vec![
                Operand::AddressingModel(spirv::AddressingModel::Logical),
                Operand::MemoryModel(MemoryModel::GLSL450),
            ],
        ));
        m.entry_points = vec![inst(
            Op::EntryPoint,
            None,
            None,
            vec![
                Operand::ExecutionModel(spirv::ExecutionModel::GLCompute),
                Operand::IdRef(30),
                Operand::LiteralString("main".to_string()),
                Operand::IdRef(20),
                Operand::IdRef(21),
            ],
        )];
        m.execution_modes = vec![inst(
            Op::ExecutionMode,
            None,
            None,
            vec![
                Operand::IdRef(30),
                Operand::ExecutionMode(spirv::ExecutionMode::LocalSize),
                Operand::LiteralBit32(1),
                Operand::LiteralBit32(1),
                Operand::LiteralBit32(1),
            ],
        )];
        m.types_global_values = vec![
            inst(Op::TypeVoid, None, Some(1), vec![]),
            inst(Op::TypeFunction, None, Some(2), vec![Operand::IdRef(1)]),
            inst(
                Op::TypeInt,
                None,
                Some(3),
                vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
            ),
            inst(
                Op::TypeFloat,
                None,
                Some(4),
                vec![Operand::LiteralBit32(32)],
            ),
            inst(Op::TypeRuntimeArray, None, Some(5), vec![Operand::IdRef(4)]),
            inst(Op::TypeStruct, None, Some(6), vec![Operand::IdRef(5)]),
            inst(
                Op::TypePointer,
                None,
                Some(7),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(6),
                ],
            ),
            inst(
                Op::TypePointer,
                None,
                Some(8),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(4),
                ],
            ),
            inst(Op::TypeBool, None, Some(9), vec![]),
            inst(
                Op::Constant,
                Some(3),
                Some(10),
                vec![Operand::LiteralBit32(0)],
            ),
            inst(Op::ConstantTrue, Some(9), Some(11), vec![]),
            inst(
                Op::Constant,
                Some(3),
                Some(12),
                vec![Operand::LiteralBit32(2)],
            ),
            inst(
                Op::Variable,
                Some(7),
                Some(20),
                vec![Operand::StorageClass(StorageClass::StorageBuffer)],
            ),
            inst(
                Op::Variable,
                Some(7),
                Some(21),
                vec![Operand::StorageClass(StorageClass::StorageBuffer)],
            ),
        ];
        m.annotations = vec![
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(5),
                    Operand::Decoration(spirv::Decoration::ArrayStride),
                    Operand::LiteralBit32(4),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(6),
                    Operand::Decoration(spirv::Decoration::Block),
                ],
            ),
            inst(
                Op::MemberDecorate,
                None,
                None,
                vec![
                    Operand::IdRef(6),
                    Operand::LiteralBit32(0),
                    Operand::Decoration(spirv::Decoration::Offset),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(20),
                    Operand::Decoration(spirv::Decoration::DescriptorSet),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(20),
                    Operand::Decoration(spirv::Decoration::Binding),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(21),
                    Operand::Decoration(spirv::Decoration::DescriptorSet),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(21),
                    Operand::Decoration(spirv::Decoration::Binding),
                    Operand::LiteralBit32(1),
                ],
            ),
        ];
        let mut block = Block::new();
        block.label = Some(inst(Op::Label, None, Some(31), vec![]));
        block.instructions = vec![
            inst(
                Op::InBoundsAccessChain,
                Some(8),
                Some(40),
                vec![Operand::IdRef(20), Operand::IdRef(10), Operand::IdRef(12)],
            ),
            inst(
                Op::InBoundsAccessChain,
                Some(8),
                Some(41),
                vec![Operand::IdRef(21), Operand::IdRef(10), Operand::IdRef(12)],
            ),
            inst(
                Op::Select,
                Some(8),
                Some(42),
                vec![Operand::IdRef(11), Operand::IdRef(41), Operand::IdRef(40)],
            ),
            inst(Op::Load, Some(4), Some(43), vec![Operand::IdRef(42)]),
            inst(Op::Return, None, None, vec![]),
        ];
        let mut func = Function::new();
        func.def = Some(inst(
            Op::Function,
            Some(1),
            Some(30),
            vec![
                Operand::FunctionControl(spirv::FunctionControl::NONE),
                Operand::IdRef(2),
            ],
        ));
        func.end = Some(inst(Op::FunctionEnd, None, None, vec![]));
        func.blocks = vec![block];
        m.functions = vec![func];
        m
    }

    fn build_mixed_uchar_uint_byte_select() -> Module {
        let mut m = Module::new();
        m.header = Some(ModuleHeader::new(60));
        m.capabilities = vec![
            inst(
                Op::Capability,
                None,
                None,
                vec![Operand::Capability(Capability::Shader)],
            ),
            inst(
                Op::Capability,
                None,
                None,
                vec![Operand::Capability(
                    Capability::VariablePointersStorageBuffer,
                )],
            ),
            inst(
                Op::Capability,
                None,
                None,
                vec![Operand::Capability(Capability::Int8)],
            ),
            inst(
                Op::Capability,
                None,
                None,
                vec![Operand::Capability(Capability::StorageBuffer8BitAccess)],
            ),
        ];
        m.memory_model = Some(inst(
            Op::MemoryModel,
            None,
            None,
            vec![
                Operand::AddressingModel(spirv::AddressingModel::Logical),
                Operand::MemoryModel(MemoryModel::GLSL450),
            ],
        ));
        m.entry_points = vec![inst(
            Op::EntryPoint,
            None,
            None,
            vec![
                Operand::ExecutionModel(spirv::ExecutionModel::GLCompute),
                Operand::IdRef(30),
                Operand::LiteralString("main".to_string()),
                Operand::IdRef(20),
                Operand::IdRef(21),
            ],
        )];
        m.execution_modes = vec![inst(
            Op::ExecutionMode,
            None,
            None,
            vec![
                Operand::IdRef(30),
                Operand::ExecutionMode(spirv::ExecutionMode::LocalSize),
                Operand::LiteralBit32(1),
                Operand::LiteralBit32(1),
                Operand::LiteralBit32(1),
            ],
        )];
        m.types_global_values = vec![
            inst(Op::TypeVoid, None, Some(1), vec![]),
            inst(Op::TypeFunction, None, Some(2), vec![Operand::IdRef(1)]),
            inst(
                Op::TypeInt,
                None,
                Some(3),
                vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
            ),
            inst(
                Op::TypeInt,
                None,
                Some(4),
                vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
            ),
            inst(Op::TypeBool, None, Some(5), vec![]),
            inst(Op::TypeRuntimeArray, None, Some(6), vec![Operand::IdRef(4)]),
            inst(Op::TypeStruct, None, Some(7), vec![Operand::IdRef(6)]),
            inst(
                Op::TypePointer,
                None,
                Some(8),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(7),
                ],
            ),
            inst(
                Op::TypePointer,
                None,
                Some(9),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(4),
                ],
            ),
            inst(
                Op::TypeRuntimeArray,
                None,
                Some(10),
                vec![Operand::IdRef(3)],
            ),
            inst(Op::TypeStruct, None, Some(11), vec![Operand::IdRef(10)]),
            inst(
                Op::TypePointer,
                None,
                Some(12),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(11),
                ],
            ),
            inst(
                Op::TypePointer,
                None,
                Some(13),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(3),
                ],
            ),
            inst(
                Op::Constant,
                Some(3),
                Some(14),
                vec![Operand::LiteralBit32(0)],
            ),
            inst(
                Op::Constant,
                Some(3),
                Some(15),
                vec![Operand::LiteralBit32(5)],
            ),
            inst(Op::ConstantTrue, Some(5), Some(16), vec![]),
            inst(
                Op::Variable,
                Some(8),
                Some(20),
                vec![Operand::StorageClass(StorageClass::StorageBuffer)],
            ),
            inst(
                Op::Variable,
                Some(12),
                Some(21),
                vec![Operand::StorageClass(StorageClass::StorageBuffer)],
            ),
        ];
        m.annotations = vec![
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(6),
                    Operand::Decoration(Decoration::ArrayStride),
                    Operand::LiteralBit32(1),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(10),
                    Operand::Decoration(Decoration::ArrayStride),
                    Operand::LiteralBit32(4),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(9),
                    Operand::Decoration(Decoration::ArrayStride),
                    Operand::LiteralBit32(1),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![Operand::IdRef(7), Operand::Decoration(Decoration::Block)],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![Operand::IdRef(11), Operand::Decoration(Decoration::Block)],
            ),
            inst(
                Op::MemberDecorate,
                None,
                None,
                vec![
                    Operand::IdRef(7),
                    Operand::LiteralBit32(0),
                    Operand::Decoration(Decoration::Offset),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::MemberDecorate,
                None,
                None,
                vec![
                    Operand::IdRef(11),
                    Operand::LiteralBit32(0),
                    Operand::Decoration(Decoration::Offset),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(20),
                    Operand::Decoration(Decoration::DescriptorSet),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(20),
                    Operand::Decoration(Decoration::Binding),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(21),
                    Operand::Decoration(Decoration::DescriptorSet),
                    Operand::LiteralBit32(0),
                ],
            ),
            inst(
                Op::Decorate,
                None,
                None,
                vec![
                    Operand::IdRef(21),
                    Operand::Decoration(Decoration::Binding),
                    Operand::LiteralBit32(1),
                ],
            ),
        ];
        let mut block = Block::new();
        block.label = Some(inst(Op::Label, None, Some(31), vec![]));
        block.instructions = vec![
            inst(
                Op::AccessChain,
                Some(9),
                Some(40),
                vec![Operand::IdRef(20), Operand::IdRef(14), Operand::IdRef(14)],
            ),
            inst(
                Op::AccessChain,
                Some(13),
                Some(41),
                vec![Operand::IdRef(21), Operand::IdRef(14), Operand::IdRef(14)],
            ),
            inst(
                Op::Select,
                Some(9),
                Some(42),
                vec![Operand::IdRef(16), Operand::IdRef(40), Operand::IdRef(41)],
            ),
            inst(
                Op::PtrAccessChain,
                Some(9),
                Some(43),
                vec![Operand::IdRef(42), Operand::IdRef(15)],
            ),
            inst(Op::Load, Some(4), Some(44), vec![Operand::IdRef(43)]),
            inst(Op::Return, None, None, vec![]),
        ];
        let mut func = Function::new();
        func.def = Some(inst(
            Op::Function,
            Some(1),
            Some(30),
            vec![
                Operand::FunctionControl(spirv::FunctionControl::NONE),
                Operand::IdRef(2),
            ],
        ));
        func.end = Some(inst(Op::FunctionEnd, None, None, vec![]));
        func.blocks = vec![block];
        m.functions = vec![func];
        m
    }

    #[test]
    fn two_buffer_select_lowers_to_value_domain() {
        let mut m = build_two_buffer_select();
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));

        assert!(matches!(
            m.memory_model.as_ref().unwrap().operands.first(),
            Some(Operand::AddressingModel(spirv::AddressingModel::Logical))
        ));

        let insts = &m.functions[0].blocks[0].instructions;
        for i in insts {
            if i.class.opcode == Op::Select {
                let ty = i.result_type.unwrap();
                assert_eq!(ty, 4, "select must be over values, not pointers");
            }
        }
        let n_loads = insts
            .iter()
            .filter(|i| i.class.opcode == Op::Load && i.result_type == Some(4))
            .count();
        assert_eq!(n_loads, 2);

        let words: Vec<u32> = m.assemble();
        let bytes: Vec<u8> = words.iter().flat_map(|w| w.to_le_bytes()).collect();
        let tmp = std::env::temp_dir().join(format!("m2v_vsel_{}.spv", std::process::id()));
        std::fs::write(&tmp, &bytes).unwrap();
        let out = std::process::Command::new("spirv-val")
            .arg(&tmp)
            .output()
            .expect("spirv-val on PATH");
        let _ = std::fs::remove_file(&tmp);
        assert!(
            out.status.success(),
            "spirv-val failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }

    #[test]
    fn reinterpret_load_through_buffer_select_stays_for_byte_or_address_domain_lowering() {
        let mut module = build_two_buffer_select();
        let load = module.functions[0].blocks[0]
            .instructions
            .iter_mut()
            .find(|instruction| instruction.result_id == Some(43))
            .expect("fixture load");
        load.result_type = Some(3);
        let before = module.assemble();

        assert!(!rewrite_cross_binding_pointer_merges_to_values(&mut module));
        assert_eq!(module.assemble(), before);
    }

    fn block(label: Word, instructions: Vec<Instruction>) -> Block {
        Block { label: Some(inst(Op::Label, None, Some(label), vec![])), instructions }
    }

    fn branch(target: Word) -> Instruction {
        inst(Op::Branch, None, None, vec![Operand::IdRef(target)])
    }

    fn store(ptr: Word) -> Instruction {
        inst(Op::Store, None, None, vec![Operand::IdRef(ptr), Operand::IdRef(44)])
    }

    fn two_buffer_phi() -> Module {
        use Operand::IdRef as Id;
        let mut m = build_two_buffer_select();
        m.types_global_values.push(inst(
            Op::Constant, Some(4), Some(44), vec![Operand::LiteralBit32(7.0f32.to_bits())],
        ));
        let blocks = &mut m.functions[0].blocks;
        let mut tail = blocks[0].instructions.split_off(2);
        tail[0] = inst(Op::Phi, Some(8), Some(42), vec![Id(40), Id(32), Id(41), Id(33)]);
        blocks[0].instructions.extend([
            inst(Op::SelectionMerge, None, None, vec![Id(34), Operand::SelectionControl(spirv::SelectionControl::NONE)]),
            inst(Op::BranchConditional, None, None, vec![Id(11), Id(32), Id(33)]),
        ]);
        blocks.extend([block(32, vec![branch(34)]), block(33, vec![branch(34)]), block(34, tail)]);
        m
    }

    fn assert_edge_loads(m: &Module) {
        let blocks = &m.functions[0].blocks;
        for (arm, ptr) in [(1, 40), (2, 41)] {
            let load = &blocks[arm].instructions[0];
            assert_eq!(load.class.opcode, Op::Load);
            assert_eq!(load.operands, [Operand::IdRef(ptr)]);
        }
        assert!(blocks[3].instructions.iter().any(|i| i.class.opcode == Op::Phi && i.result_type == Some(4)));
    }

    fn assert_local_loads(m: &Module, bi: usize) {
        let blocks = &m.functions[0].blocks;
        let choice = blocks[3].instructions.iter()
            .find(|i| i.class.opcode == Op::Phi && i.result_type == Some(9)).unwrap();
        let ops = &blocks[bi].instructions;
        let pos = ops.iter().position(|i| i.class.opcode == Op::Select).unwrap();
        assert_eq!(ops[pos].operands[0], Operand::IdRef(choice.result_id.unwrap()));
        for (arm, ptr) in [(0, 40), (1, 41)] {
            let load = &ops[pos - 2 + arm];
            assert_eq!(load.class.opcode, Op::Load);
            assert_eq!(load.operands, [Operand::IdRef(ptr)]);
            assert_eq!(ops[pos].operands[arm + 1], Operand::IdRef(load.result_id.unwrap()));
        }
    }

    #[test]
    fn phi_load_before_first_write_still_replays() {
        let mut m = two_buffer_phi();
        m.functions[0].blocks[3].instructions.insert(2, store(40));
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));
        assert_edge_loads(&m);
    }

    #[test]
    fn phi_replay_is_decided_separately_before_and_after_stores() {
        let mut m = two_buffer_phi();
        let ops = &mut m.functions[0].blocks[3].instructions;
        ops.splice(2..2, [store(40), store(41), inst(Op::Load, Some(4), Some(45), vec![Operand::IdRef(42)])]);
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));
        assert_edge_loads(&m);
        assert_local_loads(&m, 3);
        let ops = &m.functions[0].blocks[3].instructions;
        assert_eq!(ops.iter().map(|i| i.class.opcode).collect::<Vec<_>>(),
            [Op::Phi, Op::Phi, Op::Store, Op::Store, Op::Load, Op::Load, Op::Select, Op::Return]);
    }

    #[test]
    fn phi_load_after_intermediate_store_or_loop_backedge_stays_local() {
        use Operand::IdRef as Id;
        for looping in [false, true] {
            let mut m = two_buffer_phi();
            let blocks = &mut m.functions[0].blocks;
            let tail = blocks[3].instructions.split_off(1);
            blocks[3].instructions.push(branch(35));
            if looping {
                // The store after the load in this iteration precedes it in the next.
                blocks.push(block(35, vec![
                    tail[0].clone(), store(40),
                    inst(Op::LoopMerge, None, None, vec![Id(37), Id(36), Operand::LoopControl(spirv::LoopControl::NONE)]),
                    inst(Op::BranchConditional, None, None, vec![Id(11), Id(36), Id(37)]),
                ]));
                blocks.push(block(36, vec![branch(35)]));
                blocks.push(block(37, vec![tail[1].clone()]));
            } else {
                blocks.push(block(35, vec![store(40), branch(36)]));
                blocks.push(block(36, tail));
            }
            assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));
            assert_local_loads(&m, if looping { 4 } else { 5 });
        }
    }

    #[test]
    fn atomic_through_another_chain_blocks_phi_replay() {
        use Operand::IdRef as Id;
        let mut m = two_buffer_phi();
        let ops = &mut m.functions[0].blocks[3].instructions;
        ops.splice(1..1, [
            inst(Op::AccessChain, Some(8), Some(45), vec![Id(20), Id(10), Id(12)]),
            inst(Op::AtomicExchange, Some(4), Some(46), vec![
                Id(45), Operand::IdScope(12), Operand::IdMemorySemantics(10), Id(44),
            ]),
        ]);
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));
        assert_local_loads(&m, 3);
        assert_eq!(m.functions[0].blocks[3].instructions[2].class.opcode, Op::AtomicExchange);
    }

    #[test]
    fn store_to_third_buffer_keeps_unwritten_phi_replay() {
        use Operand::IdRef as Id;
        let mut m = two_buffer_phi();
        m.types_global_values.push(inst(Op::Variable, Some(7), Some(22),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)]));
        m.entry_points[0].operands.push(Id(22));
        for (decoration, value) in [(Decoration::DescriptorSet, 0), (Decoration::Binding, 2)] {
            m.annotations.push(inst(Op::Decorate, None, None,
                vec![Id(22), Operand::Decoration(decoration), Operand::LiteralBit32(value)]));
        }
        m.functions[0].blocks[3].instructions.splice(1..1, [
            inst(Op::AccessChain, Some(8), Some(45), vec![Id(22), Id(10), Id(12)]), store(45),
        ]);
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));
        assert_edge_loads(&m);
    }

    #[test]
    fn late_phi_declines_branch_local_index_without_mutating_module() {
        use Operand::IdRef as Id;
        let mut m = two_buffer_phi();
        let blocks = &mut m.functions[0].blocks;
        let mut chain = blocks[0].instructions.remove(0);
        chain.operands[2] = Id(45);
        blocks[1].instructions.splice(0..0, [
            inst(Op::IAdd, Some(3), Some(45), vec![Id(10), Id(12)]), chain,
        ]);
        blocks[3].instructions.insert(1, store(41));
        let before = m.assemble();
        assert!(!rewrite_cross_binding_pointer_merges_to_values(&mut m));
        assert_eq!(m.assemble(), before);
    }

    #[test]
    fn earlier_select_reads_both_arms_at_the_load() {
        let mut m = build_two_buffer_select();
        m.types_global_values.push(inst(Op::ConstantNull, Some(4), Some(44), vec![]));
        let blocks = &mut m.functions[0].blocks;
        let mut tail = blocks[0].instructions.split_off(3);
        blocks[0].instructions.push(branch(32));
        tail.insert(0, store(41));
        blocks.push(block(32, tail));
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));
        let ops = &m.functions[0].blocks[1].instructions;
        assert_eq!(ops.iter().map(|i| i.class.opcode).collect::<Vec<_>>(),
            [Op::Store, Op::Load, Op::Load, Op::Select, Op::Return]);
    }

    #[test]
    fn pointer_phi_with_post_merge_index_stays_for_psb_lowering() {
        let mut module = build_two_buffer_select();
        let mut entry = Block::new();
        entry.label = Some(inst(Op::Label, None, Some(31), vec![]));
        entry.instructions = vec![inst(
            Op::BranchConditional,
            None,
            None,
            vec![Operand::IdRef(16), Operand::IdRef(32), Operand::IdRef(33)],
        )];
        let mut true_arm = Block::new();
        true_arm.label = Some(inst(Op::Label, None, Some(32), vec![]));
        true_arm.instructions = vec![
            inst(
                Op::AccessChain,
                Some(9),
                Some(40),
                vec![Operand::IdRef(20), Operand::IdRef(14), Operand::IdRef(14)],
            ),
            inst(Op::Branch, None, None, vec![Operand::IdRef(34)]),
        ];
        let mut false_arm = Block::new();
        false_arm.label = Some(inst(Op::Label, None, Some(33), vec![]));
        false_arm.instructions = vec![
            inst(
                Op::AccessChain,
                Some(13),
                Some(41),
                vec![Operand::IdRef(21), Operand::IdRef(14), Operand::IdRef(14)],
            ),
            inst(Op::Branch, None, None, vec![Operand::IdRef(34)]),
        ];
        let mut merge = Block::new();
        merge.label = Some(inst(Op::Label, None, Some(34), vec![]));
        merge.instructions = vec![
            inst(
                Op::Phi,
                Some(9),
                Some(42),
                vec![
                    Operand::IdRef(40),
                    Operand::IdRef(32),
                    Operand::IdRef(41),
                    Operand::IdRef(33),
                ],
            ),
            inst(
                Op::IAdd,
                Some(3),
                Some(45),
                vec![Operand::IdRef(14), Operand::IdRef(15)],
            ),
            inst(
                Op::PtrAccessChain,
                Some(9),
                Some(43),
                vec![Operand::IdRef(42), Operand::IdRef(45)],
            ),
            inst(Op::Load, Some(4), Some(44), vec![Operand::IdRef(43)]),
            inst(Op::Return, None, None, vec![]),
        ];
        module.functions[0].blocks = vec![entry, true_arm, false_arm, merge];
        let before = module.assemble();

        assert!(!rewrite_cross_binding_pointer_merges_to_values(&mut module));
        assert_eq!(module.assemble(), before);
    }

    #[test]
    fn mixed_uchar_uint_pointer_select_replays_uint_arm_as_byte_extract() {
        let mut m = build_mixed_uchar_uint_byte_select();
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));

        let insts = &m.functions[0].blocks[0].instructions;
        assert!(insts
            .iter()
            .all(|inst| inst.class.opcode != Op::Select || inst.result_type != Some(9)));
        assert!(
            insts.iter().any(|inst| inst.class.opcode == Op::UDiv),
            "uint arm must compute scalar element index"
        );
        assert!(
            insts
                .iter()
                .any(|inst| inst.class.opcode == Op::ShiftRightLogical),
            "uint arm must extract the selected byte"
        );
        assert!(
            m.annotations.iter().any(|inst| {
                inst.class.opcode == Op::Decorate
                    && inst.operands
                        == vec![
                            Operand::IdRef(13),
                            Operand::Decoration(Decoration::ArrayStride),
                            Operand::LiteralBit32(4),
                        ]
            }),
            "uint scalar pointer base needs ArrayStride 4"
        );

        let words: Vec<u32> = m.assemble();
        let bytes: Vec<u8> = words.iter().flat_map(|w| w.to_le_bytes()).collect();
        let tmp =
            std::env::temp_dir().join(format!("m2v_vsel_mixed_byte_{}.spv", std::process::id()));
        std::fs::write(&tmp, &bytes).unwrap();
        let out = std::process::Command::new("spirv-val")
            .arg(&tmp)
            .output()
            .expect("spirv-val on PATH");
        let _ = std::fs::remove_file(&tmp);
        assert!(
            out.status.success(),
            "spirv-val failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }

    #[test]
    fn store_through_a_merge_the_invocation_chooses_is_declined() {
        let mut m = build_two_buffer_select();
        m.types_global_values.push(inst(
            Op::Constant,
            Some(4),
            Some(44),
            vec![Operand::LiteralBit32(0)],
        ));
        m.types_global_values.push(inst(
            Op::TypePointer,
            None,
            Some(45),
            vec![
                Operand::StorageClass(StorageClass::Input),
                Operand::IdRef(3),
            ],
        ));
        m.types_global_values.push(inst(
            Op::Variable,
            Some(45),
            Some(46),
            vec![Operand::StorageClass(StorageClass::Input)],
        ));
        let block = &mut m.functions[0].blocks[0];
        block.instructions.retain(|i| i.result_id != Some(43));
        block.instructions.insert(
            0,
            inst(Op::Load, Some(3), Some(47), vec![Operand::IdRef(46)]),
        );
        block.instructions.insert(
            1,
            inst(
                Op::IEqual,
                Some(9),
                Some(48),
                vec![Operand::IdRef(47), Operand::IdRef(10)],
            ),
        );
        for instruction in block.instructions.iter_mut() {
            if instruction.result_id == Some(42) {
                instruction.operands[0] = Operand::IdRef(48);
            }
        }
        let ret_pos = block
            .instructions
            .iter()
            .position(|i| i.class.opcode == Op::Return)
            .unwrap();
        block.instructions.insert(
            ret_pos,
            inst(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(42), Operand::IdRef(44)],
            ),
        );
        let before = m.clone();
        assert!(
            !rewrite_cross_binding_pointer_merges_to_values(&mut m),
            "a store whose arm the invocation chooses must not be replayed in the value domain"
        );
        assert_eq!(
            m.functions[0].blocks[0].instructions.len(),
            before.functions[0].blocks[0].instructions.len(),
            "declining must leave the module untouched"
        );
        assert!(
            m.functions[0].blocks[0]
                .instructions
                .iter()
                .any(|inst| inst.result_id == Some(42)),
            "the pointer select survives for PSB to lower"
        );
    }

    #[test]
    fn store_through_merge_lowers_to_value_domain_rmw() {
        let mut m = build_two_buffer_select();
        m.types_global_values.push(inst(
            Op::Constant,
            Some(4),
            Some(44),
            vec![Operand::LiteralBit32(0)],
        ));
        let block = &mut m.functions[0].blocks[0];
        block.instructions.retain(|i| i.result_id != Some(43));
        let ret_pos = block
            .instructions
            .iter()
            .position(|i| i.class.opcode == Op::Return)
            .unwrap();
        block.instructions.insert(
            ret_pos,
            inst(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(42), Operand::IdRef(44)],
            ),
        );
        assert!(rewrite_cross_binding_pointer_merges_to_values(&mut m));

        let insts = &m.functions[0].blocks[0].instructions;
        assert!(insts
            .iter()
            .all(|inst| { inst.class.opcode != Op::Select || inst.result_type != Some(8) }));
        assert_eq!(
            insts
                .iter()
                .filter(|inst| inst.class.opcode == Op::Store)
                .count(),
            2,
            "one direct RMW store per concrete buffer arm"
        );

        let words: Vec<u32> = m.assemble();
        let bytes: Vec<u8> = words.iter().flat_map(|w| w.to_le_bytes()).collect();
        let tmp = std::env::temp_dir().join(format!("m2v_vstore_{}.spv", std::process::id()));
        std::fs::write(&tmp, &bytes).unwrap();
        let out = std::process::Command::new("spirv-val")
            .arg(&tmp)
            .output()
            .expect("spirv-val on PATH");
        let _ = std::fs::remove_file(&tmp);
        assert!(
            out.status.success(),
            "spirv-val failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }
}

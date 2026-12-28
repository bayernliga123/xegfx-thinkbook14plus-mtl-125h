//! A pointer the emitter cannot model is a private zero variable. The program reaches real memory there, so a
//! read gives a wrong value and a write is lost: refuse both.

use super::*;

/// The loads the emitter answered with a zero. Run before any pass that could forward the zero to its users.
pub(in crate::passes) fn refuse_used_placeholder_loads(ctx: &Ctx) -> Result<(), String> {
    let loads = &ctx.emit_sidecar.placeholder_loads;
    if loads.is_empty() {
        return Ok(());
    }
    let used = used_ids(ctx);
    match loads.iter().find(|(result, _)| used.contains(result)) {
        Some(&(_, pointer)) => Err(refusal(ctx, "Load", pointer, pointer)),
        None => Ok(()),
    }
}

/// Call after the last pass that can put a real pointer back in place of a placeholder.
pub(in crate::passes) fn refuse_placeholder_accesses(ctx: &Ctx) -> Result<(), String> {
    if let Some((pointer, origin)) = ctx.zeroed_placeholder_load {
        return Err(refusal(ctx, "Load", pointer, origin));
    }
    let origins = placeholder_derived_pointers(ctx);
    if origins.is_empty() {
        return Ok(());
    }
    let used = used_ids(ctx);
    for inst in function_instructions(ctx) {
        let pointers: &[usize] = match inst.class.opcode {
            // a load nothing reads may go
            Op::Load if inst.result_id.is_some_and(|result| used.contains(&result)) => &[0],
            Op::ConvertPtrToU if inst.result_id.is_some_and(|result| used.contains(&result)) => &[0],
            // the second operand is the value: a placeholder written to memory is no pointer either
            Op::Store | Op::CopyMemory | Op::CopyMemorySized => &[0, 1],
            Op::CooperativeMatrixLoadKHR | Op::CooperativeMatrixStoreKHR => &[0],
            // `modf` and `frexp` write through a pointer operand
            Op::ExtInst => &[2, 3, 4],
            op if format!("{op:?}").starts_with("Atomic") => &[0],
            _ => &[],
        };
        for &index in pointers {
            let Some(Operand::IdRef(pointer)) = inst.operands.get(index) else {
                continue;
            };
            if let Some(&origin) = origins.get(pointer) {
                return Err(refusal(ctx, &format!("{:?}", inst.class.opcode), *pointer, origin));
            }
        }
    }
    Ok(())
}

fn refusal(ctx: &Ctx, access: &str, pointer: Word, origin: Word) -> String {
    let name = ctx
        .emit_sidecar
        .placeholder_pointers
        .iter()
        .find(|(id, name)| *id == origin && !name.is_empty())
        .map_or_else(String::new, |(_, name)| format!(" (%{})", name.trim_start_matches('%')));
    format!("native emitter: {access} through %{pointer}{name}, an unmodeled pointer placeholder")
}

fn function_instructions(ctx: &Ctx) -> impl Iterator<Item = &Instruction> {
    ctx.module
        .functions
        .iter()
        .flat_map(|function| &function.blocks)
        .flat_map(|block| &block.instructions)
}

/// The values that reach a store, a branch, a return, a call or an atomic. One that only feeds
/// computations nothing reads is not used.
pub(in crate::passes) fn used_ids(ctx: &Ctx) -> HashSet<Word> {
    // may do more than make its result; `modf` and `frexp` are the extended instructions that write
    let has_effect = |inst: &Instruction| {
        inst.result_id.is_none()
            || matches!(inst.class.opcode, Op::FunctionCall | Op::ExtInst)
            || format!("{:?}", inst.class.opcode).starts_with("Atomic")
    };
    let operands = |inst: &Instruction| -> Vec<Word> {
        inst.operands
            .iter()
            .filter_map(|operand| match operand {
                Operand::IdRef(id) => Some(*id),
                _ => None,
            })
            .collect()
    };
    let mut definitions = HashMap::default();
    let mut pending = Vec::new();
    for inst in function_instructions(ctx) {
        match inst.result_id {
            Some(result) if !has_effect(inst) => {
                definitions.insert(result, inst);
            }
            _ => pending.extend(operands(inst)),
        }
    }
    let mut used = HashSet::default();
    while let Some(id) = pending.pop() {
        if used.insert(id) {
            if let Some(inst) = definitions.get(&id) {
                pending.extend(operands(inst));
            }
        }
    }
    used
}

/// Every pointer that may be a placeholder, mapped to the placeholder variable it comes from. One such arm of a
/// merge is enough: the access through the merge is lost on that path.
pub(in crate::passes) fn placeholder_derived_pointers(ctx: &Ctx) -> HashMap<Word, Word> {
    let mut origins: HashMap<Word, Word> = ctx
        .emit_sidecar
        .placeholder_pointers
        .iter()
        .map(|&(id, _)| (id, id))
        .collect();
    if origins.is_empty() {
        return origins;
    }
    let id_of = |operand: &Operand| match operand {
        Operand::IdRef(id) => Some(*id),
        _ => None,
    };
    let functions: HashMap<Word, &Function> = ctx
        .module
        .functions
        .iter()
        .filter_map(|function| Some((function.def.as_ref()?.result_id?, function)))
        .collect();
    loop {
        let before = origins.len();
        for inst in function_instructions(ctx) {
            if inst.class.opcode == Op::FunctionCall {
                let Some(callee) = inst.operands.first().and_then(id_of).and_then(|id| functions.get(&id))
                else {
                    continue;
                };
                for (argument, parameter) in inst.operands.iter().skip(1).zip(&callee.parameters) {
                    if let (Some(&origin), Some(parameter)) =
                        (id_of(argument).and_then(|id| origins.get(&id)), parameter.result_id)
                    {
                        origins.entry(parameter).or_insert(origin);
                    }
                }
                let returned = callee
                    .blocks
                    .iter()
                    .flat_map(|block| &block.instructions)
                    .filter(|inst| inst.class.opcode == Op::ReturnValue)
                    .find_map(|inst| inst.operands.first().and_then(id_of).and_then(|id| origins.get(&id)));
                if let (Some(&origin), Some(result)) = (returned, inst.result_id) {
                    origins.entry(result).or_insert(origin);
                }
                continue;
            }
            let Some(result) = inst.result_id else { continue };
            let tainted = |operand: &Operand| id_of(operand).and_then(|id| origins.get(&id).copied());
            let origin = match inst.class.opcode {
                Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain
                | Op::InBoundsPtrAccessChain | Op::CopyObject | Op::CopyLogical | Op::Bitcast => {
                    inst.operands.first().and_then(tainted)
                }
                Op::Select => inst.operands.iter().skip(1).find_map(tainted),
                Op::Phi => inst.operands.iter().step_by(2).find_map(tainted),
                _ => None,
            };
            if let Some(origin) = origin {
                origins.entry(result).or_insert(origin);
            }
        }
        if origins.len() == before {
            return origins;
        }
    }
}

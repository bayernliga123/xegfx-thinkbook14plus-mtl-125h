//! A null resource id reads and writes a dummy of the image type the shader declares.
//!
//! A texture handle an argument buffer holds is a gpuResourceID whose low 17 bits the shader masks to a bindless heap
//! slot (`BINDLESS_HEAP_SLOTS`). A handle of zero, which Metal apps write for "no texture", lands on slot 0. One slot
//! holds one descriptor per binding, so slot 0 can match only one image dimensionality, while the kernels of a game
//! declare 2D, 2D array, 3D and cube-array images: an image store whose declared dimensionality differs from the
//! descriptor's header is undefined on NVIDIA and walked off the dummy into unmapped memory. When the plugin reserves
//! slots 1..5 for typed dummies (`BINDLESS_DUMMY_SLOT_*`, `TransformOptions::typed_dummy_slots`), every heap access
//! chain's index becomes `index == 0 ? dummy slot of the declared type : index`: a null handle then reads zeros and
//! discards writes for every type, which is what Apple's null resource does.
//! A slot beyond a shorter binding uses the same dummy, including slot zero without typed dummies.
use super::super::Ctx;
use crate::spirv_module::{Instruction, Operand};
use spirv::{Dim, Op};

/// The reserved slot whose dummy has the declared dimensionality. A 1D image reads the 2D dummy (no 1D dummy; the
/// games measured declare none). Texel buffers keep slot 0: their bindings hold buffer views, which have no dimension.
pub(in crate::passes) fn dummy_slot_for(dims: (Dim, bool)) -> Option<u32> {
    use crate::reflect::*;
    Some(match dims {
        (Dim::Dim2D, false) | (Dim::Dim1D, _) => BINDLESS_DUMMY_SLOT_2D,
        (Dim::Dim2D, true) => BINDLESS_DUMMY_SLOT_2D_ARRAY,
        (Dim::Dim3D, _) => BINDLESS_DUMMY_SLOT_3D,
        (Dim::DimCube, false) => BINDLESS_DUMMY_SLOT_CUBE,
        (Dim::DimCube, true) => BINDLESS_DUMMY_SLOT_CUBE_ARRAY,
        _ => return None,
    })
}

/// Runs after every pass that builds heap access chains and before the module's globals are closed.
pub(in crate::passes) fn redirect_zero_heap_slots(ctx: &mut Ctx) {
    use crate::reflect::{BINDLESS_STORAGE_BINDING, BINDLESS_STEXEL_BINDING, BINDLESS_UTEXEL_BINDING};
    let mut targets = Vec::new();
    for &var in ctx.bindless_heap_vars.values() {
        let Some(&(_, dims, _, _)) = ctx.image_array_vars.get(&var) else {
            continue;
        };
        let short = matches!(super::rewrites::descriptor_binding(&ctx.module, var),
            Some(BINDLESS_STORAGE_BINDING | BINDLESS_UTEXEL_BINDING | BINDLESS_STEXEL_BINDING));
        let dummy = if ctx.typed_dummy_slots { dummy_slot_for(dims) } else { None };
        if short || dummy.is_some() {
            targets.push((var, dummy.unwrap_or(0), short));
        }
    }
    if targets.is_empty() {
        return;
    }
    targets.sort_unstable_by_key(|target| target.0);
    let uint_ty = ctx.ty_uint();
    let bool_ty = ctx.ty_bool();
    let zero = ctx.const_uint(0);
    let targets: Vec<_> = targets.into_iter().map(|(var, slot, short)| {
        let limit = short.then(|| ctx.const_uint(crate::reflect::BINDLESS_STORAGE_TEXEL_SLOTS));
        (var, ctx.const_uint(slot), limit)
    }).collect();
    for function_idx in 0..ctx.module.functions.len() {
        let n_blocks = ctx.module.functions[function_idx].blocks.len();
        for block_idx in 0..n_blocks {
            let insts = ctx.module.functions[function_idx].blocks[block_idx]
                .instructions
                .clone();
            let mut out = Vec::with_capacity(insts.len() + 2);
            for mut inst in insts {
                if matches!(inst.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) {
                    if let [Operand::IdRef(var), Operand::IdRef(index)] = inst.operands.as_slice() {
                        if let Some(&(_, dummy, limit)) = targets.iter().find(|(v, _, _)| v == var) {
                            let index = *index;
                            let mut invalid = ctx.module.fresh_id();
                            let (op, bound) = if let Some(limit) = limit {
                                (Op::UGreaterThanEqual, limit)
                            } else {
                                (Op::IEqual, zero)
                            };
                            out.push(Instruction::new(
                                op, Some(bool_ty), Some(invalid), vec![Operand::IdRef(index), Operand::IdRef(bound)],
                            ));
                            if limit.is_some() && dummy != zero {
                                let null = ctx.module.fresh_id();
                                out.push(Instruction::new(Op::IEqual, Some(bool_ty), Some(null),
                                    vec![Operand::IdRef(index), Operand::IdRef(zero)]));
                                let either = ctx.module.fresh_id();
                                out.push(Instruction::new(Op::LogicalOr, Some(bool_ty), Some(either),
                                    vec![Operand::IdRef(invalid), Operand::IdRef(null)]));
                                invalid = either;
                            }
                            let safe = ctx.module.fresh_id();
                            out.push(Instruction::new(
                                Op::Select,
                                Some(uint_ty),
                                Some(safe),
                                vec![
                                    Operand::IdRef(invalid),
                                    Operand::IdRef(dummy),
                                    Operand::IdRef(index),
                                ],
                            ));
                            inst.operands[1] = Operand::IdRef(safe);
                        }
                    }
                }
                out.push(inst);
            }
            ctx.module.functions[function_idx].blocks[block_idx].instructions = out;
        }
    }
}

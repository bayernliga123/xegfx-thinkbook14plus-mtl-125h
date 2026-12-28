//! `[[raster_order_group(n)]]` on textures, buffers and argument-buffer members: one critical section per fragment
//! (SPV_EXT_fragment_shader_interlock) around every access that may need the order. All groups share it.
use crate::fxhash::HashMap;
use crate::spirv_module::{Instruction, Module, Operand};
use spirv::{MemorySemantics, Op, Scope, StorageClass, Word};

const EXTENSION: &str = "SPV_EXT_fragment_shader_interlock";

/// The section begins in the entry block, so once and never under control flow, and ends before every return.
/// Pixel order also covers what Metal asks for with per-sample shading (order per sample).
pub(crate) fn order_raster_groups(module: &mut Module) -> Result<(), String> {
    if module.all_inst_iter().any(|i| i.class.opcode == Op::BeginInvocationInterlockEXT) {
        return Ok(()); // an imageblock function has its section already
    }
    let entry_id = module
        .entry_points
        .first()
        .and_then(|entry| match entry.operands.get(1) {
            Some(Operand::IdRef(id)) => Some(*id),
            _ => None,
        })
        .ok_or("raster order group: no entry point")?;
    let entry = module
        .functions
        .iter()
        .position(|f| f.def.as_ref().and_then(|d| d.result_id) == Some(entry_id))
        .ok_or("raster order group: no entry function")?;
    let shared = shared_pointers(module);
    let access = |i: &Instruction| is_access(i, &shared);
    if !module.functions[entry].blocks.iter().flat_map(|b| &b.instructions).any(access) {
        return Ok(());
    }

    let first = module.functions[entry].blocks.first().ok_or("raster order group: empty entry function")?;
    // No access in the entry block: before its merge instruction and terminator.
    let begin = first.instructions.iter().position(|i| access(i) || is_block_end(i.class.opcode)).unwrap_or(0);

    // A thread whose fragments are all discarded jumps over the end of the section, which waits for its writes.
    let demotes = module.all_inst_iter().any(|i| i.class.opcode == Op::DemoteToHelperInvocation);
    let barrier = demotes.then(|| {
        let scope = uint_constant(module, Scope::Device as u32);
        let semantics = MemorySemantics::ACQUIRE_RELEASE | MemorySemantics::UNIFORM_MEMORY | MemorySemantics::IMAGE_MEMORY;
        let semantics = uint_constant(module, semantics.bits());
        plain(Op::MemoryBarrier, vec![Operand::IdScope(scope), Operand::IdMemorySemantics(semantics)])
    });
    for (fi, function) in module.functions.iter_mut().enumerate() {
        for (bi, block) in function.blocks.iter_mut().enumerate() {
            let old = std::mem::take(&mut block.instructions);
            for (ii, instruction) in old.into_iter().enumerate() {
                let at_begin = (fi, bi) == (entry, 0);
                if at_begin && ii == begin {
                    block.instructions.push(plain(Op::BeginInvocationInterlockEXT, vec![]));
                }
                match instruction.class.opcode {
                    Op::DemoteToHelperInvocation if !at_begin || ii > begin => {
                        block.instructions.extend(barrier.clone());
                    }
                    Op::Return | Op::Kill | Op::TerminateInvocation if fi == entry => {
                        block.instructions.push(plain(Op::EndInvocationInterlockEXT, vec![]));
                    }
                    _ => {}
                }
                block.instructions.push(instruction);
            }
        }
    }

    module.capabilities.push(plain(
        Op::Capability,
        vec![Operand::Capability(spirv::Capability::FragmentShaderPixelInterlockEXT)],
    ));
    module.extensions.push(plain(Op::Extension, vec![Operand::LiteralString(EXTENSION.to_string())]));
    module.execution_modes.push(plain(
        Op::ExecutionMode,
        vec![
            Operand::IdRef(entry_id),
            Operand::ExecutionMode(spirv::ExecutionMode::PixelInterlockOrderedEXT),
        ],
    ));
    Ok(())
}

fn plain(op: Op, operands: Vec<Operand>) -> Instruction {
    Instruction::new(op, None, None, operands)
}

fn is_block_end(op: Op) -> bool {
    matches!(
        op,
        Op::SelectionMerge
            | Op::LoopMerge
            | Op::Branch
            | Op::BranchConditional
            | Op::Switch
            | Op::Return
            | Op::Kill
            | Op::TerminateInvocation
            | Op::Unreachable
    )
}

/// Every pointer value, and whether other fragments may write what it points to.
fn shared_pointers(module: &Module) -> HashMap<Word, bool> {
    let types: HashMap<Word, bool> = module
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::TypePointer)
        .filter_map(|i| match i.operands.first() {
            Some(Operand::StorageClass(class)) => Some((
                i.result_id?,
                !matches!(
                    class,
                    StorageClass::Function
                        | StorageClass::Private
                        | StorageClass::Input
                        | StorageClass::Output
                        | StorageClass::PushConstant
                        | StorageClass::Uniform
                        | StorageClass::UniformConstant
                ),
            )),
            _ => None,
        })
        .collect();
    module
        .all_inst_iter()
        .filter_map(|i| Some((i.result_id?, *types.get(&i.result_type?)?)))
        .collect()
}

fn is_access(i: &Instruction, shared: &HashMap<Word, bool>) -> bool {
    match i.class.opcode {
        Op::FunctionCall
        | Op::ImageRead
        | Op::ImageWrite
        | Op::ImageFetch
        | Op::ImageTexelPointer
        | Op::ImageSparseRead
        | Op::ImageSparseFetch
        | Op::ImageSampleImplicitLod
        | Op::ImageSampleExplicitLod
        | Op::ImageSampleDrefImplicitLod
        | Op::ImageSampleDrefExplicitLod
        | Op::ImageGather
        | Op::ImageDrefGather
        | Op::ImageSparseSampleImplicitLod
        | Op::ImageSparseSampleExplicitLod
        | Op::ImageSparseSampleDrefImplicitLod
        | Op::ImageSparseSampleDrefExplicitLod
        | Op::ImageSparseGather
        | Op::ImageSparseDrefGather => true,
        // Loads, stores, copies and atomics: whatever takes a pointer, address arithmetic aside.
        Op::AccessChain
        | Op::InBoundsAccessChain
        | Op::PtrAccessChain
        | Op::InBoundsPtrAccessChain
        | Op::CopyObject
        | Op::Bitcast
        | Op::ConvertPtrToU
        | Op::Select
        | Op::Phi
        | Op::ArrayLength => false,
        _ => i.operands.iter().any(|operand| match operand {
            Operand::IdRef(id) => shared.get(id).copied().unwrap_or(false),
            _ => false,
        }),
    }
}

fn uint_constant(module: &mut Module, value: u32) -> Word {
    let find = |module: &Module, op: Op, ty: Option<Word>, operands: &[Operand]| {
        module
            .types_global_values
            .iter()
            .find(|i| i.class.opcode == op && i.result_type == ty && i.operands == operands)
            .and_then(|i| i.result_id)
    };
    let mut find_or_add = |op: Op, ty: Option<Word>, operands: Vec<Operand>| {
        find(module, op, ty, &operands).unwrap_or_else(|| {
            let id = module.fresh_id();
            module.types_global_values.push(Instruction::new(op, ty, Some(id), operands));
            id
        })
    };
    let uint = find_or_add(Op::TypeInt, None, vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)]);
    find_or_add(Op::Constant, Some(uint), vec![Operand::LiteralBit32(value)])
}

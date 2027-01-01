//! Materializes the element loads of an `array<sampler, N>` entry parameter.
//!
//! Apple's AIR passes `array<sampler, N>` byval, as `[N x ptr addrspace(2)]`, and the shader
//! selects one element with a constant index before handing it to `air.sample_*`:
//!
//! ```text
//!   %slot = getelementptr inbounds [2 x ptr addrspace(2)], ptr %samps, i32 0, i32 1
//!   %s = load ptr addrspace(2), ptr %slot
//! ```
//!
//! Every element is its own descriptor at its own sampler index, so the parameter is declared as
//! one `OpTypeSampler` variable per element at consecutive bindings, matching the plugin's layout.
//! The emitter does not model a loaded sampler-state pointer, so it hands the value over as an
//! opaque placeholder and records what it was: a `LocalPointerFieldLoad` naming the array root
//! (element 0's variable) and the constant element index.
//!
//! This pass turns each of those facts into the load Vulkan wants: an `OpLoad` of that element's
//! sampler variable. The placeholder keeps its result id, so every existing use stays valid and
//! the sampling intrinsic sees a sampler value.
//!
//! A dynamic selection instead reads a heap slot from the stage's address table.
//! The regular count-one bindings cannot be indexed as a descriptor array.

use crate::spirv_module::Instruction;
use crate::spirv_module::Operand;
use spirv::{Op, Word};

use crate::fxhash::HashMap;

use super::retire_dead_pointer_projections;
use super::super::Ctx;

pub(crate) fn materialize_sampler_array_loads(ctx: &mut Ctx, entry_idx: usize) -> Result<(), String> {
    if ctx.sampler_array_vars.is_empty() {
        return Ok(());
    }

    // element load -> the sampler variable of that element; an index past the declared length is
    // left alone, so the placeholder fails the module loudly instead of sampling another binding
    let mut rewrites: HashMap<Word, Word> = HashMap::default();
    for fact in &ctx.emit_sidecar.local_pointer_field_loads {
        let Some(elements) = ctx.sampler_array_vars.get(&fact.root) else {
            continue;
        };
        let Some(element) = fixed_array_element(&fact.indices) else {
            continue;
        };
        if let Some(var) = elements.get(element as usize) {
            rewrites.insert(fact.id, *var);
        }
    }
    let dynamic: Vec<_> = ctx.emit_sidecar.local_pointer_dynamic_field_loads.iter()
        .filter(|f| f.prefix.is_empty() && (f.suffix.is_empty() || f.suffix.as_slice() == [0]))
        .map(|f| (f.id, f.root, f.index))
        .chain(ctx.emit_sidecar.buffer_pointer_dynamic_field_loads.iter()
            .filter(|f| f.byte_offset == 0)
            .map(|f| (f.id, f.root, f.index)))
        .filter(|(_, root, _)| ctx.sampler_array_vars.contains_key(root))
        .collect();
    let mut preludes = HashMap::default();
    if !dynamic.is_empty() {
        let types = super::texture_array::result_types(ctx, entry_idx);
        let uint = ctx.ty_uint();
        let sty = ctx.ty_sampler();
        let ptr_ty = ctx.ty_ptr(spirv::StorageClass::UniformConstant, sty);
        let heap = crate::passes::stage_input::bindless_sampler_heap_var(ctx);
        for (id, root, idx) in dynamic {
            let base = crate::passes::air_calls::descriptor_binding(ctx, root)
                .and_then(|b| b.checked_sub(ctx.descriptor_layout.samplers.start))
                .ok_or("dynamic sampler array has no Metal binding")?;
            let count = ctx.sampler_array_vars[&root].len() as u32;
            let mut out = Vec::new();
            let index = super::texture_array::array_index_as_uint(ctx, idx, &types, &mut out)
                .ok_or("dynamic sampler array requires an integer index")?;
            let clamped = ctx.module.fresh_id();
            out.push(Instruction::new(Op::ExtInst, Some(uint), Some(clamped), vec![
                Operand::IdRef(ctx.glsl()),
                Operand::LiteralExtInstInteger(spirv::GlslStd450Op::UMin as u32),
                Operand::IdRef(index), Operand::IdRef(ctx.const_uint(count - 1)),
            ]));
            let cell = ctx.module.fresh_id();
            out.push(Instruction::new(Op::IAdd, Some(uint), Some(cell), vec![
                Operand::IdRef(ctx.const_uint(super::TEXTURE_INDEX_BASE + base)),
                Operand::IdRef(clamped),
            ]));
            ctx.sampler_array_cells.insert(id, cell);
            let slot = super::load_table_high(ctx, cell, "nvmtl.sampler-array", &mut out)?;
            let ptr = ctx.module.fresh_id();
            out.push(Instruction::new(Op::AccessChain, Some(ptr_ty), Some(ptr),
                vec![Operand::IdRef(heap), Operand::IdRef(slot)]));
            rewrites.insert(id, ptr);
            preludes.insert(id, out);
        }
    }
    if rewrites.is_empty() {
        return Ok(());
    }

    let sty = ctx.ty_sampler();
    let consumed: Vec<Word> = rewrites.keys().copied().collect();

    let func = &mut ctx.module.functions[entry_idx];
    for blk in func.blocks.iter_mut() {
        let mut rebuilt: Vec<Instruction> =
            Vec::with_capacity(blk.instructions.len() + rewrites.len());
        for inst in blk.instructions.drain(..) {
            if let Some(id) = inst.result_id {
                if let Some(var) = rewrites.remove(&id) {
                    if let Some(out) = preludes.remove(&id) {
                        rebuilt.extend(out);
                    }
                    let mut load = inst;
                    load.class.opcode = Op::Load;
                    load.result_type = Some(sty);
                    load.operands = vec![Operand::IdRef(var)].into();
                    rebuilt.push(load);
                    continue;
                }
            }
            rebuilt.push(inst);
        }
        blk.instructions = rebuilt;
    }

    ctx.emit_sidecar
        .local_pointer_field_loads
        .retain(|fact| !consumed.contains(&fact.id));

    ctx.emit_sidecar.local_pointer_dynamic_field_loads.retain(|f| !consumed.contains(&f.id));
    ctx.emit_sidecar.buffer_pointer_dynamic_field_loads.retain(|f| !consumed.contains(&f.id));
    let roots = ctx.sampler_array_vars.keys().copied().collect::<Vec<_>>();
    retire_dead_pointer_projections(ctx, entry_idx, roots);
    Ok(())
}

/// The element a byval `[N x ptr addrspace(2)]` projection selects, as the emitter reduces it.
fn fixed_array_element(indices: &[u32]) -> Option<u32> {
    match indices {
        [element] | [element, 0] => Some(*element),
        _ => None,
    }
}

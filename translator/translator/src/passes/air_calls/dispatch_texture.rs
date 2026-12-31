use super::*;

pub(in crate::passes) fn lower_air_calls(ctx: &mut Ctx, entry_idx: usize) -> Result<(), String> {
    lower_agx_emask_memory_calls(ctx, entry_idx)?;
    lower_imageblock_block_copies(ctx, entry_idx)?;

    let names = air_names(&ctx.module);
    let v4 = ctx.ty_vecf(4);
    record_read_sampler_values(ctx, entry_idx, &names);

    let n_blocks = ctx.module.functions[entry_idx].blocks.len();
    ctx.air_call_body = Some(crate::passes::AirCallBody {
        function: entry_idx,
        dominance: crate::passes::spirv_cfg::BlockDominance::of(
            &ctx.module.functions[entry_idx].blocks,
        ),
    });
    plan_mat8_nv_phis(ctx, entry_idx, &names);
    plan_mat8_fusion(ctx, entry_idx, &names);
    let sampler_selects = sampler_select_defs(ctx, entry_idx);
    let unread = unread_samples(ctx, entry_idx, &names);
    for bi in 0..n_blocks {
        if !ctx.module.functions[entry_idx].blocks[bi]
            .instructions
            .iter()
            .any(|inst| inst.class.opcode == Op::FunctionCall)
        {
            continue;
        }
        ctx.air_call_block = bi;
        let mut new_insts: Vec<Instruction> = Vec::with_capacity(
            ctx.module.functions[entry_idx].blocks[bi].instructions.len(),
        );
        let insts = ctx.module.functions[entry_idx].blocks[bi]
            .instructions
            .clone();
        for inst in insts {
            if inst.class.opcode != Op::FunctionCall {
                new_insts.push(inst);
                continue;
            }
            let callee = match inst.operands.first() {
                Some(Operand::IdRef(c)) => *c,
                _ => {
                    new_insts.push(inst);
                    continue;
                }
            };
            let Some(name) = names.get(&callee) else {
                new_insts.push(inst);
                continue;
            };
            let args: Vec<Word> = inst.operands[1..]
                .iter()
                .filter_map(|o| match o {
                    Operand::IdRef(r) => Some(*r),
                    _ => None,
                })
                .collect();
            let res = inst.result_id;
            let rty = inst.result_type;
            if res.is_some_and(|res| unread.contains(&res)) {
                continue;
            }

            if let Err(error) = refuse_texture_from_unforwarded_field(ctx, name, &args) {
                ctx.air_call_body = None;
                return Err(error);
            }
            let lowered = match lower_sampling_call(ctx, name, res, rty, &args, v4, &sampler_selects, &mut HashMap::default()) {
                Ok(lowered) => lowered,
                Err(error) => {
                    ctx.air_call_body = None;
                    return Err(error);
                }
            };
            new_insts.extend(lowered);
        }
        ctx.module.functions[entry_idx].blocks[bi].instructions = new_insts;
    }
    insert_after_defs(ctx, entry_idx);
    if let Err(error) = emit_mat8_nv_phis(ctx, entry_idx) {
        ctx.air_call_body = None;
        return Err(error);
    }
    if let Err(error) = fuse_mat8_coopmat_phis(ctx, entry_idx) {
        ctx.air_call_body = None;
        return Err(error);
    }
    ctx.air_call_body = None;
    Ok(())
}

/// Places each queued group of instructions next to the definition of its anchor: a phi beside the anchor phi, other
/// code after it (after all phis, or all variables). An anchor with no instruction in the body is a global.
fn insert_after_defs(ctx: &mut Ctx, entry_idx: usize) {
    for (anchor, instructions) in std::mem::take(&mut ctx.after_def) {
        let blocks = &mut ctx.module.functions[entry_idx].blocks;
        let (block, mut at) = blocks
            .iter()
            .enumerate()
            .find_map(|(block, b)| {
                let at = b.instructions.iter().position(|i| i.result_id == Some(anchor))?;
                Some((block, at + 1))
            })
            .unwrap_or((0, 0));
        let body = &mut blocks[block].instructions;
        if instructions.first().is_some_and(|i| i.class.opcode != Op::Phi) {
            while body.get(at).is_some_and(|i| matches!(i.class.opcode, Op::Phi | Op::Variable)) {
                at += 1;
            }
        }
        body.splice(at..at, instructions);
    }
}

/// Sample calls whose result nothing reads. They do nothing, and their sampler may be an argument that a function
/// constant switched off: `chosen_sampler` samples through every candidate before the constant picks one.
fn unread_samples(ctx: &Ctx, entry_idx: usize, names: &HashMap<Word, String>) -> HashSet<Word> {
    let body = || ctx.module.functions[entry_idx].blocks.iter().flat_map(|block| &block.instructions);
    let mut unread: HashSet<Word> = body()
        .filter(|inst| inst.class.opcode == Op::FunctionCall)
        .filter(|inst| {
            matches!(inst.operands.first(), Some(Operand::IdRef(callee))
                if names.get(callee).is_some_and(|name| {
                    ["air.sample_", "air.gather_", "air.calculate_"].iter().any(|call| name.starts_with(call))
                }))
        })
        .filter_map(|inst| inst.result_id)
        .collect();
    if !unread.is_empty() {
        for operand in body().flat_map(|inst| &inst.operands) {
            if let Operand::IdRef(id) = operand {
                unread.remove(id);
            }
        }
    }
    unread
}

/// `select cond, samplerA, samplerB` results of the function, by result id. A shader that picks one of two runtime
/// samplers with a condition (a filtering mode held in a constant) leaves the choice as a select of sampler values, which
/// Vulkan cannot sample through.
fn sampler_select_defs(ctx: &Ctx, entry_idx: usize) -> HashMap<Word, (Word, Word, Word)> {
    let mut defs = HashMap::default();
    for block in &ctx.module.functions[entry_idx].blocks {
        for inst in &block.instructions {
            if inst.class.opcode != Op::Select {
                continue;
            }
            if let (
                Some(result),
                [Operand::IdRef(cond), Operand::IdRef(a), Operand::IdRef(b)],
            ) = (inst.result_id, inst.operands.as_slice())
            {
                defs.insert(result, (*cond, *a, *b));
            }
        }
    }
    defs
}

/// A call that samples or gathers through a sampler chosen by a select runs once per candidate sampler and keeps the
/// result of the chosen one: both reads are side-effect free, and the choice is the original condition.
fn lower_sampling_call(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
    v4: Word,
    selects: &HashMap<Word, (Word, Word, Word)>,
    samples_by_sampler: &mut HashMap<Word, Option<Word>>,
) -> Result<Vec<Instruction>, String> {
    let samples = name.starts_with("air.sample_") || name.starts_with("air.gather_");
    if let (true, Some(res), Some(rty), Some(&sampler)) = (samples, res, rty, args.get(1)) {
        if let Some(&(cond, when_true, when_false)) = selects.get(&sampler) {
            let sty = ctx.ty_sampler();
            let is_sampler = |ctx: &Ctx, v: Word| {
                value_result_type(ctx, v) == Some(sty) || selects.contains_key(&v)
            };
            if is_sampler(ctx, when_true) && is_sampler(ctx, when_false) {
                // The texture, coordinates and sampling mode are fixed for this call only.
                samples_by_sampler.insert(sampler, None);
                let mut out = Vec::new();
                let mut sample = |arm| -> Result<Word, String> {
                    if let Some(id) = samples_by_sampler.get(&arm) {
                        return id.ok_or_else(|| "cyclic sampler select".to_string());
                    }
                    let id = ctx.module.fresh_id();
                    let mut args = args.to_vec();
                    args[1] = arm;
                    out.extend(lower_sampling_call(ctx, name, Some(id), Some(rty), &args, v4, selects, samples_by_sampler)?);
                    samples_by_sampler.insert(arm, Some(id));
                    Ok(id)
                };
                let first = sample(when_true)?;
                let second = sample(when_false)?;
                out.push(Instruction::new(
                    Op::Select,
                    Some(rty),
                    Some(res),
                    vec![Operand::IdRef(cond), Operand::IdRef(first), Operand::IdRef(second)],
                ));
                return Ok(out);
            }
        }
    }
    lower_one(ctx, name, res, rty, args, v4)
}

/// A texture a call samples, gathers, reads or writes that came out of a field of a local object as a placeholder.
///
/// An operand that resolves to no image is read as a texture the shader never bound, and the call folds to zero (a read) or
/// to nothing (a write). That is true of a handle Metal itself left null, and false of a handle the emitter could not see
/// through: a helper that was not inlined reads the texture address out of the object its caller filled, and when the
/// caller's stores were not matched to the helper's loads the same fold hides a texture that is bound. The whole shader then
/// draws nothing and no error says why (a terminal with its background and no text). Facts recorded for such a load say
/// where the placeholder came from, so a call whose texture operand is one is refused, with the words the inline retry
/// looks for; the retry inlines the helper and forwards the fields, and the call is lowered again from the text it makes.
fn handle_is_variant_absent_texture(ctx: &Ctx, handle: Word, img: Word) -> bool {
    if operand_is_variant_absent_texture(ctx, img) {
        return true;
    }
    let mut current = handle;
    for _ in 0..8 {
        if operand_is_variant_absent_texture(ctx, current)
            || ctx.emit_sidecar.local_pointer_field_loads.iter().any(|fact| {
                fact.id == current && ctx.variant_absent_texture_values.contains(&fact.root)
            })
            || ctx
                .emit_sidecar
                .local_pointer_dynamic_field_loads
                .iter()
                .any(|fact| {
                    fact.id == current && ctx.variant_absent_texture_values.contains(&fact.root)
                })
        {
            return true;
        }
        let Some(inst) = value_inst(ctx, current) else {
            break;
        };
        if inst.class.opcode == Op::CopyObject {
            if let Some(Operand::IdRef(source)) = inst.operands.first() {
                current = *source;
                continue;
            }
        }
        break;
    }
    false
}

fn refuse_texture_from_unforwarded_field(
    ctx: &Ctx,
    name: &str,
    args: &[Word],
) -> Result<(), String> {
    let is_size_or_prop_query = is_image_size_query(name)
        || name.starts_with("air.get_num_mip_levels_texture")
        || name.starts_with("air.get_num_mip_levels_depth")
        || crate::air_intrinsics::is_image_sample_count_query(name);
    let is_null_query = name.starts_with("air.is_null_texture");
    let Some(&handle) = args.first() else {
        return Ok(());
    };
    let facts = &ctx.emit_sidecar;
    let from_buffer = |id| {
        argument_texture_slot(ctx, id).is_some()
            || facts.buffer_pointer_field_loads.iter().any(|f| f.id == id)
            || facts.buffer_pointer_dynamic_field_loads.iter().any(|f| f.id == id)
    };
    let needs_image = crate::air_intrinsics::needs_texture_image(name);
    if !needs_image && !is_null_query {
        if (ctx.image_dims.contains_key(&handle)
            || ((name.contains("texture") || name.contains("depth")) && from_buffer(handle)))
            && !crate::air_intrinsics::air_image_intrinsic(name)
        {
            return Err(format!("{name}: unsupported AIR call on texture handle %{handle}"));
        }
        return Ok(());
    }
    if needs_image && intrinsic_texture_shape(name).is_none() {
        return Err(format!("{name}: unsupported texture shape for operand %{handle}"));
    }
    if let Some(&dims) = ctx.image_dims.get(&handle) {
        if name.starts_with("air.read_") && name.contains("_2d_ms")
            && (intrinsic_texture_shape(name) != Some(dims) || !image_value_is_multisampled(ctx, handle))
        {
            return Err(format!("{name}: texture %{handle} does not match the multisample/array ABI"));
        }
    }
    let img = resolve_image_value(ctx, handle);
    if handle_is_variant_absent_texture(ctx, handle, img) {
        return Ok(());
    }
    // A recorded buffer load cannot be replaced by zero or by an unrelated in-scope image.
    if needs_image
        && (from_buffer(handle) || from_buffer(img))
        && image_type_from_value_or_pointer(ctx, img).is_none()
    {
        return Err(format!("{name}: unresolved argument-buffer texture handle %{handle}"));
    }
    if !facts.local_pointer_field_loads.iter().any(|fact| fact.id == handle)
        || !texture_operand_is_absent(ctx, img)
    {
        return Ok(());
    }
    let recoverable = if is_null_query {
        false
    } else if is_size_or_prop_query {
        recovered_image_for_private_operand(ctx, img, name, ImageOperandUse::Query).is_some()
    } else {
        [
            ImageOperandUse::Sampled,
            ImageOperandUse::Storage,
            ImageOperandUse::Query,
        ]
        .into_iter()
        .any(|use_as| recovered_image_for_private_operand(ctx, img, name, use_as).is_some())
    };
    if recoverable {
        return Ok(());
    }
    Err(format!(
        "{name}: the texture operand is a pointer placeholder for a field of a local object whose store was not \
         forwarded to the load; folding the call to zero would hide a texture that may be bound"
    ))
}

fn record_read_sampler_values(ctx: &mut Ctx, entry_idx: usize, names: &HashMap<Word, String>) {
    ctx.read_sampler_values = ctx.module.functions[entry_idx]
        .blocks
        .iter()
        .flat_map(|block| &block.instructions)
        .filter(|inst| inst.class.opcode == Op::FunctionCall)
        .filter(|inst| {
            matches!(inst.operands.first(), Some(Operand::IdRef(callee))
                if names.get(callee).is_some_and(|name| name == "air.get_read_sampler"))
        })
        .filter_map(|inst| inst.result_id)
        .collect();
}

pub(in crate::passes) fn lower_fence_texture(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 1 {
        return Err(format!("{name} expects 1 operand"));
    }
    if res.is_some() || rty.is_some() {
        return Err(format!("{name} unexpectedly has a result"));
    }
    let scope = ctx.const_uint(Scope::Device as u32);
    let semantics =
        ctx.const_uint((MemorySemantics::ACQUIRE_RELEASE | MemorySemantics::IMAGE_MEMORY).bits());
    Ok(vec![Instruction::new(
        Op::MemoryBarrier,
        None,
        None,
        vec![
            Operand::IdScope(scope),
            Operand::IdMemorySemantics(semantics),
        ],
    )])
}

pub(in crate::passes) fn lower_atomic_global_store_i32(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 5 {
        return Err(format!("{name} expects 5 operands"));
    }
    if res.is_some() || rty.is_some() {
        return Err(format!("{name} unexpectedly has a result"));
    }
    let mut out = Vec::new();
    let ptr = atomic_i32_pointer(ctx, args[0], &mut out);
    let scope = ctx.const_uint(Scope::Device as u32);
    let semantics = ctx.const_uint(MemorySemantics::RELAXED.bits());
    out.push(Instruction::new(
        Op::AtomicStore,
        None,
        None,
        vec![
            Operand::IdRef(ptr),
            Operand::IdScope(scope),
            Operand::IdMemorySemantics(semantics),
            Operand::IdRef(args[1]),
        ],
    ));
    Ok(out)
}

pub(in crate::passes) fn lower_atomic_integer_rmw(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 5 {
        return Err(format!("{name} expects 5 operands"));
    }
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    let scope_kind = if name.starts_with("air.atomic.local.") {
        Scope::Workgroup
    } else {
        Scope::Device
    };
    let op = match name {
        "air.atomic.local.max.s.i32" => Op::AtomicSMax,
        "air.atomic.global.max.u.i32" | "air.atomic.local.max.u.i32" => Op::AtomicUMax,
        "air.atomic.local.min.s.i32" => Op::AtomicSMin,
        "air.atomic.local.min.u.i32" => Op::AtomicUMin,
        "air.atomic.global.and.u.i32"
        | "air.atomic.local.and.u.i32"
        | "air.atomic.global.and.s.i32" => Op::AtomicAnd,
        "air.atomic.global.or.u.i32"
        | "air.atomic.local.or.u.i32"
        | "air.atomic.global.or.s.i32" => Op::AtomicOr,
        "air.atomic.global.xor.u.i32"
        | "air.atomic.local.xor.u.i32"
        | "air.atomic.global.xor.s.i32" => Op::AtomicXor,
        "air.atomic.global.xchg.i32" | "air.atomic.local.xchg.i32" => Op::AtomicExchange,
        _ => return Err(format!("unhandled integer atomic call {name}")),
    };
    let mut out = Vec::new();
    let ptr = atomic_i32_pointer(ctx, args[0], &mut out);
    let scope = ctx.const_uint(scope_kind as u32);
    let semantics = ctx.const_uint(MemorySemantics::RELAXED.bits());
    out.push(Instruction::new(
        op,
        Some(rty),
        Some(res),
        vec![
            Operand::IdRef(ptr),
            Operand::IdScope(scope),
            Operand::IdMemorySemantics(semantics),
            Operand::IdRef(args[1]),
        ],
    ));
    Ok(out)
}

fn is_srgb_packed_format(name: &str) -> bool {
    name.contains(".srgb")
}

fn packed_format(name: &str) -> Option<(GLSLstd450, GLSLstd450, u32)> {
    use GLSLstd450 as G;

    if name.contains("unorm4x8") {
        Some((G::PackUnorm4x8, G::UnpackUnorm4x8, 4))
    } else if name.contains("snorm4x8") {
        Some((G::PackSnorm4x8, G::UnpackSnorm4x8, 4))
    } else if name.contains("unorm2x16") {
        Some((G::PackUnorm2x16, G::UnpackUnorm2x16, 2))
    } else if name.contains("snorm2x16") {
        Some((G::PackSnorm2x16, G::UnpackSnorm2x16, 2))
    } else if name.contains("half2x16") {
        Some((G::PackHalf2x16, G::UnpackHalf2x16, 2))
    } else {
        None
    }
}

pub(in crate::passes) fn lower_pack(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if name.starts_with("air.pack.unorm.rgb565") {
        return lower_pack_rgb565(ctx, name, res, rty, args);
    }
    if name.starts_with("air.pack.unorm.rgb10a2") || name.starts_with("air.pack.snorm.rgb10a2") {
        return lower_pack_rgb10a2(ctx, name, res, rty, args);
    }
    if is_srgb_packed_format(name) {
        return lower_pack_srgb4x8(ctx, name, res, rty, args);
    }
    let (pack_op, _, _) =
        packed_format(name).ok_or_else(|| format!("unhandled pack intrinsic: {name}"))?;
    let mut out = Vec::new();
    let mut pack_arg = args[0];
    if let Some(arg_ty) = value_result_type(ctx, args[0]) {
        let float_ty = float_equivalent(ctx, arg_ty);
        if float_ty != arg_ty {
            pack_arg = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::FConvert,
                Some(float_ty),
                Some(pack_arg),
                vec![Operand::IdRef(args[0])],
            ));
        }
    }
    out.push(Instruction::new(
        Op::ExtInst,
        Some(rty),
        Some(res),
        vec![
            Operand::IdRef(ctx.glsl()),
            Operand::LiteralExtInstInteger(pack_op as u32),
            Operand::IdRef(pack_arg),
        ],
    ));
    Ok(out)
}

fn srgb_transfer(ctx: &mut Ctx, out: &mut Vec<Instruction>, value: Word, encode: bool) -> Word {
    let v4 = ctx.ty_vecf(4);
    let v4bool = ctx.ty_vec_bool(4);
    let ext = ctx.glsl();
    let splat = |ctx: &mut Ctx, out: &mut Vec<Instruction>, x: f32| {
        let scalar = ctx.const_float(x);
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeConstruct,
            Some(v4),
            Some(id),
            vec![Operand::IdRef(scalar); 4],
        ));
        id
    };
    let (edge, linear_scale, exponent, offset, gain) = if encode {
        (0.0031308, 12.92, 1.0 / 2.4, 0.055, 1.055)
    } else {
        (0.04045, 12.92, 2.4, 0.055, 1.055)
    };
    let edge = splat(ctx, out, edge);
    let scale = splat(ctx, out, linear_scale);
    let exponent = splat(ctx, out, exponent);
    let offset = splat(ctx, out, offset);
    let gain = splat(ctx, out, gain);

    let emit = |ctx: &mut Ctx, out: &mut Vec<Instruction>, op: Op, a: Word, b: Word| {
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(
            op,
            Some(v4),
            Some(id),
            vec![Operand::IdRef(a), Operand::IdRef(b)],
        ));
        id
    };
    let low = if encode {
        emit(ctx, out, Op::FMul, value, scale)
    } else {
        emit(ctx, out, Op::FDiv, value, scale)
    };
    let high = if encode {
        let zero = splat(ctx, out, 0.0);
        let base = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(v4),
            Some(base),
            vec![
                Operand::IdRef(ext),
                Operand::LiteralExtInstInteger(GLSLstd450::FMax as u32),
                Operand::IdRef(value),
                Operand::IdRef(zero),
            ],
        ));
        let powed = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(v4),
            Some(powed),
            vec![
                Operand::IdRef(ext),
                Operand::LiteralExtInstInteger(GLSLstd450::Pow as u32),
                Operand::IdRef(base),
                Operand::IdRef(exponent),
            ],
        ));
        let scaled = emit(ctx, out, Op::FMul, powed, gain);
        emit(ctx, out, Op::FSub, scaled, offset)
    } else {
        let shifted = emit(ctx, out, Op::FAdd, value, offset);
        let base = emit(ctx, out, Op::FDiv, shifted, gain);
        let powed = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(v4),
            Some(powed),
            vec![
                Operand::IdRef(ext),
                Operand::LiteralExtInstInteger(GLSLstd450::Pow as u32),
                Operand::IdRef(base),
                Operand::IdRef(exponent),
            ],
        ));
        powed
    };
    let is_low = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::FOrdLessThanEqual,
        Some(v4bool),
        Some(is_low),
        vec![Operand::IdRef(value), Operand::IdRef(edge)],
    ));
    let selected = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::Select,
        Some(v4),
        Some(selected),
        vec![
            Operand::IdRef(is_low),
            Operand::IdRef(low),
            Operand::IdRef(high),
        ],
    ));
    let rebuilt = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::VectorShuffle,
        Some(v4),
        Some(rebuilt),
        vec![
            Operand::IdRef(selected),
            Operand::IdRef(value),
            Operand::LiteralBit32(0),
            Operand::LiteralBit32(1),
            Operand::LiteralBit32(2),
            Operand::LiteralBit32(7),
        ],
    ));
    rebuilt
}

fn srgb_decode_quantize(
    ctx: &mut Ctx,
    out: &mut Vec<Instruction>,
    decoded: Word,
    raw: Word,
) -> Word {
    let v4 = ctx.ty_vecf(4);
    let ext = ctx.glsl();
    let steps = ctx.const_float(4095.0);
    let steps_v = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::CompositeConstruct,
        Some(v4),
        Some(steps_v),
        vec![Operand::IdRef(steps); 4],
    ));
    let scaled = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::FMul,
        Some(v4),
        Some(scaled),
        vec![Operand::IdRef(decoded), Operand::IdRef(steps_v)],
    ));
    let rounded = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ExtInst,
        Some(v4),
        Some(rounded),
        vec![
            Operand::IdRef(ext),
            Operand::LiteralExtInstInteger(GLSLstd450::RoundEven as u32),
            Operand::IdRef(scaled),
        ],
    ));
    let stepped = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::FDiv,
        Some(v4),
        Some(stepped),
        vec![Operand::IdRef(rounded), Operand::IdRef(steps_v)],
    ));
    let rebuilt = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::VectorShuffle,
        Some(v4),
        Some(rebuilt),
        vec![
            Operand::IdRef(stepped),
            Operand::IdRef(raw),
            Operand::LiteralBit32(0),
            Operand::LiteralBit32(1),
            Operand::LiteralBit32(2),
            Operand::LiteralBit32(7),
        ],
    ));
    rebuilt
}

fn lower_pack_srgb4x8(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 1 {
        return Err(format!("{name} expects 1 operand"));
    }
    let arg_ty =
        value_result_type(ctx, args[0]).ok_or_else(|| format!("{name} operand has no type"))?;
    let v4 = ctx.ty_vecf(4);
    if float_equivalent(ctx, arg_ty) != v4 {
        return Err(format!(
            "{name} operand is not a four-component float vector"
        ));
    }
    let mut out = Vec::new();
    let mut value = args[0];
    if arg_ty != v4 {
        let widened = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FConvert,
            Some(v4),
            Some(widened),
            vec![Operand::IdRef(value)],
        ));
        value = widened;
    }
    let encoded = srgb_transfer(ctx, &mut out, value, true);
    out.push(Instruction::new(
        Op::ExtInst,
        Some(rty),
        Some(res),
        vec![
            Operand::IdRef(ctx.glsl()),
            Operand::LiteralExtInstInteger(GLSLstd450::PackUnorm4x8 as u32),
            Operand::IdRef(encoded),
        ],
    ));
    Ok(out)
}

fn lower_unpack_srgb4x8(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 1 {
        return Err(format!("{name} expects 1 operand"));
    }
    let v4 = ctx.ty_vecf(4);
    let mut out = Vec::new();
    let raw = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ExtInst,
        Some(v4),
        Some(raw),
        vec![
            Operand::IdRef(ctx.glsl()),
            Operand::LiteralExtInstInteger(GLSLstd450::UnpackUnorm4x8 as u32),
            Operand::IdRef(args[0]),
        ],
    ));
    let decoded = srgb_transfer(ctx, &mut out, raw, false);
    let quantized = srgb_decode_quantize(ctx, &mut out, decoded, raw);
    let (wide, narrow) = narrowed_unpack_result(ctx, res, rty);
    out.push(Instruction::new(
        Op::CopyObject,
        Some(v4),
        Some(wide),
        vec![Operand::IdRef(quantized)],
    ));
    out.extend(narrow);
    Ok(out)
}

fn lower_pack_rgb10a2(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 1 {
        return Err(format!("{name} expects 1 operand"));
    }
    if int_scalar_width(ctx, rty) != Some(32) {
        return Err(format!("{name} result is not a 32-bit integer"));
    }
    let arg_ty = value_result_type(ctx, args[0])
        .ok_or_else(|| format!("{name} operand has no result type"))?;
    let v4float = ctx.ty_vecf(4);
    if float_equivalent(ctx, arg_ty) != v4float {
        return Err(format!(
            "{name} operand is not a four-component float vector"
        ));
    }

    let float = ctx.ty_float();
    let uint = ctx.ty_uint();
    let bool_ty = ctx.ty_bool();
    let mut out = Vec::new();
    let vector = if arg_ty == v4float {
        args[0]
    } else {
        let widened = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FConvert,
            Some(v4float),
            Some(widened),
            vec![Operand::IdRef(args[0])],
        ));
        widened
    };

    let zero = ctx.const_float(0.0);
    let one = ctx.const_float(1.0);
    let half = ctx.const_float(0.5);
    let uint_zero = ctx.const_uint(0);
    let uint_one = ctx.const_uint(1);
    let signed = name.starts_with("air.pack.snorm");
    let (color, alpha) = if signed { (511.0f32, 1.0) } else { (1023.0, 3.0) };
    let mut fields = Vec::with_capacity(4);
    for (component, maximum, shift) in
        [(0u32, color, 0u32), (1, color, 10), (2, color, 20), (3, alpha, 30)]
    {
        let scale = ctx.const_float(maximum);
        let extracted = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeExtract,
            Some(float),
            Some(extracted),
            vec![Operand::IdRef(vector), Operand::LiteralBit32(component)],
        ));

        // The signed form rounds the magnitude and puts the sign back below.
        let magnitude = if signed {
            let magnitude = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ExtInst,
                Some(float),
                Some(magnitude),
                vec![
                    Operand::IdRef(ctx.glsl()),
                    Operand::LiteralExtInstInteger(GLSLstd450::FAbs as u32),
                    Operand::IdRef(extracted),
                ],
            ));
            magnitude
        } else {
            extracted
        };
        let clamped = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(float),
            Some(clamped),
            vec![
                Operand::IdRef(ctx.glsl()),
                Operand::LiteralExtInstInteger(GLSLstd450::NClamp as u32),
                Operand::IdRef(magnitude),
                Operand::IdRef(zero),
                Operand::IdRef(one),
            ],
        ));
        let product = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FMul,
            Some(float),
            Some(product),
            vec![Operand::IdRef(clamped), Operand::IdRef(scale)],
        ));
        ctx.module.annotations.push(Instruction::new(
            Op::Decorate,
            None,
            None,
            vec![
                Operand::IdRef(product),
                Operand::Decoration(Decoration::NoContraction),
            ],
        ));
        let negated = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FNegate,
            Some(float),
            Some(negated),
            vec![Operand::IdRef(product)],
        ));
        let residual = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(float),
            Some(residual),
            vec![
                Operand::IdRef(ctx.glsl()),
                Operand::LiteralExtInstInteger(GLSLstd450::Fma as u32),
                Operand::IdRef(clamped),
                Operand::IdRef(scale),
                Operand::IdRef(negated),
            ],
        ));
        let floored = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(float),
            Some(floored),
            vec![
                Operand::IdRef(ctx.glsl()),
                Operand::LiteralExtInstInteger(GLSLstd450::Floor as u32),
                Operand::IdRef(product),
            ],
        ));
        let fraction = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FSub,
            Some(float),
            Some(fraction),
            vec![Operand::IdRef(product), Operand::IdRef(floored)],
        ));
        let base = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ConvertFToU,
            Some(uint),
            Some(base),
            vec![Operand::IdRef(floored)],
        ));
        let above = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FOrdGreaterThan,
            Some(bool_ty),
            Some(above),
            vec![Operand::IdRef(fraction), Operand::IdRef(half)],
        ));
        let on_half = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FOrdEqual,
            Some(bool_ty),
            Some(on_half),
            vec![Operand::IdRef(fraction), Operand::IdRef(half)],
        ));
        let residual_positive = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FOrdGreaterThan,
            Some(bool_ty),
            Some(residual_positive),
            vec![Operand::IdRef(residual), Operand::IdRef(zero)],
        ));
        let residual_zero = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FOrdEqual,
            Some(bool_ty),
            Some(residual_zero),
            vec![Operand::IdRef(residual), Operand::IdRef(zero)],
        ));
        let low_bit = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(uint),
            Some(low_bit),
            vec![Operand::IdRef(base), Operand::IdRef(uint_one)],
        ));
        let floor_is_odd = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::INotEqual,
            Some(bool_ty),
            Some(floor_is_odd),
            vec![Operand::IdRef(low_bit), Operand::IdRef(uint_zero)],
        ));
        let tie_to_even_up = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::LogicalAnd,
            Some(bool_ty),
            Some(tie_to_even_up),
            vec![Operand::IdRef(residual_zero), Operand::IdRef(floor_is_odd)],
        ));
        let tie_up = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::LogicalOr,
            Some(bool_ty),
            Some(tie_up),
            vec![
                Operand::IdRef(residual_positive),
                Operand::IdRef(tie_to_even_up),
            ],
        ));
        let on_half_up = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::LogicalAnd,
            Some(bool_ty),
            Some(on_half_up),
            vec![Operand::IdRef(on_half), Operand::IdRef(tie_up)],
        ));
        let round_up = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::LogicalOr,
            Some(bool_ty),
            Some(round_up),
            vec![Operand::IdRef(above), Operand::IdRef(on_half_up)],
        ));
        let carry = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::Select,
            Some(uint),
            Some(carry),
            vec![
                Operand::IdRef(round_up),
                Operand::IdRef(uint_one),
                Operand::IdRef(uint_zero),
            ],
        ));
        let integer = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::IAdd,
            Some(uint),
            Some(integer),
            vec![Operand::IdRef(base), Operand::IdRef(carry)],
        ));
        let integer = if signed {
            let negative = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::FOrdLessThan,
                Some(bool_ty),
                Some(negative),
                vec![Operand::IdRef(extracted), Operand::IdRef(zero)],
            ));
            let negated = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ISub,
                Some(uint),
                Some(negated),
                vec![Operand::IdRef(uint_zero), Operand::IdRef(integer)],
            ));
            let chosen = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::Select,
                Some(uint),
                Some(chosen),
                vec![
                    Operand::IdRef(negative),
                    Operand::IdRef(negated),
                    Operand::IdRef(integer),
                ],
            ));
            let field = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::BitwiseAnd,
                Some(uint),
                Some(field),
                vec![
                    Operand::IdRef(chosen),
                    Operand::IdRef(ctx.const_uint(if component == 3 { 0x3 } else { 0x3FF })),
                ],
            ));
            field
        } else {
            integer
        };
        if shift == 0 {
            fields.push(integer);
        } else {
            let shifted = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ShiftLeftLogical,
                Some(uint),
                Some(shifted),
                vec![
                    Operand::IdRef(integer),
                    Operand::IdRef(ctx.const_uint(shift)),
                ],
            ));
            fields.push(shifted);
        }
    }

    let mut accumulated = fields[0];
    for field in &fields[1..] {
        let combined = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseOr,
            Some(uint),
            Some(combined),
            vec![Operand::IdRef(accumulated), Operand::IdRef(*field)],
        ));
        accumulated = combined;
    }
    out.push(Instruction::new(
        Op::CopyObject,
        Some(rty),
        Some(res),
        vec![Operand::IdRef(accumulated)],
    ));
    Ok(out)
}

fn lower_pack_rgb565(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if args.len() != 1 {
        return Err(format!("{name} expects 1 operand"));
    }
    if int_scalar_width(ctx, rty) != Some(16) {
        return Err(format!("{name} result is not a 16-bit integer"));
    }
    let arg_ty = value_result_type(ctx, args[0])
        .ok_or_else(|| format!("{name} operand has no result type"))?;
    let v3float = ctx.ty_vecf(3);
    if float_equivalent(ctx, arg_ty) != v3float {
        return Err(format!(
            "{name} operand is not a three-component float vector"
        ));
    }

    let float = ctx.ty_float();
    let uint = ctx.ty_uint();
    let mut out = Vec::new();
    let vector = if arg_ty == v3float {
        args[0]
    } else {
        let widened = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FConvert,
            Some(v3float),
            Some(widened),
            vec![Operand::IdRef(args[0])],
        ));
        widened
    };

    let zero = ctx.const_float(0.0);
    let one = ctx.const_float(1.0);
    let mut fields = Vec::with_capacity(3);
    for (component, maximum, shift) in [(0u32, 31.0f32, 0u32), (1, 63.0, 5), (2, 31.0, 11)] {
        let extracted = ctx.module.fresh_id();
        let clamped = ctx.module.fresh_id();
        let scaled = ctx.module.fresh_id();
        let rounded = ctx.module.fresh_id();
        let integer = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeExtract,
            Some(float),
            Some(extracted),
            vec![Operand::IdRef(vector), Operand::LiteralBit32(component)],
        ));

        out.push(Instruction::new(
            Op::ExtInst,
            Some(float),
            Some(clamped),
            vec![
                Operand::IdRef(ctx.glsl()),
                Operand::LiteralExtInstInteger(GLSLstd450::NClamp as u32),
                Operand::IdRef(extracted),
                Operand::IdRef(zero),
                Operand::IdRef(one),
            ],
        ));
        out.push(Instruction::new(
            Op::FMul,
            Some(float),
            Some(scaled),
            vec![
                Operand::IdRef(clamped),
                Operand::IdRef(ctx.const_float(maximum)),
            ],
        ));
        out.push(Instruction::new(
            Op::ExtInst,
            Some(float),
            Some(rounded),
            vec![
                Operand::IdRef(ctx.glsl()),
                Operand::LiteralExtInstInteger(GLSLstd450::RoundEven as u32),
                Operand::IdRef(scaled),
            ],
        ));
        out.push(Instruction::new(
            Op::ConvertFToU,
            Some(uint),
            Some(integer),
            vec![Operand::IdRef(rounded)],
        ));
        if shift == 0 {
            fields.push(integer);
        } else {
            let shifted = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ShiftLeftLogical,
                Some(uint),
                Some(shifted),
                vec![
                    Operand::IdRef(integer),
                    Operand::IdRef(ctx.const_uint(shift)),
                ],
            ));
            fields.push(shifted);
        }
    }

    let rg = ctx.module.fresh_id();
    let packed = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::BitwiseOr,
        Some(uint),
        Some(rg),
        vec![Operand::IdRef(fields[0]), Operand::IdRef(fields[1])],
    ));
    out.push(Instruction::new(
        Op::BitwiseOr,
        Some(uint),
        Some(packed),
        vec![Operand::IdRef(rg), Operand::IdRef(fields[2])],
    ));
    out.push(Instruction::new(
        Op::UConvert,
        Some(rty),
        Some(res),
        vec![Operand::IdRef(packed)],
    ));
    Ok(out)
}

fn narrowed_unpack_result(ctx: &mut Ctx, res: Word, rty: Word) -> (Word, Option<Instruction>) {
    if !is_half_vector(ctx, rty) {
        return (res, None);
    }
    let wide = ctx.module.fresh_id();
    let narrow = Instruction::new(
        Op::FConvert,
        Some(rty),
        Some(res),
        vec![Operand::IdRef(wide)],
    );
    (wide, Some(narrow))
}

/// 10a2 (unsigned and signed) and 565: fields from the lowest bit up, first component first.
pub(in crate::passes) fn lower_unpack_fields(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let uint_ty = ctx.ty_uint();
    let float_ty = ctx.ty_float();
    let signed = name.starts_with("air.unpack.snorm");
    let (fields, color, other): (&[(u32, u32)], f32, f32) = if name.contains("rgb565") {
        (&[(0, 5), (5, 6), (11, 5)], 31.0, 63.0)
    } else if signed {
        (&[(0, 10), (10, 10), (20, 10), (30, 2)], 511.0, 1.0)
    } else {
        (&[(0, 10), (10, 10), (20, 10), (30, 2)], 1023.0, 3.0)
    };
    let v_float = ctx.ty_vecf(fields.len() as u32);
    let color = ctx.const_float(color);
    let other = ctx.const_float(other);
    let mut out = Vec::new();
    let mut source = args[0];
    if value_result_type(ctx, source).and_then(|ty| int_scalar_width(ctx, ty)) == Some(16) {
        source = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::UConvert,
            Some(uint_ty),
            Some(source),
            vec![Operand::IdRef(args[0])],
        ));
    }
    let mut comps = Vec::with_capacity(fields.len());
    for &(shift, bits) in fields {
        let div = if bits == fields[0].1 { color } else { other };
        if signed {
            let field = ctx.module.fresh_id();
            let offset = ctx.const_uint(shift);
            let count = ctx.const_uint(bits);
            out.push(Instruction::new(
                Op::BitFieldSExtract,
                Some(uint_ty),
                Some(field),
                vec![
                    Operand::IdRef(source),
                    Operand::IdRef(offset),
                    Operand::IdRef(count),
                ],
            ));
            let asf = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ConvertSToF,
                Some(float_ty),
                Some(asf),
                vec![Operand::IdRef(field)],
            ));
            let quotient = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::FDiv,
                Some(float_ty),
                Some(quotient),
                vec![Operand::IdRef(asf), Operand::IdRef(div)],
            ));
            // the lowest code means -1 as well
            let comp = ctx.module.fresh_id();
            let lowest = ctx.const_float(-1.0);
            out.push(Instruction::new(
                Op::ExtInst,
                Some(float_ty),
                Some(comp),
                vec![
                    Operand::IdRef(ctx.glsl()),
                    Operand::LiteralExtInstInteger(GLSLstd450::FMax as u32),
                    Operand::IdRef(quotient),
                    Operand::IdRef(lowest),
                ],
            ));
            comps.push(comp);
            continue;
        }
        let mask = (1u32 << bits) - 1;
        let mut val = source;
        if shift != 0 {
            let sh = ctx.const_uint(shift);
            let shifted = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ShiftRightLogical,
                Some(uint_ty),
                Some(shifted),
                vec![Operand::IdRef(val), Operand::IdRef(sh)],
            ));
            val = shifted;
        }
        let maskc = ctx.const_uint(mask);
        let masked = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(masked),
            vec![Operand::IdRef(val), Operand::IdRef(maskc)],
        ));
        let asf = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ConvertUToF,
            Some(float_ty),
            Some(asf),
            vec![Operand::IdRef(masked)],
        ));
        let comp = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FDiv,
            Some(float_ty),
            Some(comp),
            vec![Operand::IdRef(asf), Operand::IdRef(div)],
        ));
        comps.push(comp);
    }
    let (vec_res, narrow) = narrowed_unpack_result(ctx, res, rty);
    out.push(Instruction::new(
        Op::CompositeConstruct,
        Some(v_float),
        Some(vec_res),
        comps.iter().map(|c| Operand::IdRef(*c)).collect::<Vec<_>>(),
    ));
    out.extend(narrow);
    Ok(out)
}

pub(in crate::passes) fn lower_unpack_rg11b10f(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let uint_ty = ctx.ty_uint();
    let float_ty = ctx.ty_float();
    let v2_float = ctx.ty_vecf(2);
    let v_float = ctx.ty_vecf(3);
    let ext = ctx.glsl();
    let fields = [
        (0u32, 0x7FFu32, 6u32, 0x3Fu32, 4u32),
        (11, 0x7FF, 6, 0x3F, 4),
        (22, 0x3FF, 5, 0x1F, 5),
    ];
    let mut out = Vec::new();
    let mut comps = Vec::with_capacity(3);
    for (fshift, fmask, eshift, mmask, mls) in fields {
        let mut fv = args[0];
        if fshift != 0 {
            let sh = ctx.const_uint(fshift);
            let shifted = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ShiftRightLogical,
                Some(uint_ty),
                Some(shifted),
                vec![Operand::IdRef(fv), Operand::IdRef(sh)],
            ));
            fv = shifted;
        }
        let fmaskc = ctx.const_uint(fmask);
        let field = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(field),
            vec![Operand::IdRef(fv), Operand::IdRef(fmaskc)],
        ));
        let eshiftc = ctx.const_uint(eshift);
        let exp_raw = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ShiftRightLogical,
            Some(uint_ty),
            Some(exp_raw),
            vec![Operand::IdRef(field), Operand::IdRef(eshiftc)],
        ));
        let c10 = ctx.const_uint(10);
        let exp_hi = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ShiftLeftLogical,
            Some(uint_ty),
            Some(exp_hi),
            vec![Operand::IdRef(exp_raw), Operand::IdRef(c10)],
        ));
        let mmaskc = ctx.const_uint(mmask);
        let mant_raw = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(mant_raw),
            vec![Operand::IdRef(field), Operand::IdRef(mmaskc)],
        ));
        let mlsc = ctx.const_uint(mls);
        let mant_hi = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ShiftLeftLogical,
            Some(uint_ty),
            Some(mant_hi),
            vec![Operand::IdRef(mant_raw), Operand::IdRef(mlsc)],
        ));
        let half_bits = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseOr,
            Some(uint_ty),
            Some(half_bits),
            vec![Operand::IdRef(exp_hi), Operand::IdRef(mant_hi)],
        ));
        let unpacked = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ExtInst,
            Some(v2_float),
            Some(unpacked),
            vec![
                Operand::IdRef(ext),
                Operand::LiteralExtInstInteger(GLSLstd450::UnpackHalf2x16 as u32),
                Operand::IdRef(half_bits),
            ],
        ));
        let comp = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeExtract,
            Some(float_ty),
            Some(comp),
            vec![Operand::IdRef(unpacked), Operand::LiteralBit32(0)],
        ));
        comps.push(comp);
    }
    let (vec_res, narrow) = narrowed_unpack_result(ctx, res, rty);
    out.push(Instruction::new(
        Op::CompositeConstruct,
        Some(v_float),
        Some(vec_res),
        comps.iter().map(|c| Operand::IdRef(*c)).collect::<Vec<_>>(),
    ));
    out.extend(narrow);
    Ok(out)
}

pub(in crate::passes) fn lower_unpack_rgb9e5(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let uint_ty = ctx.ty_uint();
    let float_ty = ctx.ty_float();
    let v_float = ctx.ty_vecf(3);
    let ext = ctx.glsl();
    let mut out = Vec::new();
    let c27 = ctx.const_uint(27);
    let exp_sh = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ShiftRightLogical,
        Some(uint_ty),
        Some(exp_sh),
        vec![Operand::IdRef(args[0]), Operand::IdRef(c27)],
    ));
    let c1f = ctx.const_uint(0x1F);
    let exp_m = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::BitwiseAnd,
        Some(uint_ty),
        Some(exp_m),
        vec![Operand::IdRef(exp_sh), Operand::IdRef(c1f)],
    ));
    let exp_f = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ConvertUToF,
        Some(float_ty),
        Some(exp_f),
        vec![Operand::IdRef(exp_m)],
    ));
    let c24 = ctx.const_float(24.0);
    let exp_adj = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::FSub,
        Some(float_ty),
        Some(exp_adj),
        vec![Operand::IdRef(exp_f), Operand::IdRef(c24)],
    ));
    let scale = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ExtInst,
        Some(float_ty),
        Some(scale),
        vec![
            Operand::IdRef(ext),
            Operand::LiteralExtInstInteger(GLSLstd450::Exp2 as u32),
            Operand::IdRef(exp_adj),
        ],
    ));
    let mut comps = Vec::with_capacity(3);
    for shift in [0u32, 9, 18] {
        let mut mv = args[0];
        if shift != 0 {
            let sh = ctx.const_uint(shift);
            let shifted = ctx.module.fresh_id();
            out.push(Instruction::new(
                Op::ShiftRightLogical,
                Some(uint_ty),
                Some(shifted),
                vec![Operand::IdRef(mv), Operand::IdRef(sh)],
            ));
            mv = shifted;
        }
        let c1ff = ctx.const_uint(0x1FF);
        let mant = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(mant),
            vec![Operand::IdRef(mv), Operand::IdRef(c1ff)],
        ));
        let mant_f = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::ConvertUToF,
            Some(float_ty),
            Some(mant_f),
            vec![Operand::IdRef(mant)],
        ));
        let comp = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::FMul,
            Some(float_ty),
            Some(comp),
            vec![Operand::IdRef(mant_f), Operand::IdRef(scale)],
        ));
        comps.push(comp);
    }
    let (vec_res, narrow) = narrowed_unpack_result(ctx, res, rty);
    out.push(Instruction::new(
        Op::CompositeConstruct,
        Some(v_float),
        Some(vec_res),
        comps.iter().map(|c| Operand::IdRef(*c)).collect::<Vec<_>>(),
    ));
    out.extend(narrow);
    Ok(out)
}

pub(in crate::passes) fn lower_unpack(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    if is_srgb_packed_format(name) {
        return lower_unpack_srgb4x8(ctx, name, res, rty, args);
    }
    let (_, unpack_op, n) =
        packed_format(name).ok_or_else(|| format!("unhandled unpack intrinsic: {name}"))?;
    let ext = ctx.glsl();
    let v_float = ctx.ty_vecf(n);
    let (unpacked, narrow) = narrowed_unpack_result(ctx, res, rty);
    let mut out = vec![Instruction::new(
        Op::ExtInst,
        Some(v_float),
        Some(unpacked),
        vec![
            Operand::IdRef(ext),
            Operand::LiteralExtInstInteger(unpack_op as u32),
            Operand::IdRef(args[0]),
        ],
    )];
    out.extend(narrow);
    Ok(out)
}

/// A texture chosen by `select`/`phi` has no image type yet; a later pass clones the query per arm.
/// Walks Select arms, Phi incoming values and CopyObject (visited set: a Phi can be cyclic). Returns one leaf
/// when every leaf is a real image (typed, recorded in image_dims, or loaded from an image variable or image
/// array) and all leaves agree on type, dims, multisample and storage; None for anything else (null, undef,
/// unforwarded local loads, mixed shapes), so the caller refuses instead of guessing a value.
fn selected_image_leaf(ctx: &Ctx, handle: Word) -> Option<Word> {
    if !value_inst(ctx, handle)
        .is_some_and(|inst| matches!(inst.class.opcode, Op::Select | Op::Phi | Op::CopyObject))
    {
        return None;
    }
    let id_of = |operand: &Operand| match operand {
        Operand::IdRef(id) => Some(*id),
        _ => None,
    };
    let mut visited = crate::fxhash::HashSet::default();
    let mut work = vec![handle];
    let mut first: Option<(Word, (Option<Word>, Option<(Dim, bool)>, bool, bool))> = None;
    while let Some(id) = work.pop() {
        if !visited.insert(id) {
            continue;
        }
        let inst = value_inst(ctx, id)?;
        match inst.class.opcode {
            Op::Select => work.extend(inst.operands.iter().skip(1).filter_map(id_of)),
            Op::Phi => work.extend(inst.operands.iter().step_by(2).filter_map(id_of)),
            Op::CopyObject => work.extend(inst.operands.first().and_then(id_of)),
            Op::ConstantNull | Op::Undef => return None,
            op => {
                let real = if op == Op::Load {
                    let pointer = inst.operands.first().and_then(id_of)?;
                    let pointer_inst = value_inst(ctx, pointer)?;
                    let from_image_storage = match pointer_inst.class.opcode {
                        Op::Variable => {
                            pointer_inst.operands.first()
                                == Some(&Operand::StorageClass(StorageClass::UniformConstant))
                        }
                        Op::AccessChain | Op::InBoundsAccessChain => pointer_inst
                            .operands
                            .first()
                            .and_then(id_of)
                            .is_some_and(|base| ctx.image_array_vars.contains_key(&base)),
                        _ => false,
                    };
                    from_image_storage
                        && (image_type_from_value_or_pointer(ctx, id).is_some()
                            || ctx.image_dims.contains_key(&id))
                } else {
                    image_type_from_value_or_pointer(ctx, id).is_some()
                        || ctx.image_dims.contains_key(&id)
                };
                if !real {
                    return None;
                }
                let shape = (
                    image_type_from_value_or_pointer(ctx, id).map(|info| info.0),
                    ctx.image_dims.get(&id).copied(),
                    image_value_is_multisampled(ctx, id),
                    image_is_storage(ctx, id),
                );
                if let Some((_, expected)) = &first {
                    if *expected != shape {
                        return None;
                    }
                } else {
                    first = Some((id, shape));
                }
            }
        }
    }
    first.map(|(leaf, _)| leaf)
}

pub(in crate::passes) fn lower_image_size_query(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    if args.is_empty() {
        return Err(format!("{name} missing texture"));
    }
    let mut img = resolve_image_value(ctx, args[0]);
    if handle_is_variant_absent_texture(ctx, args[0], img) {
        let zero = ctx.const_int_of(rty, 0);
        return Ok(vec![Instruction::new(
            Op::CopyObject,
            Some(rty),
            Some(res),
            vec![Operand::IdRef(zero)],
        )]);
    }
    if texture_operand_is_absent(ctx, img) {
        if let Some(query_img) =
            recovered_image_for_private_operand(ctx, img, name, ImageOperandUse::Query)
        {
            img = query_img;
        } else {
            return Err(format!(
                "{name}: texture operand id {img} ({}) is unresolved",
                describe_value(ctx, img)
            ));
        }
    }
    let shape_img =
        if image_type_from_value_or_pointer(ctx, img).is_none() && !ctx.image_dims.contains_key(&img) {
            selected_image_leaf(ctx, img).ok_or_else(|| {
                format!(
                    "{name}: texture operand id {img} ({}) is unresolved",
                    describe_value(ctx, img)
                )
            })?
        } else {
            img
        };
    let (dim, arrayed) = ctx
        .image_dims
        .get(&shape_img)
        .copied()
        .unwrap_or((Dim::Dim2D, false));
    let spatial = match dim {
        Dim::Dim1D | Dim::DimBuffer => 1,
        Dim::Dim3D => 3,
        _ => 2,
    };
    let ncomp = spatial + if arrayed { 1 } else { 0 };
    let is_array_size_query = name.starts_with("air.get_array_size_");
    if is_array_size_query && !arrayed {
        return Err(format!(
            "{name} used on non-array texture id {img} ({})",
            describe_value(ctx, img)
        ));
    }
    let comp = if is_array_size_query {
        spatial
    } else if name.starts_with("air.get_height_") {
        1
    } else if name.starts_with("air.get_depth_") {
        2
    } else {
        0
    };
    let lod = args.get(1).copied();
    let uint = ctx.ty_uint();
    let size_ty = if ncomp == 1 {
        uint
    } else {
        ctx.ty_vec_uint(ncomp)
    };
    let size = ctx.module.fresh_id();
    let mut out = vec![];
    if let Some(lod) = lod.filter(|_| {
        !is_array_size_query
            && !matches!(dim, Dim::Dim1D | Dim::DimBuffer)
            && image_is_storage(ctx, shape_img)
            && !image_value_is_multisampled(ctx, shape_img)
    }) {
        img = storage_level_image(ctx, img, lod, &mut out, name)?;
    }
    let query_op = image_size_query_op(ctx, shape_img);
    let mut ops = vec![Operand::IdRef(img)];
    if query_op == Op::ImageQuerySizeLod {
        let lod = lod.unwrap_or_else(|| ctx.const_uint(0));
        ops.push(Operand::IdRef(lod));
    }
    out.push(Instruction::new(query_op, Some(size_ty), Some(size), ops));
    let comp_u = if ncomp == 1 {
        size
    } else {
        let c = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::CompositeExtract,
            Some(uint),
            Some(c),
            vec![
                Operand::IdRef(size),
                Operand::LiteralBit32(comp.min(ncomp - 1)),
            ],
        ));
        c
    };
    out.push(copy_or_bitcast_result(rty, res, uint, comp_u));
    Ok(out)
}

pub(in crate::passes) fn lower_is_null_texture(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    let handle = args
        .first()
        .copied()
        .ok_or_else(|| format!("{name} missing texture"))?;
    let img = resolve_image_value(ctx, handle);
    let answer = if ctx.null_image_values.contains(&img)
        || handle_is_variant_absent_texture(ctx, handle, img)
    {
        ctx.const_bool_of(rty, true)
    } else if value_inst(ctx, img).is_some_and(|inst| {
        matches!(
            inst.class.opcode,
            Op::Select | Op::Phi | Op::ConstantNull | Op::Undef
        )
    }) {
        merged_texture_is_null(ctx, name, rty, handle, &mut HashMap::default())?
    } else {
        return is_null_single_texture(ctx, name, res, rty, handle, img);
    };
    Ok(vec![Instruction::new(Op::CopyObject, Some(rty), Some(res),
        vec![Operand::IdRef(answer)])])
}

/// `is_null_texture` of a texture chosen by `select`/`phi`: a bool id that follows the same choices. Each answer is
/// defined next to the value it describes (queued in `ctx.after_def`, inserted when all calls are lowered), so it
/// dominates whatever that value dominates and the incoming blocks of the bool phis are those of the texture phis.
fn merged_texture_is_null(
    ctx: &mut Ctx,
    name: &str,
    rty: Word,
    handle: Word,
    answers: &mut HashMap<Word, Word>,
) -> Result<Word, String> {
    refuse_texture_from_unforwarded_field(ctx, name, &[handle])?;
    let img = resolve_image_value(ctx, handle);
    // a merge is named before its operands are visited: a loop phi reaches itself
    if let Some(&answer) = answers.get(&img) {
        return Ok(answer);
    }
    if ctx.null_image_values.contains(&img) || handle_is_variant_absent_texture(ctx, handle, img) {
        return Ok(ctx.const_bool_of(rty, true));
    }
    let id_of = |operand: &Operand| match operand {
        Operand::IdRef(id) => Ok(*id),
        _ => Err(format!("{name}: cannot recover the Metal texture slot")),
    };
    let merge = value_inst(ctx, img).map(|inst| (inst.class.opcode, inst.operands.clone()));
    let answer = match merge {
        Some((Op::ConstantNull | Op::Undef, _)) => return Ok(ctx.const_bool_of(rty, true)),
        Some((Op::Select, operands)) if operands.len() == 3 => {
            let answer = ctx.module.fresh_id();
            answers.insert(img, answer);
            let when_true = merged_texture_is_null(ctx, name, rty, id_of(&operands[1])?, answers)?;
            let when_false = merged_texture_is_null(ctx, name, rty, id_of(&operands[2])?, answers)?;
            ctx.after_def.push((img, vec![Instruction::new(Op::Select, Some(rty), Some(answer),
                vec![operands[0].clone(), Operand::IdRef(when_true), Operand::IdRef(when_false)])]));
            answer
        }
        Some((Op::Phi, operands)) => {
            let answer = ctx.module.fresh_id();
            answers.insert(img, answer);
            let mut incoming = Vec::with_capacity(operands.len());
            for pair in operands.chunks_exact(2) {
                let value = merged_texture_is_null(ctx, name, rty, id_of(&pair[0])?, answers)?;
                incoming.extend([Operand::IdRef(value), pair[1].clone()]);
            }
            ctx.after_def.push((img, vec![Instruction::new(Op::Phi, Some(rty), Some(answer), incoming)]));
            answer
        }
        _ => {
            let answer = ctx.module.fresh_id();
            let slot = argument_texture_slot(ctx, handle);
            let out = is_null_single_texture(ctx, name, answer, rty, handle, img)?;
            // An argument-buffer texture is answered from its slot word, which is defined where the handle was
            // loaded; the handle itself may have no instruction.
            ctx.after_def.push((slot.unwrap_or(img), out));
            answer
        }
    };
    Ok(answer)
}

/// The heap slot word the emitter noted for an argument-buffer texture handle.
fn argument_texture_slot(ctx: &Ctx, handle: Word) -> Option<Word> {
    let facts = &ctx.emit_sidecar;
    facts.buffer_pointer_heap_loads.iter().find(|f| f.id == handle).map(|f| f.slot)
        .or_else(|| facts.device_handle_heap_loads.iter().find(|f| f.id == handle && !f.sampler).map(|f| f.slot))
}

fn is_null_single_texture(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    handle: Word,
    img: Word,
) -> Result<Vec<Instruction>, String> {
    let mut out = Vec::new();
    let uint = ctx.ty_uint();
    let zero = ctx.const_uint(0);
    // An argument-buffer texture that nothing reads never becomes an image; the emitter noted its handle word.
    if let Some(slot) = argument_texture_slot(ctx, handle) {
        return Ok(vec![Instruction::new(Op::IEqual, Some(rty), Some(res),
            vec![Operand::IdRef(slot), Operand::IdRef(zero)])]);
    }
    let ptr = value_inst(ctx, img).and_then(|inst| match inst.operands.first() {
        Some(Operand::IdRef(p)) if inst.class.opcode == Op::Load => Some(*p),
        _ => None,
    }).unwrap_or(img);
    let binding = descriptor_binding(ctx, ptr);
    let direct = ctx.heap_image_slots.get(&img).copied().or_else(|| {
        let b = binding?;
        [ctx.descriptor_layout.sampled_textures, ctx.descriptor_layout.storage_textures]
            .into_iter().find(|range| range.contains(b)).map(|range| b - range.start)
    });
    let first = crate::passes::resources::TEXTURE_INDEX_BASE + crate::reflect::SAMPLER_ARGUMENT_COUNT;
    let (cell, bit) = if let Some(slot) = direct.filter(|&s| s < crate::reflect::TEXTURE_ARGUMENT_COUNT) {
        (ctx.const_uint(first + slot / 32), ctx.const_uint(1u32 << (slot % 32)))
    } else {
        let (root, index) = value_inst(ctx, ptr).and_then(|inst| match inst.operands.as_slice() {
            [Operand::IdRef(root), Operand::IdRef(index)]
                if matches!(inst.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) =>
                    Some((*root, *index)),
            _ => None,
        }).ok_or_else(|| format!("{name}: cannot recover the Metal texture slot"))?;
        let index = sample_layer_to_uint(ctx, index, &mut out)?;
        if ctx.bindless_heap_vars.values().any(|&v| v == root) {
            // Argument-buffer handles use zero before typed dummy substitution.
            out.push(Instruction::new(Op::IEqual, Some(rty), Some(res),
                vec![Operand::IdRef(index), Operand::IdRef(zero)]));
            return Ok(out);
        }
        let base = ctx.image_array_base.get(&root).map(|&(base, _)| base)
            .or_else(|| ctx.storage_array_base.get(&root).copied())
            .ok_or_else(|| format!("{name}: unknown texture array base"))?;
        let mut binary = |ctx: &mut Ctx, op, a, b: Word| {
            let id = ctx.module.fresh_id();
            out.push(Instruction::new(op, Some(uint), Some(id), vec![Operand::IdRef(a), Operand::IdRef(ctx.const_uint(b))]));
            id
        };
        let slot = binary(ctx, Op::IAdd, index, base);
        let word = binary(ctx, Op::ShiftRightLogical, slot, 5);
        let word = binary(ctx, Op::BitwiseAnd, word, 3);
        let lane = binary(ctx, Op::BitwiseAnd, slot, 31);
        let cell = binary(ctx, Op::IAdd, word, first);
        let bit = ctx.module.fresh_id();
        out.push(Instruction::new(Op::ShiftLeftLogical, Some(uint), Some(bit),
            vec![Operand::IdRef(ctx.const_uint(1)), Operand::IdRef(lane)]));
        (cell, bit)
    };
    let mask = crate::passes::resources::load_table_high(ctx, cell, "nvmtl.texture-presence", &mut out)?;
    let bound = ctx.module.fresh_id();
    out.push(Instruction::new(Op::BitwiseAnd, Some(uint), Some(bound),
        vec![Operand::IdRef(mask), Operand::IdRef(bit)]));
    out.push(Instruction::new(Op::IEqual, Some(rty), Some(res),
        vec![Operand::IdRef(bound), Operand::IdRef(zero)]));
    Ok(out)
}

pub(in crate::passes) fn lower_get_num_mip_levels(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    if name.contains("_texture_1d") {
        // Metal has no mipmaps for one dimension. MSL 4.1 (page 244) says that the answer is 0; Apple's drivers say 1.
        let uint = ctx.ty_uint();
        let one = ctx.const_uint(1);
        return Ok(vec![copy_or_bitcast_result(rty, res, uint, one)]);
    }
    let mut img = args
        .first()
        .copied()
        .ok_or_else(|| format!("{name} missing texture"))?;
    img = resolve_image_value(ctx, img);
    if handle_is_variant_absent_texture(ctx, args[0], img) {
        let uint = ctx.ty_uint();
        let one = ctx.const_uint(1);
        return Ok(vec![copy_or_bitcast_result(rty, res, uint, one)]);
    }
    if texture_operand_is_absent(ctx, img) {
        if let Some(query_img) =
            recovered_image_for_private_operand(ctx, img, name, ImageOperandUse::Query)
        {
            img = query_img;
        } else {
            return Err(format!(
                "{name}: texture operand id {img} ({}) is unresolved",
                describe_value(ctx, img)
            ));
        }
    }
    let shape_img = if image_type_from_value_or_pointer(ctx, img).is_none()
        && !ctx.image_dims.contains_key(&img)
        && !ctx.image_storage.contains(&img)
    {
        selected_image_leaf(ctx, img).ok_or_else(|| {
            format!(
                "{name}: texture operand id {img} ({}) is unresolved",
                describe_value(ctx, img)
            )
        })?
    } else {
        img
    };
    if image_is_storage(ctx, shape_img) {
        let uint = ctx.ty_uint();
        let mut out = vec![];
        let count = storage_level_count(ctx, img, &mut out, name)?;
        out.push(copy_or_bitcast_result(rty, res, uint, count));
        return Ok(out);
    }
    let uint = ctx.ty_uint();
    let levels = ctx.module.fresh_id();
    Ok(vec![
        Instruction::new(
            Op::ImageQueryLevels,
            Some(uint),
            Some(levels),
            vec![Operand::IdRef(img)],
        ),
        copy_or_bitcast_result(rty, res, uint, levels),
    ])
}

pub(in crate::passes) fn lower_get_num_samples_texture(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    if args.len() != 1 {
        return Err(format!("{name} expects exactly one image operand"));
    }
    let result_definition = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|i| i.result_id == Some(rty));
    if !result_definition.is_some_and(|i| {
        i.class.opcode == Op::TypeInt && i.operands.first() == Some(&Operand::LiteralBit32(32))
    }) {
        return Err(format!("{name} requires a 32-bit integer result"));
    }
    let depth_query = name.starts_with("air.get_num_samples_depth_");
    let uint = ctx.ty_uint();
    let single_sample = |ctx: &mut Ctx| {
        let one = ctx.const_uint(1);
        vec![copy_or_bitcast_result(rty, res, uint, one)]
    };
    let Some(mut img) = args.first().copied() else {
        return Err(format!("{name} missing texture"));
    };
    img = resolve_image_value(ctx, img);
    if handle_is_variant_absent_texture(ctx, args[0], img) {
        if depth_query {
            return Err(format!("{name} lacks a resolved multisample image"));
        }
        return Ok(single_sample(ctx));
    }
    if texture_operand_is_absent(ctx, img) {
        match recovered_image_for_private_operand(ctx, img, name, ImageOperandUse::Query) {
            Some(query_img) => img = query_img,
            None if depth_query => {
                return Err(format!("{name} lacks a resolved multisample image"))
            }
            None => {
                return Err(format!(
                    "{name}: texture operand id {img} ({}) is unresolved",
                    describe_value(ctx, img)
                ))
            }
        }
    }
    let mut out = Vec::new();
    let img = load_image_if_pointer(ctx, img, &mut out);
    let mut shape_img = img;
    if depth_query {
        let Some((_, dim, arrayed, _)) = image_type_from_value_or_pointer(ctx, img) else {
            return Err(format!("{name} requires an actual typed image operand"));
        };
        if dim != Dim::Dim2D
            || arrayed != name.ends_with("_array")
            || !image_value_is_multisampled(ctx, img)
        {
            return Err(format!(
                "{name} image must match the 2D multisample/array ABI"
            ));
        }
    } else if image_type_from_value_or_pointer(ctx, img).is_none()
        && !ctx.image_dims.contains_key(&img)
    {
        shape_img = selected_image_leaf(ctx, img).ok_or_else(|| {
            format!(
                "{name}: texture operand id {img} ({}) is unresolved",
                describe_value(ctx, img)
            )
        })?;
    }
    if !image_value_is_multisampled(ctx, shape_img) {
        return Ok(single_sample(ctx));
    }
    let (dim, _, _) = image_shape_or_recorded(ctx, shape_img);
    if dim != Dim::Dim2D {
        return Err(format!(
            "{name} requires a 2D multisample texture; OpImageQuerySamples is undefined for {dim:?}"
        ));
    }
    let samples = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ImageQuerySamples,
        Some(uint),
        Some(samples),
        vec![Operand::IdRef(img)],
    ));
    out.push(copy_or_bitcast_result(rty, res, uint, samples));
    Ok(out)
}

pub(in crate::passes) fn lower_raster_sample_count(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    if ctx.stage != Stage::Fragment {
        return Err(format!("{name} requires fragment stage"));
    }
    let samples = ctx.raster_sample_count.ok_or_else(|| {
        format!(
            "{name} requires TransformOptions::raster_sample_count to match the graphics pipeline"
        )
    })?;
    if !matches!(samples, 1 | 2 | 4 | 8 | 16 | 32 | 64) {
        return Err(format!(
            "{name} raster sample count {samples} is not a Vulkan sample-count value"
        ));
    }
    let uint = ctx.ty_uint();
    let value = ctx.const_uint(samples);
    Ok(vec![copy_or_bitcast_result(rty, res, uint, value)])
}

pub(in crate::passes) fn lower_calculate_lod(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
    args: &[Word],
    component: u32,
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    if args.len() < 3 {
        return Err(format!("{name} missing texture/sampler/coord"));
    }
    if ctx.stage != Stage::Fragment {
        return Err(format!("{name} requires fragment implicit derivatives"));
    }

    let mut img = resolve_image_value(ctx, args[0]);
    if texture_operand_is_absent(ctx, img) {
        if let Some(sampled_img) =
            recovered_image_for_private_operand(ctx, img, name, ImageOperandUse::Sampled)
        {
            img = sampled_img;
        }
    }
    if image_is_storage(ctx, img) {
        return Err(format!("{name} requires a sampled texture"));
    }

    let mut out = Vec::new();
    img = load_image_if_pointer(ctx, img, &mut out);
    let (dim, arrayed, comp) = image_shape_or_recorded(ctx, img);
    // the coordinate of the query has no array layer
    if !matches!(dim, Dim::Dim2D | Dim::Dim3D | Dim::DimCube) {
        return Err(format!("{name} requires a 2D, 3D or cube texture"));
    }
    let (img_ty, _, _, _) = sampled_operand_image_info(ctx, img, dim, arrayed, comp);
    let si_ty = ctx.ty_sampled_image(img_ty);
    validate_runtime_sampler_specialization(ctx, args[1])?;
    if ctx
        .sampler_states
        .get(&args[1])
        .is_some_and(|state| state.uses_pixel_coordinates())
    {
        return Err(format!(
            "{name} with a pixel-coordinate sampler is unsupported because Vulkan LOD queries require normalized sampling coordinates"
        ));
    }
    let samp = if comp == crate::passes::ImageComp::Float {
        valid_sampler_value(ctx, args[1], &mut out)?
    } else {
        let var = ctx.default_read_sampler()?;
        let sty = ctx.ty_sampler();
        let id = ctx.module.fresh_id();
        out.push(Instruction::new(
            Op::Load,
            Some(sty),
            Some(id),
            vec![Operand::IdRef(var)],
        ));
        id
    };
    let si = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::SampledImage,
        Some(si_ty),
        Some(si),
        vec![Operand::IdRef(img), Operand::IdRef(samp)],
    ));
    let lod_pair_ty = ctx.ty_vecf(2);
    let lod_pair = ctx.module.fresh_id();
    out.push(Instruction::new(
        Op::ImageQueryLod,
        Some(lod_pair_ty),
        Some(lod_pair),
        vec![Operand::IdRef(si), Operand::IdRef(args[2])],
    ));

    let float_ty = ctx.ty_float();
    let lod = if rty == float_ty {
        res
    } else {
        ctx.module.fresh_id()
    };
    out.push(Instruction::new(
        Op::CompositeExtract,
        Some(float_ty),
        Some(lod),
        vec![Operand::IdRef(lod_pair), Operand::LiteralBit32(component)],
    ));
    if lod != res {
        out.push(Instruction::new(
            Op::FConvert,
            Some(rty),
            Some(res),
            vec![Operand::IdRef(lod)],
        ));
    }
    Ok(out)
}

pub(in crate::passes) fn lower_get_null_texture(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let (dim, arrayed) = intrinsic_texture_shape(name).unwrap_or((Dim::Dim2D, false));
    let var = ctx.default_null_image_of(dim, arrayed)?;
    let img_ty = ctx.ty_image(dim, arrayed, crate::passes::ImageComp::Float);
    ctx.image_dims.insert(res, (dim, arrayed));
    ctx.image_comp.insert(res, crate::passes::ImageComp::Float);
    ctx.null_image_values.insert(res);
    Ok(vec![Instruction::new(
        Op::Load,
        Some(img_ty),
        Some(res),
        vec![Operand::IdRef(var)],
    )])
}

pub(in crate::passes) fn lower_get_imageblock_extent(
    ctx: &mut Ctx,
    name: &str,
    res: Option<Word>,
    rty: Option<Word>,
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| format!("{name} has no result"))?;
    let rty = rty.ok_or_else(|| format!("{name} has no result type"))?;
    let axis = usize::from(name == "air.get_imageblock_height");
    let extent = ctx.kernel_local_size_ids()[axis];
    let uint_ty = ctx.ty_uint();
    Ok(vec![Instruction::new(
        if rty == uint_ty {
            Op::CopyObject
        } else {
            Op::UConvert
        },
        Some(rty),
        Some(res),
        vec![Operand::IdRef(extent)],
    )])
}

pub(in crate::passes) fn lower_get_read_sampler(
    ctx: &mut Ctx,
    res: Option<Word>,
) -> Result<Vec<Instruction>, String> {
    let res = res.ok_or_else(|| "air.get_read_sampler has no result".to_string())?;
    let var = ctx.default_read_sampler()?;
    let sty = ctx.ty_sampler();
    Ok(vec![Instruction::new(
        Op::Load,
        Some(sty),
        Some(res),
        vec![Operand::IdRef(var)],
    )])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spirv_module::Module;

    #[test]
    fn argument_texture_handle_must_be_resolved_before_lowering() {
        let mut ctx = Ctx::new(Module::new());
        ctx.emit_sidecar.device_handle_heap_loads.push(crate::emit_sidecar::DeviceHandleHeapLoad {
            id: 10,
            slot: 11,
            sampler: false,
        });
        for name in ["air.read_depth_2d.f32", "air.read_texture_2d_ms.v4f32", "air.write_texture_2d.v4f32"] {
            let error = refuse_texture_from_unforwarded_field(&ctx, name, &[10]).unwrap_err();
            assert!(error.contains(name) && error.contains("argument-buffer texture"), "{error}");
        }
        for name in ["air.future_texture_2d", "air.read_depth_2d_future.f32", "air.read_texture_7d.v4f32"] {
            let error = refuse_texture_from_unforwarded_field(&ctx, name, &[10]).unwrap_err();
            assert!(error.contains(name) && error.contains("unsupported"), "{error}");
        }
        refuse_texture_from_unforwarded_field(&ctx, "air.is_null_texture_2d", &[10]).unwrap();
        ctx.image_dims.insert(10, (Dim::Dim2D, false));
        let error = refuse_texture_from_unforwarded_field(&ctx, "air.read_texture_2d_ms.v4f32", &[10]).unwrap_err();
        assert!(error.contains("multisample/array ABI"), "{error}");
    }

    fn ext_inst_number(instructions: &[Instruction]) -> u32 {
        instructions
            .iter()
            .find(|inst| inst.class.opcode == Op::ExtInst)
            .and_then(|inst| inst.operands.get(1))
            .and_then(|operand| match operand {
                Operand::LiteralExtInstInteger(number) => Some(*number),
                _ => None,
            })
            .expect("GLSL.std.450 instruction number")
    }

    #[test]
    fn packed_formats_pair_inverse_operations_and_widths() {
        let cases = [
            (
                "air.pack.unorm4x8.v4f32",
                GLSLstd450::PackUnorm4x8,
                GLSLstd450::UnpackUnorm4x8,
                4,
            ),
            (
                "air.unpack.snorm4x8.v4f32",
                GLSLstd450::PackSnorm4x8,
                GLSLstd450::UnpackSnorm4x8,
                4,
            ),
            (
                "air.pack.unorm2x16.v2f32",
                GLSLstd450::PackUnorm2x16,
                GLSLstd450::UnpackUnorm2x16,
                2,
            ),
            (
                "air.unpack.snorm2x16.v2f32",
                GLSLstd450::PackSnorm2x16,
                GLSLstd450::UnpackSnorm2x16,
                2,
            ),
            (
                "air.pack.half2x16.v2f32",
                GLSLstd450::PackHalf2x16,
                GLSLstd450::UnpackHalf2x16,
                2,
            ),
        ];

        for (name, pack_op, unpack_op, component_count) in cases {
            let (actual_pack, actual_unpack, actual_count) =
                packed_format(name).unwrap_or_else(|| panic!("classify {name}"));
            assert_eq!(actual_pack as u32, pack_op as u32, "{name}");
            assert_eq!(actual_unpack as u32, unpack_op as u32, "{name}");
            assert_eq!(actual_count, component_count, "{name}");
        }
        assert!(packed_format("air.unpack.unorm.rgb10a2.v4f32").is_none());
    }

    #[test]
    fn pack_and_unpack_lowering_use_the_paired_format_table() {
        let mut ctx = Ctx::new(Module::new());
        let vec_ty = ctx.ty_vecf(4);
        let scalar = ctx.const_float(0.25);
        let pack_arg = splat(&mut ctx, vec_ty, scalar, 4);
        let uint_ty = ctx.ty_uint();
        let pack_res = ctx.module.fresh_id();
        let packed = lower_pack(
            &mut ctx,
            "air.pack.unorm4x8.v4f32",
            pack_res,
            uint_ty,
            &[pack_arg],
        )
        .expect("lower pack");
        assert_eq!(packed.len(), 1);
        assert_eq!(ext_inst_number(&packed), GLSLstd450::PackUnorm4x8 as u32);

        let unpack_res = ctx.module.fresh_id();
        let unpacked = lower_unpack(
            &mut ctx,
            "air.unpack.unorm4x8.v4f32",
            unpack_res,
            vec_ty,
            &[pack_res],
        )
        .expect("lower unpack");
        assert_eq!(unpacked.len(), 1);
        assert_eq!(
            ext_inst_number(&unpacked),
            GLSLstd450::UnpackUnorm4x8 as u32
        );
    }
}

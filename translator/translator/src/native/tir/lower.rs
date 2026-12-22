use super::*;
use crate::fxhash::{HashMap, HashSet};
use crate::native::ir::{LlGep, LlType, LlValue};
use crate::native::parse::{
    parse_call, parse_phi, parse_switch, parse_typed_value, strip_call_prefix, strip_comment,
    LlSwitch,
};

pub(in crate::native) fn ret_emit(terminator_text: &str) -> RetEmit {
    let fields = crate::native::lex::split_instruction_operands(terminator_text);
    let cleaned = fields.first().copied().unwrap_or("").trim();
    let Some(rest) = cleaned.strip_prefix("ret ") else {
        return RetEmit::FromText;
    };
    if rest.trim() == "void" {
        return RetEmit::Void;
    }
    match parse_typed_value(rest) {
        Ok(tv) => RetEmit::Value(tv),
        Err(_) => RetEmit::FromText,
    }
}

pub(in crate::native) fn switch_emit(terminator_text: &str) -> Option<LlSwitch> {
    let cleaned = strip_comment(terminator_text).trim();
    if !cleaned.starts_with("switch ") {
        return None;
    }
    parse_switch(cleaned).ok()
}

pub(in crate::native) fn phi_incoming_parse(
    line: &str,
) -> (Option<(LlType, Vec<(LlValue, String)>)>, Option<String>) {
    let Some(rhs) = strip_comment(line)
        .trim()
        .split_once(" = ")
        .map(|s| s.1.trim())
    else {
        return (None, None);
    };
    let opcode = rhs.split_whitespace().next().unwrap_or("");
    let rest = rhs[opcode.len()..].trim_start();
    match parse_phi(rest) {
        Ok(parsed) => (Some(parsed), None),
        Err(error) => (None, Some(error)),
    }
}

pub(in crate::native) fn collect_forward_geps<B: AsRef<TirBlock>>(
    blocks: &[B],
) -> HashMap<String, LlGep> {
    let mut geps = HashMap::default();
    for block in blocks {
        let block = block.as_ref();
        for inst in &block.insts {
            if let (Some(name), Some(gep)) = (&inst.result, &inst.gep()) {
                geps.insert(name.clone(), (**gep).clone());
            }
        }
    }
    geps
}

pub(in crate::native) fn collect_pointer_phi_sets<B: AsRef<TirBlock>>(
    blocks: &[B],
) -> (HashSet<String>, HashSet<String>) {
    let mut results = HashSet::default();
    let mut incoming = HashSet::default();
    for block in blocks {
        let block = block.as_ref();
        for inst in &block.insts {
            if inst.opcode != "phi" || !matches!(inst.result_ty, Some(LlType::Ptr(_))) {
                continue;
            }
            let Some(name) = &inst.result else { continue };
            results.insert(name.clone());
            if let Some(values) = inst.phi_values() {
                for value in values {
                    if let LlValue::Local(name) = value {
                        incoming.insert(name.clone());
                    }
                }
            } else {
                for operand in &inst.operands {
                    if let TirOperand::Value { name, .. } = operand {
                        incoming.insert(name.clone());
                    }
                }
            }
        }
    }
    (results, incoming)
}

#[cfg(test)]
pub(in crate::native) fn build(
    body: &[String],
    entry_label: &str,
    named_types: &HashMap<String, LlType>,
) -> Result<TirFunction, String> {
    let mut blocks: Vec<TirBlock> = Vec::new();
    let mut value_types: HashMap<String, LlType> = HashMap::default();
    let mut pointer_pointees: HashMap<String, LlType> = HashMap::default();

    let mut cur_label = entry_label.to_string();
    let mut cur_insts: Vec<TirInst> = Vec::new();
    let mut cur_term: Option<TirTerminator> = None;
    let mut cur_term_text = String::new();

    for raw in body {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(label) = parse_block_label(line) {
            if cur_term.is_some() || !cur_insts.is_empty() {
                blocks.push(finish_flat_block(
                    cur_label,
                    cur_insts,
                    cur_term,
                    cur_term_text,
                )?);
                cur_insts = Vec::new();
                cur_term = None;
                cur_term_text = String::new();
            }
            cur_label = label;
            continue;
        }
        if let Some(term) = parse_terminator(line) {
            cur_term = Some(term);
            cur_term_text = line.to_string();
            continue;
        }
        push_inst_line(
            line,
            named_types,
            Some(&mut value_types),
            Some(&mut pointer_pointees),
            &mut cur_insts,
            false,
        );
    }
    if !cur_insts.is_empty() || cur_term.is_some() || !blocks.is_empty() {
        blocks.push(finish_flat_block(
            cur_label,
            cur_insts,
            cur_term,
            cur_term_text,
        )?);
    }

    let (use_pointees, _, byte_view_pointers) = infer_use_pointees(&blocks);
    let (pointer_phi_results, pointer_phi_incoming) = collect_pointer_phi_sets(&blocks);
    let forward_geps = collect_forward_geps(&blocks);
    Ok(TirFunction {
        blocks: blocks.into_iter().map(std::sync::Arc::new).collect(),
        value_types,
        pointer_pointees,
        use_pointees,
        byte_view_pointers,
        pointer_phi_results,
        pointer_phi_incoming,
        forward_geps,
    })
}

#[cfg(test)]
fn finish_flat_block(
    label: String,
    insts: Vec<TirInst>,
    term: Option<TirTerminator>,
    terminator_text: String,
) -> Result<TirBlock, String> {
    let terminator = term.ok_or_else(|| format!("native tir: block {label} has no terminator"))?;
    Ok(TirBlock {
        label,
        insts,
        terminator,
        ret: ret_emit(&terminator_text),
        switch: switch_emit(&terminator_text),
    })
}

pub(in crate::native) fn build_from_blocks(
    blocks: &[crate::native::cfg::BodyBlock],
) -> Result<TirFunction, String> {
    let mut tir_blocks: Vec<std::sync::Arc<TirBlock>> = Vec::new();
    let mut value_types: HashMap<String, LlType> = HashMap::default();
    let mut pointer_pointees: HashMap<String, LlType> = HashMap::default();

    for bb in blocks {
        let Some(carrier) = &bb.typed else {
            return Err(format!(
                "native tir: block {} role={:?} has no typed carrier (unpopulated synthesis site)",
                bb.name, bb.role
            ));
        };
        for inst in &carrier.insts {
            if let (Some(name), Some(ty)) = (&inst.result, &inst.result_ty) {
                value_types.insert(name.clone(), ty.clone());
            }
            if let (Some(name), Some(pointee)) = (&inst.result, &inst.pointer_pointee()) {
                pointer_pointees.insert(name.clone(), pointee.clone());
            }
        }
        tir_blocks.push(std::sync::Arc::clone(carrier));
    }

    let (use_pointees, _, byte_view_pointers) = infer_use_pointees(&tir_blocks);
    let (pointer_phi_results, pointer_phi_incoming) = collect_pointer_phi_sets(&tir_blocks);
    let forward_geps = collect_forward_geps(&tir_blocks);
    Ok(TirFunction {
        blocks: tir_blocks,
        value_types,
        pointer_pointees,
        use_pointees,
        byte_view_pointers,
        pointer_phi_results,
        pointer_phi_incoming,
        forward_geps,
    })
}

#[cfg(test)]
pub(in crate::native) fn lower_block<S: AsRef<str>>(
    name: &str,
    lines: &[S],
    named_types: &HashMap<String, LlType>,
    value_types: Option<&mut HashMap<String, LlType>>,
    pointer_pointees: Option<&mut HashMap<String, LlType>>,
) -> Result<TirBlock, String> {
    lower_block_with_fast_math(name, lines, named_types, value_types, pointer_pointees, false)
}

pub(in crate::native) fn lower_block_with_fast_math<S: AsRef<str>>(
    name: &str,
    lines: &[S],
    named_types: &HashMap<String, LlType>,
    mut value_types: Option<&mut HashMap<String, LlType>>,
    mut pointer_pointees: Option<&mut HashMap<String, LlType>>,
    air_fast_math_enable: bool,
) -> Result<TirBlock, String> {
    let mut cur_insts: Vec<TirInst> = Vec::with_capacity(lines.len().saturating_sub(1));
    let mut cur_term: Option<TirTerminator> = None;
    let mut cur_term_text = String::new();
    for raw in lines {
        let line = raw.as_ref().trim();
        if line.is_empty() {
            continue;
        }
        if let Some(term) = parse_terminator(line) {
            cur_term = Some(term);
            cur_term_text = line.to_string();
            continue;
        }
        push_inst_line(
            line,
            named_types,
            value_types.as_deref_mut(),
            pointer_pointees.as_deref_mut(),
            &mut cur_insts,
            air_fast_math_enable,
        );
    }
    let terminator =
        cur_term.ok_or_else(|| format!("native tir: block {name} has no terminator"))?;
    Ok(TirBlock {
        label: name.to_string(),
        insts: cur_insts,
        terminator,
        ret: ret_emit(&cur_term_text),
        switch: switch_emit(&cur_term_text),
    })
}

pub(in crate::native) fn lower_block_carrier<S: AsRef<str>>(
    name: &str,
    lines: &[S],
    named_types: &HashMap<String, LlType>,
) -> Option<TirBlock> {
    lower_block_with_fast_math(name, lines, named_types, None, None, false).ok()
}

pub(in crate::native) fn lower_block_carrier_with_fast_math<S: AsRef<str>>(
    name: &str,
    lines: &[S],
    named_types: &HashMap<String, LlType>,
    air_fast_math_enable: bool,
) -> Option<TirBlock> {
    lower_block_with_fast_math(name, lines, named_types, None, None, air_fast_math_enable).ok()
}

pub(in crate::native) fn lower_block_carrier_with_prefix(
    name: &str,
    prefix: &TirBlock,
    tail_lines: &[String],
) -> Option<TirBlock> {
    let tail = lower_block_carrier(name, tail_lines, &HashMap::default())?;
    let mut insts = prefix.insts.clone();
    insts.extend(tail.insts);
    Some(TirBlock {
        label: name.to_string(),
        insts,
        terminator: tail.terminator,
        ret: tail.ret,
        switch: tail.switch,
    })
}

pub(in crate::native) fn lower_block_carrier_from_suffix(
    name: &str,
    source: &TirBlock,
    skip: usize,
    terminator_line: &str,
) -> Option<TirBlock> {
    let insts = source.insts.get(skip..)?.to_vec();
    let term = lower_block_carrier(
        name,
        std::slice::from_ref(&terminator_line.to_string()),
        &HashMap::default(),
    )?;
    Some(TirBlock {
        label: name.to_string(),
        insts,
        terminator: term.terminator,
        ret: term.ret,
        switch: term.switch,
    })
}

pub(in crate::native) fn lower_block_carrier_prefix(
    name: &str,
    source: &TirBlock,
    keep: usize,
    terminator_line: &str,
) -> Option<TirBlock> {
    let insts = source.insts.get(..keep)?.to_vec();
    let term = lower_block_carrier(
        name,
        std::slice::from_ref(&terminator_line.to_string()),
        &HashMap::default(),
    )?;
    Some(TirBlock {
        label: name.to_string(),
        insts,
        terminator: term.terminator,
        ret: term.ret,
        switch: term.switch,
    })
}

pub(in crate::native) fn push_inst_line(
    line: &str,
    named_types: &HashMap<String, LlType>,
    value_types: Option<&mut HashMap<String, LlType>>,
    pointer_pointees: Option<&mut HashMap<String, LlType>>,
    cur_insts: &mut Vec<TirInst>,
    air_fast_math_enable: bool,
) {
    // Parse operands and result types without treating LLVM attachments as
    // values (including cast destinations and GEP indices). The module text
    // remains unchanged for reflection and loop-control metadata readers.
    // A void call keeps its full text: `!air.function_groups` on an indirect call is what marks it
    // as a visible-function group call the emitter drops.
    let full_line = line;
    let line = crate::native::lex::instruction_without_attachments(line);
    let rhs = rhs_of(line);
    let mut rhs_words = rhs.split_whitespace();
    let opcode = rhs_words.next().unwrap_or("");
    let (fast_math, float_math_mode) = parse_float_fast_math(rhs, opcode, air_fast_math_enable);

    let mut pointer_pointee: Option<LlType> = None;
    let (result, result_ty) = match resolve_result(line, named_types) {
        Some((name, ty)) => {
            if let (Some(map), Some(ty)) = (value_types, &ty) {
                map.insert(name.clone(), ty.clone());
            }
            if opcode == "getelementptr" && matches!(ty, Some(LlType::Ptr(_))) {
                if let Some(pointee) = resolve_gep_pointee(rhs, named_types) {
                    if let Some(map) = pointer_pointees {
                        map.insert(name.clone(), pointee.clone());
                    }
                    pointer_pointee = Some(pointee);
                }
            }
            (Some(name), ty)
        }
        None => (result_name(line), None),
    };

    let (operands, uses, data) = match opcode {
        "icmp" | "fcmp" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (
                operands,
                uses,
                TirInstData::Compare {
                    predicate: resolve_cmp_predicate(line),
                    rest: resolve_icmp_rest(line, opcode),
                },
            )
        }
        "load" | "store" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (
                operands,
                uses,
                TirInstData::Memory {
                    align: resolve_mem_align(line),
                    load: if opcode == "load" {
                        resolve_load_inst(line, opcode).map(Box::new)
                    } else {
                        None
                    },
                    store: if opcode == "store" {
                        resolve_store(line, opcode).map(Box::new)
                    } else {
                        None
                    },
                },
            )
        }
        "getelementptr" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (
                operands,
                uses,
                TirInstData::Gep {
                    parsed: resolve_gep(line).map(Box::new),
                    pointee: pointer_pointee,
                },
            )
        }
        "call" | "tail" | "musttail" | "notail" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            let after_opcode = rhs[opcode.len()..].trim_start();
            let main_call_text = match opcode {
                "call" => Some(after_opcode),
                _ => after_opcode.strip_prefix("call ").map(str::trim_start),
            };
            let call = main_call_text.and_then(|t| parse_call(t).ok()).map(Box::new);
            let cleaned = strip_comment(line).trim();
            let alias_text = cleaned
                .split_once(" = ")
                .and_then(|(_, r)| strip_call_prefix(r.trim()))
                .or_else(|| strip_call_prefix(cleaned));
            let (alias_from_parsed, alias_override) =
                if call.is_some() && alias_text == main_call_text {
                    (true, None)
                } else {
                    let alias_call = alias_text.and_then(|t| parse_call(t).ok()).map(Box::new);
                    let from_parsed = alias_call.is_some() && call.is_some();
                    (from_parsed, (!from_parsed).then_some(alias_call).flatten())
                };
            let emit_scan = if crate::native::parse::is_ignored_call_line(cleaned) {
                EmitScanData::None
            } else {
                let scan_text = if let Some((_, r)) = cleaned.split_once(" = ") {
                    strip_call_prefix(r.trim())
                } else {
                    strip_call_prefix(cleaned)
                };
                match scan_text {
                    Some(t) if t.contains('@') => {
                        if call.is_some() && Some(t) == main_call_text {
                            EmitScanData::Parsed
                        } else {
                            match parse_call(t) {
                                Ok(_) if call.is_some() => EmitScanData::Parsed,
                                res => EmitScanData::Owned(Box::new(res)),
                            }
                        }
                    }
                    _ => EmitScanData::None,
                }
            };
            let void_line = if matches!(opcode, "call" | "tail") && result.is_none() {
                Some(strip_comment(full_line).trim().to_string())
            } else {
                None
            };
            let value_error = if matches!(opcode, "call" | "tail")
                && result.is_some()
                && call.is_none()
            {
                cleaned
                    .split_once(" = ")
                    .and_then(|(_, r)| strip_call_prefix(r.trim()))
                    .and_then(|text| parse_call(text).err())
            } else {
                None
            };
            (
                operands,
                uses,
                TirInstData::Call {
                    parsed: call,
                    void_line,
                    value_error,
                    alias_from_parsed,
                    alias_override,
                    emit_scan,
                },
            )
        }
        "alloca" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (operands, uses, TirInstData::Alloca(resolve_alloca_ty(line)))
        }
        "phi" => {
            let (phi_incoming, phi_parse_error) = phi_incoming_parse(line);
            let (operands, uses, incoming_values) = if phi_incoming.is_some() {
                (Vec::new(), None, None)
            } else {
                let operands = resolve_operands(line);
                let uses = operands
                    .iter()
                    .any(|o| matches!(o, TirOperand::Unresolved))
                    .then(|| instruction_uses(line, result.as_deref()));
                (operands, uses, resolve_phi_incoming_values(line, opcode))
            };
            (
                operands,
                uses,
                TirInstData::Phi {
                    incoming: phi_incoming,
                    incoming_values,
                    parse_error: phi_parse_error,
                },
            )
        }
        "extractvalue" | "insertvalue" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (
                operands,
                uses,
                TirInstData::Aggregate(resolve_aggregate_indices(line, opcode)),
            )
        }
        "extractelement" | "insertelement" | "shufflevector" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            let diag_line = Some(strip_comment(line).trim().to_string());
            let shuffle_mask = if opcode == "shufflevector" {
                resolve_shuffle_mask(line)
            } else {
                None
            };
            (
                operands,
                uses,
                TirInstData::Element {
                    diag_line,
                    shuffle_mask,
                },
            )
        }
        "bitcast" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            let bitcast = resolve_bitcast(line, opcode);
            let identity = resolve_identity_ptr_bitcast(line).is_some();
            (
                operands,
                uses,
                TirInstData::Bitcast {
                    destination: bitcast.map(|parsed| parsed.1),
                    identity,
                },
            )
        }
        "select" => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (
                operands,
                uses,
                TirInstData::Select(resolve_select_arms(line, opcode).map(Box::new)),
            )
        }
        _ => {
            let operands = resolve_operands(line);
            let uses = operands
                .iter()
                .any(|o| matches!(o, TirOperand::Unresolved))
                .then(|| instruction_uses(line, result.as_deref()));
            (operands, uses, TirInstData::Plain)
        }
    };
    cur_insts.push(TirInst {
        result,
        result_ty,
        uses,
        operands,
        opcode: TirOpcode::new(opcode),
        data: Box::new(TirInstDetails {
            fast_math,
            float_math_mode,
            payload: data,
        }),
    });
}

fn parse_float_fast_math(
    rhs: &str,
    opcode: &str,
    air_fast_math_enable: bool,
) -> (bool, Option<FloatMathMode>) {
    let mut tokens = rhs.split_whitespace();
    tokens.next();
    let mut any_flag = false;
    let mut has_fast = false;
    let mut has_afn = false;
    let mut mode = FloatMathMode {
        not_nan: false,
        not_inf: false,
        signed_zero_insignificant: false,
        allow_reciprocal: false,
        allow_contract: false,
        allow_reassociate: false,
    };
    for token in tokens {
        match token {
            "fast" => {
                any_flag = true;
                has_fast = true;
            }
            "nnan" => {
                any_flag = true;
                mode.not_nan = true;
            }
            "ninf" => {
                any_flag = true;
                mode.not_inf = true;
            }
            "nsz" => {
                any_flag = true;
                mode.signed_zero_insignificant = true;
            }
            "arcp" => {
                any_flag = true;
                mode.allow_reciprocal = true;
            }
            "contract" => {
                any_flag = true;
                mode.allow_contract = true;
            }
            "reassoc" => {
                any_flag = true;
                mode.allow_reassociate = true;
            }
            "afn" => {
                any_flag = true;
                has_afn = true;
            }
            _ => break,
        }
    }
    // AIR 2.x bitcode under MSL -ffast-math (!"air.compile.fast_math_enable") emits the legacy
    // 4-bit fast-math bundle (nnan/ninf/nsz/arcp) because it predates LLVM 6's bit-5 `contract`
    // flag, while stripping all 4 flags on MSL `precise` ops. Only upgrade that exact legacy
    // 4-bit bundle (neither `contract` nor `reassoc` explicitly present) when the module
    // explicitly includes !"air.compile.fast_math_enable" in !air.compile_options; otherwise
    // grant strictly the flags written on the instruction.
    let air_full_bundle = air_fast_math_enable
        && mode.not_nan
        && mode.not_inf
        && mode.signed_zero_insignificant
        && mode.allow_reciprocal
        && !mode.allow_contract
        && !mode.allow_reassociate;
    // Only mark an op eligible for undecorated GLSL.std.450 Fma contraction (`fast_math`) when
    // full fast-math relaxations (including AllowRecip + afn/AllowTransform) are permitted;
    // partial flag sets like `contract reassoc` alone must flow through `emit_float_op_granting`
    // so they never inherit Vulkan's implicit AllowRecip/AllowTransform defaults.
    let fast_math = has_fast
        || air_full_bundle
        || (has_afn
            && mode.not_nan
            && mode.not_inf
            && mode.signed_zero_insignificant
            && mode.allow_reciprocal
            && mode.allow_contract
            && mode.allow_reassociate);
    if !matches!(opcode, "fmul" | "fadd" | "fsub" | "fdiv") {
        return (fast_math, None);
    }
    if !any_flag {
        return (false, Some(mode));
    }
    if has_fast {
        return (
            true,
            Some(FloatMathMode {
                not_nan: true,
                not_inf: true,
                signed_zero_insignificant: true,
                allow_reciprocal: true,
                allow_contract: true,
                allow_reassociate: true,
            }),
        );
    }
    if air_full_bundle {
        mode.allow_contract = true;
        mode.allow_reassociate = true;
    }
    (fast_math, Some(mode))
}

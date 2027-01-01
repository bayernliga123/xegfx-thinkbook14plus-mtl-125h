use super::*;
use crate::fxhash::{HashMap, HashSet};
use crate::native::cfg::BodyBlock;
use crate::native::tir::{TirFunction, TirInst, TirOpcode, TirOperand, TirTerminator};
use std::collections::{BTreeMap, BTreeSet};

// Keep an upper bound only while scaling cannot set the index's sign bit.
fn index_bound(inst: &TirInst, bounds: &HashMap<String, u64>, allow_type_bound: bool) -> Option<u64> {
    let Some(LlType::Int(bits)) = inst.result_ty else { return None };
    let bound = |operand: &TirOperand| match operand {
        TirOperand::Value { name, .. } => bounds.get(name).copied(),
        TirOperand::Const { value: LlValue::Int(n) | LlValue::Hex(n), .. } => Some(*n),
        TirOperand::Const { value: LlValue::SignedInt(n), .. } => u64::try_from(*n).ok(),
        _ => None,
    };
    let max = match (&inst.opcode, inst.operands.as_slice()) {
        (TirOpcode::ZExt, [a @ TirOperand::Value { ty: LlType::Int(width), .. }]) => {
            bound(a).or_else(|| allow_type_bound.then_some(1u64.checked_shl(*width)? - 1))?
        }
        (TirOpcode::SExt, [a]) => bound(a)?,
        (TirOpcode::And, [a, b]) => bound(a).into_iter().chain(bound(b)).min()?,
        (TirOpcode::URem, [a, b @ TirOperand::Const { .. }]) => {
            let last = bound(b)?.checked_sub(1)?;
            bound(a).map_or(last, |n| n.min(last))
        }
        (TirOpcode::Add, [a, b]) => bound(a)?.checked_add(bound(b)?)?,
        // a walk that counts down: `last - i`
        (TirOpcode::Sub, [a @ TirOperand::Const { .. }, b]) => {
            let from = bound(a)?;
            (bound(b)? <= from).then_some(from)?
        }
        (TirOpcode::Mul, [a, b]) => bound(a)?.checked_mul(bound(b)?)?,
        (TirOpcode::Shl, [a, b]) => {
            let shift = u32::try_from(bound(b)?).ok()?;
            bound(a)?.checked_mul(1u64.checked_shl(shift)?)?
        }
        _ => return None,
    };
    (max < 1u64.checked_shl(bits.checked_sub(1)?)?).then_some(max)
}

fn loop_index_bound(
    f: &LlFunction, header: &str, phi: &TirInst, defs: &HashMap<&str, &TirInst>,
) -> Option<u64> {
    let (LlType::Int(bits), incoming) = phi.phi_incoming().as_ref()? else { return None };
    let (start, next, latch) = match incoming.as_slice() {
        [(LlValue::Int(start), _), (LlValue::Local(next), latch)]
        | [(LlValue::Local(next), latch), (LlValue::Int(start), _)] => (*start, next, latch),
        _ => return None,
    };
    let add = defs.get(next.as_str())?;
    if let (TirOpcode::Add, [TirOperand::Value { name, .. }, TirOperand::Const { value: LlValue::SignedInt(..=-1), .. }]) =
        (&add.opcode, add.operands.as_slice())
    {
        // Counting down, the first turn has the largest index.
        return (phi.result.as_ref() == Some(name) && start < 1u64.checked_shl(bits.checked_sub(1)?)?).then_some(start);
    }
    let step = match (&add.opcode, add.operands.as_slice()) {
        (TirOpcode::Add, [TirOperand::Value { name, .. }, TirOperand::Const { value: LlValue::Int(n), .. }])
        | (TirOpcode::Add, [TirOperand::Const { value: LlValue::Int(n), .. }, TirOperand::Value { name, .. }])
            if phi.result.as_ref() == Some(name) && *n > 0 => *n,
        _ => return None,
    };
    let block = f.blocks.iter().find(|b| &b.name == latch)?.typed.as_deref()?;
    let TirTerminator::BrCond { cond, t, f } = &block.terminator else { return None };
    let cmp = defs.get(cond.as_str())?;
    let [TirOperand::Value { name, .. }, TirOperand::Const { value: LlValue::Int(end), .. }] =
        cmp.operands.as_slice() else { return None };
    if cmp.opcode != TirOpcode::ICmp || name != next || t == f {
        return None;
    }
    let distance = end.checked_sub(start)?;
    match cmp.cmp_predicate().as_deref()? {
        "eq" if f == header && distance % step == 0 => {}
        "ne" if t == header && distance % step == 0 => {}
        "ult" if t == header => {}
        _ => return None,
    }
    let last = start + (distance.checked_sub(1)? / step) * step;
    // A wrapping increment need not take the exit.
    (last.checked_add(step)? <= 1u64.checked_shl(bits.checked_sub(1)?)?).then_some(last)
}

/// The array or the vector inside a struct member that the last index of a path counts in. Its elements may be wrapped:
/// `{i32}`, as in an array of atomics.
struct MemberRow<'a> {
    index: &'a TypedValue,
    len: u32,
    lanes: bool,
    /// The path up to the last index is the place of the record itself: a pointer to the record may have this type.
    first: bool,
}

fn member_row<'a>(ir: &LlModule, gep: &'a LlGep) -> Option<MemberRow<'a>> {
    if !matches!(gep.base.ty, LlType::Ptr(0 | 3)) || gep.indices.len() < 3 {
        return None;
    }
    let last = gep.indices.iter().rposition(|index| const_index(Some(index)) != Some(0))?;
    let mut found = None;
    let mut ty = &gep.source_ty;
    // elements of the member per element of `ty`; none outside of a member and in a row that is chosen at run time
    let (mut rows, mut first) = (None::<u32>, false);
    for (i, index) in gep.indices.iter().enumerate().skip(1) {
        while let LlType::Named(name) = ty {
            ty = ir.types.get(name)?;
        }
        ty = match ty {
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let field = const_index(Some(index))? as usize;
                if fields.len() > 1 {
                    if found.is_some() {
                        return None;
                    }
                    (rows, first) = (Some(1), field == 0);
                }
                fields.get(field)?
            }
            LlType::Array(elem, n) | LlType::Vector(elem, n) => {
                if i > last {
                    return None;
                }
                if i == last {
                    // a row of three lanes takes the room of four
                    let len = if matches!(ty, LlType::Vector(_, 3)) { (rows? - 1).checked_mul(4)?.checked_add(3)? } else { n.checked_mul(rows?)? };
                    found = Some(MemberRow { index, len, lanes: matches!(ty, LlType::Vector(..)), first });
                }
                // `m[0][0]` with a last index past the first row still counts from the start of the member
                rows = rows.filter(|_| const_index(Some(index)) == Some(0)).and_then(|rows| n.checked_mul(rows));
                elem
            }
            _ => return None,
        };
    }
    found
}

/// A constant last index that leaves the member its rows are in: `{[2 x <4 x i8>], ..}, 0, 0, 0, 16` is byte 16 of the
/// record, in another member or in a part of one. A run-time row is taken as row 0. Answers the element and the count.
pub(in crate::native) fn constant_overrun(ir: &LlModule, source: &LlType, indices: &[TypedValue]) -> Option<(u64, u64)> {
    let last = u64::from(const_index(indices.last())?);
    let (mut ty, mut member, mut at, mut len) = (source, false, 0u64, 1u64);
    for (i, index) in indices.iter().enumerate().skip(1) {
        while let LlType::Named(name) = ty {
            ty = ir.types.get(name)?;
        }
        ty = match ty {
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                if fields.len() > 1 {
                    (member, at, len) = (true, 0, 1);
                }
                fields.get(const_index(Some(index))? as usize)?
            }
            LlType::Array(elem, n) | LlType::Vector(elem, n) => {
                let n = if matches!(ty, LlType::Vector(_, 3)) { 4 } else { u64::from(*n) };
                let index = if i + 1 == indices.len() { last } else { u64::from(const_index(Some(index)).unwrap_or(0)) };
                (at, len) = (at.checked_mul(n)?.checked_add(index)?, len.checked_mul(n)?);
                elem
            }
            _ => return None,
        };
    }
    (member && at >= len).then_some((at, len))
}

// AIR also spells the word index as (c << 2) + k or (c << 2) | ((k + c) & 3).
// The low bits alone can cross the member, even when the record number is unknown. Also answers whether the bound is
// that of the whole index.
fn member_index(
    index: &TypedValue, bounds: &HashMap<String, u64>, defs: &HashMap<&str, &TirInst>,
) -> Option<(u64, bool)> {
    let LlValue::Local(local) = &index.value else {
        return Some((u64::try_from(const_index_i64(index)?).ok()?, true));
    };
    let mut name = local;
    for _ in 0..defs.len() {
        if let Some(&max) = bounds.get(name) {
            return Some((max, true));
        }
        let inst = defs.get(name.as_str())?;
        match (&inst.opcode, inst.operands.as_slice()) {
            (TirOpcode::ZExt, [TirOperand::Value { name: src, .. }]) => name = src,
            (TirOpcode::Add | TirOpcode::Or, [TirOperand::Value { name: a, .. }, TirOperand::Value { name: b, .. }]) => {
                for (hi, lo) in [(a, b), (b, a)] {
                    let Some(shift) = defs.get(hi.as_str()) else { continue };
                    if let (TirOpcode::Shl, [_, TirOperand::Const { value: LlValue::Int(n), .. }]) =
                        (&shift.opcode, shift.operands.as_slice())
                    {
                        return bounds.get(lo).copied().filter(|max| *n < 64 && *max < (1u64 << *n)).map(|max| (max, false));
                    }
                }
                return None;
            }
            _ => return None,
        }
    }
    None
}

/// The largest value of a lane number that a compiler has proven to be one, beyond what `index_bound` follows.
fn lane_bound(value: &LlValue, bounds: &HashMap<String, u64>, defs: &HashMap<&str, &TirInst>, depth: u32) -> Option<u64> {
    let name = match value {
        LlValue::Local(name) => name,
        LlValue::Int(n) => return Some(*n),
        _ => return None,
    };
    if let Some(&max) = bounds.get(name) {
        return Some(max);
    }
    let inst = defs.get(name.as_str()).filter(|_| depth < 8)?;
    let of = |value: &LlValue| lane_bound(value, bounds, defs, depth + 1);
    let operand = |n: usize| inst.operands.get(n).and_then(TirOperand::as_typed_value);
    match inst.opcode {
        TirOpcode::ZExt | TirOpcode::Trunc | TirOpcode::Freeze => {
            let from = operand(0)?;
            of(&from.value).or_else(|| (from.ty == LlType::Int(1)).then_some(1))
        }
        TirOpcode::SExt | TirOpcode::UDiv => of(&operand(0)?.value),
        TirOpcode::And => of(&operand(0)?.value).into_iter().chain(of(&operand(1)?.value)).min(),
        TirOpcode::URem => of(&operand(1)?.value)?.checked_sub(1),
        TirOpcode::Or | TirOpcode::Xor => Some((of(&operand(0)?.value)? | of(&operand(1)?.value)?).checked_add(1)?.checked_next_power_of_two()? - 1),
        TirOpcode::Add => of(&operand(0)?.value)?.checked_add(of(&operand(1)?.value)?),
        TirOpcode::LShr => {
            let (from, LlValue::Int(shift)) = (operand(0)?, operand(1)?.value) else { return None };
            let LlType::Int(bits @ 1..=64) = from.ty else { return None };
            of(&from.value).unwrap_or(u64::MAX >> (64 - bits)).checked_shr(shift.try_into().ok()?)
        }
        TirOpcode::Select | TirOpcode::Phi => {
            // Phis that only pass on each other's values are one choice.
            let (mut seen, mut at, mut max) = (vec![name.as_str()], 0, 0);
            while let Some(&choice) = seen.get(at) {
                at += 1;
                let inst = defs.get(choice)?;
                let values: Vec<&LlValue> = if let Some(arms) = inst.select_arms().as_deref() {
                    vec![&arms.0.value, &arms.1.value]
                } else {
                    inst.phi_incoming().as_ref()?.1.iter().map(|(value, _)| value).collect()
                };
                for value in values {
                    match value {
                        LlValue::Local(name) if !bounds.contains_key(name)
                            && defs.get(name.as_str()).is_some_and(|inst| matches!(inst.opcode, TirOpcode::Select | TirOpcode::Phi)) =>
                        {
                            if !seen.contains(&name.as_str()) {
                                seen.push(name);
                            }
                        }
                        value => max = of(value)?.max(max),
                    }
                }
            }
            Some(max)
        }
        _ => {
            let call = inst.call().as_deref()?;
            let arg = |n: usize| call.args.get(n).and_then(|arg| of(&arg.value));
            if call.callee.starts_with("air.min.u.") || call.callee.starts_with("llvm.umin.") {
                arg(0).into_iter().chain(arg(1)).min()
            } else if call.callee.starts_with("air.clamp.") {
                arg(2)
            } else {
                None
            }
        }
    }
}

/// What keeps a value small on the way to a block.
struct Guards<'a, 'b> {
    bounds: &'b HashMap<String, u64>,
    defs: &'b HashMap<&'a str, &'a TirInst>,
    ends: HashMap<&'a str, &'a TirTerminator>,
    before: HashMap<&'a str, Vec<&'a str>>,
    phi_blocks: HashMap<&'a str, &'a str>,
}

impl<'a, 'b> Guards<'a, 'b> {
    fn new(f: &'a LlFunction, bounds: &'b HashMap<String, u64>, defs: &'b HashMap<&'a str, &'a TirInst>) -> Self {
        let mut all = Guards { bounds, defs, ends: HashMap::default(), before: HashMap::default(), phi_blocks: HashMap::default() };
        for (b, t) in f.blocks.iter().filter_map(|b| Some((b, b.typed.as_deref()?))) {
            all.ends.insert(&b.name, &t.terminator);
            for to in t.terminator.successors() {
                all.before.entry(to).or_default().push(&b.name);
            }
            all.phi_blocks.extend(t.insts.iter().filter(|i| i.opcode == TirOpcode::Phi).filter_map(|i| Some((i.result.as_deref()?, b.name.as_str()))));
        }
        all
    }

    /// Whether the value is below `len` in `block`: by its own bound, by a branch before it, or because every value a loop
    /// gives it is. `next`: on the way from `block` to that one. `phis` are the choices that the answer is asked for: their earlier values are below already.
    fn below(&self, block: &str, next: Option<&str>, value: &LlValue, len: u64, phis: &mut Vec<(String, u64)>) -> bool {
        if lane_bound(value, self.bounds, self.defs, 0).is_some_and(|max| max < len) {
            return true;
        }
        let (mut names, mut value, mut last) = (HashSet::default(), value.clone(), None);
        while let LlValue::Local(name) = value {
            last = self.defs.get(name.as_str());
            value = match last {
                Some(inst) if matches!(inst.opcode, TirOpcode::ZExt | TirOpcode::SExt | TirOpcode::Freeze) => {
                    inst.operands.first().and_then(TirOperand::as_typed_value).map_or(LlValue::Undef, |from| from.value)
                }
                _ => LlValue::Undef,
            };
            names.insert(name);
        }
        if next.is_some_and(|next| self.branch_below(block, next, &names, len)) {
            return true;
        }
        let mut at = block;
        for _ in 0..16 {
            let Some(&[from]) = self.before.get(at).map(Vec::as_slice) else { break };
            if self.branch_below(from, at, &names, len) {
                return true;
            }
            at = from;
        }
        let Some(inst) = last else { return false };
        match (&inst.opcode, inst.operands.as_slice()) {
            (TirOpcode::Phi, _) => {
                let Some((name, (_, arms))) = inst.result.as_ref().zip(inst.phi_incoming().as_ref()) else { return false };
                if phis.iter().any(|(phi, below)| phi == name && *below == len) {
                    return true;
                }
                if phis.len() == 6 {
                    return false;
                }
                phis.push((name.clone(), len));
                let to = self.phi_blocks[name.as_str()];
                let all = arms.iter().all(|(value, from)| self.below(from, Some(to), value, len, phis));
                phis.pop();
                all
            }
            (TirOpcode::Add, [x, TirOperand::Const { value: LlValue::Int(step), .. }]) if *step < len => {
                x.as_typed_value().is_some_and(|x| self.below(block, next, &x.value, len - step, phis))
            }
            _ => false,
        }
    }

    /// Whether the branch from one block to the next is only taken with one of the names below `len`.
    fn branch_below(&self, from: &str, to: &str, names: &HashSet<String>, len: u64) -> bool {
        let Some(TirTerminator::BrCond { cond, t, f }) = self.ends.get(from) else { return false };
        let Some(cmp) = self.defs.get(cond.as_str()).filter(|cmp| cmp.opcode == TirOpcode::ICmp && t != f) else { return false };
        let [TirOperand::Value { name, .. }, TirOperand::Const { value: LlValue::Int(end), .. }] = cmp.operands.as_slice() else { return false };
        let end = match (cmp.cmp_predicate().as_deref(), t == to) {
            (Some("ult" | "slt"), true) | (Some("uge" | "sge"), false) => Some(*end),
            (Some("ule" | "sle"), true) | (Some("ugt" | "sgt"), false) => end.checked_add(1),
            _ => None,
        };
        names.contains(name) && end.is_some_and(|end| end <= len)
    }
}

/// Where a constant path ends in the arrays or the vector of a member: the element from the start of the member, the
/// elements of the member, and whether the member may be meant for the record itself.
fn place_in_member(ir: &LlModule, gep: &LlGep) -> Option<(i64, u32, bool)> {
    let (mut ty, mut place) = (&gep.source_ty, None::<(i64, u32, bool)>);
    for index in gep.indices.iter().skip(1) {
        while let LlType::Named(name) = ty {
            ty = ir.types.get(name)?;
        }
        ty = match ty {
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let field = const_index(Some(index))? as usize;
                if fields.len() > 1 {
                    place = Some((0, 1, field == 0));
                }
                fields.get(field)?
            }
            LlType::Array(elem, n) | LlType::Vector(elem, n) => {
                let lanes = matches!(ty, LlType::Vector(..));
                if let Some((at, len, first)) = place {
                    let row = if lanes && *n == 3 { 4 } else { *n };
                    let len = len.checked_mul(row)?.checked_sub(row - *n)?;
                    place = Some((at.checked_mul(row.into())?.checked_add(const_index(Some(index))?.into())?, len, first || lanes));
                }
                elem
            }
            _ => return None,
        };
    }
    place
}

/// Pointers that a loop moves on from a place in a member: `for (..) p += 3`. Those that leave the member, and those in a
/// first member whose number of turns is not known.
fn walking_pointers<'a>(
    ir: &LlModule, f: &'a LlFunction, bounds: &HashMap<String, u64>, defs: &HashMap<&'a str, &'a TirInst>,
) -> Vec<(&'a str, &'a LlGep, u64, u32)> {
    let mut found = Vec::new();
    for t in f.blocks.iter().filter_map(|b| b.typed.as_deref()) {
        for phi in t.insts.iter().filter(|inst| inst.opcode == TirOpcode::Phi && matches!(inst.result_ty, Some(LlType::Ptr(0 | 3)))) {
            let Some((name, (_, arms))) = phi.result.as_deref().zip(phi.phi_incoming().as_ref()) else { continue };
            let (mut start, mut step, mut next) = (None, None, "");
            for (value, _) in arms {
                if let LlValue::Local(value) = value {
                    next = value;
                }
                let gep = match value {
                    LlValue::Local(value) => defs.get(value.as_str()).and_then(|inst| inst.gep().as_deref()),
                    LlValue::Gep(gep) => Some(gep.as_ref()),
                    _ => None,
                };
                match gep {
                    Some(gep) if gep.indices.len() == 1 && gep.base.value == LlValue::Local(name.to_owned()) => step = gep.indices.first().map(|step| (step, next)),
                    Some(gep) => start = place_in_member(ir, gep).map(|place| (gep, place)).or(start),
                    None => {}
                }
            }
            let (Some((gep, (at, len, first))), Some((step, next))) = (start, step) else { continue };
            // The turns are those of a counter in the same block.
            let last = t.insts.iter().filter(|inst| inst.opcode == TirOpcode::Phi).find_map(|counter| {
                let last = bounds.get(counter.result.as_deref()?)?;
                let by = counter.phi_incoming().as_ref()?.1.iter().find_map(|(next, _)| match next {
                    LlValue::Local(next) => match defs.get(next.as_str())?.operands.as_slice() {
                        [_, TirOperand::Const { value: LlValue::Int(by), .. }] => Some(*by),
                        _ => None,
                    },
                    _ => None,
                })?;
                last.checked_div(by)
            });
            // `p += 3; *p = x` goes one step further.
            let moved = f.carrier_insts().any(|inst| {
                let mut used = false;
                inst.visit_uses(|name| used |= name == next);
                used && inst.result != phi.result && inst.opcode != TirOpcode::ICmp
            });
            let last = last.map(|last| last + u64::from(moved));
            let end = last.zip(const_index_i64(step)).and_then(|(turns, step)| at.checked_add(step.checked_mul(turns.try_into().ok()?)?));
            match end {
                Some(end) if (0..i64::from(len)).contains(&end) => {}
                Some(end) => found.push((name, gep, end.unsigned_abs(), len)),
                None if first => found.push((name, gep, u64::MAX, len)),
                None => {}
            }
        }
    }
    found
}

// Inspect the original backedge before structured emission splits the latch.
// `certain`: a mask or a remainder does not count, because the index may never reach its limit.
pub(in crate::native) fn member_overruns<'a>(
    ir: &LlModule, f: &'a LlFunction, certain: bool,
) -> Vec<(&'a str, &'a LlGep, u64, u32)> {
    let insts = f.blocks.iter().flat_map(|b| b.typed.iter().flat_map(move |t| t.insts.iter().map(move |inst| (b.name.as_str(), inst))));
    let candidates: Vec<_> = insts.filter_map(|(block, inst)| {
        let gep = inst.gep().as_deref()?;
        let row = member_row(ir, gep)?;
        // `neighbour_member_gep` names the member that a constant step reaches.
        if const_index(Some(row.index)).is_some() {
            return None;
        }
        Some((block, inst.result.as_deref()?, gep, row))
    }).collect();
    if candidates.is_empty() && !f.carrier_insts().any(|inst| inst.opcode == TirOpcode::Phi && matches!(inst.result_ty, Some(LlType::Ptr(0 | 3)))) {
        return Vec::new();
    }
    let defs = f.carrier_insts().filter_map(|inst| Some((inst.result.as_deref()?, inst))).collect();
    let mut bounds = HashMap::default();
    for block in f.blocks.iter().filter_map(|b| b.typed.as_deref()) {
        for inst in &block.insts {
            let Some(result) = &inst.result else { continue };
            let max = if inst.opcode == TirOpcode::Phi {
                loop_index_bound(f, &block.label, inst, &defs)
            } else if certain && matches!(inst.opcode, TirOpcode::And | TirOpcode::URem) {
                None
            } else {
                // A zext's type ceiling alone says nothing about the values used.
                index_bound(inst, &bounds, false)
            };
            if let Some(max) = max {
                bounds.insert(result.clone(), max);
            }
        }
    }
    let guards = Guards::new(f, &bounds, &defs);
    candidates.iter().filter_map(|(block, name, gep, row)| {
        let (index, len) = (row.index, u64::from(row.len));
        let walk = Some((*name, *gep, u64::MAX, row.len));
        match member_index(index, &bounds, &defs) {
            Some((max, _)) if max >= len => return Some((*name, *gep, max, row.len)),
            Some((_, true)) => return None,
            _ => {}
        }
        // A pointer to the first scalar of a record looks like one to an element of its first member. No compiler makes
        // a pointer to a lane whose number it cannot prove (`v[k]` is an extractelement).
        if !(row.lanes || row.first) || guards.below(block, None, &index.value, len, &mut Vec::new()) {
            return None;
        }
        // `r.m1[k]` next to it keeps `r.m0[k]` inside the member too.
        let shared = candidates.iter().any(|(other, .., row)| {
            other == block && !row.first && !row.lanes && u64::from(row.len) <= len && row.index == index
        });
        walk.filter(|_| !shared)
    }).chain(walking_pointers(ir, f, &bounds, &defs)).collect()
}

fn ordinary_cfg_shape_key(blocks: &[BodyBlock]) -> String {
    let labels = blocks
        .iter()
        .enumerate()
        .map(|(index, block)| (block.name.as_str(), index))
        .collect::<HashMap<_, _>>();
    let mut key = String::new();
    for block in blocks {
        key.push_str(&format!("{:?}:", block.role));
        let Some(typed) = block.typed.as_deref() else {
            key.push_str("untyped;");
            continue;
        };
        let tag = match &typed.terminator {
            TirTerminator::Br(_) => "b",
            TirTerminator::BrCond { .. } => "c",
            TirTerminator::Switch { cases, .. } => {
                key.push_str(&format!("s{},", cases.len()));
                "s"
            }
            TirTerminator::Ret(Some(_)) => "rv",
            TirTerminator::Ret(None) => "r",
            TirTerminator::Unreachable => "u",
        };
        key.push_str(tag);
        for successor in typed.terminator.successors() {
            key.push(',');
            key.push_str(
                &labels
                    .get(successor)
                    .map(|index| index.to_string())
                    .unwrap_or_else(|| "?".to_string()),
            );
        }
        key.push(';');
    }
    key
}

fn bda_forward_address_values(
    tir: &TirFunction,
    seeds: &HashSet<String>,
    opaque: &HashSet<String>,
) -> HashSet<String> {
    struct Node {
        dependencies: Vec<String>,
        literal_anchor: bool,
        supported: bool,
    }

    let value_dependencies = |values: Vec<&LlValue>| {
        let mut dependencies = Vec::new();
        let mut literal_anchor = false;
        let mut supported = true;
        for value in values {
            match value {
                LlValue::Local(name) => dependencies.push(name.clone()),
                LlValue::Zero | LlValue::Undef => literal_anchor = true,
                _ => supported = false,
            }
        }
        (dependencies, literal_anchor, supported)
    };

    let mut nodes = HashMap::<String, Node>::default();
    for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
        let Some(result) = &inst.result else {
            continue;
        };
        let result_is_device_pointer = match inst.opcode {
            TirOpcode::GetElementPtr => inst
                .gep()
                .as_ref()
                .is_some_and(|gep| matches!(gep.base.ty, LlType::Ptr(1))),
            TirOpcode::Bitcast => inst.bitcast().is_some_and(|(_, destination)| {
                matches!(
                    crate::native::parse::parse_type(destination),
                    Ok(LlType::Ptr(1))
                )
            }),
            TirOpcode::Phi => inst
                .phi_incoming()
                .as_ref()
                .is_some_and(|(ty, _)| matches!(ty, LlType::Ptr(1))),
            TirOpcode::Select => {
                inst.select_arms()
                    .as_deref()
                    .is_some_and(|(true_value, false_value)| {
                        matches!(true_value.ty, LlType::Ptr(1))
                            && matches!(false_value.ty, LlType::Ptr(1))
                    })
            }
            TirOpcode::Freeze | TirOpcode::Metal2VulkanInlineParameter => inst
                .operands
                .first()
                .and_then(TirOperand::as_typed_value)
                .is_some_and(|value| matches!(value.ty, LlType::Ptr(1 | 2))),
            TirOpcode::Load => inst
                .load()
                .as_deref()
                .is_some_and(|load| matches!(load.result_ty, LlType::Ptr(1 | 2))),
            _ => matches!(inst.result_ty, Some(LlType::Ptr(1))),
        };
        if !result_is_device_pointer {
            continue;
        }
        if opaque.contains(result) {
            continue;
        }
        let (dependencies, literal_anchor, supported) = match inst.opcode {
            TirOpcode::GetElementPtr => inst
                .gep()
                .as_ref()
                .map(|gep| value_dependencies(vec![&gep.base.value]))
                .unwrap_or_default(),
            TirOpcode::Bitcast
            | TirOpcode::AddrSpaceCast
            | TirOpcode::Freeze
            | TirOpcode::Metal2VulkanInlineParameter => inst
                .operands
                .first()
                .and_then(TirOperand::as_typed_value)
                .map(|value| value_dependencies(vec![&value.value]))
                .unwrap_or_default(),
            TirOpcode::Load => (Vec::new(), true, true),
            TirOpcode::Phi => inst
                .phi_values()
                .map(|values| value_dependencies(values.collect()))
                .unwrap_or_default(),
            TirOpcode::Select => inst
                .select_arms()
                .as_deref()
                .map(|(true_value, false_value)| {
                    value_dependencies(vec![&true_value.value, &false_value.value])
                })
                .unwrap_or_default(),
            _ => (Vec::new(), false, false),
        };
        nodes.insert(
            result.clone(),
            Node {
                dependencies,
                literal_anchor,
                supported,
            },
        );
    }

    let mut valid = nodes
        .iter()
        .filter_map(|(name, node)| node.supported.then_some(name.clone()))
        .chain(seeds.iter().cloned())
        .collect::<HashSet<_>>();
    loop {
        let rejected = nodes
            .iter()
            .filter(|(name, node)| {
                valid.contains(*name)
                    && node
                        .dependencies
                        .iter()
                        .any(|dependency| !valid.contains(dependency))
            })
            .map(|(name, _)| name.clone())
            .collect::<Vec<_>>();
        if rejected.is_empty() {
            break;
        }
        for name in rejected {
            valid.remove(&name);
        }
    }
    let mut anchored = seeds.clone();
    loop {
        let additions = nodes
            .iter()
            .filter(|(name, node)| {
                valid.contains(*name)
                    && !anchored.contains(*name)
                    && (node.literal_anchor
                        || node
                            .dependencies
                            .iter()
                            .any(|dependency| anchored.contains(dependency)))
            })
            .map(|(name, _)| name.clone())
            .collect::<Vec<_>>();
        if additions.is_empty() {
            break;
        }
        anchored.extend(additions);
    }
    anchored.retain(|name| valid.contains(name));
    anchored
}

pub(in crate::native::emitter) fn is_air_texture_operation(callee: &str) -> bool {
    crate::air_intrinsics::air_image_intrinsic(callee) && !callee.starts_with("air.get_null_texture")
}

/// Pointer values that reach a texture or sampler operand through `phi` and `select`, in the body as it is
/// emitted: restructuring the control flow adds phis that the module-wide set of texture pointers does not name.
fn handle_merge_values(
    tir: &crate::native::tir::TirFunction,
    pointers: &HashSet<String>,
    ty: LlType,
) -> HashSet<String> {
    let mut out = pointers.clone();
    let insts = || tir.blocks.iter().flat_map(|block| &block.insts);
    for call in insts().filter_map(|inst| inst.call().as_ref()) {
        if is_air_texture_operation(&call.callee) {
            for argument in &call.args {
                if argument.ty == ty {
                    if let LlValue::Local(name) = &argument.value {
                        out.insert(name.clone());
                    }
                }
            }
        }
    }
    let mut changed = true;
    while changed {
        changed = false;
        for inst in insts() {
            if !inst.result.as_ref().is_some_and(|result| out.contains(result)) {
                continue;
            }
            // the result type of a phi or select is on its operands
            let mut sources = Vec::new();
            if let Some((phi_ty, incoming)) = inst.phi_incoming() {
                if *phi_ty == ty {
                    sources.extend(incoming.iter().map(|(value, _)| value.clone()));
                }
            }
            if let Some((when_true, when_false)) = inst.select_arms().as_deref() {
                if when_true.ty == ty {
                    sources.extend([when_true.value.clone(), when_false.value.clone()]);
                }
            }
            for source in sources {
                if let LlValue::Local(name) = source {
                    changed |= out.insert(name);
                }
            }
        }
    }
    out
}

fn sampler_operand_values(function: &LlFunction) -> HashSet<String> {
    let mut out = HashSet::default();
    for instruction in function.carrier_insts() {
        let Some(call) = instruction.call().as_deref() else {
            continue;
        };
        if !is_air_texture_operation(&call.callee) {
            continue;
        }
        for argument in &call.args {
            if let (LlValue::Local(name), LlType::Ptr(2)) = (&argument.value, &argument.ty) {
                out.insert(name.clone());
            }
        }
    }
    out
}

pub(in crate::native) fn opaque_resource_pointer_values_by_function(
    ir: &LlModule,
) -> HashMap<String, HashSet<String>> {
    let functions = ir
        .functions
        .iter()
        .map(|function| (function.name.as_str(), function))
        .collect::<HashMap<_, _>>();
    let mut opaque_params = HashSet::<(String, usize)>::default();

    for function in &ir.functions {
        let params = function
            .params
            .iter()
            .enumerate()
            .map(|(index, (name, _))| (name.as_str(), index))
            .collect::<HashMap<_, _>>();
        for instruction in function.carrier_insts() {
            let Some(call) = instruction.call().as_deref() else {
                continue;
            };
            if !is_air_texture_operation(&call.callee) {
                continue;
            }
            for argument in &call.args {
                let LlValue::Local(name) = &argument.value else {
                    continue;
                };
                if matches!(argument.ty, LlType::Ptr(1)) {
                    if let Some(index) = params.get(name.as_str()) {
                        opaque_params.insert((function.name.clone(), *index));
                    }
                }
            }
        }
    }

    let mut changed = true;
    while changed {
        changed = false;
        for function in &ir.functions {
            let params = function
                .params
                .iter()
                .enumerate()
                .map(|(index, (name, _))| (name.as_str(), index))
                .collect::<HashMap<_, _>>();
            for instruction in function.carrier_insts() {
                let Some(call) = instruction.call().as_deref() else {
                    continue;
                };
                if !functions.contains_key(call.callee.as_str()) {
                    continue;
                }
                for (callee_index, argument) in call.args.iter().enumerate() {
                    if !opaque_params.contains(&(call.callee.clone(), callee_index)) {
                        continue;
                    }
                    let LlValue::Local(name) = &argument.value else {
                        continue;
                    };
                    if let Some(caller_index) = params.get(name.as_str()) {
                        changed |= opaque_params.insert((function.name.clone(), *caller_index));
                    }
                }
            }
        }
    }

    ir.functions
        .iter()
        .map(|function| {
            let mut opaque = HashSet::default();
            for instruction in function.carrier_insts() {
                let Some(call) = instruction.call().as_deref() else {
                    continue;
                };
                for (index, argument) in call.args.iter().enumerate() {
                    let direct_texture = is_air_texture_operation(&call.callee)
                        && matches!(argument.ty, LlType::Ptr(1));
                    let helper_texture = opaque_params.contains(&(call.callee.clone(), index));
                    if direct_texture || helper_texture {
                        if let LlValue::Local(name) = &argument.value {
                            opaque.insert(name.clone());
                        }
                    }
                }
            }
            let mut changed = true;
            while changed {
                changed = false;
                for instruction in function.carrier_insts() {
                    let Some(result) = instruction.result.as_ref() else {
                        continue;
                    };
                    if !matches!(instruction.result_ty, Some(LlType::Ptr(1)))
                        || !matches!(
                            instruction.opcode.as_str(),
                            "bitcast" | "freeze" | "phi" | "select"
                        )
                    {
                        continue;
                    }
                    let mut operands = Vec::new();
                    instruction.visit_uses(|name| operands.push(name.to_owned()));
                    if opaque.contains(result) {
                        for operand in operands {
                            changed |= opaque.insert(operand);
                        }
                    } else if operands.iter().any(|operand| opaque.contains(operand)) {
                        changed |= opaque.insert(result.clone());
                    }
                }
            }
            (function.name.clone(), opaque)
        })
        .collect()
}

impl Emitter {
    pub(super) fn prepare_member_walks(&mut self) -> Result<(), String> {
        let mut params = Vec::new();
        for f in &self.ir.functions {
            for (name, gep, max, len) in member_overruns(&self.ir, f, crate::loose_walks_on()) {
                let key = match &gep.base.value {
                    LlValue::Local(base) => (f.name.clone(), base.clone()),
                    LlValue::Global(base) => (String::new(), base.clone()),
                    _ => continue,
                };
                if self.ir.byte_storage_roots.contains(&key) {
                    continue;
                }
                // Threadgroup arguments have no declaration for byte_locals to flatten.
                if f.params.iter().any(|(p, ty)| p == &key.1 && *ty == LlType::Ptr(3)) {
                    params.push(key);
                    continue;
                }
                let max = if max == u64::MAX { "any element".to_string() } else { max.to_string() };
                return Err(format!(
                    "native emitter: GEP {name} index can reach {max}, {} {len}", crate::MEMBER_WALK
                ));
            }
        }
        if !params.is_empty() {
            let ir = Rc::make_mut(&mut self.ir);
            ir.raw_buffer_params.extend(params.iter().cloned());
            ir.byte_addressed_raw_params.extend(params.iter().cloned());
            ir.byte_storage_roots.extend(params);
            ir.propagate_raw_buffer_params();
        }
        Ok(())
    }

    pub(super) fn emit_function(&mut self, f: &LlFunction) -> Result<(), String> {
        let _plan_cache = crate::native::cfg::PlanCacheScope::enter();
        let _convergence = crate::native::cfg::ConvergenceScope::enter(&self.convergent_calls);
        self.values.clear();
        self.loop_controls = f.loop_controls.clone();
        self.fast_float_products.clear();
        self.fast_contract_adds.clear();
        self.fast_uncontracted_sums.clear();
        self.construct_tree_active = false;
        self.tir_result_types.clear();
        self.tir_predicates.clear();
        self.tir_aligns.clear();
        self.tir_gep_source_types.clear();
        self.tir_use_pointees.clear();
        self.tir_member_pointers.clear();
        self.tir_direct_load_pointers.clear();
        self.tir_other_uses.clear();
        self.byte_view_pointers.clear();
        self.network_pointees.clear();
        self.null_rooted_pointer_values.clear();
        self.null_rooted_pointer_peers.clear();
        self.gep_provenance.clear();
        self.table_bytes.clear();
        self.guessed_provenance.clear();
        self.workgroup_padding_byte_pointers.clear();
        self.selected_pointers.clear();
        self.selected_load_pointers.clear();
        self.selected_access_trees.clear();
        self.table_elements.clear();
        self.table_ptrtoints.clear();
        self.table_arrays = Default::default();
        self.vector_word_roots.clear();
        self.vector_word_pointers.clear();
        self.local_pointer_fields.clear();
        self.local_slot_reaching = crate::native::tir::TirSlotReaching::default();
        self.unresolved_local_field_loads.clear();
        self.pointer_forward_values.clear();
        self.raw_memcpy_shadows.clear();
        self.raw_memcpy_shadow_reaching.clear();
        self.current_tir_inst = (0, 0);
        self.dynamic_pointer_tables.clear();
        self.forward_geps.clear();
        self.forward_pointer_selects.clear();
        self.forward_pointer_select_conditions.clear();
        self.pointer_storage.clear();
        self.pointer_pointees.clear();
        self.local_array_elements.clear();
        self.local_alloca_pointees = self
            .ir
            .local_alloca_pointees
            .iter()
            .filter(|&((func, _name), _pointee)| func == &f.name)
            .map(|((_func, name), pointee)| (name.clone(), pointee.clone()))
            .collect();
        self.pointer_nullness.clear();
        self.promised_nullness.clear();
        self.bda_inttoptr_sources.clear();
        self.opaque_resource_payload_loads.clear();
        self.bda_forward_sources.clear();
        self.bda_address_loads.clear();
        self.bda_forward_addresses.clear();
        self.bda_pointer_tables.clear();
        self.bda_direct_addresses.clear();
        self.known_nonnull_bda_bases.clear();
        self.block_nonnull_bda_bases.clear();
        self.bda_aggregate_addresses.clear();
        self.aggregate_pointer_values.clear();
        self.opaque_resource_pointers = self
            .opaque_resource_pointer_values
            .get(&f.name)
            .cloned()
            .unwrap_or_default();
        self.opaque_sampler_pointers = sampler_operand_values(f);
        self.pointer_payload_words.clear();
        self.pointer_payload_values.clear();
        self.pointer_phi_values.clear();
        self.pointer_phi_incoming_values.clear();
        self.tir_phi_incomings.clear();
        self.phi_edge_instructions.clear();
        self.at_definition.clear();
        self.entry_address_instructions.clear();
        self.phi_result_instructions.clear();
        self.argument_texture_phis.clear();
        self.tir_inst_sites.clear();
        self.direct_param_values.clear();
        self.direct_param_indices.clear();
        self.param_values.clear();
        self.current_parameter_types.clear();
        self.inline_parameter_substitutions.clear();
        self.raw_offsets.clear();
        for (func, root) in &self.ir.byte_storage_roots {
            if func == &f.name && !f.params.iter().any(|(name, _)| name == root) {
                self.raw_offsets.insert(root.clone(), RawBufferOffset::root(root.clone(), 0));
            }
        }
        self.symbolic_buffer_addresses.clear();
        self.unresolved_ptrtoints.clear();
        self.int_alignments.clear();
        self.buffer_index_alignments.clear();
        self.index_bounds.clear();
        self.zext_values.clear();
        self.unmodeled_pointers.clear();
        for global in &self.ir.globals {
            let pointee = self.global_declared_pointee(global)?;
            if global.addrspace == 3 && self.ir.byte_storage_roots.contains(&(String::new(), global.name.clone())) {
                self.raw_offsets.insert(global.name.clone(), RawBufferOffset::root(global.name.clone(), 3));
            }
            self.pointer_pointees.insert(global.name.clone(), pointee);
            self.pointer_storage.insert(
                global.name.clone(),
                if global.addrspace == 3 {
                    StorageClass::Workgroup
                } else {
                    StorageClass::Private
                },
            );
        }
        let source_labels = f
            .blocks
            .iter()
            .map(|block| block.name.clone())
            .collect::<HashSet<_>>();
        let bda_label_value_overlap = self.bda_device_pointers
            && crate::native::cfg::clone_crossarm::cloned_labels_overlap_ssa_values(
                &f.blocks,
                &source_labels,
            );
        if bda_label_value_overlap {
            self.emit_sidecar
                .ordinary_plan_rejected_functions
                .insert(f.name.clone());
            self.emit_sidecar
                .ownership_plan_rejected_functions
                .insert(f.name.clone());
        }
        let construct_tree_enabled = !self.relooper_feed
            && !bda_label_value_overlap
            && !self.known_ownership_plan_rejections.contains(&f.name);
        let source_switches_require_ladder =
            crate::native::cfg::switch_default_is_inferred_merge(&f.blocks);
        let switch_ready_blocks = if construct_tree_enabled && !source_switches_require_ladder {
            f.blocks.clone()
        } else {
            lower_unstructured_switches(&f.blocks)
        };
        let mut body_blocks =
            crate::native::tir::prune_literal_branch_dead_blocks(switch_ready_blocks);
        self.prepare_local_padding(f, &mut body_blocks)?;
        body_blocks = crate::native::tir::prune_unused_geps(body_blocks);
        let buffer_params = f
            .params
            .iter()
            .filter_map(|(name, _)| {
                self.ir
                    .metadata_fc_buffer_locations
                    .get(&(f.name.clone(), name.clone()))
                    .map(|location| (name.clone(), *location))
            })
            .collect();
        let reinterpret_mix_roots =
            crate::native::emitter::pointer_network::reinterpret_mix_buffer_params(
                &body_blocks,
                &buffer_params,
            );
        let mut canonical_roots = BTreeMap::new();
        let mut shared_raw_roots = HashMap::default();
        for (name, _) in &f.params {
            if !reinterpret_mix_roots.contains(name) {
                continue;
            }
            let location = buffer_params[name];
            let canonical = canonical_roots
                .entry(location)
                .or_insert_with(|| name.clone());
            shared_raw_roots.insert(name.clone(), canonical.clone());
        }
        for name in reinterpret_mix_roots {
            let key = (f.name.clone(), name);
            if !self.ir.raw_buffer_params.contains(&key) {
                Rc::make_mut(&mut self.ir).raw_buffer_params.insert(key);
            }
        }
        let buffer_pointer_params = f
            .params
            .iter()
            .filter(|(_, ty)| matches!(ty, LlType::Ptr(1 | 2)))
            .map(|(name, _)| name.clone())
            .collect();
        for name in crate::native::emitter::pointer_network::cross_member_widening_load_roots(
            &body_blocks,
            &buffer_pointer_params,
            &self.ir.types,
        ) {
            let key = (f.name.clone(), name);
            if !self.ir.raw_buffer_params.contains(&key) {
                Rc::make_mut(&mut self.ir).raw_buffer_params.insert(key);
            }
        }
        self.raw_buffer_params = self
            .ir
            .raw_buffer_params
            .iter()
            .filter(|(function, _)| function == &f.name)
            .map(|(_, name)| name.clone())
            .collect();
        self.data_buffer_params = self
            .ir
            .metadata_data_buffer_params
            .iter()
            .filter(|(function, _)| function == &f.name)
            .map(|(_, name)| name.clone())
            .collect();
        let ret_ty = self.resolve_type(&f.ret)?;
        let ret_id = self.type_id(&ret_ty)?;
        let param_types: Vec<Word> = f
            .params
            .iter()
            .enumerate()
            .map(|(index, (name, ty))| self.param_type_id(&f.name, index, name, ty))
            .collect::<Result<Vec<_>, _>>()?;
        let nullness_params = f
            .params
            .iter()
            .enumerate()
            .filter(|(index, _)| {
                self.function_param_nullness
                    .contains(&(f.name.clone(), *index))
            })
            .map(|(index, (name, _))| (index, name.clone()))
            .collect::<Vec<_>>();
        let bool_type = (!nullness_params.is_empty())
            .then(|| self.type_id(&LlType::Bool))
            .transpose()?;
        let mut function_param_types = param_types.clone();
        if let Some(bool_type) = bool_type {
            function_param_types.extend(std::iter::repeat_n(bool_type, nullness_params.len()));
        }
        let cursor_params = f
            .params
            .iter()
            .enumerate()
            .filter(|(index, (name, ty))| {
                self.raw_workgroup_cursor_param(&f.name, *index, name, ty)
            })
            .map(|(_, (name, _))| name.clone())
            .collect::<Vec<_>>();
        let cursor_type = self.type_id(&LlType::Int(32))?;
        function_param_types.extend(std::iter::repeat_n(cursor_type, cursor_params.len()));
        let fn_ty = self.function_type_id(ret_id, &function_param_types);

        let func_id = *self
            .function_ids
            .get(&f.name)
            .ok_or_else(|| format!("native emitter: missing function id for {}", f.name))?;
        self.module.debug_names.push(Self::inst(
            Op::Name,
            None,
            None,
            vec![
                Operand::IdRef(func_id),
                Operand::LiteralString(f.name.clone()),
            ],
        ));
        let mut params = Vec::with_capacity(function_param_types.len());
        let mut parameter_masks = Vec::new();
        for (param_index, ((name, ty), type_id)) in
            f.params.iter().zip(param_types.iter()).enumerate()
        {
            let id = self.fresh();
            self.current_parameter_types.insert(id, *type_id);
            params.push(Self::inst(
                Op::FunctionParameter,
                Some(*type_id),
                Some(id),
                vec![],
            ));
            let resolved_ty = self.resolve_type(ty)?;
            let id = if let Some(bits) = nonstandard_scalar_int_bits(&resolved_ty) {
                let masked = self.fresh();
                let mask = self.const_int(bits, u64::MAX)?;
                parameter_masks.push(Self::inst(
                    Op::BitwiseAnd,
                    Some(*type_id),
                    Some(masked),
                    vec![Operand::IdRef(id), Operand::IdRef(mask)],
                ));
                masked
            } else {
                id
            };
            self.values.insert(name.clone(), (id, resolved_ty.clone()));
            if let LlType::Ptr(addrspace) = resolved_ty {
                let bda_data_buffer_parameter = self.bda_device_pointers
                    && addrspace == 0
                    && self.data_buffer_params.contains(name)
                    && !self.ir.entry_functions.contains(&f.name);
                let storage = if addrspace == 4
                    && (self.ir.imageblock_dimensions.is_some() || self.ir.imageblock_shared_cells)
                {
                    StorageClass::Workgroup
                } else if bda_data_buffer_parameter {
                    StorageClass::PhysicalStorageBuffer
                } else {
                    llvm_pointer_storage(addrspace)?
                };
                self.pointer_storage.insert(name.clone(), storage);
                if bda_data_buffer_parameter {
                    self.bda_direct_addresses.insert(name.clone(), id);
                    if self
                        .function_param_nonnull
                        .contains(&(f.name.clone(), param_index))
                    {
                        self.known_nonnull_bda_bases.insert(id);
                    }
                    self.used_device_address = true;
                }
                if self.ir.entry_functions.contains(&f.name)
                    || self
                        .function_param_nonnull
                        .contains(&(f.name.clone(), param_index))
                {
                    let disabled = self
                        .ir
                        .metadata_disabled_buffer_params
                        .contains(&(f.name.clone(), name.clone()));
                    let is_null = self.const_bool(disabled)?;
                    self.record_pointer_nullness(name.clone(), is_null);
                }
                let concrete_workgroup_raw_param = addrspace == 3
                    && self
                        .concrete_vector_workgroup_raw_param_pointee(&f.name, param_index, name)
                        .is_some();
                if self.is_raw_buffer_param(name) {
                    if addrspace == 3 && !concrete_workgroup_raw_param && self.ir.entry_functions.contains(&f.name) {
                        self.emit_sidecar.flat_workgroup_params.insert(param_index as u32);
                    }
                    let pointee = if let Some(bytes) = self.byte_param_type(&f.name, name, addrspace) {
                        bytes
                    } else if addrspace == 3 {
                        self.concrete_vector_workgroup_raw_param_pointee(&f.name, param_index, name)
                            .unwrap_or_else(raw_workgroup_array_type)
                    } else {
                        raw_buffer_block_type()
                    };
                    self.pointer_pointees.insert(name.clone(), pointee);
                } else if let Some(pointee) = self
                    .function_param_pointees
                    .get(&(f.name.clone(), param_index))
                    .cloned()
                {
                    self.pointer_pointees.insert(name.clone(), pointee);
                } else if let Some(pointee) = self
                    .ir
                    .ptr_pointees
                    .get(&(f.name.clone(), name.clone()))
                    .cloned()
                {
                    self.pointer_pointees.insert(name.clone(), pointee);
                }
                if addrspace == 3 && self.ir.entry_functions.contains(&f.name) {
                    if let Some(ty) = self.pointer_pointees.get(name).cloned() {
                        self.reserve_variable_address(id, &ty);
                    }
                }
                if self.is_raw_buffer_param(name) && !concrete_workgroup_raw_param {
                    let mut raw = self
                        .raw_call_param_offsets
                        .get(&(f.name.clone(), name.clone()))
                        .cloned()
                        .unwrap_or_else(|| RawBufferOffset::root(name.clone(), addrspace));
                    raw.root = shared_raw_roots
                        .get(name)
                        .cloned()
                        .unwrap_or_else(|| name.clone());
                    if self.bda_device_pointers
                        && (addrspace == 1
                            || (addrspace == 2
                                && self.ir.functions.iter().any(|g| {
                                    g.carrier_insts().any(|i| {
                                        i.call().as_deref().is_some_and(|c| c.callee == f.name)
                                    })
                                })))
                        && !self.ir.entry_functions.contains(&f.name)
                    {
                        raw.device_addr_base = Some(id);
                        if self
                            .function_param_nonnull
                            .contains(&(f.name.clone(), param_index))
                        {
                            self.known_nonnull_bda_bases.insert(id);
                        }
                        self.used_device_address = true;
                        self.pointer_storage
                            .insert(name.clone(), StorageClass::PhysicalStorageBuffer);
                    }
                    self.raw_offsets.insert(name.clone(), raw);
                }
            }
            self.direct_param_values.insert(name.clone());
            if self.ir.entry_functions.contains(&f.name) {
                self.direct_param_indices
                    .insert(name.clone(), param_index as u32);
            }
            self.param_values.insert(name.clone());
        }
        for (_, name) in nullness_params {
            let id = self.fresh();
            params.push(Self::inst(
                Op::FunctionParameter,
                bool_type,
                Some(id),
                vec![],
            ));
            self.record_pointer_nullness(name, id);
        }

        for name in cursor_params {
            let id = self.fresh();
            params.push(Self::inst(
                Op::FunctionParameter,
                Some(cursor_type),
                Some(id),
                vec![],
            ));
            let mut cursor_name = format!("__m2v_workgroup_cursor_{name}");
            while self.values.contains_key(&cursor_name)
                || f.blocks
                    .iter()
                    .filter_map(|block| block.typed.as_ref())
                    .flat_map(|block| &block.insts)
                    .any(|inst| inst.result.as_deref() == Some(cursor_name.as_str()))
            {
                cursor_name.push('_');
            }
            self.values
                .insert(cursor_name.clone(), (id, LlType::Int(32)));
            let raw = self
                .raw_offsets
                .get_mut(&name)
                .ok_or_else(|| format!("native emitter: missing raw Workgroup parameter {name}"))?;
            raw.const_off = 0;
            raw.dyn_terms = vec![(
                TypedValue {
                    ty: LlType::Int(32),
                    value: LlValue::Local(cursor_name),
                },
                1,
            )];
        }

        let reorder_defuse = ReorderDefUse::from_blocks(&body_blocks)?;
        reorder_forward_local_def_blocks(&mut body_blocks, &reorder_defuse)?;
        let relooper_feed = self.relooper_feed;
        if crate::env_vars::why() && !relooper_feed {
            if body_blocks.len() <= crate::native::cfg::CROSS_ARM_EDGE_MAX_BLOCKS {
                match crate::native::cfg::structured_reject_reason(&body_blocks) {
                    None => eprintln!("WHY ADMIT"),
                    Some(r) => eprintln!("WHY REJECT {r}"),
                }
            } else {
                eprintln!(
                    "WHY LARGE-CFG blocks={} local-reject-replay=skipped",
                    body_blocks.len()
                );
            }
        }
        let mut structured_active = false;
        let retry_debug = crate::env_vars::retry_debug();
        let planner_started = retry_debug.then(std::time::Instant::now);
        let exceeds_budget = crate::native::cfg::exceeds_local_structured_plan_budget(&body_blocks);
        let direct_only_allowed =
            body_blocks.len() <= crate::native::cfg::STRUCTURED_PLAN_MAX_BLOCKS;
        let bounded_barrier_direct_only = exceeds_budget && direct_only_allowed;
        let skip_source_cfg_construction = !direct_only_allowed && exceeds_budget;
        let shared_loop_entry_ownership = construct_tree_enabled
            && !skip_source_cfg_construction
            && !bounded_barrier_direct_only
            && crate::native::cfg::requires_shared_loop_entry_ownership(&body_blocks);
        let loop_exit_sibling_ownership = construct_tree_enabled
            && !skip_source_cfg_construction
            && !bounded_barrier_direct_only
            && crate::native::cfg::requires_loop_exit_sibling_dispatch(&body_blocks);
        let mut construct_tree_plan = if loop_exit_sibling_ownership {
            match crate::native::cfg::renest_loop_exit_sibling(&body_blocks) {
                Ok(Some(renested)) => {
                    if let Some(plan) =
                        crate::native::cfg::structured_plan_construct_tree(&renested)
                    {
                        body_blocks = renested;
                        Some(plan)
                    } else {
                        None
                    }
                }
                Ok(None) => None,
                Err(regional_error) => {
                    if crate::env_vars::why() {
                        eprintln!(
                            "WHY-CONSTRUCT-TREE function={} loop-exit-sibling decline {regional_error}",
                            f.name
                        );
                    }
                    None
                }
            }
        } else {
            shared_loop_entry_ownership
                .then(|| crate::native::cfg::structured_plan_construct_tree(&body_blocks))
                .flatten()
        };
        let ownership_preplanned = shared_loop_entry_ownership
            || (loop_exit_sibling_ownership && construct_tree_plan.is_some());
        let ordinary_shape_key = ordinary_cfg_shape_key(&body_blocks);
        let ordinary_shape_rejected = self
            .ordinary_plan_rejected_shapes
            .contains(&ordinary_shape_key);
        let ordinary_plan_attempted = construct_tree_enabled
            && !ownership_preplanned
            && !skip_source_cfg_construction
            && !ordinary_shape_rejected
            && !self.known_ordinary_plan_rejections.contains(&f.name);
        let mut ordinary_plan = if ordinary_plan_attempted {
            let plan = if bounded_barrier_direct_only {
                crate::native::cfg::structured_plan_direct_only(&body_blocks)
            } else {
                crate::native::cfg::structured_plan(&body_blocks)
            };
            if plan.is_none() {
                self.ordinary_plan_rejected_shapes
                    .insert(ordinary_shape_key);
            }
            plan
        } else {
            None
        };
        if ordinary_plan
            .as_ref()
            .is_some_and(|plan| !typed_ssa_is_closed(&plan.blocks, &f.params))
        {
            ordinary_plan = None;
        }
        if (ordinary_plan_attempted || ordinary_shape_rejected) && ordinary_plan.is_none() {
            self.emit_sidecar
                .ordinary_plan_rejected_functions
                .insert(f.name.clone());
        }
        if let Some(planner_started) = planner_started {
            let (mode, result) = if loop_exit_sibling_ownership && construct_tree_plan.is_some() {
                (
                    "regional-dispatch",
                    if construct_tree_plan.is_some() {
                        "admit"
                    } else {
                        "reject"
                    },
                )
            } else if shared_loop_entry_ownership {
                (
                    "shared-loop-owner",
                    if construct_tree_plan.is_some() {
                        "admit"
                    } else {
                        "reject"
                    },
                )
            } else {
                (
                    "ordinary",
                    if ordinary_plan.is_some() {
                        "admit"
                    } else {
                        "reject"
                    },
                )
            };
            eprintln!(
                "[retry-debug] planner: function={} blocks={} mode={} result={} phase_ms={}",
                f.name,
                body_blocks.len(),
                mode,
                result,
                planner_started.elapsed().as_millis(),
            );
        }
        if construct_tree_enabled {
            if ordinary_plan.is_none() && construct_tree_plan.is_none() {
                let skip_construct_tree_fallback =
                    skip_source_cfg_construction || bounded_barrier_direct_only;
                let mut candidate = if skip_construct_tree_fallback {
                    Vec::new()
                } else {
                    body_blocks.clone()
                };
                let mut candidate_changed = false;
                let mut construct_tree_applied = false;
                if construct_tree_enabled
                    && !skip_construct_tree_fallback
                    && body_blocks.len() <= crate::native::cfg::CROSS_ARM_EDGE_MAX_BLOCKS
                {
                    let reject_reason = crate::native::cfg::structured_reject_reason(&candidate);
                    match crate::native::cfg::renest_cond_phi_shared_own_arm(
                        &candidate,
                        reject_reason.as_deref(),
                    ) {
                        Ok(Some(renested)) => {
                            candidate = renested;
                            candidate_changed = true;
                            construct_tree_applied = true;
                            construct_tree_plan =
                                crate::native::cfg::structured_plan_construct_tree(&candidate);
                            if crate::env_vars::why() && construct_tree_plan.is_none() {
                                eprintln!("WHY-CONSTRUCT-TREE own-arm plan-decline");
                            }
                        }
                        Ok(None) => {}
                        Err(error) => {
                            if crate::env_vars::why() {
                                eprintln!("WHY-CONSTRUCT-TREE own-arm decline {error}");
                            }
                        }
                    }
                    if !construct_tree_applied {
                        match crate::native::cfg::renest_straddle_loop_merge(
                            &candidate,
                            reject_reason.as_deref(),
                        ) {
                            Ok(Some(renested)) => {
                                candidate = renested;
                                candidate_changed = true;
                                construct_tree_applied = true;
                                construct_tree_plan =
                                    crate::native::cfg::structured_plan_construct_tree(&candidate);
                                if crate::env_vars::why() && construct_tree_plan.is_none() {
                                    eprintln!("WHY-CONSTRUCT-TREE straddle plan-decline");
                                }
                            }
                            Ok(None) => {}
                            Err(error) => {
                                if crate::env_vars::why() {
                                    eprintln!("WHY-CONSTRUCT-TREE straddle decline {error}");
                                }
                            }
                        }
                    }
                }
                if construct_tree_enabled && !construct_tree_applied {
                    let construct_tree_started = retry_debug.then(std::time::Instant::now);
                    construct_tree_plan = if skip_construct_tree_fallback {
                        None
                    } else {
                        crate::native::cfg::structured_plan_construct_tree(&candidate)
                    };
                    if construct_tree_plan.is_none() && !skip_construct_tree_fallback {
                        match crate::native::cfg::renest_whole_cfg_dispatch(&candidate) {
                            Ok(plan) => construct_tree_plan = Some(plan),
                            Err(error) => {
                                if crate::env_vars::why() {
                                    eprintln!(
                                        "WHY-CONSTRUCT-TREE function={} whole-cfg decline {error}",
                                        f.name
                                    );
                                }
                            }
                        }
                    }
                    if let Some(construct_tree_started) = construct_tree_started {
                        eprintln!(
                            "[retry-debug] planner: function={} blocks={} mode=construct-tree result={} phase_ms={}",
                            f.name,
                            body_blocks.len(),
                            if construct_tree_plan.is_some() {
                                "admit"
                            } else {
                                "reject"
                            },
                            construct_tree_started.elapsed().as_millis(),
                        );
                    }
                    if !skip_construct_tree_fallback
                        && crate::env_vars::why()
                        && construct_tree_plan.is_none()
                    {
                        if candidate.len() <= crate::native::cfg::CROSS_ARM_EDGE_MAX_BLOCKS {
                            for witness in
                                crate::native::cfg::construct_tree_gate_witness_lines(&candidate)
                            {
                                eprintln!("WHY-CONSTRUCT-TREE {witness}");
                            }
                        }
                    }
                }
                if !skip_construct_tree_fallback
                    && crate::env_vars::why()
                    && candidate.len() <= crate::native::cfg::CROSS_ARM_EDGE_MAX_BLOCKS
                {
                    match crate::native::cfg::structured_reject_reason(&candidate) {
                        None => eprintln!("WHY-CANDIDATE ADMIT"),
                        Some(r) => eprintln!("WHY-CANDIDATE REJECT {r}"),
                    }
                }
                let candidate_plan = (construct_tree_plan.is_none() && candidate_changed)
                    .then(|| crate::native::cfg::structured_plan(&candidate))
                    .flatten();
                if construct_tree_plan.is_some() || candidate_plan.is_some() {
                    if !skip_construct_tree_fallback {
                        body_blocks = candidate;
                    }
                    ordinary_plan = candidate_plan;
                }
            }
            if ordinary_plan
                .as_ref()
                .is_some_and(|plan| !typed_ssa_is_closed(&plan.blocks, &f.params))
            {
                ordinary_plan = None;
                self.emit_sidecar
                    .ordinary_plan_rejected_functions
                    .insert(f.name.clone());
            }
            if construct_tree_plan
                .as_ref()
                .is_some_and(|plan| !typed_ssa_is_closed(&plan.blocks, &f.params))
            {
                construct_tree_plan = None;
                self.emit_sidecar
                    .ownership_plan_rejected_functions
                    .insert(f.name.clone());
            }
            let construct_tree_active = construct_tree_plan.is_some();
            if let Some(plan) = construct_tree_plan.or(ordinary_plan) {
                self.construct_tree_active = construct_tree_active;
                body_blocks = plan.blocks;
                self.block_labels.clear();
                self.branch_merges = plan.branch_merges;
                self.branch_merges_by_header = plan.branch_merges_by_header;
                self.branch_merges_header_only = construct_tree_active;
                self.loop_merges = plan.loop_merges;
                self.switch_merges = plan.switch_merges;
                structured_active = true;
            }
            if !structured_active {
                self.emit_sidecar
                    .ownership_plan_rejected_functions
                    .insert(f.name.clone());
            }
        }
        if !structured_active {
            self.branch_merges_header_only = false;
            self.block_labels.clear();
            self.branch_merges_by_header.clear();
            if relooper_feed {
                self.branch_merges = infer_direct_branch_merges(&body_blocks);
                self.loop_merges.clear();
                self.switch_merges = infer_switch_merges(&body_blocks);
            } else if skip_source_cfg_construction {
                if body_blocks.len() > crate::native::cfg::CROSS_ARM_EDGE_MAX_BLOCKS {
                    self.branch_merges_by_header =
                        infer_bounded_branch_merges_by_header(&body_blocks);
                    self.branch_merges.clear();
                    self.loop_merges.clear();
                } else if crate::native::cfg::loop_forest_is_empty(&body_blocks) {
                    self.branch_merges = infer_branch_merges(&body_blocks);
                    self.loop_merges.clear();
                } else {
                    self.branch_merges_by_header =
                        infer_bounded_branch_merges_by_header(&body_blocks);
                    self.branch_merges.clear();
                    self.loop_merges.clear();
                }
                self.switch_merges = infer_switch_merges_bounded(&body_blocks);
            } else if body_blocks.len() > crate::native::cfg::CROSS_ARM_EDGE_MAX_BLOCKS {
                body_blocks = funnel_shared_branch_dispatches(&body_blocks);
                let mut refunnel_counter = body_blocks.len();
                if let Some(refunnelled) =
                    refunnel_one_deep_shared_arm(&body_blocks, &mut refunnel_counter)
                {
                    let ordinary_refunnelled = crate::native::cfg::structured_plan(&refunnelled);
                    let construct_tree_refunnelled = ordinary_refunnelled.is_none()
                        && (!crate::native::cfg::has_convergent_call(&refunnelled)
                            || crate::plans_large_trees());
                    let plan = ordinary_refunnelled.or_else(|| {
                        if !construct_tree_refunnelled {
                            return None;
                        }
                        crate::native::cfg::structured_plan_construct_tree(&refunnelled)
                    });
                    if let Some(plan) = plan {
                        self.construct_tree_active = construct_tree_refunnelled;
                        body_blocks = plan.blocks;
                        self.block_labels.clear();
                        self.branch_merges = plan.branch_merges;
                        self.branch_merges
                            .extend(infer_direct_branch_merges(&body_blocks));
                        self.branch_merges_by_header = plan.branch_merges_by_header;
                        self.branch_merges_header_only = construct_tree_refunnelled;
                        self.loop_merges = plan.loop_merges;
                        self.switch_merges = plan.switch_merges;
                        structured_active = true;
                    }
                }
                if !structured_active {
                    self.branch_merges_by_header =
                        infer_bounded_branch_merges_by_header(&body_blocks);
                    self.branch_merges.clear();
                    self.loop_merges.clear();
                    self.switch_merges = infer_switch_merges_bounded(&body_blocks);
                }
            } else {
                let merges = crate::native::cfg::infer_merges(&body_blocks);
                self.branch_merges = merges.branches;
                self.loop_merges = merges.loops;
                self.switch_merges = merges.switches;
            }
            if !self.branch_merges_header_only {
                index_branch_merges_by_header(
                    &body_blocks,
                    &self.loop_merges,
                    &self.branch_merges,
                    &mut self.branch_merges_by_header,
                );
            }
            privatize_reused_emitted_merge_targets(
                &mut body_blocks,
                &mut self.loop_merges,
                &self.branch_merges,
                &mut self.branch_merges_by_header,
                self.branch_merges_header_only,
                &mut self.switch_merges,
            );
        }
        let finalized_defuse = ReorderDefUse::from_blocks(&body_blocks)?;
        reorder_forward_local_def_blocks(&mut body_blocks, &finalized_defuse)?;
        crate::native::tir::canonicalize_single_predecessor_phis(&mut body_blocks);
        if crate::wider_memory_on() && !self.bda_device_pointers {
            crate::native::tir::forward_selected_slots(
                &mut body_blocks, &f.params, &self.ir, &self.local_alloca_pointees, &self.slot_params,
            )?;
        }
        let tir = crate::native::tir::build_from_blocks(&body_blocks)?;
        self.note_padding_data_sites(&tir);
        {
            let tir = &tir;
            let mut fast_products = HashMap::default();
            for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                if !inst.fast_math() || inst.opcode != "fmul" {
                    continue;
                }
                let (Some(result), Some(operands)) =
                    (inst.result.as_ref(), self.tir_inst_typed_operands(inst))
                else {
                    continue;
                };
                if let [lhs, rhs] = operands.as_slice() {
                    fast_products.insert(result.clone(), (lhs.clone(), rhs.clone()));
                }
            }
            let mut product_users = HashMap::<String, usize>::default();
            for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                inst.visit_uses(|name| {
                    if fast_products.contains_key(name) {
                        *product_users.entry(name.to_string()).or_default() += 1;
                    }
                });
            }
            self.fast_float_products = fast_products
                .iter()
                .filter(|(name, _)| product_users.get(*name) == Some(&1))
                .map(|(name, operands)| (name.clone(), operands.clone()))
                .collect();
            let fast_add_operands = tir
                .blocks
                .iter()
                .flat_map(|block| &block.insts)
                .filter(|inst| inst.fast_math() && inst.opcode == "fadd")
                .filter_map(|inst| {
                    let result = inst.result.as_ref()?;
                    let operands = self.tir_inst_typed_operands(inst)?;
                    let [lhs, rhs] = operands.as_slice() else {
                        return None;
                    };
                    let local = |value: &LlValue| match value {
                        LlValue::Local(name) => Some(name.clone()),
                        _ => None,
                    };
                    Some((result.clone(), (local(&lhs.value), local(&rhs.value))))
                })
                .collect::<HashMap<_, _>>();
            const EXPLICIT_FMA_CHAIN_MIN_TERMS: usize = 10;
            for result in fast_add_operands.keys() {
                let mut chain = Vec::new();
                let mut current = result.as_str();
                let mut visited = HashSet::default();
                while visited.insert(current.to_string()) {
                    let Some((lhs, rhs)) = fast_add_operands.get(current) else {
                        break;
                    };
                    if ![lhs.as_ref(), rhs.as_ref()]
                        .into_iter()
                        .flatten()
                        .any(|name| fast_products.contains_key(name))
                    {
                        break;
                    }
                    chain.push(current.to_string());
                    let Some(previous) = [lhs.as_ref(), rhs.as_ref()]
                        .into_iter()
                        .flatten()
                        .find(|name| fast_add_operands.contains_key(*name))
                    else {
                        break;
                    };
                    current = previous;
                }
                if chain.len() >= EXPLICIT_FMA_CHAIN_MIN_TERMS {
                    self.fast_contract_adds.extend(chain);
                }
            }
            let mut changed = true;
            while changed {
                changed = false;
                for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                    if !inst.fast_math() || inst.opcode != "fadd" {
                        continue;
                    }
                    let (Some(result), Some(operands)) =
                        (inst.result.as_ref(), self.tir_inst_typed_operands(inst))
                    else {
                        continue;
                    };
                    let [lhs, rhs] = operands.as_slice() else {
                        continue;
                    };
                    let lhs_name = match &lhs.value {
                        LlValue::Local(name) => Some(name.as_str()),
                        _ => None,
                    };
                    let rhs_name = match &rhs.value {
                        LlValue::Local(name) => Some(name.as_str()),
                        _ => None,
                    };
                    let product_pair = lhs_name
                        .is_some_and(|name| fast_products.contains_key(name))
                        && rhs_name.is_some_and(|name| fast_products.contains_key(name));
                    let extends_sum = lhs_name
                        .is_some_and(|name| self.fast_uncontracted_sums.contains(name))
                        || rhs_name.is_some_and(|name| self.fast_uncontracted_sums.contains(name));
                    if (product_pair || extends_sum)
                        && self.fast_uncontracted_sums.insert(result.clone())
                    {
                        changed = true;
                    }
                }
            }
            self.tir_use_pointees = tir.use_pointees.clone();
            self.table_arrays = pointers::constant_table::table_arrays(&tir);
            self.tir_member_pointers = self.member_pointers(&tir);
            // A pointer is load-only when every use is the address of a load, or the base of a GEP whose result
            // is itself load-only. The incompatible-pointee select reads this set: it lowers a select of two
            // pointers with different element types to a select of the values loaded through each arm, which is
            // exact as long as the selected pointer is only ever loaded - directly or after a GEP, which the
            // selected-pointer GEP path already distributes over both arms. Counting direct loads only refused a
            // select that was loaded once directly and once after a GEP, so it fell through to the pointer merge
            // and failed the whole kernel (an MPS convolution selecting a buffer base or a bfloat element).
            let mut loaded = HashSet::default();
            let mut gep_children: HashMap<String, Vec<String>> = HashMap::default();
            let mut other_pointer_uses = HashSet::default();
            for block in &tir.blocks {
                for inst in &block.insts {
                    let load_pointer =
                        inst.load()
                            .as_deref()
                            .and_then(|load| match &load.ptr.value {
                                LlValue::Local(name) => Some(name.as_str()),
                                _ => None,
                            });
                    if let Some(name) = load_pointer {
                        loaded.insert(name.to_string());
                    }
                    let gep_base = if inst.opcode == TirOpcode::GetElementPtr {
                        inst.gep().as_ref().and_then(|gep| match &gep.base.value {
                            LlValue::Local(name) => Some(name.clone()),
                            _ => None,
                        })
                    } else {
                        None
                    };
                    if let (Some(base), Some(result)) = (&gep_base, &inst.result) {
                        gep_children.entry(base.clone()).or_default().push(result.clone());
                    }
                    let difference = inst.sub_ptrtoint_global().is_some()
                        || inst.opcode == "sub" && inst.result_ty == Some(LlType::Int(64))
                        || inst.opcode == "trunc" && inst.result_ty == Some(LlType::Int(32));
                    inst.visit_uses(|name| {
                        if !difference && load_pointer != Some(name) && gep_base.as_deref() != Some(name) {
                            other_pointer_uses.insert(name.to_string());
                        }
                    });
                }
            }
            let mut direct_load_pointers: HashSet<String> = loaded
                .iter()
                .chain(gep_children.keys())
                .filter(|name| !other_pointer_uses.contains(*name))
                .cloned()
                .collect();
            // Drop any pointer with a GEP child that is not itself load-only, until nothing changes. A GEP result
            // that is never loaded is not in the set, so its base leaves it: unused or escaping offsets stay refused.
            loop {
                let snapshot = direct_load_pointers.clone();
                direct_load_pointers.retain(|name| {
                    gep_children
                        .get(name)
                        .map_or(true, |children| children.iter().all(|child| snapshot.contains(child)))
                });
                if direct_load_pointers.len() == snapshot.len() {
                    break;
                }
            }
            self.tir_direct_load_pointers = direct_load_pointers;
            self.tir_other_uses = other_pointer_uses;
            self.byte_view_pointers = tir.byte_view_pointers.clone();
            self.pointer_phi_values = tir.pointer_phi_results.clone();
            self.pointer_phi_incoming_values = tir.pointer_phi_incoming.clone();
            self.forward_geps = tir.forward_geps.clone();
            for (block_idx, block) in tir.blocks.iter().enumerate() {
                for (inst_idx, inst) in block.insts.iter().enumerate() {
                    if let Some(result) = &inst.result {
                        self.tir_inst_sites.insert(result.clone(), (block_idx, inst_idx));
                    }
                    if self.bda_device_pointers && inst.opcode == "inttoptr" {
                        if let (Some(result), Some(source)) = (
                            inst.result.as_ref(),
                            inst.operands
                                .first()
                                .and_then(|operand| operand.as_typed_value()),
                        ) {
                            self.bda_inttoptr_sources.insert(result.clone(), source);
                        }
                    }
                    if self.bda_device_pointers
                        && matches!(
                            inst.opcode,
                            TirOpcode::Bitcast
                                | TirOpcode::AddrSpaceCast
                                | TirOpcode::Freeze
                                | TirOpcode::Metal2VulkanInlineParameter
                        )
                        && matches!(inst.result_ty, Some(LlType::Ptr(1 | 2)))
                    {
                        if let (Some(result), Some(source)) = (
                            inst.result.as_ref(),
                            inst.operands
                                .first()
                                .and_then(|operand| operand.as_typed_value()),
                        ) {
                            self.bda_forward_sources.insert(result.clone(), source);
                        }
                    }
                    if self.bda_device_pointers
                        && inst.opcode == TirOpcode::Load
                        && matches!(inst.result_ty, Some(LlType::Ptr(1)))
                    {
                        if let Some(result) = inst.result.as_ref() {
                            self.bda_address_loads.insert(result.clone());
                        }
                    }
                    if matches!(inst.cmp_predicate().as_deref(), Some("eq" | "ne")) {
                        if let [crate::native::tir::TirOperand::Value {
                            name: lhs_name,
                            ty: LlType::Ptr(_),
                        }, crate::native::tir::TirOperand::Value {
                            name: rhs_name,
                            ty: LlType::Ptr(_),
                        }] = inst.operands.as_slice()
                        {
                            self.pointer_payload_values.insert(lhs_name.clone());
                            self.pointer_payload_values.insert(rhs_name.clone());
                        }
                    }
                    if let Some(result) = &inst.result {
                        if matches!(inst.result_ty, Some(LlType::Ptr(_))) {
                            if let Some((true_value, false_value)) = inst.select_arms().as_deref() {
                                self.forward_pointer_selects.insert(
                                    result.clone(),
                                    (true_value.clone(), false_value.clone()),
                                );
                                if let Some(condition) = inst
                                    .operands
                                    .first()
                                    .and_then(|operand| operand.as_typed_value())
                                {
                                    self.forward_pointer_select_conditions
                                        .insert(result.clone(), condition);
                                }
                            }
                        }
                        if let Some((_, incoming)) = &inst.phi_incoming() {
                            self.tir_phi_incomings
                                .insert(result.clone(), incoming.clone());
                        }
                        if let Some(result_ty) = &inst.result_ty {
                            self.tir_result_types
                                .insert(result.clone(), result_ty.clone());
                        }
                        if let Some(pred) = &inst.cmp_predicate() {
                            self.tir_predicates.insert(result.clone(), pred.clone());
                        }
                        self.tir_aligns.insert(result.clone(), inst.mem_align());
                        if let Some(src) = inst.gep_source_ty() {
                            self.tir_gep_source_types
                                .insert(result.clone(), src.clone());
                        }
                        if inst.opcode == TirOpcode::ZExt {
                            self.zext_values.insert(result.clone());
                        }
                        if let Some(max) = index_bound(inst, &self.index_bounds, true) {
                            self.index_bounds.insert(result.clone(), max);
                        }
                    }
                }
            }
        }
        if self.bda_device_pointers {
            let seeds = self
                .raw_buffer_params
                .iter()
                .cloned()
                .chain(self.bda_inttoptr_sources.keys().cloned())
                .chain(self.bda_direct_addresses.keys().cloned())
                .collect::<HashSet<_>>();
            let mut origin = HashMap::<String, String>::default();
            for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                if inst.opcode == TirOpcode::Load && matches!(inst.result_ty, Some(LlType::Ptr(0)))
                {
                    if let Some(result) = inst.result.as_ref() {
                        origin.insert(result.clone(), result.clone());
                    }
                }
            }
            let base_of = |inst: &crate::native::tir::TirInst| {
                inst.operands
                    .first()
                    .and_then(|operand| operand.as_typed_value())
                    .and_then(|value| match value.value {
                        LlValue::Local(name) => Some(name),
                        _ => None,
                    })
            };
            let mut table_yes = HashSet::<String>::default();
            let mut table_no = HashSet::<String>::default();
            for _ in 0..2 {
                for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                    let base = base_of(inst)
                        .and_then(|name| origin.get(&name).cloned().map(|o| (name, o)));
                    match (&inst.opcode, &base) {
                        (TirOpcode::GetElementPtr | TirOpcode::Bitcast, Some((_, o))) => {
                            if let Some(result) = inst.result.as_ref() {
                                origin.insert(result.clone(), o.clone());
                            }
                        }
                        (TirOpcode::Load, Some((_, o)))
                            if matches!(inst.result_ty, Some(LlType::Ptr(1 | 2))) =>
                        {
                            table_yes.insert(o.clone());
                        }
                        _ => {}
                    }
                    let skip = match (&inst.opcode, &base) {
                        (TirOpcode::GetElementPtr | TirOpcode::Bitcast, Some((name, _))) => {
                            Some(name.clone())
                        }
                        (TirOpcode::Load, Some((name, _)))
                            if matches!(inst.result_ty, Some(LlType::Ptr(1 | 2))) =>
                        {
                            Some(name.clone())
                        }
                        _ => None,
                    };
                    let mut hit = Vec::new();
                    inst.visit_uses(|name| {
                        if skip.as_deref() != Some(name) {
                            if let Some(o) = origin.get(name) {
                                hit.push(o.clone());
                            }
                        }
                    });
                    table_no.extend(hit);
                }
            }
            self.bda_pointer_tables = table_yes.difference(&table_no).cloned().collect();
            self.bda_forward_addresses
                .extend(bda_forward_address_values(
                    &tir,
                    &seeds,
                    &self.opaque_resource_pointers,
                ));
        }
        if Self::stack_slot_puns_device_pointer(&tir) {
            return Err(
                "native emitter: cannot load a device address from a local slot that holds a non-device pointer"
                    .to_string(),
            );
        }
        let mut use_counts = HashMap::<String, usize>::default();
        self.tir_null_only_selects = self.forward_pointer_selects.keys().cloned().collect();
        for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
            let null_check = matches!(inst.cmp_predicate().as_deref(), Some("eq" | "ne"))
                && inst.operands.iter().any(|op| {
                    matches!(op, TirOperand::Const { ty: LlType::Ptr(0), value: LlValue::Zero })
                });
            inst.visit_uses(|name| {
                *use_counts.entry(name.to_string()).or_default() += 1;
                if !null_check {
                    self.tir_null_only_selects.remove(name);
                }
            });
        }
        if !self.tir_null_only_selects.is_empty() {
            let mut returned = HashSet::default();
            for block in &tir.blocks {
                terminator_local_uses(&block.terminator, &mut returned);
            }
            self.tir_null_only_selects
                .retain(|name| use_counts.contains_key(name) && !returned.contains(name));
        }
        self.opaque_resource_payload_loads
            .extend(
                self.bda_inttoptr_sources
                    .iter()
                    .filter_map(|(pointer, source)| {
                        let LlValue::Local(integer) = &source.value else {
                            return None;
                        };
                        (self.opaque_resource_pointers.contains(pointer)
                            && use_counts.get(integer) == Some(&1))
                        .then(|| (integer.clone(), pointer.clone()))
                    }),
            );
        self.seed_network_storage(&tir, &body_blocks, &f.params);
        self.pointer_access_alignments = super::pointer_network::access_alignments(&body_blocks);
        let entry = self.ir.entry_functions.contains(&f.name);
        let nullable_params = f.params.iter().enumerate().filter(|(index, (name, ty))| {
            matches!(ty, LlType::Ptr(_))
                && if entry {
                    self.ir.metadata_disabled_buffer_params.contains(&(f.name.clone(), name.clone()))
                } else {
                    !self.function_param_nonnull.contains(&(f.name.clone(), *index))
                }
        });
        let nullable_params = nullable_params.map(|(_, (name, _))| name.clone()).collect();
        self.nullable_pointers = super::pointer_network::tested_nullable_pointers(&body_blocks, nullable_params);
        for network in
            crate::native::emitter::pointer_network::null_rooted_pointer_networks(&body_blocks)
        {
            for member in &network {
                self.null_rooted_pointer_values.insert(member.clone());
                self.null_rooted_pointer_peers
                    .insert(member.clone(), network.clone());
            }
        }
        self.seed_network_pointees(&body_blocks);
        self.local_slot_reaching = crate::native::tir::analyze_tir_local_pointer_slots(
            &tir.blocks,
            &f.params,
            Some(&self.ir),
            &self.ir.types,
            &self.pointer_pointees,
            &self.local_alloca_pointees,
            &self.slot_params,
            crate::local_table_bda_on(),
        );
        self.raw_memcpy_shadow_reaching = crate::native::tir::analyze_tir_raw_memcpy_shadows(
            &tir.blocks,
            &self.ir.types,
            &self.pointer_pointees,
            &self.local_alloca_pointees,
        );
        self.argument_texture_names = handle_merge_values(&tir, &self.opaque_resource_pointers, LlType::Ptr(1));
        if !self.ir.nested_sampler_roots.is_empty() {
            self.opaque_sampler_pointers = handle_merge_values(&tir, &self.opaque_sampler_pointers, LlType::Ptr(2));
        }
        for block in &body_blocks {
            let id = self.fresh();
            self.block_labels.insert(block.name.clone(), id);
        }
        let mut blocks = Vec::with_capacity(body_blocks.len());
        for (block_idx, body_block) in body_blocks.iter().enumerate() {
            self.current_block = Some(body_block.name.clone());
            let label = *self
                .block_labels
                .get(&body_block.name)
                .ok_or_else(|| format!("native emitter: missing block {}", body_block.name))?;
            if crate::env_vars::spi_why() {
                self.module.debug_names.push(Self::inst(
                    Op::Name,
                    None,
                    None,
                    vec![
                        Operand::IdRef(label),
                        Operand::LiteralString(format!("block {}", body_block.name)),
                    ],
                ));
            }
            let mut instructions = Vec::new();
            if self.bda_device_pointers && block_idx == 0 {
                let reaching_helpers = self.entry_params_reaching_device_address_helpers(f);
                // A texture, a sampler and an unused argument have no address to read.
                let mut data_uses = HashSet::<String>::default();
                for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                    if !inst.call().as_deref().is_some_and(|call| is_air_texture_operation(&call.callee)) {
                        inst.visit_uses(|name| {
                            data_uses.insert(name.to_string());
                        });
                    }
                }
                if entry && crate::OPAQUE_SAMPLERS.get() {
                    // A sampler-only use needs the parameter itself or the field fact, never a device address.
                    for name in self.opaque_sampler_pointers.difference(&data_uses) {
                        if !self.direct_param_indices.contains_key(name) {
                            self.opaque_resource_pointers.insert(name.clone());
                        } else if !self.ir.nested_sampler_roots.contains(name)
                            && !self.data_buffer_params.contains(name)
                        {
                            self.raw_offsets.remove(name);
                        }
                    }
                }
                let mut direct_buffers = self
                    .raw_offsets
                    .iter()
                    .filter_map(|(name, raw)| {
                        let &param_index = self.direct_param_indices.get(name)?;
                        (raw.root == *name
                            && !self
                                .ir
                                .metadata_disabled_buffer_params
                                .contains(&(f.name.clone(), name.clone()))
                            && raw.const_off == 0
                            && raw.dyn_terms.is_empty()
                            && (self.data_buffer_params.contains(name)
                                // the chosen-pointer fallback reads every buffer's address
                                || (crate::all_bda_on()
                                    && matches!(raw.addrspace, 1 | 2)
                                    && data_uses.contains(name)
                                    && !self.opaque_resource_pointers.contains(name))
                                || (reaching_helpers.contains(name)
                                    && (!self.ir.has_kernel_metadata
                                        || self
                                            .ir
                                            .metadata_data_buffer_params
                                            .contains(&(f.name.clone(), name.clone()))))
                                || self
                                    .ir
                                    .metadata_fc_buffer_locations
                                    .contains_key(&(f.name.clone(), name.clone()))))
                        .then(|| (param_index, name.clone()))
                    })
                    .collect::<Vec<_>>();
                direct_buffers.sort_unstable();
                for (_, name) in direct_buffers {
                    let (low, high) =
                        self.emit_direct_buffer_address_payload(&name, &mut instructions)?;
                    let address =
                        self.combine_pointer_payload_words(low, high, &mut instructions)?;
                    self.pointer_payload_words.insert(name.clone(), (low, high));
                    self.known_nonnull_bda_bases.insert(address);
                    self.bda_direct_addresses.insert(name, address);
                }
                // A disabled argument has no buffer, yet a branch that never runs may still pass it to a helper
                // that takes an address (MPSNDArray matrix multiply): it is null.
                for (name, _) in &f.params {
                    if self
                        .ir
                        .metadata_disabled_buffer_params
                        .contains(&(f.name.clone(), name.clone()))
                    {
                        let null = self.const_signed_int(64, 0)?;
                        self.bda_direct_addresses.insert(name.clone(), null);
                    }
                }
            }
            self.block_nonnull_bda_bases.clear();
            let tir_block = &tir.blocks[block_idx];
            let mut last_store = None;
            for (inst_idx, inst) in tir_block.insts.iter().enumerate() {
                self.current_tir_inst = (block_idx, inst_idx);
                self.emit_body_inst(inst, &mut instructions)?;
                if let Some(name) = inst.result.as_ref().filter(|name| {
                    self.selected_pointers.contains_key(*name) || self.forward_pointer_selects.contains_key(*name)
                }) {
                    instructions.push(definition_marker(name));
                }
                if !self.pointer_phi_values.is_empty() {
                    self.record_buffer_index_alignment(inst, last_store);
                    if inst.opcode != TirOpcode::Load {
                        last_store = inst.store().as_deref();
                    }
                }
            }
            if block_idx == 0 && !parameter_masks.is_empty() {
                let start = instructions.iter()
                    .take_while(|inst| matches!(inst.class.opcode, Op::Variable | Op::Phi))
                    .count();
                instructions.splice(start..start, parameter_masks.drain(..));
            }
            self.coalesce_block_null_bda_loads(&mut instructions)?;
            let phi_count = instructions
                .iter()
                .take_while(|instruction| instruction.class.opcode == Op::Phi)
                .count();
            instructions.splice(phi_count..phi_count, self.phi_result_instructions.drain(..));
            self.emit_terminator(
                &tir_block.terminator,
                &tir_block.ret,
                &tir_block.switch,
                &mut instructions,
            )?;
            blocks.push(Block {
                label: Some(Self::inst(Op::Label, None, Some(label), vec![])),
                instructions,
            });
        }
        self.attach_phi_edge_instructions(&mut blocks)?;
        self.place_at_definition(&mut blocks)?;
        self.finish_argument_texture_phis(&mut blocks)?;
        self.check_guessed_provenance()?;
        self.settle_promised_nullness(&mut blocks)?;
        let inline_parameter_substitutions = self
            .inline_parameter_substitutions
            .iter()
            .copied()
            .collect::<HashMap<_, _>>();
        self.lower_inline_bda_access_chains(&mut blocks, &inline_parameter_substitutions)?;
        apply_inline_parameter_substitutions(&mut blocks, &inline_parameter_substitutions)?;
        self.emit_sidecar.remap_ids(&inline_parameter_substitutions);
        blocks = self.finalize_emitted_block_structure(blocks)?;
        self.lower_inline_bda_access_chains(&mut blocks, &inline_parameter_substitutions)?;
        let mut local_pointer_table_roots = self
            .local_pointer_fields
            .keys()
            .map(|field| field.root)
            .collect::<HashSet<_>>();
        local_pointer_table_roots.extend(
            self.emit_sidecar
                .local_pointer_field_stores
                .iter()
                .map(|fact| fact.root),
        );
        local_pointer_table_roots.extend(
            self.emit_sidecar
                .local_pointer_field_loads
                .iter()
                .map(|fact| fact.root),
        );
        local_pointer_table_roots.extend(
            self.emit_sidecar
                .local_pointer_dynamic_field_loads
                .iter()
                .map(|fact| fact.root),
        );
        retire_dead_local_pointer_table_projections(
            &mut blocks,
            &local_pointer_table_roots,
            &self.emit_sidecar.referenced_ids(),
            &mut self.module.debug_names,
            &mut self.module.annotations,
        );
        let unowned_headers = crate::native::unowned_selection_header_labels(&blocks);
        if !unowned_headers.is_empty() {
            self.emit_sidecar
                .post_lowering_cfg_construction_functions
                .insert(f.name.clone());
        }
        if self.construct_tree_active && !self.raw_offsets.is_empty() {
            self.emit_sidecar
                .ownership_plan_rejected_functions
                .insert(f.name.clone());
        }
        self.current_block = None;

        // Buffer subtraction and round trips consume provenance, leaving the integer unused.
        if !self.unresolved_ptrtoints.is_empty() {
            // a texture's heap slot is used by the pass that makes the load, not by an instruction yet
            let slots = self.emit_sidecar.device_handle_heap_loads.iter().map(|load| load.slot).collect();
            let live = crate::native::constfold::live_ids(
                blocks.iter().flat_map(|block| &block.instructions), slots,
            );
            for (name, (id, _)) in &self.unresolved_ptrtoints {
                if live.contains(id) {
                    return Err(format!(
                        "native emitter: ptrtoint {name} has no known address or byte offset"
                    ));
                }
            }
        }
        if !self.symbolic_buffer_addresses.is_empty() {
            for (phi_name, incoming) in &self.tir_phi_incomings {
                if !matches!(
                    self.tir_result_types
                        .get(phi_name)
                        .and_then(|ty| self.resolve_type(ty).ok()),
                    Some(LlType::Ptr(_))
                ) && incoming
                    .iter()
                    .any(|(value, _)| self.symbolic_buffer_address_for_value(value).is_some())
                {
                    return Err(format!(
                        "native emitter: phi ({phi_name}) cannot merge a symbolic buffer address placeholder without a device address"
                    ));
                }
            }
        }

        if crate::env_vars::ptr_network_why() {
            self.report_pointer_networks(&f.name, &body_blocks);
        }

        self.module.functions.push(Function {
            def: Some(Self::inst(
                Op::Function,
                Some(ret_id),
                Some(func_id),
                vec![
                    Operand::FunctionControl(FunctionControl::NONE),
                    Operand::IdRef(fn_ty),
                ],
            )),
            end: Some(Self::inst(Op::FunctionEnd, None, None, vec![])),
            parameters: params,
            blocks,
        });
        if self.capture_storage {
            self.storage_snapshots
                .push((f.name.clone(), self.pointer_storage.clone()));
        }
        if self.capture_pointees {
            self.pointee_snapshots
                .push((f.name.clone(), self.pointer_pointees.clone_map()));
        }
        self.bda_address_values
            .extend(self.bda_direct_addresses.values().copied());
        for (name, address) in &self.bda_direct_addresses {
            if let Some((pointer, LlType::Ptr(_))) = self.values.get(name) {
                self.bda_pointer_addresses.insert(*pointer, *address);
            }
        }
        for (name, raw) in &self.raw_offsets {
            let Some(address) = raw.device_addr_base else {
                continue;
            };
            // Only an unstepped pointer can be replaced by its base in a late insert.
            if raw.unmodelable || raw.const_off != 0 || !raw.dyn_terms.is_empty() {
                continue;
            }
            if let Some((pointer, LlType::Ptr(_))) = self.values.get(name) {
                self.bda_pointer_addresses.entry(*pointer).or_insert(address);
            }
        }
        self.opaque_resource_ids.extend(
            self.opaque_resource_pointers
                .iter()
                .filter_map(|name| self.values.get(name).map(|(id, _)| *id)),
        );
        Ok(())
    }

    fn seed_network_storage(
        &mut self,
        tir: &crate::native::tir::TirFunction,
        body_blocks: &[BodyBlock],
        params: &[(String, LlType)],
    ) {
        use crate::native::emitter::pointer_network::analyze_pointer_networks;

        let derived = crate::native::tir::derive_pointer_storage_from(
            tir,
            params,
            &self.ir.types,
            &self.pointer_storage,
        );
        let empty_pointees = HashMap::default();
        for network in analyze_pointer_networks(body_blocks, &empty_pointees) {
            let storages = network
                .members
                .iter()
                .filter_map(|member| derived.get(member).copied())
                .collect::<BTreeSet<_>>();
            let mut storages = storages.into_iter();
            let Some(storage) = storages.next() else {
                continue;
            };
            if storages.next().is_some() {
                continue;
            }
            for member in network.members {
                self.pointer_storage.entry(member).or_insert(storage);
            }
        }
    }

    fn lower_inline_bda_access_chains(
        &mut self,
        blocks: &mut [Block],
        substitutions: &HashMap<Word, Word>,
    ) -> Result<(), String> {
        if substitutions.is_empty() || !self.bda_device_pointers {
            return Ok(());
        }

        let mut value_types = HashMap::default();
        for instruction in self
            .module
            .types_global_values
            .iter()
            .chain(self.module.functions.iter().flat_map(|function| {
                function.parameters.iter().chain(
                    function
                        .blocks
                        .iter()
                        .flat_map(|block| block.instructions.iter()),
                )
            }))
            .chain(blocks.iter().flat_map(|block| block.instructions.iter()))
        {
            if let (Some(result), Some(result_type)) =
                (instruction.result_id, instruction.result_type)
            {
                value_types.insert(result, result_type);
            }
        }
        let pointer_pointees = self
            .interner
            .ptr_types
            .iter()
            .map(|((_, pointee), id)| (*id, pointee.clone()))
            .collect::<HashMap<_, _>>();
        let int64_types = self
            .interner
            .types
            .iter()
            .filter_map(|(ty, id)| matches!(ty, LlType::Int(64)).then_some(*id))
            .chain(
                self.interner
                    .signed_int_types
                    .iter()
                    .filter_map(|(ty, id)| matches!(ty, LlType::Int(64)).then_some(*id)),
            )
            .collect::<HashSet<_>>();
        let zero = self.const_uint(0)?;

        for block in blocks {
            let mut instruction_index = 0;
            while instruction_index < block.instructions.len() {
                let instruction = block.instructions[instruction_index].clone();
                if !matches!(
                    instruction.class.opcode,
                    Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain
                ) {
                    instruction_index += 1;
                    continue;
                }
                let Some(Operand::IdRef(base)) = instruction.operands.first() else {
                    instruction_index += 1;
                    continue;
                };
                let replacement = resolve_inline_substitution(*base, substitutions)?;
                let replacement_is_address = self.bda_address_values.contains(&replacement)
                    || self
                        .bda_direct_addresses
                        .values()
                        .any(|id| *id == replacement)
                    || self
                        .raw_offsets
                        .values()
                        .any(|raw| raw.device_addr_base == Some(replacement));
                let pointer_base_pointee = value_types
                    .get(base)
                    .and_then(|base_type| pointer_pointees.get(base_type))
                    .cloned();
                let direct_address_base = value_types
                    .get(base)
                    .is_some_and(|base_type| int64_types.contains(base_type));
                let direct_linear_index = match instruction.operands.as_slice() {
                    [Operand::IdRef(_), Operand::IdRef(index)]
                        if instruction.class.opcode == Op::PtrAccessChain =>
                    {
                        Some(*index)
                    }
                    [Operand::IdRef(_), Operand::IdRef(first), Operand::IdRef(index)]
                        if *first == zero =>
                    {
                        Some(*index)
                    }
                    _ => None,
                };
                if !((replacement != *base
                    && replacement_is_address
                    && pointer_base_pointee.is_some())
                    || (direct_address_base && direct_linear_index.is_some()))
                {
                    instruction_index += 1;
                    continue;
                }
                let Some(result_pointee) = instruction
                    .result_type
                    .and_then(|result_type| pointer_pointees.get(&result_type))
                    .cloned()
                else {
                    instruction_index += 1;
                    continue;
                };
                let base_pointee = pointer_base_pointee
                    .clone()
                    .unwrap_or_else(|| result_pointee.clone());

                let physical_base_type =
                    self.ptr_type_id(StorageClass::PhysicalStorageBuffer, &base_pointee)?;
                let physical_result_type =
                    self.ptr_type_id(StorageClass::PhysicalStorageBuffer, &result_pointee)?;
                let physical_base = self.fresh();
                block.instructions.insert(
                    instruction_index,
                    Self::inst(
                        Op::ConvertUToPtr,
                        Some(physical_base_type),
                        Some(physical_base),
                        vec![Operand::IdRef(replacement)],
                    ),
                );
                let access = &mut block.instructions[instruction_index + 1];
                if let Some(index) = direct_linear_index.filter(|_| direct_address_base) {
                    *access = Self::inst(
                        Op::PtrAccessChain,
                        Some(physical_result_type),
                        access.result_id,
                        vec![Operand::IdRef(physical_base), Operand::IdRef(index)],
                    );
                } else {
                    access.result_type = Some(physical_result_type);
                    access.operands[0] = Operand::IdRef(physical_base);
                }
                self.used_device_address = true;
                instruction_index += 2;
            }
        }
        Ok(())
    }

    /// Where code that builds `name` belongs: at its definition when another instruction asks for it.
    pub(in crate::native) fn built_at_definition(&self, name: &str) -> bool {
        self.tir_inst_sites
            .get(name)
            .is_some_and(|site| *site != self.current_tir_inst)
    }

    fn place_at_definition(&mut self, blocks: &mut [Block]) -> Result<(), String> {
        for block in blocks.iter_mut() {
            let mut at = 0;
            while at < block.instructions.len() {
                let inst = &block.instructions[at];
                let marker = match (inst.class.opcode, inst.operands.first()) {
                    (Op::Nop, Some(Operand::LiteralString(name))) => Some(name.clone()),
                    _ => None,
                };
                let Some(name) = marker else {
                    at += 1;
                    continue;
                };
                let code = self.at_definition.remove(&name).unwrap_or_default();
                let len = code.len();
                block.instructions.splice(at..=at, code);
                at += len;
            }
        }
        // Parameter addresses depend on nothing, so they lead the entry block.
        if let Some(entry) = blocks.first_mut() {
            let start = entry
                .instructions
                .iter()
                .take_while(|inst| matches!(inst.class.opcode, Op::Variable | Op::Phi))
                .count();
            entry
                .instructions
                .splice(start..start, self.entry_address_instructions.drain(..));
        }
        if let Some(name) = self.at_definition.keys().min() {
            return Err(format!(
                "native emitter: pointer {name} is used where its definition cannot reach"
            ));
        }
        Ok(())
    }

    pub(in crate::native) fn attach_phi_edge_instructions(
        &mut self,
        blocks: &mut [Block],
    ) -> Result<(), String> {
        for block in blocks {
            let Some(label) = block.label.as_ref().and_then(|label| label.result_id) else {
                continue;
            };
            let Some(edge_instructions) = self.phi_edge_instructions.remove(&label) else {
                continue;
            };
            let terminator = block.instructions.len().saturating_sub(1);
            let insert_at = if terminator > 0
                && matches!(
                    block.instructions[terminator - 1].class.opcode,
                    Op::SelectionMerge | Op::LoopMerge
                ) {
                terminator - 1
            } else {
                terminator
            };
            block
                .instructions
                .splice(insert_at..insert_at, edge_instructions);
        }
        if self.phi_edge_instructions.is_empty() {
            return Ok(());
        }
        let mut labels = self
            .phi_edge_instructions
            .keys()
            .copied()
            .collect::<Vec<_>>();
        labels.sort();
        Err(format!(
            "native emitter: phi incoming materializations reference missing predecessor ids: {labels:?}"
        ))
    }

    fn finalize_emitted_block_structure(
        &mut self,
        source_blocks: Vec<Block>,
    ) -> Result<Vec<Block>, String> {
        let mut finalized = Vec::new();
        let mut selections_sharing_loop_merge = Vec::new();
        let source_labels = self.block_labels.values().copied().collect::<HashSet<_>>();
        let mut source_exit_labels = HashMap::default();
        for source in source_blocks {
            let has_embedded_label = source
                .instructions
                .iter()
                .any(|instruction| instruction.class.opcode == Op::Label);
            let plain_loop_merge_target = source
                .instructions
                .iter()
                .find(|instruction| instruction.class.opcode == Op::LoopMerge)
                .and_then(|instruction| instruction.operands.first())
                .and_then(|operand| match operand {
                    Operand::IdRef(target) => Some(*target),
                    _ => None,
                });
            let plain_terminator_targets = source
                .instructions
                .last()
                .map(|instruction| match instruction.class.opcode {
                    Op::BranchConditional => instruction.operands.get(1..3).unwrap_or_default(),
                    Op::Switch => instruction.operands.get(1..).unwrap_or_default(),
                    _ => &[],
                })
                .unwrap_or_default();
            let plain_header_targets_loop_merge = plain_terminator_targets.iter().any(|operand| {
                matches!(
                    operand,
                    Operand::IdRef(target) if Some(*target) == plain_loop_merge_target
                )
            });
            let plain_header_has_store = source
                .instructions
                .iter()
                .any(|instruction| instruction.class.opcode == Op::Store);
            let needs_plain_loop_header_split = plain_loop_merge_target.is_some()
                && !plain_terminator_targets.is_empty()
                && source
                    .instructions
                    .iter()
                    .all(|instruction| instruction.class.opcode != Op::SelectionMerge)
                && (!plain_header_targets_loop_merge || plain_header_has_store);
            if !has_embedded_label && !needs_plain_loop_header_split {
                finalized.push(source);
                continue;
            }

            let source_label = source
                .label
                .clone()
                .ok_or_else(|| "native emitter: split source block has no label".to_string())?;
            let mut segments = Vec::new();
            let mut current = Block {
                label: Some(source_label.clone()),
                instructions: Vec::new(),
            };
            for instruction in source.instructions {
                if instruction.class.opcode == Op::Label {
                    if !current
                        .instructions
                        .last()
                        .is_some_and(|candidate| is_block_terminator(candidate.class.opcode))
                    {
                        return Err(
                            "native emitter: embedded label does not follow a terminator"
                                .to_string(),
                        );
                    }
                    segments.push(current);
                    current = Block {
                        label: Some(instruction),
                        instructions: Vec::new(),
                    };
                } else {
                    current.instructions.push(instruction);
                }
            }
            segments.push(current);

            let source_label_id = source_label
                .result_id
                .ok_or_else(|| "native emitter: split source label has no result id".to_string())?;
            let exit_label = segments
                .last()
                .and_then(|block| block.label.as_ref())
                .and_then(|label| label.result_id)
                .ok_or_else(|| "native emitter: split source exit has no label".to_string())?;
            if source_label_id != exit_label {
                source_exit_labels.insert(source_label_id, exit_label);
            }

            let loop_claims = segments
                .iter()
                .enumerate()
                .flat_map(|(block_index, block)| {
                    block
                        .instructions
                        .iter()
                        .enumerate()
                        .filter(|(_, instruction)| instruction.class.opcode == Op::LoopMerge)
                        .map(move |(instruction_index, _)| (block_index, instruction_index))
                })
                .collect::<Vec<_>>();
            if let [(claim_block, claim_instruction)] = loop_claims.as_slice() {
                let loop_merge = segments[*claim_block]
                    .instructions
                    .remove(*claim_instruction);
                let merge_target = loop_merge
                    .operands
                    .first()
                    .and_then(|operand| match operand {
                        Operand::IdRef(target) => Some(*target),
                        _ => None,
                    })
                    .ok_or_else(|| {
                        "native emitter: emitted OpLoopMerge has no id merge target".to_string()
                    })?;
                let phi_count = segments[0]
                    .instructions
                    .iter()
                    .take_while(|instruction| instruction.class.opcode == Op::Phi)
                    .count();
                let leading_phis = segments[0]
                    .instructions
                    .drain(..phi_count)
                    .collect::<Vec<_>>();
                let body_label = self.fresh();
                segments[0].label = Some(Self::inst(Op::Label, None, Some(body_label), vec![]));

                let claim_header = segments[*claim_block]
                    .label
                    .as_ref()
                    .and_then(|label| label.result_id)
                    .ok_or_else(|| "native emitter: split loop body has no label".to_string())?;
                if !has_embedded_label {
                    source_exit_labels.insert(source_label_id, claim_header);
                }
                let claim_instructions = &mut segments[*claim_block].instructions;
                let terminator_index =
                    claim_instructions.len().checked_sub(1).ok_or_else(|| {
                        "native emitter: split loop body has no terminator".to_string()
                    })?;
                if matches!(
                    claim_instructions[terminator_index].class.opcode,
                    Op::BranchConditional | Op::Switch
                ) && !claim_instructions
                    .iter()
                    .any(|instruction| instruction.class.opcode == Op::SelectionMerge)
                {
                    claim_instructions.insert(
                        terminator_index,
                        Self::inst(
                            Op::SelectionMerge,
                            None,
                            None,
                            vec![
                                Operand::IdRef(merge_target),
                                Operand::SelectionControl(SelectionControl::NONE),
                            ],
                        ),
                    );
                    selections_sharing_loop_merge.push((claim_header, merge_target));
                }

                let mut header_instructions = leading_phis;
                header_instructions.push(loop_merge);
                header_instructions.push(Self::inst(
                    Op::Branch,
                    None,
                    None,
                    vec![Operand::IdRef(body_label)],
                ));
                finalized.push(Block {
                    label: Some(source_label),
                    instructions: header_instructions,
                });
            } else if !loop_claims.is_empty() {
                return Err(
                    "native emitter: one source block emitted multiple loop claims".to_string(),
                );
            }
            finalized.extend(segments);
        }
        for block in &mut finalized {
            let Some(label) = block.label.as_ref().and_then(|label| label.result_id) else {
                continue;
            };
            if !source_labels.contains(&label) {
                continue;
            }
            for phi in block
                .instructions
                .iter_mut()
                .take_while(|instruction| instruction.class.opcode == Op::Phi)
            {
                for pair in phi.operands.chunks_mut(2) {
                    let [_, Operand::IdRef(predecessor)] = pair else {
                        return Err("native emitter: malformed source phi".to_string());
                    };
                    if let Some(exit_label) = source_exit_labels.get(predecessor) {
                        *predecessor = *exit_label;
                    }
                }
            }
        }
        for (header, target) in selections_sharing_loop_merge {
            self.privatize_emitted_selection_merge(&mut finalized, header, target)?;
        }
        Ok(finalized)
    }

    fn privatize_emitted_selection_merge(
        &mut self,
        blocks: &mut Vec<Block>,
        header: Word,
        target: Word,
    ) -> Result<(), String> {
        let labels = blocks
            .iter()
            .filter_map(|block| block.label.as_ref()?.result_id)
            .collect::<Vec<_>>();
        let successors = blocks
            .iter()
            .filter_map(|block| {
                let label = block.label.as_ref()?.result_id?;
                Some((label, emitted_block_successors(block)))
            })
            .collect::<HashMap<_, _>>();
        if labels.is_empty() {
            return Err("native emitter: split function has no entry block".to_string());
        }
        let dominators = crate::native::cfg::EmittedDominators::new(&labels, &successors);
        let redirected = blocks
            .iter()
            .filter_map(|block| {
                let label = block.label.as_ref()?.result_id?;
                (dominators.dominates(header, label)
                    && !dominators.dominates(target, label)
                    && emitted_block_successors(block).contains(&target))
                .then_some(label)
            })
            .collect::<HashSet<_>>();
        if redirected.is_empty() {
            return Err("native emitter: split selection has no owned merge edge".to_string());
        }

        let target_index = blocks
            .iter()
            .position(|block| {
                block.label.as_ref().and_then(|label| label.result_id) == Some(target)
            })
            .ok_or_else(|| "native emitter: split selection merge block is missing".to_string())?;
        let synthetic_label = self.fresh();
        let mut synthetic_instructions = Vec::new();
        let mut phi_updates = Vec::new();
        for (instruction_index, instruction) in blocks[target_index]
            .instructions
            .iter()
            .take_while(|instruction| instruction.class.opcode == Op::Phi)
            .enumerate()
        {
            let mut kept = Vec::new();
            let mut routed = Vec::new();
            for pair in instruction.operands.chunks(2) {
                let [_, Operand::IdRef(predecessor)] = pair else {
                    return Err("native emitter: malformed phi at split loop merge".to_string());
                };
                if redirected.contains(predecessor) {
                    routed.extend_from_slice(pair);
                } else {
                    kept.extend_from_slice(pair);
                }
            }
            if routed.is_empty() {
                continue;
            }
            let routed_value = if routed.len() == 2 {
                routed[0].clone()
            } else {
                let result = self.fresh();
                synthetic_instructions.push(Self::inst(
                    Op::Phi,
                    instruction.result_type,
                    Some(result),
                    routed,
                ));
                Operand::IdRef(result)
            };
            kept.push(routed_value);
            kept.push(Operand::IdRef(synthetic_label));
            phi_updates.push((instruction_index, kept));
        }
        synthetic_instructions.push(Self::inst(
            Op::Branch,
            None,
            None,
            vec![Operand::IdRef(target)],
        ));

        let header_block = blocks
            .iter_mut()
            .find(|block| block.label.as_ref().and_then(|label| label.result_id) == Some(header))
            .ok_or_else(|| "native emitter: split selection header is missing".to_string())?;
        let selection_merge = header_block
            .instructions
            .iter_mut()
            .find(|instruction| {
                instruction.class.opcode == Op::SelectionMerge
                    && instruction.operands.first() == Some(&Operand::IdRef(target))
            })
            .ok_or_else(|| "native emitter: split selection claim is missing".to_string())?;
        selection_merge.operands[0] = Operand::IdRef(synthetic_label);
        for block in blocks.iter_mut() {
            let label = block.label.as_ref().and_then(|label| label.result_id);
            if label.is_some_and(|label| redirected.contains(&label)) {
                redirect_emitted_terminator_target(block, target, synthetic_label);
            }
        }
        for (instruction_index, operands) in phi_updates {
            blocks[target_index].instructions[instruction_index].operands = operands.into();
        }
        blocks.insert(
            target_index,
            Block {
                label: Some(Self::inst(Op::Label, None, Some(synthetic_label), vec![])),
                instructions: synthetic_instructions,
            },
        );
        Ok(())
    }

    pub(super) fn inject_static_initializer_calls(
        &mut self,
        entry_name: Option<&str>,
        initializer_names: &[String],
    ) -> Result<(), String> {
        let Some(entry_name) = entry_name else {
            return Ok(());
        };
        let entry_id = *self
            .function_ids
            .get(entry_name)
            .ok_or_else(|| format!("native emitter: missing function id for {entry_name}"))?;
        let initializer_ids = initializer_names
            .iter()
            .map(|initializer_name| {
                self.function_ids
                    .get(initializer_name)
                    .copied()
                    .ok_or_else(|| {
                        format!("native emitter: missing function id for {initializer_name}")
                    })
            })
            .collect::<Result<Vec<_>, _>>()?;
        if initializer_ids.is_empty() {
            return Ok(());
        }

        let void = self.type_id(&LlType::Void)?;
        let calls = initializer_ids
            .into_iter()
            .map(|callee| {
                Self::inst(
                    Op::FunctionCall,
                    Some(void),
                    Some(self.fresh()),
                    vec![Operand::IdRef(callee)],
                )
            })
            .collect::<Vec<_>>();
        let entry = self
            .module
            .functions
            .iter_mut()
            .find(|function| {
                function.def.as_ref().and_then(|def| def.result_id) == Some(entry_id)
                    && !function.blocks.is_empty()
            })
            .ok_or_else(|| {
                format!(
                    "native emitter: emitted entry function {} not found",
                    entry_name
                )
            })?;
        let first_block = entry
            .blocks
            .first_mut()
            .ok_or_else(|| format!("native emitter: entry function {} has no block", entry_id))?;
        let insert_at = first_block
            .instructions
            .iter()
            .take_while(|instruction| instruction.class.opcode == Op::Variable)
            .count();
        first_block.instructions.splice(insert_at..insert_at, calls);
        Ok(())
    }

    fn use_implied_pointees(&self) -> HashMap<String, LlType> {
        let mut m = self.pointer_pointees.clone_map();
        for (name, ty) in &self.tir_use_pointees {
            if let Ok(resolved) = self.resolve_type(ty) {
                m.insert(name.clone(), resolved);
            }
        }
        m
    }

    fn seed_network_pointees(&mut self, body_blocks: &[BodyBlock]) {
        use crate::native::emitter::pointer_network::{
            analyze_networks_by_access, array_indexed_scalar_bases, NetworkClass,
        };
        let array_indexed = array_indexed_scalar_bases(body_blocks);
        for net in analyze_networks_by_access(body_blocks) {
            if matches!(net.class, NetworkClass::WholeVsPart(LlType::Half))
                && net
                    .members
                    .iter()
                    .all(|member| self.null_rooted_pointer_values.contains(member))
            {
                for member in &net.members {
                    self.network_pointees.insert(member.clone(), LlType::Int(8));
                }
                continue;
            }
            if !matches!(net.class, NetworkClass::Uniform) {
                continue;
            }
            let [pointee] = net.pointees.as_slice() else {
                continue;
            };
            if matches!(pointee, LlType::Int(8)) {
                continue;
            }
            if net.members.iter().any(|m| array_indexed.contains(m)) {
                continue;
            }
            if net.members.iter().any(|m| {
                self.pointer_pointees
                    .get(m)
                    .is_some_and(|p| !matches!(p, LlType::Int(8)) && p != pointee)
                    && matches!(
                        self.pointer_storage.get(m),
                        Some(StorageClass::Workgroup | StorageClass::Private)
                    )
            }) {
                continue;
            }
            for member in &net.members {
                self.network_pointees
                    .insert(member.clone(), pointee.clone());
            }
        }
    }

    fn report_pointer_networks(&self, fn_name: &str, body_blocks: &[BodyBlock]) {
        use crate::native::emitter::pointer_network::{
            analyze_networks_by_access, analyze_pointer_networks, NetworkClass,
        };
        let use_implied = self.use_implied_pointees();
        let carrier_class: crate::fxhash::HashMap<Vec<String>, NetworkClass> =
            analyze_pointer_networks(body_blocks, &use_implied)
                .into_iter()
                .map(|n| (n.members, n.class))
                .collect();
        for net in analyze_networks_by_access(body_blocks) {
            let carrier = carrier_class.get(&net.members);
            if matches!(net.class, NetworkClass::Uniform)
                && matches!(carrier, Some(NetworkClass::Uniform) | None)
            {
                continue;
            }
            let carrier_tag = match carrier {
                Some(c) if c != &net.class => format!(" carrier={c:?}"),
                _ => String::new(),
            };
            eprintln!(
                "PTR-NETWORK {fn_name} {:?}{carrier_tag} members={} pointees={:?}",
                net.class,
                net.members.len(),
                net.pointees,
            );
        }
    }

    pub(super) fn scan_int_atomic_reinterpret_globals(
        globals: &[LlGlobal],
        functions: &[LlFunction],
    ) -> HashSet<String> {
        let global_names: HashSet<&str> = globals.iter().map(|g| g.name.as_str()).collect();
        let mut int_atomic = HashSet::default();
        let mut float_atomic = HashSet::default();
        for function in functions {
            for block in &function.blocks {
                let Some(carrier) = &block.typed else {
                    continue;
                };
                for inst in &carrier.insts {
                    if !matches!(inst.opcode.as_str(), "call" | "tail") {
                        continue;
                    }
                    let Some(call) = &inst.call() else { continue };
                    if !call.callee.starts_with("air.atomic.") {
                        continue;
                    }
                    let Some(LlValue::Global(name)) = call.args.first().map(|a| &a.value) else {
                        continue;
                    };
                    if !global_names.contains(name.as_str()) {
                        continue;
                    }
                    if call.callee.ends_with(".i32") {
                        int_atomic.insert(name.clone());
                    } else if call.callee.ends_with(".f32") {
                        float_atomic.insert(name.clone());
                    }
                }
            }
        }
        int_atomic
            .into_iter()
            .filter(|name| !float_atomic.contains(name))
            .collect()
    }

    pub(super) fn byte_storage_type(&self, ty: &LlType) -> Result<LlType, String> {
        let (size, align) = self.raw_type_size_align(ty)?;
        let len = u32::try_from(round_up_u64(size, align))
            .map_err(|_| "native emitter: byte allocation too large")?;
        if len == 0 || self.ir.type_contains_pointer(ty) {
            return Err(format!("native emitter: unsupported byte allocation {ty:?}"));
        }
        Ok(LlType::Array(Box::new(LlType::Int(8)), len))
    }

    pub(super) fn global_declared_pointee(&self, global: &LlGlobal) -> Result<LlType, String> {
        let ty = self.resolve_type(&global.ty)?;
        if global.addrspace == 3 && self.ir.byte_storage_roots.contains(&(String::new(), global.name.clone())) {
            return self.byte_storage_type(&ty);
        }
        if global.addrspace == 3
            && ty == LlType::Float
            && self.int_atomic_reinterpret_globals.contains(&global.name)
        {
            return Ok(LlType::Int(32));
        }
        if global.addrspace != 3 && self.byte_view_reinterpret_globals.contains(&global.name) {
            if let Some(size) = i8_leaf_byte_size(&ty) {
                return Ok(LlType::Array(Box::new(LlType::Int(8)), size));
            }
        }
        if global.addrspace != 3 {
            if let Some(view) = self.flat_scalar_reinterpret_globals.get(&global.name) {
                return Ok(view.clone());
            }
        }
        Ok(ty)
    }

    pub(super) fn scan_byte_view_reinterpret_globals(&self) -> Result<HashSet<String>, String> {
        let globals = &self.ir.globals;
        let functions = &self.ir.functions;
        let mut reinterpreted = HashSet::default();
        let declared: HashMap<&str, &LlType> =
            globals.iter().map(|g| (g.name.as_str(), &g.ty)).collect();
        for function in functions {
            for block in &function.blocks {
                let Some(carrier) = &block.typed else {
                    continue;
                };
                for inst in &carrier.insts {
                    let Some(gep) = &inst.gep() else { continue };
                    let LlValue::Global(base) = &gep.base.value else {
                        continue;
                    };
                    let Some(declared_ty) = declared.get(base.as_str()) else {
                        continue;
                    };
                    let declared_ty = self.resolve_type(declared_ty)?;
                    let source_ty = self.resolve_type(&gep.source_ty)?;
                    if source_ty != declared_ty && i8_leaf_byte_size(&declared_ty).is_some() {
                        reinterpreted.insert(base.clone());
                    }
                }
            }
        }
        Ok(reinterpreted)
    }

    pub(super) fn scan_flat_scalar_reinterpret_globals(
        &self,
    ) -> Result<HashMap<String, LlType>, String> {
        let globals = &self.ir.globals;
        let functions = &self.ir.functions;
        let mut reinterpreted = HashMap::default();
        let declared: HashMap<&str, &LlType> =
            globals.iter().map(|g| (g.name.as_str(), &g.ty)).collect();
        let functions_by_name: HashMap<&str, &LlFunction> =
            functions.iter().map(|f| (f.name.as_str(), f)).collect();
        for function in functions {
            for block in &function.blocks {
                let Some(carrier) = &block.typed else {
                    continue;
                };
                for inst in &carrier.insts {
                    if let Some(gep) = &inst.gep() {
                        let LlValue::Global(base) = &gep.base.value else {
                            continue;
                        };
                        let Some(declared_ty) = declared.get(base.as_str()) else {
                            continue;
                        };
                        let declared_ty = self.resolve_type(declared_ty)?;
                        let source_ty = self.resolve_type(&gep.source_ty)?;
                        if source_ty != declared_ty {
                            if let Some(view) =
                                flat_scalar_reinterpret_view(&declared_ty, &source_ty)
                            {
                                reinterpreted.entry(base.clone()).or_insert(view);
                            }
                        }
                    }
                    let Some(call_result) = inst.emit_scan_call() else {
                        continue;
                    };
                    let call = call_result?;
                    let Some(callee) = functions_by_name.get(call.callee.as_str()) else {
                        continue;
                    };
                    for (index, arg) in call.args.iter().enumerate() {
                        let LlValue::Global(base) = &arg.value else {
                            continue;
                        };
                        let Some(declared_ty) = declared.get(base.as_str()) else {
                            continue;
                        };
                        let Some((param_name, _)) = callee.params.get(index) else {
                            continue;
                        };
                        let Some(expected) =
                            self.function_param_concrete_pointee(&callee.name, index, param_name)
                        else {
                            continue;
                        };
                        let declared_ty = self.resolve_type(declared_ty)?;
                        let expected = self.resolve_type(&expected)?;
                        if expected != declared_ty {
                            if let Some(view) =
                                flat_scalar_reinterpret_view(&declared_ty, &expected)
                            {
                                reinterpreted.entry(base.clone()).or_insert(view);
                            }
                        }
                    }
                }
            }
        }
        Ok(reinterpreted)
    }

    pub(super) fn emit_global(&mut self, global: &LlGlobal) -> Result<(), String> {
        let ty = self.global_declared_pointee(global)?;
        let storage = if global.addrspace == 3 {
            StorageClass::Workgroup
        } else {
            StorageClass::Private
        };
        let ptr_ty = self.ptr_type_id(storage, &ty)?;
        let initializer = if storage == StorageClass::Private {
            Some(match &global.initializer {
                Some(initializer) => {
                    let initializer_ty = self.resolve_type(&initializer.ty)?;
                    if initializer_ty != ty {
                        let LlType::Array(elem, len) = &ty else {
                            return Err(format!(
                                "native emitter: global {} initializer type {:?} does not match {:?}",
                                global.name, initializer_ty, ty
                            ));
                        };
                        if elem.as_ref() == &LlType::Int(8)
                            && self.byte_view_reinterpret_globals.contains(&global.name)
                        {
                            let mut bytes = Vec::new();
                            self.append_i8_initializer_bytes(
                                &initializer.value,
                                &initializer_ty,
                                &mut bytes,
                            )?;
                            if bytes.len() != *len as usize {
                                return Err(format!(
                                    "native emitter: global {} byte-flattened initializer is {} bytes, declared {}",
                                    global.name,
                                    bytes.len(),
                                    len
                                ));
                            }
                            let flat = LlValue::Array(
                                bytes
                                    .into_iter()
                                    .map(|byte| TypedValue {
                                        ty: LlType::Int(8),
                                        value: LlValue::Int(u64::from(byte)),
                                    })
                                    .collect(),
                            );
                            self.const_initializer_id(&flat, &ty)?
                        } else if let Some(view_ty) = self
                            .flat_scalar_reinterpret_globals
                            .get(&global.name)
                            .cloned()
                        {
                            let Some((leaf, count)) = flat_scalar_leaf_count(&initializer_ty)
                            else {
                                return Err(format!(
                                    "native emitter: global {} initializer type {:?} does not match {:?}",
                                    global.name, initializer_ty, ty
                                ));
                            };
                            let Some((view_leaf, view_count)) = flat_scalar_leaf_count(&view_ty)
                            else {
                                return Err(format!(
                                    "native emitter: global {} initializer type {:?} does not match {:?}",
                                    global.name, initializer_ty, ty
                                ));
                            };
                            if !types_compatible(&view_leaf, &leaf) || view_count != count {
                                return Err(format!(
                                    "native emitter: global {} initializer type {:?} does not match {:?}",
                                    global.name, initializer_ty, ty
                                ));
                            }
                            let mut values = Vec::new();
                            self.append_flat_scalar_initializer(
                                &initializer.value,
                                &initializer_ty,
                                &leaf,
                                &mut values,
                            )?;
                            let mut values = values.into_iter();
                            let flat = self.scalar_initializer_from_flat(&view_ty, &mut values)?;
                            self.const_initializer_id(&flat, &view_ty)?
                        } else {
                            return Err(format!(
                                "native emitter: global {} initializer type {:?} does not match {:?}",
                                global.name, initializer_ty, ty
                            ));
                        }
                    } else {
                        self.const_initializer_id(&initializer.value, &initializer.ty)?
                    }
                }
                None => self.const_null(&ty)?,
            })
        } else {
            None
        };
        let id = self.fresh();
        let mut operands = vec![Operand::StorageClass(storage)];
        if let Some(initializer) = initializer {
            operands.push(Operand::IdRef(initializer));
        }
        self.module.types_global_values.push(Self::inst(
            Op::Variable,
            Some(ptr_ty),
            Some(id),
            operands,
        ));
        self.module.debug_names.push(Self::inst(
            Op::Name,
            None,
            None,
            vec![
                Operand::IdRef(id),
                Operand::LiteralString(global.name.trim_start_matches('@').to_string()),
            ],
        ));
        self.reserve_variable_address(id, &global.ty);
        self.global_values
            .insert(global.name.clone(), (id, LlType::Ptr(global.addrspace)));
        self.pointer_pointees.insert(global.name.clone(), ty);
        Ok(())
    }

    fn append_i8_initializer_bytes(
        &mut self,
        value: &LlValue,
        ty: &LlType,
        out: &mut Vec<u8>,
    ) -> Result<(), String> {
        let ty = self.resolve_type(ty)?;
        match value {
            LlValue::Zero | LlValue::Undef => {
                let size = i8_leaf_byte_size(&ty)
                    .ok_or_else(|| format!("native emitter: cannot byte-flatten zero of {ty:?}"))?;
                out.extend(std::iter::repeat_n(0u8, size as usize));
                Ok(())
            }
            LlValue::Int(v) if ty == LlType::Int(8) => {
                out.push(*v as u8);
                Ok(())
            }
            LlValue::SignedInt(v) if ty == LlType::Int(8) => {
                out.push(*v as u8);
                Ok(())
            }
            LlValue::Hex(v) if ty == LlType::Int(8) => {
                out.push(*v as u8);
                Ok(())
            }
            LlValue::Array(elems) | LlValue::Struct(elems) => {
                for elem in elems {
                    self.append_i8_initializer_bytes(&elem.value, &elem.ty, out)?;
                }
                Ok(())
            }
            other => Err(format!(
                "native emitter: cannot byte-flatten initializer {other:?} of {ty:?}"
            )),
        }
    }

    fn append_flat_scalar_initializer(
        &mut self,
        value: &LlValue,
        ty: &LlType,
        leaf: &LlType,
        out: &mut Vec<TypedValue>,
    ) -> Result<(), String> {
        let ty = self.resolve_type(ty)?;
        match value {
            LlValue::Zero | LlValue::Undef => {
                let (actual_leaf, count) = flat_scalar_leaf_count(&ty).ok_or_else(|| {
                    format!("native emitter: cannot scalar-flatten zero of {ty:?}")
                })?;
                if !types_compatible(&actual_leaf, leaf) {
                    return Err(format!(
                        "native emitter: cannot scalar-flatten {ty:?} as {leaf:?}"
                    ));
                }
                out.extend(std::iter::repeat_n(
                    TypedValue {
                        ty: leaf.clone(),
                        value: LlValue::Zero,
                    },
                    count as usize,
                ));
                Ok(())
            }
            LlValue::Array(elems) | LlValue::Struct(elems) => {
                for elem in elems {
                    self.append_flat_scalar_initializer(&elem.value, &elem.ty, leaf, out)?;
                }
                Ok(())
            }
            scalar if types_compatible(&ty, leaf) => {
                out.push(TypedValue {
                    ty,
                    value: scalar.clone(),
                });
                Ok(())
            }
            other => Err(format!(
                "native emitter: cannot scalar-flatten initializer {other:?} of {ty:?} as {leaf:?}"
            )),
        }
    }

    fn scalar_initializer_from_flat<I>(
        &mut self,
        ty: &LlType,
        values: &mut I,
    ) -> Result<LlValue, String>
    where
        I: Iterator<Item = TypedValue>,
    {
        let ty = self.resolve_type(ty)?;
        match ty {
            LlType::Array(elem, len) => {
                let elem = self.resolve_type(&elem)?;
                let mut elems = Vec::with_capacity(len as usize);
                for _ in 0..len {
                    elems.push(TypedValue {
                        ty: elem.clone(),
                        value: self.scalar_initializer_from_flat(&elem, values)?,
                    });
                }
                Ok(LlValue::Array(elems))
            }
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let mut elems = Vec::with_capacity(fields.len());
                for field in fields {
                    let field = self.resolve_type(&field)?;
                    elems.push(TypedValue {
                        ty: field.clone(),
                        value: self.scalar_initializer_from_flat(&field, values)?,
                    });
                }
                Ok(LlValue::Struct(elems))
            }
            scalar => {
                let value = values
                    .next()
                    .ok_or_else(|| format!("native emitter: missing scalar for {scalar:?}"))?;
                if !types_compatible(&value.ty, &scalar) {
                    return Err(format!(
                        "native emitter: scalar initializer {:?} does not match {scalar:?}",
                        value.ty
                    ));
                }
                Ok(value.value)
            }
        }
    }

    pub(super) fn function_param_concrete_pointee(
        &self,
        func: &str,
        index: usize,
        name: &str,
    ) -> Option<LlType> {
        self.function_param_pointees
            .get(&(func.to_string(), index))
            .cloned()
            .or_else(|| {
                self.ir
                    .ptr_pointees
                    .get(&(func.to_string(), name.to_string()))
                    .cloned()
            })
    }

    pub(super) fn concrete_vector_workgroup_raw_param_pointee(
        &self,
        func: &str,
        index: usize,
        name: &str,
    ) -> Option<LlType> {
        let key = (func.to_string(), name.to_string());
        if !self.ir.raw_buffer_params.contains(&key)
            || self.ir.param_connected_raw_params.contains(&key)
            // Byte GEPs must retain byte offsets, including offsets carried by pointer phis.
            // A concrete vector view would interpret those offsets as vector indices.
            || self.ir.byte_addressed_raw_params.contains(&key)
        {
            return None;
        }
        self.function_param_concrete_pointee(func, index, name)
            .filter(vector_backed_workgroup_raw_pointee)
    }

    /// Entry buffer parameters whose pointer reaches (through GEPs, bitcasts and address-space casts) a helper
    /// parameter that param_type_id lowers to a 64-bit device address. The call site needs the buffer's address for
    /// it; with no address recorded for the root, raw_device_call_arg_id gave up and the call passed the descriptor
    /// variable, and the helper's byte-offset arithmetic then added an offset to a pointer (VFX particle and Vista
    /// splat shaders; Unity WebGL through ANGLE, #406: "owned IAdd ... TypePointer StorageBuffer").
    fn entry_params_reaching_device_address_helpers(&self, f: &LlFunction) -> HashSet<String> {
        let mut reaching = HashSet::default();
        if !self.ir.entry_functions.contains(&f.name) {
            return reaching;
        }
        let mut root_of: HashMap<String, String> = f
            .params
            .iter()
            .filter(|(_, ty)| matches!(ty, LlType::Ptr(1 | 2)))
            .map(|(name, _)| (name.clone(), name.clone()))
            .collect();
        for inst in f.carrier_insts() {
            let source = match inst.opcode {
                TirOpcode::GetElementPtr => inst.gep().as_deref().and_then(|gep| match &gep.base.value {
                    LlValue::Local(name) => Some(name.clone()),
                    _ => None,
                }),
                TirOpcode::Bitcast => inst.bitcast().and_then(|(src, _)| match src.value {
                    LlValue::Local(name) => Some(name),
                    _ => None,
                }),
                TirOpcode::AddrSpaceCast => match inst.operands.first() {
                    Some(TirOperand::Value { name, .. }) => Some(name.clone()),
                    _ => None,
                },
                _ => None,
            };
            if let (Some(source), Some(result)) = (source, inst.result.as_ref()) {
                if let Some(root) = root_of.get(&source).cloned() {
                    root_of.insert(result.clone(), root);
                }
                continue;
            }
            let Some(call) = inst.call().as_deref() else {
                continue;
            };
            if self.ir.entry_functions.contains(&call.callee) {
                continue;
            }
            let Some(callee) = self.ir.functions.iter().find(|g| g.name == call.callee) else {
                continue;
            };
            for (arg, (param_name, param_ty)) in call.args.iter().zip(callee.params.iter()) {
                let LlValue::Local(arg_name) = &arg.value else {
                    continue;
                };
                let Some(root) = root_of.get(arg_name) else {
                    continue;
                };
                if matches!(param_ty, LlType::Ptr(1 | 2))
                    && self
                        .ir
                        .raw_buffer_params
                        .contains(&(callee.name.clone(), param_name.clone()))
                {
                    reaching.insert(root.clone());
                }
            }
        }
        reaching
    }

    pub(super) fn byte_param_type(&self, func: &str, name: &str, space: u32) -> Option<LlType> {
        if !self.ir.byte_storage_roots.contains(&(func.to_string(), name.to_string())) {
            return None;
        }
        let byte = Box::new(LlType::Int(8));
        Some(if space == 3 {
            // Preserve the default 2048-word workgroup allocation.
            LlType::Array(byte, 8192)
        } else {
            LlType::Struct(vec![LlType::Array(byte, 0)])
        })
    }

    pub(super) fn param_type_id(
        &mut self,
        func: &str,
        index: usize,
        name: &str,
        ty: &LlType,
    ) -> Result<Word, String> {
        if let LlType::Ptr(addrspace) = ty {
            if self.bda_device_pointers
                && *addrspace == 0
                && !self.ir.entry_functions.contains(func)
                && self
                    .ir
                    .metadata_data_buffer_params
                    .contains(&(func.to_string(), name.to_string()))
            {
                return self.type_id(&LlType::Int(64));
            }
            if self
                .ir
                .raw_buffer_params
                .contains(&(func.to_string(), name.to_string()))
            {
                if self.bda_device_pointers
                    && (*addrspace == 1
                        || (*addrspace == 2
                            && self.ir.functions.iter().any(|g| {
                                g.carrier_insts()
                                    .any(|i| i.call().as_deref().is_some_and(|c| c.callee == func))
                            })))
                    && !self.ir.entry_functions.contains(func)
                {
                    return self.type_id(&LlType::Int(64));
                }
                if let Some(bytes) = self.byte_param_type(func, name, *addrspace) {
                    if *addrspace != 3 {
                        self.require_extension("SPV_KHR_8bit_storage");
                        self.require_capability(Capability::StorageBuffer8BitAccess);
                    }
                    return self.ptr_type_id(llvm_pointer_storage(*addrspace)?, &bytes);
                }
                if *addrspace == 3 {
                    if let Some(pointee) =
                        self.concrete_vector_workgroup_raw_param_pointee(func, index, name)
                    {
                        return self.ptr_type_id(StorageClass::Workgroup, &pointee);
                    }
                    return self.ptr_type_id(StorageClass::Workgroup, &raw_workgroup_array_type());
                }
                return self.ptr_type_id(StorageClass::UniformConstant, &raw_buffer_block_type());
            }
            let storage = if *addrspace == 4
                && (self.ir.imageblock_dimensions.is_some() || self.ir.imageblock_shared_cells)
            {
                StorageClass::Workgroup
            } else {
                llvm_pointer_storage(*addrspace)?
            };
            if let Some(pointee) = self
                .function_param_pointees
                .get(&(func.to_string(), index))
                .cloned()
            {
                return self.ptr_type_id(storage, &pointee);
            }
            if let Some(pointee) = self
                .ir
                .ptr_pointees
                .get(&(func.to_string(), name.to_string()))
                .cloned()
            {
                return self.ptr_type_id(storage, &pointee);
            }
        }
        self.type_id(ty)
    }

    pub(super) fn emit_declaration(&mut self, decl: &LlDeclaration) -> Result<(), String> {
        let ret_ty = self.resolve_type(&decl.ret)?;
        let ret_id = self.type_id(&ret_ty)?;
        let param_types: Vec<Word> = decl
            .params
            .iter()
            .map(|ty| self.type_id(ty))
            .collect::<Result<Vec<_>, _>>()?;
        let fn_ty = self.function_type_id(ret_id, &param_types);

        let func_id = *self
            .function_ids
            .get(&decl.name)
            .ok_or_else(|| format!("native emitter: missing declaration id for {}", decl.name))?;
        self.module.debug_names.push(Self::inst(
            Op::Name,
            None,
            None,
            vec![
                Operand::IdRef(func_id),
                Operand::LiteralString(decl.name.clone()),
            ],
        ));
        let mut params = Vec::with_capacity(param_types.len());
        for type_id in &param_types {
            let id = self.fresh();
            params.push(Self::inst(
                Op::FunctionParameter,
                Some(*type_id),
                Some(id),
                vec![],
            ));
        }
        self.module.functions.push(Function {
            def: Some(Self::inst(
                Op::Function,
                Some(ret_id),
                Some(func_id),
                vec![
                    Operand::FunctionControl(FunctionControl::NONE),
                    Operand::IdRef(fn_ty),
                ],
            )),
            end: Some(Self::inst(Op::FunctionEnd, None, None, vec![])),
            parameters: params,
            blocks: vec![],
        });
        Ok(())
    }

    pub(in crate::native::emitter) fn raw_workgroup_cursor_param(
        &self,
        func: &str,
        index: usize,
        name: &str,
        ty: &LlType,
    ) -> bool {
        !self.ir.entry_functions.contains(func)
            && matches!(self.resolve_type(ty), Ok(LlType::Ptr(3)))
            && self
                .ir
                .raw_buffer_params
                .contains(&(func.to_string(), name.to_string()))
            && self
                .concrete_vector_workgroup_raw_param_pointee(func, index, name)
                .is_none()
    }

    pub(super) fn function_type_id(&mut self, ret_id: Word, param_types: &[Word]) -> Word {
        let mut key = Vec::with_capacity(param_types.len() + 1);
        key.push(ret_id);
        key.extend_from_slice(param_types);
        if let Some(id) = self.interner.function_types.get(&key) {
            return *id;
        }
        let id = self.fresh();
        let mut operands = vec![Operand::IdRef(ret_id)];
        operands.extend(param_types.iter().map(|id| Operand::IdRef(*id)));
        self.module.types_global_values.push(Self::inst(
            Op::TypeFunction,
            None,
            Some(id),
            operands,
        ));
        self.interner.function_types.insert(key, id);
        id
    }
}

fn retire_dead_local_pointer_table_projections(
    blocks: &mut [Block],
    roots: &HashSet<Word>,
    protected: &HashSet<Word>,
    debug_names: &mut Vec<Instruction>,
    annotations: &mut Vec<Instruction>,
) {
    if roots.is_empty() {
        return;
    }
    let is_projection = |instruction: &Instruction| {
        matches!(
            instruction.class.opcode,
            Op::AccessChain
                | Op::InBoundsAccessChain
                | Op::PtrAccessChain
                | Op::InBoundsPtrAccessChain
                | Op::Bitcast
                | Op::CopyObject
        )
    };
    let mut candidates = roots.clone();
    loop {
        let additions = blocks
            .iter()
            .flat_map(|block| &block.instructions)
            .filter(|instruction| is_projection(instruction))
            .filter(|instruction| {
                instruction
                    .operands
                    .iter()
                    .any(|operand| matches!(operand, Operand::IdRef(id) if candidates.contains(id)))
            })
            .filter_map(|instruction| instruction.result_id)
            .filter(|result| !candidates.contains(result))
            .collect::<Vec<_>>();
        if additions.is_empty() {
            break;
        }
        candidates.extend(additions);
    }

    let mut removed = HashSet::default();
    loop {
        let mut used = blocks
            .iter()
            .flat_map(|block| &block.instructions)
            .flat_map(|instruction| &instruction.operands)
            .filter_map(|operand| match operand {
                Operand::IdRef(id) => Some(*id),
                _ => None,
            })
            .collect::<HashSet<_>>();
        used.extend(protected.iter().copied());
        let mut changed = false;
        for block in blocks.iter_mut() {
            block.instructions.retain(|instruction| {
                let discard = is_projection(instruction)
                    && instruction.result_id.is_some_and(|result| {
                        candidates.contains(&result) && !used.contains(&result)
                    });
                if discard {
                    if let Some(result) = instruction.result_id {
                        removed.insert(result);
                    }
                    changed = true;
                }
                !discard
            });
        }
        if !changed {
            break;
        }
    }
    let references_removed = |instruction: &Instruction| {
        instruction
            .operands
            .iter()
            .any(|operand| matches!(operand, Operand::IdRef(id) if removed.contains(id)))
    };
    debug_names.retain(|instruction| !references_removed(instruction));
    annotations.retain(|instruction| !references_removed(instruction));
}

fn flat_scalar_reinterpret_view(declared: &LlType, source: &LlType) -> Option<LlType> {
    let (declared_leaf, declared_count) = flat_scalar_leaf_count(declared)?;
    let (source_leaf, source_count) = flat_scalar_leaf_count(source)?;
    if source_count == 0
        || !types_compatible(&declared_leaf, &source_leaf)
        || declared_count % source_count != 0
    {
        return None;
    }
    let len = declared_count / source_count;
    if len == 1 {
        Some(source.clone())
    } else {
        Some(LlType::Array(Box::new(source.clone()), len))
    }
}

fn apply_inline_parameter_substitutions(
    blocks: &mut [Block],
    substitutions: &HashMap<Word, Word>,
) -> Result<(), String> {
    if substitutions.is_empty() {
        return Ok(());
    }
    for instruction in blocks
        .iter_mut()
        .flat_map(|block| block.instructions.iter_mut())
    {
        for operand in &mut instruction.operands {
            if let Operand::IdRef(id) = operand {
                *id = resolve_inline_substitution(*id, substitutions)?;
            }
        }
    }
    Ok(())
}

fn resolve_inline_substitution(
    id: Word,
    substitutions: &HashMap<Word, Word>,
) -> Result<Word, String> {
    let mut replacement = id;
    let mut visited = HashSet::default();
    while let Some(next) = substitutions.get(&replacement) {
        if !visited.insert(replacement) {
            return Err("native emitter: inline parameter substitution cycle".to_string());
        }
        replacement = *next;
    }
    Ok(replacement)
}

fn reorder_forward_local_def_blocks(
    body_blocks: &mut Vec<BodyBlock>,
    defuse: &ReorderDefUse,
) -> Result<(), String> {
    if body_blocks.len() <= 2 {
        return Ok(());
    }

    let mut seen_orders = HashSet::default();
    let max_moves = body_blocks.len() * body_blocks.len();
    let mut moves = 0;
    loop {
        let order = body_blocks
            .iter()
            .map(|block| block.name.clone())
            .collect::<Vec<_>>();
        if !seen_orders.insert(order) {
            return Err(format!(
                "native emitter: cyclic forward local block dependencies while reordering blocks after {moves} moves"
            ));
        }

        let mut use_indices_by_name: HashMap<&str, Vec<usize>> = HashMap::default();
        for (idx, block) in body_blocks.iter().enumerate().skip(1) {
            if let Some(uses) = defuse.uses_by_block.get(&block.name) {
                for name in uses {
                    use_indices_by_name
                        .entry(name.as_str())
                        .or_default()
                        .push(idx);
                }
            }
        }
        let mut first_forward_def_by_use_idx: Vec<Option<usize>> = vec![None; body_blocks.len()];
        for (def_idx, block) in body_blocks.iter().enumerate() {
            let Some(names) = defuse.defs_by_block.get(&block.name) else {
                continue;
            };
            for name in names {
                let Some(use_indices) = use_indices_by_name.get(name.as_str()) else {
                    continue;
                };
                for &use_idx in use_indices {
                    if def_idx > use_idx && first_forward_def_by_use_idx[use_idx].is_none() {
                        first_forward_def_by_use_idx[use_idx] = Some(def_idx);
                    }
                }
            }
        }
        let mut moved = false;
        if let Some((idx, def_idx)) = first_forward_def_by_use_idx
            .iter()
            .enumerate()
            .skip(1)
            .filter_map(|(idx, def_idx)| def_idx.map(|def_idx| (idx, def_idx)))
            .next()
        {
            let block = body_blocks.remove(def_idx);
            body_blocks.insert(idx, block);
            moves += 1;
            if moves > max_moves {
                return Err(format!(
                    "native emitter: forward local block reorder budget exceeded after {moves} moves"
                ));
            }
            moved = true;
        }
        if !moved {
            break;
        }
    }
    Ok(())
}

struct ReorderDefUse {
    defs_by_block: HashMap<String, Vec<String>>,
    uses_by_block: HashMap<String, HashSet<String>>,
}

impl ReorderDefUse {
    fn from_blocks(body_blocks: &[BodyBlock]) -> Result<Self, String> {
        let tir = crate::native::tir::build_from_blocks(body_blocks)?;
        let mut defs_by_block = HashMap::default();
        let mut uses_by_block = HashMap::default();
        for block in &tir.blocks {
            let mut defs = Vec::new();
            let mut uses = HashSet::default();
            for inst in &block.insts {
                if let Some(result) = &inst.result {
                    let scalar_ptr_phi =
                        inst.opcode == "phi" && matches!(inst.result_ty, Some(LlType::Ptr(_)));
                    if !scalar_ptr_phi {
                        defs.push(result.clone());
                    }
                }
                if inst.opcode != "phi" {
                    inst.visit_uses(|name| {
                        uses.insert(name.to_string());
                    });
                }
            }
            terminator_local_uses(&block.terminator, &mut uses);
            defs_by_block.insert(block.label.clone(), defs);
            uses_by_block.insert(block.label.clone(), uses);
        }
        Ok(Self {
            defs_by_block,
            uses_by_block,
        })
    }
}

fn terminator_local_uses(term: &crate::native::tir::TirTerminator, uses: &mut HashSet<String>) {
    use crate::native::tir::TirTerminator;
    let operand = match term {
        TirTerminator::BrCond { cond, .. } => Some(cond.as_str()),
        TirTerminator::Switch { selector, .. } => Some(selector.as_str()),
        TirTerminator::Ret(Some(value)) => Some(value.as_str()),
        TirTerminator::Br(_) | TirTerminator::Ret(None) | TirTerminator::Unreachable => None,
    };
    if let Some(operand) = operand {
        let mut names = Vec::new();
        crate::native::tir::collect_value_names(operand, &mut names);
        uses.extend(names);
    }
}

fn vector_backed_workgroup_raw_pointee(pointee: &LlType) -> bool {
    match pointee {
        LlType::Vector(_, _) => true,
        LlType::Array(elem, _) => matches!(elem.as_ref(), LlType::Vector(_, _)),
        _ => false,
    }
}

fn emitted_block_successors(block: &Block) -> Vec<Word> {
    let Some(terminator) = block.instructions.last() else {
        return Vec::new();
    };
    match terminator.class.opcode {
        Op::Branch => terminator
            .operands
            .first()
            .and_then(|operand| match operand {
                Operand::IdRef(target) => Some(vec![*target]),
                _ => None,
            })
            .unwrap_or_default(),
        Op::BranchConditional => terminator
            .operands
            .iter()
            .skip(1)
            .filter_map(|operand| match operand {
                Operand::IdRef(target) => Some(*target),
                _ => None,
            })
            .collect(),
        Op::Switch => terminator
            .operands
            .iter()
            .enumerate()
            .filter_map(|(index, operand)| {
                (index == 1 || index >= 3 && index % 2 == 1)
                    .then_some(match operand {
                        Operand::IdRef(target) => Some(*target),
                        _ => None,
                    })
                    .flatten()
            })
            .collect(),
        _ => Vec::new(),
    }
}

fn redirect_emitted_terminator_target(block: &mut Block, from: Word, to: Word) {
    let Some(terminator) = block.instructions.last_mut() else {
        return;
    };
    let opcode = terminator.class.opcode;
    let operand_count = terminator.operands.len();
    let mut rewrite = |index: usize| {
        if terminator.operands.get(index) == Some(&Operand::IdRef(from)) {
            terminator.operands[index] = Operand::IdRef(to);
        }
    };
    match opcode {
        Op::Branch => rewrite(0),
        Op::BranchConditional => {
            rewrite(1);
            rewrite(2);
        }
        Op::Switch => {
            rewrite(1);
            for index in (3..operand_count).step_by(2) {
                rewrite(index);
            }
        }
        _ => {}
    }
}

fn typed_ssa_is_closed(
    blocks: &[crate::native::cfg::BodyBlock],
    params: &[(String, LlType)],
) -> bool {
    let mut defined = params
        .iter()
        .map(|(name, _)| name.clone())
        .collect::<HashSet<_>>();
    let mut definition_sites = HashMap::<String, (usize, usize)>::default();
    for (block_index, block) in blocks.iter().enumerate() {
        let Some(carrier) = block.typed.as_ref() else {
            return false;
        };
        for (instruction_index, instruction) in carrier.insts.iter().enumerate() {
            if let Some(result) = &instruction.result {
                defined.insert(result.clone());
                definition_sites.insert(result.clone(), (block_index, instruction_index));
            }
        }
    }
    let block_indices = blocks
        .iter()
        .enumerate()
        .map(|(index, block)| (block.name.as_str(), index))
        .collect::<HashMap<_, _>>();
    let mut predecessors = vec![Vec::new(); blocks.len()];
    for (index, block) in blocks.iter().enumerate() {
        let carrier = block.typed.as_ref().expect("typed blocks checked above");
        for successor in carrier.terminator.successors() {
            if let Some(target) = block_indices.get(successor) {
                predecessors[*target].push(index);
            }
        }
    }
    let all_blocks = (0..blocks.len()).collect::<HashSet<_>>();
    let mut dominators = vec![all_blocks; blocks.len()];
    if !dominators.is_empty() {
        dominators[0] = crate::fxhash::set_from([0]);
    }
    loop {
        let mut changed = false;
        for block in 1..blocks.len() {
            if predecessors[block].is_empty() {
                continue;
            }
            let mut next = dominators[predecessors[block][0]].clone();
            for predecessor in predecessors[block].iter().skip(1) {
                next.retain(|candidate| dominators[*predecessor].contains(candidate));
            }
            next.insert(block);
            if next != dominators[block] {
                dominators[block] = next;
                changed = true;
            }
        }
        if !changed {
            break;
        }
    }
    let dominates_use = |name: &str, block: usize, instruction: usize| {
        if params.iter().any(|(param, _)| param == name) {
            return true;
        }
        definition_sites
            .get(name)
            .is_some_and(|&(owner, position)| {
                if owner == block {
                    position < instruction
                } else {
                    dominators[block].contains(&owner)
                }
            })
    };
    blocks.iter().enumerate().all(|(block_index, block)| {
        let carrier = block.typed.as_ref().expect("typed blocks checked above");
        let instructions_closed =
            carrier
                .insts
                .iter()
                .enumerate()
                .all(|(instruction_index, instruction)| {
                    if let Some((_, incoming)) = instruction.phi_incoming() {
                        return incoming.iter().all(|(value, predecessor)| {
                            let LlValue::Local(name) = value else {
                                return true;
                            };
                            let Some(&predecessor) = block_indices.get(predecessor.as_str()) else {
                                return false;
                            };
                            definition_sites.get(name).is_some_and(|&(owner, _)| {
                                owner == predecessor || dominators[predecessor].contains(&owner)
                            }) || params.iter().any(|(param, _)| param == name)
                        });
                    }
                    let mut closed = true;
                    instruction.visit_uses(|name| {
                        closed &= defined.contains(name)
                            && dominates_use(name, block_index, instruction_index)
                    });
                    closed
                });
        let terminator_position = carrier.insts.len();
        let terminator_closed = match &carrier.terminator {
            crate::native::tir::TirTerminator::Br(_)
            | crate::native::tir::TirTerminator::Ret(None)
            | crate::native::tir::TirTerminator::Unreachable => true,
            crate::native::tir::TirTerminator::BrCond { cond, .. } => {
                defined.contains(cond) && dominates_use(cond, block_index, terminator_position)
            }
            crate::native::tir::TirTerminator::Switch { selector, .. } => {
                defined.contains(selector)
                    && dominates_use(selector, block_index, terminator_position)
            }
            crate::native::tir::TirTerminator::Ret(Some(value)) => {
                defined.contains(value) && dominates_use(value, block_index, terminator_position)
            }
        };
        instructions_closed && terminator_closed
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn block(name: &str, lines: &[&str]) -> BodyBlock {
        let lines: Vec<String> = lines.iter().map(|line| line.to_string()).collect();
        let typed = crate::native::tir::lower_block_carrier(name, &lines, &HashMap::default());
        BodyBlock {
            name: name.to_string(),
            role: crate::native::cfg::BlockRole::Normal,
            typed: typed.map(Into::into),
        }
    }

    fn reorder(blocks: &mut Vec<BodyBlock>) -> Result<(), String> {
        let defuse = ReorderDefUse::from_blocks(blocks)?;
        reorder_forward_local_def_blocks(blocks, &defuse)
    }

    #[test]
    fn bda_insertvalue_keeps_stepped_address_in_payload_and_map() {
        let ll = r#"
%struct.T = type { ptr addrspace(1), ptr addrspace(1) }
@shared = internal addrspace(3) global i32 undef, align 4
define void @k(ptr addrspace(2) %arg, ptr addrspace(1) %out, i32 %i) {
  %p = load ptr addrspace(1), ptr addrspace(2) %arg, align 8
  %q0 = getelementptr i8, ptr addrspace(1) %p, i64 16
  %s = insertvalue { ptr addrspace(1), i32 } undef, ptr addrspace(1) %q0, 0
  %sn = insertvalue { ptr addrspace(1), i32 } undef, ptr addrspace(1) null, 0
  %su = insertvalue { ptr addrspace(1), i32 } undef, ptr addrspace(1) undef, 0
  %sg = insertvalue { ptr addrspace(3), i32 } undef, ptr addrspace(3) @shared, 0
  %q = extractvalue { ptr addrspace(1), i32 } %s, 0
  %v = load float, ptr addrspace(1) %q, align 4
  store float %v, ptr addrspace(1) %out, align 4
  ret void
}
"#;
        let mut ir = LlModule::parse(ll).unwrap();
        let module = Rc::make_mut(&mut ir);
        let f = &module.functions[0];
        for (name, ty) in &f.params {
            if matches!(ty, LlType::Ptr(_)) {
                module.raw_buffer_params.insert((f.name.clone(), name.clone()));
            }
        }
        let e = Emitter::new(ir)
            .with_bda_device_pointers()
            .emit_inner()
            .map_err(|failure| failure.error)
            .unwrap();
        let pointer = e.values["%q0"].0;
        let base = e.raw_offsets["%q0"].device_addr_base.unwrap();
        let late_addr = *e.bda_pointer_addresses.get(&pointer).unwrap();
        assert_ne!(late_addr, base);
        assert!(e.module.all_inst_iter().any(|i| {
            i.result_id == Some(late_addr) && i.class.opcode == Op::IAdd
        }));
        let s_id = e.values["%s"].0;
        let insert = e.module.all_inst_iter()
            .find(|i| i.result_id == Some(s_id) && i.class.opcode == Op::CompositeInsert)
            .unwrap();
        let address = e.bda_aggregate_addresses["%s"][&vec![0]];
        assert_eq!(insert.operands[0], Operand::IdRef(address));
        assert!(e.module.all_inst_iter().any(|i| {
            i.result_id == Some(address) && i.class.opcode == Op::IAdd
        }));
    }

    #[test]
    fn bda_insertvalue_refuses_unknown_device_pointer_and_converts_selected_psb() {
        let bad = r#"
%struct.T = type { ptr addrspace(1), ptr addrspace(1) }
define void @k(ptr addrspace(2) %arg, ptr addrspace(1) %out, i32 %i) {
  %p = load ptr addrspace(1), ptr addrspace(2) %arg, align 8
  %s = insertvalue { ptr addrspace(1), i32 } undef, ptr addrspace(1) getelementptr (i8, ptr addrspace(1) null, i64 16), 0
  store i32 %i, ptr addrspace(1) %out, align 4
  ret void
}
"#;
        let mut ir = LlModule::parse(bad).unwrap();
        let module = Rc::make_mut(&mut ir);
        for (name, ty) in &module.functions[0].params {
            if matches!(ty, LlType::Ptr(_)) {
                module.raw_buffer_params.insert((module.functions[0].name.clone(), name.clone()));
            }
        }
        assert!(Emitter::new(ir).with_bda_device_pointers().emit_inner().is_err());

        let selected = r#"
%struct.T = type { ptr addrspace(1), ptr addrspace(1) }
define void @k(ptr addrspace(2) %arg, ptr addrspace(1) %out, i32 %i) {
  %p = load ptr addrspace(1), ptr addrspace(2) %arg, align 8
  %qa = getelementptr %struct.T, ptr addrspace(2) %arg, i64 0, i32 1
  %q = load ptr addrspace(1), ptr addrspace(2) %qa, align 8
  %p1 = getelementptr float, ptr addrspace(1) %p, i64 4
  %q1 = getelementptr float, ptr addrspace(1) %q, i64 8
  %c = icmp ugt i32 %i, 1
  %sel = select i1 %c, ptr addrspace(1) %p1, ptr addrspace(1) %q1
  %s = insertvalue { ptr addrspace(1), i32 } undef, ptr addrspace(1) %sel, 0
  %r = extractvalue { ptr addrspace(1), i32 } %s, 0
  %v = load float, ptr addrspace(1) %r, align 4
  store float %v, ptr addrspace(1) %out, align 4
  ret void
}
"#;
        let mut ir = LlModule::parse(selected).unwrap();
        let module = Rc::make_mut(&mut ir);
        for (name, ty) in &module.functions[0].params {
            if matches!(ty, LlType::Ptr(_)) {
                module.raw_buffer_params.insert((module.functions[0].name.clone(), name.clone()));
            }
        }
        let e = Emitter::new(ir)
            .with_bda_device_pointers()
            .emit_inner()
            .map_err(|failure| failure.error)
            .unwrap();
        let address = e.bda_aggregate_addresses["%s"][&vec![0]];
        assert!(e.module.all_inst_iter().any(|i| {
            i.result_id == Some(address) && i.class.opcode == Op::ConvertPtrToU
        }));
    }

    #[test]
    fn bda_forward_addresses_cross_grounded_pointer_state_cycles() {
        let lines = [
            "%slot = phi ptr addrspace(1) [ undef, %pre ], [ %next, %continue ]",
            "%next = phi ptr addrspace(1) [ %slot, %case0 ], [ %root, %case1 ]",
            "%child = load ptr addrspace(1), ptr addrspace(1) %slot, align 8",
            "%orphan = phi ptr addrspace(1) [ %orphan.next, %a ]",
            "%orphan.next = phi ptr addrspace(1) [ %orphan, %b ]",
            "ret void",
        ]
        .into_iter()
        .map(str::to_string)
        .collect::<Vec<_>>();
        let tir = crate::native::tir::build(&lines, "%entry", &HashMap::default()).expect("tir");
        let addresses = bda_forward_address_values(
            &tir,
            &crate::fxhash::set_from(["%root".to_string()]),
            &HashSet::default(),
        );

        for expected in ["%root", "%slot", "%next", "%child"] {
            assert!(
                addresses.contains(expected),
                "missing {expected}: {addresses:?}"
            );
        }
        assert!(!addresses.contains("%orphan"), "{addresses:?}");
        assert!(!addresses.contains("%orphan.next"), "{addresses:?}");
    }

    #[test]
    fn structured_plan_ssa_closure_rejects_renamed_use_without_definition() {
        let complete = vec![block(
            "%entry",
            &[
                "%source = add i32 %arg, 1",
                "%use = add i32 %source, 2",
                "ret void",
            ],
        )];
        assert!(typed_ssa_is_closed(
            &complete,
            &[("%arg".to_string(), LlType::Int(32))]
        ));

        let incomplete = vec![block(
            "%entry",
            &["%use = add i32 %renamed_missing, 2", "ret void"],
        )];
        assert!(!typed_ssa_is_closed(&incomplete, &[]));
    }

    #[test]
    fn forward_local_reorder_moves_def_before_later_use() {
        let mut blocks = vec![
            block("%entry", &["br label %use"]),
            block("%use", &["%use.value = fadd float %later, 1.0", "ret void"]),
            block("%def", &["%later = fadd float 1.0, 2.0", "ret void"]),
        ];

        reorder(&mut blocks).unwrap();

        let names = blocks
            .iter()
            .map(|block| block.name.as_str())
            .collect::<Vec<_>>();
        assert_eq!(names, ["%entry", "%def", "%use"]);
    }

    #[test]
    fn forward_local_reorder_reports_cycles_instead_of_looping() {
        let mut blocks = vec![
            block("%entry", &["br label %a"]),
            block("%a", &["%a.value = fadd float %b.value, 1.0", "ret void"]),
            block("%b", &["%b.value = fadd float %a.value, 1.0", "ret void"]),
        ];

        let error = reorder(&mut blocks).unwrap_err();

        assert!(error.contains("cyclic forward local block dependencies"));
    }

    #[test]
    fn reorder_defuse_ignores_definition_lhs_and_phi_incoming_values() {
        let blocks = vec![block(
            "%body",
            &[
                "%lhs = fadd float %rhs, 1.0",
                "%phi = phi i32 [ %from.a, %a ], [ %from.b, %b ]",
                "br i1 %cond, label %then, label %else",
            ],
        )];

        let defuse = ReorderDefUse::from_blocks(&blocks).unwrap();
        let uses = &defuse.uses_by_block["%body"];

        assert!(uses.contains("%rhs"));
        assert!(uses.contains("%cond"));
        assert!(!uses.contains("%lhs"));
        assert!(!uses.contains("%phi"));
        assert!(!uses.contains("%from.a"));
        assert!(!uses.contains("%then"));
    }

    #[test]
    fn deferred_inline_parameter_substitution_rewrites_uses_not_definitions() {
        let mut blocks = vec![Block {
            label: Some(Emitter::inst(Op::Label, None, Some(1), vec![])),
            instructions: vec![
                Emitter::inst(Op::CopyObject, Some(2), Some(20), vec![Operand::IdRef(10)]),
                Emitter::inst(
                    Op::IAdd,
                    Some(2),
                    Some(21),
                    vec![Operand::IdRef(10), Operand::IdRef(20)],
                ),
            ],
        }];

        apply_inline_parameter_substitutions(
            &mut blocks,
            &crate::fxhash::map_from([(10, 8), (8, 7)]),
        )
        .unwrap();

        assert_eq!(blocks[0].instructions[0].result_id, Some(20));
        assert_eq!(blocks[0].instructions[0].operands, vec![Operand::IdRef(7)]);
        assert_eq!(
            blocks[0].instructions[1].operands,
            vec![Operand::IdRef(7), Operand::IdRef(20)]
        );
    }

    #[test]
    fn local_pointer_table_transaction_omits_only_dead_rooted_projections() {
        let mut blocks = vec![Block {
            label: Some(Emitter::inst(Op::Label, None, Some(1), vec![])),
            instructions: vec![
                Emitter::inst(
                    Op::Variable,
                    Some(2),
                    Some(10),
                    vec![Operand::StorageClass(StorageClass::Function)],
                ),
                Emitter::inst(
                    Op::InBoundsAccessChain,
                    Some(3),
                    Some(20),
                    vec![Operand::IdRef(10), Operand::IdRef(4)],
                ),
                Emitter::inst(
                    Op::InBoundsAccessChain,
                    Some(3),
                    Some(21),
                    vec![Operand::IdRef(20), Operand::IdRef(4)],
                ),
                Emitter::inst(
                    Op::AccessChain,
                    Some(3),
                    Some(22),
                    vec![Operand::IdRef(10), Operand::IdRef(4)],
                ),
                Emitter::inst(Op::Load, Some(5), Some(23), vec![Operand::IdRef(22)]),
            ],
        }];
        let mut debug_names = vec![Emitter::inst(
            Op::Name,
            None,
            None,
            vec![Operand::IdRef(20), Operand::LiteralString("dead".into())],
        )];
        let mut annotations = vec![Emitter::inst(
            Op::Decorate,
            None,
            None,
            vec![
                Operand::IdRef(21),
                Operand::Decoration(spirv::Decoration::Alignment),
                Operand::LiteralBit32(4),
            ],
        )];

        retire_dead_local_pointer_table_projections(
            &mut blocks,
            &crate::fxhash::set_from([10]),
            &HashSet::default(),
            &mut debug_names,
            &mut annotations,
        );

        let results = blocks[0]
            .instructions
            .iter()
            .filter_map(|instruction| instruction.result_id)
            .collect::<HashSet<_>>();
        assert!(!results.contains(&20));
        assert!(!results.contains(&21));
        assert!(results.contains(&22));
        assert!(results.contains(&23));
        assert!(debug_names.is_empty());
        assert!(annotations.is_empty());
    }
}

/// Stands for `Emitter::at_definition[name]` until the function body is complete.
fn definition_marker(name: &str) -> Instruction {
    Instruction::new(Op::Nop, None, None, vec![Operand::LiteralString(name.to_string())])
}

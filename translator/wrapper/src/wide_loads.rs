use metal2vulkan::fxhash::{HashMap, HashSet};
use rspirv::dr::{Instruction, Module, Operand};
use rspirv::spirv::{Decoration, MemoryAccess, Op, StorageClass};
use std::collections::BTreeMap;

fn id(o: &Operand) -> Option<u32> { if let Operand::IdRef(v) = o { Some(*v) } else { None } }

pub fn hints(m: &Module, defs: &HashMap<u32, Instruction>, sb_types: &HashMap<u32, u32>, value_types: &HashMap<u32, u32>) -> HashMap<u32, u32> {
    let is_u32 = |t: u32| defs.get(&t).is_some_and(|d| d.class.opcode == Op::TypeInt && d.operands.first() == Some(&Operand::LiteralBit32(32)));
    m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter()).filter_map(|i| {
        if i.class.opcode != Op::Load { return None; }
        let pointee = i.operands.first().and_then(id).and_then(|p| value_types.get(&p)).and_then(|t| sb_types.get(t))?;
        match i.operands.as_slice() {
            [_, Operand::MemoryAccess(f), Operand::LiteralBit32(a)] if *f == MemoryAccess::ALIGNED && *a >= 8 && a.is_power_of_two()
                && is_u32(*pointee) && i.result_type == Some(*pointee) => Some((i.result_id?, *a)),
            _ => None,
        }
    }).collect()
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
enum Leaf { Value(u32), Convert(u32, u32) }

#[derive(Default, Debug)]
struct Affine { k: u32, terms: BTreeMap<Leaf, u32> }

pub(crate) struct Defs<'a> { pub local: &'a HashMap<u32, Instruction>, pub consts: &'a HashMap<u32, (u32, u32)>, pub uint: u32 }

impl Defs<'_> {
    fn constant(&self, v: u32) -> Option<u32> { self.consts.get(&v).map(|c| c.1) }
    fn affine(&self, v: u32, scale: u32, out: &mut Affine, budget: &mut u32) -> bool {
        if *budget == 0 { return false; }
        *budget -= 1;
        if let Some(&(ty, k)) = self.consts.get(&v) {
            if ty != self.uint { return false; }
            out.k = out.k.wrapping_add(k.wrapping_mul(scale));
            return true;
        }
        let mut leaf = |l: Leaf| { let c = out.terms.entry(l).or_insert(0); *c = c.wrapping_add(scale); true };
        let Some(d) = self.local.get(&v) else { return leaf(Leaf::Value(v)) };
        if d.result_type != Some(self.uint) { return false; }
        let ops: Vec<u32> = d.operands.iter().filter_map(id).collect();
        match (d.class.opcode, ops.as_slice()) {
            (Op::IAdd, [a, b]) => self.affine(*a, scale, out, budget) && self.affine(*b, scale, out, budget),
            (Op::ISub, [a, b]) => self.affine(*a, scale, out, budget) && self.affine(*b, scale.wrapping_neg(), out, budget),
            (Op::IMul, [a, b]) => match (self.constant(*a), self.constant(*b)) {
                (Some(c), _) => self.affine(*b, scale.wrapping_mul(c), out, budget),
                (_, Some(c)) => self.affine(*a, scale.wrapping_mul(c), out, budget),
                _ => leaf(Leaf::Value(v)),
            },
            (Op::ShiftLeftLogical, [a, b]) => match self.constant(*b) {
                Some(c) if c < 32 => self.affine(*a, scale.wrapping_mul(1u32 << c), out, budget),
                _ => leaf(Leaf::Value(v)),
            },
            (Op::UConvert | Op::SConvert | Op::Bitcast, [x]) => leaf(Leaf::Convert(d.class.opcode as u32, *x)),
            _ => leaf(Leaf::Value(v)),
        }
    }
    fn affine_of(&self, v: u32) -> Option<Affine> {
        let (mut a, mut budget) = (Affine::default(), 256);
        if !self.affine(v, 1, &mut a, &mut budget) { return None; }
        a.terms.retain(|_, c| *c != 0);
        Some(a)
    }
    fn is_aligned_4(&self, v: u32) -> bool {
        let Some(a) = self.affine_of(v) else { return false };
        (a.k & 3) == 0 && a.terms.values().all(|&c| (c & 3) == 0)
    }
    fn differ_by(&self, lo: u32, hi: u32, delta: u32) -> bool {
        let (Some(a), Some(b)) = (self.affine_of(lo), self.affine_of(hi)) else { return false };
        if a.terms != b.terms { return false; }
        // Require strictly non-wrapping constant step from lo to hi.
        if a.k.checked_add(delta) != Some(b.k) { return false; }
        // Prove zero runtime u32 wraparound across [lo .. lo + delta]:
        // - Constant offsets: checked_add above already guarantees no wrap.
        // - Dynamic offsets: every dynamic term is a multiple of g = 2^min_tz (1 <= min_tz < 32),
        //   so (sum c_i * leaf_i) mod 2^32 <= 2^32 - g. Requiring (a.k & (g - 1)) + delta < g
        //   makes lo + delta < 2^32 hold for all 32-bit inputs.
        if !a.terms.is_empty() {
            let min_tz = a.terms.values().map(|c| c.trailing_zeros()).min().unwrap_or(32);
            if !(1..32).contains(&min_tz) { return false; }
            let g = 1u64 << min_tz;
            if ((a.k as u64) & (g - 1)) + (delta as u64) >= g { return false; }
        }
        true
    }
    /// `hi` is `lo + delta` in 32 bits, whatever the carry.
    pub(crate) fn steps_by(&self, lo: u32, hi: u32, delta: u32) -> bool {
        matches!((self.affine_of(lo), self.affine_of(hi)), (Some(a), Some(b)) if a.terms == b.terms && a.k.wrapping_add(delta) == b.k)
    }
    pub(crate) fn word_ptr(&self, p: u32) -> Option<(u32, u32, u32)> {
        let d = self.local.get(&p)?;
        if !matches!(d.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) { return None; }
        match d.operands.iter().map(id).collect::<Option<Vec<_>>>()?.as_slice() {
            [root, member, w] if self.constant(*member) == Some(0) => Some((*root, *member, *w)),
            _ => None,
        }
    }
}

pub(crate) fn is_pure(op: Op) -> bool {
    matches!(op, Op::IAdd | Op::ISub | Op::IMul | Op::UDiv | Op::SDiv | Op::UMod | Op::SMod | Op::SRem | Op::SNegate | Op::Not
        | Op::ShiftLeftLogical | Op::ShiftRightLogical | Op::ShiftRightArithmetic | Op::BitwiseAnd | Op::BitwiseOr | Op::BitwiseXor
        | Op::UConvert | Op::SConvert | Op::FConvert | Op::ConvertUToF | Op::ConvertSToF | Op::ConvertFToU | Op::ConvertFToS | Op::Bitcast
        | Op::ConvertPtrToU | Op::ConvertUToPtr | Op::CompositeExtract | Op::CompositeConstruct | Op::CompositeInsert | Op::VectorShuffle
        | Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::Load | Op::Select | Op::CopyObject
        | Op::IEqual | Op::INotEqual | Op::ULessThan | Op::ULessThanEqual | Op::UGreaterThan | Op::UGreaterThanEqual
        | Op::SLessThan | Op::SLessThanEqual | Op::SGreaterThan | Op::SGreaterThanEqual | Op::LogicalAnd | Op::LogicalOr | Op::LogicalNot
        | Op::FAdd | Op::FSub | Op::FMul | Op::FDiv | Op::FNegate)
}

#[derive(Clone, Copy)]
pub(crate) enum Route { Byte(u32), ByteViaWord(u32), Word }

pub(crate) fn find_or_push(types: &mut Vec<Instruction>, op: Op, operands: Vec<Operand>, fresh: &mut impl FnMut() -> u32) -> u32 {
    if let Some(n) = types.iter().find(|t| t.class.opcode == op && t.operands == operands).and_then(|t| t.result_id) { return n; }
    let n = fresh();
    types.push(Instruction::new(op, None, Some(n), operands));
    n
}

pub(crate) fn div4_base(d: &Defs<'_>, x: u32) -> Option<u32> {
    let u = d.local.get(&x)?;
    if u.result_type != Some(d.uint) { return None; }
    match (u.class.opcode, u.operands.as_slice()) {
        (Op::UDiv, [Operand::IdRef(b), Operand::IdRef(c)]) if d.constant(*c) == Some(4) => Some(*b),
        (Op::ShiftRightLogical, [Operand::IdRef(b), Operand::IdRef(c)]) if d.constant(*c) == Some(2) => Some(*b),
        _ => None,
    }
}

fn plain_load_access(inst: &Instruction) -> bool {
    match inst.operands.as_slice() {
        [_] => true,
        [_, Operand::MemoryAccess(f), Operand::LiteralBit32(_)] if *f == MemoryAccess::ALIGNED => true,
        _ => false,
    }
}

fn plain_store_align(inst: &Instruction) -> Option<u32> {
    match inst.operands.as_slice() {
        [_, _] => Some(4),
        [_, _, Operand::MemoryAccess(f), Operand::LiteralBit32(a)]
            if *f == MemoryAccess::ALIGNED && a.is_power_of_two() && *a >= 4 => Some(*a),
        _ => None,
    }
}

pub(crate) fn nonwritable_member0_blocks(m: &Module) -> HashSet<u32> {
    m.annotations.iter().filter_map(|a| {
        if a.class.opcode == Op::MemberDecorate {
            match a.operands.as_slice() {
                [Operand::IdRef(b), Operand::LiteralBit32(0), Operand::Decoration(Decoration::NonWritable)] => Some(*b),
                _ => None,
            }
        } else { None }
    }).collect()
}

fn ensure_vec_types(m: &mut Module, uint: u32, lanes: u32, fresh: &mut impl FnMut() -> u32) -> (u32, u32) {
    let v = find_or_push(&mut m.types_global_values, Op::TypeVector, vec![Operand::IdRef(uint), Operand::LiteralBit32(lanes)], fresh);
    let pv = find_or_push(&mut m.types_global_values, Op::TypePointer,
        vec![Operand::StorageClass(StorageClass::PhysicalStorageBuffer), Operand::IdRef(v)], fresh);
    (v, pv)
}

pub(crate) fn ensure_nw_wrapper(m: &mut Module, v_ty: u32, fresh: &mut impl FnMut() -> u32) -> u32 {
    let block = fresh();
    let pblock = fresh();
    m.types_global_values.push(Instruction::new(Op::TypeStruct, None, Some(block), vec![Operand::IdRef(v_ty)]));
    m.types_global_values.push(Instruction::new(Op::TypePointer, None, Some(pblock),
        vec![Operand::StorageClass(StorageClass::PhysicalStorageBuffer), Operand::IdRef(block)]));
    m.annotations.extend([
        Instruction::new(Op::Decorate, None, None, vec![Operand::IdRef(block), Operand::Decoration(Decoration::Block)]),
        Instruction::new(Op::MemberDecorate, None, None, vec![Operand::IdRef(block), Operand::LiteralBit32(0), Operand::Decoration(Decoration::Offset), Operand::LiteralBit32(0)]),
        Instruction::new(Op::MemberDecorate, None, None, vec![Operand::IdRef(block), Operand::LiteralBit32(0), Operand::Decoration(Decoration::NonWritable)]),
    ]);
    pblock
}

pub(crate) fn emit_wide_address(
    out: &mut Vec<Instruction>,
    route: Route,
    root: u32,
    member: u32,
    p0: u32,
    p0_ty: Option<u32>,
    ulong: u32,
    fresh: &mut impl FnMut() -> u32,
) -> u32 {
    match route {
        Route::Byte(b0) => {
            let (p, u, o, a) = (fresh(), fresh(), fresh(), fresh());
            out.push(Instruction::new(Op::InBoundsAccessChain, p0_ty, Some(p), vec![Operand::IdRef(root), Operand::IdRef(member), Operand::IdRef(member)]));
            out.push(Instruction::new(Op::ConvertPtrToU, Some(ulong), Some(u), vec![Operand::IdRef(p)]));
            out.push(Instruction::new(Op::UConvert, Some(ulong), Some(o), vec![Operand::IdRef(b0)]));
            out.push(Instruction::new(Op::IAdd, Some(ulong), Some(a), vec![Operand::IdRef(u), Operand::IdRef(o)]));
            a
        }
        Route::Word | Route::ByteViaWord(_) => {
            let u = fresh();
            out.push(Instruction::new(Op::ConvertPtrToU, Some(ulong), Some(u), vec![Operand::IdRef(p0)]));
            u
        }
    }
}

pub fn fuse(m: &mut Module, next: &mut u32, uint: u32, ulong: u32, hints: &HashMap<u32, u32>) -> usize {
    let mut fresh = || { let n = *next; *next += 1; n };
    let defs: HashMap<u32, Instruction> = m.types_global_values.iter()
        .filter_map(|i| Some((i.result_id?, i.clone()))).collect();
    let array_strides: HashMap<u32, u32> = m.annotations.iter().filter_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(n), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(s)] => Some((*n, *s)),
        _ => None,
    }).collect();
    let nw_blocks = nonwritable_member0_blocks(m);
    let consts: HashMap<u32, (u32, u32)> = m.types_global_values.iter().filter(|i| i.class.opcode == Op::Constant)
        .filter_map(|i| match i.operands.as_slice() { [Operand::LiteralBit32(k)] => Some((i.result_id?, (i.result_type?, *k))), _ => None }).collect();
    let mut vec2_types: Option<(u32, u32)> = None;
    let mut vec4_types: Option<(u32, u32)> = None;
    let mut nw_vec2_ptr: Option<u32> = None;
    let mut nw_vec4_ptr: Option<u32> = None;
    let mut fused = 0;
    for fi in 0..m.functions.len() {
        let local: HashMap<u32, Instruction> = m.functions[fi].blocks.iter().flat_map(|b| b.instructions.iter())
            .filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let param_types: HashMap<u32, u32> = m.functions[fi].parameters.iter()
            .filter_map(|p| Some((p.result_id?, p.result_type?))).collect();
        let root_psb_u32_stride4 = |root: u32| -> Option<bool> {
            let ptr_ty = local.get(&root).and_then(|i| i.result_type)
                .or_else(|| param_types.get(&root).copied())
                .or_else(|| defs.get(&root).and_then(|i| i.result_type))?;
            let ptr_def = defs.get(&ptr_ty).filter(|p| {
                p.class.opcode == Op::TypePointer
                    && p.operands.first() == Some(&Operand::StorageClass(StorageClass::PhysicalStorageBuffer))
            })?;
            let block_ty = ptr_def.operands.get(1).and_then(id)?;
            let block_def = defs.get(&block_ty).filter(|s| s.class.opcode == Op::TypeStruct)?;
            let arr_ty = block_def.operands.first().and_then(id)?;
            let arr_def = defs.get(&arr_ty).filter(|a| matches!(a.class.opcode, Op::TypeArray | Op::TypeRuntimeArray))?;
            if arr_def.operands.first().and_then(id) == Some(uint) && array_strides.get(&arr_ty) == Some(&4) {
                Some(nw_blocks.contains(&block_ty))
            } else {
                None
            }
        };
        let d = Defs { local: &local, consts: &consts, uint };
        for bi in 0..m.functions[fi].blocks.len() {
            let body = &m.functions[fi].blocks[bi].instructions;
            // (run indices [2 or 4], route, root, member, p0, is_nonwritable)
            let mut plan: Vec<(Vec<usize>, Route, u32, u32, u32, bool)> = Vec::new();
            let mut taken = HashSet::default();
            for (i, w0) in body.iter().enumerate() {
                if taken.contains(&i) || w0.class.opcode != Op::Load || w0.result_type != Some(uint) || !plain_load_access(w0) {
                    continue;
                }
                let Some(p0) = w0.operands.first().and_then(id) else { continue };
                let Some((root, member, x0)) = d.word_ptr(p0) else { continue };
                let Some(is_nw) = root_psb_u32_stride4(root) else { continue };
                let allow_byte_route = w0.result_id.and_then(|r| hints.get(&r).copied()).unwrap_or(0) >= 8;
                let b0_opt = div4_base(&d, x0);
                let mut run = vec![i];
                let mut chosen_route: Option<Route> = None;
                let mut search_from = i + 1;
                while run.len() < 4 {
                    let want_delta = run.len() as u32;
                    let mut found = None;
                    for (j, w_next) in body.iter().enumerate().skip(search_from).take(64) {
                        if !is_pure(w_next.class.opcode) { break; }
                        if w_next.class.opcode != Op::Load || w_next.result_type != Some(uint) || taken.contains(&j) || !plain_load_access(w_next) {
                            continue;
                        }
                        let Some((root_n, _, xn)) = w_next.operands.first().and_then(id).and_then(|p| d.word_ptr(p)) else { continue };
                        if root_n != root { continue; }
                        let route_ok = match chosen_route {
                            None => match (b0_opt, div4_base(&d, xn)) {
                                (Some(b0), Some(bn)) if d.differ_by(b0, bn, 4 * want_delta) => {
                                    if allow_byte_route && d.is_aligned_4(b0) {
                                        Some(Route::Byte(b0))
                                    } else {
                                        Some(Route::ByteViaWord(b0))
                                    }
                                }
                                _ if d.differ_by(x0, xn, want_delta) => Some(Route::Word),
                                _ => None,
                            },
                            Some(Route::Byte(b0)) => div4_base(&d, xn)
                                .filter(|&bn| d.differ_by(b0, bn, 4 * want_delta))
                                .map(|_| Route::Byte(b0)),
                            Some(Route::ByteViaWord(b0)) => div4_base(&d, xn)
                                .filter(|&bn| d.differ_by(b0, bn, 4 * want_delta))
                                .map(|_| Route::ByteViaWord(b0)),
                            Some(Route::Word) => d.differ_by(x0, xn, want_delta).then_some(Route::Word),
                        };
                        if let Some(r) = route_ok {
                            chosen_route = Some(r);
                            found = Some(j);
                            break;
                        }
                    }
                    if let Some(j) = found {
                        run.push(j);
                        search_from = j + 1;
                    } else {
                        break;
                    }
                }
                if run.len() >= 2 {
                    if run.len() == 3 {
                        run.truncate(2);
                    }
                    for &idx in &run { taken.insert(idx); }
                    plan.push((run, chosen_route.unwrap(), root, member, p0, is_nw));
                }
            }
            if plan.is_empty() { continue; }
            let body = std::mem::take(&mut m.functions[fi].blocks[bi].instructions);
            let skip: HashSet<usize> = plan.iter().flat_map(|p| p.0[1..].iter().copied()).collect();
            let mut out = Vec::with_capacity(body.len() + 8 * plan.len());
            for (i, inst) in body.iter().enumerate() {
                if skip.contains(&i) { continue; }
                let Some((run, route, root, member, p0, is_nw)) = plan.iter().find(|p| p.0[0] == i) else {
                    out.push(inst.clone());
                    continue;
                };
                let width = run.len() as u32;
                let (v_ty, pv_ty) = if width == 4 {
                    *vec4_types.get_or_insert_with(|| ensure_vec_types(m, uint, 4, &mut fresh))
                } else {
                    *vec2_types.get_or_insert_with(|| ensure_vec_types(m, uint, 2, &mut fresh))
                };
                let address = emit_wide_address(&mut out, *route, *root, *member, *p0, local[p0].result_type, ulong, &mut fresh);
                let align = inst.result_id.and_then(|r| hints.get(&r).copied()).unwrap_or(4);
                let q = if *is_nw {
                    let pnw = if width == 4 {
                        *nw_vec4_ptr.get_or_insert_with(|| ensure_nw_wrapper(m, v_ty, &mut fresh))
                    } else {
                        *nw_vec2_ptr.get_or_insert_with(|| ensure_nw_wrapper(m, v_ty, &mut fresh))
                    };
                    let (w, q) = (fresh(), fresh());
                    out.push(Instruction::new(Op::ConvertUToPtr, Some(pnw), Some(w), vec![Operand::IdRef(address)]));
                    out.push(Instruction::new(Op::AccessChain, Some(pv_ty), Some(q), vec![Operand::IdRef(w), Operand::IdRef(*member)]));
                    q
                } else {
                    let q = fresh();
                    out.push(Instruction::new(Op::ConvertUToPtr, Some(pv_ty), Some(q), vec![Operand::IdRef(address)]));
                    q
                };
                let v = fresh();
                out.push(Instruction::new(Op::Load, Some(v_ty), Some(v), vec![Operand::IdRef(q), Operand::MemoryAccess(MemoryAccess::ALIGNED), Operand::LiteralBit32(align)]));
                for (lane, &src_idx) in run.iter().enumerate() {
                    out.push(Instruction::new(Op::CompositeExtract, Some(uint), body[src_idx].result_id, vec![Operand::IdRef(v), Operand::LiteralBit32(lane as u32)]));
                }
                fused += 1;
            }
            m.functions[fi].blocks[bi].instructions = out;
        }
    }
    fused
}

pub fn fuse_stores(m: &mut Module, next: &mut u32, uint: u32, ulong: u32) -> usize {
    let mut fresh = || { let n = *next; *next += 1; n };
    let defs: HashMap<u32, Instruction> = m.types_global_values.iter()
        .filter_map(|i| Some((i.result_id?, i.clone()))).collect();
    let array_strides: HashMap<u32, u32> = m.annotations.iter().filter_map(|a| match a.operands.as_slice() {
        [Operand::IdRef(n), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(s)] => Some((*n, *s)),
        _ => None,
    }).collect();
    let consts: HashMap<u32, (u32, u32)> = m.types_global_values.iter().filter(|i| i.class.opcode == Op::Constant)
        .filter_map(|i| match i.operands.as_slice() { [Operand::LiteralBit32(k)] => Some((i.result_id?, (i.result_type?, *k))), _ => None }).collect();
    let mut vec2_types: Option<(u32, u32)> = None;
    let mut vec4_types: Option<(u32, u32)> = None;
    let mut fused = 0;
    for fi in 0..m.functions.len() {
        let local: HashMap<u32, Instruction> = m.functions[fi].blocks.iter().flat_map(|b| b.instructions.iter())
            .filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let param_types: HashMap<u32, u32> = m.functions[fi].parameters.iter()
            .filter_map(|p| Some((p.result_id?, p.result_type?))).collect();
        let value_type_of = |v: u32| -> Option<u32> {
            local.get(&v).and_then(|i| i.result_type)
                .or_else(|| param_types.get(&v).copied())
                .or_else(|| defs.get(&v).and_then(|i| i.result_type))
        };
        let root_psb_u32_stride4 = |root: u32| -> bool {
            let Some(ptr_ty) = value_type_of(root) else { return false };
            let Some(ptr_def) = defs.get(&ptr_ty).filter(|p| {
                p.class.opcode == Op::TypePointer
                    && p.operands.first() == Some(&Operand::StorageClass(StorageClass::PhysicalStorageBuffer))
            }) else { return false };
            let Some(block_ty) = ptr_def.operands.get(1).and_then(id) else { return false };
            let Some(block_def) = defs.get(&block_ty).filter(|s| s.class.opcode == Op::TypeStruct) else { return false };
            let Some(arr_ty) = block_def.operands.first().and_then(id) else { return false };
            let Some(arr_def) = defs.get(&arr_ty).filter(|a| matches!(a.class.opcode, Op::TypeArray | Op::TypeRuntimeArray)) else { return false };
            arr_def.operands.first().and_then(id) == Some(uint) && array_strides.get(&arr_ty) == Some(&4)
        };
        let d = Defs { local: &local, consts: &consts, uint };
        for bi in 0..m.functions[fi].blocks.len() {
            let body = &m.functions[fi].blocks[bi].instructions;
            // (run indices [2 or 4], stored value ids, route, root, member, p0, align)
            let mut plan: Vec<(Vec<usize>, Vec<u32>, Route, u32, u32, u32, u32)> = Vec::new();
            let mut taken = HashSet::default();
            for (i, s0) in body.iter().enumerate() {
                if taken.contains(&i) || s0.class.opcode != Op::Store { continue; }
                let Some(align0) = plain_store_align(s0) else { continue };
                let (Some(p0), Some(v0)) = (s0.operands.first().and_then(id), s0.operands.get(1).and_then(id)) else { continue };
                if value_type_of(v0) != Some(uint) { continue; }
                let Some((root, member, x0)) = d.word_ptr(p0) else { continue };
                if !root_psb_u32_stride4(root) { continue; }
                let b0_opt = div4_base(&d, x0);
                let mut run = vec![i];
                let mut vals = vec![v0];
                let mut chosen_route: Option<Route> = None;
                let mut search_from = i + 1;
                while run.len() < 4 {
                    let want_delta = run.len() as u32;
                    let mut found = None;
                    for (j, s_next) in body.iter().enumerate().skip(search_from).take(64) {
                        if s_next.class.opcode == Op::Store {
                            if taken.contains(&j) { break; }
                            let Some(_) = plain_store_align(s_next) else { break };
                            let (Some(pn), Some(vn)) = (s_next.operands.first().and_then(id), s_next.operands.get(1).and_then(id)) else { break };
                            if value_type_of(vn) != Some(uint) { break; }
                            let Some((root_n, _, xn)) = d.word_ptr(pn) else { break };
                            if root_n != root { break; }
                            let route_ok = match chosen_route {
                                None => match (b0_opt, div4_base(&d, xn)) {
                                    (Some(b0), Some(bn)) if d.differ_by(b0, bn, 4 * want_delta) => Some(Route::ByteViaWord(b0)),
                                    _ if d.differ_by(x0, xn, want_delta) => Some(Route::Word),
                                    _ => None,
                                },
                                Some(Route::ByteViaWord(b0)) | Some(Route::Byte(b0)) => div4_base(&d, xn)
                                    .filter(|&bn| d.differ_by(b0, bn, 4 * want_delta))
                                    .map(|_| Route::ByteViaWord(b0)),
                                Some(Route::Word) => d.differ_by(x0, xn, want_delta).then_some(Route::Word),
                            };
                            if let Some(r) = route_ok {
                                chosen_route = Some(r);
                                found = Some((j, vn));
                            }
                            break;
                        }
                        if !is_pure(s_next.class.opcode) || s_next.class.opcode == Op::Load {
                            break;
                        }
                    }
                    if let Some((j, vn)) = found {
                        run.push(j);
                        vals.push(vn);
                        search_from = j + 1;
                    } else {
                        break;
                    }
                }
                if run.len() >= 2 {
                    if run.len() == 3 {
                        run.truncate(2);
                        vals.truncate(2);
                    }
                    for &idx in &run { taken.insert(idx); }
                    plan.push((run, vals, chosen_route.unwrap(), root, member, p0, align0));
                }
            }
            if plan.is_empty() { continue; }
            let body = std::mem::take(&mut m.functions[fi].blocks[bi].instructions);
            let skip: HashSet<usize> = plan.iter().flat_map(|p| p.0[..p.0.len() - 1].iter().copied()).collect();
            let mut out = Vec::with_capacity(body.len() + 6 * plan.len());
            for (i, inst) in body.iter().enumerate() {
                if skip.contains(&i) { continue; }
                let Some((run, vals, route, root, member, p0, align)) = plan.iter().find(|p| *p.0.last().unwrap() == i) else {
                    out.push(inst.clone());
                    continue;
                };
                let width = run.len() as u32;
                let (v_ty, pv_ty) = if width == 4 {
                    *vec4_types.get_or_insert_with(|| ensure_vec_types(m, uint, 4, &mut fresh))
                } else {
                    *vec2_types.get_or_insert_with(|| ensure_vec_types(m, uint, 2, &mut fresh))
                };
                let address = emit_wide_address(&mut out, *route, *root, *member, *p0, local[p0].result_type, ulong, &mut fresh);
                let (q, packed) = (fresh(), fresh());
                out.push(Instruction::new(Op::ConvertUToPtr, Some(pv_ty), Some(q), vec![Operand::IdRef(address)]));
                out.push(Instruction::new(Op::CompositeConstruct, Some(v_ty), Some(packed), vals.iter().map(|&v| Operand::IdRef(v)).collect()));
                out.push(Instruction::new(Op::Store, None, None, vec![Operand::IdRef(q), Operand::IdRef(packed), Operand::MemoryAccess(MemoryAccess::ALIGNED), Operand::LiteralBit32(*align)]));
                fused += 1;
            }
            m.functions[fi].blocks[bi].instructions = out;
        }
    }
    fused
}

#[cfg(test)]
mod tests {
    use crate::buffer_addresses::lower;
    use rspirv::dr::{Module, Operand};
    use rspirv::spirv::{MemoryAccess, Op};
    use spirv_tools::{assembler::Assembler, val::Validator};
    const PAIR: &str = r#"
OpCapability Shader
OpCapability Int64
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %out %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %out DescriptorSet 0
OpDecorate %out Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%ulong = OpTypeInt 64 0
%v3 = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%two = OpConstant %uint 2
%four = OpConstant %uint 4
%eight = OpConstant %uint 8
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%out = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%g3 = OpLoad %v3 %gid
%g = OpCompositeExtract %uint %g3 0
%h = OpCompositeExtract %uint %g3 1
%gl = OpUConvert %ulong %g
%c0 = OpUConvert %uint %gl
%m0 = OpIMul %uint %c0 %eight
%b0 = OpIAdd %uint %zero %m0
%w0 = OpUDiv %uint %b0 %four
%p0 = OpInBoundsAccessChain %pu %buf %zero %w0
%x0 = OpLoad %uint %p0 Aligned 8
%c1 = OpUConvert %uint %gl
%m1 = OpIMul %uint %c1 %eight
%b1 = OpIAdd %uint %four %m1
%w1 = OpUDiv %uint %b1 %four
%p1 = OpInBoundsAccessChain %pu %buf %zero %w1
%x1 = OpLoad %uint %p1
%s = OpIAdd %uint %x0 %x1
%po = OpAccessChain %pu %out %zero %g
OpStore %po %s
OpReturn
OpFunctionEnd
"#;
    fn source(text: &str) -> Vec<u8> {
        spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(text,Default::default()).unwrap().as_bytes().to_vec()
    }
    fn validate(b: &[u8]) {
        let w:Vec<u32>=b.chunks_exact(4).map(|w|u32::from_le_bytes(w.try_into().unwrap())).collect();
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w,None).unwrap();
    }
    fn census(text: &str) -> (Vec<u32>, usize) {
        let input = source(text); validate(&input);
        let output = lower(&input).unwrap(); validate(&output);
        let m: Module = rspirv::dr::load_bytes(&output).unwrap();
        let types: std::collections::HashMap<u32, rspirv::dr::Instruction> =
            m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let vector = |t: Option<u32>| t.and_then(|t| types.get(&t)).is_some_and(|d| d.class.opcode == Op::TypeVector);
        let loads: Vec<_> = m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter())
            .filter(|i| i.class.opcode == Op::Load).collect();
        let wide = loads.iter().filter(|i| vector(i.result_type) && i.operands.get(1) == Some(&Operand::MemoryAccess(MemoryAccess::ALIGNED)))
            .filter_map(|i| match i.operands.get(2) { Some(Operand::LiteralBit32(a)) => Some(*a), _ => None }).filter(|a| *a >= 4).collect();
        // A scalar word may keep the first load's stated alignment of 8. Count scalar uint loads by type, not by
        // alignment 4; otherwise every correctly unmerged hinted pair is misreported as a single load.
        let words = loads.iter().filter(|i| i.result_type.and_then(|t| types.get(&t)).is_some_and(|t|
            t.class.opcode == Op::TypeInt && t.operands == [Operand::LiteralBit32(32), Operand::LiteralBit32(0)])).count();
        (wide, words)
    }
    #[test] fn a_hinted_pair_whose_offsets_differ_by_four_is_one_aligned_8_load() {
        assert_eq!(census(PAIR), (vec![8], 0));
    }
    #[test] fn the_byte_route_leaves_no_divide_feeding_the_wide_load() {
        let m: Module = rspirv::dr::load_bytes(&lower(&source(PAIR)).unwrap()).unwrap();
        let body: Vec<_> = m.functions[0].blocks.iter().flat_map(|b| b.instructions.iter()).collect();
        let at = body.iter().position(|i| i.class.opcode == Op::ConvertUToPtr && body.iter().any(|l| l.class.opcode == Op::Load
            && l.operands.first() == Some(&Operand::IdRef(i.result_id.unwrap())) && l.operands.get(2) == Some(&Operand::LiteralBit32(8)))).unwrap();
        let add = body.iter().find(|i| Some(i.result_id) == body[at].operands.first().map(|o| if let Operand::IdRef(v) = o { Some(*v) } else { None })).unwrap();
        assert_eq!(add.class.opcode, Op::IAdd, "base + u64(byte), not a word pointer");
    }
    #[test] fn a_word_index_pair_one_apart_is_fused_through_the_first_words_pointer() {
        let t = PAIR.replace("%w0 = OpUDiv %uint %b0 %four", "%w0 = OpIAdd %uint %m0 %two")
            .replace("%w1 = OpUDiv %uint %b1 %four", "%w1a = OpIAdd %uint %m1 %two\n%w1 = OpIAdd %uint %w1a %one");
        assert_eq!(census(&t), (vec![8], 0));
    }
    #[test] fn an_unhinted_pair_fuses_to_aligned_4_v2uint() {
        assert_eq!(census(&PAIR.replace("%x0 = OpLoad %uint %p0 Aligned 8", "%x0 = OpLoad %uint %p0")), (vec![4], 0));
    }
    #[test] fn a_hint_of_4_fuses_to_aligned_4_v2uint() {
        assert_eq!(census(&PAIR.replace("%p0 Aligned 8", "%p0 Aligned 4")), (vec![4], 0));
    }
    #[test] fn shift_right_by_2_matches_div4_byte_route() {
        let t = PAIR
            .replace("%w0 = OpUDiv %uint %b0 %four", "%w0 = OpShiftRightLogical %uint %b0 %two")
            .replace("%w1 = OpUDiv %uint %b1 %four", "%w1 = OpShiftRightLogical %uint %b1 %two");
        assert_eq!(census(&t), (vec![8], 0));
    }
    #[test] fn four_adjacent_loads_and_stores_fuse_to_v4uint_and_preserve_nonwritable() {
        let quad = r#"
OpCapability Shader
OpCapability Int64
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %out %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %buf NonWritable
OpDecorate %out DescriptorSet 0
OpDecorate %out Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%v3 = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%two = OpConstant %uint 2
%three = OpConstant %uint 3
%four = OpConstant %uint 4
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%out = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%g3 = OpLoad %v3 %gid
%g = OpCompositeExtract %uint %g3 0
%base = OpIMul %uint %g %four
%i1 = OpIAdd %uint %base %one
%i2 = OpIAdd %uint %base %two
%i3 = OpIAdd %uint %base %three
%p0 = OpInBoundsAccessChain %pu %buf %zero %base
%x0 = OpLoad %uint %p0 Aligned 16
%p1 = OpInBoundsAccessChain %pu %buf %zero %i1
%x1 = OpLoad %uint %p1
%p2 = OpInBoundsAccessChain %pu %buf %zero %i2
%x2 = OpLoad %uint %p2
%p3 = OpInBoundsAccessChain %pu %buf %zero %i3
%x3 = OpLoad %uint %p3
%q0 = OpInBoundsAccessChain %pu %out %zero %base
OpStore %q0 %x0
%q1 = OpInBoundsAccessChain %pu %out %zero %i1
OpStore %q1 %x1
%q2 = OpInBoundsAccessChain %pu %out %zero %i2
OpStore %q2 %x2
%q3 = OpInBoundsAccessChain %pu %out %zero %i3
OpStore %q3 %x3
OpReturn
OpFunctionEnd
"#;
        let input = source(quad); validate(&input);
        let output = lower(&input).unwrap(); validate(&output);
        let m: Module = rspirv::dr::load_bytes(&output).unwrap();
        let types: std::collections::HashMap<u32, rspirv::dr::Instruction> =
            m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let is_v4 = |t: Option<u32>| t.and_then(|t| types.get(&t)).is_some_and(|d|
            d.class.opcode == Op::TypeVector && d.operands.get(1) == Some(&Operand::LiteralBit32(4)));
        let insts: Vec<_> = m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter()).collect();
        let v4_loads = insts.iter().filter(|i| i.class.opcode == Op::Load && is_v4(i.result_type)).count();
        let v4_stores = insts.iter().filter(|i| i.class.opcode == Op::Store && i.operands.get(1)
            .and_then(|o| if let Operand::IdRef(v) = o { Some(*v) } else { None })
            .and_then(|v| insts.iter().find(|d| d.result_id == Some(v)).and_then(|d| d.result_type))
            .is_some_and(|t| is_v4(Some(t)))).count();
        assert_eq!(v4_loads, 1, "expected 1 fused v4uint load");
        assert_eq!(v4_stores, 1, "expected 1 fused v4uint store");
        let nw_members = m.annotations.iter().filter(|a| a.class.opcode == Op::MemberDecorate
            && a.operands.get(2) == Some(&Operand::Decoration(rspirv::spirv::Decoration::NonWritable))).count();
        assert!(nw_members >= 2, "expected NonWritable preserved on cloned Block struct and v4uint wrapper");
    }
    #[test] fn offsets_eight_apart_are_not_adjacent_words() {
        assert_eq!(census(&PAIR.replace("%b1 = OpIAdd %uint %four %m1", "%b1 = OpIAdd %uint %eight %m1")), (vec![], 2));
    }
    #[test] fn offsets_over_different_sources_are_not_proved_adjacent() {
        assert_eq!(census(&PAIR.replace("%c1 = OpUConvert %uint %gl", "%c1 = OpCopyObject %uint %h")), (vec![], 2));
    }
    #[test] fn a_store_between_the_words_blocks_the_merge() {
        assert_eq!(census(&PAIR.replace("%c1 = OpUConvert %uint %gl", "OpStore %p0 %zero\n%c1 = OpUConvert %uint %gl")), (vec![], 2));
    }
    #[test] fn words_from_two_buffers_are_not_one_access() {
        assert_eq!(census(&PAIR.replace("%p1 = OpInBoundsAccessChain %pu %buf", "%p1 = OpInBoundsAccessChain %pu %out")), (vec![], 2));
    }
    #[test] fn a_volatile_first_word_is_never_merged() {
        assert_eq!(census(&PAIR.replace("%p0 Aligned 8", "%p0 Volatile|Aligned 8")), (vec![], 2));
    }
    #[test] fn the_affine_prover_is_exact_mod_2_32_for_wrapping_offsets() {
        let t = PAIR.replace("%b0 = OpIAdd %uint %zero %m0", "%b0 = OpISub %uint %m0 %four")
            .replace("%b1 = OpIAdd %uint %four %m1", "%b1 = OpIAdd %uint %zero %m1");
        assert_eq!(census(&t), (vec![], 2), "m0 - 4 wraps across 0xFFFF_FFFC -> 0 when m0 == 0 and must not fuse");
    }
    #[test] fn unscaled_dynamic_offsets_that_can_wrap_u32_are_not_fused() {
        let t = PAIR
            .replace("%m0 = OpIMul %uint %c0 %eight\n%b0 = OpIAdd %uint %zero %m0", "%b0 = OpIAdd %uint %zero %c0")
            .replace("%m1 = OpIMul %uint %c1 %eight\n%b1 = OpIAdd %uint %four %m1", "%b1 = OpIAdd %uint %four %c1");
        assert_eq!(census(&t), (vec![], 2), "unscaled dynamic x and x + 4 (g = 1) can wrap u32 and must not fuse");
    }
    #[test] fn padded_array_stride_blocks_wide_load_fusion() {
        let padded = PAIR.replace("OpDecorate %arr ArrayStride 4", "OpDecorate %arr ArrayStride 8");
        assert_eq!(census(&padded), (vec![], 2), "ArrayStride != 4 must never fuse adjacent uint indices");
    }
    #[test] fn unaligned_byte_offsets_use_word_pointer_exact_address() {
        let t = PAIR
            .replace("%eight = OpConstant %uint 8", "%six = OpConstant %uint 6\n%eight = OpConstant %uint 8")
            .replace("%b0 = OpIAdd %uint %zero %m0\n%w0 = OpUDiv %uint %b0 %four", "%w0 = OpShiftRightLogical %uint %two %two")
            .replace("%b1 = OpIAdd %uint %four %m1\n%w1 = OpUDiv %uint %b1 %four", "%w1 = OpShiftRightLogical %uint %six %two");
        assert_eq!(census(&t), (vec![8], 0));
        let m: Module = rspirv::dr::load_bytes(&lower(&source(&t)).unwrap()).unwrap();
        let body: Vec<_> = m.functions[0].blocks.iter().flat_map(|b| b.instructions.iter()).collect();
        let to_ptr = body.iter().find(|i| i.class.opcode == Op::ConvertUToPtr && body.iter().any(|l| l.class.opcode == Op::Load
            && l.operands.first() == Some(&Operand::IdRef(i.result_id.unwrap())) && l.operands.get(2) == Some(&Operand::LiteralBit32(8)))).unwrap();
        let addr_id = match to_ptr.operands.first() { Some(Operand::IdRef(v)) => *v, _ => panic!("expected address id") };
        let addr_def = body.iter().find(|i| i.result_id == Some(addr_id)).unwrap();
        assert_eq!(addr_def.class.opcode, Op::ConvertPtrToU, "unaligned b0=2,b1=6 must address exact word pointer [0..8), not base+2");
    }
    #[test] fn constant_wraparound_offsets_are_not_fused() {
        let t = PAIR
            .replace("%eight = OpConstant %uint 8", "%wrap = OpConstant %uint 4294967292\n%eight = OpConstant %uint 8")
            .replace("%b0 = OpIAdd %uint %zero %m0\n%w0 = OpUDiv %uint %b0 %four", "%w0 = OpShiftRightLogical %uint %wrap %two")
            .replace("%b1 = OpIAdd %uint %four %m1\n%w1 = OpUDiv %uint %b1 %four", "%w1 = OpShiftRightLogical %uint %zero %two");
        assert_eq!(census(&t), (vec![], 2), "0xFFFF_FFFC -> 0 wraps u32 and must never fuse");
    }
}

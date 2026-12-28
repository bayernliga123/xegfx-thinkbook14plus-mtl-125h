//! Copies of a part of a local or threadgroup variable, as loads and stores of its members.
//!
//! `n = x[i]; n.a = 1; x[j] = n` leaves a copy of the rest of the struct, padding included, through byte pointers and a byte
//! array that holds nothing else. Logical SPIR-V can only name members there. So each such copy becomes loads of the members
//! in its range, then stores of them, and the byte array becomes a whole struct.

use super::*;
use crate::native::tir::{push_inst_line, TirInst};

const MAX_MEMBERS: usize = 256;

/// An object that holds the address: its type, the path of the GEP that names it, and where in it the address is.
#[derive(Clone)]
struct Object {
    ty: LlType,
    base: TypedValue,
    source: LlType,
    path: Vec<TypedValue>,
    at: u64,
}

#[derive(Clone, Copy, PartialEq)]
enum View {
    /// The address is the start of the last object.
    Typed,
    Bytes,
    /// A pointer parameter, before the first GEP.
    Open,
}

/// The objects around an address, outermost first. Those in which its offset is not constant are left out.
#[derive(Clone)]
struct Place {
    root: String,
    around: Vec<Object>,
    view: View,
}

type Places = HashMap<String, Place>;
type Members = Vec<(u64, LlType, Vec<u32>)>;

struct Copy<'a> {
    dst: &'a TypedValue,
    src: &'a TypedValue,
    len: u64,
}

fn copy_of(inst: &TirInst) -> Option<Copy<'_>> {
    let call = inst.call().as_deref()?;
    let spaces = call.callee.strip_prefix("llvm.memcpy.").or_else(|| call.callee.strip_prefix("llvm.memmove."))?;
    let [dst, src, len, volatile] = call.args.as_slice() else { return None };
    (["p0.p0.", "p0.p3.", "p3.p0.", "p3.p3."].iter().any(|s| spaces.starts_with(s)) && matches!(volatile.value, LlValue::Bool(false)))
        .then_some(Copy { dst, src, len: typed_value_u64(len).filter(|&len| len > 0)? })
}

fn low_bits(width: u32) -> u64 {
    if width >= 64 { u64::MAX } else { (1 << width) - 1 }
}

fn bits_in(value: &LlValue, known: &HashMap<String, u64>) -> u64 {
    let LlValue::Local(name) = value else { return 0 };
    known.get(name).copied().unwrap_or(0)
}

/// The padding bits in the result of an instruction that moves bits around and computes nothing from them.
fn padding_passed_on(inst: &TirInst, known: &HashMap<String, u64>) -> Option<u64> {
    let bits = |value: &LlValue| bits_in(value, known);
    if let Some(values) = inst.phi_values() {
        return Some(values.fold(0, |all, value| all | bits(value)));
    }
    let operands = inst.operands.iter().map(|operand| operand.as_typed_value()).collect::<Option<Vec<_>>>()?;
    let width = match inst.result_ty {
        Some(LlType::Int(width)) => low_bits(width),
        _ => u64::MAX,
    };
    Some(match (inst.opcode.as_str(), operands.as_slice()) {
        ("freeze", [a]) => bits(&a.value),
        ("select", [c, a, b]) if bits(&c.value) == 0 => bits(&a.value) | bits(&b.value),
        ("zext" | "trunc", [a]) if matches!(inst.result_ty, Some(LlType::Int(_))) => bits(&a.value) & width,
        ("and", [a, b]) if matches!(inst.result_ty, Some(LlType::Int(_))) => {
            let keeps = |value: &TypedValue| typed_value_u64(value).unwrap_or(u64::MAX);
            (bits(&a.value) | bits(&b.value)) & keeps(a) & keeps(b)
        }
        ("or" | "xor", [a, b]) if matches!(inst.result_ty, Some(LlType::Int(_))) => bits(&a.value) | bits(&b.value),
        ("shl", [a, by]) => bits(&a.value).checked_shl(u32::try_from(typed_value_u64(by)?).ok()?)? & width,
        ("lshr", [a, by]) => bits(&a.value).checked_shr(u32::try_from(typed_value_u64(by)?).ok()?)?,
        _ => return None,
    })
}

fn type_text(ty: &LlType) -> Option<String> {
    let list = |fields: &[LlType]| fields.iter().map(type_text).collect::<Option<Vec<_>>>().map(|f| f.join(", "));
    Some(match ty {
        LlType::Struct(fields) => format!("{{ {} }}", list(fields)?),
        LlType::PackedStruct(fields) => format!("<{{ {} }}>", list(fields)?),
        LlType::Array(elem, n) => format!("[{n} x {}]", type_text(elem)?),
        LlType::Bool => "i1".to_string(),
        _ => crate::native::render::render_type(ty)?,
    })
}

fn value_text(value: &TypedValue) -> Option<String> {
    Some(format!("{} {}", type_text(&value.ty)?, crate::native::render::render_value(&value.value)?))
}

/// Whether a copy has to bring padding along and so stays a copy. Into a byte array that only saves a range it has to
/// only when the array counts as looked at itself, because of what it is copied to.
fn keeps_padding(dst: &Place, src: &Place, seen: &HashSet<String>, saves: impl Fn(&str) -> bool) -> bool {
    seen.contains(&dst.root) || seen.contains(&src.root) && !saves(&dst.root)
}

fn vector_lanes(members: &Members) -> Members {
    members.iter().flat_map(|(at, ty, path)| {
        let (lane, n) = if let LlType::Vector(lane, n) = ty { (lane.as_ref(), *n) } else { (ty, 1) };
        let width = if let LlType::Int(bits) = lane { u64::from(*bits / 8) } else if *lane == LlType::Float { 4 } else { 2 };
        (0..n).map(move |i| {
            let mut path = path.clone();
            if matches!(ty, LlType::Vector(..)) {
                path.push(i);
            }
            (at + width * u64::from(i), lane.clone(), path)
        })
    }).collect()
}

impl LlModule {
    pub(in crate::native) fn split_member_copies(&mut self) {
        let mut places: Vec<Places> = self.functions.iter().map(|f| self.places(f)).collect();
        // Only a copy, or an access through a byte view, is ever rewritten.
        let rewritten = |inst: &TirInst, places: &Places| {
            let ptr = match (inst.load().as_deref(), inst.store().as_deref()) {
                (Some(load), _) => &load.ptr.value,
                (_, Some((_, ptr))) => &ptr.value,
                _ => return copy_of(inst).is_some(),
            };
            let view = match ptr {
                LlValue::Local(name) | LlValue::Global(name) => places.get(name).map(|place| place.view),
                _ => self.place(places, ptr).map(|place| place.view),
            };
            view == Some(View::Bytes)
        };
        if !self.functions.iter().zip(&places).any(|(f, places)| f.carrier_insts().any(|inst| rewritten(inst, places))) {
            return;
        }
        let seen = self.variables_seen_as_bytes(&places);
        let mut saved = HashSet::<String>::default();
        for index in 0..self.functions.len() {
            for (name, record, at) in self.saved_records(&self.functions[index], &places[index], &seen) {
                let bytes = places[index][&name].around[0].ty.clone();
                for typed in self.functions[index].blocks.iter_mut().filter_map(|b| b.typed_mut()) {
                    for inst in typed.insts.iter_mut().filter(|inst| inst.result.as_ref() == Some(&name)) {
                        inst.rewrite_types(&mut |ty| if *ty == bytes { *ty = record.clone() });
                    }
                }
                let root = places[index][&name].root.clone();
                for place in places[index].values_mut().filter(|place| place.root == root) {
                    for object in &mut place.around {
                        (object.ty, object.source, object.at) = (record.clone(), record.clone(), at);
                        object.path.truncate(1);
                    }
                    place.around.truncate(1);
                    place.view = View::Bytes;
                }
                saved.insert(root);
            }
        }
        for index in 0..self.functions.len() {
            let mut count = 0;
            let mut edits = Vec::new();
            for (b, block) in self.functions[index].blocks.iter().enumerate() {
                for (i, inst) in block.typed.iter().flat_map(|t| t.insts.iter().enumerate()) {
                    let insts = if let Some(copy) = copy_of(inst) {
                        self.split_copy(&copy, &places[index], &seen, &saved, &mut count)
                    } else {
                        self.member_access(inst, &places[index], &seen, &mut count)
                    };
                    edits.extend(insts.map(|insts| (b, i, insts)));
                }
            }
            if edits.is_empty() {
                continue;
            }
            let blocks = &mut self.functions[index].blocks;
            for (b, i, insts) in edits.into_iter().rev() {
                if let Some(typed) = blocks[b].typed_mut() {
                    typed.insts.splice(i..=i, insts);
                }
            }
            *blocks = crate::native::tir::prune_unused_geps(std::mem::take(blocks));
        }
    }

    fn shallow(&self, ty: &LlType) -> LlType {
        match ty {
            LlType::Named(name) => self.types.get(name).map_or_else(|| ty.clone(), |ty| self.shallow(ty)),
            _ => ty.clone(),
        }
    }

    fn size(&self, ty: &LlType) -> Option<u64> {
        self.native_memcpy_type_size_align(ty).map(|(size, _)| size)
    }

    fn stride(&self, ty: &LlType) -> Option<u64> {
        self.native_memcpy_type_size_align(ty).map(|(size, align)| round_up_u64(size, align)).filter(|&stride| stride > 0)
    }

    fn offsets(&self, fields: &[LlType]) -> Option<Vec<u64>> {
        crate::layout::struct_layout_in(fields, false, &self.types, self.air_data_layout.as_ref(), 0).map(|(offsets, _, _)| offsets)
    }

    fn places(&self, f: &LlFunction) -> Places {
        let variable = |root: String, space: u32, value: LlValue, ty: &LlType| {
            let base = TypedValue { ty: LlType::Ptr(space), value };
            let path = vec![TypedValue { ty: LlType::Int(32), value: LlValue::Int(0) }];
            Place { root, around: vec![Object { ty: ty.clone(), base, source: ty.clone(), path, at: 0 }], view: View::Typed }
        };
        let local = |name: &str| format!("{}|{name}", f.name);
        let mut places: Places = self.local_allocas(f).iter()
            .map(|(name, ty)| (name.clone(), variable(local(name), 0, LlValue::Local(name.clone()), ty))).collect();
        for global in self.globals.iter().filter(|global| global.addrspace == 3) {
            places.insert(global.name.clone(), variable(global.name.clone(), 3, LlValue::Global(global.name.clone()), &global.ty));
        }
        for (name, ty) in &f.params {
            if matches!(ty, LlType::Ptr(0 | 3)) {
                places.insert(name.clone(), Place { root: local(name), around: Vec::new(), view: View::Open });
            }
        }
        loop {
            let before = places.len();
            for inst in f.carrier_insts() {
                if inst.result.as_ref().is_some_and(|name| places.contains_key(name)) {
                    continue;
                }
                let found = if let Some((name, base)) = inst.identity_ptr_bitcast() {
                    places.get(base).cloned().map(|place| (name.to_string(), place))
                } else if let (Some(name), Some(gep)) = (&inst.result, inst.gep().as_deref()) {
                    self.step(&places, gep).map(|place| (name.clone(), place))
                } else {
                    None
                };
                if let Some((name, place)) = found {
                    places.entry(name).or_insert(place);
                }
            }
            if before == places.len() {
                return places;
            }
        }
    }

    fn place(&self, places: &Places, value: &LlValue) -> Option<Place> {
        match value {
            LlValue::Local(name) | LlValue::Global(name) => places.get(name).cloned(),
            LlValue::Gep(gep) => self.step(places, gep),
            _ => None,
        }
    }

    fn step(&self, places: &Places, gep: &LlGep) -> Option<Place> {
        let Place { root, mut around, view } = self.place(places, &gep.base.value)?;
        let first = gep.indices.first()?;
        let by = typed_value_u64(first);
        if gep.source_ty == LlType::Int(8) && gep.indices.len() == 1 {
            match by {
                Some(by) => around.iter_mut().for_each(|object| object.at = object.at.saturating_add(by)),
                None => around.clear(),
            }
            return Some(Place { root, around, view: View::Bytes });
        }
        let source = self.resolve_known_type(&gep.source_ty);
        let same = view == View::Typed && around.last().is_some_and(|object| self.resolve_known_type(&object.ty) == source);
        if view != View::Open && !same {
            return Some(Place { root, around: Vec::new(), view: View::Bytes });
        }
        if !same || by != Some(0) {
            around = vec![Object { ty: gep.source_ty.clone(), base: gep.base.clone(), source: gep.source_ty.clone(), path: vec![first.clone()], at: 0 }];
        }
        let mut past = None;
        for index in &gep.indices[1..] {
            let by = typed_value_u64(index);
            let last = around.last()?;
            let (offset, ty) = match self.shallow(&last.ty) {
                LlType::Struct(fields) => {
                    let member = usize::try_from(by?).ok()?;
                    (Some(*self.offsets(&fields)?.get(member)?), fields[member].clone())
                }
                LlType::Array(elem, n) | LlType::Vector(elem, n) => {
                    if by.is_some_and(|i| i >= u64::from(n)) {
                        past.get_or_insert(around.len());
                    }
                    (match by { Some(i) => Some(i.checked_mul(self.stride(&elem)?)?), None => None }, *elem)
                }
                _ => return None,
            };
            let mut path = last.path.clone();
            path.push(index.clone());
            let next = Object { ty, base: last.base.clone(), source: last.source.clone(), path, at: 0 };
            match offset {
                Some(offset) => around.iter_mut().for_each(|object| object.at = object.at.saturating_add(offset)),
                None => around.clear(),
            }
            around.push(next);
        }
        // An index past the end of an array names the padding after it.
        if let Some(depth) = past {
            around.truncate(depth);
        }
        Some(Place { root, around, view: if past.is_some() { View::Bytes } else { View::Typed } })
    }

    fn holder<'a>(&self, place: &'a Place, len: u64) -> Option<&'a Object> {
        place.around.iter().rev().find(|object| self.size(&object.ty).is_some_and(|size| object.at.saturating_add(len) <= size))
    }

    /// The smallest object that holds the range, and where in it the range starts.
    fn smallest(&self, object: &Object, len: u64) -> Option<(LlType, u64)> {
        let (mut ty, mut at) = (object.ty.clone(), object.at);
        loop {
            let (offset, inner) = match self.shallow(&ty) {
                LlType::Struct(fields) => {
                    let offsets = self.offsets(&fields)?;
                    let member = offsets.partition_point(|&offset| offset <= at).checked_sub(1)?;
                    (offsets[member], fields[member].clone())
                }
                LlType::Array(elem, _) => (at - at % self.stride(&elem)?, *elem),
                _ => return Some((ty, at)),
            };
            if at - offset + len > self.size(&inner)? {
                return Some((ty, at));
            }
            (ty, at) = (inner, at - offset);
        }
    }

    /// Byte arrays used for nothing but to save one range of a record and put it back: the array, the record, the start.
    fn saved_records(&self, f: &LlFunction, places: &Places, seen: &HashSet<String>) -> Vec<(String, LlType, u64)> {
        let mut slots: HashMap<String, (String, u64)> = self.local_allocas(f).into_iter().filter_map(|(name, ty)| match ty {
            LlType::Array(elem, n) if *elem == LlType::Int(8) => Some((places[&name].root.clone(), (name, u64::from(n)))),
            _ => None,
        }).collect();
        if slots.is_empty() {
            return Vec::new();
        }
        let mut found = HashMap::<String, (LlType, u64, bool)>::default();
        let mut copies = Vec::new();
        for inst in f.carrier_insts() {
            if inst.identity_ptr_bitcast().is_some() || inst.gep().is_some()
                || inst.call().as_deref().is_some_and(|call| call.callee.starts_with("llvm.lifetime."))
            {
                continue;
            }
            let sides = copy_of(inst).and_then(|copy| Some((copy.len, self.place(places, &copy.dst.value)?, self.place(places, &copy.src.value)?)));
            if let Some((len, dst, src)) = sides {
                let whole = |place: &Place| slots.get(&place.root).is_none_or(|(_, n)| *n == len && place.around.first().is_some_and(|object| object.at == 0));
                if whole(&dst) && whole(&src) {
                    copies.push((len, dst, src));
                    continue;
                }
            }
            inst.visit_uses(|name| if let Some(place) = places.get(name) { slots.remove(&place.root); });
        }
        // One array can be saved in another. Every range in such a chain has to be the same range of the same record.
        // Split copies find it at its place in the record, others at the start of the array: all have to do the same.
        loop {
            let before = (found.len(), slots.len());
            for (len, dst, src) in &copies {
                for (here, peer) in [(dst, src), (src, dst)] {
                    if !slots.contains_key(&here.root) {
                        continue;
                    }
                    let record = if slots.contains_key(&peer.root) {
                        let Some((ty, at, _)) = found.get(&peer.root) else { continue };
                        Some((ty.clone(), *at))
                    } else {
                        self.holder(peer, *len).and_then(|object| self.smallest(object, *len))
                    };
                    let split = !keeps_padding(dst, src, seen, |root| slots.contains_key(root));
                    let record = record.map(|(ty, at)| (ty, at, at == 0 || split));
                    if record.is_none() || found.get(&here.root).is_some_and(|known| Some(known) != record.as_ref()) {
                        slots.remove(&here.root);
                    } else if let Some(record) = record {
                        found.insert(here.root.clone(), record);
                    }
                }
            }
            if before == (found.len(), slots.len()) {
                break;
            }
        }
        slots.into_iter().filter_map(|(root, (name, _))| found.remove(&root).map(|(ty, at, _)| (name, ty, at))).collect()
    }

    /// The bits that come from padding in every value of a function that has some.
    fn padding_bits(&self, f: &LlFunction, places: &Places) -> HashMap<String, u64> {
        let mut known = HashMap::<String, u64>::default();
        loop {
            let mut grown = false;
            for inst in f.carrier_insts() {
                let Some(name) = &inst.result else { continue };
                let bits = if let Some(load) = inst.load().as_deref() {
                    self.place(places, &load.ptr.value).and_then(|place| self.padding_mask(&place, &load.result_ty)).unwrap_or(0)
                } else {
                    padding_passed_on(inst, &known).unwrap_or(0)
                };
                if bits != 0 {
                    let old = known.entry(name.clone()).or_default();
                    grown |= *old | bits != *old;
                    *old |= bits;
                }
            }
            if !grown {
                return known;
            }
        }
    }

    /// Variables whose padding something reads for more than to put it into other padding.
    fn variables_seen_as_bytes(&self, places: &[Places]) -> HashSet<String> {
        let mut seen = HashSet::<String>::default();
        let mut follows = Vec::new();
        for (f, places) in self.functions.iter().zip(places) {
            let padding = self.padding_bits(f, places);
            let node = |name: &str| format!("{}|={name}", f.name);
            for block in &f.blocks {
                let Some(typed) = block.typed.as_deref() else {
                    seen.extend(places.values().map(|place| place.root.clone()));
                    break;
                };
                for name in crate::native::cfg::structured_emit::terminator_uses(typed) {
                    seen.extend(places.get(&name).map(|place| place.root.clone()));
                    seen.extend(padding.contains_key(&name).then(|| node(&name)));
                }
                for inst in &typed.insts {
                    if inst.gep().is_some() || inst.identity_ptr_bitcast().is_some() {
                        continue;
                    }
                    if inst.uses_any(|name| padding.contains_key(name)) {
                        let into = if let Some((value, ptr)) = inst.store().as_deref() {
                            let bits = bits_in(&value.value, &padding);
                            self.place(places, &ptr.value).filter(|place| self.padding_mask(place, &value.ty).is_some_and(|mask| bits & !mask == 0))
                                .map(|place| place.root)
                        } else {
                            padding_passed_on(inst, &padding).and(inst.result.as_deref()).map(node)
                        };
                        inst.visit_uses(|name| if padding.contains_key(name) {
                            match &into {
                                Some(into) => follows.push((into.clone(), node(name))),
                                None => { seen.insert(node(name)); }
                            }
                        });
                    }
                    if let Some(load) = inst.load().as_deref() {
                        let Some(place) = self.place(places, &load.ptr.value) else { continue };
                        if inst.result.as_ref().is_some_and(|name| padding.contains_key(name)) {
                            follows.push((node(inst.result.as_deref().unwrap_or_default()), place.root));
                        } else if place.view != View::Open && self.padding_mask(&place, &load.result_ty).is_none() {
                            seen.insert(place.root);
                        }
                        continue;
                    }
                    if let Some((value, _)) = inst.store().as_deref() {
                        seen.extend(self.place(places, &value.value).map(|place| place.root));
                        continue;
                    }
                    if let Some(call) = inst.call().as_deref() {
                        if call.callee.starts_with("llvm.memcpy.") || call.callee.starts_with("llvm.memmove.") {
                            if let [Some(dst), Some(src)] = [0, 1].map(|i| call.args.get(i).and_then(|arg| self.place(places, &arg.value))) {
                                follows.push((dst.root, src.root));
                            }
                            continue;
                        }
                        if call.callee.starts_with("llvm.") || call.callee.starts_with("air.") {
                            continue;
                        }
                        if let Some(callee) = self.functions.iter().find(|callee| callee.name == call.callee) {
                            for (arg, (param, _)) in call.args.iter().zip(&callee.params) {
                                let Some(place) = self.place(places, &arg.value) else { continue };
                                let param = format!("{}|{param}", callee.name);
                                follows.push((param.clone(), place.root.clone()));
                                follows.push((place.root, param));
                            }
                            continue;
                        }
                    }
                    inst.visit_uses(|name| seen.extend(places.get(name).map(|place| place.root.clone())));
                }
            }
        }
        while let Some((_, next)) = follows.iter().find(|(from, to)| seen.contains(from) && !seen.contains(to)) {
            seen.insert(next.clone());
        }
        seen
    }

    /// The start of a threadgroup variable has the same address as its first element, and a phi can take it bare next to
    /// element pointers. It names the element here, so that all pointers of the phi have one type.
    pub(in crate::native) fn name_first_elements_in_phis(&mut self) {
        let mut edits = Vec::new();
        for (f, function) in self.functions.iter().enumerate() {
            let bare = |inst: &TirInst| inst.phi_values().is_some_and(|mut values| {
                values.any(|value| matches!(value, LlValue::Global(name) if self.globals.iter().any(|g| g.addrspace == 3 && g.name == *name)))
            });
            if !function.carrier_insts().any(bare) {
                continue;
            }
            let places = self.places(function);
            for (b, block) in function.blocks.iter().enumerate() {
                for (i, inst) in block.typed.iter().flat_map(|t| t.insts.iter().enumerate()).filter(|(_, inst)| bare(inst)) {
                    let wanted = inst.phi_values().into_iter().flatten().filter(|value| !matches!(value, LlValue::Global(_)))
                        .find_map(|value| self.place(&places, value).filter(|place| place.view == View::Typed)?.around.pop());
                    edits.extend(wanted.map(|object| (f, b, i, self.shallow(&object.ty))));
                }
            }
        }
        for (f, b, i, wanted) in edits {
            let named: HashMap<String, LlValue> = self.globals.iter().filter(|global| global.addrspace == 3).filter_map(|global| {
                let index = |width| TypedValue { ty: LlType::Int(width), value: LlValue::Int(0) };
                let (mut ty, mut indices) = (self.shallow(&global.ty), vec![index(64)]);
                while ty != wanted {
                    ty = match ty {
                        LlType::Array(elem, _) => self.shallow(&elem),
                        LlType::Struct(fields) => self.shallow(fields.first()?),
                        _ => return None,
                    };
                    indices.push(index(32));
                }
                let base = TypedValue { ty: LlType::Ptr(3), value: LlValue::Global(global.name.clone()) };
                (indices.len() > 1).then(|| (global.name.clone(), LlValue::Gep(Box::new(LlGep { inbounds: true, source_ty: global.ty.clone(), base, indices }))))
            }).collect();
            let Some(typed) = self.functions[f].blocks[b].typed_mut() else { continue };
            let Some((_, incoming)) = typed.insts[i].phi_incoming_mut() else { continue };
            for (value, _) in incoming {
                if let LlValue::Global(name) = value {
                    if let Some(element) = named.get(name) {
                        *value = element.clone();
                    }
                }
            }
        }
    }

    /// `gep i32, (gep %W, @t, 0, 1, 0, 0), %k` counts the elements of the array around its base when those have the size of the
    /// step: a pointer to the plain twin of a record of atomics. Said as `gep %W, @t, 0, 1, %k, 0`, like the atomics
    /// themselves, both name the same path.
    pub(in crate::native) fn name_walked_rows(&mut self) {
        let step = |inst: &TirInst| inst.gep().as_deref().is_some_and(|gep| {
            matches!(gep.base.ty, LlType::Ptr(0 | 3)) && gep.source_ty != LlType::Int(1)
                && matches!(gep.source_ty, LlType::Int(_) | LlType::Float | LlType::Half | LlType::BFloat)
                && matches!(gep.indices.as_slice(), [TypedValue { value: LlValue::Local(_), .. }])
                && !matches!(gep.base.value, LlValue::Global(_))
        });
        for f in 0..self.functions.len() {
            let mut count = 0;
            while self.functions[f].carrier_insts().any(step) {
                let places = self.places(&self.functions[f]);
                let edits: Vec<_> = self.functions[f].blocks.iter().enumerate()
                    .flat_map(|(b, block)| block.typed.iter().flat_map(|t| t.insts.iter().enumerate()).map(move |(i, inst)| (b, i, inst)))
                    .filter(|(.., inst)| step(inst))
                    .filter_map(|(b, i, inst)| Some((b, i, self.walked_row(inst, &places, &mut count)?)))
                    .collect();
                if edits.is_empty() {
                    break;
                }
                for (b, i, insts) in edits.into_iter().rev() {
                    if let Some(typed) = self.functions[f].blocks[b].typed_mut() {
                        typed.insts.splice(i..=i, insts);
                    }
                }
            }
        }
    }

    fn walked_row(&self, inst: &TirInst, places: &Places, count: &mut u32) -> Option<Vec<TirInst>> {
        let (name, gep) = (inst.result.as_deref()?, inst.gep().as_deref()?);
        let place = self.place(places, &gep.base.value).filter(|place| place.view == View::Typed)?;
        let Object { base, source, mut path, .. } = place.around.last()?.clone();
        let (mut ty, mut row) = (self.shallow(&source), None);
        for (depth, index) in path.iter().enumerate().skip(1) {
            if typed_value_u64(index) != Some(0) {
                row = None;
            }
            ty = match &ty {
                LlType::Array(elem, _) | LlType::Vector(elem, _) => {
                    row = (self.stride(elem) == self.size(&gep.source_ty)).then_some(depth);
                    self.shallow(elem)
                }
                LlType::Struct(fields) | LlType::PackedStruct(fields) => self.shallow(fields.get(usize::try_from(typed_value_u64(index)?).ok()?)?),
                _ => return None,
            };
        }
        let (row, by) = (row?, gep.indices.first()?);
        let mut out = Vec::new();
        let mut line = |text: String| push_inst_line(&text, &self.types, None, None, &mut out, false);
        path[row] = if typed_value_u64(&path[row]) == Some(0) {
            by.clone()
        } else {
            *count += 1;
            let mut wide = |value: &TypedValue, part: &str| {
                if value.ty == LlType::Int(64) {
                    return crate::native::render::render_value(&value.value);
                }
                if let (LlType::Int(bits @ 1..=63), Some(n)) = (&value.ty, typed_value_u64(value)) {
                    return Some((((n << (64 - bits)) as i64) >> (64 - bits)).to_string());
                }
                line(format!("  %walked.{part}.{count} = sext {} to i64", value_text(value)?));
                Some(format!("%walked.{part}.{count}"))
            };
            let (start, by) = (wide(&path[row], "start")?, wide(by, "by")?);
            line(format!("  %walked.row.{count} = add i64 {start}, {by}"));
            TypedValue { ty: LlType::Int(64), value: LlValue::Local(format!("%walked.row.{count}")) }
        };
        let object = Object { ty, base, source, path, at: 0 };
        line(format!("  {name} = {}", self.gep(&object, &[])?));
        Some(out)
    }

    fn range<'a>(&self, place: &'a Place, len: u64) -> Option<(&'a Object, Members)> {
        let object = self.holder(place, len)?;
        let mut members = Members::new();
        self.members(&object.ty, 0, (object.at, object.at + len), &mut Vec::new(), &mut members)?;
        Some((object, members))
    }

    /// The bits of a load or store of this type that are padding in memory.
    fn padding_mask(&self, place: &Place, ty: &LlType) -> Option<u64> {
        let ty = self.resolve_known_type(ty);
        if place.view == View::Typed && place.around.last().is_some_and(|object| self.resolve_known_type(&object.ty) == ty) {
            return Some(0);
        }
        let (_, members) = self.range(place, self.size(&ty)?)?;
        let LlType::Int(width @ 1..=64) = ty else { return Some(if members.is_empty() { u64::MAX } else { 0 }) };
        members.iter().try_fold(low_bits(width), |mask, (at, member, _)| {
            Some(mask & !(low_bits(u32::try_from(self.size(member)? * 8).ok()?) << (at * 8)))
        })
    }

    fn gep(&self, object: &Object, path: &[u32]) -> Option<String> {
        let mut text = format!("getelementptr inbounds {}, {}", type_text(&object.source)?, value_text(&object.base)?);
        for index in &object.path {
            text += &format!(", {}", value_text(index)?);
        }
        for index in path {
            text += &format!(", i32 {index}");
        }
        Some(text)
    }

    /// A load or store through a byte offset names its member instead. One of nothing but padding goes.
    fn member_access(&self, inst: &TirInst, places: &Places, seen: &HashSet<String>, count: &mut u32) -> Option<Vec<TirInst>> {
        let (ptr, ty) = match (inst.load().as_deref(), inst.store().as_deref()) {
            (Some(load), _) => (&load.ptr, self.resolve_known_type(&load.result_ty)),
            (_, Some((value, ptr))) => (ptr, self.resolve_known_type(&value.ty)),
            _ => return None,
        };
        let place = self.place(places, &ptr.value).filter(|place| place.view == View::Bytes && !seen.contains(&place.root))?;
        let (object, members) = self.range(&place, self.size(&ty)?)?;
        let mut out = Vec::new();
        let mut line = |text: String| push_inst_line(&text, &self.types, None, None, &mut out, false);
        match (members.as_slice(), &inst.result) {
            ([], None) => {}
            ([], Some(result)) => {
                let zero = if matches!(ty, LlType::Int(_)) { "0" } else { "zeroinitializer" };
                line(format!("  {result} = freeze {} {zero}", type_text(&ty)?));
            }
            ([(0, member, path)], _) if *member == ty => {
                *count += 1;
                let name = format!("%member.copy.{count}");
                line(format!("  {name} = {}", self.gep(object, path)?));
                out.push(inst.through(TypedValue { ty: ptr.ty.clone(), value: LlValue::Local(name) }));
            }
            _ => return None,
        }
        Some(out)
    }

    fn members(&self, ty: &LlType, at: u64, range: (u64, u64), path: &mut Vec<u32>, out: &mut Members) -> Option<()> {
        let (start, end) = range;
        let size = self.size(ty)?;
        if at >= end || at + size <= start {
            return Some(());
        }
        let mut walk = |i: u32, ty: &LlType, at: u64, out: &mut Members| {
            path.push(i);
            let done = self.members(ty, at, range, path, out);
            path.pop();
            done
        };
        match self.shallow(ty) {
            LlType::Struct(fields) => {
                for ((i, field), offset) in (0..).zip(&fields).zip(self.offsets(&fields)?) {
                    walk(i, field, at + offset, out)?;
                }
            }
            LlType::Vector(lane, n) if at < start || at + self.size(&lane)? * u64::from(n) > end => {
                for i in 0..n {
                    walk(i, &lane, at + self.size(&lane)? * u64::from(i), out)?;
                }
            }
            LlType::Array(elem, n) => {
                let stride = self.stride(&elem)?;
                let last = u32::try_from((end - at).div_ceil(stride)).ok()?.min(n);
                for i in u32::try_from(start.saturating_sub(at) / stride).ok()?..last {
                    walk(i, &elem, at + stride * u64::from(i), out)?;
                }
            }
            ty @ (LlType::Int(8 | 16 | 32 | 64) | LlType::Half | LlType::BFloat | LlType::Float | LlType::Vector(..)) => {
                if at < start || !matches!(ty, LlType::Vector(..)) && at + size > end || out.len() >= MAX_MEMBERS {
                    return None;
                }
                out.push((at - start, ty, path.clone()));
            }
            _ => return None,
        }
        Some(())
    }

    /// The types of the objects that fill the range.
    fn whole_objects(&self, place: &Place, len: u64) -> Vec<LlType> {
        let mut types: Vec<LlType> = place.around.iter().filter(|object| object.at == 0).map(|object| self.shallow(&object.ty)).collect();
        while let Some(LlType::Struct(fields)) = types.last() {
            let Some(first) = fields.first().map(|field| self.shallow(field)) else { break };
            types.push(first);
        }
        types.retain(|ty| self.size(ty) == Some(len));
        types
    }

    fn split_copy(
        &self, copy: &Copy, places: &Places, seen: &HashSet<String>, saved: &HashSet<String>, count: &mut u32,
    ) -> Option<Vec<TirInst>> {
        let (dst, src) = (self.place(places, &copy.dst.value)?, self.place(places, &copy.src.value)?);
        let (whole_dst, whole_src) = (self.whole_objects(&dst, copy.len), self.whole_objects(&src, copy.len));
        if keeps_padding(&dst, &src, seen, |root| saved.contains(root)) || whole_dst.iter().any(|ty| whole_src.contains(ty)) {
            return None;
        }
        let ((from, reads), (to, writes)) = (self.range(&src, copy.len)?, self.range(&dst, copy.len)?);
        let mut members = [reads, writes];
        let same = |[a, b]: &[Members; 2]| a.len() == b.len() && a.iter().zip(b).all(|(a, b)| (a.0, &a.1) == (b.0, &b.1));
        if !same(&members) {
            members = [vector_lanes(&members[0]), vector_lanes(&members[1])];
            if !same(&members) {
                return None;
            }
        }
        *count += 1;
        let mut out = Vec::new();
        let mut line = |text: String| push_inst_line(&text, &self.types, None, None, &mut out, false);
        for (side, (object, members)) in [from, to].into_iter().zip(&members).enumerate() {
            let space = type_text(&object.base.ty)?;
            for (i, (_, ty, tail)) in members.iter().enumerate() {
                let (ptr, value, ty) = (format!("%member.copy.{count}.{side}.{i}"), format!("%member.copy.{count}.{i}"), type_text(ty)?);
                line(format!("  {ptr} = {}", self.gep(object, tail)?));
                line(if side == 0 { format!("  {value} = load {ty}, {space} {ptr}") } else { format!("  store {ty} {value}, {space} {ptr}") });
            }
        }
        Some(out)
    }
}

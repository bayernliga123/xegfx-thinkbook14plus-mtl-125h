//! Builds `crate::slot_reaching` queries over TIR blocks so both the native emitter
//! and tier selection (`emit_tiers`) share the exact same reaching-store check.

use super::super::ir::{round_up_u64, LlFunction, LlModule, LlType, LlValue, TypedValue};
use super::super::lex::{split_instruction_operands, split_top_level};
use super::super::parse::{is_ignored_call_line, parse_type, LlCall};
use super::{collect_llvalue_locals, RetEmit, TirBlock, TirInst, TirOpcode, TirOperand, TirTerminator};
use crate::fxhash::{HashMap, HashSet};
use crate::slot_reaching::{
    analyze_slot_reaching, DynamicLoadResult, SlotEvent, SlotLoadResult, SlotReachingAnalysis,
};

#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub(in crate::native) enum TirSlotRoot {
    Local(String),
    Global(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum TirPtrTrack {
    Exact {
        root: TirSlotRoot,
        path: Vec<u32>,
        pointee: Option<LlType>,
        /// Type of the whole object, when the seed knows it.
        root_ty: Option<LlType>,
    },
    Dynamic {
        root: TirSlotRoot,
        pattern: Vec<Option<u32>>,
        pointee: Option<LlType>,
    },
    Unknown(Vec<TirSlotRoot>),
}

impl TirPtrTrack {
    fn roots(&self) -> Vec<TirSlotRoot> {
        match self {
            Self::Exact { root, .. } | Self::Dynamic { root, .. } => vec![root.clone()],
            Self::Unknown(roots) => roots.clone(),
        }
    }
}

#[derive(Clone, Debug, Default)]
pub(in crate::native) struct TirSlotReaching {
    analysis: SlotReachingAnalysis<TypedValue>,
    stack_reloads: HashMap<String, TypedValue>,
    const_load_ids: HashMap<String, (usize, TirSlotRoot, Vec<u32>)>,
    dynamic_load_ids: HashMap<String, (usize, TirSlotRoot)>,
    unknown_local_pointer_loads: HashMap<String, (usize, Vec<TirSlotRoot>)>,
    slots_with_local_store: HashSet<(TirSlotRoot, Vec<u32>)>,
    pointer_stores: HashSet<(TirSlotRoot, Vec<u32>)>,
    roots_with_local_store: HashSet<TirSlotRoot>,
    roots_with_non_bodied_write: HashSet<TirSlotRoot>,
    roots_with_bodied_call: HashSet<TirSlotRoot>,
    pub(in crate::native) local_pointer_load_types: HashMap<String, LlType>,
}

impl TirSlotReaching {
    pub(in crate::native) fn load(&self, result_name: &str) -> Option<&SlotLoadResult<TypedValue>> {
        if let Some((id, _, _)) = self.const_load_ids.get(result_name) {
            return self.analysis.loads.get(id);
        }
        if let Some((id, _)) = self.unknown_local_pointer_loads.get(result_name) {
            return self.analysis.loads.get(id);
        }
        None
    }

    pub(in crate::native) fn dynamic_load(
        &self,
        result_name: &str,
    ) -> Option<&DynamicLoadResult<TypedValue>> {
        if let Some((id, _)) = self.dynamic_load_ids.get(result_name) {
            return self.analysis.dynamic_loads.get(id);
        }
        if let Some((id, _)) = self.unknown_local_pointer_loads.get(result_name) {
            return self.analysis.dynamic_loads.get(id);
        }
        None
    }

    pub(in crate::native) fn has_unique_load(&self, result_name: &str) -> bool {
        matches!(self.load(result_name), Some(SlotLoadResult::Unique(_)))
    }

    /// True when an ambiguous load is solely due to a bodied helper call in the same module
    /// (e.g. a constructor writing into the local object) with no local stores to that slot
    /// and no other unknown writes, so `emitted_inline` + `recover_inlined_local_pointer_fields`
    /// should analyze the inlined body instead of refusing up front.
    pub(in crate::native) fn can_defer_to_bodied_helper(&self, result_name: &str) -> bool {
        if let Some((_, root, slot)) = self.const_load_ids.get(result_name) {
            let slot_written_locally = self
                .slots_with_local_store
                .iter()
                .any(|(r, s)| r == root && crate::slot_reaching::slots_overlap(s, slot));
            return !slot_written_locally
                && !self.roots_with_non_bodied_write.contains(root)
                && self.roots_with_bodied_call.contains(root);
        }
        if let Some((_, root)) = self.dynamic_load_ids.get(result_name) {
            return !self.roots_with_local_store.contains(root)
                && !self.roots_with_non_bodied_write.contains(root)
                && self.roots_with_bodied_call.contains(root);
        }
        false
    }

    /// True when `result_name` is an ambiguous load of a local pointer slot that cannot be
    /// deferred to a bodied helper call.
    pub(in crate::native) fn is_ambiguous_non_deferred(&self, result_name: &str) -> bool {
        let is_ambiguous = matches!(self.load(result_name), Some(SlotLoadResult::Ambiguous))
            || matches!(
                self.dynamic_load(result_name),
                Some(DynamicLoadResult::Ambiguous)
            );
        is_ambiguous && self.reads_stored_pointer(result_name) && !self.can_defer_to_bodied_helper(result_name)
    }

    /// Whether this function stores a pointer where `result_name` may read. An object only filled from outside
    /// (a parameter, a copy) has no store to confuse with another one.
    fn reads_stored_pointer(&self, result_name: &str) -> bool {
        let mut stores = self.pointer_stores.iter();
        if let Some((_, root, slot)) = self.const_load_ids.get(result_name) {
            stores.any(|(r, s)| r == root && crate::slot_reaching::slots_overlap(s, slot))
        } else if let Some((_, root)) = self.dynamic_load_ids.get(result_name) {
            stores.any(|(r, _)| r == root)
        } else if let Some((_, roots)) = self.unknown_local_pointer_loads.get(result_name) {
            stores.any(|(r, _)| roots.contains(r))
        } else {
            false
        }
    }

    /// True when any local load of a device/constant pointer (`Ptr(1 | 2)`) in this function
    /// has an ambiguous reaching store (not deferrable to a bodied helper).
    pub(in crate::native) fn has_ambiguous_device_pointer_load(&self) -> bool {
        self.local_pointer_load_types.iter().any(|(name, ty)| {
            matches!(ty, LlType::Ptr(1 | 2)) && self.is_ambiguous_non_deferred(name)
        })
    }
}

fn resolve_ll_type(ty: &LlType, named: &HashMap<String, LlType>) -> LlType {
    let mut cur = ty.clone();
    for _ in 0..16 {
        match cur {
            LlType::Named(ref name) => match named.get(name) {
                Some(next) => cur = next.clone(),
                None => return cur,
            },
            _ => return cur,
        }
    }
    cur
}

fn const_u32_index(tv: &TypedValue) -> Option<u32> {
    match &tv.value {
        LlValue::Int(v) | LlValue::Hex(v) => (*v <= u32::MAX as u64).then_some(*v as u32),
        LlValue::SignedInt(v) if *v >= 0 => (*v <= u32::MAX as i64).then_some(*v as u32),
        _ => None,
    }
}

fn is_local_pointer_slot_pointee(ty: &LlType) -> bool {
    matches!(ty, LlType::Ptr(_) | LlType::Int(64))
}

fn first_field_pointer_leaf_path(
    ty: &LlType,
    named: &HashMap<String, LlType>,
    descend_arrays: bool,
) -> Option<Vec<u32>> {
    let mut indices = Vec::new();
    let mut cur = resolve_ll_type(ty, named);
    for _ in 0..16 {
        match cur {
            LlType::Struct(members) | LlType::PackedStruct(members) => {
                let first = members.into_iter().next()?;
                cur = resolve_ll_type(&first, named);
                indices.push(0);
            }
            LlType::Array(elem, len) if len > 0 && descend_arrays => {
                cur = resolve_ll_type(&elem, named);
                indices.push(0);
            }
            _ => break,
        }
    }
    (!indices.is_empty() && is_local_pointer_slot_pointee(&cur)).then_some(indices)
}

fn first_pointer_access_leaf_path(ty: &LlType, named: &HashMap<String, LlType>) -> Option<Vec<u32>> {
    let mut indices = Vec::new();
    let mut cur = resolve_ll_type(ty, named);
    for _ in 0..16 {
        match cur {
            LlType::Struct(members) | LlType::PackedStruct(members) => {
                let first = members.into_iter().next()?;
                cur = resolve_ll_type(&first, named);
                indices.push(0);
            }
            LlType::Array(elem, len) if len > 0 => {
                cur = resolve_ll_type(&elem, named);
                indices.push(0);
            }
            _ => break,
        }
    }
    (!indices.is_empty() && matches!(cur, LlType::Ptr(_))).then_some(indices)
}

fn types_same_slot_elem(a: &LlType, b: &LlType, named: &HashMap<String, LlType>) -> bool {
    let a = resolve_ll_type(a, named);
    let b = resolve_ll_type(b, named);
    a == b || (is_local_pointer_slot_pointee(&a) && is_local_pointer_slot_pointee(&b))
}

fn step_gep_pointee(
    source: &LlType,
    indices: &[TypedValue],
    named: &HashMap<String, LlType>,
) -> Option<LlType> {
    let mut cur = resolve_ll_type(source, named);
    for index in indices.iter().skip(1) {
        cur = match cur {
            LlType::Array(elem, _) | LlType::Vector(elem, _) => resolve_ll_type(&elem, named),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let field_idx = const_u32_index(index)? as usize;
                let field = fields.get(field_idx)?;
                resolve_ll_type(field, named)
            }
            _ => return None,
        };
    }
    Some(cur)
}

/// The path `delta` elements of type `source` past `path` inside an object of type `root`, counted in bytes: a step
/// from a struct member lands on whatever member is at that offset, which is not `delta` members on. None when no
/// value of type `source` starts there.
fn step_path(
    root: &LlType,
    path: &[u32],
    delta: u32,
    source: &LlType,
    named: &HashMap<String, LlType>,
) -> Option<Vec<u32>> {
    let resolve = |ty: &LlType| resolve_ll_type(ty, named);
    let layout = |ty: &LlType| crate::layout::memcpy_size_align(ty, &resolve, None);
    let stride = |ty: &LlType| layout(ty).map(|(size, align)| round_up_u64(size, align));
    // Byte offset and type of each member, in order.
    let members = |ty: &LlType| -> Option<Vec<(u64, LlType)>> {
        let packed = matches!(ty, LlType::PackedStruct(_));
        let (LlType::Struct(fields) | LlType::PackedStruct(fields)) = ty else {
            return None;
        };
        let mut end = 0;
        fields
            .iter()
            .map(|field| {
                let (size, align) = crate::layout::struct_field_layout(layout(field)?, packed);
                let at = round_up_u64(end, align);
                end = at + size;
                Some((at, resolve(field)))
            })
            .collect()
    };
    let mut ty = resolve(root);
    let mut offset = u64::from(delta).checked_mul(stride(source)?)?;
    for &index in path {
        ty = match &ty {
            LlType::Array(elem, _) => {
                offset = offset.checked_add(stride(elem)?.checked_mul(u64::from(index))?)?;
                resolve(elem)
            }
            _ => {
                let (at, member) = members(&ty)?.get(index as usize)?.clone();
                offset = offset.checked_add(at)?;
                member
            }
        };
    }
    ty = resolve(root);
    let mut stepped = Vec::new();
    while offset != 0
        || !types_same_slot_elem(&ty, source, named)
        || stepped.len() < path.len()
            && matches!(ty, LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(..))
    {
        ty = match &ty {
            LlType::Array(elem, len) => {
                let size = stride(elem)?;
                let index = offset.checked_div(size)?;
                if index >= u64::from(*len) {
                    return None;
                }
                offset -= index * size;
                stepped.push(index as u32);
                resolve(elem)
            }
            _ => {
                let fields = members(&ty)?;
                let index = fields.iter().rposition(|(at, _)| *at <= offset)?;
                let (at, member) = fields[index].clone();
                offset -= at;
                stepped.push(index as u32);
                member
            }
        };
    }
    Some(stepped)
}

/// A step in pointer-sized units from a member of a local struct, spelled as the member it lands on. The emitter
/// reads such an index as a member count, which is another member when the struct holds anything narrower than a
/// pointer. None when no line needs it.
pub(in crate::native) fn spell_pointer_member_steps(
    body: &[&str],
    types: &HashMap<String, LlType>,
) -> Option<Vec<String>> {
    if !body.iter().any(|line| {
        line.contains(" getelementptr inbounds ptr") || line.contains(" getelementptr ptr")
    }) {
        return None;
    }
    let constant = |part: &str| part.split_once(' ').and_then(|(_, value)| value.parse::<u32>().ok());
    // Address name -> (alloca, alloca type as written, alloca type, member path).
    let mut objects: HashMap<&str, (&str, &str, LlType, Vec<u32>)> = HashMap::default();
    let mut out: Option<Vec<String>> = None;
    for (at, line) in body.iter().enumerate() {
        let Some((name, rhs)) = line.trim().split_once(" = ") else {
            continue;
        };
        if let Some(rest) = rhs.strip_prefix("alloca ") {
            let text = split_top_level(rest, ',').first().map_or("", |text| text.trim());
            if let Ok(ty) = parse_type(text) {
                objects.insert(name, (name, text, ty, Vec::new()));
            }
            continue;
        }
        let Some(gep) = rhs
            .strip_prefix("getelementptr inbounds ")
            .or_else(|| rhs.strip_prefix("getelementptr "))
        else {
            continue;
        };
        let parts = split_instruction_operands(gep);
        let [source, base, indices @ ..] = parts.as_slice() else {
            continue;
        };
        let Some((alloca, text, ty, path)) =
            base.strip_prefix("ptr ").and_then(|base| objects.get(base)).cloned()
        else {
            continue;
        };
        let Some(indices) = indices.iter().map(|part| constant(part)).collect::<Option<Vec<_>>>() else {
            continue;
        };
        if *source == text && path.is_empty() && indices.first() == Some(&0) {
            objects.insert(name, (alloca, text, ty, indices[1..].to_vec()));
            continue;
        }
        let (Ok(source @ LlType::Ptr(_)), [delta]) = (parse_type(source), indices.as_slice()) else {
            continue;
        };
        // Down the first members to the pointer the step starts from.
        let mut start = path;
        let mut leaf = resolve_ll_type(&ty, types);
        let mut depth = 0;
        loop {
            let next = match &leaf {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let index = start.get(depth).copied().unwrap_or(0);
                    fields.get(index as usize).map(|field| (index, field.clone()))
                }
                LlType::Array(elem, _) => {
                    Some((start.get(depth).copied().unwrap_or(0), (**elem).clone()))
                }
                _ => None,
            };
            let Some((index, member)) = next else { break };
            if depth == start.len() {
                start.push(index);
            }
            depth += 1;
            leaf = resolve_ll_type(&member, types);
        }
        if !matches!(leaf, LlType::Ptr(_)) || start.is_empty() {
            continue;
        }
        if *delta == 0 {
            continue;
        }
        let Some(stepped) = step_path(&ty, &start, *delta, &source, types) else {
            continue;
        };
        let mut counted = start.clone();
        if let Some(last) = counted.last_mut() {
            *last = last.saturating_add(*delta);
        }
        if stepped == counted {
            continue;
        }
        let mut spelled = format!("  {name} = getelementptr inbounds {text}, ptr {alloca}, i64 0");
        let mut member = resolve_ll_type(&ty, types);
        for &index in &stepped {
            let (width, next) = match &member {
                LlType::Array(elem, _) => (64, (**elem).clone()),
                LlType::Struct(fields) | LlType::PackedStruct(fields) => (32, fields[index as usize].clone()),
                _ => return None,
            };
            spelled.push_str(&format!(", i{width} {index}"));
            member = resolve_ll_type(&next, types);
        }
        out.get_or_insert_with(|| body.iter().map(|line| line.to_string()).collect())[at] = spelled;
        objects.insert(name, (alloca, text, ty, stepped));
    }
    out
}

fn merge_tir_tracks(tracks: &[TirPtrTrack]) -> Option<TirPtrTrack> {
    let first = tracks.first()?;
    if tracks.iter().all(|t| t == first) {
        return Some(first.clone());
    }
    let mut roots = Vec::new();
    for track in tracks {
        for r in track.roots() {
            if !roots.contains(&r) {
                roots.push(r);
            }
        }
    }
    // Both slot analyses compare tracks across backedges, independent of arm order.
    roots.sort_unstable();
    (!roots.is_empty()).then_some(TirPtrTrack::Unknown(roots))
}

/// Whether some level above the last index of `path` holds more than one element.
fn has_outer_siblings(root: &LlType, path: &[u32], named: &HashMap<String, LlType>) -> bool {
    let mut ty = resolve_ll_type(root, named);
    for &index in path.iter().take(path.len().saturating_sub(1)) {
        ty = match ty {
            LlType::Array(elem, 1) => resolve_ll_type(&elem, named),
            LlType::Struct(fields) | LlType::PackedStruct(fields) if fields.len() == 1 && index == 0 => {
                resolve_ll_type(&fields[0], named)
            }
            _ => return true,
        };
    }
    false
}

fn track_gep_on(
    base: &TirPtrTrack,
    source_ty: &LlType,
    indices: &[TypedValue],
    named: &HashMap<String, LlType>,
) -> TirPtrTrack {
    let source = resolve_ll_type(source_ty, named);
    match base {
        TirPtrTrack::Exact {
            root,
            path,
            pointee,
            root_ty,
        } => {
            if indices.is_empty() {
                return base.clone();
            }
            let parsed_indices: Vec<Option<u32>> =
                indices.iter().map(const_u32_index).collect();
            let result_pointee = step_gep_pointee(&source, indices, named);

            // Peel leading wrapper levels if `source` matches a leading member of `pointee`
            // (opaque pointer GEP starting directly at member 0).
            let mut base_path = path.clone();
            let mut matched_base = pointee.as_ref().map(|p| resolve_ll_type(p, named));
            if let Some(ref mut cur) = matched_base {
                for _ in 0..16 {
                    if types_same_slot_elem(cur, &source, named) {
                        break;
                    }
                    match cur.clone() {
                        LlType::Struct(members) | LlType::PackedStruct(members) if !members.is_empty() => {
                            *cur = resolve_ll_type(&members[0], named);
                            base_path.push(0);
                        }
                        LlType::Array(elem, len) if len > 0 => {
                            let resolved_elem = resolve_ll_type(&elem, named);
                            if types_same_slot_elem(&resolved_elem, &source, named) {
                                // Single-index element step directly on an array root: handled below.
                                break;
                            }
                            *cur = resolved_elem;
                            base_path.push(0);
                        }
                        _ => break,
                    }
                }
            }

            // Single-index GEP directly on an array whose element matches `source`.
            if parsed_indices.len() == 1 {
                if let Some(LlType::Array(elem, _)) = matched_base.as_ref() {
                    if types_same_slot_elem(elem, &source, named) {
                        return match parsed_indices[0] {
                            Some(k) => {
                                base_path.push(k);
                                TirPtrTrack::Exact {
                                    root: root.clone(),
                                    path: base_path,
                                    pointee: Some(resolve_ll_type(elem, named)),
                                    root_ty: root_ty.clone(),
                                }
                            }
                            None => {
                                let mut pattern: Vec<Option<u32>> =
                                    base_path.into_iter().map(Some).collect();
                                pattern.push(None);
                                TirPtrTrack::Dynamic {
                                    root: root.clone(),
                                    pattern,
                                    pointee: Some(resolve_ll_type(elem, named)),
                                }
                            }
                        };
                    }
                }
            }

            // Verify `source` is compatible with the base pointee (if known) before trusting indices;
            // byte-offset GEPs (e.g. `gep i8, ptr %arr, 8`) on aggregates become `Unknown`.
            let compatible_source = match matched_base.as_ref() {
                None | Some(LlType::Int(8)) => true,
                Some(p) => types_same_slot_elem(p, &source, named),
            };
            if !compatible_source {
                // Zero-offset bitcast-like GEP (`gep i8, ptr %p, 0`) stays at the same address,
                // while any non-zero/dynamic byte GEP can alias arbitrary slots.
                if parsed_indices.iter().all(|idx| *idx == Some(0)) {
                    return TirPtrTrack::Exact {
                        root: root.clone(),
                        path: path.clone(),
                        pointee: Some(source),
                        root_ty: root_ty.clone(),
                    };
                }
                return TirPtrTrack::Unknown(vec![root.clone()]);
            }

            // Leading index 0: descend into aggregate members.
            if parsed_indices[0] == Some(0) {
                let tail = &parsed_indices[1..];
                if tail.iter().all(Option::is_some) {
                    base_path.extend(tail.iter().flatten().copied());
                    return TirPtrTrack::Exact {
                        root: root.clone(),
                        path: base_path,
                        pointee: result_pointee,
                        root_ty: root_ty.clone(),
                    };
                }
                let mut pattern: Vec<Option<u32>> = base_path.into_iter().map(Some).collect();
                pattern.extend_from_slice(tail);
                return TirPtrTrack::Dynamic {
                    root: root.clone(),
                    pattern,
                    pointee: result_pointee,
                };
            }

            // Non-zero or dynamic leading index stepping on from a member or element already indexed.
            // A step of unknown or negative length can leave the innermost row for another one, which a path that
            // only varies its last index would not show.
            let may_leave_row = parsed_indices[0].is_none()
                && root_ty.as_ref().is_some_and(|ty| has_outer_siblings(ty, &base_path, named));
            if !base_path.is_empty() && !may_leave_row {
                match parsed_indices[0] {
                    Some(delta) => {
                        let stepped = match root_ty {
                            Some(ty) => step_path(ty, &base_path, delta, &source, named),
                            // An object of unknown type: the last index is taken to count elements.
                            None => base_path.last().and_then(|last| last.checked_add(delta)).map(|sum| {
                                let mut counted = base_path.clone();
                                *counted.last_mut().unwrap() = sum;
                                counted
                            }),
                        };
                        if let Some(mut base_path) = stepped {
                            let tail = &parsed_indices[1..];
                            if tail.iter().all(Option::is_some) {
                                base_path.extend(tail.iter().flatten().copied());
                                return TirPtrTrack::Exact {
                                    root: root.clone(),
                                    path: base_path,
                                    pointee: result_pointee,
                                    root_ty: root_ty.clone(),
                                };
                            }
                            let mut pattern: Vec<Option<u32>> =
                                base_path.into_iter().map(Some).collect();
                            pattern.extend_from_slice(tail);
                            return TirPtrTrack::Dynamic {
                                root: root.clone(),
                                pattern,
                                pointee: result_pointee,
                            };
                        }
                    }
                    None => {
                        let mut pattern: Vec<Option<u32>> =
                            base_path.into_iter().map(Some).collect();
                        if let Some(last) = pattern.last_mut() {
                            *last = None;
                        }
                        pattern.extend_from_slice(&parsed_indices[1..]);
                        return TirPtrTrack::Dynamic {
                            root: root.clone(),
                            pattern,
                            pointee: result_pointee,
                        };
                    }
                }
            }

            TirPtrTrack::Unknown(vec![root.clone()])
        }
        TirPtrTrack::Dynamic {
            root,
            pattern,
            pointee,
        } => {
            if indices.is_empty() {
                return base.clone();
            }
            let parsed_indices: Vec<Option<u32>> =
                indices.iter().map(const_u32_index).collect();
            let result_pointee = step_gep_pointee(&source, indices, named);
            let compatible = pointee
                .as_ref()
                .is_none_or(|p| types_same_slot_elem(p, &source, named));
            if compatible && parsed_indices[0] == Some(0) {
                let mut next = pattern.clone();
                next.extend_from_slice(&parsed_indices[1..]);
                return TirPtrTrack::Dynamic {
                    root: root.clone(),
                    pattern: next,
                    pointee: result_pointee,
                };
            }
            TirPtrTrack::Unknown(vec![root.clone()])
        }
        TirPtrTrack::Unknown(roots) => TirPtrTrack::Unknown(roots.clone()),
    }
}

fn resolve_ll_value_track(
    value: &LlValue,
    local_tracks: &HashMap<String, TirPtrTrack>,
    global_tracks: &HashMap<String, TirPtrTrack>,
    named: &HashMap<String, LlType>,
) -> Option<TirPtrTrack> {
    match value {
        LlValue::Local(name) => local_tracks.get(name).cloned(),
        LlValue::Global(name) => global_tracks.get(name).cloned(),
        LlValue::Gep(gep) => {
            let base = resolve_ll_value_track(&gep.base.value, local_tracks, global_tracks, named)?;
            Some(track_gep_on(&base, &gep.source_ty, &gep.indices, named))
        }
        _ => None,
    }
}

fn collect_ll_value_roots(
    value: &LlValue,
    local_tracks: &HashMap<String, TirPtrTrack>,
    global_tracks: &HashMap<String, TirPtrTrack>,
    named: &HashMap<String, LlType>,
    out: &mut HashSet<TirSlotRoot>,
) {
    if let Some(track) = resolve_ll_value_track(value, local_tracks, global_tracks, named) {
        out.extend(track.roots());
        return;
    }
    match value {
        LlValue::Vector(items) | LlValue::Array(items) | LlValue::Struct(items) => {
            for item in items {
                collect_ll_value_roots(&item.value, local_tracks, global_tracks, named, out);
            }
        }
        LlValue::Splat(item) => {
            collect_ll_value_roots(&item.value, local_tracks, global_tracks, named, out);
        }
        LlValue::Gep(gep) => {
            collect_ll_value_roots(&gep.base.value, local_tracks, global_tracks, named, out);
        }
        LlValue::IntToPtr { source, .. } => {
            collect_ll_value_roots(&source.value, local_tracks, global_tracks, named, out);
        }
        _ => {}
    }
}

/// The value an `extractvalue` reads, when an `insertvalue` of the same function put it there: a struct of pointers
/// passed by value (MPS hands its buffer table to every helper this way) is taken apart again field by field.
pub(in crate::native) fn extracted_value(extract: &TirInst, aggregates: &HashMap<&str, &TirInst>) -> Option<LlValue> {
    let mut path = extract.aggregate_indices().clone()?;
    let mut value = extract.operands.first()?.as_typed_value()?.value;
    let mut seen = HashSet::default();
    while !path.is_empty() {
        let LlValue::Local(name) = &value else { return None };
        let inst = *aggregates.get(name.as_str())?;
        if !seen.insert(inst.result.as_deref()?) {
            return None;
        }
        if matches!(inst.opcode, TirOpcode::Bitcast | TirOpcode::AddrSpaceCast
            | TirOpcode::Freeze | TirOpcode::Metal2VulkanInlineParameter)
        {
            value = inst.operands.first()?.as_typed_value()?.value;
            continue;
        }
        let at = inst.aggregate_indices().as_ref()?;
        let operand = if inst.opcode == TirOpcode::ExtractValue {
            path.splice(0..0, at.iter().copied());
            0
        } else if path.starts_with(at) {
            path.drain(..at.len());
            1
        } else if at.starts_with(&path) {
            return None;
        } else {
            0
        };
        value = inst.operands.get(operand)?.as_typed_value()?.value;
    }
    Some(value)
}

pub(in crate::native) type SlotParams = HashMap<String, Vec<bool>>;

fn reads_only(params: &SlotParams, call: &LlCall, i: usize) -> bool {
    if call.callee.starts_with("llvm.memcpy.") {
        return i == 1;
    }
    params.get(&call.callee).is_some_and(|flags| {
        flags.len() == call.args.len() && flags[i] && matches!(call.args[i].ty, LlType::Ptr(_))
    })
}

/// Prove read-only parameters bottom up. Cycles and missing bodies never supply a proof.
pub(in crate::native) fn readonly_slot_params(functions: &[LlFunction]) -> SlotParams {
    let index: HashMap<_, _> = functions.iter().enumerate().map(|(i, f)| (&f.name, i)).collect();
    let mut callers = vec![Vec::new(); functions.len()];
    let mut pending = vec![0usize; functions.len()];
    let mut ready = Vec::new();
    let mut params = SlotParams::default();
    for (i, f) in functions.iter().enumerate() {
        params.insert(f.name.clone(), Vec::new());
        for call in f.carrier_insts().filter_map(|inst| inst.call().as_deref()) {
            if let Some(&callee) = index.get(&call.callee) {
                callers[callee].push(i);
                pending[i] += 1;
            }
        }
        if pending[i] == 0 {
            ready.push(i);
        }
    }
    while let Some(i) = ready.pop() {
        for &caller in &callers[i] {
            pending[caller] -= 1;
            if pending[caller] == 0 {
                ready.push(caller);
            }
        }
        let f = &functions[i];
        if !callers[i].is_empty() && !f.blocks.is_empty() {
            if let Some(flags) = readonly_params_in_body(f, &params) {
                params.insert(f.name.clone(), flags);
            }
        }
    }
    params
}

fn readonly_params_in_body(f: &LlFunction, params: &SlotParams) -> Option<Vec<bool>> {
    let mut derived = HashMap::default();
    let mut unsafe_uses = HashSet::default();
    for block in &f.blocks {
        let block = block.typed.as_deref()?;
        if let TirTerminator::Ret(_) = &block.terminator {
            match &block.ret {
                RetEmit::Value(v) => collect_llvalue_locals(&v.value, &mut unsafe_uses),
                RetEmit::Void => {}
                RetEmit::FromText => return None,
            }
        }
        for inst in &block.insts {
            if inst.operands.iter().any(|op| matches!(op, TirOperand::Unresolved)) {
                return None;
            }
            match inst.opcode {
                TirOpcode::Load if inst.load().is_some() => {}
                TirOpcode::ICmp => {}
                TirOpcode::GetElementPtr | TirOpcode::Bitcast | TirOpcode::AddrSpaceCast
                | TirOpcode::Freeze | TirOpcode::Select | TirOpcode::Phi
                    if matches!(inst.result_ty, Some(LlType::Ptr(_))) => {
                    derived.insert(inst.result.as_deref()?, inst);
                }
                TirOpcode::Call | TirOpcode::Tail | TirOpcode::MustTail | TirOpcode::NoTail => {
                    let call = inst.call().as_deref()?;
                    for (i, arg) in call.args.iter().enumerate() {
                        if !reads_only(params, call, i) {
                            collect_llvalue_locals(&arg.value, &mut unsafe_uses);
                        }
                    }
                }
                TirOpcode::Other(_) => return None,
                _ => inst.visit_uses(|name| { unsafe_uses.insert(name.to_owned()); }),
            }
        }
    }
    // Walk back from writes and escapes, including through loop phis. A load ends the chain.
    let mut work: Vec<_> = unsafe_uses.iter().cloned().collect();
    while let Some(name) = work.pop() {
        if let Some(inst) = derived.get(name.as_str()) {
            inst.visit_uses(|src| {
                if unsafe_uses.insert(src.to_owned()) {
                    work.push(src.to_owned());
                }
            });
        }
    }
    Some(f.params.iter().map(|(name, ty)| {
        matches!(ty, LlType::Ptr(_)) && !unsafe_uses.contains(name)
    }).collect())
}

/// `p = phi [x, ..], [p, ..]` is x. The emitter takes a pointer phi's buffer from the incoming values it knows, and
/// one that is still to come through such a phi kept the wrong buffer.
pub(in crate::native) fn fold_self_phis(f: &mut LlFunction) {
    loop {
        let found = f.carrier_insts().find_map(|inst| {
            let name = inst.result.as_deref()?;
            let (ty, incoming) = inst.phi_incoming().as_ref()?;
            let is_self = |value: &LlValue| matches!(value, LlValue::Local(local) if local == name);
            let mut others = incoming.iter().map(|(value, _)| value).filter(|value| !is_self(value));
            let first = others.next()?;
            (incoming.iter().any(|(value, _)| is_self(value)) && others.all(|value| value == first))
                .then(|| (name.to_string(), TypedValue { ty: ty.clone(), value: first.clone() }))
        });
        let Some((name, value)) = found else { return };
        if f.blocks.iter().any(|block| block.typed.is_none()) {
            return;
        }
        let substitutions = crate::fxhash::map_from([(name.clone(), value)]);
        for block in &mut f.blocks {
            let typed = block.typed_mut().unwrap();
            typed.insts.retain(|inst| inst.result.as_deref() != Some(name.as_str()));
            typed.substitute_values(&substitutions);
        }
    }
}

/// Resolve one level before pointee inference, so both later slot analyses see the original GEP base.
pub(in crate::native) fn forward_stack_reloads(f: &mut LlFunction, types: &HashMap<String, LlType>) {
    if !f.carrier_insts().any(|i| i.load().as_ref().is_some_and(|l| l.result_ty == LlType::Ptr(0))) {
        return;
    }
    let Some(blocks) = f.blocks.iter().map(|b| b.typed.as_deref()).collect::<Option<Vec<_>>>()
    else { return };
    let mut slots = analyze_tir_local_pointer_slots(
        &blocks, &f.params, None, types, &HashMap::default(), &HashMap::default(),
        &SlotParams::default(), false,
    );
    if slots.stack_reloads.is_empty() { return; }
    // A partial alias through a merge or an aggregate could hide another store to the holder.
    let mut aliased = HashSet::default();
    for inst in f.carrier_insts().filter(|i| i.load().is_none() && i.store().is_none()) {
        inst.visit_uses(|n| { aliased.insert(n.to_owned()); });
    }
    slots.stack_reloads.retain(|k, _| matches!(&slots.const_load_ids[k].1,
        TirSlotRoot::Local(h) if !aliased.contains(h)));
    for block in &mut f.blocks {
        block.typed_mut().unwrap().substitute_values(&slots.stack_reloads);
    }
}

fn copy_slots(
    module: &LlModule, ty: &LlType, bytes: u64, source: &TirSlotRoot, root: &TirSlotRoot,
    path: &mut Vec<u32>, events: &mut Vec<SlotEvent<TirSlotRoot, TypedValue>>,
    remaining: &mut usize,
) -> Option<()> {
    // Nested arrays multiply the number of fields. Discard the entire copy plan on overflow.
    *remaining = remaining.checked_sub(1)?;
    let mut offset = 0;
    let mut field = |index, member: &LlType| {
        let (size, align) = module.native_memcpy_type_size_align(member)?;
        offset = round_up_u64(offset, align);
        if offset < bytes {
            path.push(index);
            copy_slots(module, member, bytes - offset, source, root, path, events, remaining)?;
            path.pop();
        }
        offset = offset.checked_add(size)?;
        Some(offset < bytes)
    };
    match ty {
        LlType::Struct(fields) => {
            for (i, member) in fields.iter().enumerate() {
                if !field(i as u32, member)? { break; }
            }
        }
        LlType::Array(elem, count) if module.type_contains_pointer(elem) => {
            for i in 0..*count {
                if !field(i, elem)? { break; }
            }
        }
        LlType::Ptr(_) if bytes >= module.native_memcpy_type_size_align(ty)?.0 => {
            events.push(SlotEvent::Copy { root: root.clone(), source: source.clone(), slot: path.clone() });
        }
        _ => events.push(SlotEvent::ClobberSlot { root: root.clone(), slot: path.clone() }),
    }
    Some(())
}

pub(in crate::native) fn analyze_tir_local_pointer_slots<B: AsRef<TirBlock>>(
    blocks: &[B],
    params: &[(String, LlType)],
    module: Option<&LlModule>,
    named_types: &HashMap<String, LlType>,
    pointer_pointees: &HashMap<String, LlType>,
    local_alloca_pointees: &HashMap<String, LlType>,
    slot_params: &SlotParams,
    descend_array_first_field_on_store: bool,
) -> TirSlotReaching {
    let mut out = TirSlotReaching::default();
    if blocks.is_empty() {
        return out;
    }

    let mut label_to_idx: HashMap<&str, usize> = HashMap::default();
    for (idx, block) in blocks.iter().enumerate() {
        label_to_idx.insert(block.as_ref().label.as_str(), idx);
    }
    let successors: Vec<Vec<usize>> = blocks
        .iter()
        .map(|block| {
            let mut succs = Vec::new();
            for name in block.as_ref().terminator.successors() {
                if let Some(&idx) = label_to_idx.get(name) {
                    if !succs.contains(&idx) {
                        succs.push(idx);
                    }
                }
            }
            succs
        })
        .collect();

    // Seed local roots: Function allocas, Ptr(0) params, and Private globals (addrspace != 3).
    let mut local_tracks: HashMap<String, TirPtrTrack> = HashMap::default();
    let mut global_tracks: HashMap<String, TirPtrTrack> = HashMap::default();
    for (name, ty) in params {
        if matches!(resolve_ll_type(ty, named_types), LlType::Ptr(0)) {
            let pointee = pointer_pointees
                .get(name)
                .map(|t| resolve_ll_type(t, named_types));
            local_tracks.insert(
                name.clone(),
                TirPtrTrack::Exact {
                    root: TirSlotRoot::Local(name.clone()),
                    path: Vec::new(),
                    root_ty: pointee.clone(),
                    pointee,
                },
            );
        }
    }
    for global in module.into_iter().flat_map(|m| &m.globals) {
        if global.addrspace != 3 {
            let pointee = pointer_pointees
                .get(&global.name)
                .unwrap_or(&global.ty);
            global_tracks.insert(
                global.name.clone(),
                TirPtrTrack::Exact {
                    root: TirSlotRoot::Global(global.name.clone()),
                    path: Vec::new(),
                    pointee: Some(resolve_ll_type(pointee, named_types)),
                    root_ty: Some(resolve_ll_type(pointee, named_types)),
                },
            );
        }
    }
    for block in blocks {
        for inst in &block.as_ref().insts {
            if inst.opcode == TirOpcode::Alloca {
                if let Some(result) = inst.result.as_ref() {
                    let pointee = local_alloca_pointees
                        .get(result)
                        .or_else(|| pointer_pointees.get(result))
                        .or_else(|| inst.alloca_ty().as_ref())
                        .map(|t| resolve_ll_type(t, named_types));
                    local_tracks.insert(
                        result.clone(),
                        TirPtrTrack::Exact {
                            root: TirSlotRoot::Local(result.clone()),
                            path: Vec::new(),
                            root_ty: pointee.clone(),
                            pointee,
                        },
                    );
                }
            }
        }
    }

    let aggregates: HashMap<&str, &TirInst> = blocks
        .iter()
        .flat_map(|block| &block.as_ref().insts)
        .filter(|inst| matches!(inst.opcode, TirOpcode::InsertValue | TirOpcode::ExtractValue))
        .filter_map(|inst| Some((inst.result.as_deref()?, inst)))
        .collect();

    // Propagate pointer derivations (GEP, bitcast/addrspacecast/freeze/inline_param, extractvalue, select, phi) to
    // fixpoint.
    let mut changed = true;
    while changed {
        changed = false;
        for block in blocks {
            for inst in &block.as_ref().insts {
                let Some(result) = inst.result.as_ref() else {
                    continue;
                };
                let derived = match inst.opcode {
                    TirOpcode::GetElementPtr => inst.gep().as_deref().and_then(|gep| {
                        let base = resolve_ll_value_track(
                            &gep.base.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                        )?;
                        Some(track_gep_on(&base, &gep.source_ty, &gep.indices, named_types))
                    }),
                    TirOpcode::Bitcast
                    | TirOpcode::AddrSpaceCast
                    | TirOpcode::Freeze
                    | TirOpcode::Metal2VulkanInlineParameter => inst
                        .operands
                        .first()
                        .and_then(TirOperand::as_typed_value)
                        .and_then(|tv| {
                            resolve_ll_value_track(
                                &tv.value,
                                &local_tracks,
                                &global_tracks,
                                named_types,
                            )
                        }),
                    TirOpcode::ExtractValue => extracted_value(inst, &aggregates).and_then(|value| {
                        resolve_ll_value_track(&value, &local_tracks, &global_tracks, named_types)
                    }),
                    TirOpcode::Select => inst.select_arms().as_deref().and_then(|(t, f)| {
                        let mut arms = Vec::new();
                        if let Some(tr) = resolve_ll_value_track(
                            &t.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                        ) {
                            arms.push(tr);
                        }
                        if let Some(tr) = resolve_ll_value_track(
                            &f.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                        ) {
                            arms.push(tr);
                        }
                        merge_tir_tracks(&arms)
                    }),
                    TirOpcode::Phi => inst.phi_values().and_then(|values| {
                        let mut arms = Vec::new();
                        for val in values {
                            if let Some(tr) = resolve_ll_value_track(
                                val,
                                &local_tracks,
                                &global_tracks,
                                named_types,
                            ) {
                                arms.push(tr);
                            }
                        }
                        merge_tir_tracks(&arms)
                    }),
                    _ => None,
                };
                if let Some(track) = derived {
                    if local_tracks.get(result) != Some(&track) {
                        local_tracks.insert(result.clone(), track);
                        changed = true;
                    }
                }
            }
        }
    }

    // Collect roots whose address escapes (passed to calls, converted to int, or stored as a value).
    let mut escaped_roots = HashSet::default();
    for block in blocks {
        for inst in &block.as_ref().insts {
            if inst.void_call_line().as_deref().is_some_and(is_ignored_call_line) {
                continue;
            }
            match inst.opcode {
                TirOpcode::Store => {
                    if let Some((object, _ptr)) = inst.store().as_deref() {
                        collect_ll_value_roots(
                            &object.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                            &mut escaped_roots,
                        );
                    } else if let Some(object) =
                        inst.operands.first().and_then(TirOperand::as_typed_value)
                    {
                        collect_ll_value_roots(
                            &object.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                            &mut escaped_roots,
                        );
                    }
                }
                TirOpcode::PtrToInt => {
                    if let Some(src) = inst.operands.first().and_then(TirOperand::as_typed_value) {
                        collect_ll_value_roots(
                            &src.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                            &mut escaped_roots,
                        );
                    }
                }
                TirOpcode::Call | TirOpcode::Tail | TirOpcode::MustTail | TirOpcode::NoTail => {
                    if let Some(call) = inst.call().as_deref() {
                        if call.callee.starts_with("llvm.lifetime.")
                            || call.callee.starts_with("llvm.dbg.")
                            || call.callee.starts_with("llvm.assume")
                            || call.callee.starts_with("llvm.memcpy.")
                            || call.callee.starts_with("llvm.memmove.")
                            || call.callee.starts_with("llvm.memset.")
                        {
                            continue;
                        }
                        for (i, arg) in call.args.iter().enumerate() {
                            if reads_only(slot_params, call, i) {
                                continue;
                            }
                            collect_ll_value_roots(
                                &arg.value,
                                &local_tracks,
                                &global_tracks,
                                named_types,
                                &mut escaped_roots,
                            );
                        }
                    } else {
                        inst.visit_uses(|name| {
                            if let Some(track) = local_tracks.get(name) {
                                escaped_roots.extend(track.roots());
                            }
                        });
                    }
                }
                _ => {}
            }
        }
    }

    let allocas: HashMap<_, _> = blocks.iter().flat_map(|b| &b.as_ref().insts)
        .filter(|inst| inst.opcode == TirOpcode::Alloca)
        .filter_map(|inst| Some((inst.result.as_deref()?, inst.alloca_ty().as_ref()?)))
        .collect();
    // The SSA result is a snapshot at the load, even if the source changes before the store.
    let snapshots: HashMap<_, _> = blocks.iter().flat_map(|b| &b.as_ref().insts)
        .filter_map(|inst| {
            let module = module?;
            let load = inst.load().as_deref()?;
            let LlValue::Local(src) = &load.ptr.value else { return None };
            let ty = *allocas.get(src.as_str())?;
            if ty != &load.result_ty || !module.type_contains_pointer(ty) {
                return None;
            }
            Some((inst.result.as_deref()?, ty))
        })
        .collect();
    let slot_type = |name: &str| allocas.get(name).or_else(|| snapshots.get(name)).copied();
    let struct_copy = |dst: &LlValue, src: &LlValue, bytes: Option<u64>| {
        // The parser's early holder pass has no module layout yet. Keep its conservative clobber.
        let module = module?;
        let (LlValue::Local(dst), LlValue::Local(src)) = (dst, src) else { return None };
        let ty = slot_type(src)?;
        if ty != slot_type(dst)? || !module.type_contains_pointer(ty) {
            return None;
        }
        let ty = module.resolve_known_type(ty);
        let size = module.native_memcpy_type_size_align(&ty)?.0;
        let bytes = bytes.unwrap_or(size);
        if !matches!(ty, LlType::Struct(_) | LlType::Array(_, _)) || bytes > size {
            return None;
        }
        let mut events = Vec::new();
        copy_slots(module, &ty, bytes, &TirSlotRoot::Local(src.clone()),
            &TirSlotRoot::Local(dst.clone()), &mut Vec::new(), &mut events, &mut 4096)?;
        Some(events)
    };

    let mut block_events: Vec<Vec<SlotEvent<TirSlotRoot, TypedValue>>> =
        vec![Vec::new(); blocks.len()];
    let mut next_query_id: usize = 0;

    for (block_idx, block) in blocks.iter().enumerate() {
        let events = &mut block_events[block_idx];
        for inst in &block.as_ref().insts {
            if inst.void_call_line().as_deref().is_some_and(is_ignored_call_line) {
                continue;
            }
            match inst.opcode {
                TirOpcode::Store => {
                    let pair = inst.store().as_deref().cloned().or_else(|| {
                        let a = inst.operands.first().and_then(TirOperand::as_typed_value)?;
                        let b = inst.operands.get(1).and_then(TirOperand::as_typed_value)?;
                        Some((a, b))
                    });
                    let Some((object, ptr)) = pair else {
                        continue;
                    };
                    let object_ty = resolve_ll_type(&object.ty, named_types);
                    if matches!(object_ty, LlType::Struct(_)) {
                        if let Some(copies) = struct_copy(&ptr.value, &object.value, None) {
                            events.extend(copies);
                            continue;
                        }
                    }
                    let ptr_ty = resolve_ll_type(&ptr.ty, named_types);
                    let track = resolve_ll_value_track(
                        &ptr.value,
                        &local_tracks,
                        &global_tracks,
                        named_types,
                    );
                    match track {
                        Some(TirPtrTrack::Exact {
                            root,
                            path,
                            pointee,
                            ..
                        }) => {
                            if matches!(object_ty, LlType::Ptr(_)) {
                                let target_slot = match pointee.as_ref() {
                                    Some(p) if is_local_pointer_slot_pointee(p) => Some(path.clone()),
                                    Some(p) => first_field_pointer_leaf_path(
                                        p,
                                        named_types,
                                        descend_array_first_field_on_store,
                                    )
                                    .map(|extra| {
                                        let mut full = path.clone();
                                        full.extend(extra);
                                        full
                                    }),
                                    None => Some(path.clone()),
                                };
                                if let Some(slot) = target_slot {
                                    out.slots_with_local_store.insert((root.clone(), slot.clone()));
                                    out.roots_with_local_store.insert(root.clone());
                                    out.pointer_stores.insert((root.clone(), slot.clone()));
                                    events.push(SlotEvent::Store {
                                        root,
                                        slot,
                                        value: object,
                                    });
                                } else {
                                    out.slots_with_local_store.insert((root.clone(), path.clone()));
                                    events.push(SlotEvent::ClobberSlot { root, slot: path });
                                }
                            } else {
                                out.slots_with_local_store.insert((root.clone(), path.clone()));
                                events.push(SlotEvent::ClobberSlot { root, slot: path });
                            }
                        }
                        Some(TirPtrTrack::Dynamic { root, .. }) => {
                            out.roots_with_non_bodied_write.insert(root.clone());
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                        Some(TirPtrTrack::Unknown(roots)) => {
                            for root in roots {
                                out.roots_with_non_bodied_write.insert(root.clone());
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        }
                        None => {
                            if matches!(ptr_ty, LlType::Ptr(0)) {
                                for root in &escaped_roots {
                                    out.roots_with_non_bodied_write.insert(root.clone());
                                    events.push(SlotEvent::UnknownWrite { root: root.clone() });
                                }
                            }
                        }
                    }
                }
                TirOpcode::Load => {
                    let Some(result_name) = inst.result.as_ref() else {
                        continue;
                    };
                    let (result_ty, ptr) = if let Some(load) = inst.load().as_deref() {
                        (resolve_ll_type(&load.result_ty, named_types), load.ptr.clone())
                    } else if let (Some(rty), Some(ptr_tv)) = (
                        inst.result_ty.as_ref(),
                        inst.operands.first().and_then(TirOperand::as_typed_value),
                    ) {
                        (resolve_ll_type(rty, named_types), ptr_tv)
                    } else {
                        continue;
                    };
                    if matches!(result_ty, LlType::Struct(_)) {
                        let snapshot = LlValue::Local(result_name.clone());
                        if let Some(copies) = struct_copy(&snapshot, &ptr.value, None) {
                            events.extend(copies);
                        }
                    }
                    if !matches!(result_ty, LlType::Ptr(_)) {
                        continue;
                    }
                    let track = resolve_ll_value_track(
                        &ptr.value,
                        &local_tracks,
                        &global_tracks,
                        named_types,
                    );
                    match track {
                        Some(TirPtrTrack::Exact {
                            root,
                            path,
                            pointee,
                            ..
                        }) => {
                            let slot = match pointee.as_ref() {
                                Some(p) if is_local_pointer_slot_pointee(p) => path,
                                Some(p) => {
                                    if let Some(extra) =
                                        first_pointer_access_leaf_path(p, named_types)
                                    {
                                        let mut full = path;
                                        full.extend(extra);
                                        full
                                    } else {
                                        path
                                    }
                                }
                                None => path,
                            };
                            let id = next_query_id;
                            next_query_id += 1;
                            out.local_pointer_load_types
                                .insert(result_name.clone(), result_ty);
                            out.const_load_ids
                                .insert(result_name.clone(), (id, root.clone(), slot.clone()));
                            events.push(SlotEvent::Load { id, root, slot });
                        }
                        Some(TirPtrTrack::Dynamic {
                            root,
                            mut pattern,
                            pointee,
                        }) => {
                            if let Some(p) = pointee.as_ref() {
                                if !is_local_pointer_slot_pointee(p) {
                                    if let Some(extra) =
                                        first_pointer_access_leaf_path(p, named_types)
                                    {
                                        pattern.extend(extra.into_iter().map(Some));
                                    }
                                }
                            }
                            let id = next_query_id;
                            next_query_id += 1;
                            out.local_pointer_load_types
                                .insert(result_name.clone(), result_ty);
                            out.dynamic_load_ids
                                .insert(result_name.clone(), (id, root.clone()));
                            events.push(SlotEvent::DynamicLoad { id, root, pattern });
                        }
                        Some(TirPtrTrack::Unknown(roots)) => {
                            let id = next_query_id;
                            next_query_id += 1;
                            out.local_pointer_load_types
                                .insert(result_name.clone(), result_ty);
                            out.unknown_local_pointer_loads
                                .insert(result_name.clone(), (id, roots));
                        }
                        None => {}
                    }
                }
                TirOpcode::AtomicRmw | TirOpcode::CmpXchg => {
                    if let Some(ptr) = inst.operands.first().and_then(TirOperand::as_typed_value) {
                        if let Some(track) = resolve_ll_value_track(
                            &ptr.value,
                            &local_tracks,
                            &global_tracks,
                            named_types,
                        ) {
                            for root in track.roots() {
                                out.roots_with_non_bodied_write.insert(root.clone());
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        } else if matches!(resolve_ll_type(&ptr.ty, named_types), LlType::Ptr(0)) {
                            for root in &escaped_roots {
                                out.roots_with_non_bodied_write.insert(root.clone());
                                events.push(SlotEvent::UnknownWrite { root: root.clone() });
                            }
                        }
                    }
                }
                TirOpcode::Call | TirOpcode::Tail | TirOpcode::MustTail | TirOpcode::NoTail => {
                    if let Some(call) = inst.call().as_deref() {
                        if call.callee.starts_with("llvm.lifetime.")
                            || call.callee.starts_with("llvm.dbg.")
                            || call.callee.starts_with("llvm.assume")
                        {
                            continue;
                        }
                        if call.callee.starts_with("llvm.memcpy.") {
                            if let [dst, src, len, _] = call.args.as_slice() {
                                if let Some(copies) = const_u32_index(len)
                                    .and_then(|n| struct_copy(&dst.value, &src.value, Some(u64::from(n))))
                                {
                                    events.extend(copies);
                                    continue;
                                }
                            }
                        }
                        if call.callee.starts_with("llvm.memcpy.")
                            || call.callee.starts_with("llvm.memmove.")
                            || call.callee.starts_with("llvm.memset.")
                        {
                            if let Some(dst) = call.args.first() {
                                let mut dst_roots = HashSet::default();
                                collect_ll_value_roots(
                                    &dst.value,
                                    &local_tracks,
                                    &global_tracks,
                                    named_types,
                                    &mut dst_roots,
                                );
                                if !dst_roots.is_empty() {
                                    for root in dst_roots {
                                        out.roots_with_non_bodied_write.insert(root.clone());
                                        events.push(SlotEvent::UnknownWrite { root });
                                    }
                                } else if matches!(
                                    resolve_ll_type(&dst.ty, named_types),
                                    LlType::Ptr(0)
                                ) {
                                    for root in &escaped_roots {
                                        out.roots_with_non_bodied_write.insert(root.clone());
                                        events.push(SlotEvent::UnknownWrite { root: root.clone() });
                                    }
                                }
                            }
                            continue;
                        }
                        let is_bodied = slot_params.contains_key(&call.callee);
                        let mut arg_roots = HashSet::default();
                        for (i, arg) in call.args.iter().enumerate() {
                            if reads_only(slot_params, call, i) {
                                continue;
                            }
                            collect_ll_value_roots(
                                &arg.value,
                                &local_tracks,
                                &global_tracks,
                                named_types,
                                &mut arg_roots,
                            );
                        }
                        for root in arg_roots {
                            if is_bodied {
                                out.roots_with_bodied_call.insert(root.clone());
                            } else {
                                out.roots_with_non_bodied_write.insert(root.clone());
                            }
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                    } else {
                        let mut used_roots = Vec::new();
                        inst.visit_uses(|name| {
                            if let Some(track) = local_tracks.get(name) {
                                for r in track.roots() {
                                    if !used_roots.contains(&r) {
                                        used_roots.push(r);
                                    }
                                }
                            }
                        });
                        for root in used_roots {
                            out.roots_with_non_bodied_write.insert(root.clone());
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                    }
                }
                _ => {
                    if let Some(line) = inst.void_call_line().as_deref() {
                        if !is_ignored_call_line(line) {
                            let mut used_roots = Vec::new();
                            inst.visit_uses(|name| {
                                if let Some(track) = local_tracks.get(name) {
                                    for r in track.roots() {
                                        if !used_roots.contains(&r) {
                                            used_roots.push(r);
                                        }
                                    }
                                }
                            });
                            for root in used_roots {
                                out.roots_with_non_bodied_write.insert(root.clone());
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        }
                    }
                }
            }
        }
    }

    out.analysis = analyze_slot_reaching(&successors, &block_events, |root, value| {
        matches!(root, TirSlotRoot::Local(name) if allocas.contains_key(name.as_str()))
            && match &value.value {
                LlValue::Local(name) => params.iter().any(|(param, _)| param == name),
                LlValue::Global(_) | LlValue::Zero | LlValue::Undef => true,
                _ => false,
            }
    });
    for (name, (id, root, _)) in &out.const_load_ids {
        if out.local_pointer_load_types[name] != LlType::Ptr(0) || escaped_roots.contains(root)
            || !matches!(root, TirSlotRoot::Local(h) if allocas.contains_key(h.as_str()))
        {
            continue;
        }
        let Some(SlotLoadResult::Unique(value)) = out.analysis.loads.get(id) else { continue };
        let LlValue::Local(src) = &value.value else { continue };
        if value.ty == LlType::Ptr(0) && matches!(local_tracks.get(src),
            Some(TirPtrTrack::Exact { root: TirSlotRoot::Local(s), .. }) if allocas.contains_key(s.as_str()))
        {
            out.stack_reloads.insert(name.clone(), value.clone());
        }
    }
    for &(id, _) in out.unknown_local_pointer_loads.values() {
        out.analysis.loads.insert(id, SlotLoadResult::Ambiguous);
        out.analysis
            .dynamic_loads
            .insert(id, DynamicLoadResult::Ambiguous);
    }
    out
}

/// Computes which `llvm.memcpy` into a local aggregate uniquely reaches a later `llvm.memcpy`
/// reading that aggregate back out (for preserving raw struct padding words without using
/// non-dominating or overwritten shadow words across branches, loops, or clobbering calls/stores).
pub(in crate::native) fn analyze_tir_raw_memcpy_shadows<B: AsRef<TirBlock>>(
    blocks: &[B],
    named_types: &HashMap<String, LlType>,
    pointer_pointees: &HashMap<String, LlType>,
    local_alloca_pointees: &HashMap<String, LlType>,
) -> HashMap<(usize, usize), (usize, usize)> {
    let mut result = HashMap::default();
    if blocks.is_empty() {
        return result;
    }

    let has_memcpy = blocks.iter().any(|block| {
        block.as_ref().insts.iter().any(|inst| {
            inst.call()
                .as_deref()
                .is_some_and(|call| call.callee.starts_with("llvm.memcpy."))
        })
    });
    if !has_memcpy {
        return result;
    }

    let mut label_to_idx: HashMap<&str, usize> = HashMap::default();
    for (idx, block) in blocks.iter().enumerate() {
        label_to_idx.insert(block.as_ref().label.as_str(), idx);
    }
    let successors: Vec<Vec<usize>> = blocks
        .iter()
        .map(|block| {
            let mut succs = Vec::new();
            for name in block.as_ref().terminator.successors() {
                if let Some(&idx) = label_to_idx.get(name) {
                    if !succs.contains(&idx) {
                        succs.push(idx);
                    }
                }
            }
            succs
        })
        .collect();

    let mut local_tracks: HashMap<String, TirPtrTrack> = HashMap::default();
    let empty_globals: HashMap<String, TirPtrTrack> = HashMap::default();
    for block in blocks {
        for inst in &block.as_ref().insts {
            if inst.opcode == TirOpcode::Alloca {
                if let Some(name) = inst.result.as_ref() {
                    let pointee = local_alloca_pointees
                        .get(name)
                        .or_else(|| pointer_pointees.get(name))
                        .or_else(|| inst.alloca_ty().as_ref())
                        .map(|t| resolve_ll_type(t, named_types));
                    local_tracks.insert(
                        name.clone(),
                        TirPtrTrack::Exact {
                            root: TirSlotRoot::Local(name.clone()),
                            path: Vec::new(),
                            root_ty: pointee.clone(),
                            pointee,
                        },
                    );
                }
            }
        }
    }

    let mut changed = true;
    while changed {
        changed = false;
        for block in blocks {
            for inst in &block.as_ref().insts {
                let Some(name) = inst.result.as_ref() else {
                    continue;
                };
                let derived = match inst.opcode {
                    TirOpcode::GetElementPtr => inst.gep().as_deref().and_then(|gep| {
                        let base = resolve_ll_value_track(
                            &gep.base.value,
                            &local_tracks,
                            &empty_globals,
                            named_types,
                        )?;
                        Some(track_gep_on(&base, &gep.source_ty, &gep.indices, named_types))
                    }),
                    TirOpcode::Bitcast
                    | TirOpcode::AddrSpaceCast
                    | TirOpcode::Freeze
                    | TirOpcode::Metal2VulkanInlineParameter => inst
                        .operands
                        .first()
                        .and_then(TirOperand::as_typed_value)
                        .and_then(|tv| {
                            resolve_ll_value_track(
                                &tv.value,
                                &local_tracks,
                                &empty_globals,
                                named_types,
                            )
                        }),
                    TirOpcode::Select => inst.select_arms().as_deref().and_then(|(t, f)| {
                        let mut arms = Vec::new();
                        if let Some(tr) = resolve_ll_value_track(
                            &t.value,
                            &local_tracks,
                            &empty_globals,
                            named_types,
                        ) {
                            arms.push(tr);
                        }
                        if let Some(tr) = resolve_ll_value_track(
                            &f.value,
                            &local_tracks,
                            &empty_globals,
                            named_types,
                        ) {
                            arms.push(tr);
                        }
                        merge_tir_tracks(&arms)
                    }),
                    TirOpcode::Phi => inst.phi_values().and_then(|values| {
                        let mut arms = Vec::new();
                        for val in values {
                            if let Some(tr) = resolve_ll_value_track(
                                val,
                                &local_tracks,
                                &empty_globals,
                                named_types,
                            ) {
                                arms.push(tr);
                            }
                        }
                        merge_tir_tracks(&arms)
                    }),
                    _ => None,
                };
                if let Some(track) = derived {
                    if local_tracks.get(name) != Some(&track) {
                        local_tracks.insert(name.clone(), track);
                        changed = true;
                    }
                }
            }
        }
    }

    let mut block_events: Vec<Vec<SlotEvent<String, (usize, usize)>>> =
        vec![Vec::new(); blocks.len()];
    let mut load_sites: Vec<(usize, usize)> = Vec::new();

    for (block_idx, block) in blocks.iter().enumerate() {
        let events = &mut block_events[block_idx];
        for (inst_idx, inst) in block.as_ref().insts.iter().enumerate() {
            if inst.void_call_line().as_deref().is_some_and(is_ignored_call_line) {
                continue;
            }
            match inst.opcode {
                TirOpcode::Store => {
                    let pair = inst.store().as_deref().cloned().or_else(|| {
                        let a = inst.operands.first().and_then(TirOperand::as_typed_value)?;
                        let b = inst.operands.get(1).and_then(TirOperand::as_typed_value)?;
                        Some((a, b))
                    });
                    let Some((_, ptr)) = pair else {
                        continue;
                    };
                    match resolve_ll_value_track(&ptr.value, &local_tracks, &empty_globals, named_types) {
                        // A whole-object store or dynamic/byte-offset store can overwrite struct padding.
                        Some(TirPtrTrack::Exact {
                            root: TirSlotRoot::Local(root),
                            path,
                            ..
                        }) if path.is_empty() => {
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                        Some(TirPtrTrack::Dynamic {
                            root: TirSlotRoot::Local(root),
                            ..
                        }) => {
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                        Some(TirPtrTrack::Unknown(roots)) => {
                            for root in roots {
                                if let TirSlotRoot::Local(root) = root {
                                    events.push(SlotEvent::UnknownWrite { root });
                                }
                            }
                        }
                        _ => {}
                    }
                }
                TirOpcode::AtomicRmw | TirOpcode::CmpXchg => {
                    if let Some(ptr) = inst.operands.first().and_then(TirOperand::as_typed_value) {
                        if let Some(track) = resolve_ll_value_track(
                            &ptr.value,
                            &local_tracks,
                            &empty_globals,
                            named_types,
                        ) {
                            for root in track.roots() {
                                if let TirSlotRoot::Local(root) = root {
                                    events.push(SlotEvent::UnknownWrite { root });
                                }
                            }
                        }
                    }
                }
                TirOpcode::Call | TirOpcode::Tail | TirOpcode::MustTail | TirOpcode::NoTail => {
                    if let Some(call) = inst.call().as_deref() {
                        if call.callee.starts_with("llvm.lifetime.")
                            || call.callee.starts_with("llvm.dbg.")
                            || call.callee.starts_with("llvm.assume")
                        {
                            continue;
                        }
                        if call.callee.starts_with("llvm.memcpy.") {
                            if let Some(src) = call.args.get(1) {
                                if let Some(TirPtrTrack::Exact {
                                    root: TirSlotRoot::Local(root),
                                    path,
                                    ..
                                }) = resolve_ll_value_track(
                                    &src.value,
                                    &local_tracks,
                                    &empty_globals,
                                    named_types,
                                ) {
                                    if path.is_empty() {
                                        let id = load_sites.len();
                                        load_sites.push((block_idx, inst_idx));
                                        events.push(SlotEvent::Load {
                                            id,
                                            root,
                                            slot: Vec::new(),
                                        });
                                    }
                                }
                            }
                            if let Some(dst) = call.args.first() {
                                let src_is_nonlocal = call.args.get(1).is_some_and(|src| {
                                    matches!(
                                        resolve_ll_type(&src.ty, named_types),
                                        LlType::Ptr(1 | 2 | 3)
                                    )
                                });
                                match resolve_ll_value_track(
                                    &dst.value,
                                    &local_tracks,
                                    &empty_globals,
                                    named_types,
                                ) {
                                    Some(TirPtrTrack::Exact {
                                        root: TirSlotRoot::Local(root),
                                        path,
                                        ..
                                    }) if path.is_empty() && src_is_nonlocal => {
                                        events.push(SlotEvent::Store {
                                            root,
                                            slot: Vec::new(),
                                            value: (block_idx, inst_idx),
                                        });
                                    }
                                    Some(track) => {
                                        for root in track.roots() {
                                            if let TirSlotRoot::Local(root) = root {
                                                events.push(SlotEvent::UnknownWrite { root });
                                            }
                                        }
                                    }
                                    None => {}
                                }
                            }
                            continue;
                        }
                        if call.callee.starts_with("llvm.memmove.")
                            || call.callee.starts_with("llvm.memset.")
                        {
                            if let Some(dst) = call.args.first() {
                                let mut dst_roots = HashSet::default();
                                collect_ll_value_roots(
                                    &dst.value,
                                    &local_tracks,
                                    &empty_globals,
                                    named_types,
                                    &mut dst_roots,
                                );
                                for root in dst_roots {
                                    if let TirSlotRoot::Local(root) = root {
                                        events.push(SlotEvent::UnknownWrite { root });
                                    }
                                }
                            }
                            continue;
                        }
                        let mut arg_roots = HashSet::default();
                        for arg in &call.args {
                            collect_ll_value_roots(
                                &arg.value,
                                &local_tracks,
                                &empty_globals,
                                named_types,
                                &mut arg_roots,
                            );
                        }
                        for root in arg_roots {
                            if let TirSlotRoot::Local(root) = root {
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        }
                    } else {
                        let mut used_roots = Vec::new();
                        inst.visit_uses(|name| {
                            if let Some(track) = local_tracks.get(name) {
                                for r in track.roots() {
                                    if !used_roots.contains(&r) {
                                        used_roots.push(r);
                                    }
                                }
                            }
                        });
                        for root in used_roots {
                            if let TirSlotRoot::Local(root) = root {
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        }
                    }
                }
                _ => {}
            }
        }
    }

    let analysis = analyze_slot_reaching(&successors, &block_events, |_, _| false);
    for (id, load_site) in load_sites.into_iter().enumerate() {
        if let Some(SlotLoadResult::Unique(store_site)) = analysis.loads.get(&id).copied() {
            result.insert(load_site, store_site);
        }
    }
    result
}

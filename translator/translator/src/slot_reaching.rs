//! Shared forward reaching-store analysis for local pointer slots.
//!
//! A stored value may replace a load of a local slot only when that store reaches
//! the load on every path from entry and no other store to the same, overlapping,
//! or unknown slot of that object can come between (including loop back-edges,
//! `memcpy`/`memset`, `OpCopyMemory`, and calls receiving the object's address).

use crate::fxhash::{HashMap, HashSet};
use crate::spirv_module::{Function, Operand};
use spirv::{Op, StorageClass, Word};
use std::hash::Hash;
use std::rc::Rc;

#[derive(Clone, Debug)]
pub(crate) enum SlotEvent<R, V> {
    Copy { root: R, source: R, slot: Vec<u32> },
    Store {
        root: R,
        slot: Vec<u32>,
        value: V,
    },
    ClobberSlot {
        root: R,
        slot: Vec<u32>,
    },
    UnknownWrite {
        root: R,
    },
    /// `value` is computed again here. A slot that holds it from only some paths now holds the earlier result, which
    /// the name no longer stands for.
    Redefine {
        root: R,
        slot: Vec<u32>,
        value: V,
    },
    Load {
        id: usize,
        root: R,
        slot: Vec<u32>,
    },
    DynamicLoad {
        id: usize,
        root: R,
        pattern: Vec<Option<u32>>,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum SlotLoadResult<V> {
    Unreached,
    Unwritten,
    Unique(V),
    Ambiguous,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum DynamicLoadResult<V> {
    Unreached,
    Empty,
    Unique(Vec<(Vec<u32>, V)>),
    Ambiguous,
}

#[derive(Clone, Debug)]
pub(crate) struct SlotReachingAnalysis<V> {
    pub(crate) loads: HashMap<usize, SlotLoadResult<V>>,
    pub(crate) dynamic_loads: HashMap<usize, DynamicLoadResult<V>>,
}

impl<V> Default for SlotReachingAnalysis<V> {
    fn default() -> Self {
        Self {
            loads: HashMap::default(),
            dynamic_loads: HashMap::default(),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
enum SlotState<V> {
    Unwritten,
    Unique(V),
    /// Written with this value on some paths, never written on the others.
    Partial(V),
    Ambiguous,
}

/// Slots per shared run of a `DataflowState`.
const CHUNK: usize = 32;

/// The state at one program point. Points share every run of `CHUNK` slots they do not change, so a function with
/// thousands of slots and blocks does not keep blocks x slots values.
#[derive(Clone)]
struct DataflowState<V> {
    reachable: bool,
    slots: Vec<Rc<Vec<SlotState<V>>>>,
    root_unknown: Rc<Vec<bool>>,
}

fn join_slot<V: Clone + PartialEq>(a: &SlotState<V>, b: &SlotState<V>) -> SlotState<V> {
    match (a, b) {
        (SlotState::Ambiguous, _) | (_, SlotState::Ambiguous) => SlotState::Ambiguous,
        (SlotState::Unwritten, SlotState::Unwritten) => SlotState::Unwritten,
        (SlotState::Unique(a), SlotState::Unique(b)) if a == b => SlotState::Unique(a.clone()),
        (SlotState::Unwritten, SlotState::Unique(a) | SlotState::Partial(a))
        | (SlotState::Unique(a) | SlotState::Partial(a), SlotState::Unwritten) => {
            SlotState::Partial(a.clone())
        }
        (
            SlotState::Unique(a) | SlotState::Partial(a),
            SlotState::Unique(b) | SlotState::Partial(b),
        ) if a == b => SlotState::Partial(a.clone()),
        _ => SlotState::Ambiguous,
    }
}

impl<V: Clone + PartialEq> DataflowState<V> {
    fn new(reachable: bool, num_keys: usize, num_roots: usize) -> Self {
        let full = Rc::new(vec![SlotState::Unwritten; CHUNK]);
        let mut slots = vec![full; num_keys / CHUNK];
        if num_keys % CHUNK != 0 {
            slots.push(Rc::new(vec![SlotState::Unwritten; num_keys % CHUNK]));
        }
        Self {
            reachable,
            slots,
            root_unknown: Rc::new(vec![false; num_roots]),
        }
    }

    fn slot(&self, key: usize) -> &SlotState<V> {
        &self.slots[key / CHUNK][key % CHUNK]
    }

    fn set(&mut self, key: usize, state: SlotState<V>) {
        if *self.slot(key) != state {
            Rc::make_mut(&mut self.slots[key / CHUNK])[key % CHUNK] = state;
        }
    }

    fn join_from(&mut self, incoming: &Self) -> bool {
        if !incoming.reachable {
            return false;
        }
        if !self.reachable {
            *self = incoming.clone();
            return true;
        }
        let mut changed = false;
        for (dst, src) in self.slots.iter_mut().zip(incoming.slots.iter()) {
            if Rc::ptr_eq(dst, src) {
                continue;
            }
            // Joining a state with itself changes nothing: share it and copy no value.
            if dst == src {
                *dst = Rc::clone(src);
                continue;
            }
            let merged: Vec<_> = dst.iter().zip(src.iter()).map(|(a, b)| join_slot(a, b)).collect();
            let differs = merged != **dst;
            changed |= differs;
            if merged == **src {
                *dst = Rc::clone(src);
            } else if differs {
                *dst = Rc::new(merged);
            }
        }
        for (root, &src) in incoming.root_unknown.iter().enumerate() {
            if src && !self.root_unknown[root] {
                Rc::make_mut(&mut self.root_unknown)[root] = true;
                changed = true;
            }
        }
        changed
    }
}

#[inline]
pub(crate) fn slots_overlap(a: &[u32], b: &[u32]) -> bool {
    a.starts_with(b) || b.starts_with(a)
}

#[inline]
pub(crate) fn pattern_overlaps_slot(pattern: &[Option<u32>], slot: &[u32]) -> bool {
    pattern
        .iter()
        .zip(slot.iter())
        .all(|(p, &s)| p.is_none() || *p == Some(s))
}

#[inline]
pub(crate) fn pattern_matches_slot(pattern: &[Option<u32>], slot: &[u32]) -> bool {
    pattern.len() == slot.len() && pattern_overlaps_slot(pattern, slot)
}

enum CompiledEvent<'a, V> {
    Copy { key: usize, source: usize },
    Store {
        key: usize,
        value: &'a V,
    },
    ClobberSlot {
        key: usize,
    },
    UnknownWrite {
        root: usize,
    },
    Redefine {
        key: usize,
        value: &'a V,
    },
    Load {
        id: usize,
        key: usize,
    },
    DynamicLoad {
        id: usize,
        root: usize,
        pattern: &'a [Option<u32>],
    },
}

fn compute_rpo(successors: &[Vec<usize>]) -> (Vec<usize>, Vec<bool>) {
    let n = successors.len();
    let mut visited = vec![false; n];
    let mut postorder = Vec::with_capacity(n);
    if n == 0 {
        return (postorder, visited);
    }
    let mut stack: Vec<(usize, usize)> = vec![(0, 0)];
    visited[0] = true;
    while let Some((node, next_edge)) = stack.last_mut() {
        let cur = *node;
        if *next_edge < successors[cur].len() {
            let succ = successors[cur][*next_edge];
            *next_edge += 1;
            if succ < n && !visited[succ] {
                visited[succ] = true;
                stack.push((succ, 0));
            }
        } else {
            postorder.push(cur);
            stack.pop();
        }
    }
    postorder.reverse();
    (postorder, visited)
}

/// `partial_ok(root, value)`: the object starts undefined and the value can be named anywhere, so a load that a store
/// reaches on only some paths still has that one value (reading the slot on the other paths is undefined).
pub(crate) fn analyze_slot_reaching<R, V>(
    successors: &[Vec<usize>],
    block_events: &[Vec<SlotEvent<R, V>>],
    partial_ok: impl Fn(&R, &V) -> bool,
) -> SlotReachingAnalysis<V>
where
    R: Clone + Eq + Hash,
    V: Clone + PartialEq,
{
    analyze_slot_reaching_with_load(successors, block_events, |_, root, value| {
        partial_ok(root, value)
    })
}

fn analyze_slot_reaching_with_load<R, V>(
    successors: &[Vec<usize>],
    block_events: &[Vec<SlotEvent<R, V>>],
    partial_ok: impl Fn(usize, &R, &V) -> bool,
) -> SlotReachingAnalysis<V>
where
    R: Clone + Eq + Hash,
    V: Clone + PartialEq,
{
    let mut analysis = SlotReachingAnalysis::default();
    let n = block_events.len();
    if n == 0 {
        return analysis;
    }
    debug_assert_eq!(successors.len(), n);

    let (rpo, reachable) = compute_rpo(successors);

    // A source may only be read by a copy, with no explicit load of its own.
    let mut root_ids: HashMap<R, usize> = HashMap::default();
    let mut roots = Vec::new();
    for (b, events) in block_events.iter().enumerate() {
        if !reachable[b] {
            for event in events {
                match event {
                    SlotEvent::Load { id, .. } => {
                        analysis.loads.insert(*id, SlotLoadResult::Unreached);
                    }
                    SlotEvent::DynamicLoad { id, .. } => {
                        analysis
                            .dynamic_loads
                            .insert(*id, DynamicLoadResult::Unreached);
                    }
                    _ => {}
                }
            }
            continue;
        }
        for event in events {
            let (root, source) = match event {
                SlotEvent::Copy { root, source, .. } => (root, Some(source)),
                SlotEvent::Load { root, .. } | SlotEvent::DynamicLoad { root, .. } => (root, None),
                _ => continue,
            };
            for r in std::iter::once(root).chain(source) {
                root_ids.entry(r.clone()).or_insert_with(|| {
                    roots.push(r);
                    roots.len() - 1
                });
            }
        }
    }
    let num_roots = root_ids.len();
    if num_roots == 0 {
        return analysis;
    }

    // Intern all constant (root_id, slot) keys for active roots.
    let mut key_ids: HashMap<(usize, Vec<u32>), usize> = HashMap::default();
    let mut key_slots: Vec<Vec<u32>> = Vec::new();
    let mut keys_of_root: Vec<Vec<usize>> = vec![Vec::new(); num_roots];
    let mut key_root: Vec<usize> = Vec::new();
    let mut intern_key = |root_id: usize, slot: &[u32]| -> usize {
        if let Some(&id) = key_ids.get(&(root_id, slot.to_vec())) {
            return id;
        }
        let id = key_slots.len();
        let owned = slot.to_vec();
        key_ids.insert((root_id, owned.clone()), id);
        key_slots.push(owned);
        keys_of_root[root_id].push(id);
        key_root.push(root_id);
        id
    };

    let mut compiled: Vec<Vec<CompiledEvent<'_, V>>> = (0..n).map(|_| Vec::new()).collect();
    for &b in &rpo {
        let mut out = Vec::new();
        for event in &block_events[b] {
            match event {
                SlotEvent::Copy { root, source, slot } => {
                    let key = intern_key(root_ids[root], slot);
                    let source = intern_key(root_ids[source], slot);
                    out.push(CompiledEvent::Copy { key, source });
                }
                SlotEvent::Store { root, slot, value } => {
                    if let Some(&root_id) = root_ids.get(root) {
                        let key = intern_key(root_id, slot);
                        out.push(CompiledEvent::Store { key, value });
                    }
                }
                SlotEvent::ClobberSlot { root, slot } => {
                    if let Some(&root_id) = root_ids.get(root) {
                        let key = intern_key(root_id, slot);
                        out.push(CompiledEvent::ClobberSlot { key });
                    }
                }
                SlotEvent::UnknownWrite { root } => {
                    if let Some(&root_id) = root_ids.get(root) {
                        out.push(CompiledEvent::UnknownWrite { root: root_id });
                    }
                }
                SlotEvent::Redefine { root, slot, value } => {
                    if let Some(&root_id) = root_ids.get(root) {
                        let key = intern_key(root_id, slot);
                        out.push(CompiledEvent::Redefine { key, value });
                    }
                }
                SlotEvent::Load { id, root, slot } => {
                    let root_id = root_ids[root];
                    let key = intern_key(root_id, slot);
                    out.push(CompiledEvent::Load { id: *id, key });
                }
                SlotEvent::DynamicLoad { id, root, pattern } => {
                    let root_id = root_ids[root];
                    out.push(CompiledEvent::DynamicLoad {
                        id: *id,
                        root: root_id,
                        pattern: pattern.as_slice(),
                    });
                }
            }
        }
        compiled[b] = out;
    }

    let num_keys = key_slots.len();
    let mut overlapping_keys: Vec<Vec<usize>> = vec![Vec::new(); num_keys];
    // Only strict prefixes overlap a distinct key. Avoid comparing every pair of array elements.
    for (key, slot) in key_slots.iter().enumerate() {
        for depth in 0..slot.len() {
            if let Some(&parent) = key_ids.get(&(key_root[key], slot[..depth].to_vec())) {
                overlapping_keys[key].push(parent);
                overlapping_keys[parent].push(key);
            }
        }
    }

    let apply_transfer = |state: &mut DataflowState<V>,
                          event: &CompiledEvent<'_, V>,
                          record: Option<&mut SlotReachingAnalysis<V>>| {
        match event {
            CompiledEvent::Copy { key, source } => {
                // Even copying uninitialized bytes overwrites the destination's previous store.
                let copied = match state.slot(*source) {
                    SlotState::Unique(value) => SlotState::Unique(value.clone()),
                    _ => SlotState::Ambiguous,
                };
                state.set(*key, copied);
                for &other in &overlapping_keys[*key] {
                    state.set(other, SlotState::Ambiguous);
                }
            }
            CompiledEvent::Store { key, value } => {
                state.set(*key, SlotState::Unique((**value).clone()));
                for &other in &overlapping_keys[*key] {
                    state.set(other, SlotState::Ambiguous);
                }
            }
            CompiledEvent::ClobberSlot { key } => {
                state.set(*key, SlotState::Ambiguous);
                for &other in &overlapping_keys[*key] {
                    state.set(other, SlotState::Ambiguous);
                }
            }
            CompiledEvent::UnknownWrite { root } => {
                if !state.root_unknown[*root] {
                    Rc::make_mut(&mut state.root_unknown)[*root] = true;
                }
                for &k in &keys_of_root[*root] {
                    state.set(k, SlotState::Ambiguous);
                }
            }
            CompiledEvent::Redefine { key, value } => {
                if matches!(state.slot(*key), SlotState::Partial(v) if v == *value) {
                    state.set(*key, SlotState::Ambiguous);
                }
            }
            CompiledEvent::Load { id, key } => {
                if let Some(out) = record {
                    let res = match state.slot(*key) {
                        SlotState::Unwritten => SlotLoadResult::Unwritten,
                        SlotState::Unique(v) => SlotLoadResult::Unique(v.clone()),
                        SlotState::Partial(v) if partial_ok(*id, roots[key_root[*key]], v) => {
                            SlotLoadResult::Unique(v.clone())
                        }
                        SlotState::Partial(_) | SlotState::Ambiguous => SlotLoadResult::Ambiguous,
                    };
                    out.loads.insert(*id, res);
                }
            }
            CompiledEvent::DynamicLoad { id, root, pattern } => {
                if let Some(out) = record {
                    let res = evaluate_dynamic_load(
                        state,
                        *root,
                        *pattern,
                        &keys_of_root[*root],
                        &key_slots,
                        |v| partial_ok(*id, roots[*root], v),
                    );
                    out.dynamic_loads.insert(*id, res);
                }
            }
        }
    };

    // Fast path for single-block functions without a self-loop.
    if n == 1 && !successors[0].contains(&0) {
        let mut state = DataflowState::new(true, num_keys, num_roots);
        for event in &compiled[0] {
            apply_transfer(&mut state, event, Some(&mut analysis));
        }
        return analysis;
    }

    let mut block_in = vec![DataflowState::new(false, num_keys, num_roots); n];
    block_in[0].reachable = true;

    let mut changed = true;
    while changed {
        changed = false;
        for &b in &rpo {
            if !block_in[b].reachable {
                continue;
            }
            let mut state = block_in[b].clone();
            for event in &compiled[b] {
                apply_transfer(&mut state, event, None);
            }
            for &succ in &successors[b] {
                if succ < n && block_in[succ].join_from(&state) {
                    changed = true;
                }
            }
        }
    }

    for &b in &rpo {
        if !block_in[b].reachable {
            continue;
        }
        let mut state = block_in[b].clone();
        for event in &compiled[b] {
            apply_transfer(&mut state, event, Some(&mut analysis));
        }
    }

    analysis
}

fn evaluate_dynamic_load<V: Clone + PartialEq>(
    state: &DataflowState<V>,
    root: usize,
    pattern: &[Option<u32>],
    root_keys: &[usize],
    key_slots: &[Vec<u32>],
    partial_ok: impl Fn(&V) -> bool,
) -> DynamicLoadResult<V> {
    if state.root_unknown[root] {
        return DynamicLoadResult::Ambiguous;
    }
    let mut entries: Vec<(Vec<u32>, V)> = Vec::new();
    for &k in root_keys {
        let slot = &key_slots[k];
        if !pattern_overlaps_slot(pattern, slot) {
            continue;
        }
        if pattern_matches_slot(pattern, slot) {
            match state.slot(k) {
                SlotState::Partial(v) if partial_ok(v) => entries.push((slot.clone(), v.clone())),
                SlotState::Partial(_) | SlotState::Ambiguous => return DynamicLoadResult::Ambiguous,
                SlotState::Unique(v) => entries.push((slot.clone(), v.clone())),
                SlotState::Unwritten => {}
            }
        } else if !matches!(state.slot(k), SlotState::Unwritten) {
            // A strict prefix or nested child overlapping the dynamic pattern was written or clobbered.
            return DynamicLoadResult::Ambiguous;
        }
    }
    if entries.is_empty() {
        DynamicLoadResult::Empty
    } else {
        entries.sort_by(|(a, _), (b, _)| a.cmp(b));
        DynamicLoadResult::Unique(entries)
    }
}

#[derive(Clone, Debug)]
pub(crate) enum SpirvSlotQuery {
    Const {
        root: Word,
        slot: Vec<u32>,
    },
    Dynamic {
        root: Word,
        pattern: Vec<Option<u32>>,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum SpirvPtrTrack {
    Exact(Word, Vec<u32>),
    Unknown(Vec<Word>),
}

impl SpirvPtrTrack {
    fn roots(&self) -> Vec<Word> {
        match self {
            Self::Exact(root, _) => vec![*root],
            Self::Unknown(roots) => roots.clone(),
        }
    }
}

pub(crate) fn spirv_function_mentions_word(func: &Function, target: Word) -> bool {
    if func
        .parameters
        .iter()
        .any(|p| p.result_id == Some(target))
    {
        return true;
    }
    func.blocks.iter().any(|block| {
        block.instructions.iter().any(|inst| {
            inst.result_id == Some(target)
                || inst
                    .operands
                    .iter()
                    .any(|op| matches!(op, Operand::IdRef(id) if *id == target))
        })
    })
}

fn spirv_block_successors(
    func: &Function,
    label_to_idx: &HashMap<Word, usize>,
) -> Vec<Vec<usize>> {
    func.blocks
        .iter()
        .map(|block| {
            let Some(term) = block.instructions.last() else {
                return Vec::new();
            };
            let skip = match term.class.opcode {
                Op::Branch => 0,
                Op::BranchConditional | Op::Switch => 1,
                _ => return Vec::new(),
            };
            let mut out = Vec::new();
            for op in term.operands.iter().skip(skip) {
                if let Operand::IdRef(label) = op {
                    if let Some(&idx) = label_to_idx.get(label) {
                        if !out.contains(&idx) {
                            out.push(idx);
                        }
                    }
                }
            }
            out
        })
        .collect()
}

fn merge_spirv_tracks(tracks: &[SpirvPtrTrack]) -> Option<SpirvPtrTrack> {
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
    roots.sort_unstable();
    (!roots.is_empty()).then_some(SpirvPtrTrack::Unknown(roots))
}

/// Runs `analyze_slot_reaching` over a SPIR-V `Function`.
///
/// `store_value_of(ptr, raw_val, exact_key)` returns `Some(((root, slot), stored_value))`
/// when an `OpStore` writes a tracked value to a known constant slot; returning `None`
/// still records a `ClobberSlot` or `UnknownWrite` for the store destination.
pub(crate) fn analyze_spirv_function_slots<FConst, FStore>(
    func: &Function,
    const_u32_of: FConst,
    store_value_of: FStore,
    load_queries: &HashMap<Word, SpirvSlotQuery>,
) -> SlotReachingAnalysis<Word>
where
    FConst: Fn(&Operand) -> Option<u32>,
    FStore: Fn(Word, Word, Option<&(Word, Vec<u32>)>) -> Option<((Word, Vec<u32>), Word)>,
{
    analyze_spirv_function_slots_with_reemit(
        func,
        const_u32_of,
        store_value_of,
        load_queries,
        |_| false,
    )
}

pub(crate) fn analyze_spirv_function_slots_with_reemit<FConst, FStore, FReemit>(
    func: &Function,
    const_u32_of: FConst,
    store_value_of: FStore,
    load_queries: &HashMap<Word, SpirvSlotQuery>,
    can_reemit_load: FReemit,
) -> SlotReachingAnalysis<Word>
where
    FConst: Fn(&Operand) -> Option<u32>,
    FStore: Fn(Word, Word, Option<&(Word, Vec<u32>)>) -> Option<((Word, Vec<u32>), Word)>,
    FReemit: Fn(Word) -> bool,
{
    if func.blocks.is_empty() || load_queries.is_empty() {
        return SlotReachingAnalysis::default();
    }

    let mut label_to_idx: HashMap<Word, usize> = HashMap::default();
    for (idx, block) in func.blocks.iter().enumerate() {
        if let Some(label) = block.label.as_ref().and_then(|l| l.result_id) {
            label_to_idx.insert(label, idx);
        }
    }
    let successors = spirv_block_successors(func, &label_to_idx);

    // Seed known roots: OpFunctionParameter, OpVariable in function, plus any root named in load_queries.
    let mut ptr_tracks: HashMap<Word, SpirvPtrTrack> = HashMap::default();
    for param in &func.parameters {
        if let Some(id) = param.result_id {
            ptr_tracks.insert(id, SpirvPtrTrack::Exact(id, Vec::new()));
        }
    }
    for query in load_queries.values() {
        let root = match query {
            SpirvSlotQuery::Const { root, .. } | SpirvSlotQuery::Dynamic { root, .. } => *root,
        };
        ptr_tracks
            .entry(root)
            .or_insert_with(|| SpirvPtrTrack::Exact(root, Vec::new()));
    }
    let mut local_function_vars: HashSet<Word> = HashSet::default();
    let mut def_sites: HashMap<Word, (usize, usize)> = HashMap::default();
    for (block_idx, block) in func.blocks.iter().enumerate() {
        for (inst_idx, inst) in block.instructions.iter().enumerate() {
            if let Some(id) = inst.result_id {
                def_sites.insert(id, (block_idx, inst_idx));
                if inst.class.opcode == Op::Variable {
                    ptr_tracks.insert(id, SpirvPtrTrack::Exact(id, Vec::new()));
                    // Only uninitialized Function variables start undefined on unwritten paths.
                    if inst.operands.as_slice()
                        == [Operand::StorageClass(StorageClass::Function)]
                    {
                        local_function_vars.insert(id);
                    }
                }
            }
        }
    }

    // Track derived pointers to a fixpoint so forward references in OpPhi are resolved.
    let mut changed = true;
    while changed {
        changed = false;
        for block in &func.blocks {
            for inst in &block.instructions {
                let Some(result) = inst.result_id else {
                    continue;
                };
                let derived = match inst.class.opcode {
                    Op::AccessChain | Op::InBoundsAccessChain => {
                        let Some(Operand::IdRef(base)) = inst.operands.first() else {
                            continue;
                        };
                        let base_track = ptr_tracks
                            .get(base)
                            .cloned()
                            .unwrap_or_else(|| SpirvPtrTrack::Exact(*base, Vec::new()));
                        match base_track {
                            SpirvPtrTrack::Exact(root, mut path) => {
                                let const_indices = inst.operands[1..]
                                    .iter()
                                    .map(&const_u32_of)
                                    .collect::<Option<Vec<_>>>();
                                if let Some(indices) = const_indices {
                                    path.extend(indices);
                                    Some(SpirvPtrTrack::Exact(root, path))
                                } else {
                                    Some(SpirvPtrTrack::Unknown(vec![root]))
                                }
                            }
                            SpirvPtrTrack::Unknown(roots) => Some(SpirvPtrTrack::Unknown(roots)),
                        }
                    }
                    Op::PtrAccessChain | Op::InBoundsPtrAccessChain => {
                        let Some(Operand::IdRef(base)) = inst.operands.first() else {
                            continue;
                        };
                        let base_track = ptr_tracks
                            .get(base)
                            .cloned()
                            .unwrap_or_else(|| SpirvPtrTrack::Exact(*base, Vec::new()));
                        // A PtrAccessChain steps its base pointer by operand 1; only constant zero
                        // preserves the exact base slot, while any non-zero/dynamic step can alias
                        // another slot of the same root.
                        match base_track {
                            SpirvPtrTrack::Exact(root, mut path) => {
                                let const_indices = inst.operands[1..]
                                    .iter()
                                    .map(&const_u32_of)
                                    .collect::<Option<Vec<_>>>();
                                if let Some(indices) = const_indices {
                                    if indices.first() == Some(&0) {
                                        path.extend(indices.into_iter().skip(1));
                                        Some(SpirvPtrTrack::Exact(root, path))
                                    } else {
                                        Some(SpirvPtrTrack::Unknown(vec![root]))
                                    }
                                } else {
                                    Some(SpirvPtrTrack::Unknown(vec![root]))
                                }
                            }
                            SpirvPtrTrack::Unknown(roots) => Some(SpirvPtrTrack::Unknown(roots)),
                        }
                    }
                    Op::CopyObject | Op::Bitcast => {
                        let Some(Operand::IdRef(src)) = inst.operands.first() else {
                            continue;
                        };
                        ptr_tracks.get(src).cloned()
                    }
                    Op::Select => {
                        let mut arm_tracks = Vec::new();
                        for idx in [1usize, 2usize] {
                            if let Some(Operand::IdRef(arm)) = inst.operands.get(idx) {
                                if let Some(t) = ptr_tracks.get(arm) {
                                    arm_tracks.push(t.clone());
                                }
                            }
                        }
                        merge_spirv_tracks(&arm_tracks)
                    }
                    Op::Phi => {
                        let mut arm_tracks = Vec::new();
                        let mut idx = 0usize;
                        while idx < inst.operands.len() {
                            if let Some(Operand::IdRef(val)) = inst.operands.get(idx) {
                                if let Some(t) = ptr_tracks.get(val) {
                                    arm_tracks.push(t.clone());
                                }
                            }
                            idx += 2;
                        }
                        merge_spirv_tracks(&arm_tracks)
                    }
                    _ => None,
                };
                if let Some(track) = derived {
                    // An untracked base can seed its own backedge. Never extend an exact path forever.
                    let track = if let Some(old) = ptr_tracks.get(&result) {
                        if old == &track {
                            continue;
                        }
                        let Some(joined) = merge_spirv_tracks(&[old.clone(), track]) else { continue };
                        if old == &joined {
                            continue;
                        }
                        joined
                    } else {
                        track
                    };
                    ptr_tracks.insert(result, track);
                    changed = true;
                }
            }
        }
    }

    // Roots whose address escapes into a call, ConvertPtrToU, or memory can be written through an untracked pointer.
    let mut escaped_roots: Vec<Word> = Vec::new();
    let record_escaped = |id: Word, escaped: &mut Vec<Word>| {
        if let Some(track) = ptr_tracks.get(&id) {
            for r in track.roots() {
                if !escaped.contains(&r) {
                    escaped.push(r);
                }
            }
        }
    };
    for block in &func.blocks {
        for inst in &block.instructions {
            match inst.class.opcode {
                Op::FunctionCall => {
                    for op in inst.operands.iter().skip(1) {
                        if let Operand::IdRef(arg) = op {
                            record_escaped(*arg, &mut escaped_roots);
                        }
                    }
                }
                Op::ExtInst => {
                    for op in inst.operands.iter().skip(2) {
                        if let Operand::IdRef(arg) = op {
                            record_escaped(*arg, &mut escaped_roots);
                        }
                    }
                }
                Op::ConvertPtrToU | Op::ReturnValue => {
                    if let Some(Operand::IdRef(ptr)) = inst.operands.first() {
                        record_escaped(*ptr, &mut escaped_roots);
                    }
                }
                Op::CompositeConstruct => {
                    for op in &inst.operands {
                        if let Operand::IdRef(arg) = op {
                            record_escaped(*arg, &mut escaped_roots);
                        }
                    }
                }
                Op::CompositeInsert => {
                    for op in inst.operands.iter().take(2) {
                        if let Operand::IdRef(arg) = op {
                            record_escaped(*arg, &mut escaped_roots);
                        }
                    }
                }
                Op::Store => {
                    if let Some(Operand::IdRef(val)) = inst.operands.get(1) {
                        // A tracked pointer stored as a value escapes unless it is only a marker.
                        if ptr_tracks.contains_key(val) {
                            record_escaped(*val, &mut escaped_roots);
                        }
                    }
                }
                _ => {}
            }
        }
    }

    // Ids that are the same value every time their definition runs.
    let mut invariant: HashSet<Word> = HashSet::default();
    for inst in func.blocks.iter().flat_map(|block| &block.instructions) {
        let Some(id) = inst.result_id else {
            continue;
        };
        if load_queries.contains_key(&id) {
            continue;
        }
        let pure = matches!(
            inst.class.opcode,
            Op::Variable
                | Op::Undef
                | Op::AccessChain
                | Op::InBoundsAccessChain
                | Op::PtrAccessChain
                | Op::InBoundsPtrAccessChain
                | Op::CopyObject
                | Op::Bitcast
                | Op::ConvertPtrToU
                | Op::ConvertUToPtr
                | Op::UConvert
                | Op::SConvert
                | Op::IAdd
                | Op::ISub
                | Op::IMul
                | Op::CompositeExtract
                | Op::CompositeConstruct
        );
        let fixed_operands = || {
            inst.operands.iter().all(|op| {
                !matches!(op, Operand::IdRef(x) if def_sites.contains_key(x) && !invariant.contains(x))
            })
        };
        if can_reemit_load(id) || pure && fixed_operands() {
            invariant.insert(id);
        }
    }
    // The slots each other value of this function is stored into, for `SlotEvent::Redefine`.
    let mut stored_in: HashMap<Word, Vec<(Word, Vec<u32>)>> = HashMap::default();
    for inst in func.blocks.iter().flat_map(|block| &block.instructions) {
        if inst.class.opcode != Op::Store {
            continue;
        }
        let (Some(Operand::IdRef(ptr)), Some(Operand::IdRef(val))) =
            (inst.operands.first(), inst.operands.get(1))
        else {
            continue;
        };
        let exact = match ptr_tracks.get(ptr) {
            Some(SpirvPtrTrack::Exact(root, slot)) => Some((*root, slot.clone())),
            _ => None,
        };
        if let Some((key, source)) = store_value_of(*ptr, *val, exact.as_ref()) {
            if def_sites.contains_key(&source) && !invariant.contains(&source) {
                let keys = stored_in.entry(source).or_default();
                if !keys.contains(&key) {
                    keys.push(key);
                }
            }
        }
    }

    let mut block_events: Vec<Vec<SlotEvent<Word, Word>>> =
        vec![Vec::new(); func.blocks.len()];
    for (block_idx, block) in func.blocks.iter().enumerate() {
        let events = &mut block_events[block_idx];
        for inst in &block.instructions {
            if let Some(result) = inst.result_id {
                if let Some(query) = load_queries.get(&result) {
                    match query {
                        SpirvSlotQuery::Const { root, slot } => {
                            events.push(SlotEvent::Load {
                                id: result as usize,
                                root: *root,
                                slot: slot.clone(),
                            });
                        }
                        SpirvSlotQuery::Dynamic { root, pattern } => {
                            events.push(SlotEvent::DynamicLoad {
                                id: result as usize,
                                root: *root,
                                pattern: pattern.clone(),
                            });
                        }
                    }
                }
                if let Some(keys) = stored_in.get(&result) {
                    for (root, slot) in keys {
                        events.push(SlotEvent::Redefine {
                            root: *root,
                            slot: slot.clone(),
                            value: result,
                        });
                    }
                }
            }

            match inst.class.opcode {
                Op::Store => {
                    let (Some(Operand::IdRef(ptr)), Some(Operand::IdRef(val))) =
                        (inst.operands.first(), inst.operands.get(1))
                    else {
                        continue;
                    };
                    let exact = match ptr_tracks.get(ptr) {
                        Some(SpirvPtrTrack::Exact(root, slot)) => Some((*root, slot.clone())),
                        _ => None,
                    };
                    if let Some(((root, slot), source)) =
                        store_value_of(*ptr, *val, exact.as_ref())
                    {
                        events.push(SlotEvent::Store {
                            root,
                            slot,
                            value: source,
                        });
                    } else if let Some(track) = ptr_tracks.get(ptr) {
                        match track {
                            SpirvPtrTrack::Exact(root, slot) => {
                                events.push(SlotEvent::ClobberSlot {
                                    root: *root,
                                    slot: slot.clone(),
                                });
                            }
                            SpirvPtrTrack::Unknown(roots) => {
                                for &root in roots {
                                    events.push(SlotEvent::UnknownWrite { root });
                                }
                            }
                        }
                    } else {
                        for &root in &escaped_roots {
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                    }
                }
                Op::CopyMemory | Op::CopyMemorySized => {
                    if let Some(Operand::IdRef(dst)) = inst.operands.first() {
                        if let Some(track) = ptr_tracks.get(dst) {
                            for root in track.roots() {
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        } else {
                            for &root in &escaped_roots {
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        }
                    }
                }
                Op::FunctionCall => {
                    let mut touched = false;
                    for op in inst.operands.iter().skip(1) {
                        if let Operand::IdRef(arg) = op {
                            if let Some(track) = ptr_tracks.get(arg) {
                                for root in track.roots() {
                                    events.push(SlotEvent::UnknownWrite { root });
                                    touched = true;
                                }
                            }
                        }
                    }
                    if !touched {
                        for &root in &escaped_roots {
                            events.push(SlotEvent::UnknownWrite { root });
                        }
                    }
                }
                Op::ExtInst => {
                    // ExtInst operations like Modf/Frexp can write through a pointer operand.
                    for op in inst.operands.iter().skip(2) {
                        if let Operand::IdRef(arg) = op {
                            if let Some(track) = ptr_tracks.get(arg) {
                                for root in track.roots() {
                                    events.push(SlotEvent::UnknownWrite { root });
                                }
                            }
                        }
                    }
                }
                Op::AtomicStore
                | Op::AtomicExchange
                | Op::AtomicCompareExchange
                | Op::AtomicCompareExchangeWeak
                | Op::AtomicIIncrement
                | Op::AtomicIDecrement
                | Op::AtomicIAdd
                | Op::AtomicISub
                | Op::AtomicSMin
                | Op::AtomicUMin
                | Op::AtomicSMax
                | Op::AtomicUMax
                | Op::AtomicAnd
                | Op::AtomicOr
                | Op::AtomicXor
                | Op::AtomicFAddEXT => {
                    if let Some(Operand::IdRef(ptr)) = inst.operands.first() {
                        if let Some(track) = ptr_tracks.get(ptr) {
                            for root in track.roots() {
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        } else {
                            for &root in &escaped_roots {
                                events.push(SlotEvent::UnknownWrite { root });
                            }
                        }
                    }
                }
                _ => {}
            }
        }
    }

    let predecessors = crate::dominators::build_predecessors(&successors);
    let (dom_reachable, dom_intervals, _) =
        crate::dominators::dominance(&successors, &predecessors);

    // A load that stores reach on only some paths may take the stored id only if the id still names the stored value
    // there: no path from a store of it to the load runs its definition again without storing it anew (such a path
    // leaves the earlier result in the slot; `Redefine` makes it ambiguous). The definition must also dominate the
    // load, or be a load that can be emitted again at it. A slot written on every path needs no check, because the
    // definition dominates each of those stores.
    analyze_slot_reaching_with_load(&successors, &block_events, |load_id, root, value| {
        if !local_function_vars.contains(root) || escaped_roots.contains(root) {
            return false;
        }
        if *value as usize == load_id {
            return false;
        }
        let Ok(load_word) = Word::try_from(load_id) else {
            return false;
        };
        let Some(&(load_block, load_inst)) = def_sites.get(&load_word) else {
            return false;
        };
        let dominates = match def_sites.get(value) {
            Some(&(def_block, def_inst)) => {
                if def_block == load_block {
                    def_inst < load_inst
                } else {
                    dom_reachable.get(load_block).copied().unwrap_or(false)
                        && crate::dominators::dominates_interval(
                            &dom_intervals,
                            def_block,
                            load_block,
                        )
                }
            }
            None => true,
        };
        dominates || can_reemit_load(*value)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spirv_module::{Block, Instruction};

    #[test]
    fn partial_value_defined_again_is_ambiguous() {
        // entry -> loop; loop: define p0 again, then store it on one arm only, then load and go round.
        let succ = vec![vec![1], vec![2, 3], vec![3], vec![1, 4], vec![]];
        let redefine = SlotEvent::Redefine {
            root: "a",
            slot: vec![0],
            value: "p0",
        };
        let store = SlotEvent::Store {
            root: "a",
            slot: vec![0],
            value: "p0",
        };
        let load = SlotEvent::Load {
            id: 1,
            root: "a",
            slot: vec![0],
        };
        let events = vec![
            vec![],
            vec![redefine.clone()],
            vec![store.clone()],
            vec![load.clone()],
            vec![],
        ];
        let res = analyze_slot_reaching(&succ, &events, |_, _| true);
        assert_eq!(res.loads.get(&1), Some(&SlotLoadResult::Ambiguous));
        // Stored again on every path after the definition: still one value.
        let events = vec![vec![], vec![redefine, store], vec![], vec![load], vec![]];
        let res = analyze_slot_reaching(&succ, &events, |_, _| true);
        assert_eq!(res.loads.get(&1), Some(&SlotLoadResult::Unique("p0")));
    }

    /// A value that counts how often the analysis copies it.
    #[derive(PartialEq)]
    struct Counted(usize, std::rc::Rc<std::cell::Cell<usize>>);

    impl Clone for Counted {
        fn clone(&self) -> Self {
            self.1.set(self.1.get() + 1);
            Counted(self.0, self.1.clone())
        }
    }

    #[test]
    fn block_states_share_the_slots_they_do_not_change() {
        const N: usize = 1000;
        let copies = std::rc::Rc::new(std::cell::Cell::new(0));
        let succ: Vec<Vec<usize>> = (0..N).map(|b| if b + 1 < N { vec![b + 1] } else { vec![] }).collect();
        let mut events: Vec<Vec<SlotEvent<usize, Counted>>> = (0..N)
            .map(|b| {
                vec![SlotEvent::Store {
                    root: b,
                    slot: vec![0],
                    value: Counted(b, copies.clone()),
                }]
            })
            .collect();
        // Only loaded objects are tracked.
        events[N - 1].extend((0..N).map(|root| SlotEvent::Load {
            id: root,
            root,
            slot: vec![0],
        }));
        analyze_slot_reaching(&succ, &events, |_, _| false);
        // A whole state per block copies N * N / 2 values.
        assert!(copies.get() < 200 * N, "{} copies", copies.get());
    }

    #[test]
    fn single_dominating_store_reaches_across_diamond() {
        let succ = vec![vec![1, 2], vec![3], vec![3], vec![]];
        let events = vec![
            vec![SlotEvent::Store {
                root: "a",
                slot: vec![0],
                value: "p0",
            }],
            vec![],
            vec![],
            vec![SlotEvent::Load {
                id: 1,
                root: "a",
                slot: vec![0],
            }],
        ];
        let res = analyze_slot_reaching(&succ, &events, |_, _| false);
        assert_eq!(res.loads.get(&1), Some(&SlotLoadResult::Unique("p0")));
    }

    #[test]
    fn two_branch_different_stores_are_ambiguous() {
        let succ = vec![vec![1, 2], vec![3], vec![3], vec![]];
        let events = vec![
            vec![],
            vec![SlotEvent::Store {
                root: "a",
                slot: vec![1],
                value: "p1",
            }],
            vec![SlotEvent::Store {
                root: "a",
                slot: vec![1],
                value: "p2",
            }],
            vec![SlotEvent::Load {
                id: 1,
                root: "a",
                slot: vec![1],
            }],
        ];
        let res = analyze_slot_reaching(&succ, &events, |_, _| false);
        assert_eq!(res.loads.get(&1), Some(&SlotLoadResult::Ambiguous));
    }

    #[test]
    fn two_branch_identical_stores_are_unique_but_one_sided_is_ambiguous() {
        let succ = vec![vec![1, 2], vec![3], vec![3], vec![]];
        let both = vec![
            vec![],
            vec![SlotEvent::Store {
                root: "a",
                slot: vec![0],
                value: "p",
            }],
            vec![SlotEvent::Store {
                root: "a",
                slot: vec![0],
                value: "p",
            }],
            vec![SlotEvent::Load {
                id: 1,
                root: "a",
                slot: vec![0],
            }],
        ];
        assert_eq!(
            analyze_slot_reaching(&succ, &both, |_, _| false).loads.get(&1),
            Some(&SlotLoadResult::Unique("p"))
        );

        let one_side = vec![
            vec![],
            vec![SlotEvent::Store {
                root: "a",
                slot: vec![0],
                value: "p",
            }],
            vec![],
            vec![SlotEvent::Load {
                id: 1,
                root: "a",
                slot: vec![0],
            }],
        ];
        assert_eq!(
            analyze_slot_reaching(&succ, &one_side, |_, _| false).loads.get(&1),
            Some(&SlotLoadResult::Ambiguous)
        );
    }

    #[test]
    fn loop_write_back_reaches_next_iteration_load() {
        // 0: entry -> 1: loop -> {1, 2}
        let succ = vec![vec![1], vec![1, 2], vec![]];
        let events = vec![
            vec![SlotEvent::Store {
                root: "cur",
                slot: vec![0],
                value: "init",
            }],
            vec![
                SlotEvent::Load {
                    id: 1,
                    root: "cur",
                    slot: vec![0],
                },
                SlotEvent::Store {
                    root: "cur",
                    slot: vec![0],
                    value: "next",
                },
            ],
            vec![SlotEvent::Load {
                id: 2,
                root: "cur",
                slot: vec![0],
            }],
        ];
        let res = analyze_slot_reaching(&succ, &events, |_, _| false);
        assert_eq!(res.loads.get(&1), Some(&SlotLoadResult::Ambiguous));
        assert_eq!(res.loads.get(&2), Some(&SlotLoadResult::Unique("next")));
    }

    #[test]
    fn overlapping_clobber_and_unknown_write_invalidate_slot() {
        let succ = vec![vec![]];
        let events = vec![vec![
            SlotEvent::Store {
                root: "s",
                slot: vec![0],
                value: "p0",
            },
            SlotEvent::ClobberSlot {
                root: "s",
                slot: vec![1],
            },
            SlotEvent::Load {
                id: 1,
                root: "s",
                slot: vec![0],
            },
            SlotEvent::ClobberSlot {
                root: "s",
                slot: vec![],
            },
            SlotEvent::Load {
                id: 2,
                root: "s",
                slot: vec![0],
            },
            SlotEvent::Store {
                root: "s",
                slot: vec![0],
                value: "p1",
            },
            SlotEvent::Load {
                id: 3,
                root: "s",
                slot: vec![0],
            },
            SlotEvent::UnknownWrite { root: "s" },
            SlotEvent::Load {
                id: 4,
                root: "s",
                slot: vec![0],
            },
        ]];
        let res = analyze_slot_reaching(&succ, &events, |_, _| false);
        assert_eq!(res.loads.get(&1), Some(&SlotLoadResult::Unique("p0")));
        assert_eq!(res.loads.get(&2), Some(&SlotLoadResult::Ambiguous));
        assert_eq!(res.loads.get(&3), Some(&SlotLoadResult::Unique("p1")));
        assert_eq!(res.loads.get(&4), Some(&SlotLoadResult::Ambiguous));
    }

    #[test]
    fn dynamic_load_rejects_unknown_write_and_branch_clobber() {
        let succ = vec![vec![1, 2], vec![3], vec![3], vec![]];
        let clean = vec![
            vec![
                SlotEvent::Store {
                    root: "t",
                    slot: vec![0],
                    value: "a",
                },
                SlotEvent::Store {
                    root: "t",
                    slot: vec![1],
                    value: "b",
                },
            ],
            vec![],
            vec![],
            vec![SlotEvent::DynamicLoad {
                id: 10,
                root: "t",
                pattern: vec![None],
            }],
        ];
        assert_eq!(
            analyze_slot_reaching(&succ, &clean, |_, _| false).dynamic_loads.get(&10),
            Some(&DynamicLoadResult::Unique(vec![
                (vec![0], "a"),
                (vec![1], "b"),
            ]))
        );

        let dirty = vec![
            vec![
                SlotEvent::Store {
                    root: "t",
                    slot: vec![0],
                    value: "a",
                },
                SlotEvent::Store {
                    root: "t",
                    slot: vec![1],
                    value: "b",
                },
            ],
            vec![SlotEvent::Store {
                root: "t",
                slot: vec![1],
                value: "c",
            }],
            vec![],
            vec![SlotEvent::DynamicLoad {
                id: 10,
                root: "t",
                pattern: vec![None],
            }],
        ];
        assert_eq!(
            analyze_slot_reaching(&succ, &dirty, |_, _| false).dynamic_loads.get(&10),
            Some(&DynamicLoadResult::Ambiguous)
        );
    }

    #[test]
    fn spirv_copy_memory_and_call_clobber_local_slot() {
        let func = Function {
            def: None,
            parameters: vec![],
            blocks: vec![Block {
                label: Some(Instruction::new(Op::Label, None, Some(1), vec![])),
                instructions: vec![
                    Instruction::new(Op::Variable, Some(2), Some(10), vec![]),
                    Instruction::new(
                        Op::AccessChain,
                        Some(3),
                        Some(11),
                        vec![Operand::IdRef(10), Operand::LiteralBit32(0)],
                    ),
                    Instruction::new(
                        Op::Store,
                        None,
                        None,
                        vec![Operand::IdRef(11), Operand::IdRef(20)],
                    ),
                    Instruction::new(
                        Op::Load,
                        Some(4),
                        Some(30),
                        vec![Operand::IdRef(11)],
                    ),
                    Instruction::new(
                        Op::CopyMemory,
                        None,
                        None,
                        vec![Operand::IdRef(10), Operand::IdRef(99)],
                    ),
                    Instruction::new(
                        Op::Load,
                        Some(4),
                        Some(31),
                        vec![Operand::IdRef(11)],
                    ),
                    Instruction::new(
                        Op::Store,
                        None,
                        None,
                        vec![Operand::IdRef(11), Operand::IdRef(21)],
                    ),
                    Instruction::new(
                        Op::FunctionCall,
                        Some(5),
                        Some(40),
                        vec![Operand::IdRef(50), Operand::IdRef(10)],
                    ),
                    Instruction::new(
                        Op::Load,
                        Some(4),
                        Some(32),
                        vec![Operand::IdRef(11)],
                    ),
                    Instruction::new(Op::Return, None, None, vec![]),
                ],
            }],
            end: None,
        };
        let mut queries = HashMap::default();
        for id in [30u32, 31, 32] {
            queries.insert(
                id,
                SpirvSlotQuery::Const {
                    root: 10,
                    slot: vec![0],
                },
            );
        }
        let analysis = analyze_spirv_function_slots(
            &func,
            |op| match op {
                Operand::LiteralBit32(v) => Some(*v),
                _ => None,
            },
            |_ptr, val, exact| exact.map(|k| (k.clone(), val)),
            &queries,
        );
        assert_eq!(analysis.loads.get(&30), Some(&SlotLoadResult::Unique(20)));
        assert_eq!(analysis.loads.get(&31), Some(&SlotLoadResult::Ambiguous));
        assert_eq!(analysis.loads.get(&32), Some(&SlotLoadResult::Ambiguous));
    }
}

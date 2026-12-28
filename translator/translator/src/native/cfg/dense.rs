//! Which block does a branch, a loop or a switch join again? The answers of `infer_branch_merges`, `infer_loop_merges` and
//! `infer_switch_merges` on block numbers: reachability is one bit set per start block, computed once, and "every path from
//! here goes through that block" is a question to the post-dominator tree instead of a walk over the graph per question.
use super::{BodyBlock, LoopMergeInfo};
use crate::dominators::{build_predecessors, dominance, dominates_interval};
use crate::fxhash::HashMap;
use crate::native::tir::TirTerminator;
use std::cell::{OnceCell, RefCell};
use std::rc::Rc;

type Intervals = Vec<Option<(usize, usize)>>;

#[derive(Clone)]
struct Bits(Vec<u64>);

impl Bits {
    fn new(n: usize) -> Self {
        Bits(vec![0; n.div_ceil(64)])
    }
    fn has(&self, i: usize) -> bool {
        self.0.get(i / 64).is_some_and(|word| word >> (i % 64) & 1 != 0)
    }
    /// Whether the bit was new.
    fn add(&mut self, i: usize) -> bool {
        let old = self.0[i / 64];
        self.0[i / 64] |= 1 << (i % 64);
        old != self.0[i / 64]
    }
}

/// What a path that never comes to the asked block may end in and still count as arriving there.
#[derive(Clone, Copy)]
enum DeadEnds {
    /// Nothing. A branch to a label without a block is ignored.
    Ignored = 0,
    /// The same, but a block that ends in `unreachable` is no way out.
    IgnoredUnreachable = 1,
    /// Nothing, and a branch to a label without a block is a way out.
    Unknown = 2,
}

struct DenseLoop {
    merge: usize,
    continue_target: usize,
}

/// The blocks by position; a branch target without a block has a number from `n` on.
struct DenseCfg<'a> {
    n: usize,
    labels: Vec<&'a str>,
    /// All targets of a block, in the order of `block_successors`.
    targets: Vec<Vec<usize>>,
    /// Those that are blocks.
    successors: Vec<Vec<usize>>,
    predecessors: Vec<Vec<usize>>,
    conditional: Vec<Option<(usize, usize)>>,
    jump: Vec<Option<usize>>,
    is_switch: Vec<bool>,
    unreachable: Vec<bool>,
    reach: RefCell<Vec<Option<Rc<Bits>>>>,
    post: [OnceCell<Intervals>; 3],
}

impl<'a> DenseCfg<'a> {
    fn new(blocks: &'a [BodyBlock]) -> Self {
        let n = blocks.len();
        let mut labels: Vec<&'a str> = blocks.iter().map(|b| b.name.as_str()).collect();
        let mut index: HashMap<&'a str, usize> = HashMap::default();
        index.reserve(n);
        index.extend(labels.iter().enumerate().map(|(i, name)| (*name, i)));
        let mut number = |label: &'a str| {
            *index.entry(label).or_insert_with(|| {
                labels.push(label);
                labels.len() - 1
            })
        };
        let mut cfg = DenseCfg {
            n,
            labels: Vec::new(),
            targets: Vec::with_capacity(n),
            successors: Vec::with_capacity(n),
            predecessors: Vec::new(),
            conditional: vec![None; n],
            jump: vec![None; n],
            is_switch: vec![false; n],
            unreachable: vec![false; n],
            reach: RefCell::new(vec![None; n]),
            post: Default::default(),
        };
        for (i, block) in blocks.iter().enumerate() {
            let mut targets = Vec::new();
            match block.typed.as_ref().map(|carrier| &carrier.terminator) {
                Some(TirTerminator::Br(target)) => {
                    let target = number(target);
                    cfg.jump[i] = Some(target);
                    targets.push(target);
                }
                Some(TirTerminator::BrCond { t, f, .. }) => {
                    let (t, f) = (number(t), number(f));
                    cfg.conditional[i] = Some((t, f));
                    targets.extend([t, f]);
                }
                Some(TirTerminator::Switch { default, cases, .. }) => {
                    let mut names: Vec<&'a str> = Vec::with_capacity(cases.len() + 1);
                    names.push(default);
                    names.extend(cases.iter().map(|(_, label)| label.as_str()));
                    names.sort_unstable();
                    names.dedup();
                    targets.extend(names.into_iter().map(&mut number));
                    cfg.is_switch[i] = true;
                }
                Some(TirTerminator::Unreachable) => cfg.unreachable[i] = true,
                Some(TirTerminator::Ret(_)) | None => {}
            }
            cfg.targets.push(targets);
        }
        cfg.predecessors = vec![Vec::new(); labels.len()];
        for (i, targets) in cfg.targets.iter().enumerate() {
            for target in targets {
                cfg.predecessors[*target].push(i);
            }
            cfg.successors.push(targets.iter().copied().filter(|t| *t < n).collect());
        }
        cfg.labels = labels;
        cfg
    }

    fn name(&self, label: usize) -> String {
        self.labels[label].to_owned()
    }

    fn walk(&self, start: usize, excluded: Option<usize>, next: &[Vec<usize>]) -> Bits {
        let mut seen = Bits::new(self.n);
        let mut pending = vec![start];
        while let Some(node) = pending.pop() {
            if node < self.n && Some(node) != excluded && seen.add(node) {
                pending.extend_from_slice(&next[node]);
            }
        }
        seen
    }

    /// The blocks that can be reached from `start`, itself included; none for a label without a block.
    fn reachable(&self, start: usize) -> Rc<Bits> {
        if start >= self.n {
            return Rc::new(Bits(Vec::new()));
        }
        if let Some(known) = &self.reach.borrow()[start] {
            return Rc::clone(known);
        }
        let seen = Rc::new(self.walk(start, None, &self.successors));
        self.reach.borrow_mut()[start] = Some(Rc::clone(&seen));
        seen
    }

    /// Whether no way out of the function is reachable from `start` without passing `target`; a path that runs in a circle
    /// for ever is none. With one virtual exit behind all ways out, that is: no way out can be reached at all, or `target`
    /// post-dominates `start`.
    fn all_paths_reach(&self, start: usize, target: usize, ends: DeadEnds) -> bool {
        if start >= self.n || target >= self.n {
            return false;
        }
        let post = self.post[ends as usize].get_or_init(|| {
            // the reversed graph, the virtual exit first
            let mut reversed = vec![Vec::new(); self.n + 1];
            for (i, successors) in self.successors.iter().enumerate() {
                let leaves = match ends {
                    DeadEnds::Ignored => successors.is_empty(),
                    DeadEnds::IgnoredUnreachable => successors.is_empty() && !self.unreachable[i],
                    DeadEnds::Unknown => successors.is_empty() || successors.len() < self.targets[i].len(),
                };
                if leaves {
                    reversed[0].push(i + 1);
                }
                for successor in successors {
                    reversed[successor + 1].push(i + 1);
                }
            }
            dominance(&reversed, &build_predecessors(&reversed)).1
        });
        start == target || post[start + 1].is_none() || dominates_interval(post, target + 1, start + 1)
    }

    fn loop_merges(&self) -> Vec<Option<DenseLoop>> {
        let mut merges: Vec<Option<DenseLoop>> = (0..self.n).map(|_| None).collect();
        let mut dominators: Option<Intervals> = None;
        for header in 0..self.n {
            if !self.predecessors[header].iter().any(|pred| *pred >= header) {
                continue;
            }
            let dominators =
                dominators.get_or_insert_with(|| dominance(&self.successors, &self.predecessors[..self.n]).1);
            let back: Vec<usize> = self.predecessors[header]
                .iter()
                .copied()
                .filter(|&pred| pred >= header && (pred == header || dominates_interval(dominators, header, pred)))
                .collect();
            if back.is_empty() {
                continue;
            }
            let mut nodes = Bits::new(self.n);
            nodes.add(header);
            let mut pending = back.clone();
            while let Some(node) = pending.pop() {
                if nodes.add(node) {
                    pending.extend_from_slice(&self.predecessors[node]);
                }
            }
            merges[header] = self
                .continue_target(header, &back, &nodes)
                .and_then(|continue_target| Some(DenseLoop { merge: self.loop_exit(header, &nodes)?, continue_target }));
        }
        merges
    }

    fn continue_target(&self, header: usize, back: &[usize], nodes: &Bits) -> Option<usize> {
        if back.len() == 1 && back[0] != header {
            return Some(back[0]);
        }
        self.targets[header]
            .iter()
            .copied()
            .filter(|target| nodes.has(*target))
            .find(|target| {
                let seen = self.reachable(*target);
                back.iter().all(|pred| seen.has(*pred))
            })
            .or_else(|| back.iter().copied().filter(|pred| *pred != header).min())
    }

    fn loop_exit(&self, header: usize, nodes: &Bits) -> Option<usize> {
        let mut exits: Vec<usize> = (0..self.n)
            .filter(|node| nodes.has(*node))
            .flat_map(|node| self.targets[node].iter().copied())
            .filter(|target| !nodes.has(*target))
            .collect();
        exits.sort_unstable();
        exits.dedup();
        if let [exit] = exits[..] {
            return Some(exit);
        }
        let seen: Vec<_> = exits.iter().map(|exit| self.reachable(*exit)).collect();
        (header + 1..self.n).find(|candidate| seen.iter().all(|seen| seen.has(*candidate)))
    }

    fn switch_merges(&self) -> Vec<Option<usize>> {
        (0..self.n)
            .map(|block| {
                if !self.is_switch[block] {
                    return None;
                }
                let live: Vec<usize> = self.targets[block]
                    .iter()
                    .copied()
                    .filter(|target| !self.is_unreachable(*target))
                    .collect();
                if live.is_empty() {
                    return None;
                }
                let seen: Vec<_> = live.iter().map(|target| self.reachable(*target)).collect();
                (block + 1..self.n).find(|candidate| {
                    seen.iter().all(|seen| seen.has(*candidate))
                        && live.iter().all(|target| self.all_paths_reach(*target, *candidate, DeadEnds::Unknown))
                })
            })
            .collect()
    }

    fn is_unreachable(&self, label: usize) -> bool {
        label < self.n && self.unreachable[label]
    }

    fn jump(&self, label: usize) -> Option<usize> {
        self.jump.get(label).copied().flatten()
    }
}

/// Everything about one conditional branch that does not depend on the merges found so far.
#[derive(Default)]
struct BranchFacts {
    /// The nearest later block both arms come to.
    common: Option<Option<usize>>,
    /// Whether that merge is refused because another path enters the arms, per merge asked about.
    entered: Vec<(usize, bool)>,
}

pub(in crate::native) struct StructuredMerges {
    pub(in crate::native) branches: HashMap<(String, String), String>,
    pub(in crate::native) loops: HashMap<String, LoopMergeInfo>,
    pub(in crate::native) switches: HashMap<String, String>,
}

pub(in crate::native) fn infer_merges(blocks: &[BodyBlock]) -> StructuredMerges {
    let cfg = DenseCfg::new(blocks);
    let loops = cfg.loop_merges();
    let switches = cfg.switch_merges();
    StructuredMerges {
        branches: branch_merges(&cfg, blocks, &loops, &switches),
        loops: named_loops(&cfg, &loops),
        switches: named_switches(&cfg, &switches),
    }
}

pub(in crate::native) fn infer_loop_merges(blocks: &[BodyBlock]) -> HashMap<String, LoopMergeInfo> {
    let cfg = DenseCfg::new(blocks);
    named_loops(&cfg, &cfg.loop_merges())
}

pub(in crate::native) fn infer_switch_merges(blocks: &[BodyBlock]) -> HashMap<String, String> {
    let is_switch = |block: &BodyBlock| {
        block.typed.as_ref().is_some_and(|carrier| matches!(carrier.terminator, TirTerminator::Switch { .. }))
    };
    if !blocks.iter().any(is_switch) {
        return HashMap::default();
    }
    let cfg = DenseCfg::new(blocks);
    named_switches(&cfg, &cfg.switch_merges())
}

pub(in crate::native) fn infer_branch_merges(blocks: &[BodyBlock]) -> HashMap<(String, String), String> {
    let cfg = DenseCfg::new(blocks);
    branch_merges(&cfg, blocks, &cfg.loop_merges(), &cfg.switch_merges())
}

fn named_loops(cfg: &DenseCfg<'_>, loops: &[Option<DenseLoop>]) -> HashMap<String, LoopMergeInfo> {
    let mut named = HashMap::default();
    for (header, info) in loops.iter().enumerate() {
        if let Some(info) = info {
            let info = LoopMergeInfo { merge: cfg.name(info.merge), continue_target: cfg.name(info.continue_target) };
            named.insert(cfg.name(header), info);
        }
    }
    named
}

fn named_switches(cfg: &DenseCfg<'_>, switches: &[Option<usize>]) -> HashMap<String, String> {
    let mut named = HashMap::default();
    for (block, merge) in switches.iter().enumerate() {
        if let Some(merge) = merge {
            named.insert(cfg.name(block), cfg.name(*merge));
        }
    }
    named
}

fn branch_merges(
    cfg: &DenseCfg<'_>,
    blocks: &[BodyBlock],
    loops: &[Option<DenseLoop>],
    switches: &[Option<usize>],
) -> HashMap<(String, String), String> {
    use DeadEnds::{Ignored, IgnoredUnreachable};
    let loop_at = |label: usize| loops.get(label).and_then(Option::as_ref);
    let switch_at = |label: usize| switches.get(label).copied().flatten();
    let conditional_at = |label: usize| cfg.conditional.get(label).copied().flatten();
    // the other target of a conditional block that branches to `body`
    let through_shared_body = |body: usize, conditional: usize| {
        let (t, f) = conditional_at(conditional)?;
        if t == body {
            Some(f)
        } else if f == body {
            Some(t)
        } else {
            None
        }
    };
    let mut facts: Vec<BranchFacts> = (0..cfg.n).map(|_| BranchFacts::default()).collect();
    let mut merges: HashMap<(usize, usize), usize> = HashMap::default();
    let mut named = HashMap::default();
    loop {
        let mut changed = false;
        for block in 0..cfg.n {
            let Some((t, f)) = cfg.conditional[block] else {
                continue;
            };
            if merges.contains_key(&(t, f)) {
                continue;
            }
            let structured_merge = |label: usize| {
                switch_at(label)
                    .or_else(|| loop_at(label).map(|info| info.merge))
                    .or_else(|| merges.get(&conditional_at(label)?).copied())
            };
            let (t_exit, f_exit) = (cfg.jump(t), cfg.jump(f));
            let (t_merge, f_merge) = (structured_merge(t), structured_merge(f));
            let t_reaches_f = cfg.reachable(t).has(f);
            let f_reaches_t = cfg.reachable(f).has(t);
            let is_loop_continue = loop_at(t).is_some_and(|i| i.merge == f && i.continue_target == block)
                || loop_at(f).is_some_and(|i| i.merge == t && i.continue_target == block);
            let both_reach = |merge: usize| {
                cfg.all_paths_reach(t, merge, Ignored) && cfg.all_paths_reach(f, merge, Ignored)
            };
            let behind = |body: usize, conditional: usize| {
                (loop_at(conditional).is_none() && switch_at(conditional).is_none())
                    .then(|| through_shared_body(body, conditional))
                    .flatten()
                    .filter(|candidate| both_reach(*candidate))
            };
            let merge = match (t_exit, f_exit) {
                (Some(a), Some(b)) if a == b => Some(a),
                (Some(a), _) if a == f => Some(a),
                (_, Some(b)) if b == t => Some(b),
                (Some(a), _) if f_merge == Some(a) && cfg.all_paths_reach(f, a, Ignored) => Some(a),
                (_, Some(b)) if t_merge == Some(b) && cfg.all_paths_reach(t, b, Ignored) => Some(b),
                _ => {
                    if let Some(merge) = behind(t, f).or_else(|| behind(f, t)) {
                        Some(merge)
                    } else if t_merge.is_some_and(|merge| f_merge == Some(merge) && both_reach(merge)) {
                        t_merge
                    } else if f_reaches_t && !t_reaches_f && !is_loop_continue && cfg.all_paths_reach(f, t, Ignored) {
                        Some(t)
                    } else if t_reaches_f && !f_reaches_t && !is_loop_continue && cfg.all_paths_reach(t, f, Ignored) {
                        Some(f)
                    } else if switch_at(t) == Some(f) {
                        Some(f)
                    } else if switch_at(f) == Some(t) {
                        Some(t)
                    } else if cfg.is_unreachable(f) || cfg.is_unreachable(t) {
                        let arm = if cfg.is_unreachable(f) { t } else { f };
                        *facts[block].common.get_or_insert_with(|| {
                            let seen = cfg.reachable(arm);
                            (block + 1..cfg.n)
                                .find(|c| seen.has(*c) && cfg.all_paths_reach(arm, *c, IgnoredUnreachable))
                        })
                    } else if loop_at(t).is_some_and(|i| i.merge == f && i.continue_target != block) {
                        Some(f)
                    } else if loop_at(f).is_some_and(|i| i.merge == t && i.continue_target != block) {
                        Some(t)
                    } else if !is_loop_continue {
                        *facts[block].common.get_or_insert_with(|| {
                            let without_header = |arm: usize| {
                                let seen = cfg.reachable(arm);
                                if seen.has(block) {
                                    Rc::new(cfg.walk(arm, Some(block), &cfg.successors))
                                } else {
                                    seen
                                }
                            };
                            let (from_t, from_f) = (without_header(t), without_header(f));
                            (block + 1..cfg.n).find(|c| {
                                from_t.has(*c)
                                    && from_f.has(*c)
                                    && cfg.all_paths_reach(t, *c, IgnoredUnreachable)
                                    && cfg.all_paths_reach(f, *c, IgnoredUnreachable)
                            })
                        })
                    } else {
                        None
                    }
                }
            };
            let Some(merge) = merge else {
                continue;
            };
            let target_is_structured =
                [t, f].into_iter().any(|label| loop_at(label).is_some() || switch_at(label).is_some());
            if !target_is_structured {
                let entered = &mut facts[block].entered;
                let refused = match entered.iter().find(|(asked, _)| *asked == merge) {
                    Some((_, refused)) => *refused,
                    None => {
                        let refused = entered_from_outside(cfg, blocks, block, (t, f), merge);
                        entered.push((merge, refused));
                        refused
                    }
                };
                if refused {
                    continue;
                }
            }
            merges.insert((t, f), merge);
            named.insert((cfg.name(t), cfg.name(f)), cfg.name(merge));
            changed = true;
        }
        if !changed {
            return named;
        }
    }
}

/// Whether a block that the header does not reach branches into the arms, and that cannot be repaired.
fn entered_from_outside(
    cfg: &DenseCfg<'_>,
    blocks: &[BodyBlock],
    header: usize,
    (t, f): (usize, usize),
    merge: usize,
) -> bool {
    let inside = cfg.reachable(header);
    // a selection of the region itself branches there, and nothing but the block's own code depends on the way taken
    let repairable = |node: usize| {
        let starts_with_phi = blocks.get(node).is_some_and(|block| {
            block.typed.as_ref().and_then(|carrier| carrier.insts.first()).is_some_and(|inst| inst.is_phi())
        });
        !starts_with_phi
            && cfg.jump(node) != Some(merge)
            && cfg.predecessors[node]
                .iter()
                .any(|pred| *pred != node && inside.has(*pred) && cfg.targets[*pred].len() == 2)
    };
    let arm_entered = [t, f].into_iter().any(|body| {
        body != merge
            && cfg.predecessors[body]
                .iter()
                .any(|pred| *pred != header && *pred != t && *pred != f && !inside.has(*pred))
            && !repairable(body)
    });
    if arm_entered || merge >= cfg.n {
        return arm_entered;
    }
    let from_t = cfg.walk(t, Some(merge), &cfg.successors);
    let from_f = cfg.walk(f, Some(merge), &cfg.successors);
    let to_merge = cfg.walk(merge, None, &cfg.predecessors);
    (0..cfg.n).any(|node| {
        node != header
            && node != merge
            && (from_t.has(node) || from_f.has(node))
            && to_merge.has(node)
            && cfg.predecessors[node].iter().any(|pred| !inside.has(*pred))
            && !repairable(node)
    })
}

#[cfg(test)]
mod tests {
    use super::super::{merges_by_name, BlockRole};
    use super::*;

    /// Random graphs with loops, unreachable parts, switches, dead ends and labels without a block.
    #[test]
    fn the_merges_are_those_the_walks_by_name_found() {
        let mut state = 0x2545_f491_4f6c_dd1du64;
        let mut roll = |n: usize| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            (state >> 20) as usize % n
        };
        let (mut branches, mut loops, mut switches) = (0, 0, 0);
        for round in 0..20_000 {
            let n = 2 + roll(12);
            // some rounds mostly go forwards, as real functions do
            let forwards = roll(10);
            let blocks: Vec<BodyBlock> = (0..n)
                .map(|i| {
                    let mut target = || {
                        if roll(60) == 0 {
                            "%nowhere".to_owned()
                        } else if roll(10) < forwards && i + 1 < n {
                            format!("%b{}", i + 1 + roll((n - i - 1).min(3)))
                        } else {
                            format!("%b{}", roll(n))
                        }
                    };
                    let (a, b, c) = (target(), target(), target());
                    let last = match roll(12) {
                        0 if i > 0 => "ret void".to_owned(),
                        1 if i > 0 => "unreachable".to_owned(),
                        2 => format!("switch i32 %s, label {a} [ i32 0, label {b} i32 1, label {c} ]"),
                        3..=6 => format!("br label {a}"),
                        _ => format!("br i1 %c, label {a}, label {b}"),
                    };
                    let mut lines = vec![last];
                    if roll(5) == 0 {
                        lines.insert(0, format!("%p{i} = phi i32 [ 0, %b0 ]"));
                    }
                    let name = format!("%b{i}");
                    let typed = crate::native::tir::lower_block_carrier(&name, &lines, &HashMap::default());
                    assert!(typed.is_some(), "{lines:?}");
                    let role = if roll(6) == 0 { BlockRole::SwitchBypass } else { BlockRole::Normal };
                    BodyBlock { name, role, typed: typed.map(Into::into) }
                })
                .collect();
            let shown = || blocks.iter().map(|b| (b.name.clone(), b.lines())).collect::<Vec<_>>();
            let new = infer_merges(&blocks);
            let old = merges_by_name::infer_branch_merges(&blocks);
            assert_eq!(new.branches, old, "round {round}: {:#?}", shown());
            assert!(new.branches.iter().eq(old.iter()), "round {round}: another order");
            let old = merges_by_name::infer_loop_merges(&blocks);
            assert_eq!(format!("{:?}", new.loops), format!("{old:?}"), "round {round}: {:#?}", shown());
            let old = merges_by_name::infer_switch_merges(&blocks);
            assert_eq!(format!("{:?}", new.switches), format!("{old:?}"), "round {round}: {:#?}", shown());
            branches += new.branches.len();
            loops += new.loops.len();
            switches += new.switches.len();
        }
        assert!(branches > 10_000 && loops > 5_000 && switches > 1_000, "{branches} {loops} {switches}");
    }
}

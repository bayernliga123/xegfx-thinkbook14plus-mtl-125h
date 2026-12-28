use super::blocks::visit_block_successors;
use super::graph::{Cfg, Dominators};
use super::BodyBlock;
use crate::fxhash::{HashMap, HashSet};

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::native) struct NaturalLoop {
    pub(in crate::native) header: String,
    pub(in crate::native) body: Vec<String>,
    pub(in crate::native) latches: Vec<String>,
    pub(in crate::native) exits: Vec<String>,
    pub(in crate::native) parent: Option<String>,
}

#[derive(Clone, Debug, Default)]
pub(in crate::native) struct LoopForest {
    pub(in crate::native) loops: Vec<NaturalLoop>,
    doms: Dominators,
}

impl LoopForest {
    pub(in crate::native) fn dominates(&self, dominator: &str, node: &str) -> bool {
        self.doms.dominates(dominator, node)
    }

    /// `dominates` for many nodes and one dominator.
    pub(in crate::native) fn dominated_by<'a>(&'a self, dominator: &'a str) -> impl Fn(&str) -> bool + 'a {
        self.doms.below(dominator)
    }

    pub(in crate::native) fn record_pass_through(&mut self, name: &str, predecessors: &[String]) {
        self.doms.record_pass_through(name, predecessors);
    }

    pub(in crate::native) fn loop_for_header(&self, header: &str) -> Option<&NaturalLoop> {
        self.loops.iter().find(|l| l.header == header)
    }

    pub(in crate::native) fn idom(&self, node: &str) -> Option<&str> {
        self.doms.idom(node)
    }

    pub(in crate::native) fn structured_plan(&self) -> Vec<LoopPlan> {
        self.structured_plan_ignoring_exits(&HashSet::default())
    }

    pub(in crate::native) fn structured_plan_ignoring_exits(
        &self,
        ignored: &HashSet<String>,
    ) -> Vec<LoopPlan> {
        let all_latches: HashSet<&str> = self
            .loops
            .iter()
            .flat_map(|l| l.latches.iter().map(String::as_str))
            .collect();
        self.loops
            .iter()
            .map(|l| {
                let live_exits = l
                    .exits
                    .iter()
                    .filter(|exit| !ignored.contains(*exit))
                    .cloned()
                    .collect::<Vec<_>>();
                let exits = if live_exits.is_empty() {
                    &l.exits
                } else {
                    &live_exits
                };
                let mut restructure = Vec::new();
                if l.latches.len() > 1 {
                    restructure.push(Restructure::MultipleLatches);
                }
                if exits.len() > 1 {
                    restructure.push(Restructure::MultipleExits);
                }
                if let [exit] = exits.as_slice() {
                    if all_latches.contains(exit.as_str()) {
                        restructure.push(Restructure::MergeIsEnclosingContinue);
                    }
                }
                if exits.is_empty() {
                    restructure.push(Restructure::NoExit);
                }
                LoopPlan {
                    header: l.header.clone(),
                    continue_block: l.latches.first().cloned(),
                    merge_block: exits.first().cloned(),
                    restructure,
                }
            })
            .collect()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::native) struct LoopPlan {
    pub(in crate::native) header: String,
    pub(in crate::native) continue_block: Option<String>,
    pub(in crate::native) merge_block: Option<String>,
    pub(in crate::native) restructure: Vec<Restructure>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::native) enum Restructure {
    MultipleLatches,
    MultipleExits,
    MergeIsEnclosingContinue,
    NoExit,
}

pub(in crate::native) fn analyze(blocks: &[BodyBlock]) -> LoopForest {
    let n = blocks.len();
    if n == 0 {
        return LoopForest::default();
    }
    let mut index: HashMap<&str, usize> = HashMap::default();
    index.reserve(n);
    for (i, b) in blocks.iter().enumerate() {
        index.insert(b.name.as_str(), i);
    }
    let mut dense_succ: Vec<Vec<usize>> = Vec::with_capacity(n);
    for b in blocks {
        let mut targets = Vec::new();
        visit_block_successors(b, |t| {
            if let Some(&idx) = index.get(t) {
                targets.push(idx);
            }
        });
        dense_succ.push(targets);
    }
    let dense_pred = crate::dominators::build_predecessors(&dense_succ);
    let (_, intervals, parents) = crate::dominators::dominance(&dense_succ, &dense_pred);

    let dom_idx = |dominator: usize, node: usize| -> bool {
        if dominator == node {
            return true;
        }
        match (intervals[dominator], intervals[node]) {
            (Some((di, do_)), Some((ni, no))) => di <= ni && no <= do_,
            _ => false,
        }
    };

    let mut latches_by_header: Vec<(usize, Vec<usize>)> = Vec::new();
    let mut header_slot: Vec<usize> = vec![usize::MAX; n];
    for (b, succs) in dense_succ.iter().enumerate() {
        for &t in succs {
            if dom_idx(t, b) {
                let slot = header_slot[t];
                if slot == usize::MAX {
                    header_slot[t] = latches_by_header.len();
                    latches_by_header.push((t, vec![b]));
                } else {
                    latches_by_header[slot].1.push(b);
                }
            }
        }
    }

    struct RawLoop {
        header: usize,
        body_idx: Vec<usize>,
        in_body: Vec<bool>,
        latches_idx: Vec<usize>,
        exits_idx: Vec<usize>,
    }

    let mut raw_loops: Vec<RawLoop> = Vec::with_capacity(latches_by_header.len());
    for (header, mut latches_idx) in latches_by_header {
        latches_idx.sort_unstable();
        latches_idx.dedup();
        let mut in_body = vec![false; n];
        in_body[header] = true;
        let mut body_idx = vec![header];
        let mut stack = Vec::with_capacity(latches_idx.len());
        for &l in &latches_idx {
            if !in_body[l] {
                in_body[l] = true;
                body_idx.push(l);
                stack.push(l);
            }
        }
        while let Some(node) = stack.pop() {
            if node == header {
                continue;
            }
            for &pred in &dense_pred[node] {
                if !in_body[pred] {
                    in_body[pred] = true;
                    body_idx.push(pred);
                    stack.push(pred);
                }
            }
        }
        let mut seen_exit = vec![false; n];
        let mut exits_idx = Vec::new();
        for &node in &body_idx {
            for &t in &dense_succ[node] {
                if !in_body[t] && !seen_exit[t] {
                    seen_exit[t] = true;
                    exits_idx.push(t);
                }
            }
        }
        raw_loops.push(RawLoop {
            header,
            body_idx,
            in_body,
            latches_idx,
            exits_idx,
        });
    }

    let num_loops = raw_loops.len();
    let mut loops: Vec<NaturalLoop> = Vec::with_capacity(num_loops);
    for i in 0..num_loops {
        let mut best: Option<usize> = None;
        for j in 0..num_loops {
            if i == j || raw_loops[i].header == raw_loops[j].header {
                continue;
            }
            if raw_loops[j].in_body[raw_loops[i].header]
                && raw_loops[i].body_idx.len() < raw_loops[j].body_idx.len()
                && raw_loops[i]
                    .body_idx
                    .iter()
                    .all(|&node| raw_loops[j].in_body[node])
            {
                match best {
                    Some(b) if raw_loops[b].body_idx.len() <= raw_loops[j].body_idx.len() => {}
                    _ => best = Some(j),
                }
            }
        }
        let parent = best.map(|j| blocks[raw_loops[j].header].name.clone());
        let mut body: Vec<String> = raw_loops[i]
            .body_idx
            .iter()
            .map(|&idx| blocks[idx].name.clone())
            .collect();
        body.sort();
        let mut latches: Vec<String> = raw_loops[i]
            .latches_idx
            .iter()
            .map(|&idx| blocks[idx].name.clone())
            .collect();
        latches.sort();
        let mut exits: Vec<String> = raw_loops[i]
            .exits_idx
            .iter()
            .map(|&idx| blocks[idx].name.clone())
            .collect();
        exits.sort();
        loops.push(NaturalLoop {
            header: blocks[raw_loops[i].header].name.clone(),
            body,
            latches,
            exits,
            parent,
        });
    }

    loops.sort_by(|a, b| a.header.cmp(&b.header));
    let names = blocks.iter().map(|b| b.name.clone()).collect();
    LoopForest {
        loops,
        doms: Dominators::from_dense(names, parents, intervals),
    }
}

pub(in crate::native) fn analyze_reusing_natural_loops(
    blocks: &[BodyBlock],
    loops: &[NaturalLoop],
) -> LoopForest {
    let n = blocks.len();
    if n == 0 {
        return LoopForest::default();
    }
    let mut index: HashMap<&str, usize> = HashMap::default();
    index.reserve(n);
    for (i, b) in blocks.iter().enumerate() {
        index.insert(b.name.as_str(), i);
    }
    let mut dense_succ: Vec<Vec<usize>> = Vec::with_capacity(n);
    for b in blocks {
        let mut targets = Vec::new();
        visit_block_successors(b, |t| {
            if let Some(&idx) = index.get(t) {
                targets.push(idx);
            }
        });
        dense_succ.push(targets);
    }
    let dense_pred = crate::dominators::build_predecessors(&dense_succ);
    let (_, intervals, parents) = crate::dominators::dominance(&dense_succ, &dense_pred);
    let names = blocks.iter().map(|b| b.name.clone()).collect();
    LoopForest {
        loops: loops.to_vec(),
        doms: Dominators::from_dense(names, parents, intervals),
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::native) struct IrreducibleRegion {
    pub(in crate::native) nodes: Vec<String>,
    pub(in crate::native) entries: Vec<String>,
}

pub(in crate::native) fn irreducible_regions(blocks: &[BodyBlock]) -> Vec<IrreducibleRegion> {
    let cfg = match Cfg::from_blocks(blocks) {
        Some(cfg) => cfg,
        None => return Vec::new(),
    };
    let succ = &cfg.successors;
    let reachable = cfg.reachable_from(&cfg.entry);

    let mut preds: HashMap<String, Vec<String>> = HashMap::default();
    for n in &reachable {
        for t in succ.get(n).into_iter().flatten() {
            if reachable.contains(t) {
                preds.entry(t.clone()).or_default().push(n.clone());
            }
        }
    }

    let mut visited: HashSet<String> = HashSet::default();
    let mut finish_order: Vec<String> = Vec::new();
    for start in blocks
        .iter()
        .map(|b| &b.name)
        .filter(|n| reachable.contains(*n))
    {
        if visited.contains(start) {
            continue;
        }
        let mut dfs: Vec<(String, usize)> = vec![(start.clone(), 0)];
        visited.insert(start.clone());
        while let Some((node, ci)) = dfs.last().cloned() {
            let next = succ
                .get(&node)
                .and_then(|s| s.iter().filter(|t| reachable.contains(*t)).nth(ci));
            match next {
                Some(child) => {
                    dfs.last_mut().unwrap().1 += 1;
                    if visited.insert(child.clone()) {
                        dfs.push((child.clone(), 0));
                    }
                }
                None => {
                    finish_order.push(node);
                    dfs.pop();
                }
            }
        }
    }

    let mut assigned: HashSet<String> = HashSet::default();
    let mut regions: Vec<IrreducibleRegion> = Vec::new();
    for root in finish_order.iter().rev() {
        if assigned.contains(root) {
            continue;
        }
        let mut scc: Vec<String> = Vec::new();
        let mut st = vec![root.clone()];
        assigned.insert(root.clone());
        while let Some(n) = st.pop() {
            scc.push(n.clone());
            for p in preds.get(&n).into_iter().flatten() {
                if assigned.insert(p.clone()) {
                    st.push(p.clone());
                }
            }
        }

        let scc_set: HashSet<&str> = scc.iter().map(String::as_str).collect();
        let is_cycle = scc.len() > 1
            || succ
                .get(&scc[0])
                .is_some_and(|s| s.iter().any(|t| t == &scc[0]));
        if !is_cycle {
            continue;
        }

        let mut entries: Vec<String> = scc
            .iter()
            .filter(|n| {
                **n == cfg.entry
                    || preds
                        .get(*n)
                        .into_iter()
                        .flatten()
                        .any(|p| !scc_set.contains(p.as_str()))
            })
            .cloned()
            .collect();
        if entries.len() > 1 {
            entries.sort();
            let mut nodes = scc;
            nodes.sort();
            regions.push(IrreducibleRegion { nodes, entries });
        }
    }
    regions.sort_by(|a, b| a.nodes.first().cmp(&b.nodes.first()));
    regions
}

pub(in crate::native) fn post_idom(blocks: &[BodyBlock]) -> HashMap<String, String> {
    post_idom_cut(blocks, &HashSet::default())
}

fn post_idom_cut_dense(
    blocks: &[BodyBlock],
    cut: &HashSet<(String, String)>,
) -> Option<(Vec<usize>, Vec<Option<usize>>, Vec<usize>)> {
    let n = blocks.len();
    if n == 0 {
        return None;
    }
    let mut index: HashMap<&str, usize> = HashMap::default();
    index.reserve(n);
    for (i, b) in blocks.iter().enumerate() {
        index.insert(b.name.as_str(), i);
    }
    let cut_idx: HashSet<(usize, usize)> = if cut.is_empty() {
        HashSet::default()
    } else {
        cut.iter()
            .filter_map(|(src, dst)| {
                Some((*index.get(src.as_str())?, *index.get(dst.as_str())?))
            })
            .collect()
    };
    let mut fsucc: Vec<Vec<usize>> = Vec::with_capacity(n);
    for (i, b) in blocks.iter().enumerate() {
        let mut kept = Vec::new();
        visit_block_successors(b, |t| {
            if let Some(&dst) = index.get(t) {
                if cut_idx.is_empty() || !cut_idx.contains(&(i, dst)) {
                    kept.push(dst);
                }
            }
        });
        fsucc.push(kept);
    }

    let mut reachable = vec![false; n];
    let mut stack = vec![0usize];
    reachable[0] = true;
    while let Some(u) = stack.pop() {
        for &t in &fsucc[u] {
            if !reachable[t] {
                reachable[t] = true;
                stack.push(t);
            }
        }
    }

    let mut order_idx: Vec<usize> = (0..n).filter(|&i| reachable[i]).collect();
    order_idx.sort_by(|&a, &b| blocks[a].name.cmp(&blocks[b].name));

    let mut pos = vec![usize::MAX; n];
    for (slot, &b_idx) in order_idx.iter().enumerate() {
        pos[b_idx] = slot + 1;
    }

    let mut exits = Vec::new();
    for &u in &order_idx {
        if fsucc[u].is_empty() {
            exits.push(pos[u]);
        }
    }
    if exits.is_empty() {
        return None;
    }

    let mut rsucc: Vec<Vec<usize>> = vec![Vec::new(); order_idx.len() + 1];
    rsucc[0] = exits.clone();
    for &u in &order_idx {
        let pu = pos[u];
        for &t in &fsucc[u] {
            if reachable[t] {
                rsucc[pos[t]].push(pu);
            }
        }
    }
    for e_pos in exits {
        rsucc[e_pos].push(0);
    }

    let rpreds = crate::dominators::build_predecessors(&rsucc);
    let (_, _, parents) = crate::dominators::dominance(&rsucc, &rpreds);
    Some((order_idx, parents, pos))
}

fn post_idom_cut(blocks: &[BodyBlock], cut: &HashSet<(String, String)>) -> HashMap<String, String> {
    let Some((order_idx, parents, _)) = post_idom_cut_dense(blocks, cut) else {
        return HashMap::default();
    };
    let mut out = HashMap::default();
    out.reserve(order_idx.len());
    for (slot, &b_idx) in order_idx.iter().enumerate() {
        let node_pos = slot + 1;
        if let Some(parent_pos) = parents[node_pos] {
            if parent_pos != 0 && parent_pos != node_pos {
                let dom_idx = order_idx[parent_pos - 1];
                if blocks[b_idx].name != blocks[dom_idx].name {
                    out.insert(blocks[b_idx].name.clone(), blocks[dom_idx].name.clone());
                }
            }
        }
    }
    out
}

fn terminal_switch_unreachable_edges(blocks: &[BodyBlock]) -> HashSet<(String, String)> {
    let unreachable_targets: HashSet<&str> = blocks
        .iter()
        .filter(|block| {
            block.typed.as_ref().is_some_and(|typed| {
                typed.insts.is_empty()
                    && matches!(
                        typed.terminator,
                        crate::native::tir::TirTerminator::Unreachable
                    )
            })
        })
        .map(|block| block.name.as_str())
        .collect();
    if unreachable_targets.is_empty() {
        return HashSet::default();
    }
    let mut terminal_switch_edges = HashSet::default();
    for block in blocks {
        let is_switch = block.typed.as_ref().is_some_and(|typed| {
            matches!(
                typed.terminator,
                crate::native::tir::TirTerminator::Switch { .. }
            )
        });
        if !is_switch {
            continue;
        }
        visit_block_successors(block, |target| {
            if unreachable_targets.contains(target) {
                terminal_switch_edges.insert((block.name.clone(), target.to_string()));
            }
        });
    }
    terminal_switch_edges
}

pub(in crate::native) fn selection_merges(
    blocks: &[BodyBlock],
    forest: &LoopForest,
) -> HashMap<String, String> {
    let terminal_switch_edges = terminal_switch_unreachable_edges(blocks);
    let pidom = if terminal_switch_edges.is_empty() {
        post_idom(blocks)
    } else {
        post_idom_cut(blocks, &terminal_switch_edges)
    };
    selection_merges_from_pidom(blocks, forest, &pidom)
}

pub(in crate::native) fn selection_merge_for_header(
    blocks: &[BodyBlock],
    forest: &LoopForest,
    header: &str,
) -> Option<String> {
    if forest.loops.iter().any(|l| l.header == header) {
        return None;
    }
    let header_idx = blocks.iter().position(|b| b.name == header)?;
    let block_names: HashSet<&str> = blocks.iter().map(|b| b.name.as_str()).collect();
    let mut first: Option<&str> = None;
    let mut has_two_distinct = false;
    visit_block_successors(&blocks[header_idx], |s| {
        if block_names.contains(s) {
            match first {
                None => first = Some(s),
                Some(prev) if prev != s => has_two_distinct = true,
                _ => {}
            }
        }
    });
    if !has_two_distinct {
        return None;
    }
    let terminal_switch_edges = terminal_switch_unreachable_edges(blocks);
    let (order_idx, parents, pos) = post_idom_cut_dense(blocks, &terminal_switch_edges)?;
    let node_pos = pos[header_idx];
    if node_pos == usize::MAX {
        return None;
    }
    let parent_pos = parents[node_pos]?;
    if parent_pos == 0 || parent_pos == node_pos {
        return None;
    }
    let dom_name = &blocks[order_idx[parent_pos - 1]].name;
    (dom_name != header).then(|| dom_name.clone())
}

pub(in crate::native) fn break_aware_selection_merges(
    blocks: &[BodyBlock],
    forest: &LoopForest,
    loop_merges: &HashMap<String, super::LoopMergeInfo>,
) -> HashMap<String, String> {
    let cfg = match Cfg::from_blocks(blocks) {
        Some(cfg) => cfg,
        None => return HashMap::default(),
    };
    let mut cut: HashSet<(String, String)> = HashSet::default();
    for l in &forest.loops {
        let Some(info) = loop_merges.get(&l.header) else {
            continue;
        };
        for n in &l.body {
            if n == &l.header {
                continue;
            }
            let succs: Vec<&str> = cfg
                .successors
                .get(n)
                .into_iter()
                .flatten()
                .map(String::as_str)
                .collect();
            if !succs.iter().any(|s| *s == info.merge) {
                continue;
            }
            let is_structural_exit = succs
                .iter()
                .any(|s| *s == info.continue_target || *s == l.header);
            if is_structural_exit {
                continue;
            }
            cut.insert((n.clone(), info.merge.clone()));
        }
    }
    selection_merges_from_pidom(blocks, forest, &post_idom_cut(blocks, &cut))
}

fn selection_merges_from_pidom(
    blocks: &[BodyBlock],
    forest: &LoopForest,
    pidom: &HashMap<String, String>,
) -> HashMap<String, String> {
    let loop_headers: HashSet<&str> = forest.loops.iter().map(|l| l.header.as_str()).collect();
    let block_names: HashSet<&str> = blocks.iter().map(|b| b.name.as_str()).collect();
    let mut merges = HashMap::default();
    for b in blocks {
        if loop_headers.contains(b.name.as_str()) {
            continue;
        }
        let mut first: Option<&str> = None;
        let mut has_two_distinct = false;
        visit_block_successors(b, |successor| {
            if block_names.contains(successor) {
                has_two_distinct |= *first.get_or_insert(successor) != successor;
            }
        });
        if !has_two_distinct {
            continue;
        }
        if let Some(merge) = pidom.get(&b.name) {
            merges.insert(b.name.clone(), merge.clone());
        }
    }
    merges
}

#[cfg(test)]
mod tests {
    use super::*;

    fn blk(name: &str, term: &str) -> BodyBlock {
        let name = format!("%{name}");
        let typed = crate::native::tir::lower_block_carrier(
            &name,
            &[term.to_string()],
            &crate::fxhash::HashMap::default(),
        );
        BodyBlock {
            name,
            role: crate::native::cfg::BlockRole::Normal,
            typed: typed.map(Into::into),
        }
    }

    #[test]
    fn single_self_loop() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br i1 %c, label %h, label %x"),
            blk("x", "ret void"),
        ];
        let f = analyze(&blocks);
        assert_eq!(f.loops.len(), 1);
        let l = &f.loops[0];
        assert_eq!(l.header, "%h");
        assert_eq!(l.latches, vec!["%h".to_string()]);
        assert_eq!(l.exits, vec!["%x".to_string()]);
        assert_eq!(l.parent, None);
    }

    #[test]
    fn simple_loop_with_body() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br i1 %c, label %b, label %x"),
            blk("b", "br label %h"),
            blk("x", "ret void"),
        ];
        let f = analyze(&blocks);
        assert_eq!(f.loops.len(), 1);
        let l = f.loop_for_header("%h").unwrap();
        assert_eq!(l.latches, vec!["%b".to_string()]);
        assert!(l.body.contains(&"%h".to_string()) && l.body.contains(&"%b".to_string()));
        assert_eq!(l.exits, vec!["%x".to_string()]);
    }

    #[test]
    fn dominance_is_correct() {
        let blocks = vec![
            blk("0", "br i1 %c, label %a, label %b"),
            blk("a", "br label %m"),
            blk("b", "br label %m"),
            blk("m", "ret void"),
        ];
        let f = analyze(&blocks);
        assert!(f.dominates("%0", "%m"));
        assert!(f.dominates("%0", "%a"));
        assert!(!f.dominates("%a", "%m"));
        assert!(f.dominates("%m", "%m"));
    }

    #[test]
    fn nested_loops_form_a_forest() {
        let blocks = vec![
            blk("0", "br label %H"),
            blk("H", "br label %G"),
            blk("G", "br i1 %c, label %body, label %L"),
            blk("body", "br label %G"),
            blk("L", "br i1 %d, label %H, label %X"),
            blk("X", "ret void"),
        ];
        let f = analyze(&blocks);
        assert_eq!(f.loops.len(), 2, "{:?}", f.loops);
        let outer = f.loop_for_header("%H").unwrap();
        let inner = f.loop_for_header("%G").unwrap();
        assert_eq!(outer.parent, None);
        assert_eq!(inner.parent, Some("%H".to_string()));
        let outer_body: HashSet<&str> = outer.body.iter().map(String::as_str).collect();
        for n in &inner.body {
            assert!(
                outer_body.contains(n.as_str()),
                "inner {n} not in outer body"
            );
        }
    }

    #[test]
    fn inner_merge_equals_outer_continue_is_detectable() {
        let blocks = vec![
            blk("0", "br label %H"),
            blk("H", "br label %G"),
            blk("G", "br i1 %c, label %b, label %latch"),
            blk("b", "br label %G"),
            blk("latch", "br i1 %d, label %H, label %X"),
            blk("X", "ret void"),
        ];
        let f = analyze(&blocks);
        let inner = f.loop_for_header("%G").unwrap();
        let outer = f.loop_for_header("%H").unwrap();
        assert!(inner.exits.contains(&"%latch".to_string()));
        assert!(outer.latches.contains(&"%latch".to_string()));
    }

    #[test]
    fn structured_plan_marks_simple_loop_directly_structurable() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br i1 %c, label %b, label %x"),
            blk("b", "br label %h"),
            blk("x", "ret void"),
        ];
        let plan = analyze(&blocks).structured_plan();
        assert_eq!(plan.len(), 1);
        assert!(plan[0].restructure.is_empty(), "{:?}", plan[0]);
        assert_eq!(plan[0].continue_block.as_deref(), Some("%b"));
        assert_eq!(plan[0].merge_block.as_deref(), Some("%x"));
    }

    #[test]
    fn structured_plan_flags_merge_is_enclosing_continue() {
        let blocks = vec![
            blk("0", "br label %H"),
            blk("H", "br label %G"),
            blk("G", "br i1 %c, label %b, label %latch"),
            blk("b", "br label %G"),
            blk("latch", "br i1 %d, label %H, label %X"),
            blk("X", "ret void"),
        ];
        let plan = analyze(&blocks).structured_plan();
        let inner = plan.iter().find(|p| p.header == "%G").unwrap();
        assert!(
            inner
                .restructure
                .contains(&Restructure::MergeIsEnclosingContinue),
            "inner loop should be flagged for split: {inner:?}"
        );
        let outer = plan.iter().find(|p| p.header == "%H").unwrap();
        assert!(
            outer.restructure.is_empty(),
            "outer loop is directly structurable: {outer:?}"
        );
    }

    #[test]
    fn structured_plan_flags_multiple_exits() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br i1 %c, label %body, label %x1"),
            blk("body", "br i1 %d, label %h, label %x2"),
            blk("x1", "ret void"),
            blk("x2", "ret void"),
        ];
        let plan = analyze(&blocks).structured_plan();
        let l = plan.iter().find(|p| p.header == "%h").unwrap();
        assert!(
            l.restructure.contains(&Restructure::MultipleExits),
            "two exits should be flagged: {l:?}"
        );
    }

    #[test]
    fn irreducible_back_edge_is_not_a_natural_loop() {
        let blocks = vec![
            blk("0", "br i1 %c, label %a, label %b"),
            blk("a", "br label %b"),
            blk("b", "br i1 %d, label %a, label %x"),
            blk("x", "ret void"),
        ];
        let f = analyze(&blocks);
        assert_eq!(
            f.loops.len(),
            0,
            "irreducible cycle must not be a natural loop: {:?}",
            f.loops
        );
    }

    #[test]
    fn irreducible_regions_empty_for_reducible_loop() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br i1 %c, label %b, label %x"),
            blk("b", "br label %h"),
            blk("x", "ret void"),
        ];
        assert!(
            irreducible_regions(&blocks).is_empty(),
            "a reducible loop has no irreducible region"
        );
    }

    #[test]
    fn irreducible_regions_empty_for_nested_reducible_loops() {
        let blocks = vec![
            blk("0", "br label %H"),
            blk("H", "br label %G"),
            blk("G", "br i1 %c, label %body, label %L"),
            blk("body", "br label %G"),
            blk("L", "br i1 %d, label %H, label %X"),
            blk("X", "ret void"),
        ];
        assert!(
            irreducible_regions(&blocks).is_empty(),
            "nested reducible loops have no irreducible region"
        );
    }

    #[test]
    fn irreducible_regions_detects_multi_entry_cycle() {
        let blocks = vec![
            blk("0", "br i1 %c, label %a, label %b"),
            blk("a", "br label %b"),
            blk("b", "br i1 %d, label %a, label %x"),
            blk("x", "ret void"),
        ];
        let regions = irreducible_regions(&blocks);
        assert_eq!(regions.len(), 1, "{regions:?}");
        assert_eq!(regions[0].nodes, vec!["%a".to_string(), "%b".to_string()]);
        assert_eq!(
            regions[0].entries,
            vec!["%a".to_string(), "%b".to_string()],
            "both cycle nodes are entered from outside"
        );
    }

    #[test]
    fn irreducible_regions_ignores_single_entry_scc() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br label %b"),
            blk("b", "br i1 %d, label %h, label %x"),
            blk("x", "ret void"),
        ];
        assert!(
            irreducible_regions(&blocks).is_empty(),
            "single-entry SCC is reducible"
        );
    }

    #[test]
    fn selection_merge_is_immediate_post_dominator_of_diamond() {
        let blocks = vec![
            blk("H", "br i1 %c, label %a, label %b"),
            blk("a", "br label %m"),
            blk("b", "br label %m"),
            blk("m", "ret void"),
        ];
        let forest = analyze(&blocks);
        let merges = selection_merges(&blocks, &forest);
        assert_eq!(merges.get("%H").map(String::as_str), Some("%m"));
        assert!(!merges.contains_key("%a"));
    }

    #[test]
    fn selection_merge_nested_if() {
        let blocks = vec![
            blk("H", "br i1 %c, label %G, label %e"),
            blk("G", "br i1 %d, label %g1, label %g2"),
            blk("g1", "br label %gm"),
            blk("g2", "br label %gm"),
            blk("gm", "br label %m"),
            blk("e", "br label %m"),
            blk("m", "ret void"),
        ];
        let forest = analyze(&blocks);
        let merges = selection_merges(&blocks, &forest);
        assert_eq!(merges.get("%H").map(String::as_str), Some("%m"));
        assert_eq!(merges.get("%G").map(String::as_str), Some("%gm"));
    }

    #[test]
    fn switch_merge_ignores_terminal_unreachable_arm() {
        let blocks = vec![
            blk(
                "sw",
                "switch i32 %s, label %dead [ i32 0, label %a i32 1, label %b ]",
            ),
            blk("a", "br label %m"),
            blk("b", "br label %m"),
            blk("dead", "unreachable"),
            blk("m", "ret void"),
        ];
        let forest = analyze(&blocks);
        let merges = selection_merges(&blocks, &forest);
        assert_eq!(merges.get("%sw").map(String::as_str), Some("%m"));
    }

    #[test]
    fn selection_merge_skips_loop_header() {
        let blocks = vec![
            blk("0", "br label %h"),
            blk("h", "br i1 %c, label %b, label %x"),
            blk("b", "br label %h"),
            blk("x", "ret void"),
        ];
        let forest = analyze(&blocks);
        let merges = selection_merges(&blocks, &forest);
        assert!(
            !merges.contains_key("%h"),
            "loop header must not get a selection merge: {merges:?}"
        );
    }

    #[test]
    fn break_aware_selection_merge_moves_guarded_break_off_loop_merge() {
        let blocks = vec![
            blk("entry", "br label %h"),
            blk("h", "br label %S"),
            blk("S", "br i1 %c, label %body, label %m"),
            blk("body", "br label %latch"),
            blk("latch", "br i1 %d, label %h, label %m"),
            blk("m", "ret void"),
        ];
        let forest = analyze(&blocks);
        let plain = selection_merges(&blocks, &forest);
        assert_eq!(
            plain.get("%S").map(String::as_str),
            Some("%m"),
            "plain: {plain:?}"
        );
        let mut loop_merges = HashMap::default();
        loop_merges.insert(
            "%h".to_string(),
            super::super::LoopMergeInfo {
                merge: "%m".to_string(),
                continue_target: "%latch".to_string(),
            },
        );
        let ba = break_aware_selection_merges(&blocks, &forest, &loop_merges);
        assert_eq!(
            ba.get("%S").map(String::as_str),
            Some("%body"),
            "break-aware S should reconverge at its non-break arm: {ba:?}"
        );
        assert_eq!(ba.get("%latch").map(String::as_str), Some("%m"), "{ba:?}");
    }

    #[test]
    fn post_idom_handles_multiple_returns() {
        let blocks = vec![
            blk("H", "br i1 %c, label %a, label %b"),
            blk("a", "ret void"),
            blk("b", "ret void"),
        ];
        let pidom = post_idom(&blocks);
        assert!(!pidom.contains_key("%H"), "{pidom:?}");
        let forest = analyze(&blocks);
        assert!(selection_merges(&blocks, &forest).is_empty());
    }
}

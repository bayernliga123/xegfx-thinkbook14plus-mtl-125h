//! The same three answers by names and walks, as they were computed before `dense`: what the tests compare it with.
use super::blocks::{
    block_is_unreachable, block_successors, conditional_branch_targets, switch_targets, unconditional_branch_target,
    ExactSwitchReachability,
};
use super::graph::{reachable_from, Cfg};
use super::{BlockRole, BodyBlock, LoopMergeInfo};
use crate::fxhash::{HashMap, HashSet};

struct IndexedReachability {
    index: HashMap<String, usize>,
    names: Vec<String>,
    successors: Vec<Vec<usize>>,
    unreachable: Vec<bool>,
}

impl IndexedReachability {
    fn new(blocks: &[BodyBlock], successors: &HashMap<String, Vec<String>>) -> Self {
        let names = blocks.iter().map(|block| block.name.clone()).collect();
        let index = blocks
            .iter()
            .enumerate()
            .map(|(idx, block)| (block.name.clone(), idx))
            .collect::<HashMap<_, _>>();
        let successors = blocks
            .iter()
            .map(|block| {
                successors
                    .get(&block.name)
                    .into_iter()
                    .flatten()
                    .filter_map(|successor| index.get(successor).copied())
                    .collect()
            })
            .collect();
        let unreachable = blocks
            .iter()
            .map(|block| {
                block.typed.as_ref().is_some_and(|carrier| {
                    matches!(
                        carrier.terminator,
                        crate::native::tir::TirTerminator::Unreachable
                    )
                })
            })
            .collect();
        Self {
            index,
            names,
            successors,
            unreachable,
        }
    }

    fn reachable(&self, start: &str, excluded: Option<&str>) -> Vec<bool> {
        let mut seen = vec![false; self.successors.len()];
        let Some(&start) = self.index.get(start) else {
            return seen;
        };
        let excluded = excluded.and_then(|name| self.index.get(name).copied());
        let mut pending = vec![start];
        while let Some(node) = pending.pop() {
            if Some(node) == excluded || seen[node] {
                continue;
            }
            seen[node] = true;
            pending.extend(self.successors[node].iter().copied());
        }
        seen
    }

    fn contains(&self, reachable: &[bool], name: &str) -> bool {
        self.index
            .get(name)
            .is_some_and(|index| reachable.get(*index) == Some(&true))
    }

    fn all_paths_reach(&self, start: &str, target: &str, allow_unreachable: bool) -> bool {
        let (Some(&start), Some(&target)) = (self.index.get(start), self.index.get(target)) else {
            return false;
        };
        fn walk(
            graph: &IndexedReachability,
            node: usize,
            target: usize,
            allow_unreachable: bool,
            visiting: &mut [bool],
            memo: &mut [Option<bool>],
        ) -> bool {
            if node == target || (allow_unreachable && graph.unreachable[node]) {
                return true;
            }
            if let Some(cached) = memo[node] {
                return cached;
            }
            if visiting[node] {
                return true;
            }
            visiting[node] = true;
            let ok = !graph.successors[node].is_empty()
                && graph.successors[node].iter().copied().all(|successor| {
                    walk(graph, successor, target, allow_unreachable, visiting, memo)
                });
            visiting[node] = false;
            memo[node] = Some(ok);
            ok
        }
        walk(
            self,
            start,
            target,
            allow_unreachable,
            &mut vec![false; self.successors.len()],
            &mut vec![None; self.successors.len()],
        )
    }
}

pub(in crate::native) fn infer_branch_merges(
    blocks: &[BodyBlock],
) -> HashMap<(String, String), String> {
    let by_name: HashMap<String, &BodyBlock> = blocks.iter().map(|b| (b.name.clone(), b)).collect();
    let successors: HashMap<String, Vec<String>> = blocks
        .iter()
        .map(|b| (b.name.clone(), block_successors(b)))
        .collect();
    let reachability = IndexedReachability::new(blocks, &successors);
    let switch_merges = infer_switch_merges(blocks);
    let loop_merges = infer_loop_merges(blocks);
    let mut merges = HashMap::default();
    loop {
        let mut changed = false;
        for block in blocks {
            let Some((true_label, false_label)) = conditional_branch_targets(block) else {
                continue;
            };
            let key = (true_label.clone(), false_label.clone());
            if merges.contains_key(&key) {
                continue;
            }
            let true_exit = unconditional_branch_target(by_name.get(&true_label).copied());
            let false_exit = unconditional_branch_target(by_name.get(&false_label).copied());
            let true_merge = target_structured_merge(
                &true_label,
                &by_name,
                &merges,
                &switch_merges,
                &loop_merges,
            );
            let false_merge = target_structured_merge(
                &false_label,
                &by_name,
                &merges,
                &switch_merges,
                &loop_merges,
            );
            let true_reachable = reachability.reachable(&true_label, None);
            let false_reachable = reachability.reachable(&false_label, None);
            let true_reaches_false = reachability.contains(&true_reachable, &false_label);
            let false_reaches_true = reachability.contains(&false_reachable, &true_label);
            let is_loop_continue =
                is_loop_continue_branch(&block.name, &true_label, &false_label, &loop_merges);
            let merge = match (true_exit, false_exit) {
                (Some(a), Some(b)) if a == b => Some(a),
                (Some(a), _) if a == false_label => Some(a),
                (_, Some(b)) if b == true_label => Some(b),
                (Some(a), _)
                    if false_merge.as_ref() == Some(&a)
                        && reachability.all_paths_reach(&false_label, &a, false) =>
                {
                    Some(a)
                }
                (_, Some(b))
                    if true_merge.as_ref() == Some(&b)
                        && reachability.all_paths_reach(&true_label, &b, false) =>
                {
                    Some(b)
                }
                _ if !loop_merges.contains_key(&false_label)
                    && !switch_merges.contains_key(&false_label)
                    && conditional_merge_through_shared_body(
                        &true_label,
                        &false_label,
                        &by_name,
                    )
                    .is_some_and(|candidate| {
                        reachability.all_paths_reach(&true_label, &candidate, false)
                            && reachability.all_paths_reach(&false_label, &candidate, false)
                    }) =>
                {
                    conditional_merge_through_shared_body(&true_label, &false_label, &by_name)
                }
                _ if !loop_merges.contains_key(&true_label)
                    && !switch_merges.contains_key(&true_label)
                    && conditional_merge_through_shared_body(
                        &false_label,
                        &true_label,
                        &by_name,
                    )
                    .is_some_and(|candidate| {
                        reachability.all_paths_reach(&true_label, &candidate, false)
                            && reachability.all_paths_reach(&false_label, &candidate, false)
                    }) =>
                {
                    conditional_merge_through_shared_body(&false_label, &true_label, &by_name)
                }
                _ if true_merge.as_ref().zip(false_merge.as_ref()).is_some_and(
                    |(true_merge, false_merge)| {
                        true_merge == false_merge
                            && reachability.all_paths_reach(&true_label, true_merge, false)
                            && reachability.all_paths_reach(&false_label, true_merge, false)
                    },
                ) =>
                {
                    true_merge.clone()
                }
                _ if false_reaches_true
                    && !true_reaches_false
                    && !is_loop_continue
                    && reachability.all_paths_reach(&false_label, &true_label, false) =>
                {
                    Some(true_label.clone())
                }
                _ if true_reaches_false
                    && !false_reaches_true
                    && !is_loop_continue
                    && reachability.all_paths_reach(&true_label, &false_label, false) =>
                {
                    Some(false_label.clone())
                }
                _ if switch_merges.get(&true_label) == Some(&false_label) => {
                    Some(false_label.clone())
                }
                _ if switch_merges.get(&false_label) == Some(&true_label) => {
                    Some(true_label.clone())
                }
                _ if block_is_unreachable(&false_label, &by_name) => reachable_merge_after_header(
                    &block.name,
                    &true_label,
                    blocks,
                    &reachability,
                    &true_reachable,
                ),
                _ if block_is_unreachable(&true_label, &by_name) => reachable_merge_after_header(
                    &block.name,
                    &false_label,
                    blocks,
                    &reachability,
                    &false_reachable,
                ),
                _ if loop_merges.get(&true_label).is_some_and(|info| {
                    info.merge == false_label && info.continue_target != block.name
                }) =>
                {
                    Some(false_label.clone())
                }
                _ if loop_merges.get(&false_label).is_some_and(|info| {
                    info.merge == true_label && info.continue_target != block.name
                }) =>
                {
                    Some(true_label.clone())
                }
                (_, Some(b))
                    if b == true_label
                        && block_role_is_switch_bypass(&false_label, &by_name)
                        && switch_merges.values().any(|merge| merge == &true_label) =>
                {
                    Some(false_label.clone())
                }
                (Some(a), _)
                    if a == false_label
                        && block_role_is_switch_bypass(&true_label, &by_name)
                        && switch_merges.values().any(|merge| merge == &false_label) =>
                {
                    Some(true_label.clone())
                }
                _ if !is_loop_continue => common_reachable_merge_after_header(
                    &block.name,
                    &true_label,
                    &false_label,
                    blocks,
                    &reachability,
                    &true_reachable,
                    &false_reachable,
                ),
                _ => None,
            };
            if let Some(merge) = merge {
                let branch_target_is_structured = loop_merges.contains_key(&true_label)
                    || loop_merges.contains_key(&false_label)
                    || switch_merges.contains_key(&true_label)
                    || switch_merges.contains_key(&false_label);
                if !branch_target_is_structured
                    && has_unrepairable_external_predecessor_to_branch_body(
                        &block.name,
                        &true_label,
                        &false_label,
                        &merge,
                        &successors,
                        &reachability,
                        &by_name,
                    )
                {
                    continue;
                }
                if !branch_target_is_structured
                    && branch_merge_path_has_unrepairable_external_entry(
                        &block.name,
                        &true_label,
                        &false_label,
                        &merge,
                        &successors,
                        &reachability,
                        &by_name,
                    )
                {
                    continue;
                }
                merges.insert(key, merge);
                changed = true;
            }
        }
        if !changed {
            break;
        }
    }
    merges
}

fn block_role_is_switch_bypass(label: &str, by_name: &HashMap<String, &BodyBlock>) -> bool {
    by_name
        .get(label)
        .is_some_and(|block| block.role == BlockRole::SwitchBypass)
}

fn is_loop_continue_branch(
    block: &str,
    true_label: &str,
    false_label: &str,
    loop_merges: &HashMap<String, LoopMergeInfo>,
) -> bool {
    loop_merges
        .get(true_label)
        .is_some_and(|info| info.merge == false_label && info.continue_target == block)
        || loop_merges
            .get(false_label)
            .is_some_and(|info| info.merge == true_label && info.continue_target == block)
}

fn conditional_merge_through_shared_body(
    body_label: &str,
    conditional_label: &str,
    by_name: &HashMap<String, &BodyBlock>,
) -> Option<String> {
    let (true_label, false_label) = conditional_branch_targets(by_name.get(conditional_label)?)?;
    if true_label == body_label {
        return Some(false_label);
    }
    if false_label == body_label {
        return Some(true_label);
    }
    None
}

fn common_reachable_merge_after_header(
    header: &str,
    true_label: &str,
    false_label: &str,
    blocks: &[BodyBlock],
    reachability: &IndexedReachability,
    true_reachable: &[bool],
    false_reachable: &[bool],
) -> Option<String> {
    let start = blocks
        .iter()
        .position(|block| block.name == header)
        .map(|idx| idx + 1)?;
    let true_without_header;
    let false_without_header;
    let true_reachable = if reachability.contains(true_reachable, header) {
        true_without_header = reachability.reachable(true_label, Some(header));
        &true_without_header
    } else {
        true_reachable
    };
    let false_reachable = if reachability.contains(false_reachable, header) {
        false_without_header = reachability.reachable(false_label, Some(header));
        &false_without_header
    } else {
        false_reachable
    };
    blocks
        .iter()
        .skip(start)
        .map(|block| &block.name)
        .find(|candidate| {
            reachability.contains(true_reachable, candidate)
                && reachability.contains(false_reachable, candidate)
                && reachability.all_paths_reach(true_label, candidate, true)
                && reachability.all_paths_reach(false_label, candidate, true)
        })
        .cloned()
}

fn reachable_merge_after_header(
    header: &str,
    label: &str,
    blocks: &[BodyBlock],
    reachability: &IndexedReachability,
    reachable: &[bool],
) -> Option<String> {
    let start = blocks
        .iter()
        .position(|block| block.name == header)
        .map(|idx| idx + 1)?;
    blocks
        .iter()
        .skip(start)
        .map(|block| &block.name)
        .find(|candidate| {
            reachability.contains(reachable, candidate)
                && reachability.all_paths_reach(label, candidate, true)
        })
        .cloned()
}

fn has_unrepairable_external_predecessor_to_branch_body(
    header: &str,
    true_label: &str,
    false_label: &str,
    merge: &str,
    successors: &HashMap<String, Vec<String>>,
    reachability: &IndexedReachability,
    by_name: &HashMap<String, &BodyBlock>,
) -> bool {
    let reachable = reachability.reachable(header, None);
    [true_label, false_label]
        .into_iter()
        .filter(|target| **target != *merge)
        .any(|body| {
            let has_external_pred = successors.iter().any(|(pred, targets)| {
                pred != header
                    && pred != true_label
                    && pred != false_label
                    && !reachability.contains(&reachable, pred)
                    && targets.iter().any(|target| target == body)
            });
            has_external_pred
                && !external_entry_is_repairable_selection_target(
                    body,
                    header,
                    merge,
                    &reachable,
                    reachability,
                    successors,
                    by_name,
                )
        })
}

fn branch_merge_path_has_unrepairable_external_entry(
    header: &str,
    true_label: &str,
    false_label: &str,
    merge: &str,
    successors: &HashMap<String, Vec<String>>,
    reachability: &IndexedReachability,
    by_name: &HashMap<String, &BodyBlock>,
) -> bool {
    let header_reachable = reachability.reachable(header, None);
    let true_to_merge = reachability.reachable(true_label, Some(merge));
    let false_to_merge = reachability.reachable(false_label, Some(merge));

    reachability.names.iter().enumerate().any(|(index, node)| {
        if node == header
            || node == merge
            || (!true_to_merge[index] && !false_to_merge[index])
            || !reachability.contains(&reachability.reachable(node, None), merge)
        {
            return false;
        }
        let has_external_pred = successors.iter().any(|(pred, targets)| {
            !reachability.contains(&header_reachable, pred)
                && targets.iter().any(|target| target == node)
        });
        has_external_pred
            && !external_entry_is_repairable_selection_target(
                node,
                header,
                merge,
                &header_reachable,
                reachability,
                successors,
                by_name,
            )
    })
}

fn external_entry_is_repairable_selection_target(
    node: &str,
    header: &str,
    merge: &str,
    header_reachable: &[bool],
    reachability: &IndexedReachability,
    successors: &HashMap<String, Vec<String>>,
    by_name: &HashMap<String, &BodyBlock>,
) -> bool {
    if block_starts_with_phi(node, by_name) {
        return false;
    }
    if unconditional_branch_target(by_name.get(node).copied()) == Some(merge.to_string()) {
        return false;
    }
    std::iter::once(header)
        .chain(
            reachability
                .names
                .iter()
                .filter(|name| reachability.contains(header_reachable, name))
                .map(String::as_str),
        )
        .filter_map(|pred| successors.get(pred).map(|targets| (pred, targets)))
        .any(|(pred, targets)| {
            pred != node && targets.len() == 2 && targets.iter().any(|target| target == node)
        })
}

fn block_starts_with_phi(label: &str, by_name: &HashMap<String, &BodyBlock>) -> bool {
    by_name.get(label).is_some_and(|block| {
        block
            .typed
            .as_ref()
            .and_then(|carrier| carrier.insts.first())
            .is_some_and(|inst| inst.is_phi())
    })
}

fn target_structured_merge(
    label: &str,
    by_name: &HashMap<String, &BodyBlock>,
    branch_merges: &HashMap<(String, String), String>,
    switch_merges: &HashMap<String, String>,
    loop_merges: &HashMap<String, LoopMergeInfo>,
) -> Option<String> {
    if let Some(merge) = switch_merges.get(label) {
        return Some(merge.clone());
    }
    if let Some(info) = loop_merges.get(label) {
        return Some(info.merge.clone());
    }
    let (true_label, false_label) = conditional_branch_targets(by_name.get(label)?)?;
    branch_merges.get(&(true_label, false_label)).cloned()
}

pub(in crate::native) fn infer_loop_merges(blocks: &[BodyBlock]) -> HashMap<String, LoopMergeInfo> {
    let order: HashMap<String, usize> = blocks
        .iter()
        .enumerate()
        .map(|(i, b)| (b.name.clone(), i))
        .collect();
    let successors: HashMap<String, Vec<String>> = blocks
        .iter()
        .map(|b| (b.name.clone(), block_successors(b)))
        .collect();
    let mut predecessors: HashMap<String, Vec<String>> = HashMap::default();
    for (block, targets) in &successors {
        for target in targets {
            predecessors
                .entry(target.clone())
                .or_default()
                .push(block.clone());
        }
    }

    let doms = Cfg::from_blocks(blocks).map(|cfg| cfg.dominators());
    let mut merges = HashMap::default();
    for header in blocks {
        let Some(header_idx) = order.get(&header.name).copied() else {
            continue;
        };
        let header_reachable = reachable_from(&header.name, &successors);
        let back_preds = predecessors
            .get(&header.name)
            .into_iter()
            .flat_map(|preds| preds.iter())
            .filter(|pred| {
                header_reachable.contains(*pred)
                    && doms
                        .as_ref()
                        .is_some_and(|d| d.dominates(&header.name, pred))
                    && order
                        .get(*pred)
                        .copied()
                        .is_some_and(|idx| idx >= header_idx)
            })
            .cloned()
            .collect::<Vec<_>>();
        if back_preds.is_empty() {
            continue;
        }

        let loop_nodes = natural_loop_nodes(&header.name, &back_preds, &predecessors);
        let Some(continue_target) =
            infer_continue_target(&header.name, &back_preds, &loop_nodes, &successors, &order)
        else {
            continue;
        };
        let Some(merge) = infer_loop_exit(&header.name, &loop_nodes, blocks, &successors, &order)
        else {
            continue;
        };
        merges.insert(
            header.name.clone(),
            LoopMergeInfo {
                merge,
                continue_target,
            },
        );
    }
    merges
}

fn natural_loop_nodes(
    header: &str,
    back_preds: &[String],
    predecessors: &HashMap<String, Vec<String>>,
) -> HashSet<String> {
    let mut nodes = crate::fxhash::set_from([header.to_string()]);
    let mut stack = back_preds.to_vec();
    while let Some(block) = stack.pop() {
        if !nodes.insert(block.clone()) || block == header {
            continue;
        }
        if let Some(preds) = predecessors.get(&block) {
            stack.extend(preds.iter().cloned());
        }
    }
    nodes
}

fn infer_continue_target(
    header: &str,
    back_preds: &[String],
    loop_nodes: &HashSet<String>,
    successors: &HashMap<String, Vec<String>>,
    order: &HashMap<String, usize>,
) -> Option<String> {
    if back_preds.len() == 1 && back_preds[0] != header {
        return Some(back_preds[0].clone());
    }

    let reachable = successors
        .get(header)?
        .iter()
        .map(|target| (target, reachable_from(target, successors)))
        .collect::<Vec<_>>();
    reachable
        .iter()
        .filter(|(target, _)| loop_nodes.contains(*target))
        .find(|(_, seen)| back_preds.iter().all(|pred| seen.contains(pred)))
        .map(|(target, _)| (*target).clone())
        .or_else(|| {
            back_preds
                .iter()
                .filter(|pred| pred.as_str() != header)
                .min_by_key(|pred| order.get(*pred).copied().unwrap_or(usize::MAX))
                .cloned()
        })
}

fn infer_loop_exit(
    header: &str,
    loop_nodes: &HashSet<String>,
    blocks: &[BodyBlock],
    successors: &HashMap<String, Vec<String>>,
    order: &HashMap<String, usize>,
) -> Option<String> {
    let mut exits = HashSet::default();
    for node in loop_nodes {
        for target in successors.get(node).into_iter().flatten() {
            if !loop_nodes.contains(target) {
                exits.insert(target.clone());
            }
        }
    }
    if exits.len() == 1 {
        return exits.into_iter().next();
    }
    let header_idx = order.get(header).copied()?;
    let reachable = exits
        .iter()
        .map(|exit| reachable_from(exit, successors))
        .collect::<Vec<_>>();
    blocks
        .iter()
        .skip(header_idx + 1)
        .map(|block| &block.name)
        .find(|candidate| reachable.iter().all(|seen| seen.contains(*candidate)))
        .cloned()
}

pub(in crate::native) fn infer_switch_merges(blocks: &[BodyBlock]) -> HashMap<String, String> {
    if !blocks.iter().any(|b| switch_targets(b).is_some()) {
        return HashMap::default();
    }
    let reach = ExactSwitchReachability::new(blocks);
    let unreachable: Vec<bool> = blocks
        .iter()
        .map(|block| {
            block.typed.as_ref().is_some_and(|carrier| {
                matches!(
                    carrier.terminator,
                    crate::native::tir::TirTerminator::Unreachable
                )
            })
        })
        .collect();
    let mut visiting = vec![false; blocks.len() + 1];
    let mut memo = vec![0u8; blocks.len() + 1];
    let mut merges = HashMap::default();
    for (block_idx, block) in blocks.iter().enumerate() {
        let Some(targets) = switch_targets(block) else {
            continue;
        };
        let live_targets: Vec<&str> = targets
            .iter()
            .map(String::as_str)
            .filter(|target| {
                !reach
                    .index
                    .get(*target)
                    .is_some_and(|&idx| unreachable[idx])
            })
            .collect();
        if live_targets.is_empty() {
            continue;
        }
        let reachable: Vec<(&str, Vec<bool>)> = live_targets
            .iter()
            .map(|&target| (target, reach.reachable(target)))
            .collect();
        for (cand_idx, candidate) in blocks.iter().enumerate().skip(block_idx + 1) {
            if reachable.iter().all(|(_, seen)| seen[cand_idx])
                && reachable.iter().all(|&(target, _)| {
                    reach.all_paths_reach(target, cand_idx, &mut visiting, &mut memo)
                })
            {
                merges.insert(block.name.clone(), candidate.name.clone());
                break;
            }
        }
    }
    merges
}

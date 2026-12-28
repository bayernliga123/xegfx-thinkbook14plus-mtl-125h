use super::*;
use crate::native::cfg::BodyBlock;
use crate::native::tir::{RetEmit, TirTerminator};

fn resolved_value(value: &TypedValue, substitutions: &HashMap<String, TypedValue>) -> TypedValue {
    let mut value = value.clone();
    let mut remaining = substitutions.len();
    while remaining > 0 {
        let LlValue::Local(name) = &value.value else {
            break;
        };
        let Some(replacement) = substitutions.get(name) else {
            break;
        };
        value = replacement.clone();
        remaining -= 1;
    }
    value
}

/// The bits of an integer constant: -2 and 4294967294 are the same i32.
fn constant_int(value: &TypedValue) -> Option<u64> {
    let number = match value.value {
        LlValue::Bool(value) => u64::from(value),
        LlValue::Int(value) => value,
        LlValue::SignedInt(value) => value as u64,
        LlValue::Zero => 0,
        _ => return None,
    };
    Some(match value.ty {
        LlType::Int(bits) if bits < 64 => number & ((1 << bits) - 1),
        _ => number,
    })
}

fn prune_constant_cfg_edges(blocks: &mut Vec<BodyBlock>) {
    for block in blocks.iter_mut() {
        let Some(typed) = block.typed_mut() else {
            continue;
        };
        let target = match &typed.terminator {
            TirTerminator::BrCond { cond, t, .. } if cond == "true" => Some(t.clone()),
            TirTerminator::BrCond { cond, f, .. } if cond == "false" => Some(f.clone()),
            TirTerminator::Switch {
                selector,
                default,
                cases,
            } => {
                // a substituted selector is printed unsigned, the cases signed
                let bits = match typed.switch.as_ref().map(|switch| &switch.selector.ty) {
                    Some(LlType::Int(bits)) => *bits,
                    _ => 64,
                };
                let number = |text: &str| Some(text.parse::<i128>().ok()? & ((1 << bits) - 1));
                number(selector).map(|selector| {
                    cases
                        .iter()
                        .find_map(|(value, label)| (number(value) == Some(selector)).then(|| label.clone()))
                        .unwrap_or_else(|| default.clone())
                })
            }
            _ => None,
        };
        if let Some(target) = target {
            typed.set_unconditional_branch(&target);
        }
    }

    let Some(cfg) = crate::native::cfg::graph::Cfg::from_blocks(blocks) else {
        return;
    };
    let reachable = cfg.reachable_from(&cfg.entry);
    for block in blocks
        .iter_mut()
        .filter(|block| reachable.contains(&block.name))
    {
        let predecessors = cfg
            .predecessors
            .get(&block.name)
            .cloned()
            .unwrap_or_default()
            .into_iter()
            .filter(|predecessor| reachable.contains(predecessor))
            .collect::<HashSet<_>>();
        if let Some(typed) = block.typed_mut() {
            typed.rebuild_phi_incomings(|predecessor| predecessors.contains(predecessor));
        }
    }
    blocks.retain(|block| reachable.contains(&block.name));
}

/// The integer a cast or a bit operation of constants gives.
fn folded_int(ty: &LlType, value: u64) -> Option<TypedValue> {
    let value = match ty {
        LlType::Bool | LlType::Int(1) => LlValue::Bool(value & 1 != 0),
        LlType::Int(bits) if *bits < 64 => LlValue::Int(value & ((1u64 << bits) - 1)),
        LlType::Int(64) => LlValue::Int(value),
        _ => return None,
    };
    Some(TypedValue { ty: ty.clone(), value })
}

/// The value `inst` has whatever runs, or None. `known` holds what globals hold and `null` the locals that are null.
fn constant_result(
    inst: &crate::native::tir::TirInst,
    substitutions: &HashMap<String, TypedValue>,
    known: &HashMap<String, u64>,
    null: &HashSet<String>,
    constants_are_final: bool,
) -> Option<TypedValue> {
    let operand = |index: usize| {
        let value = inst.operands.get(index)?.as_typed_value()?;
        Some(resolved_value(&value, substitutions))
    };
    let ty = inst.result_ty.as_ref();
    match inst.opcode.as_str() {
        "call" | "tail" | "musttail" | "notail" => {
            let call = inst.call().as_deref()?;
            // specialization has rewritten the call for every constant that was given a value
            (constants_are_final && call.callee == "air.is_function_constant_defined").then(|| TypedValue {
                ty: LlType::Bool,
                value: LlValue::Bool(false),
            })
        }
        "load" => {
            let LlValue::Global(global) = &inst.load().as_ref()?.ptr.value else {
                return None;
            };
            folded_int(ty?, *known.get(global)?)
        }
        "trunc" | "zext" => folded_int(ty?, constant_int(&operand(0)?)?),
        "and" => folded_int(ty?, constant_int(&operand(0)?)? & constant_int(&operand(1)?)?),
        "or" => folded_int(ty?, constant_int(&operand(0)?)? | constant_int(&operand(1)?)?),
        "xor" => folded_int(ty?, constant_int(&operand(0)?)? ^ constant_int(&operand(1)?)?),
        "icmp" => {
            let (lhs, rhs) = (operand(0)?, operand(1)?);
            let is_null = |value: &TypedValue| match &value.value {
                LlValue::Zero => true,
                LlValue::Local(name) => null.contains(name),
                _ => false,
            };
            let equal = if matches!(lhs.ty, LlType::Ptr(_)) {
                (is_null(&lhs) && is_null(&rhs)).then_some(true)?
            } else {
                constant_int(&lhs)? == constant_int(&rhs)?
            };
            let value = match inst.cmp_predicate().as_deref()? {
                "eq" => equal,
                "ne" => !equal,
                _ => return None,
            };
            Some(TypedValue { ty: LlType::Bool, value: LlValue::Bool(value) })
        }
        "select" => {
            let take_true = constant_int(&operand(0)?)? != 0;
            let (true_value, false_value) = inst.select_arms().as_deref()?;
            Some(resolved_value(if take_true { true_value } else { false_value }, substitutions))
        }
        "phi" => {
            let (ty, incoming) = inst.phi_incoming().as_ref()?;
            let mut values = incoming.iter().map(|(value, _)| {
                resolved_value(&TypedValue { ty: ty.clone(), value: value.clone() }, substitutions)
            });
            let first = values.next()?;
            let same = constant_int(&first);
            let one = incoming.len() == 1;
            (one || (same.is_some() && values.all(|value| constant_int(&value) == same))).then_some(first)
        }
        _ => None,
    }
}

/// The locals of `blocks` that are a null pointer wherever they are used.
fn null_pointers(blocks: &[BodyBlock]) -> HashSet<String> {
    blocks
        .iter()
        .filter_map(|block| block.typed.as_ref())
        .flat_map(|block| block.insts.iter())
        .filter(|inst| {
            (inst.opcode == "inttoptr"
                && inst.operands.first().and_then(|operand| operand.as_typed_value()).as_ref().and_then(constant_int) == Some(0))
                || inst.call().as_deref().is_some_and(|call| call.callee.starts_with("air.get_null_"))
        })
        .filter_map(|inst| inst.result.clone())
        .collect()
}

/// The globals among `globals` whose one store every run makes before anything can read them, with the constant it
/// writes: what a static initializer left at the start of the entry.
fn stored_at_start(module: &LlModule, globals: &HashSet<String>) -> Vec<(String, u64)> {
    let global_of = |pointer: &TypedValue| match &pointer.value {
        LlValue::Global(global) if globals.contains(global) => Some(global.clone()),
        _ => None,
    };
    let mut stores = HashMap::<String, usize>::default();
    for inst in module
        .functions
        .iter()
        .flat_map(|function| &function.blocks)
        .filter_map(|block| block.typed.as_ref())
        .flat_map(|block| &block.insts)
    {
        if let Some(global) = inst.store().as_deref().and_then(|(_, pointer)| global_of(pointer)) {
            *stores.entry(global).or_default() += 1;
        }
    }
    let entry = module
        .functions
        .iter()
        .find(|function| Some(&function.name) == module.entry_name.as_ref())
        .or_else(|| module.functions.first());
    let (Some(entry), false) = (entry, stores.is_empty()) else {
        return Vec::new();
    };
    let bodied = module.functions.iter().map(|function| function.name.as_str()).collect::<HashSet<_>>();
    let mut read = HashSet::<String>::default();
    let mut found = Vec::new();
    let mut block = entry.blocks.first();
    while let Some(typed) = block.and_then(|block| block.typed.as_ref()) {
        for inst in &typed.insts {
            if inst.call().as_deref().is_some_and(|call| bodied.contains(call.callee.as_str())) {
                return found;
            }
            if let Some(global) = inst.load().as_ref().and_then(|load| global_of(&load.ptr)) {
                read.insert(global);
            }
            if let Some((value, pointer)) = inst.store().as_deref() {
                if let (Some(global), Some(value)) = (global_of(pointer), constant_int(value)) {
                    if stores.get(&global) == Some(&1) && !read.contains(&global) {
                        found.push((global, value));
                    }
                }
            }
        }
        // on to the next block only while nothing else leads there
        let TirTerminator::Br(label) = &typed.terminator else {
            break;
        };
        let predecessors = entry
            .blocks
            .iter()
            .filter_map(|block| block.typed.as_ref())
            .filter(|block| terminator_targets(&block.terminator, label))
            .count();
        // Even an invalid backedge to the entry must not restart the initializer scan.
        if entry.blocks.first().is_some_and(|first| &first.name == label) {
            return Vec::new();
        }
        block = (predecessors == 1).then(|| entry.blocks.iter().find(|block| &block.name == label)).flatten();
    }
    found
}

struct StaticInitializer {
    ordinal: usize,
    name: String,
    blocks: Vec<BodyBlock>,
}

fn terminator_targets(term: &TirTerminator, target: &str) -> bool {
    match term {
        TirTerminator::Br(label) => label == target,
        TirTerminator::BrCond { t, f, .. } => t == target || f == target,
        TirTerminator::Switch { default, cases, .. } => {
            default == target || cases.iter().any(|(_, label)| label == target)
        }
        TirTerminator::Ret(_) | TirTerminator::Unreachable => false,
    }
}

fn eligible_static_initializer(function: &LlFunction) -> Option<Vec<BodyBlock>> {
    if !function.params.is_empty() {
        return None;
    }
    let carriers = function
        .blocks
        .iter()
        .map(|block| block.typed.as_ref())
        .collect::<Option<Vec<_>>>()?;
    if carriers.iter().any(|block| {
        block.insts.iter().any(|instruction| {
            instruction.opcode == "alloca"
                || (matches!(
                    instruction.opcode.as_str(),
                    "call" | "tail" | "musttail" | "notail"
                ) && instruction.call().is_none())
        })
    }) {
        return None;
    }
    let returns = carriers
        .iter()
        .filter(|block| {
            matches!(block.terminator, TirTerminator::Ret(None))
                && matches!(block.ret, RetEmit::Void)
        })
        .count();
    if returns != 1
        || carriers.iter().any(|block| {
            matches!(
                block.terminator,
                TirTerminator::Ret(Some(_)) | TirTerminator::Unreachable
            )
        })
    {
        return None;
    }
    if carriers.len() > 1 {
        let entry = &carriers[0].label;
        if carriers
            .iter()
            .any(|block| terminator_targets(&block.terminator, entry))
        {
            return None;
        }
    }
    Some(function.blocks.clone())
}

impl LlModule {
    /// Leaves what can run: the emitter starts from this.
    pub(in crate::native) fn fold_for_emission(self: &mut Rc<Self>) {
        self.inline_simple_static_initializers();
        self.fold_static_initializer_constants();
        if let Some(constants_are_final) = crate::dead_branch_removal() {
            self.remove_dead_branches(constants_are_final);
        }
        self.prune_unreachable_function_bodies();
    }

    pub(in crate::native) fn prune_unreachable_function_bodies(self: &mut Rc<Self>) {
        let before = self.functions.len();
        let bodied = self
            .functions
            .iter()
            .map(|function| function.name.as_str())
            .collect::<HashSet<_>>();
        let Some(entry) = self.entry_name.as_deref() else {
            return;
        };
        let calls = self
            .functions
            .iter()
            .map(|function| {
                let callees = function
                    .blocks
                    .iter()
                    .filter_map(|block| block.typed.as_ref())
                    .flat_map(|block| block.insts.iter())
                    .filter_map(|instruction| instruction.call().as_deref())
                    .filter(|call| bodied.contains(call.callee.as_str()))
                    .map(|call| call.callee.clone())
                    .collect::<Vec<_>>();
                (function.name.clone(), callees)
            })
            .collect::<HashMap<_, _>>();
        let mut reachable = self
            .functions
            .iter()
            .filter(|function| function.name == entry || function.is_static_initializer)
            .map(|function| function.name.clone())
            .collect::<HashSet<_>>();
        let mut pending = reachable.iter().cloned().collect::<Vec<_>>();
        while let Some(function) = pending.pop() {
            for callee in calls.get(&function).into_iter().flatten() {
                if reachable.insert(callee.clone()) {
                    pending.push(callee.clone());
                }
            }
        }
        if self.functions.iter().any(|f| !reachable.contains(&f.name)) {
            Rc::make_mut(self).functions.retain(|f| reachable.contains(&f.name));
        }
        if crate::env_vars::retry_debug() {
            eprintln!(
                "[retry-debug] native IR: reachable function pruning {before}->{}",
                self.functions.len()
            );
        }
    }

    /// Folds what decides a branch and removes the blocks that cannot run: tests of function constants (only when
    /// `constants_are_final`, i.e. no value can arrive after this translation), of program-scope constants that
    /// static initializers computed from them, and of pointers that are null. For the retry of a refused module only:
    /// code that cannot run then no longer asks to be translated.
    pub(in crate::native) fn remove_dead_branches(self: &mut Rc<Self>, constants_are_final: bool) {
        // what a global holds for the whole run: a function constant's value, and below what initializers store
        let mut known = HashMap::<String, u64>::default();
        if constants_are_final {
            for global in &self.globals {
                if crate::fc_specialize::fc_init_index(&global.name).is_none() {
                    continue;
                }
                let value = match &global.initializer {
                    Some(value) if !matches!(value.value, LlValue::Undef) => constant_int(value),
                    _ => Some(0),
                };
                if let Some(value) = value {
                    known.insert(global.name.clone(), value);
                }
            }
        }
        // constant address space: only static initializers write it
        let constant_globals = self
            .globals
            .iter()
            .filter(|global| global.addrspace == 2 && crate::fc_specialize::fc_init_index(&global.name).is_none())
            .map(|global| global.name.clone())
            .collect::<HashSet<_>>();
        let module = Rc::make_mut(self);
        loop {
            let mut changed = false;
            for function in &mut module.functions {
                let null = null_pointers(&function.blocks);
                let mut substitutions = HashMap::<String, TypedValue>::default();
                for typed in function.blocks.iter().filter_map(|block| block.typed.as_ref()) {
                    for inst in &typed.insts {
                        let Some(result) = inst.result.as_ref() else {
                            continue;
                        };
                        if let Some(value) =
                            constant_result(inst, &substitutions, &known, &null, constants_are_final)
                        {
                            substitutions.insert(result.clone(), value);
                        }
                    }
                }
                if !substitutions.is_empty() {
                    changed = true;
                    for block in &mut function.blocks {
                        let Some(typed) = block.typed_mut() else {
                            continue;
                        };
                        typed.insts.retain(|inst| {
                            inst.result.as_ref().is_none_or(|result| !substitutions.contains_key(result))
                        });
                        typed.substitute_values(&substitutions);
                    }
                }
                let blocks = function.blocks.len();
                prune_constant_cfg_edges(&mut function.blocks);
                changed |= blocks != function.blocks.len();
            }
            for (global, value) in stored_at_start(module, &constant_globals) {
                changed |= known.insert(global, value) != Some(value);
            }
            if !changed {
                break;
            }
        }
    }

    pub(in crate::native) fn fold_static_initializer_constants(self: &mut Rc<Self>) {
        if self.static_init_globals.is_empty() {
            return;
        }
        let mut index = 0;
        while index < self.functions.len() {
            let function = &self.functions[index];
            let mut substitutions = HashMap::<String, TypedValue>::default();
            for block in &function.blocks {
                let Some(typed) = block.typed.as_ref() else {
                    continue;
                };
                for inst in &typed.insts {
                    let Some(result) = inst.result.as_ref() else {
                        continue;
                    };
                    let folded: Option<TypedValue> = (|| {
                        if inst.opcode == "load" {
                            inst.load().as_ref().and_then(|load| {
                                let LlValue::Global(global) = &load.ptr.value else {
                                    return None;
                                };
                                let result_ty = inst.result_ty.clone()?;
                                let value = self.static_init_globals.get(global)?;
                                match value {
                                    meta::StaticIntValue::Scalar(value) => Some(TypedValue {
                                        ty: result_ty,
                                        value: LlValue::Int(u64::from(*value)),
                                    }),
                                    meta::StaticIntValue::Vector(values) => {
                                        let LlType::Vector(element, lanes) = &result_ty else {
                                            return None;
                                        };
                                        if values.len() != *lanes as usize {
                                            return None;
                                        }
                                        let element = (**element).clone();
                                        let lanes = values
                                            .iter()
                                            .map(|value| TypedValue {
                                                ty: element.clone(),
                                                value: LlValue::Int(u64::from(*value)),
                                            })
                                            .collect();
                                        Some(TypedValue {
                                            ty: result_ty,
                                            value: LlValue::Vector(lanes),
                                        })
                                    }
                                }
                            })
                        } else if inst.opcode == "extractelement" {
                            let mut operands = inst.operands.iter().filter_map(|operand| {
                                operand
                                    .as_typed_value()
                                    .map(|value| resolved_value(&value, &substitutions))
                            });
                            let vector = operands.next()?;
                            let index = constant_int(&operands.next()?)? as usize;
                            let LlValue::Vector(values) = vector.value else {
                                return None;
                            };
                            values.get(index).cloned()
                        } else if inst.opcode == "icmp" {
                            let mut operands = inst.operands.iter().filter_map(|operand| {
                                operand
                                    .as_typed_value()
                                    .map(|value| resolved_value(&value, &substitutions))
                            });
                            let lhs = constant_int(&operands.next()?);
                            let rhs = constant_int(&operands.next()?);
                            match (inst.cmp_predicate().as_deref(), lhs, rhs) {
                                (Some("eq"), Some(lhs), Some(rhs)) => Some(TypedValue {
                                    ty: LlType::Bool,
                                    value: LlValue::Bool(lhs == rhs),
                                }),
                                (Some("ne"), Some(lhs), Some(rhs)) => Some(TypedValue {
                                    ty: LlType::Bool,
                                    value: LlValue::Bool(lhs != rhs),
                                }),
                                (Some("ult"), _, Some(0)) => Some(TypedValue {
                                    ty: LlType::Bool,
                                    value: LlValue::Bool(false),
                                }),
                                (Some("uge"), _, Some(0)) => Some(TypedValue {
                                    ty: LlType::Bool,
                                    value: LlValue::Bool(true),
                                }),
                                _ => None,
                            }
                        } else if inst.opcode == "select" {
                            let condition = inst
                                .operands
                                .first()
                                .and_then(|operand| operand.as_typed_value())
                                .map(|value| resolved_value(&value, &substitutions));
                            let take_true = condition.as_ref().and_then(constant_int)? != 0;
                            let (true_value, false_value) = inst.select_arms().as_deref()?;
                            Some(resolved_value(
                                if take_true { true_value } else { false_value },
                                &substitutions,
                            ))
                        } else if let Some((ty, incoming)) = inst.phi_incoming() {
                            // the other edges are gone: what the number decides folds in the next round
                            match incoming.as_slice() {
                                [(value @ (LlValue::Int(_) | LlValue::SignedInt(_) | LlValue::Bool(_)), _)] => {
                                    Some(TypedValue { ty: ty.clone(), value: value.clone() })
                                }
                                _ => None,
                            }
                        } else if matches!(inst.opcode.as_str(), "trunc" | "zext" | "and" | "or" | "xor") {
                            constant_result(inst, &substitutions, &HashMap::default(), &HashSet::default(), false)
                        } else {
                            None
                        }
                    })();
                    if let Some(value) = folded {
                        substitutions.insert(result.clone(), value);
                    }
                }
            }
            if substitutions.is_empty() {
                index += 1;
                continue;
            }
            let function = &mut Rc::make_mut(self).functions[index];
            for block in &mut function.blocks {
                let Some(typed) = block.typed_mut() else {
                    continue;
                };
                typed.insts.retain(|inst| {
                    inst.result
                        .as_ref()
                        .is_none_or(|result| !substitutions.contains_key(result))
                });
                typed.substitute_values(&substitutions);
            }
            prune_constant_cfg_edges(&mut function.blocks);
        }
    }

    pub(in crate::native) fn inline_simple_static_initializers(self: &mut Rc<Self>) {
        let Some(entry_name) = self
            .entry_name
            .clone()
            .or_else(|| self.functions.first().map(|function| function.name.clone()))
        else {
            return;
        };
        let Some(entry_index) = self
            .functions
            .iter()
            .position(|function| function.name == entry_name)
        else {
            return;
        };
        if self.functions[entry_index]
            .blocks
            .first()
            .and_then(|block| block.typed.as_ref())
            .is_none()
        {
            return;
        }

        let initializers = self
            .functions
            .iter()
            .enumerate()
            .filter(|(_, function)| function.name != entry_name && function.is_static_initializer)
            .map(|(ordinal, function)| {
                (
                    ordinal,
                    function.name.clone(),
                    (function.blocks.len() == 1)
                        .then(|| eligible_static_initializer(function))
                        .flatten(),
                )
            })
            .collect::<Vec<_>>();
        let suffix_start = initializers
            .iter()
            .rposition(|(_, _, blocks)| blocks.is_none())
            .map_or(0, |index| index + 1);
        let initializers = initializers
            .into_iter()
            .skip(suffix_start)
            .filter_map(|(ordinal, name, blocks)| {
                blocks.map(|blocks| StaticInitializer {
                    ordinal,
                    name,
                    blocks,
                })
            })
            .collect::<Vec<_>>();
        if initializers.is_empty() {
            return;
        }

        let source_pointees = self.ptr_pointees.clone();
        let mut pointees = Vec::new();
        let mut preinlined = Vec::new();
        let module = Rc::make_mut(self);
        let entry = &mut module.functions[entry_index];
        let mut cursor = 0;
        for StaticInitializer {
            ordinal,
            name,
            mut blocks,
        } in initializers
        {
            let mut rename = blocks
                .iter()
                .filter_map(|block| block.typed.as_ref())
                .flat_map(|block| block.insts.iter())
                .filter_map(|instruction| instruction.result.as_ref())
                .map(|result| {
                    (
                        result.clone(),
                        format!(
                            "%metal2vulkan.static_init.{ordinal}.{}",
                            result.trim_start_matches('%')
                        ),
                    )
                })
                .collect::<HashMap<_, _>>();
            for block in &blocks {
                rename.insert(
                    block.name.clone(),
                    format!(
                        "%metal2vulkan.static_init.{ordinal}.block.{}",
                        block.name.trim_start_matches('%')
                    ),
                );
            }
            for block in &mut blocks {
                let typed = block
                    .typed_mut()
                    .expect("eligible static initializer has typed blocks");
                typed.rename(&rename);
                let label = typed.label.clone();
                block.name = label;
            }
            for ((function, local), pointee) in &source_pointees {
                if function == &name {
                    if let Some(renamed) = rename.get(local) {
                        pointees.push(((entry_name.clone(), renamed.clone()), pointee.clone()));
                    }
                }
            }
            preinlined.push(name);

            let block = blocks[0]
                .typed_mut()
                .expect("eligible static initializer has a typed block");
            let inserted = block.insts.len();
            entry.blocks[0]
                .typed_mut()
                .expect("entry carrier checked before static-initializer mutation")
                .insts
                .splice(cursor..cursor, block.insts.iter().cloned());
            block.insts.clear();
            cursor += inserted;
        }

        module.ptr_pointees.extend(pointees);
        module.preinlined_static_initializers.extend(preinlined);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn function_constant_default_folds_cross_storage_pointer_select() {
        let ll = r#"
@fc.MTL_FC_INIT_23_b = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
@has_buffer = internal addrspace(2) global i8 undef
@fallback = internal addrspace(2) constant [1 x float] zeroinitializer

define internal void @_GLOBAL__sub_I_fc() section "air.static_init" {
  %value = load i8, ptr addrspace(2) @fc.MTL_FC_INIT_23_b
  store i8 %value, ptr addrspace(2) @has_buffer
  ret void
}

define void @main(ptr addrspace(1) %buffer) {
  %present = load i8, ptr addrspace(2) @has_buffer
  %disabled = icmp eq i8 %present, 0
  %selected = select i1 %disabled, ptr addrspace(2) @fallback, ptr addrspace(1) %buffer
  %value = load float, ptr addrspace(2) %selected
  ret void
}

!air.fragment = !{!0}
!0 = !{ptr @main, ptr addrspace(2) @fc.MTL_FC_INIT_23_b, ptr addrspace(2) @has_buffer}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        module.fold_static_initializer_constants();
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        let instructions = entry.carrier_insts().collect::<Vec<_>>();
        assert!(
            instructions
                .iter()
                .all(|inst| !matches!(inst.opcode.as_str(), "icmp" | "select")),
            "constant comparison/select must disappear before pointer emission"
        );
        let load = instructions
            .iter()
            .find(|inst| inst.result.as_deref() == Some("%value"))
            .and_then(|inst| inst.load().as_ref())
            .expect("surviving payload load");
        assert!(matches!(load.ptr.value, LlValue::Global(ref name) if name == "@fallback"));
    }

    #[test]
    fn function_constant_default_prunes_dead_cfg_arm_and_phi_incoming() {
        let ll = r#"
@fc.MTL_FC_INIT_7_b = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
@enabled = internal addrspace(2) global i8 undef

define internal void @_GLOBAL__sub_I_fc() section "air.static_init" {
  %value = load i8, ptr addrspace(2) @fc.MTL_FC_INIT_7_b
  %defined = call i1 @air.is_function_constant_defined(ptr addrspace(2) @fc.MTL_FC_INIT_7_b)
  %selected = select i1 %defined, i8 %value, i8 0
  store i8 %selected, ptr addrspace(2) @enabled
  ret void
}

define i32 @main(i32 %x) {
entry:
  %value = load i8, ptr addrspace(2) @enabled
  %disabled = icmp eq i8 %value, 0
  br i1 %disabled, label %live, label %dead
live:
  br label %merge
dead:
  br label %merge
merge:
  %result = phi i32 [ %x, %live ], [ 9, %dead ]
  ret i32 %result
}

declare i1 @air.is_function_constant_defined(ptr addrspace(2))
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        module.fold_static_initializer_constants();
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(
            entry
                .blocks
                .iter()
                .map(|block| block.name.as_str())
                .collect::<Vec<_>>(),
            ["%entry", "%live", "%merge"]
        );
        let phi = entry.blocks[2]
            .typed
            .as_ref()
            .and_then(|block| block.insts.first())
            .and_then(|inst| inst.phi_incoming().as_ref())
            .expect("merge phi");
        assert_eq!(phi.1.len(), 1);
        assert!(
            matches!(phi.1.as_slice(), [(LlValue::Local(value), predecessor)] if value == "%x" && predecessor == "%live")
        );
    }

    #[test]
    fn a_negative_function_constant_takes_its_own_case_and_equals_itself() {
        for (ty, value) in [("i32", "-2"), ("i32", "4294967294"), ("i8", "254")] {
            let ll = format!(
                r#"
@k.MTL_FC_INIT_3_i = internal addrspace(2) externally_initialized constant {ty} {value}, section "air.fc_initializer"
@k = internal addrspace(2) global {ty} undef

define internal void @_GLOBAL__sub_I_k() section "air.static_init" {{
  %value = load {ty}, ptr addrspace(2) @k.MTL_FC_INIT_3_i
  store {ty} %value, ptr addrspace(2) @k
  ret void
}}

define i32 @main() {{
entry:
  %k = load {ty}, ptr addrspace(2) @k
  switch {ty} %k, label %other [
    {ty} -2, label %same
    {ty} 0, label %other
  ]
same:
  %equal = icmp eq {ty} %k, -2
  %result = select i1 %equal, i32 7, i32 9
  ret i32 %result
other:
  ret i32 5
}}
"#
            );
            let mut module = LlModule::parse_with_stage_meta(&ll, None, Some("main")).expect("typed module");
            module.inline_simple_static_initializers();
            module.fold_static_initializer_constants();
            let main = module.functions.iter().find(|function| function.name == "main").expect("main");
            let blocks = &main.blocks;
            assert_eq!(blocks.iter().map(|block| block.name.as_str()).collect::<Vec<_>>(), ["%entry", "%same"], "{ty} {value}");
            let term = &blocks[1].typed.as_ref().expect("typed").terminator;
            assert!(matches!(term, TirTerminator::Ret(Some(value)) if value == "7"), "{ty} {value}: {term:?}");
        }
    }

    #[test]
    fn vector_function_constant_default_prunes_a_shape_dispatch() {
        let ll = r#"
@fc.MTL_FC_INIT_1_Dv2_t = internal addrspace(2) externally_initialized constant <2 x i16> undef, section "air.fc_initializer", align 4
@shape = internal addrspace(2) global <2 x i16> undef, align 4

define internal void @_GLOBAL__sub_I_fc() section "air.static_init" {
  %value = load <2 x i16>, ptr addrspace(2) @fc.MTL_FC_INIT_1_Dv2_t
  store <2 x i16> %value, ptr addrspace(2) @shape
  ret void
}

define void @main() {
entry:
  %shape = load <2 x i16>, ptr addrspace(2) @shape
  %x = extractelement <2 x i16> %shape, i64 0
  %x_is_one = icmp eq i16 %x, 1
  %y = extractelement <2 x i16> %shape, i64 1
  %y_is_one = icmp eq i16 %y, 1
  %both = select i1 %x_is_one, i1 %y_is_one, i1 false
  br i1 %both, label %specialized, label %default
specialized:
  br label %exit
default:
  br label %exit
exit:
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        module.fold_static_initializer_constants();
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(
            entry
                .blocks
                .iter()
                .map(|block| block.name.as_str())
                .collect::<Vec<_>>(),
            ["%entry", "%default", "%exit"]
        );
    }

    #[test]
    fn function_constant_zero_bound_removes_an_unsigned_loop_backedge() {
        let ll = r#"
@fc.MTL_FC_INIT_2_t = internal addrspace(2) externally_initialized constant i16 undef, section "air.fc_initializer", align 2
@rounded = internal addrspace(2) global i16 undef, align 2

define internal void @_GLOBAL__sub_I_fc() section "air.static_init" {
  %value = load i16, ptr addrspace(2) @fc.MTL_FC_INIT_2_t
  %biased = add i16 %value, 15
  %masked = and i16 %biased, -16
  store i16 %masked, ptr addrspace(2) @rounded
  ret void
}

define void @main() {
entry:
  br label %loop
loop:
  %index = phi i16 [ 0, %entry ], [ %next, %loop ]
  %next = add i16 %index, 16
  %bound = load i16, ptr addrspace(2) @rounded
  %more = icmp ult i16 %next, %bound
  br i1 %more, label %loop, label %exit
exit:
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        module.fold_static_initializer_constants();
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        let loop_block = entry
            .blocks
            .iter()
            .find(|block| block.name == "%loop")
            .and_then(|block| block.typed.as_ref())
            .expect("loop block");
        assert_eq!(loop_block.terminator, TirTerminator::Br("%exit".into()));
        // the only number left for %index is the one from %entry
        assert!(loop_block.insts.iter().all(|inst| inst.opcode != "phi"));
        let next = loop_block.insts.iter().find(|inst| inst.result.as_deref() == Some("%next")).expect("%next");
        let index = next.operands[0].as_typed_value().expect("%index");
        assert_eq!(constant_int(&index), Some(0));
    }

    #[test]
    fn static_initializer_suffix_carries_direct_calls_in_source_order() {
        let ll = r#"
@a = internal addrspace(2) global i8 0

define internal void @_GLOBAL__sub_I_leaf() section "air.static_init" {
  store i8 1, ptr addrspace(2) @a
  ret void
}

define internal void @_GLOBAL__sub_I_callful() section "air.static_init" {
  call void @air.test()
  ret void
}

define void @main() {
  store i8 2, ptr addrspace(2) @a
  ret void
}

declare void @air.test()
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        assert_eq!(module.preinlined_static_initializers.len(), 2);
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(
            entry
                .carrier_insts()
                .map(|instruction| instruction.opcode.as_str())
                .collect::<Vec<_>>(),
            ["store", "call", "store"],
            "direct-call initializer must retain source order in the typed suffix"
        );
    }

    #[test]
    fn static_initializer_three_block_cfg_remains_independent_until_emitted_closure() {
        let ll = r#"
@a = internal addrspace(2) global i8 0

define internal void @_GLOBAL__sub_I_before() section "air.static_init" {
  store i8 1, ptr addrspace(2) @a
  ret void
}

define internal void @_GLOBAL__sub_I_cfg() section "air.static_init" {
entry:
  %c = icmp eq i8 0, 0
  br i1 %c, label %then, label %merge
then:
  store i8 2, ptr addrspace(2) @a
  br label %merge
merge:
  %v = phi i8 [ 3, %entry ], [ 4, %then ]
  store i8 %v, ptr addrspace(2) @a
  ret void
}

define internal void @_GLOBAL__sub_I_after() section "air.static_init" {
  store i8 5, ptr addrspace(2) @a
  ret void
}

define void @main() {
  store i8 9, ptr addrspace(2) @a
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        assert_eq!(
            module.preinlined_static_initializers,
            crate::fxhash::set_from(["_GLOBAL__sub_I_after".to_string()]),
            "only the straight-line suffix crosses the pre-emission inference boundary"
        );
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(
            entry
                .carrier_insts()
                .map(|instruction| instruction.opcode.as_str())
                .collect::<Vec<_>>(),
            ["store", "store"],
            "the post-CFG straight-line constructor stays before the entry body"
        );
    }

    #[test]
    fn static_initializer_two_block_cfg_remains_independent_until_emitted_closure() {
        let ll = r#"
@a = internal addrspace(2) global i8 0

define internal void @_GLOBAL__sub_I_cfg() section "air.static_init" {
entry:
  br label %exit
exit:
  store i8 1, ptr addrspace(2) @a
  ret void
}

define void @main() {
  store i8 9, ptr addrspace(2) @a
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        assert!(module.preinlined_static_initializers.is_empty());
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(entry.blocks.len(), 1);
    }

    #[test]
    fn static_initializer_chained_cfgs_remain_independent_until_emitted_closure() {
        let ll = r#"
define internal void @_GLOBAL__sub_I_first() section "air.static_init" {
entry:
  %c = icmp eq i8 0, 0
  br i1 %c, label %then, label %merge
then:
  br label %merge
merge:
  ret void
}

define internal void @_GLOBAL__sub_I_second() section "air.static_init" {
entry:
  %c = icmp eq i8 0, 0
  br i1 %c, label %then, label %merge
then:
  br label %merge
merge:
  ret void
}

define void @main() {
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        assert!(
            module.preinlined_static_initializers.is_empty(),
            "constructor CFGs retain their independent pre-emission domains"
        );
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(entry.blocks.len(), 1);
    }

    #[test]
    fn static_initializer_suffix_leaves_indirect_calls_residual() {
        let ll = r#"
@a = internal addrspace(2) global i8 0

define internal void @_GLOBAL__sub_I_indirect() section "air.static_init" {
  %fn = inttoptr i64 0 to ptr
  call void %fn()
  ret void
}

define void @main() {
  store i8 2, ptr addrspace(2) @a
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.inline_simple_static_initializers();
        assert!(
            module.preinlined_static_initializers.is_empty(),
            "indirect-call constructor must remain for the emitted-graph closure"
        );
        let entry = module
            .functions
            .iter()
            .find(|function| function.name == "main")
            .expect("entry");
        assert_eq!(entry.carrier_insts().count(), 1);
    }

    #[test]
    fn dead_branch_removal_forwards_only_a_store_every_run_makes_first() {
        let ll = r#"
@always = internal addrspace(2) global i8 0
@sometimes = internal addrspace(2) global i8 0
@late = internal addrspace(2) global i8 0

define void @main(ptr addrspace(1) %out, i1 %c) {
  store i8 1, ptr addrspace(2) @always
  %before = load i8, ptr addrspace(2) @late
  store i8 1, ptr addrspace(2) @late
  br i1 %c, label %a, label %b

a:
  store i8 1, ptr addrspace(2) @sometimes
  br label %b

b:
  %x = load i8, ptr addrspace(2) @always
  %y = load i8, ptr addrspace(2) @sometimes
  %z = load i8, ptr addrspace(2) @late
  store i8 %x, ptr addrspace(1) %out
  store i8 %y, ptr addrspace(1) %out
  store i8 %z, ptr addrspace(1) %out
  ret void
}
"#;
        let mut module =
            LlModule::parse_with_stage_meta(ll, None, Some("main")).expect("typed module");
        module.remove_dead_branches(true);
        let entry = module.functions.iter().find(|function| function.name == "main").expect("entry");
        let loaded = entry
            .carrier_insts()
            .filter(|inst| inst.opcode == "load")
            .filter_map(|inst| inst.result.as_deref())
            .collect::<Vec<_>>();
        assert_eq!(loaded, ["%before", "%y", "%z"]);
    }
}

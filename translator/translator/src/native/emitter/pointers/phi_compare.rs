use super::super::ops::{bfloat_lanes, shaped_type};
use super::*;

// Subtracting the common base leaves signed displacements, even for unsigned addresses.
pub(super) fn index_predicate(pred: Op) -> Op {
    match pred {
        Op::ULessThan => Op::SLessThan,
        Op::ULessThanEqual => Op::SLessThanEqual,
        Op::UGreaterThan => Op::SGreaterThan,
        Op::UGreaterThanEqual => Op::SGreaterThanEqual,
        other => other,
    }
}

impl Emitter {
    pub(in crate::native::emitter) fn emit_phi_resolved(
        &mut self,
        name: String,
        phi_ty: &LlType,
        parsed_incoming: Vec<(LlValue, String)>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let result_ty = self.resolve_type(phi_ty)?;
        if !matches!(result_ty, LlType::Ptr(_))
            && parsed_incoming
                .iter()
                .any(|(value, _)| self.symbolic_buffer_address_for_value(value).is_some())
        {
            return Err(format!(
                "native emitter: phi ({name}) cannot merge a symbolic buffer address placeholder without a device address"
            ));
        }
        let incoming = if matches!(result_ty, LlType::Ptr(_)) {
            parsed_incoming
                .into_iter()
                .map(|(value, label)| (self.forwarded_pointer_value(&value), label))
                .collect()
        } else {
            parsed_incoming
        };
        if self.try_emit_argument_texture_phi(&name, &incoming, &result_ty)? {
            return Ok(());
        }
        if result_ty == LlType::Ptr(2) && self.emit_table_phi(&name, &incoming, instructions)? {
            return Ok(());
        }
        if self.emit_selected_access_tree_phi(&name, &incoming, &result_ty, instructions)? {
            return Ok(());
        }
        if self.emit_bda_address_phi(&name, &incoming, &result_ty, instructions)? {
            return Ok(());
        }
        if self.emit_raw_pointer_phi(&name, &incoming, &result_ty, instructions)? {
            return Ok(());
        }
        if self.emit_unmodeled_pointer_phi(&name, &incoming, &result_ty, instructions)? {
            return Ok(());
        }
        let mut pointer_meta = self.pointer_merge_meta(
            &incoming.iter().map(|(value, _)| value).collect::<Vec<_>>(),
            &result_ty,
        )?;
        if self.null_rooted_pointer_values.contains(&name) {
            if let Some(meta) = pointer_meta.as_mut() {
                if meta.pointee.is_none() {
                    let direct = self
                        .tir_use_pointees
                        .get(&name)
                        .map(|pointee| self.resolve_type(pointee))
                        .transpose()?;
                    let peers = self
                        .null_rooted_pointer_peers
                        .get(&name)
                        .cloned()
                        .unwrap_or_default();
                    let mut recurrence_pointees = Vec::new();
                    for peer in peers {
                        let Some(gep) = self.forward_geps.get(&peer).cloned() else {
                            continue;
                        };
                        let source_ty = self.resolve_type(&gep.source_ty)?;
                        let pointee = gep_pointee(&source_ty, &gep.indices)?;
                        if !recurrence_pointees.contains(&pointee) {
                            recurrence_pointees.push(pointee);
                        }
                    }
                    meta.pointee = match (direct, recurrence_pointees.as_slice()) {
                        (Some(direct), []) => Some(direct),
                        (Some(direct), [recurrence]) if direct == *recurrence => Some(direct),
                        (None, [recurrence]) => Some(recurrence.clone()),
                        (None, []) => Some(LlType::Int(8)),
                        _ => {
                            return Err(format!(
                                "native emitter: null-rooted pointer component has conflicting pointee contracts {recurrence_pointees:?}"
                            ));
                        }
                    };
                }
            }
        }
        let int_alignment = matches!(result_ty, LlType::Int(_))
            .then(|| self.merged_int_alignment(incoming.iter().map(|(value, _)| value.clone())));
        let pointer_provenance = if self.null_rooted_pointer_values.contains(&name) {
            None
        } else {
            self.emit_pointer_phi_provenance(&name, &incoming, instructions)?
        };
        if pointer_provenance.is_none() {
            // what an earlier phi guessed for this one is not true
            self.gep_provenance.remove(&name);
        }
        if let (Some(meta), Some(provenance)) = (pointer_meta.as_mut(), pointer_provenance.as_ref()) {
            self.walked_pointee(meta, provenance);
            // Mesa reads through a phi of buffer pointers at a wrong address: the indices are enough to make the pointer.
            if meta.pointee.is_none() && self.is_buffer_param_root(provenance.root) {
                let pointee = self.resolve_type(&gep_pointee(&provenance.source_ty, &provenance.indices)?)?;
                let used = self.tir_use_pointees.get(&name).map(|used| self.resolve_type(used)).transpose()?;
                if used.is_none_or(|used| used == pointee) {
                    meta.pointee = Some(pointee);
                }
            }
        }
        self.emit_pointer_nullness_phi(&name, &incoming, &result_ty, instructions)?;
        if self.null_rooted_pointer_values.contains(&name) {
            let Some(meta) = pointer_meta.as_ref() else {
                return Err(
                    "native emitter: null-rooted pointer phi has no storage contract".into(),
                );
            };
            let Some(pointee) = meta.pointee.as_ref() else {
                return Err(
                    "native emitter: null-rooted pointer phi has no pointee contract".into(),
                );
            };
            let result_type = self.ptr_type_id(meta.storage, pointee)?;
            let result = self.result_id(&name, &result_ty)?;
            self.module.types_global_values.push(Self::inst(
                Op::Undef,
                Some(result_type),
                Some(result),
                vec![],
            ));
            self.record_pointer_meta(name, meta.clone());
            return Ok(());
        }
        if let Some(meta) = pointer_meta.as_ref().filter(|meta| {
            pointer_provenance.is_none()
                && matches!(meta.storage, StorageClass::Private | StorageClass::Function)
        }) {
            let Some((first, _)) = incoming.first() else {
                return Err(format!(
                    "native emitter: pointer phi {name} has no incoming values"
                ));
            };
            if incoming.iter().all(|(value, _)| value == first) {
                let result = match first {
                    LlValue::Zero | LlValue::Undef => {
                        let pointee = meta.pointee.as_ref().ok_or_else(|| {
                            format!(
                                "native emitter: collapsed pointer phi {name} has no pointee contract"
                            )
                        })?;
                        let result_type = self.ptr_type_id(meta.storage, pointee)?;
                        let result = self.fresh();
                        self.module.types_global_values.push(Self::inst(
                            Op::Undef,
                            Some(result_type),
                            Some(result),
                            vec![],
                        ));
                        result
                    }
                    _ => self.value_id(first, &result_ty)?,
                };
                self.values
                    .insert(name.clone(), (result, result_ty.clone()));
                self.record_pointer_meta(name, meta.clone());
                return Ok(());
            }
            return Err(format!(
                "native emitter: {:?} pointer phi {name} has differing structural sources",
                meta.storage
            ));
        }
        if let (
            Some(
                meta @ PointerMeta {
                    storage,
                    pointee: Some(pointee),
                },
            ),
            Some(provenance),
        ) = (pointer_meta.as_ref(), pointer_provenance.as_ref())
        {
            let result_type = self.ptr_type_id(*storage, pointee)?;
            let result = self.result_id(&name, &result_ty)?;
            let op = pointer_arithmetic_access_chain_op_for_storage(
                *storage,
                provenance.root_is_indexed_container,
                pointee,
                &provenance.indices,
            );
            let mut operands = vec![Operand::IdRef(provenance.root)];
            let mut carried = Vec::new();
            for index in self.merged_chain_indices(provenance, *storage, &mut carried)? {
                operands.push(Operand::IdRef(self.value_id(&index.value, &index.ty)?));
            }
            self.phi_result_instructions.extend(carried);
            self.phi_result_instructions.push(Self::inst(
                op,
                Some(result_type),
                Some(result),
                operands,
            ));
            self.note_record_step(result, provenance.root, &provenance.source_ty, &provenance.indices)?;
            self.record_pointer_meta(name.clone(), meta.clone());
            self.gep_provenance.insert(name.clone(), provenance.clone());
            return Ok(());
        }
        if matches!(
            pointer_meta,
            Some(PointerMeta {
                storage: StorageClass::Function,
                ..
            })
        ) {
            return Err(format!(
                "native emitter: Function pointer phi {name} has no exact index-domain representation from {incoming:?}"
            ));
        }
        let result_type = self.pointer_aware_type_id(&result_ty, pointer_meta.as_ref())?;
        let result = self.result_id(&name, &result_ty)?;
        let mut ops = Vec::new();
        let mut seen_incoming: HashMap<Word, Word> = HashMap::default();
        for (value, label) in incoming {
            let mut edge_instructions = Vec::new();
            let value_id = if let Some(meta) = pointer_meta.as_ref() {
                self.pointer_phi_value_id(
                    &value,
                    &result_ty,
                    meta,
                    pointer_provenance.as_ref(),
                    &mut edge_instructions,
                )?
            } else {
                self.phi_value_id(&value, &result_ty, &mut edge_instructions)?
            };
            let label_id = self.label_id(&label)?;
            self.record_phi_edge_instructions(label_id, edge_instructions);
            if let Some(existing) = seen_incoming.insert(label_id, value_id) {
                if existing != value_id {
                    return Err(format!(
                        "native emitter: phi {name} has multiple values from predecessor {label}"
                    ));
                }
                continue;
            }
            ops.push(Operand::IdRef(value_id));
            ops.push(Operand::IdRef(label_id));
        }
        instructions.push(Self::inst(Op::Phi, Some(result_type), Some(result), ops));
        if let Some(meta) = pointer_meta {
            self.record_pointer_meta(name.clone(), meta);
        }
        if let Some(provenance) = pointer_provenance {
            self.gep_provenance.insert(name.clone(), provenance);
        }
        if let Some(alignment) = int_alignment {
            self.record_int_alignment(&name, &result_ty, alignment);
        }
        Ok(())
    }

    /// A phi of argument-buffer textures (or null): a phi of their heap slot words, whose result is one more handle,
    /// as for a select. A value of a back edge is not emitted yet, so the operands are filled in when the function
    /// body is complete (`finish_argument_texture_phis`); taken only when one incoming handle is already known and
    /// every other known one is a handle or null.
    fn try_emit_argument_texture_phi(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
        result_ty: &LlType,
    ) -> Result<bool, String> {
        if !self.is_argument_handle(name, result_ty) {
            return Ok(false);
        }
        let mut known = false;
        for (value, _) in incoming {
            let later = matches!(value, LlValue::Local(local) if self
                .tir_inst_sites
                .get(local)
                .is_some_and(|site| *site >= self.current_tir_inst));
            match self.argument_texture_slot(value) {
                Some(slot) => known |= slot.is_some(),
                None if later => {}
                None => return Ok(false),
            }
        }
        if !known {
            return Ok(false);
        }
        let block = self
            .current_block
            .clone()
            .ok_or_else(|| format!("native emitter: phi {name} outside a block"))?;
        let block = self.label_id(&block)?;
        let slot = self.fresh();
        let id = self.result_id(name, result_ty)?;
        self.emit_sidecar
            .device_handle_heap_loads
            .push(crate::emit_sidecar::DeviceHandleHeapLoad { id, slot, sampler: *result_ty == LlType::Ptr(2) });
        self.pointer_storage.insert(name.to_string(), StorageClass::Private);
        self.argument_texture_phis.push(ArgumentTexturePhi {
            block,
            slot,
            name: name.to_string(),
            incoming: incoming.to_vec(),
        });
        Ok(true)
    }

    pub(in crate::native::emitter) fn finish_argument_texture_phis(
        &mut self,
        blocks: &mut [Block],
    ) -> Result<(), String> {
        for phi in std::mem::take(&mut self.argument_texture_phis) {
            let u32_ty = self.type_id(&LlType::Int(32))?;
            let null_slot = self.const_uint(0)?;
            let mut operands: Vec<Operand> = Vec::new();
            let mut seen: HashSet<Word> = HashSet::default();
            for (value, label) in &phi.incoming {
                let slot = self.argument_texture_slot(value).ok_or_else(|| {
                    format!(
                        "native emitter: phi {} mixes argument-buffer textures with other values",
                        phi.name
                    )
                })?;
                let label = self.label_id(label)?;
                if seen.insert(label) {
                    operands.push(Operand::IdRef(slot.unwrap_or(null_slot)));
                    operands.push(Operand::IdRef(label));
                }
            }
            let block = blocks
                .iter_mut()
                .find(|block| block.label.as_ref().and_then(|l| l.result_id) == Some(phi.block))
                .ok_or_else(|| format!("native emitter: missing block of phi {}", phi.name))?;
            block
                .instructions
                .insert(0, Self::inst(Op::Phi, Some(u32_ty), Some(phi.slot), operands));
        }
        Ok(())
    }

    fn forwarded_pointer_value(&self, value: &LlValue) -> LlValue {
        let mut value = value.clone();
        let mut visited = HashSet::default();
        while let LlValue::Local(name) = &value {
            if !visited.insert(name.clone()) {
                break;
            }
            let Some(source) = self.pointer_forward_values.get(name) else {
                break;
            };
            value = source.value.clone();
        }
        value
    }

    fn emit_selected_access_tree_phi(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
        result_ty: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        staged_emit(instructions, |instructions| {
            let LlType::Ptr(_) = result_ty else {
                return Ok(false);
            };
            let pointee = self
                .tir_use_pointees
                .get(name)
                .cloned()
                .or_else(|| self.pointer_pointees.get(name).cloned());
            let Some(pointee) = pointee else {
                return Ok(false);
            };
            if let [(LlValue::Local(a), left), (LlValue::Local(b), right)] = incoming {
                // An offset computed in one predecessor may not dominate the joined load.
                let arm = |local: &str| self.raw_offsets.get(local).filter(|raw| {
                    matches!(raw.addrspace, 1 | 2)
                        && self.direct_param_values.contains(&raw.root)
                        && raw.device_addr_base.is_none()
                        && !raw.unmodelable
                        && raw.dyn_terms.is_empty()
                });
                if let (Some(a), Some(b)) = (arm(a), arm(b)) {
                    if a.root != b.root && left != right
                        && self.tir_direct_load_pointers.contains(name)
                        && !self.ir.type_contains_pointer(&pointee)
                    {
                        let (a, b) = (a.clone(), b.clone());
                        let edges = [
                            (self.const_bool(true)?, self.label_id(left)?),
                            (self.const_bool(false)?, self.label_id(right)?),
                        ];
                        let cond = self.merge_selected_phi_ids(
                            edges.into_iter(), &LlType::Bool, instructions,
                        )?;
                        self.pointer_pointees.insert(name.to_string(), pointee.clone());
                        self.selected_access_trees.insert(name.to_string(), SelectedAccessTree {
                            cond,
                            true_arm: SelectedAccessArm::Raw(a),
                            false_arm: SelectedAccessArm::Raw(b),
                            pointee,
                        });
                        return Ok(true);
                    }
                }
            }
            let mut trees = Vec::with_capacity(incoming.len());
            for (value, label) in incoming {
                let LlValue::Local(local) = value else {
                    return Ok(false);
                };
                let tree = if let Some(tree) = self.selected_access_trees.get(local).cloned() {
                    if !types_compatible(&self.resolve_type(&tree.pointee)?, &pointee) {
                        return Ok(false);
                    }
                    tree
                } else if let Some(selected) = self.selected_pointers.get(local).cloned() {
                    self.build_selected_access_tree(
                        &selected,
                        &pointee,
                        &[],
                        &mut HashSet::default(),
                        instructions,
                    )?
                } else {
                    return Ok(false);
                };
                trees.push((tree, self.label_id(label)?));
            }
            let Some(tree) = self.merge_selected_access_tree_phi(&trees, instructions)? else {
                return Ok(false);
            };
            self.pointer_pointees
                .insert(name.to_string(), tree.pointee.clone());
            self.selected_access_trees.insert(name.to_string(), tree);
            Ok(true)
        })
    }

    fn merge_selected_access_tree_phi(
        &mut self,
        trees: &[(SelectedAccessTree, Word)],
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<SelectedAccessTree>, String> {
        let Some((first, _)) = trees.first() else {
            return Ok(None);
        };
        if trees
            .iter()
            .any(|(tree, _)| !types_compatible(&tree.pointee, &first.pointee))
        {
            return Ok(None);
        }
        let cond = self.merge_selected_phi_ids(
            trees.iter().map(|(tree, label)| (tree.cond, *label)),
            &LlType::Bool,
            instructions,
        )?;
        let true_arms = trees
            .iter()
            .map(|(tree, label)| (&tree.true_arm, *label))
            .collect::<Vec<_>>();
        let false_arms = trees
            .iter()
            .map(|(tree, label)| (&tree.false_arm, *label))
            .collect::<Vec<_>>();
        let Some(true_arm) =
            self.merge_selected_access_arm_phi(&true_arms, &first.pointee, instructions)?
        else {
            return Ok(None);
        };
        let Some(false_arm) =
            self.merge_selected_access_arm_phi(&false_arms, &first.pointee, instructions)?
        else {
            return Ok(None);
        };
        Ok(Some(SelectedAccessTree {
            cond,
            true_arm,
            false_arm,
            pointee: first.pointee.clone(),
        }))
    }

    fn merge_selected_access_arm_phi(
        &mut self,
        arms: &[(&SelectedAccessArm, Word)],
        pointee: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<SelectedAccessArm>, String> {
        let Some((first, _)) = arms.first() else {
            return Ok(None);
        };
        match first {
            SelectedAccessArm::Typed { storage, .. }
                if arms.iter().all(|(arm, _)| {
                    matches!(arm, SelectedAccessArm::Typed { storage: arm_storage, .. } if arm_storage == storage)
                }) =>
            {
                let ptr_type = self.ptr_type_id(*storage, pointee)?;
                let ids = arms.iter().map(|(arm, label)| {
                    let SelectedAccessArm::Typed { ptr, .. } = arm else {
                        unreachable!("shape checked above");
                    };
                    (*ptr, *label)
                });
                let ptr = self.merge_selected_phi_ids_with_type(ids, ptr_type, None, instructions);
                Ok(Some(SelectedAccessArm::Typed {
                    ptr,
                    storage: *storage,
                }))
            }
            SelectedAccessArm::Nested(_) if arms.iter().all(|(arm, _)| {
                matches!(arm, SelectedAccessArm::Nested(_))
            }) => {
                let nested = arms
                    .iter()
                    .map(|(arm, label)| {
                        let SelectedAccessArm::Nested(tree) = arm else {
                            unreachable!("shape checked above");
                        };
                        ((**tree).clone(), *label)
                    })
                    .collect::<Vec<_>>();
                Ok(self
                    .merge_selected_access_tree_phi(&nested, instructions)?
                    .map(|tree| SelectedAccessArm::Nested(Box::new(tree))))
            }
            SelectedAccessArm::Null
                if arms
                    .iter()
                    .all(|(arm, _)| matches!(arm, SelectedAccessArm::Null)) =>
            {
                Ok(Some(SelectedAccessArm::Null))
            }
            _ => Ok(None),
        }
    }

    pub(super) fn merge_selected_phi_ids(
        &mut self,
        ids: impl Iterator<Item = (Word, Word)>,
        ty: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let result_type = self.type_id(ty)?;
        Ok(self.merge_selected_phi_ids_with_type(ids, result_type, None, instructions))
    }

    pub(super) fn merge_selected_phi_ids_with_type(
        &mut self,
        ids: impl Iterator<Item = (Word, Word)>,
        result_type: Word,
        reserved: Option<Word>,
        instructions: &mut Vec<Instruction>,
    ) -> Word {
        let ids = ids.collect::<Vec<_>>();
        if reserved.is_none() && ids.iter().all(|(id, _)| *id == ids[0].0) {
            return ids[0].0;
        }
        let result = reserved.unwrap_or_else(|| self.fresh());
        let operands = ids
            .into_iter()
            .flat_map(|(id, label)| [Operand::IdRef(id), Operand::IdRef(label)])
            .collect::<Vec<_>>();
        instructions.push(Self::inst(
            Op::Phi,
            Some(result_type),
            Some(result),
            operands,
        ));
        result
    }

    pub(in crate::native) fn record_phi_edge_instructions(
        &mut self,
        predecessor: Word,
        instructions: Vec<Instruction>,
    ) {
        if instructions.is_empty() {
            return;
        }
        self.phi_edge_instructions
            .entry(predecessor)
            .or_default()
            .extend(instructions);
    }

    pub(in crate::native::emitter) fn pointer_phi_value_id(
        &mut self,
        value: &LlValue,
        result_ty: &LlType,
        meta: &PointerMeta,
        result_provenance: Option<&GepProvenance>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let Some(pointee) = meta.pointee.as_ref() else {
            return self.phi_value_id(value, result_ty, instructions);
        };
        if let Some(id) =
            self.typed_null_or_undef_pointer_id(value, meta.storage, pointee, instructions)?
        {
            return Ok(id);
        }
        let Some(template) = result_provenance else {
            if let LlValue::Local(name) = value {
                if meta.storage == StorageClass::Workgroup && self.param_values.contains(name) {
                    let ptr_ty = self.ptr_type_id(meta.storage, pointee)?;
                    let base = self.value_id(value, result_ty)?;
                    let zero = self.const_uint(0)?;
                    let result = self.fresh();
                    instructions.push(Self::inst(
                        Op::InBoundsAccessChain,
                        Some(ptr_ty),
                        Some(result),
                        vec![Operand::IdRef(base), Operand::IdRef(zero)],
                    ));
                    return Ok(result);
                }
            }
            return self.phi_value_id(value, result_ty, instructions);
        };
        let LlValue::Local(name) = value else {
            return self.phi_value_id(value, result_ty, instructions);
        };
        if self
            .values
            .get(name)
            .is_none_or(|(id, _)| *id != template.root)
        {
            return self.phi_value_id(value, result_ty, instructions);
        }
        let Some(index_ty) = template.indices.first().map(|index| index.ty.clone()) else {
            return self.phi_value_id(value, result_ty, instructions);
        };
        let Some(provenance) =
            self.provenance_for_pointer_value(value, Some(template), Some(&index_ty))?
        else {
            return self.phi_value_id(value, result_ty, instructions);
        };
        if !compatible_pointer_provenance(template, &provenance) {
            return self.phi_value_id(value, result_ty, instructions);
        }
        let ptr_ty = self.ptr_type_id(meta.storage, pointee)?;
        let result = self.fresh();
        let op = pointer_arithmetic_access_chain_op_for_storage(
            meta.storage,
            provenance.root_is_indexed_container,
            pointee,
            &provenance.indices,
        );
        let mut ops = vec![Operand::IdRef(provenance.root)];
        let mut indices = gep_spirv_indices(&provenance.indices)?;
        if indices.is_empty() && !provenance.indices.is_empty() {
            indices = provenance.indices.clone();
        }
        for idx in indices {
            ops.push(Operand::IdRef(self.value_id(&idx.value, &idx.ty)?));
        }
        instructions.push(Self::inst(op, Some(ptr_ty), Some(result), ops));
        self.note_record_step(result, provenance.root, &provenance.source_ty, &provenance.indices)?;
        Ok(result)
    }

    pub(in crate::native::emitter) fn emit_fcmp_resolved(
        &mut self,
        pred: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let operand_ty = self.resolve_type(&lhs.ty)?;
        let rhs_ty = self.resolve_type(&rhs.ty)?;
        if operand_ty != rhs_ty {
            return Err(format!(
                "native emitter: fcmp operand type mismatch {operand_ty:?} vs {rhs_ty:?}"
            ));
        }
        if let Some(lanes) = bfloat_lanes(&operand_ty) {
            let result_ty = float_compare_result_type(&shaped_type(LlType::Float, lanes))?;
            let result_type = self.type_id(&result_ty)?;
            let result = self.result_id(&name, &result_ty)?;
            let lhs_bits = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
            let rhs_bits = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
            if lanes <= 4 {
                let lhs_f32 = self.bfloat_bits_to_float_shaped_id(lhs_bits, lanes, instructions)?;
                let rhs_f32 = self.bfloat_bits_to_float_shaped_id(rhs_bits, lanes, instructions)?;
                instructions.push(Self::inst(
                    pred,
                    Some(result_type),
                    Some(result),
                    vec![Operand::IdRef(lhs_f32), Operand::IdRef(rhs_f32)],
                ));
                return Ok(());
            }
            let bits_type = self.type_id(&LlType::BFloat)?;
            let bool_type = self.type_id(&LlType::Bool)?;
            let mut comparisons = Vec::with_capacity(lanes as usize);
            for lane in 0..lanes {
                let lhs_lane = self.fresh();
                instructions.push(Self::inst(
                    Op::CompositeExtract,
                    Some(bits_type),
                    Some(lhs_lane),
                    vec![Operand::IdRef(lhs_bits), Operand::LiteralBit32(lane)],
                ));
                let rhs_lane = self.fresh();
                instructions.push(Self::inst(
                    Op::CompositeExtract,
                    Some(bits_type),
                    Some(rhs_lane),
                    vec![Operand::IdRef(rhs_bits), Operand::LiteralBit32(lane)],
                ));
                let lhs_f32 = self.bfloat_bits_to_float_shaped_id(lhs_lane, 1, instructions)?;
                let rhs_f32 = self.bfloat_bits_to_float_shaped_id(rhs_lane, 1, instructions)?;
                let comparison = self.fresh();
                instructions.push(Self::inst(
                    pred,
                    Some(bool_type),
                    Some(comparison),
                    vec![Operand::IdRef(lhs_f32), Operand::IdRef(rhs_f32)],
                ));
                comparisons.push(Operand::IdRef(comparison));
            }
            instructions.push(Self::inst(
                Op::CompositeConstruct,
                Some(result_type),
                Some(result),
                comparisons,
            ));
            return Ok(());
        }
        let result_ty = float_compare_result_type(&operand_ty)?;
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        instructions.push(Self::inst(
            pred,
            Some(result_type),
            Some(result),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));
        Ok(())
    }

    /// `fcmp ord a, b` is "neither operand is NaN"; `fcmp uno` is "either is NaN". Both are built
    /// from OpIsNan on each operand (lane-wise for vectors), since Vulkan has no OpOrdered/OpUnordered.
    pub(in crate::native::emitter) fn emit_fcmp_ordering_resolved(
        &mut self,
        ordered: bool,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let operand_ty = self.resolve_type(&lhs.ty)?;
        let rhs_ty = self.resolve_type(&rhs.ty)?;
        if operand_ty != rhs_ty {
            return Err(format!(
                "native emitter: fcmp operand type mismatch {operand_ty:?} vs {rhs_ty:?}"
            ));
        }
        if bfloat_lanes(&operand_ty).is_some() {
            return Err("native emitter: fcmp ord/uno on bfloat operands is unsupported".into());
        }
        let result_ty = float_compare_result_type(&operand_ty)?;
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        let lhs_nan = self.fresh();
        instructions.push(Self::inst(
            Op::IsNan,
            Some(result_type),
            Some(lhs_nan),
            vec![Operand::IdRef(lhs_id)],
        ));
        let rhs_nan = self.fresh();
        instructions.push(Self::inst(
            Op::IsNan,
            Some(result_type),
            Some(rhs_nan),
            vec![Operand::IdRef(rhs_id)],
        ));
        if ordered {
            let any_nan = self.fresh();
            instructions.push(Self::inst(
                Op::LogicalOr,
                Some(result_type),
                Some(any_nan),
                vec![Operand::IdRef(lhs_nan), Operand::IdRef(rhs_nan)],
            ));
            instructions.push(Self::inst(
                Op::LogicalNot,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(any_nan)],
            ));
        } else {
            instructions.push(Self::inst(
                Op::LogicalOr,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(lhs_nan), Operand::IdRef(rhs_nan)],
            ));
        }
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_icmp_ptr_resolved(
        &mut self,
        pred: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        name: String,
        rest: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if lhs.ty == LlType::Ptr(2)
            && [&lhs.value, &rhs.value].iter().any(|value| {
                matches!(value, LlValue::Local(local) if self.table_elements.contains_key(local))
                    || matches!(value, LlValue::Global(_) if !self.pointer_phi_values.is_empty())
                    || matches!(value, LlValue::Gep(_))
            })
            && staged_emit(instructions, |out| {
                // a form tables cannot express is left to the comparisons below, which compare or refuse it
                let Ok(Some(a)) = self.table_element(&lhs.value, out) else { return Ok(false) };
                let Ok(Some(b)) = self.table_element(&rhs.value, out) else { return Ok(false) };
                if !a.same_path(&b) {
                    return Ok(false);
                }
                out.push(Self::inst(
                    index_predicate(pred),
                    Some(self.type_id(&LlType::Bool)?),
                    Some(self.result_id(&name, &LlType::Bool)?),
                    vec![Operand::IdRef(a.index), Operand::IdRef(b.index)],
                ));
                Ok(true)
            })?
        {
            return Ok(());
        }
        // An index says nothing about null: the place of a null pointer is index 0. Addresses do.
        let mut place = name.clone();
        if let (Op::IEqual | Op::INotEqual, LlValue::Local(a), LlValue::Local(b)) = (pred, &lhs.value, &rhs.value) {
            let never = Some(self.const_bool(false)?);
            if (self.known_pointer_nullness(&lhs.value)? != never || self.known_pointer_nullness(&rhs.value)? != never)
                && ![a, b].iter().all(|pointer| self.raw_offsets.get(*pointer).is_some_and(|raw| raw.device_addr_base.is_some()))
            {
                place.push_str(".place");
            }
        }
        if let (LlType::Ptr(space @ (1 | 2)), LlValue::Local(a), LlValue::Local(b)) =
            (&lhs.ty, &lhs.value, &rhs.value)
        {
            // A selected address need not have a single typed GEP path. Compare byte offsets
            // only if all of its leaves have the same base as the other operand.
            let raw_pair = self.raw_offsets.contains_key(a) && self.raw_offsets.contains_key(b);
            let typed_pair = self.gep_provenance.get(a).zip(self.gep_provenance.get(b))
                .is_some_and(|(x, y)| compatible_pointer_provenance(x, y));
            if !raw_pair && !typed_pair
                && !(self.direct_param_values.contains(a) && self.direct_param_values.contains(b))
                && staged_emit(instructions, |out| {
                    let mut offsets = HashMap::default();
                    let Some((left, x)) = self.buffer_compare_offset(&lhs.value, *space, false, &mut offsets, out)?
                    else { return Ok(false) };
                    let Some((right, y)) = self.buffer_compare_offset(&rhs.value, *space, false, &mut offsets, out)?
                    else { return Ok(false) };
                    if left != right {
                        return Ok(false);
                    }
                    let result = self.result_id(&place, &LlType::Bool)?;
                    out.push(Self::inst(
                        index_predicate(pred), Some(self.type_id(&LlType::Bool)?), Some(result),
                        vec![Operand::IdRef(x), Operand::IdRef(y)],
                    ));
                    Ok(true)
                })?
            {
                return self.join_null_flags(pred, &name, &place, &lhs.value, &rhs.value, instructions);
            }
        }
        let is_equal = match pred {
            Op::IEqual => true,
            Op::INotEqual => false,
            _ => {
                if self.emit_raw_pointer_icmp(pred, &name, &lhs.value, &rhs.value, instructions)?
                    || self.emit_provenance_pointer_icmp(pred, &name, &lhs.value, &rhs.value, instructions)?
                    || self.emit_address_icmp(pred, &name, &lhs, &rhs, instructions)?
                {
                    return Ok(());
                }
                return Err(format!(
                    "native emitter: ordered pointer icmp has no proven common base: {rest}"
                ))
            }
        };
        if matches!((&lhs.value, &rhs.value), (LlValue::Zero, LlValue::Zero)) {
            let value = self.const_bool(is_equal)?;
            let result_ty = LlType::Bool;
            let result_type = self.type_id(&result_ty)?;
            let result = self.result_id(&name, &result_ty)?;
            instructions.push(Self::inst(
                Op::CopyObject,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(value)],
            ));
            return Ok(());
        }
        if let (LlValue::Local(lhs_name), LlValue::Local(rhs_name)) = (&lhs.value, &rhs.value) {
            if self.direct_param_values.contains(lhs_name)
                && self.direct_param_values.contains(rhs_name)
            {
                let equal = lhs_name == rhs_name;
                if !equal && self.emit_address_icmp(pred, &name, &lhs, &rhs, instructions)? {
                    return Ok(());
                }
                let value = self.const_bool(if is_equal { equal } else { !equal })?;
                let result_ty = LlType::Bool;
                let result_type = self.type_id(&result_ty)?;
                let result = self.result_id(&name, &result_ty)?;
                instructions.push(Self::inst(
                    Op::CopyObject,
                    Some(result_type),
                    Some(result),
                    vec![Operand::IdRef(value)],
                ));
                return Ok(());
            }
        }
        if let Some(equal) =
            self.selected_pointer_equality(&lhs, &rhs, instructions, 0)?
        {
            let result_ty = LlType::Bool;
            let result_type = self.type_id(&result_ty)?;
            let result = self.result_id(&name, &result_ty)?;
            instructions.push(Self::inst(
                if is_equal { Op::CopyObject } else { Op::LogicalNot },
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(equal)],
            ));
            return Ok(());
        }
        if self.emit_raw_pointer_icmp(pred, &place, &lhs.value, &rhs.value, instructions)?
            || self.emit_provenance_pointer_icmp(pred, &place, &lhs.value, &rhs.value, instructions)?
            || self.emit_address_icmp(pred, &place, &lhs, &rhs, instructions)?
        {
            return self.join_null_flags(pred, &name, &place, &lhs.value, &rhs.value, instructions);
        }
        if let (LlValue::Local(lhs_name), LlValue::Local(rhs_name)) = (&lhs.value, &rhs.value) {
            if let (Some((lhs_low, lhs_high)), Some((rhs_low, rhs_high))) = (
                self.pointer_payload_words.get(lhs_name).copied(),
                self.pointer_payload_words.get(rhs_name).copied(),
            ) {
                let result_ty = LlType::Bool;
                let result_type = self.type_id(&result_ty)?;
                let low_equal = self.fresh();
                instructions.push(Self::inst(
                    Op::IEqual,
                    Some(result_type),
                    Some(low_equal),
                    vec![Operand::IdRef(lhs_low), Operand::IdRef(rhs_low)],
                ));
                let high_equal = self.fresh();
                instructions.push(Self::inst(
                    Op::IEqual,
                    Some(result_type),
                    Some(high_equal),
                    vec![Operand::IdRef(lhs_high), Operand::IdRef(rhs_high)],
                ));
                let result = self.result_id(&name, &result_ty)?;
                if is_equal {
                    instructions.push(Self::inst(
                        Op::LogicalAnd,
                        Some(result_type),
                        Some(result),
                        vec![Operand::IdRef(low_equal), Operand::IdRef(high_equal)],
                    ));
                } else {
                    let equal = self.fresh();
                    instructions.push(Self::inst(
                        Op::LogicalAnd,
                        Some(result_type),
                        Some(equal),
                        vec![Operand::IdRef(low_equal), Operand::IdRef(high_equal)],
                    ));
                    instructions.push(Self::inst(
                        Op::LogicalNot,
                        Some(result_type),
                        Some(result),
                        vec![Operand::IdRef(equal)],
                    ));
                }
                return Ok(());
            }
        }
        let nullness = match (&lhs.value, &rhs.value) {
            (LlValue::Zero, value) | (value, LlValue::Zero) => {
                if self.variable_address(value).is_some() {
                    self.const_bool(false)?
                } else {
                    self.pointer_nullness_for_compare(value)?
                }
            }
            _ => {
                return Err(format!(
                    "native emitter: pointer icmp lacks a common base or comparable addresses: {rest}"
                ))
            }
        };
        let result_ty = LlType::Bool;
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        if is_equal {
            instructions.push(Self::inst(
                Op::CopyObject,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(nullness)],
            ));
        } else {
            instructions.push(Self::inst(
                Op::LogicalNot,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(nullness)],
            ));
        }
        Ok(())
    }

    /// Completes a comparison of two places (`place`) for pointers of which one may be null: null equals only null.
    fn join_null_flags(
        &mut self, pred: Op, name: &str, place: &str, lhs: &LlValue, rhs: &LlValue, instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if place == name {
            return Ok(());
        }
        let flags = [self.pointer_nullness_for_compare(lhs)?, self.pointer_nullness_for_compare(rhs)?].map(Operand::IdRef);
        let boolean = self.type_id(&LlType::Bool)?;
        let (either, same) = (self.fresh(), self.fresh());
        instructions.push(Self::inst(Op::LogicalOr, Some(boolean), Some(either), flags.to_vec()));
        let same_flags = if pred == Op::IEqual { Op::LogicalEqual } else { Op::LogicalNotEqual };
        instructions.push(Self::inst(same_flags, Some(boolean), Some(same), flags.to_vec()));
        let place = self.value_id(&LlValue::Local(place.to_string()), &LlType::Bool)?;
        let result = self.result_id(name, &LlType::Bool)?;
        instructions.push(Self::inst(Op::Select, Some(boolean), Some(result), [either, same, place].map(Operand::IdRef).to_vec()));
        Ok(())
    }

    /// Compares the addresses of two places that buffer arguments (or pointers read from memory) reach. One buffer may be bound
    /// to two arguments, so an index into each says nothing.
    fn emit_address_icmp(
        &mut self, pred: Op, name: &str, lhs: &TypedValue, rhs: &TypedValue, instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let (&LlType::Ptr(space @ (1 | 2)), &LlType::Ptr(1 | 2)) = (&lhs.ty, &rhs.ty) else { return Ok(false) };
        staged_emit(instructions, |out| {
            let mut offsets = HashMap::default();
            let Some((_, x)) = self.buffer_compare_offset(&lhs.value, space, true, &mut offsets, out)? else { return Ok(false) };
            let Some((_, y)) = self.buffer_compare_offset(&rhs.value, space, true, &mut offsets, out)? else { return Ok(false) };
            let result = self.result_id(name, &LlType::Bool)?;
            out.push(Self::inst(
                pred, Some(self.type_id(&LlType::Bool)?), Some(result), vec![Operand::IdRef(x), Operand::IdRef(y)],
            ));
            Ok(true)
        })
    }

    /// The address of a buffer argument of the entry function.
    fn argument_address(&mut self, name: &str, instructions: &mut Vec<Instruction>) -> Result<Option<Word>, String> {
        if !self.direct_param_indices.contains_key(name)
            || (self.ir.has_kernel_metadata && !self.data_buffer_params.contains(name))
        {
            return Ok(None);
        }
        let (low, high) = if self.ir.has_kernel_metadata {
            self.direct_buffer_payload(name)?
        } else {
            // Which parameters of a vertex or fragment function are bound buffers is known when the facts are lowered.
            let (mut code, known) = (Vec::new(), self.emit_sidecar.buffer_address_words.len());
            let words = self.emit_direct_buffer_address_payload(name, &mut code)?;
            self.emit_sidecar.buffer_address_words[known..].iter_mut().for_each(|fact| fact.only_compared = true);
            self.entry_address_instructions.append(&mut code);
            words
        };
        self.combine_pointer_payload_words(low, high, instructions).map(Some)
    }

    /// Equality of two pointers where either one is `select cond, a, b` and every leaf is a buffer argument: the select of
    /// pointers becomes a select of the leaf answers under the same condition.
    fn selected_pointer_equality(
        &mut self,
        lhs: &TypedValue,
        rhs: &TypedValue,
        instructions: &mut Vec<Instruction>,
        depth: u32,
    ) -> Result<Option<Word>, String> {
        if depth > 4 {
            return Ok(None);
        }
        let selected_of = |this: &Self, v: &TypedValue| match &v.value {
            LlValue::Local(n) => this.selected_pointers.get(n).cloned(),
            _ => None,
        };
        let (selected, other) = match (selected_of(self, lhs), selected_of(self, rhs)) {
            (Some(sel), _) => (sel, rhs.clone()),
            (None, Some(sel)) => (sel, lhs.clone()),
            (None, None) => {
                return match (&lhs.value, &rhs.value) {
                    (LlValue::Local(a), LlValue::Local(b))
                        if self.direct_param_values.contains(a)
                            && self.direct_param_values.contains(b) =>
                    {
                        let name = format!("metal2vulkan.same.argument.{}", self.fresh());
                        if a != b && self.emit_address_icmp(Op::IEqual, &name, lhs, rhs, instructions)? {
                            return self.value_id(&LlValue::Local(name), &LlType::Bool).map(Some);
                        }
                        Ok(Some(self.const_bool(a == b)?))
                    }
                    _ => Ok(None),
                };
            }
        };
        let arm = |value: &LlValue| TypedValue { ty: lhs.ty.clone(), value: value.clone() };
        let Some(when_true) =
            self.selected_pointer_equality(&arm(&selected.true_value), &other, instructions, depth + 1)?
        else {
            return Ok(None);
        };
        let Some(when_false) =
            self.selected_pointer_equality(&arm(&selected.false_value), &other, instructions, depth + 1)?
        else {
            return Ok(None);
        };
        let result_type = self.type_id(&LlType::Bool)?;
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::Select,
            Some(result_type),
            Some(result),
            vec![
                Operand::IdRef(selected.cond),
                Operand::IdRef(when_true),
                Operand::IdRef(when_false),
            ],
        ));
        Ok(Some(result))
    }

    /// The argument that a pointer comes from (its id) and the bytes from its start, or with `by_address` 0 and the address itself.
    fn buffer_compare_offset(
        &mut self,
        value: &LlValue,
        space: u32,
        by_address: bool,
        offsets: &mut HashMap<String, Option<(Word, Word)>>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<(Word, Word)>, String> {
        let LlValue::Local(name) = value else { return Ok(None) };
        if let Some(offset) = offsets.get(name) {
            return Ok(*offset);
        }
        // Break cycles and share repeated arms within this comparison's block.
        offsets.insert(name.clone(), None);
        let offset = if self.direct_param_values.contains(name) {
            let Some(&(root, LlType::Ptr(addrspace))) = self.values.get(name) else { return Ok(None) };
            if addrspace != space || self.opaque_resource_pointers.contains(name)
                || self.opaque_sampler_pointers.contains(name)
            {
                return Ok(None);
            }
            if by_address {
                let Some(address) = self.argument_address(name, instructions)? else { return Ok(None) };
                (0, address)
            } else {
                (root, self.const_signed_int(64, 0)?)
            }
        } else if let Some(gep) = self.forward_geps.get(name).cloned() {
            let Some((root, base)) = self.buffer_compare_offset(&gep.base.value, space, by_address, offsets, instructions)?
            else { return Ok(None) };
            let mut raw = self.apply_raw_gep(
                RawBufferOffset::root(String::new(), space), &gep.source_ty, &gep.indices,
            )?;
            if raw.unmodelable {
                return Ok(None);
            }
            raw.device_addr_base = Some(base);
            (root, self.materialize_device_address(&raw, instructions)?)
        } else if let (Some((a, b)), Some(cond)) = (
            self.forward_pointer_selects.get(name).cloned(),
            self.forward_pointer_select_conditions.get(name).cloned(),
        ) {
            let Some((left, x)) = self.buffer_compare_offset(&a.value, space, by_address, offsets, instructions)?
            else { return Ok(None) };
            let Some((right, y)) = self.buffer_compare_offset(&b.value, space, by_address, offsets, instructions)?
            else { return Ok(None) };
            if left != right {
                return Ok(None);
            }
            let condition = self.value_id_in(&cond.value, &cond.ty, instructions)?;
            let id = self.fresh();
            instructions.push(Self::inst(
                Op::Select, Some(self.type_id(&LlType::Int(64))?), Some(id),
                vec![Operand::IdRef(condition), Operand::IdRef(x), Operand::IdRef(y)],
            ));
            (left, id)
        } else if let Some(stored) = self.stored_pointer(name) {
            let Some(offset) = self.buffer_compare_offset(&stored, space, by_address, offsets, instructions)?
            else { return Ok(None) };
            offset
        } else if by_address {
            // A pointer that a loop moves (its bytes from an argument), or one that was read from memory (an address).
            let mut raw = match self.raw_offsets.get(name).cloned() {
                Some(raw) => raw,
                None => {
                    let step = format!("metal2vulkan.address.{}", self.fresh());
                    let Some(path) = self.normalized_pointer_icmp_provenance(value, &step, instructions)? else { return Ok(None) };
                    let argument = self.direct_param_indices.keys()
                        .find(|name| self.values.get(*name).is_some_and(|(id, _)| *id == path.root)).cloned();
                    let (Some(argument), None) = (argument, &path.root_indices) else { return Ok(None) };
                    self.apply_raw_gep(RawBufferOffset::root(argument, path.addrspace), &path.source_ty, &path.indices)?
                }
            };
            if raw.unmodelable {
                return Ok(None);
            }
            if raw.device_addr_base.is_none() {
                let root = raw.root.clone();
                raw.device_addr_base = self.argument_address(&root, instructions)?;
            }
            if raw.device_addr_base.is_none() {
                return Ok(None);
            }
            (0, self.materialize_device_address(&raw, instructions)?)
        } else {
            return Ok(None);
        };
        offsets.insert(name.clone(), Some(offset));
        Ok(Some(offset))
    }

    pub(in crate::native::emitter) fn emit_icmp_int_resolved(
        &mut self,
        pred: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        operand_ty: LlType,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let is_bool = match &operand_ty {
            LlType::Bool => true,
            LlType::Vector(elem, _) => matches!(elem.as_ref(), LlType::Bool),
            _ => false,
        };
        if is_bool {
            return self.emit_icmp_bool(pred, lhs, rhs, operand_ty, name, instructions);
        }
        if matches!(pred, Op::IEqual | Op::INotEqual) {
            for (value, zero) in [(&lhs, &rhs), (&rhs, &lhs)] {
                let LlValue::Local(id) = &value.value else { continue };
                let Some(&(_, Some(is_null))) = self.unresolved_ptrtoints.get(id) else { continue };
                if const_index_i64(zero) == Some(0) || matches!(zero.value, LlValue::Zero) {
                    instructions.push(Self::inst(
                        if pred == Op::IEqual { Op::CopyObject } else { Op::LogicalNot },
                        Some(self.type_id(&LlType::Bool)?),
                        Some(self.result_id(&name, &LlType::Bool)?),
                        vec![Operand::IdRef(is_null)],
                    ));
                    return Ok(());
                }
            }
        }
        let lhs_sym = self.symbolic_buffer_address_for_value(&lhs.value).cloned();
        let rhs_sym = self.symbolic_buffer_address_for_value(&rhs.value).cloned();
        match (lhs_sym, rhs_sym) {
            (None, None) => {}
            (Some(lhs_raw), Some(rhs_raw)) => {
                if !lhs_raw.unmodelable
                    && !rhs_raw.unmodelable
                    && lhs_raw.root == rhs_raw.root
                    && lhs_raw.addrspace == rhs_raw.addrspace
                {
                    let result_ty = int_compare_result_type(&operand_ty)?;
                    let result_type = self.type_id(&result_ty)?;
                    let result = self.result_id(&name, &result_ty)?;
                    let lhs_id = self.materialize_symbolic_byte_offset(
                        &lhs_raw,
                        &operand_ty,
                        instructions,
                    )?;
                    let rhs_id = self.materialize_symbolic_byte_offset(
                        &rhs_raw,
                        &operand_ty,
                        instructions,
                    )?;
                    let mut offsets = [lhs_id, rhs_id];
                    if index_predicate(pred) != pred {
                        // Flipping the sign bit maps signed displacement order to unsigned order.
                        let LlType::Int(bits) = self.resolve_type(&operand_ty)? else {
                            return Err("native emitter: expected integer buffer offset".into());
                        };
                        let ty = self.type_id(&operand_ty)?;
                        let sign = self.const_int(bits, 1u64 << (bits - 1))?;
                        for id in &mut offsets {
                            let biased = self.fresh();
                            instructions.push(Self::inst(
                                Op::BitwiseXor, Some(ty), Some(biased),
                                vec![Operand::IdRef(*id), Operand::IdRef(sign)],
                            ));
                            *id = biased;
                        }
                    }
                    instructions.push(Self::inst(
                        pred,
                        Some(result_type),
                        Some(result),
                        offsets.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
                    ));
                    return Ok(());
                }
                return Err(format!(
                    "native emitter: icmp ({name}) of symbolic buffer addresses from different or unmodelable buffers (`{}` vs `{}`) is unsupported without device addresses",
                    lhs_raw.root, rhs_raw.root
                ));
            }
            _ => {
                return Err(format!(
                    "native emitter: icmp ({name}) cannot compare a symbolic buffer address placeholder without a device address"
                ));
            }
        }
        let result_ty = int_compare_result_type(&operand_ty)?;
        let result_type = self.type_id(&result_ty)?;
        let result = self.result_id(&name, &result_ty)?;
        let mut lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let mut rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        if matches!(pred, Op::SLessThan | Op::SLessThanEqual | Op::SGreaterThan | Op::SGreaterThanEqual) {
            lhs_id = self.signed_operand(lhs_id, &operand_ty, instructions)?;
            rhs_id = self.signed_operand(rhs_id, &operand_ty, instructions)?;
        }
        instructions.push(Self::inst(
            pred,
            Some(result_type),
            Some(result),
            vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
        ));
        Ok(())
    }

    /// `icmp` on `i1` or `<N x i1>` (Apple's GL compiler emits it for GLSL `bvec` equality, e.g. in WebRender's
    /// fragment shaders). SPIR-V has no integer compare on booleans, so equality maps to OpLogical(Not)Equal and the
    /// ordered predicates to their boolean truth tables (i1 is unsigned 0/1, or signed 0/-1).
    fn emit_icmp_bool(
        &mut self,
        pred: Op,
        lhs: TypedValue,
        rhs: TypedValue,
        operand_ty: LlType,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let result_type = self.type_id(&operand_ty)?;
        let result = self.result_id(&name, &operand_ty)?;
        let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
        let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
        let direct = match pred {
            Op::IEqual => Some(Op::LogicalEqual),
            Op::INotEqual => Some(Op::LogicalNotEqual),
            _ => None,
        };
        if let Some(op) = direct {
            instructions.push(Self::inst(
                op,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
            ));
            return Ok(());
        }
        // (negate lhs, negate rhs, combine): unsigned 1 > 0, signed -1 < 0
        let (neg_lhs, neg_rhs, combine) = match pred {
            Op::UGreaterThan | Op::SLessThan => (false, true, Op::LogicalAnd),
            Op::UGreaterThanEqual | Op::SLessThanEqual => (false, true, Op::LogicalOr),
            Op::ULessThan | Op::SGreaterThan => (true, false, Op::LogicalAnd),
            Op::ULessThanEqual | Op::SGreaterThanEqual => (true, false, Op::LogicalOr),
            other => {
                return Err(format!(
                    "native emitter: icmp predicate {other:?} on booleans is not carried"
                ))
            }
        };
        let not = |emitter: &mut Self, id, instructions: &mut Vec<Instruction>| {
            let out = emitter.fresh();
            instructions.push(Self::inst(
                Op::LogicalNot,
                Some(result_type),
                Some(out),
                vec![Operand::IdRef(id)],
            ));
            out
        };
        let a = if neg_lhs { not(self, lhs_id, instructions) } else { lhs_id };
        let b = if neg_rhs { not(self, rhs_id, instructions) } else { rhs_id };
        instructions.push(Self::inst(
            combine,
            Some(result_type),
            Some(result),
            vec![Operand::IdRef(a), Operand::IdRef(b)],
        ));
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_raw_pointer_icmp(
        &mut self,
        pred: Op,
        name: &str,
        lhs: &LlValue,
        rhs: &LlValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let (LlValue::Local(lhs_name), LlValue::Local(rhs_name)) = (lhs, rhs) else {
            return Ok(false);
        };
        let (Some(lhs_raw), Some(rhs_raw)) = (
            self.raw_offsets.get(lhs_name).cloned(),
            self.raw_offsets.get(rhs_name).cloned(),
        ) else {
            return Ok(false);
        };
        if lhs_raw.unmodelable || rhs_raw.unmodelable {
            return Ok(false);
        }

        let result_ty = LlType::Bool;
        let result_type = self.type_id(&result_ty)?;
        let equal = self.fresh();
        let (lhs_index, rhs_index) = match (
            lhs_raw.device_addr_base.is_some(),
            rhs_raw.device_addr_base.is_some(),
        ) {
            (true, true) => (
                self.materialize_device_address(&lhs_raw, instructions)?,
                self.materialize_device_address(&rhs_raw, instructions)?,
            ),
            (false, false)
                if lhs_raw.root == rhs_raw.root && lhs_raw.addrspace == rhs_raw.addrspace =>
            {
                return self.emit_offset_icmp(pred, name, lhs_raw, rhs_raw, instructions);
            }
            _ => return Ok(false),
        };
        if !matches!(pred, Op::IEqual | Op::INotEqual) {
            let result = self.result_id(name, &result_ty)?;
            instructions.push(Self::inst(
                pred,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(lhs_index), Operand::IdRef(rhs_index)],
            ));
            return Ok(true);
        }
        instructions.push(Self::inst(
            Op::IEqual,
            Some(result_type),
            Some(equal),
            vec![Operand::IdRef(lhs_index), Operand::IdRef(rhs_index)],
        ));
        let result = self.result_id(name, &result_ty)?;
        match pred {
            Op::IEqual => instructions.push(Self::inst(
                Op::CopyObject,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(equal)],
            )),
            Op::INotEqual => instructions.push(Self::inst(
                Op::LogicalNot,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(equal)],
            )),
            _ => unreachable!(),
        }
        Ok(true)
    }

    fn emit_offset_icmp(
        &mut self,
        pred: Op,
        name: &str,
        lhs: RawBufferOffset,
        rhs: RawBufferOffset,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if lhs.unmodelable || rhs.unmodelable {
            return Ok(false);
        }
        // Use the constant displacement as the base of the existing 64-bit stride calculation.
        let mut offset = |mut raw: RawBufferOffset| {
            raw.device_addr_base = Some(self.const_signed_int(64, raw.const_off)?);
            raw.const_off = 0;
            self.materialize_device_address(&raw, instructions)
        };
        let a = offset(lhs)?;
        let b = offset(rhs)?;
        let boolean = self.type_id(&LlType::Bool)?;
        let result = self.result_id(name, &LlType::Bool)?;
        instructions.push(Self::inst(
            index_predicate(pred), Some(boolean), Some(result),
            vec![Operand::IdRef(a), Operand::IdRef(b)],
        ));
        Ok(true)
    }

    pub(in crate::native::emitter) fn emit_provenance_pointer_icmp(
        &mut self,
        pred: Op,
        name: &str,
        lhs: &LlValue,
        rhs: &LlValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        if self.emit_array_element_icmp(pred, name, lhs, rhs, instructions)? {
            return Ok(true);
        }
        staged_emit(instructions, |instructions| {
            let Some(lhs_provenance) =
                self.normalized_pointer_icmp_provenance(lhs, name, instructions)?
            else {
                return Ok(false);
            };
            let Some(rhs_provenance) =
                self.normalized_pointer_icmp_provenance(rhs, name, instructions)?
            else {
                return Ok(false);
            };
            if !compatible_pointer_provenance(&lhs_provenance, &rhs_provenance) {
                return Ok(false);
            }
            // An inner index can cross a row boundary and cancel an outer difference.
            if lhs_provenance.indices.iter().zip(&rhs_provenance.indices)
                .filter(|(l, r)| l != r).nth(1).is_some()
            {
                let base = RawBufferOffset::root(String::new(), lhs_provenance.addrspace);
                let ty = &lhs_provenance.source_ty;
                let lhs = self.apply_raw_gep(base.clone(), ty, &lhs_provenance.indices)?;
                let rhs = self.apply_raw_gep(base, ty, &rhs_provenance.indices)?;
                return self.emit_offset_icmp(pred, name, lhs, rhs, instructions);
            }
            if !matches!(pred, Op::IEqual | Op::INotEqual) {
                let pred = index_predicate(pred);
                let boolean = self.type_id(&LlType::Bool)?;
                let mut order = self.const_bool(matches!(pred,
                    Op::SLessThanEqual | Op::SGreaterThanEqual))?;
                for (l, r) in lhs_provenance.indices.iter().zip(&rhs_provenance.indices).rev() {
                    if l.ty != r.ty || !matches!(l.ty, LlType::Int(_)) {
                        return Ok(false);
                    }
                    let a = self.value_id_in(&l.value, &l.ty, instructions)?;
                    let b = self.value_id_in(&r.value, &r.ty, instructions)?;
                    if a == b { continue; }
                    let cmp = self.fresh();
                    let same = self.fresh();
                    for (op, id) in [(pred, cmp), (Op::IEqual, same)] {
                        instructions.push(Self::inst(
                            op, Some(boolean), Some(id), vec![Operand::IdRef(a), Operand::IdRef(b)],
                        ));
                    }
                    let next = self.fresh();
                    instructions.push(Self::inst(
                        Op::Select, Some(boolean), Some(next),
                        vec![Operand::IdRef(same), Operand::IdRef(order), Operand::IdRef(cmp)],
                    ));
                    order = next;
                }
                let result = self.result_id(name, &LlType::Bool)?;
                instructions.push(Self::inst(
                    Op::CopyObject, Some(boolean), Some(result), vec![Operand::IdRef(order)],
                ));
                return Ok(true);
            }
            let Some(equal) = self.emit_pointer_index_equality(
                &lhs_provenance.indices,
                &rhs_provenance.indices,
                instructions,
            )?
            else {
                return Ok(false);
            };

            let result_ty = LlType::Bool;
            let result_type = self.type_id(&result_ty)?;
            let result = self.result_id(name, &result_ty)?;
            match pred {
                Op::IEqual => instructions.push(Self::inst(
                    Op::CopyObject,
                    Some(result_type),
                    Some(result),
                    vec![Operand::IdRef(equal)],
                )),
                Op::INotEqual => instructions.push(Self::inst(
                    Op::LogicalNot,
                    Some(result_type),
                    Some(result),
                    vec![Operand::IdRef(equal)],
                )),
                _ => return Ok(false),
            }
            Ok(true)
        })
    }

    pub(in crate::native::emitter) fn normalized_pointer_icmp_provenance(
        &mut self,
        value: &LlValue,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<GepProvenance>, String> {
        let LlValue::Local(local) = value else {
            return Ok(None);
        };
        let Some(provenance) = self.gep_provenance.get(local).cloned() else {
            return Ok(None);
        };
        self.flatten_pointer_icmp_provenance(provenance, name, instructions, 0)
            .map(Some)
    }

    pub(in crate::native::emitter) fn flatten_pointer_icmp_provenance(
        &mut self,
        provenance: GepProvenance,
        name: &str,
        instructions: &mut Vec<Instruction>,
        depth: usize,
    ) -> Result<GepProvenance, String> {
        if depth >= 8 {
            return Ok(provenance);
        }
        let Some(root_name) = self.provenance_root_local_name(provenance.root) else {
            return Ok(provenance);
        };
        let Some(root_provenance) = self.gep_provenance.get(&root_name).cloned() else {
            return Ok(provenance);
        };
        let root_provenance =
            self.flatten_pointer_icmp_provenance(root_provenance, name, instructions, depth + 1)?;
        let Some(indices) = self.compose_followup_gep(
            name,
            &root_provenance,
            &provenance.source_ty,
            &provenance.indices,
            instructions,
        )?
        else {
            return Ok(provenance);
        };
        Ok(GepProvenance {
            root: root_provenance.root,
            addrspace: root_provenance.addrspace,
            source_ty: root_provenance.source_ty,
            indices,
            root_indices: None,
            root_is_indexed_container: root_provenance.root_is_indexed_container,
        })
    }

    pub(in crate::native::emitter) fn provenance_root_local_name(
        &self,
        root: Word,
    ) -> Option<String> {
        self.values.iter().filter_map(|(name, (id, _))| {
            (*id == root && self.gep_provenance.contains_key(name)).then(|| name.clone())
        }).min()
    }

    pub(in crate::native::emitter) fn emit_pointer_index_equality(
        &mut self,
        lhs: &[TypedValue],
        rhs: &[TypedValue],
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Word>, String> {
        if lhs.len() != rhs.len() {
            return Ok(None);
        }
        let result_type = self.type_id(&LlType::Bool)?;
        let mut equal = None;
        for (lhs, rhs) in lhs.iter().zip(rhs) {
            let lhs_ty = self.resolve_type(&lhs.ty)?;
            let rhs_ty = self.resolve_type(&rhs.ty)?;
            if lhs_ty != rhs_ty || !matches!(lhs_ty, LlType::Int(_)) {
                return Ok(None);
            }
            let lhs_id = self.value_id_in(&lhs.value, &lhs.ty, instructions)?;
            let rhs_id = self.value_id_in(&rhs.value, &rhs.ty, instructions)?;
            let index_equal = if lhs_id == rhs_id {
                self.const_bool(true)?
            } else {
                let index_equal = self.fresh();
                instructions.push(Self::inst(
                    Op::IEqual,
                    Some(result_type),
                    Some(index_equal),
                    vec![Operand::IdRef(lhs_id), Operand::IdRef(rhs_id)],
                ));
                index_equal
            };
            equal = Some(if let Some(prev_equal) = equal {
                if index_equal == self.const_bool(true)? {
                    prev_equal
                } else {
                    let combined = self.fresh();
                    instructions.push(Self::inst(
                        Op::LogicalAnd,
                        Some(result_type),
                        Some(combined),
                        vec![Operand::IdRef(prev_equal), Operand::IdRef(index_equal)],
                    ));
                    combined
                }
            } else {
                index_equal
            });
        }
        Ok(Some(equal.unwrap_or(self.const_bool(true)?)))
    }
}

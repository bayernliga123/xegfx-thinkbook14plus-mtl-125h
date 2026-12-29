use super::*;

impl Emitter {
    pub(in crate::native::emitter) fn emit_select_resolved(
        &mut self,
        cond: TypedValue,
        true_value: TypedValue,
        false_value: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let arms = [true_value.value.clone(), false_value.value.clone()];
        let selected_by = cond.clone();
        self.emit_select_arms(cond, true_value, false_value, name.clone(), instructions)?;
        self.keep_null_arm(&name, &selected_by, &arms, instructions)
    }

    /// A merge that stands on one arm's pointer also took that arm's "never null", though the other arm may be null:
    /// the null test then answers by the arm the condition picks, or is refused where an arm's answer is unknown.
    fn keep_null_arm(
        &mut self,
        name: &str,
        cond: &TypedValue,
        arms: &[LlValue; 2],
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let Some(&recorded) = self.pointer_nullness.get(name) else {
            return Ok(());
        };
        let never = self.const_bool(false)?;
        if recorded != never {
            return Ok(());
        }
        let mut nullness = [None; 2];
        for (arm, nullness) in arms.iter().zip(&mut nullness) {
            *nullness = match arm {
                LlValue::Zero => Some(self.const_bool(true)?),
                LlValue::Local(local) => self.pointer_nullness.get(local).copied(),
                _ => Some(never),
            };
        }
        if nullness.iter().all(|arm| arm.is_none_or(|arm| arm == never)) {
            return Ok(());
        }
        let [Some(true_is_null), Some(false_is_null)] = nullness else {
            self.pointer_nullness.remove(name);
            return Ok(());
        };
        let is_null = if true_is_null == false_is_null {
            true_is_null
        } else {
            let cond = self.value_id_in(&cond.value, &cond.ty, instructions)?;
            let bool_ty = self.type_id(&LlType::Bool)?;
            let is_null = self.fresh();
            instructions.push(Self::inst(
                Op::Select,
                Some(bool_ty),
                Some(is_null),
                vec![Operand::IdRef(cond), Operand::IdRef(true_is_null), Operand::IdRef(false_is_null)],
            ));
            is_null
        };
        self.record_pointer_nullness(name.to_string(), is_null);
        Ok(())
    }

    fn emit_select_arms(
        &mut self,
        cond: TypedValue,
        true_value: TypedValue,
        false_value: TypedValue,
        name: String,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let result_ty = self.resolve_type(&true_value.ty)?;
        let false_ty = self.resolve_type(&false_value.ty)?;
        if self.symbolic_buffer_address_for_value(&cond.value).is_some()
            || self.symbolic_buffer_address_for_value(&true_value.value).is_some()
            || self.symbolic_buffer_address_for_value(&false_value.value).is_some()
        {
            return Err(format!(
                "native emitter: select ({name}) cannot read a symbolic buffer address placeholder without a device address"
            ));
        }
        if !types_compatible(&result_ty, &false_ty) {
            return Err(format!(
                "native emitter: select arm type mismatch {result_ty:?} vs {false_ty:?}"
            ));
        }
        let cond_id = self.value_id_in(&cond.value, &cond.ty, instructions)?;
        if self.is_argument_handle(&name, &result_ty)
            && self.try_emit_argument_texture_select(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
                instructions,
            )?
        {
            return Ok(());
        }
        if result_ty == LlType::Ptr(2)
            && self.emit_table_select(&name, cond_id, &true_value.value, &false_value.value, instructions)?
        {
            return Ok(());
        }
        if let LlType::Ptr(_) = result_ty {
            let arm_is_deferred = |value: &LlValue| {
                matches!(value, LlValue::Local(local)
                    if self.selected_pointers.contains_key(local)
                        || self.selected_access_trees.contains_key(local))
            };
            if arm_is_deferred(&true_value.value) || arm_is_deferred(&false_value.value) {
                self.selected_pointers.insert(
                    name.clone(),
                    SelectedPointer {
                        cond: cond_id,
                        true_value: true_value.value.clone(),
                        false_value: false_value.value.clone(),
                        ty: result_ty.clone(),
                    },
                );
                return Ok(());
            }
            // Two constant tables of one type, only read: nothing to choose until the read.
            if matches!(result_ty, LlType::Ptr(2))
                && self.tir_direct_load_pointers.contains(&name)
                && self.same_typed_globals(&true_value.value, &false_value.value)
            {
                self.selected_pointers.insert(
                    name,
                    SelectedPointer {
                        cond: cond_id,
                        true_value: true_value.value,
                        false_value: false_value.value,
                        ty: result_ty,
                    },
                );
                return Ok(());
            }
            if self.emit_raw_pointer_select_index(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
                instructions,
            )? {
                return Ok(());
            }
            if self.record_cross_storage_pointer_select(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
            )? {
                return Ok(());
            }
            if self.record_incompatible_pointee_load_select(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
            )? {
                return Ok(());
            }
            if let (true, LlType::Ptr(addrspace @ 1..=2)) = (self.bda_device_pointers, &result_ty) {
                let loaded = |emitter: &Self, value: &LlValue| {
                    matches!(value, LlValue::Local(local) if emitter
                        .raw_offsets
                        .get(local)
                        .is_some_and(|raw| raw.device_addr_base.is_some() && !raw.unmodelable))
                };
                let direct = |emitter: &Self, value: &LlValue| {
                    matches!(value, LlValue::Local(local) if emitter.bda_direct_addresses.contains_key(local))
                };
                let disabled = |emitter: &Self, value: &LlValue| {
                    matches!(value, LlValue::Local(local) if emitter.ir.metadata_disabled_buffer_params.iter().any(|(_, param)| param == local))
                };
                let arms = [&true_value.value, &false_value.value];
                // two stepped addresses already have pointers, which the select below joins
                let stepped = |emitter: &Self, value: &LlValue| {
                    matches!(value, LlValue::Local(local) if emitter
                        .raw_offsets
                        .get(local)
                        .is_some_and(|raw| raw.const_off != 0 || !raw.dyn_terms.is_empty()))
                };
                if arms.iter().all(|arm| loaded(self, arm) || direct(self, arm))
                    // a table of device pointers can only keep an address, also of two plain buffer arguments
                    && (crate::local_table_bda_on() || arms.iter().any(|arm| loaded(self, arm) || disabled(self, arm)))
                    && !arms.iter().all(|arm| stepped(self, arm))
                {
                    // neither arm has a pointer id of its own (Logical SPIR-V cannot load one), so the addresses are chosen between
                    let true_address = self.bda_phi_address_id(&true_value.value, instructions)?;
                    let false_address = self.bda_phi_address_id(&false_value.value, instructions)?;
                    let address_type = self.type_id(&LlType::Int(64))?;
                    let address = self.result_id(&bda_address_name(&name), &LlType::Int(64))?;
                    instructions.push(Self::inst(
                        Op::Select,
                        Some(address_type),
                        Some(address),
                        vec![
                            Operand::IdRef(cond_id),
                            Operand::IdRef(true_address),
                            Operand::IdRef(false_address),
                        ],
                    ));
                    self.bda_address_values.insert(address);
                    self.bda_direct_addresses.insert(name.clone(), address);
                    let mut raw = RawBufferOffset::root(format!(".bda_{address}"), *addrspace);
                    raw.device_addr_base = Some(address);
                    self.raw_offsets.insert(name.clone(), raw);
                    self.pointer_storage.insert(name.clone(), StorageClass::PhysicalStorageBuffer);
                    self.pointer_pointees.insert(name.clone(), LlType::Int(8));
                    self.emit_device_address_nullness(&name, address, instructions)?;
                    self.used_device_address = true;
                    return Ok(());
                }
            }
        }
        let pointer_meta =
            self.pointer_merge_meta(&[&true_value.value, &false_value.value], &result_ty)?;
        let mut pointer_provenance = None;
        let nullable_data_arm = match (&true_value.value, &false_value.value) {
            (LlValue::Zero, LlValue::Local(local)) | (LlValue::Local(local), LlValue::Zero) => {
                self.data_buffer_params.contains(local) || self.raw_offsets.contains_key(local)
            }
            _ => false,
        };
        if nullable_data_arm && !self.pointer_phi_incoming_values.contains(&name) {
            let concrete = if matches!(true_value.value, LlValue::Zero) {
                &false_value.value
            } else {
                &true_value.value
            };
            if let LlType::Ptr(addrspace) = result_ty {
                let storage = self.pointer_storage_for(concrete, addrspace)?;
                if matches!(
                    storage,
                    StorageClass::StorageBuffer | StorageClass::UniformConstant
                ) {
                    self.selected_pointers.insert(
                        name,
                        SelectedPointer {
                            cond: cond_id,
                            true_value: true_value.value,
                            false_value: false_value.value,
                            ty: result_ty,
                        },
                    );
                    return Ok(());
                }
            }
        }
        if let LlType::Ptr(addrspace) = result_ty {
            let local_pair = addrspace == 0
                && matches!((&true_value.value, &false_value.value), (LlValue::Local(_), LlValue::Local(_)));
            if let Some(meta) = pointer_meta.as_ref() {
                let arm_storage_mismatch = |emitter: &Self,
                                            value: &LlValue|
                 -> Result<bool, String> {
                    if matches!(value, LlValue::Zero | LlValue::Undef) {
                        return Ok(false);
                    }
                    if let Some(storage) = emitter.pointer_value_actual_storage(value, instructions)
                    {
                        return Ok(storage != meta.storage);
                    }
                    if let LlValue::Local(name) = value {
                        if emitter.forward_gep_base_is_unmodeled(name) {
                            return Ok(true);
                        }
                    }
                    Ok(emitter
                        .pointer_meta_for_value(value, addrspace)?
                        .is_some_and(|arm_meta| arm_meta.storage != meta.storage))
                };
                if arm_storage_mismatch(self, &true_value.value)?
                    || arm_storage_mismatch(self, &false_value.value)?
                {
                    if local_pair {
                        return Err(format!("native emitter: incompatible local pointer select {name}"));
                    }
                    if !self.emit_collapsed_local_pointer_merge(
                        &name, addrspace, [&true_value.value, &false_value.value], instructions,
                    )? {
                        let pointee = meta.pointee.as_ref().unwrap_or(&LlType::Int(8)).clone();
                        self.define_unmodeled_pointer_value(&name, addrspace, &pointee)?;
                        self.record_lost_merge(&name);
                    }
                    return Ok(());
                }
            }
            if self.record_selected_storage_pointer(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
                pointer_meta.as_ref(),
                instructions,
            )? {
                return Ok(());
            }
            if self.record_deferred_buffer_pointer_select(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
                pointer_meta.as_ref(),
            )? {
                return Ok(());
            }
            let can_select_pointer = pointer_meta.as_ref().is_some_and(|meta| {
                matches!(
                    meta.storage,
                    StorageClass::StorageBuffer
                        | StorageClass::UniformConstant
                        | StorageClass::Workgroup
                        | StorageClass::PhysicalStorageBuffer
                )
            });
            if can_select_pointer
                && self.try_emit_decayed_aggregate_pointer_select(
                    &name,
                    &result_ty,
                    &true_value.value,
                    &false_value.value,
                    cond_id,
                    pointer_meta.as_ref(),
                    instructions,
                )?
            {
                return Ok(());
            }
            pointer_provenance = self.emit_pointer_select_provenance(
                &name,
                &result_ty,
                &true_value.value,
                &false_value.value,
                cond_id,
                instructions,
            )?;
            // A local [0, i] path can use a normal array access chain below.
            if !can_select_pointer
                && pointer_provenance.as_ref().is_none_or(|p| p.indices.len() == 1)
            {
                if let Some(provenance) = pointer_provenance {
                    self.gep_provenance.insert(name.clone(), provenance);
                    if let Some(meta) = pointer_meta {
                        self.record_pointer_meta(name, meta);
                    }
                } else if local_pair {
                    if self.tir_null_only_selects.contains(&name) {
                        let a = self.pointer_nullness_for_compare(&true_value.value)?;
                        let b = self.pointer_nullness_for_compare(&false_value.value)?;
                        if a == b {
                            self.record_pointer_nullness(name, a);
                            return Ok(());
                        }
                    }
                    // The placeholder would turn every load, including a cursor backedge, into zero.
                    return Err(format!("native emitter: Function pointer select {name} needs distinct access paths"));
                } else if !self.emit_collapsed_local_pointer_merge(
                    &name, addrspace, [&true_value.value, &false_value.value], instructions,
                )? {
                    self.define_unmodeled_byte_pointer_value(&name, addrspace)?;
                    self.record_lost_merge(&name);
                }
                return Ok(());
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
                for index in self.merged_chain_indices(provenance, *storage, instructions)? {
                    operands.push(Operand::IdRef(self.value_id(&index.value, &index.ty)?));
                }
                instructions.push(Self::inst(op, Some(result_type), Some(result), operands));
                self.note_record_step(result, provenance.root, &provenance.source_ty, &provenance.indices)?;
                self.record_pointer_meta(name.clone(), meta.clone());
                self.gep_provenance.insert(name, provenance.clone());
                return Ok(());
            }
        }
        let result_type = self.pointer_aware_type_id(&result_ty, pointer_meta.as_ref())?;
        let result = self.result_id(&name, &result_ty)?;
        let true_id = if let Some(meta) = pointer_meta.as_ref() {
            self.pointer_select_arm_id(&true_value.value, &true_value.ty, meta, instructions)?
        } else {
            self.value_id_in(&true_value.value, &true_value.ty, instructions)?
        };
        let false_id = if let Some(meta) = pointer_meta.as_ref() {
            self.pointer_select_arm_id(&false_value.value, &false_value.ty, meta, instructions)?
        } else {
            self.value_id_in(&false_value.value, &false_value.ty, instructions)?
        };
        instructions.push(Self::inst(
            Op::Select,
            Some(result_type),
            Some(result),
            vec![
                Operand::IdRef(cond_id),
                Operand::IdRef(true_id),
                Operand::IdRef(false_id),
            ],
        ));
        if let Some(meta) = pointer_meta {
            let selected = SelectedPointer {
                ty: result_ty.clone(),
                cond: cond_id,
                true_value: true_value.value.clone(),
                false_value: false_value.value.clone(),
            };
            if !self.pointer_nullness.contains_key(&name) {
                if let Some(is_null) = self.selected_pointer_nullness_id(&selected, instructions)? {
                    self.record_pointer_nullness(name.clone(), is_null);
                }
            }
            self.record_pointer_meta(name.clone(), meta);
        }
        if let Some(provenance) = pointer_provenance {
            self.gep_provenance.insert(name.clone(), provenance);
        }
        let _ = self.emit_raw_pointer_select_index(
            &name,
            &result_ty,
            &true_value.value,
            &false_value.value,
            cond_id,
            instructions,
        )?;
        if matches!(result_ty, LlType::Int(_)) {
            self.record_int_alignment(
                &name,
                &result_ty,
                add_int_alignment(
                    self.int_value_alignment(&true_value.value),
                    self.int_value_alignment(&false_value.value),
                ),
            );
        }
        Ok(())
    }

    fn same_typed_globals(&self, a: &LlValue, b: &LlValue) -> bool {
        let ty = |value: &LlValue| match value {
            LlValue::Global(name) => self.ir.globals.iter().find(|g| &g.name == name).map(|g| &g.ty),
            _ => None,
        };
        ty(a).is_some() && ty(a) == ty(b)
    }

    pub(super) fn is_argument_handle(&self, name: &str, ty: &LlType) -> bool {
        match ty {
            LlType::Ptr(1) => self.argument_texture_names.contains(name),
            LlType::Ptr(2) => !self.ir.nested_sampler_roots.is_empty() && self.opaque_sampler_pointers.contains(name),
            _ => false,
        }
    }

    /// The heap slot word of an argument-buffer handle, `Some(None)` for null, None for anything else.
    pub(in crate::native::emitter) fn argument_texture_slot(&self, value: &LlValue) -> Option<Option<Word>> {
        if matches!(value, LlValue::Zero | LlValue::Undef) {
            return Some(None);
        }
        let LlValue::Local(local) = value else {
            return None;
        };
        let id = self.values.get(local)?.0;
        let facts = &self.emit_sidecar;
        facts
            .buffer_pointer_heap_loads
            .iter()
            .find(|fact| fact.id == id)
            .map(|fact| fact.slot)
            .or_else(|| {
                facts
                    .device_handle_heap_loads
                    .iter()
                    .find(|fact| fact.id == id && fact.sampler == self.opaque_sampler_pointers.contains(local))
                    .map(|fact| fact.slot)
            })
            .map(Some)
    }

    /// A select between two textures of an argument buffer (or one and null). A handle there is only its heap slot,
    /// so the choice is made between the slot words and the result is one more handle: queries, reads and
    /// `is_null_texture` of it (slot 0) then follow the condition.
    fn try_emit_argument_texture_select(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let (Some(when_true), Some(when_false)) = (
            self.argument_texture_slot(true_value),
            self.argument_texture_slot(false_value),
        ) else {
            return Ok(false);
        };
        if when_true.is_none() && when_false.is_none() {
            return Ok(false);
        }
        let null_slot = self.const_uint(0)?;
        let u32_ty = self.type_id(&LlType::Int(32))?;
        let slot = self.fresh();
        instructions.push(Self::inst(
            Op::Select,
            Some(u32_ty),
            Some(slot),
            vec![
                Operand::IdRef(cond_id),
                Operand::IdRef(when_true.unwrap_or(null_slot)),
                Operand::IdRef(when_false.unwrap_or(null_slot)),
            ],
        ));
        let id = self.result_id(name, result_ty)?;
        self.emit_sidecar
            .device_handle_heap_loads
            .push(crate::emit_sidecar::DeviceHandleHeapLoad { id, slot, sampler: *result_ty == LlType::Ptr(2) });
        self.pointer_storage.insert(name.to_string(), StorageClass::Private);
        Ok(true)
    }

    pub(in crate::native::emitter) fn record_cross_storage_pointer_select(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
    ) -> Result<bool, String> {
        let LlType::Ptr(addrspace) = result_ty else {
            return Ok(false);
        };
        if matches!(true_value, LlValue::Zero | LlValue::Undef)
            || matches!(false_value, LlValue::Zero | LlValue::Undef)
            || self.pointer_phi_incoming_values.contains(name)
        {
            return Ok(false);
        }
        let true_storage = self.pointer_storage_for(true_value, *addrspace)?;
        let false_storage = self.pointer_storage_for(false_value, *addrspace)?;
        if true_storage == false_storage {
            return Ok(false);
        }
        let value_readable = |storage| {
            matches!(
                storage,
                StorageClass::Private
                    | StorageClass::UniformConstant
                    | StorageClass::StorageBuffer
                    | StorageClass::PhysicalStorageBuffer
                    | StorageClass::Workgroup
            )
        };
        if !value_readable(true_storage) || !value_readable(false_storage) {
            return Ok(false);
        }
        let opaque_parameter_arm = |value: &LlValue| {
            matches!(value, LlValue::Local(local)
                if self.param_values.contains(local) && !self.data_buffer_params.contains(local))
        };
        let selected_has_data_pointee = self.tir_use_pointees.contains_key(name);
        if *addrspace == 2
            && !selected_has_data_pointee
            && (opaque_parameter_arm(true_value) || opaque_parameter_arm(false_value))
        {
            self.define_unmodeled_byte_pointer_value(name, *addrspace)?;
            self.record_lost_merge(name);
            return Ok(true);
        }
        self.selected_pointers.insert(
            name.to_string(),
            SelectedPointer {
                cond: cond_id,
                true_value: true_value.clone(),
                false_value: false_value.clone(),
                ty: result_ty.clone(),
            },
        );
        Ok(true)
    }

    fn record_incompatible_pointee_load_select(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
    ) -> Result<bool, String> {
        let LlType::Ptr(addrspace) = result_ty else {
            return Ok(false);
        };
        if !self.tir_direct_load_pointers.contains(name)
            || matches!(true_value, LlValue::Zero | LlValue::Undef)
            || matches!(false_value, LlValue::Zero | LlValue::Undef)
            || self.pointer_phi_incoming_values.contains(name)
        {
            return Ok(false);
        }
        let Some(true_pointee) = self.pointer_pointee_for_value(true_value)? else {
            return Ok(false);
        };
        let Some(false_pointee) = self.pointer_pointee_for_value(false_value)? else {
            return Ok(false);
        };
        if types_compatible(
            &self.resolve_type(&true_pointee)?,
            &self.resolve_type(&false_pointee)?,
        ) {
            return Ok(false);
        }
        let value_readable = |storage| {
            matches!(
                storage,
                StorageClass::Private
                    | StorageClass::UniformConstant
                    | StorageClass::StorageBuffer
                    | StorageClass::PhysicalStorageBuffer
                    | StorageClass::Workgroup
            )
        };
        if !value_readable(self.pointer_storage_for(true_value, *addrspace)?)
            || !value_readable(self.pointer_storage_for(false_value, *addrspace)?)
        {
            return Ok(false);
        }
        self.selected_pointers.insert(
            name.to_string(),
            SelectedPointer {
                cond: cond_id,
                true_value: true_value.clone(),
                false_value: false_value.clone(),
                ty: result_ty.clone(),
            },
        );
        Ok(true)
    }

    pub(in crate::native::emitter) fn pointer_select_arm_id(
        &mut self,
        value: &LlValue,
        ty: &LlType,
        meta: &PointerMeta,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let Some(pointee) = meta.pointee.as_ref() else {
            return self.value_id_in(value, ty, instructions);
        };
        match self.typed_null_or_undef_pointer_id(value, meta.storage, pointee, instructions)? {
            Some(id) => Ok(id),
            None => self.value_id_in(value, ty, instructions),
        }
    }

    pub(in crate::native::emitter) fn try_emit_decayed_aggregate_pointer_select(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
        meta: Option<&PointerMeta>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let LlType::Ptr(addrspace) = result_ty else {
            return Ok(false);
        };
        if meta.and_then(|m| m.pointee.as_ref()).is_some() {
            return Ok(false);
        }
        let storage = llvm_pointer_storage(*addrspace)?;
        let (Some((elem_true, levels_true)), Some((elem_false, levels_false))) = (
            self.aggregate_pointer_arm_scalar_element(true_value)?,
            self.aggregate_pointer_arm_scalar_element(false_value)?,
        ) else {
            return Ok(false);
        };
        if elem_true != elem_false {
            return Ok(false);
        }
        let elem = elem_true;
        let result_type = self.ptr_type_id(storage, &elem)?;
        let true_id = self.decay_pointer_arm_to_element(
            true_value,
            *addrspace,
            storage,
            &elem,
            levels_true,
            instructions,
        )?;
        let false_id = self.decay_pointer_arm_to_element(
            false_value,
            *addrspace,
            storage,
            &elem,
            levels_false,
            instructions,
        )?;
        let result = self.result_id(name, result_ty)?;
        instructions.push(Self::inst(
            Op::Select,
            Some(result_type),
            Some(result),
            vec![
                Operand::IdRef(cond_id),
                Operand::IdRef(true_id),
                Operand::IdRef(false_id),
            ],
        ));
        self.record_pointer_meta(
            name.to_string(),
            PointerMeta {
                storage,
                pointee: Some(elem),
            },
        );
        Ok(true)
    }

    pub(in crate::native::emitter) fn aggregate_pointer_arm_scalar_element(
        &self,
        value: &LlValue,
    ) -> Result<Option<(LlType, usize)>, String> {
        if !matches!(value, LlValue::Local(_) | LlValue::Global(_)) {
            return Ok(None);
        }
        let Some(pointee) = self.pointer_pointee_for_value(value)? else {
            return Ok(None);
        };
        let mut ty = self.resolve_type(&pointee)?;
        let mut levels = 0usize;
        while let LlType::Array(elem, _) = ty {
            ty = self.resolve_type(&elem)?;
            levels += 1;
        }
        if levels == 0 {
            return Ok(None);
        }
        match ty {
            LlType::Int(_)
            | LlType::Float
            | LlType::Half
            | LlType::BFloat
            | LlType::Vector(_, _) => Ok(Some((ty, levels))),
            _ => Ok(None),
        }
    }

    pub(in crate::native::emitter) fn decay_pointer_arm_to_element(
        &mut self,
        value: &LlValue,
        addrspace: u32,
        storage: StorageClass,
        elem: &LlType,
        levels: usize,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let base = self.value_id_in(value, &LlType::Ptr(addrspace), instructions)?;
        let zero = self.const_uint(0)?;
        let mut ops = vec![Operand::IdRef(base)];
        for _ in 0..levels {
            ops.push(Operand::IdRef(zero));
        }
        let ptr_type = self.ptr_type_id(storage, elem)?;
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::AccessChain,
            Some(ptr_type),
            Some(result),
            ops,
        ));
        Ok(result)
    }

    pub(in crate::native::emitter) fn typed_null_or_undef_pointer_id(
        &mut self,
        value: &LlValue,
        storage: StorageClass,
        pointee: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Word>, String> {
        if !matches!(value, LlValue::Zero | LlValue::Undef) {
            return Ok(None);
        }
        let ptr_type = self.ptr_type_id(storage, pointee)?;
        let id = self.fresh();
        if storage == StorageClass::PhysicalStorageBuffer {
            let zero = self.const_signed_int(64, 0)?;
            instructions.push(Self::inst(
                Op::ConvertUToPtr,
                Some(ptr_type),
                Some(id),
                vec![Operand::IdRef(zero)],
            ));
            return Ok(Some(id));
        }
        self.module.types_global_values.push(Self::inst(
            Op::ConstantNull,
            Some(ptr_type),
            Some(id),
            vec![],
        ));
        Ok(Some(id))
    }

    pub(in crate::native::emitter) fn record_selected_storage_pointer(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
        pointer_meta: Option<&PointerMeta>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let LlType::Ptr(addrspace) = result_ty else {
            return Ok(false);
        };
        let Some(meta) = pointer_meta else {
            return Ok(false);
        };
        if self.pointer_phi_incoming_values.contains(name) {
            return Ok(false);
        }
        if !matches!(
            meta.storage,
            StorageClass::StorageBuffer | StorageClass::UniformConstant
        ) {
            return Ok(false);
        }
        let true_is_null = matches!(true_value, LlValue::Zero);
        let false_is_null = matches!(false_value, LlValue::Zero);
        if meta.pointee.is_none() {
            let concrete_data = match (true_value, false_value) {
                (LlValue::Zero, LlValue::Local(local)) | (LlValue::Local(local), LlValue::Zero) => {
                    self.data_buffer_params.contains(local) || self.raw_offsets.contains_key(local)
                }
                _ => false,
            };
            if !concrete_data {
                return Ok(false);
            }
        }
        if !(matches!(true_value, LlValue::Local(_)) || true_is_null)
            || !(matches!(false_value, LlValue::Local(_)) || false_is_null)
            || (true_is_null && false_is_null)
        {
            return Ok(false);
        }
        if !true_is_null
            && self
                .pointer_meta_for_value(true_value, *addrspace)?
                .as_ref()
                != Some(meta)
        {
            return Ok(false);
        }
        if !false_is_null
            && self
                .pointer_meta_for_value(false_value, *addrspace)?
                .as_ref()
                != Some(meta)
        {
            return Ok(false);
        }
        self.selected_pointers.insert(
            name.to_string(),
            SelectedPointer {
                cond: cond_id,
                true_value: true_value.clone(),
                false_value: false_value.clone(),
                ty: result_ty.clone(),
            },
        );
        self.record_pointer_meta(name.to_string(), meta.clone());
        if let Some(provenance) = self.emit_pointer_select_provenance(
            name,
            result_ty,
            true_value,
            false_value,
            cond_id,
            instructions,
        )? {
            self.gep_provenance.insert(name.to_string(), provenance);
        }
        if true_is_null || false_is_null {
            let is_null = if true_is_null {
                cond_id
            } else {
                let bool_ty = self.type_id(&LlType::Bool)?;
                let is_null = self.fresh();
                instructions.push(Self::inst(
                    Op::LogicalNot,
                    Some(bool_ty),
                    Some(is_null),
                    vec![Operand::IdRef(cond_id)],
                ));
                is_null
            };
            self.record_pointer_nullness(name.to_string(), is_null);
        } else if !self.pointer_phi_values.is_empty() {
            let is_null = self.const_bool(false)?;
            self.record_pointer_nullness(name.to_string(), is_null);
        }
        Ok(true)
    }

    pub(in crate::native::emitter) fn record_deferred_buffer_pointer_select(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
        pointer_meta: Option<&PointerMeta>,
    ) -> Result<bool, String> {
        let engage = pointer_meta.is_some_and(|meta| {
            meta.pointee.is_none()
                && matches!(
                    meta.storage,
                    StorageClass::StorageBuffer | StorageClass::UniformConstant
                )
        });
        if !engage {
            return Ok(false);
        }
        let (LlValue::Local(true_name), LlValue::Local(false_name)) = (true_value, false_value)
        else {
            return Ok(false);
        };
        let param_arm_is_opaque = |name: &String| {
            self.param_values.contains(name) && !self.data_buffer_params.contains(name)
        };
        if param_arm_is_opaque(true_name) || param_arm_is_opaque(false_name) {
            return Ok(false);
        }
        if self.pointer_phi_incoming_values.contains(name) || !self.pointer_phi_values.is_empty() {
            return Ok(false);
        }
        self.selected_pointers.insert(
            name.to_string(),
            SelectedPointer {
                cond: cond_id,
                true_value: true_value.clone(),
                false_value: false_value.clone(),
                ty: result_ty.clone(),
            },
        );
        let is_null = self.const_bool(false)?;
        self.record_pointer_nullness(name.to_string(), is_null);
        Ok(true)
    }
}

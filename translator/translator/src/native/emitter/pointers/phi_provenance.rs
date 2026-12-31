use super::*;

impl Emitter {
    pub(in crate::native::emitter) fn emit_pointer_select_provenance(
        &mut self,
        name: &str,
        result_ty: &LlType,
        true_value: &LlValue,
        false_value: &LlValue,
        cond_id: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<GepProvenance>, String> {
        if !matches!(result_ty, LlType::Ptr(_)) {
            return Ok(None);
        }
        let Some(mut template) = self.first_merge_provenance([true_value, false_value].into_iter())
        else {
            return Ok(None);
        };
        // A scalar step from &array[0] composes to [0, i]. Only i varies.
        let position = match template.indices.as_slice() {
            [_] => 0,
            [_, _] if matches!(template.source_ty, LlType::Array(_, _)) => 1,
            _ => return Ok(None),
        };
        let index_ty = template.indices[position].ty.clone();
        let mut index_for = |value: &LlValue| -> Result<Option<TypedValue>, String> {
            if position == 1 {
                let LlValue::Local(local) = value else {
                    return Ok(None);
                };
                let Some(p) = self.gep_provenance.get(local) else {
                    return Ok(None);
                };
                if self.pointer_storage.get(local) != Some(&StorageClass::Function)
                    || !compatible_pointer_provenance(&template, p)
                    || p.root_indices.is_some()
                    || const_index(p.indices.first()) != Some(0)
                    || p.indices[1].ty != index_ty
                {
                    return Ok(None);
                }
                return Ok(Some(p.indices[1].clone()));
            }
            if matches!(value, LlValue::Zero) {
                return Ok(Some(TypedValue {
                    ty: index_ty.clone(),
                    value: LlValue::Int(0),
                }));
            }
            Ok(self
                .provenance_for_pointer_value(value, Some(&template), Some(&index_ty))?
                .filter(|p| compatible_pointer_provenance(&template, p))
                .map(|p| p.indices[0].clone()))
        };
        let Some(true_index) = index_for(true_value)? else {
            return Ok(None);
        };
        let Some(false_index) = index_for(false_value)? else {
            return Ok(None);
        };

        let result_type = self.type_id(&index_ty)?;
        let index_name = pointer_index_name(name);
        let result = self.result_id(&index_name, &index_ty)?;
        let true_id = self.value_id_in(&true_index.value, &true_index.ty, instructions)?;
        let false_id = self.value_id_in(&false_index.value, &false_index.ty, instructions)?;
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
        template.indices[position].value = LlValue::Local(index_name);
        template.root_indices = None;
        Ok(Some(template))
    }

    pub(in crate::native::emitter) fn first_merge_provenance<'a>(
        &self,
        mut values: impl Iterator<Item = &'a LlValue>,
    ) -> Option<GepProvenance> {
        values.find_map(|value| match value {
            LlValue::Local(name) => self.gep_provenance.get(name).cloned(),
            _ => None,
        })
    }

    pub(in crate::native::emitter) fn pointer_phi_template_provenance(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
    ) -> Result<Option<GepProvenance>, String> {
        if let Some(template) = self.array_walk_template(name, incoming)? {
            return Ok(Some(template));
        }
        if let Some(template) = self.first_merge_provenance(incoming.iter().map(|(value, _)| value))
        {
            if template.indices.len() != 1 {
                if let Some(forward_template) =
                    self.pointer_phi_forward_template_provenance(name, incoming)?
                {
                    return Ok(Some(forward_template));
                }
            }
            return Ok(Some(template));
        }
        if let Some(template) = self.pointer_phi_forward_template_provenance(name, incoming)? {
            return Ok(Some(template));
        }
        let mut visited = HashSet::default();
        let values = incoming
            .iter()
            .map(|(value, _)| value.clone())
            .collect::<Vec<_>>();
        if let Some(template) = self.pointer_network_forward_template(&values, &mut visited)? {
            return Ok(Some(template));
        }
        Ok(None)
    }

    pub(super) fn prepare_loop_index(
        &self,
        name: &str,
        incoming: &[(LlValue, String)],
        template: &mut GepProvenance,
    ) -> bool {
        let [index] = template.indices.as_mut_slice() else {
            return false;
        };
        let mut recurrence = false;
        let mut width = 0;
        for (value, _) in incoming {
            let LlValue::Local(arm) = value else {
                continue;
            };
            let step = self.forward_geps.get(arm).filter(|gep| {
                matches!(&gep.base.value, LlValue::Local(base) if base == name)
            });
            let selected = self.forward_select_recurrence_gep(arm, name);
            let indices = if let Some(gep) = step.or(selected.as_ref()) {
                recurrence = true;
                // combine_gep_indices elides a zero step even when its literal is wider.
                if const_index(gep.indices.first()) == Some(0) {
                    continue;
                }
                &gep.indices
            } else if let Some(p) = self.gep_provenance.get(arm) {
                &p.indices
            } else {
                continue;
            };
            if let [TypedValue { ty: LlType::Int(bits), .. }] = indices.as_slice() {
                width = width.max(*bits);
            }
        }
        if recurrence {
            if let LlType::Int(bits) = &mut index.ty {
                *bits = (*bits).max(width);
            }
        }
        recurrence
    }

    fn pointer_network_forward_template(
        &mut self,
        values: &[LlValue],
        visited: &mut HashSet<String>,
    ) -> Result<Option<GepProvenance>, String> {
        for value in values {
            let LlValue::Local(name) = value else {
                continue;
            };
            if !visited.insert(name.clone()) {
                continue;
            }
            let found = if let Some(provenance) = self.gep_provenance.get(name).cloned() {
                Some(provenance)
            } else if let Some(gep) = self.forward_geps.get(name).cloned() {
                self.forward_gep_template_provenance(&gep)?
            } else if let Some(incoming) = self.tir_phi_incomings.get(name).cloned() {
                let values = incoming
                    .into_iter()
                    .map(|(value, _)| value)
                    .collect::<Vec<_>>();
                self.pointer_network_forward_template(&values, visited)?
            } else if let Some((true_value, false_value)) =
                self.forward_pointer_selects.get(name).cloned()
            {
                self.pointer_network_forward_template(
                    &[true_value.value, false_value.value],
                    visited,
                )?
            } else {
                None
            };
            if found.is_some() {
                return Ok(found);
            }
        }
        Ok(None)
    }

    fn forward_gep_template_provenance(
        &mut self,
        gep: &LlGep,
    ) -> Result<Option<GepProvenance>, String> {
        let LlType::Ptr(addrspace) = self.resolve_type(&gep.base.ty)? else {
            return Ok(None);
        };
        let Some(root) = self.forward_phi_root_id(&gep.base.value, &gep.base.ty)? else {
            return Ok(None);
        };
        Ok(Some(GepProvenance {
            root,
            addrspace,
            source_ty: self.resolve_type(&gep.source_ty)?,
            indices: gep.indices.clone(),
            root_indices: None,
            root_is_indexed_container: self.is_indexed_container_root(root, None),
        }))
    }

    pub(in crate::native::emitter) fn pointer_phi_forward_template_provenance(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
    ) -> Result<Option<GepProvenance>, String> {
        let direct_gep = incoming.iter().find_map(|(value, _)| {
            let LlValue::Local(incoming_name) = value else {
                return None;
            };
            let gep = self.forward_geps.get(incoming_name)?;
            matches!(&gep.base.value, LlValue::Local(base_name) if base_name == name)
                .then(|| gep.clone())
        });
        let select_gep = incoming.iter().find_map(|(value, _)| {
            let LlValue::Local(incoming_name) = value else {
                return None;
            };
            self.forward_select_recurrence_gep(incoming_name, name)
        });
        let Some(gep) = direct_gep.as_ref().or(select_gep.as_ref()) else {
            return Ok(None);
        };
        let LlValue::Local(base_name) = &gep.base.value else {
            return Ok(None);
        };
        if base_name != name || gep.indices.len() != 1 {
            return Ok(None);
        }
        let LlType::Ptr(addrspace) = self.resolve_type(&gep.base.ty)? else {
            return Ok(None);
        };
        let root_candidates = incoming
            .iter()
            .filter_map(|(value, _)| {
                let is_self_forward_gep = match value {
                    LlValue::Local(incoming_name) => {
                        self.forward_geps.get(incoming_name).is_some_and(|gep| {
                            matches!(&gep.base.value, LlValue::Local(base_name) if base_name == name)
                        }) || self
                            .forward_select_recurrence_gep(incoming_name, name)
                            .is_some()
                    }
                    _ => false,
                };
                (!is_self_forward_gep).then(|| value.clone())
            })
            .collect::<Vec<_>>();
        let root = root_candidates
            .iter()
            .find_map(|value| self.forward_phi_root_id(value, &gep.base.ty).ok().flatten());
        let Some(root) = root else {
            return Ok(None);
        };
        // typed_buffer_gep divides inbounds byte steps into slots before composing the back edge.
        let mut source_ty = self.resolve_type(&gep.source_ty)?;
        if direct_gep.is_some()
            && gep.inbounds
            && matches!(addrspace, 1 | 2)
            && source_ty == LlType::Int(8)
        {
            if let [start] = root_candidates.as_slice() {
                if let Some(PointerMeta {
                    storage: StorageClass::StorageBuffer | StorageClass::UniformConstant,
                    pointee: Some(element @ (LlType::Int(32) | LlType::Float)),
                }) = self.pointer_meta_for_value(start, addrspace)?
                {
                    source_ty = element;
                }
            }
        }
        Ok(Some(GepProvenance {
            root,
            addrspace,
            source_ty,
            indices: vec![TypedValue {
                ty: gep.indices[0].ty.clone(),
                value: LlValue::Int(0),
            }],
            root_indices: None,
            root_is_indexed_container: self.is_indexed_container_root(root, None),
        }))
    }

    pub(super) fn forward_gep_chain_rooted_at(&self, value: &str, root: &str) -> Option<LlGep> {
        let mut current = value;
        let mut seen = crate::fxhash::HashSet::default();
        loop {
            if !seen.insert(current) {
                return None;
            }
            let gep = self.forward_geps.get(current)?;
            let LlValue::Local(base) = &gep.base.value else {
                return None;
            };
            if base == root {
                return Some(gep.clone());
            }
            current = base;
        }
    }

    pub(in crate::native::emitter) fn forward_select_recurrence_gep(
        &self,
        select: &str,
        phi: &str,
    ) -> Option<LlGep> {
        let (true_value, false_value) = self.forward_pointer_selects.get(select)?;
        let (self_arm, advanced_arm) = if matches!(&true_value.value, LlValue::Local(name) if name == phi)
        {
            (true_value, false_value)
        } else if matches!(&false_value.value, LlValue::Local(name) if name == phi) {
            (false_value, true_value)
        } else {
            return None;
        };
        if !matches!(&self_arm.ty, LlType::Ptr(_)) {
            return None;
        }
        let LlValue::Local(advanced_name) = &advanced_arm.value else {
            return None;
        };
        self.forward_gep_chain_rooted_at(advanced_name, phi)
    }

    fn forward_phi_root_id(
        &mut self,
        value: &LlValue,
        ty: &LlType,
    ) -> Result<Option<Word>, String> {
        // Resolving an unreserved phi here would restart the walk with a fresh visited set.
        if matches!(value, LlValue::Local(name) if self.reserving_phis.contains(name)) {
            return Ok(None);
        }
        if let Ok(id) = self.value_id(value, ty) {
            return Ok(Some(id));
        }
        let LlValue::Local(name) = value else {
            return Ok(None);
        };
        if self.values.contains_key(name) {
            return Ok(None);
        }
        let Some(have_ty) = self.tir_result_types.get(name).cloned() else {
            return Ok(None);
        };
        let want = self.resolve_type(ty)?;
        let have = self.resolve_type(&have_ty)?;
        if !types_compatible(&have, &want) {
            return Ok(None);
        }
        Ok(Some(self.result_id(name, &have_ty)?))
    }

    pub(in crate::native::emitter) fn provenance_for_pointer_value(
        &mut self,
        value: &LlValue,
        template: Option<&GepProvenance>,
        index_ty: Option<&LlType>,
    ) -> Result<Option<GepProvenance>, String> {
        let provenance = self.provenance_or_guess(value, template, index_ty)?;
        if let (LlValue::Local(name), Some(provenance)) = (value, &provenance) {
            if !self.values.contains_key(name) {
                self.guessed_provenance.push((name.clone(), provenance.clone()));
            }
        }
        Ok(provenance)
    }

    /// A pointer that a phi read over a back edge got its root before it was emitted. The index of that phi counts
    /// from this root, so the pointer must have turned out to have it.
    pub(in crate::native::emitter) fn check_guessed_provenance(&mut self) -> Result<(), String> {
        for (name, guess) in std::mem::take(&mut self.guessed_provenance) {
            if !self.gep_provenance.get(&name).is_some_and(|p| compatible_pointer_provenance(&guess, p)) {
                return Err(format!(
                    "native emitter: pointer {name} has another root than an earlier pointer phi assumed"
                ));
            }
        }
        Ok(())
    }

    fn provenance_or_guess(
        &mut self,
        value: &LlValue,
        template: Option<&GepProvenance>,
        index_ty: Option<&LlType>,
    ) -> Result<Option<GepProvenance>, String> {
        // a pointer that is not emitted yet is left to the guess below, which is checked at the end
        let pending = matches!(value, LlValue::Local(name) if !self.values.contains_key(name));
        if let Some(template) = template.filter(|template| !pending && template.root_is_indexed_container) {
            let merged = matches!(value, LlValue::Local(name) if self
                .gep_provenance
                .get(name)
                .is_some_and(|have| compatible_pointer_provenance(template, have)));
            if !merged && template.indices.len() == 1 {
                if let Some((root, mut index)) = self.array_element(value, &template.source_ty) {
                    if root == template.root {
                        if const_index_i64(&index).is_some() {
                            index.ty = template.indices[0].ty.clone();
                        }
                        let mut provenance = template.clone();
                        provenance.indices = vec![index];
                        provenance.root_indices = None;
                        return Ok(Some(provenance));
                    }
                }
            }
        }
        match value {
            LlValue::Local(name) => {
                let had_existing_provenance = self.gep_provenance.contains_key(name);
                if let Some(provenance) = self.gep_provenance.get(name).cloned() {
                    if let Some(template) = template {
                        if compatible_pointer_provenance(template, &provenance) {
                            return Ok(Some(provenance));
                        }
                    } else {
                        return Ok(Some(provenance));
                    }
                }
                let (Some(template), Some(index_ty)) = (template, index_ty) else {
                    if let Some(template) = template {
                        // A phi that has a place already keeps it, in another variable too.
                        if !had_existing_provenance && self.tir_phi_incomings.contains_key(name) {
                            return self
                                .reserve_pointer_provenance_from_template(name, template, false);
                        }
                        if let Some(gep) = self.forward_geps.get(name).cloned() {
                            let provenance = self.forward_gep_template_provenance(&gep)?;
                            if provenance.as_ref().is_some_and(|provenance| {
                                compatible_pointer_provenance(template, provenance)
                            }) {
                                return Ok(provenance);
                            }
                        }
                    }
                    if let Some(provenance) = self.gep_provenance.get(name).cloned() {
                        return Ok(Some(provenance));
                    }
                    return Ok(None);
                };
                if self
                    .values
                    .get(name)
                    .is_some_and(|(id, _)| *id == template.root)
                {
                    let provenance = GepProvenance {
                        root: template.root,
                        addrspace: template.addrspace,
                        source_ty: template.source_ty.clone(),
                        indices: vec![TypedValue {
                            ty: index_ty.clone(),
                            value: LlValue::Int(0),
                        }],
                        root_indices: None,
                        root_is_indexed_container: template.root_is_indexed_container,
                    };
                    if !had_existing_provenance {
                        self.gep_provenance.insert(name.clone(), provenance.clone());
                    }
                    return Ok(Some(provenance));
                }
                if let Some(provenance) =
                    self.forward_gep_pointer_provenance(name, template, index_ty)?
                {
                    return Ok(Some(provenance));
                }
                if let Some(provenance) =
                    self.forward_select_pointer_provenance(name, template, index_ty)?
                {
                    return Ok(Some(provenance));
                }
                if self.values.contains_key(name) {
                    return Ok(None);
                }
                let index_name = pointer_index_name(name);
                self.result_id(&index_name, index_ty)?;
                let provenance = GepProvenance {
                    root: template.root,
                    addrspace: template.addrspace,
                    source_ty: template.source_ty.clone(),
                    indices: vec![TypedValue {
                        ty: index_ty.clone(),
                        value: LlValue::Local(index_name),
                    }],
                    root_indices: None,
                    root_is_indexed_container: template.root_is_indexed_container,
                };
                self.gep_provenance.insert(name.clone(), provenance.clone());
                Ok(Some(provenance))
            }
            LlValue::Undef => {
                let Some(mut provenance) = template.cloned() else {
                    return Ok(None);
                };
                let mut selected_ty = provenance.source_ty.clone();
                for (position, index) in provenance.indices.iter_mut().enumerate() {
                    let structural =
                        structural_pointer_index(position, &mut selected_ty, index, false)
                        .ok_or_else(|| {
                            "native emitter: undefined pointer provenance has an invalid structural path"
                                .to_string()
                        })?;
                    if !structural {
                        index.value = LlValue::Undef;
                    }
                }
                Ok(Some(provenance))
            }
            _ => Ok(None),
        }
    }

    pub(in crate::native::emitter) fn reserve_pointer_provenance_from_template(
        &mut self,
        name: &str,
        template: &GepProvenance,
        first_index_is_pointer_arithmetic: bool,
    ) -> Result<Option<GepProvenance>, String> {
        let mut indices = Vec::with_capacity(template.indices.len());
        let mut selected_ty = template.source_ty.clone();
        for (position, template_index) in template.indices.iter().enumerate() {
            let Some(structural_literal) = structural_pointer_index(
                position,
                &mut selected_ty,
                template_index,
                first_index_is_pointer_arithmetic,
            ) else {
                return Ok(None);
            };
            if structural_literal {
                indices.push(template_index.clone());
                continue;
            }
            let index_name = if template.indices.len() == 1 {
                pointer_index_name(name)
            } else {
                format!("{}.{position}", pointer_index_name(name))
            };
            self.result_id(&index_name, &template_index.ty)?;
            indices.push(TypedValue {
                ty: template_index.ty.clone(),
                value: LlValue::Local(index_name),
            });
        }
        let provenance = GepProvenance {
            root: template.root,
            addrspace: template.addrspace,
            source_ty: template.source_ty.clone(),
            indices,
            root_indices: None,
            root_is_indexed_container: template.root_is_indexed_container,
        };
        self.gep_provenance
            .insert(name.to_string(), provenance.clone());
        Ok(Some(provenance))
    }

    pub(in crate::native::emitter) fn forward_gep_pointer_provenance(
        &mut self,
        name: &str,
        template: &GepProvenance,
        index_ty: &LlType,
    ) -> Result<Option<GepProvenance>, String> {
        let Some(gep) = self.forward_geps.get(name).cloned() else {
            return Ok(None);
        };
        let LlValue::Local(base_name) = &gep.base.value else {
            return Ok(None);
        };
        let base_index_name = pointer_index_name(base_name);
        if !self.values.contains_key(&base_index_name) || gep.indices.len() != 1 {
            return Ok(None);
        }
        let LlType::Ptr(addrspace) = self.resolve_type(&gep.base.ty)? else {
            return Ok(None);
        };
        let source_ty = self.resolve_type(&gep.source_ty)?;
        if addrspace != template.addrspace || source_ty != template.source_ty {
            return Ok(None);
        }
        let index_name = pointer_index_name(name);
        self.result_id(&index_name, index_ty)?;
        let provenance = GepProvenance {
            root: template.root,
            addrspace: template.addrspace,
            source_ty: template.source_ty.clone(),
            indices: vec![TypedValue {
                ty: index_ty.clone(),
                value: LlValue::Local(index_name),
            }],
            root_indices: None,
            root_is_indexed_container: template.root_is_indexed_container,
        };
        self.gep_provenance
            .insert(name.to_string(), provenance.clone());
        Ok(Some(provenance))
    }

    fn forward_select_pointer_provenance(
        &mut self,
        name: &str,
        template: &GepProvenance,
        index_ty: &LlType,
    ) -> Result<Option<GepProvenance>, String> {
        let Some((true_value, false_value)) = self.forward_pointer_selects.get(name).cloned()
        else {
            return Ok(None);
        };
        let phi_name = [&true_value, &false_value].into_iter().find_map(|value| {
            let LlValue::Local(phi_name) = &value.value else {
                return None;
            };
            (self.tir_phi_incomings.contains_key(phi_name)
                && self.forward_select_recurrence_gep(name, phi_name).is_some())
            .then_some(phi_name.clone())
        });
        let Some(phi_name) = phi_name else {
            return Ok(None);
        };
        let Some(gep) = self.forward_select_recurrence_gep(name, &phi_name) else {
            return Ok(None);
        };
        let LlType::Ptr(addrspace) = self.resolve_type(&gep.base.ty)? else {
            return Ok(None);
        };
        let source_ty = self.resolve_type(&gep.source_ty)?;
        if addrspace != template.addrspace
            || source_ty != template.source_ty
            || gep.indices.len() != 1
        {
            return Ok(None);
        }
        let index_name = pointer_index_name(name);
        self.result_id(&index_name, index_ty)?;
        let provenance = GepProvenance {
            root: template.root,
            addrspace: template.addrspace,
            source_ty: template.source_ty.clone(),
            indices: vec![TypedValue {
                ty: index_ty.clone(),
                value: LlValue::Local(index_name),
            }],
            root_indices: None,
            root_is_indexed_container: template.root_is_indexed_container,
        };
        self.gep_provenance
            .insert(name.to_string(), provenance.clone());
        Ok(Some(provenance))
    }

    pub(in crate::native::emitter) fn materialize_reserved_pointer_index(
        &mut self,
        name: &str,
        index: &TypedValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let index_name = pointer_index_name(name);
        if !self.values.contains_key(&index_name) {
            return Ok(());
        }
        let index_ty = self.resolve_type(&index.ty)?;
        let value = self.value_id(&index.value, &index_ty)?;
        let result_type = self.type_id(&index_ty)?;
        let result = self.result_id(&index_name, &index_ty)?;
        if value != result {
            instructions.push(Self::inst(
                Op::CopyObject,
                Some(result_type),
                Some(result),
                vec![Operand::IdRef(value)],
            ));
        }
        Ok(())
    }

    pub(in crate::native::emitter) fn reserve_pointer_phi_provenance(
        &mut self,
        name: &str,
    ) -> Result<(), String> {
        if self.gep_provenance.contains_key(name) {
            return Ok(());
        }
        let Some(incoming) = self.tir_phi_incomings.get(name).cloned() else {
            return Ok(());
        };
        self.reserving_phis.insert(name.to_string());
        let template = self.pointer_phi_template_provenance(name, &incoming);
        self.reserving_phis.remove(name);
        let Some(mut template) = template? else {
            return Ok(());
        };
        self.prepare_loop_index(name, &incoming, &mut template);
        self.reserve_pointer_provenance_from_template(name, &template, false)?;
        Ok(())
    }

    pub(in crate::native::emitter) fn record_pointer_meta(
        &mut self,
        name: String,
        meta: PointerMeta,
    ) {
        self.pointer_storage.insert(name.clone(), meta.storage);
        if let Some(pointee) = meta.pointee {
            self.pointer_pointees.insert(name, pointee);
        }
    }

    pub(in crate::native::emitter) fn record_pointer_nullness(
        &mut self,
        name: String,
        is_null: Word,
    ) {
        // "Never null" is a guess for a pointer that may be null: a step has the flag of its base, the others have none.
        if self.interner.bool_constants.get(&false) == Some(&is_null) && self.nullable_pointers.contains(&name) {
            let base = self.forward_geps.get(&name).map(|gep| &gep.base.value);
            if let Some(&flag) = base.and_then(|base| if let LlValue::Local(base) = base { self.pointer_nullness.get(base) } else { None }) {
                self.pointer_nullness.insert(name, flag);
            }
            return;
        }
        self.pointer_nullness.insert(name, is_null);
    }

    pub(in crate::native::emitter) fn emit_pointer_nullness_phi(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
        result_ty: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if !matches!(result_ty, LlType::Ptr(_)) {
            return Ok(());
        }
        let mut flags = Vec::with_capacity(incoming.len());
        for (value, _) in incoming {
            flags.push(match (self.known_pointer_nullness(value)?, value) {
                (Some(flag), _) => flag,
                // The end of the function knows it, or refuses the function: then the pointers become addresses.
                (None, LlValue::Local(later)) => {
                    let id = self.fresh();
                    *self.promised_nullness.entry(later.clone()).or_insert(id)
                }
                (None, _) => return Err(format!("native emitter: pointer nullness is not known for {name}")),
            });
        }
        let bool_ty = LlType::Bool;
        let result_type = self.type_id(&bool_ty)?;
        let result = self.result_id(&pointer_null_name(name), &bool_ty)?;
        let mut ops = Vec::new();
        let mut seen_incoming: HashMap<Word, Word> = HashMap::default();
        for (value_id, (_, label)) in flags.into_iter().zip(incoming) {
            let label_id = self.label_id(label)?;
            if let Some(existing) = seen_incoming.insert(label_id, value_id) {
                if existing != value_id {
                    return Err(format!(
                        "native emitter: pointer nullness phi has multiple values from predecessor {label}"
                    ));
                }
                continue;
            }
            ops.push(Operand::IdRef(value_id));
            ops.push(Operand::IdRef(label_id));
        }
        instructions.push(Self::inst(Op::Phi, Some(result_type), Some(result), ops));
        self.pointer_nullness.insert(name.to_string(), result);
        Ok(())
    }

    /// Puts the flags of pointers that were defined after the merges that needed them into these merges.
    pub(in crate::native::emitter) fn settle_promised_nullness(&mut self, blocks: &mut [Block]) -> Result<(), String> {
        let mut flags = HashMap::<Word, Word>::default();
        for (name, id) in std::mem::take(&mut self.promised_nullness) {
            let mut at = &name;
            let flag = loop {
                match (self.pointer_nullness.get(at), self.forward_geps.get(at).map(|gep| &gep.base.value)) {
                    (Some(&flag), _) => break flag,
                    (None, Some(LlValue::Local(base))) => at = base,
                    _ => return Err(format!("native emitter: pointer nullness is not known for {name}")),
                }
            };
            flags.insert(id, flag);
        }
        if flags.is_empty() {
            return Ok(());
        }
        let phis = blocks.iter_mut().flat_map(|block| &mut block.instructions).filter(|inst| inst.class.opcode == Op::Phi);
        for operand in phis.flat_map(|phi| &mut phi.operands) {
            if let Operand::IdRef(id) = operand {
                *id = flags.get(id).copied().unwrap_or(*id);
            }
        }
        Ok(())
    }

    /// The one pointer that a load from a local slot gives back.
    pub(in crate::native::emitter) fn stored_pointer(&self, load: &str) -> Option<LlValue> {
        match self.local_slot_reaching.load(load) {
            Some(crate::slot_reaching::SlotLoadResult::Unique(stored)) if self.pointer_forward_values.get(load) == Some(stored) => {
                Some(stored.value.clone())
            }
            _ => None,
        }
    }

    /// The null flag of an arm of a merge; None for a pointer that may be null and has no flag (yet).
    pub(in crate::native::emitter) fn known_pointer_nullness(
        &mut self,
        value: &LlValue,
    ) -> Result<Option<Word>, String> {
        match value {
            LlValue::Zero => self.const_bool(true).map(Some),
            LlValue::Local(name) => {
                if let Some(id) = self.pointer_nullness.get(name).copied() {
                    return Ok(Some(id));
                }
                if self.bda_device_pointers && self.bda_inttoptr_sources.contains_key(name) {
                    let id = self.result_id(&pointer_null_name(name), &LlType::Bool)?;
                    self.pointer_nullness.insert(name.clone(), id);
                    return Ok(Some(id));
                }
                if !self.nullable_pointers.contains(name) {
                    return self.const_bool(false).map(Some);
                }
                if !self.values.contains_key(name) && self.pointer_phi_values.contains(name) {
                    let id = self.result_id(&pointer_null_name(name), &LlType::Bool)?;
                    self.pointer_nullness.insert(name.clone(), id);
                    return Ok(Some(id));
                }
                let source = self.forward_geps.get(name).map(|gep| gep.base.value.clone()).or_else(|| self.stored_pointer(name));
                match source {
                    Some(source) => self.known_pointer_nullness(&source),
                    None => Ok(None),
                }
            }
            _ => self.const_bool(false).map(Some),
        }
    }

    pub(in crate::native::emitter) fn pointer_nullness_for_compare(
        &mut self,
        value: &LlValue,
    ) -> Result<Word, String> {
        match value {
            LlValue::Zero => Err("native emitter: degenerate null pointer comparison".to_string()),
            LlValue::Local(name) => self.known_pointer_nullness(value)?.ok_or_else(|| {
                format!("native emitter: pointer nullness is not tracked for {name}")
            }),
            _ => Err("native emitter: pointer nullness comparison requires SSA value".to_string()),
        }
    }

    pub(in crate::native::emitter) fn label_id(&self, label: &str) -> Result<Word, String> {
        self.block_labels
            .get(label)
            .copied()
            .ok_or_else(|| format!("native emitter: unknown block label {label}"))
    }

    pub(in crate::native::emitter) fn pointer_storage_for(
        &self,
        value: &LlValue,
        addrspace: u32,
    ) -> Result<StorageClass, String> {
        match value {
            LlValue::Local(name) => self
                .pointer_storage
                .get(name)
                .copied()
                .ok_or_else(|| format!("native emitter: missing pointer storage for {name}")),
            LlValue::Global(_) if addrspace == 3 => Ok(StorageClass::Workgroup),
            LlValue::Global(_) => Ok(StorageClass::Private),
            LlValue::Gep(gep) => {
                let LlType::Ptr(base_addrspace) = self.resolve_type(&gep.base.ty)? else {
                    return Err(format!(
                        "native emitter: getelementptr base is not a pointer: {:?}",
                        gep.base.ty
                    ));
                };
                self.pointer_storage_for(&gep.base.value, base_addrspace)
            }
            _ => llvm_pointer_storage(addrspace),
        }
    }

    /// A parameter in the `device` or `constant` address space.
    pub(in crate::native::emitter) fn is_buffer_param_root(&self, root: Word) -> bool {
        self.direct_param_values.iter().any(|name| {
            self.values.get(name).is_some_and(|(id, ty)| *id == root && matches!(ty, LlType::Ptr(1 | 2)))
        })
    }

    pub(in crate::native::emitter) fn is_workgroup_global_root(&self, root: Word) -> bool {
        self.global_values
            .values()
            .any(|(id, ty)| *id == root && matches!(ty, LlType::Ptr(3)))
            || self.values.any_named(root, |name, _| {
                self.pointer_storage.get(name) == Some(&StorageClass::Workgroup)
                    && self.pointer_pointees.get(name).is_some_and(|pointee| {
                        matches!(
                            pointee,
                            LlType::Array(_, _) | LlType::Struct(_) | LlType::Vector(_, _)
                        )
                    })
            })
    }

    pub(in crate::native::emitter) fn is_workgroup_indexed_container_root(
        &self,
        root: Word,
    ) -> bool {
        self.is_indexed_container_root(root, Some(StorageClass::Workgroup))
    }

    /// The type, constant or variable with this id.
    pub(in crate::native::emitter) fn global_of(&self, id: Word) -> Option<&Instruction> {
        self.global_sites.borrow_mut().find(&self.module.types_global_values, id)
    }

    pub(in crate::native::emitter) fn is_indexed_container_root(
        &self,
        root: Word,
        storage: Option<StorageClass>,
    ) -> bool {
        let emitted_global_is_indexed_container = self
            .global_of(root)
            .filter(|inst| inst.class.opcode == Op::Variable)
            .and_then(|variable| variable.result_type)
            .and_then(|pointer_type| self.global_of(pointer_type))
            .filter(|inst| inst.class.opcode == Op::TypePointer)
            .and_then(|pointer_type| {
                let matches_storage = storage.is_none_or(|storage| {
                    pointer_type.operands.first() == Some(&Operand::StorageClass(storage))
                });
                match matches_storage.then(|| pointer_type.operands.get(1))?? {
                    Operand::IdRef(pointee) => Some(*pointee),
                    _ => None,
                }
            })
            .and_then(|pointee| self.global_of(pointee))
            .is_some_and(|pointee| {
                matches!(
                    pointee.class.opcode,
                    Op::TypeArray | Op::TypeRuntimeArray | Op::TypeStruct
                )
            });

        emitted_global_is_indexed_container
            || self.global_values.iter().any(|(name, (id, ty))| {
                let matches_storage = match (storage, ty) {
                    (Some(storage), LlType::Ptr(addrspace)) => {
                        llvm_pointer_storage(*addrspace) == Ok(storage)
                    }
                    (Some(_), _) => false,
                    (None, _) => true,
                };
                *id == root
                    && matches_storage
                    && self.pointer_pointees.get(name).is_some_and(|pointee| {
                        matches!(pointee, LlType::Array(_, _) | LlType::Struct(_))
                    })
            })
            || self.values.any_named(root, |name, _| {
                storage.is_none_or(|storage| self.pointer_storage.get(name) == Some(&storage))
                    && self.pointer_pointees.get(name).is_some_and(|pointee| {
                        matches!(pointee, LlType::Array(_, _) | LlType::Struct(_))
                    })
            })
    }
}

//! A threadgroup or private pointer that walks one array: every value it can hold is an element of the same array
//! variable, so it is carried as the element number (a threadgroup pointer cannot be kept in a variable, which the
//! state-machine construction needs, and pointers into different variables cannot be compared).

use super::super::*;
use super::phi_compare::index_predicate;

impl Emitter {
    /// The variable and element type of a name that is a whole array variable.
    fn array_variable(&self, value: &LlValue) -> Option<(Word, LlType)> {
        let (LlValue::Local(name) | LlValue::Global(name)) = value else {
            return None;
        };
        let (mut id, _) = self.values.get(name).or_else(|| self.global_values.get(name))?;
        // the parameter of an inlined function stands for its argument
        if let Some(&(_, argument)) = self.inline_parameter_substitutions.iter().find(|(parameter, _)| *parameter == id) {
            id = argument;
        }
        if !self.variable_bases.contains_key(&id) {
            return None;
        }
        match self.resolve_type(self.pointer_pointees.get(name)?).ok()? {
            LlType::Array(element, _) => Some((id, self.resolve_type(&element).ok()?)),
            _ => None,
        }
    }

    fn array_element_type(&self, variable: Word) -> Option<LlType> {
        if !self.variable_bases.contains_key(&variable) {
            return None;
        }
        self.global_values
            .iter()
            .chain(self.values.iter())
            .filter(|(_, (id, _))| *id == variable)
            .filter_map(|(name, _)| {
                self.array_variable(&LlValue::Local(name.clone())).map(|(_, element)| (name, element))
            })
            .min_by_key(|(name, _)| *name)
            .map(|(_, element)| element)
    }

    /// The address of an element of an array variable that was reached through provenance (a walking pointer).
    pub(in crate::native::emitter) fn element_address(&self, value: &LlValue) -> Option<RawBufferOffset> {
        let LlValue::Local(name) = value else {
            return None;
        };
        let provenance = self.gep_provenance.get(name)?;
        let base = *self.variable_bases.get(&provenance.root)?;
        self.array_element_type(provenance.root)?;
        let zero = RawBufferOffset::root(String::new(), provenance.addrspace);
        let mut raw = self.apply_raw_gep(zero, &provenance.source_ty, &provenance.indices).ok()?;
        raw.const_off = base.wrapping_add(raw.const_off);
        (!raw.unmodelable).then_some(raw)
    }

    /// `gep T, <constant element k of an array variable>, i` is element `k + i` of the variable. Said so, it is
    /// rooted at the variable like every other pointer that walks it.
    pub(in crate::native::emitter) fn array_element_gep(
        &mut self,
        name: &str,
        gep: &LlGep,
        source: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<LlGep>, String> {
        let [index] = gep.indices.as_slice() else {
            return Ok(None);
        };
        if !matches!(gep.base.value, LlValue::Gep(_)) {
            return Ok(None);
        }
        let Some((variable, start)) = self.array_element(&gep.base.value, source) else {
            return Ok(None);
        };
        let Some(start) = const_index_i64(&start) else {
            return Ok(None);
        };
        let Some((global, array)) = self
            .global_values
            .iter()
            .find(|(_, (id, _))| *id == variable)
            .and_then(|(global, _)| Some((global.clone(), self.pointer_pointees.get(global)?.clone())))
        else {
            return Ok(None);
        };
        let wide_ty = LlType::Int(64);
        let element = if let Some(step) = const_index_i64(index) {
            LlValue::SignedInt(start.wrapping_add(step))
        } else {
            let id = self.value_id_in(&index.value, &index.ty, instructions)?;
            let wide = self.type_id(&wide_ty)?;
            let id = if self.resolve_type(&index.ty)? == wide_ty {
                id
            } else {
                let extended = self.fresh();
                instructions.push(Self::inst(Op::SConvert, Some(wide), Some(extended), vec![Operand::IdRef(id)]));
                extended
            };
            let start = self.const_signed_int(64, start)?;
            let number = format!("{name}.air.element");
            let result = self.result_id(&number, &wide_ty)?;
            instructions.push(Self::inst(
                Op::IAdd,
                Some(wide),
                Some(result),
                vec![Operand::IdRef(id), Operand::IdRef(start)],
            ));
            LlValue::Local(number)
        };
        Ok(Some(LlGep {
            inbounds: gep.inbounds,
            source_ty: self.resolve_type(&array)?,
            base: TypedValue { ty: gep.base.ty.clone(), value: LlValue::Global(global) },
            indices: vec![
                TypedValue { ty: wide_ty.clone(), value: LlValue::Int(0) },
                TypedValue { ty: wide_ty, value: element },
            ],
        }))
    }

    /// `gep i32, p, i` where `p` walks a threadgroup `ushort` array is `gep i16, p, 2 * i`: a threadgroup variable is
    /// indexed by its own elements, and the load or store then takes as many of them as it needs.
    pub(in crate::native::emitter) fn wide_step_gep(
        &mut self,
        name: &str,
        gep: &LlGep,
        source: &LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<LlGep>, String> {
        let ([index], LlType::Ptr(3)) = (gep.indices.as_slice(), &gep.base.ty) else {
            return Ok(None);
        };
        if !matches!(source, LlType::Int(_) | LlType::Float | LlType::Vector(..))
            || self.pointer_storage_for(&gep.base.value, 3)? != StorageClass::Workgroup
        {
            return Ok(None);
        }
        // The type a pointer was cast to is not the type of the memory: ask its address first.
        let walked = match &gep.base.value {
            LlValue::Local(base) => self.gep_provenance.get(base),
            _ => None,
        };
        let pointee = match walked {
            Some(walked) => gep_pointee(&walked.source_ty, &walked.indices)?,
            // A byte pointer of a loop answers `pointer_pointee_for_value` with the type it is used as.
            None => match &gep.base.value {
                LlValue::Local(base) if self.pointer_pointees.contains_key(base) => self.pointer_pointees[base].clone(),
                value => match self.pointer_pointee_for_value(value)? {
                    Some(pointee) => pointee,
                    None => return Ok(None),
                },
            },
        };
        let pointee = self.resolve_type(&pointee)?;
        let element = match &pointee {
            LlType::Array(element, _) => self.resolve_type(element)?,
            _ => pointee.clone(),
        };
        if !matches!(element, LlType::Int(8 | 16) | LlType::Half) {
            return Ok(None);
        }
        // `emit_workgroup_scalar_vector_gep` steps from one lane to the next vector, but does not say that a byte is one.
        if element != LlType::Int(8) && matches!(source, LlType::Vector(lane, _) if types_compatible(lane, &pointee)) {
            return Ok(None);
        }
        let (step, unit) = (self.raw_type_size_align(source)?.0, self.raw_type_size_align(&element)?.0);
        if step <= unit || step % unit != 0 {
            return Ok(None);
        }
        let index = self.scale_gep_index(index, (step / unit) as u32, name, instructions)?;
        let first = TypedValue { ty: index.ty.clone(), value: LlValue::Int(0) };
        Ok(Some(LlGep {
            inbounds: gep.inbounds,
            indices: if matches!(pointee, LlType::Array(..)) { vec![first, index] } else { vec![index] },
            source_ty: pointee,
            base: gep.base.clone(),
        }))
    }

    /// What `root` was declared to point at; `source_ty` itself if any name of it says so.
    pub(in crate::native::emitter) fn declared_pointee(&self, root: Word, source_ty: &LlType) -> Option<LlType> {
        let mut declared: Option<(bool, bool, String, LlType)> = None;
        let mut look = |name: &str, local: bool| {
            let Some(Ok(pointee)) = self.pointer_pointees.get(name).map(|ty| self.resolve_type(ty)) else {
                return false;
            };
            let mismatch = !types_compatible(&pointee, source_ty);
            if declared.as_ref().is_none_or(|(bad, was_local, best, _)| {
                (mismatch, local, name) < (*bad, *was_local, best.as_str())
            }) {
                declared = Some((mismatch, local, name.to_owned(), pointee));
            }
            !local && !mismatch
        };
        if !self.global_values.iter().any(|(name, (id, _))| *id == root && look(name, false)) {
            self.values.any_named(root, |name, _| look(name, true));
        }
        declared.map(|(_, _, _, pointee)| pointee)
    }

    /// Whether `root` is declared as an array of `source_ty`: the first index of a walk over that type is then an element
    /// number and part of the path, no step over the whole of what `root` names.
    pub(in crate::native::emitter) fn starts_at_array_element(&self, root: Word, source_ty: &LlType) -> bool {
        match self.declared_pointee(root, source_ty) {
            Some(LlType::Array(element, _)) => {
                self.resolve_type(&element).is_ok_and(|element| types_compatible(&element, source_ty))
            }
            _ => false,
        }
    }

    /// Whether the one index of `provenance` is an element number of an array variable.
    pub(in crate::native::emitter) fn indexes_array_elements(&self, provenance: &GepProvenance) -> bool {
        provenance.indices.len() == 1
            && self
                .array_element_type(provenance.root)
                .is_some_and(|element| types_compatible(&element, &provenance.source_ty))
    }

    /// A pointer that walks an array points at its elements, whatever its first value was declared to point at.
    pub(in crate::native::emitter) fn walked_pointee(&self, meta: &mut PointerMeta, provenance: &GepProvenance) {
        if self.indexes_array_elements(provenance) {
            meta.pointee = Some(provenance.source_ty.clone());
        }
    }

    /// `value` as element number `.1` of the array variable `.0`, whose elements are of type `element`.
    pub(in crate::native::emitter) fn array_element(
        &self,
        value: &LlValue,
        element: &LlType,
    ) -> Option<(Word, TypedValue)> {
        let number = |value: u64| TypedValue { ty: LlType::Int(64), value: LlValue::Int(value) };
        if let Some((variable, have)) = self.array_variable(value) {
            return types_compatible(&have, element).then(|| (variable, number(0)));
        }
        match value {
            LlValue::Local(name) => {
                let provenance = self.gep_provenance.get(name)?;
                let have = self.array_element_type(provenance.root)?;
                if !types_compatible(&have, element) {
                    return None;
                }
                let source = self.resolve_type(&provenance.source_ty).ok()?;
                let index = match provenance.indices.as_slice() {
                    [index] if types_compatible(&source, element) => index.clone(),
                    [first, rest @ ..] if const_index(Some(first)) == Some(0) && rest.len() <= 1 => {
                        match &source {
                            LlType::Array(inner, _)
                                if types_compatible(&self.resolve_type(inner).ok()?, element) =>
                            {
                                rest.first().cloned().unwrap_or_else(|| number(0))
                            }
                            _ => return None,
                        }
                    }
                    _ => return None,
                };
                Some((provenance.root, index))
            }
            LlValue::Gep(gep) => {
                let source = self.resolve_type(&gep.source_ty).ok()?;
                let steps = gep
                    .indices
                    .iter()
                    .map(const_index_i64)
                    .collect::<Option<Vec<_>>>()?;
                if types_compatible(&source, element) && steps.len() == 1 {
                    let (variable, base) = self.array_element(&gep.base.value, element)?;
                    let at = const_index_i64(&base)?.checked_add(steps[0])?;
                    return Some((variable, number(u64::try_from(at).ok()?)));
                }
                let LlType::Array(inner, length) = &source else {
                    return None;
                };
                let (variable, have) = self.array_variable(&gep.base.value)?;
                if !types_compatible(&have, element)
                    || !types_compatible(&self.resolve_type(inner).ok()?, element)
                    || steps.len() > 2
                {
                    return None;
                }
                let at = steps.first()?.checked_mul(i64::from(*length))?
                    .checked_add(steps.get(1).copied().unwrap_or(0))?;
                Some((variable, number(u64::try_from(at).ok()?)))
            }
            _ => None,
        }
    }

    /// The template of a pointer phi whose every value is an element of one array variable, or a whole number of
    /// elements away from such a value.
    pub(in crate::native::emitter) fn array_walk_template(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
    ) -> Result<Option<GepProvenance>, String> {
        let values = incoming.iter().map(|(value, _)| value.clone()).collect::<Vec<_>>();
        let Some((variable, element)) = self.walked_array(&values, &mut HashSet::default()) else {
            return Ok(None);
        };
        let mut seen = crate::fxhash::set_from([name.to_string()]);
        let mut stepped = false;
        if !values
            .iter()
            .all(|value| self.walks_array(value, variable, &element, &mut seen, &mut stepped))
            || !stepped
        {
            return Ok(None);
        }
        let addrspace = if self.is_workgroup_global_root(variable) { 3 } else { 0 };
        Ok(Some(GepProvenance {
            root: variable,
            addrspace,
            source_ty: element,
            // element numbers are 64 bits everywhere else (`array_element`, `array_element_gep`)
            indices: vec![TypedValue { ty: LlType::Int(64), value: LlValue::Int(0) }],
            root_indices: None,
            root_is_indexed_container: true,
        }))
    }

    /// The array variable that one of `values`, or what they are made from, names.
    fn walked_array(&self, values: &[LlValue], seen: &mut HashSet<String>) -> Option<(Word, LlType)> {
        for value in values {
            if let Some(found) = self.array_variable(value) {
                return Some(found);
            }
            let found = match value {
                LlValue::Gep(gep) => self.walked_array(std::slice::from_ref(&gep.base.value), seen),
                LlValue::Local(name) if seen.insert(name.clone()) => {
                    if let Some(provenance) = self.gep_provenance.get(name) {
                        self.array_element_type(provenance.root).map(|element| (provenance.root, element))
                    } else if let Some(gep) = self.forward_geps.get(name) {
                        self.walked_array(std::slice::from_ref(&gep.base.value), seen)
                    } else if let Some((yes, no)) = self.forward_pointer_selects.get(name) {
                        self.walked_array(&[yes.value.clone(), no.value.clone()], seen)
                    } else {
                        let arms = self.tir_phi_incomings.get(name)?;
                        let arms = arms.iter().map(|(value, _)| value.clone()).collect::<Vec<_>>();
                        self.walked_array(&arms, seen)
                    }
                }
                _ => None,
            };
            if found.is_some() {
                return found;
            }
        }
        None
    }

    /// Whether every value `value` can take is an element of `variable`. `stepped` collects whether there is anything here that the typed chains do not already merge.
    fn walks_array(
        &self,
        value: &LlValue,
        variable: Word,
        element: &LlType,
        seen: &mut HashSet<String>,
        stepped: &mut bool,
    ) -> bool {
        if matches!(value, LlValue::Undef) {
            return true;
        }
        if let Some((root, _)) = self.array_element(value, element) {
            // A constant address is not an emitted value, and a pointer that already walks has no typed chain: only
            // the element number can stand for them.
            *stepped |= match value {
                LlValue::Local(name) => self
                    .gep_provenance
                    .get(name)
                    .is_some_and(|provenance| self.indexes_array_elements(provenance)),
                _ => true,
            };
            return root == variable;
        }
        let LlValue::Local(name) = value else {
            return false;
        };
        if !seen.insert(name.clone()) {
            return true;
        }
        if let Some(gep) = self.forward_geps.get(name) {
            let [_] = gep.indices.as_slice() else {
                return false;
            };
            if !self.resolve_type(&gep.source_ty).is_ok_and(|source| types_compatible(&source, element)) {
                return false;
            }
            *stepped = true;
            return self.walks_array(&gep.base.value, variable, element, seen, stepped);
        }
        if let Some((yes, no)) = self.forward_pointer_selects.get(name) {
            return [yes, no]
                .into_iter()
                .all(|arm| self.walks_array(&arm.value, variable, element, seen, stepped));
        }
        self.tir_phi_incomings.get(name).is_some_and(|arms| {
            arms.iter()
                .all(|(value, _)| self.walks_array(value, variable, element, seen, stepped))
        })
    }

    /// Two elements of one array variable compare as their element numbers.
    pub(in crate::native::emitter) fn emit_array_element_icmp(
        &mut self,
        pred: Op,
        name: &str,
        lhs: &LlValue,
        rhs: &LlValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let element = [lhs, rhs].into_iter().find_map(|value| match value {
            LlValue::Local(local) => self
                .gep_provenance
                .get(local)
                .and_then(|provenance| self.array_element_type(provenance.root)),
            _ => None,
        });
        let Some(element) = element else {
            return Ok(false);
        };
        let (Some((left, a)), Some((right, b))) =
            (self.array_element(lhs, &element), self.array_element(rhs, &element))
        else {
            return Ok(false);
        };
        if left != right {
            return Ok(false);
        }
        let wide = self.type_id(&LlType::Int(64))?;
        let mut ids = Vec::new();
        for index in [a, b] {
            ids.push(match const_index_i64(&index) {
                Some(value) => self.const_signed_int(64, value)?,
                None => {
                    let id = self.value_id_in(&index.value, &index.ty, instructions)?;
                    if index.ty == LlType::Int(64) {
                        id
                    } else {
                        let extended = self.fresh();
                        instructions.push(Self::inst(
                            Op::SConvert,
                            Some(wide),
                            Some(extended),
                            vec![Operand::IdRef(id)],
                        ));
                        extended
                    }
                }
            });
        }
        let boolean = self.type_id(&LlType::Bool)?;
        let result = self.result_id(name, &LlType::Bool)?;
        instructions.push(Self::inst(
            index_predicate(pred),
            Some(boolean),
            Some(result),
            ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
        ));
        Ok(true)
    }
}

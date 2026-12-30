use super::*;

impl LlModule {
    pub(in crate::native) fn infer_local_alloca_pointees(&mut self) {
        for f in &self.functions {
            let allocas = self.local_allocas(f);
            if allocas.is_empty() {
                continue;
            }

            let mut roots: HashMap<String, String> = allocas
                .keys()
                .map(|name| (name.clone(), name.clone()))
                .collect();
            let mut alias_roots: HashMap<String, String> = roots.clone();
            let mut geps: HashMap<&str, &LlGep> = HashMap::default();
            let mut dynamic = HashSet::default();
            let mut sources: HashMap<String, HashSet<LlType>> = HashMap::default();
            let mut changed = true;
            while changed {
                changed = false;
                for inst in f.carrier_insts() {
                    if let Some((res, base)) = inst.identity_ptr_bitcast() {
                        if let Some(gep) = geps.get(base).copied() {
                            changed |= geps.insert(res, gep).is_none();
                        }
                        if let Some(root) = roots.get(base).cloned() {
                            if roots.insert(res.to_string(), root).is_none() {
                                changed = true;
                            }
                        }
                        if dynamic.contains(base) && dynamic.insert(res.to_string()) {
                            changed = true;
                        }
                        if let Some(root) = alias_roots.get(base).cloned() {
                            if alias_roots.insert(res.to_string(), root).is_none() {
                                changed = true;
                            }
                        }
                        continue;
                    }

                    let Some(res) = &inst.result else {
                        continue;
                    };
                    if let Some(gep) = &inst.gep() {
                        let LlValue::Local(base) = &gep.base.value else {
                            continue;
                        };
                        let Some(root) = roots.get(base).cloned() else {
                            continue;
                        };
                        geps.insert(res.as_str(), gep.as_ref());
                        if (dynamic.contains(base) || gep.indices.iter().any(|i| typed_value_u64(i).is_none()))
                            && dynamic.insert(res.clone())
                        {
                            changed = true;
                        }
                        sources
                            .entry(root.clone())
                            .or_default()
                            .insert(gep.source_ty.clone());
                        if roots.insert(res.clone(), root).is_none() {
                            changed = true;
                        }
                        continue;
                    }

                    if let Some(incoming) = inst.phi_values() {
                        let mut root: Option<String> = None;
                        for value in incoming {
                            let LlValue::Local(name) = value else {
                                continue;
                            };
                            let Some(candidate) = roots.get(name).cloned() else {
                                continue;
                            };
                            match &root {
                                Some(existing) if existing != &candidate => {
                                    root = None;
                                    break;
                                }
                                None => root = Some(candidate),
                                _ => {}
                            }
                        }
                        if let Some(root) = root {
                            if roots.insert(res.clone(), root).is_none() {
                                changed = true;
                            }
                        }
                        continue;
                    }
                }
            }

            for inst in f.carrier_insts() {
                let (ptr, accessed) = if let Some(load) = inst.load().as_deref() {
                    (&load.ptr, load.result_ty.clone())
                } else if let Some((object, ptr)) = inst.store().as_deref() {
                    (ptr, object.ty.clone())
                } else {
                    continue;
                };
                let LlValue::Local(ptr_name) = &ptr.value else {
                    continue;
                };
                let Some(root) = alias_roots.get(ptr_name) else {
                    continue;
                };
                let Some(declared) = allocas.get(root) else {
                    continue;
                };
                let (declared_resolved, accessed_resolved) = (
                    self.resolve_known_type(declared),
                    self.resolve_known_type(&accessed),
                );
                let widens_padding = match (&declared_resolved, &accessed_resolved) {
                    (LlType::Vector(from_elem, from_lanes), LlType::Vector(to_elem, to_lanes)) => {
                        from_elem == to_elem && to_lanes > from_lanes
                    }
                    _ => false,
                };
                let padded_rows =
                    padded_float3_rows_viewed_wide(&declared_resolved, &accessed_resolved);
                if !widens_padding && !padded_rows {
                    continue;
                }
                sources.entry(root.clone()).or_default().insert(accessed);
            }

            for inst in f.carrier_insts() {
                let Some(call) = inst.call().as_deref() else {
                    continue;
                };
                if call.callee.starts_with("llvm.memcpy.p0.p1.")
                    || call.callee.starts_with("llvm.memcpy.p0.p0.")
                    || call.callee.starts_with("llvm.memcpy.p1.p0.")
                    || call.callee.starts_with("llvm.memset.p0.")
                {
                    let [dst, src, length, volatile] = call.args.as_slice() else { continue };
                    let Some(len) = typed_value_u64(length) else { continue };
                    if len == 0 || !matches!(volatile.value, LlValue::Bool(false)) { continue }
                    let from_device = src.ty == LlType::Ptr(1);
                    for ptr in [dst, src] {
                        let (LlType::Ptr(0), LlValue::Local(name)) = (&ptr.ty, &ptr.value) else { continue };
                        let Some(root) = roots.get(name) else { continue };
                        let ty = &allocas[root];
                        let LlType::Array(elem, _) = self.resolve_known_type(ty) else { continue };
                        let Some((size, align)) = self.native_memcpy_type_size_align(&elem) else { continue };
                        let stride = round_up_u64(size, align);
                        // Byte storage preserves both neighbours of a cut copy or fill.
                        let needs_bytes = match elem.as_ref() {
                            LlType::Array(..) | LlType::Struct(_) | LlType::PackedStruct(_) => {
                                if !from_device { continue }
                                true
                            }
                            LlType::Vector(scalar, lanes) if from_device => self.native_memcpy_type_size_align(scalar)
                                .is_some_and(|(width, _)| width * u64::from(*lanes) != stride),
                            _ => false,
                        };
                        if stride != 0 && (needs_bytes || (from_device && dynamic.contains(name))
                            || !len.is_multiple_of(stride)) && !self.type_contains_pointer(ty)
                        {
                            self.byte_storage_roots.insert((f.name.clone(), root.clone()));
                        }
                    }
                    continue;
                }
                let Some(callee) = self.functions.iter().find(|g| g.name == call.callee) else {
                    continue;
                };
                for (arg, (param_name, _param_ty)) in call.args.iter().zip(callee.params.iter()) {
                    let LlValue::Local(arg_name) = &arg.value else {
                        continue;
                    };
                    let Some(root) = alias_roots.get(arg_name) else {
                        continue;
                    };
                    let Some(declared) = allocas.get(root) else {
                        continue;
                    };
                    let Some(param_pointee) = self
                        .ptr_pointees
                        .get(&(callee.name.clone(), param_name.clone()))
                    else {
                        continue;
                    };
                    let (d, p) = (
                        self.resolve_known_type(declared),
                        self.resolve_known_type(param_pointee),
                    );
                    let widens = matches!(
                        (&d, &p),
                        (LlType::Vector(de, dl), LlType::Vector(pe, pl)) if de == pe && pl > dl
                    ) || padded_float3_rows_viewed_wide(&d, &p);
                    if widens {
                        sources
                            .entry(root.clone())
                            .or_default()
                            .insert(param_pointee.clone());
                    }
                }
            }

            for (name, seen) in sources {
                let Some(original) = allocas.get(&name) else {
                    continue;
                };
                let original_resolved = self.resolve_known_type(original);
                let padded_rows_viewed_wide = seen.iter().any(|ty| {
                    padded_float3_rows_viewed_wide(&original_resolved, &self.resolve_known_type(ty))
                });
                if (padded_rows_viewed_wide
                    || seen
                        .iter()
                        .any(|ty| self.resolve_known_type(ty) == LlType::Int(8)))
                    && !self.type_contains_pointer(original)
                {
                    if let Some((size, _)) = self.native_memcpy_type_size_align(original) {
                        if let Ok(size) = u32::try_from(size) {
                            if size > 1 {
                                self.local_alloca_pointees.insert(
                                    (f.name.clone(), name.clone()),
                                    LlType::Array(Box::new(LlType::Int(8)), size),
                                );
                                continue;
                            }
                        }
                    }
                }
                if seen.contains(original)
                    && !self.is_pure_byte_image(&original_resolved)
                    && !self.type_contains_pointer(original)
                    && seen.iter().any(|ty| {
                        ty != original
                            && self.is_pure_byte_image(ty)
                            && self.is_local_alloca_reinterpret_candidate(original, ty)
                    })
                {
                    if let Some((size, _)) = self.native_memcpy_type_size_align(original) {
                        if let Ok(size) = u32::try_from(size) {
                            if size > 1 {
                                self.local_alloca_pointees.insert(
                                    (f.name.clone(), name.clone()),
                                    LlType::Array(Box::new(LlType::Int(8)), size),
                                );
                                continue;
                            }
                        }
                    }
                }
                let candidates = seen
                    .into_iter()
                    .filter(|ty| ty != original)
                    .filter(|ty| self.is_local_alloca_reinterpret_candidate(original, ty))
                    .collect::<Vec<_>>();
                if let [candidate] = candidates.as_slice() {
                    self.local_alloca_pointees
                        .insert((f.name.clone(), name), candidate.clone());
                } else if candidates.len() > 1 {
                    let byte_view = candidates.iter().filter(|ty| {
                        matches!(self.resolve_known_type(ty),
                                 LlType::Array(elem, _) if *elem == LlType::Int(8))
                    }).min_by_key(|ty| format!("{ty:?}"));
                    if let Some(byte_view) = byte_view {
                        self.local_alloca_pointees
                            .insert((f.name.clone(), name), byte_view.clone());
                    }
                }
            }
        }
    }

    pub(in crate::native) fn local_allocas(&self, f: &LlFunction) -> HashMap<String, LlType> {
        let mut allocas = HashMap::default();
        for inst in f.carrier_insts() {
            let (Some(name), Some(ty)) = (&inst.result, &inst.alloca_ty()) else {
                continue;
            };
            allocas.insert(name.clone(), ty.clone());
        }
        allocas
    }

    pub(in crate::native) fn is_local_alloca_reinterpret_candidate(
        &self,
        original: &LlType,
        candidate: &LlType,
    ) -> bool {
        let original = self.resolve_known_type(original);
        let candidate = self.resolve_known_type(candidate);
        if self.type_contains_pointer(&original) || self.type_contains_pointer(&candidate) {
            return false;
        }
        if matches!(&original, LlType::Struct(fields) | LlType::PackedStruct(fields) if fields.as_slice() == std::slice::from_ref(&candidate)) {
            return false;
        }
        let Some((original_size, _)) = self.native_memcpy_type_size_align(&original) else {
            return false;
        };
        let Some((candidate_size, _)) = self.native_memcpy_type_size_align(&candidate) else {
            return false;
        };
        original_size == candidate_size
    }

    pub(in crate::native) fn is_pure_byte_image(&self, ty: &LlType) -> bool {
        match self.resolve_known_type(ty) {
            LlType::Int(8) => true,
            LlType::Array(elem, len) => len > 0 && self.is_pure_byte_image(&elem),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                !fields.is_empty() && fields.iter().all(|f| self.is_pure_byte_image(f))
            }
            _ => false,
        }
    }

    pub(crate) fn resolve_known_type(&self, ty: &LlType) -> LlType {
        match ty {
            LlType::Int(1) => LlType::Bool,
            LlType::Named(name) => self
                .types
                .get(name)
                .map(|ty| self.resolve_known_type(ty))
                .unwrap_or_else(|| ty.clone()),
            LlType::Vector(elem, 1) => self.resolve_known_type(elem),
            LlType::Vector(elem, lanes) => {
                LlType::Vector(Box::new(self.resolve_known_type(elem)), *lanes)
            }
            LlType::Array(elem, len) => {
                LlType::Array(Box::new(self.resolve_known_type(elem)), *len)
            }
            LlType::Struct(fields) | LlType::PackedStruct(fields) => ty.with_struct_fields(
                fields
                    .iter()
                    .map(|field| self.resolve_known_type(field))
                    .collect(),
            ),
            _ => ty.clone(),
        }
    }
}

fn padded_float3_rows_viewed_wide(original: &LlType, view: &LlType) -> bool {
    let LlType::Vector(view_elem, 4) = view else {
        return false;
    };
    let rows = match original {
        LlType::Array(elem, _) => elem.as_ref(),
        _ => return false,
    };
    matches!(rows, LlType::Vector(row_elem, 3) if row_elem == view_elem)
}

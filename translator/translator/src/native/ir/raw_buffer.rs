use super::*;

fn unpacked(ty: &LlType) -> LlType {
    match ty {
        LlType::Struct(fields) | LlType::PackedStruct(fields) => LlType::Struct(fields.iter().map(unpacked).collect()),
        LlType::Array(elem, len) => LlType::Array(Box::new(unpacked(elem)), *len),
        other => other.clone(),
    }
}

impl LlModule {
    pub(in crate::native) fn entry_param_requires_raw_layout(
        &self,
        entry_name: Option<&str>,
        param_index: u32,
    ) -> bool {
        let Some(entry_name) = entry_name else {
            return false;
        };
        let Some((param_name, LlType::Ptr(1 | 2))) = self
            .functions
            .iter()
            .find(|function| function.name == entry_name)
            .and_then(|function| function.params.get(param_index as usize))
        else {
            return false;
        };
        let key = (entry_name.to_string(), param_name.clone());
        if !self.metadata_pointee_params.contains(&key) {
            return false;
        }
        let Some(pointee) = self.ptr_pointees.get(&key) else {
            return false;
        };
        let resolved = self.resolve_known_type(pointee);
        !matches!(resolved, LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _))
    }

    /// Typed lowering lays a type out naturally. That touches the wrong bytes only if a member
    /// offset or an array stride differs; the tail of a `lone` record does not matter.
    fn packed_differs(&self, ty: &LlType, lone: bool) -> bool {
        let ty = self.resolve_known_type(ty);
        if !parse::type_has_packed_struct(&ty) {
            return false;
        }
        match &ty {
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let layout = |fields: &[LlType], packed| {
                    crate::layout::struct_layout_in(
                        fields, packed, &self.types, self.air_data_layout.as_ref(), 0,
                    )
                };
                // a packed member is aligned to 1, its natural form is not
                let unpacked: Vec<_> = fields.iter().map(unpacked).collect();
                let (Some(true_layout), Some(natural)) =
                    (layout(fields, matches!(ty, LlType::PackedStruct(_))), layout(&unpacked, false))
                else {
                    return true;
                };
                true_layout.0 != natural.0
                    || (!lone && true_layout.1 != natural.1)
                    || fields.iter().any(|field| self.packed_differs(field, false))
            }
            LlType::Array(elem, _) | LlType::Vector(elem, _) => self.packed_differs(elem, false),
            _ => false,
        }
    }

    /// Whether the buffer's `air.struct_type_info` gives the same member offsets as `ty`. The
    /// buffer block is then declared with those offsets and typed accesses are right.
    fn metadata_describes(&self, meta: &AirType, ty: &LlType) -> bool {
        let ty = self.resolve_known_type(ty);
        if !parse::type_has_packed_struct(&ty) {
            return true;
        }
        match (meta, &ty) {
            (AirType::Struct(members), LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
                let Some((offsets, _, _)) = crate::layout::struct_layout_in(
                    fields,
                    matches!(ty, LlType::PackedStruct(_)),
                    &self.types,
                    self.air_data_layout.as_ref(),
                    0,
                ) else {
                    return false;
                };
                members.iter().all(|member| {
                    offsets
                        .iter()
                        .position(|offset| *offset == u64::from(member.offset))
                        .is_some_and(|i| self.metadata_describes(&member.ty, &fields[i]))
                }) && offsets.iter().zip(fields).all(|(offset, field)| {
                    // the metadata leaves out padding
                    members.iter().any(|member| u64::from(member.offset) == *offset)
                        || matches!(field, LlType::Array(elem, _) if **elem == LlType::Int(8))
                })
            }
            (AirType::Array { elem: meta, .. }, LlType::Array(elem, _)) => {
                self.metadata_describes(meta, elem)
            }
            _ => false,
        }
    }

    /// `metadata_describes` for an entry parameter, or for every caller's parameter behind it.
    fn packed_param_is_declared(
        &self,
        func: &str,
        param: &str,
        ty: &LlType,
        kern: Option<&meta::KernMeta>,
        entry_name: Option<&str>,
        depth: usize,
    ) -> bool {
        if Some(func) == entry_name {
            return self
                .functions
                .iter()
                .find(|f| f.name == func)
                .and_then(|f| f.params.iter().position(|(name, _)| name == param))
                .and_then(|index| kern?.layout_of(index as u32))
                .is_some_and(|meta| self.metadata_describes(meta, ty));
        }
        let mut callers = self
            .raw_param_call_edges()
            .into_iter()
            .filter(|edge| edge.callee_func == func && edge.callee_param == param)
            .peekable();
        depth < 8
            && callers.peek().is_some()
            && callers.all(|edge| {
                self.packed_param_is_declared(
                    &edge.caller_func, &edge.caller_param, ty, kern, entry_name, depth + 1,
                )
            })
    }

    pub(super) fn infer_byte_storage_roots(
        &mut self,
        kern: Option<&meta::KernMeta>,
        entry_name: Option<&str>,
    ) {
        #[derive(Clone, PartialEq, Eq, Hash)]
        enum Why {
            OddWidth,
            Packed(LlType),
            PackedCopy,
        }
        let record_views = self.record_views_of_scalar_buffers(kern, entry_name);
        self.raw_buffer_params.extend(record_views);
        for global in &self.globals {
            if global.addrspace != 3 {
                continue;
            }
            let packed = self.packed_differs(&global.ty, false);
            if packed
                || (types_contain_i1(&self.types, &global.ty)
                    && !types_contain_pointer(&self.types, &global.ty))
            {
                let key = (String::new(), global.name.clone());
                if packed {
                    self.packed_roots.insert(key.clone());
                }
                self.byte_storage_roots.insert(key);
            }
        }
        for f in &self.functions {
            // Function member indices don't depend on offsets. Only scalar i1/iN accesses
            // need byte storage there when all accesses are typed.
            let mut pending: Vec<(String, bool, Why)> = Vec::new();
            let mut copies = Vec::new();
            for inst in f.carrier_insts() {
                if let Some(call) = inst.call().as_deref() {
                    if ["llvm.memcpy.", "llvm.memmove.", "llvm.memset."]
                        .iter()
                        .any(|prefix| call.callee.starts_with(prefix))
                        && call.args.len() >= 2
                    {
                        copies.push(call);
                    }
                    continue;
                }
                let (ty, ptr, lone) = if let Some(load) = inst.load().as_deref() {
                    (&load.result_ty, &load.ptr.value, true)
                } else if let Some((value, ptr)) = inst.store().as_deref() {
                    (&value.ty, &ptr.value, true)
                } else if let Some(gep) = inst.gep().as_deref() {
                    (&gep.source_ty, &gep.base.value, starts_at_zero(gep))
                } else {
                    continue;
                };
                let scalar = inst.gep().is_none()
                    && matches!(ty, LlType::Bool | LlType::Int(1 | 24 | 40 | 48 | 56));
                let Some((name, constant_gep)) = self.pointer_base(ptr) else {
                    continue;
                };
                if scalar || types_contain_i1(&self.types, ty) {
                    pending.push((name.to_string(), scalar, Why::OddWidth));
                }
                if let Some(packed) =
                    constant_gep.or_else(|| self.packed_differs(ty, lone).then_some(ty))
                {
                    pending.push((name.to_string(), false, Why::Packed(packed.clone())));
                }
            }
            if pending.is_empty() && copies.is_empty() {
                continue;
            }
            let defs: HashMap<_, _> = f
                .carrier_insts()
                .filter_map(|inst| Some((inst.result.as_deref()?, inst)))
                .collect();
            // A copy or fill of a packed record has no type of its own, and only byte-addressed
            // pointers on both sides can start at an odd offset.
            for call in copies {
                let count = if call.callee.starts_with("llvm.memset.") { 1 } else { 2 };
                let sides: Vec<_> = call.args[..count]
                    .iter()
                    .filter_map(|arg| self.pointer_base(&arg.value))
                    .collect();
                let mut packed = sides.iter().any(|(_, gep)| gep.is_some());
                let mut names: Vec<_> = sides.iter().map(|(name, _)| *name).collect();
                let mut visited = HashSet::default();
                while let Some(name) = names.pop() {
                    if !visited.insert(name) {
                        continue;
                    }
                    let Some(inst) = defs.get(name) else {
                        packed |= self
                            .globals
                            .iter()
                            .any(|g| g.name == name && self.packed_differs(&g.ty, false));
                        continue;
                    };
                    if let Some(gep) = inst.gep().as_deref() {
                        packed |= self.packed_differs(&gep.source_ty, starts_at_zero(gep));
                        if let Some((base, constant_gep)) = self.pointer_base(&gep.base.value) {
                            packed |= constant_gep.is_some();
                            names.push(base);
                        }
                    } else if let Some(alloca_ty) = inst.alloca_ty() {
                        packed |= self.packed_differs(alloca_ty, false);
                    } else if matches!(
                        inst.opcode.as_str(),
                        "bitcast" | "addrspacecast" | "freeze" | "phi" | "select"
                    ) {
                        inst.visit_uses(|source| {
                            if let Some((source, _)) = defs.get_key_value(source) {
                                names.push(*source);
                            }
                        });
                    }
                }
                if packed {
                    pending.extend(
                        sides.iter().map(|(name, _)| (name.to_string(), true, Why::PackedCopy)),
                    );
                }
            }
            let mut seen = HashSet::default();
            while let Some((name, allow_alloca, why)) = pending.pop() {
                if !seen.insert((name.clone(), allow_alloca, why.clone())) {
                    continue;
                }
                if name.starts_with('@') {
                    if !self
                        .globals
                        .iter()
                        .any(|g| g.name == name && types_contain_pointer(&self.types, &g.ty))
                    {
                        let key = (String::new(), name);
                        if why != Why::OddWidth {
                            self.packed_roots.insert(key.clone());
                        }
                        self.byte_storage_roots.insert(key);
                    }
                } else if let Some(inst) = defs.get(name.as_str()) {
                    if let Some(gep) = inst.gep().as_deref() {
                        if let Some((base, _)) = self.pointer_base(&gep.base.value) {
                            pending.push((base.to_string(), allow_alloca, why));
                        }
                    } else if let Some(alloca_ty) = inst.alloca_ty() {
                        if allow_alloca && !types_contain_pointer(&self.types, alloca_ty) {
                            let key = (f.name.clone(), name);
                            if why != Why::OddWidth {
                                self.packed_roots.insert(key.clone());
                            }
                            self.byte_storage_roots.insert(key);
                        }
                    } else if matches!(
                        inst.opcode.as_str(),
                        "bitcast" | "addrspacecast" | "freeze" | "phi" | "select"
                    ) {
                        inst.visit_uses(|source| {
                            pending.push((source.to_string(), allow_alloca, why.clone()))
                        });
                    }
                } else if let Some((_, LlType::Ptr(space @ 1..=3))) =
                    f.params.iter().find(|(param, _)| *param == name)
                {
                    if let Why::Packed(ty) = &why {
                        if *space != 3
                            && self.packed_param_is_declared(&f.name, &name, ty, kern, entry_name, 0)
                        {
                            continue;
                        }
                    }
                    let key = (f.name.clone(), name);
                    self.raw_buffer_params.insert(key.clone());
                    self.byte_addressed_raw_params.insert(key.clone());
                    if why != Why::OddWidth {
                        self.packed_roots.insert(key.clone());
                        // Buffers have word storage with byte offsets; threadgroup memory
                        // needs byte elements.
                        if *space != 3 {
                            continue;
                        }
                    }
                    self.byte_storage_roots.insert(key);
                }
            }
        }
    }

    /// Entry buffers declared to hold numbers but indexed as `[N x record]` down to a member, or as rows of vectors or
    /// tables. A typed access chain drops or misreads an index there, so they are read as words.
    fn record_views_of_scalar_buffers(
        &self,
        kern: Option<&meta::KernMeta>,
        entry_name: Option<&str>,
    ) -> Vec<(String, String)> {
        let (Some(kern), Some(f)) = (
            kern,
            self.functions.iter().find(|f| Some(f.name.as_str()) == entry_name),
        ) else {
            return Vec::new();
        };
        f.carrier_insts()
            .filter_map(|inst| {
                let gep = inst.gep();
                let gep = gep.as_deref()?;
                let LlValue::Local(base) = &gep.base.value else {
                    return None;
                };
                let index = f.params.iter().position(|(name, ty)| {
                    name == base && matches!(ty, LlType::Ptr(1 | 2))
                })?;
                let declared = meta::primitive_air_type_from_name(
                    kern.buffer_type_name(index as u32)?,
                );
                let LlType::Array(elem, _) = self.resolve_known_type(&gep.source_ty) else {
                    return None;
                };
                let whole_paths = gep.indices.len() > 2 && starts_at_zero(gep);
                match declared? {
                    AirType::Scalar(_) => whole_paths
                        && match &*elem {
                            LlType::Struct(fields) => fields.len() > 1,
                            // `uint (*d)[3][4]`: the size tells it from a reference to one table
                            LlType::Array(..) => {
                                let mut leaf = &*elem;
                                while let LlType::Array(inner, _) = leaf {
                                    leaf = inner;
                                }
                                self.native_memcpy_type_size_align(leaf).map(|(size, _)| size)
                                    == kern.buffer_type_size(index as u32).map(u64::from)
                            }
                            _ => false,
                        },
                    // `uint2 (*d)[4]`: the column number of `d[row][column]` would pick a lane of the vector
                    AirType::Vec { .. } => {
                        matches!(&*elem, LlType::Vector(..)) && gep.indices.len() == 2 && !starts_at_zero(gep)
                    }
                    _ => false,
                }
                .then(|| (f.name.clone(), base.clone()))
            })
            .collect()
    }

    /// The name a pointer is based on, and the type of a constant-expression GEP on the way whose
    /// packed layout differs from the natural one.
    fn pointer_base<'a>(&self, mut value: &'a LlValue) -> Option<(&'a str, Option<&'a LlType>)> {
        let mut packed = None;
        while let LlValue::Gep(gep) = value {
            if self.packed_differs(&gep.source_ty, starts_at_zero(gep)) {
                packed = Some(&gep.source_ty);
            }
            value = &gep.base.value;
        }
        match value {
            LlValue::Local(name) | LlValue::Global(name) => Some((name, packed)),
            _ => None,
        }
    }

    /// Whether a load or store of `ty` at `indices` of `source` runs past the array or vector it starts in, into the
    /// next struct member. The indices that a path leaves out are zero.
    fn access_leaves_member(&self, source: &LlType, indices: &[TypedValue], ty: &LlType) -> bool {
        let size = |ty: &LlType| self.native_memcpy_type_size_align(ty).map(|(size, align)| round_up_u64(size, align));
        let width = match self.resolve_known_type(ty) {
            LlType::Vector(lane, 3) => size(&lane).map(|lane| 3 * lane),
            ty => size(&ty),
        };
        let mut current = self.resolve_known_type(source);
        let mut in_struct = false;
        let mut left = None;
        let mut indices = indices.iter().skip(1);
        loop {
            let index = indices.next();
            let at = index.map_or(Some(0), typed_value_u64);
            current = match &current {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    (in_struct, left) = (fields.len() > 1, None);
                    let Some(field) = at.and_then(|at| fields.get(at as usize)) else { return false };
                    self.resolve_known_type(field)
                }
                LlType::Array(elem, len) | LlType::Vector(elem, len) => {
                    // a vector of three has the room of four
                    let len = if matches!(current, LlType::Vector(_, 3)) { 4 } else { u64::from(*len) };
                    let Some(stride) = size(elem) else { return false };
                    left = in_struct.then(|| stride * len.saturating_sub(at.unwrap_or(0)));
                    in_struct = false;
                    self.resolve_known_type(elem)
                }
                _ => return index.is_none() && left.zip(width).is_some_and(|(left, width)| left < width),
            };
        }
    }

    pub(in crate::native) fn infer_raw_buffer_params(&mut self) {
        for f in &self.functions {
            let pointer_params: HashSet<String> = f
                .params
                .iter()
                .filter_map(|(name, ty)| match ty {
                    LlType::Ptr(1..=3) => Some(name.clone()),
                    _ => None,
                })
                .collect();
            if pointer_params.is_empty() {
                continue;
            }

            let mut roots: HashMap<String, String> = pointer_params
                .iter()
                .map(|name| (name.clone(), name.clone()))
                .collect();
            let mut local_aggregate_aliases = self
                .local_allocas(f)
                .into_iter()
                .filter_map(|(name, ty)| {
                    matches!(
                        self.resolve_known_type(&ty),
                        LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _)
                    )
                    .then_some(name)
                })
                .collect::<HashSet<_>>();
            let mut direct_root_aliases = pointer_params.clone();
            let mut sources: HashMap<String, HashSet<LlType>> = HashMap::default();
            let mut byte_gep_aliases: HashMap<String, String> = HashMap::default();
            let mut selected_roots: HashMap<String, HashSet<String>> = HashMap::default();
            let mut byte_gep_selected_aliases: HashMap<String, HashSet<String>> =
                HashMap::default();
            let mut byte_reinterpret_roots: HashSet<String> = HashSet::default();
            let mut memcpy_source_roots: HashMap<String, HashSet<u64>> = HashMap::default();
            let mut opaque_local_memcpy_sources: HashSet<String> = HashSet::default();
            let mut memcpy_struct_copy_pairs: Vec<(String, String)> = Vec::new();
            let mut vector_load_roots: HashMap<String, HashSet<LlType>> = HashMap::default();
            let mut acceleration_structure_shadow_roots: HashSet<String> = HashSet::default();
            let mut changed = true;
            while changed {
                changed = false;
                for inst in f.carrier_insts() {
                    if let Some((res, base)) = inst.identity_ptr_bitcast() {
                        if local_aggregate_aliases.contains(base)
                            && local_aggregate_aliases.insert(res.to_string())
                        {
                            changed = true;
                        }
                        if let Some(root) = byte_gep_aliases.get(base).cloned() {
                            if byte_gep_aliases.insert(res.to_string(), root).is_none() {
                                changed = true;
                            }
                        }
                        if let Some(roots) = byte_gep_selected_aliases.get(base).cloned() {
                            if byte_gep_selected_aliases.get(res) != Some(&roots) {
                                byte_gep_selected_aliases.insert(res.to_string(), roots);
                                changed = true;
                            }
                        }
                        if let Some(root) = roots.get(base).cloned() {
                            let direct = direct_root_aliases.contains(base);
                            if direct && direct_root_aliases.insert(res.to_string()) {
                                changed = true;
                            }
                            if roots.insert(res.to_string(), root).is_none() {
                                changed = true;
                            }
                        }
                        if let Some(arm_roots) = selected_roots.get(base).cloned() {
                            if selected_roots.get(res) != Some(&arm_roots) {
                                selected_roots.insert(res.to_string(), arm_roots);
                                changed = true;
                            }
                        }
                        continue;
                    }

                    if let Some(call) = inst.alias_call() {
                        if matches!(
                            call.callee.as_str(),
                            "air.get_instance_count_instance_acceleration_structure"
                                | "air.get_primitive_acceleration_structure_instance_acceleration_structure"
                        ) {
                            if let Some(LlValue::Local(arg_name)) =
                                call.args.first().map(|arg| &arg.value)
                            {
                                if let Some(root) = roots.get(arg_name) {
                                    acceleration_structure_shadow_roots.insert(root.clone());
                                }
                            }
                        }
                        // A device buffer that a copy or clear leaves part of a word of, or fills with another
                        // byte than zero, is only right when it is addressed by byte.
                        if let ("llvm.memcpy." | "llvm.memset.", [dst, second, length, _]) =
                            (&call.callee[..call.callee.len().min(12)], call.args.as_slice())
                        {
                            let fill = call.callee.starts_with("llvm.memset.") && !matches!(second.value, LlValue::Int(0) | LlValue::SignedInt(0) | LlValue::Hex(0));
                            // A copy with a local side has its own byte paths, which need that side's types.
                            let buffers = !call.callee.starts_with("llvm.memcpy.") || (dst.ty == LlType::Ptr(1) && second.ty == LlType::Ptr(1));
                            if buffers && typed_value_u64(length).is_some_and(|len| fill || len % 4 != 0) {
                                for arg in [dst, second] {
                                    let (LlType::Ptr(1), LlValue::Local(name)) = (&arg.ty, &arg.value) else {
                                        continue;
                                    };
                                    byte_reinterpret_roots.extend(roots.get(name).cloned());
                                }
                            }
                        }
                        // Second attempt for a refused copy into a buffer: address its buffers by byte.
                        if crate::wider_memory_on() && call.callee.starts_with("llvm.memcpy.p1.") {
                            for arg in call.args.iter().take(2) {
                                let Some((name, _)) = self.pointer_base(&arg.value) else { continue };
                                byte_reinterpret_roots.extend(roots.get(name).cloned());
                            }
                        }
                        let device_move = call.callee.starts_with("llvm.memmove.p1.p1.");
                        if (device_move || call.callee.starts_with("llvm.memcpy."))
                            && call.args.len() == 4
                            && matches!(call.args[3].value, LlValue::Bool(false))
                        {
                            let Some(len) = typed_value_u64(&call.args[2]) else {
                                continue;
                            };
                            if len == 0 {
                                continue;
                            }
                            // A scalar GEP describes the address, not the extent of the copy.
                            let [dst, src, ..] = call.args.as_slice() else { continue };
                            for (device, local) in [(dst, src), (src, dst)] {
                                if !matches!(device.ty, LlType::Ptr(1 | 2)) || (!device_move && !matches!(local.ty, LlType::Ptr(0 | 3))) {
                                    continue;
                                }
                                let Some((name, _)) = self.pointer_base(&device.value) else { continue };
                                let Some(root) = roots.get(name) else { continue };
                                // A constant buffer is taken by byte only when it is one already: a `uchar` buffer.
                                if device.ty == LlType::Ptr(2)
                                    && self.ptr_pointees.get(&(f.name.clone(), root.clone())) != Some(&LlType::Int(8))
                                {
                                    continue;
                                }
                                let aggregate = local.ty == LlType::Ptr(3)
                                    || self.pointer_base(&local.value).is_some_and(|(n, _)| local_aggregate_aliases.contains(n));
                                if device_move || aggregate
                                    && self.ptr_pointees.get(&(f.name.clone(), root.clone()))
                                        .is_none_or(|ty| !self.is_struct_or_array_buffer_source(ty))
                                {
                                    byte_reinterpret_roots.insert(root.clone());
                                }
                            }
                            if device_move { continue }
                            let LlValue::Local(src) = &call.args[1].value else {
                                continue;
                            };
                            let LlValue::Local(dst) = &call.args[0].value else {
                                continue;
                            };
                            let Some(src_root) = roots.get(src).cloned() else {
                                continue;
                            };
                            if let Some(dst_root) = roots.get(dst) {
                                if self.root_has_struct_pointee(&f.name, dst_root) {
                                    memcpy_source_roots
                                        .entry(src_root.clone())
                                        .or_default()
                                        .insert(len);
                                    memcpy_struct_copy_pairs
                                        .push((dst_root.clone(), src_root.clone()));
                                }
                            } else if local_aggregate_aliases.contains(dst) {
                                opaque_local_memcpy_sources.insert(src_root);
                            }
                        }
                    }

                    if let Some((object, ptr)) = inst.store().as_deref() {
                        if let LlValue::Local(base) = &ptr.value {
                            if self.type_contains_pointer(&object.ty) {
                                if let Some(root) = roots.get(base).cloned() {
                                    sources.entry(root).or_default().insert(object.ty.clone());
                                }
                            }
                            if self.resolve_known_type(&object.ty) != LlType::Int(8) {
                                if let Some(root) = byte_gep_aliases.get(base).cloned() {
                                    byte_reinterpret_roots.insert(root);
                                }
                                if let Some(roots) = byte_gep_selected_aliases.get(base).cloned() {
                                    byte_reinterpret_roots.extend(roots);
                                }
                            }
                        }
                    }

                    let Some(res) = &inst.result else {
                        continue;
                    };
                    if let Some(load) = &inst.load() {
                        let LlValue::Local(base) = &load.ptr.value else {
                            continue;
                        };
                        if let Some(root) = byte_gep_aliases.get(base).cloned() {
                            if self.resolve_known_type(&load.result_ty) != LlType::Int(8) {
                                byte_reinterpret_roots.insert(root);
                            }
                        }
                        if let Some(roots) = byte_gep_selected_aliases.get(base).cloned() {
                            if self.resolve_known_type(&load.result_ty) != LlType::Int(8) {
                                byte_reinterpret_roots.extend(roots);
                            }
                        }
                        if let Some(root) = roots.get(base).cloned() {
                            if let LlType::Vector(elem, lanes) =
                                self.resolve_known_type(&load.result_ty)
                            {
                                if lanes > 1 {
                                    vector_load_roots.entry(root).or_default().insert(*elem);
                                }
                            }
                        }
                        if !direct_root_aliases.contains(base) {
                            continue;
                        }
                        let Some(root) = roots.get(base).cloned() else {
                            continue;
                        };
                        sources
                            .entry(root)
                            .or_default()
                            .insert(load.result_ty.clone());
                        continue;
                    }
                    if let Some(gep) = &inst.gep() {
                        let LlValue::Local(base) = &gep.base.value else {
                            continue;
                        };
                        if local_aggregate_aliases.contains(base)
                            && local_aggregate_aliases.insert(res.clone())
                        {
                            changed = true;
                        }
                        if let Some(arm_roots) = selected_roots.get(base).cloned() {
                            if self.resolve_known_type(&gep.source_ty) == LlType::Int(8) {
                                for root in &arm_roots {
                                    sources
                                        .entry(root.clone())
                                        .or_default()
                                        .insert(gep.source_ty.clone());
                                }
                                if byte_gep_selected_aliases.get(res) != Some(&arm_roots) {
                                    byte_gep_selected_aliases.insert(res.clone(), arm_roots);
                                    changed = true;
                                }
                            }
                            continue;
                        }
                        let Some(root) = roots.get(base).cloned() else {
                            continue;
                        };
                        sources
                            .entry(root.clone())
                            .or_default()
                            .insert(gep.source_ty.clone());
                        if self.resolve_known_type(&gep.source_ty) == LlType::Int(8)
                            && byte_gep_aliases.insert(res.clone(), root.clone()).is_none()
                        {
                            changed = true;
                        }
                        if roots.insert(res.clone(), root).is_none() {
                            changed = true;
                        }
                        continue;
                    }
                    if let Some(mut incoming) = inst.phi_values() {
                        let mut root: Option<String> = None;
                        for value in incoming.clone() {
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
                            let res_name = res.clone();
                            if roots.insert(res_name.clone(), root.clone()).is_none() {
                                changed = true;
                            }
                            let all_byte_gep_aliases = incoming.all(|value| match value {
                                LlValue::Local(name) => byte_gep_aliases
                                    .get(name)
                                    .is_some_and(|candidate| candidate == &root),
                                _ => false,
                            });
                            if all_byte_gep_aliases
                                && byte_gep_aliases.get(&res_name) != Some(&root)
                            {
                                byte_gep_aliases.insert(res_name, root);
                                changed = true;
                            }
                        }
                        continue;
                    }
                    if let Some((true_value, false_value)) = inst.select_arms().as_deref() {
                        if !matches!(true_value.ty, LlType::Ptr(_))
                            || !matches!(false_value.ty, LlType::Ptr(_))
                        {
                            continue;
                        }
                        let (LlValue::Local(true_name), LlValue::Local(false_name)) =
                            (&true_value.value, &false_value.value)
                        else {
                            continue;
                        };
                        let mut arm_roots = HashSet::default();
                        if let Some(root) = roots.get(true_name) {
                            arm_roots.insert(root.clone());
                        }
                        if let Some(root) = roots.get(false_name) {
                            arm_roots.insert(root.clone());
                        }
                        if let Some(roots) = selected_roots.get(true_name) {
                            arm_roots.extend(roots.iter().cloned());
                        }
                        if let Some(roots) = selected_roots.get(false_name) {
                            arm_roots.extend(roots.iter().cloned());
                        }
                        if !arm_roots.is_empty() && selected_roots.get(res) != Some(&arm_roots) {
                            selected_roots.insert(res.clone(), arm_roots);
                            changed = true;
                        }
                    }
                }
            }

            // One access that starts in an array or vector member and ends in the next member has no typed path.
            let defs: HashMap<_, _> = f.carrier_insts().filter_map(|inst| Some((inst.result.as_deref()?, inst))).collect();
            for inst in f.carrier_insts() {
                let (ty, ptr) = if let Some(load) = inst.load().as_deref() {
                    (load.result_ty.clone(), load.ptr.value.clone())
                } else if let Some((value, ptr)) = inst.store().as_deref() {
                    (value.ty.clone(), ptr.value.clone())
                } else {
                    continue;
                };
                let LlValue::Local(mut name) = ptr else { continue };
                while let Some((_, base)) = defs.get(name.as_str()).and_then(|def| def.identity_ptr_bitcast()) {
                    name = base.to_string();
                }
                let Some(root) = roots.get(&name) else { continue };
                let leaves = match defs.get(name.as_str()) {
                    Some(def) => def.gep().as_deref().is_some_and(|gep| {
                        matches!(gep.base.ty, LlType::Ptr(1 | 2)) && self.access_leaves_member(&gep.source_ty, &gep.indices, &ty)
                    }),
                    None => self.ptr_pointees.get(&(f.name.clone(), name.clone()))
                        .is_some_and(|pointee| self.access_leaves_member(pointee, &[], &ty)),
                };
                if leaves {
                    byte_reinterpret_roots.insert(root.clone());
                }
            }

            // A GEP step sets the stride, not the width of a store through either end of it. A subword store updates its
            // word as one through a byte step does.
            let mut steps = HashMap::default();
            for inst in f.carrier_insts() {
                let (Some(result), Some(gep)) = (&inst.result, inst.gep().as_deref()) else { continue };
                let LlValue::Local(base) = &gep.base.value else { continue };
                if gep.base.ty != LlType::Ptr(1) || gep.indices.len() != 1 || !roots.contains_key(base) {
                    continue;
                }
                let Some((size, align)) = self.native_memcpy_type_size_align(&gep.source_ty) else { continue };
                let stride = round_up_u64(size, align);
                for name in [base, result] {
                    let step = steps.entry(name.as_str()).or_insert(0);
                    *step = stride.max(*step);
                }
            }
            if crate::wider_memory_on() {
                // `(*(device array<uint, 1> *)bytes)[i]`: rows of other elements than those of the declared record. The typed
                // path would step from record to record.
                for inst in f.carrier_insts() {
                    let (Some(_), Some(gep)) = (&inst.result, inst.gep().as_deref()) else { continue };
                    let (LlValue::Local(base), LlType::Array(elem, _)) = (&gep.base.value, self.resolve_known_type(&gep.source_ty)) else { continue };
                    let Some(root) = roots.get(base) else { continue };
                    let declared = self.ptr_pointees.get(&(f.name.clone(), root.clone()));
                    if matches!(gep.base.ty, LlType::Ptr(1 | 2)) && declared.is_some_and(|record| !self.starts_with_row_of(record, &elem)) {
                        byte_reinterpret_roots.insert(root.clone());
                    }
                }
                for inst in f.carrier_insts() {
                    let Some((value, ptr)) = inst.store().as_deref() else { continue };
                    let LlValue::Local(mut name) = ptr.value.clone() else { continue };
                    while let Some((_, base)) = defs.get(name.as_str()).and_then(|def| def.identity_ptr_bitcast()) {
                        name = base.to_string();
                    }
                    let Some(root) = roots.get(&name) else { continue };
                    // `*(device uchar *)b = x` beside `b->m`: the store is of another width than the member at its place.
                    let place = match defs.get(name.as_str()).and_then(|def| def.gep().as_deref()) {
                        Some(gep) => gep.indices.get(1..).and_then(|path| self.member_type(&gep.source_ty, path)),
                        None => self.ptr_pointees.get(&(f.name.clone(), name.clone())).cloned(),
                    };
                    if place.is_some_and(|place| self.is_struct_or_array_buffer_source(&place)) {
                        byte_reinterpret_roots.insert(root.clone());
                        continue;
                    }
                    let Some(&stride) = steps.get(name.as_str()) else { continue };
                    if matches!(value.ty, LlType::Int(_) | LlType::Float | LlType::Half | LlType::BFloat | LlType::Vector(..))
                        && self.native_memcpy_type_size_align(&value.ty).is_some_and(|(width, _)| width != stride)
                    {
                        byte_reinterpret_roots.insert(root.clone());
                    }
                }
            }
            for param in byte_reinterpret_roots {
                self.raw_buffer_params.insert((f.name.clone(), param));
            }
            for param in acceleration_structure_shadow_roots {
                self.raw_buffer_params.insert((f.name.clone(), param));
            }
            for param in opaque_local_memcpy_sources {
                let key = (f.name.clone(), param.clone());
                if !self.ptr_pointees.contains_key(&key)
                    && sources
                        .get(&param)
                        .is_none_or(|seen| seen.iter().all(|ty| self.is_zero_wrapper_type(ty)))
                {
                    self.raw_buffer_params.insert((f.name.clone(), param));
                }
            }
            let mut memcpy_raw_sources = HashSet::default();
            for (param, lengths) in &memcpy_source_roots {
                if self.memcpy_source_implies_raw_bytes(sources.get(param), lengths) {
                    memcpy_raw_sources.insert(param.clone());
                    self.raw_buffer_params
                        .insert((f.name.clone(), param.clone()));
                }
            }
            for (dst, src) in memcpy_struct_copy_pairs {
                if memcpy_raw_sources.contains(&src)
                    || self.raw_buffer_params.contains(&(f.name.clone(), src))
                {
                    self.raw_buffer_params.insert((f.name.clone(), dst));
                }
            }
            for (param, elems) in &vector_load_roots {
                if sources.get(param).is_some_and(|seen| {
                    elems.iter().any(|elem| {
                        seen.iter()
                            .any(|source| self.buffer_source_matches_vector_load_elem(source, elem))
                    })
                }) {
                    self.raw_buffer_params
                        .insert((f.name.clone(), param.clone()));
                }
            }
            let number_steps: Vec<(String, LlType)> = f
                .carrier_insts()
                .filter_map(|inst| {
                    let gep = inst.gep();
                    let gep = gep.as_deref()?;
                    let ([step], LlValue::Local(base)) = (gep.indices.as_slice(), &gep.base.value) else { return None };
                    let ty = self.resolve_known_type(&gep.source_ty);
                    (step.value != LlValue::Int(0)
                        && matches!(ty, LlType::Int(8 | 16 | 32 | 64) | LlType::Half | LlType::Float))
                    .then(|| Some((roots.get(base)?.clone(), ty)))?
                })
                .collect();
            for (param, seen) in sources {
                if seen.contains(&LlType::Int(8)) {
                    self.byte_addressed_raw_params
                        .insert((f.name.clone(), param.clone()));
                }
                let metadata_byte_buffer = self
                    .metadata_byte_buffer_params
                    .contains(&(f.name.clone(), param.clone()));
                if metadata_byte_buffer
                    && seen
                        .iter()
                        .any(|ty| self.is_struct_or_array_buffer_source(ty))
                {
                    self.raw_buffer_params.insert((f.name.clone(), param));
                    continue;
                }
                // Stepped through in numbers, and the metadata names a record that does not begin with them: `typed_buffer_gep`
                // cannot turn the steps into members (byte 23 of { half3 v[6]; .. } lies in none).
                let key = (f.name.clone(), param.clone());
                let first = self
                    .ptr_pointees
                    .get(&key)
                    .filter(|_| self.metadata_pointee_params.contains(&key))
                    .and_then(|record| match self.resolve_known_type(record) {
                        LlType::Struct(fields) | LlType::PackedStruct(fields) => Some(self.resolve_known_type(fields.first()?)),
                        _ => None,
                    });
                if first.is_some_and(|first| {
                    number_steps.iter().filter(|(root, _)| *root == param).any(|(_, ty)| {
                        first != *ty && !matches!(&first, LlType::Array(elem, _) if self.resolve_known_type(elem) == *ty)
                    })
                }) {
                    self.raw_buffer_params.insert(key);
                    continue;
                }
                let non_wrapper_sources = seen
                    .iter()
                    .filter(|ty| !self.is_zero_wrapper_type(ty))
                    .count();
                if non_wrapper_sources > 1 || seen.iter().any(|ty| self.type_contains_pointer(ty)) {
                    self.raw_buffer_params.insert((f.name.clone(), param));
                }
            }
        }
    }

    pub(in crate::native) fn infer_call_connected_raw_buffer_params(&mut self) {
        let parameter_address_spaces = self
            .functions
            .iter()
            .flat_map(|function| {
                function.params.iter().filter_map(move |(name, ty)| {
                    let LlType::Ptr(address_space @ (1..=3)) = ty else {
                        return None;
                    };
                    Some(((function.name.clone(), name.clone()), *address_space))
                })
            })
            .collect::<HashMap<_, _>>();
        let mut additions = Vec::new();
        let members = self.member_pointer_call_edges();
        for edge in self.raw_param_call_edges() {
            let member = members.contains(&edge);
            let caller = (edge.caller_func, edge.caller_param);
            let callee = (edge.callee_func, edge.callee_param);
            if !parameter_address_spaces.contains_key(&caller)
                || parameter_address_spaces.get(&caller) != parameter_address_spaces.get(&callee)
            {
                continue;
            }
            let Some(callee_pointee) = self.ptr_pointees.get(&callee) else {
                continue;
            };
            let Some(caller_pointee) = self.ptr_pointees.get(&caller) else {
                // An untyped root defaults to bytes. Multi-index buffer GEPs bypass scalar alias discovery.
                if (parameter_address_spaces.get(&caller) == Some(&3)
                    || self.is_struct_or_array_buffer_source(callee_pointee))
                    && self.resolve_known_type(callee_pointee) != LlType::Int(8)
                {
                    additions.push(caller.clone());
                    additions.push(callee.clone());
                    self.call_connected_raw_params.insert(caller);
                    self.call_connected_raw_params.insert(callee);
                }
                continue;
            };
            let caller_layout = self.type_storage_size_align(caller_pointee);
            let callee_layout = self.type_storage_size_align(callee_pointee);
            // A pointer to one member of the record is a typed view of it, not other bytes.
            if member && parameter_address_spaces.get(&caller) == Some(&3) {
                continue;
            }
            let workgroup_reinterpret = parameter_address_spaces.get(&caller) == Some(&3)
                && self.resolve_known_type(caller_pointee)
                    != self.resolve_known_type(callee_pointee);
            if caller_layout.is_none() || caller_layout != callee_layout || workgroup_reinterpret {
                additions.push(caller.clone());
                additions.push(callee.clone());
                self.call_connected_raw_params.insert(caller);
                self.call_connected_raw_params.insert(callee);
            }
        }
        self.raw_buffer_params.extend(additions);
    }

    pub(in crate::native) fn memcpy_source_implies_raw_bytes(
        &self,
        seen: Option<&HashSet<LlType>>,
        lengths: &HashSet<u64>,
    ) -> bool {
        let Some(seen) = seen else {
            return true;
        };
        let mut largest_scalar = 0;
        let mut sources = seen.iter().filter(|ty| !self.is_zero_wrapper_type(ty)).collect::<Vec<_>>();
        sources.sort_by_cached_key(|ty| format!("{ty:?}"));
        for ty in sources {
            match self.resolve_known_type(ty) {
                LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _) => {
                    let Some((size, _align)) = self.type_storage_size_align(ty) else {
                        return false;
                    };
                    if lengths.iter().any(|len| *len >= size) {
                        return true;
                    }
                }
                _ => {
                    let Some(size) = self.scalar_storage_size(ty) else {
                        return false;
                    };
                    largest_scalar = largest_scalar.max(size);
                }
            }
        }
        lengths.iter().any(|len| *len > largest_scalar)
    }

    pub(in crate::native) fn buffer_source_matches_vector_load_elem(
        &self,
        source: &LlType,
        elem: &LlType,
    ) -> bool {
        let elem = self.resolve_known_type(elem);
        match self.resolve_known_type(source) {
            LlType::Vector(source_elem, lanes) if lanes > 1 => {
                self.resolve_known_type(&source_elem) == elem
            }
            source => source == elem,
        }
    }

    pub(in crate::native) fn root_has_struct_pointee(&self, func: &str, root: &str) -> bool {
        self.ptr_pointees
            .get(&(func.to_string(), root.to_string()))
            .is_some_and(|ty| matches!(self.resolve_known_type(ty), LlType::Struct(_) | LlType::PackedStruct(_)))
    }

    pub(in crate::native) fn is_struct_or_array_buffer_source(&self, ty: &LlType) -> bool {
        !self.is_zero_wrapper_type(ty)
            && matches!(
                self.resolve_known_type(ty),
                LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _)
            )
    }

    pub(in crate::native) fn scalar_storage_size(&self, ty: &LlType) -> Option<u64> {
        crate::layout::scalar_storage_size(ty, &|t| self.resolve_known_type(t))
    }

    pub(in crate::native) fn type_storage_size_align(&self, ty: &LlType) -> Option<(u64, u64)> {
        crate::layout::native_size_align(ty, &|t| self.resolve_known_type(t))
    }

    pub(in crate::native) fn native_memcpy_type_size_align(
        &self,
        ty: &LlType,
    ) -> Option<(u64, u64)> {
        crate::layout::memcpy_size_align(
            ty,
            &|t| self.resolve_known_type(t),
            self.air_data_layout.as_ref(),
        )
    }

    pub(in crate::native) fn air_metadata_type_size_align(
        &self,
        ty: &AirType,
    ) -> Option<(u64, u64)> {
        crate::layout::air_metadata_size_align(
            ty,
            &|t| self.resolve_known_type(t),
            self.air_data_layout.as_ref(),
        )
    }

    pub(in crate::native) fn air_metadata_requires_byte_view(&self, ty: &AirType) -> bool {
        self.air_metadata_vulkan_block_size_align(ty)
            .is_some_and(|(_, _, overlaps)| overlaps)
    }

    fn air_metadata_vulkan_block_size_align(&self, ty: &AirType) -> Option<(u64, u64, bool)> {
        match ty {
            AirType::Array { elem, len } => {
                let (size, align, overlaps) = self.air_metadata_vulkan_block_size_align(elem)?;
                let stride = round_up_u64(size, align);
                Some((stride.checked_mul(u64::from(*len))?, align, overlaps))
            }
            AirType::Struct(members) => {
                let mut ranges = Vec::with_capacity(members.len());
                let mut max_align = 1;
                let mut nested_overlap = false;
                for member in members {
                    let (size, align, overlaps) =
                        self.air_metadata_vulkan_block_size_align(&member.ty)?;
                    let start = u64::from(member.offset);
                    max_align = max_align.max(crate::layout::member_align(start, align));
                    nested_overlap |= overlaps;
                    let end = start.checked_add(round_up_u64(size, align))?;
                    ranges.push((start, end));
                }
                ranges.sort_unstable();
                let overlaps =
                    nested_overlap || ranges.windows(2).any(|pair| pair[1].0 < pair[0].1);
                let end = ranges.iter().map(|(_, end)| *end).max().unwrap_or(0);
                Some((round_up_u64(end, max_align), max_align, overlaps))
            }
            _ => {
                let ty = ll_type_from_air_type(ty);
                self.native_memcpy_type_size_align(&ty)
                    .map(|(size, align)| (size, align, false))
            }
        }
    }

    /// Edges on which every call passes `&p->member` of the caller's parameter, with the callee reading
    /// it as that member's type.
    fn member_pointer_call_edges(&self) -> HashSet<ParamCallEdge> {
        let mut members = HashSet::default();
        let mut others = HashSet::default();
        for f in &self.functions {
            let aliases = pointer_param_alias_roots(f);
            let geps = f
                .carrier_insts()
                .filter_map(|inst| Some((inst.result.as_deref()?, inst.gep())))
                .filter_map(|(name, gep)| Some((name, gep.as_deref()?.clone())))
                .collect::<HashMap<_, _>>();
            for call in f.carrier_insts().filter_map(|inst| inst.alias_call()) {
                let Some(callee) = self.functions.iter().find(|c| c.name == call.callee) else {
                    continue;
                };
                for (arg, (param, _)) in call.args.iter().zip(&callee.params) {
                    let LlValue::Local(name) = &arg.value else { continue };
                    let Some(root) = aliases.get(name) else { continue };
                    let key = (callee.name.clone(), param.clone());
                    let member = geps.get(name.as_str()).is_some_and(|gep| {
                        matches!(&gep.base.value, LlValue::Local(base) if base == root)
                            && starts_at_zero(gep)
                            && self.ptr_pointees.get(&(f.name.clone(), root.clone()))
                                .is_some_and(|ty| self.resolve_known_type(ty) == self.resolve_known_type(&gep.source_ty))
                            && self.ptr_pointees.get(&key).is_some_and(|callee_ty| {
                                self.member_type(&gep.source_ty, &gep.indices[1..])
                                    == Some(self.resolve_known_type(callee_ty))
                            })
                    });
                    let edge = ParamCallEdge {
                        caller_func: f.name.clone(),
                        caller_param: root.clone(),
                        callee_func: key.0,
                        callee_param: key.1,
                    };
                    if member { &mut members } else { &mut others }.insert(edge);
                }
            }
        }
        members.retain(|edge| !others.contains(edge));
        members
    }

    /// Whether a record begins with an array of these elements, at any depth.
    fn starts_with_row_of(&self, record: &LlType, elem: &LlType) -> bool {
        let elem = self.resolve_known_type(elem);
        let mut ty = self.resolve_known_type(record);
        loop {
            let first = match &ty {
                LlType::Array(row, _) if self.resolve_known_type(row) == elem => return true,
                LlType::Array(row, _) => row.as_ref().clone(),
                LlType::Struct(fields) | LlType::PackedStruct(fields) if !fields.is_empty() => fields[0].clone(),
                _ => return false,
            };
            ty = self.resolve_known_type(&first);
        }
    }

    fn member_type(&self, ty: &LlType, indices: &[TypedValue]) -> Option<LlType> {
        let mut ty = self.resolve_known_type(ty);
        for index in indices {
            ty = match ty {
                LlType::Struct(fields) => {
                    self.resolve_known_type(fields.get(typed_value_u64(index)? as usize)?)
                }
                LlType::Array(element, _) => self.resolve_known_type(&element),
                _ => return None,
            };
        }
        Some(ty)
    }

    fn infer_atomic_word_storage(&mut self, edges: &[ParamCallEdge]) {
        use crate::native::emit_tiers::pointer_parameter_roots;

        let mut atomic = HashSet::default();
        for f in &self.functions {
            let targets = f.carrier_insts().filter_map(|inst| {
                let call = inst.call().as_deref()?;
                let name = call.callee.as_str();
                if !name.starts_with("air.atomic.global.")
                    || !(matches!(crate::air_intrinsics::word_atomic(name), Some((_, 32)))
                        || matches!(name, "air.atomic.global.add.f32" | "air.atomic.global.sub.f32"))
                {
                    return None;
                }
                // The second pointer of cmpxchg holds the expected value.
                let LlValue::Local(ptr) = &call.args.first()?.value else { return None };
                Some(ptr.clone())
            });
            for index in pointer_parameter_roots(f, targets.collect()) {
                atomic.insert((f.name.clone(), f.params[index].0.clone()));
            }
        }
        if atomic.is_empty() {
            return;
        }
        Self::propagate_param_fact(edges, &mut atomic);
        let subword = |ty: &LlType| match ty {
            LlType::Vector(elem, _) => self.scalar_storage_size(elem).is_some_and(|n| n < 4),
            _ => self.scalar_storage_size(ty).is_some_and(|n| n < 4),
        };
        let mut narrow: HashSet<_> = self.metadata_primitive_buffer_pointees.iter()
            .filter(|(_, ty)| subword(ty))
            .map(|(key, _)| key.clone())
            .collect();
        for f in &self.functions {
            let uses = f.carrier_insts().filter_map(|inst| {
                let (ty, ptr) = if let Some(load) = inst.load().as_deref() {
                    (&load.result_ty, &load.ptr)
                } else if let Some((value, ptr)) = inst.store().as_deref() {
                    (&value.ty, ptr)
                } else if let Some(gep) = inst.gep().as_deref() {
                    (&gep.source_ty, &gep.base)
                } else {
                    return None;
                };
                let LlValue::Local(name) = &ptr.value else { return None };
                (ptr.ty == LlType::Ptr(1) && subword(ty)).then(|| name.clone())
            });
            for index in pointer_parameter_roots(f, uses.collect()) {
                narrow.insert((f.name.clone(), f.params[index].0.clone()));
            }
        }
        for key in atomic {
            if self.byte_storage_roots.remove(&key) || narrow.contains(&key) {
                self.raw_buffer_params.insert(key);
            }
        }
    }

    pub(in crate::native) fn propagate_raw_buffer_params(&mut self) {
        let call_edges = self.raw_param_call_edges();
        self.infer_atomic_word_storage(&call_edges);
        Self::propagate_param_fact(&call_edges, &mut self.raw_buffer_params);
        Self::propagate_param_fact(&call_edges, &mut self.byte_addressed_raw_params);
        Self::propagate_param_fact(&call_edges, &mut self.byte_storage_roots);
        Self::propagate_param_fact(&call_edges, &mut self.call_connected_raw_params);
        for edge in call_edges {
            let caller = (edge.caller_func, edge.caller_param);
            let callee = (edge.callee_func, edge.callee_param);
            if self.raw_buffer_params.contains(&caller) {
                self.param_connected_raw_params.insert(caller);
                self.param_connected_raw_params.insert(callee);
            }
        }
    }

    pub(in crate::native) fn propagate_data_buffer_params(&mut self) {
        let call_edges = self.param_call_edges();
        Self::propagate_param_fact(&call_edges, &mut self.metadata_data_buffer_params);
    }

    fn propagate_param_fact(call_edges: &[ParamCallEdge], params: &mut HashSet<(String, String)>) {
        let mut changed = true;
        while changed {
            changed = false;
            let mut additions = vec![];
            for edge in call_edges {
                let caller = (edge.caller_func.clone(), edge.caller_param.clone());
                let callee = (edge.callee_func.clone(), edge.callee_param.clone());
                if params.contains(&caller) && !params.contains(&callee) {
                    additions.push(callee.clone());
                }
                if params.contains(&callee) && !params.contains(&caller) {
                    additions.push(caller);
                }
            }
            additions.sort();
            additions.dedup();
            for key in additions {
                if params.insert(key) {
                    changed = true;
                }
            }
        }
    }

    pub(in crate::native) fn raw_param_call_edges(&self) -> Vec<ParamCallEdge> {
        let funcs: HashMap<String, &LlFunction> =
            self.functions.iter().map(|f| (f.name.clone(), f)).collect();
        let mut seen = HashSet::default();
        let mut edges = Vec::new();
        for f in &self.functions {
            let aliases = pointer_param_alias_roots(f);
            let param_types: HashMap<&str, &LlType> = f
                .params
                .iter()
                .map(|(name, ty)| (name.as_str(), ty))
                .collect();
            for inst in f.carrier_insts() {
                let Some(call) = inst.alias_call() else {
                    continue;
                };
                let Some(callee) = funcs.get(&call.callee) else {
                    continue;
                };
                for (arg, (callee_param, callee_ty)) in call.args.iter().zip(&callee.params) {
                    let LlValue::Local(arg_name) = &arg.value else {
                        continue;
                    };
                    let Some(caller_param) = aliases.get(arg_name) else {
                        continue;
                    };
                    let Some(caller_ty) = param_types.get(caller_param.as_str()) else {
                        continue;
                    };
                    let (LlType::Ptr(caller_as), LlType::Ptr(arg_as), LlType::Ptr(callee_as)) =
                        (caller_ty, &arg.ty, callee_ty)
                    else {
                        continue;
                    };
                    if caller_as != arg_as || arg_as != callee_as {
                        continue;
                    }
                    let edge = ParamCallEdge {
                        caller_func: f.name.clone(),
                        caller_param: caller_param.clone(),
                        callee_func: callee.name.clone(),
                        callee_param: callee_param.clone(),
                    };
                    if seen.insert(edge.clone()) {
                        edges.push(edge);
                    }
                }
            }
        }
        edges
    }

    pub(in crate::native) fn param_call_edges(&self) -> Vec<ParamCallEdge> {
        let funcs: HashMap<String, &LlFunction> =
            self.functions.iter().map(|f| (f.name.clone(), f)).collect();
        let mut seen = HashSet::default();
        let mut edges = Vec::new();
        for f in &self.functions {
            let aliases = pointer_param_alias_roots(f);
            for inst in f.carrier_insts() {
                let Some(call) = inst.alias_call() else {
                    continue;
                };
                let Some(callee) = funcs.get(&call.callee) else {
                    continue;
                };
                for (arg, (callee_param, _)) in call.args.iter().zip(&callee.params) {
                    let LlValue::Local(name) = &arg.value else {
                        continue;
                    };
                    let Some(caller_param) = aliases.get(name) else {
                        continue;
                    };
                    // Preserve a typed Workgroup view through forwarding helpers before considering raw words.
                    if name != caller_param && arg.ty != LlType::Ptr(3) {
                        continue;
                    }
                    let edge = ParamCallEdge {
                        caller_func: f.name.clone(),
                        caller_param: caller_param.clone(),
                        callee_func: callee.name.clone(),
                        callee_param: callee_param.clone(),
                    };
                    if seen.insert(edge.clone()) {
                        edges.push(edge);
                    }
                }
            }
        }
        edges
    }

    pub(in crate::native) fn is_zero_wrapper_type(&self, ty: &LlType) -> bool {
        match ty {
            LlType::Named(name) => self
                .types
                .get(name)
                .map(|ty| self.is_zero_wrapper_type(ty))
                .unwrap_or(false),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                matches!(fields.as_slice(), [LlType::Array(_, 0)])
            }
            _ => false,
        }
    }

    pub(in crate::native) fn param_is_dereferenced(&self, function: &str, param: &str) -> bool {
        let mut seen = HashSet::default();
        self.param_is_dereferenced_seen(function, param, &mut seen)
    }

    fn param_is_dereferenced_seen(
        &self,
        function: &str,
        param: &str,
        seen: &mut HashSet<(String, String)>,
    ) -> bool {
        if !seen.insert((function.to_string(), param.to_string())) {
            return false;
        }
        let Some(f) = self.functions.iter().find(|f| f.name == function) else {
            return false;
        };
        let mut aliases: HashSet<String> = crate::fxhash::set_from([param.to_string()]);
        let mut changed = true;
        while changed {
            changed = false;
            for inst in f.carrier_insts() {
                let Some(result) = inst.result.as_ref() else {
                    continue;
                };
                if aliases.contains(result) {
                    continue;
                }
                let derived = inst
                    .gep()
                    .as_deref()
                    .and_then(|gep| match &gep.base.value {
                        LlValue::Local(base) => Some(base.clone()),
                        _ => None,
                    })
                    .or_else(|| {
                        inst.identity_ptr_bitcast()
                            .map(|(_, base)| base.to_string())
                    })
                    .is_some_and(|base| aliases.contains(&base));
                if derived {
                    aliases.insert(result.clone());
                    changed = true;
                }
            }
        }
        let names =
            |value: &LlValue| matches!(value, LlValue::Local(name) if aliases.contains(name));
        f.carrier_insts().any(|inst| {
            if inst
                .load()
                .as_deref()
                .is_some_and(|load| names(&load.ptr.value))
            {
                return true;
            }
            if inst
                .store()
                .as_deref()
                .is_some_and(|(_, pointer)| names(&pointer.value))
            {
                return true;
            }
            let Some(call) = inst.call().as_deref() else {
                return false;
            };
            let passed = call
                .args
                .iter()
                .enumerate()
                .filter(|(_, arg)| names(&arg.value))
                .map(|(index, _)| index)
                .collect::<Vec<_>>();
            if passed.is_empty() {
                return false;
            }
            let Some(callee) = self.functions.iter().find(|f| f.name == call.callee) else {
                return true;
            };
            passed.into_iter().any(|index| {
                callee.params.get(index).is_some_and(|(name, _)| {
                    self.param_is_dereferenced_seen(&callee.name.clone(), &name.clone(), seen)
                })
            })
        })
    }

    pub(in crate::native) fn type_contains_pointer(&self, ty: &LlType) -> bool {
        types_contain_pointer(&self.types, ty)
    }
}

fn types_contain_pointer(types: &HashMap<String, LlType>, ty: &LlType) -> bool {
    match ty {
        LlType::Ptr(_) => true,
        LlType::Named(name) => types
            .get(name)
            .is_some_and(|ty| types_contain_pointer(types, ty)),
        LlType::Vector(elem, _) | LlType::Array(elem, _) => types_contain_pointer(types, elem),
        LlType::Struct(fields) | LlType::PackedStruct(fields) => fields
            .iter()
            .any(|field| types_contain_pointer(types, field)),
        _ => false,
    }
}

fn types_contain_i1(types: &HashMap<String, LlType>, ty: &LlType) -> bool {
    match ty {
        LlType::Bool | LlType::Int(1) => true,
        LlType::Named(name) => types
            .get(name)
            .is_some_and(|ty| types_contain_i1(types, ty)),
        LlType::Vector(elem, _) | LlType::Array(elem, _) => types_contain_i1(types, elem),
        LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.iter().any(|field| types_contain_i1(types, field)),
        _ => false,
    }
}

fn starts_at_zero(gep: &LlGep) -> bool {
    gep.indices.first().is_some_and(|index| typed_value_u64(index) == Some(0))
}

use super::*;

impl Emitter {
    pub(in crate::native::emitter) fn emit_raw_load(
        &mut self,
        result: Word,
        ty: &LlType,
        raw: &RawBufferOffset,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if raw.unmodelable {
            return Err("native emitter: raw buffer offset is not modelable".into());
        }
        if raw.device_addr_base.is_some() {
            let ty = self.resolve_type(ty)?;
            return self.emit_device_addr_load(result, &ty, raw, access_align, instructions);
        }
        self.emit_raw_load_at(result, ty, raw, 0, access_align, instructions)
    }

    fn wide_word_load_hint(
        &self,
        raw: &RawBufferOffset,
        extra: u64,
        access_align: Option<u64>,
    ) -> Option<u32> {
        if crate::env_vars::no_wide_half_load()
            || !matches!(
                self.raw_access_storage(raw).ok()?,
                StorageClass::UniformConstant | StorageClass::StorageBuffer
            )
        {
            return None;
        }
        let mut align = access_align?;
        if extra != 0 {
            align = align.min(1 << extra.trailing_zeros());
        }
        (align >= 8 && align.is_power_of_two()).then(|| align.min(16) as u32)
    }

    fn emit_raw_load_at(
        &mut self,
        result: Word,
        ty: &LlType,
        raw: &RawBufferOffset,
        extra: u64,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        match self.resolve_type(ty)? {
            LlType::Vector(elem, lanes) => {
                let elem = self.resolve_type(&elem)?;
                if self.raw_byte_array_root_len(raw).is_none()
                    && self.raw_word_access_can_use_word_index(raw, extra, access_align)
                    && std::env::var_os("NVMTL_NO_HALF_WORDS").is_none()
                {
                    if matches!(elem, LlType::Half | LlType::Int(16) | LlType::BFloat)
                        && lanes % 2 == 0
                    {
                        let first = self.emit_raw_word_index_for_access(
                            raw,
                            extra,
                            access_align,
                            instructions,
                        )?;
                        let pair_ty =
                            self.type_id(&LlType::Vector(Box::new(elem.clone()), 2))?;
                        let elem_ty = self.type_id(&elem)?;
                        let mut lane_ids = Vec::with_capacity(lanes as usize);
                        for pair in 0..lanes / 2 {
                            let index = if pair == 0 {
                                first
                            } else {
                                self.emit_raw_word_index_for_access(
                                    raw,
                                    extra + 4 * u64::from(pair),
                                    access_align,
                                    instructions,
                                )?
                            };
                            let word =
                                self.emit_raw_word_load_at_index(raw, index, instructions)?;
                            self.note_unproven_word(raw, extra + 4 * u64::from(pair), if pair + 1 < lanes / 2 { 8 } else { 2 }, instructions);
                            if pair + 1 < lanes / 2 {
                                if let Some(align) = self.wide_word_load_hint(
                                    raw,
                                    extra + 4 * u64::from(pair),
                                    access_align,
                                ) {
                                    if let Some(load) = instructions.last_mut().filter(|i| {
                                        i.class.opcode == Op::Load
                                            && i.result_id == Some(word)
                                            && i.operands.len() == 1
                                    }) {
                                        load.operands.extend([
                                            Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                                            Operand::LiteralBit32(align),
                                        ]);
                                    }
                                }
                            }
                            let both = if lanes == 2 { result } else { self.fresh() };
                            instructions.push(Self::inst(
                                Op::Bitcast,
                                Some(pair_ty),
                                Some(both),
                                vec![Operand::IdRef(word)],
                            ));
                            if lanes == 2 {
                                return Ok(());
                            }
                            for slot in 0..2u32 {
                                let id = self.fresh();
                                instructions.push(Self::inst(
                                    Op::CompositeExtract,
                                    Some(elem_ty),
                                    Some(id),
                                    vec![Operand::IdRef(both), Operand::LiteralBit32(slot)],
                                ));
                                lane_ids.push(id);
                            }
                        }
                        let result_type = self.type_id(&LlType::Vector(Box::new(elem), lanes))?;
                        instructions.push(Self::inst(
                            Op::CompositeConstruct,
                            Some(result_type),
                            Some(result),
                            lane_ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
                        ));
                        return Ok(());
                    }
                    if matches!(elem, LlType::Int(8)) && lanes % 4 == 0 {
                        let first = self.emit_raw_word_index_for_access(
                            raw,
                            extra,
                            access_align,
                            instructions,
                        )?;
                        let quad_ty =
                            self.type_id(&LlType::Vector(Box::new(LlType::Int(8)), 4))?;
                        let byte_ty = self.type_id(&LlType::Int(8))?;
                        let mut lane_ids = Vec::with_capacity(lanes as usize);
                        for quad in 0..lanes / 4 {
                            let index = if quad == 0 {
                                first
                            } else {
                                self.emit_raw_word_index_for_access(
                                    raw,
                                    extra + 4 * u64::from(quad),
                                    access_align,
                                    instructions,
                                )?
                            };
                            let word =
                                self.emit_raw_word_load_at_index(raw, index, instructions)?;
                            self.note_unproven_word(raw, extra + 4 * u64::from(quad), 1, instructions);
                            if quad + 1 < lanes / 4 {
                                if let Some(align) = self.wide_word_load_hint(
                                    raw,
                                    extra + 4 * u64::from(quad),
                                    access_align,
                                ) {
                                    if let Some(load) = instructions.last_mut().filter(|i| {
                                        i.class.opcode == Op::Load
                                            && i.result_id == Some(word)
                                            && i.operands.len() == 1
                                    }) {
                                        load.operands.extend([
                                            Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                                            Operand::LiteralBit32(align),
                                        ]);
                                    }
                                }
                            }
                            let packed = if lanes == 4 { result } else { self.fresh() };
                            instructions.push(Self::inst(
                                Op::Bitcast,
                                Some(quad_ty),
                                Some(packed),
                                vec![Operand::IdRef(word)],
                            ));
                            if lanes == 4 {
                                return Ok(());
                            }
                            for slot in 0..4u32 {
                                let id = self.fresh();
                                instructions.push(Self::inst(
                                    Op::CompositeExtract,
                                    Some(byte_ty),
                                    Some(id),
                                    vec![Operand::IdRef(packed), Operand::LiteralBit32(slot)],
                                ));
                                lane_ids.push(id);
                            }
                        }
                        let result_type = self.type_id(&LlType::Vector(Box::new(elem), lanes))?;
                        instructions.push(Self::inst(
                            Op::CompositeConstruct,
                            Some(result_type),
                            Some(result),
                            lane_ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
                        ));
                        return Ok(());
                    }
                }
                let (elem_size, _) = self.raw_type_size_align(&elem)?;
                let wide_lanes = elem_size == 4
                    && matches!(elem, LlType::Float | LlType::Int(32))
                    && lanes >= 2
                    && self.raw_byte_array_root_len(raw).is_none();
                let uint_ty = if wide_lanes {
                    Some(self.type_id(&LlType::Int(32))?)
                } else {
                    None
                };
                let mut lane_ids = Vec::with_capacity(lanes as usize);
                for lane in 0..lanes {
                    let lane_id = self.fresh();
                    let start = instructions.len();
                    self.emit_raw_scalar_load(
                        lane_id,
                        &elem,
                        raw,
                        extra + lane as u64 * elem_size,
                        access_align,
                        instructions,
                    )?;
                    if let Some(uint_ty) = uint_ty.filter(|_| lane % 2 == 0 && lane + 1 < lanes) {
                        let at = extra + lane as u64 * elem_size;
                        if self.raw_word_access_can_use_word_index(raw, at, access_align) {
                            if let Some(align) = self.wide_word_load_hint(raw, at, access_align) {
                                let mut words = instructions[start..].iter_mut().filter(|i| {
                                    i.class.opcode == Op::Load
                                        && i.result_type == Some(uint_ty)
                                        && i.operands.len() == 1
                                });
                                if let (Some(load), None) = (words.next(), words.next()) {
                                    load.operands.extend([
                                        Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                                        Operand::LiteralBit32(align),
                                    ]);
                                }
                            }
                        }
                    }
                    lane_ids.push(lane_id);
                }
                let result_type = self.type_id(&LlType::Vector(Box::new(elem), lanes))?;
                instructions.push(Self::inst(
                    Op::CompositeConstruct,
                    Some(result_type),
                    Some(result),
                    lane_ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
                ));
            }
            LlType::Array(elem, len) => {
                let elem = self.resolve_type(&elem)?;
                let (elem_size, elem_align) = self.raw_type_size_align(&elem)?;
                let stride = elem_size.div_ceil(elem_align) * elem_align;
                let mut ids = Vec::with_capacity(len as usize);
                for i in 0..len {
                    let id = self.fresh();
                    self.emit_raw_load_at(
                        id,
                        &elem,
                        raw,
                        extra + i as u64 * stride,
                        access_align,
                        instructions,
                    )?;
                    ids.push(id);
                }
                let result_type = self.type_id(&LlType::Array(Box::new(elem), len))?;
                instructions.push(Self::inst(
                    Op::CompositeConstruct,
                    Some(result_type),
                    Some(result),
                    ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
                ));
            }
            ref record @ (LlType::Struct(ref fields) | LlType::PackedStruct(ref fields)) => {
                let packed = matches!(record, LlType::PackedStruct(_));
                let mut off = 0u64;
                let mut ids = Vec::with_capacity(fields.len());
                for field in fields {
                    let (size, align) = crate::layout::struct_field_layout(self.raw_type_size_align(field)?, packed);
                    off = off.div_ceil(align) * align;
                    let id = self.fresh();
                    self.emit_raw_load_at(id, field, raw, extra + off, access_align, instructions)?;
                    ids.push(id);
                    off += round_up_u64(size, align);
                }
                let result_type = self.type_id(record)?;
                instructions.push(Self::inst(
                    Op::CompositeConstruct,
                    Some(result_type),
                    Some(result),
                    ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
                ));
            }
            scalar => {
                self.emit_raw_scalar_load(result, &scalar, raw, extra, access_align, instructions)?
            }
        }
        Ok(())
    }

    pub(in crate::native::emitter) fn materialize_named_device_address(
        &mut self,
        name: &str,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Word>, String> {
        if let Some(&address) = self.bda_direct_addresses.get(name) {
            return Ok(Some(address));
        }
        if let Some(mut raw) = self.raw_offsets.get(name).cloned() {
            if raw.device_addr_base.is_none() {
                if let Some(&base) = self.bda_direct_addresses.get(&raw.root) {
                    raw.device_addr_base = Some(base);
                }
            }
            if raw.device_addr_base.is_some() {
                if raw.unmodelable {
                    return Err(format!(
                        "native emitter: cannot model device address offset for {name}"
                    ));
                }
                return self.materialize_device_address(&raw, instructions).map(Some);
            }
            return Ok(None);
        }
        if self.pointer_storage.get(name) == Some(&StorageClass::PhysicalStorageBuffer) {
            if let Some(&(pointer, LlType::Ptr(_))) = self.values.get(name) {
                if !self.unmodeled_pointers.contains(name) {
                    let address_type = self.type_id(&LlType::Int(64))?;
                    let address = self.fresh();
                    instructions.push(Self::inst(
                        Op::ConvertPtrToU,
                        Some(address_type),
                        Some(address),
                        vec![Operand::IdRef(pointer)],
                    ));
                    self.used_device_address = true;
                    return Ok(Some(address));
                }
            }
            return Err(format!(
                "native emitter: cannot materialize device address for {name}"
            ));
        }
        Ok(None)
    }

    pub(in crate::native::emitter) fn materialize_device_address(
        &mut self,
        raw: &RawBufferOffset,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let base = raw
            .device_addr_base
            .ok_or("native emitter: device address offset has no base")?;
        let i64_ty = self.type_id(&LlType::Int(64))?;
        let mut addr = base;
        if raw.const_off != 0 {
            let c = self.const_signed_int(64, raw.const_off)?;
            let sum = self.fresh();
            instructions.push(Self::inst(
                Op::IAdd,
                Some(i64_ty),
                Some(sum),
                vec![Operand::IdRef(addr), Operand::IdRef(c)],
            ));
            addr = sum;
        }
        let terms = raw.dyn_terms.clone();
        for (tv, stride) in &terms {
            let idx = self.value_id_in(&tv.value, &tv.ty, instructions)?;
            let idx64 = match self.resolve_type(&tv.ty)? {
                LlType::Int(64) => idx,
                _ => {
                    let w = self.fresh();
                    instructions.push(Self::inst(
                        Op::SConvert,
                        Some(i64_ty),
                        Some(w),
                        vec![Operand::IdRef(idx)],
                    ));
                    w
                }
            };
            let term = if *stride == 1 {
                idx64
            } else {
                let s = self.const_signed_int(64, *stride)?;
                let m = self.fresh();
                instructions.push(Self::inst(
                    Op::IMul,
                    Some(i64_ty),
                    Some(m),
                    vec![Operand::IdRef(idx64), Operand::IdRef(s)],
                ));
                m
            };
            let sum = self.fresh();
            instructions.push(Self::inst(
                Op::IAdd,
                Some(i64_ty),
                Some(sum),
                vec![Operand::IdRef(addr), Operand::IdRef(term)],
            ));
            addr = sum;
        }
        Ok(addr)
    }

    pub(in crate::native::emitter) fn materialize_reserved_bda_address(
        &mut self,
        name: &str,
        raw: &RawBufferOffset,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let address_name = bda_address_name(name);
        let Some((reserved, _)) = self.values.get(&address_name).cloned() else {
            return Ok(());
        };
        let address = self.materialize_device_address(raw, instructions)?;
        if address != reserved {
            let address_ty = self.type_id(&LlType::Int(64))?;
            instructions.push(Self::inst(
                Op::CopyObject,
                Some(address_ty),
                Some(reserved),
                vec![Operand::IdRef(address)],
            ));
        }
        self.bda_address_values.insert(reserved);
        Ok(())
    }

    pub(in crate::native::emitter) fn device_addr_align(&mut self, ty: &LlType) -> u32 {
        let scalar = match ty {
            LlType::Vector(elem, _) => elem.as_ref().clone(),
            other => other.clone(),
        };
        match scalar {
            LlType::Int(64) | LlType::Ptr(_) => 8,
            LlType::Int(32) | LlType::Float => 4,
            LlType::Int(16) | LlType::Half | LlType::BFloat => 2,
            LlType::Int(8) => 1,
            _ => 4,
        }
    }

    /// The alignment AIR states for a load, where it is less than that of the type: a packed member. `b78_tcg` puts it on
    /// the load, or a better one if the address proves it; for a helper function that is an address of all its callers.
    fn device_load_align(&mut self, ty: &LlType, stated: Option<u64>) -> u32 {
        let natural = self.device_addr_align(ty);
        stated.filter(|a| a.is_power_of_two()).map_or(natural, |a| natural.min(a.min(16) as u32))
    }

    fn state_device_load_align(&mut self, ptr: Word, ty: &LlType, align: u32) {
        if align < self.device_addr_align(ty) {
            if let Some(bytes) = super::super::body::core_inst::b78_store_bytes(ty) {
                self.emit_sidecar.air_access_aligns.insert(ptr, (align, bytes));
            }
        }
    }

    fn emit_direct_device_addr_load(
        &mut self,
        result: Word,
        ty: &LlType,
        addr: Word,
        constant_space: bool,
        align: u32,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let prev_const = self.constant_space_load;
        self.constant_space_load = constant_space;
        let wrapper = self.nonwritable_psb_wrapper(ty);
        self.constant_space_load = prev_const;
        let wrapper = wrapper?;
        let result_ty = self.type_id(ty)?;
        let ptr_ty = self.ptr_type_id(StorageClass::PhysicalStorageBuffer, ty)?;
        let p = match wrapper {
            Some(wrapper_ptr_ty) => {
                let w = self.fresh();
                instructions.push(Self::inst(
                    Op::ConvertUToPtr,
                    Some(wrapper_ptr_ty),
                    Some(w),
                    vec![Operand::IdRef(addr)],
                ));
                let zero = self.const_uint(0)?;
                let p = self.fresh();
                instructions.push(Self::inst(
                    Op::AccessChain,
                    Some(ptr_ty),
                    Some(p),
                    vec![Operand::IdRef(w), Operand::IdRef(zero)],
                ));
                p
            }
            None => {
                let p = self.fresh();
                instructions.push(Self::inst(
                    Op::ConvertUToPtr,
                    Some(ptr_ty),
                    Some(p),
                    vec![Operand::IdRef(addr)],
                ));
                p
            }
        };
        self.state_device_load_align(p, ty, align);
        let align = self.device_addr_align(ty);
        instructions.push(Self::inst(
            Op::Load,
            Some(result_ty),
            Some(result),
            vec![
                Operand::IdRef(p),
                Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                Operand::LiteralBit32(align),
            ],
        ));
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_device_addr_load(
        &mut self,
        result: Word,
        ty: &LlType,
        raw: &RawBufferOffset,
        stated: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if matches!(ty, LlType::Bool | LlType::Int(24 | 40 | 48 | 56)) {
            self.require_extension("SPV_KHR_8bit_storage");
            self.require_capability(Capability::StorageBuffer8BitAccess);
            return self.emit_raw_scalar_load(result, ty, raw, 0, None, instructions);
        }
        if contains_nonstandard_int(ty) || contains_bool(ty) {
            return Err(format!(
                "native emitter: device address load of {ty:?} is unsupported"
            ));
        }
        self.used_device_address = true;
        let addr = self.materialize_device_address(raw, instructions)?;
        let base = raw
            .device_addr_base
            .ok_or("native emitter: device load has no base")?;
        let align = self.device_load_align(ty, stated);
        if self.known_nonnull_bda_bases.contains(&base)
            || self.block_nonnull_bda_bases.contains(&base)
        {
            return self.emit_direct_device_addr_load(
                result,
                ty,
                addr,
                self.constant_space_load,
                align,
                instructions,
            );
        }
        let result_ty = self.type_id(ty)?;
        let helper = self.null_bda_load_helper(ty, align)?;
        instructions.push(Self::inst(
            Op::FunctionCall,
            Some(result_ty),
            Some(result),
            vec![
                Operand::IdRef(helper),
                Operand::IdRef(base),
                Operand::IdRef(addr),
            ],
        ));
        Ok(())
    }

    fn null_bda_multi_load_helper(
        &mut self,
        specs: &[(LlType, bool, u32)],
    ) -> Result<(Word, Word), String> {
        let key = specs.to_vec();
        if let Some(&cached) = self.null_bda_multi_load_helpers.get(&key) {
            return Ok(cached);
        }
        let mut member_tys = Vec::with_capacity(specs.len());
        for (ty, _, _) in specs {
            member_tys.push(self.type_id(ty)?);
        }
        let struct_ty = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::TypeStruct,
            None,
            Some(struct_ty),
            member_tys.iter().map(|&t| Operand::IdRef(t)).collect::<Vec<_>>(),
        ));
        let address_ty = self.type_id(&LlType::Int(64))?;
        let bool_ty = self.type_id(&LlType::Bool)?;
        let zero_address = self.const_signed_int(64, 0)?;
        let zero_struct = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::ConstantNull,
            Some(struct_ty),
            Some(zero_struct),
            vec![],
        ));
        let mut param_types = Vec::with_capacity(1 + specs.len());
        param_types.push(address_ty);
        for _ in specs {
            param_types.push(address_ty);
        }
        let function_type = self.function_type_id(struct_ty, &param_types);
        let helper = self.fresh();
        let base = self.fresh();
        let mut addr_params = Vec::with_capacity(specs.len());
        for _ in specs {
            addr_params.push(self.fresh());
        }
        let entry = self.fresh();
        let live = self.fresh();
        let merge = self.fresh();
        let valid = self.fresh();
        let packed = self.fresh();
        let result = self.fresh();
        let entry_instructions = vec![
            Self::inst(
                Op::INotEqual,
                Some(bool_ty),
                Some(valid),
                vec![Operand::IdRef(base), Operand::IdRef(zero_address)],
            ),
            Self::inst(
                Op::SelectionMerge,
                None,
                None,
                vec![
                    Operand::IdRef(merge),
                    Operand::SelectionControl(SelectionControl::NONE),
                ],
            ),
            Self::inst(
                Op::BranchConditional,
                None,
                None,
                vec![
                    Operand::IdRef(valid),
                    Operand::IdRef(live),
                    Operand::IdRef(merge),
                ],
            ),
        ];
        let mut live_instructions = Vec::new();
        let mut loaded_ids = Vec::with_capacity(specs.len());
        for ((ty, const_space, align), &addr) in specs.iter().zip(addr_params.iter()) {
            let loaded = self.fresh();
            self.emit_direct_device_addr_load(loaded, ty, addr, *const_space, *align, &mut live_instructions)?;
            loaded_ids.push(loaded);
        }
        live_instructions.push(Self::inst(
            Op::CompositeConstruct,
            Some(struct_ty),
            Some(packed),
            loaded_ids.into_iter().map(Operand::IdRef).collect::<Vec<_>>(),
        ));
        live_instructions.push(Self::inst(
            Op::Branch,
            None,
            None,
            vec![Operand::IdRef(merge)],
        ));
        let mut params = Vec::with_capacity(1 + addr_params.len());
        params.push(Self::inst(
            Op::FunctionParameter,
            Some(address_ty),
            Some(base),
            vec![],
        ));
        for addr in addr_params {
            params.push(Self::inst(
                Op::FunctionParameter,
                Some(address_ty),
                Some(addr),
                vec![],
            ));
        }
        self.module.functions.push(Function {
            def: Some(Self::inst(
                Op::Function,
                Some(struct_ty),
                Some(helper),
                vec![
                    Operand::FunctionControl(FunctionControl::INLINE),
                    Operand::IdRef(function_type),
                ],
            )),
            end: Some(Self::inst(Op::FunctionEnd, None, None, vec![])),
            parameters: params,
            blocks: vec![
                Block {
                    label: Some(Self::inst(Op::Label, None, Some(entry), vec![])),
                    instructions: entry_instructions,
                },
                Block {
                    label: Some(Self::inst(Op::Label, None, Some(live), vec![])),
                    instructions: live_instructions,
                },
                Block {
                    label: Some(Self::inst(Op::Label, None, Some(merge), vec![])),
                    instructions: vec![
                        Self::inst(
                            Op::Phi,
                            Some(struct_ty),
                            Some(result),
                            vec![
                                Operand::IdRef(zero_struct),
                                Operand::IdRef(entry),
                                Operand::IdRef(packed),
                                Operand::IdRef(live),
                            ],
                        ),
                        Self::inst(Op::ReturnValue, None, None, vec![Operand::IdRef(result)]),
                    ],
                },
            ],
        });
        self.null_bda_multi_load_helpers
            .insert(key, (helper, struct_ty));
        Ok((helper, struct_ty))
    }

    pub(in crate::native::emitter) fn coalesce_block_null_bda_loads(
        &mut self,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if self.null_bda_load_helpers.is_empty() || instructions.len() < 2 {
            return Ok(());
        }
        let helper_map: HashMap<Word, (LlType, bool, u32)> = self
            .null_bda_load_helpers
            .iter()
            .map(|(k, &v)| (v, k.clone()))
            .collect();
        let is_pure_addr_op = |op: Op| {
            matches!(
                op,
                Op::IAdd
                    | Op::ISub
                    | Op::IMul
                    | Op::ShiftLeftLogical
                    | Op::ShiftRightLogical
                    | Op::BitwiseAnd
                    | Op::BitwiseOr
                    | Op::BitwiseXor
                    | Op::UConvert
                    | Op::SConvert
                    | Op::Bitcast
                    | Op::CopyObject
            )
        };
        let mut out = Vec::with_capacity(instructions.len());
        let mut i = 0usize;
        while i < instructions.len() {
            let call0 = match (
                instructions[i].class.opcode,
                instructions[i].result_id,
                instructions[i].result_type,
                instructions[i].operands.as_slice(),
            ) {
                (
                    Op::FunctionCall,
                    Some(res),
                    Some(rty),
                    [Operand::IdRef(h), Operand::IdRef(base), Operand::IdRef(addr)],
                ) => helper_map
                    .get(h)
                    .map(|spec| (res, rty, *base, *addr, spec.clone())),
                _ => None,
            };
            let Some((res0, rty0, base0, addr0, spec0)) = call0 else {
                out.push(instructions[i].clone());
                i += 1;
                continue;
            };
            let mut group_calls = vec![(res0, rty0, addr0, spec0)];
            let mut group_result_ids: HashSet<Word> = HashSet::default();
            group_result_ids.insert(res0);
            let mut deferred_pure: Vec<Instruction> = Vec::new();
            let mut last_included = i;
            let mut pending_pure: Vec<Instruction> = Vec::new();
            let mut j = i + 1;
            while j < instructions.len() && group_calls.len() < 8 && pending_pure.len() < 16 {
                let inst = &instructions[j];
                let depends_on_group = inst.operands.iter().any(|op| {
                    matches!(op, Operand::IdRef(id) if group_result_ids.contains(id))
                });
                if depends_on_group {
                    break;
                }
                if inst.class.opcode == Op::FunctionCall {
                    if let (
                        Some(res),
                        Some(rty),
                        [Operand::IdRef(h), Operand::IdRef(base), Operand::IdRef(addr)],
                    ) = (inst.result_id, inst.result_type, inst.operands.as_slice())
                    {
                        if *base == base0 {
                            if let Some(spec) = helper_map.get(h) {
                                deferred_pure.append(&mut pending_pure);
                                group_calls.push((res, rty, *addr, spec.clone()));
                                group_result_ids.insert(res);
                                last_included = j;
                                j += 1;
                                continue;
                            }
                        }
                    }
                    break;
                }
                if is_pure_addr_op(inst.class.opcode) {
                    pending_pure.push(inst.clone());
                    j += 1;
                    continue;
                }
                break;
            }
            if group_calls.len() < 2 {
                out.push(instructions[i].clone());
                i += 1;
                continue;
            }
            out.extend(deferred_pure);
            let specs: Vec<(LlType, bool, u32)> = group_calls
                .iter()
                .map(|(_, _, _, spec)| spec.clone())
                .collect();
            let (multi_helper, struct_ty) = self.null_bda_multi_load_helper(&specs)?;
            let packed = self.fresh();
            let mut call_ops = Vec::with_capacity(2 + group_calls.len());
            call_ops.push(Operand::IdRef(multi_helper));
            call_ops.push(Operand::IdRef(base0));
            for (_, _, addr, _) in &group_calls {
                call_ops.push(Operand::IdRef(*addr));
            }
            out.push(Self::inst(
                Op::FunctionCall,
                Some(struct_ty),
                Some(packed),
                call_ops,
            ));
            for (member_idx, (res, rty, _, _)) in group_calls.into_iter().enumerate() {
                out.push(Self::inst(
                    Op::CompositeExtract,
                    Some(rty),
                    Some(res),
                    vec![
                        Operand::IdRef(packed),
                        Operand::LiteralBit32(member_idx as u32),
                    ],
                ));
            }
            i = last_included + 1;
        }
        *instructions = out;
        Ok(())
    }

    fn null_bda_load_helper(&mut self, ty: &LlType, align: u32) -> Result<Word, String> {
        let key = (ty.clone(), self.constant_space_load, align);
        if let Some(helper) = self.null_bda_load_helpers.get(&key) {
            return Ok(*helper);
        }
        let result_ty = self.type_id(ty)?;
        let address_ty = self.type_id(&LlType::Int(64))?;
        let bool_ty = self.type_id(&LlType::Bool)?;
        let zero_address = self.const_signed_int(64, 0)?;
        let zero_result = self.const_null(ty)?;
        let function_type = self.function_type_id(result_ty, &[address_ty, address_ty]);
        let helper = self.fresh();
        let base = self.fresh();
        let addr = self.fresh();
        let entry = self.fresh();
        let live = self.fresh();
        let merge = self.fresh();
        let valid = self.fresh();
        let loaded = self.fresh();
        let result = self.fresh();
        let entry_instructions = vec![
            Self::inst(
                Op::INotEqual,
                Some(bool_ty),
                Some(valid),
                vec![Operand::IdRef(base), Operand::IdRef(zero_address)],
            ),
            Self::inst(
                Op::SelectionMerge,
                None,
                None,
                vec![
                    Operand::IdRef(merge),
                    Operand::SelectionControl(SelectionControl::NONE),
                ],
            ),
            Self::inst(
                Op::BranchConditional,
                None,
                None,
                vec![
                    Operand::IdRef(valid),
                    Operand::IdRef(live),
                    Operand::IdRef(merge),
                ],
            ),
        ];
        let mut instructions = Vec::new();
        let ptr_ty = self.ptr_type_id(StorageClass::PhysicalStorageBuffer, ty)?;
        let p = match self.nonwritable_psb_wrapper(ty)? {
            Some(wrapper_ptr_ty) => {
                let w = self.fresh();
                instructions.push(Self::inst(
                    Op::ConvertUToPtr,
                    Some(wrapper_ptr_ty),
                    Some(w),
                    vec![Operand::IdRef(addr)],
                ));
                let zero = self.const_uint(0)?;
                let p = self.fresh();
                instructions.push(Self::inst(
                    Op::AccessChain,
                    Some(ptr_ty),
                    Some(p),
                    vec![Operand::IdRef(w), Operand::IdRef(zero)],
                ));
                p
            }
            None => {
                let p = self.fresh();
                instructions.push(Self::inst(
                    Op::ConvertUToPtr,
                    Some(ptr_ty),
                    Some(p),
                    vec![Operand::IdRef(addr)],
                ));
                p
            }
        };
        self.state_device_load_align(p, ty, align);
        let align = self.device_addr_align(ty);
        instructions.push(Self::inst(
            Op::Load,
            Some(result_ty),
            Some(loaded),
            vec![
                Operand::IdRef(p),
                Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                Operand::LiteralBit32(align),
            ],
        ));
        instructions.push(Self::inst(
            Op::Branch,
            None,
            None,
            vec![Operand::IdRef(merge)],
        ));
        self.module.functions.push(Function {
            def: Some(Self::inst(
                Op::Function,
                Some(result_ty),
                Some(helper),
                vec![
                    Operand::FunctionControl(FunctionControl::INLINE),
                    Operand::IdRef(function_type),
                ],
            )),
            end: Some(Self::inst(Op::FunctionEnd, None, None, vec![])),
            parameters: vec![
                Self::inst(Op::FunctionParameter, Some(address_ty), Some(base), vec![]),
                Self::inst(Op::FunctionParameter, Some(address_ty), Some(addr), vec![]),
            ],
            blocks: vec![
                Block {
                    label: Some(Self::inst(Op::Label, None, Some(entry), vec![])),
                    instructions: entry_instructions,
                },
                Block {
                    label: Some(Self::inst(Op::Label, None, Some(live), vec![])),
                    instructions,
                },
                Block {
                    label: Some(Self::inst(Op::Label, None, Some(merge), vec![])),
                    instructions: vec![
                        Self::inst(
                            Op::Phi,
                            Some(result_ty),
                            Some(result),
                            vec![
                                Operand::IdRef(zero_result),
                                Operand::IdRef(entry),
                                Operand::IdRef(loaded),
                                Operand::IdRef(live),
                            ],
                        ),
                        Self::inst(Op::ReturnValue, None, None, vec![Operand::IdRef(result)]),
                    ],
                },
            ],
        });
        self.null_bda_load_helpers.insert(key, helper);
        Ok(helper)
    }

    fn nonwritable_psb_wrapper(&mut self, ty: &LlType) -> Result<Option<Word>, String> {
        if !self.constant_space_load || std::env::var_os("NVMTL_NO_CONST_NONWRITABLE").is_some() {
            return Ok(None);
        }
        let plain = |t: &LlType| {
            matches!(
                t,
                LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half
            )
        };
        let wrappable = match ty {
            LlType::Vector(elem, lanes) => (2..=4).contains(lanes) && plain(elem.as_ref()),
            other => plain(other),
        };
        if !wrappable {
            return Ok(None);
        }
        if let Some(id) = self.nonwritable_psb_wrappers.get(ty) {
            return Ok(Some(*id));
        }
        let member_ty = self.resolve_type(ty)?;
        let member = self.type_id(&member_ty)?;
        let wrapper = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::TypeStruct,
            None,
            Some(wrapper),
            vec![Operand::IdRef(member)],
        ));
        self.module.annotations.push(Self::inst(
            Op::Decorate,
            None,
            None,
            vec![
                Operand::IdRef(wrapper),
                Operand::Decoration(spirv::Decoration::Block),
            ],
        ));
        self.module.annotations.push(Self::inst(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(wrapper),
                Operand::LiteralBit32(0),
                Operand::Decoration(spirv::Decoration::Offset),
                Operand::LiteralBit32(0),
            ],
        ));
        self.module.annotations.push(Self::inst(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(wrapper),
                Operand::LiteralBit32(0),
                Operand::Decoration(spirv::Decoration::NonWritable),
            ],
        ));
        let wrapper_ptr = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::TypePointer,
            None,
            Some(wrapper_ptr),
            vec![
                Operand::StorageClass(StorageClass::PhysicalStorageBuffer),
                Operand::IdRef(wrapper),
            ],
        ));
        self.nonwritable_psb_wrappers
            .insert(ty.clone(), wrapper_ptr);
        Ok(Some(wrapper_ptr))
    }

    pub(in crate::native::emitter) fn emit_device_addr_store(
        &mut self,
        ty: &LlType,
        value: Word,
        raw: &RawBufferOffset,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if matches!(ty, LlType::Bool | LlType::Int(24 | 40 | 48 | 56)) {
            self.require_extension("SPV_KHR_8bit_storage");
            self.require_capability(Capability::StorageBuffer8BitAccess);
            return self.emit_raw_scalar_store(ty, value, raw, 0, None, instructions);
        }
        if contains_nonstandard_int(ty) || contains_bool(ty) {
            return Err(format!(
                "native emitter: device address store of {ty:?} is unsupported"
            ));
        }
        self.used_device_address = true;
        if let Some(base) = raw.device_addr_base {
            self.block_nonnull_bda_bases.insert(base);
        }
        let addr = self.materialize_device_address(raw, instructions)?;
        let ptr_ty = self.ptr_type_id(StorageClass::PhysicalStorageBuffer, ty)?;
        let p = self.fresh();
        instructions.push(Self::inst(
            Op::ConvertUToPtr,
            Some(ptr_ty),
            Some(p),
            vec![Operand::IdRef(addr)],
        ));
        let align = self.device_addr_align(ty);
        instructions.push(Self::inst(
            Op::Store,
            None,
            None,
            vec![
                Operand::IdRef(p),
                Operand::IdRef(value),
                Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                Operand::LiteralBit32(align),
            ],
        ));
        Ok(())
    }
}

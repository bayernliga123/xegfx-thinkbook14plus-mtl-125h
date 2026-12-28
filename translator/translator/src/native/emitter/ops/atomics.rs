use super::*;

impl Emitter {
    pub(in crate::native::emitter) fn atomic_i32_scope_for_arg(
        &self,
        ptr_arg: &TypedValue,
    ) -> Result<Scope, String> {
        let storage = if let LlValue::Local(name) = &ptr_arg.value {
            if let Some(raw) = self.raw_offsets.get(name) {
                self.raw_access_storage(raw)?
            } else if self.unmodeled_pointers.contains(name) {
                StorageClass::Workgroup
            } else {
                let LlType::Ptr(addrspace) = self.resolve_type(&ptr_arg.ty)? else {
                    return Err(format!(
                        "native emitter: atomic i32 pointer argument has type {:?}",
                        ptr_arg.ty
                    ));
                };
                self.pointer_storage_for(&ptr_arg.value, addrspace)?
            }
        } else {
            let LlType::Ptr(addrspace) = self.resolve_type(&ptr_arg.ty)? else {
                return Err(format!(
                    "native emitter: atomic i32 pointer argument has type {:?}",
                    ptr_arg.ty
                ));
            };
            self.pointer_storage_for(&ptr_arg.value, addrspace)?
        };
        Ok(if storage == StorageClass::Workgroup {
            Scope::Workgroup
        } else {
            Scope::Device
        })
    }

    pub(in crate::native::emitter) fn atomic_i32_memory_semantics(
        scope: Scope,
        workgroup_semantics: MemorySemantics,
    ) -> MemorySemantics {
        if scope == Scope::Workgroup {
            workgroup_semantics | MemorySemantics::WORKGROUP_MEMORY
        } else {
            MemorySemantics::RELAXED
        }
    }

    pub(in crate::native::emitter) fn atomic_integer_pointer_id(
        &mut self,
        ptr_arg: &TypedValue,
        width: u32,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if width != 32 && width != 64 {
            return Err(format!(
                "native emitter: unsupported atomic integer width {width}"
            ));
        }
        if let LlValue::IntToPtr {
            source,
            destination,
        } = &ptr_arg.value
        {
            if self.resolve_type(destination)? != LlType::Ptr(3) {
                return Err(format!(
                    "native emitter: atomic inttoptr constant expression targets {destination:?}, expected Workgroup pointer"
                ));
            }
            let address = match source.value {
                LlValue::Int(value) | LlValue::Hex(value) => value,
                LlValue::SignedInt(value) if value >= 0 => value as u64,
                _ => {
                    return Err(
                        "native emitter: Workgroup atomic inttoptr address is not a nonnegative integer literal"
                            .into(),
                    )
                }
            };
            return self.workgroup_integer_pointer_for_address(address, width);
        }
        if let LlValue::Local(name) = &ptr_arg.value {
            if let Some(raw) = self.raw_offsets.get(name).cloned() {
                if width == 32 && raw.addrspace == 1 {
                    if raw.unmodelable {
                        return Err("native emitter: unmodelable device atomic offset".into());
                    }
                    // Trust Metal's dynamic alignment only if the variable terms can cancel the residue.
                    if [2, 4].into_iter().any(|align| {
                        raw.const_off % (align as i64) != 0
                            && raw.dyn_terms.iter().all(|(index, stride)| {
                                self.raw_dynamic_term_aligned_to(index, *stride, align)
                            })
                    }) {
                        return Err("native emitter: atomic offset is not 4-byte aligned".into());
                    }
                }
                if width == 64 && !self.raw_offset_aligned_to(&raw, 0, 8) {
                    return Err(
                        "native emitter: 64-bit atomic raw offset is not 8-byte aligned".into(),
                    );
                }
                let pointer = self.emit_raw_word_pointer_for_access(
                    &raw,
                    0,
                    Some(u64::from(width / 8)),
                    instructions,
                )?;
                if width == 32 {
                    return Ok(pointer);
                }
                let storage = self.raw_access_storage(&raw)?;
                if storage != StorageClass::PhysicalStorageBuffer {
                    return Err("native emitter: 64-bit atomic requires a typed i64 pointee or physical buffer addressing".into());
                }
                let ptr_type = self.ptr_type_id(storage, &LlType::Int(width))?;
                let result = self.fresh();
                instructions.push(Self::inst(
                    Op::Bitcast,
                    Some(ptr_type),
                    Some(result),
                    vec![Operand::IdRef(pointer)],
                ));
                return Ok(result);
            }
        }
        if let LlValue::Local(name) = &ptr_arg.value {
            if self.unmodeled_pointers.contains(name) {
                self.refuse_placeholder_access(name)?;
            }
        }
        if matches!(&ptr_arg.value, LlValue::Local(name) if self.unmodeled_pointers.contains(name))
        {
            if width == 32 {
                if let LlValue::Local(name) = &ptr_arg.value {
                    self.emit_sidecar.lost_pointer_reads.extend(self.values.get(name).map(|&(id, _)| id));
                }
                return self.unmodeled_atomic_i32_pointer();
            }
            return Err("native emitter: unmodeled 64-bit atomic pointer".into());
        }
        let ptr = self.value_id_in(&ptr_arg.value, &ptr_arg.ty, instructions)?;
        let Some(pointee) = self.pointer_pointee_for_value(&ptr_arg.value)? else {
            if width == 32 {
                return Ok(ptr);
            }
            return Err("native emitter: 64-bit atomic pointer has no modeled pointee".into());
        };
        let pointee = self.resolve_type(&pointee)?;
        if pointee == LlType::Int(width) {
            return Ok(ptr);
        }
        if width == 32 && pointee == LlType::Float {
            return self.bitcast_pointer_to_atomic_i32(ptr_arg, ptr, instructions);
        }

        if !matches!(pointee, LlType::Struct(_) | LlType::Array(..)) {
            return Err(format!(
                "native emitter: atomic i{width} pointer targets {pointee:?}"
            ));
        }
        let (pointer, leaf) = self.first_scalar_pointer(ptr_arg, ptr, pointee, instructions)?;
        match leaf {
            LlType::Int(bits) if bits == width => Ok(pointer),
            LlType::Float if width == 32 => {
                self.bitcast_pointer_to_atomic_i32(ptr_arg, pointer, instructions)
            }
            _ => Err(format!(
                "native emitter: atomic i{width} pointer first-field chain targets {leaf:?}"
            )),
        }
    }

    /// An atomic pointer that names an aggregate means its first scalar: step down
    /// first members and first elements, and return that pointer and its type.
    fn first_scalar_pointer(
        &mut self,
        ptr_arg: &TypedValue,
        ptr: Word,
        mut ty: LlType,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(Word, LlType), String> {
        let mut depth = 0usize;
        loop {
            ty = self.resolve_type(&ty)?;
            ty = match ty {
                LlType::Struct(ref fields) if !fields.is_empty() => fields[0].clone(),
                LlType::Array(ref element, count) if count > 0 => element.as_ref().clone(),
                _ => break,
            };
            depth += 1;
        }
        if depth == 0 || !matches!(ty, LlType::Int(32 | 64) | LlType::Float) {
            return Ok((ptr, ty));
        }
        let LlType::Ptr(addrspace) = self.resolve_type(&ptr_arg.ty)? else {
            return Err(format!(
                "native emitter: atomic pointer argument has type {:?}",
                ptr_arg.ty
            ));
        };
        let storage = self.pointer_storage_for(&ptr_arg.value, addrspace)?;
        let ptr_type = self.ptr_type_id(storage, &ty)?;
        let zero = self.const_uint(0)?;
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::InBoundsAccessChain,
            Some(ptr_type),
            Some(result),
            std::iter::once(Operand::IdRef(ptr))
                .chain(std::iter::repeat_n(Operand::IdRef(zero), depth))
                .collect::<Vec<_>>(),
        ));
        Ok((result, ty))
    }

    pub(in crate::native::emitter) fn bitcast_pointer_to_atomic_i32(
        &mut self,
        ptr_arg: &TypedValue,
        ptr: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let LlType::Ptr(addrspace) = self.resolve_type(&ptr_arg.ty)? else {
            return Err(format!(
                "native emitter: atomic i32 pointer argument has type {:?}",
                ptr_arg.ty
            ));
        };
        let storage = self.pointer_storage_for(&ptr_arg.value, addrspace)?;
        let ptr_type = self.ptr_type_id(storage, &LlType::Int(32))?;
        let result = self.fresh();
        instructions.push(Self::inst(
            Op::Bitcast,
            Some(ptr_type),
            Some(result),
            vec![Operand::IdRef(ptr)],
        ));
        Ok(result)
    }

    pub(in crate::native::emitter) fn atomic_f32_pointer_id(
        &mut self,
        ptr_arg: &TypedValue,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if let LlValue::Local(name) = &ptr_arg.value {
            if self.raw_offsets.contains_key(name) {
                let address = if crate::all_bda_on() {
                    self.materialize_named_device_address(name, instructions)?
                } else {
                    None
                }
                .ok_or_else(|| format!("native emitter: {}", crate::FLOAT_ATOMIC_ON_WORDS))?;
                self.used_device_address = true;
                let ptr_type = self.ptr_type_id(StorageClass::PhysicalStorageBuffer, &LlType::Float)?;
                let result = self.fresh();
                instructions.push(Self::inst(
                    Op::ConvertUToPtr,
                    Some(ptr_type),
                    Some(result),
                    vec![Operand::IdRef(address)],
                ));
                return Ok(result);
            }
            if self.unmodeled_pointers.contains(name) {
                self.refuse_placeholder_access(name)?;
                self.emit_sidecar.lost_pointer_reads.extend(self.values.get(name).map(|&(id, _)| id));
                return self.unmodeled_atomic_f32_pointer();
            }
        }
        let ptr = self.value_id_in(&ptr_arg.value, &ptr_arg.ty, instructions)?;
        let Some(pointee) = self.pointer_pointee_for_value(&ptr_arg.value)? else {
            return Ok(ptr);
        };
        let pointee = self.resolve_type(&pointee)?;
        if pointee == LlType::Float {
            return Ok(ptr);
        }

        // A device buffer of uints read as floats: the retry keeps it as words and takes the address.
        if pointee == LlType::Int(32) && matches!(self.resolve_type(&ptr_arg.ty)?, LlType::Ptr(1)) {
            return Err(format!("native emitter: {}", crate::FLOAT_ATOMIC_ON_WORDS));
        }
        if !matches!(pointee, LlType::Struct(_) | LlType::Array(..)) {
            return Err(format!(
                "native emitter: atomic f32 pointer targets {pointee:?}"
            ));
        }
        let (pointer, leaf) = self.first_scalar_pointer(ptr_arg, ptr, pointee, instructions)?;
        if leaf != LlType::Float {
            return Err(format!(
                "native emitter: atomic f32 pointer first-field chain targets {leaf:?}"
            ));
        }
        Ok(pointer)
    }

    pub(in crate::native::emitter) fn unmodeled_atomic_i32_pointer(
        &mut self,
    ) -> Result<Word, String> {
        let ptr_type = self.ptr_type_id(StorageClass::Workgroup, &LlType::Int(32))?;
        let result = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::Variable,
            Some(ptr_type),
            Some(result),
            vec![Operand::StorageClass(StorageClass::Workgroup)],
        ));
        self.emit_sidecar.placeholder_pointers.push((result, String::new()));
        Ok(result)
    }

    fn workgroup_integer_pointer_for_address(
        &mut self,
        address: u64,
        width: u32,
    ) -> Result<Word, String> {
        if !address.is_multiple_of(u64::from(width / 8)) {
            return Err("native emitter: misaligned Workgroup atomic integer address".into());
        }
        let end = address
            .checked_add(u64::from(width / 8))
            .ok_or("native emitter: Workgroup atomic integer address overflows")?;
        if self
            .workgroup_i32_addresses
            .keys()
            .any(|(other_address, other_width)| {
                (*other_address, *other_width) != (address, width)
                    && *other_address < end
                    && other_address.saturating_add(u64::from(*other_width / 8)) > address
            })
        {
            return Err("native emitter: overlapping Workgroup atomic integer addresses".into());
        }
        if let Some(pointer) = self.workgroup_i32_addresses.get(&(address, width)) {
            return Ok(*pointer);
        }
        let ptr_type = self.ptr_type_id(StorageClass::Workgroup, &LlType::Int(width))?;
        let pointer = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::Variable,
            Some(ptr_type),
            Some(pointer),
            vec![Operand::StorageClass(StorageClass::Workgroup)],
        ));
        self.workgroup_i32_addresses
            .insert((address, width), pointer);
        Ok(pointer)
    }

    pub(in crate::native::emitter) fn unmodeled_atomic_f32_pointer(
        &mut self,
    ) -> Result<Word, String> {
        let ptr_type = self.ptr_type_id(StorageClass::Workgroup, &LlType::Float)?;
        let result = self.fresh();
        self.module.types_global_values.push(Self::inst(
            Op::Variable,
            Some(ptr_type),
            Some(result),
            vec![Operand::StorageClass(StorageClass::Workgroup)],
        ));
        self.emit_sidecar.placeholder_pointers.push((result, String::new()));
        Ok(result)
    }
}

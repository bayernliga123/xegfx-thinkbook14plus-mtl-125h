use super::*;

impl Emitter {
    pub(in crate::native::emitter) fn emit_raw_store(
        &mut self,
        ty: &LlType,
        value: Word,
        raw: &RawBufferOffset,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if raw.unmodelable {
            return Err("native emitter: raw buffer offset is not modelable".into());
        }
        if raw.device_addr_base.is_some() {
            let ty = self.resolve_type(ty)?;
            return self.emit_device_addr_store(&ty, value, raw, instructions);
        }
        let resolved_ty = self.resolve_type(ty)?;
        let (store_size, _) = self.raw_type_size_align(&resolved_ty)?;
        if let Some(addressable) = self.emit_raw_u32_addressable(raw, store_size, instructions)? {
            let store_label = self.fresh();
            let merge_label = self.fresh();
            instructions.push(Self::inst(
                Op::SelectionMerge,
                None,
                None,
                vec![
                    Operand::IdRef(merge_label),
                    Operand::SelectionControl(SelectionControl::NONE),
                ],
            ));
            instructions.push(Self::inst(
                Op::BranchConditional,
                None,
                None,
                vec![
                    Operand::IdRef(addressable),
                    Operand::IdRef(store_label),
                    Operand::IdRef(merge_label),
                ],
            ));
            instructions.push(Self::inst(Op::Label, None, Some(store_label), vec![]));
            self.emit_raw_store_unchecked(&resolved_ty, value, raw, access_align, instructions)?;
            instructions.push(Self::inst(
                Op::Branch,
                None,
                None,
                vec![Operand::IdRef(merge_label)],
            ));
            instructions.push(Self::inst(Op::Label, None, Some(merge_label), vec![]));
            return Ok(());
        }
        self.emit_raw_store_unchecked(&resolved_ty, value, raw, access_align, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_store_unchecked(
        &mut self,
        ty: &LlType,
        value: Word,
        raw: &RawBufferOffset,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        match ty {
            LlType::Vector(elem, lanes) => {
                let elem = self.resolve_type(elem)?;
                if self.raw_byte_array_root_len(raw).is_none()
                    && self.raw_word_access_can_use_word_index(raw, 0, access_align)
                    && std::env::var_os("NVMTL_NO_HALF_WORDS").is_none()
                {
                    if matches!(elem, LlType::Half | LlType::Int(16) | LlType::BFloat)
                        && *lanes % 2 == 0
                    {
                        let uint_ty = self.type_id(&LlType::Int(32))?;
                        let pair_ty =
                            self.type_id(&LlType::Vector(Box::new(elem.clone()), 2))?;
                        for pair in 0..*lanes / 2 {
                            let pair_val = if *lanes == 2 {
                                value
                            } else {
                                let p = self.fresh();
                                instructions.push(Self::inst(
                                    Op::VectorShuffle,
                                    Some(pair_ty),
                                    Some(p),
                                    vec![
                                        Operand::IdRef(value),
                                        Operand::IdRef(value),
                                        Operand::LiteralBit32(2 * pair),
                                        Operand::LiteralBit32(2 * pair + 1),
                                    ],
                                ));
                                p
                            };
                            let word = self.fresh();
                            instructions.push(Self::inst(
                                Op::Bitcast,
                                Some(uint_ty),
                                Some(word),
                                vec![Operand::IdRef(pair_val)],
                            ));
                            self.emit_raw_word_store_for_access(
                                raw,
                                4 * u64::from(pair),
                                word,
                                access_align,
                                instructions,
                            )?;
                            self.note_unproven_word(raw, 4 * u64::from(pair), if pair + 1 < *lanes / 2 { 8 } else { 2 }, instructions);
                        }
                        return Ok(());
                    }
                    if matches!(elem, LlType::Int(8)) && *lanes % 4 == 0 {
                        let uint_ty = self.type_id(&LlType::Int(32))?;
                        let quad_ty =
                            self.type_id(&LlType::Vector(Box::new(LlType::Int(8)), 4))?;
                        for quad in 0..*lanes / 4 {
                            let quad_val = if *lanes == 4 {
                                value
                            } else {
                                let q = self.fresh();
                                instructions.push(Self::inst(
                                    Op::VectorShuffle,
                                    Some(quad_ty),
                                    Some(q),
                                    vec![
                                        Operand::IdRef(value),
                                        Operand::IdRef(value),
                                        Operand::LiteralBit32(4 * quad),
                                        Operand::LiteralBit32(4 * quad + 1),
                                        Operand::LiteralBit32(4 * quad + 2),
                                        Operand::LiteralBit32(4 * quad + 3),
                                    ],
                                ));
                                q
                            };
                            let word = self.fresh();
                            instructions.push(Self::inst(
                                Op::Bitcast,
                                Some(uint_ty),
                                Some(word),
                                vec![Operand::IdRef(quad_val)],
                            ));
                            self.emit_raw_word_store_for_access(
                                raw,
                                4 * u64::from(quad),
                                word,
                                access_align,
                                instructions,
                            )?;
                            self.note_unproven_word(raw, 4 * u64::from(quad), 1, instructions);
                        }
                        return Ok(());
                    }
                }
                let (elem_size, _) = self.raw_type_size_align(&elem)?;
                let elem_ty = self.type_id(&elem)?;
                for lane in 0..*lanes {
                    let lane_id = self.fresh();
                    instructions.push(Self::inst(
                        Op::CompositeExtract,
                        Some(elem_ty),
                        Some(lane_id),
                        vec![Operand::IdRef(value), Operand::LiteralBit32(lane)],
                    ));
                    self.emit_raw_scalar_store(
                        &elem,
                        lane_id,
                        raw,
                        lane as u64 * elem_size,
                        access_align,
                        instructions,
                    )?;
                }
                Ok(())
            }
            LlType::Struct(_) | LlType::PackedStruct(_) | LlType::Array(_, _) => {
                let count = match ty {
                    LlType::Array(_, n) => *n as usize,
                    LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.len(),
                    _ => unreachable!(),
                };
                for index in 0..count {
                    let (offset, member) = match ty {
                        LlType::Array(elem, _) => {
                            let (size, align) = self.raw_type_size_align(elem)?;
                            (index as u64 * round_up_u64(size, align), self.resolve_type(elem)?)
                        }
                        LlType::Struct(fields) | LlType::PackedStruct(fields) =>
                            self.raw_struct_member_layout(fields, index as u64, matches!(ty, LlType::PackedStruct(_)))?,
                        _ => unreachable!(),
                    };
                    let member_ty = self.type_id(&member)?;
                    let member_value = self.fresh();
                    instructions.push(Self::inst(
                        Op::CompositeExtract,
                        Some(member_ty),
                        Some(member_value),
                        vec![Operand::IdRef(value), Operand::LiteralBit32(index as u32)],
                    ));
                    let mut at = raw.clone();
                    at.const_off = at.const_off.checked_add_unsigned(offset)
                        .ok_or("native emitter: aggregate store offset overflow")?;
                    // The struct's alignment says nothing about a member at an odd offset.
                    self.emit_raw_store_unchecked(&member, member_value, &at, None, instructions)?;
                }
                Ok(())
            }
            scalar => self.emit_raw_scalar_store(scalar, value, raw, 0, access_align, instructions),
        }
    }

    pub(in crate::native::emitter) fn emit_raw_u32_addressable(
        &mut self,
        raw: &RawBufferOffset,
        access_size: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Option<Word>, String> {
        let mut terms = Vec::with_capacity(raw.dyn_terms.len());
        let mut has_wide_term = false;
        for (index, stride) in &raw.dyn_terms {
            let ty = self.resolve_type(&index.ty)?;
            let LlType::Int(bits) = ty else {
                return Err(format!(
                    "native emitter: raw dynamic index must be integer, got {ty:?}"
                ));
            };
            has_wide_term |= bits > 32;
            terms.push((index.clone(), *stride, bits));
        }
        if !has_wide_term {
            return Ok(None);
        }
        if access_size == 0 || access_size - 1 > u32::MAX as u64 {
            return Err(format!(
                "native emitter: raw store size {access_size} is not u32-addressable"
            ));
        }

        let i64_ty = self.type_id(&LlType::Int(64))?;
        let mut byte_offset = self.const_signed_int(64, raw.const_off)?;
        for (index, stride, bits) in terms {
            if stride < 0 {
                return Err(format!(
                    "native emitter: raw dynamic byte stride {stride} is not supported"
                ));
            }
            if bits > 64 {
                return Err(format!(
                    "native emitter: raw dynamic i{bits} index is wider than the address model"
                ));
            }
            let index_id = self.value_id(&index.value, &index.ty)?;
            let index64 = if bits == 64 {
                index_id
            } else {
                let widened = self.fresh();
                instructions.push(Self::inst(
                    Op::SConvert,
                    Some(i64_ty),
                    Some(widened),
                    vec![Operand::IdRef(index_id)],
                ));
                widened
            };
            let term = if stride == 1 {
                index64
            } else {
                let scaled = self.fresh();
                let factor = self.const_signed_int(64, stride)?;
                instructions.push(Self::inst(
                    Op::IMul,
                    Some(i64_ty),
                    Some(scaled),
                    vec![Operand::IdRef(index64), Operand::IdRef(factor)],
                ));
                scaled
            };
            let sum = self.fresh();
            instructions.push(Self::inst(
                Op::IAdd,
                Some(i64_ty),
                Some(sum),
                vec![Operand::IdRef(byte_offset), Operand::IdRef(term)],
            ));
            byte_offset = sum;
        }

        let max_start = self.const_int(64, u64::from(u32::MAX) - (access_size - 1))?;
        let bool_ty = self.type_id(&LlType::Bool)?;
        let addressable = self.fresh();
        instructions.push(Self::inst(
            Op::ULessThanEqual,
            Some(bool_ty),
            Some(addressable),
            vec![Operand::IdRef(byte_offset), Operand::IdRef(max_start)],
        ));
        Ok(Some(addressable))
    }

    pub(in crate::native::emitter) fn emit_selected_raw_store(
        &mut self,
        ty: &LlType,
        value: Word,
        true_raw: &RawBufferOffset,
        false_raw: &RawBufferOffset,
        cond: Word,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if true_raw.unmodelable || false_raw.unmodelable {
            return Err("native emitter: selected raw buffer offset is not modelable".into());
        }
        let true_label = self.fresh();
        let false_label = self.fresh();
        let merge_label = self.fresh();
        instructions.push(Self::inst(
            Op::SelectionMerge,
            None,
            None,
            vec![
                Operand::IdRef(merge_label),
                Operand::SelectionControl(SelectionControl::NONE),
            ],
        ));
        instructions.push(Self::inst(
            Op::BranchConditional,
            None,
            None,
            vec![
                Operand::IdRef(cond),
                Operand::IdRef(true_label),
                Operand::IdRef(false_label),
            ],
        ));
        instructions.push(Self::inst(Op::Label, None, Some(true_label), vec![]));
        self.emit_raw_store(ty, value, true_raw, access_align, instructions)?;
        instructions.push(Self::inst(
            Op::Branch,
            None,
            None,
            vec![Operand::IdRef(merge_label)],
        ));
        instructions.push(Self::inst(Op::Label, None, Some(false_label), vec![]));
        self.emit_raw_store(ty, value, false_raw, access_align, instructions)?;
        instructions.push(Self::inst(
            Op::Branch,
            None,
            None,
            vec![Operand::IdRef(merge_label)],
        ));
        instructions.push(Self::inst(Op::Label, None, Some(merge_label), vec![]));
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_raw_scalar_store(
        &mut self,
        ty: &LlType,
        value: Word,
        raw: &RawBufferOffset,
        extra_byte: u64,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if self.emit_raw_byte_array_integer_store(ty, value, raw, extra_byte, None, instructions)? {
            return Ok(());
        }
        match ty {
            LlType::Bool => {
                let byte_ty = self.type_id(&LlType::Int(8))?;
                let one = self.const_int(8, 1)?;
                let zero = self.const_int(8, 0)?;
                let byte = self.fresh();
                instructions.push(Self::inst(
                    Op::Select,
                    Some(byte_ty),
                    Some(byte),
                    vec![Operand::IdRef(value), Operand::IdRef(one), Operand::IdRef(zero)],
                ));
                if raw.device_addr_base.is_some() {
                    let mut at = raw.clone();
                    at.const_off = at
                        .const_off
                        .checked_add(extra_byte as i64)
                        .ok_or("native emitter: device byte store offset overflow")?;
                    return self.emit_device_addr_store(&LlType::Int(8), byte, &at, instructions);
                }
                self.emit_raw_scalar_store(
                    &LlType::Int(8), byte, raw, extra_byte, access_align, instructions,
                )
            }
            LlType::Float => {
                let word_ty = self.type_id(&LlType::Int(32))?;
                let word = self.fresh();
                instructions.push(Self::inst(
                    Op::Bitcast,
                    Some(word_ty),
                    Some(word),
                    vec![Operand::IdRef(value)],
                ));
                self.emit_raw_word_store_for_access(
                    raw,
                    extra_byte,
                    word,
                    access_align,
                    instructions,
                )
            }
            LlType::Int(32) => self.emit_raw_word_store_for_access(
                raw,
                extra_byte,
                value,
                access_align,
                instructions,
            ),
            LlType::Int(64) => {
                let i64_ty = self.type_id(&LlType::Int(64))?;
                let i32_ty = self.type_id(&LlType::Int(32))?;
                let low = self.fresh();
                instructions.push(Self::inst(
                    Op::UConvert,
                    Some(i32_ty),
                    Some(low),
                    vec![Operand::IdRef(value)],
                ));
                let shift = self.const_signed_int(64, 32)?;
                let shifted = self.fresh();
                instructions.push(Self::inst(
                    Op::ShiftRightLogical,
                    Some(i64_ty),
                    Some(shifted),
                    vec![Operand::IdRef(value), Operand::IdRef(shift)],
                ));
                let high = self.fresh();
                instructions.push(Self::inst(
                    Op::UConvert,
                    Some(i32_ty),
                    Some(high),
                    vec![Operand::IdRef(shifted)],
                ));
                self.emit_raw_word_store_for_access(
                    raw,
                    extra_byte,
                    low,
                    access_align,
                    instructions,
                )?;
                self.emit_raw_word_store_for_access(
                    raw,
                    extra_byte + 4,
                    high,
                    access_align,
                    instructions,
                )
            }
            LlType::Half => {
                self.emit_raw_subword_store(ty, value, raw, extra_byte, 2, instructions)
            }
            LlType::Int(16) | LlType::BFloat => {
                self.emit_raw_subword_store(ty, value, raw, extra_byte, 2, instructions)
            }
            LlType::Int(8) => {
                self.emit_raw_subword_store(ty, value, raw, extra_byte, 1, instructions)
            }
            other => Err(format!(
                "native emitter: raw store for {other:?} is not covered yet"
            )),
        }
    }

    pub(in crate::native::emitter) fn emit_raw_subword_store(
        &mut self,
        ty: &LlType,
        value: Word,
        raw: &RawBufferOffset,
        extra_byte: u64,
        element_size: u32,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let bits = self.emit_raw_subword_store_bits(ty, value, element_size, instructions)?;
        self.emit_raw_byte_store_from_u32(bits, raw, extra_byte, instructions)?;
        if element_size == 1 {
            return Ok(());
        }

        let uint_ty = self.type_id(&LlType::Int(32))?;
        let shift = self.const_uint(8)?;
        let high = self.fresh();
        instructions.push(Self::inst(
            Op::ShiftRightLogical,
            Some(uint_ty),
            Some(high),
            vec![Operand::IdRef(bits), Operand::IdRef(shift)],
        ));
        self.emit_raw_byte_store_from_u32(high, raw, extra_byte + 1, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_subword_store_bits(
        &mut self,
        ty: &LlType,
        value: Word,
        element_size: u32,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if element_size == 1 {
            let uint_ty = self.type_id(&LlType::Int(32))?;
            let bits32 = self.fresh();
            instructions.push(Self::inst(
                Op::UConvert,
                Some(uint_ty),
                Some(bits32),
                vec![Operand::IdRef(value)],
            ));
            return Ok(bits32);
        }

        let u16_ty = self.type_id(&LlType::Int(16))?;
        let bits16 = match ty {
            LlType::Half => {
                let bits = self.fresh();
                instructions.push(Self::inst(
                    Op::Bitcast,
                    Some(u16_ty),
                    Some(bits),
                    vec![Operand::IdRef(value)],
                ));
                bits
            }
            LlType::Int(16) | LlType::BFloat => value,
            other => {
                return Err(format!(
                    "native emitter: raw 16-bit store for {other:?} is not covered yet"
                ));
            }
        };
        let uint_ty = self.type_id(&LlType::Int(32))?;
        let bits32 = self.fresh();
        instructions.push(Self::inst(
            Op::UConvert,
            Some(uint_ty),
            Some(bits32),
            vec![Operand::IdRef(bits16)],
        ));
        Ok(bits32)
    }

    pub(in crate::native::emitter) fn emit_raw_byte_load_as_u32(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let byte = self.fresh();
        self.emit_raw_scalar_load(byte, &LlType::Int(8), raw, extra_byte, None, instructions)?;
        let u32_ty = self.type_id(&LlType::Int(32))?;
        let widened = self.fresh();
        instructions.push(Self::inst(
            Op::UConvert,
            Some(u32_ty),
            Some(widened),
            vec![Operand::IdRef(byte)],
        ));
        Ok(widened)
    }

    pub(in crate::native::emitter) fn emit_raw_byte_store_from_u32(
        &mut self,
        value: Word,
        raw: &RawBufferOffset,
        extra_byte: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let uint_ty = self.type_id(&LlType::Int(32))?;
        let byte_index = self.emit_raw_byte_index(raw, extra_byte, instructions)?;
        let word_index = self.emit_raw_word_from_bytes(raw, byte_index, instructions)?;
        let (ptr, storage) =
            self.emit_raw_word_pointer_at_index_with_storage(raw, word_index, instructions)?;
        if storage == StorageClass::Workgroup && self.stepped_words.contains(&raw.root) {
            // Two atomic operations for each byte: `byte_locals_retry` finds an array of narrower elements, `number_pointers` takes the rest.
            return Err(format!("native emitter: narrow store into threadgroup words {}", raw.root));
        }

        let byte_lane = self.fresh();
        let lane_mask = self.const_uint(3)?;
        instructions.push(Self::inst(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(byte_lane),
            vec![Operand::IdRef(byte_index), Operand::IdRef(lane_mask)],
        ));

        let bits_shift = self.const_uint(3)?;
        let shift = self.fresh();
        instructions.push(Self::inst(
            Op::ShiftLeftLogical,
            Some(uint_ty),
            Some(shift),
            vec![Operand::IdRef(byte_lane), Operand::IdRef(bits_shift)],
        ));

        let byte_mask = self.const_uint(0xff)?;
        let byte = self.fresh();
        instructions.push(Self::inst(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(byte),
            vec![Operand::IdRef(value), Operand::IdRef(byte_mask)],
        ));

        let shifted_byte = self.fresh();
        instructions.push(Self::inst(
            Op::ShiftLeftLogical,
            Some(uint_ty),
            Some(shifted_byte),
            vec![Operand::IdRef(byte), Operand::IdRef(shift)],
        ));

        let shifted_mask = self.fresh();
        instructions.push(Self::inst(
            Op::ShiftLeftLogical,
            Some(uint_ty),
            Some(shifted_mask),
            vec![Operand::IdRef(byte_mask), Operand::IdRef(shift)],
        ));
        let inverted_mask = self.fresh();
        let all_ones = self.const_uint(u32::MAX)?;
        instructions.push(Self::inst(
            Op::BitwiseXor,
            Some(uint_ty),
            Some(inverted_mask),
            vec![Operand::IdRef(shifted_mask), Operand::IdRef(all_ones)],
        ));

        if storage == StorageClass::Private {
            let old_word = self.fresh();
            instructions.push(Self::inst(
                Op::Load,
                Some(uint_ty),
                Some(old_word),
                vec![Operand::IdRef(ptr)],
            ));
            let cleared = self.fresh();
            instructions.push(Self::inst(
                Op::BitwiseAnd,
                Some(uint_ty),
                Some(cleared),
                vec![Operand::IdRef(old_word), Operand::IdRef(inverted_mask)],
            ));
            let new_word = self.fresh();
            instructions.push(Self::inst(
                Op::BitwiseOr,
                Some(uint_ty),
                Some(new_word),
                vec![Operand::IdRef(cleared), Operand::IdRef(shifted_byte)],
            ));
            instructions.push(Self::inst(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(ptr), Operand::IdRef(new_word)],
            ));
            return Ok(());
        }
        let scope_kind = if storage == StorageClass::Workgroup {
            Scope::Workgroup
        } else {
            Scope::Device
        };
        let scope = self.const_uint(scope_kind as u32)?;
        let semantics = self.const_uint(MemorySemantics::RELAXED.bits())?;
        let old = self.fresh();
        instructions.push(Self::inst(
            Op::AtomicAnd,
            Some(uint_ty),
            Some(old),
            vec![
                Operand::IdRef(ptr),
                Operand::IdScope(scope),
                Operand::IdMemorySemantics(semantics),
                Operand::IdRef(inverted_mask),
            ],
        ));
        let old = self.fresh();
        instructions.push(Self::inst(
            Op::AtomicOr,
            Some(uint_ty),
            Some(old),
            vec![
                Operand::IdRef(ptr),
                Operand::IdScope(scope),
                Operand::IdMemorySemantics(semantics),
                Operand::IdRef(shifted_byte),
            ],
        ));
        Ok(())
    }
}

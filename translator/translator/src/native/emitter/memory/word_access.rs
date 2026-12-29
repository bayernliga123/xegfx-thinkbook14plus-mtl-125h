use super::*;

impl Emitter {
    /// Byte offsets from a device address that can be negative are shifted as signed.
    fn raw_bytes_are_signed(raw: &RawBufferOffset) -> bool {
        raw.device_addr_base.is_some() && (!raw.dyn_terms.is_empty() || raw.const_off < 0)
    }

    fn raw_index_const_u32(raw: &RawBufferOffset, off: i64, unit: &str) -> Result<u32, String> {
        // Device word indices are sign-extended.
        let signed = Self::raw_bytes_are_signed(raw) || (raw.device_addr_base.is_some() && unit == "word");
        let max = if signed { i32::MAX as i64 } else { u32::MAX as i64 };
        // A step back from a device address is exact. One before the start of a bound buffer wraps past its end, where
        // robust access reads zero and drops the store.
        if (0..=max).contains(&off) || (i32::MIN as i64..0).contains(&off) {
            return Ok(off as u32);
        }
        Err(format!(
            "native emitter: raw buffer {unit} offset {off} is out of range"
        ))
    }

    pub(in crate::native::emitter) fn emit_raw_pointer_payload(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<((Word, Word), Word), String> {
        let low_word =
            self.emit_raw_word_load_for_access(raw, extra_byte, access_align, instructions)?;
        let high_word =
            self.emit_raw_word_load_for_access(raw, extra_byte + 4, access_align, instructions)?;
        let zero = self.const_uint(0)?;
        let bool_ty = self.type_id(&LlType::Bool)?;
        let low_is_zero = self.fresh();
        instructions.push(Self::inst(
            Op::IEqual,
            Some(bool_ty),
            Some(low_is_zero),
            vec![Operand::IdRef(low_word), Operand::IdRef(zero)],
        ));
        let high_is_zero = self.fresh();
        instructions.push(Self::inst(
            Op::IEqual,
            Some(bool_ty),
            Some(high_is_zero),
            vec![Operand::IdRef(high_word), Operand::IdRef(zero)],
        ));
        let is_null = self.fresh();
        instructions.push(Self::inst(
            Op::LogicalAnd,
            Some(bool_ty),
            Some(is_null),
            vec![Operand::IdRef(low_is_zero), Operand::IdRef(high_is_zero)],
        ));
        Ok(((low_word, high_word), is_null))
    }

    pub(in crate::native::emitter) fn emit_raw_word_load(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let word_index = self.emit_raw_word_index(raw, extra_byte, instructions)?;
        self.emit_raw_word_load_at_index(raw, word_index, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_word_load_for_access(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if !self.raw_word_access_can_use_word_index(raw, extra_byte, access_align) {
            return self.emit_raw_u32_from_unaligned_bytes(raw, extra_byte, instructions);
        }
        let word_index =
            self.emit_raw_word_index_for_access(raw, extra_byte, access_align, instructions)?;
        self.emit_raw_word_load_at_index(raw, word_index, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_word_load_at_index(
        &mut self,
        raw: &RawBufferOffset,
        word_index: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let (ptr, storage) =
            self.emit_raw_word_pointer_at_index_with_storage(raw, word_index, instructions)?;
        let word_ty = self.type_id(&LlType::Int(32))?;
        let word = self.fresh();
        let mut operands = vec![Operand::IdRef(ptr)];
        if storage == StorageClass::PhysicalStorageBuffer {
            operands.extend([
                Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                Operand::LiteralBit32(4),
            ]);
        }
        instructions.push(Self::inst(Op::Load, Some(word_ty), Some(word), operands));
        Ok(word)
    }

    pub(in crate::native::emitter) fn emit_raw_word_pointer_at_index(
        &mut self,
        raw: &RawBufferOffset,
        word_index: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let (ptr, _) =
            self.emit_raw_word_pointer_at_index_with_storage(raw, word_index, instructions)?;
        Ok(ptr)
    }

    pub(in crate::native::emitter) fn emit_raw_word_pointer_for_access(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let word_index =
            self.emit_raw_word_index_for_access(raw, extra_byte, access_align, instructions)?;
        self.emit_raw_word_pointer_at_index(raw, word_index, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_word_pointer_at_index_with_storage(
        &mut self,
        raw: &RawBufferOffset,
        word_index: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(Word, StorageClass), String> {
        if self.raw_byte_array_root_len(raw).is_some() {
            return Err("native emitter: word pointer requested for byte storage".into());
        }
        let storage = self.raw_access_storage(raw)?;
        let ptr_ty = self.ptr_type_id(storage, &LlType::Int(32))?;
        if let Some(base_address) = raw.device_addr_base {
            let i64_ty = self.type_id(&LlType::Int(64))?;
            let index64 = self.fresh();
            instructions.push(Self::inst(
                Op::SConvert, // the index may step back
                Some(i64_ty),
                Some(index64),
                vec![Operand::IdRef(word_index)],
            ));
            let byte_offset = self.fresh();
            let four = self.const_signed_int(64, 4)?;
            instructions.push(Self::inst(
                Op::IMul,
                Some(i64_ty),
                Some(byte_offset),
                vec![Operand::IdRef(index64), Operand::IdRef(four)],
            ));
            let address = self.fresh();
            instructions.push(Self::inst(
                Op::IAdd,
                Some(i64_ty),
                Some(address),
                vec![Operand::IdRef(base_address), Operand::IdRef(byte_offset)],
            ));
            let ptr = self.fresh();
            instructions.push(Self::inst(
                Op::ConvertUToPtr,
                Some(ptr_ty),
                Some(ptr),
                vec![Operand::IdRef(address)],
            ));
            self.used_device_address = true;
            return Ok((ptr, storage));
        }
        let root_id = self.raw_root_value_id(raw)?;
        let ptr = self.fresh();
        if storage == StorageClass::Private
            && self
                .pointer_pointees
                .get(&raw.root)
                .is_some_and(|pointee| pointee == &LlType::Int(32))
        {
            instructions.push(Self::inst(
                Op::CopyObject,
                Some(ptr_ty),
                Some(ptr),
                vec![Operand::IdRef(root_id)],
            ));
            return Ok((ptr, storage));
        }
        let mut ops = vec![Operand::IdRef(root_id)];
        if storage != StorageClass::Workgroup {
            ops.push(Operand::IdRef(self.const_uint(0)?));
        }
        ops.push(Operand::IdRef(word_index));
        instructions.push(Self::inst(
            Op::InBoundsAccessChain,
            Some(ptr_ty),
            Some(ptr),
            ops,
        ));
        Ok((ptr, storage))
    }

    pub(in crate::native::emitter) fn raw_access_storage(
        &self,
        raw: &RawBufferOffset,
    ) -> Result<StorageClass, String> {
        if raw.device_addr_base.is_some() {
            return Ok(StorageClass::PhysicalStorageBuffer);
        }
        self.pointer_storage
            .get(&raw.root)
            .copied()
            .map(Ok)
            .unwrap_or_else(|| llvm_pointer_storage(raw.addrspace))
    }

    pub(in crate::native::emitter) fn emit_raw_word_store(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        value: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let word_index = self.emit_raw_word_index(raw, extra_byte, instructions)?;
        self.emit_raw_word_store_at_index(raw, word_index, value, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_word_store_for_access(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        value: Word,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if !self.raw_word_access_can_use_word_index(raw, extra_byte, access_align) {
            return self.emit_raw_word_store_unaligned_bytes(raw, extra_byte, value, instructions);
        }
        let word_index =
            self.emit_raw_word_index_for_access(raw, extra_byte, access_align, instructions)?;
        self.emit_raw_word_store_at_index(raw, word_index, value, instructions)
    }

    pub(in crate::native::emitter) fn emit_raw_word_store_at_index(
        &mut self,
        raw: &RawBufferOffset,
        word_index: Word,
        value: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let (ptr, storage) =
            self.emit_raw_word_pointer_at_index_with_storage(raw, word_index, instructions)?;
        let mut operands = vec![Operand::IdRef(ptr), Operand::IdRef(value)];
        if storage == StorageClass::PhysicalStorageBuffer {
            operands.extend([
                Operand::MemoryAccess(spirv::MemoryAccess::ALIGNED),
                Operand::LiteralBit32(4),
            ]);
        }
        instructions.push(Self::inst(Op::Store, None, None, operands));
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_raw_subword_source(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        element_size: u32,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(Word, RawSubwordLane), String> {
        let (_, word, lane) =
            self.emit_raw_subword_target(raw, extra_byte, element_size, instructions)?;
        Ok((word, lane))
    }

    pub(in crate::native::emitter) fn emit_raw_subword_target(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        element_size: u32,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(Word, Word, RawSubwordLane), String> {
        let off = raw.const_off + extra_byte as i64;
        let needs_dynamic_lane = raw
            .dyn_terms
            .iter()
            .any(|(index, stride)| !self.raw_dynamic_term_word_aligned(index, *stride));
        if !self.raw_offset_aligned_to(raw, extra_byte, element_size as u64) {
            return Err(format!(
                "native emitter: raw byte offset is not {element_size}-byte aligned"
            ));
        }
        if !needs_dynamic_lane {
            let word_index = self.emit_raw_word_index(raw, extra_byte, instructions)?;
            let word = self.emit_raw_word_load_at_index(raw, word_index, instructions)?;
            return Ok((
                word_index,
                word,
                RawSubwordLane::Static(off.rem_euclid(4) as u32 / element_size),
            ));
        }
        let byte_index = self.emit_raw_byte_index(raw, extra_byte, instructions)?;
        let uint_ty = self.type_id(&LlType::Int(32))?;
        let word_index = self.emit_raw_word_from_bytes(raw, byte_index, instructions)?;
        let word = self.emit_raw_word_load_at_index(raw, word_index, instructions)?;
        let masked = self.fresh();
        let lane_mask = self.const_uint(3)?;
        instructions.push(Self::inst(
            Op::BitwiseAnd,
            Some(uint_ty),
            Some(masked),
            vec![Operand::IdRef(byte_index), Operand::IdRef(lane_mask)],
        ));
        let lane = if element_size == 1 {
            masked
        } else {
            let lane = self.fresh();
            let shift = self.const_uint(element_size.trailing_zeros())?;
            instructions.push(Self::inst(
                Op::ShiftRightLogical,
                Some(uint_ty),
                Some(lane),
                vec![Operand::IdRef(masked), Operand::IdRef(shift)],
            ));
            lane
        };
        Ok((word_index, word, RawSubwordLane::Dynamic(lane)))
    }

    pub(in crate::native::emitter) fn emit_raw_u32_from_unaligned_bytes(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let low16 = self.emit_raw_u16_from_unaligned_bytes(raw, extra_byte, instructions)?;
        let high16 = self.emit_raw_u16_from_unaligned_bytes(raw, extra_byte + 2, instructions)?;
        let uint_ty = self.type_id(&LlType::Int(32))?;
        let low = self.fresh();
        instructions.push(Self::inst(
            Op::UConvert,
            Some(uint_ty),
            Some(low),
            vec![Operand::IdRef(low16)],
        ));
        let high = self.fresh();
        instructions.push(Self::inst(
            Op::UConvert,
            Some(uint_ty),
            Some(high),
            vec![Operand::IdRef(high16)],
        ));
        let shift = self.const_uint(16)?;
        let shifted_high = self.fresh();
        instructions.push(Self::inst(
            Op::ShiftLeftLogical,
            Some(uint_ty),
            Some(shifted_high),
            vec![Operand::IdRef(high), Operand::IdRef(shift)],
        ));
        let assembled = self.fresh();
        instructions.push(Self::inst(
            Op::BitwiseOr,
            Some(uint_ty),
            Some(assembled),
            vec![Operand::IdRef(low), Operand::IdRef(shifted_high)],
        ));
        Ok(assembled)
    }

    pub(in crate::native::emitter) fn emit_raw_word_store_unaligned_bytes(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        value: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        self.emit_raw_byte_store_from_u32(value, raw, extra_byte, instructions)?;
        let uint_ty = self.type_id(&LlType::Int(32))?;
        for byte in 1..4 {
            let shifted = self.fresh();
            let shift = self.const_uint(byte * 8)?;
            instructions.push(Self::inst(
                Op::ShiftRightLogical,
                Some(uint_ty),
                Some(shifted),
                vec![Operand::IdRef(value), Operand::IdRef(shift)],
            ));
            self.emit_raw_byte_store_from_u32(
                shifted,
                raw,
                extra_byte + byte as u64,
                instructions,
            )?;
        }
        Ok(())
    }

    pub(in crate::native::emitter) fn emit_raw_byte_index(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if raw.unmodelable {
            return Err("native emitter: raw buffer offset is not modelable".into());
        }
        let off = raw.const_off + extra_byte as i64;
        let mut acc = self.const_uint(Self::raw_index_const_u32(raw, off, "byte")?)?;
        let uint_ty = self.type_id(&LlType::Int(32))?;
        for (index, stride) in &raw.dyn_terms {
            if *stride < 0 {
                return Err(format!(
                    "native emitter: raw dynamic byte stride {stride} is not supported"
                ));
            }
            let mut term = self.raw_index_u32(index, instructions)?;
            if crate::env_vars::dbg_rawbyte() {
                eprintln!(
                    "[rawbyte] term_id={} ty={:?} value={:?} stride={}",
                    term, index.ty, index.value, stride
                );
            }
            if *stride != 1 {
                let mul = self.fresh();
                let factor = self.const_uint(*stride as u32)?;
                instructions.push(Self::inst(
                    Op::IMul,
                    Some(uint_ty),
                    Some(mul),
                    vec![Operand::IdRef(term), Operand::IdRef(factor)],
                ));
                term = mul;
            }
            let sum = self.fresh();
            instructions.push(Self::inst(
                Op::IAdd,
                Some(uint_ty),
                Some(sum),
                vec![Operand::IdRef(acc), Operand::IdRef(term)],
            ));
            acc = sum;
        }
        Ok(acc)
    }

    pub(in crate::native::emitter) fn emit_raw_word_index(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let off = raw.const_off + extra_byte as i64;
        let const_word = off.div_euclid(4);
        let mut combine_bytes = false;
        for (index, stride) in &raw.dyn_terms {
            if *stride < 0 {
                return Err(format!(
                    "native emitter: raw dynamic byte stride {stride} is not supported"
                ));
            }
            if !self.raw_dynamic_term_word_aligned(index, *stride) {
                return Err(format!(
                    "native emitter: raw dynamic byte stride {stride} is not word-aligned"
                ));
            }
            if stride % 4 != 0
                && !matches!(&index.value, LlValue::Local(name)
                    if self.zext_values.contains(name) || self.index_bounds.contains_key(name))
            {
                combine_bytes = true;
            }
        }
        // Unsigned division discards the carry that cancels a backwards byte step.
        if combine_bytes
            && raw.device_addr_base.is_none()
            && (const_word != 0 || raw.dyn_terms.len() > 1)
        {
            let bytes = self.emit_raw_byte_index(raw, extra_byte, instructions)?;
            return self.emit_raw_word_from_bytes(raw, bytes, instructions);
        }
        let mut acc = self.const_uint(Self::raw_index_const_u32(raw, const_word, "word")?)?;
        let uint_ty = self.type_id(&LlType::Int(32))?;
        for (index, stride) in &raw.dyn_terms {
            let mut term = self.raw_index_u32(index, instructions)?;
            if stride % 4 == 0 {
                let words = stride / 4;
                if words != 1 {
                    let mul = self.fresh();
                    let factor = self.const_uint(words as u32)?;
                    instructions.push(Self::inst(
                        Op::IMul,
                        Some(uint_ty),
                        Some(mul),
                        vec![Operand::IdRef(term), Operand::IdRef(factor)],
                    ));
                    term = mul;
                }
            } else {
                if *stride != 1 {
                    let mul = self.fresh();
                    let factor = self.const_uint(*stride as u32)?;
                    instructions.push(Self::inst(
                        Op::IMul,
                        Some(uint_ty),
                        Some(mul),
                        vec![Operand::IdRef(term), Operand::IdRef(factor)],
                    ));
                    term = mul;
                }
                term = self.emit_raw_word_from_bytes(raw, term, instructions)?;
            }
            let sum = self.fresh();
            instructions.push(Self::inst(
                Op::IAdd,
                Some(uint_ty),
                Some(sum),
                vec![Operand::IdRef(acc), Operand::IdRef(term)],
            ));
            acc = sum;
        }
        Ok(acc)
    }

    pub(in crate::native::emitter) fn emit_raw_word_index_for_access(
        &mut self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        access_align: Option<u64>,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if self.raw_offset_aligned_to(raw, extra_byte, 4) {
            return self.emit_raw_word_index(raw, extra_byte, instructions);
        }
        if !self.raw_word_access_can_use_word_index(raw, extra_byte, access_align) {
            return Err("native emitter: raw word access is not word-aligned".into());
        }
        let byte_index = self.emit_raw_byte_index(raw, extra_byte, instructions)?;
        self.emit_raw_word_from_bytes(raw, byte_index, instructions)
    }

    pub(super) fn emit_raw_word_from_bytes(
        &mut self,
        raw: &RawBufferOffset,
        byte_index: Word,
        instructions: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        // Floor negative offsets so the low two bits still select the lane in that word.
        let (op, amount) = if Self::raw_bytes_are_signed(raw) {
            (Op::ShiftRightArithmetic, 2)
        } else {
            (Op::UDiv, 4)
        };
        let word_index = self.fresh();
        instructions.push(Self::inst(
            op,
            Some(self.type_id(&LlType::Int(32))?),
            Some(word_index),
            vec![Operand::IdRef(byte_index), Operand::IdRef(self.const_uint(amount)?)],
        ));
        Ok(word_index)
    }

    /// Notes the word access that was just emitted when nothing but AIR's claim says that it starts on a word.
    pub(in crate::native::emitter) fn note_unproven_word(&mut self, raw: &RawBufferOffset, extra_byte: u64, unit: u32, instructions: &[Instruction]) {
        if raw.device_addr_base.is_some()
            || self.raw_offset_aligned_to(raw, extra_byte, 4)
            || !matches!(self.raw_access_storage(raw), Ok(StorageClass::UniformConstant | StorageClass::StorageBuffer))
        {
            return;
        }
        if let Some(Operand::IdRef(pointer)) = instructions
            .last()
            .filter(|i| matches!(i.class.opcode, Op::Load | Op::Store))
            .and_then(|i| i.operands.first())
        {
            self.emit_sidecar.unproven_words.insert(*pointer, unit);
        }
    }

    pub(in crate::native::emitter) fn raw_word_access_can_use_word_index(
        &self,
        raw: &RawBufferOffset,
        extra_byte: u64,
        access_align: Option<u64>,
    ) -> bool {
        // AIR claims the type's alignment, but Apple GPUs only need that of the element, so an offset known to be
        // off a word boundary is off it whatever the access claims.
        self.raw_offset_aligned_to(raw, extra_byte, 4)
            || (access_align.unwrap_or(1) >= 4
                && extra_byte.is_multiple_of(4)
                && (raw.const_off % 4 == 0
                    || !raw.dyn_terms.iter().all(|(index, stride)| self.raw_dynamic_term_word_aligned(index, *stride))))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bda_negative_byte_offset_floors_to_signed_word() {
        let ir = LlModule::parse("define void @k() {\nentry:\n  ret void\n}\n").unwrap();
        let mut e = Emitter::new(ir);
        let mut raw = RawBufferOffset::root("%p".into(), 1);
        raw.device_addr_base = Some(e.const_signed_int(64, 4096).unwrap());
        raw.const_off = -4;
        let three = e.const_uint(3).unwrap();
        let index = TypedValue { ty: LlType::Int(32), value: LlValue::Int(3) };
        raw.dyn_terms.push((index, 1));

        let mut insts = Vec::new();
        e.emit_raw_byte_store_from_u32(three, &raw, 0, &mut insts).unwrap();
        e.emit_raw_subword_target(&raw, 0, 1, &mut insts).unwrap();
        e.emit_raw_u16_from_unaligned_bytes(&raw, 0, &mut insts).unwrap();
        e.emit_raw_word_index_for_access(&raw, 0, Some(4), &mut insts).unwrap();
        let two = e.const_uint(2).unwrap();
        let shifts = insts.iter().filter(|i| {
            i.class.opcode == Op::ShiftRightArithmetic && i.operands[1] == Operand::IdRef(two)
        });
        assert_eq!(shifts.count(), 4);

        raw.const_off = 1 << 31;
        assert!(e.emit_raw_byte_index(&raw, 0, &mut insts).is_err());
    }

    #[test]
    fn claimed_alignment_does_not_hide_a_known_misaligned_offset() {
        let ir = LlModule::parse("define void @k() {\nentry:\n  ret void\n}\n").unwrap();
        let e = Emitter::new(ir);
        let mut raw = RawBufferOffset::root("%p".into(), 1);
        raw.dyn_terms.push((TypedValue { ty: LlType::Int(32), value: LlValue::Local("%i".into()) }, 8));
        for (const_off, word_indexed) in [(0, true), (8, true), (2, false), (-2, false), (5, false)] {
            raw.const_off = const_off;
            assert_eq!(e.raw_word_access_can_use_word_index(&raw, 0, Some(8)), word_indexed, "offset {const_off}");
        }
        // An unknown term may make up the difference, so the access is trusted.
        raw.dyn_terms.push((TypedValue { ty: LlType::Int(32), value: LlValue::Local("%j".into()) }, 2));
        assert!(e.raw_word_access_can_use_word_index(&raw, 0, Some(8)));
    }

    #[test]
    fn bda_aligned_negative_byte_term_preserves_sign() {
        let ir = LlModule::parse("define void @k() {\nentry:\n  ret void\n}\n").unwrap();
        let mut e = Emitter::new(ir);
        let mut raw = RawBufferOffset::root("%p".into(), 1);
        raw.device_addr_base = Some(e.const_signed_int(64, 4096).unwrap());
        let index = TypedValue { ty: LlType::Int(32), value: LlValue::SignedInt(-12) };
        raw.dyn_terms.push((index, 1));
        let mut insts = Vec::new();
        e.emit_raw_word_index(&raw, 0, &mut insts).unwrap();
        assert_eq!(insts[0].class.opcode, Op::ShiftRightArithmetic);
        assert_eq!(insts[0].operands[1], Operand::IdRef(e.const_uint(2).unwrap()));

        for word in [i64::from(i32::MIN) - 1, i64::from(i32::MAX) + 1] {
            raw.const_off = word * 4;
            assert!(e.emit_raw_word_index(&raw, 0, &mut insts).is_err());
        }
    }
}
